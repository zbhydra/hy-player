# X-13 / X-14 安全威胁模型与安全测试 E 级证据

> 日期：2026-11-16
> 结论：**E 子范围 PASS_WITH_NOTES（Wi-Fi/备份/播放列表/隐私锁/日志/权限）**。本轮只复核上述已实现攻击面；**代理、DLNA、投屏、网络凭据存储未在本轮逐项复核**。**D 级渗透/LAN 客户端/供应链未验收**；G-E1/E2/E5 等门禁仍 OPEN，本报告不关闭任何门禁，不得宣称“已安全”。X-13/X-14 整项仍为 OPEN。
> 代码指纹：signed HAP `53237b9d32db0adbe1c7abf8bb715b33ce942e2300a7f7a70ed53970b2c19756`；unsigned `53c8891b5b66789edbc441577b8de7442ccbc57be74fe33e3c994d6b0d3327df`；源码 `7aaa9a4604aba7d6d4c5ddd907321a8904b7f58a3729a56923d50508af13a649`（10020/10057/5555 安装，`artifacts/x13-install.log`）。
> 关联研究：[93-security-threat-model.md](../research/93-security-threat-model.md)（STRIDE/INV-01..22 基线）；本文件只记录本项目当前实现的映射与 E 证据。
> 未复核面：代理（X-08/C-12）、DLNA/SSDP/XXE（X-09/N-10）、投屏接收端（C-05/C-12）、Asset Store 凭据（X-05）与供应链（X-11/K-37/K-38）沿用既有研究文档，本轮不做实现对照。

## 1. 范围与资产

| 资产 | 当前实现位置 | 主要威胁 |
|---|---|---|
| Wi-Fi 传输 token/收件箱 | `WifiTransferService` | 同网段未授权上传、token 重放、路径穿越、DoS |
| 备份文件（.hyplayer-backup） | `BackupService` | 路径/凭据泄漏、私密条目导出、恶意/超大 JSON |
| 播放列表文件（M3U/PLS） | `PlaylistFileService` | 路径穿越/任意文件读取、SSRF、导出泄漏 |
| 私密条目/应用锁 | `PrivateMediaService`/`PrivacyLockService` | 列表/搜索/历史/备份/日志泄漏 |
| 日志/诊断 | hilog 调用点 | 标题、路径、URI、token、凭据 |
| 权限/安装包 | `module.json5`/HAP | 过度权限、调试签名误用 |

## 2. 已实现控制（按攻击面）

### 2.1 Wi-Fi 传输（L-18）

- 仅绑定当前 Wi-Fi/以太网的具体私有 IPv4（10/8、172.16/12、192.168/16），拒绝蜂窝-only/无 LAN IP；不监听 `0.0.0.0`/`::`。
- 128-bit UUID token + 6 位配对码；关闭开关、离开页面、TTL 30 分钟、网络丢失/LAN 地址变化即停服并使 token 失效。
- 每请求私网来源校验；每 IP 10 次/分钟；单并发上传（owner id 锁）；最多 8 连接；请求头 15s、上传空闲 60s 超时。
- 仅 GET `/` 与 POST `/upload`；无列表/下载；重复头、`Expect`/`Transfer-Encoding`/`Range`（含空值）400；`Content-Length` 严格数字 ≤4GB；后缀白名单；含 `/`、`\`、`..` 的名称拒绝；控制/保留字符删除、超长名截断（UTF-8 字节上限 180）；`.part` 写入后 rename；失败/中断清理。
- 页面 CSP `default-src 'none'`、`nosniff`、`no-store`；完成页转义文件名；日志不含 token/配对码/文件名/URL/路径；请求日志只记录私网判定。

### 2.2 备份/恢复（L-20）

- 导出仅白名单字段：settings + 非私密条目便携字段 + 播放列表（仅非私密 id）；不含 sandboxPath/sourceUri/thumb/poster/privateItem/凭据/header/日志。
- schema v1；50MB/10,000 条/2,000 列表/100,000 引用上限；字段类型收敛；重复 id 预保留唯一化；条目/列表上限同时约束导出与恢复。
- 恢复只更新已有库条目（fingerprint 或 fileName+size），不创建任意路径；跳过当前私密项；恢复前强制写 pre-restore 快照，失败中止；应用失败尝试回滚并等待落盘，回滚本身失败仅记日志。
- 损坏/高版本/空/超大/条目超限均拒绝且不部分写入（设备实测）。

### 2.3 播放列表文件（L-13）

- 导入从不打开播放列表内路径；仅按 basename 匹配现有库；`..`、绝对路径、盘符、`file://` 带 authority、任意 `scheme://` 在解码后重新分类/拒绝；malformed `%` 回退 raw 后按段检查，不产生路径读取。
- 2MB/10,000 条上限；UTF-8 严格→GBK strict；标题/文件名去 CR/LF；ambiguous 不静默选错；私密不参与匹配。
- 导出仅 basename + 标题 + 时长，过滤私密；不写沙箱路径/凭据；导出同样受 2MB/10k 上限。

### 2.4 隐私锁与隐私条目

- 应用锁：启动读取失败时 fail-closed（保持锁定门、无 verifier 不可解锁；**prefs 持续不可读时即使 PIN 正确也无法解锁，恢复依赖后续成功初始化/进程重启**）；后台 30s 宽限仅在进入后台前已解锁时生效；冷启动不继承宽限；`verifyPin`/`setPin` 的异步派生在后台/锁定后作废，不会重新授予会话。
- 私密条目：静态复核覆盖媒体库、搜索、历史、继续观看、播放列表、备份六个出口；其中媒体库 3→2 与备份导出 2 条有 E 设备证据（`l20-private-library.jpg`、`l20-exported-private-filtered.hyplayer-backup`），其余出口为代码复核。
- 新增/修改日志点不含标题、路径、URI、token、配对码；ImportService 的 name/message/path 已去敏；Wi-Fi 请求日志仅 method/私网判定。
- 最终 HAP 权限清单（从 `l13d-signed.hap` 的 `module.json` 读取）：INTERNET、GET_NETWORK_INFO、FILE_ACCESS_PERSIST、KEEP_BACKGROUND_RUNNING、PRIVACY_WINDOW；**无 READ_MEDIA/READ_IMAGEVIDEO/READ_AUDIO/GET_WIFI_INFO**。

## 3. STRIDE 摘要（当前实现）

| 威胁 | 场景 | 控制 | 残余 |
|---|---|---|---|
| Spoofing | 同网段伪造客户端/GUI | token+配对码、私网来源、每 IP 限速 | D 未验证真实 LAN |
| Tampering | 上传内容替换/恶意备份 | `.part`+size 校验、schema/上限/回滚、后缀白名单 | D 未验证中断/磁盘满 |
| Repudiation | 无审计 | 仅错误码日志，无用户操作审计 | 个人使用可接受 |
| Information disclosure | 路径/凭据/私密项 | 白名单导出、私密过滤、日志去敏、CSP | D 未做抓包/日志全量扫描 |
| Denial of service | 慢速/并发/超大请求 | 头/上传超时、连接/并发/限速上限、4GB/50MB/10k | D 未做洪泛/长稳 |
| Elevation of privilege | 路径穿越/任意文件读 | 不打开播放列表路径、恢复不建路径、私网绑定 | D 未做渗透 |

## 4. X-14 E 级用例与结果

| ID | 用例 | 输入/方法 | 结果 | 证据 |
|---|---|---|---|---|
| SEC-L18-01 | 仅绑定私有 IPv4 | `/proc/net/tcp` 查监听地址 | PASS：`0F02000A:<port>` = 10.0.2.15，非 `0.0.0.0`/`::` | `M2-wifi.md` §3 |
| SEC-L18-02 | 关闭/离页停服 | 开关关闭、返回设置后查端口 | PASS：LISTEN 计数 1→0 | `M2-wifi.md` §3 |
| SEC-L18-03 | token/端口轮换 | 再次开启对比 URL | PASS：端口 54532→55068、token 变化 | `M2-wifi.md` §3 |
| SEC-L18-04 | 无蜂窝-only 启动 | 代码路径（无 LAN IP 抛 wifi 错误） | E 代码复核；模拟器无法构造蜂窝-only | 代码 |
| SEC-L18-05 | GET/上传/重放/穿越/413/415/429/409/507 | PC/第二客户端 | **D OPEN** | — |
| SEC-BK-01 | 导出不含路径/凭据/私密 | 检查导出 JSON | PASS：无 path/sourceUri/header；私密 `pause` 不在 items | `l20-exported-private-filtered.hyplayer-backup` |
| SEC-BK-02 | 损坏/高版本/空/超限拒绝 | Picker 选择样本 | PASS：4 类 toast，状态不变 | `M2-backup.md` §3.4 |
| SEC-BK-03 | 恢复前快照/失败回滚 | 设备恢复；回滚故障注入 | 快照 PASS（`M2-backup.md` §3.6）；回滚为“尝试回滚”，失败仅记日志，**设备注入 OPEN** | `M2-backup.md` §6 |
| SEC-PL-01 | 播放列表路径穿越 | `../../etc/passwd` | PASS：预览计“危险路径 1”，不读取 | `l13-preview.jpg` |
| SEC-PL-02 | 网络/远端 file URI | `http://`、`file://host/...` | PASS：网络计数/拒绝，不联网 | 代码+预览计数 |
| SEC-PL-03 | 导出不泄漏路径 | 导出 M3U8/PLS | PASS：仅 basename/title/时长 | `l13-exported.*` |
| SEC-PRIV-01 | 私密条目六出口 | 媒体库/搜索/历史/列表/备份 | 媒体库/备份 E 通过（库 3→2、备份 2 条）；其余出口静态复核 | `M2-backup.md` §3.5 |
| SEC-LOG-01 | 日志不含样本文件名/token/IP | `hilog -x` grep 样本 | **证据待补**：样本窗口无命中，但未留存采集文件/构建关联，不构成 PASS | — |
| SEC-PERM-01 | 产物权限清单对账 | 解包最终 HAP `module.json` | PASS：5 项权限、无媒体读/GET_WIFI_INFO（仅清单对账，不证明必要性与运行时行为） | 本文件 §2.4 |
| SEC-SUP-01 | SBOM/CVE/LGPL | 供应链扫描 | **OPEN（X-11/K-37/K-38）** | — |
| SEC-DLNA-01 | XXE/SSDP 放大 | 恶意 XML/组播 | **D OPEN（X-09/N-10）** | — |

## 5. 残余风险

- **P1（验证缺口，不是已确认漏洞）**：Wi-Fi 上传/GET/token 重放/穿越/状态机仅代码复核，缺第二台 LAN 客户端与真机；DLNA/投屏/SMB 面未做真机渗透；备份回滚未设备故障注入。
- **P2**：日志 grep 仅样本窗口且未归档；模拟器无完整网络抓包；`GET_NETWORK_INFO` 的隐私说明未做用户文案评审；Release 签名/调试构建边界仍需 K-40。
- **明文/重放边界**：Wi-Fi 传输为明文 HTTP（仅可信 LAN），token 与配对码在查询参数中；有效会话内 token 可重复使用，关闭/TTL/换网后才失效；不提供传输保密性。
- 本轮未复核：代理、DLNA、投屏、Asset Store 凭据、供应链。
- 门禁：G-E1/G-E2/G-E5/G-T1/G-T2 等 OPEN，相关功能不得宣称“安全验收完成”。

## 6. 结论

X-13 威胁模型与 X-14 E 级安全用例已归档；**Wi-Fi/备份/播放列表/隐私锁/日志/权限子范围 E 级 PASS_WITH_NOTES**。D 级渗透、真实 LAN、代理/DLNA/投屏/凭据/供应链与法务证据未关闭，**X-13/X-14 整项仍 OPEN**，不构成“已安全/已渗透通过”。
