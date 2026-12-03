# W2-F4+F5 应用壳 / 媒体库 / 文件 / 设置 / 主题 / i18n 证据

> 任务: F4 媒体库/文件/历史/继续/收藏/播放列表 + F5 设置/主题/深浅色/i18n/动效分级
> 状态: **ready_for_review（E 级，模拟器）**；phone 横屏、2in1、部分交互复跑未验收
> 日期: 2026-11-11
> 设备: phone `127.0.0.1:5555`（Mate 90 Pro，1280x2832，API 26）；tablet `127.0.0.1:5557`（MatePad Pro 13，2880x1920，density 320，API 26）；foldable `127.0.0.1:5559`（Mate X7，折叠 1080x2444 / 展开 2416x2210，API 26）
> 证据等级: **E（模拟器真实构建/安装/交互/截图）**；D/C（真机、折叠悬停、2in1、性能、后台）全部未验收
> 边界: 本 worker 未修改 `pages/PlayerPage.ets`、`engine/**`、`features/player/**`、`thirdparty/**`、`scripts/native/**`；未改 `main_pages.json`。F2 并行修改的 PlayerPage 消费了本 worker 的 `PlaybackHandoff` API（见 §3.4），最终 HAP 包含 F2 代码。

## 1. 结论

- **应用壳自适应**：<840vp 底部 Tabs，>=840vp 侧轨（rail）；折叠屏按窗口宽度归类（折叠 345vp = phone bottom 布局，展开 707vp = bottom 布局）；窗口 `windowSizeChange` 驱动，未使用设备型号判断。tablet 侧轨/设置页与 foldable 两种形态均截图。
- **媒体库/文件**：DocumentViewPicker 真实导入成功（browse → 下载管理器 → `sample_long.mp4`，72s/1.44MB）；rawfile 示例导入成功；沙箱复制、`.part` 清理、去重、AVMetadataExtractor 时长/分辨率、AVImageGenerator 缩略图、列表/网格、搜索、收藏、继续观看、播放列表创建/加入、多选加入均实测；持久化 JSON 跨进程重启保留。
- **点击播放链路**：点击媒体项后 `LibraryPlayback.launch` 写入队列并 `router.pushUrl('pages/PlayerPage')`；F2 的 PlayerPage 调用 `consumeLibraryPlayback()/openItem()`，日志 `LIBRARY request items=...` 后进入 `playing`；返回后媒体库状态保留。**本 worker 未启动第二个引擎，也未编辑 PlayerPage。**
- **续播/历史**：F2 在 PlayerController listener 中调用 `LibraryPlayback.reportProgress()`；实测播放 35s 后返回，JSON 记录 `positionMs=35038, durationMs=72000, completed=false`，媒体库出现“继续观看”卡片与进度条；暂停/退出强制 flush，回退由 F2 的 `saveNow()` 调用。
- **设置/主题/i18n**：主题跟随系统/浅色/深色即时切换并写入 preferences；深/浅色截图；默认倍速、自动续播、显示继续观看、减少动效、字幕占位、清理历史/缩略图确认框、版本、开源许可摘要、权限说明均实现。中文（base）+ 英文（en_US）资源；语言切换提示“下次启动完全生效”（未伪造即时全量刷新）。
- **权限**：HAP 仅声明 `ohos.permission.INTERNET`（既有）与 `ohos.permission.FILE_ACCESS_PERSIST`（system_grant/normal）；未声明 `READ_IMAGEVIDEO`/`READ_AUDIO`/`READ_DOCUMENT`/`MANAGE_FILE`/`FILE_ACCESS_MANAGER` 等受限权限。
- **未伪造**：photo/audio picker 在模拟器无媒体、folder 导入的 Document URI `listFile` 支持性、phone 横屏、2in1、英文界面截图、清理/删除/重命名等交互复跑因共享设备被其他 worker 抢占未完成，均明确标未验收。

## 2. 改动文件

新增（均在本任务边界内）:

- `entry/src/main/ets/data/LibraryRepository.ets`
- `entry/src/main/ets/data/SettingsRepository.ets`
- `entry/src/main/ets/features/library/ImportService.ets`
- `entry/src/main/ets/features/library/MetadataService.ets`
- `entry/src/main/ets/features/library/PlaybackHandoff.ets`
- `entry/src/main/ets/features/library/Formatters.ets`
- `entry/src/main/ets/features/library/FilesView.ets`
- `entry/src/main/ets/features/library/components/MediaCard.ets`
- `entry/src/main/ets/theme/Tokens.ets`
- `entry/src/main/ets/pages/LibraryPage.ets`（`@Component`，由 Index 嵌入）
- `entry/src/main/ets/pages/SettingsPage.ets`（`@Component`，由 Index 嵌入）
- `entry/src/main/resources/en_US/element/string.json`（英文 i18n，新增 locale 目录）
- `docs/evidence/screenshots/F4F5/*.png`
- 本文件

修改:

- `entry/src/main/ets/pages/Index.ets`（重写为自适应壳层；原 F1 入口按钮移除）
- `entry/src/main/resources/base/element/string.json`、`color.json`、`float.json`
- `entry/src/main/resources/dark/element/color.json`
- `entry/src/main/module.json5`（仅新增 `ohos.permission.FILE_ACCESS_PERSIST`，用于 Document URI 持久授权尝试；非受限权限）

未修改:

- `entry/src/main/ets/pages/PlayerPage.ets`、`entry/src/main/ets/engine/**`、`entry/src/main/ets/core/player/**`、`entry/src/main/cpp/thirdparty/**`、`scripts/native/**`
- `entry/src/main/resources/base/profile/main_pages.json`（未新增/删除路由；PlayerPage/Probe/SurfaceLease 保持）
- `pages/HomePage.ets` 未创建：壳层由 Index 承担，删除不必要的空页

## 3. 实现要点

### 3.1 应用壳（Index.ets）

- `window.getLastWindow()` + `window.on('windowSizeChange')`，px→vp；`<840vp` 底部 Tabs，`>=840vp` 侧轨；断点常量在 `theme/Tokens.ets`（600/840）。
- 四个 Tab：媒体库 / 文件 / 网络 / 我的；网络页只做 WebDAV/SMB/DLNA “未实现”占位，不发起请求、不收集凭据；我的页直接渲染 SettingsPage。
- 电话/折叠折叠宽度走底部 Tabs；tablet/2in1 宽窗口走侧轨；折叠展开 707vp 仍为底部 Tabs（按任务“折叠屏按 phone + 响应式”），未用型号判断。
- Tab 内容保持组件状态；`TabsController.changeIndex` 支持媒体库空态“导入”跳到文件页；`onOpenFiles` 回调。
- 深/浅色跟随系统；设置页可覆盖为浅/深；播放页仍由 F2 保持深色，本 worker 未改。
- 触控目标 ≥44vp（Tab 56/64vp、按钮 44vp、卡片整行可点）；tab 有 `accessibilityText`；卡片 `accessibilityGroup/accessibilityText`；装饰文本不进入焦点。

### 3.2 数据与持久化

- `LibraryRepository`：单例；`filesDir/library.json`（版本 1），写入 `.tmp` + fsync + rename，rename 失败先删旧再重试；读取失败将坏文件重命名为 `.corrupt` 并以空库启动。
- 数据：`MediaEntry`（id/title/fileName/sandboxPath/sourceUri/mediaType/size/mtime/durationMs/width/height/dateAdded/lastPlayed/positionMs/completed/favorite/missing/sourcePersisted/metadataState/thumbPath）+ `Playlist`（id/name/时间戳/itemIds）。
- 进度：`updateProgress` 完成阈值 95%；完成时 position 归零保留 completed；`clearHistory` 仅清进度/最近播放，保留媒体/收藏/列表。
- 缩略图：`filesDir/thumbnails/<id>.jpg`；清理按钮删除文件并重置 metadataState，随后按需重建。
- `SettingsRepository`：preferences `hyplayer_settings`，键 `appearance.theme`、`appearance.language`、`appearance.reduceMotion`、`playback.defaultSpeed`、`playback.autoResume`、`library.continueWatching`、`library.view`、`library.sort`；`initSync` 在首帧前应用主题；`setColorMode` 应用；语言使用 `i18n.System.setAppPreferredLanguage`（下次冷启动完全生效）。
- 不存凭据；无网络源；无明文密码/Token。

### 3.3 导入管线

- `DocumentViewPicker`（FILE/FOLDER）→ `persistPermission` 尝试（失败仅记录，不影响沙箱复制）→ 逐文件 `fs.open(uri, READ_ONLY)` → 1MB 分块复制到 `filesDir/media/YYYY-MM/<id>_<safeName>.part` → fsync → rename → 入库 → 异步元数据/缩略图。
- 取消标志在每 1MB 块检查；取消/失败删除 `.part`；复制后 size 校验；空间检查 `statfs.getFreeSize(filesDir)`（预留 100MB）；重复按 fileName+size 或 sourceUri+size 跳过。
- `PhotoViewPicker`（VIDEO_TYPE，`isOriginalSupported=true`）与 `AudioViewPicker`（max 50）只做选择后复制；`fs.open` 失败时任务显示“系统图库 URI 无法直接复制，请改用文件导入”，不假成功；不申请媒体库读权限。
- 文件夹：选择目录后 BFS `listFile`，深度 ≤8、文件上限 300，按后缀过滤后扁平导入；`listFile` 失败时显示失败，不伪造；不做目录树 UI。
- rawfile 示例：`resourceManager.getRawFileContent('probe_local.mp4')` 经同样的沙箱/元数据/缩略图路径导入，UI 标注“示例媒体”。
- 元数据：`createAVMetadataExtractor` + `fs.dup` fd；`duration/videoWidth/videoHeight`；视频封面 `AVImageGenerator.fetchScaledFrameByTime(1s, CLOSEST_SYNC, 320x180)` + `ImagePacker` JPEG；音频尝试 `fetchAlbumCover`；失败保留占位，不阻塞入库。
- 所有 fd 独立 dup、finally release/close；缩略图 `.tmp` 未单独使用（直接写目标，失败清理）。

### 3.4 播放 handoff（与 F2 的契约）

- `LibraryPlayback.launch(entries, clicked)`：
  - 检查沙箱文件存在，缺失标记 missing；
  - 构造 `PlaybackLaunchRequest { items: [{id,title,path,durationMs,startPositionMs}], index, defaultSpeed }`；
  - 同时写入模块级 pending + `AppStorage['library.playback.pending']`；
  - `router.pushUrl({url:'pages/PlayerPage', params:{from:'library',pending:true,index,queueSize}})`。
- F2 PlayerPage 实际集成（只读确认，本 worker 未编辑）：
  - `LibraryPlayback.consume()` → `openItem()`（打开 fd、`MediaSpec.fd`）→ `controller.setQueue([item],0)` → `controller.openItem`；
  - listener 中 `LibraryPlayback.reportProgress(snapshot, force)`；退出/隐藏 `saveNow`。
- `reportProgress` 是普通 listener 消费者：节流 5s，force 时立即写；`ENDED` 或 position ≥95% 标 completed；不修改 PlayerController 语义。
- 每次 handoff 的 fs.File 由 PlayerPage 的 `OpenedPlaybackItem.close()` 释放；本 worker 不启动第二个 PlayerController/AVPlayer。

### 3.5 媒体库 UI

- 列表/网格；网格列数按窗口宽度 2/3/4/5/6；搜索 180ms 防抖（标题/文件名，大小写不敏感）；排序最近添加/名称/时长/大小/最近播放；筛选全部/最近播放/继续观看/收藏/播放列表。
- 继续观看：position ≥30s、<95%、未完成、未缺失；Horizontal 卡片，宽 180vp，进度条；最多 6 项。
- 收藏：星标一键切换，JSON 持久化；多选模式长按进入，支持加入播放列表/删除/退出；卡片 key 包含 thumbPath/metadataState/duration/position/favorite/missing，避免元数据/进度到达后卡片不刷新。
- 播放列表：新建/重命名/删除（确认框）/详情/播放全部/移出条目；加入播放列表时逐个去重；删除列表不删媒体。
- 空态区分：全库空/搜索空/最近空/继续空/收藏空/播放列表空；空态有导入入口（跳文件 Tab）。
- 删除条目：仅删沙箱副本与缩略图，源文件不动；从播放列表移除引用。
- 视觉：列表/网格无横向溢出；长标题/文件名省略；手机 345vp 折叠下搜索占位文本省略；平板列表行较宽但无溢出（见剩余风险）。

### 3.6 设置/主题/i18n

- 外观：主题跟随系统/浅色/深色；语言跟随系统/简体中文/English；减少动效开关（关闭列表入场淡入）；语言提示下次启动完全生效。
- 播放：默认倍速 0.5/0.75/1.0/1.25/1.5/2.0x；自动续播；显示继续观看；字幕设置占位（灰显，“即将支持”）。
- 存储：媒体/收藏/播放列表计数；清理播放历史（确认框）；清理缩略图缓存（确认框 + 按需重建）。
- 关于：版本（bundleManager 自取 1.0.0）、开源许可摘要（FFmpeg/libsmb2/libcurl/OpenSSL/zlib，含“门禁未关闭/非合规声明”）、权限说明、内部测试说明。
- 未做网络/投屏/解码器开关；网络页占位。
- token：base/dark 颜色、float 间距/圆角/字号、`theme/Tokens.ets` 断点/动效；动画仅页面淡入（220ms）与少量状态过渡，无播放态重特效。
- i18n：base 中文、`en_US` 英文；覆盖主要页面/设置/空态/错误文案/无障碍文案；动态错误用 key 映射。

## 4. 构建 / 签名 / 安装

```bash
cd E:/work/project/hy-player
source scripts/env.sh
hvigorw assembleHap --mode module -p product=default -p buildMode=debug --no-daemon
OHOS_SIGN_KEYSTORE_PWD=<redacted> scripts/sign-debug.sh
hdc -t 127.0.0.1:5555 install -r entry/build/signed/entry-default-signed.hap
hdc -t 127.0.0.1:5557 install -r entry/build/signed/entry-default-signed.hap
hdc -t 127.0.0.1:5559 install -r entry/build/signed/entry-default-signed.hap
```

- 最终构建: `BUILD SUCCESSFUL`（2026-11-11 10:46）
- unsigned: `entry/build/default/outputs/default/entry-default-unsigned.hap`，2,692,723 B，SHA-256 `c5758bc4bd00069161cebdfee7a4518ee3daf0c1afb2a0f46af33616faeaf606`
- signed: `entry/build/signed/entry-default-signed.hap`，2,736,468 B，SHA-256 `68b6baac483c48ad5066a25ff17a934f9d3db9cc7452736819e30907763ac3d0`
- `verify-app success`；phone/tablet/foldable 安装 `install bundle successfully`（最终 10:46 构建于 10:48 前后重新安装）
- HAP `module.json` requestPermissions 仅:
  - `ohos.permission.INTERNET`（既有 F1 声明）
  - `ohos.permission.FILE_ACCESS_PERSIST`（system_grant/normal，用于 Document URI/目录持久授权尝试）
- 未声明 `READ_IMAGEVIDEO`、`READ_AUDIO`、`READ_DOCUMENT`、`MANAGE_FILE`、`FILE_ACCESS_MANAGER`、`WRITE_IMAGEVIDEO`。
- `main_pages.json` 未变（Index/PlayerPage/ProbePage/SurfaceLeasePage）。

## 5. 实测矩阵

| 用例 | 方法 | 结果 |
|---|---|---|
| 应用壳 phone | 竖屏 1280x2832 | 底部 Tabs、搜索/筛选/网格、空态/列表；见截图 |
| 应用壳 tablet | 2880x1920，density 320（≈1440vp） | 侧轨（BarMode.Scrollable，条目居中成组）+ 内容区；设置页居中 max 840vp；见截图 |
| 应用壳 foldable 折叠 | 1080x2444（≈345vp） | 底部 Tabs；搜索占位省略；见截图 |
| 应用壳 foldable 展开 | 2416x2210（≈707vp） | 底部 Tabs、两列内容；见截图（该截图来自 09:38 构建；折叠布局不受后续网络顶对齐/rail 修改影响） |
| phone 横屏 | 未执行 | **未验收**：E0.5 记录 `Emulator -rotation` 会使实例停止，DMS 调试旋转被禁用；共享设备被 benchmark 占用，未重试 |
| 2in1 | 未执行 | **未验收**：2in1 镜像未下载，无 AVD（E0.5 事实） |
| 示例 rawfile 导入 | Files → 导入示例媒体 | 成功；metadata `duration=5055ms 960x540`，thumbnail generated；Files 显示“完成 1”，媒体库出现缩略图 |
| Document Picker 真实导入 | hdc push `sample_long.mp4` 到 `/storage/media/100/local/files/Docs/Download` → 导入文件 → 浏览 → 下载与接收 → 下载管理器 → 选择 | 成功；metadata `duration=72000ms 320x180`、thumbnail；沙箱文件 1,440,514 B；JSON `sourcePersisted=false`（persistPermission 在模拟器未成功，但沙箱副本可播） |
| Picker 空/取消 | 打开导入文件 | Picker 打开，`最近` 无文件；关闭无副作用；未把空结果当成功 |
| 文件夹导入 | 代码实现 BFS/listFile + 扁平复制 | **未验收**（模拟器未执行；Document URI `listFile` 支持性风险保留） |
| 相册/音频导入 | PhotoViewPicker/AudioViewPicker 代码 | **未验收**（模拟器无媒体；失败路径会明确提示，不伪造） |
| 列表/网格 | 顶部按钮切换 | 成功；网格 2 列 phone、平板多列；偏好 `library.view` 持久化 |
| 搜索 | 输入 `zzz` / `sample` | `zzz` 空态“没有匹配的媒体”；`sample` 命中 `sample_long`（按 fileName）；180ms 防抖 |
| 收藏 | 点星标 | UI 立即变化；JSON `"favorite":true`；重启后保留 |
| 继续观看 | 播放 sample_long 35s 后返回 | JSON `positionMs=35038, durationMs=72000, completed=false`；媒体库出现“继续观看”卡片和进度条（截图） |
| 退出 flush | 播放 5s 后返回 | JSON `positionMs=6556`；无 `.part` 残留；进程重启后 `library loaded items=2 playlists=1` |
| 播放 handoff | 点媒体项 | PlayerPage 日志 `LIBRARY request items=1 index=0 title=示例视频`；`open item id=...` → `playing`；首帧、2 轨；返回媒体库状态保留 |
| 播放进度 | 播放中 timeUpdate + 退出 | `LibraryPlayback.reportProgress` 写库；F2 `onPageHide/aboutToDisappear` `saveNow`；5s 节流 + force |
| 多选 | 长按条目 | 进入多选，底部“已选 1 项 / 加入列表 / 删除 / 退出多选” |
| 播放列表创建/加入 | 多选 → 加入列表 → 新建 → 输入 TestList → 创建 | JSON `[("TestList", ["mmwaqmgi31mq"])]`；播放列表卡显示 1 项；详情显示“播放/重命名/删除/移出播放列表” |
| 播放列表重命名/删除 | 代码实现 + 确认框 | **未验收**（共享设备被 benchmark 抢占，未完成交互复跑） |
| 多选删除 | 代码实现 + 确认框 | **未验收**（同上） |
| 设置主题 | 跟随系统/浅色/深色 | 即时切换；preferences `appearance.theme=dark`；深/浅色截图；无重启 |
| 默认倍速/开关 | Select/Toggle | UI 正常，prefs 写入；未在播放端强制应用（handoff 携带 defaultSpeed，F2 记录但未实测变速） |
| 字幕占位 | 设置页 | 灰显“字幕设置即将支持”，无可用开关 |
| 清理历史/缩略图 | 确认框代码 | **未验收**（确认框/删除代码已实现；共享设备抢占未执行最终点击） |
| 关于/许可 | 设置 → 开源许可 | 覆盖层显示组件/许可证/门禁未关闭声明；版本 1.0.0；权限说明 AlertDialog |
| i18n | base 中文 + en_US 英文；语言选择 | 资源/切换入口实现；切换提示下次启动完全生效；**英文界面截图未取得**（共享设备抢占） |
| 持久化重启 | force-stop/start | JSON 2 项/1 播放列表加载；prefs 主题/视图保留；缩略图路径保留 |
| 权限合规 | HAP module.json + PermissionDefinitions | 无 READ_IMAGEVIDEO/READ_AUDIO；仅 INTERNET + FILE_ACCESS_PERSIST |
| 视觉 | 逐张检查截图 | 无横向溢出；长文本省略；手机折叠搜索占位省略；tablet 列表行较宽但无溢出；设置深色对比度可读 |

### 5.1 关键日志/JSON

```text
ImportService/MetadataService:
metadata id=mmwaqmgi31mq duration=5055ms size=960x540 rawDuration=5055
thumbnail generated id=mmwaqmgi31mq
metadata id=mmwbf8fqr15cn duration=72000ms size=320x180 rawDuration=72000
thumbnail generated id=mmwbf8fqr15cn
```

```text
PlayerPage/PlayerController:
LIBRARY request items=1 index=0 title=示例视频 pathTail=mgi31mq_sample_video.mp4
open item id=mmwaqmgi31mq start=0ms source=fd:40 off=0 len=1128375
engine state=prepared / READY + wantsPlay => play / first frame / playing / tracks=2
```

```json
{"version":1,"items":[
 {"title":"sample_long","fileName":"sample_long.mp4","durationMs":72000,"size":1440514,
  "sandboxPath":"/data/storage/.../media/2026-11/mmwbf8fqr15cn_sample_long.mp4",
  "thumbPath":"/data/storage/.../thumbnails/mmwbf8fqr15cn.jpg","completed":false},
 {"title":"示例视频","fileName":"sample_video.mp4","durationMs":5055,"size":1128375,
  "favorite":true,"completed":true}
],"playlists":[{"name":"TestList","itemIds":["mmwaqmgi31mq"]}]}
```

## 6. 截图（`docs/evidence/screenshots/F4F5/`）

所有截图为设备 `uitest screenCap` 后 `hdc file recv` 的真实 PNG；系统状态栏左上角的 `U2 Benc`/`Telegram`/`Bridge S` 是模拟器“返回上一应用”胶囊/其他 worker 的 benchmark，不是本应用 UI。

| 文件 | 分辨率 | 内容 | SHA-256 |
|---|---:|---|---|
| `F4F5-phone-portrait-library-empty-light.png` | 1280x2832 | 媒体库空态、底部 Tabs | `5a3ea5ce07445c2c228c7b890ac7ab7842d9f95a1b96e497a2c9f56a8a50bbc9` |
| `F4F5-phone-portrait-library-final-light.png` | 1280x2832 | 最终 HAP 启动，2 项网格、收藏星标 | `e6314a8c5b3bd7c068f9e01fa65000f880af883bbb61a530d2dc4ae1c75b6b64` |
| `F4F5-phone-portrait-library-continue-light.png` | 1280x2832 | 继续观看卡片 + 进度条 + 主网格 | `393c4ef006cc9fe37545897c60334856bc53a59183d7c233a2a1b07e2b128fa9` |
| `F4F5-phone-portrait-library-dark.png` | 1280x2832 | 深色媒体库、2 项网格 | `397347fe1f5ae9135119d2aab33fa48d6428de4c5c2bac2e90020d01f1937f6c` |
| `F4F5-phone-portrait-library-grid-light.png` | 1280x2832 | 网格视图、单卡片 | `b9ecbafd27708f6f2f8ba0f6df734c769530c622f0db91fcdb5c8c8f74c93abc` |
| `F4F5-phone-portrait-search-empty-light.png` | 1280x2832 | 搜索无结果空态 | `bac73b73baf6173fc964b3b6aa20f7dafac27daa3275321c42c06ad7a79fe423` |
| `F4F5-phone-portrait-search-hit-light.png` | 1280x2832 | 搜索 `sample` 命中（键盘展开，系统输入法隐私弹窗已同意） | `ffcbccfbe04986f55799ad4225e78230a92070c46a9aa5b0335b572dbcf23946` |
| `F4F5-phone-portrait-files-empty-light.png` | 1280x2832 | 文件页导入入口/空态 | `479bde922dc30565770492615b22b8f7c5bc112d56b9f8f9ab15f3e710858f95` |
| `F4F5-phone-portrait-files-import-light.png` | 1280x2832 | 示例导入完成、导入摘要 | `92cb966118d30e23d1a5bd3c2e5bf19ec902cdfa249bac763351b8ab03ebe6e1` |
| `F4F5-phone-portrait-playlists-light.png` | 1280x2832 | 播放列表页、TestList 卡片 | `f705d6f7ae0112500437c8a8b9ba209ad118bf64cf8004331940d4794f5f031e` |
| `F4F5-phone-portrait-playlist-detail-light.png` | 1280x2832 | 播放列表详情、播放/重命名/删除/移出 | `ff668ab0e128767788a291e5382d2f10fa1d28c7c071498e9a767da17551c3b3` |
| `F4F5-phone-portrait-settings-light.png` | 1280x2832 | 浅色设置页（主题/语言/播放/字幕占位） | `da1efa1e3c314d427b542e1cfb4309f2fa695e63169bcf87cfd003d8429ebb71` |
| `F4F5-phone-portrait-settings-dark.png` | 1280x2832 | 深色设置页 | `40e4414375363ad6ba399bd20587b43bdd7eca9e59143a19ea6e885c3760e110` |
| `F4F5-phone-portrait-settings-storage-dark.png` | 1280x2832 | 存储统计/清理入口/关于 | `affb0ac4c07123f1e427f43051832be91697bb35f8a65429411718234028f3e3` |
| `F4F5-phone-portrait-network-light.png` | 1280x2832 | 网络占位（“即将支持 WebDAV/SMB/DLNA”，未实现） | `39acd6851b61ae5aef01ac501604ba8a11f2d32f4251c82299aa775da5031243` |
| `F4F5-phone-portrait-player-from-library.png` | 1280x2832 | 点击媒体项进入 F2 PlayerPage 播放示例视频 | `a59596eb0e17b927dae89aeff58cda67cd2e2c0235ce006844dc313c28343b5a` |
| `F4F5-tablet-landscape-library-empty-light.png` | 2880x1920 | 平板侧轨 + 空态 | `6f699ab1ad3a0ad54f7257d43eabaec9c03e5b855efb4d12a7d015a828774007` |
| `F4F5-tablet-landscape-library-list-light.png` | 2880x1920 | 平板侧轨 + 单条媒体/进度条 | `34be0564af61349b15b746de191f51a706763973ce4f7db01a58d94fc2c8bc3e` |
| `F4F5-tablet-landscape-settings-light.png` | 2880x1920 | 平板侧轨 + 居中设置页/存储 | `40534d7dda65b7b1bfeb8338c6480e2046d710a01d8a9c5d0dd9c46637a46676` |
| `F4F5-foldable-folded-library-light.png` | 1080x2444 | 折叠态底部 Tabs + 单条媒体 | `196d99be7fa168d613b5082b9c98db06f144a3c74b92211b07bd46df6cc81f48` |
| `F4F5-foldable-unfolded-library-light.png` | 2210x2416 | 展开态响应式底部 Tabs + 列表 | `ed636ea6ad8cf9dd5e705843bba9abc4b1c0533f139c2ddeedb5b26e09fc7e37` |

截图构建说明:

- 多数功能截图来自 2026-11-11 09:20 / 09:38 构建；该构建与最终构建的差异仅为网络占位页顶对齐、卡片 key 刷新（同一 HAP 源码的后续小修）。
- `F4F5-phone-portrait-library-final-light.png` 来自最终 10:46 构建。
- `F4F5-phone-portrait-network-light.png` 是顶对齐修正前截图（卡片居中）；最终代码将同一卡片置于顶部，未重新截图（共享设备被 benchmark 占用）。
- `F4F5-foldable-folded-library-light.png` 来自 09:27 构建；折叠布局不经过侧轨/网络修改，功能一致。
- 未取得: phone 横屏、2in1、英文界面、foldable 深色、平板深色、平板/折叠的播放/设置复跑。

## 7. 未实现 / 未验收

1. **网络**：WebDAV/SMB/DLNA 仅为占位文本；没有网络浏览、凭据、SMB/WebDAV 播放代码；INTERNET 权限是 F1 既有声明，不代表已实现。
2. **投屏/字幕/AVSession/后台/PiP**：不在本任务范围，未实现；字幕设置仅占位。
3. **Photo/Audio picker 复制**：代码已实现；模拟器无媒体，未实测 URI 可读性；失败会明确提示并回退文件导入。
4. **文件夹导入**：代码实现 `listFile` BFS；Document URI 的 `listFile` 支持性未验证；失败会显示“无法读取文件夹”。
5. **清理播放历史/缩略图缓存、多选删除、播放列表重命名/删除**：UI/确认框/仓库方法已实现，但共享设备被 benchmark 反复抢占，未完成最终交互复跑；标未验收。
6. **英文界面视觉**：en_US 资源与切换入口已编译；未取得英文截图；语言按官方语义下次冷启动完全生效。
7. **phone 横屏 / 2in1**：见 §5，未验收；无伪造。
8. **性能**：1 万条滚动/搜索/缩略图/内存均为 D 项，未测试；本实现是 JSON 全量文件，非 RDB，不承诺 1 万条指标。
9. **大文件导入进度/取消**：分块与取消代码存在；未用大文件实测取消/空间不足/进程 kill 后 `.part` 清理。
10. **默认倍速应用**：handoff 携带 `defaultSpeed`，F2 日志记录但 PlayerPage 未实测按该倍速起播；设置持久化已验证。
11. **暂停/退出进度边界**：F2 调用 saveNow；实测 5s/35s 进度正确；未做大 seek/后台/异常退出注入。

## 8. 剩余风险

1. **共享模拟器干扰（已实际发生）**：5555/5557 被 `com.telegram.haos.benchmark`/U2 benchmark 反复抢占；09:49 观察到其他 worker 播放 sample_long 使其变成 completed，覆盖了本任务的续播状态。截图/日志按当时事实记录；复跑前必须确认设备空闲。
2. **FILE_ACCESS_PERSIST**：已声明（normal/system_grant），但 `persistPermission` 在模拟器返回失败（`sourcePersisted=false`）；媒体库仍依赖沙箱副本，不能据此宣称 Document URI 引用模式可用。
3. **JSON 存储**：全部媒体/进度/播放列表在一个 JSON 中，写入随条目增长；无 RDB 分页/索引/事务，1 万条/D 性能未承诺。
4. **缩略图队列**：串行生成，无 LRU/磁盘淘汰；大库首次导入会持续占用解码，未测并发。
5. **卡片刷新 key**：为避免 @Prop 元数据/进度不刷新，把 position/thumbPath 等放入 ForEach key；进度变化会重建卡片，条目很多时可能有额外开销（1 万条未测）。
6. **平板列表行宽**：侧轨下 list 行铺满内容区，视觉稀疏但无溢出；未做 max-width 内容栏（设置页已居中最宽 840vp）。
7. **PlaybackHandoff 契约**：F2 已消费并通过日志验证；若 F2 后续改 PlayerPage 的调用点，需要回归 `consume/openItem/reportProgress`。
8. **i18n 覆盖**：主要页面/设置/空态/错误有 en_US；系统级文案与 F2 播放页仍中文/其自身资源；语言切换依赖冷启动。
9. **深色 AMOLED**：应用壳深色为近黑（非纯黑 AMOLED）；播放页 AMOLED 留给 F2，本任务未实现独立 AMOLED 开关。
10. **无障碍**：基础 accessibilityText/44vp 已做；未做 TalkBack 全流程、焦点顺序逐项验证、大字体矩阵。

## 9. Reviewer 验证建议

1. 对照 §2 检查文件边界：确认未改 PlayerPage/engine/thirdparty/scripts/native；`git` 不存在，可用 mtime/哈希与 `main_pages.json` 核对。
2. 重新构建/签名/安装（§4），校验 signed SHA-256；`unzip -p ... module.json` 确认 requestPermissions 仅 INTERNET + FILE_ACCESS_PERSIST。
3. 手机 5555（确认无 benchmark 抢占）：
   - 冷启动 → 媒体库；空态“导入”跳文件页；Tabs 四页可切换；深浅色跟随系统；设置内切浅/深即时生效。
   - 文件页“导入示例媒体” → 完成/时长 0:05/缩略图；或按 §5 真实 Document Picker 选择 `sample_long.mp4`（若 reviewer 自行 push）。
   - 点条目 → PlayerPage 标题/首帧/播放；返回媒体库；播放 35s 后返回看“继续观看”与进度条。
   - 搜索 `sample`/`zzz`；星标收藏；长按多选 → 加入列表 → 新建 TestList；播放列表详情。
   - 点击“网络”确认只有占位，无网络请求；设置“开源许可”摘要。
4. 平板 5557：确认 >=840vp 为侧轨、设置页居中、无溢出；折叠 5559：折叠/展开均为底部 Tabs（展开 707vp）。
5. 抽查截图 §6：逐张确认非锁屏/非黑屏、无截断；系统返回胶囊/benchmark 文案不是应用 UI；phone landscape/2in1 不在清单中。
6. 未验收项按 §7 记录，不得用本证据签收 D/C 或网络/投屏/字幕功能。
