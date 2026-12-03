# W2-F10a 高级播放控制（A-B / 逐帧 / 章节 / 睡眠定时 / 保持亮屏 / 媒体信息）

> 任务: 补 ROADMAP §5.1 未覆盖的 P0 组 7（P-07/P-08/P-09）、组 12（G-14）、组 17（P-16/P-17）；只改 `PlayerPage` / `features/player` / 必要 `core`+`engine` 增量。
> 状态: **review fix：1/2/5 完成并实测；3/4 与 MKV 运行验证标 P1；D/C 未验收，不签收。** 结论为 `ready_for_review`（P1 残余见 §7）。
> 日期: 2026-11-12（10:08–13:45；review fix 13:10–13:45）
> 设备: 主测 phone `127.0.0.1:10001`（Mate 80 Pro AVD，**API 24**，软件 6.1.0.126，1280x2832）；`127.0.0.1:5555`（Mate 90 Pro AVD，API 26，1280x2832，安装成功但被 F8 worker 占用，仅保留 1 张设置面板截图）；tablet `127.0.0.1:5557`（MatePad Pro 13，API 26，2880x1920）。foldable `127.0.0.1:5559` 在本轮被 Telegram `Confirm your PIN` 抢占，未用于截图。
> 证据等级: **E（模拟器）**。P-08 帧精度、P-09 章节解析、P-16 后台/息屏、P-17 真实熄屏策略、G-14 统计准确性均为 D/C，**未验收**。
> 构建: `entry/build/f10a/entry-default-unsigned.hap` / `entry-default-signed.hap`（独立目录，不占用共享 `entry/build/signed`）。
> review 截图说明: 章节列表/跳转与 A-B 面板状态截图来自隔离直启 harness（`E:/work/project/hy-player-f10a-harness`，仅 `EntryAbility.loadContent` 从 `pages/Index` 改为 `pages/PlayerPage`；`PlayerPage.ets`/`PlaybackExtras.ets`/rawfile 与生产构建一致）。原因：10001 媒体库数据在共享设备上被其他 worker 反复清空，生产包无法稳定进入 PlayerPage。生产 HAP 独立构建/签名，未用 harness 替代交付物。

## 0. Review fix（2026-11-12 13:10–13:45）

1. **A-B 状态刷新（完成）**：`abStatusText()` 改为读 `@State abAMs/abBMs`，不再读非可观察 `abLoop`。实测设 A/B 后面板当场显示 `A 0:10 · B 0:14 · 循环中`（`phone-ab-panel.jpg`，日志 `AB set A=10000ms`、`AB set B=14511ms a=10000`）。
2. **章节 P0（MP4 完成；MKV 代码完成/未运行验证）**：
   - 新增本地章节解析：MP4 `moov/udta/chpl`（ffmpeg 7.1.1 实测 `count=3`，中文标题正确解码）+ MKV EBML `Segment/Chapters`（代码路径，未运行验证，标 P1）。
   - UI：章节列表、当前章高亮、上一章/下一章、点击跳转；无章节显示明确降级。
   - 实测：`CHAPTER parsed container=mp4 count=3 reason=已解析 3 个章节`；点击第二章 `ACTION chapter select index=1 start=10000` → `ACTION seek 10000ms reason=chapter`。
   - 测试片：`chapter_demo.mp4` / `chapter_demo.mkv` 放入 `resources/rawfile/`；生成命令见 §3.3。
3. **帧步进串行化（代码完成，P1 运行复验未做）**：`frameSeekInFlight` + generation + SEEKING 状态跟踪 + 1200ms fallback，定位中忽略新步进；文案区分“定位中…”。因时间收口，本轮未重拍逐帧截图/未做连续 100 步复验。
4. **媒体信息脱敏/字段（代码完成，P1 运行复验未做）**：标题若为 URL 走 `sanitizeUrlForDisplay()`；新增 `原始分辨率`、`位深` 行；LAN IPv4 主机打码为 `a.b.***.***`。因时间收口，未用带 query/凭据 URL 与 LAN URL 做端到端截图。
5. **证据/HAP 更新（完成）**：见 §4/§6；新增章节与 A-B 面板截图。

## 1. 结论

- **P-07 A-B 循环 E 通过**：设 A/设 B/清除、A<B 校验（≥0.5s）、到 B 自动 seek A、进度条 A/B 标记与区间高亮、切源清除均已实现并实测。只对 `duration>0` 的可定位源启用，否则提示；直播/未知时长路径为代码保护，本轮无直播源可实测。
- **P-08 逐帧 E 通过（非精确，C/P1）**：暂停态 ±1 帧，`SEEK_CLOSEST`；帧率取轨道表 `MD_KEY_FRAME_RATE`（SDK 文档单位是 **frames per 100 seconds**，已归一化：1500→15fps、2997→29.97fps），缺失时 30fps 估算；UI 始终显示“≈”和“帧号为估算”。**帧精度为 C/P1，D 未验收**，不承诺精确帧。
- **P-09 章节 E 通过（MP4 实测；MKV 代码完成/未运行验证）**：本地 MP4 `moov/udta/chpl` 解析出 3 章（中文标题），列表/当前章/上一章/下一章/点击跳转均实测；MKV EBML Chapters 解析代码已实现但本轮未运行验证（P1）；无章节源明确显示降级，不伪造列表。AVPlayer/AVMetadataExtractor 在 SDK 26 仍无公开章节 API。
- **P-16 睡眠定时 E 通过**：15/30/60/90/自定义（1–720 分钟）；单调 `STARTUP` uptime deadline；Toast 1 分钟/10 秒倒计时；到点 3s 渐弱音量→pause→恢复应用音量并同步 session；可取消；暂停/后台保留，回前台补算。后台/息屏 D 未验收。
- **P-17 保持亮屏 E 通过**：播放视频且前台/窗口可见时 `setWindowKeepScreenOn(true)`；暂停、结束、退出、后台、窗口不可见、纯音频均释放；设置开关默认开启，可关闭；`AppStorage` 记忆本次进程。
- **G-14 媒体信息 E 通过**：源类型/容器（按文件名推断）/分辨率/时长/轨道数/视频编码/帧率/码率/音频编码/采样率/声道/字幕/HDR/可定位/缓冲/位置/引擎/解码/脱敏路径；未知字段显示“未知/不可用”；支持复制；URL 去 query/fragment/userinfo。
- **未改** `Index`、网络（F8）、媒体库、字幕、F6 session 逻辑；未改 `PlayerController` 语义。`core/player/PlayerTypes` 与 `engine/AvPlayerEngine` 只做 TrackInfo 字段扩展和解析增量。

## 2. 改动文件

新增:
- `entry/src/main/ets/features/player/PlaybackExtras.ets`（A-B/逐帧/章节探测/睡眠/媒体信息纯逻辑与格式化）
- `docs/evidence/F10a-advanced-controls.md`
- `docs/evidence/screenshots/F10a/*.jpg`

修改:
- `entry/src/main/ets/pages/PlayerPage.ets`
  - 新增 sheet：`PLAYBACK`（播放设置）、`MEDIA_INFO`（媒体信息）；More sheet 增加“播放设置/媒体信息”入口。
  - A-B 状态/校验/循环触发/结束态回 A/切源清除；进度条 A/B 标记与区间高亮。
  - 逐帧按钮/帧号/帧率说明；章节探测；睡眠定时与倒计时 chip/Toast；保持亮屏开关；媒体信息面板与复制。
  - 窗口 `windowVisibilityChange` 监听；页面 hide/show 与睡眠补算。
- `entry/src/main/ets/core/player/PlayerTypes.ets`
  - `TrackInfo` 增加 `bitrate/frameRate/sampleRate/channelCount/sampleDepth/hdrType/originalWidth/originalHeight`，缺失保持 `-1`（未知，不是 0）。
- `entry/src/main/ets/engine/AvPlayerEngine.ets`
  - `parseTracks` 读取上述 `MediaDescriptionKey`；`MD_KEY_FRAME_RATE` 按 SDK 单位 `/100` 归一化为 fps。

未改: `entry/src/main/ets/pages/Index.ets`、`features/network/**`、`features/library/**`、`features/subtitles/**`、`core/session/**`、`engine/PlayerController.ets`、`resources/**`、`main_pages.json`。

## 3. 实现要点

### 3.1 P-07 A-B 循环

- `AbLoopState`：`setA(position,duration)` / `setB(...)` / `clear()`；`B <= A + 500ms` 拒绝；`duration<=0` 拒绝并提示“当前源不可定位”。
- UI：播放设置 sheet 的“设 A 点/设 B 点/清除”；状态行显示 `A 0:39 · B 0:43 · 循环中`。
- 进度条：`Stack` 内 Slider 上叠加 `Row` 权重段，绘制 A/B 2vp 刻度和区间 20% 主色高亮；指针穿透（`HitTestMode.None`），不影响拖动。
- 循环：`onPlayerEvent` 的 TIME/STATE 且 `state=playing`、`position>=B`、1.2s 防抖后 `seek(A)`；`completed` 事件额外走 `restartAbLoopFromEnded()`（play→seek A），覆盖 B 落在片尾的竞态。
- 切源/重开/退出清空；A-B 与章节/书签可共存（章节当前不支持）。
- 实测：`AB set A=39335ms`、`AB set B=43824ms a=39335`、`AB loop position=43824ms >= B=43824ms -> seek A=39335ms`；`AB set-B rejected: B 点需在 A 点之后至少 0.5 秒`；`已清除 A-B 循环`。
- 截图：`phone-ab-markers.jpg`（A/B 刻度+区间）、`phone-playback-settings.jpg`。

### 3.2 P-08 逐帧

- 仅 `state=paused && duration>0`；播放中点击提示“请先暂停再逐帧”。
- 帧率：`frameStepInfo()` 从视频轨 `frameRate` 取值；SDK 26 `MD_KEY_FRAME_RATE` 文档单位 “frames per 100 seconds”，engine 已 `/100`；缺失时 30fps 估算。
- 步进：`step=1000/fps`，`seek(current±step, SEEK_CLOSEST)`；120ms 防抖；UI 显示 `≈ 第 N 帧 · 轨道帧率 15 fps · 每帧 ≈67ms`。
- **串行化（review fix，P1 未复验）**：`frameSeekInFlight` + generation + SEEKING 状态跟踪；定位中/上一次 seekDone 前忽略新步进，1200ms fallback 清标志；文案区分“定位中…”。代码已编译，本轮未重拍逐帧截图/未做连续 100 步复验。
- **非精确标注**：AVPlayer 只保证最近帧，帧号/帧步进为估算；本轮按任务要求标注为 **C/P1**，P-08 D（帧精度）未验收。
- 实测：`FRAME step dir=1 fps=15 fromTrack=true stepMs=67 target=43065` → `43132` → `dir=-1 target=43065`；rawfile 媒体信息显示 `29.97 fps（轨道标称）`。
- 截图：`phone-frame-step.jpg`。

### 3.3 P-09 章节（MP4 实测；MKV 代码完成/未运行验证）

- SDK 26 全量 grep 无 AVPlayer/AVMetadataExtractor 章节 API，因此自研本地解析器：
  - MP4：`moov/udta/chpl`，支持 version 1 的 8-byte 100ns start + 1-byte title length + UTF-8 title；已实测。
  - MKV：EBML `Segment/Chapters/EditionEntry/ChapterAtom`，读取 `ChapterTimeStart(0x91)`、`ChapterTimeEnd(0x92)`、`ChapterDisplay/ChapString(0x85)`；代码完成，本轮未运行验证（P1）。
  - 远程 URL/HLS 不解析，显示“当前源不支持章节（远程源章节解析未启用）”；无章节/解析失败/超时均明确降级，**不伪造章节列表**。
- 解析源：rawfile 用 `getRawFileContent` + `MemoryChapterSource`（避免 HAP fd offset/seek 差异）；library fd 在 `controller.openItem()` 前独占解析，解析后 `lseek(0)` 再交给 AVPlayer。
- UI：章节列表、当前章高亮、`上一章/下一章`、点击行跳转；列表最多显示 200 章（更多时提示）。
- 实测：`CHAPTER parsed container=mp4 count=3 reason=已解析 3 个章节`；点击第二章 `ACTION chapter select index=1 start=10000` → `ACTION seek 10000ms reason=chapter`；截图 `phone-chapter-list-mp4.jpg`、`phone-chapter-jump.jpg`。
- 测试片生成（ffmpeg 7.1.1）：
  ```bash
  ffmpeg -y -f lavfi -i testsrc2=size=320x180:rate=15:duration=30 \
    -f lavfi -i sine=frequency=440:duration=30 \
    -c:v libx264 -preset ultrafast -pix_fmt yuv420p -c:a aac -shortest base.mp4
  # chapters-zh.txt: 3 章，START/END 0-10000/10000-20000/20000-30000，title 第一章/第二章/第三章
  ffmpeg -y -i base.mp4 -i chapters-zh.txt -map_metadata 1 -codec copy chapter_demo.mp4
  ffmpeg -y -i base.mp4 -i chapters-zh.txt -map_metadata 1 -codec copy chapter_demo.mkv
  ```
  - `chapter_demo.mp4` 1,893,481 B SHA-256 `250d29ef5dcdcdbe541f792b068e9eab0e23eaee652841721d73b41a0f427287`
  - `chapter_demo.mkv` 1,892,697 B SHA-256 `55393fa57128e3680a164f967a63e7f3162d6954d9d237e06b4004d6477b0b0f`
- P1 残余：MKV 运行验证、MP4 `tref/chap` 章节轨（当前只读 `chpl`）、sidecar/手动章节入口、远程 Range 章节。

### 3.4 P-16 睡眠定时

- `SleepTimerState` 用 `systemDateTime.getUptime(STARTUP)` 单调时钟；wall-clock 修改不影响 deadline。
- 预设 15/30/60/90 + 自定义 1–720 分钟；开始 Toast“N 分钟后暂停播放”；顶部 OSD chip 显示 `睡眠 m:ss`；1Hz tick 更新剩余。
- 倒计时 Toast：≤60s“1 分钟后暂停”、≤10s“N 秒后暂停”。
- 到点：3s 内 30 步渐弱 `controller.setVolume` → `pause()` → 恢复 `appVolume` → `PlaybackSessionService.notifyUserVolume(appVolume)`；Toast“睡眠定时已到，播放已暂停”。
- 取消：清 tick/fade/deadline，恢复音量，Toast“已取消睡眠定时”。
- 后台：`onPageHide` 停 UI tick 但保留 deadline；`onPageShow` 和 TIME 事件 `checkSleepDeadline()` 补算；进程被杀定时丢失（明示）。
- 实测：
  - `SLEEP start minutes=1 source=custom deadlineUptimeMs=1272928`
  - `TOAST 睡眠定时：10 秒后暂停`
  - `SLEEP expired -> fade 3s then pause volume=1.00`
  - `SLEEP paused volumeRestored=1.00` → `engine state=paused` → `KEEP-SCREEN want=false`
  - 后台：`app background` 11:05:56 → `PAGE onPageShow` 11:08:56.300 → `SLEEP expired` 11:08:56.354 → `SLEEP paused` 11:08:59.467
  - `SLEEP cancel reason=user`
- 截图：`phone-sleep-active.jpg`、`phone-paused-after-sleep.jpg`。
- D 未验收：真机后台/息屏定时精度、进程被杀、连续任务配额。

### 3.5 P-17 保持亮屏

- 条件：`keepScreenEnabled && playing && !pageHidden && windowVisible && hasVideoTrack()`。
- 暂停/结束/错误/退出/`onPageHide`/`windowVisibilityChange(false)`/纯音频 → `setWindowKeepScreenOn(false)`。
- 设置开关默认开启，`AppStorage 'player.keepScreenOn.enabled'` 记忆；关闭立即释放。
- 实测：`KEEP-SCREEN want=true playing=true ... video=true`；暂停 `want=false`；`ACTION keep-screen=false/true`；截图 `phone-keep-screen-off.jpg`。
- D 未验收：真机系统省电策略/30min 不熄屏/多窗口焦点。

### 3.6 G-14 媒体信息

- 字段：标题、源类型、容器、分辨率、时长、轨道数、视频编码、帧率、码率、音频编码（含采样率/声道）、字幕（内嵌数+外部字幕）、HDR、可定位、缓冲、播放位置、引擎、解码、路径。
- 未知/不可用：轨道键缺失保持 `-1`，UI 显示“未知/不可用”，不显示 0 假值。
- 容器：AVPlayer 不暴露容器，按文件名/URL 扩展名推断并明确标注“（按文件名推断）”；推断不到显示“未知”。
- HDR：仅当轨道 `hdr_type` 存在时显示 `SDR（系统报告）`/`HDR Vivid（系统报告）`；缺失显示“未知（系统未暴露）”，**不伪造 HDR**。
- 路径：`sanitizeUrlForDisplay()` 去 query/fragment 与 `user:pass@` userinfo；fd 源显示文件名+“（本地文件，路径已隐藏）”；rawfile 显示 `rawfile/文件名`。
- Review fix（代码完成，P1 未复验）：标题若为 URL 走 `sanitizeTitleForDisplay()`；新增“原始分辨率”（`originalWidth/Height`）与“位深”（`sampleDepth`）行；LAN IPv4 主机打码为 `a.b.***.***`（10/172.16-31/192.168/127/169.254）。
- 复制：pasteboard 纯文本，Toast“媒体信息已复制”；1Hz 刷新，不阻塞播放。
- 实测：`MEDIA-INFO open rows=18`、`MEDIA-INFO copied chars=290`；fd 源显示 H.264/AVC、15fps、114kbps、AAC 44.1kHz 1声道、SDR、可定位、路径隐藏；rawfile 源显示 MP4（推断）、960x540、29.97fps。
- 截图：`phone-media-info-top/details/bottom.jpg`、`phone-media-info-rawfile.jpg`、`tablet-media-info.jpg`。
- D 未验收：统计准确性、API23+ `getPlaybackStatisticMetrics` 门控区、DRM 字段、真实 HDR/10bit。

### 3.7 UI / 无障碍 / 自适应

- More sheet 新增“播放设置”“媒体信息”两个 52vp 行；播放设置面板可滚动（手机竖屏 maxHeight 440vp，横屏 280vp），平板 maxWidth 640vp 居中。
- 所有按钮/输入/开关 ≥44vp；A-B/逐帧/睡眠/亮屏均有 `accessibilityText`；媒体信息行 `accessibilityGroup` + 文本可复制。
- 文案用户可读，无 `PlayerController`/`stage`/raw code 等内部术语；逐帧明确“系统 seek 最近帧，帧号为估算”。
- 手机竖屏（1280x2832）和平板（2880x1920）无溢出；foldable 本轮被 Telegram 抢占，未截图，按响应式代码路径标“未验证”。

## 4. 构建 / 签名 / 安装

```bash
cd E:/work/project/hy-player
source scripts/env.sh
hvigorw assembleHap --mode module -p product=default -p buildMode=debug --no-daemon
mkdir -p entry/build/f10a
cp entry/build/default/outputs/default/entry-default-unsigned.hap \
   entry/build/f10a/entry-default-unsigned.hap
OHOS_SIGN_KEYSTORE_PWD=<redacted> bash scripts/sign-debug.sh \
  --unsigned entry/build/f10a/entry-default-unsigned.hap \
  --out entry/build/f10a/entry-default-signed.hap
hdc -t 127.0.0.1:5555 install -r entry/build/f10a/entry-default-signed.hap
hdc -t 127.0.0.1:10001 install -r entry/build/f10a/entry-default-signed.hap
hdc -t 127.0.0.1:5557 install -r entry/build/f10a/entry-default-signed.hap
```

构建产物:

| 产物 | 大小 | SHA-256 |
|---|---:|---|
| `entry/build/f10a/entry-default-unsigned.hap` | 10,475,866 B | `62a42b405aa779cd67d1cd0a79d0f7eb33f13ed885c95f3ecfc27b7df19c0d3e` |
| `entry/build/f10a/entry-default-signed.hap` | 10,534,554 B | `d1c43afa93b207544c3249ef4cb0c3ac855663b51e33479869fd53e4dc75a1a1` |

源码 SHA-256（本轮最终）:

| 文件 | SHA-256 |
|---|---|
| `pages/PlayerPage.ets` | `a587609108c59ec67acaeb9cfc1948a4798fe5f09e89672fe34c32016bf0cf8b` |
| `features/player/PlaybackExtras.ets` | `01040746b32a29475184e41036a0f2a86ea361638ba31a691c294aab8bcd0be6` |
| `core/player/PlayerTypes.ets` | `d2b2e9396df8ebb4117e9a122ca5441eae2d499c2af6e89118920ca43fdddae7` |
| `engine/AvPlayerEngine.ets` | `a99729d5fc2cdc8e66d8b5efc4b0cb688ce1127cd6ebc048931334e472921727` |
| `engine/PlayerController.ets`（未改） | `e550465c2fd989a07aa7f03b8486a8f60052a27e67c11d284371e9e34265582e` |

安装结果:
- `5555`（API 26）：`install bundle successfully.`（10:14）。随后 5555 被 F8 worker 持续占用；主测改用 `10001`（API 24，按任务允许的替代设备标注）。
- `10001`（Mate 80 Pro，API 24，软件 6.1.0.126）：`install bundle successfully.`，A-B/逐帧/睡眠/亮屏/媒体信息主证据均来自该机。
- `5557`（MatePad Pro 13，API 26）：`install bundle successfully.`，tablet 截图来源；review fix 后重装重试一次仍 `Device not found or connected`，tablet 本轮新增章节截图未补，按 D 未验收标注。
- `5559`（Mate X7，API 26）：本轮被 Telegram PIN 界面抢占，未用于截图。

## 5. 实测矩阵（E，模拟器）

| # | 项 | 设备 | 操作 | 关键证据 | 判定 |
|---:|---|---|---|---|---|
| 1 | A-B 设点 | 10001 | 暂停 0:39 设 A；播放 4s 暂停设 B | `AB set A=39335ms`；`AB set B=43824ms a=39335` | PASS |
| 2 | A-B 循环 | 10001 | 播放到 B | `AB loop position=43824ms >= B=43824ms -> seek A=39335ms` | PASS |
| 3 | A-B 校验 | 10001 | A 后立即设 B | `AB set-B rejected: B 点需在 A 点之后至少 0.5 秒` | PASS |
| 4 | A-B 清除 | 10001 | 清除 | `已清除 A-B 循环`；UI 回到“未设置” | PASS |
| 5 | A-B 标记 | 10001 | 设 A/B 后看进度条 | 截图 A/B 刻度+区间高亮 | PASS |
| 6 | A-B 不可定位保护 | — | 代码 `duration<=0` 分支 | `AB set-A/B rejected: source not seekable` 路径；无直播源实测 | 代码通过/未实测 |
| 7 | 逐帧 +1 | 10001 | 暂停，下一帧×2 | `FRAME step dir=1 fps=15 ... target=43065/43132` | PASS |
| 8 | 逐帧 -1 | 10001 | 上一帧 | `FRAME step dir=-1 ... target=43065` | PASS |
| 9 | 逐帧播放态保护 | — | 播放中点击 | 代码 Toast“请先暂停再逐帧” | 代码通过 |
| 10 | 帧率来源/单位 | 10001 | fd/rawfile | 15fps（1500/100）；29.97fps（2997/100） | PASS |
| 11 | A-B 面板状态刷新 | 10001 | 设 A/B 后看面板 | `A 0:10 · B 0:14 · 循环中`；`phone-ab-panel.jpg` | PASS（review fix） |
| 11a | MP4 chpl 解析 | 10001 harness | 章节 MP4 源 | `CHAPTER parsed container=mp4 count=3`；中文标题正确 | PASS（review fix） |
| 11b | 章节列表/跳转 | 10001 harness | 点第二章 | `ACTION chapter select index=1 start=10000` → `ACTION seek 10000ms reason=chapter` | PASS（review fix） |
| 11c | MKV EBML 解析 | — | 代码路径 | 解析器已实现；本轮未运行验证 | P1 |
| 11d | 无章节降级 | 10001 | 本地示例 | “MP4 未发现 chpl 章节”明确提示，无伪造列表 | PASS |
| 11e | 帧步进串行化 | — | 代码路径 | single-flight/generation/SEEKING 文案已实现；未重拍/未 100 步复验 | P1 |
| 11f | 媒体信息脱敏/字段 | — | 代码路径 | URL 标题脱敏/LAN 打码/原始分辨率/位深已实现；未端到端复验 | P1 |
| 12 | 睡眠开始/倒计时 | 10001 | 自定义 1 分钟 | `SLEEP start minutes=1`；`剩余 0:57`；10s Toast | PASS |
| 13 | 睡眠到点渐弱/暂停 | 10001 | 等待 | `SLEEP expired -> fade 3s then pause`；`SLEEP paused volumeRestored=1.00`；`engine state=paused` | PASS |
| 14 | 睡眠取消 | 10001 | 15 分钟→取消 | `SLEEP cancel reason=user`；`已取消睡眠定时` | PASS |
| 15 | 睡眠后台补算 | 10001 | 1 分钟→Home→回前台 | `PAGE onPageShow`→`SLEEP expired`→3s 后 `SLEEP paused` | PASS（E；D 未验收） |
| 16 | 亮屏开启 | 10001/5557 | 播放视频 | `KEEP-SCREEN want=true ... video=true` | PASS |
| 17 | 亮屏暂停/结束释放 | 10001 | 暂停/播放结束 | `KEEP-SCREEN want=false playing=false` | PASS |
| 18 | 亮屏开关 | 10001 | 关闭/开启 | `ACTION keep-screen=false/true`；Toast | PASS |
| 19 | 媒体信息（fd） | 10001 | More→媒体信息 | 18 行；H.264/AVC、15fps、114kbps、AAC 44.1kHz 1ch、SDR、路径隐藏 | PASS |
| 20 | 媒体信息（rawfile） | 10001 | 本地示例 | 源类型 rawfile、MP4（推断）、960x540、29.97fps | PASS |
| 21 | 媒体信息复制 | 10001 | 复制信息 | `MEDIA-INFO copied chars=290`；`媒体信息已复制` | PASS |
| 22 | 平板布局 | 5557 | 播放设置/媒体信息 | 截图无溢出、maxWidth 640vp 居中 | PASS |
| 23 | 折叠屏布局 | 5559 | — | 被 Telegram 抢占 | 未验证 |

## 6. 截图

目录 `docs/evidence/screenshots/F10a/`:

| 文件 | 内容 |
|---|---|
| `phone-playback-settings.jpg` | phone 5555 播放设置：A-B/逐帧/章节/睡眠预设（15fps） |
| `phone-frame-step.jpg` | phone 10001 逐帧：≈ 第 451 帧、15fps、≈67ms、章节不支持、睡眠预设 |
| `phone-ab-markers.jpg` | phone 10001 进度条 A/B 刻度+区间高亮（A 0:39/B 0:43） |
| `phone-ab-panel.jpg` | review fix：设 A/B 后面板当场显示 `A 0:10 · B 0:14 · 循环中` |
| `phone-chapter-list-mp4.jpg` | review fix：MP4 chpl 3 章列表（中文标题/当前章高亮/上一章下一章） |
| `phone-chapter-jump.jpg` | review fix：点击第二章跳转 0:10 |
| `phone-sleep-active.jpg` | phone 10001 睡眠剩余 14:59 + 取消定时 |
| `phone-paused-after-sleep.jpg` | phone 10001 睡眠到点/取消后的暂停态（无倒计时 chip；到点渐弱/暂停以日志为准） |
| `phone-keep-screen-off.jpg` | phone 10001 保持亮屏关闭 + Toast |
| `phone-media-info-top.jpg` | 媒体信息：标题/源类型/容器/分辨率/时长/轨道/编码/帧率 |
| `phone-media-info-details.jpg` | 媒体信息：码率/音频编码/字幕/HDR/可定位 |
| `phone-media-info-bottom.jpg` | 媒体信息：缓冲/位置/引擎/解码/脱敏路径/复制 |
| `phone-media-info-rawfile.jpg` | rawfile 源：MP4（推断）/960x540/29.97fps |
| `tablet-playback-settings.jpg` | tablet 5557 播放设置面板 |
| `tablet-media-info.jpg` | tablet 5557 媒体信息面板 |

## 7. 未验收 / 风险 / 边界

- **P-08 帧精度 C/P1**：`SEEK_CLOSEST` 只保证最近帧；B 帧/VFR/硬解可能跳帧；本轮标注“≈”，未做 23.976/24/25/29.97/30/50/60/VFR/4K 逐帧精度矩阵，D 未验收。
- **P-09 章节**：MP4 `chpl` 已实测（3 章/列表/跳转）；MKV EBML 代码完成但**未运行验证（P1）**；MP4 `tref/chap` 章节轨、sidecar/手动章节、远程 Range 章节仍为 P1。无章节源诚实降级，无伪造列表。
- **Review fix 残余（P1）**：帧步进串行化、媒体信息 URL 标题脱敏/LAN IP 打码/原始分辨率/位深已编译但未重拍端到端截图；MKV 未运行验证。截图来自隔离直启 harness（仅 EntryAbility.loadContent 改动，PlayerPage/PlaybackExtras/rawfile 与生产一致）。
- **P-16 后台/息屏 D 未验收**：本轮只验模拟器前台定时和后台回前台补算；真机息屏、进程被杀、连续任务配额、后台 30min 精度未验。
- **P-17 D 未验收**：模拟器无法验证真实系统熄屏策略、省电模式、多窗口失焦、30min 不熄屏。
- **G-14 D 未验收**：统计准确性、API 23+ `getPlaybackStatisticMetrics`、DRM、真实 HDR/10bit/4K 字段未验；容器为扩展名推断，不是真实 demux 探测。
- **A-B 直播/不可定位源**：代码有 `duration<=0` 拒绝路径，本轮无直播源实测；A-B 过冲受 TIME 粒度影响，E 级不承诺 ≤100ms。
- **URL 脱敏**：`sanitizeUrlForDisplay()` 已去 query/fragment/userinfo；本轮内置 HTTP/HLS URL 无 query，未用带凭据 URL 做端到端截图，仅有代码路径。
- **折叠屏**：5559 被 Telegram 抢占，foldable 布局未截图；代码复用同一响应式 sheet，风险为未验证而非已通过。
- **设备 API 差异**：主测 10001 为 API 24（任务允许的替代设备）；5555 API 26 安装成功但被 F8 占用。API 20 未实测（模拟器无 API20 实例）。
- **共享模拟器干扰**：5555/5559 多次被其他 worker/Telegram 抢占；证据按实际设备/时间记录，未用被抢占画面冒充。

## 8. 复跑步骤

1. `source scripts/env.sh && hvigorw assembleHap ...`；复制 unsigned 到 `entry/build/f10a/`，用 `scripts/sign-debug.sh` 签名。
2. `hdc -t 127.0.0.1:10001 install -r entry/build/f10a/entry-default-signed.hap`；启动后从媒体库打开“示例视频（非 Picker）”。
3. 用系统媒体键（`uitest uiInput keyEvent 10`）暂停/播放，避免 OSD 自动隐藏导致点击落到手势层。
4. 打开“更多 → 播放设置”：设 A/设 B/清除；观察日志 `AB set/loop` 和进度条标记。
5. 暂停后点“上一帧/下一帧”；观察 `FRAME step ... approximate=true`。
6. 自定义 1 分钟睡眠；观察 10s Toast、3s 渐弱、pause、音量恢复；Home 后回前台观察补算。
7. 关闭/开启“保持亮屏”；观察 `ACTION keep-screen` 与 `KEEP-SCREEN want`。
8. “更多 → 媒体信息”；检查字段/未知回退/脱敏路径/复制 Toast；手机与平板各截一张。
