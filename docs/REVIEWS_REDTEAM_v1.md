# Phase R 红队复核 v1（未通过）

> 日期: 2026-11-10
> 结论: **FAIL** — p0Count=11, p1Count=20。
> 说明: G-E*/G-T* 证据门禁见 `docs/GATES.md`；本文件只列文档级矛盾与必须同步的口径。修复后由新的红队复核判定 `PASS_WITH_GATES`。
> 修订说明（2026-11-10）: 本文件保留 v1 红队发现；文中引用的旧计数/版本号已按终稿口径标注（如“6.3 及以上”“M2 统计（当时 70 项）”），相关文档修复状态见 `docs/REVIEWS.md`。

## P0 文档矛盾（必须修）

### P0-N1 M1.5/M2 范围回归
- `docs/research/01-playback-engine.md` §1.3/§2 仍写“M1.5 含 SMB 代理吞吐验收”“M2 C 打开 SMB/RTSP”。
- `docs/ARCHITECTURE.md` §1.1/§2.4/§2.8/§5.1 仍把 RTSP 列为 M2；行 237/365/460/691/695 等仍写 SMB/RTSP M2。
- `docs/research/92-performance.md` P-10 写“SMB/投屏代理吞吐 M2/M1.5”。
- 冲突目标：ADR-006（RTSP/RTMP 默认 M3，net 变体不构建）、ADR-008（投屏/SMB/WebDAV/DLNA 不在 M1.5；M2 只 SMB；M1.5 只硬解/HDR/PiP/后台/多窗口/音频路由）。
- 修复：所有文档统一为：M1.5 不含 SMB/WebDAV/DLNA/投屏；M2 只 Engine B + Engine C SMB；RTSP/RTMP/FTP/SFTP M3；Engine C 的 RTSP 不进入 M2 发布。

### P0-N2 libsmb2 CVE 绝对化
- `docs/ARCHITECTURE.md:703/729` 写“CVE-2025-57632 必须在 6.3 及以上修复”“6.3 及以上（CVE-2025-57632 修复）”。
- `docs/research/11-security-privacy.md:17` 写“libsmb2 必须 ≥6.3（修复 CVE）”。
- 与 11 X-10、12、93、REVIEWS P0-04 的“宣称修复、覆盖未验证、SMB 禁用”矛盾。
- 修复：统一为“6.3 宣称修复 CVE-2025-57632，覆盖未验证；SMB 保持禁用直到 G-E2 关闭；固定 tag/commit + SHA256 + 上游 diff/PoC + ASan fuzz”。不得写“6.3 及以上即修复”。

## P1 文档/口径问题（必须修）

- **N1 ARCH 未同步 DECISIONS/REVIEWS**：§0.1 仍写 DECISIONS/REVIEWS 待写、ROADMAP v0.1；§13 仍写 DECISIONS 尚未产出；ARCH 内部 ADR-006=AudioClock vs DECISIONS ADR-006=FFmpeg；ARCH ADR-012=FFmpeg base vs DECISIONS 无此编号；§16.1 R-01 仍写“未裁决”而 ADR-006 已 Accepted。
- **N2 投屏代理契约**：ARCH:1444 仍用 `/p/<token>/<assetId>`，统一为 `/s/<token>/<assetId>/<sanitized-name>`；ARCH:728 把 `http://127.0.0.1:<port>` 称“LAN 代理”，应拆“投屏 LAN listener 绑具体 LAN IP”与“本地回环 listener 仅 127.0.0.1”。
- **N3 Surface 所有权**：ROADMAP K-04 与 00-inventory K-04 备注写“mini/fullscreen/PiP/cast/预览各自 lease”，与 ADR-002、ARCH §6.1/6.4、10 G-24 的“mini/full 同一根 XComponent/同一 lease；cast 不本地渲染；PiP 用当前页 lease pin；仅 preview 独立 lease”冲突。
- **N4 媒体库 schema**：07 §0.4 用 `media_item(id,file_id,source_uri)+history(file_id PK)+subtitle_pref(source_key)`；10 G-26/附录 A4 用 `media_item(uri UNIQUE,fingerprint)+playback_progress(media_id PK)+subtitle_pref(fingerprint)`；ARCH:1523 要求在 DECISIONS 统一但无 ADR。新增 DECISIONS ADR-011 统一 schema，07/10/ARCH 引用。
- **N5 性能阈值冲突**：ROADMAP §1.3 8h soak 100 切轨 ≥99.5%，而 PB-SOAK-03/92 §13 为 ≥99%；ARCH §1.2 又写 100 切轨 ≥99%；06:751 本地首帧 ≤1s 超过 PB-OPEN-01 fail 800ms；08:125 LAN 首帧 ≤1.5s、seek ≤800ms 与 PB-OPEN-02 T800/G1200/F2000、PB-SEEK-03 T400/G800/F1500 不一致；10:410 播放态 UI GPU <3ms 与 91/ARCH ≤1ms 不一致；92 §6.8 N-01..N-04 的 1.5/2.0/2.5/1.5s 高于 §3.3 PB 目标。统一引用 92 §3.3/§5/§6 + 90 动效 token，不另立数值。
- **N6 统计/里程碑计数**：ROADMAP §4.21/§9.1 与 00-inventory 写 E133/D54/C28，逐行实际 E132/D53/C30（N-03 为 C）；ROADMAP §3.9 标题“范围（21 项）”实际列 22 个 ID（含 N-13），N-13 已计入 M2 统计（当时 70 项），造成 M2/M3 重复计数；§3.8 M2.1 注称 RTSP/RTMP/FTP/SFTP 不在 M2，但 M2 统计仍含 N-13。
- **N7 API 版本事实**：10 G-21 写 HdsTabsMiniBar @23，91 §0/§V-10 与 ARCH §11.3 写类型 @24/设备 @26（SDK 元数据：接口/多数字段 @23，barLayoutMode @24/设备 26）；07 L-18 同节写 TLSSocketServer @10 与 @12（SDK 为 @10）；04 A-13 写 API20 单连续任务“SDK 注释未完整说明，待验证”，09 C-08/ARCH §7.8 却当既定事实。
- **N8 REVIEWS 台账/门禁自相矛盾**：§0 写“P0 证据未关闭 8/8”，§4.1 实际列 P0-E1..E9 共 9 项；§5 每份文档 P1=0，但 §3/§4.2 仍列 10 项 P1 且本轮复核发现多项 P1；README/ROADMAP 要求六类独立 review，REVIEWS 只记录五类（产品+红队合并），ROADMAP SELF-R-03 声称已统一六类但未落实。
- **N9 未经验证的绝对化表述**：README:48/01:576 写“FFmpeg --disable-network，网络统一走 libcurl”，与 ADR-001/006（SMB 走 libsmb2/自定义 AVIO；RTSP 不构建）矛盾；93:303 写并发“全局活动 4（已验证）”但无证据引用。
- **N10 动效 token 未统一**：07 L-10 写“180ms spring(springMotion(0.3,0.6))”，05:453/06:139 写“120ms spring”，07:342/360 写“200ms/250ms springMotion”，均未登记在 90 §1.6；90 §0.5 明确 spring 不写 duration、域文档不得自造曲线。
- **T1..T10**：HLS/DASH 分片校验、libass/PGS 供应链、28 组产品裁决、设备 owner/日期、性能数值回填、94 用例 CI、hero settle、VIBRATE 对账、代理常量 CI——见 `docs/GATES.md`；文档不得写“已完成/已验证”。

## P2 顺手修
- 94 §14.1 用例计数统一；93 §4.1.2/F-02 的 `/p/` 与“待修”清理；ARCH:909 的 4h 表述清理；ROADMAP:31/ARCH:25/27/1853 的 DECISIONS/REVIEWS“待创建/待写”清理；92 §15.1 P-08 的“90/91 未产出”清理；ARCH:181 4K 内存标 GPU/PB-MEM-04；REVIEWS P0-01 交叉引用修正。

## 复核口径
- **文档级 P0/P1 必须为 0**。
- G-E*/G-T* 证据门禁可以 OPEN，但必须在 `docs/GATES.md` 登记且相关功能禁用/未验收；不得在任何文档写“已关闭/已修复/已验证”。
- 最终 verdict 期望: `PASS_WITH_GATES`（documentP0=0, documentP1=0, evidenceGatesOpen>0）。
