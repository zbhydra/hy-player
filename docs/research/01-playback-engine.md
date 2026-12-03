# 01 播放内核与引擎路由（K-01..K-17）

> 版本: v0.3（独立审核 + REVIEWS_REDTEAM_v1 修复）
> 更新: 2026-11-10
> 状态: Phase R 调研；独立审核与红队复核已执行（`docs/REVIEWS.md`、`docs/REVIEWS_REDTEAM_v1.md`）；性能引用 92，D 子能力未验收
> 依据: `docs/research/README.md` v0.5、`docs/research/00-feature-inventory.md` v1.2、本机 SDK 26.0.0.105
> 范围: K-01..K-17（播放内核、引擎 A/B/C、Router、源探测、SurfaceLease、PlaybackClock、seek/切轨/后台/恢复、缓冲/线程、能力探测、错误码、性能门禁）
> 不在本文: 格式/编码/HDR 矩阵（02）、渲染/帧调度/A-V 同步算法（03）、音频管线（04）、字幕（05）、投屏/后台/PiP 业务流程（09）、Native 构建（12）

## 0. 证据口径与结论摘要

### 0.1 证据等级

- **SDK 已核实**：本机 `ets/api`、`native/sysroot/usr/include` 中逐符号 grep 到的 API、`@since`、注释约束。文中以“（SDK 核实）”标注。
- **官方文档（SDK 内嵌链接）**：`@ohos.multimedia.media.d.ts` 注释引用的 `docroot://media/...` 指南；本机无网页快照，引用的是 SDK 注释原文。
- **待验证**：设备/媒体服务实现细节、容器覆盖、性能数字、版本代际映射。
- **未验收**：所有 D/C 项。无真机前不得用模拟器结果替代。

### 0.2 核心结论

1. **M1 只启用 Engine A**。AVPlayer 是唯一能同时覆盖 HLS/HTTP-FLV（DASH 能力依赖）、MKV/TS、DRM、HDR Vivid、PiP/投屏/后台的系统路径；B/C 在 M2 前不进入用户可见路由，M1-C 对 AVI/WMV/RMVB 等只做“不支持 + 原因 + 替代建议”。
2. **AVPlayer 的公开能力边界比“格式表”更重要**：`fdSrc` 注释只承诺 MP4/MPEG-TS/MKV 与 M4A/AAC/MP3/OGG/WAV/FLAC/AMR/APE；HLS/DASH/HTTP-FLV 由 `createMediaSourceWithUrl` 注释承诺。DASH 在 `setMediaSource`/`fdSrc` 注释未列，按“能力依赖 C、逐设备验证”处理。
3. **M1 可使用 @≤20，不得依赖 @21+ 接口**。产品 `compatibleSdkVersion 20`，因此 @20（如 `setPlaybackRate`、`keepDecodingOnMute`）可用；@21/@23/@26 必须运行时门控。`createMediaSourceWithFd/DataSource`、播放列表 API、`getLoadedTimeRanges`、`seekToDefaultPosition` 均为 `@since 26.0.0`；M1 的等价路径是 `AVPlayer.fdSrc/dataSrc/url` + `reset()` 重开。
4. **Router 先探测、后建引擎，失败不猜**。未知源默认 A；A 报 5400106 才进入 B/C 候选；DRM/HDR Vivid/投屏/PiP 强制 A，禁止回退到 Native。
5. **SurfaceLease 是正确性设施，不是 UI 便利**。所有 `surfaceId` 带 epoch；旧 epoch 的异步回调必须丢弃；Surface 丢失先解锁时钟再重建，禁止把单例 Surface 传给多个渲染者。
6. **PlaybackClock 以 AudioClock 为主**：A 引擎用 `getPlaybackPosition`（@18）/`getCurrentPresentationTimestamp`（@23）校准并插值；B/C 用 OHAudio 时间戳（@15）减延迟；无音频、音频中断、seek、切轨、路由变化、underrun 都必须重锁。
7. **硬解优先在 A 引擎是系统策略，不是应用可控开关**。AVPlayer 无公开“强制硬解/软解”API；应用只能做能力探测、格式预检、失败诊断与回退，不能对外宣称“全设备硬解”。
8. **Engine B 的价值取决于平台 AVDemuxer 的容器覆盖**。`OH_AVSource` 只公开“本地 FD / 自定义数据源 / HTTP progressive”；AVI/WMV/RMVB/ASF/VOB 是否能 demux 必须逐设备探测，不能按 FFmpeg 经验假设。
9. **Engine C 的网络变体已由 ADR-006 裁决（R-01 关闭）**：M2 只构建/发布 FFmpeg base（`--disable-network`），net 变体不构建；SMB 走 libsmb2 自定义 AVIO，HTTP/WebDAV 走 libcurl；RTSP/RTMP 归 M3、不进入 M2 发布。FFmpeg 的 RTSP/RTMP 依赖其网络栈，因此恢复 RTSP/RTMP 需先修订 ADR-006，并完成 CVE-2026-107696/重定向/超时/ASan fuzz 证据（G-E3）。
10. **性能/硬解/HDR/PiP/后台/SMB 吞吐在真机验收前全部“未验收”**。本文所有性能数字是门禁目标，不是实测承诺。

### 0.3 版本代际

- 本机 SDK 26.0.0.105；README 明确 HarmonyOS 6.0 对应 `compatibleSdkVersion 20`。
- 本文以 **API 20 / 23 / 26** 作为特性闸门；“6.1≈API23、7≈API26”为推断，**版本代际映射待官方确认**。任何新 API 调用前用 `deviceInfo.sdkApiVersion`（ArkTS）或 `OH_GetSdkApiVersion()`（native，@10）运行时门控，禁止仅凭编译通过就调用。

### 0.4 本域覆盖表（K-01..K-17）

| ID | 功能 | 优先级/里程碑 | 验收 | 主路径 |
|---|---|---|---|---|
| K-01 | Engine A AVPlayer 默认引擎与生命周期 | P0 · M1-C | E（主）/D 补充 | A |
| K-02 | EngineRouter 源探测与路由闸门 | P0 · M1-C | E/C | ArkTS + native probe |
| K-03 | MediaSource 抽象（FD/URL/headers/DataSource） | P0 · M1-C | E/D | A / loader |
| K-04 | SurfaceLease/SurfacePool | P0 · M1-C | E/D | A + native |
| K-05 | PlaybackClock/AudioClock 主时钟 | P0 · M1-C | E/D | A + OHAudio |
| K-06 | seek 管线与 generation 丢弃旧回调 | P0 · M1-C | E/D | A + B/C |
| K-07 | 起播/暂停/恢复状态机 | P0 · M1-C | E/D | A |
| K-08 | 音轨/字幕轨/视频轨切换原子性 | P0 · M1-C | E/D | A + B/C |
| K-09 | 缓冲/队列/背压/underrun | P0 · M1-C | E/D | A + B/C |
| K-10 | 错误码映射/重试/恢复/失败诊断 | P0 · M1-C | E/D | 全引擎 |
| K-11 | 硬解优先/软解回退/失败诊断 | P0 · M1-C/M1.5 | C/D | A + OHCodec |
| K-12 | 能力探测与设备分级 | P0 · M1-C/M1.5 | C/E | native |
| K-13 | SurfaceLoss/Flush/旋转恢复 | P0 · M1-C | E/D | A + native |
| K-14 | 引擎回退/切源重启 UX | P0 · M1-C | E/D | Router |
| K-15 | Engine B SystemNative | P1 · M2 | D/E | B |
| K-16 | Engine C NetworkNative | P1 · M2（仅 SMB；RTSP/RTMP 归 M3，不进入 M2 发布） | D（主）/C | C |
| K-17 | DRM/CENC 路由与能力边界 | P2 · M3 | C/D | A |

> **验收等级口径（本轮修订）**：上表“E（主）/D”表示主等级为 E，但包含真机 D 子能力；E 通过只签收状态机/生命周期/错误路径，**D 子能力一律“未验收”**。M1-C 不得按 E 把 K-01/K-04/K-13 等行标 `[x]`；M1-A 签收脚本必须读取域文档等级，不接受 ROADMAP 单列 E。

## 1. 引擎边界与强制路由

### 1.1 三引擎职责（与 README 一致，本文只补技术边界）

| 维度 | Engine A: AVPlayer | Engine B: SystemNative | Engine C: NetworkNative |
|---|---|---|---|
| 引入 | M1 | M2 | M2（仅 SMB）/M3（RTSP/RTMP） |
| 解封装 | 系统媒体服务 | `OH_AVSource` + `OH_AVDemuxer` | FFmpeg libavformat + 自定义 AVIO |
| 解码 | 系统策略（硬/软内部选择） | OHCodec（硬优先，软回退） | OHCodec（硬优先）+ FFmpeg 软解兜底 |
| 渲染 | `surfaceId`（XComponent） | `OH_VideoDecoder_SetSurface` + OHNativeWindow | 同 B |
| 音频 | 系统音频管线 | OHAudio（`native_audiorenderer.h`） | OHAudio / FFmpeg 重采样 |
| 协议 | http/https/HLS/DASH/HTTP-FLV | 本地 FD / HTTP progressive | SMB（M2）；RTSP/RTMP（M3，net 变体不构建）；+可选 HTTP |
| DRM | 是（drm Kit + setDecryptionConfig） | 否（基线强制 A） | 否（基线强制 A） |
| HDR Vivid | 是 | 否 | 否 |
| PiP/投屏/后台系统播控 | 是（系统路径） | 不承诺（基线） | 不承诺（基线） |
| 主要风险 | 容器边界、后台挂起、不可控解码器 | AVDemuxer 容器覆盖未知 | 协议/吞吐/许可证/同步 |

### 1.2 强制路由规则（不可被 UI 覆盖）

1. `drm` 探测为真（HLS `#EXT-X-KEY`/DASH `ContentProtection`/MP4 `pssh`）→ 只允许 A。
2. HDR Vivid 元数据存在（`OH_MD_KEY_VIDEO_IS_HDR_VIVID`）→ 只允许 A。
3. 请求投屏、PiP、后台系统播控、AVSession 深度集成 → 只允许 A（B/C 的 PiP/投屏未验证且不在基线）。
4. 协议为 `smb://`/`rtsp://`/`rtmp://` → 只允许 C（SMB M2；RTSP/RTMP M3）；M1/M2 对 RTSP/RTMP 显示“暂不支持该协议”。
5. 本地/HTTP 容器为 AVI/WMV/ASF/RMVB/FLV/VOB 等 A 不承诺的容器 → B 候选（需探测通过），否则 C 候选；M1 显示不支持。
6. 其余未知源 → 默认 A；A `prepare()` 返回 5400106 后才可进入 B/C。
7. 同一会话只允许一个活动引擎；回退必须“先释放旧引擎，再建新引擎”，不做运行时无缝 handoff。

### 1.3 阶段闸门

- **M1-C**：A 全量 + 探测 + 错误映射 + 回退 UX 的“不可用态”；B/C 代码不打包或 feature flag 关闭。
- **M1.5**：A 的真机硬解/4K60/HDR/PiP/后台/多窗口/音频路由验收；**不含 SMB/WebDAV/DLNA/投屏**（其前置 Spike 归 M0.5/M2）。
- **M2**：B 打开（本地/HTTP 传统容器）、C 只打开 SMB/自定义 AVIO；不含 RTSP/RTMP。M2 的引擎新增只含 Engine B + Engine C SMB。
- **M3**：RTSP/RTMP（受 ADR-006 门控，net 变体不构建）、FTP/SFTP、更多长尾协议。

### 1.4 设备、权限与错误码共性约束（适用于 K-01..K-17）

- **设备**：M1 目标为 phone/tablet/2in1；TV 仅 M3，且不承诺 PiP/HdsTabs/重型视觉。AVPlayer、PiP、投屏、后台、折叠/多窗口行为按设备/系统能力，模拟器只用于 E 级功能验证。
- **权限**：网络播放 `ohos.permission.INTERNET`（system_grant/normal，@9）；网络状态 `GET_NETWORK_INFO`（system_grant/normal，@8）；后台连续任务 `KEEP_BACKGROUND_RUNNING`（system_grant/normal，@8，具体由 09 申请）。不申请 `READ_IMAGEVIDEO`/`READ_AUDIO`；本地 URI 持久化按 07（`FILE_ACCESS_PERSIST`）。
- **后台**：API20 仅允许一个连续任务，API21+ 才支持多连续任务；后台播放必须 AVSession + 连续任务，不能只靠 AVPlayer（09/C-08/C-11）。
- **错误码**：统一按 §4.5 映射；每个条目只列本域关键码，不重复全表。
- **安全**：URL/header/凭据/诊断脱敏；DRM/代理/凭据细节见 11/93；FFmpeg/libsmb2/libcurl 许可证见 12。

## 2. 源探测与 EngineRouter

### 2.1 探测输入/输出

- 输入：URI 或 FD、headers、用户显式 MIME（可选）、阶段开关、能力快照、SurfaceLease 能力。
- 输出（`ProbeResult`）：`scheme`、`container`（best-effort）、`videoMime/profile/level/width/height/fps/bitDepth/hdr`、`audioMime/channels/sampleRate`、`drm`、`size`、`seekable`、`rangeSupported`、`live`、`confidence`、`evidence[]`。
- 所有字段都允许 `unknown`；**不允许把 unknown 当 false**。unknown 的路由由“默认 A + 失败再回退”兜底。

### 2.2 探测顺序（成本从低到高）

1. **协议解析**：`http/https/hls/dash/flv`、`file/content`、`smb/rtsp/rtmp`。未知 scheme 直接失败，不交给 AVPlayer。
2. **本地头嗅探（前 64KB）**：`ftyp`（offset 4，MP4/MOV/M4A）、`1A45DFA3`（MKV/WebM）、TS 同步字节 `0x47` 间隔 188/192、`RIFF....AVI `、`RIFF....WAVE`、ASF GUID `30 26 B2 75 8E 66 CF 11 A6 D9 00 AA 00 62 CE 6C`、`FLV\x01`、`OggS`、`fLaC`、`ID3`/`0xFFEx`（MP3）、`\x00\x00\x01\xBA`（MPEG-PS/VOB）、`.RMF`（RMVB）。扩展名只作提示，不作证据。
3. **网络元数据**：优先 `HEAD`；服务器拒绝 HEAD 时用 `GET Range: bytes=0-65535`（2s 超时）。读取 `Content-Type`、`Content-Length`、`Accept-Ranges`、`Content-Range`、重定向终址。**不要为探测下载完整文件**。
4. **DRM/HDR 标记**：HLS `#EXT-X-KEY:METHOD=SAMPLE-AES`、DASH `ContentProtection`、MP4 `pssh`；HDR 以容器/编码字段 + `MD_KEY_HDR_TYPE` 为准，嗅探只能给“疑似”。
5. **平台 demuxer 探测（仅 B 候选）**：native 用独立 FD/独立 URL 打开 `OH_AVSource`（@10），读 source/track format；能打开且 track MIME 可识别才算 B 候选。探测后立即 `OH_AVSource_Destroy`。**不得与 AVPlayer 共用同一个 fd**（`fdSrc` 注释明确禁止多实例竞争同一 FD）。
6. **解码能力探测**：`OH_AVCodec_GetCapability(mime,false)`（@10）非空；再查 profile/level/宽高/帧率/像素格式/实例数。能力探测只作预过滤，最终以 AVPlayer `prepare()` 结果为准。

### 2.3 路由决策表

| 源类别 | 证据 | 路由 | 阶段 |
|---|---|---|---|
| HTTP(S) progressive MP4/TS/MKV | 头嗅探 + AVPlayer 可 prepare | A | M1 |
| HLS（m3u8） | 扩展/MIME/`#EXTM3U` | A | M1 |
| DASH（mpd） | `createMediaSourceWithUrl` 注释列 DASH；逐设备验证 | A（验收等级 C） | M1-C |
| HTTP-FLV | `createMediaSourceWithUrl` 注释列 HTTP-FLV；多码率 `createMediaSourceWithStreamData` @19 | A | P1/M2 |
| 本地 MP4/TS/MKV/音频容器 | FD + 头嗅探 | A | M1 |
| 本地/HTTP AVI/WMV/ASF/RMVB/FLV/VOB | `OH_AVSource` 可打开且轨道可解 | B | M2 |
| 同上但 B 探测失败 | — | C（M3）或报不支持 | M3/M1 报错 |
| SMB | `smb://` + libsmb2 | C 或 LAN 代理→A | M2 |
| WebDAV/DLNA | HTTP URL | A | M2 |
| RTSP | `rtsp://` | C | M3（ADR-006；不进入 M2 发布） |
| RTMP | `rtmp://` | C | P2/M3 |
| DRM/CENC | pssh/ContentProtection | A | M1-C/M2 |
| HDR Vivid | 元数据/设备能力 | A | P1/M2 |
| 投屏/PiP/后台 | 用户动作 | A | PiP/后台 M1.5；投屏 M2 |
| 未知 scheme | — | 拒绝 + 文案 | M1 |

### 2.4 EngineRouter 状态机

状态：`Idle → Probing → Planning → Opening → Active → Recovering → Failed → Released`。

- `open(spec)`：`generation++`；Probing；探测超时（本地 50ms、网络 2000ms）；Planning 选引擎；Opening 建引擎；Active 后旧回调一律按 generation 丢弃。
- `open` 期间收到新 `open`：旧 generation 标记取消；旧引擎 `close()` 必须幂等；新请求不得复用旧 SurfaceLease。
- `Recovering`：同一引擎内重试（seek 回原位）与跨引擎回退分开计数；自动回退最多 1 次，重试最多 3 次（指数退避 1/2/4s）。
- `Failed`：保留 `ProbeResult`、错误链、能力快照供诊断；UI 只显示分类文案（G-15）。
- 不变量：任一时刻最多一个 `Active` 引擎；一个引擎最多一个显示 lease；SurfaceLease epoch 单调递增；`release()` 后不得再触发回调。

### 2.5 探测缓存

- Key：`scheme + 规范化 URL（去 token）+ headers hash + size + mtime + 头 64KB hash + sdkApiVersion + 设备型号`。
- 值：`ProbeResult + 时间戳 + 证据版本`。TTL 30 天；系统升级/解码器变化立即失效。
- 失败结果缓存 10 分钟，避免反复打网络；用户手动“重试”绕过缓存。
- 存储用 preferences（07 文档定义数据层），不写敏感 header。

### 2.6 探测安全

- URL 中的 `user:pass@`、query token、`Authorization/Cookie/Range` 等 header 不得进日志；诊断导出用 `%{private}` 或整段替换。
- 重定向只允许 http/https；跨 scheme 降级（https→http）默认拒绝；`5411012` 清文限制按 11 文档处理。
- 代理/SSRF/路径穿越不在本文展开，见 11/93。

## 3. 功能条目

> 以下每条目均适用 §1.4 的设备/权限/错误码共性约束；条目内只写本功能特有的 API、限制与错误码。性能数字均为门禁目标，无真机即“未验收”。

### K-01 Engine A AVPlayer 默认引擎与生命周期

- **优先级 / 里程碑**: P0 · M1-C（Surface/后台等真机补充证据在 M1.5）
- **验收等级**: **E（主，状态机/生命周期/错误路径）+ D（Surface/后台/硬解/性能，未验收）**；M1-C 只签收 E，D 子能力必须在 M1.5 单独签收。
- **用户行为**: 打开任意受支持媒体 → 显示加载 → 首帧 → 播放/暂停/停止/播完；切换文件时旧会话结束、新会话从 idle 开始；退出页面后资源释放，无残留声音/通知/解码器。
- **实现方案**: 每个播放项一个 `PlayerSession` 包裹一个 `media.AVPlayer`。顺序：创建 → 设置 `surfaceId`（若有视频）→ 设置 `url`/`fdSrc`/`dataSrc` → `prepare()` → `play()`。切源优先 `reset()` 复用实例（回到 idle），而不是频繁 create/release；只有实例损坏/服务死亡才重建。完成后 `release()` 并解绑所有回调。UI 状态由 `stateChange` 驱动，不由命令返回值猜测。
- **HarmonyOS API**:
  - `media.createAVPlayer()` @9（SDK 核实；建议单应用最多 16 个实例，设备芯片可能更少，如 RK3568 建议 6）。
  - `AVPlayer.url` @9（`fd://`/http/https/HLS；网络需 `ohos.permission.INTERNET`，system_grant，@9）；`fdSrc` @9（MP4/MPEG-TS/MKV、M4A/AAC/MP3/OGG/WAV/FLAC/AMR/APE）；`dataSrc` @10（同容器；`fileSize=-1` 时不能 seek/setSpeed/loop/replay；MP4 moov 必须在 mdat 前或前置数据 <10MB）。
  - `surfaceId` @9（首次仅 initialized 可设；prepared/playing/paused/completed/stopped 可更新）；`prepare` @9（方法注释为 initialized；状态注释明确 stopped 也可再次 prepare）；`play` @9（prepared/paused/completed；completed 后为从头重播）；`pause` @9（仅 playing）；`stop` @9（prepared/playing/paused/completed）；`reset` @9（initialized/prepared/playing/paused/completed/stopped/error；重置 url/fdSrc/dataSrc/loop，保留其他属性）；`release` @9（除 released 外任意）。
  - 事件：`stateChange` @9（`StateChangeReason.USER/BACKGROUND` @9）、`error` @9、`startRenderFrame` @9、`seekDone` @9、`timeUpdate` @9、`bufferingUpdate` @9、`videoSizeChange` @9、`trackChange` @12、`audioInterrupt` @9、`mediaKeySystemInfoUpdate` @11。
  - 诊断：`getPlaybackPosition()` @18、`getCurrentPresentationTimestamp()` @23（µs）、`getPlaybackStatisticMetrics()` @23、`getPlaybackInfo()` @12。
  - 错误码：201/401/801/5400101..5400108/5410002..5410004/5411001..5411012（ArkTS）；native 另有 5410005 `AV_ERR_STREAM_CHANGED`、5410006 `AV_ERR_TRY_AGAIN_LATER`（见 §4.5）。
- **最佳实践**: 回调先注册再设源；`surfaceId` 在 `prepare` 前设置；所有 API 按状态调用，重复命令做幂等短路；不要把 `error` 事件当“一定进入 error 态”（SDK 注释列了两种不进入 error 态的情况）；同一 FD 不得同时交给 AVPlayer/AVMetadataExtractor/AVImageGenerator；网络 URL 必须带 INTERNET 权限；后台无 Media Controller 权限时系统会强制挂起/停止（`StateChangeReason.BACKGROUND` 注释），因此后台播放必须结合 C-08/C-11 的 AVSession+连续任务；WebM 自 API 11 起不再支持（SDK 注释），不得路由到 A。
- **最新特性**: API 26 提供播放列表 API（`addPlaybackMediaSource`/`advanceToNextMediaSource`/`clearPlaybackList` 等）、`getLoadedTimeRanges`/`getSeekableTimeRanges`、`seekToDefaultPosition`；API 23 提供统计指标与 `getCurrentPresentationTimestamp`；API 20 提供 `setPlaybackRate`（范围 [0.125,8.0]，API24 及以下 [0.125,4.0]；0.25–4x 必须用它，`setSpeed` 只有离散档位；直播不支持 `setPlaybackRate`/`setSpeed`/`loop`）。native `OH_AVPlayer_SetVideoSideOutput` @26 只适用于 native AVPlayer 备选路径，不纳入 A 主路径。以上按 `sdkApiVersion` 门控；M1 可用 @≤20，@21+ 运行时判断。
- **动效 / 视觉 / 触觉**: N/A（内核）。首帧前显示占位的视觉规格见 90/06；本节只定义“首帧事件前不得显示旧帧”。
- **失败 / 降级**: `prepare` 5400106 → 进入 Router B/C 候选（M2）或“不支持格式”；5400105 服务死亡 → 重建 AVPlayer 并从最近位置恢复一次；5400107 音频中断 → 暂停并等待焦点；201/5411012 → 权限/清文文案；`stateChange=error` → `reset()` 或 `release()`，不继续调用播放 API。
- **性能预算**: 数值唯一源为 92 §3.3：本地 1080p30 H.264 首帧 `PB-OPEN-01` T/G/F=300/500/800ms；HTTP 1080p `PB-OPEN-02` 800/1200/2000ms；HLS `PB-OPEN-03` 1.5/2.5/3.5s；暂停/恢复命令到状态回调以 92 的 UI/状态预算为准（目标，未真机验证）。本行不再另立绝对值。测量：`PlaybackMetricsKey.PREPARE_DURATION/RESOURCE_CONNECTION_DURATION/FIRST_FRAME_DECAPSULATION_DURATION` @23 + 自建打点。
- **测试与验收**: E：idle→initialized→prepared→playing→paused→completed→stopped→idle 全迁移；error 注入；重复 play/pause 100 次幂等；release 后无回调。D：后台/锁屏/PiP/来电/耳机拔出；硬解与 4K60。阈值：无崩溃、无 ANR、无残留音频。
- **风险 / Spike**: 后台挂起策略依赖 AVSession/Media Controller（C-08）；实例上限与系统压力；`dataSrc` 的 moov 限制会让部分 MP4 无法边下边播；`completed` 后 `play()` 状态注释明确为从头重播，产品层需拦截并走 P-11 完成行为。

### K-02 EngineRouter 源探测与路由闸门

- **优先级 / 里程碑**: P0 · M1-C
- **验收等级**: E（路由表/状态机/错误路径）；C（容器/协议能力）
- **用户行为**: 打开本地/网络/协议源时，应用先短暂探测；支持的源直接播放；不支持的源给出具体原因（格式/协议/DRM/权限），而不是黑屏或 crash；不提供“强行用某引擎”的高级开关给普通用户。
- **实现方案**: `EngineRouter.open(spec)` 执行 §2 的探测与决策；输出 `RoutePlan{engine, reason, fallbackLadder}`。M1 的 ladder 只有 `[A]`；M2 为 `[A,B]` 或 `[A,C]`（视源）；任何带 DRM/HDR Vivid/投屏/PiP 的源 ladder 只有 `[A]`。探测失败不抛异常给 UI，而是返回带 `ProbeResult.unknown` 的 plan，交 A 试播；只有 A 明确 5400106 才显示“不支持”。
- **HarmonyOS API**:
  - `media.createMediaSourceWithUrl(url, headers?)` @12（SDK 注释：HLS、HTTP-FLV、DASH、HTTPS）；`setMediaSource(src, strategy?)` @12；`MediaSource.setMimeType` @12（仅 `APPLICATION_M3U8`）；`MediaSourceLoader` @18。
  - Native 探测：`OH_AVSource_CreateWithFD` @10、`OH_AVSource_CreateWithURI` @10（**仅 HTTP progressive，不支持 HLS/DASH**）、`OH_AVSource_GetSourceFormat/GetTrackFormat` @10、`OH_AVSource_Destroy` @10。
  - 设备/版本：`deviceInfo.sdkApiVersion`（@6+）、`OH_GetSdkApiVersion()` @10。
  - 权限：网络源需 `ohos.permission.INTERNET`（system_grant，@9）；本地 FD 无额外权限，但 URI 授权见 07。
- **最佳实践**: 探测与播放使用不同的 FD/连接；探测超时严格；对 HLS/DASH 不要用 `OH_AVSource_CreateWithURI` 探测（官方明确不支持）；不要仅凭扩展名判容器；缓存 probe 结果；对未知源默认 A 而不是拒绝；失败原因必须可解释（格式/协议/DRM/权限/网络）。
- **最新特性**: API 19 多码率 HTTP-FLV（`createMediaSourceWithStreamData`）；API 18 自定义数据源 loader；API 26 `MediaSource.getID`/播放列表。M1 不依赖。
- **动效 / 视觉 / 触觉**: N/A；探测期间如需 loading，使用 90 文档的 200ms 延迟显示，避免闪烁。
- **失败 / 降级**: 探测超时→按 unknown 走 A；`OH_AVSource` 打不开→B 不可用；能力探测无解码器→提前提示“设备不支持该编码”，但仍允许 A 尝试（媒体服务可能有额外解码器）；A 仍失败→展示格式/协议原因，探测不确定时允许用户确认后走兼容路径（M2 高级入口）或复制诊断；DRM 探测为真→禁止 B/C。
- **性能预算**: 本地探测 ≤50ms；网络 HEAD/Range ≤2s；探测不得造成二次下载；首屏总时长中探测占比 ≤10%。
- **测试与验收**: E：用 30 个伪造/真实源验证路由表（含未知 scheme、错误扩展名、m3u8、mpd、flv、AVI）；探测缓存命中/失效；取消打开。C：逐设备记录 `OH_AVSource` 对 AVI/WMV/RMVB/FLV/ASF/VOB 的结果。
- **风险 / Spike**: AVDemuxer 容器覆盖（R-02）；DASH 边界（R-03）；`OH_AVSource_CreateWithURI` 不支持 HLS/DASH，不能作为统一探测器；探测与 AVPlayer 争抢 FD/带宽。

### K-03 MediaSource 抽象（FD/URL/headers/自定义 DataSource）

- **优先级 / 里程碑**: P0 · M1-C
- **验收等级**: E（映射/生命周期/取消）；D（SMB/代理自定义数据源）
- **用户行为**: 本地文件、Picker URI、HTTP URL（带自定义 header）、局域网代理、SMB 代理都能以统一方式打开；切换源不泄漏 fd/连接；取消打开后不再有回调。
- **实现方案**: ArkTS 层定义 `MediaSpec` 封闭类型：`FdSpec{fd,offset,length,closeOnce}`、`UrlSpec{url,headers}`、`DataSourceSpec{fileSize,readAt}`、`StreamsSpec[]`。M1 映射：FD→`AVPlayer.fdSrc`，URL→`AVPlayer.url`（headers 用 `createMediaSourceWithUrl`+`setMediaSource` @12），DataSource→`AVPlayer.dataSrc` @10。M2 自定义 loader→`MediaSource.setMediaResourceLoaderDelegate` @18。所有 spec 带 `generation` 与 `AbortSignal` 语义；关闭时按“停止生产者→关 fd/连接→清回调”顺序。
- **HarmonyOS API**:
  - `AVFileDescriptor` @9（fd/offset/length；调用方负责关闭）；`AVDataSrcDescriptor` @10（`fileSize`、`callback(buffer,length,pos?)`；-1/-2 语义；`fileSize=-1` 禁用 seek/倍速/loop/replay）。
  - `createMediaSourceWithUrl` @12；`createMediaSourceWithStreamData` @19；`createMediaSourceWithFd` @26、`createMediaSourceWithDataSource` @26（**M1 不可用**）。
  - `MediaSourceLoader` @18：`open(request) -> number(uuid)`、`read(uuid,offset,length) -> void`、`close(uuid)`；`MediaSourceLoadingRequest.respondData` 返回 -2 停止/-3 缓冲满等待；`respondHeader` 必须早于首次 `respondData`，需支持 `Content-Length/Content-Range/Accept-Ranges/Content-Type/Location/Transfer-Encoding/Content-Encode`；`finishLoading(uuid, LOADING_ERROR_*)`。
  - `MediaSource.setMimeType` @12（仅 m3u8）；`enableOfflineCache` @23；`getID` @26。
  - 权限：网络 `INTERNET`；本地持久 URI 见 07（`FILE_ACCESS_PERSIST`）。
- **最佳实践**: FD 所有权单一；探测用独立 open/dup，不与 player 共享；`AVDataSrcDescriptor` 的 callback 不得阻塞 UI 线程，不得返回错误长度；自定义 loader 必须实现背压（-3）与取消；headers 中敏感字段不入日志；`respondHeader` 缺 `Accept-Ranges` 会导致无法 seek；SMB/代理 URL 必须带 token 且 TTL 有限（11/93）。
- **最新特性**: API 18 loader 提供随机读、背压与取消语义，能力上强于 `dataSrc` 的顺序回调（SDK 未明确“推荐”措辞，按能力选型）；API 26 的 `createMediaSourceWithFd/DataSource` 提供强类型封装，但兼容 20 不可用。
- **动效 / 视觉 / 触觉**: N/A。
- **失败 / 降级**: loader 打不开→`LOADING_ERROR_NO_RESOURCE/ACCESS_DENIED/AUTHORIZE_FAILED` 映射到用户文案；读超时→`LOADING_ERROR_ACCESS_TIMEOUT`；`dataSrc` 返回 -2→终止并报 I/O；FD 关闭后收到回调→按 generation 丢弃。
- **性能预算**: loader 单次 read 延迟 ≤20ms（局域网目标）；内存中不缓存超过 8MB 的连续块；打开/关闭 1000 次无 fd 泄漏。
- **测试与验收**: E：FD/URL/headers/dataSrc 四种源播放；取消打开；fd 关闭后无回调；1000 次 open/close 句柄计数。D：SMB/代理 loader 吞吐与 seek。
- **风险 / Spike**: `createMediaSourceWithFd` @26 与兼容 20 的落差；`dataSrc` 的 fileSize=-1 限制；loader 的线程模型未公开，需实测回调线程；FD 竞争。

### K-04 SurfaceLease/SurfacePool

- **优先级 / 里程碑**: P0 · M1-C
- **验收等级**: **E（主，租约/epoch/重建逻辑）+ D（旋转/多窗口/PiP 实际 Surface 行为，未验收）**；D 子能力不得以 E 签收。
- **用户行为**: 全屏、迷你、PiP、预览、投屏各自拿到独立显示目标；旋转/折叠/分屏/后台回前台后画面恢复；不出现旧画面残影、黑屏永久、或声音继续但画面消失。
- **实现方案**: 单例只保留“SurfacePool”，不保留“Surface”。`SurfaceLease{id, role, surfaceId, epoch, refs, pinned, state}`；`acquire(role)` 绑定当前 XComponent surface；`onSurfaceCreated/Changed/Destroyed` 使 epoch++ 并广播；`pin()` 用于 PiP/全屏切换窗口期；`release()` 幂等。渲染者只持有 lease，不缓存裸 `surfaceId`；每次赋值前校验 `lease.epoch == currentEpoch`。PiP 使用当前页 lease 并 pin（C-10）；cast 不本地渲染（C-05）；预览独立 lease。
- **HarmonyOS API**:
  - `XComponentController.getXComponentSurfaceId()` @9；`onSurfaceCreated/onSurfaceChanged/onSurfaceDestroyed(surfaceId[,rect])` @12；`setXComponentSurfaceRect(rect)` @12；`onLoad/onDestroy` @8（@18 新回调类型）。
  - `AVPlayer.surfaceId` @9：首次仅 initialized；prepared/playing/paused/completed/stopped 可更新（SDK 注释）。
  - Native：`OH_NativeWindow_CreateNativeWindowFromSurfaceId(surfaceId,&window)` @12；`OH_NativeWindow_GetSurfaceId` @12；`OH_NativeWindow_DestroyNativeWindow` @8；`OH_NativeWindow_NativeObjectReference/Unreference` @8；接口**非线程安全**。
  - Native 解码器：`OH_VideoDecoder_SetSurface(codec, window)` @9（初始化阶段须在 Prepare 前；执行态可直接调用）；native `OH_AVPlayer_SetVideoSurface` @11（仅 SetSource 后、Prepare 前；**native AVPlayer 为备选，不在 A 主路径**，A 主路径用 ArkTS `media.AVPlayer`）。
- **最佳实践**: 不把 `surfaceId` 存进全局单例；Surface 销毁先置 `lost` 再通知渲染者；AVPlayer 切 Surface 后等待 `startRenderFrame` 再撤旧占位；Native 切 Surface 顺序为“停推帧→SetSurface→Flush→从关键帧恢复”；旧 epoch 的帧/回调一律丢弃；native window 创建/销毁成对，引用计数成对；不要在解码回调线程里做 UI/窗口操作。
- **最新特性**: API 12 的 XComponentController surface 生命周期回调是可靠重建基础；native AVPlayer 的 `OH_AVPlayer_SetVideoSideOutput` @26 可把解码帧输出到独立窗口，但仅适用于 native 备选路径，A 主路径（ArkTS AVPlayer）不使用。
- **动效 / 视觉 / 触觉**: Surface 重建期间用 90 文档的淡入（120–200ms）遮住黑帧；减少动效模式直接切换；不得在播放路径使用 blur/材质重特效。
- **失败 / 降级**: 新 Surface 创建失败→保持音频、显示“画面恢复中”；连续失败 3 次→暂停并提示；AVPlayer 更新 surfaceId 报 5400102→先 `pause()`/`reset()` 再按合法状态设置；Native `SetSurface` 返回 `AV_ERR_OPERATE_NOT_PERMIT`（buffer mode）→检查是否误用 buffer 模式。
- **性能预算**: Surface 切换 ≤100ms 恢复首帧；旋转 100 次无泄漏/无 crash；恢复期间丢帧 ≤3 帧；不增加一次额外全帧拷贝。
- **测试与验收**: E：lease 单元测试（acquire/release/pin/epoch/lost）；XComponent 销毁重建；旧 epoch 回调丢弃。D：旋转、折叠、分屏、PiP、后台回前台、HDMI。
- **风险 / Spike**: AVPlayer 在播放中切 surfaceId 的实际连续性（待验证）；PiP 与 XComponent lease 的绑定规则（C-10）；native window 跨进程限制（注释明确本进程 surface 不可跨进程获取）。

### K-05 PlaybackClock/AudioClock 主时钟

- **优先级 / 里程碑**: P0 · M1-C
- **验收等级**: E（时钟状态机/重锁/插值）；D（真实音频延迟/漂移未验收）
- **用户行为**: 进度条平滑、倍速后时间正确、seek 后不跳回、切轨/切 Surface/后台恢复后 A/V 不持续漂移；音频失败时视频仍可继续（静音）并如实提示。
- **实现方案**: `PlaybackClock` 对外只暴露 `nowMediaUs()`、`state`、`epoch`、`rate`。A 引擎：以 `getPlaybackPosition()` @18（ms）为主，`getCurrentPresentationTimestamp()` @23（µs）可用时优先；两次轮询之间用 monotonic steady clock 插值，插值窗口上限 250ms；`timeUpdate` @9 只驱动 UI，不作主时钟。B/C：以 OHAudio `OH_AudioRenderer_GetAudioTimestampInfo` @15（framePosition+timestamp，运行时才合法）为主，减去输出延迟；无音频/音频失败用 steady clock。所有重锁事件统一走 `relock(mediaUs, reason)` 并 `epoch++`。
- **HarmonyOS API**:
  - A：`getPlaybackPosition()` @18；`getCurrentPresentationTimestamp()` @23；`on('timeUpdate')` @9；`getPlaybackStatisticMetrics()` @23（`TOTAL_LIP_ASYNC_TIME/LIP_ASYNC_COUNT` @26 可作 A/V 诊断）。
  - B/C：`OH_AudioRenderer_GetAudioTimestampInfo` @15（仅 running 状态合法）；`OH_AudioRenderer_GetFramesWritten` @10；`OH_AudioRenderer_GetTimestamp` @10（不支持倍速，官方建议改用 @15）。
  - 无额外权限；native 音频见 04。
- **最佳实践**: 时钟只被控制线程写；读线程无锁读快照（epoch+anchor 原子替换）；seek/切轨/倍速/路由变化/underrun/后台恢复必须重锁；重锁后丢弃旧 epoch 的音频/视频回调；不要用 `Date.now()`（会受系统时间调整影响），用 monotonic；倍速时 `mediaUs` 按 rate 积分，音频时间戳若已含 rate 需避免二次乘。
- **最新特性**: API 23 `getCurrentPresentationTimestamp` 提供 µs 级呈现时间；API 26 统计指标含 lip-async 计数，可用于验收 A/V 漂移；API 15 OHAudio 时间戳适配倍速。
- **动效 / 视觉 / 触觉**: N/A；进度条 HUD 的平滑策略见 90（可用 100ms 线性插值，禁止弹簧回弹）。
- **失败 / 降级**: 音频中断/设备拔出→暂停并切 steady clock；音频时间戳连续 3 次无效→降级 steady 并标记诊断；时钟漂移超阈值→软校正（视频侧丢/重复帧，03 实现），不硬跳。
- **性能预算**: 时钟读取 <1µs；重锁 <1ms；漂移 |video-audio| p95 ≤40ms，p99 ≤80ms（目标）；每秒校正次数 ≤2。
- **测试与验收**: E：seek/倍速/暂停/恢复/切轨 100 次后 `nowMediaUs` 与播放位置误差 ≤100ms；epoch 丢弃正确。D：蓝牙延迟、HDMI、后台恢复、长时间 2h 漂移。
- **风险 / Spike**: AVPlayer 位置回调频率与精度未知；OHAudio 时间戳在 FAST/NORMAL 模式下的差异（04）；倍速下音频时间戳语义待验证。

### K-06 seek 管线与 generation 丢弃旧回调

- **优先级 / 里程碑**: P0 · M1-C
- **验收等级**: E（管线/代际/状态）；D（精确 seek/硬解精度/网络 seek 未验收）
- **用户行为**: 拖动进度条跟手、松手后跳到目标；连续拖动不排队爆炸；seek 中暂停/恢复不产生错位；快速来回 seek 最终停在最后一次目标；A-B 循环边界准确。
- **实现方案**: `SeekController` 维护 `generation` 与 `inFlight`。拖动中：节流 80–120ms，连续模式（若支持）用 `seek(t, SEEK_CONTINUOUS)`，结束用 `seek(-1, SEEK_CONTINUOUS)`；松手：`seek(target, SEEK_CLOSEST)` 精确一次。非连续模式同一时刻只允许一个 in-flight；新请求覆盖旧目标并 `generation++`；`seekDone` 回调带目标时间，只有匹配当前 generation 才解除 buffering。seek 前记录 `wasPlaying`；seek 完成后若 wasPlaying 再 `play()`；seek 期间保持 `paused` 时不得自动恢复。
- **HarmonyOS API**:
  - `AVPlayer.seek(timeMs, mode?)` @9；`SeekMode.SEEK_NEXT_SYNC/SEEK_PREV_SYNC` @8、`SEEK_CLOSEST` @12、`SEEK_CONTINUOUS` @18（仅视频；不触发 `seekDone`；用 `seek(-1, SEEK_CONTINUOUS)` 结束；不支持时返回 5410002）。
  - `isSeekContinuousSupported()` @18；`getPlaybackPosition()` @18；`setPlaybackRange(start,end,mode?)` @18（A-B 可复用，但产品层 A-B 见 P-07）；`getSeekableTimeRanges()` @26。
  - B/C：`OH_AVDemuxer_SeekToTime(demuxer,ms,mode)` @10（`SEEK_MODE_NEXT_SYNC/PREVIOUS_SYNC/CLOSEST_SYNC`）；`OH_VideoDecoder_Flush` @9 / `OH_AudioCodec_Flush` @11；`OH_AVDemuxer_ReadSampleBuffer` @11。
  - 错误：5400102 状态不允许；5400108 参数越界；5410002 连续 seek 不支持。
- **最佳实践**: seek 目标 clamp 到 `[0,duration]`；直播/无 seekable range 时禁用进度条；不要用 `currentTime` 属性做精确判断（用 `getPlaybackPosition`）；`SEEK_CONTINUOUS` 只用于拖动预演，最终必须精确 seek；跳过后清空字幕缓存与音频队列；native seek 后必须 flush 解码器并从关键帧重新喂入。
- **最新特性**: API 18 连续 seek + `setPlaybackRange`；API 23 关键帧/精确行为增强（以设备为准）；API 26 seekable ranges。
- **动效 / 视觉 / 触觉**: 拖动 HUD 见 90/G-04；seek 完成前不隐藏 loading；触觉仅在“到达目标/边界”触发一次（G-19）。
- **失败 / 降级**: 连续 seek 不支持→退回精确 seek 节流；精确 seek 失败→退 `SEEK_PREV_SYNC` 并提示“近似跳转”；网络 seek 超时→保留旧位置并允许重试；seek 中收到切源→取消 seek，generation++。
- **性能预算**: 以 92 `PB-SEEK-01`（本地关键帧 120/200/350ms）、`PB-SEEK-02`（本地精确 250/350/600ms）、`PB-SEEK-03/04`（网络 400/800/1500ms、800/1500/2500ms）为唯一口径；`PB-SEEK-06` 拖动预览 T 150ms/50fps；1000 次 seek 无泄漏/无状态机卡死。本行不再重复绝对值。
- **测试与验收**: E：1000 次随机 seek + 快速来回；seek 中 pause/play；seek 到 0/duration/越界；A-B 边界。D：4K/HEVC 精确 seek、网络抖动、蓝牙延迟。
- **风险 / Spike**: AVPlayer 精确 seek 实际落点与关键帧距离；`SEEK_CONTINUOUS` 在模拟器/设备的支持率；native seek 精度依赖容器索引（K-26/02）。

### K-07 起播/暂停/恢复状态机

- **优先级 / 里程碑**: P0 · M1-C
- **验收等级**: E（状态机/中断/幂等）；D（来电/耳机/后台/锁屏未验收）
- **用户行为**: 点击播放立即有反馈；首帧出现前显示加载；来电/其他应用抢占音频时自动暂停，结束后按策略恢复；耳机拔出暂停；错误后“重试”从原位置继续；连续快速点击不闪烁、不重复起播。
- **实现方案**: `PlayerSession` 自有状态机：`Idle → Preparing → Ready → Playing ↔ Paused → Buffering → Ended`，另有 `Error/Releasing`。命令队列串行化；`play()` 在 `Playing` 直接返回；`pause()` 在 `Paused` 直接返回；`prepare` 未完成时 `play` 排队。首帧以 `startRenderFrame` 为准，`videoSizeChange` 更新布局。音频中断：收到 `audioInterrupt` 记录 `wasPlayingBeforeInterrupt`，按 `InterruptEvent` 的 `forceType/hintType` 暂停或降音量；恢复时只有 wasPlaying 才自动 play。错误恢复：`reset()`→重设源→`prepare()`→`seek(lastPos, CLOSEST)`→按原播放态恢复；只自动一次。
- **HarmonyOS API**: `prepare/play/pause/stop/reset/release` @9；`stateChange` @9；`startRenderFrame` @9；`bufferingUpdate` @9；`audioInterrupt` @9（`audio.InterruptEvent`，需先设 `audioInterruptMode` @9，且在首次 `play()` 前设置才生效）；`videoSizeChange` @9；`audioRendererInfo` @10（仅 initialized 设置）；后台 `StateChangeReason.BACKGROUND` @9。
- **最佳实践**: 所有命令幂等；状态迁移只由 `stateChange` 落账；不要用超时猜测 prepare 完成；`prepare` 与 `play` 不并发；中断恢复要检查用户是否手动暂停过；进度保存用 `getPlaybackPosition` @18 而非 `currentTime`；生命周期 `onPageHide/onPageShow` 与 `onBackground/onForeground` 分别处理（09/10）。
- **最新特性**: API 17 `PlaybackStrategy.showFirstFrameOnPrepare`（prepare 即显示首帧，利于起播体验）；API 18 `preferredBufferDurationForPlaying`；API 26 `seekToDefaultPosition`；均按 API 门控。
- **动效 / 视觉 / 触觉**: 加载/缓冲/错误视觉见 90/V-05；首帧前禁止显示上一媒体残帧；按钮状态切换 ≤100ms。
- **失败 / 降级**: prepare 超时（自建 15s 看门狗）→reset+重试一次；重试失败→错误态；音频焦点永久丢失→静音播放并提示；后台被系统停止→回前台重建会话（09）。
- **性能预算**: 命令到 UI 反馈 ≤100ms；首帧目标同 K-01/`PB-OPEN-01`；暂停/恢复 ≤150ms；错误恢复到首帧 ≤1.5s（本地，诊断目标，不替代 92 的 T/G/F）。
- **测试与验收**: E：状态机全迁移；快速点击 100 次；prepare 中取消；中断模拟；错误重试。D：来电、微信语音、耳机拔插、蓝牙、锁屏、后台。
- **风险 / Spike**: `completed` 后 `play()` 为从头重播（SDK 状态注释），产品需在会话层拦截并交给 P-11；`startRenderFrame` 只表示“送到显示模块”，不等于真实上屏（SDK 注释）；中断恢复策略需产品确认。

### K-08 音轨/字幕轨/视频轨切换原子性

- **优先级 / 里程碑**: P0 · M1-C
- **验收等级**: E（切换/回滚/状态）；D（切轨瞬态/音频重配未验收）
- **用户行为**: 切音轨/字幕轨/视频码率时短暂停顿但不黑屏、不爆音、不丢字幕；切换失败保持原轨并提示；切换后进度、倍速、字幕延迟不被重置；双字幕主副轨可独立切换。
- **实现方案**: `TrackTransaction` 快照当前选中轨（`getSelectedTracks` @12），按“字幕→音频→视频”顺序执行；每步失败立即回滚已成功步骤。A 引擎：`selectTrack(index, mode?)` @12 / `deselectTrack` @12；音轨切换后等待 `trackChange` @12，重置字幕控制器与音频时钟 epoch。视频轨（HLS/DASH）用 `SwitchMode.SMOOTH/SEGMENT/CLOSEST`，音频/字幕不使用 mode。B/C：demuxer `SelectTrackByID` @10 + 解码器 flush + 重新喂关键帧；音频输出重配（04）。字幕轨切换与 05 文档的解析器生命周期绑定。
- **HarmonyOS API**: `getTrackDescription()` @9（需在 prepared/playing/paused，且数据加载回调后）；`getSelectedTracks()` @12；`selectTrack(index, mode?)` @12；`deselectTrack(index)` @12；`on('trackChange')` @12；`getCurrentTrack(trackType)` @26；`setTrackSelectionFilter(filter)` @26；`MediaDescriptionKey.MD_KEY_TRACK_INDEX/TRACK_TYPE/CODEC_MIME/LANGUAGE/TRACK_NAME` @8/@12；`MediaType.MEDIA_TYPE_AUD/VID/SUBTITLE` @8/@12。
- **最佳实践**: 切轨前确认目标轨存在且解码器可用（能力探测）；字幕轨切换不重建视频解码器；音频轨切换后必须重锁时钟并清空音频队列；视频码率切换优先 SMOOTH，直播延迟优先 SEGMENT；失败回滚要恢复“原轨 + 原字幕延迟”；不要并发多个 selectTrack。
- **最新特性**: API 24 HLS 视频轨切换支持（`SwitchMode` 参数）；API 26 `getCurrentTrack`/`setTrackSelectionFilter` 可按语言/角色过滤；M1 以 @12 能力为主，@26 门控。
- **动效 / 视觉 / 触觉**: 切轨面板状态回显见 06/G-17；切换中显示 150ms 的不打断式提示；失败用 toast，不弹全屏错误。
- **失败 / 降级**: 目标轨无解码器→保持原轨，提示“设备不支持该音轨/字幕轨”；selectTrack 401/5400102→回滚并记录；切轨后无声→自动回滚一次；字幕轨失败不影响音频。
- **性能预算**: 以 92 `PB-SWITCH-01/02/03` 为唯一口径（音轨 300/500/1000ms、字幕 100/200/500ms、视频码率 1.5/2/4s）；切换期间丢帧 ≤5；不产生爆音/重复音频。
- **测试与验收**: E：多音轨/多字幕 MKV、HLS 多码率、失败回滚、双字幕独立切换。D：切轨瞬态、蓝牙延迟、4K 码率切换。
- **风险 / Spike**: AVPlayer 切音轨时是否短暂停播/重采样；`trackChange` 回调时机；HLS 视频轨切换 API24 门槛；native 切轨后音频输出重建成本。

### K-09 缓冲/队列/背压/underrun

- **优先级 / 里程碑**: P0 · M1-C
- **验收等级**: E（缓冲状态/低内存/策略）；D（真实网络/内存/功耗未验收）
- **用户行为**: 网络慢时出现缓冲指示，恢复后继续；不无限缓冲占满内存；直播落后可追赶；切后台/回前台不重复缓冲；低内存设备不因缓存被系统杀死。
- **实现方案**: A 引擎：订阅 `bufferingUpdate`（START/END/PERCENT/CACHED_DURATION @8），用 `PlaybackStrategy` 设定 `preferredBufferDuration` @12、`preferredBufferDurationForPlaying` @18、`thresholdForAutoQuickPlay` @18、`keepDecodingOnMute` @20；不要自建第二套缓冲。B/C：显式线程模型（§4.3）：reader 线程 → 有界 packet 队列 → 解码回调 → OHAudio ring buffer / 视频渲染队列；高/低水位 75%/25%，高水位暂停 demux，低水位唤醒；所有等待带 50ms 超时并检查 cancel generation。
- **HarmonyOS API**: `on('bufferingUpdate')` @9（handler @12）；`BufferingInfoType.BUFFERING_START/END/PERCENT/CACHED_DURATION`；`PlaybackStrategy.preferredBufferDuration` @12、`preferredBufferDurationForPlaying` @18、`thresholdForAutoQuickPlay` @18、`keepDecodingOnMute` @20；`getPlaybackInfo()` @12（`buffer_duration`）；`getLoadedTimeRanges()` @26；native `OH_AVBuffer` @11、`OH_AVCodecOnNeedInputBuffer/OnNewOutputBuffer` @11。
- **最佳实践**: 缓冲阈值按源类型分档（VOD 3–5s、直播 1–2s、本地 1s）；缓冲中不要反复 seek；恢复播放需音频水位 ≥500ms；直播落后 >2s 优先丢视频帧追音频，禁止简单加速导致爆音；低内存时先丢非关键帧缓存；不要在解码回调里分配大对象。
- **最新特性**: API 18 起播/恢复水位可配；API 20 `keepDecodingOnMute` 改善静音切轨；API 26 加载区间可查询；API 26 指标含 stalling 计数/时长（@23）。
- **动效 / 视觉 / 触觉**: 缓冲指示延迟 200ms 出现，避免闪烁；V-05 规格。
- **失败 / 降级**: 连续 underrun 3 次→降低码率（HLS/DASH）或提示网络；内存压力→清空缓存并降级；直播追不上→允许跳帧但保持音频连续；缓冲超时→错误分类重试。
- **性能预算**: VOD 起播后 5s 内二次缓冲次数 0（目标）；缓冲内存 ≤64MB 视频 + 16MB 音频；直播端到端延迟目标 ≤3s（未验收）；8h soak 无单调内存增长。
- **测试与验收**: E：限速 1.2×码率、1% 丢包、50ms 抖动；缓冲 UI 状态；低内存模拟。D：真实网络、弱网地铁、直播。
- **风险 / Spike**: AVPlayer 缓冲策略实际生效程度不可观测；B/C 队列水位需要真机调参；低内存回调与 native 内存核算（92）。

### K-10 错误码映射/重试/恢复/失败诊断

- **优先级 / 里程碑**: P0 · M1-C
- **验收等级**: E（映射/分类/重试/脱敏）；D（真实服务死亡/网络故障）
- **用户行为**: 出错时看到人话（“网络超时”“文件损坏”“设备不支持该格式”“没有网络权限”），可重试/换引擎/复制诊断；诊断包含设备、能力、探测结果、错误链，但不含 token/路径隐私。
- **实现方案**: 统一 `PlaybackError{code, category, retryable, engine, stage, causeChain, probe, metrics}`。分类：`RETRY`（超时/网络/服务死亡/TRY_AGAIN）、`FALLBACK`（5400106/801/无解码器）、`USER_ACTION`（201/401/403/404/证书/清文）、`FATAL`（内存/内部状态）。重试指数退避 1/2/4s，最多 3 次；`5400105` 重建 player；`FALLBACK` 只在 Router 允许时切 B/C；所有错误写结构化日志（`%{private}`）。
- **HarmonyOS API**: `AVErrorCode` @8/@11 全量（见 §4.5）；`on('error')` @9；`getPlaybackStatisticMetrics()` @23；`getPlaybackInfo()` @12；`deviceInfo.sdkApiVersion`/`deviceType` @6、`performanceClass` @19；native `OH_AVErrCode` @9。
- **最佳实践**: 不用 error message 文本做分支（用 code）；同一错误只提示一次；重试保留位置/倍速/音轨；`5400102` 通常是应用状态机 bug，不应让用户重试；`201` 引导权限设置；`5411012` 引导 HTTPS/网络配置；诊断导出前脱敏 URL/header/文件名；release 关闭 debug/coredump（11）。
- **最新特性**: API 23 统计指标可作为诊断附件；API 26 `AVMetricsEventType`（STALLING/LIP_ASYNC/LOADING_ERROR 等）@23/@26 可订阅；M1 用 @≤20 字段，@23+ 门控。
- **动效 / 视觉 / 触觉**: 错误态视觉/重试按钮见 90/V-05 与 06/G-15；错误出现 150ms 淡入，减少动效直接显示。
- **失败 / 降级**: 重试仍失败→切引擎（若允许）→仍失败→错误页 + 诊断复制；网络恢复监听可自动重试一次（用户未离开）；DRM/权限错误不自动重试。
- **性能预算**: 错误处理 <50ms；诊断导出 <1s；日志单条 ≤4KB，避免风暴（同错误 1s 内合并）。
- **测试与验收**: E：注入 201/401/404/5400101/5400102/5400103/5400104/5400105/5400106/5400108/5410002/5411001..5411012；验证分类/文案/重试次数/脱敏。D：真实断网、服务被杀、证书过期。
- **风险 / Spike**: 部分错误码在不同 API 版本语义差异；`5411012` 仅 @23；服务死亡注入手段待定；诊断字段与 T-08 的字段集需统一。

### K-11 硬解优先/软解回退/失败诊断

- **优先级 / 里程碑**: P0 · M1-C/M1.5
- **验收等级**: C（能力依赖）；D（硬解/功耗/4K 未验收）
- **用户行为**: 支持硬解的设备优先硬解（低功耗、低 CPU）；硬解不可用时自动软解或降级；不因硬解失败黑屏；设置面板不承诺“强制硬解”；诊断显示“当前使用路径”时注明依据（能力探测/系统策略）。
- **实现方案**: A 引擎：硬/软由系统媒体服务决定，**无公开开关**；应用只做预检（能力探测）、源选择（优先兼容档位）、失败分类与回退。B/C：`OH_AVCodec_GetCapabilityByCategory(mime,false,HARDWARE)` @10 优先；为空或实例不足→`SOFTWARE`；仍失败→FFmpeg 软解（仅 Engine C，M2/M3）；硬解 `create/configure/start` 失败→销毁→软解一次→仍失败报错。回退不改变用户进度/音轨；回退后重置时钟 epoch。
- **HarmonyOS API**: `OH_AVCodec_GetCapability` @10、`OH_AVCodec_GetCapabilityByCategory` @10、`OH_AVCapability_IsHardware` @10、`OH_AVCapability_GetMaxSupportedInstances` @10、`OH_AVCapability_AreProfileAndLevelSupported` @10、`OH_AVCapability_AreVideoSizeAndFrameRateSupported` @10、`OH_AVCapability_GetVideoSupportedPixelFormats` @10；`OH_AVCapability_IsSecure` @24；`OH_AVCodec_GetCapabilityList` @24；`OH_VideoDecoder_CreateByMime` @9；`OH_AudioCodec_CreateByMime` @11；MIME 常量见 02/K-19。
- **最佳实践**: 探测结果缓存（§4.4）；按“硬解 + 目标分辨率/帧率/profile/level”组合判断，不能只看 MIME；实例数不足时先释放预览/缩略图解码器；4K60 只在能力满足时启用；软解回退要降低并发（字幕/缩略图暂停）；诊断记录“探测结论 + 实际失败点”，不虚构“已用硬解”。
- **最新特性**: API 22/23 新增 VC1/WMV3/AV1/VP9/RV40/DVVideo 等 MIME（native），API 20 设备可能完全没有；API 24 安全解码器查询；均需门控。
- **动效 / 视觉 / 触觉**: 回退提示用非打断式 toast；不因回退弹全屏对话框。
- **失败 / 降级**: 硬解失败→软解→降分辨率/码率（HLS/DASH）→错误；软解性能不足→丢帧但保持音频；DRM 源禁止软解回退（安全路径）。
- **性能预算**: 硬解 1080p30 CPU ≤15%（目标）；软解 1080p30 ≤60% 四核；4K60 仅硬解；回退到首帧 ≤1s；功耗目标待真机基线。
- **测试与验收**: E：模拟器只验 1080p30 H.264 软解功能，不外推硬解；C：逐设备记录 MIME/profile/level/实例数；D：硬解/4K60/HDR/功耗。
- **风险 / Spike**: AVPlayer 不暴露实际解码器；能力探测与媒体服务策略可能不一致；设备厂商白名单；软解回退的许可证（FFmpeg LGPL）与性能。

### K-12 能力探测与设备分级

- **优先级 / 里程碑**: P0 · M1-C/M1.5
- **验收等级**: C（逐设备）；E（探测框架/缓存/门控）
- **用户行为**: 首次启动/升级后短暂后台探测；不支持的编码/分辨率提前提示；低端设备自动降低缓冲/缩略图并发/特效；同一设备不重复探测；诊断可查看能力矩阵。
- **实现方案**: `CapabilityService` 在 TaskPool/worker 中一次性查询：视频 MIME（AVC/HEVC/MPEG2/MPEG4/VC1/WMV3/VP8/VP9/AV1/VVC/RV40/DVVideo）、音频 MIME（AAC/MP3/FLAC/Vorbis/Opus/AC3/EAC3/DTS/TrueHD/ALAC/APE/AudioVivid）、每项 profile/level/宽高/帧率/像素格式/实例数/硬软/安全。结果按 `sdkApiVersion + 设备型号 + OS build` 缓存到 preferences，版本升级失效。设备分级：`performanceClass` @19（HIGH/MEDIUM/LOW）+ 硬解最大分辨率/帧率 + 内存压力信号；分级驱动缓冲、缩略图并发、动效（T-12）。
- **HarmonyOS API**: 同 K-11；`deviceInfo.performanceClass` @19、`deviceInfo.sdkApiVersion` @6、`deviceInfo.deviceType` @6；`OH_GetSdkApiVersion()` @10；`@ohos.systemCapability`/`canIUse` 用于 Kit 级门控（UI 侧）；`OH_AVCapability_GetVideoWidthRange/HeightRange/FrameRateRange` @10；`GetSupportedProfiles/LevelsForProfile` @10。
- **最佳实践**: 探测在后台线程，避免首帧卡顿；每 MIME 探测失败要区分“无该 MIME”与“查询失败”；缓存带 schema 版本；API 20 设备不要直接引用 @22/@23 才导出的 MIME 常量符号（旧设备缺少该导出会导致加载失败），用字面量字符串探测并做版本门控；能力探测只作预过滤，最终以实际打开结果为准；实例预算预留 1 个给系统/预览。
- **最新特性**: API 19 设备性能等级；API 24 能力列表/安全解码器；API 26 解码顺序特性；用 API 级别门控，不静态依赖高版本符号。
- **动效 / 视觉 / 触觉**: N/A；设置页能力矩阵展示见 06/G-14。
- **失败 / 降级**: 探测失败→按“保守档”运行（1080p30 H.264、软解、低并发）；缓存损坏→重探；能力与播放结果冲突→以播放结果修正缓存。
- **性能预算**: 全量探测 ≤150ms（后台）；缓存读取 ≤20ms；探测不触发解码器实例创建（只查 capability，不 Create）。
- **测试与验收**: E：模拟器记录能力矩阵；缓存/失效；低端档降级开关。C/D：Kirin/骁龙/不同 API 20/23/26 设备逐项记录。
- **风险 / Spike**: 能力查询与媒体服务实际策略不一致；`performanceClass` 在模拟器/旧设备的值；内存压力 API 选型待定；MIME 字符串跨版本兼容。

### K-13 SurfaceLoss/Flush/旋转恢复

- **优先级 / 里程碑**: P0 · M1-C
- **验收等级**: **E（主，丢失/epoch/flush 逻辑）+ D（旋转/折叠/多窗口/PiP，未验收）**；D 子能力不得以 E 签收。
- **用户行为**: 旋转、折叠、分屏、后台回前台、PiP 进出后画面自动恢复；不出现“有声音无画面”、绿屏、花屏、旧帧残留；恢复后进度不跳。
- **实现方案**: Surface 丢失（`onSurfaceDestroyed` 或尺寸 0）→ lease 标记 lost、epoch++、渲染者停止输出；新 Surface（`onSurfaceCreated`）→ 若同 epoch 尺寸变化只更新 rect；否则重建渲染目标。A：更新 `AVPlayer.surfaceId`（合法状态），等待 `startRenderFrame`，期间隐藏 XComponent；B/C：`OH_VideoDecoder_Flush` → `SetSurface(newWindow)` → 从最近关键帧恢复 → 重锁 clock。背景回前台：若系统已 stop，走 K-07 恢复流程；若仅 Surface 丢失，不重建 player。
- **HarmonyOS API**: XComponent surface 回调 @12；`AVPlayer.surfaceId` @9；`OH_VideoDecoder_SetSurface` @9（执行态可调）；`OH_VideoDecoder_Flush/Start` @9；`OH_NativeWindow_CreateNativeWindowFromSurfaceId/Destroy` @12/@8；`OH_MD_KEY_VIDEO_DECODER_BLANK_FRAME_ON_SHUTDOWN` @20（停止时输出黑帧，防冻结残影，仅 surface 模式）。
- **最佳实践**: 先停推帧再换 Surface，避免旧帧写入新窗口；换 Surface 后清空视频输出队列；恢复从关键帧开始，不追补丢失帧；Surface 丢失期间音频可继续（若产品允许），否则暂停；所有恢复动作带 generation；不要在 `onSurfaceDestroyed` 同步做重活。
- **最新特性**: API 20 解码器停止黑帧键；native AVPlayer side output @26 仅备选路径可用，不替代主 Surface。
- **动效 / 视觉 / 触觉**: 恢复用 120ms 淡入；减少动效直接切；黑帧遮罩颜色用主题背景（V-09）。
- **失败 / 降级**: 新 Surface 创建失败→重试 3 次→暂停+提示；`SetSurface` 失败→销毁解码器重建；恢复后 3s 无首帧→seek 回原位再试；多窗口尺寸为 0→等待下一次 changed。
- **性能预算**: 恢复首帧 ≤300ms；旋转 100 次无 ANR/泄漏；恢复丢帧 ≤3；不增加持续 CPU。
- **测试与验收**: E：Surface 销毁/重建/旧 epoch 回调；尺寸变化；后台回前台。D：旋转 100 次、折叠、分屏、PiP、HDMI 插拔。
- **风险 / Spike**: AVPlayer 播放中换 surfaceId 的实际行为；PiP 下 Surface 归属；native 解码器换 Surface 后是否需要重新 configure（待验证）；方向锁/多窗口恢复与 G-08/C-17 的交互需联合验证。

### K-14 引擎回退/切源重启 UX

- **优先级 / 里程碑**: P0 · M1-C
- **验收等级**: E（回退闸门/进度保留/提示）；D（回退后性能/画质）
- **用户行为**: 当前引擎无法播放时，应用短暂提示“正在切换播放内核”，保留进度/音量/倍速/字幕延迟后重启；切换失败给出明确错误；用户不会在不知情的情况下被“无缝”换引擎；M1 不支持格式直接提示，不假装可回退。
- **实现方案**: `EngineRouter` 的 fallback ladder 由源类别/阶段决定；回退前 `snapshot()`（位置、音量、倍速、音轨偏好、字幕轨/延迟、A-B、画面比例）；`old.close()` 完成后再 `new.open()`；新引擎 `prepare` + `seek(snapshot.pos)` + 恢复轨道/倍速；整个过程 UI 显示“重启中”，禁止用户操作冲突命令；自动回退 ≤1 次，之后错误页。禁止 A→B/C 的 DRM/HDR/投屏/PiP 源。
- **HarmonyOS API**: `reset/release` @9；`getPlaybackPosition` @18；`setPlaybackRate` @20；`setVolume` @9；`selectTrack` @12；`setSpeed` @9；SurfaceLease/K-04；错误码 K-10。无专门“切引擎”API。
- **最佳实践**: 不做运行时无缝 handoff（基线）；切换期间保持 SurfaceLease 不变，只换渲染者；新引擎首帧后再撤旧占位；保留进度用毫秒整数，避免浮点漂移；回退失败不循环；回退原因写入诊断但不对用户暴露内部引擎名（可用“兼容模式”文案）。
- **最新特性**: API 26 播放列表可减少切源重建（同一 AVPlayer 内 advance），但兼容 20 不可用；M1 用 reset/重开。
- **动效 / 视觉 / 触觉**: 200ms 淡出→loading→200ms 淡入；不使用 blur/共享元素；减少动效直接切换；触觉只在切换完成时一次轻震（G-19）。
- **失败 / 降级**: 新引擎 prepare 失败→回原引擎一次（若原引擎仍可用）→错误页；进度无法恢复→从 0 开始并提示；回退后音轨不可用→默认音轨并提示。
- **性能预算**: 回退总时长以 92 `PB-OPEN-08` 为准（T 1.5s 本地/3s 网络；G 2.5s/4s；F 4s/6s）；回退期间不重复下载已缓存数据；用户可取消等待。
- **测试与验收**: E：强制 A 失败→B/C 桩；进度/倍速/音轨恢复；回退失败；DRM 源禁止回退。D：真实格式回退（M2）。
- **风险 / Spike**: 回退后音频输出/焦点重建；字幕与音轨映射跨引擎不一致；回退 UX 可能被误认为“崩溃重启”。

### K-15 Engine B SystemNative（AVDemuxer+OHCodec）

- **优先级 / 里程碑**: P1 · M2
- **验收等级**: D（真机链路/吞吐/seek）；E（模拟器仅 H.264/AAC MP4 链路冒烟）
- **用户行为**: M2 打开 AVI/WMV/RMVB/FLV/ASF/VOB 等本地/HTTP 传统容器时，若平台 demuxer 支持则直接播放，否则提示不支持；播放/暂停/seek/音轨切换可用；首帧比 A 慢可接受但不崩。
- **实现方案**: 调用链：`OH_AVSource_CreateWithFD/URI/DataSourceExt` → `OH_AVSource_GetSourceFormat/GetTrackFormat` → `OH_AVDemuxer_CreateWithSource` → `SelectTrackByID` → 循环 `ReadSampleBuffer`（@11）→ `OH_AVBuffer_GetBufferAttr/GetAddr` → 视频 `OH_VideoDecoder_CreateByMime`（@9）→ `Configure`（`OH_MD_KEY_CODEC_MIME/WIDTH/HEIGHT/PIXEL_FORMAT/FRAME_RATE/CODEC_CONFIG` @9/@10）→ `SetSurface` → `Prepare/Start` → `PushInputBuffer`（@11）/`RenderOutputBufferAtTime`（@12，03 负责调度）；音频 `OH_AudioCodec_CreateByMime` @11 → PCM → OHAudio（04）。Seek：`OH_AVDemuxer_SeekToTime` @10 → flush → 从关键帧喂入。控制线程串行化命令；demux/解码/音频/时钟各自线程（§4.3）。
- **HarmonyOS API**:
  - `OH_AVSource_CreateWithFD` @10、`CreateWithURI` @10（仅 HTTP progressive）、`CreateWithDataSource` @12、`CreateWithDataSourceExt` @20；`OH_AVSource_GetCustomMetadataFormat` @18。
  - `OH_AVDemuxer_CreateWithSource` @10、`SelectTrackByID/UnselectTrackByID` @10、`ReadSampleBuffer` @11、`SeekToTime` @10、DRM 回调 @11/@12（基线不用）。
  - `OH_VideoDecoder_*` @9–@20（`QueryInputBuffer/GetInputBuffer/QueryOutputBuffer/GetOutputBuffer` @20 为推荐新接口）；`OH_AudioCodec_*` @11；`OH_AVBuffer_*` @11；`OH_AVFormat_*` @9/@10。
  - 权限：本地 FD 无额外权限；HTTP 需 `INTERNET`；SMB 不走 B。
- **最佳实践**: 必须按 `OH_AVSource` 实际能打开为准，不按 FFmpeg 容器表承诺；`ReadSampleBuffer` 只读选中轨；PTS 用 `OH_AVCodecBufferAttr.pts` 驱动时钟，不按解码顺序；EOS 用 flag 处理；seek 后清空所有队列；解码器回调线程不得阻塞；错误统一映射到 `OH_AVErrCode` 再转 K-10；实例数遵循 capability。
- **最新特性**: API 20 `OH_AVSource_CreateWithDataSourceExt`（userData，便于代理/自定义数据源扩展；B 本身不承诺 SMB/RTSP）；API 20 decoder Query/Get buffer 接口；API 22 新 MIME（VC1/WMV3 等）可用于能力探测，但设备未必有。
- **动效 / 视觉 / 触觉**: N/A（内核）；首帧/缓冲视觉同 90。
- **失败 / 降级**: `OH_AVSource` 打不开→B 不适用（不是错误，交 C/提示）；解码器创建失败→软解（C）或提示；seek 失败→近似关键帧；音频解码失败→静音视频并提示；任何 B 失败不回退 A（A 本来就不支持该容器）。
- **性能预算**: Engine B 首帧引用 `PB-OPEN-01` 的 guardrail/fail 作为上限（不得把 B 的慢启动写成达标）；seek 引用 `PB-SEEK-01/02`；CPU/内存待真机；不得比 A 多一次全帧拷贝（surface 模式）。
- **测试与验收**: E：模拟器仅验证 MP4(H.264/AAC) 链路与状态机（不代表 B 的目标容器）；D：AVI/WMV/RMVB/FLV/ASF/VOB 逐容器、逐设备；seek/切轨/长播。
- **风险 / Spike**: AVDemuxer 容器覆盖未知（R-02）；部分容器索引缺失导致 seek 不可用；B 与 A 的容器重叠造成路由复杂度；音频输出同步（04）；无 DRM/后台/PiP。

### K-16 Engine C NetworkNative（FFmpeg AVIO+OHCodec）

- **优先级 / 里程碑**: P1 · M2（只 SMB；RTSP/RTMP 归 M3，不进入 M2 发布）
- **验收等级**: D（SMB 吞吐/延迟/seek）；C（协议/服务器能力）；RTSP/RTMP 为 M3，不进入 M2 验收
- **用户行为**: M2 的 SMB 源可浏览并播放；RTSP/RTMP 为 M3（能力探测/不发布）；弱网/断线可重连；seek 在可 seek 容器上可用；不支持的协议/编码明确提示；不静默降级到不安全协议。
- **实现方案**: 网络层：SMB 走 libsmb2（SMB2/3 signing/seal），HTTP/WebDAV 走 libcurl（WebDAV/DLNA 的 HTTP 播放仍归 A）→ 自定义 AVIO `read/seek` → FFmpeg `avformat_open_input/av_read_frame` → packet 队列 → OHCodec（硬优先/软回退）→ Surface/OHAudio；时钟用 OHAudio 时间戳或 FFmpeg PTS + steady clock。RTSP/RTMP 归 M3：M2 只构建 `--disable-network` 的 base，net 变体不构建；恢复需先修订 ADR-006（自研协议层或 pin 修复 CVE-2026-107696），并完成重定向/超时/ASan fuzz 证据（G-E3）。
- **HarmonyOS API**: FFmpeg（LGPL，见 12）；`OH_VideoDecoder_*` @9–@20、`OH_AudioCodec_*` @11、`OH_AVBuffer_*` @11、`OHNativeWindow` @8/@12；OHAudio @10/@15；libcurl/libsmb2（12）；权限 `INTERNET`（@9）+ `GET_NETWORK_INFO`（@8，用于网络状态）；SMB 凭据用 Asset Store（X-05），不明文落盘；禁止 SMB1/guest/NTLMv1。
- **最佳实践**: FFmpeg 每个 demux 上下文单线程使用；AVIO 超时/取消必须可中断；SMB 读放大要控制（顺序预读 + 有界缓存）；RTSP 优先 TCP interleaved；RTMP 仅 P2；所有网络输入做长度/路径/重定向校验；日志脱敏；FFmpeg 只做 demux/协议/软解，硬解直连 OHCodec；LGPL 动态链接 + NOTICE + 源码/重链接材料。
- **最新特性**。FFmpeg 依赖见 K-37。OHCodec API 20 新 buffer 查询接口，API 15 OHAudio 时间戳。无 HarmonyOS 专属新特性可依赖。[K-37 构建配置](12-build-native.md#k-37-ffmpeg-lgpl-构建配置)
- **动效 / 视觉 / 触觉**: N/A；缓冲/重连提示同 90。
- **失败 / 降级**: SMB 认证失败→提示凭据/权限，不重试死循环；RTSP 超时/401/404→分类（M3）；网络断开→指数退避重连（最多 3 次）；硬解失败→软解；容器索引缺失→禁用 seek；任何 C 失败不回退 A（协议不兼容）。
- **性能预算**: SMB 顺序读 ≥20MB/s（M2 目标，未验收；PB-NET-05）以支撑 4K；4K 首帧 ≤2s；seek ≤2s；8h 无句柄/内存泄漏。RTSP 延迟 ≤500ms 为 M3 目标，不进入 M2 承诺。
- **测试与验收**: E：模拟器只测 FFmpeg demux + OHCodec 软解桩（H.264/AAC 本地文件），不测 SMB/RTSP 吞吐；D（M2）：SMB2/3 signing/seal、断线重连、4K、seek；D（M3，不进入 M2 发布）：RTSP TCP/UDP。
- **风险 / Spike**: **R-01 已由 ADR-006 关闭**（M2 只 base、net 变体不构建、RTSP/RTMP M3）；残余 CVE-2026-107696/重定向/ASan fuzz 见 G-E3；libsmb2 的 CVE-2025-57632 覆盖仍待 G-E2 验收，SMB 保持禁用；libsmb2 吞吐/签名开销；RTSP 时间戳/RTCP 同步（M3）；FFmpeg LGPL 合规；SMB 凭据安全；C 与 A 的源重叠（HTTP 走 A）。

### K-17 DRM/CENC 路由与能力边界

- **优先级 / 里程碑**: P2 · M3
- **验收等级**: C（设备 DRM 方案/内容）；D（安全路径/投屏限制未验收）
- **用户行为**: 遇到受保护内容时，若设备支持对应 DRM 方案则正常播放；不支持时明确提示“设备/内容不支持”，不尝试绕过；不承诺 Widevine/PlayReady 等具体方案；投屏/录屏/截图对 DRM 内容按系统限制处理。
- **实现方案**: 仅 Engine A。流程：`on('mediaKeySystemInfoUpdate')` @11 收到 `MediaKeySystemInfo[]`（uuid/pssh）→ `drm.isMediaKeySystemSupported(name)`/`isMediaKeySystemSupported(name,mime,level)` → `drm.createMediaKeySystem(name)` @11 → `MediaKeySession.generateMediaKeyRequest` → HTTPS license 请求 → `processMediaKeyResponse` → `AVPlayer.setDecryptionConfig(session, secureVideoPath)` @11 → prepare/play。`secureVideoPath` 依据 `requireSecureDecoderModule` 与设备安全解码器能力；无法安全路径则失败而不是明文降级。Native B/C 不实现 DRM。
- **HarmonyOS API**: `@ohos.multimedia.drm` @11（`createMediaKeySystem`、`isMediaKeySystemSupported`、`MediaKeySession.generateMediaKeyRequest/processMediaKeyResponse/requireSecureDecoderModule`）；`AVPlayer.setDecryptionConfig(mediaKeySession, secureVideoPath)` @11；`on('mediaKeySystemInfoUpdate')` @11；`getMediaKeySystemInfos()` @11；native `OH_VideoDecoder_SetDecryptionConfig` @11（B/C 不用）；错误码 `AV_ERR_DRM_BASE=200`/`AV_ERR_DRM_DECRYPT_FAILED=201`，DRM Kit 24700101/24700201。
- **最佳实践**: license URL/令牌不写日志；TLS 校验不可关闭；DRM 内容禁止截图/录屏/投屏（按系统）；不在代理层解密或转发密钥；按官方流程在收到 `mediaKeySystemInfoUpdate` 后、`prepare` 前调用 `setDecryptionConfig`（顺序待真机验证）；多 pssh 逐个匹配，不猜测；失败不重试无限循环；个人使用不承诺商业 DRM 全覆盖。
- **最新特性**: API 11 DRM 基线；API 14 `isMediaKeySystemSupported` atomicservice；无更高版本必须依赖。HDR Vivid + DRM 组合只走 A。
- **动效 / 视觉 / 触觉**: 受保护内容提示用中性文案；错误视觉同 90；不显示密钥/许可证细节。
- **失败 / 降级**: 无匹配 DRM 方案→“设备不支持此版权保护”；license 网络失败→可重试；安全解码器缺失→提示，不降级明文；解密失败→停止并诊断（不输出帧）。
- **性能预算**: DRM 初始化 ≤1s（网络 license 除外）；不增加每帧解密拷贝（secure path 由系统）；内存不留密钥明文。
- **测试与验收**: C：设备 DRM 方案矩阵（仅记录系统声明，不承诺）；D：真实受保护片源（若无可标记未验收）；错误注入（license 超时/拒绝/证书错误）。
- **风险 / Spike**: 无测试内容；DRM 方案与设备绑定；安全路径与投屏/录屏冲突；个人使用/未来上架的合规边界（10/11）；不得绕过 DRM。

## 4. 横向设计

### 4.1 SurfaceLease/SurfacePool 细节

- 角色：`fullscreen`、`mini`、`pip`、`preview`、`cast-local-placeholder`。每个角色最多一个活动 lease；`fullscreen`/`mini` 共享同一 XComponent 根节点，不重建 Surface（G-24）。
- 状态：`free → bound → pinned → lost → released`。`lost` 只能由新 `onSurfaceCreated` 或显式 `rebind` 恢复；`released` 不可复用。
- 引用计数：每个渲染者 `acquire` 一次、`release` 一次；pool 在所有 lease 释放后才允许销毁 XComponent。
- 线程：Surface 回调在 UI 线程；native window 创建/销毁在控制线程；两者通过事件队列串行化，避免并发 destroy。
- 不变量：`surfaceId` 不为空字符串；epoch 只增不减；旧 epoch 的帧/回调丢弃；PiP pin 期间不响应页面隐藏的 release。

### 4.2 PlaybackClock 细节

- 对外接口：`start/stop/pause/relock(mediaUs, reason)/nowMediaUs()/rate`。内部 anchor 用 `steady` 时钟，禁止墙钟。
- A 引擎采样：播放中每 250ms 读一次 `getPlaybackPosition`（@18），连续 3 次异常值丢弃；`getCurrentPresentationTimestamp`（@23）可用时优先；UI 用 250ms 插值，避免进度条抖动。
- B/C 采样：OHAudio `OH_AudioRenderer_GetAudioTimestampInfo`（@15）每次回调或 50ms 读取；`mediaUs = framePosition / sampleRate * 1e6 - latencyUs`；latency 由 `OH_AudioRenderer_GetLatency`/`OH_AudioStreamBuilder_SetLatencyMode` 配置与实测校准（04）。
- 重锁原因枚举：`SEEK`、`SPEED`、`TRACK_SWITCH`、`ROUTE_CHANGE`、`AUDIO_INTERRUPT`、`UNDERRUN_END`、`SURFACE_RECOVER`、`ENGINE_SWITCH`、`BACKGROUND_RESUME`。每次重锁 `epoch++`，旧缓冲区按 epoch 丢弃。
- 漂移策略：音频为主；视频落后 >80ms 丢帧追；超前 >80ms 等待/重复帧；单次校正 ≤40ms；连续校正需间隔 ≥500ms；具体帧调度归 03。

### 4.3 缓冲/队列/线程模型（B/C）

- 线程：控制线程（命令串行）、reader 线程（demux）、视频解码回调线程（系统）、音频解码回调线程（系统）、音频渲染回调线程（系统）、时钟/统计线程（可选）。禁止跨线程直接调用 OHCodec 控制 API；控制命令通过任务队列投递。
- 队列：视频 packet 队列容量 32 包或 32MB（取小）；音频 64 包或 8MB；PCM ring 500ms–1s；视频输出队列 ≤3 帧（surface 模式由解码器持有）。高/低水位 75%/25%。
- 背压：reader 在高水位等待（条件变量 50ms 超时 + 取消检查）；解码器输入 buffer 由回调驱动，不主动轮询（API 20 可用 Query/Get 超时接口）；音频渲染回调不得阻塞，PCM 不足时输出静音并标记 underrun。
- 内存：1080p 目标 ≤96MB 管线内存；4K ≤256MB；低内存回调触发时丢弃非关键帧 packet、清空 PCM、降低预读。
- 错误：回调只置原子错误码 + 唤醒控制线程；控制线程统一 teardown，避免在回调里 destroy codec。

### 4.4 能力探测与设备分级

- 探测项：每 MIME 的 `IsHardware`、`IsSecure`（@24）、`GetMaxSupportedInstances`、宽高范围、帧率范围、profile/level、像素格式、低延迟特性（`VIDEO_LOW_LATENCY`）。
- 分级建议：`HIGH`（4K60 HEVC/AV1 硬解、performanceClass HIGH）→ 默认 4K、缓冲 5s、缩略图并发 4；`MEDIUM`（4K30/1080p60）→ 1080p 优先、缓冲 4s、并发 2；`LOW`（1080p30/软解为主）→ 1080p30、缓冲 3s、并发 1、关闭重特效。
- 缓存键与失效见 §2.5；能力矩阵 UI 见 06/G-14；自动降级策略见 92/T-12。
- 约束：`GetMaxSupportedInstances` 为 0/1 时，不与预览/缩略图并发硬解；AVPlayer 实例上限 16（SDK 注释）且受芯片限制。

### 4.5 错误码映射（统一口径）

| 错误码 | 含义 | 分类 | 用户文案方向 | 动作 |
|---|---|---|---|---|
| 201 | 权限拒绝 | USER_ACTION | 无网络/文件权限 | 引导设置 |
| 401 | 参数错误 | FATAL | 内部错误 | 记录，不重试 |
| 801 | 能力不支持 | FALLBACK | 设备不支持 | 预检/降级 |
| 5400101 | 内存不足 | RETRY(有限) | 内存不足 | 释放实例后重试 |
| 5400102 | 状态不允许 | FATAL | 内部错误 | 修正状态机 |
| 5400103 | I/O 错误 | RETRY | 文件/网络读取失败 | 重试/换源 |
| 5400104 | 超时 | RETRY | 连接超时 | 退避重试 |
| 5400105 | 服务死亡 | RETRY | 播放服务异常 | 重建 player 一次 |
| 5400106 | 格式不支持 | FALLBACK | 不支持该格式 | B/C 或提示 |
| 5400107 | 音频中断 | USER_ACTION | 被其他应用打断 | 暂停/恢复 |
| 5400108 | 参数越界/非法 | FATAL | 内部错误 | 修正参数 |
| 5410002 | 连续 seek 不支持 | FALLBACK | — | 退回精确 seek |
| 5410003/4 | 超分不可用/未启用 | FALLBACK | — | 关闭超分 |
| 5410005（native） | 流变化 | RETRY | 流已变化 | 重新探测/重开 |
| 5410006（native） | 稍后重试 | RETRY | 网络繁忙 | 退避 |
| 5411001 | 域名不存在 | RETRY | 找不到服务器 | 检查 URL/DNS |
| 5411002 | 连接超时 | RETRY | 连接超时 | 退避 |
| 5411003 | 网络异常 | RETRY | 网络异常 | 重试/提示 |
| 5411004 | 网络不可用 | RETRY | 无网络 | 等待网络 |
| 5411005 | 无网络权限 | USER_ACTION | 无网络权限 | 引导设置 |
| 5411006 | 请求被拒绝 | USER_ACTION | 服务器拒绝 | 检查鉴权 |
| 5411007 | 资源不存在 | USER_ACTION | 文件/链接不存在 | 换源 |
| 5411008/9/10 | 客户端证书/SSL/证书不受信 | USER_ACTION | 安全连接失败 | 不绕过证书 |
| 5411011 | 不支持请求 | FALLBACK | 服务器不支持 | 换协议/提示 |
| 5411012 | 明文 HTTP 被禁 | USER_ACTION | 需要 HTTPS | 网络配置/HTTPS |
| 1..11 | Native AV_ERR_* | 映射到上表 | — | 按语义归类 |
| 200/201 (DRM) | DRM 基础/解密失败 | FATAL | 版权保护失败 | 停止，不降级 |

### 4.6 性能门禁（目标值，未真机验证）

| 门禁 | 目标 | 测量 |
|---|---|---|
| G1 本地 1080p30 H.264 首帧 | `PB-OPEN-01` T/G/F 300/500/800ms | PlaybackMetrics + 打点 |
| G2 HTTP 1080p 首帧 | `PB-OPEN-02` 800/1200/2000ms | 同上 |
| G3 HLS 起播 | `PB-OPEN-03` 1.5/2.5/3.5s | 同上 |
| G4 本地 seek | `PB-SEEK-01` 120/200/350ms；`PB-SEEK-02` 250/350/600ms | 自建 1000 次 |
| G5 网络 seek | `PB-SEEK-03/04` 400/800/1500ms、800/1500/2500ms | 20Mbps 限速 |
| G6 A/V 漂移 | `PB-AV-01/02` p95 ≤40ms，p99 ≤80ms | 时钟采样 + 真机高速相机 |
| G7 恢复（Surface/后台） | `PB-OPEN-09` 300/500/800ms | 打点 |
| G8 回退 | `PB-OPEN-08` 1.5/3s 本地，2.5/4s 网络 | 打点 |
| G9 内存 | `PB-MEM-01` 180/250/350MB；`PB-MEM-02` 400/500/600MB | Profiler |
| G10 稳定性 | 8h soak、1000 seek、100 切轨无泄漏 | T-14 |

### 4.7 测试与验收矩阵（本域）

- **E（模拟器，API20 x86_64）**：AVPlayer 状态机/错误码/幂等；FD/URL/headers；seek/暂停/恢复；SurfaceLease epoch；Router 路由表；能力探测框架；软解 1080p30 H.264/AAC MP4；HLS（模拟器网络）；不支持格式提示。
- **D（真机）**：硬解/4K60/HDR/PiP/后台/锁屏/耳机/蓝牙/投屏/折叠/多窗口/SMB/RTSP 吞吐/功耗。当前全部“未验收”。
- **C（能力）**：逐设备能力矩阵；容器探测（AVI/WMV/RMVB/FLV/ASF/VOB）；DRM 方案；HDR Vivid；AV1/VP9/VVC；SMB 服务器差异。
- **错误注入**：DNS 失败、404、TLS 证书错误、明文 HTTP、5400106、服务死亡、低内存、Surface 销毁、网络抖动（1.2×码率、1% 丢包、50ms 抖动）。
- **证据**：每项记录设备型号/API/构建/日期/片源/命令/结果；无真机写“未验收”，不得用模拟器代 D。

### 4.8 与其它文档边界

- 02 负责容器/编码/HDR 矩阵与探测字段的完整列表；本文只定义“谁用这些字段做路由”。
- 03 负责 `RenderOutputBufferAtTime`、VSync/VRR、A/V 同步算法、HDR 元数据/CSC；本文只定义时钟接口与重锁事件。
- 04 负责 OHAudio、音轨、焦点、EQ、直通；本文只引用音频时间戳与中断事件。
- 05 负责字幕解析/渲染/双字幕；本文只定义字幕轨切换事务与字幕延迟恢复。
- 09 负责 AVSession/投屏/PiP/后台连续任务；本文只定义“这些场景强制 A”的路由约束。
- 12 负责 FFmpeg/libsmb2/libcurl 构建、LGPL、ABI；本文只定义调用链与协议可行性风险。
- 92/94 负责性能工程与 soak 细则；本文给出门禁目标。

### 4.9 AVPlayer 状态迁移速查（ArkTS）

| 当前状态 | 命令/事件 | 目标状态 | 备注 |
|---|---|---|---|
| idle | 设置 `url`/`fdSrc`/`dataSrc` | initialized | 设置成功即迁移；无效源可能直接 error |
| initialized | `prepare()` | prepared | 5400102（状态）/5400106（格式） |
| prepared | `play()` | playing | 首帧由 `startRenderFrame` 标记 |
| playing | `pause()` | paused | — |
| playing | 自然播完 | completed | `loop=true` 时不进入 completed |
| paused | `play()` | playing | — |
| completed | `play()` | playing | 状态注释明确为从头重播 |
| prepared/playing/paused/completed | `stop()` | stopped | 释放内存资源，保留属性 |
| stopped | `prepare()` | prepared | 状态注释明确允许再次 prepare |
| initialized/prepared/playing/paused/completed/stopped/error | `reset()` | idle | 重置源与 loop，保留其他属性 |
| 除 released 外任意 | `release()` | released | 终态，不可复用 |
| 任意（播放服务错误） | `on('error')` | error 或不变 | SDK 注释：非所有 error 事件都进入 error 态 |
| 任意（系统后台） | `StateChangeReason.BACKGROUND` | 可能 paused/stopped | 无 Media Controller 权限时可能被挂起/停止 |
| prepared/playing/paused/completed | `seek()` | 不变 | 完成由 `seekDone` 通知；连续模式无 seekDone |

- 命令白名单外调用统一返回 5400102；实现层必须先校验状态，再调用 AVPlayer，避免把“状态错误”误报为格式/网络错误。
- `stop()` 后不能直接 `play()`；需 `prepare()`（或 `reset()` 后重设源）。该行为以 SDK 注释的状态白名单为准。

## 5. 风险、Spike 与未验证项

### 5.1 P0 风险

- **R-01 FFmpeg `--disable-network` 与 RTSP/RTMP 冲突（已关闭，ADR-006）**：裁决为 M2 只构建/发布 base（`--disable-network`），net 变体不构建；SMB 走 libsmb2 自定义 AVIO，HTTP/WebDAV 走 libcurl；RTSP/RTMP 归 M3、不进入 M2 发布。恢复需修订 ADR-006 并完成 CVE-2026-107696/重定向/超时/ASan fuzz 证据（G-E3）。不得再声称 FFmpeg 承担全部网络协议（SMB 走 libsmb2、HTTP/WebDAV 走 libcurl、RTSP 不构建），也不得把 RTSP/RTMP 提前到 M2 之前发布。
- **R-02 Engine B 容器覆盖未知**：`OH_AVSource`/`OH_AVDemuxer` 未公开容器清单；若 AVI/WMV/RMVB/ASF/VOB 打不开，B 只覆盖与 A 重叠的 MP4/TS/MKV，项目价值下降。Spike：在 API20/26 设备上用 `OH_AVSource_CreateWithFD` 逐个尝试并记录。
- **R-03 AVPlayer DASH 边界**：`createMediaSourceWithUrl` 注释列 DASH，但 `setMediaSource`/`fdSrc` 注释未列；逐设备/片源验证，失败必须可回退错误态，不得承诺全 DASH。
- **R-04 无真机导致硬解/HDR/4K60/PiP/后台/SMB 全部未验收**：所有对外文案与 claims 必须按 T-07 收敛。
- **R-05 Surface 切换行为未验证**：AVPlayer 播放中更新 `surfaceId` 的连续性、PiP 绑定、Native 换 Surface 后是否需重新 configure，均需真机 Spike。

### 5.2 P1/P2 风险

- **R-06 能力探测与媒体服务不一致**：探测显示有解码器但 AVPlayer 仍失败；以播放结果修正缓存，不对外承诺。
- **R-07 `dataSrc` fileSize=-1 禁 seek/倍速/loop**：边下边播场景需完整文件大小；否则功能降级要提示。
- **R-08 同 FD 多实例竞争**：探测/元数据/缩略图/播放必须各自 open；否则数据错乱（SDK 注释明确）。
- **R-09 API26 特性不可达**：兼容 20 的设备无法使用播放列表/side output/`getLoadedTimeRanges` 等 @26 接口；M1 设计不得依赖（`MediaSourceLoader` 为 @18，可单独评估）。
- **R-10 后台挂起**：无 Media Controller 权限时系统可能强制挂起/停止；必须由 09 的 AVSession+连续任务解决。
- **R-11 明文 HTTP 限制（@23 5411012）**：API20 设备可能允许，API23+ 拒绝；产品应默认 HTTPS。
- **R-12 Native 音频同步/延迟**：OHAudio 时间戳与渲染延迟在设备上的准确性未知；需 04/03 联合 Spike。

### 5.3 未解决项（需 Spike/真机/官方确认）

1. `OH_AVSource`/`OH_AVDemuxer` 在 API20/26 实际支持的容器清单（AVI/WMV/RMVB/FLV/ASF/VOB）。
2. AVPlayer DASH 的完整支持边界（直播/点播/多码率/DRM）。
3. AVPlayer 播放中切换 `surfaceId` 的连续性与 PiP 行为。
4. AVPlayer `completed` 后 `play()` 已由 SDK 状态注释明确为从头重播；产品是否在会话层拦截以走 P-11 完成行为仍待产品确认。
5. AVPlayer 是否做音调保持（P-04/04 协同）。
6. AVPlayer 内部硬/软解选择是否可观测（hilog/媒体服务日志）。
7. RTSP/RTMP 恢复证据：ADR-006 修订、CVE-2026-107696 复核、重定向/超时/ASan fuzz（G-E3；R-01 已关闭，不阻塞 M2）。
8. OHAudio `GetAudioTimestampInfo` 在 FAST/NORMAL/倍速下的精度。
9. 后台/锁屏/耳机/蓝牙的实际中断序列。
10. 设备 DRM 方案与安全解码路径（无测试内容）。
11. 版本代际映射（6.1/7 与 API23/26）官方确认。
12. 低内存回调与 native 管线内存核算口径。

## 6. 自检与 Review 关注点

### 6.1 模板完备性自检

- K-01..K-17 共 17 个条目，均含：优先级/里程碑、验收等级、用户行为、实现方案、HarmonyOS API（@since/权限/设备限制/错误码）、最佳实践、最新特性、动效/视觉/触觉、失败/降级、性能预算、测试与验收、风险/Spike。
- 无 UI 的内核条目动效写 N/A 或引用 90/06；有用户可见状态的条目给出最小动效约束，不替代 90。
- 所有 D/C 项标注“未验收”；所有不确定 API/行为标注“待验证”。
- 未新增/遗漏 K-01..K-17；未把 RTMP/AVS3/GLES 后处理提升优先级。

### 6.2 技术准确性自检（SDK 证据）

- 已核实：`createAVPlayer`@9、`url/fdSrc`@9、`dataSrc`@10、`surfaceId`@9、`prepare/play/pause/stop/reset/release`@9、`seek`@9、`SeekMode`@8/@12/@18、`setPlaybackRate`@20、`getPlaybackPosition`@18、`getCurrentPresentationTimestamp`@23、`getPlaybackStatisticMetrics`@23、`setPlaybackRange`@18、`MediaSourceLoader`@18、`createMediaSourceWithUrl`@12、`createMediaSourceWithStreamData`@19、`createMediaSourceWithFd/DataSource`@26、播放列表 API@26、`getLoadedTimeRanges`@26。
- 已核实 native：`OH_AVSource_CreateWithFD/URI`@10、`CreateWithDataSource`@12、`CreateWithDataSourceExt`@20、`OH_AVDemuxer_*`@10/@11、`OH_VideoDecoder_*`@9–@20、`OH_AudioCodec_*`@11、`OH_AVCodec_GetCapability/GetCapabilityByCategory`@10、`OH_AVCodec_GetCapabilityList`@24、`OH_AVCapability_IsHardware`@10、`IsSecure`@24、`GetMaxSupportedInstances`@10、`OH_NativeWindow_CreateNativeWindowFromSurfaceId/GetSurfaceId`@12、`OH_VideoDecoder_SetSurface`@9、`OH_AVPlayer_SetVideoSurface`@11、`OH_MD_KEY_VIDEO_IS_HDR_VIVID`@11、`OH_MD_KEY_VIDEO_DECODER_BLANK_FRAME_ON_SHUTDOWN`@20、`OH_AudioRenderer_GetAudioTimestampInfo`@15。
- 已核实权限：`ohos.permission.INTERNET`（system_grant，normal，@9）、`GET_NETWORK_INFO`（system_grant，normal，@8）、`KEEP_BACKGROUND_RUNNING`（system_grant，normal，@8）。
- **未核实**：设备实际解码器、AVPlayer 内部策略、容器覆盖、性能数字、DRM 内容、PiP/后台实际行为。

### 6.3 Review 关注点（请 review 优先打回）

- **P0**：R-01 已关闭（ADR-006；残余 G-E3 证据）；R-02 Engine B 容器覆盖；R-03 DASH 边界；所有 D/C 项是否被误写为已支持；SMB 是否仍被误写为“6.3 即修复”。
- **P1**：`createMediaSourceWithFd/DataSource` @26 与兼容 20 的替代路径是否写清；`surfaceId` 更新状态限制；`dataSrc` fileSize=-1 限制；FD 所有权/竞争；后台挂起约束；错误码分类表是否与 06/G-15、T-08 一致。
- **P2**：动效引用是否足够；性能目标是否可测；风险编号是否与 00/11/12 文档统一。

### 6.4 本轮自检记录（2026-11-09）

- 覆盖：脚本核对 `K-01..K-17` 共 17 个 `### K-` 标题；12 个模板字段各出现 17 次。
- API：逐符号 grep 本机 SDK，修正了 `createMediaSourceWithFd/DataSource`@26 与兼容 20 的落差、`prepare` 在 stopped 状态的例外、`completed→play` 重播语义、`5410005/5410006` 为 native-only、`PushInputBuffer`@11 与 `RenderOutputBufferAtTime`@12 的区分、native AVPlayer 不作为 A 主路径。
- 一致性：统一了 `§4.5`/`§4.3`/`§4.4` 引用；移除 `@?` 占位；补充 §1.4 设备/权限/后台共性约束与 §4.9 状态迁移表。
- 结论：本文为**自检 + 独立审核修订稿**；README §5 的文档级独立审核已执行（`docs/REVIEWS.md`），但 D/C 证据与实现前 Spike 未关闭，不能据此进入实现。

## 7. 参考与证据

- 本机 SDK：`E:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony`（API 26.0.0.105）。
- ArkTS：`ets/api/@ohos.multimedia.media.d.ts`（AVPlayer/MediaSource/MediaSourceLoader/SeekMode/SwitchMode/错误码/指标）；`ets/api/@ohos.multimedia.drm.d.ts`；`ets/api/@ohos.deviceInfo.d.ts`；`ets/component/xcomponent.d.ts`。
- Native：`native/sysroot/usr/include/multimedia/player_framework/avplayer.h`、`avplayer_base.h`、`native_avsource.h`、`native_avdemuxer.h`、`native_avcodec_videodecoder.h`、`native_avcodec_audiocodec.h`、`native_avcodec_base.h`、`native_avcapability.h`、`native_avbuffer.h`、`native_averrors.h`；`native_window/external_window.h`；`ohaudio/native_audiorenderer.h`；`deviceinfo.h`。
- 权限：`toolchains/lib/PermissionDefinitions.json`。
- 章程/清单：`docs/research/README.md` v0.5；`docs/research/00-feature-inventory.md` v1.2。
- 官方最佳实践（SDK 注释内链接）：AVPlayer 视频/音频播放、音频并发/中断、在线视频卡顿优化、短视频平滑切换、AVCodec 视频解码/capability、AVSource/AVDemuxer 开发指南；本机未缓存网页，引用以 SDK 注释原文为准。
