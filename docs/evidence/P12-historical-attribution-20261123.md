# 2026-11-17 P-12 历史截图归属复核

历史截图来自多次安装，无法签收单构建的 TC-P12-001。保存的 `4ea51c5f` 对应 `p12n`。该次安装后的留存截图只有撤销结果。手动标记、跳过后显示撤销按钮，以及重启后再次显示提示分别见较早安装。

TC-P12-001 的预期是「按钮/记忆/撤销正确」。下表使用 2026-11-17 原截图及成功安装日志的宿主文件修改时间，采用 UTC+08:00。按 SHA-256 关联留档截图与原图，再用相邻成功安装的时间区间归属截图。文件时间支持顺序判断。表中的秒数来自截图里的视频时码。

## 截图与安装记录

留档截图目录为 `docs/evidence/screenshots/M2/skip`。原图位于 `tmp/`。

| 留档截图 | SHA-256 | 同字节原图与时间 | 所在安装区间 | 画面与历史记录 |
|---|---|---|---|---|
| `skip-sheet-unset.jpg` | `dab7f39bd9cea07d42a01723e8b2e6ffcd2a09ddda3415fecc38624539f431ae` | `p12-04.jpeg` 09:56:07.799<br>`p12-16.jpeg` 10:07:38.017<br>`p12-34.jpeg` 10:29:20.448 | `p12a`<br>`p12a`<br>`p12b` | 两段均未设置，终点按钮禁用 |
| `skip-intro-marked.jpg` | `539628fc7782fb9f3f455e95b6eb440c12a29ef937f1b9031bc81f1e578bf3f7` | `p12-17.jpeg` 10:09:21.242 | `p12a` | 片头 0:02–0:07，界面确认已保存 |
| `skip-outro-marked.jpg` | `9400cd3b1f9f7ba900281b6f41e598f790b8f0e7a9bbade694b5709c3635664f` | `p12-28.jpeg` 10:18:39.134 | `p12a` | 片尾 0:24–0:27，界面确认已保存，片头保留 |
| `skip-prompt-intro.jpg` | `83af3527e0952f148c122d047bbacbd7938d5aabb6f0b1770ac0885b2a72c438` | `p12-35.jpeg` 10:36:14.598 | `p12c` | 6.733 s 画面出现「跳过片头 0:07」 |
| `skip-disabled-no-prompt.jpg` | `d206d27ba125a9acc147d076fa5e8f56ec9564d22dcf80d2937c44a79968aa3a` | `p12-42.jpeg` 10:43:52.127 | `p12c` | 4.267 s 画面没有跳过提示，关闭动作由历史报告记载 |
| `skip-enabled-toggle.jpg` | `2d56a1882cbffa785ff5f81effed32a2434c1903837074071f02ede9c302aaba` | `p12-43.jpeg` 10:44:55.661 | `p12c` | 开关开启，显示两段已有标记 |
| `skip-restart-prompt.jpg` | `4deab1c1aa1a18853cd9fb04d47fa0e60551c3dfb346438bc0354c7c77a89e26` | `p12-44.jpeg` 10:45:44.387 | `p12c` | 6.400 s 画面再次显示片头提示，强制停止和重启由历史报告记载 |
| `skip-prompt-outro.jpg` | `8ccad6c2db31f35ef4723db029ab8dc74078a835c0a290f126f32b1f827f9a2e` | `p12-46.jpeg` 10:48:04.577 | `p12c` | 26.600 s 画面出现「跳过片尾 0:27」 |
| `skip-after-skip-undo.jpg` | `36b7f34107439e5f9ed7b7be198c536063bd3267e9c08d219857d3ff4bdd6991` | `p12-54.jpeg` 11:26:56.698 | `p12f` | 7.867 s 画面显示「已跳过」「撤销」 |
| `skip-undo-result.jpg` | `086445fb7fa7aaccfb93528dfdaaee3c54145f93ad0bef462e34a40e02da6077` | `p12-66.jpeg` 13:03:19.055 | `p12n` | 5.467 s 画面出现「已撤销跳过」，片头提示恢复 |

## 安装日志与包

| 构建目录 | 成功安装日志 | 时间 | SHA-256 |
|---|---|---|---|
| `p12a` | `tmp/p12-install.log` | 09:53:03.851 | `7cd7d553f4cbe0bed20702671469da1e063793b824ef33bef11578dc45c07855` |
| `p12b` | `tmp/p12b-install.log` | 10:24:20.689 | `537e53278926f096f6f737151dbfcafb2b5303064d55a588949951c688005809` |
| `p12c` | `tmp/p12c-install.log` | 10:35:31.034 | `b6983835b96263a6c62c4478ddde2f0e990eefa990c2ca00c401fb856fa26d38` |
| `p12d` | `tmp/p12d-install.log` | 10:55:19.045 | `d221e57534b9998ad9455221955b6bb7d181dbdaefbb722df945019b6dcc60b6` |
| `p12f` | `tmp/p12f-install.log` | 11:26:11.398 | `1d5fd95ab18460c57f306d7d4046712297c66ccebdec3ba0afe1eb2fd629920f` |
| `p12g` | `tmp/p12g-install.log` | 11:39:56.888 | `175749e1d4308c719627b08921dcfbf9bccae3351083ef14bc901e49a5672af5` |
| `p12n` | `tmp/p12n-install.log` | 13:02:28.942 | `eea9cca60e26ddfbce2ec6ccd7b5380ad81477550a067a88e7e3ebf8390dbec6` |

`docs/evidence/artifacts/p12-install.log` 与 `tmp/p12n-install.log` 字节相同。保存的 `docs/evidence/artifacts/p12-4ea51c5f-signed.hap` 为 9,122,848 字节，SHA-256 为 `4ea51c5f1a06a1822c0a36c9607b80c44a64e7ed5443847f2b02553fbb1d9c04`。包内应用为 `com.hy.player` 1.0.0 / 1000000，目标 API 26。历史设备记录为 API 26 的 M0_Phone_Land 模拟器，原图均为 1320×2232。

现存 66 张 `tmp/p12-*.jpeg` 中，仅 `tmp/p12-66.jpeg` 晚于 `p12n` 成功安装。该次安装内的标记写入、跳过前后配对、5 秒窗口计时和同一条目重启仍缺原始记录。7.867 s 和 5.467 s 是截图时码。历史报告中的 7.333 s 与 4.733 s 缺少同一构建的测量依据。

## 测试片

`tmp/p12-layout.json` 显示 `chapter_demo`。`tmp/p12-lib.json` 记载 `chapter_demo.mp4` 为 30,000 ms 和 1,893,481 字节。宿主保存的 `docs/test-media/chapter_demo.mp4` 同为 1,893,481 字节，SHA-256 为 `250d29ef5dcdcdbe541f792b068e9eab0e23eaee652841721d73b41a0f427287`。ffprobe 报告 30.000000 秒、320×180、15 fps、H.264/AAC。五个 L-19 同源副本与该宿主文件字节相同。历史库记录缺设备端媒体散列。

[原历史报告 §3](../../docs/evidence/M2-skip.md) · [独立代码复核](../../docs/evidence/M2-skip-review.md) · [正式用例 §5.6](../../docs/research/94-test-matrix.md) · [原装机校验清单](../../docs/evidence/artifacts/p12-SHA256SUMS.txt)
