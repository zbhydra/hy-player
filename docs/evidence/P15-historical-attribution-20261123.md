# 2026-11-16 P-15 历史取证复核

`TC-P15-001` 缺少与续播区分的设备观察，以及同一签名构建的新建书签记录，仍待正式验收。留档包含书签列表、删除确认和删除结果、一次手动跳转及 JSON 导出。06 的 P-15 定义要求维护独立续播位置。P-15 设备留档没有「继续观看」打开记录或书签动作前后的独立进度读数。

## 包与截图

已核对 `docs/evidence/artifacts/p15-SHA256SUMS.txt` 的 7 项。最终签名包 SHA-256 为 `3c67ce5fa468684f1dc5ecd253ff211610902858524dcac558853d7185896f0c`。

`p15-3c67ce5f-signed.hap` 实际为 8,822,833 字节。它包含 `com.hy.player` 1.0.0 / 1000000，目标 API 26。`docs/evidence/artifacts/p15-install.log` 和 `tmp/p15f-install.log` 字节相同，SHA-256 为 `a1c43e8dd6fe00a8723ba700636a3a6b378c276c66e9c9740728170b0bd22f84`，记录 `p15f-signed.hap` 在 API 26 的 M0_Phone_Land 安装成功。日志的宿主创建和修改时间为 18:48:28.278 与 18:48:29.355，晚于以下截图。日志没有设备事件时间或此前同包成功安装记录，留存时间不足以独立确认这些截图的运行版本。历史报告将这些操作归于 p15f。

下表的日期为 2026-11-16，时间为原图的宿主最后修改时间（UTC+08:00）。

| 原图 | 时间 | SHA-256 | 画面 |
|---|---|---|---|
| `tmp/p15-note-list.jpeg`、`tmp/p15f-sheet.jpeg` | 17:14:03.977、18:45:31.371 | `1a484be93c2dcc57dd0e2e1ec3e3be6f18c4c296dab87debb883634de225c549` | 两图与 `p15-bookmarks.jpg` 字节相同，列表有 0:27 与 0:30，后者备注 `note-30s`。最早匹配项晚于 p15c 安装日志 17:07:38.489 |
| `tmp/p15f-delete-confirm.jpeg` | 18:45:51.212 | `08895a193301e03a4b19cf12a111052c168b29fe387d052aab5fe5af88986708` | 与 `p15-delete-confirm.jpg` 字节相同，删除确认显示取消与删除 |
| `tmp/p15f-after-delete.jpeg` | 18:46:36.437 | `bef4798aec8b38b57f7952747940b5280cb439e5ed75d9506ff8aedeca357924` | 「书签已删除」，仅留 0:30 与 `note-30s` |
| `tmp/p15f-jump.jpeg` | 18:48:11.941 | `9eef579e389d42e6c294cd2436645c0be3afdf04ceb39ab8f03ea643a58e7d5b` | 与 `p15-jump.jpg` 字节相同，`chapter_demo` 显示「已跳转到 0:29」，视频时码 29.933 s，已暂停 |

导出 `docs/evidence/artifacts/p15-bookmarks-export.json` 的 SHA-256 为 `34d38821262687f29b73a82c6badef97428b72b5eaf882bbc07049fb1e77e019`。仅有一条 30,000 ms、`note-30s` 的记录，创建时间为 16:56:44.422。历史报告另记载在 p15f 新增 8 秒书签、取消删除、重启重装后保留。原始截图、导出及运行日志没有独立复核这些动作的完整序列。

跳转原图与布局显示 `chapter_demo`。导出条目与历史 `tmp/p12-lib.json` 中同一条目的 `chapter_demo.mp4` 匹配。宿主保存的测试片为 1,893,481 字节、30.000 秒，SHA-256 为 `250d29ef5dcdcdbe541f792b068e9eab0e23eaee652841721d73b41a0f427287`。历史记录缺设备端片源散列。

[原历史记录 §2](../../docs/evidence/M2-bookmarks.md) · [独立复核](../../docs/evidence/M2-bookmarks-review.md) · [校验清单](../../docs/evidence/artifacts/p15-SHA256SUMS.txt) · [用例 §5.6](../../docs/research/94-test-matrix.md) · [P-15 行为](../../docs/research/06-player-ui-gestures.md) · [宿主测试片](../../docs/test-media/chapter_demo.mp4)
