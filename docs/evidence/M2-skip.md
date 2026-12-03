# P-12 跳过片头/片尾证据

> `TC-P12-001` 于 2026-11-23 在普通签名包 `b28ab668` 上通过模拟器 E 复验。P-12 保持 `[~]`，真机及其他完成策略待验。[正式复验](#2026-11-23-tc-p12-001-主包正式复验)
>
> 2026-11-17 的模拟器截图分属多次安装。保存的签名包 `4ea51c5f` 对应 `p12n`，安装后留存画面显示撤销结果。[截图与安装归属](#3-历史设备截图与安装归属)
>
> 设备为 M0_Phone_Land 模拟器（1320 × 2232，API 26）。
>
> `p12n` 的签名包为 `4ea51c5f1a06a1822c0a36c9607b80c44a64e7ed5443847f2b02553fbb1d9c04`（9,122,848 B），未签名包为 `9696c3c2ad0acf6ec011880814262739d6c459946b238da487377f149120483c`（9,026,907 B），源码清单为 `fc74039b5513b4169adf98444fec985707496a2f2535c3a4a7c28a825f4382e2`。[装机包校验清单](artifacts/p12-SHA256SUMS.txt)
>
> 11 月 17 日引擎重建后的源码清单为 `cf90f4acdc843f77246a6c0e0fe3a10b4a57b5597672be0d016643dc12ea56ba`，未签名包为 `a52477c8631d4f024e1d5c58a024e6ec49ce81b82fd641777ac3d9214de47e90`（9,055,859 B）。当时缺少签名凭据，未安装复验。[引擎重建版校验清单](artifacts/p12-final-SHA256SUMS.txt)

## 1. 范围

- 手动标记：在播放位置记录片头/片尾起点与终点；片头、片尾可分别设置；同一条目重新标记会保留另一段。
- 记忆：按 library itemId 存入 `filesDir/skip_segments.json`；重启/重装保留。
- 提示与跳转：进入片头/片尾区间显示“跳过片头/片尾”胶囊 5 秒；点按 seek 到区间终点（片尾到 duration）；成功后显示“已跳过 · 撤销”5 秒；撤销回跳前位置。
- 全局关闭：播放器“跳过片头/片尾”面板内 toggle，持久化到 `playback.skipSegments`；关闭后不显示提示，标记保留。
- 安全/健壮：严格 JSON 校验（itemId 1..128 且唯一、时间有限、取整后 end≥start+500ms、-1/-1 表示未设置），异常文件 fail-closed 且拒绝写入；tmp+fsync、主→.bak→主交换。
- 未实现：自动识别（黑帧/音频指纹）、剧集继承、片尾自动下一集、多段片头。

## 2. 代码

| 文件 | 内容 |
|---|---|
| `features/player/SkipSegmentRepository.ets` | 新增：按 itemId 的标记 JSON、严格加载、原子保存、clear/save 快照回滚、10000 条上限 |
| `pages/PlayerPage.ets` | 状态/生命周期、打开与切源加载、timeUpdate 区间检测、提示/撤销胶囊、标记 sheet、A-B 冲突拒绝、完成态撤销恢复 |
| `data/SettingsRepository.ets` | `playback.skipSegments` 默认 true、setter |
| `resources/base|en_US/string.json` | skip_title/skip_hint |

## 3. 历史设备截图与安装归属

2026-11-23 独立复核比对 10 张留档截图与 66 张原图中的同散列文件，再按宿主文件时间核对 14 次成功安装。第 66 张是 `p12n` 成功安装后唯一留存截图。画面时码用于标注截图。同一构建内的标记写入、跳过前后位置、5 秒撤销窗口和同一条目重启仍待取证。[独立归属复核](P12-historical-attribution-20261123.md) · [截图 SHA-256 清单](screenshots/M2/skip/SHA256SUMS.txt)

| 留档截图 | 原图编号 | 安装区间 | 观察 |
|---|---|---|---|
| [skip-sheet-unset.jpg](screenshots/M2/skip/skip-sheet-unset.jpg) | 04、16、34 | `p12a`、`p12b` | 片头和片尾均未设置，终点按钮禁用。 |
| [skip-intro-marked.jpg](screenshots/M2/skip/skip-intro-marked.jpg) | 17 | `p12a` | 界面确认保存片头 0:02–0:07。 |
| [skip-outro-marked.jpg](screenshots/M2/skip/skip-outro-marked.jpg) | 28 | `p12a` | 界面确认保存片尾 0:24–0:27，片头仍显示。 |
| [skip-prompt-intro.jpg](screenshots/M2/skip/skip-prompt-intro.jpg) | 35 | `p12c` | 画面时码 6.733 s 时显示「跳过片头 0:07」。 |
| [skip-disabled-no-prompt.jpg](screenshots/M2/skip/skip-disabled-no-prompt.jpg) | 42 | `p12c` | 画面时码 4.267 s 时未见提示，关闭操作见历史记录。 |
| [skip-enabled-toggle.jpg](screenshots/M2/skip/skip-enabled-toggle.jpg) | 43 | `p12c` | 全局开关开启，两段已有标记仍显示。 |
| [skip-restart-prompt.jpg](screenshots/M2/skip/skip-restart-prompt.jpg) | 44 | `p12c` | 画面时码 6.400 s 时再次出现片头提示，强制停止和重启见历史记录。 |
| [skip-prompt-outro.jpg](screenshots/M2/skip/skip-prompt-outro.jpg) | 46 | `p12c` | 画面时码 26.600 s 时显示「跳过片尾 0:27」。 |
| [skip-after-skip-undo.jpg](screenshots/M2/skip/skip-after-skip-undo.jpg) | 54 | `p12f` | 画面时码 7.867 s 时显示「已跳过」和「撤销」。 |
| [skip-undo-result.jpg](screenshots/M2/skip/skip-undo-result.jpg) | 66 | `p12n` | 画面时码 5.467 s 时显示「已撤销跳过」，片头提示恢复。 |

历史库记录中的 `chapter_demo.mp4` 为 30,000 ms、1,893,481 字节。宿主同名候选文件的大小及时长一致，SHA-256 为 `250d29ef5dcdcdbe541f792b068e9eab0e23eaee652841721d73b41a0f427287`。历史设备端文件散列缺失。[宿主测试片](../test-media/chapter_demo.mp4)

## 4. 残余

- 自动规则/剧集继承/片尾下一集未实现（D/M3）。
- A-B 循环开启时拒绝跳过并 toast，未实现“暂停循环后跳过”选择。
- 标记按 itemId 记忆；删除后重建条目可能丢失标记；无 fingerprint/series key。
- 未做 100 文件、超长/恶意 JSON 的设备模糊测试；严格校验只做代码审查。
- 播放器子面板英文 locale 仍中文（既有残余）。
- 未纳入 L-20 备份。
- P2（后续补丁）：teardown `p.release()` 失败增加 150ms 退避重试一次；仍失败时保留 player/source/fd，并允许再次 `release()` 重试；ProbePage release 失败不再关闭 raw fd，保留 engine 引用。残余：close 完成竞态与 close 失败记录仍为 P2，需设备/后续验证。
- P2：连续切源“失败→成功”时，页面可能在成功回调中丢失旧库 fd 的 `previousLibrary` 引用，延迟到下一次切源/页面释放才关闭。
- **最终 HAP 未签名、未安装**：无 keystore 密码，最终 `a52477c8` 未做设备回归；引擎重建（一次 open 一个 AVPlayer）只经过静态复核与构建。
- D/C 未验收。

## 5. 结论

- 早期安装记录保存了手动标记、提示、重启后提示和跳过界面的画面。签名包 `4ea51c5f` 留存撤销结果画面。
- **代码复核**：第 19 轮 PASS，无 P0/P1。引擎从“复用 AVPlayer”改为“一次 open 一个 AVPlayer”；切源、stop/reset 后、release 失败重试均重建实例，旧实例回调因 `player !== p` 失效；`sourcePhase`/`initializedIntent`/`openIntentSeq` 隔离旧 initialized/原生 error/Promise continuation；controller 不再回滚身份，失败时 `currentSpec` 与身份一致；显式 start override 区分目标 0 与未指定。
- **残余 P2**：teardown release 失败无受控重试；连续切源失败→成功可能延迟关闭旧库 fd。
- **未完成**：最终源码（`cf90f4ac`）的 unsigned HAP `a52477c8` 因无签名凭据未安装，最终引擎重建版没有设备回归；自动识别/剧集继承/片尾下一集未实现；D/C 未验收。
- 11 月 17 日留档仍记为 `[~]`。当时缺少 `TC-P12-001` 的同构建设备记录。[正式用例](../research/94-test-matrix.md#56-06-播放控制手势uip-01p-18g-01g-20)
- **后续补丁（P-12 复核 PASS 之后）**：teardown release 一次退避重试 + 显式再次 release 重试；ProbePage release 失败保留 raw fd/engine。ProbePage 生命周期独立复核：P1 已闭合，2 × P2（重复 close 的迟到完成、close 失败记录/重试）。当前源码 `284917814b1c79576106da67473daed7652c4094f44a88bda7729194fbbe8a0f`，unsigned `402694ca328a021a5ca70f42626292515a8f3d091f4d53ed3d43a5d2d4bc9a2b`（`artifacts/m2current-SHA256SUMS.txt`）；设备未验证。

## 2026-11-23 P-12 与 G-07 取样受阻

API 26 x86_64 模拟器核对已装应用的 bundle 与版本，并按此前签名和安装记录关联 `c2957574`。`TC-P12-001` 与 `TC-G07-001` 均停在打开样本之前。文件散列已核对，本轮在系统选择器中未找到预期的 MP4、目录及备用 MKV 控件。点按内置示例入口后库仍为 4 项，未出现示例条目或后续播放。已清理本轮文件并核对原设置。[此前主包装机](F4F5-library.md#l-15-最近添加索引主包复验)

本轮结果为 `fixture_open_blocked`。取样记录 SHA-256 为 `bc6f5c52c43e9f50b14d6f37ca77608d712f78f05dc7170e91b5398e35987f0f`。本轮止于样本选择。[此前截图归属](#3-历史设备截图与安装归属)

### P-12 下载入口取样受阻

2026-11-23，API 26 x86_64 模拟器使用普通签名包 `35b933ed` 尝试通过下载取得 P-12 样本。宿主已完整取得 Blender Foundation 的《Sintel》预告片，共 4,372,373 字节，SHA-256 为 `b670602fa00934ca27c4351bb0efe7ea7a07fae57284e44226025eeed7c51254`。[主包装机资料](G-07/20261123-DEV-01-35b933eda721/manifest.json) · [片源与许可记录](G-07/20261123-DEV-01-35b933eda721/artifacts/w3-sintel-full-asset.json)

界面接受新增测试任务并显示「已暂停」，进度为 0 B，提示「连接非计费 Wi-Fi 后继续」。设备取样止于此状态，文件校验、入库及 P-12 播放操作待验。仅取消本轮新增任务，保留原下载条目，媒体库仍为 4 项。原联网与界面设置已核对，停止 M0_Phone_Land 后 HDC 目标与转发为空。[暂停画面](artifacts/p12-download-35b933ed/owned-download-paused.png) · [任务结果](artifacts/p12-download-35b933ed/p12-download-outcome.json) · [SHA-256 清单](artifacts/p12-download-35b933ed/SHA256SUMS.txt)

## 2026-11-23 P-12 主包标记与片头撤销

API 26 模拟器普通签名包 `c6a320c4` 播放 48 秒本地合成视频。按 SDK 定位结果标记片头 4,125–9,583 ms、片尾 19,800–25,458 ms。冷启后重新打开同一条目，两段标记仍在。点按跳过片头后 SDK 定位到 9,541 ms，1.443 s 后点按撤销，SDK 回到 5,291 ms。[标记、定位与清理核对](artifacts/s12-s13-p12-c6a320c4/device-check.json)

跳过片尾时 SDK 定位到 47,800 ms 并进入 `completed`。1.449 s 后点按撤销，SDK 接到从 0 ms 重播的请求并回报 41 ms。采集器在取得两条 `seekDone` 后停止，后续环形日志没有可用于核对的事件，设备最终回位待验。[片尾设备日志](artifacts/s12-s13-p12-c6a320c4/p12-outro-device.log)

独立宿主回放以同一冻结源码验证默认停止策略。在这个宿主用例中，完整请求顺序为 47,800、0、20,500 ms，最后恢复到该用例的跳过前位置。另一宿主用例启用自动续集并存在下一项，完成行为先切换条目，片尾撤销入口消失。该轮缺少 `TC-P12-001` 的完整设备记录，后续复验见下节。[独立宿主回放](artifacts/s12-s13-p12-c6a320c4/p12-outro-host.log)

## 2026-11-26 当前签名包部分复验

签名包 `12bc31ee` 在 M0 通过内置样片导入、顺序列表、进度条拖动和片头片尾标记。片尾跳到 74.800 秒，撤销后回到 20.688 秒，与跳过前相差 45 毫秒。冷启动读回、片头撤销和超时续播尚待复验。回装原包后已清理两份样片并核对原库和标记记录。 [设备与恢复回执](artifacts/p12-main-97212d75-partial/verification.json)

## 2026-11-23 TC-P12-001 主包正式复验

普通签名包 `b28ab668` 在 M0_Phone_Land 模拟器（API 26、x86_64）通过本地用例的 E 验收。SDK 清理并构建 Debug 和 Release，构建前后为同一份 2,062 项输入清单。独立签名取样工具 `16046891` 通过系统保存入口导出 48 秒视频 A 与 6 秒视频 B，普通应用使用系统 FILE 选择器导入。测试列表按 A、B 排列，单独设置「顺序播放」。[正式清单](P-12/20261123-DEV-01-b28ab6685e0e/manifest.json) · [构建与样本核对](P-12/20261123-DEV-01-b28ab6685e0e/artifacts/fixtures/verified-inputs.json)

按播放器按钮保存片头与片尾，冷启后在新进程重新打开同一库条目，仍显示 0:04–0:09 与 0:19–0:25。跳过片头实际定位 9,541 ms，跳过后 1.648 s 收到撤销点击确认，实际恢复到 5,342 ms。跳过前 SDK 位置为 5,378 ms。[冷启保留标记](P-12/20261123-DEV-01-b28ab6685e0e/artifacts/playback/p12/relaunch.json) · [片头撤销](P-12/20261123-DEV-01-b28ab6685e0e/artifacts/playback/undo-intro/result.json)

在该顺序列表点按跳过片尾。2.001 s 后发出撤销点击，2.312 s 后收到确认。SDK 回报的位置依次为 47,800、0、21,083 ms，末次请求为 21,069 ms，跳过前位置为 21,111 ms。初次点击后 6.704 s 仍为 A。另一轮跳至实际 47,829 ms 后一直等待，从该次 `seekDone` 起 5.176 s 时只打开一次 B 的本地 FD，5.416 s 时 SDK 报告 B 首帧。[片尾撤销](P-12/20261123-DEV-01-b28ab6685e0e/artifacts/playback/undo-next/result.json) · [超时续播](P-12/20261123-DEV-01-b28ab6685e0e/artifacts/playback/expiry-result.json) · [续播首帧日志](P-12/20261123-DEV-01-b28ab6685e0e/artifacts/playback/expiry-av.log)

本轮清理两份文件、两个库条目、测试列表、标记及取样工具，恢复原跳过设置。媒体库为原先 4 项，应用处于仅本地并保留普通主包。模拟器已停止，HDC 目标与转发均为空。单片默认停止时的片尾撤销和真机仍待设备复验。[清理记录](P-12/20261123-DEV-01-b28ab6685e0e/artifacts/cleanup/cleanup-scope.json) · [停机记录](P-12/20261123-DEV-01-b28ab6685e0e/artifacts/cleanup/emulator-stop.log)

## 2026-11-26 V09 独立包冷启动和片头撤销

独立签名包 e4da0616 导入两份内置样片，创建顺序列表，保存片头 4520–9167 ms 和片尾 19197–25000 ms。应用冷启动后在新进程显示原标记。跳过片头定位到 9200 ms，点击撤销恢复至 6474 ms。首次操作后 7.003 秒仍是原视频。第二次冷启动后的下一项续播测量停在进度条定位断言。已卸载试验包，主应用媒体库和跳过标记文件的散列一致。[冷启动和撤销证据](artifacts/p12-v09-isolate-v5-e4da0616/verification.json)

## 2026-11-26 当前主线片尾超时续播

主线 b83c4308 的独立签名包 2aff4ada 在 M0 从已保存片尾区间 18,066–33,697 ms 的下界之前连续播放，期间无定位请求。19,080 ms 时出现跳过入口，点击后 SDK 实际定位到 74,837 ms 并完成。5.314 秒后下一条本地音频只打开一次文件描述符。确认播放后，SDK 位置连续回报 1,018、2,008、3,124 ms。试验包已卸载，原应用 5 项媒体、7 个列表、标记及可读设置通过核对。本次覆盖自然进入片尾和等待续播。[封存回执](artifacts/p12-b83-natural-expiry-2aff4ada/verification.json) · [SDK 跳转与续播记录](artifacts/p12-b83-natural-expiry-2aff4ada/expiry-result.json)

## 2026-11-26 单条目默认停止的片尾撤销

同一独立包在 M0 只导入一份 75 秒样片，保持默认的完成行为。视频自然进入 18,211–33,254 ms 的片尾区间。跳过时从 20,818 ms 到 74,800 ms 并结束，撤销在 2.730 秒内确认。SDK 先定位到 0 ms，再回报 20,733 ms，距跳过前 85 ms。7.880 秒时仍为原视频，全部三次定位回调均与请求配对。测试包已卸载，原应用元数据和可读文件指纹通过核对。[撤销与清理记录](artifacts/p12-b83-single-stop-undo-2aff4ada/verification.json)
