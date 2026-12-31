# 08 网络来源与协议

> 版本: v0.3（文档级修订；条件通过（文档级），未通过真机渗透/供应链/法务）
> 更新: 2026-11-10
> 证据门禁: G-E1/G-E2/G-E6/G-T1/G-T10 等仍为 OPEN，见 `docs/GATES.md`；未关闭前相关功能不得标“已完成/已验证”。
> 范围: HTTP/HTTPS、HLS、DASH、HTTP-FLV、WebDAV、SMB、FTP/SFTP/NFS、DLNA/UPnP 浏览、RTSP/RTMP、认证、Range/seek/缓存/重连/超时、URL 历史/自定义 headers、局域网代理边界、网络条件测试。
> 证据: 本机 SDK API 26.0.0.105（`E:\Program Files\Huawei\DevEco Studio\sdk\default\openharmony`）+ 华为官方文档/OpenHarmony 文档 + 社区资料（仅补充并标注）。未在真机验证的结论一律标 `D` 或“待验证”。
> 架构基线: Engine A=AVPlayer；Engine B=SystemNative（AVDemuxer+OHCodec，本地/HTTP 传统容器）；Engine C=NetworkNative（FFmpeg demux/自定义 AVIO+OHCodec；M2 只 SMB，RTSP/RTMP 归 M3）。不做单体 NativeEngine；DRM/HDR Vivid/PiP/投屏强制走 A。
> 性能数值: 判定以 `92-performance.md` §3.3/§5/§6 的 `PB-*` T/G/F 为唯一源；本文单值仅作场景参考，不构成阈值。

## 0. 结论摘要（先看这 12 条）

1. **AVPlayer 官方协议矩阵**：HLS（点播+直播+DRM）、DASH（仅点播+DRM）、HTTP/HTTPS 点播、HTTP-FLV（点播+直播）。**DASH 直播不支持**；这是硬边界，必须在打开前识别 `type="dynamic"` 并明确报错，不能假装支持。
2. **AVPlayer 的 `createMediaSourceWithUrl(url, headers)` 注释明确列出 HLS、HTTP-FLV、DASH、HTTPS**（`@ohos.multimedia.media.d.ts`，@since 12；headers 可选 @since 13）。这关闭了 inventory 未解决项 1 的“DASH 是否被 AVPlayer 识别”的一半；**DASH 完整特性边界（多 Period、CMAF、低延迟、DRM、字幕）仍未验证**。
3. **AVPlayer 不暴露 TLS CA、DNS、代理、连接超时、重试次数、自定义 SNI 的配置**。需要自签名 CA、Digest/NTLM、私有 DNS、强制 IPv4/IPv6、精细超时的源，必须走 **MediaSourceLoader（ArkTS @18 / Native @23）或局域网 HTTP 代理或 Engine C**。
4. **HLS 的静态 headers 不保证透传到子播放列表/key/分片**。官方只承诺媒体源请求头；社区实测仅首个 m3u8 携带。token 鉴权 HLS 必须做抓包验证；失败时用 URL 签名、MediaSourceLoader 逐请求加头，或服务端 token 继承。
5. **WebDAV 的 `PROPFIND` 在 `@ohos.net.http` 中只能通过 `customMethod` 实现，而 `customMethod` @since 23**；本项目 floor 是 API20。API20–22 的 WebDAV 浏览**必须用 native libcurl**（符合 README 基线），`@ohos.net.http` 仅作为 API23+ lite 路径。
6. **`@ohos.net.http` 的 `serverAuthentication` 支持 basic/ntlm/digest（@since 18）**，但 AVPlayer 只接受静态 header，**不能做 Digest/NTLM 挑战应答**。因此 WebDAV Digest/NTLM 播放必须走 MediaSourceLoader/代理；Basic/Bearer 可直接用 header（Basic 仅 HTTPS 或显式警告）。
7. **AVPlayer 流媒体有内置重试**：官方流媒体指南称对可重试错误在 30 秒内最多重试 10 次后才上报。应用层不要再做高频重试，否则会放大故障；只在错误上报后用指数退避重建，且保留位置。
8. **网络错误码从 API14 起细化**：5411001–5411011；`5411012`（明文 HTTP 不允许）**仅 API23+**。API20–22 的明文失败会落到 5411003 等，错误映射表必须按 API 分列，不能只认 5411012。
9. **SMB 没有系统 API**。N-09 的独立目标使用 K-38 锁定的 libsmb2 与会话策略补丁。正式 SMB 入口在 G-E2 关闭前保持禁用，CVE-2025-57632 覆盖待验。接入要求 SMB2/3、必需签名并支持 seal，使用内置 NTLMSSP，禁用 SMB1、guest、NTLMv1 和明文 `NTLM_USER_FILE`。Kerberos 需要 libkrb5，OHOS 构建默认关闭（C/待验证）。[K-38 构建配置](12-build-native.md#k-38-libsmb2--libcurl-构建与-pin) · [N-09 独立目标](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/N09-SMB-transport-20261122.md)
10. **DLNA/UPnP 没有官方控制点 API**。系统只提供 AVSession/AVCastPicker 的投播框架；自定义 DLNA 浏览必须用 `MulticastSocket` 手写 SSDP + `http` 手写 SOAP/DIDL，安全风险（SSRF/XXE/SSDP 放大/设备伪造）由本域和 X-09/X-13 共担。
11. **FFmpeg `--disable-network` 与 RTSP/RTMP 冲突（已裁决）**：RTSP/RTMP 需要 FFmpeg 自身协议栈，libcurl 不能完整替代；而 CVE-2026-107696 在 9.0.2 仍影响 RTSP 重定向/重连。**M2 只构建/发布 base（`--disable-network`），不构建 net 变体；RTSP/RTMP 移出 M2 发布范围（默认 M3/能力探测），未重新裁决前不交付。** 未来若要恢复，必须先关闭 CVE 并实现重定向上限/超时/URL 校验/fuzz，再修改 ADR-006。
12. **所有 D/C 项不得以模拟器结果通过**：SMB/WebDAV/DLNA/FTP/SFTP/RTSP 吞吐、HLS 直播延迟、HTTP-FLV 低延迟、组播发现，全部“未验收”。

## 1. 口径、证据与验收等级

- **E（模拟器可验收）**：HTTP/HTTPS 点播、HLS 点播、DASH **MPD 解析/动态 MPD 拒绝/错误路径**（不证明可实播）、URL 历史/headers、错误映射、Range 探测、MediaSourceLoader 回调逻辑。
- **D（需真机）**：HLS 直播延迟/切码率、HTTP-FLV 直播、SMB 吞吐/seek、WebDAV 真机 TLS/认证、DLNA 组播发现、FTP/SFTP 吞吐、RTSP 低延迟/重连、网络切换。
- **C（能力依赖）**：DASH VOD 实播/DRM/多 Period/低延迟、HLS AES-128/DRM、SMB Kerberos、NFS、云盘、Plex/Emby/Jellyfin、IPTV/EPG、RTMP（M3）。
- **设备限制**：本域目标设备为 phone（含折叠按 phone+响应式）/tablet/2in1；TV 仅 M3，不承诺 PiP/投屏/HDS。模拟器不可靠或不可验的项：组播发现、SMB/RTSP/FTP/SFTP 吞吐、HLS 直播延迟、HTTP-FLV 低延迟、硬解/HDR；这些只能 D 真机验收。所有网络 API 需 `ohos.permission.INTERNET`；`GET_NETWORK_INFO` 仅用于网络类型/状态；`GET_NETWORK_STATS` 为 system_basic，本域不申请。

本机核实的关键符号（用于 review 复核）：

| 符号 | 文件 | 结论 |
|---|---|---|
| `createMediaSourceWithUrl(url, headers?)` | `ets/api/@ohos.multimedia.media.d.ts` | @since 12；注释列 HLS/HTTP-FLV/DASH/HTTPS；headers 可选 @13 |
| `createMediaSourceWithStreamData(streams)` | 同上 | @since 19；仅 HTTP-FLV 多码率 |
| `AVPlayer.setMediaSource(src, strategy?)` | 同上 | @since 12；idle 状态调用 |
| `MediaSource.setMediaResourceLoaderDelegate(loader)` | 同上 | @since 18 |
| `MediaSource.enableOfflineCache(enable)` | 同上 | @since 23；d.ts 仅一句“视频播放期间启用离线缓存” |
| `MediaSourceLoader.open/read/close` | 同上 | @since 18；回调必须立即返回 |
| `MediaSourceLoadingRequest.respondData/respondHeader/finishLoading` | 同上 | @since 18；-2 停止、-3 缓冲满 |
| `AVPlayer.setBitrate/availableBitrates/bitrateDone` | 同上 | @since 9；HLS 手动码率；DASH 以 `availableBitrates` 是否返回为准 |
| `AVPlayer.selectTrack(index, mode?)` | 同上 | @since 12；DASH/HLS 视频切轨，HLS 视频 @24 |
| `AVPlayer.isSeekContinuousSupported/setPlaybackRange` | 同上 | @since 18 |
| `AVPlayer` 网络错误 5411001–5411011 | 同上 / `native_averrors.h` | @since 14；5411012 @23 |
| `HttpRequestOptions.customMethod` | `ets/api/@ohos.net.http.d.ts` | @since 23；WebDAV 扩展方法；max 128 字符 |
| `HttpRequestOptions.maxRedirects` | 同上 | @since 23；默认 30，0 禁用，超限 2300047 |
| `HttpRequestOptions.serverAuthentication` | 同上 | @since 18；`AuthenticationType = basic/ntlm/digest` |
| `HttpRequestOptions.remoteValidation/tlsOptions/caData/clientCert` | 同上 | @since 18/18/20/11；AVPlayer 无对应能力 |
| `HttpRequestOptions.maxLimit` | 同上 | @since 11；默认 5MB，最大 100MB；API23 起 request 上限 50MB |
| `HttpRequestOptions.resumeFrom/resumeTo` | 同上 | @since 11；GET，1..4GB |
| `requestInStream/on('dataReceive')/destroy` | 同上 | @since 10/10/6 |
| `MulticastSocket.addMembership/setMulticastTTL/setLoopbackMode` | `ets/api/@ohos.net.socket.d.ts` | @since 11；`getSocketFd` @23；`setReuseAddress` @26 |
| `TCPSocketServer.listen/close` | 同上 | listen @10；close @20；用于 LAN 代理 |
| `connection.getDefaultNet/getNetCapabilities/getAddressesByName` | `ets/api/@ohos.net.connection.d.ts` | @since 8；`getDefaultHttpProxy` @10 |
| `statistics.getIfaceRxBytes/getSockfdRxBytes` | `ets/api/@ohos.net.statistics.d.ts` | @since 10/11；`getUidRxBytes` 需 GET_NETWORK_STATS（system_basic，避免） |
| `networkSecurity.isCleartextPermitted` | `ets/api/@ohos.net.networkSecurity.d.ts` | @since 18；SDK 注释称读 `network_config.json` 且默认放行；项目基线仍按 ADR-004 取 `cleartextTraffic=false`，待 G-E1 真机确认唯一配置源 |
| `XmlPullParser.parseXml` / `supportDoctype` | `ets/api/@ohos.xml.d.ts` | parseXml @14；supportDoctype 默认 false 时必须保持 false |
| `OH_AVSource_CreateWithURI` | `native/sysroot/.../native_avsource.h` | 注释：仅 HTTP progressive streaming |
| `OH_AVMediaSource_*` / `OH_AVMediaSourceLoader_*` | `native/sysroot/.../avmedia_source.h` | @since 23；native 自定义数据源 |

## 2. 引擎与协议路由

| 协议/来源 | M1 | M2/M3 | 引擎 | 认证 | Range/seek | 直播 | DRM | 备注 |
|---|---|---|---|---|---|---|---|---|
| HTTP/HTTPS 点播 MP4/TS/MKV | A | — | AVPlayer | Basic/Bearer header；Digest/NTLM 需 loader | 服务端 Range 决定 | 否 | A | 自签名 CA 需 loader/代理 |
| HLS | A | — | AVPlayer | header/token；逐分片需 loader | 分片级 seek | 是 | A | DASH 直播不支持；HLS 直播支持 |
| DASH | A（仅 VOD） | — | AVPlayer | header/token | 分片级 seek | **否** | A | 动态 MPD 必须拒绝 |
| HTTP-FLV | — | A | AVPlayer | header | 不支持 seek | 是 | 否 | 多码率 @19 |
| HTTP 传统容器 AVI/WMV/RMVB/FLV/ASF/VOB | — | B | SystemNative（AVDemuxer+OHCodec） | 自定义 AVIO/URI | 按容器索引 | 否 | 否 | `OH_AVSource_CreateWithURI` 仅 HTTP progressive |
| WebDAV | — | A（浏览 native libcurl） | libcurl 浏览 + AVPlayer 播放 | Basic/Digest/Bearer/NTLM | 服务端 Range | 否 | A | API20 无 customMethod |
| SMB | — | C（浏览 NAPI libsmb2） | C；A 可经 loader/代理 | NTLMv2；Kerberos C | 文件级 | 否 | 否 | signing/seal；无系统 API |
| FTP/FTPS | — | C | libcurl/C | user/pass + TLS | REST/offset | 否 | 否 | 明文 FTP 默认禁 |
| SFTP | — | C | libcurl+libssh2/C | 密码/公钥+host key | offset | 否 | 否 | host key 必须校验 |
| NFS | — | C（不承诺） | libnfs/C | AUTH_SYS | offset | 否 | 否 | 无系统挂载 |
| DLNA/UPnP 浏览 | — | C（控制点） | ArkTS SSDP/SOAP + A 播放 | 无 | 服务端 | 否 | A | 无官方 UPnP API |
| RTSP | — | C（ADR-006 门禁；默认 M3） | C（FFmpeg demux/RTP） | Basic/Digest | 直播无 seek | 是 | 否 | M2 只 base、不构建 net 变体；未关 CVE 不交付 |
| RTMP | — | P2/M3 | C（FFmpeg） | URL token | 无 | 是 | 否 | 架构基线 P2；rtmps 不启用，不宣称 TLS |
| 云盘/Plex/Emby/Jellyfin/IPTV | — | M3 | ArkTS HTTP + A | OAuth/token | 服务端 | 部分 | A | 不承诺 |

**源探测顺序（EngineRouter）**：URL scheme → 扩展名/Content-Type → 前 64KB magic/清单解析 → 容器/编码/DRM/HDR/是否直播 → 能力探测 → 路由。禁止只凭扩展名；禁止对未知 scheme 直接交给 AVPlayer。

## 3. 版本门控（API20/23/26 与 6.0/6.1/7 口径）

> 本项目口径：API20≈HarmonyOS 6.0，API23≈6.1，API26≈7.0；具体版本号以 SDK/设备为准。所有新 API 必须 `canIUse`/运行时探测，禁止静态 import 导致 API20 崩溃。

| 能力 | API20（6.0） | API23（6.1） | API26（7.0） | 降级 |
|---|---|---|---|---|
| `createMediaSourceWithUrl`/`setMediaSource` | 有 | 有 | 有 | — |
| `MediaSourceLoader`（ArkTS） | 有（@18） | 有 | 有 | API20 可用 |
| Native `OH_AVMediaSource`/Loader | **无**（@23） | 有 | 有 | 用 ArkTS loader 或 Engine C |
| `customMethod`（WebDAV PROPFIND） | **无** | 有 | 有 | native libcurl |
| `maxRedirects`/`sniHostName`/`pathPreference` | 无 | 有 | 有 | 固定默认 30；系统 DNS/SNI |
| `serverAuthentication` basic/ntlm/digest | 有（@18） | 有 | 有 | libcurl |
| `caData`/`clientEncCert` | 有（@20） | 有 | 有 | caPath/clientCert |
| `5411012` 明文错误 | 无 | 有 | 有 | API20 映射 5411003 |
| `enableOfflineCache` | 无 | 有 | 有 | 应用级缓存/下载 |
| `setBitrate`/`availableBitrates` | 有 | 有 | 有 | ABR 自动 |
| HLS 视频 `selectTrack` | 无（@24） | 无（@24） | 有 | 仅 `setBitrate` ABR |
| `TrackSelectionFilter`（码率/分辨率/帧率上限） | 无 | 无 | 有 | PlaybackStrategy/preferredWidth |
| `isSeekContinuousSupported`/`setPlaybackRange` | 有（@18） | 有 | 有 | SEEK_CLOSEST/PREV_SYNC |
| `reuseConnections`/`inactivityMs`/SOCKS5/自定义证书校验 | 无 | 无 | 有 | 系统默认连接池/代理 |
| `MulticastSocket.getSocketFd`/`setReuseAddress` | 无 | getSocketFd | setReuseAddress | 普通 UDPSocket |
| HTTP 响应上限 | 5MB（request） | 50MB（request） | 50MB | requestInStream |
| HDS/UI Design Kit | N/A | N/A | N/A | 本域不使用 HDS；UI 走 ArkUI |

## 4. 功能条目

### N-01 HTTP/HTTPS 播放

- **优先级 / 里程碑**: P0 · M1-C
- **验收等级**: E（模拟器可验功能/错误路径）；D（真机 TLS/吞吐/自签名 CA）
- **用户行为**: 用户在“添加网络地址”输入 `http(s)://` 直链或页面分享的媒体 URL；探测后显示标题/时长/分辨率/是否 Range；点击播放进入缓冲→首帧→播放；暂停/恢复/seek；失败显示分类错误与重试。HTTPS 证书错误、明文 HTTP、302 链、401/403、404、超时分别有不同提示。
- **实现方案**: Engine A。`media.createMediaSourceWithUrl(url, headers)` → `avPlayer.setMediaSource(src, strategy)` → `prepare()` → `play()`。Headers 来自 N-05 的 header profile；需要按请求动态加头/处理 Digest/NTLM/自签名 CA 时，改用 N-07 MediaSourceLoader 或局域网代理。播放前用 `@ohos.net.http` 做轻量探测（HEAD，失败再 GET `Range: bytes=0-0`），但**探测结果不能替代 AVPlayer 的真实解码能力**。不要用 `AVPlayer.url` 属性设置带 headers 的源（该属性只接受 URL 字符串，不支持 headers）。
- **HarmonyOS API**:
  - `media.createMediaSourceWithUrl(url: string, headers?: Record<string,string>): MediaSource` @since 12（headers 可选 @13）；抛 401、5400101。`MediaSource.setMimeType` @12 仅 `APPLICATION_M3U8`。
  - `AVPlayer.setMediaSource(src, strategy?)` @since 12；`AVPlayer.prepare/play/pause/seek/reset/release` @since 9；`PlaybackStrategy` @12。
  - `http.createHttp()` @6；`request(url, options, cb)` @6；`requestInStream` @10；`HttpRequestOptions.connectTimeout/readTimeout` @6（默认 60000ms；readTimeout=0 表示不超时）；`maxLimit` @11（默认 5MB，最大 100MB）；`resumeFrom/resumeTo` @11（GET，1..4GB）；`caPath` @10 / `caData` @20（PEM，≤8000B，仅单证书）；`clientCert` @11 / `clientEncCert` @20；`serverAuthentication` @18；`remoteValidation/tlsOptions` @18；`customMethod/maxRedirects/sniHostName` @23；`reuseConnections/inactivityMs/usingSocks5Proxy/ValidationCallback` @26。
  - 权限：`ohos.permission.INTERNET`（system_grant，normal，@9）。可选 `GET_NETWORK_INFO`（system_grant，normal，@8）用于网络状态。
  - 错误码：HTTP 201/401、2300001/2300003/2300006/2300007/2300008/2300028/2300047/2300058/2300060/2300077/2300078/2300094/2300997(@18 明文)/2300998(@12 域名不允许)/2300999；AVPlayer 5400101/5400102/5400103/5400104/5400106/5400105/5411001–5411012。
- **最佳实践**: 只在 `idle` 状态设置源；每次换源先 `reset()`；监听 `stateChange`/`error`/`bufferingUpdate`；`prepare` 前不要 `play`。单应用建议不超过 16 个 AVPlayer 实例（d.ts 注释：RK3568 等设备建议不超过 6 个）。网络请求不在 UI 线程；`HttpRequest` 用完 `destroy()`；大于 5MB 的响应必须 `requestInStream` 或提高 `maxLimit`。系统代理默认生效；访问 LAN/私有地址时显式 `usingProxy:false` 避免企业代理拦截。明文 HTTP 仅用于用户明确输入/局域网；公网默认提示不安全。**明文策略唯一源与默认值以 ADR-004（11 X-07 展开）为准：默认 `cleartextTraffic=false`；`network_config.json`/`app.json5 securityConfig` 只能保留一份生成源；`domainSettings` 不能按 LAN IP 放行时，依赖明文 LAN HTTP 的功能明确不可用，不以全局明文换功能。** UI 层私网校验是第二道闸门，不是替代品。
- **最新特性**: API23 起 `customMethod`/`maxRedirects`/`sniHostName` 可用于更精细的 HTTP 控制；API26 起 `ValidationCallback` 可自定义证书校验、`reuseConnections` 可复用连接、`usingSocks5Proxy` 支持 SOCKS5。API20 设备无这些能力，需降级为系统默认并提示“设备版本较低，部分网络选项不可用”。
- **动效 / 视觉 / 触觉**: N/A（播放内核）。缓冲态/首帧淡入/错误卡片归 06 文档；错误提示用系统 toast + 可展开诊断，不在此重复。
- **失败 / 降级**: 2300006/5411001 → “域名解析失败”；2300028/5411002 → “连接超时”；5411010/2300060 → “证书不受信任”（自签名需 N-07/代理）；2300997 → 检查 `network_config.json` 或改用 HTTPS；2300047 → 停止重定向并显示最终 URL；5411007/2300078 → 404；5411006/2300009 → 403；5400106 → 容器/编码不支持，路由到 Engine B/C 或提示；5400104 → 内置重试耗尽后应用层重建一次。
- **性能预算**: 1080p H.264 MP4：首帧/seek 判定引用 `92-performance.md` §3.3 `PB-OPEN-02`（T/G/F 800/1200/2000ms）与 `PB-SEEK-03`（400/800/1500ms），本文不另列单值；20Mbps WAN 首帧 ≤3.0s 为场景目标（非阈值）；WAN seek 引用 `PB-SEEK-04`（T/G/F 800/1500/2500ms）；缓冲内存 ≤16MB；CPU（软解 1080p30）≤35% 单核（模拟器不具代表性，标 D）；0 丢帧（硬解）。测量：`startRenderFrame`/`stateChange(playing)` 时间戳、`bufferingUpdate` CACHED_DURATION、`performanceTiming`。
- **测试与验收**: E：本地 nginx HTTP/HTTPS、302 链、401/403/404/500、慢响应、HEAD 不支持、`Range` 206/200、带 `User-Agent/Referer/Cookie`、IPv6、1.2x 限速、1% 丢包/50ms 抖动。D：自签名 CA、客户端证书、企业代理、TLS1.2/1.3、4K/HEVC、长时间播放。通过阈值：错误分类正确率 100%；首帧/seek 达预算；无崩溃/ANR。
- **风险 / Spike**: (a) AVPlayer 无 CA/DNS/代理/超时配置（P0，需 loader/代理）；(b) headers 是否透传到 HLS 子请求（P1，抓包验证）；(c) 明文默认值官方注释与社区说法冲突（`isCleartextPermitted` 注释提到默认放行，论坛称默认拦截），项目基线按 ADR-004 取 `cleartextTraffic=false`，需 G-E1 真机验证；(d) 自签名 CA 只能走 loader/代理，成本高。

### N-02 HLS 播放

- **优先级 / 里程碑**: P0 · M1-C（点播）/ M1.5（直播延迟）
- **验收等级**: E（点播/切码率/字幕轨/错误）；D（直播延迟、长稳、真机 ABR）
- **用户行为**: 打开 `.m3u8`（VOD 或直播）；VOD 可 seek、切码率、选音轨/字幕轨；直播显示“LIVE”，不显示总时长，允许暂停/恢复（服务端支持时），延迟随缓冲策略变化；弱网自动降码率；DRM 内容按设备实际支持的 MediaKeySystem 播放（用 `drm.getMediaKeySystems`/`isMediaKeySystemSupported` 探测，不硬编码 Widevine/ChinaDRM）。
- **实现方案**: Engine A。`createMediaSourceWithUrl(m3u8, headers)` → `setMediaSource`（可带 `PlaybackStrategy.preferredWidth/preferredHeight/preferredHdr/preferredBufferDuration`）→ `prepare`。码率：监听 `availableBitrates`，用户手动选择时 `setBitrate(bps)`，等 `bitrateDone` 确认；不要用 `selectTrack` 代替码率切换。音轨/字幕：`getTrackDescription` + `selectTrack`；HLS 视频轨显式切换 API24+，API20 只能 `setBitrate`。DRM：`on('mediaKeySystemInfoUpdate')` → `drm.createMediaKeySystem`/`createMediaKeySession`/`generateMediaKeyRequest`/`processMediaKeyResponse` → `setDecryptionConfig(session, secureVideoPath)`。本地已下载 m3u8：`createMediaSourceWithFd` @26 + `setMimeType(APPLICATION_M3U8)`（若走本地缓存）。
- **HarmonyOS API**:
  - `createMediaSourceWithUrl` @12；`createMediaSourceWithFd` @26；`MediaSource.setMimeType` @12/`APPLICATION_M3U8`。
  - `setMediaSource` @12；`setPlaybackStrategy` @12；`PlaybackStrategy.preferredWidth/Height/preferredHdr/preferredBufferDuration` @12；`preferredAudioLanguage/preferredSubtitleLanguage` @13；`showFirstFrameOnPrepare` @17；`preferredBufferDurationForPlaying` @18；`thresholdForAutoQuickPlay` @18；`enableOfflineCache` @23；`getTrackDescription` @9；`getSelectedTracks/selectTrack` @12；`setBitrate/availableBitrates/bitrateDone` @9；`getCurrentTrack` @26；`setTrackSelectionFilter` @26。
  - DRM：`@ohos.multimedia.drm` `getMediaKeySystems`/`isMediaKeySystemSupported`/`createMediaKeySystem`/`createMediaKeySession`/`generateMediaKeyRequest`/`processMediaKeyResponse` @11；`seek` @9；`isSeekContinuousSupported`/`setPlaybackRange` @18。
  - 权限：`INTERNET`；DRM 可能需设备安全能力（`requireSecureDecoderModule`，L1/L3 由设备决定）。
  - 错误码：5411001–5411012、5400104、5400106、5400102、5410002（SEEK_CONTINUOUS 不支持）。
- **最佳实践**: 直播 `preferredBufferDurationForPlaying` 2–4s，`thresholdForAutoQuickPlay` 比起播水位大 2s；VOD 1–3s。先 `prepare` 再 `setBitrate`；用 `availableBitrates` 过滤非法值；不要在 `idle` 设置码率。HLS 直播不要依赖 `durationUpdate`（官方注明直播不支持）；用 `timeUpdate` 与 `bufferingUpdate`。DRM 只在 A；B/C 不承诺。HLS 分片 headers 问题见 N-07。
- **最新特性**: API23 `enableOfflineCache` 可用于播放期间离线缓存（存储/容量/淘汰策略官方未说明，标待验证）；API24 HLS 视频轨显式切换；API26 `TrackSelectionFilter` 可按 `maxVideoBitrate/maxVideoResolution/maxVideoFrameRate` 限制轨道，用于“省流/低端设备”模式；API20 无这些，降级为 ABR 自动 + `preferredWidth/Height`。
- **动效 / 视觉 / 触觉**: N/A（播放内核）。LIVE 标识、码率菜单、缓冲转圈归 06/90。
- **失败 / 降级**: 分片 401/403 → 提示 token 失效并重新解析；m3u8 解析失败 → 5400106/5411003；DRM 不支持 → 明确“设备不支持该 DRM”；直播卡顿 → 提高缓冲/降码率/重连；HLS 视频轨切换失败（API20）→ 回退 ABR；直播延迟过大 → 重建并 seek 到直播边缘（若支持）。
- **性能预算**: 点播首帧引用 `92-performance.md` §3.3 `PB-OPEN-03`（T/G/F 1.5/2.5/3.5s）；码率切换引用 `PB-SWITCH-03`（1.5/2.0/4.0s）；rebuffer 引用 `PB-NET-02`（<1%/<2%/>5%）；直播首帧/延迟 HLS 3–6s 为场景目标（非阈值，D 未验收；普通 HLS 可能 6–30s，LL-HLS 可能更低，以实测为准）；内存 ≤24MB；CPU 硬解 ≤10%。
- **测试与验收**: E：Apple HLS 示例、m3u8 VOD/直播、4K/HEVC、音轨/字幕轨、AES-128（待验证）、m3u8 302、分片 404、切码率、seek、暂停恢复。D：直播 2h、弱网 1.2x/1%/50ms、切网 Wi-Fi↔蜂窝、DRM 设备、HLS 视频轨 API24。通过：无致命错误；切码率成功；延迟/rebuffer 达预算。
- **风险 / Spike**: (a) HLS headers 不透传（P1，抓包）；(b) 直播延迟无直接 API，只能靠缓冲参数与实测；(c) HLS 视频轨 API24，API20 不支持显式切轨；(d) AES-128 是否由 AVPlayer 内部处理，官方未在 d.ts 说明，待验证；(e) DRM 设备依赖；(f) 逐分片/key URI 校验为 G-T1 门禁（OPEN，见 `docs/GATES.md`），关闭前不得宣称逐跳校验。

### N-03 DASH 播放

- **优先级 / 里程碑**: P0 · M1-C（VOD）/ M1.5（真机）
- **验收等级**: **C（能力依赖）**；E 仅覆盖 MPD 解析、动态 MPD 拒绝、错误路径与 UI；DASH VOD 实播不在模拟器 E 清单内，需目标设备/模拟器实播证据或降级提示。DASH 直播明确不支持。
- **用户行为**: 打开 `.mpd` VOD；自适应码率；手动选分辨率/码率/音轨/字幕；seek；DRM 内容按设备能力播放。打开动态 MPD（直播）时明确提示“当前版本不支持 DASH 直播”，并建议 HLS/HTTP-FLV；不能静默失败或无限缓冲。
- **实现方案**: Engine A。`createMediaSourceWithUrl(mpd, headers)` → `setMediaSource`（`preferredWidth/Height` 指定起播轨道，默认最低分辨率起播）→ `prepare`。自适应由 AVPlayer 负责；手动码率优先用 `availableBitrates`/`setBitrate`/`bitrateDone`（若 `availableBitrates` 为空则用 `getTrackDescription`/`selectTrack` 选视频轨）；API26 用 `TrackSelectionFilter` 限制码率/分辨率/帧率。播放前解析 MPD：`type="dynamic"` 或 `availabilityStartTime` 动态 → 拒绝；`Period` 多段、`ContentProtection`、`SegmentTemplate` 仅做能力提示，不自行下载分片。
- **HarmonyOS API**:
  - `createMediaSourceWithUrl` @12（注释明确列 DASH）；`setMediaSource` @12；`PlaybackStrategy` @12/13/17/18；`setBitrate/availableBitrates/bitrateDone` @9；`selectTrack` @12（mode 仅 DASH/HLS 视频）；`setTrackSelectionFilter` @26；`enableOfflineCache` @23。
  - DRM 同 N-02；`@ohos.multimedia.drm` @11。
  - 权限：`INTERNET`；DRM 设备能力。
  - 错误码：5411001–5411012、5400104、5400106、5400102、5410002。
- **最佳实践**: DASH 只用于 VOD；起播用 `preferredWidth/Height` 选中低码率，避免 4K 起播；不要对动态 MPD 调用 `prepare`；DRM 必须在 `mediaKeySystemInfoUpdate` 后设置解密配置；多 Period 内容若播放异常，提示“该 DASH 结构未验证”，不要宣称完整支持。官方协议矩阵明确 DASH 直播不支持，产品文案必须一致。
- **最新特性**: API26 `TrackSelectionFilter` 支持按码率/分辨率/帧率/语言/MIME 过滤，这是 DASH 省流/低端设备的最佳门控；API23 `enableOfflineCache` 可用于 VOD 缓存；API20 仅 `PlaybackStrategy` 的宽高/语言偏好。HDS 不适用。
- **动效 / 视觉 / 触觉**: N/A（播放内核）。DASH 直播拒绝提示用 06 的错误态组件。
- **失败 / 降级**: 动态 MPD → 明确不支持；`ContentProtection` 但设备无 DRM → 提示；多 Period/低延迟 CMAF 失败 → 提示并尝试 HLS 备用 URL（若用户提供）；码率切换失败 → 保持当前码率；5411007 → 404；5411010 → 证书。
- **性能预算**: VOD 1080p 首帧引用 `92-performance.md` §3.3 `PB-OPEN-04`（T/G/F 1.5/2.5/4.0s）；seek 引用 `PB-SEEK-03`（400/800/1500ms）；码率切换引用 `PB-SWITCH-03`（1.5/2.0/4.0s）；rebuffer 引用 `PB-NET-02`；内存 ≤24MB；4K 仅 D（场景目标，非阈值）。
- **测试与验收**: E（仅逻辑）：MPD 解析（单/多 Period、动态 MPD 拒绝）、302/404、错误文案、UI 降级；**不把模拟器 DASH 实播当作 E 通过**。C/D：DASH-IF 示例实播、fMP4、WebVTT 字幕、音轨切换、seek、1.2x、设备实际支持的 DRM（Widevine/ChinaDRM 等，以 `drm.getMediaKeySystems` 为准）、低延迟 CMAF。通过：在目标设备上 VOD 可播/可 seek/可切码率，或明确“不支持/取决于设备”；动态 MPD 不进入无限缓冲。
- **风险 / Spike**: (a) DASH 完整特性边界未验证（多 Period、CMAF、低延迟、字幕、DRM）；(b) DASH 直播不支持是硬边界；(c) DRM 设备依赖；(d) 部分 MPD 使用 `BaseURL`/相对分片，headers 透传未知；(e) 低端设备 4K 起播可能 OOM；(f) 逐分片/key URI 校验为 G-T1 门禁（OPEN，见 `docs/GATES.md`）。

### N-04 HTTP-FLV

- **优先级 / 里程碑**: P1 · M2
- **验收等级**: E（功能）；D（低延迟/长稳/多码率）
- **用户行为**: 打开 `http://.../live.flv` 直播；显示 LIVE；不可 seek；可暂停/恢复（服务端支持时）；弱网自动降码率或提示；多码率源可在码率菜单切换。非 M1 P0，M1 只做“不支持提示/预留入口”。
- **实现方案**: Engine A。单码率：`createMediaSourceWithUrl(flv)`；多码率：`media.createMediaSourceWithStreamData([{url,width,height,bitrate}, ...])` @19 → `setMediaSource`。`PlaybackStrategy.preferredBufferDurationForPlaying` 取 1–3s 降低延迟；`thresholdForAutoQuickPlay` 比起播水位大 2s。不要用 `setBitrate` 假定支持 FLV 多码率；以 `availableBitrates` 是否返回为准。HTTP-FLV 不支持 seek/DRM；不要尝试 `seek`。
- **HarmonyOS API**:
  - `createMediaSourceWithStreamData(streams: Array<MediaStream>)` @19；`MediaStream {url,width,height,bitrate}` @19。
  - `createMediaSourceWithUrl` @12；`setMediaSource` @12；`PlaybackStrategy` @12/18；`bufferingUpdate` @9。
  - 权限：`INTERNET`。
  - 错误码：5411001–5411012、5400104、5400106、5400102。
- **最佳实践**: 仅用于直播；不要显示进度条/总时长；`timeUpdate` 可显示已播时长；缓冲水位 1–3s，过低会花屏/卡顿；多码率列表按码率升序；`MediaStream` 的 width/height/bitrate 必须真实，否则选轨错误。HTTP-FLV 无标准 Range，不要做 seek 探测。
- **最新特性**: API19 多码率是唯一关键特性；6.1/7 无新增专用 API；API20 可用。低延迟依赖服务端 GOP/缓存与播放器缓冲，无公开“低延迟开关”。降级：多码率失败 → 单 URL；低延迟失败 → 增大缓冲。
- **动效 / 视觉 / 触觉**: N/A（播放内核）。LIVE 标识/码率菜单归 06。
- **失败 / 降级**: 连接失败 → 重试/换备用 HLS；多码率列表为空 → 单码率；花屏/卡顿 → 增大缓冲；服务端断流 → 指数退避重连；非直播 FLV 文件 → 走 Engine B（本地/HTTP 传统容器）或提示。
- **性能预算**: 首帧引用 `92-performance.md` §3.3 `PB-OPEN-05`（T/G/F 1.0/1.5/2.5s）；直播延迟 1–3s 为场景目标（非阈值，D 未验收）；rebuffer 引用 `PB-NET-02`；CPU 硬解 ≤10%；内存 ≤16MB。
- **测试与验收**: E：SRS/nginx-rtmp 输出 HTTP-FLV、单码率/多码率、断流、404、1.2x。D：2h 直播、1% 丢包/50ms 抖动、切网、多码率切换。通过：延迟/rebuffer 达预算；无 ANR。
- **风险 / Spike**: 低延迟无保证；多码率 API19 行为待真机；HTTP-FLV 非 M1 P0，避免范围膨胀；部分服务端要求 `User-Agent`，用 headers。

### N-05 网络能力探测 + URL 历史/headers

- **优先级 / 里程碑**: P0 · M1-C
- **验收等级**: E（模拟器可验 UI/历史/探测/脱敏）
- **用户行为**: 用户粘贴 URL → 本地校验/规范化 → 探测（协议、DNS、TLS、重定向、Content-Type、Content-Length、Accept-Ranges、码率估计）→ 显示结果卡片（可播/需认证/不支持/直播）→ 保存到历史；可编辑自定义 headers（键值、启用/禁用、仅本次/记住）；敏感 header 显示为 `****`；历史可搜索、删除、清空、隐私模式下不记录。
- **实现方案**: ArkTS。URL 解析用 `@ohos.url`（URL/URLSearchParams，@7）；探测用 `@ohos.net.http`：
  1) `HEAD`（5s connect/8s read）；2) HEAD 失败或 405 时 `GET` + `Range: bytes=0-0`；3) 读取 `responseCode/header/performanceTiming`；4) 对 200/206 计算 `content-length` 与首包时间；5) 仅在前 256KB 内估算吞吐，`requestInStream` + `destroy()` 中止。协议识别：`.m3u8`/`application/vnd.apple.mpegurl` → HLS；`.mpd`/`application/dash+xml` → DASH（再拉取前 64KB 判断 `type="dynamic"`）；`.flv`/`video/x-flv` → HTTP-FLV；`.mp4/.mkv/.ts` → AVPlayer；未知 → 提示“未知容器，交给播放器探测”。
  历史/headers 存储：非敏感字段用 RDB/preferences；`Authorization`/`Cookie`/`X-Api-Key` 等 secrets 只存 Asset Store Kit（用户显式“记住”）；header profile 与 URL 记录分离，避免复制泄漏。
- **HarmonyOS API**:
  - `@ohos.url` URL/URLSearchParams @7。
  - `http.createHttp/request/requestInStream` @6/6/10；`HttpRequestOptions.header` @6、`connectTimeout/readTimeout` @6、`expectDataType` @9、`usingCache` @9、`priority` @9、`maxLimit` @11、`resumeFrom/resumeTo` @11、`caPath` @10/`caData` @20、`clientCert` @11、`serverAuthentication` @18、`remoteValidation` @18、`maxRedirects` @23、`customMethod` @23、`certificatePinning` @12、`dnsOverHttps/dnsServers` @11、`addressFamily` @15、`sniHostName` @23、`reuseConnections` @26。
  - `HttpResponse.result/responseCode/header/cookies/performanceTiming` @6/8/11；`connection.getDefaultNet/getNetCapabilities/getAddressesByName` @8；`networkSecurity.isCleartextPermitted` @18。
  - 权限：`INTERNET`；`GET_NETWORK_INFO`（网络类型/状态）。
  - 错误码：HTTP 2300001/2300003/2300006/2300007/2300028/2300047/2300077/2300094/2300997/2300998/2300999；401/201。
- **最佳实践**: URL 白名单 scheme（网络来源只允许 http/https，协议入口另行允许 smb/rtsp/rtmp/ftp/sftp）；拒绝 `file://`/`data:`/`javascript:`；长度上限 8KB；IDN 用 punycode 显示；userinfo 不显示在标题/日志；headers 名称必须是 RFC token，值禁止 CR/LF（防 header 注入）；禁止用户覆盖 `Host/Content-Length/Connection/Transfer-Encoding/Range`（Range 由播放器/代理控制）；`Cookie/Authorization` 默认不落盘，落盘必须 Asset Store + 明确提示；历史去重按规范化 URL（scheme/host 小写、默认端口去掉、fragment 去掉），上限 500 条，隐私模式不写；导出诊断时脱敏。
- **最新特性**: API22 HTTP 拦截器框架（`HttpInterceptor`/`InterceptorType`）可用于统一加头/计时/日志，但不要用它绕过证书校验；API23 `customMethod/maxRedirects/sniHostName`；API26 `QueryParamObject`/`queryParams`、`ValidationCallback`、`reuseConnections`。API20 无 customMethod，WebDAV 探测走 native libcurl（N-08）。
- **动效 / 视觉 / 触觉**: 添加 URL 使用底部弹层，320ms `cubic-bezier(0.2,0,0,1)`；校验失败输入框 180ms 水平 shake + 系统轻触反馈；探测中 skeleton 1200ms 循环；结果卡片 200ms 淡入；敏感 header 切换“显示”需二次确认（不触发动效）。详细归 90/06。
- **失败 / 降级**: 探测失败但 URL 合法 → 允许“仍然播放”，由 AVPlayer 给出真实错误；HEAD 405 → GET Range；无 Range → 标记“可能无法精确 seek”；TLS 自签名 → 提示需 loader/代理；明文 HTTP → 警告；DNS 失败 → 显示“检查网络/域名”；重定向 >5 → 停止并显示最终地址。
- **性能预算**: 探测 ≤2s LAN/≤5s WAN（含 DNS/TLS）；历史 500 条搜索 <50ms；添加弹层打开 <200ms；header 保存 <20ms；内存 <8MB。
- **测试与验收**: E：http/https、302 链、401/403/404/500、HEAD 405、Range 206/200、IDN、超长 URL、CRLF 注入、`Host` 覆盖、敏感 header 脱敏、隐私模式、历史去重、清空。D：自签名 CA、客户端证书、企业代理、IPv6-only、captive portal。通过：探测分类正确；无 header 注入；secrets 不落明文。
- **风险 / Spike**: (a) AVPlayer 与 http 的协议能力不一致，探测“可播”不等于 AVPlayer 可播（P1，需用 AVPlayer 真实 prepare 兜底）；(b) headers 透传 HLS 子请求未知；(c) secrets 存储/Asset Store 可用性；(d) URL 解析歧义（`@`、IPv6 字面量、大小写）；(e) 代理环境误判。

### N-06 Range / seek / 缓存 / 超时 / 重连

- **优先级 / 里程碑**: P0 · M1-C
- **验收等级**: E（状态机/错误路径/Range 探测）；D（弱网/切网/长稳）
- **用户行为**: VOD seek 到任意位置；拖动时显示预览/缓冲；网络断开显示“网络已断开，正在重连”；恢复后从原位置继续；直播断流自动重连并回到直播边缘；错误可重试/复制诊断；缓存内容可离线播放（能力允许时）。
- **实现方案**: 以 AVPlayer 内置网络栈为主：
  1) **Range 探测**：播放前 `HEAD`/`GET Range: bytes=0-0`，记录 `Accept-Ranges`、`Content-Range`、`Content-Length`；无 Range 时 UI 标记“精确 seek 可能失败”，seek 失败则回退到 0 或最近关键帧。
  2) **seek**：默认 `SEEK_PREV_SYNC`；拖动预览用 `SEEK_CLOSEST`；支持时用 `isSeekContinuousSupported()` + `SEEK_CONTINUOUS`，结束 `seek(-1, SEEK_CONTINUOUS)`。seek 用 generation 丢弃旧 `seekDone`。
  3) **超时**：AVPlayer **不暴露连接/读取超时**；只能用 `http` 预检（5s/8s）快速失败，播放阶段依赖系统内置重试（官方：30s 内最多 10 次）。应用层在 `on('error')` 后按错误码决定是否重建。
  4) **重连**：监听 `connection.createNetConnection()` 的 `netLost/netAvailable/netCapabilitiesChange`；netLost 时 UI 暂停/提示，netAvailable 时若 AVPlayer 未自愈则 `reset()` → 重新 `setMediaSource` → `prepare` → `seek(lastPos)` → `play`；退避 0.5/1/2/4/8s，最多 5 次；404/403/DRM/格式错误不重试。
  5) **缓存**：API23+ `MediaSource.enableOfflineCache(true)` 尝试播放期离线缓存（官方未说明存储/容量，待验证）；应用级只缓存清单/字幕/EPG/封面，不重复缓存媒体分片；下载/离线归 07/下载模块。
- **HarmonyOS API**:
  - `AVPlayer.seek(timeMs, mode?)` @9；`SeekMode.SEEK_PREV_SYNC/SEEK_CLOSEST/SEEK_CONTINUOUS`；`isSeekContinuousSupported()` @18；`setPlaybackRange(start,end,mode?)` @18；`setPlaybackStrategy` @12；`preferredBufferDuration` @12；`preferredBufferDurationForPlaying` @18；`thresholdForAutoQuickPlay` @18；`enableOfflineCache` @23。
  - `connection.createNetConnection(netSpecifier?, timeout?)` @8；`on('netAvailable'/'netLost'/'netCapabilitiesChange'/'netConnectionPropertiesChange')` @8；`getDefaultNet/getNetCapabilities/getConnectionProperties` @8；`getDefaultHttpProxy` @10。
  - `statistics.getIfaceRxBytes/getIfaceTxBytes/getSockfdRxBytes` @10/11；`http.performanceTiming` @11。
  - 权限：`INTERNET`；`GET_NETWORK_INFO`。
  - 错误码：5400103（API9–13 聚合 I/O）、5411001–5411012、5400104、5400106、5400102、5410002。
- **最佳实践**: 不要与 AVPlayer 内置重试叠加高频重试；应用层重试只发生在 `on('error')` 之后，且只对 5411002/5411003/5411004 等瞬态错误；直播重连要回到直播边缘而非旧位置；VOD 重连保留位置；`reset()` 会清状态，重建后必须重新设置 headers/DRM；切网时不要立即重建，先等内置重试 3–5s；缓存失败静默降级，不阻塞播放。
- **最新特性**: API18 连续 seek + 播放区间；API23 离线缓存；API26 `TrackSelectionFilter` 限制弱网码率；API20 无离线缓存，降级为“仅在线”。HDS 不适用。
- **动效 / 视觉 / 触觉**: 缓冲转圈（06 统一）；重连倒计时 300ms 淡入；断网 banner 从顶部 250ms 滑入；重连成功 200ms 淡出 + 轻触反馈；seek 预览帧淡入 120ms。详细归 06/90。
- **失败 / 降级**: Range 不支持 → 关闭精确 seek/提示；seek 失败 → 回退关键帧/0；超时 → 重试/换线路；网络不可用 → 暂停并等待；404/403 → 不重试；DRM → 不重试；缓存不可用 → 在线播放；连续 seek 不支持 → 普通 seek。
- **性能预算**: VOD seek 引用 `92-performance.md` §3.3 `PB-SEEK-03`（400/800/1500ms）与 `PB-SEEK-04`（800/1500/2500ms）；直播重连 ≤5s、切网恢复 ≤5s（场景目标，非阈值）；rebuffer 引用 `PB-NET-02`；缓存内存 ≤16MB；无 ANR。
- **测试与验收**: E：Range 206/200、seek 前进/后退/连续拖动、暂停恢复、断网 10s、服务器 500/404、错误重试、`SEEK_CONTINUOUS` 支持/不支持。D：Wi-Fi↔蜂窝、电梯/弱网、1.2x/1%/50ms、2h 直播、8h VOD、切网 20 次。通过：恢复位置正确；无崩溃；重试次数受限。
- **风险 / Spike**: (a) AVPlayer 内置重试策略可能掩盖真实故障（P1，需日志区分）；(b) 无超时 API，预检与播放阶段体验不一致；(c) `enableOfflineCache` 存储/淘汰未知；(d) Range 200 响应可能导致 seek 重下全文件；(e) 连续 seek 设备差异。

### N-07 MediaSourceLoader / 自定义数据源

- **优先级 / 里程碑**: P1 · M2
- **验收等级**: E（回调/背压/取消逻辑）；D（SMB/WebDAV 真机吞吐/seek）
- **用户行为**: SMB/WebDAV Digest/NTLM/自签名 HTTPS/解密前置等“AVPlayer 不能直连”的源，仍能在 A 中播放；seek、暂停、取消、切集正常；加载失败显示分类错误；不暴露凭据/内部 URL。
- **实现方案**: ArkTS `MediaSourceLoader`（@18）适配层：
  - `open(request)`：校验 `request.url`（仅允许已配置的 source root），按 scheme 选择后端（SMB NAPI / WebDAV http / 解密 / 代理），创建句柄，返回 `uuid > 0`；**立即返回**，不做网络 I/O。
  - `read(uuid, offset, length)`：投递到 worker；后端按 offset/length 读取；首次数据前 `respondHeader(uuid, headers, redirectUrl?)`，headers 至少包含 `Content-Type`、`Content-Length`、`Content-Range`、`Accept-Ranges`（底层解析字段：`Transfer-Encoding/Location/Content-Type/Content-Range/Content-Encode/Accept-Ranges/content-length`）；然后 `respondData(uuid, offset, buffer)`。
  - `respondData` 返回值：<0 失败；-2 播放器不需要当前数据，停止读；-3 缓冲满，等待 10–20ms 再重试（不要忙等）。
  - EOF：`read` 收到 `requestedLength == -1` 或后端 EOF → `finishLoading(uuid, LOADING_ERROR_SUCCESS)`；错误用 `LOADING_ERROR_NOT_READY/NO_RESOURCE/ACCESS_DENIED/ACCESS_TIMEOUT/AUTHORIZE_FAILED`。
  - `close(uuid)`：取消 in-flight、释放句柄；用 generation 丢弃迟到回调。
  - 后端：SMB 用 libsmb2 `smb2_pread`；WebDAV 用 `@ohos.net.http`（`serverAuthentication` Digest/NTLM、`caData` 自签名）+ `Range`；解密前置用 native；LAN 代理用回环 HTTP。
- **HarmonyOS API**:
  - `MediaSource.setMediaResourceLoaderDelegate(loader)` @18；`MediaSourceLoader {open,read,close}` @18；`MediaSourceLoadingRequest {url, header?}` @18；`respondData/respondHeader/finishLoading` @18；`LoadingRequestError` @18。
  - Native 等价：`OH_AVMediaSource_CreateWithUrl/CreateWithDataSource`、`OH_AVMediaSourceLoader_Create`、`OH_AVMediaSource_SetMediaSourceLoader`、`OH_AVMediaSourceLoader_SetSourceOpen/Read/CloseCallback`、`OH_AVMediaSourceLoadingRequest_RespondData/RespondHeader/FinishLoading`，全部 @since 23（`avmedia_source.h`）。
  - 权限：`INTERNET`；SMB/WebDAV 凭据用 Asset Store Kit。
  - 错误码：loader 自身用 `LoadingRequestError`；底层 HTTP 2300xxx/AVPlayer 5411xxx 需映射。
- **最佳实践**: 回调里绝不做同步网络 I/O；单句柄最多 4 个并发读；块大小 256KB–1MB；缓存 4–8MB LRU；`respondHeader` 必须在第一次 `respondData` 前；`Content-Range` 必须与 offset 一致；不要发送无关字节（官方明确会影响解析）；`close` 后所有迟到数据丢弃；URL 只允许配置的根，禁止任意 URL（SSRF）；日志脱敏。
- **最新特性**: ArkTS @18 可在 API20 用；Native @23 仅 6.1+，API20 设备不能走 native loader。API26 `MediaSource.getID()` 可用于缓存键/诊断。降级：loader 失败 → 直连 URL（若无需认证）；仍失败 → Engine C/代理。
- **动效 / 视觉 / 触觉**: N/A（数据层）。加载/错误态归 06。
- **失败 / 降级**: `-2` 立即停；`-3` 等待；`AUTHORIZE_FAILED` → 重新输入凭据；`ACCESS_TIMEOUT` → 重试/换线路；后端 404 → `NO_RESOURCE`；loader 不支持 HLS 子请求时，HLS 仍需直连或代理；SMB 吞吐不足 → 降低码率/Engine C。
- **性能预算**: SMB 4GB 文件 seek ≤2s（LAN，D）；顺序读 ≥50MB/s（1GbE，D，未验收）；内存 ≤32MB；无 ANR；回调延迟 <20ms（不含网络）。
- **测试与验收**: E：mock 后端、open/read/close、-2/-3、EOF、取消、乱序回调、错误映射。D：SMB 4GB、WebDAV Digest、自签名 HTTPS、100 次 seek、网络断开、并发 4 读、8h。通过：播放/seek 正常；无泄漏/ANR；吞吐达预算。
- **风险 / Spike**: (a) `respondData` 线程模型未在 d.ts 说明，需真机验证是否必须主线程；(b) SMB 小块读放大，需缓存/预读；(c) Native loader @23 与 API20 落差；(d) HLS 分片级 loader 的 URL/headers 行为待验证；(e) loader 成为 SSRF/凭据泄漏面，需严格 allowlist；(f) **AVPlayer 是否接受 `smb://`/`ftp://` 等非 HTTP scheme 并回调 loader 未验证**。**监听矩阵裁决**：投屏代理只 bind 当前 LAN IP，绝不 `0.0.0.0`；本地 AVPlayer 需要回环时，另开**仅 bind `127.0.0.1`** 的独立 listener（独立 token/端口），或改用 MediaSourceLoader；禁止用 `0.0.0.0` 兼容两者；测试蜂窝/其他网卡不可达。

### N-08 WebDAV 浏览 / 鉴权 / 播放

- **优先级 / 里程碑**: P1 · M2
- **验收等级**: D（真机 NAS/Nextcloud/Windows IIS）；E 仅 UI/XML 解析/mock
- **用户行为**: 添加 WebDAV 地址（`https://host/dav/`）、用户名/密码或 token；浏览目录（面包屑、排序、刷新）；播放视频；seek；认证失败提示重新输入；自签名证书提示风险；目录含中文/空格/特殊字符正常；大目录分页/加载更多。
- **实现方案**:
  - **浏览（基线）**：native libcurl（NAPI）发 `PROPFIND`，`Depth: 0/1`，`Content-Type: application/xml; charset=utf-8`，body `<?xml version="1.0"?><d:propfind xmlns:d="DAV:"><d:allprop/></d:propfind>`；解析 `207 Multi-Status`；取 `d:response/d:href`、`d:propstat/d:prop/d:getcontentlength`、`d:getlastmodified`、`d:resourcetype`（collection）、`d:getcontenttype`；`href` URL-decode 后相对 `base` 解析；过滤 `..`/绝对路径逃逸；只允许配置根之下。
  - **浏览（API23+ lite）**：`@ohos.net.http` 的 `customMethod:'PROPFIND'`（@23，优先级高于 method，max 128 字符）+ `header:{Depth:'1','Content-Type':'application/xml; charset=utf-8'}`；`maxRedirects:5`；`serverAuthentication` 处理 Basic/Digest/NTLM。API20–22 无 `customMethod`，不可用此路径。注意 `ResponseCode` 枚举没有 207，必须用 `responseCode` 的数值 `=== 207` 判断，不能依赖枚举。
  - **播放**：Basic/Bearer → `createMediaSourceWithUrl(url, headers)` 交 A；Digest/NTLM/自签名 CA → N-07 loader（用 `http` 的 `serverAuthentication`/`caData`）或 LAN 代理。WebDAV 的 `HEAD`/`Range` 能力先探测；无 Range 则标记不可精确 seek。
  - **XML**：先做字节级预扫描拒绝 `<!DOCTYPE`/`<!ENTITY`/XInclude，再交 `@ohos.xml` `XmlPullParser`，`supportDoctype:false`；`ignoreNameSpace` 不依赖（前缀可能是 `D:`/`d:`/`lp1:`，按本地名匹配）；响应上限 10MB；深度/条目上限（如 5000）；禁止外部实体/DOCTYPE；不得只依赖解析器默认行为。
- **HarmonyOS API**:
  - `http.createHttp/request/requestInStream` @6/6/10；`customMethod` @23；`maxRedirects` @23；`serverAuthentication` @18（`Credential{username,password}` + `authenticationType:'basic'|'ntlm'|'digest'`）；`remoteValidation:'system'|'skip'|ValidationCallback` @18/26；`caPath` @10/`caData` @20；`clientCert` @11/`clientEncCert` @20；`certificatePinning` @12；`sniHostName` @23。
  - `@ohos.xml` `XmlPullParser` @8，`parseXml` @14；`ParseOptions.supportDoctype` @8。
  - `createMediaSourceWithUrl` @12；`MediaSourceLoader` @18。
  - 权限：`INTERNET`；凭据 Asset Store Kit。**“记住密码”只需 Asset 默认写入，不需要 `STORE_PERSISTENT_DATA`**；`STORE_PERSISTENT_DATA` 仅用于独立的“卸载后保留凭据”开关，默认关闭、默认不声明；声明/开启前需产品显式启用并重做隐私评审。
  - 错误码：HTTP 201/401、2300003/2300006/2300007/2300008/2300009/2300028/2300047/2300058/2300060/2300077/2300094/2300997/2300998/2300999；WebDAV 业务 207 内的 per-href `status`（404/403/423/507）；401/403/404/405/409/412/423/507。
- **最佳实践**: PROPFIND 先 `Depth:0` 验证认证/DAV 支持，再 `Depth:1` 列目录；目录项 >200 时分页（WebDAV 无标准分页，用 `StartingIndex` 不支持，只能分批/虚拟列表）；`207` 不是错误，必须逐 `response` 解析；Basic 仅 HTTPS（或用户显式接受明文风险）；Digest 用 `serverAuthentication` 而非手工拼 `Authorization`；NTLM 只用于 Windows/IIS，禁 NTLMv1；自签名 CA 仅 `caData`（PEM）或按主机 SHA-256 指纹，用户确认；**不提供 `remoteValidation:'skip'`**；若平台只提供 skip，则必须按 host 一次性确认、红色警告、不持久化，并记录残余风险，且不得作为默认。重定向只允许同源/同根；日志脱敏 URL userinfo/token。**XML 入口先字节级预扫描拒绝 `<!DOCTYPE`/`<!ENTITY`/XInclude，再 `supportDoctype:false` 解析**；不依赖解析器默认行为。
- **最新特性**: API23 `customMethod` 是 WebDAV 的官方入口（d.ts 注释明确提到 WebDAV 扩展协议），但 API20 不可用；API20 的 `caData`/`clientEncCert` 可解决自签名/客户端证书（仅 http 模块，AVPlayer 不行）；API26 `ValidationCallback` 可自定义校验（谨慎）。降级：API20–22 浏览走 libcurl；播放走 A 直连（Basic/Bearer）或 loader/代理。
- **动效 / 视觉 / 触觉**: 目录列表 skeleton 1200ms；面包屑 250ms 滑动；下拉刷新 300ms；长按文件 100ms scale 0.98 + 轻触反馈；认证失败卡片 200ms 淡入；证书警告红色图标。详细归 06/90。
- **失败 / 降级**: 401 → 重新认证；403 → 权限不足；404 → 路径不存在；405 → 服务器不支持 PROPFIND（提示“非标准 WebDAV”）；207 部分失败 → 显示可读项 + 错误项；`href` 越界 → 丢弃并告警；Range 不支持 → 关闭精确 seek；自签名/客户端证书 → loader/代理；Digest/NTLM → loader；网络错误 → 重试。
- **性能预算**: PROPFIND 200 项 ≤300ms（LAN）；目录打开 ≤500ms；XML 解析 200 项 ≤50ms；播放同 HTTP；内存 ≤16MB（目录缓存 ≤500 项）；无 ANR。
- **测试与验收**: E：mock 207（不同前缀/相对 href/中文/空格/百分号编码）、401/403/404/405、XML 实体攻击（DOCTYPE/实体膨胀）、路径穿越、大目录。D：Apache mod_dav/nginx WebDAV、Nextcloud、Windows IIS（NTLM）、自签名 CA、Basic/Digest/Bearer、4GB 文件、Range、1.2x/丢包。通过：认证/浏览/播放/seek 正常；无 XXE/路径穿越。
- **风险 / Spike**: (a) API20 无 `customMethod`（P0，必须 libcurl）；(b) AVPlayer 不能 Digest/NTLM/自签名 CA（P0，loader/代理）；(c) 207 命名空间/前缀差异；(d) 某些服务器对 `Depth:1` 返回巨大 XML；(e) `href` 编码/相对路径解析错误导致越界；(f) 凭据泄漏。

### N-09 SMB 浏览 / 播放

- **优先级 / 里程碑**: P1 · M2
- **验收等级**: D（真机 Samba/Windows/macOS；吞吐/seek 未验收）
- **用户行为**: 添加 `smb://host/share`，输入域/用户/密码（或匿名，默认禁用）；浏览共享/目录；播放视频；seek；断线重连；错误提示区分“主机不可达/认证失败/共享不存在/签名不匹配/权限不足”；不显示密码；可选“记住”存 Asset Store。
- **实现方案**:
  - **浏览与数据**。K-38 基础库使用库内签名与加密。N-09 以同一源码 pin 和会话策略补丁构建独立 CMake 目标。正式接入的 NAPI 路径覆盖连接、列目录、stat、打开、读取、定位和关闭。同步接口使用 worker，异步回调切回 ArkTS。上下文与凭据须覆盖异步操作的生命周期，SMB 启用受 G-E2 约束。[K-38 双 ABI 记录](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/K38-libsmb2-20261122.md) · [N-09 独立目标](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/N09-SMB-transport-20261122.md)
  - **播放（基线）**：Engine C：FFmpeg `AVFormatContext` + 自定义 `AVIOContext`（`read_packet`/`seek` 回调调 libsmb2 `smb2_pread`），硬解 OHCodec；文件大小 `smb2_fstat` 已知，支持 seek。
  - **播放（A 路径）**：优先 MediaSourceLoader（N-07）；若平台要求 HTTP URL，则使用**仅 bind `127.0.0.1`** 的独立回环 listener（独立 token/端口，与投屏 LAN listener 分离），用 libsmb2 读并提供 Range；不要假设 AVPlayer 接受 `smb://`（是否回调 loader 待验证）。投屏必须 LAN 代理（C-12/X-08），只 bind 具体 LAN IP。
  - **协议**：SMB2/3 only；`smb2_set_security_mode` 要求 signing；SMB3 `seal`（URL `?seal` 或 API，具体 API 名待验证）；内置 NTLMSSP（NTLMv2 风格，具体协商/回退以库实现为准）；禁 guest/SMB1/NTLMv1；Kerberos 需 libkrb5 + `sec=krb5`，OHOS 构建默认不做，标 C。
  - **URL**：`smb://[domain;]user@host/share/path`；凭据用 `smb2_set_user/password/domain`，**不要把密码放 URL**；`smb2_parse_url` 解析 host/share/path 与 `?vers/?sec/?sign/?seal`；若 URL 带 userinfo，只用于预填，实际认证仍走 setter，避免日志/历史泄漏。
- **HarmonyOS API**:
  - 无系统 SMB API；native POSIX socket/DNS 可用；`ohos.permission.INTERNET`。
  - `MediaSourceLoader` @18（A 路径）；Native `OH_AVMediaSourceLoader` @23（C/NAPI 路径）。
  - 凭据：Asset Store Kit；日志 `%{private}`；**“记住密码”不需要 `STORE_PERSISTENT_DATA`**；该权限仅用于独立的“卸载后保留”开关，默认关闭/不声明（`provisionEnable=false`）。
  - 错误：libsmb2 `smb2_get_error` 字符串 + 自定义错误码（连接/认证/共享/权限/签名/超时/IO）；A 路径映射 5411xxx。
- **最佳实践**: `smb2_init_context` → 设置安全模式（signing required）→ `smb2_set_user/password/domain` → `smb2_connect_share` → `smb2_opendir/readdir`；每步检查返回值并记录 `smb2_get_error`；socket 超时 5s 连接/10s 操作/60s 空闲（SMB 连接，不是投屏代理会话）；读预取 4MB、并发 2–4；目录 200 项上限；长路径/Unicode 用 UTF-8；不跟随符号链接到共享外；共享根规范化；避免 `NTLM_USER_FILE`（明文）。
- **最新特性**: 无 OS 新 API；API20 起 native 可用；6.1/7 的性能/安全改进不涉及 SMB。降级：SMB 播放失败 → Engine C；C 失败 → 提示；A 路径仅用于投屏或必须走 AVPlayer 的场景（SMB 本身不支持 DRM/HDR Vivid）。
- **动效 / 视觉 / 触觉**: 共享/目录列表 skeleton；连接中进度条 800ms；认证失败 shake + 轻触；长按文件菜单；错误卡片。详细归 06/90。
- **失败 / 降级**: 主机不可达 → 重试/手动 IP；认证失败 → 重新输入；guest 拒绝 → 提示需账号；签名不匹配 → 不降级（安全优先）；共享不存在 → 返回列表；权限不足 → 只读提示；吞吐不足 → 降码率/预取；投屏 → LAN 代理。
- **性能预算**: 目录 100 项 ≤500ms（LAN，D）；4GB 文件 seek ≤2s；顺序读 ≥60MB/s（1GbE，D，未验收）；SMB signing CPU ≤10%；内存 ≤32MB；无 ANR。
- **测试与验收**: E：NAPI mock、目录树、错误字符串映射、取消；CVE-2025-57632 PoC/ASan SMB PDU fuzz。D：Samba（SMB2/3、signing、seal）、Windows Server、macOS；NTLMv2；guest 拒绝；4GB/Unicode/长路径/符号链接；100 次 seek；1.2x/1% 丢包；服务器重启；8h。通过：浏览/播放/seek；无凭据泄漏；吞吐达预算；G-E2 门禁 OPEN（见 `docs/GATES.md`），SHA256/上游 diff/PoC/ASan fuzz 未齐备前 SMB 保持禁用。
- **风险 / Spike**: (a) 无真机，吞吐/延迟未验收（P0）；(b) Kerberos 与真实服务端的 seal 协商待验证；(c) 生产 HAP 的 libsmb2 接入和 16KB 页运行行为待验；(d) SMB 小块读放大；(e) 签名/seal 性能；(f) 凭据/URL 泄漏；(g) LGPL 合规；(h) CVE-2025-57632 覆盖未验证（G-E2 OPEN，见 `docs/GATES.md`）。

### N-10 DLNA / UPnP 发现 / 浏览 / 播放

- **优先级 / 里程碑**: P1 · M2
- **验收等级**: D（真机组播/设备兼容；模拟器组播不可靠）
- **用户行为**: 打开“局域网媒体服务器” → 自动发现 DLNA MediaServer（或手动输入描述 URL）→ 浏览容器/条目 → 播放；显示设备名/类型；刷新/停止；错误提示“未发现设备/服务器拒绝/URL 不可达”；不显示未知来源的任意 URL。
- **实现方案**:
  - **发现**：`MulticastSocket` 绑定 `0.0.0.0:0`，`addMembership(239.255.255.250:1900)`，`setMulticastTTL(2–4)`，`setLoopbackMode(false)`；发送 `M-SEARCH * HTTP/1.1`，`HOST: 239.255.255.250:1900`，`MAN: "ssdp:discover"`，`MX: 2`，`ST: urn:schemas-upnp-org:device:MediaServer:1`（或 `ssdp:all` 仅一次）；接收 unicast 响应，解析 `LOCATION/USN/ST/CACHE-CONTROL`；限速 1 次/2s、最多 3 次；页面离开即停止。
  - **描述**：`http` GET `LOCATION`（默认仅 http；https 仅在证书可校验时可选；仅私有/链路本地地址；不跟随跨主机重定向；大小 ≤1MB）；**先字节级预扫描拒 DOCTYPE/ENTITY/XInclude，再解析** `<device><serviceList>` 找 `ContentDirectory` 的 `controlURL`；`controlURL` 相对 `LOCATION` 解析，必须同 host。
  - **浏览**：POST `controlURL`，`SOAPACTION: "urn:schemas-upnp-org:service:ContentDirectory:1#Browse"`，`Content-Type: text/xml; charset="utf-8"`，body `Browse(ObjectID, BrowseFlag=BrowseDirectChildren, Filter=*, StartingIndex, RequestedCount=200, SortCriteria="")`；解析 SOAP `Result` 内的 DIDL-Lite；容器递归/分页；`res` URL 相对解析。
  - **播放**：`res` URL 交 A；DLNA headers `getcontentFeatures.dlna.org: 1`、`transferMode.dlna.org: Streaming` 通过 `createMediaSourceWithUrl` headers 传；若服务器要求 `TimeSeekRange.dlna.org` 做 seek，A 不支持自定义 seek 头，标“seek 降级”。
- **HarmonyOS API**:
  - `socket.constructMulticastSocketInstance()` @11；`bind` @7；`addMembership/dropMembership` @11；`setMulticastTTL/getMulticastTTL` @11；`setLoopbackMode/getLoopbackMode` @11；`on('message')` @7；`getSocketFd` @23；`setReuseAddress` @26。
  - `http.createHttp/request` @6；`header` @6；`maxLimit` @11；`maxRedirects` @23（API20 用默认/手动不跟随）。
  - `@ohos.xml` @8/14；`AVPlayer`/`createMediaSourceWithUrl` @12。
  - 权限：`INTERNET`；`GET_NETWORK_INFO`（判断 Wi-Fi/以太网）；组播可能受设备/路由器 AP 隔离影响。
  - 错误：socket 201/401/2301022/2301088/2301098；HTTP 2300xxx；SOAP 500 + UPnPError（701 No such object、402、501）；播放 5411xxx。
- **最佳实践**: SSDP 响应不可信：只接受 `LOCATION` 为 `http://` 且 host 在 RFC1918/链路本地/ULA 范围；禁止 `file://`/`ftp://`/公网；限制 64 台设备；**XML 先字节级预扫描拒 `<!DOCTYPE`/`<!ENTITY`/XInclude，再 `supportDoctype:false`**、实体不展开、响应 ≤1MB、深度 ≤8；DIDL `res` URL 必须同源/在设备 host 下，防 SSRF；不实现 SSDP server/renderer（P2 C-15）；不响应 M-SEARCH；日志脱敏（不打印完整 URL token）。
- **最新特性**: API23 `getSocketFd` 可用于 native 组播优化；API26 `setReuseAddress` 解决端口占用；无官方 UPnP API。降级：组播失败 → 手动输入描述 URL/设备 IP；API20 无 fd/reuse，仍可纯 ArkTS。
- **动效 / 视觉 / 触觉**: 设备卡片 200ms 淡入/80ms stagger；扫描进度环 800ms 旋转；发现 0 台 1.5s 后显示“手动添加”；长按设备 100ms scale + 轻触；错误卡片。详细归 06/90。
- **失败 / 降级**: 无设备 → 手动 URL；LOCATION 非私有 → 丢弃；描述解析失败 → 跳过；SOAP 701 → 刷新容器；SOAP 500 → 显示服务器错误；res URL 不可达 → 错误；无 seek → 降级；组播被 AP 隔离 → 提示检查网络。
- **性能预算**: 发现 80% 设备 ≤3s；浏览 200 项 ≤1s；播放首帧 ≤3s；内存 ≤16MB；SSDP 包处理 <5ms/包；不持续后台扫描。
- **测试与验收**: E：mock SSDP/SOAP/DIDL、XML 实体攻击、LOCATION 公网/重定向、相对 URL、701。D：MiniDLNA、Jellyfin DLNA、Windows Media Player、Samsung/LG TV（若可用）；1000 项容器；中文/空格；seek；1.2x/1% 丢包；AP 隔离。通过：发现/浏览/播放；无 SSRF/XXE；无持续组播。
- **风险 / Spike**: (a) 模拟器/真机组播不确定（D）；(b) 无官方 UPnP，协议兼容性长尾；(c) SSRF/XXE/SSDP 放大（与 X-09/X-13 共担）；(d) 设备伪造；(e) DLNA seek 头 A 不支持；(f) 部分服务器要求 `User-Agent`/DLNA 头。

### N-11 FTP / SFTP

- **优先级 / 里程碑**: **P2 · M3（能力探测；删除 M2 承诺）**。原因：构建基线 `--disable-ftp --without-libssh2`/`CURL_DISABLE_FTP/SFTP`，libssh2 未进 pin/SBOM/NOTICE；按现有配置不可交付。若未来恢复，需单独立项、重新做威胁模型/CVE/许可证评审。
- **验收等级**: C（能力依赖；不默认构建、不默认开启；仅设计/探测）
- **用户行为**: 添加 FTP/FTPS/SFTP；输入 host/port/路径/用户/密码，SFTP 可选私钥文件+口令；浏览目录；播放；seek；FTP 明文时红色警告并要求显式开启；SFTP 首次连接显示主机密钥指纹，用户确认后 pinned；错误区分证书/主机密钥/认证/超时。
- **实现方案（默认不构建，仅保留设计以备未来评审）**:
  - **FTP/FTPS**：需要 libcurl 启用 FTP；当前构建明确 `--disable-ftp`/`CURL_DISABLE_FTP`。若未来启用：`CURLOPT_URL`、`CURLOPT_USERPWD`、`CURLOPT_FTP_SSL=CURLUSESSL_ALL`、`CURLOPT_SSL_VERIFYPEER/HOST`、被动模式、`RESUME_FROM_LARGE`、MLSD/LIST；明文 FTP 默认禁用。不得在未修改构建与威胁模型前把入口暴露给用户。
  - **SFTP**：需要 libcurl + libssh2；当前未 pin、未进 SBOM/NOTICE、`--without-libssh2`。若未来启用：主机密钥强制校验、私钥沙箱化、密钥口令进 Asset；禁止 `StrictHostKeyChecking=no`。
  - **播放**：未来只能走 Engine C；A 不支持 ftp/sftp；投屏走 LAN 代理。**M2 不实现、不承诺、不显示入口**。
  - **NFS**：不在本条，见 N-12。
- **HarmonyOS API**:
  - 无系统 FTP/SFTP API；native libcurl/libssh2；`ohos.permission.INTERNET`；私钥文件用 DocumentViewPicker 选择后复制到沙箱/只读句柄；口令/密钥口令 Asset Store。
  - 错误：libcurl `CURLE_*`（无法解析/连接/SSL/认证/超时/部分文件）+ 自定义映射；A 路径映射 5411xxx。
- **最佳实践**: FTPS 默认；证书校验不可关闭（自签名 CA 需用户导入并确认）；SFTP 主机密钥必须校验，禁止 `StrictHostKeyChecking=no`；只被动模式；UTF-8（`OPTS UTF8 ON`）；路径规范化；目录 200 项上限；下载/播放限速/并发 1–2；不记录口令；私钥权限最小化；FTP 匿名默认禁用。
- **最新特性**: 无 OS 新 API；**当前构建不启用 FTP/SFTP**，入口在 M3 前隐藏。若未来启用，FTPS 失败不得降级到明文，SFTP 主机密钥失败不得跳过；A 路径失败 → Engine C。
- **动效 / 视觉 / 触觉**: 连接表单；明文 FTP 红色警告卡；主机密钥指纹等宽字体展示；连接进度 800ms；错误 shake + 轻触。详细归 06/90。
- **失败 / 降级**: 证书错误 → 显示指纹/CA 导入；主机密钥变更 → 阻断并要求确认；认证失败 → 重输；超时 → 重试；目录解析失败 → 回退 LIST；播放失败 → Engine C；明文 FTP 未开启 → 提示。
- **性能预算**: 目录 200 项 ≤1s（LAN）；seek ≤2s；SFTP 顺序读 ≥20MB/s（D，未验收）；FTP ≥50MB/s（LAN，D）；内存 ≤32MB；无 ANR。
- **测试与验收**: **M2 不执行、不显示入口**。若未来恢复：E mock FTP 响应/LIST 解析/错误映射；D vsftpd（FTPS）、OpenSSH SFTP（密码/公钥）、FileZilla Server；4GB；Unicode/空格；100 次 seek；1.2x/1% 丢包；证书/主机密钥错误。通过：浏览/播放/seek；无明文凭据泄漏；主机密钥强制。
- **风险 / Spike**: (a) **与构建基线冲突（已裁决降 M3）**：libcurl `--disable-ftp`/`--without-libssh2`，libssh2 未进 pin/SBOM/NOTICE；(b) 明文 FTP 风险（X-05）；(c) SFTP 主机密钥 UX 复杂；(d) 自签名 CA 导入；(e) 吞吐 D。恢复该功能必须修改 DECISIONS 并重做供应链评审。

### N-12 NFS

- **优先级 / 里程碑**: P2 · M3（实验，不承诺）
- **验收等级**: C（能力依赖；无系统挂载，需 libnfs）
- **用户行为**: 实验性入口：添加 `nfs://host/export`，浏览/播放；默认隐藏或在“实验功能”中；失败提示“当前设备/构建不支持 NFS”；不做系统级挂载。
- **实现方案**: libnfs（LGPL-2.1）交叉编译，NAPI：`nfs_init_context` → `nfs_mount` → `nfs_opendir/readdir` / `nfs_open` / `nfs_pread` / `nfs_lseek`；Engine C AVIO；只读；NFSv3（portmapper 111 + 2049）/NFSv4（2049）；AUTH_SYS；无 Kerberos（sec=krb5 不支持）。不做系统 mount；不写文件；不承诺性能。
- **HarmonyOS API**:
  - 无系统 NFS API；native POSIX socket；`INTERNET`；libnfs。
  - 错误：libnfs `nfs_get_error`；超时/权限/端口不可达。
- **最佳实践**: 只读；UID/GID 映射由用户填写；不做 root squash 绕过；目录 200 项上限；超时 5s/10s；端口 2049 可能被防火墙阻断；不默认启用。
- **最新特性**: N/A；无 OS 新 API。降级：不可用 → 隐藏；失败 → 提示。
- **动效 / 视觉 / 触觉**: 实验功能标签；错误卡片；N/A 其他。
- **失败 / 降级**: 端口/权限/协议失败 → 不承诺；回退无（或提示 SMB/WebDAV）。
- **性能预算**: 未验收（D/C）；顺序读目标 ≥30MB/s（LAN）；seek ≤3s；内存 ≤32MB。
- **测试与验收**: E：mock；D/C：NFS-Ganesha/TrueNAS；NFSv3/v4；1.2x；4GB；seek；8h。通过：只读浏览/播放；无写操作。
- **风险 / Spike**: (a) libnfs 在 OHOS 的构建/可用性（实验风险，不阻塞 M2）；(b) Kerberos 不支持；(c) 端口/防火墙；(d) 许可证；(e) 不承诺，避免范围膨胀。

### N-13 RTSP

- **优先级 / 里程碑**: P1 · **M3（ADR-006 门禁；M2 不交付）**：M2 只构建/发布 base FFmpeg，RTSP 不进入 M2；恢复条件见 DECISIONS ADR-006 与 CVE-2026-107696 闭环证据。
- **验收等级**: D（真机 IP 摄像头/mediamtx；低延迟/重连/长稳未验收）
- **用户行为**: 添加 `rtsp://...`；播放直播；显示 LIVE；可暂停/恢复（若服务器支持）；无 seek/总时长；低延迟模式开关；断流自动重连；认证失败提示；H.265/音频不支持时明确提示。
- **实现方案**: Engine C：FFmpeg `avformat_open_input`（RTSP demuxer）+ 自定义 `AVIOContext`（或 FFmpeg 原生 RTSP 协议）+ OHCodec 硬解。默认 `rtsp_transport=tcp`（RTP/RTCP interleaved），UDP 可选；`fflags=nobuffer`、`flags=low_delay`、`max_delay=500000`、`reorder_queue_size`、`buffer_size`、`rw_timeout`/`timeout`；`rtsp_flags=prefer_tcp`；`allowed_media_types=video+audio`；keepalive（OPTIONS/GET_PARAMETER）30s；认证 Basic/Digest 由 FFmpeg 处理。A/V 同步用 RTCP SR；无 SR 用到达时间；音频时钟为主，视频迟到丢帧。
  - **构建约束（已裁决）**：M2 不构建 net 变体，RTSP 不进入 M2 发布；本条保留为 M3/能力探测设计。若未来恢复，必须先证明 pin 版本修复 CVE-2026-107696 或自研协议层，并实现重定向 ≤2 跳/超时/取消/URL 校验/ASan fuzz；不得直接启用 `--enable-network` 作为默认。
- **HarmonyOS API**:
  - 无系统 RTSP API；native POSIX socket；`INTERNET`；FFmpeg；OHCodec `OH_VideoDecoder_*`；音频 OHAudio。
  - 错误：FFmpeg `AVERROR_*`（ETIMEDOUT/ECONNREFUSED/401/404/EPIPE）+ 自定义；A 路径映射 5411xxx（若走代理）。
- **最佳实践**: TCP interleaved 优先（NAT/丢包友好）；UDP 仅在 LAN 且用户开启；超时 5s 连接/10s 读；重连退避 0.5/1/2/4/8s，最多 5 次；重连后重建解码器/时钟；低延迟模式关闭大缓冲，但保留 200–500ms 抖动缓冲；不要 seek；凭证不写日志；**RTSP URL userinfo 必须拒绝/剥离，凭据只放协议字段；默认仅 LAN + 用户确认 + 明文警告；`rtsps` 不支持，UI 不得宣称 TLS**；8h soak。
- **最新特性**: 无 OS 新 API；API20 native 可用；6.1/7 无专用 RTSP。降级：TCP 失败 → UDP（若开启）；UDP 失败 → 错误；低延迟失败 → 标准缓冲；硬解失败 → 软解（Engine C 内）。
- **动效 / 视觉 / 触觉**: LIVE 标识；重连 banner 250ms；低延迟开关；错误卡片；无花哨动效。详细归 06/90。
- **失败 / 降级**: 401/403 → 凭据；404 → 路径；超时 → 重试/换传输；RTP 丢包 → 抖动缓冲/重连；编码不支持 → 提示；音频不支持 → 静音播放/提示；网络切换 → 重连。
- **性能预算**: 首帧 ≤2s LAN；延迟 TCP 0.5–1.5s（D，未验收）；重连 ≤5s；1% 丢包无可见花屏（目标）；8h 内存增长 <10%；CPU 硬解 ≤10%。
- **测试与验收**: E：mock RTSP/SDP、错误映射、重连状态机。D：mediamtx、IP 摄像头（H.264/H.265）、TCP/UDP、Basic/Digest、1.2x/1%/50ms、8h、20 次重连、Wi-Fi 漫游。通过：首帧/延迟/重连达预算；无崩溃/泄漏。
- **风险 / Spike**: (a) **FFmpeg network 构建冲突与 CVE-2026-107696（P0）**：M2 不交付 RTSP；恢复需书面裁决 + 重定向上限/超时/URL 校验/fuzz 证据；(b) 低延迟/抖动无真机数据（P0 证据缺口）；(c) 摄像头兼容性长尾（SDP/私有时长/音频）；(d) UDP 防火墙/NAT；(e) 长稳/内存；(f) 明文传输/凭据泄露（默认仅 LAN+确认+警告）。

### N-14 RTMP

- **优先级 / 里程碑**: P2 · M3（种子 P1/M2 与架构基线冲突，按基线 P2；记录于 DECISIONS）
- **验收等级**: C（能力依赖；默认不做）
- **用户行为**: 可选实验入口：播放 `rtmp://`/`rtmps://` 直播；无 seek；不做推流/录制；默认隐藏；不支持时明确提示。
- **实现方案**: Engine C FFmpeg RTMP 协议（play only）**仅在未来 net 变体裁决通过后**；`rtmp_live=live`；`timeout`；**`rtmps` 需要 FFmpeg TLS，本项目 M2 不启用，故不得宣称 rtmps 支持**；不实现 publish；不做 DRM；不默认打包/不默认开启。M2 base 构建下 RTMP 不可用，UI 明确“暂不支持”。
- **HarmonyOS API**: 无系统 RTMP API；FFmpeg；`INTERNET`；native socket。
- **最佳实践**: 默认关闭；URL token 脱敏；超时/重连；不记录流密钥；仅用户显式输入；不做后台常驻。
- **最新特性**: N/A；无 OS 新 API。
- **动效 / 视觉 / 触觉**: 实验标签；N/A。
- **失败 / 降级**: 失败 → 提示“不支持/未启用”；无回退（或建议 HLS/HTTP-FLV）。
- **性能预算**: 首帧 ≤3s（D，未验收）；延迟 2–5s；内存 ≤32MB。
- **测试与验收**: E：入口隐藏/不支持提示/不误路由到 A；D/C：SRS/nginx-rtmp、1h、重连。通过：可播/可重连（若启用）；未启用时明确提示。
- **风险 / Spike**: 低价值/高成本；明文/流密钥；FFmpeg 构建；范围冲突（P2 已裁决）。

### N-15 云盘

- **优先级 / 里程碑**: P2 · M3
- **验收等级**: C（各云 OAuth/限流/隐私；不承诺）
- **用户行为**: 连接云盘账号 → 浏览/搜索 → 播放；token 过期提示重新授权；限流/会员限制提示；不上传/不删除；不绕过 DRM/会员。
- **实现方案**: ArkTS OAuth2 Authorization Code + PKCE（系统浏览器/自定义 Tab），redirect URI 用应用 scheme；token 存 Asset Store；provider API 浏览/取直链；播放 URL 交 A（headers/Range）；直链过期则刷新；不做网页抓取/逆向。云盘 API 差异大，按 provider 适配器隔离。
- **HarmonyOS API**: `http` @6；`@ohos.app.ability.common` 启动浏览器；深链/URI 校验（X-12）；`INTERNET`；Asset Store。
- **最佳实践**: 最小 scope；PKCE；state 防 CSRF；token 不落日志/URL；刷新令牌轮换；限流退避；隐私政策；用户可撤销；不共享账号。
- **最新特性**: N/A。
- **动效 / 视觉 / 触觉**: 授权页/加载/错误；归 06。
- **失败 / 降级**: token 过期 → 重新授权；限流 → 退避；直链过期 → 刷新；API 变更 → 禁用该 provider；无回退。
- **性能预算**: 浏览 ≤2s；播放同 HTTP；不承诺。
- **测试与验收**: E：mock OAuth/直链；C：单 provider 沙箱、token 刷新、限流。通过：授权/浏览/播放；无 token 泄漏。
- **风险 / Spike**: API 不稳定/合规/隐私；不承诺；M3。

### N-16 Plex / Emby / Jellyfin

- **优先级 / 里程碑**: P2 · M3
- **验收等级**: C（API/转码/鉴权；不承诺）
- **用户行为**: 添加服务器 URL，登录或 API token；浏览媒体库；播放（直连/转码）；字幕/音轨；显示服务器转码原因；token 失效提示。
- **实现方案**: ArkTS HTTP API：
  - Jellyfin/Emby：`/Users/AuthenticateByName`、`/Items`、`/Items/{id}/PlaybackInfo`、`/Videos/{id}/stream?static=true`、`/master.m3u8`；header `X-Emby-Token`/`Authorization: MediaBrowser ...`。
  - Plex：`/library/sections`、`/library/metadata/{id}/children`、`/video/{id}/...`；`X-Plex-Token`；`/:/transcode/...`。
  - 直连优先；转码用 HLS 交 A；字幕外挂/内嵌；DRM 不承诺。具体端点/字段随服务器版本变化，实装前以各自 OpenAPI/官方文档校验（本条为 P2 概要，未逐端点验证）。
- **HarmonyOS API**: `http` @6；`AVPlayer`；`MediaSourceLoader` @18（需要 header/认证时）；`INTERNET`；Asset Store。
- **最佳实践**: HTTPS；token 最小权限；直连优先（避免服务器转码 CPU）；设备 profile 如实上报（容器/编码/分辨率/HDR）；字幕/音轨按服务器能力；限流；不共享 token。
- **最新特性**: N/A。
- **动效 / 视觉 / 触觉**: 媒体库海报墙归 07/91；本条 N/A。
- **失败 / 降级**: 登录失败 → 重输；转码失败 → 直连/降分辨率；服务器不可达 → 重试；API 版本不兼容 → 提示；无 DRM。
- **性能预算**: 浏览 ≤1s；播放同 HTTP/HLS；不承诺。
- **测试与验收**: E：mock API；C：Jellyfin 10.9/Emby 4.8/Plex；直连/转码；4K；字幕。通过：浏览/播放；token 安全。
- **风险 / Spike**: API 变更；转码兼容；token；P2。

### N-17 IPTV / EPG

- **优先级 / 里程碑**: P2 · M3
- **验收等级**: C（M3U/XMLTV/直播/合规；不承诺）
- **用户行为**: 导入 M3U（本地/URL）→ 频道分组/搜索/收藏 → 播放直播；导入 XMLTV → 节目单/当前/下一节目；回看（若源支持）； parental lock（与隐私锁协同）；源失效提示。
- **实现方案**: ArkTS 流式解析 M3U（`#EXTM3U`、`#EXTINF:-1 tvg-id/tvg-logo/group-title`、URL；相对 URL 解析；`#EXTGRP`；catch-up `catchup-source`/`catchup-days`/`timeshift`）；XMLTV（`<tv><channel id><display-name>`、`<programme start="YYYYMMDDhhmmss +ZZZZ" stop channel>`；gzip；时区；按 `tvg-id` 匹配）；播放 HLS/HTTP-FLV/TS 交 A；回看 URL 模板替换；不做录制/PVR（Out）。10k 频道/50k 节目上限。
- **HarmonyOS API**: `http` @6；`@ohos.zlib` 解 gzip；`@ohos.xml` @8/14；`createMediaSourceWithUrl` @12；`AVPlayer`；`INTERNET`；DocumentViewPicker/沙箱。
- **最佳实践**: 流式解析避免 OOM；URL scheme 只允许 http/https；相对 URL 解析；去重（tvg-id+name）；时区规范化；EPG 窗口 7 天；不内置任何频道源（合规）；用户自担内容合法性；token 脱敏；parental lock。
- **最新特性**: N/A。
- **动效 / 视觉 / 触觉**: 频道列表/EPG 时间轴归 06/07；本条 N/A。
- **失败 / 降级**: M3U 解析失败 → 行号错误；源失效 → 标记；EPG 失败 → 仅频道；回看失败 → 直播；无录播。
- **性能预算**: 10k 频道解析 <2s；50k 节目 <3s；内存 <80MB；EPG 滚动 60fps。
- **测试与验收**: E：M3U/XMLTV 样例、相对 URL、时区、Unicode、10k。C：公开 IPTV 源、回看、 parental lock。通过：解析/播放/EPG；无 OOM。
- **风险 / Spike**: 内容合法性/版权；源质量；XMLTV 时区；SSRF；P2。

### N-18 网络诊断 / 测速 / 日志

- **优先级 / 里程碑**: P1 · M2
- **验收等级**: E（模拟器可验 UI/结果/脱敏）
- **用户行为**: “网络诊断”页显示当前网络类型/接口/IP/DNS/代理；一键测试：DNS、TCP RTT、HTTP（HEAD/Range）、TLS 证书、吞吐（1MB/5MB）、AVPlayer 错误码解释；结果分级（正常/慢/失败）；可复制/导出诊断 JSON；不自动上传；隐私脱敏。
- **实现方案**: ArkTS：
  - 网络状态：`connection.getDefaultNet` + `getNetCapabilities`（`NET_CAPABILITY_INTERNET=12`、`VALIDATED=16`、`NOT_VPN=15`、`NOT_METERED=11`；`bearerTypes` Wi-Fi=1/蜂窝=0/以太网=3）+ `getConnectionProperties`（`interfaceName/domains/linkAddresses/dnses/routes/mtu`；`isIPv4LinkValid/isIPv6LinkValid` @24）。
  - DNS：`getAddressesByName(host)` 计时。
  - TCP RTT：`TCPSocket.connect({address, timeout:5000})`，记录 connect 时间；无 ICMP ping API，不用 raw socket。
  - HTTP：`requestInStream` + `performanceTiming`（dns/tcp/tls/firstSend/firstReceive/totalFinish/redirect）；`responseCode/header`；Range 探测。
  - TLS：`networkSecurity.certVerification`（@11，需证书 PEM/DER）或 `verifyCertChain` @26；HTTP 响应头不直接给对端证书，`HttpResponse.connectionExtraInfo` @24 只给 TLS 版本/套件/地址（是否暴露证书待验证）；`isCleartextPermitted` @18。
  - 吞吐：`requestInStream` 1–5MB，统计 bytes/时间；`statistics.getIfaceRxBytes/TxBytes` 前后差值交叉验证；`getSockfdRxBytes` @11 可选。
  - 错误解释：5411xxx/2300xxx 映射表（见 5.6）。
- **HarmonyOS API**:
  - `connection.getDefaultNet/getAllNets/getNetCapabilities/getConnectionProperties/getAddressesByName/getDefaultHttpProxy` @8/10；`createNetConnection` @8。
  - `statistics.getIfaceRxBytes/TxBytes` @10；`getSockfdRxBytes/getSockfdTxBytes` @11；避免 `getUidRxBytes`（需 `GET_NETWORK_STATS`，system_basic @26）。
  - `http.performanceTiming` @11；`http.requestInStream` @10；`HttpResponse.connectionExtraInfo` @24（HTTP 版本/TLS 版本/套件/地址）；`networkSecurity.certVerification` @11/`isCleartextPermitted` @18/`verifyCertChain` @26。
  - `socket.TCPSocket` @7/`TCPConnectOptions.timeout` @7（默认 5000）。
  - 权限：`INTERNET`、`GET_NETWORK_INFO`；不申请 `GET_NETWORK_STATS`。
  - 错误：201/401、2100002/2100003（连接服务）、2300xxx、5411xxx。
- **最佳实践**: 所有测试有超时（DNS 5s/TCP 5s/HTTP 8s/吞吐 15s）；结果缓存 10 分钟；导出 JSON 只含 host 的 hash/脱敏 URL（去掉 userinfo/query token）、IP 可保留但提示隐私；不自动上传；用户点击才测；低电量/蜂窝下提示流量；不测第三方 URL 除非用户输入；日志 `%{private}`；Release 关 debug。
- **最新特性**: API18 明文检查；API26 `ValidationCallback`/`verifyCertChain` 可做证书链诊断；API20 无这些，降级为基础 TLS 错误码。HDS 不适用。
- **动效 / 视觉 / 触觉**: 测试进度环 800ms/阶段切换 200ms；结果卡 200ms 淡入；失败项红色；复制成功轻触；无过度动效。详细归 06/90。
- **失败 / 降级**: 单项失败不阻塞其他项；权限拒绝 → 提示只显示基础；无网络 → 全部“未测试”；吞吐样本太小 → 标“估算”；导出失败 → 复制到剪贴板。
- **性能预算**: 全套 ≤10s（不含吞吐 15s）；UI 不卡；内存 <8MB；日志 <1MB/次；导出 <2s。
- **测试与验收**: E：飞行模式、Wi-Fi only、DNS 失败、captive portal、代理、IPv6、404、慢速、1.2x/1%/50ms；脱敏检查。D：蜂窝/Wi-Fi 切换、VPN、企业代理、真实 NAS。通过：结果分类正确；无隐私泄漏；无 ANR。
- **风险 / Spike**: (a) 无 ICMP ping API，只能 TCP/HTTP 近似；(b) `getConnectionProperties` 字段/权限待真机；(c) 吞吐估算受缓存/代理影响；(d) 诊断导出隐私；(e) 错误码版本差异。

## 5. 横向专题

### 5.1 认证矩阵

| 认证 | 传输 | 实现位置 | AVPlayer 直连 | 备注 |
|---|---|---|---|---|
| Basic | HTTP/WebDAV | `Authorization: Basic` header | 是（静态 header） | 仅 HTTPS 或显式警告；Base64 不是加密 |
| Digest | HTTP/WebDAV | `HttpRequestOptions.serverAuthentication` @18 / libcurl / loader | **否** | 挑战应答；AVPlayer 不能 |
| NTLM (HTTP/WebDAV) | HTTP | `serverAuthentication` @18（`authenticationType:'ntlm'`）/ libcurl | **否** | Windows IIS；禁 NTLMv1 |
| Bearer | HTTP/WebDAV/云盘/媒体服务器 | `Authorization: Bearer` header | 是 | token 存 Asset Store；日志脱敏 |
| SMB NTLMv2 | SMB2/3 | libsmb2 内置 NTLMSSP | 经 Engine C/loader/代理 | signing required；禁 guest/NTLMv1 |
| SMB Kerberos | SMB2/3 | libsmb2 + libkrb5（未构建） | 否 | C/待验证；`sec=krb5` |
| SFTP 密码/公钥 | SSH | **不启用（N-11 P2/M3）**；未来 libcurl+libssh2 | 否 | 构建未 pin libssh2；恢复需单独评审 |
| RTSP Basic/Digest | RTSP | FFmpeg（**仅 net 变体，M2 不构建**） | 否（M2） | 凭据 Asset Store；不写日志；默认 M3 |
| DLNA | HTTP | 无 | 是 | 无认证；仅 LAN |
| FTP/FTPS | FTP | **不启用（N-11 P2/M3）** | 否 | 构建 `--disable-ftp`；恢复需单独评审 |
| NFS AUTH_SYS | NFS | libnfs | 经 Engine C | 无 Kerberos；不承诺 |

**原则**：认证信息只放 header/协议字段，不放 URL；必须落盘时只进 Asset Store Kit；日志/诊断/崩溃报告统一脱敏；401/407 区分“凭据错误”和“代理认证”。

### 5.2 Range / seek / 缓存 / 重连 / 超时状态机

```
Idle → Probing(HTTP HEAD/Range; 5s/8s) → Preparing(AVPlayer setMediaSource+prepare)
  → Ready → Playing ⇄ Paused
  → Buffering(underflow) → Playing
  → Reconnecting(netLost / 5411002/5411003/5411004) → Preparing(seek lastPos) → Playing
  → Error(non-retryable 403/404/DRM/5400106) → Idle(用户重试/换源)
```

- **VOD**：保留位置；重连后 seek；Range 不支持则 seek 失败回退关键帧/0；缓存只做元数据。
- **直播**：不保留旧位置；重连回直播边缘；不显示总时长；`preferredBufferDurationForPlaying` 2–4s。
- **超时**：AVPlayer 无公开超时；预检 5s/8s；播放阶段依赖内置重试（30s/10 次）；应用层只在 `on('error')` 后重试。
- **缓存**：`enableOfflineCache` @23 待验证；应用层不重复缓存媒体分片；清单/字幕/EPG 可缓存。
- **seek 模式**：默认 `SEEK_PREV_SYNC`；拖动预览 `SEEK_CLOSEST`；连续拖动 `SEEK_CONTINUOUS`（先 `isSeekContinuousSupported`）；结束 `seek(-1, SEEK_CONTINUOUS)`。

### 5.3 URL / headers 安全

- scheme allowlist：网络播放 `http/https`；协议入口按功能单独允许 `smb/rtsp/rtmp/ftp/sftp/nfs`；拒绝 `file/data/javascript/blob`。
- URL 规范化：小写 scheme/host、去默认端口、去 fragment、保留必要 query；显示时去 userinfo；长度 ≤8KB；IDN punycode。
- header 校验：名称 RFC token；值禁 CR/LF/NUL；禁止覆盖 `Host/Content-Length/Connection/Transfer-Encoding/Range`；`Cookie/Authorization/X-Api-Key` 默认不持久化；持久化进 Asset Store。
- 重定向：预检 `http` 用 `maxRedirects:5` @23；AVPlayer 的重定向上限未公开、不可配置，播放阶段以实际行为/最终 URL 为准；跨 scheme 降级（https→http）拒绝；跨 host 需要用户确认；记录最终 URL。
- SSRF：所有“服务器返回的 URL”（WebDAV href、DLNA LOCATION/res、M3U 频道、EPG）必须做 scheme/host 校验；禁止访问 loopback/云元数据/公网任意地址；仅允许用户配置的 LAN 根。
- 日志：URL 只记录 scheme+host+path hash；token/query 用 `%{private}` 或直接不打印；诊断导出前二次脱敏。

### 5.4 局域网代理边界（与 C-12 / X-08 的分工）

本域只定义“哪些网络源需要代理、代理如何读字节”，**token/TTL/绑定网卡/路径规范化/Range/并发/结束即停的完整安全设计归 09 的 C-12 与 11 的 X-08**，不在此重复实现细节。

- 需要代理：投屏 `mediaUri`（本地/鉴权/SMB/WebDAV Digest/SFTP/NFS）；AVPlayer 无法直连的 TLS/认证源。
- 不需要代理：HTTP/HTTPS/HLS/DASH/HTTP-FLV 的普通公网源；Basic/Bearer header 可直连。
- 代理职责：把后端（SMB/WebDAV/本地文件；FTP/SFTP/NFS 未启用）字节流转换为 HTTP `206/Content-Range`；支持 `HEAD`/`GET`/`Range`；不暴露后端凭据；**投屏代理只绑定具体 LAN IP**；随机 token；**TTL 硬上限 2h、空闲 90s**；allowlist 到单 assetId；路径 `/s/<token>/<assetId>/<sanitized-name>`；路径规范化；每 token 4/全局活动 4/socket 硬顶 16（并发/CPU 常量以 93 F-01/F-02/F-03/F-08 为唯一源；G-T10 OPEN，见 `docs/GATES.md`）；结束即停。**本地回环消费**（若需要）另开仅 `127.0.0.1` 的 listener，不复用投屏监听。
- 禁止：通用正向代理、任意 URL 代理、公网监听、无 token、重定向到外部、把 SMB 密码回显给客户端。
- 与 MediaSourceLoader 二选一：A 播放优先 loader（不开端口、攻击面小）；投屏必须代理（renderer 只能 HTTP）。

### 5.5 网络条件测试（1.2x 码率 / 1% 丢包 / 50ms 抖动）

- **基准环境**：PC 作为 Linux 路由器/热点（或 VM）。限速与丢包用同一 HTB/TBF+netem 树（或 ifb 入向整形），不要在同一 root 重复 `tc qdisc add` 互相覆盖：
  - 限速：`tc qdisc add dev eth0 root handle 1: tbf rate <1.2×媒体码率> burst 32k latency 400ms`
  - 丢包/抖动（挂在限速 qdisc 下）：`tc qdisc add dev eth0 parent 1:1 handle 10: netem delay 50ms 20ms loss 1%`
  - 场景：1.2x 带宽、1.0x、0.8x；0/1/5% 丢包；50/200ms 抖动；断网 10s；DNS 故障；服务器 500/404；重定向循环。
- **片源**：1080p30 H.264 8Mbps、4K60 HEVC 40Mbps、HLS 多码率、DASH 多码率、HTTP-FLV 直播、RTSP 1080p25、SMB 4K 文件。
- **指标**：首帧时间（prepare→startRenderFrame）、seek 延迟、rebuffer 次数/时长、ABR 切换次数/时间、A/V drift、错误码、内存/CPU、重连次数。
- **阈值**：1.2x 带宽下 rebuffer <1%；1% 丢包不致命；5% 丢包降码率/提示；50ms 抖动 TCP 稳定；断网 10s 可恢复；404/403 不重试；8h 内存增长 <10%。
- **模拟器**：只做 1080p30 H.264 软解功能；HLS 点播、DASH MPD 解析/拒绝/错误路径、Range；DASH VOD 实播需目标设备证据；不做吞吐/直播延迟结论。真机 D 才可签收。
- **工具**：`hdc shell hilog`、SmartPerf/hitrace、`http.performanceTiming`、`statistics`、AVPlayer 事件时间戳、Wireshark 抓包（验证 headers 透传/Range/SSDP）。

### 5.6 错误码映射（用户文案）

| 来源 | 错误码 | 文案/动作 |
|---|---|---|
| HTTP | 201 | 无网络权限；检查 module.json5 `INTERNET` |
| HTTP | 2300006/5411001 | 域名解析失败；检查 URL/DNS |
| HTTP/AVPlayer | 2300007/5411002 | 连接超时；重试/换网络 |
| HTTP/AVPlayer | 2300028/5400104 | 超时；重试 |
| HTTP | 2300997/5411012(@23) | 明文 HTTP 被禁；改 HTTPS，或在 ADR-004 允许的 LAN 域内配置 `domainSettings`；不能按 LAN IP 放行时功能不可用，不退回全局明文 |
| HTTP | 2300998 | 域名不允许；检查 network_config |
| HTTP/AVPlayer | 2300060/5411010 | 证书不受信任；自签名需 loader/代理 |
| HTTP/AVPlayer | 2300077/5411009 | CA/SSL 失败；检查证书链 |
| HTTP | 2300094 | 认证失败；重输凭据 |
| AVPlayer | 5411003 | 网络异常；重试 |
| AVPlayer | 5411004 | 网络不可用；等待/提示 |
| AVPlayer | 5411005 | 无权限；检查权限/URL |
| AVPlayer | 5411006 | 请求被拒；检查防盗链/服务器 |
| AVPlayer | 5411007 | 资源不存在；404 |
| AVPlayer | 5411011 | 协议/请求不支持；换协议/引擎 |
| AVPlayer | 5400106 | 容器/编码不支持；Engine B/C 或提示 |
| AVPlayer | 5400102 | 状态不允许；修状态机 |
| AVPlayer | 5400105 | 服务死亡；重建 |
| AVPlayer | 5410002 | 连续 seek 不支持；普通 seek |

## 6. 自检与 Review

### 6.1 Inventory 覆盖

| ID | 覆盖 | 条目 |
|---|---|---|
| N-01 | 是 | HTTP/HTTPS 播放 |
| N-02 | 是 | HLS |
| N-03 | 是 | DASH |
| N-04 | 是 | HTTP-FLV |
| N-05 | 是 | 能力探测 + URL 历史/headers |
| N-06 | 是 | Range/seek/缓存/超时/重连 |
| N-07 | 是 | MediaSourceLoader |
| N-08 | 是 | WebDAV |
| N-09 | 是 | SMB |
| N-10 | 是 | DLNA/UPnP |
| N-11 | 是 | FTP/SFTP |
| N-12 | 是 | NFS |
| N-13 | 是 | RTSP |
| N-14 | 是 | RTMP（P2） |
| N-15 | 是 | 云盘（P2） |
| N-16 | 是 | Plex/Emby/Jellyfin（P2） |
| N-17 | 是 | IPTV/EPG（P2） |
| N-18 | 是 | 网络诊断 |

### 6.2 自审发现（本轮已修）

| # | 发现 | 级别 | 修正 |
|---|---|---|---|
| SELF-08-01 | 曾把 DASH 写成“支持边界完全未知” | P1 | SDK `createMediaSourceWithUrl` 注释明确列 DASH；官方矩阵 DASH 仅 VOD；改为“VOD 支持，直播不支持，完整特性待验证” |
| SELF-08-02 | 曾计划用 `@ohos.net.http` 做 WebDAV PROPFIND | P0 | `customMethod` @23，floor API20；改为 native libcurl 基线，API23+ lite |
| SELF-08-03 | 曾假设 AVPlayer 可配 CA/超时/代理 | P0 | d.ts 无这些 API；补 MediaSourceLoader/代理/Engine C 降级 |
| SELF-08-04 | 曾假设 HLS headers 透传分片 | P1 | 官方未承诺 + 社区实测仅首个 m3u8；改为需抓包/URL 签名/loader |
| SELF-08-05 | 错误码只写 5411012 | P1 | 5411012 @23；API20 映射 5411003/5400103，补 5.6 表 |
| SELF-08-06 | 应用层重试过密 | P1 | 官方内置 30s/10 次；改为错误后指数退避、最多 5 次 |
| SELF-08-07 | RTMP 优先级冲突 | P1 | 按架构基线 P2/M3；记录冲突 |
| SELF-08-08 | FFmpeg `--disable-network` 与 RTSP/RTMP 冲突 | P1 | 增加 Engine C network allowlist 构建 Spike；否则 RTSP 降 P2 |
| SELF-08-09 | NFS 被写成可支持 | P1 | 改为 C/不承诺；libnfs 可选 |
| SELF-08-10 | DLNA 以为有官方 UPnP API | P1 | 官方只有 AVSession/AVCastPicker；自定义 SSDP/SOAP；补安全 |

### 6.3 仍需独立 Review（按 README 第 5 节）

1. **技术准确性**：逐条对照 SDK 26 d.ts/头文件；重点 `MediaSourceLoader` 线程模型、`enableOfflineCache` 语义、HLS 视频轨 @24、`customMethod` @23、`serverAuthentication` @18。
2. **完备性**：N-01..N-18 全覆盖；认证/Range/代理/1.2x 测试有横向专题；P0/P1 均有验收。
3. **安全/合规**：WebDAV XML XXE、DLNA SSRF/SSDP 放大、SMB 凭据/签名、代理 token/TTL、LGPL/SBOM、明文 HTTP 政策。
4. **产品**：对照 OPlayer/MX/VLC/nPlayer/Infuse/Kodi 检查“添加网络源/浏览/重连/诊断”缺口。
5. **红队**：随机抽 30 项要求给出证据/API/验收；无法回答即打回。

### 6.4 未解决 / Spike 清单（必须在实现前关闭）

1. HLS 静态 headers 是否透传子播放列表/key/分片（抓包）。
2. DASH 完整特性边界：多 Period、CMAF、低延迟、字幕、DRM、`BaseURL`。
3. AVPlayer 是否支持 HLS AES-128（非 DRM Kit）。
4. `MediaSource.enableOfflineCache` 的存储位置/容量/淘汰。
5. Native `OH_AVMediaSourceLoader` @23 在 API20 设备不可用；ArkTS loader 性能是否足够；AVPlayer 是否接受 `smb://`/`ftp://` 等非 HTTP scheme 并回调 loader。
6. SMB `seal` 的精确 API/URL 参数；Kerberos 构建；吞吐/seek。
7. DLNA 组播在真机/模拟器的可用性；SSDP 兼容性。
8. RTSP 低延迟/重连/摄像头长尾；FFmpeg network 构建。
9. `network_config.json` 默认明文策略与唯一配置源（ADR-004 基线为 `cleartextTraffic=false`；SDK 注释提到默认放行 vs 论坛称默认拦截，待 G-E1 真机验证）。
10. AVPlayer 无 CA/DNS/代理/超时 API 的确认（是否存在未文档化接口）。
11. 云盘/Plex/Emby/Jellyfin/IPTV 的 API/合规（P2，未深入）。
12. 1.2x/1%/50ms 测试环境搭建与阈值校准。

### 6.5 本轮自审结论

- **覆盖**：N-01..N-18 共 18/18；每条的 12 个模板字段齐全（脚本计数 18×12）。
- **API 事实**：关键符号已对照本机 SDK 26 d.ts/头文件；不确定项均标“待验证/D/C”，未把社区结论写成官方承诺。
- **P0 阻断（进入实现前必须关闭）**：AVPlayer 无 CA/DNS/代理/超时配置导致的认证/TLS 源不可直连；WebDAV `customMethod` @23 与 API20 floor 冲突；HLS headers 不透传子请求；DASH 直播不支持且完整 DASH 边界未验证。
- **M1.5/M1-A 证据缺口**：HLS 直播延迟等 M1.5 项无真机数据前，M1.5/M1-A 不能签收。
- **M2/M3 证据缺口**：SMB/RTSP/DLNA/FTP/SFTP 吞吐、组播发现与 HTTP-FLV 直播低延迟属 M2/M3 门禁，不阻塞 M1.5/M1-A。
- **结论**：文档可提交独立 review；在 P0 阻断关闭前不得把 N-08/N-09/N-13 写成“已支持”，也不得用模拟器结果替代 D 验收。

## 7. 参考与证据来源

### 7.1 官方（第一优先级）

- Media Kit `MediaSource` / `AVPlayer` / `MediaSourceLoader` / 错误码：
  - https://developer.huawei.com/consumer/cn/doc/harmonyos-references/arkts-apis-media-mediasource
  - https://developer.huawei.com/consumer/cn/doc/harmonyos-references/arkts-apis-media-avplayer
  - https://developer.huawei.com/consumer/cn/doc/harmonyos-references/errorcode-media-V14
  - https://device.harmonyos.com/cn/docs/apiref/harmonyos-guides/streaming-media-playback-development-guide
  - https://device.harmonyos.com/cn/docs/apiref/harmonyos-guides/playback-url-setting-method
  - https://device.harmonyos.com/cn/docs/apiref/harmonyos-guides/avplayer-network-video
- 网络配置/明文 HTTP：
  - https://device.harmonyos.com/cn/docs/security/harmonyos-guides/network-connection-security-configuration
  - https://developer.huawei.com/consumer/cn/doc/HarmonyOS-Guides/remote-communication-preparations
- 投播/DLNA 官方能力边界：
  - https://developer.huawei.com/consumer/cn/doc/HarmonyOS-Guides/distributed-playback-guide
  - https://developer.huawei.com/consumer/cn/doc/doccenter-dev-faq/faqs-avsession-7
- 本机 SDK（API 26.0.0.105）：
  - `ets/api/@ohos.multimedia.media.d.ts`（`createMediaSourceWithUrl`、`MediaSourceLoader`、`setBitrate`、错误码）
  - `ets/api/@ohos.net.http.d.ts`（`customMethod`、`serverAuthentication`、`maxRedirects`、`caData`）
  - `ets/api/@ohos.net.socket.d.ts`（`MulticastSocket`、`TCPSocketServer`、`TLSSecureOptions`）
  - `ets/api/@ohos.net.connection.d.ts` / `@ohos.net.statistics.d.ts` / `@ohos.net.networkSecurity.d.ts`
  - `ets/api/@ohos.xml.d.ts` / `@ohos.url.d.ts` / `@ohos.zlib.d.ts`
  - `native/sysroot/usr/include/multimedia/player_framework/native_avsource.h`、`avmedia_source.h`、`native_averrors.h`
- 标准：
  - RFC 7233（Range）、RFC 4918（WebDAV）、RFC 8216（HLS）、ISO/IEC 23009-1（DASH）、RFC 2326（RTSP）、UPnP Device Architecture 1.1（SSDP/SOAP/DIDL）。

### 7.2 社区/第三方（仅补充，非权威）

- libsmb2：https://github.com/sahlberg/libsmb2（SMB2/3、signing/seal、NTLMSSP/Kerberos 构建选项）
- 华为开发者论坛“鸿蒙系统的 SMB 什么时候才能搞好”（说明无原生 SMB API，社区走 libsmb2）：https://developer.huawei.com/consumer/cn/forum/topic/0204225806906328339
- libnfs：https://github.com/sahlberg/libnfs
- libcurl：https://curl.se/libcurl/c/（FTP/FTPS/SFTP/Range/SSH host key）
- HarmonyOS 上 libsmb2 交叉编译实践：https://xyccstudio.cn/blog/%E9%B8%BF%E8%92%99/libsmb2
- AVPlayer HLS headers 仅首个 m3u8 携带的社区反馈：https://bbs.itying.com/topic/67a359a955a429007d7cef21
- 鸿蒙 DLNA 自定义 SSDP/SOAP 实践（社区）：https://harmonyosdev.csdn.net/6a586c1610ee7a33f28e0ee9.html
- ohpm SMB 客户端备选 `@ohos/smbj`（未选为主线，性能/可控性待评估）：https://ohpm.openharmony.cn/#/cn/detail/@ohos%2Fsmbj

> 社区结论（HLS headers、DLNA 组播、libsmb2 构建）必须真机抓包/压测复核后才能进入实现承诺；与本机 d.ts/官方文档冲突时，以本机 SDK 和官方文档为准。
