# T-12 自动分级与缩略图预取验证

2026-11-23，API 26 x86_64 手机模拟器安装 SDK 验签后的主包，签名 HAP 为 10,962,218 字节，SHA-256 为 `a0c8b0a979ac50d12ee77f1e1f7e6609f71e0e09f2d3f2de1ffd58d6c1f587c0`。[调试签名 HAP](artifacts/t12-a0c8b0a9-signed.hap)

首次 DevEco 构建在 ArkTS 编译报出 `10605008`（`arkts-no-any-unknown`）。唯一变动的 `AdaptivePerformanceService.ets` 为解码能力对象显式声明 `VideoCapabilitySlot`，按索引读取字段。分级与恢复规则沿用原逻辑。修正文件 SHA-256 为 `9d6abea6dccd02bede8157d1d75e3816db3efa19bc50ea26c774a2365455d4df`。修复后构建耗时 16.609 秒，前后 2,047 项输入清单一致，SHA-256 为 `5b7e96b6767c879bd0c2783f7201e43d895fa5919632ceb84322fd27bd320f43`。

| 模拟器步骤 | 观测 |
| --- | --- |
| 查看性能设置 | 默认中档，显示「减少海报动效和缩略图预取」。 |
| 恢复缩略图预取 | 显示「已恢复缩略图预取，30 分钟后继续自动调整」，同时可手动恢复自动调整。 |
| 恢复自动并复查 | 回到中档与原说明，设置确认仅本地。 |
| 导入与播放 | 通过系统 Picker 导入 6 秒合成 MP4，媒体库显示其缩略图。AVPlayer 使用本地 FD 打开，记录首帧与播放状态。 |

独立与主工程各通过 14 个宿主用例。用例覆盖分档、热状态和内存压力、保留可见项目的缩略图队列策略，以及 5 分钟变化间隔、30 分钟恢复到期和每会话最多 6 次自动变化。模拟器覆盖手动切换与提示。真机热节流与长时稳定性，以及仍待接入的字幕复杂度、扫描和播放缓冲等降级环节，按各自范围验收。[分级设计与验收](../research/92-performance.md)

已移除本轮合成媒体记录和 Download 文件，恢复自动调整和仅本地。归档图只含该合成片的缩略图裁切。[合成缩略图](artifacts/t12-synthetic-thumbnail.png) · [设备与宿主校验摘要](artifacts/t12-device-check.json) · [SHA-256 清单](artifacts/t12-SHA256SUMS.txt)
