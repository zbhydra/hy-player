# W2-F3 字幕：解析 / 双字幕 / ASS 字号 / 编码修复证据

> 任务: W2-F3 字幕收口 + fix 轮（UTF-16 被误判二进制 / 切源清轨）
> 状态: **fix 完成，待 review**（P0 UTF-16LE/BE 已修复并在最终 signed 包实测；offset 视觉、内嵌轨仍 P1）
> 日期: 2026-11-12
> 设备: phone `127.0.0.1:10001`（Mate 80 Pro AVD，**API 24**，1280x2832）用于最终视觉验收；phone `127.0.0.1:5555`（API 26）已安装最终包，但 Telegram benchmark 持续抢占前台（日志中 `SHEET open` 后约 1 秒即 `onPageHide`），未用于视觉验收
> 证据等级: **E（模拟器）**；真机未验收

## 1. 结论

- **BLOCK 修复**：`isProbablyBinary` 不再把 UTF-16 的 NUL 字节当二进制控制字符。UTF-16 BOM（排除 UTF-32 前缀）与无 BOM 的 UTF-16 NUL 分布模式现在先于控制字符比例判断；带 BOM 的 UTF-16LE/BE 可直接加载。手动选择 `utf-16le` / `utf-16be` 时解析器跳过二进制启发式（显式覆盖），真正位图/二进制仍保留 MPEG-PS/VobSub 起始码与控制字符比例拒绝。
- `rawfile/subtitle_utf16le.vtt` 在最终 signed 包上自动识别为 **VTT · 1 条 · UTF-16LE** 并渲染；`rawfile/subtitle_utf16be.srt` 识别为 **SRT · 1 条 · UTF-16BE** 并渲染。
- 手动编码实测：加载 UTF-16LE 后点击手动 `UTF-16LE`，sheet 显示 **编码：UTF-16LE（手动）**，日志重新解析 `encoding=utf-16le cues=1`。
- **切源清轨**：`setFileKey` 在 fileKey 变化时清空主/副轨的值、字节、ref 与编码选择；`restoreSavedTracks` 改为强制替换，并用 key/ref 快照丢弃过期的异步恢复结果。实测从视频切到示例音频后 sheet 显示 **未加载**、双字幕关闭、无上一条字幕残留；重新打开视频后恢复 UTF-16LE 主字幕 + VTT 副字幕（dual on）。
- **回归**：SRT、ASS（绿色/粗体/描边/阴影）、双字幕（主 UTF-16 + 副 VTT）均在最终 signed 包上正常显示。
- P1/partial 不变：offset 仅完成代码路径与 UI 核对，未做本轮视觉采集；测试片源无内嵌字幕轨，`selectTrack` 内嵌轨路径未实测。PGS/VobSub 位图字幕与完整 libass 特效不在范围内。

## 2. 构建 / 签名 / 安装

```bash
cd E:/work/project/hy-player
source scripts/env.sh
hvigorw assembleHap --mode module -p product=default -p buildMode=debug --no-daemon
mkdir -p entry/build/f3fix
cp entry/build/default/outputs/default/entry-default-unsigned.hap \
  entry/build/f3fix/entry-default-unsigned.hap
OHOS_SIGN_KEYSTORE_PWD=<redacted> scripts/sign-debug.sh \
  --unsigned entry/build/f3fix/entry-default-unsigned.hap \
  --out entry/build/f3fix/entry-default-signed.hap \
  --device-id 454D55057494E05838360602A8A1C3A9C4383882D8D6C24E024F800000000000 \
  --device-id 454D55057494E0583836040622BB08FD84DF3B9814A3EEF3C7FF400000000000
hdc -t 127.0.0.1:5555 install -r entry/build/f3fix/entry-default-signed.hap
hdc -t 127.0.0.1:10001 install -r entry/build/f3fix/entry-default-signed.hap
```

| 产物 | SHA-256 |
|---|---|
| `entry/build/f3fix/entry-default-unsigned.hap`（5,692,329 B） | `b9db12aeede79b8cd733eb23ebcac796dc6e75bdd2bdf87b2d4bddfc67721b24` |
| `entry/build/f3fix/entry-default-signed.hap`（5,738,661 B） | `3ffbc3171939676fd76c3eaa3fc51d98e06e1a8aa31c126a208b269c89a05c6c` |

- `entry/build/f3fix-build.log`: `BUILD SUCCESSFUL in 27 s 412 ms`。
- `entry/build/f3fix-sign.log`: `verify-app success`，`Signed HAP: entry/build/f3fix/entry-default-signed.hap`。
- 两台模拟器均返回 `install bundle successfully`。
- 最终视觉采集在 10001（API 24）完成；5555（API 26）安装成功但被 benchmark 占用，未作为视觉证据。**不伪造 5555 视觉结果。**

## 3. BLOCK 修复详情

### 3.1 根因

`SubtitleParserSmiSub.isProbablyBinary` 把 NUL（0x00）计入控制字符，并在前 2048 字节中控制字符占比 >20% 时判为二进制。UTF-16 文本的 ASCII 半区几乎全是 NUL，实测占 39-44%，因此在编码检测/手动编码之前就被拒绝，UTF-16 BOM 路径不可达。

### 3.2 改动

- `entry/src/main/ets/features/subtitles/SubtitleParserSmiSub.ets`
  - 新增 `isUtf16Text(bytes)`：识别 UTF-16LE/BE BOM；明确排除 UTF-32LE `FF FE 00 00` 与 UTF-32BE `00 00 FE FF`；复用 `SubtitleEncodingDetector.guessUtf16WithoutBom` 识别无 BOM 的 NUL 分道模式。
  - `isProbablyBinary` 顺序改为：MPEG-PS/VobSub 起始码 `00 00 01 BA` → UTF-16 识别（返回 false）→ 控制字符比例。真正位图/二进制拒绝保留。
- `entry/src/main/ets/features/subtitles/SubtitleEncoding.ets`
  - `guessUtf16WithoutBom` 改为 public，供二进制守卫复用，避免两处判定逻辑漂移。
- `entry/src/main/ets/features/subtitles/SubtitleParser.ets`
  - `parse` 在手动选择 `utf-16le` / `utf-16be` 时设置 `forcedUtf16`，跳过 `isProbablyBinary` 拒绝；解码后仍走格式识别，非法内容不会变成有效字幕。
- `entry/src/main/ets/features/subtitles/SubtitleController.ets`
  - `setFileKey`：fileKey 变化时先保存旧 key，再清空 `primaryValue/secondaryValue/bytes/ref/encodingChoice`，然后加载新 key 的 prefs，避免上一条字幕残留或阻止新文件记忆。
  - `restoreSavedTracks`：去掉 `!ready()` 条件，改为强制替换；恢复前后校验 `fileKey` 与当前 ref 未变，避免异步读取覆盖用户在切换期间新选的字幕。

### 3.3 最终判定顺序

1. MPEG-PS/VobSub 起始码 → 拒绝。
2. UTF-16 BOM / 无 BOM NUL 模式 → 允许进入解码（UTF-32 BOM 不算 UTF-16）。
3. 控制字符比例 >20% → 拒绝。
4. TextDecoder 解码（UTF-32 由 `SubtitleEncodingDetector` 返回“不支持 UTF-32”警告）→ 格式识别 → 解析。

## 4. UTF-16 与回归实测

| 用例 | 操作 | 结果 | 证据 |
|---|---|---|---|
| UTF-16LE 自动 | 字幕 sheet → 示例 `UTF-16LE` | `VTT · 1 条 · UTF-16LE`，`编码：UTF-16LE（自动）`；画面显示“UTF-16LE 编码字幕：BOM 识别正常，可作为…” | `F3-utf16le-sheet.png` / `F3-utf16le-view.png` |
| UTF-16BE 自动 | 字幕 sheet → 示例 `UTF-16BE` | `SRT · 1 条 · UTF-16BE`，`编码：UTF-16BE（自动）`；画面显示“UTF-16BE 编码字幕：按 BOM 解码。” | `F3-utf16be-sheet.png` / `F3-utf16be-view.png` |
| 手动 UTF-16LE | 加载 UTF-16LE 后点手动 `UTF-16LE` | `编码：UTF-16LE（手动）`，重新解析 1 条；走 `decodeForced` | `F3-manual-encoding.png` |
| SRT 回归 | 示例 `SRT` | `SRT · 2 条 · UTF-8`，首句两行完整 | `F3-srt-regression.png` |
| ASS 回归 | 示例 `ASS` | `ASS · 3 条 · UTF-8 · 已简化 2 处特效`，绿色/粗体/描边/阴影可见 | `F3-ass-regression.png` |
| 双字幕回归 | 主 UTF-16 + 副 VTT，dual on | 副字幕在上、主字幕在下，不重叠 | 所有 view 截图（`F3-utf16le-view.png` 等） |
| 切源清轨 | 视频 → 返回 → 示例音频 | sheet 显示 `未加载`，双字幕关闭，无上一条字幕残留；日志 `FILE key=mmwcdx9lrklx switched=true dual=off` 且无新 key 的 PARSE | `F3-source-switch-clear.png` |
| 切源恢复 | 重新打开视频 | 恢复 `subtitle_utf16le.vtt`（UTF-16LE 手动）+ `subtitle_secondary.vtt`，dual on | `F3-restore-after-switch.png` |

关键日志（最终进程）：

```text
FILE key=mmwcbzfjs1rkf switched=true dual=on offset=0/0
PARSE target=0 file=subtitle_utf16le.vtt format=vtt encoding=utf-16le cues=1 bytes=140 ms=2
PARSE target=1 file=subtitle_secondary.vtt format=vtt encoding=utf-8 cues=2 bytes=327 ms=1
PARSE target=0 file=subtitle_utf16be.srt format=srt encoding=utf-16be cues=1 bytes=114 ms=5
PARSE target=0 file=subtitle_demo.srt format=srt encoding=utf-8 cues=2 bytes=243 ms=9
PARSE target=0 file=subtitle_demo.ass format=ass encoding=utf-8 cues=3 bytes=1171 ms=10
FILE key=mmwcdx9lrklx switched=true dual=off offset=0/0
```

说明：切源清轨与恢复用例在最终 signed 包上完成（音频 key 无 PARSE；重新打开视频 key 后重新 PARSE 两条轨）；5555 因 benchmark 抢前台未做视觉采集。

## 5. ASS 字号归一 / 样式映射（沿用前轮）

实现位置：`entry/src/main/ets/features/subtitles/SubtitleParserAss.ets`。

- `fontScaleOf(fontSize, script)`：`ratio = fontSize / max(1, playResY)`，返回 `ratio / 0.08`，再夹在 `[0.35, 2.8]`；cue 级再夹在 `[0.55, 2.4]`。
- 24/288 = 0.0833 -> 1.04x；48/1080 = 0.0444 -> 0.56x。
- 布局基准：`SubtitleLayout.computeBox` 使用 `viewHeightVp * fontScalePct/100`（默认 3.2%）。
- 样式映射：`PrimaryColour/OutlineColour/BackColour` 的 `&HAABBGGRR` 转 `#AARRGGBB`；`\b/\i/\u`、`\c`、`\alpha`、`\fs`、`\fscx/\fscy`、`\bord`、`\shad`、`\an`、`\pos/\move`、`\r`、`\p` 均解析；复杂特效标记 simplified 并保留文本。

## 6. 截图

| 文件 | 内容 | 采集 |
|---|---|---|
| `screenshots/F3/F3-utf16le-sheet.png` | UTF-16LE 自动识别，VTT 1 条，编码 UTF-16LE（自动） | 2026-11-12 01:32，10001 |
| `screenshots/F3/F3-utf16le-view.png` | UTF-16LE 主字幕 + VTT 副字幕，0:02 暂停 | 2026-11-12 01:32，10001 |
| `screenshots/F3/F3-utf16be-sheet.png` | UTF-16BE 自动识别，SRT 1 条，编码 UTF-16BE（自动） | 2026-11-12 01:25，10001 |
| `screenshots/F3/F3-utf16be-view.png` | UTF-16BE 主字幕 + VTT 副字幕，0:01 暂停（重启后从 prefs 恢复） | 2026-11-12 01:29，10001 |
| `screenshots/F3/F3-manual-encoding.png` | 手动 UTF-16LE，编码 UTF-16LE（手动） | 2026-11-12 01:34，10001 |
| `screenshots/F3/F3-srt-regression.png` | 示例 SRT 主字幕 + VTT 副字幕 | 2026-11-12 01:32，10001 |
| `screenshots/F3/F3-ass-regression.png` | 示例 ASS 绿色/粗体/描边/阴影 + VTT 副字幕 | 2026-11-12 01:33，10001 |
| `screenshots/F3/F3-source-switch-clear.png` | 切到示例音频后主字幕“未加载”，双字幕关闭 | 2026-11-12 01:35，10001 |
| `screenshots/F3/F3-restore-after-switch.png` | 重新打开视频后从 prefs 恢复 UTF-16LE（手动）+ VTT 副字幕 | 2026-11-12 01:25，10001 |

## 7. 改动文件

- `entry/src/main/ets/features/subtitles/SubtitleParserSmiSub.ets`：UTF-16 识别 + 二进制判定顺序。
- `entry/src/main/ets/features/subtitles/SubtitleEncoding.ets`：`guessUtf16WithoutBom` 公开复用。
- `entry/src/main/ets/features/subtitles/SubtitleParser.ets`：手动 UTF-16 跳过二进制拒绝。
- `entry/src/main/ets/features/subtitles/SubtitleController.ets`：切源清轨 + 强制恢复/竞态保护。
- `docs/evidence/F3-subtitles.md`、`docs/evidence/screenshots/F3/F3-*.png`：本文件与 UTF-16/回归证据。
- 构建产物：`entry/build/f3fix/entry-default-unsigned.hap`、`entry/build/f3fix/entry-default-signed.hap`。
- 未改 `Index.ets`、媒体库、设置、`engine/**`、`thirdparty/**`、F6 代码；`PlayerPage.ets` 未改（字幕接入逻辑沿用前轮）。

## 8. 剩余风险 / P1

1. **5555 未做视觉验收**：安装成功，但 `com.telegram.haos` benchmark 持续抢占前台，HyPlayer `SHEET open` 后约 1 秒即 `onPageHide`；最终视觉证据来自 10001 API 24。
2. **无 BOM UTF-16 自动识别仍有限**：依赖 NUL 分道分布；混合/CJK-only 的无 BOM UTF-16 可能仍识别为 legacy 编码。手动选择 UTF-16LE/BE 可覆盖；本轮手动分支在 BOM 文件上实测，未单独构造 NUL 占比极高且非分道模式的无 BOM 样本。
3. **offset 视觉未采集**：代码路径与 UI 已核对，建议下轮暂停 + ±100ms 步进复拍。
4. **内嵌轨未实测**：`sample_video_75s.mp4` / `probe_local.mp4` 无内嵌字幕轨；`selectTrack` 路径与 UI 已接。
5. **位图/二进制拒绝未用真实 .sup/.sub 样本复测**：本轮保留了 MPEG-PS 起始码与控制字符比例判定，但未新增真实 PGS/VobSub 二进制 fixture。
6. **PGS/VobSub 与完整 libass** 仍不在 M1 范围，复杂 ASS 特效只做简化保留。

## 2026-11-23 S-06 独立字幕探针

API 26 手机模拟器的调试探针 v4（`ed3843e8`）确认回环 DASH 的 #2 内嵌 VTT，SDK 记录 16 次带时序的 cue 回调。#3 未获确认，恢复到已确认的 #2。该次视频尺寸仍为 0×0，系统 Picker 选中的外挂 SRT 未取得可见覆盖。

独立 v5 使用系统 Picker 打开本地合成 MP4 并选择 SRT。SDK 回报 640 × 360 和视频首帧。签名 HAP 为 10,844,372 字节，SHA-256 为 `c73c69287d624e78e4e17e9b2031b0e13461f8bf2a28c68e6ce84bd8cda96c6b`。[独立探针签名 HAP](artifacts/s06-v5-c73c6928-probe-signed.hap)

| SDK 进度锚点 | 合成字幕裁切 |
| --- | --- |
| 播放 6,062 ms | 「S06 FILE 3」清晰可见。[播放](artifacts/s06-v5-playing-crop.png) |
| 暂停 6,793 ms | 底栏与字幕重叠。[暂停](artifacts/s06-v5-paused-crop.png) |
| 播放 7,095 ms | 落在合成字幕空档，画面中无该字幕。[空档](artifacts/s06-v5-gap-crop.png) |

v5 独立应用已卸载，临时样本已移除。[去敏探针摘要](artifacts/s06-v4-v5-probe-check.json) · [SHA-256 清单](artifacts/s06-v5-SHA256SUMS.txt)

### v6 本地外挂字幕位置复验

API 26 x86_64 模拟器使用系统 Picker 打开本地合成 MP4 和 SRT，SDK 回报 640 × 360 和首帧。独立 v6 签名 HAP 为 10,848,427 字节，SHA-256 为 `346b98af7a0facf3a1868f5912530444c43a402d52e8dc4678ed2437f951d760`。独立包含 arm64-v8a、x86_64，宿主及基于已准备输入的 SDK Preview 通过。[独立探针签名 HAP](artifacts/s06-v6-346b98af-probe-signed.hap)

| SDK 进度锚点 | 实测 |
| --- | --- |
| 播放 6,032 ms | 「S06 FILE 3」完整可见。[播放裁切](artifacts/s06-v6-playing-crop.png) |
| 暂停 6,616 ms，显示控件 | 字幕完整位于控件上方，控件避让量为 142 vp，字幕框下缘在 602 vp。[暂停裁切](artifacts/s06-v6-paused-crop.png) |
| 暂停 6,616 ms，隐藏控件 | 同一条字幕返回原底部位置，避让量回到 34 vp，框下缘回到 710 vp。[隐藏控件裁切](artifacts/s06-v6-hidden-controls-crop.png) |
| 播放 7,027 ms，进入空档 | 字幕及框隐藏。[空档裁切](artifacts/s06-v6-gap-crop.png) |

已卸载独立探针，删除合成片和字幕。复核主程序的仅本地和跟随系统设置。完成两组探针后，SDK 显示 HDC 目标与端口转发均空，模拟器已停止。上述画面覆盖独立包的本地外挂字幕。[去敏复验摘要](artifacts/s06-v6-device-check.json) · [SHA-256 清单](artifacts/s06-v6-SHA256SUMS.txt)

## 2026-11-23 S-06 主包字幕验证

API 26 x86_64 模拟器经 SDK 验签后保数据安装并启动主包。DevEco 构建耗时 22.508 秒，前后 2,049 项输入清单一致，SHA-256 为 `6892347f56631f4ac9ed6c057d33c81e9ceae958f5e5901a13a7740499ff5e16`。11 项合入文件与独立复审清单逐字节匹配，其清单 SHA-256 为 `52af73b74d6922709679d77700daaa77e6d24f5d8f1568cf84664d71ba4574ec`。签名 HAP 为 11,133,705 字节，SHA-256 为 `a89651330d8a2e53749b46d63afb02515954d14334695ed2d0e21f56b9445111`。[主工程调试签名 HAP](artifacts/s06-main-a8965133-signed.hap)

在仅本地模式，通过系统选择器导入 48 秒合成 MP4，并在播放器选择外挂 SRT。SDK 的本地 FD 播放取得 640 × 360 首帧。暂停时请求定位至 5,858 ms，回报实际位置 5,916 ms。

| 操作 | 设备观测 |
| --- | --- |
| 继续播放 | SDK 进度锚点为 6,444 ms，「S06 FILE 3」可见。 |
| 暂停并显示控件 | 进度为 6,950 ms，字幕完整位于底栏上方。字幕文字纵向范围为 1,735–1,788 px。 |
| 同进度隐藏控件 | 字幕文字回到底部 2,059–2,112 px，相对下移 324 px。 |
| 字幕间隙 | 在 7,820 ms 暂停，截图中无字幕。 |

对照图从左至右为播放、暂停显示控件、同进度隐藏控件，只含合成媒体和对应控件。[三帧对照图](artifacts/s06-main-caption-control-comparison.png)

独立宿主复核通过 5 组，包括 DASH 次轨选择器遇到迟到确认、原生静默轨取消失败后清除外挂文件。共享宿主回归通过队列 72 项、网络 8 项、性能 14 项及 T-08 导出与预览。隔离 Debug 和 Release 均未引入 S-06 专用探针入口，Release 继续排除通用探针页面。

已删除自有媒体和临时文件，核对仅本地与跟随系统设置，HDC 目标和转发为空，模拟器已停止。关闭全部字幕、DASH 画面及内嵌覆盖、第二条 DASH 轨选中、MP4/MKV 内嵌轨、双轨与真机仍待验证。[去敏设备和宿主摘要](artifacts/s06-main-device-check.json) · [SHA-256 清单](artifacts/s06-main-SHA256SUMS.txt)

### 本地 MP4 与 MKV 字幕取样

2026-11-23，在同一 API 26 模拟器保留的 `a47dd483` 主包上打开本地合成 MP4 与 MKV。两段 FD 播放均报告 640 × 360 和首帧。独立 ffprobe 确认 MP4 有两条 mov_text，MKV 有两条 SubRip。[主包与构建记录](M2-integrated-audit-20261122.md#2026-11-23-x-02-设置同意与冷启)

| 样本 | 设备观测 |
| --- | --- |
| MP4 | SDK 暴露视频和音频两轨，内嵌字幕列表为 0。选外挂 SRT 后在 SDK 5,777 ms 锚点采样，片内 5.792 秒、第 139 帧显示「S06 FILE 3」。[合成画面](artifacts/s06-local-a47dd483-mp4-srt.png) |
| MKV | 面板显示 #2 eng、#3 zho。选择 #3 后在同一播放源请求定位到 8,094 ms，随后片内 9.375 秒、第 225 帧显示「S06 中文 4」。#2 有选中状态，采样窗口未取得英文字幕。执行清除后，#2 仍显示选中。[合成画面](artifacts/s06-local-a47dd483-mkv-zho.png) |

本轮清理了两段测试媒体及临时文件，HDC 目标、转发为空，模拟器已停止。该普通包的 MP4 内嵌覆盖、MKV 英文可见字幕、关闭全部、无轨对照和 DASH 画面待复验。真机能力继续按 D 验收。[去敏记录](artifacts/x02-l15-p11-s06-a47dd483-device-check.json) · [SHA-256 清单](artifacts/x02-l15-a47dd483-SHA256SUMS.txt)

### S-06 MKV 诊断包选轨与关闭

2026-11-23，在 API 26 x86_64 手机模拟器上临时安装同 bundle 的 Debug 诊断包 `72657027`。诊断包基于 `7806e4aa` 的 2,051 项冻结输入，仅加入三项字幕诊断文件变更。实测采用 1,912,374 字节合成 MKV，核对媒体 SHA-256。两次选轨和关闭均在同一播放进程完成，日志中没有定位指令。[来源与设备核对](artifacts/s06-mkv-72657027-diagnostic-check.json)

| 操作 | 诊断包观测 |
| --- | --- |
| 选择 #2 eng | SDK 确认选轨。合成片标记 6.333 秒、第 152 帧显示「S06 EN 3」。 |
| 选择 #3 zho | SDK 确认选轨。9.833 秒、第 236 帧显示「S06 中文 4」。 |
| 暂停后关闭字幕 | 第 236 帧的视频区域一致，字幕画面短暂消失。SDK 明确拒绝取消选轨，记录 `code=-1` 和 `result=1`，随后确认恢复 #3。 |

稳定关闭、普通签名包的英文轨复验、MP4 内嵌、双轨、空轨及 DASH 画面仍待验证。已保数据装回 SDK 验签的 `7806e4aa` 并启动，移除自有 MKV、库记录及临时文件。停止本轮模拟器后 HDC 目标与转发为空。[字幕和同帧对照](artifacts/s06-mkv-72657027-cue-crop.png) · [SHA-256 清单](artifacts/s06-mkv-72657027-SHA256SUMS.txt)

### S-06 MKV 关闭后重选 v1

2026-11-23，API 26 x86_64 模拟器在普通签名主包 `d092e757` 打开合成 MKV。SDK 构建耗时 18.117 秒，前后 2,051 项输入一致，SHA-256 为 `bf08b0c74cf556f0f3eb78aabb7fd3c99b926ffe8793d9e369b1d0946837b991`。本轮沿用同一媒体自然播放，日志中没有定位指令。[包、输入与设备核对](artifacts/s06-mkv-off-v1-d092e757-device-check.json)

| 操作 | 普通包 v1 观测 |
| --- | --- |
| 选择 #3 中文轨 | 片内 6.250 秒、第 150 帧显示「S06 中文 3」。 |
| 暂停并关闭字幕 | 同一第 150 帧的视频像素一致，字幕消失。播放器显示「内嵌字幕已在播放器中隐藏。系统未确认关闭该轨。」 |
| 保持关闭，继续播放 | 字幕应出现的区间内，第 221 帧 9.208 秒及第 232 帧 9.667 秒均未见字幕。 |
| 明确重选 #3 | 面板再次勾选该轨。后续预期字幕窗口在 12.250 秒和 15.083 秒取样均无字幕，面板提示尚未收到该轨文本。 |

这些取样确认了播放器内隐藏。SDK 关闭与同轨重选恢复仍待复验。此前诊断包拒绝原生取消选轨并恢复 #3 的记录保留。已清理本轮 MKV 和库记录，保留主包并停止测试模拟器，HDC 目标和转发为空。[画面取样](artifacts/s06-mkv-off-v1-d092e757-cue-crop.png) · [SHA-256 清单](artifacts/s06-mkv-off-v1-d092e757-SHA256SUMS.txt) · [SDK 取消选轨记录](#s-06-mkv-诊断包选轨与关闭)

### S-06 MKV 隐藏后重选 v2

2026-11-23，API 26 x86_64 模拟器在 SDK 验签的普通主包 `11b70998` 上复验同一合成 MKV。前后 2,051 项输入的 SHA-256 为 `34f341fabff8987db40a88f67d0c28942d48b47c3635c53450e25dd506aeac95`。本轮同一播放进程仅打开一次 FD，采样全程没有定位指令。[构建、素材与设备核对](artifacts/s06-mkv-off-v2-11b70998-device-check.json)

| 操作 | 普通包 v2 观测 |
| --- | --- |
| 播放 #3 中文轨 | 片内 6.292 秒、第 151 帧显示「S06 中文 3」。 |
| 选择「隐藏内嵌字幕」 | 同一第 151 帧的视频区域像素一致，字幕消失。播放器提示「内嵌字幕已在播放器中隐藏。」 |
| 隐藏后继续播放 | 下一有效字幕窗口在播放的第 218 帧 9.083 秒及暂停的第 229 帧 9.542 秒取样，均无字幕。 |
| 明确重选 #3 | 在自然播放的下一字幕窗口，第 294 帧 12.250 秒显示「S06 中文 5」。 |

本轮确认播放器内隐藏以及重选同轨后的文字恢复。原生取消选轨的行为见诊断包记录。普通包英文轨、MP4 内嵌、HLS/DASH 及真机仍待验。已移除合成 MKV 与库记录，保留普通主包并停止本轮模拟器。[字幕帧对照](artifacts/s06-mkv-off-v2-11b70998-cue-crop.png) · [SHA-256 清单](artifacts/s06-mkv-off-v2-11b70998-SHA256SUMS.txt) · [此前 v1 结果](#s-06-mkv-关闭后重选-v1)

## 2026-11-23 S-14 libass 独立探针

使用 OpenHarmony SDK 26.0.0.105 为 arm64-v8a 与 x86_64 各构建四个共享库和一个独立渲染探针。锁定 libass 0.17.5、FreeType 2.13.3、HarfBuzz 10.4.0、FriBidi 1.0.18 及 DejaVu Sans 2.37 测试字体，采集上游许可证和附带声明。重新核对原始 57 条散列及全部 10 个 ELF 的机器类型、依赖和 16 KiB LOAD 对齐。构建关闭 fontconfig，Windows x64 宿主通过同一合成字幕的渲染检查并使用随探针提供的字体。[上游来源锁定清单](artifacts/s14-libass-source-lock.json) · [构建和设备核对](artifacts/s14-libass-runtime-check.json)

原始探针在 API 26 x86_64 的 M0_Phone_Land 模拟器核对 7 个文件散列后，以 127 退出。加载器在进入渲染前报告 `RELRO protection failed: Out of memory`。该轮未采集页大小。ELF 对照显示原探针与未填充对照在 4 KiB 页布局中均缺两个 RELRO 页。复审后的构建只替换 PIE 探针，以文件后备的 LOAD 覆盖待保护范围，保留立即绑定、不可执行栈、16 KiB LOAD 对齐和 `$ORIGIN/../lib`。每个 ABI 的四个共享库、字体和字体许可证共六项散列与原版逐字节核对相同，恢复清单通过 51 项核对。

同名 API 26 模拟器复验的内核页为 4,096 字节。再次核对 7 个文件，使用普通环境通过 `$ORIGIN` 装载，退出码为 0，结果为 `PASS`，字体提供者为 `ASS_FONTPROVIDER_NONE`。缺少测试字体的对照在渲染前以 1 退出。单一探针变更、ELF 对照和复验结果指向原布局的 RELRO 映射缺口。

| 合成字幕取样 | 像素覆盖 | RGBA CRC-32 | 首个覆盖行 |
| --- | ---: | --- | ---: |
| 0 ms | 0 | `3e2eb3c2` | 无 |
| 600 ms | 1,578 | `7f786563` | 57 |
| 1,150 ms | 1,573 | `7c1e6246` | 82 |
| 再次取样 600 ms | 1,578 | `7f786563` | 57 |
| 1,950 ms | 0 | `3e2eb3c2` | 无 |

两次模拟器运行均清理了专用目录内的 7 个测试文件，核实主应用仍安装。各次停止 M0_Phone_Land 后，HDC 目标及转发为空。[构建和设备核对](artifacts/s14-libass-runtime-check.json) · [SHA-256 清单](artifacts/s14-libass-SHA256SUMS.txt) · [后续公开符号复验](#s-14-公开符号复验)

### S-14 公开符号复验

2026-11-23，在 RELRO 复验通过的独立探针上，仅替换双 ABI 的 `libass.so.9`。51 项构建清单复算一致。两个 ABI 都只导出 libass 0.17.5 上游清单的 50 个函数，将其余 177 个定义设为局部符号，包括 `ass_msg`。独立 C 调用方在两种 ABI 上均成功链接全部 50 个函数。公开函数类型、绑定、可见性和字节大小与原版一致。[导出表和构建散列](artifacts/s14-libass-exports-check.json)

两种 ABI 保留 SONAME、共享依赖、16 KiB LOAD 对齐、RELRO、立即绑定和不可执行栈。库使用 `$ORIGIN`，探针仍使用 `$ORIGIN/../lib`。两份探针可执行文件和其余五项负载的散列均与 RELRO 复验相同。x86_64 设备包使用 `5b83427e` 开头的 libass 与 `ed8038bf` 开头的探针。

API 26 x86_64 模拟器核对 7 个测试文件，普通环境装载并以 0 退出，返回 `PASS`。五个取样的覆盖行、像素数量及 CRC 与上表一致，缺字体对照仍在渲染前以 1 退出。本轮已清理专用测试目录，确认主应用仍安装，停止 M0_Phone_Land 后 HDC 目标和转发为空。[设备核对](artifacts/s14-libass-exports-check.json) · [SHA-256 清单](artifacts/s14-libass-SHA256SUMS.txt)

独立探针的符号可见性复验完成。生产 HAP 的 NAPI 与字幕渲染接入、物理 arm64 及字幕性能 D 待验。发行和再分发合规材料仍在 G-T2 门禁内。[G-T2 供应链门禁](../GATES.md#2-证据-p1对应里程碑前关闭)

### S-14 应用 Worker 与 PixelMap 复验

2026-11-23，两份独立调试包在 API 26 x86_64 模拟器使用相同的合成 ASS 与 DejaVu Sans，均未声明权限。v1 在 600 ms 的旧缓冲构造路径读到 108 × 42 的 RGBA_8888 PREMUL 位图，步幅 432 字节，长度 18,144 字节。比对失败，自检停在 1/8。原日志保留错误与关闭记录，该轮缺像素字节和实测 CRC。[v1 失败日志](artifacts/s14-app-pixelmap-9edea2a3/v1-readback-failure.log) · [包与样本核对](artifacts/s14-app-pixelmap-9edea2a3/device-check.json)

v2 签名包 `9edea2a3` 的 UI 线程 4580 与原生 Worker 线程 4793 在同一进程中运行。设备对照发现，缓冲构造把已预乘的 `90,48,22,128` 再转换为 `45,24,11,128`。原始写入保持三个测试像素的字节。600 ms 的原生和 SDK 读回 CRC 均为 `7f786563`，字节差异为 0。1,150 ms 的读回 CRC 为 `7c1e6246`，600 ms 改为 640 × 360 渲染尺寸后的读回 CRC 为 `2596ba65`。[设备像素与线程日志](artifacts/s14-app-pixelmap-9edea2a3/v2-suite.log)

自检通过 8/8，覆盖替换时关闭原会话、丢弃两次迟到的 1,150 ms 结果、关闭与重开。实际画布切换到 1,150 ms 后显示新位置，返回 600 ms 的裁切与首次一致。空档和实际点击 Stop 后均清空画布，手动 Stop 另有 Worker 关闭回执。[画布控制日志](artifacts/s14-app-pixelmap-9edea2a3/v2-manual-controls.log) · [实际 Stop 日志](artifacts/s14-app-pixelmap-9edea2a3/v2-manual-stop.log) · [布局、裁切及散列核对](artifacts/s14-app-pixelmap-9edea2a3/device-check.json)

| 应用画布取样 | 裁切 |
| --- | --- |
| 600 ms，返回后相同 | [600 ms 画布](artifacts/s14-app-pixelmap-9edea2a3/canvas-600.png) |
| 1,150 ms | [移动后的画布](artifacts/s14-app-pixelmap-9edea2a3/canvas-1150.png) |
| 600 ms，改用 640 × 360 渲染尺寸 | [调整尺寸后的画布](artifacts/s14-app-pixelmap-9edea2a3/canvas-resized.png) |
| 1,950 ms 空档及手动 Stop | [相同的空白画布](artifacts/s14-app-pixelmap-9edea2a3/canvas-clear.png) |

独立探针和自有输出已清理。主应用的只读包信息与此前保留安装的 `b28ab668` 一致。该轮模拟器已停止，HDC 目标与转发均为空。生产播放器接入、物理设备 D 与发行仍待验证，G-T2 的供应链核对另行进行，门禁保持 OPEN。[清理核对](artifacts/s14-app-pixelmap-9edea2a3/device-check.json) · [SHA-256 清单](artifacts/s14-app-pixelmap-9edea2a3/SHA256SUMS.txt)

### S-14 应用探针 FreeType 回移复验

2026-11-24，S-14 v3 保留 FreeType 2.13.3，回移 CVE-2026-23865 与 CVE-2026-95512 的上游修复，共三个固定提交，源码变更限于两个文件。arm64-v8a 与 x86_64 的构建及链接检查通过，两份 FreeType ELF 各保留 221 个动态导出。51 个探针构建输入中只有两种 ABI 的 FreeType 文件有变更。与 v2 对照，两个 bridge 的程序头一致，差异记录为调试信息、build ID 与 arm64-v8a 的关联符号表。[FreeType 源码锁](artifacts/s14-app-pixelmap-98be25b0/freetype/source-lock.json) · [构建及双 ABI 核对](artifacts/s14-app-pixelmap-98be25b0/build-and-canvas-check.json) · [23865 公告](https://security-tracker.debian.org/tracker/CVE-2026-23865) · [95512 公告](https://security-tracker.debian.org/tracker/CVE-2026-95512)

独立调试包 `98be25b0` 通过 SDK 验签，在 M0_Phone_Land API 26 x86_64 完成新装。签包中的 x86_64 FreeType 散列、设备 ABI 和同进程的 NAPI 日志支持本次运行归属。设备侧库文件散列未取得，arm64 范围为包内字节和主机 ELF 检查。[签名回执](artifacts/s14-app-pixelmap-98be25b0/signed-package.json) · [安装回执](artifacts/s14-app-pixelmap-98be25b0/device/probe-install.log) · [设备摘要](artifacts/s14-app-pixelmap-98be25b0/device/device-evidence.json)

进程和 UI 线程均为 3407，原生 Worker 线程为 3600。自检通过 8/8，600 ms 的原生和 SDK 读回 CRC 均为 `7f786563`，字节差异为 0。实际点击 Stop 后，Worker 的 id 21 回执确认关闭。六次合成画布裁切与 v2 的四份归档 PNG 逐字节一致，复用对应裁图。新的实际点击、同进程日志和画布 SHA-256 保留在本轮归档。[自检日志](artifacts/s14-app-pixelmap-98be25b0/device/entry-first-run-hilog.log) · [按钮和画布观测](artifacts/s14-app-pixelmap-98be25b0/device/ui/observations.json) · [Stop 回执](artifacts/s14-app-pixelmap-98be25b0/device/manual-stop-hilog.log) · [画布对应表](artifacts/s14-app-pixelmap-98be25b0/build-and-canvas-check.json)

原构建归档 78 项、设备归档 38 项与 FreeType 补丁归档 29 项均复算通过。独立复核通过。探针和自有文件已清理，原主包 `f303a4c9` 的只读元数据前后一致。模拟器正式停止，HDC 目标与转发均为空。主机清除三个可重建缓存目录，共 27,397,412 字节。生产播放器接入、实体设备 D、libass 的其余公告处置和发行合规仍待验，G-T2 保持 OPEN。[本节归档 SHA-256](artifacts/s14-app-pixelmap-98be25b0/SHA256SUMS.txt) · [停机回执](artifacts/s14-app-pixelmap-98be25b0/device/stop-and-hdc.json) · [主机清理回执](artifacts/s14-app-pixelmap-98be25b0/device/cache-cleanup.json)

## 2026-11-23 G-T3 位图字幕主机探针

独立探针使用固定的 FFmpeg 9.0.2 源码，在 Windows 主机完成 PGS 和 VobSub 两种解码检查。`playback_audit` 独立再生三份 CC0-1.0 自制几何图案样本，逐字节核对后复验两种解码。两次主机日志一致。S1 构建校验关联 arm64-v8a 和 x86_64 两组库、配置及许可材料。[主机日志](artifacts/gt3-bitmap-20261123/host-run.log) · [S1 构建](S1-native-build.md) · [依赖核对](artifacts/gt3-bitmap-20261123/vendor-check.json)

| 样本 | 主机结果 |
| --- | --- |
| PGS `tiles.sup`（578 字节） | `sup` 与 `pgssub` 读取 14 包。1,000 和 3,250 ms 各出现一个位图，2,500 和 4,750 ms 各有一次零矩形清除事件。 |
| VobSub `tiles.idx` 与 `tiles.sub`（317 与 4,096 字节） | `vobsub` 与 `dvdsub` 读取 2 包。1,000 和 3,250 ms 各出一个位图，DVD 控制序列的显示长度均为 1,501 ms。 |

四个位图各为 24 × 8 像素。主机核对实际矩形位置、每个像素的透明度及四个独立像素指纹。OpenHarmony API 20 两种 ABI 均完成探针链接及 16 KiB 对齐核对。本轮记录主机解码和链接。后续设备运行及门禁结论见复验。[包与事件核对](artifacts/gt3-bitmap-20261123/host-check.json) · [门禁台账](../GATES.md)

在工作区根目录运行样本生成器可逐字节重建合成数据。

```powershell
python -X utf8 -B docs/evidence/artifacts/gt3-bitmap-20261123/make_fixtures.py
```

归档保留原始样本许可和各文件 SHA-256。[生成器](artifacts/gt3-bitmap-20261123/make_fixtures.py) · [样本 CC0 许可](artifacts/gt3-bitmap-20261123/fixtures/LICENSE.txt) · [SHA-256 清单](artifacts/gt3-bitmap-20261123/SHA256SUMS.txt)

### G-T3 位图字幕设备复验与关闭

2026-11-23，M0_Phone_Land API 26 x86_64 模拟器以同一组 FFmpeg 库与三份 CC0 样本执行两轮探针。v1 的 8 个文件散列一致，探针在进入解码前因 RELRO 保护错误退出 `127`，标准输出为空。该轮结束后清理了测试目录并停止模拟器。[v1 装载错误](artifacts/gt3-bitmap-20261123/device-v1-loader.stderr.log)

v2 保留解码源码、四个 FFmpeg 库和三份样本，仅对双 ABI 探针 ELF 补齐文件后备的 RELRO 区间。无填充对照与 v1 二进制一致。两种 ABI 均保留 PIE、立即绑定、不可执行栈、写入与执行分离、16 KiB LOAD 对齐及原有依赖。模拟器页大小查询未取得有效值。[构建与设备核对](artifacts/gt3-bitmap-20261123/device-v2-check.json)

v2 x86_64 探针 `61d633d3bbeb50586a202eedaefee2a2a5e1c2aa9db873e886413353a3403bee` 的 8 个设备文件散列一致。HDC 和探针均以 `0` 退出，标准错误为空。设备完整重现 2/2 用例和上表的 6 个事件，1,607 字节标准输出与主机日志逐字节一致。设备清单 22 项复算通过，SHA-256 为 `3b990f671bf13f21aeb2888778915ea6152ab66c5eb973cdd558dac1e0c5d923`。测试目录已清理，主应用保留，停止该轮模拟器后 HDC 目标与转发为空。[设备 stdout](artifacts/gt3-bitmap-20261123/device-v2.stdout.log) · [归档 SHA-256 清单](artifacts/gt3-bitmap-20261123/SHA256SUMS.txt)

`playback_audit` 核对静态构建与样本。`integrated_audit` 核对设备结果和原门禁条件。G-T3 已关闭外挂样本的 `sup/vobsub` 与 `pgssub/dvdsub` 回归和许可溯源。样本为 CC0-1.0，探针使用源包 SHA-256 为 `8c3850283eb25fa026482078a04051e0be17347b09ef81a0849bec15a96e002e` 的 FFmpeg 9.0.2，原构建材料记录 LGPL-2.1-or-later。[样本许可](artifacts/gt3-bitmap-20261123/fixtures/LICENSE.txt) · [FFmpeg 溯源](artifacts/gt3-bitmap-20261123/vendor-check.json) · [关闭记录](../GATES.md#3-关闭记录)

K-37 的 MKV 内嵌与坏文件、物理 arm64 及性能 D 待验。S-12 普通播放器的结果见后续外挂 PGS 画面复验。发行 LGPL 重链接走 G-E4，Phase R 人类签字待完成。[K-37 验收范围](../research/12-build-native.md) · [发行门禁](../GATES.md)

## 2026-11-23 S-12 位图字幕主包构建

S-12 v2 的 15 个已复审文件与 S-13 的单一解析器文件进入主工程。S-12 候选的 31 项归档散列一致，合并后依赖安装、Debug 和 Release 构建前后均为同一份 2,060 项输入清单，SHA-256 为 `170e711cfcb27f5a16d4602b85d427a2b3be1f18ed620b7b25474f47ff6c47de`。DevEco 清理后成功构建未签名 Debug `b585b05d` 和 Release `1c6dc257`。[构建与取样核对](artifacts/s12-s13-c6a320c4-integration-check.json)

两种 HAP 的 `libsubtitlepgs.so` 在 arm64-v8a 与 x86_64 上均有文件后备的 RELRO，保留立即绑定、不可执行栈、写入与执行分离和 16 KiB LOAD 对齐。两种构建各自包含 FFmpeg 的 8 个固定库文件，包含两种 ABI 的 `libswresample.so.7`。Debug SDK 验签后，12 个 native、2 个 ETS 和 18 个 resources 条目字节一致，签名新增 `.pages.info`。

宿主原生探针通过 PGS 时间轴、清除、定位与 FD 生命周期，五个显示用例通过。独立复跑证实 SDK 产出的页面修复了两个场景。关闭次字幕后仍保留 PGS 主轨，窗口变化后更新现有位图的位置及尺寸。

API 26 x86_64 模拟器保数据安装签名包 `c6a320c4` 并显示主界面。测试媒体已传入设备，在系统 FILE 选择器的 Download 根目录和测试子目录取样时均未见待选媒体。播放器内的 PGS 叠加尚未取得画面。清理六份测试文件及临时界面文件后媒体库仍为 4 项，设置已核对，主包保留，模拟器已停止。真机、发行及播放器叠加仍待验。[构建与取样核对](artifacts/s12-s13-c6a320c4-integration-check.json) · [SHA-256 清单](artifacts/s12-s13-c6a320c4-SHA256SUMS.txt)

### S-12 主包外挂 PGS 画面复验

API 26 x86_64 模拟器保留普通签名包 `c6a320c4`。独立签名取样工具 `16046891` 通过系统保存选择器导出两段合成视频和两份字幕，再由系统文件管理器移到授权目录。四份文件的设备读回字节数和 SHA-256 与打包样本一致。普通播放器随后通过系统选择器导入视频并选择外挂 SUP 或 TTML。此前同包在系统选择器未取得样本的记录见上节。[主包、取样工具与文件核对](artifacts/s12-s13-p12-c6a320c4/device-check.json)

同一段 6 秒、1280 × 720 的本地 FD 视频暂停后完成三次定位。SDK 实际位置 1,450 ms 显示第一个 PGS 位图，2,842 ms 的空档无位图，3,666 ms 显示第二个位图。下图从左到右为这三处原像素裁切。对照同一空档区域，两处位图分别改变 92 个像素，其包围框各为 25 × 8 像素。[画面和定位散列](artifacts/s12-s13-p12-c6a320c4/device-check.json)

![同一区域的 PGS 画面，先在左侧显示位图，空档无位图，再在右侧显示位图](artifacts/s12-s13-p12-c6a320c4/s12-pgs-samples.png)

复验后清除四份测试文件、测试目录、库条目和测试标记，恢复仅本地与原跳过设置，媒体库恢复为 4 项。取样工具已卸载，普通主包保留。正式停机回执显示 M0_Phone_Land 已停止，HDC 目标与转发均为空。物理设备与性能仍待验。普通播放器的 VobSub 结果见后续配对复验。[清理核对](artifacts/s12-s13-p12-c6a320c4/device-check.json) · [SHA-256 清单](artifacts/s12-s13-p12-c6a320c4/SHA256SUMS.txt)

### S-12 主包外挂 VobSub 配对复验

API 26 x86_64 模拟器保数据安装普通签名包 `4ccd5732`，Debug 与 Release 构建前后均对应 2,062 项输入。签名前后的 36 项归档内容逐字节一致，其中包括 12 项原生库、2 项 ETS 和 18 项资源。签名包新增 `.pages.info`。独立的零权限签名工具 `4ce139c0` 通过系统保存入口导出四份自制样本，按设备读回核对字节数与散列。普通播放器以本地 FD 打开 6 秒、1280 × 720 的视频。[构建、装机与取样核对](artifacts/s12-vobsub-4ccd5732/device-check.json)

先选择纯文本 MicroDVD `.sub`。在 1,500 ms 暂停时显示「MICRODVD CONTROL」。随后授权 VobSub 的 IDX，并取消第二次文件选择。返回后仍选中同一 MicroDVD 轨，原暂停位置仍显示该文本。[取消前后裁切](artifacts/s12-vobsub-4ccd5732/microdvd-cancel.png)

分别在系统选择器授权同名的 IDX 与 SUB 后，同一进程暂停取样。SDK 实际位置 1,450、2,842、3,666 和回退后的 1,500 ms 依次显示第一位图、空档、第二位图和第一位图。两处位图包围框的左上角坐标分别为（88, 1302）和（176, 1333）。同一区域与空档相比依次有 292、0、302、292 个像素发生变化。关闭外挂字幕后该区域与空档逐像素相同。下图从左到右为四次取样及关闭后画面。[位置与像素核对](artifacts/s12-vobsub-4ccd5732/device-check.json)

![VobSub 从左到右显示第一位图、空档、第二位图、回退后第一位图和关闭后画面](artifacts/s12-vobsub-4ccd5732/vobsub-samples.png)

独立宿主检查验证了解码器成功打开配对后移除缓存副本的行为，已打开的描述符仍可读取两条字幕。设备复验后清理四份样本、测试目录与库条目，卸载取样工具。清理后媒体库恢复为原先 4 项，应用处于仅本地，主包保留。停机回执显示 M0_Phone_Land 已停止，HDC 目标与转发均为空。缓存规模、定量性能、内嵌位图、真机和发行仍待验，`TC-S12-001` 待完整记录。[证据 SHA-256 清单](artifacts/s12-vobsub-4ccd5732/SHA256SUMS.txt)

### S-12 主包外挂位图半透明复验

2026-11-23 的合并清单共 2,062 项。仅 `SubtitlePgs.ets` 有变更，构建前后清单 SHA-256 均为 `b220bb80724883ee9084747702d953318b533b6b12dfb8d81d93dce4fceb49e4`。DevEco 完成干净 Debug 和 Release 构建。普通 Debug `f303a4c9309a998ecc4e5e6806e8dcbf5044e36160c8b3b81ebd70e7f8b38ea5` 通过 SDK 验签，Release `2e3b9c66` 为未签名包。保留 `b28ab668` 调试包供回退。[构建摘要](artifacts/s12-pixelmap-f303a4c9/build-evidence.json) · [验签回执](artifacts/s12-pixelmap-f303a4c9/sign-result.log)

M0_Phone_Land API 26 x86_64 保数据安装该签名包。主机验签、安装回执和设备包元数据关联本次运行。设备侧装机归档的散列未测得。普通播放器以本地 FD 打开同一段 6 秒、1280 × 720 的合成 MP4 并显示首帧。以下位置为同一播放器进程暂停时的 SDK 实际值。PGS 先取 1,500 ms，随后重选 PGS 再取空档、第二处和回跳。VobSub 首图沿用 PGS 首次暂停的实际 1,500 ms，切换轨道后到首次取图没有新定位。[环境和装机摘要](artifacts/s12-pixelmap-f303a4c9/device-evidence.json) · [播放日志](artifacts/s12-pixelmap-f303a4c9/pgs/s12-local-player.log)

| 字幕 | 第一处、空档、第二处、回跳（ms） | 半透明 RGB | 第一处、第二处、回跳的 3 × 3 同色中心数 |
| --- | --- | --- | --- |
| PGS | 1,500 → 2,842 → 3,666 → 1,500 | (59, 97, 133) | 16、24、16 |
| VobSub | 1,500 → 2,842 → 3,666 → 1,450 | (38, 106, 141) | 54、78、54 |

两个取样区均匹配预期不透明色，旧的二次预乘色精确匹配为 0。空档和关闭后均为背景 RGB (18, 37, 48)，回跳与各自首图逐像素相同。尝试替换 VobSub 时，从系统选择器取消第二个 SUB 文件，原轨保留，1,450 ms 的取样区与取消前逐像素相同。归档保留 11 张原像素裁切，8 个完整画面的 SHA-256，及各次 `seekDone` 原文。[PGS 首图](artifacts/s12-pixelmap-f303a4c9/pgs/pgs-first-crop.png) · [VobSub 首图](artifacts/s12-pixelmap-f303a4c9/vob/vob-first-before-new-seek-crop.png) · [像素及定位](artifacts/s12-pixelmap-f303a4c9/pixel-evidence.json) · [截取与取消回执](artifacts/s12-pixelmap-f303a4c9/capture-check.json)

`playback_audit` 独立复核通过。构建清单 19 项和设备清单 132 项复算通过。下列命令使用 Pillow，从归档复算 SHA-256、像素匹配数和逐像素比较。[归档 SHA-256 清单](artifacts/s12-pixelmap-f303a4c9/SHA256SUMS.txt)

```powershell
python -X utf8 -B docs/evidence/artifacts/s12-pixelmap-f303a4c9/verify_crops.py
```

复验后清理自有样本、库条目、目录和取样工具。原媒体库恢复为 4 项，保留仅本地和跟随系统，屏幕常亮读取未取得状态且此轮未改动。设备保留 `f303a4c9`，模拟器正式停止，HDC 目标和转发均为空。缓存规模、定量性能、内嵌位图、实体设备及发行验证仍待完成，`TC-S12-001` 待完整记录。[清理与停机回执](artifacts/s12-pixelmap-f303a4c9/device-evidence.json)
