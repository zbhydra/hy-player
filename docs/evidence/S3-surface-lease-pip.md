# S3 SurfaceLease / 旋转 / 前后台 / PiP 生命周期探测

> 任务: W1-S3 SurfaceLease/SurfacePool、XComponent 重绑、旋转/前后台/PiP、S2 引擎竞态与残帧修复
> 状态: **partial**（核心行为已在 API26 x86_64 模拟器 foldable 5559 验证，PiP 在 phone 5555 验证；phone 旋转/前后台视觉证据被另一 worker 的 Telegram benchmark 抢占，tablet/2in1、D/C 未验收）
> 日期: 2026-11-10
> 设备:
> - phone `127.0.0.1:5555`（Mate 90 Pro AVD，API 26 / x86_64，1280x2832）
> - foldable `127.0.0.1:5559`（API 26 / x86_64；展开 2210x2416，折叠 1080x2444）
> - tablet `127.0.0.1:5557` 在线但被其他 worker 占用，未验证
> 证据等级: **E（模拟器）**；D/C 未验收
> 范围: 最小项目内 SurfaceLease/SurfacePool + 探测页 + 引擎竞态/残帧修复；未实现完整播放器 UI、媒体库、cast、字幕

## 1. 结论

- SurfaceLease/SurfacePool 已按项目设计实现：`free → bound → pinned → lost → released`，epoch 单调递增，acquire/release 幂等，pin 阻止 release，role 索引不持有“全局 Surface”。PiP 复用当前页 XComponent 的 root lease 并 pin；投屏 placeholder 仅保留 role，不实现 cast。
- 旋转（phone 尺寸的 foldable 展开/折叠与 `setPreferredOrientation`）与前后台切换**没有重建 AVPlayer**：日志只有 `onSurfaceChanged`/`setSurfaceId`，没有新的 `createAVPlayer`；播放位置连续或按系统策略 `paused / BACKGROUND`，无 crash。
- PiP 在 foldable 与 phone 均可启动：`isPiPEnabled=true`，`create(VIDEO_PLAY)` + `startPiP()` → `ABOUT_TO_START`/`STARTED`，lease `pinned`；系统小窗可见；`stopPiP()` 或系统“恢复”按钮 → `STOPPED`，lease `unpin` 回全屏；系统恢复 reason=`panelActionRestore`。
- Surface 真正销毁（探测页主动移除 XComponent）路径已实测：lease `lost`（epoch 1→2）→ 新 surface `rebind`（epoch 3）→ 引擎 `surfaceId bound epoch=3`。该场景下 AVPlayer 在 surface 消失时发出 `on(error) code=401 SurfaceUtils cannot convert ID to Surface`；探测页重新打开源后恢复。这说明 Engine A 在“活跃 surface 被销毁”时需要先暂停或重开源，F1 不能假设 AVPlayer 会自动换 surface 恢复。
- S2 reviewer 指出的竞态/残帧已做最小修复并有验证：
  - `ensurePlayer()` 在 `createAVPlayer()` 后检查 `released/closeRequested`，关闭期间创建的实例会被释放；`createInFlight` 防止并发创建。
  - open/reset/stop/release 通过 promise 队列串行化；release 先置 `closeRequested` 再排队 teardown，避免 Release 后立刻 Open 留下双实例。
  - error/切源/stop/reset/release 触发 `RENDER clear` 回调；SurfaceLeasePage 与 ProbePage 都用黑色 overlay 遮盖残帧。ProbePage 错误源实测 `stateChange error` + `RENDER clear reason=error`，画面为黑，无残帧。
- **未伪造**：phone 旋转/前后台视觉截图没有拿到；另一 worker 的 `com.telegram.haos.benchmark` 反复抢占前台（进程存在时间 14:10–15:44+，U2 BENCH overlay）。phone 的 HTTP 播放、PiP 启动、系统恢复截图和日志是真实捕获的。tablet / 2in1 / 真机 / D/C 均未验收。

## 2. 改动文件

允许范围内新增/修改（未触碰 `ROADMAP.md`、`ARCHITECTURE.md`、`EXECUTION_PLAN.md`、`EXECUTION_STATE.md`、`thirdparty/`、`scripts/native/`）：

新增:
- `entry/src/main/ets/engine/SurfaceLease.ets`
- `entry/src/main/ets/pages/SurfaceLeasePage.ets`
- `scripts/probe/s3_probe.py`
- `docs/evidence/S3-surface-lease-pip.md`（本文件）
- `docs/evidence/screenshots/S3/*.png`（见 §8）

修改:
- `entry/src/main/ets/engine/AvPlayerEngine.ets`
  - `ensurePlayer`/`createPlayerGuarded`/`createInFlight`：创建完成后检查 engine 是否已关闭；关闭期间创建的实例立即 release。
  - `enqueue` 串行化 open/reset/stop/release；`release()` 先置 `closeRequested`，teardown 排队。
  - `setSurfaceId(surfaceId, epoch)`、`handleSurfaceLost(surfaceId, epoch)`、`tryApplySurface` 返回是否成功并记录 epoch；surface loss 时 pause 并记录 `resumeAfterSurfaceLost`，rebind 且状态为 paused 时自动 resume。
  - `notifyRenderClear` + optional `onRenderClear`/`onSurfaceRebound` 回调；切换源/error/stop/reset/release 时清屏。
- `entry/src/main/ets/pages/ProbePage.ets`
  - XComponent 放入 `Stack`，增加黑色 blackout overlay；接入 `onRenderClear`/`onSurfaceRebound`；`onDestroy` 时把 surface loss 通知引擎。S2 的探测按钮/状态机保持可复现。
- `entry/src/main/ets/pages/Index.ets`
  - 增加“SurfaceLease / PiP 探测”入口。
- `entry/src/main/resources/base/profile/main_pages.json`
  - 注册 `pages/SurfaceLeasePage`。
- `scripts/probe/s3_probe.py`
  - S3 按钮 dump/按 index/文本/坐标点击、Home 键、截图、hilog 采集；`HDC_TARGET` 可切换设备。

未修改: `module.json5`（PiP 与 `moveAbilityToBackground` 不需要新增权限；INTERNET 已有）。

## 3. 实现摘要

### 3.1 SurfaceLease / SurfacePool（项目设计，不是系统 API）

`SurfaceLease` 字段：`id, role, surfaceId, epoch, refs, pinCount, state`。

状态机:
`free → bound → pinned → lost → released`。

- `acquire(surfaceId)`：空 surfaceId 拒绝；同 surfaceId 重复 acquire 幂等；lost 后 acquire 走 rebind；每次 bind/rebind/lost 都 `epoch++`。
- `rebind(surfaceId)`：只允许 bound/pinned/lost；epoch++；保留 pinCount。
- `markLost()`：surface 置空、epoch++、state=lost；已有 pin 时保留 pinCount。
- `pin(reason)` / `unpin(reason)`：pinCount 成对；pin 期间 `release()` 被拒绝并记录 REFUSED。
- `release(reason)`：幂等；已 released 返回 true；pinned 返回 false。
- `SurfacePool`：`UNINITIALIZED → READY → DRAINING → DISPOSED`；`fullscreen/mini` 共享 root lease；`pip` 复用 root lease；`preview`/`cast-local-placeholder` role 保留；`DRAINING/DISPOSED` 拒绝新 acquire；dispose 要求所有 lease 已 release。
- 事件监听输出快照与 `<kind, detail>`，页面日志记录 `lease id / role / state / epoch / refs / pin`。

### 3.2 XComponent 与 surface 重绑

- `LeaseSurfaceController extends XComponentController`，重写 `onSurfaceCreated/Changed/Destroyed`，把 surfaceId 交给页面；页面同时保留 `onLoad` 作为兜底，重复事件按 surfaceId/lease state 去重。
- 每次 `onSurfaceCreated`：`pool.onSurfaceCreated(surfaceId)` → `engine.setSurfaceId(surfaceId, lease.epoch)`。
- `onSurfaceChanged`（旋转/折叠/窗口 resize）：同 id 只更新 rect/日志，不 bump epoch；不同 id 走 rebind。
- `onSurfaceDestroyed`：`pool.onSurfaceDestroyed` → `engine.handleSurfaceLost(surfaceId, epoch)`；黑屏 overlay；若 PiP 活跃则 stopPiP。
- 探测页额外提供“销毁Surface / 重建Surface”按钮，用条件渲染移除/恢复 XComponent，真实触发 surface 销毁/重建，用于验证 lost→rebind→新 generation。该操作在日志中标注 `probe host removal/restored`，不是旋转的正常路径。

### 3.3 旋转 / 前后台

- `window.getLastWindow(context)` + `setPreferredOrientation(LANDSCAPE/PORTRAIT)`；监听 `windowEvent`、`windowSizeChange`、`windowVisibilityChange`、`applicationStateChange`；`display.isFoldable()` 时监听 `foldStatusChange`。
- “后台(Home)”调用 `UIAbilityContext.moveAbilityToBackground()`；返回前台用 `hdc shell aa start -a EntryAbility -b com.hy.player`。
- 后台时 AVPlayer 由系统置 `paused reason=BACKGROUND`；页面不释放 AVPlayer/lease，回前台不重建。

### 3.4 PiP

调用顺序:
1. `PiPWindow.isPiPEnabled()`（实测 true）。
2. `PiPWindow.create({ context, componentController, templateType: VIDEO_PLAY, contentWidth, contentHeight })`。
3. `setAutoStartEnabled(autoPip)`（默认 false；按钮可切换）。
4. `startPiP()`；监听 `stateChange`、`controlEvent`、`controlPanelActionEvent`（后者只记录，避免与 `controlEvent` 双触发）。
5. `STARTED` → `pool.pinPip('pip-started')`；`syncPipControls` 更新播放/暂停状态。
6. `stopPiP()` 或系统恢复/关闭 → `ABOUT_TO_STOP/STOPPED` → `unpinPip`；`pipActive/pipStarting` 复位。
7. 错误码映射：1300011/1300012/1300013/1300014/1300015/1300034/801/401 写入日志与状态区；`stopPiP` 在未活跃时跳过，1300012/1300015 视为幂等 benign。
8. 页面销毁先 `exitPip('page-dispose')`，再释放 lease/engine；PiP 活跃期间 lease 的 release 会被拒绝。

## 4. 构建 / 签名 / 安装

```bash
cd E:/work/project/hy-player
source scripts/env.sh
hvigorw assembleHap --mode module -p product=default -p buildMode=debug --no-daemon
OHOS_SIGN_KEYSTORE_PWD=<SDK demo keystore password> scripts/sign-debug.sh
hdc -t 127.0.0.1:5555 install -r entry/build/signed/entry-default-signed.hap
hdc -t 127.0.0.1:5559 install -r entry/build/signed/entry-default-signed.hap
hdc -t 127.0.0.1:5555 shell aa force-stop com.hy.player
hdc -t 127.0.0.1:5555 shell aa start -a EntryAbility -b com.hy.player
```

最终产物（构建时间 15:31）:
- unsigned: `entry/build/default/outputs/default/entry-default-unsigned.hap`，1,494,292 B，SHA-256 `a2e27feae303f9c6dba9dd780dbc63a745ed044ab9fb1e04a5529a3b24aaec49`
- signed: `entry/build/signed/entry-default-signed.hap`，1,543,240 B，SHA-256 `cbede373b1481f3d609f51a7c6410b0fe7e6aee2dac3ea8a0a274002ad9756f4`
- `BUILD SUCCESSFUL`；`verify-app success`；phone/foldable 均 `install bundle successfully`。
- 构建只有既有 deprecated `getContext`/`router.back` 与 API 能力提示 WARN；无 ERROR。

**截图/日志的构建版本说明**：§7 中 14:52–15:27 的截图与日志来自签名 `6a1864ea...be79d7`（含 SurfaceLease/PiP/旋转/surface 开关，尚未包含 `stopPiP` 幂等修复）；15:34 之后的 phone PiP 来自最终 `cbede373...9756f4`。两者之间只改了 `SurfaceLeasePage.exitPip` 的幂等处理，SurfaceLease、引擎、旋转/背景、PiP 主体代码一致。最终 HAP 已在 phone 5555 与 foldable 5559 安装并验证 phone 播放/PiP/恢复。

## 5. 实测矩阵

| 场景 | 设备 | 结果 | 证据 |
|---|---|---|---|
| HTTP MP4 播放 | phone 5555 | `playing / USER`，854x480，first=yes，lease bound e1 | `S3-phone-http-playing.png`；§6.1 |
| 本地 rawfile 播放 | foldable 5559 | `playing`，960x540，first=yes，lease bound e1 | `S3-fold-local-playing.png`（补充） |
| 竖屏→横屏（播放中） | foldable 5559 | `setPreferredOrientation(LANDSCAPE)`；window 2416x2210；surfaceId **不变**、epoch 3；`timeUpdate` 连续；无 `createAVPlayer` | `S3-final-landscape-playing.png`；§6.2 |
| 横屏→竖屏 | foldable 5559 | window 2210x2416；surfaceId 不变、epoch 3；无重建；视频源已自然 completed | `S3-final-portrait-restored2.png`；§6.2 |
| 折叠/展开 | foldable 5559 | `FOLD status=3 → 2 → 1`；window size 变化；surfaceId 不变；lease epoch 不变 | 日志 §6.2；`S3-fold-*` 补充 |
| 前后台（播放中） | foldable 5559 | `moveAbilityToBackground` resolved；window INACTIVE/HIDDEN；AVPlayer `paused reason=BACKGROUND`；回前台 APP foreground/SHOWN/ACTIVE；**无 createAVPlayer、无 surface lost、无 error** | `S3-final-background2.png`、`S3-final-foreground2.png`；§6.3 |
| PiP 启动 | phone 5555 | `isPiPEnabled=true`；create VIDEO_PLAY；startPiP resolved；ABOUT_TO_START/STARTED；lease pinned e1；小窗显示本地花朵画面 | `S3-phone-pip.png`；§6.4 |
| PiP 系统恢复 | phone 5555 | 点系统恢复按钮 → ABOUT_TO_RESTORE/panelActionRestore → WINDOW SHOWN/ACTIVE → ABOUT_TO_STOP/STOPPED；lease unpinned e1 pin=0；回全屏，画面仍为本地最后一帧 | `S3-phone-pip-restore.png`、`S3-phone-pip-restored.png`；§6.4 |
| PiP 启动/退出（应用内按钮） | foldable 5559 | STARTED → pin e1/e3；`stopPiP` → STOPPED/requestDelete → unpin；回全屏 | `S3-final-pip.png`、`S3-final-pip-exit.png`；§6.4 |
| Surface 真正销毁/重建 | foldable 5559 | lease lost e2 → rebind e3；引擎 `surfaceId bound epoch=3`；AVPlayer `on(error) code=401`；重开源后恢复 | `S3-final-surface-lost.png`、`S3-final-surface-rebound.png`、`S3-final-surface-recovered2.png`；§6.5 |
| S2 ProbePage 错误源残帧 | foldable 5559 | `stateChange error` + `RENDER clear reason=error`；视频区黑 overlay；无残帧 | `S3-probe-error.png`；§6.6 |
| Release 与 in-flight Open 串行 | phone 5555 | `release() requested; queued behind in-flight operations` → `release() call` → `release() resolved`；无第二个 createAVPlayer/无 error | §6.7 |
| phone 旋转/前后台视觉 | phone 5555 | **未取得**：`com.telegram.haos.benchmark` 反复抢占前台；同一 AVD 的折叠设备已验证相同代码路径 | 限制 §9 |

## 6. 关键日志

日志 tag: `SurfaceLeasePage` / `AvProbe` / `EntryAbility`，domain `0x0000`。采集:
```bash
hdc -t 127.0.0.1:5555 shell "hilog -x -T AvProbe,SurfaceLeasePage,ProbePage,EntryAbility"
hdc -t 127.0.0.1:5559 shell "hilog -x -T AvProbe,SurfaceLeasePage,ProbePage,EntryAbility"
```

### 6.1 Phone HTTP 播放

```text
ACTION open http mp4
stateChange prepared reason=USER
prepared duration=52209ms video=854x480
stateChange playing reason=USER
playing duration=52209 video=854x480
startRenderFrame (first frame handed to display module)
```

### 6.2 旋转 / 折叠（foldable，无重建）

```text
ROTATE request=LANDSCAPE
ROTATE applied=LANDSCAPE
WINDOW size=2416x2210 -> landscape
SURFACE changed len=13 ...836882 rect=2416x369
SURFACE bind request (same id) len=13 epoch=3
stateChange playing reason=USER
timeUpdate position=2043ms ...
timeUpdate position=3044ms ...
...
ROTATE request=PORTRAIT
ROTATE applied=PORTRAIT
WINDOW size=2210x2416 -> portrait
SURFACE changed len=13 ...836882 rect=2210x594
SURFACE bind request (same id) len=13 epoch=3
```

折叠/展开:
```text
FOLD status=3
FOLD status=2
WINDOW size=1080x2444 -> portrait
SURFACE changed len=13 ...836881 rect=1080x594
SURFACE bind request (same id) len=13 epoch=1
...
FOLD status=1
WINDOW size=2210x2416 -> portrait
SURFACE changed len=13 ...836882 rect=2210x594
SURFACE bind request (same id) len=13 epoch=3
```

结论：旋转/折叠只触发 `onSurfaceChanged`，surfaceId 未变，epoch 未变；AVPlayer 实例/状态保持，无 `createAVPlayer`。本模拟器没有在旋转/折叠时真正销毁 XComponent surface。

### 6.3 前后台

```text
LIFECYCLE moveAbilityToBackground call
LIFECYCLE moveAbilityToBackground resolved
WINDOW event=INACTIVE
PAGE onPageHide
WINDOW event=HIDDEN
WINDOW visibility=false
APP background
stateChange playing reason=USER
stateChange paused reason=BACKGROUND
APP foreground
PAGE onPageShow
WINDOW event=SHOWN
WINDOW event=ACTIVE
WINDOW visibility=true
```

回前台后没有 `createAVPlayer` / `SURFACE lost` / `on(error)`；状态为 `paused / BACKGROUND`，lease 仍为同一 `lease-1`。没有后台连续任务/PiP 自动启动时，系统按视频后台默认策略暂停。

### 6.4 PiP

应用内启动/退出（foldable）:
```text
PIP isPiPEnabled=true
PIP create template=VIDEO_PLAY content=854x480
PIP controller created
PIP startPiP call autoStart=false
PIP startPiP resolved
PIP state=ABOUT_TO_START reason=requestStart
PIP state=STARTED reason=requestStart
LEASE pinned id=lease-1 role=fullscreen state=pinned e=3 refs=1 pin=1 pin reason=pip-started count=1 epoch=3
...
PIP stopPiP call reason=user
PIP stopPiP resolved
LEASE unpinned id=lease-1 role=fullscreen state=bound e=3 refs=1 pin=0 unpin reason=pip-stop-user count=0 epoch=3
PIP state=ABOUT_TO_STOP reason=requestDelete
PIP state=STOPPED reason=requestDelete
```

phone 系统恢复按钮:
```text
PIP state=ABOUT_TO_RESTORE reason=panelActionRestore
WINDOW event=SHOWN
WINDOW event=ACTIVE
PIP state=ABOUT_TO_STOP reason=panelActionRestore
PIP state=STOPPED reason=panelActionRestore
LEASE unpinned id=lease-1 role=fullscreen state=bound e=1 refs=1 pin=0 unpin reason=pip-ABOUT_TO_STOP count=0 epoch=1
```

### 6.5 Surface loss / rebind（探测页主动移除 XComponent）

```text
SURFACE created len=13 ...836881
LEASE acquired id=lease-1 role=fullscreen state=bound e=1 refs=1 pin=0
...
LEASE lost id=lease-1 role=fullscreen state=lost e=2 refs=1 pin=0 surface lost epoch=2
SURFACE lost len=13 epoch=1 playerState=initialized
RENDER clear reason=surface-lost
SURFACE probe host removed; lease lost epoch=1
on(error) code=401 message=Invalid Parameter: SurfaceUtils cannot convert ID to Surface
RENDER clear reason=error
...
SURFACE created len=13 ...836882
LEASE rebound id=lease-1 role=fullscreen state=bound e=3 refs=1 pin=0 rebind len=13 epoch=3
SURFACE rebind request len=13 epoch=3
surfaceId bound state=playing epoch=3
SURFACE engine bound epoch=3 state=playing id=...836882
ACTION open http mp4
RENDER clear reason=source-switch
reset() before new source, state=playing
stateChange idle reason=USER
...
stateChange playing reason=USER
```

说明:
- AVPlayer 在活跃 surface 被移除时发出 401；探测页随后 `reset`+重开源恢复，**没有重建 AVPlayer 实例**（无新的 `createAVPlayer`）。
- 这是 Engine A 的限制：生产 F1 在已知 surface 要销毁时应先 pause/stop，或在 rebind 后重开源；不能假设 AVPlayer 会自动切换到新 surface。
- 旋转/折叠/前后台的实际路径没有触发该 401（surface 未销毁）。

### 6.6 S2 ProbePage 错误源 / 残帧

```text
ACTION error source
RENDER clear reason=source-switch
open source: error-404
stateChange error reason=USER
AVPlayer entered error state
RENDER clear reason=error
on(error) code=5400103 message=IO Error: ... media data source IO failed ... errorCode: 28
RENDER clear reason=error
```

本次错误码为 5400103（IO/客户端错误），S2 曾记录 5411007（404 IO Resource Not Found）；同一测试 URL 的分类可能随网络/服务端返回变化。截图 `S3-probe-error.png` 显示视频区为纯黑 overlay、状态 `error / USER`、错误行 `code=5400103`，无残帧。

### 6.7 Release 与 in-flight Open 串行（S2 竞态修复验证）

```text
ACTION open http mp4
createAVPlayer ok state=idle
stateChange initialized reason=USER
...
LEASE released id=lease-1 role=fullscreen state=released e=1 refs=0 pin=0 release reason=pool-dispose
release() requested; queued behind in-flight operations
release() call
RENDER clear reason=release
release() resolved
```

未出现第二个 `createAVPlayer` 或 release 后 error；`createAVPlayer discarded: engine closed during creation` 分支未在本次窄窗口触发，属于代码审查覆盖。

## 7. 错误码汇总

| 来源 | code | 含义/处理 |
|---|---:|---|
| PiP 能力 | — | `PiPWindow.isPiPEnabled()` 在 phone 5555 与 foldable 5559 均为 `true` |
| `startPiP()` | — | 成功，无错误码；状态 `ABOUT_TO_START → STARTED` |
| `stopPiP()`（早期探测页在未活跃时调用） | **1300012** | `PiP window state abnormal: The window is not created or destroyed`；已修复为：未活跃时跳过 stopPiP，1300012/1300015 视为幂等 benign |
| `stopPiP()`（重复/正常退出） | — | 成功；`reason=requestDelete` 或 `panelActionRestore` |
| AVPlayer surface 消失 | **401** | `Invalid Parameter: SurfaceUtils cannot convert ID to Surface`；发生在探测页主动移除活跃 surface 时；重开源恢复，未重建 AVPlayer |
| ProbePage 错误源 | **5400103** | `IO Error ... media data source IO failed`；本次 404 URL 返回的客户端错误；非 5411007 |
| `moveAbilityToBackground()` | — | 成功，`resolved`；API 12+，phone/tablet 支持（2in1 上该 API 不可用，构建 WARN） |
| `setPreferredOrientation()` | — | 成功；无错误码 |
| PiP 其它定义 | 1300011/1300013/1300014/1300015/1300034/801/401 | 已映射为日志/状态文本；本次未触发（除 1300012 已记录） |

## 8. 截图

所有截图均为设备侧 `uitest screenCap` 后 `hdc file recv`，保存于 `docs/evidence/screenshots/S3/`。最终构建 `cbede373...9756f4` 的 phone PiP 截图与最终安装一致；其余核心截图来自 `6a1864ea...be79d7`（与最终 HAP 仅差 `stopPiP` 幂等修复）。

| 文件 | 内容 | SHA-256 |
|---|---|---|
| `S3-phone-http-playing.png` | phone 5555，HTTP MP4 `playing`，854x480，first=yes，lease bound e1 | `a70a13bd769eabd44817d7f173c5f78a030ae88e65d4e82da45533746d594162` |
| `S3-phone-pip.png` | phone 5555，PiP 小窗（本地花朵画面）浮在另一 worker 的 benchmark 应用上；小窗可见 | `4db50a505f5a4a33609f2c1f3cf7091a44603e98cbc4b857e5738bef53f45b58` |
| `S3-phone-pip-restore.png` | phone 5555，PiP 控制层（关闭/恢复/暂停按钮）可见 | `a7f90965c70e5150b761d830338e44484bb63b0810e29e5be81ea2a8f49cfdc4` |
| `S3-phone-pip-restored.png` | phone 5555，系统恢复后回全屏；`STOPPED / panelActionRestore`，lease bound e1 pin=0，花朵帧可见 | `e90d7864271dfc2eb2d907c525f11d11c58d35dc515e1b45ec5ff8982c09562f` |
| `S3-final-http-playing.png` | foldable 5559，HTTP `playing`，854x480，first=yes（暗场景） | `a4812639c1e4de91d4e192d9e28afad043a2fc863ec6c2e5fbaa16a1d4d293ea` |
| `S3-final-landscape-playing.png` | foldable 5559，横屏播放中；window 2416x2210，surfaceId 不变、epoch 3；画面可见 | `0c376db2c738f483a6695e3f9b6e8c1f3d58e38708943525073c27b7b7a12a61` |
| `S3-final-portrait-restored2.png` | foldable 5559，旋转回竖屏；surfaceId 不变、epoch 3；源已 completed（画面黑为片尾黑场） | `727612aefca1ca8a64186e0a9bfef08015db106df44f94fe8ecc116d5279bb3f` |
| `S3-final-background2.png` | foldable 5559，调用后台后显示此前的前台应用（Telegram）；HyPlayer 不在前台 | `e71f3dec1dda3f5d2dd5709f3ff1a0c90c12ad354f07b46b7c62b23ff7b2da5b` |
| `S3-final-foreground2.png` | foldable 5559，回前台；`paused / BACKGROUND`，视频帧可见，lease bound e3，无 error | `40cf1be90aae2978dfc9b0dbc2306a551fbf3d0b5c856536e8d14ab33a66c7ac` |
| `S3-final-pip.png` | foldable 5559，PiP 小窗在页面左上；`STARTED / requestStart`，lease pinned e3 pin=1 | `dccf693c8d25ce4bac88aeb0c7dda5fe7568fe9050c636e1eae33f59f95b4394` |
| `S3-final-pip-exit.png` | foldable 5559，退出 PiP 回全屏；`STOPPED / requestDelete`，lease bound e3 pin=0 | `d454f4e090438261f59b47d597baf8751d8bef1f5f61891cfb048d015c121793` |
| `S3-final-surface-lost.png` | foldable 5559，主动移除 XComponent；`lease lost e2`，视频区黑 overlay，错误行 `401` | `9a5f1d3dc373ca0ce36bcb3afb57b939a03dd97623f7fd33f7b3cc4fd58babfd` |
| `S3-final-surface-rebound.png` | foldable 5559，新 surface 创建；`lease rebound e3`；引擎 `bound epoch=3 state=playing` | `d039121c0c631a340339bfe06814d7577a1deef1787be6eb99111936e659a620` |
| `S3-final-surface-recovered2.png` | foldable 5559，重开源后恢复；源 completed，lease e3，无 error | `26232c207a55a135ad2db471fb82613ef789fe59685102fca04a7256e5a8f7bb` |
| `S3-probe-error.png` | foldable 5559，ProbePage 错误源；`error / USER`，`5400103`，视频区纯黑 overlay | `3781af456afe821766d567f06a4fe3869575444774cf446ee0919a2affe5cd28` |
| `S3-fold-local-playing.png` | 补充（较早构建）：foldable 本地花朵播放中，lease e1，first=yes | `6841e46ec062d381497237e92542ee0b66e045f4e746f3ce86b2b7752c9311de` |
| `S3-fold-landscape.png` | 补充（较早构建）：foldable 横屏，source completed，surface 不变 | `128cefada8bd7dc6d58a11dd20a59656cf9f3172637f4922d767017359092400` |
| `S3-fold-portrait-restored.png` | 补充（较早构建）：旋转回竖屏，花朵帧可见，lease e1 | `a1feb3c57172936c67a50392cbca1f52cb3728e78eb3f9767a3612c9ee1714ac` |
| `S3-fold-pip.png` | 补充（较早构建）：foldable 本地花朵 PiP 小窗，lease pinned e1 | `fa981370cba8ae917acdb8a0b4a22a5a3e763d5eee5e331ed18c17207cb48b19` |

## 9. 限制 / 剩余风险

1. **phone 5555 被其他 worker 占用**：`com.telegram.haos.benchmark`（U2 BENCH）在测试期间反复抢占前台（进程 14:10 起，CPU 累计 30s+），导致 phone 旋转/前后台的视觉截图不可得。phone 的 HTTP 播放、PiP 启动、系统恢复截图与日志已真实取得；旋转/前后台证据来自同一 API26 x86_64 镜像的 foldable 5559。
2. **tablet 5557 / 2in1 未验证**；D/C 全部未验收。模拟器不能代表真机硬解、HDR、DRM、音频路由、PiP 厂商差异。
3. **旋转没有真正销毁 surface**：本模拟器旋转/折叠只发 `onSurfaceChanged`（同一 surfaceId、同 epoch）。真正的 lost→rebind 由探测页条件渲染移除 XComponent 触发；该操作不是系统旋转的常规路径。
4. **AVPlayer surface-loss 限制**：活跃 surface 被移除时 AVPlayer 报 401，探测页通过 `reset+重开源` 恢复，未重建 AVPlayer。生产 F1 需要：已知 surface 销毁前 pause/stop；rebind 后按状态决定重开/seek；不要假设 AVPlayer 自动切 surface。
5. **PiP 控制面板动作未覆盖**：已注册 `stateChange`、`controlEvent`、`controlPanelActionEvent`；实际验证了启动/停止/系统恢复（`panelActionRestore`），未点击 PiP 面板的播放/暂停/快进按钮。`setAutoStartEnabled` 已实现/可切换，但未验证“后台自动进入 PiP”。
6. **无压力/泄漏测试**：未做 100 次 PiP 进出、100 次旋转/折叠、长时间 soak、fd/内存泄漏计数。
7. **HLS 未在 S3 重新验证**：S2 的 HLS 证据仍有效；S3 只覆盖本地 rawfile + HTTP MP4。
8. **错误码差异**：同一 404 URL 本次为 5400103（S2 曾为 5411007）；不把分类当稳定契约。
9. **停止 PiP 的正常路径需要活跃状态**：早期在未活跃时调用 stopPiP 得到 1300012；已修复为跳过/benign，最终页面 dispose 未再报错。
10. **UI 非最终稿**：SurfaceLeasePage 为探测页，硬编码中文/URL；未做深浅色、无障碍、触控目标、多设备视觉矩阵逐张验收。

## 10. Reviewer 验证建议

1. 检查改动文件清单，确认未修改 `ROADMAP/ARCHITECTURE/EXECUTION_PLAN/EXECUTION_STATE/thirdparty/scripts/native`；确认 `module.json5` 未新增权限。
2. 复跑构建/签名/安装：
   ```bash
   cd E:/work/project/hy-player
   source scripts/env.sh
   hvigorw assembleHap --mode module -p product=default -p buildMode=debug --no-daemon
   OHOS_SIGN_KEYSTORE_PWD=<SDK demo keystore password> scripts/sign-debug.sh
   hdc -t 127.0.0.1:5555 install -r entry/build/signed/entry-default-signed.hap
   hdc -t 127.0.0.1:5555 shell aa start -a EntryAbility -b com.hy.player
   ```
   核对 signed HAP SHA-256 `cbede373...9756f4`（重新签名会产生新 profile UUID/哈希，属预期）。
3. 在空闲 phone 上重跑 `scripts/probe/s3_probe.py`：
   - `buttons` 确认页面按钮；
   - 播放 HTTP → `playing`、`first=yes`；
   - `横屏`/`竖屏` → 确认 `ROTATE applied`、`SURFACE changed ... (same id)`、`SURFACE bind request (same id)`，且无新的 `createAVPlayer`；
   - `进入PiP` → `isPiPEnabled=true`、`STARTED`、`LEASE pinned`；系统小窗可见；`退出PiP`/系统恢复 → `STOPPED`、`LEASE unpinned`、回全屏；
   - `后台(Home)` → `APP background`、`stateChange paused reason=BACKGROUND`；`aa start` 回前台 → 无 `createAVPlayer`、无 error；
   - `销毁Surface` → `LEASE lost`、401 日志；`重建Surface` → `LEASE rebound`、`surfaceId bound epoch=...`；重开源恢复；确认这是探测路径，不代表旋转常规路径。
4. 按 §8 逐张打开截图，检查：视频帧可见（片尾黑场截图已注明）、状态区 lease epoch/pin/PiP 状态可读、无锁屏/黑屏污染；phone 截图中的另一应用是其他 worker 的 benchmark，PiP 小窗属于 HyPlayer。
5. 真机/D 矩阵（P0 未验收）：phone/tablet/2in1 各 100 次旋转/折叠/PiP 进出；surface 真正销毁/恢复；PiP 面板 play/pause、后台自动 PiP；HDR/DRM/硬解；音频路由/蓝牙；后台连续任务与 AVSession。
6. 检查 `stopPiP` 幂等：在未活跃时按“退出PiP”或页面返回，确认无 1300012 错误、无 lease 残留；在 PiP STARTED 时按返回，确认先 stopPiP 再 release，pin 不被强制释放。
7. 检查 S2 回归：ProbePage 本地/HTTP/HLS 仍可播放，错误源状态 `error`、画面黑 overlay、错误码记录；`seek+10s`/1.5x/Stop/Reset/Release 行为未回退。
