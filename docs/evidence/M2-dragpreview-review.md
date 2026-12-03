# P-13 拖动预览独立复核记录

> 复核方：Codex（gpt-6.1-sol，high），只读静态审查；未修改仓库、未运行构建或设备命令。
> 最终结论：**无 P0/P1（第 3 轮）；1 项 P2 已在复核后修复；设备验收 OPEN**。

## 1. 范围

- `features/player/FramePreviewService.ets`：AVImageGenerator 单实例、独立 fd、单请求合并、latest target/token、LRU 12、像素图释放。
- `pages/PlayerPage.ets`：Slider 拖动接入、150ms 防抖、预览卡、HUD、生命周期、日志隐私。
- `features/library/PlaybackHandoff.ets`：本地 path 传递、路由失败日志。

## 2. 轮次

### 2.1 第 1 轮：FAIL，1 × P1 + 3 × P2

| 严重度 | 问题 | 处理 |
|---|---|---|
| P1 | 服务在交付新帧时就更新 `lastDeliveredKey`；页面因 token 过期拒收并继续显示旧帧，连续插入 12 桶后旧帧被驱逐 release | 页面回调改为返回 boolean；服务只在接收后保护最近两帧；驱逐跳过 protected |
| P2 | 首次 open 较慢时最新目标因 token 过期丢失 | open 成功后按当前 `dragPreviewMs` 重新防抖 |
| P2 | 矮横屏 Seek HUD 遮挡预览卡 | 预览显示时即时清 HUD |
| P2 | 页面日志输出 title/pathTail | 移除；`logError` 只留 code |

### 2.2 第 2 轮：FAIL，1 × P1 + 2 × P2

| 严重度 | 问题 | 处理 |
|---|---|---|
| P1 | closePreviewSource 同一调用栈同步释放缓存 PixelMap，ArkUI 旧 Image 可能仍引用 | generator/fd 立即释放；缓存 PixelMap 延迟 1s 释放 |
| P2 | 水平手势 seek 的 HUD 仍在约 900ms 内遮住预览 | scheduleDragPreview 即时 cancelHudHide/清零/hide |
| P2 | 初始打开失败、路由失败仍输出 err.message | 只留 code |

复核期间发现两帧驱逐循环只跳过一张 protected 帧，已改为跳过全部 protected 后驱逐下一条。

### 2.3 第 3 轮：无 P0/P1，1 × P2

| 严重度 | 问题 | 处理 |
|---|---|---|
| P2 | `showToast('已加载字幕：'+picked.name)` 与 `subtitleErrorText()` 的 err.message 经 Toast 日志旁路输出文件名/message | `showToast` 只记录文本长度；`subtitleErrorText` 只返回 code/通用文案；构建通过 |

第 3 轮确认：原 P1（同一调用栈释放）闭合；P2 HUD 闭合；日志点闭合（P2 旁路随后修复）。

## 3. 残余

- 1s 延迟释放覆盖旧 Image 的常见生命周期，但不是节点解绑/销毁级的严格证明。
- 仅本地库文件；网络/rawfile/DRM/secure 无预览。
- 设备渲染、解码兼容性、内存/掉帧、快速拖动 100 次均未验证。
- 最终 unsigned HAP 未安装；没有 E/D 设备证据。

## 4. 结论

P-13 代码实现通过独立静态复核，无 P0/P1；P2 日志旁路已在复核后修复并构建。设备验收因无签名凭据保持 OPEN，P-13 记 `[~]`。
