# L-10 收藏/合集独立复核记录

> 复核方：Codex（gpt-6.1-sol；第一轮 xhigh，第二轮 high），只读静态审查；未修改仓库、未运行构建或设备命令。
> 最终结论：待回填。

## 1. 复核范围

- `LibraryRepository.ets`：Collection/CollectionOpResult、library.json v4、normalize/load、deleteEntries 级联、create/rename/delete/add/remove/swap、写入事务与回滚、`.tmp`/`.bak` 恢复。
- `LibraryPage.ets`：合集 chip/列表/详情、创建/重命名/删除、加入合集、上/下移、导出、隐私过滤、selection 互斥、collectionBusy、createToken。
- `MediaCard.ets`：removeCollection 文案。
- `string.json`（base/en_US）。
- 复用 `PlaylistFileService.exportPlaylist` 的导出路径。

## 2. 轮次

### 2.1 第一轮（xhigh）：FAIL，3 × P1 + 2 × P2

| 严重度 | 问题 | 处理 |
|---|---|---|
| P1 | `writeData` 失败回退先 unlink 主文件，第二次 rename 前被杀 → 主文件缺失，启动只认主文件 → 空库 | 改为“主文件→.bak，再 .tmp→主文件；失败恢复 .bak”；加载顺序 `library.json → .tmp → .bak`；主文件损坏改名 `.corrupt` 后继续尝试备份 |
| P1 | 写入串行化只排队文件写，未隔离未提交内存修改；排队保存可能把随后回滚的变更写盘 | 删除 `writeNow`；新增 `executeCollectionOp`：验证/变更/写盘/回滚作为同一链任务；其他保存只能在此之前或之后执行 |
| P1 | 全私密合集空态根据原始 itemIds 显示“内容已隐藏”，泄露私密条目归属 | 统一显示普通空态；不再区分真空/全私密/悬空 id；删除 `collectionItemCount` |
| P2 | 刷新后 `visibleEntries.indexOf(entry)` 用旧对象引用，排序按钮失效 | 改为按 `entry.id` 查找当前索引 |
| P2 | 旧异步创建请求无条件关闭后来打开的播放列表对话框，并读取已变化的 thenAdd/selectedIds | 新增 `createToken`；提交时捕获 token/renaming/thenAdd/collectionId/selectedIds；每个 await 后校验 token；面板关闭时不再清空新选择 |

### 2.2 第二轮（high）：FAIL，3 × P1 + 4 × P2

| 严重度 | 问题 | 处理 |
|---|---|---|
| P1 | 从 `.tmp` 恢复后，下一次保存以 TRUNC 打开同一 `.tmp`，写失败会清空唯一副本 | `promoteRecovered`：恢复后先 copy 主文件，失败再 rename；两者都失败才置 `recoverySource`，写临时文件改用 `.write.tmp`，不截断恢复源 |
| P1 | 删除合集写失败且主文件恢复失败时，未提交 `.tmp` 留在磁盘，重启后重新执行已报失败的删除 | writeData 在写/fsync 未完成、主→.bak 失败、.tmp→主失败三个分支都清理未提交 tmp；启动只从已提交文件或崩溃完整 tmp 恢复 |
| P1 | `null`/`{}` 等“可解析但非文档”的主文件被当成空库，跳过有效 `.bak` 并覆盖 | `parseLibrary` 顶层校验：非 null 对象且 `items` 为数组，否则抛错；加载继续 `.tmp`/`.bak`，主文件改名 `.corrupt` |
| P2 | 加入面板仅靠布尔，旧操作可能关闭新面板并清空新选择 | 新增 `addToken`；打开/取消/openCreateDialog 自增；提交捕获 token 与 selectedIds，完成后仅 token 匹配才更新 UI |
| P2 | cancel 后 createToken 直接返回，导致“创建并加入”只创建空合集 | 创建成功后无条件完成 addToCollection（业务步骤）；token 只约束 toast/关闭/导航/清空输入 |
| P2 | 合集卡片 ForEach key 仅含 id，刷新换 clone 后名称/计数停留旧值 | key 加入 name、visibleCollectionCount、updatedAt；加入面板同样处理 |
| P2 | 其他 notify 可能发布待提交状态；写失败回滚后未通知 | `safeRollback` 包裹回滚；apply 异常/写失败 rollback 后调用 notify 刷新为已提交状态 |

第二轮确认已闭合：保存串行化、隐私空态、排序按 ID 查找、旧创建请求直接误关对话框。

### 2.3 第三轮（high）：FAIL，3 × P1 + 2 × P2

| 严重度 | 问题 | 处理 |
|---|---|---|
| P1 | `.bak` 恢复提升失败且坏主文件仍在时，下次保存仍会删除/轮换恢复源 `.bak` | 新增 `protectBackup`：恢复提升失败后禁止备份轮换，不删/不动 `.bak`，只尝试替换主文件；成功提交后才清除 |
| P1 | `.tmp` 恢复提升失败后保留旧 `.tmp`，后续成功提交 B 后旧 A 仍可能遮蔽 B | 重新定义 `.tmp` 为纯 scratch，**永不参与启动加载**；启动候选只保留 主文件、`.bak`；成功提交不再需要淘汰旧 tmp |
| P1 | close 异常/清理失败仍可能留下完整 tmp，失败操作重启后生效 | close 失败标记并清理 tmp；tmp 不再被加载，因此即使清理失败也不会重放失败事务 |
| P2 | thenAdd 第二步失败后无法直接重试加入 | 保留为残余（需把创建+加入合并为仓库事务，或保存已创建 id 提供重试） |
| P2 | 页面销毁后旧请求仍可 toast/更新状态 | `aboutToDisappear` 自增 createToken/addToken；业务继续，UI 回调失效 |

第三轮确认已闭合：`.tmp` 恢复源截断、失败删除重放、结构无效主文件回退备份。

### 2.4 第四轮（high）：FAIL，1 × P1 + 1 × P2

| 严重度 | 问题 | 处理 |
|---|---|---|
| P1 | `updateThumbPathAndWait`/`updatePosterPathAndWait` 在入队前修改共享内存；前面的合集事务可能把该修改一并提交，随后它们自己的写失败并回滚/删除文件，重启后引用已删封面 | 两个方法改为单个 writeTail 任务：任务内查找、记录旧值、修改、notify、await writeData；失败在同一任务内按 id 回滚、notify、抛错。前序保存无法再提前提交 |
| P2 | 页面销毁后删除/移出/排序的 await 回调仍可 toast/改导航；finally 无条件写 collectionBusy | 新增 `pageAlive`；aboutToDisappear 置 false 并自增 token；delete/remove/move await 后检查；所有 collection async 的 finally 仅在 pageAlive 时重置 busy；aboutToAppear 重置 pageAlive/busy |

第四轮确认已闭合：`.bak` 保护、`.tmp` 不参与启动恢复、close/清理失败不重放失败事务。

### 2.5 第五轮（high）：FAIL，1 × P1 + 1 × P2

| 严重度 | 问题 | 处理 |
|---|---|---|
| P1 | 封面任务已改内存并 notify、写盘未完成时启动备份恢复；rollback 快照含待提交封面路径，封面写失败回滚并删除新文件后，恢复回滚又把新路径写回，指向已删文件 | `BackupService.applyBackup` 开头 `await repo.flushSaves()`，等所有排队写提交/回滚后再取 snapshotEntries/playlists/saveBaseline；恢复前不再捕获待提交路径 |
| P2 | 路径更新在排队期间条目被删除，found=false 仍 resolve 成功，新文件成为孤儿且提示成功 | 两个方法改为 `Promise<boolean>`；false 表示条目已消失。MetadataService 删除新缩略图并返回 false；NfoService 删除新封面并报 MISSING |

第五轮确认已闭合：路径修改/写盘/回滚同链；pageAlive 覆盖。

### 2.6 第六轮（high）：FAIL，1 × P1

| 严重度 | 问题 | 处理 |
|---|---|---|
| P1 | `flushSaves()` 只等待调用时 tail，期间追加的封面任务仍可能在快照前改内存并被捕获；恢复期间成功/失败的封面也会破坏回滚快照 | 仓库级 `exclusive` + `runExclusive`：置位后循环排空 writeTail，再在同一互斥段内取快照、执行恢复/回滚、等待写入；期间封面/缩略图返回 false、合集变更返回 busy；结束后清除互斥 |

第六轮确认已闭合：失败基线、boolean 调用方清理、L-06 顺序。

### 2.7 第七轮（high）：FAIL，1 × P1

| 严重度 | 问题 | 处理 |
|---|---|---|
| P1 | 两次 `runExclusive` 可重叠；A 结束把 boolean 清 false，B 失去保护，封面任务可在 B 回滚前提交并删除旧图 | `exclusivePending` + `exclusiveTail` 串行队列；调用即置 exclusive，operation 按队列依次执行排空/快照/恢复/回滚，仅最后一个持有者结束才清除 exclusive |

第七轮确认已闭合：单次恢复排空/快照顺序、无内部死锁、busy 收尾。

### 2.8 第八轮（high）：PASS_WITH_NOTES（P0=0，P1=0，P2=1）

| 严重度 | 问题 | 处理 |
|---|---|---|
| P2 | 后台元数据 `commitMetadata` 经 `updateEntry` 直接替换 thumbPath，不检查 exclusive；恢复失败整条目回滚会覆盖新缩略图路径 | 保留为残余：L-10 显式路径更新/合集事务已受 exclusive 保护；后台元数据提交需后续并入写链事务并定义 busy 重试/文件清理责任 |

闭合确认：多次 runExclusive 按 exclusiveTail 串行，A 完成不清 B 保护；异常路径 pending/tail 释放；无 writeTail↔exclusiveTail 交叉死锁；drainWrites 不漏有限追加；显式封面/缩略图/合集检查与既有协议无回归。

## 3. 结论

L-10 收藏/合集 **E 子范围 PASS_WITH_NOTES**：独立复核 8 轮（FAIL→FAIL→FAIL→FAIL→FAIL→FAIL→FAIL→PASS_WITH_NOTES），最终无 P0/P1；1 项 P2（后台元数据提交绕过恢复互斥）与已知残余见证据文档。