# HyPlayer 功能总表（00-feature-inventory）

> 版本: v1.2（红队 v1 回填 + N-12 最终校准）
> 更新: 2026-11-10
> 状态: Phase R 文档评审 v1.1：文档级 P0/P1 已修复；证据门禁 OPEN；待人类签字/红队复核。18 份域文档已回填；N-11 P2/M3、N-12 P2/M3（实验，不承诺）、N-03 C、OUT-09 已回填；K-04 Surface 口径与统计已修（见 `docs/REVIEWS.md`/`docs/REVIEWS_REDTEAM_v1.md`）
> 依据: `docs/research/README.md` v0.5（两轮审核 + 红队 v1 修复后的架构基线）
> 范围: 215 个可执行功能 ID + 9 个 Out 项（Out 不计入 215）
> 用途: 域文档必须逐 ID 覆盖；ROADMAP 必须逐 ID 建状态行；review 用本表做完备性对照

## 0. 读法、口径与图例

### 0.1 优先级

| 值 | 含义 |
|---|---|
| P0 | M1 必须交付；无此项则 M1-C/M1.5 不能达到“可信播放器” |
| P1 | M2 差异化；M1 后按顺序交付 |
| P2 | M3 长尾/生态；允许只做能力探测或明确延期 |
| Out | 明确不做；列在总表末尾，防止后续误加 |

### 0.2 目标里程碑

| 值 | 含义 |
|---|---|
| M0.5 | 环境、Native 工具链、FFmpeg/libsmb2/libcurl Spike；不承诺用户功能 |
| M1-C | 模拟器可验收的功能预览：UI、状态机、错误路径、字幕、续播、完成行为、播放列表、Picker、HTTP/HLS、Open With |
| M1.5 | 真机性能/能力验收：硬解、4K60、HDR、帧率、功耗、PiP/后台、音频路由、2in1/tablet/折叠/多窗口。**投屏/SMB/DLNA/WebDAV 为 M2，不属于 M1.5**；M1.5 只做其前置 Spike，不计入承诺（见 ROADMAP §3.11、DECISIONS ADR-008） |
| M1-A | M1-C + M1.5 全部通过后的“可信播放器” |
| M2 | 差异化：Engine B/C、SMB/WebDAV/DLNA、投屏、PGS/libass、EQ、海报墙、WiFi（Wi-Fi）传输、下载 |
| M3 | 长尾/生态：TV、云盘、媒体服务器、跨设备、DLNA server、IPTV、弹幕、AI 翻译等 |

`M1-C/M1.5` 表示同一功能先做模拟器功能验收，再做真机能力/性能验收，二者不可互相替代。`M1-A` 是发布门禁（M1-C + M1.5 汇总），不单独用于功能行。

### 0.3 验收等级 E/D/C

| 值 | 判定标准 | 使用规则 |
|---|---|---|
| E | 模拟器可完成功能、状态机、错误路径、UI/无障碍/i18n 验收 | 1080p30 H.264 软解范围；不得外推到硬解/4K/HDR/性能 |
| D | 必须真机：Surface/音频路由/后台/PiP/投屏/多窗口/触控/吞吐/功耗 | 无真机时只能写“未验收”，不得用模拟器结果代替 |
| C | 能力依赖：解码器、HDR、DRM、协议、API 级别、设备形态、权限、第三方库 | 必须先探测；不能在产品文案中承诺“保证支持” |

本表每行只填一个主等级；同一行若另有真机或能力门槛，写在“依赖/备注”里，例如“C；真机 D 未验收”。E/D/C 的组合关系不改变主等级，只用于验收排期。

### 0.4 标记约定

- `待验证`：本机 SDK 或官方文档未能确认的 API、@since、设备限制、解码器可用性或第三方库可行性。
- `未验收`：无真机，D/C 项只能登记为未验收。
- `不做`：Out 项；不得在域文档中被改写成“可选支持”而不经过产品决策。
- “研究文档”列是主责文档；跨域功能在备注中列出协同文档。
- 本表不维护进度状态；`docs/ROADMAP.md` 是唯一进度源，初始状态一律 `[ ]`。

### 0.5 重要口径

1. **28 项不是 28 个 ID**：P0/M1 种子的 28 个条目是“验收组”，本表把它们拆成可执行 ID。M1-C/M1.5 的 exit criteria 按 28 组验收，不按 ID 数平均分配。
2. **不夸大**：禁止“全格式/全特效/性能极致/比 OPlayer 强”等绝对化承诺；一律用能力矩阵 + E/D/C + 证据。
3. **无真机**：硬解、HDR、4K60、PiP、投屏、后台、SMB 吞吐、功耗全部标“未验收”。
4. **API20 兼容**：`compatibleSdkVersion 20`，但 target 26；API21/22/23/26 的 API 与解码器 MIME 必须运行时门控，不能静态 import 高版本模块后直接调用。
5. **RTMP 冲突已裁决**：种子把 RTMP 列在 P1/M2，但两轮审核后的架构基线明确“RTMP 默认 P2”。本表以架构基线为准：N-14 为 P2/M3，并在备注保留冲突记录。
6. **AVS3/GLES 后处理**：按架构基线默认 P2，不进入 M1/M2 承诺。

## 1. ID 前缀与域映射

### 1.1 ID 前缀规则

| 前缀 | 含义 | 主责文档 | 说明 |
|---|---|---|---|
| K | 内核、引擎、格式、渲染、Native 构建 | 01 / 02 / 03 / 12 | 不是所有 K 都在 01；构建类在 12 |
| P | 播放控制 | 06 | 播放/暂停、seek、倍速、A-B、逐帧、章节、续播、完成行为、定时 |
| G | 手势、播放器 UI、应用外壳、自适应 | 06 / 10 | 手势与播放器 UI 在 06；导航/平板/折叠/TV 在 10 |
| S | 字幕 | 05 | 文本/位图/双字幕/样式/搜索/弹幕/AI 翻译 |
| A | 音频 | 04 | 音轨、OHAudio、音效、焦点、直通、后台音频 |
| L | 媒体库、文件、数据 | 07 | Picker、沙箱、元数据、播放列表、海报墙、下载、备份 |
| N | 网络来源 | 08 | HTTP/HLS/DASH/WebDAV/SMB/DLNA/FTP/SFTP/NFS/RTSP/RTMP/云盘 |
| C | 投屏、后台、PiP、多窗口、跨设备 | 09 / 10 | 投屏与 PiP 在 09；多窗口在 10 |
| V | 视觉、动效、特效 | 90 / 91 | 动效 token/转场在 90；主题/HDS/材质在 91 |
| X | 安全、权限、隐私 | 11 / 93 | 权限/凭据/代理安全在 11；威胁模型在 93 |
| T | 测试、性能、无障碍、i18n、合规 | 13 / 92 / 94 | 验收/自动化在 13/94；性能工程在 92 |
| OUT | 明确不做 | — | 单独编号，不计入 215 |

> 前缀 C 同时用于“投屏/多窗口”和“验收等级 C（能力依赖）”，本表用上下文区分；功能 ID 一律写作 `C-xx`，等级一律单写 `C`。

### 1.2 文档域映射与数量

| 文档 | 域 | ID 范围 | 功能数 | 覆盖种子 |
|---|---|---|---:|---|
| 01-playback-engine.md | 播放内核与引擎路由 | K-01..K-17 | 17 | 引擎 A/B/C、Router、SurfaceLease、时钟、seek、切轨、错误恢复、DRM |
| 02-formats-codecs.md | 格式、容器、编码、HDR | K-18..K-29 | 12 | 格式矩阵、硬解/软解、HDR10/HLG/Vivid、AV1/VP9/VVC/AVS3、ISO/BDMV、360 |
| 03-video-render-sync.md | 视频渲染、同步、帧调度 | K-30..K-35 | 6 | 零拷贝、RenderOutputBufferAtTime、VSync/VRR、A/V 同步、HDR/CSC、GLES |
| 04-audio.md | 音频管线、音轨、音效 | A-01..A-14 | 14 | 音轨、OHAudio、焦点、路由、EQ、延迟、夜间模式、EAC3 直通、AudioVivid |
| 05-subtitles.md | 字幕系统 | S-01..S-17 | 17 | SRT/VTT/ASS/SSA/SMI/SUB、编码、自动匹配、双字幕、PGS/VobSub/TTML、libass、弹幕、AI 翻译 |
| 06-player-ui-gestures.md | 播放控制、播放器 UI、手势 | P-01..P-18、G-01..G-20 | 38 | 播放控制、手势、触摸锁、画面比例、单手/无障碍、信息面板、播放列表 UI、分享入口 |
| 07-media-library-files.md | 媒体库、文件、元数据 | L-01..L-21 | 21 | Picker、沙箱复制、扫描、元数据、缩略图、搜索/排序、播放列表、海报墙、Wi-Fi、下载、备份、Trakt |
| 08-network-sources.md | 网络来源与协议 | N-01..N-18 | 18 | HTTP/HLS/DASH/FLV、WebDAV/SMB/DLNA、FTP/SFTP/NFS、RTSP/RTMP、云盘/媒体服务器/IPTV |
| 09-cast-background-pip.md | 投屏、后台、PiP | C-01..C-16 | 16 | AVSession、通知/锁屏/耳机、AVCastPicker、mediaUri+代理、DLNA renderer、后台、PiP、HDMI、handoff |
| 10-app-shell-adaptive.md | 应用外壳、自适应、多窗口 | G-21..G-27、C-17..C-18 | 9 | Navigation/状态 V2、平板/折叠/2in1、mini 播放器、TV、设置/数据层、Open With、多窗口 |
| 11-security-privacy.md | 安全、隐私、权限 | X-01..X-12 | 12 | 权限矩阵、首次启动、隐私锁、Asset Store、日志、TLS、代理/DLNA/SMB 安全、许可证、深链 |
| 12-build-native.md | 构建、Native、打包 | K-36..K-40 | 5 | 工具链、FFmpeg LGPL、libsmb2/libcurl、ABI/SONAME/16KB、HAP/CI |
| 13-testing-accessibility-i18n.md | 测试、无障碍、i18n | T-01..T-10 | 10 | i18n、pseudo-l10n、读屏、大字/高对比/减少动效、矩阵、E/D/C 证据、claims、诊断、审计、合规 |
| 90-motion-design-system.md | 动效设计系统 | V-01..V-08 | 8 | motion token、动效分级、OSD/HUD/加载/错误、页面转场、mini→全屏、列表/海报墙 |
| 91-visual-effects.md | 视觉设计与特效 | V-09..V-13 | 5 | 主题/AMOLED、HDS/hdsEffect/hdsMaterial、uiMaterial、blur/光效、API/设备门控 |
| 92-performance.md | 性能工程与基准 | T-11..T-13 | 3 | 性能预算、设备分级/自动降级、首帧/seek/启动/内存/功耗基准 |
| 93-security-threat-model.md | 安全威胁模型 | X-13..X-14 | 2 | 代理/DLNA/投屏/凭据/日志威胁模型、安全测试/红队 |
| 94-test-matrix.md | 测试矩阵与验收 | T-14..T-15 | 2 | soak/1000 seek/100 切轨、自动化/错误注入 |
| **合计** | | | **215** | 另列 9 个 Out |

## 2. 功能总表

### 2.1 文档 01：播放内核与引擎路由（K-01..K-17，17 项）

| ID | 功能 | 优先级 | 目标里程碑 | 验收等级 E/D/C | 研究文档 | 依赖/备注 |
|---|---|---|---|---|---|---|
| K-01 | Engine A AVPlayer 默认引擎与生命周期 | P0 | M1-C | E | 01-playback-engine.md | `media.AVPlayer`；idle/initialized/prepared/playing/paused/completed/released；建源/切源/释放；错误回调；DRM/HDR 强制 A；API20 状态差异待验证 |
| K-02 | EngineRouter 源探测与路由闸门 | P0 | M1-C | E | 01-playback-engine.md | 打开前探测协议/容器/编码/DRM/HDR/大小；A/B/C 能力闸门；未知源默认 A；探测失败交用户确认 |
| K-03 | MediaSource 抽象（FD/URL/headers/自定义 DataSource） | P0 | M1-C | E | 01-playback-engine.md | `createMediaSourceWithFd/Url/DataSource`；MediaSourceLoader @since 18；SMB/代理走自定义数据源；取消/背压 |
| K-04 | SurfaceLease/SurfacePool | P0 | M1-C | E | 01-playback-engine.md | 替代单例 Surface；**mini/full 同一根 XComponent/同一 lease；cast 不本地渲染；PiP 用当前页 lease pin；仅 preview 独立 lease**；XComponent 销毁/重建；PiP pin 另见 C-10 |
| K-05 | PlaybackClock/AudioClock 主时钟 | P0 | M1-C | E | 01-playback-engine.md | 音频时间戳/延迟为主；无音频/音频失败用 steady clock；seek/切轨/路由/倍速/underrun 重锁；与 K-33 协同 |
| K-06 | seek 管线与 generation 丢弃旧回调 | P0 | M1-C | E | 01-playback-engine.md | 拖动/精确 seek；flush/残帧；旧 generation 回调丢弃；seek 中暂停/恢复；关键帧/精确模式 |
| K-07 | 起播/暂停/恢复状态机 | P0 | M1-C | E | 01-playback-engine.md | 首帧、prepare、autoPlay、缓冲起播；来电/焦点中断恢复；错误后恢复；状态重复调用幂等 |
| K-08 | 音轨/字幕轨/视频轨切换原子性 | P0 | M1-C | E | 01-playback-engine.md | AVPlayer selectTrack；Native 引擎 flush；切轨后时钟/字幕重置；失败回滚；与 A-01/S-06 协同 |
| K-09 | 缓冲/队列/背压/underrun | P0 | M1-C | E | 01-playback-engine.md | AVPlayer buffering 回调；Native 队列/线程模型/背压；直播追赶；内存上限；低内存降级 |
| K-10 | 错误码映射/重试/恢复/失败诊断 | P0 | M1-C | E | 01-playback-engine.md | AVPlayer 错误码到用户文案/诊断；可重试分类；引擎回退；日志脱敏；与 G-15/T-08 协同 |
| K-11 | 硬解优先/软解回退/失败诊断 | P0 | M1-C/M1.5 | C | 01-playback-engine.md | AVPlayer 自动选择；Native 硬解失败降软解；OHCodec 实例/能力；真机 D 未验收；不得承诺全设备硬解 |
| K-12 | 能力探测与设备分级 | P0 | M1-C/M1.5 | C | 01-playback-engine.md | `OH_AVCodec_GetCapability`/`IsHardware`/`GetMaxSupportedInstances`；MIME/profile/level；API20 与 22/23 差异；缓存探测结果 |
| K-13 | SurfaceLoss/Flush/旋转恢复 | P0 | M1-C | E | 01-playback-engine.md | `OH_NativeWindow` 重建；清残帧；AVPlayer surface 切换；后台回前台；与 G-08/C-17 协同 |
| K-14 | 引擎回退/切源重启 UX | P0 | M1-C | E | 01-playback-engine.md | 不做运行时无缝 handoff；UI 明示短暂重启；保留进度；回退 A→B/C 的阶段闸门；与 G-15 协同 |
| K-15 | Engine B SystemNative（AVDemuxer+OHCodec） | P1 | M2 | D | 01-playback-engine.md | `OH_AVDemuxer`/`OH_AVSource`/OHCodec；补 AVI/WMV/RMVB/FLV/ASF/VOB；真机 D；只做本地/HTTP 传统容器 |
| K-16 | Engine C NetworkNative（FFmpeg AVIO+OHCodec） | P1 | M2 | D | 01-playback-engine.md | FFmpeg LGPL demux + libcurl；**SMB（M2）；RTSP/RTMP（M3）**；硬解直连 OHCodec；吞吐/延迟真机 D；RTMP 见 N-14 P2 |
| K-17 | DRM/CENC 路由与能力边界 | P2 | M3 | C | 01-playback-engine.md | `@ohos.multimedia.drm`；AVPlayer `setDecryptionConfig`；Native 引擎不做 DRM；个人使用不承诺 Widevine/PlayReady 等 |

### 2.2 文档 02：格式、容器、编码与 HDR（K-18..K-29，12 项）

| ID | 功能 | 优先级 | 目标里程碑 | 验收等级 E/D/C | 研究文档 | 依赖/备注 |
|---|---|---|---|---|---|---|
| K-18 | 容器/格式矩阵与 AVPlayer 边界 | P0 | M1-C/M1.5 | C | 02-formats-codecs.md | SDK 注释 AVPlayer 视频 MP4/MPEG-TS/MKV 与 HLS；DASH 在码率/切轨 API 有引用但边界待验证；HTTP-FLV 见多码率源；AVI/WMV/RMVB/FLV/ASF/VOB 走 B/C；逐设备探测 |
| K-19 | 视频编码矩阵 | P0 | M1-C/M1.5 | C | 02-formats-codecs.md | H.264/H.265/VVC/VP9/AV1/MPEG2/4/VC1/WMV3/RV40/AVS3；像素格式 NV12/P010/RGBA；OHCodec MIME 存在不等于设备有解码器；API23 新增项需门控 |
| K-20 | 音频编码矩阵 | P0 | M1-C/M1.5 | C | 02-formats-codecs.md | AAC/MP3/AC3/EAC3/DTS/TrueHD/FLAC/ALAC/APE/Opus/Vorbis/WMA/AudioVivid；AVPlayer 音频容器 M4A/AAC/MP3/OGG/WAV/FLAC/AMR/APE；AC3/EAC3 MIME @22、DTS/TrueHD @23；API20 设备可能无 |
| K-21 | 10bit/4K60/AV1/VP9/VVC 能力探测与回退 | P0 | M1-C/M1.5 | C | 02-formats-codecs.md | 分辨率/帧率/profile/level/实例；回退软解/降分辨率/换引擎；真机 D 未验收；模拟器只验 1080p30 H.264 |
| K-22 | HDR10/HLG 识别、元数据与回退 | P0 | M1-C/M1.5 | C | 02-formats-codecs.md | AVPlayer HDR 能力；`preferredHdr`；SDR tone map/直通；显示亮度/色彩；真机 D 未验收 |
| K-23 | HDR Vivid 路由 | P1 | M2 | C | 02-formats-codecs.md | `OH_MD_KEY_VIDEO_IS_HDR_VIVID` @11；强制 AVPlayer；设备/显示链路；Native 不承诺；真机 D 未验收 |
| K-24 | HDR10+/DV 选择性支持 | P1 | M2 | C | 02-formats-codecs.md | 仅在 AVPlayer/设备支持时；不做全 Dolby Vision Profile；HDR10+ 解码器边界待验证 |
| K-25 | 不支持格式提示/能力矩阵/claims 口径 | P0 | M1-C | E | 02-formats-codecs.md | 不宣称“全格式”；UI 给出原因/替代；与 T-07/T-10 口径一致；错误码到文案 |
| K-26 | faststart/moov/索引/分片容器怪例 | P0 | M1-C | E | 02-formats-codecs.md | MP4 moov 末尾、MKV cues、TS 拼接、HLS 分片；seek 可用性探测；损坏文件容错 |
| K-27 | AVS3 解码/播放 | P2 | M3 | C | 02-formats-codecs.md | 架构基线默认 P2；低价值/高成本；仅探测到设备/库支持时展示；不进入 M1/M2 |
| K-28 | ISO/BDMV 镜像播放 | P2 | M3 | C | 02-formats-codecs.md | 需 demux/导航/加密边界；个人使用不承诺；与 360 同属长尾 |
| K-29 | 360/VR 投影与视角 | P2 | M3 | C | 02-formats-codecs.md | GLES 后处理/陀螺仪/触控视角；设备能力；M1/M2 不做 |

### 2.3 文档 03：视频渲染、同步与帧调度（K-30..K-35，6 项）

| ID | 功能 | 优先级 | 目标里程碑 | 验收等级 E/D/C | 研究文档 | 依赖/备注 |
|---|---|---|---|---|---|---|
| K-30 | NativeWindow direct surface 零拷贝 | P1 | M2 | D | 03-video-render-sync.md | `external_window.h`；NativeImage/GLES 仅 SDR/非 DRM/非 HDR 后处理；真机 D 未验收 |
| K-31 | RenderOutputBufferAtTime 帧调度 | P1 | M2 | D | 03-video-render-sync.md | 渲染时间戳/VSync；迟到帧丢弃；与 AudioClock 对齐；真机 D 未验收 |
| K-32 | VSync/DisplaySoloist/VRR/24p cadence | P1 | M2 | D | 03-video-render-sync.md | `native_display_soloist`；60/120Hz；24p 3:2；真机 D 未验收 |
| K-33 | A/V 同步漂移与音频时钟对齐 | P0 | M1-C/M1.5 | E | 03-video-render-sync.md | `GetAudioTimestampInfo`/`GetLatency`；漂移阈值；无音频 fallback；真机音频延迟 D 未验收 |
| K-34 | HDR 元数据/CSC/tone mapping | P1 | M2 | C | 03-video-render-sync.md | HDR10/HLG/Vivid 元数据；CSC 矩阵；显示能力；Native 仅 SDR；真机 D 未验收 |
| K-35 | GLES/NativeImage 后处理 | P2 | M3 | D | 03-video-render-sync.md | 锐化/色彩/360；性能/功耗；默认关闭；与 V-12 视觉特效边界 |

### 2.4 文档 04：音频管线、音轨与音效（A-01..A-14，14 项）

| ID | 功能 | 优先级 | 目标里程碑 | 验收等级 E/D/C | 研究文档 | 依赖/备注 |
|---|---|---|---|---|---|---|
| A-01 | 音轨发现/切换/记忆 | P0 | M1-C | E | 04-audio.md | AVPlayer TrackDescription；按文件记忆；切换失败回滚；与 K-08 协同；无障碍标签 |
| A-02 | OHAudio 渲染管线（NORMAL/FAST） | P1 | M2 | D | 04-audio.md | `native_audiorenderer.h`；采样率/声道/PCM；FAST 低延迟限制；倍速/Sonic；真机 D 未验收 |
| A-03 | 采样率/声道/PCM 协商与 downmix | P1 | M2 | D | 04-audio.md | 设备支持范围；重采样；声道映射；AudioVivid 边界；真机 D 未验收 |
| A-04 | 音频焦点/中断状态机 | P0 | M1-C/M1.5 | E | 04-audio.md | `audioInterrupt`；来电/其他应用；暂停/降低音量/恢复；Native 自建状态机；真机 D 未验收 |
| A-05 | 耳机/蓝牙/路由变化 | P0 | M1-C/M1.5 | D | 04-audio.md | 拔出暂停/切换；A2DP/LE Audio；设备差异；真机 D 未验收 |
| A-06 | 音量/静音控制 | P0 | M1-C | E | 04-audio.md | 系统音量 vs 播放器增益；手势联动；静音状态；与 G-05 协同 |
| A-07 | EQ | P1 | M2 | D | 04-audio.md | 系统 EQ/AudioSuite 或自建；频段/预设；真机听感；不夸大声学效果 |
| A-08 | 音频延迟校准 | P1 | M2 | D | 04-audio.md | 蓝牙延迟；手动校准；与字幕/画面同步；真机 D 未验收 |
| A-09 | 音量增强 | P1 | M2 | D | 04-audio.md | 限幅/削波保护；系统能力；不做失真宣传 |
| A-10 | 夜间模式/DRC | P1 | M2 | D | 04-audio.md | 动态范围压缩；对白增强；真机听感；可关闭 |
| A-11 | EAC3/AC3 直通实验 | P1 | M2 | C | 04-audio.md | HDMI/eARC 设备能力；系统直通 API 待验证；失败回 PCM；不承诺 |
| A-12 | AudioVivid 解码/输出 | P2 | M3 | C | 04-audio.md | `OH_AVCODEC_MIMETYPE_AUDIO_VIVID` @11；设备/输出链路；不承诺 |
| A-13 | 后台/息屏音频播放 | P0 | M1-C/M1.5 | D | 04-audio.md | 连续任务 + AVSession；音频焦点；锁屏控制；真机 D 未验收；与 C-08/C-11 协同 |
| A-14 | 音乐模式（音频库/播放页） | P2 | M3 | E | 04-audio.md | 纯音频 UI/封面/歌词边界；复用播放器；M3 |

### 2.5 文档 05：字幕系统（S-01..S-17，17 项）

| ID | 功能 | 优先级 | 目标里程碑 | 验收等级 E/D/C | 研究文档 | 依赖/备注 |
|---|---|---|---|---|---|---|
| S-01 | SRT/VTT 文本字幕解析/渲染 | P0 | M1-C | E | 05-subtitles.md | 时间轴/重叠/转义；VTT cue 设置；独立渲染层；SRT 性能预算 |
| S-02 | ASS/SSA 基础解析/渲染 | P0 | M1-C | E | 05-subtitles.md | 对话/基础样式；复杂特效走 libass P1；样式降级；性能预算 |
| S-03 | SMI/SUB best-effort | P0 | M1-C | E | 05-subtitles.md | 编码/时间轴兼容；失败提示；不承诺全部变体；与 S-04 协同 |
| S-04 | 字幕编码识别 | P0 | M1-C | E | 05-subtitles.md | UTF-8/UTF-16/GBK/Big5/Shift-JIS/BOM；BOM/启发式/用户手选；乱码修复 |
| S-05 | 外挂字幕自动匹配 | P0 | M1-C | E | 05-subtitles.md | 同名/语言后缀/目录；多候选排序；隐私目录不扫；与 L-14 协同 |
| S-06 | 内嵌字幕轨发现/选择 | P0 | M1-C | E | 05-subtitles.md | AVPlayer TrackDescription；MKV/MP4；无字幕轨提示；与 K-08 协同 |
| S-07 | 字幕延迟调整与记忆 | P0 | M1-C | E | 05-subtitles.md | ±ms 步进；按文件记忆；与音频延迟区分；快捷复位 |
| S-08 | 字幕样式/字体/字号/颜色/描边/阴影/背景 | P0 | M1-C | E | 05-subtitles.md | 全局/文件级；系统字体限制；预设；可读性；与 V-09 主题协同 |
| S-09 | 字幕位置/安全区/行数/防重叠 | P0 | M1-C | E | 05-subtitles.md | 安全区/刘海/手势区；双字幕布局；防遮挡；与 G-11 协同 |
| S-10 | 双字幕 | P0 | M1-C/M1.5 | E | 05-subtitles.md | 主/副字幕轨；上下布局；双 ASS 性能；按文件记忆；与 S-11 协同 |
| S-11 | 字幕轨/延迟/样式按文件记忆 | P0 | M1-C | E | 05-subtitles.md | RDB/preferences；文件指纹；迁移；隐私锁 |
| S-12 | PGS/VobSub 位图字幕 | P1 | M2 | E | 05-subtitles.md | 位图解码/缓存/缩放；性能；字体无关；真机 D 性能未验收 |
| S-13 | TTML | P1 | M2 | E | 05-subtitles.md | XML/样式/区域；XXE 防护；与 VTT 边界 |
| S-14 | 完整 ASS/libass/字体子集 | P1 | M2 | D | 05-subtitles.md | libass/fontconfig OHOS 可行性待验证；字体访问限制；LGPL；真机性能 D |
| S-15 | 字幕搜索/下载 | P1 | M2 | D | 05-subtitles.md | 第三方源/API 合规；匹配/评分；隐私；待验证 |
| S-16 | 弹幕 | P2 | M3 | E | 05-subtitles.md | 弹幕源/渲染/屏蔽；性能；版权边界；M3 |
| S-17 | AI 字幕翻译 | P2 | M3 | C | 05-subtitles.md | 端侧/云 API；隐私；成本；不默认上传；不承诺准确率 |

### 2.6 文档 06：播放控制、播放器 UI 与手势（P-01..P-18、G-01..G-20，38 项）

#### 2.6.1 播放控制（P-01..P-18）

| ID | 功能 | 优先级 | 目标里程碑 | 验收等级 E/D/C | 研究文档 | 依赖/备注 |
|---|---|---|---|---|---|---|
| P-01 | 播放/暂停与中央 OSD | P0 | M1-C | E | 06-player-ui-gestures.md | 单击/双击；状态同步；错误态；无障碍；与 G-01/G-03 协同 |
| P-02 | 进度条拖动/点击/精确 seek | P0 | M1-C | E | 06-player-ui-gestures.md | 缓冲态/关键帧 seek；拖动预览 P1；seek 中状态；与 K-06 协同 |
| P-03 | 倍速 0.25-4x 预设/微调 | P0 | M1-C | E | 06-player-ui-gestures.md | AVPlayer speed；Native 时钟；音调；范围边界；与 A-02 协同 |
| P-04 | 音调校正/时间伸缩 | P0 | M1-C/M1.5 | E | 06-player-ui-gestures.md | Sonic/系统能力；0.25x/4x 质量；真机听感 D 未验收 |
| P-05 | 长按临时倍速 | P0 | M1-C | E | 06-player-ui-gestures.md | 手势冲突；松开恢复；HUD；无障碍替代；与 G-03 协同 |
| P-06 | 倍速记忆（文件/全局） | P0 | M1-C | E | 06-player-ui-gestures.md | 按文件/目录；恢复策略；重置入口；与 L-11 协同 |
| P-07 | A-B 循环 | P0 | M1-C | E | 06-player-ui-gestures.md | 设 A/B/清除；边界；与章节/进度条；记忆 |
| P-08 | 逐帧/单帧步进 | P0 | M1-C/M1.5 | E | 06-player-ui-gestures.md | AVPlayer seek 精度；Native 帧步进；硬解 D 未验收 |
| P-09 | 章节解析/导航 | P0 | M1-C | E | 06-player-ui-gestures.md | MP4/MKV 章节；跳转列表；无章节降级；与 L-05 协同 |
| P-10 | 断点续播/继续观看 | P0 | M1-C | E | 06-player-ui-gestures.md | 进度阈值；完成判定；多文件；隐私锁；与 L-08 协同 |
| P-11 | 完成行为（询问/连播/循环/停住/退出） | P0 | M1-C | E | 06-player-ui-gestures.md | 全局默认+单文件；倒计时；播放列表边界；与 L-12 协同 |
| P-12 | 跳过片头/片尾 | P1 | M2 | E | 06-player-ui-gestures.md | 手动标记/自动规则；按钮；记忆；误跳撤销 |
| P-13 | 拖动预览/缩略图 seek | P1 | M2 | E | 06-player-ui-gestures.md | AVImageGenerator；缓存；性能；真机 D 未验收 |
| P-14 | 截图/截帧 | P1 | M2 | E | 06-player-ui-gestures.md | AVImageGenerator/Display capture；DRM/隐私限制；保存；与 X-12 协同 |
| P-15 | 书签 | P1 | M2 | E | 06-player-ui-gestures.md | 时间点/备注；列表；导出；与续播区分 |
| P-16 | 睡眠定时 | P0 | M1-C/M1.5 | E | 06-player-ui-gestures.md | 定时/播完本集；倒计时；后台/息屏；取消；与 C-08 协同 |
| P-17 | 保持亮屏 | P0 | M1-C | E | 06-player-ui-gestures.md | 播放态/暂停态；系统窗口标志；省电策略 |
| P-18 | 录制/GIF | P2 | M3 | D | 06-player-ui-gestures.md | 屏幕录制/转码；DRM 禁止；性能/存储；M3 |

#### 2.6.2 手势与播放器 UI（G-01..G-20）

| ID | 功能 | 优先级 | 目标里程碑 | 验收等级 E/D/C | 研究文档 | 依赖/备注 |
|---|---|---|---|---|---|---|
| G-01 | 播放器布局/OSD 自动隐藏 | P0 | M1-C | E | 06-player-ui-gestures.md | 全屏/迷你/横竖屏；自动隐藏；点击唤醒；无障碍；与 V-03 协同 |
| G-02 | 控制栏/缓冲/加载态 | P0 | M1-C | E | 06-player-ui-gestures.md | 播放/暂停/进度/时间/缓冲；错误/加载；状态机；与 V-05 协同 |
| G-03 | 单击/双击手势 | P0 | M1-C | E | 06-player-ui-gestures.md | 双击播放/暂停；单击 OSD；手势冲突；与 P-01 协同 |
| G-04 | 横滑 seek + HUD | P0 | M1-C | E | 06-player-ui-gestures.md | 方向/阈值/加速度；HUD；与进度条同步；与 V-04 协同 |
| G-05 | 竖滑亮度/音量 + HUD | P0 | M1-C | E | 06-player-ui-gestures.md | 左亮度/右音量；系统权限；边界；HUD；与 A-06 协同 |
| G-06 | 捏合缩放/平移画面 | P0 | M1-C | E | 06-player-ui-gestures.md | 缩放/位移/双击复位；与裁剪/旋转；性能 |
| G-07 | 触摸锁 | P0 | M1-C | E | 06-player-ui-gestures.md | 锁定控制；解锁手势；与屏幕锁定区分；防误触 |
| G-08 | 屏幕锁定/方向锁 | P0 | M1-C | E | 06-player-ui-gestures.md | 方向锁定；系统旋转；全屏/迷你；折叠；与 K-13/C-17 协同 |
| G-09 | 边缘防误触 | P0 | M1-C | E | 06-player-ui-gestures.md | 边缘手势区；系统返回；安全区；可配置；与 G-11 协同 |
| G-10 | 画面比例/裁剪/旋转/缩放预设 | P0 | M1-C | E | 06-player-ui-gestures.md | 适应/填充/16:9/4:3/原始/自定义；旋转 90°；记忆 |
| G-11 | 安全区/刘海/挖孔适配 | P0 | M1-C | E | 06-player-ui-gestures.md | 沉浸式/避让；横屏；折叠；字幕安全区；与 S-09 协同 |
| G-12 | 单手模式 | P0 | M1-C | E | 06-player-ui-gestures.md | 控件下移/缩小；手势可达；平板不启用 |
| G-13 | 无障碍布局/焦点顺序 | P0 | M1-C | E | 06-player-ui-gestures.md | 焦点/读屏/大字体；控件语义；键盘；与 T-03/T-04 协同 |
| G-14 | 媒体信息/统计面板 | P0 | M1-C | E | 06-player-ui-gestures.md | 编解码/分辨率/码率/HDR/帧率/丢帧/缓冲；诊断导出；与 T-08 协同 |
| G-15 | 空态/错误态/重试/诊断 | P0 | M1-C | E | 06-player-ui-gestures.md | 分类错误；重试/换引擎；复制诊断；无网络/权限；与 K-10 协同 |
| G-16 | 播放列表/队列 UI | P0 | M1-C | E | 06-player-ui-gestures.md | 当前项/选集与分集/拖拽/多选/删除/去重/搜索；与 L-12 协同 |
| G-17 | 字幕/音轨/倍速/投屏/PiP 入口 | P0 | M1-C | E | 06-player-ui-gestures.md | 面板层级；状态回显；不可用置灰；无障碍；与 S/A/C 协同 |
| G-18 | 分享/Open With UI | P0 | M1-C | E | 06-player-ui-gestures.md | 系统分享；文件/链接；深链；隐私；无 DRM 绕过；与 G-27/X-12 协同 |
| G-19 | 触觉/音效反馈 | P1 | M2 | E | 06-player-ui-gestures.md | 手势/按钮；可关闭；减少动效；性能 |
| G-20 | 外接键盘/手柄快捷键 | P1 | M2 | D | 06-player-ui-gestures.md | 方向键/空格/快进；焦点；2in1；真机 D 未验收 |

### 2.7 文档 07：媒体库、文件与元数据（L-01..L-21，21 项）

| ID | 功能 | 优先级 | 目标里程碑 | 验收等级 E/D/C | 研究文档 | 依赖/备注 |
|---|---|---|---|---|---|---|
| L-01 | DocumentViewPicker 文件导入 | P0 | M1-C | E | 07-media-library-files.md | `@ohos.file.picker`；视频/音频/字幕；多选；URI；模拟器 Picker 行为待验证 |
| L-02 | PhotoViewPicker/AudioViewPicker 导入 | P0 | M1-C/M1.5 | E | 07-media-library-files.md | photoAccessHelper；不申请 READ_IMAGEVIDEO/READ_AUDIO；复制沙箱；真机 D 待验证 |
| L-03 | PhotoPickerComponent 内嵌选择 | P0 | M1-C/M1.5 | E | 07-media-library-files.md | `@ohos.file.PhotoPickerComponent`；API/设备限制待验证；无权限方案 |
| L-04 | 持久 URI 与沙箱复制 | P0 | M1-C | E | 07-media-library-files.md | `FILE_ACCESS_PERSIST`；Picker URI 跨重启不保证；复制策略/配额/校验 |
| L-05 | 元数据提取 | P0 | M1-C | E | 07-media-library-files.md | AVMetadataExtractor；时长/分辨率/编码/封面；失败降级；与 G-14 协同 |
| L-06 | 缩略图/封面生成 | P1 | M2 | E | 07-media-library-files.md | AVImageGenerator；尺寸/缓存；DRM 禁止；并发限制；真机性能 D |
| L-07 | 媒体库扫描/增量/重扫 | P0 | M1-C | E | 07-media-library-files.md | Picker 授权目录；增量；大目录；中断恢复；与 L-15 协同 |
| L-08 | 历史/最近/继续观看 | P0 | M1-C | E | 07-media-library-files.md | 进度/完成阈值；隐私锁；清理；与 P-10 协同 |
| L-09 | 搜索/筛选/排序 | P0 | M1-C | E | 07-media-library-files.md | 标题/文件名/类型/时长；中文分词边界；1 万条；与 L-15 协同 |
| L-10 | 收藏/合集 | P1 | M2 | E | 07-media-library-files.md | 收藏夹/标签；排序；导入导出；隐私 |
| L-11 | 播放列表 CRUD | P0 | M1-C | E | 07-media-library-files.md | 新建/重命名/删除/添加/移除；重复项；持久化；与 P-06/L-12 协同 |
| L-12 | 队列 CRUD/排序/多选/去重/搜索 | P0 | M1-C | E | 07-media-library-files.md | 拖拽排序；多选；去重；队列与列表关系；AVPlayer playlist；与 G-16 协同 |
| L-13 | M3U/PLS 导入导出 | P1 | M2 | E | 07-media-library-files.md | 相对路径/编码；网络 URL；导出；路径安全 |
| L-14 | 隐私目录排除 | P0 | M1-C | E | 07-media-library-files.md | 排除规则；扫描/缩略图/搜索；隐私锁；不写入日志；与 X-03 协同 |
| L-15 | 1 万条库性能与缓存 | P1 | M1.5 | D | 07-media-library-files.md | 分页/虚拟列表/索引；缩略图 LRU；冷启动；真机 D 未验收 |
| L-16 | 海报墙 | P1 | M2 | E | 07-media-library-files.md | 栅格/卡片/懒加载；平板列数；性能；与 V-08 协同 |
| L-17 | TMDB/NFO 刮削 | P1 | M2 | D | 07-media-library-files.md | 网络/API key；NFO 解析；匹配；隐私；失败降级；真机 D |
| L-18 | WiFi（Wi-Fi）传输 | P1 | M2 | D | 07-media-library-files.md | 局域网 HTTP 服务；二维码；token；仅 LAN；真机 D；与 X-08 协同 |
| L-19 | 下载/离线 | P1 | M2 | D | 07-media-library-files.md | 下载队列/断点/校验；DRM 边界；存储配额；真机 D |
| L-20 | 备份/恢复 | P1 | M2 | E | 07-media-library-files.md | 设置/播放列表/进度；版本兼容；隐私；不备份凭据 |
| L-21 | Trakt 同步 | P2 | M3 | C | 07-media-library-files.md | OAuth/隐私；不承诺；可关闭；M3 |

### 2.8 文档 08：网络来源与协议（N-01..N-18，18 项）

| ID | 功能 | 优先级 | 目标里程碑 | 验收等级 E/D/C | 研究文档 | 依赖/备注 |
|---|---|---|---|---|---|---|
| N-01 | HTTP/HTTPS 播放 | P0 | M1-C | E | 08-network-sources.md | AVPlayer；headers；TLS；cleartext 限制；重定向；`INTERNET` 权限 |
| N-02 | HLS 播放 | P0 | M1-C/M1.5 | E | 08-network-sources.md | m3u8/分片/多码率/直播；AVPlayer；DRM 边界；直播延迟 D 未验收 |
| N-03 | DASH 播放 | P0 | M1-C/M1.5 | C（E 仅 MPD 解析/拒绝/错误路径） | 08-network-sources.md | mpd；AVPlayer 的 HLS/DASH 码率 API 有引用，但 setSource 注释未列 DASH；支持边界待验证；DASH VOD 实播需设备证据；DRM/多 Period C；直播不支持 |
| N-04 | HTTP-FLV | P1 | M2 | E | 08-network-sources.md | AVPlayer 多码率/直播；低延迟；架构覆盖但非 M1 P0 |
| N-05 | 网络能力探测 + URL 历史/headers | P0 | M1-C | E | 08-network-sources.md | 协议/连通性/码率；URL 历史；自定义 header；敏感 header 脱敏；与 X-06 协同 |
| N-06 | Range/seek/缓存/超时/重连 | P0 | M1-C | E | 08-network-sources.md | Range 支持探测；seek 回退；缓存；指数退避；直播重连；错误码 |
| N-07 | MediaSourceLoader/自定义数据源 | P1 | M2 | E | 08-network-sources.md | @since 18；SMB/代理/解密前置；背压；取消；真机 D |
| N-08 | WebDAV 浏览/鉴权/播放 | P1 | M2 | D | 08-network-sources.md | PROPFIND/207/XML；Basic/Digest/Bearer；Range；libcurl；真机 D；与 X-09 协同 |
| N-09 | SMB 浏览/播放 | P1 | M2 | D | 08-network-sources.md | 双 ABI 独立传输目标，SMB 在 G-E2 关闭前禁用。SMB2/3 signing/seal，NTLM/Kerberos 认证边界，Engine C 或 LAN 代理，真机吞吐 D 待验。[N-09 独立目标](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/N09-SMB-transport-20261122.md) |
| N-10 | DLNA/UPnP 发现/浏览/播放 | P1 | M2 | D | 08-network-sources.md | SSDP/SOAP/DIDL；无认证风险；HTTP URL 交 A；真机 D；与 X-09 协同 |
| N-11 | FTP/SFTP | P2 | M3 | C | 08-network-sources.md | 构建基线 `--disable-ftp`/`--without-libssh2`，不可交付；M2 不承诺、入口隐藏；恢复需 libssh2 pin/SBOM/NOTICE/CVE 评审；与 X-05 协同 |
| N-12 | NFS | P2 | M3（实验，不承诺） | C | 08-network-sources.md | 系统支持/第三方库待验证；挂载/权限；个人使用；不承诺 |
| N-13 | RTSP | P1 | M3（ADR-006 门禁；统计计入 M2 69，M2 不交付） | D | 08-network-sources.md | FFmpeg demux/自定义 AVIO；RTP/RTCP；低延迟；M2 只发布 base、不构建 net 变体，RTSP 默认不交付；真机 D 未验收 |
| N-14 | RTMP | P2 | M3 | C | 08-network-sources.md | 种子列 P1/M2，架构基线明确降为 P2；低价值/高成本；默认不做；冲突已记录 |
| N-15 | 云盘 | P2 | M3 | C | 08-network-sources.md | 各云 OAuth/限流/隐私；不承诺；M3 |
| N-16 | Plex/Emby/Jellyfin | P2 | M3 | C | 08-network-sources.md | API/转码/直连；鉴权；M3 |
| N-17 | IPTV/EPG | P2 | M3 | C | 08-network-sources.md | M3U/XMLTV；直播/回看；合规；M3 |
| N-18 | 网络诊断/测速/日志 | P1 | M2 | E | 08-network-sources.md | 连通性/DNS/RTT/带宽；诊断导出；隐私脱敏；与 T-08 协同 |

### 2.9 文档 09：投屏、后台、PiP 与多设备（C-01..C-16，16 项）

| ID | 功能 | 优先级 | 目标里程碑 | 验收等级 E/D/C | 研究文档 | 依赖/备注 |
|---|---|---|---|---|---|---|
| C-01 | AVSession 创建/元数据/播放状态 | P0 | M1-C/M1.5 | D | 09-cast-background-pip.md | `@ohos.multimedia.avsession`；mediaUri；播放状态；一个 Ability 一个 session；真机 D 未验收 |
| C-02 | 媒体通知/锁屏控制 | P0 | M1-C/M1.5 | D | 09-cast-background-pip.md | AVSession/通知；封面/标题；锁屏；真机 D 未验收 |
| C-03 | 耳机/媒体键 | P0 | M1-C/M1.5 | D | 09-cast-background-pip.md | 播放/暂停/上下曲；按键映射；真机 D 未验收 |
| C-04 | AVCastPicker/AVCastController | P1 | M2 | D | 09-cast-background-pip.md | 系统投屏选择器；能力探测；真机 D 未验收 |
| C-05 | 投屏 mediaUri + LAN HTTP 代理 | P1 | M2 | D | 09-cast-background-pip.md | 本地/鉴权源必须代理；`AVMediaDescription.mediaUri` 必填；真机 D；与 C-12/X-08 协同 |
| C-06 | 投屏失败回滚/本地恢复 | P1 | M2 | E | 09-cast-background-pip.md | 连接失败/中断；恢复本地播放；进度一致；UI 明示 |
| C-07 | DLNA 渲染器 | P2 | M3 | D | 09-cast-background-pip.md | 第三方渲染器；发现/控制；M3；与 N-10 协同 |
| C-08 | 后台连续任务 | P0 | M1-C/M1.5 | D | 09-cast-background-pip.md | AUDIO_PLAYBACK；API20 单连续任务/API21+ 多任务（SDK 注释不完整，待真机/文档复核；仅作设计假设，不对外承诺）；真机 D 未验收 |
| C-09 | PiP 入口/动作/控制面板 | P0 | M1-C/M1.5 | D | 09-cast-background-pip.md | `@ohos.PiPWindow`；`isPiPEnabled`；navigationId/handleId/stateChange/controlPanelActionEvent；phone/tablet/2in1；TV 不支持；真机 D 未验收 |
| C-10 | PiP SurfaceLease pin/恢复 | P0 | M1-C/M1.5 | D | 09-cast-background-pip.md | 当前页 XComponent lease；pin；恢复；SurfaceLoss；与 K-04/K-13 协同 |
| C-11 | 息屏音频播放 | P0 | M1-C/M1.5 | D | 09-cast-background-pip.md | 连续任务+AVSession；息屏控制；真机 D 未验收；与 A-13 协同 |
| C-12 | 投屏代理安全 | P1 | M2 | D | 09-cast-background-pip.md | 绑定 LAN IP/随机 token/TTL/allowlist/路径规范化/Range/并发/结束即停；与 X-08 协同 |
| C-13 | 外接显示/HDMI | P1 | M2 | C | 09-cast-background-pip.md | 多屏/显示模式；HDMI 音频；设备能力；真机 D 未验收 |
| C-14 | 跨设备续播/handoff | P2 | M3 | C | 09-cast-background-pip.md | 不承诺；账号/网络/隐私；M3 |
| C-15 | DLNA server | P2 | M3 | D | 09-cast-background-pip.md | 局域网媒体服务；安全；M3 |
| C-16 | 远程控制/网页遥控 | P2 | M3 | D | 09-cast-background-pip.md | 局域网 HTTP/WS；配对/token；安全；M3 |

### 2.10 文档 10：应用外壳、自适应与多窗口（G-21..G-27、C-17..C-18，9 项）

| ID | 功能 | 优先级 | 目标里程碑 | 验收等级 E/D/C | 研究文档 | 依赖/备注 |
|---|---|---|---|---|---|---|
| G-21 | Navigation/应用外壳/状态管理 V2 | P0 | M1-C | E | 10-app-shell-adaptive.md | Navigation/NavPathStack；HdsTabs/标准 Tabs；@ComponentV2/@Local/@Param 与 V1 互操作；页面栈；启动；与 90 转场协同 |
| G-22 | 手机/平板/折叠/2in1 响应式布局基础 | P0 | M1-C/M1.5 | E | 10-app-shell-adaptive.md | 断点/栅格/横竖屏；折叠基础；安全区；模拟器部分可验；完整形态 G-23 |
| G-23 | 平板/折叠完整形态与悬停/分栏 | P1 | M2 | D | 10-app-shell-adaptive.md | 悬停/平行视界/分栏；真机 D 未验收 |
| G-24 | 迷你播放器/全屏持久 Surface 宿主 | P1 | M2 | E | 10-app-shell-adaptive.md | 主画面根级 XComponent 常驻；mini/full 同一根 XComponent/同一 lease（K-04）；返回；与 K-04 协同 |
| G-25 | TV 模式/布局 | P2 | M3 | D | 10-app-shell-adaptive.md | TV 独立 M3；不承诺 PiP/HdsTabs/视觉组件；遥控焦点；真机 D |
| G-26 | 设置/feature flag/数据层 | P0 | M1-C | E | 10-app-shell-adaptive.md | RDB/preferences/Asset Store；主题/语言/播放默认；迁移；与 X-05 协同 |
| G-27 | Open With/深链/文件关联 | P0 | M1-C | E | 10-app-shell-adaptive.md | Want/uri；冷启动；权限；安全校验；与 X-12 协同 |
| C-17 | 多窗口基础 | P0 | M1-C/M1.5 | D | 10-app-shell-adaptive.md | 分屏/悬浮；窗口尺寸变化；Surface/时钟恢复；真机 D 未验收 |
| C-18 | 多窗口/折叠高级 | P1 | M2 | D | 10-app-shell-adaptive.md | 拖拽/跨窗口/多实例；状态恢复；真机 D 未验收 |

### 2.11 文档 11：安全、隐私与权限（X-01..X-12，12 项）

| ID | 功能 | 优先级 | 目标里程碑 | 验收等级 E/D/C | 研究文档 | 依赖/备注 |
|---|---|---|---|---|---|---|
| X-01 | 权限矩阵与运行时权限引导 | P0 | M1-C/M1.5 | E | 11-security-privacy.md | INTERNET/GET_NETWORK_INFO/KEEP_BACKGROUND_RUNNING/FILE_ACCESS_PERSIST/ACCESS_BIOMETRIC/PRIVACY_WINDOW/VIBRATE（触觉启用时）；STORE_PERSISTENT_DATA 默认不声明；不申请 READ_IMAGEVIDEO/READ_AUDIO |
| X-02 | 首次启动/隐私引导 | P0 | M1-C | E | 11-security-privacy.md | 隐私政策/权限说明；拒绝路径；不阻塞本地播放；与 G-27 协同 |
| X-03 | 隐私锁基础 | P0 | M1-C/M1.5 | E | 11-security-privacy.md | PIN/生物识别；媒体库/播放器；失败锁定；不写日志；真机生物识别 D 待验证 |
| X-04 | 隐私锁完整/儿童锁 | P1 | M2 | E | 11-security-privacy.md | 应用锁/目录锁/儿童模式；恢复；家长控制边界 |
| X-05 | 凭据存储（Asset Store） | P1 | M2 | E | 11-security-privacy.md | `@ohos.security.asset`；STORE_PERSISTENT_DATA 仅显式“记住密码”；不明文 |
| X-06 | 日志脱敏/Release 配置 | P0 | M1-C | E | 11-security-privacy.md | `%{private}`；关闭 debug/coredump；诊断导出脱敏；与 T-08 协同 |
| X-07 | TLS/cleartext/network_config | P0 | M1-C | E | 11-security-privacy.md | `@ohos.net.networkSecurity`；HTTPS 默认；明文白名单；证书错误；与 N-01 协同 |
| X-08 | 局域网代理安全 | P1 | M2 | D | 11-security-privacy.md | SSRF/路径穿越/token/TTL/绑定网卡/allowlist/Range/并发/结束即停；与 C-12 协同 |
| X-09 | DLNA XXE/SSDP 放大 | P1 | M2 | D | 11-security-privacy.md | XML 禁用外部实体；LOCATION 校验；SSDP 限速；无认证；与 N-10 协同 |
| X-10 | SMB 安全 | P1 | M2 | D | 11-security-privacy.md | 禁 SMB1/guest/NTLMv1；signing/seal；凭据；禁明文 NTLM_USER_FILE；与 N-09 协同 |
| X-11 | FFmpeg/libsmb2/libcurl 许可证/CVE/SBOM | P1 | M2 | E | 11-security-privacy.md | 仅 LGPL；无 GPL/nonfree/network；NOTICE/源码/重链接；CVE 扫描；与 K-37/K-38 协同 |
| X-12 | URL scheme/深链/分享隐私 | P0 | M1-C | E | 11-security-privacy.md | 参数校验/路径穿越；不导出 DRM；分享 token；外部来源确认；与 G-18/G-27 协同 |

### 2.12 文档 12：构建、Native 与打包（K-36..K-40，5 项）

| ID | 功能 | 优先级 | 目标里程碑 | 验收等级 E/D/C | 研究文档 | 依赖/备注 |
|---|---|---|---|---|---|---|
| K-36 | OHOS 工具链/CMake/Ninja 交叉构建 | P1 | M0.5 | D | 12-build-native.md | WSL2/Docker；arm64-v8a/x86_64；SDK 26；构建记录；真机运行 D |
| K-37 | FFmpeg LGPL 构建配置 | P1 | M2 | D | 12-build-native.md | 禁网 base，动态 `.so`，源码、NOTICE 和重链接材料。[K-37 构建配置](12-build-native.md#k-37-ffmpeg-lgpl-构建配置) |
| K-38 | libsmb2/libcurl 构建与 pin | P1 | M2 | D | 12-build-native.md | libsmb2 源码锁定与双 ABI 核对，CVE 覆盖及 SMB 接入由 G-E2 验收。libcurl 精确 pin，统一 TLS，SBOM 与 CVE 扫描。[K-38 构建配置](12-build-native.md#k-38-libsmb2--libcurl-构建与-pin) |
| K-39 | ABI/SONAME/rpath/16KB 页/懒加载 | P1 | M2 | D | 12-build-native.md | `$ORIGIN`；libc++_shared；16KB 对齐；.so 懒加载；启动/包体；真机 D |
| K-40 | HAP 打包/签名/CI | P1 | M2 | E | 12-build-native.md | 签名/AGC；CI 产物；版本 pin；测试包；个人分发边界；不上架 |

### 2.13 文档 13：测试、无障碍与 i18n（T-01..T-10，10 项）

| ID | 功能 | 优先级 | 目标里程碑 | 验收等级 E/D/C | 研究文档 | 依赖/备注 |
|---|---|---|---|---|---|---|
| T-01 | i18n 简中/繁中/英 | P0 | M1-C | E | 13-testing-accessibility-i18n.md | 资源文件；zh-Hans/zh-Hant/en；日期/数字；切换即时生效；与 T-02 协同 |
| T-02 | 字符串外置/pseudo-l10n/RTL 准备 | P0 | M1-C | E | 13-testing-accessibility-i18n.md | 无硬编码；长度膨胀；RTL 镜像；文件名编码；与 T-01 协同 |
| T-03 | 读屏语义/焦点顺序 | P0 | M1-C/M1.5 | E | 13-testing-accessibility-i18n.md | accessibilityText/Group；播放器控件；读屏真机 D 待验证；与 G-13 协同 |
| T-04 | 大字体/高对比/减少动效 | P0 | M1-C | E | 13-testing-accessibility-i18n.md | 字体缩放；对比度；动效降级；布局不截断；与 V-02 协同 |
| T-05 | 设备/片源/网络测试矩阵 | P1 | M1-C | E | 13-testing-accessibility-i18n.md | API20/23/26；Kirin/骁龙；60/120Hz；平板/折叠/2in1；片源矩阵；1.2x 码率/1% 丢包/50ms 抖动 |
| T-06 | E/D/C 验收证据 | P1 | M1-C | E | 13-testing-accessibility-i18n.md | 每项证据/设备/构建/日期；无真机标未验收；不得模拟器代真机 |
| T-07 | claims matrix/不夸大 | P1 | M1-C | E | 13-testing-accessibility-i18n.md | 全格式/全特效/性能极致禁止；能力矩阵；对外文案 |
| T-08 | 诊断/反馈导出 | P0 | M1-C | E | 13-testing-accessibility-i18n.md | 日志/设备/能力/错误；脱敏；用户确认；分享；与 G-14/G-15 协同 |
| T-09 | 无障碍/i18n 审计 | P1 | M2 | E | 13-testing-accessibility-i18n.md | 读屏/焦点/大字体/对比度/语言；检查表；回归 |
| T-10 | 合规/许可证/上架边界复核 | P1 | M2 | E | 13-testing-accessibility-i18n.md | 个人使用/内部测试；未来上架重评；专利/隐私/许可；与 X-11 协同 |

### 2.14 文档 90：动效设计系统（V-01..V-08，8 项）

| ID | 功能 | 优先级 | 目标里程碑 | 验收等级 E/D/C | 研究文档 | 依赖/备注 |
|---|---|---|---|---|---|---|
| V-01 | 动效 token（时长/曲线/spring） | P0 | M1-C | E | 90-motion-design-system.md | fast/normal/expressive；spring 参数；统一常量；可测试；与 V-02 协同 |
| V-02 | 动效分级（完整/减少/关闭） | P0 | M1-C | E | 90-motion-design-system.md | 系统减少动效；播放态；低端设备；无动效兜底；与 T-04 协同 |
| V-03 | OSD 显隐动效 | P0 | M1-C | E | 90-motion-design-system.md | 淡入/位移；自动隐藏；手势唤醒；性能；与 G-01 协同 |
| V-04 | 手势 HUD 动效 | P0 | M1-C | E | 90-motion-design-system.md | seek/亮度/音量/长按倍速；数值滚动；防抖；与 G-04/G-05/P-05 协同 |
| V-05 | 加载/缓冲/错误动效 | P0 | M1-C | E | 90-motion-design-system.md | 骨架/指示器；错误出现；重试；低性能降级；与 G-02 协同 |
| V-06 | 页面转场 | P1 | M2 | E | 90-motion-design-system.md | Navigation/自定义转场；层级；返回手势；时长；与 G-21 协同 |
| V-07 | 迷你→全屏共享元素 | P1 | M2 | E | 90-motion-design-system.md | geometryTransition/共享容器；Surface 不重建；中断；与 G-24 协同 |
| V-08 | 列表/卡片/海报墙/播放列表动效 | P1 | M2 | E | 90-motion-design-system.md | 出现/排序/拖拽/删除；虚拟列表；性能预算；与 L-16/G-16 协同 |

### 2.15 文档 91：视觉设计与 HarmonyOS 特效（V-09..V-13，5 项）

| ID | 功能 | 优先级 | 目标里程碑 | 验收等级 E/D/C | 研究文档 | 依赖/备注 |
|---|---|---|---|---|---|---|
| V-09 | 主题（深/浅/系统/AMOLED） | P0 | M1-C | E | 91-visual-effects.md | 颜色 token；系统跟随；AMOLED 纯黑；对比度；播放态；与 V-01 协同 |
| V-10 | HDS 组件/hdsEffect/hdsMaterial | P1 | M2 | C | 91-visual-effects.md | UIDesignKit 导出 HdsTabs/HdsNavigation/HdsVisualComponent；HdsNavigation @since 18、HdsTabs @since 20、hdsMaterial @since 23；逐设备门控；非唯一路径；真机 D 未验收 |
| V-11 | uiMaterial/ImmersiveMaterial/systemMaterial | P1 | M2 | C | 91-visual-effects.md | API26；isImmersiveMaterialSupported；API20 无；禁止静态 import 高版本；降级；真机 D 未验收 |
| V-12 | 模糊/材质/阴影/光效/排版 | P1 | M2 | C | 91-visual-effects.md | blur/阴影/点光源/流光；GPU 预算；播放态禁用；低端降级；与 K-35 边界 |
| V-13 | 视觉特效 API/设备门控与播放态禁用 | P0 | M1-C | E | 91-visual-effects.md | 逐 API/设备门控；性能预算；可关闭；不影响解码/字幕；与 T-11 协同 |

### 2.16 文档 92：性能工程与基准（T-11..T-13，3 项）

| ID | 功能 | 优先级 | 目标里程碑 | 验收等级 E/D/C | 研究文档 | 依赖/备注 |
|---|---|---|---|---|---|---|
| T-11 | 性能预算与测量 | P0 | M1-C | E | 92-performance.md | 首帧/seek/CPU/GPU/内存/功耗/掉帧/AV drift；字幕/缩略图/媒体库并发；目标/实测/证据；DevEco Profiler |
| T-12 | 设备分级/自动降级 | P0 | M1-C | E | 92-performance.md | 能力/内存/屏幕/解码；降级顺序；用户可见提示；不夸大；与 K-12/V-13 协同 |
| T-13 | 首帧/seek/启动/内存/功耗基准 | P0 | M1.5 | D | 92-performance.md | Profiler/SmartPerf/hitrace；4K60/HDR/字幕/缩略图基准；高速相机/功率计；真机 D 未验收 |

### 2.17 文档 93：安全威胁模型（X-13..X-14，2 项）

| ID | 功能 | 优先级 | 目标里程碑 | 验收等级 E/D/C | 研究文档 | 依赖/备注 |
|---|---|---|---|---|---|---|
| X-13 | 威胁模型（代理/DLNA/投屏/凭据/日志） | P1 | M2 | E | 93-security-threat-model.md | STRIDE/攻击面/残余风险；与 11 章对齐；评审记录 |
| X-14 | 安全测试用例/红队 | P1 | M2 | E | 93-security-threat-model.md | SSRF/XXE/路径穿越/Range/并发/token 重放；证据；与 X-08/X-09/C-12 协同 |

### 2.18 文档 94：测试矩阵与验收（T-14..T-15，2 项）

| ID | 功能 | 优先级 | 目标里程碑 | 验收等级 E/D/C | 研究文档 | 依赖/备注 |
|---|---|---|---|---|---|---|
| T-14 | 稳定性 soak/1000 seek/100 切轨 | P0 | M1.5 | D | 94-test-matrix.md | 8h soak；错误注入；内存/句柄泄漏；真机 D 未验收 |
| T-15 | 自动化/hdc/UI 测试/错误注入 | P1 | M2 | D | 94-test-matrix.md | hdc/UI test；网络故障；权限拒绝；重启；多窗口；真机 D |

## 3. 统计与优先级分布

> 以下数字由本表逐行统计；Out 不计入 215。若后续增删 ID，必须同步本表、域映射、28 项对照表与 ROADMAP。

### 3.1 按优先级

| 优先级 | 数量 | 说明 |
|---|---:|---|
| P0 | 119 | 覆盖 28 个种子组；无真机项仍标未验收 |
| P1 | 74 | M2 差异化；部分依赖 M1.5 真机 |
| P2 | 22 | M3 长尾；允许只探测/延期 |
| 合计 | 215 | 与域映射合计一致 |

### 3.2 按验收等级

| 等级 | 数量 | 说明 |
|---|---:|---|
| E | 132 | 模拟器可验；不代表硬解/4K/HDR/性能 |
| D | 53 | 需真机；当前全部“未验收” |
| C | 30 | 能力依赖；必须先探测，不能承诺（含 N-03 DASH） |

### 3.3 按目标里程碑

| 里程碑 | 数量 | 说明 |
|---|---:|---|
| M0.5 | 1 | 构建/Spike |
| M1-C | 89 | 模拟器功能预览 |
| M1-C/M1.5 | 31 | 先功能后真机；D/C 证据在 M1.5 补 |
| M1.5 | 3 | 真机性能/能力验收 |
| M2 | 69 | 差异化；统计 69（含 N-13）、实际交付 68（N-13 统计计入但按 ADR-006 门禁 M3/M2 不交付；N-14 不计入；N-11/N-12 移 M3） |
| M3 | 22 | 长尾（含 N-12 NFS 实验项；不含 N-13，避免重复计数） |

> 215 = M0.5 1 + M1-C 89 + M1-C/M1.5 31 + M1.5 3 + M2 69 + M3 22；N-13 只计入 M2 69 的统计口径（M2 实际交付 68 项，N-13 按 M3 门禁单列），M3 列表中不再重复计数；N-12 计入 M3 22。

### 3.4 P0 收敛说明

- 28 个种子组拆成 119 个 P0 ID，平均约 4 个 ID/组；这是执行拆解，不是 28 个独立发布项。
- M1-C 的 exit criteria 按 28 组逐组验收；M1.5 只补 D/C 项的真机证据。
- 若进度压力出现，只能冻结“28 组”的边界，不能把 C 项写成“已支持”；可把组内增强项（例如 L-06 缩略图、L-15 万条性能、T-05/T-06/T-07 流程项）下沉到 M1.1/M2，但必须记录在 ROADMAP。
- 不建议再把 28 组扩成更多 P0 组；新增需求先进 P1/P2 池。

## 4. M1 P0 28 项对照表

> “覆盖 ID”只列 P0 拆解；P1/P2 的增强项不在本表。组是验收单位，ID 是执行单位。同一 ID 可覆盖多个种子组，表示共享能力（如 K-12 能力探测同时支撑硬解、性能与 HDR）；这不是重复计数。

| # | 种子项（P0/M1） | 覆盖 ID（P0 拆解） | M1 验收口径 | 备注 |
|---:|---|---|---|---|
| 1 | 播放内核与格式矩阵 | K-01、K-02、K-03、K-04、K-09、K-13、K-14、K-18、K-19、K-20、K-25、K-26 | M1-C 验状态机/Router/矩阵/错误路径；格式能力 C | 格式矩阵按设备探测；不承诺“全格式” |
| 2 | 硬解优先/软解回退/失败诊断 | K-10、K-11、K-12、K-21 | M1-C 验策略/诊断/回退；M1.5 真机验硬解 | 无真机全部标未验收；C 为主 |
| 3 | A/V 同步与 seek/起播/暂停/恢复 | K-05、K-06、K-07、K-33、P-01、P-02 | M1-C 验状态机/seek/首帧；M1.5 验音频延迟 | 模拟器只验 1080p30 H.264 软解 |
| 4 | 手势/触摸锁/边缘防误触/屏幕锁定 | G-01、G-02、G-03、G-04、G-05、G-06、G-07、G-08、G-09 | M1-C 验手势矩阵/锁/防误触 | 真机触控/折叠 D 未验收 |
| 5 | 画面比例/裁剪/旋转/缩放/安全区/方向锁 | G-06、G-08、G-10、G-11 | M1-C 验预设/旋转/安全区/方向锁 | 折叠/多窗口 D 未验收 |
| 6 | 倍速 0.25-4x/音调/长按/记忆 | P-03、P-04、P-05、P-06 | M1-C 验范围/长按/记忆；真机验音调 | 音调质量 D 未验收 |
| 7 | A-B/逐帧/章节 | P-07、P-08、P-09 | M1-C 验边界/章节/逐帧 UI | 逐帧硬解精度 D 未验收 |
| 8 | 单手/无障碍布局 | G-12、G-13、T-03、T-04 | M1-C 验单手/焦点/大字/高对比 | 读屏真机 D 待验证 |
| 9 | 断点续播/完成行为 | P-10、P-11、L-08 | M1-C 验阈值/询问/连播/循环/停住/退出 | 完成判定与隐私锁协同 |
| 10 | 播放列表/队列 CRUD/排序/多选/去重/搜索 | L-11、L-12、G-16 | M1-C 验 CRUD/拖拽/多选/去重/搜索 | 与 AVPlayer playlist 边界 |
| 11 | 媒体库基础（导入/历史/继续/搜索/排序/隐私排除） | L-01、L-02、L-03、L-04、L-05、L-07、L-08、L-09、L-14 | M1-C 验 Picker/沙箱/扫描/搜索/排除 | Picker/PhotoPicker 真机 D 待验证；不申请受限权限 |
| 12 | 媒体信息面板 | G-14、L-05 | M1-C 验字段/诊断/复制 | 生态信息与能力探测一致 |
| 13 | 字幕工作流（SRT/VTT/ASS/SSA/基础/SMI/SUB best-effort/编码/自动匹配/延迟/样式/防重叠/记忆） | S-01、S-02、S-03、S-04、S-05、S-06、S-07、S-08、S-09、S-11 | M1-C 验格式/编码/匹配/样式/防重叠/记忆 | 复杂 ASS/字体 D 未验收；PGS 见 S-12 P1 |
| 14 | 双字幕/音轨/字幕轨 | S-10、S-06、K-08、A-01、G-17 | M1-C 验双字幕/切轨/入口 | 双 ASS 性能 D 未验收 |
| 15 | AVSession/通知/锁屏/耳机/音频焦点 | C-01、C-02、C-03、A-04、A-05、A-06 | M1-C 验状态机；M1.5 真机验通知/锁屏/耳机/焦点 | D 为主；模拟器不可替代 |
| 16 | 后台/PiP/息屏音频 | C-08、C-09、C-10、C-11、A-13 | M1.5 真机验收 | PiP/TV/后台受设备限制；D 未验收 |
| 17 | 睡眠定时/保持亮屏 | P-16、P-17 | M1-C 验定时/取消/亮屏策略 | 后台/息屏组合 D 未验收 |
| 18 | 分享/导出 | G-18、G-27、X-12 | M1-C 验系统分享/Open With/深链校验 | 导出播放列表 M3U 为 L-13 P1；不做 DRM 绕过 |
| 19 | 首次启动/权限引导/隐私 | X-01、X-02、X-03、X-06、X-07、X-12 | M1-C 验引导/拒绝路径/隐私锁/日志/TLS | 生物识别/权限真机 D 待验证 |
| 20 | 空态/错误态/重试/诊断 | G-15、K-10、T-08 | M1-C 验分类错误/重试/诊断导出 | 错误码与脱敏一致 |
| 21 | 无障碍 | G-13、T-03、T-04 | M1-C 验语义/焦点/大字/高对比/减少动效 | 读屏真机 D 待验证 |
| 22 | i18n 简中/繁中/英 | T-01、T-02 | M1-C 验三语/长度/RTL 准备 | 文件名编码与字幕编码分开 |
| 23 | 主题深/浅/系统/AMOLED/动效分级 | V-01、V-02、V-03、V-04、V-05、V-09、V-13 | M1-C 验主题/动效分级/播放态禁用重特效 | HDS/材质 C；真机 D 未验收 |
| 24 | 手机/平板/折叠/多窗口基础 | G-21、G-22、G-26、C-17 | M1-C 验断点/栅格/分屏基础；M1.5 真机验折叠/多窗 | 多窗口 D 未验收；完整形态 G-23 P1 |
| 25 | 隐私锁基础 | X-03 | M1-C 验 PIN/锁定/失败次数 | 生物识别 D 待验证 |
| 26 | 性能预算/设备分级/自动降级 | T-11、T-12、T-13、T-14、K-12 | M1-C 验预算/分级/降级策略；M1.5 真机验基准/soak | 无真机不得宣称性能达标 |
| 27 | HTTP/HTTPS/HLS/DASH 能力探测 + URL 历史/headers | N-01、N-02、N-03、N-05、N-06 | M1-C 验播放/探测/历史/headers/Range | DASH 支持边界待验证；DRM/直播 C |
| 28 | HDR10/HLG/10bit/4K60/帧率/AV1 能力探测与回退 | K-12、K-21、K-22 | M1-C 验探测/回退/提示；M1.5 真机验 HDR/4K60/AV1 | 全部 C；无真机标未验收 |

**28 项自检结论**：28 行全部有覆盖 ID；119 个 P0 ID 均可回溯到 28 组；P0 组不新增、不缩水；C/D 项均写明未验收；RTMP 不在 28 项内，按架构基线 P2。备注列中的 P1/P2 引用（S-12、L-13、G-23）只用于说明边界，不计入 P0 覆盖。仍需六类 review 复核“28 项是否过宽”。

## 5. Out 清单（不做，不计入 215）

| ID | 功能 | 优先级 | 目标里程碑 | 验收等级 | 研究文档 | 不做理由/替代 |
|---|---|---|---|---|---|---|
| OUT-01 | 3D 播放 | 不做 | — | — | 02/03 | 需求低、渲染/片源/眼镜适配成本高；不做承诺 |
| OUT-02 | 文档/压缩包预览 | 不做 | — | — | 07 | 非播放器核心；用系统文件管理器/第三方 |
| OUT-03 | PVR/电视录制 | 不做 | — | — | 09 | 无 TV 调谐器/合规/存储成本；TV 仅 M3 播放 |
| OUT-04 | AI 超分 | 不做 | — | — | 03/91 | 功耗/效果/专利/片源风险；不做营销点 |
| OUT-05 | madVR | 不做 | — | — | 03 | Windows 专有渲染链；HarmonyOS 无对应管线 |
| OUT-06 | 跨平台同步 | 不做 | — | — | 10/07 | 个人使用/内部测试；账号/隐私/后端成本；跨设备 handoff 另议 P2 |
| OUT-07 | 8K | 不做 | — | — | 02 | 设备/解码/带宽/功耗不现实；不进入能力矩阵承诺 |
| OUT-08 | 全 Dolby Vision Profile | 不做 | — | — | 02 | 仅 K-24 选择性 DV；全 Profile 不承诺 |
| OUT-09 | 独立“文件夹视图/目录树浏览” | 不做（M1/M2 不承诺） | — | — | 07 | L-07 提供“扫描文件夹/导入”，L-09 提供“文件夹筛选”，但不提供目录树/面包屑/逐层进入的独立文件浏览器；避免与系统文件管理器重复。若产品后续要求，新增 ID 并单独立项（目录树/空目录/缺失目录/隐私过滤/大目录性能）。 |

**架构/合规不做项（不占 ID）**：单体 NativeEngine（已否决，三引擎分层）；DRM/防盗链绕过；GPL/nonfree FFmpeg 配置；未经真机验证的“全格式/全特效/性能极致”宣传。

## 6. 依赖、能力探测与 P0 风险

### 6.1 关键能力探测点

| 能力 | 探测信号/API | 影响 ID | 状态 |
|---|---|---|---|
| 容器/协议 | AVPlayer setSource 错误码/官方格式表；`MediaSource` 类型 | K-18、N-01..N-04 | AVPlayer 明确 MP4/TS/MKV、HLS/HTTP-FLV；DASH 待验证 |
| 视频解码 | `OH_AVCodec_GetCapability`、`IsHardware`、profile/level、实例数 | K-11、K-12、K-19、K-21 | 需逐设备探测；API20 与 22/23 差异 |
| 音频解码 | 同上；AC3/EAC3 @22、DTS/TrueHD @23、AudioVivid @11 | K-20、A-11、A-12 | API20 设备可能无；直通另测 |
| HDR | `AV_HDR_TYPE_VIVID`、`OH_MD_KEY_VIDEO_IS_HDR_VIVID`、`preferredHdr` | K-22、K-23、K-34 | HDR10/HLG/Vivid 能力依赖；真机 D |
| DRM | `drm` Kit、`mediaKeySystemInfoUpdate`、`setDecryptionConfig` | K-17、N-01..N-03 | 仅 AVPlayer；个人使用不承诺 |
| PiP | `PiPWindow.isPiPEnabled`、`isPiPActive` | C-09、C-10 | phone/tablet/2in1；TV 不支持；真机 D |
| 后台 | `backgroundTaskManager` 连续任务；AVSession | C-08、C-11、A-13 | API20 单任务/API21+ 多任务（SDK 注释不完整，待真机/文档复核；仅作设计假设，不对外承诺）；真机 D |
| 投屏 | `AVCastPickerHelper`、`getAVCastController`、`mediaUri` | C-04、C-05 | 必须 mediaUri；本地/鉴权源走 LAN 代理；真机 D |
| HDS/材质 | UIDesignKit 导出符号；`hdsMaterial` @23；`uiMaterial` @26 | V-10、V-11、V-12 | 逐 API/设备门控；禁止静态 import；真机 D |
| Picker/URI | DocumentViewPicker/PhotoViewPicker/PhotoPickerComponent；`fileshare.persistPermission` | L-01..L-04 | Picker 行为/URI 持久化待验证；不申请受限权限 |
| 字体/libass | fontconfig/系统字体访问；libass 构建 | S-14、S-08 | 待验证；许可证 LGPL/字体授权 |
| SMB | libsmb2 连接/吞吐；AVPlayer 代理 | N-09、C-05 | 真机吞吐未验收；禁 SMB1/guest/NTLMv1 |

### 6.2 P0 风险登记

| # | 风险 | 影响 | 当前处置 |
|---:|---|---|---|
| R-01 | 无真机，硬解/HDR/4K60/PiP/后台（M1.5）与投屏/SMB 吞吐（M2）无法验收 | M1.5/M1-A 受 M1.5 项证据约束不能宣称完成；投屏/SMB 按 M2 门禁，不阻塞 M1.5/M1-A；相关 P0 只能标“未验收” | 所有 D/C 项写明证据缺口；M1-C 只验功能/状态机；按里程碑分别签收 |
| R-02 | `compatibleSdkVersion 20` 与 API22/23/26 解码器/材质 API 的落差 | AC3/EAC3/DTS/TrueHD/AV1/VP9/VVC/DV、hdsMaterial/UI材质在 API20 设备可能不存在 | K-12 能力探测；运行时门控；降级/隐藏；禁止静态 import |
| R-03 | AVPlayer 原生容器边界（MP4/TS/MKV，HLS/HTTP-FLV；DASH 待验证） | AVI/WMV/RMVB/FLV/ASF/VOB 不能在 M1 由 A 播放 | Engine B/C M2；M1-C 明确不支持提示；不宣称全格式 |
| R-04 | HDR Vivid/DRM 仅 AVPlayer 且依赖设备/安全路径 | Native 引擎无法承诺；投屏/录制可能受限 | 强制 A；能力探测；个人使用不承诺 DRM |
| R-05 | 投屏必须 mediaUri + LAN 代理，本地/鉴权源不能直投 | 投屏功能受代理安全/网络/设备限制 | C-12/X-08 安全设计；失败回滚 C-06；真机 D |
| R-06 | libass/fontconfig、PGS/VobSub、TTML 在 OHOS 的可行性与许可证 | S-12/S-13/S-14 可能降级或延期 | 05 文档 Spike；LGPL/字体授权；失败保留基础字幕 |
| R-07 | HDS/UIDesignKit 逐符号/逐设备门控，TV/低端设备差异 | V-10/V-11/V-12 可能不可用 | 保留标准 ArkUI 路径；运行时探测；非唯一 UI 路径 |
| R-08 | Picker URI 跨重启不保证；PhotoPickerComponent 行为待验证 | L-01..L-04 的持久库可能失败 | 沙箱复制；FILE_ACCESS_PERSIST；失败提示/重新导入 |
| R-09 | 28 个 P0 种子组拆成 119 个 P0 ID，范围偏宽 | M1 排期风险；review 可能判定“P0 过宽” | 按 28 组验收；组内增强项可下沉；不新增 P0 组 |
| R-10 | RTMP 种子 P1 与架构基线 P2 冲突 | 范围/排期争议 | 以架构基线为准：N-14 P2/M3；记录在备注和 DECISIONS |

### 6.3 未解决项（必须在域文档/Spike 关闭）

1. DASH 在 AVPlayer 的完整支持边界（setSource 注释未列，码率/切轨 API 提及 HLS/DASH）——待验证。
2. API20 设备实际具备哪些 OHCodec MIME/profile/level（AC3/EAC3/DTS/TrueHD/AV1/VP9/VVC/DV/AudioVivid）——逐设备探测。
3. HDR10+ 与 Dolby Vision 的选择性边界；HDR Vivid 的显示链路要求——待验证。
4. PiP/多窗口/2in1/折叠在模拟器与真机的行为差异——真机 D。
5. Picker/PhotoPickerComponent 的 URI 持久化、权限与重启行为——待验证。
6. libass/fontconfig 在 OHOS 的构建、字体访问、许可证与性能——待验证。
7. PGS/VobSub 位图字幕的解码库选型与许可证——待验证。
8. SMB + FFmpeg AVIO + AVPlayer 代理的吞吐/延迟/seek 体验——真机 D。
9. HDS/HdsTabs/HdsNavigation/hdsMaterial/uiMaterial 的逐 API/设备可用性与降级——待验证。
10. EAC3/AC3 直通与 AudioVivid 输出链路——设备能力待验证。
11. 28 个 P0 组是否过宽；哪些组内增强项应下沉 M1.1/M2——待产品/交付 review。
12. 字幕搜索/下载、TMDB、Trakt、AI 翻译的第三方 API/合规/隐私——待验证。

## 7. Review 与自检记录

### 7.1 本次 Inventory 自检（2026-11-10）

| 检查 | 方法 | 结果 |
|---|---|---|
| ID 唯一性 | 脚本逐行提取功能 ID（K/P/G/S/A/L/N/C/V/X/T 前缀 + 两位数字） | 215 行，215 个唯一 ID，0 重复 |
| ID 连续性 | 按前缀检查编号是否从 01 连续 | K 40、P 18、G 27、S 17、A 14、L 21、N 18、C 18、V 13、X 14、T 15；均 01..max 连续无缺号 |
| 域数量合计 | 18 个域表逐表计数 | 215，与域映射合计一致 |
| 28 项覆盖 | 28 行逐项核对覆盖 ID | 28/28 有覆盖；编号 1..28 连续 |
| P0/P1/P2/Out | 逐行统计 | P0 119、P1 74、P2 22；Out 9（不计入 215）；原 P1/M2 的 N-11/N-12 → P2/M3 |
| E/D/C 统计 | 逐行统计 | E 132、D 53、C 30；合计 215（N-03 主等级 C） |
| 种子覆盖 | 对照 P0/P1/P2/Out 原文逐句 | P0 28 组、P1 全部、P2 全部、Out 9 项均覆盖（OUT-09 为本轮新增） |
| 冲突裁决 | RTMP/AVS3/GLES/HDR Vivid/DV | RTMP→P2；AVS3→P2；GLES→P2；HDR Vivid→P1/C；DV→选择性 P1 |
| API 事实抽查 | 本机 SDK 26 文件 | AVPlayer MP4/TS/MKV/HLS/HTTP-FLV；AC3/EAC3 @22；DTS/TrueHD @23；HDR Vivid key @11；PiP phone/tablet/2in1；MediaSourceLoader @18；HDS 符号存在 |
| 未验证标记 | 全文检索“待验证/未验收” | 关键 C/D 项均有标记 |

### 7.2 独立 Review 核对项（按 README 第 5 节；已执行；文档级已修复，待人类签字/红队复核）

1. 技术准确性：逐 API 对照本机 SDK 26，抽查 ≥30 个 ID；重点 K-12/K-19/K-20/K-23/V-10/V-11/C-09。
2. 完备性：用本表对照 18 份域文档，确认每个 P0/P1 有实现方案/API/验收；本表是基准，不允许域文档漏项。
3. 动效/视觉：V-01..V-13、G-01..G-20、90/91 文档；检查 token/时长/曲线/降级/播放态性能。
4. 安全/合规：X-01..X-14、C-05/C-12、N-09、K-37/K-38；检查代理 SSRF/路径穿越/DLNA XXE/SMB/凭据/LGPL/SBOM。
5. 产品：ROADMAP 的 28 组边界、E/D/C 证据、无真机未验收、M2/M3 现实性、竞品遗漏。
6. 红队：随机抽 30 个 ID 要证据/API/验收；无法回答即打回。

### 7.3 本次自审发现与修复

| # | 发现 | 严重度 | 修复 |
|---:|---|---|---|
| SELF-01 | 0.3 节把 E/D/C 误写为 R/D/C | P2 | 已改为 E/D/C |
| SELF-02 | K-18 备注把 AVPlayer 的 DASH 支持写得过满 | P1 | 改为“HLS 明确；DASH 在码率/切轨 API 有引用但边界待验证” |
| SELF-03 | 31 个硬件/真机 P0 行只写 M1-C，容易被误解为模拟器可验收 | P1 | 改为 M1-C/M1.5；3.3 统计同步为 89/31/3/1/71/20 |
| SELF-04 | 28 项表的备注列出现 P1/P2 ID，可能被误读为 P0 覆盖 | P2 | 明确“备注中的 P1/P2 引用不计入覆盖” |
| SELF-05 | 同一 ID 在 28 组中复用，未说明原因 | P2 | 明确“共享能力，不是重复计数” |
| SELF-06 | 3.3 节 M1-C/M1.5 原为 0，与 28 项表的真机口径不一致 | P1 | 逐行修正并重算 |
| SELF-07 | 缺少 P0 全覆盖校验 | P1 | 脚本校验：119 个 P0 ID 全部出现在 28 项表覆盖列；覆盖列无 P1/P2 |

> 上述为自审，不替代独立 review。独立 review 已按 README 第 5 节执行，并在 `docs/REVIEWS.md`/`docs/REVIEWS_REDTEAM_v1.md` 记录 P0/P1/P2；红队 v1 为 FAIL；文档级已修复，待人类签字/新红队复核。

### 7.4 本表禁止的写法

- 把 C/D 项写成“已支持/保证支持”。
- 把“模拟器 1080p30 H.264 软解通过”写成“硬解/4K/HDR 通过”。
- 把 RTMP/AVS3/GLES 后处理重新加回 M1/M2 承诺。
- 把 Picker URI 当作永久可用而不做沙箱复制。
- 把投屏写成不经过 mediaUri/LAN 代理。
- 把 HDS/材质/视觉特效写成唯一 UI 路径。

## 8. 变更记录

| 日期 | 版本 | 变更 | 作者 |
|---|---|---|---|
| 2026-11-09 | v1.0 | 初始 Inventory：215 个可执行 ID + 8 个 Out；18 域映射；28 项 P0 对照；风险/自检 | Phase R 功能架构师 |
| 2026-11-10 | v1.1 | 独立审核修订：N-03 DASH→C；N-11→P2/M3；OUT-09 文件夹视图；X-01 补 VIBRATE；M1.5 去投屏/SMB/DLNA；M2/M3=70/21（当时口径；终稿 N-12 移 M3 后为 69/22） | 独立审核 workflow |
| 2026-11-10 | v1.2 | 红队 v1 回填（终稿）：K-04 改为 mini/full 同一根 XComponent/同一 lease、cast 不本地渲染、PiP 当前页 lease pin、仅 preview 独立 lease；E/D/C 重算 132/53/30；P1/P2 修正 74/22；N-13 计入 M2 统计、M3 不含 N-13（不重复计）；最终 M2 69（统计含 N-13；实际交付 68）/M3 22；原 P1/M2 的 N-12 调整为 P2/M3（实验，不承诺），计入 M3 22 | 修订者 D |

---

**下一步**：以本表为基准并行写 01-13 域文档与 90-94 横向专题；域文档不得新增/遗漏 ID，新增必须回填本表并说明优先级/里程碑/证据。所有 P0/P1 的 API、@since、权限、设备限制、动效、失败降级、性能预算、测试验收必须按 README 第 4 节模板展开。
