# W2-F6 AVSession / 后台连续任务 / 音频焦点 / 媒体控制

> 任务: W2-F6 AVSession、后台连续任务、音频焦点、媒体控制（不实现投屏 UI/PiP 新页面/PlayerPage UI）
> 状态: **ready_for_review（E 级，模拟器 API24；PlayerPage 集成完成）**；D/C（真机、来电焦点、长期后台 soak）未验收
> 日期: 2026-11-12（集成轮：§11）
> 设备: phone `127.0.0.1:10001`（Mate 80 Pro AVD，**API 24**，HarmonyOS 6.1.1(24)，software 6.1.0.126，1280x2832）
> 设备说明: 集成轮 `127.0.0.1:5555`（API26）不在线（`hdc list targets` 仅 10001/5557/5559），因此构建/安装/正常 UI 播放/后台/通知/锁屏证据全部来自 **10001 API24**；未使用 5557/5559。截图与结论只代表 **API24**。
> 证据等级: **E（模拟器）**；D/C 未验收。未伪造后台/AVSession/命令结果。

## 1. 结论

- 已在 `EntryAbility` 生命周期内实现单例 `PlaybackSessionService`：
  - 创建/激活 `AVSession('video')`，注册 `play/pause/stop/seek/fastForward/rewind/setSpeed/handleKeyEvent` 命令，设置 `setLaunchAbility`；
  - `setAVMetadata`（assetId 哈希、标题、时长；封面可空）与 `setAVPlaybackState`（state/position/speed/duration/buffered/videoSize/volume）；
  - API24+ 调用 `setBackgroundPlayMode(ENABLE_BACKGROUND_PLAY)`。
- 后台连续任务使用 `backgroundTaskManager.startBackgroundRunning(context, AUDIO_PLAYBACK, wantAgent)`：
  - 仅在 `PLAYING/SEEKING/BUFFERING` 且 `userPaused=false`、已观察到真实音频轨时保持；暂停/停止/结束/错误/退出/任务取消时停止；
  - 先 AVSession 后连续任务，避免 API20+ 的重复通知；
  - 单任务，不申请第二个连续任务；`module.json5` 已加 `KEEP_BACKGROUND_RUNNING` 与 `backgroundModes: ["audioPlayback"]`。
- 音频焦点与 `AvPlayerEngine` 协同：
  - `INTERRUPT_TYPE_BEGIN` 的 FORCE/SHARE pause/stop **由引擎处理**，session 服务只记录/同步状态，不重复 `pause()`；
  - `DUCK/UNDUCK/MUTE/UNMUTE` 由 session 服务以应用增益（0.2 duck）处理；
  - `userPaused` 优先级由引擎保持，恢复事件不会覆盖用户手动暂停。
- **PlayerPage 已接入（集成轮，§11）**：`aboutToAppear` 在 controller 创建后 `bindController`，`aboutToDisappear` 在 release 前 `unbindController`；音量手势/READY 走 `notifyUserVolume`。正常 UI 播放（媒体库 → 播放页）现在拥有系统媒体通知/锁屏控制/媒体键/后台音频。首轮“PlayerPage 未修改”的 handoff 已关闭，历史内容保留。
- 后台连续任务策略扩展：`PLAYING/SEEKING/BUFFERING` 且 `userPaused=false` 时保持任务；暂停/停止/错误/结束停。缓冲/seek 期间不会被挂起；seek 与缓冲事件均会重新评估任务。
- `SessionProbe` 用构建常量 `F6_PROBE_ENABLED=false` 隔离：生产 HAP 中任意 Want 的 `f6Command` 都不会创建第二个 controller/player；`getController()` 取得的 `AVSessionController` 在命令/状态查询后 `destroy()`。
- 通知媒体卡片：播放/暂停、进度条 seek、±15s 快进/快退均通过 AVSession 命令生效；媒体键 `KEYCODE_MEDIA_PLAY_PAUSE(10)` 播放/暂停；播放页倍速 1.5x 后 session speed=1.50。
- About 文案已更新，不再写“AVSession 尚未实现”。
- 模拟器实测（API24，10001）：
  - 本地 rawfile 音频播放 → AVSession metadata（`hy-c0a17a6d` / `F6 session probe` / 90044ms）与 `PLAYBACK_STATE_PLAY` 正常；
  - 按 Home 后音频继续：00:24:09–00:24:35 心跳 position 从 14.8s 递增到 40.1s，`bg=true task=running`；连续任务启停日志完整；
  - 媒体键 `uinput KEYCODE_MEDIA_PLAY_PAUSE(10)` 触发 AVSession `pause`/`play`，连续任务随之停止/启动；
  - AVSession `seek` 30000ms 生效（seekDone，position 30237ms）；`setSpeed` 1.5 生效（session speed=1.5）；
  - 通知栏/锁屏媒体卡片截图见 `screenshots/F6/F6-notification-api24.png`、`F6-lockscreen-api24.png`。
- 集成轮已用正常 UI 复测本地/HTTP、后台、通知/锁屏、媒体键 play/pause、通知 seek/±15s、倍速与音量基线（§11）。
- 证据缺口：真机锁屏/通知样式、来电/其他应用焦点抢占、API20-23 视频后台策略、8h soak、真机耳机键均未验收（D/C）。

## 2. 改动文件

首轮允许范围内新增/修改（首轮未修改 PlayerPage/Index/main_pages/engine/features/player/features/library/thirdparty/scripts/native；集成轮 PlayerPage 接入见 §11）：

新增:
- `entry/src/main/ets/core/session/SessionTypes.ets`
- `entry/src/main/ets/core/session/AVSessionBridge.ets`
- `entry/src/main/ets/core/session/BackgroundTaskController.ets`
- `entry/src/main/ets/core/session/PlaybackSessionService.ets`
- `entry/src/main/ets/core/session/SessionProbe.ets`
- `docs/evidence/F6-session-background.md`（本文件）
- `docs/evidence/screenshots/F6/*.png`

修改:
- `entry/src/main/ets/entryability/EntryAbility.ets`
  - onCreate 初始化 `PlaybackSessionService`；onForeground/onBackground 转发；onDestroy 停止任务/销毁 session；onNewWant 处理 F6 测试参数（集成轮改为受 `F6_PROBE_ENABLED` 构建常量保护）。
- `entry/src/main/module.json5`
  - 增加 `ohos.permission.KEEP_BACKGROUND_RUNNING`；
  - `EntryAbility.backgroundModes: ["audioPlayback"]`。
- `entry/src/main/resources/base/element/string.json`、`en_US/element/string.json`
  - 增加 `background_task_reason`（连续任务原因文案）；集成轮更新 `about_note`。

集成轮（§11）新增修改:
- `entry/src/main/ets/pages/PlayerPage.ets`：`bindController`/`unbindController`、`notifyUserVolume` 三处音量手势 + READY 同步；未改布局/控件/视觉。
- `entry/src/main/ets/core/session/PlaybackSessionService.ets`：后台任务状态扩展（PLAYING/SEEKING/BUFFERING + userPaused）、BUFFERING 事件评估、`fastForward`/`rewind` 命令与媒体键 seek、`notifyUserVolume` 既有基线。
- `entry/src/main/ets/core/session/AVSessionBridge.ets`：注册 `fastForward`/`rewind`；speed 变化日志。
- `entry/src/main/ets/core/session/SessionTypes.ets`：`hasPlaybackIntent`、`SKIP_INTERVAL_MS`。
- `entry/src/main/ets/core/session/SessionProbe.ets`：`F6_PROBE_ENABLED=false` 隔离；AVSessionController `destroy()`。
- `docs/evidence/screenshots/F6/F6int-*.png`：集成轮截图。

## 3. 实现摘要

### 3.1 AVSession 所有权与生命周期

`AVSessionBridge` 由 `PlaybackSessionService` 单例持有，不在页面创建：

```
EntryAbility.onCreate
  → PlaybackSessionService.init(context)
      → BackgroundTaskController.init()
      → AVSessionBridge.ensureSession()
          → getAVSession(context)（API22+ 尝试复用）
          → createAVSession(context, 'hyplayer.video', 'video')
          → registerCommands(play/pause/stop/seek/setSpeed/handleKeyEvent)
          → setLaunchAbility(WantAgent → EntryAbility)
          → setBackgroundPlayMode(ENABLE_BACKGROUND_PLAY)（API24+）
          → activate()
EntryAbility.onDestroy
  → stopBackgroundRunning → deactivate/destroy AVSession（幂等）
```

- 一 Ability 一 session；tag 固定 `hyplayer.video`，不包含路径/用户数据。
- 命令先注册再 activate；命令回调只转 `PlayerController.dispatch`，不直接操作 AVPlayer。
- `assetId` 为 `MediaItem.id` 的非可逆短哈希（djb2），不暴露路径/URL/fd。

### 3.2 播放状态映射

| PlayerState | AVPlaybackState |
|---|---|
| preparing/ready | `PLAYBACK_STATE_PREPARE` |
| playing | `PLAYBACK_STATE_PLAY` |
| paused | `PLAYBACK_STATE_PAUSE` |
| buffering | `PLAYBACK_STATE_BUFFERING` |
| seeking | userPaused ? PAUSE : PLAY |
| ended | `PLAYBACK_STATE_COMPLETED` |
| error | `PLAYBACK_STATE_ERROR` |
| releasing/released/idle(有 item) | `PLAYBACK_STATE_STOP` |
| idle(无 item) | `PLAYBACK_STATE_IDLE` |

- position 使用 `{elapsedTime, updateTime: Date.now()}`，TIME 事件节流 1 Hz；状态/轨道/速度变化立即推送。
- `setAVPlaybackState` 在 Promise 链上串行，避免 pause/play 乱序。

### 3.3 后台任务策略

- 启动条件：`controller` 已绑定、`state === PLAYING`、`tracks` 中至少一条 `TrackKind.AUDIO`、AVSession active。
- 启动时机：播放进入 PLAYING（前台也启动，避免进入后台瞬间被系统挂起）；轨道信息晚到则在 TRACKS 事件后补启动。
- 停止时机：PAUSED/ENDED/ERROR/IDLE/RELEASING/RELEASED、controller unbind、EntryAbility onDestroy、`continuousTaskCancel`/`continuousTaskSuspend`。
- 视频无音频轨：进入后台时主动 `pause()`，不保留无声视频解码，也不伪造“后台播放”。
- 视频有音频轨：Engine A 无法只暂停视频保留音频；按系统能力继续播放，API24+ 显式 `ENABLE_BACKGROUND_PLAY`。API20-23 行为未验收。
- 任务丢失：保存进度 → `pause()` → 同步 AVSession，不自动重试无限申请。

### 3.4 音频焦点

| 事件 | 动作 |
|---|---|
| BEGIN + FORCE + PAUSE/STOP | 引擎已暂停；session 只同步状态，**不重复 pause** |
| BEGIN + SHARE + PAUSE/STOP | 引擎按策略暂停；session 不重复 pause |
| BEGIN + DUCK | session `setVolume(userVolume * 0.2)`，不暂停 |
| END + UNDUCK | 恢复 `userVolume` |
| MUTE/UNMUTE | session 应用增益 0 / 恢复 `userVolume` |
| END + RESUME | 引擎仅 `!userPaused && pausedByFocus` 时恢复；session 不主动 play |
| 用户手动暂停 | 引擎 `userPaused=true`，焦点恢复不自动播放 |

- `notifyUserVolume(volume)` 供 PlayerPage 音量手势同步 duck 基线（handoff）。

### 3.5 媒体控制/耳机键

- AVSession 命令：`play/pause/stop/seek/setSpeed` 全部转发 `PlayerController.dispatch`，幂等由 controller/engine 保证。集成轮新增 `fastForward`/`rewind`：系统媒体卡片的 ±15s 按钮发送 15（秒），服务层换算为 15000ms 后复用 `seek` 命令。
- `handleKeyEvent`：处理 `Action.DOWN` 的 `KEYCODE_MEDIA_PLAY_PAUSE/PLAY/PAUSE/STOP`；集成轮增加 `KEYCODE_MEDIA_FAST_FORWARD/REWIND`（±15s seek）。与命令回调做 300 ms 对称去抖，避免媒体键双触发。
- 不自建 NotificationManager 媒体通知，不做自定义锁屏 UI。

## 4. 构建/签名/安装

独立产物目录（不依赖共享 `entry/build/signed`）：

```bash
source scripts/env.sh
hvigorw assembleHap --mode module -p product=default -p buildMode=debug --no-daemon
cp entry/build/default/outputs/default/entry-default-unsigned.hap entry/build/f6/entry-default-unsigned.hap
OHOS_SIGN_KEYSTORE_PWD=<SDK demo keystore default> bash entry/build/f6/sign-f6.sh \
  --unsigned entry/build/f6/entry-default-unsigned.hap \
  --out entry/build/f6/entry-default-signed.hap \
  --device-id <10001 UDID> --compatible-version 20
hdc -t 127.0.0.1:10001 install -r entry/build/f6/entry-default-signed.hap
```

结果:
- 首次行为证据构建（截图/日志来源）：unsigned SHA-256 `fffd8f8d7b3be13d6d25c9556caf71ca1f2f4e9661f3377dfc733477e7d7021d`，signed `db2b934dc7a13d1996bcc7c0e720ca643b66f65da395f1f701177b023fc283c3`。
- 最终构建（仅修正 hilog `%{public}f` 打印为 `}f` 的日志格式，不改行为）：unsigned SHA-256 `0784a5a7c6eff7658081165140cd923f73a10305b35e584b48c258c6170721e9`，signed `86ca6100f8376bb113bf92c975c4ae173ac5315e0b6d74f465fa2717649c8982`。最终 signed HAP 已重新安装并验证 AVSession 创建/激活（00:31:29，api=24）。
- `BUILD SUCCESSFUL`；`verify-app success`；`bm install` 输出 `install bundle successfully`。
- 签名 HAP 的 `module.json` 已核对：包含 `KEEP_BACKGROUND_RUNNING` 与 `backgroundModes: ["audioPlayback"]`。

### 4.1 集成轮构建（`entry/build/f6int/`，最终 HAP）

```bash
source scripts/env.sh
hvigorw assembleHap --mode module -p product=default -p buildMode=debug --no-daemon
mkdir -p entry/build/f6int
cp entry/build/default/outputs/default/entry-default-unsigned.hap \
  entry/build/f6int/entry-default-unsigned.hap
OHOS_SIGN_KEYSTORE_PWD=<SDK demo keystore default> \
  bash entry/build/f6int/sign-f6int.sh \
  --unsigned entry/build/f6int/entry-default-unsigned.hap \
  --out entry/build/f6int/entry-default-signed.hap \
  --device-id 454D55057494E0583836040622BB08FD84DF3B9814A3EEF3C7FF400000000000 \
  --compatible-version 20
hdc -t 127.0.0.1:10001 install -r entry/build/f6int/entry-default-signed.hap
```

| 产物 | SHA-256 | 说明 |
|---|---|---|
| `entry/build/f6int/entry-default-unsigned.hap`（5,695,494 B） | `2f801964762428657df53ed9352e4d5730e6fd2b7357d5b63448f348e2b9c2b4` | 最终源码构建（`BUILD SUCCESSFUL in 25 s 798 ms`） |
| `entry/build/f6int/entry-default-signed.hap`（5,745,044 B） | `e7c897ffa34a65e1c9bab2e1494f671a49e61393f5844f656d9d2c218376794e` | `verify-app success`；安装 10001 返回 `install bundle successfully` |
| `entry/build/f6int/sign-f6int.sh` | — | 独立副本，签名临时目录改为 `entry/build/f6int/signing` |

- 中间构建（同源码结构、未含最终 ±15s 秒/毫秒修正）unsigned `500ba2a9…`/`dfed01a4…`，signed `4ba4df9a…`/`753c0f0c…`；最终证据以 `2f801964…`/`e7c897ff…` 为准。
- 签名 HAP `module.json`：`INTERNET`、`FILE_ACCESS_PERSIST`、`KEEP_BACKGROUND_RUNNING`；`backgroundModes=["audioPlayback"]`。

## 5. 实测矩阵

| 场景 | 设备/API | 结果 | 证据 |
|---|---|---|---|
| AVSession 创建/激活 | 10001 / API24 | PASS：`created AVSession type=video` → `commands registered` → `setLaunchAbility ok` → `setBackgroundPlayMode ENABLE_BACKGROUND_PLAY` → `AVSession activated tag=hyplayer.video api=24` | §6.1 |
| 系统侧 session 可见 | 10001 / API24 | PASS：`hidumper -s AVSessionService -a '-show_session_info'` 显示 1 个 active session，type=video，tag=hyplayer.video，bundle=com.hy.player，system controller 已连接 | §6.2 |
| 本地 rawfile 播放 + 元数据 | 10001 / API24 | PASS：`metadata asset=hy-c0a17a6d title=F6 session probe duration=90044`；`session state=2`（PLAY），position 递增；tracks=1 audio=true | §6.3 |
| HTTP 源 | 10001 / API24 | 首轮**未验证**（时间用于恢复/验证设备）；集成轮已用正常 UI 复测，见 §11.4 | §11.4 |
| 后台连续任务启停 | 10001 / API24 | PASS：`continuous task started reason=tracks`；Home 后心跳 `bg=true task=running`，position 14.8s→40.1s；pause 时 `continuous task stopped reason=state:paused` | §6.4 |
| AVSession play/pause/seek/setSpeed | 10001 / API24 | PASS：媒体键触发 `AVSession command received: pause/play`；`sessionSeek` → `seek:30000` → seekDone → position 30237ms；`sessionSpeed 1.5` → session speed=1.5 | §6.5 |
| 媒体键/耳机键 | 10001 / API24 | PASS（模拟器注入）：`uinput -K -d 10 -u 10`（KEYCODE_MEDIA_PLAY_PAUSE）→ pause，再按 → play；真机耳机/蓝牙键未验收 | §6.5 |
| 回前台恢复 | 10001 / API24 | PASS：`Ability onForeground` → `app foreground`，播放继续，session active；未重复 seek/重建 session | §6.4 |
| 音频焦点（来电/其他应用） | — | **未验证**：模拟器无来电/第二播放器可控注入；代码路径为引擎既有 audioInterrupt + session 观察/duck，未取得真实焦点事件证据 | — |
| 锁屏媒体卡片 | 10001 / API24 | PASS（模拟器）：锁屏显示 “F6 session probe” 媒体卡片；`power-shell suspend/wakeup` 后仍可见 | `F6-lockscreen-api24.png` |
| 正常 UI 本地播放 + PlayerPage 绑定 | 10001 / API24 | PASS：媒体库 → 示例视频；`controller bound` → `createAVPlayer ok` → `metadata asset=hy-ea466fd8 duration=75000` → `continuous task started reason=tracks`；`createAVPlayer=1`、`F6Probe=0` | §11.3 |
| 正常 UI HTTP 播放 | 10001 / API24 | PASS：More → HTTP MP4；`open item id=f2-http` → `prepared duration=52209ms` → session metadata `hy-ddc84084` → task started | §11.4 |
| Home 后台位置推进 | 10001 / API24 | PASS：`Ability onBackground` 后心跳 `bg=true task=running`，position 19.9s→…；锁屏后 1.5x 仍推进 7.4s→14.7s | §11.5 |
| 通知媒体卡片 play/pause/seek/±15s | 10001 / API24 | PASS：通知暂停/播放 → `AVSession command received: pause/play`；进度条拖动 → `seek:21069`；±15s → `fastForward:15000`/`rewind:15000` 并 seek；seek 期间任务保持 running | §11.6 |
| 媒体键 play-pause | 10001 / API24 | PASS（模拟器注入 `uinput -K -d 10 -u 10`）：pause → task stopped，再按 play → task started | §11.6 |
| 倍速 1.5x → session speed | 10001 / API24 | PASS：播放页倍速 sheet `ACTION speed 1.5` → `setPlaybackRate(1.5)` → `session speed=1.50` | §11.6 |
| 音量手势 duck 基线 | 10001 / API24 | PASS：右半屏竖滑 → `VOLUME gesture=83% app-gain` + `PlaybackSession: user volume=0.83` + `setVolume(0.83)` | §11.6 |
| 暂停停任务 / 无重复 session/player | 10001 / API24 | PASS：`state:paused`/`state:ended` → task stopped；session count=1，`CreateNewSession=1`，`createAVPlayer=1`，控制器均为系统进程（sceneboard/UIExtAbility），无第二个 app controller | §11.8 |
| 生产构建 f6Command 隔离 | 10001 / API24 | PASS：`aa start … --ps f6Command start` 只触发 `onNewWant`；`F6Probe=0`、无新 `createAVPlayer`/`controller bound`，session count=1 | §11.9 |
| About 文案 | 10001 / API24 | PASS：设置页显示“媒体库、文件导入、网络播放、字幕、后台播放与系统媒体控制已实现；WebDAV/SMB/DLNA 与投屏尚未实现。” | §11.10 |
| 真机 30min/8h、API20-23、耳机/蓝牙 | — | **未验收（D/C）** | — |

## 6. 日志与系统 dump

### 6.1 AVSession 创建/激活（API24）

```text
11-11 23:59:59.728  AVSessionBridge: getAVSession unavailable code=6600102, creating new session
11-11 23:59:59.730  AVSession: [CreateNewSession]hyplayer.video 1 com.hy.player EntryAbility thirdPartyApp=1
11-11 23:59:59.940  AVSessionBridge: created AVSession type=video
11-11 23:59:59.973  AVSessionBridge: commands registered: play/pause/stop/seek/setSpeed/handleKeyEvent
11-12 00:00:00.010  AVSessionBridge: setLaunchAbility ok
11-12 00:00:00.040  AVSessionBridge: setBackgroundPlayMode ENABLE_BACKGROUND_PLAY
11-12 00:00:00.060  AVSessionBridge: AVSession activated tag=hyplayer.video api=24
```

### 6.2 `hidumper -s AVSessionService -a '-show_session_info'`

```text
Session Information:
Count                        : 1
current session id: 6D0******794
State:
is active                    : true
is the topsession            : false
Configuration:
pid                          : 25045
uid                          : 20020062
session type                 : video
session tag                  : hyplayer.video
bundle name                  : com.hy.player
ability name                 : EntryAbility
outputdevice
        the count of devices         : 1
        device id                    : 0
        device name                  : LocalDevice
Related Controllers:
the count of controllers     : 1
pid of controllers           : 3954
```

### 6.3 本地播放 + metadata/state（API24）

```text
00:23:54.467 PlaybackSession: controller bound state=idle ... tracks=0 audio=false
00:23:54.472 PlayerController: open item id=f6-probe-rawfile:sample_audio_90s.mp3 ...
00:23:54.581 AVSessionBridge: metadata asset=hy-c0a17a6d title=F6 session probe duration=-1
00:23:54.725 PlaybackSession: heartbeat state=preparing pos=0ms dur=90044ms ...
00:23:54.742 AVSessionBridge: metadata asset=hy-c0a17a6d title=F6 session probe duration=90044
00:23:54.928 PlayerController: engine state=playing reason=USER source=F6 local probe
00:23:54.969 PlayerController: tracks=1
00:23:55.006 BackgroundTask: continuous task started reason=tracks detail=正在后台播放音频
00:23:55.324 F6Probe: service session=active state=playing pos=141ms dur=90044ms speed=1 tracks=1 audio=true ... task=running
00:23:55.361 F6Probe: session state=2 pos=0ms ... asset=F6 session probe
```

`hidumper -s AVSessionService -a '-show_metadata'`:

```text
assetid              : hy-c0a17a6d
title                : F6 session probe
duration             : 90044
```

### 6.4 后台连续任务 + 回前台（API24）

```text
00:24:05.499 EntryAbility: Ability onBackground
00:24:05.499 PlaybackSession: app background
00:24:09.906 PlaybackSession: heartbeat state=playing pos=14783ms ... bg=true task=running
00:24:14.968 PlaybackSession: heartbeat state=playing pos=19835ms ... bg=true task=running
00:24:20.026 PlaybackSession: heartbeat state=playing pos=24895ms ... bg=true task=running
00:24:25.086 PlaybackSession: heartbeat state=playing pos=29958ms ... bg=true task=running
00:24:30.142 PlaybackSession: heartbeat state=playing pos=35020ms ... bg=true task=running
00:24:35.232 PlaybackSession: heartbeat state=playing pos=40122ms ... bg=true task=running
00:24:35.353 EntryAbility: Ability onForeground
00:24:35.353 PlaybackSession: app foreground
00:24:40.329 PlaybackSession: heartbeat state=playing pos=45159ms ... bg=false task=running
```

说明：连续任务在进入后台前已由 `tracks` 事件启动（先 session 后任务）；后台 30s 内 position 持续递增，未出现系统暂停。

### 6.5 AVSession 命令 / 媒体键（API24）

媒体键（后台/前台切换由系统注入行为引起，但命令路径真实）：

```text
00:24:55.962 PlaybackSession: AVSession command received: pause
00:24:56.015 PlayerController: engine state=paused reason=USER source=F6 local probe
00:24:56.039 BackgroundTask: continuous task stopped reason=state:paused
00:25:14.246 PlaybackSession: AVSession command received: play
00:25:14.313 PlayerController: engine state=playing reason=USER source=F6 local probe
00:25:14.335 BackgroundTask: continuous task started reason=state:playing detail=正在后台播放音频
```

AVSession seek/setSpeed（应用自己的 `session.getController().sendControlCommand`，任务允许的 controller 调用）：

```text
00:25:33.447 F6Probe: session valid commands=play,pause,stop,seek,setSpeed
00:25:33.470 PlaybackSession: AVSession command received: seek:30000
00:25:33.478 F6Probe: session command sent command=seek parameter=30000
00:25:33.646 PlayerController: seekDone requested=30000ms
00:25:33.984 F6Probe: service ... state=playing pos=30237ms ... lastCommand=seek:30000
00:26:44.378 PlaybackSession: AVSession command received: setSpeed:1.5
00:26:44.379 F6Probe: session command sent command=setSpeed parameter=1.5
00:26:44.881 F6Probe: service ... state=ended pos=90044ms ... speed=1.5 ... lastCommand=setSpeed:1.5
```

媒体键注入命令：`uinput -K -d 10 -u 10`（`KEYCODE_MEDIA_PLAY_PAUSE`）。这是模拟器输入注入，不等同于真机耳机键；真机未验收。

## 7. 截图

| 文件 | 内容 | 状态 |
|---|---|---|
| `screenshots/F6/F6-notification-api24.png` | 通知栏/控制中心媒体卡片：标题 “F6 session probe”，进度 00:22/01:30，暂停/上下 15s 控件（API24 模拟器） | PASS（E） |
| `screenshots/F6/F6-lockscreen-api24.png` | 锁屏媒体卡片：标题 “F6 session probe”，播放控件（API24 模拟器，`power-shell suspend/wakeup` 后） | PASS（E） |
| `screenshots/F6/F6-notification-api24.png` | 同时可作为后台播放时通知栏状态；后台持续播放日志见 §6.4 | PASS（E） |
| `screenshots/F6/F6int-notification-final2-api24.png` | 集成轮最终构建：正常 UI 本地播放，通知媒体卡片“示例视频（非 Picker）”，01:00/01:15，暂停态，±15s 控件；API24 10001 | PASS（E） |
| `screenshots/F6/F6int-lockscreen-final2-api24.png` | 集成轮最终构建：`power-shell suspend/wakeup` 后锁屏媒体卡片（标题截断，暂停控件）；API24 10001 | PASS（E） |
| `screenshots/F6/F6int-background-final2-api24.png` | 集成轮最终构建：Home 后台时桌面画面；对应心跳 `bg=true task=running` | PASS（E） |

说明：截图为 API24 模拟器实际画面，未做裁剪/拼接；封面为空，系统使用音乐占位图，符合“封面可空”。集成轮 5555 不在线，所有截图设备为 10001 API24。

## 8. Handoff（PlayerPage 集成，未改 UI）——集成轮已完成

> 状态：**已接入**（见 §11）。本节保留首轮 handoff 原文，便于对照。

PlayerPage 只需两处最小接入（不改布局/控件）：

```ts
// aboutToAppear(), after this.controller = new PlayerController(context);
PlaybackSessionService.getInstance().bindController(this.controller);

// aboutToDisappear(), before/after controller.release()
PlaybackSessionService.getInstance().unbindController(this.controller);
```

音量手势同步 duck 基线（集成轮已在 READY 与三处音量手势落地）：

```ts
// wherever controller.setVolume(this.appVolume) is called
PlaybackSessionService.getInstance().notifyUserVolume(this.appVolume);
```

- `EntryAbility` 已负责 `init/onAppForeground/onAppBackground/shutdown`，页面不需要再创建 AVSession 或连续任务。
- 绑定后，正常 UI 播放即获得：系统媒体通知/锁屏控制、媒体键、后台音频、焦点 duck/恢复、后台任务启停。
- 如果同一页面重建 controller，`bindController` 会自动解绑旧 controller；不要直接 `new AVSession`。
- `SessionProbe` 仅为证据工具；集成后可保留（默认不触发）或后续删除。

## 9. 剩余风险

1. **PlayerPage 绑定：已关闭（集成轮）**：正常 UI 播放已实测 AVSession/后台任务；原 handoff 不再是最未闭环项。绑定代码见 §11.2。
2. **D/C 未验收**：无真机；来电/其他应用焦点、蓝牙/耳机拔插、API20-23 视频后台、8h soak、真机锁屏/通知样式均未验收。集成轮锁屏/通知为 API24 模拟器。
3. **API24 模拟器能力**：API24 `setBackgroundPlayMode` 调用成功；后台 30s 内 position 持续递增；不外推真机。
4. **音频焦点 DUCK/MUTE 基线：已接入**：PlayerPage READY 与音量手势调用 `notifyUserVolume`；集成轮实测 `user volume=0.83` + `setVolume(0.83)`。DUCK/MUTE 真实焦点事件仍未验收。
5. **媒体键去抖**：`handleKeyEvent` 与命令回调的 300ms 对称去抖只在模拟器注入键验证；OEM 键值/双触发差异未验收。
6. **视频后台策略**：Engine A 不能只暂停视频保留音频；有音轨视频在后台会继续解码（API24+ 允许）。功耗/发热未验收；无音轨视频进入后台会主动暂停。
7. **连续任务 API 选择**：使用 API9 的 `startBackgroundRunning(context, AUDIO_PLAYBACK, wantAgent)` 单任务重载；API21+ `ContinuousTaskRequest` 子类型（`SUBMODE_AVSESSION_AUDIO_PLAYBACK`）未使用，后续可按 API26 收紧。
8. **测试注入路径**：集成轮的通知 seek/±15s/play/pause 通过系统通知媒体卡片真实点击；媒体键仍为 `uinput` 注入，不等同真机耳机/蓝牙键。`setSpeed` 命令路径沿用 §6.5 的应用内 controller 证据，未在最终生产构建重新注入（生产 probe 已关闭）。
9. **±15s 参数单位**：系统媒体卡片传给 `fastForward/rewind` 的 `time=15` 是秒；服务层对 `<=300` 按秒、`>300` 按毫秒解释。该启发式覆盖系统 15s 按钮与按毫秒传参的 controller，但未在真机 OEM 播控中心验证。
10. **通知 prev/next**：系统媒体卡片的前/后曲按钮发送 `playNext/playPrevious`，本任务未注册（F4 队列/下一集不在 F6 范围），点击无效果；不是本轮回归。
11. **HTTP 媒体标题**：测试 HTTP 源无文件名时，通知/锁屏标题为去 query/fragment 的 URL；未暴露 token，但长 URL 会被系统截断。
12. **缓冲保持**：`shouldRunBackgroundTask` 已包含 `BUFFERING` 且 BUFFERING 事件会重新评估；集成轮可稳定观察初始缓冲，未能人为制造中段长时间 rebuffer，缓冲期任务保持以代码路径 + 初始缓冲日志为准。
13. **5555 不在线**：本轮未使用 5555/5557/5559；所有设备结论只代表 10001 API24。

## 10. 复现命令

```bash
# 正常启动（仅 session，无 probe；集成轮生产构建）
hdc -t 127.0.0.1:10001 shell aa start -a EntryAbility -b com.hy.player

# 正常 UI 路径（集成轮实测）：媒体库 → 示例视频（或 More → HTTP MP4）
# 说明：媒体库/播放页入口为 F4 壳层；坐标仅适用于 10001 1280x2832。
hdc -t 127.0.0.1:10001 shell uitest uiInput click 640 1420   # 示例视频卡片
hdc -t 127.0.0.1:10001 shell uitest uiInput click 1070 224   # 播放页“更多”
hdc -t 127.0.0.1:10001 shell uitest uiInput click 537 2109    # More → HTTP MP4

# 媒体键（模拟器注入；真机未验收）
hdc -t 127.0.0.1:10001 shell "uinput -K -d 10 -u 10"          # play/pause

# 后台 / 通知 / 锁屏
hdc -t 127.0.0.1:10001 shell uitest uiInput keyEvent Home
hdc -t 127.0.0.1:10001 shell "uitest uiInput swipe 640 10 640 1500 800"  # 拉通知
hdc -t 127.0.0.1:10001 shell "uitest uiInput click 640 1043"  # 通知 play/pause
hdc -t 127.0.0.1:10001 shell "uitest uiInput click 1098 1043" # 通知 +15s
hdc -t 127.0.0.1:10001 shell "uitest uiInput click 182 1043"  # 通知 -15s
hdc -t 127.0.0.1:10001 shell "uitest uiInput swipe 955 889 650 889 600" # 通知进度条 seek
hdc -t 127.0.0.1:10001 shell "power-shell suspend"; hdc -t 127.0.0.1:10001 shell "power-shell wakeup"
hdc -t 127.0.0.1:10001 shell "uitest screenCap -p /data/local/tmp/F6int.png"
hdc -t 127.0.0.1:10001 file recv /data/local/tmp/F6int.png <local>

# 系统 session dump
hdc -t 127.0.0.1:10001 shell "hidumper -s AVSessionService -a '-show_session_info'"
hdc -t 127.0.0.1:10001 shell "hidumper -s AVSessionService -a '-show_metadata'"

# 日志
hdc -t 127.0.0.1:10001 shell "hilog -x -T PlayerPage,PlayerController,AvProbe,PlaybackSession,AVSessionBridge,BackgroundTask,EntryAbility,F6Probe"
```

- 生产构建中 `SessionProbe` 由 `F6_PROBE_ENABLED=false` 隔离：上述 `f6Command` 命令只会触发 `onNewWant`，不会创建第二个 controller/player（§11.9）。如需复跑首轮 probe 证据，必须在本地把常量改为 `true` 后重建，且不得作为交付 HAP。

## 11. 集成轮（PlayerPage 正常 UI 接入，2026-11-12）

> 范围：PlayerPage bind/unbind/notifyUserVolume、后台任务状态策略、SessionProbe 生产隔离、About 文案、正常 UI 本地/HTTP 播放与后台/媒体控制验证。未改 PlayerPage 布局/控件/视觉，未改 Index/媒体库/字幕/engine 语义/thirdparty。
> 设备：10001（Mate 80 Pro AVD，**API 24**，1280x2832）。5555 不在线，未使用 5557/5559。证据等级 E；D/C 未验收。

### 11.1 结论

- 正常 UI 路径（媒体库 → 示例视频）已绑定 `PlaybackSessionService`：AVSession active、元数据正确、连续任务随播放启停；Home 后 position 持续递增。
- 通知媒体卡片可播放/暂停、进度条 seek、±15s 快进/快退；媒体键 play/pause 生效；播放页 1.5x 后 session speed=1.50。
- 暂停/结束停任务；seek 期间任务保持（通知进度条/±15s 实测无 stop）。`shouldRunBackgroundTask` 已覆盖 PLAYING/SEEKING/BUFFERING 且 `userPaused=false`；中段长时间 rebuffer 未人为制造，缓冲保持以代码路径 + 初始缓冲日志为准（§11.11）。
- 生产构建 `F6_PROBE_ENABLED=false`：任意 Want 的 `f6Command` 不会创建第二个 controller/player；`AVSessionController` 用后 destroy。
- 集成轮最终构建 unsigned `2f801964…` / signed `e7c897ff…`，已安装 10001 并完成上述实测。

### 11.2 代码集成点

- `PlayerPage.aboutToAppear`：`this.controller = new PlayerController(context)` + `addListener` 后调用 `PlaybackSessionService.getInstance().bindController(this.controller)`。
- `PlayerPage.aboutToDisappear`：移除页面 listener 后、`controller.release()` 前调用 `unbindController(controller)`。
- `PlayerPage` 音量：READY 状态与右半屏竖滑（80ms 节流、pan end、pan cancel）统一调用 `PlaybackSessionService.getInstance().notifyUserVolume(this.appVolume)`，由服务维护 duck 基线并在非 duck/mute 时应用增益。
- `SessionTypes.hasPlaybackIntent`：`!userPaused && state ∈ {PLAYING, SEEKING, BUFFERING}`；`PlaybackSessionService.shouldRunBackgroundTask` 使用该判定，BUFFERING 事件也触发重新评估。
- `AVSessionBridge` 新增 `fastForward`/`rewind` 命令注册；`PlaybackSessionService` 将其换算为相对 seek（`SKIP_INTERVAL_MS=15000`，`time<=300` 按秒解释），并处理 `KEYCODE_MEDIA_FAST_FORWARD/REWIND`。
- `SessionProbe.F6_PROBE_ENABLED=false`；`EntryAbility.handleF6Want` 与 `SessionProbe.handle` 双重短路；`sendSessionCommand`/`status` 的 `AVSessionController` 在 `finally` 中 `destroy()`。
- About：`about_note`（base/en_US）改为“媒体库、文件导入、网络播放、字幕、后台播放与系统媒体控制已实现；WebDAV/SMB/DLNA 与投屏尚未实现。”/对应英文。

最终源码 SHA-256（与 §4.1 的 unsigned/signed HAP 对应）：

| 文件 | SHA-256 |
|---|---|
| `entry/src/main/ets/pages/PlayerPage.ets` | `f492a50dfcd178ed6cdbb0ddccacf40a5d6c5be6991d4e8ea53fbff4af47a7ed` |
| `entry/src/main/ets/core/session/PlaybackSessionService.ets` | `ba67ce2d8695d3ab2685b8525f9c1df6004cb4add0804f59ded8eee3a98fdebf` |
| `entry/src/main/ets/core/session/AVSessionBridge.ets` | `114347a83d2b4419c63b53e00878bc33578dd4f90e84f13d95d92d62ae46d253` |
| `entry/src/main/ets/core/session/SessionTypes.ets` | `0acb6301ddf5eb20f0a395c82a564b5cf9cbdb68fc2df040a9b5c2ef592af326` |
| `entry/src/main/ets/core/session/SessionProbe.ets` | `a61e6452362f4143bb9b2c3745191c58635a76d5d4ae992aa38b176b0e0e759d` |
| `entry/src/main/ets/entryability/EntryAbility.ets` | `7c8dad899d8fc03bb84efe46ce6ac21062ec22b9dce05e9d8e39f70f767c7c96` |
| `entry/src/main/resources/base/element/string.json` | `6acb0fa3c56289c9ca677e8d714b4b6c48eb27812703588dcf06062434bba50d` |
| `entry/src/main/resources/en_US/element/string.json` | `b22af687f8e81956e803df3cf59d645eeef83946b8ada1df66050057b185721b` |

### 11.3 正常 UI 本地播放（最终构建）

操作：`aa start` → 媒体库 → 示例视频（fd/rawfile 示例）。日志（pid 20779）：

```text
02:10:36.928 PlaybackSession: controller bound state=idle ... tracks=0 audio=false ...
02:10:37.098 AvProbe: createAVPlayer ok state=idle surfaces=true
02:10:37.151 AVSessionBridge: metadata asset=hy-ea466fd8 title=示例视频（非 Picker） duration=-1
02:10:37.548 AVSessionBridge: metadata asset=hy-ea466fd8 title=示例视频（非 Picker） duration=75000
02:10:37.712 PlayerController: engine state=playing reason=USER source=示例视频（非 Picker）
02:10:37.975 BackgroundTask: continuous task started reason=tracks detail=正在后台播放音频
```

- 该进程 `createAVPlayer=1`、`F6Probe=0`；页面未创建第二个 AVSession/player。
- `hidumper -s AVSessionService -a '-show_session_info'`：`Count=1`、`is active=true`、`session type=video`、`session tag=hyplayer.video`、`bundle=com.hy.player`、`ability=EntryAbility`；controllers 为系统进程（`ohos.sceneboard` / `UIExtAbility`），app pid 20779 未出现在 controller 列表。
- `-show_metadata`：`assetid=hy-ea466fd8`、`title=示例视频（非 Picker）`、`duration=75000`。

### 11.4 正常 UI HTTP 播放（最终构建）

操作：播放页 More → HTTP MP4（`https://media.w3.org/2010/05/sintel/trailer.mp4`）。日志：

```text
02:15:19.390 PlayerController: open item id=f2-http start=0ms source=https://media.w3.org/2010/05/sintel/trailer.mp4
02:15:19.626 AVSessionBridge: metadata asset=hy-ddc84084 title=https://media.w3.org/2010/05/sintel/trailer.mp4 duration=75000
02:15:21.895 AvProbe: prepared duration=52209ms video=854x480
02:15:21.941 AVSessionBridge: metadata asset=hy-ddc84084 ... duration=52209
02:15:22.142 PlayerController: engine state=playing reason=USER source=https://media.w3.org/2010/05/sintel/trailer.mp4
02:15:22.352 BackgroundTask: continuous task started reason=tracks detail=正在后台播放音频
```

- 同一 PlayerPage/同一 engine 切源，无新增 `createAVPlayer`；session metadata 切到 `hy-ddc84084`。HTTP 标题为去 query/fragment 的 URL（测试源无文件名），未暴露 token。

### 11.5 后台连续任务（最终构建）

```text
02:10:56.030 EntryAbility: Ability onBackground
02:10:56.031 PlaybackSession: app background
02:10:57.784 PlaybackSession: heartbeat state=playing pos=19893ms ... bg=true task=running
...
02:13:22.396 EntryAbility: Ability onBackground
02:13:24.679 PlaybackSession: heartbeat state=playing pos=7418ms ... speed=1.5 bg=true task=running
02:13:29.693 PlaybackSession: heartbeat state=playing pos=14666ms ... speed=1.5 bg=true task=running
```

- 后台 30s 内 position 持续递增；锁屏（suspend/wakeup）期间仍 `bg=true task=running`。
- `continuous task stopped reason=state:paused` / `state:ended` 在暂停/结束时出现（见 §11.6/§11.8）。

### 11.6 媒体控制（最终构建）

**媒体键 play-pause**（`uinput -K -d 10 -u 10`，模拟器注入）：

```text
02:16:38.427 PlaybackSession: AVSession command received: pause
02:16:38.557 PlayerController: engine state=paused reason=USER
02:16:38.630 BackgroundTask: continuous task stopped reason=state:paused
02:17:02.898 PlaybackSession: AVSession command received: play
02:17:03.030 PlayerController: engine state=playing reason=USER
02:17:03.069 BackgroundTask: continuous task started reason=state:playing
```

**通知媒体卡片**（系统真实点击，最终构建）：

```text
02:11:25.320 PlaybackSession: AVSession command received: fastForward:15000
02:11:25.323 AvProbe: seek(62454, SEEK_CLOSEST) from=47461ms duration=75000ms reason=user
02:11:25.584 AvProbe: seekDone requested=62454ms actual=62484ms state=playing

02:11:38.648 PlaybackSession: AVSession command received: rewind:15000
02:11:38.664 AvProbe: seek(60000, SEEK_CLOSEST) from=74866ms duration=75000ms reason=user
02:11:38.773 AvProbe: seekDone requested=60000ms actual=60066ms state=paused

02:11:54.170 PlaybackSession: AVSession command received: play
02:11:57.999 PlaybackSession: AVSession command received: seek:21069
02:11:58.007 AvProbe: seek(21069, SEEK_CLOSEST) from=64008ms duration=75000ms reason=user
02:11:58.290 AvProbe: seekDone requested=21069ms actual=21106ms state=playing
02:12:01.279 PlaybackSession: AVSession command received: pause
02:12:01.391 BackgroundTask: continuous task stopped reason=state:paused
```

- `fastForward`/`rewind` 的 `time=15` 按秒换算为 15000ms；seek 期间未出现 `continuous task stopped`（任务保持 running）。rewind 发生在视频已 ended 时，seek 后状态 paused，任务按暂停策略停止，属预期。
- 通知进度条拖动发送 `seek:21069`，seekDone 后继续 playing，任务未中断。

**倍速（播放页 UI → session state）**：

```text
02:12:34.788 PlayerPage: ACTION speed 1.5
02:12:34.788 AvProbe: setPlaybackRate(1.5) call state=playing
02:12:34.790 AVSessionBridge: session speed=1.50
02:12:34.832 AvProbe: playbackRateDone rate=1.5
```

**音量手势 duck 基线**：

```text
02:16:42.101 PlaybackSession: user volume=0.84 ducked=false muted=false
02:16:42.101 PlayerPage: VOLUME gesture=84% app-gain
02:16:42.191 AvProbe: setVolume(0.83) call state=paused
02:16:42.191 PlaybackSession: user volume=0.83 ducked=false muted=false
02:16:42.249 PlayerPage: GESTURE vertical end brightness=50% volume=83% app-gain
```

- `notifyUserVolume` 在音量手势中同步基线并应用增益；未改系统音量语义。

### 11.7 截图（集成轮最终构建，10001 API24）

| 文件 | 内容 | SHA-256 |
|---|---|---|
| `screenshots/F6/F6int-notification-final2-api24.png` | 通知媒体卡片：示例视频（非 Picker），01:00/01:15，暂停态，±15s 控件 | `461918d9cfcc17bcb842586cf6719928a55f5ca2106bc8c20f7e39612f73dde6` |
| `screenshots/F6/F6int-lockscreen-final2-api24.png` | `power-shell suspend/wakeup` 后锁屏媒体卡片（标题截断，暂停控件） | `b7fc65fb5babab1101855da534f18445db4dbed3b4e303d051ab5338aa17b74a` |
| `screenshots/F6/F6int-background-final2-api24.png` | Home 后台时桌面画面；对应 `bg=true task=running` | `1d63425d107687e66871be356af40999b5ef1bd5d634a4c6d5b578d28adbc8a2` |

- 均为 `uitest screenCap` + `hdc file recv` 原始 PNG，未裁剪/拼接；封面为空，系统使用音乐占位图。
- 未采用 5555 截图（设备不在线）；未伪造任何画面。

### 11.8 无重复 session/player / 暂停停任务

- 冷启动 `f6int-final-coldstart.log`：`created AVSession type=video` 一次、`commands registered: play/pause/stop/seek/fastForward/rewind/setSpeed/handleKeyEvent`、`AVSession activated` 一次。
- 正常 UI 播放：`createAVPlayer ok` 一次；HTTP 切源无新增 `createAVPlayer`。
- `hidumper -show_session_info`：`Count=1`；controller pid 为 `ohos.sceneboard`(3575) 与 `UIExtAbility`(22235)，app pid 20779 不是 controller。
- 暂停：`state:paused` → `continuous task stopped reason=state:paused`；结束：`state:ended` → stopped。
- 重播/ENDED → seek(0) 期间观察到 `continuous task started reason=state:seeking`，随后 `state:paused` 短暂停止、`state:playing` 再启动；seek 完成后正常。该短暂状态由 engine 的 completed→seek→play 路径产生，未出现第二个任务。

### 11.9 生产构建 f6Command 隔离（负向测试）

```bash
hdc -t 127.0.0.1:10001 shell aa start -a EntryAbility -b com.hy.player \
  --ps f6Command start --ps f6Source rawfile
```

日志只有 `EntryAbility: Ability onNewWant`，随后播放继续：

```text
02:12:52.098 EntryAbility: Ability onNewWant
（无 F6Probe / createAVPlayer / controller bound 新增）
```

- `F6Probe=0`、新增 `createAVPlayer=0`、新增 `controller bound=0`；session count 仍为 1。
- 结论：任意 Want 参数在生产构建不能触发第二个 controller/player；probe 仅可通过源码常量 `F6_PROBE_ENABLED=true` 的专用证据构建启用。

### 11.10 About 文案（最终构建 UI 实测）

设置页底部显示：

```text
媒体库、文件导入、网络播放、字幕、后台播放与系统媒体控制已实现；WebDAV/SMB/DLNA 与投屏尚未实现。
```

- 不再包含“AVSession 尚未实现”。en_US 同步更新。

### 11.11 剩余风险（集成轮）

1. 5555 不在线，全部结论仅代表 10001 API24；真机 D/C 未验收。
2. 通知 ±15s 的参数单位按“值 `<=300` 视为秒、`>300` 视为毫秒”启发式处理，OEM 播控中心未验收。
3. 通知 prev/next（playNext/playPrevious）未注册，点击无效果（F4 队列/下一集不在 F6 范围）。
4. `setSpeed` AVSession 命令路径沿用首轮 §6.5 证据，未在最终生产构建重新注入；倍速 UI→session speed 已在集成轮实测。
5. 中段长时间 rebuffer 未人为制造；BUFFERING 保持以代码路径 + 初始缓冲日志为准。
6. HTTP 测试源通知标题为 URL（去 query/fragment），长 URL 被系统截断。
7. DUCK/MUTE 真实焦点事件、真机耳机/蓝牙键、API20-23 视频后台、8h soak 未验收。
8. `SessionProbe` 的 `AVSessionController.destroy()` 未在生产构建运行时触发（probe 已关闭）；代码路径已编译通过。生产隔离的负向测试已证明 f6Command 不可触发 probe。

## 12. 控制中心活动媒体卡复验

2026-11-25，签名调试包 `b73445bf` 在 M0_Phone_Land API 26 x86_64 从普通媒体库打开 75 秒、320 × 180 的内置样片。进程 3628 在全屏、迷你和返回后的采样中共用窗口 28、XComponent 956，使用 lease-1、epoch 1。Engine A 的 gen 1 各记录一次 FD 打开、准备和首帧。 [签包与原件散列](artifacts/f6-control-center-b73445bf/archive-check.json) · [原生打开至首帧](artifacts/f6-control-center-b73445bf/event-phases/opening/raw-HYMETRIC.log) · [同一播放核对](artifacts/f6-control-center-b73445bf/close-observation.json)

点迷你播放器暂停后，AVSession 服务仍列同 PID 的一条活动置顶会话。实际控制中心在 Sceneboard 窗口 19 显示该样片的媒体卡。同一张卡内核到唯一的 Play 控件并实际点按。16:44:50.146 收到 AVSession Play，16:44:50.265 SDK 进入 playing，16:44:50.310 `AUDIO_PLAYBACK` 连续任务启动。暂停前最后一个进度采样为 6,082 ms，恢复后达到 7,171 ms。 [暂停会话](artifacts/f6-control-center-b73445bf/session-paused.json) · [控制中心窗口](artifacts/f6-control-center-b73445bf/system-ui-before.json) · [自有媒体卡裁图](artifacts/f6-control-center-b73445bf/owned-system-card/surface.png) · [实际点按](artifacts/f6-control-center-b73445bf/system-play-click.json) · [AVSession 命令](artifacts/f6-control-center-b73445bf/event-phases/after-close-return/raw-PlaybackSession.log) · [SDK 播放进度](artifacts/f6-control-center-b73445bf/event-phases/after-close-return/raw-AvProbe.log) · [连续任务](artifacts/f6-control-center-b73445bf/event-phases/after-close-return/raw-BackgroundTask.log)

关闭迷你后，应用停用 AVSession 并停止连续任务。16:44:56.446 至 16:44:56.457 依次记录 SDK、控制器、FD 和 Surface lease 释放。服务查询仍列同 PID 的一条会话，活动与置顶状态均为 false。再次打开同一控制中心窗口，采样中没有样片标题或播放控件。返回应用后，同一 PID 的观测窗口没有自动打开新的播放源。关闭后的通知恢复和真机后台行为待验。 [会话停用](artifacts/f6-control-center-b73445bf/event-phases/after-close-return/raw-AVSessionBridge.log) · [关闭释放](artifacts/f6-control-center-b73445bf/event-phases/after-close-return/raw-PlayerPage.log) · [关闭后控制中心](artifacts/f6-control-center-b73445bf/system-ui-after-close.json) · [关闭和返回核对](artifacts/f6-control-center-b73445bf/close-observation.json)

首轮的会话采集缺 PID 和活动字段，未核到可点按的播放控件。次轮识别到活动会话及自有卡片，选择回执中的中文标题显示为问号，未执行点按。该 M0 的系统查询未登记官方录屏应用。本轮保留媒体卡局部截图。 [首轮会话采集](artifacts/f6-control-center-b73445bf/prior/first-observation/session-paused.json) · [次轮选择回执](artifacts/f6-control-center-b73445bf/prior/control-center/verified-play-selection.json) · [次轮结果](artifacts/f6-control-center-b73445bf/prior/control-center/system-play-result.json) · [录屏应用查询](artifacts/f6-control-center-b73445bf/screenrecorder-metadata.json)

删除本轮导入项并清理采集临时文件。经保数据安装回退 `5d420a67`，进程为 5460，包更新时间为 `1795596345801`，恢复 4 项媒体、7 张播放列表和仅本地模式。16:46:29.766 核到 M0 停机，14151 离线，其他会话和转发记录对账一致。 [删除后媒体库](artifacts/f6-control-center-b73445bf/owned-sample-cleanup-library.json) · [临时文件清退](artifacts/f6-control-center-b73445bf/owned-paths-clean.json) · [回退](artifacts/f6-control-center-b73445bf/restored-main.json) · [停机](artifacts/f6-control-center-b73445bf/stop-and-hdc.json) · [归档 SHA-256](artifacts/f6-control-center-b73445bf/SHA256SUMS.txt)
