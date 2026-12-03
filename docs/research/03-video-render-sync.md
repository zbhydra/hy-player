# 03 视频渲染、音画同步与帧调度

> 版本: v1.1（独立审核修订；证据门禁 OPEN）
> 更新: 2026-11-10
> 状态: Phase R 研究；文档级 P0/P1 已修复；证据门禁 OPEN；待人类签字/红队复核；本域主责 K-30..K-35，协同 K-04/K-05/K-06/K-09/K-11/K-13/K-21..K-24、A-02/A-05/A-08、P-02/P-03/P-08/P-13/P-14、G-08/G-14、C-10、V-12、T-13
> 依据: `docs/research/README.md` v0.5、`00-feature-inventory.md` v1.2
> 证据口径: 本机 SDK `E:\Program Files\Huawei\DevEco Studio\sdk\default\openharmony`（API 26.0.0.105）逐文件 grep；官方文档/最佳实践标注 URL；社区文章明确标注；无真机项一律“未验收”。

---

## 0. 结论与边界

1. **Engine A（AVPlayer）不暴露帧调度**。解码、CSC、HDR 元数据、A/V 同步、丢帧策略全部在媒体框架内部；应用只控制 Surface、`preferredHdr`、倍速、缩放模式，并通过 `currentTime`/`getPlaybackPosition`/`getCurrentPresentationTimestamp`/`PlaybackMetrics` 观测。不要试图对 AVPlayer 使用 `RenderOutputBufferAtTime` 或 DisplaySoloist 驱动帧。
2. **Engine B/C 才由应用做帧调度**。OHCodec 使用 Surface 模式直写 `OHNativeWindow`，由应用计算 `steady_clock` 绝对时间戳调用 `OH_VideoDecoder_RenderOutputBufferAtTime`；A/V 同步以 OHAudio `GetAudioTimestampInfo` 为主时钟，无音频/音频失败时退化为 steady clock。
3. **零拷贝 = Surface 模式 + 不读回 CPU**。`OH_NativeWindow` 承载图形缓冲，显示合成器消费；任何 CPU 读回、CPU 缩放、glReadPixels 都会破坏零拷贝，仅诊断截图走 `AVImageGenerator`/系统截图。
4. **NativeImage+GLES 只允许 SDR、非 DRM、非 HDR**，且默认关闭；HDR Vivid/DRM 强制 AVPlayer。GLES 后处理增加一次 GPU 合成与延迟，P2 才做。
5. **`OH_NativeWindow_SetBufferHold` 不是“清残帧”**。官方语义是提前缓存一帧并延迟一帧上屏，用于吸收偶发长帧（以 1 个 VSync 延迟换稳态），只在帧调度专题使用；seek 残帧靠 blackout/隐藏 Surface/新 generation 首帧判定，不能误用。
6. **24p 没有真正的 24Hz 保证**。视频 VRR（`OH_MD_KEY_VIDEO_DECODER_OUTPUT_ENABLE_VRR`，API 15+）对 ≤30fps 源建议 30Hz；24p 在 60Hz 上必须 3:2 cadence，应用用 `RenderOutputBufferAtTime` 排程，或在设备支持 24/48/120Hz 时提示系统，但仍可能被系统策略覆盖。
7. **无真机**：K-30/K-31/K-32/K-35 为 D，K-34 为 C，K-33 为 E+D；所有帧率/延迟/功耗数值是**目标值/假设**，不是验收结论。

---

## 1. 渲染与时钟架构

### 1.1 三条渲染路径

| 路径 | 引擎 | 数据流 | A/V 同步 | HDR/DRM | 应用可控点 |
|---|---|---|---|---|---|
| R-A 系统直通 | Engine A AVPlayer | AVPlayer → SurfaceLease 的 `surfaceId` → 显示合成 | 框架内部（音频为主） | HDR10/HLG/Vivid、DRM/CENC 可用 | Surface、`preferredHdr`、`videoScaleType`、倍速、播控 |
| R-B Surface 直通 | Engine B/C | demux → OHCodec Surface 模式 → `OHNativeWindow` → 显示合成 | 应用 AudioClock/steady clock | 仅 SDR（本阶段） | 全部：buffer、时间戳、丢帧、flush、surface |
| R-C GLES 后处理 | Engine B/C | demux → OHCodec → `OH_NativeImage`（OES 纹理）→ GLES 后处理 → EGL/WMSurface | 应用时钟 + NativeVSync/DisplaySoloist | 仅 SDR、非 DRM、非 HDR | 全部 + shader/效果开关 |

```
Engine B/C:
  AVSource/FFmpeg demux
      └─ OH_VideoDecoder (surface mode)
            └─ OHNativeWindow (SurfaceLease) ──► display compositor
      └─ OHAudio Renderer ──► audio HAL
                 └─ GetAudioTimestampInfo ──► PlaybackClock ──► frame scheduler
```

### 1.2 时钟域与符号

| 符号 | 含义 | 单位/时基 |
|---|---|---|
| `ptsUs` | 帧在媒体时间线上的 PTS（已加 `OH_MD_KEY_START_TIME`/track start 偏移） | µs |
| `rate` | 播放倍速，产品范围 0.25–4.0 | 标量 |
| `t0` | 采样音频时钟时的 `steady_clock` 时刻 | ns |
| `framePos` | `OH_AudioRenderer_GetAudioTimestampInfo` 返回的已提交硬件帧数 | 帧 |
| `tsNs` | 该 `framePos` 在 `CLOCK_MONOTONIC` 时基的呈现时间戳 | ns |
| `audioMediaUs` | `framePos * 1_000_000 / sampleRate` | µs |
| `nowNs` | 调度时 `steady_clock` 当前值 | ns |

预测音频主时钟：

```
audioMediaUs(t) = audioMediaUs0 + (t_ns - tsNs) / 1000 * rate
```

视频帧目标上屏时刻（steady clock，ns）：

```
targetNs = tsNs + (ptsUs - audioMediaUs) * 1000 / rate
```

- `targetNs` 必须落在“当前时间附近”的容差内；官方明确：偏差过大时 Surface **忽略时间戳并尽快上屏，且不丢帧**（见 K-31），因此调度器必须先 clamp 再调用。
- `tsNs` 为 `CLOCK_MONOTONIC`，`RenderOutputBufferAtTime` 要求 `std::chrono::steady_clock`；Linux/OH 上二者通常同为 `CLOCK_MONOTONIC`，但**必须真机 Spike 验证**（R-01）。若不同，采样一次 `offsetNs = steady_now - monotonic_now` 后换算。

### 1.3 SurfaceLease 的渲染职责（与 K-04 的边界）

- 持有 `surfaceId`、`OHNativeWindow*`、`generation`、可见性/blackout、HDR 标志、旋转/缩放模式。
- Native 渲染器只使用 lease 提供的 window，不创建单例 Surface；lease 销毁/重建时以 generation 拒绝旧回调。
- 切 Surface：先停/挂起渲染 → `OH_VideoDecoder_SetSurface(codec, newWindow)`（允许 executing 态）→ 新 generation 首帧 → 解除 blackout。
- 不改变本域结论：PiP/投屏/HDR/DRM 只走 Engine A（09/01 文档）。

### 1.4 版本门控

> 工作假设：HarmonyOS 6.0 ≈ API 20 基线、6.1 ≈ API 22/23、7 ≈ API 26；本项目的硬门控一律用 `@since`/运行时能力探测，不依赖系统版本号。版本映射以官方 release note 为准（**待验证**）。

| API/能力 | @since | 用途 | 降级 |
|---|---:|---|---|
| `OH_VideoDecoder_RenderOutputBufferAtTime` | 12 | Native 定时上屏 | <12 不存在（本项目 API20 起，无问题） |
| `OH_NativeWindow_CreateNativeWindowFromSurfaceId` | 12 | surfaceId → NativeWindow | 用 `OH_ArkUI_XComponent_GetNativeWindow` @19 |
| `OH_MD_KEY_VIDEO_DECODER_OUTPUT_ENABLE_VRR` | 15 | 视频 VRR | 不支持则固定刷新率 + 3:2 |
| `OH_AudioRenderer_GetAudioTimestampInfo` | 15 | Native 音频主时钟 | `GetTimestamp` @10（不适配倍速）或 steady clock |
| `OH_NativeImage_SetDropBufferMode` | 17 | GLES 消费端丢帧 | 手动跳过 `UpdateSurfaceImage` |
| `OH_NativeVSync_SetExpectedFrameRateRange` | 20 | 原生渲染帧率提示 | 只请求 VSync，不设范围 |
| `Display.supportedRefreshRates` | 20 | 查询刷新率集合 | `refreshRate` @7 单值 |
| `OH_NativeImage_CreateWithSingleBufferMode` / `GetColorSpace` / `AcquireLatestNativeWindowBuffer` | 22 | GLES 低延迟/色彩 | 普通 `OH_NativeImage_Create` @9 |
| `display.getBrightnessInfo` | 22 | HDR headroom/SDR nits | 不做应用侧 tone mapping |
| `getPlaybackStatisticMetrics` / `PlaybackMetricsKey` | 23 | 统计与验收 | 自建 hitrace 指标 |
| `getCurrentPresentationTimestamp` | 23 | AVPlayer 呈现时间（µs，stagemodelonly） | `getPlaybackPosition` @18（ms） |
| `PlaybackMetricsKey.LIP_ASYNC_COUNT/TOTAL_LIP_ASYNC_TIME` | 26 | 系统级音画异步统计 | 高速相机/人工 |
| `OH_COLORSPACE_BT2020_LOG_*` | 26 | HDR Vivid log 传递（待验证） | BT2020 HLG/PQ @12 |
| `setPlaybackRate` 上限 8x | 20 起（API24 及以下 4x） | 产品只用 0.25–4x | `setSpeed` @9 |

---

## 2. 功能条目（本域主责）

### K-30 NativeWindow direct surface 零拷贝

- **优先级 / 里程碑**: P1 · M2
- **验收等级**: D（真机；模拟器只能验功能/错误路径，不代表性能）
- **用户行为**: 打开 Engine B/C 支持的本地/HTTP 传统容器（AVI/WMV/RMVB/FLV/ASF/VOB 等，以能力探测为准），画面直接进入 XComponent Surface；播放/暂停/seek/旋转不出现黑屏或闪烁；统计面板显示“Surface 直通/零拷贝”。不支持时给出原因并回退 AVPlayer 或软解+GLES。
- **实现方案**:
  - Engine B/C；OHCodec **Surface 模式**。Hardware decoder 输出 NV12/P010 等图形缓冲，直接写入 lease 的 `OHNativeWindow`，显示合成器消费；应用不 `GetBufferHandle`、不 mmap、不读回。
  - 取 Surface：ArkTS `XComponentController.getXComponentSurfaceId()`（@9）→ Native `OH_NativeWindow_CreateNativeWindowFromSurfaceId(surfaceId, &window)`（@12）；或 Node-API XComponent 的 `OH_ArkUI_XComponent_GetNativeWindow(surfaceHolder)`（@19）。
  - 调用顺序：
    1. `OH_VideoDecoder_CreateByMime` → `OH_VideoDecoder_RegisterCallback`（@11）
    2. `OH_VideoDecoder_Configure(format)`（@9）
    3. `OH_VideoDecoder_SetSurface(codec, lease.window)`（@9，必须在首次 `Prepare` 前；executing 态可直接切）
    4. `OH_VideoDecoder_Prepare` → `Start`
    5. 输出回调 `OnNewOutputBuffer(index)` → 调度器 → `RenderOutputBufferAtTime` / `RenderOutputBuffer`，**不要**再 `FreeOutputBuffer`
    6. 停止：`Stop` → `Flush`（使所有旧 index 失效）→ `Destroy`
  - 缩放/裁剪：`OH_NativeWindow_NativeWindowSetScalingModeV2`（@12，`OH_SCALING_MODE_SCALE_FIT_V2` 保比例留黑边 / `..._SCALE_CROP_V2` 裁剪填满）；不要在 Native 侧重设 buffer 几何，除非自产 buffer。
  - 旋转：优先 demux 元数据 `OH_MD_KEY_ROTATION`（@9）或 `OH_MD_KEY_VIDEO_TRANSFORM_TYPE`（@12，优先）；UI 方向锁见 G-08，不在渲染层重建 Surface。
  - 安全边界：DRM/CENC 不走本路径；HDR Vivid 默认强制 A，只有经 K-34 的 CSC 转 SDR 的研究 fallback 才可能走本路径，M2 不承诺；需要读回像素的截图/缩略图走 P-14/P-13，不破坏零拷贝。
- **HarmonyOS API**:
  - `native_window/external_window.h`（ArkGraphics2D，`libnative_window.so`，syscap `SystemCapability.Graphic.Graphic2D.NativeWindow`）：`OH_NativeWindow_CreateNativeWindowFromSurfaceId` @12；`OH_NativeWindow_NativeWindowSetScalingModeV2` @12；`OH_NativeWindow_NativeWindowFlushBuffer` @8（仅自产 buffer）；`OH_NativeWindow_NativeWindowAbortBuffer` @8；`OH_NativeWindow_GetLastFlushedBufferV2` @12；`OH_NativeWindow_SetBufferHold` @12；`OH_NativeWindow_SetColorSpace` @12；`OH_NativeWindow_SetMetadataValue` @12。
  - `multimedia/player_framework/native_avcodec_videodecoder.h`（AVCodecKit，`libnative_media_vdec.so`，syscap `SystemCapability.Multimedia.Media.VideoDecoder`）：`OH_VideoDecoder_SetSurface` @9；`OH_VideoDecoder_RenderOutputBuffer` @11；`OH_VideoDecoder_FreeOutputBuffer` @11；`OH_VideoDecoder_Flush` @9；`OH_VideoDecoder_Stop` @9。
  - `ace/xcomponent/native_interface_xcomponent.h`（ArkUI）：`OH_ArkUI_XComponent_GetNativeWindow` @19；`OH_NativeXComponent_RegisterSurfaceShowCallback/HideCallback` @12（用于可见性）。
  - 权限：无。设备限制：Surface 数量/尺寸受窗口系统限制；折叠/多窗口/外接显示会重建 Surface。
  - 错误码：`NATIVE_ERROR_INVALID_ARGUMENTS` 40001000、`NATIVE_ERROR_NO_CONSUMER` 41202000、`NATIVE_ERROR_CONSUMER_DISCONNECTED` 41211000、`NATIVE_ERROR_BUFFER_STATE_INVALID` 41207000、`NATIVE_ERROR_UNSUPPORTED` 50102000；`AV_ERR_OPERATE_NOT_PERMIT` 2（buffer 模式）、`AV_ERR_INVALID_STATE` 8、`AV_ERR_UNSUPPORT` 9。
- **最佳实践**:
  - 只在 Surface 模式调用 `SetSurface`；buffer 模式会返回 `AV_ERR_OPERATE_NOT_PERMIT`。
  - 输出回调中不要做耗时操作；把 index 交给调度器线程，回调立即返回。
  - `Flush` 会使所有已上报 index 失效，Flush 前不得再持有/使用旧 index。
  - 默认关闭 CPU 访问：通过 `OH_NativeWindow_NativeWindowHandleOpt(window, SET_USAGE, usage)`（@8）清除 CPU_READ/CPU_WRITE（具体 bit 见 `OH_NativeBuffer_Usage`），降低功耗（官方 FAQ 建议）。
  - 4K 时优先 6–8 个 buffer；不要无限增加，避免内存与显示延迟。
- **最新特性**:
  - API 19：`OH_ArkUI_XComponent_GetNativeWindow` 直接拿 SurfaceHolder 的 NativeWindow，适配新 XComponent/Node-API。
  - API 22：`OH_MD_KEY_VIDEO_NATIVE_BUFFER_FORMAT`（@22）可在 buffer 模式指定 DMA 原生格式，为后续 GLES 零拷贝导入留口；M2 不启用。
  - API 26：`OH_COLORSPACE_BT2020_LOG_*` 色彩空间（@26），仅探测，不用于 Native HDR 承诺。
  - HarmonyOS 6.0/6.1/7 的 LTPO/VRR 只影响显示刷新，不改变 Surface 直通路径；以 API 20/22/26 门控，低版本无该符号时编译期/运行期双门控。
- **动效 / 视觉 / 触觉**: N/A（无 UI）。切 Surface/旋转时的 blackout 过渡由 90 动效文档定义（建议 ≤120ms 淡出淡入），本域只提供“首帧就绪”信号。
- **失败 / 降级**:
  - Surface 创建失败/无消费者 → 重试一次；仍失败则显示错误态，回退 Engine A；不允许空 Surface 继续解码。
  - `SetSurface` 返回 `AV_ERR_INVALID_STATE` → 先 `Stop`，重建 decoder；`AV_ERR_UNSUPPORT` → 该解码器不支持 Surface，改 buffer 模式+GLES（仅 SDR，P2）或回退 A。
  - Surface 丢失/旋转/折叠 → K-13 流程；旧 generation 的输出直接丢弃。
  - 解码输出格式不受显示支持 → 降低分辨率/回退软解/回退 A，并记录诊断。
- **性能预算**（目标值，D 未验收）:
  - 1080p30 SDR：渲染提交 CPU <5%（不含解码），零 CPU 拷贝；掉帧 <0.2%/10min。
  - 4K60 SDR HEVC：Surface 队列 6–8；内存增加 ≤8 × 12.4MB（P010）≈100MB；掉帧 <0.5%；无 `glReadPixels`/`memcpy` 热路径。
  - 首帧引用 `PB-OPEN-06`（4K 本地 500/800/1500ms）与 `PB-OPEN-07`（HTTP 4K 1.5/2.5/4s）；seek 后首帧引用 `PB-SEEK-05`（4K 关键帧 200/400/800ms、精确 400/700/1200ms）。
  - 测量：DevEco Profiler（CPU/GPU/内存）、hitrace、`hidumper`、Surface 时间戳日志；真机功率计。
- **测试与验收**:
  - E（M2 功能）：模拟器 1080p30 H.264 MP4 经 Engine B 测试通道；验证 SetSurface/输出/停止/重建、错误路径、旋转、无消费者；不验 4K/硬解性能。
  - D：真机 AVI/WMV/RMVB/FLV/ASF/VOB × 1080p/4K；硬解/软解；Surface 重建（后台→前台、折叠、旋转、多窗口）；30min soak；4K60 内存/掉帧；外接显示。
  - 通过阈值：无崩溃/黑屏；Surface 重建后 ≤2 帧恢复；4K60 掉帧 <0.5%；内存不持续增长。
- **风险 / Spike**:
  - R-30-1：不同厂商解码器对 Surface 格式/几何要求不同；需真机矩阵。
  - R-30-2：`SetSurface` executing 态切换在部分解码器上会重配管线，可能黑 1–3 帧；Spike 验证。
  - R-30-3：零拷贝不等于零 GPU 合成；HDR/DRM 路径不可用本方案。
  - R-30-4：`SET_USAGE` 清 CPU 访问后截图/读回失败，必须与 P-14 的截图路径隔离。

---

### K-31 RenderOutputBufferAtTime 帧调度

- **优先级 / 里程碑**: P1 · M2
- **验收等级**: D
- **用户行为**: Native 引擎播放 23.976/24/25/30/50/60fps 内容时，帧间隔稳定；暂停停住；seek 后不出现旧帧/连发；倍速下不堆积；直播延迟有界。
- **实现方案**:
  - 每个解码输出帧计算目标 `targetNs`（见 1.2），然后：
    - `nowNs - 40ms > targetNs`：迟到 → 丢帧（先丢非关键帧；连续丢帧时记录）。
    - `targetNs > nowNs + 100ms`：过早 → 不调用 render，帧留在小队列（≤3），下个 VSync/定时器再试；**不要**把远期时间戳交给 Surface（会被忽略并立即上屏）。
    - 其余：`OH_VideoDecoder_RenderOutputBufferAtTime(codec, index, targetNs)`。
  - 音频主时钟：`OH_AudioRenderer_GetAudioTimestampInfo`（@15）→ 1.2 公式；无音频/音频失败：steady clock 锚点 `anchorWallNs/anchorPtsUs`，`targetNs = anchorWallNs + (ptsUs - anchorPtsUs) * 1000 / rate`。
  - 直播：`targetNs = nowNs`，队列 ≤2；落后超过 1 个 GOP 时请求 demux 追到最新关键帧。
  - 暂停：停止 render 循环，保留最后已上屏帧；恢复时重置锚点，不补帧。
  - 可选：`OH_NativeWindow_SetBufferHold(window)`（@12）在检测到周期性长帧（jank）时启用“单帧预缓存”，用 1 个 VSync 延迟吸收抖动；直播/低延迟/游戏模式禁用；启用前后对比 `RenderOutputBufferAtTime` 迟到率，收益不明确则关闭。
  - 回调线程：`OH_AVCodecCallback.onNewOutputBuffer` 只入队；专用 scheduler 线程按 VSync/定时器出队；避免在回调里 sleep。
  - 伪代码：
    ```
    onOutput(index, ptsUs):
        q.push({index, ptsUs})
    schedulerTick(now):
        while q.head and isLate(q.head, now): drop(q.pop())
        if q.head and shouldRender(q.head, now):
            frame = q.pop()
            RenderOutputBufferAtTime(codec, frame.index, target(frame))
    ```
- **HarmonyOS API**:
  - `OH_VideoDecoder_RenderOutputBufferAtTime(codec, index, renderTimestampNs)` @12；`renderTimestampNs > 0`，要求 `steady_clock`；返回 `AV_ERR_OK`/`AV_ERR_INVALID_VAL` 3/`AV_ERR_INVALID_STATE` 8/`AV_ERR_OPERATE_NOT_PERMIT` 2/`AV_ERR_NO_MEMORY` 1/`AV_ERR_UNKNOWN` 6。
  - `OH_VideoDecoder_RenderOutputBuffer` @11、`OH_VideoDecoder_FreeOutputBuffer` @11、`OH_VideoDecoder_Flush` @9（seek 时使用）。
  - `OH_VideoDecoder_QueryOutputBuffer/GetOutputBuffer` @20（同步模式可选；异步模式不要混用）。
  - `OH_NativeWindow_SetBufferHold` @12（可选帧平滑）；`OH_NativeWindow_GetLastFlushedBufferV2` @12（诊断，不用于清屏）。
  - 权限：无；syscap `SystemCapability.Multimedia.Media.VideoDecoder`。
- **最佳实践**:
  - 官方明确：要让系统按刷新率丢帧，必须使用 `RenderOutputBufferAtTime`；否则应用自行管理丢帧。
  - 时间戳必须“接近当前系统时间”；偏差过大 Surface 会尽快上屏且不丢帧，反而造成 A/V 漂移。
  - 同一 VSync 多个 buffer 只有最后一个上屏，前面被丢弃；因此队列不要在同一 tick 连续 render 多帧。
  - buffer 按序处理，seek/停止时必须 `Flush` 打断，否则旧 buffer 会阻塞新画面。
  - 官方 AV Synchronization 最佳实践：音频为主时钟；>40ms 迟到丢帧；早于音频渐进等待；音频未启动时先直出（见来源）。
- **最新特性**:
  - API 20 同步模式查询输出 buffer，便于自建拉取式调度；与异步回调二选一。
  - API 22 `OH_NativeImage_AcquireLatestNativeWindowBuffer` 可在 GLES 消费端丢旧帧；直接 Surface 路径不适用。
  - API 23 `AVPlayer.getCurrentPresentationTimestamp` 可用于 Engine A 的对照测量（stagemodelonly）。
  - API 26 系统级 `LIP_ASYNC_COUNT/TOTAL_LIP_ASYNC_TIME` 可作为真机音画同步的客观指标（AVPlayer 路径）。
- **动效 / 视觉 / 触觉**: N/A（无 UI）。暂停/恢复的画面切换由 06/90 的 OSD 动效承担；本域目标黑帧 ≤1 帧，D 未验收，不承诺“无黑帧”。
- **失败 / 降级**:
  - `RenderOutputBufferAtTime` 返回 `INVALID_VAL`（index 失效）→ 丢弃该帧，不解码阻塞；连续 3 次则 `Flush` 重建调度器。
  - 时间戳容差未知导致“提前上屏”→ 检测实际上屏与目标的偏差（`OH_NativeImage_GetTimestamp` 只是帧到达时间，不等于上屏时间；最终以高帧率相机为准）；连续 5 帧超阈值则切换“立即上屏+应用丢帧”模式。
  - 音频时钟非法（`AUDIOSTREAM_ERROR_ILLEGAL_STATE`）→ 等 200ms，仍无则 steady clock，标记 degraded。
  - 解码输出积压 → 限制队列 3，超过丢最旧非关键帧；关键帧不丢，宁可延迟。
- **性能预算**（目标值，D 未验收）:
  - 调度抖动 p99 <2ms；4K60 迟到帧 <0.5%；1h 播放队列深度 ≤3；scheduler CPU <3%。
  - seek 后首帧引用 `PB-SEEK-05`；暂停/恢复无重复帧；倍速切换 ≤200ms 重锁（诊断目标，最终以 92 为准）。
  - `SetBufferHold` 若启用，额外延迟固定 1 VSync（60Hz 约 16.7ms），必须计入延迟预算。
- **测试与验收**:
  - E：1080p30 H.264（含无音频、纯视频、24fps 人造时间戳）；暂停/恢复/seek/0.5x/2x；日志核对 drop/wait/render 计数；不验硬解。
  - D：高帧率相机（240fps）拍 24p 在 60/120Hz 的 3:2 cadence；4K60 10min 掉帧；蓝牙/有线音频；直播 HLS；30min soak；Surface 重建。
  - 通过：无连续重复帧；3:2 cadence 可测；4K60 掉帧 <0.5%；A/V 漂移 p95 <40ms（K-33）。
- **风险 / Spike**:
  - R-31-1（P0）：`steady_clock` 与 `CLOCK_MONOTONIC` 是否同一时基；时间戳容差窗口未知。Spike：打印 now/ts，二分测试容差。
  - R-31-2（P1）：`SetBufferHold` 的收益/延迟代价；官方语义为单帧预缓存，不是冻结/清屏。
  - R-31-3（P1）：不同厂商 Surface 对远期时间戳的处理差异。
  - R-31-4（P1）：Flush 与 render 并发导致 index 失效；需 generation + 锁。

---

### K-32 VSync/DisplaySoloist/VRR/24p cadence

- **优先级 / 里程碑**: P1 · M2
- **验收等级**: D
- **用户行为**: 24p 电影在 60Hz 屏上呈 3:2 cadence（允许固有 judder，不出现随机卡顿）；高刷设备播放 30/60fps 更顺滑；静止/暂停时刷新率下降省电；UI 动画不把视频刷新率拖到不匹配档位。
- **实现方案**:
  - **Engine A 不使用 DisplaySoloist/NativeVSync 驱动视频**；由 AVPlayer/显示框架决定。应用只查询 `display.refreshRate`/`supportedRefreshRates`/`hdrFormats` 做能力提示。
  - **Engine B/C 直接 Surface 路径**：帧调度以 K-31 的 `RenderOutputBufferAtTime` 为准，VSync 只作为 scheduler tick 来源：
    - `OH_NativeVSync_Create(name, len)` @9 → `OH_NativeVSync_RequestFrame(cb)` @9 每次请求下一帧；`GetPeriod` @10 获取周期；`Create_ForAssociatedWindow(windowID, ...)` @14 绑定窗口；`DVSyncSwitch` @14 用于自绘 UI 的按需刷新；`SetExpectedFrameRateRange` @20 请求 min/max/expected。
    - `OH_DisplaySoloist_Create(useExclusiveThread)` @12 → `Start(cb)` → `SetExpectedFrameRateRange` @12 → `Stop`/`Destroy`；回调给 `timestamp/targetTimestamp`；syscap `SystemCapability.Graphic.Graphic2D.HyperGraphicManager`，部分设备可能缺少该 syscap；C API 失败返回空指针/-1，**没有 801 业务错误码**。
  - **GLES 后处理路径**（K-35）：用 DisplaySoloist 或 NativeVSync 驱动 GL 渲染循环；有新解码帧才 `UpdateSurfaceImage`，无新帧则复用上一纹理（不重复解码）。
  - **视频 VRR**：解码器配置 `OH_MD_KEY_VIDEO_DECODER_OUTPUT_ENABLE_VRR=1` @15，并保证 `OH_MD_KEY_FRAME_RATE` @9 正确；官方约束：仅硬解直出、全屏、无弹幕/频繁 UI 覆盖时有效；≤30fps 源建议 30Hz；刷新率低于帧率会丢帧；平台不支持时无操作。
  - **24p cadence**：
    - 设备支持 24/48/120Hz：向系统请求 24（或 120，5:5）并验证实际刷新；不保证。
    - 仅 60Hz：按媒体时间戳排程，帧间隔自然呈 33/50ms（3:2）；不要按“每 2 帧丢 1 帧”粗暴处理。
    - 25p→50/100Hz；30p→60/120Hz；50p→50/100Hz；60p→60/120Hz；避免 24p 落在 50Hz（2:2:2:2:... 不规则）。
  - 期望帧率范围：视频播放时 `min=max=sourceFps`（或 2×），暂停时降到 1/30；OSD 动画期间允许系统升到 60/120；不要每秒多次改范围。
- **HarmonyOS API**:
  - `native_vsync/native_vsync.h`（ArkGraphics2D，`libnative_vsync.so`，syscap `SystemCapability.Graphic.Graphic2D.NativeVsync`）：`OH_NativeVSync_Create` @9、`Destroy` @9、`RequestFrame` @9、`RequestFrameWithMultiCallback` @12、`GetPeriod` @10、`Create_ForAssociatedWindow` @14、`DVSyncSwitch` @14、`SetExpectedFrameRateRange` @20。
  - `native_display_soloist/native_display_soloist.h`（ArkGraphics2D，`libnative_display_soloist.so`，syscap `SystemCapability.Graphic.Graphic2D.HyperGraphicManager`）：`OH_DisplaySoloist_Create/Start/Stop/Destroy/SetExpectedFrameRateRange` @12；`DisplaySoloist_ExpectedRateRange` 0–120。
  - `@ohos.display.d.ts`：`getDefaultDisplaySync()` @7；`refreshRate` @7；`supportedRefreshRates` @20（`SystemCapability.Window.SessionManager`）；`hdrFormats`/`colorSpaces` @11；错误码 801/1400001/1400003。
  - `@ohos.graphics.displaySync.d.ts`（ArkTS，syscap `SystemCapability.ArkUI.ArkUI.Full`）：`create()` @11、`setExpectedFrameRateRange` @11、`on('frame')` @11、`start/stop` @11；用于 UI/预览，不驱动 AVPlayer。
  - `OH_MD_KEY_VIDEO_DECODER_OUTPUT_ENABLE_VRR` @15、`OH_MD_KEY_FRAME_RATE` @9（`native_avcodec_base.h`）。
  - 权限：无。设备限制：VRR/高刷/LTPO 依设备；模拟器不可验。
- **最佳实践**:
  - 官方 Video Variable Frame Rate 指南：仅硬解直出、全屏、`OH_MD_KEY_FRAME_RATE` 正确时使用；≤30fps 建议 30Hz；刷新率低于帧率会丢帧。
  - DisplaySoloist 是“期望范围提示”，不是硬性 24fps；系统可拒绝/调整。
  - VSync 回调线程不要阻塞；`useExclusiveThread=true` 适合重负载 GL 循环，但线程数受控。
  - 避免刷新率振荡：范围变化加 1–2s 去抖；暂停/恢复/seek 不立即改范围。
- **最新特性**:
  - API 20：`OH_NativeVSync_SetExpectedFrameRateRange` + `supportedRefreshRates`，可按设备枚举档位。
  - API 15：视频 VRR，官方建议 ≤30fps→30Hz，不提供真正 24Hz 保证。
  - HarmonyOS 7/LTPO：社区文章称按场景（视频 24fps）动态档位，属社区解读，**待官方 release note 验证**；不写入承诺。
  - API 22+ 的高刷/HDR 外接显示变化，需重新查询 display。
- **动效 / 视觉 / 触觉**: N/A（本域无 UI）；OSD/加载动画可能抬高刷新率，属于 90/91 的性能预算；本域要求 OSD 不改变视频时间戳/不触发重排。
- **失败 / 降级**:
  - DisplaySoloist 创建失败（空指针/无 syscap）→ 改用 NativeVSync；仍失败 → 定时器线程（精度较低）。
  - VRR 配置无效果 → 不报错，按固定刷新 + K-31 排程；记录“VRR 不可用”。
  - 24Hz 不可用 → 60Hz 3:2，UI 提示“设备不支持 24Hz，存在 3:2 抖动”（仅诊断，不弹窗）。
  - 高刷被系统降档 → 以实际 `refreshRate` 重新计算 cadence，不强行请求。
  - 多窗口/画中画/外接显示 → 重新查询 display，必要时暂停 VRR。
- **性能预算**（目标值，D 未验收）:
  - 刷新率切换 ≤0.5 次/s；cadence 误差 ≤1 VSync；24p 60Hz 的 3:2 模式可被 240fps 相机稳定复现。
  - VRR 省电 10–30%（目标，待功率计）；切换不引起可见闪烁；UI 覆盖时允许升至 60/120，不因此丢视频帧。
- **测试与验收**:
  - E：只能验 API 存在性/降级路径/时间戳日志；模拟器不可验 VRR/高刷。
  - D：60/90/120Hz 手机、LTPO 平板/折叠、2in1；24/25/30/50/60p 片源；全屏/多窗口/PiP；外接 HDMI；240fps 相机 + 功率计；30min。
  - 通过：24p 3:2 可测；无随机卡顿；暂停后刷新率下降且恢复正常；功耗优于固定 60Hz（目标）。
- **风险 / Spike**:
  - R-32-1（P1）：设备是否支持 24/48Hz、系统是否接受提示；Spike 枚举 `supportedRefreshRates` + 实测。
  - R-32-2（P1）：视频 VRR 在 24p 上落到 30Hz 仍存在 3:2 judder，不能宣称“24p 无抖动”。
  - R-32-3（P2）：DisplaySoloist 独占线程与解码线程的 CPU 竞争。
  - R-32-4（P2）：多窗口/弹幕使 VRR 失效；产品文案不得承诺省电。

---

### K-33 A/V 同步漂移与音频时钟对齐

- **优先级 / 里程碑**: P0 · M1-C/M1.5
- **验收等级**: E（Engine A 状态机/观测）+ D（Native 音频时钟、蓝牙延迟、真机听感）
- **用户行为**: 起播对白与口型一致；2h 播放不漂移；暂停/恢复不跳帧；seek 后快速重新对齐；0.5x/2x/4x 不变调、不脱同步；拔耳机/蓝牙切换后自动恢复；缓冲后不“追帧”造成快进感；直播延迟有界。
- **实现方案**:
  - **Engine A（AVPlayer）**：同步由媒体框架内部完成，应用**不做**逐帧调度的“纠正”，只做：
    - 观测：`currentTime` @9（ms，live 返回 -1）、`getPlaybackPosition()` @18（ms）、`getCurrentPresentationTimestamp()` @23（µs，stagemodelonly）、`on('bufferingUpdate')` @8、`on('startRenderFrame')` @9、`on('audioInterrupt')` @9、`on('speedDone')`/`on('playbackRateDone')`、`getPlaybackStatisticMetrics()` @23。
    - 策略：`PlaybackStrategy.preferredHdr` @12、`showFirstFrameOnPrepare` @17、`setPlaybackRate` @20（0.125–8.0；API24 及以下 0.125–4.0）或 `setSpeed` @9（0.75/1/1.25/1.75/2 预设）。
    - 诊断：`PlaybackMetricsKey.STALLING_COUNT/TOTAL_STALLING_TIME` @23、`LIP_ASYNC_COUNT/TOTAL_LIP_ASYNC_TIME` @26（系统级音画异步统计）。
  - **Engine B/C（OHAudio + OHCodec）**：应用实现 `PlaybackClock` 状态机（下表），音频为主时钟；视频帧按 K-31 排程。
  - 音频时钟：
    - `OH_AudioRenderer_GetAudioTimestampInfo(renderer, &framePos, &tsNs)` @15：`framePos` 为已提交硬件的帧位置，`tsNs` 为 `CLOCK_MONOTONIC` ns；**flush 后 position 重置；路由变化可能重置但 timestamp 单调递增**；倍速时 position 增速随倍速变化。
    - `OH_AudioRenderer_GetLatency(renderer, type, &ms)` @23：`AUDIOSTREAM_LATENCY_TYPE_ALL/SOFTWARE/HARDWARE`；官方明确只建议起始/路由变化时查询，不要高频调用（可能被路由切换阻塞）。
    - `OH_AudioRenderer_GetTimestamp(renderer, CLOCK_MONOTONIC, ...)` @10：不推荐，**不适配倍速**；仅作 @15 不可用时的回退。
    - `OH_AudioRenderer_SetSpeed` @11（0.25–4.0）、`GetSpeed` @11；`Flush` @10；`Start/Pause/Stop/Release` @10。
  - 状态机：
    | 状态 | 进入条件 | 主时钟 | 视频策略 | 退出 |
    |---|---|---|---|---|
    | IDLE | 未起播/停止 | 无 | 不渲染 | `Start` |
    | PRIME | 音频已 Start，等待时间戳稳定 | 采样中 | 前 200ms 可直出首帧，不做纠正 | 连续 2 次 position 递增 → LOCKED_AUDIO；200ms 超时 → LOCKED_STEADY |
    | LOCKED_AUDIO | 音频有效 | AudioClock | 按 K-31 公式；>40ms 丢、>100ms 等 | 暂停/seek/缓冲/路由/倍速/音频失败 |
    | LOCKED_STEADY | 无音轨/音频失败（用户静音仍以音频时钟为主） | steady clock 锚点 | 按锚点排程；倍速改变时重置锚点 | 音频恢复 → PRIME |
    | FREERUN_LIVE | 直播 | wall/steady，目标延迟 1–3s | 立即上屏，队列 ≤2，落后 GOP 追关键帧 | 暂停 → REBUFFER；退出直播 |
    | REBUFFER | `BUFFERING_START`/解码欠载 | 冻结上次媒体时间 | 保留最后帧，不推进时钟；不补帧 | END/数据恢复 → PRIME |
    | SEEKING | seek 请求 | 冻结 | generation++；Flush；blackout；只渲染新 generation | seekDone/首帧 → PRIME |
    | ROUTE_CHANGE | `deviceChange`/`audioInterrupt` | 冻结 | 暂停音频，等待新路由稳定 | 稳定 2 样本 → PRIME |
    | SPEED_CHANGE | 倍速请求 | 冻结/重锚 | 先设音频 speed，再设视频 rate；不 seek | speedDone → PRIME |
    | PAUSED | 用户暂停/焦点丢失 | 冻结 | 停渲染，保留帧 | 恢复 → PRIME（重置锚点） |
  - 重锁规则：任何状态切换后，**必须重新采样音频时间戳**，不得沿用旧 `tsNs` 外推；seek 后 position 可能重置，以“新位置 + 首帧 PTS”建立新锚点，保持媒体时间连续。
  - 漂移阈值（视频帧 PTS 与主时钟）：
    - `|diff| ≤ 20ms`：正常渲染。
    - `20 < diff ≤ 40ms`：软校正（调整目标渲染时刻，不丢帧）。
    - `diff > 40ms` 且视频迟到：丢帧（官方示例阈值 40ms）。
    - `diff < -40ms`（视频过早）：等待/延后，不重复上屏。
    - `|diff| > 200ms`：判定失锁 → `Flush` + 视频重锚（不 seek 音频），记录事件；若持续 >1s，回退 Engine A 或提示。
    - 每分钟检查漂移斜率；单调增大 → 时钟斜率/倍速不一致 → 重锚并上报诊断。
  - 音频失败/无音频：
    - 音轨缺失或 `audioRenderer` 初始化失败 → LOCKED_STEADY；视频按 steady 排程；UI 标记“无音频/音频不可用”。
    - 音频中途失败 → 尝试重建 OHAudio 一次；失败则 LOCKED_STEADY，保留视频；不静默卡死。
    - 用户静音：仍以音频时钟为主（音频管线在跑）；若系统 suspend 音频，退 steady。
  - 倍速：音频用 `OH_AudioRenderer_SetSpeed`（0.25–4.0），视频用同一 rate 计算目标；不要用丢帧实现倍速；音调由 A-02/P-04 处理；倍速下音频时间戳已适配（官方 @15 说明）。
  - 路由：`audioRoutingManager.on('deviceChange')`（具体重载/@since 以 04 与 A-05 为准）+ `on('audioInterrupt')`；暂停 → 等待 100ms/2 个有效时间戳 → 重锁；蓝牙延迟用 A-08 校准偏移（作用在目标渲染时刻，不改变媒体时间轴）。
  - 直播：不暂停音频队列；以“最新可解码帧”为目标，允许丢帧；seek 只到 live edge；延迟目标 1–3s（可配）；不承诺逐帧同步。
- **HarmonyOS API**:
  - `ohaudio/native_audiorenderer.h`（AudioKit，`libohaudio.so`，syscap `SystemCapability.Multimedia.Audio.Core`）：上述 timestamp/latency/speed/flush，均无权限。
  - `@ohos.multimedia.audio.d.ts`：`AudioRoutingManager.on('deviceChange')`、`AudioRenderer.on('audioInterrupt')`（@9 起；详见 04）。
  - `@ohos.multimedia.media.d.ts`：AVPlayer 观测/策略 API（@9/@12/@18/@20/@23/@26）。
  - 错误码：`AUDIOSTREAM_ERROR_INVALID_PARAM` 1、`ILLEGAL_STATE` 2、`SYSTEM` 3、`UNSUPPORTED_FORMAT` 4、`UNSUPPORTED_ABILITY` 6800104、`SERVICE_DIED` 6800302；AVPlayer 5400102/5400103/5400104/5400105/5400106/5400107；OHAudio 返回值非 0 即失败。
  - 设备限制：蓝牙/LE Audio 延迟显著且路由相关；模拟器音频时钟不可代表真机。
- **最佳实践**:
  - 官方《Implementing AV Synchronization》：音频为主；每帧比较 `videoPTS - audioPosition`；>40ms 丢、40ms 内直出、过早渐进等待；音频未启动先直出。示例 `AudioToVideoSync` 使用 40ms 阈值。
  - 每 100–200ms 采样一次音频时间戳即可；用中位数/一阶滤波去抖；不要每帧调用 `GetLatency`。
  - 所有时间用 int64 ns/µs，避免 double 累积误差；换算统一在 clock 模块。
  - 暂停/恢复、seek、倍速、路由变化必须**清空外推缓存**并重新 PRIME。
- **最新特性**:
  - API 15 `GetAudioTimestampInfo` 适配倍速，是 Native 同步的推荐 API。
  - API 20/23 `GetLatency`（ALL/SOFTWARE/HARDWARE）提供路由延迟参考；仍以 timestamp 为主。
  - API 23/26 AVPlayer 统计指标（stalling、lip async）可用于 Engine A 验收和诊断面板。
  - API 26 `getCurrentPresentationTimestamp`/`LIP_ASYNC_*` 需 target 26 且 stagemodelonly 门控；API20 设备缺失时降级到 `getPlaybackPosition`。
- **动效 / 视觉 / 触觉**: N/A（无 UI）。音画修正不得用动画掩盖；缓冲/重锁只显示 OSD 状态（06/90）。
- **失败 / 降级**:
  - 音频初始化失败 → 视频-only steady，提示“音频不可用”，保留切轨/重试。
  - 时间戳读取 `ILLEGAL_STATE` → 100ms 重试 3 次，仍失败退 steady。
  - 路由切换 position 重置 → 保持媒体时间连续，避免画面跳回；必要时暂停 100ms。
  - seek 后音频未就绪 → 视频等 PRIME，最多 300ms，超时先直出首帧再锁。
  - 直播时间戳跳变 → 以最新时间戳重锚，不追旧帧；允许一次黑场。
  - 蓝牙延迟 >200ms → 提示 A-08 校准；校准偏移只作用于视频目标，不改变时钟。
- **性能预算**（目标值，D 未验收）:
  - 稳态 A/V 漂移 p95 <40ms、max <80ms；2h 无单调漂移；seek 重锁 <300ms；路由重锁 <500ms；倍速重锁 <200ms。
  - 音频时间戳采样 5–10Hz，CPU <0.5%；无忙等；缓冲恢复不产生 >2 帧追帧。
- **测试与验收**:
  - E：模拟器 1080p30 H.264+AAC；暂停/恢复 100 次；seek 50 次；0.25/0.5/1/2/4x；无音轨视频；音频轨禁用；24fps；2h soak 记录漂移；`bufferingUpdate` 注入；Engine A 观测 + Engine B 功能路径。
  - D：真机扬声器/有线/蓝牙 A2DP/LE Audio；拔插耳机；来电中断；直播 HLS；4K60；高帧率相机拍口型；音频回环测延迟；2h；`LIP_ASYNC_*` 对照。
  - 通过：p95 <40ms；无累计漂移；seek/路由后 ≤500ms 恢复；无重复/跳帧；直播延迟 1–3s 且不无限增长。
- **风险 / Spike**:
  - R-33-1（P0）：`tsNs` 时基/单位与 `steady_clock` 一致性；路由变化 position 重置的具体行为。Spike 打印时间戳序列。
  - R-33-2（P0）：AVPlayer 内部同步不可控，`currentTime` 粒度 ms，无法用于逐帧诊断；依赖 @23/@26 指标，低版本只能高速相机。
  - R-33-3（P1）：蓝牙/LE Audio 延迟与 A-08 校准精度；±20ms 感知阈值。
  - R-33-4（P1）：倍速下音频 timestamp 与视频 PTS 的斜率一致性；4x 时丢帧策略。
  - R-33-5（P1）：seek 后 AVPlayer 残帧/旧帧；与 R-02 协同。

---

### K-34 HDR 元数据/CSC/tone mapping

- **优先级 / 里程碑**: P1 · M2
- **验收等级**: C（能力依赖；真机 D 未验收）
- **用户行为**: HDR10/HLG 片源在 HDR 屏显示正确亮度/色彩；SDR 屏不出现严重过曝/灰暗；HDR Vivid 仅在支持设备显示“Vivid”标识；不支持时明确降级为 SDR，不虚假宣传；外接/折叠切换后重新判定。
- **实现方案**:
  - **Engine A 为唯一 HDR 路径**：AVPlayer 负责解析、解码、CSC、静态/动态元数据、tone mapping；应用只做：
    - 能力探测：`display.getDefaultDisplaySync().hdrFormats` @11（`VIDEO_HLG`/`VIDEO_HDR10`/`VIDEO_HDR_VIVID`；`@ohos.graphics.hdrCapability.HDRFormat`）、`colorSpaces` @11。
    - 选流：`PlaybackStrategy.preferredHdr=true` @12（HLS/DASH 有 HDR 流时优先）；SDR 屏建议 false。
    - 窗口色彩：`window.setWindowColorSpace(colorSpace)` @9 仅支持 SDR 色域（SRGB/DISPLAY_P3/BT709 等，枚举见 `@ohos.graphics.colorSpaceManager.ColorSpace`）；HDR 由系统合成器/显示链路处理，不要试图用该 API 打开 HDR。
    - 亮度参考：`display.getBrightnessInfo(displayId)` @22（`sdrNits`、`currentHeadroom`、`maxHeadroom`）；仅用于诊断/未来 tone mapping，不自动改系统亮度。
  - **HDR Vivid**：`OH_MD_KEY_VIDEO_IS_HDR_VIVID` @11 仅用于 Native 探测；按架构基线强制 AVPlayer，Native 引擎不承诺 Vivid。设备/显示链路不满足时显示 SDR 并提示。
  - **HDR10/HLG**：Engine A 原生；Engine B/C 本阶段只做 SDR。若 Native 必须播放 HDR Vivid 源，可尝试解码器 CSC：
    - `OH_MD_KEY_VIDEO_DECODER_OUTPUT_COLOR_SPACE = OH_COLORSPACE_BT709_LIMIT` @12，仅支持该值；在 `Configure` 设置、Surface 模式、`Prepare` 前置；解码器支持时把 HDR Vivid 转 BT.709 SDR；不支持返回 `AV_ERR_VIDEO_UNSUPPORTED_COLOR_SPACE_CONVERSION` 301（Configure 时或 OnError 异步上报）；输入非 HDR Vivid 也可能报 301。
    - 这是**best-effort CSC**，不承诺画质等同系统 tone mapping；默认仍强制 AVPlayer，本项只作研究 fallback，不进入 M2 承诺；失败则拒绝 HDR 源或回退 A。
  - **Native direct surface 元数据（仅 SDR 阶段不启用）**：若未来开放 HDR Native，需在每帧 flush 前设置：
    - `OH_NativeWindow_SetColorSpace(window, OH_COLORSPACE_BT2020_HLG_LIMIT / BT2020_PQ_LIMIT)` @12；
    - `OH_NativeWindow_SetMetadataValue(window, OH_HDR_METADATA_TYPE, sizeof(OH_NativeBuffer_MetadataType), ...)` @12；
    - `OH_HDR_STATIC_METADATA` 传 `OH_NativeBuffer_StaticMetadata{SMPTE2086, CTA861}` @12；`OH_HDR_DYNAMIC_METADATA` 传 SEI @12。
    - 该路径未验收，且与“Native 仅 SDR”基线冲突，M2 不实现。
  - **HDR10+ / Dolby Vision**：不做全 Profile；仅当 AVPlayer/设备明确支持时透传；HDR10+ 动态元数据 Native 不可控，标“待验证”；产品文案不得写“支持 Dolby Vision”。
  - **CSC 矩阵**：SDR 路径由解码器/显示合成器按 `OH_MD_KEY_COLOR_PRIMARIES`/`TRANSFER_CHARACTERISTICS`/`MATRIX_COEFFICIENTS` @10 处理；GLES 只取 `OH_NativeImage_GetColorSpace` @22 做诊断，不手写 HDR CSC。
  - **tone mapping**：M1/M2 不做应用侧 HDR→SDR tone mapping shader；SDR 屏优先选 SDR 流；只有 HDR 源时由系统处理，应用只验证不崩溃/不严重失真。未来若做，输入 `BrightnessInfo` + 静态元数据，输出 SDR，预算另立。
- **HarmonyOS API**:
  - `@ohos.display.d.ts`：`hdrFormats`/`colorSpaces` @11、`getBrightnessInfo` @22、`on('brightnessInfoChange')` @22、`supportedRefreshRates` @20；错误码 801/1400003/1400004。
  - `@ohos.window.d.ts`：`setWindowColorSpace` @9（SDR 色域）；`@ohos.graphics.colorSpaceManager`：`ColorSpace` 枚举（UNKNOWN/ADOBE_RGB/DCI_P3/DISPLAY_P3/SRGB/BT709）。
  - `@ohos.multimedia.media.d.ts`：`PlaybackStrategy.preferredHdr` @12、`setPlaybackStrategy` @12、`setMediaSource(src, strategy)` @12。
  - `native_buffer/buffer_common.h`：`OH_NativeBuffer_ColorSpace` @12（BT2020_HLG/PQ、BT2020_LOG @26）、`OH_NativeBuffer_MetadataType` @12（HLG/HDR10/VIVID）、`OH_NativeBuffer_StaticMetadata` @12。
  - `native_window/external_window.h`：`SetColorSpace` @12、`SetMetadataValue` @12。
  - `native_avcodec_base.h`：`OH_MD_KEY_VIDEO_DECODER_OUTPUT_COLOR_SPACE` @12、`OH_MD_KEY_VIDEO_IS_HDR_VIVID` @11、`OH_MD_KEY_COLOR_PRIMARIES/TRANSFER_CHARACTERISTICS/MATRIX_COEFFICIENTS` @10。
  - 权限：无。设备限制：HDR 需屏幕+解码器+系统链路全部支持；模拟器 SDR。
- **最佳实践**:
  - 官方《HDR Vivid Video Playback and Recording》：AVPlayer 负责解析/解码/色彩空间/动态元数据；播放前判断 HDR 类型；HDR 亮度调整有专门说明。
  - 不要重复 tone mapping（系统已做再叠一层会灰暗）；不要在 SDR 屏强行输出 PQ 信号。
  - HDR 内容全屏时关闭/降低高亮 UI 覆盖，避免系统合成器为 UI 做额外 tone mapping。
  - HDR/DRM 截图受保护，P-14 必须走受支持路径并处理失败。
- **最新特性**:
  - API 22：`getBrightnessInfo` 提供 SDR nits/headroom，可用于诊断 HDR 是否真正生效；`OH_NativeImage_GetColorSpace` 可查消费端色彩。
  - API 26：`OH_COLORSPACE_BT2020_LOG_FULL/LIMIT`（HDR Vivid log 传输，待验证）；AVPlayer 统计指标增强。
  - HarmonyOS 7 的 HDR 原生管线/自动 tone mapping 属社区推测（CSDN/资讯），未获官方 API 证据，标“待验证”，不作承诺。
- **动效 / 视觉 / 触觉**: N/A（无 UI 动画）；HDR/SDR 切换必须硬切/1 帧 blackout，禁止亮度渐变动画（避免亮度泵）；视觉层由 91 负责。
- **失败 / 降级**:
  - 显示不支持 HDR → 选 SDR 流/由系统 tone map；提示“当前屏幕不支持 HDR”。
  - HDR Vivid 设备不支持 → AVPlayer 可能仍解码但输出 SDR；以实际显示效果为准，标记能力未验证。
  - CSC 返回 301 → 回退 A 或拒绝 Native HDR；不得无限重试。
  - 外接显示/折叠/多窗口改变 `hdrFormats` → 重新探测；必要时暂停/重建 Surface。
  - DRM+HDR → 只走 A；Native 直接拒绝。
- **性能预算**（目标值，D 未验收）:
  - 4K60 HDR10 (P010)：带宽约 12.4MB/帧 ×60≈750MB/s；掉帧 <1%；内存 <700MB；GPU/显示功耗 +10–20%（目标）。
  - HDR 元数据设置每帧 ≤0.2ms；不得每帧查询 display/brightness。
  - 应用侧 tone mapping（如未来）1080p ≤2ms、4K ≤6ms；M2 不做。
- **测试与验收**:
  - E：模拟器 SDR；验证 HDR 探测为空、SDR 降级、错误路径、UI 标识。
  - D：HDR10/HLG/HDR Vivid 片源 × SDR/HDR 手机/平板/折叠/2in1；外接 HDMI HDR/非 HDR；4K60；10bit；亮度/色彩测试图；与参考机对比；`getBrightnessInfo` 记录。
  - 通过：无过曝/黑位丢失/偏色；HDR 标识与实际链路一致；SDR 屏可正常观看；4K60 掉帧 <1%。
- **风险 / Spike**:
  - R-34-1（P0）：SDR 屏播放 HDR 的 tone mapping 质量无保证；不能承诺“自动完美映射”。
  - R-34-2（P1）：`hdrFormats` 存在不等于应用可输出 HDR；需真机逐机型验证。
  - R-34-3（P1）：HDR Vivid 认证/专利/设备白名单；个人使用不宣传。
  - R-34-4（P1）：HDR10+ / DV 边界不清，默认拒绝/透传，不做全 Profile。
  - R-34-5（P1）：Native 窗口 HDR 元数据 API 可能 no-op；Spike 用测试图验证。

---

### K-35 GLES/NativeImage 后处理

- **优先级 / 里程碑**: P2 · M3
- **验收等级**: D
- **用户行为**: 可选“锐化/色彩/360 视角”等后处理，默认关闭；开启/关闭无花屏/黑屏；不适用于 HDR/DRM；性能不足自动关闭并提示。
- **实现方案**:
  - 仅 Engine B/C、SDR、非 DRM、非 HDR。
  - 方案 1（推荐）：解码器 Surface 输出到 `OH_NativeImage` 的 NativeWindow；`OH_NativeImage_Create(textureId, GL_TEXTURE_EXTERNAL_OES)` @9 → `AcquireNativeWindow` @9 → `SetOnFrameAvailableListener` @11 → GL 线程 `UpdateSurfaceImage` @9 → `GetTransformMatrixV2` @12 → 采样 OES 纹理 → 后处理 shader → 渲染到 XComponent 的 EGLSurface → `eglSwapBuffers`。
  - 方案 2（更复杂）：解码器 buffer 模式 + `OH_MD_KEY_VIDEO_NATIVE_BUFFER_FORMAT` @22 输出 DMA buffer，`OH_NativeBuffer` → EGLImage 导入；M3 再评估。
  - 后处理内容：锐化（CAS/unsharp）、轻量色彩矩阵、360 投影（K-29）；不做 HDR tone mapping、不做 4K AI 超分（Out）。
  - 帧节奏：NativeVSync 或 DisplaySoloist 驱动 GL 循环；有新帧才 `UpdateSurfaceImage`；消费慢时 `OH_NativeImage_SetDropBufferMode(true)` @17；低延迟场景用单缓冲 `CreateWithSingleBufferMode` @22 或 `AcquireLatestNativeWindowBuffer` @22。
  - 资源：GL 线程持有 EGLContext；纹理/帧缓冲随 Surface 尺寸重建；Surface 丢失重建 EGLSurface；上下文丢失重建全部 GL 资源。
- **HarmonyOS API**:
  - `native_image/native_image.h`（ArkGraphics2D，`libnative_image.so`，syscap `SystemCapability.Graphic.Graphic2D.NativeImage`）：`Create` @9、`AcquireNativeWindow` @9、`AttachContext`/`DetachContext` @9、`UpdateSurfaceImage` @9、`GetTimestamp` @9、`GetTransformMatrixV2` @12、`SetOnFrameAvailableListener` @11、`SetDropBufferMode` @17、`CreateWithSingleBufferMode` @22、`AcquireLatestNativeWindowBuffer` @22、`GetColorSpace` @22、`ReleaseNativeWindowBuffer` @12、`Destroy` @9。
  - `EGL/egl.h`、`GLES3/gl3.h`、`GL_TEXTURE_EXTERNAL_OES`；`OH_NativeVSync` @9 / `OH_DisplaySoloist` @12 驱动。
  - `OH_NativeWindow_NativeWindowFlushBuffer` @8（若自建 EGL 输出）、`SetColorSpace` @12。
  - 错误码：`NATIVE_ERROR_INVALID_ARGUMENTS` 40001000、`NATIVE_ERROR_NO_BUFFER` 40601000、`NATIVE_ERROR_BUFFER_STATE_INVALID` 41207000、`NATIVE_ERROR_EGL_STATE_UNKNOWN` 60001000、`NATIVE_ERROR_EGL_API_FAILED` 60002000。
  - 权限：无。设备限制：GPU 性能/驱动差异；模拟器可做 1080p30 功能验证，不代表真机。
- **最佳实践**:
  - `UpdateSurfaceImage` 必须在收到 `OnFrameAvailable` 后调用，且只在 GL 线程；`GetTransformMatrixV2` 处理旋转/镜像；不要假设 2D 矩阵。
  - 不要同时使用 `UpdateSurfaceImage` 与 `AcquireLatestNativeWindowBuffer`（头文件明确互斥）。
  - 开启 drop buffer 模式后消费端会丢旧帧，适合直播/低延迟，不适合逐帧分析。
  - 后处理默认关闭；按 GPU 时间自动降级（连续 30 帧 >预算则关闭）。
- **最新特性**:
  - API 17：drop buffer mode，缓解消费端慢导致的解码阻塞。
  - API 22：单缓冲模式、最新 buffer 获取、`GetColorSpace`，为低延迟/色彩诊断提供能力。
  - API 26：BT2020_LOG 色彩空间可被读取/传递（仅诊断）；不改变“GLES 仅 SDR”基线。
- **动效 / 视觉 / 触觉**: N/A（效果开关无动画）；若未来做强度滑杆，动画由 90 定义；本域目标效果切换不黑屏，D 未验收。
- **失败 / 降级**:
  - EGL 初始化/上下文丢失 → 禁用后处理，回退 Surface 直通；记录错误码。
  - shader 编译失败 → 关闭对应效果，不影响播放。
  - GPU 超预算/发热 → 自动关闭或降分辨率后处理（1080p 内部渲染再放大，仅 SDR）。
  - HDR/DRM 源 → 不走本路径；直接 A 或 Surface 直通。
  - 360/投影不支持 → 普通 2D 播放。
- **性能预算**（目标值，D 未验收）:
  - 1080p：单 pass ≤2ms GPU；4K：≤6ms；总 GPU 不超过 60%；功耗 +5–10%；默认关闭。
  - 额外延迟 ≤2 帧（双缓冲 + GL）；直播/低延迟模式禁用后处理。
- **测试与验收**:
  - E：模拟器 1080p30 SDR H.264；效果开关、Surface 重建、上下文丢失、错误路径；不验 4K/功耗。
  - D：4K60 SDR；GPU 时间/功耗/发热；30min；HDR/DRM 拒绝路径；多窗口/折叠。
  - 通过：无花屏/崩溃；GPU 时间达标；关闭后恢复直通；功耗在预算内。
- **风险 / Spike**:
  - R-35-1（P1）：NativeImage+GLES 在 4K60 是否稳定；驱动/内存带宽。
  - R-35-2（P1）：额外合成延迟影响音画同步；需在 K-33 中计入。
  - R-35-3（P2）：GLES HDR 不可行；不要尝试用 shader 模拟 HDR。
  - R-35-4（P2）：与 V-12 模糊/材质的 GPU 竞争；播放态默认禁用 UI 重特效。

---

## 3. 跨域协同条目

> 这些 ID 的主条目在 01/02/04/06/09/91/92；本节只定义与渲染/时钟/帧调度相关的接口约束，避免重复所有权。

> **ID 命名空间（本轮修订）**：本章协同小节使用 `R-01..R-07`，不是 inventory 的安全 ID `X-01..X-07`；R-* 只用于本文内部章节锚点，不进入功能覆盖/ROADMAP/证据映射。域文档不得新增主功能 ID。

### R-01 PlaybackClock 状态机（映射 K-05/K-09/A-05/A-08/P-03）

- **优先级 / 里程碑**: P0 · M1-C/M1.5；**验收等级**: E+D。
- **用户行为**: 同 K-33；倍速/暂停/缓冲/路由/直播均不脱同步。
- **实现方案**: 采用 K-33 的状态机；K-05 的 `PlaybackClock` 作为唯一时钟服务，K-09 的 buffering 事件驱动 REBUFFER，A-05 的 `deviceChange` 驱动 ROUTE_CHANGE，A-08 的校准偏移作为 `targetNs += offsetMs*1e6` 输入（仅视频，不改变音频时间轴），P-03 的倍速驱动 SPEED_CHANGE。
- **HarmonyOS API**: 同 K-33；AVPlayer `bufferingUpdate` @8、`audioInterrupt` @9；`audioRoutingManager.on('deviceChange')`（见 04）。
- **最佳实践**: 时钟服务单例但按 lease/generation 隔离；不跨引擎共享；所有状态切换有事件日志（脱敏）。
- **最新特性**: API 20+ 倍速上限提升；API 23/26 统计指标用于验收；低版本降级。
- **动效 / 视觉 / 触觉**: N/A。
- **失败 / 降级**: 时钟失锁 >1s → 标记 degraded、回退 A 或提示；不静默快进。
- **性能预算**: 采样/状态机 CPU <1%；重锁 ≤300ms（seek）/500ms（路由）。
- **测试与验收**: 见 K-33；另加 0.25x/4x、连续 100 次暂停/恢复、拔插耳机。
- **风险 / Spike**: R-33-1/2/4；A-08 偏移与字幕延迟的叠加边界。

### R-02 seek 残帧 / Flush / SetBufferHold（映射 K-06/K-13/P-02/P-08）

- **优先级 / 里程碑**: P0 · M1-C；**验收等级**: E+D。
- **用户行为**: 拖动时可选连续预览；松手后画面快速落到目标位置；不出现“旧帧停住/闪回/黑屏过久”；逐帧步进准确到帧（能力允许时）。
- **实现方案**:
  - **Engine A**：
    - 普通 seek：`seek(ms, SeekMode.SEEK_PREV_SYNC)`（快）或 `SEEK_CLOSEST`（@12，精确）或 `SEEK_NEXT_SYNC`；`SEEK_CONTINUOUS` @18 用于拖动预览（`seek(ms, SEEK_CONTINUOUS)` 连续调用，结束用 `seek(-1, SEEK_CONTINUOUS)`；需 `isSeekContinuousSupported()` @18，不支持返回 5410002）。
    - 残帧处理：提交 seek 后显示 blackout overlay（或隐藏 Surface）直到 `seekDone` + 首个新帧/80ms 超时；不能用 `SetBufferHold` 清屏（语义不符）。具体首帧判定 AVPlayer 无事件（`startRenderFrame` 仅首次），采用“seekDone + 1–2 VSync”启发式，真机 Spike 校准；预览阶段保留旧帧更符合 UX，由 06 决定。
  - **Engine B/C**：
    1. `generation++`；调度器丢弃旧 generation 队列。
    2. `OH_AudioRenderer_Flush`（@10）→ position 重置；`OH_VideoDecoder_Flush`（@9）→ 所有 index 失效；demux seek 到目标关键帧。
    3. blackout；`RenderOutputBufferAtTime` 只接受新 generation；首帧上屏后解除。
    4. 时钟重锚：seek 后 `PRIME`，等待音频时间戳，最多 300ms。
  - **SetBufferHold 正确定位**：官方语义为“提前缓存一帧、延迟一帧上屏，吸收后续长帧抖动”，不是冻结/清屏；只在 K-31 的稳态平滑中可选启用，seek/暂停/后台禁用。残帧清理靠 blackout/隐藏 Surface/新 generation；`GetLastFlushedBufferV2` 仅用于诊断最后上屏 buffer。
  - **逐帧（P-08）**：暂停 + `seek(currentTime ± 1000/fps, SEEK_CLOSEST)`；Native 用精确 PTS + 单帧解码/上屏；硬解精确帧能力受限，UI 标注“近似逐帧”。
- **HarmonyOS API**: `AVPlayer.seek` @9、`SeekMode` @8/12/18、`isSeekContinuousSupported` @18、`seekToDefaultPosition` @26、`currentTime` @9；`OH_VideoDecoder_Flush` @9、`OH_AudioRenderer_Flush` @10、`OH_NativeWindow_SetBufferHold` @12、`OH_NativeWindow_GetLastFlushedBufferV2` @12、`OH_NativeWindow_NativeWindowAbortBuffer` @8。
- **最佳实践**: flush 前停止使用旧 index；seek 期间禁止 decoder 回调直接 render；连续 seek 去抖（拖动 16–50ms 节流）；`SEEK_CONTINUOUS` 不触发 seekDone。
- **最新特性**: API 18 连续 seek；API 26 `seekToDefaultPosition`；API 20 同步解码便于单帧。
- **动效 / 视觉 / 触觉**: blackout 时长 ≤120ms，曲线由 90 定义；不改变本域结论。
- **失败 / 降级**: 不支持连续 seek → 节流普通 seek；精确 seek 失败 → 关键帧 seek；残帧无法判定 → 延长 blackout 至 150ms（牺牲观感）；Flush 失败 → 重建 decoder。
- **性能预算**: seek 首帧以 92 `PB-SEEK-01/02/03/05` 为准（本行不再另立绝对值）；拖动预览 `PB-SEEK-06` ≥30fps（能力允许）；blackout ≤120ms。
- **测试与验收**: E：50 次随机 seek、拖动预览、逐帧、暂停中 seek、seek 中暂停；截图检查残帧；D：4K/硬解、HLS、直播、旋转/后台。
- **风险 / Spike**: R-31-4、R-33-5；AVPlayer seekDone 到新帧的延迟无公开保证；`SEEK_CLOSEST` 硬解精度。

### R-03 HDR 能力探测与路由（映射 K-21/K-22/K-23/K-24/K-11）

- **优先级 / 里程碑**: P0/P1 · M1-C/M2；**验收等级**: C。
- **用户行为**: HDR 片源在支持设备正常显示并标注 HDR；不支持时明确降级 SDR；不出现虚假“HDR”标识。
- **实现方案**: 打开前探测：容器/编码/bit depth/color primaries/transfer/matrix/HDR Vivid 标志（`OH_MD_KEY_VIDEO_IS_HDR_VIVID` @11 仅 Native 探测；AVPlayer 侧以 `MediaSource`/媒体信息为准）→ 显示能力 `hdrFormats`/`colorSpaces` @11 → 设备解码能力（OHCodec capability）→ 路由：HDR10/HLG/Vivid/DV 一律 A；Native 仅 SDR 或 CSC→BT709；硬件不支持 10bit/4K60 → 软解/降分辨率/拒绝（K-11/K-21）。
- **HarmonyOS API**: 同 K-34；`OH_AVCodec_GetCapability`/`OH_AVCapability_IsHardware`（见 01/02）；`display.hdrFormats` @11；`preferredHdr` @12。
- **最佳实践**: 能力探测结果按设备+解码器缓存；显示变化（折叠/外接）重新探测；不要用“MIME 存在”推断可用。
- **最新特性**: API 22 brightness info；API 26 BT2020_LOG；HDR10+/DV 仅透传。
- **动效 / 视觉 / 触觉**: N/A。
- **失败 / 降级**: 不满足 → SDR 流/系统 tone map/提示；HD 解码失败 → 软解（SDR）；4K60 掉帧 → 降分辨率/帧率。
- **性能预算**: 探测 <50ms（缓存后 <5ms）；不阻塞起播；4K60 SDR 掉帧 <0.5%。
- **测试与验收**: E：SDR 模拟器探测/回退；D：HDR10/HLG/Vivid/DV、10bit、4K60 矩阵。
- **风险 / Spike**: R-34-1/2/4；能力探测与实际播放不一致。

### R-04 SurfaceLease / 旋转 / PiP（映射 K-04/K-13/G-08/C-10）

- **优先级 / 里程碑**: P0 · M1-C；**验收等级**: E+D。
- **用户行为**: 旋转/折叠/前后台/PiP 切换时画面不黑屏、不拉伸、不重启播放；Surface 销毁后可恢复。
- **实现方案**: 统一 lease；旋转时优先 `OH_MD_KEY_VIDEO_TRANSFORM_TYPE`/`OH_MD_KEY_ROTATION` + 显示方向，不重建解码器；Surface 丢失/尺寸变化 → 停渲染 → 重建 NativeWindow/EGLSurface → `SetSurface` → 新 generation → 恢复；PiP 只 pin 当前页 XComponent lease（A），Native 不承诺 PiP；投屏不本地渲染（09）。
- **HarmonyOS API**: `OH_NativeWindow_CreateNativeWindowFromSurfaceId` @12、`OH_VideoDecoder_SetSurface` @9、`OH_NativeWindow_NativeWindowSetScalingModeV2` @12；`window`/`display` 方向 API（06/10）。
- **最佳实践**: lease 生命周期与页面/组件绑定；不在渲染线程销毁 Surface；后台回前台先查 Surface 是否有效。
- **最新特性**: API 19 SurfaceHolder 路径；API 22 单缓冲（GLES）。
- **动效 / 视觉 / 触觉**: 旋转动画由 06/90；本域目标 blackout ≤120ms/≤1 帧，D 未验收，不承诺无黑帧。
- **失败 / 降级**: Surface 重建失败 → 回退 A/错误态；PiP 不支持 → 普通后台音频。
- **性能预算**: 旋转/重建恢复 ≤2 帧；无内存泄漏。
- **测试与验收**: E：旋转/前后台/组件销毁；D：折叠、多窗口、PiP、投屏。
- **风险 / Spike**: 厂商 Surface 行为差异；PiP 与 Native 无解。

### R-05 GLES 边界与视觉特效（映射 K-35/V-12/K-29）

- **优先级 / 里程碑**: P2 · M3；**验收等级**: D。
- **用户行为**: 特效默认关闭；开启后不抢播放帧率，性能不足自动关闭并提示；HDR/DRM 时不提供。
- **实现方案**: K-35 的 GLES 后处理与 V-12 的 UI blur/材质互斥预算：播放态默认关闭 UI 重特效；360（K-29）复用 GLES 管线但独立开关；不做 HDR/DRM。
- **HarmonyOS API**: 同 K-35；`@ohos.arkui.uiMaterial`/HDS 在 91；本域只提供 GPU 时间预算。
- **最佳实践**: 先保播放帧率，再谈特效；GPU 超预算自动降级；不承诺“电影级画质”。
- **最新特性**: API 17/22 NativeImage 能力；HarmonyOS 7 材质特效与视频叠加需系统合成，待验证。
- **动效 / 视觉 / 触觉**: 由 90/91；本域 N/A。
- **失败 / 降级**: GPU 竞争 → 关闭后处理/UI 特效。
- **性能预算**: 1080p ≤2ms、4K ≤6ms；UI blur 与视频不同时开启。
- **测试与验收**: 真机 GPU/功耗/发热；E 仅功能。
- **风险 / Spike**: R-35-1/4。

### R-06 统计面板 / 预览 / 截图（映射 G-14/P-13/P-14）

- **优先级 / 里程碑**: G-14 P0 · M1-C；P-13/P-14 P1 · M2；**验收等级**: E+D。
- **用户行为**: 用户可查看实时帧率/丢帧/码率/HDR/同步状态；拖动出缩略图；截图保存成功或明确提示受限。
- **实现方案**:
  - 统计面板显示：分辨率/帧率/码率/编码/像素格式/HDR/SDR、`refreshRate`、丢帧/迟到/等待计数、A/V drift p95/max、缓冲次数、解码器名/硬软、Surface 类型、VRR 状态、`PlaybackMetrics`（API 23+）。
  - 拖动预览/缩略图：`AVImageGenerator`（P-13，见 06/07），不在播放 Surface 上读回；DRM 禁止。
  - 截图/截帧：`AVImageGenerator` 或系统截屏（P-14）；HDR/DRM 受保护，失败要提示；不要 `glReadPixels` 破坏零拷贝。
- **HarmonyOS API**: `getPlaybackStatisticMetrics` @23、`PlaybackMetricsKey` @23/26、`getCurrentPresentationTimestamp` @23、`OH_NativeImage_GetTimestamp` @9、`display.refreshRate` @7、`AVImageGenerator`（见 01/06）。
- **最佳实践**: 统计采集 1Hz，避免高频查询影响播放；日志脱敏；诊断导出附设备/能力/时钟状态。
- **最新特性**: API 23/26 指标；API 22 brightness/HDR 信息。
- **动效 / 视觉 / 触觉**: 面板动画由 06/90；本域 N/A。
- **失败 / 降级**: 指标不可用显示“—”；截图失败提示原因；不阻塞播放。
- **性能预算**: 统计 CPU <0.5%；面板不引起掉帧。
- **测试与验收**: E：字段/空值/导出；D：HDR/DRM/4K 截图边界。
- **风险 / Spike**: AVPlayer 指标粒度；HDR 截图色彩。

### R-07 性能预算与测量（映射 T-13/G-14/92）

- **优先级 / 里程碑**: P0 · M1.5；**验收等级**: D。
- **用户行为**: 不直接可见；性能不足时自动降级（硬解→软解、4K→1080p、关闭后处理），并可在诊断面板查看原因。
- **实现方案**: 统一指标模型（首帧、seek、掉帧、A/V drift、GPU/CPU、内存、功耗、刷新率、队列深度），由 PlaybackClock/Renderer 埋点，hitrace 打点，DevEco Profiler/SmartPerf 采集；所有目标值见第 5 节。
- **HarmonyOS API**: `@ohos.hiTraceMeter`（startTrace/endTrace）、`@ohos.hiviewdfx.hiAppEvent`、DevEco Profiler、`hdc shell hidumper`、`hitrace` CLI；`PlaybackMetrics` @23+。
- **最佳实践**: 每次基准固定片源/亮度/音量/网络/温度；预热 30s；取 p50/p95/p99；记录设备温度与省电模式；模拟器数据不作性能结论。
- **最新特性**: API 23 指标；API 26 lip async；高刷/HDR 设备需分档。
- **动效 / 视觉 / 触觉**: N/A。
- **失败 / 降级**: 指标缺失时用高速相机/功率计补；无真机则全部“未验收”。
- **性能预算**: 见第 5 节。
- **测试与验收**: 见第 6 节。
- **风险 / Spike**: 测量工具开销；温度/亮度干扰；不同厂商调度策略。

---

## 4. API 核实清单（本机 SDK 26.0.0.105）

| API / 符号 | 头文件 / d.ts | @since | syscap / Kit | 关键约束/错误码 |
|---|---|---:|---|---|
| `OH_VideoDecoder_SetSurface` | `native_avcodec_videodecoder.h` | 9 | Media.VideoDecoder / AVCodecKit | 仅 Surface 模式；executing 态可切；`AV_ERR_OPERATE_NOT_PERMIT` 2 |
| `OH_VideoDecoder_RenderOutputBuffer` | 同上 | 11 | 同上 | 立即上屏；配合 Surface |
| `OH_VideoDecoder_RenderOutputBufferAtTime` | 同上 | 12 | 同上 | ns、>0、`steady_clock`；远期时间戳被忽略且不丢帧 |
| `OH_VideoDecoder_FreeOutputBuffer` | 同上 | 11 | 同上 | 不渲染时释放；render 后不可再 free |
| `OH_VideoDecoder_Flush` | 同上 | 9 | 同上 | 使所有旧 index 失效 |
| `OH_VideoDecoder_QueryOutputBuffer/GetOutputBuffer` | 同上 | 20 | 同上 | 同步模式；异步模式调用返回 `AV_ERR_OPERATE_NOT_PERMIT` |
| `OH_VideoDecoder_Configure` | 同上 | 9 | 同上 | CSC 不支持返回 301；像素格式不支持 `AV_ERR_UNSUPPORT` 9 |
| `OH_NativeWindow_CreateNativeWindowFromSurfaceId` | `external_window.h` | 12 | Graphic2D.NativeWindow / ArkGraphics2D | surfaceId→window；失败 40001000 |
| `OH_NativeWindow_NativeWindowSetScalingModeV2` | 同上 | 12 | 同上 | SCALE_FIT/CROP |
| `OH_NativeWindow_NativeWindowFlushBuffer` | 同上 | 8 | 同上 | 自产 buffer 用；fence 由系统关闭 |
| `OH_NativeWindow_SetBufferHold` | 同上 | 12 | 同上 | 单帧预缓存、延迟一帧上屏；非清屏/冻结 |
| `OH_NativeWindow_GetLastFlushedBufferV2` | 同上 | 12 | 同上 | 诊断/截图；需 Unreference；41207000 |
| `OH_NativeWindow_SetColorSpace` | 同上 | 12 | 同上 | SDR/HDR 色彩空间；41207000 |
| `OH_NativeWindow_SetMetadataValue` | 同上 | 12 | 同上 | HDR 静态/动态元数据；50102000 不支持 |
| `OH_NativeWindow_NativeWindowAbortBuffer` | 同上 | 8 | 同上 | 归还未填充 buffer |
| `OH_ArkUI_XComponent_GetNativeWindow` | `native_interface_xcomponent.h` | 19 | ArkUI | SurfaceHolder→NativeWindow |
| `OH_NativeImage_Create` | `native_image.h` | 9 | Graphic2D.NativeImage / ArkGraphics2D | OES 纹理；GL 线程 |
| `OH_NativeImage_UpdateSurfaceImage` | 同上 | 9 | 同上 | 收到 OnFrameAvailable 后调用 |
| `OH_NativeImage_GetTransformMatrixV2` | 同上 | 12 | 同上 | 旋转/镜像矩阵 |
| `OH_NativeImage_SetDropBufferMode` | 同上 | 17 | 同上 | 消费端丢旧帧 |
| `OH_NativeImage_CreateWithSingleBufferMode` | 同上 | 22 | 同上 | 低延迟单缓冲；消费仍走 `UpdateSurfaceImage`，具体的 buffer 生命周期需 Spike |
| `OH_NativeImage_AcquireLatestNativeWindowBuffer` | 同上 | 22 | 同上 | 取最新 buffer；与 UpdateSurfaceImage 互斥 |
| `OH_NativeImage_GetColorSpace` | 同上 | 22 | 同上 | 色彩诊断 |
| `OH_NativeVSync_Create/RequestFrame/Destroy` | `native_vsync.h` | 9 | Graphic2D.NativeVsync / ArkGraphics2D | 回调勿阻塞 |
| `OH_NativeVSync_Create_ForAssociatedWindow` / `DVSyncSwitch` | 同上 | 14 | 同上 | 绑定窗口/按需刷新 |
| `OH_NativeVSync_SetExpectedFrameRateRange` | 同上 | 20 | 同上 | min/max/expected 0–120 |
| `OH_DisplaySoloist_*` | `native_display_soloist.h` | 12 | HyperGraphicManager / ArkGraphics2D | 期望范围提示，非硬性；能力缺失时创建失败，无 801 业务码 |
| `OH_AudioRenderer_GetAudioTimestampInfo` | `native_audiorenderer.h` | 15 | Audio.Core / AudioKit | ns、CLOCK_MONOTONIC；flush/路由可能重置 position |
| `OH_AudioRenderer_GetLatency` | 同上 | 23 | 同上 | ALL/SOFTWARE/HARDWARE ms；勿高频 |
| `OH_AudioRenderer_GetTimestamp` | 同上 | 10 | 同上 | 不适配倍速，官方建议改用 @15 |
| `OH_AudioRenderer_SetSpeed/GetSpeed` | 同上 | 11 | 同上 | 0.25–4.0 |
| `OH_AudioRenderer_Flush` | 同上 | 10 | 同上 | position 重置 |
| `OH_NativeBuffer_ColorSpace` / `MetadataType` / `StaticMetadata` | `buffer_common.h` | 12 | Graphic2D.NativeBuffer | BT2020 HLG/PQ；BT2020_LOG @26 |
| `OH_MD_KEY_VIDEO_DECODER_OUTPUT_COLOR_SPACE` | `native_avcodec_base.h` | 12 | Media.VideoDecoder | 仅 BT709_LIMIT；HDR Vivid→SDR；301 |
| `OH_MD_KEY_VIDEO_DECODER_OUTPUT_ENABLE_VRR` | 同上 | 15 | 同上 | 需 FRAME_RATE；硬解直出；≤30fps→30Hz |
| `OH_MD_KEY_FRAME_RATE` / `ROTATION` | 同上 | 9 | 同上 | VRR/旋转元数据 |
| `AVPlayer.seek` / `SeekMode` | `@ohos.multimedia.media.d.ts` | 9 / 8,12,18 | Multimedia.Media.AVPlayer | SEEK_CLOSEST @12；CONTINUOUS @18 |
| `AVPlayer.setSpeed` / `setPlaybackRate` | 同上 | 9 / 20 | 同上 | 0.125–8.0（API24 及以下 4.0）；直播不支持 |
| `AVPlayer.getPlaybackPosition` / `getCurrentPresentationTimestamp` | 同上 | 18 / 23 | 同上 | ms / µs（stagemodelonly） |
| `AVPlayer.getPlaybackStatisticMetrics` / `PlaybackMetricsKey` | 同上 | 23 / 23,26 | 同上 | stalling/lip async |
| `AVPlayer.PlaybackStrategy.preferredHdr` | 同上 | 12 | 同上 | HDR 流优先；SDR 屏建议 false |
| `display.hdrFormats/colorSpaces` | `@ohos.display.d.ts` | 11 | WindowManager.Core | 801/1400003 |
| `display.supportedRefreshRates` | 同上 | 20 | Window.SessionManager | 默认空数组 |
| `display.getBrightnessInfo` | 同上 | 22 | Window.SessionManager | sdrNits/headroom |
| `window.setWindowColorSpace` | `@ohos.window.d.ts` | 9 | WindowManager.Core | 仅 SDR 色域；1300002 |
| `displaySync.create/setExpectedFrameRateRange` | `@ohos.graphics.displaySync.d.ts` | 11 | ArkUI.Full | UI/预览，不驱动 AVPlayer |

---

## 5. 性能预算总表（全部为目标值，D 未验收）

| 场景 | 指标 | 目标 | 测量方法 |
|---|---|---|---|
| 1080p30 SDR H.264（A/B） | 首帧 | `PB-OPEN-01` 300/500/800ms 本地；`PB-OPEN-02` 800/1200/2000ms HTTP | startRenderFrame、日志、Profiler |
| 1080p30 | seek 首帧 | `PB-SEEK-01/02/03`：本地 120/200/350ms、250/350/600ms；网络 400/800/1500ms | seekDone + 首帧日志 |
| 1080p30 | 掉帧 | <0.2%/10min | 调度计数 + hitrace |
| 1080p30 | CPU/内存 | 解码+提交 <30% 单核 / <200MB | Profiler |
| 4K60 SDR HEVC（Native） | 首帧/seek | `PB-OPEN-06` 500/800/1500ms；`PB-SEEK-05` 200/400/800ms（关键帧） | 日志 |
| 4K60 SDR | 掉帧 | <0.5% / 10min | 调度计数、相机 |
| 4K60 SDR | 内存 | <600MB；Surface 6–8 | hidumper/Profiler |
| 4K60 HDR10（A） | 掉帧/功耗 | <1%；+10–20% | Profiler、功率计 |
| 任意 | A/V drift | p95 <40ms；max <80ms；2h 无单调漂移 | AudioClock 日志、LIP_ASYNC_* |
| 任意 | seek 重锁 | <300ms | 状态机日志 |
| 任意 | 路由重锁 | <500ms | 状态机日志 |
| 任意 | 倍速重锁 | <200ms | 状态机日志 |
| 帧调度 | jitter | p99 <2ms；late <0.5% | 高帧率相机 + 日志 |
| 24p@60Hz | cadence | 3:2 可稳定复现；误差 ≤1 VSync | 240fps 相机 |
| VRR | 切换频率 | ≤0.5 次/s；无可见闪烁 | 相机/日志 |
| GLES 后处理 | GPU | 1080p ≤2ms；4K ≤6ms；默认关闭 | GPU Profiler |
| 零拷贝 | CPU 拷贝 | 热路径 0 次 memcpy/readPixels | 代码审查 + Profiler |

> 说明：以上阈值参考官方 AV Synchronization 示例的 40ms 阈值与常见播放器工程经验，**不是 HarmonyOS 官方硬指标**；必须在 M1.5 用真机重新标定并写回 92/94 文档。

---

## 6. 测试与验收矩阵

### 6.1 片源

| 类别 | 样例 | 覆盖 |
|---|---|---|
| SDR H.264 | 1080p30 MP4/AAC、无音频、24fps、旋转 90° | E 主用例 |
| SDR HEVC | 1080p60、4K60、10bit（SDR 容器） | D |
| HDR10/HLG | 4K60 10bit，静态元数据 | D/C |
| HDR Vivid | 官方样例/设备内置 | D/C |
| 传统容器 | AVI/WMV/RMVB/FLV/ASF/VOB | D（Engine B/C） |
| 直播 | HLS live、低延迟 | D |
| 异常 | 坏时间戳、可变帧率、SAR、分辨率切换（HLS） | E/D |
| 音频 | AAC/AC3/EAC3/多音轨/无音轨 | E/D |

### 6.2 设备

- 模拟器：仅 1080p30 H.264 软解；功能/状态机/错误路径；不验硬解/4K/HDR/VRR/功耗。
- 真机：60/90/120Hz 手机；LTPO 平板/折叠；2in1；SDR/HDR 屏；蓝牙/有线/扬声器；外接 HDMI。
- 网络：本地、5GHz Wi-Fi、弱网（限速/丢包）、直播。

### 6.3 验收等级

| 项 | E | D | C |
|---|---|---|---|
| K-30 | M2 功能/错误路径 | 4K60/硬解/内存/Surface 重建 | 容器/解码器支持 |
| K-31 | 1080p30 调度状态机 | 24p cadence/4K60 掉帧/蓝牙 | 解码器输出格式 |
| K-32 | 仅 API/降级 | 刷新率/VRR/功耗/24p | 设备是否支持 24/48Hz |
| K-33 | AVPlayer 观测 + Native 状态机 | 真机音频延迟/路由/直播 | 音频设备 |
| K-34 | SDR 探测/降级 | HDR 屏/外接/折叠 | HDR 格式/解码器/显示 |
| K-35 | 1080p30 功能 | 4K60 GPU/功耗 | GPU/驱动 |

---

## 7. 风险与 Spike

| 编号 | 风险 | 等级 | Spike/缓解 | 退出条件 |
|---|---|---|---|---|
| R-01 | `steady_clock` 与 `CLOCK_MONOTONIC` 时基不一致；`RenderOutputBufferAtTime` 容差未知 | P0 | 真机打印 now/ts，二分容差；必要时 offset 换算 | 连续 10min 无异常提前上屏；漂移 <40ms |
| R-02 | AVPlayer 内部同步不可控，低版本无细粒度指标 | P0 | 用 `getCurrentPresentationTimestamp` @23 / `LIP_ASYNC_*` @26；否则高速相机 | 真机口型测试通过 |
| R-03 | Surface 重建/旋转/折叠导致黑屏或旧帧 | P0 | lease generation + blackout + 首帧判定 | 重建 ≤2 帧恢复，无残帧 |
| R-04 | HDR tone mapping 质量/SDR 屏表现无保证 | P0 | 逐机型测试；SDR 流优先；不承诺 | 无严重过曝/偏色 |
| R-05 | 路由变化后音频 position 重置导致画面跳变 | P0 | 冻结+重锚+保持媒体时间连续 | 拔插耳机 ≤500ms 恢复 |
| R-06 | 24p 无真正 24Hz；30Hz VRR 仍有 judder | P1 | 3:2 + 能力提示；文案不承诺 | 相机可测 3:2，无随机卡顿 |
| R-07 | `SetBufferHold` 语义误用导致延迟/不生效 | P1 | 仅 K-31 平滑可选；A/B 对比 | 收益明确或关闭 |
| R-08 | NativeImage+GLES 4K60 不稳定/功耗高 | P1 | 默认关闭；自动降级 | 4K60 30min 无花屏 |
| R-09 | 硬解精确 seek/逐帧能力差异 | P1 | 关键帧回退 + UI 标注 | 误差 ≤1 帧（能力允许） |
| R-10 | HDR10+/DV/HDR Vivid 边界/认证 | P1 | 仅透传，不做全 Profile | 不出现虚假宣传 |
| R-11 | 多窗口/弹幕/OSD 使 VRR/省电失效 | P2 | 检测场景，不承诺 | 功耗测试记录 |
| R-12 | 无真机导致所有 D/C 项未验收 | P0 | 明确标注；M1.5 补 | 真机证据齐全 |

**建议 Spike 顺序**：S1 RenderOutputBufferAtTime 容差/时基 → S2 Audio timestamp 在 flush/route/speed 后的行为 → S3 Surface 重建/残帧 → S4 24p cadence/VRR → S5 HDR 元数据/CSC → S6 NativeImage 4K60 → S7 SetBufferHold 收益 → S8 DisplaySoloist 线程模型。

---

## 8. 覆盖与来源

### 8.1 本域 ID 覆盖

| ID | 本文位置 | 说明 |
|---|---|---|
| K-30 | 2. K-30 | 主责 |
| K-31 | 2. K-31 | 主责 |
| K-32 | 2. K-32 | 主责 |
| K-33 | 2. K-33 | 主责 |
| K-34 | 2. K-34 | 主责 |
| K-35 | 2. K-35 | 主责 |
| K-04 | R-04 | 协同 |
| K-05 | K-33 / R-01 | 协同（主条目 01） |
| K-06 | R-02 | 协同（主条目 01） |
| K-09 | R-01 / K-33 | 协同（主条目 01） |
| K-11 | R-03 | 协同（主条目 01/02） |
| K-13 | R-02 / R-04 | 协同（主条目 01） |
| K-21 | R-03 | 协同（主条目 02） |
| K-22 | K-34 / R-03 | 协同（主条目 02） |
| K-23 | K-34 / R-03 | 协同（主条目 02） |
| K-24 | K-34 / R-03 | 协同（主条目 02） |
| A-02 | K-33 | 协同（主条目 04） |
| A-05 | K-33 / R-01 | 协同（主条目 04） |
| A-08 | K-33 / R-01 | 协同（主条目 04） |
| P-02 | R-02 | 协同（主条目 06） |
| P-03 | K-33 / R-01 | 协同（主条目 06） |
| P-08 | R-02 | 协同（主条目 06） |
| P-13 | R-06 | 协同（主条目 06） |
| P-14 | R-06 | 协同（主条目 06） |
| G-08 | R-04 | 协同（主条目 06） |
| G-14 | R-06 / R-07 | 协同（主条目 06） |
| C-10 | R-04 | 协同（主条目 09） |
| V-12 | R-05 | 协同（主条目 91） |
| T-13 | R-07 / 5/6 | 协同（主条目 92/13） |

### 8.2 本机 SDK 证据

- `native/sysroot/usr/include/multimedia/player_framework/native_avcodec_videodecoder.h`
- `native/sysroot/usr/include/multimedia/player_framework/native_avcodec_base.h`
- `native/sysroot/usr/include/multimedia/player_framework/native_averrors.h`
- `native/sysroot/usr/include/native_window/external_window.h`
- `native/sysroot/usr/include/native_image/native_image.h`
- `native/sysroot/usr/include/native_display_soloist/native_display_soloist.h`
- `native/sysroot/usr/include/native_vsync/native_vsync.h`
- `native/sysroot/usr/include/native_buffer/buffer_common.h`
- `native/sysroot/usr/include/ohaudio/native_audiorenderer.h`
- `native/sysroot/usr/include/ohaudio/native_audiostream_base.h`
- `native/sysroot/usr/include/ace/xcomponent/native_interface_xcomponent.h`
- `ets/api/@ohos.multimedia.media.d.ts`
- `ets/api/@ohos.multimedia.audio.d.ts`
- `ets/api/@ohos.display.d.ts`
- `ets/api/@ohos.window.d.ts`
- `ets/api/@ohos.graphics.displaySync.d.ts`
- `ets/api/@ohos.graphics.colorSpaceManager.d.ts`
- `ets/api/@ohos.graphics.hdrCapability.d.ts`

### 8.3 官方文档/最佳实践

- Implementing AV Synchronization（音频主时钟、40ms 阈值）：https://developer.huawei.com/consumer/en/doc/best-practices-V5/bpta-audio-video-synchronization-V5
- HDR Vivid Video Playback and Recording：https://developer.huawei.com/consumer/en/doc/harmonyos-guides/hdr-vivid-video-play-recording
- Video Variable Frame Rate（API 15；≤30fps→30Hz）：https://device.harmonyos.com/en/docs/apiref/harmonyos-guides/video-variable-refreshrate
- NativeDisplaySoloist 开发指导：https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/displaysoloist-native-guidelines
- VideoDecoder / RenderOutputBufferAtTime：https://developer.huawei.com/consumer/cn/doc/harmonyos-references/_video_decoder
- OpenHarmony external_window.h：https://github.com/openharmony/docs/blob/master/en/application-dev/reference/apis-arkgraphics2d/capi-external-window-h.md
- OpenHarmony 异步视频解码指南：https://github.com/openharmony-rs/openharmony-docs/blob/master/en/application-dev/media/avcodec/video-decoding.md

### 8.4 社区来源（仅补充，未作为结论依据）

- 《揭秘HarmonyOS开发中的HDR视频》：https://bbs.huaweicloud.com/blogs/479657 （HDR 屏判断/tone mapping 讨论）
- HarmonyOS 7 LTPO 可变帧率（社区解读）：https://harmonyosdev.csdn.net/6a94e6473bda720d4b3829db.html
- AudioToVideoSync 示例（40ms 阈值、缓冲回退）：https://gitee.com/wangxiuxiu96/applications_app_samples/blob/master/code/BasicFeature/Media/AudioToVideoSync/README.md

### 8.5 待验证清单

1. `steady_clock` 与 `CLOCK_MONOTONIC` 是否同一时基；`RenderOutputBufferAtTime` 的容差窗口。
2. `OH_NativeWindow_SetBufferHold` 的实际收益/延迟；官方语义为单帧预缓存而非冻结。
3. 视频 VRR 在 24p 上的真实刷新档位（30Hz?）与功耗。
4. AVPlayer 在 SDR 屏播放 HDR 的 tone mapping 行为；`hdrFormats` 与实际输出的一致性。
5. AVPlayer seek 后新帧上屏的判定时机；`SEEK_CLOSEST` 在硬解上的精度。
6. 路由切换后 `GetAudioTimestampInfo` 的 position 重置细节；蓝牙延迟范围。
7. DisplaySoloist 独占线程与解码/GL 线程的调度竞争。
8. NativeImage+GLES 4K60 的稳定性与功耗。
9. HDR10+ / Dolby Vision 的设备/解码器边界。
10. API 26 `OH_COLORSPACE_BT2020_LOG_*` 的实际用途（HDR Vivid log?）。

---

## 9. Review 自检（v1.1，独立审核已执行；见 `docs/REVIEWS.md`）

| 门禁 | 自检结果 | 证据/缺口 |
|---|---|---|
| 技术准确性 | 通过（有条件） | 30+ 符号逐文件 grep；@since/错误码/权限/设备限制见第 4 节；10 项标“待验证”（8.5） |
| 完备性 | 通过 | K-30..K-35 六个主条目 + 23 个协同 ID 覆盖；每个主条目 12 个模板字段齐全 |
| 动效/视觉 | 通过（N/A 有据） | 渲染域无 UI；blackout ≤120ms 交给 90；HDR 切换禁止亮度动画 |
| 安全/合规 | 通过 | 不做 DRM 绕过；Native 不承诺 DRM/HDR Vivid；无凭据/日志泄漏；不引入 GPL/madVR/8K |
| 产品对照 | 有缺口但已记录 | MX/VLC/Infuse/PotPlayer 常见的逐帧、音频延迟、HDR、24p 平滑均有对应或明确降级；HW+ 解码器、全 DV Profile、完美 24Hz 不做承诺 |
| 红队抽问 | 可回答 | “24p 在 60Hz 怎么排？”→ K-31/K-32； “拔耳机后为什么重锁？”→ K-33； “seek 后旧帧怎么清？”→ R-02； “HDR 为什么只能 A？”→ K-34； “SetBufferHold 能清屏吗？”→ 不能，K-31/R-02 |

**产品对照结论（简）**：
- MX Player 的 HW+/自定义解码器：不做；本项目硬解直连 OHCodec + 软解兜底（K-11）。
- VLC/PotPlayer 的逐帧与音频延迟：逐帧为近似（P-08/R-02），音频延迟/校准在 A-08。
- Infuse 的 HDR/杜比视界与 24p 平滑：HDR10/HLG/Vivid 走 A；DV/HDR10+ 仅选择性透传；24p 为 3:2 cadence，不承诺无 judder。
- OPlayer 的 PiP/投屏/手势：PiP/投屏只走 A（09），渲染域只提供 SurfaceLease 约束（R-04）。

**进入实现前的 P0 阻塞**：R-01（时基/容差）、R-02（AVPlayer 同步不可观测）、R-03（Surface 重建/残帧）、R-04（HDR tone mapping）、R-05（路由重锁）、R-12（无真机证据）。这些必须在 M1.5 前用真机 Spike 关闭，不能以模拟器结果替代。
