# M1Cv2 全功能集成 v2 证据

> 任务: 当前 HEAD（含 F1-F12/F8）集成构建、跨功能闭环、全设备截图矩阵与证据。
> 状态: **E 级 PASS_WITH_NOTES（模拟器；P1 可见修复已独立复核；残余 P1 见 §9）**。D/C（真机、2in1、OEM 通知/锁屏、音频焦点、8h soak、surface recovery、真实 NAS/DLNA、HDR/10-bit、最终锁页 UI 等）未验收，不签收。
> 日期: 2026-11-12
> 构建: `entry/build/m1cv2/`（clean build，signed `b9fb36d3…`）
> P1 可见修复构建（2026-11-13）: `entry/build/m1cv2p1/`（signed `5cf94be3…`；见 §2.3/§7.19/§10.2）；密码与凭据仅经环境变量提供，证据已脱敏。
> 设备口径: 5555 tablet API26 / 5557 foldable API26（展开 2210x2416）/ 5559 phone API26（后半段被 `com.telegram.haos` 抢占）/ 10001 phone **API24**（离线替代手机主流程，已注明）。
> 证据等级: E（模拟器真实构建/安装/交互/截图/日志）。不把 E 写成 D/C；不伪造设备或截图。
> 续接说明: 2026-11-12 完成后会话因 API ECONNRESET 中断；2026-11-13 恢复后核对 `entry/build/m1cv2` 产物哈希、44 张截图清单与本证据文档，未重做已完成步骤；所有结论仍基于中断前的真实设备输出。

## 1. 结论

- 当前源码 clean 构建成功（两次：初次 + 章节 fd 修复后），最终 `BUILD SUCCESSFUL in 1 min 21 s 173 ms`，0 ERROR；WARN 为既有 deprecated / `libcapability.so` 未验证提示。
- 最终 signed HAP `b9fb36d32b5f4136fa9b9757813d13d7578b0f24621b65c7ae6fa5facbd1b71e`（7,908,758 B）安装到 5555/5557/5559/10001，四台均 `install bundle successfully.`。
- 跨功能闭环在模拟器 E 级通过：媒体库导入/列表→播放→章节列表/跳转→A-B 循环→逐帧→字幕单/双/UTF-16→睡眠定时/保持亮屏→后台 AVSession/锁屏媒体控制→返回/继续观看/续播→画面比例→媒体信息→能力页；设置/主题/i18n/横屏/404 通过。
- 发现并修复一个真实集成阻塞：`FdChapterSource` 把 `fs.read` 的 `offset` 当作“相对当前指针”，实际为绝对偏移，导致媒体库 fd 源 MP4 章节解析从错误偏移读取（pre-fix `count=0`，debug `iso2@32`）。改为绝对偏移后 `CHAPTER parsed container=mp4 count=3`，章节列表/跳转复测通过。该修复已进入最终 clean build 与 signed HAP。
- 网络：DLNA 手动描述/Browse/播放（phone 10001，mock 8090）PASS；WebDAV mock Browse/播放（tablet 5555，已保存的 `F8_WebDAV` + mock 8091）PASS。phone 上 WebDAV 新增表单因键盘/滚动坐标自动化不稳定未完成保存，标 partial（不是产品错误；tablet 已跑通浏览/播放）。
- 隐私：最终 HAP 冷启动锁页在 secure window 下截图为全黑（符合预期），日志 `lock page shown` + `privacy mode=on`；`uitest` 注入被 secure window 阻止。私密项过滤实测：设为私密后媒体库变空，改回公开后恢复。最终锁页 UI 仍为 D（未重建诊断构建；F11 诊断构建证据保留）。
- 测试片清理：`chapter_demo.mp4/mkv` 已从生产 `resources/rawfile/` 移到 `docs/test-media/`，并移除 PlayerPage 的两个 rawfile 测试片入口；signed HAP 从 F10a 的 10,534,554 B 降到 7,908,758 B。章节回归通过“下载→系统 Picker 导入”测试文件完成（非 rawfile）。
- 无构建/运行时阻塞。未修改 ROADMAP；未签收 D/C。

## 2. 构建 / 签名 / 安装

### 2.1 源码基线与改动

工作目录仍无 `.git` 元数据，无法记录 commit SHA；以当前工作树为基线，记录源码清单哈希：

| 阶段 | 源码清单哈希（`find entry/src -type f -print0 \| sort -z \| xargs -0 sha256sum \| sha256sum`） |
|---|---|
| 清理/修复前 | `a90913f842ec89a8fa312f5aaca9cfc1054e12336907aa0edca6eac8ee76aad5` |
| 最终（清理 + fd 修复后） | `afc48ebd649f5c97dddf79097aff0399b11a73dca1c1fa2622e0b3de9f8a3caf` |
| 文案小修后（2026-11-13 12:04，`entry/build/m1cv2fix`） | `6de4897d05f27cd47920ba6bb097bbd319bda394fa546baa84a49014fe606907` |
| 并行 `m1cv2p1` worker 改动后（2026-11-13 13:02 复核） | `20d2b1167da92a9c0e17b186723d80f84fb25a1db626e01676b9efe822ab5049`（含并行改动，不代表本次文案小修基线） |

本轮源码改动（仅这些）：

1. `entry/src/main/resources/rawfile/chapter_demo.mp4`、`chapter_demo.mkv` → 移到 `docs/test-media/`（测试专用，不进入生产 HAP）。
2. `entry/src/main/ets/pages/PlayerPage.ets`：移除 `PlayerSources.chapterMp4()/chapterMkv()` 与 More sheet 的“章节 MP4/章节 MKV”测试片入口（这些入口引用已移除的 rawfile，保留会变成失效按钮）。
3. `entry/src/main/ets/features/player/PlaybackExtras.ets`：修复 `FdChapterSource.read()` 的 fd 偏移语义。`@ohos.file.fs` 的 `read options.offset` 是绝对文件偏移（pread 语义）；旧实现按“相对当前指针”传 `delta`，使 MP4 顶层 box 扫描从 16 字节前的位置读取，找不到 `moov`。改为传 `baseOffset + start` 绝对偏移；解析后仍由调用方 `lseek(fd, 0)`。
4. 未改 engine/播放语义、字幕、网络、媒体库、F6 session、ROADMAP。

2026-11-13 文案小修（独立产物 `entry/build/m1cv2fix/`）只改用户可见文案，未改功能逻辑：

- `entry/src/main/resources/base/element/string.json`、`entry/src/main/resources/en_US/element/string.json`：`settings_scope_note`、`about_note` 统一为“媒体库/文件导入/字幕/后台播放/网络来源（WebDAV/DLNA，实验功能，D/C 未验收）已实现；SMB/FTP 与投屏尚未实现，后续提供”；删除未使用的 `network_placeholder_body`、`network_coming_soon`。
- `entry/src/main/ets/pages/PlayerPage.ets`：More sheet 底部文案改为同一事实。
- 未改 engine、F8、F11、F12 逻辑；未改 HomePage（未发现“placeholder”注释）。

### 2.2 命令

```bash
cd E:/work/project/hy-player
source scripts/env.sh
hvigorw clean --no-daemon
hvigorw assembleHap --mode module -p product=default -p buildMode=debug --no-daemon
mkdir -p entry/build/m1cv2
cp entry/build/default/outputs/default/entry-default-unsigned.hap \
   entry/build/m1cv2/entry-default-unsigned.hap
# 独立签名目录：entry/build/m1cv2/sign-m1cv2.sh，SIGN_DIR=entry/build/m1cv2/signing
OHOS_SIGN_KEYSTORE_PWD=<redacted> bash entry/build/m1cv2/sign-m1cv2.sh \
  --unsigned entry/build/m1cv2/entry-default-unsigned.hap \
  --out entry/build/m1cv2/entry-default-signed.hap \
  --device-id <5555> --device-id <5557> --device-id <5559> --device-id <10001>
for t in 127.0.0.1:5555 127.0.0.1:5557 127.0.0.1:5559 127.0.0.1:10001; do
  hdc -t "$t" install -r entry/build/m1cv2/entry-default-signed.hap
done
```

### 2.3 产物

| 产物 | 大小 | SHA-256 | 说明 |
|---|---:|---|---|
| `entry/build/m1cv2/entry-default-unsigned.hap` | 7,819,438 B | `cc55b14f94ee999b498d9ede8be8e8753198224bfc1dab53d571ab0f2909b312` | 最终 clean build（fd 修复后），`BUILD SUCCESSFUL in 1 min 21 s 173 ms` |
| `entry/build/m1cv2/entry-default-signed.hap` | 7,908,758 B | `b9fb36d32b5f4136fa9b9757813d13d7578b0f24621b65c7ae6fa5facbd1b71e` | `verify-app success`；四台安装成功 |
| 修复前 unsigned（历史） | 7,820,285 B | `fb3edc5d1dc1669f064427949e1357f0c7ac5a83e618c2eebeeb3167fa2971a6` | 初次 clean build，用于复现 fd 章节问题 |
| 修复前 signed（历史） | 7,908,324 B | `2a158aa7e7418fb3ad5f3182ad00bc69206cf5c7f10fccdcf0947b23c5554b75` | 首次安装/复现用；最终以 `b9fb36d3` 为准 |

文案小修（2026-11-13）独立构建/签名产物：

| 产物 | 大小 | SHA-256 | 说明 |
|---|---:|---|---|
| `entry/build/m1cv2fix/entry-default-unsigned.hap` | 7,819,390 B | `7e5e03cb0ae46d3759ba51465d74dce81b814a5031114cb1333eef70a9a6dc07` | 增量构建 `BUILD SUCCESSFUL in 26 s 662 ms` |
| `entry/build/m1cv2fix/entry-default-signed.hap` | 7,909,218 B | `433fdb8fdeb3c0bcfc539b9c6f75acff41f6ff720e1e877db69f51e73010fba4` | `verify-app success`；安装到 10020/5557/5555 |

> 产物留存说明（2026-11-13 13:00 复核）：并行 `m1cv2p1` worker 在 12:57 左右执行 clean/重建，删除了 `entry/build/m1cv2fix/`。上表大小/哈希来自 12:05 实际签名并安装的产物，构建/签名/安装日志与 12:11-12:20 的 6 张截图均保留；当前源码仍包含本次文案改动（PlayerPage 已改为一处引用 `settings_scope_note`）。独立产物需在无并行 clean 时重建。

P1 可见修复（2026-11-13，`entry/build/m1cv2p1/`）独立构建/签名产物：

| 产物 | 大小 | SHA-256 | 说明 |
|---|---:|---|---|
| `entry/build/m1cv2p1/entry-default-unsigned.hap` | 7,829,262 B | `1ff8f55c09da2d0ac72c95d6b71116a5c8e5356dce6f6e7e4634caba76709602` | 源码改动后构建，`BUILD SUCCESSFUL in 40 s 473 ms`；日志 `entry/build/m1cv2p1/m1cv2p1-build.log` |
| `entry/build/m1cv2p1/entry-default-signed.hap` | 7,916,050 B | `5cf94be3e2b84ea4c38d03d822d21910dcb0d3bb5ce86ca085581afc9709a1ea` | `verify-app success`；安装到 10020/10055/10057，均 `install bundle successfully.`；日志同目录 `m1cv2p1-sign.log`、`m1cv2p1-install.log` |

- 源码清单哈希：修复前 `6de4897d05f27cd47920ba6bb097bbd319bda394fa546baa84a49014fe606907`，修复后 `20d2b1167da92a9c0e17b186723d80f84fb25a1db626e01676b9efe822ab5049`（`entry/build/m1cv2p1/source-manifest-hash-after.txt`）。
- 实测设备（`logs/m1cv2p1-devices.txt`）：phone 10020 1320x2232；tablet 10055 2880x1920；foldable 10057 展开 2210x2416。UDID 见该日志。
- 时间说明：signed HAP 13:04、p1 截图 13:07-13:34；`m1cv2p1-build.log` 为 13:32 的可复现构建日志，源码自 12:58 后未再改动。独立复核已确认 HAP 内含本轮新增文案/代码且源码清单哈希 `20d2b116…` 一致。

日志：

- `docs/evidence/M1Cv2/logs/m1cv2-clean.log`、`m1cv2-build.log`（初次）
- `docs/evidence/M1Cv2/logs/m1cv2-clean2.log`、`m1cv2-build2.log`（fd 修复后 clean build）
- `docs/evidence/M1Cv2/logs/m1cv2-sign.log`、`m1cv2-sign-final.log`
- `docs/evidence/M1Cv2/logs/m1cv2-install.log`、`m1cv2-install-final.log`
- 文案小修：`docs/evidence/M1Cv2/logs/m1cv2fix-copy-build.log`、`m1cv2fix-copy-sign.log`、`m1cv2fix-copy-install.log`
- `docs/evidence/M1Cv2/logs/source-manifest-hash.txt`、`source-manifest-hash-final.txt`
- 文案小修截图清单：`docs/evidence/M1Cv2/logs/screenshot-inventory-scope-fix.txt`

## 3. 设备 / API / 口径

| 设备 | 目标 | 型号/镜像 | API | 分辨率 | 本轮用途 |
|---|---|---|---|---|---|
| tablet | `127.0.0.1:5555` | MatePad Pro 13 AVD，HarmonyOS 7.0.0.107 | **26** | 2880x1920 | WebDAV mock Browse/播放、tablet 截图矩阵 |
| foldable | `127.0.0.1:5557` | Mate X7 AVD，HarmonyOS 7.0.0.107 | **26** | 展开 2210x2416（cover 1080x2444） | foldable 截图矩阵；用 `-foldedState open` 展开 |
| phone | `127.0.0.1:5559` | Mate 90 Pro AVD，HarmonyOS 7.0.0.107 | **26** | 1280x2832 | 章节/A-B/逐帧/睡眠截图与日志（前半段）；后半段被 `com.telegram.haos` 抢占 |
| phone 离线替代 | `127.0.0.1:10001` | Mate 80 Pro AVD，HarmonyOS 6.1.0.126 | **24** | 1280x2832 | 手机主流程、字幕、后台、续播、网络 DLNA、隐私、设置、能力页；已注明 API24 |

设备原始信息/UDID：`docs/evidence/M1Cv2/logs/devices.txt`、`device-udids.txt`、`device-screens.txt`。

口径说明：

- 5559 在 17:15 左右被并行 worker 的 `com.telegram.haos` 抢到前台；此后 5559 截图不再使用，手机主流程改到 10001 API24。5559 的章节/A-B/逐帧证据均来自最终 HAP 且发生在抢占前。
- 10001 的旧应用锁状态在取证后通过 `bm clean -n com.hy.player -d` 清除，以继续手机流程；清除前已保存最终 HAP 锁页全黑截图与日志。清理后重新导入示例视频/章节测试片。
- 5557 只验证展开态；折叠 cover 态本轮未重测。

文案小修复拍设备（2026-11-13 12:04-12:20，AVD/端口/UDID/分辨率均实测）：

- phone：`M0_Phone_Land` / `127.0.0.1:10020` / UDID 前 8 位 `454D5505`（AVD uuid `cb6b661d`）/ 1320x2232。
- tablet：`M0_Tablet` / `127.0.0.1:5557`（自动分配；10055 当时 Offline）/ UDID 前 8 位 `454D5505`（AVD uuid `3f881ad5`）/ 2880x1920。
- foldable：`M0_Foldable` / `127.0.0.1:5555`（自动分配；10057 当时 Offline），展开态 / UDID 前 8 位 `454D5505`（AVD uuid `e8b98297`）/ 截图 2210x2416（RenderService 报 2416x2210）。
- 启动方式：`Emulator.exe -start <AVD>`（foldable 另用 `-foldedState open` 展开）；未使用 `Emulator -rotation`。所有 AVD 的 UDID 前 8 位相同，因此同时记录 AVD uuid 段用于区分。

## 4. 跨功能闭环结果

| # | 步骤 | 结果 | 证据 |
|---:|---|---|---|
| 1 | 媒体库导入/列表 | PASS：系统 Picker 导入 `chapter_demo.mp4`（先经浏览器下载到“下载管理器”），`完成 1 · 失败 0 · 跳过 0`；内置示例视频导入 `sample import done kind=video bytes=1553304` | 5559 导入后 `共 1 项`；10001 `共 1 项`；`M1Cv2-phone24-library-continue.png`、`M1Cv2-tablet-library.png`、`M1Cv2-foldable-library.png` |
| 2 | 列表→播放 | PASS：库项点击后 `PlayerController: open item` → `prepared` → `first frame`；章节片 320x180/30s，示例片 75s | 日志 §5；`M1Cv2-phone24-player.png`、`M1Cv2-tablet-player.png`、`M1Cv2-foldable-player.png`（5559 未取得 player 截图，Telegram 抢占前只采到章节/A-B/逐帧） |
| 3 | 章节列表/跳转 | PASS（MP4，5559）：`CHAPTER parsed container=mp4 count=3`，中文标题“第一章/第二章/第三章”；点击第 2 章 `ACTION chapter select index=0 start=0`、`ACTION chapter jump index=1 start=10000` → `ACTION seek 10000ms reason=chapter` | `M1Cv2-phone5559-chapters.png`；日志 §5.2 |
| 4 | A-B 循环 | PASS（5559）：`AB set A=10000ms`、B 点过早拒绝、`AB set B=30000ms`、`AB loop position=30000ms >= B=30000ms -> seek A=10000ms`、`AB loop at ended -> replay from A=10000ms`，随后 `engine state=playing` | `M1Cv2-phone5559-ab-markers.png`、`M1Cv2-phone24-ab.png`（A 点面板）、`M1Cv2-foldable-ab.png`（A 点/拒绝）；日志 §5.2 |
| 5 | 逐帧 | PASS（5559，C/P1 精度）：暂停态 `FRAME step dir=1/1/-1 fps=15 stepMs=67`，`inFlight=true` 串行化，seekDone 后再发下一步；帧号“≈ 第 N 帧” | `M1Cv2-phone5559-frame-step.png`；日志 §5.2 |
| 6 | 字幕单/双/UTF-16 | PASS：`PARSE target=0 file=subtitle_demo.srt encoding=utf-8 cues=2`；`subtitle_utf16le.vtt encoding=utf-16le cues=1`；双字幕 `PARSE target=1 file=subtitle_secondary.vtt`，`SUB CUE primary="UTF-16LE 编码字幕…" secondary="Secondary subtitle: VTT NOTE…"` | `M1Cv2-phone24-subtitle-dual.png`、`M1Cv2-tablet-subtitle-dual.png`、`M1Cv2-foldable-subtitle-dual.png`；日志 §5.3 |
| 7 | 睡眠定时/保持亮屏 | PASS：`SLEEP start minutes=15 source=preset deadlineUptimeMs=…`、`SLEEP cancel reason=user`；`ACTION keep-screen=false/true`、`KEEP-SCREEN want=true/false` | `M1Cv2-phone24-sleep-timer.png`；日志 §5.4 |
| 8 | 后台 AVSession/通知控制 | PASS：Home 后 `Ability onBackground`/`app background`，心跳 `bg=true task=running`；`hidumper -s AVSessionService -show_session_info` Count=1、active、type=video、tag=hyplayer.video、bundle=com.hy.player；锁屏媒体卡点击触发 `AVSession command received: play/pause` | `M1Cv2-phone24-lockscreen-media.png`；`logs/background-10001.txt`、`logs/avsession-10001.txt` |
| 9 | 返回→继续观看→续播 | PASS：播放到 30.5s 返回，媒体库出现“继续观看”；重开 `open item start=30517ms` → `seek(30517, SEEK_CLOSEST) reason=resume-position` → `seekDone actual=30517ms` | `M1Cv2-phone24-library-continue.png`、`M1Cv2-phone24-resume.png`；`logs/resume-10001.txt` |
| 10 | 画面比例 | PASS：比例面板“适应/填充/16:9/4:3/原始”；填充 `videoScaleType=1`；4:3 截图画面窗口变化 | `M1Cv2-phone24-ratio-4-3.png`、`M1Cv2-phone24-ratio-cover.png` |
| 11 | 媒体信息 | PASS：`MEDIA-INFO open rows=20`，显示源/分辨率/时长/轨道/编码/帧率/码率/音频/HDR/路径脱敏/解码/引擎；未知字段显示“未知” | `M1Cv2-phone24-media-info.png`；日志 §5.5 |
| 12 | 能力页（设置→关于→解码能力） | PASS：phone/tablet/foldable 均打开 `Decoder capability` 页，显示 4K/4K60/AV1/10-bit HEVC/HDR/API/Secure API/解码器条目；未提供字段显示 unknown | `M1Cv2-phone24-capability.png`、`M1Cv2-tablet-capability.png`、`M1Cv2-foldable-capability.png` |
| 13 | 网络 DLNA 手动描述/Browse/播放 | PASS（phone 10001）：手动 URL `http://127.0.0.1:8090/desc.xml` 添加“F8 Mock MediaServer”；Browse Root 显示 `sample_video_75s.mp4`；播放 `PAGE open title=sample_video_75s.mp4 source=http://127.0.0.1:8090/media/sample_video_75s.mp4` | `M1Cv2-phone24-network-dlna-browse.png`、`M1Cv2-phone24-network-dlna-play.png`；`logs/f8-mock-server-excerpt.txt` |
| 14 | 网络 WebDAV mock Browse/播放 | PASS（tablet 5555）：已保存 `F8_WebDAV` 浏览根目录→电影→`sample_video_75s.mp4`；`PAGE open … source=http://127.0.0.1:52106/m/sample_video_75s.mp4`；mock 日志 `PROPFIND /dav/ 207`、`PROPFIND /dav/Movies/ 207`、`GET … 206` | `M1Cv2-tablet-network-webdav.png`、`M1Cv2-tablet-network-webdav-play.png`；`logs/tablet-webdav-play.txt` |
| 15 | 隐私：PIN 锁/secure window | PASS（最终 HAP，10001）：冷启动锁页，`PrivacyLock: lock loaded enabled=true`、`PrivacyLockPage: lock page shown`、`PrivacyWindow: privacy mode=on`；`snapshot_display` 全黑（仅状态栏/手势条），`uitest` 注入不产生 PIN 事件 | `M1Cv2-phone24-privacy-lock-final.png`；`logs/privacy-lock-final-10001.txt` |
| 16 | 隐私：私密项过滤 | PASS（10001）：媒体库长按→Private，库变为空（“Your library is empty”）；私密项页显示该项与“Make public”；改回公开后库恢复 | `M1Cv2-phone24-privacy-filtered-library.png`、`M1Cv2-phone24-privacy-private-items.png` |
| 17 | 设置/主题/i18n | PASS：浅色/深色切换；English 即时生效（`SetLocale language tag: en-US`）；设置/网络/能力页英文显示；随后切回中文。2026-11-13 文案小修后重拍中英文设置页，scope note 已为事实文案 | `M1Cv2-phone24-settings.png`、`M1Cv2-phone24-settings-dark.png`、`M1Cv2-phone24-settings-en.png`、`M1Cv2-tablet-settings.png`、`M1Cv2-foldable-settings.png`；`fix/M1Cv2-phone10020-settings-scope-fix.png`、`fix/M1Cv2-phone10020-settings-en-scope-fix.png`、`fix/M1Cv2-tablet5557-settings-scope-fix.png`、`fix/M1Cv2-foldable5555-settings-scope-fix.png` |
| 18 | 横屏 | PASS：Player More→旋转屏幕，`ORIENTATION applied=LANDSCAPE` → `WINDOW size=809x366 landscape`；截图 2832x1280；再切回 PORTRAIT | `M1Cv2-phone24-player-landscape.png` |
| 19 | 404 错误态 | PASS：More→错误源 404，`STATE error: show opaque error card`、`on(error) code=5411007 stage=prepare`；错误卡“播放失败/重试/返回” | `M1Cv2-phone24-error-404.png` |
| 20 | 无重复 session | PASS：后台期间 AVSessionService Count=1；未观察到第二个 session | `logs/avsession-10001.txt` |
| 21 | 网络能力文案事实化（2026-11-13 文案小修） | PASS：设置页 scope note、关于页 note 与 Player More sheet 底部统一为“媒体库/文件导入/字幕/后台播放/网络来源（WebDAV/DLNA，实验功能，D/C 未验收）已实现；SMB/FTP 与投屏尚未实现，后续提供”；中英文设置页与 phone More sheet 截图确认；删除未使用的 `network_placeholder_body`/`network_coming_soon`。文案只陈述能力状态，不构成 D/C 验收 | `fix/M1Cv2-phone10020-settings-scope-fix.png`、`fix/M1Cv2-phone10020-settings-en-scope-fix.png`、`fix/M1Cv2-tablet5557-settings-scope-fix.png`、`fix/M1Cv2-foldable5555-settings-scope-fix.png`、`fix/M1Cv2-phone10020-more-sheet-scope-fix.png`、`fix/M1Cv2-phone10020-settings-about-scope-fix.png`；`logs/screenshot-inventory-scope-fix.txt` |

## 5. 关键日志

### 5.1 构建/安装

```text
> hvigor BUILD SUCCESSFUL in 1 min 4 s 924 ms      # 初次 clean build
> hvigor BUILD SUCCESSFUL in 1 min 21 s 173 ms     # fd 修复后 clean build
verify-app success
Signed HAP: entry/build/m1cv2/entry-default-signed.hap
b9fb36d32b5f4136fa9b9757813d13d7578b0f24621b65c7ae6fa5facbd1b71e *entry/build/m1cv2/entry-default-signed.hap
5555/5557/5559/10001: install bundle successfully. / AppMod finish
```

### 5.2 章节 / A-B / 逐帧（5559，最终 HAP；完整摘录见 `logs/phone5559-chapter-ab-frame.txt`）

```text
# pre-fix（2a158aa7）
16:54:09.889 PlayerPage: CHAPTER parsed container=mp4 count=0 reason=当前源没有章节信息（MP4 未找到 moov） debug=ftyp@0/32;iso2@32/1769172845;
# post-fix（b9fb36d3）
17:01:50.797 PlayerPage: CHAPTER parsed container=mp4 count=3 reason=已解析 3 个章节 debug=ftyp@0/32;free@32/8;mdat@40/1879435;moov@1879475/14006;
17:04:11.885 PlayerPage: ACTION chapter select index=0 start=0
17:05:17.319 PlayerPage: ACTION chapter jump index=1 delta=1 start=10000
17:05:17.319 PlayerPage: ACTION seek 10000ms reason=chapter
17:05:50.950 PlayerPage: AB set A=10000ms b=-1
17:05:52.630 PlayerPage: AB set-B rejected: B 点需在 A 点之后至少 0.5 秒
17:07:52.051 PlayerPage: AB set B=30000ms a=10000
17:11:29.113 PlayerPage: AB loop position=30000ms >= B=30000ms -> seek A=10000ms
17:11:29.260 PlayerPage: AB loop at ended -> replay from A=10000ms
17:14:08.818 PlayerPage: FRAME step dir=1 fps=15 fromTrack=true stepMs=67 target=10700 approximate=true inFlight=true gen=1
17:14:09.450 AvProbe: seekDone requested=10700ms actual=10800ms state=paused
17:14:09.609 PlayerPage: FRAME step dir=1 fps=15 fromTrack=true stepMs=67 target=10767 approximate=true inFlight=true gen=2
17:14:10.210 AvProbe: seekDone requested=10767ms actual=10767ms state=paused
17:14:10.713 PlayerPage: FRAME step dir=-1 fps=15 fromTrack=true stepMs=67 target=10700 approximate=true inFlight=true gen=3
17:14:11.330 AvProbe: seekDone requested=10700ms actual=10700ms state=paused
```

### 5.3 字幕（10001 API24）

```text
17:23:59.106 Subtitles: PARSE target=0 file=subtitle_demo.srt format=srt encoding=utf-8 cues=2 bytes=243 ms=13
17:24:33.289 Subtitles: PARSE target=0 file=subtitle_utf16le.vtt format=vtt encoding=utf-16le cues=1 bytes=140 ms=18
17:26:12.399 Subtitles: PARSE target=1 file=subtitle_secondary.vtt format=vtt encoding=utf-8 cues=2 bytes=327 ms=1
17:26:48.390 PlayerPage: SUB CUE primary="UTF-16LE 编码字幕：BOM 识别正常，可作为副字幕。" secondary=""
17:26:48.518 PlayerPage: SUB CUE primary="UTF-16LE 编码字幕：BOM 识别正常，可作为副字幕。" secondary="Secondary subtitle: VTT NOTE, STYLE and cue sett…"
# tablet 5555
18:33:41.386 Subtitles: PARSE target=1 file=subtitle_secondary.vtt format=vtt encoding=utf-8 cues=2 bytes=327 ms=4
18:34:33.455 PlayerPage: SUB CUE primary="主字幕：SRT 解析、换行与描边显示正常。" secondary="UTF-16LE 编码字幕：BOM 识别正常，可作为副字幕。"
# foldable 5557
18:23:57.888 PlayerPage: SUB CUE primary="第二句：双字幕上下排列，不应重叠。 This is the primary subtitle l…" secondary="副字幕：VTT 时间轴与主字幕重叠显示。"
```

### 5.4 睡眠 / 保持亮屏 / 后台 / AVSession / 续播（10001）

```text
17:29:21.557 PlayerPage: SLEEP start minutes=15 source=preset deadlineUptimeMs=26287849
17:29:55.326 PlayerPage: SLEEP cancel reason=user
17:31:02.379 PlayerPage: ACTION keep-screen=false
17:31:02.380 PlayerPage: TOAST 已关闭保持亮屏
17:33:26.696 PlayerPage: ACTION keep-screen=true
17:41:06.531 EntryAbility: Ability onBackground
17:41:06.531 PlaybackSession: app background
17:41:10.444 PlaybackSession: heartbeat state=playing pos=4904ms dur=75000ms speed=1 tracks=2 audio=true userPaused=false focus=none bg=true task=running
17:45:28.808 PlaybackSession: AVSession command received: play
17:45:33.158 PlaybackSession: AVSession command received: pause
17:53:03.557 PlayerController: open item id=mmwdc7rmucyh start=30517ms source=fd:40 off=0 len=1553304
17:53:04.015 AvProbe: seek(30517, SEEK_CLOSEST) from=0ms duration=75000ms reason=resume-position
17:53:04.150 AvProbe: seekDone requested=30517ms actual=30517ms state=prepared
```

AVSession 系统侧（`hidumper -s AVSessionService -a '-show_session_info'`）：

```text
Count : 1
is active : true
session type : video
session tag : hyplayer.video
bundle name : com.hy.player
ability name : EntryAbility
```

### 5.5 媒体信息 / 比例 / 404

```text
17:33:30.153 PlayerPage: MEDIA-INFO open rows=20
17:35:20.521 AvProbe: videoScaleType=1          # 填充
18:19:08.944 PlayerPage: STATE error: show opaque error card
18:19:08.953 AvProbe: on(error) code=5411007 stage=prepare message=IO Resource Not Found: NET_ERR-server-IO error, IO resource not found
```

### 5.6 网络 mock

```text
dlna "GET /desc.xml HTTP/1.1" 200 -
dlna "POST /ctl HTTP/1.1" 200 -
dlna SOAP 200 object=0 start=0 returned=4 total=4
dlna "GET /media/sample_video_75s.mp4 HTTP/1.1" 206 -
webdav "PROPFIND /dav/ HTTP/1.1" 207 -
webdav PROPFIND 207 /dav/ items=4
webdav "PROPFIND /dav/Movies/ HTTP/1.1" 207 -
webdav PROPFIND 207 /dav/Movies/ items=3
webdav "HEAD /dav/Movies/sample_video_75s.mp4 HTTP/1.1" 200 -
webdav "GET /dav/Movies/sample_video_75s.mp4 HTTP/1.1" 206 -
```

播放侧：

```text
# DLNA (phone 10001)
PAGE open title=sample_video_75s.mp4 source=http://127.0.0.1:8090/media/sample_video_75s.mp4
AvProbe: prepared duration=75000ms video=320x180
# WebDAV (tablet 5555)
PAGE open title=sample_video_75s.mp4 source=http://127.0.0.1:52106/m/sample_video_75s.mp4
AvProbe: prepared duration=75000ms video=320x180
```

### 5.7 隐私

```text
17:13:05.042 PrivacyLock: lock loaded enabled=true failCount=0
17:13:05.675 PrivacyWindow: window privacy mode=on
17:13:06.101 PrivacyLockPage: lock page shown
17:13:06.511 PrivacyWindow: privacy mode=on
```

最终 HAP 锁页截图 `M1Cv2-phone24-privacy-lock-final.png` 为全黑（状态栏/手势条除外），符合 secure window 预期；`uitest uiInput click` 未产生 PIN 事件（注入被阻止）。

## 6. 截图矩阵

目录：`docs/evidence/screenshots/M1Cv2/`（44 张，均为设备原始截图；`snapshot_display -t png` 后 `hdc file recv`，未裁剪/拼接）。尺寸/字节/SHA-256 全量清单：`docs/evidence/M1Cv2/logs/screenshot-inventory.txt`。

| 形态/设备 | home/library | player | chapters | A-B | subtitle | settings | network | privacy | capability |
|---|---|---|---|---|---|---|---|---|---|
| phone 10001 API24 | `M1Cv2-phone24-library-continue.png` | `M1Cv2-phone24-player.png`、`M1Cv2-phone24-player-landscape.png` | 见 5559 | `M1Cv2-phone24-ab.png` | `M1Cv2-phone24-subtitle-dual.png` | `M1Cv2-phone24-settings{,-dark,-en}.png` | `M1Cv2-phone24-network{,-dlna-browse,-dlna-play}.png` | `M1Cv2-phone24-privacy-{lock-final,private-items,filtered-library}.png` | `M1Cv2-phone24-capability.png` |
| phone 5559 API26 | — | 未取得（Telegram 抢占） | `M1Cv2-phone5559-chapters.png` | `M1Cv2-phone5559-ab-markers.png` | — | — | — | — | — |
| tablet 5555 API26 | `M1Cv2-tablet-library.png` | `M1Cv2-tablet-player.png` | `M1Cv2-tablet-chapters.png`（降级） | 未单独截图（面板在会话中打开过；A-B 循环证据在 5559） | `M1Cv2-tablet-subtitle-dual.png` | `M1Cv2-tablet-settings{,-privacy}.png` | `M1Cv2-tablet-network{,-webdav,-webdav-play}.png` | settings-privacy 图 | `M1Cv2-tablet-capability.png` |
| foldable 5557 API26（展开） | `M1Cv2-foldable-library.png` | `M1Cv2-foldable-player.png` | `M1Cv2-foldable-chapters.png`（降级） | `M1Cv2-foldable-ab.png` | `M1Cv2-foldable-subtitle-dual.png`（无效：仅彩条，未显示字幕；待重拍） | `M1Cv2-foldable-settings{,-privacy}.png` | `M1Cv2-foldable-network.png` | settings-privacy 图 | `M1Cv2-foldable-capability.png` |

其他关键图：`M1Cv2-phone24-media-info.png`、`M1Cv2-phone24-ratio-4-3.png`、`M1Cv2-phone24-ratio-cover.png`、`M1Cv2-phone24-sleep-timer.png`、`M1Cv2-phone24-resume.png`、`M1Cv2-phone24-error-404.png`、`M1Cv2-phone24-lockscreen-media.png`、`M1Cv2-phone5559-frame-step.png`。

文案小修复拍（2026-11-13，6 张，位于 `fix/` 子目录，未计入上表 44 张）：phone 10020 设置页中文/英文、phone 10020 设置页“关于”区（about_note）、tablet 5557 设置页、foldable 5555 设置页、phone 10020 More sheet。尺寸/字节/SHA-256 见 `logs/screenshot-inventory-scope-fix.txt`。

## 7. 失败 / 回归 / 观察

1. **章节 fd 解析偏移（已修复，集成阻塞）**：pre-fix 媒体库 fd 源 `CHAPTER parsed count=0`，debug `iso2@32`；根因是 `fs.read options.offset` 绝对语义被当成相对指针。修复后 `count=3`，章节列表/跳转复测通过。最终 clean build/signed HAP 已包含修复。
2. **设置页网络文案（2026-11-13 已修复，原 P1）**：原 `settings_scope_note`/`about_note` 称网络未实现，与已实现的网络来源矛盾。已改为“媒体库、文件导入、字幕、后台播放与网络来源（WebDAV/DLNA，实验功能，D/C 未验收）已实现；SMB/FTP 与投屏尚未实现，后续提供”，中英文同步；PlayerPage More sheet 底部改为同一事实；删除未使用的 `network_placeholder_body`/`network_coming_soon`。独立构建/签名产物 `entry/build/m1cv2fix/entry-default-signed.hap`（SHA-256 `433fdb8fdeb3c0bcfc539b9c6f75acff41f6ff720e1e877db69f51e73010fba4`），安装到 phone 10020、tablet 5557、foldable 5555 并重拍 6 张截图（含 about_note 区域）。该修复只改文案，不改变 D/C 未验收结论。
3. **媒体信息“容器 未知”（观察/P1）**：内置示例视频导入后媒体信息显示 `容器 未知`，但播放/轨道/分辨率正常；容器按文件名推断，示例导入的沙箱文件名可能不含扩展名。未改代码。
4. **WebDAV 新增表单（phone 自动化 partial）**：phone 10001 上 WebDAV 新增表单可打开，但键盘弹出导致表单滚动/坐标漂移，自动填充多次串写，未完成保存。tablet 5555 使用已保存的 `F8_WebDAV` 完成 Browse/播放，mock 日志确认 PROPFIND/HEAD/GET 成功；因此 WebDAV 产品链路 E 通过，phone 新增表单交互未完整自动化，标 partial。
5. **5559 设备竞争**：17:15 后 `com.telegram.haos` 抢占前台，5559 后续截图/交互不可用；手机主流程改用 10001 API24。5559 的章节/A-B/逐帧证据在抢占前采集；未用 Telegram 画面冒充证据。
6. **tablet/foldable 章节列表未取得**：两设备使用内置示例视频（无 `chpl`），章节区显示“当前源没有章节信息（MP4 未发现 chpl 章节）”，属正确降级；真实 3 章列表/跳转在 5559 用导入的 `chapter_demo.mp4` 验证。tablet/foldable 未重新导入章节测试片（P1）。
7. **foldable 折叠态未覆盖**：仅展开 2210x2416；cover 1080x2444/半折未重测。
8. **隐私最终锁页 UI 为 D**：最终 HAP secure window 使截图为全黑且阻止注入；本轮未重建诊断构建（`PRIVACY_WINDOW_ENABLED=false`）来拍锁页 UI，保留 F11 诊断构建证据。服务层锁页/隐私模式日志为 E。
9. **通知中心未取得**：使用锁屏媒体卡验证播放/暂停命令；未取得通知中心面板（模拟器限制，同前轮）。
10. **比例 4:3 日志**：4:3 选择后日志仍为 `videoScaleType=2`（按窗口预设调整），填充为 `videoScaleType=1`；截图确认画面窗口变化。
11. **A-B 手机 10001 截图**：`M1Cv2-phone24-ab.png` 只显示 A 点（1:11，接近片尾），B 未设；完整 A-B 设点/循环/ended 重播证据在 5559（`logs/phone5559-chapter-ab-frame.txt`）。
12. **10001 应用数据清理**：为继续手机流程，取证后执行 `bm clean -n com.hy.player -d` 清除了旧应用锁与库；随后重新导入示例视频/章节测试片。锁页证据已在清理前保存。
13. **mock/测试片路径**：`chapter_demo.mp4/mkv` 已移出生产 rawfile；章节回归使用浏览器下载到“下载管理器”后经系统 Picker 导入，未走 rawfile。
14. **HAP 体积**：signed HAP 从 F10a 的 10,534,554 B 降到 7,908,758 B（移除两张测试片 + 入口）。
15. **tablet/foldable 截图来自已安装最终 HAP**；10001 也是最终 HAP，但 API24。未把 5559 抢占后的画面写入证据。
16. **tablet A-B 未单独截图**：tablet 播放设置面板曾打开，但未在滚动到章节前保存 A-B 区截图；`M1Cv2-tablet-chapters.png` 是帧步进/章节/睡眠区。A-B 设点/循环证据在 5559，foldable 有 A 点面板截图。
17. **并行 worker 覆盖工作树（2026-11-13 12:50 后）**：另一 `m1cv2p1` worker 修改了 `AvPlayerEngine.ets`、`PlaybackExtras.ets`、`SettingsPage.ets`、`NetworkView.ets`、`PlayerPage.ets` 与资源文件，并 clean 删除 `entry/build/`。本次文案改动仍在最终源码中（`settings_scope_note`/`about_note` 事实文案、`network_placeholder_body`/`network_coming_soon` 已删除、Player More sheet 引用 `settings_scope_note`），但 `entry/build/m1cv2fix/` 独立 HAP 已被删除；文案截图/日志保留。该并行改动不在本次小修范围内，未审阅、未签收。
18. **文案修复独立复核（2026-11-13）**：`PASS_WITH_NOTES`，无阻塞；唯一签收硬门槛（网络已实现文案矛盾）解除。复核确认 base/en `settings_scope_note`/`about_note` 事实一致、More sheet 底部同事实、旧 key `network_placeholder_body`/`network_coming_soon` 在源码与 HAP 中 0 残留；signed HAP `433fdb8f…`、6 张 fix 截图时间晚于签名/安装，视觉无溢出。保留 P1：More sheet 整体仍为硬编码中文（英文 locale 下显示中文）；`shell_scope_note` 等旧资源键含过期表述但 0 引用。该复核只解除文案门槛，不改变其他 P1 与 D/C 结论。
19. **可见 P1 修复结果（2026-11-13，本轮 worker，E 级；独立复核 PASS_WITH_NOTES）**：源码改动与 §7.17 记录的是同一批 `m1cv2p1` 工作树。独立构建/签名 `entry/build/m1cv2p1/entry-default-signed.hap`（`5cf94be3…`），安装 10020/10055/10057 并实测：
   - **404 错误卡回退（resolved）**：`AvPlayerEngine.createAndReportError` 记录 `lastErrorAtMs`；收到 5400102 且 5s 内已有非 5400102 具体错误时只记日志并 return。`onPlayerError` 也记录时间戳；打开新源/reset 时清空。实测 More→404 源等待 2s，错误卡为“播放失败 / 媒体资源不存在（404）”，无“播放器状态不允许该操作”。**实际日志顺序为 5400102（13:33:29.860）先于 5411007（13:33:29.862）**；本轮由 PlayerPage 的 concrete-event 回退保留 5411007，引擎“generic error suppressed”分支未被本次顺序触发/实测（代码存在，反向顺序未覆盖）。日志 `logs/m1cv2p1-error-404.txt`，截图 `p1/M1Cv2p1-phone10020-error-404.png`。
   - **章节 sheet 顶部裁切（resolved）**：sheet 复用 `Scroller`，`openSheet` 后 30ms 重置到顶部（关闭/销毁时清 timer），内容顶部 padding 10vp。先滚动、关闭、再打开“播放设置”，首屏“章节/已解析 3 个章节/刷新”完整可见；截图 `p1/M1Cv2p1-phone10020-playback-settings-top.png`。
   - **More sheet 英文本地化（resolved）**：moreSheetBody 的可见/无障碍文案改为 `more_*`/`player_sheet_more_title` 资源，base+en_US 同步；测试片源保留（既有测试入口，未新增后门），英文标签为 Local sample/HTTP MP4/HLS/404 source；footer 直接引用 `settings_scope_note`。英文 locale 下 More/Close/全部条目/底部事实均为英文，截图 `p1/M1Cv2p1-phone10020-more-sheet-en.png`。
   - **网络页文案/布局（resolved）**：network UI 不再出现 G-E* 内部 gate ID；文案改为“实验功能，仅模拟器验证 / 真实设备、局域网发现、认证服务器与性能未验收 / SMB/FTP 与投屏暂未支持”。DLNA 标题独占一行（最多 2 行），按钮移到下一行并等宽，卡片底部 padding 18vp、页面底部 padding 120vp。手机英文/平板中文/折叠中文截图见 §10.2。`logs/m1cv2p1-copy-checks.txt` 记录 0 gate ID、0 旧 key。
   - **设置页字幕区（resolved）**：由整宽说明块改为 `settingRow` 左标题/说明 + 右侧“在播放页调节 / Adjust in player”44vp 状态，无溢出；截图 `p1/M1Cv2p1-phone10020-settings-subtitle-en.png`、`p1/M1Cv2p1-tablet10055-settings-subtitle-zh.png`。
   - **媒体信息容器（resolved）**：`containerLabel` 回退顺序 rawfile/fileName/spec.title/URL path/title；无扩展名显示“未知（文件名无扩展名）”。实测 chapter_demo 媒体信息显示“MP4（按文件名推断）”，截图 `p1/M1Cv2p1-phone10020-media-info.png`。
   - **foldable 双字幕证据（resolved）**：`p1/M1Cv2p1-foldable10057-subtitle-dual.png` 在暂停 0:03 时同时显示主字幕 SRT 两行与副字幕 VTT，非纯彩条；cue 日志 `logs/m1cv2p1-subtitle-cue.txt`。
   - **旧资源 key 清理（resolved）**：`shell_scope_note`、`shell_files_placeholder(_body)`、`shell_library_placeholder(_body)`、`network_placeholder_title` 在源码/资源 0 引用后从 base+en_US 删除；`subtitle_placeholder` 重命名为 `subtitle_status_player`。`logs/m1cv2p1-copy-checks.txt`。
   - **未改**：D/C 结论、build-profile/签名/权限/门禁默认值；`about_licenses_gate` 中的 G-E2/E3/E4 属于许可证合规声明，非网络页 gate 文案，本轮未改。此条为 worker 自检，未替代独立复核。

## 8. D/C 未验收（不宣称）

- 真机（phone/tablet/foldable）安装、触控手感、读屏、硬解/HDR、OEM 通知/锁屏样式。
- 2in1 设备（无实例/镜像）。
- 音频焦点真实事件（来电、其他应用抢占、DUCK/MUTE/UNDUCK）。
- 8h 后台 soak、长期功耗/发热、API20-23 后台策略。
- surface recovery 实机触发与 ERROR 重试全链路。
- 内嵌字幕轨 `selectTrack`、字幕 offset 视觉、PGS/VobSub 位图字幕。
- 帧精度（本轮仍为估算/最近帧，C/P1）。
- MKV 章节运行验证（本轮只实测 MP4 `chpl`）；MP4 `tref/chap` 章节轨、sidecar/手动章节、远程 Range 章节。
- 真实 NAS/WebDAV 认证服务器、DLNA 真实设备/组播发现、SMB/FTP/投屏。
- 隐私最终锁页 UI（诊断构建）、应用锁 30s 后台策略的 UI 级复测、secure window 在真机上的行为。
- foldable cover/半折、phone 横屏下的库/设置/网络/能力页（本轮只验证播放页横屏）。
- 通知中心面板、系统媒体卡 prev/next。

## 9. P1 清单

- MKV 章节解析运行验证；章节 sidecar/手动入口；MP4 `tref/chap`；远程 Range 章节。
- 帧步进精度（AVPlayer 最近帧，帧号估算）；连续 100 步/帧率异常源。
- 内嵌字幕轨选择；字幕 offset 视觉；PGS/VobSub；UTF-32 提示。
- 网络：phone WebDAV 新增表单自动化/凭据持久化；真实 WebDAV/DLNA；自动 SSDP；SMB/FTP/投屏。
- ~~network 页内部 gate ID 文案与 DLNA 标题换行/底部裁切。~~ 2026-11-13 resolved（§7.19）；截图 `p1/M1Cv2p1-phone10020-network-en.png`、`p1/M1Cv2p1-tablet10055-network-zh.png`、`p1/M1Cv2p1-foldable10057-network-zh.png`。
- 隐私：最终 HAP 锁页 UI（诊断构建）、应用锁后台策略 UI、私密项加密/移动（当前仅标记）。
- ~~设置页旧文案（`settings_scope_note` 中英文）与网络已实现状态对齐。~~ 2026-11-13 已修，见 §7.2。
- ~~**More sheet 英文 locale 仍为硬编码中文**（整张 sheet，非本次引入）；footer 已同事实，但未本地化。~~ 2026-11-13 resolved（§7.19）；截图 `p1/M1Cv2p1-phone10020-more-sheet-en.png`。
- ~~**章节 sheet 顶部裁切/刷新按钮视觉重叠**：`M1Cv2-phone5559-chapters.png` 可见内容滚动后首行被裁、刷新按钮压在关闭按钮下方；需打开时重置滚动并加顶部间距。~~ 2026-11-13 resolved（§7.19）；截图 `p1/M1Cv2p1-phone10020-playback-settings-top.png`。
- ~~**foldable 双字幕证据无效**：`M1Cv2-foldable-subtitle-dual.png` 只有彩条，未显示字幕；需重拍并复核字幕布局。~~ 2026-11-13 resolved（§7.19）；新截图 `p1/M1Cv2p1-foldable10057-subtitle-dual.png`，主/副字幕文本均可见。
- ~~**404 错误卡文案回退**：`M1Cv2-phone24-error-404.png` 显示“播放器状态不允许该操作”（5400102），未保留具体 5411007/404 文案；引擎通用 prepare 错误覆盖了具体错误。~~ 2026-11-13 resolved（§7.19）；截图 `p1/M1Cv2p1-phone10020-error-404.png`，日志 `logs/m1cv2p1-error-404.txt`。
- ~~**设置页字幕区排版**：仍是整宽说明块，未按设置行/状态对齐。~~ 2026-11-13 resolved（§7.19）；截图 `p1/M1Cv2p1-phone10020-settings-subtitle-en.png`、`p1/M1Cv2p1-tablet10055-settings-subtitle-zh.png`。
- ~~媒体信息容器推断（示例导入文件名无扩展名时显示未知）；可增加 title/URL 回退。~~ 2026-11-13 resolved（§7.19）；无扩展名时显式显示“未知（文件名无扩展名）”，实测显示 MP4；截图 `p1/M1Cv2p1-phone10020-media-info.png`。
- 通知中心/prev-next；真机媒体键与 ±15s 单位。
- foldable cover/半折；2in1；phone 横屏 shell 页面。
- 测试片在 tablet/foldable 的章节导入复测。
- ~~旧资源键 `shell_scope_note`、`shell_files_placeholder_body`、`shell_library_placeholder*`、`network_placeholder_title` 仍含过期表述（0 引用、未上屏），建议清理。~~ 2026-11-13 resolved（§7.19）；另有 0 引用 `shell_files_subtitle`/`shell_library_subtitle` 旧表述，保留为 P2 清理项。
- **播放器子面板仍中文（P1，残余）**：英文 locale 下 More 根 sheet 已英文化，但“播放设置”子面板的标题/章节/A-B/逐帧/睡眠定时等仍硬编码中文；设置页已明示“player page copy will be localized later”，不得宣称播放器全本地化。截图 `p1/M1Cv2p1-phone10020-playback-settings-top.png`。
- **network 动态文案中文（P2）**：静态页已中英同步，但无障碍“启用网络来源”、手动 DLNA 标签“手动”及部分 toast/status 仍中文；英文 locale 进入动态状态会露出中文。
- **章节 sheet 复位依赖 30ms 定时器（P2）**：截图已证明有效，关闭/销毁清理正确；高负载下仍建议改用 onAreaChange/滚动锚点。
- **容器回退顺序（P2）**：`containerLabel` 在 URL path 之前使用 `spec.title`，标题含错误扩展名时可能误判；本轮 chapter_demo 正确，且文案标明“按文件名推断”。
- **测试片源入口（P2，发布前处理）**：More 的 Test sources 与 rawfile probe/sample 仍在生产 HAP 内，属既有测试入口，非本轮新增；发布前应门禁或移除。
- 文档引用：已删除不存在的 `M1Cv2-phone5559-player.png` 引用；foldable 双字幕图已标注无效，并由 10057 新图替代。

## 10. 截图清单（44 张）

完整尺寸/字节/SHA-256：`docs/evidence/M1Cv2/logs/screenshot-inventory.txt`。以下为文件与尺寸：

| 文件 | 尺寸 | 字节 |
|---|---|---:|
| `M1Cv2-foldable-ab.png` | 2210x2416 | 495277 |
| `M1Cv2-foldable-capability.png` | 2210x2416 | 458092 |
| `M1Cv2-foldable-chapters.png` | 2210x2416 | 498828 |
| `M1Cv2-foldable-library.png` | 2210x2416 | 309945 |
| `M1Cv2-foldable-network.png` | 2210x2416 | 465774 |
| `M1Cv2-foldable-player.png` | 2210x2416 | 890425 |
| `M1Cv2-foldable-settings-privacy.png` | 2210x2416 | 343650 |
| `M1Cv2-foldable-settings.png` | 2210x2416 | 355427 |
| `M1Cv2-foldable-subtitle-dual.png` | 2210x2416 | 744510 |
| `M1Cv2-phone24-ab.png` | 1280x2832 | 263637 |
| `M1Cv2-phone24-capability.png` | 1280x2832 | 452075 |
| `M1Cv2-phone24-error-404.png` | 1280x2832 | 126269 |
| `M1Cv2-phone24-library-continue.png` | 1280x2832 | 469160 |
| `M1Cv2-phone24-lockscreen-media.png` | 1280x2832 | 1341211 |
| `M1Cv2-phone24-media-info.png` | 1280x2832 | 213893 |
| `M1Cv2-phone24-network-dlna-browse.png` | 1280x2832 | 409332 |
| `M1Cv2-phone24-network-dlna-play.png` | 1280x2832 | 404682 |
| `M1Cv2-phone24-network.png` | 1280x2832 | 458818 |
| `M1Cv2-phone24-player-landscape.png` | 2832x1280 | 700653 |
| `M1Cv2-phone24-player.png` | 1280x2832 | 423440 |
| `M1Cv2-phone24-privacy-filtered-library.png` | 1280x2832 | 239892 |
| `M1Cv2-phone24-privacy-lock-final.png` | 1280x2832 | 69837 |
| `M1Cv2-phone24-privacy-private-items.png` | 1280x2832 | 83488 |
| `M1Cv2-phone24-ratio-4-3.png` | 1280x2832 | 371458 |
| `M1Cv2-phone24-ratio-cover.png` | 1280x2832 | 292582 |
| `M1Cv2-phone24-resume.png` | 1280x2832 | 378618 |
| `M1Cv2-phone24-settings-dark.png` | 1280x2832 | 356810 |
| `M1Cv2-phone24-settings-en.png` | 1280x2832 | 464503 |
| `M1Cv2-phone24-settings.png` | 1280x2832 | 350833 |
| `M1Cv2-phone24-sleep-timer.png` | 1280x2832 | 283654 |
| `M1Cv2-phone24-subtitle-dual.png` | 1280x2832 | 483079 |
| `M1Cv2-phone5559-ab-markers.png` | 1280x2832 | 361072 |
| `M1Cv2-phone5559-chapters.png` | 1280x2832 | 213584 |
| `M1Cv2-phone5559-frame-step.png` | 1280x2832 | 244923 |
| `M1Cv2-tablet-capability.png` | 2880x1920 | 389820 |
| `M1Cv2-tablet-chapters.png` | 2880x1920 | 731309 |
| `M1Cv2-tablet-library.png` | 2880x1920 | 296489 |
| `M1Cv2-tablet-network-webdav-play.png` | 2880x1920 | 1068479 |
| `M1Cv2-tablet-network-webdav.png` | 2880x1920 | 296912 |
| `M1Cv2-tablet-network.png` | 2880x1920 | 333764 |
| `M1Cv2-tablet-player.png` | 2880x1920 | 1065740 |
| `M1Cv2-tablet-settings-privacy.png` | 2880x1920 | 340088 |
| `M1Cv2-tablet-settings.png` | 2880x1920 | 351911 |
| `M1Cv2-tablet-subtitle-dual.png` | 2880x1920 | 1155689 |

### 10.1 文案小修复拍（2026-11-13，补充 6 张）

完整尺寸/字节/SHA-256：`docs/evidence/M1Cv2/logs/screenshot-inventory-scope-fix.txt`。

| 文件 | 设备/形态 | 尺寸 | 字节 | SHA-256 |
|---|---|---|---:|---|
| `fix/M1Cv2-phone10020-settings-scope-fix.png` | phone 10020 | 1320x2232 | 298674 | `40e7301ed75edde9ff4fe392f1323ad68e33603bce7ba0cb5b6fc6f1fa866a69` |
| `fix/M1Cv2-phone10020-settings-en-scope-fix.png` | phone 10020 | 1320x2232 | 302575 | `6bdbcacc00118cfa1041cea4b0930bc37131e30d4b889b5d6163bbc05df94198` |
| `fix/M1Cv2-tablet5557-settings-scope-fix.png` | tablet 5557 | 2880x1920 | 344177 | `ba3b4ec2585e8df92638e05a961ef05336cab4920d55737c48dc6bfefd3cf459` |
| `fix/M1Cv2-foldable5555-settings-scope-fix.png` | foldable 5555（展开） | 2210x2416 | 364351 | `9806fd9cdda3d7fd2b7bcfcf220afe7fc0aa7d381b07f0c746790704014da30a` |
| `fix/M1Cv2-phone10020-more-sheet-scope-fix.png` | phone 10020 | 1320x2232 | 251445 | `5417842e66ba7051a330c417aa38ce0f78352e659798ee935097c3d5d9b5b940` |
| `fix/M1Cv2-phone10020-settings-about-scope-fix.png` | phone 10020 | 1320x2232 | 283455 | `2ab8760e6dec765e38aeefa4ed8facdad26777d00fd8e90e79ce651e1c9cfc73` |

### 10.2 P1 可见修复截图（2026-11-13，补充 10 张）

完整尺寸/字节/SHA-256：`docs/evidence/M1Cv2/logs/screenshot-inventory-p1.txt`。设备：phone 10020 / tablet 10055 / foldable 10057（展开）；均为原始截图，未裁剪/拼接。

| 文件 | 设备/形态 | 尺寸 | 字节 | SHA-256 |
|---|---|---|---:|---|
| `p1/M1Cv2p1-phone10020-more-sheet-en.png` | phone 10020 | 1320x2232 | 253219 | `c6a3cc79548a2bbdedb9942544a2504ecf421da80d885c403f5011bc81ae30d0` |
| `p1/M1Cv2p1-phone10020-playback-settings-top.png` | phone 10020 | 1320x2232 | 197629 | `be24d9c5550ff82c22f9f614eb90b8ea8f9279348536d51868350dc88ca72448` |
| `p1/M1Cv2p1-phone10020-error-404.png` | phone 10020 | 1320x2232 | 102182 | `ad047f2c12e5bffef7fea2a9cfb72f88aa327bea36442c4abb18cb7652a0a465` |
| `p1/M1Cv2p1-phone10020-network-en.png` | phone 10020 | 1320x2232 | 329593 | `a5d6070839435ed9f27f6025bf2b5a91c2f96e1cf30278c7b75c092e6c8b0f76` |
| `p1/M1Cv2p1-phone10020-settings-subtitle-en.png` | phone 10020 | 1320x2232 | 307318 | `05bbe80b7a83179c92acb8931c2dda399ffc8b5ff173aa6e70f1ebfc7adce92d` |
| `p1/M1Cv2p1-phone10020-media-info.png` | phone 10020 | 1320x2232 | 187576 | `17f023fea49904ea18bf1baf7b35c685910567defc26b933be87c82b1e83fcb7` |
| `p1/M1Cv2p1-tablet10055-network-zh.png` | tablet 10055 | 2880x1920 | 314453 | `1dd0793e8e8b9d6fc2ae4d0dbfee60dfa54b4c828c160bd4aba98c3465418f6c` |
| `p1/M1Cv2p1-tablet10055-settings-subtitle-zh.png` | tablet 10055 | 2880x1920 | 357905 | `2705db752a9d352767bef7a4420646912c89f50ad9cb163313af12899c174d2f` |
| `p1/M1Cv2p1-foldable10057-subtitle-dual.png` | foldable 10057 展开 | 2210x2416 | 784330 | `c37afa247035afe6ceca35c9b8665be213295675fa9bffdd793ddf260015ced9` |
| `p1/M1Cv2p1-foldable10057-network-zh.png` | foldable 10057 展开 | 2210x2416 | 434571 | `357bc90724c1c944a79e222990756da5dc56ea94a796c5ace62ac6584d4ff163` |

## 11. 测试片清理

- 移动：
  - `entry/src/main/resources/rawfile/chapter_demo.mp4` → `docs/test-media/chapter_demo.mp4`（1,893,481 B，SHA-256 `250d29ef5dcdcdbe541f792b068e9eab0e23eaee652841721d73b41a0f427287`）
  - `entry/src/main/resources/rawfile/chapter_demo.mkv` → `docs/test-media/chapter_demo.mkv`（1,892,697 B，SHA-256 `55393fa57128e3680a164f967a63e7f3162d6954d9d237e06b4004d6477b0b0f`）
- 移除 `PlayerPage` 的两个 rawfile 章节测试片入口，避免失效按钮。
- 章节回归改为：host 起测试 HTTP（`Content-Disposition: attachment`）→ 模拟器浏览器下载到“下载管理器”→ 系统 Picker 导入 → 媒体库打开 `chapter_demo.mp4`；最终 HAP 内不含该测试片。
- 结果：`完成 1 · 失败 0 · 跳过 0`；`CHAPTER parsed container=mp4 count=3`；章节列表/跳转通过（见 §4/§5.2）。
