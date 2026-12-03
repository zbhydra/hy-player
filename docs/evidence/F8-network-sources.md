# W2-F8 网络来源（WebDAV + DLNA/UPnP）证据

> 任务: W2-F8 WebDAV + DLNA/UPnP 浏览/播放；默认 feature flag + 实验警告；不实现 SMB/FTP/投屏。
> 状态: **ready_for_review（E 级，模拟器）/ D/C partial**。reviewer BLOCK 项已修：PROPFIND 头强制、中文/空格相对 href、代理滑动 TTL、重定向/SSDP/169.254/SOAPACTION/SYNC_NEVER/G-E6/401 重输密码；WebDAV 与 DLNA mock 链路均实测。自动 SSDP 组播、真实 NAS、真机、性能与 D/C 安全验收**未完成**。
> 日期: 2026-11-12
> 设备:
> - tablet `127.0.0.1:5555`，API 26，2880x1920（本轮最终验收设备）
> - phone `127.0.0.1:10001`，API 24，1280x2832（最终 HAP 已安装；网络 Tab 截图完成，服务器/浏览复跑受应用隐私锁与设备竞争影响）
> - `127.0.0.1:5557` 本轮中后段离线，未用于最终截图
> 证据等级: **E（模拟器真实构建/安装/网络请求/交互/截图）**；D/C 未验收。
> 门禁: G-E1/G-E5/G-E6/G-E7 仍为 **OPEN**；本任务未关闭任何门禁，未宣称真机验收。

## 1. 结论

- **WebDAV 浏览（API26/API24）**：`http.createHttp().customMethod='PROPFIND'` + `Depth:1` + `Content-Type: application/xml; charset=utf-8`；mock 强制校验这两个头，缺失返回 400/415。207 Multi-Status 解析支持 `D:`/`lp1:` 混合前缀、中文/空格路径、相对 href。API<23 时 UI 显示“浏览需 6.1+（API23）”并禁用浏览按钮；API20/23 运行时未实测。
- **中文/空格子目录**：`rootPath` 与 `decodedPath` 统一按 decoded 路径比较；mock 在 `/dav/中文 空格/` 返回相对 href `%E6%A0%B7...mp4`。端到端实测：进入该目录 → 列出“样例 视频.mp4” → 播放 → mock HEAD 200 / GET 206，PlayerPage 显示 0:04/1:15。
- **WebDAV 播放（Basic auth）**：mock 要求 `demo/f8pass`；app 通过仅绑定 `127.0.0.1` 的本地代理注入 `Authorization: Basic`，PlayerPage 收到 token 化 loopback URL，AVPlayer 实际播放。未下载整文件。
- **WebDAV 401 重输密码**：mock 改错密码后刷新，UI 显示“认证失败，请检查用户名与密码” + “重新输入密码”；输入正确密码保存后重新 PROPFIND 207，目录恢复。
- **DLNA 描述/SOAP/DIDL/播放**：mock 描述含 ConnectionManager + ContentDirectory；app 只接受标准 `urn:schemas-upnp-org:service:ContentDirectory:<n>` 服务类型，SOAPACTION 由白名单值构造；SOAP Browse 200，DIDL 解析 4/4；点击视频后 AVPlayer 直接播放 `res` URL，mock 记录 206。
- **DLNA 发现**：自动 SSDP 组播在模拟器 `addMembership` 失败（2301022）；手动描述 URL 链路完成。SSDP 单播到 `10.0.2.2:1900` 未收到 mock 响应；组播/单播发现均标 D 未验收。
- **Feature flag / 警告**：默认开启；warning card 常显“M2 实验功能 · D/C 未验收”和 **G-E1/G-E5/G-E6/G-E7 OPEN**；关闭开关后不发起网络请求，服务器元数据保留。
- **代理生命周期**：滑动空闲 30 min + 最大 8 h；每次请求/数据续期；有活动连接时不因空闲阈值关闭；app 进入后台、feature off、下一次播放替换时停止；进程退出即释放 socket。
- **安全**：WebDAV/DLNA 重定向 `maxRedirects=0`；DLNA LOCATION/controlURL/res 私网同源；拒绝 IPv4 `169.254.0.0/16`（含 169.254.169.254）；XML 预扫描 + `supportDoctype:false`；Asset `SYNC_TYPE=NEVER`；凭据不进 JSON/日志/路由参数。
- **未伪造**：截图为设备 `uitest screenCap` 后 `hdc file recv` 的真实 PNG；mock 使用仓库真实 `sample_video_75s.mp4` / `sample_audio_90s.mp3`。

## 2. 改动 / 交付

新增:
- `entry/src/main/ets/features/network/NetworkTypes.ets`（模型、URL/私网/XML 安全校验、格式判断）
- `entry/src/main/ets/features/network/CredentialStore.ets`（Asset Store + 内存回退；SYNC_NEVER）
- `entry/src/main/ets/features/network/WebDavClient.ets`（PROPFIND 头/207/XML、decoded root 校验、HEAD/Range、0 重定向）
- `entry/src/main/ets/features/network/DlnaClient.ets`（SSDP M-SEARCH、description、ContentDirectory 白名单、SOAP、DIDL）
- `entry/src/main/ets/features/network/NetworkProxy.ets`（仅 127.0.0.1；滑动 TTL；HEAD/GET/Range；token/TTL/并发上限）
- `entry/src/main/ets/features/network/NetworkPlayback.ets`（WebDAV/DLNA → PlayerPage；app 后台停止代理）
- `entry/src/main/ets/features/network/NetworkView.ets`（网络 Tab、添加服务器、手动 IP、浏览/返回/刷新/错误/401 重输密码）
- `entry/src/main/ets/data/NetworkRepository.ets`（服务器元数据 + feature flag）
- `scripts/f8-mock/f8_network_mock.py`（mock；强制 Depth/Content-Type；相对 href；错误密码参数）
- `docs/evidence/F8-network-sources.md`、`docs/evidence/screenshots/F8/*.png`

修改:
- `entry/src/main/ets/pages/HomePage.ets`（网络 Tab → `NetworkView`）
- `entry/src/main/resources/base|en_US/element/string.json`（网络文案、G-E6、401 重输密码）
- 未修改 `PlayerPage`、`engine/**`、字幕、媒体库、F6；未新增权限；`main_pages.json` 未变。

### 2.1 播放 handoff 说明

PlayerPage 路由参数不能携带 headers，本任务禁止修改 PlayerPage。WebDAV Basic auth 播放使用架构允许的“仅 bind 127.0.0.1 的本地 listener”：
- 启动前 HEAD/Range 探测上游，确认 401/Range/大小；
- 本地 URL 只含随机 token（query）与净化文件名；PlayerPage 日志 sanitize 后不含 token；
- 只允许 GET/HEAD、单 Range、最多 6 连接、16 MB 发送积压；
- 上游 URL/凭据不进入路由参数、日志或页面标题。

若后续 PlayerPage 支持 headers handoff，可移除此代理。

## 3. 构建 / 签名 / 安装

```bash
cd E:/work/project/hy-player
source scripts/env.sh
hvigorw assembleHap --mode module -p product=default -p buildMode=debug --no-daemon
cp entry/build/default/outputs/default/entry-default-unsigned.hap entry/build/f8/f8-unsigned.hap
OHOS_SIGN_KEYSTORE_PWD=<redacted> bash scripts/sign-debug.sh \
  --unsigned entry/build/f8/f8-unsigned.hap --out entry/build/f8/f8-signed.hap
hdc -t 127.0.0.1:5555 install -r entry/build/f8/f8-signed.hap
hdc -t 127.0.0.1:10001 install entry/build/f8/f8-signed.hap
```

- 最终构建: `BUILD SUCCESSFUL`（2026-11-12，无 ERROR）
- unsigned `entry/build/f8/f8-unsigned.hap` SHA-256 `57441fb09e7dc5cff7a62f3758c34f19ccf12cef244d01dce27630ea4db09b5d`
- signed `entry/build/f8/f8-signed.hap` SHA-256 `da36e9ceda2ee806ef4c015df216b3e51c40d2e72bd8c4a96dfa23507e9e3b5f`
- `verify-app success`；5555/10001 安装成功。
- Mock:
  ```bash
  python -I scripts/f8-mock/f8_network_mock.py --advertise-host 10.0.2.2
  # WebDAV http://127.0.0.1:8091/dav/  demo/f8pass
  # DLNA   http://127.0.0.1:8090/desc.xml
  # 错误态: --webdav-pass changed
  ```
- 设备反向端口转发:
  ```bash
  hdc -t 127.0.0.1:5555 rport tcp:8091 tcp:8091
  hdc -t 127.0.0.1:5555 rport tcp:8090 tcp:8090
  ```

## 4. 实测矩阵

| 用例 | 设备/API | 方法 | 结果 |
|---|---|---|---|
| PROPFIND 强制头 | 5555/26、10001/24 | mock 校验 Depth/Content-Type | PASS；app 发送 `Depth:1` + `Content-Type: application/xml; charset=utf-8`；207；缺失时 mock 返回 400/415（代码路径） |
| WebDAV 根目录 | 5555/26 | 浏览 | PASS；4 项；`D:`/`lp1:` 混合前缀解析正常 |
| 中文/空格子目录 + 相对 href | 5555/26 | 进入 `/dav/中文 空格/` | PASS；1 项“样例 视频.mp4”；相对 href 解析正确 |
| 中文/空格子目录播放 | 5555/26 | 点击“样例 视频.mp4” | PASS；HEAD 200 + GET 206；PlayerPage 0:04/1:15 |
| WebDAV Basic 播放 | 5555/26 | 电影/sample_video | PASS；loopback 代理 + 206；无整文件下载 |
| WebDAV 401 + 重输密码 | 5555/26 | mock changed → 刷新 → 重输 f8pass → 保存 | PASS；401 卡片 + “重新输入密码”；保存后 207 恢复目录 |
| WebDAV 凭据跨进程 | 5555/26 | force-stop → start → 浏览 | PASS；无需重输密码（Asset Store 路径；内存回退未观察） |
| 代理 TTL | 代码/日志 | 空闲 30 min、最大 8 h、请求续期 | 代码已实现；未做 30 min/8 h 实际 soak；活动连接不被空闲阈值切断 |
| 代理后台停止 | 代码 | app 后台回调 | 代码已实现；未做后台 soak |
| DLNA 自动 SSDP | 5555/26 | 扫描设备 | **未通过（模拟器）**；2301022；0 台；提示手动 IP |
| DLNA 手动描述 URL | 5555/26 | `http://127.0.0.1:8090/desc.xml` | PASS；ContentDirectory 白名单通过；设备名/型号显示 |
| DLNA SOAP Browse | 5555/26 | 连接确认 → 浏览 | PASS；POST /ctl 200；4/4；中文目录/视频/txt |
| DLNA 播放 | 5555/26 | 点击视频 | PASS；PlayerPage 0:05/1:15；mock GET 206 |
| 安全拒绝 | 代码 | 169.254/16、非标准 serviceType、跨源 controlURL/res、重定向 | 代码已实现；未逐项构造恶意 mock 实测 |
| 真实 NAS/Nextcloud/IIS | — | — | **未验收（D）** |
| 真机/性能/长稳 | — | — | **未验收（D/C）** |
| SMB/FTP/投屏 | — | — | 未实现（范围外） |

## 5. 截图

目录 `docs/evidence/screenshots/F8/`；均为设备 `uitest screenCap` 后 `hdc file recv` 的原始 PNG，未编辑。部分手机截图状态栏左侧“Telegram”返回胶囊是模拟器系统 UI，不是应用内容；HyPlayer 为前台。

> 构建口径：最终 HAP `da36e9ce...`。tablet（5555）的 list/root/chinese/auth-error/DLNA-player 与 phone network 截图在最终 HAP 上采集。phone 的 server/browse/player/auth-error 四张为上一构建 `d4d80536...`（reviewer 修复前）的历史证据，仅用于展示已有交互；本轮 phone 复跑受应用隐私锁/设备竞争影响，未重拍。不得据此把 phone 最终构建写成已复跑。

| 文件 | 分辨率 | 设备/API | 内容 | SHA-256 |
|---|---:|---|---|---|
| `F8-network-tablet-list-light.png` | 2880x1920 | 5555/26 | 最终 HAP：顶部对齐、G-E6 警告、WebDAV 服务器卡、DLNA 区 | `b15a245b54dd308326e86665d32fff98933295b4ac8079e2ec15cbff1d19589b` |
| `F8-network-tablet-webdav-root-light.png` | 2880x1920 | 5555/26 | 最终 HAP：标题 F8_WebDAV + 路径“根目录”（无重复） | `3d6bacd3ce1bffd148f32e5b485c29fd0b4a1741e72c3bd5312826c6daeec8a7` |
| `F8-network-tablet-webdav-chinese-light.png` | 2880x1920 | 5555/26 | 最终 HAP：中文/空格子目录，相对 href 文件“样例 视频.mp4” | `44cfc27dd36a52710a28a75204106e1eb3b9e59e8200e786c17e37af88e336b9` |
| `F8-network-tablet-auth-error-light.png` | 2880x1920 | 5555/26 | 最终 HAP：401 错误 + “重新输入密码”按钮 | `962818eebaece680ec406ad26cf8e8f1645cbc50538655f5c3e4e970087561ed` |
| `F8-network-tablet-dlna-player-light.png` | 2880x1920 | 5555/26 | 最终 HAP：DLNA mock 视频实际播放页（0:05/1:15） | `9116233e035a833810fddfd0e8a8f924e7dd4619f0ce0c9515803af085555ca8` |
| `F8-network-phone-network-light.png` | 1280x2832 | 10001/24 | 最终 HAP：phone 网络 Tab、G-E6 警告、顶部对齐、空态 | `6c990778dbcd6612d081112e227d2e5de2b33669aac4c4eafe762124d9ee8494` |
| `F8-network-phone-list-light.png` | 1280x2832 | 5555（当时 phone）/26 | 历史构建：WebDAV 服务器 + DLNA 设备列表 | `ed639a4e7a091c7203b2723c52f92379840ff64b8b66d71d44f199557bc6f02c` |
| `F8-network-phone-webdav-root-light.png` | 1280x2832 | 5555（当时 phone）/26 | 历史构建：WebDAV 根目录 | `488c208b7433568ad872e21bcb797f6a12723dbf1bf4c1fda4ca64fc3c96f6bf` |
| `F8-network-phone-webdav-movies-light.png` | 1280x2832 | 5555（当时 phone）/26 | 历史构建：电影目录 + 不支持标记 | `36cfc959c4e29e3fe4b0c4a0a3cf9026108522fc35302c828169c49856fd1500` |
| `F8-network-phone-dlna-browse-light.png` | 1280x2832 | 5555（当时 phone）/26 | 历史构建：DLNA 浏览 4/4 | `c0a5abfbd9acee8e0600badaf23678a21cb5adb9f7be1ea45b76cc892ecf717b` |
| `F8-network-phone-player-light.png` | 1280x2832 | 5555（当时 phone）/26 | 历史构建：WebDAV 视频播放页 | `12226ea58216f16051db27dc1a8111fa4231e2df8f7dd258bf56225fd43b806d` |
| `F8-network-phone-webdav-auth-error-light.png` | 1280x2832 | 5555（当时 phone）/26 | 历史构建：401 错误卡 | `de7869d2c141f26f8e7ff2d0b7ef5c9c6a791756a6e6d90d4cc4af8643c3e979` |

## 6. 安全与门禁

- **PROPFIND 头**：`Depth: 1` + `Content-Type: application/xml; charset=utf-8` 仅在 PROPFIND 发送；HEAD/Range 探测不带。mock 强制校验，缺失返回 400/415。
- **路径基准**：`rootPath = safeDecode(base.pathname)`，与 `decodedPath` 比较；相对 href 先 resolve 再 decode；越界/`..`/userinfo/fragment 丢弃。
- **重定向**：WebDAV list/probe 与 DLNA description/Browse 在 API23+ 设 `maxRedirects=0`；3xx 明确拒绝；Basic 不跨 origin。
- **XML**：WebDAV 207、DLNA description、SOAP、DIDL 全部先字节级拒绝 `<!DOCTYPE`/`<!ENTITY`/XInclude，再 `supportDoctype:false`、`ignoreNameSpace:true`；大小/条目上限；G-E6 仍 OPEN（warning card 常显）。
- **SSRF**：DLNA LOCATION/controlURL/res 仅 http/https、私网、同 host、无 userinfo/fragment；**拒绝 169.254.0.0/16（含 169.254.169.254）**；手动测试才允许 loopback。
- **SOAPACTION**：serviceType 必须匹配 `^urn:schemas-upnp-org:service:ContentDirectory:[0-9]+$`；不匹配拒绝，不拼接任意字符串。
- **SSDP**：3 次 M-SEARCH、约 1.2 s 间隔、有界窗口、去重、≤32 台、只收单播、不实现 responder。
- **凭据**：Asset Store `cred.webdav.<id>`，`ACCESSIBILITY=DEVICE_UNLOCKED`，`SYNC_TYPE=NEVER`，不设置 IS_PERSISTENT；不写 JSON/日志/URL；401 支持重输密码。
- **代理**：仅 127.0.0.1；token 常量时间比较；GET/HEAD；单 Range clamp；6 连接；16 MB 积压；滑动空闲 30 min、最大 8 h；请求续期；app 后台/feature off/下一次播放停止。
- **门禁**：G-E1/G-E5/G-E6/G-E7 保持 OPEN；UI 明示；未宣称通过。
- **权限**：未新增；未申请 GET_NETWORK_INFO/GET_NETWORK_STATS/STORE_PERSISTENT_DATA。

## 7. 未验收 / 剩余风险

1. **自动 SSDP 组播**：模拟器 2301022，自动发现未通过；手动描述 URL 链路已通过。真机组播/AP 隔离为 D 未验收。
2. **真实 WebDAV**：Apache/nginx/Nextcloud/IIS（NTLM）、Digest、自签名 HTTPS、4 GB、弱网未验收；仅 Basic。
3. **API20/23**：API<23 门控只有代码路径；10001 为 API24，未覆盖 API20/22。
4. **代理长稳**：30 min 空闲 / 8 h 上限未做实际 soak；app 后台停止未做长稳；G-E7 OPEN。
5. **DLNA 长尾**：真实 MiniDLNA/Jellyfin/WMP/TV、1000 项分页、SOAP 701、DLNA headers、seek 降级未验收；mock 仅 4 项。
6. **Phone 最终复跑**：10001 在复跑中出现应用隐私锁/设备竞争，仅完成网络 Tab 空态截图；phone 服务器/浏览/播放/401 四张为上一构建历史证据。
7. **5557 tablet** 本轮离线；最终 tablet 截图来自 5555（2880x1920 API26）。
8. **安全恶意样本**：169.254/非标准 serviceType/跨源 res/重定向只有代码路径，未逐项构造恶意 mock 实测；G-E6 仍需独立 DTD/实体样本。
9. **D/C 安全验收**：G-E1/G-E5/G-E6/G-E7 未关闭；无真机/真实 NAS/渗透证据，不得签收。

## 8. Reviewer 建议

1. 从当前源码重建/签名到独立目录，核对 signed SHA-256 `da36e9ce...`。
2. 启动 mock，按 §3 设置 rport；在 5555 复跑：浏览 → 中文/空格子目录 → 播放；DLNA 手动描述 URL → 连接 → 浏览 → 播放；401 用 `--webdav-pass changed` 复现后重输密码。
3. 检查 mock 日志确认 PROPFIND 带 `Depth:1`/`Content-Type`，且缺失时返回 400/415。
4. 自动 SSDP 在模拟器失败属预期；不要把“手动描述 URL 成功”写成“组播发现通过”。真实 NAS/真机/平板 5557 按 D/partial 记录。
5. 门禁检查：warning card 必须常显 G-E1/G-E5/G-E6/G-E7；不得写成已关闭。
