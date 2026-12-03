# V-07 迷你与全屏切换设备记录

2026-11-26，隔离签名 Debug 候选 `13cfea4e` 在 M0_Phone_Land 通过普通媒体库入口播放 75 秒、320 × 180 的合成样片。候选的 2,072 项构建输入基于 `2848d87b`。PID 3575 的五次切换使用窗口 28、XComponent 1222 和 `lease-1`（`epoch=1`）。同一会话记录一次 Engine A FD 打开、一次准备和一次首帧。 [源码、构建及签包散列](artifacts/v07-mini-full-motion-13cfea4e/verification.json) · [会话回执](artifacts/v07-mini-full-motion-13cfea4e/motion-observations.json)

| 操作 | 介于两端尺寸的 Surface 回调 | 回落耗时 |
| --- | ---: | ---: |
| 全屏缩为迷你 | 8 | 351 ms |
| 暂停后展开 | 8 | 353 ms |
| 再缩为迷你 | 9 | 352 ms |
| 恢复播放后展开 | 8 | 351 ms |
| 最后缩为迷你 | 9 | 351 ms |

中间尺寸的宽、高均严格介于迷你 `346 × 264` 和全屏 `1320 × 2232` 之间。五次终点均记录超时回落。该版本需要等到目标布局才写 `inline motion finish`，本轮没有该记录，原生 `onFinish` 是否曾发出无法由这些日志判断。两次展开在回落附近保持 `1320` 像素宽，高度在 `2031` 与 `2232` 间变化，最终停在 `2232`。 [尺寸样本与时间](artifacts/v07-mini-full-motion-13cfea4e/motion-observations.json) · [回落原始日志](artifacts/v07-mini-full-motion-13cfea4e/motion-fallback.log)

暂停时，两次迷你进度和展开后的 Slider 均为 9,729 ms。恢复后 SDK 记录进度到 11,007 ms。外侧「网络」页可操作，迷你仍在。实际按 Home 再返回同一窗口后，全屏端点的顶部条带裁片与初次全屏、暂停全屏的裁片散列一致。像素证据来自端点裁片，转场中间画面与逐帧连续性待测。 [暂停、恢复及端点裁片散列](artifacts/v07-mini-full-motion-13cfea4e/motion-observations.json)

关闭迷你后，日志依次记录 SDK 释放、控制器释放、FD 关闭和同一 lease 释放。保留数据重装原包 `5d420a67` 后，设备包更新时间为 `1795629261756`，恢复 4 项媒体、7 个列表、仅本地、关闭保留队列与关闭减少动效。自有样片与两处临时路径已核对不存在。M0 于 01:55:10.741 停机，其他会话和转发记录一致。V-07 的切换终点仍在隔离候选中修订，此轮作为对照。主树的 `3b6ae9cd` 对应独立合入的队列来源改动。 [队列来源复验](X04-playlist-lock-transaction-20261125.md#播放队列来源记录) [恢复、停机及原件散列](artifacts/v07-mini-full-motion-13cfea4e/verification.json) · [归档 SHA-256](artifacts/v07-mini-full-motion-13cfea4e/SHA256SUMS.txt)

## V3 弹簧回调复验

签名候选 `90147c4b` 基于已包含队列兼容修复的 `3b6ae9cd`。普通媒体库入口播放同一合成样片，三次切换沿用 PID 3540、窗口 28、XComponent 1222 和同一播放租约。实际只打开一次 FD、准备一次并显示一次首帧。每次切换都有 9 个宽高均处于两端之间的原生尺寸。 [构建与设备原件散列](artifacts/v07-mini-full-motion-90147c4b/verification.json)

| 操作 | SDK 回调到达 | 完成日志 |
| --- | ---: | ---: |
| 首次缩为迷你 | 494 ms | 495 ms |
| 暂停后展开 | 479 ms | 479 ms |
| 再缩为迷你 | 488 ms | 489 ms |

三次原生回调均命中当前目标，记录完成且未触发超时回落。展开完成后 Surface 从 `1320 × 2031` 调整为 `1320 × 2232`。暂停位置三次均为 9,582 ms。实际完成耗时高于缩小 280 ms、展开 320 ms 的监控目标及 350 ms 的门槛。中间数据来自 Surface 尺寸回调，截图覆盖稳定端点。 [回调及像素尺寸](artifacts/v07-mini-full-motion-90147c4b/device-observation.json) · [V-07 监控目标](../research/92-performance.md)

自有样片和临时路径已清理。保数据恢复调试包 `5d420a67` 后，原媒体库为 4 项媒体、7 个列表和仅本地模式。队列保留与减少动效恢复为关。M0 在 02:44:45.959 停机，专用端点已退出，其他会话和转发对账一致。 [恢复与停机回执](artifacts/v07-mini-full-motion-90147c4b/device-observation.json) · [归档 SHA-256](artifacts/v07-mini-full-motion-90147c4b/SHA256SUMS.txt)

## V4 转场时长复验

签名候选 `3d179a25` 从同一普通媒体库入口打开合成样片。PID 3549 的三次切换共用窗口、XComponent 和播放租约。两次收起自然完成于 293、300 ms，暂停后展开在 347 ms 完成。三次均接到系统回调并命中目标尺寸。原生中间尺寸分别为 4、5、4 组。与 350 ms 上限相比，展开余量为 3 ms。缩小 280 ms 和展开 320 ms 的设计目标仍待达到。 [尺寸与回调](artifacts/v07-mini-full-motion-3d179a25/device-observation.json) · [V-07 性能预算](../research/92-performance.md)

三次暂停读数均为 9,719 ms。只打开一次 FD 并显示一次首帧。截图覆盖稳定端点，过渡期间的合成画面待验。测试样片及临时路径已清理，原签包与设置已还原。M0 于 03:19:19.387 停机，其他会话与转发对账一致。 [构建与设备原件散列](artifacts/v07-mini-full-motion-3d179a25/verification.json) · [归档 SHA-256](artifacts/v07-mini-full-motion-3d179a25/SHA256SUMS.txt)

## V5 迷你与全屏复验

签名候选 `53e5bad5` 在 M0 的普通媒体库入口完成三次切换。两次收起为 284、288 ms，分别高于 280 ms 监控目标 4、8 ms。暂停后展开为 300 ms，低于 320 ms 监控目标。三次系统完成回调均命中目标布局，实际完成均在 350 ms 护栏内。两次收起各记录 5、4 个中间 Surface 尺寸，展开记录 3 个。 [尺寸和回调](artifacts/v07-mini-full-motion-53e5bad5/device-observation.json) · [验收范围](../research/94-test-matrix.md#L927)

同一进程、窗口和 XComponent 共用播放 lease，记录一次 FD 打开、一次准备和一次首帧。两次迷你进度与展开后的 Slider 均为 12,176 ms，展开期间维持暂停。中间合成画面、连续黑帧和真机仍待验。 [播放和绑定回执](artifacts/v07-mini-full-motion-53e5bad5/verification.json)

保留数据恢复 `5d420a67` 后，媒体库回到 4 项媒体和 7 个列表，保持仅本地，保留队列和减少动效恢复关闭。自有样片及临时路径已清理。M0 于 03:46:25.437 停机。 [归档 SHA-256](artifacts/v07-mini-full-motion-53e5bad5/SHA256SUMS.txt)
