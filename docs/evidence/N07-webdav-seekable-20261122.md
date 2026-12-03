# N-07 鉴权 WebDAV 播放和定位

2026-11-22，**E 子范围 PASS_WITH_NOTES**。API 26 手机模拟器验证 Basic 鉴权 WebDAV 的可定位播放、已缓冲及未缓冲位置跳转，以及 AVPlayer 赋源后的单次回退。21 项主机检查通过，独立复核提出的三项问题均完成复核。

## 组合包

Hvigor 重建用时 16.376 秒，SDK 公共调试证书签名通过 `verify-app`。16:33 后在 `M0_Phone_Land`、API 26、x86_64 保数据覆盖安装。组合包包括 TMDB 更新。两 ABI 的原生库均为 `libcapability.so`，SMB 接入继续受门禁约束。[TMDB 记录](M2-tmdb.md) · [K-38 ABI 记录](K38-libsmb2-20261122.md)

| 产物 | 字节数 | SHA-256 |
| --- | ---: | --- |
| [未签名 HAP](artifacts/n07-15f8a91d-unsigned.hap) | 9,825,994 | `15f8a91dab41ce7a20e1ca14187ea71d2c3b591445fa0b370d90d7835e848d19` |
| [调试签名 HAP](artifacts/n07-51cdefef-signed.hap) | 9,924,741 | `51cdefefab1cebb2a87413159692aaa374b85ad3a78f5852c29d284ab9e2bcb3` |

从归档目录运行 `sha256sum --strict -c n07-SHA256SUMS.txt` 可复算两份 HAP。[校验清单](artifacts/n07-SHA256SUMS.txt)

## 模拟器验证

### 51cdefef 可定位播放与代理回退

同一合成 MP4 长 75 秒，共 1,553,304 字节。以下为测试服务和 AVPlayer 的对应记录，时间为香港时间。

| 时间 | 场景 | 观测 |
| --- | --- | --- |
| 16:34:48 | 可定位播放 | `setMediaSource kind=url seekable` 后准备完成并出现 `startRenderFrame`，随后进入 `playing`。测试服务收到 Basic 鉴权请求，字节区间 `0–8191`、`8192–532479`、`532480–1056767`、`1056768–1553303` 均返回 HTTP 206。 |
| 16:36:50 | 已缓冲定位 | 拖动进度条请求 48.438 秒，AVPlayer 回报位置 48.533 秒。该样本覆盖已缓冲位置。 |
| 16:38:35 | 服务端缺少 Range 能力 | 旧路径收到 HTTP 200，AVPlayer 到 `playing`。该次播放的首帧未观测到。 |
| 16:41:03–16:41:05 | 赋源后回退 | 赋予可定位 URL 后，测试服务器首次 Range 返回 416，AVPlayer 报 `5411011`。本地字节范围代理一次接手，相同起始范围及后续非零范围返回 206。16:41:05.203 重新出现 `startRenderFrame`，随后进入 `playing`。 |

### 5fd4ea98 未缓冲区定位

17:43，复用已安装的调试 HAP，SHA-256 为 `5fd4ea9841adc78ae35e1c1b72742b1216a8be26edd963dbec5c9663b9a8ea64`。设备为 SDK 的 `M0_Phone_Land` 手机模拟器，API 26、x86_64。片源为单个 15,518,685 字节的合成 MP4，时长 750.210 秒，由受控回环 WebDAV 服务提供。[调试 HAP](artifacts/g20-5fd4ea98-signed.hap) · [校验清单](artifacts/g20-SHA256SUMS.txt)

| 观测 | 记录 |
| --- | --- |
| 拖动到未缓冲区 | 进度条请求 691.860 秒，占 92.2%。此前服务端只发送过字节 `0–2170879`。 |
| 主机 HTTP 响应 | 拖动后出现新 GET，范围 `14320240–14844527`。服务返回 206，完整写出 524,288 字节正文。主机从第一次正文写出到最后一次写出耗时 1.8897 秒。 |
| 模拟器播放 | 设备日志从 17:43:15.761 的 `reason=slider` 到 17:43:18.032 的 `seekDone` 用时 2.271 秒，回报实际位置 691.875 秒，状态为 `playing`。随后进度到达 692.163 秒。 |

服务端和模拟器分别按各自时钟计时。数值用于说明本次 E 级定位过程。清理日志记录临时 WebDAV 条目移除和测试服务停止。联网设置恢复为仅本地，测试前后状态快照一致。

完整 N-07 仍包括其他自定义数据源。真实设备和 NAS 的远距定位、吞吐与并发仍待 D 验收。SMB 受 G-E2/G-E4 约束。[路线图](../ROADMAP.md) · [门禁](../GATES.md)
