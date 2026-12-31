# HyPlayer Phase R 审核记录（REVIEWS）

> 版本: v1.3（红队终审 PASS_WITH_GATES）
> Phase R 红队终审于 2026-11-10。证据门禁状态更新于 2026-11-23。
> 状态: **Phase R 文档级通过（PASS_WITH_GATES）：documentP0=0、documentP1=0；17 个证据门禁 OPEN，G-T3 与 G-T9 CLOSED；待人类 reviewer 签字**。红队 v1 FAIL（11 P0/20 P1）已修复；本文件记录其处置与证据台账。证据门禁未关闭前不得进入用户可见业务功能。
> 审核对象: `docs/research/00`–`13`、`90`–`94`、`docs/ROADMAP.md`、`docs/ARCHITECTURE.md`、`docs/research/README.md`
> 审核方式: 独立审核 workflow（Audit）+ 红队复核 v1 逐条读取文档 + 对照本机 SDK 26 符号/既有证据；不是作者自审的重复。
> 审核者: 独立审核 workflow（AI）；**不是人类 reviewer 签字，也不替代真机渗透/法务意见**。人类 reviewer 复核时沿用本记录编号与关闭台账。
> 结论口径: `Fixed` = 文档矛盾已消除；`Partial` = 设计/范围已裁决但证据未闭环；`Open` = 仍需产品/法务/真机裁决；`Accepted-Risk` = 书面接受残余风险。

---

## 0. 结果摘要

| 类别 | 数量 | 说明 |
|---|---:|---|
| p0Count 11 = P0-E 9 项 + P0-N 文档 2 项 | 11 | P0-E = G-E1..G-E9（证据门禁，全部 **OPEN**，见 §4.1/`GATES.md`）；P0-N1/P0-N2 文档级已修复（红队 PASS_WITH_GATES；待人类签字，见 §2） |
| P0-01..P0-08（v1.0 原始） | 8 | 3 项 Fixed（文档：P0-01/P0-06/P0-08）、4 项 Partial（范围已裁决、证据未闭环）、1 项 Open（证据：P0-04）；证据部分并入 G-E* |
| P1 文档（红队 v1） | 10 | N1..N10；文档级已修复（N5/N6/N7/N8 见 §3.1），红队 PASS_WITH_GATES；待人类签字 |
| P1 证据（门禁） | 10 | G-T3 与 G-T9 **CLOSED**，其余 8 项 **OPEN**。[P1 门禁](GATES.md#2-证据-p1对应里程碑前关闭) |
| P1-01..P1-46（v1.0 原始） | 46 | 含重复；去重后约 30 个独立问题；文档级已处置，证据项转入 G-T* |
| 新增风险 | 5 | RR-21 M2 排期、RR-22 设备/工具、RR-23 E+D 行、P0 台账、独立审核非人类签字 |

> 口径：`P0-01..P0-08` 是 v1.0 原始发现；`P0-E`/`P0-N` 是红队 v1 的复核口径（9 个证据门禁 + 2 个文档矛盾）。三者不重复计数；证据状态以 §4.1/`GATES.md` 为准。

**Phase R 判定**：

- **文档门禁：文档级 P0/P1 已修复；待人类 reviewer 签字与新红队复核（不宣告通过）**。红队 v1 判定 FAIL（11 P0/20 P1）；本轮已按 `REVIEWS_REDTEAM_v1.md` 回填，目标 `PASS_WITH_GATES` 但不由本文件预先宣告。
- **实现/发布门禁：未通过**。证据 P0-E 9 项（G-E1..G-E9）与证据 P1 其余 8 项保持 OPEN。真机 D/C、libsmb2 CVE、FFmpeg RTSP/CVE、LGPL 重链接、domainSettings 真机行为仍未闭环；不得进入用户可见业务代码。
- **M0 允许范围**：环境、工程骨架、构建/测试/证据设施、无用户可见功能的 Spike；不允许 M1 功能实现。与 `ROADMAP.md` §0.2 第 7 条一致。

---

## 1. 六类审核结论

> 六类与 `README.md` 第 5 节一致：技术准确性、完备性、动效/视觉、安全/合规、产品、红队。v1.0 曾把“产品+红队”合并为一节；v1.1 起红队单列为 §1.6（依据 `REVIEWS_REDTEAM_v1.md`），不再合并计数。

### 1.1 技术准确性（RV-TECH）

- 结论：**文档级条件通过（待红队复核）**。SDK 符号/@since/权限事实未发现新的硬错误；本轮修正的是文档之间的语义/门控/数值冲突，不是 API 事实错误。
- 重点核对：`VIBRATE`（system_grant/normal、since 7、手机/平板/2in1/TV/wearable）、`uiMaterial` @26、`hdsMaterial` @23、`HdsTabsMiniBar` 设备 26、`XmlPullParser.supportDoctype`、`TCPSocketServer` @10、`networkSecurity` @18/26。
- 未关闭：`domainSettings` 对 IP/动态 LAN IP 的支持、`XmlPullParser` DTD/实体实际行为、AVPlayer HLS 分片 headers、DASH 实播边界、`TCPSocketServer` 吞吐。均需真机/样本证据。
- 证据：`docs/research/11-security-privacy.md` §14、`93` §10、`08` §6.4。

### 1.2 完备性（RV-COMP）

- 结论：**文档级条件通过（红队 PASS_WITH_GATES；待人类签字）**。215 个功能 ID 仍唯一；Out 清单增加 OUT-09（独立文件夹视图/目录树），不改变 215；N-13 计入 M2=69、M3=22 不含 N-13（不重复计）；逐行重算 E132/D53/C30（N-03 为 C）；原 M2 的 N-11、N-12 移入 M3。
- 本轮补：03 协同 ID 改为 R-01..R-07；10 附录改为 A1..A7；94 §9 重复用例改 1xx；94 矩阵型 P0 拆分为可单独判定用例。
- 未关闭：55 个“E 主级 + D 子能力”P0 行的逐行备注依赖 CI 从域文档生成；28 组是否过宽仍需产品签字（RR-11/RR-23）。
- 证据：`00` §0.2/§5、`ROADMAP` §2.3/§3.11、`94` §1.2/§12.4。

### 1.3 动效/视觉（RV-MOTION）

- 结论：**文档级条件通过（待红队复核）**。统一以下口径：
  - 播放态/ mini/PiP/投屏/后台视频的 EffectPolicy **无条件 OFF**，不再按 page 收窄；
  - `springMotion(0.35,0.86,0)`；spring 不写 duration；`motion.panel` = 300ms + `motion.standard`；
  - V-07 hero 320/280ms 为 spring 目标，真实 Surface 切换用 `onFinish`/geometryTransition 完成回调，不用固定 timer；
  - 暂停且画面可见 = REDUCED，不允许 blur/材质/光效；
  - GPU 4ms 是合计硬上限，blur/材质、流光/点光源互斥，不能把单项预算相加；
  - 布局/折叠/resize 重排 0ms（10 与 90 对齐）。
- 未关闭：真机 GPU/热/功耗/AMOLED/120Hz、geometryTransition 完成回调、HDS 逐符号。
- 证据：91 §6.1/§7.1/§7.4、90 §2.2/§8.3/§8.5、92 §12、94 §7。

### 1.4 安全/合规（RV-SEC）

- 结论：**文档级条件通过；未通过真机/渗透/法务（待红队复核）**。
- 已修：X-01 补 VIBRATE；X-07 统一 cleartext 唯一配置源与“安全优先、LAN 功能可不可用”裁决；X-08 TTL 2h、`/s/...`、并发/CPU 对齐；X-09/07/08 统一 XML 预扫描；X-10 libsmb2 改为“宣称修复、证据未闭环”；X-11 M2 只发布 base、net 变体不构建；09 C-05 SMB 上游只用 libsmb2；07 L-18 绑定具体 LAN IP；11 权限/许可证表补全。
- 未关闭：libsmb2 CVE-2025-57632 覆盖、FFmpeg CVE-2026-107696、HAP 签名 vs LGPL、domainSettings 真机、代理/DLNA/投屏 D 证据、真机渗透。
- 证据：11 §0/§7/§8/§14、93 §4.4/§6.5/§12.2.1、12 §0.2/K-37/K-38。

### 1.5 产品（RV-PROD）

- 结论：**文档级条件通过（待红队复核）**。产品边界统一为：M1-A 可信播放器只含 P0 播放/会话/后台/PiP/多窗口；投屏/SMB/DLNA/FTP/SFTP/RTSP/RTMP 不在 M1.5；TV 独立 M3。
- 未关闭：28 组范围/增强项下沉（产品）、设备/片源/工具 owner/日期、M2 69 项（实际交付 68）排期。
- 证据：`ROADMAP` §3.5/§3.6/§3.8/§8.2、`DECISIONS` ADR-008、94 §12。

### 1.6 红队（RV-REDTEAM）

- 结论：**v1 FAIL（p0Count=11：docP0=2（P0-N1/P0-N2）+ evidenceP0=9（G-E1..G-E9）；p1Count=20：docP1=10（N1..N10）+ evidenceP1=10（G-T1..G-T10））**。本轮 doc 项已修复：P0-N1/P0-N2、N5/N6/N7/N8 文档级已修复（红队 PASS_WITH_GATES；待人类签字）；证据类保持 OPEN。修复后由新红队复核判定，**本文件不宣告通过**。
- 抽查/发现：播放态绕过（已修）、settings/detail/overlay × mini（已补用例）、代理路径/TTL/并发（已统一）、XML XXE（已加预扫描）、HLS 分片校验（已要求 loader/代理 + SEC-049）、本地回环 vs LAN 绑定（已拆 listener）、SMB 投屏上游（已改 libsmb2）；范围回归、libsmb2 绝对化、Surface 所有权、媒体库 schema、性能阈值、统计/里程碑、API 版本、REVIEWS 台账、未证实绝对化、动效 token 见 `REVIEWS_REDTEAM_v1.md`。
- 未关闭：真机/渗透/法务/供应链；红队复核对本轮修订的确认。
- 证据：`docs/REVIEWS_REDTEAM_v1.md`、`docs/GATES.md`、§3.1。

---

## 2. P0 逐条处置

| ID | 发现 | 文档 | 处置 | 状态 | 关闭证据/剩余 |
|---|---|---|---|---|---|
| P0-01 | 91 §7.4 播放态抑制被 page 收窄，mini/PiP/cast 在 settings/detail/overlay 可绕过 | 91 | 改为无条件 `videoActive/miniVisible/pip/casting/backgroundVideo → OFF`；补 settings/detail/overlay 用例；§6.1 门控补全 | **Fixed（文档）** | R-91-02 的代码评审/节点树 E/D 证据仍未关闭；见 P0-07 与 §4.1 G-E8（E/D 行证据台账） |
| P0-02 | 11/93 默认 cleartext=false + domainSettings，08 主张全局明文；两套互斥 | 11/08/93 | 裁决：唯一配置源、默认 false、LAN IP 不能放行则功能不可用、不退回全局明文；08 N-01 已回填 | **Partial** | SEC-045/046/050 API20/26 真机；未通过前投屏/DLNA 不发布 |
| P0-03 | 12 K-37 net 变体启用 FFmpeg network/RTSP，违背 CVE-2026-107696 缓解 | 12/08/11 | 裁决 M2 只构建/发布 base；net 变体不构建；RTSP/RTMP 默认 M3；恢复条件写入 ADR-006 | **Partial** | CVE 复核 + 重定向/超时/fuzz 证据；net 变体 CI 阻断 |
| P0-04 | libsmb2 6.3 仅凭 release note 宣称修复 CVE-2025-57632 | 11/12/93/08 | 改为“宣称修复、覆盖未验证”；固定 tag/commit `5e75eeb` + SHA256；加 ASan PDU fuzz 门禁；未闭环 SMB 不发布 | **Open（证据）** | tarball SHA256、上游 diff/PoC、ASan fuzz；SMB 保持禁用 |
| P0-05 | 93 列 7 个 P0 且独立 review 未执行，11 却写“安全/合规通过” | 11/93 | 11 改为“条件通过/未通过独立 review”；93 增加 P0 关闭台账；本文件记录六类审核（产品/红队分列） | **Partial** | 文档级审核已执行；真机渗透/法务/供应链 P0 未关闭（G-E*） |
| P0-06 | ROADMAP M1-C 出口“28 组主路径 100% E”与组 15/16/28 的 D/D/C 矛盾 | ROADMAP/94 | 改为分 E/D/C；组 15/16/28 只签 E 状态机；禁止“28/28 E”；94 §12.1/§12.4 已回填 | **Fixed（文档）** | 需 CI/签收脚本执行；M1-C 尚未执行 |
| P0-07 | 55 个 P0 E 行含 D 子能力，备注未标“D 未验收” | ROADMAP/01/06 | 增加主等级 E+D 规则；K-01/K-04/K-13/G-01/G-21 等关键行已标注；M1-A 脚本必须读域文档等级 | **Partial** | 55 行完整清单由 CI 生成；未逐行人工回填 |
| P0-08 | M1.5 边界冲突：投屏/SMB/DLNA/C-18/G-23 被 94/README/00 写入 M1.5 | 00/README/94/ROADMAP | 00 §0.2、README §2.4、94 §12.2 回填；M1.5 只含 P0 的硬解/HDR/PiP/后台/多窗口/音频路由；ADR-008 裁决 | **Fixed（文档）** | 需产品/设备 owner 签字；M1.5 未开始 |
| P0-N1 | 红队 v1：M1.5/M2 范围回归（01/ARCH/92 仍写 SMB 代理吞吐 M1.5、RTSP M2 等） | 01/ARCH/92/00/ROADMAP/94/09/08/02 | 统一 ADR-006/008：M1.5 不含 SMB/WebDAV/DLNA/投屏；M2 只 Engine B + Engine C SMB；RTSP/RTMP/FTP/SFTP M3；FFmpeg net 变体不构建 | **Fixed（文档；红队 PASS_WITH_GATES；待人类签字）** | 回填位置：ROADMAP §3.8 与 §4.1 K-16、94 §5.1/§6.1/§12.2、09 §4.7、08 §N-13/§6.5、00 §2.1/§6.2、02 §1.1；证据门禁 G-E2/G-E3/G-E4 仍 OPEN |
| P0-N2 | 红队 v1：ARCH/11 写“libsmb2 6.3 即修复 CVE-2025-57632” | ARCH/11 | 统一“6.3 宣称修复、覆盖未验证；SMB 禁用直到 G-E2；固定 tag/commit + SHA256 + 上游 diff/PoC + ASan fuzz” | **Fixed（文档；红队 PASS_WITH_GATES；待人类签字）** | G-E2 仍 OPEN |

---

## 3. P1 逐条处置（按主题合并）

> 原始 46 条含重复（TTL/路径、VIBRATE、L-18 绑定、C-05 SMB、XXE 等各出现 2–3 次）；下表按独立问题列出，括号内为原始条数。

| 主题 | 文档 | 处置 | 状态 |
|---|---|---|---|
| N-03 DASH 被写成 E | 08/00/ROADMAP/94/README | N-03 改 C；E 仅 MPD 解析/动态 MPD 拒绝/错误路径；实播需设备证据；01/94/README 口径同步 | Fixed |
| N-11 FTP/SFTP 与构建禁用冲突 | 08/00/ROADMAP | 降 P2/M3；M2 不承诺、入口隐藏；恢复需 libssh2 pin/SBOM/NOTICE/CVE | Fixed |
| S-12 PGS/VobSub allowlist 缺失 | 05/12 | K-37 allowlist 加 `sup,vobsub` demuxer + `pgssub,dvdsub` decoder；SBOM/样本回归要求 | Fixed（文档） |
| S-14 libass 依赖未 pin | 05/12/11 | 12 pin 表加 libass/FreeType/HarfBuzz/FriBidi；11 许可证表补行；仍待 SHA256/构建证据 | Partial |
| X-01 缺 VIBRATE | 11 | 权限表/API 说明补 VIBRATE（system_grant/normal、since 7）；93 F-09 关闭 | Fixed |
| L-18 绑 0.0.0.0 | 07/93 | 改绑具体 Wi-Fi/Ethernet IP；蜂窝/其他网卡不可达列为验收；F-04 关闭 | Fixed（文档） |
| C-05 SMB 上游用 libcurl | 09/12/93 | 改 SMB→libsmb2、HTTP/WebDAV→libcurl；F-10 关闭 | Fixed |
| X-08 TTL 4h / `/p/` / 并发/CPU | 11/09 | 2h、`/s/...`、每 token 4/全局活动 4/socket 16、CPU 5/8/12；F-01/F-02/F-03/F-08 关闭 | Fixed |
| 跨文档性能数值 | 01/02/03/06/07/09/10/13/94 | 92 为唯一源；01/03/13/94 已回填 PB-ID；02/06/07/09/10 加“92 唯一源”注；13 T-14 改本地 P95 500ms/目标 350ms | Partial（逐项数值仍待 CI 校验） |
| 缺“文件夹视图/目录浏览” | 00/07 | 明确 OUT-09，不新增 ID；L-07 只扫描导入、L-09 只筛选；产品改判需新增 ID | Fixed |
| 投屏代理契约冲突 | 11/09/92/93 | 常量表统一；11/09/92 引用 93；C-12 用例重写 | Fixed |
| NFO/XML XXE | 07/08/11 | 所有 XML 入口字节级预扫描拒 DOCTYPE/ENTITY + `supportDoctype:false`；XXE/billion laughs 验收 | Fixed（文档） |
| 03/10 ID 命名空间冲突 | 03/10/README | 03 改 R-01..R-07；10 附录改 A1..A7；README 加 ID 规则；CI 正则 | Fixed |
| 90 spring vs duration | 90/91/92/94/06 | panel 改固定曲线；spring 统一 0.86 且无 duration；V-07 用 onFinish/geometryTransition；删除“不改 06” | Fixed（文档） |
| 92 重复 motion token | 92 | §12.1 删除重复表，改引用 90；HUD 80ms、stagger 20ms、hero 320/280、pause 无材质、粒子禁用 | Fixed |
| 暂停态 blur/材质 | 91/92/94 | 统一 PAUSED 可见画面 = REDUCED，无 blur/材质/光效/动态阴影 | Fixed |
| 91 §6.1 门控不完整 | 91 | 补 `!playback/!amoled/!reduceMotion/level==FULL`；hdsEffect TV 例外拆出；补 API×设备×播放态 E 矩阵 | Fixed |
| systemMaterial 放过 DEFAULT | 91 | 改为 `state===ENABLE && isImmersiveMaterialSupported && !playback && !amoled && !reduceMotion`；默认 disable | Fixed |
| GPU 4ms 单项相加超限 | 91/92/94 | 加互斥矩阵与合计硬上限；max-effects 用例；降级顺序 | Fixed |
| Phase R review 门禁/REVIEWS 缺失 | 全部 | 创建本文件；六类审核记录（红队 v1 单列，见 §1.6）；ROADMAP §8 更新；90/91/06 状态行更新 | Fixed（文档；非人类签字） |
| 90 V-06 0ms vs 10 G-22 200/250ms | 90/10 | 10 改为布局/resize 0ms；仅非 Surface 内容区允许 150ms 并登记 | Fixed |
| 92 V-07 350ms vs 320/280 | 92/90/94 | 改 320/280 目标，350 仅 guardrail | Fixed |
| 08 N-08 `remoteValidation:'skip'` | 08/11 | 删除 skip；自签名仅 caData/主机指纹 + 确认；平台只提供 skip 时一次性/不持久/记录风险 | Fixed |
| 08 STORE_PERSISTENT_DATA 过度声明 | 08/11 | 记住密码只需默认 Asset；IS_PERSISTENT 仅“卸载后保留”独立开关，默认关/不声明 | Fixed |
| 08 本地 127.0.0.1 vs LAN 绑定 | 08/09/11 | 拆两个 listener：投屏只 LAN IP；本地回环仅 127.0.0.1；禁止 0.0.0.0；测试蜂窝不可达 | Fixed |
| HLS/DASH 逐分片校验不可实现 | 11/08/93 | 要求 loader/代理路径重写/校验分片/key；SEC-049 恶意 manifest；否则删除承诺 | Partial（实现待 Spike） |
| RTSP/RTMP 明文/TLS | 08/12/11 | 默认仅 LAN + 确认 + 明文警告；凭据不进 URL；rtsps/rtmps 不支持不宣称；残余风险入台账 | Fixed（文档） |
| K-37/K-40 LGPL/HAP 签名 | 12/11/93 | 明确 P0；要求源码/configure/对象/静态库/可复现脚本/HAP 重打包说明 + 法务书面 | Open（法务） |
| 08 X-08 URL 格式（重复） | 11/09/93 | 已并入 TTL/路径项 | Fixed |
| ROADMAP M1.5 覆盖 K-18/K-19/K-20/N-03/A-05 | ROADMAP/ARCH | M1.5 范围/exit 补逐容器/编码/设备证据；N-03 C、S-06 兜底；ARCH M1.5 已修正 | Fixed |
| 28 组过宽/119 P0 | ROADMAP/00 | 保留 28 组边界；增强项下沉候选列入 RR-11；M1-C 分 E/D/C；产品签字仍未完成 | Open（产品） |
| 94 P0 用例粒度过粗 | 94 | K-18/K-19/K-20/A-05/C-09/N-09 拆分；E 不写 D 阈值；矩阵型逐项 expected | Fixed |
| 94 重复 TC ID | 94 | §9 改 1xx；CI caseId 唯一性；manifest 唯一绑定 | Fixed |
| G-01/G-21 依赖 G-24 mini | 06/10/94/ROADMAP | M1-C 只验全屏返回；mini 下沉 M1.1/M2（ADR-008）；94 mini 用例标 P1 | Fixed（范围） |
| M2 项数不可排期 | ROADMAP | 拆 M2.0/M2.1/M2.2 + owner/exit；RR-21；原 N-11/N-12 移出 | Partial（owner/日期待定） |
| Phase R 六类 review 未执行 | README/ROADMAP | 本文件六类（技术/完备/动效/安全/产品/红队）；红队 v1 单列并记录 FAIL；说明非人类签字；真机渗透未执行 | Fixed（文档；红队 PASS_WITH_GATES；待人类签字） |
| DEV-02..07/工具未排期 | ROADMAP/94/13 | 增设备/工具台账与 M1.5 硬入口；owner/日期 TBD | Open（项目负责人） |
| 触觉权限重复项 | 11/93/13 | 已并入 X-01 VIBRATE | Fixed |
| 07 L-18 在 93 F-04 重复 | 07/93 | 已修 07；F-04 标已修 | Fixed |
| 11 结论“安全通过” | 11 | 改条件通过；见 P0-05 | Fixed（文档） |

### 3.1 红队 v1 文档级 P1（N1..N10）处置

> 来源：`docs/REVIEWS_REDTEAM_v1.md` §P1。这 10 项是本次红队新增/重述的文档级 P1；与上表旧项重叠的已合并，不重复计数。

| 红队项 | 问题 | 处置文档 | 本轮状态 |
|---|---|---|---|
| N1 ARCH 未同步 DECISIONS/REVIEWS | §0.1/§13 仍写待写、ROADMAP v0.1；ADR 编号冲突；R-01 仍写未裁决 | ARCH/DECISIONS/ROADMAP | 文档级已修（ARCH 由修订者 A 回填） |
| N2 投屏代理契约 | `/p/` 路径、127.0.0.1 被称 LAN 代理 | 08/09/11/93/ARCH | 文档级已修：统一 `/s/...`；LAN listener 绑具体 LAN IP，本地回环仅 127.0.0.1 |
| N3 Surface 所有权 | K-04 旧备注把 mini/full/PiP/cast/预览写成各自独立 lease | ROADMAP/00/01/ARCH/10 | 文档级已修：mini/full 同一根 XComponent/同一 lease；cast 不本地渲染；PiP 当前页 lease pin；仅 preview 独立 lease |
| N4 媒体库 schema | 07 与 10/ARCH 两套 schema | 07/10/ARCH/DECISIONS | 文档级已修：ADR-011 统一（07/10/ARCH 引用） |
| N5 性能阈值冲突 | ROADMAP 8h soak 100 切轨 ≥99.5% vs PB-SOAK-03 ≥99%；06/08/10/92 旧值 | ROADMAP/ARCH/06/08/10/92/94 | **Fixed（文档；红队 PASS_WITH_GATES；待人类签字）**：soak 切轨统一 ≥99%；08 N-01..N-04 原单值（1.5s/800ms/2.0s/2.5s）已回填为引用 92 §3.3 `PB-OPEN-02..05`/`PB-SEEK-03`，删除单值 |
| N6 统计/里程碑计数 | 旧 E/D/C 统计与逐行不符；§3.9 标题 21 项但列表多 1 个 ID；N-13 重复计数；M2 统计含 N-13 但 M2.x 不交付，G-E9 不可落实；C-18/X-04/X-05/X-09/X-13/X-14/T-09/T-10/T-15 未入子范围 | ROADMAP/00 | **Fixed（文档；红队 PASS_WITH_GATES；待人类签字）**：E132/D53/C30；M2 统计 69、实际交付 68，M3 22，N-13 按 M3 门禁单列；C-18/X-04/X-05/X-09/X-13/X-14/T-09/T-10/T-15 已回填进 M2.0-2.2；owner/日期仍待 G-E9（OPEN）；N-12 移 M3 |
| N7 API 版本事实 | HdsTabsMiniBar/TLSSocketServer/A-13 版本表述；后台任务数跨文档口径 | 10/91/07/04/ARCH/README/00 | **Fixed（文档；红队 PASS_WITH_GATES；待人类签字）**：ARCH §7.8/API-08、README §2.2、00 C-08/§6.1 已回填“SDK 注释不完整，待真机/文档复核；仅作设计假设，不对外承诺” |
| N8 REVIEWS 台账/门禁自相矛盾 | 旧摘要按 8 项计、§5 逐份写 0、五类与六类口径不一致 | REVIEWS | **Fixed（文档；红队 PASS_WITH_GATES；待人类签字）**：计数改 p0Count=11（docP0=2+evidenceP0=9）/p1Count=20（docP1=10+evidenceP1=10）；P0-N1/N5/N6/N7/N8 标 Fixed（文档）；§5 改“文档级已修复/证据 P1 OPEN”；红队 v1 单列 §1.6 |
| N9 未经验证绝对化 | --disable-network 统一走 libcurl；并发常量被写成已证实 | README/01/93 | 文档级已修（修订者 A/B 回填） |
| N10 动效 token 未统一 | 05/06/07 自造 spring/duration | 05/06/07/90 | 文档级已修（修订者 C 回填） |

> “文档级已修”只表示矛盾已回填，不等于红队复核通过；修复后需由新红队按 `REVIEWS_REDTEAM_v1.md` 复核口径重新判定。

---

## 4. 剩余 P0/P1 清单（必须带到 M0.5/M1.5/M2）

### 4.1 P0 证据门禁（与 `GATES.md` §1 同 ID）

> 本表与 `docs/GATES.md` §1 一一对应：旧编号 P0-E1..P0-E9 = GATES G-E1..G-E9；状态以 GATES 为准，**全部 OPEN**。证据门禁不能通过改文字关闭。

| ID（旧 P0-E） | 事项 | owner（角色） | 关闭条件 | 目标 | 状态 |
|---|---|---|---|---|---|
| G-E1（P0-E1） | `domainSettings` 对 LAN IP/动态 IP 的支持与 cleartext 实际行为 | 架构/安全 | API20/26 真机抓包；确认唯一配置源；SEC-045/046/050；不支持则投屏/DLNA 明确不可用 | M0.5 | **OPEN** |
| G-E2（P0-E2） | 当前 libsmb2 pin 的 CVE-2025-57632 覆盖 | Native/安全 | 源码锁定和上游修复已核对，回归与 ASan/UBSan PDU fuzz 待验。SMB 保持禁用。[G-E2 门禁](GATES.md) | M0.5 | **OPEN** |
| G-E3（P0-E3） | FFmpeg RTSP CVE-2026-107696 / net 变体 | 架构/安全 | 复核 pin 版本；M2 只构建 base；恢复需重定向 ≤2 跳、超时/取消、URL 校验、ASan fuzz、单独 SBOM | M0.5 | **OPEN** |
| G-E4（P0-E4） | HAP 签名 vs LGPL 重链接 | 法务/构建 | 书面结论 + 源码/configure/对象/静态库/重打包说明；HAP 可重链接验证 | M2 前 | **OPEN** |
| G-E5（P0-E5） | 代理/DLNA/投屏/锁屏真机 D 安全验收 | 测试/安全 | DEV-02..07 + 同 LAN PC + Cast+/DLNA 接收端；SEC-001..036/077..080、RT-01..04/06/07；真机渗透 | M1.5/M2 | **OPEN** |
| G-E6（P0-E6） | `XmlPullParser` DTD/外部实体实际行为 | 安全/测试 | XXE/billion laughs 样本实测；预扫描 + `supportDoctype:false` 证据 | M0.5 | **OPEN** |
| G-E7（P0-E7） | ArkTS 代理 4K60 吞吐/并发 | Native/性能 | PB-CAST-03；native server Spike；CPU/内存/2h | M2 前 | **OPEN** |
| G-E8（P0-E8） | 55 个 E+D 行逐行备注与 CI 清单 | 交付/CI | CI 从域文档生成 E/D/C 清单并阻断缺备注；M1-A 签收脚本 | M1-C 前 | **OPEN** |
| G-E9（P0-E9） | M2 交付项 owner/日期/exit（N-13 按 M3 门禁单列，不计入 M2 exit；统计 M2=69、实际交付=68） | 产品/交付 | M2.0/M2.1/M2.2 三个子里程碑 owner/日期/exit 签字 | M2 前 | **OPEN** |

### 4.2 P1 证据门禁（与 `GATES.md` §2 同 ID）

| ID | 事项 | 目标 | 状态 |
|---|---|---|---|
| G-T1 | HLS/DASH 逐分片/密钥 URI 校验（MediaSourceLoader/代理 + SEC-049；否则删除承诺） | M2 | **OPEN** |
| G-T2 | libass/FreeType/HarfBuzz/FriBidi 供应链（SHA256/ABI/CVE/SBOM/NOTICE + 构建 Spike） | M0.5/M2 | **OPEN** |
| G-T3 | PGS/VobSub allowlist 样本/许可（`sup/vobsub` + `pgssub/dvdsub` 回归）。[G-T3 位图字幕设备复验](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/F3-subtitles.md#g-t3-位图字幕设备复验与关闭) | M2 | **CLOSED** |
| G-T4 | 28 组是否过宽/增强项下沉（G-09/G-12/P-05/P-07/P-08/P-16/P-17/S-10/V-09 等裁决签字） | M0 前 | **OPEN** |
| G-T5 | 设备/片源/工具 owner/日期（DEV-02..07、5GHz AP/弱网、功率计、高速相机） | M1.5 入口 | **OPEN** |
| G-T6 | 逐项性能数值回填 92（02/06/07/09/10 引用 92 唯一源；CI 冲突检查） | M1-C | **OPEN** |
| G-T7 | 94 矩阵 expected/CI caseId（逐项 expected；caseId 唯一；预期冲突检查） | M1-C | **OPEN** |
| G-T8 | motion.hero settle/黑帧真机（高速相机测量） | M1.5 | **OPEN** |
| G-T9 | VIBRATE 权限对账（签名 HAP 与同包安装后的 `bm dump` 一致）。[G-T9 权限对账](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/G19-haptics-20261122.md#2026-11-23-g-t9-vibrate-权限对账) | M1-C | **CLOSED** |
| G-T10 | 代理常量 CI 一致性（09/11/93 常量表与代码；ARCH 无 `/p/`、无 4h 残留） | M2 | **OPEN** |

### 4.3 接受/记录的残余风险

- 代理 HTTP 无 TLS，可被同网段嗅探/重放；靠 token+TTL+只 LAN+用户提示降低，残余接受（93 R-02/R-04）。
- 个人使用/内部测试不等于安全/合规豁免；上架需重做隐私/许可/渗透（ADR-009）。
- G-T3 的外挂样本回归和许可溯源已完成。内嵌与坏文件、真机 D、播放器接入和发行 LGPL 仍按各自验收。[G-T3 位图字幕设备复验](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/F3-subtitles.md#g-t3-位图字幕设备复验与关闭)
- G-T9 的关闭覆盖构建和模拟器装机权限。物理振动与静音、省电条件仍待 D 验收。[G-T9 权限对账](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/G19-haptics-20261122.md#2026-11-23-g-t9-vibrate-权限对账)
- 本审核为 AI workflow，非人类 reviewer 签字；人类复核应复用本文件编号并补充签字。

---

## 5. 逐文档状态与签字位

| 文档 | 本轮状态 | 文档级 P0 | 文档级 P1 / 证据 P1 | 人类复核签字/日期 |
|---|---|---|---|---|
| `README.md`（research） | 文档级已修复（红队 PASS_WITH_GATES；待人类签字） | 0 | 文档级 P1 已修（N7；待复核）/ 证据 P1 OPEN | ____ / ____ |
| `00-feature-inventory.md` | 文档级已修复（红队 PASS_WITH_GATES；待人类签字） | 0（P0-N1 已修） | 文档级 P1 已修（N6/N7；待复核）/ 证据 P1 OPEN（OUT-09） | ____ / ____ |
| `01-playback-engine.md` | 文档级已修复（红队 PASS_WITH_GATES；待人类签字） | 0 | 文档级 P1 已修 / 证据 P1 OPEN（性能引 92） | ____ / ____ |
| `02-formats-codecs.md` | 文档级已修复（红队 PASS_WITH_GATES；待人类签字） | 0（P0-N1 已修） | 文档级 P1 已修 / 证据 P1 OPEN（数值引 92） | ____ / ____ |
| `03-video-render-sync.md` | 文档级已修复（红队 PASS_WITH_GATES；待人类签字） | 0 | 文档级 P1 已修 / 证据 P1 OPEN（ID/性能） | ____ / ____ |
| `04-audio.md` | 文档级已修复（红队 PASS_WITH_GATES；待人类签字） | 0 | 文档级 P1 已修 / 证据 P1 OPEN | ____ / ____ |
| `05-subtitles.md` | 文档级已修复（红队 PASS_WITH_GATES；待人类签字） | 0 | 文档级 P1 已修 / 证据 P1 OPEN（allowlist/pin） | ____ / ____ |
| `06-player-ui-gestures.md` | 文档级已修复（红队 PASS_WITH_GATES；待人类签字） | 0 | 文档级 P1 已修 / 证据 P1 OPEN（mini/spring） | ____ / ____ |
| `07-media-library-files.md` | 文档级已修复（红队 PASS_WITH_GATES；待人类签字） | 0 | 文档级 P1 已修 / 证据 P1 OPEN（L-18/XXE/ADR-011） | ____ / ____ |
| `08-network-sources.md` | 文档级已修复（红队 PASS_WITH_GATES；待人类签字） | 0（P0-N1 已修） | 文档级 P1 已修（N5；待复核）/ 证据 P1 OPEN（DASH/FTP/RTSP/XML） | ____ / ____ |
| `09-cast-background-pip.md` | 文档级已修复（红队 PASS_WITH_GATES；待人类签字） | 0（P0-N1 已修） | 文档级 P1 已修 / 证据 P1 OPEN（代理常量） | ____ / ____ |
| `10-app-shell-adaptive.md` | 文档级已修复（红队 PASS_WITH_GATES；待人类签字） | 0 | 文档级 P1 已修 / 证据 P1 OPEN（布局/ID） | ____ / ____ |
| `11-security-privacy.md` | 文档级已修复（红队 PASS_WITH_GATES；待人类签字） | 0 | 文档级 P1 已修 / 证据 P1 OPEN（TLS/代理/XML），G-T9 CLOSED。[G-T9 权限对账](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/G19-haptics-20261122.md#2026-11-23-g-t9-vibrate-权限对账) | ____ / ____ |
| `12-build-native.md` | 文档级已修复（红队 PASS_WITH_GATES；待人类签字） | 0 | 文档级 P1 已修 / 证据 P1 OPEN（pin/allowlist/net） | ____ / ____ |
| `13-testing-accessibility-i18n.md` | 文档级已修复（红队 PASS_WITH_GATES；待人类签字） | 0 | 文档级 P1 已修 / 证据 P1 OPEN（性能引 92） | ____ / ____ |
| `90-motion-design-system.md` | 文档级已修复（红队 PASS_WITH_GATES；待人类签字） | 0 | 文档级 P1 已修 / 证据 P1 OPEN（spring/V-07） | ____ / ____ |
| `91-visual-effects.md` | 文档级已修复（红队 PASS_WITH_GATES；待人类签字） | 0 | 文档级 P1 已修 / 证据 P1 OPEN（EffectPolicy/门控/GPU） | ____ / ____ |
| `92-performance.md` | 文档级已修复（红队 PASS_WITH_GATES；待人类签字） | 0 | 文档级 P1 已修 / 证据 P1 OPEN（token 去重） | ____ / ____ |
| `93-security-threat-model.md` | 文档级已修复（红队 PASS_WITH_GATES；待人类签字） | 0 | 文档级 P1 已修 / 证据 P1 OPEN（F 项） | ____ / ____ |
| `94-test-matrix.md` | 文档级已修复（红队 PASS_WITH_GATES；待人类签字） | 0（P0-N1 已修） | 文档级 P1 已修（N6 统计/RTSP 用例；待复核）/ 证据 P1 OPEN（E/D/C/ID/粒度） | ____ / ____ |
| `docs/ROADMAP.md` | 文档级已修复（红队 PASS_WITH_GATES；待人类签字） | 0（P0-N1 已修） | 文档级 P1 已修（N5/N6；待复核）/ 证据 P1 OPEN（M1-C/M1.5/M2/统计） | ____ / ____ |
| `docs/ARCHITECTURE.md` | 文档级已修复（红队 PASS_WITH_GATES；待人类签字） | 0（P0-N1 已修） | 文档级 P1 已修（N7；待复核）/ 证据 P1 OPEN（M1.5/M2） | ____ / ____ |
| `docs/DECISIONS.md` | 已产出（v1.1） | 0 | 文档级 P1 已修 / 证据 P1 OPEN | ____ / ____ |
| `docs/REVIEWS.md` | 本文件（v1.2） | 0 | 文档级 P1 已修（N8；红队已复核）/ 证据 P1 OPEN | ____ / ____ |

> “文档级 P1 已修（待复核）”表示文档级矛盾已回填，仍需人类签字/新红队复核，不表示证据关闭；P0-N1/N5/N6/N7/N8 见 §2/§3.1。证据 P0 全部 **OPEN**。证据 P1 有 8 项 **OPEN**，G-T3 与 G-T9 **CLOSED**。各项以门禁台账为准。[证据门禁](GATES.md)

---

## 6. 变更记录

| 日期 | 版本 | 变更 |
|---|---|---|
| 2026-11-10 | v1.0 | 初版：五类审核（产品+红队合并）、8 P0/46 P1 逐条处置、P0 关闭台账、剩余风险、逐文档签字位 |
| 2026-11-10 | v1.1 | 红队 v1 回填：P0 改为“P0-E 9 项 + P0-N 文档 2 项”；§4.1 与 GATES G-E1..G-E9 同 ID；§4.2 改 G-T1..G-T10 全 OPEN；§5 改“文档级 P1 已修/证据 P1 OPEN”；红队单列为第六类（§1.6），不再逐份写 0；P0-01 交叉引用改 G-E8（修订者 D） |
| 2026-11-10 | v1.2 | 终稿回填：P0-N1/P0-N2、N5/N6/N7/N8 文档级修复；证据门禁 G-E/G-T 全部保持 OPEN，证据 P1 OPEN；G-E9 口径改“M2 交付项（N-13 单列）”；§5 改“文档级已修复（红队 PASS_WITH_GATES；待人类签字）/证据 P1 OPEN”；DECISIONS 引 v1.1；人类 reviewer 仍未签字；M2/M3 计数改 69/22（N-12 移 M3） |
| 2026-11-10 | v1.3 | 红队终审：documentP0=0、documentP1=0、evidenceGatesOpen=19，verdict=PASS_WITH_GATES；文档级通过，证据门禁全部 OPEN；待人类 reviewer 签字 |
| 2026-11-23 | 门禁复验 | G-T9 的 M1-C 构建声明和装机权限对账关闭，真机 D 与 Phase R 人类签字待验。[G-T9 权限对账](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/G19-haptics-20261122.md#2026-11-23-g-t9-vibrate-权限对账) |
| 2026-11-23 | 门禁复验 | G-T3 外挂 PGS/VobSub 回归与许可溯源关闭。[G-T3 位图字幕设备复验](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/F3-subtitles.md#g-t3-位图字幕设备复验与关闭) |
