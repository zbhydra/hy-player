# M1-C 集成回归证据

> 任务: W2 M1-C 集成构建、跨功能闭环、全设备视觉矩阵与证据（含 M1-C final polish 轮）
> 状态: **ready_for_review（E 级，模拟器）**；D/C（真机、2in1、焦点事件、8h soak、OEM 通知/锁屏、surface recovery/retry）未验收
> 日期: 2026-11-12
> 范围: 构建、安装、跨功能流程验证、截图与证据。final polish 轮最小修改：手机竖屏控制条布局（旋转移入 More sheet）、More sheet/网络占位文案、post-polish phone 截图与最终 HAP 复测；未改字幕/媒体库/F6 的业务语义，未改 engine 逻辑。本轮（final 截图补拍）在 final HAP 上重拍 5555 的 player/ended/player-landscape，并补拍 5557/5559 的 player/More/比例/双字幕 `-final` 截图；控制条在三设备均为 5 按钮
> 证据等级: **E（模拟器真实构建/安装/交互/截图/日志）**；不把 E 级写成 D/C
> 最终构建: `entry/build/m1cfinal/`（clean build，unsigned `3565ca4b…`，signed `7e047247…`）
> 设备: phone `127.0.0.1:10001`（Mate 80 Pro AVD，**API 24**，1280x2832，上一轮主流程，**历史证据**）；phone `127.0.0.1:5555`（**API 26**，1280x2832，final polish 轮最终构建与复测）；tablet `127.0.0.1:5557`（**API 26**，2880x1920，final 构建安装/启动与 final 截图补拍）；foldable `127.0.0.1:5559`（**API 26**，展开 2210x2416，final 构建安装/启动与 final 截图补拍）
> 设备口径说明: 上一轮 5555 曾被并行 worker 的 Telegram 安全自测占用，手机主闭环在 10001 API24 完成。final polish 轮最终构建只签名/安装 5555、5557、5559（API26），10001 未重装；10001 截图仅作上一轮历史，未冒充最终构建。旧 10001 拉伸/裁切图不再作为 §4 的双字幕、续播、英文设置、More、竖屏 OSD 证据，已由 5555 新图替代。

## 1. 结论

- 最终源码 clean 构建成功：`hvigorw clean` + `assembleHap`，`BUILD SUCCESSFUL in 45 s 448 ms`，0 ERROR；WARN 为既有 deprecated/2in1 与 media API capacity 提示。
- **控制条全局 5 按钮**：final HAP 上 phone 竖屏/横屏、tablet、foldable 控制条均为 5 按钮（倍速/音轨/字幕/比例/锁定），旋转移入 More sheet。本轮重拍 `M1C-phone-5555-player/ended/player-landscape`，并补拍 5557/5559 的 `-final` 播放、More、比例与双字幕截图确认；旧 tablet/foldable/ratio 6 按钮图仅作上一轮 polish 历史。
- 独立签名目录 `entry/build/m1cfinal/` 完成签名（`verify-app success`），同一 signed HAP 安装到 5555/5557/5559，三台均 `install bundle successfully.`；5557/5559 安装后启动到媒体库，5555 完成最终 HAP 复测。
- final polish 必须项已修复并实测：
  - **手机竖屏控制条溢出**：控制条由 6 个按钮改为 5 个（倍速/音轨/字幕/比例/锁定），旋转移入 More sheet；298vp 内容宽内最后一个“锁定”按钮右缘 1050px，面板右缘 1161px，无裁切。布局 dump 与 `M1C-phone-5555-osd.png` 确认；More sheet 中“旋转屏幕”可点击并实测切换横/竖屏。
  - **More sheet 文案**：`PlayerPage.ets` 底部硬编码旧文案替换为“媒体库与设置已实现；网络来源（WebDAV/SMB/DLNA）与投屏将在 M2/后续版本提供。”；`M1C-phone-5555-more-sheet.png` 确认显示。
  - **网络页占位文案**：`network_placeholder_body` base 改为“网络来源（WebDAV/SMB/DLNA）将在 M2 接入。”，en_US 同步为 “Network sources (WebDAV/SMB/DLNA) will be integrated in M2.”；5555 中文/English 网络页 dump 均确认新文案。
  - **默认倍速**：final HAP 设置 1.5x 后从媒体库起播，日志 `LIBRARY defaultSpeed pending=1.5` → READY → `applied=1.5` → `setPlaybackRate(1.5)` → `playbackRateDone rate=1.5`；随后已恢复默认 1.0x。
  - **续播**：final HAP 上播放到 30.4s 返回媒体库，出现“继续观看”；重开日志 `start=30386ms` → `seek(30386, reason=resume-position)` → `seekDone actual=30386ms`。
  - **双字幕**：final HAP 上 SRT 主字幕 + VTT 副字幕同时渲染；日志 `SUB CUE primary="主字幕…" secondary="Secondary subtitle…"`，截图 `M1C-phone-5555-subtitle-dual.png` 与控制条同帧。
  - **后台 task**：final HAP 上 Home 后连续 30s+ 心跳 `bg=true task=running`（pos 30755→56061ms），日志见 §5.4。
- 上一轮跨功能闭环结论仍成立（10001 API24）：媒体库→播放→字幕/双字幕、后台 `bg=true task=running`、AVSession play/pause/seek/±15s、锁屏媒体卡、回前台、继续观看、续播 `start=31003ms`、主题/语言、手势/横屏、404 错误态。
- 未发现构建、运行时或跨功能流程阻塞。D/C 未验收，不宣称。
- 本轮未覆盖：foldable 折叠 1080x2444 库/设置（hdc 无折叠控制入口）；通知中心（顶部下拉/电源键在模拟器上落到锁屏或桌面）；真机与 OEM 行为；5557/5559 完成 final HAP 安装/启动并补拍播放/More/比例/双字幕截图，但未重跑完整 15 项闭环。

## 2. 构建 / 签名 / 安装

### 2.1 源码基线

当前工作目录没有 `.git` 元数据（`git status` 返回 not a git repository），无法记录 commit SHA；以当前工作树为基线并记录源码清单哈希：

| 项 | 值 |
|---|---|
| 源码清单哈希（`find entry/src -type f -print0 \| sort -z \| xargs -0 sha256sum \| sha256sum`） | `e2ea462bd127577787dbb170ce75cd203a746de342c9662937c6f5ce0c43a8c7` |
| clean 日志 | 未保留（`hvigorw clean` 会删除 `entry/build/`，日志文件也在其中；clean 后重新 assembleHap，构建日志显示 32/33 tasks executed） |
| 构建日志 | `docs/evidence/M1C/logs/m1cfinal-build.log` |
| 签名日志 | `docs/evidence/M1C/logs/m1cfinal-sign.log` |
| 安装日志 | `docs/evidence/M1C/logs/m1cfinal-install.log` |

final polish 轮源码改动（仅这些文件）：

- `entry/src/main/ets/pages/PlayerPage.ets`：手机竖屏控制条移除“旋转”按钮（音轨/字幕/比例/锁定保留），More sheet 新增“旋转屏幕”入口；More sheet 底部事实文案替换。
- `entry/src/main/resources/base/element/string.json`、`entry/src/main/resources/en_US/element/string.json`：`network_placeholder_body` 改为网络来源 M2 接入事实文案。

上一轮 polish 已合入且本轮未改动的源码：`PlayerPage` 默认倍速一次性应用、AVPlayer contain 默认与比例入口、设置页事实文案；`AvPlayerEngine`/`PlayerController` 的 `setVideoScaleType` 透传。本轮未修改 engine 逻辑、字幕、媒体库、F6、ROADMAP。

### 2.2 命令

```bash
cd E:/work/project/hy-player
source scripts/env.sh
hvigorw clean --no-daemon
mkdir -p entry/build/m1cfinal
hvigorw assembleHap --mode module -p product=default -p buildMode=debug --no-daemon
cp entry/build/default/outputs/default/entry-default-unsigned.hap \
   entry/build/m1cfinal/entry-default-unsigned.hap
# 独立签名脚本：由 scripts/sign-debug.sh 复制，ROOT 调整为 ../../..，
# SIGN_DIR=entry/build/m1cfinal/signing（不复用 entry/build/signing）
OHOS_SIGN_KEYSTORE_PWD=<redacted> bash entry/build/m1cfinal/sign-m1cfinal.sh \
  --unsigned entry/build/m1cfinal/entry-default-unsigned.hap \
  --out entry/build/m1cfinal/entry-default-signed.hap \
  --device-id <5555 UDID> --device-id <5557 UDID> --device-id <5559 UDID>
for t in 127.0.0.1:5555 127.0.0.1:5557 127.0.0.1:5559; do
  hdc -t "$t" install -r entry/build/m1cfinal/entry-default-signed.hap
done
```

### 2.3 产物

| 产物 | 大小 | SHA-256 | 说明 |
|---|---|---|---|
| `entry/build/m1cfinal/entry-default-unsigned.hap` | 5,731,006 B | `3565ca4b9a1b0da1c8c1cc384553a9bbb61fa2eb58470ad578c7063c14800a56` | clean build `BUILD SUCCESSFUL in 45 s 448 ms`，0 ERROR |
| `entry/build/m1cfinal/entry-default-signed.hap` | 5,783,220 B | `7e04724713a7e5a69ce14426b61104af0d72188dfa8b70ada7c57e34d888abb1` | `verify-app success`；5555/5557/5559 安装成功 |
| `entry/build/m1cfinal/sign-m1cfinal.sh` | — | — | 独立签名脚本；`SIGN_DIR=entry/build/m1cfinal/signing` |
| `entry/build/m1cfinal/cap-final.sh` | — | — | 截图采集辅助脚本（`snapshot_display -t png` + `hdc file recv`） |

- 构建无 ERROR；WARN 为既有 deprecated `getContext`/`router.getParams`、2in1 API 与 media API capacity 提示，未新增 ERROR。
- 签名 profile 的 UDID 仅覆盖 5555/5557/5559；未在 final polish 轮安装 10001。
- 安装使用 `install -r`，保留各设备既有媒体库/进度/字幕记忆用于跨功能验证。
- 上一轮 `entry/build/m1cpolish/` 已被本轮 `hvigorw clean` 清除；其 unsigned/signed 哈希保留在 `docs/evidence/M1C/logs/m1cpolish-sign.log`（`7001c25c…`/`a4f6731a…`），本轮最终产物以 `m1cfinal` 为准。

## 3. 设备 / API / 方向

| 设备 | 目标 | 型号/镜像 | API | 分辨率 | 本轮用途 / 截图方向 |
|---|---|---|---|---|---|
| phone 10001 | `127.0.0.1:10001` | Mate 80 Pro AVD，HarmonyOS 6.1.1(24) | **24** | 1280x2832 | 上一轮主闭环；截图仅作历史（未在 final polish 轮重装） |
| phone 5555 | `127.0.0.1:5555` | Mate 90 Pro AVD，HarmonyOS 7.0.0.107 | **26** | 1280x2832 | final 构建；默认倍速/续播/双字幕/后台 30s/More/竖屏 OSD/英文设置复测与截图 |
| tablet 5557 | `127.0.0.1:5557` | MatePad Pro 13 AVD | **26** | 2880x1920 | final 构建安装/启动；本轮补拍 final HAP 的 player/More/双字幕/4:3/填充截图；其余沿用上一轮 polish 轮平板交互截图 |
| foldable 5559 | `127.0.0.1:5559` | Mate X7 AVD | **26** | 展开 2210x2416 | final 构建安装/启动；本轮补拍 final HAP 的 player/More/双字幕截图；折叠 1080x2444 未覆盖 |

设备信息原始输出：`docs/evidence/M1C/logs/devices.txt`。AVSession 系统侧 dump：`docs/evidence/M1C/logs/avsession-10001.txt`（上一轮，`Count=1`、active、type=video、tag=hyplayer.video、bundle=com.hy.player）。final HAP 安装后启动验证：5557 媒体库 6 项（`m1cfinal-launch-5557-layout.txt`）、5559 媒体库 1 项（`m1cfinal-launch-5559-layout.txt`）。

## 4. 跨功能闭环结果

主闭环在 **10001 API24** 完成（上一轮，历史证据）；final 构建在 5555 复测默认倍速/续播/双字幕/后台/More/竖屏 OSD/英文设置，并在 5557/5559 完成安装/启动及播放/More/比例/双字幕 final 截图补拍。

| # | 步骤 | 结果 | 证据 |
|---|---|---|---|
| 1 | 媒体库列表 | PASS：10001 2 项 rawfile 示例；5555 2 项 Picker 导入；5557 6 项；5559 1 项 | `M1C-phone-library-portrait.png`、`M1C-phone-5555-library.png`、`M1C-tablet-library.png`、`M1C-foldable-library.png` |
| 2 | 点击播放 / 默认倍速 | PASS（final HAP 复测）：`LIBRARY request` → `open item`；默认 1.5x 时 `LIBRARY defaultSpeed pending=1.5` → READY → `applied=1.5` → `setPlaybackRate(1.5)` → `playbackRateDone rate=1.5`；随后恢复 1.0x | `M1C-phone-5555-osd.png`、`M1C-phone-5555-player.png`、`M1C-phone-5555-ended.png`、`M1C-tablet-player-final.png`、`M1C-foldable-player-final.png`、`M1C-tablet-player.png`（上一轮）、`M1C-foldable-player.png`（上一轮）、`m1cfinal-speed15.txt`、日志 §5.4 |
| 3 | 画面比例 / contain | PASS：默认 `VIDEO_SCALE_TYPE_SCALED_ASPECT`（`videoScaleType=2`），16:9 源在竖屏/横屏/平板/折叠均保比例留黑边；比例入口 适应/填充/16:9/4:3/原始；日志 `frame=1440x810`（16:9）、`frame=1280x960`（4:3）、`videoScaleType=1`/`frame=1440x960`（填充，铺满裁切）；final HAP 5555 的 OSD/续播/双字幕截图中画面仍保持比例留黑边 | `M1C-phone-5555-osd.png`、`M1C-phone-5555-player.png`、`M1C-phone-5555-player-landscape.png`、`M1C-tablet-player-final.png`、`M1C-foldable-player-final.png`、`M1C-tablet-ratio-4-3-final.png`、`M1C-tablet-ratio-cover-final.png`、`M1C-tablet-ratio-sheet.png`（上一轮）、`M1C-tablet-ratio-16-9.png`（上一轮）、`M1C-tablet-ratio-4-3.png`（上一轮）、`M1C-tablet-ratio-cover.png`（上一轮）、日志 §5.4 |
| 4 | 字幕加载 / 双字幕 | PASS（final HAP 复测）：SRT 主 + VTT 副同时渲染；tablet/foldable 双字幕与控制条同帧；5555 新图与控制条同帧；日志 `SUB CUE primary/secondary` | `M1C-phone-5555-subtitle-dual.png`、`M1C-tablet-subtitle-dual-final.png`、`M1C-foldable-subtitle-dual-final.png`、`M1C-tablet-subtitle-dual.png`（上一轮）、`M1C-foldable-subtitle-dual.png`（上一轮）、`M1C-phone-5555-subtitle-sheet.png`（上一轮 polish）、`m1cfinal-dual.txt`、日志 §5.3/§5.4 |
| 5 | 后台 Home / AVSession 任务 | PASS（final HAP 5555）：Home 后 30s+ 心跳 `bg=true task=running`，pos 30755→56061ms；上一轮 10001 与 polish 5557 同样 PASS | `M1C-phone-5555-background.png`、`M1C-phone-background.png`（上一轮历史）、`m1cfinal-background.txt`、日志 §5.2/§5.4 |
| 6 | AVSession 媒体命令 | PASS（上一轮 10001）：`pause`/`play`、`seek:34675`、`fastForward:15000`→50963、`rewind:15000`→37709 | `M1C-phone-lockscreen-playing.png`、`M1C-phone-lockscreen-paused.png`、`M1C-phone-lockscreen-seek.png`、日志 §5.2 |
| 7 | 锁屏媒体卡片 | PASS：10001/5555/5557/5559 均取得锁屏媒体卡；**通知中心未取得**（顶部下拉/电源键在模拟器上落到锁屏或桌面），原 “notification” 截图已按实际内容改名为 lockscreen | `M1C-phone-lockscreen-*.png`、`M1C-phone-5555-lockscreen.png`、`M1C-tablet-lockscreen.png`、`M1C-foldable-lockscreen.png`、`M1C-foldable-lockscreen-card.png` |
| 8 | 回前台 | PASS（上一轮）：`Ability onForeground`/`app foreground`，播放继续，无重复 session | 日志 §5.2 |
| 9 | 返回媒体库 / 继续观看 | PASS（上一轮 10001 + final HAP 5555）：暂停/返回后库内“继续观看”出现；final HAP 在 30.4s 返回后出现继续观看卡片并成功重开 | `M1C-phone-library-continue.png`（上一轮历史）、`m1cfinal-lib-continue-layout.txt`（final HAP） |
| 10 | 续播 seek 生效 | PASS（final HAP 5555）：`start=30386ms` → `seek(30386) reason=resume-position` → `seekDone actual=30386ms`；上一轮 10001 `start=31003ms`、polish 5557 `start=32327ms` 同样 PASS | `M1C-phone-5555-resume.png`、`M1C-tablet-resume.png`、`m1cfinal-resume.txt`、日志 §5.2/§5.4 |
| 11 | 设置 / 主题 / 语言 | PASS：深色主题、English 即时生效；新文案在 5555/5557/5559 实际显示；final HAP 5555 英文设置页重拍并恢复简体中文 | `M1C-phone-5555-settings-en.png`、`M1C-phone-settings-dark.png`、`M1C-phone-5555-settings.png`、`M1C-tablet-settings.png`、`M1C-foldable-settings.png`、`m1cfinal-en.txt` |
| 12 | PlayerPage 手势 | PASS（上一轮）：单击 OSD；双击（注入下两次 toggle，见 §6.2）；横滑 seek 24071ms；左竖滑亮度 52%→85%；右竖滑音量 app-gain 100%；长按 2.0x 并恢复 1.0x | 日志 §5.3 |
| 13 | 横屏 | PASS：上一轮 10001；polish 轮 5555 `ORIENTATION`/`WINDOW` 横屏后播放页保比例，控制条完整；final HAP 从 More sheet“旋转屏幕”实测切到 2832x1280 并切回 1280x2832 | `M1C-phone-5555-player-landscape.png`（final HAP，5 按钮）、`M1C-phone-player-landscape.png`（上一轮）、`M1C-phone-player-landscape-playing.png`（上一轮）、`m1cfinal-land-layout.txt`、`m1cfinal-port-layout.txt` |
| 14 | 错误态 | PASS（上一轮）：More → 错误源 404，不透明错误卡“媒体资源不存在（404）/请检查片源或网络后重试”，重试/返回可用；`code=5411007`。final HAP More sheet 重拍确认新文案与“旋转屏幕”入口 | `M1C-phone-5555-more-sheet.png`、`M1C-tablet-more-sheet-final.png`、`M1C-foldable-more-sheet-final.png`、`M1C-phone-error-404.png`（上一轮历史） |
| 15 | 无重复 session | PASS（上一轮）：`AVSessionService` Count=1、active、bundle 正确；本轮未观察到第二 session | `avsession-10001.txt`、日志 §5.2 |

说明：本轮未重新执行 Document/Photo/Audio Picker 导入；使用各设备既有导入数据（F4 已验收 Picker 与导入管线）。媒体库导入入口、列表、点击播放链路均实际点击验证。

证据口径补充：

- 旧 10001 的 `M1C-phone-subtitle-dual.png`、`M1C-phone-resume.png`、`M1C-phone-settings-language.png`、`M1C-phone-more-sheet.png`、`M1C-phone-player-portrait.png` 为上一轮构建/拉伸画面历史，不再作为 §4 上述 post-polish 项的证据；对应项已改用 5555 final HAP 新图。
- `M1C-tablet-ratio-16-9.png` 与 `M1C-tablet-subtitle-dual.png` 为同一帧（SHA-256 相同）：该帧同时作为平板 16:9 比例与双字幕证据，未重复采集。

## 5. 日志与关键结果

完整/摘录日志：`docs/evidence/M1C/logs/flow-excerpts.txt`（上一轮）、`docs/evidence/M1C/logs/flow-excerpts-polish.txt`（final polish 轮，头部哈希/时间戳已修正）、`docs/evidence/M1C/logs/m1cfinal-speed15.txt`、`m1cfinal-resume.txt`、`m1cfinal-dual.txt`、`m1cfinal-background.txt`、`m1cfinal-en.txt`、`m1cfinal-network-en.txt`、`hilog-5555.txt`。10001 的 hilog 环形缓冲在上一轮最终批量导出前已轮转，文档中的 10001 行是运行中实时 `hilog -x` 输出的逐字摘录，未改写。

### 5.1 构建/安装

```text
> hvigor BUILD SUCCESSFUL in 45 s 448 ms
verify-app success
Signed HAP: entry/build/m1cfinal/entry-default-signed.hap
7e04724713a7e5a69ce14426b61104af0d72188dfa8b70ada7c57e34d888abb1 *entry/build/m1cfinal/entry-default-signed.hap
5555/5557/5559: install bundle successfully. / AppMod finish
```

### 5.2 后台 / 锁屏 / 续播（10001 API24，上一轮）

```text
02:56:18.450 PlaybackSession: AVSession command received: play
02:56:18.583 BackgroundTask: continuous task started reason=state:playing detail=正在后台播放音频
02:56:21.330 EntryAbility: Ability onBackground
02:56:21.330 PlaybackSession: app background
02:56:23.604 PlaybackSession: heartbeat state=playing pos=9659ms ... bg=true task=running
02:56:28.679 PlaybackSession: heartbeat state=playing pos=14652ms ... bg=true task=running
02:56:33.739 PlaybackSession: heartbeat state=playing pos=19834ms ... bg=true task=running
02:58:25.180 PlaybackSession: AVSession command received: pause
02:58:25.308 BackgroundTask: continuous task stopped reason=state:paused
02:58:50.143 PlaybackSession: AVSession command received: seek:34675
02:58:50.443 AvProbe: seekDone requested=34675ms actual=34675ms state=playing
02:58:51.916 PlaybackSession: AVSession command received: fastForward:15000
02:58:52.333 AvProbe: seekDone requested=50963ms actual=50963ms state=playing
02:58:54.241 PlaybackSession: AVSession command received: rewind:15000
02:58:54.575 AvProbe: seekDone requested=37709ms actual=37733ms state=playing
03:02:18.121 PlayerController: open item id=mmwcbzfjs1rkf start=31003ms source=fd:38
03:02:18.484 AvProbe: seek(31003, SEEK_CLOSEST) from=0ms duration=75000ms reason=resume-position
03:02:18.639 AvProbe: seekDone requested=31003ms actual=31003ms state=prepared
03:02:18.675 AvProbe: startRenderFrame (first frame handed to display module)
03:02:19.468 AvProbe: timeUpdate position=32017ms duration=75000ms
```

5555 API26 上一轮后台原始日志（`hilog-5555.txt`）：position 5025→10029→…→70789ms，全程 `bg=true task=running`，ended 后 `continuous task stopped reason=state:ended`。

### 5.3 字幕 / 手势 / 横屏 / 错误（10001，上一轮）

```text
02:52:00.873 PlayerPage: ACTION subtitle-dual=true
02:52:04.579 PlayerPage: SUB CUE primary="UTF-16LE 编码字幕：BOM 识别正常，可作为副字幕。" secondary="Secondary subtitle: VTT NOTE, STYLE and cue sett…"
02:53:09.181 PlayerPage: SUB CUE primary="主字幕：SRT 解析、换行与描边显示正常。" secondary="Secondary subtitle: VTT NOTE, STYLE and cue sett…"
03:03:17.918 PlayerPage: ORIENTATION applied=LANDSCAPE
03:03:18.652 PlayerPage: WINDOW size=809x366 landscape
03:03:18.702 PlayerPage: SURFACE changed len=13 rect=2832x1280
03:04:50.686 PlayerPage: ORIENTATION applied=PORTRAIT
03:06:58.957 PlayerPage: GESTURE vertical end brightness=85% volume=100% app-gain
03:07:01.008 PlayerPage: VOLUME gesture=100% app-gain
03:12:25.949 PlayerPage: GESTURE long-press speed=2.0 previous=1
03:12:26.950 PlayerPage: GESTURE long-press end reason=release restore=1
03:12:32.058 PlayerPage: ACTION seek 24071ms reason=gesture-horizontal
03:16:09.123 PlayerPage: STATE error: show opaque error card
03:16:09.133 AvProbe: on(error) code=5411007 stage=prepare message=IO Resource Not Found
```

### 5.4 final polish 轮（final HAP，5555）

```text
# 默认倍速 1.5x（5555 final HAP，设置 1.5x 后从媒体库起播）
06:29:27.576 PlayerPage: LIBRARY request items=2 index=0 title=sample_long pathTail=dvqe1uni_sample_long.mp4
06:29:27.655 PlayerPage: LIBRARY defaultSpeed pending=1.5
06:29:27.656 PlayerController: open item id=mmwc5dvqe1uni start=0ms source=fd:41 off=0 len=1440514
06:29:28.049 AvProbe: setPlaybackRate(1.0) reset for new source
06:29:28.051 PlayerController: READY wantsPlay=true playIssued=false
06:29:28.051 PlayerController: READY + wantsPlay => play
06:29:28.053 PlayerPage: LIBRARY defaultSpeed applied=1.5
06:29:28.054 AvProbe: setPlaybackRate(1.5) call state=prepared
06:29:28.251 AvProbe: playbackRateDone rate=1.5
# 随后恢复默认 1.0x；设置页 dump 显示 1.0x。

# 续播（5555 final HAP，播放到 30.4s 返回媒体库后重开“继续观看”）
06:41:22.766 PlayerController: open item id=mmwc5dvqe1uni start=30386ms source=fd:39 off=0 len=1440514
06:41:23.134 AvProbe: seek(30386, SEEK_CLOSEST) from=0ms duration=72000ms reason=resume-position
06:41:23.896 AvProbe: seekDone requested=30386ms actual=30386ms state=prepared

# 双字幕（5555 final HAP，SRT 主 + VTT 副；0:02 同帧截图）
06:44:26.811 PlayerPage: ACTION toggle-play state=paused
06:44:27.271 PlayerPage: SUB CUE primary="主字幕：SRT 解析、换行与描边显示正常。" secondary="Secondary subtitle: VTT NOTE, STYLE and cue sett…"

# 后台 task 30s+（5555 final HAP，Home 后）
06:44:52.906 PlaybackSession: app background
06:44:57.372 PlaybackSession: heartbeat state=playing pos=30755ms dur=72000ms speed=1 tracks=2 audio=true userPaused=false focus=none bg=true task=running
06:45:02.448 PlaybackSession: heartbeat state=playing pos=35817ms ... bg=true task=running
06:45:07.513 PlaybackSession: heartbeat state=playing pos=40922ms ... bg=true task=running
06:45:12.573 PlaybackSession: heartbeat state=playing pos=45966ms ... bg=true task=running
06:45:17.633 PlaybackSession: heartbeat state=playing pos=51060ms ... bg=true task=running
06:45:22.691 PlaybackSession: heartbeat state=playing pos=56061ms ... bg=true task=running

# 英文设置 / 网络占位（5555 final HAP layout dump）
# Settings: "Library, file import, subtitles and background playback are implemented;
#   WebDAV/SMB/DLNA network sources and casting are not implemented yet (M2)."
# Network (en): "Network sources (WebDAV/SMB/DLNA) will be integrated in M2."
# Network (zh): "网络来源（WebDAV/SMB/DLNA）将在 M2 接入。"
# 完整 dump: docs/evidence/M1C/logs/m1cfinal-en.txt、m1cfinal-network-en.txt、
#   m1cfinal-network-zh.txt。
```

说明：以上 final HAP 复测使用 `entry/build/m1cfinal/entry-default-signed.hap`（`7e047247…`），安装到 5555 后执行；日志原始文件为 `m1cfinal-speed15.txt`、`m1cfinal-resume.txt`、`m1cfinal-dual.txt`、`m1cfinal-background.txt`。上一轮 polish 构建（`m1cpolish`）的日志与截图保留为历史，不再作为本轮 final HAP 证据；其 `flow-excerpts-polish.txt` 头部哈希/时间戳已修正。

## 6. 失败 / 回归 / 观察

### 6.1 阻塞

- **无构建阻塞**：最终源码 clean + assembleHap 成功，0 ERROR。
- **无运行时/流程阻塞**：安装、启动、媒体库→播放（默认倍速/contain）→字幕/双字幕→后台 30s→续播→设置/英文→More/旋转→错误态均完成。
- 未做超出 final polish 范围的业务修改。

### 6.2 非阻塞回归/异常（需后续任务确认）

1. **设置页旧文案（已修复）**：`settings_scope_note`、`subtitle_placeholder`、`subtitle_placeholder_desc`、`language_note`、`toast_language_restart` 已在 base/en_US 更新；5555/5557/5559 设置页截图显示新文案。字幕支持范围写为 SRT/VTT/ASS basic/双字幕/样式/编码，PGS/VobSub 标注后续。
2. **默认倍速假入口（已修复）**：READY 后一次性应用；日志已验证 1.5x；恢复 1.0x。若 request 无 `defaultSpeed`（运行时 undefined）不应用；手动倍速、回退示例源、切换源会清除待应用值。
3. **画面拉伸（已修复）**：默认 contain；控制条“比例”入口；16:9 帧日志确认。已知限制：比例选择只按文件记忆在本次页面会话内，不跨进程持久化；字幕位置仍按窗口底部布局，contain 黑边场景下字幕可能落在黑边区域（本轮未改字幕布局）。
4. **`uitest doubleClick` 双 toggle（上一轮观察，仍待人工复核）**：10001 播放中注入 doubleClick 时 330ms 内出现两次 toggle-play，净状态不变；可能是注入等价两次单击，也可能是双击手势回归。未改代码，建议真机/人工复核。
5. **通知 prev/next 无效果（F6 已知）**：系统媒体卡片前/后曲按钮存在，但 F6 未注册 `playNext/playPrevious`，点击无效果；不在 M1-C 范围。
6. **语言即时生效 vs 文案（已修复文案）**：实测切 English/简体中文当前页立即生效；文案改为“切换后立即生效；播放页文案后续本地化”。播放页仍为硬编码中文，未做本地化。
7. **通知中心未取得**：模拟器顶部下拉/电源键落到锁屏或桌面，未取得通知中心面板；10001/5555/5557/5559 的 “notification” 截图实际均为锁屏媒体卡，已改名为 `*-lockscreen*.png`。AVSession 命令生效有日志证据。
8. **foldable 折叠形态未覆盖库/设置**：hdc 无折叠控制入口，本轮无法重拍 1080x2444 折叠态库/设置；上一轮 `M1C-foldable-folded-player-ended.png` 保留为折叠播放页证据。折叠态库/设置标记未覆盖。
9. **5555 设备竞争（上一轮）**：轮次前半段 5555 被并行 Telegram 安全自测反复抢占前台；手机主闭环改用 10001 API24；5555 补拍在竞争结束后完成。
10. **10001 hilog 轮转（上一轮）**：最终批量导出时 10001 应用日志已轮转；§5.2/§5.3 的 10001 行为运行中实时摘录，已保存到 `flow-excerpts.txt`，未伪造时间/数值。
11. **10001 未重装最终构建**：final polish 最终构建只签名/安装 5555/5557/5559；10001 截图是上一轮构建证据。最终构建的关键路径已在 5555 复测，5557/5559 完成安装/启动并补拍 final 交互截图。
12. **控制条溢出（已修复）**：手机竖屏 298vp 内容宽下 6 个按钮会溢出；现改为 5 个按钮（倍速/音轨/字幕/比例/锁定），旋转移入 More sheet。`m1cfinal-osd-layout.txt`：锁定按钮右缘 1050px，面板右缘 1161px；`M1C-phone-5555-osd.png` 无裁切。final HAP 实测音轨/比例面板可打开（`m1cfinal-audio-layout.txt`/`m1cfinal-ratio-layout.txt`），锁定/解锁正常（`m1cfinal-lock-layout.txt`）；旋转入口在 More sheet 实测可切换横/竖屏（`m1cfinal-land-layout.txt`/`m1cfinal-port-layout.txt`）。
13. **More/网络旧文案（已修复）**：`PlayerPage.ets` 底部文案与 `network_placeholder_body` 改为事实描述；5555 More sheet 截图与 English 网络页 dump 确认。
14. **旧 10001 拉伸图不再作 §4 证据**：双字幕、续播、英文设置、More、竖屏 OSD 已改用 5555 final HAP 新图；旧图保留为历史。
15. **`M1C-tablet-ratio-16-9` 与 `M1C-tablet-subtitle-dual` 同帧**：两文件 SHA-256 相同，该帧同时作为平板 16:9 比例与双字幕证据，未重复采集。
16. **`final-5555-en.txt` 误指 SurfaceLease（已修复）**：旧 dump 实际是 Debug Surface Probe 页面；final polish 轮重新 dump 英文设置页为 `docs/evidence/M1C/logs/m1cfinal-en.txt`（并保留 `entry/build/m1cfinal/final-5555-en.txt`），内容为 Settings/English 文案，不再含 SurfaceLease/TDLib 行。
17. **clean 日志未保留**：`hvigorw clean` 删除 `entry/build/`，clean 日志文件也在其中；构建日志显示 32/33 tasks executed，未伪造 clean 日志。
18. **补拍期间前台竞争（本轮）**：5555/5557/5559 多次被并行 worker 的 Telegram 安全自测抢占前台；一次 5557 `player-final` 抓拍误捕 Telegram 画面，已用 `aa start` 拉回 HyPlayer 后重拍覆盖，Telegram 画面未进入最终证据。OSD 3 秒自动隐藏，本轮播放/暂停帧改为设备端 `uitest uiInput click` 后紧接 `snapshot_display` 采集。

## 7. D/C 未验收（不宣称）

- 真机（phone/tablet/foldable）安装、播放、触控手感、读屏、硬解/HDR、通知/锁屏 OEM 样式。
- 2in1 设备（无可用实例/镜像）。
- 音频焦点真实事件（来电、其他应用抢占、DUCK/MUTE/UNDUCK）。
- 真机耳机/蓝牙媒体键、OEM 播控中心 ±15s 参数单位。
- API20-23 视频后台策略、8h 后台 soak、长期功耗/发热。
- surface recovery 实机触发（XComponent destroy → lease/epoch → recovery reopen）与 ERROR 重试按钮全链路。
- 内嵌字幕轨 `selectTrack` 实机验证（测试片源无内嵌字幕轨）；字幕 offset 视觉采集；PGS/VobSub 位图字幕。
- 性能长稳（F7 指标本轮未做 soak 复测）。
- Picker 真实导入本轮未重跑（F4 已验收）；本轮只验证既有导入数据。
- foldable 折叠 1080x2444 库/设置；通知中心面板。

## 8. 已知非阻塞（汇总）

- 比例预设（16:9/4:3/原始）为画面窗口尺寸模式，按文件记忆仅限本次页面会话，不跨进程持久化。
- contain 下字幕仍按窗口底部布局，可能落在黑边区域（字幕布局未在本轮修改）。
- PGS/VobSub 位图字幕后续版本提供。
- 字幕 offset 视觉未采集（F3 P1）。
- 内嵌字幕轨路径未实测（F3 P1）。
- surface recovery / retry 实机触发未验收（F4-resume-fix PARTIAL）。
- 2in1 无实例/镜像（E0.5 遗留）。
- 通知 prev/next 无效果（F6）。
- 视频后台继续解码的功耗/发热未验收（F6）。
- 通知中心面板未取得；锁屏媒体卡截图已按实际内容改名。
- foldable 折叠 1080x2444 库/设置未覆盖（hdc 无折叠控制）。
- 双击注入双 toggle（上一轮新增观察，待人工复核）。
- 10001 未重装 final polish 最终构建；其截图保留为上一轮历史证据。
- 5557/5559 完成 final HAP 安装/启动并补拍播放/More/比例/双字幕截图；未重跑完整 15 项闭环，其余交互截图沿用上一轮 polish 构建（6 按钮历史图）。
- `M1C-tablet-ratio-16-9.png` 与 `M1C-tablet-subtitle-dual.png` 为同一帧，已注明，未重复采集。
- clean 日志因 `hvigorw clean` 删除 `entry/build/` 未保留；构建日志完整。

## 9. 截图清单

目录：`docs/evidence/screenshots/M1C/`（共 **59 张**，均为设备原始截图；使用 `snapshot_display -t png` 后 `hdc file recv`，未裁剪/拼接）。尺寸与 SHA-256 见 `docs/evidence/M1C/logs/screenshot-dimensions.txt`、`docs/evidence/M1C/logs/screenshots-sha256.txt`（已按 59 张重算）。

说明：

- 本轮（final 截图补拍）新增 8 张 `-final`：tablet 5557 的 `player/more-sheet/subtitle-dual/ratio-4-3/ratio-cover`，foldable 5559 的 `player/more-sheet/subtitle-dual`；并重拍/替换 5555 的 `player/ended/player-landscape` 3 张。新增/重拍图均来自 final HAP（signed `7e047247…`）并显示 5 按钮控制条。
- 旧 10001 的双字幕/续播/英文设置/More/竖屏 OSD 截图保留为历史，不再作为 §4 对应项证据。
- tablet/foldable 旧交互截图（`M1C-tablet-player.png`、`M1C-tablet-ratio-*.png`、`M1C-tablet-subtitle-dual.png`、`M1C-foldable-player.png`、`M1C-foldable-subtitle-dual.png` 等）为上一轮 polish 构建，控制条为 6 按钮（含“旋转”），仅作历史；§4 对应项已改用本轮 `-final` 截图。
- 5555 的 `library`、`settings`、`subtitle-sheet`、`lockscreen` 为上一轮 polish 构建截图，保留作历史；`settings-en`、`osd`、`more-sheet`、`subtitle-dual`、`resume`、`background` 及本轮重拍 3 张为 final HAP。
- 补拍期间 5555/5557/5559 多次被并行 worker 的 Telegram 安全自测抢占前台；已用 `aa start` 拉回 HyPlayer 后重拍，Telegram 画面未作为证据。OSD 3 秒自动隐藏，播放/暂停帧采用设备端 `uitest uiInput click` 后紧接 `snapshot_display` 采集。

### 9.1 phone 10001（API 24，上一轮主闭环，历史证据，未重装 final HAP）

| 文件 | 内容 | 尺寸 |
|---|---|---|
| `M1C-phone-library-portrait.png` | 媒体库列表（2 项 rawfile 示例） | 1280x2832 |
| `M1C-phone-player-portrait.png` | 播放页竖屏播放中（示例视频） | 1280x2832 |
| `M1C-phone-player-ended.png` | 播放结束覆盖层（重播） | 1280x2832 |
| `M1C-phone-subtitle-sheet.png` | 字幕面板（UTF-16LE 主字幕已加载） | 1280x2832 |
| `M1C-phone-subtitle-dual.png` | 双字幕：VTT 副字幕在上、SRT 主字幕在下 | 1280x2832 |
| `M1C-phone-background.png` | Home 后台桌面；对应 `bg=true task=running` | 1280x2832 |
| `M1C-phone-lockscreen-playing.png` | 锁屏媒体卡片（播放中；原 notification） | 1280x2832 |
| `M1C-phone-lockscreen-paused.png` | 锁屏媒体卡片（暂停；原 notification-paused） | 1280x2832 |
| `M1C-phone-lockscreen-seek.png` | 锁屏媒体卡片（seek/±15s 后；原 notification-controls） | 1280x2832 |
| `M1C-phone-lockscreen-suspend.png` | 锁屏媒体卡片（suspend/wakeup 后；原 lockscreen） | 1280x2832 |
| `M1C-phone-library-continue.png` | 返回媒体库，“继续观看”与进度条 | 1280x2832 |
| `M1C-phone-resume.png` | 续播画面，烧录时间码 00:00:39.333 | 1280x2832 |
| `M1C-phone-player-landscape.png` | 横屏播放页（ended 覆盖层） | 2832x1280 |
| `M1C-phone-player-landscape-playing.png` | 横屏播放中（无 OSD） | 2832x1280 |
| `M1C-phone-settings.png` | 设置页（浅色/中文，上一轮文案） | 1280x2832 |
| `M1C-phone-settings-dark.png` | 深色主题 | 1280x2832 |
| `M1C-phone-settings-language.png` | English 语言 | 1280x2832 |
| `M1C-phone-more-sheet.png` | 更多面板（测试片源/404 入口） | 1280x2832 |
| `M1C-phone-error-404.png` | 404 错误卡（媒体资源不存在） | 1280x2832 |

> 历史说明：本组为上一轮构建（10001 API24，拉伸画面/旧文案）截图。其中 `M1C-phone-subtitle-dual.png`、`M1C-phone-resume.png`、`M1C-phone-settings-language.png`、`M1C-phone-more-sheet.png`、`M1C-phone-player-portrait.png` 不再作为 §4 双字幕/续播/英文设置/More/竖屏 OSD 的证据，已由 §9.2 的 5555 final HAP 新图替代；文件保留用于历史追溯。

### 9.2 phone 5555（API 26；final HAP 与上一轮 polish 历史）

#### 9.2.1 final HAP（signed `7e047247…`，控制条 5 按钮）

| 文件 | 内容 | 尺寸 |
|---|---|---|
| `M1C-phone-5555-settings-en.png` | English 设置页（final HAP，新 scope 文案；1.5x） | 1280x2832 |
| `M1C-phone-5555-osd.png` | 竖屏 OSD，5 按钮（1.5x/音轨/字幕/比例/锁定）无裁切 | 1280x2832 |
| `M1C-phone-5555-more-sheet.png` | More sheet：测试片源、单手模式、旋转屏幕、新事实文案 | 1280x2832 |
| `M1C-phone-5555-player.png` | **本轮重拍**：竖屏播放暂停 + OSD，5 按钮，contain 留黑边 | 1280x2832 |
| `M1C-phone-5555-ended.png` | **本轮重拍**：竖屏 ended + OSD，5 按钮，contain | 1280x2832 |
| `M1C-phone-5555-player-landscape.png` | **本轮重拍**：横屏暂停 + OSD，5 按钮，contain 左右留黑边（More 旋转入口切换） | 2832x1280 |
| `M1C-phone-5555-subtitle-dual.png` | 双字幕（VTT 副在上、SRT 主在下）+ 5 按钮控制条同帧 | 1280x2832 |
| `M1C-phone-5555-resume.png` | 续播 0:32/1:12 + OSD，对应 `start=30386ms` | 1280x2832 |
| `M1C-phone-5555-background.png` | Home 后台桌面 + 顶部媒体卡片（final HAP） | 1280x2832 |

> 本轮重拍的 3 张使用设备端 `uitest uiInput click` 后紧接 `snapshot_display` 采集，规避 OSD 3 秒自动隐藏；替换了上一轮 polish 构建的 6 按钮同名文件。`player-landscape` 含“已切换横屏”toast，画面仍为 contain。

#### 9.2.2 上一轮 polish 构建（历史；非 final HAP 截图）

| 文件 | 内容 | 尺寸 |
|---|---|---|
| `M1C-phone-5555-library.png` | 媒体库列表（sample_long/sample_audio） | 1280x2832 |
| `M1C-phone-5555-settings.png` | 设置页（新文案；1.0x，上一轮构建） | 1280x2832 |
| `M1C-phone-5555-subtitle-sheet.png` | 字幕面板（示例 SRT 已加载，上一轮构建） | 1280x2832 |
| `M1C-phone-5555-lockscreen.png` | 锁屏媒体卡片（原 notification，上一轮构建） | 1280x2832 |

> 本组早于 final HAP 安装（06:26），不用于证明 final HAP 的控制条/文案变化；保留作历史。

### 9.3 tablet 5557（API 26；final HAP 补拍 + 上一轮 polish 历史）

#### 9.3.1 final HAP（控制条 5 按钮）

| 文件 | 内容 | 尺寸 |
|---|---|---|
| `M1C-tablet-player-final.png` | 平板播放中 + OSD，5 按钮，contain | 2880x1920 |
| `M1C-tablet-more-sheet-final.png` | 平板 More sheet（测试片源/旋转屏幕/新事实文案） | 2880x1920 |
| `M1C-tablet-subtitle-dual-final.png` | 平板双字幕（VTT 副在上、SRT 主在下）+ 5 按钮控制条同帧（0:02 暂停，contain） | 2880x1920 |
| `M1C-tablet-ratio-4-3-final.png` | 4:3 画面窗口模式（日志 `video-fit=4:3 frame=1280x960`）+ OSD | 2880x1920 |
| `M1C-tablet-ratio-cover-final.png` | 填充模式（`video-fit=cover frame=1440x960`，FIT_CROP 铺满裁切）+ OSD | 2880x1920 |

#### 9.3.2 上一轮 polish 构建（历史；控制条 6 按钮）

| 文件 | 内容 | 尺寸 |
|---|---|---|
| `M1C-tablet-library.png` | 侧轨 + 6 项网格 + 继续观看 | 2880x1920 |
| `M1C-tablet-settings.png` | 平板设置页（新文案） | 2880x1920 |
| `M1C-tablet-player.png` | 平板播放页 ended + OSD（6 按钮），contain | 2880x1920 |
| `M1C-tablet-subtitle-sheet.png` | 平板字幕面板 | 2880x1920 |
| `M1C-tablet-subtitle-dual.png` | 平板双字幕 + 控制条同帧（6 按钮，暂停，contain） | 2880x1920 |
| `M1C-tablet-resume.png` | 平板续播 0:34/1:15 + OSD（6 按钮），contain | 2880x1920 |
| `M1C-tablet-ratio-sheet.png` | 画面比例面板（适应/填充/16:9/4:3/原始） | 2880x1920 |
| `M1C-tablet-ratio-16-9.png` | 16:9 画面窗口模式 + 双字幕/控制条；与 `M1C-tablet-subtitle-dual.png` **同帧**（SHA 相同） | 2880x1920 |
| `M1C-tablet-ratio-4-3.png` | 4:3 画面窗口模式（ended + OSD，6 按钮） | 2880x1920 |
| `M1C-tablet-ratio-cover.png` | 填充模式（FIT_CROP 铺满裁切）+ OSD（6 按钮） | 2880x1920 |
| `M1C-tablet-lockscreen.png` | 锁屏媒体卡片（原 notification 改名） | 2880x1920 |

### 9.4 foldable 5559（API 26；final HAP 补拍 + 上一轮 polish 历史）

#### 9.4.1 final HAP（控制条 5 按钮）

| 文件 | 内容 | 尺寸 |
|---|---|---|
| `M1C-foldable-player-final.png` | 展开态播放中 + OSD，5 按钮，contain | 2416x2210 |
| `M1C-foldable-more-sheet-final.png` | 展开态 More sheet（测试片源/旋转屏幕/新事实文案） | 2416x2210 |
| `M1C-foldable-subtitle-dual-final.png` | 展开态双字幕 + 5 按钮控制条同帧（0:01 暂停，contain） | 2416x2210 |

> `M1C-foldable-subtitle-dual-final.png` 于 07:07 从同一 final HAP 采集；本轮 5559 多次被 Telegram 抢占前台，未重拍该帧，保留原 final 采集。

#### 9.4.2 上一轮 polish 构建（历史；控制条 6 按钮）

| 文件 | 内容 | 尺寸 |
|---|---|---|
| `M1C-foldable-library.png` | 展开态媒体库（1 项 + 继续观看） | 2210x2416 |
| `M1C-foldable-settings.png` | 展开态设置页（新文案） | 2210x2416 |
| `M1C-foldable-player.png` | 展开态播放页 ended + OSD（6 按钮），contain | 2416x2210 |
| `M1C-foldable-subtitle-sheet.png` | 展开态字幕面板 | 2416x2210 |
| `M1C-foldable-subtitle-dual.png` | 展开态双字幕 + 控制条同帧（6 按钮，暂停，contain） | 2416x2210 |
| `M1C-foldable-lockscreen.png` | 锁屏媒体卡片（polish 轮，compact pill） | 2210x2416 |
| `M1C-foldable-lockscreen-card.png` | 锁屏媒体卡片（上一轮完整卡片，原 notification 改名） | 2210x2416 |
| `M1C-foldable-folded-player-ended.png` | 折叠态播放页 ended（上一轮） | 2444x1080 |

## 10. 证据文件 / 复现

- 证据目录：`docs/evidence/M1C/`
  - 构建相关：`entry/build/m1cfinal/build.log`、`sign.log`、`install.log`；证据副本 `logs/m1cfinal-build.log`、`logs/m1cfinal-sign.log`、`logs/m1cfinal-install.log`（clean 日志未保留，原因见 §6.2）
  - `logs/hap-sha256.txt`、`logs/source-manifest-sha256.txt`（final HAP/source）
  - `logs/devices.txt`、`logs/avsession-10001.txt`
  - `logs/flow-excerpts.txt`（上一轮）、`logs/flow-excerpts-polish.txt`（final polish，头部哈希/时间戳已修正）
  - `logs/m1cfinal-speed15.txt`、`logs/m1cfinal-resume.txt`、`logs/m1cfinal-dual.txt`、`logs/m1cfinal-background.txt`、`logs/m1cfinal-en.txt`、`logs/final-5555-en.txt`、`logs/m1cfinal-network-en.txt`、`logs/m1cfinal-network-zh.txt`
  - `logs/m1cfinal-osd-layout.txt`、`logs/m1cfinal-more-layout.txt`、`logs/m1cfinal-audio-layout.txt`、`logs/m1cfinal-ratio-layout.txt`、`logs/m1cfinal-lock-layout.txt`、`logs/m1cfinal-land-layout.txt`、`logs/m1cfinal-port-layout.txt`、`logs/m1cfinal-lib-continue-layout.txt`、`logs/m1cfinal-launch-5557-layout.txt`、`logs/m1cfinal-launch-5559-layout.txt`
  - `logs/hilog-5555.txt`、`logs/screenshot-dimensions.txt`、`logs/screenshots-sha256.txt`（59 张）
- 构建产物：`entry/build/m1cfinal/entry-default-unsigned.hap`、`entry-default-signed.hap`、`sign-m1cfinal.sh`、`cap-final.sh`
- 复现要点：
  1. `source scripts/env.sh`，`hvigorw clean` 后按 §2.2 构建并复制到 `entry/build/m1cfinal/`；
  2. 用 `sign-m1cfinal.sh` 重新签名（profile 会重新生成 UUID/时间，signed 哈希会变化；以 unsigned 源码哈希为准）；
  3. 安装到 5555/5557/5559，`aa start -a EntryAbility -b com.hy.player`；
  4. 5555 竖屏坐标适用于 1280x2832；5557/5559 需先 `uitest dumpLayout` 取当前 bounds；
  5. 锁屏：播放中 `uitest uiInput keyEvent Home` 后 `power-shell suspend/wakeup` 或电源键；模拟器上可能落到桌面/锁屏，通知中心未取得；
  6. 日志：`hilog -x -T PlayerPage,PlayerController,AvProbe,PlaybackSession,BackgroundTask,EntryAbility,AVSessionBridge`；
  7. 截图：`entry/build/m1cfinal/cap-final.sh <target> <name>`（`snapshot_display -t png` + `hdc file recv`）。

## 11. 边界与声明

- final polish 轮修改：`entry/src/main/ets/pages/PlayerPage.ets`（控制条移除旋转、More sheet 新增旋转入口与事实文案）、`entry/src/main/resources/base/element/string.json`、`entry/src/main/resources/en_US/element/string.json`（`network_placeholder_body`）。
- 上一轮 polish 已合入且本轮未改动的源码：`PlayerPage` 默认倍速/contain/比例入口/设置页文案，`AvPlayerEngine`/`PlayerController` 的 `setVideoScaleType` 透传。
- 未修改 `ROADMAP.md`、`EXECUTION_STATE.md`、engine 逻辑、字幕/媒体库/F6 业务语义。
- 仅新增/修改构建与证据产物：`entry/build/m1cfinal/**`、`docs/evidence/M1C/**`、`docs/evidence/screenshots/M1C/**`、本文件。
- 所有截图/日志/哈希来自实际设备与构建；未伪造设备、截图、命令结果或证据等级。E 级不写成 D/C；D/C 未验收，不签收。
