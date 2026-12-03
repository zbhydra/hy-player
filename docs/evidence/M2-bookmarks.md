# P-15 书签证据

> `TC-P15-001` 于 2026-11-23 在普通签名包 `b28ab668` 上通过模拟器 E 复验，覆盖建立书签、与续播独立跳转、导出和删除。[正式复验](#6-2026-11-23-tc-p15-001-主包正式复验)
>
> 2026-11-16 的历史留档可核对列表、删除确认及结果、手动跳转和 JSON 导出。保存的签名包 `3c67ce5f` 有成功安装回执，该批截图的运行构建待确认。[历史取证复核](#2-历史设备记录与归属)
>
> 安装包的 SHA-256 为 `3c67ce5fa468684f1dc5ecd253ff211610902858524dcac558853d7185896f0c`（8,822,833 B）。对应未签名包为 `b180aabd107af1c5b9c9819ca7422025e38415df9622e8640802c976d30aab24`，源码清单为 `ff1992e5aa82100f5a8d82b7622c1743c9d466d4f90f845b3f81f6f53deb1c5f`。成功安装记录对应 API 26 的 M0_Phone_Land 模拟器。[安装回执](artifacts/p15-install.log) · [SHA-256 清单](artifacts/p15-SHA256SUMS.txt)
>
> 四轮独立代码复核结论为 PASS_WITH_NOTES，最终无 P0/P1。[代码复核](M2-bookmarks-review.md)

## 1. 实现

| 文件 | 作用 |
|---|---|
| `features/player/BookmarkRepository.ets` | `filesDir/bookmarks.json`；itemId/timeMs/note/createdAt；≤1000/文件、全局 500000；±1s 去重合并；时间排序；tmp→bak→正式文件交换与恢复；短写校验；加载/保存失败 fail-closed |
| `pages/PlayerPage.ets` | More→书签 sheet：当前位置、备注、添加、列表、跳转、删除确认、导出 JSON；外链 64-bit URL key；加载失败态与失败 toast |
| `base|en_US/element/string.json` | `bookmark_*` 文案 |

隐私：文件与导出只含 itemId/timeMs/note/createdAt，不含标题、路径、URI；日志仅 id/错误码。

## 2. 历史设备记录与归属

2026-11-23 独立复核确认，早期 `p15-note-list.jpeg` 与现场记录称为 `p15f` 的 `p15f-sheet.jpeg` 逐字节相同。保存的 `3c67ce5f` 装机回执在宿主的落盘时间晚于相关截图。缺少设备事件时间和更早的同包安装回执，现存记录无法将截图绑定到确切运行构建。[独立归属复核](P15-historical-attribution-20261123.md)

| 留存证据 | 观察 |
|---|---|
| [书签列表](screenshots/M2/bookmarks/p15-bookmarks.jpg) | 当前位置显示 0:30，列表有 0:27 和 0:30，后者备注为 `note-30s`。 |
| [删除确认](screenshots/M2/bookmarks/p15-delete-confirm.jpg) | 确认界面提供取消与删除。原图随后显示「书签已删除」，只剩 0:30 条目。 |
| [跳转画面](screenshots/M2/bookmarks/p15-jump.jpg) | 显示「已跳转到 0:29」，暂停画面的时码为 29.933 s。 |
| [导出 JSON](artifacts/p15-bookmarks-export.json) | 一条 30,000 ms 的 `note-30s`，记录包含条目标识、时间、备注与创建时间。 |

当时的报告另记载了在约 8 秒处新增书签、取消删除及重启重装后保留。现存原图与日志不足以复核这些动作的完整序列。该批留档缺少同一签名构建的新建书签记录，以及能区分书签和「继续观看」的进度取样。后续复验见 §6。[P-15 行为](../research/06-player-ui-gestures.md#p-15-书签) · [正式用例](../research/94-test-matrix.md#56-06-播放控制手势uip-01p-18g-01g-20)

## 3. 独立复核（4 轮）

| 轮次 | 结论 | 主要问题 → 处理 |
|---|---|---|
| 1 | FAIL | 4 P1：rename 失败删正式文件、加载失败覆盖旧库、短写未检查、保存失败谎报成功 → .bak 交换/恢复、loadFailed 不覆盖、字节数校验、返回值与 toast |
| 2 | FAIL | 1 P1：.bak 唯一副本仍可能被下次保存删除 → 正式缺失且 .bak 存在时拒绝保存；5 P2 |
| 3 | NEEDS_FIX | 2 P2：add 无总量上限、sheet loadFailed 仍空态 → MAX_TOTAL 检查、优先显示读取失败 |
| 4 | **PASS_WITH_NOTES** | 代码复核无 P0/P1。总量边界与加载失败态已核对。 |

## 4. 残余 / 未验收

- 失败注入未做：持久化失败/短写/.bak 恢复/加载失败态需要可注入故障的调试构建或磁盘故障；当前仅代码复核。
- 64-bit URL key 为概率性隔离，未做真实两外链书签对照；极端碰撞不可证明为零。
- 1000/文件、500000 总量与 cloneAll O(N) 性能未做压力测试。
- 去重会合并 ±1s 窗口内多条到第一条。历史报告记载单条备注更新，多条合并缺设备记录。
- 无独立编辑按钮（同一时间点再次添加覆盖备注，已接受）。
- 私密条目的书签不加密，仅按 itemId 存储；导出不含标题。

## 5. 结论

P-15 保持 `[~]`。`TC-P15-001` 已通过模拟器本地用例，代码复核已通过。失败注入、URL 碰撞、上限与性能待验。[正式复验](#6-2026-11-23-tc-p15-001-主包正式复验)

## 6. 2026-11-23 TC-P15-001 主包正式复验

API 26 x86_64 模拟器保留普通签名包 `b28ab668`，依据此前成功安装、签名包散列与设备包信息核对。通过系统保存选择器取得 48 秒合成片。普通应用的系统 FILE 选择器初次未列出该文件。经系统文件管理器重命名并核对字节后，使用同一 FILE 入口导入并通过本地 FD 播放。[正式清单](P-15/20261123-DEV-01-b28ab6685e0e/manifest.json) · [签名包与样本核对](P-15/20261123-DEV-01-b28ab6685e0e/artifacts/verified-inputs.json) · [选择器取样](P-15/20261123-DEV-01-b28ab6685e0e/artifacts/picker-recovery.json)

在 SDK 实际 11,933 ms 处建立书签，列表显示 0:11 与测试备注。较早取样到 27,133 ms，低于「继续观看」的 30 秒入列表条件。正式轮次在 SDK 实际 34,125 ms 处退出，强制停止后从新进程的「继续观看」打开同一视频，SDK 的 `resume-position` 定位到 34,067 ms。书签仍为原时间和备注，点按后 SDK 通过 `bookmark` 定位到 11,933 ms。[建立书签](P-15/20261123-DEV-01-b28ab6685e0e/artifacts/bookmark-added.json) · [冷启续播](P-15/20261123-DEV-01-b28ab6685e0e/artifacts/continue-native.log) · [书签跳转](P-15/20261123-DEV-01-b28ab6685e0e/artifacts/bookmark-jump.json)

通过系统保存选择器导出 152 字节的 JSON。设备解析出一条 11,933 ms 的书签，备注与列表一致，回执保存导出文件的大小、SHA-256 和解析结果。确认删除后列表为空，导出按钮禁用。[设备导出回执](P-15/20261123-DEV-01-b28ab6685e0e/artifacts/export-owned-json-check.json) · [删除结果](P-15/20261123-DEV-01-b28ab6685e0e/artifacts/bookmark-deleted.json)

本轮清理测试视频、导出文件、库条目和取样工具。媒体库恢复原先 4 项，应用处于仅本地并保留主包。模拟器已停止，HDC 目标与转发均为空。失败注入、大库和硬件覆盖仍待验。[清理记录](P-15/20261123-DEV-01-b28ab6685e0e/artifacts/cleanup-scope.json) · [停机记录](P-15/20261123-DEV-01-b28ab6685e0e/artifacts/emulator-stop.log)

## 7. 2026-11-26 当前签名包部分复验

签名包 `53e5bad5` 在 M0 模拟器创建并显示 11,875 ms 的测试书签及备注。新进程通过「继续观看」从 33,958 ms 续播。后续确认删除测试书签后，列表为空且导出按钮禁用。书签跳转和实际 JSON 导出尚未在本包上验证。测试样片已删除，原安装已恢复，模拟器已停止。 [设备回执散列](artifacts/p15-current-main-53e5bad5/verification.json)

## 8. 2026-11-26 当前主工程正式复验

签名包 `93d6e76d` 在 M0 通过 `TC-P15-001`。书签保留 11,875 ms 和原备注，冷启动续播到 33,958 ms，点按书签时 SDK 确认跳回 11,875 ms。系统保存选择器导出 148 字节的 JSON，设备核对了时间与备注。确认删除后列表为空，导出按钮禁用。本轮样片、书签和导出文件已清理。此前的一条测试书签已确认归属，等待能建立可验证备份后再移除。 [正式验收清单](P-15/20261126-DEV-01-93d6e76d566e/manifest.json)
