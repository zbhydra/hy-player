# HyPlayer 执行状态

> 更新于 2026-11-22。W3 M2 集成独立复核结论为 **PASS_WITH_NOTES**。[2026-11-22 集成记录](evidence/M2-integrated-audit-20261122.md)
> 16:31 与 17:05 组合包的 E 子范围、主机回归及门禁检查已记录。[N-07 验证](evidence/N07-webdav-seekable-20261122.md) · [L-17 TMDB 验证](evidence/M2-tmdb.md) · [K-38 ABI 验证](evidence/K38-libsmb2-20261122.md) · [T-15 核验](evidence/T15-evidence-check-20261122.md) · [G-20、P-13、P-14 复验](evidence/G20-player-regression-20261122.md)
> 交接: `docs/HANDOFF.md`
> 规则: `pending -> ready -> running -> review -> fix -> done`；`blocked` 仅表示需要用户决定或证据缺失。
> W3 M2 既往验收（M1-C P0 功能面 E 完成；F8/F10a/F11/F12 E 完成；M1Cv2 文案/P1 复核通过并收口（E，残余 P1）；M2.2a L-16/V-08 海报墙/动效 E 收口并独立复核（PASS_WITH_NOTES，`[~]`，残余 P1）；M2.2b L-17 本地 NFO/手动封面 E 收口并独立复核（PASS_WITH_NOTES，`[~]`，P1 选中栏/证据链已修复重拍）；M2.2c L-19 下载/离线 **E 级 PASS_WITH_NOTES（独立完整复核通过；残余 P1/P2）**：v14 5c4ca6cc 14 图；per-id 串行化/失败门禁/回滚保护；cap/暂停继续/404/校验/删除/离线通过；断点续传与后台/杀进程/1GB/切网 D 未验收；L-20 备份/恢复 **E 级 PASS_WITH_NOTES**（HAP b9db68ba，47 图；导出/播放列表条目/覆盖与设置/损坏/高版本/空/超限通过；独立复核 3 轮无 P0/P1；残余 P2 与回滚设备故障注入缺口）；L-10 收藏/合集 **E 子范围 PASS_WITH_NOTES**（HAP 04eef32d，23 图；独立复核 8 轮无 P0/P1；残余 P2 后台元数据提交与 1000/10k/故障注入）；P-12 普通包 `b28ab668` 通过 `TC-P12-001` 模拟器 E 复验（`[~]`）；P-13 拖动预览与 P-14 文件截图在 2026-11-22 通过本地设备复验（`5fd4ea98`，`[~]`）。

## W0 环境/骨架/视觉验收设施（已完成；E0.5 带 phone 横屏/2in1 遗留项）

| 任务 | 状态 | Owner | Reviewer | 依赖 | 备注 |
|---|---|---|---|---|---|
| E0.1 make/nasm/MSYS2 + env 脚本 | done | worker-e01 | reviewer-e01 | 无 | PASS_WITH_NOTES；MSYS2 20260927、make 4.4.1、nasm 3.02；env/bootstrap 通过 |
| E0.2 API26 phone AVD | done | worker-e02 | reviewer-e02 | 无 | PASS_WITH_NOTES；`Mate 90 Pro` API26 x86_64 在线；AVD 外部先行创建事实已记录 |
| E0.3 HarmonyOS 工程骨架 | done | worker-e03 | reviewer-e03 | 无 | PASS_WITH_NOTES；BUILD SUCCESSFUL；targetSdkVersion 26.0.0 被接受；签名留 E0.4 |
| E0.4 HAP 签名/构建/安装/启动 | done | worker-e04 | reviewer-e04 | E0.2,E0.3 | PASS_WITH_NOTES；signed HAP 安装/启动/截图实测通过；真机签名风险已记录 |
| E0.5 截图/视觉验收基线 | done | worker-e05 | reviewer-e05 | E0.4 | PASS_WITH_NOTES；6 张截图视觉通过；phone 横屏/2in1 标未验收，横屏缺口转 S5/W1 前置 |

## W1 M0.5 Spike

| 任务 | 状态 | 依赖 |
|---|---|---|
| S1 FFmpeg base + libsmb2/libcurl 构建 | done | worker-s1 | reviewer-s1 | PASS；双 ABI 产物/16 项哈希/LGPL/无 legacy/verify-elf 全 PASS；G-E2/E3/E4 OPEN |
| S2 AVPlayer 能力探测/本地+HTTP 播放 | done | worker-s2 | reviewer-s2 | PASS_WITH_NOTES；本地/HTTP/HLS/404 实测；F1 继承：engine 创建/释放竞态、error 清 surface、证据截图描述修正 |
| S3 SurfaceLease/旋转/PiP 生命周期 | done | worker-s3 | reviewer-s3 | PASS_WITH_NOTES；F1 强制修：失效 surfaceId/epoch fence/resume 竞态；phone 方向移交 F2 |
| S4 本地 Samba/WebDAV/DLNA 协议冒烟 | pending | E0.1/E0.3 |
| S5 视觉/动效/自适应壳层基线 | pending | E0.4/E0.5 |

## W2 M1-C（done；E 级 PASS_WITH_NOTES；28 组残余项见 ROADMAP §5.1）

| 任务 | 状态 | 依赖 | 备注 |
|---|---|---|---|
| F1 Engine A 正式实现 | done | S2/S3 | PASS_WITH_NOTES；唯一 AvPlayerEngine；接口冻结；三源/seek/倍速/404/rotate/PiP；S3 三项修复日志通过；D/C 未验收 |
| F2 播放器 UI/手势 | done | F1 | PASS_WITH_NOTES；scrim/HUD/sheet/lock/44vp/文案/ENDED 修复通过；非阻塞：surfaceLost 诊断字段、锁定 toast、亮度末值回写 |
| F3 字幕 | done | F2（已满足） | PASS_WITH_NOTES；UTF-16 BLOCK 解除、切源清轨/回归通过；offset 视觉/内嵌轨/UTF-32 提示 P1 |
| F4-shell 应用壳/设置/主题/i18n | done | F1 | PASS_WITH_NOTES；独立重建/安装、断点/主题/i18n/权限通过；2in1/真机/半折未验收 |
| V-02 播放器减少动效 | partial（主线及模拟器子范围） | M1-C | 低性能档位按规则降低视觉动效，拖动和边界触觉维持原有条件。设置开启后冷启动保留，两种设置下本地播放控制条显隐正常。系统设置联动、动画时长和真机触觉待验。[修正版记录](evidence/artifacts/v02-player-motion-b83c4308/verification.json) |
| V-09 四种主题 | partial（模拟器 E 子范围通过） | M1-C | 主线主题补丁包含系统跟随、浅色、深色、AMOLED 纯黑、冷启动保留和播放连续性。真机功耗、残影及系统控件观感待验。 [V-09 核验](evidence/V09-theme-amoled-20261126.md) |
| F4-library Picker/媒体库/持久化 | done | F4-shell（已满足） | 代码 PASS_WITH_NOTES（续播已修）+ 视觉 PASS_WITH_NOTES（BLOCK 解除）；非阻塞：两张旧 CTA 图/详情空态图/2in1 D/C |
| F6 AVSession/后台/音频焦点 | done | F1/F2/F3（已满足） | PASS_WITH_NOTES；正常 UI session/后台/媒体键/通知/Probe 隔离通过；D/C 未验收 |
| F7 性能埋点/诊断 | done | F1（已满足） | PASS_WITH_NOTES；HYMETRIC open/seek/speed/buffer/error/summary 实测；非阻塞：sanitize 补 scheme、buffer stop 收口、error 去重 |
| M1-C 集成回归 | done | F1-F7 | E 级 PASS_WITH_NOTES；final HAP signed `7e047247…`；59 图；默认倍速/续播/双字幕/后台/比例/控制条复验；D/C/2in1/真机/音频焦点/surface recovery/PGS/VobSub 位图字幕未验收 |

## W3 M2

| 任务 | 状态 | 依赖 | 备注 |
|---|---|---|---|
| M2 文档状态更新 | done | M1C | ROADMAP v1.6、M1Cv2 复核/残余 P1、DeviceLab/设备审计已回填；密码已脱敏 |
| M2-F8 网络来源 | done | M1C | PASS_WITH_NOTES；PROPFIND/中文目录/401/TTL/安全项通过；自动 SSDP/真实 NAS/DLNA/soak D 未验收 |
| M1C-F12 编解码能力探测 | done | M1C | PASS_WITH_NOTES；10-bit/4K60/AV1/IsSecure 修复；模拟器软解/HDR unknown；真机 D |
| M1C 全功能集成 v2 | done | F1-F12 | E 级 PASS_WITH_NOTES；M1Cv2 文案/P1 修复独立复核通过；残余 P1：播放器子面板英文 locale、network 动态文案、测试片源入口、30ms 复位、容器回退顺序；D/C 未签收 |
| M1Cv2 文案事实修复 | done | M1Cv2 | 独立复核 PASS_WITH_NOTES；base/en settings/about/More 同事实；旧 key 删除；signed HAP `433fdb8f…`（产物被并行 clean 删除，日志/6 图保留）；More 根 sheet 已本地化 |
| M1C 文档状态 v2 | done | F8-F12 | ROADMAP v1.6/§7、EXECUTION_STATE、F11/F12 证据旧表述已更新；M1Cv2 §7.18/§7.19/§11/§11.2 已记录复核与残余 P1；证据密码已脱敏 |
| M1Cv2 可见 P1 修复 | done | M1Cv2 | 独立复核 PASS_WITH_NOTES；404/章节首屏/More 英文/network 布局/设置字幕行/容器 MP4/foldable 双字幕 10 图通过；HAP `5cf94be3…`、源码 `20d2b116…`；残余 P1 见证据 §11 |
| DeviceLab 2in1/横屏 | done | M1C | PASS_WITH_NOTES；2in1 10021、phone 10020 截图通过；最大化/拖拽/分屏 D |
| 设备身份审计 | done | DeviceLab | 10020 phone/10021 2in1/10055 tablet/10057 foldable/5559 phone；历史 foldable 窗口内可信；固定端口/UDID 预检 |
| M1C-F10a 播放进阶 | done | M1C | PASS_WITH_NOTES；A-B/MP4 chpl 3章实测；MKV/帧步进/脱敏 P1；交付前移除 chapter_demo 测试片（HAP 10.5MB） |
| M1C-F11 系统入口/隐私 | done | M1C | PASS_WITH_NOTES；第25组 BLOCK 解除；显式 OpenWith/深链/分享面板/隐私过滤 E；系统隐式 OpenWith/分享目标/最终锁页 UI/通知锁屏 D 未验收；证据文档旧表述已清理 |
| M2.2a L-16/V-08 海报墙/动效 | done | M1Cv2 | E 级 PASS_WITH_NOTES（独立复核无阻塞）：三视图持久化、2:3 海报墙/断点/占位/LazyForEach、首屏动效/reduceMotion、选择/收藏/空态/私密过滤；11 图 + HAP `2b901dda…`；四机最终安装补证 `final-install.log`；残余 P1：phone 横屏短视口、缺失角标未设备实测、foldable 半折无独立 hinge、2in1 多窗口、reduceMotion 帧级、读屏 D；见证据 §7/§11 |
| M2.2b L-17 本地 NFO/封面 | done | M2.2a | E 级 PASS_WITH_NOTES（独立复核最终无 P0/P1 阻塞）：NFO ≤2MB/XXE 双扫描/supportDoctype:false/深度节点限制、CN/EN/JP/UTF-16/BOM/嵌套评分/字段优先级、v3 落库、uniqueid；PhotoViewPicker + 文件回退封面、先落库再删旧、`.part` 清理、删除目录边界；选中栏两行（1/2 选中均无溢出）且 7/5 个操作首屏可见；列表 plot/长标题省略；重启保持；16 图，signed HAP `333f992c…`，三机安装。残余 P1：PhotoViewPicker 真实选中未设备实测、100 条批量未实现/未测。详见 `docs/evidence/M2-nfo.md` §7/§11 |
| M2.2b L-17 TMDB 匹配、封面预览与批量确认 | partial | M2.2b 本地 NFO | 19 个主机用例与独立复核通过，组合 HAP 构建和模拟器安装完成。真实账号及在线 UI 待验证。[L-17 TMDB 验证](evidence/M2-tmdb.md) |
| M2.2c L-19 下载/离线 | done（E PASS_WITH_NOTES） | M2.2b | v14 5c4ca6cc（signed 8,421,209 B；源码 38904bb5），18:41:39 安装后重拍 14 图：2 运行+1 排队/暂停 3%→继续 1%/404→Retry/校验/删除 6→5/4→3/4→3/重启/离线。代码级 RACES_CLOSED；完整复核 PASS_WITH_NOTES，无 P0/P1；残余 P2 staging/有界过滤。断点续传与后台/1GB/切网 D 未验收。2026-11-22 当前包的设备验证仍待确认默认网络为非计费 Wi-Fi。[2026-11-22 集成记录](evidence/M2-integrated-audit-20261122.md) 详见 `M2-download.md`/`M2-download-review.md` §13 |
| M2.2 S-13 TTML | done（E 子范围 PASS_WITH_NOTES） | M2.2b | HAP 76ecfb14（unsigned 36423eb6；源码 602d1d01），5555 安装。文本子集 `<p begin/end/dur>`/`<br/>`/实体；样式简化提示；线性扫描/4 行/严格时间；DTD/ENTITY 拒绝；demo 3 cues/1.7s 显示/恶意样本 toast；日志去敏。独立复核 4 轮（FAIL→FAIL→FAIL→PASS_WITH_NOTES），无 P0/P1。**完整 XML/CDATA/嵌套 p/嗅探边界/30fps/样式区域未实现** |
| M2.2 L-10 收藏/合集 | done（E 子范围 PASS_WITH_NOTES） | M2.2b | 最终 HAP 04eef32d（unsigned 095f35fd；源码 231dbfcb），5555 安装。收藏导出 M3U8/PLS；合集多归属/创建/重命名/删除/加入/移出/上下移/导出；library.json v4 事务写/回滚、.bak 恢复（tmp 不参与）、恢复互斥；隐私过滤/普通空态。设备实测创建/重命名/删除/加入/移出/排序/导出/重启/null 主文件回退/缩略图重生成。独立复核 8 轮（FAIL×7→PASS_WITH_NOTES），无 P0/P1；P2 后台元数据提交绕过恢复互斥。**不做合集导入/独立标签、备份不含合集、1000/10k/真实掉电注入未验收**。详见 `M2-collections.md` |
| M2.2 P-15 书签 | partial（TC-P15-001 E PASS） | M2.2b | 普通包 `b28ab668` 冷启后在同一条目续播至 34,067 ms，再按书签跳至 11,933 ms。152 字节导出经设备解析，确认删除后列表为空且导出禁用。大库、故障注入与真机待验。[P-15 正式复验](evidence/M2-bookmarks.md#6-2026-11-23-tc-p15-001-主包正式复验) |
| M2.2 L-06 缩略图 | partial（E 子范围 PASS_WITH_NOTES） | M2.2b | 7a8a3f6d 通过 API 26 模拟器系统 Picker 导入、视频列表与海报、重生成、滚动返回及 MP3 内嵌封面。宿主 18、13、5 项通过，ENOSPC P1 复审闭环。真机性能及 HDR 待验。[L-06 验证](evidence/M2-thumbnail.md) |
| M2.2 P-12 跳过片头/片尾 | partial（TC-P12-001 E PASS） | M2.2b | `b28ab668` 验证本地片头、片尾撤销与冷启保留标记。顺序列表撤销后保留 A，另一轮等待后只打开一次 B 并取得首帧。单片默认停止策略的片尾撤销及真机待验。[P-12 正式复验](evidence/M2-skip.md#2026-11-23-tc-p12-001-主包正式复验) · [历史截图与安装归属](evidence/M2-skip.md#3-历史设备截图与安装归属) |
| P-12 / G-07 早期主包取样 | blocked（样本打开受阻） | P-12 / G-07 | API 26 复验停在文件选择或示例入口。该轮止于取样。后续 G-07 结果见触摸锁条目。[P-12 与 G-07 取样记录](evidence/M2-skip.md#2026-11-23-p-12-与-g-07-取样受阻) |
| P-12 下载入口取样 | blocked（等候非计费 Wi-Fi） | 本地测试样本 | 35b933ed 接受任务，随后暂停于 0 B，校验、入库与播放器取样待验。[P-12 下载取样](evidence/M2-skip.md#p-12-下载入口取样受阻) |
| M2.2 P-13 拖动预览/缩略图 seek | partial（本地拖动预览 E 通过） | M2.2b | unsigned HAP b601241d（源码 b3c613d2），无签名凭据未安装。本地库文件 AVImageGenerator 独立 fd、150ms 防抖、单请求合并、latest target/token、1000ms 桶 LRU 12、页面接收确认/最近两帧保护、关闭延迟 1s 释放；预览卡/时间/HUD 清理；网络/rawfile 无预览。独立静态复核 3 轮无 P0/P1；P2 日志旁路已修（showToast 不记录文本、字幕错误只回 code）。2026-11-22 使用 17:05 签名包，模拟器验证本地片拖动期间显示缩略图及松手完成定位。内存、掉帧、连续拖动等 D 验收待补。[G-20、P-13、P-14 复验](evidence/G20-player-regression-20261122.md) 详见 `M2-dragpreview.md`/`M2-dragpreview-review.md`、`artifacts/p13-SHA256SUMS.txt` |
| M2.2 P-14 截图/截帧 | partial（文件截图 E 通过） | M2.2b | unsigned HAP a1948368（源码 03a49f42），无签名凭据未安装。XComponent Surface 截帧（不含 OSD/字幕）、cache PNG、DocumentViewPicker 保存、取消/未就绪/失败提示、中英文资源；无新增权限；日志仅 code。独立静态复核 2 轮无 P0/P1；P2 失败目标空/部分文件残留（URI unlink 不适用）、隐藏/picker 生命周期边界。2026-11-22 使用 17:05 签名包，模拟器通过系统选择器保存合成片 PNG。相册、DRM/secure/HDR、OSD、隐私锁、旋转、黑帧及连续截图待验。[G-20、P-13、P-14 复验](evidence/G20-player-regression-20261122.md) 详见 `M2-screenshot.md`/`M2-screenshot-review.md`、`artifacts/p14-SHA256SUMS.txt` |
| M2 安全 X-13/X-14 | partial（E 子范围 PASS_WITH_NOTES；整项 OPEN） | M2.2b | HAP 53237b9d（unsigned 53c8891b；源码 7aaa9a46），三机安装。Wi-Fi/备份/播放列表/隐私锁/日志/权限 STRIDE 与 SEC 用例；修复隐私锁后台宽限绕过、prefs fail-open、verifierMissing 重算、verifyPin/setPin 派生中断。独立复核 4 轮（FAIL→FAIL→FAIL→PASS_WITH_NOTES），无 P0/P1。**代理/DLNA/投屏/凭据/供应链未复核；D 用例与门禁 OPEN** |
| M2.2c L-13 M3U/PLS 导入导出 | done（E 子范围 PASS_WITH_NOTES） | M2.2b | HAP 2602b1c7（unsigned aed87865；源码 6191dd12），三机安装。UTF-8/GBK/PLS/标题含 [playlist]/10,001 拒绝/导出回读通过；仅按 basename 关联现有库；路径穿越/网络/远端 file URI 拒绝；批量 Set 加入与计数。独立复核 4 轮（FAIL→FAIL→FAIL→PASS_WITH_NOTES），无 P0/P1；P2：手工 10k 详情 ForEach、PLS 排序。2026-11-22，60d3313a 通过 API 26 模拟器 E 子范围验证，涵盖系统选择 M3U、清空选项禁用导入、勾选确认、列表详情，以及预览页取消不创建列表。04bc71f6 补验 FILE 逐项授权与复制、默认未选、保持 M3U 顺序、两条播放。37fabcbb 补验纳秒校验构建。375c1f44 通过公开 HTTPS 导入、重启、同意后播放及便携备份过滤。f303a4c9 通过本地 GBK PLS 的逐项 FILE 授权、按编号保存和首项播放，以及 BOM M3U8 的库内匹配、清空禁用、重新勾选和首项播放。同包复验顶部 FILE 两次选择后的自动相对路径关联和首项播放。万项边界与排序通过宿主检查。FOLDER 授权、单次多 URI、当前包危险路径、万项设备预览、真机性能、远程子请求、小屏、键盘和预览外侧取消待验。[相对路径与万项复验](evidence/M2-playlist.md#l-13-相对路径与万项规模复验) · [当前包 PLS 与 BOM M3U8](evidence/M2-playlist.md#2026-11-24-l-13-本地-pls-与-bom-m3u8-复验) · [L-13 HTTPS 验证](evidence/M2-playlist.md) · [此前集成记录](evidence/M2-integrated-audit-20261122.md) |
| M2.2c L-18 Wi-Fi 传输 | partial（E 实现完成，D 未验收） | M2.2b | 最终 HAP 3ca41678（unsigned a025b000；源码 414a8c4d），三机安装。仅绑定私有 IPv4、token/配对码/二维码、.part 收件箱、限速/并发/超时、关开关/离页/TTL/换网停服；实测 10.0.2.15 绑定、关闭/离页端口消失、重启 token/端口变化。独立复核 4 轮（FAIL→FAIL→FAIL→PASS_WITH_NOTES），无 P0/P1；P2 见文档。**PC 浏览器 GET/上传/重放/穿越/状态码/吞吐 D 未验收** |
| M2.2c L-20 备份/恢复 | done（E PASS_WITH_NOTES） | M2.2b | 最终 HAP b9db68ba（unsigned 71d9731e；源码 d49a6cb1），三机安装。导出 2/1、播放列表条目恢复、覆盖+设置、损坏/高版本/空/10,001 条/2,001 列表/51MB 拒绝实测；重复/保留 id 映射样本通过；隐私过滤与 pre-restore 快照。独立复核 3 轮（FAIL→FAIL→PASS_WITH_NOTES），无 P0/P1；残余 P2 + 回滚设备故障注入缺口。详见 `M2-backup.md`/`M2-backup-review.md` |
| L-20 空库恢复与回滚复验 | partial（隔离包设备路径与宿主回放） | L-20 | `0791a6d6` 空库覆盖匹配 0 项、跳过 2 项，重新授权后匹配 2 项，冷启保留收藏、列表、设置与续播。B28 宿主 3 项回放及取消通过，设备故障注入待验。[空库恢复与宿主回放](evidence/M2-backup.md#8-2026-11-23-空库恢复与宿主回滚复验) |
| M2 集成复核与模拟器验证 | done（PASS_WITH_NOTES） | W3 已有实现 | 四组独立复核及跨模块复核无新增 P0/P1，14:51 签名包在 API 26 模拟器覆盖安装后通过设置页联网状态及网络深链复测。14:26 构建保留首启和外部文件播放证据。[2026-11-22 集成记录](evidence/M2-integrated-audit-20261122.md) |
| N-07 鉴权 WebDAV 可定位播放 | partial（E 子范围通过） | F8 | API 26 模拟器通过原生 URL、Basic 206、已缓冲定位与 416 后一次代理回退。5fd4ea98 另通过合成片未缓冲定位和播放继续。其他来源及真实 NAS 的 D 能力待验。[N-07 验证](evidence/N07-webdav-seekable-20261122.md) |
| N-04 HTTP-FLV | partial（主包 HTTPS E 子范围通过） | F8 | 64befa55 验证正常表单的 HTTPS 首帧、直播控件、EOF、X-07 明文拒绝和本地 FD 回归。断流及 404 见独立探针，真机 D 待验。[N-04 HTTP-FLV 验证](evidence/N04-http-flv-20261123.md#主包-https-直播入口) |
| G-T1 有限 FLV 加载探针 | partial（有限内置、受信 HTTPS 与分批供给） | N-04 / N-07 | 内置与受信 HTTPS 的完整样本已验首帧及 EOF。9817bfed 的已知长度在最后一批后出首帧，省略长度在第二批前已完成。持久流、网络与分片校验待验，G-T1/G-E1 OPEN。[G-T1 分批供给复验](evidence/N04-http-flv-20261123.md#g-t1-分批供给有限-flv-探针) |
| G-T1 本地 HLS 与 DASH 资源探针 | partial（独立内置样本） | N-04 / G-T1 | `c50df494` 验证 HLS 与 DASH 完整供给和首帧。API 26 的 `07eb3c20` 补验动态 HLS 改写、完整供给、首帧与自然完成，并在停止时撤销待处理的本地读取。 `045fbc3a` 补验本地取得主、子清单后的 SDK 播放，以及停止时撤销尚未返回的本地子清单。`b9e9fe08` 验证本地延迟片段完整供给和播放，以及等待首段时停止、释放和弃置迟到回调。`48cff27e` 另验本地 HLS 点播自然完成、定位、等待首段时停止和换源、两次并发释放。`b40c0fea` 验证静态 DASH 改写 MPD 后六项包内资源完整交付与自然完成，以及等待首段时停止。`f879540e` 经定向 Want 验证取消、显式包内 HLS 点播和普通打开的离线错误回退。隐式系统关联、完整远程清单、远程分片与密钥校验、重定向及生产接入仍待验。[本地资源探针](evidence/N04-http-flv-20261123.md#g-t1-本地-hls-与-dash-资源探针) · [动态 HLS 复验](evidence/N04-http-flv-20261123.md#g-t1-动态-hls-与读取期间停止复验) · [本地主子清单复验](evidence/N04-http-flv-20261123.md#g-t1-本地主子清单获取与取消探针) · [本地延迟片段复验](evidence/N04-http-flv-20261123.md#g-t1-本地延迟片段与停止复验) · [点播 v2 设备复验](evidence/N04-http-flv-20261123.md#g-t1-hls-点播接入-v2-设备复验) · [静态 DASH 重写与停止](evidence/N04-http-flv-20261123.md#g-t1-静态-dash-重写与停止复验) · [HLS 外部打开选择](evidence/N04-http-flv-20261123.md#g-t1-hls-外部打开选择复验) |
| G-T1 HTTPS HLS 读取与播放探针 | partial（独立远程片段） | N-04 / G-T1 | `2819c4e2` 验证独立读取，`33869918` 验证同轮单次 GET、应用生成清单、SDK 两项资源完整接收、首帧与自然完成。`7ed311e4` 补验真实 Apple 清单和首段读取及 SDK 两项供给，SDK 本轮只记录 initialized，后续段被拒绝。`ee93c3f3` 同包一轮按需读取 Apple 前三段并实际起播与停止，另一次根清单校验后报 `apple-plan -1`。`902a1383` 补验真实第三段请求等待期间点击 Stop 后，SDK destroy 返回、同请求 Promise 迟到拒绝及零字节关闭。`4865306b` 的定向外部打开在取消轮无请求，确认预览后经四次受信 HTTPS GET 播放前三段至自然完成，返回后 SDK 释放。关闭受检 HLS 的 `d005e6ae` 复验通过普通回环弹窗和取消，以及本地 FILE 样片 FD 首帧与返回释放。匹配该包的 19 个变更文件已合入主树，宿主 4/4，G-T1 OPEN。完整清单播放、请求预算、重定向与生产路径待验。[HTTPS 首段读取](evidence/N04-http-flv-20261123.md#g-t1-https-首段读取探针) · [HTTPS 单段组合播放](evidence/N04-http-flv-20261123.md#g-t1-https-单段组合播放探针) · [Apple 清单与首段读取](evidence/N04-http-flv-20261123.md#g-t1-apple-清单与首段读取探针) · [Apple HLS 按需读取与失败记录](evidence/N04-http-flv-20261123.md#g-t1-apple-hls-三段按需读取与规划失败) · [在途请求的 SDK 停止回执](evidence/N04-http-flv-20261123.md#g-t1-apple-hls-在途请求停止复验) · [Apple HLS 前三段外部打开](evidence/N04-http-flv-20261123.md#g-t1-外部打开-apple-hls-前三段) · [初次回环记录](evidence/N04-http-flv-20261123.md#g-t1-主包回环打开复验) · [主包本地与回环复验](evidence/N04-http-flv-20261123.md#g-t1-主包本地播放与回环取消复验) |
| X-07 TLS 与明文策略 | partial（首个 HTTPS 来源模拟器 E 通过） | N-04 / N-18 | 7806e4aa 正常 FLV 表单拒绝自签来源，应用 HTTP 和原生提交均为 0。受信来源与仅本地 FD 有首帧。SDK 后续证书处理、重定向、播放子请求和真机待验，G-E1/G-T1 OPEN。[X-07 首个 HTTPS 来源复验](evidence/N04-http-flv-20261123.md#x-07-首个-https-来源复验) |
| N-18 网络诊断 | partial（详情、HTTPS 与 JSON 保存 E 通过） | F8 | 954ac179 验证按需详情，c91541b3 验证诊断与保存取消，4be38724 验证 JSON 写入和脱敏字段。吞吐、异常连接和完整中英文流程待验。[N-18 网络诊断](evidence/N18-network-diagnostics-20261123.md) |
| X-02 联网同意 | partial（设置与冷启 E 子范围通过） | X-01 | a47dd483 验证同意、撤回和新进程仅本地，升级重确认待验。[X-02 设置与冷启](evidence/M2-integrated-audit-20261122.md#2026-11-23-x-02-设置同意与冷启) |
| X-04 播放列表锁事务 | partial（已合入兼容版本，歌单锁默认关闭） | F4 / F11 | 未迁移资料继续使用 JSON。已迁移资料按标记读取 RDB，普通歌单可继续编辑，受保护歌单保持隐藏。同一模拟器测试包已通过保留安装、冷启动及重新启用复验。真机和正式启用待验。 [歌单迁移兼容复验](evidence/X04-playlist-lock-transaction-20261125.md#歌单迁移兼容复验) |
| X-05 WebDAV 密码管理 | partial（已合入，模拟器 E 局部） | X-02 / F8 | `a202126e` 验证跨进程取回已保存密码及 401 后当次临时重输。`ed3cd4a8` 验证单项清除保留服务器配置，同进程与冷启均提示重输，临时重填后恢复浏览。批量清除通过宿主回归，设备批量、卸载和真机 D 待验。[WebDAV 密码复验](evidence/X05-webdav-password-20261125.md) |
| L-02 选择器错误与取消 | partial（宿主与 FILE 取消） | F4 | 35b933ed 普通 FILE 取消后库仍 4 项，无导入错误。宿主通过 201 错误等六项，设备 Audio/Photo 与权限拒绝待验。[L-02 选择器复验](evidence/F4F5-library.md#2026-11-23-l-02-选择器错误与取消) |
| L-15 大库索引与导出 | partial（主包最近添加 E 与独立 ArkData） | L-07 / L-13 | c2957574 逐项导入 56 条，核对 50、51、60 与逆序滚动，实际播放第 53 项及私密恢复。保留 a47dd483 导出和独立 v4 分页证据。索引命中、完整队列面板与真机万项性能待验。[L-15 最近添加复验](evidence/F4F5-library.md#l-15-最近添加索引主包复验) |
| T-08 播放诊断导出 | partial（详细 ZIP 与预览 E 通过） | F7 | a6c3f2b3 保存 741 字节详细报告并通过解压与 CRC，4be38724 验证同一行基础与详细说明更新。真机日志与分享待验。[T-08 播放诊断导出](evidence/T08-playback-diagnostics-20261123.md) |
| K-10 播放错误与恢复 | partial（本地准备失败 E 子范围通过） | F1 / T-08 | bdf6cd3a 通过正常文件入口验证 `5400106`、错误卡、诊断、保存取消和返回。S3 `401` 恢复为宿主记录，真实断网、服务退出与证书问题待验。[K-10 主包复验](evidence/F1-engine-a.md#2026-11-23-k-10-本地准备失败与诊断) |
| G-20 快捷键 | partial（模拟器 E 子范围通过） | F2 | More 面板焦点与按键、关闭后恢复、左右 ±5 秒与 Shift ±30 秒通过。2in1、读屏与外设 D 待验。[G-20、P-13、P-14 复验](evidence/G20-player-regression-20261122.md) |
| G-24 PlayerView 过渡 | partial（旧全屏 E） | PlayerPage | `e14761e5` 通过原全屏首帧、首次返回关面板、再次返回退场与 SDK 释放，已回退 `5d420a67`。迷你与全屏的共用 Surface 待验。[旧全屏回归](evidence/G24-legacy-player-view-20261125.md) |
| G-24 mini/full V6 | partial（已合入，模拟器 E 局部） | PlayerView | `b73445bf` 经普通媒体库打开样片，准备前绑定 Surface，迷你和全屏共用窗口及 XComponent，三次暂停进度均为 10,835 ms。恢复推进，关闭依次释放 SDK、控制器和 FD。`b0331a93` 的其余试次分别记录 1080p30 音频采样和 320 × 180 样片双向旋转。V6 高分辨率、逐帧黑帧和真机形态待验。[V6 普通媒体库复验](evidence/G24-mini-full-20261125.md#v6-普通媒体库复验) · [1080p30 音频采样](evidence/G24-mini-full-20261125.md#1080p30-播放与音频采样) · [暂停双向旋转](evidence/G24-mini-full-20261125.md#暂停样片双向旋转) |
| A-13 / C-01 控制中心媒体卡 | partial（模拟器 E 局部） | F6 / G-24 | `b73445bf` 在 API 26 用活动媒体卡恢复同一段已暂停播放，连续音频任务重启。关闭迷你后会话停用，当次控制中心无样片标题或播放控件，返回未自动打开新源。关闭后的通知恢复和真机 D 待验。[活动媒体卡复验](evidence/F6-session-background.md#12-控制中心活动媒体卡复验) |
| V-06 独立设置页转场 | partial（已合入，模拟器 E 局部） | G-21 / X-05 | `58824843` 验证独立设置到解码能力的标题及系统返回，返回后可见控件位置保持。“我的”入口、开启减少动效的往返和播放诊断概览回归通过。实际帧时序、替换、交互式返回和真机 D 待验。[独立设置与解码能力复验](evidence/V06-settings-capability-20261125.md) |
| V-07 迷你与全屏转场 | partial（已合入，模拟器 E 局部） | G-24 | `53e5bad5` 的同窗口、XComponent 和 lease 完成三次切换。两次收起用时 284、288 ms，分别高于 280 ms 监控目标 4、8 ms。暂停后展开用时 300 ms，低于 320 ms 监控目标。三次均在 350 ms 护栏内自然完成。转场中间合成画面、连续黑帧和真机 D 待验。[V5 迷你与全屏复验](evidence/V07-mini-full-motion-20261126.md#v5-迷你与全屏复验) |
| C-04 系统视频投屏选择器 | partial（独立模拟器回调） | G-24 | 签名包 `d36c1ae5` 在断网模拟器收到出现、系统返回后消失及会话回收回调。面板界面识别、接收端和真机 D 待验。 [C-04 复验](evidence/C04-video-cast-picker-20261126.md) |
| C-06 投屏失败回滚候选 | partial（隔离宿主与 SDK 构建） | G-24 | V07 基线上通过 100 项回归，AVSession 适配器另通过 5 项宿主测试。未签名构建 `ada1e33c` 和 `37752b4d` 核对了目标连接、本机暂停、同条目播放事件和回滚条件。普通投屏入口、接收端和真机待验。 [C-06 构建证据](evidence/artifacts/c06-cast-recovery-v07-ada1e33c/verification.json) |
| G-07 触摸锁 | partial（TC-G07-001 E PASS） | F2 | 35b933ed 在 API 26 普通播放页通过底栏锁定、单击双击滑动拦截与触摸解锁。真机误触及单手解锁待验。[G-07 触摸锁复验](evidence/F2-player-ui.md#2026-11-23-g-07-普通播放页触摸锁) |
| G-19 播放触觉与音效 | partial（E 子范围通过） | F2 | 0cd691a5 验证触觉关闭后的传输操作，e9ff9cf0 复验音效设置、L 锁定和点按解锁，SDK 回报音效播完。G-T9 签名包与模拟器装机权限对账 CLOSED。触控锁入口见后续 G-07，真机 D 待验。[G-T9 权限对账](evidence/G19-haptics-20261122.md#2026-11-23-g-t9-vibrate-权限对账) · [G-19 播放反馈](evidence/G19-haptics-20261122.md) |
| P-11 播放结束行为 | partial（本地前台 E 子范围通过） | L-12 | 4565f332 验证询问取消，4de089af 验证优先级，a47dd483 验证单集循环。bdf6cd3a 验证询问到期接续、尾项停止与列表循环回首。其他来源、后台完成和真机 D 待验。[P-11 询问到期与列表循环](evidence/M2-playlist.md#p-11-询问到期与列表循环主包复验) |
| P-02 本地滑尺定位 | partial（普通签名包点击与拖动 E 通过） | F2 / T-14 | 4fe3fbfa 通过可见滑尺点击，bdf6cd3a 通过可见滑块拖动，各一次提交与 SDK 回调。长 GOP、网络定位、T-14 首次呈现与真机 D 待验。[P-02 普通签名包滑尺拖动](evidence/F2-player-ui.md#p-02-普通签名包滑尺拖动) |
| L-12 / G-16 本地播放队列与面板 | partial（模拟器 E 子范围通过） | L-11 | 3a8fd007 验证当前项删除接续、筛选拖动、冷启手动恢复和清空。eca86403 的随机一轮证据保留。批量操作、万项负载及自动跨轮待设备验证。[L-12 队列编辑与恢复](evidence/M2-playlist.md#l-12-队列编辑与冷启恢复) 2026-11-26，`1258bb59` 在 API 26 模拟器验证从已保存列表开始播放、冷启后显示保留队列及用户点按后收到首帧。队列保留兼容改动已合入。[冷启恢复保留队列](evidence/X04-playlist-lock-transaction-20261125.md#从媒体库冷启恢复保留队列) |
| K-38 libsmb2 7.0.0 | partial（双 ABI 验证通过） | S1 | Pin、16 KiB 对齐和 ABI 链接验证通过。生产 HAP、G-E2/G-E4 待验。[K-38 ABI 验证](evidence/K38-libsmb2-20261122.md) |
| G-E4 / K-37 / K-40 重链接 | partial（主机和模拟器技术证据） | S1 | arm64 主机完成重链接与验签，x86_64 独立调试包重装加载替换库。发行材料、arm64 真机与法务待验，G-E4 OPEN。[重链接与运行验证](evidence/GE4-HAP-relink-20261123.md) |
| K-39 Release 原生库 | partial（双 ABI 主机检查） | K-40 | 未签名 Release 9068aabf 两种 ABI 各 6 库通过 SONAME、全部 LOAD 16 KiB 对齐和 RUNPATH 检查。后续未签名 Release 31b68a46 的 12 个原生库逐字节一致。设备页大小、循环加载、冷启动和性能待验。[原生主机核验](evidence/artifacts/k39-release-9068aabf/verification.json) · [当前包对账](evidence/artifacts/k39-v02-release-31b68a46/verification.json) |
| K-40 Release 包隔离 | partial（主机构建及行为检查通过） | K-40 | 主工程 2,040 项同源输入，Release 保留 9 个页面和生产确认音，测试路由移除且 F6 入口受门禁控制。发行签名、安全审查与真机装机待验。[Debug 与 Release 包隔离](evidence/E0.4-build-install-launch.md#2026-11-23-debug-与-release-包隔离) |
| X-11 调试包原生 SBOM | partial（双 ABI 本地复核） | K-40 | `b28ab668` 的实际 HAP 各含 6 项原生文件，分别生成并校验 CycloneDX 清单。发行扫描、NOTICE、arm64 真机与 CI 待验。[调试包清单](native/SBOM-draft.md#6-b28ab668-签名调试包清单) |
| N-09 SMB 文件传输 | partial（独立目标主机与双 ABI 通过） | K-38 | 两轮独立复审含密码擦除、deferred、共享类型及增量 CMake。正式 HAP 接入、真实 NAS 与 G-E2/G-E4 待验。[N-09 验证](evidence/N09-SMB-transport-20261122.md) |
| K-15 / S-04 原生容器与连续视频探针 | partial（API 26 容器 v2 11/11，连续视频 4/4） | S-04 | 六个传统样本打开、读包与零点定位通过。连续视频暂停恢复、1.5 秒定位和 EOS 通过。AAC Sink v5 及 Decode v5 通过对应探针。独立音画 v3 通过 1/1，核对 24 帧、音频尾帧和 EOS。连续音画独立包 `246ac202` 自然轮在首张图像后等待音频样本超时，提交 1 帧、核对 0 帧，实际 Stop 未执行。独立包 `8b87a5a7` 复试的两轮均因采集时钟条件超时，最多确认 1 帧，未取得自然 EOS 或用户 Stop。 独立包 `e4dff197` 在同一进程真实开始两次，最多确认 1 帧（音画偏差 92.667–132.667 ms）。两轮最后的原始样本均在截止前发布，样本时间戳仍早于图像读完，采集超时后均完成清退。独立包 `a358077a` 记录 23 帧的真实音频下界，音频收到两项 EOS，视频排空前停止。独立包 `762a45b8` 在独占端口取得两帧下界，尾部保护条件未满足，视频在输入 EOS 前取消。后置配对、连续音画自然 EOS 和用户 Stop 仍待验。`c83db18b` 验证独立 XComponent 视频的持帧停止、换窗与前后实际末帧。`c70627f3` 的独立连续音频自然播放通过，Stop 确认取消及释放，探针判定仍未通过。`42a8e940` 的自然播放遇到输入查询错误，实际 Stop 唤醒并释放渲染器，应用终态仍为进度超时。`053c1889` 的单轮长等 Stop 复验通过并由 SDK 确认释放。Main 原生模块暂停定位已合入，宿主原测试及 14 项回归和两种 ABI 的静态构建通过。独立包 `8ff2488f` 在 API 26 验证暂停定位只呈现一帧并保持，恢复至 EOS 后正常停止。AAC 诊断包 `e306f20b` 的 A、B 两轮自然播放通过，均未命中首次输出对照窗口。独立包 `b99dc407` 在仅本地模式导入内置样片时失败。`74bcce6e` 复验记录 56,176 字节已写入后在 `commit` 阶段失败。独立包 `82146e72` 修正取消回调的接收对象后，媒体库专用按钮通过导入、Engine B 起播、自然结束后重播和返回退场。调试主包 `5d420a67` 修复内置样片提交，普通入口通过导入、Engine A FD 首帧及返回释放。保留该安装复验 75 秒样片自然结束。同包通过系统文件选择器导入一条本地合成 MP4，Engine A FD 自然结束并在返回后释放。生产 Engine B 路由、连续音画探针完整播放与 D 待验。[S-04 / K-15 探针](evidence/S04-K15-native-probe-20261122.md) · [XComponent 视频复验](evidence/S04-K15-native-probe-20261122.md#xcomponent-画布与换窗探针) · [连续音频有界等待](evidence/S04-K15-native-probe-20261122.md#连续音频有界输出等待复验) · [Stop 判定包设备复验](evidence/S04-K15-native-probe-20261122.md#连续音频-stop-判定包设备复验) · [长等 Stop 复验](evidence/S04-K15-native-probe-20261122.md#连续音频长等-stop-设备复验) · [Main 暂停定位](evidence/S04-K15-native-probe-20261122.md#main-原生模块的暂停定位) · [XComponent 暂停定位实测](evidence/S04-K15-native-probe-20261122.md#xcomponent-暂停定位设备复验) · [AAC 首次输出复验](evidence/S04-K15-native-probe-20261122.md#aac-首次输出-ab-设备复验) · [媒体库内置样片入口](evidence/S04-K15-native-probe-20261122.md#媒体库内置样片入口复验) · [内置样片提交诊断](evidence/S04-K15-native-probe-20261122.md#内置样片导入提交阶段诊断) · [媒体库 Engine B 起播与重播](evidence/S04-K15-native-probe-20261122.md#媒体库-engine-b-起播与重播复验) · [主包内置样片修复](evidence/S04-K15-native-probe-20261122.md#主包内置样片导入修复复验) · [主包样片自然结束](evidence/S04-K15-native-probe-20261122.md#主包内置样片自然结束复验) · [主包系统文件选择器](evidence/S04-K15-native-probe-20261122.md#主包系统文件选择器复验) · [连续音画自然轮采样超时](evidence/S04-K15-native-probe-20261122.md#连续音画自然轮采样超时) · [连续音画补给与时钟复验](evidence/S04-K15-native-probe-20261122.md#连续音画补给与时钟复验)、[连续音画 V4 采样复验](evidence/S04-K15-native-probe-20261122.md#连续音画-v4-采样复验) · [连续音画 V5 设备诊断](evidence/S04-K15-native-probe-20261122.md#连续音画-v5-设备诊断) · [连续音画 V5.1 尾部复验](evidence/S04-K15-native-probe-20261122.md#连续音画-v51-尾部复验) |
| K-16 SMB AVIO 解封装 | partial（可选目标主机与双 ABI 通过） | N-09 | 真实 FFmpeg 9 处理合成 MP4，读包、选流、跳转及截止时间复验通过。设备加载、完整解码与音频、NAS 和吞吐待验。[K-16 验证](evidence/K16-networkdemux-20261122.md) |
| T-09 英文播放器和网络文案 | partial（英文播放器 E 子范围通过） | F2 / F8 | 4bd89438 验证英文播放设置及 A-B 两次循环。5694007b 补验定时、亮屏、媒体信息与片头片尾面板。网络终版宿主 9+8 通过，37fabcbb 补验回环 HTTP 404 英文原因和 Retry，其他中英文网络 UI 及真机审计待验。[T-09 英文播放器](evidence/T09-player-i18n-20261122.md) |
| T-01 繁體中文切换 | partial（切换与持久化 E 通过） | — | f8bd6615 验证设置即时更新、媒体库和文件页冷启、恢复跟随系统。三语各 1,097 项资源，59 项宿主通过。其余界面和真机 D 待验。[T-01 繁體中文切换](evidence/T01-language-switch-20261123.md) |
| T-12 自动分级与预取 | partial（模拟器设置和宿主策略 E 通过） | K-12 / L-06 | a0c8b0a9 验证中档、预取恢复、重回自动与合成片 FD 首帧。14 项宿主验证期限及变更上限，真机热节流和其余降级待验。[T-12 自动分级验证](evidence/T12-adaptive-performance-20261123.md) |
| S-06 内嵌字幕轨 | partial（主包外挂及 MKV 隐藏与重选） | K-08 | 11b70998 普通包确认播放器内隐藏 #3，下一字幕窗口无字，重选后自然播放显示下一条文本。v1 失败与诊断包记录保留。普通包英文、原生取消、MP4 内嵌、HLS/DASH 与真机待验。[S-06 普通包 v2 复验](evidence/F3-subtitles.md#s-06-mkv-隐藏后重选-v2) |
| S-14 libass 字幕渲染 | partial（独立应用 Worker 与画布） | K-37 | 双 ABI 公开符号与独立探针已有证据。API 26 的 `9edea2a3` 复验 SDK PixelMap 原始写入、8 项自检、实际画布与 Stop。发行、生产接入、物理设备 D 和 G-T2 待验。[S-14 应用复验](evidence/F3-subtitles.md#s-14-应用-worker-与-pixelmap-复验) |
| S-12 / G-T3 位图字幕 | partial（普通播放器外挂 PGS 与 VobSub E 子范围） | S1 | `c6a320c4` 显示外挂 PGS，`4ccd5732` 验证 VobSub 配对。`f303a4c9` 复验两种格式的半透明像素、空档、回跳和取消配对后保留原轨。G-T3 外挂解码已关闭。缓存规模、定量性能、内嵌、真机与发行待验。[半透明复验](evidence/F3-subtitles.md#s-12-主包外挂位图半透明复验) |
| S-13 TTML 时间终点 | partial（普通播放器时间窗 E 子范围） | F3 | v2 宿主 11 项通过。`c6a320c4` 的本地视频验证两行 TTML 和显式 5 秒终点前清除。精确终点帧与更多格式边界待验。[S-13 时间窗画面](evidence/M2-ttml.md#s-13-本地-ttml-时间窗画面) |
| T-15 证据检查器 | partial（本地清单及 T-14 原始测量校验） | 测试矩阵 | 19 项 T-14 合成回归通过。普通包 `e13a07e2` 通过 TC-T13-004 模拟器 E，涵盖冷启动、本地 FD 首帧回调和一次用户定位。真机 D 与正式 CI 待补，G-E8/G-T7 OPEN，M1-A BLOCKED。[T-15 核验](evidence/T15-evidence-check-20261122.md) · [TC-T13-004](evidence/T-13/20261124-DEV-01-e13a07e212b8/manifest.json) |
| T-07 能力声明矩阵 | partial（本地检查与简中入口 E） | T-06 / T-15 | 本地矩阵覆盖 119 项 P0、229 个内部范围。3e9b4814 验证简中解码能力入口完整显示及模拟器查询结果。其他语种与实际发布文案待复核。[简中设置入口复验](evidence/F12-codec-capability.md#2026-11-23-解码能力设置入口复验) · [本地声明校验](#t-07-本地声明校验) |
| G-T6 性能预算引用 | partial（本地引用校验通过） | 92 性能预算 | 02、06、07、09、10 的已有引用通过本地检查。代表场景的真机测量、逐项覆盖和正式 CI 待验，G-T6 OPEN。[本地预算引用校验](#g-t6-本地预算引用校验) |
| 其余 M2 批 | pending | M1C/M1-A 门禁 | 按批满足证据门禁后解锁。[证据门禁](GATES.md) |

### T-07 本地声明校验

在工作区根目录运行。

```powershell
python -X utf8 -B scripts/validate_claims.py --repo . --claims docs/claims.json --json
```

合入时本地校验覆盖 119 项 P0、229 个内部待验范围，其中 20 个有条件范围。检查了 4 份字符串资源、131 个 ArkTS 源文件的直接可见字面量，零命中。当前可对外范围为 0。发布前可用 `--public-copy` 增加实际文案文件，运行时拼接与发布平台渲染结果仍需人工复核。[能力声明矩阵](claims.json) · [本地检查器](../scripts/validate_claims.py)

### G-T6 本地预算引用校验

在工作区根目录运行。

```powershell
python -X utf8 -B scripts/validate_performance_refs.py --repo . --research docs/research
```

检查器核对预算编号、明确摘录的数值和比较符。本轮合入 02 格式与 10 应用外壳的预算链接，现核对 82 项权威预算、29 处引用和 16 个明确摘录的数值。原有 9 项校验通过，新增两处无效预算编号的检验均按预期拒绝。[权威预算](research/92-performance.md#33-全场景预算总表目标--护栏--失败) · [格式与编解码](research/02-formats-codecs.md) · [应用外壳](research/10-app-shell-adaptive.md) · [合入收据](evidence/artifacts/gt6-format-shell-references-v2-integration.json)

热启动恢复按 `PB-START-03` 的端点测量，以 `SHOWN` 标记恢复，并用相机确认首帧实际上屏。代表场景的真机测量仍需 D 证据，逐项覆盖和正式 CI 待验。[本地检查器](../scripts/validate_performance_refs.py)

### G-T10 本地代理常量校验

```powershell
python -X utf8 -B scripts/validate_proxy_constants.py --repo .
python -X utf8 -B scripts/validate_proxy_constants.py --repo . --require-cast-runtime
```

常规检查返回 `0`。脚本核对 09、11、93 的投屏规约、架构文档中的有效期比较方向与硬上限、生产 Wi-Fi 传输的到期赋值及停服定时器。投屏代理 CPU 预算统一引用 92 的 `PB-CAST-03`。[检查器](../scripts/validate_proxy_constants.py) · [权威预算](research/92-performance.md#33-全场景预算总表目标--护栏--失败)

2026-11-24，主树按 18 项审查封存清单 `d2603ff1` 合入三路径补丁 `eaed00ef`，16 项离线检查通过。独立复核覆盖两处把旧值留在注释里的 Wi-Fi 引用和一处反向的架构比较符，三个错误在合入版均返回 `1`。[合入收据](evidence/artifacts/gt10-proxy-constant-check-v2-integration.json)

WebDAV 的本地读代理和 L-18 Wi-Fi 传输各走独立路径。C-05、C-12、X-08 的投屏代理运行时常量待对账，严格检查当前返回 `2`。正式 CI 接入待完成，G-T10 保持 OPEN。[门禁](GATES.md#2-证据-p1对应里程碑前关闭)

## W4 M3

pending。
