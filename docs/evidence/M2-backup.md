# L-20 备份/恢复 E 级证据

> 日期：2026-11-15 / 2026-11-16
> 结论：**E 级 PASS_WITH_NOTES**（独立复核第三轮 PASS_WITH_NOTES，无 P0/P1）。导出、预览、合并/覆盖、设置恢复、播放列表条目恢复、隐私过滤、空/损坏/高版本/超限拒绝均在 API 26 模拟器实测；失败回滚有代码路径与静态复核，但**未做设备故障注入**（验证缺口，不计为已验收）。
> 最终 HAP：signed `b9db68ba81a20a7eeb132dc8f39fa3f50183e7f2aea337265882a4a2c46e31b7`（8,517,347 B）；unsigned `71d9731e31f141f812e4a3c75437fd898b0d2c9e6a063fe828dae19a869cd069`（8,424,534 B）；源码 `d49a6cb12bdc6471a55a59e42ce3b9dbb1b22266f1167b615a61745e1e8cc572`（`find entry/src -type f -print0 | sort -z | xargs -0 sha256sum | sha256sum`）。
> 设备：phone `127.0.0.1:10020`，1320×2232，API 26；10057/5555 安装（`artifacts/l20c-install.log`）。
> 截图：47 张，`docs/evidence/screenshots/M2/backup/inventory.md`。
> 复核记录：`docs/evidence/M2-backup-review.md`（三轮：FAIL → FAIL → PASS_WITH_NOTES）。

## 1. 实现

| 文件 | 作用 |
|---|---|
| `features/backup/BackupTypes.ets` | schema v1、上限（50MB / 10000 条 / 2000 列表 / 100000 引用）、结果类型 |
| `features/backup/BackupService.ets` | JSON 导出/选择、校验、匹配、合并/覆盖、隐私过滤、pre-restore 快照、回滚、持久化门禁 |
| `pages/SettingsPage.ets` | 设置 → 备份与恢复：导出/恢复、预览对话框（合并/覆盖）、错误 toast |
| `data/LibraryRepository.ets` | 保存失败计数 `saveFailures()`、`flushSaves()`、写入字节校验 |
| `data/SettingsRepository.ets` | 设置写入批次 `beginWriteBatch()`、`flushPending()`、失败标记 |
| `base|en_US/element/string.json` | 备份文案 |

导出字段：`schemaVersion/appVersion/exportedAt/settings/items/playlists/exclusionRules`。items 仅含 `id/fingerprint/fileName/title/mediaType/size/durationMs/positionMs/completed/favorite/lastPlayed/dateAdded`，不含 sandboxPath/sourceUri/thumb/poster/privateItem；播放列表只导出非私密条目的 id。不导出凭据、网络 URL header、隐私条目、日志/缓存。

恢复：选择文件 → 大小/schema/数组/数量校验 → 预览条目/播放列表数 → 合并或覆盖 → 匹配当前库（fingerprint，否则 fileName+size；跳过私密项）→ 更新收藏/进度/完成/最后播放 → 播放列表按名称合并/重建 → 应用设置并等待两类持久化 → 失败回滚条目/播放列表/设置。恢复前把**当前**文档写入 `filesDir/pre-restore-<ts>.hyplayer-backup`；快照写入失败会在任何变更前中止。

## 2. 复核修复（本轮）

| 轮次 | 结论 | 主要问题 → 处理 |
|---|---|---|
| 1 | FAIL | P0 快照失败仍覆盖 → 快照写入抛错并在变更前中止；P1 持久化失败不触发回滚 → 仓库失败计数 + 设置批次 flush 门禁；P1 导出不查条目上限 → 导出校验；P1 重复 id 回退冲突 → 唯一化；P2 fd 泄漏/短读写 → finally + 字节校验 |
| 2 | FAIL | P1 回退 id 可占用后续原始 id → 预扫描 reserved；P1 导出未查引用总量 → 导出累加校验；P1 prefs 不可用被当成功 → `writeFailed`；P1 库短写未计数 → 字节比对；P1 回滚未等待落盘 → async rollback + flush 校验；P2 短读覆盖缓冲 → chunk 复制；P2 未知引用漏计 → 全部字符串引用计数 |
| 3 | **PASS_WITH_NOTES** | 无 P0/P1；残余 P2 见 §6 |

## 3. 功能证据（最终 HAP b9db68ba）

截图目录 `docs/evidence/screenshots/M2/backup/`。

### 3.1 导出

| 证据 | 结果 |
|---|---|
| `l20c-export-done.jpg` | toast“备份已导出 · 2 / 1 · 934 B” |
| `artifacts/l20c-export.hyplayer-backup` | 934 B，2 items、1 playlist；`BackupPL` itemIds 指向 `chapter_demo`；无 path/sourceUri；SHA-256 `ff4a6006dd36b54ae0560b01ab4f2e68aefa163136d2038e55a9d4f22fec6b90` |

### 3.2 重复 id / 引用映射（保留 id 冲突）

样本 `artifacts/l20c-reservedids.hyplayer-backup`（290 B）：items 依次为 `x→chapter_demo`、`x→big`、`b1→chapter_demo`，播放列表 `BackupPL` 引用 `b1`。

| 证据 | 结果 |
|---|---|
| `l20c-reservedids-preview.jpg` | 预览“3 个条目、1 个播放列表” |
| `l20c-reservedids-result.jpg` | 合并后 `BackupPL` 仍为“共 1 项”且条目为 `chapter_demo`；回退 id 未占用后出现的原始 `b1`，映射正确 |

### 3.3 覆盖模式与设置恢复

| 证据 | 结果 |
|---|---|
| `l20c-speed-changed.jpg` | “默认倍速”改为 1.5x |
| `l20c-overwrite-preview.jpg` | 恢复对话框，点“覆盖” |
| `l20c-overwrite-done.jpg` | toast“恢复完成” |
| `l20c-speed-restored.jpg` | “默认倍速”回到备份中的 1.0x |

### 3.4 非法输入拒绝

| 证据 | 结果 |
|---|---|
| `l20c-bad.jpg` | 非 JSON（18 B）→ toast“备份文件无效或已损坏” |
| `l20c-future.jpg` | `schemaVersion:2`（93 B）→ toast“备份版本不受支持” |

### 3.5 前序 HAP 已验证的用例

下列用例在 `efcad49d`（首候选）或 `1eb0e758`（第二候选）实测；对应功能的语义在后续构建中保持不变，且最终 HAP 已复测其中的导出、覆盖/设置、映射与拒绝关键分支（§3.1–§3.4）：

| 用例 | 证据 |
|---|---|
| 播放列表条目导出/恢复（含 itemId 映射） | `l20-playlist-item-added.jpg`、`l20-playlist-empty.jpg`、`l20-playlist-restore-done.jpg`、`l20-playlist-restored.jpg`；`artifacts/l20-playlist-export.hyplayer-backup` |
| 隐私条目排除（库 3→2，导出 2 条） | `l20-private-library.jpg`；`artifacts/l20-exported-private-filtered.hyplayer-backup`（883 B） |
| 合并恢复 + pre-restore 快照 | `l20-restore-preview.jpg`、`l20-restore-done.jpg`；`artifacts/l20-pre-restore-sample.json` |
| 空备份拒绝 | `l20-empty.jpg` / `l20b-empty.jpg` |
| 10,001 条 / 51 MB / 2,001 列表拒绝 | `l20b-toomany.jpg`、`l20b-oversize.jpg`、`l20b-manylists.jpg`；`artifacts/l20-toomany.hyplayer-backup`（377,914 B）、`artifacts/l20b-manylists.hyplayer-backup`（59,014 B） |
| 覆盖重置收藏 | `l20b-favorite-before.jpg`、`l20b-favorite-cleared.jpg` |

### 3.6 恢复前快照

每次成功恢复前写入 `filesDir/pre-restore-<ts>.hyplayer-backup`；`l20-restore-done.jpg` 对应 `pre-restore-20261115-211348.hyplayer-backup`，样本 `artifacts/l20-pre-restore-sample.json` 与导出结构一致。

## 4. 安全/隐私

- 不导出 `sandboxPath/sourceUri`、缩略图/海报、私密条目、网络凭据/header、日志/缓存。
- 恢复只更新已存在的库条目（按指纹或 fileName+size），不从备份创建任意路径；私密当前项跳过。
- 恢复前强制写 `pre-restore` 快照，快照失败中止恢复；应用阶段失败回滚条目/播放列表/设置，并等待回滚落盘结果。
- 文件大小上限 50MB、条目上限 10000、列表上限 2000、引用总量上限 100000；schema 必须为 1；未知字段忽略；所有字段经 `stringOr/numberOr/boolOr` 截断与类型收敛；重复 id 使用预保留集合避免抢占。
- 写入使用 UTF-8 字节数校验（`TextEncoder`），读取循环处理短读；文件句柄在 finally 关闭。
- 文案/日志不含标题或路径；HAP 未新增权限。

## 5. 测试矩阵

| 用例 | 结果 | 构建 |
|---|---|---|
| 3 条库导出 | 通过（3 条 JSON，1.2 KB） | efcad49d |
| 2 条库 + 1 列表导出 | 通过（934 B） | b9db68ba |
| 预览 + 合并恢复 | 通过（pre-restore 快照） | efcad49d |
| 隐私条目排除 | 通过（库 3→2；导出 2 条） | efcad49d |
| 播放列表条目导出/恢复 | 通过（0 项 → 恢复 1 项 chapter_demo） | efcad49d |
| 覆盖模式 + 设置恢复 | 通过（1.5x → 1.0x；收藏重置在 1eb0e758 验证） | 1eb0e758 / b9db68ba |
| 重复 id 冲突（`b2/x/x`） | 通过（列表不新增 big） | 1eb0e758 |
| 保留 id 冲突（`x/x/b1`） | 通过（列表仍只有 chapter_demo） | b9db68ba |
| 损坏 JSON 拒绝 | 通过 | efcad49d / b9db68ba |
| 高 schemaVersion 拒绝 | 通过 | efcad49d / b9db68ba |
| 空备份拒绝 | 通过 | efcad49d / 1eb0e758 |
| 50MB 上限 | 通过（51MB 拒绝） | efcad49d / 1eb0e758 |
| 10000 条上限 | 通过（10,001 条拒绝） | efcad49d / 1eb0e758 |
| 2000 列表上限 | 通过（2,001 列表拒绝） | 1eb0e758 |
| 凭据/路径泄漏 | 导出 JSON 检查通过 | 全部 |
| 恢复失败回滚 | **代码路径 + 静态复核；无设备故障注入** | — |

## 6. 残余问题

### P1（验证缺口，非确认代码缺陷）

1. **回滚未设备验收**：`applyBackup` 的 catch → `await rollback` 已实现并等待落盘，但当前无故障注入口，无法在设备上确定性触发。第三轮复核明确：不计为 P1 代码缺陷，但不能宣称回滚已通过设备验收。

### P2

- 回滚通过 `createPlaylist` 重建播放列表，列表 id/时间戳会变化，顺序因 `unshift` 反转；回滚后界面若持有旧列表 id 会失效。
- `name` 为空的播放列表在计数前被跳过，极端情况下其 `itemIds` 不计入引用总量（不进入恢复，未构成 P1）。
- 条目数/引用数超限复用 `size` 错误，toast 统一为“备份文件过大”，与真实原因不完全一致。
- 语言设置恢复走 `setAppPreferredLanguage`，界面可能需冷启动才完全切换；未在恢复流程提示。
- 空播放列表也会导出/恢复名称。
- 覆盖模式没有二次确认（预览对话框直接提供“覆盖”）。
- 恢复仅支持 schema v1；尚无 v1→v2 迁移。
- 播放列表恢复按名称合并；重名策略为 `uniquePlaylistName` 追加，可能与源名称不同。

## 7. 结论

L-20 为 **E 级 PASS_WITH_NOTES**：主链路、播放列表条目、覆盖/设置、隐私过滤、非法输入与上限拒绝均有设备证据；三轮独立复核以 PASS_WITH_NOTES 结束，无 P0/P1。残余为回滚设备故障注入缺口与上述 P2。D/C 未涉及。

## 8. 2026-11-23 空库恢复与宿主回滚复验

### 隔离包恢复

签名隔离包 `0791a6d6` 在 API 26 x86_64 的 M0_Phone_Land 通过正常备份界面复验。2,062 项输入相对 `b28ab668` 仅改 `AppScope/app.json5` 的包名，隔离包从自己的空库开始。主应用在试验前后仅核对包信息。36 份设备回执、总结和 10 份宿主材料的散列均已核对。[构建与设备核对](artifacts/l20-clean-library-0791a6d6/verification.json)

通过系统选择器导出 1,136 字节备份。设备核对两项自有媒体、仅 A 收藏、A 的 34,067 ms 进度、A→B 列表和 1.5 倍默认速度。在仅本地模式通过正常设置启用了合成 Asset，导出检查确认测试标记、凭据字段以及源路径和 URL 均未出现。归档的是 943 字节脱敏回执，其散列与原备份分别记录。[设备导出回执](artifacts/l20-clean-library-0791a6d6/backup-content-redacted.json)

清理隔离库和测试列表，保留原媒体文件。直接覆盖恢复匹配 0 项、跳过 2 项，库仍为空，恢复的列表无条目。经系统选择器重新授权同两份媒体，再覆盖恢复匹配 2 项、跳过 0 项。冷启后库中只有这两项，A 收藏、A→B 顺序和默认 1.5 倍均保留。继续观看请求 34,067 ms，SDK 实际定位 34,172 ms，随后报告首帧。[空库覆盖回执](artifacts/l20-clean-library-0791a6d6/restore-missing.json) · [重新授权后覆盖回执](artifacts/l20-clean-library-0791a6d6/restore-relinked.json) · [续播日志节选](artifacts/l20-clean-library-0791a6d6/cold-continuation-excerpt.log)

合成 Asset 在恢复后仍在，随后从设置移除。试验清理自建库、列表、两份媒体、导出文件及两个测试包。主应用的包信息与已验证的 `b28ab668` 保留安装一致。本轮模拟器已停止，HDC 目标与转发均为空。该构建的损坏、高版本及提交后设备回滚仍待验，`TC-L20-001` 待完整设备记录。[清理与复验范围](artifacts/l20-clean-library-0791a6d6/verification.json)

### B28 源码宿主回放

使用相同测试字节在历史源码和 `b28ab668` 冻结源码各复跑三项，结果均为 3/3。正常导出与恢复保留语言和默认速度。SDK 拒绝应用恢复语言、原子替换 `library.json` 失败时，保留旧语言、设置、媒体及列表。另有保存链取消与独占恢复测试 1/1。故障由宿主语言调用及临时文件适配层注入。[B28 三项回放](artifacts/l20-clean-library-0791a6d6/b28-scoped.log) · [保存链取消](artifacts/l20-clean-library-0791a6d6/b28-cancellation.log)

旧全量入口在 B28 查找已变更的 `PlayerPage.retry()` 提取位置时停止。此次回放省略该无关的列表测试注册行，复用原用例。设备故障注入和 B28 的全量宿主回归仍待验。[来源与范围核对](artifacts/l20-clean-library-0791a6d6/verification.json) · [SHA-256 清单](artifacts/l20-clean-library-0791a6d6/SHA256SUMS.txt)
