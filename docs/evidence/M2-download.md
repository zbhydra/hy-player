# M2.2c L-19 下载/离线 E 级证据

> 日期：2026-11-15（第三轮重拍）
> 结论：**E 级 PASS_WITH_NOTES（完整独立复核通过；残余 P2）**。v14 在 v7 正常路径之上引入 per-id 串行化锁、failing/pauseRequested 门禁、retry/remove 锁、attempt 失效与 rollback 保护；代码级复核判定 **RACES_CLOSED（无 P1，残余 1 个 P2 暂存清理）**。14 图覆盖 2 运行+1 排队、暂停 3%→继续 1%、完成、404→Retry、校验、HLS、`%74oken` 拒绝、删除、重启、离线播放。**断点续传仍不成立**（继续 `200`，从 0 重下）。后台/真实网络/1GB/断网/锁屏/杀进程属 D，**未验收**。
> 设备：phone `127.0.0.1:10020`，1320×2232，API 26；三机安装 10020/10057/5555。
> 最终构建：signed `5c4ca6cc48f3c35ec63da64f5eb128802efdb86a9606943e8c03c478d9721c73`（8,421,209 B）；unsigned `38562c8a25aa0561f9db47530fd2d6e03fc8119e38aac79c72cefb6cb857b270`（8,332,294 B）；源码 `38904bb5c9a029edaa5833593713bfe3ec1a2cb7ac29b20b8cf9978cf4f51510`。
> 安装：`m2download-final-install-v14.log`，10020/10057/5555 均 `install bundle successfully.`；10020 `updateTime=1794739299378`（2026-11-15 18:41:39），早于本文件引用的全部截图（18:55–19:20）。
> 历史：`a3fb2302` 首轮 BLOCK；`8647975c`/`aa93a901`/`93b06ec2` 为中间修复构建，均不作为最终证据。首轮与第二轮复核见 `M2-download-review.md`。

## 1. 范围与结论

实现：网络页/直链加入下载队列、最多 2 并发、进度、暂停/继续、取消、失败重试、SHA-256 校验（可选期望值，失败自动重试一次）、完成后写入媒体库并可从“下载与离线”页播放、删除下载同时删沙箱文件/库条目、重启后队列与已完成项保留。

不在本次范围/未验收：

- D 级：真实网络带宽、1GB 文件、断网/切网、锁屏后台、杀进程后续传、磁盘满、真实设备性能。
- 系统 `request.downloadFile` 在 API 26 模拟器上对 `filesDir`/`cacheDir` 均返回 13400001/13400002；最终构建使用**前台流式下载回退**。后台下载未验收。
- 字节级断点续传：本构建暂停/继续会从 0 重新下载；未能证明 Range/206。见 §3.4。
- HLS/DASH 不合并分片；DRM 无解密能力（只对 manifest/扩展名做拒绝，无法识别加密 MP4）。
- 在线 TMDB/整库批量下载未实现；L-19 与 L-17 的在线部分保持原状。

## 2. 实现位置

| 文件 | 作用 |
|---|---|
| `entry/src/main/ets/data/DownloadRepository.ets` | `downloads.json` v1、原子写入、状态/路径规范化、监听器、100/200 条上限 |
| `entry/src/main/ets/features/download/DownloadTypes.ets` | 记录/请求/错误键、URL/类型/HLS/DASH/校验值校验、敏感查询参数过滤 |
| `entry/src/main/ets/features/download/DownloadService.ets` | 队列 2 并发、流式下载、暂停/继续/取消/重试、完成校验/入库、删除、重启恢复 |
| `entry/src/main/ets/pages/DownloadsPage.ets` | 下载与离线页（直链添加、进度、操作、存储空间） |
| `entry/src/main/ets/features/network/NetworkView.ets` | 网络文件行“↓”下载、头部“下载队列”入口与计数 |
| `entry/src/main/ets/features/library/MediaFingerprint.ets` | 从 ImportService 抽出的指纹函数，下载/导入共用 |
| `entry/src/main/resources/base|en_US/element/string.json` | 下载文案（中/英） |
| `entry/src/main/resources/base/profile/main_pages.json` | 注册 `pages/DownloadsPage` |

`MediaEntry` 未新增字段；离线完成项复用 `sandboxPath/sourceUri/mediaType/size/fingerprint`，`sourceUri` 为沙箱 URI，不写远程 URL。

## 3. 关键设计

### 3.1 系统下载服务回退（重要）

按研究文档先尝试 `request.downloadFile`，在模拟器上分别用 `context.filesDir`、`context.cacheDir`、相对路径、`file://` URI、`background:true/false` 测试，均失败：

- `13400002`（路径/文件错误）：目标路径被拒；
- `13400001`（文件系统错误）：删除占位文件后出现；
- `401`：相对 URI/参数校验失败。

同时观察到系统任务在失败后仍可能继续写同一路径，导致与回退流并发写、文件大小校验失败。最终构建把 `systemBroken` 初始设为 `true`，使用应用内 `http.requestInStream` 前台流式下载；系统分支保留但本环境不启用。**这不是后台下载验收**，见 §7。

### 3.2 队列与状态

- 持久化 `downloads.json`：`id/title/fileName/url/filePath/state/bytes/total/errorKey/errorCode/createdAt/updatedAt/completedAt/mediaId/sha256/expectedSha256/mime/mediaType/extension/source/transport/interrupted/retryCount`。
- 状态：`queued → running → completed|failed`，`running ↔ paused`；最多 2 个 running；同一 URL 在 queued/running/paused/completed 时拒绝重复。
- **并发上限修复**：`start()` 在第一个 `await` 之前同步把记录置为 `RUNNING`，`pump()` 的 `runningCount()` 才能把启动中的任务计入；`start().finally` 在释放 `starting` 槽后再次 `pump()`，避免校验重试等 requeue 永久 queued。
- 进度写库节流 1s，UI 通知节流 250ms；状态边界强制保存。
- 应用重启后已完成/失败项保留；未完成项按 interrupted 处理，不自动续传。

### 3.3 文件与校验

- 暂存路径为 `filesDir/<id>.<ext>`（系统服务不可用后的流式写入），完成后 `fs.stat` + `hash.hash(...,'sha256')`，再移动到 `filesDir/media/offline/<id>.<ext>`，最后登记媒体库；只有 `inside offline/staging` 且 basename 以 `dl` 开头的路径可删除。
- 期望 SHA-256 可选；不匹配删除文件并自动重试一次，第二次仍失败标记 `checksum`。无期望值时记录实际 SHA-256（UI 显示“SHA-256 已记录”）。
- 大小校验：完成时用实际 `stat.size` 对比 `Content-Length/total`；流式传输在 `dataEnd` 后先 `fsyncSync` 再轮询文件大小至 total 或 3s 上限，避免最后一个 chunk 未落盘。
- HLS（`.m3u8/.m3u`、`mpegurl`）与 DASH（`.mpd`、`dash+xml`）拒绝；仅音视频类型允许；URL 拒绝 userinfo、fragment、`token/auth/signature/key/password` 类查询参数；不保存 headers/凭据。
- **敏感参数过滤修复**：查询参数名先 `decodeURIComponent` 再比较（防 `%74oken` 绕过）；参数表增加 AWS/Google 预签名常用名（`X-Amz-Credential`/`X-Amz-Signature`/`X-Amz-Security-Token` 等），并拒绝 `*_token`/`-token`、`*_secret`、`*_signature`、含 `credential` 的名称；畸形百分号编码直接拒绝。该表只覆盖已知名称，未知参数或路径中的秘密值仍无法识别。
- 存储预检：已知大小需 `size + 50MB`，未知需 100MB；不足拒绝。

### 3.4 暂停/继续与字节续传（残余 P1）

暂停会保留暂存文件并关闭流；继续会重新入队。**实测本构建的继续请求没有 Range**：

- 暂停：`pause` 在 3%（72 KB / 1.8 MB）显示“已暂停”；
- 继续：`phone-download-resumed-v14.jpg` 从 32 KB / 1% 重新开始；
- 测试服务：`GET /dav/pause.mp4?resume=14` 于 19:03:32 和 19:05:35 各一次，均为 `200`；无 `range_request` / 无 206。

原因：API 26 沙箱在暂存文件仍由应用写入/关闭后通过 `stat` 读到 0 字节（`fsyncSync` 也未能改变），`startStream` 因此以 `base=0` 打开 TRUNC 并从头下载。历史诊断（`m2download-http-resume-diag.log`/`m2download-resume-diag-hilog.log`，93b06ec2）记录 `stream base ... base=0 total=1893481`；v14 的截图与请求日志表现一致。该限制已记录为 P1，**不得宣称断点续传已验收**；真实 HTTP Range 属 D/后续修复。

### 3.5 本轮修复的缺陷

- 非 2xx 终止时 `closeStream + streams.delete`，避免 `StreamJob`/fd/request 泄漏；重试/删除不再卡死（404 重试有二次请求证据）。
- 写失败、`remove`、暂停/取消启动窗口均清理流任务；`finalizeRecord` 仅接受 RUNNING，异常回滚 FAILED。
- `pump()` 在 `start()` 的 `finally` 中再次调度：校验失败自动重试时旧 `start()` 仍占 `starting` 槽，首轮 `pump` 会跳过该任务；修复后重试能真正启动并收敛为 failed，而不是永久 queued。
- **并发上限**：`start()` 在 `await` 前同步置 RUNNING；2 运行时第三个任务保持 queued，且服务端在槽位释放前不产生第三条 GET。
- **启动窗口失效**：`start()`/`startStream()` 在每个 await 后检查 `startStillValid`（repo 引用 + RUNNING + 未 cancelling）；启动期间 pause/cancel 会让任务停止，不再出现“UI 已暂停但仍在下载”，也不会占用并发槽。
- **cancel/finalize 竞态**：cancel 在首个 await 前同步加入 `cancelling`；finalize 在 stat/hash/move/register 后复查，pause 时把已移入 offline 的文件移回暂存，cancel 时删除文件并回滚已登记的库条目。
- **per-id 串行化（v14）**：`acquireLock(id)` 对 pause/cancel/resume/retry、finalize 全段、stream-end close 串行化；长传输不持锁。`start()` 的启动安全由 `cancelling`/`failing`/`pauseRequested` 与 `startStillValid` 检查保证（start 本身不持锁，避免长传输阻塞暂停）。`failing` 阻止失败清理期间重启，`pauseRequested` 让暂停在 finalize 前生效；attempt generation 使旧 finalize 只能放弃，不能删新文件。
- **敏感参数过滤**：百分号解码 + AWS/Google 预签名参数名 + 后缀规则；`%74oken` 实测拒绝。
- 网络页下载计数改为字符串格式化，避免 `下载队列 ()`。
- URL 过滤按查询参数名精确匹配（含 `key`）；持久化 `id`/`extension` 校验。

## 4. 功能证据（最终构建 5c4ca6cc）

截图目录：`docs/evidence/screenshots/M2/download/`（14 张，`inventory.md` 有尺寸/字节/SHA-256）。全部截图时间 18:55–19:20，晚于 18:41:38 安装；无裁剪/拼接。

| 证据 | 结果 |
|---|---|
| `phone-network-download-entry-v14.jpg` | 网络 WebDAV 文件列表，可播放条目右侧“↓”；HLS 标“不支持”，无下载按钮 |
| `phone-download-concurrent-v14.jpg` | `chapter_demo` 与 `big` 同时 running（各 1%）；服务端 18:55:54/18:55:55 相邻两条 GET，验证 2 并发 |
| `phone-download-cap-v14.jpg` | **并发上限**：两个任务 47/48% running，第三个 `pause` 为“排队中”；服务端只有 18:55:54/18:55:55 两条 GET，第三条 18:57:50 槽位释放后才出现 |
| `phone-download-paused-v14.jpg` | `pause` 暂停：72 KB / 1.8 MB · 3%，“已暂停”，继续/取消；同屏其他任务已完成 |
| `phone-download-resumed-v14.jpg` | 点“继续”后 running：32 KB / 1.8 MB · 1%；**从 0 重下**，服务端 19:05:35 为 200（非 206） |
| `phone-download-completed-v14.jpg` | 多条已完成（pause/chapter_demo/big 等），1.8 MB + “SHA-256 已记录” |
| `phone-download-404-v14.jpg` | `broken` 失败：`File not found (404)`，Retry/Delete |
| `phone-download-404-retry-v14.jpg` | 点 Retry 后再次失败（不是卡在 running）；服务端 19:09:46 与 19:10:19 两次 404，证明重试发出新请求 |
| `phone-download-hls-rejected-v14.jpg` | 添加 `hls.m3u8` 被拒：toast “暂不支持 HLS 离线下载”；无网络请求 |
| `phone-download-url-rejected-v14.jpg` | `chapter_demo.mp4?%74oken=secret` 被拒：toast “地址包含令牌类参数，已拒绝保存”；无网络请求、未入队 |
| `phone-download-checksum-failed-v14.jpg` | 64 个 0 的期望 SHA-256：自动重试后 `FAILED / SHA-256 校验失败`；服务端 19:11:32/33 两条 GET，最终 `retryCount=1` |
| `phone-download-deleted-v14.jpg` | 删除 completed `pause` 后列表保留其余项；任务 6→5、离线文件 4→3、库条目 4→3（`m2download-delete-v14.log`） |
| `phone-download-restart-v14.jpg` | force-stop/relaunch 后下载记录与状态保留 |
| `phone-download-offline-play-v14.jpg` | 关闭本地 HTTP 服务（curl 000 / exit 7）后从下载页播放 `pause`，播放器 0:01/0:30 正常 |

补充证据：

- `m2download-http-v14.log`：最终构建请求日志；含 2 并发同秒两条 GET、第三任务延迟启动、继续 200、两次 404、校验重试两条 GET；无 HLS/敏感 URL 请求。
- `m2download-v14-delete2-after-downloads.json`：删除一个 pause 后的队列（`big`/`chapter_demo`/`pause` completed、`broken` 404 failed、`fast` checksum failed retryCount=1）。
- `m2download-v14-delete2-after-library.json`：删除一个 pause 后的库条目（`pause`、`chapter_demo`、`big`）。
- `m2download-v14-delete2-before/after-*.json` + `m2download-delete-v14.log`：删除前后 6→5 任务、4→3 库、4→3 离线文件。
- `m2download-offline-play-v14.log`：curl 000/exit 7 + 离线播放时间戳。
- `scripts/test/l19_http_server.py`：本地 HTTP/WebDAV 测试服务（Range/节流/PROPFIND/404）；测试素材 `docs/test-media/l19-fixture/`。

### 4.1 已完成/错误状态

- 404：HTTP 状态映射 `http_404`，不自动重试；用户 Retry 会重新发请求。
- HLS：在入队前拒绝，未发出网络请求。
- 敏感 URL：在入队前拒绝，未发出网络请求、未写入队列。
- 校验失败：自动重试一次；第二次失败保留 failed，用户可再次 Retry。
- 删除：completed 删除同时删暂存/离线文件与库条目；失败/已完成行均有删除入口。
- 取消：运行中取消会删文件并移除记录；本轮未单独截图。

### 4.2 重启与持久化

- 已完成项、失败项、下载记录在 force-stop/relaunch 后仍显示；`downloads.json` 状态正常。
- 强制停止时未完成项可能直接落为 failed（流式请求被系统终止），未稳定复现“paused + interrupted”；后台/杀进程续传仍属 D。

## 5. 安全/隐私

- 未新增权限；仅使用已有 `ohos.permission.INTERNET`；不申请 `READ_IMAGEVIDEO/READ_AUDIO`。
- 认证 header 只在内存 `headers` Map 中，`downloads.json` 不包含 header/token；URL 的已知令牌类查询参数会被拒绝并提示。
- 删除路径双重限制：目录前缀 + `..` 拒绝 + basename 必须以 `dl` 开头；避免损坏 JSON 把 `library.json` 当下载文件删除。
- 日志只输出 id、状态、字节数、错误码、base/total，不输出 URL、标题、文件路径、header；截图未包含凭据。
- 媒体库只保存沙箱 URI，不保存远程 URL；离线文件在 `filesDir/media/offline`，与库删除路径一致。
- 队列上限 100、文件记录上限 200；未知大小预检 100MB，已知大小 +50MB 预留。
- 注意：过滤按**已知参数名**工作；无法识别路径中的签名、未知参数名或值中的秘密。`downloads.json` 按设计保存 URL/标题/沙箱路径，不应视为无敏感数据。

## 6. 测试矩阵（E）

| 用例 | 结果 |
|---|---|
| 队列添加/2 并发 | 通过（`concurrent-v14` + 18:55:54/18:55:55 两条 GET） |
| 并发上限（2 运行 + 1 排队） | 通过（`cap-v14`；第三条 18:57:50 才 GET） |
| 暂停 | 通过（`paused-v14`：3% 已暂停） |
| 继续 | 通过状态机；**从 0 重下，非字节续传**（§3.4） |
| 取消 | 代码路径；未单独截图 |
| 完成后入库/离线播放 | 通过（服务关闭后播放 0:01/0:30） |
| SHA-256 匹配/不匹配 | 通过（recorded / failed + 自动重试 + failed，retryCount=1） |
| HLS/DASH 拒绝 | HLS 通过；DASH 仅代码路径，未单独截图 |
| 404 + Retry | 通过（失败 → Retry → 再次失败，二次 404 请求） |
| 重复 URL | 代码拒绝；未截图 |
| 敏感查询参数（`%74oken`） | 通过（拒绝、无请求）；AWS 名称由代码表覆盖，未单独截图 |
| 删除文件/库条目 | 通过（offline 4→3，library 4→3，任务 6→5） |
| 重启持久化 | 通过（记录/状态保留） |
| 100 条上限/磁盘满 | 未实测（代码） |
| 1GB/断网/锁屏/杀进程/真机 | D 未验收 |

## 7. 残余问题

### P1

1. **系统下载服务不可用**：API 26 模拟器 `request.downloadFile` 对 sandbox 路径均失败（13400001/2/401）；最终使用前台流式回退。后台下载、应用被杀后继续、通知进度均未验收；真实设备 D 未签收。
2. **断点续传仍不成立**：暂停/继续会从 0 重下；`stat` 对暂存文件返回 0（`fsyncSync` 无效），无法发送 Range，服务端返回 200。真实 Range/206 需后续修复/真实服务器 D 复核。
3. **未做 D 级大文件/断网/磁盘满/锁屏/切网**：1GB、100 任务、磁盘满、Wi-Fi/5G 切换均未测。
4. **DRM 边界**：只拒绝 HLS/DASH manifest 和扩展名；加密 MP4 无法识别，不提供解密。

### P2

- 暂存清理：若 cancel/remove 时 staging unlink 连续失败，记录删除后不再重试，可能留下未跟踪的暂存副本。
- 敏感参数过滤只覆盖已知名称；`X-Amz-*` 之外的云厂商签名参数或路径签名仍可能落盘。
- 已完成 URL 不能再次下载（需先删除）；没有“重新下载”入口。
- 应用退到后台时流式任务不会自动暂停；UI 仅提示前台下载。
- 失败项不自动恢复；`systemBroken` 每个进程初始化为 `true`，重启也不会尝试系统下载分支（该分支在本环境禁用）。
- 下载页没有多选/批量删除；长标题按单行省略。
- 错误码到文案的映射覆盖 HTTP 403/404、13400001/2/3、网络；其他服务码显示通用文案。
- 删除 completed 会同时删媒体库条目（产品选择），无撤销/回收站。
- 证据仅 phone 10020；10057/5555 只做安装，未截图。
- 设备模拟器上的 Telegram/浏览器 fixture 会抢占前台，测试中使用 force-stop/单命令规避；不影响产品结论，但降低了部分截图的连贯性。

## 8. 证据清单

- 源码指纹口径：`find entry/src -type f -print0 | sort -z | xargs -0 sha256sum | sha256sum` = `38904bb5…`（对排序后的逐文件 SHA-256 清单再哈希；不是单文件哈希）。
- HAP：`docs/evidence/artifacts/m2download-5c4ca6cc-signed.hap`（`5c4ca6cc…`，8,421,209 B）、`m2download-5c4ca6cc-unsigned.hap`（`38562c8a…`，8,332,294 B）。
- 安装：`m2download-final-install-v14.log`（10020/10057/5555 均成功；10020 updateTime 18:41:39）。
- 队列/库：`m2download-v14-delete2-before/after-*.json`（删除前后 6→5 任务、4→3 库）。
- 删除：`m2download-delete-v14.log`（6→5 任务、4→3 库、4→3 离线文件）。
- 测试服务：`scripts/test/l19_http_server.py`，日志 `m2download-http-v14.log`；服务端为本地 18080，模拟器经 10.0.2.2 访问，不涉及真实 NAS/公网。
- 截图：`docs/evidence/screenshots/M2/download/inventory.md`（14 张，SHA-256 全列）。
- 签名：`m2download-sign-v14.log`（最终 HAP，含 `verify-app success`）。签名密码只经 `OHOS_SIGN_KEYSTORE_PWD`，未写入仓库/日志/文档。
- 历史：a3fb 截图归档在 `docs/evidence/screenshots/M2/download-a3fb/`；中间构建截图在 `download-interim/`。a3fb 的 network entry 在重拍时被覆盖，a3fb 集合已作废、不作为证据。

## 9. 复核状态

- 首轮至第五轮复核均曾 BLOCK，依次修复：非 2xx 泄漏/Retry、校验重试卡 queue、并发上限、`%74oken`/AWS 过滤、启动窗口暂停、cancel/finalize 竞态。
- v9–v14 引入 per-id 串行化锁、`failing`/`pauseRequested` 门禁、retry/remove 锁、attempt generation、rollback 保护与暂存遗留清理。
- 代码级复核（v14）判定 **RACES_CLOSED，无 P1**；残余 1 个 P2：若 staging unlink 在 cancel/remove 时连续失败，记录已删后不会再次重试清理该暂存副本（filesystem 恢复后仍留下孤儿，需后续清扫）。
- v14 已安装（18:41:39）并重拍 14 图；代码复核不是最终证据复核。
- **完整独立复核（Codex）PASS_WITH_NOTES**：P0/P1 无；残余 P2 为 staging 连续 unlink 失败后的清理遗留、敏感参数有界过滤、UI/产品限制。断点续传/后台下载/1GB/D 级仍不得宣称已验收。详见 `M2-download-review.md` §13。
