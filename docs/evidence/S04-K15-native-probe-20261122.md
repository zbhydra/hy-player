# S-04 / K-15 API 26 原生容器探针

2026-11-22，API 26 x86_64 手机模拟器上的独立探针 v2 通过 11 个用例，其中 MP4 路径 5 个。验证范围为原生解封装、指定跳转、EOS 与合成视频输出。K-15 的产品路由、完整音视频播放和真机 D 仍待验收。[路线图](../ROADMAP.md)

## 运行历程

| 构建 | 记录 |
| --- | --- |
| Shell 探针 | 在设备 shell 运行退出码为 127，转由独立应用的运行环境执行。 |
| 独立应用 v1 | 10 个用例通过 7 个，4 个 MP4 用例通过 1 个。签名包 SHA-256 为 `a165afbd52a72b8a43efb61106ecc31951c0dd867387898e03c7de6547011395`。 |
| 独立应用 v2 | 安装与启动成功。18:46 的探针日志结束于 `finish cases=11 passed=11 mp4_passed=5 probe_version=2`。 |

归档为独立应用 `com.hyplayer.s04probe` 的 v2 调试签名包，共 2,026,089 字节，SHA-256 为 `563e00e7ddd8399f4649a876bc1859a83bee46e906423ecf8289bb53d8f75380`。[探针 HAP](artifacts/s04-probe-563e00e7-signed.hap) · [校验清单](artifacts/s04-probe-SHA256SUMS.txt)

## v2 观察

| 用例 | 结果 |
| --- | --- |
| MP4 读样本 | AVC 24 个和 AAC 95 个有效样本，两轨均读至 EOS。带非零偏移的 FD 切片使用 1,024 字节前缀，读样本和切片边界用例均通过。 |
| PreviousSync | 请求 1,500 ms。跳转后首个 AVC IDR 的 PTS 为 1,000,000 µs，AAC 首包为 981,333 µs。 |
| 视频输出 | 从 320 × 180 合成视频帧实取显示亮度，两处亮暗采样分别为 224 和 28。 |
| 传统容器 | AVI、WMV、RMVB、FLV、ASF、VOB 六个样本均打开、读包并成功定位到 0 ms。WMV、ASF 和 RMVB 的轨道 MIME 返回 `invalid`。 |

## 连续视频探针

两个版本均在 API 26 手机模拟器通过 4 个用例。v1 签名包 SHA-256 为 `27226a544fc1be6d6084928152d4189b0f18344b2e3c131cccd0dc54a85d0947`。归档的 v2 为独立应用 `com.hyplayer.k15video`，包大小 1,326,123 字节，SHA-256 为 `c07af080a9fbdb84ce7aea9d736a1329def0bca8fd6c247283326157fd8e4209`。[连续视频探针 HAP](artifacts/k15-video-c07af080-signed.hap) · [校验清单](artifacts/k15-video-SHA256SUMS.txt)

| v2 用例 | 设备观测 |
| --- | --- |
| 暂停和恢复 | 暂停约 240.729 ms，Surface 无新帧。恢复后，日志记录媒体时间跨度 666.666 ms，对应扣除暂停后的活动时间 667.859 ms。 |
| 定位与结束 | 请求 1.5 秒后切到代次 1。解码从 1 秒同步帧起，首个呈现帧为 1.5 秒，呈现 6 帧。解码器输入、输出均到达 EOS。 |
| 截止时间和终止 | 启动首帧超时、播放中停止、暂停后取消均返回预期结果。停止和取消均走直接结束路径。 |

两项 P2 已通过独立复审。该组验证纯视频链路，系统同步调用的等待由 SDK 决定。时间记录仅用于核对本次模拟器行为。[v2 原生事件摘录](artifacts/k15-video-probe-excerpt.txt)

## AAC 解码与 OHAudio 输出探针

API 26 模拟器的探针使用合成音频。Decode 与 Sink 分属独立应用，K-15 主应用仍走 Engine A。

| 探针 | SHA-256 | 结果 |
| --- | --- | --- |
| [Decode v4](artifacts/k15-aac-decode-c471f91e-signed.hap)（`com.hyplayer.k15aac`） | `c471f91e0f9a497a893cb6594123e50c459646a9d030bd95d4d4541f04c0f1b7` | 通过 2/3。ADTS 与 MP4→ADTS 各连续输出 95 块、97,280 帧 PCM，输入和输出均抵达 EOS。Seek 用例失败。 |
| [Sink v5](artifacts/k15-aac-sink-7f72edac-signed.hap)（`com.hyplayer.k15aacsink`） | `7f72edac426421c8721dfae3d92f6537db2f23e490abdb2889981df227d2377e` | 通过 2/2。ADTS 与 MP4→ADTS 各生产并消费 97,280 帧 PCM，输入和输出均抵达 EOS。 |
| [Decode v5](artifacts/k15-aac-decode-ee852a1e-signed.hap)（`com.hyplayer.k15aac`） | `ee852a1ea57c339f173d70edef90c21a86df52c8df803a7372d9f1e5a70984f8` | API 26 通过 3/3。两路连续解码仍各输出 95 块、97,280 帧，另通过定位重建验证。 |

Decode v4 在定位后的代次 1 先输出旧 PTS 85,333 µs 的 1,024 帧，再输出新 PTS 1,493,333 µs。EOS 前累计 26,624 帧，目标为 25,600 帧。

Decode v5 请求 1,500 ms 定位并重建解码器。新代次 1 输入 25 个非空 AU，输出 25 块、25,600 帧 PCM。25 对输入和输出 PTS 逐项相等，范围为 1,493,333–2,005,333 µs。旧 PTS 85,333 µs 未进入新代次，输入和输出均到达 EOS。SDK 最终缓冲区归为终止元数据。[Decode v5 设备摘录](artifacts/k15-aac-decode-v5-excerpt.txt)

Sink v5 以实际媒体尾帧为门槛。OHAudio 软件 SDK 的写入帧位置和呈现帧位置均达到各自门槛。

| 合成样本 | 实际媒体尾帧 | SDK 写入位置 | SDK 呈现位置 |
| --- | ---: | ---: | ---: |
| ADTS | 116,198 | 129,282 | 119,712 |
| MP4→ADTS | 100,414 | 111,450 | 102,432 |

早期 Decode 与 Sink v2 在音轨配置阶段失败，Decode v3 为 0/3，Sink v4 为 0/2。v3 和 v4 的失败记录包括附带数据的终止回调与 PCM 为空的 MP4 路径。上述设备结果限独立 SDK 探针。生产路由接入、真机声音和音画同步仍待验收。[探针摘录](artifacts/k15-aac-probe-excerpt.txt) · [SHA-256 校验清单](artifacts/k15-aac-SHA256SUMS.txt)

## 独立音画探针

API 26 x86_64 手机模拟器使用 2 秒、12 fps 合成片。以下数据用于验证探针的音画顺序和阈值。

| 版本 | 观测 |
| --- | --- |
| v1 | 旧口径通过 1/1。以媒体时钟计算延迟，仅第 1、5 帧核对像素。签名包 SHA-256 为 `a07aee997f81be95375f740e62f2111a80a6c98d9cc3088d1cd67a40371ce969`。 |
| v2 | 采用原始呈现时钟后首帧延迟为 452,667 µs，超出 150,000 µs 阈值，结果 0/1。签名包 SHA-256 为 `d3dda2db56097661c39e7b1c40bb0f8bd7dbad1ccdb45c7a5d9db8b4cedb875b`。 |
| v3 | 结果 1/1。预解码用时 40.329 ms 并持有 PTS 为 0 的首帧。音频开始且读到帧 0 后提交首个视频帧。实际采集 24 帧，像素标记按 0–23 排列。 |

v3 以采集时原始音频呈现时钟减去视频 PTS，核对全部 24 帧。末帧为本轮最大延迟，2,012,667 µs 减 1,916,666 µs 得 96,001 µs，低于该探针 150,000 µs 阈值。音频呈现位置到达 97,632 帧，达到实际媒体尾帧 97,280。AAC 输入、输出与视频均到达 EOS。

归档 v3 为独立应用 `com.hyplayer.k15avsync`，调试签名包共 1,474,223 字节，SHA-256 为 `9a2b4f3edd1f2c32ccaff9765560ca9a4a2deaaf507b93363c1ce0d5292c7ed2`。试验后已卸载探针并恢复模拟器停止状态。生产音画同步和真机性能仍待验收。[v3 探针 HAP](artifacts/k15-av-sync-9a2b4f3e-signed.hap) · [去敏摘录](artifacts/k15-av-sync-v3-excerpt.txt) · [校验清单](artifacts/k15-av-sync-SHA256SUMS.txt)

继续验收时需覆盖 API 20、真机容器和解码兼容性、音频输出、音画同步及性能。主应用使用 Engine A，Engine B 生产路由待接入。

## XComponent 画布与换窗探针

2026-11-24，独立签名包 `c83db18b` 在 M0_Phone_Land API 26 x86_64 使用 2 秒合成 AVC 视频。包未声明权限，包含双 ABI 视频桥。构建归档 24 项、源码 35 项和设备归档 47 项均已复算。设备进程及页面线程为 3728，原生 Worker 线程为 5208。独立复核通过。[签名回执](artifacts/k15-xcomponent-c83db18b/signed-package.json) · [归档与来源](artifacts/k15-xcomponent-c83db18b/archive-check.json)

| 实际操作 | SDK 与画布观测 |
| --- | --- |
| 首次播放 | 代次 2、epoch 1 提交 24 帧。PTS 依序从 0 到 1,916,666 µs，取得输入 EOS。实际画布末帧标记为 23。 |
| 持有首帧后 Stop | 代次 3、epoch 1 提交 0 帧。原生关闭回执为 `held=1 cancel=0`，Worker 确认停止，画布为纯色。 |
| 持有首帧后换窗 | 代次 5、epoch 1 提交 0 帧。原生关闭回执为 `held=1 cancel=1`，Worker 确认停止。随后旧租约进入失效 epoch 2，新画布复用逻辑租约 `lease-1` 并绑定于 epoch 3。新画布此时为纯色。 |
| 换窗后播放 | 代次 9、epoch 3 开始向新画布提交，再交付 24 帧。PTS 区间及输入 EOS 与首次一致，实际末帧仍为 23。 |

两次末帧裁切逐字节一致，停止和换窗后的两次纯色裁切也逐字节一致，实际 RGB 均为 (24, 35, 46)。首次采集的纯色校验因预期红通道为 23 失败。校验仅对均匀底色允许每通道差 1 后，沿用原进程继续采集，帧标记判定规则保持原样。首次 37 行日志的散列与最终 73 行日志的对应前缀一致。归档保留四次裁切回执和两份唯一画面。[末帧裁切](artifacts/k15-xcomponent-c83db18b/first-eos/surface.png) · [纯色裁切](artifacts/k15-xcomponent-c83db18b/stop-empty/surface.png) · [四次裁切对应](artifacts/k15-xcomponent-c83db18b/archive-check.json) · [首次失败回执](artifacts/k15-xcomponent-c83db18b/initial-capture-receipt.json) · [继续采集的原日志](artifacts/k15-xcomponent-c83db18b/raw-hilog.log)

设备回执确认原生关闭返回与 Worker Stop 成功。释放 held 输出、停止解码器、释放解码与解复用对象、销毁自有窗口的顺序由冻结源码和宿主回放支持，窗口销毁没有单独的设备回执。探针和自有输出已清退，主包与保留安装的 `f303a4c9` 关联，只读包信息一致。该轮正式停止模拟器，HDC 目标和转发均为空。本轮覆盖独立视频 E 子范围，音频、普通产品 Engine B 路由、传统容器真机和性能 D 仍待验。[设备摘要](artifacts/k15-xcomponent-c83db18b/device-evidence-summary.json) · [宿主回放](artifacts/k15-xcomponent-c83db18b/host.log) · [清退](artifacts/k15-xcomponent-c83db18b/cleanup-before-stop.json) · [停机](artifacts/k15-xcomponent-c83db18b/stop-and-hdc.json) · [归档 SHA-256](artifacts/k15-xcomponent-c83db18b/SHA256SUMS.txt)

## 连续音频 v1 输入缓冲失败

2026-11-24，独立签名包 `75da7b7c` 在 M0_Phone_Land API 26 x86_64 运行。进程 9549 分别响应「Play to end」和「Start stop test」。两次均成功提交 8 个 ADTS 输入包，随后 `OH_AudioCodec_QueryInputBuffer` 返回原生码 `3`（`INVALID_VAL`）。两次试验的解码与送出 PCM 均为 0，各取得一次音频渲染器释放回执，返回码为 0。未观察到渲染器启动、呈现时钟推进及双 EOS，Stop 按钮未进入可执行阶段。MP4 路径本轮仅取得轨道和首包元数据。[两次操作回执](artifacts/k15-continuous-audio-v1-75da7b7c/control-receipt.json) · [17 行原始日志](artifacts/k15-continuous-audio-v1-75da7b7c/raw-hilog.log) · [设备摘要](artifacts/k15-continuous-audio-v1-75da7b7c/device-evidence-summary.json)

独立复核通过这份失败记录，原始设备归档共 21 项。探针及自有输出已清退，主包保留与 `e13a07e2` 的安装关联，前后只读元数据一致。模拟器正式停止，HDC 目标和转发均为空。v1 未取得连续呈现、实际 Stop 或 EOS。生产 Engine B 路由和真机 D 待验。[原清单与签包散列](artifacts/k15-continuous-audio-v1-75da7b7c/archive-check.json) · [清退](artifacts/gt1-hls-runtime-v1-1ba81054/retest/cleanup-before-stop.json) · [停机](artifacts/k15-continuous-audio-v1-75da7b7c/stop-and-hdc.json) · [归档 SHA-256](artifacts/k15-continuous-audio-v1-75da7b7c/SHA256SUMS.txt)

## 连续音频有界输出等待复验

2026-11-24，独立签名包 `c70627f3` 在 M0_Phone_Land API 26 x86_64 的同一进程 4728 执行两轮。每轮保留八条设有 5,000 µs 上限的输出缓冲查询记录，`codec_trace` 均为 `fatal=0`。早先同签包的启动在安装前受阻，成功装机后的 33 项设备记录单独封存。独立复核重跑原 V2 检查器得到相同结果。[签包与原清单](artifacts/k15-continuous-audio-bounded-c70627f3/archive-check.json) · [安装前记录](artifacts/k15-continuous-audio-bounded-c70627f3/initial-boot/device-evidence-summary.json) · [v1 输入缓冲失败](#连续音频-v1-输入缓冲失败)

**自然播放通过。** 实际点击「Play to end」，提交 1,126 个 ADTS 访问单元，解码并交付 1,153,024 帧 PCM，取得输入和输出 EOS。原始渲染器时钟推进 428 次，末次记录的 SDK 位置 1,167,072 帧达到实际媒体尾 1,162,726 帧。该轮记录 23,888 帧静音填充，6,706 次读取无法映射到媒体时钟。MP4 路径本轮取得轨道和首包元数据。[播放点击](artifacts/k15-continuous-audio-bounded-c70627f3/01-play-to-end-click.json) · [148 行原始日志](artifacts/k15-continuous-audio-bounded-c70627f3/raw-hilog.log) · [设备摘要](artifacts/k15-continuous-audio-bounded-c70627f3/device-evidence-summary.json)

**Stop 判定未通过。** 实际点击「Start stop test」，收到等待回执后点击「Stop playback」。原生等待被唤醒，返回 `finish=2`（Cancelled），原生结果、渲染器 Stop 和首次释放均返回 0。探针仍报告 `outcome=0`。独立复核将该判定定位到探针 `RecordResult` 对比的时间点。终态保留停前的呈现样本 1,632 帧、时间戳 759,864,399,849 ns，同时使用该轮终态媒体尾 10,964 帧和已交付 9,216 帧，媒体时间轴内有 1,748 帧差额。静音计数 124,524 包含媒体尾以后的渲染器拉取。[实际 Stop 及终端状态](artifacts/k15-continuous-audio-bounded-c70627f3/stop-ui.json) · [等待与唤醒回执](artifacts/k15-continuous-audio-bounded-c70627f3/control-receipt.json)

在仓库根目录复跑归档中的原 V2 检查器，自然播放返回 `0`，Stop 返回 `2`。[原检查回执](artifacts/k15-continuous-audio-bounded-c70627f3/checker-v2-receipt.json)

```powershell
python -X utf8 -B docs/evidence/artifacts/k15-continuous-audio-bounded-c70627f3/checker/check_device_log.py drain docs/evidence/artifacts/k15-continuous-audio-bounded-c70627f3/raw-hilog.log --pid 4728 --run 1
python -X utf8 -B docs/evidence/artifacts/k15-continuous-audio-bounded-c70627f3/checker/check_device_log.py stop_wait docs/evidence/artifacts/k15-continuous-audio-bounded-c70627f3/raw-hilog.log --pid 4728 --run 2 --ui-receipt docs/evidence/artifacts/k15-continuous-audio-bounded-c70627f3/stop-ui.json
```

探针已卸载，自有临时数据已清退。主包仅核对 `e13a07e2` 的保留安装关联和前后只读元数据。同一次模拟器启动随后完成 DASH 探针，正式停机时 HDC 目标和转发均为空。Stop 判定、生产 Engine B 路由和真机 D 仍待验。[音频清退](artifacts/k15-continuous-audio-bounded-c70627f3/cleanup-before-stop.json) · [同次启动的停机](artifacts/gt1-dash-static-b40c0fea/stop-and-hdc.json) · [构建缓存清理](artifacts/k15-continuous-audio-bounded-c70627f3/cleanup.log) · [归档 SHA-256](artifacts/k15-continuous-audio-bounded-c70627f3/SHA256SUMS.txt)

## 连续音频 Stop 判定包设备复验

2026-11-24，独立签名包 `42a8e940` 在 M0_Phone_Land API 26 x86_64 的进程 6623 运行两轮。与 `c70627f3` 相比，两种 ABI 的探针原生库更新，未签包其余十个成员逐字节一致。51 项构建归档、33 项源码和 24 项设备归档已独立核对。原 V2 检查器对两轮均返回 `2`。[来源与散列](artifacts/k15-continuous-audio-stop-42a8e940/archive-check.json) · [设备摘要](artifacts/k15-continuous-audio-stop-42a8e940/device-evidence-summary.json) · [检查回执](artifacts/k15-continuous-audio-stop-42a8e940/checker-v2-receipt.json)

**自然播放失败。** 点击「Play to end」后提交了八个 ADTS 访问单元。八次设为 5,000 µs 的输出缓冲查询均返回 `TryAgain`（`5410006`）。随后序号 37 的 `OH_AudioCodec_QueryInputBuffer` 调用返回 `native=3`（`INVALID_VAL`），解码和交付均为 0 帧 PCM。此前 `c70627f3` 的 ADTS 自然播放已有单独通过记录。[实际点击](artifacts/k15-continuous-audio-stop-42a8e940/01-play-to-end-click.json) · [111 行原始日志](artifacts/k15-continuous-audio-stop-42a8e940/raw-hilog.log) · [此前自然播放](#连续音频有界输出等待复验)

**Stop 判定失败。** 设备进入等待时已锁存真实呈现样本，含第 1,632 帧、时间戳 1,080,145,381,778 ns 和媒体 PTS 34,000 µs。开始等待后 3,192.897507 ms 收到实际 Stop。等待返回 `signalled=1`，渲染器 Stop 和释放各返回 `0`。终态的帧号与时间戳仍对应同一锁存样本，应用报告 `continuous PCM progress` 超时，`finish=0`、`outcome=0`。[点击及终态界面](artifacts/k15-continuous-audio-stop-42a8e940/stop-ui.json) · [等待与停止回执](artifacts/k15-continuous-audio-stop-42a8e940/control-receipt.json)

冻结源码中，同步观察回调返回后，当前循环还会执行 2 秒的进度超时检查，随后才进入下一轮的取消退出。设备原始日志只记录合并后的超时错误，触发的是解码、呈现还是交付条件仍待定位。[源码定位与散列](artifacts/k15-continuous-audio-stop-42a8e940/archive-check.json)

音频探针及自有输出已清退。主包保留 `e13a07e2` 的安装关联，前后只读元数据一致。该轮承接 HLS 探针的同一次冷启动，随后官方停机，HDC 目标和转发均为空。六处生成目录已清理，33 项源码仍匹配清单。生产 Engine B 路由和真机 D 待验。[清退](artifacts/k15-continuous-audio-stop-42a8e940/cleanup-before-stop.json) · [HLS 同一启动记录](N04-http-flv-20261123.md#g-t1-hls-外部打开选择复验) · [联合停机](artifacts/k15-continuous-audio-stop-42a8e940/stop-and-hdc.json) · [构建清理](artifacts/k15-continuous-audio-stop-42a8e940/cleanup.log) · [归档 SHA-256](artifacts/k15-continuous-audio-stop-42a8e940/SHA256SUMS.txt)

## Main 原生模块的暂停定位

2026-11-24，获审 v2 合入 Main 的 `SurfaceVideoSession.cpp` 和 `SurfaceVideoSession.h`，两份文件分别匹配 `088a3e86` 与 `dc0bdabf`。已复算合入归档 17 项、v2 候选 9 项和 v1 候选 8 项。保留合入前两份源文件。[Main 会话源码](../../entry/src/main/cpp/systemdemux/SurfaceVideoSession.cpp) · [会话接口](../../entry/src/main/cpp/systemdemux/SurfaceVideoSession.h) · [应用回执](artifacts/k15-surface-paused-seek-main-088a3e86/apply-proof.json) · [旧会话源码](artifacts/k15-surface-paused-seek-main-088a3e86/before/SurfaceVideoSession.cpp) · [旧会话接口](artifacts/k15-surface-paused-seek-main-088a3e86/before/SurfaceVideoSession.h)

独立复跑原宿主测试与 14 项扩展回归均通过。原版暂停定位轮询八次仍出 0 帧，显式 Play 后取得 420 ms 的第 1 代帧。v2 在暂停定位目标 400 ms 时丢弃三个较早的帧，呈现且保留一张 420 ms 的第 1 代帧。宿主同时核对恢复节奏、后发定位替换、换源与换窗、超时、EOS 和关闭。正常关闭仍持有的输出时，仅归还一次。[Main 宿主日志](artifacts/k15-surface-paused-seek-main-088a3e86/host-main.log) · [v2 对照记录](artifacts/k15-surface-paused-seek-main-088a3e86/v2-host.log)

当宿主替身消费输出索引并返回渲染失败，原版显式 Play 的对照追加 Free 为 0，v1 的暂停定位为 1。v2 恢复在调用 SDK 渲染前清除本地索引，同一失败对照不追加 Free，也无确认帧。[独立回放](artifacts/k15-surface-paused-seek-main-088a3e86/independent-host.json) · [Main 渲染分支](../../entry/src/main/cpp/systemdemux/SurfaceVideoSession.cpp)

隔离构建使用 Native SDK 26.0.0.105 和原模块 CMake，以 API 20 兼容设置为 arm64-v8a、x86_64 编译 `hyplayer_surface_video` 及 `hyplayer_systemdemux`。四个 ELF64 可重定位对象均与对应静态库成员逐字节匹配。归档保留编译日志和对象散列，可重建目录已清除。[模块 CMake](../../entry/src/main/cpp/systemdemux/CMakeLists.txt) · [两种 ABI 的对象与归档](artifacts/k15-surface-paused-seek-main-088a3e86/ndk-proof.json) · [arm64 编译日志](artifacts/k15-surface-paused-seek-main-088a3e86/arm64-v8a-cmake.log) · [x86_64 编译日志](artifacts/k15-surface-paused-seek-main-088a3e86/x86_64-cmake.log)

合入前后复核的是 G-E4 的历史材料，两个回执均通过 24 个应用对象及四项 Release strip 对照。旧 `e13a07e2` 安装关联对应的已签包 SHA-256 复核一致。本轮验收范围为宿主和静态原生目标，新 HAP、设备画面、默认用户路径与真机 D 待验。G-E4 保持 OPEN。[历史材料复核](artifacts/k15-surface-paused-seek-main-088a3e86/ge4-before.log) · [原清单与来源散列](artifacts/k15-surface-paused-seek-main-088a3e86/archive-check.json) · [归档 SHA-256](artifacts/k15-surface-paused-seek-main-088a3e86/SHA256SUMS.txt)

## 连续音频长等 Stop 设备复验

2026-11-24，独立调试包 `053c1889` 在新一次启动的 M0_Phone_Land API 26 x86_64 中完成一轮 Stop 试验。从 `42a8e940` 的冻结输入复核，唯一源码差异是在呈现观察回调后新增三行检查，检测到 Stop 时退出循环，优先完成取消。签验回执确认 `c70627f3`、`42a8e940` 和 `053c1889` 使用相同证书链与同一个单设备调试配置。52 项构建、33 项源码和 32 项设备归档均已复算。[源码与归档散列](artifacts/k15-continuous-audio-cancel-progress-053c1889/archive-check.json) · [签名配置核验](artifacts/k15-continuous-audio-cancel-progress-053c1889/profile-proof.json)

进程 3663 实际点击「Start stop test」，在第 1 轮锁存第 672 帧、时间戳 198,365,865,205 ns、媒体 PTS 14,000 µs。实际「Stop playback」按钮已启用，点击回执的进程、轮次和停止时间戳与原日志匹配。从等待开始至记录 Stop 为 4,340.055706 ms，至等待返回为 4,340.073608 ms，`signalled=1`。随后渲染器 Stop 与释放均返回 `0`，界面显示「Audio stopped and released」。[实际开始点击](artifacts/k15-continuous-audio-cancel-progress-053c1889/run-1/01-start-stop-test-click.json) · [Stop 界面回执](artifacts/k15-continuous-audio-cancel-progress-053c1889/stop-ui.json) · [62 行原始日志](artifacts/k15-continuous-audio-cancel-progress-053c1889/raw-hilog.log)

最后记录 `continuous_result error=ok native=0`、`finish=2`（Cancelled）及 `outcome=2`，输入和输出 EOS 均为 0。该轮提交 12 个 ADTS 访问单元，解码并交付 12,288 帧 PCM。日志保留 `silence_frames=228444` 和 `interior_gap=1`。原 V2 检查器复跑返回 `0`，与封存回执一致。本包的设备证据覆盖一次长等 Stop。自然播放此前在 `c70627f3` 通过，`42a8e940` 的自然播放与 Stop 失败另有记录。[设备摘要](artifacts/k15-continuous-audio-cancel-progress-053c1889/device-evidence-summary.json) · [V2 检查回执](artifacts/k15-continuous-audio-cancel-progress-053c1889/checker-v2-receipt.json) · [此前自然播放](#连续音频有界输出等待复验) · [此前两轮失败](#连续音频-stop-判定包设备复验)

探针与自有输出已清退。主包保留 `e13a07e2` 的安装关联，前后只读元数据一致。19:00:02.951 核对官方停机，HDC 目标与转发均为空。六处生成缓存已清理，33 项源码仍匹配封存清单。生产 Engine B 路由和真机 D 待验。[清退](artifacts/k15-continuous-audio-cancel-progress-053c1889/cleanup-before-stop.json) · [停机](artifacts/k15-continuous-audio-cancel-progress-053c1889/stop-and-hdc.json) · [构建清理](artifacts/k15-continuous-audio-cancel-progress-053c1889/cleanup.log) · [归档 SHA-256](artifacts/k15-continuous-audio-cancel-progress-053c1889/SHA256SUMS.txt)

## XComponent 暂停定位设备复验

2026-11-24，独立签名包 `8ff2488f` 在 M0_Phone_Land API 26 x86_64 运行。探针声明零权限，复用 `c83db18b` 的单设备调试配置和 74,990 字节合成素材。打包用的两份 `SurfaceVideoSession` 源码与 Main 静态构建的文件逐字节一致。已独立复算 65 项构建、35 项源码和 45 项设备归档。[签包核对](artifacts/k15-xcomponent-paused-seek-8ff2488f/signed-package.json) · [来源与画面索引](artifacts/k15-xcomponent-paused-seek-8ff2488f/archive-check.json) · [Main 静态构建](#main-原生模块的暂停定位)

| 实际操作 | 设备观测 |
| --- | --- |
| Pause on first frame | 进程 3499、Worker 3726 持有来源代次 2、画布 epoch 1。视频代次 0 在 0 µs 只呈现一帧，裁切读取到第 0 帧。[点击](artifacts/k15-xcomponent-paused-seek-8ff2488f/first-paused/action-click.json) · [第 0 帧](artifacts/k15-xcomponent-paused-seek-8ff2488f/first-paused/surface.png) |
| Seek to 1050 ms | SDK 接受 `seek_id=1`，视频切到第 1 代。暂停中只提交一帧，PTS 为 1,083,333 µs，界面同时确认这次定位。两次独立裁切都读取到第 13 帧，RGB 逐像素一致，采集间隔下界为 1,512.7594 ms。由该帧事件至恢复命令的 6.041 秒内，日志未见新增呈现帧。[点击](artifacts/k15-xcomponent-paused-seek-8ff2488f/seek-first/action-click.json) · [第 13 帧](artifacts/k15-xcomponent-paused-seek-8ff2488f/seek-first/surface.png) · [两次采集回执](artifacts/k15-xcomponent-paused-seek-8ff2488f/capture-receipt.json) |
| Resume | 在视频第 1 代继续提交 10 帧，含暂停定位帧共 11 帧。日志记录输入 EOS，界面显示 11 帧已提交，末帧裁切为第 23 帧，PTS 为 1,916,666 µs。该裁切与 `c83db18b` 归档的第 23 帧逐字节一致，本轮另留采集回执。[点击](artifacts/k15-xcomponent-paused-seek-8ff2488f/resume-eos/action-click.json) · [第 23 帧](artifacts/k15-xcomponent-c83db18b/first-eos/surface.png) · [本次帧码回执](artifacts/k15-xcomponent-paused-seek-8ff2488f/resume-eos/frame-oracle.json) |
| Stop | EOS 后实际点击 Stop，设备取得 `native_closed held=0 cancel=0`，界面显示已停止。[点击](artifacts/k15-xcomponent-paused-seek-8ff2488f/finish-stop/action-click.json) · [关闭后的界面](artifacts/k15-xcomponent-paused-seek-8ff2488f/finish-stop/ui-result.json) · [22 行原始日志](artifacts/k15-xcomponent-paused-seek-8ff2488f/raw-hilog.log) |

探针与自有输出已清退。主包 `e13a07e2` 的安装关联和前后只读元数据一致。19:22:36.493 核对官方停机，HDC 目标和转发均为空。已清理八项可重建产物，35 项源码仍匹配清单。本轮覆盖隔离探针的视频 E 子范围。Main 静态构建已覆盖两种 ABI，生产 Engine B 路由、默认用户路径与真机 D 待验。[清退](artifacts/k15-xcomponent-paused-seek-8ff2488f/cleanup-before-stop.json) · [停机](artifacts/k15-xcomponent-paused-seek-8ff2488f/stop-and-hdc.json) · [构建清理](artifacts/k15-xcomponent-paused-seek-8ff2488f/cleanup.log) · [归档 SHA-256](artifacts/k15-xcomponent-paused-seek-8ff2488f/SHA256SUMS.txt)

## AAC 首次输出 A/B 设备复验

2026-11-24，独立签名包 `e306f20b` 在 M0_Phone_Land API 26 x86_64 运行。同一进程 5015 先点击「Play A」，再点击「Play B with 20 ms wait」。两轮各提交 1,126 个 ADTS 访问单元，解码并交付 1,153,024 帧 PCM，均记录输入和输出 EOS、`interior_gap=1`。自然结束时渲染器 Stop 与 Release 均返回 `0`。原 V2 检查器对两轮均返回 `0`。两次自然结束界面的 PNG 逐字节一致，保留各自的采集回执。[A 点击](artifacts/k15-aac-first-output-e306f20b/a-play-click.json) · [B 点击](artifacts/k15-aac-first-output-e306f20b/b-play-click.json) · [终态界面](artifacts/k15-aac-first-output-e306f20b/a-terminal/surface.png) · [A 采集回执](artifacts/k15-aac-first-output-e306f20b/a-terminal/ui-crop-receipt.json) · [B 采集回执](artifacts/k15-aac-first-output-e306f20b/b-terminal/ui-crop-receipt.json) · [A 检查](artifacts/k15-aac-first-output-e306f20b/a-drain-v2.json) · [B 检查](artifacts/k15-aac-first-output-e306f20b/b-drain-v2.json)

A 在第 1 个访问单元后取得首块 PCM，B 在第 2 个后取得。首块均为 PTS 0、1,024 帧，来自设为 5 ms 上限的常规输出查询。两轮均在提交八包前已有 PCM，未命中八包后仍无 PCM 的诊断窗口。原始日志未记录 20 ms 查询，两轮均为 `matched=0`。配对检查返回 `2`，本轮未取得 5 ms 与 20 ms 的对照结果。此前的输入查询错误和长等 Stop 各有独立记录。[174 行原始日志](artifacts/k15-aac-first-output-e306f20b/raw-hilog.log) · [配对检查回执](artifacts/k15-aac-first-output-e306f20b/matched-pair-check.json) · [此前失败](#连续音频-stop-判定包设备复验) · [长等 Stop](#连续音频长等-stop-设备复验)

探针声明零权限，音频设备用例使用包内素材。计划中的 HLS 探针未装包，本次设备轮未执行外部联机。音频探针及自有输出已清退，保留主包 `e13a07e2` 的安装关联，前后只读元数据一致。音频结束后该次启动留待后续安排，20:16:48.664 核对官方停机，HDC 目标与转发均为空。独立复算 55 项构建、33 项源码和 39 项设备归档。六处生成缓存已清理，生产 Engine B 路由与真机 D 待验。[签包及原清单](artifacts/k15-aac-first-output-e306f20b/archive-check.json) · [设备摘要](artifacts/k15-aac-first-output-e306f20b/device-evidence-summary.json) · [清退](artifacts/k15-aac-first-output-e306f20b/cleanup-before-stop.json) · [延后停机](artifacts/k15-aac-first-output-e306f20b/lane-retirement/stop-and-hdc.json) · [构建清理](artifacts/k15-aac-first-output-e306f20b/cleanup.log) · [归档 SHA-256](artifacts/k15-aac-first-output-e306f20b/SHA256SUMS.txt)

## 媒体库内置样片入口复验

2026-11-24，独立签名包 `b99dc407` 与调试候选 `d005e6ae` 共用一次 M0_Phone_Land API 26 x86_64 启动，声明零权限。官方签验回执确认应用证书与 `e13a07e2` 相同，调试配置只授权本次 M0。独立复算 23 项构建、26 项设备归档及包内 56,176 字节样片。该样片的 SHA-256 与安装前检查相符。[签包和样片核验](artifacts/m0-device-d005e6ae-b99dc407/b99/package-proof.json) · [安装前检查](artifacts/m0-device-d005e6ae-b99dc407/b99/preflight.json) · [原归档清单散列](artifacts/m0-device-d005e6ae-b99dc407/archive-check.json)

进程 22519 实际选择「仅本地使用」后，在媒体库点击「用 Engine B 播放内置样片」。22:11:03.576 记录 `sample import failed code=`，错误码为空，界面仍在媒体库。按标签复采未见 Worker、PlayerPage 或首帧。普通 Engine A 对照以及释放、重播均未执行，媒体库到播放器的设备验收未完成。[仅本地点选](artifacts/m0-device-d005e6ae-b99dc407/b99/b-after-local-choice/choose-local-click.json) · [样片点击](artifacts/m0-device-d005e6ae-b99dc407/b99/b-after-local-choice/open-b-fixture-click.json) · [导入日志](artifacts/m0-device-d005e6ae-b99dc407/b99/sample-import-scoped.log) · [按标签复采](artifacts/m0-device-d005e6ae-b99dc407/b99/b-after-local-choice/ring-by-tag.json) · [设备摘要](artifacts/m0-device-d005e6ae-b99dc407/b99/device-evidence-summary.json)

独立应用和自有临时文件已清理，随后主应用回退至原签包 `e13a07e2` 并恢复仅本地。22:15:44.779 的同次官方停机回执确认 HDC 目标和转发均为空。本阶段构建清理回执记录两棵生成目录共 112,571,385 字节、拆除 5 个目录联接，独立复核确认两棵路径当前均不存在。[独立应用清退](artifacts/m0-device-d005e6ae-b99dc407/b99/cleanup-before-stop.json) · [主包回退及停机](N04-http-flv-20261123.md#g-t1-主包回环打开复验) · [构建清理](artifacts/m0-device-d005e6ae-b99dc407/b99/cleanup.json) · [归档 SHA-256](artifacts/m0-device-d005e6ae-b99dc407/SHA256SUMS.txt)

## 内置样片导入提交阶段诊断

2026-11-24，与 `d005e6ae` 正向复验共用一次 M0 启动。独立诊断签包 `74bcce6e` 沿用 `b99dc407` 的样片和调试配置，声明零权限。两份签包的 ZIP 成员只有 ArkTS 字节码和源码映射发生变化，原生库与 56,176 字节样片一致。隔离源码清单只变更 `ImportService.ets`，加入阶段和字节数诊断。[签包核验](artifacts/m0-retest-d005e6ae-74bcce6e/74bc/package-proof.json) · [源码差异回执](artifacts/m0-retest-d005e6ae-74bcce6e/74bc/source-delta.json) · [原清单散列](artifacts/m0-retest-d005e6ae-74bcce6e/archive-check.json)

进程 14387 选择仅本地后，实际点击一次「用 Engine B 播放内置样片」。23:05:47.553 的导入日志记录期望与实际写入均为 56,176 字节，失败阶段为 `commit`，错误码为 `0`。该记录未给出更具体的失败原因。仍未观察到 Worker 或播放器画布，Engine B 入口验收待完成。[仅本地点选](artifacts/m0-retest-d005e6ae-74bcce6e/74bc/one-explicit-local-import/choose-local-click.json) · [一次样片点击](artifacts/m0-retest-d005e6ae-74bcce6e/74bc/one-explicit-local-import/open-b-fixture-click.json) · [导入原始日志](artifacts/m0-retest-d005e6ae-74bcce6e/74bc/import-service-after.log) · [按标签复采](artifacts/m0-retest-d005e6ae-74bcce6e/74bc/one-explicit-local-import/ring-by-tag.json) · [设备摘要](artifacts/m0-retest-d005e6ae-74bcce6e/74bc/device-evidence-summary.json)

诊断应用和自有临时文件已清退，主包保留 `d005e6ae`。共同停机回执在 23:06:47.920 确认 HDC 目标和转发均为空。构建清理记录两处生成路径共 111,591,771 字节，独立复核确认路径均不存在。[诊断清退](artifacts/m0-retest-d005e6ae-74bcce6e/74bc/cleanup-before-stop.json) · [构建清理](artifacts/m0-retest-d005e6ae-74bcce6e/74bc/cleanup.json) · [共同停机](artifacts/m0-retest-d005e6ae-74bcce6e/d005/stop-and-hdc.json) · [主包复验](N04-http-flv-20261123.md#g-t1-主包本地播放与回环取消复验)

## 媒体库 Engine B 起播与重播复验

2026-11-25，独立签名包 `82146e72` 在 M0_Phone_Land API 26 x86_64 完成复验。该包声明零权限，沿用 `74bcce6e` 的证书、单设备调试配置、七个原生库和 56,176 字节样片。两份签包的 ZIP 成员只有 ArkTS 字节码和源码映射发生变化，188 项源码清单中只有 `ImportService.ets` 变更。独立复核复算了签包、32 项构建材料和 39 项设备材料。[包核验](artifacts/k15-library-replay-82146e72/package-proof.json) · [源码差异](artifacts/k15-library-replay-82146e72/source-delta.json) · [原清单散列](artifacts/k15-library-replay-82146e72/archive-check.json)

`74bcce6e` 的样片入口以两个实参调用 `commitCopy`，由默认参数生成取消检查。旧字节码中的这个回调读取调用接收对象，而库的写入队列以普通函数调用该回调，没有传入接收对象。修正后，样片入口显式传入四个实参，取消检查闭包从词法作用域取得当前 `ImportService` 实例。写入队列执行取消检查的字节码一致。此差异对应上轮样片在提交阶段失败和本轮同一样片提交成功的复验范围。[旧包提交失败](#内置样片导入提交阶段诊断) · [补丁](artifacts/k15-library-replay-82146e72/bdiag-sample-import-commit.patch) · [两版字节码摘录](artifacts/k15-library-replay-82146e72/bytecode-excerpts.txt) · [字节码回执](artifacts/k15-library-replay-82146e72/bytecode-proof.json)

| 实际操作 | 设备观测 |
| --- | --- |
| 媒体库专用按钮 | 进程 11776 选择仅本地后实际点击一次「用 Engine B 播放内置样片」。00:15:54.051 完成导入，控制器以 FD 进入 PlayerPage。Worker 线程 12080 在第 1 代、画布 epoch 1 呈现 PTS 0 首帧。实际录得播放画面，24 帧后自然到达 EOS。[点击](artifacts/k15-library-replay-82146e72/one-explicit-local-import/open-b-fixture-click.json) · [导入日志](artifacts/k15-library-replay-82146e72/import-service-after.log) · [起播日志](artifacts/k15-library-replay-82146e72/one-explicit-local-import/raw-hilog.log) · [实际画面](artifacts/k15-library-replay-82146e72/one-explicit-local-import/first-visible-surface/surface.png) |
| 自然结束后重播 | 实际点击「重播」。旧代先关闭并记录 `held=0`。同一 Worker 和画布在第 2 代于 00:17:42.430 再从 PTS 0 呈现首帧，24 帧后再次自然到达 EOS。[重播点击](artifacts/k15-library-replay-82146e72/ordinary-play-after-eos-click.json) · [两代原生日志](artifacts/k15-library-replay-82146e72/native-replay-window.log) |
| 返回媒体库 | 实际按返回，00:17:46.165 第 2 代关闭并记录 `held=0`。随后 `worker_exit code=0`，媒体库显示本轮样片条目。[返回与退场回执](artifacts/k15-library-replay-82146e72/normal-eos-replay.json) · [媒体库条目](artifacts/k15-library-replay-82146e72/owned-library-row-after-back.json) |

本轮覆盖独立探针媒体库专用按钮的起播、重播和返回。同一持久卡片的 Engine A 对照、媒体库路径的暂停与换窗、主包集成和真机 D 仍待验。探针和自有临时文件已清退，主应用保留 `d005e6ae` 的安装关联，前后只读元数据相符。00:18:35.513 核对官方停机，HDC 目标和转发均为空。构建目录、基线镜像和可重建的字节码分析产物合计清理 158,367,003 字节。[设备摘要](artifacts/k15-library-replay-82146e72/device-evidence-summary.json) · [清退](artifacts/k15-library-replay-82146e72/cleanup-before-stop.json) · [官方停机](artifacts/k15-library-replay-82146e72/stop-and-hdc.json) · [构建清理](artifacts/k15-library-replay-82146e72/cleanup.json) · [镜像清理](artifacts/k15-library-replay-82146e72/legacy-cleanup.json) · [归档 SHA-256](artifacts/k15-library-replay-82146e72/SHA256SUMS.txt)

## 主包内置样片导入修复复验

2026-11-25，主树在 `d005e6ae` 的 2,069 项清单上只改了 `ImportService.ets`。样片提交显式传入四个参数，取消检查闭包捕获当前导入服务实例。`5d420a67` 实包字节码以 `ldlexvar` 取得该实例，写入队列调用取消检查的字节码与旧包一致。独立复核复算了主树 2,069 项和 SDK 封存的 31 项。宿主九组覆盖普通文件与播放列表导入、短写、取消和重复样片。[源码差异](artifacts/main-sample-import-5d420a67/source-delta.json) · [补丁](artifacts/main-sample-import-5d420a67/main-sample-import-commit.patch) · [实包字节码](artifacts/main-sample-import-5d420a67/bytecode-excerpts.txt) · [宿主回归](artifacts/main-sample-import-5d420a67/main-host-regression.log) · [原始清单](artifacts/main-sample-import-5d420a67/archive-check.json)

SDK 产出签名 Debug `5d420a67` 和未签名 Release `52a03ef7`。官方回执确认 Debug 沿用 `d005e6ae`、`e13a07e2` 的应用证书和单台 M0 调试配置。两模式声明相同六项权限，含 arm64-v8a 和 x86_64，最低 API 20、目标 API 26，受检 HLS 门控为 `false`。与各自的 `d005e6ae` 构建相比，Release 的 12 个原生库逐字节相同，Debug 四个原生库的差异仅限 GNU Build ID。Release 包内无调试样片和源码映射。两个 Debug 包的 1,553,304 字节内置视频逐字节相同。[包核验](artifacts/main-sample-import-5d420a67/package-proof.json) · [签验](artifacts/main-sample-import-5d420a67/signed-debug-proof.json) · [Build ID 核验](artifacts/main-sample-import-5d420a67/debug-build-id-proof.json)

M0_Phone_Land API 26 x86_64 以 `install -r` 装入主机签包，保留相同应用身份、版本和安装时间，更新时间从 `1795531978674` 变为 `1795538865033`。实际安装回执与随后启动的进程 3759 关联。仅本地模式下，在文件页点击「示例视频（非 Picker）」，00:49:22.913 记录导入成功，媒体库只新增本轮的样片一项。实际点击该条目后，Engine A 以 FD 打开，SDK 报告时长 75,000 ms、320 × 180，并输出首帧。暂停后的裁图显示合成样片在 0.733 秒、第 11 帧。实际按返回回到该条目，SDK 确认释放。[安装控制](artifacts/main-sample-import-5d420a67/new-install-control.json) · [样片点击](artifacts/main-sample-import-5d420a67/sample-click.json) · [导入日志](artifacts/main-sample-import-5d420a67/sample-import-same-pid.log) · [FD 与首帧日志](artifacts/main-sample-import-5d420a67/raw-HYMETRIC.log) · [实际画面](artifacts/main-sample-import-5d420a67/own-sample-surface/surface.png) · [返回回执](artifacts/main-sample-import-5d420a67/sample-normal-release.json)

同一内置资源先前在 `d005e6ae` 的普通入口报空错误码，本轮覆盖该入口的提交、起播与返回。当时仍待复验的范围包括该构建的 75 秒自然结束、系统选择器和生产 Engine B 路由。通过应用界面只删除本轮样片，媒体库复核为原有的 4 项媒体与 7 张播放列表，仍为仅本地。此次停机时设备保留 `5d420a67`，原 `d005e6ae` 和 `e13a07e2` 签包留作回退。00:53:59.243 核对官方停机，HDC 目标和转发均为空。设备封存 35 项通过复核，SDK 可重建目录清理回执合计 309,070,563 字节。[旧包内置样片记录](N04-http-flv-20261123.md#g-t1-主包回环打开复验) · [设备摘要](artifacts/main-sample-import-5d420a67/device-evidence-summary.json) · [媒体库恢复](artifacts/main-sample-import-5d420a67/library-restored.json) · [停机](artifacts/main-sample-import-5d420a67/stop-and-hdc.json) · [构建清理](artifacts/main-sample-import-5d420a67/cleanup.json) · [归档 SHA-256](artifacts/main-sample-import-5d420a67/SHA256SUMS.txt)

## 主包内置样片自然结束复验

2026-11-25，在 M0_Phone_Land API 26 x86_64 启动已安装的签名 Debug `5d420a67`。主机签包散列、上次 `install -r` 回执和本轮前后只读包元数据相符，设备包散列字段为空。进程 5132 在文件页点击「示例视频（非 Picker）」，新增一项 1,553,304 字节的内置样片。实际点击该条目后，Engine A 通过 FD 打开，记录 `gen=1` 和 320 × 180 首帧。[签包与设备关联](artifacts/main-sample-natural-eos-5d420a67/archive-check.json) · [导入](artifacts/main-sample-natural-eos-5d420a67/raw-ImportService.log) · [媒体库点击](artifacts/main-sample-natural-eos-5d420a67/sample-player-open.json)

同一轮从首帧回调到 SDK `completed` 为 74.664 秒，从 `playing` 回调起为 74.623 秒。播放中未暂停或定位，SDK 终点是 75,000 ms，PlayerPage 随后记录 `ended`。界面显示「播放结束」与「重播」。实际返回后 SDK 确认释放。[SDK 原始记录](artifacts/main-sample-natural-eos-5d420a67/raw-AvProbe.log) · [播放代次](artifacts/main-sample-natural-eos-5d420a67/raw-HYMETRIC.log) · [页面完成](artifacts/main-sample-natural-eos-5d420a67/raw-PlayerPage.log) · [终态截图](artifacts/main-sample-natural-eos-5d420a67/terminal/surface.png) · [返回释放](artifacts/main-sample-natural-eos-5d420a67/sample-normal-release.json)

通过媒体库只删除本轮导入的一项，恢复 4 项媒体、7 张播放列表和仅本地模式。09:57:39.813 核对 M0 已停机，HDC 目标和转发均为空。此次验收覆盖该签包通过内置入口的自然结束。当时仍待复验的范围包括系统选择器、生产 Engine B 和 D 级验收。[媒体库恢复](artifacts/main-sample-natural-eos-5d420a67/library-restored.json) · [官方停机](artifacts/main-sample-natural-eos-5d420a67/stop-and-hdc.json) · [归档 SHA-256](artifacts/main-sample-natural-eos-5d420a67/SHA256SUMS.txt)

## 主包系统文件选择器复验

2026-11-25，在 M0_Phone_Land API 26 x86_64 保留签名 Debug `5d420a67`。先后两次从「导入文件」打开真实系统文件选择器并进入下载目录。已复制并核对 291,706 字节的自有合成视频，辅助功能树均未找到唯一同名条目，两次均未导入。记录范围止于选择器的可见条目。[直接复制两次观察](artifacts/main-file-picker-5d420a67/direct-transfer-summary.json)

随后用零权限调试工具 `ce7f6a14` 经系统保存选择器在自有目录保存同字节的 `L13-1124-A.mp4`。第一次选择列表已见唯一同名行，采集脚本仍要求顶栏显示目录名，因此在点选前退出。调整采集脚本后，进程 3980 从文件页再次打开普通系统选择器，实际点选该行。界面报告「完成 1 · 失败 0 · 跳过 0」，媒体库新增一项且总数为 5。[系统保存](artifacts/main-file-picker-5d420a67/save-l13-1124-a.json) · [首次列表观察](artifacts/main-file-picker-5d420a67/visible-before-header-fix/provider-picker-navigation.json) · [实际点选](artifacts/main-file-picker-5d420a67/picker-owned-row-click.json) · [导入状态](artifacts/main-file-picker-5d420a67/picker-import-status.json)

同一进程点击媒体库条目，Engine A 通过 FD 打开，`gen=1`，SDK 标称时长 6,000 ms、画面 352 × 198 并输出首帧。自然结束时 SDK 报 6,013 ms，PlayerPage 记录 `ended`，界面显示「播放结束」与「重播」。实际返回后 SDK 确认释放。[播放代次](artifacts/main-file-picker-5d420a67/raw-HYMETRIC.log) · [SDK 原始记录](artifacts/main-file-picker-5d420a67/raw-AvProbe.log) · [页面记录](artifacts/main-file-picker-5d420a67/raw-PlayerPage.log) · [终态截图](artifacts/main-file-picker-5d420a67/terminal/surface.png) · [返回释放](artifacts/main-file-picker-5d420a67/picker-file-normal-release.json)

通过媒体库界面只删本轮导入项，恢复 4 项媒体、7 张播放列表和仅本地模式。设备侧按唯一条目和散列核对后删除自有保存文件与目录，卸载调试工具。原安装回执及本轮前后只读包元数据关联到同一主机签包，设备包散列字段为空。11:12:44.964 核对官方停机，HDC 目标和转发均为空。本轮验收限于该系统 FILE 入口的一条本地合成 MP4。[媒体库恢复](artifacts/main-file-picker-5d420a67/library-restored.json) · [清退](artifacts/main-file-picker-5d420a67/exact-owned-storage-removal.json) · [官方停机](artifacts/main-file-picker-5d420a67/stop-and-hdc.json) · [关联与归档](artifacts/main-file-picker-5d420a67/archive-check.json) · [SHA-256](artifacts/main-file-picker-5d420a67/SHA256SUMS.txt)

## 连续音画自然轮采样超时

2026-11-25，独立签名包 `246ac202` 在 M0_Phone_Land API 26 x86_64 运行。包为零权限，官方签验回执确认其证书链与 `9a2b4f3e` 相同，调试配置仍授权同一台 M0。包内样片与早期独立音画探针逐字节相同。已复算 42 项签包输入和 26 项设备材料。包内双 ABI 具有补齐的 RELRO 文件页覆盖，并保有 16 KiB 加载对齐、NOW 和不可执行栈。[签包核验](artifacts/k15-continuous-av-246ac202/package-proof.json) · [签包输入](artifacts/k15-continuous-av-246ac202/APP-RELRO.sha256) · [资料散列](artifacts/k15-continuous-av-246ac202/archive-check.json)

实际点击「Start playback」后，进程 4188 的第 1 轮成功创建 ImageReceiver。第一次读到图像后，采集在 75 ms 上限内未取得符合时间戳和媒体位置条件的后置音频样本，于 01:54:54.870 报 `audio sample after image unavailable`。终态为提交 1 帧、核对 0 帧，未取得可验收的像素、逐帧音画偏差或音频和视频 EOS。取消由采集失败触发，日志记录视频停止及音频清退成功。设备页面显示播放检查失败，未取得 Stop 按钮启用窗口，用户未执行 Stop。[开始点击](artifacts/k15-continuous-av-246ac202/natural-start-click.json) · [取图等待源码](artifacts/k15-continuous-av-246ac202/capture-wait-source.txt) · [16 行原始日志](artifacts/k15-continuous-av-246ac202/raw-hilog.log) · [界面状态回执](artifacts/k15-continuous-av-246ac202/control-receipt.json)

音频记录 `start_au=6`、总计 33 个访问单元、已解码 33,792 帧、已交付 21,504 帧 PCM。媒体尾帧位置为 28,796，差额为媒体尾前 7,292 帧内部静音。终态另报 `unknown_media=35`、`missing_clock=0`，最后原始帧位为 18,912，原始时间戳为 275,369,408,120 ns，推进 9 次。采集等待窗内的设备样本发布时刻未取得。另一次宿主对照的 36 ms 是注入条件。[设备摘要](artifacts/k15-continuous-av-246ac202/device-evidence-summary.json)

本轮是连续音画探针的自然播放失败记录。自然完成、同步偏差和真实 Stop 仍待设备复验。独立探针和自有临时路径已清退，`5d420a67` 主应用保留，前后只读元数据相符。01:55:58.900 核对官方停机，HDC 目标和转发均为空。[清退](artifacts/k15-continuous-av-246ac202/cleanup-before-stop.json) · [官方停机](artifacts/k15-continuous-av-246ac202/stop-and-hdc.json) · [归档 SHA-256](artifacts/k15-continuous-av-246ac202/SHA256SUMS.txt)

## 连续音画补给与时钟复验

2026-11-25，独立包 `8b87a5a7` 在 M0_Phone_Land API 26 x86_64 复验。第一次启动受锁屏阻断。另一次冷启动在同一探针进程接受两次实际「Start playback」。自然轮提交 1 帧、确认 0 帧。第二轮提交 2 帧、确认 1 帧，像素标记为 0，偏差区间为 12.667–32.667 ms。此后两轮的采集均超时并完成音视频取消及清退。未取得自然 EOS 或用户 Stop。[签包与试次](artifacts/k15-continuous-av-refill-8b87a5a7/README.md) · [原始日志](artifacts/k15-continuous-av-refill-8b87a5a7/raw-hilog.log)

自然轮最后一个原始样本发表于截止后，且样本时间戳早于图像读完。第二轮采集时的原始样本缺少可用媒体映射，音频日志记录 2,772 个中间静音帧。两次设备启动均清退探针，保留宿主签包 `5d420a67` 对应的设备只读包元数据，官方核对 HDC 目标和转发均为空。[时钟差值与复核范围](artifacts/k15-continuous-av-refill-8b87a5a7/README.md#音频时钟记录) · [归档清单](artifacts/k15-continuous-av-refill-8b87a5a7/SHA256SUMS.txt)

## 连续音画 V4 采样复验

2026-11-25，独立包 `e4dff197` 在 M0_Phone_Land API 26 x86_64 的进程 2978 中接受两次实际「Start playback」。第一轮提交 1 帧、确认 0 帧。第二轮提交 2 帧、确认 1 帧，像素标记为 0，音画偏差区间为 92.667–132.667 ms。两轮均因等待后置音频样本超时，随后完成音视频取消与清退。两轮均未取得自然 EOS 或用户 Stop。[设备记录](artifacts/k15-continuous-av-timing-e4dff197/README.md) · [39 行原始日志](artifacts/k15-continuous-av-timing-e4dff197/raw-hilog.log)

两轮最后一个原始样本均有媒体映射并在截止前发布，样本时间戳分别早于图像读取完成 22.556562 ms 和 2.879529 ms。第二轮后一次采集仍读到已用于上帧的帧位 7,392 及其时间戳。两轮取消前均未记录到中间静音。探针和自有临时路径已清退，`5d420a67` 对应的设备包元数据前后一致。10:08:37.599 核对官方停机完成，HDC 目标和转发均为空。[时钟差值](artifacts/k15-continuous-av-timing-e4dff197/README.md#音频时钟记录) · [清退](artifacts/k15-continuous-av-timing-e4dff197/cleanup-before-stop.json) · [官方停机](artifacts/k15-continuous-av-timing-e4dff197/stop-and-hdc.json) · [归档清单](artifacts/k15-continuous-av-timing-e4dff197/SHA256SUMS.txt)

## 连续音画 V5 设备诊断

2026-11-25，签名探针 `a358077a` 在 M0_Phone_Land API 26 x86_64 启动。进程 3044 接受一次「Start playback」，提交 23 帧并取得像素标记 0–22。23 条取图记录均有带媒体映射的音频下界，时间戳早于发布，发布早于取图。各行保留约 75 ms 的旧截止时间。采集工具随后在本地用同一份封存日志补齐报告，独立复核的取图结果相符。[签包核验](artifacts/k15-continuous-av-event-clock-a358077a/package-proof.json) · [实际开始](artifacts/k15-continuous-av-event-clock-a358077a/natural-start-click.json) · [63 行原始日志](artifacts/k15-continuous-av-event-clock-a358077a/raw-hilog.log) · [离线报告回执](artifacts/k15-continuous-av-event-clock-a358077a/collector-finalization.json)

音频收到输入与输出 EOS，95 个访问单元解码并交付了 97,280 帧 PCM。静音始于素材尾帧 97,280，尾后共记录 9,712 帧静音。视频收到输入 EOS，排空前报 `invalid_state`，操作字段为 `audio clock ended before video drain`。视频取消并完成清退，输出 EOS 未出现。逐帧配对只在成功排空后执行，本轮每行的后置字段均为占位值。末次时钟按源代码映射到 2,005,333 µs，待调度视频帧的 PTS 未写入日志，逐帧后界仍缺。75 ms 窗口、150 ms 偏差、自然音画 EOS 与用户 Stop 均待复验。[独立复核与逐帧数据](artifacts/k15-continuous-av-event-clock-a358077a/device-review.json)

独立探针及本轮临时路径已清退，主包 `5d420a67` 的只读设备元数据前后一致。11:25:39.150 核对 M0 已停机，HDC 目标和转发均为空。[清退](artifacts/k15-continuous-av-event-clock-a358077a/cleanup-before-stop.json) · [官方停机](artifacts/k15-continuous-av-event-clock-a358077a/stop-and-hdc.json) · [封存来源](artifacts/k15-continuous-av-event-clock-a358077a/archive-check.json) · [归档 SHA-256](artifacts/k15-continuous-av-event-clock-a358077a/SHA256SUMS.txt)

## 连续音画渲染帧位复验

隔离签名包 `2c7bf97e` 在 M0 的一次正常启动中呈现了合成样片全部 24 帧，音视频输入和输出均到达 EOS。音频解码和交付各记录 97,280 帧。首个未通过的音画配对滞后上界为 452.667 ms，预算为 150 ms，严格配对为 0/24。用户 Stop 仍待实测。 [设备回执](artifacts/k15-av-ledger-2c7bf97e/verification.json)

## 连续音画采样与停止复验

签名探针 `7b0b8a93` 在 M0 呈现全部 24 帧并自然结束。第二轮通过普通界面点击已启用的停止按钮，音频和视频均取消并释放。自然播放的严格音画配对通过 21/24 帧。第 16 和 22 帧的迟滞上界分别为 159.334 和 179.334 ms，超过 150 ms 阈值。第 23 帧缺少图像读回后的音频时钟样本。 [逐帧与停止验收](artifacts/k15-av-sampling-7b0b8a93/verification.json)

## 连续音画尾帧时钟复验

签名探针 `43fa38f3` 在 M0 呈现全部 24 帧并自然结束。第二轮通过普通界面点击停止，音频和视频均取消并释放。尾帧取得图像读回后 2.460 ms 的原生音频时钟样本，迟滞上界为 116.001 ms。整段有 20/24 帧符合 150 ms 门槛，另外四帧的迟滞上界介于 159.334 与 209.334 ms。 [逐帧验收](artifacts/k15-av-final-sample-43fa38f3/verification.json)

## API 15 原生时间戳复验

签名探针 `3453a317` 在 M0 通过 24 帧自然播放和普通界面停止。严格音画配对有 18/24 帧符合 150 ms 阈值，首个失败帧的迟滞上界为 232.667 ms。六个失败帧的下一条原生时间戳间隔仍约 100–105 ms。API 15 候选继续保留为隔离实验。 [逐帧与时钟验收](artifacts/k15-av-native-clock-api15-3453a317/verification.json)

## 连续音画 V5.1 尾部复验

2026-11-25，`762a45b8` 首次尝试止于预检。M0_Phone_Land 未运行，另一模拟器已运行，共享传输目标的归属未确认。此轮未启动 M0、安装探针或变更传输。随后为 M0 绑定并核对独占回环端口 14151，再在 API 26 x86_64 启动独立探针。[首次预检](artifacts/k15-continuous-av-audio-tail-762a45b8/environment-preflight-block.json) · [独占端口回执](artifacts/k15-continuous-av-audio-tail-762a45b8/endpoint-binding.json) · [签包核验](artifacts/k15-continuous-av-audio-tail-762a45b8/package-proof.json)

进程 4281 接受一次「Start playback」，提交 2 帧并识别标记 0 和 1，两帧均取得带媒体映射的音频下界。音频收到输入与输出 EOS，95 个访问单元解码并交付 97,280 帧 PCM。首次静音在帧位 20,480，末媒体帧位为 105,958，之前和之后分别记录 8,678 与 14,408 帧静音，合计 23,086。末次原始时钟帧位为 109,152，未映射媒体计数为 428，最长时钟查询为 18.952705 ms。[实际开始](artifacts/k15-continuous-av-audio-tail-762a45b8/natural-start-click.json) · [21 行原始日志](artifacts/k15-continuous-av-audio-tail-762a45b8/raw-hilog.log) · [独立复核](artifacts/k15-continuous-av-audio-tail-762a45b8/device-review.json)

尾部保护要求的末媒体帧位是 97,280，本轮未满足。视频在输入 EOS 前因 `audio clock ended before video drain` 而取消，未取得两路自然 EOS 或逐帧后置配对。本轮止于标记 1，`a358077a` 在标记 22 后的终尾情形仍待复验。75 ms 窗口、150 ms 偏差及用户 Stop 待验。

探针和自有路径已清退，主包 `5d420a67` 的只读设备元数据前后一致。12:16:12.322 核对官方 M0 停机，14151 已无活动监听。HDC 详细列表仍列该端口为 `Offline`，定向移除的响应正文为 `[Fail]No target available`。其它会话、目标和转发记录前后相符。[清退](artifacts/k15-continuous-av-audio-tail-762a45b8/cleanup-before-stop.json) · [官方停机与目标记录](artifacts/k15-continuous-av-audio-tail-762a45b8/stop-and-hdc.json) · [定向移除回执](artifacts/k15-continuous-av-audio-tail-762a45b8/owned-tconn-remove.json) · [封存来源](artifacts/k15-continuous-av-audio-tail-762a45b8/archive-check.json) · [归档 SHA-256](artifacts/k15-continuous-av-audio-tail-762a45b8/SHA256SUMS.txt)

## FAST 请求与实际音频路由复验

2026-11-26，M0 运行签名探针 8944c67b。48 kHz 样片两轮请求 FAST 均收到成功回执，SDK 在启动后和释放前四次均回报 NORMAL。自然播放提交 24 帧并到达音视频 EOS，17 帧符合 150 ms 严格配对上限，最大超限值为 212.667 ms。第二轮从可用的普通停止按钮触发取消，两路均释放。真机 FAST 能力及 K-15 生产路径待验。[逐帧及路由记录](artifacts/k15-av-fast-8944c67b/verification.json) · [原始日志](artifacts/k15-av-fast-8944c67b/raw-hilog.log)

## 44.1 kHz 立体声转换候选

2026-11-26，隔离候选接入 AAC 解码、48 kHz 立体声转换与原生渲染缓冲区。Matroska 的毫秒精度在明确的测试入口补偿。宿主用例用已解码的合成数据和 SDK 替身验证 90112 个 44.1 kHz 输入帧转换为 98082 个 48 kHz 输出帧，覆盖队列、PTS、EOS 与 Stop。转换与原有连续音画用例各通过 10 项。官方 SDK 已构建并验证独立签名包 e3c96f7b。设备输出、5.1 实际声道布局和生产播放接入待验。[宿主与签名证据](artifacts/a03-44100-build-e3c96f7b/verification.json)

模拟器首次安装 e3c96f7b 时，原 24 帧样片自然结束并通过普通 Stop。此次严格配对为 0/24。新增立体声样片抵达渲染器配置，平台的 ADTS 标记与实际负载冲突。两轮均在首个访问单元提交前停止。诊断包已卸载并核对原应用元数据。[原生事件与清理](artifacts/a03-stereo-native-e3c96f7b/a03-device-review.json)

修正版 efc81948 为该合成 AAC 样片校验并补齐 ADTS 帧头，保留原 PTS。M0 原生路径从 88 个访问单元解码 90112 个 44.1 kHz 双声道帧，转换并交付 98082 个 48 kHz 双声道帧，输入和输出均到达 EOS。另一轮实际点击停止时已交付 53040 帧，渲染器在 EOS 前完成清退。原 24 帧样片自然结束和普通停止通过，20 帧满足 150 ms 严格配对上限。生产播放器和实际多声道布局待验。[修正后设备证据](artifacts/a03-stereo-native-efc81948/verification.json)

## 应用内本地 AAC 切换验证

2026-11-26，隔离签名启动包 `546db79d` 在 M0 以 Engine A 播放本地视频并回调首帧。应用确认原播放器已释放后，关闭了调用方文件描述符，原生 AAC 会话进入待播放状态。播放位置由 700 ms 推进至 1,100 ms，两次暂停采样均为 1,100 ms。继续播放的日志再次进入播放态，随后出现 InvalidData（10），未取得持续恢复、停止回切或自然结束的验收结果。诊断包已卸载，原应用元数据及可读文件指纹一致。该结果属于模拟器诊断路径，普通产品入口和真机 D 仍待验。[SDK 封存回执](artifacts/k15-local-aac-build-d8602fd8/verification.json) · [切换记录和清退核验](artifacts/k15-local-aac-launcher-546db79d/verification.json)

同一个签名包复跑时，首次暂停位置稳定在 400 ms，继续后推进到 1,200 ms。再次暂停后按下停止，原生会话确认清退，随后同一进程重新打开 Engine A 并收到新首帧。此次覆盖交接、暂停、继续、暂停态停止及回切；自然播放结束处的 InvalidData 仍待定位。原应用数据指纹和包元数据前后一致。[位置和回切回执](artifacts/k15-local-aac-launcher-546db79d/v3/device-summary.json) · [原始状态记录](artifacts/k15-local-aac-launcher-546db79d/v3/ProbePage-observed.json)

自然结束诊断候选通过 19 组宿主检查和官方 SDK Debug 构建，签名包为 `2fbdcb39`。宿主复现了编解码器在结束标记中重复上一块 PCM 时的时间戳错误。只有输入访问单元计数、输入输出时间戳及 PCM 字节均满足校验时才丢弃重复内容。新诊断也会显示具体失败操作。原模拟器错误的操作字段当时未记录，仍需新包复验。[宿主测试与签名回执](artifacts/k15-natural-eos-build-2fbdcb39/verification.json)

`2fbdcb39` 在 M0 再次通过引擎交接、暂停、继续、主动停止和回切首帧。另一轮连续播放在最后一次位置回报 1,600 ms 后出现 InvalidData。原生诊断记录的操作为 `noncontiguous PCM presentation time`。仍需定位实际时钟异常并复验自然结束。[模拟器回执与日志](artifacts/k15-natural-eos-build-2fbdcb39/verification.json)

签名诊断包 `7edea8b9` 在 M0 记录了自然结束失败的输入与输出。解码器已收到 88 个访问单元并交付 90,112 个 PCM 帧，最后一块时间戳为 1,997 ms。随后 SDK 在结束标记里返回了一个时间戳为 1,974 ms、含 1,024 帧的块。输入标记含 SDK 在提交解码之前已剥离的 `CODEC_DATA`，区别于当时连续性检查读取的原始标记。该轮未保留用于比对的前序 PCM，重复内容待复验。正常引擎交接与主动停止再次通过，独立诊断包已卸载。[原始时间戳记录](artifacts/k15-aac-tail-trace-7edea8b9/verification.json) · [媒体样片的独立解码参考](artifacts/k15-natural-eos-build-2fbdcb39/fixture-timestamp-reference.json)

普通播放器接入评审核对了条目切换、应用文件描述符和 AVSession 的调用链。现有 `PlayerController` 可以为用户显式选择的条目统一协调引擎移交。接入仍需传播原生播放状态、明确何时支持定位和倍速，并在回退前确认原生会话释放。[普通播放器接入评审](artifacts/k15-normal-playback-integration-review-b83c4308/review.md)

签名包 `ff3646c8` 改为使用提交给解码器的标记检查输入连续性，并保留最近两块完整 PCM 的原始时间戳和内容。21 组宿主检查通过。M0 的自然结束轮观察到输入连续、参考块已记录，SDK 的 1,974 ms 结束块内容与同时间戳的参考块不同，候选按原规则报时间戳错误。主动停止和回切仍通过。后续要核对该块与其他缓冲槽的关系，并保留合法的带数据结束块。[宿主、构建和设备记录](artifacts/k15-aac-tail-match-ff3646c8/verification.json) · [SDK 音频解码说明](https://developer.huawei.com/consumer/cn/doc/HarmonyOS-Guides/audio-decoding/)

签名包 `be00a383` 把普通 PCM 的原始时间戳和长度与已提交的 AAC-LC 访问单元逐一匹配。仅在全部输入已完整解码、收到纯结束标记且尾块指向已处理的精确时间戳时，才把该尾块视为结束附带数据。24 组宿主检查通过，包含保留携带新时间戳的有效结束帧。M0 的 88 个访问单元对应 90,112 个 PCM 帧，处理 1,974 ms 的旧时间戳结束块后，播放于 2,000 ms 正常结束。引擎交接、暂停继续、主动停止和回切首帧均通过。测试包已卸载，原应用指纹一致。普通播放器入口和真机仍待验。[自然结束与清退证据](artifacts/k15-aac-tail-accounting-be00a383/verification.json)

## 普通媒体库入口候选

候选 `e3ac5047` 在媒体库单项选择中提供显式的本地 AAC 调试入口。9 项宿主检查覆盖 A 释放后二次接管、预输出拒绝时使用原文件描述符重开 A、前台失效清退和重开后 AVSession 恢复。DevEco 生成签名 Debug `52b8b6d7` 及原生桥默认关闭的 Release `6744f87c`。模拟器首轮打开了普通媒体库和系统文件选择器，选择器未列出直接写入下载目录的测试样片，尚未到达播放。测试包和样片已清退，原应用数据通过核对。复验改用系统保存入口生成文件授权。[宿主、构建和首次执行记录](artifacts/k15-normal-controller-52b8b6d7/verification.json)
