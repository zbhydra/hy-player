# P-13 拖动预览与缩略图定位

2026-11-22，最新签名包通过 API 26 模拟器的本地拖动缩略图及松手定位验证。网络来源、连续拖动和性能仍待验收。下列 2026-11-17 记录对应当时的未签名包。[2026-11-22 播放器复验](G20-player-regression-20261122.md)

> 日期：2026-11-17
> 结论：**P-13 E 子范围代码实现完成，独立静态复核 3 轮无 P0/P1（P2 日志旁路已修）；最终 unsigned HAP 未签名、未安装、未设备验证；D 性能未验收。** ROADMAP 记 `[~]`。
> 最终源码：`b3c613d27c9716897c80e79870fec532ae2173af98191327061a3e53314808f3`
> 最终 unsigned HAP：`b601241ddab771c533b4efbfb75d4abb347644ee393450aaf21052e8210b6140`（9,097,841 B）；signed `NONE`（`OHOS_SIGN_KEYSTORE_PWD` 不可用）。
> 持久副本：`docs/evidence/artifacts/p13-b601241d-unsigned.hap`、`p13-SHA256SUMS.txt`。

## 1. 子范围

- 支持：本地库文件播放时，拖动进度条显示目标帧 320×180 缩略图与目标时间；150ms 防抖；快速拖动只交付最新目标；12 张缓存；松手/锁屏/页面隐藏/切源立即隐藏。
- 不支持：网络/HTTP/HLS、rawfile、DRM/secure 源的预览（无本地 path 时显示“预览不可用”/占位）；横滑手势缩略图；真机解码兼容性、内存与掉帧性能。
- 未新增权限。

## 2. 代码

| 文件 | 内容 |
|---|---|
| `features/player/FramePreviewService.ets` | 新增：AVImageGenerator 单实例；`fs.open` 独立只读 fd（不与 AVPlayer 共用句柄）；`fetchFrameByTime`（CLOSEST_SYNC，320×180）；单请求合并；latest target/token；1000ms 桶缓存 LRU 12；页面接收确认后保护最近两帧；关闭时 generator/fd 立即释放、缓存 PixelMap 延迟 1s；错误只记录 code |
| `features/library/PlaybackHandoff.ets` | `OpenedPlaybackItem.path`（默认空串），供预览另开 fd；路由失败日志只留 code |
| `pages/PlayerPage.ets` | 拖动状态/预览卡/150ms 防抖/懒加载；页面回调返回是否接收；切源/itemId 变化/锁屏/隐藏/dispose 清理；预览出现时即时移除 Seek HUD；`showToast` 不记录文本；字幕错误文案不回显 err.message；打开日志去掉 title/path |

## 3. 静态复核

- 第 1 轮：FAIL，1 × P1（缓存可能释放页面仍在展示的 PixelMap）+ 3 × P2（慢 open 丢目标、HUD 遮挡、既有日志 title/path）。
- 第 2 轮：FAIL，1 × P1（关闭源同一调用栈同步释放旧 Image 帧）+ 2 × P2（残留 HUD、message 日志）；复核期间另修正两帧驱逐边界。
- 第 3 轮：**无 P0/P1**；1 × P2（Toast/字幕错误 message 公开日志旁路），已修复并构建。
- 详见 `docs/evidence/M2-dragpreview-review.md`。

## 4. 残余与未验证

- P2：缓存帧采用 1s 延迟释放，覆盖 ArkUI 状态清除后的旧 Image 生命周期，但不是节点解绑/销毁级的严格证明；若后续出现慢渲染设备异常，应改为显式节点生命周期/引用计数。
- 网络/rawfile 无预览；DRM/secure 未接入（项目未实现 DRM）。
- 预览卡位置/裁剪、横竖屏、矮横屏 HUD 关系只做静态审查；设备渲染未验证。
- 未做快速拖动 100 次、4K/长 GOP、内存峰值、掉帧等 D 性能验收。
- 未纳入自动化测试；`AVImageGenerator` 与 AVPlayer 独立 fd 的实际并发行为未设备验证。
- 最终 HAP 未签名、未安装；本文件不声称 E 级设备行为通过。

## 5. 结论

P-13 的代码实现与静态复核完成：本地库文件拖动预览具备防抖、单请求、最新目标、LRU、页面接入确认与关闭延迟释放。由于无签名凭据，最终 unsigned HAP 未安装，E 级设备行为与 D 级性能均未验收，P-13 记 `[~]`。
