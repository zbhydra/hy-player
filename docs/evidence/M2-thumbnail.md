# L-06 缩略图与封面验证

## 2026-11-22 集成验证

**E 子范围 PASS_WITH_NOTES**。API 26 x86_64 手机模拟器通过覆盖安装和启动。用系统文件选择器导入 5 个合成 MP4 与 1 个合成 MP3，验证视频列表缩略图、海报墙和手动重新生成。MP3 显示合成内嵌封面。

| 验证 | 结果 |
| --- | --- |
| 列表和重新生成 | 测试视频的缩略图正常显示。手动操作提示「封面已重新生成」，重生成后的裁切图与原图 SHA-256 相同。 |
| 海报滚动恢复 | 海报滚出可见区再返回后，测试视频裁切图 SHA-256 相同。 |
| 音频内嵌封面 | MP3 的海报显示合成内嵌图片。 |
| 宿主与复审 | L-06 三组通过 18、13、5 个用例。相邻 L-17 共 19 个用例通过。独立复审的 ENOSPC 重试 P1 已闭环。 |

归档图仅含合成素材和对应缩略图区域。[视频列表](artifacts/l06-integrated-list-video.png) · [视频海报](artifacts/l06-integrated-poster-video.png) · [MP3 内嵌封面](artifacts/l06-integrated-poster-audio.png) · [L-17 记录](M2-tmdb.md)

Hvigor 构建耗时 28.802 秒，SDK 公共调试签名已验签。构建前后冻结的 113 文件清单逐字节相同，清单 SHA-256 为 `fde7ced9c14bd08bd54676a7893b9e64fb11c7563b28d411d76fd49afcb67ee6`。

| 产物 | 字节数 | SHA-256 |
| --- | ---: | --- |
| [未签名 HAP](artifacts/l06-integrated-97052a33-unsigned.hap) | 10,050,746 | `97052a33b86527b08979e2f8306ef5005076922d8a6d7f6f5a80dd74fda53963` |
| [调试签名 HAP](artifacts/l06-integrated-7a8a3f6d-signed.hap) | 10,151,332 | `7a8a3f6d5da8a34b66f14d28dd54477bd7aea5f7b8add1b5bba8ac31d5939fe7` |

在归档目录运行 `sha256sum --strict -c l06-integrated-SHA256SUMS.txt` 可核对 HAP 和裁切图。[校验清单](artifacts/l06-integrated-SHA256SUMS.txt)

大库与存储压力下的缓存和并发、内存峰值、10-bit/HDR 取帧仍待设备验收。测试媒体清除后恢复列表视图。

## 2026-11-16 单选重新生成

> 日期：2026-11-16
> 结论：**E 子范围 PASS_WITH_NOTES（独立复核 3 轮，无 P0/P1）**。本轮只实现“单选 → 重生成视频缩略图”与旧文件清理；L-06 的两级队列、内存/磁盘 LRU、失败重试状态、主队列同条目串行仍未实现，**L-06 不整项签收**；D（并发解码/内存/10bit/HDR）未验收。
> 最终 HAP：signed `453ba7d210e723095a864e5e464cacd9331e82b61a5d45201b3d3e3831d214d8`（8,755,836 B）；unsigned `0b070bafeba106ba9e382d355ecb2bd33150e4daf339192243429dfb4f8d3020`（8,664,470 B）；源码 `a7c5ba9feb3714b50f735ed17e7be8b019aef9c1ce2701020e92d9e8e22e231e`。
> 设备：phone `127.0.0.1:10020`，1320×2232，API 26；10057/5555 安装（`artifacts/l06-install.log`）。
> 截图：2 张，`docs/evidence/screenshots/M2/thumbnail/`。
> 复核记录：`docs/evidence/M2-thumbnail-review.md`（3 轮）。

### 1. 实现

| 文件 | 作用 |
|---|---|
| `features/library/MetadataService.ets` | `regenerateThumb(entryId)`：仅视频、源存在→打开→生成 `<id>-<ts>.jpg`→持久化 thumbPath/metadataState→删除旧图；失败保留/清理策略 |
| `data/LibraryRepository.ets` | 新增 `updateThumbPathAndWait()`：只改 thumbPath/metadataState，等待落盘，失败按 id 回滚两字段 |
| `pages/LibraryPage.ets` | 单选操作栏新增“重生成封面”；`coverBusy` 防重入；成功/失败 toast；refresh 触发卡片/海报墙按 thumbPath key 重建 |
| `base|en_US/element/string.json` | `cover_regenerate` / `_done` / `_failed` |

行为：媒体库长按或“选择”进入多选 → 单选一个视频 → “重生成封面” → 生成新文件名缩略图并更新库；成功 toast“封面已重新生成”。海报墙若已有手选 posterPath，仍优先显示手选封面。

### 2. 设备证据

截图 `docs/evidence/screenshots/M2/thumbnail/`：

| 证据 | 结果 |
|---|---|
| `l06-selected.jpg` | 单选 `chapter_demo`，操作栏显示“导入 NFO / 选择封面 / 重生成封面” |
| `l06-regenerated.jpg` | 点击后 toast“封面已重新生成”；缩略图正常显示 |

日志（最终 HAP）：`thumbnail generated id=dl-dlmwhpy6g2je37` → `thumbnail regenerated id=dl-dlmwhpy6g2je37`（仅内部 id，无标题/路径）。

### 3. 安全/隐私

- 仅接受视频条目；源缺失/非视频返回失败，不创建任务。
- 日志仅内部 id/错误码；不含标题、路径、URI。
- 生成新文件后先 `await updateThumbPathAndWait` 成功，再删除旧缩略图；保存失败保留新文件（避免磁盘引用已删除文件），内存按 id 回滚 thumbPath/metadataState，不影响收藏/进度/海报/私密标记。
- 条目在生成期间被删除 → 删除新 JPG 并返回失败。

### 4. 残余 P2 / 未实现

- 与 MetadataService 主队列无同条目串行：新导入视频仍在生成时点“重生成”，主队列晚完成可能把路径写回固定 `<id>.jpg`，留下无引用 JPG。
- 保存失败时内存/磁盘可能短暂不一致（磁盘新图、内存旧图），两者文件均存在；下一次成功保存对齐，孤儿文件需后续清理。
- L-06 两级队列（首屏/后台）、内存/磁盘 LRU、失败状态与 24h 重试、长按入口（当前为多选操作栏）未实现。
- 旧缩略图删除无目录边界校验，依赖持久化 thumbPath 有效。
- D：并发解码耗时、内存峰值、10bit/HDR 取帧未验收。

### 5. 结论

L-06 “重新生成封面”子范围 **E PASS_WITH_NOTES**（独立复核 3 轮，无 P0/P1）。L-06 整项（两级队列/LRU/失败重试）与 D 未完成，不整项签收。
