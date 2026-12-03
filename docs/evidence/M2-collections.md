# L-10 收藏/合集 E 子范围证据

> 日期：2026-11-17
> 结论：**E 子范围 PASS_WITH_NOTES（独立复核 8 轮，最终无 P0/P1）**。实现收藏导出与合集 CRUD/排序/导出/隐私过滤；不做合集导入，不做 1000 合集/1 万项压力与写失败故障注入。
> 最终 HAP：signed `04eef32ddbd6b9fdb223aab296f9b3214f19b86042f570aced4159ca65126d4b`（8,997,645 B）；unsigned `095f35fda37490f26584fc939fa7225eac9b68ecf624051562e41ceaac460752`（8,904,553 B）；源码清单 `231dbfcb35334bfeeb06c8983767f88791f46f0a8b6ffc717379f048217a3216`。
> 设备：`127.0.0.1:5555`（M0_Phone_Land，1320×2232，API 26）。
> 截图：23 张，`docs/evidence/screenshots/M2/collections/`（含 SHA256SUMS.txt）。
> 复核记录：`docs/evidence/M2-collections-review.md`（待写）。

## 1. 实现范围

| 能力 | 实现 |
|---|---|
| 收藏 | 沿用既有 `favorite` 布尔与收藏筛选；收藏页新增导出 M3U8/PLS |
| 合集模型 | `library.json` v4 新增 `collections`（id/name/createdAt/updatedAt/itemIds）；一个条目可属于多个合集 |
| 创建 | 名称 trim、≤50 字符、全局唯一（区分大小写）、≤1000 个；同名/空名/超限给出错误文案 |
| 重命名 | 仅改名称；唯一性校验；不改 itemIds/创建时间 |
| 删除 | 仅删除合集；媒体、播放列表、其他合集不受影响；确认对话框 |
| 加入/移出 | 加入去重、只接受当前库存在的 id、每合集 ≤10000 项；移出单项 |
| 排序 | 详情内上移/下移，按“相邻可见项”交换，私密/缺失项不会导致空操作 |
| 导出 | 合集/收藏复用 L-13 `PlaylistFileService`，只写 basename；空列表提示“没有可导出的条目” |
| 隐私 | 卡片计数、详情计数、详情列表、播放队列、导出均过滤 `privateItem`；全部私密时显示与真空合集相同的普通空态，不暴露“有私密条目属于此合集” |
| 持久化 | `library.json` 原子写（主文件→.bak，.tmp→主文件，失败恢复 .bak）；合集变更在 `executeCollectionOp` 中完成验证/写盘/回滚；启动只认主文件→`.bak`（`.tmp` 仅 scratch，不参与恢复）；`ready=false` 时拒绝写入，避免覆盖未加载文档 |
| 媒体删除 | `deleteEntries` 级联从所有合集中移除 id，不删合集本身 |

代码：
- `entry/src/main/ets/data/LibraryRepository.ets`：Collection/CollectionOpResult、v4 归一化/加载、CRUD、executeCollectionOp 事务/回滚、删除级联、`.tmp`/`.bak` 恢复。
- `entry/src/main/ets/pages/LibraryPage.ets`：合集 chip/列表/详情、创建/重命名/删除、加入合集、排序、导出、隐私过滤、selection 互斥、异步防重。
- `entry/src/main/ets/features/library/components/MediaCard.ets`：`removeCollection` 文案开关。
- `entry/src/main/resources/base|en_US/element/string.json`：合集/导出文案。

## 2. 设备证据

最终 HAP `04eef32d` 安装后（保留旧数据）复测：

| 截图 | 结果 |
|---|---|
| `collections-list-final.jpg` | 重装/重启后 Multi 1 项、ExportXZ 2 项保留 |
| `collections-detail-final.jpg` | ExportXZ 详情 2 项、上下移按钮、“移出合集”文案 |
| `collections-add-final.jpg` | 选中 big 加入 Multi 后面板执行成功，Multi 2 项 |
| `collections-remove-final.jpg` | 移出后 Multi 1 项 |
| `collections-export-final.jpg` | 导出合集成功“已导出合集”，`HyPlayer-ExportXZ.m3u8` 回读 big/chapter_demo |
| `collections-duplicate-final.jpg` | 同名 ExportXZ 创建被拒，toast“已有同名合集” |
| `collections-export-empty.jpg` | 空合集导出被拒，toast“没有可导出的条目” |
| `collections-privacy-empty-final.jpg` | Multi 唯一成员设私密后显示普通空态，不暴露私密归属 |
| `collections-write-final.jpg` | `59c852d6` 上合集上下移提交成功（big/chapter_demo 顺序）；`04eef32d` 复测通过 |
| `collections-thumb-final.jpg` | `db16610e` 上缩略图重生成成功并落库；`bca934f9` 回归；`04eef32d` 未单独重测缩略图 |
| `collections-recover-invalid-main.jpg` | 主文件写入 `null` 后启动：拒绝该文档、从 `.bak` 恢复并提升为主文件；`.corrupt` 保留，collections 完整 |
| `collections-final-state.jpg` | 清除私密后 3 项全部可见 |

> 持久化恢复截图来自 `16a99899`（协议在 `db16610e` 未变）；其余 UI 截图来自同一 UI 的 `cbcf810d`/`16a99899`。`04eef32d` 设备回归了合集上下移（缩略图重生成在 `bca934f9` 回归）。

同一功能的早期构建（`e3ff21d4` / `6ff42e52` / `436363d7`）完成、最终构建代码路径相同的截图：

| 截图 | 结果 |
|---|---|
| `collections-empty.jpg` | 空态 + 新建合集 |
| `collections-add-sheet.jpg` | 多选“加入合集”面板 |
| `collections-delete-confirm.jpg` | 删除合集确认（只删合集） |
| `collections-multi-member.jpg` | Multi 含 chapter_demo |
| `collections-multi-member-overlap.jpg` | ExportX 同样含 chapter_demo（多合集归属） |
| `collections-move-final.jpg` | 上下移切换顺序 |
| `collections-create-final.jpg` / `collections-rename-final.jpg` / `collections-delete-final.jpg` | 事务化创建/重命名/删除 |
| `collections-recover-backup.jpg` | 主文件缺失后从 `.bak` 恢复 |
| `favorites-export-toast.jpg` | 收藏导出 PLS 成功“已导出收藏”，`HyPlayer-收藏.pls` 回读 2 条 |

产物：
- `artifacts/l10-04eef32d-signed.hap` / `artifacts/l10-095f35fd-unsigned.hap`。
- `artifacts/l10-export-final.m3u8`：`#EXTM3U` + big.mp4 + chapter_demo.mp4（合集当前顺序）。
- `artifacts/l10-export-favorites.pls`：`[playlist]` 2 条。
- `artifacts/l10-install.log`：`install bundle successfully`。

持久化抽查：`library.json` v4，3 items / 7 playlists / 2 collections（Multi 1、ExportXZ 2）；全部 `privateItem=false`；hilog 无 LibraryRepository 保存失败。

## 3. 独立复核

`M2-collections-review.md`：8 轮（FAIL→FAIL→FAIL→FAIL→FAIL→FAIL→FAIL→PASS_WITH_NOTES）。最终无 P0/P1；剩余 P2：后台元数据 `commitMetadata` 经 `updateEntry` 直接替换 `thumbPath`，不检查恢复互斥。

## 4. 残余

- 不做合集导入（研究文档允许 M3 可选 JSON）；未实现独立标签体系（仅合集分组）。
- L-20 备份/恢复不包含合集；恢复不会修改合集，但备份文件不含合集。
- 未实测 1000 合集、单合集 10000 项、1 万条库性能；未做真实掉电/rename 故障注入。
- 名称 >50 字符静默截断；同名判断区分大小写。
- 合集详情搜索框不生效；排序用上/下移按钮，不提供拖拽。
- 收藏导出入口仅在收藏页显示。
- 状态机/会话边界（如写入期间切换页面）已加 mode/token/pageAlive 守卫，但未做 UI 自动化并发注入。
- P2 残余：后台元数据提交（`updateEntry`）不检查恢复 exclusive，恢复失败回滚可能覆盖后台新缩略图路径；未设备注入。
- 设备验证了“主文件缺失从 .bak 恢复”和“主文件为 null 时拒绝并回退 .bak”；`.tmp` 不参与启动恢复、失败写清理与备份保护为代码审查，未做真实掉电/rename 注入。
- 隐私取舍：全私密合集使用普通空态而非“内容已隐藏”，优先避免泄露条目归属。
- D/C（真机/大库/横屏/平板）未验收。

## 5. 结论

L-10 收藏/合集为 **E 子范围 PASS_WITH_NOTES**：创建/重命名/删除/加入/移出/排序/隐私过滤/两种导出/重启保留已设备验证；合集导入、备份包含合集、极限规模与故障注入未完成，不整项签收。
