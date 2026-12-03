# L-12/L-13 播放列表与队列证据

## 2026-11-22 逐项 FILE 授权与播放

API 26 x86_64 手机模拟器 E 子范围通过。主应用完成保数据安装与启动，Hvigor 用时 17.330 秒，SDK 验签通过。构建前后 134 个 ETS 和资源文件的清单一致，SHA-256 为 `40a21520722cafae65c8ccdc7b4a94ff00fc85a92e0ca3e65c958bc5dfca92d3`。

| 产物 | 字节数 | SHA-256 |
| --- | ---: | --- |
| [未签名 HAP](artifacts/l13-file-6fa383cc-unsigned.hap) | 10,225,438 | `6fa383cc08ef0d98562425e53e2b0fd54dad3aad9b05dfb96a6a003cf9d7ef7d` |
| [调试签名 HAP](artifacts/l13-file-04bc71f6-signed.hap) | 10,321,746 | `04bc71f6e6bbc5de023ee3fb81d8b6373ac846791e0fe98f66411aea72f3ce1a` |

从归档目录运行 `sha256sum --strict -c l13-file-SHA256SUMS.txt` 可核对包和摘录。[校验清单](artifacts/l13-file-SHA256SUMS.txt)

| 验证 | 观测 |
| --- | --- |
| 外部文件关联 | 打开合成 M3U 后，在系统 FILE Picker 分别授予 B、A 两个合成 MP4 的权限。预览为匹配 2 项、不可用 1 项，默认已选 0。 |
| 选择与顺序 | 先勾 B 再勾 A，确认「复制并导入」。创建的列表按 M3U 原序列出 A、B。 |
| 播放 | 两条均以本地 FD 打开并渲染首帧。A 列表播放到 `0:02 / 0:06`，B 从条目打开后播放到 `0:02 / 0:04`。 |

测试后清理合成列表和文件，恢复设备原状态。此前 FOLDER Picker 停在系统目录授权前，应用未收到目录授权。该版本仍待覆盖目录、相对路径、网络 URL 和 PLS。[合成列表与首帧摘录](artifacts/l13-file-device-excerpt.txt) · [此前库内预览与勾选](M2-integrated-audit-20261122.md)

### 文件身份纳秒校验复验 · 37fabcbb

后续纳秒级身份校验通过独立的 19 项宿主检查及隔离 SDK 验证，覆盖识别原地改写。API 26 模拟器在新包上通过系统 FILE Picker 单项授权，默认已选 0。手动勾选并复制后提示已导入 1 项，播放渲染首帧，进度到达 `0:01 / 0:06`。

主包构建用时 16.554 秒，SDK 验签及保数据安装通过。134 个 ETS 与资源文件的前后清单一致，SHA-256 为 `84a788ae38a08e56a665cb0b51db38ab2b4938d5ba20706f0aa54c64969fcfdf`。

| 产物 | 字节数 | SHA-256 |
| --- | ---: | --- |
| [未签名 HAP](artifacts/l13-ns-d07d6418-unsigned.hap) | 10,226,358 | `d07d641802e02a430205933a0272a4056860946314b75652f0b3992020fec1cf` |
| [调试签名 HAP](artifacts/l13-ns-37fabcbb-signed.hap) | 10,325,385 | `37fabcbbed3f259493e6cdfe6f5ab992d16192ed6e95e935f771e0bc36eb9bdc` |

复验后已清理合成列表、库条目和文件。FOLDER 和设备 D 范围仍待验收。[设备摘录](artifacts/l13-ns-device-excerpt.txt) · [校验清单](artifacts/l13-ns-SHA256SUMS.txt)

## 2026-11-22 公开 HTTPS 项 · 375c1f44

API 26 x86_64 手机模拟器 E 子范围通过。Hvigor 构建耗时 34.376 秒，SDK 验签通过，`install -r` 保数据安装。135 个 ETS 与资源文件的前后清单一致，SHA-256 为 `844e9df295494aa5a962f5e777439f858f967488335485fcd72c9e8f5e70abc4`。

| 产物 | 字节数 | SHA-256 |
| --- | ---: | --- |
| [未签名 HAP](artifacts/l13-https-00f75558-unsigned.hap) | 10,282,973 | `00f75558a741753f6f75a40db143252e1397b88c841142b949cd986d2291c80e` |
| [调试签名 HAP](artifacts/l13-https-375c1f44-signed.hap) | 10,382,884 | `375c1f440000628423c272d2f3070dbc554121835747479c1eaeafcc7a2ce68b` |

从归档目录运行 `sha256sum --strict -c l13-https-SHA256SUMS.txt`。[校验清单](artifacts/l13-https-SHA256SUMS.txt)

| 验证 | 观测 |
| --- | --- |
| 导入与持久化 | 通过系统 FILE Picker 导入一条公开 HTTPS 资源。预览默认已选 0，手动勾选后导入 1 项。强制停止并重启应用后，播放列表和条目仍可用。 |
| 联网选择与播放 | 仅本地模式点击条目时提示去设置启用网络。明确同意后，SDK 记录 22:11:25.675 首帧和 22:11:30.372 播放结束。界面显示 `0:05 / 0:05`。 |
| 信息暴露检查 | 列表显示主机，列表和所检应用日志均未检出完整测试 URL。 |
| 便携备份 | 导出的备份可读且非空。完整 URL、媒体路径、测试列表名与 `playbackAlias` 的存在检查均为 `false`。 |

播放无账号，使用 MDN HTML `<video>` 文档的公开 `flower.mp4` 示例。测试后删除专用条目、列表、M3U 和临时备份，恢复仅本地联网状态。[MDN 公开视频示例](https://developer.mozilla.org/en-US/docs/Web/HTML/Reference/Elements/video) · [设备与过滤摘录](artifacts/l13-https-device-excerpt.txt)

应用私有库的设备侧检查未取得内容。普通库使用播放引用，完整 URL 存于 Asset Store。该分离由源码、18 项宿主测试及独立分页复核核对。常规播放列表导出限本地条目。[媒体库持久化](../../entry/src/main/ets/data/LibraryRepository.ets) · [便携备份过滤](../../entry/src/main/ets/features/backup/BackupService.ets)

FOLDER 目录授权仍待验。播放列表导入会把明文 HTTP 标为不可用。HTTPS 首跳沿用 X-07 校验，实际重定向和媒体服务发出的远程子请求仍待验证。[X-07 范围](../research/11-security-privacy.md)

### 复跑

1. 从 MDN 的「Try it」区复制 MP4 链接。新建一个只含该公开 HTTPS 地址的 M3U，通过系统 FILE Picker 导入。核对默认已选 0，勾选并保存后重启应用。[公开素材出处](https://developer.mozilla.org/en-US/docs/Web/HTML/Reference/Elements/video)
2. 在仅本地模式点击列表条目并核对联网提示。显式同意联网后再播放，核对首帧和进度结束。
3. 恢复仅本地后导出一份便携备份，检查四个过滤项。删除本轮测试列表、条目和临时文件后，恢复测试前的联网设置。

## 2026-11-24 L-13 本地 PLS 与 BOM M3U8 复验

在 M0_Phone_Land API 26 x86_64 上沿用签名调试包 `f303a4c9` 的安装，核对主机包散列与设备包元数据。零权限取样工具 `ce7f6a14` 通过系统保存选择器写入四份合成样本。设备读回的字节数和 SHA-256 与包内文件一致。归档保留四张保存回执、两份原始播放列表和 A、B 媒体来源。取样工具的 22 项输入清单和原证据的 36 项清单均已复算。[包和来源核对](artifacts/l13-local-f303a4c9/run-check.json) · [样本清单](artifacts/l13-local-f303a4c9/fixture-manifest.json) · [此前主包装机](F3-subtitles.md#s-12-主包外挂位图半透明复验)

| 样本 | 预览与导入 | 本地播放 |
| --- | --- | --- |
| GBK PLS | UTF-8 严格解码在字节偏移 50 失败。源文件的键顺序为 `File10`、`File2`、`File5`，预览按编号显示 A、缺项、嵌套 B。开始匹配 0 项。通过系统 FILE 选择器分别授权嵌套目录中的 B 和根目录中的 A 后，匹配 2 项，不可用 1 项，缺项禁选。先勾 B 再勾 A，保存为 A → B。 [PLS 原件](artifacts/l13-local-f303a4c9/fixtures/HyL13-1124-GBK.pls) · [系统选择 B](artifacts/l13-local-f303a4c9/gbk-media-b-grant.json) · [预览勾选](artifacts/l13-local-f303a4c9/gbk-selected-both.png) · [保存顺序](artifacts/l13-local-f303a4c9/gbk-saved-order.png) | 播放首项 A，界面到 `0:01 / 0:06`。 [FD、首帧与 playing](artifacts/l13-local-f303a4c9/gbk-play-a.log) |
| UTF-8 BOM M3U8 | 文件以 `EF BB BF` 开头。库内匹配 2 项，默认勾选 2 项。取消全选时导入按钮禁用，重新全选后保存为 B → A。 [M3U8 原件](artifacts/l13-local-f303a4c9/fixtures/HyL13-1124-BOM.m3u8) · [默认勾选](artifacts/l13-local-f303a4c9/bom-preview.json) · [清空后状态](artifacts/l13-local-f303a4c9/bom-cleared.json) · [恢复勾选](artifacts/l13-local-f303a4c9/bom-reselected.json) · [保存顺序](artifacts/l13-local-f303a4c9/bom-saved-order.png) | 播放首项 B，界面到 `0:01 / 0:04`。 [FD、首帧与 playing](artifacts/l13-local-f303a4c9/bom-play-b.log) |

两次起播均由同一主应用进程 4627 以本地 FD 打开，记录首帧并进入 playing。系统文件夹选择器可浏览自有目录，返回后没有授予目录权限。本轮的目录授权仍待验证。后续相对路径和规模结果见[复验记录](#l-13-相对路径与万项规模复验)。[目录浏览](artifacts/l13-local-f303a4c9/gbk-folder-owned.png) · [返回后状态](artifacts/l13-local-f303a4c9/gbk-folder-cancelled.json) · [用例范围](../research/94-test-matrix.md)

`playback_audit` 独立复核通过。清退后恢复原 4 个媒体条目和 7 个播放列表，删除四份测试文件及自有目录，卸载取样工具并保留主包。模拟器正式停止，HDC 目标与转发均为空。主机清理释放 19,654,870 字节，其中 19,318,208 字节为可重建缓存，其余为重复文件。[清退核对](artifacts/l13-local-f303a4c9/run-check.json) · [停机回执](artifacts/l13-local-f303a4c9/m0-stop-and-hdc.json) · [归档 SHA-256](artifacts/l13-local-f303a4c9/SHA256SUMS.txt)

### L-13 相对路径与万项规模复验

2026-11-24，M0_Phone_Land API 26 沿用普通签名包 `f303a4c9`。通过系统保存选择器导出同一 BOM M3U8 与 A、B 两段合成视频，共三份样本。新的保存回执与取样工具包内散列一致，原 96 项设备证据已复算。[运行、样本与保存回执](artifacts/l13-relative-f303a4c9/run-check.json) · [M3U8 原件](artifacts/l13-local-f303a4c9/fixtures/HyL13-1124-BOM.m3u8)

媒体库起初无 A、B。导入列表后，两次通过顶部「选择媒体文件」打开系统 FILE 选择器，先从根目录选 A，再从 `nested` 选 B。匹配数依次为 0、1、2。两项关联后默认均未勾选。先勾 A 再勾 B，复制导入仍按列表原序保存 B → A。主应用进程 3226 以本地 FD 起播首项 B，记录首帧并进入 playing。保存顺序裁切与前次同名列表的裁切逐字节一致，归档复用该图。[初始预览](artifacts/l13-relative-f303a4c9/before-auto.json) · [A 已匹配](artifacts/l13-relative-f303a4c9/auto-after-a.json) · [嵌套 B](artifacts/l13-relative-f303a4c9/file-nested-pick.json) · [自动关联结果](artifacts/l13-relative-f303a4c9/auto-default-unselected.png) · [本轮保存顺序记录](artifacts/l13-relative-f303a4c9/auto-saved-order.json) · [顺序裁切](artifacts/l13-local-f303a4c9/bom-saved-order.png) · [播放器日志](artifacts/l13-relative-f303a4c9/auto-play-b.log)

FOLDER 轮可浏览自有目录。回到系统「最近」显示「已选 (0)」，点击「完成」前后的界面 JSON 字节相同。系统返回操作回到原预览，流程未取得目录 URI，应用尚未进入 `lstat`。本轮独立复核通过。清退只删除新建列表、两个库内副本、三个合成文件和两层空目录。原 4 个媒体与 7 个列表恢复，取样工具已卸载，主包保留。模拟器正式停止，HDC 目标与转发均为空。[完成按钮](artifacts/l13-relative-f303a4c9/folder-done-before-tap.png) · [返回后状态](artifacts/l13-relative-f303a4c9/folder-return-to-app.json) · [清退](artifacts/l13-relative-f303a4c9/device-cleanup.json) · [停机](artifacts/l13-relative-f303a4c9/m0-stop-and-hdc.json) · [设备归档 SHA-256](artifacts/l13-relative-f303a4c9/SHA256SUMS.txt)

万项检查在 Node 宿主加载实际应用的解析、库内匹配和预览模型，Picker、文件描述符与 UTF-8 转换由测试替身提供。实际加载的 13 份源码与资源散列与 `f303a4c9` 构建输入一致。M3U 和 PLS 各自的无 BOM、有 BOM 四组均匹配 10,000 项并逐项核对顺序。M3U 保持输入顺序，乱序 PLS 按数字键排序。10,001 项的 M3U、PLS 都触发大小或条目超限提示，预览保持关闭。40 次模拟文件打开均有对应关闭，独立复核和归档脚本复跑通过。[原始宿主日志](artifacts/l13-scale-f303a4c9/host.log) · [归档脚本与源码核对](artifacts/l13-scale-f303a4c9/source-check.json)

原宿主取样中，万项匹配的各组中位数约 195–199 ms，预览初始化约 12–14 ms。GC 前采到的最大堆增量为 51.4 MiB，GC 后保留约 7.1 MiB。以下脚本的归档版只调整了到仓库根目录的相对路径，可在仓库根目录复跑。[宿主归档 SHA-256](artifacts/l13-scale-f303a4c9/SHA256SUMS.txt)

```powershell
node --expose-gc --disable-warning=ExperimentalWarning docs/evidence/artifacts/l13-scale-f303a4c9/check-scale.cjs
```

FOLDER 目录授权与子级读取、单次 FILE 返回多个 URI、当前包危险路径、万项设备预览和真机性能仍待验。`TC-L13-001` 待完整记录。[用例范围](../research/94-test-matrix.md)

## 2026-11-23 L-12 本地播放队列 · 5827f746

API 26 x86_64 手机模拟器 E 子范围通过。Hvigor 构建用时 24.192 秒，SDK 验签、保数据安装及启动通过。构建前后 140 项 ETS、资源、模块和 profile 清单一致，SHA-256 为 `d3a058c21a3cb54699846f42aadc9223964f15254626a8b7ad3dcf2c59c78c7f`。

| 产物 | 字节数 | SHA-256 |
| --- | ---: | --- |
| [未签名 HAP](artifacts/l12-343a97d7-unsigned.hap) | 10,363,780 | `343a97d75a5c43f792e650258352e3dd5fad6dd022c2136116f8920613a41934` |
| [调试签名 HAP](artifacts/l12-5827f746-signed.hap) | 10,464,259 | `5827f7463d82b31536a50a1423ec893e81e0334cc085fdaf5ecfb02a9365d47e` |

通过系统 FILE Picker 导入三个合成 MP4，在媒体库新建列表并依次加入 A、B、C。从中间的 B 开始播放，经结束卡「上一首」进入 A，再经控制条「下一首」依次到 B 和 C。四次都使用本地 FD，实际准备时长依次为 14、9、14 和 8 秒，均有首帧与播放状态。

A 的「上一首」与 C 的「下一首」禁用。C 完成后保留结束卡，间隔至少 1.1 秒复查时仍是 C。独立回归覆盖 31 项，含本地与 HTTPS 混排及 Asset 权限撤回等宿主用例。设备验证范围为本地三项队列。

已删除测试列表、三个库条目和合成文件，模拟器恢复停止状态。[设备与边界摘录](artifacts/l12-queue-device-excerpt.txt) · [SHA-256 校验清单](artifacts/l12-SHA256SUMS.txt)

## L-12 播放队列面板

2026-11-23，API 26 x86_64 手机模拟器安装 SDK 验签后的 `64211ce9` 主包。Hvigor 构建耗时 18.619 秒。构建前后的 2,037 项输入清单一致，SHA-256 为 `a14ae81deef69faf56ac87f286521d63645cb226072136012a6676564aee5dc8`。签名包 10,743,291 字节，SHA-256 为 `64211ce9e319d8dd518c5a36a9e57e633dbbb48c97b955b2f9beb02054915153`。[调试签名 HAP](artifacts/l12-64211ce9-signed.hap)

通过系统 Picker 导入三个合成 MP4，再从合成 M3U 的预览页选入三项。原播放列表顺序为 A、B、C。播放 B 后暂停并打开队列面板，此时 B 为当前项，C 为下一项。将 A 下移后，面板顺序变为 B、A、C，当前项仍为 B，下一项变为 A。点选 C 后，AVPlayer 以本地 FD 打开 C，记录新首帧及播放状态。

复查原播放列表仍为 A、B、C，同一 Download M3U 前后 SHA-256 一致。49 项宿主回归通过，另有 2 项定向复核。搜索、10,000 项负载和其他来源的设备验证待补。已删除测试列表、三项库媒体及四份 Download 文件并停止模拟器。[设备摘录](artifacts/l12-panel-device-excerpt.txt) · [校验清单](artifacts/l12-panel-SHA256SUMS.txt)

## L-12 随机播放

2026-11-23，API 26 x86_64 手机模拟器覆盖安装 SDK 验签后的 `eca86403` 主包。Hvigor 构建耗时 27.837 秒，前后 2,048 项输入清单一致，SHA-256 为 `ab72eefd55d197e06e9b7a42afb0d16ebcaa33e1508eda3f857b1fc2eafb0c99`。签名 HAP 为 11,011,205 字节，SHA-256 为 `eca86403f91ca0f768183c5b4787ec26f0bdf5332335b98bb09bf1d801dcdc35`。[调试签名 HAP](artifacts/l12-shuffle-eca86403-signed.hap)

通过系统 Picker 导入三个合成 MP4 和一份 M3U。从列表打开 B，再从顺序切换到随机。「上一首」起初禁用，当前 B 保持同一播放源。按两次「下一首」实际按 B→C→A 完成一轮，C 和 A 都有本地 FD、新首帧和播放事件。

A 上的队列面板显示下一轮预告 B，「下一首」已启用。继续按「上一首」，SDK 重新打开实际历史项 C，随后队列显示前进项 A。本轮的下一轮 B 只核对了预告。原列表仍为 A、B、C，M3U 的 SHA-256 一致。从原列表重新打开 B 恢复为顺序播放，下一项为 C。

72 项宿主回归通过，宿主夹具的 151 项 ArkTS 与资源文件与装机清单一致。独立复核关闭两项并发问题。万项队列、搜索、网络曲目和自动跨轮仍待设备验证。已删除测试列表、三个库条目及其媒体和 M3U 文件，停止模拟器。[设备校验摘要](artifacts/l12-shuffle-device-check.json) · [SHA-256 清单](artifacts/l12-shuffle-SHA256SUMS.txt)

## L-12 队列编辑与冷启恢复

2026-11-23，API 26 x86_64 手机模拟器使用 SDK 验签后的主包覆盖安装并启动。DevEco 构建耗时 23.934 秒。前后 2,050 项输入清单一致，SHA-256 为 `455aba874fa87b6c76ee3c894ae693118bd1c6f07cc179d2943146c87416b6e8`。13 项合入文件与复审清单一致。签名 HAP 为 11,329,124 字节，SHA-256 为 `3a8fd007233fcc307d62831c6083f496f625c7f37e9511c16af9fbda7e005317`。[主工程调试签名 HAP](artifacts/l12-combined-3a8fd007-signed.hap)

通过系统 FILE 选择器导入合成 A、B、C，按原序保存播放列表。「保留播放队列」原为关闭，本轮主动开启。

| 操作 | 设备观测 |
| --- | --- |
| 移除已暂停的当前 B | 旧 AVPlayer 进入 idle。C 以新 FD 打开，SDK 回报 76 秒和首帧，队列变为 A、C。 |
| 筛选并拖动 | 输入合成标题的共同前缀 `L12-AC-`，将 A 拖到 C 下方。队列变为 C、A，当前项保持 C，SDK 无新开源。 |
| 强制停止应用后冷启 | 界面显示已保留两项，操作前无自动播放事件。点击保留队列后才打开 C 并取得首帧，顺序为 C、A。 |
| 清空正在播放的队列 | C 停止，SDK 返回 idle，随后无新增进度事件及播放源。再次冷启无保留队列入口。原保存列表仍按 A、B、C 排列。 |

合入复审的候选目录通过 95 项组合用例、22 项队列保留用例，以及 P-11、P-02、N-04、S-06 回归。P-11 同套 66 项也在合入前的主工程通过。多选、加入列表、按文件去重与隐私切换仍按各自宿主和设备范围验收，万项设备负载、自动跨轮和真机响应待验。

已恢复「保留播放队列」为关闭，复查仅本地与跟随系统，删除测试列表、媒体记录和合成文件。主包保留，HDC 目标与转发为空，模拟器已停止。[去敏设备及宿主摘要](artifacts/l12-combined-device-check.json) · [SHA-256 清单](artifacts/l12-combined-SHA256SUMS.txt)

## P-11 播放结束行为

2026-11-23，API 26 x86_64 手机模拟器完成 E 子范围验证。Hvigor 构建耗时 20.518 秒，主包 SDK 验签后保数据安装并启动。构建前后的 2,038 项输入清单一致，SHA-256 为 `4f47abfb657ef0934b4a5cac3d9b18b35757457e3dcbd6a222f0afe79723f430`。签名包 10,669,642 字节，SHA-256 为 `4565f332838aba1b61b951a9443c2a135e19c35c826f7ac3c5cc6e37df52e8b6`。[调试签名 HAP](artifacts/p11-4565f332-signed.hap)

原偏好为「停在结束画面」。通过系统打开请求导入合成 MP4 A（9 秒）与 B（8 秒），依次加入测试列表。选择「顺序播放」后，A 自然结束，245 ms 后 B 无需操作即以新 FD 打开，并显示首帧。B 自然完成后保留 0:08 / 0:08 结束卡，「下一首」禁用。

选择「询问」后，A 结束时出现「5 秒后播放下一项」。在倒计时内点击取消，等待超过 5.2 秒后仍显示 A 的结束卡和「已取消连播」。SDK 在该轮只记录 A 的一次 FD 打开、首帧和完成。

独立宿主回归通过 43 项。已恢复「停在结束画面」，重启核实，保持仅本地。已移除测试列表、两项合成媒体及临时文件并停止模拟器。本装机覆盖顺序连播和询问取消。策略优先级另见下节。[设备摘录](artifacts/p11-completion-device-excerpt.txt) · [校验清单](artifacts/p11-SHA256SUMS.txt)

### P-11 策略优先级主包复验

2026-11-23，API 26 x86_64 模拟器保数据覆盖安装 SDK 验签主包。DevEco 构建耗时 24.058 秒，前后 2,049 项输入清单一致，SHA-256 为 `1643ed263d81f4dace27e7e243a4e1241b71ae22efe14f3f28601529d8713435`。合入范围为 13 个独立复审文件。签名 HAP 共 11,170,393 字节，SHA-256 为 `4de089afb6778b8927725cd0ded9b89d83e08d3d7dfdef930623c6a62bfcc030`。[调试签名 HAP](artifacts/p11-v2-4de089af-signed.hap)

通过系统 FILE 选择器导入合成片 A（12 秒）与 B（15 秒）。全局选择「停在结束画面」，保存的播放列表选择「顺序播放」。

| 操作 | 模拟器观测 |
| --- | --- |
| A 单文件选「退出播放器」，从列表播放 | A 自然结束后回到原保存列表。SDK 只打开 A 的 FD。 |
| A 改回「按列表或全局设置」，从列表播放 | A 播完后自动打开 B 的 FD。B 结束后保留结束卡，「下一首」禁用。 |
| 从「全部」直接播放继承模式的 A | A 采用全局设置，结束后保留结束卡。 |

显式主工程源码运行的 66 项宿主通过，日志中的 PlayerPage 与 PlayerController 哈希和装机输入一致。隔离队列候选另通过 90 项宿主用例，当前主包的队列设备结果仍见本页 L-12 各节。

已复查全局原偏好、仅本地和跟随系统，清除测试列表、媒体记录和 Download 文件，模拟器已停止。该轮覆盖策略优先级与退出。下一节续录单集循环。[去敏证据和归属核对](artifacts/p11-v2-device-check.json) · [SHA-256 清单](artifacts/p11-v2-SHA256SUMS.txt)

### P-11 单集循环主包复验

2026-11-23，API 26 模拟器在 `a47dd483` 主包对 52 秒合成文件选择单集循环。SDK 先定位到 46,872 ms，再继续播放到自然结束。完成后自动请求定位到 0，SDK 回报 83 ms，随后回到 playing。测试文件与偏好已随本轮清理。[主包与构建记录](M2-integrated-audit-20261122.md#2026-11-23-x-02-设置同意与冷启) · [去敏记录](artifacts/x02-l15-p11-s06-a47dd483-device-check.json)

### P-11 询问到期与列表循环主包复验

2026-11-23，保留的普通签名包 `bdf6cd3a` 在 API 26 x86_64 手机模拟器启动。保存列表包含合成 MP4 A（12 秒）和 B（15 秒）。[主包与构建记录](F1-engine-a.md#2026-11-23-k-10-本地准备失败与诊断)

| 列表策略 | 模拟器观测 |
| --- | --- |
| 询问 | A 自然结束后显示「5 秒后播放下一项」。未触控倒计时，从 SDK 完成事件到打开 B 的新 FD 间隔 5,131 ms，随后显示首帧。B 结束后保留结束卡，「下一首」禁用，约 5.97 秒观察窗口内未打开第三个 FD。 |
| 循环播放列表 | 从尾项 B 开始，B 自然结束后自动以新 FD 打开 A 并显示首帧，随后手动暂停。 |

该轮覆盖本地 FD 队列的前台行为。其他播放来源或引擎、后台完成与真机自动切集的画面恢复待验。已恢复全局「停在结束画面」、仅本地与跟随系统，复核队列保留为关闭。移除本次合成媒体及列表，停止本轮模拟器后 HDC 目标和转发为空。[去敏设备记录](artifacts/p11-p02-bdf6cd3a-device-check.json) · [SHA-256 清单](artifacts/p11-p02-bdf6cd3a-SHA256SUMS.txt)

## 2026-11-16 库内关联与导出

> 日期：2026-11-16
> 结论：**E 子范围 PASS_WITH_NOTES**（独立复核 4 轮，最终无 P0/P1）。实现的是“按 basename 关联现有媒体库”的播放列表导入/导出，**不包含**外部文件复制/仅引用、相对路径目录解析、网络 URL 入库、逐条勾选；因此不构成原始 L-13 全功能 E 验收。
> 最终 HAP：signed `2602b1c71da4592363cb985a42191abc5c241d4dcb9718f28b305493419240f6`（8,739,720 B）；unsigned `aed878652d96ac41ae63997e0baa4c694adb3066a09bc89c9d50705492252ceb`（8,649,527 B）；源码 `6191dd12e36192b73d49f028186f6fcb94b44ea2acd472176a233b08d7200754`。
> 设备：phone `127.0.0.1:10020`，1320×2232，API 26；10057/5555 安装（`artifacts/l13-final-install.log`）。
> 截图：6 张，`docs/evidence/screenshots/M2/playlist/inventory.md`。
> 复核记录：`docs/evidence/M2-playlist-review.md`（4 轮，最终 PASS_WITH_NOTES）。

### 1. 实现

| 文件 | 作用 |
|---|---|
| `features/library/PlaylistFileService.ets` | 读取/编码回退、M3U/PLS 解析、basename 匹配、危险/网络条目分类、M3U8/PLS 生成、导出保存 |
| `pages/LibraryPage.ets` | 播放列表“导入列表”入口、预览对话框、创建播放列表；详情“导出”三按钮（取消/PLS/M3U8） |
| `data/LibraryRepository.ets` | `addToPlaylistBulk`（Set 批量加入）、`entriesByIds`（一次建 Map 批量解析） |
| `base|en_US/element/string.json` | `playlist_import_*` / `playlist_export_*` / toast 文案 |

行为：
- 导入：Picker 选择 `.m3u/.m3u8/.pls` → ≤2MB、≤10000 条 → UTF-8 严格解码，失败回退 GBK（fatal）→ 解析 → 按 basename（raw 与解码两种形式）匹配当前非私密库条目 → 预览“匹配/缺失/网络/危险路径”计数 → 创建播放列表并批量加入。
- 导出：播放列表详情 → 选择 M3U8/PLS → 系统保存对话框 → 写 `#EXTM3U`/`[playlist]`，仅 basename + 标题 + 时长；过滤私密条目；不写沙箱路径/凭据。

### 2. 安全/隐私

- **从不打开播放列表内的路径**：仅按 basename 匹配现有库；`..`、绝对路径、盘符、`file://` 带 authority、任意 `scheme://` 均在解码后重新分类/拒绝，不产生路径读取或 SSRF。
- 匹配按不区分大小写；同 basename 多条标记 ambiguous；raw/decoded 命中不同条目也标记 ambiguous，不静默选错。
- 私密条目：导入匹配排除私密；导出使用播放列表完整成员并过滤私密。
- 导出只写 basename/title/duration；标题/文件名去除 CR/LF；以 `#` 开头的文件名加 `./` 前缀以便回读。
- 日志不含文件名/路径/token；失败仅记录错误码。

### 3. 设备证据

截图 `docs/evidence/screenshots/M2/playlist/`。

| 证据 | 结果 |
|---|---|
| `l13-preview.jpg` | UTF-8 样本预览：匹配 1、缺失 1、网络 1、危险路径 1；将创建 `l13-utf8` |
| `l13-imported.jpg` | 导入后停留在播放列表网格，出现 `l13-utf8 (3)` 且“1 项”（不自动打开详情） |
| `l13-gbk-preview.jpg` | GBK 样本（中文标题）严格回退解码：匹配 1 |
| `l13-pls-preview.jpg` | PLS 2 条：匹配 2 |
| `l13-export-dialog.jpg` | 导出格式对话框：取消 / PLS / M3U8 |
| `l13-toomany.jpg` | 10,001 条：toast“播放列表过大或条目过多” |

JSON/文件证据：

- `artifacts/l13-sample-utf8.m3u`：含相对、缺失、http、`../../etc/passwd` 四类条目。
- `artifacts/l13-sample-gbk.m3u`：GBK 编码中文标题 + `big.mp4`。
- `artifacts/l13-sample.pls`：2 条 PLS。
- `artifacts/l13-exported.m3u8`（72 B）与 `l13-exported.pls`（129 B）：仅 basename/title/时长，无路径/凭据。
- 导出 M3U8 在最终 HAP 重新导入：匹配 2、缺失 0、网络 0、危险 0（回读一致）。

其他实测：

- 标题含 `[playlist]` 的 M3U 不再误判为 PLS（匹配 1）。
- 空播放列表时“导入列表”入口仍显示。
- 导入后 toast，不自动打开详情；手工打开详情正常，导出按钮可用。

### 4. 范围限制（不计入 E 通过范围）

- 仅按 basename 关联**已有库**；不解析相对列表目录、不复制外部文件、不实现“仅引用”、不把 URL 加入 N 域。
- 预览为计数对话框，不提供逐条勾选。
- `#EXTGRP`/`#EXTVLCOPT` 仅忽略，不保留导出注释。
- 同名播放列表由仓库策略追加 `(2)`，非覆盖。

### 5. 残余 P2

- 手工打开 10,000 项播放列表时详情仍使用 `List + ForEach`（页面虚拟化限制，与主媒体列表一致）；导入确认路径已 O(N+L) 并停留在网格。
- PLS 解析含 O(N log N) 索引排序。
- 导出不再保留原始 EXTGRP/VLCOPT。
- 导出的 `.m3u8/.pls` 证据文件来自前一候选构建；最终构建已验证格式与重导入一致性。

### 6. 结论

L-13 的“库内 basename 关联 + M3U8/PLS 导出”子范围达到 **E 级 PASS_WITH_NOTES**（独立复核 4 轮，无 P0/P1）。原始 L-13 的外部文件复制/引用、相对路径解析、URL 入库、逐条勾选未实现，因此 **L-13 不整项签收**；D 未涉及。
