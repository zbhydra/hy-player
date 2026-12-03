# HyPlayer Phase R 研究章程

> 版本: v0.5（Phase R 调研完成 + 独立审核 + REVIEWS_REDTEAM_v1 修复）
> 更新: 2026-11-10
> 状态: **Phase R 调研完成：文档级 P0/P1 已修复；证据门禁 OPEN；待人类签字/红队复核**。18 份域/专题文档均有首版；独立审核与红队复核的文档级 P0/P1 已回填，剩余 P0 为真机/证据缺口（见 `docs/REVIEWS.md`、`docs/GATES.md`）；未写业务代码。裁决见 `docs/DECISIONS.md`。
> 目标: 在写任何业务代码之前，把每个功能的实现技术、HarmonyOS API、最佳实践、最新特性、动效/特效、失败降级、验收标准研究清楚，并经过多轮独立 review。

## 1. 产品与分发定位

- 产品暂定名: **HyPlayer / 鸿影播放器**。
- 分发定位: **个人使用 / 内部测试**，暂不上架华为应用市场。未来上架必须重新做资质、专利、隐私、许可评审。
- 最低系统: HarmonyOS 6.0（`compatibleSdkVersion 20`），`targetSdkVersion 26`，使用本机 SDK API 26 编译。
- 设备: phone（含折叠屏，按 phone + 响应式布局）、tablet、2in1。TV 独立 M3，不承诺 PiP / HdsTabs / HdsVisualComponent / hdsMaterial。
- 性能目标: 性能优先，但**不做未经真机验证的“全格式/全特效/性能极致”宣传**。所有性能/硬解/HDR/投屏项分 E/D/C 三态。

## 2. 审核后的架构基线

### 2.1 三引擎，不做单体 NativeEngine

| 引擎 | 职责 | 引入阶段 |
|---|---|---|
| **Engine A: AVPlayer** | 默认引擎。HLS/DASH/HTTP-FLV、MP4/MKV/TS、DRM/CENC、HDR Vivid、PiP/投屏/后台、系统播控、常见音频。 | M1 |
| **Engine B: SystemNative** | AVDemuxer + OHCodec，只补 AVPlayer 不支持或系统解码更合适的**本地/HTTP 传统容器**（AVI/WMV/RMVB/FLV/ASF/VOB 等，具体以能力探测为准）。 | M2 |
| **Engine C: NetworkNative** | FFmpeg demux + 自定义 AVIO + OHCodec；**M2 只承诺 SMB/自定义 AVIO**；RTSP/RTMP 归 M3、不进入 M2 发布（ADR-006），FTP/SFTP 为 M3；WebDAV/DLNA 最终仍是 HTTP URL，播放交给 A。 | M2（仅 SMB）/M3（RTSP/RTMP） |

- 硬解统一直连 OHCodec；FFmpeg 只做 demux、协议、自定义 AVIO、软解兜底。
- AVS3、GLES 自定义后处理、RTMP 等低价值/高成本项默认 P2，不进入 M1 承诺。
- Native 引擎不承诺 DRM、HDR Vivid、PiP、投屏；这些优先 AVPlayer。
- EngineRouter 打开前做源探测（协议/容器/编码/DRM/HDR/大小），按能力和阶段硬闸门。

### 2.2 Surface / 时钟 / 后台

- **SurfaceLease/SurfacePool**：主画面根节点常驻用于 mini/fullscreen；PiP 使用当前页 XComponent 并 pin 住 lease；cast 不本地渲染；预览独立；所有 surface 可销毁/重建。
- **不做 v1 运行时无缝 handoff**；切换时 UI 明示短暂重启。
- **PlaybackClock 状态机**：AudioClock 为主；无音频/音频失败用 steady clock；flush/seek/切轨/路由变化/倍速/underrun 都要重置或重锁。
- **SurfaceLoss**：Flush + SetSurface + 清残帧 + 恢复；seek 用 generation 丢弃旧回调。
- **后台**：AVSession + 连续任务 AUDIO_PLAYBACK；API20 单连续任务/API21+ 多任务（SDK 注释不完整，待真机/文档复核；仅作设计假设，不对外承诺）；Native 引擎必须自建音频焦点/中断状态机。

### 2.3 来源与安全

- 本地: DocumentViewPicker / PhotoViewPicker / PhotoPickerComponent / AudioViewPicker；Document URI 用 `FILE_ACCESS_PERSIST`；Photo/Audio 选择后复制到应用沙箱作为持久库（Picker URI 跨重启不保证）。
- 不申请 `READ_IMAGEVIDEO` / `READ_AUDIO` 受限权限。
- WebDAV: 目录/鉴权/解析用 native libcurl；播放 URL 交给 AVPlayer（必要时经局域网代理）。
- SMB（M2）: libsmb2 + FFmpeg AVIO（Engine C）；AVPlayer 路径经局域网 HTTP 代理。SMB2/3 + signing/seal，禁 SMB1/guest/NTLMv1，禁明文 `NTLM_USER_FILE`；**G-E2 关闭前 SMB 禁用**。
- DLNA: SSDP + SOAP 只做发现/浏览；投屏优先系统 AVSession/AVCastPicker；第三方 DLNA 渲染器作为 P2。
- 投屏: `AVMediaDescription.mediaUri` 必填，本地/鉴权源统一走局域网 HTTP 代理；不做防盗链/DRM 绕过；代理必须绑定 LAN IP、随机 token、TTL、allowlist、路径规范化、Range/并发限制、结束即停。
- 凭据: Asset Store Kit；`STORE_PERSISTENT_DATA` 仅在用户显式“记住密码”时使用；日志 `%{private}`；Release 关 debug/coredump。
- FFmpeg 使用禁网的 LGPL base，硬解直连 OHCodec。SMB 走 libsmb2 自定义 AVIO，HTTP/WebDAV 走 libcurl。RTSP/RTMP 归 M3，本期构建采用 ADR‑006 的 base 配置。动态 `.so` 的源码、构建脚本、重链接材料和 NOTICE 随交付记录。[K-37 构建配置](12-build-native.md#k-37-ffmpeg-lgpl-构建配置)
- libsmb2 的源码版本、提交和散列见 K-38。CVE-2025-57632 覆盖待验，SMB 保持禁用直到 G-E2 关闭。libcurl 精确 pin。FFmpeg、libsmb2 与 libcurl 的供应链要求包括 SBOM、CVE 扫描、NOTICE 和源码包。[K-38 构建配置](12-build-native.md#k-38-libsmb2--libcurl-构建与-pin)
- HDS/UI Design Kit: 华为专有 SDK，按 API/设备逐符号门控；不作为唯一解码/UI 路径；保留移除方案。

### 2.4 阶段与验收

- **M1-C 功能预览**：模拟器可验收 UI、状态机、错误路径、字幕、续播、完成行为、播放列表、Picker、HTTP/HLS、Open With/分享。DASH 点播标 C（E 仅 MPD 解析/拒绝/错误路径），不列入模拟器实播承诺。
- **M1.5 真机性能验收**：硬解、4K60、HDR、帧率、功耗、PiP/后台、音频路由、2in1/tablet/折叠/多窗口。**M1.5 不含 SMB/WebDAV/DLNA/投屏**（见 ROADMAP §3.11、DECISIONS ADR-008）；其前置 Spike 归 M0.5/M2，不计入承诺。**M2 的引擎新增只含 Engine B + Engine C SMB；RTSP/RTMP/FTP/SFTP 为 M3；Engine C 的 RTSP 不进入 M2 发布；FFmpeg net 变体不构建**（ADR-006）。
- **M1-A 可信播放器**：M1-C + M1.5 全部通过。
- 无真机前，所有性能/硬解/HDR/投屏/SMB 吞吐项标“未验收”，不得以模拟器结果通过。
- 模拟器只做 1080p30 H.264 软解功能验证；H.265/4K/硬解/性能不具代表性。
- **ID 命名空间**：只有 `00-feature-inventory.md` 的 `K/P/G/S/A/L/N/C/V/X/T-数字` 是功能 ID；域文档内部锚点必须使用不冲突前缀（如 03 的 `R-01..R-07`、10 的“附录 A1..A7”）。CI 只按 `### (K|P|G|S|A|L|N|C|V|X|T)-\d{2}` 统计功能覆盖；域文档不得新增/遗漏功能 ID。

## 3. 研究域与文档

每个域一个文档，写入 `docs/research/`。域文档必须覆盖本域所有相关功能 ID，不得只写概览。

| 文档 | 范围 |
|---|---|
| `01-playback-engine.md` | 引擎 A/B/C、Router、源探测、状态机、错误恢复、缓冲/队列/线程、seek、切轨、SurfaceLease、DRM/HDR 路由 |
| `02-formats-codecs.md` | 容器/编码/像素格式/10bit/HDR10/HLG/HDR Vivid/DV、硬解/软解能力矩阵、AV1/VP9/VVC/AVS3、音频 codec、不支持矩阵 |
| `03-video-render-sync.md` | NativeWindow 零拷贝、NativeImage/GLES、帧调度、VSync/DisplaySoloist/VRR、AudioClock、A/V 同步、24p cadence、HDR 元数据/CSC/tone mapping |
| `04-audio.md` | OHAudio、音轨、AC3/EAC3/DTS/TrueHD、AudioVivid、倍速/Sonic、EQ/延迟/音量/夜间模式、EAC3 直通、音频焦点/中断、后台音频 |
| `05-subtitles.md` | SRT/VTT/ASS/SSA/SMI/SUB/PGS/VobSub/TTML、编码识别、双字幕、防重叠、样式、延迟、字体、libass、性能 |
| `06-player-ui-gestures.md` | 播放器布局、OSD、手势矩阵、触摸锁、单手、无障碍、错误态、加载态、播放列表 UI、TV/平板差异 |
| `07-media-library-files.md` | Picker、沙箱复制、URI 持久化、扫描、元数据、缩略图、海报墙、搜索/排序、收藏/历史、播放列表、M3U/PLS、隐私目录排除 |
| `08-network-sources.md` | HTTP/HLS/DASH、WebDAV、SMB、FTP/SFTP/NFS、DLNA/UPnP、RTSP/RTMP、认证、Range/seek、缓存、重连、URL/headers、代理安全 |
| `09-cast-background-pip.md` | AVSession、AVCastPicker/Controller、mediaUri、LAN 代理、DLNA 渲染器、后台连续任务、音频焦点、PiP、多窗口、跨设备 |
| `10-app-shell-adaptive.md` | Navigation、HdsTabs、断点/栅格、平板/折叠/2in1、多窗口、状态管理 V2、RDB/preferences/Asset Store、Open With/分享、深链 |
| `11-security-privacy.md` | 权限矩阵、凭据、日志、TLS、cleartext、代理 SSRF/路径穿越/Range、DLNA XXE/SSDP、FFmpeg/libsmb2 CVE、LGPL/SBOM |
| `12-build-native.md` | WSL2/Docker、OHOS toolchain、FFmpeg/libsmb2/libcurl 构建、ABI、SONAME、16KB 页、C++ STL、HAP 打包、签名、CI、版本 pin |
| `13-testing-accessibility-i18n.md` | 设备/片源矩阵、E/D/C 验收、自动化、性能基准、无障碍、i18n/RTL、合规检查、claims matrix |
| `90-motion-design-system.md` | 动效 token（时长/曲线/spring）、页面转场、OSD 显隐、迷你→全屏、手势 HUD、加载/错误、列表/卡片、触觉/音效、减少动效、性能预算 |
| `91-visual-effects.md` | HarmonyOS 6.0/6.1/7 设计语言、HDS、hdsEffect、HdsVisualComponent、hdsMaterial、uiMaterial、systemMaterial、沉浸光感、点光源/流光/材质/模糊、逐 API/设备降级 |
| `92-performance.md` | 性能预算、基准方法、Profiler/SmartPerf/hitrace、CPU/GPU/内存/功耗、启动/seek/丢帧/AV drift、E/D/C 证据 |
| `93-security-threat-model.md` | 代理/DLNA/投屏/凭据/日志/权限威胁模型、测试用例、残余风险 |
| `94-test-matrix.md` | 片源矩阵、设备矩阵、网络条件、稳定性 soak、回归、验收脚本 |

## 4. 每个功能条目的固定模板

```md
### <Feature ID> <功能名>

- **优先级 / 里程碑**: P0/P1/P2 · M1-C/M1.5/M2/M3
- **验收等级**: E（模拟器可验收）/ D（需真机）/ C（能力依赖）
- **用户行为**: 用户看到什么、怎么触发、状态如何变化（含状态机/边界）。
- **实现方案**: 用 Engine A/B/C、ArkTS/Kit、Native；为什么这样选；伪代码/调用顺序。
- **HarmonyOS API**: 精确 API/Kit/头文件、@since、权限、设备限制、错误码。
- **最佳实践**: 官方推荐/性能/生命周期/线程/内存/安全注意点。
- **最新特性**: HarmonyOS 6.0/6.1/7 相关新 API、HDS/UI Design Kit、特效；如何运行时门控与降级。
- **动效 / 视觉 / 触觉**: 时长、曲线、转场、层级、blur/光效、震动/音效；无 UI 的功能写 N/A。
- **失败 / 降级**: 错误态、重试、回退引擎/格式/分辨率、不支持提示。
- **性能预算**: 首帧/seek/CPU/GPU/内存/掉帧/功耗；测量方法。
- **测试与验收**: 具体用例、片源/设备/网络条件、通过阈值。
- **风险 / Spike**: 待验证项、依赖、许可证/专利/安全风险。
```

## 5. Review 门禁

每份域文档写完后必须经过：

1. **技术准确性**：逐 API 对照本机 SDK 26（`E:\Program Files\Huawei\DevEco Studio\sdk\default\openharmony\ets\api`、`native`、`hms`、`toolchains\lib\PermissionDefinitions.json`），检查 @since/权限/设备/错误码。
2. **完备性**：用 `docs/research/00-feature-inventory.md` 对照，缺一不可；每个 P0/P1 功能必须有实现方案和验收。
3. **动效/视觉**：每个交互是否有动效规格、时长/曲线/降级/性能预算；是否符合 HarmonyOS 设计语言。
4. **安全/合规**：代理/DLNA/凭据/LGPL/SBOM/权限；个人使用与未来上架的边界。
5. **产品**：对照 OPlayer/MX/VLC/nPlayer/Infuse/Kodi/PotPlayer 检查遗漏与优先级。
6. **红队**：随机抽 30 个功能，要求文档给出证据、API、验收方法；无法回答即打回。

Review 发现分 P0（阻断）/P1（必须修）/P2（优化）。P0/P1 清零后才进入实现。

## 6. 参考与证据

- 本机 SDK: `E:\Program Files\Huawei\DevEco Studio\sdk\default\openharmony`（API 26.0.0.105）与 `hms`。
- 关键 API 文件:
  - `ets/api/@ohos.multimedia.media.d.ts`
  - `ets/api/@ohos.multimedia.audio.d.ts`
  - `ets/api/@ohos.multimedia.avsession.d.ts`
  - `ets/api/@ohos.PiPWindow.d.ts`
  - `ets/api/@ohos.arkui.uiMaterial.d.ts`
  - `ets/api/@ohos.file.photoAccessHelper.d.ts`
  - `ets/api/@ohos.file.picker.d.ts`
  - `ets/api/@ohos.fileshare.d.ts`
  - `ets/api/@ohos.net.http.d.ts` / `@ohos.net.socket.d.ts` / `@ohos.net.networkSecurity.d.ts`
  - `ets/api/@ohos.resourceschedule.backgroundTaskManager.d.ts`
  - `ets/api/@ohos.deviceInfo.d.ts`
  - `native/sysroot/usr/include/multimedia/player_framework/*`
  - `native/sysroot/usr/include/native_window/external_window.h`
  - `native/sysroot/usr/include/native_image/native_image.h`
  - `native/sysroot/usr/include/ohaudio/*`
  - `hms/ets/api/@hms.hds.*.d.ets`
  - `hms/ets/kits/@kit.UIDesignKit.d.ts`
- 官方文档以华为开发者联盟/OpenHarmony docs 为准；社区文章只作补充并标注。
- 所有 API 结论必须写 @since、权限、设备限制；不确定的标“待验证”。

## 7. 产出与状态

- 先产出 `00-feature-inventory.md`（功能 ID 总表 + 域映射 + 优先级）。
- 再产出 13 个域文档 + 5 个横向专题。
- 已产出 `docs/ROADMAP.md`、`docs/ARCHITECTURE.md`、`docs/DECISIONS.md`、`docs/REVIEWS.md`；`docs/PERFORMANCE.md`、`docs/TESTING.md` 仍待 M0 骨架（不得留空链接）。
- `docs/ROADMAP.md` 是唯一进度源：每个功能一行，状态 `[ ]/[~]/[x]/[!]/[-]`，并记录进度日志。
- 任何实现变更必须同步更新对应功能状态与日志。
- **本轮状态（2026-11-10）**：Phase R 调研完成；独立审核已执行并写入 `docs/REVIEWS.md`；P0/P1 文档矛盾已回填；剩余 P0 为真机/供应链/法务证据（M0.5/M1.5/M2 门禁），不代表可进入实现。
