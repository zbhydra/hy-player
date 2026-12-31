# HyPlayer 架构与范围裁决记录（DECISIONS）

> 版本: v1.1
> 更新: 2026-11-10
> 状态: Phase R 收口；本文件是 ADR 的最终状态源。`ARCHITECTURE.md` 只引用 ADR-001..011、不再维护候选编号；`ROADMAP.md` §3.11、`docs/research/*` 的冲突表均以本文件为准。
> 口径: Accepted 表示“设计裁决已生效，可实现/可测试”；**不等于证据已通过**。真机/供应链/法务证据仍按 `docs/REVIEWS.md` 的 P0 台账关闭。
> 变更: 新增/修改 ADR 必须写日期、原因、影响 ID、需要同步的文档；删除 ADR 不允许，只能 Superseded。

---

## ADR-001 AVPlayer 默认 / 三引擎分层

- **状态**: Accepted（2026-11-10）
- **背景**: 单体 NativeEngine 成本高、DRM/HDR/PiP/投屏/后台系统能力只在 AVPlayer；但 AVPlayer 不覆盖 SMB/RTSP/传统容器。
- **决策**:
  - **Engine A = AVPlayer，默认且唯一 M1 引擎**；DRM/CENC、HDR Vivid、PiP、投屏、后台系统播控、HLS/DASH/HTTP-FLV 只走 A。
  - **Engine B = SystemNative（OH_AVSource/AVDemuxer + OHCodec）**，M2 只补 A 不支持或系统解码更合适的本地/HTTP 传统容器；逐设备探测，不承诺全容器。
  - **Engine C = NetworkNative（FFmpeg demux + 自定义 AVIO + OHCodec）**，M2 只承诺 SMB/自定义 AVIO；RTSP/RTMP 归 M3、不进入 M2 发布（ADR-006）；FTP/SFTP 为 M3。
  - **不做运行时无缝 handoff**；切引擎/切源 UI 明示短暂重启，保留进度。
  - Engine A 打不开的源才考虑 B/C；DRM/HDR Vivid/PiP/投屏禁止回退到 B/C。
- **影响**: K-01..K-17、N-01..N-14、C-04..C-12、X-11、12 章。ROADMAP M2 的引擎新增只含 B 与 C 的 SMB 子集（WebDAV/DLNA/投屏为 M2 功能，但不新增引擎）。
- **证据/门禁**: S-04 Engine B 容器矩阵；S-12 SMB；RTSP/RTMP 不进入 M2 发布；B ≤1.2×A、C ≤1.3×A 性能门禁。

## ADR-002 SurfaceLease / SurfacePool

- **状态**: Accepted（2026-11-10）
- **背景**: XComponent 销毁/重建、PiP pin、mini/full、投屏、预览、多窗口会导致 surfaceId 失效与旧帧。
- **决策**:
  - 单例只保留 **SurfacePool**，不保留单例 Surface；所有渲染者持 `SurfaceLease{id, role, surfaceId, epoch, refs, pinned, state}`。
  - `acquire/release` 幂等；`onSurfaceCreated/Changed/Destroyed` 使 epoch++；渲染前校验 `lease.epoch == currentEpoch`。
  - PiP 使用当前页 lease 并 pin；cast 不本地渲染；预览独立 lease；mini/full 共享根 SurfaceHost，不换 lease。
  - SurfaceLoss：先停推帧 → Flush/SetSurface → 清残帧 → 新 generation 首帧恢复；seek 用 generation 丢弃旧回调。
- **影响**: K-04/K-13/C-09/C-10/C-17/G-24/V-07；01/03/09/10/90。
- **证据/门禁**: 旋转 100 次、PiP 进出 100 次无泄漏；黑帧 ≤1 帧；折叠/多窗口真机 D 未验收。

## ADR-003 DRM / HDR Vivid 路由

- **状态**: Accepted（2026-11-10）
- **背景**: Native 引擎无系统 DRM/HDR Vivid 链路；设备能力差异大。
- **决策**:
  - DRM/CENC、HDR Vivid **强制 Engine A**；Engine B/C 明确拒绝，不做绕过/解密导出。
  - HDR10/HLG 由 A 识别、元数据与显示链路决定；DV/HDR10+ 仅选择性透传，不做全 Profile。
  - Native 仅 SDR；HDR 内容不得回退 B/C；投屏/PiP 的 DRM/HDR 先查远端/系统能力，不支持则明确提示。
  - 所有 HDR/DRM 能力必须运行时探测（`preferredHdr`/`hdrFormats`/`drm.getMediaKeySystems`），C 项带“取决于设备/片源/系统版本”。
- **影响**: K-17/K-22/K-23/K-24/K-34/C-05/C-09/X-12；01/02/03/09/11。
- **证据/门禁**: S-14 HDR 矩阵；DRM 安全样本真机；不得宣称“全 HDR/全 DV/Widevine/PlayReady”。

## ADR-004 投屏 mediaUri + LAN 代理；明文策略

- **状态**: Accepted（2026-11-10）
- **背景**: `AVMediaDescription.mediaUri` 必填；本地/鉴权源接收端无法直接访问；11/08/93 对 cleartext 配置存在互斥表述。
- **决策**:
  - 投屏统一 `mediaUri = http://<LAN-IP>:<port>/s/<token>/<assetId>/<sanitized-name>`；本地/鉴权/SMB/WebDAV 源必须经 LAN HTTP 代理，不投 `file://`/`smb://`/`rtsp://`。
  - 代理只 bind 当前 Wi-Fi/Ethernet 具体 IP，禁止 `0.0.0.0`/`::`；本地 AVPlayer 需要回环时另开仅 bind `127.0.0.1` 的独立 listener，不复用投屏监听。
  - token 128-bit、每次 cast 轮换、空闲 90s、**硬 TTL 2h**、结束即停；并发每 token 4/全局活动 4/socket 硬顶 16；CPU 5%/8%/12%；Range 单块 ≤8MB。
  - **明文策略**：唯一配置源为系统实际读取的 `app.json5 app.network.securityConfig`（若实测为 `network_config.json` 则以实测为准，只维护一份生成源）；默认 `cleartextTraffic=false`；`domainSettings` 不能按 LAN IP/动态 IP 放行时，依赖明文 LAN HTTP 的功能明确不可用，**不退回全局明文**。
- **影响**: X-07/X-08/C-05/C-12/L-18/N-01/N-07/N-09；08/09/11/93/ROADMAP。
- **证据/门禁**: SEC-045/046/050（API20/26 真机配置优先级与 IP 放行）；SEC-049（HLS/DASH 逐分片）；P0 未关闭前投屏/DLNA 不进入发布。

## ADR-005 Picker 媒体库 / 沙箱复制

- **状态**: Accepted（2026-11-10）
- **背景**: 不申请 `READ_IMAGEVIDEO`/`READ_AUDIO`；Picker URI 跨重启不保证；目录授权覆盖子文件待验证。
- **决策**:
  - 媒体只经系统 Picker（Document/Photo/Audio/PhotoPickerComponent）获取；不申请受限读权限。
  - Document URI 使用 `FILE_ACCESS_PERSIST` 仅用于“添加文件夹”；照片/音频选择后复制到应用沙箱作为持久库；大目录默认引用模式，不复制。
  - 扫描/索引只使用授权目录；隐私目录在查询层六出口统一过滤；不读取无关目录。
  - Picker 失败/授权失效：提示重新授权，不删除已入库元数据，不自动扩大权限。
- **影响**: L-01..L-04/L-07/L-14/X-01/X-05；07/11/13/ROADMAP。
- **证据/门禁**: L-02/L-07 各 30 分钟 Spike；目录授权覆盖子文件真机证据；沙箱复制中断 `.part` 清理。

## ADR-006 FFmpeg LGPL / 直连 OHCodec / 网络变体

- **状态**: Accepted（2026-11-10）
- **背景**: FFmpeg 只允许 LGPL；`--disable-network` 与 RTSP/RTMP 冲突；CVE-2026-107696（RTSP 重定向/重连无界）在 9.0.2 仍受影响；HAP 签名与 LGPL 重链接存在张力。
- **决策**:
  - 只构建 LGPL 配置（无 GPL/nonfree/GPL 库）；FFmpeg 只做 demux/AVIO/软解兜底；硬解直连 OHCodec，不把 OHCodec 注册进 FFmpeg。
  - **M2 只构建/发布 base（`--disable-network`）**；net 变体不构建、不发布；RTSP/RTMP 归 M3（能力探测，不进入 M2 发布）；M2 的引擎新增只含 Engine B + Engine C SMB。
  - **libsmb2 6.3 仅宣称修复 CVE-2025-57632，覆盖未验证**；SMB 保持禁用直到 G-E2 关闭（固定 tag/commit + SHA256 + 上游 diff/PoC + ASan/UBSan fuzz）；不得把 6.3 写成“已修复/已覆盖”。
  - 恢复 RTSP/RTMP 的前置：pin 版本修复 CVE-2026-107696 或自研协议层；重定向 ≤2 跳、超时/取消、URL 校验、ASan fuzz；单独 SBOM/CVE 评估；修改本 ADR。
  - LGPL 四件套：源码 tarball + SHA256、configure/CMake + `config.log`、对象文件/静态库、可复现构建脚本、NOTICE/COPYING、HAP 重打包/签名说明；法务书面结论前阻断发布。
- **影响**: K-16/K-37/K-38/K-40/N-13/N-14/X-11；08/11/12/93/ROADMAP。
- **证据/门禁**: CVE-2026-107696 复核（G-E3）；libsmb2 CVE-2025-57632 PoC/ASan fuzz（G-E2）；SMB 在 G-E2 关闭前禁用；LGPL 法务结论（G-E4）；net 变体 CI 阻断。

现行构建与接入进展见 [K-38 供应链与双 ABI 验证](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/K38-libsmb2-20261122.md) · [N-09 独立目标](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/N09-SMB-transport-20261122.md) · [G-E2 门禁](GATES.md)

## ADR-007 字幕 ArkTS + libass 分层

- **状态**: Accepted（2026-11-10）
- **背景**: AVPlayer 只承诺 SRT/VTT 外挂与 DASH WebVTT；复杂 ASS/PGS/VobSub 需要自有渲染；字幕 overlay 不进 PiP/投屏。
- **决策**:
  - **M1 默认 ArkTS 字幕引擎**：SRT/VTT/ASS basic/SSA/SMI/SUB best-effort，自有解析/样式/防重叠/双字幕/延迟；系统字幕路径只作兼容。
  - **M2 完整 ASS = libass + FreeType + HarfBuzz + FriBidi**（动态 `.so`、无 fontconfig、内置字体子集）；失败回退 basic。
  - **M2 PGS/VobSub = FFmpeg `sup`/`vobsub` demuxer + `pgssub`/`dvdsub` decoder**，已写入 K-37 allowlist；解码在 worker，PixelMap 叠加。
  - 字幕 overlay 不承诺进入 PiP/投屏/录屏；投屏字幕不上屏需 UI 明示。
  - 所有 XML 字幕/NFO 共用安全封装：字节级预扫描拒 DOCTYPE/ENTITY + `supportDoctype:false`。
- **影响**: S-01..S-14、K-37、L-17；05/07/12/13。
- **证据/门禁**: S-06 内封字幕 Spike；S-12/S-14 构建与样本回归；libass/PGS 性能 D；LGPL/字体许可证。

## ADR-008 M1-C / M1.5 / M1-A 边界与验收口径

- **状态**: Accepted（2026-11-10）
- **背景**: 原 ROADMAP 以“28 个 P0 组主路径 100% E”作为 M1-C 出口，但组 15/16/28 为 D/D/C；投屏/SMB/DLNA 被误写进 M1.5；mini 播放器 P1/M2 被 G-01/G-21 的 P0 行为依赖。
- **决策**:
  - **M1-C = 模拟器 E**：纯 E P0 组签 E；含 D/C 的组只签 E 状态机/错误路径，D/C 标 `NOT_ACCEPTED`。**不得使用“28/28 E”或“28 组主路径 100%”作为出口**。
  - **M1.5 = 真机 D/C**：硬解/4K60/HDR/帧率/功耗/PiP/后台/音频路由/多窗口/折叠/2in1；K-18/K-19/K-20/N-03/A-05 逐设备/容器/编码矩阵；**投屏/SMB/WebDAV/DLNA 不在 M1.5**。
  - **M1-A = M1-C + M1.5 全部通过**；所有 P0 D 项 PASS，C 项探测+降级；任一 D/C 未验收不得称“可信播放器”。
  - **M2 引擎范围**：引擎新增只含 Engine B + Engine C SMB/自定义 AVIO；WebDAV/DLNA/投屏为 M2 功能但 RTSP/RTMP/FTP/SFTP 不进 M2（M3）；FFmpeg net 变体不构建。
  - **mini 播放器**：G-24（P1/M2/M1.1）为 mini 宿主；G-01/G-21 的 M1-C 验收只覆盖全屏返回语义，mini 行为下沉 M1.1/M2。
  - **D/C 子能力**：主等级 E 的行必须在备注写“D 子能力未验收”；M1-A 签收脚本读取域文档等级，不只查 ROADMAP。
  - **N-11 FTP/SFTP** 降 P2/M3；**N-13 RTSP** 归 M3（ADR-006 门禁，不进入 M2 发布）；ROADMAP M2=69（统计含 N-13；实际交付 68）、M3=22（不含 N-13），总数仍 215；**N-12 NFS** 降 P2/M3（实验，不承诺），计入 M3=22。
- **影响**: ROADMAP §3.1/§3.5/§3.6/§3.7、94 §12、00 §0.2、README §2.4、G-01/G-21/G-24。
- **证据/门禁**: 设备/工具台账 owner/日期；28 组边界产品签字；M1-A 签收脚本；D/C 证据包。

## ADR-009 个人使用边界 / 未来上架

- **状态**: Accepted（2026-11-10）
- **背景**: 产品定位个人使用/内部测试，暂不上架；但安全/许可证/隐私义务不因“个人使用”消失。
- **决策**:
  - 当前只做本地/调试分发；真机安装依赖 AGC debug/release profile；无账号/UDID 只能 unsigned 或 OpenHarmony 调试证书，不保证 HarmonyOS 真机安装。
  - 不申请受限媒体权限；不做 DRM/防盗链绕过；不做 GPL/nonfree FFmpeg；不做 8K/3D/DV 全 Profile。
  - 安全不变量（代理绑定/token/路径/XXE/凭据/日志）照常执行；个人使用只降低商店审核压力，不降低安全要求。
  - 未来上架必须重做：隐私政策/权限/第三方 SDK 披露/许可证（含 LGPL 重链接）/渗透与安全 review/资质与专利。
- **影响**: 全部文档；11 §0/§9、93 §8、12 K-40、T-10。
- **证据/门禁**: 上架前增量清单；法务/隐私/渗透结论；不得在 UI/README/商店写“个人使用所以安全/合规豁免”。

## ADR-010 TV 独立 M3

- **状态**: Accepted（2026-11-10）
- **背景**: TV 的焦点/遥控/overscan/性能/HDS 设备差异大；TV 不在 M1/M2 承诺。
- **决策**:
  - TV 独立 M3；不承诺 PiP/HdsTabs/HdsVisualComponent/hdsMaterial/uiMaterial。
  - TV 只用标准 ArkUI + 焦点环；`hdsEffect` 仅在显式 flag、非播放页、低端降级允许时评估，默认关。
  - TV 不进入 M1/M2 的 deviceTypes；不因 SDK 元数据含 TV 就启用 HDS。
  - TV 的 D-pad/焦点/10-foot/性能必须 TV 真机验收，不用模拟器/手机替代。
- **影响**: G-25、V-10、10/91、00/ROADMAP M3。
- **证据/门禁**: TV 真机焦点/overscan/性能；`hdsEffect` flag 默认关；无 M1/M2 回归。

## ADR-011 媒体库 schema 统一（media_item / playback_progress / subtitle_pref）

- **状态**: Accepted（2026-11-10）
- **背景**: 07 §0.4 用 `media_item(id,file_id,source_uri)` + `history(file_id PK)` + `subtitle_pref(source_key)`；10 G-26/附录 A4 用 `media_item(uri UNIQUE,fingerprint)` + `playback_progress(media_id PK)` + `subtitle_pref(fingerprint)`；ARCH §10.2 同时出现两套命名。不裁决会导致双写、迁移分裂与跨模块查询不一致。
- **决策**:
  - **身份**：统一 `media_item(id INTEGER PK, file_id TEXT UNIQUE, source_uri TEXT, ...)`。`file_id` 是稳定身份：本地文件 = `SHA-256(相对路径 + size + mtime)`；离线/网络源 = 规范化 `source_key` 的 `SHA-256`。`source_uri` 是最后已知 URI（可变，不作为唯一键）；10 的 `uri` 映射到 `source_uri`，`fingerprint` 映射到 `file_id`。
  - **进度**：唯一进度表为 `playback_progress(media_id PK, position_ms, duration_ms, completed, updated_at, play_count)`；07 的 `history` 只作为兼容视图（`history` = `playback_progress` JOIN `media_item`），**禁止双写**。
  - **字幕偏好**：`subtitle_pref(source_key PK, primary_ref, secondary_ref, offset_ms, ...)`；`source_key` 本地为 `file_id`，网络源为去 token 的 `scheme://host/path`；10 的 `subtitle_pref(fingerprint)` 映射到 `source_key`。
  - **其余表**以 07 §0.4 为完整基线（`scan_root`/`scan_entry`/`favorite`/`collection`/`collection_item`/`playlist`/`playlist_item`/`download`/`trakt_map`/`thumb_meta` 等）；ARCH §10.2 只列跨模块核心表；10 附录 A4 必须引用本 ADR，不再维护第二套列名。
  - **迁移**：首版实现只建 canonical 表；如已有 07/10 原型库，按 `file_id`/`source_key` 一次性迁移，不新建 `history` 表；备份/恢复（L-20）按 canonical schema 导出。
- **影响**: 07 §0.4/L-08/L-10、10 G-26/G-26-C/附录 A4、ARCH §10.2、L-20。
- **证据/门禁**: schema 单测（同一文件不同 URI 归并、网络源去 token）、1 万条分页 p95 ≤50ms（92）、迁移 backup/restore；D 未验收前不得标通过。

---

## 交叉裁决索引（与 ADR 配套）

| 冲突 | 裁决 | ADR |
|---|---|---|
| 投屏 token TTL 上限 | 2h（硬上限）；空闲 90s | ADR-004 |
| 投屏代理路径前缀 | `/s/<token>/<assetId>/<sanitized-name>` | ADR-004 |
| cleartext 默认 false vs 全局明文 | 默认 false；LAN IP 不能放行则功能不可用 | ADR-004 |
| SMB 上游 libcurl vs libsmb2 | 只用 libsmb2；libcurl 只 HTTP/WebDAV | ADR-001/004/006 |
| FFmpeg net 变体 | M2 不构建；RTSP/RTMP 归 M3、不进入 M2 发布 | ADR-006 |
| libsmb2 版本号是否等于 CVE-2025-57632 覆盖 | 当前 pin 已核对上游修复，覆盖回归仍待验。SMB 禁用直到 G-E2。[K-38 构建配置](research/12-build-native.md#k-38-libsmb2--libcurl-构建与-pin) | ADR-006/G-E2 |
| 媒体库 schema：`history` vs `playback_progress`、`file_id` vs `uri/fingerprint` | 统一 `media_item(id,file_id,source_uri)` + `playback_progress(media_id)` + `subtitle_pref(source_key)`；`history` 仅兼容视图 | ADR-011 |
| 字幕 PGS/libass 构建 | 写入 K-37 allowlist + 12 pin/SBOM | ADR-007 |
| M1-C “28/28 E” | 分 E/D/C；D/C 归 M1.5/M1-A | ADR-008 |
| mini 播放器 P0 依赖 | M1-C 只全屏；mini 下沉 M1.1/M2 | ADR-008 |
| N-11 FTP/SFTP | P2/M3；M2 不承诺 | ADR-008 |
| 文件夹视图缺失 | OUT-09；不新增 ID | ADR-008 |
| 触觉 VIBRATE | 声明；用户可关 | 11 X-01 |
| 弹簧 0.85 vs 0.86 | 统一 0.86；spring 无 duration | 90/91/92 |

## 变更记录

| 日期 | 版本 | 变更 |
|---|---|---|
| 2026-11-10 | v1.0 | 初版：ADR-001..010；交叉裁决索引；与 REVIEWS/ROADMAP 对齐 |
| 2026-11-10 | v1.1 | 按 REVIEWS_REDTEAM_v1 修订：新增 ADR-011 统一媒体库 schema；ADR-001/006/008 统一“M2 只 Engine B + Engine C SMB；RTSP/RTMP/FTP/SFTP M3；net 变体不构建”；ADR-006 明确 libsmb2 6.3 仅宣称修复 CVE-2025-57632、覆盖未验证、SMB 禁用直到 G-E2；最终 M2=69（统计含 N-13；实际交付 68）/M3=22；ADR 编号由 ARCH 统一引用；N-12 NFS 降 P2/M3（实验，不承诺），计入 M3=22 |
