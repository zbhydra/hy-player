# M2 集成复核与模拟器验证

2026-11-22，**PASS_WITH_NOTES**。独立复核覆盖播放、媒体库与备份、网络与下载、平台与 Native，跨模块复核未发现新增 P0/P1。14:51 构建已在 API 26 手机模拟器完成覆盖安装，并验证设置页状态更新、无标题网络深链和 M3U 逐项导入。14:26 构建保留首次启动、外部文件和网络播放的原始测试结果。

## 构建与归档

### 14:51 构建

Hvigor 重建用时 14.998 秒，输出位于 `entry/build/default/outputs/default/entry-default-unsigned.hap`，文件时间为 14:51:20。设置页根据联网状态更新副标题，外部深链省略可选 `title` 时从路径生成标题。两次构建均以 OpenHarmony SDK 公共调试证书签名，`verify-app` 返回 `Verify success`，用于模拟器调试。[设置页](../../entry/src/main/ets/pages/SettingsPage.ets) · [外部来源解析](../../entry/src/main/ets/features/share/ExternalOpenParser.ets)

| 产物 | 大小（字节） | SHA-256 |
| --- | ---: | --- |
| [未签名 HAP](artifacts/m2-audit-47e04238-unsigned.hap) | 9,615,261 | `47e042383f7aeb4ba08cf71656a84b69976cd7979f44f8cc9f3e72a96b7f3983` |
| [调试签名 HAP](artifacts/m2-audit-60d3313a-signed.hap) | 9,710,831 | `60d3313a5789ae31593bdbb7e73a25fae9973e259d3f435b122ce98b760fbacf` |

### 14:26 历史构建

Hvigor 重建用时 19.604 秒，未签名 HAP 的文件时间为 14:26:19。

| 产物 | 大小（字节） | SHA-256 |
| --- | ---: | --- |
| [未签名 HAP](artifacts/m2-audit-b4a98125-unsigned.hap) | 9,614,422 | `b4a98125f242760ccc9f857b4244b1b9982320c96b66b6f6aff4426df9954502` |
| [调试签名 HAP](artifacts/m2-audit-08718601-signed.hap) | 9,711,615 | `08718601f6f37cf7124cd3fd1acd6bd5a6025348490db73c286730ea90405293` |

### 复算方法

工作区无 `.git` 元数据。按下列命令对 1,973 个 `entry/src` 文件生成并哈希 SHA-256 清单。14:51 构建的源码清单 SHA-256 为 `5d21ac4c68d353acf1e94d796ff5985e3d4e8dff048b05b7398f79a2b909d188`，14:26 历史构建的清单为 `c00800a0c802ca76b55eeb0d4685adc5168789f8cf3e861ffd705a29096a3cbe`。[校验清单](artifacts/m2-audit-SHA256SUMS.txt)

```bash
find entry/src -type f -print0 | LC_ALL=C sort -z | xargs -0 sha256sum | sha256sum
(cd docs/evidence/artifacts && sha256sum -c m2-audit-SHA256SUMS.txt)
```

## 独立复核与主机回归

| 范围 | 复核覆盖 | 主机验证 |
| --- | --- | --- |
| 播放与会话 | AVSession 生命周期与控制、停止及结束后的重播和定位、播放日志、鉴权 WebDAV 的稳定播放 ID 与匿名来源身份更新兼容、Surface 切换、A-B 循环和拖动预览。 | 静态复核通过。 |
| 媒体库与 L-18 | 媒体和 Wi-Fi 收件导入等到库写入成功，失败时保留原件。缺失文件修复沿用原条目 ID，普通删除先提交库变更再删文件。覆盖私密导入和下载的可见性、手动封面、NFO。 | 10 组主机用例通过。 |
| L-20 备份与恢复 | 原子提交库变更，恢复日志协调库和设置的提交与恢复。设置有独立备份。主库暂时读失败时延后加载，避免公开旧库内容。 | 5 组主机用例通过。 |
| L-13 M3U/PLS | 按文件名关联现有媒体库，预览支持逐项勾选并一次提交。 | 6 组主机用例通过。 |
| 网络与 L-19 | WebDAV 拒绝过期来源与跨源复用凭据，RCP 禁止自动跳转并校验 Range，DLNA 校验分页游标，覆盖 Asset 凭据删除。下载仅在非计费 Wi-Fi 运行，匿名来源有强 ETag 时按 4 MiB 检查点续传，队列可恢复。 | 24/24 组主机用例通过。 |
| 平台与 X-02 | PIN 持久化、前后台隐私窗口、一次性请求票据。`file` / `content` 只接受来自 `Want.uri` 的请求，外部来源播放前需确认。现有网络入口受联网同意和撤回控制，本地功能可直接使用。 | 21 组主机用例通过。 |
| F12 Native | 区分普通与 secure 解码器、硬解与软解，分别探测 4K 和 4K60。 | 两个 ABI 构建通过，3 组及 12 组主机用例通过。 |
| 调试签名 | 每次调用使用独立的临时目录，运行 `verify-app` 成功后发布签名包。 | 复核并发路径，两次构建均验签通过。[签名脚本](../../scripts/sign-debug.sh) |

既往的功能级设备验证保留于原记录。[播放与会话](F6-session-background.md) · [外部入口与隐私](F11-openwith-share-privacy.md) · [编解码能力](F12-codec-capability.md) · [播放列表](M2-playlist.md) · [Wi-Fi 传输](M2-wifi.md) · [下载与离线](M2-download.md) · [备份](M2-backup.md)

## 模拟器验证

设备为 `M0_Phone_Land`，API 26，x86_64，显示分辨率 1320 × 2232。以下为香港时间。

播放样本为 18 秒合成 MP4，H.264 / AAC，320 × 180、24 fps，共 687,456 字节。样本 SHA-256 为 `a975afdfa874609f73a6b371a4c87b13b256237e19c7f8aaf9fe4fcf6c10db96`。

### 14:51 构建 · `60d3313a`

| 时间 | 验证项 | 观测 |
| --- | --- | --- |
| 14:53–14:54 | 覆盖安装与启动 | `hdc install -r` 返回 `install bundle successfully.`，启动后进入设置。 |
| 14:54:31 | 设置页状态更新 | 启用网络后，同屏显示「网络访问已启用」和「关闭网络」。 |
| 14:55:10 | 无标题网络深链 | 深链省略可选 `title`，来源确认显示回环主机 `127.0.0.1`。确认后，测试服务器收到两笔 GET，范围分别为 `0–8191` 和 `8192–687455`，均返回 206。AVPlayer 将 URL 作为播放源并进入 `playing`。 |
| 14:56:20 | 撤回联网同意 | 关闭网络后，同屏显示「网络未启用」和「启用」。再次打开同一深链时触发 `privacy_network_off`，测试服务器新增请求为 0。 |
| 15:09–15:10 | L-13 M3U 预览与导入 | 用系统文件选择器从 Download 选取 140 字节的合成 M3U。预览显示匹配 1、不可用 1，默认已选 1。取消全选后已选 0 且导入按钮禁用。勾选合成媒体后可导入，确认后显示「已导入 1 项」与新建的命名列表。 |
| 15:15–15:16 | L-13 预览取消与列表详情 | 再次打开同一 M3U，点预览页「取消」，列表仍只有第一次确认创建的一份测试列表。打开列表详情，显示唯一的合成 MP4 条目。 |

构建、签名和验证记录位于 `.tmp/integration-20261122-131308/`。该构建使用 `final-verified-hvigor.log`、`final-verified-signed.signing.log`、`final-verified-install.log` 与 `final-verified-network-*`。M3U 记录为 `final-l13-real-file-picker-ui.json`、`final-l13-{default,cleared,single}-preview-ui.json` 和 `final-l13-confirmed-list-ui.json`。取消与详情对应 `final-l13-cancelled-ui.json` 和 `final-l13-confirmed-detail-ui.json`。清理时删除此次新建的测试列表与临时文件，并停止模拟器。清理记录见 `final-l13-cleanup.log`。

### 14:26 构建 · `08718601`

| 时间 | 验证项 | 观测 |
| --- | --- | --- |
| 14:28 | 覆盖安装与启动 | `hdc install -r` 返回 `install bundle successfully.`，`aa start` 返回 `start ability successfully.`。14:28:18 进入前台并加载首页。 |
| 14:28 后 | 首次联网选择 | 首次引导显示「仅本地使用」和「同意并启用网络」。选择仅本地后显示正常首页。 |
| 14:29–14:30 | 外部文件播放 | 通过 `Want.uri` 打开合成 MP4，出现外部来源确认。确认后，14:30:22.801 记录 `startRenderFrame`，14:30:22.847 记录 `PLAYER state ready -> playing`。 |
| 14:44–14:46 | 本地模式 | 有效网络深链触发 `privacy_network_off`，继续保持本地模式。 |
| 14:48:56 | 启用网络后播放 | 确认主机后，测试服务器收到范围 `0–8191` 和 `8192–687455` 的两个 GET，均返回 206。AVPlayer 进入 `playing`。 |

该构建复核发现启用网络后设置副标题滞后，以及省略可选 `title` 的网络深链无法进入来源确认。验证记录包括 `final-install.log`、`final-start.log`、`final-entry.log`、`final-local-play.log`、`final-network-app.log`、`final-network-fixture.log` 和 `final-network-playing.log`。同日 13:13 的检查点记录了另一个 HAP 的安装和启动。

## 2026-11-23 X-02 设置同意与冷启

API 26 x86_64 模拟器保数据安装经 SDK 验签的主包。构建耗时 25.567 秒，前后 2,050 项输入清单一致，SHA-256 为 `e9c2e5e0154cb8c89dbc3beb609e25d4225707febdec4947d5f3e7c787f0ae17`。4 项合入文件与复审源一致。签名 HAP 为 11,358,722 字节，SHA-256 为 `a47dd483992b868d0a013734289530f06ed5acff036b6e446ba3c47eb5a56dd0`。[主工程调试签名 HAP](artifacts/x02-l15-a47dd483-signed.hap)

在设置显式启用网络，再撤回同意。强制停止后以新进程启动，设置仍为仅本地。本次装机覆盖设置操作和冷启，远端请求见前一轮的集成测试。

宿主复现了 Preferences 失败、另一存储的原子替换和冷启取旧授权的交错。修复后验证任一可写存储成功提交撤回时，冷启回到仅本地。两处都不可写时，仅当前进程切为仅本地，持久化结果保持未保存。20 项同意测试与 95 项共享宿主回归通过。

复查仅本地、跟随系统与队列保留关闭，清除本轮文件及库记录。主包保留，HDC 目标和转发为空，模拟器已停止。[去敏记录](artifacts/x02-l15-p11-s06-a47dd483-device-check.json) · [SHA-256 清单](artifacts/x02-l15-a47dd483-SHA256SUMS.txt)

## 待补验收

- 首次引导前收到网络深链时，选择启用网络后需重新打开链接。该限制保留在当前复核结论中。
- L-13 仍待验证小屏、键盘交互、预览外侧取消和当前包的 PLS 系统选择器导入。外部文件复制、相对目录解析和网络 URL 导入待实现。
- L-18 仍待验证真实局域网上传、异常路径与吞吐。
- 模拟器的 NetConnManager 未能确认默认网络为非计费 Wi-Fi，L-19 本轮设备验证待补。1 GB 大文件、杀进程后恢复、后台和切网仍待验收。
- L-20 仍待在设备上注入恢复中断或写入失败。
- M1.5 的真机性能与 2in1、M2/M3 余项、真实 NAS/DLNA 与适用的 D/C 门禁仍待验收。[路线图](../ROADMAP.md) · [证据门禁](../GATES.md)
- L-17 的真实 TMDB 账号联调仍待验收。[TMDB 验证记录](M2-tmdb.md)
