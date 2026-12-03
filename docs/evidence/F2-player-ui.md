# W2-F2 正式播放器 UI/手势/自适应

> 任务: W2-F2 播放页 UI/OSD/手势/锁屏/自适应；F1 ENDED resume 覆盖修复；phone 横屏视觉缺口关闭
> 状态: **ready_for_review（E 级，模拟器）**；D/C（真机触控手感/读屏/硬解/HDR/后台/2in1）未验收
> 日期: 2026-11-11（第二轮 review fix：13:20–16:05）
> 设备: phone `127.0.0.1:5555`（Mate 90 Pro AVD，API 26，1280x2832；14:26–16:10 `hdc` Offline，本轮未用于截图；16:10 恢复在线并重装构建 C）；隔离 phone `127.0.0.1:10001`（Mate 80 Pro AVD，**API 24**，软件 6.1.0.126，1280x2832，本轮主要截图设备）；tablet `127.0.0.1:5557`（MatePad Pro 13，API 26，2880x1920）；foldable `127.0.0.1:5559`（Mate X7，API 26，折叠 1080x2444 / 展开 2210x2416）
> 证据等级: **E（模拟器）**；D/C 未验收；2in1 无可用实例/镜像，未验收
> 边界说明: 新增 `AvPlayerEngine.setVolume` + `PlayerController.setVolume`（纯增量，见 §3.3）。这是 F1 冻结接口的缺口：右竖滑音量必须有 AVPlayer 应用增益入口；除该增量和 `PlayerController.openItem` ENDED 修复外，未改 F1 其他语义。Reviewer 需确认该越界是否接受。
> 截图构建说明: 本轮 review fix 的截图来自隔离直启 harness（仅 `EntryAbility.loadContent` 从 `pages/Index` 改为 `pages/PlayerPage`，见 §4）；`PlayerPage.ets` 与 `features/player/**` 的 SHA-256 与生产构建完全一致。采集完成后生产 signed HAP 已恢复安装到 10001/5557。

## 1. 结论

- `PlayerPage.ets` 已从 F1 最小壳层重写为正式全屏播放页：SURFACE 视频层 + 黑底、加载/首帧/错误/结束/暂停/缓冲状态、顶部返回/标题/更多、中央播放暂停、底部进度/时间/倍速/音轨/字幕占位/锁定/旋转、OSD 3s 自动隐藏、单击显隐、双击播放暂停、长按 2x、横滑 seek HUD、左竖滑亮度、右竖滑应用音量、双指缩放（代码路径，未自动化）、触摸锁、单手模式、安全区/刘海适配、横屏控制区。
- 播放器固定深色主题；控制层使用纯色/半透明 scrim、1px 边框，播放态无 blur/材质/粒子；OSD 200ms 入/150ms 出、紧凑 sheet 250ms、More/面板 300ms、缩放回弹 `springMotion(0.35,0.86,0)`。
- 亮画面对比（review fix）：顶部 scrim `#CC000000→#00000000`、顶部栏底 `#A6000000`；底部 `#00000000→#E6000000`、进度/操作面板 `#A6000000`；控件胶囊 `#99000000`。10001 近白帧和 5557 平板亮帧复拍可读（§8）。
- 音轨 sheet 调用 `PlayerController.selectTrack`（日志 `selectTrack accepted index=1`）；倍速 sheet 调用 `PlayerController.setSpeed`（日志 `setPlaybackRate(1.5)` / `playbackRateDone rate=1.5`）；字幕入口为后续字幕任务占位，不渲染字幕，用户文案不含 F3/PlayerPage。
- **ENDED resume 覆盖已修复**：`openItem` 在 `snapshot.state === ENDED` 时保存 0 而不是视频末尾。隔离 phone 上真实复现：f2-local 播放到 ended（10:09:31）→ 切 f2-http（10:15:34）→ 重开 f2-local（10:15:37），日志 `open item id=f2-local start=0ms`，截图 `0:00 / 0:05`（`F2-ended-resume-reopen.png`）。同一 controller/页面，非重进页面。
- 手机横屏缺口关闭：上一轮 phone 5555、本轮 isolated phone 10001 均用底部“旋转”按钮和 `window.setPreferredOrientation` 真实切到横屏（`ORIENTATION applied=LANDSCAPE`、`WINDOW size=809x366 landscape`、`SURFACE changed rect=2832x1280`）；本轮最终截图为 10001 真实设备截图（5555 于 14:26 后 Offline）。
- 真实截图覆盖 phone 竖/横、tablet 横屏、foldable 折叠/展开、加载/播放/暂停/结束/错误/锁定/单手/HUD/sheet。未伪造；共享设备被 `com.telegram.haos.*` benchmark 抢占的过程与受影响项在 §6 说明。
- **第二轮 review fix 已闭环（2026-11-11 13:20–16:05）**：
  - 亮画面对比：顶部渐变 `#CC000000→透明` + 顶部胶囊 `#A6000000`，底部渐变 `透明→#E6000000` + 面板 `#A6000000`，控件胶囊 `#99000000`；在 10001 近白画面（HTTP 0:04）和 5557 平板亮画面（HTTP 0:05）复拍，标题/更多/旋转/时间均可读。
  - 遮挡：长按 HUD 显示时中央播放钮隐藏（`F2-longpress-hud.png`）；sheet 打开前同步清空 OSD，不再有底层胶囊透出（`F2-speed-sheet.png` 等）。
  - 状态清理：`showOsd` 在 locked 时短路（锁定时点击无 `OSD show` 日志）；`onPageHide` 调 `endLongPressSpeed`（实测 `long-press end reason=page-hide restore=1`）；`onPanCancel` 竖向隐藏 HUD/回写音量/恢复 OSD 定时器；边缘忽略 pan 后恢复定时器（代码 + 边界日志）。
  - 单手 Toggle：整行可点（点击文字区域实测 `ACTION one-hand=true`），Toggle 视觉 64x44vp；底部/顶部命中区 ≥44vp。
  - 文案：speed/audio/subtitle/error 已移除 `PlayerController.*`、`F3`、`PlayerPage`、`stage=prepare`、raw error code 等内部术语。
  - 证据修正：10001 按实际 **API 24** 标注；旧“横屏”截图被“旋转”动作的新截图替换；倍速 sheet 复拍为 **1.5x 选中**；旧构建截图逐张标注。

## 2. 改动文件

允许范围内新增/修改（未改 `Index.ets`、`main_pages.json`、`resources/`、F4/F5 媒体库文件、thirdparty/scripts/native）：

新增:
- `entry/src/main/ets/features/player/PlayerUiTokens.ets`
- `entry/src/main/ets/features/player/PlayerFormat.ets`
- `entry/src/main/ets/features/player/PlayerGestureMath.ets`
- `entry/src/main/ets/features/player/PlayerSurfaceController.ets`
- `docs/evidence/F2-player-ui.md`
- `docs/evidence/screenshots/F2/*.png`

修改:
- `entry/src/main/ets/pages/PlayerPage.ets`（重写正式页；导入只读使用 F4 `PlaybackHandoff` 的 launch/consume/openItem/reportProgress 契约；第二轮：sheet 同步清 OSD、单手整行可点、error 文案去内部 code/stage）
- `entry/src/main/ets/features/player/PlayerUiTokens.ets`（第二轮：加强亮画面 scrim/胶囊 token，见 §3.1）
- `entry/src/main/ets/engine/PlayerController.ets`
  - **ENDED resume 最小修复**：`openItem` 在 ENDED 时 `saveResumePosition(0)`，避免切源时用末尾位置覆盖 ENDED 写入的 0。
  - **增量**：新增 `setVolume(volume)` 透传（见 §3.3 边界说明）。
- `entry/src/main/ets/engine/AvPlayerEngine.ets`
  - **增量**：新增 `setVolume(volume)`，仅对 prepared/playing/paused/completed 调用 `AVPlayer.setVolume(0..1)` 并记录。无其他状态机/事件语义变化。

未改: `Index.ets`、`main_pages.json`、`resources/**`、`features/library/**`、`thirdparty/**`、`scripts/native/**`、其他域文档。

## 3. 实现要点

### 3.1 页面结构 / 状态

- 根 `Stack`：SURFACE 视频层（可 pinch/pan 变换，`.clip(true)`）→ 全屏手势层 → 加载/首屏/缓冲/结束遮罩 → OSD 层 → HUD → 错误遮罩 → sheet → 触摸锁 → toast。
- 状态由 `PlayerController.addListener` 驱动；不维护第二套播放布尔值。`PlayerEvent` 的 TIME/STATE/ENDED/ERROR/TRACKS/FIRST_FRAME/SPEED 分别更新位置、状态、错误、轨道、首帧、速度。
- 加载：首帧前全黑 overlay（spinner + “正在打开/准备播放”）；首帧后 rebuffer 延迟 300ms 显示“缓冲中”胶囊，避免闪烁。
- 错误：不透明全黑错误卡，覆盖视频层与 OSD，显示 friendlyText + code + stage/category；`RENDER clear reason=error` 后无残帧；重试/返回可点。
- 结束：半透明结束卡 + 重播按钮，OSD 保持可见、不自动隐藏；重播走 `togglePlayPause`，controller 在 ENDED 先 `seek(0)` 再 play。
- 暂停：中央播放图标 + 顶部“已暂停”chip，OSD 5s 后自动隐藏。
- OSD：播放 3s / 暂停 5s 自动隐藏；单击空白显隐；双击播放/暂停；错误/结束/锁定/sheet/拖动/HUD/读屏（`isScreenReaderOpenSync`）时不隐藏；运动减弱时动画 0ms。`showOsd` 在 locked 时短路（不显示 OSD）；sheet 打开时同步将 OSD opacity 置 0，避免底层胶囊透出；HUD 显示时中央播放钮隐藏。
- 触控目标：所有按钮 ≥44vp，中央 64vp，锁定解锁 48vp；按钮/滑块有 `accessibilityText/Role`；装饰层 `no-hide-descendants`；长标题单行省略。
- 安全区：`getWindowAvoidArea` 读取 SYSTEM/CUTOUT/SYSTEM_GESTURE/NAVIGATION_INDICATOR，取 max 并加 24/16/12vp 兜底；顶部/底部/左右内缩；刘海/横屏左右 cutout 不遮挡控件。
- 单手模式：仅 `width<600vp && portrait` 可用；顶部返回/标题/更多整体下移（≤140vp，250ms），底部控制仍在拇指区；旋转/展开自动关闭。
- 响应式：phone 竖屏、phone 横屏、tablet 大屏、foldable 折叠/展开均按窗口 vp 重排；大屏控制区 max 1200vp 居中；sheet max 640vp，横屏限高可滚动。
- F4 交接：`aboutToAppear` 先 `LibraryPlayback.consume()`，有 pending 时用 `openItem` 打开 fd 并 `reportProgress`；无 pending 时回退 router params/本地 rawfile；页面退出在 engine release 后关闭 fd。F2 只打开点击项，不实现 F4 队列/持久化。

### 3.2 手势

| 手势 | 实现 | 证据 |
|---|---|---|
| 单击 | OSD 显隐 | 日志 `GESTURE single-tap osdInteractive=false/true` → `OSD show/hide by single-tap` |
| 双击 | 播放/暂停 | `GESTURE double-tap state=playing` → `ACTION toggle-play` → paused |
| 长按 500ms | 临时 2.0x，松手/取消/超时/page-hide 恢复前值；HUD 显示时中央播放钮隐藏 | `setPlaybackRate(2)` → `GESTURE long-press end ... restore=1`；`F2-longpress-hud.png` |
| 横滑 | 轴锁；目标 = start ± Δx/width × clamp(10%duration,30s,180s)；HUD 预览；松手 `SEEK_CLOSEST` | `ACTION seek 122643ms reason=gesture-horizontal`；`F2-seek-hud.png` |
| 左竖滑 | 亮度 = start − Δy/(h·0.6)，`setWindowBrightness` 50ms 节流；退出恢复 -1 | `BRIGHTNESS gesture=50%..97%`；`F2-brightness-hud.png` |
| 右竖滑 | **应用增益**（AVPlayer.setVolume）0..1；HUD 明示“应用音量”；80ms 节流，松手补最终值 | `setVolume(0.88..0.53)`；`VOLUME gesture=53% app-gain`；`F2-volume-hud.png` |
| 捏合 | 双指 1–3x，放大后单指平移；双击不抢播放；复位 spring 0.86 | 代码路径；模拟器 `uitest` 无多指注入，未自动化验收（可选） |
| 边缘 | 横/竖 pan 起点距左右 <8vp 忽略，避免系统返回；忽略后恢复 OSD 定时器 | 代码 + `GESTURE pan ignored: edge` 路径 |
| 触摸锁 | 全屏块只留解锁；锁定时手势层/控件不可达；返回键先解锁 | `ACTION lock=true`；锁定时 swipe 无 GESTURE 日志；`F2-lock.png` |

### 3.3 音量边界说明（必须 Reviewer 确认）

- 按研究 G-05，音量手势默认 **应用增益**，不是系统媒体音量；系统音量仍由音量键/控制中心控制。
- F1 冻结的 `PlaybackEngine/PlayerController` 未暴露 `AVPlayer.setVolume`。`AVVolumePanel({volumeLevel})` 实测只显示面板、修改 `volumeLevel` **不会**改变系统音量（实测 14/15 → 实际仍 7/15），不能作为手势主路径。
- 因此新增纯增量：
  - `AvPlayerEngine.setVolume(volume)`：状态校验后调用 `AVPlayer.setVolume(clamp(0..1))`。
  - `PlayerController.setVolume(volume)`：released 时忽略，否则透传。
- 没有改动任何既有方法、状态机、事件、seek/切源语义；`setVolume` 不在 controller 命令队列中（同步、轻量）。这超出任务卡“PlayerController 仅 ENDED 修复”的字面边界，但不改已有语义，且是完成“右竖滑音量”验收的最小入口。

### 3.4 第二轮 review fix 实现点

- **scrim/胶囊对比**：`PlayerUiTokens` 调整 `SCRIM_TOP` `#B3→#CC`、`SCRIM_BOTTOM` `#CC→#E6`、`CONTROL_BAR_BG`/`CONTROL_PANEL_BG` `#4D/#59→#A6`、`CONTROL_CHIP` `#66→#99`。顶部标题整栏、底部时间/操作面板均为深色胶囊；独立按钮仍各有 60% 黑胶囊。
- **HUD/sheet 遮挡**：`centerButton` 条件含 `!hudVisible`；`openSheet` 同步 `cancelOsdHide()` + `osdInteractive=false` + `osdOpacity=0` + `osdOffset=4`，不再依赖 150ms 淡出。
- **状态清理**：`showOsd` 先判断 locked/sheet 并直接隐藏返回；`onPageHide` 调 `endLongPressSpeed('page-hide')` 后清 HUD/定时器；`onPanCancel` 对横向拖动/竖向手势分别隐藏 HUD、回写最终音量、`scheduleOsdHide()`；`onPanStart` 边缘忽略和 `onPanEnd` ignored 分支均恢复 OSD 定时器。
- **单手 Toggle**：整行 `Row` 增加 `onClick` + `accessibilityGroup/Text/Checked`，内部 Toggle `hitTestBehavior(None)`，整行 52vp、开关视觉 64x44vp；实测点击文字区域 `ACTION one-hand=true`。
- **文案**：`userErrorText()` 仅显示 `friendlyText`，并去掉与 `error.code` 相同的尾部数字；错误卡不再显示 `stage/category/raw code`。speed/audio/subtitle 说明改为用户语言（§8 截图）。
- **证据标注**：10001 改为 API 24；旧“横屏”按钮截图替换为“旋转”动作的新图；倍速 sheet 复拍为 1.5x 选中；旧构建截图在 §8 逐张标注。

## 4. 构建 / 签名 / 安装

```bash
cd E:/work/project/hy-player
source scripts/env.sh
hvigorw assembleHap --mode module -p product=default -p buildMode=debug --no-daemon
OHOS_SIGN_KEYSTORE_PWD=<SDK demo keystore password> scripts/sign-debug.sh
hdc -t 127.0.0.1:5555 install -r entry/build/signed/entry-default-signed.hap
hdc -t 127.0.0.1:5557 install -r entry/build/signed/entry-default-signed.hap
hdc -t 127.0.0.1:5559 install -r entry/build/signed/entry-default-signed.hap
hdc -t 127.0.0.1:10001 install -r entry/build/signed/entry-default-signed.hap
```

证据构建 A（2026-11-11 09:37，BUILD SUCCESSFUL；多数截图来源）:

| 产物 | 大小/哈希 |
|---|---|
| unsigned（F2 09:37 构建）`entry-default-unsigned.hap` | SHA-256 `714f629b379dc7dfbc351966bb355cef54e8e494636215887d04f72b267c9e8d`（文件大小未单独记录） |
| signed（构建 A，5555/5557/5559 截图所用）`entry-default-signed.hap` | SHA-256 `1bc606504cb8b327cf84c3891fb2201a771ee39b87875f5054a8e8929476fa11` |
| signed（构建 A，追加 10001 UDID 后重签，同一 unsigned 代码） | SHA-256 `ee0b5ec3a343c7eafaff9f71f7001e8352c12b42fda3ab067ccf5bf3ea958c79` |

- **共享工作区注意**：`entry/build/` 会被并行 worker 覆盖。当前磁盘上的 unsigned/signed 是本轮 **构建 C（14:07/14:10）**，哈希见下；构建 A/B 只用于旧截图，不要与当前磁盘 HAP 比对。Reviewer 复跑请以源码重新构建。

- 重新签名会产生新 profile UUID/哈希，属预期；代码哈希以下表 unsigned 为准。
- F2 源码文件哈希（本轮 review fix 后，生产构建与 harness 完全一致）：
  - `pages/PlayerPage.ets` `e8fa3a12671ec6ac363486abcf04aaf4e52e4ddd6d6c6a34403810d80a62439c`
  - `features/player/PlayerUiTokens.ets` `6aff2365667eb9b77ff909b53d10ca9cb711f483d665041cd23d98f4e3a9e791`
  - `features/player/PlayerFormat.ets` `814748c4ec2416d0c141b33534502ae18e87ebf9893d3895298c16ccf83258c3`
  - `features/player/PlayerGestureMath.ets` `847fd5b9d61c4e863b710c54269b153baf1264d0b9df99ef89d9f68a18cffade`
  - `features/player/PlayerSurfaceController.ets` `213e15dc0db77ef94445b6aa3128dad042d2bbbe0ced8da94b55a9eb91758bf2`
  - `engine/PlayerController.ets` `4f19d66ae8ebfc206d8677e97297287b9c23520d5a5276b2f594c7b537a0107b`
  - `engine/AvPlayerEngine.ets` `c28499bd6e3bc169a331d8f430f9ce60d79dd70c5ff4aa7e7f70373504c95f22`
- 构建 A（09:37，历史截图）：unsigned `714f629b…`；signed `1bc60650…`（早期设备）/`ee0b5ec3…`（追加 10001 UDID）。
- 构建 B（10:46，历史锁屏截图）：unsigned `c5758bc4…`；signed `ec3b9091…`。
- **Review fix 构建 C（14:07，最终源码）**：unsigned `d4cb6c203d3ebf208612b27c36c27810ffe42b690c527853c02defe028e44fa5`；signed（含 4 台在线 UDID）`1b90f509f6a3f991c88ff57f3bf9b6124caa4a288f609af77322b712d306cb26`。14:10 已 `install bundle successfully.` 到 phone 5555 与 isolated phone 10001；5555 于 14:26 后 `hdc Offline`，本轮截图改用 10001/5557；16:10 5555 恢复在线并再次 `install bundle successfully.` 构建 C（未补拍）。
- **证据 harness 构建 H（14:36）**：临时隔离副本（`E:/work/project/hy-player-f2shot`，采集后已删除），仅将 `EntryAbility.loadContent('pages/Index')` 改为 `('pages/PlayerPage')`；`PlayerPage.ets`/`features/player/**` 与生产构建 SHA-256 完全一致（见上）。unsigned `5bd6b20ac5271260aa7bea044e6e2611d36bc204578c56fc9b8bbf5c3c2b6069`；signed `a3369ccc0287833747594671b42d35c81f2837ccd8b5c3bc4b11d30085f35c0f`。安装到 10001/5557 完成截图；截图后已用构建 C signed `1b90f509…` 覆盖恢复两台设备并 `force-stop`。harness 仅用于绕过当前 F4-shell 无播放页入口（F4-shell 证据 §3.2：媒体库仅占位），不改 PlayerPage 逻辑。
- 本轮 `install bundle successfully.` / `verify-app success` 覆盖 5555（构建 C，安装后离线）、10001 与 5557（harness 后恢复构建 C）。

- 仅有既有 deprecated `getContext`/`router.back` 和 SurfaceLeasePage 2in1 提示 WARN；PlayerPage 无新增 ERROR。

## 5. 实测矩阵

| 场景 | 设备 | 结果 | 证据 |
|---|---|---|---|
| 本地 rawfile / 示例视频 | isolated 10001（最终构建） | `preparing→ready→playing→ended`，960x540，first-frame，2 轨；暂停/结束 UI 正常 | `F2-phone-portrait-playing.png`、`F2-ended.png`、§7.1 |
| HTTP MP4 | isolated 10001 / tablet 5557（最终构建） | `prepared duration=52209ms`，playing；近白/亮画面下 scrim 可读；HUD seek 与倍速可用 | `F2-phone-portrait-bright.png`、`F2-tablet-playing.png`、§7.2；旧 `F2-volume-hud.png`、`F2-seek-hud.png` |
| HLS | foldable 5559（旧构建；本轮 10001 HLS 复测遇网络错误 5400103，未重拍） | `prepared duration=634600ms`，6 轨（F1 同源），playing；长按/seek/音量/亮度实测 | `F2-foldable-unfolded-playing.png`、§7.3 |
| phone 横屏（“旋转”动作） | isolated 10001，API 24 | 点底部“旋转”后 `ORIENTATION applied=LANDSCAPE`；`WINDOW size=809x366 landscape`；surface 2832x1280；近白画面下标题/更多/旋转可读 | `F2-phone-landscape-playing.png`；§7.4 |
| phone 竖屏 | isolated 10001，API 24 | 控制层/安全区/长标题省略正常；顶部/底部深色胶囊 | `F2-phone-portrait-playing.png`、`F2-phone-portrait-bright.png` |
| tablet 横屏 | tablet 5557，API 26 | 2880x1920；亮画面下 `0:05 / 0:52` 与操作胶囊可读；控制区 max 1200vp | `F2-tablet-playing.png`；`F2-tablet-paused.png` 为旧构建 |
| foldable 折叠 | foldable 5559（旧构建） | 1080x2444；顶部/中央/底部完整，无溢出 | `F2-foldable-folded-playing.png`（旧构建，未重拍） |
| foldable 展开 | foldable 5559（旧构建） | 2210x2416；播放/HLS/加载正常 | `F2-foldable-unfolded-playing.png`、`F2-foldable-loading.png`（旧构建） |
| OSD 自动隐藏/单击 | isolated 10001（最终构建） | 3s 后隐藏；单击显示再单击隐藏；locked 时点击不显示 OSD | 日志 §7.5、§7.7 |
| 双击播放/暂停 | isolated 10001（最终构建） | 播放中双击 → paused；再双击 → playing | 日志 §7.5 |
| 长按 2x | isolated 10001（最终构建） | 500ms → `setPlaybackRate(2)`；HUD 居中；中央播放钮隐藏；松手恢复 1.0 | `F2-longpress-hud.png`；日志 §7.5 |
| 横滑 seek | foldable（旧构建） | HUD 目标 1:35（拖动中）；松手 `seek 122643ms` | `F2-seek-hud.png`（旧构建） |
| 左竖滑亮度 | foldable（旧构建） | 50% → 97%；窗口亮度实际变化；退出恢复 -1 | `F2-brightness-hud.png`（旧构建） |
| 右竖滑音量 | foldable（旧构建） | 100% → 53% 应用增益；`AVPlayer.setVolume` 生效；系统音量不变（按设计） | `F2-volume-hud.png`（旧构建） |
| 倍速 sheet | isolated 10001（最终构建） | 选中 **1.5x**；`setPlaybackRate(1.5)`、`playbackRateDone`；文案“当前 1.5x · 长按画面可临时 2x” | `F2-speed-sheet.png`；§7.6 |
| 音轨 sheet | isolated 10001（最终构建） | “内封音轨 1 条 · 点击切换”；当前轨高亮；无 `PlayerController.*` 文案 | `F2-audio-sheet.png`；§7.6 |
| 字幕入口占位 | isolated 10001（最终构建） | “字幕说明/暂不可用”；内封只读；外挂按钮禁用；无 F3/PlayerPage 文案 | `F2-subtitle-sheet.png` |
| 触摸锁 | isolated 10001（最终构建） | 锁后仅解锁；锁定点击/滑动无 OSD/seek 日志；解锁恢复；返回键先解锁 | `F2-lock.png`；§7.7 |
| 单手模式 | isolated 10001（最终构建） | 顶部返回/标题/更多下移到拇指区；底部控制不动；Toggle 整行可点 | `F2-onehand.png`、`F2-more-sheet.png`；§7.6 |
| ENDED resume 修复 | isolated 10001（构建 B/旧构建） | f2-local ended → 切 f2-http → 重开 f2-local：`start=0ms`，截图 0:00/0:05 | `F2-ended-resume-reopen.png`；§7.8（未重拍） |
| 404 错误 | isolated 10001（最终构建） | `5411007`；错误卡仅“媒体资源不存在（404）/请检查片源或网络后重试”，无 stage/category/code；不透明黑遮罩；重试/返回可用 | `F2-error-404.png`；§7.9 |
| 加载/首帧 | foldable / isolated | 首帧前全黑“正在打开/准备播放”，首帧后消失；rebuffer 300ms 胶囊 | `F2-foldable-loading.png`、`F2-ended-resume-reopen.png` |
| 安全区/刘海 | phone/foldable | `AVOID safe top=24/39 bottom=16/28 left/right=12`；控件内缩；手机导航条不遮挡按钮 | 截图 + 日志 |
| 深色主题 | 全设备 | 播放器固定黑底/白字/scrim；无 blur/材质/粒子 | 全部截图 |
| 动效 token | — | OSD 200/150ms、sheet 250/300ms、spring(0.35,0.86,0)；减少动效 0ms | 代码 `PlayerUiTokens.ets` |
| 无障碍 | phone/tablet | 44vp 热区、按钮/滑块 accessibilityText/Role、装饰层隐藏；读屏/大字体真机未验收 | 代码 + 截图 |
| 捏合缩放 | — | 代码实现；uitest 无多指注入；SURFACE transform 真机 D 未验收 | 未验收（可选） |
| 2in1 | — | 本机无 2in1 实例/镜像，无法启动 | 未验收 |

## 6. 共享设备与证据说明

- phone 5555 / tablet 5557 / foldable 5559 被其他并行任务的 `com.telegram.haos.benchmark` / `bridgesmoke` 多次抢占前台（F1 已记录同类问题）；出现过 `uitest dumpLayout` 超时、点击落到 benchmark、页面被系统返回手势弹回 library。
- 隔离 phone `127.0.0.1:10001`（Mate 80 Pro AVD，**HarmonyOS 6.1.0.126 / API 24**，1280x2832）在上一轮用于避开 benchmark；本轮 benchmark 也出现在 10001/5557/5559，且 5555 于 14:26–16:10 `hdc Offline`。本轮截图在 10001/5557 上以“快速操作窗口”完成，个别交互被 benchmark 抢前台中断后重试；未使用被抢占时的错误前台截图。
- 当前 F4-shell（`Index→HomePage`）媒体库为占位、无播放页入口（F4-shell 证据 §3.2）；为在**不改 Index/resources** 的前提下进入 PlayerPage，本轮用隔离副本只改 `EntryAbility.loadContent` 做直启 harness（§4）。harness 的 `PlayerPage.ets`/`features/player/**` SHA-256 与生产构建一致；截图后生产 HAP 已恢复。
- 受影响但已用其他方式补齐的项：
  - phone 5555 的 ENDED resume 切源测试被 benchmark 打断；同一代码在 isolated 10001 上完成并保留真实日志/截图。
  - foldable/HUD/亮度/音量/seek/tablet-paused/ENDED-resume 截图仍为旧构建（构建 A/B）；本轮未重拍的部分在 §8 逐张标注。
- 未伪造任何截图或设备；所有图片为 `uitest screenCap` 后 `hdc file recv` 的 PNG，未做内容编辑。

## 7. 关键日志（真实 hilog）

tag: `PlayerPage` / `PlayerController` / `AvProbe`，domain `0x0000`。

### 7.1 本地/HTTP/HLS 播放

```text
PLAYER state idle -> preparing open 示例视频
stateChange prepared reason=USER
prepared duration=5055ms video=960x540
PLAYER state preparing -> ready
PlayerController: READY + wantsPlay => play
startRenderFrame (first frame handed to display module)
stateChange playing reason=USER
PLAYER state ready -> playing
PLAYER state playing -> ended
```

HTTP: `prepared duration=52209ms video=854x480`；HLS: `prepared duration=634600ms video=848x480`，6 轨（同 F1）。

### 7.2 ENDED resume（关键）

隔离 phone 10001：

```text
10:09:25.761 PlayerController: open item id=f2-local start=0ms source=rawfile:probe_local.mp4
10:09:31.638 AvProbe: PLAYER state playing -> ended
10:09:31.635 AvProbe: stateChange completed reason=USER
10:15:34.087 PlayerController: open item id=f2-http start=0ms source=https://media.w3.org/.../trailer.mp4
10:15:37.865 PlayerController: open item id=f2-local start=0ms source=rawfile:probe_local.mp4
```

- 修复前：切 f2-http 时 `openItem` 会把 f2-local 的结束位置（~5055ms）写回 resume map，重开 f2-local 会从末尾开始。
- 修复后：ENDED 时保存 0；重开日志 `start=0ms`，截图 `0:00 / 0:05`（`F2-ended-resume-reopen.png`）。
- 同一 controller/同一 PlayerPage；不是返回 library 后新开页面。

### 7.3 手势 HUD

```text
VOLUME gesture=88% app-gain
AvProbe: setVolume(0.88) call state=playing
...
GESTURE vertical end brightness=50% volume=53% app-gain
BRIGHTNESS gesture=60% ... BRIGHTNESS gesture=97%
GESTURE vertical end brightness=97% volume=53% app-gain
ACTION seek 122643ms reason=gesture-horizontal
GESTURE seek end target=122643
```

- 音量/亮度仅在手势期间/结束后 HUD 显示；松手 900ms 后消失。
- 音量是 **应用增益**；系统音量保持 7/15（首次 AVVolumePanel 方案实测不生效，已移除）。

### 7.4 phone 横屏（10001，API 24，底部“旋转”按钮）

```text
15:05:32.824 PlayerPage: ACTION orientation=LANDSCAPE
15:05:32.831 PlayerPage: ORIENTATION applied=LANDSCAPE
15:05:33.321 PlayerPage: WINDOW size=809x366 landscape
15:05:33.340 PlayerPage: SURFACE changed len=13 rect=2832x1280
15:05:33.340 AvProbe: SURFACE attach ... same=true
```

- 只收到 `SURFACE changed`（同一 surface/lease），无 `createAVPlayer`；控制层在 2832x1280 下完整可见。
- 手机竖屏→横屏→竖屏使用底部“**旋转**”按钮（中性文案）；旧截图中的“横屏”按钮为历史构建，已替换。

### 7.5 OSD / 双击 / 长按 / 取消清理

```text
GESTURE single-tap osdInteractive=false opacity=0.00
OSD show by single-tap
GESTURE single-tap osdInteractive=true opacity=1.00
OSD hide by single-tap
GESTURE double-tap state=playing
ACTION toggle-play state=playing
stateChange paused reason=USER
PLAYER state playing -> paused
GESTURE long-press speed=2.0 previous=1
AvProbe: setPlaybackRate(2) call state=playing
GESTURE long-press end reason=release restore=1
AvProbe: setPlaybackRate(1) call state=playing

15:49:08.959 PlayerPage: GESTURE long-press speed=2.0 previous=1
15:49:09.666 PlayerPage: PAGE onPageHide
15:49:09.666 PlayerPage: ACTION speed 1
15:49:09.666 PlayerPage: GESTURE long-press end reason=page-hide restore=1
```

### 7.6 音轨 / 倍速 / sheet 遮挡

```text
PlayerPage: ACTION select-track 1
AvProbe: selectTrack index=1 state=paused
AvProbe: selectTrack accepted index=1
AvProbe: getTrackDescription count=2
PlayerPage: TOAST 已切换音轨

15:20:00.252 PlayerPage: ACTION speed 1.5
15:20:00.252 AvProbe: setPlaybackRate(1.5) call state=completed
15:20:00.253 PlayerPage: EVENT speed=1.5
15:20:00.281 AvProbe: playbackRateDone rate=1.5
15:21:33.091 PlayerPage: SHEET open kind=audio

（三张 sheet 截图均无底层 OSD 胶囊；openSheet 同步 osdOpacity=0）
```

- 本轮 1.5x 截图是在本地 5s 视频 ended 态选择，日志 `state=completed`；上一轮 paused 态日志同样为 `setPlaybackRate(1.5)` / `playbackRateDone rate=1.5`。

### 7.7 触摸锁

```text
15:32:13.107 PlayerPage: ACTION lock=true
（锁定期间点击画面：无 OSD show 日志；swipe 无 GESTURE seek/brightness/volume 日志）
15:45:34.758 PlayerPage: ACTION lock=false
15:45:34.758 PlayerPage: TOAST 已解锁
```

- `showOsd` 在 locked 时短路；锁定卡为不透明 `#FF1C1C1C`，结束卡不穿透。

### 7.8 404 错误

```text
15:28:15.106 PlayerPage: STATE error: show opaque error card
15:28:15.106 AvProbe: RENDER clear reason=error
15:28:15.110 AvProbe: on(error) code=5411007 stage=prepare message=IO Resource Not Found: NET_ERR-server-IO error
15:28:15.111 PlayerPage: EVENT error code=5411007
```

- 错误卡为不透明黑；视频区无上一媒体残帧。
- 用户文案仅“播放失败 / 媒体资源不存在（404）/ 请检查片源或网络后重试”；`stage=prepare`、`category`、raw code 只进 hilog。
- 错误卡“重试”可点并重新 open；“返回”可点并退出播放页（旧构建日志：`LEASE released`）。

## 8. 截图（`docs/evidence/screenshots/F2/`）

> 标注：**H** = 本轮 review fix harness（PlayerPage 源码与生产构建一致）；**A/B** = 历史构建，未重拍，仅用于未受本轮修改影响的界面（差异逐张注明）。

| 文件 | 内容 | 分辨率 | SHA-256 |
|---|---|---|---|
| `F2-phone-portrait-playing.png` | **H** 10001 API24 竖屏，probe_local 播放 0:01/0:05，OSD + 深色胶囊 | 1280x2832 | `73869cd53a9c2a3230837fdfceec622683594c187456a5c361471ab0681b2559` |
| `F2-phone-portrait-bright.png` | **H** 10001 竖屏，HTTP 近白画面暂停 0:04/0:52；标题/更多/时间可读 | 1280x2832 | `7de417edf48b242975122c51b1e5f356682666f7a54dd1fc88336fd7b4a38865` |
| `F2-phone-landscape-playing.png` | **H** 10001 点“旋转”后横屏 2832x1280，HTTP 近白画面；标题/更多/旋转可读 | 2832x1280 | `d6bad1716d4ce0f23f8106640b738364a6ec1246770e5b2ec89e04154509547c` |
| `F2-tablet-playing.png` | **H** tablet 5557 API26 横屏 2880x1920，HTTP 亮画面 `0:05 / 0:52`，时间/控件可读 | 2880x1920 | `2bb997c223da203de4f7e779839bb5ebab2f0e6436289cbe6ac5b23245474597` |
| `F2-tablet-paused.png` | tablet 暂停（**A**，本轮未重拍；不含本轮 scrim） | 2880x1920 | `c14d68e5745b078cdf08c698490f5283dc85d83dda291c13199fcf27e3a8cea9` |
| `F2-more-sheet.png` | **H** More sheet：测试片源 + 单手 Toggle 整行可点；底层 OSD 隐藏 | 1280x2832 | `170f6d58e3023ba62040cea99238d0d7c1fda6aa7060b2192ce31422627d123c` |
| `F2-onehand.png` | **H** 单手模式开启：顶部控件下移，底部控制不动 | 1280x2832 | `5b42e9901aaaf79787eae56f507cae8e9b3c41a513453f8f7fb99cf2a21bcdef` |
| `F2-longpress-hud.png` | **H** 长按 HUD“临时倍速 2.0x / 松开恢复 1.0x”，中央播放钮隐藏 | 1280x2832 | `acf08e681e85b546633e5aee3ef6d86909a332150bed7c4e5accbcf6be9fd6ea` |
| `F2-speed-sheet.png` | **H** 倍速 sheet，**1.5x 选中**，文案“当前 1.5x · 长按画面可临时 2x” | 1280x2832 | `3c8a785a7a7efc7769eb536fa9cf404d78b604ae37ab9d93abde09ddbe200c1a` |
| `F2-audio-sheet.png` | **H** 音轨 sheet，“内封音轨 1 条 · 点击切换”，无 `PlayerController.*` | 1280x2832 | `fe68fb9f2920885161ae05c07f5a9d470670ab8357509af7b9d084bffdc1888d` |
| `F2-subtitle-sheet.png` | **H** 字幕占位说明 + 只读轨 + 禁用外挂按钮；无 F3/PlayerPage | 1280x2832 | `e31213a1d9242c88cac48b8c96499811edbf841ede1d41b1c73294ff26d3365f` |
| `F2-error-404.png` | **H** 404 错误卡：仅“媒体资源不存在（404）/请检查片源或网络后重试”；无 code/stage | 1280x2832 | `f78cf532065db5eeba51a87fcf6bb7aa823e4b142cc1542bfc534afe70252559` |
| `F2-lock.png` | **H** 触摸锁：不透明锁定卡 + 提示；仅解锁按钮，无底层控件 | 1280x2832 | `b28936da8c485467c63ea92ecb67d7207b898f9dc4f83e90a6ae5d4c4fe45528` |
| `F2-ended.png` | **H** 结束卡 + 重播 + 底部控制 | 1280x2832 | `5ae4505ad7e01ccd12d569beb210560512516f942f8d10e2ec485d1a18c720e7` |
| `F2-isolated-phone-playing.png` | **H** 10001 示例视频播放 OSD（与 portrait 同图） | 1280x2832 | `73869cd53a9c2a3230837fdfceec622683594c187456a5c361471ab0681b2559` |
| `F2-foldable-folded-playing.png` | foldable 折叠本地播放 OSD（**A**，未重拍） | 1080x2444 | `680d7e526587d6fb01b0b2dfdee25d12c9a247ec7b0e66b4bfdd35bf7cf3e2c9` |
| `F2-foldable-unfolded-playing.png` | foldable 展开 HLS 播放（**A**，未重拍） | 2210x2416 | `98467b0f17d2e6339b893ba24d906992ea2d9013430abfb20c3431ef4cad69d1` |
| `F2-foldable-landscape-ended.png` | foldable 横屏结束卡（**A**，未重拍） | 2444x1080 | `2bd3e9542ede5ae6203c2f14de86de07f6f0f1c55931089cab8b88c34ce9c4ad` |
| `F2-foldable-loading.png` | HLS 加载中（**A**，未重拍） | 2210x2416 | `99a80f1eafbb9ebb39c066e2c0d7984686b740d5c87110e0af7bcbf05f99d552` |
| `F2-volume-hud.png` | 右竖滑应用音量 HUD 53%（**A**，未重拍；HUD 视觉同最终） | 1080x2444 | `3204ef86eea629874ab040464548585768ba06f38f1eb558ad3f3319d8f997f2` |
| `F2-brightness-hud.png` | 左竖滑亮度 HUD 97%（**A**，未重拍） | 1080x2444 | `eb5f735686429c148d8fdfb9c18cce16379ce64c63067930f694389b33a6133b` |
| `F2-seek-hud.png` | 横滑 seek HUD“快进 1:35 +0:04”（**A**，未重拍） | 1080x2444 | `1075f2d242a1661cc9ef5bec3c237fc97cb3e2e9beee193228765edbd3589124` |
| `F2-ended-resume-reopen.png` | ENDED 切源后重开 f2-local 0:00/0:05（**B**，未重拍；ENDED 逻辑本轮未改） | 1280x2832 | `45812bacb1bbca8c40cba102150be39f5a364258a857afc54b9f6ce75ede7595` |

- 所有 PNG 均由 `uitest screenCap` + `hdc file recv` 取得，未做内容编辑。
- **H** 截图来自 §4 的直启 harness，设备为 10001（API24）与 5557（API26）；harness 的 PlayerPage/features 哈希与生产构建一致，截图后生产 HAP 已恢复。**A/B** 截图为历史构建，未重拍的原因：5555 本轮 Offline，10001/5557/5559 被 benchmark 占用；A/B 图的差异仅限本轮 scrim/文案，已在对应行注明。
- 旧 `F2-phone-landscape-playing.png`（带“横屏”按钮）已被本轮“旋转”动作截图替换；旧 `F2-speed-sheet.png`（1.0x 选中/含 `PlayerController.setSpeed`）已被 1.5x 新图替换；旧 speed/audio/subtitle/error 文案截图不再作为验收依据。

## 9. 限制 / 剩余风险

1. **仅模拟器 E**：真机触控手感、读屏、大字体、高对比、震动、硬解/HDR/DRM、后台/AVSession、PiP 回归均未验收（D/C）。
2. **2in1 未验收**：本机 Emulator 无 2in1 实例/镜像，无法启动；按任务卡标未验收。
3. **音量语义**：右竖滑是应用增益（AVPlayer.setVolume），不是系统媒体音量；HUD 已明示“应用音量”。若产品要求系统音量，需要另行决策/权限或 AVSession。
4. **接口越界**：为提供音量手势，新增 `AvPlayerEngine.setVolume`/`PlayerController.setVolume`（见 §3.3）；Reviewer 需确认是否接受。除此之外未改 F1 语义。
5. **快速切源竞态**：连续快速切源（本地→HTTP→本地）时 F1 engine 曾在 HTTP→local 排队期间报 `5400102 unsupported audio interrupt/video scale/rate`（`on(error)`），随后 reset/reopen 恢复，无 crash；播放页可能短暂显示错误/加载。属 F1 队列/状态机既有行为，建议 F1.5 收口。
6. **捏合缩放未自动化**：`uitest` 不支持多指注入；SURFACE 上 scale/translate 的真机行为未验收（研究 G-06-A/D）。
7. **读屏/大字体未真机**：已加 accessibilityText/Role、44vp 热区；`isScreenReaderOpenSync` 时禁自动隐藏，但模拟器无法验证读屏。
8. **导航指示条**：phone 上 `navigationIndicator` 隐藏 API 未完全生效（截图底部仍有系统条），控件已通过 safeBottom 避开，无遮挡。
9. **共享设备**：phone/tablet/foldable 被 Telegram benchmark 偶发抢占；本轮 5555 在 14:26 后 `hdc Offline`，10001/5557/5559 也出现 benchmark 前台。所有采用证据均为本应用前台时的真实截图/日志；被抢占时的错误前台截图未采用。隔离 phone 完成了本轮主要截图。
10. **F4 队列**：只打开点击项，不实现 F4 的完整队列/持久化/自动下一集；进度回报调用 F4 `PlaybackHandoff.reportProgress`。
11. **字幕**：仅入口占位；F3 接入前不解析/不渲染。
12. **视频比例**：部分源在 SURFACE 上呈覆盖/裁切观感（AVPlayer `videoScaleType` 由 F1 设置），F2 未改引擎渲染语义。
13. **截图直启 harness**：当前 F4-shell（`Index→HomePage`）媒体库为占位、无 PlayerPage 入口；H 截图在隔离副本中仅改 `EntryAbility.loadContent` 直达 `pages/PlayerPage`，PlayerPage/features 源码哈希与生产构建一致（§4）。harness 不是交付代码，生产 HAP 已恢复；评审复跑应通过 F4-library 或 router params 进入。
14. **旧构建截图**：foldable、亮度/音量/seek HUD、tablet-paused、ENDED-resume 截图来自构建 A/B，未在最终 scrim 下重拍；这些界面不受本轮 HUD/sheet/文案修复影响，但顶部/底部 scrim 颜色与最终不同，已在 §8 标注，不作为亮画面对比证据。

## 10. Reviewer 验证建议

1. 检查改动清单：`PlayerPage.ets`、`features/player/**`、Controller 的 ENDED 修复与 `setVolume` 增量、Engine 的 `setVolume` 增量；确认未改 Index/main_pages/resources/F4 文件/thirdparty。
2. 复跑构建/签名/安装（§4）；当前 F4-shell 无播放页入口，需从 F4-library 或 router params 进入 PlayerPage；仅在证据采集时可使用 §4 的直启 harness（不得当作交付路由）。
3. 播放/暂停/结束：本地 5s 结束后应显示结束卡，点“重播”从 0 播放；中央按钮与双击均可切换；暂停时顶部“已暂停”。
4. 手势：
   - 播放中单击空白：OSD 隐藏/显示；双击：暂停/播放。
   - 长按：HUD 2.0x，松手恢复；日志 `setPlaybackRate(2)` → `setPlaybackRate(1)`。
   - 横滑：HUD 目标时间/增量，松手 seek；日志 `ACTION seek ... reason=gesture-horizontal`。
   - 左竖滑：HUD 亮度 0–100%，窗口亮度变化；退出恢复。
   - 右竖滑：HUD“应用音量”，日志 `setVolume(0.x)`；系统音量不变是设计。
5. 倍速/音轨：sheet 可点，日志 `setPlaybackRate(1.5)` / `selectTrack accepted`；倍速选中值应为 **1.5x**；字幕入口显示“字幕说明/暂不可用”，不含 F3/PlayerPage 术语。
6. 锁定：底部“锁定”后仅“解锁”可点；锁定时点击/横滑/竖滑无 OSD 或 GESTURE 日志；解锁恢复。
7. ENDED resume：使用 More 测试源重复 §7.2 三条日志，确认第二次 `open item id=f2-local start=0ms`（修复前为 `start=5055ms`）。
8. 错误：More → 错误源 404；应进入 error（code 5411007），视频区全黑无残帧；用户文案仅“媒体资源不存在（404）/请检查片源或网络后重试”，无 stage/category/raw code；“重试”可再次 open，“返回”退出。
9. 方向/自适应：phone 竖屏点“旋转” → 横屏 2832x1280，控制层完整；tablet 2880x1920；foldable 折叠 1080x2444 / 展开 2210x2416。2in1 无实例，标未验收。
10. 逐张打开 §8 截图检查：无溢出/截断/黑屏/锁死；横屏控制层可见；长标题省略；错误遮罩无残帧；安全区不遮挡。
11. 检查日志：
    ```bash
    hdc -t 127.0.0.1:5555 shell "hilog -x -T PlayerPage,PlayerController,AvProbe,LibraryPlayback"
    ```

## 11. 接续复验（2026-11-11 11:10–11:40）

> 背景：上一轮 worker 因模型路由失败中断；本轮先核对已有 F2 文件/截图，未新建第二套实现或证据目录。源码哈希与 §4 完全一致，复验未改 F2 源码。**本节为 11:10–11:40 历史记录，最终状态以 §12 为准。**

### 11.1 构建 / 签名 / 安装

- `hvigorw assembleHap --mode module -p product=default -p buildMode=debug --no-daemon` → `BUILD SUCCESSFUL`（11:12，33 tasks）。
- unsigned HAP SHA-256 `c5758bc4bd00069161cebdfee7a4518ee3daf0c1afb2a0f46af33616faeaf606`，与 §4 “锁屏视觉补丁构建（最终代码）”一致，证明当前源码就是 F2 证据对应代码。
- 重新签名（`OHOS_SIGN_KEYSTORE_PWD` 由执行环境提供，不落盘）得到 signed HAP SHA-256 `66148f61542470f9e7ee38bcd8fa924cf4abf02f05453efc39129241f6e308ee`。该哈希与 §4 不同属预期：本次 profile 重新生成 UUID/时间并包含 4 台在线设备 UDID。
- `hdc -t 127.0.0.1:5555 install -r ...` → `install bundle successfully.`；`hdc -t 127.0.0.1:10001 install -r ...` → `install bundle successfully.`。
- 复验时 phone 5555、tablet 5557、foldable 5559 仍被 `com.telegram.haos.benchmark` 占用前台；本轮只对 5555 执行安装，未抢占其他 worker 的前台。功能复验使用隔离 phone 10001（Mate 80 Pro AVD，**API 24**，1280x2832）。tablet/foldable 截图沿用 §8 的同一 unsigned 构建，不重复截图。

### 11.2 实测结论（10001，全部为真实 hilog/截图）

| 项 | 结果 | 关键日志/证据 |
|---|---|---|
| 本地/HTTP/HLS | 均 `prepared→ready→playing`，首帧、轨道正常；HTTP `duration=52209ms`，HLS `duration=634600ms`、6 轨 | `prepared duration=5055ms/52209ms/634600ms`；`startRenderFrame`；`track #...` |
| ENDED 切源重开 | 本地 `ended`（11:15:16）→ HTTP `open item id=f2-http start=0ms`（11:16:09）→ 重开本地 `open item id=f2-local start=0ms`（11:17:28） | 修复前第二次打开会因切源覆盖 resume 而从文件尾部开始；见 §7.2 |
| OSD | 播放中 3s 自动隐藏；单击显示、再单击隐藏；暂停时保持 | `GESTURE single-tap osdInteractive=false/true` → `OSD show/hide by single-tap` |
| 双击 | 播放→暂停→播放 | `GESTURE double-tap state=playing/paused`、`ACTION toggle-play` |
| 长按 2x | 500ms 进入 2.0x，松手恢复 1.0x | `GESTURE long-press speed=2.0 previous=1`；`setPlaybackRate(2)`；`... end reason=release restore=1` |
| 横滑 seek | HUD 目标；松手 `ACTION seek 65066ms reason=gesture-horizontal` | `GESTURE seek end target=65066` |
| 底部进度条拖动 | 拖动松手 `ACTION seek 374346ms reason=slider`；完成 `seekDone requested=374346ms actual=374411ms state=playing` | 11:43:05–11:43:09 日志 |
| 左竖滑亮度 | HUD 88%→100%，窗口亮度实际变化 | `BRIGHTNESS gesture=...`、`GESTURE vertical end brightness=100%` |
| 右竖滑音量 | 应用增益 100%→41%，`AVPlayer.setVolume` 生效 | `setVolume(0.41)`、`VOLUME gesture=41% app-gain` |
| 倍速 sheet | 1.5x 选中，`playbackRateDone rate=1.5` | `ACTION speed 1.5`、`setPlaybackRate(1.5)` |
| 音轨 sheet | HLS 4 条音轨展示；点选后 `TOAST 已切换音轨` 并刷新轨道 | `ACTION select-track`（F1 日志）、`已切换音轨` |
| 字幕入口 | 占位说明、内封轨只读、外挂按钮禁用（历史文案含 F3，最终已移除） | `字幕说明`、`添加外挂字幕（暂不可用）` 禁用；见 §12 |
| 锁屏 | 锁定后 swipe 无 seek/亮度/音量日志；仅“解锁”可点；返回键先解锁 | `ACTION lock=true/false`；锁定期间无新 GESTURE 日志；`keyEvent Back` → `ACTION lock=false` |
| 横竖屏 | `ORIENTATION applied=LANDSCAPE` → `WINDOW size=809x366 landscape` → `SURFACE changed rect=2832x1280`；回竖屏 `366x809` / `1280x2832` | 无 `createAVPlayer`，同一 lease/epoch |
| 404/重试 | 全黑错误卡，无残帧；重试重新 open；返回退出并 release | `RENDER clear reason=error`、`ACTION retry`、`PAGE onPageHide`、`LEASE released` |

### 11.3 截图复核

- （历史记录）当时 §8 的 21 张 PNG SHA-256 与文件逐一比对一致；本轮已替换/新增截图并重新计算，最终 23 张以 §8/§12 为准。
- （历史记录）横屏日志已复验；本轮已用 10001 重新截取“旋转”后的横屏图。

### 11.4 新发现问题（不影响 F2 验收，转 F1/F1.5）

- 404 时 AVPlayer 会连续回调 `5411007`（IO/404）与 `5400102`（prepare 失败），F2 错误卡按最后回调展示，可能显示 5400102 而非 5411007；错误遮罩、重试、无残帧均正常。建议 F1 对同一 open 的后续通用错误做去重/保留首个具体错误。

### 11.5 仍未验收

- 真机触控手感、读屏/大字体、硬解/HDR/DRM、后台/AVSession/PiP 回归：D/C 未验收。
- 2in1：无可用实例/镜像，未验收。
- 捏合缩放：代码路径存在，`uitest` 无法注入多指，未自动化验收（可选）。

## 12. 第二轮 review fix 记录（2026-11-11 13:20–16:05）

> 背景：F2 代码/视觉 review 均 PASS_WITH_NOTES；原 fix worker 因模型路由 404 中断。本轮先核对已有修改，补齐剩余项，重建/签名/安装并重拍关键截图。

### 12.1 代码改动（仅边界内）

| 文件 | 改动 |
|---|---|
| `pages/PlayerPage.ets` | sheet 打开时同步清空 OSD（不再依赖 150ms 淡出）；单手 Toggle 整行可点（Row onClick + Toggle hitTest None + 整行无障碍）；error 用户文案仅 `friendlyText`，去掉 `stage/category/raw code`；保留上轮 `showOsd` locked 短路、`onPageHide` endLongPress、`onPanCancel`/边缘 pan 定时器清理、HUD 隐藏中央钮。 |
| `features/player/PlayerUiTokens.ets` | `SCRIM_TOP #CC`、`SCRIM_BOTTOM #E6`、`CONTROL_BAR_BG/CONTROL_PANEL_BG #A6`、`CONTROL_CHIP #99`。 |
| `engine/PlayerController.ets` / `AvPlayerEngine.ets` | 未再改；沿用上轮 ENDED resume 修复与 `setVolume` 增量（哈希未变）。 |

- 未改 `Index.ets`、`main_pages.json`、`resources/**`、`engine` 其他语义、`thirdparty/**`、`scripts/native/**`。
- 最终源码哈希见 §4；生产构建 C 与 harness 的 PlayerPage/features 哈希一致。

### 12.2 构建 / 安装

- 构建 C（14:07）：unsigned `d4cb6c20…`，signed `1b90f509…`；安装 5555/10001 成功。5555 在 14:26–16:10 Offline，本轮未参与截图；16:10 恢复后已重装构建 C。
- 证据 harness H（14:36）：临时隔离副本（采集后已删除）只改 `EntryAbility.loadContent` 直达 PlayerPage；unsigned `5bd6b20a…`，signed `a3369ccc…`；安装 10001/5557 截图；完成后生产 signed `1b90f509…` 已恢复 10001/5557。
- 设备实际：10001 **API 24**（6.1.0.126），5557 API 26，5559 API 26；未把 10001 写成 API 26。
- 恢复验证：10001 冷启动显示 F4-shell 媒体库占位（生产 `Index→HomePage`），确认直启 harness 已被生产 HAP 覆盖。

### 12.3 截图更新

- 重拍并替换：`F2-phone-portrait-playing`、`F2-phone-landscape-playing`（“旋转”动作）、`F2-longpress-hud`（中央钮隐藏）、`F2-speed-sheet`（1.5x 选中）、`F2-audio-sheet`、`F2-subtitle-sheet`、`F2-error-404`、`F2-lock`、`F2-ended`、`F2-onehand`、`F2-isolated-phone-playing`。
- 新增：`F2-phone-portrait-bright`（10001 近白帧）、`F2-more-sheet`（Toggle 整行可点）、`F2-tablet-playing` 改为 5557 亮画面（时间可读）。
- 未重拍并逐张标注：foldable 4 张、亮度/音量/seek HUD、tablet-paused、ENDED-resume（构建 A/B；5555 Offline + 设备 benchmark 占用）。这些图不作为本轮亮画面对比依据。
- 旧“横屏”按钮截图、1.0x 倍速旧图、含 `PlayerController.*`/`F3`/`stage=prepare` 的旧文案图均已替换；不再作为验收依据。

### 12.4 实测复核

- 亮画面对比：10001 竖屏 HTTP 近白帧 `0:04/0:52`、横屏 2832x1280 近白帧、5557 平板亮帧 `0:05/0:52`，标题/更多/旋转/时间均可读（§8 图）。
- HUD/sheet 遮挡：长按 HUD 时中央播放钮不显示；speed/audio/subtitle sheet 下无底层 OSD 胶囊。
- 状态清理：锁定时点击无 `OSD show` 日志；长按 + Home 退后台实测 `GESTURE long-press end reason=page-hide restore=1`；sheet 打开/关闭定时器与 OSD 恢复；边缘 pan 分支调用 `scheduleOsdHide()`（代码）。
- 单手 Toggle：点击文字区域即 `ACTION one-hand=true`；截图顶部控件下移。
- 文案：speed/audio/subtitle/error 截图与源码均无 `PlayerController.*`、`F3`、`PlayerPage`、`stage=prepare`、`category`、raw code。
- 构建 `BUILD SUCCESSFUL`；安装 `install bundle successfully.`；`verify-app success`。PlayerPage 无新增 ERROR。

### 12.5 仍未验收 / 剩余风险

- D/C 未验收：真机触控手感、读屏/大字体、硬解/HDR/DRM、后台/AVSession/PiP。
- 2in1、捏合缩放未验收（同 §9）。
- 5555 在截图窗口期 Offline，未用 5555 重拍；旧 5555 截图不再作为本轮证据，H 截图设备为 10001/5557。5555 于 16:10 恢复在线并重装构建 C，但未补拍。
- H 截图使用直启 harness（仅入口差异），生产 HAP 已恢复；评审若要求“从生产壳层进入”的截图，需等 F4-library 入口接入后重拍。
- 共享设备 benchmark 会抢占前台；本轮未采用被抢占时的错误截图。

## 2026-11-23 P-02 本地滑尺复验

同一 API 26 x86_64 模拟器与 30 秒合成本地 FD 样本，使用可见滑尺的暂停点击验证目标稳定性。修复前 `4de089af` 的一次点击发出 12,292 ms 和旧位置 1,208 ms 两个 SDK 请求，随后采样显示 `T14 01.208 F0029`。[修复前合成帧](artifacts/p02-t14-before-crop.png) · [原主包](artifacts/p11-v2-4de089af-signed.hap)

本次合入只改动 `PlayerPage.ets`，其 SHA-256 为 `26e5d369c241707f65af83f16a872094bb04879aec154864b55edbf945e10872`。DevEco 构建用时 17.481 秒，前后 2,049 项输入清单一致，SHA-256 为 `712de8fba048a6fa0f2c6ddf89f6456fe0bbb6f47f9e78bcf3f7e0d5b2ec6256`。重装 SDK 验签的普通 HAP 后复验，包为 11,172,874 字节，SHA-256 为 `4fe3fbfa0bef724640973219b7218ed7c5da5cce393b72cccaf9c87443da8855`。[普通调试签名 HAP](artifacts/p02-4fe3fbfa-signed.hap)

| 复验 | 观测 |
| --- | --- |
| 诊断包，显示滑尺后点击 | Begin 和 Click 均为 12,292 ms。随后 End 携带旧值 1,169 ms。SDK 只收到一次 12,292 ms 请求。 |
| 诊断包，拖动滑尺滑块 | 从 12,292 ms 拖至 21,792 ms，产生 42 次 Moving，结束时仅提交一次，SDK 回报 21,792 ms。 |
| 普通包，显示滑尺后点击 | 一次请求及一次 SDK 回调，目标和暂停滑尺稳定在 12,292 ms。随后采样显示 `T14 12.291 F0295`。[修复后合成帧](artifacts/p02-t14-after-crop.png) |

早期两次未触发定位的点击发生于控件隐藏时，诊断记为 `osdInteractive=false`、透明度 0。早期横向滑动的事件为 `gesture-horizontal`，右键的事件为 `shortcut`。该轮的滑尺拖动由表中的独立诊断包完成。

独立宿主专项 9 项与 P-11 回归 66 项通过。已保留重新安装的普通包，清除测试媒体及临时文件，复查仅本地和跟随系统，HDC 目标和转发为空，模拟器已停止。

两张图均为 SDK 观测后采样。首个呈现帧及延迟待测，长 GOP、网络和真机定位仍待验收。[去敏证据摘要](artifacts/p02-local-seek-check.json) · [校验清单](artifacts/p02-SHA256SUMS.txt)

### P-02 普通签名包滑尺拖动

2026-11-23，沿用 API 26 x86_64 手机模拟器上的普通签名包 `bdf6cd3a`。暂停播放 12 秒本地 FD 合成片，在可见滑尺上从白色滑块中心沿水平方向拖动，触点从 (488, 1782) 移至 (1015, 1782)。实际一次 `reason=slider` 提交和一次 SDK 定位回调，目标与实际均为 9,067 ms，状态保持暂停。首个呈现帧与真机位置精度仍待验。[主包与构建记录](F1-engine-a.md#2026-11-23-k-10-本地准备失败与诊断) · [拖动前滑尺局部](artifacts/p02-bdf6cd3a-slider-before.png) · [去敏设备记录](artifacts/p11-p02-bdf6cd3a-device-check.json) · [SHA-256 清单](artifacts/p11-p02-bdf6cd3a-SHA256SUMS.txt)

## 2026-11-23 G-07 普通播放页触摸锁

独立复核的 `TC-G07-001` 在 DEV-01 的 API 26 x86_64 手机模拟器上通过。普通签名主包 SHA-256 为 `35b933eda721989aed812058c375a2b8f0fb0689c5b2361c079484c2eb1a6b68`，播放来自 Blender Foundation 的《Sintel》预告片，许可为 CC BY 3.0。宿主独立获取完整样本并核对 SHA-256，SDK 回报 854 × 480 和 52,209 ms。[正式 E 清单](G-07/20261123-DEV-01-35b933eda721/manifest.json) · [片源与授权资料](G-07/20261123-DEV-01-35b933eda721/artifacts/w3-sintel-full-asset.json)

重新显示控制栏后，点底部锁定键进入锁定状态。依次单击、双击及水平拖动，锁定界面保持可见，同一进程在 31,035 到 38,012 ms 持续播放，日志未记录暂停或定位。[锁定画面](G-07/20261123-DEV-01-35b933eda721/artifacts/g07-locked-after-inputs.png) · [锁定期原生日志](G-07/20261123-DEV-01-35b933eda721/artifacts/g07-locked-avprobe.log)

点可见的解锁键后恢复普通控件。原播放进程在解锁前后分别回报 41,081 和 42,145 ms。第一笔采样发生在 `lock=false` 前 77 ms。本轮验收覆盖该模拟器触摸锁和解锁，真机误触拦截及单手解锁仍待 D 验收。[锁定与解锁事件](G-07/20261123-DEV-01-35b933eda721/artifacts/g07-lock-actions.log) · [连续播放采样](G-07/20261123-DEV-01-35b933eda721/artifacts/g07-unlocked-avprobe.log) · [解锁画面](G-07/20261123-DEV-01-35b933eda721/artifacts/g07-unlocked-playing.png)

## 2026-11-26 V-02 播放器减少动效复验

独立候选包将应用内「减少动效」和低性能档位纳入播放器控制条、手势反馈和设置面板的判断。9 项宿主用例通过，Debug 与 Release 均以 SDK 26.0.0.105 构建。本段记录修正前的独立候选。

M0 模拟器安装独立签名包 `d2322b18`。普通设置入口验证首次关闭、开启、冷启动后保留及再次关闭。两种设置都能暂停本地样片，控制条经实际触控显示和隐藏。每种设置各采集 10 张截图，单张耗时约 260–447 ms，过渡时长与面板关闭待验。

系统设置记录到「关怀和无障碍 → 高级视觉辅助 → 过渡动画」为开启，系统关闭后的联动待验。测试包和自有临时布局已清理，原应用安装元数据一致。两份隔离构建清理约 650 MB 临时生成文件。[构建、设备及清退证据](artifacts/v02-player-motion-d2322b18/verification.json) · [默认关闭截图](artifacts/v02-player-motion-d2322b18/ordinary-off-control-strip.png) · [冷启动保留截图](artifacts/v02-player-motion-d2322b18/cold-on-control-strip.png)

后续独立复审发现低性能档会误关拖动与边界触觉。修正版已合入主线，使用低性能档位降低视觉动效，触觉资格继续遵循应用偏好、系统设置与当前播放状态。9 项动效和 4 项触觉宿主测试通过。官方 SDK 构建产生 Debug 和干净 Release。签名独立包 2aff4ada 在 M0 验证应用开关关闭、开启、冷启动保留及再次关闭，开启与关闭时均能在暂停本地样片后显示及隐藏控制条。系统关闭过渡动画后的联动、动画时长、面板关闭及实际马达反馈待验。[修正版设备和构建证据](artifacts/v02-player-motion-b83c4308/verification.json)

主线 Debug 包 28abf1bb 已用 M0 开发配置签名，官方签名和配置验证通过，36 个原始包内成员逐字节一致。该包在 M1-A 缺少正式结果，Release 签名及真机验收待完成。[主线签名和门禁核验](artifacts/v02-main-signed-28abf1bb/verification.json)

同一签名包在 M0 通过保数据覆盖安装、冷启动、文件页和媒体库导航。回装原包后，库中仍有 5 项媒体和 7 个列表，媒体库、跳过标记及可读设置文件散列一致。设备无法读回已安装 HAP 的散列，安装由官方响应、注册信息和权限核对确认。[主线冷启动与回装](artifacts/v02-main-smoke-28abf1bb/verification.json)
