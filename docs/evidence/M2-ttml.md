# S-13 TTML 字幕 E 子范围证据

> 日期：2026-11-16
> 结论：**E 子范围 PASS_WITH_NOTES（独立复核 4 轮，最终无 P0/P1）**。实现文本子集：`<p begin/end/dur>`、`<br/>`、实体解码；样式/区域/动画忽略并标注简化；固定 30fps（帧时间属性）。完整 XML/CDATA/嵌套 p/嗅探边界未实现。
> 最终 HAP：signed `76ecfb1416b856c03fef58096a9b636fd3dede0da4b16845cc463d283d86b629`（8,855,949 B）；unsigned `36423eb68159daf8f0952dae43729bfcf11099ac1ce587937062acbe905a5602`；源码 `602d1d01d4898fd39b6e1f5810dfd31b19683a06cfdc720376d76bad77e83279`。
> 设备：`127.0.0.1:5555`（M0_Phone_Land，1320×2232，API 26）。
> 截图：3 张，`docs/evidence/screenshots/M2/subtitle/`。
> 复核记录：`docs/evidence/M2-ttml-review.md`（4 轮）。

## 1. 实现

| 文件 | 作用 |
|---|---|
| `features/subtitles/SubtitleParserTtml.ets` | 线性标签扫描；属性解析（引号/属性名边界）；begin/end/dur 严格解析；br/实体；4 行/400 字符/4000 扫描字符上限；拒绝 DOCTYPE/ENTITY/XInclude |
| `features/subtitles/SubtitleTypes.ets` | `SubtitleFormat.TTML` |
| `features/subtitles/SubtitleParser.ets` | `<tt>`/ttml/begin= 或 `.ttml` 检测与 dispatch；支持扩展 |
| `Formatters/ImportService/SubtitleFileLoader` | `.ttml` 进入字幕导入与播放器文件选择 |
| `PlayerPage` | 字幕提示文案包含 TTML |

## 2. 安全

- 解析前拒绝 `<!DOCTYPE`/`<!ENTITY`/`xinclude`；无 XML 外部实体/Dtd 解析能力。
- 注释、标签、实体均为线性扫描/有界搜索；未闭合注释/标签首个失败即停止；单 cue 最多 4 行、每行 400、扫描 4000 字符。
- 时间严格校验：非法/负值/NaN/分钟秒>59/超过 24h/显式非法 end/dur 跳过；禁止 frac+frames 混合。
- 字幕正文与文件名不再进入 public 日志：cue 仅 `SUB CUE change`，PARSE 无 file 名。

## 3. 设备证据

| 证据 | 结果 |
|---|---|
| `ttml-sheet.jpg` | 字幕面板：`ttml-demo.ttml` 已加载，`TTML · 3 条 · UTF-8 · 已简化 1 处特效` |
| `ttml-cue.jpg` | 1.7s 显示 “TTML 第一行 / 第二行 & 实体”（`<br/>` 与 `&amp;` 正确） |
| `ttml-malicious.jpg` | 选择含 DOCTYPE+ENTITY 的 `ttml-bad.ttml` 后 toast “TTML 包含不支持的 DTD/实体引用”，原 demo 保持加载 |

日志（最终 HAP）：`PARSE target=0 format=ttml encoding=utf-8 cues=3`；恶意样本仅 toast，无新 PARSE；`SUB CUE change`（无正文/文件名）。

## 4. 残余 P2

- 非完整 XML：不拒绝 CDATA/嵌套 p/缺失根闭合；标签剥离会丢弃 CDATA 文本（CDATA 内 `<p>` 可能被识别）。
- TTML 嗅探仍可能被 VTT NOTE/ASS 正文中的 `<tt>` 抢占；SMI 嗅探优先于 TTML；`.ttml` 扩展名可兜底但正文 `-->` 可能被判 SRT。
- 帧时间固定 30fps，未读取 `frameRate` 属性；仅 `hh:mm:ss:ff` 近似。
- 样式/区域/动画忽略；`<head>`/style/region/tts: 只给出简化提示，不实现布局。
- 空 end/dur 属性被当作缺失（自动补 3s/下一条），不是严格拒绝。
- 恶意样本的设备拒绝已取得；未做大规模畸形 TTML 模糊测试/性能测试。

## 5. 结论

S-13 TTML 文本子集为 **E 级 PASS_WITH_NOTES**：加载/显示/拒绝恶意 DTD 已设备验证，独立复核 4 轮无 P0/P1；完整 XML/样式/区域与嗅探边界未实现。

## 2026-11-23 S-13 显式时间终点复验

S-13 v2 的 `SubtitleParserTtml.ets` 随普通签名包 `c6a320c4` 构建。独立主机检查通过 11 项。显式短字幕在 1,009 ms 可见，1,010 ms 消失。接近 24 小时的 1 ms 区间在 86,399,991 ms 结束。同时指定 `end` 和 `dur` 时采用较早的终点。[同包构建核对](F3-subtitles.md#2026-11-23-s-12-位图字幕主包构建) · [构建与取样核对](artifacts/s12-s13-c6a320c4-integration-check.json) · [SHA-256 清单](artifacts/s12-s13-c6a320c4-SHA256SUMS.txt)

API 26 x86_64 模拟器从普通播放入口打开已核对的公开《Sintel》预告片。SDK 记录来源 URL、尺寸 854 × 480、时长 52,209 ms、首帧与播放。打开系统字幕选择器后，本轮未见测试 TTML 文件，新时间窗未取得设备画面。此前文本子集与 DTD 拒绝的设备结果见 §3。复验后已恢复仅本地、跟随系统及原先 4 项媒体库，本轮主包保留并停止模拟器。[取样与清理核对](artifacts/s12-s13-c6a320c4-integration-check.json)

### S-13 本地 TTML 时间窗画面

同一普通签名包 `c6a320c4` 在 API 26 模拟器通过系统选择器打开 48 秒、640 × 360 的本地 FD 视频和外挂 TTML。测试段落在 1 秒开始，同时声明 `end="5s"` 和 `dur="750ms"`。[同一主包的文件选择与清理](F3-subtitles.md#s-12-主包外挂-pgs-画面复验)

播放器暂停。SDK 回报 1,250 ms 时，画面时码为 1.208 s，字幕显示「Window & lamp」与「Second line」两行。SDK 回报 2,041 ms 时，画面时码为 2.000 s，该区域无字幕。两个设备取样确认字幕在声明的 5 秒终点前消失。1,750 ms 的逐帧边界、更多样式与恶意输入仍待本构建设备覆盖。[定位及截图散列](artifacts/s12-s13-p12-c6a320c4/device-check.json)

![左侧显示两行 TTML 字幕，右侧相同区域在空档时无字幕](artifacts/s12-s13-p12-c6a320c4/s13-ttml-samples.png)
