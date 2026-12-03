# P-14 截图与截帧

2026-11-22，最新签名包通过 API 26 模拟器的系统选择器 PNG 文件保存验证。相册、DRM/secure、HDR、OSD 和隐私锁仍待验收。下列 2026-11-17 记录对应当时的未签名包。[2026-11-22 播放器复验](G20-player-regression-20261122.md)

> 日期：2026-11-17
> 结论：**P-14 文件保存子范围代码主路径完成，独立静态复核 2 轮无 P0/P1（保留 P2）；最终 unsigned HAP 未签名、未安装、未设备验证；相册/DRM/HDR/OSD/隐私锁未覆盖。** ROADMAP 记 `[~]`。
> 最终源码：`03a49f424ea47c8a1b65ef1daa8a21215c0ae4c5bb93b00dfdef8698ee303447`
> 最终 unsigned HAP：`a19483682ceb3efd93f81777fb1e66987bea949b8a2c3263833457db671b1140`（9,117,729 B）；signed `NONE`（`OHOS_SIGN_KEYSTORE_PWD` 不可用）。
> 持久副本：`docs/evidence/artifacts/p14-a1948368-unsigned.hap`、`p14-SHA256SUMS.txt`。

## 1. 子范围

- 支持：播放器“更多”菜单“截图”；从 XComponent Surface 截取当前视频帧（不含 OSD/字幕叠加），编码 PNG；DocumentViewPicker 选择保存位置；成功/取消/未就绪/失败提示；无新增权限。
- 不支持：相册（SaveButton/photoAccessHelper）、DRM/secure、HDR 色调映射、OSD/外挂字幕合成、隐私锁协同、旋转/翻转元数据修正。
- 文件名只含时间戳，不含媒体标题；日志只记录错误码。

## 2. 代码

| 文件 | 内容 |
|---|---|
| `features/player/ScreenshotService.ets` | 新增：`image.createPixelMapFromSurface(surfaceId)`（API 15 无 region）；`ImagePacker.packToFile` 先写 cache 临时 PNG；关闭临时 fd、释放 PixelMap/packer 后再打开 picker；`DocumentViewPicker.save` 选目标；`fs.copyFile(path, fd)` 写入；取消返回 CANCELLED；Surface 错误码 401/62980105/62980178 返回 NOT_READY；编码后 isCancelled 检查；临时文件 finally 删除；日志仅 code |
| `pages/PlayerPage.ets` | 更多菜单截图入口；surfaceId/surfaceId 状态检查；busy 防重入；closeSheet；disposed/pageHidden 后不回写 Toast；结果提示走资源；`resourceText` |
| `resources/base|en_US/string.json` | screenshot_title/hint/saved/cancelled/not_ready/failed |

## 3. 静态复核

- 第 1 轮：PASS，无 P0/P1；4 × P2（异步生命周期、Surface 丢失分类、失败目标文件残留、英文 Toast）。
- 第 2 轮：PASS，无 P0/P1；2 × P2（隐藏页面回写/取消覆盖、文档 URI unlink 不适用）。
- 已修：编码后 isCancelled、disposed/pageHidden 不回写、Surface 错误码映射、中英文资源；移除对文档 URI 的无效 unlink。
- 详见 `docs/evidence/M2-screenshot-review.md`。

## 4. 残余与未验证

- P2：失败时 picker 已创建的目标文件可能留下空文件/部分 PNG；`fs.unlink` 不接受 DocumentViewPicker URI，未做可靠清理。
- P2：页面短暂隐藏后恢复、picker 等待期间页面失效等生命周期边界未完全建模；isCancelled 只在编码后/picker 前检查一次。
- 相册保存（SaveButton）、DRM/secure、HDR、OSD/字幕合成、隐私锁（EntryAbility 窗口隐私模式）未覆盖；隐私锁期间在途截图行为未验证。
- Surface 旋转/翻转、播放/暂停帧正确性、黑帧、后台/重建、连续截图、目标存储错误、缩放裁剪均未设备验证。
- 未新增权限；`createPixelMapFromSurface` 与 picker URI 写入的实际可用性未设备验证。
- 最终 HAP 未签名、未安装；本文件不声称 E 级设备行为通过。

## 5. 结论

P-14 文件保存子范围代码主路径完成：Surface 截帧、PNG 编码、DocumentViewPicker 保存、取消/失败提示、无权限新增、日志脱敏。独立静态复核无 P0/P1；因无签名凭据，设备与 D 级均未验收，P-14 记 `[~]`。
