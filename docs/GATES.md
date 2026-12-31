# HyPlayer 证据门禁台账（GATES）

> 2026-12-31 归档说明。旧验收材料已移出当前分支，文内旧报告链接指向归档前的 Git 版本。[查阅办法](../README.md#历史验收材料)。原报告仅对应当时的构建。

> 版本 v1.1
> 更新于 2026-11-23
> 文档级 P0/P1 已修复。证据 P0 有 9 项、证据 P1 有 8 项保持 OPEN，G-T3 与 G-T9 已关闭。[关闭记录](#3-关闭记录) · [审核台账](REVIEWS.md#4-剩余-p0p1-清单必须带到-m05m15m2)
> 作用: 把“文档能修的矛盾”和“必须真机/供应链/法务才能关闭的证据”分开。**证据门禁未关闭前，相关功能不得发布、不得标 `[x]`、不得在文档/UI 宣称已通过。**

## 0. 规则

1. 证据门禁不是文档缺陷，不能通过改文字关闭；只能由真机报告、供应链证据、法务书面结论关闭。
2. 未关闭门禁对应功能默认 **禁用/隐藏/标未验收**：
   - G-E2/G-E7：SMB、投屏代理相关入口默认关闭。
   - G-E1：cleartext/LAN 代理不可用时，投屏/DLNA 功能不可用，不退回全局明文。
   - G-E3：FFmpeg net 变体不构建；RTSP/RTMP 默认 M3。
   - G-E4：HAP 签名/LGPL 未闭环前不对外分发。
   - G-E5/G-E6/G-E8/G-E9：对应真机/CI/排期门禁未关闭前，M1.5/M2 不得签收。
3. 任何文档把 OPEN 门禁写成“已修复/已通过/必须 ≥x 即修复”的绝对化表述，都按 P0 文档矛盾处理。
4. 关闭门禁必须在本文件追加：日期、证据路径/SHA256、设备/片源/构建号、审核人（角色）、结论；并把状态改为 CLOSED。
5. 本文件与 `docs/REVIEWS.md` §4、`docs/ROADMAP.md` 风险登记、`docs/DECISIONS.md` ADR 证据字段互相引用。

## 1. 证据 P0（阻断发布/用户可见实现）

| ID | 事项 | Owner（角色） | 关闭条件 | 目标 | 状态 |
|---|---|---|---|---|---|
| G-E1 | cleartext/domainSettings 对 LAN IP/动态 IP 的实际行为 | 架构/安全 | API20/26 真机抓包；确认唯一配置源；SEC-045/046/050；不支持则投屏/DLNA 明确不可用 | M0.5 | **OPEN** |
| G-E2 | libsmb2 7.0.0 安全与接入验收 | Native/安全 | tag/commit、tarball SHA-256、上游修复核对及双 ABI 已记录。PoC、ASan/UBSan PDU fuzz 和 SMB 接入验收待补。SMB 入口保持禁用。[K-38 验证记录](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/K38-libsmb2-20261122.md) | M0.5 | **OPEN** |
| G-E3 | FFmpeg RTSP CVE-2026-107696 / net 变体 | 架构/安全 | B28 调试包和当前未签名 Release `31b68a46` 使用相同的 9.0.2 base，版本位于公告区间。已核对两种 ABI 关闭 FFmpeg 网络及 RTSP。正式发行扫描待验。M2 只构建 base。恢复需重定向 ≤2 跳、超时/取消、URL 校验、ASan fuzz 和单独 SBOM。[公告适用性核对](native/SBOM-draft.md#ffmpeg-公告适用性核对) · [当前 Release 原生清单](native/SBOM-draft.md#8-31b68a46-未签名-release-原生清单) | M0.5 | **OPEN** |
| G-E4 | HAP 签名 vs LGPL 重链接 | 法务/构建 | 已验证 arm64 主机重链接与验签、x86_64 模拟器调试包重装与加载。`f303a4c9` 签名 Debug 与 `2e3b9c66` 未签名 Release 的交付索引复验 24 个应用对象，四个 Release 库均由未剥离输出重现对应包内散列。本次 `52a03ef7` 的 Release 应用库重放核对四个包内 ELF 和双 ABI 的 SDK 提取成员。独立 x86_64 与 arm64-v8a FFmpeg 新构建已归档对象、实际链接参数和 ELF 对比。未签名 Release `f5967583` 核对了八个 FFmpeg 成员与四个应用库的链接重放。历史包缺少当时的 FFmpeg 原始对象与最终链接响应，历史 Debug 未剥离原件也仍缺。K-37 当前源码 pin 已与双 ABI 构建核对。最终 NOTICE、源码交付、正式发行签名与重打包、arm64 真机和法务书面结论待验。[重链接与运行验证](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/GE4-HAP-relink-20261123.md) · [当前构建交付材料](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/artifacts/ge4-f303-delivery-materials-20261124/repackaging.md) · [Release 应用库链接重放](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/GE4-release-app-linkmap-20261125.md) · [FFmpeg x86_64 新构建](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/GE4-FFmpeg-forward-x86-20261125.md) · [FFmpeg arm64-v8a 新构建](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/GE4-FFmpeg-forward-arm64-20261125.md) · [双 ABI 未签名 Release 候选](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/GE4-FFmpeg-forward-main-release-20261125.md) | M2 前 | **OPEN** |
| G-E5 | 代理/DLNA/投屏/锁屏真机 D 安全验收 | 测试/安全 | DEV-02..07 + 同 LAN PC + Cast+/DLNA 接收端；SEC-001..036/077..080、RT-01..04/06/07；真机渗透 | M1.5/M2 | **OPEN** |
| G-E6 | XmlPullParser DTD/外部实体实际行为 | 安全/测试 | XXE/billion laughs 样本实测；预扫描 + `supportDoctype:false` 证据 | M0.5 | **OPEN** |
| G-E7 | ArkTS 代理 4K60 吞吐/并发 | Native/性能 | PB-CAST-03；native server Spike；CPU/内存/2h | M2 前 | **OPEN** |
| G-E8 | E+D 逐项备注、CI 清单与 M1-A 检查 | 交付/CI | 103 项 E+D 的 D 子能力备注已通过本地清单检查。正式 CI 接入、验收构建和结构化真机证据待补，M1-A 仍为 BLOCKED。[T-15 核验记录](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/T15-evidence-check-20261122.md) | M1-C 前 | **OPEN** |
| G-E9 | M2 交付项 owner/日期/exit（N-13 按 M3 门禁单列，不计入 M2 exit；统计 M2=69、实际交付=68） | 产品/交付 | M2.0/M2.1/M2.2 三个子里程碑 owner/日期/exit 签字 | M2 前 | **OPEN** |

## 2. 证据 P1（对应里程碑前关闭）

| ID | 事项 | Owner（角色） | 关闭条件 | 目标 | 状态 |
|---|---|---|---|---|---|
| G-T1 | HLS/DASH 逐分片/密钥 URI 校验 | 网络/安全 | MediaSourceLoader/代理实现 + SEC-049 恶意 manifest；否则删除承诺。独立探针已验证内置 HLS/DASH 资源供给，以及动态 HLS 播放与停止时取消待处理的本地读取。独立探针另验证单次 HTTPS 片段读取及应用生成清单的单段播放。Apple 样本前三段按需读取已核对，SDK 已取得首帧。同签包另一次清单规划失败。诊断探针另验一笔在途片段请求的 SDK destroy 返回与迟到拒绝。定向外部打开的独立探针复验了取消，以及明确确认后经受信 HTTPS 播放前三段至自然完成。完整远程清单播放、逐跳校验、请求预算及生产路径仍待验。[本地资源探针](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/N04-http-flv-20261123.md#g-t1-本地-hls-与-dash-资源探针) · [动态 HLS 复验](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/N04-http-flv-20261123.md#g-t1-动态-hls-与读取期间停止复验) · [HTTPS 首段读取](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/N04-http-flv-20261123.md#g-t1-https-首段读取探针) · [HTTPS 单段组合播放](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/N04-http-flv-20261123.md#g-t1-https-单段组合播放探针) · [本地主子清单复验](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/N04-http-flv-20261123.md#g-t1-本地主子清单获取与取消探针) · [Apple 清单与首段读取](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/N04-http-flv-20261123.md#g-t1-apple-清单与首段读取探针) · [本地延迟片段复验](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/N04-http-flv-20261123.md#g-t1-本地延迟片段与停止复验) · [Apple HLS 按需读取与失败记录](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/N04-http-flv-20261123.md#g-t1-apple-hls-三段按需读取与规划失败) · [在途请求的 SDK 停止回执](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/N04-http-flv-20261123.md#g-t1-apple-hls-在途请求停止复验) · [点播 v2 本地设备复验](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/N04-http-flv-20261123.md#g-t1-hls-点播接入-v2-设备复验) · [静态 DASH 重写与停止](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/N04-http-flv-20261123.md#g-t1-静态-dash-重写与停止复验) · [HLS 外部打开选择](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/N04-http-flv-20261123.md#g-t1-hls-外部打开选择复验) · [Apple HLS 前三段外部打开](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/N04-http-flv-20261123.md#g-t1-外部打开-apple-hls-前三段) | M2 | **OPEN** |
| G-T2 | libass/FreeType/HarfBuzz/FriBidi 供应链 | Native/合规 | 双 ABI 的来源、构建与公开导出已核对，独立 x86_64 模拟器应用完成 Worker、SDK 像素读回与画布复验。签名探针 `9edea2a3` 的双 ABI SBOM、许可候选与选定公告已复核。FreeType CVE-2026-23865、CVE-2026-95512 涉及的代码编入该包，libass CVE-2026-95127 的处置待证。发行构建的完整 CVE 扫描、SBOM、最终 NOTICE、重链接与合规结论待验。[S-14 应用复验](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/F3-subtitles.md#s-14-应用-worker-与-pixelmap-复验) · [依赖归档与公告](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/artifacts/gt2-s14-supply-chain-9edea2a3/CHECK.md) · [v3 FreeType 回移复验](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/F3-subtitles.md#s-14-应用探针-freetype-回移复验) | M0.5/M2 | **OPEN** |
| G-T3 | PGS/VobSub allowlist 样本/许可 | 字幕/合规 | `sup/vobsub` 与 `pgssub/dvdsub` 的外挂样本在 API 26 模拟器通过。CC0 样本与 FFmpeg 构建许可已溯源。[G-T3 位图字幕设备复验](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/F3-subtitles.md#g-t3-位图字幕设备复验与关闭) | M2 | **CLOSED** |
| G-T4 | 28 组是否过宽/增强项下沉 | 产品 | G-09/G-12/P-05/P-07/P-08/P-16/P-17/S-10/V-09 等裁决签字 | M0 前 | **OPEN** |
| G-T5 | 设备/片源/工具 owner/日期 | 交付/测试 | DEV-02..07、5GHz AP/弱网、功率计、高速相机 owner/日期 | M1.5 入口 | **OPEN** |
| G-T6 | 逐项性能数值回填 92 | 性能/交付 | 02/06/07/09/10 的已有引用已通过本地检查，预算以 92 为准。代表场景的真机测量、逐项覆盖与正式 CI 冲突检查待验。[本地预算引用校验](EXECUTION_STATE.md#g-t6-本地预算引用校验) | M1-C | **OPEN** |
| G-T7 | 94 矩阵 expected 与 CI caseId | 测试 | 本地检查器校验 expected、caseId 唯一性和冲突。337 条用例已涵盖 M1-A 必需定义。正式 CI 接入及按验收构建提交结构化结果待完成。[T-15 核验记录](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/T15-evidence-check-20261122.md) | M1-C | **OPEN** |
| G-T8 | motion.hero settle/黑帧真机 | 动效/测试 | 真机高速相机测 settle/黑帧 | M1.5 | **OPEN** |
| G-T9 | VIBRATE 权限对账 | 构建/测试 | 签名 HAP 声明与同包安装后的 `bm dump` 已对账。[G-T9 权限对账](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/G19-haptics-20261122.md#2026-11-23-g-t9-vibrate-权限对账) | M1-C | **CLOSED** |
| G-T10 | 代理常量 CI 一致性 | 安全/CI | 本地检查核对 09/11/93 投屏规约、架构有效条款和生产 Wi-Fi 传输的有效期引用。C-05/C-12/X-08 投屏代理运行时对账及正式 CI 接入待验。[本地代理常量校验](EXECUTION_STATE.md#g-t10-本地代理常量校验) | M2 | **OPEN** |

## 3. 关闭记录

| 日期 | 门禁 | 证据 | 审核人 | 结论 |
|---|---|---|---|---|
| 2026-11-10 | 文档级红队终审 | documentP0=0、documentP1=0；19 个 G-E/G-T 保持 OPEN | 独立红队（AI） | PASS_WITH_GATES；证据门禁未关闭，相关功能保持禁用/未验收；待人类 reviewer 签字 |
| 2026-11-23 | G-T9 | API 26 x86_64 M0_Phone_Land，普通签名 HAP `11b70998cbd6731050183078bf1a76fdbcc0a047e4ad377b4fea2c1ad40cba78`，2,051 项输入清单 `34f341fabff8987db40a88f67d0c28942d48b47c3635c53450e25dd506aeac95`。[G-T9 权限对账](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/G19-haptics-20261122.md#2026-11-23-g-t9-vibrate-权限对账) · [散列清单](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/artifacts/gt9-11b70998/SHA256SUMS.txt) | 独立复核 `playback_audit` | **CLOSED**，M1-C 构建声明与模拟器安装权限一致。真机 D 与 Phase R 人类签字待验。 |
| 2026-11-23 | G-T3 | API 26 x86_64 M0_Phone_Land，v2 探针 `61d633d3bbeb50586a202eedaefee2a2a5e1c2aa9db873e886413353a3403bee`，FFmpeg 源包 `8c3850283eb25fa026482078a04051e0be17347b09ef81a0849bec15a96e002e`，设备清单 `3b990f671bf13f21aeb2888778915ea6152ab66c5eb973cdd558dac1e0c5d923`。[G-T3 位图字幕设备复验](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/F3-subtitles.md#g-t3-位图字幕设备复验与关闭) · [散列清单](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/artifacts/gt3-bitmap-20261123/SHA256SUMS.txt) | `playback_audit` 静态复核，`integrated_audit` 设备与门禁复核 | **CLOSED**，外挂 PGS/VobSub 两例回归与许可溯源通过。 |
