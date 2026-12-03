# 06 播放器 UI、手势与交互（Player UI / Gestures）

> 版本: v1.1（独立审核修订，条件通过）
> 更新: 2026-11-10
> 状态: Phase R 研究稿；本轮独立审核已执行；mini 范围与 spring token 本轮修订；D/C 未验收
> 范围: P-01..P-18、G-01..G-20（共 38 项；P0 31 / P1 6 / P2 1）
> 依据: `docs/research/README.md` v0.5、`docs/research/00-feature-inventory.md` v1.2、本机 SDK 26.0.0.105
> 口径: 无真机项全部标“未验收”；能力依赖项标“待验证”；模拟器 1080p30 H.264 结果不外推到硬解/HDR/4K/触控/功耗。
> 性能数值: 本文绝对值为场景参考，判定以 `92-performance.md` §3.3 的 `PB-*` T/G/F 为唯一源；冲突以 92 为准。弹簧基线统一 `springMotion(0.35,0.86,0)`（`motion.spring.snappy` 等登记变体见 90 §2.2.2），spring 不写 duration。
> 协同: 01（状态机/seek/Surface）、03（时钟/渲染）、05（字幕叠层）、09（投屏/PiP/AVSession）、10（外壳/断点）、90（动效）、91（视觉）、92（性能）、13（无障碍/i18n）。

## 1. 结论与架构决策

### 1.1 已核实的关键事实（SDK 26.0.0.105）

1. **AVPlayer 状态机是唯一事实源**：`AVPlayerState = idle|initialized|prepared|playing|paused|completed|stopped|released|error`（`@since 9`）；`buffering` 不是状态，只能由 `on('bufferingUpdate')` 的 `BufferingInfoType`（`BUFFERING_START/END/PERCENT/CACHED_DURATION`，`@8`）推断；首帧用 `on('startRenderFrame')`（`@9`）标记。UI 不能维护独立的 `isPlaying` 布尔值。
2. **4x 只能走 `setPlaybackRate()`**：`setSpeed(PlaybackSpeed)`（`@9`）的枚举最大 3.0x，没有 4x；`setPlaybackRate(rate: number)`（`@since 20`）范围 [0.125, 8.0]（API 24 及以下为 [0.125, 4.0]），错误码 `5400108`（越界）/`5400102`（非法状态或直播）。因此 P-03 的 4x 必须用 `setPlaybackRate(4.0)`，并订阅 `playbackRateDone` 而不是 `speedDone`。
3. **A-B 有原生范围 API**：`setPlaybackRange(startTimeMs, endTimeMs, mode?)`（`@since 18`，mode 仅 `SEEK_PREV_SYNC`/`SEEK_CLOSEST`）。它不是循环 API；到 B 点后的 completed/停在 B 的行为需 Spike 验证，P-07 必须同时实现“到点 seek(A)”兜底。
4. **连续 seek 可用但仍需探针**：`SEEK_CONTINUOUS`（`@18`）不触发 `seekDone`，需 `seek(-1, SEEK_CONTINUOUS)` 退出；`isSeekContinuousSupported()`（`@18`）先探测。拖动进度条可据此做“跟手”预览，失败回退 `SEEK_PREV_SYNC` 节流。
5. **`timeUpdate` 是 100ms 级且不适用于直播**：`on('timeUpdate')`（`@9`）在 seek 完成（`seekDone`）后才更新；直播场景不支持。进度条不能按帧依赖它，只能低频校正 + 本地预估时钟。
6. **章节/帧率/码率/轨道字段**：SDK 全量 grep **没有** AVPlayer 章节 API；`getTrackDescription()`（`@9`）返回 `MediaDescription`，键见 `MediaDescriptionKey`：`track_index/track_type/codec_mime/bitrate/width/height/frame_rate/channel_count/sample_rate/sample_depth/language/track_name/hdr_type/original_width/original_height/ref_track_ids`。`getCurrentTrack()` 是 `@since 26.0.0`，API 20 不可用。P-09 必须自研 MP4/MKV 章节解析；P-14/G-14 的帧率/码率来自轨道表而非“播放统计”。
7. **`getPlaybackStatisticMetrics()` 是 API 23+**：返回 `PlaybackMetrics`（`Record<PlaybackMetricsKey,Object>`），含准备耗时、连接耗时、总下载量、卡顿次数/时长（`@23`）与唇音异步（`@26`）。API 20 上没有该 API，G-14 必须自建“卡顿/缓冲/时钟漂移”计数器，并把系统指标区标为“API 23+”。
8. **AVPlayer 播放列表 API 是 API 26+**：`addPlaybackMediaSource/removePlaybackMediaSource/clearPlaybackList/advanceToNextMediaSource/advanceToPrevMediaSource/advanceToMediaSource/getMediaSources/playlistLoopMode` 全部 `@since 26.0.0`。M1（compatible 20）的队列必须由应用层管理：单个 AVPlayer + `reset()`/`setMediaSource()` 切源，存在短暂黑场；不能承诺无缝/gapless。
9. **XComponent 是视频层，不是普通组件**：`XComponentType.SURFACE(0)/COMPONENT/TEXTURE(2)/NODE(3)`（`@10`/`@12`）；`getXComponentSurfaceId()` `@9`；`setXComponentSurfaceRect()` `@12`（沉浸式必须显式设置 surface 区域，否则不含安全区）；`enableSecure(true)`（`@13`）可防截屏/录屏；`hdrBrightness(0.0..1.0)`（`@20`）控制 HDR 相对 SDR 亮度。官方明确：**视频/相机流的截图不要用 `componentSnapshot`，改用 `image.createPixelMapFromSurface()`**。
10. **窗口能力**：`setWindowKeepScreenOn()` `@9`（错误 401/1300002/1300003，官方警告不得滥用，否则可能触发自动熄屏）；`setWindowBrightness()` `@9`（仅主窗、前台有效，-1.0 恢复系统亮度）；`setPreferredOrientation()` `@9`，`Orientation.LOCKED` 表示“锁定到当前屏幕方向”，`USER_ROTATION_*` `@12`，`setPreferredOrientationWithResult()` `@26`；`setGestureBackEnabled(false)` `@13`（仅主窗，1300004），可用于全屏播放器屏蔽返回手势，但必须提供显式返回按钮并在退出时恢复。
11. **安全区**：`getWindowAvoidArea()` `@9`、`on('avoidAreaChange')` `@9`；`AvoidAreaType`：`TYPE_SYSTEM(7)/TYPE_CUTOUT(7)/TYPE_SYSTEM_GESTURE(9)/TYPE_KEYBOARD(9)/TYPE_NAVIGATION_INDICATOR(11)/TYPE_FLOAT_NAVIGATION(26)`。刘海、横屏挖孔、手势区、底部导航条必须分别取，不能用固定 padding。
12. **手势仲裁有完整工具链**：`GestureGroup(GestureMode.Exclusive/Sequence/Parallel)`（`@7`）、`priorityGesture`/`parallelGesture`（`@7`）、`onGestureJudgeBegin`（`@11`）、`onGestureRecognizerJudgeBegin`（`@12`/`@13`）、`onTouchIntercept`（`@12`）、`onTouchTestDone`（`@20`）、`onGestureCollectIntercept`（`@26.0.0`）。`PanGestureHandlerOptions.isFingerCountLimited`（`@15`）可强制“单指 pan”不被双指 pinch 触发；这是 G-04/G-06 不打架的关键。
13. **Slider 没有第二进度**：`Slider.onChange(value, SliderChangeMode)`（`@7`）只给主值；缓冲区间需在 Slider 下方叠 `Progress`/自绘轨道。`Slider.enableHapticFeedback()`（`@18`）需 `ohos.permission.VIBRATE`（system_grant/normal，`@7`）。
14. **系统媒体音量没有公开的“按流设置”API**：`AudioVolumeManager.getVolumeByStream/getMaxVolumeByStream`（`@20`）可读；`AudioManager.setVolume()` 需 `ohos.permission.ACCESS_NOTIFICATION_POLICY`（system_grant/normal），语义是通知策略，不适合作为播放器手势主路径；`AVVolumePanel`（`@12`）是官方系统音量面板。G-05 默认改“应用内增益”（`AVPlayer.setVolume`，`@9`），HUD 明示“应用音量”，系统音量交给音量键/控制中心。
15. **无障碍/减少动效**：`accessibilityText/Role/Level/Checked/Selected/Group`；`AccessibilityRoleType.BUTTON/SLIDER/LOADING_PROGRESS`（`@18`）；`accessibility.sendAccessibilityEvent` + `textAnnouncedForAccessibility`（`@12`）；`isScreenReaderOpenSync()`（`@18`）；`accessibility.isAnimationReduceEnabledSync()`（`@23`，6.1 起，API 20 需自建开关兜底）；`UIContext.isFollowingSystemFontScale()/getMaxFontScale()`（`@13`）。
16. **系统分享/投屏/PiP 入口**：Share Kit `SharedData/SharedRecord/ShareController.show()`（`@11`，6.1/`@23` 增强）；`AVCastPickerHelper`（`@14`）与 `AVCastPicker`（`@10`）；`PiPWindow.isPiPEnabled()`（`@11`）、`create(config, xComponent)`（`@12`）、`handleId`（`@22`）。
17. **TV 限制**：TV 不在本机 phone/tablet/2in1 验证范围；TV 无触摸手势、无 PiP、无单手/触摸锁需求，只有 D-pad 焦点；按架构基线 TV 是 M3，本文件只给差异约束，不承诺 M1。

### 1.2 架构决策（供 01/09/10/90/92 协同）

| 决策 | 内容 | 理由 |
|---|---|---|
| **D1** | 单一 `PlayerUiState`，由 `AVPlayer.state` + `bufferingUpdate` + `startRenderFrame` + UI 标志派生；禁止第二套 `isPlaying` | 避免播放/暂停图标与真实状态不一致 |
| **D2** | 四层 Stack：视频 Surface 层 → 字幕层（05，`HitTestMode.None`）→ 手势层（透明）→ 控件/面板层（`Block`） | 手势不穿透控件；字幕不拦截点击；Surface 不被重建 |
| **D3** | 触摸锁是 UI 覆盖层 + 返回策略；方向锁是 `setPreferredOrientation`；系统锁屏不属于播放器 | 三者语义不同，不能共用一个“锁”图标 |
| **D4** | A-B 优先 `setPlaybackRange`（`@18`），到点 seek(A) 兜底；API<18 用 `timeUpdate` 循环 | 原生范围更稳；但循环语义未被官方承诺 |
| **D5** | 队列由应用层 `PlaybackQueue` 管理；API 26 才可选启用 AVPlayer playlist | playlist API `@26`，compatible 20 不能静态依赖 |
| **D6** | 倍速统一 `SpeedController`：4x/任意值 `setPlaybackRate`，枚举值可 `setSpeed`；只允许一个权威值 | 避免两个 API 的结果竞争 |
| **D7** | 音量手势默认 `AVPlayer.setVolume` 应用增益；系统音量用音量键/`AVVolumePanel`；不申请 `ACCESS_NOTIFICATION_POLICY` 做媒体音量 | 没有公开按流写音量 API；语义与合规风险 |
| **D8** | 截图用 `createPixelMapFromSurface`；`enableSecure(true)`/DRM 时禁用；OSD 合成另做，不承诺 | `componentSnapshot` 不抓 XComponent |
| **D9** | OSD 使用半透明黑色 scrim + 细描边；`backdropBlur` 只做“待验证增强”，不成为可读性依赖 | Surface 与 ArkUI 分层合成，模糊未必采样到视频 |
| **D10** | 所有 `@23/@26` API 用 `deviceInfo.sdkApiVersion` 门控；`canIUse` 只查 syscap，不查版本 | 防止 API 20 设备调用高版本 API 崩溃 |
| **D11** | 无障碍、减少动效、大字体是 P0 验收项，不是 M2 补丁 | G-13/T-03/T-04 是 M1 门禁 |
| **D12** | 电视/2in1/折叠差异显式建模；TV 只做焦点导航，不承诺手势/PiP | 与 10 文档和 README 设备定位一致 |

### 1.3 UI 状态机、手势仲裁与数据流

```
AVPlayer.state ─┐
bufferingUpdate ├─► PlayerUiState = Idle | Preparing | Buffering | Playing | Paused |
startRenderFrame│                    Seeking | Completed | Error | Locked | Casting | PiP
UI flags ───────┘
        │
        ├─ OsdController (visible, autoHideDeadline, panel)
        ├─ GestureArbiter (ax, lock, edge, zone)
        ├─ SpeedController / VolumeController / BrightnessController / OrientationController
        └─ QueueController / CompletionPolicy / SleepTimer / ResumeRepository
```

- **手势层只放一个 `GestureGroup`**：`Exclusive(Tap(2), Tap(1), LongPress(1,500ms), Pan(1,All,8vp), Pinch(2,5vp))`；Pan 在 `onActionStart` 后按首段位移锁定水平/垂直轴，整段不再改轴；Pinch 与 Pan 用 `isFingerCountLimited`（`@15`）隔离。
- **编辑/面板/锁定时整层 `disabled`**：用 `onGestureJudgeBegin` 返回 `GestureJudgeResult.REJECT`，而不是删节点（避免重建）。
- **控件优先**：控件层默认 `HitTestMode.Block`；视频手势层 `HitTestMode.Transparent` 只在空白区命中；字幕层 `None`。
- **状态迁移**：`Preparing` 在 `prepared` 后等 `startRenderFrame` 才进 `Playing`；`Buffering` 由 BUFFERING_START 且持续 >300ms 进入；`Seeking` 在 commit seek 到 seekDone 之间；`Error` 由 `on('error')` 进入且必须 `reset()` 后才能重开。

### 1.4 共享 API 证据表

| 能力 | API / 常量 | @since | 权限 | 备注 |
|---|---|---|---|---|
| 播放/暂停/状态 | `AVPlayer.play/pause/state/on('stateChange')` | 9 | 无 | 状态幂等；错误 `5400102/5400105` |
| seek | `seek(ms, mode)`；`SEEK_PREV_SYNC/NEXT_SYNC` | 9 | 无 | `SEEK_CLOSEST` @12；`SEEK_CONTINUOUS` @18 |
| 倍速 | `setSpeed(PlaybackSpeed)`；`setPlaybackRate(number)` | 9 / 20 | 无 | 枚举无 4x；`5400108/5400102` |
| 范围 | `setPlaybackRange(start,end,mode?)` | 18 | 无 | 非循环；需到点兜底 |
| 进度事件 | `on('timeUpdate')`；`on('seekDone')`；`on('bufferingUpdate')` | 9/8 | 无 | 100ms 级；直播不支持 timeUpdate |
| 首帧 | `on('startRenderFrame')` | 9 | 无 | 初始 loading 的结束条件 |
| 轨道 | `getTrackDescription()`；`selectTrack(index,mode?)` | 9 / 12 | 无 | `getCurrentTrack` @26 |
| 统计 | `getPlaybackStatisticMetrics()`；`PlaybackMetricsKey` | 23 | 无 | API 20 无；需自建计数器 |
| 可 seek 区间 | `getSeekableTimeRanges()`；`seekToDefaultPosition()` | 26 | 无 | 直播/分片边界 |
| Surface | `getXComponentSurfaceId()`；`setXComponentSurfaceRect()`；`enableSecure()`；`hdrBrightness()` | 9/12/13/20 | 无 | 沉浸式必须设 rect |
| 亮屏/亮度/方向 | `setWindowKeepScreenOn`；`setWindowBrightness`；`setPreferredOrientation` | 9 | 无 | 1300002/1300003；方向 LOCKED=当前 |
| 返回手势 | `setGestureBackEnabled(false)` | 13 | 无 | 仅主窗；退出必须恢复 |
| 安全区 | `getWindowAvoidArea`；`on('avoidAreaChange')` | 9 | 无 | 6 类 AvoidAreaType |
| 手势 | `GestureGroup`；`onGestureJudgeBegin`；`onTouchTestDone`；`onGestureCollectIntercept` | 7/11/20/26 | 无 | `isFingerCountLimited` @15 |
| 进度条 | `Slider.onChange`；`enableHapticFeedback` | 7 / 18 | VIBRATE（后者） | 无第二进度 |
| 无障碍 | `accessibilityRole`；`sendAccessibilityEvent`；`isScreenReaderOpenSync` | 18/9/18 | 无 | `announce` 文本 @12 |
| 减少动效 | `isAnimationReduceEnabledSync` | 23 | 无 | API 20 用应用开关 |
| 触觉 | `vibrator.startVibration`；`isSupportEffectSync` | 9 / 12 | VIBRATE | preset effectId |
| 投屏/PiP | `AVCastPickerHelper`；`PiPWindow.create` | 14 / 11/12 | 无 | 设备能力限制 |
| 分享 | `ShareController.show`；`SharedData` | 11 | 无 | 6.1 增强 @23 |
| 截帧 | `image.createPixelMapFromSurface`；`ImagePacker.packToFile` | 11 | 无 | 不支持 GIF |
| 元数据 | `createAVMetadataExtractor`；`fetchMetadata` | 11 | 无 | 无章节 |

> **通用约束（适用于 P-01..P-18、G-01..G-20）**：如条目未特别注明，API 适用 phone/tablet/2in1；TV 仅 M3 的 D-pad 焦点路径；模拟器只验证 phone + 1080p30 H.264 的功能/状态，不代表触控/折叠/多窗口/性能。权限以条目为准，未写“需要”即为无权限。未列错误码表示该调用无公开错误码或使用应用自定义码；AVPlayer 通用错误码为 `201/401/801/5400101–5400108/5410002/5411001–5411012`（以 `AVErrorCode` 为准），系统窗口为 `1300002/1300003/1300004`，图像截帧为 `62980115/62980105/62980178`。版本口径：HarmonyOS 6.0 = API 20、6.1 = API 23、7.0 = API 26；各条**最新特性**未列出的版本表示本域无相关变更。实现方案默认 **Engine A（AVPlayer）+ ArkTS/ArkUI**，涉及 B/C 的差异在条目内注明。ArkTS API 声明文件见 §5；Native 头文件（OHAudio/OHCodec）归 01/04，本域不直接使用。**最佳实践**优先来自官方 SDK 注释/Media Kit/ArkUI 文档（`docroot://` 见 §5），工程约束为补充。

### 1.5 明确不承诺（写入 claims matrix）

- 不承诺 TV 手势/PiP/单手/触摸锁；TV 仅 M3 焦点导航。
- 不承诺“手势直接改系统媒体音量”；默认改应用增益。
- 不承诺 AVPlayer 逐帧精确（仅 `SEEK_CLOSEST` 近似）；不承诺 VFR 下帧号精确。
- 不承诺 M1 无缝切集/gapless；不承诺 A-B 的“原生循环”语义，必须留 seek 兜底。
- 不承诺 DRM/`enableSecure` 内容可截图/录屏；不承诺系统录屏包含字幕/OSD。
- 不承诺 API 20 上有系统播放统计、AVPlayer playlist、`getCurrentTrack`、章节 API。
- 不承诺全格式章节解析；MP4/MKV 之外只做“无章节”降级。
- 不承诺 `backdropBlur` 对视频 Surface 有效；可读性以 scrim 为准。
- 不承诺模拟器上的触控/折叠/多窗口/焦距体验代表真机。
- 本文件只覆盖全屏播放器 UI/手势；迷你播放器布局与共享 Surface 宿主见 G-24/10，投屏/PiP 窗口与系统播控见 09，队列数据层/完整 CRUD 见 L-11/L-12/07。
- 文案全部资源化（T-01/T-02），时间码统一 `h:mm:ss`（<1h 可 `m:ss`）；不在代码里硬编码中英文。

## 2. 播放控制（P-01..P-18）

### P-01 播放/暂停与中央 OSD

- **优先级 / 里程碑**: P0 · M1-C。
- **验收等级**: E（状态机/UI 模拟器可验）；音频焦点/后台恢复 D 未验收。
- **用户行为**: 单击视频显示 OSD；双击中央或点中央按钮播放/暂停；缓冲时按钮变 spinner；错误时按钮禁用并出错误卡；触摸锁/投屏/PiP 时按钮状态不同；暂停后 OSD 常驻，播放 3s 后自动隐藏。
- **实现方案**: `PlaybackController.toggle()` 串行化：读取 `player.state` → `prepared/paused/completed` 调 `play()`，`playing` 调 `pause()`；乐观图标 150ms 内切换，收到 `stateChange` 再校准；`startRenderFrame` 结束初始 loading；快速连点用 300ms 合并队列；中央按钮与底部按钮共用同一 action。
- **HarmonyOS API**: `AVPlayer.play()/pause()`（@9）、`state`（@9）、`on('stateChange')`（@9）、`on('error')`（@9）、`on('startRenderFrame')`（@9）。错误：`5400102` 非法状态、`5400105` 服务死亡、`5400107` 音频中断。无权限。
- **最佳实践**: UI 不维护独立布尔值；`play()` 前检查 `prepared/paused/completed`；`completed` 后先 `seek(0)` 再 play（或按 P-11）；来电/焦点中断由 A-04 统一暂停并显示 banner；不要把 `prepared` 当首帧。
- **最新特性**: API 20 无新增播放开关；API 26 `seekToDefaultPosition()` 可替代“回 0”并兼容直播默认位；API 23 `PlaybackMetricsKey` 可度量准备耗时（门控）。HDS/材质不参与该控件。
- **动效 / 视觉 / 触觉**: 图标 play↔pause 150ms `cubicBezier(0.2,0,0,1)`，scale 0.92→1；中央 scrim 120ms；轻触觉 `haptic.effect.soft`；减少动效时 0ms 切换。
- **失败 / 降级**: `play()` 返回 5400102 → 重新读 state 后重试一次；5400105 → 错误卡 + `reset()` 重建；音频焦点丢失 → 自动暂停并提示；2s 内无 stateChange → 主动查询/校准；锁定时不响应。
- **性能预算**: 点击到图标反馈 ≤100ms；状态同步 ≤300ms；UI 更新 ≤2ms；连点 50 次无状态错乱/无泄漏。
- **测试与验收**: 准备中/播放中/暂停/完成/错误各态点击；快速 50 连点；来电中断；后台 5min 恢复；蓝牙耳机；锁屏；通过阈值：图标与声音一致、无 ANR、无重复 play 异常。
- **风险 / Spike**: `stateChange` 与 `play()` Promise 的时序；部分设备 `completed` 后 play 不自动回 0；音频焦点与 AVSession 双写。

### P-02 进度条拖动/点击/精确 seek

- **优先级 / 里程碑**: P0 · M1-C（真机 seek 延迟 D）。
- **验收等级**: E（交互/状态机）；D（seek 精度/延迟未验收）。
- **用户行为**: 拖动滑块时时间气泡/预览更新，松手后画面跳到目标；点击轨道任意位置 seek；缓冲区间以浅色显示；seek 中滑块保持手指位置并显示 spinner；直播隐藏总时长并显示 LIVE；不可 seek 源禁用拖动。
- **实现方案**: 自绘 `SeekBar`（`Slider` + 缓冲 `Progress` 底轨 + 章节刻度）；`onChange` 的 `Begin` 进入 `Seeking` 并暂停 UI 自动跟随，`Moving` 节流 60ms，`End` 提交；有 `isSeekContinuousSupported()` 时拖动中用 `SEEK_CONTINUOUS`（60–100ms 间隔）并最终 `seek(-1, SEEK_CONTINUOUS)` 退出，再 `SEEK_CLOSEST` 提交；否则只在松手 `SEEK_CLOSEST`，拖动中显示本地目标；每次 seek 带 generation，忽略旧 `seekDone`。
- **HarmonyOS API**: `Slider.onChange(value, SliderChangeMode)`（@7）、`Slider.sliderInteractionMode`（@12）、`enableHapticFeedback`（@18，VIBRATE）；`AVPlayer.seek(ms, mode)`（@9）、`SEEK_CLOSEST`（@12）、`SEEK_CONTINUOUS`（@18）、`isSeekContinuousSupported()`（@18）、`on('seekDone')`（@9）、`on('bufferingUpdate')`（@8）、`getSeekableTimeRanges()`（@26）。错误：`5400102/5400104/5400106`。
- **最佳实践**: 不要每帧 `seek`；拖动中不重排列表；目标 clamp 到 `[0,duration]` 和可 seek 区间；直播只允许“回直播边缘”；`seekDone` 后再恢复进度更新（官方明确）；精确 seek 与关键帧 seek 在 UI 上区分（“精确”慢但准）。
- **最新特性**: API 18 连续 seek 是 M1 的关键增强；API 26 `getSeekableTimeRanges` 支持分片/直播 DVR 的区间展示；API 23 统计可记录 seek 耗时（门控）。API 20 无 playlist 快切。
- **动效 / 视觉 / 触觉**: 滑块按下 1.15×（`motion.spring.snappy`，`springMotion(0.28, 0.82, 0)`，不写 duration）；气泡跟随无动画；章节刻度 2vp；每 5s 目标变化轻触觉；seek 完成不震动。
- **失败 / 降级**: 连续 seek 不支持/报错（`5410002`）→ 关闭跟手，回退节流 `SEEK_PREV_SYNC`；seek 3s 超时 → 保留旧位置 + toast；无索引源 → 禁用并提示；直播无 DVR → 只显示 LIVE。
- **性能预算**: 拖动 UI 60fps（120Hz 设备 cap 60）；JS 回调 ≤2ms；拖动预览 seek 提交按 92 `PB-SEEK-06`（T≤150ms）；seek 提交到 seekDone 本地按 92 `PB-SEEK-01`/`PB-SEEK-02`（关键帧 T120/G200/F350ms；精确 T250/G350/F600ms）、LAN 按 `PB-SEEK-03`（T400/G800/F1500ms），不另立数值；1000 次 seek 无句柄/内存增长。
- **测试与验收**: 0/中点/末尾/跨章节；慢拖/快甩/点击轨道；4x 倍速下；HLS/本地 MP4/MKV；直播；1000 次 seek；通过：目标误差 ≤1 帧（`SEEK_CLOSEST`，D）、无卡死、无旧回调跳回。
- **风险 / Spike**: `SEEK_CONTINUOUS` 在部分源/设备不支持；`seekDone` 与 `timeUpdate` 竞争；长 GOP 精确 seek 慢；API 20 无 `getSeekableTimeRanges`。

### P-03 倍速 0.25–4x 预设/微调

- **优先级 / 里程碑**: P0 · M1-C（音质/听感 D）。
- **验收等级**: E（范围/状态/记忆）；D（0.25x/4x 音画质量未验收）。
- **用户行为**: 倍速面板显示 0.25/0.5/0.75/1.0/1.25/1.5/1.75/2.0/3.0/4.0；点选立即生效并在 OSD 显示 “2.0×”；超过 2x 提示“可能影响音质”；直播禁用；切集/重开按 P-06 恢复。
- **实现方案**: `SpeedController.set(rate)`：归一化到白名单/夹取；统一调用 `setPlaybackRate(rate)`（@20）以获得任意值与 4x；等 `playbackRateDone` 确认后更新 UI；若只需枚举值可走 `setSpeed(PlaybackSpeed)` 以减少兼容差异；Native 引擎把倍速下发到音频重采样/Sonic 与视频时钟；不在播放中叠加多次调用。
- **HarmonyOS API**: `setPlaybackRate(rate:number)`（@20，[0.125,8.0]，API≤24 上限 4.0；错误 5400108/5400102）；`setSpeed(PlaybackSpeed)`（@9；枚举 0.125/0.25/0.5/0.75/1/1.25/1.5/1.75/2/3）；`on('speedDone')`（@9）/`on('playbackRateDone')`（@20）。无权限。
- **最佳实践**: 单一权威倍速值；`prepared` 后设置；直播禁用；4x 下字幕/弹幕按 P-05/05 时钟重锚；不要用 `playbackRate` 属性（不存在）直接赋值；保存“上次倍速”与“单文件倍速”分开。
- **最新特性**: API 20 的 `setPlaybackRate` 是 4x 的唯一路径；API 25+ 上限 8x 但产品仍 cap 4x；API 23 统计可记录卡顿率；HDS 无倍速组件。
- **动效 / 视觉 / 触觉**: 选中 chip 150ms `motion.exit` 背景/字重过渡；HUD “2.0×” 按 `motion.micro` 80ms 淡出；轻触觉；减少动效时直接切换。
- **失败 / 降级**: 5400108 → clamp 并 toast；5400102（直播/非法状态）→ 禁用项；音频爆音/变调 → 降回 2x 并建议 Native（P-04）；`playbackRateDone` 超时 1s → 回读 UI 并以实际为准。
- **性能预算**: 切换确认 ≤300ms（D）；4x 下 1080p30 掉帧 ≤1%（D）；CPU 增量 ≤15%（D）；连续切 100 次无内存增长。
- **测试与验收**: 全部预设；0.25x/4x 连续 10min 语音/音乐；暂停/恢复/seek/切轨后倍速保持；直播禁用；100 次切换；通过：音画同步、无明显变调、无崩溃。
- **风险 / Spike**: AVPlayer 变速是否默认保音调无 API 可查（待真机听感）；0.25x 音频 artifacts；4x 音画不同步；Native Sonic 许可证/质量（见 04）。

### P-04 音调校正/时间伸缩

- **优先级 / 里程碑**: P0 · M1-C/M1.5。
- **验收等级**: E（UI/状态）；D（听感/音质未验收）。
- **用户行为**: 用户无需理解“音调校正”；0.5x/2x 时人声不应明显变尖/变粗；Native 路径提供“保持音调”开关（默认开），Engine A 只显示说明。
- **实现方案**: Engine A 不提供独立 pitch API，依赖系统变速实现（文档与 SDK 均无 `setPitch`）；Engine B/C 在 OHAudio 管线使用 Sonic（时间伸缩 + pitch preservation），倍速变化时 flush/重锁 AudioClock；质量差时按设备分级自动限制到 ≤2x（可关闭）；UI 在“更多-音频”显示当前引擎能力。
- **HarmonyOS API**: 无公开 pitch API（SDK 26 grep 未发现 `setPitch/pitchCorrection`）；`AVPlayer.setPlaybackRate`（@20）；Native `audio.AudioRenderer`/OHAudio（@9/11）与 Sonic（第三方，见 04）；无权限。
- **最佳实践**: 不要在 ArkTS 里重采样 PCM；不要对已解码音频二次变调；Sonic 参数（speed/pitch）必须成对设置；蓝牙路由变化后重锚；1.0x 完全旁路。
- **最新特性**: API 20 4x；6.1/7.0 未见系统 pitch API（本机 SDK 核对）；HDS 无关。
- **动效 / 视觉 / 触觉**: N/A（纯音频能力）；设置项开关 150ms。
- **失败 / 降级**: A 路径出现变调 → 提示“该设备变速音质受限”，允许回 1x；Native Sonic 失败 → 回放原速；蓝牙延迟 → A-08 校准。
- **性能预算**: Sonic 1080p30 播放 CPU 增量 ≤5%（D）；4x 音频 underrun 0；切换 ≤200ms。
- **测试与验收**: 语音/音乐/电影对白在 0.25/0.5/0.75/1.5/2/3/4x；耳机/扬声器/蓝牙；连续 30min；通过：无爆音、无明显变调、A/V drift ≤40ms（D）。
- **风险 / Spike**: AVPlayer 是否保音调无文档保证；Sonic 在 OHOS 的构建/许可证；高倍速下音频丢帧；Native 与 A 听感不一致。

### P-05 长按临时倍速

- **优先级 / 里程碑**: P0 · M1-C。
- **验收等级**: E（手势/HUD/恢复）；D（触控手感）。
- **用户行为**: 视频区按住 500ms → 临时 3.0×，顶部/中央显示 “3× 松开恢复”；松手立即回原倍速；滑出/取消/来电/锁屏也恢复；控件/字幕/锁层上长按不触发。
- **实现方案**: 视频手势层 `LongPressGesture({fingers:1, repeat:false, duration:500})`；`onAction` 记录 `previousRate` 并 `setPlaybackRate(3.0)`，`onActionEnd/onActionCancel` 恢复；与 Tap/Pan 用 `GestureGroup.Exclusive` 隔离；`onGestureJudgeBegin` 在锁/投屏/PiP/面板打开时拒绝；恢复逻辑幂等并加 5s 安全超时。
- **HarmonyOS API**: `LongPressGesture`（@7）、`onAction/onActionEnd/onActionCancel`（@7）、`isFingerCountLimited`（@15，`LongPressGestureHandlerOptions`）；`setPlaybackRate`（@20，5400108/5400102）；`vibrator.startVibration`（@9，VIBRATE）。无其他权限。
- **最佳实践**: 必须在 cancel 恢复；不要在 `onActionUpdate` 重复设置；记录前值而不是硬编码 1x；临时倍速不写记忆；长按阈值 500ms 与系统长按一致；触觉只在开始/结束各一次。
- **最新特性**: API 15 精确手指数；API 26 `onGestureCollectIntercept` 可做更细仲裁（门控）；API 20 4x 能力不改变本功能（仍用 3x）。
- **动效 / 视觉 / 触觉**: HUD 120ms 淡入/80ms 淡出；倍速 pill 轻微 scale 0.96→1；开始/结束各一次 `haptic.effect.soft`；减少动效时无缩放。
- **失败 / 降级**: 设置失败 → 立即回原速并 toast；直播 → 禁用；锁/面板 → 不触发；恢复超时 → 强制 1x；多次长按 → 只保留一个 timer。
- **性能预算**: 达到阈值到 HUD ≤120ms；恢复 ≤100ms；长按 1min 无额外掉帧；无 timer 泄漏。
- **测试与验收**: 按住/松开/滑出/取消/来电/后台/锁屏/旋转/面板打开；连续 100 次；通过：每次恢复原倍速、无卡死、HUD 不残留。
- **风险 / Spike**: 系统双指长按在部分设备优先（SDK 注释明确）；与 Pan 的 500ms 内竞争；长按与字幕选择冲突（字幕层 None 已隔离）。

### P-06 倍速记忆（文件/全局）

- **优先级 / 里程碑**: P0 · M1-C。
- **验收等级**: E。
- **用户行为**: 打开文件恢复上次倍速；未单独设置则用全局默认；可在“更多”里“重置本文件倍速”；倍速变化在 OSD 有提示；直播不记忆。
- **实现方案**: `SpeedRepository`：`preferences` 存全局默认，RDB 存 `fileKey → rate`；`fileKey` 用文件指纹（size + mtime + 首/尾 64KB hash）而非路径；打开时读取并 clamp 到 [0.25,4.0]；用户改倍速 500ms 防抖写入；重置删除记录；隐私锁内容不写日志。
- **HarmonyOS API**: `preferences`（@9）、`relationalStore`（@9）、`AVPlayer.setPlaybackRate`（@20）；无权限。
- **最佳实践**: 全局默认与单文件分离；不为 1.0x 写记录（避免重置困难）；文件名不作为唯一键；写入原子/事务；迁移版本号。
- **最新特性**: 无系统新 API；可复用 L-11/07 的数据层。HDS 无关。
- **动效 / 视觉 / 触觉**: N/A（无独立 UI）；设置项保存轻触觉可选。
- **失败 / 降级**: RDB 损坏 → 回全局默认并重建；指纹失败 → 用 URI 兜底；越界值 → clamp；多窗口同时写 → 最后写入胜出。
- **性能预算**: 读取 ≤5ms；写入防抖 500ms；10k 文件记录查询 ≤20ms；无主线程 I/O。
- **测试与验收**: 设置 2x 后重开/杀进程/重启；文件移动/重命名；同名不同文件；重置；直播；通过：恢复正确、无串档。
- **风险 / Spike**: 指纹计算对网络 URI 不可行；用户对“意外 4x”困惑；隐私目录路径泄漏。

### P-07 A-B 循环

- **优先级 / 里程碑**: P0 · M1-C。
- **验收等级**: E（设点/清除/UI）；D（循环精度/长跑）。
- **用户行为**: 首次点击设 A，再次设 B，第三次清除；进度条出现 A/B 标记与高亮区间；到 B 自动回 A；B ≤ A+500ms 时拒绝并提示；退出播放/切源清除；A-B 与章节/书签可共存。
- **实现方案**: 优先 `setPlaybackRange(A,B,SEEK_CLOSEST)`（@18，官方允许状态为 initialized/prepared/paused/stopped/completed，**不含 playing，调用前先暂停**；设置后会自动 seek 到 A）；在 `on('stateChange')` 的 `completed` 或 `timeUpdate` 越过 B 时 `seek(A)` 兜底（不能假设范围 API 自带循环）；API<18 仅用 `timeUpdate`（100ms 粒度）循环；标记用进度条 overlay 绘制；状态持久化到内存/可选文件；切源/释放时清除。
- **HarmonyOS API**: `setPlaybackRange(startMs,endMs,mode?)`（@18；start/end 均支持 -1；错误 401/5400102）；`seek`（@9）；`on('timeUpdate')`（@9）；`loop`（@9，整片循环，不用于 A-B）。无权限。
- **最佳实践**: 设 B 前校验 >A+500ms；设点时可暂停以减少误触；循环 seek 只在越过 B 后触发一次（防抖 300ms）；A-B 与 P-12 跳过区间互斥提示；退出必须恢复完整范围（若范围 API 限制后续 seek，需重建 player 或清除）。
- **最新特性**: API 18 原生范围；API 26 `getSeekableTimeRanges` 可判断 A/B 是否可 seek；API 26 `seekToDefaultPosition` 可用于清除后回位。
- **动效 / 视觉 / 触觉**: A/B 标记 150ms 出现；区间高亮 20% 主色；设点轻触觉；循环回 A 不震动（避免每圈打扰）。
- **失败 / 降级**: `setPlaybackRange` 不支持/playing 状态调用报 5400102 → 先暂停或改纯 seek 循环；越过 B 来不及 → 允许 ≤300ms 过冲并记录；直播/无 duration → 禁用；切轨后范围失效 → 重新应用。
- **性能预算**: 循环回跳延迟 ≤250ms（D）；100 次循环无漂移累计（每次回 A 重置）；CPU 增量 ≤2%；无 seek 风暴。
- **测试与验收**: A/B 在 0/结尾/相邻/跨章节；100 次循环；暂停/恢复/seek/倍速/切轨；退出重进；通过：每圈回到 A±100ms、无卡死、无范围残留。
- **风险 / Spike**: `setPlaybackRange` 到 B 是暂停/完成/继续的行为未文档化（Spike P-07-A）；范围与 `loop` 叠加；4x 下 100ms 粒度不够。

### P-08 逐帧/单帧步进

- **优先级 / 里程碑**: P0 · M1-C（硬解精度 D）。
- **验收等级**: E（按钮/暂停态/计数）；D（帧精度未验收）。
- **用户行为**: 暂停后出现“上一帧/下一帧”；每步画面移动一帧，时间码/帧号更新；长按连续步进；播放中点击先暂停再步进；直播/无帧率信息时禁用或按 1/30s 近似并提示。
- **实现方案**: 从 `getTrackDescription()` 的 `MD_KEY_FRAME_RATE` 取 fps（23.976/29.97 用分数近似；缺失时按 30fps 近似并提示）；`step = 1000/fps`；暂停后 `seek(current ± step, SEEK_CLOSEST)`；用 generation + `seekDone` 串行，最多 1 个 in-flight；长按每 120ms 一步；Native 引擎可直接解码下一帧（B/C，M2）；帧号用 `round(currentTime/step)` 显示。
- **HarmonyOS API**: `seek(ms, SEEK_CLOSEST)`（@9/@12）；`getTrackDescription()`（@9）；`MediaDescriptionKey.MD_KEY_FRAME_RATE`；`getPlaybackPosition()`（@18）；`on('seekDone')`（@9）。无权限。
- **最佳实践**: 必须暂停；不要并发 seek；VFR 文件按标称帧率并提示“近似”；4K 硬解逐帧可能 >300ms，需 loading；`SEEK_CLOSEST` 不保证精确帧，只保证最近。
- **最新特性**: API 26 无帧精确 API；API 23 统计可测 seek 耗时；Native Engine B/C 的帧步进是 M2 增强。
- **动效 / 视觉 / 触觉**: 每步轻触觉 `haptic.clock.timer`；帧号 chip 200ms；无过渡动画（防误判）。
- **失败 / 降级**: 无 fps → 30fps 近似并标注；seek 超时 → 取消并保持；VFR → 帧号可能跳；硬解只给关键帧 → 提示“该格式仅关键帧”。
- **性能预算**: 1080p 单步 ≤200ms（D）；4K ≤500ms；连续 100 步无泄漏；CPU 峰值 ≤1 核。
- **测试与验收**: 23.976/24/25/29.97/30/50/60fps；VFR；前后各 100 步；4K；硬解；通过：单步不跳多帧（D）、时间码单调。
- **风险 / Spike**: AVPlayer 只保证最近帧；B 帧/VFR 下帧号不可信；连续 seek 触发解码器重建。

### P-09 章节解析/导航

- **优先级 / 里程碑**: P0 · M1-C。
- **验收等级**: E（解析/列表/跳转）；D（大文件/远程）。
- **用户行为**: 有章节时进度条显示刻度，面板列出章节名/时间；点选跳转；上一章/下一章按钮；无章节隐藏入口；章节名缺失显示“章节 N”；解析失败不阻塞播放。
- **实现方案**: AVPlayer 无章节 API（SDK 26 已 grep），自研 `ChapterParser`：MP4 读 `moov/udta/chpl` 与 `tref/chap` 章节轨（采样表→时间），MKV 读 EBML `Chapters`（Edition/ChapterAtom/ChapterTimeStart/Display），用 `fs` 随机读 + TaskPool；远程先用 Range 读 moov/头部（N-06）；解析结果按文件指纹缓存；其他容器返回空并隐藏；Engine C 后续可用 FFmpeg chapters（M2）。
- **HarmonyOS API**: `fs.open/read`（@9）、`taskpool`（@9）、`AVPlayer.seek`（@9）；`fileUri`/fd；无权限。MP4/MKV 为自有解析，错误码自定义 `CHAPTER_PARSE_*`。
- **最佳实践**: 只读必要 atom，限制递归/长度/条目数（防恶意文件）；时间统一 ms；解析超时 2s 放弃；不阻塞首帧（首帧后再解析）；章节跳转 clamp 到可 seek 区间；无章节不显示空面板。
- **最新特性**: SDK 26 仍无章节 API；API 26 `getSeekableTimeRanges` 可校验章节点；M2 FFmpeg demux 可作为 Engine B/C 的统一章节源。
- **动效 / 视觉 / 触觉**: 面板 250ms；当前章节高亮 150ms；跳转轻触觉；无章节时无 UI。
- **失败 / 降级**: 解析失败/超时 → 隐藏章节并记诊断；部分章节 → 显示已解析项；远程 Range 不支持 → 不解析；损坏 atom → 跳过。
- **性能预算**: 100 章节 ≤50ms（本地，TaskPool）；1000 章节 ≤200ms；内存 ≤1MB；不增加首帧时间 >50ms。
- **测试与验收**: MP4 chpl/chap、MKV 多 Edition、无章节、损坏、1000 章节、远程 HLS（无章节）；通过：跳转准确 ≤1s、无崩溃、无首帧回退。
- **风险 / Spike**: P0 自研解析器工作量大且格式边界多（Spike P-09-A）；MP4 chapter track 变体；MKV EBML 解析安全；远程 Range 依赖 N-06。

### P-10 断点续播/继续观看

- **优先级 / 里程碑**: P0 · M1-C。
- **验收等级**: E（阈值/卡片/存储）；D（杀进程/多窗口）。
- **用户行为**: 退出/暂停后再次打开，若上次位置在 5s–90% 之间，显示“继续观看 12:34”卡片；点继续从该位置播放，点“从头”从 0；完成后清除；直播/超短内容不记录；隐私锁下不显示标题/进度。
- **实现方案**: `ResumeRepository`：每 5s（`timeUpdate` 节流）与 `onPageHide/onPause/onStop` 写 `fileKey,positionMs,durationMs,updatedAt,completed`；打开时读取并校验 `5s < pos < min(duration*0.9, duration-30s)`；卡片 8s 自动消失；与 L-08 共用历史表；写入防抖 2s、事务；完成时标记 completed 并清位置。
- **HarmonyOS API**: `on('timeUpdate')`（@9）、`getPlaybackPosition()`（@18）、`preferences`/`relationalStore`（@9）、`onPageHide`（@7）；无权限。
- **最佳实践**: 用单调时间/更新时间判断新鲜度；位置 clamp 到 duration；不要为 <60s 视频记录；不要覆盖“用户主动从头”；隐私目录不写标题；多窗口最后写胜出；备份/恢复（L-20）可迁移。
- **最新特性**: API 23 统计可辅助完成判定；API 26 seekable 区间可校正位置；无系统续播 API。
- **动效 / 视觉 / 触觉**: 卡片 250ms 上滑淡入；按钮 150ms；轻触觉；减少动效时直接出现。
- **失败 / 降级**: 写入失败 → 内存队列重试；位置 > duration → clamp/丢弃；文件变更（指纹不符）→ 不恢复；数据库损坏 → 重建；隐私锁拒绝 → 不显示内容。
- **性能预算**: 写入 ≤2ms（异步）；读取 ≤10ms；10k 记录查询 ≤30ms；不阻塞首帧。
- **测试与验收**: 5s/90%/完成边界；杀进程/重启；从头/继续；文件移动；隐私锁；多窗口；通过：位置误差 ≤2s、无串档、无 ANR。
- **风险 / Spike**: 后台被杀丢失最后 5s；时钟/时区；文件指纹成本；与 L-08 双写。

### P-11 完成行为（询问/连播/循环/停住/退出）

- **优先级 / 里程碑**: P0 · M1-C。
- **验收等级**: E（策略/倒计时/边界）；D（切集体验）。
- **用户行为**: 播放完成按全局/单文件策略执行：询问（结束卡 + 5s 倒计时“播放下一集”）、连播下一集、单集循环、列表循环、停住、退出；用户操作可取消倒计时；最后一集不循环到第一集除非列表循环；退出前保存进度。
- **实现方案**: `CompletionPolicy` 监听 `stateChange === 'completed'`；策略优先级：单文件 > 列表 > 全局；自动连播先 `reset()`/`setMediaSource()` 切下一项（API 20），API 26 可用 `advanceToNextMediaSource()`；循环单集用 `seek(0)+play()` 或 `loop=true`；退出用 `NavPathStack.pop()`/`terminateSelf`（需产品确认）；倒计时暂停于任意触摸/按键；AVSession 元数据同步更新。
- **HarmonyOS API**: `on('stateChange')`（@9）、`loop`（@9）、`advanceToNextMediaSource`/`playlistLoopMode`（@26）、`NavPathStack.pop`（@10）、`AVSession.setAVMetadata`（@9）。无权限。
- **最佳实践**: 不静默退出；倒计时必须可取消；最后一集给出“重播/返回”；完成立即清 resume；错误下一集 → 错误卡而非跳过；循环模式与 P-07 A-B 互斥。
- **最新特性**: API 26 playlist 原生连播/循环（门控）；API 20 无，必须应用层切源并接受短暂黑场；6.1 无新完成策略 API。
- **动效 / 视觉 / 触觉**: 结束卡 300ms 淡入；倒计时环 1s 步进；成功轻触觉；退出淡出 200ms。
- **失败 / 降级**: 下一项无效 → 错误卡 + 返回列表；切源失败 → 保留当前完成态；循环 seek 失败 → 停住；退出被系统拦截 → 提示。
- **性能预算**: 完成到结束卡 ≤150ms；切集可见 loading ≤1s（D）；无黑屏 >2s；无重复完成事件。
- **测试与验收**: 6 种策略；最后一集；取消倒计时；后台完成；错误下一集；循环 100 次；通过：策略正确、进度保存、无崩溃。
- **风险 / Spike**: `completed` 只触发一次还是重复；切源期间 Surface lease；自动退出与后台音频冲突。

### P-12 跳过片头/片尾

- **优先级 / 里程碑**: P1 · M2。
- **验收等级**: E（标记/按钮/撤销）；D（自动规则）。
- **用户行为**: 用户可在当前位置“设为片头/片尾”；进入区间显示“跳过片头”按钮；点按跳到区间末；片尾可触发下一集/完成；5s 内可“撤销”；按文件/剧集记忆；可全局关闭。
- **实现方案**: `SkipSegmentRepository` 存 `fileKey/seriesKey` + `[startMs,endMs,type]`；`timeUpdate` 1Hz 检查进入；按钮显示 5s；跳转用 `seek(endMs, SEEK_CLOSEST)`；撤销回原位置；片尾与 P-11 联动；手动标记覆盖自动规则；自动识别（音频指纹/黑帧）仅 M3 研究，不承诺。
- **HarmonyOS API**: `on('timeUpdate')`（@9）、`seek`（@9）、`relationalStore`（@9）；无权限。
- **最佳实践**: 永不无提示自动跳过；提供撤销；区间 clamp；与 A-B 冲突时提示；剧集规则仅对同 series 生效；隐私不写日志。
- **最新特性**: 无系统 API；可复用 L-12/07 剧集模型；API 26 seekable 校验。
- **动效 / 视觉 / 触觉**: 按钮右侧滑入 150ms；倒计时胶囊；轻触觉；减少动效时直接显示。
- **失败 / 降级**: 区间无效 → 删除并提示；片尾无下一集 → 完成策略；跳转失败 → 保留；误跳 → 撤销 5s。
- **性能预算**: 检查 1Hz ≤0.2ms；按钮出现 ≤80ms；无 playback 卡顿。
- **测试与验收**: 手动标记/清除/跳过/撤销；剧集继承；边界（0/结尾）；100 文件；通过：只跳一次、撤销准确。
- **风险 / Spike**: 自动规则准确性；用户误标；与片头广告/多段片头；存储迁移。

### P-13 拖动预览/缩略图 seek

- **优先级 / 里程碑**: P1 · M2。
- **验收等级**: E（预览显示/缓存）；D（性能）。
- **用户行为**: 拖动进度条时 150ms 后显示目标帧缩略图与时间；快速拖动只显示最新目标；慢网/DRM/安全 Surface 时显示占位或隐藏；松手预览消失。
- **实现方案**: 拖动中记录目标时间，节流 150ms；`media.createAVImageGenerator()` → `fetchFrameByTime(timeUs, AV_IMAGE_QUERY_CLOSEST_SYNC, {width:320,height:180})`；单实例单请求，generation 丢弃旧结果；LRU 12 张（320×180 RGBA ≈230KB/张）；`release()` 于面板关闭；失败回退占位/无预览；不用于 DRM/`enableSecure`。
- **HarmonyOS API**: `createAVImageGenerator()`（@11）、`fetchFrameByTime`（@20；`fetchFrameByTimeWithTimeout` @26）、`AVImageQueryOptions`（@12）、`PixelMap`/`image`（@9/12）。无权限。
- **最佳实践**: 限制尺寸而非原始 4K；不要并发多个 generator；不用 `SEEK_CLOSEST` 取预览（慢）；远程/大 GOP 可能很慢，超时即放弃；释放 PixelMap；预览不带 OSD。
- **最新特性**: API 20 新 `fetchFrameByTime` 签名；API 26 超时变体；无系统缩略图缓存服务。
- **动效 / 视觉 / 触觉**: 预览卡 120ms 淡入；拖动中无动画；每 5s 轻触觉；减少动效时直接切换。
- **失败 / 降级**: DRM/secure → 禁用预览；超时 250ms → 占位；内存压力 → 清 LRU/关闭预览；解码失败 → 保持上一张。
- **性能预算**: 单帧 ≤80ms 1080p（D）、≤200ms 4K（D）；内存峰值 ≤6MB；请求 ≤6/s；不影响播放掉帧。
- **测试与验收**: 本地/HTTP/HLS/4K/长 GOP/DRM；快速拖动 100 次；旋转/多窗口；通过：预览与目标误差 ≤2s、无 OOM。
- **风险 / Spike**: AVImageGenerator 并发/耗时；DRM 不可用；HDR 帧色彩；与缩略图 L-06 资源竞争。

### P-14 截图/截帧

- **优先级 / 里程碑**: P1 · M2。
- **验收等级**: E（菜单/保存/失败提示）；D（Surface 内容/DRM）。
- **用户行为**: 暂停或播放中“截图”保存当前视频帧；可含/不含 OSD（默认不含）；成功 toast + 预览；DRM/安全 Surface 时菜单置灰并说明；保存到相册或文件。
- **实现方案**: `xComponentController.getXComponentSurfaceId()` → `image.createPixelMapFromSurface(surfaceId, {x:0,y:0,size:{width,height}})`；`ImagePacker.packToFile(pixelMap, fd, {format:'image/png'|'image/jpeg', quality:95})`；先写沙箱临时文件；保存用 `SaveButton`（安全控件，@10）或 `photoAccessHelper.showAssetsCreationDialog`（@12）；OSD 合成用 `window.snapshot()` 或 drawing 叠加，均标待验证；`enableSecure(true)`/DRM 直接禁用。
- **HarmonyOS API**: `XComponentController.getXComponentSurfaceId()`（@9）、`image.createPixelMapFromSurface`（@11，错误 62980115/62980105/62980178）、`ImagePacker.packToFile`（@11，PixelMap）、`SaveButton`（@10）、`photoAccessHelper.showAssetsCreationDialog`（@12）、`XComponent.enableSecure`（@13）、`window.snapshot`（@9）。无权限（SaveButton 免权限）。
- **最佳实践**: 不要用 `componentSnapshot` 抓 XComponent（官方明确）；截图尺寸用 surface 实际 px；HDR 需 tone map 到 SDR（待验证）；不要截 DRM；文件名不含敏感路径；编码在 TaskPool 或异步。
- **最新特性**: API 26 ImagePacker 的 ASTC/HDR 格式与截图无关；API 20 `createPixelMapFromSurface` 稳定；无系统“视频截帧”组件。
- **动效 / 视觉 / 触觉**: 白色 flash 100ms；成功轻/中触觉；预览卡 250ms；减少动效时无 flash。
- **失败 / 降级**: secure/DRM → 禁用；Surface 未就绪 → toast；编码失败/空间不足 → 错误；相册保存取消 → 保留沙箱文件；HDR 偏色 → 提示或 SDR 输出。
- **性能预算**: 1080p 截取+PNG ≤300ms（D）；4K ≤800ms；内存峰值 ≤30MB；不中断播放。
- **测试与验收**: 1080p/4K/HDR/DRM/secure/旋转/裁剪/PiP/OSD 开关；保存到相册/文件；连续 20 张；通过：内容正确、无黑图、无崩溃。
- **风险 / Spike**: `createPixelMapFromSurface` 对 HDR/受保护内容的行为（D）；`window.snapshot` 是否包含 Surface（待验证）；OSD 合成；相册权限路径。

### P-15 书签

- **优先级 / 里程碑**: P1 · M2。
- **验收等级**: E。
- **用户行为**: 在当前位置添加书签并可选备注；面板按时间列出，点击跳转；可编辑/删除/导出 JSON；与续播独立（书签不自动改变进度）；书签不因完成而清除。
- **实现方案**: RDB 表 `bookmark(id,fileKey,timeMs,note,createdAt)`；添加时取 `getPlaybackPosition()`；列表用 `List`/`LazyForEach`；跳转 `seek`；导出用 ShareKit/文件选择器；单文件上限 1000；备注长度 200；按时间排序。
- **HarmonyOS API**: `relationalStore`（@9）、`getPlaybackPosition`（@18）、`ShareController`（@11）、`DocumentViewPicker`（@9）；无权限。
- **最佳实践**: 同一时间点去重；时间 clamp；备注纯文本；导出 UTF-8；不记录隐私目录标题；删除需确认；书签与 P-10 的“继续”卡片区分文案。
- **最新特性**: 无系统书签 API；可复用 L-20 备份；API 26 无变化。
- **动效 / 视觉 / 触觉**: 列表新增/删除 200ms；跳转轻触觉；面板 250ms。
- **失败 / 降级**: DB 写失败 → 内存 + 重试；越界 → clamp；重复 → 更新备注；导出失败 → 保留沙箱文件。
- **性能预算**: 添加 ≤20ms；1000 条列表滚动 60fps；导出 1000 条 ≤300ms。
- **测试与验收**: 添加/编辑/删除/跳转/导出/1000 条/文件移动；通过：无重复、无丢失、跳转准确。
- **风险 / Spike**: 文件指纹变化导致孤立书签；导出格式兼容；隐私。

### P-16 睡眠定时

- **优先级 / 里程碑**: P0 · M1-C/M1.5。
- **验收等级**: E（定时/取消/UI）；D（后台/息屏）。
- **用户行为**: 可选 15/30/45/60/90 分钟、本集结束、自定义；OSD 显示剩余；到时淡出音量后暂停（可配置退出）；可随时取消；跨暂停/后台保留；重启后清除（或按设置保留绝对时间）。
- **实现方案**: 用 `systemDateTime.getUptime(STARTUP)` 的单调时间计算绝对 deadline（避免系统时间修改）；前台 1s tick 更新 UI，后台依赖连续任务与 `timeUpdate`/恢复时补算；到点 `setVolume` 3s 渐隐 → `pause()` → 可选退出；本集结束挂 P-11 completed；使用单个 timer，取消即清。
- **HarmonyOS API**: `systemDateTime.getUptime(TimeType.STARTUP)`（@10）、全局 `setTimeout`（ArkTS 基础能力）、`AVPlayer.setVolume`（@9）、`on('timeUpdate')`（@9）、`backgroundTaskManager`（@9，C-08）、`AVSession`（@9）。后台需 `KEEP_BACKGROUND_RUNNING`（system_grant/normal，@8）。
- **最佳实践**: 单调时钟而非墙钟；到点先渐隐再暂停；取消必须清 timer；后台 JS 定时器可能被节流，恢复时补算；不要用睡眠定时关闭 AVSession 之外的服务；提示“将在 5 分钟后暂停”。
- **最新特性**: API 20 单连续任务；API 21+ 多任务（架构基线）；API 26 无睡眠定时 API；HDS 无关。
- **动效 / 视觉 / 触觉**: 剩余时间 chip 150ms；最后 10s 数字强调；到点淡出；轻触觉。
- **失败 / 降级**: 后台 timer 延迟 → 恢复时立即执行并提示；进程被杀 → 定时丢失（明示）；暂停中到点 → 直接暂停/退出；音量渐隐失败 → 立即暂停。
- **性能预算**: 1Hz tick ≤0.1ms；无额外唤醒；后台功耗增量 ≤1%（D）；渐隐 3s 不卡顿。
- **测试与验收**: 1min 定时前台/后台/息屏；取消；暂停；本集结束；系统时间修改；重启；通过：误差 ≤2s（前台）、后台 ≤30s（D，未验收）。
- **风险 / Spike**: 后台 JS 定时器节流（D）；连续任务配额；与 C-08/C-11 冲突；到点退出 vs 保持通知。

### P-17 保持亮屏

- **优先级 / 里程碑**: P0 · M1-C。
- **验收等级**: E（窗口标志/状态）；D（息屏策略）。
- **用户行为**: 视频播放且前台时屏幕不自动熄灭；暂停即关闭保持亮屏，由系统超时决定何时熄灭；纯音频/投屏/PiP 不保持亮屏；退出播放器恢复；用户可在设置关闭。
- **实现方案**: `KeepScreenOnController`：在 `state=Playing && videoVisible && !casting && !PiP && windowFocused` 时 `setWindowKeepScreenOn(true)`；pause/completed/error/onPageHide/onWindowVisibilityChange(false) 时 `false`；避免重复调用；窗口未就绪时等 `onPageShow` 后重试；不在音频后台调用。
- **HarmonyOS API**: `window.getLastWindow(ctx)`（@9）、`setWindowKeepScreenOn(boolean)`（@9，错误 401/1300002/1300003）、`on('windowVisibilityChange')`（@11）、`onPageShow/onPageHide`（@7）。无权限。
- **最佳实践**: 官方明确只在地图/视频/游戏/绘图等必要场景使用，滥用可能触发系统自动熄屏；暂停即关；多窗口失焦即关；PiP 由系统窗口管理，不重复设置；失败不重试风暴。
- **最新特性**: API 20/26 无新 API；6.1 无变化；HDS 无关。
- **动效 / 视觉 / 触觉**: N/A（无 UI）；设置开关 150ms。
- **失败 / 降级**: 1300002 → 延迟到窗口 ready；1300003 → 记诊断并依赖系统；多窗口 → 失焦关闭；系统省电模式可能忽略。
- **性能预算**: 调用 ≤1ms；状态变化只在边界调用；30min 播放功耗不因该 API 额外增加（D）。
- **测试与验收**: 播放/暂停/后台/PiP/投屏/锁屏/多窗口/纯音频；30min；通过：播放不熄屏、暂停按系统超时、退出恢复。
- **风险 / Spike**: 滥用策略/系统自动熄屏；多窗口焦点；与 C-09 PiP 的窗口归属；真机 D。

### P-18 录制/GIF

- **优先级 / 里程碑**: P2 · M3。
- **验收等级**: D（需真机/系统能力）；C（系统录屏权限）。
- **用户行为**: 长按/菜单“录制片段”或“生成 GIF”；选择起止/时长；生成文件并分享；DRM/secure 内容禁止；录制时显示红点/时长。
- **实现方案**: 系统级屏幕录制需 `ohos.permission.CAPTURE_SCREEN`（system_core，普通应用不可用）或 AVScreenCapture 系统接口；应用内只能“逐帧截取 + 编码”，GIF 需 native 编码器（FFmpeg gif muxer/第三方），M3 才评估；MVP 不做，仅保留入口灰显；若将来做，限 720p/10fps、最长 10s、临时目录、后台停止。
- **HarmonyOS API**: `@ohos.screenshot`/AVScreenCapture（系统权限，不可用）；`image.createPixelMapFromSurface`（@11，单帧）；`ImagePacker` 支持 jpeg/png/webp/heic，**不支持 GIF**（SDK 26 `PackingOption.format` 已核对）；`XComponent.enableSecure`（@13）。`CAPTURE_SCREEN` 为 system_core，个人应用不申请。
- **最佳实践**: 不做 DRM/隐私内容录制；录屏提示常驻；限制时长/分辨率/存储；生成在 TaskPool/native；失败清理临时文件；不宣传“高清录屏”。
- **最新特性**: 6.0/6.1/7.0 无面向普通应用的视频截取编码 API；AVScreenCapture 仍受系统权限限制；GIF 需自研。
- **动效 / 视觉 / 触觉**: 红点 1s 呼吸；开始/停止中触觉；生成进度；减少动效时静态红点。
- **失败 / 降级**: 无权限 → 入口灰显并说明；编码失败 → 删除临时文件；空间不足 → 提前估算；DRM → 禁止；性能不足 → 降分辨率/帧率。
- **性能预算**: 720p10fps 捕获 ≤5% CPU（D）；GIF 10s ≤10MB；生成 ≤10s；不影响播放。
- **测试与验收**: 权限拒绝/DRM/720p/10s/存储满/后台/分享；通过：无越权、无崩溃、文件可播放。M3 前不验收。
- **风险 / Spike**: 系统权限不可得；GIF 编码器许可证（FFmpeg LGPL 配置需复核）；性能/存储；与 X-13 安全边界。

## 3. 手势与播放器 UI（G-01..G-20）

### G-01 播放器布局/OSD 自动隐藏

- **优先级 / 里程碑**: P0 · M1-C。
- **验收等级**: E（布局/显隐/安全区）；D（折叠/多窗口/真机手感）。
- **用户行为**: 进入播放器即全屏沉浸（状态栏/导航条隐藏），视频铺满；单击显示顶部（返回/标题/投屏/PiP/更多）与底部（进度/时间/播放/下一集/倍速/字幕/音轨/全屏/锁）；播放 3s 后淡出，暂停 5s 后淡出，拖动/面板/错误/锁定时不隐藏；旋转/折叠/分屏后控件仍可达且不被刘海遮挡。**M1-C 验收全屏布局与返回；mini 播放器行为依赖 G-24（P1/M2/M1.1），不在 M1-C P0 签收范围**（DECISIONS ADR-008）。
- **实现方案**: 根 `Stack` 四层（视频 Surface → 字幕 `None` → 手势层 `Transparent` → 控件/面板 `Block`）；`OsdController` 单 timer，任何交互 reset；`onTouch` Down 只唤醒不消费；顶部/底部用 `Column` 贴边，内边距由 `SafeAreaModel` 提供；进入时 `setWindowLayoutFullScreen(true)` + `setSpecificSystemBarEnabled('status'/'navigation', false)`；退出/进入后台恢复；XComponent 用 SURFACE，`setXComponentSurfaceRect` 覆盖全屏（沉浸式必须）；断点用 `UIContext.getWindowWidthBreakpoint()`。
- **HarmonyOS API**: `Stack`/`Column`（@7）、`setWindowLayoutFullScreen`（@9）、`setSpecificSystemBarEnabled`（@11）、`getWindowAvoidArea`（@9）、`on('avoidAreaChange')`（@9）、`setXComponentSurfaceRect`（@12）、`expandSafeArea`（@10）、`getWindowWidthBreakpoint`（@13）、`onPageShow/onPageHide`（@7）。无权限。
- **最佳实践**: 只对 opacity/translate 做动画，避免每帧 relayout；控件层 `HitTestMode.Block`；视频层不参与命中；字幕层 `None`；顶部/底部使用安全区内边距；不依赖 `backdropBlur` 采样视频；屏幕阅读器开启时不自动隐藏；TV 5s/10ft 布局另见 4.2。
- **最新特性**: API 26 `AvoidAreaType.TYPE_FLOAT_NAVIGATION` 适配悬浮导航；API 20 `XComponent.hdrBrightness` 可调 HDR 亮度；API 26 `onGestureCollectIntercept` 用于复杂仲裁（门控）；HDS 组件不作为播放器布局依赖。
- **动效 / 视觉 / 触觉**: 显示 200ms 淡入 + 8vp 上移，隐藏 150ms 淡出；曲线 `cubicBezier(0.2,0,0,1)`；scrim 黑色 0→55%；减少动效/低端设备 0ms；显示时轻触觉（可关）。
- **失败 / 降级**: 安全区为 0（模拟器）→ 顶部 24vp 兜底；系统栏隐藏失败 → 保留状态栏并内缩；旋转闪烁 → 先隐藏 OSD 再布局；折叠/分屏尺寸变化 → 重算不断播；Surface rect 失败 → 使用组件尺寸。
- **性能预算**: OSD 显隐 ≤4ms/帧（OSD 总预算，含布局/绘制/动画；不是重效果预算；播放态重效果目标 0、scrim/控件 ≤1ms，见 91 §7.1）、60fps；无整页重建；布局一次完成；内存增量 ≤200KB；冷启动到可交互 ≤300ms。
- **测试与验收**: 竖/横屏、刘海/挖孔、折叠展开/悬停、平板分栏、2in1 缩放、100 次显隐、屏幕阅读器；通过：控件不被遮挡、无掉帧、无 Surface 重建。
- **风险 / Spike**: XComponent SURFACE 与安全区/transform 的组合（D）；系统栏隐藏策略；多窗口下沉浸式差异；TV 不承诺。

### G-02 控制栏/缓冲/加载态

- **优先级 / 里程碑**: P0 · M1-C。
- **验收等级**: E（状态/控件/错误）；D（弱网/首帧）。
- **用户行为**: 初始加载显示 spinner + “正在打开”；准备完成但首帧未到仍显示加载；播放中卡顿 >300ms 显示中央 spinner 与“缓冲中”；错误显示错误卡；控件按状态置灰（未准备不能播、直播不能拖、无下一集禁用）；缓冲区间显示在进度条。
- **实现方案**: `ControlBar` 绑定 `PlayerUiState`；`LoadingOverlay` 用 300ms 延迟避免闪烁；`BufferingModel` 消费 `BUFFERING_START/END/PERCENT` 并维护 `bufferingSince`；`startRenderFrame` 关初始 loading；错误卡由 G-15 提供；进度条分三层（缓冲 `Progress`、播放 `Slider`、章节刻度）；时间文本 1Hz 更新；标题 `TextOverflow.MARQUEE`。
- **HarmonyOS API**: `Slider`（@7）、`Progress`（@7/8）、`LoadingProgress`（@8）、`Text.textOverflow`（@8）、`on('bufferingUpdate')`（@8）、`on('stateChange')`（@9）、`on('error')`（@9）、`on('startRenderFrame')`（@9）。无权限。
- **最佳实践**: 初始 loading 与 rebuffer 分开文案；缓冲 spinner 延迟 300ms；不要用 `setInterval` 轮询状态；控件禁用要有原因（长按提示）；错误时保留进度与重试；避免布局跳动（固定高度）。
- **最新特性**: API 23 `PlaybackMetricsKey.STALLING_COUNT/TOTAL_STALLING_TIME` 可替换自建统计（门控）；API 26 `getSeekableTimeRanges` 决定拖动可用性；API 20 无系统统计。
- **动效 / 视觉 / 触觉**: spinner 1000ms 线性；错误卡 250ms；缓冲出现 150ms 淡入；减少动效时 spinner 改为静态文字/进度点。
- **失败 / 降级**: 缓冲 10s 未恢复 → 显示“网络较慢”+重试；准备超时 15s → 错误卡；错误态控件全禁；直播缓冲 → 显示“直播缓冲”。
- **性能预算**: 状态切换 ≤2ms；spinner GPU 低成本；1Hz 时间更新；缓冲时不掉 OSD 动画帧。
- **测试与验收**: 正常/首帧慢/中途卡顿/断网/恢复/直播/错误注入/1.2x 码率/1% 丢包；通过：无闪烁、无假死、文案正确。
- **风险 / Spike**: `bufferingUpdate` 百分比语义/频率；`prepared` 到首帧的空窗；弱网下 spinner 与错误边界。

### G-03 单击/双击手势

- **优先级 / 里程碑**: P0 · M1-C。
- **验收等级**: E（手势/区域/状态）；D（触控手感）。
- **用户行为**: 单击空白显示/隐藏 OSD；双击中央播放/暂停；双击左侧后退 10s、右侧前进 10s，并显示 ripple + “-10s/+10s”；双击不触发单击的 OSD 切换；锁定时全部禁用；控件上双击不触发视频手势。
- **实现方案**: 视频层 `GestureGroup(Exclusive, TapGesture({count:2}), TapGesture({count:1}))`；双击用 `event.fingerList[0].localX` 判断三区（<35%、35–65%、>65%）；单击只切 OSD；`onAction` 中 `event.stopPropagation()` 防止冒泡到父；双击 ±10s 用 `seek(clamp(current±10000), SEEK_CLOSEST)`；单击有约 300ms 双击等待，期间不改 OSD（避免“闪一下”）；`TapGestureParameters.distanceThreshold`（@12）限制抖动。
- **HarmonyOS API**: `TapGesture`（@7）、`TapGestureParameters`（@12）、`GestureGroup`（@7）、`GestureEvent.fingerList`（@8）、`seek`（@9/@12）、`vibrator`（@9，VIBRATE）。无权限。
- **最佳实践**: 三区阈值随单手/横屏调整；双击区域避开进度条/锁按钮；`scale>1` 时双击优先交给 G-06 复位，否则播放/暂停；不要同时绑定 `onClick` 与 TapGesture（会双触发）；无障碍用户依赖控件而非双击，控件必须可聚焦；屏幕阅读器的双击是激活语义，不能与播放器双击冲突。
- **最新特性**: API 15 精确手指数（双击仍单指）；API 26 `onGestureCollectIntercept` 可拒绝内置手势；API 20 `onTouchTestDone` 可调试命中链。
- **动效 / 视觉 / 触觉**: 左/右 ripple 300ms 扩散 + 图标；中央图标 150ms；轻触觉；减少动效时 ripple 改为静态高亮。
- **失败 / 降级**: 单击延迟导致“不跟手” → 允许在 Down 时先显示 OSD，双击成功后再执行动作（视觉不闪）；双击误触 → 不提供撤销，仅 toast 提示目标时间；直播双击 → 前进/后退禁用。
- **性能预算**: Down 到 OSD ≤80ms；双击动作 ≤120ms；100 次连点无状态错乱；无手势泄漏到父容器。
- **测试与验收**: 三区双击、单击显隐、快速连点、边缘、控件上、锁定、投屏/PiP、屏幕阅读器；通过：无重复播放/暂停、无 OSD 闪烁、无越界 seek。
- **风险 / Spike**: 300ms 单击延迟与产品预期；系统双击缩放/辅助功能冲突；与 G-04 Pan 的竞争。

### G-04 横滑 seek + HUD

- **优先级 / 里程碑**: P0 · M1-C。
- **验收等级**: E（手势/阈值/HUD）；D（跟手/精度）。
- **用户行为**: 在视频空白区横向拖动，HUD 显示“目标时间 + 快进/快退秒数”；拖动距离映射为时间，长视频加速；松手跳到目标；反向拖回可取消；锁定/控件/边缘不触发；直播只显示“直播”不可拖。
- **实现方案**: 单指 `PanGesture({fingers:1, direction:PanDirection.Horizontal, distance:8})` + `PanGestureHandlerOptions.isFingerCountLimited:true`（@15）；`onActionStart` 记录起点时间、暂停 UI 跟随、进入 `Seeking` 预览；`onActionUpdate` 按 `Δx/viewportWidth * seekSpan` 计算，`seekSpan = clamp(duration*0.1, 30s, 180s)`；超过 2s 拖动加速度 1.5–2×；支持 `SEEK_CONTINUOUS` 时 60–100ms 更新画面，否则只更新 HUD；`onActionEnd` 提交 `SEEK_CLOSEST`；`onActionCancel` 不 seek；HUD 文本 60ms 节流。
- **HarmonyOS API**: `PanGesture`（@7）、`GestureEvent.offsetX/velocityX`（@7/@10）、`seek`/`SEEK_CLOSEST`/`SEEK_CONTINUOUS`（@9/@12/@18）、`isSeekContinuousSupported`（@18）、`on('seekDone')`（@9）、`vibrator`（@9）。无权限。
- **最佳实践**: 先判轴（|dx|>|dy|*1.2 才进入 seek），整段锁定；排除左右 16–24vp（系统返回手势）；排除顶部/底部控件区；多指不进入；4x 倍速下目标时间按实际时钟；拖动中不更新 `timeUpdate` UI；取消必须还原。
- **最新特性**: API 18 连续 seek 提升跟手；API 26 `getSeekableTimeRanges` 限制目标；API 26 `onGestureCollectIntercept` 可做更细区域仲裁；API 20 无新 seek 模式。
- **动效 / 视觉 / 触觉**: HUD 120ms 淡入/80ms 淡出；数值用等宽数字；每 5s 目标变化轻触觉（`haptic.clock.timer`）；减少动效时无淡入。
- **失败 / 降级**: 连续 seek 不支持 → 只显示 HUD，松手一次 seek；seek 超时 → 保留旧位置；源不可 seek → 禁用并提示；边缘误触 → 直接忽略不反馈；直播无 DVR → 不进入手势。
- **性能预算**: HUD 60fps、JS ≤2ms/update；seek ≤20 次/s；拖动 10s 无掉帧；内存无增长。
- **测试与验收**: 慢拖/快甩/反向/取消/边缘/竖屏/横屏/4x/直播/1000 次；通过：目标误差 ≤1s（UI）/≤1 帧（D）、无卡死、无系统返回冲突。
- **风险 / Spike**: 系统返回手势区域与 `setGestureBackEnabled`；AVPlayer 连续 seek 稳定性；HUD 与本地时钟漂移。

### G-05 竖滑亮度/音量 + HUD

- **优先级 / 里程碑**: P0 · M1-C。
- **验收等级**: E（分区/HUD/边界）；D（系统音量/亮度体验）。
- **用户行为**: 左半屏竖滑调亮度，右半屏竖滑调音量；HUD 显示图标+百分比；到 0/100 有边界触觉；不显示 OSD；亮度退出播放器恢复系统值（-1）；应用增益随播放器释放回 1.0，系统音量不受影响；静音/蓝牙路由有状态提示。
- **实现方案**: 单指 `PanGesture({fingers:1, direction:PanDirection.Vertical, distance:8})` + `isFingerCountLimited`；`onActionStart` 判断半区（x<width/2 亮度，否则音量）；亮度：`window.setWindowBrightness(0..1)`，进入时读 `getWindowProperties().brightness`（-1 表示跟随系统，则手势起点取 0.5，不伪造系统值），退出 `setWindowBrightness(-1)`；音量：默认 `AVPlayer.setVolume(0..1)`（应用增益），HUD 标注“应用音量”；可选系统音量面板 `AVVolumePanel`（@12）由按钮触发；读取系统媒体音量用 `AudioVolumeManager.getVolumeByStream(StreamUsage.STREAM_USAGE_MOVIE)`（@20），监听 `on('streamVolumeChange')`（@20）。
- **HarmonyOS API**: `setWindowBrightness`（@9，401/1300002/1300003）、`AVPlayer.setVolume`（@9）、`AudioVolumeManager.getVolumeByStream/getMaxVolumeByStream`（@20）、`on('streamVolumeChange')`（@20）、`AVVolumePanel`（@12）、`vibrator`（@9，VIBRATE）；`AudioManager.setVolume` 需 `ACCESS_NOTIFICATION_POLICY`（不采用）。无亮度权限。
- **最佳实践**: 亮度只影响主窗/前台；不要恢复为 1.0（用 -1.0）；窗口调用节流 50ms；音量手势要标明是应用增益，避免用户误以为改了系统音量；系统音量变化由按键/面板产生时同步 HUD；静音状态检查；外接/蓝牙路由不改变本地增益语义。
- **最新特性**: API 20 按流读音量/音量变化事件；API 22 `display.getBrightnessInfo` 可读 HDR headroom（门控，用于 HDR 亮度提示）；API 26 无新音量写 API；HDS 无关。
- **动效 / 视觉 / 触觉**: HUD 120ms 淡入；条形填充 80ms；到边界 `haptic.effect.hard` 一次；减少动效时直接跳变。
- **失败 / 降级**: `setWindowBrightness` 失败 → 用半透明黑色 overlay 调暗（应用内兜底）；系统音量读取失败 → 从 50% 开始；无 `streamVolumeChange`（API<20）→ 仅在 HUD 打开时轮询；蓝牙绝对音量 → 提示由设备控制。
- **性能预算**: HUD 60fps；窗口亮度调用 ≤20 次/s；音量设置 ≤10 次/s；无音频爆音；CPU ≤1%。
- **测试与验收**: 左右半区、上下边界、静音、蓝牙、投屏、锁屏、2in1、亮度恢复、100 次滑动；通过：手势不串区、HUD 准确、退出恢复、无爆音。
- **风险 / Spike**: 系统媒体音量无公开写 API（P0 风险，已决策用应用增益）；窗口亮度对 HDR 的影响；`getVolumeByStream` 在 API 20 的可用性（已核实 @20）；折叠/横屏分区。

### G-06 捏合缩放/平移画面

- **优先级 / 里程碑**: P0 · M1-C（性能/兼容 D）。
- **验收等级**: E（手势/边界/复位）；D（SURFACE 变换/性能）。
- **用户行为**: 双指捏合缩放画面（1.0–3.0×），放大后单指/双指拖动平移；仅在放大状态双击复位（1× 时双击交给 G-03 播放/暂停）；缩小到 1× 有回弹；缩放不改变字幕/OSD 大小；旋转/切集/退出重置；锁定时禁用。
- **实现方案**: `PinchGesture({fingers:2, distance:5})` 更新 `scale`（clamp 1–3）；放大后启用 `PanGesture({fingers:1})` 平移（clamp 到边界）；只对视频容器做 `.scale({x,y})`/`.translate({x,y})`，字幕/控件在容器外；`scale>1` 时双击复位用 `animateTo({curve: MotionTokens.spring})`（`springMotion(0.35,0.86,0)`，不写 duration），`scale==1` 时不消费双击（G-03 处理）；SURFACE 下变换是否生效待验证，失败则切 TEXTURE 或走 native viewport（B/C）；变换不重建 Surface/不重开解码。
- **HarmonyOS API**: `PinchGesture`（@7，`scale/pinchCenterX/Y`）、`PanGesture`（@7）、`.scale/.translate`（@7）、`XComponentType.SURFACE/TEXTURE`（@10）、`setXComponentSurfaceRect`（@12）、`AVPlayer.videoScaleType`（@9/@20）。无权限。
- **最佳实践**: 只变换视频层；不要用 `videoScaleType` 模拟任意缩放（只有 FIT/FIT_CROP/SCALED_ASPECT）；缩放中心用 pinchCenter；平移边界 = (scale-1)*size/2；避免每帧改布局；TEXTURE 更耗内存/GPU；HDR/DRM 下谨慎切 TEXTURE。
- **最新特性**: API 20 `VIDEO_SCALE_TYPE_SCALED_ASPECT`；API 26 无新缩放 API；API 20 XComponent surface rect 可做 viewport 裁切；HDS 无关。
- **动效 / 视觉 / 触觉**: 松手回弹使用 `springMotion(0.35,0.86,0)`（无固定 duration，以实际 settle 为准）；双击复位 250ms `motion.standard`；达到 1×/3× 轻触觉；减少动效时直接复位。
- **失败 / 降级**: SURFACE 变换无效 → 提示并禁用缩放，或切 TEXTURE（短暂黑屏）；内存不足 → 限制 2×/关闭；DRM/secure → 禁用；旋转 → 重置；字幕对齐 → 缩放时字幕不动（产品确认）。
- **性能预算**: 变换 60fps；GPU 增量 ≤10%（D）；TEXTURE 内存 +1–2 帧缓冲；无解码重启；无掉帧。
- **测试与验收**: 捏合/平移/复位/边界/旋转/切集/4K/HDR/DRM/2in1 触控板/100 次；通过：跟随手指、无黑边错位、无 Surface 丢失。
- **风险 / Spike**: SURFACE 上 scale/translate 的真机行为（Spike G-06-A）；TEXTURE 的 HDR/DRM/功耗；缩放后字幕/截图坐标换算。

### G-07 触摸锁

- **优先级 / 里程碑**: P0 · M1-C。
- **验收等级**: E（锁/解锁/拦截）；D（误触/单手）。
- **用户行为**: 点锁按钮进入锁定：隐藏所有控件与手势，仅保留锁图标（3s 后淡出）；长按锁图标 1.5s（环形进度）或点按后 3s 倒计时解锁；锁定时音量键/电源键仍有效；返回键第一次提示解锁、2s 内第二次退出；旋转保持锁定；切集解除锁定。
- **实现方案**: `Locked` UI 状态 + 全屏透明覆盖层 `HitTestMode.Block` 拦截一切触摸；锁图标独立可点；解锁用 `LongPressGesture({duration:1500})` + 环形进度动画，或双击锁图标 + 3s 倒计时（无障碍替代）；`onBackPress` 返回 true 拦截，记录 lastBackAt；`window.setGestureBackEnabled(false)` 在锁定时可选；切源/错误/退出重置；后台回来保持锁定但显示图标。
- **HarmonyOS API**: `hitTestBehavior`（@9）、`LongPressGesture`（@7）、`onBackPress`（@7）、`setGestureBackEnabled`（@13，仅主窗/1300004）、`vibrator`（@9，VIBRATE）。无权限。
- **最佳实践**: 锁的是“播放器交互”，不是系统音量/电源；解锁必须可发现（环形进度+文案）；不要只靠长按（无障碍用户）；不要永久隐藏锁图标；锁定不暂停播放；全屏返回手势禁用必须提供按钮；切集/错误自动解锁。
- **最新特性**: API 13 返回手势开关；API 26 `onGestureCollectIntercept` 可拦住剩余手势；API 20 `onTouchTestDone` 调试；HDS 无关。
- **动效 / 视觉 / 触觉**: 锁图标 150ms 出现；环形进度 1.5s 线性；解锁中/成功触觉；减少动效时倒计时数字替代环。
- **失败 / 降级**: 用户找不到解锁 → 3s 后显示“长按解锁”；覆盖层失效（系统 bug）→ 回到 OSD 并重锁；返回键被系统接管 → 提供屏幕返回按钮；错误/来电 → 自动解锁并提示。
- **性能预算**: 覆盖层无绘制成本；长按计时 1 个；无额外掉帧；锁定时 CPU 不增加。
- **测试与验收**: 锁定后所有手势/控件/双击/横滑/竖滑/捏合被拦截；长按解锁；返回两次；音量键；旋转；后台；屏幕阅读器；通过：无漏触、无锁死。
- **风险 / Spike**: 返回手势与系统策略；长按与系统双指长按；锁定下字幕/投屏/PiP 行为；无障碍解锁。

### G-08 屏幕锁定/方向锁

- **优先级 / 里程碑**: P0 · M1-C（折叠/多窗口 D）。
- **验收等级**: E（方向状态/持久）；D（折叠/多窗口）。
- **用户行为**: OSD 提供“方向锁”按钮：锁定当前横/竖屏；再点恢复自动旋转；旋转时视频继续（SurfaceLease 重建），OSD 短暂隐藏；折叠展开/合上按新形态重排；迷你播放器不显示方向锁。
- **实现方案**: `OrientationController` 读 `display.rotation`/窗口宽高判断当前方向；锁定时 `setPreferredOrientation(Orientation.LOCKED)`（锁到当前屏幕方向）或 `USER_ROTATION_PORTRAIT/LANDSCAPE`（@12）；解锁回 `AUTO_ROTATION`（受控制中心旋转锁约束）；`setPreferredOrientationWithResult`（@26）读取 `ORIENTATION_APPLIED/IGNORED/PENDING` 用于 UI；监听 `windowSizeChange`/`foldStatusChange` 重算；退出播放器恢复应用默认。
- **HarmonyOS API**: `setPreferredOrientation`（@9，401/1300002）、`Orientation` 枚举（@9/@12）、`setPreferredOrientationWithResult`（@26）、`display.rotation`（@7）、`getFoldStatus/on('foldStatusChange')`（@10）、`on('windowSizeChange')`（@7）。无权限。
- **最佳实践**: 只主窗有效；不要与系统旋转锁对抗（AUTO_ROTATION_RESTRICTED 尊重控制中心）；锁到当前而非硬编码横屏；折叠形态变化不要重启播放；保存用户选择（应用级）；TV/2in1 桌面模式不适用。
- **最新特性**: API 26 带结果的方向 API 可区分“被更高层窗口忽略/待生效”；API 12 USER_ROTATION_* 更精确；API 15 新增折叠状态 `FOLD_STATUS_EXPANDED_WITH_SECOND_EXPANDED`，折叠形态变化需按新状态布局。
- **动效 / 视觉 / 触觉**: 方向图标 200ms 旋转；OSD 在旋转前 100ms 隐藏；轻触觉；减少动效时无旋转动画。
- **失败 / 降级**: 子窗/PiP 调用无效 → 隐藏按钮；折叠/分屏忽略 → 提示“当前窗口不支持”；1300002 → 重试/忽略；SurfaceLoss → K-13 恢复；旋转后黑屏 → 重建 Surface。
- **性能预算**: 方向切换 UI ≤300ms；Surface 重建 ≤500ms（D）；无解码重启（优先 SurfaceLease）；旋转时掉帧 ≤3 帧。
- **测试与验收**: 竖/横、自动/锁定、折叠展开/合上、分屏/悬浮、2in1 缩放、PiP、重启；通过：状态正确、播放不断、无黑屏残留。
- **风险 / Spike**: 旋转导致 XComponent/Surface 重建（D）；折叠姿态与方向组合；系统旋转锁语义；多窗口下主窗限制。

### G-09 边缘防误触

- **优先级 / 里程碑**: P0 · M1-C。
- **验收等级**: E（边缘/返回/配置）；D（曲面屏/折叠）。
- **用户行为**: 左右边缘 16vp、底部导航条 24vp、顶部状态栏区不响应 seek/亮度/音量；边缘单击仍能唤醒 OSD；系统返回手势不被误触发；全屏播放器可临时关闭返回手势（必须提供返回按钮）；设置可选“宽松/标准/严格”。
- **实现方案**: `EdgeGuard` 计算安全/手势区：`getWindowAvoidArea(TYPE_SYSTEM_GESTURE)`、`TYPE_NAVIGATION_INDICATOR`、`TYPE_FLOAT_NAVIGATION`（@26）与固定 16vp 下限取并集；手势层 `responseRegion` 内缩；Pan 的 `onActionStart` 用 `event.fingerList[0].localX/Y` 检查，命中边缘直接忽略；需要时 `setGestureBackEnabled(false)`（全屏播放器）并在 `onPageHide`/退出恢复；`monopolizeEvents(true)` 防止父容器抢手势。
- **HarmonyOS API**: `responseRegion`（@8）、`hitTestBehavior`（@9）、`monopolizeEvents`（@11）、`onTouch`（@7）、`getWindowAvoidArea`（@9）、`AvoidAreaType`（@9/11/26）、`setGestureBackEnabled`（@13，1300004）。无权限。
- **最佳实践**: 不要全局关闭返回手势；只在全屏播放器且提供显式返回；边缘拒绝不震动（避免负反馈）；单击边缘仍要可用；折叠铰链区也算边缘；曲面屏加宽到 24vp；TV 无触摸。
- **最新特性**: API 26 悬浮导航区；API 26 手势采集拦截可实现“区域级”仲裁；API 20 `onTouchTestDone` 可调试命中；HDS 无关。
- **动效 / 视觉 / 触觉**: 无（不应对误触给动画）；设置项切换 150ms。
- **失败 / 降级**: 安全区为 0 → 16vp 兜底；折叠/旋转 → 重算；系统返回手势仍触发 → 保持返回按钮；用户锁死 → 设置里可关闭严格模式。
- **性能预算**: 每次 Down 判断 ≤0.1ms；无额外绘制；1000 次边缘触摸无泄漏。
- **测试与验收**: 左/右/上/下边缘、系统返回、曲面屏、折叠、2in1 触控板、锁定时、1000 次；通过：边缘不 seek/不调亮度、返回可用、无漏触。
- **风险 / Spike**: 系统返回手势策略/应用审核；曲面屏边缘判定；`setGestureBackEnabled` 的 1300004；与 G-07 锁定叠加。

### G-10 画面比例/裁剪/旋转/缩放预设

- **优先级 / 里程碑**: P0 · M1-C。
- **验收等级**: E（预设/旋转/记忆）；D（SURFACE 变换/裁剪）。
- **用户行为**: 菜单可选“适应/填充/16:9/4:3/原始/自定义”；旋转 90/180/270；缩放 1–3×（与 G-06 共用）；预设按文件记忆；旋转后 OSD/字幕仍正立；有黑边/裁切提示；DRM/HDR 不改变色彩。
- **实现方案**: `VideoLayoutModel` 由 `on('videoSizeChange')` 得到源宽高，计算容器尺寸：适应 = 完整显示；填充 = 裁切；16:9/4:3 = 固定比例 letterbox；原始 = 1:1 像素（大屏滚动/缩放）；旋转用容器 `.rotate({angle})` + 宽高交换，或 `setXComponentSurfaceRect` 做 viewport；`AVPlayer.videoScaleType` 只用于 FIT/FIT_CROP/SCALED_ASPECT 三态；自定义比例用容器 `aspectRatio`；按文件存预设。
- **HarmonyOS API**: `videoScaleType`（@9；`VIDEO_SCALE_TYPE_FIT/FIT_CROP` @9，`SCALED_ASPECT` @20）、`on('videoSizeChange')`（@9）、`.aspectRatio`（@7）、`.rotate`（@7）、`.clip`（@7）、`setXComponentSurfaceRect`（@12）、`hdrBrightness`（@20）。无权限。
- **最佳实践**: 不拉伸变形（除非用户选“填充”）；旋转前保存 OSD 状态；字幕安全区随视角更新（S-09）；HDR 亮度用 `hdrBrightness` 而非窗口亮度；切预设不重启解码；记忆按文件指纹。
- **最新特性**: API 20 `SCALED_ASPECT` 可作为“按比例缩放”新档；API 20 `hdrBrightness` 支持 HDR 相对亮度；API 26 无新比例 API；HDS 无关。
- **动效 / 视觉 / 触觉**: 预设切换 200ms；旋转 250ms；轻触觉；减少动效时直接切换。
- **失败 / 降级**: 未知宽高 → 适应；旋转 + SURFACE 失败 → 保持原方向并提示；DRM/secure → 禁用截图但允许旋转；自定义比例越界 → clamp；记忆冲突 → 默认适应。
- **性能预算**: 切换 ≤200ms、无解码重启；旋转掉帧 ≤3 帧；GPU 增量 ≤5%；内存不增长。
- **测试与验收**: 16:9/4:3/2.35/竖屏/方形源；6 种预设；四向旋转；切集/重启记忆；4K/HDR/DRM；通过：无变形/黑边错误、OSD 正立、字幕不越界。
- **风险 / Spike**: SURFACE 上 rotate/scale 的真机支持（Spike G-10-A）；HDR 旋转色偏；自定义比例与安全区；记忆键。

### G-11 安全区/刘海/挖孔适配

- **优先级 / 里程碑**: P0 · M1-C。
- **验收等级**: E（内边距/横竖屏）；D（刘海/折叠/多窗口）。
- **用户行为**: 视频铺满全屏（可延伸到刘海下），但返回/标题/进度/字幕不被刘海、挖孔、手势条遮挡；横屏时左右刘海内缩；折叠展开后重新布局；系统栏隐藏/显示正确；字幕安全区与 OSD 一致。
- **实现方案**: `SafeAreaModel` 在 `onPageShow`/`avoidAreaChange`/`windowSizeChange` 时读取 `getWindowAvoidArea(TYPE_SYSTEM/CUTOUT/SYSTEM_GESTURE/NAVIGATION_INDICATOR/FLOAT_NAVIGATION)`；顶部 padding = max(status, cutout.top)；底部 = max(nav indicator, gesture.bottom)；横屏左右 = cutout.left/right；OSD 用 padding 内缩；XComponent 用 `setXComponentSurfaceRect` 铺满真实窗口（沉浸式）；背景层用 `expandSafeArea`；字幕层用同一 SafeAreaModel（S-09）。
- **HarmonyOS API**: `getWindowAvoidArea`（@9）、`on('avoidAreaChange')`（@9）、`AvoidAreaType`（@7/9/11/26）、`setWindowLayoutFullScreen`（@9）、`setSpecificSystemBarEnabled`（@11）、`setXComponentSurfaceRect`（@12）、`expandSafeArea`（@10）、`SafeAreaType/SafeAreaEdge`（@10）。无权限。
- **最佳实践**: 不要硬编码状态栏高度；模拟器可能返回 0，必须兜底；Surface 区域与控件区域分离；旋转/折叠后重新读取而不是缓存；键盘弹出（搜索/备注）用 KEYBOARD 区；多窗口下安全区可能变化；TV overscan 另算。
- **最新特性**: API 26 `TYPE_FLOAT_NAVIGATION`；API 20 `setXComponentSurfaceRect` 跨平台（@20 crossplatform）；API 26 折叠新形态；HDS 无关。
- **动效 / 视觉 / 触觉**: 内边距随旋转由系统动画；不自定义；减少动效无影响。
- **失败 / 降级**: 安全区 0 → 顶部 24vp/底部 16vp 兜底；刘海极性错误 → 用 `visible` 判断；折叠/分屏 → 重算一次；Surface rect 失败 → 组件尺寸；系统栏隐藏失败 → 保留并内缩。
- **性能预算**: 读取 ≤1ms；重排一次；无每帧计算；旋转时掉帧 ≤3。
- **测试与验收**: 刘海/挖孔/瀑布屏、横屏左右刘海、折叠展开/悬停、平板、2in1、分屏、模拟器 0 安全区；通过：无遮挡、无越界、字幕安全。
- **风险 / Spike**: 模拟器与真机差异；折叠铰链区；Surface rect 与控件坐标；系统栏隐藏策略。

### G-12 单手模式

- **优先级 / 里程碑**: P0 · M1-C。
- **验收等级**: E（布局/开关/禁用设备）；D（可达性手感）。
- **用户行为**: 手机竖屏可开“单手模式”：把顶部返回/标题与底部控制的关键操作集中到屏幕下半部，控件缩小约 10%；进度条与播放键仍在拇指区；平板/2in1/TV 不显示入口；旋转/横屏自动关闭或重排；设置记忆。
- **实现方案**: `OneHandController` 根据 `UIContext.getWindowWidthBreakpoint()`（WIDTH_SM/XS）与 `deviceInfo.deviceType` 启用；底部控制簇锚定在底部安全区上方，顶部返回/标题按需下移到拇指可达区（不超出屏幕/安全区），整体 `scale(0.9)`；进度条高度不变（热区 ≥40vp）；面板 `bindSheet` 从底部弹出；手势区域与 OSD 同步调整（避免 HUD 被拇指遮住）；退出/旋转复位。
- **HarmonyOS API**: `.translate/.scale`（@7）、`align/justifyContent`、`UIContext.getWindowWidthBreakpoint()`（@13）、`deviceInfo.deviceType`（@6）、`bindSheet`（@10）。无权限。
- **最佳实践**: 只做视觉位移，不改变焦点顺序；保持 48vp 主控件、40vp 最小热区；不把返回键移走；字幕/进度不被遮挡；横屏/平板禁用；大字体下重新计算；开关可发现。
- **最新特性**: API 13 断点 API 替代手写宽度；HDS 不参与；API 20 无新单手 API。
- **动效 / 视觉 / 触觉**: 250ms 标准曲线下移；开关轻触觉；减少动效时直接切换。
- **失败 / 降级**: 小窗/分屏 → 按实际宽度判断；折叠展开 → 自动关闭；字体 2× → 控件可能溢出，改两行；用户误开 → 设置可关。
- **性能预算**: 切换一次布局 ≤16ms；无每帧计算；不影响播放。
- **测试与验收**: 手机竖/横、折叠合上/展开、平板、2in1、分屏、字体 2×、100 次切换；通过：拇指可达、无遮挡、焦点顺序正确。
- **风险 / Spike**: 单手与字幕/进度条遮挡；横屏禁用策略；折叠形态判定；无障碍焦点。

### G-13 无障碍布局/焦点顺序

- **优先级 / 里程碑**: P0 · M1-C（读屏真机 D）。
- **验收等级**: E（语义/焦点/大字/高对比）；D（读屏真机未验收）。
- **用户行为**: 读屏按逻辑顺序朗读“返回、标题、播放/暂停、进度 1:23/45:00、下一集、倍速 1.0×、字幕、音轨、更多”；按钮朗读动作与状态；进度条可增减；焦点可见；键盘/遥控可操作；字体放大 2× 不截断；高对比下文字/图标清晰；状态变化有播报但不过度。
- **实现方案**: 每个控件 `accessibilityGroup(true)` + `accessibilityText`（动作+状态）+ `accessibilityDescription`（进度/时间）；装饰层 `accessibilityLevel('no-hide-descendants')`；`accessibilityRole(BUTTON/SLIDER/LOADING_PROGRESS)`（@18）；开关类用 `accessibilityChecked/Selected`；`focusable(true)`、`tabIndex` 按视觉顺序、`defaultFocus` 到播放键；`onKeyEvent` 支持方向键/Enter/Space；状态变化用 `accessibility.sendAccessibilityEvent` + `textAnnouncedForAccessibility`（@12）节流（≥1s）；读屏开启时 OSD 不自动隐藏（`isScreenReaderOpenSync` @18）；大字体用 `maxFontScale(2)`/`heightAdaptivePolicy`，并用 `UIContext.isFollowingSystemFontScale/getMaxFontScale` 监听。
- **HarmonyOS API**: `accessibilityText`（@12）、`accessibilityDescription`（@10）、`accessibilityGroup`（@12）、`accessibilityLevel`（@12）、`accessibilityChecked/Selected`（@11）、`accessibilityRole`（@18）、`focusable`（@8）、`tabIndex/defaultFocus/groupDefaultFocus`（@9）、`focusBox`（@12）、`onKeyEvent`（@7）、`keyboardShortcut`（@10）、`sendAccessibilityEvent`（@9）+ `textAnnouncedForAccessibility`（@12）、`isScreenReaderOpenSync`（@18）、`UIContext` 字体缩放（@13）、`Text.maxFontScale`（@12）。无权限。
- **最佳实践**: 热区 ≥40×40vp（主控件 48vp）；对比度 ≥4.5:1；不只用颜色表达状态；焦点顺序与视觉一致；读屏时禁止自动隐藏/自动切集倒计时；播报节流；进度播报用“已播放/剩余”而非每帧；屏幕阅读器双击是激活，不能与播放器双击冲突；字幕/错误也要可读。
- **最新特性**: API 18 accessibilityRole；API 12 播报文本；API 23 减少动效；API 18 `isScreenReaderOpenSync`；API 20 无新读屏 API；HDS 组件不保证语义，标准 ArkUI 优先。
- **动效 / 视觉 / 触觉**: 焦点框 150ms；读屏不依赖动效；减少动效时无过渡；焦点移动轻触觉可选（读屏下关闭）。
- **失败 / 降级**: 读屏不可用（模拟器）→ 用焦点/键盘验收；大字溢出 → 两行/滚动/缩小非关键文本；高对比无系统 API → 应用内“高对比”开关；播报过频 → 合并。
- **性能预算**: 语义树更新 ≤2ms；播报 ≤1 次/s；焦点移动 ≤50ms；大字体布局 ≤16ms。
- **测试与验收**: 读屏（D）、键盘 Tab/方向键、字体 1×/2×、高对比、横竖屏、锁/错误/字幕、RTL 预留；通过：顺序正确、无截断、无重复播报、可完成播放全流程。
- **风险 / Spike**: 真机读屏不可用（D）；Role 支持差异；大字体重排；高对比无系统查询 API；与双击手势冲突。

### G-14 媒体信息/统计面板

- **优先级 / 里程碑**: P0 · M1-C。
- **验收等级**: E（字段/复制/脱敏）；D（统计准确性）。
- **用户行为**: 面板分“媒体/统计”：容器/视频编码/profile/level/分辨率/原始分辨率/帧率/码率/HDR/色深、音频编码/声道/采样率/位深/语言、字幕/音轨列表、引擎（A/B/C）、解码器（硬/软）、缓冲/卡顿次数/时长、时钟漂移、丢帧（Native）、URL（脱敏）；可复制/导出诊断；统计 1Hz 刷新；缺字段显示“未知”而不是 0。
- **实现方案**: `MediaInfoModel`：`AVMetadataExtractor.fetchMetadata()`（时长/宽高/轨道总数/采样率/封面，超时 2s；**不含码率/帧率**，后者取自轨道表）+ `getTrackDescription()`（`MediaDescriptionKey` 的 codec_mime/bitrate/frame_rate/hdr_type/original_width/original_height/channel_count/sample_rate/sample_depth/language）+ `AVPlayer.width/height/state/duration/currentTime/videoScaleType` + K-12 能力探测（解码器/硬解/实例）+ 自建 counters（buffering 起止、stall 次数/累计、seek 耗时、AV drift）+ `getPlaybackStatisticMetrics()`（@23 门控）；`getSeekableTimeRanges()`（@26）显示可 seek 区间；URL 去掉 query/userinfo，局域网 IP 打码；导出走 T-08。
- **HarmonyOS API**: `createAVMetadataExtractor/fetchMetadata`（@11；`fetchMetadataWithTimeout` @26）、`getTrackDescription`（@9）、`MediaDescriptionKey`（@9）、`AVPlayer` 属性（@9）、`getPlaybackStatisticMetrics/PlaybackMetricsKey`（@23）、`getSeekableTimeRanges`（@26）、`pasteboard.getSystemPasteboard`（@6）、`ShareController`（@11）。无权限。
- **最佳实践**: 元数据异步/超时；不阻塞首帧；区分“容器标称”与“实测”；不把码率当实时带宽；统计用单调时钟；URL/凭据脱敏；Native 指标与 A 指标分栏；1Hz 刷新不用动画；复制内容带版本/设备/引擎。
- **最新特性**: API 23 系统统计（准备/连接/下载/卡顿/唇音异步）；API 26 唇音异步总时长与可 seek 区间；API 20 无系统统计，必须自建；6.1 ShareKit 增强诊断导出（@23）。
- **动效 / 视觉 / 触觉**: 面板 300ms；数字等宽；1Hz 更新无动画；复制成功轻触觉；减少动效无影响。
- **失败 / 降级**: 元数据不可用 → 显示已知字段 + “未知”；统计 API 不存在（API 20）→ 隐藏系统区、显示自建区；超时 → 取消并保留；复制失败 → toast；DRM 不显示密钥/许可证细节。
- **性能预算**: 面板打开 ≤300ms；1Hz 更新 ≤1ms；元数据 ≤200ms（本地）/≤2s（远程，超时）；内存 ≤2MB；不影响播放。
- **测试与验收**: MP4/MKV/HLS/TS、HDR/10bit、多音轨/字幕、缺失元数据、DRM、API 20/23/26、1h 统计、复制/导出；通过：字段合理、无 0 假值、脱敏、无卡顿。
- **风险 / Spike**: AVPlayer 不暴露编码器名/level；统计准确性（D）；`fetchMetadata` 对网络源慢；隐私脱敏。

### G-15 空态/错误态/重试/诊断

- **优先级 / 里程碑**: P0 · M1-C。
- **验收等级**: E（分类/重试/复制）；D（真实网络错误）。
- **用户行为**: 空态（无历史/无播放列表/搜索无结果/无网络）给出图标+一句原因+主行动；错误态按类别显示“网络不可用/文件不存在/格式不支持/解码失败/DRM 受限/权限不足/存储不足”；提供“重试/换引擎/复制诊断/返回”；重试有次数与退避；复制内容脱敏。
- **实现方案**: `ErrorPresenter` 把 `AVErrorCode` + 应用错误码映射为 `{category,userText,actions,diagnosticCode}`：网络 `5411001-5411012`（DNS/超时/网络/SSL/404/cleartext）、格式 `5400106/801`、IO `5400103`、超时 `5400104`、服务 `5400105`、音频中断 `5400107`、参数越界 `5400108`、连续 seek 不支持 `5410002`、参数 `401`、权限 `201`；重试策略：网络最多 2 次指数退避（1s/3s），格式/DRM 不重试；引擎回退仅在 M2 阶段且源被 B/C 支持时提供；重试用 `reset()`+`setMediaSource()`+`prepare()`，保留位置；诊断包含设备/API/引擎/能力/最近 200 条脱敏日志。
- **HarmonyOS API**: `on('error')`（@9）、`ErrorCallback` 的 `code/message/name`、`reset()`（@9）、`prepare()`（@9）、`promptAction.showToast`（@9）、`ShareController`（@11）、`pasteboard.getSystemPasteboard`（@6）。权限错误 `201`；网络权限见 N-01。
- **最佳实践**: 不把原始错误码当主文案；保留可操作项；不无限重试；错误后必须 `reset()` 才能复用；区分“可重试/需换源/需设置”；空态不要只写“暂无数据”；诊断脱敏；错误卡不遮挡返回。
- **最新特性**: API 26 无新错误 API；API 23 统计可附到诊断；6.1 分享增强；HDS 无关。
- **动效 / 视觉 / 触觉**: 错误卡 250ms 淡入；重试按钮 loading；失败轻触觉 `haptic.notice.fail`（可关）；减少动效时直接显示。
- **失败 / 降级**: 重试仍失败 → 显示最终错误 + 换引擎/返回；无网络 → 提供“去设置/重试”；权限拒绝 → 说明并允许本地播放；诊断导出失败 → 复制到剪贴板；错误卡期间禁止自动隐藏。
- **性能预算**: 错误出现 ≤100ms；重试无泄漏；100 次重试内存稳定；诊断生成 ≤300ms。
- **测试与验收**: 注入 5400101–5411011/401/201/801、404、断网、DNS 失败、SSL 失败、损坏文件、DRM、空间满、权限拒绝、100 次重试；通过：分类正确、可恢复、无崩溃。
- **风险 / Spike**: 错误码覆盖不全；AVPlayer 错误后状态机；引擎回退 UX（K-14）；诊断隐私。

### G-16 播放列表/队列 UI

- **优先级 / 里程碑**: P0 · M1-C。
- **验收等级**: E（CRUD/排序/多选/去重/搜索）；D（切集/1 万条）。
- **用户行为**: 播放器内“选集/队列”面板显示当前项高亮、序号、时长、来源；可拖拽排序、多选删除、去重、搜索、清空；点击切集；当前项不可静默删除；平板分栏时列表常驻；空队列有引导。
- **实现方案**: `PlaybackQueue`（items/currentIndex/repeat/shuffle）为唯一数据源；UI 用 `List`+`LazyForEach`+`ListItemGroup`（剧集分组）；拖拽 `onItemDragStart/onItemDrop`（@8）；删除 `swipeAction`（@9）+ 确认；多选模式用 Checkbox；搜索 `Search`（@8）防抖 200ms；去重按 `fileKey`；切集 `reset()+setMediaSource()+prepare()`（API 20），API 26 可选 playlist；队列持久化 RDB；切集时 SurfaceLease 保持，UI 显示短暂 loading。
- **HarmonyOS API**: `List`/`ListItem`（@7）、`ListItemGroup`（@10）、`LazyForEach`（@7）、`onItemDragStart/onItemDrop`（@8）、`swipeAction`（@9）、`Search`（@8）、`bindSheet`（@10）、AVPlayer playlist（@26，门控）、`setMediaSource`（@12）。无权限。
- **最佳实践**: 虚拟化 + 稳定 key；10k 条不一次性建节点；拖拽只在编辑态；切集不重建列表；当前项删除先切下一项；搜索不改变队列；重复项提示；面板打开时禁止视频手势；切集保留倍速/字幕/音轨偏好。
- **最新特性**: API 26 `addPlaybackMediaSource/advanceToNextMediaSource/playlistLoopMode` 可减少应用层切源黑场（门控）；API 26 `LazyForEachOptions.memoryOptimizationStrategy`（`ENABLE_AUTO_CACHE_OPTIMIZATION`）可降低大列表内存（门控）；API 20 必须应用层管理；6.1 列表性能改进；HDS 列表非唯一路径。
- **动效 / 视觉 / 触觉**: 面板 300ms；排序 200ms；删除 200ms；切集轻触觉；减少动效时直接更新。
- **失败 / 降级**: 切集失败 → 保留当前项 + 错误卡；文件缺失 → 标灰并允许移除；10k 条卡顿 → 分页/分段；队列为空 → 返回媒体库；重复 URI → 去重提示。
- **性能预算**: 打开 1k 条 ≤250ms；10k 条滚动 60fps（D）；切集 UI ≤300ms、黑场 ≤1s（D）；内存 ≤30MB/10k 元数据。
- **测试与验收**: CRUD、拖动、多选、删除当前项、去重、搜索、空队列、10k、切集 100 次、API 20/26；通过：数据一致、无错位、无泄漏。
- **风险 / Spike**: AVPlayer playlist 仅 @26；切源 Surface/时钟重建；队列与播放列表（L-11）语义；1 万条性能 D。

### G-17 字幕/音轨/倍速/投屏/PiP 入口

- **优先级 / 里程碑**: P0 · M1-C。
- **验收等级**: E（面板/状态/置灰）；D（投屏/PiP/切轨）。
- **用户行为**: 底部/更多面板集中入口：字幕（内封/外挂/双字幕/延迟）、音轨（语言/声道/关闭）、倍速（预设/长按提示）、投屏（设备列表）、PiP（进入/退出）；当前值高亮；不可用项置灰并给出原因（直播、DRM、本地源无代理、设备不支持）；面板不触发视频手势。
- **实现方案**: `PanelController` 单开（none/speed/subtitle/audio/cast/pip/more），`bindSheet` 打开；字幕面板复用 05 的轨道/外挂/延迟；音轨用 `getTrackDescription()` 过滤 `MEDIA_TYPE_AUD`，`selectTrack(index)`（@12），失败回滚；倍速复用 P-03；投屏 `AVCastPickerHelper.select()`（@14）或内嵌 `AVCastPicker`（@10）；PiP `PiPWindow.isPiPEnabled()`（@11）后 `create({context, componentController, navigationId, templateType}, xcomponent)`（@12；config 必填 `context/componentController`）；面板层 `HitTestMode.Block`；关闭恢复焦点。
- **HarmonyOS API**: `bindSheet`（@10）、`getTrackDescription`（@9）、`selectTrack/deselectTrack`（@12）、`getCurrentTrack`（@26，门控）、`setPlaybackRate`（@20）、`AVCastPickerHelper`（@14）、`AVCastPicker`（@10）、`PiPWindow`（@11/12，`handleId` @22）、`AVSession`（@9）。无权限（投屏设备发现由系统）。
- **最佳实践**: 只展示真实可用项；置灰项用 `accessibilityDescription` 说明原因；切换失败必须回滚 UI；投屏前检查源是否 `mediaUri` 可代理（C-05）；本地/鉴权源未代理时禁用并提示；PiP 前检查 `isPiPEnabled` 与设备形态；TV 不显示 PiP；切轨不暂停画面（A 可能短暂黑帧）。
- **最新特性**: API 14 `AVCastPickerHelper`；API 22 PiP `handleId`；API 26 `getCurrentTrack` 可回显当前轨道（API 20 需应用自己记）；API 20 无投屏新 API；HDS 无关。
- **动效 / 视觉 / 触觉**: 面板 300ms；选中项 150ms；图标激活态；轻触觉；减少动效时直接切换。
- **失败 / 降级**: 无投屏设备 → 空态；投屏失败 → 回滚本地并提示（C-06）；PiP 不可用 → 隐藏；切轨失败 → 保持原轨 + toast；DRM → 禁止投屏/截图但允许音轨。
- **性能预算**按 `PB-UI-03` 分别验收面板打开和关闭。切轨确认（D）按音轨 `PB-SWITCH-01`、字幕轨 `PB-SWITCH-02`、视频轨或码率 `PB-SWITCH-03` 分别判定。投屏首帧按 `PB-CAST-01`（D），PiP 进入按 `PB-BG-02`（D 未验收）。切轨时保持音频连续。数值见 [92 §3.3](92-performance.md#33-全场景预算总表目标--护栏--失败)。
- **测试与验收**: 每个面板、当前值回显、不可用置灰、切轨 100 次、投屏本地/网络/DRM、PiP 进/出/恢复、锁定/面板互斥；通过：无错位、无卡死、失败可恢复。
- **风险 / Spike**: AVPlayer 内封音轨/字幕轨能力边界（05）；本地源投屏需代理；PiP 设备限制；TV 不承诺。

### G-18 分享/Open With UI

- **优先级 / 里程碑**: P0 · M1-C。
- **验收等级**: E（系统分享/链接/校验）；D（跨应用/DRM）。
- **用户行为**: “分享”打开系统分享面板，分享文件或链接（带标题/缩略图）；“用其他应用打开”调起 Open With；外部链接/深链进入播放器前显示来源与确认；DRM/隐私内容不导出；分享取消无副作用。
- **实现方案**: `ShareController(new SharedData(record)).show(context, options)`（@11）；本地文件用 `SharedRecord` 的文件 URI/`utd`，网络源用链接；缩略图用 P-13/封面；Open With 用 `Want` + `startAbility`，MIME 从元数据；深链在 G-27/X-12 校验 scheme/host/path/参数长度；分享前检查 `enableSecure`/DRM/隐私锁；不把本地绝对路径写进文案。
- **HarmonyOS API**: `ShareController/SharedData/SharedRecord`（@11，6.1/`@23` 增强）、`Want/startAbility`（@9）、`AVMetadataExtractor`（封面）、`photoAccessHelper`（缩略图）。无权限。
- **最佳实践**: 分享链接而非本地路径（除非用户选文件）；token/query 脱敏；不分享 DRM 密钥；分享前确认；无应用时兜底复制链接；Open With 校验 MIME/扩展名；外部来源二次确认；分享面板关闭恢复播放状态。
- **最新特性**: 6.1 Share Kit @23 增强（多记录/预览/锚点）；API 26 无新分享 API；HDS 无关。
- **动效 / 视觉 / 触觉**: 系统面板；播放器内分享按钮 150ms；轻触觉；减少动效无影响。
- **失败 / 降级**: 无分享应用 → toast/复制；权限拒绝 → 说明；DRM → 禁用；文件缺失 → 重新导入；深链非法 → 拒绝并提示。
- **性能预算**: 打开面板 ≤200ms；缩略图 ≤100ms（缓存）；不阻塞播放。
- **测试与验收**: 本地/网络/DRM/隐私锁、无应用、取消、深链恶意参数、Open With 100 次；通过：无越权、无泄漏、可返回。
- **风险 / Spike**: ShareKit 在 OpenHarmony/HMS 的可用性；本地 URI 授权；深链安全（X-12）。

### G-19 触觉/音效反馈

- **优先级 / 里程碑**: P1 · M2。
- **验收等级**: E（开关/降级）；D（手感/设备支持）。
- **用户行为**: 关键动作有轻触觉：播放/暂停、锁定/解锁、设 A/B、书签、切集、seek 每 5s、边界；可在设置关闭；静音/省电/不支持设备自动无感；不连续震动。
- **实现方案**: `HapticService` 语义 token 与 effectId 映射：`tick`→`haptic.clock.timer`（seek/逐帧）、`soft`→`haptic.effect.soft`（播放/暂停/选中）、`medium`→`haptic.effect.hard`（锁/解锁）、`success`→`haptic.notice.success`（书签/截图）、`warning`→`haptic.notice.fail`（错误）；`isSupportEffectSync(effectId)`（@12）预检；`startVibration({type:'preset',effectId,count:1},{id:0,usage:'unknown'})`（@9）；50ms 去重；Slider 自带 `enableHapticFeedback`（@18）但需统一开关；音效可用 `audioHaptic`（@11）或系统音，默认关闭（避免与媒体音频冲突）。
- **HarmonyOS API**: `vibrator.startVibration`（@9）、`isSupportEffectSync`（@12）、`VibratePreset/VibrateEffect`（@9/12）、`Slider.enableHapticFeedback`（@18）、`audioHaptic`（@11）；权限 `ohos.permission.VIBRATE`（system_grant/normal，@7）。
- **最佳实践**: 默认只对“确认类”动作震动；不要在拖动每帧/每 1s 震动；用户开关优先；静音模式尊重系统策略；不支持设备 no-op；省电模式关闭；无障碍减少动效不必然关闭触觉，但提供独立开关。
- **最新特性**: `haptic.effect.soft/hard/sharp` 与 `haptic.notice.*` 可用（SDK 字符串已核对）；API 18 Slider 原生触觉；API 26 无新触觉 API；HDS 无关。
- **动效 / 视觉 / 触觉**: 本文档即触觉规格；时长/强度由 preset 决定；不叠加视觉抖动；减少动效时只保留确认触觉。
- **失败 / 降级**: 权限拒绝 → 关闭并提示；不支持 → 静默；震动队列堆积 → 丢弃旧请求；模拟器无马达 → 无感。
- **性能预算**: 单次调用 ≤5ms；≤10 次/min（正常使用）；无电量异常；不阻塞 UI。
- **测试与验收**: 每个动作、开关关、静音、低电量、不支持设备、1000 次；通过：无漏振/连振、可关闭、无崩溃。真机 D 未验收。
- **风险 / Spike**: effectId 设备差异；震动与音频共振；权限合规；用户反感。

### G-20 外接键盘/手柄快捷键

- **优先级 / 里程碑**: P1 · M2。
- **验收等级**: D（需真机/2in1）；E（键位映射可模拟部分验收）。
- **用户行为**: 2in1/平板外接键盘：Space 播放/暂停，←/→ 5s，Shift+←/→ 30s，↑/↓ 音量，M 静音，F 全屏，Esc 退出全屏/返回，`,`/`.` 逐帧，L 锁定，`[`/`]` 倍速；手柄：A 播放，方向键 seek，肩键倍速；焦点可见；不干扰文本输入。
- **实现方案**: 播放器根节点 `focusable(true).defaultFocus(true)`；`onKeyEvent`（@7）处理 `KeyEvent.keyCode/keyType`，长按重复节流 10Hz；页面级用 `keyboardShortcut`（@10）注册带修饰键组合；`KeyCode` 常量（SPACE 2050/DPAD_LEFT 2014/RIGHT 2015/ENTER 2054/ESCAPE 2070）；静音用 `setMediaMuted(MEDIA_TYPE_AUD, muted)`（@12）；手柄事件 `SourceType.JOYSTICK`/`SourceTool`；焦点在控件时方向键先走焦点，Enter/Space 激活控件且根节点不再重复处理；搜索/备注输入框聚焦时暂停快捷键；TV D-pad 同机制（M3）。
- **HarmonyOS API**: `onKeyEvent`（@7）、`keyboardShortcut`（@10）、`KeyCode`（@9）、`setMediaMuted`（@12）、`focusable`（@8）、`tabIndex/defaultFocus`（@9）、`FocusBoxStyle`（@12）、`KeyEvent.stopPropagation`。无权限。
- **最佳实践**: 只在播放器页生效；不劫持系统级快捷键；Esc 先退全屏再退出；输入框聚焦时禁用；键位提示面板；手柄映射可配置；TV overscan/焦点框；无键盘设备不显示提示；长按重复不触发 100 次 seek。
- **最新特性**: API 10 keyboardShortcut；API 20 无新键鼠 API；API 26 无；2in1 生态；TV 焦点 M3。
- **动效 / 视觉 / 触觉**: 焦点框 150ms；按键触发 OSD 显示；轻触觉可选；减少动效无影响。
- **失败 / 降级**: 键位冲突 → 用户配置；手柄不支持 → 忽略；焦点丢失 → 点击恢复；输入法拦截 → 先失焦；TV 遥控差异（M3）。
- **性能预算**: 按键响应 ≤50ms；长按 seek ≤10 次/s；无重复事件风暴；CPU 忽略不计。
- **测试与验收**: 2in1 键盘、蓝牙键盘、手柄、TV 遥控（M3）、输入框聚焦、100 次按键；通过：映射正确、无卡顿、无冲突。真机 D 未验收。
- **风险 / Spike**: KeyCode 设备差异；手柄映射未标准化；TV 焦点/overscan；与系统快捷键冲突。

## 4. 横向规格

### 4.1 手势冲突矩阵

| 手势/输入 | 作用区 | 冲突 | 仲裁 | 降级 |
|---|---|---|---|---|
| 单击 | 视频空白 | 双击等待、控件点击 | `GestureGroup.Exclusive(Tap2,Tap1)`；控件 `Block` | 单击延迟 ≤300ms；Down 先显示 OSD |
| 双击 | 视频三区 | 单击、系统辅助功能 | Tap2 优先；三区判定；锁定/面板拒绝 | 系统读屏双击不进入 |
| 长按 | 视频空白 | Pan、字幕选择 | 500ms 阈值；Exclusive；字幕层 None | 控件/锁定不触发 |
| 横滑 Pan | 视频空白 | 系统返回、竖滑、双击 | 先判轴；左右 16–24vp 排除；`isFingerCountLimited` | 只显示 HUD，松手 seek |
| 竖滑 Pan | 左右半屏 | 横滑、系统通知栏 | 先判轴；顶部/底部排除；`monopolizeEvents` | 失败不调节 |
| 捏合 Pinch | 视频 | 单指 Pan | 双指精确限制（@15）；Pinch 优先 | 不支持则禁用缩放 |
| 缩放后 Pan | 视频 | 页面滚动/返回 | 仅放大后启用；边界 clamp | 复位或禁用 |
| 触摸锁 | 全屏覆盖 | 所有触摸/返回 | `HitTestMode.Block`；`onBackPress` 拦截 | 长按/倒计时解锁 |
| 边缘 | 左右/底/顶 | 所有手势 | 安全区/固定 16vp 并集；`setGestureBackEnabled` | 返回按钮兜底 |
| 键盘/手柄 | 播放器页 | 焦点/输入 | 输入框聚焦时禁用；`onKeyEvent` | 显示快捷键帮助 |

### 4.2 设备形态与断点/TV 差异

| 形态 | 布局 | 手势 | 限制/差异 |
|---|---|---|---|
| 手机竖屏 | 底部控制、单手可选、字幕底部安全区 | 全手势 | 刘海/挖孔；折叠按 phone |
| 手机横屏 | 左右分栏控制、全屏沉浸 | 全手势 | 左右刘海；系统返回 |
| 折叠展开 | 宽屏重排、可导航分栏 | 全手势 | `getFoldStatus`；铰链避让；不重启 |
| 折叠悬停 | 上半画面、下半控制（可选） | 全手势 | 悬停姿态；真机 D |
| 平板 | 导航分栏 + 播放器全屏；控件最大宽 1200vp | 全手势 + 键盘 | 不做单手；多窗口 |
| 2in1 | 可缩放窗口、鼠标 hover、键盘快捷键 | 鼠标/键盘/触控板 | `setWindowLimits` 最小尺寸；无方向锁/单手；D |
| TV（M3） | 10ft、overscan 5%、焦点框 | 仅 D-pad/遥控 | 无触摸/无 PiP/无触摸锁/无单手；不承诺 HDS |
| 多窗口/分屏 | 按实际窗口断点重排 | 全手势 | 失焦暂停策略；安全区变化；D |

### 4.3 无障碍/大字体/高对比/减少动效检查表

| 项 | 要求 | 验证 |
|---|---|---|
| 语义 | 每个控件有动作+状态标签；装饰层 `no-hide-descendants` | 读屏 D / 焦点 E |
| 焦点 | 视觉顺序 = 焦点顺序；播放键 `defaultFocus`；无焦点陷阱 | 键盘 E |
| 热区 | 主控件 48vp，最小 40×40vp | 模拟器坐标 E |
| 对比 | 文字/图标 ≥4.5:1（大文本 3:1）；scrim 保证 | 截图工具 E |
| 大字体 | 跟随系统 1–2×；不截断；两行/滚动 | 字体 2× E |
| 高对比 | 应用内开关；边框/描边增强；不只靠颜色 | E |
| 减少动效 | API 23 系统开关 + 应用开关；过渡 0ms/淡入 | E；API 20 用应用开关 |
| 播报 | 状态变化播报 ≤1 次/s；进度用区间 | 读屏 D |
| 自动隐藏 | 读屏开启时不隐藏；暂停时延长 | E |

### 4.4 动效/视觉/触觉 token（与 90/91 对齐）

| Token | 值 | 用途 |
|---|---|---|
| `motion.fast` | 120ms / `cubicBezier(0.2,0,0,1)` | HUD、图标反馈 |
| `motion.normal` | 200ms / 同上 | OSD 淡入、按钮选中 |
| `motion.exit` | 150ms / `cubicBezier(0.4,0,1,1)` | OSD 淡出 |
| `motion.panel` | 300ms / `motion.standard`（固定曲线） | 面板/结束卡；不写 spring |
| `motion.spring` | `springMotion(0.35,0.86,0)`（无 duration） | 缩放回弹、复位 |
| `scrim` | 黑色 0→55% | 控件可读性 |
| 触觉 | `haptic.clock.timer`、`haptic.effect.soft/hard`、`haptic.notice.fail` | G-19 |
| 减少动效 | 0ms/直接切换；spinner 静态 | V-02/T-04 |

### 4.5 性能预算汇总（目标，D 未验收；设备分级/降级策略见 T-12/92）

| 指标 | 目标 | 方法 |
|---|---|---|
| OSD 显隐 | ≤4ms/帧（OSD 总预算，含布局/绘制/动画；不是重效果预算）、60fps；120Hz cap 60；播放态重效果目标 0、scrim/控件 ≤1ms（91 §7.1） | DevEco Profiler / 帧率 |
| 手势回调 | ≤2ms/次；HUD ≤60fps；seek ≤20/s | Profiler/埋点 |
| 进度条拖动 | 不掉帧；seek 提交 ≤150ms 本地 | 高速相机/日志 |
| 首帧/可交互 | 播放器页可交互 ≤300ms；本地 1080p 打开→首帧按 92 `PB-OPEN-01`（T300/G500/F800ms）；LAN HTTP 按 92 `PB-OPEN-02`（T800/G1200/F2000ms），不另立数值 | hitrace/相机 |
| 面板 | ≤300ms 打开；≤200ms 关闭 | 埋点 |
| 内存 | OSD ≤200KB；预览 ≤6MB；1k 队列 ≤10MB | Profiler |
| 功耗 | 播放 + OSD 动画无明显增量；震动 ≤10 次/min | 功率计 D |
| 稳定性 | 1000 次手势/seek、100 次切集无泄漏/ANR | soak D |

### 4.6 测试与验收矩阵

| 维度 | 覆盖 |
|---|---|
| 设备 | 模拟器 phone（API 20）；规划真机 phone/折叠/tablet/2in1（D）；TV M3 |
| 片源 | 1080p30 H.264 本地/HTTP/HLS；4K/HDR/DRM 仅 D |
| 手势 | 单/双/长按/横/竖/捏合/边缘/锁；1000 次 |
| 状态 | 准备/播放/暂停/缓冲/seek/完成/错误/锁定/投屏/PiP |
| 无障碍 | 焦点/读屏(D)/字体 2×/高对比/减少动效 |
| 异常 | 断网/404/DNS/SSL/超时/损坏/DRM/空间满/权限拒绝 |
| 性能 | 首帧/seek/丢帧/内存/功耗（D） |

### 4.7 P0 风险/Spike 登记

| # | 风险/Spike | 影响 | 处置 |
|---|---|---|---|
| UI-R01 | 无真机，触控手感/折叠/多窗口/PiP/投屏不可验收 | G-01/G-06/G-08/G-11/G-17 | 标 D 未验收；模拟器只验状态/布局 |
| UI-R02 | SURFACE XComponent 的 scale/rotate/viewport 真机行为未知 | G-06/G-10/G-11 | Spike G-06-A/G-10-A；失败切 TEXTURE 或禁用 |
| UI-R03 | 系统媒体音量无公开按流写 API | G-05 | 默认应用增益；系统音量用按钮/面板 |
| UI-R04 | AVPlayer 章节/帧率/码率/当前轨道 API 缺口 | P-09/G-14/G-17 | 自研解析；`getCurrentTrack` @26 门控；应用侧记录 |
| UI-R05 | AVPlayer playlist/统计 API 仅 @23/@26 | P-11/G-16/G-14 | 应用层队列；API 20 用自建统计 |
| UI-R06 | `setPlaybackRange` 循环语义未文档化 | P-07 | 到点 seek(A) 兜底；Spike |
| UI-R07 | 截图对 Surface/HDR/DRM 的行为未知 | P-14 | 用 createPixelMapFromSurface；secure 禁用；D |
| UI-R08 | 后台睡眠定时/JS timer 节流 | P-16 | 单调时钟；恢复补算；D |
| UI-R09 | 读屏/大字体/高对比真机不可用 | G-13 | 焦点/键盘/字体 2× 模拟器先验；D 未验收 |
| UI-R10 | 电视/2in1 差异与 HDS 依赖 | G-01/G-20 | 标准 ArkUI；TV M3；不承诺 |

## 5. 参考与证据

- 本机 SDK 26.0.0.105 实测：`ets/component/gesture.d.ts`、`common.d.ts`、`slider.d.ts`、`xcomponent.d.ts`、`enums.d.ts`；`ets/api/@ohos.multimedia.media.d.ts`、`@ohos.window.d.ts`、`@ohos.display.d.ts`、`@ohos.accessibility.d.ts`、`@ohos.vibrator.d.ts`、`@ohos.multimedia.audio.d.ts`、`@ohos.PiPWindow.d.ts`、`@ohos.multimedia.avsession.d.ts`、`@ohos.multimedia.avCastPicker.d.ets`、`@ohos.multimedia.image.d.ts`、`@ohos.multimedia.avVolumePanel.d.ets`、`@ohos.systemDateTime.d.ts`；`hms/ets/api/@hms.collaboration.systemShare.d.ts`；`toolchains/lib/PermissionDefinitions.json`。
- 官方文档引用（SDK `docroot://`）：`media/media/using-avplayer-for-playback.md`、`media/media/video-playback.md`、`media/media/avimagegenerator.md`、`media/media/avmetadataextractor.md`、`reference/apis-arkui/arkui-ts/ts-basic-components-xcomponent.md#xcomponent12`、`ui/arkts-interaction-basic-principles.md#hit-testing`、`ui/arkts-interaction-basic-principles.md#event-bubbling`、`ui/arkts-common-events-focus-event.md#basic-concepts`、`reference/apis-media-kit/errorcode-media.md`、`security/AccessToken/permissions-for-all.md`、`windowmanager/window-terminology.md#immersive-layout`、`device/sensor/vibrator-guidelines.md#vibration-effect-description`、`media/audio/audio-playback-concurrency.md`。
- 协同文档：01（K-04/K-06/K-10/K-13/K-14）、03（K-33）、05（S-06/S-09/S-10）、09（C-04/C-05/C-09/C-10）、10（G-21/G-22/G-24/C-17）、90（V-03/V-04/V-05）、91（V-09/V-13）、92（T-11/T-12）、13（T-03/T-04）。
- 社区/第三方仅作补充：Sonic（时间伸缩，见 04 的许可证核查）、FFmpeg gif 编码（P-18 M3，LGPL 配置复核）。所有未在 SDK/官方文档确认的结论已标“待验证/未验收”。

## 6. 自检与独立 Review 待办

### 6.1 本轮自检（2026-11-09）

| 检查 | 方法 | 结果 |
|---|---|---|
| ID 覆盖 | 逐行提取 `### P-xx/G-xx` | 38/38；P-01..P-18 连续、G-01..G-20 连续、无重复 |
| 模板字段 | 脚本逐条检查 12 个字段 | 38/38 全部包含 |
| 优先级统计 | 对照 inventory | P0 31 / P1 6 / P2 1，与 38 项一致 |
| 高版本 API | 逐个 `grep @since` | `setPlaybackRate@20`、`getPlaybackStatisticMetrics@23`、`playlist@26`、`getSeekableTimeRanges@26`、`onGestureCollectIntercept@26`、`isAnimationReduceEnabledSync@23` 均已门控 |
| 权限 | `PermissionDefinitions.json` | VIBRATE system_grant/normal@7；CAPTURE_SCREEN system_core（不申请）；KEEP_BACKGROUND_RUNNING@8 |
| Surface/截图 | SDK 注释与 image 接口 | `componentSnapshot` 不抓 XComponent；`createPixelMapFromSurface@11`；`enableSecure@13` |
| 系统音量 | audio/window SDK | 无公开按流写音量；`AudioManager.setVolume` 需 ACCESS_NOTIFICATION_POLICY，已列为不采用 |
| 无真机标记 | 全文检索 | 触控/折叠/多窗口/PiP/投屏/读屏/统计均标 D 或“未验收” |

### 6.2 未解决项（交给 Spike/真机）

1. XComponent SURFACE 上 `scale/translate/rotate` 与 `setXComponentSurfaceRect` viewport 的真机行为（G-06/G-10/G-11）。
2. `setPlaybackRange` 到 B 点后的 completed/停止/继续语义，以及清除范围后的 seek 行为（P-07）。
3. AVPlayer 变速是否保音调、0.25x/4x 音质（P-03/P-04，D）。
4. 系统媒体音量无公开写 API，G-05 的产品接受度（应用音量 vs 系统音量）。
5. `createPixelMapFromSurface` 对 HDR/secure/DRM 的像素格式与黑图行为（P-14，D）。
6. MP4 chapter track/MKV EBML 的格式覆盖、安全边界与远程 Range 依赖（P-09）。
7. 后台睡眠定时器节流/进程被杀（P-16，D）。
8. 读屏、大字体、高对比、减少动效在真机的实际表现（G-13，D）。
9. AVPlayer playlist/统计/`getCurrentTrack` 在 API 20 的缺失已确认，但 API 23/26 设备上的行为待真机（G-14/G-16/G-17）。
10. PiP/投屏/2in1/折叠的设备限制与系统选择器可用性（G-17，D）。
11. `backdropBlur` 是否采样视频 Surface（G-01/D9，待验证）。
12. TV M3 的 D-pad/overscan/焦点实现不在本文件承诺范围（G-20/4.2）。

### 6.3 独立 Review 清单（README 第 5 节）

- 技术准确性：对照本机 SDK 抽查 P-02/P-03/P-07/P-13/P-14、G-01/G-05/G-06/G-08/G-13/G-17/G-19，重点 @since/权限/Surface/音量。
- 完备性：用 inventory 逐 ID 对照，确认 38 项均有实现/API/失败/验收。
- 动效/视觉：检查 4.4 token 与各条目的动效/触觉是否一致；播放态是否禁用重特效。
- 安全/合规：分享/截图/投屏/代理/DRM/权限边界；不把 CAPTURE_SCREEN 当可用能力。
- 产品：对照 OPlayer/MX/VLC/nPlayer/Infuse/Kodi/PotPlayer 的单手、锁、手势、信息面板、快捷键、TV 差异；确认没有把 P1/P2 写成 M1。
- 红队：随机抽 10 项要求给出 API/错误码/降级/验收；无法回答即打回。

> 结论：本文件是研究稿，不是实现承诺；无真机项一律“未验收”，高版本 API 一律运行时门控。
