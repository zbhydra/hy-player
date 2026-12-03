# L-20 备份/恢复独立复核记录

> 复核方：Codex（gpt-6.1-sol，reasoning xhigh），只读静态审查；未修改仓库、未运行构建或设备命令。
> 复核对象：`features/backup/BackupService.ets`、`BackupTypes.ets`、`pages/SettingsPage.ets`（备份部分），对照 `LibraryRepository.ets` / `SettingsRepository.ets`。
> 最终结论（第三轮）：**PASS_WITH_NOTES，无 P0/P1**。

## 1. 时间线

| 轮次 | 代码指纹 | 结论 | 说明 |
|---|---|---|---|
| 1 | `83c12eea` / HAP `efcad49d` | **FAIL** | 1 × P0、3 × P1、4 × P2 |
| 2 | `928e2be9` / HAP `1eb0e758` | **FAIL** | 5 × P1、3 × P2（含第一轮修复未闭合项） |
| 3 | `d49a6cb1` / HAP `b9db68ba` | **PASS_WITH_NOTES** | 无 P0/P1；2 × P2 |

## 2. 第一轮 findings 与处理

| 严重度 | 问题 | 处理 |
|---|---|---|
| P0 | `writePreRestore` 吞异常，快照失败仍继续覆盖（原 533/192） | 快照写入失败抛 `BackupFailure('write')`，在任何变更前中止；写路径 finally 关闭 |
| P1 | 条目/设置持久化失败被吞，仍报“恢复完成”且不回滚 | 仓库 `saveFailureCount`/`flushSaves()`；设置 `beginWriteBatch()`/`flushPending()`；`applyBackup` 末尾等待并校验，失败抛 `restore` 进入回滚 |
| P1 | 导出不检查 `BACKUP_MAX_ITEMS` | 导出校验条目数（第二轮补充引用总量） |
| P1 | 重复 id 回退 `b<i>` 可能再次冲突 | 唯一化候选循环 |
| P2 | 回滚丢失列表 id/时间/顺序且共用 try | 拆分为独立 try（身份/顺序保留为 P2） |
| P2 | 播放列表数量无上限 | `BACKUP_MAX_PLAYLISTS=2000` |
| P2 | 导出/快照写失败泄漏 fd | 两处 finally |
| P2 | 读写未校验完整长度 | 写比对字节数；读循环 |

## 3. 第二轮 findings 与处理

| 严重度 | 问题 | 处理 |
|---|---|---|
| P1 | 回退 id 可占用后续原始 id（`x/A,x/B,b1/C`） | 预扫描 `reserved` 原始 id，回退同时避开 `reserved` 与 `seen`；设备样本 `x/x/b1` 验证通过 |
| P1 | 导出未检查引用总量 | 导出累加 `playlists[].itemIds`，超 `BACKUP_MAX_PLAYLIST_IDS` 拒绝 |
| P1 | `prefs` 不可用时 `put` 静默返回，`flushPending` 误报成功 | 置 `writeFailed=true` 并告警 |
| P1 | 库写入短写未计数 | `TextEncoder` 字节数 + `fs.write` 返回值比对，短写抛错由 `queueSave` 计数 |
| P1 | 回滚未等待/验证落盘 | `rollback` 改 async，分段 try，最后等待两类保存并比对基线；catch 中 await |
| P2 | 短读覆盖缓冲区 | 每次读取独立 chunk，复制到 `bytes[total]` |
| P2 | 播放列表身份/顺序 | 保留为 P2（见下） |
| P2 | 未知引用不计入总量 | 全部字符串引用计数（空名列表边界保留为 P2） |

## 4. 第三轮结论（原文要点）

- 结论：**PASS_WITH_NOTES，未发现 P0/P1**。
- P2：回滚通过 `createPlaylist` 重建列表，改变 id/时间/顺序（已知项）。
- P2：`name` 为空的列表在计数前被跳过，其 `itemIds` 不计入引用总量；不进入恢复，未构成 P1。
- 第二轮 1–7 项均已关闭；`reserved` 与解析使用相同规范化/过滤规则；导出/恢复上限口径一致；`encodeInto`/`fs.write`/`fs.read` 的字节与 offset 语义核对成立。
- 回滚未做设备故障注入，保留为**验证缺口**，不单独作为 P1 阻塞；但不能宣称回滚已通过设备验收。

## 5. 结论

L-20 代码复核以 PASS_WITH_NOTES 关闭，无 P0/P1；残余 P2 与回滚设备验证缺口记录在 `docs/evidence/M2-backup.md` §6。
