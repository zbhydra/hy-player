# P-14 截图/截帧独立复核记录

> 复核方：Codex（gpt-6.1-sol，high），只读静态审查；未修改仓库、未运行构建或设备命令。
> 最终结论：**无 P0/P1（第 1、2 轮 PASS）；保留 2 项 P2；设备验收 OPEN**。

## 1. 范围

- `features/player/ScreenshotService.ets`
- `pages/PlayerPage.ets` 截图入口/结果提示/resourceText
- `resources/base|en_US/element/string.json` 截图字符串

## 2. 轮次

### 2.1 第 1 轮：PASS，无 P0/P1，4 × P2

| 严重度 | 问题 | 处理 |
|---|---|---|
| P2 | 编码期间退出/切页，完成后仍拉起 picker 并回写已隐藏/销毁页面 | 服务加 isCancelled；页面 disposed/pageHidden 时跳过 Toast；构建 |
| P2 | Surface 在入口检查后丢失，401/62980105/62980178 被归为普通失败 | catch 映射为 NOT_READY |
| P2 | picker 创建目标后打开/拷贝失败，留下空/部分文件 | 曾尝试 unlink，第 2 轮确认 URI 不适用后改为残余记录 |
| P2 | 英文环境结果 Toast 中文 | 新增 screenshot_saved/cancelled/not_ready/failed，resourceText |

第 1 轮 PASS 依据：API 15 无 region Surface 截取适用；PixelMap 在 picker 前释放；`copyFile(path, fd)` 签名支持；无新增权限；字幕/OSD 是 XComponent 外节点，不进入截图。

### 2.2 第 2 轮：PASS，无 P0/P1，2 × P2

| 严重度 | 问题 | 判断 |
|---|---|---|
| P2 | 页面短暂隐藏后恢复、picker 等待期间失效；返回后仅检查 disposed | 部分闭合：disposed/pageHidden 不回写；生命周期边界保留残余 |
| P2 | `fs.unlink(DocumentViewPicker URI)` 不符合接口契约 | 未闭合；移除无效清理，空/部分目标文件保留为残余 |

第 2 轮确认：Surface 错误分类、英文 Toast 已闭合；未发现新重入、fd/PixelMap/packer 泄漏、日志隐私或权限问题。

## 3. 残余

- 失败时 picker 目标空文件/部分 PNG 无法通过 `fs.unlink` 清理。
- 生命周期：编码后 picker 前检查一次 isCancelled；页面隐藏后恢复、picker 期间失效未完全覆盖。
- 相册、DRM/secure、HDR、OSD/字幕合成、隐私锁协同未覆盖。
- Surface 方向/黑帧/后台/连续截图/存储错误均未设备验证。
- 最终 HAP 未签名/未安装。

## 4. 结论

P-14 文件保存子范围代码主路径通过静态复核，无 P0/P1；2 项 P2 保留。设备与 D 级未验收，P-14 记 `[~]`。
