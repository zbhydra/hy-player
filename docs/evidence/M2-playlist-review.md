# L-13 M3U/PLS 导入导出独立复核记录

> 复核方：Codex（gpt-6.1-sol；前三轮 xhigh，第四轮 high），只读静态审查；未修改仓库、未运行构建或设备命令。
> 复核对象：`features/library/PlaylistFileService.ets`、`pages/LibraryPage.ets` 导入/导出相关方法、`data/LibraryRepository.ets` 新增批量方法、`playlist_*` 文案。
> 最终结论（第四轮）：**PASS_WITH_NOTES（E 子范围；无 P0/P1）**。

## 1. 时间线

| 轮次 | 代码指纹 | 结论 | 主要问题 |
|---|---|---|---|
| 1 | b8381679 | **FAIL** | 1 × P1、9 × P2 |
| 2 | 31482652 | **FAIL** | 1 × P1、3 × P2（部分修复未闭合） |
| 3 | 0e893f07 | **FAIL** | 1 × P1（播放列表网格计数仍 O(N×L)） |
| 4 | 6191dd12 | **PASS_WITH_NOTES** | 无 P0/P1 |

## 2. 第一轮（FAIL）

P1：10,000 条导入在 UI 线程线性扫描（`addToPlaylist` 逐项 `indexOf/hasEntry`）。

P2：合法文件名（`?/#/%`）导出后无法回读；标题含 `[playlist]` 误判 PLS；同 basename 静默匹配第一条；导出受当前搜索过滤；GBK 回退非严格；短读覆盖缓冲；零播放列表无导入入口；路径/URI 分类可绕过；导出无大小/条数上限。

## 3. 第二轮（FAIL）

- P1：导入确认后打开详情，`playlistEntries()` 逐 id `findEntry`，并 `ForEach` 创建全部项，10k 规模仍 O(N×L)。
- P2：字面 `%` 文件名被误拒；raw/decoded 命中不同条目未判歧义；URI 分类在解码前检查，`%68ttps://` 等可绕过分类。

修复：
- `addToPlaylistBulk`（Set）；
- basename raw/decoded 双键匹配、`#` 前缀导出加 `./`；
- PLS 仅首行 `[playlist]`；
- ambiguous 标记；
- 导出改用完整播放列表成员（过滤私密，不受搜索影响）；
- GBK fatal；
- 短读 chunk 复制；
- 空列表也显示导入；
- decode 后再判 scheme/authority；
- 导出 ≤10000 条 / ≤2MB。

## 4. 第三轮（FAIL，仅 1 P1）

- 导入后网格刷新 `visiblePlaylistCount` 仍逐 id `findEntry`，10k×10k 约 5000 万次比较。
- 三个 P2（`%` 文件名、跨键歧义、URI 解码顺序）关闭；批量解析、无自动打开详情、导出成员解析通过。

## 5. 第四轮（PASS_WITH_NOTES）

修复：`refresh()` 一次性构建 `visibleLibraryIds: Set`；`visiblePlaylistCount` 改为 `Set.has`；导入路径整体期望 O(N+L)（PLS 排序 O(L log L) 保留）。私密状态变化经 `refresh()` 重建 Set。

复核确认：P1 关闭；无新增 P0/P1。保留 P2：手工打开 10k 播放列表的 `List + ForEach` 页面虚拟化限制。范围说明：仅 basename 关联现有库，不复制外部文件/不导入 URL/无逐条勾选。

## 6. 结论

L-13 子范围以 PASS_WITH_NOTES（E）关闭，无 P0/P1；原始 L-13 的外部文件复制/引用、相对路径解析、URL 入库、逐条勾选未实现，**不整项签收**。
