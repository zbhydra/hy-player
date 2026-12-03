# 09 投屏、后台、画中画与多设备（C-01..C-18 / A-04 / A-05 / A-13）

> 版本: v1.2（文档级修订；条件通过（文档级），未通过真机渗透/供应链/法务）
> 更新: 2026-11-10
> 状态: Phase R 调研稿；本轮文档级审核已执行（`docs/REVIEWS.md`），C-05/C-12 代理常量按 93 做文档级回填；G-E2/G-E5/G-E7/G-T1/G-T10 等 OPEN，见 `docs/GATES.md`
> 性能数值: 本文绝对值为场景参考，判定以 `92-performance.md` §3.3 的 `PB-CAST-*`（及 `PB-NET-*`/`PB-BG-*`）为唯一源；代理并发/CPU 常量以 93 F-01/F-02/F-03/F-08 为唯一源（TTL 2h、`/s/...`、每 token 4/全局活动 4/socket 16、CPU 5/8/12）。
> 依据: `docs/research/README.md` v0.5、`docs/research/00-feature-inventory.md` v1.2、本机 SDK 26.0.0.105（`E:\Program Files\Huawei\DevEco Studio\sdk\default\openharmony`）
> 范围: C-01..C-16（本域 16 项）+ C-17/C-18（多窗口/折叠，与 10 域共管）+ A-04/A-05/A-13（音频焦点/耳机路由/后台音频，与 04 域共管）
> 不在本文: 音频 DSP/EQ（04）、字幕渲染（05）、网络协议实现（08）、Navigation/自适应布局细节（10）、代理威胁模型全表（11/93）

---

## 0. 结论摘要（先读）

### 0.1 十二条硬结论

1. **AVSession 是系统媒体通知、锁屏控制、播控中心、媒体键、后台连续任务的共同前提**。一个 UIAbility 只能创建一个 AVSession；必须在页面/播放器之外由长生命周期 `SessionOwner` 持有，不能每个播放页新建。
2. **投屏不是“把 Surface 推到电视”**。系统投播路径是 `AVSession + AVCastPicker/AVCastPickerHelper + AVCastController`；`AVCastController.start(item)` 的 `AVQueueItem.description.mediaUri` 为必填，缺失即失败。本地文件、Picker URI、沙箱路径、SMB/WebDAV、带鉴权的 HTTP 都必须先经过局域网 HTTP 代理（RTSP 属 M3，不在 M2 投屏范围）变成对端可达的 `http://<LAN-IP>:<port>/s/<token>/<assetId>/<sanitized-name>`；本地回环消费另开仅 bind `127.0.0.1` 的独立 listener，不复用投屏监听。
3. **投屏只允许 Engine A（AVPlayer）**。B/C 不承诺投屏；DRM/HDR Vivid 源不降级到 B/C，也不做投屏绕过。投屏期间本地不渲染：AVPlayer 暂停并释放本地 SurfaceLease，AVSession 继续存活并镜像远端状态。
4. **后台播放必须同时满足三件事**：AVSession 已连接并激活、连续任务 `AUDIO_PLAYBACK` 已申请、确实有音频在播放。API20 及以前“一个 UIAbility 只能有一个连续任务”是设计约束，SDK 注释不完整，待真机/文档复核；API21+ 通过 `ContinuousTaskRequest` 可申请多个（SDK 注释写明最多 10 个，仍需真机复核）。API20+ 未连接 AVSession 时系统会代为显示连续任务通知；连接后由 AVSession 发通知，二者不能重复。
5. **视频 session 的后台播放默认是关闭的**。SDK 注释写明：`setBackgroundPlayMode` 未设置时，`audio` session 默认 `ENABLE_BACKGROUND_PLAY`，`video` session 默认 `DISABLE_BACKGROUND_PLAY`；该 API @since 24。API20-23 的视频后台行为只能按系统策略处理并真机验证。
6. **PiP 只支持 phone/tablet/2in1**。官方画中画概述：6.0 之前仅 phone/tablet；6.0 起 phone/PC 2in1/tablet；TV、wearable、car 均不支持。PiP 使用当前页 XComponent 的 SURFACE，必须由 SurfaceLease pin 住；`navigationId`/`handleId` 决定恢复页面；TV 不显示入口。
7. **PiP 不是“悬浮窗”**。`startPiP()` 只能在应用可启动 PiP 的前台窗口调用；后台自动进入必须 `setAutoStartEnabled(true)`，且系统“设置 > 系统 > 多窗口 > 画中画”开关关闭时仍不会启动。`PiPWindow.isPiPEnabled()` 只表示设备能力，不表示当前可启动。
8. **音频焦点必须只有一个状态机**。Engine A 用 `AVPlayer.audioInterruptMode + on('audioInterrupt')`；Engine B/C 用 OHAudio `OH_AudioRenderer_OnInterruptCallback`（或 AudioSessionManager @20）自建；同一时刻只能有一个活动播放引擎。用户手动暂停后不得因焦点恢复自动播放。
9. **锁屏/通知/媒体键全部走 AVSession**。不要用 NotificationManager 再发一条媒体通知；不要在应用内自行监听全局按键替代 AVSession 命令。通知被删除会触发 pause 控制命令；连续任务通知被删除会停止后台任务。
10. **多窗口/折叠只做“保活与重排”，不做“重启”**。`INACTIVE/PAUSED` 不等于用户退出；不得释放 AVSession、AVPlayer、SurfaceLease。只有 `HIDDEN` + 后台策略决定暂停；Surface 丢失才走 K-13 重建。
11. **单 Ability 单 AVSession 与多实例天然冲突**。v1 固定单实例；C-18 多实例/跨窗口拖拽只做 P1 Spike，第二实例默认只读或拒绝播放，避免播控中心出现两条同源会话。
12. **无真机，全部 D/C 项未验收**。本文所有时延、吞吐、功耗、首帧数字是门禁目标，不是实测承诺；模拟器只能验证 ArkTS 状态机、API 调用序列、错误路径与 UI 置灰。

### 0.2 证据等级

| 等级 | 含义 | 本文用法 |
|---|---|---|
| SDK 核实 | 本机 `ets/api`、`native/sysroot/usr/include` 逐符号 grep 到 @since/权限/错误码/注释 | 标“SDK 核实”，附文件与 @since |
| 官方文档 | 华为开发者联盟/OpenHarmony 文档或 SDK 注释内嵌 `docroot://` 链接 | 标“官方”，附链接；检索摘要不等于全文 |
| 社区 | 博客/CSDN/论坛，仅作补充 | 标“社区”，不单独作为结论依据 |
| 待验证 | 设备/系统服务/版本行为无法从 SDK 静态确认 | 明确写“待验证”，进 Spike 清单 |
| 未验收 | 需真机/外设/网络环境 | D/C 项统一写“未验收” |

### 0.3 版本代际与兼容门控

- 本机 SDK `sdk-pkg.json`: `apiVersion=26`, `displayName=HarmonyOS 26.0.0`, `version=26.0.0.105`。
- README 口径: `compatibleSdkVersion 20`（HarmonyOS 6.0），`targetSdkVersion 26`。本文把 **API 20 / 21 / 22 / 23 / 24 / 26** 作为特性闸门；“6.1≈API23、7≈API26”是推断，**官方代际映射待验证**。
- 所有 @since > 20 的 API 必须在运行时门控后再调用：ArkTS 用 `deviceInfo.sdkApiVersion` / `canIUse()`；Native 用 `OH_GetSdkApiVersion()`。禁止“编译通过即调用”。
- 本域默认设备范围：phone（含折叠，按 phone+响应式）、tablet、2in1；TV 只在 M3 评估，不承诺 PiP/播控中心/后台策略与手机一致。PiP 额外限制见 C-09。
- 典型门控：`getAVSession` @22、`setBackgroundPlayMode` @24、`handleId` @22、`isPiPActive` @23、`getPiPSettingSwitch` @20、`ContinuousTaskRequest` @21、`ExtraKey` @26、`setMediaCenterControlType` @26、`setSupportedPlaySpeeds` @26、WebSocketServer 全设备 @23、`startPiP` 的 1300034 @26。

### 0.4 本机 SDK 已核实关键事实

| 事实 | 证据（SDK 26.0.0.105） |
|---|---|
| 一个 Ability 只能创建一个 AVSession；`createAVSession(context, tag, type)` @10；`type='audio'|'video'|'voice_call'|'video_call'|'photo'` | `ets/api/@ohos.multimedia.avsession.d.ts` 注释与 `AVSessionType` |
| `getAVSession(context)` @22，可复用已创建会话 | 同上 |
| `setAVMetadata`/`setAVPlaybackState`/`setAVQueueItems`/`setAVQueueTitle`/`setLaunchAbility`/`activate`/`deactivate`/`destroy` 均 @10 | 同上 |
| `AVCastController.start(item)`/`prepare(item)` @10；`start` 注释明确 “should contain mediaUri otherwise the playback will fail” | 同上 |
| `AVMediaDescription.mediaUri` @10；`startPosition` @10；`duration` @10；`assetId` 必填 | 同上 |
| `AVCastPicker` ArkUI 组件 @10；`sessionType` @12，**默认 'audio'**；`AVCastPickerHelper` @14，`select(options?)` @14 | `@ohos.multimedia.avCastPicker.d.ets`、`@ohos.multimedia.avsession.d.ts` |
| `AVCastPickerOptions.pickerStyle/menuPosition` @22；`AVCastPickerStyle/ColorMode` @12 | 同上、`@ohos.multimedia.avCastPickerParam.d.ts` |
| `ProtocolType.TYPE_LOCAL=0`、`TYPE_CAST_PLUS_STREAM=2`、`TYPE_DLNA=4`、`TYPE_CAST_PLUS_AUDIO=8(@20)` | 同上 |
| `AVSession.setExtras` @10；`ExtraKey.REQUIRE_ABILITY_LIST='requireAbilityList'` @26、`SUPPORT_URL_CASTING='url-cast'` @26、DLNA keys @26 | 同上 |
| `BackgroundMode.AUDIO_PLAYBACK=2` @9；旧 `startBackgroundRunning` 的“一个 UIAbility 一个连续任务”为设计约束，SDK 注释不完整，待真机/文档复核；API21 `ContinuousTaskRequest` 可多个，最多 10 个（注释） | `@ohos.resourceschedule.backgroundTaskManager.d.ts` 注释 |
| `BackgroundTaskMode.MODE_AUDIO_PLAYBACK=2` @21；`SUBMODE_AUDIO_PLAYBACK_NORMAL_NOTIFICATION=4`、`SUBMODE_AVSESSION_AUDIO_PLAYBACK=5`、`SUBMODE_VIDEO_BROADCAST_NORMAL_NOTIFICATION=10` @22 | 同上 |
| `setBackgroundPlayMode` @24；默认 audio=ENABLE、video=DISABLE | `@ohos.multimedia.avsession.d.ts` |
| `PiPWindow.isPiPEnabled()` @11；`create(config)` @11；`create(config, contentNode)` @12；`handleId` @22；`defaultWindowSizeType` @19；`cornerAdsorptionEnabled` @22 | `@ohos.PiPWindow.d.ts` |
| `startPiP` 错误 1300012/1300013/1300014/1300015，1300034（与其他悬浮窗冲突）@26；`stopPiP` 1300011/1300012/1300015 | 同上 |
| `stateChange` reason: 6.1 前恒为 "0"；6.1 起 `requestStart/autoStart/requestDelete/panelActionDelete/dragDelete/panelActionRestore/other` | 同上 |
| `controlPanelActionEvent` @11；`controlEvent` @12（推荐）；`updatePiPControlStatus`/`setPiPControlEnabled` @12；`updateContentNode` @18；`getPiPWindowInfo` @15；`getPiPSettingSwitch` @20；`isPiPActive` @23 | 同上 |
| PiP 设备支持：6.0 前 phone/tablet；6.0 起 phone/tablet/PC 2in1；TV 不支持 | 官方《画中画开发概述》检索摘要；`@syscap SystemCapability.Window.SessionManager` |
| `AVPlayer.audioInterruptMode` @9；`on('audioInterrupt')` @9；`audio.InterruptHint.MUTE/UNMUTE` @20 | `@ohos.multimedia.media.d.ts`、`@ohos.multimedia.audio.d.ts` |
| `WindowStage.on('windowStageEvent')` @9；`WindowStageEventType` SHOWN/ACTIVE/INACTIVE/HIDDEN @9、RESUMED/PAUSED @11 | `@ohos.window.d.ts` |
| `display.on('foldStatusChange')`/`getFoldStatus`/`isFoldable` @10；`window.on('windowSizeChange')` @7；`window.on('windowStatusChange')` @11；`window.getWindowStatus()` @12；`window.on('displayIdChange')` @14；`getGlobalWindowMode` @20 | `@ohos.window.d.ts`、`@ohos.display.d.ts` |
| Native AVSession `OH_AVSession_Create` @13；Native AVCastController @23 | `native/sysroot/usr/include/multimedia/av_session/*.h` |
| `webSocket.createWebSocketServer()` @19，但“all devices since API 23，earlier only TV” | `@ohos.net.webSocket.d.ts` |
| `DeviceType.HDMI=27` @19；`DISPLAY_PORT=23` @12；`REMOTE_CAST=24` @12 | `@ohos.multimedia.audio.d.ts` |
| `KEEP_BACKGROUND_RUNNING` grantMode=system_grant, availableLevel=normal, @8；`INTERNET` system_grant @9；`DISTRIBUTED_DATASYNC` user_grant @7 | `toolchains/lib/PermissionDefinitions.json` |

---

## 1. 跨域实现基线

### 1.1 播放呈现状态机（唯一）

| 状态 | 本地画面 | 音频 | AVSession | SurfaceLease | 允许动作 |
|---|---|---|---|---|---|
| `LOCAL_FOREGROUND` | 有 | 本地 | active | 持有 `local` | 全功能；可进 PiP/投屏/后台 |
| `LOCAL_BACKGROUND_AUDIO` | 无 | 本地/后台 | active | 释放或保留空 lease | 媒体键/通知；禁止再建 Surface |
| `PIP` | PiP 窗口 | 本地 | active | pin `pip` | PiP 控制；可回全屏/投屏 |
| `CAST_CONNECTING` | 无（本地已暂停） | 无/远端 | active | 释放 | 取消、回滚 |
| `CASTING` | 无 | 远端 | active | 释放 | 远端控制；停止投屏 |
| `LOCAL_RESUMING` | 重建中 | 本地静音 | active | 重新 acquire | 恢复进度 |
| `ERROR` | 无/错误页 | 无 | active 或 deactivated | 释放 | 重试/退出 |

不变量：
- 任一时刻只有一个 `PlaybackTarget`（local/cast）在产生音频；投屏前必须先暂停本地，避免双声。
- 任一时刻只有一个 AVSession；投屏/回滚只改变 session 的输出目标与状态，不重建 session。
- `PIP` 与 `CASTING` 互斥；`PIP` 与 `LOCAL_BACKGROUND_AUDIO` 由用户/系统策略二选一。
- 多窗口/折叠不改变呈现状态；只有 Surface 丢失才改变 lease epoch。

### 1.2 AVSession 所有权与生命周期

```
UIAbility.onCreate / onWindowStageCreate
  → SessionOwner.init(context)
      → createAVSession(context, "hyplayer.session", type)
      → setAVMetadata / setAVQueueItems / setLaunchAbility
      → 注册命令回调（play/pause/stop/seek/setSpeed/...）
      → activate()
  → PlaybackController.bind(session)
UIAbility.onDestroy / 用户退出播放
  → deactivate() → destroy()（幂等）
```

规则：
- **一 Ability 一 Session**；播放页、迷你播放器、设置页共享 `SessionOwner`，不得各自 create。
- `tag` 稳定（如 `hyplayer.video`），便于系统/调试识别；不要用文件路径/用户隐私作 tag。
- 先注册命令回调再 `activate()`；未激活的 session 收到控制命令会报 6600106。
- 会话异常 6600101/6600102：重建一次；重建前释放旧 controller/cast controller。
- API22+ 可 `getAVSession(context)` 复用；API20 只能 create，需自己做单例。
- 会话状态更新与播放器状态更新分离：`AVPlaybackState` 是“给系统看的状态”，不是播放器真值；以播放器回调为准再映射。

### 1.3 投屏调用顺序（只允许 Engine A）

```
1. 本地播放已 prepared/playing；AVSession active
2. session.setAVMetadata({assetId,title,duration,mediaImage,...})
3. session.setAVQueueItems([{itemId, description:{assetId,title,mediaUri,startPosition,duration,mediaType}}])
4. session.setExtras({requireAbilityList:['url-cast']})   // 告知系统支持 URL 投播
5. 用户点击投屏入口 → AVCastPicker 组件 / AVCastPickerHelper.select({sessionType:'video'})
6. session.on('outputDeviceChange', (state, device) => ...)
   state=CONNECTED → session.getAVCastController()
7. 能力预检：getSupportedDecoders()/getSupportedHdrCapabilities()/getRecommendedResolutionLevel()/getSupportedPlaySpeeds()
8. 本地 AVPlayer.pause()；释放本地 SurfaceLease；启动 LAN HTTP 代理（本地/鉴权源）
9. castController.prepare(item)（mediaUri 可为空，仅元数据）→ castController.start(item)（mediaUri 必填）
10. 订阅 playbackStateChange/mediaItemChange/validCommandChange/error/*
11. 远端播放；本地 AVSession 状态镜像远端；媒体键命令转发 castController
12. 停止：castController.release() → session.stopCasting() → 代理停止 → 本地重新 acquire Surface → seek 到远端位置 → play
```

注意：
- `AVCastController.start()` 与 `prepare()` 都接收 `AVQueueItem`；`start` 必须 `mediaUri`，`prepare` 可仅用于接收端展示媒体信息。
- `getAVCastController()` 只在连接建立后有效；断开后 controller 失效，必须重新获取（错误 6600109）。
- `AVCastPicker` 的 `sessionType` 默认是 `'audio'`，视频应用必须显式设 `'video'`，否则可能只出现音频设备/错误过滤。
- `AVCastPickerHelper.select()` 不返回选中的设备；结果通过 `session.on('outputDeviceChange')` 和 `getOutputDevice()` 获取。

### 1.4 后台/息屏调用顺序

```
1. AVSession active + metadata/playback state + 至少 play/pause 命令
2. check permission KEEP_BACKGROUND_RUNNING（manifest 声明）
3. startBackgroundRunning(context, [BackgroundMode.AUDIO_PLAYBACK], wantAgent)  // API20
   或 startBackgroundRunning(context, new ContinuousTaskRequest(...MODE_AUDIO_PLAYBACK...)) // API21+
4. 实际播放音频（否则系统判定不合规：静音/冻结/取消任务）
5. 订阅 on('continuousTaskCancel'/'continuousTaskSuspend'/'continuousTaskActive')
6. UI 进入后台/息屏：audio-only 继续；video 按 PiP 或暂停策略
7. 停止播放/退出：pause → stopBackgroundRunning → deactivate/destroy AVSession
```

规则：
- 先 AVSession 后连续任务；顺序反了会出现 API20+ 的额外通知、甚至任务被判不合规。
- 连续任务不是“万能保活”：没有真实音频播放、没有 AVSession、任务类型与场景不符，会被系统静音/冻结/取消。
- API20 及以前“一个 UIAbility 只能一个连续任务”是设计约束，SDK 注释不完整，待真机/文档复核；需要多任务优先 API21+，不推荐拆分 UIAbility。
- 删除 AVSession 通知 → 系统下发 pause；删除连续任务通知 → 停止任务。应用必须处理 pause，不得假装仍播放。
- 视频后台音频：API24+ 显式 `setBackgroundPlayMode(ENABLE_BACKGROUND_PLAY)`；API20-23 默认 video session 关闭，需真机验证。

### 1.5 PiP 调用顺序

```
1. 视频播放中，当前页 XComponent(SURFACE) 可见、lease 有效
2. canIUse('SystemCapability.Window.SessionManager') && PiPWindow.isPiPEnabled()
3. 可选：getPiPSettingSwitch() 检查系统开关
4. create({context, componentController, navigationId?, handleId?, templateType:VIDEO_PLAY,
           contentWidth, contentHeight, controlGroups:[VIDEO_PREVIOUS_NEXT]})
5. on('stateChange') / on('controlEvent') / on('pipWindowSizeChange')
6. startPiP()  // 前台；失败按 1300011..1300034 分类
7. ABOUT_TO_START → STARTED：SurfaceLease.pin('pip')；AVPlayer 保持 surfaceId
8. 用户操作：play/pause/next/previous/seek → 播放器 + AVSession + updatePiPControlStatus
9. ABOUT_TO_STOP → STOPPED：unpin；按 reason 恢复页面或暂停
10. ERROR：stopPiP（幂等）→ 重建 Surface → 回全屏/错误页
```

规则：
- `navigationId` 仅 Navigation 路由需要；Router/单页不需要。`handleId` @22 是 Navigation 子页 ID，默认 -1 表示栈顶。
- 不能在 PiP 活跃时再 `create`/`startPiP`；重复操作报 1300015。
- 不能把 PiP 当自定义悬浮窗；不要用 `window.createWindow` 模拟 PiP。
- `controlPanelActionEvent` @11 是旧回调；@12 起优先 `controlEvent`（`controlType/status`）。
- `stateChange.reason` 6.1 前恒为 "0"；6.1 起才有语义，逻辑必须兼容旧值。

### 1.6 SurfaceLease 与四类呈现

| 呈现 | lease role | 是否 pin | 释放时机 | 备注 |
|---|---|---|---|---|
| 全屏/迷你 | `local` | 否 | 页面真正退出/切源 | 旋转/折叠/分屏不释放 |
| PiP | `local`（同一 XComponent） | 是，`pin('pip')` | `STOPPED/ERROR` 或用户退出 | PiP 活跃期间不得 release |
| 投屏 | 无（cast 不本地渲染） | 否 | 进入 CAST_CONNECTING 时释放 | 回滚时重新 acquire |
| 预览/缩略图 | `preview` | 否 | 预览关闭 | 独立 lease，不得与主画面共用 |
| 后台音频 | 无 | 否 | 进入后台音频时释放 | 回前台重建 |

补充：
- `AVPlayer.surfaceId` 首次只能在 `initialized` 设置；之后可在 `prepared/playing/paused/completed/stopped` 更新。PiP 期间不要更新到新 Surface，除非 XComponent 真的重建。
- Surface 丢失先 `Flush` + 清残帧 + 重建 lease，再恢复播放；旧 epoch 的异步回调全部丢弃。
- PiP 的 `updateContentNode()` @18 只用于 typeNode 模式或确需更换内容节点；XComponent 模式优先保持同一 controller。

### 1.7 命令路由（单一入口）

| 来源 | 入口 | 目标 |
|---|---|---|
| 应用内按钮 | PlaybackController | local AVPlayer / castController |
| 播控中心/锁屏 | `AVSession.on('play'|'pause'|'seek'|'setSpeed'|...)` | 按当前 target 转发 |
| 媒体键/耳机键 | 同上 + `on('handleKeyEvent')` | 按当前 target 转发 |
| PiP 控制面板 | `on('controlEvent')` | local AVPlayer + AVSession |
| 投屏远端 | `AVCastController.on('playbackStateChange'|...)` | 更新 UI/AVSession，不回写本地播放 |
| 网页遥控 C-16 | WebSocket/HTTP | 复用 PlaybackController 命令白名单 |

规则：所有命令做幂等短路；投屏/回滚期间丢弃冲突命令（例如 CAST_CONNECTING 时收到 seek，记录 pending，连接后应用一次）。

### 1.8 配置与权限

`module.json5`（示意，非业务代码）：
- `requestPermissions`: `ohos.permission.KEEP_BACKGROUND_RUNNING`（system_grant, normal, @8）、`ohos.permission.INTERNET`（system_grant, normal, @9）；C-05/C-12 取 LAN IP 可能需 `ohos.permission.GET_NETWORK_INFO`（system_grant, normal, @8，按实现验证后最小化声明）；C-14 才需要 `ohos.permission.DISTRIBUTED_DATASYNC`（user_grant, normal, @7，需用户授权）。
- UIAbility: `backgroundModes: ["audioPlayback"]`；`supportWindowMode: ["fullscreen","split","floating"]`（按产品需要）；`continuable: false`（C-14 再开）。
- 不申请 `READ_IMAGEVIDEO`/`READ_AUDIO`；投屏代理只读用户已授权的文件/上游，不扩大权限。
- PiP 不需要额外权限；不要申请 `SYSTEM_FLOAT_WINDOW`（system_basic，且不是 PiP 路径）。
- `AVSession` 自身不需要 `MANAGE_MEDIA_RESOURCES`；该权限仅系统应用读取其他会话。

---

## 2. 本域功能条目（C-01..C-16）

### C-01 AVSession 创建/元数据/播放状态

- **优先级 / 里程碑**: P0 · M1-C/M1.5
- **验收等级**: D（真机媒体中心/锁屏/播控中心；模拟器只能验 API/状态映射）
- **用户行为**: 任意视频/音频开始播放后，系统播控中心出现“鸿影播放器”卡片，显示标题、封面、进度、播放/暂停；切换片源/暂停/seek/倍速时卡片同步；退出播放后卡片消失；不得出现两条重复会话。
- **实现方案**: ArkTS + AVSessionKit，Engine A/B/C 共用 `SessionOwner`（B/C 若独立播放，仍由 ArkTS 侧更新会话；Native 也可用 `OH_AVSession` @13，但 M1 不做）。`SessionOwner` 在 UIAbility 创建，不在播放页创建；先 `setAVMetadata`/`setAVQueueItems`/`setLaunchAbility`，再注册命令，最后 `activate()`。播放器状态回调 → 映射 `AVPlaybackState`（`state/speed/position{elapsedTime,updateTime}/bufferedTime/loopMode/isFavorite/activeItemId/videoWidth/videoHeight`），位置更新节流 1 Hz + 状态变化立即发。切源时更新 metadata/queue，不重建 session。
- **HarmonyOS API**: `@ohos.multimedia.avsession`；`createAVSession` @10（一 Ability 一 Session）、`AVSession.setAVMetadata` @10、`setAVPlaybackState` @10、`setAVQueueItems` @10、`setAVQueueTitle` @10、`setLaunchAbility` @10、`activate/deactivate/destroy` @10、`getAVSession` @22；`AVMetadata{assetId(必填),title,artist,album,duration,mediaImage,previousAssetId,nextAssetId,filter,skipIntervals,...}` @10-26；`AVPlaybackState{state,speed,position,bufferedTime,loopMode,isFavorite,activeItemId,volume,maxVolume,muted,duration,videoWidth,videoHeight,extras}` @10-11；`PlaybackPosition` @10。无权限。错误 401/6600101/6600102；controller 侧命令另有 6600103/6600105/6600106/6600107。`AVSessionType` = 'audio'|'video'。
- **最佳实践**: 先建 session 再播放；`assetId` 用稳定哈希（不用原始路径）；metadata 只在变化时发；position 用 `updateTime` 让系统插值；不要每秒多次 IPC；命令回调注册后再 activate；`setLaunchAbility` 用 WantAgent 指向播放页；会话销毁幂等；播放页返回不 destroy，只有退出播放/Ability 销毁才 destroy；隐私模式下不写敏感标题/封面（X-03）。
- **最新特性**: `getAVSession` @22 可复用；`setSupportedPlaySpeeds` @26、`setSupportedLoopModes` @26、`setMediaCenterControlType` @26、`AVMetadata.rewindSkipIntervals/fastForwardSkipIntervals` @26；API20 设备只能用 @10 字段，@26 字段必须门控；无 HDS 依赖。
- **动效 / 视觉 / 触觉**: N/A（系统播控中心 UI）；封面由系统做过渡；应用内不复制媒体通知，不做自定义锁屏动画；触觉 N/A。
- **失败 / 降级**: create 失败 → 前台播放继续，提示“系统媒体控制不可用”；6600102 → 重建一次；6600106 → 重新 activate；6600107 → 降频/合并更新；session 被系统销毁 → 重建并恢复 metadata/state；不允许因 session 失败阻断播放。
- **性能预算**: metadata/state IPC 单次 <2 ms（目标）；位置更新 ≤1 次/s；封面解码 ≤16 ms/张；会话内存 <2 MB；无重复通知/无唤醒风暴。
- **测试与验收**: E：创建/激活/状态映射/错误注入/重复创建；D：播控中心、锁屏、通知、切源、暂停/seek/倍速、蓝牙断开、后台；阈值：状态一致、无重复卡片、退出后卡片消失、无 ANR。D 未验收。
- **风险 / Spike**: 不同 OEM 播控中心字段支持差异；`AVMetadata` 必填/可选字段的实际校验；一 Ability 一 Session 在分屏/多实例下的边界；媒体中心不显示时需确认是否缺少 play/pause 命令或封面。

### C-02 媒体通知/锁屏控制

- **优先级 / 里程碑**: P0 · M1-C/M1.5
- **验收等级**: D
- **用户行为**: 通知栏/锁屏显示当前媒体卡片（标题、封面、进度、播放/暂停/上一首/下一首）；点击卡片回到播放页；删除通知等同暂停；锁屏上不泄露隐私内容（隐私锁开启时）。
- **实现方案**: 不自建 NotificationManager 媒体通知；由 AVSession 的系统媒体通知承载。`SessionOwner` 提供 metadata/state/命令；`setLaunchAbility(WantAgent)` 指定点击跳转；通知上的控制按钮来自已注册的 AVSession 命令（至少 play/pause；上一首/下一首需要注册 `playNext/playPrevious` 并设置 `previousAssetId/nextAssetId` 或 queue）。API20+ 连续任务在未连接 AVSession 时会额外显示通知，必须避免与 AVSession 通知重复。
- **HarmonyOS API**: C-01 全部；`setLaunchAbility` @10（`@ohos.app.ability.wantAgent` @9）；`on('play'|'pause'|'stop'|'playNext'|'playPrevious'|'seek'|'setSpeed'|'setLoopMode'|'toggleFavorite')` @10；`setMediaCenterControlType` @26（可选）；`AVMetadata.mediaImage` PixelMap/URI @10。无额外通知权限（通知开关由系统设置控制）；错误 401/6600101/6600102；controller 侧命令 6600105/6600106/6600107。
- **最佳实践**: 至少注册 play/pause，否则媒体中心可能不显示或不可控；标题/封面/时长齐全；播放态与真实播放器一致；通知点击用 WantAgent 深链到当前播放页；隐私锁开启时用通用标题/无封面；不要重复发通知；删除通知的 pause 命令必须幂等；连续任务通知与 AVSession 通知只能留一个。
- **最新特性**: API20 起未连 AVSession 的 AUDIO_PLAYBACK 任务会显示通知；连接后由 AVSession 发通知；API26 `setMediaCenterControlType` 可控制显示按钮；API20 无该 API，按 session type 默认展示；HDS 不参与系统通知。
- **动效 / 视觉 / 触觉**: 系统通知/锁屏动画；应用侧 N/A；封面切换用系统渐变；不做自定义通知布局；触觉由系统处理。
- **失败 / 降级**: 通知不显示 → 检查 activate/metadata/命令/通知开关；点击不跳转 → 检查 WantAgent/深链；通知被删除 → pause + 保存进度；重复通知 → 关闭连续任务通知或调整申请顺序；锁屏隐私 → 隐藏 metadata；不阻断播放。
- **性能预算**: 封面解码 ≤16 ms；状态更新 ≤1 Hz；通知更新不触发重复 IPC；内存 <2 MB；锁屏点亮延迟不因应用变差。
- **测试与验收**: E：WantAgent/命令注册/状态映射；D：通知栏、锁屏、点击、删除、上一首/下一首、隐私锁、后台、重启；阈值：无重复、点击正确、删除即暂停、隐私不泄露。D 未验收。
- **风险 / Spike**: 媒体中心显示条件（metadata/命令/封面）在真机差异；通知删除行为与 pause 时序；WantAgent 在冷启动/多实例下的落点；锁屏隐私策略与系统设置冲突。

### C-03 耳机/媒体键

- **优先级 / 里程碑**: P0 · M1-C/M1.5
- **验收等级**: D
- **用户行为**: 有线耳机/蓝牙耳机/锁屏媒体键可播放/暂停/上一首/下一首；拔出耳机自动暂停（不自动外放）；蓝牙断开不突然切扬声器；按键不重复触发。
- **实现方案**: AVSession 注册 `play/pause/playNext/playPrevious/seek/setSpeed` 等命令，系统把耳机/媒体键映射为命令；特殊按键用 `on('handleKeyEvent')` 读取 `KeyEvent.keyCode`（KEYCODE_MEDIA_PLAY_PAUSE=10、STOP=11、NEXT=12、PREVIOUS=13、REWIND=14、FAST_FORWARD=15、PLAY=2085、PAUSE=2086）。耳机拔出/蓝牙断开用 `on('outputDeviceChange')`（state=DISCONNECTED）触发暂停；Engine B/C 另用 `AudioRoutingManager.on('deviceChange')` 兜底。
- **HarmonyOS API**: `AVSession.on('play'|'pause'|...)` @10、`on('handleKeyEvent')` @10；`KeyEvent`/`KeyCode`（`@ohos.multimodalInput.keyEvent` @9、`@ohos.multimodalInput.keyCode`）；`on('outputDeviceChange')` @10、`ConnectionState` @10、`DeviceInfo/DeviceType` @10；`AudioRoutingManager.on('deviceChange', DeviceFlag, cb)` @9；`DeviceType.BLUETOOTH_A2DP=8`、`WIRED_HEADSET=3`、`USB_HEADSET=22`、`HDMI=27(@19)`、`REMOTE_CAST=24(@12)`。无权限。错误 401/6600101/6600102。
- **最佳实践**: 只注册实际支持的按键；命令处理幂等（系统可能同时发 play/pause）；记录 `userPaused`，拔耳机只暂停不强制恢复；蓝牙重连不自动播放；不要拦截音量键；不要在应用内再注册全局按键监听；耳机拔出后保留位置；蓝牙 LE Audio/A2DP 路由由系统选择，不 `setDeviceActive` 强切。
- **最新特性**: API20 播控中心/后台通知行为；API19 HDMI/DP 音频设备类型；API26 新 DeviceType（car/pad/2in1/HiPlay）；API20 设备按旧类型处理；HDS N/A。
- **动效 / 视觉 / 触觉**: 无应用内 UI；可选 1.2 s Toast“已暂停/已切换耳机”；按键触觉由系统/耳机负责；不做自定义震动。
- **失败 / 降级**: 无 session → 媒体键无效，提示需先播放；重复触发 → 200 ms 去抖；拔出未收到事件 → 回前台轮询 `getOutputDevice()`；蓝牙断开 → 暂停并提示；路由异常 → 保持暂停不强行外放。
- **性能预算**: 命令回调 <5 ms；不得阻塞 UI 线程；去抖窗口 200 ms；无音频 glitch。
- **测试与验收**: E：命令注册/KeyCode 映射/去抖；D：有线耳机、A2DP、LE Audio、USB-C、锁屏、来电、拔插 100 次；阈值：无重复、无外放突袭、暂停位置准确。D 未验收。
- **风险 / Spike**: 系统已内置拔耳机暂停导致重复 pause；不同 OEM 键值差异；蓝牙断连事件顺序；媒体键在后台/锁屏的归属；AVSession `handleKeyEvent` 与命令回调同时触发。

### C-04 AVCastPicker/AVCastController

- **优先级 / 里程碑**: P1 · M2
- **验收等级**: D
- **用户行为**: 播放页出现投屏按钮；点击弹出系统投屏选择器，列出可用 TV/音箱/PC/DLNA 设备；选择后连接并显示“正在投屏”；连接失败/取消回到本机；已连接时按钮高亮；无设备时给出 Wi-Fi/蓝牙提示。
- **实现方案**: ArkTS + AVSessionKit。优先使用系统 `AVCastPicker` 组件（嵌入播放页）或 `AVCastPickerHelper.select({sessionType:'video'})` @14（按钮触发）。`sessionType` 必须显式 'video'（默认 'audio'）。会话 `setExtras({requireAbilityList:['url-cast']})` 告知系统支持 URL 投播；`session.on('outputDeviceChange')` 判断 CONNECTING/CONNECTED/DISCONNECTED；CONNECTED 后 `getAVCastController()`。能力预检：decoder/HDR/resolution/speed、`DeviceInfo.supportedProtocols/supportedDrmCapabilities/audioCapabilities`。不做自有 SSDP/SOAP 发现（DLNA 渲染器走系统 ProtocolType，见 C-07）。
- **HarmonyOS API**: `@ohos.multimedia.avCastPicker` `AVCastPicker` @10；`@ohos.multimedia.avCastPickerParam` `AVCastPickerState` @11、`AVCastPickerStyle`/`ColorMode` @12；`AVCastPickerHelper` @14、`select(options?)` @14、`on('pickerStateChange')` @14；`AVCastPickerOptions{sessionType,pickerStyle,menuPosition}` @14/@22；`AVSession.getOutputDevice`/`getOutputDeviceSync` @10、`on('outputDeviceChange')` @10；`AVCastController` @10；`ProtocolType.TYPE_CAST_PLUS_STREAM=2`/`TYPE_DLNA=4` @11/@12；`DeviceInfo` @10-20；`AVCastController.getSupportedDecoders/getRecommendedResolutionLevel/getSupportedHdrCapabilities/getSupportedPlaySpeeds` @19。无权限。错误 401/6600101/6600102/6600108/6600109；picker 401。
- **最佳实践**: 先有 active session + metadata 再打开 picker；`sessionType='video'`；两端 Wi-Fi/蓝牙开启（官方投播指导）；设备过滤用 `supportedProtocols`/`supportedDrmCapabilities`，不要展示必然失败的设备；连接中禁止重复点击；取消/返回不改变本地播放；连接后先 `getValidCommands()` 再启用按钮；断开后释放 controller；不要自己实现 Cast+ 协议。
- **最新特性**: `pickerStyle/menuPosition` @22（面板/菜单锚点）；`TYPE_CAST_PLUS_AUDIO` @20；API26 新增 `DeviceType.PAD/2IN1/HIPLAY/CAR`；API20 设备用组件+helper 的旧字段；`getSupportedDecoders` @19 在 API20 可用；HDS 不参与系统 picker。
- **动效 / 视觉 / 触觉**: 系统 picker 自带弹出/收起动画；投屏按钮 44×44 vp，连接中旋转指示 800 ms 循环，已连接高亮 150 ms 过渡；点击轻触觉；无设备时底部提示 2 s；不做自定义大面板覆盖系统 UI。
- **失败 / 降级**: 无设备 → 提示检查 Wi-Fi/蓝牙/同网段，保持本地；picker 6600101 → 重试一次；连接 6600108 → 提示设备不可达，回本地；6600109 → 停止投屏；能力不匹配 → 禁用该设备/提示；取消 → 不改变状态。
- **性能预算**: picker 打开 <300 ms（目标）；发现由系统负责；连接状态回调 <50 ms 处理；不阻塞 UI；内存 <4 MB。
- **测试与验收**: E：按钮状态/组件属性/错误分支；D：Cast+ TV、智慧屏、2in1、DLNA 设备、无设备、取消、断连、重复点击；阈值：状态准确、无重复连接、失败回本地。D 未验收。
- **风险 / Spike**: 官方投播设备矩阵（本端 phone/tablet 5.0+、PC/2in1 6.0+；远端 TV 3.1+ 等）需逐设备确认；系统 picker 是否会显示 DLNA；`requireAbilityList` 的实际过滤行为；Bluetooth/Wi-Fi 双开要求；2in1 投屏 UI 差异。

### C-05 投屏 mediaUri + LAN HTTP 代理

- **优先级 / 里程碑**: P1 · M2
- **验收等级**: D（代理与投屏端到端必须真机/真实设备）
- **用户行为**: 本地 MP4/MKV/TS、WebDAV/SMB 鉴权源、HLS 都能投到远端；远端从本机 LAN 地址拉流；投屏期间本机不播放、不双声；进度从当前位置开始；失败回本地不丢进度；外挂字幕不上远端（明确提示）。
- **实现方案**: Engine A + ArkTS/Kit；本地/鉴权源统一走 LAN HTTP 代理：`TCPSocketServer`（@10）或 Native socket server（吞吐 Spike）绑定当前 LAN IP（不是 0.0.0.0），随机端口；每个 cast 会话生成 128-bit 随机 token，路径 `/s/<token>/<assetId>/<sanitized-name>`（ADR-004）只映射到内存 allowlist（文件名仅展示），不映射文件系统路径；本地 AVPlayer 回环消费（若需要）另开仅 bind `127.0.0.1` 的独立 listener，不复用投屏监听；投屏 listener 禁止 `0.0.0.0`/`::`。本地文件用 fd/read 流式输出；**上游分工：SMB 只用 libsmb2 自定义字节源，HTTP/WebDAV 用 libcurl，任何上游都不使用 libcurl 的 SMB/FTP/SFTP**；剥离凭据后只把代理 URL 交给远端。代理实现 HEAD/GET/Range（206/416）、Content-Length/Content-Type/Accept-Ranges/ETag，流式转发不整文件缓冲。`AVMediaDescription.mediaUri` 使用代理 URL；`startPosition` 用当前进度；`prepare` 可先发元数据，`start` 必须 mediaUri。HLS 需要重写 manifest 中的相对/绝对分片 URL，使分片也走同一 token；DASH/DRM 不作为 M2 承诺。
- **HarmonyOS API**: `AVMediaDescription.mediaUri` @10、`startPosition` @10、`AVQueueItem` @10；`AVSession.setAVQueueItems` @10；`AVCastController.prepare/start` @10；`AVSession.setExtras` @10；`ExtraKey.REQUIRE_ABILITY_LIST`/`SUPPORT_URL_CASTING` @26（API20 用字符串 `'requireAbilityList'`/`'url-cast'`）；`getSupportedDecoders/getSupportedHdrCapabilities/getRecommendedResolutionLevel/getSupportedPlaySpeeds` @19；`DeviceInfo.supportedProtocols` @11、`supportedDrmCapabilities` @12、`audioCapabilities` @20；`TCPSocketServer` @10、`UDPSocket` @7（若需 SSDP）；`ohos.permission.INTERNET` @9。错误：401/6600105/6600108/6600109；代理 2303xxx（端口占用/地址不可用）。
- **最佳实践**: 只投 `http://LAN-IP:port/s/<token>/<assetId>/<sanitized-name>`，绝不投 `file://`/`datashare://`/`fd://`/sandbox/`smb://`/`rtsp://`；token 每次 cast 轮换、**TTL 硬上限 2 h、会话空闲 90 s**、cast 结束立即停服；绑定具体 LAN IP（本地回环另开仅 `127.0.0.1` listener）；只允许 token 映射的 assetId，拒绝任意 URL/路径；**Range 最大块 8 MB、每 token 4、全局活动 4、socket 硬顶 16（含 draining）**；CPU 目标 5%/护栏 8%/失败 12%（并发/CPU 常量以 93 F-01/F-02/F-03/F-08 为唯一源；场景见 92 PB-CAST-03；G-T10 OPEN，见 `docs/GATES.md`）；不记录 token/凭据；上游 TLS 校验开启，禁止全局明文；不绕过 DRM/防盗链；外挂字幕不投屏；DRM/HDR 先查远端能力，不转码；HLS 只重写清单，不缓存整片；投屏前本地 pause + 释放 Surface。
- **最新特性**: `ExtraKey`/DLNA metadata keys @26；`sendCustomData` @20 可传自定义投屏参数；`supportedPullClients` @20；`DeviceInfo.audioCapabilities` @20；API20 基线用旧字段；HDS N/A。
- **动效 / 视觉 / 触觉**: 投屏按钮连接中旋转；toast“正在准备投屏/已投屏”；失败 banner 200 ms；无本地画面动画；轻触觉；不做“镜像投屏”误导。
- **失败 / 降级**: 代理启动失败（端口/绑定）→ 不投屏，保持本地；远端拉流失败 → 停止 cast、回本地、seek 到保存位置；codec/HDR 不支持 → 明确提示并回本地；HLS 分片失败 → 不无限重试，回滚；网络切换/IP 变化 → 停止投屏；DRM → 禁止投屏（不做绕过）；字幕 → 提示不上屏。
- **性能预算**: 代理 LAN 吞吐 ≥20 MB/s（4K 目标，未验收）；1080p 10 Mbps CPU 5%/8%/12%（93 F-08）；内存 32 MB 目标 / 48 MB 护栏；投屏首帧 3-8 s（设备/网络而定，未验收）；本地暂停 <100 ms；无本地解码。
- **测试与验收**: E：代理 URL/token/Range/HEAD/路径规范化/结束即停状态机；D：Cast+ TV/盒子 + 本地 MP4 H.264/HEVC、TS、HLS、WebDAV 鉴权、SMB 经代理、4K/HDR、断网、设备断电、投屏中接电话；阈值：远端可播、seek 有效、无凭据泄漏、回滚进度 ±2 s。D 未验收。
- **风险 / Spike**: M2 范围过大；建议 M2 只承诺渐进式 MP4/TS + HLS best-effort，DASH/DRM/转码不进；HLS 清单重写与密钥 URI（逐分片/key URI 校验为 G-T1 门禁，OPEN，见 `docs/GATES.md`）；远端 codec 能力；代理吞吐/功耗；Cast+ 拉流是否带 Referer/UA；DLNA 对 Content-Type/DLNA header 要求；`startPosition` 在 Cast+/DLNA 上的实际生效方式（可能只部分设备支持）；字幕/音轨不同步。

### C-06 投屏失败回滚/本地恢复

- **优先级 / 里程碑**: P1 · M2
- **验收等级**: E（状态机/错误路径）；D（真实断网/设备断电）
- **用户行为**: 投屏连接失败、远端断网、设备关机、用户停止投屏时，自动回到本机播放；进度从远端最后位置继续；提示“已回到本机播放”；不出现双声、黑屏、无限转圈。
- **实现方案**: 显式状态机 `CAST_IDLE → CAST_CONNECTING → CAST_READY → CAST_STARTING → CAST_PLAYING → CAST_STOPPING → LOCAL_RESUMING → LOCAL_PLAYING`；保存 `localPositionBeforeCast`、`lastRemotePosition`、`targetWasPlaying`；失败时先 `stopCasting()`（幂等），停止代理，重新 acquire SurfaceLease，`AVPlayer.surfaceId` 更新，`seek(lastPosition)`，恢复播放；最多一次自动重连，之后错误页。UI 用 banner/toast，不阻塞返回。
- **HarmonyOS API**: `AVCastController.on('error')` @10、`on('castControlGenericError/IoError/ParsingError/DecodingError/AudioRendererError/DrmError')` @13；`on('playbackStateChange')` @10；`getAVPlaybackState` @10；`AVSession.stopCasting` @10（6600109）；`AVCastController.release()` @11；`on('outputDeviceChange')` @10；`AVPlayer.surfaceId` @9（paused 可更新）；SurfaceLease/K-13；无权限；错误 6600101/6600102/6600109。
- **最佳实践**: 所有回滚路径幂等；先停远端再恢复本地；远端位置拿不到时用最后已知位置；不要在回滚中重建 AVSession；回滚期间拒绝新 cast/PiP；恢复后重新上报 AVSession 状态；保存进度到 L-08/P-10；提示语不暴露内部错误码；一次失败不要循环重试。
- **最新特性**: API26 PiP 冲突错误 1300034 与 cast 无关；API20 的 cast error 事件已可用；API26 新增错误分类需按字符串/数值兼容；HDS N/A。
- **动效 / 视觉 / 触觉**: 顶部 banner 200 ms 进入/退出；进度条从远端位置平滑回填 200 ms；按钮从“投屏中”回到“投屏”150 ms；轻触觉；错误页不遮挡返回。
- **失败 / 降级**: `stopCasting` 6600109（本来未连接）视为成功；代理停止失败 → 记日志，强制释放端口；Surface 重建失败 → 错误页；回滚后仍无音频 → 检查焦点/任务；远端位置不可用 → 本地保存位置。
- **性能预算**: 回滚本地恢复 <500 ms（目标）；无 ANR；无重复音频；进度误差 ≤2 s；内存不增长。
- **测试与验收**: E：注入 error/断连/取消/重复 stop；D：拔网线、关远端、退出 App、来电、锁屏、代理被杀；阈值：无崩溃、无双声、进度准确、提示清晰。D 未验收。
- **风险 / Spike**: 远端最后位置不可得；Cast+ 与 DLNA 错误语义不同；代理与 cast 生命周期竞争；回滚时 AVPlayer 状态不合法；用户手动暂停后回滚是否自动播放（建议保持暂停）。

### C-07 DLNA 渲染器

- **优先级 / 里程碑**: P2 · M3
- **验收等级**: D
- **用户行为**: 系统投屏选择器中出现 DLNA 电视/音箱；选中后播放；支持基础播放/暂停/seek；不支持的功能置灰；无 DLNA 设备时不显示错误堆栈。
- **实现方案**: 优先使用系统 AVCastPicker + `ProtocolType.TYPE_DLNA`，由系统完成 SSDP/AVTransport 控制；本应用只提供 `mediaUri`（LAN 代理）与元数据。`AVMetadata.filter` 设为 `TYPE_CAST_PLUS_STREAM | TYPE_DLNA`（按位或，数值 2|4=6）以同时支持；该字段的“按位或”语义 SDK 未逐位说明，列为待验证；若系统不接受组合，则只设 `TYPE_DLNA` 或依赖默认 Cast+。不自己实现 DLNA 发现/控制（N-10 的“浏览 DLNA 服务器”是反向，不混用）。若系统 picker 不展示 DLNA，M3 再评估自有 SSDP + AVTransport（高成本，非承诺）。
- **HarmonyOS API**: `ProtocolType.TYPE_DLNA=4` @12；`AVMetadata.filter` @11；`AVCastController` @10；`DeviceInfo.supportedProtocols` @11；`AVCastPicker` @10/`AVCastPickerHelper` @14；`on('validCommandChange')` @11；`ExtraKey.DLNA_CURRENT_URI_METADATA`/`DLNA_DIDL_LITE` @26（可选）；`INTERNET` 权限（代理）；错误 401/6600105/6600108/6600109。DLNA 本身无认证/无加密，安全由代理 token 承担。
- **最佳实践**: DLNA 设备能力差异大，先 `getValidCommands()`；只承诺播放/暂停/seek/停止；不承诺 HLS/HEVC/DRM/HDR；`mediaUri` 必须是 DLNA 可访问的 HTTP；Content-Type 正确；外挂字幕不上屏；不暴露 SMB/凭据；cast 结束立即停代理；DLNA 设备名可能重复，UI 用名称+型号去重。
- **最新特性**: API26 DLNA ExtraKey（CurrentURIMetadata/DIDL-Lite）可补充元数据；API20 设备无这些 key，走基础 mediaUri；系统对 DLNA 的展示随版本变化，需真机；HDS N/A。
- **动效 / 视觉 / 触觉**: 系统 picker 动画；应用侧投屏按钮状态；无 DLNA 自定义 UI；轻触觉。
- **失败 / 降级**: 无 DLNA 设备 → 回本地；协议不支持 → 过滤/置灰；远端停止/超时 → C-06 回滚；DLNA 控制命令无效 → 按 validCommandChange 隐藏按钮；不转码。
- **性能预算**: 代理 1080p 20 Mbps 目标；CPU 5%/8%/12%（93 F-08，不使用 15% 自定值）；内存 <32 MB；seek 响应 <1 s（设备依赖）。
- **测试与验收**: E：协议过滤/命令置灰/错误路径；D：DLNA TV、Windows DLNA、音箱、MP4/TS、seek/暂停/停止、断网；阈值：能播、控制有效、回滚正确。D 未验收。
- **风险 / Spike**: 系统是否真正暴露 DLNA 设备给三方应用；DLNA 对容器/编码/HTTP header 要求；无认证导致同网段可拉流（token/TTL 必须严格）；M3 成本高，若无系统支持建议降级为“不承诺”。

### C-08 后台连续任务

- **优先级 / 里程碑**: P0 · M1-C/M1.5
- **验收等级**: D
- **用户行为**: 按 Home/锁屏/切到其他应用后，音频继续；通知/播控中心可控制；系统取消任务时暂停并保存进度；不做“杀不死”的保活；视频后台按 PiP/音频策略。
- **实现方案**: ArkTS + BackgroundTasksKit；先 C-01 AVSession，再申请连续任务。API20 及以前用 `startBackgroundRunning(context, BackgroundMode.AUDIO_PLAYBACK, wantAgent)`（“一个 UIAbility 一个任务”为设计约束，SDK 注释不完整，待真机/文档复核）；API21+ 用 `ContinuousTaskRequest` + `BackgroundTaskMode.MODE_AUDIO_PLAYBACK` + 子类型（`SUBMODE_AUDIO_PLAYBACK_NORMAL_NOTIFICATION` 或 `SUBMODE_AVSESSION_AUDIO_PLAYBACK`），可多个、最多 10 个；`module.json5` 的 ability `backgroundModes:["audioPlayback"]`。Engine A 由 AVPlayer 播放；Engine B/C 由 OHAudio renderer 实际出音，Native 侧用 `OH_AVSession` @13 或 ArkTS SessionOwner 更新状态。任务申请成功后保持真实音频；停止播放即 stop。订阅 `continuousTaskCancel/Suspend/Active` 处理系统回收。
- **HarmonyOS API**: `@ohos.resourceschedule.backgroundTaskManager`；`BackgroundMode.AUDIO_PLAYBACK=2` @9；`startBackgroundRunning(context,bgMode,wantAgent)` @9、`string[]` 版本 @12；`ContinuousTaskRequest` @21、`BackgroundTaskMode.MODE_AUDIO_PLAYBACK=2` @21、`BackgroundTaskSubmode` @22；`updateBackgroundRunning` @12/@21；`stopBackgroundRunning` @9/@21（按 id）；`getAllContinuousTasks` @20；`on('continuousTaskCancel')` @15、`on('continuousTaskSuspend'/'continuousTaskActive')` @20；权限 `ohos.permission.KEEP_BACKGROUND_RUNNING`（system_grant, normal, @8）；错误 201/202/401/9800001-9800007（202 为 SDK 列出的 “Not System App”，普通应用触发条件待验证）。
- **最佳实践**: 先 AVSession 后任务；任务类型与实际场景一致；不要用连续任务做后台扫描/下载；任务开始后必须有音频；视频后台先确认 `setBackgroundPlayMode`（@24）；通知归属只留 AVSession 或任务之一；系统取消时 pause + 保存进度，不自动重试无限次；`wantAgent` 指向播放页；退出播放立即 stop；API20 “单任务”边界待真机/文档复核，避免同时申请录音/定位；API21+ 也不要超过 10 个。
- **最新特性**: API20 未连 AVSession 的 AUDIO_PLAYBACK 会显示通知；API21+ 多任务（最多 10）；API22 子类型（视频投播 `SUBMODE_VIDEO_BROADCAST_NORMAL_NOTIFICATION`）；API24 `setBackgroundPlayMode`；API26 新增 suspendMessage 等；HDS N/A。
- **动效 / 视觉 / 触觉**: N/A（系统通知/播控中心）；应用内不显示“后台保活中”动画；触觉 N/A。
- **失败 / 降级**: 权限拒绝/201 → 前台播放，提示后台受限；9800005 → 检查 AVSession/音频/任务类型；任务被取消 → pause + 保存 + 通知；任务 suspend → 暂停/降低负载，回前台 active；无任务 → 后台被挂起；不循环申请。
- **性能预算**: 后台音频 CPU 为前台 30-60%（目标）；8 h 息屏音频电量可测；内存不增长；通知更新 ≤1 Hz；无唤醒风暴。
- **测试与验收**: E：API 调用/任务状态/取消回调/权限拒绝；D：Home、锁屏、息屏 30 min/8 h、通知删除、任务取消、低电量、API20/21+ 差异、投屏后台代理；阈值：不断音、进度准、无非法保活。D 未验收。
- **风险 / Spike**: 系统策略随版本收紧；API20 “单任务”与 API21+ 多任务的真实边界待真机/文档复核；视频 session 后台默认关闭；连续任务通知与 AVSession 通知重复；Native 引擎 OHAudio 是否被判定“在播放”；投屏代理在后台是否需要独立任务；TV/2in1 差异。

### C-09 PiP 入口/动作/控制面板

- **优先级 / 里程碑**: P0 · M1-C/M1.5
- **验收等级**: D
- **用户行为**: 视频播放页有 PiP 按钮；点击后视频进入系统小窗，可拖动/缩放/关闭/回全屏；小窗面板可播放/暂停/上一首/下一首或快进/快退（二选一）；TV/不支持设备不显示入口；Audio-only 不显示 PiP。
- **实现方案**: ArkTS + `@ohos.PiPWindow`，仅 Engine A。播放页 XComponent 使用 `XComponentType.SURFACE`；`PiPController` 用 `componentController` 创建（XComponent 模式），`templateType=VIDEO_PLAY`，`contentWidth/Height` 用当前视频尺寸，`controlGroups` 只能选 `VIDEO_PREVIOUS_NEXT` 或 `FAST_FORWARD_BACKWARD` 之一（互斥，总控件 ≤3）。`navigationId` 在 Navigation 路由时填写；`handleId` @22 用于恢复指定子页，默认 -1 栈顶；单页/Router 不填。注册 `stateChange`（状态/原因）、`controlEvent`（推荐）或 `controlPanelActionEvent`（旧）、`pipWindowSizeChange`；`startPiP()` 前确保前台可见；`setAutoStartEnabled(true)` 仅播放中启用；`updatePiPControlStatus`/`setPiPControlEnabled` 同步按钮。投屏/PiP 互斥；Audio-only 隐藏入口；TV 隐藏。
- **HarmonyOS API**: `@ohos.PiPWindow`；`isPiPEnabled()` @11、`create(config)` @11、`create(config, contentNode)` @12；`PiPConfiguration{context,componentController,navigationId?,handleId?(@22),templateType?,contentWidth?,contentHeight?,controlGroups?,customUIController?,localStorage?(@17),defaultWindowSizeType?(@19),cornerAdsorptionEnabled?(@22)}`；`PiPState` @11；`PiPTemplateType.VIDEO_PLAY=0` @11；`VideoPlayControlGroup.VIDEO_PREVIOUS_NEXT=101/FAST_FORWARD_BACKWARD=102` @12；`PiPControlType/PiPControlStatus` @12；`startPiP/stopPiP/setAutoStartEnabled/updateContentSize` @11；`updatePiPControlStatus/setPiPControlEnabled` @12；`updateContentNode` @18；`getPiPWindowInfo` @15；`getPiPSettingSwitch` @20；`isPiPActive` @23；`on('stateChange'/'controlEvent'/'pipWindowSizeChange'/'activeStatusChange')` @11/@12/@15/@22；`on('controlPanelActionEvent')` @11（旧）；无权限；syscap `SystemCapability.Window.SessionManager`；错误 401/801/1300011/1300012/1300013/1300014/1300015/1300034(@26)。
- **最佳实践**: 先 `canIUse` + `isPiPEnabled` + `getPiPSettingSwitch`；只在视频播放中显示入口；`componentController` 必须是当前可见 XComponent；`startPiP` 前台调用，后台自动靠 `setAutoStartEnabled`；`navigationId` 只给 Navigation；`handleId` 用 `getUniqueId()`；状态机 STARTED 后才 pin；控制面板只用一种互斥组；`updatePiPControlStatus` 在播放/暂停/焦点变化时同步；`stopPiP` 幂等；不要自行创建悬浮窗；不要伪造 PiP 控件。
- **最新特性**: 6.0 起 PiP 支持 2in1；6.1 起 `stateChange.reason` 有语义；API22 `handleId`/圆角吸附/activeStatusChange；API23 `isPiPActive`；API26 与其他悬浮窗冲突 1300034；TV 始终不支持；HDS 不参与系统 PiP。
- **动效 / 视觉 / 触觉**: 系统 PiP 转场（进入/退出）由系统负责；应用内 PiP 按钮 150 ms 颜色/缩放过渡；点击轻触觉；PiP 面板系统控件；不做自定义模糊/光效；小窗圆角/阴影系统默认，`cornerAdsorptionEnabled` 默认 true。
- **失败 / 降级**: 801/不支持 → 隐藏入口；设置开关关闭 → 引导“设置 > 系统 > 多窗口 > 画中画”；1300012 → 状态异常，回全屏；1300013 → 重试一次；1300015 → 忽略重复；1300034 → 关闭其他悬浮窗/提示冲突；Surface 黑屏 → C-10/停止 PiP；投屏中 → 禁止 PiP；错误后回全屏，播放不中断。
- **性能预算**: 点击到小窗出现 <300 ms（目标）；首帧 <100 ms；不新增解码器；CPU 与全屏同量级；内存 +≤16 MB；拖动 60 fps。
- **测试与验收**: E：API/状态机/按钮置灰/错误码分支；D：phone/tablet/2in1、TV 无入口、播放/暂停/上下首/快进、拖动、关闭、回全屏、旋转/折叠、投屏冲突、DRM；阈值：无黑屏、无重复窗口、状态一致。D 未验收。
- **风险 / Spike**: XComponent 模式与 Navigation 页面缓存的实际恢复；`handleId` 版本门控；PiP 与 AVPlayer Surface 的绑定；DRM/安全 Surface 是否允许 PiP；不同 OEM 的 PiP 设置开关；TV 误报 `isPiPEnabled` 的可能。

### C-10 PiP SurfaceLease pin/恢复

- **优先级 / 里程碑**: P0 · M1-C/M1.5
- **验收等级**: D（真实 Surface/PiP 主级）；E（lease/pin/epoch 单元、状态机/错误码为子能力，D 未验收）
- **用户行为**: 进入 PiP 后画面连续、无黑屏/绿屏/残帧；PiP 中旋转/折叠/回全屏画面恢复；退出 PiP 后全屏画面不重建解码器、进度不跳；长时间 PiP 无 Surface 泄漏。
- **实现方案**: SurfaceLease（K-04/K-13）。PiP 使用当前页 XComponent 的 lease；`startPiP` 前 `lease.pin('pip')`，`STOPPED/ERROR` 后 `unpin`；PiP 活跃期间任何页面隐藏/路由变化都不得 release；`updateContentNode` @18 仅在节点确实重建时使用；AVPlayer 保持同一 `surfaceId`，不要在 PiP 中切到新 Surface；回全屏时复用同一 lease，若 XComponent 已重建则 acquire 新 lease + 更新 `AVPlayer.surfaceId` + 丢弃旧 epoch 回调；投屏进入时 release，回滚时重新 acquire。
- **HarmonyOS API**: `XComponentController.getXComponentSurfaceId()` @9；`AVPlayer.surfaceId` @9（initialized 首次；prepared/playing/paused/completed/stopped 可更新）；`PiPWindow.create(config, contentNode)` @12、`updateContentNode` @18；`PiPState` @11；`stateChange` reason @6.1；`on('activeStatusChange')` @22；无权限；错误 401/1300014。内部 SurfaceLease API 不是系统 API，属于项目设计。
- **最佳实践**: lease 必须带 epoch；渲染者只持 lease 不持裸 surfaceId；pin 计数成对；PiP 活跃时禁止 release；页面销毁前先确认 PiP 状态；不要在 PiP 中重建 AVPlayer；Surface 丢失先 flush/清残帧再重建；回全屏后重新上报 videoSize；测试 100 次进出；避免多渲染者共享同一 Surface。
- **最新特性**: `updateContentNode` @18 支持 typeNode 内容替换；`activeStatusChange` @22 可感知 PiP 被收进侧边栏；6.1 reason 可区分用户恢复/删除；API26 冲突错误；HDS N/A。
- **动效 / 视觉 / 触觉**: 无应用内动画；目标是 PiP 进出无黑帧；允许系统转场；不做自定义 Surface 淡入淡出（可能与系统冲突）；触觉 N/A。
- **失败 / 降级**: Surface 丢失 → K-13 重建；PiP 黑屏 → 停止 PiP、重建 Surface、回全屏；epoch 不匹配 → 丢弃回调；XComponent 被销毁 → stopPiP + 重建页面；DRM Surface 受限 → 禁用 PiP；投屏回滚 → 重新 acquire。
- **性能预算**: Surface 切换/PiP 进出 <100 ms（目标）；无额外解码；无内存增长；100 次进出无泄漏；GPU 不因重复 Surface 上升。
- **测试与验收**: E：lease acquire/release/pin/epoch/lost 单元；D：PiP 进出 100 次、旋转、折叠、分屏、后台、投屏回滚、DRM；阈值：无黑屏、无残帧、无泄漏、进度准确。D 未验收。
- **风险 / Spike**: AVPlayer 在 PiP 期间 Surface 归属；XComponent 销毁与 Navigation 缓存；`updateContentNode` 的实际效果；DRM/安全 Surface；PiP 与多窗口/悬浮窗冲突。

### C-11 息屏音频播放

- **优先级 / 里程碑**: P0 · M1-C/M1.5
- **验收等级**: D
- **用户行为**: 锁屏/息屏后音频继续；通知/锁屏可暂停/继续/seek；视频在 PiP 中继续，未开 PiP 时按策略暂停或仅音频；亮屏回前台画面/进度恢复；睡眠定时到点暂停。
- **实现方案**: C-01 + C-08 + A-04/A-13。音频源（纯音频或用户开启“视频后台音频”）使用 AVSession + AUDIO_PLAYBACK 连续任务；视频 session API24+ `setBackgroundPlayMode(ENABLE_BACKGROUND_PLAY)`。息屏用 `display.Display.state`/`display.on('change')` 感知（`'change'` 是否覆盖息屏/Always-On 待验证，辅以 WindowStage HIDDEN/PAUSED）；音频继续，视频若 PiP 活跃保持 PiP Surface，否则暂停视频解码（避免息屏继续解码耗电，具体行为真机验证）。Engine B/C 由 OHAudio 继续输出，Native AVSession 更新状态。亮屏回前台重新 acquire Surface/恢复 PiP，seek 到当前进度。
- **HarmonyOS API**: `AVSession.setBackgroundPlayMode` @24、`BackgroundPlayMode.ENABLE_BACKGROUND_PLAY/DISABLE_BACKGROUND_PLAY` @24；C-08 连续任务；`display.DisplayState.STATE_OFF/ON` @7、`display.getDefaultDisplaySync().state` @7、`display.on('change')` @7；`window.setWindowKeepScreenOn` @9（保持亮屏，P-17 反向）；`AVPlayer` 暂停/恢复；`AVSession` 状态；无权限（播放）；错误同 C-01/C-08。
- **最佳实践**: 纯音频优先保证；视频息屏不要盲目保留视频解码；API20-23 视频后台按系统策略，先测试再承诺；锁屏隐私隐藏标题/封面；连续任务与 AVSession 通知只留一个；息屏时降低 UI 刷新/停止动画；睡眠定时用单调时钟并在后台任务存活时生效；亮屏恢复不要重复 seek/重建会话。
- **最新特性**: API24 视频后台播放开关；API20+ 通知行为；API26 新会话字段；API20 设备无 `setBackgroundPlayMode`，必须门控；HDS N/A。
- **动效 / 视觉 / 触觉**: N/A（息屏/锁屏系统 UI）；亮屏恢复不做花哨动画；触觉 N/A。
- **失败 / 降级**: 后台播放未开启 → 暂停并提示；任务被取消 → 暂停保存；息屏视频解码被系统停 → 仅音频或暂停；亮屏 Surface 丢失 → K-13；定时失败 → 到点暂停不依赖 UI 计时器；不阻断音频。
- **性能预算**: 息屏音频 CPU <10%（目标）；8 h 待机+音频电量可测；无视频解码目标；内存稳定；无唤醒风暴。
- **测试与验收**: E：状态/API 门控/定时逻辑；D：音频/视频、锁屏/息屏 30 min/8 h、PiP、焦点、定时、亮屏恢复、低电量；阈值：不断音、恢复正确、功耗可接受。D 未验收。
- **风险 / Spike**: 视频息屏策略不透明；API24 以下视频后台行为；连续任务是否允许“仅音频”；息屏后 AVPlayer 是否继续视频解码；睡眠定时在后台的可靠性；OLED 息屏/Always-On 差异。

### C-12 投屏代理安全

- **优先级 / 里程碑**: P1 · M2
- **验收等级**: D
- **用户行为**: 投屏期间只有目标设备能通过随机地址拉流；投屏结束地址立即失效；不会把 SMB/WebDAV 密码、Cookie、token 暴露给远端；同网段扫描无法列目录/穿越路径；异常请求被拒绝。
- **实现方案**: C-05 代理的安全子集。绑定当前 LAN IP（不绑 0.0.0.0）；每次 cast 生成 128-bit 随机 token（base64url），URL 只含 token + 不透明 assetId + sanitized name（`/s/<token>/<assetId>/<sanitized-name>`）；内存 allowlist 映射到已授权源，不接受远端传入路径/URL；**TTL 硬上限 2 h、会话空闲 90s**；只允许 GET/HEAD；Range 解析严格（start/end/长度上限）；路径规范化，拒绝 `..`、编码穿越、NUL、超长；**每 token 4、全局活动 4、socket 硬顶 16（含 draining）**（常量以 93 F-01/F-02/F-03/F-08 为唯一源；G-T10 OPEN，见 `docs/GATES.md`）；上游只允许用户已添加的来源，SMB 只用 libsmb2、HTTP/WebDAV 用 libcurl，禁止任意 URL/重定向到内网（SSRF）；剥离 Authorization/Cookie/自定义鉴权 header；日志 `%{private}`；结束/退出/崩溃恢复时停服；可选 TLS（自签证书可能不被远端信任，默认 HTTP + token + TTL）。
- **HarmonyOS API**: `TCPSocketServer` @10（`listen` 权限 `ohos.permission.INTERNET` @9；错误 2303198/2303199/2303111/2303109/2300002）；`UDPSocket` @7（若 SSDP）；`@ohos.net.connection.getDefaultNet/getConnectionProperties` @8（取 `linkAddresses`/LAN IP，需 `ohos.permission.GET_NETWORK_INFO` system_grant normal @8；具体可用字段/权限待验证）；`@ohos.net.networkSecurity` 用于 TLS/cleartext 策略；`fileIo`/`fs` 读取已授权文件；Native libcurl 仅访问用户已授权上游；无额外权限；日志用 HiTrace/HiAppEvent 的隐私参数。错误码以代理自定义 HTTP 状态为主（400/401/403/404/405/416/429/503）。
- **最佳实践**: token 不进日志、不进 Referer、不写磁盘；每 cast 轮换；只绑定 LAN；路径不可枚举；Range 限制单块 ≤8 MB；总连接 ≤16、并发 ≤4、会话空闲 90 s（连接读超时 30 s 为实现常量，不改变会话 TTL）；请求头/URI 长度上限；拒绝 HTTP/1.0 keep-alive 滥用；不缓存整个文件；上游 TLS 校验；不转发远端任意 header；不绕过 DRM；崩溃后端口不残留（SO_REUSEADDR 谨慎）；默认关闭，仅投屏时开启。
- **最新特性**: C-05 的 API26 ExtraKey/DLNA metadata 会扩大代理暴露面，需同样 token 化；API20 无新安全 API；HDS N/A。
- **动效 / 视觉 / 触觉**: N/A（无 UI）；设置页可显示“投屏代理已开启”小状态；不做动画；触觉 N/A。
- **失败 / 降级**: 端口占用 → 随机端口重试；绑定失败 → 禁止投屏；token 过期 → 403，回滚；异常请求 → 立即关闭连接并计数；上游不可达 → 502，回滚；网络切换 → 停服；不因安全失败降级为无 token 直投。
- **性能预算**: 吞吐 ≥20 MB/s LAN 目标；CPU 5%/8%/12%（93 F-08）；内存 32/48 MB；每 token 4、全局活动 4、socket 硬顶 16（93 F-03）；P99 首字节 <200 ms（LAN，目标）；无文件句柄泄漏。
- **测试与验收**: E：token/TTL/路径穿越/Range 边界/方法白名单/并发/停服单元；D：同网段扫描、端口扫描、恶意 Range、超大请求、断网、崩溃恢复、凭据泄漏检查；阈值：无目录/凭据泄漏、异常全部拒绝、结束即停。D 未验收。
- **风险 / Spike**: HLS 分片 token 作用域；DLNA 无认证；Cast+ 拉流 IP 不可预知导致 IP allowlist 不可行；TLS 自签兼容；代理与后台任务生命周期；Android/iOS 投屏接收端差异（若未来）。

### C-13 外接显示/HDMI

- **优先级 / 里程碑**: P1 · M2
- **验收等级**: C（设备能力依赖）；D（真机/外设）
- **用户行为**: 2in1/平板接 HDMI/DP 显示器后，视频可在扩展屏/镜像屏播放；窗口拖到外屏后画面/音频跟随；拔插不崩溃；HDMI 音频走外接设备；不支持设备时自然回退本机。
- **实现方案**: 不自行创建系统悬浮窗；依赖系统镜像/扩展显示。应用监听 `display.on('add'/'remove'/'change')`、`window.on('displayIdChange')`，在窗口移到外屏时重排 UI/重新获取 Surface 尺寸；音频由系统路由到 `DeviceType.HDMI`/`DISPLAY_PORT`，用 `AudioRoutingManager.on('deviceChange')` 只观察不强制；若产品要“应用内扩展屏”，需评估 `window.createWindow({displayId})` 的权限/设备限制（`SYSTEM_FLOAT_WINDOW` 为 system_basic，不作为普通应用方案）。投屏扩展屏可评估 `AVSession.getAllCastDisplays` @12/CastDisplayInfo，但属不同能力。
- **HarmonyOS API**: `display.on('add'|'remove'|'change')` @7、`display.getAllDisplays` @7、`display.getDisplayByIdSync` @12、`Display.state/refreshRate` @7；`window.on('displayIdChange')` @14、`window.getGlobalWindowMode` @20、`window.getWindowStatus` @12；`AudioRoutingManager.on('deviceChange')` @9、`DeviceType.HDMI=27` @19、`DISPLAY_PORT=23` @12；`AVSession.getAllCastDisplays` @12（可选）；无权限（观察）；`createWindow` 系统窗口需 `SYSTEM_FLOAT_WINDOW`（不申请）；错误 1400003/1300002/801。
- **最佳实践**: 以系统显示模式为准，不假设“插 HDMI 就是扩展”；窗口移动后重新读取 `windowRect/drawableRect` 和安全区；Surface 不重建，只更新尺寸/内容；音频路由由系统处理，不在应用内 `setDeviceActive`；HDMI 拔插先暂停/静音再恢复；HDR/刷新率按显示能力降级；DRM/安全路径可能禁止外屏，需测试；不承诺 4K60/HDR 外接。
- **最新特性**: API19 HDMI 音频设备类型；API20 全局窗口模式；API22 occlusion；API26 新显示属性；API20 设备旧字段；HDS N/A。
- **动效 / 视觉 / 触觉**: 系统显示切换动画；应用内仅布局重排 0-150 ms；不做跨屏飞入；触觉 N/A。
- **失败 / 降级**: 无外屏 → 本机；拔插 → 暂停/重建 Surface/恢复；音频路由失败 → 扬声器；窗口异常 → 回主屏；DRM 禁止 → 黑屏/提示；不崩溃。
- **性能预算**: 4K60 外接目标（未验收）；无额外拷贝；GPU/CPU 与单屏同量级；音频延迟可测；内存稳定。
- **测试与验收**: C/D：2in1/平板 + HDMI/DP 显示器、TV、扩展/镜像、热插拔、分辨率/刷新率、HDR、音频、DRM；阈值：画面/音频跟随、无崩溃、回退正确。D 未验收。
- **风险 / Spike**: 普通应用创建外屏窗口的权限/能力；HDMI 音频路由的 OEM 差异；HDR/DRM 外接限制；外接屏与 PiP/投屏冲突；无真机/外设。

### C-14 跨设备续播/handoff

- **优先级 / 里程碑**: P2 · M3
- **验收等级**: C（设备/账号/网络依赖）
- **用户行为**: 在 A 设备播放到某位置，可在 B 设备继续；不承诺无缝迁移；用户明确触发；不传输 DRM 密钥/密码；失败留在本机。
- **实现方案**: 不承诺“播放器运行时无缝 handoff”。M3 可做应用级续播：`UIAbility.onContinue` 保存 `{assetId, position, queueIndex, speed, subtitleTrack}`，目标 `onWindowStageRestore` 读取并用本地可访问的同一来源重新打开；本地文件需先通过局域网代理/文件传输可达，不能只传路径。设备发现可用 `@ohos.distributedDeviceManager` @10 或 `continuationManager` @9（需 `DISTRIBUTED_DATASYNC`）；不传凭据/DRM；同账号/可信设备/同版本；用户确认。跨设备真正媒体迁移无公开 API，必须 Spike。
- **HarmonyOS API**: `UIAbility.onContinue` @9（异步 @12）、`onWindowStageRestore` @9；`module.json5` `continuable:true`、`continueType/continueBundleName`；`@ohos.continuation.continuationManager` @9 + `DISTRIBUTED_DATASYNC`（user_grant, normal, @7）；`@ohos.distributedDeviceManager` @10；`Want`/URI；无专门 AVSession handoff API；错误按 continuation 返回。
- **最佳实践**: 只传最小状态；不传密码/Cookie/DRM key；位置用毫秒；目标重新解析来源；本地文件先确认可达；同版本校验；用户确认；失败回本机；不做后台静默迁移；隐私锁下不显示标题；M3 前不进入承诺。
- **最新特性**: API12 异步 onContinue；API20/26 设备协同能力演进；API26 仍无公开“媒体会话迁移”API；HDS N/A。
- **动效 / 视觉 / 触觉**: 系统接续 UI；应用内可显示“正在接续”进度；失败 toast；触觉 N/A。
- **失败 / 降级**: 目标无法解析源 → 留在本机；版本不匹配 → MISMATCH；网络/账号不满足 → 提示；DRM → 拒绝；本地文件不可达 → 提示用局域网分享；不自动重试循环。
- **性能预算**: 接续状态传输 <2 s（目标）；payload <4 KB；不传媒体本体；内存稳定。
- **测试与验收**: C：两台同账号设备、本地/HTTP 源、DRM、断网、版本不一致；阈值：位置准确、无凭据泄漏、失败可回。C/D 未验收。
- **风险 / Spike**: 无公开媒体 handoff；账号/隐私；本地文件传输；DRM；设备协同 API 权限；M3 成本高，建议只做“手动续播码/局域网”而非系统接续。

### C-15 DLNA server

- **优先级 / 里程碑**: P2 · M3
- **验收等级**: D
- **用户行为**: 局域网电视/音箱可浏览手机媒体库并播放；默认关闭；用户显式开启；只读；关闭后立即不可访问；不暴露隐私目录/凭据。
- **实现方案**: 不依赖系统 DLNA server API（无公开 API）。M3 最小实现：SSDP 广播 + 最小 HTTP/1.1 服务器 + ContentDirectory/AVTransport 只读；`TCPSocketServer` @10 + `UDPSocket` @7；媒体库只读、路径 allowlist、Range、XML 转义；不做写入/删除/上传。若成本过高，建议直接砍掉，保留 C-07（投到 DLNA 渲染器）即可。
- **HarmonyOS API**: `TCPSocketServer` @10、`UDPSocket` @7；`ohos.permission.INTERNET` @9；`fileIo`/`fs` 读取已授权媒体；XML 解析禁用外部实体（若解析客户端 XML），不反射 LOCATION；错误 2303xxx；无系统 DLNA API。
- **最佳实践**: 默认关闭；绑定 LAN IP；随机端口；SSDP 限速/去重；只读；路径规范化；无目录遍历；无凭据；不暴露隐藏/隐私目录；Range/Content-Type；连接/并发限制；关闭时停服；日志脱敏；不与 C-05 代理共用端口/数据。
- **最新特性**: API26 无系统 DLNA server 新 API；HDS N/A；若系统后续提供，优先系统能力。
- **动效 / 视觉 / 触觉**: 设置页开关 + 说明；无动画；触觉 N/A。
- **失败 / 降级**: 端口冲突 → 随机重试；SSDP 被网络隔离 → 提示；客户端不兼容 → 不承诺；关闭 → 立即断开；无可用实现 → 砍功能。
- **性能预算**: 1080p 20 Mbps、4 客户端、CPU <15%、内存 <32 MB；SSDP ≤1 包/s；无文件句柄泄漏。
- **测试与验收**: D：DLNA TV/PC 浏览/播放/seek/关闭；安全扫描；隐私目录；阈值：只读、无泄漏、关闭即断。D 未验收。
- **风险 / Spike**: 无系统 API、实现成本高、SSDP 放大/XXE/路径穿越、无认证、M3 优先级低；建议砍或延后。

### C-16 远程控制/网页遥控

- **优先级 / 里程碑**: P2 · M3
- **验收等级**: D
- **用户行为**: 同一局域网内用手机/电脑打开网页遥控播放器；扫码/配对码连接；可播放/暂停/seek/选集；不允许任意文件浏览/执行；关闭即失效。
- **实现方案**: 最小 WebSocket/HTTP 服务：`webSocket.createWebSocketServer()` @19，但 SDK 注释写明 API23 前仅 TV 可用，phone/tablet/2in1 必须 API23+；API20-22 回退 `TCPSocketServer` @10 自定义 HTTP/WS 握手或轮询。配对：6 位一次性码 + TTL 60 s + 128-bit token；绑定 LAN IP；只服务静态遥控页 + JSON 命令白名单；命令复用 PlaybackController；不暴露文件系统/任意 URL；Origin/来源校验、速率限制、连接数限制；关闭页面/进程即停服。
- **HarmonyOS API**: `@ohos.net.webSocket.createWebSocketServer` @19（全设备 @23）、`WebSocketServerConfig`、`start/stop/on('connect'|'message'|'close'|'error')`；`TCPSocketServer` @10；`ohos.permission.INTERNET` @9；错误 201/2302002/2302004/2302005/2302007(@24)/2302999；无其他权限。
- **最佳实践**: 默认关闭；只 LAN；配对码一次性；token 不写日志；命令白名单（play/pause/seek/next/prev/volume? 不含文件操作）；不做远程 URL 打开；速率限制；连接数 ≤4；关闭即停；页面无敏感信息；不依赖公网。
- **最新特性**: 全设备 WebSocketServer @23；API20-22 回退 TCP；API26 新字段；HDS N/A。
- **动效 / 视觉 / 触觉**: 网页端简约 UI；应用内显示配对码/连接状态；无复杂动画；触觉 N/A。
- **失败 / 降级**: 服务不支持 → TCP 回退；端口占用 → 随机；配对失败 → 重新生成；网络隔离 → 提示同网段；连接异常 → 断开；不影响本地播放。
- **性能预算**: 命令往返 <200 ms（LAN 目标）；4 连接；CPU <5%；内存 <16 MB。
- **测试与验收**: E：配对/命令白名单/状态映射/停服；D：phone/tablet/2in1 + PC 浏览器、配对、断网、并发、安全扫描；阈值：只能控制、无数据泄漏、关闭即失效。D 未验收。
- **风险 / Spike**: WebSocketServer 设备门控；自签 TLS/明文；CSRF/Origin；配对码暴力；M3 优先级；建议只做局域网只读遥控。

---

## 3. 跨域协同条目

> 这些 ID 的主文档分别是 04（A-04/A-05/A-13）与 10（C-17/C-18）。本节只写与投屏/后台/PiP 相关的实现约束与接口，完整音频/布局细节以主文档为准。

### A-04 音频焦点/中断状态机

- **优先级 / 里程碑**: P0 · M1-C/M1.5
- **验收等级**: E（状态机）；D（来电/其他应用/耳机/后台）
- **用户行为**: 来电/微信语音/其他播放器/闹钟打断时，本应用按策略暂停或降低音量；打断结束后只有“非用户暂停”才恢复；用户手动暂停后不得自动响。
- **实现方案**: Engine A：`AVPlayer.audioInterruptMode`（默认 SHARE_MODE；需要独立焦点才 INDEPENDENT_MODE），订阅 `on('audioInterrupt')`；状态机 `PLAYING → PAUSED_BY_FOCUS → PLAYING`、`PLAYING → DUCKED → PLAYING`、`PLAYING → STOPPED_BY_FOCUS`；记录 `userPaused`。Engine B/C：OHAudio renderer 注册 `OH_AudioRenderer_OnInterruptCallback` 或 AudioSessionManager @20，自建同一状态机。AVSession 状态同步；同一时刻只有一个活动引擎/音频会话。
- **HarmonyOS API**: `media.AVPlayer.audioInterruptMode` @9（首次 play 前设置才生效）、`on('audioInterrupt')` @9；`audio.InterruptMode` @9、`InterruptEvent{eventType,forceType,hintType}` @9、`InterruptType.BEGIN/END` @7、`InterruptForceType.FORCE/SHARE` @9、`InterruptHint.NONE/RESUME/PAUSE/STOP/DUCK/UNDUCK` @7-8、`MUTE/UNMUTE` @20；Native `OH_AudioRenderer_OnInterruptCallback` @20（通过 `OH_AudioStreamBuilder_SetRendererInterruptCallback` 注册）；旧路径 `OH_AudioRenderer_Callbacks.OH_AudioRenderer_OnInterruptEvent` @10（@20 deprecated）；`OH_AudioInterrupt_ForceType/Hint/Mode`；`AudioSessionManager` @20（scene=MEDIA，activate/deactivate，状态回调）。无权限。无错误码（事件驱动）。
- **最佳实践**: FORCE 表示系统已执行暂停/duck，应用只更新状态，不要重复 pause；SHARE 由应用决策；DUCK 用 20 ms ramp 降/恢复音量；用户暂停优先；来电结束后不自动恢复除非明确 RESUME；后台/PiP/投屏命令统一走同一状态机；Native 与 AVPlayer 不能同时持焦点。
- **最新特性**: MUTE/UNMUTE @20；AudioSessionManager @20；API24 后台播放模式；API20 设备无新 hint 时按旧枚举处理；HDS N/A。
- **动效 / 视觉 / 触觉**: 可选 1.2 s toast“已暂停/继续”；duck 不显示 HUD；触觉 N/A。
- **失败 / 降级**: 永久失去焦点 → 暂停并保存；RESUME 但用户已手动暂停 → 不恢复；事件丢失 → 回前台查询焦点/状态；Native 回调异常 → 静音保画面；不循环抢焦点。
- **性能预算**: 回调 <5 ms；音量 ramp 20 ms；无爆音/卡顿；无额外线程。
- **测试与验收**: E：事件组合/状态机/幂等；D：来电、微信语音、闹钟、其他播放器、耳机拔插、蓝牙、后台/PiP；阈值：状态正确、无自动响、无爆音。D 未验收。
- **风险 / Spike**: AVPlayer 在 FORCE pause 后是否还发 stateChange；AudioSession 与 AVPlayer 内部策略冲突；不同 OEM 的 hint 组合；与 C-08/C-11 的交互。

### A-05 耳机/蓝牙/路由变化

- **优先级 / 里程碑**: P0 · M1-C/M1.5
- **验收等级**: D
- **用户行为**: 拔出耳机暂停，不突然外放；蓝牙断开/切换不爆音；HDMI/DP 插拔音频跟随；路由变化后进度/焦点不丢。
- **实现方案**: AVSession 的 `on('outputDeviceChange')` 为主；Engine B/C 用 `AudioRoutingManager.on('deviceChange', DeviceFlag.OUTPUT_DEVICES, cb)`；拔出/断开 → pause + 保留位置；蓝牙重连 → 不自动播放；路由由系统选择，不使用 `setDeviceActive` 强制；HDMI/DP 走系统路由（C-13）。
- **HarmonyOS API**: `AVSession.on('outputDeviceChange')` @10、`ConnectionState` @10、`DeviceInfo/DeviceType` @10；`AudioRoutingManager.on('deviceChange')` @9、`getPreferredOutputDeviceForRendererInfoSync` @10、`DeviceType.BLUETOOTH_A2DP=8/WIRED_HEADSET=3/USB_HEADSET=22/DISPLAY_PORT=23(@12)/REMOTE_CAST=24(@12)/HDMI=27(@19)`；无权限；错误 6600101/6600102。
- **最佳实践**: 拔出先 pause 再提示；不要自动切扬声器；记住用户播放意图；蓝牙重连只更新路由，不自动 play；HDMI 拔插先静音；音量按设备记忆（A-06）；测试 A2DP/LE Audio/USB-C/HDMI。
- **最新特性**: HDMI @19、REMOTE_CAST @12、API26 新 DeviceType；API20 旧类型；HDS N/A。
- **动效 / 视觉 / 触觉**: toast“耳机已断开，已暂停”；触觉 N/A。
- **失败 / 降级**: 未收到事件 → 回前台 `getOutputDevice()` 轮询；路由失败 → 保持暂停；重复 pause → 去抖；不强行外放。
- **性能预算**: 事件 <10 ms；无爆音；无额外线程；内存稳定。
- **测试与验收**: E：事件/去抖/状态；D：有线/蓝牙/LE Audio/USB-C/HDMI、100 次拔插、来电、后台；阈值：不突然外放、状态准确。D 未验收。
- **风险 / Spike**: 系统已自动暂停导致重复；OEM 事件顺序；LE Audio 延迟；HDMI/DP 识别；与 A-04 焦点叠加。

### A-13 后台/息屏音频播放

- **优先级 / 里程碑**: P0 · M1-C/M1.5
- **验收等级**: D
- **用户行为**: Home/锁屏/息屏后音频继续；通知/锁屏可控；回前台画面/进度恢复；系统回收不假装播放。
- **实现方案**: 与 C-11 同一条路径：AVSession + AUDIO_PLAYBACK 连续任务 + 真实音频；Engine A AVPlayer，Engine B/C OHAudio；视频后台先 `setBackgroundPlayMode` @24；息屏降低 UI/视频解码；焦点按 A-04；定时 P-16。
- **HarmonyOS API**: C-01/C-08/C-11 全部；AVPlayer/OHAudio；`setBackgroundPlayMode` @24；`KEEP_BACKGROUND_RUNNING`；错误同 C-08。
- **最佳实践**: AVSession 先于任务；任务只覆盖真实播放；停止即停任务；后台不保留视频 Surface（除 PiP）；进度 1 Hz；通知/锁屏隐私；不滥用保活。
- **最新特性**: API20/21/24 差异；API26 新字段；HDS N/A。
- **动效 / 视觉 / 触觉**: N/A。
- **失败 / 降级**: 任务失败 → 前台；session 失败 → 前台；焦点丢失 → 暂停；系统回收 → 保存；亮屏重建 Surface；不阻断前台。
- **性能预算**: 30 min 不断音；8 h 电量可测；CPU/内存目标同 C-08/C-11。
- **测试与验收**: E：API/状态；D：30 min/8 h、通知、锁屏、耳机、焦点、回收；阈值：不断音、进度准。D 未验收。
- **风险 / Spike**: 与 C-08/C-11 重复；视频后台策略；Native 音频；OEM 回收。

### C-17 多窗口基础

- **优先级 / 里程碑**: P0 · M1-C/M1.5
- **验收等级**: D
- **用户行为**: 分屏/悬浮/调整窗口大小/折叠/旋转后视频继续；不重启播放、不重新缓冲、不丢 Surface；窗口变成小尺寸时 UI 自适应；进入后台再回来进度正确。
- **实现方案**: ArkTS + WindowKit/DisplayKit。`UIAbility.onWindowStageCreate` 注册 `windowStage.on('windowStageEvent')`；用 `WindowStageEventType` 区分 ACTIVE/INACTIVE/RESUMED/PAUSED/HIDDEN；`window.on('windowSizeChange')` + `getWindowStatus()` + `display.on('foldStatusChange')` 驱动布局；`INACTIVE/PAUSED` 不释放播放器/Session/Surface；只有 HIDDEN + 后台策略决定暂停/降载；Surface 丢失走 K-13；折叠/旋转只重排，不重建 XComponent；多窗口下保持单 AVSession。
- **HarmonyOS API**: `WindowStage.on('windowStageEvent')` @9、`WindowStageEventType` @9/11；`window.on('windowSizeChange')` @7、`window.on('windowStatusChange')` @11、`window.getWindowStatus()` @12、`WindowStatusType` @11；`window.on('displayIdChange')` @14；`display.on('foldStatusChange')` @10、`getFoldStatus` @10、`isFoldable` @10；`getGlobalWindowMode` @20；`module.json5 supportWindowMode:["fullscreen","split","floating"]`；无权限；错误 1300002/1300005/1400003。
- **最佳实践**: 不把 PAUSED 当退出；不重建 XComponent/Surface；窗口尺寸变化只更新布局与视频比例；用断点而非设备名；折叠半开时避免控件被铰链遮挡；分屏比例极端时切换 mini 布局；保持 AVSession 与焦点；恢复后核对进度；测试 100 次 resize。
- **最新特性**: API20 WindowStage lifecycle/global window mode；API22 occlusion；API26 新窗口属性；API20 设备旧字段；HDS 不参与布局。
- **动效 / 视觉 / 触觉**: 系统窗口动画；内容重排 0-150 ms；不做自定义转场；触觉 N/A。
- **失败 / 降级**: Surface 丢失 → K-13；窗口销毁 → 释放资源；折叠 → 重新布局；PiP/悬浮冲突 → 提示；不崩溃/不黑屏。
- **性能预算**: resize 60 fps；不重新解码；首帧恢复 <300 ms；内存稳定；无 ANR。
- **测试与验收**: E：布局/状态机/Surface 单元；D：分屏/悬浮/折叠/旋转/拖拽 100 次、后台恢复；阈值：不断播、不黑屏、进度准确。D 未验收。
- **风险 / Spike**: AVPlayer Surface 在窗口变化时的行为；单 Session 与多窗口；折叠/铰链安全区；OEM 窗口策略；无真机。

### C-18 多窗口/折叠高级

- **优先级 / 里程碑**: P1 · M2
- **验收等级**: D
- **用户行为**: 可把媒体项拖到另一窗口/实例；多实例状态恢复；不出现两条同源音频/两个播控卡片；关闭一个实例不影响另一个。
- **实现方案**: v1 单实例；C-18 仅 P1 Spike。拖拽用 ArkUI 拖拽 + `unifiedDataChannel`/纯文本传 assetId，不传文件/凭据；新窗口用 `startAbility`/`window.createWindow` 评估；第二实例若无法获得 AVSession（单 Ability 一 Session），则只读/不自动播放；状态恢复用 `onNewWant`/`onWindowStageRestore`；PiP/投屏与多实例互斥；不承诺跨实例无缝。
- **HarmonyOS API**: `window.createWindow` @9、`startAbility` @9、`window.setSupportedWindowModes` @15（WindowStage）/@26（Window）、`window.on('displayIdChange')` @14、ArkUI `onDragStart`/UDMF（`@ohos.data.unifiedDataChannel` @10，具体拖拽 API 以 10 域为准）、`UIAbility.onNewWant` @9、`onWindowStageRestore` @9；无新增权限；错误 1300001/1300004/1300008。
- **最佳实践**: 单实例优先；多实例必须明确主实例；第二实例只读；拖拽只传 assetId；不复制播放器/音频；用户显式确认；关闭清理 Surface/Session；不承诺多实例同时播放。
- **最新特性**: API20 全局窗口模式；API26 新窗口能力；HDS N/A。
- **动效 / 视觉 / 触觉**: 系统拖拽阴影；应用内目标高亮 150 ms；触觉轻；不做跨窗口飞行动画。
- **失败 / 降级**: 第二实例无 session → 只读；拖拽不支持 → 菜单选择；窗口创建失败 → 留在原窗口；状态恢复失败 → 首页；无重复音频。
- **性能预算**: 拖拽 60 fps；不重复解码；内存 +≤32 MB/实例；无 ANR。
- **测试与验收**: D：双实例/双窗口、拖拽、关闭、恢复、PiP/投屏冲突；阈值：无重复音频、状态正确。D 未验收。
- **风险 / Spike**: 单 Session 与多实例冲突；窗口权限；拖拽数据安全；M2 范围；建议 v1 不做。

### 3.1 依赖但不展开的 ID（主文档负责）

| ID | 名称 | 主文档 | 本域约束 |
|---|---|---|---|
| K-04 | SurfaceLease/SurfacePool | 01 | PiP pin、cast 不本地渲染、后台释放策略；C-10 直接依赖 |
| K-13 | SurfaceLoss/Flush/旋转恢复 | 01 | PiP/投屏回滚/多窗口/息屏恢复统一走 K-13 |
| P-16 | 睡眠定时 | 06 | 到点暂停必须与 C-08/C-11 的后台任务共存；定时器不能依赖 UI 存活 |
| P-17 | 保持亮屏 | 06 | 与 C-11 息屏音频互斥；由窗口 `setWindowKeepScreenOn` 控制 |
| G-17 | 字幕/音轨/倍速/投屏/PiP 入口 | 06 | 入口层级、不可用置灰、无障碍；投屏/PiP 状态回显 |
| G-25 | TV 模式/布局 | 10 | TV 不显示 PiP；投屏接收端另论；M3 |
| X-03 | 隐私锁 | 11 | 锁屏/通知隐藏标题/封面；C-02/C-11 |
| X-08 | 代理安全 | 11 | C-05/C-12 的威胁模型与测试用例 |
| X-09 | DLNA XXE/SSDP | 11 | C-07/C-15；DLNA 无认证风险 |

---

## 4. 横向专题

### 4.1 安全与合规

| 面 | 要求 | 关联 ID | 证据/待验证 |
|---|---|---|---|
| 投屏代理 | 绑定 LAN IP、128-bit token、TTL、assetId allowlist、路径规范化、Range/并发限制、结束即停、凭据剥离、日志脱敏 | C-05/C-12/X-08 | 设计；无真机渗透 |
| 投屏源 | 不投 `file://`/`datashare://`/sandbox/SMB/RTSP；不绕过 DRM/防盗链；不转码盗版源 | C-05/C-12 | README 基线 |
| DLNA renderer | 系统 picker；无认证 → token/TTL；只读；不暴露目录/凭据 | C-07/X-09 | 系统行为待验证 |
| DLNA server | 默认关闭；只读；路径规范化；SSDP 限速；XML 禁止外部实体；LOCATION 校验 | C-15/X-09 | M3；建议砍 |
| 网页遥控 | 配对码+token；LAN only；命令白名单；Origin/速率/连接限制；无文件操作 | C-16 | M3 |
| 跨设备 | 不传凭据/DRM key；用户确认；同账号/可信；最小状态 | C-14/X-07 | M3；无公开媒体 handoff |
| 锁屏隐私 | 隐私锁开启时隐藏标题/封面；通知不泄露路径/URL/token | C-02/C-11/X-03 | 待真机 |
| 许可证 | 本域不引入新 GPL；若代理使用 libcurl/FFmpeg，遵守 08/12 的 LGPL/构建要求 | C-05/C-15 | 不新增依赖 |

### 4.2 性能预算（目标，未实测）

| 指标 | 目标 | 测量方法 |
|---|---|---|
| AVSession 状态更新 | ≤1 Hz；单次 IPC <2 ms | HiTrace/Profiler；自建打点 |
| 投屏首帧 | 3-8 s（设备/网络） | 真机录屏 + 时间戳 |
| 投屏本地暂停 | <100 ms | 打点 |
| 投屏回滚恢复 | <500 ms | 打点 |
| 代理吞吐 | ≥20 MB/s LAN（4K）、1080p 10 Mbps | iperf/真实片源；`hdc` 抓包 |
| 代理 CPU/内存 | 按 `PB-CAST-03` 的目标、护栏和失败线判定。[92 §3.3](92-performance.md#33-全场景预算总表目标--护栏--失败) | Profiler/SmartPerf |
| PiP 启动/首帧 | <300 ms / <100 ms | 录屏/打点 |
| PiP 进出 100 次 | 无 Surface 泄漏、无内存增长 | `hidumper`/Profiler |
| 后台音频 | 30 min 不断音；8 h 电量可测；CPU 前台 30-60% | 真机功耗仪/日志 |
| 多窗口 resize | 60 fps；不重新解码 | Profiler/帧率 |
| 代理/遥控连接 | 4 并发；无句柄泄漏 | 压测/`hidumper` |
| 通知/锁屏 | 无重复卡片；更新 ≤1 Hz | 真机 |

### 4.3 测试矩阵（E/D/C）

| 维度 | 用例 | 等级 |
|---|---|---|
| 模拟器 E | AVSession API/状态映射；投屏状态机/代理 URL/Range；PiP API 分支/按钮置灰；后台任务申请/取消回调；多窗口布局状态 | E |
| 真机 D | 播控中心/锁屏/通知/耳机/媒体键；后台 30 min/8 h；PiP phone/tablet/2in1；投屏 Cast+ TV/盒子；代理断网/设备断电；多窗口/折叠/旋转；HDMI/DP | D |
| 能力 C | DLNA 设备；DRM/HDR 投屏/PiP；跨设备续播；外接显示窗口；TV 遥控 | C |
| 片源 | MP4 H.264/AAC、HEVC 10bit HDR10、TS、HLS、WebDAV 鉴权、SMB、4K60、AC3/EAC3 | 混合 |
| 网络 | 同 LAN、2.4/5G、1% 丢包、50 ms 抖动、AP 隔离、IP 变化 | D/C |
| 设备 | phone API20/26、tablet、fold、2in1；Cast+ TV、DLNA TV/PC；无 TV PiP | D |

### 4.4 API 门控矩阵（compatibleSdkVersion 20）

| API | @since | 门控/替代 |
|---|---|---|
| `createAVSession`/metadata/state/queue/activate | 10 | 直接可用 |
| `getAVSession` | 22 | <22 用自建单例 + create |
| `AVCastPicker`/`AVCastController` | 10 | 直接可用 |
| `AVCastPickerHelper` | 14 | <14 用组件 |
| `pickerStyle/menuPosition` | 22 | <22 用默认 |
| `getSupportedDecoders/Hdr/Resolution/Speeds` | 19 | 可用 |
| `setBackgroundPlayMode` | 24 | <24 不设置；视频后台按系统默认/不承诺 |
| `setMediaCenterControlType`/`setSupportedPlaySpeeds`/`setSupportedLoopModes` | 26 | <26 不调用 |
| `ExtraKey` | 26 | <26 用字符串 key；先验证 |
| `PiPWindow` create/start/stop | 11 | 可用 |
| `handleId` | 22 | <22 只用 navigationId/栈顶 |
| `getPiPSettingSwitch` | 20 | 可用 |
| `isPiPActive` | 23 | <23 用 stateChange |
| `defaultWindowSizeType` | 19 | 可用 |
| `cornerAdsorptionEnabled`/`activeStatusChange` | 22 | <22 忽略 |
| `ContinuousTaskRequest`/`MODE_AUDIO_PLAYBACK` | 21 | <21 用旧 `BackgroundMode` |
| `BackgroundTaskSubmode` | 22 | <22 不传子类型 |
| `getAllContinuousTasks`/`continuousTaskSuspend/Active` | 20 | 可用 |
| `stopBackgroundRunning(context,id)` | 21 | <21 用 stop all |
| `webSocket.createWebSocketServer` | 19（全设备 23） | <23 用 TCP server |
| `window.on('displayIdChange')` | 14 | 可用 |
| `getGlobalWindowMode` | 20 | 可用 |
| Native `OH_AVSession` | 13 | 可用；M1 不做 |
| Native AVCastController | 23 | M1/M2 不做 |

### 4.5 产品对照与遗漏

| 产品 | 投屏 | PiP | 后台/息屏 | 锁屏/媒体键 | 字幕上屏 | 多窗口/多实例 | 备注 |
|---|---|---|---|---|---|---|---|
| OPlayer | DLNA/AirPlay 类 | 有 | 有 | 有 | 通常不 | 有限 | 功能全但广告/隐私 |
| MX Player | 投屏 | 有 | 有 | 有 | 不 | 有限 | 本地强 |
| VLC | Chromecast/DLNA | 有 | 有 | 有 | 不 | 桌面强 | 开源 |
| nPlayer | DLNA/投屏 | 有 | 有 | 有 | 不 | 有限 | iOS/Android |
| Infuse | AirPlay/DLNA | 有 | 有 | 有 | 部分 | 有限 | 海报墙强 |
| Kodi | UPnP/DLNA | 有限 | 有 | 有 | 不 | 桌面 | 媒体中心 |
| PotPlayer | DLNA/投屏 | 桌面 PiP | 有 | 有 | 不 | 桌面 | Windows |

> 上表为产品经验对照，非官方规格；仅用于检查功能遗漏，不作为 API/设备承诺依据。

结论：
- 我们的 M1 必须做到：AVSession/通知/锁屏/媒体键/后台音频/PiP/投屏入口（M2）完整；投屏字幕不上屏要明示；不承诺转码。
- 差异化：SurfaceLease + 失败回滚 + 诊断/隐私；不追求“全格式投屏/全设备 PiP”。
- 遗漏检查：睡眠定时（P-16）与后台任务交互、隐私锁下锁屏元数据、投屏中来电/耳机、投屏中折叠/多窗口、投屏代理 IP 变化、DLNA 无认证、多实例 Session 冲突——均已列入风险/ Spike。

### 4.6 自检（六类 review 的自查结果）

1. **技术准确性**: 逐 API 对照 SDK 26；本域所有 @since/权限/错误码/设备限制已核；@26/23/22/21 新 API 均标门控；不确定项标“待验证”。自查发现 1 个 P0（M2 投屏范围过大）和 3 个 P1（`requireAbilityList` 行为、video 后台默认、WebSocketServer 设备门控）。
2. **完备性**: C-01..C-16 全覆盖；C-17/C-18、A-04/A-05/A-13 以协同条目覆盖；K-04/K-13/P-16/G-17/G-25/X-03/X-08/X-09 以交叉引用覆盖。未发现本域 ID 缺失。
3. **动效/视觉**: 每条目有 N/A 或时长/曲线/触觉/降级；系统 picker/PiP 不做自定义重特效；不伪造 PiP/通知；符合“性能优先、减少动效”基线。
4. **安全/合规**: 条件通过（文档级）；代理 token/TTL/allowlist/Range/停服、DLNA 无认证、遥控白名单、锁屏隐私、凭据不落地、无新 GPL 依赖均已写入设计；未通过真机渗透/供应链/法务，C-12 仍需独立安全 review。
5. **产品**: 对照 OPlayer/MX/VLC/nPlayer/Infuse/Kodi/PotPlayer，补齐投屏/后台/PiP/媒体键/多窗口；明确“投屏字幕不上屏、不转码、不承诺 DRM/HDR 投屏”，避免过度承诺。
6. **红队抽样**: 抽取 C-05（mediaUri/代理/HLS）、C-06（回滚）、C-09（PiP 设备/错误码）、C-10（Surface pin）、C-08（API20/21 任务）、C-17（多窗口）均能给出 API、失败路径、验收方法；不能回答的点已进“待验证/Spike”。

> 本轮文档级审核已执行（技术/完备/动效/安全/产品+红队；见 `docs/REVIEWS.md`），代理常量与 SMB 上游为文档级回填；G-T1/G-T10 等门禁仍 OPEN，见 `docs/GATES.md`；真机 D 项仍未验收。

### 4.7 待验证/Spike 清单（按优先级）

| 优先级 | 问题 | 影响 | 建议验证 |
|---|---|---|---|
| P0 | 无真机，PiP/后台/多窗口未验收（投屏/HDMI 属 M2） | M1.5 受 PiP/后台/多窗口证据约束不能宣称完成；投屏/HDMI 按 M2 门禁，不阻塞 M1.5 | 建立 phone/tablet/2in1/折叠 + Cast+ TV + DLNA 设备矩阵 |
| P0 | M2 投屏 HLS/DASH/DRM/字幕范围过大 | 进度/质量风险 | M2 只承诺渐进 MP4/TS + HLS best-effort；DASH/DRM/转码/字幕另立 |
| P0 | AVPlayer + XComponent + PiP Surface 行为 | 黑屏/声音继续 | 真机 100 次进出、旋转、折叠、后台、投屏回滚 |
| P0 | compatible 20 与 @22/23/24/26 API | 崩溃/功能不可用 | 运行时门控 + API20/26 双设备回归 |
| P0 | 后台连续任务政策/通知归属 | 被静音/冻结/取消 | API20/21+ 真机 30 min/8 h；取消/删除通知 |
| P1 | `requireAbilityList`/`url-cast` 实际过滤 | picker 不显示设备 | 真机双端 Wi-Fi/蓝牙、DLNA/Cast+ 对比 |
| P1 | video session 默认后台关闭；API24 开关 | 视频息屏断音 | API20-26 真机对比 |
| P1 | 媒体键双触发/系统已暂停 | 重复 pause/状态错乱 | 100 次耳机键、锁屏键 |
| P1 | DLNA 系统 picker 支持度 | C-07 可行性 | DLNA TV/PC 实测 |
| P1 | 投屏字幕/音轨不上屏 | 产品预期 | UI 明示；后续评估烧录/转码 |
| P1 | WebSocketServer 全设备 @23 | C-16 在 API20-22 不可用 | TCP 回退/降级 |
| P1 | 多实例与单 AVSession | 双播控/双声 | 单实例锁定；C-18 只读 |
| P2 | 睡眠定时后台可靠性 | 定时不触发 | 与 C-08 联测；后台任务存活时计时 |
| P2 | HDMI 外接窗口权限 | C-13 不可用 | 2in1/平板真机；系统镜像优先 |
| P2 | DRM/HDR 投屏/PiP 限制 | 功能不可用 | 安全视频样本真机 |

### 4.8 参考

本机 SDK：
- `E:\Program Files\Huawei\DevEco Studio\sdk\default\openharmony\ets\api\@ohos.multimedia.avsession.d.ts`
- `E:\Program Files\Huawei\DevEco Studio\sdk\default\openharmony\ets\api\@ohos.multimedia.avCastPicker.d.ets`
- `E:\Program Files\Huawei\DevEco Studio\sdk\default\openharmony\ets\api\@ohos.multimedia.avCastPickerParam.d.ts`
- `E:\Program Files\Huawei\DevEco Studio\sdk\default\openharmony\ets\api\@ohos.PiPWindow.d.ts`
- `E:\Program Files\Huawei\DevEco Studio\sdk\default\openharmony\ets\api\@ohos.resourceschedule.backgroundTaskManager.d.ts`
- `E:\Program Files\Huawei\DevEco Studio\sdk\default\openharmony\ets\api\@ohos.multimedia.audio.d.ts`
- `E:\Program Files\Huawei\DevEco Studio\sdk\default\openharmony\ets\api\@ohos.multimedia.media.d.ts`
- `E:\Program Files\Huawei\DevEco Studio\sdk\default\openharmony\ets\api\@ohos.window.d.ts`
- `E:\Program Files\Huawei\DevEco Studio\sdk\default\openharmony\ets\api\@ohos.display.d.ts`
- `E:\Program Files\Huawei\DevEco Studio\sdk\default\openharmony\ets\api\@ohos.net.socket.d.ts`
- `E:\Program Files\Huawei\DevEco Studio\sdk\default\openharmony\ets\api\@ohos.net.webSocket.d.ts`
- `E:\Program Files\Huawei\DevEco Studio\sdk\default\openharmony\native\sysroot\usr\include\multimedia\av_session\*.h`
- `E:\Program Files\Huawei\DevEco Studio\sdk\default\openharmony\native\sysroot\usr\include\ohaudio\*.h`
- `E:\Program Files\Huawei\DevEco Studio\sdk\default\openharmony\toolchains\lib\PermissionDefinitions.json`
- `E:\Program Files\Huawei\DevEco Studio\sdk\default\openharmony\toolchains\modulecheck\module.json`

官方/社区（检索摘要，正文未完整抓取）：
- 投播开发指导: https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/distributed-playback-guide
- 视频投播最佳实践: https://developer.huawei.com/consumer/cn/doc/best-practices/bpta-vdeocast
- 使用 XComponent 实现画中画: https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/pipwindow-xcomponent
- 画中画开发概述: https://developer.huawei.com/consumer/ru/doc/harmonyos-guides-V5/pipwindow-overview-V5
- 长时任务: https://device.harmonyos.com/cn/docs/apiref/harmonyos-guides/continuous-task
- 后台播放: https://device.harmonyos.com/cn/docs/apiref/harmonyos-guides/avsession-background-scene
- 音视频后台播放和长时任务: https://developer.huawei.com/consumer/cn/doc/architecture-guides/audio-v1_2-ts_c120-0000002521553896
- 视频投播开发实践详解（社区）: https://developer.huawei.com/consumer/cn/blog/topic/03224804340448077
- 画中画起不来的三种原因（社区）: https://developer.huawei.com/consumer/cn/blog/topic/03225467768907181
- AVSession 后台场景开发指南（社区）: https://developer.huawei.com/consumer/cn/blog/topic/03227033722419336

---

## 5. 变更记录

| 日期 | 版本 | 变更 |
|---|---|---|
| 2026-11-10 | v1.0 | 初稿：C-01..C-16 + C-17/C-18 + A-04/A-05/A-13；SDK 26 逐 API 核实；自检六类；待 Audit |
