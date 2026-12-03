# M2.2a L-16 海报墙 + V-08 动效证据

> 状态：**PASS_WITH_NOTES（E 级；独立复核 2026-11-13，无阻塞；残余 P1 见 §7/§9）**
> 日期：2026-11-13
> 范围：媒体库列表/网格/海报墙三视图、2:3 海报卡片、懒加载、首屏动效、选择/收藏/空态/私密过滤；phone / tablet / foldable / 2in1 模拟器。
> 约束：未改 PlayerPage/NetworkView/engine；未记录密码/令牌；本证据仅代表 **E 级（个人使用/模拟器）**，**D/C 不签收**。

## 0. 结论摘要

| 验收项 | 结果 | 证据 |
|---|---|---|
| list→grid→poster→list 切换与重启持久化 | **PASS** | §4.1；`cyc1/2/3.json`；重启后仍为 poster（`cycle*.json` 为输入法弹窗，不作为证据） |
| 视图切换图标与中英文无障碍文案 | **PASS** | §4.1；base/en `a11y_view_toggle_*` 资源与 `LibraryPage.viewGlyph()/viewToggleA11y()` |
| phone 竖屏 2 列 / tablet 6 列 / foldable 展开 3 列 / 2in1 窗口 6 列 | **PASS** | §4.2 测量表 |
| 2:3 卡片不变形 | **PASS** | 各设备 cell 宽高比 1.498–1.501；§4.2 |
| 标题/时长/进度/收藏/选择角标无内部裁切 | **PASS**（phone 横屏短视口见 P1） | 11 张图；选中栏英文截断已修复并重拍 |
| LazyForEach 真懒加载 | **PASS（代码审查）** | `PosterDataSource implements IDataSource`；`Grid+LazyForEach`；§4.3 |
| 收藏/选择/进度更新未观察到整墙重建/滚动跳位 | **PASS（实测）** | 滚动后收藏切换、播放返回后滚动位置保持；§4.3 |
| 首屏 150ms 淡入 + 4vp、仅进入 poster 时一次 | **PASS（代码审查）** | 600ms 进入窗口 + `entranceRow<6` + `entered` 守卫；§4.4 |
| reduceMotion 下无位移/无缩放 | **PASS（代码审查+设置路径实测）** | §4.4 |
| 点击播放 / 长按选择 / 点星收藏互不误触 | **PASS** | §4.5 |
| 无封面/损坏回退渐变+首字 | **PASS** | `m2p_no_cover` 显示渐变+M；foldable 音频显示渐变+示 |
| 缺失文件角标 | **代码 PASS / 设备实测缺口（P1）** | 沙箱写权限受限，无法移除文件触发；§4.6/§7 |
| 空态/骨架不跳动 | **PASS** | `phone-search-empty.png`；骨架与真实卡片同列/同高公式 |
| 私密项过滤 | **PASS** | phone 4 条 / 1 私密 → 墙 3 张；tablet 7 条 / 1 私密 → 墙 6 张 |
| 设备矩阵截图 | **PASS** | 11 张，见 §5 与 `screenshots/M2/poster/inventory.md` |

## 1. 源码基线

本仓库不是 git 工作区，以下为最终构建对应的文件 SHA-256：

| 文件 | SHA-256 |
|---|---|
| `entry/src/main/ets/pages/LibraryPage.ets` | `5a523163d6b7d10014abd0677cfcfe6eb926f1fc670f61cfa15f123993c87d1b` |
| `entry/src/main/ets/features/library/components/PosterCard.ets` | `636af0e6b720d5c2629bc96397c13f2571f519c086c02add3a8f22fe1552f42b` |
| `entry/src/main/ets/features/library/components/PosterDataSource.ets` | `cdb7f37cb7ac85821fef2f586c8723e113f651cb436eab0d1c0678718a685629` |
| `entry/src/main/ets/data/SettingsRepository.ets` | `5b23a4182a0afe617b06b166e4002c5f3ad4beba17d16080cd06f0de1dbb4f06` |
| `entry/src/main/ets/data/LibraryRepository.ets` | `58f21496df93bb8e71dfb2e85e6057c67143122dbcb6fd6e3b0fb2974049212e` |
| `entry/src/main/ets/theme/Tokens.ets` | `e6f5244648114850b75c9c72c28dc98cb19682e06ff38d3734b7541b0307c3d9` |
| `entry/src/main/resources/base/element/string.json` | `292362ac0cc32eff51f17a109dffe8ad2ad05540316902cc1fc2e206f5ec7896` |
| `entry/src/main/resources/en_US/element/string.json` | `6cccf59f42d596ba9c4229385961a5ea4a527d37edb4a7d8efec8ff536bace63` |

本次唯一源码修正：选中栏英文 `selection_cancel` 由 “Exit selection” 改为 “Exit”，中文由 “退出多选” 改为 “退出”，修复 44vp 按钮内文字截断（`phone-selection-2-items.png` 重拍确认）。其余海报墙实现沿用已落盘架构，未重写。

## 2. HAP 构建/签名/安装

| 产物 | 大小 | SHA-256 |
|---|---:|---|
| 最终 unsigned `entry/build/m2poster/entry-default-unsigned.hap` | 7,931,780 B | `268f7790178aae21d5ec49d272f3b9e3f0d713d3239cfd989c70d2c2909dbf7c` |
| 最终 signed `entry/build/m2poster/entry-default-signed.hap` | 8,024,978 B | `2b901ddacd4fb812692df0487a9275d76aa2cf88280ffc0a80630ad2c5b1d228` |
| 修复前 signed（保留）`prev-entry-default-signed.hap` | 8,024,913 B | `afe955550968436123497a30f679a913574028e990afd9763545e38f10d6f474` |
| 修复前 unsigned（保留）`prev-entry-default-unsigned.hap` | 7,931,796 B | `7a163a713e8201a174f4413958797e2462acd959d197b99b9280dc8dfe6cbff9` |

- 构建：`hvigorw assembleHap --mode module -p product=default -p buildMode=debug --no-daemon` → `BUILD SUCCESSFUL in 27 s 127 ms`；日志 `entry/build/m2poster/m2poster-build-fix.log`。
- 签名：`scripts/sign-debug.sh`（SDK demo keystore；密码仅经环境变量传入，未落盘）→ `verify-app success`；日志 `entry/build/m2poster/sign-fix.log`。
- 安装：10020/10021/10055/10057 均返回 `install bundle successfully.`；最终 `2b901dda…` 的四机安装补证日志：`entry/build/m2poster/final-install.log`（2026-11-13 18:19:02–18:19:12，四机 exit=0；签名 HAP 哈希同表）。升级安装保留媒体库与设置。
- 持久副本：`docs/evidence/artifacts/m2poster-2b901dda-signed.hap`（signed，SHA-256 `2b901dda…`）、`m2poster-final-install.log`、`m2poster-final-install-check.log`、`m2poster-build-fix.log`、`m2poster-sign-fix.log`；汇总 `docs/evidence/artifacts/m2poster-SHA256SUMS.txt`。即使 `entry/build/m2poster/` 被后续 clean，证据链仍可追溯。
- 旧 HAP 证据说明：旧版 `phone-poster-trial.png` 是有效的 phone 海报墙（浅色英文），但已被最终 HAP 图取代；旧 `device-10055.png`/`device-10057.png`/`device-10021.png` 分别存在 Telegram 前台标签、列表视图/浏览器、空库，**不作为验收证据**。旧选中图存在 “Exit sele…” 截断，本次修复后重拍。

## 3. 设备

2026-11-13 17:2x 实测（`hdc list targets -v`、`bm get -u`、`param get`、`hidumper -s RenderService -a screen`）：

| 端口 | AVD | deviceType | UDID | 运行分辨率 | density | 用途 |
|---|---|---|---:|---:|---|---|
| 10020 | M0_Phone_Land / Pura X View | phone | `454D55057494E05838360CB6B661D1FC04F3EA0189FD40656032500000000000` | 1320x2232（横屏 2232x1320） | 480 | phone 竖屏/横屏/浅色/深色/选择/空态/私密 |
| 10021 | M1_2in1 / MateBook Pro | 2in1 | `454D55057494E0583836017529D57FC874984967F0D50C62F593600000000000` | 3120x2080；应用窗口 2090x1394 | 304 | 2in1 窗口海报墙 |
| 10055 | M0_Tablet / MatePad Pro 13 | tablet | `454D55057494E058383603F881AD57C914CADA85BC8E800C7733300000000000` | 2880x1920 | 320 | tablet 海报墙 |
| 10057 | M0_Foldable / Mate X7 | phone（系统属性；`display.isFoldable()=true`） | `454D55057494E05838360E8B9829757CF4F289B19AE93CD7A9D0500000000000` | 展开 2416x2210；折叠 cover 1080x2444；半折 2416x2210 | 500 | foldable 展开/折叠/半折 |

所有截图均为 **HyPlayer 前台**；拍摄前已 `aa start`，tablet/foldable 另执行 `aa force-stop com.telegram.haos` 并从桌面重新启动，去除 “Telegram HAOS” 返回标签；2in1 为 HyPlayer 窗口置前。无浏览器/Telegram/黑屏/纯彩条截图。

同刻 `hdc list targets -v` 另有 10001/5557/5559 Offline、5555 Connected；本轮未使用 5555，且按要求未触碰 5559。

## 4. 代码审计与实测

### 4.1 三视图切换、持久化、无障碍

- 切换顺序：`LibraryPage.toggleView()`：LIST→GRID→POSTER→LIST；`SettingsRepository.setListView()` 写入 `library.view` 并通知页面。
- 实测（10020，最终 HAP）：点击视图按钮后逐次 dump：

| 步 | glyph | 内容 |
|---|---|---|
| 1 | `▤` | 3 个 `ListItem`（列表） |
| 2 | `▦` | 3 个 `GridItem`（网格） |
| 3 | `▥` | 3 个 `GridItem`（海报墙，cell 891px 高） |
| `aa force-stop` + `aa start` | `▥` | 仍为 poster，cell 891px 高 |

- 图标：列表 `▤`、网格 `▦`、海报 `▥`；`viewGlyph()` 与当前视图一致。
- 无障碍文案（`accessibilityText` 绑定 `viewToggleA11y()`）：

| key | 中文（base） | 英文（en_US） |
|---|---|---|
| `a11y_view_toggle_list` | 当前视图：列表。点按切换到网格 | Current view: List. Activate to switch to Grid. |
| `a11y_view_toggle_grid` | 当前视图：网格。点按切换到海报墙 | Current view: Grid. Activate to switch to Poster wall. |
| `a11y_view_toggle_poster` | 当前视图：海报墙。点按切换到列表 | Current view: Poster wall. Activate to switch to List. |
| `favorite_add` / `favorite_remove` | 收藏 / 取消收藏 | Favorite / Unfavorite |
| `missing_file` | 文件缺失 | Missing file |

说明：`uitest dumpLayout` 仅支持扩展 `uniqueId`，不能直接导出运行时 `accessibilityText`；以上为最终资源值 + 代码路径核对。

### 4.2 列数与 2:3 比例

| 设备/形态 | 内容宽度 | 列数 | 实测 cell（px） | 宽高比 |
|---|---:|---:|---|---:|
| phone 竖屏 10020 | 440vp | 2 | 594 x 891（`[48,679][642,1570]`） | 1.500 |
| phone 横屏 10020 | 744vp | 3（phone cap 3） | 688 宽；按公式高 1,032；视口高 482 | 1.500（视口裁切，见 §7 P1） |
| tablet 10055 | 1440vp（rail 后 1344vp） | 6 | 417 x 626（`[224,453][641,1079]`） | 1.501 |
| foldable 10057 展开 | 707vp | 3（系统 deviceType=phone，cap 3） | 678 x 1018 | 1.501 |
| foldable 10057 折叠 cover | 345.6vp | 2 | 471 x 707 | 1.501 |
| 2in1 10021 窗口 | ~1004vp | 6 | 289 x 433 | 1.498 |

- 高度由 `LibraryPage.posterCardHeight()` 按 `cardWidth * 1.5` 计算，宽度按内容宽度减去 32vp 边距与 12vp 列间距；测量值与 2:3 一致。
- 触控目标：视图按钮/排序/选择 44vp，收藏星 44x44vp，选中栏按钮 44vp 高；卡片整体可点。
- `posterColumnCap()`：phone 3、tablet 6、其他 8；foldable 因系统上报 `phone` 采用 3 列（217vp 卡宽，判定合理）。

### 4.3 LazyForEach 与更新/滚动

- `PosterDataSource implements IDataSource`（`totalCount/getData/register/unregister/setItems`）；`Grid` 内为 `LazyForEach(this.posterSource, ...)`，`cachedCount = posterColumns()*2`。
- `posterKey` 包含 posterPath/thumbPath/favorite/missing/duration/size/completed/title/fileName/选择态/`visibilityEpoch`；不含 `positionMs`，避免播放进度每 5s 触发整墙重建。
- `PosterDataSource.setItems()` 统一调用 `onDataReloaded()`；实测未观察到可见的重绘跳位。若要进一步减少 reload 次数，可后续按 key diff 细化为 `onDataChange`。
- 实测：
  - 滚动到第二行后点击 continue 收藏星：`GridItem` 边界从 `[48,1408][642,1956]` 保持 `[48,1408][642,1956]`，无跳位；星标 `☆→★`。
  - 播放 `示例视频（非 Picker）` 后返回：在 Continue 区已存在的稳定布局下，`GridItem` 边界保持 `[48,1408][642,1956]`；进度文本由 46% 更新。首次播放超过 30s 后首次出现 Continue 区会把海报网格整体下移（F4 既有行为，不是 LazyForEach 重置）。
  - 选择模式切换会改变所有卡片的 key（`s0→s1`），属于模式切换的一次性重建；未观察到滚动跳位。

### 4.4 首屏动效与 reduceMotion

- `Tokens.MotionTokens.CARD_ENTER=150`、`CARD_STAGGER=20`、`PRESS=120`；`PosterCard.aboutToAppear()` 设置 `entranceOpacity=0`、`entranceOffset=4`，首屏 `playEntrance()` 以 150ms EaseOut + 20ms/行延迟执行到 `opacity=1, translateY=0`。
- 仅在进入 poster 的 600ms 窗口（`POSTER_ENTER_WINDOW_MS`）且 `entranceRow<6` 时启用；每个卡实例 `entered` 只触发一次；滚动复用/后续创建不再播放入场。
- `reduceMotion=true`：`contentOpacity=1`、停止进入窗口；`PosterCard` 直接 `entranceOpacity=1/offset=0`，`pressScale` 保持 1，封面不淡入。实测在设置中开启 reduceMotion 后进入海报墙，3 个 cell 正常渲染；再关闭恢复。
- 观察到（未复现）：旧进程在后台/恢复后曾一次测得 card cell 高 503px（非 2:3）；随后 `force-stop`/`aa start`、前后台切换、视图循环均恢复 891px，最终 HAP 全部证据为 891px。按非阻塞观察记录，未复现前不改布局代码。

### 4.5 交互

- **点星不播放**：在 poster 卡片右上角点星，`aa dump` 前台仍为 `com.hy.player` 媒体库，星标 `☆→★`，未进入 PlayerPage。
- **长按选择**：长按卡片 → 卡片 accessibility 变为 `M, m2p_no_cover, --:--, ✓, ★`，底栏 “1 selected”；再点第二张 → “2 selected”；再点第一张取消 → 剩 1 张选中；点 “Exit” 退出多选。选择态点击卡片不会播放。
- **点击播放**：点击卡片 → PlayerPage 打开 `示例视频（非 Picker）`，`0:03 / 1:15`；返回后海报墙进度更新。
- **选中栏**：Share/Private/Add to playlist/Delete/Exit 全部 44vp 高；英文 “Exit” 完整显示（修复前 “Exit selection” 截断）。

### 4.6 占位、缺失、空态、私密

- 无封面：`posterPath > thumbPath > 渐变 + 首字`；设备实测 phone `m2p_no_cover`（渐变 + `M`）与 foldable `示例音频（非 Picker）`（渐变 + `示`）。损坏封面 `onError` 先回退 thumb、再回退渐变；本轮只有代码审查（P2），没有独立损坏封面设备图。
- 缺失角标：`LibraryRepository.validateSandboxFiles()` 在冷启动把不可访问的 `sandboxPath` 标记 `missing`；`PosterCard.missingBadge()` 左上角显示 `missing_file`（红底白字）。设备实测缺口：模拟器 shell 对 `/data/app/el2/.../files/media` 无写权限（`mv ... Permission denied`），未能移除文件触发角标；代码路径审查通过。
- 空态：搜索 `zzzz` → 0 items，“No matching media”，背后骨架网格与真实卡片同列数/同高公式，无布局跳动（`phone-search-empty.png`）。
- 私密过滤：phone `library.json` 4 条，`sample_audio_90s.mp3` `privateItem=true` → 海报墙 3 张；tablet 7 条 1 私密 → 6 张。工作室/搜索/收藏/继续观看/播放列表均从过滤后的 `entries` 派生。

## 5. 截图证据

目录：`docs/evidence/screenshots/M2/poster/`；尺寸/字节/SHA-256 见 `inventory.md`。截图拍摄于最终 signed HAP `2b901dda…` 构建/签名之后（17:09–17:37），四机最终安装补证见 `final-install.log`；安装后 10055/10057 启动核验见 `final-install-check.log`（均为 poster：6/3 个 `GridItem`，0 个 `ListItem`）。原始 `uitest dumpLayout`/临时截图在 `entry/build/m2poster/audit/`，构建/签名日志在 `entry/build/m2poster/`（构建产物，不作为签收证据）。

| 文件 | 设备/形态 | 自检 |
|---|---|---|
| `phone-portrait-light-poster.png` | 10020 phone 竖屏浅色 | 2 列、2:3、标题/时长/星标可见，无重叠；第三张位于滚动区 |
| `phone-portrait-dark-poster.png` | 10020 phone 竖屏深色 | 同上，暗色配色/对比度正常 |
| `phone-landscape-poster.png` | 10020 phone 横屏 | 3 列、2:3；短视口仅显示首行上半部，需滚动看标题/时长（P1） |
| `tablet-poster.png` | 10055 tablet | 6 列一整行、6 张、2:3、文字省略正常 |
| `foldable-expanded-poster.png` | 10057 展开 | 3 列、3 张、2:3、无 Telegram 标签 |
| `foldable-folded-poster.png` | 10057 折叠 cover | 2 列、2:3、筛选 chips 正常换行 |
| `foldable-half-open-poster.png` | 10057 半折 | 稳定渲染，布局与展开一致（见 P1） |
| `2in1-window-poster.png` | 10021 窗口 | 6 列、7 张（6+1）、2:3，HyPlayer 窗口置前 |
| `phone-selection-2-items.png` | 10020 选择态 | 2 张选中、蓝色边框/勾选、底栏 5 按钮完整 |
| `phone-search-empty.png` | 10020 搜索无结果 | 0 items、空态卡片、骨架背景不跳动 |
| `phone-private-filtered.png` | 10020 私密过滤 | 4 条中 1 条私密，仅 3 张入墙 |

## 6. 日志摘录

```
> hvigor Finished :entry:assembleHap... after 1 ms
> hvigor BUILD SUCCESSFUL in 27 s 127 ms
33 tasks in total: 19 executed, 14 up-to-date

verify permission sign success.
verify-app success
Signed HAP: entry/build/m2poster/entry-default-signed.hap

[10020] install bundle successfully.
[10021] install bundle successfully.
[10055] install bundle successfully.
[10057] install bundle successfully.
```

- 视图循环：`▤ / 3 ListItem` → `▦ / 3 GridItem` → `▥ / 3 GridItem`；`force-stop`+`start` 后仍 `▥`。
- 收藏：星标 `☆→★`，前台保持 HyPlayer 媒体库。
- 选择：`1 selected` → `2 selected` → `1 selected` → Exit。
- 私密：`library.json` 4 items，`sample_audio_90s.mp3 privateItem=true`；海报墙 3 张。
- 空态：`0 items`，`No matching media`。

## 7. 残余 P1（不阻塞 E 收口，D/C 不签收）

> 独立复核（2026-11-13）为 PASS_WITH_NOTES，无阻塞；复核指出的“最终 HAP 安装链”P1 已由 `final-install.log`（18:19 四机安装）与 `final-install-check.log`（18:28 10055/10057 启动后仍为 poster）补证关闭，其余为 P2/残余 P1。

1. **phone 横屏短视口**：744vp 宽、3 列、2:3 cell 高约 1,032px，媒体视口仅约 482px；截图只显示首行上半部，标题/时长需纵向滚动。卡片比例正确，属于 2:3 海报 + 固定头部的短视口取舍；可后续用可折叠头部/横屏更多列改进。
2. **缺失文件角标未设备实测**：模拟器 shell 无法写 app sandbox（`Permission denied`），只完成代码路径审查；需在可写沙箱/真机上补一张角标图。
3. **foldable 半折无独立姿态布局**：半折稳定渲染，但与展开布局一致（3 列），未做 hinge/分栏；按 P1 记录。
4. **2in1 仅默认窗口**：最大化/拖拽/分屏未测（沿用 DeviceLab 的 D 未验收口径）。
5. **reduceMotion 动效停止无法用静态图证明**：设置开关路径和布局已实测，入场/按压缩放为代码审查；如需像素级证明需录屏/帧采样。
6. **无障碍运行时文本**：`uitest` 不支持导出 `accessibilityText`，已核对 base/en 资源与绑定代码；读屏真机仍为 D。

## 8. 独立复核结论

- 结论：**PASS_WITH_NOTES（E 级）**；无 BLOCK；L-16/V-08 仍为 `[~]`，不签收 D/C。
- 复核确认：8 个源码/资源 SHA-256 与 §1 一致；signed `2b901dda…`/unsigned `268f7790…`/prev `afe95555…` 与文档一致；HAP 含 `selection_cancel` 的 `Exit`/`退出` 且不含旧值；11 图尺寸/字节/哈希全对；phone 2 列/tablet 6 列/foldable 展开 3 列/折叠 2 列/2in1 6 列、比例 1.498–1.501；点星不播放、长按多选、视图持久化、私密过滤 4→3/7→6 均成立；无密码/令牌/测试后门。
- 复核残余：损坏封面回退、`posterPath` 非空、force-stop 持久化、reduceMotion 帧级、读屏运行时仍为 P2/P1 代码或设置路径证据；2in1 最大化/拖拽/分屏、半折 hinge、phone 横屏短视口为 P1/D。

## 9. 声明

- 本证据为 **E 级（个人使用/模拟器）**，**不构成 D/C 验收**；未做真机、商店合规、供应链、性能 soak、读屏真机、2in1 拖拽/分屏、音频焦点等验收。
- 未在证据/文档中记录密码、令牌、证书私钥或用户凭据；签名密码仅通过 `OHOS_SIGN_KEYSTORE_PWD` 环境变量传递。
- 源码改动仅限 library/settings/tokens/资源与证据/进度文档；未改 PlayerPage/NetworkView/engine。
