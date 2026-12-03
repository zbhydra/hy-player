# W2-F1 Engine A 正式化与播放核心接口

> 任务: W2-F1 Engine A 播放核心：AVPlayer 状态机/本地/HTTP/HLS/错误恢复；SurfaceLease/epoch/竞态修复；接口冻结供 F2-F5
> 状态: **ready_for_review（E 级，模拟器）**；D/C（真机硬解/HDR/投屏/后台/长期 soak）未验收
> 日期: 2026-11-10
> 设备: phone `127.0.0.1:5555`（Mate 90 Pro AVD，API 26 / x86_64，1280x2832；系统版本 `emulator 7.0.0.107(SP8DEVC00E999R4P11)`）
> 证据等级: **E（模拟器）**；D/C 未验收

## 1. 结论

- Engine A 已从 S2/S3 探针演进为生产版，**未复制第二套引擎**：`engine/AvPlayerEngine.ets` 同时实现 `PlaybackEngine` 契约与 S2/S3 探针兼容 API。
- 新增 `core/player/PlayerTypes.ets`、`core/player/PlaybackEngine.ets`、`engine/MediaSourceResolver.ets`、`engine/PlayerController.ets`、`pages/PlayerPage.ets`；`Index` 增加“进入播放器”，`main_pages.json` 注册 `PlayerPage`。
- 本地 rawfile、HTTP MP4、HLS 三源均在 PlayerPage 实际进入 `playing`，有首帧、真实 `trackDescription`、seek 与 0.5x/1.5x 日志；404 注入返回 `5411007`，进入 `error`，无 crash，错误遮罩为全黑无残帧。
- S3 reviewer 的 F1 前置三项已修复并有日志：
  1. **surface lost 清空缓存**：`surfaceId` 被清空/失效，重开源不会写回旧 ID。
  2. **epoch fence**：只接受当前 lease token + epoch；旧 epoch attach 被拒绝（`stale epoch=4 fence=5`）。
  3. **pause/rebind 竞态**：rebind 发生在 pause 完成前时，先等待 loss pause 落定，再按 `resumeAfterLoss` 恢复播放；未提前清标志。
- S2 的 create/release 串行化保持：`release() requested; queued behind in-flight operations` → `release() resolved` → 再次 open 只在之后 `createAVPlayer`。
- 旋转（播放中 landscape/portrait）与前后台/PiP 回归：均未重建 AVPlayer；旋转只收到 `SURFACE changed`（同 id/同 epoch），时间持续；PiP lease `pinned → unpinned`，无 new `createAVPlayer`。
- **未伪造**：受共享 phone 5555 的其他 worker Telegram benchmark 抢占影响，HTTP 的最终构建截图未能在最后阶段重新取得；保留的是同一 F1 引擎/较早 UI 构建的有效截图，并在 §8 标注。tablet/foldable 设备本次不可响应，D/C 未验收。

## 2. 改动文件

允许范围内新增/修改（未修改 `ROADMAP.md`、`ARCHITECTURE.md`、`EXECUTION_PLAN.md`、`EXECUTION_STATE.md`、`thirdparty/`、`scripts/native/`）：

新增:
- `entry/src/main/ets/core/player/PlayerTypes.ets`
- `entry/src/main/ets/core/player/PlaybackEngine.ets`
- `entry/src/main/ets/engine/MediaSourceResolver.ets`
- `entry/src/main/ets/engine/PlayerController.ets`
- `entry/src/main/ets/pages/PlayerPage.ets`
- `scripts/probe/f1_probe.py`
- `docs/evidence/F1-engine-a.md`（本文件）
- `docs/evidence/screenshots/F1/*.png`

修改:
- `entry/src/main/ets/engine/AvPlayerEngine.ets`
  - 保持 `AvPlayerCallbacks`/`openFd/openUrl/openHls/seekBy/currentPosition/videoWidth/...` 探针 API；`state` getter 改为 `PlayerState`，新增 `avState` getter 供探针显示原始 AVPlayer 状态。
  - 新增 `open(MediaSpec)`、`snapshot()`、`setEventListener()`、`attachSurface/detachSurface`、`selectTrack`、`addSubtitle`；`attachSurface` 校验 lease token/epoch fence；surface loss 清空缓存 ID；修复 loss->pause->rebind 恢复竞态；error/source-switch/stop/reset/release 继续 `RENDER clear`；新增 surface-error 后 reset+reopen 恢复路径（未在本次触发）。
  - 保留 S2/S3 `enqueue`/`createInFlight`/`closeRequested` 创建/释放串行化。
- `entry/src/main/ets/engine/SurfaceLease.ets`
  - 新增 `binding(): SurfaceBinding` 与 `token`（leaseId@epoch），供引擎共享 token/epoch。
- `entry/src/main/ets/pages/Index.ets`
  - 增加“进入播放器”入口。
- `entry/src/main/ets/pages/ProbePage.ets`
  - 最小适配 `engine.state` → `engine.avState`（S2 探针按钮/流程不变）。
- `entry/src/main/ets/pages/SurfaceLeasePage.ets`
  - 最小适配 `engine.state` → `engine.avState`；attach/loss 传递 `lease.id` + post-loss epoch（修复 S3 时 loss 先取旧 epoch 的缺陷）。
- `entry/src/main/resources/base/profile/main_pages.json`
  - 注册 `pages/PlayerPage`。
- `scripts/probe/f1_probe.py`
  - F1 UI dump/click/screenshot/log 驱动；截图目录 `docs/evidence/screenshots/F1/`。

## 3. 接口契约（F2-F5 使用）

### 3.1 `PlaybackEngine`（`core/player/PlaybackEngine.ets`）

```ts
interface PlaybackEngine {
  readonly state: PlayerState;      // 应用状态，唯一权威来自 stateChange 落账
  readonly avState: string;         // 原始 AVPlayer 状态（探针/诊断）

  open(spec: MediaSpec, options?: OpenOptions): Promise<void>;
  play(): void;
  pause(): void;
  seek(targetMs: number): void;
  setSpeed(rate: number): void;
  selectTrack(trackIndex: number): Promise<void>;
  addSubtitle(spec: SubtitleSpec): Promise<void>;
  reset(): Promise<void>;
  release(): Promise<void>;

  snapshot(): PlaybackSnapshot;
  setEventListener(listener: PlayerEventListener | undefined): void;

  attachSurface(surfaceId: string, epoch: number, leaseId?: string): boolean;
  detachSurface(surfaceId: string, epoch: number, leaseId?: string, reason?: string): void;
}
```

- `attachSurface` 只接受当前 lease 签发的最新 token/epoch；旧/更小 epoch、同 epoch 但不同 surfaceId、loss epoch 已消费均返回 `false` 并记录。
- `detachSurface` 先校验 token/epoch/surfaceId，再清空缓存 surfaceId、置 `surfaceLost`、通知黑屏；playing 时请求 pause 并记录 `resumeAfterSurfaceLost`。
- `open` 的 `OpenOptions`：`autoPlay`（默认 true）、`startPositionMs`、`subtitle`。`PlayerController` 使用 `autoPlay=false`，在 READY 后按用户意图触发 play。

### 3.2 `PlayerTypes`（`core/player/PlayerTypes.ets`）

- `MediaSpec.rawfile(name,title?)` / `MediaSpec.url(url,title?,headers?,streamHint?)` / `MediaSpec.fd(fd,offset,length,title?)`；不实现 WebDAV/SMB/Picker。
- `MediaItem(id,title,spec,startPositionMs?)`，内存队列项。
- `PlayerState`: `idle/preparing/ready/playing/paused/buffering/seeking/ended/error/releasing/released`。
- `TrackInfo { index,kind,kindCode,mime,language,name,width,height,selected }`。
- `PlaybackError { code,category,retryable,engine,stage,userMessageKey,friendlyText,message,causeChain }`，`classifyPlaybackError(code,stage,message)` 覆盖 201/401/801/5400101..08/5410002/5410005/6/5411001..12。
- `PlaybackSnapshot`: state/avState/itemId/title/sourceLabel/position/duration/bufferedPercent/speed/videoSize/firstFrame/surfaceBound/surfaceLost/epoch/leaseId/tracks/error/audioInterrupt/buffering/seekInFlight/userPaused/queueIndex/queueLength；`trackSummary()` 供 UI 显示。
- `PlayerCommand`/`PlayerCommandKind`: open/play/pause/seek/setSpeed/selectTrack/addSubtitle/stop/reset/release/recoverSurface，供 F2/F6 统一命令路由。
- `PlayerEvent`/`PlayerEventListener`: state/time/error/firstFrame/tracks/surface/buffering/audioInterrupt/speed/videoSize/ended。
- `SubtitleSpec.fromFd/fromUrl`、`OpenOptions`、`SurfaceBinding { leaseId,surfaceId,epoch }`。

### 3.3 `PlayerController`（`engine/PlayerController.ets`）

```ts
new PlayerController(context: common.UIAbilityContext)
setQueue(items: MediaItem[], startIndex?: number): void
openItem(item: MediaItem): Promise<void>
openItemAt(index: number): Promise<void>
play()/pause()/togglePlayPause()/seek(ms)/seekBy(ms)/setSpeed(rate): Promise<void>
selectTrack(index)/addSubtitle(spec): Promise<void>
stop()/reset()/retry()/saveProgress(): Promise<void>
attachSurface(surfaceId, epoch, leaseId?): boolean
detachSurface(surfaceId, epoch, leaseId?, reason?): void
snapshot(): PlaybackSnapshot
addListener(l)/removeListener(l): void
dispatch(command: PlayerCommand): Promise<void>
get state/currentItem/queue/currentIndex/engineState
```

- 命令串行化（controller 队列 + engine 队列），状态只从 engine 事件更新；READY + wantsPlay 才播放，避免 autoPlay 竞态。
- 内存 resume position：按 `MediaItem.id` 保存，每秒及 pause/ended/error/stop/switch 时写入；`ENDED` 保存 0（重播从头）。**无自动下一集**（F4）。
- 队列/续播/收藏等持久化未实现（F4）。

### 3.4 F2-F5 使用建议

- **F2**：用 `PlayerController.addListener` 驱动 UI；不要直接读/缓存裸 `surfaceId`，surface 由 `SurfaceLease.binding()` → `attachSurface/detachSurface`；保留 `surfaceLost` 遮罩；命令统一走 controller（后续接 `dispatch` 白名单）。
- **F3**：`snapshot().tracks` + `selectTrack(index)`；外挂字幕 `addSubtitle` 必须在 prepare 前（`OpenOptions.subtitle` 路径最稳），播放中换字幕需要 reset+reopen；`addSubtitleFromUrl` 的 fdSrc 前置限制未实测。
- **F4**：`setQueue`/`openItemAt` 为内存实现；`resumePositions` 仅内存；需替换为 RDB/preferences、历史/续播、自动下一集。
- **F5**：`PlayerPage` 的源按钮/调试按钮是 F1 测试入口，可由 F4/F5 重写壳层；保留 controller 接口与 SurfaceLease 绑定方式。
- **F6**：AVSession/后台连续任务/PiP 未在 F1 实现；`PlayerPage.onPageHide` 仅保存进度；engine 在 PiP/旋转/前后台不重建（已验证）。接 AVSession 后命令应统一进 `dispatch`。

## 4. 构建 / 签名 / 安装（最终构建）

```bash
cd E:/work/project/hy-player
source scripts/env.sh
hvigorw assembleHap --mode module -p product=default -p buildMode=debug --no-daemon
OHOS_SIGN_KEYSTORE_PWD=<SDK demo keystore password> scripts/sign-debug.sh
hdc -t 127.0.0.1:5555 install -r entry/build/signed/entry-default-signed.hap
hdc -t 127.0.0.1:5555 shell aa force-stop com.hy.player
hdc -t 127.0.0.1:5555 shell aa start -a EntryAbility -b com.hy.player
```

最终产物（2026-11-10 17:09 构建；安装/测试至 17:42；18:07 因共享设备被其他 worker 干扰后重装同一 HAP）:

- unsigned: `entry/build/default/outputs/default/entry-default-unsigned.hap`，1,781,082 B，SHA-256 `141a83cd1d5db82796fae448f98fa5238965dc20c74293d837ecb0a2e735f1c8`
- signed: `entry/build/signed/entry-default-signed.hap`，1,820,580 B，SHA-256 `f5b2665bfb52d9d5f694117130258d623f8990a5fbe8519f3db9f91df4f4cc03`
- `BUILD SUCCESSFUL`；`sign-profile`/`sign-app`/`verify-app success`；phone 安装 `install bundle successfully`。
- rawfile `probe_local.mp4` 1,128,375 B，SHA-256 `0cd83d944a6ca7822b4a8306cecc60a36e859b041f6702c6a1ad9ead78924451`。
- 仅有既有 deprecated `getContext`/`router.back` 与 `moveAbilityToBackground` 2in1 提示 WARN；无裁剪新增文件 ERROR。

## 5. 实测矩阵

| 场景 | 结果 | 证据 |
|---|---|---|
| 本地 rawfile | `idle→preparing→ready→playing`，960x540，first-frame yes，2 轨；暂停/完成状态正常 | 日志 §6.1；`F1-local-playing.png`、`F1-paused.png`、`F1-completed.png` |
| HTTP MP4 | `prepared` 854x480/52209ms，playing，first-frame yes；seek 生效；0.5x/1.5x 生效；2 轨 | 日志 §6.2；`F1-http-speed.png`（HTTP 0.5x）；注：最终构建 HTTP 截图未取得，见 §9 |
| HLS | `prepared` 848x480/634600ms，playing；6 轨；seek `373709→373661ms`；1.5x 生效（媒体时间约 1.5x 推进） | 日志 §6.3；`F1-hls-playing.png`、`F1-hls-seek-speed.png` |
| 状态 UI | loading/preparing、playing、paused、ended、error、surface-loss/rebind 遮罩 | `F1-local-playing/completed/paused/error-404/surface-*` |
| 404 错误 | `5411007`，`error` 状态，stage=prepare/category=USER_ACTION；全黑错误遮罩，无残帧、无 crash | 日志 §6.4；`F1-error-404.png` |
| surface 真正移除/恢复 | lease lost e4 → rebind e5；缓存 ID 清空；pause→rebind→恢复播放；无 createAVPlayer | 日志 §6.5；`F1-surface-lost.png`、`F1-surface-rebound.png` |
| 竞态演练（lease lost+rebind，真实 surface 未销毁） | pause 在途时 rebind 被接受为 e5，等待 pause 完成后 resume；无提前清标志 | 日志 §6.5；`F1-race-drill.png` |
| 旧 epoch fence | `SURFACE attach rejected: stale epoch=4 fence=5`；`accepted=false` | 日志 §6.5 |
| 旋转（播放中 HTTP） | landscape 2832x1280；`SURFACE changed` 同 id；timeUpdate 连续；无 createAVPlayer | 日志 §6.6；`F1-rotate-landscape.png`；`F1-rotate-portrait.png`（较早 F1 构建） |
| 前后台 | Home/回前台 `PAGE onPageHide/onPageShow`；无 createAVPlayer；本次模拟器在 5–12s 后台窗口内未强制暂停，视频继续并完成 | 日志 §6.7；`F1-background-resume.png`（较早 F1 构建） |
| PiP 回归（SurfaceLeasePage） | `isPiPEnabled=true`、`STARTED`、lease pinned；`STOPPED`、unpin；PiP 期间无 createAVPlayer | 日志 §6.8；`F1-pip-started.png`、`F1-pip-exit.png`（较早 F1 构建，引擎同路径） |
| S2 ProbePage 回归 | local/HTTP/HLS 播放、seek+10s、1.5x、404；Release 后重开新实例 | 日志 §6.9；`F1-probe-error.png` |
| create/release 串行化 | release queued→resolved→后续 open 才 createAVPlayer；无双实例/无 error | 日志 §6.9 |

## 6. 关键日志（真实 hilog 摘录）

日志 tag: `AvProbe` / `PlayerController` / `PlayerPage` / `MediaSourceResolver` / `SurfaceLeasePage` / `ProbePage`，domain `0x0000`。

### 6.1 本地 rawfile（最终构建）

```text
PLAYER state idle -> preparing open 本地 rawfile
stateChange initialized reason=USER
audioRendererInfo usage=MOVIE rendererFlags=0
surfaceId bound state=initialized epoch=1 lease=lease-1
prepare() call
bufferingUpdate START/END
stateChange prepared reason=USER
prepared duration=5055ms video=960x540
audioInterruptMode SHARE_MODE
videoScaleType FIT
setPlaybackRate(1.0) reset for new source
PLAYER state preparing -> ready
PlayerController: READY wantsPlay=true playIssued=false
PlayerController: READY + wantsPlay => play
play() call state=prepared reason=user
startRenderFrame (first frame handed to display module)
stateChange playing reason=USER
PLAYER state ready -> playing
track #0 video video/avc 960x540 *
track #1 audio audio/mp4a-latm lang=und *
stateChange paused reason=USER / PLAYER state playing -> paused
stateChange completed reason=USER / PLAYER state playing -> ended
```

### 6.2 HTTP MP4（seek/倍速）

```text
open item id=f1-http start=0ms source=https://media.w3.org/***/trailer.mp4
set url=https://media.w3.org/***/trailer.mp4
stateChange prepared reason=USER
prepared duration=52209ms video=854x480
PLAYER state preparing -> ready
PlayerController: READY + wantsPlay => play
startRenderFrame / stateChange playing
track #0 video video/avc 854x480 *
track #1 audio audio/mp4a-latm lang=und *
seek(290, SEEK_CLOSEST) from=52083ms duration=52209ms reason=user
seekDone requested=290ms actual=333ms state=paused
setPlaybackRate(1.5) call state=playing
playbackRateDone rate=1.5
setPlaybackRate(0.5) call state=completed
playbackRateDone rate=0.5
```

早期同一 F1 引擎/更早 UI 构建的 HTTP seek 记录：`seek(30745, SEEK_CLOSEST)` → `seekDone requested=30745ms actual=30784ms state=playing`。

### 6.3 HLS（MediaSource，6 轨，seek+1.5x）

```text
open item id=f1-hls source=https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8 (hls)
setMediaSource url=https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8 mediaSource=true
stateChange initialized / prepared
prepared duration=634600ms video=848x480
PLAYER state preparing -> ready
PlayerController: READY + wantsPlay => play
stateChange playing
track #0 video video/avc1 1280x720 *
track #1 video video/avc1 320x184
track #2 video video/avc1 512x288
track #4 video video/avc 848x480
track #5 video video/avc1 1920x1080
track #3 audio audio/mp4a-latm *
seek(373709, SEEK_CLOSEST) from=31741ms duration=634600ms reason=user
seekDone requested=373709ms actual=373661ms state=playing
setPlaybackRate(1.5) call state=playing
playbackRateDone rate=1.5
timeUpdate position=378025ms → 380163ms（1414ms wall，约 1.51x）
```

### 6.4 404 错误（最终构建）

```text
open item id=f1-404 source=https://media.w3.org/***/s2-missing-probe.mp4
PLAYER state idle -> preparing open 错误源 404
stateChange error reason=USER
PLAYER state preparing -> error
on(error) code=5411007 stage=prepare message=IO Resource Not Found: ... errorCode: 404 ...
PlayerPage: EVENT error code=5411007
```

- 错误遮罩为不透明黑色，画面区域无上一媒体残帧；`ERROR` 状态显示 `媒体资源不存在（404） (code=5411007)`、`stage=prepare category=USER_ACTION`，提供重试/返回。
- 错误码差异：S3 曾观察到同类 404 为 `5400103`；两者均在 `classifyPlaybackError` 中覆盖（5400103=RETRY/IO，5411007=USER_ACTION/不存在）。

### 6.5 S3 三项前置修复证据（最终构建）

**(1) surface lost 清空缓存 + 重开不回写旧 ID**

```text
SURFACE lost cached surfaceId cleared reason=xcomponent-destroyed idLen=13 lease=lease-1 epoch=2 playerState=playing
SURFACE lost while playing: pause for rebind, resumeAfterLoss=true
PLAYER state playing -> paused
SURFACE resume waiting for valid surface source=paused-state valid=false applied=false lost=true
SURFACE loss resume watchdog fired state=paused surfaceApplied=false pauseInFlight=false
SURFACE created len=13 lease=lease-1 epoch=3
SURFACE attach idLen=13 lease=lease-1 epoch=3 fence=3 same=false
surfaceId bound state=paused epoch=3 lease=lease-1 (rebind-resume-pending)
SURFACE resume after pause+rebind source=surface-applied state=paused
play() call state=paused reason=surface-rebind-resume
PLAYER state paused -> playing
```

- `detachSurface` 清空 `surfaceId`/`surfaceValid`；`tryApplySurface` 在缓存无效时记录 `SURFACE apply skipped: cached surface is invalid/empty`；重开片源只会在 initialized 后应用**新** attach 的 surface。

**(2) epoch fence（旧 epoch 拒绝）**

```text
SURFACE attach rejected: stale epoch=4 fence=5 lease=lease-1 idLen=13
PlayerPage: STALE-EPOCH accepted=false (expected false)
```

- 旧 epoch、token 不匹配、loss epoch 已消费、同 epoch 不同 surfaceId 均拒绝；只有 lease 签发的新 epoch 可 attach。

**(3) pause/rebind 竞态（在途 pause 时 rebind，等 pause 后恢复）**

```text
PLAYER state playing -> ready/playing（HTTP）
SURFACE lost cached surfaceId cleared reason=race-drill-lost idLen=13 lease=lease-1 epoch=4 playerState=playing
SURFACE lost while playing: pause for rebind, resumeAfterLoss=true
SURFACE attach idLen=13 lease=lease-1 epoch=5 fence=5 same=false
surfaceId bound state=playing epoch=5 lease=lease-1 (rebind-resume-pending)
SURFACE resume waiting for loss pause source=surface-applied state=playing
PLAYER state playing -> paused
SURFACE resume after pause+rebind source=paused-state state=paused
play() call state=paused reason=surface-rebind-resume
SURFACE loss pause completed state=paused
PLAYER state paused -> playing
```

- rebind 先于 pause 完成时，`surfaceId` 先绑定但 `resumeAfterSurfaceLost` 保留；`lossPauseInFlight` 阻止提前 play；`stateChange paused` 后调用 `play()`，随后进入 playing。
- 该演练是 lease `markLost()+rebind()` 的引擎/租约 drill（真实 XComponent surface 未销毁）；真实 XComponent 移除/恢复路径见 6.5(1)。

**(4) create/release 串行化（S2 回归）**

```text
ACTION release
PLAYER state playing -> releasing release-requested
release() requested; queued behind in-flight operations
release() call
release() resolved
PLAYER state releasing -> released release
ACTION local rawfile
createAVPlayer ok state=idle surfaces=true
... stateChange prepared/playing
```

- 无第二个并行 AVPlayer；release 后重新 open 才创建新实例。

### 6.6 旋转（最终构建，播放中 HTTP）

```text
ORIENTATION applied=LANDSCAPE
WINDOW size=2832x1280 landscape
SURFACE changed len=13 rect=2832x604
SURFACE attach idLen=13 lease=lease-1 epoch=5 fence=5 same=true
timeUpdate position=5117ms → 6099ms → 7066ms ...
（无 createAVPlayer；surfaceId 未变）
```

较早 F1 构建的竖屏回切：

```text
WINDOW size=1280x2832 portrait
SURFACE changed len=13 rect=1280x1454
SURFACE attach idLen=13 lease=lease-1 epoch=5 fence=5 same=true
（无 createAVPlayer）
```

### 6.7 前后台

```text
EntryAbility: Ability onBackground
PlayerPage: PAGE onPageHide
timeUpdate position=3117ms → 4079ms → 5051ms（本次模拟器后台 5–12s 未强制暂停）
EntryAbility: Ability onForeground
PlayerPage: PAGE onPageShow
timeUpdate 继续
（无 createAVPlayer / SURFACE lost / on(error)）
```

- 与 S3 的 `paused reason=BACKGROUND` 不同：本次窗口内系统未暂停。F1 不实现 AVSession/后台连续任务；F6 负责后台策略。`StateChangeReason.BACKGROUND` 映射和日志已保留。

### 6.8 PiP 回归（SurfaceLeasePage，引擎同路径）

```text
PIP isPiPEnabled=true
PIP create template=VIDEO_PLAY content=854x480
PIP startPiP call autoStart=false
PIP state=ABOUT_TO_START reason=requestStart
PIP state=STARTED reason=requestStart
LEASE pinned id=lease-1 role=fullscreen state=pinned e=1 refs=1 pin=1
...
LEASE unpinned id=lease-1 role=fullscreen state=bound e=1 refs=1 pin=0 unpin reason=pip-stop-user
PIP state=ABOUT_TO_STOP reason=requestDelete
PIP state=STOPPED reason=requestDelete
（PiP 期间无 createAVPlayer；同一 player 完成 HTTP 播放）
```

### 6.9 S2 ProbePage 回归

```text
ACTION local rawfile / stateChange initialized / prepared / playing / track #0 video 960x540
ACTION http mp4 / seek deferred to prepared target=10000 / seekDone requested=10000ms actual=10000ms
ACTION hls attempt=0 viaUrl=false / setMediaSource(HLS) / prepared / playing / 6 轨
ACTION rate 1.5 / setPlaybackRate(1.5) call state=playing / playbackRateDone rate=1.5
ACTION error source / stateChange error / on(error) code=5411007 / RENDER clear reason=error
ACTION release / release() requested; queued ... / release() resolved / 重新 open 后 createAVPlayer
```

## 7. 截图（`docs/evidence/screenshots/F1/`）

所有文件为设备 `uitest screenCap` 后 `hdc file recv` 的 PNG（扩展名正确；此前 `.jpeg` 扩展名已修正为 `.png`）。

| 文件 | 内容 | SHA-256 |
|---|---|---|
| `F1-index.png` | Index “进入播放器”入口（最终构建） | `7e29a5b455b3b46fd772f78689e015e7c78290a77f77f1c59e3b93cd55b5af3c` |
| `F1-local-playing.png` | 本地 rawfile `playing`，0:04/0:05，960x540，first=yes（最终构建） | `69ae45a1cf4106b8d1b9b1f4299d8ae8d4e311868290b4f8b35076fa1ffa8c08` |
| `F1-paused.png` | HTTP `paused / paused`，0:12/0:52（最终构建） | `7bc386654d375c45578467be215e2305c234126acb7c673148dc292b5a30178c` |
| `F1-completed.png` | 本地 `ended / completed`，0:05/0:05，first=yes（最终构建） | `4c3eacdece6f7165e5715b000307371708e147e2cf4eca4640ac10870e230975` |
| `F1-http-speed.png` | HTTP MP4 `playing`，0:40/0:52，速度 0.5x（较早 F1 构建；HTTP 截图） | `4b26cb74fe91917ceac96f825e64a09441fbcafe7360d478785112dd023b3546` |
| `F1-hls-playing.png` | HLS `playing`，848x480，6 轨，first=yes（最终构建） | `b38338e1c00810bd6b4ad061a7464929663593628d9a78debfc6abe3a912d93f` |
| `F1-hls-seek-speed.png` | HLS seek 后 `playing`，速度 1.5x，时间 6:22/10:34（最终构建） | `ea0dd4422a255a8ffec38f0db0b85dd496e1e50bd188098fdc59f4df0d41b71a` |
| `F1-error-404.png` | 404 `error`，`code=5411007`，全黑遮罩无残帧（最终构建） | `efdbfe1c32f9fbff2cf93aba6b3023897b3aadc54757ae30f54f609fd3451731` |
| `F1-surface-lost.png` | XComponent 移除：`paused`，`epoch=2 bound=no`，画面已移除遮罩（最终构建） | `45c688122e979d3a0a33db5cc9fb6a26c0109903fa62428e227bacea133fb922` |
| `F1-surface-rebound.png` | Surface 恢复：`ended`，`epoch=3 bound=yes`，视频帧恢复（最终构建） | `ebcf52ca5c564454c75de683d8688002eeb849d8fd550dca077746efbf001623` |
| `F1-race-drill.png` | 竞态演练后 HTTP `playing`，`epoch=5 bound=yes`（最终构建） | `26eecb8894af3716d42edf47ecd00ff4fd8dd966165b1764846debbe017f9426` |
| `F1-rotate-landscape.png` | 播放中横屏 2832x1280，同 surface/epoch，无重建（最终构建） | `51f8c06a974921f1fcabf17bdd89995c4398a5cf56590ce50427b4f0f9a918f8` |
| `F1-rotate-portrait.png` | 回竖屏，日志显示 LANDSCAPE→PORTRAIT 均无重建（较早 F1 构建） | `7bd8cab26ae9d276cad3c5e68dbeb1a0ac5296342a7edeb8d89d271a7fc3574f` |
| `F1-background-resume.png` | 回前台后 HTTP `playing`，epoch 5，未重建（较早 F1 构建） | `dc5cd124ea34f1311a377882b53160c5be467970fe4819f45184168cfd57e121` |
| `F1-pip-started.png` | PiP `STARTED`，lease pinned e1，小窗可见（较早 F1 构建） | `bce0a9641c3642a9fda1d3d84565b10ad8e838b2171caaa80ded776f4ea846d3` |
| `F1-pip-exit.png` | PiP `STOPPED`，unpin，回全屏（较早 F1 构建） | `707562dc9b9661cdaeb06f98aebf88b38e18f5aba71bf5fd613cd7c158f6d611` |
| `F1-probe-error.png` | S2 ProbePage 404：`error / USER`，`5411007`，黑 overlay（较早 F1 构建） | `df00f7cf9459b8f33ba962fd8f8f01f318096179f0eec65c46f94d68ecfc3b4a` |

- 早期构建说明：这些截图运行在同一 F1 Engine A 代码路径（S3 三项修复、resolver/controller 已存在），差异主要是 PlayerPage 调试行换行/播放按钮响应式等 UI 小修；最终构建对应截图已在表中标注“最终构建”。HTTP 最终构建截图因共享设备抢占未取得，见 §9。

## 8. 错误码与状态

| 来源 | code | 状态/处理 |
|---|---:|---|
| 404（本次） | 5411007 | `error`，stage=prepare，USER_ACTION；不自动重试；UI 显示 404 |
| 404（S3 曾见） | 5400103 | RETRY/IO；分类已覆盖；不把 404 当瞬态自动重试（按 code 分类） |
| AVPlayer 状态命令越界 | 5400102 | FATAL/state；引擎先校验状态，避免误报格式/网络 |
| surface 参数 | 401 | 若 stage=surface 或消息含 Surface，分类为 RETRY/surface，进入恢复路径 |
| 音频中断 | 5400107 | USER_ACTION；`audioInterrupt` SHARE pause / END resume 基础处理；用户手动暂停优先 |

- 状态机：`idle→preparing→ready→playing↔paused→ended`，另有 buffering/seeking/error/releasing/released；`stateChange` 为唯一落账，命令返回值不猜状态。
- `prepared` 事件内先设 `audioInterruptMode`/`videoScaleType`/`setPlaybackRate(1.0)`，再发 READY，避免 controller 在音频配置前 play。
- `completed` 后 controller.play 先 `seek(0)` 再 play（产品层拦截 SDK 的“从头重播”语义）。

## 9. 限制 / 剩余风险

1. **仅模拟器 E**：无真机硬解/HDR/DRM/4K/音频路由/蓝牙/锁屏/投屏验收；D/C 全部未验收。
2. **共享 phone 5555**：其他 worker 的 `com.telegram.haos.benchmark`/`nativesmoke`/`bridgesmoke` 反复抢占前台，并在 18:05 前后有清理命令 force-stop 应用；导致最终构建的 HTTP/loading 截图无法在最后阶段重建，HTTP 证据使用较早 F1 构建截图 + 最终构建日志。tablet 5557/foldable 5559 本次 `hdc shell` 超时不可用。
3. **后台/AVSession 未实现**：F1 只保留 `StateChangeReason.BACKGROUND` 映射、页面 hide 保存进度；本次模拟器后台 5–12s 未强制暂停，视频继续播放并完成。F6 负责 AVSession + 连续任务与后台策略。
4. **AVPlayer surface 错误恢复路径未实测**：本次 loss 时及时 pause，未触发 S3 曾见的 401。`SURFACE recovery reset+reopen`（同一 player，不 createAVPlayer）代码已实现，但无真机/错误注入证据；真机可能仍报 401/5400102，需要 F1.5/F6 或专门 spike。
5. **epoch 信任模型**：引擎把 lease 视为唯一 epoch 签发者；调用方必须传当前 `lease.binding()`/`lease.id+epoch`。旧/小 epoch 被拒绝，但引擎无法自行查询 lease 内部字段。
6. **字幕/切轨**：`getTrackDescription` 已实测（2 轨/6 轨）；`selectTrack` 未做真机/HLS 切轨实测；`addSubtitle` 仅 prepare 前生效（`addSubtitleFromUrl` 的 fdSrc 前置限制未实测），F3 负责完整字幕/双字幕。
7. **UI 为最小 F1 页**：源选择/调试按钮/日志区是 F1 测试入口；横屏下半部控制区被裁切（可滚动），F2 重写 OSD/手势/方向/无障碍；F4/F5 重写壳层。
8. **HTTP 截图来自较早构建**：`F1-http-speed.png` 显示 0.5x 且播放按钮标签尚未改为响应式；最终构建已修复，HLS 最终截图为“暂停”标签。HTTP 播放/seek/倍速的最终构建日志已保留。
9. **无压力/泄漏测试**：release/reopen 一次、PiP 一次、旋转一次；未做 100 次旋转/PiP、1000 seek、8h soak、fd/内存计数。
10. **外部依赖**：公共测试 URL 可能变更；HLS master/分片网络依赖；错误码随服务端/网络可能为 5411007 或 5400103。
11. **续播/队列仅内存**：无持久化、无自动下一集、无媒体库/文件权限/Picker（F4）。
12. **S2/S3 探针兼容**：`engine.state` 重命名为 `avState`（原始 AVPlayer 状态），`state` 现在是应用 `PlayerState`；ProbePage/SurfaceLeasePage 已最小适配并回归通过。

## 10. Reviewer 验证建议

1. 检查改动清单，确认未修改 `ROADMAP/ARCHITECTURE/EXECUTION_PLAN/EXECUTION_STATE/thirdparty/scripts/native`；`module.json5` 未新增权限。
2. 复跑构建/签名/安装：
   ```bash
   cd E:/work/project/hy-player
   source scripts/env.sh
   hvigorw assembleHap --mode module -p product=default -p buildMode=debug --no-daemon
   OHOS_SIGN_KEYSTORE_PWD=<SDK demo keystore password> scripts/sign-debug.sh
   hdc -t 127.0.0.1:5555 install -r entry/build/signed/entry-default-signed.hap
   hdc -t 127.0.0.1:5555 shell aa start -a EntryAbility -b com.hy.player
   ```
   最终 signed HAP SHA-256 见 §4（重新签名会产生新 profile UUID/哈希，属预期）。
3. 进入 PlayerPage：
   - 点“本地 / HTTP / HLS”：状态应 `preparing → ready → playing`，视频有画面、`首帧 yes`；状态区显示 `Surface lease=lease-1 epoch=... bound=yes`。
   - 播放中拖动进度条：日志 `seek(... SEEK_CLOSEST)` + `seekDone`；`0.5x/1.5x`：`playbackRateDone` 与速度文本更新。
   - 点“404”：状态 `error`，`code=5411007`，视频区全黑，重试/返回按钮可用；无 crash/残帧。
   - 点“移除表面”：状态 `paused`、`bound=no`、epoch++、遮罩“画面已移除”；再点“恢复表面”：`SURFACE attach` → `surfaceId bound` → `SURFACE resume after pause+rebind` → `playing`；无 `createAVPlayer`。
   - 点“竞态演练”：日志应出现 `SURFACE resume waiting for loss pause` → `stateChange paused` → `resume after pause+rebind` → `play() ... reason=surface-rebind-resume`；点“旧epoch”应被拒绝。
   - “横屏/竖屏”：只看到 `ORIENTATION applied`、`WINDOW size`、`SURFACE changed`，无 `createAVPlayer`。
4. 回到 Index 进入 ProbePage：本地/HTTP/HLS 仍可播放，seek+10s、1.5x、错误源可用；Release 后再点源会重新 `createAVPlayer`，无第二个实例/无 error。
5. 进入 SurfaceLeasePage：HTTP 播放后 `进入PiP` → `STARTED`、lease pinned；`退出PiP`/系统恢复 → `STOPPED`、unpin；无 `createAVPlayer`。
6. 采集日志：
   ```bash
   hdc -t 127.0.0.1:5555 shell "hilog -x -T AvProbe,PlayerController,PlayerPage,MediaSourceResolver,SurfaceLeasePage,ProbePage,EntryAbility"
   ```
7. 逐张打开 §7 截图确认：状态文本、错误码、epoch/pin、无残帧；注意表中“较早 F1 构建”标注。

## 2026-11-23 K-10 本地准备失败与诊断

DevEco SDK 主工程调试构建用时 33.026 秒。前后 2,050 项输入清单的 SHA-256 均为 `0cf9f931031faf59edab823045ce682e27d89915d9ffad53af9f0730138665d4`。三个合入文件为 `PlayerTypes.ets`、`AvPlayerEngine.ets` 和 `PlayerPage.ets`，散列均与复审清单一致。签名包 `bdf6cd3a11f418e281862e8f3022ea9467211abe7e07a812673f0a2f4ed3ab8a` 保数据安装并在 API 26 x86_64 手机模拟器启动。[去敏验收记录](artifacts/k10-x07-bdf6cd3a-device-check.json) · [SHA-256 清单](artifacts/k10-x07-bdf6cd3a-SHA256SUMS.txt)

从系统文件选择器打开 32 字节合成不完整 MP4。SDK 以 FD 打开，在准备阶段回报 `5400106`。错误卡显示「不支持该媒体格式」，提供返回与诊断，未显示重试。实际进入诊断、打开系统保存选择器后取消，再从错误卡返回原媒体库。复测结束后清除合成文件和媒体库记录，恢复仅本地与跟随系统，清空测试转发并停止本次模拟器。

宿主重点检查 11 项和 Surface 恢复 6 项通过。主工程针对 S3 的单项复验中，Surface 脱离后，同一播放器和来源的已校验 `401` 在重新绑定时只重开一次，续播位置为 9,000 ms。普通参数错误 `401` 仍终止，`5411009` 与 `5411010` 分类为安全连接错误。真机断网、媒体服务退出和证书过期的分类及恢复待验证。[X-07 TLS 组件对照](N04-http-flv-20261123.md#2026-11-23-x-07-tls-组件对照)

## 2026-11-24 Engine A 释放与重开

`AvPlayerEngine.ets` 和 `PlayerController.ets` 合入共享释放结果。并发释放等待同一 SDK 结果，最终失败回报各等待方，显式重试可继续释放保留的实例。主工程宿主回归 6 项通过，覆盖 SDK 和 FD 释放顺序、失败及重试、换源和 Surface 更换。DevEco 构建通过，设备使用官方验签的 Debug 包。2,062 项源码清单 SHA-256 为 `244c2d0dcda99c2856036c347e81d5300101c26fb5bfbd00ce2db6ceea9292b6`。[合入核验](artifacts/engine-a-release-e13a07e2/merge-proof.json) · [宿主日志](artifacts/engine-a-release-e13a07e2/host-main.log) · [签名核验](artifacts/engine-a-release-e13a07e2/signed-debug-proof.json)

在 API 26 x86_64 的 M0_Phone_Land 保数据安装 `e13a07e2`。通过系统文件选择器导入 6 秒合成 MP4。PID 11797 正常打开同一条目、返回、重开并再次返回媒体库。两次返回分别在 14:18:27.364 和 14:18:49.089 收到 SDK `release() resolved attempt=0`。第二次打开走本地 FD，续播定位为 1,524 ms，随后收到首帧回调并实际显示片内 2.542 秒的合成画面。[首次打开](artifacts/engine-a-release-e13a07e2/first-player-open.json) · [首次返回](artifacts/engine-a-release-e13a07e2/first-normal-release.json) · [重开](artifacts/engine-a-release-e13a07e2/reopen-player-open.json) · [再次返回](artifacts/engine-a-release-e13a07e2/reopen-normal-release.json) · [重开画面](artifacts/engine-a-release-e13a07e2/own-reopen-surface/surface.png) · [SDK 原始日志](T-13/20261124-DEV-01-e13a07e212b8/raw-AvProbe.log)

复测恢复 4 个原有媒体项、7 个播放列表和仅本地设置。删除测试条目与文件、卸载辅助包，保留验签安装记录对应的 `e13a07e2`，停机后 HDC 目标和转发均为空。并发等待与失败分支由宿主回归覆盖，本次设备覆盖正常前台本地释放。[清理回执](artifacts/engine-a-release-e13a07e2/cleanup-before-stop.json) · [停机回执](artifacts/engine-a-release-e13a07e2/stop-and-hdc.json) · [补充附件 SHA-256](artifacts/engine-a-release-e13a07e2/SHA256SUMS.txt) · [TC-T13-004](T-13/20261124-DEV-01-e13a07e212b8/manifest.json)
