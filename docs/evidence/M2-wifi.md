# L-18 Wi-Fi 传输 E 级证据（D 未验收）

> 日期：2026-11-16
> 结论：**E 级实现完成，独立复核 PASS_WITH_NOTES（E 范围；无 P0/P1）；D 未验收，L-18 不签收**。模拟器已验设置入口、页面、开关、二维码/URL/配对码、具体 LAN IP 绑定、关闭与离页停服、重启后 token/端口失效；**PC 浏览器 GET/上传/重放/穿越/状态码/并发/吞吐均未实测**。
> 最终 HAP：signed `3ca41678b59d45fde47f9d49bde6a6ca7b951f751d31e902fa34ca5f3821bf29`（8,675,594 B）；unsigned `a025b000e4650229d6d0046fd1b3d61ac9eeff0a7bbf77df4b20c9dbb74bf03d`（8,579,921 B）；源码 `414a8c4d7e161a55a465344356c3378af29fe8f323f3c0e3efc422d615a92c8b`。
> 设备：phone `127.0.0.1:10020`，1320×2232，API 26；10057/5555 安装（`artifacts/l18-final-install.log`）。
> 截图：3 张，`docs/evidence/screenshots/M2/wifi/inventory.md`。
> 复核记录：`docs/evidence/M2-wifi-review.md`（4 轮，最终 PASS_WITH_NOTES）。

## 1. 实现

| 文件 | 作用 |
|---|---|
| `features/wifi/WifiTransferService.ets` | LAN IPv4 解析、TCP HTTP 服务、token/配对码、收件箱上传、生命周期/限速/超时/网络变化停服 |
| `pages/WifiTransferPage.ets` | 开关、二维码、URL、6 位配对码、收件箱列表/导入/移除；离页停服 |
| `pages/SettingsPage.ets` | “传输 → Wi-Fi 传输”入口 |
| `features/library/ImportService.ets` | `importPaths()`：导入沙箱收件箱文件并返回成功路径；日志去敏 |
| `module.json5` | 新增 `ohos.permission.GET_NETWORK_INFO`（normal/system_grant，架构权限基线内） |
| `base|en_US/element/string.json` | `wifi_*` 文案 |

行为：设置 → Wi-Fi 传输 → 开启后解析当前 Wi-Fi/以太网的具体私有 IPv4（拒绝蜂窝/无 LAN IP），随机端口（49152–65535）绑定该地址，生成 128-bit token 与 6 位配对码；页面显示二维码/URL/配对码。关闭开关、离开页面、30 分钟 TTL、网络丢失或 LAN 地址变化均停服并使 token 失效。上传写入 `filesDir/inbox/<stamp>.part`，完成后 rename；页面“导入”调用 `importPaths()`，仅成功导入后删除收件箱原件。

## 2. 安全约束（实现）

- 绑定具体私有 IPv4（10/8、172.16/12、192.168/16），禁止 `0.0.0.0`/`::`；蜂窝-only/无 LAN IP 不启动。
- 每个请求校验私网来源；128-bit UUID token；6 位配对码；token 不落盘。
- 仅 GET `/` 与 POST `/upload`；无目录列表/下载；错误 token/配对码 404。
- 每 IP 10 次/分钟；1 并发上传（owner id 锁）；最多 8 连接；请求头 15s、上传空闲 60s 超时。
- 重复请求头、`Expect`/`Transfer-Encoding`/`Range`（含空值）400；`Content-Length` 严格数字且 ≤4GB；超限 413；后缀白名单；非法名 400；并发 409；空间不足 507；限速 429。
- 文件名拒绝 `/`、`\`、`..` 与控制/保留字符；UTF-8 字节上限 180；只写固定 inbox 路径。
- HTML 页面无外部资源；CSP `default-src 'none'`、`nosniff`、`no-store`；完成页转义文件名。
- 日志不含 token/配对码/文件名/URL/path；请求日志只记录 method 与私网判定。

## 3. E 级设备证据

截图 `docs/evidence/screenshots/M2/wifi/`。

| 证据 | 结果 |
|---|---|
| `l18-settings-entry.jpg` | 设置“传输”分组与“Wi-Fi 传输”入口 |
| `l18-stopped.jpg` | 页面初始/关闭后：开关关闭、状态“服务已停止”、收件箱空 |
| `l18-running.jpg` | 开启后：开关开启、二维码、`http://10.0.2.15:<port>/?t=<token>`、6 位配对码、局域网提示 |
| `/proc/net/tcp` | `0F02000A:<port>` LISTEN（=10.0.2.15:<port>），未监听 `0.0.0.0`/`::` |
| 关闭开关 | 页面回到“服务已停止”；同端口 LISTEN 计数 0 |
| 离开页面（返回设置） | 端口 LISTEN 计数 1→0；日志 `stopping running=1` → `stopped` |
| 再次开启 | 端口与 token 均变化（54532/`af81…` → 55068/`bcb9…`），配对码变化；离页后新端口关闭 |

## 4. D 级未验收（必须真机/第二客户端）

- PC/手机浏览器打开 URL、GET 页面渲染、CSP。
- POST 上传成功、收件箱实时出现、导入媒体库、删除原件。
- token 重放/关闭后失效、配对码错误、路径穿越/绝对路径、非法后缀 415、超限 413、并发 409、限速 429、磁盘满 507、超时清理 `.part`。
- 蜂窝/VPN/其他网卡不可达；Wi-Fi 断开/切换自动停服；真实 LAN 吞吐/100 文件/1GB。
- 后台/锁屏行为；多浏览器（Windows/Android/iOS）。

模拟器限制：宿主无法作为 LAN 客户端访问 guest 的 10.0.2.15 监听（TCP 可建立但无应用响应，不能作为证据）；设备内浏览器进入前台会触发 `onPageHide` 停服，因此无法在同一设备完成浏览器上传测试。

## 5. 复核与残余

- 独立复核 4 轮：FAIL（3 P1：启动取消竞态、上传准备断开残留/锁、导入失败仍删原件）→ FAIL（1 P1：generation 读取窗口）→ FAIL（无 P0/P1，2 P2：register 同步失败仍 running、旧回调停新服务）→ **PASS_WITH_NOTES（无 P0/P1）**。
- 残余 P2：register 同步失败时已创建的局部 NetConnection 可能未 unregister；连接 `close()` 未等待完成；仅 IPv4；无 TLS；4GB 上限；配对码仅显示不在 HTML 预填（需手输）。

## 6. 结论

L-18 的 E 级实现与模拟器生命周期证据完成，独立复核 PASS_WITH_NOTES（E，无 P0/P1）。**D 级未验收，L-18 不签收**；下一步需真机 + 同 LAN PC 完成 §4 的安全/上传/吞吐验收。
