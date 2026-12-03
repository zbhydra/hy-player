# 02 格式、容器、编码与 HDR（K-18..K-29）

> 版本: v1.1（独立审核修订，性能引用 92）
> 日期: 2026-11-10
> 范围: AVPlayer/OHCodec 支持的容器、编码、像素格式；H.264/H.265/VVC/VP9/AV1/MPEG2/4/VC1/WMV3/RV40/AVS3；8/10bit；HDR10/HLG/HDR Vivid/DV；音频 AAC/MP3/AC3/EAC3/DTS/TrueHD/FLAC/ALAC/APE/Opus/Vorbis/WMA/AudioVivid；硬解/软解能力矩阵；per-device 探测；不支持矩阵与降级；格式与协议组合；MP4 moov/faststart；能力探测代码骨架。
> 不在本文: 引擎状态机/Router 细节（01）、渲染/帧调度/CSC 算法（03）、音频管线/直通（04）、字幕解析（05）、网络协议安全（08/09）、Native 构建（12）。
> 结论口径: 本机 SDK 26.0.0.105 静态核对 + 官方 OpenHarmony/HarmonyOS 文档；无真机，所有硬解/HDR/4K60/音频直通/吞吐项标“未验收”。社区说法只作线索，必须标注来源并与 SDK 对照。
> 统一性能门槛见 [92 §3.3](92-performance.md#33-全场景预算总表目标--护栏--失败)，格式与编码的专项预算见 [92 §6.2](92-performance.md#62-格式编码-k-18k-2902-formats-codecsmd)。

## 0. 证据口径与核心结论

### 0.1 证据等级

| 等级 | 含义 | 本文用法 |
|---|---|---|
| A | 本机 SDK 26.0.0.105 头文件/`.d.ts`/权限 JSON 逐行核对 | API 名、`@since`、枚举值、错误码、权限 |
| B | 官方 OpenHarmony/HarmonyOS 文档（含 docs 仓库 Markdown） | 格式支持表、协议表、最佳实践、FAQ |
| C | 社区文章/论坛/第三方项目 | 只作线索，标注“社区”，不进入承诺 |
| V | 待验证/未验收 | 设备/真机/厂商扩展/版本差异 |

> 本次调研可访问官方 OpenHarmony docs 仓库原文；华为 `developer.huawei.com` 的 SPA 页面正文无法抓取，HDR Vivid/DV 等华为专有内容以搜索摘要 + SDK 交叉核对，明确标 V。

### 0.2 核心结论（必须遵守）

1. **AVPlayer 官方容器只有 MP4/MKV/TS**：视频编码 H.265(10+)/H.264，音频 AAC/MP3；本地只允许 file descriptor，**禁止 file path**。HLS/DASH/HTTP-FLV 是网络协议，不是本地容器承诺。
2. **AVPlayer 官方音频容器只有 m4a/aac/mp3/ogg/wav/flac/amr/ape**，OGG 官方写 VORBIS；Opus/AC3/EAC3/DTS/TrueHD/ALAC/WMA/AudioVivid 不在 AVPlayer 承诺表内。容器支持 ≠ 容器内任意音轨编码支持。
3. **AVCodec 解码器 MIME 存在 ≠ 解封装/AVPlayer 能取出该轨**。官方解封装表基线：MP4 视频 AVC/MPEG4；MKV AVC/MSVIDEO1(22+)；TS AVC/MPEG2/MPEG4；**AV1/VP9/VP8/VVC/AVS3 未出现在解封装表**。因此 AV1/VP9/VVC 不能按“有解码器”就承诺可播。
4. **HEVC 在 AVPlayer 官方表是必选规格**（MP4/MKV/TS，H.265 10+），但 OpenHarmony 基线解封装表未列 HEVC（文档中有厂商替换标记 RP4/RP6）；Engine B 的 HEVC 依赖厂商扩展，必须逐设备探测。
5. **AC3 解码 MIME @22、EAC3 MIME @22，但 AVPlayer 音频表未列；EAC3 在华为消费者支持页被明确列为不支持（版权原因），AC3 历史上部分设备支持**。AC3/EAC3 只能“设备支持时 + 实测”，不得承诺；DTS/TrueHD @23 同理。
6. **HDR Vivid 是唯一有完整官方播放指南的 HDR 类型**；HDR10/HLG 由系统链路处理但无官方“内容类型”枚举；`media.HdrType` 在本机 SDK 26 只有 `AV_HDR_TYPE_NONE/AV_HDR_TYPE_VIVID`，**社区所称 `HDR10/HLG` 枚举值不成立**。
7. **HDR10+ 与 Dolby Vision 无官方 API 承诺**：HEVC `MAIN_10_HDR10/HDR10_PLUS` profile 自 API 14 起 deprecated；无 Dolby Vision MIME；`hdrFormats` 不含 DV/HDR10+；只做选择性/实验，不做全 Profile。
8. **10-bit 像素格式在 OHCodec 枚举里只有 `AV_PIXEL_FORMAT_RGBA1010102` @20，没有 P010**；P010 只存在于 NativeBuffer/PixelMap/ImageEffect。Surface 模式解码输出不透明（内部可为 P010/HEBC），Buffer 模式实际像素格式必须查 `OH_AVCapability_GetVideoSupportedPixelFormats`。
9. **4K 是 AVPlayer 官方主流分辨率上限，4K60/10bit 不承诺**。4K60 必须逐设备查 `IsVideoSizeAndFrameRateSupported(3840,2160,60)` + HEVC level/profile + 实例/热预算。
10. **Engine B 的容器覆盖随 API 版本变化**：官方解封装表 AVI/FLV/MPEG-PS 为基础；3GP/3G2/M4V/WMV @22；RM/RMVB @23。API20 基线设备上 WMV/RMVB/3GP/M4V 不能由 B 打开（厂商扩展需探测），必须 C 或提示不支持。
11. **AVDemuxer 对 AVI/MPG/WMV 解出的帧可能没有 PTS**（官方文档明确），Engine B 必须按帧率/显示顺序自行合成时间戳，否则 A/V 同步必坏。
12. **MP4 faststart 对 `dataSrc` 是硬约束**：moov 必须在 mdat 前或前置数据 <10MB；本地 FD/URL 可 seek 但 HTTP 无 Range 时仍可能失败。LAN 代理必须支持 Range。
13. **AVS3 在 SDK 26 无任何 OHCodec MIME/AVPlayer 支持**；只能 Engine C FFmpeg demux + libuavs3d（BSD-3，FFmpeg `--enable-libuavs3d`）软件解码，P2/M3。
14. **ISO/BDMV 无系统 API**；UDF/MPLS/CLPI/AACS 需要额外库与导航实现，个人使用不承诺，P2/M3；不得绕过 AACS。
15. **对外不得写“全格式/全设备硬解/4K60 全支持/Dolby Vision/HDR10+ 支持”**；一律用能力矩阵 + 设备探测 + 错误原因。见 K-25 与 §3.4。

### 0.3 版本代际与运行时门控

- 本机 SDK 26.0.0.105；`compatibleSdkVersion 20`、`targetSdkVersion 26`。
- 推断：HarmonyOS 6.0≈API20、6.1≈API23、7≈API26（版本映射待官方确认，与 01 文档一致）。
- **API 级别不是编译通过就能调用**：`@22/@23/@24` 才引入的 MIME 常量/函数在 API20 设备上可能链接失败。Native 侧用 weak symbol 或 `dlopen/dlsym`；ArkTS 侧用 `deviceInfo.sdkApiVersion` / `typeof obj.method === 'function'` 门控，禁止静态依赖新枚举。
- 关键闸门：
  - API20 基线不具备（需 @22+）：AC3/EAC3/ALAC/WMA/GSM、VC1/WMV3/MJPEG/MSVIDEO1、3GP/M4V/WMV 解封装；API20 可用：`RGBA1010102`、`OH_MD_KEY_ENABLE_MOOV_FRONT`、`OH_AVSource_CreateWithDataSourceExt`。
  - API22：上述 @22 项、`OH_AVCapability_GetVideoSupportedNativeBufferFormats`。
  - API23：AV1/VP9/VP8/RV30/RV40/WVC1/DVVIDEO/RAWVIDEO/MPEG1、TRUEHD/DTS/DVAUDIO/COOK、Native `SetPlaybackStrategy`/`preferredHdr`、`enableOfflineCache`、`OH_AVMetadataExtractor_GetTrackDescription`。
  - API24：Cinepak、`OH_AVCodec_GetCapabilityList`、`IsSecure`、HLS 视频轨切换（`selectTrack`）。
  - API26：`TrackSelectionFilter`、`getSeekableTimeRanges`/`getLoadedTimeRanges`、`fetchMetadataWithTimeout`、播放列表 `getMediaSources`、`OH_MD_KEY_VIDEO_DECODER_OUTPUT_IN_DECODING_ORDER`、`OH_COLORSPACE_BT2020_LOG_*`。

### 0.4 与 00/01/03/04 的口径关系

- 00 功能总表：本文覆盖 K-18..K-29 共 12 项；横向引用 K-11/K-12（硬解探测）、K-34（HDR 元数据/CSC）、G-14（信息面板）、L-05（元数据）、A-11/A-12（直通/AudioVivid）、N-01..N-04（HTTP/HLS/DASH/FLV）、T-07（claims）。
- 01：Engine B/C 的容器覆盖与“以 OH_AVSource 实际能打开为准”结论一致；本文补格式表与 codec 边界。
- 03：HDR 渲染/CSC/tone mapping 在 03；本文只做识别、路由、能力探测与降级判定。
- 04：音频解码后的 PCM/输出/直通在 04；本文只做音频 codec/容器矩阵与选择策略。

## 1. 格式/编码/能力总矩阵

### 1.1 容器 × 协议 × 引擎

| 来源/协议 | 容器 | Engine A（AVPlayer） | Engine B（AVDemuxer+OHCodec） | Engine C（FFmpeg AVIO+OHCodec） | 备注 |
|---|---|---|---|---|---|
| 本地 FD（file descriptor） | MP4/MKV/TS | 支持（官方） | 支持（同容器/更多 codec） | 兜底 | 禁止 file path；Picker URI 先复制/开 FD |
| 本地 FD | M4A/AAC/MP3/OGG/WAV/FLAC/AMR/APE | 支持（官方音频表） | 支持（对应 demux 行） | 兜底 | OGG 官方只写 Vorbis |
| 本地 FD | AVI | 不支持（M1 提示） | 支持：H.263/AVC/MPEG2/MPEG4 + AAC/MP2/MP3/PCM（基础）；MJPEG/MSVIDEO1 @22 | 支持（FFmpeg demux） | AVI 无 PTS，需合成时间戳 |
| 本地 FD | FLV | 不支持（本地） | 支持：AVC + AAC（基础） | 支持 | HTTP-FLV 才是 A 的协议 |
| 本地 FD | MPEG-PS/VOB | 不支持 | 支持：AVC/MPEG2 + MP2/MP3；DTS @23 | 支持 | 与 BDMV 不同 |
| 本地 FD | WMV/ASF | 不支持 | @22 起：AVC/WMV3 + WMAV1/V2/PRO | 支持（FFmpeg demux + 软解） | API20 无 B，走 C/提示 |
| 本地 FD | RM/RMVB | 不支持 | @23 起：RV30/RV40 + AAC/AC3/COOK | 支持（FFmpeg demux + 软解） | API20 无 B |
| 本地 FD | 3GP/3G2/M4V | 不支持 | @22 起 | 支持 | MOV 未在官方表，待验证 |
| 本地 FD | MOV/WebM | 不支持（WebM 自 API11 起明确不支持） | MOV 待验证；WebM MKV 分支待验证 | 支持（FFmpeg） | WebM 的 VP8/VP9 仅在 @23+ 有解码器 |
| HTTP/HTTPS progressive | MP4/MKV/TS/音频 | 支持 | 支持（`OH_AVSource_CreateWithURI` 仅 HTTP progressive） | 支持 | 需要 Range/headers；moov-end 风险 |
| HLS（VOD/直播） | TS/fMP4 | 支持 | **不支持**（`OH_AVSource_CreateWithURI` 明确不支持 HLS/DASH） | 兜底（自研 HLS 解析，成本高） | DRM 只 A |
| DASH（VOD） | MP4/fMP4 | 支持（官方流媒体表） | 不支持 | 兜底 | 具体 codec/DRM 边界 V |
| HTTP-FLV（VOD/直播） | FLV | 支持（官方流媒体表；多码率 @19） | 不支持（B 无直播/分片语义；仅可能打开 HTTP progressive FLV 文件） | 兜底 | A 只承诺 H.264+AAC |
| SMB | 任意 | 经 LAN HTTP 代理后可 A（MP4/MKV/TS） | B 不承诺 | 原生 C | 吞吐/安全见 08/09 |
| WebDAV/DLNA | HTTP URL | A（HTTP 拉流） | B 可选 | C | 本质仍是 HTTP |
| FTP/SFTP | 任意 | 不支持 | 不支持 | C | M3（ADR-008；M2 不交付） |
| NFS | 任意 | 不支持 | 不支持 | C | M3（N-12，P2 实验） |
| RTSP/RTMP | 任意 | 不支持 | 不支持 | C（RTMP P2） | RTSP 优先 TCP interleaved |

> 官方 AVPlayer 协议表（Media Kit 简介）：本地点播只支持 file descriptor，禁止 file path；网络点播 http/https/hls/dash；网络直播 hls/http-flv。OpenHarmony 解封装指南输入只列 HTTP 协议与 fd；`OH_AVSource_CreateWithURI` 明确只支持 HTTP progressive，不支持 HLS/DASH。

### 1.2 视频编码矩阵

| 编码 | OHCodec MIME（@since） | 解码器 | 官方解封装基线 | AVPlayer 官方表 | Engine B 可用性 | Engine C | 结论 |
|---|---|---|---|---|---|---|---|
| H.264/AVC | `OH_AVCODEC_MIMETYPE_VIDEO_AVC` @9 | 硬/软（设备相关） | 全部主流容器 | 是（必选） | 是 | 是 | M1 承诺；硬解逐设备 |
| H.265/HEVC | `..._VIDEO_HEVC` @10 | 硬/软（设备相关） | 官方表未列（RP 扩展） | 是（必选，10+） | 需探测厂商扩展 | 是 | M1 承诺（A）；B 待验证 |
| VVC/H.266 | `..._VIDEO_VVC` @12；profile @15 | 设备相关 | 未列 | 未列 | 需探测 | FFmpeg 软解（8.1+） | 不承诺；V |
| AV1 | `..._VIDEO_AV1` @23 | 设备相关 | 未列 | 未列 | @23+ 可探测 | FFmpeg/libdav1d 软解 | 不承诺；V |
| VP9 | `..._VIDEO_VP9` @23 | 设备相关 | 未列 | 未列 | @23+ 可探测 | FFmpeg 软解 | 不承诺；V |
| VP8 | `..._VIDEO_VP8` @23 | 设备相关 | 未列 | 未列 | @23+ | FFmpeg 软解 | P2 |
| MPEG-2 | `..._VIDEO_MPEG2` @17 | 硬/软 | TS/PS/AVI | 未列 | 是（B 价值项） | 是 | M2 B |
| MPEG-4 Part2 | `..._VIDEO_MPEG4_PART2` @17（旧 `VIDEO_MPEG4` @10 deprecated） | 硬/软 | MP4/TS/AVI/3GP | 未列 | 是 | 是 | M2 B |
| H.263 | `..._VIDEO_H263` @17 | 硬/软 | AVI/3GP | 未列 | 是 | 是 | M2 B |
| VC-1 | `..._VIDEO_VC1` @22 | 设备相关 | 未列（WVC1 另） | 未列 | @22+ 探测 | FFmpeg 软解 | 不承诺 |
| WMV3 | `..._VIDEO_WMV3` @22 | 设备相关 | WMV @22 | 未列 | @22+ | FFmpeg 软解 | 不承诺 |
| WVC1 | `..._VIDEO_WVC1` @23 | 设备相关 | WMV/ASF 待验证 | 未列 | @23+ | FFmpeg 软解 | P2 |
| RV30/RV40 | `..._VIDEO_RV30/RV40` @23 | 设备相关 | RM/RMVB @23 | 未列 | @23+ | FFmpeg 软解 | P2/API23+ |
| MJPEG | `..._VIDEO_MJPEG` @22 | 设备相关 | AVI @22 | 未列 | @22+ | FFmpeg 软解 | P2 |
| MSVIDEO1 | `..._VIDEO_MSVIDEO1` @22 | 设备相关 | MKV/AVI @22 | 未列 | @22+ | FFmpeg 软解 | P2 |
| DVVIDEO | `..._VIDEO_DVVIDEO` @23 | 设备相关 | 未列 | 未列 | @23+ | FFmpeg 软解 | P2；**不是 Dolby Vision** |
| AVS3 | 无 | 无 | 无 | 无 | 无 | FFmpeg + libuavs3d（软解） | P2/M3；K-27 |
| Cinepak/MPEG1/RAWVIDEO | @23/@24 | 设备相关 | 未列/AVI 待验证 | 未列 | 极少 | FFmpeg | 长尾 |

### 1.3 音频编码矩阵

| 编码 | 解码 MIME（@since） | 官方解封装容器（基线） | AVPlayer 音频表 | 结论/降级 |
|---|---|---|---|---|
| AAC | `AUDIO_AAC` @9 | MP4/M4A/TS/MKV/AVI/3GP/FLV/RM | m4a/aac 及 MP4/MKV/TS 内 | M1 主路径；AAC-LC/HE/HEv2 设备相关 |
| MP3 | `AUDIO_MPEG` @10 | 几乎所有容器 | mp3 及 MP4/MKV/TS 内 | M1 主路径 |
| FLAC | `AUDIO_FLAC` @10 | FLAC、WAV；MKV 未列 | flac | M1 音频；MKV+FLAC 不承诺 |
| Vorbis | `AUDIO_VORBIS` @10 | OGG、WMA(22+) | ogg（官方写 VORBIS） | M1 音频 |
| Opus | `AUDIO_OPUS` @11 | MKV 已列；OGG 未列（OGG 官方只写 Vorbis） | 未列 | 不承诺；MKV+Opus 需实测/C |
| APE | `AUDIO_APE` @12 | APE | ape | M1 音频 |
| AMR-NB/WB | `AUDIO_AMR_NB/WB` @11 | AMR/3GP | amr | M1 音频 |
| G711mu/A | `AUDIO_G711MU` @11 / `G711A` @20 | WAV | 未列 | 长尾 |
| ALAC | `AUDIO_ALAC` @22 | MP4/M4A/MKV @22 | 未列 | 不承诺；@22+ 探测 |
| AC3 | `AUDIO_AC3` @22 | M4V/RM @22/23；MP4/TS/MKV 基线未列 | 未列 | **不承诺**；华为消费者页称部分设备支持，实测 |
| EAC3 | `AUDIO_EAC3` @22 | 基线未列 | 未列 | **不承诺**；华为支持页明确不支持（版权） |
| DTS | `AUDIO_DTS` @23 | MP4/TS/MKV/AVI/WAV/DTS @23 | 未列 | 不承诺；FFmpeg 软解兜底 |
| TrueHD | `AUDIO_TRUEHD` @23 | MP4/fMP4/TS/MKV @23 | 未列 | 不承诺；Atmos 元数据不承诺 |
| WMA V1/V2/PRO | `AUDIO_WMAV1/V2/WMAPRO` @22 | WMV/WMA @22 | 未列 | 不承诺；版权/设备 |
| DVAUDIO/COOK/TWINVQ/ILBC/GSM | @22/@23 | WMV/RM/WAV 等 | 未列 | 长尾 |
| AudioVivid | `AUDIO_VIVID` @11 | 基线未列 | 未列 | P2/M3；解码≠输出链路（A-12） |

> 官方 AVCodec 表补充：API23 起支持 TWINVQ、ILBC、TRUEHD、DVAUDIO、DTS、COOK；音频编码器仅 AAC/FLAC/MP3/G711mu。AVPlayer 的 ogg 官方只写 VORBIS，不能把 Opus 写进 ogg 支持承诺。

### 1.4 像素格式、bit depth 与 HDR

| 项 | 事实 | 影响 |
|---|---|---|
| `OH_AVPixelFormat` | YUVI420/NV12/NV21/SURFACE_FORMAT/RGBA（@9）、RGBA1010102（@20）；**无 P010** | Buffer 模式 10-bit 只能查 capability；Surface 模式不透明 |
| P010 | 仅 `OH_NativeBuffer`/PixelMap/ImageEffect/相机 | 不能配置给 `OH_VideoDecoder_Configure` |
| HEVC profile | MAIN/MAIN_10/MAIN_STILL/Main10 HDR10/HDR10+（后两者 @14 deprecated） | Main10 可探测；HDR10/10+ 不用 profile 承诺 |
| VVC profile | MAIN_10/12/… @15 | 与 MIME @12 不同步，需门控 |
| HDR 内容枚举 | `media.HdrType` 仅 NONE/VIVID @12；Native `OH_Core_HdrType` 仅 NONE/VIVID @18 | **没有官方 HDR10/HLG 内容枚举** |
| HDR 显示枚举 | `hdrCapability.HDRFormat`：HLG/HDR10/HDR_VIVID/AIHDR(@24)；`display.hdrFormats` @11 | 只说明屏幕支持，不等于应用可输出 HDR |
| HDR Vivid 轨标记 | `OH_MD_KEY_VIDEO_IS_HDR_VIVID` @11（mux/demux） | 只标 Vivid，不标 HDR10/HLG |
| HDR 静态元数据 | `COLOR_PRIMARIES`/`TRANSFER_CHARACTERISTICS`（PQ=16/HLG=18）/`MATRIX_COEFFICIENTS`/`RANGE_FLAG` @10；仅 H.265 轨道 | 可在 Native demux 探测 HDR10/HLG；AVPlayer 不暴露 |
| 10-bit 输出 | `RGBA1010102` @20；Surface 内部 P010/HEBC 不保证可读 | Native 读取回/后处理仅 SDR/8-bit 承诺 |

### 1.5 不支持矩阵与降级路径

| 场景 | M1 行为 | M2/M3 行为 | 降级 |
|---|---|---|---|
| 本地 AVI/WMV/RMVB/ASF/VOB | 明确“不支持该容器”，给原因/替代 | B（按 API/容器）或 C | C 软解；仍失败→提示 |
| 本地 3GP/M4V/MOV | 不支持（MOV 待验证） | B @22（3GP/M4V）/ C（MOV 待验证） | C |
| AV1/VP9/VVC | 不支持 | C（FFmpeg demux + 软解/OHCodec） | 软解；性能不足→停止 |
| AVS3 | 不支持 | P2/C 实验 | libuavs3d |
| AC3/EAC3/DTS/TrueHD/ALAC/WMA | 不承诺；有 AAC/MP3 轨则切轨 | B/C 条件支持 | 切 AAC/MP3；PCM；提示 |
| 4K60/10bit 但设备无能力 | 允许 A 尝试，失败给原因 | 选低码率/低分辨率流 | HLS/DASH 降档；本地无法降分辨率 |
| HDR10/HLG 在 SDR 屏 | A 播，系统 tone map | 不做 Native HDR | 不崩溃；标签不虚标 |
| HDR Vivid 在非 Vivid 屏 | A 播，系统处理 | Native 不做 | SDR；标签隐藏 |
| Dolby Vision/HDR10+ | 不承诺 | 实验/透传 | 按 HDR10 基线或拒绝 |
| 损坏/无索引 | 报错/重试 | C 重封装（P2） | 提示“文件损坏/索引缺失” |

### 1.6 格式与协议组合决策表

| 组合 | 判定 | 主要证据 |
|---|---|---|
| MP4 + H.264 + AAC + faststart | A | 官方 AVPlayer 表 |
| MP4 + H.265 + AAC + moov-end over HTTP | A（需 Range/代理） | SDK dataSrc moov 限制；HTTP Range 风险 |
| MKV + H.264 + AAC | A | 官方表 |
| MKV + H.264 + FLAC/Opus/AC3 | 不承诺；实测/B/C | AVPlayer 音频表 + 解封装表 |
| TS + H.264/MPEG2 + AAC/MP3 | A（H.264）；B（MPEG2） | AVPlayer 表；解封装表 |
| AVI + MPEG4 + MP3 | B（API20 基础） | 解封装表 |
| WMV + WMV3 + WMA | B @22 / C | 解封装表 @22 |
| RMVB + RV40 + AAC/AC3 | B @23 / C | 解封装表 @23 |
| HLS + H.264/H.265 + AAC | A | 流媒体表；codec 组合 V |
| DASH + H.264/H.265 + AAC + webvtt | A | 流媒体表；DRM 边界 V |
| HTTP-FLV + H.264 + AAC | A | 流媒体表 + FLV 解封装表 |
| SMB（M2）/RTSP/RTMP（M3） + 任意 | C | 架构基线 |
| DRM/CENC + 任意 | A | 架构基线；B/C 不做 |
| HDR Vivid + 任意 | A | 架构基线 + HDR Vivid 指南 |

## 2. 功能条目

### K-18 容器/格式矩阵与 AVPlayer 边界

- **优先级 / 里程碑**: P0 · M1-C/M1.5
- **验收等级**: C（容器/协议能力依赖设备与系统；模拟器只验功能与错误路径）
- **用户行为**: 打开本地/网络源后，播放器先做快速预检：支持的容器直接起播；不支持的容器给出“容器/编码/协议不支持”的具体原因和替代建议（转封装、换音轨、复制诊断）；不会因为扩展名是 `.mp4` 就假设可播，也不会黑屏或无限转圈。
- **实现方案**:
  - ArkTS `FormatProbe`：按 scheme（fd/file/http/https/smb/rtsp/rtmp/content）分流；本地/HTTP 读取前 64KB（HTTP 用 `Range: bytes=0-65535`，HEAD 仅作提示）；魔数 + 容器头 + 清单头判定；扩展名只作提示。
  - `EngineRouter`：`MP4/MKV/TS/音频容器 + HLS/DASH/FLV` → A；`AVI/FLV/MPEG-PS`（API20 基础）或 `WMV/RMVB/3GP/M4V`（@22/@23）→ B 候选；`SMB`（M2）/`RTSP/RTMP`（M3）或 B 不可用 → C；未知源默认 A，A `prepare()` 失败后再按阶段闸门回退。
  - 本地一律 `fdSrc`/`fd://`；Picker/相册 URI 先复制到沙箱并 `fs.open` 取 FD；禁止把 `file://` 路径直接交给 AVPlayer。
  - 网络鉴权/headers 用 `media.createMediaSourceWithUrl(url, headers)` + `setMediaSource`；HLS 本地 m3u8 用 `setMimeType(APPLICATION_M3U8)`。
- **HarmonyOS API**:
  - `media.AVPlayer.url` @9、`fdSrc` @9、`dataSrc` @10；`media.createMediaSourceWithUrl(url, headers?)` @12；`createMediaSourceWithFd`/`createMediaSourceWithDataSource` @26；`MediaSource.setMimeType(AVMimeTypes.APPLICATION_M3U8)` @12；`MediaSource.setMediaResourceLoaderDelegate` @18；`setMediaSource(src, strategy?)` @12。
  - Native：`OH_AVSource_CreateWithURI` @10（**仅 HTTP progressive，不支持 HLS/DASH**）、`CreateWithFD` @10、`CreateWithDataSource` @12、`CreateWithDataSourceExt` @20；`OH_AVDemuxer_CreateWithSource` @10。
  - 权限：`ohos.permission.INTERNET`（system_grant，@9，所有网络 URL 必需）；本地 FD 无额外权限；不申请 `READ_IMAGEVIDEO`/`READ_AUDIO`。
  - 错误码：`5400102` 状态不允许、`5400106` 格式不支持、`5400103`/`5411001..5411012` IO/网络/TLS/明文、`5400104` 超时、`5400105` 服务死亡；Native `AV_ERR_UNSUPPORTED_FORMAT=11`、`AV_ERR_UNSUPPORT=9`。
- **最佳实践**:
  - 先注册 `stateChange`/`error` 再设源；`prepare()` 前不调用 play/seek；同一 FD 不能同时给 AVPlayer/AVMetadataExtractor/AVImageGenerator。
  - 不要用 `OH_AVSource_CreateWithURI` 探测 HLS/DASH；不要用扩展名判容器；未知源默认 A；探测缓存带 `sdkApiVersion + model + build`。
  - HTTP 预检与播放使用不同连接/FD；预检超时 1.5s，失败按 unknown 走 A；不要因探测失败拒绝播放。
  - 官方 DRM 解封装只列 mp4（H.264/AAC）与 mpeg-ts（H.264/AAC）；其他容器/编码的 DRM 不承诺，命中 pssh/EXT-X-KEY/ContentProtection 时只 A 并交 01/K-17。
- **最新特性**: API19 多码率 HTTP-FLV `createMediaSourceWithStreamData`；API20 `OH_AVSource_CreateWithDataSourceExt`；API23 `enableOfflineCache`；API26 播放列表 `getMediaSources`/`MediaSource.getID`、`TrackSelectionFilter`。以上全部运行时门控，M1 不依赖。
- **动效 / 视觉 / 触觉**: N/A（本域无 UI 动画）；不支持弹窗/错误态的动效由 06/90 定义。
- **失败 / 降级**: A `prepare` 5400106 → B/C 阶段闸门（M2 前只提示）；B 打不开 → C 或“不支持”；DRM/HDR Vivid → 禁止 B/C；任何失败不无限重试；错误原因必须区分“容器不支持/编码不支持/协议不支持/网络/权限/DRM”。
- **性能预算**: 本地头嗅探、网络预检、探测缓存与预检给首帧增加的耗时按 [92 §6.1 K-02](92-performance.md#61-播放内核-k-01k-1701-playback-enginemd)。
- **测试与验收**: E：30 个伪造/真实源（错误扩展名、m3u8、mpd、flv、avi、wmv、rmvb、vob、空文件、损坏头）验证路由表、错误文案、取消打开；D：逐设备记录 A/B/C 对每个容器的真实结果；通过：不崩溃、原因正确、无 FD 泄漏。
- **风险 / Spike**: AVDemuxer 容器覆盖（API20 vs 22/23）；DASH 完整边界；MOV/M4V/3GP 未在官方表；WebM 明确不支持；HTTP Content-Type 不可信；本地 `file://` 被官方禁止；代理 Range。

### K-19 视频编码矩阵

- **优先级 / 里程碑**: P0 · M1-C/M1.5
- **验收等级**: C（解码器/解封装/硬解逐设备；模拟器只验 1080p30 H.264 软解）
- **用户行为**: 常见 H.264/H.265 视频直接播放；设备支持时优先硬解；不支持的编码（AV1/VP9/VVC/AVS3/VC1/WMV3/RV40 等）明确提示“设备/播放内核不支持该视频编码”，而不是花屏、黑屏或假装播放；信息面板显示实际 `codec_mime`/profile/分辨率（能取到时）。
- **实现方案**:
  - Engine A：AVPlayer 自动解封装/解码；应用不能强制硬/软。用 `getTrackDescription()` 在 prepared 后取 `MD_KEY_CODEC_MIME`、宽高、帧率、`hdr_type`，用于诊断与信息面板。
  - Engine B：`OH_AVSource` → `OH_AVDemuxer` 取视频轨 → `OH_VideoDecoder_CreateByMime`（优先 HARDWARE，失败/实例不足再 SOFTWARE）→ `Configure`（WIDTH/HEIGHT/PIXEL_FORMAT/FRAME_RATE/CODEC_CONFIG）→ `SetSurface` → `Prepare/Start` → 喂 sample；seek 后 flush。
  - Engine C：FFmpeg demux → OHCodec 同 B；无 OHCodec 解码器时 FFmpeg 软解（AV1/VP9/VVC/AVS3/VC1/WMV3/RV40），硬解仍直连 OHCodec。
  - 编码矩阵以 §1.2 为准；**不能把 MIME 常量存在当作可播**。
- **HarmonyOS API**:
  - `OH_AVCODEC_MIMETYPE_VIDEO_AVC` @9、`HEVC` @10、`VVC` @12、`AV1/VP9/VP8/RV30/RV40/WVC1/DVVIDEO/RAWVIDEO/MPEG1` @23、`MPEG2/MPEG4_PART2/H263` @17、`VC1/WMV3/MJPEG/MSVIDEO1` @22、`CINEPAK` @24。
  - `OH_AVCodec_GetCapability(mime,false)` @10、`GetCapabilityByCategory(...,HARDWARE/SOFTWARE)` @10、`IsHardware` @10、`GetMaxSupportedInstances` @10、`GetSupportedProfiles` @10、`GetSupportedLevelsForProfile` @10、`AreProfileAndLevelSupported` @10、`GetVideoSupportedPixelFormats` @10、`GetVideoWidthRange/HeightRange/FrameRateRange` @10、`AreVideoSizeAndFrameRateSupported` @10。
  - `OH_VideoDecoder_CreateByMime` @9、`Configure` @9、`SetSurface` @9、`Prepare/Start/Flush/Reset` @9、`PushInputBuffer` @11、`RenderOutputBufferAtTime` @12、`GetOutputDescription` @9。
  - `OH_MD_KEY_CODEC_MIME` @9、`WIDTH/HEIGHT/FRAME_RATE/PIXEL_FORMAT/PROFILE` @9、`CODEC_CONFIG` @10、`MAX_INPUT_SIZE` @9、`VIDEO_SAR` @12、`ROTATION` @9。
  - 无权限；设备限制：解码器是否存在、profile/level、实例数、热/带宽；错误码 `AV_ERR_UNSUPPORT=9`、`AV_ERR_INVALID_VAL=3`、`AV_ERR_UNSUPPORTED_FORMAT=11`、`AV_ERR_VIDEO_UNSUPPORTED_COLOR_SPACE_CONVERSION=301`。
- **最佳实践**:
  - 先 `GetCapability` 预过滤，最终以 `CreateByMime`/`Configure` 成功为准；按 name 创建可绕过“推荐解码器”但增加兼容风险。
  - 配置宽高必须是码流真实宽高（对齐要求查 `GetVideoWidthAlignment/HeightAlignment` @10）；`CODEC_CONFIG` 必须带 SPS/PPS/VPS；不要用显示尺寸代替编码尺寸。
  - Surface 模式零拷贝优先；Buffer 模式只在需要读回/后处理时使用，并查像素格式；不要在回调线程阻塞。
  - 信息面板只显示能证明的字段；AVPlayer 不暴露实际硬/软，不能写“正在硬解”。
- **最新特性**: API22 新增 VC1/WMV3/MJPEG/MSVIDEO1 MIME 与 `GetVideoSupportedNativeBufferFormats`；API23 新增 AV1/VP9/VP8/RV30/RV40/WVC1/DVVIDEO/RAWVIDEO/MPEG1；API24 新增 Cinepak/GetCapabilityList/IsSecure；API26 新增解码顺序输出等。全部按 `OH_GetSdkApiVersion()`/weak symbol 门控。
- **动效 / 视觉 / 触觉**: N/A（信息面板标签由 06 定义；编码不支持的错误态由 06/90 定义）。
- **失败 / 降级**: 硬解创建/Configure 失败 → 销毁 → 软解一次 → 仍失败报“设备不支持该编码”；VP9/AV1/VVC 在 A/B 不可用时 → C 软解（若已集成）→ 否则提示；HEVC Main10 不支持 → 不能播 10-bit，提示而非输出绿屏；4:4:4/12-bit/Interlaced 等极端 profile → 拒绝并说明。
- **性能预算**: 1080p30 H.264 软解的整机 CPU 按 [PB-DEC-02](92-performance.md#33-全场景预算总表目标--护栏--失败) 的整机分量（未验收）。4K60 HEVC 硬解播放的通用掉帧率按 [PB-FRAME-03](92-performance.md#33-全场景预算总表目标--护栏--失败)（D 未验收）。4K30 HEVC 软解不承诺。1080p Buffer 模式额外一次拷贝预算 ≤3ms/帧，解码实例预留 1 个给系统或预览。
- **测试与验收**: E：H.264 Baseline/Main/High 8-bit 1080p30（MP4/MKV/TS），错误编码/损坏码流/4:4:4/High10；D：HEVC Main/Main10、4K60、AV1/VP9/VVC/MPEG2/MPEG4/VC1/WMV3/RV40/MJPEG、10-bit、HDR；通过：无崩溃/花屏、错误可解释、信息面板与码流一致。
- **风险 / Spike**: HEVC 在基线解封装表缺失（厂商 RP）；AV1/VP9/VVC 解码器存在但解封装未列；10-bit Buffer 像素格式；HDR10/10+ profile deprecated；DVVIDEO 与 Dolby Vision 混淆；硬解实际能力与 capability 不一致；热降频。

### K-20 音频编码矩阵

- **优先级 / 里程碑**: P0 · M1-C/M1.5
- **验收等级**: C（解码器/解封装/输出链路逐设备；模拟器只验 AAC/MP3 伴随 1080p30 H.264）
- **用户行为**: 打开带多音轨的视频时，默认选设备可解的首选音轨（AAC/MP3 优先），记忆用户选择；可能不支持的音轨（EAC3/DTS/TrueHD/AC3/WMA/ALAC/Opus/AudioVivid；设备/容器支持时除外）给出“该音轨编码不支持/无解码器”，可切换到其他音轨；绝不因为音轨失败而黑屏或崩溃。
- **实现方案**:
  - Engine A：AVPlayer 解封装/解码/输出；`getTrackDescription()` 取 `MD_KEY_CODEC_MIME`、`MD_KEY_AUD_CHANNEL_COUNT`、`MD_KEY_AUD_SAMPLE_RATE`、`MD_KEY_LANGUAGE`；`selectTrack(index)` 切换；应用拿不到 PCM。
  - Engine B/C：`OH_AudioCodec_CreateByMime` → `Configure`（采样率/声道/采样格式）→ `Start` → 解码 PCM → OHAudio `AudioRenderer`（04）；不支持时切轨/降级，不可静默失败。
  - 音频矩阵以 §1.3 为准；容器内音轨编码必须以 `codec_mime` 为准，不能按容器猜。
- **HarmonyOS API**:
  - `AVPlayer.getTrackDescription()` @9、`selectTrack(index)` @12、`deselectTrack` @12、`getSelectedTracks` @12、`getCurrentTrack(MediaType)` @26；`MediaDescriptionKey.MD_KEY_CODEC_MIME` @8、`MD_KEY_AUD_CHANNEL_COUNT`/`AUD_SAMPLE_RATE` @8、`MD_KEY_LANGUAGE` @12、`MD_KEY_TRACK_NAME` @12。
  - `OH_AVCODEC_MIMETYPE_AUDIO_AAC` @9、`MPEG`/`FLAC`/`VORBIS` @10、`OPUS`/`AMR_NB`/`AMR_WB`/`G711MU`/`VIVID` @11、`APE` @12、`G711A` @20、`ALAC`/`AC3`/`EAC3`/`WMAV1`/`WMAV2`/`WMAPRO`/`GSM`/`GSM_MS` @22、`TWINVQ`/`ILBC`/`TRUEHD`/`DVAUDIO`/`DTS`/`COOK` @23。
  - `OH_AVCapability_GetAudioSupportedSampleRates` @10、`GetAudioChannelCountRange` @10、`IsHardware` @10、`GetMaxSupportedInstances` @10；`OH_MD_KEY_AUD_SAMPLE_RATE` @9、`AUD_CHANNEL_COUNT` @9、`AUDIO_SAMPLE_FORMAT` @9、`AAC_IS_ADTS` @10、`CHANNEL_LAYOUT` @10、`AUDIO_OBJECT_NUMBER`/`AUDIO_VIVID_METADATA` @11。
  - 无权限；设备限制：解码器、采样率/声道、输出设备（HDMI/eARC 见 04/A-11）；错误码 `AV_ERR_UNSUPPORT=9`、`AV_ERR_UNSUPPORTED_FORMAT=11`、`AV_ERR_INVALID_VAL=3`。
- **最佳实践**:
  - 选轨顺序：用户记忆 > 设备可解 > AAC/MP3 > 原语言 > 第一条；选轨前查 `codec_mime`，不要只按语言/声道。
  - 切轨前记录原轨，失败回滚；切轨后重锁时钟/清空音频队列（01/03/04）；不要并发多次 `selectTrack`。
  - 设备支持 AC3 不代表支持 EAC3（两者 MIME 不同，EAC3 在华为消费者支持页被列为不支持）；不要用 AC3 可播推断 EAC3/Atmos；DTS/TrueHD 不支持时优先切 AAC/MP3 轨，其次 PCM 软解（C），最后静音视频 + 提示。
  - 音频容器（m4a/aac/mp3/ogg/wav/flac/amr/ape）与视频容器分开判断；OGG 只承诺 Vorbis。
- **最新特性**: API22 新增 ALAC/AC3/EAC3/WMA/GSM；API23 新增 DTS/TRUEHD/DVAUDIO/COOK，且部分 OGG 标签（TITLE/ARTIST/ALBUM）可从轨道属性读取；API26 新增 AudioVivid 元数据构建（`native_audio_vivid.h`）。API20 设备不可假设这些存在；运行时 MIME/能力探测。
- **动效 / 视觉 / 触觉**: N/A（音轨选择面板由 06 定义；“AudioVivid”标签只在探测成功时显示，静态无动画）。
- **失败 / 降级**: 无解码器 → 切可解音轨；全部不可解 → 视频静音 + 一次性提示（不反复弹）；解码中途错误 → 重建一次，仍失败切轨；AudioVivid 输出链路不支持 → PCM 立体声；EAC3 不支持 → 切换到 AAC/MP3 或提示。
- **性能预算**: AAC 5.1 解码和 DTS/TrueHD 5.1 软解的 CPU 预算见 [92 §6.2 K-20](92-performance.md#62-格式编码-k-18k-2902-formats-codecsmd)，DTS/TrueHD 未验收。AudioVivid 和对象音频不承诺。音轨切换耗时按 [PB-SWITCH-01](92-performance.md#33-全场景预算总表目标--护栏--失败)，要求无爆音和重复轨。
- **测试与验收**: E：AAC-LC/HE/HEv2、MP3、FLAC、APE、OGG Vorbis、WAV/AMR 单轨与多轨容器；错误/损坏音轨；切轨 100 次；D：AC3/EAC3/DTS/TrueHD/ALAC/WMA/Opus/AudioVivid × 设备/接收机；通过：无崩溃、选轨正确、失败可解释、无双重播放。
- **风险 / Spike**: 官方解封装表未列 AC3/EAC3 于 MP4/TS/MKV；EAC3 华为支持页明确不支持；AC3 历史设备差异；MKV+FLAC/Opus 未列；DTS/TrueHD/Atmos 元数据；AudioVivid 输出链路；Dolby 专利/许可。

### K-21 10bit/4K60/AV1/VP9/VVC 能力探测与回退

- **优先级 / 里程碑**: P0 · M1-C/M1.5
- **验收等级**: C（全部依赖设备；模拟器只验 1080p30 H.264）
- **用户行为**: 设置/诊断页显示“本机解码能力”（H.264/H.265 硬解、Main10、最大分辨率/帧率、AV1/VP9/VVC 是否存在）；打开 4K60/10bit/AV1/VP9/VVC 片源时，能播则播，不能播给出具体原因并尝试降级（HLS/DASH 降码率/分辨率；本地无法降分辨率则提示）；不承诺“所有 4K60 都能播”。
- **实现方案**:
  - Native `CapabilityService`（NAPI）：候选视频 MIME 列表（§1.2）→ `OH_AVCodec_GetCapability`/`GetCapabilityByCategory(HARDWARE/SOFTWARE)` → `IsHardware`、`GetName`、`GetMaxSupportedInstances`、`GetSupportedProfiles`/`GetSupportedLevelsForProfile`、`GetVideoWidthRange/HeightRange`、`GetVideoFrameRateRangeForSize`、`AreVideoSizeAndFrameRateSupported`、`GetVideoSupportedPixelFormats`；音频同理。
  - 缓存键：`model + sdkApiVersion + buildVersion + abi + appVersion + schema`；版本升级失效；探测在 TaskPool/native worker，不阻塞首帧。
  - 回退：A 预检失败 → HLS/DASH 选低分辨率/非 HDR/非 AV1  rendition；本地 A 尝试失败 → C 软解（AV1/VP9/VVC，若集成）→ 仍失败提示；Native 硬解失败 → 软解一次 → 失败提示。
  - 4K60 判定：`AreVideoSizeAndFrameRateSupported(cap,3840,2160,60)` + profile/level（HEVC ≥5.1，具体以 capability 为准）+ 实例/热预算；不满足则选择 4K30/1080p60 或提示。
- **HarmonyOS API**:
  - 上述 capability API 均 @10（`IsFeatureSupported`/`GetFeatureProperties` @12；`GetVideoSupportedNativeBufferFormats` @22；`IsSecure`/`GetCapabilityList` @24）。
  - `OH_GetSdkApiVersion()` @10（`deviceinfo.h`）；ArkTS `deviceInfo.sdkApiVersion` @6；`canIUse('SystemCapability.Multimedia.Media.CodecBase')` 只查 SysCap，不查解码器。
  - 流选择：`PlaybackStrategy.preferredWidth/Height` @12、`preferredHdr` @12、`setBitrate` @9、`availableBitrates` @9、`selectTrack(index, SwitchMode)` @12（DASH；HLS 视频轨切换 @24）；API26 `TrackSelectionFilter`（`preferredVideoMimeTypes`、`maxVideoResolution`、`maxVideoFrameRate`、`max/minVideoBitrate`）。
  - 错误码：`AV_ERR_UNSUPPORT=9`、`AV_ERR_UNSUPPORTED_FORMAT=11`、`AV_ERR_INVALID_VAL=3`、`AV_ERR_VIDEO_UNSUPPORTED_COLOR_SPACE_CONVERSION=301`；ArkTS `5400106`。
- **最佳实践**:
  - 探测是预过滤，不是保证；最终以实际 `Create/Configure` 或 AVPlayer `prepare` 为准；预留 1 个解码实例给系统/预览。
  - API20 设备不要直接引用 @22/@23 的 MIME 常量符号；用 weak symbol 或 `dlopen/dlsym`，符号不存在则跳过候选；ArkTS 新 API 用 `typeof`/`sdkApiVersion` 门控。
  - 10-bit：查 HEVC `HEVC_PROFILE_MAIN_10`；4K60：同时查分辨率/帧率/level/实例；AV1/VP9/VVC：先查解码器，再确认解封装/AVPlayer 是否支持该容器（基线未列，需实测）。
  - API26 `TrackSelectionFilter` 主要作用于多轨/流媒体（HLS/DASH）的轨道选择；本地单轨文件没有可选轨，不能靠它“降分辨率/换 codec”；本地只能提示或转码。
  - 不要因为一次探测失败就永久禁用；记录失败原因，设置页可“重新探测”。
- **最新特性**: API22 新增 `GetVideoSupportedNativeBufferFormats`；API23 新增 AV1/VP9/VP8/RV40 等；API24 新增 `GetCapabilityList`/`IsSecure`；API26 新增 `TrackSelectionFilter`（可按 codec/resolution/fps/bitrate 选轨）与解码顺序输出。低版本设备用逐 MIME 探测 + 手动选轨替代。
- **动效 / 视觉 / 触觉**: N/A（能力矩阵表格/标签由 06/92 定义；探测过程不显示进度动画，避免误导）。
- **失败 / 降级**: 解码器不存在 → 切低档/软解/提示；4K60 不支持 → 4K30/1080p60；10-bit 不支持 → 8-bit 版本（若源只有 10-bit 则提示）；AV1/VP9/VVC 不支持 → H.264/H.265 转码版本或外部播放器；软解性能不足 → 停止并提示，不无限卡顿。
- **性能预算**: 全量能力探测、缓存命中、探测内存和缓存文件大小按 [92 §6.1 K-12](92-performance.md#61-播放内核-k-01k-1701-playback-enginemd)。4K60 硬解播放的通用掉帧率按 [PB-FRAME-03](92-performance.md#33-全场景预算总表目标--护栏--失败)（D 未验收）。4K30 HEVC 软解及 AV1/VP9 4K 软解均不承诺。
- **测试与验收**: E：探测逻辑/缓存/降级路径/错误文案；伪造 capability 桩；D：4K60/Main10/AV1/VP9/VVC × 手机/平板/折叠/2in1；通过：不崩溃、判定与实测一致、降级可解释、无虚假“支持”。
- **风险 / Spike**: 4K60/10bit 无官方逐机型表；AV1/VP9/VVC 解封装缺失；capability 与实际解码器不一致；新符号 API20 链接失败；热降频/功耗；软解性能。

### K-22 HDR10/HLG 识别、元数据与回退

- **优先级 / 里程碑**: P0 · M1-C/M1.5
- **验收等级**: C（HDR 全链路依赖设备/屏幕；模拟器 SDR）
- **用户行为**: HDR10/HLG 片源在支持 HDR 的屏幕上正确显示（不过曝/不发灰）；SDR 屏由系统 tone map，不出现严重偏色；信息面板只在有证据时显示“HDR/HDR10/HLG”，不把 SDR 标成 HDR；HDR/SDR 切换不闪白/不亮度泵。
- **实现方案**:
  - 内容识别优先级：① Native `OH_AVSource_GetTrackFormat` 读 `OH_MD_KEY_TRANSFER_CHARACTERISTICS`（PQ=16/HLG=18）、`COLOR_PRIMARIES`（BT2020=9）、`MATRIX_COEFFICIENTS`、`RANGE_FLAG`、`PROFILE`（仅 H.265）；② 容器解析（MP4 `colr/mdcv/clli`、MKV `Colour/MasteringMetadata`）；③ `AVMetadataExtractor.hdrType` 只能判 VIVID/NONE，不能区分 HDR10/HLG；④ 最后才用“疑似 HDR”提示。
  - Native 探测依赖 AVDemuxer 能打开该容器/HEVC 轨；官方基线解封装表未列 HEVC，打不开时退化到容器解析或标“HDR/未知”，不得因此拒绝 AVPlayer 播放。
  - 显示能力：`display.getDefaultDisplaySync().hdrFormats` @11（HLG/HDR10/VIVID/AIHDR）；`colorSpaces` @11；`getBrightnessInfo` @22 仅诊断。
  - 路由：HDR10/HLG 走 A（AVPlayer 系统链路）；Native B/C 只做 SDR，不承诺 HDR；SDR 屏优先选 HDR 流的 SDR rendition（HLS/DASH `preferredHdr=false`），单 HDR 本地文件由系统 tone map。
  - 不做应用侧 tone mapping shader；不重复 tone map；不在 SDR 屏强行输出 PQ 信号。
- **HarmonyOS API**:
  - `display.getDefaultDisplaySync(): Display` @9；`Display.hdrFormats: Array<hdrCapability.HDRFormat>` @11；`Display.colorSpaces` @11；`hdrCapability.HDRFormat` @11（`VIDEO_HLG=1`、`VIDEO_HDR10=2`、`VIDEO_HDR_VIVID=3`、`VIDEO_AIHDR=8` @24）。
  - `media.HdrType` @12 仅 `AV_HDR_TYPE_NONE/AV_HDR_TYPE_VIVID`；`AVMetadata.hdrType` @12；`MediaDescriptionKey.MD_KEY_HDR_TYPE` @12（官方文档把值类型写成 string、描述写成“视频轨类型”，疑似笔误；不要按枚举解析，以 `AVMetadata.hdrType` 为准）；`AVMetadataExtractor.tracks` @20；`MD_KEY_ORIGINAL_WIDTH/HEIGHT` @21。
  - Native：`OH_MD_KEY_TRANSFER_CHARACTERISTICS`/`COLOR_PRIMARIES`/`MATRIX_COEFFICIENTS`/`RANGE_FLAG` @10（仅 H.265 轨道）；`OH_MD_KEY_PROFILE` @9（仅 H.265）；`OH_AVFormat_GetIntValue` @9；`OH_MD_KEY_VIDEO_IS_HDR_VIVID` @11。
  - `display.getBrightnessInfo(displayId)` @22（`sdrNits`/`currentHeadroom`/`maxHeadroom`，仅诊断）；`window.setWindowColorSpace` @9 只支持 SDR 色域，不能打开 HDR。
  - 无权限；设备限制：屏幕 HDR、解码器、系统合成/显示链路；错误码：AVPlayer 5400106/5400102；Native CSC 301。
- **最佳实践**:
  - `hdrFormats` 存在 ≠ 应用可输出 HDR（R-34-2）；必须真机看实际亮度/色彩；不要用 `setWindowColorSpace` 打开 HDR。
  - 不要在 HDR 内容上叠加高亮 UI/大面积白色遮罩；全屏时降低/隐藏 OSD，避免系统额外 tone map。
  - HDR→SDR 切换硬切 1 帧 blackout，禁止亮度渐变动画；截图/录屏受 HDR/DRM 限制（P-14）。
  - 信息面板显示“HDR（类型未确认）”而不是猜 HDR10/HLG；只有 Native 探测到 transfer/primaries 才写具体类型。
- **最新特性**: API22 `getBrightnessInfo`；API24 `VIDEO_AIHDR`；API26 `OH_COLORSPACE_BT2020_LOG_FULL/LIMIT`（HDR Vivid log 传输，待验证）。社区所称 HarmonyOS 7 自动 tone mapping/HDR 管线无官方 API 证据，标 V。
- **动效 / 视觉 / 触觉**: HDR/SDR 切换硬切，无亮度动画；HDR 标签静态；错误提示动效由 06/90 定义；无触觉。
- **失败 / 降级**: 屏幕不支持 HDR → SDR/系统 tone map；系统仍过曝/偏色 → 提示“当前屏幕 HDR 效果受限”；HDR10/HLG 识别失败 → 标“HDR/未知”或隐藏；Native 播 HDR → 拒绝或 CSC 到 BT709（301 则拒绝）；不崩溃。
- **性能预算**: HDR 探测、HDR/SDR 切换与拷贝限制按 [92 §6.2 K-22](92-performance.md#62-格式编码-k-18k-2902-formats-codecsmd)，不每帧查询 display 或 brightness。4K60 HDR10/HLG 的掉帧率按 [PB-DEC-04](92-performance.md#33-全场景预算总表目标--护栏--失败) 的掉帧分量（D 未验收）。
- **测试与验收**: E：SDR 模拟器验证探测为空、SDR 降级、标签不虚标、错误路径；D：HDR10/HLG × SDR/HDR 手机/平板/折叠/2in1/外接 HDMI；测试图（灰阶/色块/亮度）；通过：无过曝/黑位丢失/偏色，标签与链路一致。
- **风险 / Spike**: 无官方 HDR10/HLG 内容枚举；tone mapping 质量不可控；`hdrFormats` 不等于应用输出；HDR10+ 动态元数据；DV；外接屏热插拔；功耗。

### K-23 HDR Vivid 路由

- **优先级 / 里程碑**: P1 · M2
- **验收等级**: C（设备/显示链路依赖；真机 D 未验收；模拟器 SDR）
- **用户行为**: 打开 HDR Vivid 片源时，若设备/屏幕支持则用 AVPlayer 播放并显示“HDR Vivid”标识；不支持时正常 SDR 播放并提示“当前设备不支持 HDR Vivid，已按 SDR 播放”；不在 Native 引擎承诺 Vivid；不把普通 HDR10 标成 Vivid。
- **实现方案**:
  - 识别：`AVMetadataExtractor.fetchMetadata().hdrType == AV_HDR_TYPE_VIVID`（@12）；Native 用 `OH_AVSource_GetTrackFormat` + `OH_MD_KEY_VIDEO_IS_HDR_VIVID`（@11，值 1）。
  - 路由：**强制 Engine A**；SMB/RTSP 源经 LAN HTTP 代理以 HTTP 形式提供给 A（代理只做传输，不解密/不转码；仅当容器本身是 MP4/MKV/TS 时可行，AVI/WMV 等走 C 且不承诺 Vivid）；B/C 不承诺 Vivid。
  - 选流：HLS/DASH 多码率时 `PlaybackStrategy.preferredHdr=true`（@12）优先 HDR 流；本地单文件无需设置。
  - 显示：`display.hdrFormats` 包含 `VIDEO_HDR_VIVID` 才显示 Vivid 标识；否则只播 SDR/系统处理。
  - Native fallback（仅研究）：`OH_MD_KEY_VIDEO_DECODER_OUTPUT_COLOR_SPACE=OH_COLORSPACE_BT709_LIMIT`（@12，Surface 模式，Configure 前）可把 Vivid 转 BT709；不支持返回 301；不作为 M2 承诺。
- **HarmonyOS API**:
  - `OH_MD_KEY_VIDEO_IS_HDR_VIVID` @11（mux/demux，int32_t）；`media.HdrType.AV_HDR_TYPE_VIVID` @12；`AVMetadata.hdrType` @12；`MD_KEY_HDR_TYPE` @12（值类型/语义见 K-22 备注）。
  - `PlaybackStrategy.preferredHdr` @12；Native `OH_AVPlaybackStrategy_SetPreferredHdr` @23；`OH_AVPlayer_SetPlaybackStrategy` @23。
  - `display.Display.hdrFormats` @11；`hdrCapability.HDRFormat.VIDEO_HDR_VIVID=3` @11；`AVCastController.getSupportedHdrCapabilities()` @19（投屏远端）。
  - `OH_MD_KEY_VIDEO_DECODER_OUTPUT_COLOR_SPACE` @12（仅 `OH_COLORSPACE_BT709_LIMIT`）；`OH_MD_KEY_COLOR_PRIMARIES/TRANSFER_CHARACTERISTICS/MATRIX_COEFFICIENTS/RANGE_FLAG` @10；`OH_AVErrCode 301`。
  - 无权限；设备限制：Vivid 解码器 + 屏幕 + 系统合成链路 + 内容认证；错误码 5400106/301。
- **最佳实践**:
  - 官方 HDR Vivid 指南称 AVPlayer 播放步骤与普通播放一致，应用主要做“识别 + 选路 + 显示能力判断”；不要手动设 NativeWindow 色彩空间/HDR 元数据（除非走 Native 研究路径）。
  - HDR Vivid 与 DRM 同时存在 → 只 A；投屏远端 HDR 能力用 `getSupportedHdrCapabilities()` 判断，不匹配则投 SDR。
  - 亮度调整：AVPlayer 无 HDR 亮度 API；页面亮度用 `window.setWindowBrightness`（@9），真正 tone mapping 由系统；不要用 HDR SDK 旧接口（HdrAbility）混用。
  - 不宣传“HDR Vivid 认证/全设备支持”；只在探测成功时显示标识。
  - 封装侧：MP4 的 `OH_MD_KEY_VIDEO_IS_HDR_VIVID` 官方仅对 H.265 可选；不要给 H.264/AV1 写 Vivid 标记。
- **最新特性**: API23 Native playback strategy/preferredHdr；API26 AudioVivid 元数据构建（音频，不是视频）；API26 `OH_COLORSPACE_BT2020_LOG_*`（Vivid log，待验证）；HDR Vivid 内容/设备认证由华为/CUVA 控制。
- **动效 / 视觉 / 触觉**: 标识静态；HDR/SDR 切换硬切 1 帧 blackout；无亮度渐变动画；无触觉。
- **失败 / 降级**: 设备不支持 → SDR/系统处理 + 提示；AVPlayer 仍失败 → 重试一次/换 SDR 流/提示；Native 需要播 Vivid → 拒绝或 CSC 到 SDR（301 则拒绝）；不无限重试；DRM+Vivid 只 A。
- **性能预算**: HDR Vivid 的识别、切换和应用侧拷贝限制按 [92 §6.2 K-23](92-performance.md#62-格式编码-k-18k-2902-formats-codecsmd)。4K60 Vivid 专项掉帧目标 <1%（D 未验收）。功耗和亮度不承诺。
- **测试与验收**: E：识别/SDR 降级/标识不虚标/错误路径；D：Vivid 片源 × 支持/不支持 Vivid 的手机/平板/折叠/2in1/外接；通过：支持设备显示正确、非支持设备可看 SDR、无崩溃、标识真实。
- **风险 / Spike**: Vivid 显示链路/认证；亮度/功耗；Native 不承诺；代理/投屏限制；内容获取；专利/宣传。

### K-24 HDR10+/DV 选择性支持

- **优先级 / 里程碑**: P1 · M2
- **验收等级**: C（设备/片源依赖；真机 D 未验收）
- **用户行为**: 不提供“Dolby Vision/HDR10+ 支持”承诺；遇到 DV/HDR10+ 片源时，能按 HDR10/SDR 基线播放则播，不能则明确提示“该 Dolby Vision/HDR10+ 片源在当前设备不受支持”，不黑屏、不虚假标识；实验开关仅高级用户可见。
- **实现方案**:
  - 容器识别：MP4 `dvcC/dvvC`（DV profile/level）、`mdcv/clli`（HDR10 静态元数据）；HDR10+ 动态元数据在 HEVC SEI（仅诊断，不解析/不重写）；MKV `Colour/MasteringMetadata`。仅用于诊断/能力提示，不作为“支持”证据。
  - 路由：只 A；DV profile 5（无 HDR10 兼容层）→ 拒绝/提示；profile 8.x（HEVC 兼容层）→ 尝试按 HDR10/SDR 播放；HDR10+ → 按 HDR10 基线播放，动态元数据不承诺。
  - 不做全 DV Profile（Out）；不解析/重写动态元数据；不绕过 DRM/HDCP。
- **HarmonyOS API**:
  - 无 Dolby Vision MIME/枚举；`OH_AVCODEC_MIMETYPE_VIDEO_DVVIDEO` @23 是 **DV 摄像机编码（DV25/50/100）**，不是 Dolby Vision，不得混用。
  - `HEVC_PROFILE_MAIN_10_HDR10=3`/`HDR10_PLUS=4` @10，均 **deprecated since 14**；`OH_MD_KEY_PROFILE` @9（仅 H.265）；`TRANSFER_CHARACTERISTICS` PQ/HLG @10；`media.HdrType` 仅 NONE/VIVID @12。
  - `display.hdrFormats` @11 不含 DV/HDR10+；`hdrCapability.HDRFormat` @11 无 DV/HDR10+；`AVCastController.getSupportedHdrCapabilities()` @19 同样无 DV。
  - 无权限；错误码 5400106/5400102/301；HDR10+ 无专用错误码。
- **最佳实践**:
  - 官方文档未出现 Dolby Vision/HDR10+；只按 HDR10 基线处理，产品文案禁止写“支持 Dolby Vision/HDR10+”。
  - 解析 `dvcC/dvvC` 只用于“提示可能不兼容”，不用于自动转码/破解；DV profile 5 直接拒绝，避免绿屏/黑屏。
  - 需要真机 + 授权片源测试；没有证据就隐藏实验开关；不要显示 DV/HDR10+ 徽标。
  - 与 K-22/K-23 的标签互斥：Vivid 标识优先，其次 HDR10/HLG（有证据），DV/HDR10+ 不单独标识。
- **最新特性**: 无官方新 API；HDR10+ profile 自 API14 deprecated；API26 仍无 DV 支持；社区称 HarmonyOS 可播 DV 但无官方文档，标 V，不进入承诺。
- **动效 / 视觉 / 触觉**: N/A；不显示 DV/HDR10+ 动画/徽标；错误提示由 06 定义。
- **失败 / 降级**: DV P5 → 不支持提示；P8 → HDR10/SDR 基线；HDR10+ → HDR10 基线；AVPlayer 报错 → 提示/换 SDR 版本；不崩溃；不无限重试。
- **性能预算**: 容器解析按 [92 §6.2 K-24](92-performance.md#62-格式编码-k-18k-2902-formats-codecsmd)。不增加解码或拷贝，不处理 DV 动态元数据。4K DV 专项掉帧目标 <1%（D 未验收）。
- **测试与验收**: E：DV/HDR10+ 样本识别、拒绝/降级路径、标签不虚标；D：DV P5/P8、HDR10+ × 设备/电视；通过：不崩溃、正确降级、无虚假支持声明。
- **风险 / Spike**: 无官方 DV/HDR10+ 支持；设备/授权差异；动态元数据；专利；用户预期；DV profile 解析安全。

### K-25 不支持格式提示/能力矩阵/claims 口径

- **优先级 / 里程碑**: P0 · M1-C
- **验收等级**: E（错误路径/文案/无障碍/i18n 可模拟器验收）
- **用户行为**: 不支持时看到明确原因（容器/编码/协议/DRM/权限/网络/文件损坏）、可执行的下一步（重试、换音轨、转封装、复制诊断、用其他应用打开）；不会看到“未知错误”或无限加载；设置页有“支持的格式”说明，措辞不夸大。
- **实现方案**:
  - `ErrorMapper`：ArkTS `BusinessError.code` + Native `OH_AVErrCode` → 统一 `PlaybackFailure{category, reason, retryable, evidence}`；结合 `FormatProbe` 的容器/codec 结果生成具体文案。
  - `CapabilityMatrix`：只展示已探测的能力；未探测显示“未知/需播放时检测”；不把 MIME 常量存在当支持。
  - 诊断导出：设备型号/系统版本/ABI/容器/codec/profile/分辨率/帧率/HDR 探测结果/错误链；路径/token/账号脱敏。
- **HarmonyOS API**:
  - ArkTS `media.AVErrorCode`：`AVERR_UNSUPPORT_CAPABILITY=801`、`5400101..5400108`、`5411001..5411012`、`5410002`；`BusinessError`；`on('error')`；`stateChange`。
  - Native `OH_AVErrCode`：`AV_ERR_UNSUPPORT=9`、`AV_ERR_UNSUPPORTED_FORMAT=11`、`AV_ERR_VIDEO_UNSUPPORTED_COLOR_SPACE_CONVERSION=301`、`AV_ERR_DRM_DECRYPT_FAILED=201`、`5411001..5411012`。
  - `AVPlayer.getTrackDescription()` @9 取实际 codec；`AVMetadataExtractor.fetchMetadataWithTimeout(timeoutMs)` @26（低版本 Promise.race + release）；无权限。
- **最佳实践**:
  - 5400106 不重试；5411xxx 可指数退避（最多 3 次，30s/10 次系统内部重试另计）；5400105 服务死亡重建一次；5400107 音频中断恢复由 04 处理。
  - 文案按“用户能做什么”写，不写内部枚举；区分“格式不支持/网络/权限/DRM/文件损坏”；不暴露路径/token；i18n 简中/繁中/英；无障碍 label 完整。
  - claims：只写“支持 MP4/MKV/TS、H.264/H.265、AAC/MP3、HLS/DASH/HTTP-FLV”；其他全部“设备支持时”；禁“全格式/全设备硬解/4K60 全支持/DV/HDR10+”。
- **最新特性**: API26 `fetchMetadataWithTimeout`、`getSeekableTimeRanges`/`getLoadedTimeRanges` 可用于更准确提示；API23 `getPlaybackInfo`；低版本降级。
- **动效 / 视觉 / 触觉**: 错误卡片 200ms fade/slide，reduce motion 时直接显示；触觉轻震一次（可关）；加载/缓冲指示不伪造进度；具体 token 由 90 定义。
- **失败 / 降级**: 错误映射表见 §3.3；无法确定原因 → “无法播放该文件” + 诊断 + 重试；不反复弹窗；不阻塞返回/手势。
- **性能预算**: 错误页渲染、诊断生成和日志大小按 [92 §6.2 K-25](92-performance.md#62-格式编码-k-18k-2902-formats-codecsmd)。错误日志不阻塞 UI。
- **测试与验收**: E：每个错误码/每个不支持格式/断网/权限/TLS/明文/损坏文件/空文件；三语文案/长度/无障碍；通过：原因正确、可操作、无泄漏、无虚假 claims。
- **风险 / Spike**: 错误码到文案的准确性；AVPlayer 错误原因不总是可区分；用户把“设备不支持”误认为应用缺陷；诊断隐私；claims review。

### K-26 faststart/moov/索引/分片容器怪例

- **优先级 / 里程碑**: P0 · M1-C
- **验收等级**: E（本地/HTTP 功能与错误路径可模拟器验收；网络 Range/真机 D）
- **用户行为**: MP4 moov 在末尾、MKV 无 cues、TS 拼接、HLS 分片、fMP4、OGG/AVI/MPG/WMV 无 PTS 等情况下，能播则播；seek 不可用/不精确时明确提示（“该文件索引缺失，仅支持关键帧跳转”），不假装精确；不因容器怪例卡死。
- **实现方案**:
  - `ContainerInspector`：MP4 扫描 `ftyp/moov/mdat` 偏移、`moov` 是否在 `mdat` 前、`pssh`（DRM）、`colr/mdcv/clli`、`dvcC/dvvC`、`hvcC/avcC/av1C/vvcC`；MKV 扫描 EBML `Cues`/`Colour`/`CodecID`；TS 扫描同步字节/PAT/PMT；HLS 解析 `#EXTM3U`/`#EXT-X-KEY`/`#EXT-X-STREAM-INF`/`#EXT-X-BYTERANGE`；DASH 解析 `MPD`/`ContentProtection`/`SegmentTemplate`。
  - 播放策略：MP4 `dataSrc` 若 moov 后置且前置 >10MB → 拒绝并建议本地 FD/代理 Range/重封装；HTTP 无 Range → 预检失败则提示；MKV 无 cues → 只关键帧 seek 或禁用精确 seek；TS 拼接 → 检测 PAT/PMT/时间戳跳变，必要时重封装（C/P2）；OGG seek 按 1s 粒度提示；AVI/MPG/WMV 无 PTS → Engine B 按帧率合成。
  - 分片：HLS/fMP4 由 A 处理；独立 fMP4 文件（init+moof）直接打开 V；DASH 分片由 A。
- **HarmonyOS API**:
  - `AVPlayer.seek(timeMs, SeekMode)` @8；`SEEK_NEXT_SYNC/PREV_SYNC` @8、`SEEK_CLOSEST` @12、`SEEK_CONTINUOUS` @18；`isSeekContinuousSupported()` @18；`getSeekableTimeRanges()`/`getLoadedTimeRanges()` @26；`getPlaybackPosition()` @18。
  - Native `OH_AVDemuxer_SeekToTime(demuxer,ms,SEEK_MODE_NEXT_SYNC/PREVIOUS_SYNC/CLOSEST_SYNC)` @10；`OH_AVDemuxer_ReadSampleBuffer` @11；`OH_AVCodecBufferAttr.pts/flags`；`AVCODEC_BUFFER_FLAGS_INCOMPLETE_FRAME`/`EOS`。
  - `OH_MD_KEY_ENABLE_MOOV_FRONT` @20（封装时 moov 前置）；`OH_MD_KEY_START_TIME`/`TRACK_START_TIME` @12；`OH_MD_KEY_VIDEO_SAR` @12；`MD_KEY_ORIGINAL_WIDTH/HEIGHT` @21；`OH_MD_KEY_ROTATION` @9。
  - 权限：网络 Range 需 INTERNET；无其他；错误码 5400106/5400104/5411003/AV_ERR_UNSUPPORT。
- **最佳实践**:
  - 官方 demuxer 指南明确：MPEG-TS/MPG seek 可能落到非关键帧，需循环读取到关键帧；OGG seek 跳到 1 秒间隔起点，可能有帧误差；seek 只适用于解码参数一致的码流，参数集变化会花屏/卡死；**AVI/MPG/WMV 容器无时间戳，解出的帧可能无 PTS，需按帧率/显示顺序合成**。
  - 不要整文件读入内存；MP4 box 扫描设上限（前 64KB + moov 偏移），防止恶意超大 box；MKV EBML 解析设深度/大小上限。
  - 代理/HTTP 必须支持 Range；否则 moov-end 的 MP4 无法起播；`dataSrc` 的 moov 约束是硬限制。
  - 封装/离线下载时设置 `OH_MD_KEY_ENABLE_MOOV_FRONT=1` 生成 faststart MP4。
- **最新特性**: API26 `getSeekableTimeRanges`/`getLoadedTimeRanges` 让 UI 精确显示可 seek 区间；API20 moov front 封装；API26 `TrackSelectionFilter`；低版本用 `isSeekContinuousSupported` + `seek` 反馈。
- **动效 / 视觉 / 触觉**: 缓冲/seek 指示用确定进度/骨架，不伪造；seek 不可用时按钮置灰 + 说明；动效由 90 定义。
- **失败 / 降级**: moov-end + dataSrc → 拒绝并建议；无 Range → 提示；无 cues → 关键帧 seek/禁用精确；TS 非关键帧 → 循环；OGG 误差 → 说明；参数集变化 → flush/reset/回退 A；损坏 → 停止 + 诊断；不无限读。
- **性能预算**: 容器扫描、TS 扫描与内存上限按 [92 §6.2 K-26](92-performance.md#62-格式编码-k-18k-2902-formats-codecsmd)，不整文件读。容器怪例的 seek 场景参考为本地 <500ms、网络 <1.5s。
- **测试与验收**: E：faststart/non-faststart/moov>10MB、MKV cues/无 cues、TS 拼接、HLS VOD/直播、fMP4、OGG、AVI/MPG/WMV、截断/损坏/空文件、零时长；D：真实网络无 Range/慢盘；通过：不崩溃、seek 行为符合提示、原因正确、无内存暴涨。
- **风险 / Spike**: MKV cues 解析；TS 拼接时间戳；OGG seek 精度；AVI/MPG/WMV 无 PTS；fMP4 独立文件；HTTP Range；恶意容器解析安全；代理实现。

### K-27 AVS3 解码/播放

- **优先级 / 里程碑**: P2 · M3
- **验收等级**: C（无系统 API；需第三方库/真机；不进入 M1/M2）
- **用户行为**: 默认不显示 AVS3 入口；实验开关/诊断页可查看“AVS3 软件解码（实验）”；能播则播，性能不足则明确停止并提示；不承诺 4K/8K AVS3，不宣传“国产标准全支持”。
- **实现方案**:
  - 系统无 AVS3 MIME/AVPlayer 支持；只能 Engine C：FFmpeg demux（AVS3 在 TS/MP4 的封装支持待验证）→ FFmpeg `libuavs3d` 软件解码 → 输出到 Surface/GLES（03）。
  - 构建：FFmpeg `--enable-libuavs3d`，先构建 uavs3d（BSD-3-Clause，Peking University/PCL）；8-bit 默认，10-bit 需改 `BIT_DEPTH 10` 重编；只 LGPL 配置，不加 GPL/nonfree。
  - 路由：仅 M3 实验；CPU 检测/设备分级；低端设备隐藏；不支持 HDR/DRM/PiP/投屏/Vivid。
- **HarmonyOS API**:
  - 无 `OH_AVCODEC_MIMETYPE_VIDEO_AVS3`；`OH_VideoDecoder_CreateByMime` 无法创建；只能用 FFmpeg `avcodec` + `OH_NativeWindow`/`OH_NativeImage`（`OH_NativeImage_Create` @9；其余接口按 03/12 文档）输出。
  - AVPlayer/AVDemuxer 基线不支持（官方表未列 AVS3）；无权限；设备限制：CPU 性能、内存、ABI；错误码由 FFmpeg 映射为应用错误（无系统码）。
- **最佳实践**:
  - 默认关闭；许可证 NOTICE（uavs3d BSD-3、FFmpeg LGPL）；源码/重链接材料；专利/标准许可评估（AVS 专利池）；不随正式包默认启用。
  - 只做 1080p 软解验证；4K/8K 不作为目标；CPU 占用/发热/续航实测后再决定是否保留。
  - 容器 demux 先验证 AVS3 在 TS/MP4 的 stream type/box；不支持则提示“容器不支持”。
- **最新特性**。无 HarmonyOS 新 API。libuavs3d 版本锁定，社区与开源资料标 C/V。FFmpeg 依赖见 K-37。[K-37 构建配置](12-build-native.md#k-37-ffmpeg-lgpl-构建配置)
- **动效 / 视觉 / 触觉**: N/A（实验开关由 06 定义；无动效）。
- **失败 / 降级**: 无解码器/未编译 → 隐藏；CPU 不足 → 停止并提示；容器不支持 → 提示；不崩溃；不默认回退 H.264（源不兼容）。
- **性能预算**: 1080p30 AVS3 软解整机 CPU 和内存按 [92 §6.2 K-27](92-performance.md#62-格式编码-k-18k-2902-formats-codecsmd)（未验收）。4K 不承诺，8K Out，发热和功耗按 D 级测量。
- **测试与验收**: C：AVS3 1080p 样本、TS/MP4 封装、低端/高端设备；通过：能播则声画同步、不能播明确提示、不崩溃；不进入 M1/M2 验收。
- **风险 / Spike**: 容器 demux 支持；软解性能；专利/许可；包体；维护成本；用户预期。

### K-28 ISO/BDMV 镜像播放

- **优先级 / 里程碑**: P2 · M3
- **验收等级**: C（UDF/导航/加密/真机；不进入 M1/M2）
- **用户行为**: 默认不支持直接打开 ISO/BDMV 文件夹；实验模式可“打开最大 m2ts”播放正片（无菜单/无章节/无角度）；AACS 加密盘直接拒绝并说明；不承诺蓝光导航。
- **实现方案**:
  - Engine C：UDF 读取（libudfread LGPL-2.1 或 FFmpeg `bluray` 协议 + libbluray LGPL-2.1）→ 解析 `BDMV/PLAYLIST/*.mpls`、`CLIPINF/*.clpi`、`STREAM/*.m2ts`；无导航则选最大 m2ts。
  - m2ts 本质 MPEG-TS；解码走 C/B；也可尝试把 m2ts 以 FD 交 A（TS 支持，但 AACS/无缝分支/多角度不保证）。
  - AACS/BD+ 解密：**不做**（无密钥、不得绕过 DRM）；加密盘只提示。
  - DVD VOB（MPEG-PS）与 BDMV 不同，VOB 可由 B（MPEG-PS 基础）播放，不在本项承诺内。
- **HarmonyOS API**:
  - 无系统 ISO/BDMV API；`OH_AVSource` 不能挂载 UDF；`fileIo` 只能读文件；libudfread/libbluray 走 Native（12 构建）。
  - 权限：无额外（沙箱文件）；设备限制：UDF 2.50/2.60、AACS、4K m2ts、CPU/内存；错误码应用自定义。
- **最佳实践**:
  - 只读挂载；路径规范化/大小上限；不执行盘内脚本/菜单；不解析不受信任的 MPLS 无界；不绕过 AACS/HDCP。
  - 许可证：libudfread/libbluray LGPL-2.1，动态链接 + NOTICE + 源码/重链接材料；BDMV 商标/专利注意。
  - 性能：4K m2ts 直接 demux；不做整盘扫描；按需读取。
- **最新特性**: 无 HarmonyOS 新 API；FFmpeg 8.x/libbluray/libudfread 版本 pin；HDR10/HLG 可能随 HEVC 透传（A），Vivid 不承诺；标 V。
- **动效 / 视觉 / 触觉**: N/A（无导航 UI；实验入口由 06 定义）。
- **失败 / 降级**: 加密 → 拒绝；无 m2ts → 提示；codec 不支持 → 提示；导航缺失 → 明示“仅正片”；不崩溃。
- **性能预算**: ISO 打开、4K m2ts 起播和内存按 [92 §6.2 K-28](92-performance.md#62-格式编码-k-18k-2902-formats-codecsmd)，4K m2ts 起播 D 未验收。不整盘缓存。
- **测试与验收**: C：未加密 ISO/BDMV、加密 ISO、4K m2ts；通过：未加密可播正片/加密明确拒绝/不崩溃；不进入 M1/M2。
- **风险 / Spike**: AACS/BD+；libudfread/libbluray 许可；导航复杂度；4K 性能；商标/专利；用户预期。

### K-29 360/VR 投影与视角

- **优先级 / 里程碑**: P2 · M3
- **验收等级**: C（GLES/传感器/真机；不进入 M1/M2）
- **用户行为**: 默认按普通平面视频播放；实验模式检测到 360 元数据后提供“全景模式”，支持触摸拖动/陀螺仪视角/重置；无元数据不自动进入；不承诺 8K/高帧率 VR。
- **实现方案**:
  - 识别：MP4 `Spherical Video V1`（`sv3d`/`svhd`/`proj`/`st3d`）、V2；MKV `Projection` 元素；无元数据 → 平面。
  - 渲染：Engine B/C 解码 → `OH_NativeImage`/GLES 球面/立方体贴图 → EGL/WMSurface（03 K-35）；A 只能平面（不做 GLES 后处理）。
  - 交互：触摸拖动（yaw/pitch）、双指 FOV、陀螺仪（`@ohos.sensor` `SensorId.GYROSCOPE`）；重置视角；mono/stereo（左右/上下）实验。
- **HarmonyOS API**:
  - 无系统 360 API；`@ohos.sensor`：`sensor.on(SensorId.GYROSCOPE, callback, options?)` @9，权限 `ohos.permission.GYROSCOPE`（system_grant，normal，phone/tablet/2in1/tv/wearable）；`ACCELEROMETER` 同。
  - GLES/EGL：`OH_NativeImage` @9、`OH_NativeWindow`；XComponent surface；`OH_NativeVSync`/DisplaySoloist（03）。
  - 错误码：应用自定义；设备限制：GLES 性能、传感器存在、屏幕刷新率；无网络权限额外要求。
- **最佳实践**:
  - 默认关闭；只在元数据存在时显示实验入口；提供“平面模式”一键退出，防眩晕；限制最大 FOV/角速度；暂停时停传感器。
  - 4K60 360 对 GPU/带宽压力大；低端设备降采样/降帧；不做 8K；功耗/发热实测。
  - 投影元数据不可信时按平面；不解析超大 mesh；GLES 资源生命周期随 SurfaceLease。
- **最新特性**: 无 HarmonyOS 360 新 API；API22 `OH_NativeImage_GetColorSpace` 可诊断；API26 BT2020_LOG 仅研究；标 V。
- **动效 / 视觉 / 触觉**: 视角移动用阻尼/惯性（时长/曲线由 90 定义）；进入/退出全景 300ms 过渡；眩晕敏感用户可关动效；触觉可选轻震。
- **失败 / 降级**: 无传感器 → 触摸；GLES 失败 → 平面；性能不足 → 降采样/提示；元数据错误 → 平面；不崩溃。
- **性能预算**: 360/VR 的 1080p30 渲染、4K60 GPU、传感器采样和功耗预算按 [92 §6.2 K-29](92-performance.md#62-格式编码-k-18k-2902-formats-codecsmd)，4K60 360 的 GPU 表现 D 未验收。场景内存 <300MB。
- **测试与验收**: C：360 mono/stereo 样本、陀螺仪/触摸、低端/高端；通过：视角平滑、无眩晕/撕裂、失败可回平面；不进入 M1/M2。
- **风险 / Spike**: 投影元数据兼容；GLES 性能；传感器权限/漂移；眩晕；8K Out；专利/内容。

## 3. 横向设计

### 3.1 CapabilityService：探测代码骨架（伪代码，不写实现）

```text
// Native NAPI 暴露：probeAll(): CapabilitySnapshot
// 运行在 native worker；UI 线程只读缓存
struct VideoCap { name, mime, hw, secure, maxInstances,
                  profiles[], levels{}, pixFmts[], width{min,max}, height{min,max},
                  fps{min,max}, maxSizeFps{...}, features{} }
struct AudioCap { name, mime, hw, maxInstances, sampleRates[], channels{min,max} }

candidates = [
  // API<=20 安全符号；API>=22/23 的 MIME 用 weak symbol / dlsym，符号缺失则 skip
  {mime: AVC,  minApi: 9},  {mime: HEVC, minApi: 10},
  {mime: MPEG2,minApi:17},  {mime: MPEG4_PART2,minApi:17}, {mime: H263,minApi:17},
  {mime: VVC,  minApi:12},  {mime: AV1,minApi:23}, {mime: VP9,minApi:23},
  {mime: VC1,  minApi:22},  {mime: WMV3,minApi:22}, {mime: RV40,minApi:23},
  ...
]
for c in candidates:
  if OH_GetSdkApiVersion() < c.minApi: continue
  if c.symbol != null: c.mime = *c.symbol   // 避免硬编码
  for category in [HARDWARE, SOFTWARE]:
     cap = OH_AVCodec_GetCapabilityByCategory(c.mime, false, category)
     if cap == null: continue
     out = {name: GetName(cap), hw: IsHardware(cap),
            maxInstances: GetMaxSupportedInstances(cap),
            profiles: GetSupportedProfiles(cap),
            levels: GetSupportedLevelsForProfile(cap, p) for p in profiles,
            pixFmts: GetVideoSupportedPixelFormats(cap),
            width: GetVideoWidthRange(cap), height: GetVideoHeightRange(cap),
            fps: GetVideoFrameRateRange(cap),
            can4k60: AreVideoSizeAndFrameRateSupported(cap,3840,2160,60)}
     out.push
cache.save(key = model+sdkApiVersion+build+abi+schema, ttl=30d)
```

- ArkTS 侧 `CapabilityView` 只读快照；不在 UI 线程调用 Native 探测；`canIUse` 只判 SysCap，不替代解码器探测。
- 探测失败与“无该编码”分开记录；设置页提供“重新探测”。

### 3.2 FormatProbe：容器/编码/DRM/HDR 预检

| 容器 | 魔数/特征 | 关键元数据 | 风险 |
|---|---|---|---|
| MP4/MOV/M4A/3GP | offset 4 `ftyp`（isom/mp42/qt  /M4V /3gp） | moov/mdat 偏移、pssh、colr/mdcv/clli、dvcC/dvvC、hvcC/avcC/av1C/vvcC | moov 后置、品牌伪装 |
| MKV/WebM | `1A 45 DF A3` | EBML `Cues`/`Colour`/`CodecID` | cues 缺失、WebM 未承诺 |
| MPEG-TS | `0x47` 间隔 188/192 | PAT/PMT stream type、HEVC/AVC/MPEG2 | 拼接/不连续、无索引 |
| MPEG-PS/VOB | `00 00 01 BA` | program stream map | 无 PTS、导航 |
| FLV | `FLV\x01` | onMetaData（codecId） | 仅 H.264/AAC |
| AVI | `RIFF....AVI ` | `strf` fourcc、idx1 | 无 PTS、codec 多 |
| ASF/WMV | `30 26 B2 75 8E 66 CF 11...` | ASF header | @22+ |
| RM/RMVB | `.RMF` | RealMedia header | @23+ |
| OGG | `OggS` | Vorbis/OpusHead/FLAC | seek 1s 粒度 |
| FLAC/MP3/APE/AMR/WAV | `fLaC`/ID3/0xFFEx/`MAC `/`#!AMR`/`RIFF....WAVE` | 采样率/声道 | 标签编码 |
| AC3/EAC3/DTS/TrueHD | `0B 77`/`0B 77`/`7F FE 80 01`/`F8 72 6F BA` | 采样率/声道/码率 | 裸流/容器内 |
| HLS | `#EXTM3U` | EXT-X-KEY/STREAM-INF/BYTERANGE | DRM/直播/分片 |
| DASH | `<MPD` | ContentProtection/SegmentTemplate | DRM/分片 |

- 扩展名只作提示；HTTP `Content-Type` 不可信；预检读取上限 64KB；所有解析设长度/深度/数量上限，防 DoS。
- HDR 预检：MP4 `colr` nclx（primaries/transfer/matrix）、`mdcv`/`clli`；MKV `Colour`；HEVC SEI 仅在 Native 深探时读取；HLS/DASH 的 `VIDEO-RANGE`/SupplementalProperty 待验证。
- DRM 预检：MP4 `pssh`、HLS `#EXT-X-KEY:METHOD=SAMPLE-AES`、DASH `ContentProtection`；命中 → 只 A，禁止 B/C。

### 3.3 错误码到用户文案（节选）

| 码 | 含义 | 文案（简中示例） | 动作 |
|---|---|---|---|
| 5400106 / AV_ERR_UNSUPPORTED_FORMAT | 格式不支持 | “当前设备/播放内核不支持该文件格式（容器或编码）” | 展示探测到的容器/codec；建议转封装/换轨；不重试 |
| 5400102 | 状态不允许 | “播放器当前状态无法执行该操作” | 内部状态修正；用户可见重试 |
| 5400103 / 5411003 | IO/网络异常 | “网络或文件读取异常” | 重试（退避） |
| 5411001 | 域名不存在 | “找不到服务器” | 检查 URL/DNS |
| 5411002 | 连接超时 | “连接超时” | 重试 |
| 5411004 | 网络不可用 | “网络未连接” | 检查网络 |
| 5411005 / 201 | 无权限 | “没有访问网络的权限” | 设置/引导 |
| 5411006 | 请求被拒绝 | “服务器拒绝了请求” | 检查鉴权/防盗链 |
| 5411007 | 资源不存在 | “文件/地址不存在” | 重新选择 |
| 5411008-5411010 | TLS 证书 | “安全连接失败（证书/客户端证书）” | 检查证书/时间 |
| 5411012 | 明文 HTTP 被禁 | “系统禁止明文 HTTP” | 用 HTTPS/网络安全配置 |
| 5400104 | 超时 | “加载超时” | 重试/换源 |
| 5400105 | 服务死亡 | “播放服务异常” | 重建一次 |
| 5400107 | 音频中断 | “音频被其他应用占用” | 04 焦点恢复 |
| 301 | HDR CSC 不支持 | “当前设备不支持该 HDR 转换” | 回退 A/拒绝 Native HDR |
| AV_ERR_UNSUPPORT=9 | 能力不支持 | “设备不支持该编码/分辨率” | 降档/换引擎/提示 |

### 3.4 Claims matrix（对外口径）

| 能力 | 可以写 | 禁止写 | 条件/证据 |
|---|---|---|---|
| 容器 | 支持 MP4/MKV/TS | “全格式/所有容器” | 官方 AVPlayer 表 |
| 协议 | 支持 HTTP/HTTPS/HLS/DASH/HTTP-FLV | “所有流媒体协议” | 官方流媒体表 |
| 视频编码 | H.264/H.265 | “AV1/VP9/VVC/AVS3 全支持” | H.264/H.265 为官方必选；其余设备支持时/实验 |
| 4K | 支持 4K 主流分辨率 | “4K60 全支持” | 官方表只写 4K；4K60 逐设备 |
| 10bit | HEVC Main10 设备支持时 | “全设备 10bit” | capability 探测 |
| HDR | HDR Vivid（设备支持时） | “HDR10/HLG/DV/HDR10+ 全支持” | 官方只完整承诺 Vivid；HDR10/HLG 待验证；DV/HDR10+ 不承诺 |
| 音频 | AAC/MP3/FLAC/APE/OGG Vorbis/WAV/AMR | “AC3/EAC3/DTS/TrueHD/ALAC/WMA/AudioVivid 全支持” | 设备/容器支持时；EAC3 华为支持页不支持 |
| 硬解 | “优先硬解，系统决定” | “全设备硬解/强制硬解” | capability/AVPlayer 不暴露实际路径 |
| 投屏/PiP/后台 | A 引擎、设备支持时 | “所有设备/所有格式” | 09 |

### 3.5 测试片源矩阵（节选）

| 类别 | 样本 | 验收 |
|---|---|---|
| H.264 | Baseline/Main/High 8-bit 1080p30，MP4 faststart/non-faststart、MKV、TS | E |
| H.265 | Main/Main10 8/10-bit SDR、HDR10(PQ)、HLG、4K30/4K60 | D |
| Vivid | HDR Vivid 1080p/4K 样本 | D |
| 新编码 | AV1/VP9/VP8/VVC/AVS3/MPEG2/MPEG4/H.263/VC1/WMV3/RV40/MJPEG | D/C |
| 音频 | AAC-LC/HE/HEv2、MP3、AC3/EAC3、DTS/DTS-HD、TrueHD/Atmos、FLAC 16/24、ALAC、APE、Opus、Vorbis、WMA、AMR、AudioVivid | D/C |
| 容器 | AVI(Xvid/DivX/H.264/MPEG2/MJPEG)、WMV/ASF、RMVB、FLV、VOB/PS、MOV、3GP、M4V、OGG、WAV、DTS | D/C |
| 网络 | HLS VOD/直播/多码率/DRM、DASH VOD/多音轨/webvtt/DRM、HTTP-FLV、HTTP Range/无 Range、HTTPS/TLS、重定向、404/超时 | E/D |
| 怪例 | moov-end>10MB、无 cues MKV、TS 拼接、fMP4、OGG seek、零字节、截断、错误扩展名、8K、4:4:4、High10、Interlaced、SAR/旋转 | E/D |

## 4. 风险、Spike 与未解决项

### 4.1 P0 风险

1. **无真机**：4K60/10bit/HDR/HDR Vivid/AC3/EAC3/DTS/TrueHD/AV1/VP9/VVC/AVS3 全部无法验收；M1.5 不能宣称完成。
2. **API20 与 @22/@23 能力落差**：AC3/EAC3/ALAC/WMA、VC1/WMV3/MJPEG、3GP/M4V/WMV 解封装、RGBA1010102 等；符号/能力都可能不存在。
3. **AV1/VP9/VVC 解封装缺失**：解码器 MIME 存在但官方解封装表未列；AVPlayer 官方表也未列 → 不能承诺；Engine C 软解是唯一兜底。
4. **AC3/EAC3 容器/设备矛盾**：AVPlayer 音频表未列；解封装基线未列 MP4/TS/MKV 的 AC3/EAC3；华为支持页称 EAC3 不支持；必须实测，不能写“支持”。
5. **HDR10/HLG 无官方内容枚举**：只能 Native 探测/容器解析；AVPlayer 不暴露；`HdrType` 只有 VIVID/NONE；tone mapping 质量不可控。
6. **HDR Vivid 显示链路/认证**：设备/屏幕/内容/系统链路缺一不可；Native 不承诺；投屏/录制受限。
7. **Dolby Vision/HDR10+ 无官方支持**：无 API/枚举；只做基线降级，不做全 Profile；避免法律/宣传风险。
8. **新 MIME 符号在 API20 链接失败**：必须 weak symbol/dlsym；否则应用启动/加载失败。
9. **4K60/10bit 能力与宣传不符**：capability 与实际解码器/热/带宽可能不一致；只按实测说。
10. **FFmpeg LGPL + 第三方库（libuavs3d/libdav1d/libudfread）许可/专利**：NOTICE/源码/重链接材料；AVS/Dolby 专利。

### 4.2 P1 风险

- DASH 完整边界（codec/DRM/字幕/直播）；HLS 视频轨切换 @24；HTTP-FLV 低延迟。
- MOV/M4V/3GP 本地播放未在官方 AVPlayer 表；MOV 尤其常见（iPhone）。
- MP4 moov-end + HTTP 无 Range；MKV cues 缺失；TS 拼接/时间戳跳变；OGG seek 1s 粒度；fMP4 独立文件。
- AVI/MPG/WMV 无 PTS（官方明确）→ Engine B 必须合成；否则同步失败。
- 10-bit Buffer 输出像素格式（无 P010）；Surface HEBC 不可读。
- 音频容器内 codec 组合（MKV+FLAC/Opus/AC3；MP4+AC3）未列。
- 代理/Range/headers/防盗链与格式预检的交互（08/09）。
- 恶意容器解析（超大 box/EBML/MPLS）导致内存/CPU DoS。
- 软解性能/热/功耗；4K 软解不现实。

### 4.3 Spike 清单

1. 逐设备跑 `OH_AVCodec_GetCapability` 全 MIME，输出 profile/level/宽高/帧率/像素格式/实例，形成设备矩阵。
2. 逐设备验证 AVPlayer 对 HEVC MP4/MKV/TS、AC3/EAC3、MKV+FLAC/Opus 的真实行为。
3. 逐设备验证 AVDemuxer 对 HEVC/AV1/VP9/VVC 的容器解封装（官方表未列 vs 厂商扩展）。
4. 4K60 Main10 实机掉帧/功耗/热。
5. HDR10/HLG/Vivid 实机亮度/色彩/标签一致性；`getBrightnessInfo` 证据。
6. DV P5/P8、HDR10+ 实机行为；是否需要拒绝 P5。
7. MP4 moov-end + 无 Range HTTP 的失败边界；代理 Range 实现。
8. MKV 无 cues/TS 拼接/OGG seek 的实际 seek 误差。
9. 10-bit Buffer 模式输出像素格式；Surface 读回可行性。
10. AVS3 libuavs3d 在 OHOS 的构建/性能/许可；AV1 libdav1d/FFmpeg 软解性能。
11. ISO/BDMV UDF/MPLS/AACS 边界与库许可。
12. 360 投影元数据/GLES/传感器在 OHOS 的可行性。

### 4.4 未解决项（必须关闭）

1. DASH 在 AVPlayer 的完整支持边界（codec/DRM/字幕/直播/多音轨）。
2. API20 设备实际 OHCodec MIME/profile/level/实例/像素格式。
3. 4K60/10bit/Main10 的真实设备支持与性能。
4. HDR10/HLG 的官方 AVPlayer 行为/检测方式；HDR Vivid 显示链路要求。
5. HDR10+/Dolby Vision 的选择性边界；DV profile 5/8 行为。
6. AC3/EAC3/DTS/TrueHD 在 MP4/TS/MKV 的解封装/解码/直通；EAC3 华为支持页与 MIME 的矛盾。
7. AV1/VP9/VVC 在 AVPlayer/AVDemuxer 的解封装；VVC 有解码器无 demux 的现状。
8. Engine B 在 API20 的 AVI/FLV/MPEG-PS 覆盖；API22/23 的 WMV/RMVB/3GP/M4V。
9. MKV cues/TS 拼接/OGG seek/fMP4 独立文件的实际行为。
10. OHCodec Buffer 模式 10-bit 输出格式；P010 缺席的影响。
11. libuavs3d/libdav1d/libudfread/libbluray 的构建/许可/性能。
12. ISO/BDMV 的 UDF/导航/AACS 边界。
13. Dolby/AVS 专利与分发合规。
14. 模拟器实际具备的 codec/容器集合（仅 1080p30 H.264 软解代表性）。
15. MOV/M4V/3GP 本地文件在 AVPlayer 的真实支持。

## 5. 自检与 Review 关注点

### 5.1 模板完备性自检

- 12 个功能 ID（K-18..K-29）均有条目；每条含优先级/里程碑、验收等级、用户行为、实现方案、HarmonyOS API、最佳实践、最新特性、动效/视觉/触觉、失败/降级、性能预算、测试与验收、风险/Spike。
- 每个 P0/P1 条目有可执行 API 与验收方法；P2（K-27/K-28/K-29）写明不进入 M1/M2。
- 所有 C/D 项标“未验收/待验证”；无“全格式/全设备硬解”表述。

### 5.2 技术准确性自检（本机 SDK 证据）

- AVPlayer 容器/音频/协议：`@ohos.multimedia.media.d.ts` 行 2820-2940（MP4/TS/MKV；M4A/AAC/MP3/OGG/WAV/FLAC/AMR/APE；HLS/HTTP-FLV/DASH/HTTPS）与 171-172（createMediaSourceWithUrl）。
- AVCodec MIME/@since：`native_avcodec_base.h` 257-634（视频）、264-514（音频）、661+（keys）、1061-1068（Vivid）、1540-1584（CSC）、2143-2520（profiles）。
- 能力 API/@since：`native_avcapability.h` 156-618。
- 像素格式：`native_avformat.h` 58-89（无 P010）。
- 解封装/seek/PTS：`native_avdemuxer.h` 96-275；官方 `audio-video-demuxer.md`（AVI/MPG/WMV 无 PTS；TS/OGG seek 说明）。
- HDR/显示：`@ohos.graphics.hdrCapability.d.ts`（@11，含 VIVID）；`@ohos.display.d.ts` 1376（hdrFormats @11）；`media.HdrType` 仅 NONE/VIVID。
- 错误码：`@ohos.multimedia.media.d.ts` AVErrorCode 1413+；`native_averrors.h`。

### 5.3 Review 关注点（请优先打回）

1. 是否把“MIME 存在”写成“可播”？是否遗漏解封装表对 AV1/VP9/VVC/HEVC 的缺口？
2. 是否把 AC3/EAC3 写成支持？是否处理 API20 与 @22/@23 的链接/能力落差？
3. 是否把 HDR10/HLG/DV/HDR10+ 写成官方支持？`HdrType` 是否只有 VIVID/NONE？
4. 4K60/10bit 是否给了未经真机的承诺？性能数字是否标“目标/未验收”？
5. Engine B 的容器覆盖是否按 API 版本区分？AVI/MPG/WMV 无 PTS 是否写进实现？
6. MP4 moov/faststart、HTTP Range、MKV cues、TS 拼接、OGG seek 是否有失败路径？
7. 10-bit 像素格式是否错误假设 P010？Buffer/Surface 模式差异是否清楚？
8. claims matrix 是否禁止“全格式/全设备硬解/DV/HDR10+”？错误文案是否可操作？
9. 安全：容器解析是否有大小/深度上限？代理 Range/DRM 边界是否引用 08/09？
10. 许可：FFmpeg LGPL、libuavs3d BSD-3、libudfread/libbluray LGPL、Dolby/AVS 专利是否记录？

## 6. 参考与证据

### 6.1 本机 SDK（A 级）

- `E:\Program Files\Huawei\DevEco Studio\sdk\default\openharmony\ets\api\@ohos.multimedia.media.d.ts`
- `...\ets\api\@ohos.multimedia.avsession.d.ts`（`getSupportedHdrCapabilities` @19）
- `...\ets\api\@ohos.graphics.hdrCapability.d.ts`（HDRFormat @11）
- `...\ets\api\@ohos.display.d.ts`（hdrFormats @11、getBrightnessInfo @22）
- `...\ets\api\@ohos.sensor.d.ts`（GYROSCOPE @9，`ohos.permission.GYROSCOPE` system_grant）
- `...\ets\api\@ohos.deviceInfo.d.ts`（sdkApiVersion @6）
- `...\native\sysroot\usr\include\multimedia\player_framework\native_avcodec_base.h`
- `...\native_avcapability.h`、`native_avformat.h`、`native_avdemuxer.h`、`native_avsource.h`、`native_avbuffer.h`、`native_avmuxer.h`、`native_averrors.h`、`media_types.h`、`avplayer.h`、`avplayer_base.h`、`avmetadata_extractor.h`、`avmetakeys.h`、`avmetadata_extractor_base.h`、`native_audio_vivid.h`
- `...\native\sysroot\usr\include\native_buffer\buffer_common.h`、`native_window\external_window.h`
- `...\toolchains\lib\PermissionDefinitions.json`（INTERNET/传感器权限）

### 6.2 官方文档（B 级）

- OpenHarmony docs《AVCodec支持的格式》：
  https://raw.githubusercontent.com/openharmony/docs/master/zh-cn/application-dev/media/avcodec/avcodec-support-formats.md
- OpenHarmony docs《Media Kit简介》（AVPlayer 支持的格式与协议）：
  https://raw.githubusercontent.com/openharmony/docs/master/zh-cn/application-dev/media/media/media-kit-intro.md
- OpenHarmony docs《使用AVPlayer播放流媒体(ArkTS)》：
  https://raw.githubusercontent.com/openharmony/docs/master/zh-cn/application-dev/media/media/streaming-media-playback-development-guide.md
- OpenHarmony docs《使用AVPlayer播放视频(ArkTS)》：
  https://raw.githubusercontent.com/openharmony/docs/master/zh-cn/application-dev/media/media/video-playback.md
- OpenHarmony docs《使用AVPlayer设置播放URL(ArkTS)》：
  https://raw.githubusercontent.com/openharmony/docs/master/zh-cn/application-dev/media/media/playback-url-setting-method.md
- OpenHarmony docs《获取支持的编解码能力》：
  https://raw.githubusercontent.com/openharmony/docs/master/zh-cn/application-dev/media/avcodec/obtain-supported-codecs.md
- OpenHarmony docs《音视频解封装》：
  https://raw.githubusercontent.com/openharmony/docs/master/zh-cn/application-dev/media/avcodec/audio-video-demuxer.md
- OpenHarmony docs《视频解码》：
  https://raw.githubusercontent.com/openharmony/docs/master/zh-cn/application-dev/media/avcodec/video-decoding.md
- HarmonyOS《HDR Vivid Video Playback and Recording》（华为，正文不可抓取，搜索摘要交叉核对，V）：
  https://developer.huawei.com/consumer/en/doc/harmonyos-guides/hdr-vivid-video-play-recording
- HarmonyOS《HDR Vivid视频播放》（Native 检测示例，V）：
  https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/hdr-vivid-video-player-V5
- HarmonyOS《HDR Vivid视频播放与录制开发实践》（V）：
  https://developer.huawei.com/consumer/cn/doc/best-practices/bpta-hdrvivid

### 6.3 社区/第三方（C 级，只作线索）

- 华为开发者论坛《如何判断设备能否播放H265的视频》（AVCapability 查询 4K60/Main10）：
  https://developer.huawei.com/consumer/cn/forum/topic/0204226926463470037
- 华为消费者支持《华为视频不支持播放部分格式的视频》（EAC3/WMA 版权不支持）：
  https://consumer.huawei.com/cn/support/content/zh-cn00448044/
- 华为消费者支持《Audio formats for local playback》（历史设备清单，与 API 表不一致）：
  https://consumer.huawei.com/ca/support/content/en-us15815792
- 社区《揭秘HarmonyOS开发中的HDR视频》（称 HdrType 有 HDR10/HLG，**与本机 SDK 不符，不采纳**）：
  https://bbs.huaweicloud.com/blogs/479657
- uavs3d 许可/FFmpeg libuavs3d：
  https://ffmpeg.org/pipermail/ffmpeg-devel/2022-March/293583.html
  https://ffmpeg.org/doxygen/7.0/libuavs3d_8c_source.html
- Dolby Vision 社区实践（无官方背书，不采纳为承诺）：
  https://bbs.itying.com/topic/6961d3886f4d61004c8390b2

> 备注：华为 `developer.huawei.com` 的 SPA 文档正文在本次会话无法抓取；HDR Vivid/DV/EAC3 的华为专有表述均标 V，需在真机/官方页面复核后再进入实现承诺。
