# L-19 独立复核与处置（2026-11-14 / 2026-11-15）

> 结论：**首轮至第四轮均 BLOCK；v7 已修复待第五轮复核**。`a3fb2302` 不能签收；`93b06ec2` 第二轮发现并发上限/敏感过滤；`459fa1b0` 第三轮发现启动窗口暂停；`be6e5221` 第四轮发现 cancel/finalize 竞态。最终构建 `acadd4a2`（源码 `13b5d706`）已于 2026-11-15 14:33:28 安装并重拍 14 图。**断点续传仍不成立**（继续从 0 重下），作为残余 P1；当前是 **E 候选（待第五轮复核）**，不是 PASS。

## 1. 复核确认

- `m2download-SHA256SUMS.txt` 17/17 通过；源码聚合 `fbddaead…` 可复现；HAP 内含 `DownloadsPage` 与新文案；10 张图 9 张与描述一致。
- 无凭据/header 泄漏；删除路径 basename/前缀防护有效；三机安装成功。

## 2. P1 阻塞

### P1-1 非 2xx 终止泄漏 StreamJob，Retry/Delete 会卡死

`DownloadService.ets` 在 `requestInStream` 返回 403/404/5xx 时直接 `failAndDelete`，未 `closeStream`/`streams.delete`/`request.destroy`；`job.ready` 保持 false，后续 `dataEnd` 永久停在 `endPending`。失败行点 Retry 会被 `streams.has` 挡住，任务停在 RUNNING 且占一个并发槽；两连发可卡住队列。404 证据本身就走了该路径。

**处置（源码 8647）**：非 2xx、写失败、`remove`、暂停/取消启动窗口均补 `closeStream + streams.delete`；`finalizeRecord` 失败也回滚 FAILED。**未重新复核。**

### P1-2 证据链时序不成立

`m2download-final-install.log` 为 10:33，晚于全部截图（10:21–10:31）；文档却写“截图均在最终 HAP 安装后”。最终续传请求日志为 `200`，测试服务对合法 Range 返回 `206`，因此“最终构建 Range 续传”未被证明。

**处置**：源码 8647 已重建并在 11:00:47 先安装、后测试；但截图仍是 a3fb 旧集，**未重拍**，不满足本项目的证据链规则。续传仍列为 P1 未验收。

### P1-3 暂停/续传未稳定证明

复核指出暂停图描述（64.0 KB/10%）与保留图（56.0 KB/9%）不一致；后期测试中 Pause 点击多次未改变状态（模拟器前台被 Telegram fixture 抢占/窗口失焦），无法证明暂停在最终构建可用。源码保留暂停/继续逻辑，但**不作为已验收**。

## 3. P2 / 已修但未复核

- `pump()` 在 `start()` await 前可重复选中同一 queued 记录：源码 8647 加 `starting` 集合；未重测。
- 暂停/取消早于 `fs.open` 的窗口会泄漏 fd/request：源码 8647 在 stat/open/request 后检查 `paused/cancelled/map` 并清理；未重测。
- 完成后 `finalizeRecord` 接受 PAUSED：8647 改为仅 RUNNING；文件已满时 resume 走 finalize；未重测。
- `moveIntoOffline`/`registerMedia` 异常未回滚：8647 包 try/catch → failAndDelete；未重测。
- URL 过滤漏 `key=` 且子串误判：8647 改为按查询参数名精确匹配；未重测。
- 持久化 `id`/`extension` 未校验：8647 限制 id 为小写字母数字、extension ≤8 字母数字；未重测。
- `systemBroken` 文档说重启后会先试系统；实际初始 true，从不尝试系统。文档已按实际改为“系统分支保留但不启用”。
- 100 条上限/磁盘满/1GB/后台/杀进程仍为 D/P2，未验收。

## 4. 当前产物与状态

- 候选证据 HAP：`a3fb2302…`（10 图、JSON、日志；见 `M2-download.md`）。
- 复核修复 HAP：signed `8647975c…`（8,392,788 B）、unsigned `17163aeb…`（8,301,598 B）、源码 `4275b4f0…`；已三机安装（`m2download-final-install.log` 11:00:47），但**未重拍证据**。
- 结论：L-19 `[~]`，**E 候选受阻**；不得写 PASS_WITH_NOTES，不得宣称暂停/续传/后台/重试已验收。

## 5. 首轮下一步（已由 §6 取代，保留历史）

1. 在 8647 上重拍完整 10 图（先安装、后截图），特别是 404→Retry 不卡死、暂停/继续、完成/离线播放。
2. 对测试服务做确定性 Range 验证（206 + Content-Range），再决定是否保留“断点”表述。
3. 独立复核第二轮；无 P0/P1 后才可把 L-19 改为 E PASS_WITH_NOTES。

## 6. 第二轮处置与重拍（2026-11-15）

### 6.1 构建与证据链

- 最终构建：signed `93b06ec2bb1278e7af0b2c2f2ff4755ed078adfcef0ed01c62f641afb9164d30`（8,391,900 B）；unsigned `378372e6c84ed2bb8a14d2cf559fe43600f287480c3f9f7bef70792cd8fc0ad0`；源码 `e560194fc5840cbcec3cb6aeb9e2244828766ca4b6740885d85e54d3e0195f7f`。
- 安装 `m2download-final-install-v4.log`：10020/10057/5555 均成功；10020 `updateTime=1794712891258` = 2026-11-15 11:21:31。
- 全部 12 张最终截图时间 11:22–11:46，晚于安装；`inventory.md` 记录尺寸/字节/SHA-256。**P1-2 时序问题已关闭**。

### 6.2 P1-1 非 2xx 泄漏/Retry 卡死

- 源码在非 2xx 终止时 `closeStream + streams.delete + failAndDelete`；写失败、remove、暂停/取消启动窗口也清理；finalize 仅接受 RUNNING，异常回滚 FAILED。
- 重拍证据：`phone-download-404-v4.jpg` → `phone-download-404-retry-v4.jpg`；测试服务 11:32:32 和 11:33:20 两次 `GET /dav/broken.mp4` 均 404，UI 第二次仍为 failed，任务未卡 running、未占并发槽。**P1-1 关闭**。

### 6.3 新发现并修复：校验自动重试后永久 queued

重拍中发现：校验失败自动重试时，`handleChecksumMismatch` 在旧 `start()` 仍持有 `starting` 槽时调用 `pump()`；`nextQueued` 跳过该 id，第一次 pump 退出，旧 `start()` 结束后无人再调度，任务永久 queued（当时读取旧构建 JSON 为 `queued/retryCount=1`，服务端只有一次 GET；该中间 JSON 未保留为最终证据）。

- 修复：`start(...).finally` 在删除 `starting` 后再次 `pump()`。
- 重拍：`phone-download-checksum-failed-v4.jpg`；服务端 11:34:19 两条 `GET /dav/fast.mp4?ck=1`；最终 JSON `checksum` 为 failed、`retryCount=1`，不再 queued。**新 P1 关闭**。

### 6.4 P1-3 暂停/续传

- 暂停已稳定重拍：`phone-download-paused-v4.jpg`，`chapter_demo` 34% “已暂停”，同屏另一任务 running；不是旧图中 9%/10% 的不一致状态。
- 继续：`phone-download-resumed-v4.jpg` 显示 running 19%，但这是**从 0 重下**，不是字节续传。诊断日志：暂停 `bytes=466944`；继续 `stream base ... base=0 total=1893481`；服务端继续请求 200（无 Range/206）。原因与限制见 `M2-download.md` §3.4。
- **结论：暂停状态机可用；断点续传仍为残余 P1，未验收。**

### 6.5 其他重拍

- 2 并发：`phone-download-concurrent-v4.jpg`，两任务同屏 1%；服务端 11:29:36 同一秒两条 GET。
- 完成/校验/删除/重启/离线播放：`phone-download-completed-v4.jpg`、`phone-download-deleted-v4.jpg`（offline 2→1、library 2→1，`m2download-delete-v4.log`）、`phone-download-restart-v4.jpg`、`phone-download-offline-play-v4.jpg`（服务关闭 curl 000 后播放 0:01/0:30）。
- 计数文案：`下载队列 (1)` 已在运行中验证（不再 `()`）；未单独截图。

### 6.6 93b06ec2 状态（已被 v5 取代）

- 首轮 P1-1、P1-2、P1-3 的“阻塞项”均已处置/重拍；新发现的校验重试卡 queue 已修复并重拍。
- 第二轮 Codex 复核仍 **BLOCK**：并发上限可被启动窗口突破、百分号编码/AWS 参数可绕过敏感过滤（见 §7）。因此 93b06ec2 未签收。

## 7. 第二轮独立复核（Codex，2026-11-15）与 v5 处置

### 7.1 复核结论

**BLOCK**，无 P0，两项 P1：

1. **并发上限可超过 2**：`runningCount()` 只统计 RUNNING；`start()` 在 `await ensureOfflineDir()`/`deleteFile()` 之后才置 RUNNING。两个任务启动中时再 enqueue，第二个 `pump()` 仍看到 `runningCount()==0`，可放第三个任务。复核者用 transpiled service + 延迟文件系统桩复现 `starting=3, running=0 → running=3`。
2. **敏感查询参数过滤可绕过**：`queryLooksSensitive` 用未解码的参数名对短名单比较；`?%74oken=secret`、`?X-Amz-Credential=...`、`?X-Amz-Signature=...` 均不命中；`DownloadService` 持久化完整 URL，凭据会进入 `downloads.json`。文档“令牌类 URL 不能进入 downloads.json”因此不成立。

P2：SHA256SUMS 因文档后续修改而过期（33/34）；delete/offline/resume “日志”部分是摘要而非原始命令输出；网络入口图标文档写成“⋌”而 UI 是“↓”。

复核确认通过：HAP/安装时序（12 张截图均晚于 11:21:31）、404→Retry 二次请求、校验两次 GET + failed、2 并发、删除、离线播放、暂停/继续（并认可“继续从 0 重下”的诚实表述不阻塞 E，因字节续传属 D）。

### 7.2 v5 修复与重拍

- 修复并发：`start()` 在首个 `await` 前同步置 RUNNING；`start().finally` 释放 `starting` 后再次 `pump()`。
- 修复过滤：`decodeURIComponent` 参数名；增加 AWS/Google 预签名名与 `*_token`/`*_secret`/`*_signature`/`credential` 规则；畸形编码拒绝。
- 最终构建 `459fa1b0`（signed 8,391,147 B；unsigned `1fd42b0d…`；源码 `8335e852…`），12:19:44 安装后重拍 14 图：
  - `phone-download-cap-v5.jpg`：两任务 63% running + 第三任务“排队中”；服务端 12:53:15 仅两条 GET，第三条 12:55:11 槽位释放后才出现。
  - `phone-download-url-rejected-v5.jpg`：`?%74oken=secret` 被拒 toast，无请求、未入队；AWS 名称由代码表覆盖，未单独截图。
- 离线日志改为带实际命令与退出码：`m2download-offline-play-v5.log`（curl 000/exit 7）；删除日志 `m2download-delete-v5.log` 记录前后 JSON 计数（5→4 任务、3→2 库、3→2 文件）并附删除后原始 `ls -l`，删除前文件大小来自 JSON/操作时记录（不是完整原始目录快照）。
- 当前 14 图、`m2download-http-v5.log`、`m2download-v5-*.json` 均来自 v5；SHA256SUMS 已重算（需在最终文档定稿后再算一次）。

### 7.3 当前状态

- **待第三轮独立复核**（v5）。若通过，L-19 可写 E PASS_WITH_NOTES，但不得声称断点续传/后台下载/1GB/D 级已验收。
- 残余 P1：断点续传（继续 base=0，服务端 200）、后台/杀进程/1GB/断网/磁盘满/切网 D、DRM 仅拒绝 manifest。
- P2：过滤仅覆盖已知参数名；模拟器 Telegram/浏览器 fixture 抢前台，测试中用 force-stop/单命令规避。

## 8. 第三轮独立复核（Codex，2026-11-15）与 v6 处置

### 8.1 复核结论

**BLOCK**，无 P0，一项 P1：

- **启动窗口内暂停仍可继续下载**：`start()` 已在首个 await 前置 RUNNING，但 `pause()` 在 `ensureOfflineDir()` 等待期间走“无 stream/handle”分支，只把记录置 PAUSED；`start()` 恢复后仍进入 `startStream()`，没有检查记录是否仍为 RUNNING。复核者用延迟文件系统桩复现：UI 显示 A paused，释放后 A/B/C 三个传输同时存在，`running=2` 但 `streams=3`，超过上限。
- P2：敏感过滤仍是有界 denylist，`token[]=secret`、`%2574oken=secret`、`a=1;token=secret` 可绕过；`downloads.json` 仍保存完整 URL。
- P2：`m2download-delete-v5.log` 是叙述性摘要，且 pause/chapter 文件名写反；`M2-download.md` 仍写“重启会先尝试系统下载”（实际 `systemBroken=true`）。
- 复核确认通过：SHA256SUMS（31/31）、14 图 inventory、HAP/安装时序、cap 截图+第三条延迟 GET、404/校验/删除/离线/暂停继续；byte-range resume 不阻塞 E。

### 8.2 v6 修复与重拍

- **启动失效**：新增 `startStillValid(record)`（repo 引用相等 + `state===RUNNING`）。`start()` 在 `ensureOfflineDir`/`deleteFile` 后、系统分支前检查；`startStream()` 在入口、`fs.stat` 后、`fs.open` 后、`HttpRequest` 创建后、`requestInStream` 返回后检查；不满足即清理并返回。
- **过滤加固**：参数名最多解码两次；拒绝名称中含 `token`/`secret`/`credential`/`signature` 的参数；原始查询含 `;` 直接拒绝（防 semicolon 解析绕过）。仍是有界 denylist，未知名称/路径秘密不覆盖。
- **文档**：删除日志修正 pause/chapter 文件映射并附删除后原始 `ls -l`；`systemBroken` 表述改为“每进程初始 true，重启不尝试系统分支”；本复核文档 §7.2 的“日志含命令/退出码”限定为 offline 日志。
- 最终构建 `be6e5221`（signed 8,397,840 B；unsigned `51f71067…`；源码 `7dd633a8…`），13:43:19 安装后重拍 14 图。`m2download-http-v6.log`：两并发 13:52:27/28，第三任务 13:54:11，继续 13:55:51/200，404 13:59:26/14:00:07，校验 14:03:22 两条，无敏感/HLS 请求。
- 截图：`phone-download-cap-v6.jpg`（2 运行 38/39% + 1 排队）、`phone-download-url-rejected-v6.jpg`（`%74oken` 拒绝）、`paused-v6`（89%）、`resumed-v6`（1%）、`deleted-v6`、`offline-play-v6` 等。

### 8.3 当前状态

- **待第四轮独立复核**。若通过，L-19 可写 E PASS_WITH_NOTES；不得声称断点续传/后台下载/1GB/D 级已验收。
- 残余 P1：断点续传（继续 `base=0`，200）、后台/杀进程/1GB/断网/磁盘满/切网 D、DRM 仅拒绝 manifest。
- P2：过滤有界；模拟器 Telegram/浏览器 fixture 抢前台；删除前目录状态无原始快照。

## 9. 第四轮独立复核（Codex，2026-11-15）与 v7 处置

### 9.1 复核结论

**BLOCK**，无 P0，两项 P1：

- **cancel 启动竞态**：`cancel()` 先查 `streams`，再 `await deleteFile`；启动中的 `start()` 可在此期间创建新 stream。cancel 随后移除记录，但不再关闭这个新 stream，留下孤儿传输并可能超过 2 路。复核者用延迟文件系统桩复现 `repo=dlb:running,dlc:running streams=3 liveRequests=3`。
- **finalize 覆盖 pause/cancel**：`finalizeRecord` 只在入口检查 RUNNING；stat/hash/move/register（含 `fingerprintFor`）期间 pause 可被最终 COMPLETED 覆盖；cancel 在 fingerprint 期间可留下已登记库条目指向已删文件。复核者复现 `pause AFTER -> completed libraryAdds=1` 与 `cancel AFTER -> state=completed libraryAdds=1`。
- P2：敏感过滤仍有界（`%252574oken`、`password[]`、`auth[]`、值内编码分隔符）；删除前目录无原始快照；暂停截图描述与 v6 实际不符；服务注释陈旧。
- 复核确认：SHA256SUMS 31/31、14 图时序、install updateTime、cap 两 GET+第三条延迟、resume 200、404/校验/删除/离线；byte-range resume 不阻塞 E。

### 9.2 v7 修复与重拍

- **cancel**：`cancel()` 在首个 await 前同步 `cancelling.add(id)`，`startStillValid` 增加 `!cancelling.has(id)` 条件；finally 清理。
- **finalize**：`startStillValid` 在每个 await 后复查；新增 `rollbackFinalize`：cancel 时删除文件、pause 时把 offline 文件 `fs.rename` 回暂存，并回滚已登记库条目（`library.deleteEntries`）。`handleChecksumMismatch` 同样在删除前后复查。
- **过滤**：最多三重解码；拒绝含 `token`/`secret`/`credential`/`signature`/`password`/`passwd`/`apikey`/`api_key`/`auth` 的参数名；残留 `%` 拒绝；原始 `;` 拒绝。仍是有界 denylist。
- **文档**：暂停/完成截图描述按 v7 实际修正；删除日志记录 4→3/2→1/2→1 并附 raw `ls -l`；服务注释去掉“首次失败后禁用”的陈旧说法。
- 最终构建 `acadd4a2`（signed 8,406,455 B；unsigned `30118e84…`；源码 `13b5d706…`），14:33:28 安装后重拍 14 图。`m2download-http-v7.log`：bench 两 GET 14:52:43/14:53:31，cap 第三任务 14:54:39，resume 14:48:23/200，fresh 404 15:06:22/15:06:53，checksum 15:01:25 两条；无敏感/HLS 请求。
- 截图：`cap-v7`（41/83% + 排队）、`concurrent-v7`（1%/54%）、`paused-v7`（78%）、`resumed-v7`（1%）、`deleted-v7`、`offline-play-v7` 等。

### 9.3 当前状态

- **待第五轮独立复核**。若通过，L-19 可写 E PASS_WITH_NOTES；不得声称断点续传/后台下载/1GB/D 级已验收。
- 残余 P1：断点续传（`base=0`，200）、后台/杀进程/1GB/断网/磁盘满/切网 D、DRM 仅拒绝 manifest。
- P2：过滤有界；删除前目录无原始快照；模拟器 fixture 抢前台。

## 10. 第五轮独立复核（Codex）与停止点（2026-11-15）

### 10.1 结论

**BLOCK / RACES_OPEN**。v7 的启动/pause/cancel 常规矩阵通过，但复核者用延迟文件系统桩又复现两类 P1 与两类 P2：

1. **P1 旧 rollback 删除新完成文件/库条目**：pause 在指纹生成期间，rollback 通过 attempt 检查后把文件移回 staging；若 `deleteEntries()` 在文件访问处被延迟，resume 的新 attempt 可先完成并写入同一 offline 文件；旧 rollback 释放后删除该新文件/条目，留下 COMPLETED 指向缺失文件。反向时序也会把新文件移回 staging 并删条目。attempt 检查没有覆盖 rollback 内部的 await。
2. **P1 旧 stream-end 清理删除新 stream 所有权**：未知长度传输在 `handleStreamEnd` 的 `closeStream()`/`fs.close()` 处被延迟；pause→resume 创建新 stream，旧清理无条件 `streams.delete(id)` 删除新 job；随后 cancel 找不到 stream，留下一个 live HTTP request。
3. **P2 `completing` 永久丢弃新 attempt 的完成**：旧 finalize 持有 `completing` 时，新 attempt 完成会直接 return；旧 finalize 释放后 generation 检查返回，新完成无人重试，任务停在 RUNNING。
4. **P2 cancel 在 `fs.open` 等待期间**：cancel 删除尚不存在的路径并移除记录；open 释放后创建零字节文件，invalid-start 分支关闭但不 unlink，留下孤儿暂存文件。

复核确认：v7 SHA256SUMS/截图/时间链、cap、404、校验、删除、离线均成立；byte-range resume 仍不阻塞 E，属 D。

### 10.2 v8 尝试与停止原因

- 已尝试 v8 源码：attempt generation、cancel 同步 `cancelling`、finalize 每个 await 复查、rollback 先移文件再删条目、`removeEntriesOnly` 设想等；signed `dc895ae3…`、unsigned `76bda817…`、源码 `fb87ed1c…`。
- 代码级复核仍判定 **RACES_OPEN**（rollback await 内 attempt 变化、旧 handleStreamEnd 无条件 delete、completing 阻塞新 attempt、open 取消孤儿文件）。继续逐点补丁已出现“修一个、暴露下一个”的循环。
- 因此 **v8 未安装、未重拍证据**；当前设备仍安装 v7 `acadd4a2`，`M2-download.md` 的 14 图为 v7。**不得把 v8 写成已验收**，也不得把 v7 写成 PASS。

### 10.3 下一步（设计级，不再逐点补丁）

1. 为每个下载 id 引入串行化操作队列/互斥（至少覆盖 start 的临界段、finalize 全段、pause/cancel/retry/remove），让 finalize 与 pause/cancel 不可能交错；长传输本身不持锁。
2. finalize 的 rollback 使用**只删元数据不删文件**的 library API，并在每个 await 后重新确认 ownership；旧 attempt 只能放弃，不能清理新 attempt 的文件/条目。
3. `handleStreamEnd` 只在 `streams.get(id) === job` 时删除 map；`completing` 按 attempt 分键或由串行队列替代。
4. 重新构建/安装/重拍 14 图，并做一轮完整独立复核；在此之前 L-19 保持 **blocked**，不得宣称 PASS/断点续传/后台下载。

## 11. 设计级修复（v9–v14）与代码复核（2026-11-15）

- v9 引入 per-id `acquireLock`：pause/cancel/resume/retry、finalize 全段、handleStreamEnd close 串行化；长传输不持锁。
- v10 增加 `failing`（失败清理期间阻止 start/retry）、`pauseRequested`（暂停在 finalize 前生效）、cancel 清理 library 条目。
- v11 修复 retry 重叠与 moveIntoOffline copy-fallback 的 staging 路径/条目。
- v12–v14 修复 pause rollback 误删唯一 offline 副本、leftover staging 重试、remove 与 retry 竞态。
- 代码级复核（v14，source `38904bb5`，unsigned `38562c8a`）判定 **RACES_CLOSED，无 P1**；残余 1 个 P2：staging unlink 在 cancel/remove 连续失败时，记录删除后不再重试清理，filesystem 恢复后可能留下未跟踪暂存副本。
- v14 signed `5c4ca6cc` 已于 18:41:39 安装并重拍 14 图；完整证据复核待做。**在完整复核前，v14 仍不是 PASS**；断点续传/D 级限制不变。

## 12. v14 完整证据复核（Codex）与文档修正（2026-11-15）

- 首次完整复核 **BLOCK**：P1 不是新竞态，而是 **源码/证据绑定**——文档写 `acquireLock` 覆盖 start，但 start 本身不持锁；声明的源码聚合哈希无口径。复核者还发现 P2 描述错误（resume 32 KB 而非 24 KB、resume URL/时间、暂停矩阵仍写 v6/89%、删除计数混用旧 JSON）。
- 修正：
  - 明确源码指纹口径：`find entry/src -type f -print0 | sort -z | xargs -0 sha256sum | sha256sum` = `38904bb5…`，并说明不是单文件哈希。
  - 文档改为“锁覆盖 pause/cancel/resume/retry/finalize/stream-end；start 由 cancelling/failing/pauseRequested + startStillValid 保护，不持锁”。
  - §3.4/表格改为 resume 32 KB、`/dav/pause.mp4?resume=14` 19:03:32/19:05:35、暂停 3%；删除统一引用 v14 `delete2-*`（6→5/4→3/4→3）。
- 未重拍/未改代码；v14 HAP/14 图不变。P2 staging 清理仍为残余，复核者明确不阻塞 E。
- **待再次完整复核**；通过前仍是 E 候选，不是 PASS。

## 13. v14 完整复核结论（PASS_WITH_NOTES）

- 独立复核（Codex）**PASS_WITH_NOTES for E**：P0 无、P1 无；源码指纹口径可复现 `38904bb5`；锁覆盖 pause/cancel/resume/retry/finalize/stream-end，start 由 cancelling/failing/pauseRequested + startStillValid 保护（文档已与代码一致）。
- 证据复核：29/29 SHA256SUMS；signed/unsigned HAP 哈希/大小一致且 ZIP 共享条目一致；14 图尺寸/字节/SHA-256 全匹配且时间晚于 18:41:39 安装；cap、pause 3%→resume 1%/200、两次 404、校验两次 GET failed、HLS/`%74oken` 拒绝、delete2 6→5/4→3/4→3、重启、离线 curl 000/exit 7 + 0:01/0:30 均支持。
- 残余 P2：staging 连续 unlink 失败后清理无后续触发；敏感参数有界过滤；UI/产品限制（无批量/重新下载、后台冻结等）。复核明确 **P2 staging 不阻塞 E**。
- byte-range resume 不阻塞 E：两次 `resume=14` 均为 200，截图 3%→1%；Range/206 仍属 D 未验收。
- 结论：**L-19 E 级 PASS_WITH_NOTES**；D/C、后台/杀进程/1GB/真实断网/磁盘满/切网、DRM 解密均未验收，不得对外宣称。
