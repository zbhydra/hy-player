# HyPlayer / 鸿影播放器 ROADMAP

> 版本 v1.23（WebDAV、播放器、TMDB、Native 与证据检查）
> 更新: 2026-11-23
> 16:31 组合包通过鉴权 WebDAV 的模拟器 E 子范围测试。17:05 组合包通过快捷键、拖动预览和文件截图复验。TMDB 已安装，在线联调待补。libsmb2 双 ABI 验证和证据检查均已运行，相关门禁保持 OPEN。[N-07 验证](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/N07-webdav-seekable-20261122.md) · [L-17 TMDB 验证](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/M2-tmdb.md) · [K-38 ABI 验证](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/K38-libsmb2-20261122.md) · [T-15 核验](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/T15-evidence-check-20261122.md) · [G-20、P-13、P-14 复验](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/G20-player-regression-20261122.md)
> 14:51 集成复核结论为 **PASS_WITH_NOTES**，四组分域与跨模块复核均未发现新增 P0/P1。14:51 构建的签名包通过模拟器覆盖安装、设置页联网状态、网络深链和 M3U 逐项导入验证。功能行以各自证据范围为准。[2026-11-22 集成记录](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/M2-integrated-audit-20261122.md)
> 既往验收摘要 **M1-C P0 功能面 E 完成（模拟器，PASS_WITH_NOTES，含 P1/D 残余）；M1Cv2 文案事实修复与可见 P1 修复均独立复核 PASS_WITH_NOTES，M1Cv2 收口（E）；残余 P1：播放器子面板英文 locale 仍中文、network 动态文案中文、测试片源入口、30ms 滚动复位、容器回退顺序；M1.5 真机性能/2in1 待验收；M2 F8 网络来源 E 完成；M2.2a L-16 海报墙/V-08 动效 E 级 PASS_WITH_NOTES（独立复核无阻塞，`[~]`，11 图，HAP `2b901dda…`）；M2.2b L-17 本地 NFO/手动封面 E 级 PASS_WITH_NOTES（独立复核无 P0，P1 选中栏回归/证据链已修并重拍，16 图，HAP `333f992c…`），TMDB 单条电影匹配已通过构建与本地回归，设备验收待完成。[TMDB 证据](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/M2-tmdb.md)；M2.2c L-19 下载/离线 **E 级 PASS_WITH_NOTES（独立完整复核通过，`[~]`，残余 P1/P2）**：v14 5c4ca6cc 14 图；per-id 串行化/失败门禁/回滚；cap/暂停继续/404/校验/删除/离线通过；断点续传与后台/杀进程/1GB/切网 D 未验收。M2.2c L-20 备份/恢复 **E 级 PASS_WITH_NOTES（独立复核 3 轮，最终无 P0/P1，`[~]`）**：HAP `b9db68ba…`，47 图；导出/恢复/隐私过滤/播放列表条目/覆盖与设置/损坏/高版本/空/超限通过；残余 P2 与回滚设备故障注入缺口；D/C 不签收**。M2.2c L-18 Wi-Fi 传输 **E 实现完成（独立复核 4 轮 PASS_WITH_NOTES，无 P0/P1；`[~]`），D 未验收（HAP `3ca41678…`，3 图）**。M2.2c L-13 M3U/PLS **E 子范围 PASS_WITH_NOTES（`[~]`）**。已验证 M3U 逐项勾选、外部 FILE 授权复制和公开 HTTPS 持久化及播放。FOLDER、相对目录、当前包 PLS 和远程子请求待验。X-13/X-14 安全 **E 子范围 PASS_WITH_NOTES（`[~]`）**；代理/DLNA/投屏/凭据/供应链未复核，D/门禁 OPEN，整项不关闭（HAP `53237b9d…`）。L-06 缩略图 **E 子范围 PASS_WITH_NOTES（`[~]`）**。`7a8a3f6d` 补验系统导入、视频封面、重新生成、海报回显和 MP3 内嵌封面。大库、存储压力和 HDR 待验。P-15 书签在 `b28ab668` 通过 `TC-P15-001` 模拟器 E 复验（`[~]`）。[P-15 正式复验](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/M2-bookmarks.md#6-2026-11-23-tc-p15-001-主包正式复验) S-13 TTML **E 子范围 PASS_WITH_NOTES（`[~]`）**：文本子集/DTD 拒绝；样式/区域/完整 XML 未实现（HAP `76ecfb14…`）。L-10 收藏/合集 **E 子范围 PASS_WITH_NOTES（独立复核 8 轮，最终无 P0/P1；`[~]`）**：收藏导出 M3U8/PLS；合集多归属/创建/重命名/删除/加入/移出/上下移/导出；`library.json` v4 事务写与 `.bak` 恢复；隐私过滤/普通空态；HAP `04eef32d…`，23 图；设备实测创建/重命名/删除/加入/移出/排序/导出/重启/null 主文件回退。P2：后台元数据提交绕过恢复互斥。不做合集导入/标签、备份不含合集、1000/10k/故障注入未验收。P-12 跳过片头/片尾保持 `[~]`。普通包 `b28ab668` 通过 `TC-P12-001` 模拟器 E 复验，覆盖本地标记冷启保留、片头片尾撤销及顺序列表超时续播。[P-12 正式复验](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/M2-skip.md#2026-11-23-tc-p12-001-主包正式复验) P-13 拖动预览 **本地 E 子范围通过（`[~]`）**。`5fd4ea98` 已验拖动中显示缩略图与松手定位，网络和真机性能待验。P-14 截图/截帧 **文件保存 E 子范围通过（`[~]`）**。同包已验通过系统选择器保存 PNG，相册、DRM、HDR 和旋转待验。F1-F7 集成 final HAP `7e047247…`（59 图）；M1Cv2 集成/文案修复 HAP `433fdb8f…`（6 张 fix 图）；F8/F10a/F11/F12 E 证据为各自独立构建；28 组 E 覆盖/残余项见 §5.1；文档级 P0/P1=0。G-T3 外挂样本回归与 G-T9 权限对账已关闭。功能行状态仍按 E/D/C 证据更新，未关闭门禁对应功能保持关闭或标为未验收。[证据门禁](GATES.md)
> 交接: 后继先读 `docs/HANDOFF.md`（环境/设备/构建签名/证据协议/门禁/已知坑/下一任务）。
> 唯一进度源: 本文。功能状态、里程碑、证据状态、风险处置以本文为准；`docs/research/00-feature-inventory.md` 只维护功能定义，不维护进度；域文档只维护实现说明，不维护进度。
> 依据: `docs/research/README.md` v0.5、`docs/research/00-feature-inventory.md` v1.2、`01-playback-engine.md` 至 `13-testing-accessibility-i18n.md`、`90-motion-design-system.md` 至 `94-test-matrix.md`、`docs/ARCHITECTURE.md` v1.1、`docs/DECISIONS.md` v1.1（ADR-001..011 Accepted）、`docs/REVIEWS.md` v1.2、`docs/GATES.md` v1.0、`docs/REVIEWS_REDTEAM_v1.md`。
> 口径: 初始所有功能状态一律 `[ ]`；所有 D/C 项在真机/能力证据补齐前一律“未验收”；模拟器只做 1080p30 H.264 软解范围内的功能、状态机、错误路径、UI/无障碍/i18n 验收，不外推硬解/4K/HDR/功耗/吞吐/投屏/后台。

---

## 0. 读法与硬规则

### 0.1 状态图例

| 标记 | 含义 | 使用规则 |
|---|---|---|
| `[ ]` | 未开始 | 初始状态；尚未实现或尚未开始验收 |
| `[~]` | 进行中 | 已排期并有负责人；必须写开始日期与当前子步骤 |
| `[x]` | 完成/验收通过 | 必须有 E/D/C 证据、构建号、设备/片源/日期；D/C 项无真机/能力证据不得标 `[x]` |
| `[!]` | 阻塞 | 有 P0 依赖、P0 缺陷、许可/设备/API 阻断；必须写阻塞原因与解除条件 |
| `[-]` | 不做/取消 | 仅用于 Out 清单或经产品书面裁决的延期；不得把 P0 改为 `[-]` 逃避验收 |

### 0.2 本文的硬规则

1. **不夸大**：禁止“全格式/全特效/性能极致/秒开/零卡顿/全设备硬解/比某播放器强”等绝对化承诺；一律用能力矩阵 + E/D/C + 证据。本文只在“禁止表述”清单中引用这些词，不把它们作为能力承诺。
2. **无真机不签收**：硬解、4K60、HDR、HDR Vivid、DV/HDR10+、PiP、投屏、后台、音频路由、SMB/WebDAV/DLNA 吞吐、功耗、多窗口、折叠、触控、读屏全部为 D/C；无真机/外设/网络/片源时只能写“未验收”或 `BLOCKED`，不得用模拟器结果替代。
3. **C 项先探测**：解码器、HDR、DRM、协议、API 级别、设备形态、权限、第三方库均先做能力探测；探测不到就隐藏/置灰/降级，不得写“保证支持”。
4. **API 20 门控**：`compatibleSdkVersion 20`、`targetSdkVersion 26`；@21/@23/@26 API 与解码器 MIME 必须运行时门控（`deviceInfo.sdkApiVersion`/`OH_GetSdkApiVersion()`），禁止静态 import 高版本模块后直接调用。
5. **性能数值唯一源**：`92-performance.md` §3.3/§5/§6/§13 是性能预算唯一数值源；本文 §1.3/§6 只摘录里程碑门禁，冲突时以 92 的三级表为准。
6. **变更同步**：任何功能增删、优先级/里程碑/等级变更、证据状态变更，必须同一天更新本文的功能行、统计、进度日志；涉及范围裁决的同步更新 `docs/DECISIONS.md`（ADR Accepted）。
7. **研究未 review 不实现**：Phase R 的独立 review 文档级 P0/P1=0 前，不进入 M0 业务代码实现；证据门禁按 `GATES.md` 登记 OPEN；M0 只允许环境/骨架/构建/测试设施，不允许用户可见功能。

---

## 1. 产品定位、分发边界与不夸大原则

### 1.1 产品定位

- 产品暂定名: **HyPlayer / 鸿影播放器**。
- 形态: HarmonyOS 本地 + 网络媒体播放器；phone（含折叠屏，按 phone + 响应式布局）、tablet、2in1 为承诺设备；TV 独立 M3，不承诺 PiP/HdsTabs/HdsVisualComponent/hdsMaterial。
- 系统基线: HarmonyOS 6.0（`compatibleSdkVersion 20`），`targetSdkVersion 26`；本机编译 SDK 26.0.0.105；DevEco Studio 26.0.0.865。
- 引擎基线: **Engine A（AVPlayer）默认**；Engine B（AVDemuxer + OHCodec）只补 A 不支持或系统解码更合适的本地/HTTP 传统容器；Engine C（FFmpeg demux + 自定义 AVIO + OHCodec）负责 SMB（M2）以及 RTSP/RTMP（M3）等系统不支持的协议。**不做单体 NativeEngine**。
- 能力边界: AVPlayer 官方容器/协议优先；B/C 只在 M2/M3 进入用户可见路由；DASH 点播为能力依赖，DASH 直播不支持；AV1/VP9/VVC 解封装与设备解码器逐设备探测；HDR Vivid/DRM/投屏/PiP 只走 A；Native 引擎不承诺 DRM/HDR Vivid/PiP/投屏。
- 体验边界: 不做 v1 运行时无缝引擎 handoff；切引擎/切源时 UI 明示短暂重启；不承诺 M1 无缝切集/gapless；不承诺 A-B 原生循环语义，必须留 seek 兜底。

### 1.2 分发边界

- **个人使用 / 内部测试**，暂不上架华为应用市场；未来上架必须重新做资质、专利、隐私、许可、渗透/安全评审。
- HAP 本地/调试分发；HarmonyOS 真机安装需要 AGC 签发的 debug/release profile；无华为账号/无真机 UDID 时只能产出 unsigned HAP 或 OpenHarmony 调试证书，不能保证真机安装。
- 不申请 `READ_IMAGEVIDEO` / `READ_AUDIO` 等受限权限；媒体文件只经系统 Picker 获取，照片/音频选择后复制到应用沙箱作为持久库。
- 不做 DRM/防盗链绕过；不做 GPL/nonfree FFmpeg 配置；不做跨平台同步/账号后端（OUT-06）；不做 8K（OUT-07）；不做全 Dolby Vision Profile（OUT-08）；不做 3D/文档预览/PVR/AI 超分/madVR（OUT-01..05）。
- “个人使用”不是安全豁免：同网段未授权访问、凭据泄露、任意文件读、解析器 DoS、DRM/隐私内容外泄仍按安全不变量处理；上架/商用必须重做威胁模型与许可证评审。

### 1.3 性能目标

- 总原则: **性能优先，但只认端到端证据**；所有性能数字先写目标/护栏/失败三级，真机标定后回写 92，不用“性能极致”做宣传。
- 关键目标（完整表见 §6 与 `92-performance.md` §3.3/§5/§13；逐项预算 ID 见 §6，冲突以 92 为准）:
  - 本地 1080p30 打开→首帧: T 300ms / G 500ms / F 800ms；HTTP 1080p LAN: 800/1200/2000ms；HLS VOD: 1.5/2.5/3.5s；4K60 HEVC 本地: 500/800/1500ms（PB-OPEN-01/02/03/06；92 §3.3）。
  - 本地 seek 关键帧: 120/200/350ms；精确 seek: 250/350/600ms；网络 LAN seek: 400/800/1500ms（PB-SEEK-01/02/03；92 §3.3）。
  - A/V drift: p95 ≤40ms；p99 ≤80ms；max >200ms 判失败；2h 首尾差 ≤20/40/80ms（PB-AV-01/02；92 §3.3）。
  - 1080p30 硬解应用 CPU: 15%/25%/35%；软解: 45%/60%/75%；PSS: 180/250/350MB；整机功耗: 2.5/3.0/4.0W（PB-DEC-01/02、PB-MEM-01、PB-PWR-01；92 §3.3）。
  - 8h soak: 0 崩溃/冻屏/ANR；PSS 增长 ≤10% 且 ≤50MB；fd/线程不增长；1000 seek 成功率 ≥99.5%（PB-SOAK-02）；100 切轨（soak）成功率 ≥99%（PB-SOAK-03；92 §13）。
- **M1-C 只验 E（埋点/状态机/相对回归），M1.5 才验 D；M1-A 要求 P0 的 D 项有 PASS 证据，未验收不得计入 M1-A。**

### 1.4 能力矩阵摘要（不夸大口径）

| 能力 | M1 承诺 | 条件/边界 | 明确不承诺 |
|---|---|---|---|
| 本地容器 | MP4/MKV/TS 常见 H.264/H.265 + 常见音频 | AVPlayer 官方表；HEVC 逐设备/容器探测；MOV/M4V/3GP 待验证 | “全格式”；不承诺 A 在 M1 播放 AVI/WMV/RMVB/FLV/ASF/VOB |
| 视频编码 | H.264 主线；H.265/HEVC 设备支持时 | 硬解由系统决定；AV1/VP9/VVC 解封装与解码器逐设备探测；4K60 仅在 M1.5 通过设备 | “全设备硬解”；“4K60 全支持”；“AV1/VP9/VVC 全支持” |
| 音频编码 | AAC/MP3/FLAC 等常见；AC3/EAC3/DTS/TrueHD 设备支持时 | AC3/EAC3 @22、DTS/TrueHD @23；API20 设备可能无；EAC3 直通实验 | “全音频格式”；“所有设备 AC3/DTS”；“AudioVivid 全设备” |
| HDR | HDR10/HLG 设备支持时；HDR Vivid 仅 A + 设备链路 | `HdrType` 只有 NONE/VIVID；HDR10/HLG 无官方内容枚举；DV/HDR10+ 只做选择性透传 | “全 HDR”；“全 Dolby Vision Profile”；“HDR10+ 支持” |
| 4K60 | 仅在 M1.5 基准通过的设备/片源 | 硬解 + A；软解 4K60 不承诺；掉帧/功耗/热逐设备标定 | “低端机 4K60”；“4K60 软解”；“所有设备 4K60” |
| 协议 | HTTP/HTTPS、HLS、DASH 点播（C）、HTTP-FLV（M2） | DASH 直播不支持；HLS headers 不透传子请求待验证；AVPlayer 无 CA/DNS/代理/超时配置 | “全协议”；“DASH 直播”；“任意 TLS/代理源直连” |
| Native 引擎 | B/C 只补 A 不支持的容器/协议 | B 容器覆盖逐设备探测；C 仅 SMB/自定义 AVIO（RTSP/RTMP 默认 M3，ADR-006）；B/C 仅 SDR | “Native 更快”；“Native 全格式”；“Native DRM/HDR Vivid” |
| 投屏/PiP/后台 | P0 的 AVSession/通知/锁屏/耳机/焦点、PiP、后台音频 | 投屏媒体选择器/代理为 M2；本地/鉴权源必须 LAN 代理；PiP 仅 phone/tablet/2in1；TV 不支持 | “所有设备投屏/PiP”；“投屏带字幕”；“后台所有设备一致” |
| 视觉特效 | 主题/动效分级/播放态禁用重特效 | HDS/hdsMaterial/uiMaterial 为可选增强，逐 API/设备门控；播放态 blur/材质/光效为 0 | “全特效”；“所有设备 HDS”；“播放时也发光” |
| 性能 | 目标值 + 证据分级 | 92 三级预算；无真机 = 未验收；模拟器只做相对回归 | “秒开”；“零卡顿”；“性能极致”；“已达标” |

### 1.5 禁止表述（claims matrix 硬门禁）

以下绝对化表述不得出现在 UI、README、发布说明、商店文案、演示材料中；只有改写为“在具体设备/构建/片源/日期下的有限表述”，并经 T-07 claims matrix 通过后才可对外：

- “全格式/全容器/全编码/全 HDR/全音频”。
- “全特效/电影级/空间美学顶级/零卡顿/秒开/性能极致”。
- “全设备硬解/保证硬解/4K60 流畅/8K”。
- “Dolby Vision/HDR10+ 支持”（除非仅写“在支持设备上选择性透传”，且不做全 Profile）。
- “投屏/PiP/后台全设备支持”“投屏带字幕”。
- “已通过 8h 稳定性/已通过性能验收”（没有真机证据时）。
- “个人使用所以安全/合规豁免”。

---

## 2. 验收等级 E/D/C 与状态口径

### 2.1 E/D/C 定义

| 等级 | 判定标准 | 允许的验收手段 | 允许的结论 | 禁止 |
|---|---|---|---|---|
| **E** | 模拟器可完成功能、状态机、错误路径、UI/无障碍/i18n 验收 | DevEco 模拟器、ArkTS 单测/UI 测试、静态检查、错误注入 | “E 通过（功能/状态/错误路径/UI）”；“模拟器 1080p30 H.264 软解功能验证通过” | 不得写“硬解通过/HDR 通过/4K60 通过/功耗达标/吞吐达标” |
| **D** | 必须真机：Surface/音频路由/后台/PiP/投屏/多窗口/触控/吞吐/功耗/热 | 真机 + 固定环境 + ≥5 次 + 原始数据；设备矩阵 DEV-02..07 | “D 通过（设备/构建/片源/日期/证据）” | 不得用模拟器或云真机截图替代；不得用单次运行代替 ≥5 次样本/P50/P95 |
| **C** | 能力依赖：解码器、HDR、DRM、协议、API 级别、设备形态、权限、第三方库 | 能力探测输出 + 设备矩阵 + 官方文档；运行时门控 | “C 通过（探测证据 + 设备型号 + 版本）”；“不支持，已降级/提示” | 不得承诺“保证支持”；不得省略探测与降级；不得把“MIME 存在”写成“可播” |

### 2.2 组合规则

- 每个功能行只填一个**主等级**；同一行另有真机或能力门槛时写在备注，例如“C；真机 D 未验收”。
- E/D/C 不可互相替代：E 通过不代表 D 通过；C 探测到不代表 D 体验通过；D 通过不代表 C 在所有设备成立。
- `M1-C/M1.5` 表示同一功能先做模拟器功能验收，再补真机能力/性能验收；两段都完成才算该行完成。
- C 项的“通过”定义是：探测到能力 + 正确路由 + 不支持时有用户可见降级/提示 + claims 不超范围；不是“所有设备都支持”。
- D 项的“通过”定义是：目标设备/片源/网络/环境 + 构建/日期 + 原始证据 + 阈值达标；缺任一即 `NOT_ACCEPTED`。

### 2.3 状态与证据规则

- 功能行 `[x]` 的最低证据: 功能 ID、验收等级、设备/模拟器、构建号、片源/网络、日期、原始 trace/截图/报告、判定（PASS/FAIL/BLOCKED/NOT_ACCEPTED）。
- 纯 E 功能可以只有模拟器证据，但必须写明“E”；涉及 D/C 的子能力必须拆行或在备注标“未验收”。
- **主等级 E + D 子能力规则（本轮新增）**：ROADMAP 的功能行只能有一个主等级；若域文档写“E（主）+ D”，该行备注必须写“D 子能力未验收”，且 M1-A 签收脚本必须读取域文档的验收等级，不能只查 ROADMAP 主等级。从域文档 `验收等级` 字段生成的完整清单由检查器验证。缺明确 D 子能力备注时检查退出。M1-C 不得把这类行按 E 标 `[x]`。[T-15 核验](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/T15-evidence-check-20261122.md)
- 任何“未验收”不得写成“暂未测试”而不写缺口；缺口必须写清是“缺设备/缺片源/缺网络/缺能力探测/缺第三方库/缺法务”。
- 证据与构建绑定；代码变更后旧证据自动标“过期”，需回归或重新签收。

### 2.4 里程碑状态与功能状态的区别

- 里程碑状态（M0..M3）只看 exit criteria 是否全部满足，不看功能行数量。
- 功能行状态只表示该功能自身实现/验收；不能因为“里程碑已进入 M1.5”就把未验收 D 项自动标 `[x]`。
- M1-A 是发布门禁，不是功能行；不单独给功能 ID。

---

## 3. 里程碑与 Exit Criteria

### 3.1 里程碑总览

| 里程碑 | 目标 | 功能数 | 入口依赖 | 出口（摘要） |
|---|---|---:|---|---|
| **Phase R** | 研究、API 核实、E/D/C、验收设计、独立 review | 215 已定义 | 无 | 六类独立 review 文档级 P0/P1=0；证据门禁 G-E/G-T 在 `GATES.md` 登记 OPEN；`REVIEWS.md` 记录；否则不进入 M0 |
| **M0** | 环境、工程骨架、构建/测试/文档/安全基线 | 0（基础设施） | Phase R 出口；工具链/签名材料 | 空壳可构建/安装/启动；CI/证据/文档骨架可用；无业务功能 |
| **M0.5** | Spike：Native 构建、FFmpeg/libsmb2/libcurl、AVPlayer/DASH、Picker、字幕、Surface、HDS、安全等 | 1（K-36） | M0 | 每个 P0 Spike 有 PASS/FAIL→fallback/DEFER 书面结论；无未处置 P0 |
| **M1-C** | 模拟器功能预览：UI/状态机/错误/字幕/续播/完成/播放列表/Picker/HTTP/HLS/Open With | 89 + 31（M1-C/M1.5 的 E 段） | M0.5 关闭影响 M1 的 Spike；独立 review 的 P0/P1 文档项清零、真机证据项登记台账 | 纯 E P0 组 E 通过；含 D/C 组的 E 状态机/错误路径通过且 D/C 标未验收；不得以“28/28 E”签收；claims matrix 0 禁语 |
| **M1.5** | 真机性能/能力验收：硬解、4K60、HDR、帧率、功耗、AVSession/音乐通知/PiP/后台、多窗口/折叠、2in1/tablet（投屏选择器/代理为 M2） | 3 + 31（M1-C/M1.5 的 D/C 段） | M1-C；DEV-02..07、片源、网络、功率计/高速相机 | T-13/T-14 达标；P0 D/C 逐项证据；无模拟器代真机 |
| **M1-A** | 可信播放器发布门禁 = M1-C + M1.5 | 0（门禁） | M1-C + M1.5 全部通过 | 所有 P0 D 项 PASS；C 项探测+降级；8h soak/1000 seek/100 切轨；无 P0 review/安全阻断 |
| **M2** | 差异化：Engine B、Engine C（SMB/自定义 AVIO）、SMB/WebDAV/DLNA、投屏、PGS/libass、EQ、海报墙、Wi-Fi 传输、下载、HDS/材质、安全加固 | 69（统计口径含 N-13；N-11 FTP/SFTP 移 M3；RTSP/RTMP 默认 M3/门禁；实际交付 68） | M1-A；M0.5 的 B/C/libass/HDS/SMB/代理 Spike | M2 可交付 68 项逐项 E/D/C 证据 + N-13 按 M3 门禁单列（不计入 M2 exit）；B/C 性能门禁；安全 P0 清零；无 M1 回归；N-12 NFS 移 M3 |
| **M3** | 长尾/生态：TV、云盘、媒体服务器、跨设备、DLNA server、IPTV、弹幕、AI 翻译、AVS3/ISO/BDMV/360、RTMP、FTP/SFTP、NFS（实验）、DRM、AudioVivid（RTSP/N-13 门禁 M3；统计计入 M2 69、M2 不交付） | 22 | M2；产品/法务/设备/内容许可 | 每项能力探测或明确 no-go；不默认开启 server/遥控；无 M1/M2 回归 |

> 统计口径: M0.5 1 + M1-C 89 + M1-C/M1.5 31 + M1.5 3 + M2 69 + M3 22 = 215。M1-A 不占功能 ID。M0 是基础设施，不占功能 ID。N-11 由 M2/P1 调整为 M3/P2（构建不可交付）；N-13 保留 P1、按 ADR-006 归 M3 门禁，**统计上计入 M2 69、不重复计入 M3 22；M2 实际交付 68 项，M2 exit 不计 N-13**。原 P1/M2 的 N-12 调整为 P2/M3（实验，不承诺），计入 M3 22。
> 说明：M1-C/M1.5 的 31 项只计一次；M1-C 行与 M1.5 行都列出它，是为了说明同一批功能先 E 后 D/C 的两段验收，不是 31×2。

### 3.2 Phase R 出口门禁（进入 M0 前）

- [ ] 01–13 域文档、90–94 专题文档全部完成 README 第 5 节六类独立 review：技术准确性、完备性、动效/视觉、安全/合规、产品、红队。
- [ ] `docs/ARCHITECTURE.md` 的跨域接口/ADR 与域文档一致，并接受同一轮独立 review；ADR 最终状态由 `docs/DECISIONS.md` 定稿。
- [ ] 所有文档级 P0/P1 review 发现清零；证据 P0/P1 在 `docs/GATES.md` 登记 OPEN，不得以改文字关闭；P0 阻断不得以“后续再看”进入 M0。
- [ ] `docs/REVIEWS.md` 记录每份文档的 reviewer、日期、P0/P1/P2、关闭证据；`docs/DECISIONS.md` 记录所有架构/范围裁决。
- [ ] 00 inventory 的 215 个 ID 与本文功能表逐行一致；28 个 P0 组覆盖 119 个 P0 ID，无 P1/P2 混入覆盖列。
- [ ] 所有 D/C 项写明“未验收/待验证”；所有 C 项有探测方法与降级路径；所有 D 项有设备/片源/网络缺口说明。
- [ ] claims matrix（T-07）初版可执行；禁语清单 0 例外；C 项全部带条件。
- [ ] 真机/设备/片源/工具清单（DEV-02..07、SRC-*、功率计/高速相机/netcopilot）已排期或明确缺口。

**未满足上述门禁时**：不进入 M0 功能实现，不写用户可见业务代码；只允许研究、Spike 与非用户可见的工程准备。

### 3.3 M0 环境与骨架

**目标**：在不承诺任何用户功能的前提下，把可构建、可安装、可测试、可回滚的工程底座搭起来。

**交付物**：

1. **工程骨架**: 单 UIAbility + `AppShellRoot`；标准 `Navigation`/`NavPathStack`；标准 `Tabs`；状态管理 V2 骨架；主题/token 资源目录；`base/zh_Hans/zh_Hant/en_US` 资源基线；错误码注册表；日志封装；feature flag；能力探测 stub；设置/数据层目录占位。
2. **构建与工具链**: DevEco Studio 26.0.0.865、SDK 26.0.0.105、`compatibleSdkVersion 20`/`targetSdkVersion 26`；arm64-v8a/x86_64；hvigor 6.26.9、Node 24.14.1、JDK 25、CMake 3.28.2、Ninja 1.13.2；Windows 构建验证；Linux/WSL2/Docker 构建方案记录（不假设本机 Windows SDK 可在 Linux 容器执行）。
3. **测试与证据设施**: Hypium 单测、UiTest、hdc 脚本、DevEco Testing 基座；`PerfRecord`/证据 manifest schema；DEV-01 模拟器可用；DEV-02..07 设备矩阵占位；片源 SHA-256 清单占位。
4. **文档与流程**: 本文 `ROADMAP.md`；`ARCHITECTURE.md` v1.1 已产出并接受文档级独立审核（文档级已修复，待新红队复核）；`DECISIONS.md` v1.1（ADR-001..011 Accepted）已产出；`PERFORMANCE.md`/`TESTING.md` 骨架由 M0 创建（不允许空链接）；`REVIEWS.md` 已创建，Phase R 出口前补人类签字与红队复核；变更流程、状态更新流程、review 门禁。
5. **安全/合规基线**: 权限清单（INTERNET/GET_NETWORK_INFO/KEEP_BACKGROUND_RUNNING/FILE_ACCESS_PERSIST；隐私锁启用时按需声明 ACCESS_BIOMETRIC/PRIVACY_WINDOW；STORE_PERSISTENT_DATA 仅在用户显式“卸载后保留凭据”时申请，默认不申请；G-19 启用时声明 VIBRATE；不申请 READ_IMAGEVIDEO/READ_AUDIO）；Release 关闭 debug/coredump；签名材料不进仓库；NOTICE/SBOM 骨架；FFmpeg LGPL 配置约束写入构建文档。

**Exit criteria**：

- [ ] `hvigor assembleHap` 成功，产物可在 DEV-01 模拟器安装/启动；冷启动 Shell 可交互（仅骨架，不作为性能达标）。
- [ ] `hdc install -r`/启动/日志/截图脚本可重复执行；构建号、SDK、hvigor、Node、JDK 版本写入证据。
- [ ] 权限清单、错误码注册表、日志脱敏 wrapper、feature flag、能力探测 stub 可编译且有单测。
- [ ] 复核 `docs/ARCHITECTURE.md` 并与 `docs/DECISIONS.md` 对齐，至少记录：三引擎、SurfaceLease、PlaybackClock、Picker/沙箱、LAN 代理、FFmpeg LGPL、HDS 非唯一路径。
- [ ] `docs/REVIEWS.md` 记录 Phase R 文档级 P0/P1=0；证据门禁 G-E/G-T 在 `docs/GATES.md` 登记 OPEN，不得写“已关闭/已通过”。
- [ ] 无用户可见功能、无“已支持”文案；所有功能行仍 `[ ]`。

**依赖**：Phase R 出口；工具链/签名材料；仓库权限；CI runner。

### 3.4 M0.5 Spike

**目标**：把研究文档中最可能推翻架构/排期的 P0 假设，用最小实验关闭；每个 Spike 必须留下可复现证据与裁决，不是“看过文档”。K-36 是唯一映射到 M0.5 的功能 ID；M0.5 主要是工程 Spike，不承诺用户可见功能。

| Spike | 问题 | 影响 ID | 关闭条件/产出 | 失败回退 |
|---|---|---|---|---|
| S-01 Linux SDK 26 + WSL2/Docker | Windows SDK 的 `.exe` 不能在 Linux 容器执行；Linux native 包 26.0.0.105 是否可获得/合法 | K-36/K-37/K-38 | 取得 Linux SDK 并构建最小 `.so`；或书面裁决 Windows-only 构建 + CI 方案 | Windows 构建；Docker CI 延后，记录限制 |
| S-02 16KB 页 | 目标设备是否强制 16KB；SDK 自带 `libc++_shared.so` LOAD 对齐 0x1000 | K-39 | 真机 `getconf PAGE_SIZE`；自建 `.so` 用 `-Wl,-z,max-page-size=16384` 后 `llvm-readelf -l` 验证 | 4KB 设备不强制；16KB 设备改用 `c++_static`/自建 libc++ |
| S-03 FFmpeg network 变体 | `--disable-network` 与 RTSP/RTMP 冲突；libcurl 不能替代 RTP/RTCP | K-16/N-13/N-14/X-11 | 书面裁决：独立 net 变体 / 自研协议层 / RTSP 降 P2 | RTSP/RTMP 不进 M2；只保留 SMB AVIO |
| S-04 Engine B 容器覆盖 | `OH_AVSource`/`OH_AVDemuxer` 对 AVI/WMV/RMVB/FLV/ASF/VOB 的实际覆盖 | K-15/K-18 | API 26 独立模拟器探针通过 11 个用例，API 20、实机矩阵及无 PTS 时的时间戳方案待验证。[S-04 原生探针](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/S04-K15-native-probe-20261122.md) | 只覆盖与 A 重叠的 MP4/TS/MKV；传统容器交 C 或提示不支持 |
| S-05 AVPlayer DASH/HLS/TLS/代理 | DASH 完整边界；HLS headers 是否透传子请求；AVPlayer 无 CA/DNS/代理/超时 | N-02/N-03/N-06/N-08/K-18 | DASH 点播/直播/多 Period/CMAF/DRM 边界；HLS 抓包；TLS/代理不可直连证据 | DASH 仅 C/点播；HLS 鉴权走 MediaSourceLoader/URL 签名；WebDAV 走 libcurl |
| S-06 Picker/URI/目录授权 | Photo/Audio Picker URI 无受限权限能否 `fs.open`；目录 `FILE_ACCESS_PERSIST` 是否覆盖子文件 | L-02/L-04/L-07 | 30 分钟 Spike + 真机/模拟器证据；失败路径 UI | DocumentViewPicker 兜底；沙箱复制；每次会话重选目录 |
| S-07 字幕内封/libass/PGS | MKV/MP4 内封 ASS/SRT 是否可见；libass 无 fontconfig 构建；PGS/VobSub 解码 | S-06/S-12/S-14 | AVPlayer/AVDemuxer 轨道矩阵；libass + freetype/harfbuzz/fribidi 构建；PGS 解码样本 | 内封不可见则外挂/提取；复杂 ASS 保持 basic；PGS 延期 |
| S-08 Surface/PiP/多窗口 | 播放中切 `surfaceId` 连续性；PiP pin/恢复；分屏/折叠 resize 是否重解码 | K-04/K-13/C-09/C-10/C-17 | 真机录屏 + hitrace；黑帧 ≤1/2 帧；PiP 进出 100 次无泄漏 | UI 明示短暂重启；PiP/多窗口降级为“暂停后恢复” |
| S-09 HDS/uiMaterial | HdsTabs/HdsNavigation/hdsMaterial/uiMaterial 逐符号/逐设备可用性；API20 降级 | V-10/V-11/V-12/G-21 | `canIUse` + 动态 import + 标准 ArkUI 回退；播放态 suppression 验证 | 移除 HDS/材质；只用标准 ArkUI + scrim |
| S-10 RDB 迁移/Open With/深链 | RDB 迁移中断/多实例并发；恶意 Want/URI 路径穿越 | G-26/G-27/X-12 | 故障注入 + 2 实例并发；恶意 URI 样本；恢复/回滚 | 单实例；迁移前备份；深链白名单 + 用户确认 |
| S-11 LGPL 重链接/AGC 签名 | HAP 签名后不能替换 `.so`；LGPL 重链接材料如何提供；AGC debug profile | K-40/X-11 | 法务/构建书面方案；源码/对象/脚本/NOTICE 清单 | 不上架；个人使用边界；未来上架重评 |
| S-12 SMB/libsmb2 | 当前 pin 的 libsmb2 连接/认证/signing/seal/吞吐；CVE-2025-57632 覆盖 | N-09/X-10 | 真机连接/读/seek/2h；禁 SMB1/guest/NTLMv1；CVE 回归 | SMB 仅 M2 实验；失败则只保留 WebDAV/HTTP |
| S-13 音频焦点/路由/后台 | 来电/其他应用/拔耳机/蓝牙/LE Audio/HDMI 中断序列；Native 焦点状态机 | A-04/A-05/A-13/C-08 | 真机中断矩阵；无自动响/爆音；后台 30min/8h | 系统默认策略 + UI 恢复；Native 只做最小状态机 |
| S-14 HDR Vivid/DV/HDR10+ | HDR10/HLG 无官方枚举；HDR Vivid 显示链路；DV/HDR10+ 选择性边界 | K-22/K-23/K-24 | 设备/片源矩阵；`preferredHdr`/`hdrFormats` 证据；拒绝 P5 的判定 | 只做 HDR10/HLG 设备支持；Vivid 仅 A；DV 不做全 Profile |
| S-15 渲染时基/24p/VRR | `RenderOutputBufferAtTime` 容差/时基；24p@60Hz 3:2；VRR 切换 | K-31/K-32/K-33 | 连续 10min 无异常提前上屏；240fps 相机测 3:2；切换频率 ≤0.5 次/s | 24p 用 3:2 + 文案不承诺；VRR 关闭 |
| S-16 性能工具命令 | PerfTest/netcopilot/hidumper/hitrace 在目标设备的命令/服务名/限制 | T-11/T-13/T-14 | 设备 `-h`/`-l` 实测；脚本跑通并记录版本；不可用则相机/tc netem | 相机 + Profiler + 主机 tc netem；报告标方法差异 |
| S-17 WebDAV/libcurl | API20 无 `customMethod`；PROPFIND/207/XML/Basic/Digest/Bearer/Range | N-08/X-09 | libcurl native 路径跑通；XML 禁 DTD/实体；Range 206/416 | API23+ 才用 `@ohos.net.http` lite；否则只读/提示 |
| S-18 字体访问/字幕样式 | 系统字体文件可读性；CJK 字体包体/授权；libass 字体匹配 | S-08/S-14 | `getUIFontConfig`/`getFontPathsByType` 读取测试；内置 Noto Sans CJK 子集 | 只用内置字体；复杂样式降级 |

**Exit criteria**：

- [ ] 每个 P0 Spike 有书面结论（PASS / FAIL→fallback / DEFER→P2/M3），写入 `docs/DECISIONS.md` 或对应域文档。
- [ ] 未关闭的 P0 Spike 不得进入依赖它的 M1 功能；可先用 fallback，但 UI/文案必须明示。
- [ ] 影响 inventory 的优先级/里程碑变更已回填 00 与本文；不新增 P0 组。
- [ ] Spike 证据包含命令/版本/设备/构建/片源/原始输出；不可复现的结论不算关闭。

**依赖**：M0；DEV-01；可用的真机/网络/片源（部分 Spike 可先用模拟器/主机）。

### 3.5 M1-C 功能预览

**目标**：在模拟器上把“能操作、状态正确、错误可解释、字幕可用、媒体库可用、HTTP/HLS 可播、Open With/分享可用”的功能预览做出来；不承诺真机性能/硬解/HDR/投屏。

**范围**：

- 28 个 P0 组中**纯 E 组**的主路径 + **含 D/C 组**的 E 状态机/错误路径；89 个 M1-C 功能 + 31 个 M1-C/M1.5 功能的 E 段。D/C 不在 M1-C 签收。
- 播放器 UI/手势/触摸锁/画面比例/安全区/单手/无障碍/媒体信息；播放/暂停/seek/倍速/A-B/逐帧/章节/续播/完成行为/睡眠定时/亮屏。
- 字幕 S-01..S-11 主路径（SRT/VTT/ASS basic/SSA/SMI/SUB best-effort/编码/自动匹配/延迟/样式/防重叠/双字幕/记忆）。
- 媒体库 L-01..L-12、L-14 主路径（Picker/沙箱/扫描/元数据/历史/搜索/播放列表/队列/隐私排除）；L-06/L-15/L-16 为 P1/M2/M1.5，不在 M1-C 承诺。
- 网络 N-01/N-02/N-03（C）/N-05/N-06；HTTP/HTTPS/HLS 主路径；DASH 边界标 C，直播延迟标 D；Open With/深链/分享 G-18/G-27/X-12。
- 首次启动/权限引导/隐私锁基础/日志/TLS X-01..X-03/X-06/X-07；错误态/诊断 G-15/K-10/T-08；i18n T-01/T-02；主题/动效分级 V-01..V-05/V-09/V-13；手机/平板/折叠基础 G-21/G-22/G-26/C-17（E 段）。
- AVSession/通知/锁屏/耳机/焦点 C-01..C-03/A-04/A-05/A-06 的 E 状态机与 UI 置灰；真机通知/锁屏/耳机/焦点 D 未验收。
- 后台/PiP/息屏 C-08..C-11/A-13 的 E 状态机与错误路径；真机 D 未验收。
- 89 个 M1-C 功能中有 3 个 P1 流程项 T-05/T-06/T-07（设备/片源矩阵、E/D/C 证据、claims matrix），它们是 M1-C 门禁的一部分，不是用户功能。

**执行状态（2026-11-12）**：M1-C 集成回归 E 级完成/验收（模拟器，PASS_WITH_NOTES）；F1-F7 + 集成回归完成，final HAP `7e047247…`、59 图；28 组 E 覆盖/残余项见 §5.1；本节 exit criteria 中未被本轮证据覆盖的项仍为残余门禁；D/C 全部未验收、不签收；M1.5 真机性能/2in1 待验收。

**Exit criteria（对齐 94 §12.1）**：

- [ ] **纯 E 的 P0 组**主路径 100% 有 E 证据；**含 D/C 的 P0 组**其 E 状态机/错误路径 100% 有 E 证据，并在证据 manifest 标 `D/C=NOT_ACCEPTED`；第 15 组（D+E）、第 16 组（D）、第 28 组（C）不得按 E 标 `[x]`。每组按 94 §12.4 映射到测试套件。
- [ ] **废除“28 个 P0 组主路径 100% 有 E 证据/28-28 E”表述**；M1-C 出口统计必须分 E/D/C 三列，D/C 的正式签收归 M1.5/M1-A（94 §12.1/§12.2）。
- [ ] 错误路径：K-10/G-15/T-08 六类错误（无网络、权限拒绝、文件损坏、解码失败、证书/DRM、不支持格式）均有 E 证据与用户文案。
- [ ] 字幕：S-01..S-11 主路径 + 编码识别 + 双字幕 + 防重叠 E 通过；复杂 ASS/字体/位图字幕 D 未验收。
- [ ] Picker/沙箱：L-01/L-04 主路径 E 通过；L-02/L-03 真机 Picker 行为 D 未验收；不申请受限权限。
- [ ] HTTP/HLS/Open With：N-01/N-02/G-27 E 通过；DASH 边界 C 待验证；直播延迟 D 未验收。
- [ ] 无障碍/i18n：T-01..T-04 E 通过；读屏/系统高对比/3.2x 字体真机 D 未验收。
- [ ] 动效/视觉：V-01..V-05/V-09/V-13 E 通过；V-06..V-08/V-10..V-12 为 M2/能力依赖，但门控/降级逻辑 E 必须通过。
- [ ] 声明矩阵覆盖 P0 能力，C 项带设备、片源和系统条件，发布文案零禁语。已接入本地检查，正式对外范围与发布文案待验。[T-07 本地声明校验](EXECUTION_STATE.md#t-07-本地声明校验)
- [ ] 证据 Schema 100% 通过；D 项状态 = 未验收/BLOCKED；不得出现“模拟器代真机”。
- [ ] 含 D/C 子能力的 M1-C 行不得因“E 通过”标 `[x]`；纯 E 行可在 E 证据齐全后标 `[x]`，但不得把 D/C 子能力写成已支持。

**依赖**：M0.5 中影响 M1 的 Spike（S-05/S-06/S-07/S-08/S-10/S-16）已关闭或有 fallback；Phase R 独立 review 文档级 P0/P1=0（待达成；证据门禁 OPEN 另记）；DEV-01。

### 3.6 M1.5 真机性能验收

**目标**：在真实设备上补 P0 的 D/C 证据，验证“能不能播、稳不稳、热不热、耗不耗电、AVSession/PiP/后台/多窗口是否可用”；投屏选择器/代理的完整体验属 M2，不以模拟器结果代替。

**范围**：

- DEV-02..DEV-07 至少各 1 台可用（旗舰/中端/基线 Phone、平板、折叠、2in1）；DEV-08 TV 仅 M3，不承诺。
- T-13 首帧/seek/启动/内存/功耗/热；T-14 8h soak/1000 seek/100 切轨；L-15 1 万条库性能。
- K-11/K-12/K-18/K-19/K-20/K-21/K-22 硬解/软解/容器/编码/音频/4K60/10bit/HDR/AV1/VP9/VVC 能力探测与回退；K-23/K-24（HDR Vivid/DV 选择性）属 M2，不在 M1.5 承诺。K-18/K-19/K-20/N-03 的 D/C 证据必须逐容器/编码/设备矩阵签收，不能以单条用例通过。
- A-05 耳机/蓝牙/LE Audio/HDMI/USB 路由变化；A-04/A-13 焦点/后台音频。
- C-01..C-03/C-08..C-11/A-13 的 AVSession/通知/锁屏/耳机/焦点/后台/PiP/息屏音频；C-09/C-10 SurfaceLease pin/恢复。
- C-17/G-22 多窗口/折叠/2in1/平板基础；G-13/T-03/T-04 读屏/大字体/高对比/减少动效真机。
- N-02 直播延迟、N-06 弱网/重连；**N-03 DASH 为 C，M1.5 只做设备实播边界探测与降级，不承诺全设备可播**；N-09/N-10 的 SMB/DLNA 吞吐按本文裁决放 M2（见 §3.11），若产品提前到 M1.5，必须单独立项并更新本文。
- S-06 内封字幕若 M0.5 Spike 失败，M1.5 必须执行“外挂/提取/提示”降级并记录，不能留空白交付路径（S-12 PGS 仍为 M2）。

**Exit criteria（对齐 94 §12.2）**：

- [ ] DEV-02..07 至少各 1 台可用；每台 `device.json` 完整（型号/API/ABI/RAM/屏幕/刷新/HDR/解码器能力）。
- [ ] T-13 每台 ≥5 次 P50/P95；超 target/guardrail 项清零或书面降级；报告含原始 trace/相机/功率数据。
- [ ] T-14：8h × 至少 2 台；1000 seek × 2 轮；100 切轨 × 2 轮；阈值全过（0 崩溃/冻屏/ANR；PSS ≤10% 且 ≤50MB；seek ≥99.5%；T-14 soak 切轨 ≥99%；常规 100 次切轨 PB-SWITCH-04 另按 92 ≥99.5%；A/V drift ≤80ms）。
- [ ] 硬解/4K60/HDR/AV1/VP9/VVC：C 项逐设备探测 + 不支持时的降级/提示证据；4K60 仅在通过设备上声明。
- [ ] AVSession/PiP/后台/息屏：D 证据 + 失败回滚；PiP 进出 100 次无 Surface 泄漏；后台 30min 不断音。
- [ ] 多窗口/折叠/2in1：C-17/G-22 的 resize/折叠/分屏证据；不得用模拟器替代。
- [ ] 无障碍：真机读屏/高对比/3.2x 字体/键盘 D 证据；读屏焦点顺序/重复播报有记录。
- [ ] 无“模拟器代真机”记录；所有 D/C 项有设备/构建/片源/日期/环境。
- [ ] 未通过项写 `[!]` 或保持 `[ ]`，不得因“M1.5 已开始”自动标 `[x]`。

**依赖**：M1-C；S-13/S-15/S-16 结论或 fallback；DEV-02..07；片源 SRC-*（含 4K60/HDR/多音轨/字幕/坏文件）；固定 5GHz AP/弱网；USB 功率计、240/480fps 相机、netcopilot/主机 tc netem；T-14 脚本。

**设备/工具到位台账（本轮新增；M1.5 入口硬条件）**：

| 项 | 最低要求 | owner | 计划到位 | 状态/替代 |
|---|---|---|---|---|
| DEV-02 旗舰 phone | API26、Kirin/骁龙、HDR、120Hz | 待项目负责人指定 | TBD | 未到位；不得宣称 M1.5 |
| DEV-03 中端 phone | API20/23、4K60 能力 | 待指定 | TBD | 未到位 |
| DEV-04 基线 phone | API20、低端 | 待指定 | TBD | 未到位 |
| DEV-05 tablet | 大屏/分栏 | 待指定 | TBD | 未到位 |
| DEV-06 折叠 | 折叠/半折 | 待指定 | TBD | 未到位 |
| DEV-07 2in1 | 窗口/键盘 | 待指定 | TBD | 未到位 |
| SRC-* 片源 | 4K60/HDR/多音轨/字幕/坏文件 | 待指定 | TBD | 可先用公开样本，缺许可样本需采购 |
| 5GHz AP/弱网 | 固定 AP + tc netem/netcopilot | 待指定 | TBD | 未到位；netcopilot 设备限制待验证 |
| USB 功率计 | ≥1 台 | 待指定 | TBD | 未到位 |
| 240/480fps 相机 | ≥1 台 | 待指定 | TBD | 未到位；可用设备录屏 + 时间戳交叉，但标方法差异 |
| T-14 脚本 | 8h/1000 seek/100 切轨 | 待指定 | TBD | 未到位 |

> 未到位时 M1.5 只能做模拟器/主机侧准备；**不得以“设备矩阵目前为空”为由把 D/C 项标通过**。owner/日期由项目负责人在进入 M1.5 前补齐（见 RR-15）。

### 3.7 M1-A 可信播放器

**定义**：`M1-A = M1-C + M1.5 全部通过`，是发布门禁，不单独用于功能行。

**Exit criteria**：

- [ ] M1-C 与 M1.5 的 exit criteria 全部满足；28 个 P0 组逐组签收。
- [ ] 所有 P0 的 D 项有 PASS 证据；C 项有探测证据 + 降级/提示；无“未验收”P0 混入。
- [ ] 8h soak/1000 seek/100 切轨/AVSession/PiP/后台/多窗口/折叠/读屏全部有证据；失败项已修复或产品书面降级。
- [ ] claims matrix 0 禁语；所有对外能力有证据/条件；D 项无证据时对外隐藏或标“未验收”。
- [ ] 无 P0 review/security 阻断；无 Release 测试后门；SBOM/CVE/许可证基线通过（M2 全量）。
- [ ] Release HAP 可安装/启动/升级/回滚；崩溃/ANR 基线可接受；隐私/权限/日志配置正确。
- [ ] **任一 D/C 项未验收时，不得对外称“可信播放器”或“M1 完成”。**

**依赖**：M1-C + M1.5；独立 review；安全/合规；发布签名。

### 3.8 M2 差异化

**目标**：在 M1-A 可信播放器之上，交付差异化能力；M2 统计 69 项（实际交付 68 项；N-11 已移 M3；N-13 按 M3 门禁单列，M2 不交付；N-12 已移 M3）按域分组：

| 域 | M2 功能 | 数量 | 关键门禁 |
|---|---|---:|---|
| 引擎/格式/渲染 | K-15、K-16、K-23、K-24、K-30、K-31、K-32、K-34 | 8 | Engine B 容器覆盖；C 吞吐/延迟；B/C ≤1.2×/≤1.3× A；HDR Vivid/DV 选择性；Native 仅 SDR |
| 音频 | A-02、A-03、A-07、A-08、A-09、A-10、A-11 | 7 | 仅 B/C 有 PCM 链路；A 路径无 EQ/DRC/延迟；AudioSuite @22；EAC3 直通实验 |
| 字幕 | S-12、S-13、S-14、S-15 | 4 | PGS/VobSub；TTML XXE 防护；libass LGPL/字体；字幕搜索合规 |
| 播放/UI | P-12、P-13、P-14、P-15、G-19、G-20 | 6 | 跳过片头/尾；缩略图预览；截图；书签；触觉/音效；键盘/手柄 |
| 媒体库/文件 | L-06、L-10、L-13、L-16、L-17、L-18、L-19、L-20 | 8 | 缩略图；收藏；M3U/PLS；海报墙；TMDB/NFO；Wi-Fi 传输；下载；备份 |
| 网络 | N-04、N-07、N-08、N-09、N-10、N-13、N-18 | 7 | HTTP-FLV；MediaSourceLoader；WebDAV；SMB；DLNA；RTSP（N-13，ADR-006 门禁 M3；统计计入 M2 69，M2 不交付）；诊断；FTP/SFTP/NFS 已移 M3 |
| 投屏/多窗口 | C-04、C-05、C-06、C-12、C-13、C-18 | 6 | AVCastPicker；mediaUri + LAN 代理；失败回滚；代理安全；HDMI/外接；多窗口高级 |
| 应用外壳 | G-23、G-24 | 2 | 平板/折叠完整形态；mini/全屏持久 Surface（C-18 计入“投屏/多窗口”行，不重复计数） |
| 安全 | X-04、X-05、X-08、X-09、X-10、X-11、X-13、X-14 | 8 | 完整隐私锁；Asset；代理；DLNA；SMB；SBOM/CVE；威胁模型；红队 |
| 构建 | K-37、K-38、K-39、K-40 | 4 | FFmpeg LGPL；libsmb2/libcurl；ABI/16KB；HAP/CI |
| 测试 | T-09、T-10、T-15 | 3 | 无障碍/i18n 审计；合规复核；自动化/错误注入 |
| 动效 | V-06、V-07、V-08 | 3 | 页面转场；mini→全屏；列表/海报墙 |
| 视觉 | V-10、V-11、V-12 | 3 | HDS；uiMaterial；blur/光效（全部 C/D，播放态禁用） |

> 注：C-18 计入“投屏/多窗口”行；上表按功能 ID 去重后合计 69（统计口径 = M2 交付 68 + N-13 统计计入；N-13 按 M3 门禁单列，M2 不交付）。C-18/G-23 为 P1/M2，不进入 M1-C/M1.5 签收；N-11 已移 M3；N-12 已移 M3。

**M2 子里程碑（本轮新增，解决“69 项（实际交付 68）不可排期”）**：

| 子里程碑 | 范围 | 入口 | 出口 | Owner（角色）/日期 |
|---|---|---|---|---|
| **M2.0 平台** | K-37/K-38/K-39/K-40、Engine B（K-15）、Engine C SMB AVIO（K-16 子集）、X-04/X-05/X-08/X-10/X-11/X-13/X-14 安全基线、S-12/S-14 构建 | M1-A；S-01/S-02/S-04/S-11/S-12/S-17/S-18 | 构建/ABI/SBOM/CVE/LGPL 四件套；B/SMB 连接/seek/2h；安全 P0 清零；威胁模型/红队基线归档 | 平台/构建/安全（角色）；具体人员与日期待 G-E9 签字（OPEN） |
| **M2.1 来源/投屏** | N-04/N-07/N-08/N-09/N-10/N-18、C-04/C-05/C-06/C-12/C-13、K-23/K-24/K-30..K-34、X-09 | M2.0；S-03（net 变体不交付）/S-05/S-12/S-14 | 协议矩阵/代理安全/投屏回滚；SMB CVE 闭环；DLNA 安全（X-09）；D 证据 | 网络/投屏/安全（角色）；具体人员与日期待 G-E9 签字（OPEN） |
| **M2.2 媒体库/音频/字幕/视觉** | A-02/A-03/A-07..A-11、S-12/S-13/S-14/S-15、L-06/L-10/L-13/L-16..L-20、G-19/G-20/G-23/G-24/C-18、V-06/V-07/V-08/V-10/V-11/V-12、P-12..P-15、T-09/T-10/T-15 | M2.0；M2.1 可并行 | 逐项 E/D/C；无 M1 回归；HDS/材质播放态 0；无障碍/i18n/合规/错误注入审计完成 | 媒体/UI/测试（角色）；具体人员与日期待 G-E9 签字（OPEN） |

- 每个子里程碑必须有 owner、排期、exit 证据；上表 Owner 为角色，具体人员/日期以 G-E9 签字为准（OPEN）；未写 owner 的项不得进入开发。**RTSP/RTMP/FTP/SFTP/NFS 不在 M2.0/M2.1/M2.2 承诺**；N-13 计入 M2 69 的统计口径，但按 ADR-006 **门禁 M3**、M2 不交付；**M2 实际交付 68 项，M2 exit 只要求这 68 项**（N-11/N-14 不计入 M2 69）。C-18/X-04/X-05/X-09/X-13/X-14/T-09/T-10/T-15 已分别归入 M2.0/M2.1/M2.2，无书面延期项；N-12 移 M3。
- M2 依赖链：A-07..A-11 → B/C；N-08/N-09/N-13 → K-38/K-16；S-14 → K-37；C-05/C-12 → X-08。依赖未关闭时只能做 Spike，不得并行承诺体验。

**Exit criteria**：

- [ ] M2 可交付的 68 项逐项有 E 证据（N-13 按 M3 门禁单列，不计入 M2 exit）；D/C 项有真机/能力证据；未通过项必须书面降级/延期到 M2.x/M3 并更新本文，不得静默标完成。
- [ ] M2.0/M2.1/M2.2 各自 exit 满足；owner/日期按 G-E9 签字落实（OPEN），未写 owner/排期的项不得进入开发。
- [ ] Engine B/C 回归门禁：B ≤1.2× A、C ≤1.3× A（同片源/设备/场景）；不达标则只保留协议能力，不承诺体验。
- [ ] SMB/WebDAV/DLNA：连接/认证/Range/seek/吞吐/2h soak；SMB2/3 + signing/seal，禁 SMB1/guest/NTLMv1。
- N-13（RTSP）：按 M3 门禁单列（ADR-006），**不计入 M2 exit**；M2 不交付、不要求 M2 证据；恢复需 CVE-2026-107696/重定向/超时/fuzz 闭环并修改 ADR-006。
- [ ] 投屏：mediaUri + LAN 代理；token/TTL/allowlist/Range/并发/结束即停；失败回滚 C-06；本地/鉴权源不直投。
- [ ] 字幕 PGS/VobSub/TTML/libass：性能/内存/许可证；复杂 ASS 不拖垮播放；PiP/投屏字幕仍不承诺。
- [ ] 安全：X-08/X-09/X-10/X-11 的 SEC-001..036、SEC-077..080、RT-01..04/06/07 通过；无 P0；SBOM/CVE 可复现。
- [ ] 视觉：HDS/uiMaterial 逐 API/设备门控；播放态重特效为 0；无 HDS 时标准 ArkUI 等价可用。
- [ ] 无 M1 P0 回归；M1.5 性能/soak 重新跑；claims matrix 更新。
- [ ] M2 不完成不等于 M1-A 失效；M2 延期项必须写新目标里程碑并记录，不得移除。

**依赖**：M1-A；M0.5 的 S-01/S-02/S-03/S-04/S-07/S-09/S-11/S-12/S-14/S-15/S-17/S-18；真机/接收端/NAS/路由器；法务/许可证。

### 3.9 M3 长尾/生态

**目标**：只做能力探测或明确 no-go 的长尾；不进入 M1/M2 承诺，不影响 M1-A/M2 验收。

**范围（22 项）**：K-17（DRM/CENC）、K-27（AVS3）、K-28（ISO/BDMV）、K-29（360/VR）、K-35（GLES/NativeImage 后处理）、A-12（AudioVivid）、A-14（音乐模式）、S-16（弹幕）、S-17（AI 翻译）、P-18（录制/GIF）、L-21（Trakt）、N-11（FTP/SFTP）、N-12（NFS，实验，不承诺）、N-14（RTMP）、N-15（云盘）、N-16（Plex/Emby/Jellyfin）、N-17（IPTV/EPG）、C-07（DLNA 渲染器）、C-14（跨设备续播/handoff）、C-15（DLNA server）、C-16（远程控制/网页遥控）、G-25（TV 模式/布局）。

> N-13（RTSP）按 inventory 计入 M2=69，按 ADR-006 **门禁 M3**、M2 不交付；它**不重复计入本节 M3 的 22 项**。原 M2 的 N-12（NFS）已移入本节 M3 22 项（实验，不承诺）。M3 启动时若恢复 RTSP，需先改 ADR-006 并补 CVE/重定向/超时证据。

**Exit criteria**：

- [ ] 每项有 C/E 能力探测或明确 no-go 文档；若实现 D 项（TV/DLNA server/遥控等），必须有对应真机证据；不默认开启 server/遥控/云盘；不承诺 DRM 绕过/全 DV/8K。
- [ ] TV：仅 M3；不承诺 PiP/HdsTabs/HdsVisualComponent/hdsMaterial；`hdsEffect` 只在显式开关下评估；D-pad 焦点/overscan 真机验证。
- [ ] 云盘/媒体服务器/跨设备：OAuth/隐私/凭据/网络/版本；不传凭据/DRM；失败可回。
- [ ] AVS3/ISO/BDMV/360/RTMP/AudioVivid/DRM：许可/专利/内容/设备边界书面裁决；不能以“社区可用”作为承诺。
- [ ] 无 M1/M2 回归；支持矩阵/claims 更新；不把 M3 项写成 M1/M2 已支持。

**依赖**：M2；产品/法务；TV/云盘/媒体服务器/跨设备硬件；内容许可。

### 3.10 里程碑依赖图

```
Phase R 文档级 review P0/P1=0（待达成；证据门禁 OPEN）
        │
        ▼
       M0 环境/骨架
        │
        ▼
      M0.5 Spike
        │
        ▼
      M1-C 功能预览（E）
        │
        ▼
      M1.5 真机验收（D/C）
        │
        ▼
      M1-A 可信播放器（发布门禁）
        │
        ▼
      M2 差异化
        │
        ▼
      M3 长尾/生态
        │
        ▼
      后续版本/上架重评
```

- M2 的早期 Spike 可在 M1-C 后并行，但不得占用 M1 P0 资源、不得把 M2 功能计入 M1 验收。
- M3 只能在 M2 exit 后启动；M3 不反向阻断 M2/M1-A。

### 3.11 范围冲突与裁决

| 冲突 | 文档出处 | 裁决 | 影响 |
|---|---|---|---|
| RTMP 在种子中 P1/M2，架构基线 P2 | 00 §0.5、08、README | **N-14 P2/M3**；不在 M2 承诺 | M2 不含 RTMP；如需提前，单独立项 |
| AVS3/GLES 后处理优先级 | 00、02、03、README | **P2/M3**；不进入 M1/M2 | K-27/K-35 只做能力探测 |
| HDR Vivid | 00、02、README | **P1/M2/C**；强制 A；设备/显示链路 | 不承诺全设备；Native 不做 |
| Dolby Vision/HDR10+ | 00、02 | **选择性 P1/M2/C**；不做全 Profile | 只透传/降级；不宣称支持 |
| SMB/DLNA/投屏选择器在 README/ARCHITECTURE 的 M1.5 表述，但 inventory 为 M2/P1 | README §2.4、ARCHITECTURE §5 M1.5 行 vs 00 §2.8/2.9 | **以 inventory/本文为准：N-08/N-09/N-10/N-13、C-04/C-05/C-12 为 M2；FTP/SFTP（N-11）与 NFS（N-12）为 M3**；M1.5 只做 P0 的 AVSession/PiP/后台/多窗口/音频路由。README §2.4 与 94 §12.2 已回填；若产品要提前到 M1.5，必须单独立项、补设备/网络/安全证据并更新本文 | 避免 M1.5 范围膨胀；ADR-008 记录 |
| N-11 FTP/SFTP 为 P1/M2，但构建禁用 FTP/libssh2 | 08 §N-11、11 X-11、12 K-38 | **N-11 降为 P2/M3，M2 不承诺、入口隐藏**；恢复需 libssh2 pin/SBOM/CVE/NOTICE | M2/M3 计数改为 69/22（N-12 移 M3 后） |
| RTSP/RTMP 与 `--disable-network`/CVE-2026-107696 | 08/11/12/93 | **M2 只发布 base；net 变体不构建；RTSP/RTMP 默认 M3/能力探测**；恢复需 ADR-006 修订 + 证据 | K-16 M2 只含 SMB/自定义 AVIO |
| 28 个 P0 组拆成 119 个 P0 ID | 00 §3.4/§6.2 R-09 | 按 28 组验收；组内增强项可下沉 M1.1/M2，但不新增 P0 组、不缩水组边界；**M1-C 出口分 E/D/C，不得以 E 签收 D/C** | M1 排期风险仍在；见 RR-11 |
| HDS/材质是否为 M1 门禁 | README、90、91 | M1 只要求 V-01..V-05/V-09/V-13 与门控/降级；V-10..V-12 为 M2/C+D | HDS 不可用不得阻断 M1-C |
| “个人使用”是否降低安全要求 | 11、93 | 不降低；只降低商店审核/合规压力；上架重评 | 安全 P0 仍阻断 M2 |

---

## 4. 完整功能总表（215 项，按域）

### 4.0 阅读说明与文档链接

- 下表由 `00-feature-inventory.md` 逐行生成；ID 唯一且连续，215/215 覆盖。**状态列初始一律 `[ ]`**；本文不因“研究文档已写”而把功能标完成。
- **D/C 证据状态**：本表所有验收等级为 D 或 C 的功能，当前一律“未验收”（C 另需能力探测）；备注中的“待验证/真机/设备可能无”是缺口说明，不改变未验收状态。M1 P0 28 组与性能表逐行标注。
- **2026-11-12 组级状态**：M1-C E 级证据（F1-F7 + 集成）已覆盖部分功能；本文不逐行改 215 项功能状态，M1 P0 28 组的 E/D-C 状态以 §5.1 为准；D/C 仍按本节全局声明未验收，不标 `[x]`。
- “实现文档”列是当前 Phase R 的实现方案/API/验收说明所在文档；实现开始后，该列可追加代码/ADR 链接，但不得删除研究文档链接。
- “备注”保留 inventory 的关键依赖/边界；完整实现细节以域文档条目为准。
- 短链对应：`01`=`research/01-playback-engine.md`，`02`=`research/02-formats-codecs.md`，`03`=`research/03-video-render-sync.md`，`04`=`research/04-audio.md`，`05`=`research/05-subtitles.md`，`06`=`research/06-player-ui-gestures.md`，`07`=`research/07-media-library-files.md`，`08`=`research/08-network-sources.md`，`09`=`research/09-cast-background-pip.md`，`10`=`research/10-app-shell-adaptive.md`，`11`=`research/11-security-privacy.md`，`12`=`research/12-build-native.md`，`13`=`research/13-testing-accessibility-i18n.md`，`90`=`research/90-motion-design-system.md`，`91`=`research/91-visual-effects.md`，`92`=`research/92-performance.md`，`93`=`research/93-security-threat-model.md`，`94`=`research/94-test-matrix.md`。

> 4.1–4.19 为按域功能表；表头固定为：ID、功能、优先级、目标里程碑、验收等级、状态、实现文档、备注。状态初始 `[ ]`；D/C 无证据不得改 `[x]`。

### 4.1 播放内核与引擎路由（K-01..K-17，17 项）

**实现文档**: [01-playback-engine.md](research/01-playback-engine.md)（主责条目 §K-01..§K-17）。

| ID | 功能 | 优先级 | 目标里程碑 | 验收等级 | 状态 | 实现文档 | 备注 |
|---|---|---|---|---|---|---|---|
| K-01 | Engine A AVPlayer 默认引擎与生命周期 | P0 | M1-C | E | `[ ]` | [01](research/01-playback-engine.md) | `media.AVPlayer`；idle/initialized/prepared/playing/paused/completed/released；建源/切源/释放；错误回调；DRM/HDR 强制 A；API20 状态差异待验证；**D 子能力（Surface/后台/硬解/性能）未验收** |
| K-02 | EngineRouter 源探测与路由闸门 | P0 | M1-C | E | `[ ]` | [01](research/01-playback-engine.md) | 打开前探测协议/容器/编码/DRM/HDR/大小；A/B/C 能力闸门；未知源默认 A；探测失败交用户确认 |
| K-03 | MediaSource 抽象（FD/URL/headers/自定义 DataSource） | P0 | M1-C | E | `[ ]` | [01](research/01-playback-engine.md) | `createMediaSourceWithFd/Url/DataSource`；MediaSourceLoader @since 18；SMB/代理走自定义数据源；取消/背压。D 子能力（真实 SMB 和代理自定义数据源的读取吞吐与定位）未验收。 |
| K-04 | SurfaceLease/SurfacePool | P0 | M1-C | E | `[ ]` | [01](research/01-playback-engine.md) | 替代单例 Surface；**mini/full 同一根 XComponent/同一 lease；cast 不本地渲染；PiP 用当前页 lease pin；仅 preview 独立 lease**；XComponent 销毁/重建；PiP pin 另见 C-10；**D 子能力（旋转/多窗口/PiP Surface）未验收** |
| K-05 | PlaybackClock/AudioClock 主时钟 | P0 | M1-C | E | `[ ]` | [01](research/01-playback-engine.md) | 音频时间戳/延迟为主；无音频/音频失败用 steady clock；seek/切轨/路由/倍速/underrun 重锁；与 K-33 协同；**D 子能力（音频延迟/漂移真机）未验收** |
| K-06 | seek 管线与 generation 丢弃旧回调 | P0 | M1-C | E | `[ ]` | [01](research/01-playback-engine.md) | 拖动/精确 seek；flush/残帧；旧 generation 回调丢弃；seek 中暂停/恢复；关键帧/精确模式；**D 子能力（seek 时延/1000 次真机）未验收** |
| K-07 | 起播/暂停/恢复状态机 | P0 | M1-C | E | `[ ]` | [01](research/01-playback-engine.md) | 首帧、prepare、autoPlay、缓冲起播；来电/焦点中断恢复；错误后恢复；状态重复调用幂等。D 子能力（来电或其他应用争抢焦点、耳机或蓝牙切换、锁屏和后台返回时的暂停与恢复）未验收。 |
| K-08 | 音轨/字幕轨/视频轨切换原子性 | P0 | M1-C | E | `[ ]` | [01](research/01-playback-engine.md) | AVPlayer selectTrack；Native 引擎 flush；切轨后时钟/字幕重置；失败回滚；与 A-01/S-06 协同。D 子能力（真机切轨瞬态、蓝牙输出重新配置和 4K 码率切换）未验收。 |
| K-09 | 缓冲/队列/背压/underrun | P0 | M1-C | E | `[ ]` | [01](research/01-playback-engine.md) | AVPlayer buffering 回调；Native 队列/线程模型/背压；直播追赶；内存上限；低内存降级。D 子能力（真实弱网与直播的缓冲恢复、队列内存和功耗）未验收。 |
| K-10 | 错误码映射/重试/恢复/失败诊断 | P0 | M1-C | E | `[~]` | [01](research/01-playback-engine.md) | AVPlayer 错误码到用户文案/诊断；可重试分类；引擎回退；日志脱敏；与 G-15/T-08 协同。模拟器通过无法准备的本地文件错误卡、诊断入口及返回。D 子能力（真实断网、媒体服务退出与证书过期后的错误分类和恢复）未验收。 [K-10 主包复验](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/F1-engine-a.md#2026-11-23-k-10-本地准备失败与诊断) |
| K-11 | 硬解优先/软解回退/失败诊断 | P0 | M1-C/M1.5 | C | `[ ]` | [01](research/01-playback-engine.md) | AVPlayer 自动选择；Native 硬解失败降软解；OHCodec 实例/能力；真机 D 未验收；不得承诺全设备硬解 |
| K-12 | 能力探测与设备分级 | P0 | M1-C/M1.5 | C | `[ ]` | [01](research/01-playback-engine.md) | `OH_AVCodec_GetCapability`/`IsHardware`/`GetMaxSupportedInstances`；MIME/profile/level；API20 与 22/23 差异；缓存探测结果 |
| K-13 | SurfaceLoss/Flush/旋转恢复 | P0 | M1-C | E | `[ ]` | [01](research/01-playback-engine.md) | `OH_NativeWindow` 重建；清残帧；AVPlayer surface 切换；后台回前台；与 G-08/C-17 协同；**D 子能力（旋转/折叠/多窗口/PiP）未验收** |
| K-14 | 引擎回退/切源重启 UX | P0 | M1-C | E | `[ ]` | [01](research/01-playback-engine.md) | 不做运行时无缝 handoff；UI 明示短暂重启；保留进度；回退 A→B/C 的阶段闸门；与 G-15 协同。D 子能力（真实格式触发引擎回退后的画质、起播性能和音频恢复）未验收。 |
| K-15 | Engine B SystemNative（AVDemuxer+OHCodec） | P1 | M2 | D | `[~]` | [01](research/01-playback-engine.md) | 2026-11-22 Codex API 26 独立探针 v2 通过 11/11，其中 MP4 5/5。六个传统容器样本可读包和跳转到 0 ms，WMV、ASF、RMVB 返回无效轨道 MIME。独立连续视频探针 v1/v2 均通过 4/4，覆盖暂停恢复、定位、输入输出 EOS 和终止。独立 AAC Sink v5 通过 2/2，Decode v5 通过 3/3，定位后 25 对 PTS 一致。独立音画探针 v3 经 API 26 验证 24 帧、音频尾帧及 EOS。`c83db18b` 验证独立 XComponent 视频的持帧停止、换窗与前后实际末帧。2026-11-26 隔离签名包 `be00a383` 验证 Engine A 释放、原生本地 44.1 kHz 双声道 AAC 播放、暂停继续、自然结束、主动停止和回切首帧。目标限本地与 HTTP 传统容器。生产路由、其它格式及真机 D 待验。[S-04 / K-15 探针](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/S04-K15-native-probe-20261122.md) · [XComponent 视频复验](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/S04-K15-native-probe-20261122.md#xcomponent-画布与换窗探针) · [本地 AAC 结束与切换](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/artifacts/k15-aac-tail-accounting-be00a383/verification.json) |
| K-16 | Engine C NetworkNative（FFmpeg AVIO+OHCodec） | P1 | M2 | D | `[~]` | [01](research/01-playback-engine.md) | FFmpeg LGPL demux + libcurl；**SMB（M2）；RTSP/RTMP（M3）**；硬解直连 OHCodec；吞吐/延迟真机 D；RTMP 见 N-14 P2。2026-11-22 Codex 完成可选 SMB AVIO 的 FFmpeg 9 宿主读包、选流和定位，双 ABI SDK 链接与截止时间复验通过。完整解码、音频输出和真实 NAS 待验。[K-16 验证](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/K16-networkdemux-20261122.md) |
| K-17 | DRM/CENC 路由与能力边界 | P2 | M3 | C | `[ ]` | [01](research/01-playback-engine.md) | `@ohos.multimedia.drm`；AVPlayer `setDecryptionConfig`；Native 引擎不做 DRM；个人使用不承诺 Widevine/PlayReady 等 |

### 4.2 格式、容器、编码与 HDR（K-18..K-29，12 项）

**实现文档**: [02-formats-codecs.md](research/02-formats-codecs.md)（主责条目 §K-18..§K-29）。

| ID | 功能 | 优先级 | 目标里程碑 | 验收等级 | 状态 | 实现文档 | 备注 |
|---|---|---|---|---|---|---|---|
| K-18 | 容器/格式矩阵与 AVPlayer 边界 | P0 | M1-C/M1.5 | C | `[ ]` | [02](research/02-formats-codecs.md) | SDK 注释 AVPlayer 视频 MP4/MPEG-TS/MKV 与 HLS；DASH 在码率/切轨 API 有引用但边界待验证；HTTP-FLV 见多码率源；AVI/WMV/RMVB/FLV/ASF/VOB 走 B/C；逐设备探测 |
| K-19 | 视频编码矩阵 | P0 | M1-C/M1.5 | C | `[ ]` | [02](research/02-formats-codecs.md) | H.264/H.265/VVC/VP9/AV1/MPEG2/4/VC1/WMV3/RV40/AVS3；像素格式 NV12/RGBA1010102 等；OHCodec 无 P010（P010 仅 NativeBuffer/PixelMap 另测）；MIME 存在不等于设备有解码器；API23 新增项需门控 |
| K-20 | 音频编码矩阵 | P0 | M1-C/M1.5 | C | `[ ]` | [02](research/02-formats-codecs.md) | AAC/MP3/AC3/EAC3/DTS/TrueHD/FLAC/ALAC/APE/Opus/Vorbis/WMA/AudioVivid；AVPlayer 音频容器 M4A/AAC/MP3/OGG/WAV/FLAC/AMR/APE；AC3/EAC3 MIME @22、DTS/TrueHD @23；API20 设备可能无 |
| K-21 | 10bit/4K60/AV1/VP9/VVC 能力探测与回退 | P0 | M1-C/M1.5 | C | `[ ]` | [02](research/02-formats-codecs.md) | 分辨率/帧率/profile/level/实例；回退软解/降分辨率/换引擎；真机 D 未验收；模拟器只验 1080p30 H.264 |
| K-22 | HDR10/HLG 识别、元数据与回退 | P0 | M1-C/M1.5 | C | `[ ]` | [02](research/02-formats-codecs.md) | AVPlayer HDR 能力；`preferredHdr`；SDR tone map/直通；显示亮度/色彩；真机 D 未验收 |
| K-23 | HDR Vivid 路由 | P1 | M2 | C | `[ ]` | [02](research/02-formats-codecs.md) | `OH_MD_KEY_VIDEO_IS_HDR_VIVID` @11；强制 AVPlayer；设备/显示链路；Native 不承诺；真机 D 未验收 |
| K-24 | HDR10+/DV 选择性支持 | P1 | M2 | C | `[ ]` | [02](research/02-formats-codecs.md) | 仅在 AVPlayer/设备支持时；不做全 Dolby Vision Profile；HDR10+ 解码器边界待验证 |
| K-25 | 不支持格式提示/能力矩阵/claims 口径 | P0 | M1-C | E | `[ ]` | [02](research/02-formats-codecs.md) | 不宣称“全格式”；UI 给出原因/替代；与 T-07/T-10 口径一致；错误码到文案 |
| K-26 | faststart/moov/索引/分片容器怪例 | P0 | M1-C | E | `[ ]` | [02](research/02-formats-codecs.md) | MP4 moov 末尾、MKV cues、TS 拼接、HLS 分片；seek 可用性探测；损坏文件容错。D 子能力（真实网络无 Range 与慢盘条件下的容器定位、错误提示和内存表现）未验收。 |
| K-27 | AVS3 解码/播放 | P2 | M3 | C | `[ ]` | [02](research/02-formats-codecs.md) | 架构基线默认 P2；低价值/高成本；仅探测到设备/库支持时展示；不进入 M1/M2 |
| K-28 | ISO/BDMV 镜像播放 | P2 | M3 | C | `[ ]` | [02](research/02-formats-codecs.md) | 需 demux/导航/加密边界；个人使用不承诺；与 360 同属长尾 |
| K-29 | 360/VR 投影与视角 | P2 | M3 | C | `[ ]` | [02](research/02-formats-codecs.md) | GLES 后处理/陀螺仪/触控视角；设备能力；M1/M2 不做 |

### 4.3 视频渲染、同步与帧调度（K-30..K-35，6 项）

**实现文档**: [03-video-render-sync.md](research/03-video-render-sync.md)（主责条目 §K-30..§K-35）。

| ID | 功能 | 优先级 | 目标里程碑 | 验收等级 | 状态 | 实现文档 | 备注 |
|---|---|---|---|---|---|---|---|
| K-30 | NativeWindow direct surface 零拷贝 | P1 | M2 | D | `[ ]` | [03](research/03-video-render-sync.md) | `external_window.h`；NativeImage/GLES 仅 SDR/非 DRM/非 HDR 后处理；真机 D 未验收 |
| K-31 | RenderOutputBufferAtTime 帧调度 | P1 | M2 | D | `[ ]` | [03](research/03-video-render-sync.md) | 渲染时间戳/VSync；迟到帧丢弃；与 AudioClock 对齐；真机 D 未验收 |
| K-32 | VSync/DisplaySoloist/VRR/24p cadence | P1 | M2 | D | `[ ]` | [03](research/03-video-render-sync.md) | `native_display_soloist`；60/120Hz；24p 3:2；真机 D 未验收 |
| K-33 | A/V 同步漂移与音频时钟对齐 | P0 | M1-C/M1.5 | E | `[ ]` | [03](research/03-video-render-sync.md) | `GetAudioTimestampInfo`/`GetLatency`；漂移阈值；无音频 fallback；真机音频延迟 D 未验收 |
| K-34 | HDR 元数据/CSC/tone mapping | P1 | M2 | C | `[ ]` | [03](research/03-video-render-sync.md) | HDR10/HLG/Vivid 元数据；CSC 矩阵；显示能力；Native 仅 SDR；真机 D 未验收 |
| K-35 | GLES/NativeImage 后处理 | P2 | M3 | D | `[ ]` | [03](research/03-video-render-sync.md) | 锐化/色彩/360；性能/功耗；默认关闭；与 V-12 视觉特效边界 |

### 4.4 音频管线、音轨与音效（A-01..A-14，14 项）

**实现文档**: [04-audio.md](research/04-audio.md)（主责条目 §A-01..§A-14）。

| ID | 功能 | 优先级 | 目标里程碑 | 验收等级 | 状态 | 实现文档 | 备注 |
|---|---|---|---|---|---|---|---|
| A-01 | 音轨发现/切换/记忆 | P0 | M1-C | E | `[ ]` | [04](research/04-audio.md) | AVPlayer TrackDescription；按文件记忆；切换失败回滚；与 K-08 协同；无障碍标签。D 子能力（真实多音轨片源的连续切换听感、播放回显和重启后的轨道恢复）未验收。 |
| A-02 | OHAudio 渲染管线（NORMAL/FAST） | P1 | M2 | D | `[~]` | [04](research/04-audio.md) | `native_audiorenderer.h`；采样率/声道/PCM；FAST 低延迟限制；倍速/Sonic；真机 D 未验收。2026-11-26 Codex 的隔离探针在 48 kHz 请求 FAST，SDK 实际回报 NORMAL。自然结束和普通 Stop 已验证。FAST 实际生效、Sonic 及真机性能待验。[原生路由复验](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/S04-K15-native-probe-20261122.md#fast-请求与实际音频路由复验) |
| A-03 | 采样率/声道/PCM 协商与 downmix | P1 | M2 | D | `[~]` | [04](research/04-audio.md) | 设备支持范围；重采样；声道映射；AudioVivid 边界；真机 D 未验收。2026-11-26 Codex 在隔离候选接入 44.1 kHz 立体声转换，经宿主和独立签名构建复验。M0 原生渲染器以 48 kHz 交付 98082 个双声道帧，另验普通 Stop。5.1 实际声道布局、生产播放器与真机听感待验。[转换复验](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/artifacts/a03-stereo-native-efc81948/verification.json) |
| A-04 | 音频焦点/中断状态机 | P0 | M1-C/M1.5 | E | `[ ]` | [04](research/04-audio.md) | `audioInterrupt`；来电/其他应用；暂停/降低音量/恢复；Native 自建状态机；真机 D 未验收 |
| A-05 | 耳机/蓝牙/路由变化 | P0 | M1-C/M1.5 | D | `[ ]` | [04](research/04-audio.md) | 拔出暂停/切换；A2DP/LE Audio；设备差异；真机 D 未验收 |
| A-06 | 音量/静音控制 | P0 | M1-C | E | `[ ]` | [04](research/04-audio.md) | 系统音量 vs 播放器增益；手势联动；静音状态；与 G-05 协同。D 子能力（扬声器、耳机、蓝牙与 HDMI 的音量曲线、应用独立音量及蓝牙绝对音量）未验收。 |
| A-07 | EQ | P1 | M2 | D | `[ ]` | [04](research/04-audio.md) | 系统 EQ/AudioSuite 或自建；频段/预设；真机听感；不夸大声学效果 |
| A-08 | 音频延迟校准 | P1 | M2 | D | `[ ]` | [04](research/04-audio.md) | 蓝牙延迟；手动校准；与字幕/画面同步；真机 D 未验收 |
| A-09 | 音量增强 | P1 | M2 | D | `[ ]` | [04](research/04-audio.md) | 限幅/削波保护；系统能力；不做失真宣传 |
| A-10 | 夜间模式/DRC | P1 | M2 | D | `[ ]` | [04](research/04-audio.md) | 动态范围压缩；对白增强；真机听感；可关闭 |
| A-11 | EAC3/AC3 直通实验 | P1 | M2 | C | `[ ]` | [04](research/04-audio.md) | HDMI/eARC 设备能力；系统直通 API 待验证；失败回 PCM；不承诺 |
| A-12 | AudioVivid 解码/输出 | P2 | M3 | C | `[ ]` | [04](research/04-audio.md) | `OH_AVCODEC_MIMETYPE_AUDIO_VIVID` @11；设备/输出链路；不承诺 |
| A-13 | 后台/息屏音频播放 | P0 | M1-C/M1.5 | D | `[ ]` | [04](research/04-audio.md) | 连续任务 + AVSession；音频焦点；锁屏控制；真机 D 未验收；与 C-08/C-11 协同 |
| A-14 | 音乐模式（音频库/播放页） | P2 | M3 | E | `[ ]` | [04](research/04-audio.md) | 纯音频 UI/封面/歌词边界；复用播放器；M3。D 子能力（真机纯音频后台和锁屏控制、耳机键与蓝牙操作及切歌音质）未验收。 |

### 4.5 字幕系统（S-01..S-17，17 项）

**实现文档**: [05-subtitles.md](research/05-subtitles.md)（主责条目 §S-01..§S-17）。

| ID | 功能 | 优先级 | 目标里程碑 | 验收等级 | 状态 | 实现文档 | 备注 |
|---|---|---|---|---|---|---|---|
| S-01 | SRT/VTT 文本字幕解析/渲染 | P0 | M1-C | E | `[ ]` | [05](research/05-subtitles.md) | 时间轴/重叠/转义；VTT cue 设置；独立渲染层；SRT 性能预算。D 子能力（真机字体显示与字幕层合成的渲染开销）未验收。 |
| S-02 | ASS/SSA 基础解析/渲染 | P0 | M1-C | E | `[ ]` | [05](research/05-subtitles.md) | 对话/基础样式；复杂特效走 libass P1；样式降级；性能预算 |
| S-03 | SMI/SUB best-effort | P0 | M1-C | E | `[ ]` | [05](research/05-subtitles.md) | 编码/时间轴兼容；失败提示；不承诺全部变体；与 S-04 协同 |
| S-04 | 字幕编码识别 | P0 | M1-C | E | `[ ]` | [05](research/05-subtitles.md) | UTF-8/UTF-16/GBK/Big5/Shift-JIS/BOM；BOM/启发式/用户手选；乱码修复 |
| S-05 | 外挂字幕自动匹配 | P0 | M1-C | E | `[ ]` | [05](research/05-subtitles.md) | 同名/语言后缀/目录；多候选排序；隐私目录不扫；与 L-14 协同 |
| S-06 | 内嵌字幕轨发现/选择 | P0 | M1-C | E | `[~]` | [05](research/05-subtitles.md) | a8965133 验证外挂 SRT 避让，a47dd483 补验本地 MP4 外挂和 MKV #3 中文字幕。诊断包复验 MKV 中英文单轨画面，SDK 拒绝关闭并恢复 #3。11b70998 普通包确认隐藏 #3 与重选后恢复文字。普通包英文、原生取消、MP4 内嵌、HLS/DASH、双轨及无轨待验。D 子能力（真机内嵌字幕轨在暂停、定位和倍速时的选择回显与字幕更新）未验收。[S-06 普通包 v2 复验](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/F3-subtitles.md#s-06-mkv-隐藏后重选-v2) |
| S-07 | 字幕延迟调整与记忆 | P0 | M1-C | E | `[ ]` | [05](research/05-subtitles.md) | ±ms 步进；按文件记忆；与音频延迟区分；快捷复位 |
| S-08 | 字幕样式/字体/字号/颜色/描边/阴影/背景 | P0 | M1-C | E | `[ ]` | [05](research/05-subtitles.md) | 全局/文件级；系统字体限制；预设；可读性；与 V-09 主题协同 |
| S-09 | 字幕位置/安全区/行数/防重叠 | P0 | M1-C | E | `[ ]` | [05](research/05-subtitles.md) | 安全区/刘海/手势区；双字幕布局；防遮挡；与 G-11 协同。D 子能力（折叠与多窗口的字幕安全区、PiP 中的字幕隐藏）未验收。 |
| S-10 | 双字幕 | P0 | M1-C/M1.5 | E | `[ ]` | [05](research/05-subtitles.md) | 主/副字幕轨；上下布局；双 ASS 性能；按文件记忆；与 S-11 协同。D 子能力（双 ASS 同时渲染的真机帧耗时和内存）未验收。 |
| S-11 | 字幕轨/延迟/样式按文件记忆 | P0 | M1-C | E | `[ ]` | [05](research/05-subtitles.md) | RDB/preferences；文件指纹；迁移；隐私锁 |
| S-12 | PGS/VobSub 位图字幕 | P1 | M2 | E | `[~]` | [05](research/05-subtitles.md) | 位图解码、缓存与缩放。API 26 模拟器的普通包 `c6a320c4` 和 `4ccd5732` 分别验证外挂 PGS 和 VobSub。`f303a4c9` 复验两种格式的半透明叠加、空档和回跳，以及取消配对后保留原轨。缓存规模、内嵌位图和 D 子能力（真机解码、缩放、叠加的帧耗时与内存）未验收。[半透明复验](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/F3-subtitles.md#s-12-主包外挂位图半透明复验) |
| S-13 | TTML | P1 | M2 | E | `[~]` | [05](research/05-subtitles.md) | 2026-11-16 **E 子范围 PASS_WITH_NOTES（独立复核 4 轮，无 P0/P1）**：`<p begin/end/dur>`、`<br/>`、实体；样式/区域忽略并标注；HAP `76ecfb14…`，3 图；demo 3 cues/1.7s 显示/恶意 DOCTYPE+ENTITY 拒绝。**完整 XML/CDATA/嵌套 p/嗅探边界/固定 30fps/样式区域未实现**。D 子能力（真机 DASH 分段 TTML 的能力识别及不支持提示）未验收。 v2 显式时间终点通过 11 项宿主检查。普通包 `c6a320c4` 的本地 TTML 在 1.250 s 显示两行，在 2.041 s 已清除。1.750 s 精确边界仍待设备取帧。[S-13 时间窗画面](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/M2-ttml.md#s-13-本地-ttml-时间窗画面) |
| S-14 | 完整 ASS/libass/字体子集 | P1 | M2 | D | `[~]` | [05](research/05-subtitles.md) | 无 fontconfig 独立探针完成双 ABI 构建与 API 26 x86_64 模拟器合成渲染。独立构建核对双 ABI 公开导出。API 26 的独立应用 v2 复验 Worker、PixelMap 字节一致、应用画布和 Stop。生产接入、字体访问、真机性能 D 与发行待验，G-T2 保持 OPEN。[S-14 公开符号复验](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/F3-subtitles.md#s-14-公开符号复验) · [S-14 应用复验](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/F3-subtitles.md#s-14-应用-worker-与-pixelmap-复验) |
| S-15 | 字幕搜索/下载 | P1 | M2 | D | `[ ]` | [05](research/05-subtitles.md) | 第三方源/API 合规；匹配/评分；隐私；待验证 |
| S-16 | 弹幕 | P2 | M3 | E | `[ ]` | [05](research/05-subtitles.md) | 弹幕源/渲染/屏蔽；性能；版权边界；M3。D 子能力（真机高密度弹幕的滚动流畅度、内存及与字幕和控制栏的遮挡）未验收。 |
| S-17 | AI 字幕翻译 | P2 | M3 | C | `[ ]` | [05](research/05-subtitles.md) | 端侧/云 API；隐私；成本；不默认上传；不承诺准确率 |

### 4.6 播放控制（P-01..P-18，18 项）

**实现文档**: [06-player-ui-gestures.md](research/06-player-ui-gestures.md)（主责条目 §P-01..§P-18）。

| ID | 功能 | 优先级 | 目标里程碑 | 验收等级 | 状态 | 实现文档 | 备注 |
|---|---|---|---|---|---|---|---|
| P-01 | 播放/暂停与中央 OSD | P0 | M1-C | E | `[ ]` | [06](research/06-player-ui-gestures.md) | 单击/双击；状态同步；错误态；无障碍；与 G-01/G-03 协同。D 子能力（真机音频焦点打断、蓝牙耳机及锁屏和后台返回时的播放状态同步）未验收。 |
| P-02 | 进度条拖动/点击/精确 seek | P0 | M1-C | E | `[~]` | [06](research/06-player-ui-gestures.md) | 2026-11-23，4fe3fbfa 验证可见滑尺点击单次提交，bdf6cd3a 验证普通包可见滑块拖动单次提交。D 子能力（长 GOP 与网络片源的定位精度和耗时）未验收。[P-02 普通签名包滑尺拖动](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/F2-player-ui.md#p-02-普通签名包滑尺拖动) |
| P-03 | 倍速 0.25-4x 预设/微调 | P0 | M1-C | E | `[ ]` | [06](research/06-player-ui-gestures.md) | AVPlayer speed；Native 时钟；音调；范围边界；与 A-02 协同。D 子能力（0.25x 与 4x 连续播放时的音调和音画同步）未验收。 |
| P-04 | 音调校正/时间伸缩 | P0 | M1-C/M1.5 | E | `[ ]` | [06](research/06-player-ui-gestures.md) | Sonic/系统能力；0.25x/4x 质量；真机听感 D 未验收 |
| P-05 | 长按临时倍速 | P0 | M1-C | E | `[ ]` | [06](research/06-player-ui-gestures.md) | 手势冲突；松开恢复；HUD；无障碍替代；与 G-03 协同。D 子能力（真机按住、滑出和松手时的触控响应与手势冲突）未验收。 |
| P-06 | 倍速记忆（文件/全局） | P0 | M1-C | E | `[ ]` | [06](research/06-player-ui-gestures.md) | 按文件/目录；恢复策略；重置入口；与 L-11 协同 |
| P-07 | A-B 循环 | P0 | M1-C | E | `[~]` | [06](research/06-player-ui-gestures.md) | 2026-11-12 **E 通过（F10a）**：设 A/设 B/清除、A<B≥0.5s 校验、到 B 回 A、进度条标记/高亮、切源清除；仅 duration>0 可定位源启用。D：直播/未知时长未实测，D 未签收。详见 [F10a-advanced-controls.md](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/F10a-advanced-controls.md) §3.1 |
| P-08 | 逐帧/单帧步进 | P0 | M1-C/M1.5 | E | `[ ]` | [06](research/06-player-ui-gestures.md) | AVPlayer seek 精度；Native 帧步进；硬解 D 未验收 |
| P-09 | 章节解析/导航 | P0 | M1-C | E | `[ ]` | [06](research/06-player-ui-gestures.md) | MP4/MKV 章节；跳转列表；无章节降级；与 L-05 协同。D 子能力（真机大文件和远程片源的章节读取与跳转耗时）未验收。 |
| P-10 | 断点续播/继续观看 | P0 | M1-C | E | `[ ]` | [06](research/06-player-ui-gestures.md) | 进度阈值；完成判定；多文件；隐私锁；与 L-08 协同。D 子能力（真机杀进程后的续播位置准确性，以及多窗口写入时按媒体匹配并保留最新进度）未验收。 |
| P-11 | 完成行为（询问/连播/循环/停住/退出） | P0 | M1-C | E | `[~]` | [06](research/06-player-ui-gestures.md) | 4565f332 验证询问取消，4de089af 验证完成策略优先级，a47dd483 验证单集自然结束后回到播放，bdf6cd3a 验证本地列表询问到期接续、尾项停止与列表循环回首。D 子能力（真机完成后自动切集的画面恢复与后台完成行为）未验收。[P-11 询问到期与列表循环](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/M2-playlist.md#p-11-询问到期与列表循环主包复验) |
| P-12 | 跳过片头/片尾 | P1 | M2 | E | `[~]` | [06](research/06-player-ui-gestures.md) | 2026-11-17，早期安装分别留存手动标记、提示、全局开关、重启后提示和跳过画面。签名包 `4ea51c5f` 留存撤销结果。API 26 普通包 `b28ab668` 通过 `TC-P12-001`。片头及片尾撤销、标记冷启保留、顺序列表超时续播已观察。2026-11-26 主线独立签名包 `2aff4ada` 复验自然进入片尾和超时后音频续播。同一签名包复验单条目默认停止后的片尾撤销并回到原视频。第 19 轮代码复核无 P0/P1，当日引擎重建版 `a52477c8` 未签名，未装机。关闭处理和旧 fd 释放仍有 P2 记录。A-B 开启时拒绝跳过，条目重建可能丢失按 itemId 保存的标记。自动识别列为 M3 研究，验证真实剧集中的识别准确性。剧集继承待实现。D 子能力（M2 真机多段片头的手动标记与跳过边界）未验收。[P-12 正式复验](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/M2-skip.md#2026-11-23-tc-p12-001-主包正式复验) · [当前主线续播](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/artifacts/p12-b83-natural-expiry-2aff4ada/verification.json) · [单条目撤销](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/artifacts/p12-b83-single-stop-undo-2aff4ada/verification.json) · [历史截图与安装归属](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/M2-skip.md#3-历史设备截图与安装归属) |
| P-13 | 拖动预览/缩略图 seek | P1 | M2 | E | `[~]` | [06](research/06-player-ui-gestures.md) | 2026-11-17 **E 子范围代码实现+独立静态复核 3 轮无 P0/P1；unsigned HAP `b601241d…`（源码 `b3c613d2…`），无签名凭据未安装/未设备验证；D 性能未验收，不整项签收**：本地库文件 AVImageGenerator 独立 fd、150ms 防抖、单请求合并、latest target/token、1000ms 桶 LRU 12、页面接收确认、最近两帧保护、关闭延迟 1s 释放；网络/rawfile 无预览；P2 固定延迟非严格节点生命周期证明。2026-11-22，17:05 签名包验证本地合成片拖动期间显示缩略图，松手定位完成。网络来源待验。D 子能力（真机连续拖动时的缩略图解码延迟、缓存内存和并行提取压力）未验收。[G-20、P-13、P-14 复验](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/G20-player-regression-20261122.md) |
| P-14 | 截图/截帧 | P1 | M2 | E | `[~]` | [06](research/06-player-ui-gestures.md) | 2026-11-17 **文件保存子范围代码实现+静态复核 2 轮无 P0/P1；unsigned HAP `a1948368…`（源码 `03a49f42…`），无签名凭据未安装/未设备验证；不整项签收**：XComponent Surface 截帧（不含 OSD/字幕）、cache PNG、DocumentViewPicker 保存、取消/未就绪/失败提示、中英文资源、无新增权限；P2 失败目标文件残留、生命周期边界；相册 SaveButton/DRM/secure/HDR/OSD 合成/隐私锁/旋转元数据未覆盖。2026-11-22，17:05 签名包通过系统选择器保存合成片 PNG 文件的 E 复验。D 子能力（真机 4K/HDR、旋转和连续截帧的 Surface 内容，以及 DRM/secure 保护行为）未验收。[G-20、P-13、P-14 复验](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/G20-player-regression-20261122.md) |
| P-15 | 书签 | P1 | M2 | E | `[~]` | [06](research/06-player-ui-gestures.md) | 当前主工程签名包 `93d6e76d` 通过 `TC-P15-001`。冷启后继续观看与书签分别定位，备注、系统导出和删除后空态已验证。失败注入、URL 碰撞、上限与性能待验。 [P-15 正式复验](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/M2-bookmarks.md#8-2026-11-26-当前主工程正式复验) |
| P-16 | 睡眠定时 | P0 | M1-C/M1.5 | E | `[~]` | [06](research/06-player-ui-gestures.md) | 2026-11-12 **E 通过（F10a）**：15/30/60/90/自定义 1–720 分钟；单调 uptime deadline；倒计时 chip/Toast；到点 3s 渐弱→pause→恢复音量；取消；暂停/后台保留、回前台补算。后台/息屏 D 未验收。详见 F10a §3.4 |
| P-17 | 保持亮屏 | P0 | M1-C | E | `[~]` | [06](research/06-player-ui-gestures.md) | 2026-11-12 **E 通过（F10a）**：播放且前台/窗口可见时 setWindowKeepScreenOn(true)；暂停/结束/退出/后台/不可见/纯音频释放；设置开关；AppStorage 记忆。真实熄屏/省电策略 D 未验收。详见 F10a §3.5 |
| P-18 | 录制/GIF | P2 | M3 | D | `[ ]` | [06](research/06-player-ui-gestures.md) | 屏幕录制/转码；DRM 禁止；性能/存储；M3 |

### 4.7 手势与播放器 UI（G-01..G-20，20 项）

**实现文档**: [06-player-ui-gestures.md](research/06-player-ui-gestures.md)（主责条目 §G-01..§G-20）。

| ID | 功能 | 优先级 | 目标里程碑 | 验收等级 | 状态 | 实现文档 | 备注 |
|---|---|---|---|---|---|---|---|
| G-01 | 播放器布局/OSD 自动隐藏 | P0 | M1-C | E | `[ ]` | [06](research/06-player-ui-gestures.md) | 全屏/OSD/自动隐藏/无障碍；**M1-C 只验全屏；mini 行为依赖 G-24（P1/M2），D 子能力（折叠/多窗口/真机手感）未验收**；与 V-03 协同 |
| G-02 | 控制栏/缓冲/加载态 | P0 | M1-C | E | `[ ]` | [06](research/06-player-ui-gestures.md) | 播放/暂停/进度/时间/缓冲；错误/加载；状态机；与 V-05 协同。D 子能力（真实弱网首帧等待和中途缓冲恢复时的控件状态）未验收。 |
| G-03 | 单击/双击手势 | P0 | M1-C | E | `[ ]` | [06](research/06-player-ui-gestures.md) | 双击播放/暂停；单击 OSD；手势冲突；与 P-01 协同。D 子能力（真机单击显隐的响应、双击误触及与系统手势的冲突）未验收。 |
| G-04 | 横滑 seek + HUD | P0 | M1-C | E | `[ ]` | [06](research/06-player-ui-gestures.md) | 方向/阈值/加速度；HUD；与进度条同步；与 V-04 协同。D 子能力（真机横滑跟手性、定位误差及与边缘返回的协调）未验收。 |
| G-05 | 竖滑亮度/音量 + HUD | P0 | M1-C | E | `[ ]` | [06](research/06-player-ui-gestures.md) | 左亮度/右音量；系统权限；边界；HUD；**D 子能力（真机亮度/音量/触控）未验收**；与 A-06 协同 |
| G-06 | 捏合缩放/平移画面 | P0 | M1-C | E | `[ ]` | [06](research/06-player-ui-gestures.md) | 缩放/位移/双击复位；与裁剪/旋转；性能。D 子能力（真机 Surface 缩放平移、旋转后画面恢复及 4K 播放开销）未验收。 |
| G-07 | 触摸锁 | P0 | M1-C | E | `[~]` | [06](research/06-player-ui-gestures.md) | 锁定控制；解锁手势；与屏幕锁定区分；防误触。`TC-G07-001` 在 API 26 普通包验证底栏锁定、拦截点击与滑动并解锁恢复。D 子能力（真机触摸锁的误触拦截与单手解锁）未验收。 [G-07 触摸锁复验](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/F2-player-ui.md#2026-11-23-g-07-普通播放页触摸锁) |
| G-08 | 屏幕锁定/方向锁 | P0 | M1-C | E | `[ ]` | [06](research/06-player-ui-gestures.md) | 方向锁定；系统旋转；全屏/迷你；折叠；与 K-13/C-17 协同。D 子能力（折叠、分屏与悬浮窗切换时的方向锁和 Surface 恢复）未验收。 |
| G-09 | 边缘防误触 | P0 | M1-C | E | `[ ]` | [06](research/06-player-ui-gestures.md) | 边缘手势区；系统返回；安全区；可配置；与 G-11 协同。D 子能力（曲面屏和折叠屏边缘的误触拦截与系统返回）未验收。 |
| G-10 | 画面比例/裁剪/旋转/缩放预设 | P0 | M1-C | E | `[ ]` | [06](research/06-player-ui-gestures.md) | 适应/填充/16:9/4:3/原始/自定义；旋转 90°；记忆。D 子能力（真机 Surface 裁剪、缩放与四向旋转，以及 HDR 旋转色偏）未验收。 |
| G-11 | 安全区/刘海/挖孔适配 | P0 | M1-C | E | `[ ]` | [06](research/06-player-ui-gestures.md) | 沉浸式/避让；横屏；折叠；字幕安全区；与 S-09 协同。D 子能力（刘海、挖孔、折叠铰链与多窗口下的控件和字幕避让）未验收。 |
| G-12 | 单手模式 | P0 | M1-C | E | `[ ]` | [06](research/06-player-ui-gestures.md) | 控件下移/缩小；手势可达；平板不启用。D 子能力（真机单手模式下大字体控件的拇指可达性和遮挡）未验收。 |
| G-13 | 无障碍布局/焦点顺序 | P0 | M1-C | E | `[ ]` | [06](research/06-player-ui-gestures.md) | 焦点/读屏/大字体；控件语义；键盘；与 T-03/T-04 协同。D 子能力（真机读屏时的播放器焦点顺序、面板切换和重复播报）未验收。 |
| G-14 | 媒体信息/统计面板 | P0 | M1-C | E | `[ ]` | [06](research/06-player-ui-gestures.md) | 编解码/分辨率/码率/HDR/帧率/丢帧/缓冲；诊断导出；与 T-08 协同。D 子能力（真机长时间播放时的码率、丢帧和缓冲统计准确性）未验收。 |
| G-15 | 空态/错误态/重试/诊断 | P0 | M1-C | E | `[ ]` | [06](research/06-player-ui-gestures.md) | 分类错误；重试/换引擎；复制诊断；无网络/权限；与 K-10 协同。D 子能力（真实断网、DNS 或 TLS 失败后的提示分类和重试表现）未验收。 |
| G-16 | 播放列表/队列 UI | P0 | M1-C | E | `[~]` | [06](research/06-player-ui-gestures.md) | 2026-11-23，3a8fd007 验证本地当前项删除、文本筛选后拖动、恢复入口和清空后的空态。多选和万项设备负载待验。D 子能力（真机连续切集、Surface 恢复与万项队列滚动响应）未验收。[L-12 队列编辑与恢复](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/M2-playlist.md#l-12-队列编辑与冷启恢复) |
| G-17 | 字幕/音轨/倍速/投屏/PiP 入口 | P0 | M1-C | E | `[ ]` | [06](research/06-player-ui-gestures.md) | 面板层级；状态回显；不可用置灰；无障碍；与 S/A/C 协同。D 子能力（投屏、PiP 和切轨时的入口状态回显及失败恢复）未验收。 |
| G-18 | 分享/Open With UI | P0 | M1-C | E | `[ ]` | [06](research/06-player-ui-gestures.md) | 系统分享；文件/链接；深链；隐私；无 DRM 绕过；与 G-27/X-12 协同。D 子能力（系统分享与打开方式的跨应用行为及 DRM 源限制）未验收。 |
| G-19 | 触觉/音效反馈 | P1 | M2 | E | `[~]` | [06](research/06-player-ui-gestures.md) | 0cd691a5 已验触觉关闭后的持久化、传输与 L 锁定，e9ff9cf0 补验音效开关、锁定与解锁的 SDK SoundPool 回调。后续 G-07 已验普通包的触控锁入口。D 子能力（真机触觉与音效的强度、静音或低电量降级及重复触发）未验收。[G-19 播放反馈](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/G19-haptics-20261122.md) |
| G-20 | 外接键盘/手柄快捷键 | P1 | M2 | D | `[~]` | [06](research/06-player-ui-gestures.md) | 2026-11-22 Codex API 26 模拟器验证 More 焦点、Enter/空格关闭、左右键及 Shift 跳转。外接键盘/手柄、读屏与 2in1 窗口 D 待验。[G-20、P-13、P-14 复验](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/G20-player-regression-20261122.md) |

### 4.8 媒体库、文件与元数据（L-01..L-21，21 项）

**实现文档**: [07-media-library-files.md](research/07-media-library-files.md)（主责条目 §L-01..§L-21）。

| ID | 功能 | 优先级 | 目标里程碑 | 验收等级 | 状态 | 实现文档 | 备注 |
|---|---|---|---|---|---|---|---|
| L-01 | DocumentViewPicker 文件导入 | P0 | M1-C | E | `[ ]` | [07](research/07-media-library-files.md) | `@ohos.file.picker`；视频/音频/字幕；多选；URI；模拟器 Picker 行为待验证 |
| L-02 | PhotoViewPicker/AudioViewPicker 导入 | P0 | M1-C/M1.5 | E | `[ ]` | [07](research/07-media-library-files.md) | photoAccessHelper；不申请 READ_IMAGEVIDEO/READ_AUDIO；复制沙箱。D 子能力（真实相册 4K/HEVC 视频与音频的 URI 读取授权及跨重启表现）未验收。 |
| L-03 | PhotoPickerComponent 内嵌选择 | P0 | M1-C/M1.5 | E | `[ ]` | [07](research/07-media-library-files.md) | `@ohos.file.PhotoPickerComponent`；API/设备限制待验证；无权限方案。D 子能力（真机万项相册滑动、视频预览、折叠和平板布局及 2in1 鼠标多选）未验收。 |
| L-04 | 持久 URI 与沙箱复制 | P0 | M1-C | E | `[ ]` | [07](research/07-media-library-files.md) | `FILE_ACCESS_PERSIST`；Picker URI 跨重启不保证；复制策略/配额/校验 |
| L-05 | 元数据提取 | P0 | M1-C | E | `[ ]` | [07](research/07-media-library-files.md) | AVMetadataExtractor；时长/分辨率/编码/封面；失败降级；与 G-14 协同。D 子能力（真机提取 4K/HEVC/10-bit 和损坏文件元数据的耗时）未验收。 |
| L-06 | 缩略图/封面生成 | P1 | M2 | E | `[~]` | [07](research/07-media-library-files.md) | 2026-11-22 **E 子范围 PASS_WITH_NOTES**。签名包 7a8a3f6d 的 API 26 模拟器通过系统导入、视频列表与海报、重新生成、海报滚动回显及 MP3 内嵌封面。宿主 18、13、5 项通过，ENOSPC P1 复审闭环。D 子能力（大库与存储压力、并发解码、内存峰值和 10-bit/HDR 取帧）未验收。[L-06 验证](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/M2-thumbnail.md) |
| L-07 | 媒体库扫描/增量/重扫 | P0 | M1-C | E | `[ ]` | [07](research/07-media-library-files.md) | Picker 授权目录；增量；大目录；中断恢复；与 L-15 协同。D 子能力（真机万文件目录的扫描耗时与中断续扫）未验收。 |
| L-08 | 历史/最近/继续观看 | P0 | M1-C | E | `[ ]` | [07](research/07-media-library-files.md) | 进度/完成阈值；隐私锁；清理；与 P-10 协同 |
| L-09 | 搜索/筛选/排序 | P0 | M1-C | E | `[ ]` | [07](research/07-media-library-files.md) | 标题/文件名/类型/时长；中文分词边界；1 万条；与 L-15 协同。D 子能力（真实万条媒体库与缩略图并发下的搜索延迟和滚动表现）未验收。 |
| L-10 | 收藏/合集 | P1 | M2 | E | `[~]` | [07](research/07-media-library-files.md) | 2026-11-17 **E 子范围 PASS_WITH_NOTES（独立复核 8 轮，最终无 P0/P1）**：收藏导出 M3U8/PLS；合集多归属/创建/重命名/删除/加入/移出/上下移/导出；`library.json` v4 事务写、`.bak` 恢复、失败回滚；隐私过滤与普通空态；HAP `04eef32d…`（unsigned `095f35fd…`；源码 `231dbfcb…`），23 图；设备实测创建/重命名/删除/加入/移出/排序/导出/重启/null 主文件回退。P2 残余：后台元数据提交绕过恢复互斥。**不做合集导入/独立标签；备份不含合集；1000/10k/真实掉电与写失败注入未验收；不整项签收** |
| L-11 | 播放列表 CRUD | P0 | M1-C | E | `[ ]` | [07](research/07-media-library-files.md) | 新建/重命名/删除/添加/移除；重复项；持久化；与 P-06/L-12 协同 |
| L-12 | 队列 CRUD/排序/多选/去重/搜索 | P0 | M1-C | E | `[~]` | [07](research/07-media-library-files.md) | 2026-11-23，3a8fd007 补验删除当前项、筛选拖动、冷启手动恢复和清空，原保存列表完整。eca86403 保留单轮随机证据。多选、加入列表、文件去重、隐私边界、自动跨轮与万项设备负载仍按对应范围验收。[L-12 队列编辑与恢复](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/M2-playlist.md#l-12-队列编辑与冷启恢复) · [随机播放](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/M2-playlist.md#l-12-随机播放) 2026-11-26，`1258bb59` 在 API 26 模拟器验证从已保存列表开始播放、冷启后显示保留队列及用户点按后收到首帧。队列保留兼容改动已合入。[冷启恢复保留队列](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/X04-playlist-lock-transaction-20261125.md#从媒体库冷启恢复保留队列) |
| L-13 | M3U/PLS 导入导出 | P1 | M2 | E | `[~]` | [07](research/07-media-library-files.md) | 2026-11-16 **E 子范围 PASS_WITH_NOTES（独立复核 4 轮，无 P0/P1）**：仅按 basename 关联现有库的 M3U/M3U8/PLS 导入 + M3U8/PLS 导出；HAP `2602b1c7…`（源码 `6191dd12…`），6 图；UTF-8/GBK/PLS/标题含 `[playlist]`/10,001 条拒绝/导出回读通过；路径穿越与网络/远端 file URI 分类拒绝。该版本未提供逐条勾选。2026-11-22 逐项预览勾选与一次写入通过 6 组主机回归。API 26 模拟器验证系统选择 M3U、取消全选禁用导入、勾选并确认生成命名列表、查看详情，以及预览页取消后只保留已确认列表。04bc71f6 补验外部 FILE 逐项授权与复制。预览默认未选，反序勾选仍按 M3U 原序导入，两项均实播。37fabcbb 的纳秒校验构建补验单项 FILE 授权和实播。375c1f44 另通过公开 HTTPS 的默认未选、重启后持久化、联网同意后播放及便携备份过滤。API 26 模拟器主包 f303a4c9 通过 GBK PLS 逐项 FILE 授权、按编号保存并播放首项，以及 BOM M3U8 库内匹配、清空禁用后重新勾选和首项播放。同包两次通过顶部 FILE 选取根与嵌套文件后自动关联并实播，万项边界与排序已通过宿主检查。FOLDER 授权、单次多 URI、当前包危险路径、万项设备预览、真机性能与远程子请求仍待验。[相对路径与万项复验](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/M2-playlist.md#l-13-相对路径与万项规模复验) · [当前包 PLS 与 BOM M3U8](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/M2-playlist.md#2026-11-24-l-13-本地-pls-与-bom-m3u8-复验) · [L-13 HTTPS 验证](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/M2-playlist.md) · [此前集成记录](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/M2-integrated-audit-20261122.md) |
| L-14 | 隐私目录排除 | P0 | M1-C | E | `[ ]` | [07](research/07-media-library-files.md) | 排除规则；扫描/缩略图/搜索；隐私锁；不写入日志；与 X-03 协同 |
| L-15 | 1 万条库性能与缓存 | P1 | M1.5 | D | `[~]` | [07](research/07-media-library-files.md) | c2957574 验证 56 项 FILE 导入后的最近添加顺序、超过 50 项的实际播放和私密往返。独立 ArkData v4 的万项分页、回滚与缺表回退已记录。索引命中、分配及真机万项冷启动、搜索和滚动 D 待验。[L-15 最近添加复验](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/F4F5-library.md#l-15-最近添加索引主包复验) |
| L-16 | 海报墙 | P1 | M2 | E | `[~]` | [07](research/07-media-library-files.md) | 栅格/卡片/懒加载；平板列数；性能；与 V-08 协同。2026-11-13 E 级 PASS_WITH_NOTES（独立复核无阻塞；phone/tablet/foldable/2in1 模拟器，11 图，HAP `2b901dda…`，四机最终安装补证 `final-install.log`）；残余 P1：phone 横屏短视口标题/时长需滚动、缺失文件角标未设备实测、foldable 半折无独立 hinge 布局；另有 2in1 最大化/拖拽/分屏、reduceMotion 帧级证明、读屏运行时 D，详见证据 §7；D/C 未验收 |
| L-17 | TMDB/NFO 刮削 | P1 | M2 | D | `[~]` | [07](research/07-media-library-files.md) | 网络/API key；NFO 解析；匹配；隐私；失败降级；真机 D。2026-11-14 **本地 NFO + 手动封面 E 级 PASS_WITH_NOTES**（独立复核无 P0；2 MB/DTD/ENTITY/XInclude/深度节点防护、CN/EN/JP/UTF-16/BOM/嵌套评分、字段优先级、v3 落库、封面先落库再删旧、重启保持；16 图，HAP `333f992c…`，三机安装）；残余 P1：PhotoViewPicker 真实选中未设备实测、NFO 百条批量仍待覆盖。2026-11-22，TMDB 单条封面预览及批量逐项确认通过 19 个主机用例与独立复核。组合包已在 API 26 模拟器安装。在线界面和真实账号仍待验。[L-17 TMDB 验证](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/M2-tmdb.md) |
| L-18 | WiFi（Wi-Fi）传输 | P1 | M2 | D | `[~]` | [07](research/07-media-library-files.md) | 2026-11-16 **E 实现完成（独立复核 4 轮，PASS_WITH_NOTES，无 P0/P1）；D 未验收，不签收**：仅绑定具体私有 IPv4、128-bit token/6 位配对码、二维码、收件箱 .part 上传、限速/并发/超时、离页/关开关/TTL/换网停服；HAP `3ca41678…`（源码 `414a8c4d…`），3 图；实测绑定 10.0.2.15、关闭/离页端口消失、重启 token/端口变化。**PC 浏览器 GET/上传/重放/穿越/413/415/429/409/507/吞吐 D 未验收**。2026-11-22 复核收件导入等待库持久化及失败保留原件。与 X-08 协同。[2026-11-22 集成记录](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/M2-integrated-audit-20261122.md) |
| L-19 | 下载/离线 | P1 | M2 | D | `[~]` | [07](research/07-media-library-files.md) | 2026-11-15 **E 级 PASS_WITH_NOTES（独立完整复核通过）**：v14 5c4ca6cc 14 图（2 运行+1 排队 47/48%、暂停 3%→继续 1%/200、404→Retry、校验 failed、HLS、`%74oken` 拒绝、删除 6→5/4→3/4→3、重启、离线 0:01/0:30）；代码 RACES_CLOSED，P0/P1 无；残余 P2 staging 清理/有界过滤。v14 继续下载从零开始。2026-11-22 复核非计费 Wi-Fi 限制、匿名强 ETag 续传和队列恢复，网络与下载共 24 组主机回归通过。模拟器未确认默认非计费 Wi-Fi，本轮设备验证待补。后台、杀进程、1 GB、断网、磁盘满与切网仍待 D 验收。[2026-11-22 集成记录](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/M2-integrated-audit-20261122.md) |
| L-20 | 备份/恢复 | P1 | M2 | E | `[~]` | [07](research/07-media-library-files.md) | 2026-11-16 **E 级 PASS_WITH_NOTES（独立复核 3 轮，最终无 P0/P1）**：HAP `b9db68ba…`（8,517,347 B；源码 `d49a6cb1…`），47 图；导出 2/1、播放列表条目恢复、覆盖+设置、损坏/高版本/空/10,001 条/2,001 列表/51MB 拒绝通过；残余 P2（回滚重建列表 id/顺序、空名列表计数、错误文案等）与**回滚设备故障注入缺口**（代码复核通过，未设备触发）。设置/播放列表/进度；版本兼容；隐私；不备份凭据。2026-11-22 复核库的原子提交、恢复日志、设置独立备份及主库读失败处理，5 组主机回归通过。[2026-11-22 集成记录](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/M2-integrated-audit-20261122.md) 11 月 23 日隔离包复验空库跳过、重新授权后恢复和冷启续播。B28 三项宿主回放与取消通过，设备故障注入仍待验。[空库恢复与宿主回放](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/M2-backup.md#8-2026-11-23-空库恢复与宿主回滚复验) |
| L-21 | Trakt 同步 | P2 | M3 | C | `[ ]` | [07](research/07-media-library-files.md) | OAuth/隐私；不承诺；可关闭；M3 |

### 4.9 网络来源与协议（N-01..N-18，18 项）

**实现文档**: [08-network-sources.md](research/08-network-sources.md)（主责条目 §N-01..§N-18）。

| ID | 功能 | 优先级 | 目标里程碑 | 验收等级 | 状态 | 实现文档 | 备注 |
|---|---|---|---|---|---|---|---|
| N-01 | HTTP/HTTPS 播放 | P0 | M1-C | E | `[ ]` | [08](research/08-network-sources.md) | AVPlayer；headers；TLS；cleartext 限制；重定向；`INTERNET` 权限。D 子能力（真机 TLS 协商、自签 CA、客户端证书、企业代理和持续播放吞吐）未验收。 |
| N-02 | HLS 播放 | P0 | M1-C/M1.5 | E | `[ ]` | [08](research/08-network-sources.md) | m3u8/分片/多码率/直播；AVPlayer；DRM 边界；直播延迟 D 未验收 |
| N-03 | DASH 播放 | P0 | M1-C/M1.5 | C（E 仅 MPD 解析/拒绝/错误路径） | `[ ]` | [08](research/08-network-sources.md) | mpd；AVPlayer 的 HLS/DASH 码率 API 有引用，但 setSource 注释未列 DASH；DASH VOD 实播需设备证据；DRM/多 Period C；直播不支持；**不得按 E 签收实播** |
| N-04 | HTTP-FLV | P1 | M2 | E | `[~]` | [08](research/08-network-sources.md) | 2026-11-23，64befa55 完成主包 HTTPS FLV 表单、首帧、直播控件、EOF 和本地 FD 回归，明文 HTTP 拒绝时回环请求为 0。独立探针保留断流及 404 结果。D 子能力（真实 HTTP-FLV 弱网延迟、直播长稳、切网和多码率切换）未验收。[N-04 HTTP-FLV 验证](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/N04-http-flv-20261123.md#主包-https-直播入口) |
| N-05 | 网络能力探测 + URL 历史/headers | P0 | M1-C | E | `[ ]` | [08](research/08-network-sources.md) | 协议/连通性/码率；URL 历史；自定义 header；敏感 header 脱敏；与 X-06 协同 |
| N-06 | Range/seek/缓存/超时/重连 | P0 | M1-C | E | `[ ]` | [08](research/08-network-sources.md) | Range 支持探测；seek 回退；缓存；指数退避；直播重连；错误码。D 子能力（真实弱网、Wi-Fi 与蜂窝切换和长时直播或点播的重连及位置恢复）未验收。 |
| N-07 | MediaSourceLoader/自定义数据源 | P1 | M2 | E | `[~]` | [08](research/08-network-sources.md) | 2026-11-22 Codex API 26 模拟器 E 子范围通过 Basic WebDAV 可定位播放、已缓冲定位以及 416 后一次代理回退。在 5fd4ea98 上另通过合成片未缓冲区定位。其他自定义来源待验。D 子能力（真机 SMB/WebDAV 吞吐、未缓冲远距定位、并发读与中断恢复）未验收。[N-07 验证](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/N07-webdav-seekable-20261122.md) |
| N-08 | WebDAV 浏览/鉴权/播放 | P1 | M2 | D | `[~]` | [08](research/08-network-sources.md) | PROPFIND/207/XML；Basic/Digest/Bearer；Range；libcurl；真机 D；与 X-09 协同。2026-11-12 F8 的模拟器复验覆盖目录、相对 href、Basic 播放及 401 重输。2026-11-22 补验未缓冲区定位。真实 NAS、Digest/Bearer 及真机吞吐待验。[F8 实测](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/F8-network-sources.md#4-实测矩阵) · [后续定位复验](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/N07-webdav-seekable-20261122.md) |
| N-09 | SMB 浏览/播放 | P1 | M2 | D | `[~]` | [08](research/08-network-sources.md) | 2026-11-22 Codex 完成 SMB 文件传输的双 ABI 编译及宿主替身验证，两轮独立复审通过。普通 HAP 的正式接入仍待完成，SMB 入口依 G-E2/G-E4 保持禁用。真实 NAS、认证与签名/seal 协商、吞吐 D 待验。[N-09 验证](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/N09-SMB-transport-20261122.md) |
| N-10 | DLNA/UPnP 发现/浏览/播放 | P1 | M2 | D | `[~]` | [08](research/08-network-sources.md) | SSDP/SOAP/DIDL；无认证风险；HTTP URL 交 A；真机 D；与 X-09 协同。2026-11-12 F8 使用模拟器和测试服务验证手动描述、SOAP Browse 和播放。自动 SSDP 未通过。当前普通包路由、实际接收端、局域网及真机安全待验。[F8 实测](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/F8-network-sources.md#4-实测矩阵) |
| N-11 | FTP/SFTP | P2 | M3 | C | `[ ]` | [08](research/08-network-sources.md) | **构建基线 `--disable-ftp`/`--without-libssh2`，M2 不可交付**；入口隐藏；恢复需 libssh2 pin/SBOM/CVE/NOTICE 与单独裁决；与 X-05 协同 |
| N-12 | NFS | P2 | M3（实验，不承诺） | C | `[ ]` | [08](research/08-network-sources.md) | 系统支持/第三方库待验证；挂载/权限；个人使用；不承诺 |
| N-13 | RTSP | P1 | M3（ADR-006 门禁；统计计入 M2 69，M2 不交付） | D | `[ ]` | [08](research/08-network-sources.md) | FFmpeg demux/自定义 AVIO；RTP/RTCP；低延迟；M2 只发布 base、不构建 net 变体，RTSP 默认不交付；先关 CVE-2026-107696/重定向/超时；真机 D 未验收 |
| N-14 | RTMP | P2 | M3 | C | `[ ]` | [08](research/08-network-sources.md) | 种子列 P1/M2，架构基线明确降为 P2；低价值/高成本；默认不做；`rtmps` 需 FFmpeg TLS，本项目不启用，不得宣称；冲突已记录 |
| N-15 | 云盘 | P2 | M3 | C | `[ ]` | [08](research/08-network-sources.md) | 各云 OAuth/限流/隐私；不承诺；M3 |
| N-16 | Plex/Emby/Jellyfin | P2 | M3 | C | `[ ]` | [08](research/08-network-sources.md) | API/转码/直连；鉴权；M3 |
| N-17 | IPTV/EPG | P2 | M3 | C | `[ ]` | [08](research/08-network-sources.md) | M3U/XMLTV；直播/回看；合规；M3 |
| N-18 | 网络诊断/测速/日志 | P1 | M2 | E | `[~]` | [08](research/08-network-sources.md) | 2026-11-23，954ac179 验证当前网络与按需详情，c91541b3 验证 HTTPS 诊断及保存取消，4be38724 补验系统保存 410 字节 JSON 和字段脱敏。吞吐、异常连接和完整中英文流程待验。[N-18 网络诊断](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/N18-network-diagnostics-20261123.md) |

### 4.10 投屏、后台、PiP 与多设备（C-01..C-16，16 项）

**实现文档**: [09-cast-background-pip.md](research/09-cast-background-pip.md)（主责条目 §C-01..§C-16）。

| ID | 功能 | 优先级 | 目标里程碑 | 验收等级 | 状态 | 实现文档 | 备注 |
|---|---|---|---|---|---|---|---|
| C-01 | AVSession 创建/元数据/播放状态 | P0 | M1-C/M1.5 | D | `[ ]` | [09](research/09-cast-background-pip.md) | `@ohos.multimedia.avsession`；mediaUri；播放状态；一个 Ability 一个 session；真机 D 未验收 |
| C-02 | 媒体通知/锁屏控制 | P0 | M1-C/M1.5 | D | `[ ]` | [09](research/09-cast-background-pip.md) | AVSession/通知；封面/标题；锁屏；真机 D 未验收 |
| C-03 | 耳机/媒体键 | P0 | M1-C/M1.5 | D | `[ ]` | [09](research/09-cast-background-pip.md) | 播放/暂停/上下曲；按键映射；真机 D 未验收 |
| C-04 | AVCastPicker/AVCastController | P1 | M2 | D | `[~]` | [09](research/09-cast-background-pip.md) | 系统投屏选择器；能力探测；真机 D 未验收。2026-11-26 Codex 在隔离模拟器包验证系统选择器出现、消失和会话销毁回调。真机和接收端待验。同日模拟器普通本地视频在允许联网后确认实际系统输出查询为本机 1、远端 0。[选择器回执](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/C04-video-cast-picker-20261126.md) · [输出查询](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/artifacts/c06-output-query-c4275728/verification.json) |
| C-05 | 投屏 mediaUri + LAN HTTP 代理 | P1 | M2 | D | `[~]` | [09](research/09-cast-background-pip.md) | 本地/鉴权源必须代理，`AVMediaDescription.mediaUri` 必填。2026-11-26 Codex 验证本地文件授权、HTTP 分段响应和已知地址的接收端准入，通过宿主与 SDK 构建。当前推进普通 Cast+ 令牌监听和接收端联调。真机 D 待验，与 C-12/X-08 协同。[阶段证据](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/artifacts/c05-c12-lan-admission-adcae053/verification.json) |
| C-06 | 投屏失败回滚/本地恢复 | P1 | M2 | E | `[~]` | [09](research/09-cast-background-pip.md) | 连接失败/中断；恢复本地播放；进度一致；UI 明示。D 子能力（投屏接收端断电、真实断网或代理退出后的本地进度与音频恢复）未验收。2026-11-25 Codex 完成隔离候选的普通本机前置 5/5、投屏恢复 17/17 和独立复验。正式调用者、接收端及实际回滚待验。[回滚 V2](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/C06-cast-recovery-20261125.md) |
| C-07 | DLNA 渲染器 | P2 | M3 | D | `[ ]` | [09](research/09-cast-background-pip.md) | 第三方渲染器；发现/控制；M3；与 N-10 协同 |
| C-08 | 后台连续任务 | P0 | M1-C/M1.5 | D | `[ ]` | [09](research/09-cast-background-pip.md) | AUDIO_PLAYBACK；API20 单连续任务/API21+ 多任务（SDK 注释不完整，待真机/文档复核；仅作设计假设，不对外承诺）；真机 D 未验收 |
| C-09 | PiP 入口/动作/控制面板 | P0 | M1-C/M1.5 | D | `[ ]` | [09](research/09-cast-background-pip.md) | `@ohos.PiPWindow`；`isPiPEnabled`；navigationId/handleId/stateChange/controlPanelActionEvent；phone/tablet/2in1；TV 不支持；真机 D 未验收 |
| C-10 | PiP SurfaceLease pin/恢复 | P0 | M1-C/M1.5 | D | `[ ]` | [09](research/09-cast-background-pip.md) | 当前页 XComponent lease；pin；恢复；SurfaceLoss；与 K-04/K-13 协同 |
| C-11 | 息屏音频播放 | P0 | M1-C/M1.5 | D | `[ ]` | [09](research/09-cast-background-pip.md) | 连续任务+AVSession；息屏控制；真机 D 未验收；与 A-13 协同 |
| C-12 | 投屏代理安全 | P1 | M2 | D | `[~]` | [09](research/09-cast-background-pip.md) | 绑定 LAN IP、随机 token、TTL、allowlist、路径规范化、Range、并发及结束即停。2026-11-26 Codex 完成隔离宿主回归与构建，覆盖文件授权、分段读取、超时和已知接收端准入。全局额度、普通 Cast+ 令牌和设备侧失联清退继续验证，与 X-08 协同。[阶段证据](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/artifacts/c05-c12-lan-admission-adcae053/verification.json) |
| C-13 | 外接显示/HDMI | P1 | M2 | C | `[ ]` | [09](research/09-cast-background-pip.md) | 多屏/显示模式；HDMI 音频；设备能力；真机 D 未验收 |
| C-14 | 跨设备续播/handoff | P2 | M3 | C | `[ ]` | [09](research/09-cast-background-pip.md) | 不承诺；账号/网络/隐私；M3 |
| C-15 | DLNA server | P2 | M3 | D | `[ ]` | [09](research/09-cast-background-pip.md) | 局域网媒体服务；安全；M3 |
| C-16 | 远程控制/网页遥控 | P2 | M3 | D | `[ ]` | [09](research/09-cast-background-pip.md) | 局域网 HTTP/WS；配对/token；安全；M3 |

### 4.11 应用外壳、自适应与多窗口（G-21..G-27、C-17..C-18，9 项）

**实现文档**: [10-app-shell-adaptive.md](research/10-app-shell-adaptive.md)（主责条目 §G-21..§C-18）。

| ID | 功能 | 优先级 | 目标里程碑 | 验收等级 | 状态 | 实现文档 | 备注 |
|---|---|---|---|---|---|---|---|
| G-21 | Navigation/应用外壳/状态管理 V2 | P0 | M1-C | E | `[ ]` | [10](research/10-app-shell-adaptive.md) | Navigation/NavPathStack；HdsTabs/标准 Tabs；@ComponentV2/@Local/@Param 与 V1 互操作；页面栈；启动；与 90 转场协同。D 子能力（真机冷启动耗时、杀进程恢复页面栈、折叠半折及 2in1 最小化恢复）未验收。 |
| G-22 | 手机/平板/折叠/2in1 响应式布局基础 | P0 | M1-C/M1.5 | E | `[ ]` | [10](research/10-app-shell-adaptive.md) | 断点/栅格/横竖屏；折叠基础；安全区；模拟器部分可验；完整形态 G-23。D 子能力（折叠形态下的布局及 2in1 自由窗口尺寸、最大化和跨屏行为）未验收。 |
| G-23 | 平板/折叠完整形态与悬停/分栏 | P1 | M2 | D | `[ ]` | [10](research/10-app-shell-adaptive.md) | 悬停/平行视界/分栏；真机 D 未验收 |
| G-24 | 迷你播放器/全屏持久 Surface 宿主 | P1 | M2 | E | `[~]` | [10](research/10-app-shell-adaptive.md) | 主画面根级 XComponent 常驻，迷你与全屏共用 XComponent 和 lease，与 K-04 协同。`b73445bf` 通过模拟器普通媒体库入口的准备前绑定、切换、暂停保持与关闭释放。D 子能力（折叠与 2in1 拖窗时 mini/full Surface 动画、PiP 进出及画面恢复）未验收。[V6 普通媒体库复验](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/G24-mini-full-20261125.md#v6-普通媒体库复验) |
| G-25 | TV 模式/布局 | P2 | M3 | D | `[ ]` | [10](research/10-app-shell-adaptive.md) | TV 独立 M3；不承诺 PiP/HdsTabs/视觉组件；遥控焦点；真机 D |
| G-26 | 设置/feature flag/数据层 | P0 | M1-C | E | `[ ]` | [10](research/10-app-shell-adaptive.md) | RDB/preferences/Asset Store；主题/语言/播放默认；迁移；与 X-05 协同。D 子能力（生物识别和锁屏时访问设置、磁盘满或迁移被中断后的持久性、并发写和万条性能）未验收。 |
| G-27 | Open With/深链/文件关联 | P0 | M1-C | E | `[ ]` | [10](research/10-app-shell-adaptive.md) | Want/uri；冷启动；权限；安全校验；与 X-12 协同。D 子能力（真实文件管理器和分享目标、跨应用多选 URI 授权及 2in1 拖拽打开）未验收。 |
| C-17 | 多窗口基础 | P0 | M1-C/M1.5 | D | `[ ]` | [10](research/10-app-shell-adaptive.md) | 分屏/悬浮；窗口尺寸变化；Surface/时钟恢复；真机 D 未验收 |
| C-18 | 多窗口/折叠高级 | P1 | M2 | D | `[ ]` | [10](research/10-app-shell-adaptive.md) | 拖拽/跨窗口/多实例；状态恢复；真机 D 未验收 |

### 4.12 安全、隐私与权限（X-01..X-12，12 项）

**实现文档**: [11-security-privacy.md](research/11-security-privacy.md)（主责条目 §X-01..§X-12）。

| ID | 功能 | 优先级 | 目标里程碑 | 验收等级 | 状态 | 实现文档 | 备注 |
|---|---|---|---|---|---|---|---|
| X-01 | 权限矩阵与运行时权限引导 | P0 | M1-C/M1.5 | E | `[ ]` | [11](research/11-security-privacy.md) | INTERNET/GET_NETWORK_INFO/KEEP_BACKGROUND_RUNNING/FILE_ACCESS_PERSIST/STORE_PERSISTENT_DATA；不申请 READ_IMAGEVIDEO/READ_AUDIO。D 子能力（真机后台连续任务、锁屏与系统通知关闭后的恢复）未验收。 |
| X-02 | 首次启动/隐私引导 | P0 | M1-C | E | `[~]` | [11](research/11-security-privacy.md) | 2026-11-22 集成覆盖首启本地、外部文件和网络深链。2026-11-23，a47dd483 补验设置明确同意、撤回及新进程仍为仅本地。升级重确认与多语言待验。[X-02 设置与冷启](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/M2-integrated-audit-20261122.md#2026-11-23-x-02-设置同意与冷启) |
| X-03 | 隐私锁基础 | P0 | M1-C/M1.5 | E | `[ ]` | [11](research/11-security-privacy.md) | PIN/生物识别；媒体库/播放器；失败锁定；不写日志。D 子能力（真机指纹或人脸认证、后台锁定、多任务缩略图保护和重启后的失败计数）未验收。 |
| X-04 | 隐私锁完整/儿童锁 | P1 | M2 | E | `[~]` | [11](research/11-security-privacy.md) | 应用锁/目录锁/儿童模式；恢复；家长控制边界。D 子能力（真机生物识别、多用户和系统备份恢复后的隐私锁策略）未验收。 歌单迁移兼容版本已通过模拟器复验，普通启动默认关闭歌单锁。 [兼容复验](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/X04-playlist-lock-transaction-20261125.md#歌单迁移兼容复验) |
| X-05 | 凭据存储（Asset Store） | P1 | M2 | E | `[~]` | [11](research/11-security-privacy.md) | 勾选“记住密码”后通过 `@ohos.security.asset` 保存。未勾选时仅在本次会话使用密码。`STORE_PERSISTENT_DATA` 用于可选的卸载后保留，默认关闭。模拟器 `a202126e` 验证跨进程取回及临时重输，`ed3cd4a8` 验证单项清除后保留配置、同进程与冷启重新输入及恢复浏览。批量清除已有宿主回归，设备批量与卸载待验。D 子能力（Asset Store 锁屏读取、生物识别解锁、多用户和系统备份恢复）未验收。[WebDAV 密码复验](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/X05-webdav-password-20261125.md) |
| X-06 | 日志脱敏/Release 配置 | P0 | M1-C | E | `[ ]` | [11](research/11-security-privacy.md) | `%{private}`；关闭 debug/coredump；诊断导出脱敏；与 T-08 协同 |
| X-07 | TLS/cleartext/network_config | P0 | M1-C | E | `[~]` | [11](research/11-security-privacy.md) | `@ohos.net.networkSecurity`；HTTPS 默认；明文白名单；证书错误；与 N-01 协同。模拟器通过直播入口明文拒绝，7806e4aa 补验首个 HTTPS 来源拒绝与放行。D 子能力（真机自签 CA、证书固定及轮换、CDN 分片降级和投屏局域网明文策略）未验收。[X-07 首个 HTTPS 来源复验](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/N04-http-flv-20261123.md#x-07-首个-https-来源复验) |
| X-08 | 局域网代理安全 | P1 | M2 | D | `[ ]` | [11](research/11-security-privacy.md) | SSRF/路径穿越/token/TTL/绑定网卡/allowlist/Range/并发/结束即停；与 C-12 协同 |
| X-09 | DLNA XXE/SSDP 放大 | P1 | M2 | D | `[ ]` | [11](research/11-security-privacy.md) | XML 禁用外部实体；LOCATION 校验；SSDP 限速；无认证；与 N-10 协同 |
| X-10 | SMB 安全 | P1 | M2 | D | `[ ]` | [11](research/11-security-privacy.md) | 禁 SMB1/guest/NTLMv1；signing/seal；凭据；禁明文 NTLM_USER_FILE；与 N-09 协同 |
| X-11 | FFmpeg/libsmb2/libcurl 许可证/CVE/SBOM | P1 | M2 | E | `[~]` | [11](research/11-security-privacy.md) | 签名调试包 `b28ab668` 和当前未签名 Release `31b68a46` 完成双 ABI CycloneDX 原生清单。Release 的 12 个 ELF、链接来源和已跟踪 FFmpeg 开关已独立复核。正式发行包清单、全量 CVE 扫描、最终 NOTICE、重打包与合规待验。D 子能力（依赖升级后受影响格式与协议的真机播放、定位、字幕及 SMB 回归）未验收。[调试包清单](native/SBOM-draft.md#6-b28ab668-签名调试包清单) · [当前未签名 Release 清单](native/SBOM-draft.md#8-31b68a46-未签名-release-原生清单) |
| X-12 | URL scheme/深链/分享隐私 | P0 | M1-C | E | `[ ]` | [11](research/11-security-privacy.md) | 参数校验/路径穿越；不导出 DRM；分享 token；外部来源确认；与 G-18/G-27 协同 |

### 4.13 构建、Native 与打包（K-36..K-40，5 项）

**实现文档**: [12-build-native.md](research/12-build-native.md)（主责条目 §K-36..§K-40）。

| ID | 功能 | 优先级 | 目标里程碑 | 验收等级 | 状态 | 实现文档 | 备注 |
|---|---|---|---|---|---|---|---|
| K-36 | OHOS 工具链/CMake/Ninja 交叉构建 | P1 | M0.5 | D | `[ ]` | [12](research/12-build-native.md) | WSL2/Docker；arm64-v8a/x86_64；SDK 26；构建记录；真机运行 D |
| K-37 | FFmpeg LGPL 构建配置 | P1 | M2 | D | `[~]` | [12](research/12-build-native.md) | FFmpeg 9.0.2 base 已经 arm64 主机重链接与验签、x86_64 调试包模拟器加载验证。最终 NOTICE、发行重链接材料、法务及 arm64 真机待验。[重链接与运行验证](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/GE4-HAP-relink-20261123.md) |
| K-38 | libsmb2/libcurl 构建与 pin | P1 | M2 | D | `[~]` | [12](research/12-build-native.md) | 2026-11-22 Codex 验证 libsmb2 7.0.0 pin、arm64-v8a、x86_64 与 16 KiB 对齐，生产 HAP 接入和 G-E2/G-E4 待验。libcurl/TLS 与分发验收见门禁。[K-38 ABI 验证](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/K38-libsmb2-20261122.md) |
| K-39 | ABI/SONAME/rpath/16KB 页/懒加载 | P1 | M2 | D | `[~]` | [12](research/12-build-native.md) | `$ORIGIN`；libc++_shared；16KB 对齐；.so 懒加载；启动/包体；当前 Release 两种 ABI 各 6 库的 SONAME、16 KiB LOAD 与 RUNPATH 通过主机检查。真机页大小、加载冒烟、循环与性能待验。[主机核验](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/artifacts/k39-release-9068aabf/verification.json) |
| K-40 | HAP 打包/签名/CI | P1 | M2 | E | `[~]` | [12](research/12-build-native.md) | 2026-11-23 主工程同源构建 Debug 与 Release，检查探针路由、示例资源和 F6 入口。独立测试包通过 SDK 验签和 x86_64 重装。AGC、正式 CI 与发行签名待验。D 子能力（arm64 真机签名包安装、启动播放、保数据升级和卸载重装）未验收。[Debug 与 Release 包隔离](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/E0.4-build-install-launch.md#2026-11-23-debug-与-release-包隔离) · [重链接与运行验证](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/GE4-HAP-relink-20261123.md) |

### 4.14 测试、无障碍与 i18n（T-01..T-10，10 项）

**实现文档**: [13-testing-accessibility-i18n.md](research/13-testing-accessibility-i18n.md)（主责条目 §T-01..§T-10）。

| ID | 功能 | 优先级 | 目标里程碑 | 验收等级 | 状态 | 实现文档 | 备注 |
|---|---|---|---|---|---|---|---|
| T-01 | i18n 简中/繁中/英 | P0 | M1-C | E | `[~]` | [13](research/13-testing-accessibility-i18n.md) | 2026-11-23，f8bd6615 验证繁体设置即时切换、媒体库与文件页冷启、偏好持久化及恢复跟随系统。三语各 1,097 资源键核对通过，日期、数字及全界面适配待验。D 子能力（真机系统语言、地区与时制切换及重启和跨应用分享后的语言一致性）未验收。[T-01 繁體中文切换](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/T01-language-switch-20261123.md) |
| T-02 | 字符串外置/pseudo-l10n/RTL 准备 | P0 | M1-C | E | `[ ]` | [13](research/13-testing-accessibility-i18n.md) | 无硬编码；长度膨胀；RTL 镜像；文件名编码；与 T-01 协同 |
| T-03 | 读屏语义/焦点顺序 | P0 | M1-C/M1.5 | E | `[ ]` | [13](research/13-testing-accessibility-i18n.md) | accessibilityText/Group；播放器控件；与 G-13 协同。D 子能力（真机屏幕朗读逐页操作、动态播报与耳机或蓝牙输出）未验收。 |
| T-04 | 大字体/高对比/减少动效 | P0 | M1-C | E | `[ ]` | [13](research/13-testing-accessibility-i18n.md) | 字体缩放；对比度；动效降级；布局不截断；与 V-02 协同。D 子能力（真机系统字体、高对比、长辈模式与减少动画开关及重启保持）未验收。 |
| T-05 | 设备/片源/网络测试矩阵 | P1 | M1-C | E | `[ ]` | [13](research/13-testing-accessibility-i18n.md) | API20/23/26；Kirin/骁龙；60/120Hz；平板/折叠/2in1；片源矩阵；1.2x 码率/1% 丢包/50ms 抖动。D 子能力（DEV-02 至 DEV-07 与实片、真实弱网的设备测试组合）未验收。 |
| T-06 | E/D/C 验收证据 | P1 | M1-C | E | `[ ]` | [13](research/13-testing-accessibility-i18n.md) | 每项证据/设备/构建/日期；无真机标未验收；不得模拟器代真机。D 子能力（按构建和设备归档 D 级结果及抽样复跑的一致性）未验收。 |
| T-07 | claims matrix/不夸大 | P1 | M1-C | E | `[~]` | [13](research/13-testing-accessibility-i18n.md) | 本地矩阵与禁语检查已接入，范围仍为内部待验。对外声明的结构化证据与发布文案待复核。[能力声明矩阵](claims.json) · [本地校验](EXECUTION_STATE.md#t-07-本地声明校验) |
| T-08 | 诊断/反馈导出 | P0 | M1-C | E | `[~]` | [13](research/13-testing-accessibility-i18n.md) | 2026-11-23，a6c3f2b3 验证系统保存详细 ZIP 与合成记录脱敏，4be38724 补验预览在基础、详细之间双向切换。D 子能力（真机故障日志完整性、系统分享与跨应用接收）未验收。[T-08 播放诊断导出](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/T08-playback-diagnostics-20261123.md) |
| T-09 | 无障碍/i18n 审计 | P1 | M2 | E | `[~]` | [13](research/13-testing-accessibility-i18n.md) | 读屏/焦点/大字体/对比度/语言；检查表；回归。2026-11-22 Codex 使用 4bd89438 在 API 26 模拟器验证英文播放设置与 A-B 实际循环。5694007b 补验睡眠定时、保持亮屏、媒体信息和片头片尾面板。网络终版两组宿主检查通过，37fabcbb 通过回环 HTTP 404 的英文原因及 Retry 显示。其他中英文网络界面待验。D 子能力（真机读屏、高对比、长辈模式与 2in1 键盘逐页审计）未验收。[T-09 英文播放器](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/T09-player-i18n-20261122.md) |
| T-10 | 合规/许可证/上架边界复核 | P1 | M2 | E | `[~]` | [13](research/13-testing-accessibility-i18n.md) | 2026-11-26 Codex 完成当前未签名 Release `31b68a46` 的原生许可来源、交付材料散列与 NOTICE 草案复核。全量依赖扫描、正式签名重打包、隐私与对外声明及书面合规结论待验，与 X-11 协同。[交付材料索引](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/artifacts/ge4-release-delivery-31b68a46/README.md) |

### 4.15 动效设计系统（V-01..V-08，8 项）

**实现文档**: [90-motion-design-system.md](research/90-motion-design-system.md)（主责条目 §V-01..§V-08）。

| ID | 功能 | 优先级 | 目标里程碑 | 验收等级 | 状态 | 实现文档 | 备注 |
|---|---|---|---|---|---|---|---|
| V-01 | 动效 token（时长/曲线/spring） | P0 | M1-C | E | `[ ]` | [90](research/90-motion-design-system.md) | fast/normal/expressive；spring 参数；统一常量；可测试；与 V-02 协同。D 子能力（60/120 Hz 和低端真机的转场掉帧、热节流和触觉手感）未验收。 |
| V-02 | 动效分级（完整/减少/关闭） | P0 | M1-C | E | `[~]` | [90](research/90-motion-design-system.md) | 系统减少动效；播放态；低端设备；无动效兜底；与 T-04 协同。D 子能力（真机系统减少动画、长辈模式和高对比与动效分级联动，含读屏和重启保持）未验收。主线已合入播放器减动效和低性能档位处理。模拟器通过开关冷启动记忆及本地播放控制条复验。系统开关联动和动画测量待验。[修正版记录](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/artifacts/v02-player-motion-b83c4308/verification.json) |
| V-03 | OSD 显隐动效 | P0 | M1-C | E | `[ ]` | [90](research/90-motion-design-system.md) | 淡入/位移；自动隐藏；手势唤醒；性能；与 G-01 协同。D 子能力（真机 OSD 触控手感、折叠或分栏安全区和读屏期间的显隐）未验收。 |
| V-04 | 手势 HUD 动效 | P0 | M1-C | E | `[ ]` | [90](research/90-motion-design-system.md) | seek/亮度/音量/长按倍速；数值滚动；防抖；与 G-04/G-05/P-05 协同。D 子能力（真机 HUD 跟手性、触觉反馈及亮度和蓝牙或外放音量同步）未验收。 |
| V-05 | 加载/缓冲/错误动效 | P0 | M1-C | E | `[ ]` | [90](research/90-motion-design-system.md) | 骨架/指示器；错误出现；重试；低性能降级；与 G-02 协同。D 子能力（真机弱网首帧与缓冲指示器表现、后台恢复和 Surface 丢失后的反馈）未验收。 |
| V-06 | 页面转场 | P1 | M2 | E | `[~]` | [90](research/90-motion-design-system.md) | 仅本地网络页的独立设置可经 Navigation 打开解码能力。进栈配置 300 ms，返回配置 250 ms，减少动效配置为直接切换。`58824843` 在 API 26 模拟器通过两类返回、设置位置保留及“我的”与诊断回归。实际动画时长与业务页替换待验。D 子能力（真机交互式返回、折叠半折和 2in1 多窗口）未验收。[独立设置与解码能力复验](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/V06-settings-capability-20261125.md) |
| V-07 | 迷你→全屏共享元素 | P1 | M2 | E | `[~]` | [90](research/90-motion-design-system.md) | geometryTransition/共享容器；Surface 不重建；中断；与 G-24 协同。D 子能力（真机 mini/full Surface 动画黑帧、音频连续性与旋转、折叠和拖窗恢复）未验收。 |
| V-08 | 列表/卡片/海报墙/播放列表动效 | P1 | M2 | E | `[~]` | [90](research/90-motion-design-system.md) | 出现/排序/拖拽/删除；虚拟列表；性能预算；与 L-16/G-16 协同。2026-11-13 E 级 PASS_WITH_NOTES（独立复核）：150ms 淡入/4vp/20ms 行延迟、600ms 进入窗口、reduceMotion 关闭路径；收藏/选择/播放进度滚动保持；残余 P1：reduceMotion 停止动画仅代码/设置路径证据、拖拽/删除动效未单列、读屏运行时 D；D/C 未验收 |

### 4.16 视觉设计与 HarmonyOS 特效（V-09..V-13，5 项）

**实现文档**: [91-visual-effects.md](research/91-visual-effects.md)（主责条目 §V-09..§V-13）。

| ID | 功能 | 优先级 | 目标里程碑 | 验收等级 | 状态 | 实现文档 | 备注 |
|---|---|---|---|---|---|---|---|
| V-09 | 主题（深/浅/系统/AMOLED） | P0 | M1-C | E | `[~]` | [91](research/91-visual-effects.md) | 颜色 token；系统跟随；AMOLED 纯黑；对比度；播放态；与 V-01 协同。D 子能力（AMOLED 真机功耗和残影、系统栏观感与系统控件主题切换）未验收。 已验证四种主题、冷启动保留及播放中切换。 [模拟器 E 子范围](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/V09-theme-amoled-20261126.md) |
| V-10 | HDS 组件/hdsEffect/hdsMaterial | P1 | M2 | C | `[ ]` | [91](research/91-visual-effects.md) | UIDesignKit 导出 HdsTabs/HdsNavigation/HdsVisualComponent；HdsNavigation @since 18、HdsTabs @since 20、hdsMaterial @since 23；逐设备门控；非唯一路径；真机 D 未验收 |
| V-11 | uiMaterial/ImmersiveMaterial/systemMaterial | P1 | M2 | C | `[ ]` | [91](research/91-visual-effects.md) | API26；isImmersiveMaterialSupported；API20 无；禁止静态 import 高版本；降级；真机 D 未验收 |
| V-12 | 模糊/材质/阴影/光效/排版 | P1 | M2 | C | `[ ]` | [91](research/91-visual-effects.md) | blur/阴影/点光源/流光；GPU 预算；播放态禁用；低端降级；与 K-35 边界 |
| V-13 | 视觉特效 API/设备门控与播放态禁用 | P0 | M1-C | E | `[ ]` | [91](research/91-visual-effects.md) | 逐 API/设备门控；性能预算；可关闭；不影响解码/字幕；与 T-11 协同。D 子能力（真机特效的 GPU、掉帧、功耗、热及高刷新率表现）未验收。 |

### 4.17 性能工程与基准（T-11..T-13，3 项）

**实现文档**: [92-performance.md](research/92-performance.md)（主责条目 §T-11..§T-13）。

| ID | 功能 | 优先级 | 目标里程碑 | 验收等级 | 状态 | 实现文档 | 备注 |
|---|---|---|---|---|---|---|---|
| T-11 | 性能预算与测量 | P0 | M1-C | E | `[ ]` | [92](research/92-performance.md) | 首帧/seek/CPU/GPU/内存/功耗/掉帧/AV drift；字幕/缩略图/媒体库并发；目标/实测/证据；DevEco Profiler。D 子能力（真机首帧、定位、CPU/GPU、内存、功耗和掉帧的绝对基准）未验收。 |
| T-12 | 设备分级/自动降级 | P0 | M1-C | E | `[~]` | [92](research/92-performance.md) | 2026-11-23，a0c8b0a9 验证默认中档、恢复缩略图预取与重回自动、导入及本地播放。宿主验证迟滞、恢复期限和变更上限，其余降级环节待接入及验收。D 子能力（低端到旗舰真机的分档对比、热节流和长时运行后的档位稳定性）未验收。[T-12 自动分级验证](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/T12-adaptive-performance-20261123.md) |
| T-13 | 首帧/seek/启动/内存/功耗基准 | P0 | M1.5 | D | `[ ]` | [92](research/92-performance.md) | Profiler/SmartPerf/hitrace；4K60/HDR/字幕/缩略图基准；高速相机/功率计；真机 D 未验收 |

### 4.18 安全威胁模型（X-13..X-14，2 项）

**实现文档**: [93-security-threat-model.md](research/93-security-threat-model.md)（主责条目 §X-13..§X-14）。

| ID | 功能 | 优先级 | 目标里程碑 | 验收等级 | 状态 | 实现文档 | 备注 |
|---|---|---|---|---|---|---|---|
| X-13 | 威胁模型（代理/DLNA/投屏/凭据/日志） | P1 | M2 | E | `[~]` | [93](research/93-security-threat-model.md) | 2026-11-16 **E 子范围 PASS_WITH_NOTES（独立复核 4 轮，无 P0/P1）**：Wi-Fi/备份/播放列表/隐私锁/日志/权限的 STRIDE 映射与控制；隐私锁修复后台宽限绕过、prefs fail-open、派生中断；HAP `53237b9d…`。**代理/DLNA/投屏/Asset Store/供应链本轮未复核；D 与门禁 OPEN，整项不关闭** |
| X-14 | 安全测试用例/红队 | P1 | M2 | E | `[~]` | [93](research/93-security-threat-model.md) | 2026-11-16 **E 子范围 PASS_WITH_NOTES**：SEC-L18/BK/PL/PRIV/LOG/PERM 用例表；已执行 Wi-Fi 私网绑定/停服/token 轮换、备份越界拒绝、播放列表穿越拒绝、权限清单对账；**GET/上传/重放/413/415/429/409/507、DLNA XXE/SSDP、SBOM/CVE 为 D/OPEN**；SEC-LOG-01 证据待补。D 子能力（真机和真实接收端的代理、DLNA、投屏、Wi-Fi 传输与后台锁屏安全回归）未验收。 |

### 4.19 测试矩阵与验收（T-14..T-15，2 项）

**实现文档**: [94-test-matrix.md](research/94-test-matrix.md)（主责条目 §T-14..§T-15）。

| ID | 功能 | 优先级 | 目标里程碑 | 验收等级 | 状态 | 实现文档 | 备注 |
|---|---|---|---|---|---|---|---|
| T-14 | 稳定性 soak/1000 seek/100 切轨 | P0 | M1.5 | D | `[ ]` | [94](research/94-test-matrix.md) | 8h soak；错误注入；内存/句柄泄漏；真机 D 未验收 |
| T-15 | 自动化/hdc/UI 测试/错误注入 | P1 | M2 | D | `[~]` | [94](research/94-test-matrix.md) | 2026-11-22 Codex 检查器经独立复核及 25 个 CLI 测试，已输出功能与用例清单和 M1-A 缺项。D 子能力备注已通过本地清单检查。正式 CI、结构化真机证据和设备自动化仍待验。[T-15 核验](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/T15-evidence-check-20261122.md) |

### 4.20 Out 清单（9 项，不计入 215）

> Out 项不做；不得在域文档中被改写成“可选支持”而不经过产品决策。状态 `[-]`。

| ID | 功能 | 优先级 | 目标里程碑 | 验收等级 | 状态 | 实现文档 | 不做理由/替代 |
|---|---|---|---|---|---|---|---|
| OUT-01 | 3D 播放 | 不做 | — | — | `[-]` | [02](research/02-formats-codecs.md) / [03](research/03-video-render-sync.md) | 需求低、渲染/片源/眼镜适配成本高；不做承诺 |
| OUT-02 | 文档/压缩包预览 | 不做 | — | — | `[-]` | [07](research/07-media-library-files.md) | 非播放器核心；用系统文件管理器/第三方 |
| OUT-03 | PVR/电视录制 | 不做 | — | — | `[-]` | [09](research/09-cast-background-pip.md) | 无 TV 调谐器/合规/存储成本；TV 仅 M3 播放 |
| OUT-04 | AI 超分 | 不做 | — | — | `[-]` | [03](research/03-video-render-sync.md) / [91](research/91-visual-effects.md) | 功耗/效果/专利/片源风险；不做营销点 |
| OUT-05 | madVR | 不做 | — | — | `[-]` | [03](research/03-video-render-sync.md) | Windows 专有渲染链；HarmonyOS 无对应管线 |
| OUT-06 | 跨平台同步 | 不做 | — | — | `[-]` | [10](research/10-app-shell-adaptive.md) / [07](research/07-media-library-files.md) | 个人使用/内部测试；账号/隐私/后端成本；跨设备 handoff 另议 P2 |
| OUT-07 | 8K | 不做 | — | — | `[-]` | [02](research/02-formats-codecs.md) | 设备/解码/带宽/功耗不现实；不进入能力矩阵承诺 |
| OUT-08 | 全 Dolby Vision Profile | 不做 | — | — | `[-]` | [02](research/02-formats-codecs.md) | 仅 K-24 选择性 DV；全 Profile 不承诺 |
| OUT-09 | 独立文件夹视图/目录树浏览 | 不做 | — | — | `[-]` | [07](research/07-media-library-files.md) | L-07 只做扫描导入、L-09 只做文件夹筛选；不做目录树/面包屑/逐层进入的独立文件浏览器；若产品改判需新增 ID 并单独立项 |

### 4.21 统计与完整性自检

| 维度 | 数值 | 说明 |
|---|---:|---|
| 功能总数 | 215 | 215 个唯一 ID；另 9 个 Out 不计入 |
| 优先级 | P0 119 / P1 74 / P2 22 | 与 inventory 一致；原 P1/M2 的 N-11/N-12 调整为 P2/M3 |
| 验收等级 | E 132 / D 53 / C 30 | 每行一个主等级；逐行重算（2026-11-10），N-03 为 C |
| 目标里程碑 | M0.5 1 / M1-C 89 / M1-C/M1.5 31 / M1.5 3 / M2 69 / M3 22 | 合计 215 |
| 域计数 | K 40 / P 18 / G 27 / S 17 / A 14 / L 21 / N 18 / C 18 / V 13 / X 14 / T 15 | 与 inventory 1.2 节一致 |
| ID 唯一性 | 215/215 | 逐行提取，0 重复 |
| 域表覆盖 | 19 组 | 01–13、90–94 共 18 份文档；06 拆播放控制/手势两组，10 含 G/C 混合组 |
| 28 组覆盖 | 28/28 | 119 个 P0 ID 全部可回溯；详见 §5 |

本表统计功能定义。当前进度见各功能行及 §7。


---

## 5. M1 P0 28 项验收组

> 28 项是**验收组**，不是 28 个功能 ID；119 个 P0 ID 是执行单位。组内同一 ID 可被多个组引用（共享能力），不重复计数。M1-C 验 E 段；M1.5 验 D/C 段；两段不能互相替代。
>
> **2026-11-12 状态**：上表保留组定义与 D/C 初始口径；M1-C E 覆盖与组级状态见 §5.1。D/C 仍全部 OPEN，不签收；不得因 M1-C 集成 PASS 给任何 D/C 组标 `[x]`。

| # | 种子项（P0/M1） | 覆盖 ID（P0 拆解） | 验收等级 | M1-C 口径 | M1.5 / D/C 证据状态 |
|---:|---|---|---|---|---|
| 1 | 播放内核与格式矩阵 | K-01、K-02、K-03、K-04、K-09、K-13、K-14、K-18、K-19、K-20、K-25、K-26 | **E + C + D** | 状态机/Router/矩阵/错误路径 | K-18..K-20 为 C、K-01/K-04/K-13 含 D 子能力，**均未验收**；格式矩阵逐设备探测，不承诺全格式 |
| 2 | 硬解优先/软解回退/失败诊断 | K-10、K-11、K-12、K-21 | E + C/D | 策略/诊断/回退 | K-11/K-12/K-21 为 C/D，**未验收**；无真机不得称硬解达标 |
| 3 | A/V 同步与 seek/起播/暂停/恢复 | K-05、K-06、K-07、K-33、P-01、P-02 | E + D | 状态机/seek/首帧 | 真机音频延迟 D **未验收**；模拟器只 1080p30 H.264 软解 |
| 4 | 手势/触摸锁/边缘防误触/屏幕锁定 | G-01、G-02、G-03、G-04、G-05、G-06、G-07、G-08、G-09 | E + D | 手势矩阵/锁/防误触 | 真机触控/折叠 D **未验收** |
| 5 | 画面比例/裁剪/旋转/缩放/安全区/方向锁 | G-06、G-08、G-10、G-11 | E + D | 预设/旋转/安全区/方向锁 | 折叠/多窗口 D **未验收** |
| 6 | 倍速 0.25-4x/音调/长按/记忆 | P-03、P-04、P-05、P-06 | E + D | 范围/长按/记忆 | 音调质量 D **未验收** |
| 7 | A-B/逐帧/章节 | P-07、P-08、P-09 | E + D | 边界/章节/逐帧 UI | E 见 §5.1（F10a，MP4 chpl）；逐帧硬解精度 D **未验收** |
| 8 | 单手/无障碍布局 | G-12、G-13、T-03、T-04 | E + D | 单手/焦点/大字/高对比 | 读屏真机 D **未验收** |
| 9 | 断点续播/完成行为 | P-10、P-11、L-08 | E | 阈值/询问/连播/循环/停住/退出 | E 主路径通过续播和结束卡，另有顺序连播及询问取消的模拟器证据。详见 §5.1 |
| 10 | 播放列表/队列 CRUD/排序/多选/去重/搜索 | L-11、L-12、G-16 | E | CRUD/拖拽/多选/去重/搜索 | E 部分通过播放列表 CRUD、收藏、多选及本地切换、筛选拖动、队列恢复与清空。详见 §5.1 |
| 11 | 媒体库基础（导入/历史/继续/搜索/排序/隐私排除） | L-01、L-02、L-03、L-04、L-05、L-07、L-08、L-09、L-14 | E + D | Picker/沙箱/扫描/搜索/排除 | Picker/PhotoPicker 真机 D **未验收**；不申请受限权限 |
| 12 | 媒体信息面板 | G-14、L-05 | E | 字段/诊断/复制 | E 见 §5.1（F10a，脱敏端到端 P1）；API23+ 统计需门控；D **未验收** |
| 13 | 字幕工作流（SRT/VTT/ASS/SSA/基础/SMI/SUB best-effort/编码/自动匹配/延迟/样式/防重叠/记忆） | S-01、S-02、S-03、S-04、S-05、S-06、S-07、S-08、S-09、S-11 | E + D | 格式/编码/匹配/样式/防重叠/记忆 | 复杂 ASS/字体 D **未验收**；PGS 见 S-12 P1/M2 |
| 14 | 双字幕/音轨/字幕轨 | S-10、S-06、K-08、A-01、G-17 | E + D | 双字幕/切轨/入口 | 双 ASS 性能 D **未验收** |
| 15 | AVSession/通知/锁屏/耳机/音频焦点 | C-01、C-02、C-03、A-04、A-05、A-06 | **D + E** | 状态机/错误路径/置灰（E）；真机 D 不在 M1-C | 真机播控中心/锁屏/通知/耳机/焦点 D **未验收**；M1-C 只签收 E 状态机 |
| 16 | 后台/PiP/息屏音频 | C-08、C-09、C-10、C-11、A-13 | **D** | 状态机/入口/错误路径（E 段） | M1.5 真机验收；D **未验收**；M1-C 只签收 E 状态机；PiP/TV/后台受设备限制 |
| 17 | 睡眠定时/保持亮屏 | P-16、P-17 | E + D | 定时/取消/亮屏策略 | E 见 §5.1（F10a）；后台/息屏组合 D **未验收** |
| 18 | 分享/导出 | G-18、G-27、X-12 | E | 系统分享/Open With/深链校验 | E partial 见 §5.1（F11）；系统隐式 Open With/分享目标 D **未验收**；不做 DRM 绕过；M3U 导出 L-13 P1/M2 |
| 19 | 首次启动/权限引导/隐私 | X-01、X-02、X-03、X-06、X-07、X-12 | E + D | 引导/拒绝路径/隐私锁/日志/TLS | 生物识别/权限真机 D **未验收** |
| 20 | 空态/错误态/重试/诊断 | G-15、K-10、T-08 | E | 分类错误/重试/诊断导出 | E 主路径通过错误卡、重试、指标和详细诊断保存。详细模式说明已在模拟器复验，详见 §5.1 |
| 21 | 无障碍 | G-13、T-03、T-04 | E + D | 语义/焦点/大字/高对比/减少动效 | 读屏真机 D **未验收** |
| 22 | i18n 简中/繁中/英 | T-01、T-02 | E | 三语/长度/RTL 准备 | E 部分通过简中、英文播放器及繁体切换。全界面与格式待补，详见 §5.1 |
| 23 | 主题深/浅/系统/AMOLED/动效分级 | V-01、V-02、V-03、V-04、V-05、V-09、V-13 | E | 主题/动效分级/播放态禁用重特效 | E 部分 PASS（主题/动效分级/播放态重特效禁用）；AMOLED 四种主题已单列模拟器子范围，V-13 待验；HDS/材质 V-10..V-12 为 M2/C+D，不在本组；详见 §5.1 |
| 24 | 手机/平板/折叠/多窗口基础 | G-21、G-22、G-26、C-17 | E + D | 断点/栅格/分屏基础 | 多窗口/折叠 D **未验收**；完整形态 G-23 P1/M2 |
| 25 | 隐私锁基础 | X-03 | E + D | PIN/锁定/失败次数 | E 见 §5.1（F11）；生物识别/最终 HAP 锁页 UI D **未验收** |
| 26 | 性能预算/设备分级/自动降级 | T-11、T-12、T-13、T-14、K-12 | E + D/C | 预算/分级/降级策略 | 真机基准/soak D/C **未验收**；无真机不得称性能达标 |
| 27 | HTTP/HTTPS/HLS/DASH 能力探测 + URL 历史/headers | N-01、N-02、N-03、N-05、N-06 | E + C | 播放/探测/历史/headers/Range | DASH/DRM C **未验收**；直播延迟 D **未验收** |
| 28 | HDR10/HLG/10bit/4K60/帧率/AV1 能力探测与回退 | K-12、K-21、K-22 | **C** | 探测/回退/提示（E 段） | E 探测/提示见 §5.1（F12）；C **未验收**；M1.5 真机 HDR/4K60/AV1；不签收实播 |

**28 项自检**：

- 28/28 有覆盖 ID；编号 1..28 连续；119 个 P0 ID 全部可回溯；覆盖列无 P1/P2 ID。
- 组 1/2/26/27/28 含 C 或 C 边界；组 2/3/4/5/6/7/8/11/13/14/15/17/19/21/24/25/26/27 含 D 或 D 边界；组 15 主等级 D、组 16 主等级 D、组 28 主等级 C；D/C 均写“未验收”。
- 组 9/10/12/18/20/22/23 主等级为 E（组 12 的 G-14 统计准确性另有 D 未验收）；2026-11-12 状态见 §5.1，仍无组达到全量 `[x]` 条件，不能因“无 D”直接标 `[x]`。
- **M1-C 出口不得写“28/28 E”**：纯 E 组签 E；D/C 组只签 E 状态机/错误路径，D/C 归 M1.5/M1-A（94 §12.1/§12.4）。
- 组 2/13/26/27/28 是“C/D 证据最可能拖期”的组，M1.5 优先排期；组 1/11/15/16/19/24 有跨域依赖，需 owner 协调。
- 28 组是否过宽仍是 RR-11；组内增强项可下沉，但不新增 P0 组、不缩水组边界。

### 5.1 M1-C 28 组状态对照（2026-11-12）

> 口径：E 证据来自 `F1-engine-a.md`…`F7-metrics.md`、`M1C-integration.md`（final HAP `7e047247…`，59 图）及 `F8-network-sources.md`、`F10a-advanced-controls.md`、`F11-openwith-share-privacy.md`、`F12-codec-capability.md`（各自独立构建）。`E PASS` = 该组 E 段主路径已通过；`E partial` = E 段部分通过；两者均只表示 E 段，不代表组完成，D/C 仍 OPEN，不标 `[x]`、不签收。`[~]` = E 主路径/部分 PASS，但组仍未完成（存在 E 子项缺口，或 D/C OPEN）；`[x]` = 纯 E 且全部 E 子项已验；本轮无组满足 `[x]`；`[ ]` = 本轮证据未覆盖，保持未验收。**D/C 组一律不标 `[x]`，D/C 不签收。**

| # | 组 | M1-C 状态 | 说明（E / D-C） |
|---:|---|---|---|
| 1 | 播放内核与格式矩阵 | `[~]` | E 主路径 PASS（F1 三源/状态机/404）；K-18..K-20 C、K-25/K-26 未单列；D-C OPEN |
| 2 | 硬解优先/软解回退/失败诊断 | `[~]` | K-10 本地准备失败、诊断入口及返回通过模拟器 E。K-11/K-12/K-21 C/D、D-C 待验。[K-10 主包复验](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/F1-engine-a.md#2026-11-23-k-10-本地准备失败与诊断) |
| 3 | A/V 同步与 seek/起播/暂停/恢复 | `[~]` | E 主路径通过 F1 状态机和 F2 P-01/P-02。普通签名包补验可见滑尺点击与滑块拖动各单次提交。K-33 未单列，D 待验。[P-02 普通签名包滑尺拖动](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/F2-player-ui.md#p-02-普通签名包滑尺拖动) |
| 4 | 手势/触摸锁/边缘防误触/屏幕锁定 | `[~]` | E 主路径 PASS（F2）；G-06 捏合仅代码路径；D OPEN |
| 5 | 画面比例/裁剪/旋转/缩放/安全区/方向锁 | `[~]` | E 主路径 PASS（F2/集成 contain/比例/旋转/安全区）；G-06 捏合仅代码路径；D OPEN |
| 6 | 倍速/音调/长按/记忆 | `[~]` | E 主路径 PASS（1.5x/长按 2x/默认倍速）；P-04 音调质量、P-06 文件级记忆未单列；D OPEN |
| 7 | A-B/逐帧/章节 | `E PASS` | E PASS（F10a：A-B 设点/循环/校验/标记、逐帧 ±1/帧率归一、MP4 chpl 3 章列表/跳转）；MKV 章节代码完成未运行（P1）；逐帧精度 C/P1；D OPEN |
| 8 | 单手/无障碍布局 | `[~]` | E 部分 PASS（单手/无障碍属性/大字/高对比）；读屏真机 D OPEN |
| 9 | 断点续播/完成行为 | `[~]` | E 主路径通过续播、继续观看、结束卡。2026-11-23 补验顺序连播、尾项停住、询问取消与到期、策略优先级、单集和列表循环。覆盖合成本地列表，后台完成待验。[P-11 询问到期与列表循环](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/M2-playlist.md#p-11-询问到期与列表循环主包复验) |
| 10 | 播放列表/队列 CRUD/排序/多选/去重/搜索 | `[~]` | E 部分通过播放列表 CRUD、收藏、多选和删除。2026-11-23 补验单轮随机、当前项删除、筛选拖动、冷启手动恢复与清空。万项负载、批量操作和自动跨轮待设备验证。[L-12 队列编辑与恢复](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/M2-playlist.md#l-12-队列编辑与冷启恢复) |
| 11 | 媒体库基础 | `[~]` | E 主路径 PASS（Document Picker/沙箱/扫描/搜索）；Photo/Audio Picker 实际导入、L-14 未验证；D OPEN |
| 12 | 媒体信息面板 | `E PASS` | E PASS（F10a：G-14 字段/未知回退/复制/路径脱敏）；LAN 打码、URL 标题脱敏、原始分辨率/位深端到端复验 P1；D 未验收（统计准确性/API23+ 门控） |
| 13 | 字幕工作流 | `[~]` | E 主路径 PASS（SRT/VTT/ASS/SSA/编码/双字幕/防重叠）；SMI/SUB、offset 视觉、内嵌轨未验收；D OPEN |
| 14 | 双字幕/音轨/字幕轨 | `[~]` | E 主路径通过双字幕、音轨切换和入口。独立 v4 确认 DASH #2 轨道与回调，主包补验外挂避让与 MKV #3。诊断包补验 MKV 中英文单轨画面，关闭时 SDK 拒绝取消。DASH 覆盖、双轨、稳定关闭和真机 D 待验。[S-06 MKV 诊断复验](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/F3-subtitles.md#s-06-mkv-诊断包选轨与关闭) |
| 15 | AVSession/通知/锁屏/耳机/音频焦点 | `[~]` | E PASS（F6 状态机/媒体键/通知/锁屏/焦点基础）；真机 D-C OPEN |
| 16 | 后台/PiP/息屏音频 | `[~]` | E 部分 PASS（F6 后台任务、F1/S3 PiP 探针）；息屏音频未验证；D OPEN |
| 17 | 睡眠定时/保持亮屏 | `E PASS` | E PASS（F10a：15/30/60/90/自定义、倒计时/渐弱暂停/取消/后台补算；播放态亮屏、暂停/后台/纯音频释放）；真机息屏/省电策略 D OPEN |
| 18 | 分享/导出 | `E partial` | E partial（F11：显式 file Want/hyplayer 深链/热启动替换/非法输入拒绝/系统分享面板拉起 PASS）；系统隐式 Open With 被系统图库接管、分享目标投递、content:// 成功路径 D 未验收 |
| 19 | 首次启动/权限引导/隐私 | `[~]` | E 部分通过权限拒绝与日志基础。F11 验证冷启隐私窗口与诊断构建 PIN 流程，11-22 补验首启仅本地、设置页启用和撤回网络。模拟器已复验直播表单的首个 HTTPS 来源。最终安全窗口操作、后续请求及真机 D 待验。[集成首启与联网同意](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/M2-integrated-audit-20261122.md#模拟器验证) · [F11 隐私锁](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/F11-openwith-share-privacy.md) · [X-07 首个 HTTPS 来源复验](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/N04-http-flv-20261123.md#x-07-首个-https-来源复验) |
| 20 | 空态/错误态/重试/诊断 | `[~]` | E 主路径通过 404、错误卡、重试和指标。2026-11-23 补验详细播放诊断 ZIP 保存、解压及校验。后续装机通过基础与详细说明的双向切换。[T-08 播放诊断导出](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/T08-playback-diagnostics-20261123.md) |
| 21 | 无障碍 | `[~]` | E 部分 PASS（无障碍属性/焦点/减少动效）；读屏真机 D OPEN |
| 22 | i18n 简中/繁中/英 | `[~]` | E 部分通过。简中、繁中、英文各 1,097 项资源核对通过，繁体切换通过设置即时渲染和媒体库、文件页冷启实测。全界面、格式及分享待验。[T-01 繁體中文切换](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/T01-language-switch-20261123.md) · [英文播放器](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/T09-player-i18n-20261122.md) |
| 23 | 主题/动效分级 | `[~]` | E 部分 PASS（浅/深/跟随系统/减少动效/播放态重特效禁用）；AMOLED 四种主题已完成模拟器子范围复验，V-13 待验；纯 E 未全量签收 |
| 24 | 手机/平板/折叠/多窗口基础 | `[~]` | E 部分 PASS（phone/tablet/foldable 响应式）；2in1/多窗口 D OPEN |
| 25 | 隐私锁基础 | `E PASS` | E PASS（F11：PIN 加盐 verifier、冷启动锁页+窗口隐私模式、5 次退避/正确 PIN 解锁（诊断构建）、文件页/播放列表/AVSession/overlay 过滤、verifier 缺失 fail-closed）；最终 HAP 锁页 UI、生物识别 D OPEN |
| 26 | 性能预算/设备分级/自动降级 | `[~]` | F7 埋点和指标已验。T-12 补模拟器默认中档与预取恢复、宿主迟滞及上限。性能预算、其余降级动作与 D/C 待验。[T-12 自动分级验证](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/T12-adaptive-performance-20261123.md) |
| 27 | HTTP/HTTPS/HLS/DASH 能力探测 | `[~]` | E 部分 PASS（F1 HTTP/HLS）；DASH 实播未验收；C-D OPEN |
| 28 | HDR10/HLG/10bit/4K60/帧率/AV1 | `E PASS` | E PASS（F12：探测页/NAPI API 门控/unknown 口径；模拟器仅软解，HEVC/VP9/AV1 未发现，HDR unknown）；C/D 未验收（真机硬解/HDR/4K60/secure） |

**对照摘要**：

- `[~]` 的组：1-6、8-11、13-16、19-24、26-27（共 22 组）；E 主路径/部分 PASS，但组仍未完成（存在 E 子项缺口或 D/C OPEN），不标 `[x]`。
- `E PASS`（E 段通过，D/C OPEN）：7、12、17、25、28；`E partial`：18（共 6 组）。E PASS/E partial 均不表示组完成或 D/C 签收；第 7/17/25 组的 D 子能力、第 12 组 G-14 的 D 项、第 28 组 C 项仍未验收。
- 所有含 D/C 的组（1-8、11、13-17、19、21、24-28）均 D/C OPEN，不签收；第 15 组（D+E）、第 16 组（D）、第 28 组（C）不得按 E 标 `[x]`；第 18 组为纯 E 但仅 partial，不标 `[x]`。
- 本对照只更新组级状态，不改变 §4 功能行主等级、E/D/C 统计（132/53/30）与 D/C 口径。

---

## 6. 性能门槛表

> 数值唯一源：`92-performance.md` §3.3/§5/§6/§13；本表逐行使用 92 的 `PB-*` 预算 ID，不另立数值。本表只摘录 M1-A/M1.5 的必测门禁；完整 40+ 指标、测量方法、工具/环境规范以 92 为准。`T`=target，`G`=guardrail，`F`=fail（超过 F 判失败/必须降级）。所有数值是目标值；当前无真机实测，D/C 一律 `NOT_ACCEPTED`/`BLOCKED`，E 为“待执行”。

| 预算 ID | 场景/指标 | 目标 T | 护栏 G | 失败 F | 实测 | 设备 | 证据状态 |
|---|---|---|---|---|---:|---|---|
| PB-START-01 | 冷启动 Shell 首帧 | 500ms 模拟器 / 800ms 中端 / 1.2s 低端 | 1.2s | 2.0s | — | DEV-01（E）/ DEV-02..07（D，未就绪） | E 待执行；D 未验收 |
| PB-START-02 | 冷启动应用首帧 | 1.2s 中端 | 1.5s | 2.5s | — | DEV-02..07 | D **未验收** |
| PB-START-03 | 热启动恢复首帧 | 200ms | 500ms | 1.0s | — | DEV-02..07 | D **未验收** |
| PB-OPEN-01 | 本地 1080p30 打开→首帧 | 300ms | 500ms | 800ms | — | DEV-01（E）/ DEV-02..07（D） | E 待执行；D 未验收 |
| PB-OPEN-02 | HTTP 1080p LAN 首帧 | 800ms | 1.2s | 2.0s | — | DEV-01（E）/ DEV-02..07（D） | E 待执行；D 未验收 |
| PB-OPEN-03 | HLS VOD 1080p 首帧 | 1.5s | 2.5s | 3.5s | — | DEV-01（E）/ DEV-02..07（D） | E 待执行；D 未验收 |
| PB-OPEN-04 | DASH VOD 1080p 首帧 | 1.5s | 2.5s | 4.0s | — | DEV-02..07 | C/D **未验收**；DASH 边界待验证 |
| PB-OPEN-06 | 本地 4K60 HEVC 首帧 | 500ms | 800ms | 1.5s | — | DEV-02/05/06 | D **未验收**；仅硬解 |
| PB-OPEN-08 | 引擎回退 B/C 首帧 | 1.5s 本地 / 3s 网络 | 2.5s/4s | 4s/6s | — | DEV-02..07（M2） | D **未验收**；M2 |
| PB-OPEN-09 | Surface/后台恢复首帧 | 300ms | 500ms | 800ms | — | DEV-02..07 | D **未验收** |
| PB-SEEK-01 | 本地 1080p 关键帧 seek | 120ms | 200ms | 350ms | — | DEV-01（E）/ DEV-02..07（D） | E 待执行；D 未验收 |
| PB-SEEK-02 | 本地 1080p 精确 seek | 250ms | 350ms | 600ms | — | DEV-01（E）/ DEV-02..07（D） | E 待执行；D 未验收 |
| PB-SEEK-03 | 网络 LAN seek | 400ms | 800ms | 1.5s | — | DEV-02..07 | D **未验收** |
| PB-SEEK-05 | 4K 本地关键帧/精确 seek | 200ms/400ms | 400ms/700ms | 800ms/1.2s | — | DEV-02..07 | D **未验收** |
| PB-SWITCH-01 | 音轨切换 | 300ms | 500ms | 1.0s | — | DEV-01（E）/ DEV-02..07（D） | E 待执行；D 未验收 |
| PB-SWITCH-02 | 字幕轨切换 | 100ms | 200ms | 500ms | — | DEV-01（E）/ DEV-02..07（D） | E 待执行；D 未验收 |
| PB-SWITCH-04 | 100 次切轨成功率 | ≥99.5% | ≥99% | <99% | — | DEV-02..07 | D **未验收**；T-14 |
| PB-DEC-01 | 1080p30 硬解应用/整机 CPU | 15%/15% | 25%/20% | 35%/30% | — | DEV-02..07 | D **未验收** |
| PB-DEC-02 | 1080p30 软解应用/整机 CPU | 45%/25% | 60%/35% | 75%/45% | — | DEV-01（E）/ DEV-02..07（D） | 模拟器相对回归待执行；D 未验收 |
| PB-DEC-03 | 4K60 硬解应用/整机 CPU | 25%/25% | 35%/30% | 50%/40% | — | DEV-02/05/06 | D **未验收** |
| PB-DEC-04 | 4K60 HDR 掉帧/功耗 | <0.5% / +10% | <1% / +20% | >2% / +30% | — | DEV-02/05/06 | D **未验收** |
| PB-MEM-01 | 1080p30 PSS | 180MB | 250MB | 350MB | — | DEV-01（E）/ DEV-02..07（D） | E 待执行；D 未验收 |
| PB-MEM-02 | 4K60 PSS | 400MB | 500MB | 600MB | — | DEV-02..07 | D **未验收** |
| PB-PWR-01 | 1080p30 硬解整机功耗 | 2.5W | 3.0W | 4.0W | — | DEV-02..07 | D **未验收**；功率计 |
| PB-PWR-03 | 4K60 SDR 整机功耗 | 4.5W | 5.5W | 7.0W | — | DEV-02..07 | D **未验收** |
| PB-PWR-04 | 4K60 HDR 整机功耗 | 5.5W | 6.5W | 8.0W | — | DEV-02..07 | D **未验收** |
| PB-AV-01 | A/V drift | p95 ≤40ms | p99 ≤80ms | max >200ms | — | DEV-02..07 | D **未验收** |
| PB-AV-02 | 2h 漂移斜率（首尾差） | ≤20ms | ≤40ms | >80ms | — | DEV-02..07 | D **未验收** |
| PB-FRAME-01 | 1080p30 掉帧/10min | <0.2% | <1% | >2% | — | DEV-01（E）/ DEV-02..07（D） | E 待执行；D 未验收 |
| PB-FRAME-03 | 4K60 掉帧/10min | <0.5% | <1% | >2% | — | DEV-02..07 | D **未验收** |
| PB-UI-01 | OSD 显隐总预算 | ≤4ms/帧（布局/绘制/动画，不是重效果预算），60fps | 8ms/帧 | >16ms/帧 | — | DEV-01（E）/ DEV-02..07（D） | E 待执行；D 未验收；播放态重效果目标 0 |
| PB-SUB-01 | SRT/VTT cue 渲染 | ≤2ms | 4ms | 8ms | — | DEV-01（E）/ DEV-02..07（D） | E 待执行；D 未验收 |
| PB-SUB-03 | 复杂 ASS/libass 每帧 | ≤8ms | 12ms | 16ms | — | DEV-02..07（M2） | D **未验收**；M2 |
| PB-THUMB-01 | 缩略图单张 1080p | ≤120ms | 200ms | 400ms | — | DEV-02..07（M2） | D **未验收**；M2 |
| PB-LIB-02 | 1 万条库搜索 p95 | ≤250ms | 400ms | 800ms | — | DEV-02..07 | D **未验收** |
| PB-NET-05 | SMB 连接/读吞吐/seek | 2s / ≥1.2× 码率 / 500ms | 3s / 1.1× / 800ms | 5s / <1× / 1.5s | — | DEV-02..07（M2） | D **未验收**；M2 |
| PB-CAST-01 | 投屏首帧 | 3–8s | 10s | 15s | — | DEV-02..07 + 接收端（M2） | D **未验收**；M2 |
| PB-CAST-03 | 投屏代理吞吐/CPU/内存 | 20MB/s、<5%、32MB | 15MB/s、8%、48MB | <10MB/s、12%、64MB | — | DEV-02..07（M2） | D **未验收**；M2 |
| PB-BG-01 | 后台音频 30min 断音/CPU | 0 次 / 30–60% | 1 次 / 70% | >1 次 / 90% | — | DEV-02..07 | D **未验收** |
| PB-BG-02 | PiP 启动/首帧/100 次泄漏 | 300ms/100ms/0 泄漏 | 500/200ms | 800/300ms | — | DEV-02/05/06 | D **未验收** |
| PB-MOTION-01 | 动效帧耗时 | 16.7ms@60 / 8.3ms@120 | 1.5× | 2× | — | DEV-01（E）/ DEV-02..07（D） | E 待执行；D 未验收 |
| PB-SOAK-01 | 8h soak | 0 崩溃/冻屏；PSS ≤10% 且 ≤50MB；fd 0 增长 | 1 次/≤15% | >1 次/>20% | — | DEV-02..07 | D **未验收** |
| PB-SOAK-02 | 1000 seek | ≥99.5%，P95≤500ms | ≥99%，800ms | <99%，1.5s | — | DEV-02..07 | D **未验收** |
| PB-SOAK-03 | 100 切轨（soak） | ≥99%，P95≤2s，音频断≤300ms | ≥98%，3s | <98%，5s | — | DEV-02..07 | D **未验收** |

**性能门禁规则**：

- 只有 target 达标才算达标；guardrail 内需记录并排期；超过 fail 必须降级或判失败。
- `startRenderFrame` 只代表“送到显示模块”，不等于扫描上屏；必须用相机/系统帧统计交叉验证。
- `hidebug.getCpuUsage()` 返回 0–1 小数（0.5=50%），分母未在 d.ts 说明；不得直接乘核数；报告同时给 Profiler 进程/单核与 `getSystemCpuUsage()` 整机值。
- `getPss()` 读 `/proc` 且含共享库，采样放 TaskPool/worker；`getGraphicsMemorySync()` 可能耗时数秒，主线程禁用。
- 热节流、电量、亮度、音量、网络、后台必须记录；温度 >40°C 或 thermal ≥HOT 时结果标“受热影响”，不得直接比较。
- 样本 <5 不给 p95，<20 不给 p99；冷/热启动分开；A/B 交替；每组前回基准温度。
- `PB-SWITCH-04`（常规 100 次切轨，T ≥99.5%/G ≥99%）与 `PB-SOAK-03`（soak 中 100 切轨，T ≥99%/G ≥98%）口径不同；94 §6.4/§11.1 已按 92 分开填写，不能混用。
- 无真机时 D/C 项 `NOT_ACCEPTED`；模拟器数据只可写“相对回归通过”，不得写“性能达标”。

---

## 7. 进度日志

> 初始只有一条。后续每条必须写：日期、阶段/里程碑、功能 ID 或范围、状态变化（`[ ]→[~]→[x]/[!]`）、证据链接、操作者/审阅者。

| 日期 | 阶段/里程碑 | 状态 | 摘要 | 证据/链接 |
|---|---|---|---|---|
| 2026-11-26 | M1-C V-02、T-15 | V-02 进行中，M1-A 待签收 | 播放器减少动效修正版合入并复查设置冷启动和控制条，M1-A 必需用例定义补齐。Codex 实施与独立复核。 | [播放器复验](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/F2-player-ui.md#2026-11-26-v-02-播放器减少动效复验) · [用例核验](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/T15-evidence-check-20261122.md#2026-11-26-视觉与动效真机用例) |
| 2026-11-26 | M2 A-02、K-15、N-08、N-10、C-04、C-06 | 进行中 | Codex 验证隔离探针的 NORMAL 实际路由，复核归档的 WebDAV、DLNA、选择器和回滚子范围。发布与真机条件待验。 | [音频路由](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/artifacts/k15-av-fast-8944c67b/verification.json) · [网络记录](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/F8-network-sources.md#4-实测矩阵) · [投屏回滚](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/C06-cast-recovery-20261125.md) |
| 2026-11-10 | Phase R（未进入 M0） | **调研进行中** | 00 inventory v1.0 + 01–13、90–94 首版完成（v0.1/v1.0 混合）；18 份文档已做本域自检，README 第 5 节独立 review 尚未执行；本文建立，215 项功能全部 `[ ]`；未写业务代码 | `docs/research/`；本文 §11 |
| 2026-11-10 | Phase R 收口 | **调研完成，待复核** | 本轮 workflow 独立审核（技术/完备/动效/安全/产品+红队）完成；8 个 P0/46 个 P1 回填；创建 `DECISIONS.md`、`REVIEWS.md`；M2/M3 计数改 70/21（历史口径；终稿 N-12 移 M3 后为 69/22）；所有功能仍 `[ ]`；未写业务代码 | `docs/REVIEWS.md`、`docs/DECISIONS.md`；本文 §11 |
| 2026-11-10 | Phase R 文档评审 v1.1 | **文档级 P0/P1 已修复；证据门禁 OPEN；待人类签字/红队复核** | 红队 v1 复核 FAIL（11 P0/20 P1）；本轮回填 K-04 Surface 口径、8h soak 100 切轨 ≥99%、E/D/C=132/53/30、N-13 计数、§3.9 22 项、REVIEWS/GATES 台账；M2 69（统计含 N-13；实际交付 68）/M3 22；证据门禁 G-E1..G-E9、G-T1..G-T10 全部 OPEN；所有功能仍 `[ ]`；未写业务代码；N-12 移 M3 | `docs/REVIEWS.md` v1.2、`docs/GATES.md`、`docs/REVIEWS_REDTEAM_v1.md` |
| 2026-11-10 | W0 M0 环境/骨架 | **done** | E0.1 make/nasm/MSYS2 + env；E0.2 phone AVD；E0.3 Stage 骨架；E0.4 signed HAP 安装/启动 phone+tablet；E0.5 6 张视觉基线。PASS_WITH_NOTES：phone 横屏/2in1 未验收 | `docs/EXECUTION_STATE.md`、`docs/evidence/E0.*` |
| 2026-11-10 | W1 S1 native 构建 | **done** | FFmpeg 9.0.2（LGPL/禁网）+ libcurl + libsmb2 6.3 + OpenSSL 双 ABI；16 项哈希/SONAME/$ORIGIN/16KB align/无 GPL 符号/无 legacy.so；G-E2/E3/E4 OPEN | [S1-native-build.md](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/S1-native-build.md)、`docs/native/SBOM-draft.md` |
| 2026-11-10 | W1 S2 AVPlayer 探测 | **done** | 本地 rawfile/HTTP/HLS 实播、seek/1.5x、404 错误；HLS setMimeType 坑已规避；E 级证据；D/C 未验收 | [S2-avplayer-probe.md](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/S2-avplayer-probe.md) |
| 2026-11-10 | W1 S3 Surface/PiP | **done** | SurfaceLease/epoch/pin/lost/rebind；foldable 旋转/后台、phone PiP、surface loss 恢复；F1 强制修失效 ID/epoch fence/resume 竞态；phone 方向移交 F2 | [S3-surface-lease-pip.md](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/S3-surface-lease-pip.md) |
| 2026-11-10 | W2 F1 Engine A | **done（E 级 PASS_WITH_NOTES）** | PlaybackEngine/MediaSpec/PlayerController/AvPlayerEngine 正式化；三源、seek/倍速/404、rotate/PiP 回归、S3 三项修复；接口冻结供 F2-F5；D/C 未验收 | [F1-engine-a.md](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/F1-engine-a.md) |
| 2026-11-12 | W2 F2-F7 | **done（E 级 PASS_WITH_NOTES）** | F2 播放器 UI/手势、F3 字幕、F4/F5 壳/媒体库/设置/主题/i18n、F6 AVSession/后台、F7 指标均 E 级 PASS_WITH_NOTES；D/C 未验收 | [F2-player-ui.md](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/F2-player-ui.md)、`F3-subtitles.md`、`F4F5-library.md`、`F4F5-shell.md`、`F6-session-background.md`、`F7-metrics.md`；`docs/EXECUTION_STATE.md` |
| 2026-11-12 | W2 M1-C 集成（F1-F7 + 集成） | **done（E 级 PASS_WITH_NOTES）** | F1-F7 + 集成回归完成；final HAP signed `7e047247…`；59 图；默认倍速/续播/双字幕/后台/比例/控制条复验；E 级 PASS_WITH_NOTES；D/C/2in1/真机/音频焦点/surface recovery/PGS/VobSub 位图字幕等未验收 | [M1C-integration.md](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/M1C-integration.md)；[screenshots/M1C/](https://github.com/zbhydra/hy-player/tree/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/screenshots/M1C)；F1-F7 证据见上两行 |
| 2026-11-12 | W3 M2 F8 网络来源 | **done（E 级 PASS_WITH_NOTES；D/C 未验收）** | WebDAV/DLNA mock 链路 E 通过：PROPFIND 强制头/207、中文与空格目录、Basic 播放、401 重输密码、代理 TTL、安全校验；自动 SSDP/真实 NAS/真机/性能 D 未验收；G-E1/G-E5/G-E6/G-E7 OPEN | [F8-network-sources.md](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/F8-network-sources.md) |
| 2026-11-12 | W3 M2 F10a 播放进阶 | **done（E 级 PASS_WITH_NOTES）** | A-B 设点/循环/校验/标记、逐帧 ±1/帧率归一、MP4 chpl 3 章列表/跳转、睡眠定时/亮屏、媒体信息字段/复制/路径脱敏 E 通过；MKV 章节、逐帧串行化/精度、媒体信息脱敏端到端为 P1；真机息屏/帧精度 D 未验收 | [F10a-advanced-controls.md](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/F10a-advanced-controls.md) |
| 2026-11-12 | W3 M2 F11 系统入口/隐私 | **done（E partial / PASS_WITH_NOTES）** | 显式 file Want、hyplayer 深链、热启动替换、非法输入拒绝、系统分享面板拉起、PIN/冷启动锁页+窗口隐私模式、5 次退避/正确 PIN 解锁（诊断构建）、私密项过滤 E；系统隐式 Open With/分享目标投递/最终 HAP 锁页 UI D 未验收 | [F11-openwith-share-privacy.md](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/F11-openwith-share-privacy.md) |
| 2026-11-12 | W3 M2 F12 能力探测 | **done（E 级 PASS_WITH_NOTES）** | 能力探测页/NAPI API 门控/unknown 口径 E 通过；模拟器仅软解，HEVC/VP9/AV1 未发现，HDR unknown；C/D 未验收，G-E2/G-E3/G-E4 OPEN | [F12-codec-capability.md](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/F12-codec-capability.md) |
| 2026-11-13 | W3 M1Cv2 集成/文案/P1 | **done（E 级 PASS_WITH_NOTES；残余 P1）** | 文案事实修复与可见 P1 修复独立复核 PASS_WITH_NOTES；404 卡恢复“媒体资源不存在（404）”；章节 sheet 首屏复位；More 根 sheet 英文化；network 去 G-E 内部文案、DLNA 标题/按钮重排；设置字幕行对齐；媒体信息容器回退 MP4；foldable 双字幕有效重拍；10 张 p1 图 + HAP `5cf94be3…` + 源码 `20d2b116…`。残余 P1：播放器子面板英文 locale 仍中文、network 动态 toast/a11y 中文、测试片源入口、30ms 复位、容器回退顺序；旧 m1cv2fix 产物被并行 clean 删除，日志/截图保留。设备身份审计确认 10020 phone/10021 2in1/10055 tablet/10057 foldable/5559 phone | [M1Cv2-integration.md](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/M1Cv2-integration.md) §7.19/§11/§11.2；[screenshots/M1Cv2/p1/](https://github.com/zbhydra/hy-player/tree/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/screenshots/M1Cv2/p1)；`entry/build/m1cv2p1/` |
| 2026-11-13 | W3 M2.2 L-16 海报墙 + V-08 动效 | **done（E 级 PASS_WITH_NOTES；残余 P1）** | 三视图 list→grid→poster→list 与重启持久化通过；phone 竖屏 2 列、tablet 6 列、foldable 展开 3 列/折叠 2 列、2in1 窗口 6 列，cell 宽高比 1.498–1.501；LazyForEach/PosterDataSource、首屏 150ms+4vp/600ms 窗口、reduceMotion 路径、点星不播放/长按多选/空态/私密过滤通过；选中栏英文 “Exit selection” 截断修复为 “Exit/退出”；11 图（phone 浅/深/横屏、tablet、foldable 展开/折叠/半折、2in1 窗口、选择、搜索空态、私密过滤）；`entry/build/m2poster/` signed HAP `2b901dda…`（unsigned `268f7790…`），旧 HAP `afe95555…` 保留。残余 P1：phone 横屏短视口标题/时长需滚动、缺失文件角标未设备实测（沙箱写权限）、foldable 半折无独立布局、2in1 最大化/拖拽/分屏、reduceMotion 精确帧证明；D/C 未验收 | [M2-poster-wall.md](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/M2-poster-wall.md)；[screenshots/M2/poster/](https://github.com/zbhydra/hy-player/tree/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/screenshots/M2/poster)（inventory.md） |

| 2026-11-14 | W3 M2.2b L-17 本地 NFO/手动封面 | **done（E 级 PASS_WITH_NOTES；残余 P1）** | NFO：≤2 MB、字节+解码双扫描 DTD/ENTITY/XInclude、`supportDoctype:false`、深度 64/节点 100k、CN/EN/JP/UTF-16LE/UTF-8 BOM/嵌套评分、`title>originaltitle`/`plot>outline`/`year>premiered`、`uniqueid` 落库、失败只 toast；封面：PhotoViewPicker + 文件回退、`covers/<id>-<ts>.<ext>`、先 `updatePosterPathAndWait` 再删旧、失败按 id 回滚、`.part` 清理、删除/替换目录边界并拒绝 `..`；选中栏两行（1/2 选中均无溢出），Import NFO/Choose cover 与原 5 操作全部首屏可见；列表 plot/长标题省略；`LIBRARY_VERSION=3`，重启/强停保持；16 图，signed HAP `333f992c…`（unsigned `cb0a7d7d…`），三机安装。独立复核三轮：首轮 PASS_WITH_NOTES 无 P0；次轮确认 `e6d3` 证据集自洽但新构建未入证；最终 build9 `333f992c` 复核无 P0/P1 阻塞，PASS_WITH_NOTES。残余 P1：PhotoViewPicker 真实选中未设备实测（模拟器图库空）、100 条批量未实现/未测；在线 TMDB 未实现 | [M2-nfo.md](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/M2-nfo.md)；[screenshots/M2/nfo/](https://github.com/zbhydra/hy-player/tree/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/screenshots/M2/nfo)（inventory.md）；`docs/evidence/artifacts/m2nfo-*` |

| 2026-11-14 | W3 M2.2c L-19 下载/离线 | **E 候选受阻（独立复核 BLOCK；不签收，已被 2026-11-15 重拍取代）** | 候选 a3fb2302 有队列/2 并发/完成入库/离线播放/404/HLS/校验 10 图；复核 P1：非 2xx 流任务泄漏致 Retry/Delete 卡死（404 即该路径）、安装日志晚于截图、续传 200 非 206、暂停证据不稳定；源码 8647975c 已修并三机安装，但未重拍/重审。系统 `request.downloadFile` 在 API26 模拟器 13400001/2，回退 `http.requestInStream`。D 未验收；P2 见复核文档 | [M2-download.md](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/M2-download.md)；[M2-download-review.md](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/M2-download-review.md)；[screenshots/M2/download/](https://github.com/zbhydra/hy-player/tree/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/screenshots/M2/download)（inventory.md）；`docs/evidence/artifacts/m2download-*` |
| 2026-11-15 | W3 M2.2c L-19 下载/离线 v14 | **done（E PASS_WITH_NOTES；残余 P1/P2）** | 5c4ca6cc（signed 8,421,209 B；unsigned 38562c8a；源码 38904bb5），18:41:39 安装后重拍 14 图：2 运行+1 排队（18:57:50 第三条）、暂停 3%→继续 1%（19:05:35/200）、404 19:09:46→Retry 19:10:19、校验 19:11:32/33 failed、HLS、`%74oken` 拒绝、删除 6→5/4→3/4→3、重启、离线。独立完整复核 PASS_WITH_NOTES，P0/P1 无；P2 staging/有界过滤。断点续传、后台/1GB/切网等 D 未验收 | [M2-download.md](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/M2-download.md)；`M2-download-review.md` §13；`screenshots/M2/download/`（14 图 inventory）；`artifacts/m2download-5c4ca6cc-*`、`m2download-http-v14.log`、`m2download-*-v14` |

| 2026-11-16 | W3 M2.2 S-13 TTML | **E 子范围 PASS_WITH_NOTES（独立复核 4 轮；无 P0/P1）** | 新增 SubtitleParserTtml + TTML 格式/扩展/导入入口；文本子集、样式简化提示、线性扫描/行数上限、严格时间/实体、DTD/ENTITY 拒绝、日志去敏。HAP `76ecfb14…`（unsigned `36423eb6…`，源码 `602d1d01…`），5555 安装；3 图；demo 3 cues 加载/1.7s 显示/恶意样本 toast 拒绝 | [M2-ttml.md](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/M2-ttml.md)、`M2-ttml-review.md`、`screenshots/M2/subtitle/`、`artifacts/ttml-*`、`ttml-SHA256SUMS.txt` |
| 2026-11-16 | W3 M2.2 P-15 书签 | **E 级 PASS_WITH_NOTES（独立复核 4 轮；无 P0/P1）** | BookmarkRepository + 播放器 More→书签 sheet：添加/备注（同时间±1s 去重）/列表/跳转/删除确认/导出 JSON；上限 1000/文件、500000 总量；持久化 tmp→bak→正式文件、短写校验、失败回滚、加载 fail-closed、64-bit URL key。p15c 历史主链路 + 恢复模拟器后 p15f 重启/重装保留、删除取消/确认、添加+跳转、导出通过；代码复核 4 轮 PASS_WITH_NOTES（无 P0/P1）。残余：失败注入/URL 碰撞/1000/500k/性能 | [M2-bookmarks.md](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/M2-bookmarks.md)、`M2-bookmarks-review.md`、`screenshots/M2/bookmarks/`、`artifacts/p15-*`、`p15-SHA256SUMS.txt` |
| 2026-11-16 | W3 M2.2 L-06 缩略图 | **E 子范围 PASS_WITH_NOTES（独立复核 3 轮；无 P0/P1）** | 新增 MetadataService.regenerateThumb + LibraryRepository.updateThumbPathAndWait + 单选“重生成封面”；新文件名缓存失效、await 落盘后删旧、删除条目清理新图、保存失败保留新图；HAP `453ba7d2…`（unsigned `0b070baf…`，源码 `a7c5ba9f…`），三机安装；2 图。两级队列/LRU/重试/主队列串行未实现 | [M2-thumbnail.md](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/M2-thumbnail.md)、`M2-thumbnail-review.md`、`screenshots/M2/thumbnail/`、`artifacts/l06-*`、`l06-SHA256SUMS.txt` |
| 2026-11-16 | W3 M2 安全 X-13/X-14 | **E 子范围 PASS_WITH_NOTES（独立复核 4 轮；无 P0/P1）；整项 OPEN** | 新增 X13-X14-security.md/复核记录：Wi-Fi/备份/播放列表/隐私锁/日志/权限的 STRIDE 与 E 用例；修复隐私锁后台宽限绕过、prefs fail-open、verifierMissing 重算、verifyPin/setPin 派生中断；HAP `53237b9d…`（unsigned `53c8891b…`，源码 `7aaa9a46…`），三机安装。代理/DLNA/投屏/凭据/供应链未复核；D 用例 OPEN | [X13-X14-security.md](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/X13-X14-security.md)、`X13-X14-security-review.md`、`artifacts/x13-*`、`x13-SHA256SUMS.txt` |
| 2026-11-16 | W3 M2.2c L-13 M3U/PLS | **E 子范围 PASS_WITH_NOTES（独立复核 4 轮；无 P0/P1）** | 新增 PlaylistFileService + 播放列表导入/导出 UI；UTF-8→GBK 解码、2MB/10000 限制、basename 匹配现有库、ambiguous/危险/网络分类、批量 Set 加入、导出全量成员并过滤私密。HAP `2602b1c7…`（unsigned `aed87865…`，源码 `6191dd12…`），三机安装；6 图；导出 M3U8/PLS 回读一致。范围：不复制外部文件/不解析相对目录/不导入 URL/无逐条勾选 | [M2-playlist.md](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/M2-playlist.md)、`M2-playlist-review.md`、`screenshots/M2/playlist/`、`artifacts/l13-*`、`l13-SHA256SUMS.txt` |
| 2026-11-16 | W3 M2.2c L-18 Wi-Fi 传输 | **E 实现完成（独立复核 4 轮，PASS_WITH_NOTES；无 P0/P1）；D 未验收** | 新增 WifiTransferService/Page + 设置入口 + ImportService.importPaths；仅绑定私有 IPv4、token/配对码、二维码、.part 收件箱、限速/并发/超时、关开关/离页/TTL/换网停服；新增 GET_NETWORK_INFO。复核修复启动取消竞态、上传准备残留、导入失败误删、请求头/CL/路径/日志/网络身份等。最终 HAP `3ca41678…`（unsigned `a025b000…`，源码 `414a8c4d…`），三机安装；3 图。PC 浏览器上传/GET/攻击面/吞吐 D 未验收 | [M2-wifi.md](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/M2-wifi.md)、`M2-wifi-review.md`、`screenshots/M2/wifi/`、`artifacts/l18-*`、`l18-SHA256SUMS.txt` |
| 2026-11-16 | W3 M2.2c L-20 备份/恢复 | **E 级 PASS_WITH_NOTES（独立复核 3 轮；无 P0/P1）** | 修复复核 P0/P1：快照失败中止、持久化门禁、导出上限、重复 id 预保留、短写/短读、回滚等待落盘。最终 HAP `b9db68ba…`（unsigned `71d9731e…`，源码 `d49a6cb1…`），三机安装；导出 2/1 934 B、`x/x/b1` 映射、覆盖+设置、损坏/高版本拒绝实测；前序 HAP 覆盖播放列表条目/隐私/空/超限。残余 P2 + 回滚设备故障注入缺口 | [M2-backup.md](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/M2-backup.md)、`M2-backup-review.md`、`screenshots/M2/backup/`（47 图）、`artifacts/l20c-*`、`l20c-SHA256SUMS.txt` |
| 2026-11-15 | W3 M2.2c L-20 备份/恢复 | **E 候选受阻（证据缺口；不是 PASS）** | 新增 BackupService/Types + 设置页备份与恢复：schema v1 JSON、导出/选择、预览、合并/覆盖、隐私条目过滤、pre-restore 快照、回滚、50MB/10000 上限。实测导出 3 条（1.2KB）、过滤后 2 条、恢复预览/合并、pre-restore 快照；播放列表仅空列表创建/导出。P1 未测：播放列表条目恢复、覆盖/设置恢复、损坏/高版本/回滚、独立复核 | [M2-backup.md](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/M2-backup.md)；`screenshots/M2/backup/`（7 图 inventory）；`artifacts/l20-*` |
| 2026-11-22 | W3 M2.2 L-17 TMDB 单条电影匹配 | **[~] 构建和本地回归通过，设备待验收** | 增加令牌设置、片名/年份搜索、候选确认和海报保存。Codex 实现并运行本地回归 | [TMDB 验证记录](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/M2-tmdb.md) |

| 日期 | 阶段/里程碑 | 状态 | 摘要 | 证据/链接 |
|---|---|---|---|---|
| 2026-11-22 | W3 M2 集成复核 | **PASS_WITH_NOTES，当前子范围** | Codex 复查播放、媒体库与备份、网络与下载、平台与 Native。四组独立复核及跨模块复核未发现新增 P0/P1。14:26 构建验证首启和外部文件播放。14:51 构建修复设置状态和无标题网络深链两处问题并复测通过。L-13 的 M3U 预览和逐项导入通过模拟器验证 | [2026-11-22 集成记录](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/M2-integrated-audit-20261122.md) |
| 2026-11-22 | W3 N-07、G-20、P-13、P-14 | **E 子范围通过** | Codex 与独立复核分别验证可定位 WebDAV、快捷键、拖动预览及文件截图 | [N-07 验证](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/N07-webdav-seekable-20261122.md) · [G-20、P-13、P-14 复验](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/G20-player-regression-20261122.md) |
| 2026-11-22 | W3 L-17、K-38、T-15 | **部分验证，门禁 OPEN** | Codex 与独立复核完成 TMDB 主机用例、libsmb2 双 ABI 及证据检查。实际账号、生产接入与结构化实机证据待补 | [L-17 TMDB 验证](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/M2-tmdb.md) · [K-38 ABI 验证](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/K38-libsmb2-20261122.md) · [T-15 核验](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/T15-evidence-check-20261122.md) |
| 2026-11-22 | W3 N-09、K-16 | **独立目标通过主机及双 ABI 验证** | Codex 与独立复核验证 SMB 传输、增量 CMake、FFmpeg 解封装和读取截止时间。真机 NAS、集成播放及 G-E2/G-E4 待验 | [N-09 验证](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/N09-SMB-transport-20261122.md) · [K-16 验证](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/K16-networkdemux-20261122.md) |
| 2026-11-22 | W3 L-06、S-04/K-15 | **模拟器子范围验证** | Codex 验证封面集成包与独立容器探针。正式 Engine B 路由和真机 D 待验 | [L-06 验证](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/M2-thumbnail.md) · [S-04 原生探针](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/S04-K15-native-probe-20261122.md) |
| 2026-11-22 | W3 T-09、K-15 | **模拟器子范围验证** | Codex 验证英文设置与 A-B 循环、独立连续视频探针。网络 UI 与生产 Engine B 待验 | [T-09 英文播放器](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/T09-player-i18n-20261122.md) · [S-04 / K-15 探针](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/S04-K15-native-probe-20261122.md) |
| 2026-11-22 | W3 T-09 英文面板 | **E 子范围通过** | Codex 使用 5694007b 复验睡眠定时、保持亮屏、媒体信息和片头片尾面板。404 及双语网络设备复验待补 | [T-09 英文播放器](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/T09-player-i18n-20261122.md) |
| 2026-11-22 | W3 L-13 FILE、K-15 AAC | **模拟器子范围验证** | Codex 复验 FILE 关联、列表顺序与实播。AAC Sink v5 通过，Decode v4 定位待复验 | [L-13 FILE 验证](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/M2-playlist.md) · [S-04 / K-15 探针](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/S04-K15-native-probe-20261122.md) |
| 2026-11-22 | W3 L-13、K-15、T-09 复验 | **模拟器子范围通过** | 37fabcbb 补验 FILE 单项和英文回环 404。AAC Decode v5 定位及连续解码 3/3 | [L-13 FILE 验证](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/M2-playlist.md) · [S-04 / K-15 探针](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/S04-K15-native-probe-20261122.md) · [T-09 英文播放器](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/T09-player-i18n-20261122.md) |
| 2026-11-22 | W3 L-13 公开 HTTPS | **E 子范围通过** | Codex 使用 375c1f44 验证公开 HTTPS 导入、重启持久化、联网同意、播放和备份过滤 | [L-13 HTTPS 验证](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/M2-playlist.md) |
| 2026-11-23 | W3 G-19、L-12、K-15 子范围复验 | **模拟器验证** | G-19 触觉关闭及恢复，L-12 三项本地队列实播，K-15 独立音画 v3 通过 | [G-19 触觉验证](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/G19-haptics-20261122.md) · [L-12 队列验证](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/M2-playlist.md) · [S-04 / K-15 探针](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/S04-K15-native-probe-20261122.md) |
| 2026-11-23 | W3 P-11、L-12 队列面板、Release 隔离 | **E 子范围复验** | 模拟器通过自然连播、询问取消与本地队列面板。主机构建验证 Debug/Release 包边界 | [P-11 结束行为](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/M2-playlist.md#p-11-播放结束行为) · [L-12 队列面板](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/M2-playlist.md#l-12-播放队列面板) · [Debug 与 Release 包隔离](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/E0.4-build-install-launch.md#2026-11-23-debug-与-release-包隔离) |
| 2026-11-23 | W3 N-18、T-08、T-01 | **模拟器 E 子范围** | HTTPS 诊断与保存取消、播放诊断 ZIP 实际保存、繁体切换与重启保持 | [N-18 网络诊断](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/N18-network-diagnostics-20261123.md) · [T-08 播放诊断导出](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/T08-playback-diagnostics-20261123.md) · [T-01 繁體中文切换](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/T01-language-switch-20261123.md) |
| 2026-11-23 | W3 N-18 保存与 T-08 预览复验 | **模拟器 E 子范围** | 4be38724 验证诊断 JSON 写入、基础与详细说明更新 | [N-18 网络诊断](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/N18-network-diagnostics-20261123.md) · [T-08 播放诊断导出](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/T08-playback-diagnostics-20261123.md) |
| 2026-11-23 | W3 T-12 自动分级 | **E 子范围复验** | 模拟器验证中档、预取恢复和本地首帧，独立与主工程宿主各 14 项通过 | [T-12 自动分级验证](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/T12-adaptive-performance-20261123.md) |
| 2026-11-23 | W3 L-12 随机播放与 S-06 探针 | **模拟器 E 子范围** | 本地单轮随机与实际历史，独立探针选轨恢复与本地 SRT 播放覆盖 | [L-12 随机播放](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/M2-playlist.md#l-12-随机播放) · [S-06 独立探针](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/F3-subtitles.md#2026-11-23-s-06-独立字幕探针) |
| 2026-11-23 | W3 N-04 与 S-06 独立探针 | **模拟器 E 子范围** | 回环 FLV 首帧、断流、404 和本地 SRT 暂停避让 | [N-04 HTTP-FLV 验证](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/N04-http-flv-20261123.md) · [S-06 独立探针](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/F3-subtitles.md#2026-11-23-s-06-独立字幕探针) |
| 2026-11-23 | W3 N-04 主包 HTTPS FLV | **模拟器 E 子范围** | HTTPS 直播入口、首帧、EOF 与本地 FD 复验，X-07 明文请求为 0 | [N-04 HTTP-FLV 验证](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/N04-http-flv-20261123.md#主包-https-直播入口) |
| 2026-11-23 | W3 S-06 主包本地外挂字幕 | **模拟器 E 子范围** | 系统选择器、FD 首帧、暂停避让与同点归位、空档隐藏 | [S-06 主包字幕验证](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/F3-subtitles.md#2026-11-23-s-06-主包字幕验证) |
| 2026-11-23 | W3 P-11 策略优先级 | **模拟器 E 子范围** | 单文件退出回原列表、继承列表顺序及从全部直开遵循全局停住 | [P-11 策略优先级](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/M2-playlist.md#p-11-策略优先级主包复验) |
| 2026-11-23 | W3 P-02 本地滑尺定位 | **模拟器 E 子范围** | 普通包可见点击单次提交与暂停稳定，诊断包验证滑块单次提交 | [P-02 本地滑尺复验](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/F2-player-ui.md#2026-11-23-p-02-本地滑尺复验) |
| 2026-11-23 | W3 L-12 / G-16 队列编辑与恢复 | **模拟器 E 子范围** | 当前项移除、筛选拖动、冷启手动恢复及清空 | [L-12 队列编辑与恢复](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/M2-playlist.md#l-12-队列编辑与冷启恢复) |
| 2026-11-23 | W3 X-02、L-15、P-11、S-06 主包子范围 | **模拟器 E 子范围** | 撤回后冷启、授权导出取消、单集循环、本地字幕取样 | [X-02 设置与冷启](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/M2-integrated-audit-20261122.md#2026-11-23-x-02-设置同意与冷启) · [L-15 万项索引与导出](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/F4F5-library.md#2026-11-23-l-15-万项索引与导出) · [P-11 单集循环](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/M2-playlist.md#p-11-单集循环主包复验) · [S-06 本地字幕取样](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/F3-subtitles.md#本地-mp4-与-mkv-字幕取样) |
| 2026-11-23 | W3 K-10 播放错误与 X-07 TLS 组件对照 | **K-10 模拟器 E 子范围，X-07 待验** | 本地准备失败后打开诊断并返回。AVPlayer 与 NetStack 的证书处理不同。 | [K-10 主包复验](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/F1-engine-a.md#2026-11-23-k-10-本地准备失败与诊断) · [X-07 TLS 组件对照](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/N04-http-flv-20261123.md#2026-11-23-x-07-tls-组件对照) |
| 2026-11-23 | W3 P-11 与 P-02 普通签名包复验 | **模拟器 E 子范围** | 询问到期接续、尾项停止、列表回首。可见滑块拖动提交一次，实际定位 9,067 ms。 | [P-11 询问到期与列表循环](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/M2-playlist.md#p-11-询问到期与列表循环主包复验) · [P-02 普通签名包滑尺拖动](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/F2-player-ui.md#p-02-普通签名包滑尺拖动) |
| 2026-11-23 | W3 S-14 libass 独立探针 | **双 ABI 构建及模拟器渲染** | 修复探针 RELRO 装载后，API 26 x86_64 合成字幕取样通过。G-T2 与生产接入待验。 | [S-14 libass 独立探针](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/F3-subtitles.md#2026-11-23-s-14-libass-独立探针) |
| 2026-11-23 | W3 X-07 首个 HTTPS 来源复验 | **模拟器 E 子范围** | 自签来源在原生提交前拒绝，公开受信来源和仅本地 FD 播放均有首帧。 | [X-07 首个 HTTPS 来源复验](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/N04-http-flv-20261123.md#x-07-首个-https-来源复验) |
| 2026-11-23 | W3 S-06 MKV 诊断与 G-T1 有限 FLV | **模拟器探针子范围** | MKV 中英文单轨有画面，关闭后 SDK 恢复原轨。内置有限 FLV 验证首帧、EOF、停止和重播。 | [S-06 MKV 诊断复验](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/F3-subtitles.md#s-06-mkv-诊断包选轨与关闭) · [G-T1 有限 FLV 探针](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/N04-http-flv-20261123.md#g-t1-内置有限-flv-探针) |
| 2026-11-23 | W3 L-15 ArkData 与 G-T1 受信 HTTPS | **独立模拟器探针** | ArkData 万项分页及缺表回退，受信 HTTPS 有限 FLV 首帧及 EOF。 | [L-15 ArkData 探针](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/F4F5-library.md#l-15-arkdata-独立探针) · [G-T1 受信 HTTPS 复验](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/N04-http-flv-20261123.md#g-t1-受信-https-有限-flv-探针) |
| 2026-11-23 | W3 G-T3 外挂位图字幕样本 | **独立模拟器 E，G-T3 CLOSED** | 两种外挂格式的解码结果一致，许可已溯源。K-37 内嵌与坏文件、S-12 接入和发行 LGPL 待验。 | [G-T3 位图字幕设备复验](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/F3-subtitles.md#g-t3-位图字幕设备复验与关闭) |
| 2026-11-26 | W3 V-07 迷你与全屏转场 | `[ ] → [~]` | 合入共用同一 Surface 的转场。模拟器验证展开和收起均在 350 ms 护栏内完成。收起时长、逐帧画面和真机仍待验。Codex 实施与独立复核。 | [V5 迷你与全屏复验](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/V07-mini-full-motion-20261126.md#v5-迷你与全屏复验) |
| 2026-11-26 | M2 C-05 与 C-12 投屏代理 | `[ ] → [~]` | Codex 完成本地授权、HTTP 应答和已知地址接收端准入的宿主及 SDK 验证。普通 Cast+ 监听和真机仍待验。 | [阶段证据](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/artifacts/c05-c12-lan-admission-adcae053/verification.json) |
| 2026-11-26 | M2 X-11 原生清单 | `[~]` | Codex 完成当前未签名 Release 的 12 个原生库、双 ABI SBOM 与链接来源复核。正式签名和全量依赖扫描待验。 | [发布候选原生复核](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/artifacts/x11-native-sbom-release-31b68a46/verification.json) |
| 2026-11-26 | M2 T-10 交付材料 | `[ ] → [~]` | Codex 封存当前未签名 Release 的交付索引与 NOTICE 草案。M2 共 68 项，其中 47 项进行中、21 项未开始。正式签名重打包和书面合规结论待验。 | [交付材料](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/artifacts/ge4-release-delivery-31b68a46/README.md) |

后续验收包括 N-07 真实 NAS 的未缓冲定位和吞吐、G-20 真实输入与 2in1、L-17 真实账号联调、L-18 真实局域网上传、L-19 设备端续传及大文件和杀进程、L-20 恢复故障注入，以及 M1.5 真机性能与 2in1。L-13 继续覆盖小屏、键盘、预览外侧取消、当前包的 PLS 导入、FOLDER 相对目录授权和 HTTPS 远程子请求。M2 其余批和 M3 依各证据门禁推进。[2026-11-22 集成记录](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/M2-integrated-audit-20261122.md)

---

## 8. 风险登记与 Review 结论

### 8.1 Review 状态总表（引用各文档自检/Review 记录）

> **2026-11-10 独立审核已执行**：本轮由 workflow 独立审核对 18 份文档做技术/完备/动效/安全/产品/红队六类检查，记录见 `docs/REVIEWS.md`（RV-2026-11-10）；红队 v1 为 FAIL（`docs/REVIEWS_REDTEAM_v1.md`）。下表“独立 review”列的历史“未执行”保留为变更记录，不再代表当前状态。**文档级 P0/P1 已修复；真机/供应链/法务证据门禁仍未关闭；待人类签字/红队复核。**

| 范围 | 自检/红队 | 独立 review | 关键结论/门禁 |
|---|---|---|---|
| `README.md` 章程 v0.5 | 两轮独立审核 + 红队 v1 修复后的架构基线 | 已完成（v0.5） | 三引擎、SurfaceLease、PlaybackClock、E/D/C、M1-C/M1.5/M1-A 为基线；域文档文档级独立 review 已执行；文档级 P0/P1 已修复，待人类签字/新红队复核 |
| `docs/ARCHITECTURE.md` | 文档级复核 + 本轮独立审核 | **已执行（文档级）** | ADR-001..011 已在 `DECISIONS.md` Accepted；M1.5 行已改为“投屏/SMB/DLNA 只做 M2 前置 Spike”；真机/渗透未执行 |
| `00-feature-inventory.md` | 脚本自检：215/215 唯一；28/28 覆盖 | **已执行（文档级，2026-11-10）** | 215 ID、119 P0、28 组；E132/D53/C30；P0 范围偏宽（R-09）；红队 v1 已执行；文档级已修，待人类签字/新红队复核 |
| `01-playback-engine.md` | 本域自检 | **已执行（文档级，2026-11-10）** | P0 R-01 RTSP/RTMP 与 `--disable-network` 冲突；R-02 Engine B 容器覆盖未知；R-03 DASH 边界；**自检后初稿，不能据此进入实现** |
| `02-formats-codecs.md` | 本域自检 | **已执行（文档级，2026-11-10）** | 无真机；API20/@22/@23 落差；AV1/VP9/VVC 解封装缺失；AC3/EAC3 矛盾；HDR10/HLG 无枚举；DV/HDR10+ 无官方 API；不得写“全格式/全设备硬解” |
| `03-video-render-sync.md` | 本域自检 | **已执行（文档级，2026-11-10）** | P0 R-01 时基/容差、R-02 AVPlayer 同步不可观测、R-03 Surface 重建/残帧、R-04 HDR tone mapping、R-05 路由重锁、R-12 无真机；M1.5 前必须 Spike 关闭 |
| `04-audio.md` | 本域自检 | **已执行（文档级，2026-11-10）** | AVPlayer 无 PCM/音效注入点，A-07..A-10 只在 B/C；AudioSuite @22；AC3/EAC3/DTS/TrueHD 逐设备；后台/焦点三方交互待联测 |
| `05-subtitles.md` | 自检 + 红队 10 项 | **已执行（文档级，2026-11-10）** | P0 SUB-R01 内封字幕矩阵、SUB-R02 系统外挂限制、SUB-R03 overlay 不进 PiP/投屏；独立 review 文档级 P0/P1=0 后才能实现（证据门禁 OPEN） |
| `06-player-ui-gestures.md` | 自检 | **已执行（文档级，2026-11-10）** | 38/38 覆盖；4x 走 `setPlaybackRate`；AVPlayer playlist/`getCurrentTrack` @26、统计 @23；触控/折叠/读屏 D 未验收；本文件是研究稿，非实现承诺 |
| `07-media-library-files.md` | 自检 | **已执行（文档级，2026-11-10）** | P0 R-07-01 Picker URI 可读性、R-07-02 目录授权覆盖；L-02/L-07 各需 30 分钟 Spike；无真机 |
| `08-network-sources.md` | 自检 | **已执行（文档级，2026-11-10）** | P0 阻断：AVPlayer 无 CA/DNS/代理/超时；WebDAV `customMethod` @23 与 API20 floor 冲突；HLS headers 是否透传子请求待验证；DASH 直播不支持且完整边界未验证；P0 关闭前不得把 N-08/N-09/N-13 写成已支持 |
| `09-cast-background-pip.md` | 本域自检；workflow Audit 已执行（文档级） | **已执行（文档级，2026-11-10）** | 投屏必须 `mediaUri` + LAN 代理；PiP 仅 phone/tablet/2in1；后台三条件；无真机 D/C 全部未验收；红队 v1 已执行；文档级已修，待人类签字/新红队复核 |
| `10-app-shell-adaptive.md` | 两轮自检式 review | **已执行（文档级，2026-11-10）** | 文档级 P0 阻断 0；R-10-01 Surface 动画/黑帧、R-10-03 RDB 迁移、R-10-04 Open With、R-10-05 折叠坐标必须实现前关闭；红队 v1 已执行（FAIL）；文档级已修，待人类签字/新红队复核 |
| `11-security-privacy.md` | 自审 pass 1 | **已执行（文档级，2026-11-10）** | 权限最小化；凭据只进 Asset；明文默认拒绝；代理/DLNA/SMB 安全不变量；真机 D/证书固定/LGPL 重链接待验证 |
| `12-build-native.md` | 自检 | **已执行（文档级，2026-11-10）** | P0 Linux SDK 26、16KB 页、FFmpeg network 变体、LGPL 重链接；AGC/签名材料待验证；本域无已验收 D 项 |
| `13-testing-accessibility-i18n.md` | 部分自检 | **已执行（文档级，2026-11-10）** | T-01..T-04/T-08 是 M1-C 门禁；无真机；netcopilot 自定义/3.2x/读屏/PerfTest 待验证；红队 v1 已执行（FAIL）；文档级已修，待人类签字/新红队复核 |
| `90-motion-design-system.md` | 两轮自检 + 红队 30 条 | **已执行（文档级，2026-11-10）** | M1 只覆盖 V-01..V-05；播放态禁止重特效；geometryTransition/Surface 动画/HDS 材质性能未闭合；本文是研究稿 |
| `91-visual-effects.md` | 两轮自检 | **已执行（文档级，2026-11-10）** | 文档级 P0 阻断 0；R-91-01 HDS 逐符号/静态 import、R-91-02 播放态 suppression、R-91-03 uiMaterial metadata 默认、R-91-04 真机证据；文档级独立审核已执行；P0 证据未关闭，不作实现放行 |
| `92-performance.md` | 本域自检 | **已执行（文档级，2026-11-10）** | 数值唯一源；P-01 无真机、P-02 跨文档数值冲突、P-03 AVPlayer 指标不透明、P-04 CPU 0–1 语义、P-05 热节流、P-06 工具命令差异、P-10 SMB/投屏吞吐无真机；M1.5 前标定 |
| `93-security-threat-model.md` | 两轮自审 + 红队 30 项 | **已执行（文档级，2026-11-10）** | 30 项中 27 通过；F-04 代理绑定、F-09 触觉权限的文档口径已修，代码/真机证据仍 OPEN（G-E5；F-09 构建权限证据见 G-T9）；token 会话内重放残余接受；独立安全 review/渗透未执行；不得写“已安全” |
| `94-test-matrix.md` | 本域自检 | **已执行（文档级，2026-11-10）** | M1-C/M1.5 门禁定义；278 个唯一 TC ID（273 条独立用例行）；无真机；T-14 8h/1000 seek/100 切轨未验收；云真机不能替代 D；红队 v1 已执行；文档级已修，待人类签字/新红队复核 |

**Review 结论摘要**：

- **文档级独立审核已执行（2026-11-10），真机/渗透/法务 P0 未关闭 = 不能进入用户可见实现**：`docs/REVIEWS.md` 记录六类审核（技术/完备/动效/安全/产品/红队），红队 v1 见 `docs/REVIEWS_REDTEAM_v1.md`（FAIL；文档级已修，待新红队复核）；01/05/13/93/94 的“自检/红队不等于独立 review”原则仍成立；M0 只允许环境/骨架。
- **文档级 P0=0 但仍有进入实现前的 Spike**：10 §11.4 与 91 §12.5 记录“文档级 P0 阻断 0”，但 R-10-01/03/04/05、R-91-01..04 必须在实现前关闭；红队 v1 已执行（FAIL）；文档级已修，待新红队复核。
- **P0 阻断集中在能力边界**：01 R-01/R-02/R-03、03 R-01..R-05/R-12、08 §6.5（AVPlayer 无 CA/DNS/代理/超时、WebDAV @23、HLS headers、DASH 直播）、12 §5（Linux SDK/16KB/FFmpeg network/LGPL）、93 R-08/R-09。
- **安全红队不是安全 review**：93 红队 30 项中 27 通过；F-04 代理绑定及真机安全验收仍待 G-E5。F-09 构建和模拟器装机权限对账已关闭，真机振动仍待验。token 会话内重放残余接受；独立安全 review/渗透未执行，不得写“已安全”。
- **性能数值以 92 为唯一源**：92 SELF-01..03/§15 记录跨文档首帧/seek/PSS/CPU 冲突已裁决；01/03/06/07/09/10/13/94 仍需回填 T/G/F，见 RR-14。
- **无真机是最大的共同缺口**：00/01/02/03/92/94 把硬解/HDR/4K60/PiP/后台/功耗/多窗口（M1.5）与投屏/SMB 吞吐（M2）分别列为未验收；按里程碑分别签收，M1.5 前不能对外称“达标/可信”，M2 项不阻塞 M1.5。

### 8.2 P0/P1 风险登记

> 编号 RR-* 是 ROADMAP 风险，不与域文档的 R-* 冲突。关闭条件必须可验证；未关闭的 P0 阻断对应里程碑。

| ID | 风险 | 影响 ID/里程碑 | 来源/review 结论 | 处置/缓解 | 关闭条件 |
|---|---|---|---|---|---|
| RR-01 | 无真机，D/C 项无法验收 | M1.5/M1-A；K-11/K-21/K-22/K-30..K-35/C-01..C-18/N-09/A-01..A-14/V-01..V-13 | 00/01/02/03/92/94 均标 P0 | 所有 D/C 写“未验收”；M1-C 只做 E；建立 DEV-02..07 | 真机证据包（设备/构建/片源/日期/原始数据） |
| RR-02 | Phase R 独立 review | 全部；M0 入口 | 文档级独立审核 2026-11-10 已执行；红队 v1 FAIL；真机/渗透未执行 | 本轮 findings 回填；文档级 P0/P1 清零；证据 P0/P1 入 `GATES.md` | `REVIEWS.md` 文档级 P0/P1=0；证据门禁 OPEN 已登记；真机 P0 有 owner/日期；M0 仍需真机 P0 计划签字 |
| RR-03 | FFmpeg `--disable-network` 与 RTSP/RTMP 冲突 | K-16/N-13/N-14；M2/M3 | 01 R-01、08、12、93 R-08 | **已裁决：M2 只发布 base，net 变体不构建，RTSP/RTMP 默认 M3**（ADR-006） | 裁决已写入 DECISIONS；CVE-2026-107696/重定向证据仍待关闭 |
| RR-04 | Engine B 容器覆盖未知（AVI/WMV/RMVB/FLV/ASF/VOB） | K-15/K-18；M2 | 01 R-02、02 §0.2/§4.3 | S-04 逐设备矩阵；无 PTS 合成时间戳 | 覆盖矩阵 + fallback；B 只承诺实测容器 |
| RR-05 | AVPlayer DASH/HLS/TLS/代理边界 | N-02/N-03/N-06/N-08；M1-C/M2 | 01 R-03、02 P0、08 §6.5 | DASH 仅 C/点播；HLS headers 抓包；loader/代理/Engine C 兜底 | S-05 结论；DASH 直播明确报错；鉴权 HLS 可播或明示不支持 |
| RR-06 | Picker/PhotoPicker URI 与目录授权 | L-01..L-04/L-07；M1-C | 07 R-07-01/02 | 沙箱复制；DocumentViewPicker 兜底；每次会话重选目录 | L-02/L-07 Spike 通过 + 真机证据 |
| RR-07 | 内封字幕/位图字幕/libass/字体 | S-06/S-12/S-14；M1-C/M2 | 05 SUB-R01..R06 | ArkTS 自有引擎；SubtitleDemuxer Spike；libass 无 fontconfig；PGS 延期 | 内封/外挂矩阵；libass/PGS 构建与性能证据 |
| RR-08 | Surface/PiP/多窗口/折叠 | K-04/K-13/C-09/C-10/C-17/V-07；M1.5/M2 | 01 R-05、03 R-03、09、10 R-10-01/05 | lease epoch；blackout；PiP pin；UI 明示重启。V-07 模拟器已证实转场复用同一 Surface，逐帧画面仍待验。[V-07 复验](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/V07-mini-full-motion-20261126.md#v5-迷你与全屏复验) | 黑帧 ≤1/2 帧；PiP 100 次无泄漏；折叠/多窗真机 |
| RR-09 | HDS/uiMaterial/API20 门控 | V-10..V-12/G-21；M2 | 10 R-10-02、91 R-91-01..04 | 标准 ArkUI 回退；动态 import；metadata disable；播放态 OFF | 逐符号/设备矩阵；API20 不崩；HDS 不可用仍可用 |
| RR-10 | Linux SDK/16KB/LGPL 重链接/AGC 签名 | K-36..K-40/X-11；M0.5/M2 | 12 §5、11、93 R-09 | Windows 构建；16KB 重建；源码/对象/脚本；法务书面 | S-01/S-02/S-11 结论；真机安装/复验 |
| RR-11 | 28 组/119 个 P0 范围过宽 | M1-C/M1.5 排期 | 00 R-09 自检 | 按 28 组验收；增强项下沉；不新增 P0 组 | 产品/交付 review 确认 28 组边界；排期表 |
| RR-12 | RTMP 优先级冲突 | N-14；M2/M3 | 00 §0.5、08 | 以架构基线为准：P2/M3 | `DECISIONS.md` 记录；不进 M2 |
| RR-13 | SMB/DLNA/投屏选择器在 README/ARCHITECTURE M1.5 与 inventory M2 冲突 | N-08..N-13、C-04/C-05/C-12；M1.5/M2 | README §2.4、ARCHITECTURE §5 M1.5 行 vs 00 §2.8/2.9 | **已回填**：README/94/ARCHITECTURE 均按 M2；ADR-008 裁决；若提前，单独立项 | 产品书面裁决；M1.5 未开始 |
| RR-14 | 跨文档性能数值冲突（含 PB-SWITCH-04 99.5% vs PB-SOAK-03 99% 的切轨口径） | 01/03/06/07/09/10/13/94 vs 92 | 92 SELF-01..03、94 SELF-01 | 92 为唯一源；域文档/94 回填 T/G/F；切轨两项分开写 | 各域文档引用 92 预算 ID；无两套达标口径 |
| RR-15 | 测试设备/片源/网络/功率计/相机不足 | T-13/T-14/T-05/T-06 | 94 R-01..R-10、13 §4.5 | 建立 DEV-02..07；固定片源/AP；租/借设备；主机 tc netem | 设备/片源/工具清单可用；8h soak 预跑通过 |
| RR-16 | 局域网代理/DLNA/投屏/凭据/明文/CVE 安全 | C-05/C-12/X-05/X-07..X-11；M2 | 11、93 | token/TTL/allowlist/Range/路径规范化；Asset；SBOM/CVE | SEC-001..036/077..080、RT-01..04/06/07 P0 清零 |
| RR-17 | 视觉特效性能/120Hz/AMOLED/HDS 观感 | V-01..V-13；M1-C/M2 | 90 §16.4、91 §12.5 | 播放态禁重特效；降级；D 未验收 | 真机 GPU/功耗/观感证据；D 通过 |
| RR-18 | 范围蔓延/新增 P0/把 M2 写成 M1 | 全部 | 00 §7.4、README | 变更控制；新增需求先 P1/P2；P0 组不扩 | 每次变更记录在本文与 DECISIONS |
| RR-19 | 第三方 API/内容合规（字幕搜索/TMDB/Trakt/AI 翻译/弹幕） | S-15/S-17/L-17/L-21；M2/M3 | 05/07/93 | 用户显式配置；不内置凭据；默认关闭；ToS/隐私评审 | 法务/产品结论；无默认上传/内置 key |
| RR-20 | “个人使用”被当作安全/合规豁免 | 全部；上架重评 | 11 §0、93 §11 | 安全不变量照常；上架重做隐私/许可/渗透 | 上架前增量要求清单完成 |
| RR-21 | M2 69 项（实际交付 68）跨 9 协议/3 引擎/8 安全，无子里程碑/owner/排期 | M2/M2.x | 本轮独立审核；09 §4.7 P0 | 拆 M2.0 平台/M2.1 来源投屏/M2.2 媒体库/音频/字幕/视觉；逐波 owner/exit；RTSP/RTMP/FTP/SFTP/NFS 不进入 M2.0-M2.2 承诺（N-13 门禁 M3） | 三个子里程碑各有 owner/排期/exit；M2 入口不再一次性承诺 69 项（实际交付 68） |
| RR-22 | 设备/片源/工具不到位，M1.5/M1-A 无法签收 | M1.5/M1-A；T-05/T-13/T-14 | 本轮独立审核；94 设备矩阵为空 | 设备/工具台账（§3.6）；M1.5 入口硬条件；先用 DEV-01 模拟器 E | DEV-02..07 至少各 1 台 + SRC/AP/功率计/相机到位；owner/日期签字 |
| RR-23 | 主等级 E 的 P0 行含 D 子能力，E 通过被误当完成 | M1-C/M1-A；K-01/K-04/K-13/G-01/G-05 等 | 本轮独立审核 | §2.3 主等级规则；M1-C 出口分 E/D/C；M1-A 脚本读域文档 | 检查器按域文档等级生成清单并阻断缺失备注。[T-15 核验](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/T15-evidence-check-20261122.md) |

### 8.3 Review 待办（Phase R 出口）

**2026-11-10 状态**：本轮 workflow 独立审核已执行六类（技术/完备/动效/安全/产品/红队 v1）并写入 `docs/REVIEWS.md`；红队 v1 为 FAIL，文档级 P0/P1 已修复（待人类签字/新红队复核，不预先宣告通过）；证据门禁 G-E1..G-E9/G-T1..G-T10 在 `docs/GATES.md` 全部 OPEN。剩余待办：① 真机 D/C 安全与性能证据（M0.5/M1.5）；② 供应链（libsmb2 CVE、FFmpeg RTSP、LGPL 重链接）与法务书面结论；③ 项目负责人补齐设备/工具 owner/日期；④ 真机渗透/安全 review。**上述未完成前，M0 只允许环境/骨架，不允许用户可见功能。**

1. **技术准确性**：逐 API 对照本机 SDK 26.0.0.105；重点 K-12/K-19/K-20/K-23/K-30/K-33/S-10/L-02/L-04/N-02/N-03/N-08/N-09/C-05/C-09/C-10/V-10/V-11/T-13/T-14；检查 @since/权限/设备限制/错误码/门控。
2. **完备性**：用 00 inventory 逐行对照 18 份研究文档与 `ARCHITECTURE.md`；确认 215/215、P0/P1 均有实现方案/API/验收；28 组覆盖 119 P0；无漏项、无重复、无把 P1/P2 写成 P0。
3. **动效/视觉**：检查 90/91 的 token/曲线/spring/层级/blur/材质/光效/触觉/减少动效/API20/23/26 门控/性能预算；播放态重特效必须为 0；无“全特效”表述。
4. **安全/合规**：检查 X-01..X-14、C-05/C-12、N-09、K-37/K-38；代理 SSRF/路径穿越/Range/token、DLNA XXE/SSDP、SMB 认证/signing/seal、凭据/日志、LGPL/SBOM/CVE；个人使用边界。
5. **产品**：检查 28 组边界、E/D/C 证据、无真机未验收、M2/M3 现实性、竞品遗漏（OPlayer/MX/VLC/nPlayer/Infuse/Kodi/PotPlayer）、claims matrix。
6. **红队**：随机抽 30 个功能 ID，要求 1 分钟内给出 API/实现/失败降级/验收证据；无法回答即打回；重点抽 K-06/K-09/K-21/K-30/K-33/S-10/L-06/L-15/N-09/C-05/C-12/V-12/T-14。

**review 记录要求**：每份文档记录 reviewer/日期/范围/P0/P1/P2/关闭证据；P0 必须附修复或书面降级；P1 必须修复或记录接受理由；P2 可排期。

### 8.4 必须在 `DECISIONS.md` 记录的裁决

- RTMP：N-14 P2/M3，不进 M2。
- AVS3/GLES 后处理：P2/M3，不进 M1/M2。
- HDR Vivid：P1/M2/C，强制 A；Native 不承诺。
- DV/HDR10+：选择性 P1/M2/C，不做全 Profile。
- FFmpeg `--disable-network` 与 RTSP/RTMP：net 变体/自研/降 RTSP P2。
- SMB/DLNA：已按 M2 裁决并回填 README/ARCHITECTURE/94；M1.5 只 P0（ADR-008）。
- 28 组/119 P0：按 28 组验收，不新增 P0 组，增强项可下沉。
- HAP 签名 vs LGPL 重链接：法务/构建书面方案。
- 个人使用/内部分发：不降低安全不变量；上架重评。

### 8.5 残余风险接受

- 个人使用/内部分发下，不承诺抵御有 root/物理接触/系统级恶意软件的攻击者。
- LAN HTTP 代理可能被同网段嗅探/重放；用 token/TTL/只 LAN/用户提示降低，不能根除；可选 TLS 待验证。
- DLNA 无认证、设备可伪造；来源 IP 展示 + 确认 + 只读；产品接受。
- 投屏接收端可能记录/转发 token；短 TTL/并发/结束即停；无法根除。
- AVPlayer 无自定义 CA/pinning；高风险源走 loader/libcurl；待官方能力确认。
- 无独立安全 review/渗透前，不对外称“安全”；M2 前必须补独立 review。
- 以上接受项必须在上架/商用前重新评审，不得沿用“个人使用”假设。

---

## 9. 自检与变更记录

### 9.1 本文自检（2026-11-10）

| 检查 | 方法 | 结果 |
|---|---|---|
| 功能覆盖 | 从 00 inventory 逐行提取 ID，过滤 K/P/G/S/A/L/N/C/V/X/T 前缀 | 215/215，唯一，0 重复；域计数 K40/P18/G27/S17/A14/L21/N18/C18/V13/X14/T15 |
| 优先级 | 逐行计数 | P0 119 / P1 74 / P2 22 |
| 验收等级 | 逐行计数 | E 132 / D 53 / C 30（N-03 为 C；合计 215） |
| 里程碑 | 逐行计数 | M0.5 1 / M1-C 89 / M1-C/M1.5 31 / M1.5 3 / M2 69 / M3 22 |
| 28 组覆盖 | 对照 00 §4 | 28/28 有覆盖；119 个 P0 ID 全部出现；覆盖列无 P1/P2 |
| 不夸大 | 检索能力/性能/格式表述 | 能力矩阵与 E/D/C 表述；“全格式/全特效/性能极致”仅出现在禁止表述与不承诺语境，未作为承诺 |
| 无真机口径 | 检索 D/C 行与 §4.0 全局声明 | 功能表 D/C 按 §4.0 全局声明为未验收；M1 P0 28 组与性能表逐行标注“未验收/BLOCKED/待执行”；无“模拟器代真机”通过结论 |
| 性能数值 | 对照 92 §3.3/§5/§13 | 本文 §6 与 92 一致；所有实测为空/未验收；未自造数值 |
| 风险引用 | 对照 00/01/02/03/05/07/08/09/10/11/12/13/90/91/92/93/94 | 风险行有来源/关闭条件；Review 状态反映“文档级独立审核已执行（真机/渗透未执行）” |
| 链接 | 检查 18 个研究文档链接 | 全部指向存在的 `docs/research/*.md`；无空链接（未来文档在 M0 创建，本文不伪造） |

**本轮自检发现与修复**（自检，不替代独立 review）：

| # | 发现 | 严重度 | 修复 |
|---:|---|---|---|
| SELF-R-01 | M2 表 C-18 在“投屏/多窗口”和“应用外壳”重复计数，行数合计 72 与 inventory 71 不一致 | P1 | “应用外壳”只列 G-23/G-24；C-18 只在“投屏/多窗口”计一次 |
| SELF-R-02 | 28 组第 23 组误标“E + C/D”，但覆盖 ID 全是 E；HDS/材质 V-10..V-12 不在此组 | P1 | 改为 E；HDS/材质标 M2/C+D，不在本组 |
| SELF-R-03 | 00 review 写“五类”，README 第 5 节是六类（技术/完备/动效/安全/产品/红队） | P2 | 统一为六类 |
| SELF-R-04 | 06 摘要把统计 @23 与 playlist/`getCurrentTrack` @26 混写 | P2 | 分开写 |
| SELF-R-05 | 08 HLS headers 写成“不透传子请求”绝对化，原文是“不保证/待验证” | P1 | 改为“是否透传待验证” |
| SELF-R-06 | K-19 备注写 P010，02 文档明确 OHCodec 枚举无 P010（仅 NativeBuffer/PixelMap） | P1 | 改为 NV12/RGBA1010102；P010 另测 |
| SELF-R-07 | PB-SWITCH-04（≥99.5%）与 PB-SOAK-03（≥99%）被合并成同一阈值 | P1 | 两行分开；M1.5 exit 与 RR-14 记录 |
| SELF-R-08 | README/ARCHITECTURE 把 SMB/DLNA（ARCHITECTURE 还含投屏）列 M1.5，inventory 为 M2/P1 | P0（范围） | **已关闭（2026-11-10）**：README/94/ARCHITECTURE 已回填 M2；ADR-008 记录 |
| SELF-R-09 | M1-C “所有行仍 `[ ]/[~]`”会误伤纯 E 行 | P2 | 改为纯 E 可 `[x]`，含 D/C 子能力不得因 E 标 `[x]` |
| SELF-R-10 | Phase R 未过却写“允许 M0 骨架”，与“不进入 M0”矛盾 | P1 | 改为不进入 M0；只允许研究/Spike/非用户可见准备 |

**结论**：本文可作为唯一进度源；但它**不是 Phase R 证据通过证明**。文档级独立审核已执行、文档级 P0/P1 已修复；真机/供应链/法务 P0 仍未关闭；M1 业务实现不得开始，M0 只允许环境/骨架；所有 `[x]` 必须等证据。

### 9.2 变更记录

| 日期 | 版本 | 变更 | 作者 |
|---|---|---|---|
| 2026-11-10 | v0.1 | 初始 ROADMAP：产品定位/分发边界/性能目标/E-D-C；M0/M0.5/M1-C/M1.5/M1-A/M2/M3 exit criteria；215 项功能总表；M1 P0 28 组；性能门槛表；进度日志；风险/review 登记 | HyPlayer 产品/交付架构师 |
| 2026-11-10 | v1.1 | 红队 v1 回填（终稿）：K-04 统一“mini/full 同一根 XComponent/同一 lease、cast 不本地渲染、PiP 当前页 lease pin、仅 preview 独立 lease”；8h soak 100 切轨改 ≥99%（PB-SOAK-03/92 §13）；E/D/C 重算为 132/53/30；N-13 计入 M2 统计、M3 不含 N-13（不重复计）；最终 M2 69（统计含 N-13；实际交付 68）/M3 22；§3.9 范围 22 项与列表一致；M2 子里程碑不含 RTSP/RTMP/FTP/SFTP/NFS；状态改为文档评审 v1.1（文档级 P0/P1 已修复；证据门禁 OPEN；待人类签字/红队复核）；原 P1/M2 的 N-12 调整为 P2/M3（实验，不承诺），计入 M3 22 | 修订者 D |
| 2026-11-12 | v1.3 | M1-C E 级完成/验收（模拟器，PASS_WITH_NOTES）：final HAP `7e047247…`、59 图、F1-F7 + 集成；28 组 E 状态对照见 §5.1（无组达纯 E 全量 `[x]`，D/C 不签收）；M1.5 真机性能/2in1 待验收；M2 进行中；未改功能定义/统计数字/E/D/C 口径 | HyPlayer 文档状态更新 worker |
| 2026-11-12 | v1.4 | M1-C P0 功能面 E 完成（含 P1/D 残余）：F8/F10a/F11/F12 E 证据回填；§5.1 第 7/12/17/25/28 组标 `E PASS`、第 18 组 `E partial`，其余 22 组保持 `[~]`，D/C 不签收；§7 追加 F8/F10a/F11/F12；未改功能定义/E/D/C 统计（132/53/30） | HyPlayer 文档状态 v2 worker |
| 2026-11-22 | v1.21 | 记录 L-17 TMDB 单条电影匹配的实现和回归状态 | Codex |
| 2026-11-22 | v1.22 | 记录集成复核、主机回归和最终 HAP 模拟器验证 | Codex |
| 2026-11-22 | v1.23 | 记录 WebDAV 及播放器模拟器验证、TMDB 主机回归、libsmb2 双 ABI 和证据检查 | Codex |

---

**本文结束。** 任何实现变更必须同步更新对应功能行状态、§7 进度日志、§11 风险/Review 记录；不得只改代码不改 ROADMAP。
