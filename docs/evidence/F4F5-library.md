# W2-F4-library 媒体库 / 文件 / 历史 / 收藏 / 播放列表证据

> 任务: W2-F4-library（Picker、沙箱导入、元数据/缩略图、列表/搜索/收藏/播放列表、历史/续播、播放 handoff）
> 状态: **partial / ready_for_review（E 级，模拟器）**。Picker 真实导入、列表/搜索/收藏/播放列表/历史/点击播放已实测；**续播实际起播位置受 F1 引擎 bug 阻塞**（见 §6）；Photo/Audio Picker 实际导入、完整横屏矩阵、平板/折叠错误态未验收。2026-11-12 UI fix 已重拍平板搜索（sample/zzz，HyPlayer 前台）、平板网格 6 列与播放列表空态 CTA，并修复 ForEach key/MetadataService 局部更新/FilesView 守卫。
> 日期: 2026-11-12
> 证据等级: **E（模拟器真实构建/安装/交互/截图）**；D/C（真机、2in1、性能、传感器旋转、真实相册/音频库）未验收。
> 边界: 本轮未修改 `pages/PlayerPage.ets`、`engine/**`、`features/player/**`、`thirdparty/**`、`scripts/native/**`、F2/F3 文件。当前 `PlayerPage` 对 `PlaybackHandoff` 的 import 与调用保持可用（只读复核）。
> 设备口径（按协调指令）:
> - phone 验收: `127.0.0.1:10001`，API 24，1280x2832（最终独立 HAP 已安装；本轮完成空态/示例导入冒烟）
> - tablet: `127.0.0.1:5557`，API 26，2880x1920（独立 HAP 已安装；截图来自同一 F4-library 源码的既有构建）
> - foldable: `127.0.0.1:5559`，API 26，折叠 1080x2444 / 展开 2210x2416（截图来自同一 F4-library 源码的既有构建）
> - `127.0.0.1:5555`，API 26，1280x2832：协调指令前用于 Picker/导入/交互主矩阵；协调后不再作为最终验收设备（F3 占用）。相关截图在 §7 明确标注实际设备/API。

## 1. 结论

- **真实 Document Picker 导入（5555 API26）**：通过系统文件选择器导入 `sample_long.mp4`（1,440,514 B，72,000 ms，320x180，缩略图生成）与 `sample_audio.mp3`（720,604 B，90,044 ms）。库内记录 `sourceUri=file://docs/storage/Users/currentUser/Download/...`、`sourcePersisted=true`、沙箱路径、大小、时长、指纹；沙箱副本位于 `filesDir/media/2026-11/`。未伪造 Picker 结果。
- **Picker 代码路径**：`DocumentViewPicker`（FILE 多选 max=100 / FOLDER）、`PhotoViewPicker`（VIDEO_TYPE，max=50，original）、`AudioViewPicker`（max=50）；未申请 `READ_IMAGEVIDEO`/`READ_AUDIO`。Document URI 尝试 `fileShare.persistPermission`，实测 `sourcePersisted=true`。Photo/Audio Picker 在模拟器可打开，但相册/音频库为空，未取得实际导入；内置 rawfile 按钮明确标注“非 Picker”。
- **导入管线**：1 MB 分块复制 → `.part` → fsync → rename；进度、取消、失败/取消清理 `.part`；空间预留 100 MB；重复检测；启动时递归清理遗留 `.part`；元数据/缩略图异步、失败保留占位。
- **媒体库 UI**：列表/网格、搜索（180 ms 防抖）、排序（最近添加/名称/时长/大小/最近播放）、筛选（全部/最近播放/继续观看/收藏/播放列表）、收藏、多选加入播放列表/删除、播放列表新建/重命名/删除/详情/移出、继续观看、缺失文件标记。上述均在 5555 实测。
- **持久化**：`filesDir/library.json`（版本 1，临时文件 + fsync + rename；损坏文件改名 `.corrupt`）；设置使用 preferences。冷启动后 `library loaded items=2 playlists=1`，收藏/播放列表/历史位置保留。
- **历史/续播**：`PlayerPage` 监听 `PlayerController` snapshot 并调用 `LibraryPlayback.reportProgress()`（5 s 节流，暂停/退出/ENDED 强制）；实测返回后 JSON 记录 `positionMs`，媒体库出现“继续观看”卡片。**但实际续播起播位置未生效**：handoff 正确传入 `start=31444ms`，`AvPlayerEngine.beginOpen()` 将其清零，播放从 0 开始；这是 F1 引擎内部 bug，超出本任务边界（详见 §6）。
- **点击播放链路**：媒体库/播放列表/继续观看点击 → `LibraryPlayback.launch()` 写 pending 队列 → `router.pushUrl('pages/PlayerPage')`；F2 `PlayerPage` 消费 `consume()/openItem()` 并 `setQueue([item],0)` + `openItem`；日志 `LIBRARY request ...` 与 `open item ...` 实测。返回后库状态保留。队列包含完整列表，但 PlayerPage 当前只打开被点击项（未修改 F2）。
- **权限**：最终 HAP `module.json` 为 `ohos.permission.INTERNET` + `ohos.permission.FILE_ACCESS_PERSIST` + `ohos.permission.KEEP_BACKGROUND_RUNNING`；其中 `KEEP_BACKGROUND_RUNNING` 由 F6 后台会话任务引入（`backgroundModes=["audioPlayback"]`），**不是 F4 引入，也未改回**；F4 未声明 `READ_IMAGEVIDEO`/`READ_AUDIO`/`READ_DOCUMENT`/`MANAGE_FILE`。
- **未伪造**：所有截图均为设备 `uitest screenCap` 后 `hdc file recv` 的真实 PNG；rawfile 导入在 UI 中明确标注“非 Picker”。10001 最终交互矩阵未完成，原因是设备 hdc 响应超时/被并行任务占用，已按 partial 记录。

## 2. 改动 / 交付

上一轮（2026-11-11 20:55 起）为**接续复核与收口**：

- 未新增/修改业务源码；复核已有 F4-library 实现（见 §3）与 HomePage/PlayerPage 集成，确认构建通过、接口未破坏。
- 新增本文件 `docs/evidence/F4F5-library.md`。
- 新增/刷新截图 `docs/evidence/screenshots/F4F5-library/*.png`（§7），删除 1 张重复的旧 `player-audio-resume-point` 截图。
- 独立构建/签名产物：`entry/build/f4lib/f4lib-signed.hap`（不依赖共享 `entry/build/signed`）。
- 清理测试临时文件（`_tmp/`、根目录临时视频副本）。

本轮 UI fix（2026-11-12 01:0x，W2-F4-library fix）:

- `pages/LibraryPage.ets`：`ForEach` key 去掉 `positionMs`，避免播放中每 5 s 重建全部卡片；通过 `onVisibleAreaChange` 在返回媒体库时刷新一次进度。播放列表空态 CTA 从“导入”改为“新建播放列表”，并在有播放列表时隐藏顶部重复按钮；播放列表详情空态移除导入 CTA。
- `features/library/MetadataService.ets`：元数据提交前重新读取 live entry，只合并 `durationMs/width/height/thumbPath/metadataState`（缺失态单独标记），避免旧克隆 `updateEntry` 覆盖播放/收藏/历史。
- `features/library/FilesView.ets`：`playEntry` 增加字幕/其他类型与缺失文件拦截，与 `LibraryPage` 一致。
- 平板网格沿用 `libraryGridColumns`（2880px/1440vp → 6 列），本次用 6 个真实导入条目重拍验证；播放列表网格同样 6 列。
- 独立构建/签名：`entry/build/f4fix/f4fix-signed.hap`；安装到 5557 后重拍平板搜索/网格/播放列表截图。
- 未修改 `engine/**`、`pages/PlayerPage.ets`、`features/player/**`、F3/F6 文件；未改权限清单。

已有实现文件（本轮修改了 LibraryPage/MetadataService/FilesView，其余为复核范围）:

- `entry/src/main/ets/data/LibraryRepository.ets`
- `entry/src/main/ets/features/library/ImportService.ets`
- `entry/src/main/ets/features/library/MetadataService.ets`
- `entry/src/main/ets/features/library/PlaybackHandoff.ets`
- `entry/src/main/ets/features/library/Formatters.ets`
- `entry/src/main/ets/features/library/FilesView.ets`
- `entry/src/main/ets/features/library/components/MediaCard.ets`
- `entry/src/main/ets/pages/LibraryPage.ets`
- `entry/src/main/ets/pages/HomePage.ets`（Tabs 接入 LibraryPage/FilesView）
- `entry/src/main/ets/data/SettingsRepository.ets`（偏好项）
- `entry/src/main/ets/pages/PlayerPage.ets`（只读复核：`LibraryPlayback.consume/openItem/reportProgress/saveNow`）

未修改：`pages/PlayerPage.ets`、`engine/**`、`features/player/**`、`thirdparty/**`、`scripts/native/**`、F2/F3 文件。`main_pages.json` 未变（HomePage/SettingsPage 已注册；LibraryPage 由 HomePage 嵌入，无需单独路由）。

## 3. 实现要点（复核）

### 3.1 导入与权限

- `ImportService.pickDocuments(folderMode)`：`DocumentViewPicker`；FILE 模式 `maxSelectNumber=100`、后缀过滤（视频/音频/字幕）；FOLDER 模式 `DocumentSelectMode.FOLDER`，BFS `listFile`（深度 ≤8、文件 ≤300、扁平复制）。
- `pickPhotos()`：`PhotoViewPicker` + `PhotoViewMIMETypes.VIDEO_TYPE`，`maxSelectNumber=50`，`isOriginalSupported=true`。
- `pickAudio()`：`picker.AudioViewPicker`，`maxSelectNumber=50`。
- 每个 Document URI 尝试 `fileShare.persistPermission(READ_MODE)`；失败只记录，不影响沙箱复制。实测成功（`sourcePersisted=true`）。
- 复制：`fs.open(uri, READ_ONLY)` → `filesDir/media/YYYY-MM/<id>_<safeName>.part` → 1 MB 分块（每块检查取消）→ `fsync` → `rename`；失败/取消 `unlink` `.part`；启动 `cleanupPartFiles` 递归清理。
- 记录：`id/title/fileName/sandboxPath/sourceUri/fingerprint/mediaType/size/mtime/dateAdded`，元数据回填 `durationMs/width/height/thumbPath/metadataState`。指纹为 SHA-256(文件名|大小|mtime|sourceUri)，非全文件校验和。
- 重复：`fileName+size` 或 `sourceUri+size` 跳过；空间检查 `statfs.getFreeSize`，预留 100 MB。

### 3.2 元数据 / 缩略图

- `AVMetadataExtractor` + `fs.dup` fd：`duration/videoWidth/videoHeight`。
- 视频：`AVImageGenerator.fetchScaledFrameByTime(1s, CLOSEST_SYNC, 320x180)` + `ImagePacker` JPEG 80 → `filesDir/thumbnails/<id>.jpg`。
- 音频：尝试 `fetchAlbumCover()`；无封面保留类型占位。
- 所有失败非致命：`metadataState=2`，卡片显示类型占位；沙箱文件缺失标记 `missing`。

### 3.3 仓库 / 持久化

- `LibraryRepository` 单例：`filesDir/library.json`，`version=1`；写入 `.tmp` + fsync + rename，失败先删旧再重试；读取损坏改名为 `.corrupt`。
- `MediaEntry` 含收藏/进度/完成/缺失/缩略图/元数据状态；`Playlist` 含 `itemIds`。
- 进度：`updateProgress` 完成阈值 95%；完成时 `positionMs=0` 且 `completed=true`；`clearHistory` 只清进度/最近播放。
- 设置：`SettingsRepository` preferences `hyplayer_settings`；`library.view`、`library.sort`、`autoResume`、`continueWatching`、默认倍速等。

### 3.4 UI / 播放 handoff

- `LibraryPage`：列表/网格、搜索防抖、排序菜单、筛选 chips、继续观看横向卡片、多选底栏、播放列表网格/详情、创建/重命名/删除确认、移出列表。
- `MediaCard`：类型占位/缩略图/缺失徽标/进度条/收藏星标/多选勾选；44 vp 触控目标。
- `LibraryPlayback.launch(entries, clicked)`：检查沙箱文件存在（缺失标记）→ 构造 `PlaybackLaunchRequest {items,index,defaultSpeed}`（含 `startPositionMs`）→ 模块级 pending + `AppStorage['library.playback.pending']` → `router.pushUrl('pages/PlayerPage')`。
- `LibraryPlayback.reportProgress(snapshot, force)`：忽略 IDLE/READY 等非播放态，避免覆盖续播点；PLAYING/PAUSED/BUFFERING/SEEKING/ENDED 才写入；5 s 节流；ENDED 标完成。
- `PlayerPage`（F2，只读复核）：`consume()` → `openItem()`（`MediaSpec.fd`）→ `setQueue([item],0)` → `openItem`；listener 调 `reportProgress`；`onPageHide/aboutToDisappear` 调 `saveNow`；`OpenedPlaybackItem.close()` 释放 fd。

## 4. 构建 / 签名 / 安装

```bash
cd E:/work/project/hy-player
source scripts/env.sh
hvigorw assembleHap --mode module -p product=default -p buildMode=debug --no-daemon
cp entry/build/default/outputs/default/entry-default-unsigned.hap \
  entry/build/f4fix/f4fix-unsigned.hap
OHOS_SIGN_KEYSTORE_PWD=<redacted> bash entry/build/f4fix/sign-debug-local.sh \
  --unsigned entry/build/f4fix/f4fix-unsigned.hap \
  --out entry/build/f4fix/f4fix-signed.hap
hdc -t 127.0.0.1:5557 install -r entry/build/f4fix/f4fix-signed.hap
```

- 构建: `BUILD SUCCESSFUL in 47 s 924 ms`（2026-11-12 00:51，17 executed / 16 up-to-date；无 ERROR，仅有既有 deprecation/API 容量 WARN）。
- unsigned（本轮独立交付）: `entry/build/f4fix/f4fix-unsigned.hap`
  SHA-256 `d0b83b43673d7299242492c921b01995e9fcfa134fef4611dffbb72c54966aa2`
- signed（本轮独立交付）: `entry/build/f4fix/f4fix-signed.hap`
  SHA-256 `09e6f0f77ae5b93d54dfcb7a36b6cf677e549c21ca4b74491c12f650b8c26915`
- 签名脚本复制到 `entry/build/f4fix/sign-debug-local.sh`，`SIGN_DIR=entry/build/f4fix/signing`，未复用共享 `entry/build/signed` 或 `entry/build/signing`。
- `verify-app success`；5557 API26 安装返回 `AppMod finish`，新 HAP 已用于本轮平板截图。
- 上一轮 `entry/build/f4lib/f4lib-signed.hap`（SHA-256 `95f98daa...`）仍为历史产物，不代表本轮源码。
- HAP manifest: `deviceTypes=[phone,tablet,2in1]`；`requestPermissions=[INTERNET, FILE_ACCESS_PERSIST, KEEP_BACKGROUND_RUNNING]`；其中 `KEEP_BACKGROUND_RUNNING` 为 F6 引入（`backgroundModes=["audioPlayback"]`），F4 未新增/未移除；未声明媒体读取权限。

## 5. 实测矩阵

| 用例 | 设备/API | 方法 | 结果 |
|---|---|---|---|
| Document Picker 真实导入（视频） | 5555 / 26 | 文件页 → 导入文件 → 浏览 → 下载与接收 → 下载管理器 → `sample_long.mp4` | **PASS**；1,440,514 B / 72,000 ms / 320x180 / 缩略图；`sourcePersisted=true` |
| Document Picker 真实导入（音频） | 5555 / 26 | 同上选择 `sample_audio.mp3` | **PASS**；720,604 B / 90,044 ms；`sourcePersisted=true` |
| Document 多选 | 5557 / 26 | 下载文件夹一次勾选 5 个视频 → 打开 | **PASS**；完成 5 / 失败 0 / 跳过 0，5 条均 `sourcePersisted=true`；见 §7 grid 截图 |
| PhotoViewPicker | 5555 / 26 | 文件页 → 从相册导入视频 | 选择器打开（“所有视频/所有相册/已选 0/50/原图”）；模拟器相册为空，未导入；**未验收实际复制** |
| AudioViewPicker | 5555 / 26 | 文件页 → 导入音频 | 选择器打开（“选择音频/安全访问音频”）；模拟器音频库为空，未导入；**未验收实际复制** |
| rawfile 非 Picker 导入 | 10001 / 24、5555 / 26、5557 / 26、5559 / 26 | 文件页“示例视频/示例音频（非 Picker）” | PASS；UI 明确标注非 Picker；10001 库 JSON 记录 `sourceUri=rawfile:sample_video_75s.mp4` |
| 列表 / 网格 | 5555 / 26 | 顶部视图切换 | PASS；手机 2 列网格、列表行；偏好 `library.view` 持久化 |
| 搜索 | 5555 / 26 | 输入 `sample` / `zzz` | PASS；命中 2 项；`zzz` 显示“没有匹配的媒体”空态 |
| 收藏 | 5555 / 26 | 点星标 | PASS；`favorite=true` 持久化；收藏筛选显示 2 项 |
| 播放列表新建 | 5555 / 26 | 播放列表 → 新建 → `F4List` | PASS；JSON `playlists=[{name:"F4List",itemIds:[...]}]` |
| 多选加入播放列表 | 5555 / 26 | 选择 → 两项 → 加入列表 → F4List | PASS；`itemIds` 2 项 |
| 播放列表详情/移出/重命名/删除 | 5555 / 26 | 详情页/确认框 | 详情、播放、移出入口实测；重命名/删除代码与确认框存在，未完成最终交互复跑（**未验收**） |
| 多选删除 | 5555 / 26 | 选择缺失项 → 删除 → 确认 | PASS；条目/沙箱副本/缩略图删除，播放列表引用清理；3→2 项 |
| 缺失文件错误态 | 5555 / 26 | 删除沙箱副本 → 冷启动 | PASS；卡片显示“文件缺失”徽标；截图见 §7 |
| 点击播放 → PlayerPage | 5555 / 26 | 点媒体/播放列表播放 | PASS；日志 `LIBRARY request items=2 index=0` → `open item ...`；首帧/播放；返回后库状态保留 |
| 历史记录 | 5555 / 26 | 播放/seek 后返回 | PASS；JSON `positionMs=31444/34883/64591`，`lastPlayed` 更新；媒体库“继续观看”卡片出现 |
| 续播实际起播 | 5555 / 26 | 点“继续观看”卡片 | **FAIL（F1 引擎 bug）**：handoff `start=31444ms` 正确传入；`AvPlayerEngine.beginOpen()` 清零 `pendingStartMs`，实际从 0 播放；见 §6 |
| 冷启动恢复 | 5555 / 26 | force-stop → start | PASS；`library loaded items=2 playlists=1`；收藏/列表/进度/播放列表保留 |
| 10001 API24 空态 | 10001 / 24 | 清理数据 → 冷启动 | PASS；空态截图；独立 HAP 安装 |
| 10001 API24 示例导入 | 10001 / 24 | 文件页“示例视频（非 Picker）” | PASS；库 JSON 1 项，duration=75,000 ms，缩略图；**非 Picker** |
| 10001 API24 完整交互矩阵 | 10001 / 24 | 继续点击/搜索/收藏/播放列表 | **BLOCKED**：hdc 命令多次 60–180 s 超时，设备被并行任务占用；未完成，按 partial 记录 |
| tablet 适配 | 5557 / 26 | `f4fix` 独立 HAP，HyPlayer 前台 | PASS（视觉）；侧轨 + 内容区；2880px/1440vp 网格 6 列（6 条真实 Document Picker 导入）；搜索 `sample` 命中 6 项、`zzz` 空态；播放列表网格 6 列 |
| 播放列表空态 CTA | 5557 / 26 | 删除全部播放列表 | PASS；空态按钮为“新建播放列表”，顶部重复按钮隐藏；不再出现“导入” |
| 平板网格列数 | 5557 / 26 | 6 条导入后切网格 | PASS；6 列（列宽约 204.5vp），非 2 列；旧截图仅 2 条数据导致误读 |
| foldable 适配 | 5559 / 26 | 既有同源码构建截图 | PASS（视觉）；折叠/展开均底部 Tabs；空态/列表/收藏/播放列表/继续观看 |
| phone 横屏 | 5555 / 26 | 设置 → 显示（测试）→ 横屏 | PARTIAL；2832x1280；列表/搜索截图；收藏/播放列表/空态/错误未在横屏复跑 |
| 权限合规 | 最终 HAP | `unzip module.json` | PASS；INTERNET + FILE_ACCESS_PERSIST + KEEP_BACKGROUND_RUNNING（后者为 F6 引入，非 F4；F4 未声明媒体读取权限） |
| 真机 / 2in1 / 性能 / 传感器旋转 | — | — | **未验收**（D/C） |

### 5.1 关键库记录（真实 Picker 导入，5555）

```json
{"title":"sample_long","fileName":"sample_long.mp4","size":1440514,
 "durationMs":72000,"width":320,"height":180,
 "sourceUri":"file://docs/storage/Users/currentUser/Download/sample_long.mp4",
 "sourcePersisted":true,"metadataState":1,
 "sandboxPath":"/data/storage/el2/base/haps/entry/files/media/2026-11/..._sample_long.mp4",
 "thumbPath":"/data/storage/el2/base/haps/entry/files/thumbnails/....jpg"}
{"title":"sample_audio","fileName":"sample_audio.mp3","size":720604,
 "durationMs":90044,"sourcePersisted":true,"metadataState":1}
```

```json
{"playlists":[{"name":"F4List","itemIds":["...sample_long","...sample_audio"]}]}
```

### 5.2 关键日志（续播 / 播放 handoff）

```text
22:08:51.551 PlayerPage: LIBRARY request items=2 index=0 title=sample_long pathTail=dvqe1uni_sample_long.mp4
22:08:51.705 PlayerController: open item id=mmwc5dvqe1uni start=31444ms source=fd:44 off=0 len=1440514
22:08:52.402 PlayerController: engine state=prepared reason=USER source=sample_long
22:08:52.403 PlayerController: READY wantsPlay=true playIssued=false
22:08:52.538 PlayerController: first frame
```

引擎日志中**没有** `resume-position` / `seekDone`，与 §6 的 bug 一致。

## 6. 续播阻塞（F1 引擎 bug，超出本任务边界）

- 现象：`LibraryPlayback` 构造的 `PlaybackLaunchItem.startPositionMs=31444` 正确；`PlayerPage` → `PlayerController.openItem()` 日志 `start=31444ms` 正确；但实际播放从 0 开始。
- 根因（只读定位）:
  - `entry/src/main/ets/engine/AvPlayerEngine.ets` `open()` 中先执行 `this.pendingStartMs = Math.max(0, openOptions.startPositionMs)`，随后调用 `this.beginOpen(...)`；
  - `beginOpen()` 内又执行 `this.pendingStartMs = 0`（约第 881 行），把刚设置的续播点清零；
  - 因此 prepared 状态的 `else if (this.pendingStartMs > 0)` 分支永远不成立，`resume-position` seek 不会发生。
- 修复建议（F1 owner）：在 `beginOpen()` 之后再设置 `pendingStartMs`，或让 `beginOpen` 接收 `startPositionMs` 参数且不再无条件清零；需回归 `PlayerController.openItem/retry` 与 F2 续播。
- 本任务**未修改** `engine/**`（边界禁止），因此只记录为阻塞项，不宣称“续播播放已通过”。历史位置写入/继续观看卡片/重启恢复已通过。

## 7. 截图（`docs/evidence/screenshots/F4F5-library/`）

所有图片为设备 `uitest screenCap` 后 `hdc file recv` 的真实 PNG，未做内容编辑。部分旧截图状态栏左上角“Telegram/设置”胶囊是模拟器返回上一应用的系统 UI，不是应用内容；本轮重拍的 5 张平板截图已确认 HyPlayer 前台且无该胶囊。

| 文件 | 分辨率 | 设备/API | 内容 | SHA-256 |
|---|---:|---|---|---|
| `F4F5-library-phone-portrait-empty-light.png` | 1280x2832 | 10001 / 24 | 空态（最终独立 HAP） | `17a7ede3ed277d3d3b8b8f68785a4e16680861d4b8fd95c5247e7f149949097c` |
| `F4F5-library-phone-portrait-list-light.png` | 1280x2832 | 5555 / 26 | 列表、2 项真实 Picker 导入 | `4cf3a976583d769b459e25ae6c8387b3448364871d794bc6165d3192b08401aa` |
| `F4F5-library-phone-portrait-grid-light.png` | 1280x2832 | 5555 / 26 | 网格 2 列 | `fdb15694e5e15099770c482dab67eee306d25f6541ebc22ae1328aff282a10ec` |
| `F4F5-library-phone-portrait-search-light.png` | 1280x2832 | 5555 / 26 | 搜索 `sample` 命中 | `009f11c988080096bfb1ee6a9668a5a4186facface845f1d0d68d767ee14e505` |
| `F4F5-library-phone-portrait-search-empty-light.png` | 1280x2832 | 5555 / 26 | 搜索 `zzz` 空态 | `94f5d06d3c05c6253f8e4a182b045751894fc3b72bab3fff9f3349a669fc95f5` |
| `F4F5-library-phone-portrait-favorites-light.png` | 1280x2832 | 5555 / 26 | 收藏筛选 2 项 | `5c044320bff1e5979f7a6bca4c40b4c383ef9a46cdb82dfb3cbd720745c66a23` |
| `F4F5-library-phone-portrait-playlists-empty-light.png` | 1280x2832 | 5555 / 26 | 播放列表空态 | `0a0fddbd7e3ec14867b22f7df350f186350a267606e70efbcaadc77e0c0d4755` |
| `F4F5-library-phone-portrait-playlist-created-light.png` | 1280x2832 | 5555 / 26 | `F4List` 2 项 | `8b619336d2fee8f01d2974bccdea87b2ad630840a0bdb8449dcd257fac35b97f` |
| `F4F5-library-phone-portrait-playlist-detail-light.png` | 1280x2832 | 5555 / 26 | 详情/播放/移出 | `36f776733be4a74b331a7219d6e14df37986346ae3a33b0d148bf6b1920133bd` |
| `F4F5-library-phone-portrait-continue-light.png` | 1280x2832 | 5555 / 26 | 继续观看卡片 + 主列表 | `e43ccbef36116c13b1bbb1c22100d5b59e3a21ba330a7e0f89c430289981358f` |
| `F4F5-library-phone-portrait-error-missing-light.png` | 1280x2832 | 5555 / 26 | 删除沙箱副本后的“文件缺失”错误态 | `056e466debd6c7cb976920b4938f1f8c227d49240e1af09b4146745bdff6660f` |
| `F4F5-library-phone-portrait-player-video-light.png` | 1280x2832 | 5555 / 26 | 点击播放视频进入 PlayerPage | `1ac2a588d75bdc4f38118cea916d98cb35b6e102432ca8a5702c274f19157e58` |
| `F4F5-library-phone-portrait-player-audio-light.png` | 1280x2832 | 5555 / 26 | 音频播放 0:05/1:30 | `93cfeee26a8c7762670b2b9649574329970b6bfc37f88d0d8a5114534b26383d` |
| `F4F5-library-phone-portrait-files-video-imported-light.png` | 1280x2832 | 5555 / 26 | 文件页导入完成摘要 | `59914e69a872641a1e1830df4c613d9bb9d6069a6f7aadf08bf93a3413ae897c` |
| `F4F5-library-phone-portrait-picker-document-light.png` | 1280x2832 | 5555 / 26 | Document Picker 浏览/下载管理器 | `dfd5b1eea1dc26bd09f4c42f1d88f3ca73a344a1a501ae18ba6a71095e70ef34` |
| `F4F5-library-phone-landscape-list-light.png` | 2832x1280 | 5555 / 26 | 横屏列表 | `47fe59ff9e0be8d9df56be4303ddd0be928e5b698dcc33cfd7892e3f50ae26d1` |
| `F4F5-library-phone-landscape-search-light.png` | 2832x1280 | 5555 / 26 | 横屏搜索 `sample` | `eed47d61ca08debda3eea0eb1b70a48bdb74bcf3454b285a49fb99645814bb4c` |
| `F4F5-library-tablet-empty-light.png` | 2880x1920 | 5557 / 26 | 侧轨 + 空态 | `0eef6f7aeb01079009039400ae54c9798773646a63952465fdbcd66a09748e72` |
| `F4F5-library-tablet-list-light.png` | 2880x1920 | 5557 / 26 | 侧轨 + 列表 | `b23e1ead38c8693eefcdfb1a3bf7c858e63f230e247a1c094dc1de028ead27c8` |
| `F4F5-library-tablet-grid-light.png` | 2880x1920 | 5557 / 26 | 侧轨 + 网格 6 列（6 条 Document Picker 导入，`f4fix` HAP） | `4ba1afdd641dca3d2a81abe4ae0f32e807df27e0106ae79cb5ef40d26e280cf8` |
| `F4F5-library-tablet-search-light.png` | 2880x1920 | 5557 / 26 | 搜索 `sample` 命中 6 项，HyPlayer 前台（`f4fix` HAP 重拍） | `575ebbf735f483616d285c605ff6d78e4d60b09b1edbb2998872479d6acbe7db` |
| `F4F5-library-tablet-search-empty-light.png` | 2880x1920 | 5557 / 26 | 搜索 `zzz` 空态“没有匹配的媒体”，HyPlayer 前台（`f4fix` HAP） | `09e1e4adeac3cbadf3c9b48baa0e497c858ae82683cc93d7821bf2dd2c30da4b` |
| `F4F5-library-tablet-favorites-light.png` | 2880x1920 | 5557 / 26 | 侧轨 + 收藏 | `fee4878f2bd30af55331e3e15b030cbcb2ad3094857476c7d028e5853b55c435` |
| `F4F5-library-tablet-playlists-empty-light.png` | 2880x1920 | 5557 / 26 | 播放列表空态，CTA“新建播放列表”（`f4fix` HAP） | `3d961fb2c4223bdafbafb900c44e8d25bb8adf59b80cbb96aba06578ddb44f73` |
| `F4F5-library-tablet-playlist-created-light.png` | 2880x1920 | 5557 / 26 | 6 个播放列表，6 列网格（`f4fix` HAP） | `15e96d3b5fc97b3a828e7f60dd74863235e06ef96b2454d725e5778fdf00d6cd` |
| `F4F5-library-tablet-playlist-detail-light.png` | 2880x1920 | 5557 / 26 | 侧轨 + 播放列表详情 | `9d6e80f1191cb9e33dc3d26094dd1ec123101d9b69b9b3995d04a7a8e38df438` |
| `F4F5-library-tablet-multiselect-light.png` | 2880x1920 | 5557 / 26 | 侧轨 + 多选 | `822ed3abb1c0273f05c4c670b8219fe04e72b0983b8b62c0892dc08b69e85eae` |
| `F4F5-library-tablet-files-imported-light.png` | 2880x1920 | 5557 / 26 | 侧轨 + 文件页导入 | `12dccababd6a632eaa7218ec64e87a5b10b058f25c22fc9e16ee27c508f98c71` |
| `F4F5-library-foldable-unfolded-empty-light.png` | 2210x2416 | 5559 / 26 | 展开 + 空态 | `d9c56c6f1e6b02a4735ef7f994bfbadc449361a313f0b15d49e99dc22c6839ec` |
| `F4F5-library-foldable-unfolded-list-light.png` | 2210x2416 | 5559 / 26 | 展开 + 列表 | `24c3672b240687c5e7647275ecab0c925b8bb59badfc2c7ff54e215ab572138c` |
| `F4F5-library-foldable-unfolded-favorites-light.png` | 2210x2416 | 5559 / 26 | 展开 + 收藏 | `90e987aeb2aa1d9f4a311833d08385be8d6b46cfb88252844f34227a4177978d` |
| `F4F5-library-foldable-unfolded-playlists-empty-light.png` | 2210x2416 | 5559 / 26 | 展开 + 播放列表空态 | `24fd2d5b9d6b5ec1359b62f0f3c9da1fc139e2fcdfa81f3f3f7e64480be7a2cf` |
| `F4F5-library-foldable-unfolded-continue-light.png` | 2210x2416 | 5559 / 26 | 展开 + 继续观看 | `9f71cd96aa75f56b39c2d311a644452d72e7b7b50f12c318826a0b7343a263b0` |
| `F4F5-library-foldable-unfolded-files-imported-light.png` | 2210x2416 | 5559 / 26 | 展开 + 文件页导入 | `3e1a8e3d5ded950a511e1ce9558c1fee16add6affc1c90a6ce0bb91e4287bf33` |

说明:
- 上表 tablet-grid / tablet-search / tablet-search-empty / tablet-playlists-empty / tablet-playlist-created 五张为 2026-11-12 01:0x 使用 `entry/build/f4fix/f4fix-signed.hap` 在 5557 重拍，HyPlayer 前台，内容区非空白；搜索 sample/zzz 为真实输入。
- 其余 5557/5559 截图仍来自 2026-11-11 18:13–18:35 的既有构建（同一 F4-library 源码，早于 F3 并行改动）；未用独立 HAP 重拍全部 tablet/foldable 截图。不得据此宣称 D/C。
- 重拍时 5557 的 `Telegram` 系列进程会周期性抢前台；截屏前已 `aa force-stop` 并确认 HyPlayer `state #FOREGROUND`，无效截图未纳入。
- 6 列截图中的 5 个 `sample_video_b..f.mp4` 是同一 rawfile 示例的副本：先经 `hdc file send` 放入 5557 `Download/`，再用系统 Document Picker 一次多选导入。Picker 返回、沙箱复制、`sourcePersisted=true` 均为真实结果，未手工写 `library.json`。
- 10001 API24 的空态截图来自最终独立 HAP；其余 phone 交互截图来自 5555 API26（协调指令前）。
- 横屏仅列表/搜索；平板/折叠未取得错误态截图；Photo/Audio Picker 无实际媒体截图。

## 8. 未实现 / 未验收

1. **续播实际起播**：被 F1 `AvPlayerEngine.beginOpen` 清零 `pendingStartMs` 阻塞；本任务边界禁止改 engine。历史/继续观看卡片/位置持久化已通过。
2. **PhotoViewPicker / AudioViewPicker 实际导入**：模拟器相册/音频库为空；代码路径与失败提示存在，未取得实际 URI 复制证据。
3. **Document 多选**：已在 5557 一次选择 5 个视频并导入成功；5555 旧“单击即返回单文件”限制不再作为阻塞。
4. **10001 API24 完整矩阵**：设备 hdc 多次超时（60–180 s）且被并行任务占用；仅完成空态/示例视频导入/独立 HAP 安装。
5. **phone 横屏完整矩阵**：仅列表/搜索；收藏/播放列表/空态/错误未横屏复跑。
6. **平板/折叠错误态**：未取得“文件缺失”截图；功能代码在 5555 已验证。
7. **播放列表重命名/删除最终交互**：删除已在本轮 5557 复跑（删除 ReviewList，确认框→删除成功，空态 CTA 正确）；重命名仍未完成最终点击复跑。
8. **队列多条目**：handoff 携带完整队列，但 F2 PlayerPage 当前只打开被点击项（未修改 PlayerPage）；多条目自动连播未验收。
9. **默认倍速**：handoff 携带 `defaultSpeed`，F2 日志记录；未验证起播实际应用。
10. **真机 / 2in1 / 折叠悬停 / 传感器旋转 / 性能 / 1 万条**：未验收（D/C）。
11. **深色媒体库**：本任务截图均为浅色；深色由 F4-shell 主题覆盖，未单独出媒体库深色矩阵。
12. **网络 / 字幕 / AVSession**：不在本任务；未实现、未验收。

## 9. 剩余风险

1. **F1 引擎续播 bug**：影响所有依赖 `startPositionMs` 的续播；需 F1 owner 修复后回归本任务的“继续观看”与历史。
2. **共享设备干扰**：5555 上 Telegram benchmark 反复抢前台，5555/10001 均出现 hdc 超时；本轮证据按实际发生记录，未伪造。
3. **JSON 存储**：全量单文件，无 RDB 分页/索引/事务；1 万条/性能未承诺。
4. **缩略图队列**：串行生成，无 LRU/磁盘淘汰；大库首次导入可能持续解码。
5. **ForEach key / 进度刷新**：已去掉 `positionMs`，播放中不再每 5 s 重建；改为 `onVisibleAreaChange` 返回媒体库时刷新一次。该可见性回调在 Tabs/路由返回下的行为已在本轮平板返回验证，但未做 1 万条大列表性能测试。
6. **persistPermission**：实测 5555 成功（`sourcePersisted=true`），但不同设备/URI 可能失败；失败仍依赖沙箱副本。
7. **10001 API24 与 target 26 差异**：仅完成冒烟；Picker/媒体库在 API24 的完整行为未验收。
8. **Photo/Audio Picker URI 可读性**：未实际验证；失败会明确提示并保留文件导入路径。
9. **PlayerPage 队列语义**：handoff 接口稳定，但当前只打开单项；若 F2 改为 `setQueue(全队列)+openItemAt`，需回归。
10. **无障碍/大字体/焦点顺序**：仅基础 44 vp/accessibilityText；未做 TalkBack 全流程。

## 10. Reviewer 建议

1. 从当前源码重新构建/签名到独立目录（§4），核对 signed SHA-256 `09e6f0f7...`；不要复用共享 `entry/build/signed`。
2. 10001 API24：冷启动 → 空态 → 文件页“示例视频（非 Picker）”导入 → 列表/搜索/收藏/播放列表；若 hdc 超时，先确认设备空闲。
3. 5555 API26（如可用）：按 §5 复跑 Document Picker 真实导入（Download 中 `sample_long.mp4`/`sample_audio.mp3`）、收藏、播放列表、多选删除、缺失错误态。
4. 续播：复现 `open item start=31444ms` 但实际 0 起播；把 §6 的 `AvPlayerEngine.beginOpen` 清零问题交 F1 owner，修复后回归。
5. 平板 5557 / 折叠 5559：核对 §7 截图与设备/API；独立 HAP 已安装 5557，5559 安装结果未确认。
6. 未验收项按 §8 记录，不得用本证据签收 D/C、Photo/Audio Picker 实际导入或续播播放通过。

## 2026-11-23 L-15 万项索引与导出

宿主的万项合成库覆盖全量缺失状态更新。原有逐项查找调用 50,005,000 次比较，改为一次遍历 10,000 条记录建立索引。媒体可用性探测前后均为 10,000 次。宿主另复现异步打开目标期间源消失导致原导出内容丢失的情形。复验覆盖该路径，13 项导出、8 项沙箱、22 项队列保留和 66 项共享用例通过。

API 26 模拟器使用 `a47dd483` 主包，通过系统文件选择器导入合成视频，冷启后库条目可见并取得本地首帧。经系统保存选择器授权后，Download 中的 M3U8 为 81 字节、CRC32 `23c4c35f`。文件仅含一个 `#EXTINF:52` 条目和媒体文件名，设备与取回样本的 SHA-256 均为 `4ca686b311d2e200813a1ec04e59e5f33dad2b5b8be9e98dd35daa0689c5a527`。再次打开选择器并取消，现有文件散列一致。已清理自有媒体和导出文件。[签名包与构建](M2-integrated-audit-20261122.md#2026-11-23-x-02-设置同意与冷启) · [合成导出样本](artifacts/l15-a47dd483-synthetic-export.m3u8)

生产库 RDB 接入和真机万项冷启动、搜索及滚动性能仍待验收。[去敏记录](artifacts/x02-l15-p11-s06-a47dd483-device-check.json) · [SHA-256 清单](artifacts/x02-l15-a47dd483-SHA256SUMS.txt)

### L-15 ArkData 独立探针

2026-11-23，独立 v4 签名包 `03c2ecb2` 在 API 26 x86_64 模拟器使用系统 ArkData RDB，对 10,000 条合成记录执行分页、权限作用域和恢复检查。设备归档的 12 个文件散列一致，清单 SHA-256 为 `5e9ab3273838320da1db38e35399416dca00f3de4f14f0556825e5f2dced6bef`。[包与设备核对](artifacts/l15-rdb-v4-03c2ecb2-device-check.json)

| 操作 | 模拟器观测 |
| --- | --- |
| 分页与权限 | 首批 50 条。公共范围读取 9,230 条、185 页，恢复后 9,231 条、185 页。授权标签返回 2,307 条，合法空标签保持可用。 |
| 失败与游标 | 写入回滚，已有读者保持可读。拒绝旧游标与跨作用域游标。不兼容表结构触发回退。确认 DROP 已执行且记录表已移除后进入损坏回退。 |
| SQL 查询计划与资源 | 设备的可选 `EXPLAIN` 回报 `14800012`，索引执行计划仍待验证。打开的 858 个结果集全部关闭，数据库也已关闭。 |

v1 将可选查询计划的返回码计为失败。v3 在损坏读空时未能进入回退。v4 分别验证合法空值与缺表回退，保留两轮原判定及散列。独立探针已卸载，主应用仍安装。生产库接入、真机冷启动、搜索、滚动和索引性能仍待验收。[探针核对与早期判定](artifacts/l15-rdb-v4-03c2ecb2-device-check.json) · [SHA-256 清单](artifacts/l15-rdb-v4-03c2ecb2-SHA256SUMS.txt)

### L-15 最近添加索引主包复验

2026-11-23，API 26 x86_64 模拟器保数据安装 SDK 验签主包 `c2957574`。DevEco 构建耗时 18.693 秒，前后 2,052 项输入一致，SHA-256 为 `5ee2dda8b0939614780be1453094b64fd3333d46b942a45973123ef4862ba4c4`。签名包与未签名包的 26 项共同内容一致，独立复核核对 58 项装机证据。冻结候选通过 57 项宿主用例，合入后最近添加任务复跑 14 项。装机结论归于该签名包。当轮复核确认此后的主工程变更仅涉及三份语言资源。[构建与设备核对](artifacts/l15-recent-v2-c2957574-device-check.json)

| 测试 | 模拟器观测 |
| --- | --- |
| 导入与滚动 | 原库 4 项。通过系统 FILE 选择器逐项导入 56 个合成音频，包含先核对的 2 项与后续 54 项。实际总数经过 50、51、60。19 次 UiTest 布局树取样覆盖全部合成标题，顺序与导入相反。 |
| 超过首批 50 项的播放 | 第 53 项合成音频「L15Recent-0f5c41-02」经普通入口打开。播放交接记录 60 项及从零计的索引 52，SDK 以 16,453 字节 FD 打开 4,048 ms 音频并播放到 1,038 ms，随后暂停。完整队列面板待验。 |
| 搜索和隐私 | 搜索命中 56 项。将其中一个合成条目标为私密后为 55，离开并返回媒体库后仍为 55，取消私密状态后回到 56。 |
| AudioPicker 对照 | 同轮提交 50 项选择，观察 30 秒后库仍为 4 项。后续成功导入来自逐项 FILE 操作。 |

本轮索引配置为内存 RDB，宿主验证索引与回退。模拟器上的实际索引命中和分配数据仍待采集，前节独立 ArkData v4 的磁盘探针保留。真机万项冷启动、搜索、滚动与索引性能仍待验。已清理本轮 56 条记录及文件，恢复原 4 项库和「全部／列表／最近添加」界面，保留主包。停止 M0_Phone_Land 后 HDC 目标与转发为空。[SHA-256 清单](artifacts/l15-recent-v2-c2957574-SHA256SUMS.txt) · [独立 ArkData 探针](#l-15-arkdata-独立探针)

## 2026-11-23 L-02 选择器错误与取消

一处 `FilesView.ets` 修正进入普通签名包 `35b933ed`。DevEco 构建耗时 14.744 秒，前后 2,052 项输入一致。独立宿主在 AudioViewPicker 返回 `201` 或普通错误时，确认空白导入页显示对应错误。修复前这两项未通过，修复后六项宿主用例全部通过，覆盖取消、空批次和已有导入摘要。[构建和设备核对](artifacts/l02-picker-35b933ed/device-check.json) · [宿主结果](artifacts/l02-picker-35b933ed/host-green.log)

API 26 x86_64 模拟器从正常 FILE 入口打开系统文档选择器，使用返回取消。取消前后媒体库均为 4 项，未显示导入错误。PhotoViewPicker、AudioViewPicker、设备权限拒绝及批量导入仍待验证。[取消结果](artifacts/l02-picker-35b933ed/l02-cancel-result.json) · [SHA-256 清单](artifacts/l02-picker-35b933ed/SHA256SUMS.txt)
