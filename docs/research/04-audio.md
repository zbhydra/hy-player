# 04 音频管线、音轨与音效（A-01..A-14）

> 版本: v1.1（独立审核修订；证据门禁 OPEN）
> 更新: 2026-11-10
> 状态: 六类 review 已执行（见 docs/REVIEWS.md）；证据门禁 OPEN；待人类签字
> 依据: `docs/research/README.md` v0.5、`docs/research/00-feature-inventory.md` v1.2、本机 SDK 26.0.0.105（`E:\Program Files\Huawei\DevEco Studio\sdk\default\openharmony`）
> 口径: 本域每个 ID 均按 README 第 4 节模板展开；无真机，所有路由/蓝牙/HDMI/后台/声道/直通项标“未验收”；模拟器只验状态机与 1080p30 H.264 软解伴随音频，不外推音质/延迟/硬解。

---

## 0. 结论摘要（先读）

### 0.1 三条音频路径

| 路径 | 范围 | 音频实现 | 本域可用能力 |
|---|---|---|---|
| Engine A（AVPlayer，M1 默认） | HLS/DASH/HTTP-FLV、MP4/MKV/TS、DRM/HDR/PiP/投屏/后台 | AVPlayer 内部 demux/decode/render，应用只配 `audioRendererInfo`、`audioInterruptMode`、`setVolume`、`selectTrack`、`setSpeed/setPlaybackRate` | 音轨切换、焦点、路由、倍速、系统音效模式；**拿不到 PCM**，无 EQ/DRC/音量增强/音频延迟/直通控制 |
| Engine B（SystemNative，M2） | AVDemuxer + OHCodec 的本地/HTTP 传统容器 | AVDemuxer 选音轨 → OHCodec 音频解码 → PCM → OHAudio `AudioRenderer` | 完整 PCM 链路：重采样、downmix、EQ、DRC、延迟补偿、直通实验 |
| Engine C（NetworkNative，M2/M3） | FFmpeg demux/自定义 AVIO + OHCodec，SMB（M2）/RTSP/RTMP（M3） | FFmpeg demux → OHCodec/FFmpeg 软解 → PCM → OHAudio | 同 Engine B，且可覆盖网络协议与更怪异的音频流 |

**关键结论**：所有“音效类”功能（A-07/A-08/A-09/A-10）在 Engine A 上没有公开注入点。不能在 AVPlayer 内部插 DSP，也没有公开的 per-stream EQ/DRC/音频延迟 API。M2 必须明确：这些功能只在 Native 引擎（B/C）可用；若用户用 A 播放，则 UI 置灰/说明，或接受“系统音效模式（EFFECT_DEFAULT）”这一不可控近似。不得对外写成“全引擎 EQ”。

### 0.2 本机 SDK 已核实的关键事实

| 事实 | 证据（本机 SDK 26.0.0.105） |
|---|---|
| AVPlayer `audioRendererInfo` 仅 `initialized` 态可设，且须在首次 `prepare()` 前；视频源默认 `STREAM_USAGE_MOVIE`，纯音频默认 `STREAM_USAGE_MUSIC` | `ets/api/@ohos.multimedia.media.d.ts` @since 10 |
| AVPlayer `audioInterruptMode` 默认 `SHARE_MODE`，须在首次 `play()` 前设置才生效 | 同上 @since 9 |
| AVPlayer `setVolume` 范围 0.00–1.00，`on('volumeChange')` 回报 | 同上 @since 9 |
| AVPlayer 倍速：`setSpeed(PlaybackSpeed)` @9（枚举含 0.125/0.25/0.5/0.75/1/1.25/1.5/1.75/2/3，无 4x）；`setPlaybackRate(number)` @since 20，API24 及以下范围 [0.125,4.0]，API25+ [0.125,8.0]；直播不支持；错误 5400108/5400102 | 同上 |
| AVPlayer 音轨：`getTrackDescription` @9、`selectTrack/deselectTrack/getSelectedTracks` @12、`getCurrentTrack(MediaType)` @26、`on('trackChange')` @12；错误 401/5400102 | 同上 |
| AVPlayer `audioEffectMode` 仅 `EFFECT_NONE/EFFECT_DEFAULT`，usage 变更会重置为默认 | 同上 @since 10；`@ohos.multimedia.audio.d.ts` @10 |
| OHAudio `AudioRenderer.setSpeed` 范围 0.25–4.0（@11）；`setVolume` @12；`setVolumeWithRamp` @12；`GetAudioTimestampInfo` @15（ETS 侧 @19）；`GetLatency` @23；`GetFastStatus`/FastStatusChange @20；`SetLoudnessGain` @20（-90.0…+24.0 dB） | `native/sysroot/usr/include/ohaudio/native_audiorenderer.h`、`@ohos.multimedia.audio.d.ts` |
| OHAudio 采样格式 S16LE/S24LE/S32LE @10、F32LE @17；采样率 8k…192k；声道 1…10；声道布局 @11/@12 | `native_audiostream_base.h`、`@ohos.multimedia.audio.d.ts` |
| OHAudio 低延迟模式 `AUDIOSTREAM_LATENCY_MODE_NORMAL/FAST` @10；实际是否进入 FAST 用 `GetFastStatus` @20 查询 | `native_audiostream_base.h`、`native_audiorenderer.h` |
| OHAudio 直通：`OH_AudioStream_DirectPlaybackMode` @19（NOT_SUPPORTED/BITSTREAM_SUPPORTED/PCM_SUPPORTED）；`GetDirectPlaybackSupport` @19；`IsDirectPlaybackSupported`/`IsMultichannelPlaybackSupported` @26；编码类型 `AUDIOSTREAM_ENCODING_TYPE_E_AC3` @19、`AUDIOVIVID` @12 | `native_audiostream_base.h`、`native_audio_stream_manager.h` |
| AudioSuite 原生套件：`libohaudiosuite.so`，syscap `SystemCapability.Multimedia.Audio.SuiteEngine`，@since 22；EQ 节点 10 段（31/62/125/250/500/1k/2k/4k/8k/16k Hz），固定输出 48 kHz/S16LE/2ch；Tempo/Pitch 节点 @23；**无 DRC/响度节点** | `native/sysroot/usr/include/ohaudiosuite/*`、`hms/ets/api/device-define/api-version/AudioKit.json` |
| OHCodec 音频 MIME：AC3/EAC3 @22、DTS/TrueHD @23、AudioVivid @11、FLAC/Vorbis @10、Opus @11、APE @12；`OH_AVCodec_GetCapability`/`IsHardware`/`GetAudioSupportedSampleRates`/`GetAudioChannelCountRange` 可探测 | `native_avcodec_base.h`、`native_avcapability.h` |
| 后台音频：连续任务 `BackgroundMode.AUDIO_PLAYBACK` @9，权限 `ohos.permission.KEEP_BACKGROUND_RUNNING`；API20 起未连接 AVSession 时系统会显示通知，连接后由 AVSession 发通知 | `@ohos.resourceschedule.backgroundTaskManager.d.ts` |
| 路由：`AudioRoutingManager.on('deviceChange', DeviceFlag, cb)` @9、`getPreferredOutputDeviceForRendererInfoSync`；AudioSessionManager @20（`AudioSessionScene.AUDIO_SESSION_SCENE_MEDIA`、activate/deactivate、setDefaultOutputDevice） | `@ohos.multimedia.audio.d.ts` |
| 音量：系统媒体音量 `AudioVolumeType.MEDIA`；应用独立音量 `AudioRendererInfo.volumeMode = APP_INDIVIDUAL` @19 + `AudioVolumeManager.setAppVolumePercentage` @19 | `@ohos.multimedia.audio.d.ts` |

### 0.3 不建议/不承诺

- 不承诺 AVPlayer 路径的 EQ、夜间模式、音量增强、音频延迟、EAC3 直通、AudioVivid 输出。
- 不承诺所有设备都有 AC3/EAC3/DTS/TrueHD 解码器；不承诺 API20 设备支持 AudioSuite（@22）。
- 不做“音质提升/环绕增强/低音增强”的绝对化宣传；EQ/DRC 只写“可调”，真机听感 D 未验收。
- 不做双音频同时输出、不做系统音效注入、不做 DRM 音频导出。

---

## 1. 跨域实现基线（A-01..A-14 共用）

### 1.1 Native 音频渲染管线（Engine B/C）

```
AVDemuxer/FFmpeg demux
  → 选音轨（SelectTrackByID / stream index）
  → OHCodec AudioDecoder（硬解优先，失败软解）
  → PCM（S16LE/S32LE/F32LE，统一内部 F32 便于 DSP）
  → [可选] 重采样/downmix/EQ/DRC/延迟
  → OH_AudioRenderer（NORMAL/FAST；usage=MOVIE/MUSIC）
  → AudioClock（GetAudioTimestampInfo + GetLatency）
```

- 解码、DSP、渲染分线程；音频回调线程只做拷贝/环形缓冲消费，禁止锁、分配、I/O、日志。
- 所有 PCM 参数在打开 renderer 前协商完；运行中改采样率/声道必须重建 renderer 或走 AudioSuite 转换器（@26）。
- 缓冲目标：本地 100–200 ms；网络 300–800 ms；FAST 实验场景 20–60 ms（待真机验证）。

### 1.2 AVPlayer 音频配置顺序（Engine A）

1. `createAVPlayer()` → `initialized`
2. 设 `audioRendererInfo`（usage 默认 MOVIE/MUSIC，rendererFlags=0；需要独立音量才设 `volumeMode=APP_INDIVIDUAL` @19）
3. 设 `audioInterruptMode`（默认 SHARE_MODE；需独占才 INDEPENDENT_MODE）
4. `setMediaSource` / `setSource` → `prepare()` → `prepared`
5. `getTrackDescription()` 建音轨列表；需要时 `selectTrack(index)`
6. `setVolume` / `setSpeed` / `setPlaybackRate`；播放中允许
7. `play()`；订阅 `on('audioInterrupt')`、`on('trackChange')`、`on('volumeChange')`、`on('speedDone')`、`on('playbackRateDone')`

### 1.3 音频时钟与 A/V 同步

- Native：以 `OH_AudioRenderer_GetAudioTimestampInfo`（@15，返回 framePosition+timestamp ns）为主时钟；`GetLatency`（@23）只用于校准显示延迟；路由/倍速/flush 后时间戳可能跳变，需重锁。
- AVPlayer：不暴露音频时间戳；用 `currentTime` + 音频延迟估计（设备/路由白名单）+ 视频帧到达时间做慢速漂移修正；不以 UI 动画时间当基准。
- 漂移阈值：|audio-video| > 40 ms 开始渐进修正，> 200 ms 硬重锁（seek 或重开），不得频繁 seek 抖动。
- 蓝牙/HDMI 外接：延迟未知且可变；A-08 校准值只作为用户级偏置，不作为系统真值。

### 1.4 能力探测门控

| 能力 | 探测 API | 失败动作 |
|---|---|---|
| 音频解码 MIME/实例/采样率/声道 | `OH_AVCodec_GetCapability(mime,false)`、`IsHardware`、`GetMaxSupportedInstances`、`GetAudioSupportedSampleRates`、`GetAudioChannelCountRange` | 走软解或提示不支持；AC3/EAC3@22、DTS/TrueHD@23 必须逐设备探测 |
| AudioSuite | 动态加载 `libohaudiosuite.so` + `OH_AudioSuiteEngine_IsNodeTypeSupported` + API≥22 | API20/21 或加载失败：EQ 用自研 biquad 或隐藏入口 |
| 直通 | `GetDirectPlaybackSupport` @19 / `IsDirectPlaybackSupported` @26 + 当前输出设备类型（HDMI/eARC） | 回 PCM 解码；不报错中断播放 |
| 多声道 | `IsMultichannelPlaybackSupported` @26 + `GetAvailableDevices` | downmix 立体声 |
| FAST | `GetFastStatus` @20 | NORMAL；不因 FAST 失败阻断播放 |
| 后台 | `backgroundTaskManager` + AVSession 连接状态 | 前台继续；提示后台受限 |

### 1.5 线程/生命周期/安全

- Native renderer 生命周期：Create → Set* → Generate → Start → Pause/Flush/Stop → Release；Release 后禁止回调再访问对象。
- `OH_AudioRenderer_Release` 在音频线程外调用；先 Stop 再释放，避免 use-after-free。
- 日志不打印音频内容、设备名可脱敏、路径 `%{private}`；不录音、不申请 MICROPHONE（本域不需要）。
- 与 AVSession/连续任务的生命周期由播放会话统一管理，不单独保活。

---

## 2. 功能条目

### A-01 音轨发现/切换/记忆

- **优先级 / 里程碑**: P0 · M1-C
- **验收等级**: E（状态机/UI/记忆可在模拟器验收；真实多音轨片源与切换听感 D 未验收）
- **用户行为**: 播放中打开“音轨”面板，看到“国语 5.1 / 英语 5.1 / 评论音轨（音频描述）”；点选后 300 ms 内切换，面板回显当前项；下次打开同一文件（按指纹）自动恢复上次音轨；若无音轨或仅一条，面板显示“仅 1 条音轨”或置灰。切换失败回滚到原音轨并提示，不中断播放。
- **实现方案**: Engine A 用 `getTrackDescription()` 过滤 `MD_KEY_TRACK_TYPE == MediaType.MEDIA_TYPE_AUD(0)`，读 `MD_KEY_TRACK_INDEX/CODEC_MIME/AUD_SAMPLE_RATE/AUD_CHANNEL_COUNT/LANGUAGE/TRACK_NAME`；`selectTrack(index)` 切换，`getSelectedTracks()`/`getCurrentTrack(MediaType.MEDIA_TYPE_AUD)` @26 校验；订阅 `on('trackChange')`。Engine B 用 `OH_AVDemuxer_SelectTrackByID` + 解码器重建/flush，Engine C 用 FFmpeg `av_seek_frame` 后重选 stream。记忆写 preferences/RDB：key = 文件指纹（大小+mtime+首尾 64KB 哈希）+ 音轨语言+mime+声道数；隐私锁目录不写明文标题。
- **HarmonyOS API**: `media.AVPlayer.getTrackDescription()` @9、`selectTrack(index, mode?)` @12、`deselectTrack` @12、`getSelectedTracks()` @12、`getCurrentTrack(MediaType)` @26、`on('trackChange')` @12；`MediaDescriptionKey.MD_KEY_TRACK_INDEX/TRACK_TYPE/CODEC_MIME/AUD_SAMPLE_RATE/AUD_CHANNEL_COUNT/LANGUAGE/TRACK_NAME` @8；`MediaType.MEDIA_TYPE_AUD=0` @8。错误码 401、5400102；Native：`OH_AVDemuxer_SelectTrackByID`。无权限要求。
- **最佳实践**: 默认选择顺序 = 用户上次记忆 > 系统语言匹配（`zh-Hans`/`zh-Hant`/`en`）> 非评论/非音频描述 > 声道数多 > 第一条；切换前保存旧 index，失败恢复；不要在 `prepared` 前调用 `selectTrack`；切轨后重置字幕延迟不会自动发生，需与 K-08/S-06 协同；`trackChange` 只注册一个回调（后注册覆盖前注册）。
- **最新特性**: `getCurrentTrack` @26 可直接按类型取当前轨，避免遍历；API20 基线无此 API，用 `getSelectedTracks` + description 反查。API21+ 若提供轨道语言扩展字段，按 `canIUse` 门控（待验证）。
- **动效 / 视觉 / 触觉**: 音轨面板底部抽屉 250 ms ease-out；选中项 120 ms 高亮；切换成功轻触觉（impact light）可选；失败用 toast + 无震动；无音轨时禁用态对比度 ≥3:1。
- **失败 / 降级**: `selectTrack` 抛 5400102（状态不允许）→ 等 `prepared/playing/paused` 重试一次；仍失败保持原轨并提示“该音轨无法切换”；解码器不支持该音轨 → 列出但标记“不支持”，点击提示；多音轨文件只有一条可解 → 自动选可解轨并提示；记忆损坏 → 回默认规则。
- **性能预算**: 本地切轨 ≤300 ms，网络 ≤1 s；切轨期间视频不停（AVPlayer）或 ≤1 帧黑；内存增量 <2 MB；不产生额外解码实例泄漏（100 次切轨句柄不增长）。
- **测试与验收**: 片源：MKV 3 音轨（AAC/AC3/评论）、MP4 双 AAC、TS 双音轨、HLS 多音轨；用例：切换 100 次、快速连点、切轨中 seek、切轨中暂停/恢复、重启后记忆恢复、隐私锁；阈值：无崩溃、无双重音轨、回显一致。真机 D 未验收。
- **风险 / Spike**: AVPlayer 对“音频描述轨/评论轨”的 language/name 字段是否稳定待验证；`getCurrentTrack` 仅 @26；Engine B/C 切轨是否必须重建解码器待 Spike；记忆指纹在文件移动/改名后是否应跟随 L-04 的媒体库 ID。

### A-02 OHAudio 渲染管线（NORMAL/FAST）

- **优先级 / 里程碑**: P1 · M2
- **验收等级**: D（模拟器只能验证 API 调用与状态机，不能验证低延迟/欠载/路由）
- **用户行为**: 用户无直接感知；表现为 Native 引擎播放时声音连续、暂停/恢复无爆音、seek 后迅速恢复、倍速 0.25–4x 可用（音调保持质量待真机验证）。工程诊断页可显示 latencyMode、实际 FAST 状态、欠载计数。
- **实现方案**: Engine B/C 专用。`OH_AudioStreamBuilder_Create(..., AUDIOSTREAM_TYPE_RENDERER)` → `SetSamplingRate(48000)` → `SetChannelCount(2)`（或源声道）→ `SetSampleFormat(AUDIOSTREAM_SAMPLE_S16LE 或 F32LE)` → `SetEncodingType(AUDIOSTREAM_ENCODING_TYPE_RAW)` → `SetLatencyMode(NORMAL)` → `SetRendererInfo(AUDIOSTREAM_USAGE_MOVIE/MUSIC)` → 设置写数据回调 → `GenerateRenderer` → `Start`。默认 NORMAL；仅实验项用 FAST，并订阅 FastStatusChange。DSP 输出统一 F32，末端转 S16LE（若设备不接受 F32）。
- **HarmonyOS API**: `native_audiostreambuilder.h`：`OH_AudioStreamBuilder_Create/SetSamplingRate/SetChannelCount/SetSampleFormat/SetEncodingType/SetLatencyMode/SetRendererInfo/SetChannelLayout/SetRendererWriteDataCallback/GenerateRenderer` @10–@12；`native_audiorenderer.h`：`OH_AudioRenderer_Start/Pause/Stop/Flush/Release/GetCurrentState/GetSamplingRate/GetChannelCount/GetSampleFormat/GetLatencyMode/GetFramesWritten/GetUnderflowCount/GetFastStatus/SetSpeed/SetVolume/SetVolumeWithRamp/GetAudioTimestampInfo/GetLatency`；`OH_AudioStream_Result` 0/1/2/3、`AUDIOSTREAM_ERROR_UNSUPPORTED_FORMAT=4` @19、`UNSUPPORTED_ABILITY=6800104` @26、`SERVICE_DIED=6800302` @26。无权限。
- **最佳实践**: 回调内不分配、不加锁、不调用可能阻塞的 API；用无锁环形缓冲 + 预填充；首次 Start 前写满 1–2 个回调周期；Pause 用 `Pause` 不用 `Stop` 以保留缓冲；seek/切轨用 `Flush` 并重置 clock generation；`GetUnderflowCount` 计入诊断；不要在回调里做重采样/EQ（放到独立 DSP 线程）。
- **最新特性**: FAST 模式 @10，`GetFastStatus`/FastStatusChange @20；`SetLoudnessGain` @20；F32LE @17；`GetLatency` 与 `OH_AudioStream_LatencyType` @23；AudioSession @20（scene=MEDIA）用于焦点策略；API26 新增 `OH_AudioStreamManager` 的直通/多声道/offload 查询与 `OH_AudioConverter`。API20 基线只保证 NORMAL；FAST 必须在 API/SysCap 探测后开，失败自动回 NORMAL。
- **动效 / 视觉 / 触觉**: 无 UI；仅诊断页数字。N/A（诊断图表沿用 92 的 token）。
- **失败 / 降级**: `GenerateRenderer` 返回 `UNSUPPORTED_FORMAT`/`UNSUPPORTED_ABILITY` → 降到 S16LE/48k/2ch，再失败降到 NORMAL + 系统默认采样率；FAST 未生效 → 记录并静默回 NORMAL；`SERVICE_DIED` → 重建 renderer 并重锁时钟，最多重试 2 次；欠载持续 → 增大缓冲/降 DSP 复杂度。
- **性能预算**: 48k/2ch/S16LE 回调周期 10 ms 时 CPU <3%（中端真机，未验收）；欠载 0 次/10 分钟；seek 后 200 ms 内恢复出声；内存缓冲 ≤1 MB；不产生 xrun 爆音。
- **测试与验收**: 模拟器验证 builder 参数/状态迁移/错误码；真机 D：正常播放 30 分钟、1000 次 seek、100 次暂停恢复、拔插耳机、蓝牙、后台、低电量；检查 underflow、爆音、时钟跳变。通过阈值：无爆音、无崩溃、欠载 <1 次/小时。
- **风险 / Spike**: FAST 对 usage/采样率/混音的限制在本地头文件未完整说明，需查官方低延迟文档并真机验证；F32LE 在部分设备可能被内部转 S16；Native renderer 与 AVSession 的焦点协同（是否重复申请）需 Spike；Sonic/系统变速的实际音调保持质量待验证。

### A-03 采样率/声道/PCM 协商与 downmix

- **优先级 / 里程碑**: P1 · M2
- **验收等级**: D（设备实际支持范围与听感需真机；模拟器只验证参数选择逻辑）
- **用户行为**: 播放 44.1 kHz/5.1、48 kHz/立体声、96 kHz/立体声、AudioVivid/多声道时，默认输出稳定、无变调、无声道错位；设置页可看到“输出：48 kHz 立体声（downmix）”；外接 HDMI 多声道设备时，若能力允许则尽量保持多声道（受 A-11/A-12 边界限制）。
- **实现方案**: 统一内部 48 kHz/F32/交错；源采样率由解码器 `OH_MD_KEY_AUD_SAMPLE_RATE`/`AUD_SAMPLE_FORMAT` 获取。Engine C 用 libswresample（FFmpeg LGPL 组件）做重采样与 5.1→2.0 downmix（ITU-R BS.775 系数），Engine B 用自研定点/浮点 resampler 或 API26 `OH_AudioConverter`（@26，运行时门控）。声道布局用 `OH_AudioStreamBuilder_SetChannelLayout`；renderer 实际采样率用 `GetSamplingRate` 回读，不假设请求值即实际值。设备输出能力用 `AudioRoutingManager.getPreferredOutputDeviceForRendererInfoSync` + `AudioDeviceDescriptor` 判断。
- **HarmonyOS API**: `OH_AudioStreamInfo` @19（samplingRate/channelLayout/encodingType/sampleFormat）；`OH_AudioStreamBuilder_SetSamplingRate/SetChannelCount/SetSampleFormat/SetChannelLayout` @10/@12；`OH_AudioRenderer_GetSamplingRate/GetChannelCount/GetSampleFormat/GetChannelLayout`；`OH_AudioStreamManager_IsMultichannelPlaybackSupported` @26；`OH_AudioConverter_*` @26（`libohaudiosuite.so`）；`OH_MD_KEY_AUD_SAMPLE_RATE/AUD_CHANNEL_COUNT/AUDIO_SAMPLE_FORMAT/CHANNEL_LAYOUT/AUDIO_OBJECT_NUMBER` @9–@11。错误 `AUDIOSTREAM_ERROR_UNSUPPORTED_FORMAT=4`。
- **最佳实践**: 不要对每个文件强制 192 kHz；默认 48 kHz；44.1 kHz 源优先在解码后重采样到 48 kHz，避免 renderer 与 DSP 双重重采样；downmix 只对输出设备为立体声时启用，耳机虚拟环绕属于 P2 特效且不得默认开；多声道 PCM 超过设备能力时先降 5.1→2.0，再降采样率；AudioVivid/对象音频不走普通 downmix。
- **最新特性**: API26 `OH_AudioConverter` 提供官方转换器（创建/输入回调/处理），但 API20/22 设备不可用，必须动态门控；`IsMultichannelPlaybackSupported` @26 仅用于“是否可尝试多声道”，不能替代实际打开失败的回退。
- **动效 / 视觉 / 触觉**: 设置页“音频输出”行显示当前格式；切换格式时 150 ms 淡入淡出避免爆音；无触觉。
- **失败 / 降级**: 请求格式不支持 → 依次尝试 48k/2ch/S16LE、44.1k/2ch/S16LE、设备默认；多声道失败 → downmix 立体声；重采样失败 → 直通源采样率（renderer 内部再转）；AudioConverter 不可用 → 自研 resampler；记录一次诊断事件，不弹错误中断播放。
- **性能预算**: 48k/2ch 重采样 CPU <2%；5.1→2.0 <3%；转换延迟 <5 ms；内存 <512 KB；不得因格式协商导致首帧 >300 ms。
- **测试与验收**: 片源采样率 8k/16k/22.05k/32k/44.1k/48k/96k/192k，声道 1/2/5.1/7.1；设备：扬声器/有线耳机/蓝牙/HDMI（D）；用例：切换片源、切轨、seek、后台恢复；阈值：无变调、无声道错位、无爆音；真机 D 未验收。
- **风险 / Spike**: 各设备 renderer 内部重采样策略不透明；`OH_AudioConverter` 仅 @26；FFmpeg swresample 的 LGPL 合规需与 K-37 一致；AudioVivid/对象音频的 downmix 规则不能套用普通 5.1；多声道 HDMI 需要 A-11/A-12 的设备链路验证。

### A-04 音频焦点/中断状态机

- **优先级 / 里程碑**: P0 · M1-C/M1.5
- **验收等级**: E（状态机/事件映射可模拟器验收；来电/其他应用/系统强制中断 D 未验收）
- **用户行为**: 播放中来电 → 自动暂停并保留进度；通话结束 → 按策略恢复（仅当是“暂时丢失焦点”且用户未手动暂停）；其他应用短暂提示音 → 降低音量（duck）后恢复；导航播报 → duck；用户手动暂停后收到恢复事件 → 不自动播放；通知/锁屏控制与焦点状态一致。
- **实现方案**: Engine A：设 `audioInterruptMode`（默认 SHARE_MODE），订阅 `on('audioInterrupt')`，按 `eventType/forceType/hintType` 驱动状态机：`PLAYING → PAUSED_BY_FOCUS → PLAYING`、`PLAYING → DUCKED → PLAYING`、`PLAYING → STOPPED_BY_FOCUS`。记录 `userPaused` 标志，恢复事件只在 `!userPaused && pausedByFocus` 时自动 play。Engine B/C：OHAudio renderer 注册 `OH_AudioRenderer_OnInterruptCallback`（或 AudioSessionManager @20 scene=MEDIA + activate + RegisterStateChangeCallback），自建同一状态机；Native 引擎不能依赖 AVPlayer 的焦点处理。两引擎互斥，同一时刻只允许一条活动音频会话。
- **HarmonyOS API**: `media.AVPlayer.audioInterruptMode` @9（`audio.InterruptMode.SHARE_MODE/INDEPENDENT_MODE` @9）；`on('audioInterrupt')` @9（Callback<InterruptEvent> since 12）；`audio.InterruptEvent{eventType, forceType, hintType}` @9；`InterruptType.BEGIN/END` @7；`InterruptForceType.FORCE/SHARE` @9；`InterruptHint.NONE @8/RESUME @7/PAUSE @7/STOP @7/DUCK @7/UNDUCK @8/MUTE @20/UNMUTE @20`；Native：`OH_AudioRenderer_OnInterruptCallback`、`OH_AudioInterrupt_ForceType/Hint/Mode`、`OH_AudioSessionManager_ActivateAudioSession/DeactivateAudioSession/SetScene/RegisterStateChangeCallback` @20。无权限。
- **最佳实践**: 不要 `forceType=FORCE` 时重复调用 pause（系统已暂停）；`SHARE` 只给建议，应用自行决定；duck 只降低增益不暂停；恢复要等 `INTERRUPT_TYPE_END`/`HINT_RESUME`，不要在 BEGIN 时恢复；通话/导航的 duck 与用户音量手势解耦；状态机所有转换幂等，重复事件不重复 play；AVPlayer 与 Native 引擎切换时先释放焦点再申请。
- **最新特性**: AudioSessionManager @20 提供 scene/strategy/behavior（MUTE_WHEN_INTERRUPTED 等）与 deactivated 回调，比旧 InterruptEvent 更细；API20 基线可用，但 API26 新增 behavior flags 需门控；`INTERRUPT_HINT_UNMUTE` @20 要处理“被系统静音后恢复”。HDS/视觉无关。
- **动效 / 视觉 / 触觉**: 因中断暂停时 OSD 显示“已暂停（音频焦点）”，淡入 200 ms；恢复播放 120 ms 淡入避免爆音；不震动。
- **失败 / 降级**: 未收到 END → 保持暂停，用户手动恢复；duck 事件丢失 → 下次播放前重置增益到用户值；Native session activate 失败（6800101/系统错误）→ 退化为 per-renderer 中断回调；服务崩溃 → 重建 renderer，暂停而非自动播放；多次中断嵌套用计数/最新事件覆盖。
- **性能预算**: 焦点事件到 UI 状态 <100 ms；暂停/恢复音频增益渐变 20–50 ms；无重复音频输出；状态机 1000 次事件无泄漏。
- **测试与验收**: 模拟器：注入 InterruptEvent 序列（BEGIN/END、FORCE/SHARE、PAUSE/STOP/DUCK/UNDUCK/MUTE/UNMUTE），验证状态与 `userPaused` 逻辑；真机 D：来电、微信语音、导航、闹钟、其他播放器、蓝牙通话；阈值：无双声、无自动误恢复、无卡死。真机 D 未验收。
- **风险 / Spike**: 各 OEM/API 版本 InterruptHint 组合差异；AVPlayer 是否在 FORCE pause 后仍发 `stateChange` 需实测；AudioSession 与 AVPlayer 内部策略是否冲突待验证；后台 + 焦点 + AVSession 三者交互需 C-08/C-11 联测。

### A-05 耳机/蓝牙/路由变化

- **优先级 / 里程碑**: P0 · M1-C/M1.5
- **验收等级**: D（路由/蓝牙/拔插必须真机；模拟器只能验证事件回调与 UI 提示）
- **用户行为**: 播放中拔出有线耳机 → 立即暂停（不切到扬声器继续播放），提示“已暂停：耳机已断开”，用户点继续才外放；连接蓝牙耳机 → 自动切到蓝牙并继续；蓝牙断开 → 暂停并提示；HDMI/扩展坞接入 → 按用户设置切换或提示；设备切换不改变播放进度、不爆音。
- **实现方案**: Engine A：订阅 `AudioRoutingManager.on('deviceChange', DeviceFlag.OUTPUT_DEVICES_FLAG, cb)`，结合 `getPreferredOutputDeviceForRendererInfoSync` 判断当前输出；AVPlayer 内部会跟随系统路由，应用只做“拔耳机暂停”策略与 UI。Engine B/C：OHAudio `OH_AudioRenderer_OutputDeviceChangeCallback`（旧 OnStreamEvent 已废弃 @20）+ AudioSessionManager 当前输出设备变化回调；需要指定 HDMI 时用 `setDefaultOutputDevice(DeviceType)`（@?，待验证公开范围）。蓝牙编码/LE Audio 由系统决定，应用不干预。
- **HarmonyOS API**: `audio.AudioRoutingManager.getDevices(DeviceFlag)` @9、`getDevicesSync` @10、`on('deviceChange', DeviceFlag, cb)` @9、`getPreferredOutputDeviceForRendererInfoSync(rendererInfo)`；`AudioDeviceDescriptor`/`DeviceType`（EARPIECE/SPEAKER/BLUETOOTH_SCO/A2DP/USB_HEADSET/HDMI/HEARING_AID/NEARLINK）；`AudioSessionManager` @20（`getAvailableDevices`、`setDefaultOutputDevice`、`on('currentOutputDeviceChanged')`/`off`）；Native `OH_AudioRenderer_OutputDeviceChangeCallback` @11、`OH_AudioSessionManager_RegisterCurrentOutputDeviceChangeCallback`、`OH_AudioSessionManager_SetDefaultOutputDevice` @20。无权限。
- **最佳实践**: 拔耳机默认暂停是隐私/礼貌默认，不做“自动外放”；蓝牙连接可继续但不强制切回扬声器；路由变化时重建/刷新音频延迟校准值（A-08）；不要在 deviceChange 回调里直接做重活；对 HDMI 需要区分“外接显示”与“音频路由”（C-13）；USB/扩展坞热插拔要防抖 300 ms。
- **最新特性**: LE Audio/NEARLINK 设备类型在 API26 SDK 中存在（DeviceType 31），但设备支持/编码待验证；AudioSession @20 可显式设默认输出；API26 新增更多设备能力查询（待验证具体符号）；按 `canIUse`/动态查询门控，不静态依赖高版本枚举。
- **动效 / 视觉 / 触觉**: 路由切换 toast/HUD 200 ms 淡入；暂停图标切换 120 ms；轻触觉可选；不打断字幕。
- **失败 / 降级**: 路由 API 不可用 → 退化为“播放中定期查询当前设备 + 系统暂停事件”；蓝牙断开未收到事件 → 下次焦点/状态变化时校正；HDMI 切换失败 → 保持原路由并提示；多设备同时连接 → 以系统 preferred device 为准，不强行指定；避免在通话中切外放。
- **性能预算**: 事件到暂停 <150 ms；路由切换静音间隙 <300 ms（系统决定）；无爆音；回调处理 <5 ms；不频繁重建 renderer（>3 次/分钟视为异常）。
- **测试与验收**: 真机 D：有线耳机拔插 50 次、蓝牙配对/断开/切换、A2DP/LE Audio、USB 声卡、HDMI/eARC、扩展坞、通话中路由；模拟器：注入 deviceChange 事件验证暂停策略与 UI；阈值：无外放泄漏、无崩溃、进度不丢。真机 D 未验收。
- **风险 / Spike**: AVPlayer 对“拔耳机自动暂停”是否已内置、是否会与我们的 pause 重复；蓝牙断开时系统是否发 `audioInterrupt` 还是仅 deviceChange；LE Audio 延迟与编码不可控；`setDefaultOutputDevice` 的公开权限/设备限制待验证；HDMI 音频与 C-13 多屏协同。

### A-06 音量/静音控制

- **优先级 / 里程碑**: P0 · M1-C
- **验收等级**: E（音量 UI/状态/手势联动可模拟器验收；真实音量曲线/独立音量 D 未验收）
- **用户行为**: 右侧竖滑或音量键调整媒体音量，HUD 显示百分比与图标（静音/低/中/高）；播放器内音量按钮可静音/恢复；应用内音量（若启用）与系统媒体音量分离，退出重进保持；蓝牙/耳机各自音量策略不串。
- **实现方案**: 默认使用系统媒体音量（`StreamUsage.STREAM_USAGE_MEDIA`/`AudioVolumeType.MEDIA`），UI 用系统 `AVVolumePanel`（AudioKit 导出）或音量键触发系统面板；应用只读状态：`AudioVolumeManager.getVolumeByStream(StreamUsage)` @20 + `on('volumeChange')`，用于 HUD 同步。**不要直接写系统音量**：`AudioManager.setVolume` 已 @deprecated since 9 且需 `ACCESS_NOTIFICATION_POLICY`；`AudioVolumeGroupManager.setVolume` 的公开范围也需逐 API 核实。应用内增益用 `AVPlayer.setVolume(0..1)` 或 Native `OH_AudioRenderer_SetVolume/SetVolumeWithRamp`，仅做衰减，不做增强（增强见 A-09）。若产品要求“应用独立音量”，在 `audioRendererInfo.volumeMode=APP_INDIVIDUAL` @19 + `AudioVolumeManager.setAppVolumePercentage` @19；Native 用 `OH_AudioStreamBuilder_SetVolumeMode(AUDIOSTREAM_VOLUMEMODE_APP_INDIVIDUAL)` @19。静音用应用增益 0 + 图标状态，不调用系统静音（避免影响其他应用）。
- **HarmonyOS API**: `audio.AudioVolumeManager` @9（`on('volumeChange')`、`getVolumeByStream/getMinVolumeByStream/getMaxVolumeByStream/getVolumeInUnitOfDbByStream` @20、`getAppVolumePercentage/setAppVolumePercentage` @19）；`AudioVolumeGroupManager.getVolume` @9（@deprecated since 20，改用 `getVolumeByStream`）；`AudioVolumeType.MEDIA` @7；`AudioRendererInfo.volumeMode` @19（`AudioVolumeMode.APP_INDIVIDUAL`）；`media.AVPlayer.setVolume(0.00–1.00)` @9 + `on('volumeChange')` @9；Native `OH_AudioRenderer_SetVolume` @12、`SetVolumeWithRamp` @12；`AVVolumePanel`（`@ohos.multimedia.avVolumePanel`，AudioKit 导出）。权限：读系统音量一般无权限；`AudioManager.setVolume` 需 `ohos.permission.ACCESS_NOTIFICATION_POLICY` 且已废弃，不采用。
- **最佳实践**: 音量手势调起系统音量面板或发送音量键事件，不直接写系统音量；不改通话音量；静音是应用状态，不与系统“媒体静音”混淆；每级 5–7%，跟手无台阶感；蓝牙绝对音量由系统处理，应用不重复缩放；退出播放器恢复应用增益到用户值；耳机拔出后不把音量重置为 0；避免在 audioInterrupt duck 期间把用户音量写成 duck 值；`AVVolumePanel` 不可用时才回退到只读 HUD + 提示用户按音量键。
- **最新特性**: API19 应用独立音量（volumeMode + app volume percentage）可用于“播放器内音量”而不影响系统；API26 可能有音量面板/材质更新，按 AudioKit 导出符号门控；HDS 音量面板非唯一路径，保留标准 slider。
- **动效 / 视觉 / 触觉**: HUD 居中/侧边 1.5 s 自动隐藏；数值滚动 100 ms；静音图标切换 120 ms；每级可选轻触觉；减少动效时直接跳变。
- **失败 / 降级**: 系统音量 API 不可用 → 仅应用增益 + 提示“请用音量键”；独立音量设置失败 → 回系统音量模式；`volumeChange` 丢失 → 手势结束主动 getVolume 校正；蓝牙音量不同步 → 以系统回调为准，不强行写。
- **性能预算**: 手势到音量变化 <50 ms；HUD 掉帧 <1%；无音频爆音（增益渐变 ≥20 ms）；内存可忽略。
- **测试与验收**: 模拟器：滑动手势、按键、静音/恢复、重启保持、与 A-04 duck 不冲突；真机 D：扬声器/耳机/蓝牙/HDMI 音量曲线、绝对音量、通话中；阈值：无跳变、无爆音、HUD 与实际一致。真机 D 未验收。
- **风险 / Spike**: 系统音量写入路径（`AVVolumePanel`/音量键/`AudioVolumeGroupManager.setVolume`）对三方应用的真实开放范围；`APP_INDIVIDUAL` 在 AVPlayer 上的实际行为（是否影响其他应用/系统面板）；蓝牙绝对音量与 app volume 叠加；`AVVolumePanel` 的设备/API 限制。

### A-07 EQ

- **优先级 / 里程碑**: P1 · M2
- **验收等级**: D（EQ 听感/频响/CPU 必须真机；模拟器只能验证参数与 UI）
- **用户行为**: 设置页/EQ 面板提供 10 段（31/62/125/250/500/1k/2k/4k/8k/16k Hz）增益调整与预设（平直/流行/摇滚/古典/爵士/舞曲/人声/自定义）；开关即时生效；播放中调整无爆音；退出重进保留；在 Engine A 播放时入口置灰并说明“当前引擎不支持实时 EQ”，或仅提供系统音效模式开关（不可控）。
- **实现方案**: 仅 Engine B/C 可做。优先 AudioSuite（@22）：`OH_AudioSuiteEngine_Create` → `CreatePipeline` → `CreateNode(EFFECT_NODE_TYPE_EQUALIZER)` → `SetAudioFormat`（48k/S16LE/2ch）→ `SetEqualizerFrequencyBandGains` → `ConnectNodes` → `StartPipeline` → `RenderFrame` 把 PCM 送入并取回。AudioSuite 固定 48 kHz/S16LE/2ch，输入需先重采样/downmix（A-03）。API20/21 或 `IsNodeTypeSupported` 失败时，用自研 10 段 biquad（Direct Form I/II，F32，参数由 Q=1.0、增益 dB 计算）作为回退；两者都不支持则隐藏 EQ。Engine A 无 PCM 注入点，只能 `audioEffectMode=EFFECT_NONE/EFFECT_DEFAULT`，不提供频段控制。
- **HarmonyOS API**: `ohaudiosuite/native_audio_suite_engine.h`：`OH_AudioSuiteEngine_Create/Destroy/CreatePipeline/StartPipeline/StopPipeline/RenderFrame/CreateNode/DestroyNode/ConnectNodes/SetAudioFormat/SetEqualizerFrequencyBandGains/GetEqualizerFrequencyBandGains/IsNodeTypeSupported` @22；`native_audio_suite_base.h`：`EFFECT_NODE_TYPE_EQUALIZER=201`、`EQUALIZER_BAND_NUM=10`、`OH_EqualizerFrequencyBandGains`、`OH_EQUALIZER_PARAM_DEFAULT/BALLADS/CHINESE_STYLE/CLASSICAL/DANCE_MUSIC/JAZZ/POP/RB/ROCK`；`libohaudiosuite.so`，syscap `SystemCapability.Multimedia.Audio.SuiteEngine`。错误 `AUDIOSUITE_ERROR_UNSUPPORTED_OPERATION/INVALID_PARAM/NODE_NOT_EXIST/TIMEOUT/SYSTEM`。无权限。
- **最佳实践**: EQ 增益范围与单位在本地头文件未写明（int32 gains；待验证，按 ±12 dB/0.1 dB 步进保守处理）；调整用 20–50 ms 参数平滑/交叉淡化；EQ 放在音量/DRC 之前还是之后需固定顺序（建议：重采样→EQ→DRC→限幅→音量）；预设只做听感标签，不做“提升音质”宣传；AudioSuite 节点仅支持 48k/S16LE/2ch，必须先转换；EQ 开关不重建整条播放管线，只 bypass 节点（`OH_AudioSuiteEngine_BypassEffectNode`）。
- **最新特性**: AudioSuite @22 是 API26 周期的新能力，API20 设备不可用；Tempo/Pitch 节点 @23 可复用于 A-02/A-08 的变速实验（但会引入额外延迟）；AudioSuite HOA Space Render @26 与 AudioVivid 相关，不属于 EQ；HDS/UI 无关。
- **动效 / 视觉 / 触觉**: EQ 曲线绘制 60 fps；拖动节点 16 ms 跟手；预设切换 200 ms 曲线过渡；开关 150 ms；无触觉或轻触觉；低端设备关闭曲线动画只显示数值。
- **失败 / 降级**: AudioSuite 加载失败 → 自研 biquad；DSP 过载 → 降采样到 44.1/48k、减少段数或关闭 EQ；参数越界 → clamp + 提示；Engine A → 置灰/说明；EQ 导致削波 → 后接 -1 dBFS 限幅；切换引擎时保持用户 EQ 设置但重新初始化 DSP。
- **性能预算**: 48k/2ch/10 段 CPU <3%（中端真机，未验收）；AudioSuite 额外延迟 <10 ms；内存 <1 MB；无爆音/无 zipper noise；100 次开关无泄漏。
- **测试与验收**: 模拟器：参数 clamp、预设、持久化、Engine A 置灰；真机 D：频响扫频（20 Hz–20 kHz）对比目标曲线、失真/削波、CPU/功耗、蓝牙/耳机听感、1000 次调整；阈值：频响偏差 <±2 dB（目标曲线）、无削波、无爆音。D 未验收。
- **风险 / Spike**: AudioSuite 增益单位/范围未文档化；AudioSuite 固定格式与重采样成本；AVPlayer 无 EQ 注入点可能引发产品预期落差；biquad 自研的稳定性/系数精度；FFmpeg `equalizer` 滤镜属 GPL？需确认（LGPL 构建下不可用，改用自研）；EQ 与 DRC/限幅顺序影响响度。

### A-08 音频延迟校准

- **优先级 / 里程碑**: P1 · M2
- **验收等级**: D（蓝牙/HDMI/声学延迟必须真机测量）
- **用户行为**: 设置页“音画同步”滑块 ±500 ms（10 ms 步进），播放测试图案（闪白+哔声）时用户调到“声画一致”；按输出设备（蓝牙设备名/HDMI/扬声器）记忆；恢复默认；与字幕延迟分开显示，避免混淆。
- **实现方案**: 仅 Engine B/C 可实现真正音频延迟：在 PCM 输出前插入/裁掉 N 个采样（正延迟=音频延后，负延迟=提前，受预缓冲限制），或调整 AudioClock 的 PTS 偏置；范围 ±500 ms，预缓冲 ≥500 ms 时才能负延迟。Engine A 无音频延迟 API：只能通过字幕延迟（S-07）或视频帧调度近似，不能真正移动音频；UI 在 Engine A 下提示“当前引擎仅支持字幕同步”。延迟值按 `DeviceType + 设备名哈希` 存 preferences，不存原始 MAC；与 A-05 路由变化联动重新加载。
- **HarmonyOS API**: Native `OH_AudioRenderer_GetLatency` @23（LATENCY_TYPE_ALL/SOFTWARE/HARDWARE/…）、`OH_AudioRenderer_GetAudioTimestampInfo` @15、`OH_AudioStreamBuilder_SetFrameSizeInCallback`；ETS `AudioRenderer.getAudioTimestampInfoSync` @19、`AudioLatencyType` @23；无公开“设置音频延迟”API，延迟由应用 PCM 缓冲/PTS 偏置实现；无权限。
- **最佳实践**: 校准只影响播放会话，不改系统全局；默认 0 ms；蓝牙设备单独记忆，不把 A2DP 值套到 LE Audio/HDMI；负延迟需要足够预缓冲，网络流谨慎；校准值变化时用 20 ms 交叉淡化；与 A-04 duck、A-06 音量解耦；测试音用短脉冲而非连续正弦，便于听辨。
- **最新特性**: API23 `GetLatency` 可测系统/软件/硬件延迟，用于给用户“建议值”；API26 音频转换器可能减少缓冲延迟（待验证）；蓝牙 LE Audio 的延迟报告能力待验证；所有新 API 需 API/SysCap 门控。
- **动效 / 视觉 / 触觉**: 滑块 10 ms 步进、数值放大 150 ms；测试图案 2 s 循环；无触觉；减少动效时静态提示。
- **失败 / 降级**: 无法测量 → 只给手动滑块；负延迟超出缓冲 → clamp 到 0 并提示；蓝牙延迟波动 → 记忆值仅初始值，允许用户再调；Engine A → 字幕延迟替代；校准文件损坏 → 0 ms。
- **性能预算**: 延迟调整生效 <100 ms；额外内存 = 延迟秒数×采样率×声道×4 B（500 ms/48k/2ch ≈192 KB）；无爆音；CPU 可忽略。
- **测试与验收**: 真机 D：有线耳机、A2DP、LE Audio、HDMI/eARC、扬声器；用高速相机/音频分析仪测声画差；用例：±500 ms 边界、切设备、重启记忆、Engine A 提示；阈值：校准后 |offset| ≤20 ms（有线）/≤40 ms（蓝牙，未验收）。D 未验收。
- **风险 / Spike**: AVPlayer 完全无音频延迟接口，产品需接受“A 引擎不可调”；负延迟与 seek/缓冲冲突；蓝牙设备名不稳定导致记忆错配；`GetLatency` 的 HARDWARE 类型在本地/耳机上是否可用待验证；与 A-03 重采样叠加的额外延迟需计入。

### A-09 音量增强

- **优先级 / 里程碑**: P1 · M2
- **验收等级**: D（响度/失真/削波需真机与仪器；模拟器只验开关/参数）
- **用户行为**: 设置页“音量增强”0–100% 或 +0…+12 dB；开启后小音量片源更响，但不破音、不显著改变音色；关闭立即恢复；与系统音量、EQ、夜间模式叠加时有明确优先级；UI 标注“可能增加失真/耗电”。
- **实现方案**: 仅 Engine B/C。优先 `OH_AudioRenderer_SetLoudnessGain` @20（-90…+24 dB，usage 限 MUSIC/MOVIE/AUDIOBOOK，必须 NORMAL 延迟，高解析管线不支持）做响度增益；同时自研软限幅（look-ahead 5 ms，阈值 -1 dBFS，release 50 ms）防削波。AVPlayer 只有 `setVolume(0..1)`（不能 >1），无 loudness gain；`audioEffectMode=EFFECT_DEFAULT` 可能含系统响度但不可控，不作为功能承诺。增强上限建议 +9 dB（可配置），超过则提示失真风险。
- **HarmonyOS API**: `OH_AudioRenderer_SetLoudnessGain/GetLoudnessGain` @20（范围 -90.0…24.0 dB；usage 限制；NORMAL 延迟；高解析管线不支持）；`OH_AudioRenderer_SetVolume/SetVolumeWithRamp` @12；`OH_AudioStreamBuilder_SetRendererInfo` @10；`AudioRendererInfo.volumeMode` @19；AVPlayer `setVolume` @9。错误 `AUDIOSTREAM_ERROR_INVALID_PARAM`。无权限。
- **最佳实践**: 先分析片源响度（可选离线 LUFS）再决定增益；不要对已响的片源继续 +9 dB；限幅器放在最后；增益变化用 30 ms 渐变；与 A-10 夜间模式的 makeup gain 只取一个，避免双重提升；不把“音量增强”写成“音质增强”；蓝牙/耳机音量独立，不覆盖用户系统音量。
- **最新特性**: SetLoudnessGain @20 是 API20 新增的官方响度增益，比自研简单；但限制 usage/延迟/管线，API26 可能有更多能力（待验证）；高解析/直通管线不支持，需回退自研增益；HDS 无关。
- **动效 / 视觉 / 触觉**: 滑块跟手；数值 100 ms；开启时短促提示条；无震动；播放中调整不遮挡视频 >2 s。
- **失败 / 降级**: SetLoudnessGain 不支持 → 自研增益+限幅；削波检测 → 自动降 3 dB 并提示；直通/高解析 → 关闭增强或回 PCM；Engine A → 置灰/说明；增益导致功耗升高 → 记录并允许自动关闭。
- **性能预算**: 48k/2ch 增益+限幅 CPU <2%；额外延迟 <5 ms（look-ahead）；无削波（THD+N 不显著恶化，真机测）；内存 <256 KB。
- **测试与验收**: 模拟器：参数/开关/持久化/Engine A 置灰；真机 D：0/3/6/9 dB 扫频与粉噪、限幅、失真、耳机/扬声器/蓝牙、与 EQ/夜间模式叠加；阈值：无削波、无爆音、响度提升可测且不失真投诉。D 未验收。
- **风险 / Spike**: SetLoudnessGain 与限幅器的实际听感；+24 dB 上限不代表可用；高解析/直通管线判定；与系统“媒体音量增强/绝对音量”叠加；专利/宣传风险（不做“音量提升 300%”）。

### A-10 夜间模式/DRC

- **优先级 / 里程碑**: P1 · M2
- **验收等级**: D（动态范围/对白清晰度/听感需真机）
- **用户行为**: 夜间模式开关（低/中/高）后，爆炸声不再突兀、对白更清楚；关闭立即恢复；与 EQ/音量增强互斥或明确顺序；UI 说明“压缩动态范围，可能降低音乐动态”。
- **实现方案**: 仅 Engine B/C。自研 DRC：RMS/峰值检测（attack 5–20 ms、release 100–300 ms）、阈值 -30…-20 dBFS、压缩比 2:1–6:1、makeup +3…+8 dB、末端限幅 -1 dBFS；对白增强可用中频 EQ（300 Hz–3 kHz +2…4 dB）或 AudioSuite Voice Beautifier（@22，非 DRC，仅音色，不承诺对白分离）。AVPlayer 无 DRC API；`EFFECT_DEFAULT` 不可控，不能当夜间模式。AudioSuite 无 DRC 节点，不能替代自研。
- **HarmonyOS API**: 无公开 DRC API。可用 `OH_AudioRenderer_SetLoudnessGain` @20（仅增益）+ 自研 DSP；AudioSuite `EFFECT_NODE_TYPE_VOICE_BEAUTIFIER=205` @22、`SetVoiceBeautifierType`、`EFFECT_NODE_TYPE_NOISE_REDUCTION=202` @22（降噪，不是 DRC）；`OH_AudioSuiteEngine_BypassEffectNode`；无权限。
- **最佳实践**: DRC 放在 EQ 后、限幅前；先测片源响度再定 makeup；夜间模式默认关闭；小音量下 DRC 可能过度压缩，允许关闭；对白增强只做温和中频提升，不做“人声分离”；与 A-09 同时开时只保留一个 makeup；所有参数可重置；不把 DRC 写成“影院级”。
- **最新特性**: AudioSuite @22 提供降噪/人声美化/环境音效节点，但无 DRC；API26 可能有新音频效果节点（待验证）；AudioSession @20 的 duck 与 DRC 是两件事；HDS/视觉无关。
- **动效 / 视觉 / 触觉**: 开关 150 ms；模式切换 200 ms 参数过渡；无触觉；说明文案常驻。
- **失败 / 降级**: DRC 过载 → 降采样/简化检测器/关闭；削波 → 自动降 makeup；AudioSuite 不可用 → 纯自研 DRC；Engine A → 置灰；用户听感不适 → 一键关闭并记住。
- **性能预算**: 48k/2ch DRC CPU <2%；延迟 <10 ms；无泵动（pumping）明显；内存 <256 KB；功耗增量可测。
- **测试与验收**: 模拟器：参数/开关/互斥/持久化；真机 D：电影爆炸/对白/音乐三类片源，0/低/中/高，耳机/扬声器/夜间小音量；阈值：对白可懂度提升、无泵动、无削波、可关闭。D 未验收。
- **风险 / Spike**: DRC 调参主观且片源差异大；AudioSuite 降噪/人声美化是否适合播放（可能针对录音）；与 A-09 的增益叠加；无真机无法验收听感；专利/宣传风险；低端设备 CPU。

### A-11 EAC3/AC3 直通实验

- **优先级 / 里程碑**: P1 · M2
- **验收等级**: C（依赖 HDMI/eARC/接收机/系统直通能力；无设备无法验收）
- **用户行为**: 实验开关“音频直通（EAC3/AC3）”，仅在检测到 HDMI/eARC 且系统支持时可见；开启后声音交给功放解码，播放器音量/ EQ/夜间模式置灰；不支持或失败自动回 PCM，并提示“直通不可用，已切换 PCM”；不承诺 DTS/TrueHD 直通。
- **实现方案**: 仅 Engine C（FFmpeg demux 可取 EAC3/AC3 压缩帧）。流程：探测输出设备为 HDMI/eARC → `OH_AudioManager_GetAudioStreamManager` → `OH_AudioStreamManager_GetDirectPlaybackSupport(streamInfo, usage, &mode)` @19 / `IsDirectPlaybackSupported` @26 → 若 `BITSTREAM_SUPPORTED`，创建 renderer：`SetEncodingType(AUDIOSTREAM_ENCODING_TYPE_E_AC3)` @19、采样率/声道按码流、latency NORMAL、usage MOVIE；把 demux 出的 EAC3 帧按 API 要求送入（是否需要 IEC61937 封装待验证）。AVPlayer 无公开直通开关，不能承诺。未通过探测则 PCM 解码。
- **HarmonyOS API**: `OH_AudioStream_EncodingType.AUDIOSTREAM_ENCODING_TYPE_E_AC3=2` @19；`OH_AudioStream_DirectPlaybackMode` @19；`OH_AudioStreamManager_GetDirectPlaybackSupport` @19；`OH_AudioStreamManager_IsDirectPlaybackSupported` @26；`OH_AudioStreamManager_IsMultichannelPlaybackSupported` @26；`OH_AudioDevice_Type.AUDIO_DEVICE_TYPE_HDMI=27`；`OH_AudioStreamBuilder_SetEncodingType` @10；`AudioDeviceDescriptor`；无权限（HDMI 路由由系统）。
- **最佳实践**: 直通只在用户显式开启时尝试；开启前静音并重建 renderer；不支持时不要反复重试；直通下禁用音量/EQ/DRC/延迟；HDMI 拔出立即回 PCM 或暂停；EAC3 帧边界/同步字要校验；不把 AC3 直通与 EAC3 混为一谈；记录接收机能力（EDID）但不上传。
- **最新特性**: E_AC3 编码类型与直通查询是 API19/26 新增；AudioVivid 编码 @12 是另一条链路（A-12）；DTS/TrueHD 没有对应 `OH_AudioStream_EncodingType`，因此不做直通承诺；API26 的 `IsDirectPlaybackSupported` 更直接，API20 设备可能只有 @19 查询；逐设备门控。
- **动效 / 视觉 / 触觉**: 开关带“实验”标签；开启时提示“音量由功放控制”；失败 toast 300 ms；无触觉。
- **失败 / 降级**: 探测不支持 → 隐藏或置灰；renderer 创建失败 → PCM；播放中失败 → 暂停并重建 PCM 管线，保留进度；接收机不支持多声道 → downmix；HDMI 热插拔 → 暂停 + 重探；不因直通失败阻断视频。
- **性能预算**: 直通 CPU/功耗应低于 PCM 解码；切换延迟 <500 ms；无爆音；PCM 回退不影响 A/V 同步；真机测吞吐/延迟。
- **测试与验收**: 设备 C：HDMI/eARC 接收机/电视、Soundbar、不支持直通的 HDMI 显示器；片源：AC3 5.1、EAC3 5.1/7.1、Atmos（仅测是否降级）；用例：开关、热插拔、seek、切轨、后台；阈值：直通成功时功放显示正确格式、无爆音；失败时 PCM 可播。C 未验收。
- **风险 / Spike**: EAC3 帧的封装要求（IEC61937/裸帧）未在本地头文件说明；eARC 能力与系统策略不透明；HDMI 音频路由与 C-13 多屏冲突；AVPlayer 是否有隐藏直通能力未知；专利/许可（Dolby）与个人使用边界；不做 DTS/TrueHD 直通。

### A-12 AudioVivid 解码/输出

- **优先级 / 里程碑**: P2 · M3
- **验收等级**: C（依赖设备解码器、AudioVivid 渲染链路、内容；无设备不承诺）
- **用户行为**: 仅当设备/系统支持时显示“AudioVivid”标识；不支持时正常 PCM 播放或提示“设备不支持 AudioVivid，已转立体声”；不承诺对象音频定位/全景声效果。
- **实现方案**: 探测 `OH_AVCodec_GetCapability(OH_AVCODEC_MIMETYPE_AUDIO_VIVID, false)` @11 与 `IsHardware`；Engine C demux 出 AudioVivid 流后交 OHCodec 解码；输出侧若 OHAudio 支持 `AUDIOSTREAM_ENCODING_TYPE_AUDIOVIVID` @12，按对象音频格式创建 renderer；否则 downmix 立体声（A-03）。AVPlayer 的 `CodecMimeType` 未列出 AudioVivid，不能承诺 AVPlayer 路径；`OH_MD_KEY_AUDIO_OBJECT_NUMBER` @11 可读对象数。需要设备/内容做真实验证。
- **HarmonyOS API**: `OH_AVCODEC_MIMETYPE_AUDIO_VIVID` @11；`OH_MD_KEY_AUDIO_OBJECT_NUMBER` @11；`OH_AudioStream_EncodingType.AUDIOSTREAM_ENCODING_TYPE_AUDIOVIVID=1` @12；`OH_AudioStreamBuilder_SetEncodingType` @10；`OH_AudioStream_ChannelLayout`；AudioSuite HOA Space Render `EFFECT_NODE_TYPE_HOA_SPACE_RENDER=212` @26（仅渲染节点，不等于解码）；无权限。
- **最佳实践**: 只做能力探测与“支持则播”；对象音频不套普通 5.1 downmix；渲染链路/扬声器布局由系统决定；不承诺耳机空间音频；与 A-11 直通互斥；日志只记录对象数/采样率，不记录内容；失败时回 PCM 立体声。
- **最新特性**: AudioVivid 编码类型 @12、HOA Space Render @26 是新能力；API20 基线可能没有解码器；设备形态（手机/平板/耳机）差异大；HDS/视觉无关。
- **动效 / 视觉 / 触觉**: 信息面板显示“AudioVivid/对象音频”标签；无特效；不因标识改变 UI 布局。
- **失败 / 降级**: 无解码器 → 提示并转 PCM/立体声；有解码无渲染 → downmix；播放失败 → 换引擎/软解；不中断视频；不下载额外解码库（许可风险）。
- **性能预算**: 解码 CPU/功耗待真机；对象音频内存高于立体声，设上限；downmix 不影响 A/V 同步；无爆音。
- **测试与验收**: 设备 C：支持 AudioVivid 的手机/平板/耳机/音响；片源：官方 Demo/对象音频；用例：探测、播放、downmix、切轨、后台；阈值：能播则声画同步、不能播则清晰降级。C 未验收。
- **风险 / Spike**: 设备解码器与输出链路不明；AVPlayer 是否支持未知；AudioVivid 许可/内容获取；HOA Space Render 与解码/输出不是一回事；无法在模拟器验证。

### A-13 后台/息屏音频播放

- **优先级 / 里程碑**: P0 · M1-C/M1.5
- **验收等级**: D（后台/息屏/锁屏/连续任务必须真机）
- **用户行为**: 按 Home/锁屏/息屏后音频继续；通知/锁屏显示封面、标题、播放/暂停/进度；耳机线控/媒体键可控；再次打开应用恢复画面与进度；被系统回收/断电后不假装仍在播放；视频后台默认仅音频（PiP 另见 C-09）。
- **实现方案**: AVPlayer + AVSession + 连续任务：`backgroundTaskManager.startBackgroundRunning(context, [BackgroundMode.AUDIO_PLAYBACK], wantAgent)`，权限 `ohos.permission.KEEP_BACKGROUND_RUNNING`；同时创建/激活 AVSession（C-01），`setAVMetadata`/`setAVPlaybackState`，订阅 `on('play'/'pause'/'stop'/'seek'/'setSpeed')` 转发给播放器。API20 只允许一个连续任务，API21+ 才有多任务（按架构基线；SDK 注释未完整说明，待验证）。Engine B/C：Native renderer 必须保持运行；音频焦点用 A-04；不要依赖 UI Ability 存活；播放会话由长生命周期服务/对象持有。息屏音频与视频解码：视频可停/降帧，音频继续；恢复前台再重建 Surface（K-13）。
- **HarmonyOS API**: `backgroundTaskManager.startBackgroundRunning/stopBackgroundRunning/updateBackgroundRunning`，`BackgroundMode.AUDIO_PLAYBACK=2` @9，权限 `ohos.permission.KEEP_BACKGROUND_RUNNING`；`@ohos.multimedia.avsession`：`createAVSession`、`setAVMetadata`、`setAVPlaybackState`、`setLaunchAbility`、`on('play'|'pause'|'stop'|'seek'|'setSpeed')`；通知由 AVSession/系统媒体通知承载（C-02）；无额外权限（自身 session 不需要 MANAGE_MEDIA_RESOURCES）。
- **最佳实践**: 先建 AVSession 再申请连续任务，避免 API20 的额外通知；后台只保留音频，不保留视频解码/GL；息屏时降低 UI 刷新；媒体键事件幂等；进度上报节流 1 s；被系统停止连续任务时保存进度并暂停；不要用前台服务滥用保活；蓝牙/耳机拔出按 A-05 暂停；锁屏隐私（标题/封面可隐藏，X-03）。
- **最新特性**: API20 连续任务通知行为变化（未连 AVSession 时显示通知）；API21+ 多连续任务；AVSession 媒体通知/锁屏控制持续演进；API26 可能有媒体会话新字段（待验证）；HDS 无关。按 `canIUse` 与设备类型门控，TV 不承诺。
- **动效 / 视觉 / 触觉**: 通知/锁屏封面 1:1 裁切；播放/暂停图标 120 ms；无应用内动效；耳机按键可选轻触觉（系统控制）。
- **失败 / 降级**: 连续任务申请失败 → 前台播放 + 提示“后台播放受限”；AVSession 创建失败 → 仍可前台播放，后台可能被暂停；系统回收 → 保存进度，下次续播；音频焦点丢失 → 按 A-04；息屏后解码失败 → 仅音频/暂停并提示；通知权限关闭 → 通知不显示但不阻断音频。
- **性能预算**: 后台音频 CPU/功耗为前台播放的 30–60%（目标，真机测）；息屏 8 h 电量增幅可测；内存不增长；无唤醒风暴；通知更新 ≤1 次/s。
- **测试与验收**: 真机 D：Home/锁屏/息屏/8 h soak、通知控制、耳机键、蓝牙、来电、系统回收、连续任务限制、API20/21+ 差异；模拟器只能验 AVSession/任务 API 调用；阈值：后台 30 min 不断音、进度准确、无非法保活。D 未验收。
- **风险 / Spike**: API20 单连续任务与多任务边界；AVSession 与 backgroundTask 通知重复；Native 引擎后台线程优先级/功耗；息屏音频与视频 Surface 恢复；TV/2in1 差异；系统回收策略不透明。

### A-14 音乐模式（音频库/播放页）

- **优先级 / 里程碑**: P2 · M3
- **验收等级**: E（纯 UI/播放/元数据可在模拟器验收；后台/音质 D 未验收）
- **用户行为**: 切换到“音乐”页，看到音频库、专辑封面、艺术家、播放列表；播放页大封面/标题/进度/上一首下一首/循环/随机；无视频画面；支持后台/锁屏；歌词仅作为后续扩展（不属本域承诺）。
- **实现方案**: 复用 Engine A（AVPlayer）纯音频路径：`audioRendererInfo.usage=STREAM_USAGE_MUSIC`（无视频时默认 MUSIC），`audioEffectMode` 默认；元数据用 AVMetadataExtractor（L-05），封面用 AVImageGenerator（L-06）；媒体库/播放列表复用 L-07/L-11/L-12；后台/A-13、AVSession/C-01。不新建音频引擎，不引入音乐服务端；不做在线曲库。
- **HarmonyOS API**: `media.AVPlayer` @9；`audio.AudioRendererInfo.usage=StreamUsage.STREAM_USAGE_MUSIC`；`AVMetadataExtractor`（L-05）；`AVImageGenerator`（L-06）；`AVSession`（C-01）；`backgroundTaskManager`（A-13）；无新增权限；音频文件通过 Picker/沙箱（L-01/L-04），不申请 READ_AUDIO。
- **最佳实践**: 纯音频时关闭视频 Surface/解码以省电；封面缓存 LRU；播放页与视频播放器共享播放会话，避免双实例；随机/循环状态持久化；切歌淡入淡出 50 ms；不自动扫描隐私目录；无歌词时显示封面而非空白。
- **最新特性**: 复用 A-13 的后台/AVSession；API26 若有媒体会话/音频新特性按门控；HDS 卡片/材质仅作可选视觉（V-10），非唯一路径；M3 不与 TV/云盘强绑定。
- **动效 / 视觉 / 触觉**: 封面 300 ms 共享元素转场（V-07 边界）；播放/暂停 120 ms；切歌 200 ms 淡入；进度条拖拽跟手；无触觉或轻触觉；减少动效时直接切换。
- **失败 / 降级**: 封面缺失 → 占位图；元数据缺失 → 文件名；后台受限 → 前台播放；文件被删除 → 标记失效并跳过；音频解码失败 → 错误态/下一首；不做在线兜底。
- **性能预算**: 冷启动音乐页 <500 ms（1k 条库）；封面解码 <16 ms/张；滚动 60 fps；后台功耗同 A-13；内存封面缓存 ≤32 MB。
- **测试与验收**: 模拟器：音频导入/播放/切歌/循环/随机/元数据/封面/空态/错误态；真机 D：后台/锁屏/耳机键/蓝牙；阈值：无视频 Surface 泄漏、切歌无爆音、进度准确。M3 前不阻塞 M1。
- **风险 / Spike**: 与视频播放会话的单实例约束；音频库规模与 L-15 性能；封面版权/隐私；歌词/在线曲库属额外范围；M3 排期。

---

## 3. 跨域协同矩阵

| 本域 ID | 主要协同 | 协同点 |
|---|---|---|
| A-01 | K-08、S-06、G-17、L-05 | 切轨原子性、字幕轨同面板、媒体信息、按文件记忆 |
| A-02 | K-05、K-33、P-03/P-04 | AudioClock、A/V 同步、倍速/音调 |
| A-03 | K-20、K-33、C-13 | 音频编码矩阵、时钟、HDMI 多声道 |
| A-04 | C-01/C-03、C-08、A-13 | AVSession 媒体键、后台、焦点 |
| A-05 | C-03、C-13、X-03 | 耳机键、HDMI、隐私（拔耳机暂停） |
| A-06 | G-05、V-04、A-09 | 音量手势/HUD、增强 |
| A-07/A-09/A-10 | K-15/K-16、T-11、X-11 | 仅 Native 引擎、性能预算、DSP/库许可 |
| A-08 | K-33、S-07、C-13 | A/V 同步、字幕延迟区分、HDMI/蓝牙 |
| A-11 | C-13、A-03、K-20 | HDMI/eARC、downmix、EAC3 解码 |
| A-12 | K-20、C-13、A-03 | AudioVivid 解码矩阵、输出链路 |
| A-13 | C-01/C-02/C-08/C-11、P-16 | AVSession/通知/锁屏/后台/睡眠定时 |
| A-14 | L-05/L-06/L-11/L-12、A-13 | 元数据/封面/播放列表/后台 |

---

## 4. Spike 清单（按优先级）

| # | Spike | 目的 | 退出条件 |
|---|---|---|---|
| S-01 | AVPlayer 音频可观测性 | 确认 `getTrackDescription` 字段完整性、`trackChange` 时机、`audioInterrupt` 组合 | 3 类容器 × 3 设备样本记录；未知字段标“待验证” |
| S-02 | OHAudio FAST 限制 | 确认 usage/采样率/声道/混音限制与 GetFastStatus 行为 | 真机记录 FAST/NORMAL 切换、欠载、功耗 |
| S-03 | AudioSuite 集成 | EQ 节点输入/输出格式、延迟、CPU、与 OHAudio 的线程模型 | 48k/2ch 10 段 EQ 可听、CPU 达标、无爆音 |
| S-04 | 自研 biquad EQ | API20/21 回退可行性 | 频响/失真/稳定性达标 |
| S-05 | 音频延迟校准 | 蓝牙/HDMI 延迟测量与缓冲策略 | ±500 ms 校准、记忆、无爆音 |
| S-06 | EAC3 直通 | 直通查询、帧封装、HDMI/eARC 行为 | 功放识别 EAC3；失败回 PCM |
| S-07 | AudioVivid | 设备解码/输出链路 | 能播则记录格式；不能播则明确降级 |
| S-08 | 后台音频 | 连续任务/AVSession/息屏/回收 | 30 min 后台不断音、通知可控 |
| S-09 | 路由策略 | 拔耳机/蓝牙/HDMI 暂停与恢复 | 无外放泄漏、无重复暂停 |
| S-10 | 音轨记忆 | 指纹稳定性/隐私/迁移 | 重启/移动/改名场景可恢复或明确失效 |

---

## 5. 测试与验收矩阵（本域）

| 类别 | 用例 | 等级 | 通过阈值 |
|---|---|---|---|
| 音轨 | 多音轨切换 100 次、切轨中 seek/暂停、记忆恢复 | E/D | 无崩溃、无双重音轨、回显一致、≤1 s |
| 倍速/音调 | 0.25/0.5/1/2/3/4x、长按、切轨后倍速 | E/D | 无变调投诉、无爆音、时钟不漂 |
| 焦点 | 来电/导航/其他播放器/闹钟/duck/mute | E/D | 自动暂停/恢复正确、无双声 |
| 路由 | 拔插耳机、蓝牙、LE Audio、HDMI、USB | D | 拔耳机不外放、切换不丢进度 |
| 音量 | 手势/按键/静音/独立音量/蓝牙绝对音量 | E/D | HUD 与实际一致、无爆音 |
| EQ/增强/DRC | 预设/自定义/叠加/削波/CPU | D | 频响达标、无削波、CPU 预算内 |
| 延迟校准 | ±500 ms、蓝牙/HDMI、重启记忆 | D | 有线 ≤20 ms、蓝牙 ≤40 ms（未验收） |
| 直通 | AC3/EAC3、HDMI/eARC、热插拔 | C | 功放识别；失败回 PCM |
| AudioVivid | 探测/播放/downmix | C | 能播则同步；不能播清晰降级 |
| 后台 | Home/锁屏/息屏 30 min/8 h、通知/耳机键 | D | 不断音、进度准、无非法保活 |
| 音乐模式 | 导入/播放/切歌/循环/随机/封面 | E | 60 fps、无 Surface 泄漏 |

> 模拟器只做 1080p30 H.264 软解伴随音频与状态机；不得用模拟器结果通过 D/C 项。

---

## 6. P0 风险与未解决项

### 6.1 P0/P1 风险

1. **AVPlayer 无 PCM/音效注入点**：A-07/A-08/A-09/A-10 在 Engine A 不可实现；产品若要求“所有播放都有 EQ/夜间模式”，必须接受 UI 置灰或改用 Native 引擎，不能在 M1 承诺。影响 A-07/A-08/A-09/A-10（P1），但会引发用户预期落差，按 P1 风险处理。
2. **AudioSuite 仅 @22**：API20 基线（HarmonyOS 6.0）设备不可用；EQ 必须自研回退；`libohaudiosuite.so` 动态加载失败要安全降级。影响 A-07。
3. **D/C 项无真机**：路由、蓝牙、HDMI、直通、AudioVivid、后台、低延迟均未验收；不得在文案/ROADMAP 写“已支持”。影响 A-02/A-03/A-05/A-07/A-08/A-09/A-10/A-11/A-12/A-13。
4. **AC3/EAC3/DTS/TrueHD 解码器逐设备差异**：MIME @22/@23，API20 设备可能无；AVPlayer 是否软解未知；需 K-12 探测 + 失败提示。影响 A-11、K-20。
5. **EAC3 直通封装/链路不明**：`AUDIOSTREAM_ENCODING_TYPE_E_AC3` 只说明编码类型，未说明帧封装；eARC/接收机能力不透明；只能实验。影响 A-11。
6. **AudioVivid 输出链路不明**：解码 MIME @11 不等于设备可输出；AVPlayer 不支持；只能 P2/M3 探测。影响 A-12。
7. **后台/焦点/AVSession 三方交互**：API20 单连续任务、API21+ 多任务、通知归属、Native 焦点需自建；需与 C-08/C-11/A-04 联测。影响 A-13/A-04。
8. **拔耳机策略**：系统可能已自动暂停；重复 pause 可能造成状态错乱；需 S-09 实测。影响 A-05。

### 6.2 未解决项（必须在 Spike/Review 关闭）

1. AVPlayer 多音轨 `language/track_name` 字段在 MKV/TS/HLS 的稳定性；音频描述轨识别。
2. AVPlayer 是否内置“拔耳机暂停”、是否会与 A-05 的应用策略冲突。
3. OHAudio FAST 的 usage/采样率/声道限制与真机行为；`GetFastStatus` 的可靠性。
4. AudioSuite EQ 的增益单位/范围、输入输出格式约束、与 OHAudio 的线程/延迟模型；@22 以下回退方案。
5. EAC3 直通的帧封装（IEC61937/裸帧）、eARC 能力、HDMI 热插拔行为。
6. AudioVivid 的设备解码器/输出链路/内容获取。
7. 蓝牙/LE Audio/HDMI 的可测延迟与校准精度；`GetLatency` 各类型可用性。
8. 系统音量写入路径（`AVVolumePanel`/音量键/`AudioVolumeGroupManager.setVolume`）的三方应用开放范围；`APP_INDIVIDUAL` 在 AVPlayer 上的实际表现。
9. API20/21 设备上 AC3/EAC3/DTS/TrueHD 的实际解码器与实例数。
10. 音频延迟在 AVPlayer 路径的替代方案（仅字幕延迟？是否需要产品接受限制）。
11. 音频焦点 `InterruptHint` 组合在不同 API/设备的一致性；AudioSession 与 AVPlayer 内部策略是否冲突。
12. 后台连续任务在 API20/21+ 的任务数限制与系统回收策略（SDK 注释未完整覆盖，需官方文档/真机）。

---

## 7. Review 自检

- 14 个 ID（A-01..A-14）全部有条目，均含 README 第 4 节 11 个字段（优先级、验收、行为、实现、API、最佳实践、最新特性、动效、失败降级、性能、测试、风险，共 12 个 `- **` 字段）。
- 所有 API 标注 @since/权限/错误码/设备限制；无法确认的写“待验证”。
- 无真机的 D/C 项均写“未验收”；未把模拟器结果外推到硬解/HDR/路由/后台。
- 未写实现代码；未修改本域外文件。

### 7.1 本轮技术核对与修正（2026-11-09）

| # | 发现 | 修正 |
|---:|---|---|
| 1 | 初稿把系统音量写入写成 `AudioVolumeManager.setVolume`，但 SDK 26 的 `AudioVolumeManager` 只有 `getVolumeByStream` 等读接口 | A-06 改为 `AVVolumePanel`/音量键 + `getVolumeByStream` @20 只读同步；明确 `AudioManager.setVolume` 已废弃且需 `ACCESS_NOTIFICATION_POLICY` |
| 2 | 初稿把 `OH_AudioRenderer_GetLatency` 归到 API26 | 改为 @23（`OH_AudioStream_LatencyType` @23）；API26 只保留直通/多声道/offload 查询与 `OH_AudioConverter` |
| 3 | 初稿的 InterruptHint @since 不完整 | 补全 NONE @8、DUCK @7、UNDUCK @8、MUTE/UNMUTE @20 |
| 4 | 初稿把 `OH_AudioRenderer_OutputDeviceChangeCallback` 写成未知 @since | 补 @11；AudioSession 回调用 ETS `on('currentOutputDeviceChanged')` |
| 5 | 初稿未区分 AudioSuite EQ（@22）与自研 biquad 回退 | A-07 明确 API20/21 回退，AudioSuite 固定 48k/S16LE/2ch |
| 6 | 初稿未明确 AVPlayer 无 PCM/音效注入点 | 摘要 0.1、A-07/A-08/A-09/A-10 与 P0 风险均写明 |

### 7.2 仍需独立 review

1. 技术准确性：逐 API 对照 SDK 26，重点 A-02 FAST 限制、A-03 重采样/downmix、A-04 焦点组合、A-06 音量写入、A-07 AudioSuite、A-11 EAC3。
2. 完备性：对照 `00-feature-inventory.md`，确认 A-01..A-14 无漏项、P0/P1 均有验收。
3. 动效/视觉：A-01/A-06/A-07/A-08/A-14 的面板/HUD 规格是否符合 90/91 文档 token。
4. 产品：EQ/夜间模式/音量增强在 Engine A 不可用的预期管理；A-11/A-12 实验边界。
5. 红队：随机抽取 A-04/A-07/A-11/A-13，要求给出 API 证据、失败路径与验收方法。
