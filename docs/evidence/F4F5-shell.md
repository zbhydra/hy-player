# W2-F4-shell 应用壳 / 设置 / 主题 / i18n 证据

> 任务: W2-F4-shell（原 F4+F5 拆分后的壳层任务）
> 状态: **ready_for_review（E 级，模拟器）**；2in1、真机、折叠悬停、性能为 D/C 未验收
> 日期: 2026-11-11
> 设备: phone `127.0.0.1:5555`（Mate 90 Pro，1280x2832，density 560，API 26）；tablet `127.0.0.1:5557`（MatePad Pro 13，2880x1920，density 320，API 26）；foldable `127.0.0.1:5559`（Mate X7，折叠 1080x2444 / 展开 2210x2416，API 26）
> 证据等级: **E（模拟器真实构建/安装/交互/截图）**；D/C（真机、2in1、折叠悬停、性能、传感器旋转）均未验收
> 边界: 本 worker 只改应用壳、设置、主题、i18n 与证据；**未编辑** `pages/PlayerPage.ets`、`engine/**`、`features/player/**`、`thirdparty/**`、`scripts/native/**`、`data/LibraryRepository.ets`、`features/library/**`、`pages/LibraryPage.ets`。媒体库/文件导入/历史/收藏/播放列表由后续 F4-library 任务负责。

## 1. 结论

- **自适应壳层**：<840vp 使用底部 Tabs；>=840vp 使用侧轨 + 内容区。断点常量 600/840vp 在 `theme/Tokens.ets`。折叠屏通过 `display.isFoldable()` 固定归入 phone（底部 Tabs）类，折叠/展开均未出现侧轨。
- **四 Tab**：媒体库、文件、网络、我的。媒体库/文件仅空态并明确标注“媒体库将在 F4-library 接入”/“文件导入将在 F4-library 接入”；没有 Picker、导入按钮、列表、搜索或历史。网络仅 WebDAV/SMB/DLNA 占位，不发起请求、不收集凭据。我的直接渲染设置内容。
- **设置**：主题跟随系统/浅色/深色、语言跟随系统/简体中文/English、减少动效、默认倍速、字幕占位、清理历史缓存（确认框 + 实际清理 cache/temp/预留 history 目录）、版本 1.0.0、开源许可摘要（FFmpeg/libsmb2/libcurl/OpenSSL/zlib + 门禁声明）。未做网络/投屏/解码器开关。
- **主题/i18n**：base 中文 + `en_US` 英文资源各 225 个 key，脚本校验无缺失 key、无 base/en 不配对；深浅色均使用既有 `base/dark` 颜色 token。深色通过真实系统主题切换（应用主题为“跟随系统”）验证，未用应用内伪造深色。
- **手机横屏**：设备侧 `hidumper DisplayManagerService -motion` 与 `KEYCODE_DIRECTION_ROTATE_DISPLAY` 在本机未生效/无权限；设置页提供**明确标注的内部测试**“显示（测试）→ 壳层方向 → 横屏/竖屏”，使用与 F2 相同的 `window.setPreferredOrientation` API。实测 2832x1280，壳层切换为底部 Tabs，设置页可滚动，恢复竖屏成功。传感器自动旋转未验收（D）。
- **视觉**：22 张最终截图逐张检查，无横向溢出/黑屏/锁屏；长文本省略；手机横屏空态卡片完整可见；英文设置页副标题按 `maxLines(2)` 省略，属预期截断。
- **未伪造**：2in1 无 AVD（E0.5 已记录镜像未下载），未用平板冒充；折叠悬停/折痕、真机、性能、后台/AVSession 均未验收。

## 2. 改动文件

新增（本任务边界内）:
- `entry/src/main/ets/pages/HomePage.ets`（`HomeContent` 自适应壳层 + `@Entry HomePage` 包装）
- `entry/src/main/ets/features/settings/SettingsCatalog.ets`（倍速、许可摘要、字节格式化）
- `entry/src/main/ets/features/settings/CacheService.ets`（cache/temp/预留 history 目录清理）
- `entry/src/main/ets/features/settings/OrientationService.ets`（仅壳层/设置页的横竖屏测试）
- `docs/evidence/F4F5-shell.md`（本文件）
- `docs/evidence/screenshots/F4F5/F4F5-shell-*.png`（22 张，见 §6）

修改:
- `entry/src/main/ets/pages/Index.ets`（重写为入口，渲染 `HomeContent`；不再引用媒体库/文件页）
- `entry/src/main/ets/pages/SettingsPage.ets`（重写为 `SettingsContent` + `@Entry SettingsPage`；移除 LibraryRepository/MetadataService/统计/自动续播/继续观看/缩略图清理）
- `entry/src/main/ets/theme/Tokens.ets`（增加 `ShellClass`、`shellClassFor`、`useSideRail`、内容/设置/空态宽度 token）
- `entry/src/main/resources/base/element/string.json`（新增壳层/设置/缓存/方向测试 key；更新网络/关于/设置副标题）
- `entry/src/main/resources/en_US/element/string.json`（同上英文）
- `entry/src/main/resources/base/profile/main_pages.json`（新增 `pages/HomePage`、`pages/SettingsPage`；保留 Index/PlayerPage/ProbePage/SurfaceLeasePage）

未修改:
- `pages/PlayerPage.ets`、`engine/**`、`core/player/**`、`features/player/**`、`thirdparty/**`、`scripts/native/**`、`data/LibraryRepository.ets`、`data/SettingsRepository.ets`、`features/library/**`、`pages/LibraryPage.ets`。
- `resources/base/element/color.json`、`resources/base/element/float.json`、`resources/dark/element/color.json`：既有语义颜色/圆角/间距 token 已满足本任务，未新增颜色；深色截图证明 base/dark token 配对可用。
- `module.json5`：权限保持既有 `INTERNET` + `FILE_ACCESS_PERSIST`，未新增读取相册/媒体权限。

并行环境说明:
- 13:22 另一个 F2 worker 修改了 `pages/PlayerPage.ets`（mtime 13:22:42），并在 13:23 重建/重签了共享产物；**这不是本 worker 的改动**。
- 本 worker 验证的壳层 HAP 是 13:13 构建/签名（见 §4）。共享路径 `entry/build/signed/entry-default-signed.hap` 在 13:23 被并行任务覆盖；审查/复跑时应重新构建并签名到独立路径。
- 旧文件 `docs/evidence/F4F5-shell-library-settings.md` 与 `docs/evidence/screenshots/F4F5/` 中带媒体内容的旧截图来自中断的全量 F4+F5 尝试，不是本壳层任务的验收依据；旧 `LibraryPage`/`features/library` 代码仍留在树中但壳层不再 import。

## 3. 实现要点

### 3.1 自适应壳层（HomePage.ets / Index.ets）

- `window.getLastWindow()` + `window.on('windowSizeChange')`，px→vp；同时读取 `display.getDefaultDisplaySync()` 作为首帧回退。
- `shellClassFor(widthVp, foldable)`:
  - foldable 或 <600vp → COMPACT（底部 Tabs）
  - 600–840vp → MEDIUM（底部 Tabs，稍宽内容列）
  - >=840vp → EXPANDED（侧轨 96vp + 内容区）
- 折叠屏 `display.isFoldable()` 为 true 时强制 COMPACT；折叠/展开都由窗口尺寸变化驱动，不按设备型号判断。
- 高度 <520vp（手机横屏）进入 compact-height：缩小空态图标/内边距/间距，使空态卡片在 366vp 高度内完整显示；设置页保持可滚动。
- `Tabs` 同一实例动态切换 `vertical/barPosition/barWidth/barHeight`，切换 Tab 不重建内容；`Tabs.animationDuration` 在“减少动效”开启时为 0，否则 180ms（`MotionTokens.NORMAL`）。
- 侧轨/底部 Tabs 均使用 44vp 以上触控目标；Tab 项有 `accessibilityText`；装饰文本不进入焦点。
- 内容列 `maxWidth`：展开 1200vp、中宽 720vp、设置 840vp、空态卡片 640vp；平板上居中，避免过宽稀疏。

### 3.2 空态与占位（媒体库/文件/网络）

- 媒体库 Tab：标题“媒体库”、副标题“本地媒体与播放历史将在后续任务接入”、空态标题“媒体库将在 F4-library 接入”、说明“媒体库、最近播放、收藏与继续观看由后续 F4-library 任务提供。当前版本不包含导入、列表或播放历史。”、徽标“F4-library”。
- 文件 Tab：空态标题“文件导入将在 F4-library 接入”，说明明确“当前版本不包含 Picker 或导入入口”。
- 两页均无 `DocumentViewPicker`/`PhotoViewPicker`/`AudioViewPicker`、无导入按钮、无列表/搜索/筛选、无 `LibraryRepository` 调用。
- 网络 Tab：仅 WebDAV/SMB/DLNA 三个文本 chip + “未实现” + “占位页面：不会发起网络请求，也不会收集服务器凭据。”；无按钮/无网络请求。
- 我的 Tab：直接渲染 `SettingsContent`，满足“我的进设置”。

### 3.3 设置页（SettingsPage.ets + features/settings/**）

- 外观：主题“跟随系统/浅色/深色”即时调用 `SettingsRepository.setThemeMode` → `ApplicationContext.setColorMode`；语言“跟随系统/简体中文/English”调用 `i18n.System.setAppPreferredLanguage`，提示“下次启动完全生效”；减少动效开关。
- 播放：默认倍速 0.5/0.75/1.0/1.25/1.5/2.0x（`Select`，写入 preferences）；字幕设置仅灰显占位，不提供开关。
- 存储：清理历史缓存。确认框明确“不会删除媒体文件”；`CacheService` 实际递归清理 `context.cacheDir`、`context.tempDir` 和预留的 `filesDir/history`（存在时）。**不触碰**媒体库 JSON、导入媒体、收藏、播放列表。实际播放历史记录由 F4-library 实现；本任务只提供入口、缓存清理和预留 history 目录清理，不宣称已实现播放历史。
- 关于：版本从 `bundleManager.getBundleInfoForSelfSync` 读取（实测 1.0.0）；开源许可覆盖层列出 FFmpeg 9.0.2、libsmb2 6.3、libcurl 8.23.0、OpenSSL 3.5.9、zlib 1.3.1，并显示 G-E2/G-E3/G-E4 门禁未关闭、CVE 未扫描、不构成合规声明。
- 显示（测试）：内部测试控件“壳层方向 → 横屏/竖屏”，仅调用 `window.setPreferredOrientation`，不修改 PlayerPage/引擎/播放状态；用于模拟器上没有 DMS 权限时的真实横屏布局验收。
- 动画：设置内容首次出现 180ms 淡入（减少动效时跳过）；无大面积 blur/材质/重特效。

### 3.4 主题 / i18n

- `EntryAbility` 保持 `COLOR_MODE_NOT_SET`（跟随系统）；`SettingsRepository.initSync` 在首帧前应用保存的主题。选择“跟随系统”时调用 `COLOR_MODE_NOT_SET`。
- 颜色使用既有语义 token：`page_background`、`surface`、`text_primary/secondary/tertiary`、`accent`、`accent_soft`、`chip_background`、`chip_selected_background`、`tab_bar`、`danger` 等；base/dark 均有定义。
- 圆角/间距：`app.float.radius_s/m/l`、`spacing_*`、`min_touch`、`tab_bar_height`；布局常量在 `theme/Tokens.ets`。
- i18n：base 中文、`en_US` 英文；新增 key 已通过脚本校验（225/225，无缺失、无单边 key）。英文语言切换后冷启动实测生效。

## 4. 构建 / 签名 / 安装

本 worker 壳层最终构建（13:13，包含 compact-height 修改）:

```bash
cd E:/work/project/hy-player
source scripts/env.sh
hvigorw assembleHap --mode module -p product=default -p buildMode=debug --no-daemon
OHOS_SIGN_KEYSTORE_PWD=<redacted> scripts/sign-debug.sh
hdc -t 127.0.0.1:5555 install -r entry/build/signed/entry-default-signed.hap
hdc -t 127.0.0.1:5557 install -r entry/build/signed/entry-default-signed.hap
hdc -t 127.0.0.1:5559 install -r entry/build/signed/entry-default-signed.hap
```

- 构建: `BUILD SUCCESSFUL in 21 s 806 ms`（13:13 构建；无新增 ERROR；既有 PlayerPage/Probe/SurfaceLease deprecation WARN 不属本任务）
- unsigned (13:13): SHA-256 `e5fcdaf04a1182e6952b8ebae27ccde08926230d58fe8c2b14cc60ba07eb9d9a`
- signed (13:13): SHA-256 `110f50442fe6d44f225b7f4044770f6af0cc1716afc7f5c57391f4cc22f349ea`；`verify-app success`
- phone/tablet/foldable 安装均返回 `install bundle successfully.`
- 共享路径 13:23 被并行 F2 重建覆盖（`PlayerPage.ets` mtime 13:22:42）:
  - unsigned `e12397070d407beb903aff45a5add32d424d894007d409bb36d3e1bb2716b67b`
  - signed `2bca88f2610fa4679cb57fb5cc1732eaf13a8fc6fc1d01dcad8cccb1cdb2a466`
  - 该 13:23 产物包含 F2 的 PlayerPage 改动，壳层源码与本任务 13:13 构建一致；截图来自 13:13 安装的壳层 HAP。
- HAP manifest 核对:
  - `deviceTypes`: `phone`, `tablet`, `2in1`
  - `pages`: `pages/Index`, `pages/HomePage`, `pages/SettingsPage`, `pages/PlayerPage`, `pages/ProbePage`, `pages/SurfaceLeasePage`
  - `requestPermissions`: `ohos.permission.INTERNET`, `ohos.permission.FILE_ACCESS_PERSIST`（未新增）
  - `versionName`: `1.0.0`，`versionCode`: `1000000`

## 5. 实测矩阵

| 用例 | 方法 | 结果 |
|---|---|---|
| phone 竖屏浅色壳层 | 5555，1280x2832 | 底部 Tabs；媒体库空态完整；见截图 |
| phone 文件空态 | 点击“文件” | 仅空态/Picker 未实现说明；无导入入口 |
| phone 网络占位 | 点击“网络” | WebDAV/SMB/DLNA 文本占位；无请求/凭据 |
| phone 设置浅色 | 点击“我的” | 主题/语言/减少动效/默认倍速/字幕占位/清理缓存/关于 |
| phone 设置存储/关于/测试 | 上滑 | 清理历史缓存、版本 1.0.0、开源许可、显示（测试） |
| phone 清理历史缓存 | 清理 → 确认 | 确认框 + Toast“历史缓存已清理”；日志 `CacheService: cache cleared bytes=0 entries=1`；不删除媒体文件 |
| phone 开源许可 | 关于 → 开源许可 | 5 个组件 + 门禁未关闭声明；覆盖层可滚动/关闭 |
| phone 深色跟随系统 | 应用主题“跟随系统” + 系统 Settings 切深色 | 壳层/设置即时变深；截图；未重启应用 |
| phone 横屏 | 设置 → 显示（测试）→ 横屏 | `OrientationService: orientation applied=LANDSCAPE`；PNG 2832x1280；底部 Tabs；空态卡片完整；设置可滚动 |
| phone 恢复竖屏 | 显示（测试）→ 竖屏 | `orientation applied=PORTRAIT`；PNG 1280x2832 |
| phone 英文 | 语言 English → 冷启动 | Library/Settings 英文；无缺失 key；恢复 System 后中文 |
| tablet 侧轨 | 5557，2880x1920 | `display.isFoldable=false`、宽 >=840vp；左侧 96vp 侧轨 + 内容；设置居中 max 840vp；空态/关于截图 |
| foldable 折叠 | 5559，1080x2444 | 底部 Tabs；空态/设置完整 |
| foldable 展开 | `Emulator.exe -instance "M0_Foldable" -foldedState open`；2210x2416 | 仍为底部 Tabs（phone 类），未切侧轨；空态/设置完整 |
| foldable 恢复折叠 | `-foldedState close` 可复跑 | 本任务截图后设备处于展开态；未回折（不影响证据） |
| 2in1 | 无 AVD | **未验收**：E0.5 记录 2in1 镜像未下载；未用平板冒充 |
| 真机/传感器旋转/折叠悬停 | 无真机 | **未验收**（D/C） |
| 性能/内存 | 未测 | 未承诺；1 万条/D 项不属于本任务 |

### 5.1 关键日志

```text
# 横屏/竖屏（设置测试控件）
OrientationService: orientation applied=LANDSCAPE
OrientationService: orientation applied=PORTRAIT

# 清理历史缓存
CacheService: cache cleared bytes=0 entries=1
```

```text
# phone/tablet/foldable 安装
install bundle successfully.

# signed HAP 校验
verify: Verify success
verify-app success
```

## 6. 截图清单

目录：`docs/evidence/screenshots/F4F5/`。均为 `uitest screenCap` 后 `hdc file recv` 的真实 PNG；系统状态栏左上角的“设置/Telegram”返回胶囊属于模拟器系统 UI，不是本应用页面。

| 文件 | 分辨率 | 字节 | SHA-256 | 内容 |
|---|---:|---:|---|---|
| `F4F5-shell-phone-portrait-library-empty-light.png` | 1280x2832 | 243281 | `d406dd48806c0cf10c1d5cf5216da89217a24742e68d67373052a6aa54303efd` | 媒体库空态、底部 Tabs |
| `F4F5-shell-phone-portrait-files-empty-light.png` | 1280x2832 | 232955 | `87744e8a2104b590055a4c1702b793ad618e2d62a3e32c41c778960854eacdc8` | 文件空态、无导入入口 |
| `F4F5-shell-phone-portrait-network-light.png` | 1280x2832 | 243638 | `1b307e513d2148f1a3ddd34c6673f3946f6e94562d9c197c4e31da375f321a1d` | WebDAV/SMB/DLNA 占位 |
| `F4F5-shell-phone-portrait-settings-light.png` | 1280x2832 | 335071 | `f5ece2a69464703b930b656ff843bf0a86f30a36a62b956b8e34334a1baadf21` | 设置顶部（主题/语言/播放） |
| `F4F5-shell-phone-portrait-settings-about-light.png` | 1280x2832 | 284831 | `f8748972b50bd43d370cae7e255475a2cb6a4cc57014239ac0edf6f401e247c6` | 存储/关于/显示（测试） |
| `F4F5-shell-phone-portrait-licenses-light.png` | 1280x2832 | 349689 | `4d0d782f5c45daf343ee4297000c1798ba92510280c29844fac0a4b833e4e70f` | 开源许可覆盖层 |
| `F4F5-shell-phone-portrait-clear-cache-dialog-light.png` | 1280x2832 | 380451 | `2416681f6179c80476587aac0bd7faa263c4b7ae2e9bdba81410947e015e1008` | 清理历史缓存确认框 |
| `F4F5-shell-phone-portrait-clear-cache-done-light.png` | 1280x2832 | 312597 | `2c4176a6d069143a7f4ce17e2b55ee4c79078f7d96c5e6e6a8434b4146174846` | 清理完成 Toast |
| `F4F5-shell-phone-portrait-library-empty-dark.png` | 1280x2832 | 243620 | `f92cb78485a6b078b99466e4ba304f885abd47d25d7b837f26887214db6d73b5` | 系统深色 + 跟随系统 |
| `F4F5-shell-phone-portrait-settings-dark.png` | 1280x2832 | 339442 | `c6224c6854b33f445264927e33890debd438fafb048d6f6fac16e411f0539736` | 深色设置 |
| `F4F5-shell-phone-landscape-library-empty-light.png` | 2832x1280 | 205083 | `d2ed7293f40f2e928879e469ffdd96d70856439a356bf5df7d119e18769f1eef` | 手机横屏壳层/空态 |
| `F4F5-shell-phone-landscape-settings-light.png` | 2832x1280 | 183378 | `6134c0671cdb4a684171165a74a92b7eb234d590e289c310a3602db4dafe255d` | 横屏设置顶部 |
| `F4F5-shell-phone-landscape-settings-test-light.png` | 2832x1280 | 193732 | `3079fcfe0d6fbb1c28e2d51970a8035ed4e61fffc90ce6a58ccd028474727109` | 横屏显示（测试）/底部 Tabs |
| `F4F5-shell-phone-portrait-library-empty-en.png` | 1280x2832 | 242397 | `d07e76177a9916733522e0d1d075e64a798df7f7017b9f4fddc86fabf487b75d` | 英文媒体库空态 |
| `F4F5-shell-phone-portrait-settings-en.png` | 1280x2832 | 327398 | `685de42769e51879e1f00b37c9db864199b25c54f4a5aadfcb9365754a5ef76b` | 英文设置 |
| `F4F5-shell-tablet-landscape-library-empty-light.png` | 2880x1920 | 207503 | `03e4b11efc1334eb9e8eba9ffa34ceb146411d02015af6a90794409c32be1d2f` | 平板侧轨 + 空态 |
| `F4F5-shell-tablet-landscape-settings-light.png` | 2880x1920 | 293772 | `143661a8f9d45bc3cc98a1b476cf7bbdd0c84db8c46847a4d5d77f034c1321a1` | 平板侧轨 + 设置（居中 840vp） |
| `F4F5-shell-tablet-landscape-settings-about-light.png` | 2880x1920 | 307063 | `71e44c4f7797aada8bf2f04a196164a770196de6e767673a9e66ebb2253c2aa0` | 平板存储/关于/测试 |
| `F4F5-shell-foldable-folded-library-empty-light.png` | 1080x2444 | 209014 | `a955a4fb2c1abbb0ae80528bfc2eaee5df3e7da0d710b9086cf96a4f9ee01627` | 折叠态底部 Tabs + 空态 |
| `F4F5-shell-foldable-folded-settings-light.png` | 1080x2444 | 267313 | `6f40c7be740b66ee95fef9e7e3cbcc8ff69fefb23f2f4efdcd48948a1fa5d4b0` | 折叠态设置 |
| `F4F5-shell-foldable-unfolded-library-empty-light.png` | 2210x2416 | 258037 | `8197853d35147a8344abbebf41e35f443d7bf4d56b317efef40669c2f09ec5fb` | 展开态仍为 phone 底部 Tabs |
| `F4F5-shell-foldable-unfolded-settings-light.png` | 2210x2416 | 333672 | `3f26cd57ed884dbe2927e19d50b36d83cb2a63fe1397be93549cb8d071ba88af` | 展开态设置 |

## 7. 未实现 / 未验收

1. **媒体库/文件**：只有空态；没有 Picker、导入、文件夹扫描、列表/网格、搜索、收藏、继续观看、播放列表、历史。由 F4-library 接入。
2. **网络**：WebDAV/SMB/DLNA 仅占位；没有网络请求、凭据、SMB/WebDAV 播放代码。
3. **投屏/字幕/AVSession/后台/PiP/解码器开关**：不在本任务范围，未实现；字幕仅有灰显占位。
4. **清理历史缓存**：清理的是 cache/temp/预留 `filesDir/history` 目录；实际播放历史记录由 F4-library 实现，本任务不宣称已删除播放历史条目。
5. **2in1**：无 2in1 AVD；侧轨布局在平板上验证，但自由窗口/最小尺寸/拖拽分栏未验收（D）。
6. **折叠悬停/折痕**：未测试；折叠/展开仅验证底部 Tabs 归类与布局，不代表半折悬停（D）。
7. **真机/传感器旋转**：横屏由应用内 `setPreferredOrientation` 验证；真实重力感应自动旋转、方向锁定未验收（D）。
8. **性能/内存/1 万条**：未测试，不承诺。
9. **英文截断**：设置字幕说明在英文 `maxLines(2)` 下显示省略号，无溢出；如需完整文案可后续调整布局。
10. **直接路由页**：`pages/HomePage`/`pages/SettingsPage` 已注册为 `@Entry` 包装页，但未做深链/返回栈专项测试。

## 8. 剩余风险

1. **共享模拟器与共享产物**：phone 5555 在 13:23 后被其他 worker 用于 PlayerPage 测试；共享 signed HAP 被 F2 在 13:23 重建覆盖。复跑前必须重新构建/签名到独立路径，不能直接复用当前 `entry/build/signed/entry-default-signed.hap` 的哈希。
2. **旧 F4+F5 工件共存**：树中仍有 `LibraryPage.ets`、`data/LibraryRepository.ets`、`features/library/**` 和旧 F4F5 证据/截图；壳层不 import 它们，但后续 F4-library 需要明确复用/替换策略，避免两套数据/UI 并存。
3. **清理缓存语义**：`filesDir/history` 是预留路径；若 F4-library 选择其他历史存储位置，需要在其落地时把清理动作接到真实历史仓库。
4. **方向测试控件**：`显示（测试）` 是为模拟器视觉验收增加的非产品设置；正式版本是否保留需产品决定。设备 DMS `-motion` 旋转在本机无权限/未生效，未伪造系统旋转。
5. **折叠屏判定**：使用 `display.isFoldable()` 强制 phone 类；不同折叠形态/多折轴/半折可能需要后续按 G-22/G-23 细化。
6. **平板视觉**：侧轨 + 1200vp 内容列、设置 840vp 居中；平板列表/设置的空白比例仍偏大，属视觉取舍，无溢出。
7. **i18n 覆盖**：壳层/设置/空态/错误主要文案已覆盖；PlayerPage 与系统级文案不在本任务，仍由各自模块维护。
8. **暗色状态栏图标**：依赖系统深色模式自动处理；未单独设置状态栏/导航栏图标色，真机高对比/AMOLED 未验收。

## 9. Reviewer 建议

1. 先核对文件边界：本任务只应出现 §2 的新增/修改文件；`PlayerPage.ets` mtime 13:22 是并行 F2 改动，不是本 worker。`main_pages.json` 只新增 Home/Settings，未删除 PlayerPage/Probe/SurfaceLease。
2. 由于共享 signed HAP 已被 13:23 并行构建覆盖，请从当前源码重新 `assembleHap` + `sign-debug.sh --out <独立路径>`，再安装到 5555；不要用现有 `entry-default-signed.hap` 的哈希替代 §4 的壳层哈希。
3. 在 5555 上复现：冷启动 → 媒体库空态（含“媒体库将在 F4-library 接入”）→ 文件/网络占位 → 我的设置；确认无 Picker/导入/列表/网络请求。
4. 主题：设置主题“跟随系统”，用系统 Settings 切深色/浅色，确认壳层/设置即时变化；再切应用内浅色/深色验证覆盖。
5. 横屏：设置 → 显示（测试）→ 横屏，确认 PNG 为 2832x1280、底部 Tabs、空态卡片完整、设置可滚动；再点竖屏恢复。
6. 设置功能：清理历史缓存确认框 + Toast；开源许可覆盖层；版本 1.0.0；默认倍速 Select；英文语言冷启动。
7. 平板 5557：确认左侧侧轨、设置 840vp 居中、无横向溢出；折叠 5559 折叠/展开均底部 Tabs。
8. 逐张打开 §6 的 22 张 PNG 核对分辨率/哈希；系统“设置/Telegram”返回胶囊是模拟器系统 UI，不是应用内容。
9. 2in1、真机、折叠悬停、传感器旋转、性能按 §7 记录为未验收，不得用本证据签收 D/C。

## V-09 AMOLED 候选构建

2026-11-26，隔离候选 `97212d75` 补齐 AMOLED 主题、偏好持久化及备份恢复，并保留窗口创建前已选择的主题。8 项宿主测试通过。DevEco 26.0.0.105 的 Debug 与干净 Release 各通过 55 项编译产物检查。模拟器上的四种主题显示、冷启动首帧与播放连续性，以及真机功耗和残影仍待验证。 [构建与清理回执](artifacts/v09-theme-amoled-97212d75/verification.json)

独立签名包 `e4da0616` 随后在 M0 通过四种主题的正常设置流程。AMOLED 页面实测为 `#000000`，冷启动后保留。跟随系统正确响应深浅切换，手动选择 AMOLED 后保持纯黑。本地视频切换主题时在同一播放会话中继续推进，未记录重开或替换 Surface。冷启动首帧、切换耗时与真机功耗仍待验。 [设备回执](artifacts/v09-theme-amoled-97212d75/device-verification.json)

