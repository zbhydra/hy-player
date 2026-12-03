# 13 测试、性能基准、无障碍与 i18n（Testing / Performance / A11y / i18n）

> 版本: v1.2（红队 v1 回填）
> 更新: 2026-11-10
> 状态: Phase R 文档评审 v1.1：文档级 P0/P1 已修复；证据门禁 OPEN；待人类签字/红队复核；性能数值引用 92，D 项仍未验收
> 范围: T-01..T-10（10 个主责 ID）；T-11..T-15 为协同条目（92-performance / 94-test-matrix 主责，本文件固化测试域交叉口径，后续以 92/94 为准并回填）
> 依据: `docs/research/README.md` v0.5、`docs/research/00-feature-inventory.md` v1.2、本机 SDK 26.0.0.105、hdc 3.2.0f
> 口径: 无真机，所有 D/C 项一律“未验收”；模拟器只验 1080p30 H.264 软解范围，不外推到硬解/HDR/4K/60fps/投屏/后台/功耗/吞吐。
> 协同: 01（错误码/状态机）、02（格式能力）、06（UI/手势/焦点）、09（投屏/PiP/后台）、10（多窗口/2in1）、11（权限/隐私）、12（构建/SBOM）、92（性能工程）、94（测试矩阵）、90/91（动效与视觉）。

## 0. 结论摘要（先读）

### 0.1 十四条硬结论（API 事实来自本机 SDK/官方文档；流程结论为本项目口径）

1. **测试域不是“最后补测试”**：T-01..T-04 是 P0/M1-C 门禁，T-08 是 P0 错误态出口；没有证据矩阵（T-06）和 claims matrix（T-07），M1-C 不算完成。
2. **API 代际必须运行时门控**：`compatibleSdkVersion 20`、`targetSdkVersion 26`。按任务口径：HarmonyOS 6.0 = API 20、6.1 = API 23、7.0 = API 26（7.x 后续小版本以实际 `sdkApiVersion` 为准）。用 `deviceInfo.sdkApiVersion` 做版本门控，`canIUse` 只查 syscap，不查版本。
3. **PerfTest 是 API 20 才有的白盒性能框架**：`@ohos.test.PerfTest`（`@since 20`，`SystemCapability.Test.PerfTest`）只能在 JsUnit/Hypium 中使用，不支持并发；指标为 `DURATION/CPU_LOAD/CPU_USAGE/MEMORY_RSS/MEMORY_PSS/APP_START_RESPONSE_TIME/APP_START_COMPLETE_TIME/PAGE_SWITCH_COMPLETE_TIME/LIST_SWIPE_FPS`；启动/页面切换只采第一次，且启动指标不支持当前应用。
4. **UiTest 从 API 9 起可用**：`Driver.create()`（`@since 9`，`SystemCapability.Test.UiTest`）；`dumpLayout`、`screenCap`、`findComponent`、`getText/getDescription/getBounds/isChecked/isSelected` 可做 UI/无障碍的自动化前置断言，但不能替代屏幕朗读真机验收。
5. **读屏相关 API 的最低版本**：`accessibility.isScreenReaderOpenSync()` 与 `on('screenReaderStateChange')` 为 `@since 18`；`isOpenAccessibilitySync()` 为 `@since 10`；`sendAccessibilityEvent()` 为 `@since 9`；`EventInfo.textAnnouncedForAccessibility` 为 `@since 12`；`accessibilityRole`/`onAccessibilityFocus`/`accessibilityScrollTriggerable` 为 `@since 18`；`accessibilityActionIntercept` 为 `@since 20`；`accessibilityStateDescription` 为 `@since 23`。
6. **大字体默认不跟随系统**：`AppScope/app.json5` 的 `configuration` 未声明时默认 `nonFollowSystem`；必须声明 `fontSizeScale: "followSystem"` 与 `fontSizeMaxScale`（允许 1/1.15/1.3/1.45/1.75/2/3.2，默认 3.2）。`Text.maxFontScale` 为 `@since 12`；`Configuration.fontSizeScale` 为 `@since 12`；`ApplicationContext.setFontSizeScale` 为 `@since 13`；`UIContext.isFollowingSystemFontScale/getMaxFontScale` 为 `@since 13`。
7. **减少动效 API 是 6.1/API 23 才有的**：`accessibility.isAnimationReduceEnabledSync()`/`onAnimationReduceStateChange()` 为 `@since 23`；API 20 必须用应用内“动效分级”兜底（V-02）。系统“减少动画”不是 `settings` 里的公开写接口，读取 `settings.display.ANIMATOR_DURATION_SCALE` 仅作 best-effort，且该常量 `@deprecated since 21`。
8. **高对比度没有公开的“是否开启”查询 API**：本机 SDK 26 全量 grep 未发现公开的 ArkUI 高对比开关查询 API；只有 `@ohos.graphics.text.setTextHighContrast()`（`@since 20`，作用于 Drawing 文本），不是 ArkUI 组件的检测开关。应用策略应是“始终满足高对比度”，用系统语义色 + 非颜色线索双保险，而不是运行时分支。
9. **三语资源用限定词目录**：`base/`、`zh_Hans/`、`zh_Hant/`、`en_US/`（语言_文字_地区，ISO 15924 的 `Hans/Hant` 首字母大写）；匹配失败回退 `base/`。`i18n.System.setAppPreferredLanguage`（`@since 11`，401/890001）只在冷启动生效；`ApplicationContext.setLanguage`（`@since 11`，16000011）在主线程且窗口已加载后立即切换。
10. **文件名编码必须按来源分层处理**：本机文件系统返回的是字符串；`util.TextDecoder.create(encoding, options)`（`@since 9`）支持 `gbk/gb18030/big5/shift_jis` 等编码，`decodeToString()` 为 `@since 12`。不能把“字幕编码识别”与“文件名编码识别”混为一谈（后者见 T-02，前者归 05）。
11. **弱网测试优先用系统 `netcopilot`**：官方文档说明 `netcopilot` 从 API 20 起支持、仅手机/平板，可 `hdc shell netcopilot` 或“开发者选项 → 网络领航员”使用，含预设场景与自定义场景；2in1/TV/模拟器不可假设可用，需用测试主机 `tc netem`/代理限速兜底。
12. **稳定性测试有官方 8 小时口径**：DevEco Testing“稳定性基础质量测试”官方建议最佳时长 8 小时，能检测崩溃、资源过载、内存泄漏；本项目的 8h soak 采用它做底座，再叠加应用层 1000 seek/100 切轨脚本。
13. **性能工具链分工**：DevEco Testing 场景化性能/功耗 + `.perfdata`（DevEco Profiler 5.0.3.300+ 打开，或解包给 SmartPerf）；DevEco Profiler 做启动/帧/内存/CPU/能耗泳道；SmartPerf 做设备侧 CPU/GPU/FPS/RAM/温度；hitrace 做系统级 trace；PerfTest 做代码段白盒指标。没有一套工具能单独给出“首帧/卡顿/功耗”全部证据。
14. **对外表述只能来自 claims matrix**：任何“全格式/全特效/性能极致/秒开/零卡顿/硬解所有”都是禁语；C 项必须带“取决于设备/片源/系统版本”和运行时探测，D 项没有真机证据就写“未验收”，不得用模拟器结果替代。

### 0.2 E/D/C 与发布门禁

| 等级 | 允许的验收手段 | 允许的结论 | 禁止 |
|---|---|---|---|
| E | 模拟器、ArkTS 单测/UI 测试、静态检查、无真机的错误路径 | 功能/状态机/错误路径/UI/无障碍/i18n 的“E 通过” | 不得写“硬解通过/HDR 通过/4K60 通过/功耗达标” |
| D | 真机：Surface、音频路由、后台、PiP、投屏、多窗口、触控、吞吐、功耗 | “D 通过（设备/构建/日期/证据）” | 不得用模拟器或云真机截图代替 |
| C | 能力探测：解码器、HDR、DRM、协议、API 级别、设备形态、权限、第三方库 | “C 通过（探测证据 + 设备矩阵）” | 不得承诺“保证支持”；不得省略探测与降级 |

- **M1-C 门禁**：T-01..T-04、T-08 的 E 证据齐全；T-05/T-06/T-07 的流程和模板可执行；所有 P0 错误路径有证据。
- **M1.5 门禁**：T-05 的设备/片源/网络矩阵中 D/C 项逐项有真机证据；T-13/T-14 按 92/94 通过；否则 M1-A 不成立。
- **回归门禁**：任何触碰播放状态机、字幕、权限、网络、语言资源的 PR，必须跑对应 E 集；D 集按里程碑回归。

### 0.3 版本与能力门控矩阵

| 能力 | API 20（6.0） | API 23（6.1） | API 26（7.x） | 门控方式 |
|---|---|---|---|---|
| PerfTest 白盒指标 | 可用（@20） | 可用 | 可用 | `sdkApiVersion >= 20`；仅测试构建 |
| UiTest Driver | 可用（@9） | 可用 | 可用 | 测试构建 |
| `isScreenReaderOpenSync` | 可用（@18） | 可用 | 可用 | `sdkApiVersion >= 18` |
| `accessibilityStateDescription` | 不可用 | 可用（@23） | 可用 | `sdkApiVersion >= 23` |
| 减少动效检测 | 不可用 | 可用（@23） | 可用 | `sdkApiVersion >= 23`，否则 V-02 应用开关 |
| `fontSizeScale/fontSizeMaxScale` | 可用 | 可用 | 可用 | app.json5 profile |
| `UIContext.isFollowingSystemFontScale` | 可用（@13） | 可用 | 可用 | 直接调用 |
| `getSystemLocaleInstance` | 可用（@20） | 可用 | 可用 | 优先于已废弃 `getSystemLocale` |
| `netcopilot` | 官方称 @20；仅手机/平板 | 可用（待验证） | 可用（待验证） | shell 探测 + 设备形态 |
| `systemShare.ShareController` | 可用（HMS @11） | 可用 | 可用 | `canIUse('SystemCapability.Collaboration.SystemShare')` |
| `display.supportedRefreshRates` | 可用（@20） | 可用 | 可用 | `sdkApiVersion >= 20` |

### 0.4 本机 SDK 已核实的关键证据（2026-11-10）

- `ets/api/@ohos.test.PerfTest.d.ts`：`PerfMetric`/`PerfTestStrategy`/`PerfTest` 全部 `@since 20`；`PerfTest.create()`、`run()`、`getMeasureResult()`、`destroy()`；`iterations` 默认 5；仅 JsUnit、不可并发。
- `ets/api/@ohos.UiTest.d.ts`：`Driver.create()` `@since 9`；`dumpLayout(savePath, displayId?)`、`screenCap(savePath)`、`findComponent(on)`、`getText/getDescription/getBounds/isChecked/isSelected`。
- `ets/api/@ohos.accessibility.d.ts`：`isOpenAccessibilitySync` @10、`isScreenReaderOpenSync` @18、`on('screenReaderStateChange')` @18、`isAnimationReduceEnabledSync` @23、`onAnimationReduceStateChange` @23、`sendAccessibilityEvent` @9、`EventType` 含 `announceForAccessibility`（@12）。
- `ets/component/common.d.ts`：`accessibilityText`/`accessibilityGroup`/`accessibilityLevel` @12、`accessibilityDescription` @10、`accessibilityRole`/`onAccessibilityFocus`/`accessibilityScrollTriggerable`/`accessibilityUseSamePage` @18、`accessibilityChecked`/`accessibilitySelected` @13、`accessibilityTextHint` @12、`accessibilityStateDescription` @23、`accessibilityActionIntercept` @20、`accessibilityFocusDrawLevel` @19、`tabIndex`/`defaultFocus` @9、`focusScopeId`/`focusScopePriority` @12、`onKeyEvent` @7。
- `ets/api/@ohos.arkui.UIContext.d.ts`：`FocusController.requestFocus(key)` @12；`UIContext.isFollowingSystemFontScale()`/`getMaxFontScale()` @13。
- `ets/api/application/ApplicationContext.d.ts`：`setLanguage(language)` @11、`setColorMode` @11、`setFontSizeScale` @13（16000011）。
- `ets/api/@ohos.i18n.d.ts`：`System.getSystemLanguage()` @9、`getPreferredLanguageList()` @9、`setAppPreferredLanguage()` @11（401/890001）、`getSystemLocaleInstance()` @20、`isRTL(locale)` @7。
- `ets/api/@ohos.resourceManager.d.ts`：`getStringSync(resId, ...args)` @10；`getPluralStringValue(resource, num)` @9；`getConfigurationSync()` @10；错误 401/9001001/9001002/9001006/9001007。
- `ets/api/@ohos.util.d.ts`：`TextDecoder.create(encoding, options)` @9、`TextDecoderOptions` @11、`decodeToString()` @12；支持 `gbk/gb18030/big5/shift_jis` 等。
- `ets/api/@ohos.settings.d.ts`：`getValueSync(context, name, defValue)` @10/11 无写权限；`settings.display.ANIMATOR_DURATION_SCALE` @7、`@deprecated since 21`。
- `ets/api/@ohos.display.d.ts`：`getDefaultDisplaySync()` @9、`refreshRate` @7、`hdrFormats` @11、`supportedRefreshRates` @20。
- `ets/api/@ohos.net.connection.d.ts`：`getDefaultNetSync()` @9、`getNetCapabilitiesSync()` @10，均需 `ohos.permission.GET_NETWORK_INFO`（normal/system_grant，`@since 8`）。
- `ets/api/@ohos.zlib.d.ts`：`compressFiles(inFiles, outFile, options)` @12。
- `hms/ets/api/@hms.collaboration.systemShare.d.ts`：`SharedData`/`SharedRecord`/`ShareController.show()` @11（4.1.0），syscap `SystemCapability.Collaboration.SystemShare`。
- `native/sysroot/usr/include/hitrace/trace.h`：`OH_HiTrace_StartTrace/FinishTrace` @10、`OH_HiTrace_StartAsyncTrace/FinishAsyncTrace/CountTrace` @10、`StartTraceEx/StartAsyncTraceEx` @19。
- `toolchains/hdc.exe` 3.2.0f：`hdc list targets -v`、`hdc install -r`、`hdc shell`、`hdc file send/recv`、`hdc bugreport`、`hdc hilog`。

---

## 1. 测试与性能基础设施（共享）

### 1.1 测试金字塔与职责边界

| 层 | 工具 | 覆盖 | 证据 | 运行时机 |
|---|---|---|---|---|
| 静态 | tsc/ESLint/自定义 lint、资源键扫描、禁语扫描 | 硬编码字符串、缺失资源、禁用词、许可证头 | CI 日志 + 报告 | 每 PR |
| 单元 | Hypium（`@ohos/hypium`）+ ArkTS | 解析、状态机、错误分类、编码/排序、时间格式 | JUnit 风格报告 | 每 PR |
| UI | UiTest（`@ohos.UiTest`）+ Hypium | 控件存在、文本、可点击、焦点、页面流转 | `dumpLayout`、截图、日志 | 每 PR/每里程碑 |
| 白盒性能 | PerfTest（`@ohos.test.PerfTest`，API 20+） | 代码段耗时、CPU、内存、启动/页面切换/列表 FPS | `PerfMeasureResult` | 每日/里程碑 |
| 场景性能/功耗 | DevEco Testing、Profiler、SmartPerf | 启动、帧、卡顿、CPU/GPU、内存、功耗、温度 | `.perfdata`、trace、报告 | M1.5 |
| 稳定性 | DevEco Testing 稳定性（8h 建议）+ 自研脚本 | 崩溃、冻屏、资源过载、内存泄漏、seek/切轨 | HTML 报告 + 日志 | M1.5 |
| 真机能力 | 设备矩阵 + 片源矩阵 + netcopilot | 硬解、HDR、4K60、后台、音频路由、多窗口/折叠；**投屏/SMB/DLNA 为 M2** | 证据包 | M1.5 |

- **禁止**：用 UI 测试的“控件存在”代替功能正确性；用 PerfTest 的 `DURATION` 代替端到端首帧；用模拟器截图代替真机 HDR/硬解；用一次运行代替 5 次中位数。
- **测试专用代码**：`TestHooks`、伪随机种子、固定时钟、网络注入、能力覆写只在 `debug`/`ohosTest` 构建启用；Release 构建必须可证明不包含测试后门（构建产物扫描 + 源码条件编译）。
- **可重复性**：每次证据必须记录构建 ID、设备型号/API/芯片、片源 SHA-256、网络 profile、执行人、日期；详见 T-06。

### 1.2 测试入口与命令行（本机 hdc 3.2.0f 已核实命令形态）

```bash
# 设备与安装
hdc list targets -v
hdc install -r entry-default-signed.hap
hdc shell aa test -b <bundle> -m <module> -s unittest OpenHarmonyTestRunner -s timeout 60000

# UI 测试产物（具体子命令以设备 uitest 版本为准，待验证）
hdc shell uitest dumpLayout -p /data/local/tmp/layout.json
hdc shell uitest screenCap -p /data/local/tmp/screen.png
hdc file recv /data/local/tmp/layout.json ./evidence/

# 日志与现场（清理/落盘开关先看 hilog -h，不同版本参数不同）
hdc shell hilog -h
hdc shell hilog
hdc bugreport ./evidence/bugreport.zip

# 系统 trace（类别名以设备 hitrace -h 为准，待验证）
hdc shell hitrace -t 10 -b 8192 gfx graphic view ace input ability
hdc file recv /data/local/tmp/<trace>.ftrace ./evidence/
```

- `aa test` 的 `-s` 参数、`uitest` CLI 子命令、`hitrace` 类别名在不同 API 版本可能变化；每次执行前用 `hdc shell aa help`、`hdc shell uitest -h`、`hdc shell hitrace -h` 固化为本机脚本，不把未验证命令写进 CI 硬编码。
- 应用内打点统一 `HiTraceMeter`（`@ohos.hiTraceMeter`，`@since 8`）与 native `OH_HiTrace_*`（`@since 10`）；span 名规范：`HP.<domain>.<action>`，taskId 用会话 ID 的低 31 位；Release 默认只保留低频关键 span，可用开关关闭。

### 1.3 测试资产治理

- 资产清单 `testdata/manifest.json`：`id/name/container/codec/resolution/fps/bitDepth/hdr/audio/tracks/duration/bitrate/sha256/license/source`。
- 片源分三档：`smoke`（<20MB，可入仓）、`full`（本地 NAS/对象存储，按需下载）、`licensed`（HDR/杜比/DTS 等受限样本，不随包分发）。
- 测试工具（FFmpeg CLI 等）只用于 CI/开发机生成 1.2x 码率变体；**不得把 GPL/nonfree 工具链或其产物打进 HAP**。生成 H.264 优先用 BSD 的 OpenH264 或系统编码器；生成后必须 `ffprobe` 记录实际码率/GOP/色彩标记。
- 每个片源必须有“预期结果”字段：可播放/应报错/应回退/应提示不支持；不允许“只要不崩就算过”。

---

## 2. 本域功能条目（T-01..T-10）

### T-01 i18n 简中/繁中/英

- **优先级 / 里程碑**: P0 · M1-C
- **验收等级**: E（三语资源、切换、格式化、回退可在模拟器/`hdc` 验收；系统语言/地区变更后的持久化需 D 复核）
- **用户行为**: 首次启动按系统语言选择简中/繁中/英；设置页提供“跟随系统 / 简体中文 / 繁體中文 / English”；选择后界面文案、日期、数字、文件大小、播放时长、权限说明、错误文案、无障碍标签全部切换；重启后保持；系统语言变化时按“跟随系统”更新。切换期间不丢播放状态；若当前引擎/页面不支持热更新，提示“将重启界面以应用语言”，但播放会话不中断。
- **实现方案**: Engine A/B/C = N/A（非播放路径）。ArkTS + ResourceManager + `@ohos.i18n` + `@ohos.intl`。
  - 资源目录：`resources/base/`（英文兜底）、`resources/zh_Hans/`、`resources/zh_Hant/`、`resources/en_US/`；所有 UI 文案走 `$r('app.string.xxx')`，禁止拼接；复数用 `plural.json` + `getPluralStringValue($r('app.plural.xxx'), n)`。
  - 语言偏好存 `preferences`（例如 `app_language = system|zh-Hans|zh-Hant|en`）。启动：先读偏好；显式语言在 `onWindowStageCreate`、`loadContent` 完成后调用 `ApplicationContext.setLanguage(...)`；跟随系统不调用 `setLanguage`，必要时在冷启动前用 `i18n.System.setAppPreferredLanguage('default')` 清除应用级偏好。
  - 系统语言变化：在 `UIAbility.onConfigurationUpdate(newConfig)` 读取 `Configuration.language`，若是“跟随系统”则重载当前页面文案；不重建播放器。
  - 格式化：日期用 `Intl.DateTimeFormat(locale, { year:'numeric', month:'short', day:'numeric' })`；数字/文件大小用 `Intl.NumberFormat`；排序用 `Intl.Collator(locale, { numeric:true, sensitivity:'base' })`；时间码（0:12:34）固定 ASCII，读屏标签用本地化口语（“12 分 34 秒”）。
- **HarmonyOS API**:

| API | @since | 权限 | 设备/错误 |
|---|---|---|---|
| `i18n.System.getSystemLanguage()` | 9 | 无 | `SystemCapability.Global.I18n` |
| `i18n.System.getPreferredLanguageList()` | 9 | 无 | — |
| `i18n.System.getSystemLocaleInstance()` | 20 | 无 | 替代 `getSystemLocale()`（@20 废弃） |
| `i18n.System.setAppPreferredLanguage(language)` | 11 | 无 | 401/890001；仅冷启动生效；`default` 表示跟随系统 |
| `ApplicationContext.setLanguage(language)` | 11 | 无 | 16000011；仅主线程、窗口已加载 |
| `resourceManager.getStringSync(resId, ...args)` | 10 | 无 | 401/9001001/9001002/9001006/9001007 |
| `resourceManager.getPluralStringValue(resource, num)` | 9 | 无 | 资源缺失回退 |
| `Intl.DateTimeFormat/NumberFormat` | 6 | 无 | — |
| `Intl.Collator` | 8 | 无 | `numeric/collation` 选项 |
| `i18n.System.is24HourClock()` | 9 | 无 | 12/24 小时制 |
| `Configuration.language` / `UIAbility.onConfigurationUpdate` | 9 | 无 | 系统语言变化 |

- **最佳实践**: 只写资源键，不写中文/英文常量；占位符用 `%1$s` 并保留参数顺序，禁止“前半句 + 文件名 + 后半句”；翻译文件带 `description` 注释；繁中按台湾/香港用词复核（“設定/影片/網路”等），不做机械 s2t；技术词（HDR10、AV1、SMB）保留原文并在术语表登记；不按语言改业务逻辑，只改文案与格式；`Intl` formatter 缓存复用，不在 build/每帧创建；中文文件名排序可用 `Intl.Collator('zh-Hans', { collation:'pinyin', numeric:true })`（`@ohos.intl` 支持 `pinyin/stroke/zhuyin`）。
- **最新特性**: API 20 提供 `getSystemLocaleInstance()`，优先使用；API 24 起 `i18n` 多接口标注 `@crossplatform`；API 26 新增 `Configuration.fontWeightScale`，可与大字体一起做排版测试。HarmonyOS 6.0/6.1/7 的资源限定词规则一致；无新的“应用内语言包”公开 API，语言包热更新不做承诺。
- **动效 / 视觉 / 触觉**: 语言切换不做整页位移动画；内容区 150ms 透明度交叉淡入，避免文字闪烁；OSD 文案直接替换，不缩放；无触觉反馈。
- **失败 / 降级**: 缺键 → 回退 `base`（英文）；`base` 也缺 → Release 显示“文本暂不可用”，Debug 显示键名；`setLanguage` 失败（16000011）→ 保留旧语言并提示重启；非法 locale（890001）→ 忽略并记录；繁中资源缺失 → 回退简中（产品可接受），但必须在资源检查中报错；不支持的系统语言 → 英文。
- **性能预算**: 单次字符串查找 <1ms；首屏语言初始化 <20ms；语言切换 UI 更新 <300ms；`Intl` formatter 创建 <2ms/个且缓存；语言资源内存 <5MB；不因切换触发播放器重建。
- **测试与验收**:
  - E：三语逐页截图对比；资源键 100% 覆盖（`base/zh_Hans/zh_Hant/en_US` 键集合一致）；长文案 1.4x 不截断；日期/数字/12-24 小时/文件大小/时长；`setLanguage` 后当前页立即更新；重启保持；系统语言切换（模拟器设置）后“跟随系统”更新；非法 locale 不崩。
  - D：真机系统语言/地区/12-24 小时制切换、重启、跨应用分享后的语言一致性；未验收。
- **风险 / Spike**: `setLanguage` 与 `setAppPreferredLanguage` 的“跟随系统”语义存在一次冷启动延迟风险，需真机验证；资源限定词目录名必须严格匹配 `zh_Hans/zh_Hant`（不是 `zh-CN`）；繁中翻译质量与字体覆盖；部分系统组件（分享面板、权限弹窗）语言由系统决定，应用无法保证一致。

### T-02 字符串外置 / pseudo-l10n / RTL 准备

- **优先级 / 里程碑**: P0 · M1-C
- **验收等级**: E（字符串扫描、pseudo-l10n、RTL 伪语言、文件名编码可在模拟器/单测验收；真实 RTL 语言不在 M1 范围）
- **用户行为**: 用户不直接看到 pseudo-l10n；开发/测试构建可开启“伪本地化”与“RTL 预览”，看到加长、带重音/括号的文案和镜像布局；文件名含 GBK/Big5/UTF-8 时正确显示、搜索、排序；不会因非法文件名崩溃或显示乱码方块。
- **实现方案**: Engine A/B/C = N/A。ArkTS + 构建脚本 + `@ohos.util` + `@ohos.i18n` + ArkUI 布局。
  - 字符串外置：CI 扫描 `.ets/.ts` 中的 CJK 与用户可见英文常量（排除日志 TAG、资源键、协议名、单位符号），命中即失败；资源键命名 `模块_页面_语义`；占位符/复数/参数类型写入资源注释。
  - pseudo-l10n：Debug/测试构建用构建期脚本生成 `pseudo` 资源（`[!! Ŝêtŧîñĝş !!]` 风格、长度 ×1.4、保留 `%1$s`），或运行时 `PseudoLocalizer` 包装 `getString`；Release 强制关闭。扫描所有页面是否截断/换行/按钮溢出。
  - RTL 准备：根容器 `direction(Direction.Auto)`；用 `LocalizedPadding`/`LocalizedMargin`（`@since 12`）替代 `left/right`；图标用 `Image.matchTextDirection(true)`（`@since 7`）仅镜像方向性图标，媒体缩略图/海报不镜像；`i18n.isRTL(locale)` 判断；Debug 开关强制 `Direction.Rtl` 做伪 RTL。
  - 文件名编码：统一 `FileNameCodec.decode(bytes, source)`：先 `TextDecoder.create('utf-8', { fatal:true })`；失败按来源尝试 `gb18030`→`big5`→`shift_jis`；`String.prototype.normalize('NFC')`；控制字符/路径分隔符转义；保留原名显示，搜索用折叠大小写 + `Intl.Collator`；无法判定时显示 UTF-8 替换字符 + “编码”菜单，让用户手动选择 GB18030/Big5/UTF-8。
  - 来源策略：本地文件系统返回字符串，默认 UTF-8；SMB2 名称为 UTF-16LE，由 libsmb2 转 UTF-8，异常名拒绝；WebDAV 按 XML 声明/`filename*` 解析，禁止无依据猜 GBK；DLNA title 按 XML 编码，失败回退 UTF-8。
- **HarmonyOS API**:

| API | @since | 权限 | 说明 |
|---|---|---|---|
| `util.TextDecoder.create(encoding, options)` | 9 | 无 | 支持 `utf-8/gbk/gb18030/big5/shift_jis` 等 |
| `util.TextDecoder.decodeToString(input, options)` | 12 | 无 | 替代 `decodeWithStream` |
| `TextDecoderOptions` | 11 | 无 | `fatal`、`ignoreBOM` |
| `i18n.isRTL(locale)` | 7 | 无 | `SystemCapability.Global.I18n` |
| `CommonMethod.direction(Direction.Auto/Rtl)` | 7 | 无 | 组件级镜像 |
| `LocalizedPadding`/`LocalizedMargin` | 12 | 无 | `start/end` 自动镜像 |
| `Image.matchTextDirection(true)` | 7 | 无 | 仅方向性图标 |
| `Intl.Collator(locale, {numeric, sensitivity})` | 8 | 无 | 文件名排序 |

- **最佳实践**: 不翻译日志、资源键、协议名、编解码器名、文件扩展名；占位符不拆句；pseudo-l10n 只进测试包；RTL 用 start/end，不用 `left/right`；文件名排序用 `numeric:true`（`第2集` < `第10集`）；不做 Unicode 兼容归一化（NFKC）以免改变显示，搜索可另行折叠；文件名长度按 UTF-8 字节限制并截断显示，不改原值。
- **最新特性**: API 20 支持运行时资源 overlay `resourceManager.addResource(path)`（@10，可用于测试语言包/主题包，但不得作为正式分发机制）；API 23/26 无 pseudo-locale 系统 API，必须自研；HarmonyOS 7 的镜像能力覆盖 Row/Column/List/Navigation/Slider 等，自定义 Canvas 需自行镜像。
- **动效 / 视觉 / 触觉**: pseudo-l10n/RTL 预览不加入动画；RTL 切换用 200ms 淡入，不做水平翻转动画（避免眩晕）；N/A（用户不可见）。
- **失败 / 降级**: 编码判定失败 → 手动编码菜单 + 替换字符 + 日志（`%{private}`）；文件名过长 → 中间省略，保留扩展名；RTL 镜像导致图标方向错误 → 该图标关闭 `matchTextDirection`；pseudo-l10n 资源缺失 → 回退正常资源，测试仍继续。
- **性能预算**: 单文件名解码 <0.2ms；1 万条列表解码+排序 <300ms（后台线程）；内存增量 <8MB；不阻塞首帧。
- **测试与验收**:
  - E：CJK/英文常量扫描 0 命中；三语资源键一致；pseudo-l10n 1.4x 所有 P0 页面无截断；RTL 伪语言下播放器控件不重叠；GBK/Big5/UTF-8/非法字节文件名显示与搜索；NFC 组合字符；`第2集/第10集` 排序；`..`/控制字符/超长名不越界。
  - D：真实阿拉伯语/希伯来语（未来）、SMB 共享中的中文/日文文件名、WebDAV 非 UTF-8 名；未验收。
- **风险 / Spike**: 系统无 pseudo-locale，需自研构建脚本；RTL 真实语言未在 M1 承诺；文件名原始字节在部分 URI 路径可能已被系统转成字符串，无法还原编码，需在 Picker/SMB/WebDAV 三层分别验证；`TextDecoder` 对非法字节的 `fatal` 行为需单测锁定。

### T-03 读屏语义 / 焦点顺序

- **优先级 / 里程碑**: P0 · M1-C/M1.5
- **验收等级**: E（语义、焦点顺序、键盘、动态播报可在模拟器+UiTest 验收）；读屏真机行为 D 未验收
- **用户行为**: 开启屏幕朗读后，焦点按“返回 → 标题 → 视频画面 → 进度 → 播放/暂停 → 上一集/下一集 → 字幕 → 音轨 → 倍速 → 投屏 → PiP → 全屏”移动；每个控件朗读“名称 + 角色 + 状态 + 值”，例如“播放，按钮，已暂停”“进度，滑块，12 分 34 秒，共 1 小时 2 分”；双击激活；面板打开后焦点进入面板并被限制，关闭后回到触发按钮；所有手势都有等价按钮/菜单；播放/暂停/切轨/错误用短播报，不打断用户。
- **实现方案**: Engine A/B/C = N/A（UI 层；播放状态来自 06 的 `PlayerUiState`，不直接读引擎）。ArkUI + `@ohos.accessibility` + UiTest。
  - 语义：每个可操作控件设置 `accessibilityText`（动作+对象）、`accessibilityRole`（@18）、`accessibilityDescription`（后果/提示）、`accessibilityLevel`；开关类设置 `accessibilityChecked`/`accessibilitySelected`（@13）；进度条额外用 `accessibilityStateDescription`（@23）或 `accessibilityText` 拼值；装饰性层设 `accessibilityLevel('no')`，面板容器设 `accessibilityGroup(true)`。
  - 焦点：按业务顺序声明节点；面板/弹窗用 `focusScopeId`（@12）+ `FocusController.requestFocus(key)`（@12）；`defaultFocus` 只在首次进入；2in1/键盘用 `tabIndex`（@9）与 `onKeyEvent`（@7）；关闭面板恢复触发点。
  - 动态播报：`accessibility.sendAccessibilityEvent({ type:'announceForAccessibility', bundleName, triggerAction, textAnnouncedForAccessibility })`（@9/@12）；只在状态跃迁时播报，限流 ≥1s；`isScreenReaderOpenSync()`（@18）/`on('screenReaderStateChange')`（@18）开启时延长 OSD 自动隐藏、显示“更多操作”按钮、禁用只靠手势的入口。
  - 测试侧：`AccessibilityExtensionAbility`（@9）做事件监听；UiTest `getText/getDescription/getBounds/isChecked/isSelected` 做标签/尺寸断言；`dumpLayout` 存档。
- **HarmonyOS API**:

| API | @since | 权限 | 说明 |
|---|---|---|---|
| `accessibilityText/accessibilityGroup/accessibilityLevel` | 12 | 无 | 核心语义 |
| `accessibilityDescription` | 10 | 无 | 补充后果 |
| `accessibilityRole` | 18 | 无 | 按钮/滑块/进度等 |
| `accessibilityChecked/Selected` | 13 | 无 | 开关/选中态 |
| `accessibilityTextHint` | 12 | 无 | 操作提示 |
| `accessibilityStateDescription` | 23 | 无 | 复杂状态文本 |
| `accessibilityScrollTriggerable` / `accessibilityUseSamePage` | 18 | 无 | 滚动/同页 |
| `onAccessibilityFocus` | 18 | 无 | 焦点回调 |
| `accessibilityActionIntercept` | 20 | 无 | 拦截无障碍动作 |
| `accessibilityFocusDrawLevel` | 19 | 无 | 焦点框层级 |
| `tabIndex/defaultFocus` | 9 | 无 | 键盘/初始焦点 |
| `focusScopeId/focusScopePriority` | 12 | 无 | 焦点域 |
| `UIContext.getFocusController().requestFocus(key)` | 12 | 无 | 主动聚焦 |
| `accessibility.isScreenReaderOpenSync()` | 18 | 无 | 读屏状态 |
| `accessibility.on('screenReaderStateChange')` | 18 | 无 | 读屏变化 |
| `accessibility.isOpenAccessibilitySync()` | 10 | 无 | 任一无障碍服务 |
| `accessibility.sendAccessibilityEvent()` | 9 | 无 | 主动播报 |
| `EventInfo.textAnnouncedForAccessibility` | 12 | 无 | 播报文本 |
| `AccessibilityExtensionAbility` | 9 | 无（独立扩展） | 测试监听 |

- **最佳实践**: 一个逻辑控件只保留一个可聚焦节点；`accessibilityText` 不要重复可见文本；进度条朗读“已播放/总时长”，不要每 100ms 更新（限 1s）；不要自动把焦点移到广告/推荐；错误弹窗必须主动聚焦并提供“重试/返回”；字幕默认不逐句播报（会淹没控件），只播报“字幕已开启/切换为英文”；触控目标建议 ≥44vp（主播放键 ≥48vp，HDS 规范复核，待验证）；高对比度/大字体下焦点框仍可见；键盘快捷键与读屏不冲突。
- **最新特性**: API 18 的 `accessibilityRole`/`onAccessibilityFocus`/`accessibilityScrollTriggerable` 提升控件语义；API 19 `accessibilityFocusDrawLevel` 解决焦点框被视频层遮挡；API 20 `accessibilityActionIntercept` 可拦截/改写动作；API 23 `accessibilityStateDescription` 适合“缓冲 45%”这类复合状态。6.1/7 的屏幕朗读对动态内容更敏感，需以真机为准。
- **动效 / 视觉 / 触觉**: 焦点框 150ms 淡入，不做缩放；焦点移动不改变控件位置；播报不伴随震动；触觉反馈只在用户主动点击时（VIBRATE 权限，见 06），读屏焦点移动不震动。
- **失败 / 降级**: 读屏关闭时语义属性保留但无播报；缺少 `accessibilityText` 时回退可见文本；焦点丢失时回到页面首个控件并播报“已回到播放器”；面板关闭后 `requestFocus` 失败则聚焦播放键；`sendAccessibilityEvent` 401 时静默降级（不阻断播放）；API <18 不调用 role/focus API。
- **性能预算**: 语义树更新 <4ms/次；进度/时间标签更新 ≤1 次/s；播报队列 ≤1 条/s；OSD 大字体/读屏模式下不触发每帧布局；CPU 增量 <2%。
- **测试与验收**:
  - E：UiTest 遍历 P0 页面，断言每个交互控件 `getText/getDescription` 非空、`getBounds` ≥44vp、开关 `isChecked/isSelected` 正确；Tab 顺序 = 设计顺序；面板焦点陷阱与恢复；三语标签；3.2x 字体；键盘 Enter/Space/方向键；`dumpLayout` 归档。
  - D：真机“屏幕朗读”逐页走查（首页、播放器、播放列表、字幕面板、设置、错误页、权限引导）；双击/滑动/焦点手势；动态播报；耳机/蓝牙；未验收。
- **风险 / Spike**: 读屏对 `accessibilityText` 与可见文本的优先级/重复播报行为需真机确认；UiTest 无法读取完整无障碍树，需 `AccessibilityExtensionAbility` 辅助；视频 Surface 层可能拦截焦点框；`accessibilityStateDescription` 仅 API 23+。

### T-04 大字体 / 高对比 / 减少动效

- **优先级 / 里程碑**: P0 · M1-C
- **验收等级**: E（字体缩放、布局、对比度、动效降级可在模拟器验收）；系统“长辈模式/高对比度”真机 D 待验证
- **用户行为**: 系统字体放大到 3.2x 时，标题、列表、播放器控件、错误页均可读且不截断；播放器 OSD 可换行/滚动，不遮挡关键画面；高对比度文字模式下文字/图标/焦点框清晰；开启“减少动画”后，页面转场、OSD 弹入、列表动效降为淡入/直切，播放控制反馈仍保留。
- **实现方案**: Engine A/B/C = N/A。ArkTS + app.json5 配置 + ArkUI + `@ohos.accessibility` + `@ohos.settings`（仅读取兜底）。
  - app 级：`AppScope/app.json5` 增加 `"configuration": "$profile:configuration"`；`AppScope/resources/base/profile/configuration.json` 设 `fontSizeScale: "followSystem"`、`fontSizeMaxScale: "3.2"`。禁止全局 `nonFollowSystem`。
  - 组件级：文本用 `fp`；标题/按钮用 `maxFontScale`（@12）只在空间确实受限处限制，且提供信息面板/滚动作为等价路径；避免固定高度，使用 `Flex({wrap})`、`GridRow` 断点、`Scroll`；`Text` 的关键文案不设 `maxLines(1)`；时间码可 `maxFontScale(1.75)`，但读屏标签与信息面板提供完整值。
  - 高对比：所有颜色用系统语义色/资源色（`$r('sys.color...')` 或自定义高对比 token）；不仅靠颜色区分状态（加图标/边框/文字）；文字对比度 ≥4.5:1，大文本 ≥3:1，非文本控件/焦点框 ≥3:1（WCAG 2.2 AA）；SDK 无公开“高对比是否开启”查询，不做运行时分支，直接按高对比标准设计。
  - 减少动效：API 23+ 用 `accessibility.isAnimationReduceEnabledSync()` + `onAnimationReduceStateChange()`；API 20 用 V-02 应用内“完整/减少/关闭”开关；可 best-effort 读取 `settings.getValueSync(context, settings.display.ANIMATOR_DURATION_SCALE, '1')`（@7，@deprecated 21，读取可能受限，待验证），值为 `0` 时视为减少。
- **HarmonyOS API**:

| API | @since | 权限 | 说明 |
|---|---|---|---|
| app.json5 `configuration` / `fontSizeScale` / `fontSizeMaxScale` | — | 无 | 默认 nonFollowSystem；3.2 上限 |
| `Configuration.fontSizeScale` | 12 | 无 | 配置下发 |
| `ApplicationContext.setFontSizeScale(scale)` | 13 | 无 | 16000011；主线程 |
| `UIContext.isFollowingSystemFontScale()` | 13 | 无 | 是否跟随系统 |
| `UIContext.getMaxFontScale()` | 13 | 无 | 最大倍率 |
| `Text.maxFontScale(scale)` | 12 | 无 | 单组件上限 |
| `accessibility.isAnimationReduceEnabledSync()` | 23 | 无 | 减少动效 |
| `accessibility.onAnimationReduceStateChange()` | 23 | 无 | 变化监听 |
| `settings.getValueSync(context, name, def)` | 10/11 | 无（读） | `ANIMATOR_DURATION_SCALE` 已废弃，需兜底 |
| `@ohos.graphics.text.setTextHighContrast()` | 20 | 无 | 仅 Drawing 文本，不是 ArkUI 开关 |

- **最佳实践**: 不全局禁用字体缩放；不用 `vp` 写正文；不用固定 `height` 卡文本；关键按钮在 3.2x 下仍可点击；列表项允许两行/三行；播放器 OSD 在 3.2x 下改为底部可滚动控制面板；高对比度下避免纯色块无边框；减少动效时保留“状态变化”的淡入与触觉；闪烁频率 <3Hz（WCAG 2.3.1）；自动播放/循环必须有暂停入口（WCAG 2.2.2）。
- **最新特性**: API 23 提供系统级“减少动画”查询/监听（6.1）；API 26 官方文档提供 `senior_mode` 元数据（`independent_control`）用于长辈模式独立控制，但本机 SDK 26 modulecheck 未检出该键，标“待验证”；API 20 的 `graphics.text.setTextHighContrast` 只用于自绘文本，不能替代 ArkUI 高对比测试；HarmonyOS 7 的 HAE 将高对比/大字体/简化动画做成系统级一键设置，应用必须按最严条件设计。
- **动效 / 视觉 / 触觉**: 字体缩放 N/A（即时布局）；高对比 N/A；减少动效：页面转场 0ms 直切或 100ms 淡入，OSD 弹入 100ms opacity，列表 0ms，禁止 spring/parallax/缩放；完整动效 250ms（V-01）；触觉不因减少动效关闭，保留播放/暂停轻震（VIBRATE）。
- **失败 / 降级**: 未声明 configuration → 默认不跟随系统，直接判失败并修复；3.2x 下布局溢出 → 允许滚动，不允许裁切关键信息；`setFontSizeScale` 失败 → 使用系统配置，不阻断；减少动效 API 不可用 → 应用开关；`settings` 读取被拒 → 仅应用开关；高对比未知 → 两种模式都测。
- **性能预算**: 3.2x 首屏布局 <16ms/帧，滚动掉帧 <1%；OSD 重排 <1 次/交互；字体放大不增加 >20MB 内存；减少动效下动画 CPU <1%。
- **测试与验收**:
  - E：`fontSizeScale` 1/1.15/1.3/1.45/1.75/2/3.2 七档逐页截图；无文本裁切/重叠；主按钮可点击；高对比 token 对比度计算（4.5:1/3:1）；减少动效下页面/OSD/列表无 spring；开关切换即时生效；三语 + 大字组合。
  - D：真机系统字体/高对比度/减少动画/长辈模式开关；重启保持；未验收。
- **风险 / Spike**: 3.2x 下播放器 OSD 的空间冲突最大，需专门布局；高对比度无检测 API；`ANIMATOR_DURATION_SCALE` 读取在非系统应用可能被限制；`senior_mode` 元数据需在 API 26 真机验证；`fontSizeMaxScale` 上限会与“完整无障碍”评审冲突，需产品确认按 3.2 设计。

### T-05 设备 / 片源 / 网络测试矩阵

- **优先级 / 里程碑**: P1 · M1-C（矩阵与脚本）/ M1.5（真机执行）
- **验收等级**: E（模拟器矩阵、错误路径、脚本）；D（设备/片源/网络真机项全部未验收）；C（解码/HDR/协议能力依赖）
- **用户行为**: 用户在不同设备、片源、网络下打开播放器，看到与能力一致的播放/降级/错误提示；不因设备差异出现崩溃、黑屏、无声、卡死；弱网下有明确缓冲/重试/降级，不假装“秒开”。
- **实现方案**: Engine A/B/C 按片源路由（A 默认；B 补 AVI/WMV/RMVB/FLV 等本地/HTTP 传统容器；C 负责 SMB（M2）/RTSP/RTMP（M3））；测试侧用能力探测 + 矩阵驱动。
  - 设备矩阵：见 2.1；每台设备先跑 `CapabilitySnapshot`（API、芯片、RAM、屏幕、刷新率、HDR、解码器、权限、系统版本），生成 `device.json`。
  - 片源矩阵：见 2.2；每个片源记录 `expectedEngine`、`expectedResult`、`expectedAcceptance`、`sha256`；用 `ffprobe` 记录实际 codec/profile/level/pix_fmt/bitrate/fps/color。
  - 网络矩阵：见 2.3；优先 `netcopilot`（官方 API 20+，仅手机/平板），其次测试主机 `tc netem`/代理限速；模拟器网络面板只做功能烟测，不作为 D 证据。
  - 测试驱动：`TestMatrixRunner` 读取 manifest，逐条打开/seek/切轨/退出，记录状态、错误码、首帧、seek 时延、缓冲次数；失败自动截图 + 日志 + `dumpLayout`。
- **HarmonyOS API**:

| API/工具 | @since | 权限 | 设备限制/错误 |
|---|---|---|---|
| `deviceInfo.sdkApiVersion/deviceType` | 6 | 无 | 用于版本/形态门控 |
| `display.getDefaultDisplaySync()` | 9 | 无 | 刷新率/分辨率 |
| `display.refreshRate` / `hdrFormats` | 7 / 11 | 无 | HDR 能力 |
| `display.supportedRefreshRates` | 20 | 无 | 60/120Hz 判定；API20+ |
| `net.connection.getDefaultNetSync()` | 9 | `ohos.permission.GET_NETWORK_INFO`（normal/system_grant） | 201/2100002/2100003 |
| `net.connection.getNetCapabilitiesSync()` | 10 | 同上 | 带宽/网络类型 |
| `netcopilot`（shell） | 20（官方） | 无 | 仅手机/平板；命令参数待验证 |
| `OH_AVCodec_GetCapability*` / `OH_AVCapability_IsHardware` | 10 | 无 | native 解码能力探测 |
| `hdrCapability.HDRFormat` | 11 | 无 | HLG/HDR10/HDR Vivid 枚举 |

- **最佳实践**: 先探测再承诺；每个片源必须有“预期失败”用例；设备矩阵按 API 代际分层，不按品牌堆叠；网络测试固定屏幕亮度/音量/电量/温度，避免污染；每轮先冷启动、清后台、关自动更新；测试资产用 SHA-256 固定，不用“最新版”URL；失败用例保留原始码流前 10MB + 完整日志（不把受版权保护的完整片源入仓）。
- **最新特性**: `netcopilot` 是 API 20 起的官方网络模拟能力，支持开发者选项与 `hdc shell netcopilot`，含电梯/地铁/高铁/地下车库等预设，可自定义；API 26 的 `display.supportedRefreshRates` 可判定 120Hz；API 23/26 的设备形态（折叠/2in1）需单独矩阵，不混入 phone 结论。
- **动效 / 视觉 / 触觉**: N/A（测试基础设施）；测试报告 UI 用 200ms 进度、无假动画；失败项红色 + 图标双编码，不只靠颜色。
- **失败 / 降级**: 设备不具备能力 → 记录 C/未验收，不降级成“通过”；`netcopilot` 不可用 → 改用主机代理并标注方法差异；代理不可用 → 跳过网络项并标“未验收”；片源缺失 → 记录 `BLOCKED`，不用替代片源冒充；矩阵执行中断 → 保留已完成项，支持断点续跑。
- **性能预算**: 矩阵单条用例启动 <5s（不含片源下载）；100 条用例 <30min（不含 8h soak）；能力探测 <2s/设备；证据包 <20MB/条（截断日志）。
- **测试与验收**: 见下方矩阵与每行的通过标准；E 只覆盖模拟器可播放的 1080p30 H.264 与错误路径；D/C 全部需要真机/能力证据。
- **风险 / Spike**: 无真机导致设备/片源/网络矩阵几乎全为“未验收”，这是 M1.5 最大风险；`netcopilot` 自定义场景是否支持精确 1% 丢包/50ms 抖动待验证；模拟器网络面板不等价于射频弱网；HDR/杜比/DTS 测试片源有版权与许可风险；AV1/VP9/VVC 设备能力差异大。

#### 2.1 设备矩阵（当前全部未验收）

| ID | 设备档 | 参考 | API | 屏幕/刷新 | 必测项 | 状态 |
|---|---|---|---|---|---|---|
| DEV-01 | 模拟器 Phone | DevEco Emulator | 20/23/26 | 1080×2340 / 60Hz | 1080p30 H.264 软解、UI、错误路径、i18n、a11y 语义 | E 可执行 |
| DEV-02 | 旗舰 Phone | Kirin 9xxx / 12GB | 26 | 120Hz LTPO、HDR Vivid | 硬解、4K60、HDR10/HLG/Vivid、PiP、后台、投屏、功耗 | D 未验收 |
| DEV-03 | 中端 Phone | Kirin/骁龙 / 8GB | 23 | 60/120Hz | 1080p/4K30、字幕、倍速、弱网、投屏 | D 未验收 |
| DEV-04 | 基线 Phone | 入门 / 6GB | 20 | 60Hz | 兼容性、解码回退、低内存、API20 差异 | D 未验收 |
| DEV-05 | 平板 | 12" / 8GB+ | 23/26 | 120Hz | 多窗口、横屏、触控/键盘、HDR、分屏 | D 未验收 |
| DEV-06 | 折叠 | 内折/外折 | 23/26 | 内屏 120Hz | 折叠态切换、姿态、Surface 重建、方向锁 | D 未验收 |
| DEV-07 | 2in1 | 键盘/鼠标 | 20/26 | 60/120Hz | 键鼠焦点、多窗口、分享/Open With、性能 | D 未验收 |
| DEV-08 | TV | — | —（M3 不承诺） | 1080p/4K | D-pad 焦点、无触摸、无 PiP；仅 M3 | 不承诺/未验收 |

每台设备必须记录：`deviceInfo.deviceType/marketName/productModel/sdkApiVersion`、芯片、RAM、屏幕分辨率/刷新率、`display.hdrFormats`、解码器能力、系统补丁、是否 root/开发者模式。

#### 2.2 片源矩阵（核心 31 条，含 1 条选择性 HDR10+/DV）

| ID | 片源/容器/编码/音轨 | 预期引擎 | 验收 | 观测点 |
|---|---|---|---|---|
| SRC-01 | MP4 H.264 1080p30 8Mbps AAC 2.0 | A | E | 基线首帧/seek/音画同步 |
| SRC-02 | MP4 H.264 4K30 AAC | A | D/C | 解码能力、掉帧、内存 |
| SRC-03 | MP4 HEVC 4K60 HDR10 10bit EAC3 | A | D/C | HDR 元数据、60fps、EAC3 |
| SRC-04 | MP4 HEVC 1080p HLG 10bit | A | D/C | HLG 映射、SDR 回退 |
| SRC-05 | MP4 AV1 4K30 | A（若有解码器） | C/D | 能力探测、回退提示 |
| SRC-06 | WebM VP9 1080p30 | A/B | C | 容器/解码支持 |
| SRC-07 | MKV H.264 1080p + AAC + SRT/ASS | A | E | 字幕轨、样式、切轨 |
| SRC-08 | MKV HEVC 4K60 HDR10 + TrueHD 7.1 | A | C/D | TrueHD 支持/降级、HDR |
| SRC-09 | MKV H.264 + PGS | A + 05 | C | PGS 解码；P1 |
| SRC-10 | TS H.264/AAC | A | E | 容器解析、seek |
| SRC-11 | FLV H.264/AAC（本地 + HTTP） | A | E/C | HTTP-FLV、重连 |
| SRC-12 | AVI Xvid/MP3 | B（M2） | C | 只补系统不支持容器 |
| SRC-13 | WMV/WMA | B（M2） | C | 同上 |
| SRC-14 | RMVB/RM | B（M2） | C | 同上 |
| SRC-15 | VVC/H.266 MP4 | A（探测后拒绝） | C | 明确“不支持”，不崩溃 |
| SRC-16 | AC3/EAC3 封装 MKV/TS | A | C | API 22+ EAC3 能力 |
| SRC-17 | DTS/DTS-HD/TrueHD | A/B | C | API 23+；直通实验 |
| SRC-18 | AudioVivid | A | C | API 11+；设备能力 |
| SRC-19 | FLAC 24bit/192kHz 立体声 | A | D | 高采样率、无声/爆音 |
| SRC-20 | HLS fMP4/TS + AES-128 | A | E/D | 播放列表、密钥、切换 |
| SRC-21 | DASH | A | C | AVPlayer DASH 边界待验证 |
| SRC-22 | HTTP progressive MP4 + Range | A | E | Range、seek、断点 |
| SRC-23 | SMB/WebDAV 文件 | C/A | C | M2；吞吐、URI、鉴权 |
| SRC-24 | RTSP/RTMP | C | C | M3；协议/首帧 |
| SRC-25 | 0 字节/截断/损坏/错误扩展名 | A/B | E | 错误分类、重试、无崩溃 |
| SRC-26 | 10bit 4:2:0/4:2:2/4:4:4 100Mbps | A/B | C | 解码/带宽/掉帧 |
| SRC-27 | 双音轨/双字幕 | A | E | 切换、记忆、回滚 |
| SRC-28 | 24p/25p/50p/60p | A | D | cadence、抖动 |
| SRC-29 | 2h+ 长片 + 章节 | A | E | 时长/章节/续播 |
| SRC-30 | 1.2x 码率变体（同分辨率/GOP） | A/B | D | 弱网缓冲、码率上限 |
| SRC-31 | MP4 HEVC HDR10+/Dolby Vision Profile 8.1（选择性） | A | C | HDR10+/DV 能力；不承诺全 Profile |

#### 2.3 网络条件矩阵

| ID | Profile | 参数 | 预期 | 通过标准（建议） |
|---|---|---|---|---|
| NET-01 | LAN/千兆 | 0 丢包/0 抖动 | 基线 | 首帧 ≤1s，0 缓冲 |
| NET-02 | WiFi 5/6 | 0.1% 丢包/10ms 抖动 | 正常 | 首帧 ≤1.5s，缓冲 0–1 |
| NET-03 | 1.2x 码率 | 带宽=1.2×平均码率，0.2% 丢包/20ms | 边界 | 10min 缓冲 ≤2 次，无致命错误 |
| NET-04 | 官方目标弱网 | 1% 丢包/50ms 抖动 | 可播放 | 首帧 ≤3s，10min 缓冲 ≤3 次，seek 成功率 ≥99% |
| NET-05 | 强弱网 | 5% 丢包/200ms 抖动 | 降级 | 不崩溃；重试/降清晰度提示；可退出 |
| NET-06 | 带宽不足 | 0.8×码率 | 持续缓冲 | 明确缓冲态；不无限转圈；可切源 |
| NET-07 | 移动网络 | 3G 384kbps/300ms/2% | 低码率 | 同 NET-04，允许更慢 |
| NET-08 | 网络切换 | WiFi↔蜂窝/飞行模式 | 恢复 | 5s 内恢复或明确错误；不双声 |
| NET-09 | 服务端异常 | DNS 失败/TLS 失败/403/404/500/Range 忽略 | 错误态 | 分类提示；重试有效；不泄露 URL 凭据 |
| NET-10 | netcopilot 预设 | 电梯/地铁/高铁/地下车库 | 真实场景 | 与 NET-04/05 同口径；仅手机/平板 |

- 网络测试工具优先级：`netcopilot`（官方，API 20+，手机/平板）> 测试主机 Linux `tc netem`（`loss 1%`、`delay 50ms 10ms distribution normal`）> 代理限速（Charles/Clumsy 等，社区方案，标注来源）> 模拟器网络面板（仅烟测）。不得在设备上直接 `tc`（非 root，命令不可用/不可信）。
- 1.2x 码率片源必须用同一源、同分辨率/帧率/GOP 转码，`ffprobe` 记录实际平均码率；HLS 用多码率 variant，验证 ABR 切换而非只测单码率。

- **矩阵补充风险 / Spike**: `netcopilot` 自定义参数是否可精确设置 1% 丢包 + 50ms 抖动；API 20 设备是否都有该工具；2in1/TV 无官方弱网工具；HDR/DTS/杜比样本许可；**设备矩阵目前为空，owner/到位日期见 `ROADMAP.md` §3.6 台账；M1.5 入口以 DEV-02..07 至少各 1 台为硬条件**。

### T-06 E/D/C 验收证据

- **优先级 / 里程碑**: P1 · M1-C（模板与 CI 校验）/ M1.5（真机证据）
- **验收等级**: E（流程/模板/CI 可验收）；D/C 的真实证据需设备与能力
- **用户行为**: N/A（内部流程）。审阅者能在 1 分钟内回答：这条功能在哪个构建、哪台设备、哪个片源、什么网络下、由谁、何时、用什么证据通过了哪个等级。
- **实现方案**: 流程 + 仓库内 JSON 证据索引 + CI 校验；不写业务代码。
  - 每条证据一个 `evidence/<ID>/<YYYYMMDD>-<device>-<build>/manifest.json`；字段：`id/featureId/level(E|D|C)/status(PASS|FAIL|BLOCKED|未验收)/buildId/bundleVersion/device/asset/networkProfile/case/result/metrics/artifacts/sha256/executor/date/reviewer/notes`。
  - 证据文件：`app.log`（截断）、`result.json`（断言/指标）、`screen.png`（仅 UI）、`layout.json`（UiTest）、`trace.ftrace`/`perfdata`（性能）、`report.html`（稳定性）；大文件放外部存储，manifest 记录 URI + SHA-256。
  - CI：JSON Schema 校验、必填字段、等级与证据类型匹配（D 必须有真机型号/API；C 必须有探测输出；E 不得宣称硬解/HDR/功耗）；`claims matrix` 只允许引用 `status=PASS` 且 `level` 匹配的证据。
- **HarmonyOS API**: N/A（证据来自 `deviceInfo`、`bundleManager.getBundleInfoForSelf` @9、`display`、`hilog`、PerfTest/UiTest/Profiler 产物）。
- **最佳实践**: 一证据一结论；不合并多个设备到一个“通过”；失败也归档；证据与构建绑定，代码变更后旧证据自动标“过期”；审阅者抽查原始产物而不是只看结论；敏感信息按 T-08 脱敏；证据保留 1 年或到下一次大版本。
- **最新特性**: 无系统 API；DevEco Testing/Profiler 报告可作为附件；API 20+ 的 PerfTest 结果可直接序列化进 `result.json`。
- **动效 / 视觉 / 触觉**: N/A。
- **失败 / 降级**: 证据缺失 → 状态 `未验收`，不得写通过；设备不可用 → `BLOCKED`；构建不可复现 → 证据作废；指标波动大 → 增加样本到 5 次并记录 P50/P95；证据泄漏隐私 → 重新脱敏并追责。
- **性能预算**: 生成/校验证据 <1s/条；CI 全量校验 <30s；单证据包 <20MB；不阻塞开发。
- **测试与验收**:
  - E：Schema 校验 100% 通过；随机抽 30 条证据人工复核，必须能复现结论；所有 P0 功能有 E 证据；所有 D 项在没有真机时状态为“未验收”。
  - D：M1.5 每条 D/C 证据含设备型号/API/构建/SHA/日期/执行人；抽 10% 复跑一致。
- **风险 / Spike**: 证据造假/过期；大文件存储；隐私脱敏不彻底；无真机导致 D 集长期空白；CI 只校验格式不校验真实性，需人工抽查。

### T-07 claims matrix / 不夸大

- **优先级 / 里程碑**: P1 · M1-C
- **验收等级**: E（文案/矩阵/CI 可验收）
- **用户行为**: 用户在关于页、README、更新日志、设置“能力”页看到的每一句能力描述，都能对应到证据；不支持/未验收的能力不会出现“支持/全支持/极致”等词；C 项明确“取决于设备/片源”，并提供探测/降级说明。
- **实现方案**: 文档 + `docs/claims.yaml`（或 JSON）+ CI 禁语扫描 + 发布检查表；不写业务代码。所有用户可见能力文案从 claims matrix 取，禁止各页面自行编写。生命周期：claim 提议 → 绑定 `evidenceId` → 技术/产品复核 → 发布 → 构建/设备/系统版本变化即过期；过期 claim 自动隐藏。
- **HarmonyOS API**: N/A。
- **最佳实践**:
  - “支持”的定义：在至少一台目标设备上以 D 证据通过；只有 E 证据只能写“功能预览/模拟器验证”。
  - “兼容”的定义：能解析/给出明确错误，不承诺播放。
  - “实验”的定义：入口可见但默认关闭或有明确风险提示，不进入承诺。
  - “未验收”不得对外出现；内部文档可以写。
  - C 项必须带运行时探测：解码器/HDR/DRM/协议/API 版本，探测失败回退并提示。
- **最新特性**: N/A；能力页可展示 API 版本与探测结果，但不得把“探测到”写成“保证可用”。
- **动效 / 视觉 / 触觉**: 能力页用表格/标签（支持/实验/不支持），颜色 + 文字 + 图标三重编码；切换筛选 150ms 淡入；无触觉。
- **失败 / 降级**: 文案缺证据 → 删除或改“未验收”；CI 命中禁语 → 阻断合并；C 项缺探测 → 阻断；D 项缺真机 → 只能内部可见；用户质疑 → 指向证据 ID。
- **性能预算**: 文案扫描 <5s/仓库；能力页加载 <200ms；无运行时开销。
- **测试与验收**:
  - E：`claims.yaml` 每条有 `evidenceId/level/scope/date/build`；禁语扫描 0 命中；所有 P0 能力有对应行；C 行含“取决于设备”与探测点；D 行在无证据时隐藏/标“未验收”。
  - D：发布前人工复核 100% 对外文案；未验收。
- **风险 / Spike**: 产品/宣传压力导致夸大；编解码器专利（HEVC/VVC/Dolby/DTS）与“支持”表述混淆；开源许可证不等于专利授权；未来上架需重写文案。

#### 2.4 claims matrix（示例骨架）

| Claim ID | 允许表述 | 禁止表述 | 证据/等级 | 状态 |
|---|---|---|---|---|
| CLM-FMT-01 | 支持 MP4/MKV/TS 常见 H.264/H.265 播放，具体以设备能力探测为准 | 全格式支持、万能播放器 | SRC-01/07/10；E/D | 内部可用，D 未验收 |
| CLM-AV1-01 | AV1 仅在具备 AV1 解码能力的设备上启用 | 支持 AV1、AV1 全设备 | SRC-05；C | 待设备 |
| CLM-HDR-01 | HDR10/HLG 需设备与片源同时支持，不满足时输出 SDR | HDR 全支持、杜比视界全支持 | SRC-03/04；C/D | 待设备 |
| CLM-4K-01 | 4K60 仅在 M1.5 基准通过的设备上宣称 | 4K60 无压力、性能极致 | SRC-03；D | 未验收 |
| CLM-AUD-01 | AC3/EAC3/DTS/TrueHD 取决于系统版本与设备解码能力 | 全音频格式、无损全支持 | SRC-16/17；C | 待设备 |
| CLM-PERF-01 | 在 <设备> 上实测首帧 <X>ms（构建/日期） | 秒开、零卡顿、比 XX 快 | T-13；D | 未验收 |
| CLM-LANG-01 | 提供简体中文/繁體中文/English 界面 | 支持所有语言 | T-01；E | E 可用；D 未验收 |
| CLM-SEC-01 | 不申请 READ_IMAGEVIDEO/READ_AUDIO 等受限媒体权限 | 绝对安全、零风险 | X-01..X-04；E | 可用 |
| CLM-CAST-01 | 投屏为实验特性，依赖目标设备与网络 | 全设备投屏、稳定投屏 | C-05；C/D | 未验收 |
| CLM-DRM-01 | DRM 内容仅走 AVPlayer 路径，Native 引擎不承诺 | 全 DRM 支持、绕过限制 | K-01/02；C | 待设备 |
| CLM-NET-01 | 支持 HTTP/HLS/DASH/HTTP-FLV 的常见场景，DRM/直播/低延迟能力取决于系统 | 所有流媒体协议、全直播支持 | SRC-20/21、SRC-11；E/D/C | 待设备 |
| CLM-BOX-01 | AVI/WMV/RMVB/FLV 等由 Engine B 在 M2 best-effort 补齐 | 全容器支持、万能播放 | SRC-12..14；C | M2 未开始 |
| CLM-SUB-01 | SRT/VTT/ASS/SSA/基础 SMI/SUB best-effort；PGS/VobSub/TTML 为 M2 | 全字幕格式、全特效字幕 | SRC-07/09；E/D/C | 部分 E，D 未验收 |
| CLM-BG-01 | 后台/PiP/息屏音频取决于设备、系统版本与连续任务政策 | 全场景后台、任何设备 PiP | T-14、C-08..C-11；D | 未验收 |
| CLM-SMB-01 | 仅 SMB2/3，禁用 SMB1/guest/NTLMv1；吞吐取决于网络与设备 | 全 SMB 版本、任何 NAS 满速 | SRC-23；C/D | M2 未开始 |
| CLM-PRIV-01 | 不申请受限媒体权限，媒体库走 Picker/沙箱；诊断需用户确认 | 绝对隐私、零风险、无日志 | T-08、11 章；E | 内部可用 |

### T-08 诊断 / 反馈导出

- **优先级 / 里程碑**: P0 · M1-C
- **验收等级**: E（错误分类、包结构、脱敏、分享入口可在模拟器验收）；D（真机系统分享/日志完整性/跨应用）
- **用户行为**: 在错误页/设置页点“导出诊断” → 看到包含内容说明与隐私提示 → 选择“基础/详细” → 生成进度 → 系统分享面板或保存到文件 → 成功/取消；用户可先预览包内清单；不包含媒体内容、字幕全文、账号密码、完整 URL 查询串。
- **实现方案**: Engine A/B/C 通过统一 `PlaybackDiagnostics` 接口上报状态/错误/引擎/轨道/统计；ArkTS + Kit 导出；native 引擎补充 codec/surface/协议事件。诊断包在 `cacheDir` 生成，分享后/7 天后删除。
  - 包结构：`manifest.json`、`device.json`、`capability.json`、`app.log`（hilog 环形缓冲，≤2MB）、`playback.jsonl`（状态/seek/切轨/错误，≤2000 条）、`crash/*.log`（faultLogger）、`perf.jsonl`（可选）、`README.txt`（字段说明）。
  - 脱敏：URL 只保留 scheme+host+path 模板，去掉 query/fragment/userinfo；本地路径替换为 `<sandbox>/<hash>`；文件名默认不导出（用户勾选后才导出 basename）；IP/MAC/SN/IMEI/ODID/账号/令牌/Cookie/PIN 永不导出；SMB 用户名/域/共享密码永不导出；字幕文本/媒体元数据不导出。
  - 收集：`hilog` + `hiAppEvent.write`（关键事件）+ `faultLogger.query`（崩溃）+ `hidebug.getPss/getCpuUsage`（快照）+ `bundleManager`/`deviceInfo`/`display`/`i18n`/`thermal`/`batteryInfo` + 可选 `net.connection`（需声明 GET_NETWORK_INFO）。
- **HarmonyOS API**:

| API | @since | 权限 | 说明/错误 |
|---|---|---|---|
| `hilog.debug/info/warn/error/fatal` | 7 | 无 | `%{private}` 默认脱敏；domain 0x0–0xFFFF |
| `hiAppEvent.write(info)` | 9 | 无 | 11100001/11101001–11101006 |
| `faultLogger.query(FaultType)` | 9 | 无 | 崩溃/JS 异常日志 |
| `hidebug.getPss()` | 8 | 无 | 内存快照 |
| `hidebug.getCpuUsage()` | 9 | 无 | CPU 快照 |
| `bundleManager.getBundleInfoForSelf()` | 9 | 无 | 版本/构建 |
| `deviceInfo.*` | 6 | 无 | 型号/API/OS |
| `display.getDefaultDisplaySync()` | 9 | 无 | 分辨率/刷新/HDR |
| `thermal.registerThermalLevelCallback()` | 9 | 无 | 温度等级 |
| `net.connection.getDefaultNetSync()` | 9 | `GET_NETWORK_INFO` | 201/2100002/2100003；未声明则跳过 |
| `zlib.compressFiles(inFiles, outFile, options)` | 12 | 无 | 压缩失败需兜底 |
| `systemShare.ShareController.show()` | 11（HMS） | 无 | 1003702001/1003702002；`canIUse` 门控 |

- **最佳实践**: 只在用户主动触发时收集；先预览再分享；本地生成、不上传；日志用 `%{private}`，不要把整个 URL/路径当 `%{public}`；错误分类用稳定枚举（`category` + `code`），不要只写 message；包内 `manifest` 带 `redactionVersion`；分享后删除临时文件；限制 5MB，超限按时间截断并注明；压缩在 TaskPool/Worker，不阻塞 UI。
- **最新特性**: API 23 的 ShareKit 增强（分享面板/多选等）与 API 26 的 UDMF URI 授权策略可改善跨应用分享，但本域只依赖 `systemShare` @11 的稳定子集；API 20 的 HiAppEvent 跨平台标注可用于统一事件；不引入云诊断。
- **动效 / 视觉 / 触觉**: 生成进度环 200ms 一次更新，不伪造百分比；成功 Toast 1.5s；失败用红色图标 + 文本；触觉：开始/完成轻震（可选，VIBRATE）。
- **失败 / 降级**: 分享不可用 → 保存到 Downloads/文件选择器；压缩失败 → 导出未压缩 JSONL；faultLogger 为空 → 在 manifest 标注；日志超限 → 截断并记录丢弃条数；无网络权限 → 省略 network 段并提示；磁盘满 → 清理旧诊断包后重试。
- **性能预算**: 收集 <500ms；2MB 包压缩 <1s；UI 不冻结；CPU 增量 <5%；内存峰值 <20MB。
- **测试与验收**:
  - E：构造格式错误/网络错误/权限拒绝/DRM/解码失败/崩溃六类；包结构完整；URL/路径/文件名/令牌/IP 脱敏断言；分享取消/成功；超限截断；无网络权限；压缩失败注入；zip 可解开。
  - D：真机系统分享面板、跨应用接收、日志完整性、崩溃现场、2in1/平板；未验收。
- **风险 / Spike**: 日志中仍可能残留 PII（URL path、文件名、SMB 域）；`faultLogger` 在不同 API 的字段差异；`systemShare` 在模拟器/2in1 可用性；诊断包被用户误分享；GET_NETWORK_INFO 是否值得为诊断新增权限需产品确认。

### T-09 无障碍 / i18n 审计

- **优先级 / 里程碑**: P1 · M2（M1-C 做首轮基线）
- **验收等级**: E（自动检查/清单/截图）；读屏、系统高对比、长辈模式 D 未验收
- **用户行为**: N/A（内部审计）；用户间接受益：每个里程碑后无障碍/i18n 不回退。
- **实现方案**: 审计清单 + 自动化 + 人工走查；不写业务代码。
  - 自动：硬编码字符串扫描、资源键一致性、禁语扫描、UiTest 标签/尺寸/顺序、对比度脚本（token 计算）、字体七档截图 diff、pseudo-l10n/RTL 截图。
  - 人工：真机读屏逐页、键盘/2in1 走查、高对比/减少动效/长辈模式、三语母语审校、文件名编码样本。
  - 缺陷分级：P0 阻断（无可朗读标签、焦点陷阱、关键文案截断、崩溃）；P1 必须修（顺序不合理、重复播报、对比度不足）；P2 优化（措辞、次要图标）。

| 审计类别 | 检查点 | 工具/证据 | 等级 |
|---|---|---|---|
| 语义/角色/状态 | 每个交互控件有名称/角色/状态；开关/选中正确；装饰层不抢焦点 | UiTest `getText/getDescription/isChecked/isSelected` + `dumpLayout` | E |
| 焦点顺序/陷阱/恢复 | 顺序符合视觉；弹窗焦点限制；关闭回触发点；无键盘陷阱 | UiTest + 真机键盘/读屏 | E/D |
| 读屏播报 | 状态变化短播报；不重复；限流；字幕不逐句轰炸 | `AccessibilityExtensionAbility` + 真机屏幕朗读 | D |
| 触控目标 | 主控件 ≥48vp、次控件 ≥44vp；间距不误触 | UiTest `getBounds` | E |
| 大字体 | 1/1.15/1.3/1.45/1.75/2/3.2 七档不截断；OSD 可滚动 | 截图 diff + 真机字体设置 | E/D |
| 对比度 | 文字 4.5:1、大文本 3:1、非文本/焦点 3:1 | token 计算 + 高对比真机 | E/D |
| 减少动效 | 非必要动效降为 0/100ms；保留状态反馈 | `isAnimationReduceEnabledSync` + 真机 | E/D |
| 高对比 | 语义色/边框/图标可辨；不只靠颜色 | 真机高对比开关 | D |
| 键盘/2in1 | Tab 顺序、Enter/Space、方向键、快捷键、无陷阱 | 2in1 真机 | D |
| RTL 准备 | start/end、图标镜像、无 left/right 硬编码 | 伪 RTL 截图 | E |
| 三语 | 键 100% 覆盖、无硬编码、母语审校、长度膨胀 | 资源扫描 + 截图 | E |
| 文件名编码 | UTF-8/GBK/Big5/非法字节显示、搜索、排序 | 单测 + 文件样本 | E |
| 错误/权限文案 | 可理解、可操作、不泄露路径/凭据 | 错误用例 | E |
| 字幕/音轨入口 | 可读、可切换、不可用置灰并有说明 | UiTest + 真机 | E/D |
| 自动播放/闪烁 | 可暂停；闪烁 <3Hz；无无限循环装饰动画 | 真机/录屏 | E/D |

- **HarmonyOS API**: 同 T-03/T-04；UiTest `getText/getDescription/getBounds/isChecked/isSelected/dumpLayout`；`AccessibilityExtensionAbility` @9；无权限。
- **最佳实践**: 每次发布前跑同一清单；问题单必须带页面/语言/字体倍率/设备/录屏；修复后回归同清单；清单版本化；不把“读屏能读”当作唯一标准，还要检查焦点顺序和操作可达性；i18n 审校由母语者做，不只用机器翻译。
- **最新特性**: API 23 减少动效、API 26 长辈模式元数据（待验证）；HarmonyOS 7 HAE 系统级高对比/大字体/简化动画；6.1 屏幕朗读对动态内容播报更积极，需回归。
- **动效 / 视觉 / 触觉**: N/A（审计本身）；审计报告用文字 + 图标 + 颜色，支持大字。
- **失败 / 降级**: 审计发现 P0 → 阻断里程碑；设备不可用 → 标“未验收”，不得跳过；工具误报 → 人工复核并记录；翻译缺失 → 回退英文并开单。
- **性能预算**: 自动检查 <5min；截图 diff <2min；不影响构建。
- **测试与验收**:
  - 清单：见上表 15 类，逐项有工具/证据/等级。
  - E：自动项 100% 通过；P0 页面人工走查；三语截图。
  - D：真机读屏/高对比/长辈模式/2in1 键盘；未验收。
- **风险 / Spike**: 清单腐化；人工走查主观；UiTest 读不到无障碍树；不同 API 读屏行为差异；翻译审校资源不足。

### T-10 合规 / 许可证 / 上架边界复核

- **优先级 / 里程碑**: P1 · M2
- **验收等级**: E（清单/扫描/文档可验收）；真实法律意见/专利授权为外部依赖
- **用户行为**: N/A（内部/分发边界）；个人使用/内部测试，不上架华为应用市场；未来上架必须重新评审。
- **实现方案**: 合规清单 + SBOM + 许可证扫描 + 构建产物检查 + 隐私/权限复核；不写业务代码。
  - 许可证矩阵核对 FFmpeg 的 LGPL 配置、动态 `.so`、源码、构建脚本、重链接材料和 NOTICE。其他核对项包括 libsmb2（按 K-38 核对锁定源码与 LGPL，CVE-2025-57632 覆盖待验，SMB 禁用直到 G-E2）、libcurl（MIT-like，精确 pin）、Hypium（Apache-2.0）、HarmonyOS SDK/HDS（华为专有，按 SDK 许可）、字体（只打包 OFL/Apache 字体，系统字体不重分发）、TMDB/Trakt（P1/P2，遵守 API 条款与署名）和 DLNA/UPnP（只做发现和控制，不复制规范文本）。[K-37 构建配置](12-build-native.md#k-37-ffmpeg-lgpl-构建配置) · [K-38 构建配置](12-build-native.md#k-38-libsmb2--libcurl-构建与-pin)
  - 专利：HEVC/VVC（Access Advance/Via LA 等池）、Dolby（DV/Atmos）、DTS、AC3 等，开源许可证不等于专利授权；只使用系统解码器，不捆绑第三方编解码二进制；内部使用也需评估所在司法辖区；本文件不构成法律意见。
  - 隐私/权限：不申请 `READ_IMAGEVIDEO`/`READ_AUDIO`；Picker/沙箱复制；诊断显式同意；默认无遥测/无账号；日志 `%{private}`；TLS 校验；cleartext 限制。
  - 上架触发条件：公开发布、应用市场、收费、云服务、遥测、TV/DRM/编解码器分发、第三方 SDK 增加——任一触发重新评审。
- **HarmonyOS API**: N/A（合规/构建）；构建产物检查用 `readelf -d`/`nm -D`/`ldd`（WSL2）核对动态库依赖与 GPL 符号；SBOM 用 CycloneDX；CVE 用 OSV/Grype/trivy。
- **最佳实践**: 每个第三方依赖有版本 pin/SHA/许可证/NOTICE；源码包可重构建；Release 关 debug/coredump；不把 GPL 工具产物打进 HAP；不在仓库放受限测试片源；未来上架前做隐私政策、权限说明、SDK 清单、软件著作权/商标评估。
- **最新特性**: HarmonyOS 6/6.1/7 对权限与隐私提示更严格；API 26 的分享/URI 授权策略影响跨应用数据边界；HDS/UI Design Kit 为专有 SDK，需逐符号门控并保留移除方案。
- **动效 / 视觉 / 触觉**: N/A。
- **失败 / 降级**: 许可证不明 → 不引入；GPL/nonfree 命中 → 阻断构建；SBOM 缺项 → 阻断发布；专利未评估 → 不作为对外卖点；权限超范围 → 移除功能而不是加权限；上架边界变化 → 重新走完整评审。
- **性能预算**: N/A（合规扫描 <10min/CI）。
- **测试与验收**:
  - E：`NOTICE`/源码包/构建脚本齐全；许可证扫描 0 未声明；SBOM 覆盖 100% 动态库；`readelf` 无 GPL 依赖；权限清单与 11 章一致；隐私/诊断文案可追溯；claims matrix 与 T-07 一致。
  - D：未来真机/上架前由法务/合规复核；当前无。
- **风险 / Spike**: FFmpeg LGPL 重链接合规；libsmb2 许可证版本；HDS 专有 SDK；HEVC/VVC/Dolby/DTS 专利池；字体许可；TMDB/Trakt 条款；未来上架被拒；测试片源版权。

---

## 3. 协同条目（T-11..T-15；92/94 主责）

> 说明：`92-performance.md` 与 `94-test-matrix.md` 已产出；数值以 92 §3.3/§5、脚本以 94 §12 为准；T-11..T-15 的状态与证据仍写入 T-06 证据库。

### T-11 性能预算与测量

- **优先级 / 里程碑**: P0 · M1-C（预算/埋点）/ M1.5（真机基准）
- **验收等级**: E（埋点/预算检查/模拟器相对回归）；D（真机绝对指标未验收）
- **用户行为**: 起播、seek、切轨、打开面板不出现可感知卡顿；掉帧/发热/耗电在预算内；低端设备自动降级而不是硬撑。
- **实现方案**: 统一 `PerfProbe`（ArkTS `hiTraceMeter` @8 + native `OH_HiTrace_*` @10）记录 `open/startRenderFrame/seek/seekDone/trackSwitch/buffering/error`；PerfTest（@20）跑代码段；Profiler/SmartPerf/hitrace 采集系统指标；DevEco Testing 场景性能/功耗。
- **HarmonyOS API**: `@ohos.hiTraceMeter` @8；`@ohos.hidebug` `getPss` @8/`getCpuUsage` @9；`@ohos.test.PerfTest` @20；`@ohos.display` @9；`@ohos.thermal` @8；`@ohos.batteryInfo`；native `hitrace/trace.h` @10/19。无权限（PerfTest 仅测试构建）。
- **最佳实践**: 指标必须端到端（用户点击→首帧），不能只测 API 返回；5 次取 P50/P95；固定亮度/音量/电量/温度/后台；冷启动与热启动分开；Release 埋点可关闭；不把 trace 打进用户日志。
- **最新特性**: PerfTest @20 提供代码段/CPU/内存/启动/页面切换/列表 FPS；API 20 `display.supportedRefreshRates` 识别 120Hz；API 23/26 设备性能差异需重新基线。
- **动效 / 视觉 / 触觉**: 性能预算约束动效：完整动效 250ms、减少 100ms/0ms；掉帧 >1% 时禁用 blur/spring；触觉不增加帧开销。
- **失败 / 降级**: 超标 → 降级（V-13/T-12）；无法测量 → 标“未验收”；模拟器结果只做相对回归；不伪造达标。
- **性能预算**: 数值唯一源为 92 §3.3；本行不另立绝对值：冷启动 `PB-START-01/02`；本地打开→首帧 `PB-OPEN-01` 300/500/800ms（1080p30 H.264）；HTTP `PB-OPEN-02` 800/1200/2000ms；seek `PB-SEEK-01/02/03/04`；掉帧 `PB-FRAME-*`；A/V drift `PB-AV-01/02`；PSS `PB-MEM-01/02` 180/250/350MB、400/500/600MB；CPU `PB-DEC-01/02` 15/25/35%、45/60/75%；功耗 `PB-PWR-01` 2.5/3.0/4.0W；字幕单帧 ≤4ms。D 未验收。
- **测试与验收**: E：埋点齐全、单位/时间戳正确、模拟器相对回归；D：T-13 基准 + 5 次 P50/P95 + 设备/构建/片源证据；未验收。
- **风险 / Spike**: 无真机；Profiler/SmartPerf 版本差异；PerfTest 测不到渲染管线端到端；120Hz 掉帧阈值需按帧预算重算。

### T-12 设备分级 / 自动降级

- **优先级 / 里程碑**: P0 · M1-C
- **验收等级**: E（分级/降级策略/提示可验收）；C（解码/内存/屏幕能力）；D（真机效果未验收）
- **用户行为**: 低端设备自动关闭重特效/减少预加载/降低字幕渲染开销，并明确提示“已为你优化画质/性能”；用户可在设置中恢复；不出现“越降越卡”。
- **实现方案**: `DeviceTier` 由 `deviceInfo.sdkApiVersion`、RAM、CPU 核数/频率、屏幕、解码器能力、`display.hdrFormats`、`thermal` 共同评分；降级顺序：HDS/材质特效 → blur/光效 → 缩略图/海报预取 → 字幕阴影/描边 → 并发解码/预加载 → 播放分辨率建议（不擅自改片源）。Engine A/B/C 共享 tier，但 Native 引擎可单独限制队列。
- **HarmonyOS API**: `deviceInfo` @6；`display` @9；`thermal` @8；`@ohos.systemCapability`/`canIUse`；native `OH_AVCapability_IsHardware` @10。无权限。
- **最佳实践**: 分级只影响体验，不影响正确性；降级可逆；提示不打扰；不按品牌歧视；保留日志；每次启动重新评估（内存/热状态会变）。
- **最新特性**: API 26 设备形态/性能差异；6.1/7 的材质/光效更重，需 V-13 门控；HDS 不可用时移除。
- **动效 / 视觉 / 触觉**: 低端关闭 blur/spring/粒子；保留 100ms 淡入；触觉不降级（成本低）；提示 Toast 200ms。
- **失败 / 降级**: 误判 → 设置项可覆盖；能力探测失败 → 保守档；热节流 → 动态降级并提示；降级后仍卡 → 暂停特效并记录。
- **性能预算**: 分级计算 <50ms；降级决策 <1 次/会话；不增加首帧。
- **测试与验收**: E：三档模拟（内存/API/能力覆写）验证降级顺序与提示；D：低端/旗舰真机对比；未验收。
- **风险 / Spike**: 无真机无法校准分档；`deviceInfo` 不直接给 RAM/CPU 频率（需 native/系统参数，待验证）；用户反感“被降级”。

### T-13 首帧 / seek / 启动 / 内存 / 功耗基准

- **优先级 / 里程碑**: P0 · M1.5
- **验收等级**: D（全部未验收）；E 仅埋点/流程
- **用户行为**: 同一片源/设备/构建下，指标可重复；用户感知与数据一致。
- **实现方案**: Engine A/B/C 共用同一埋点契约：A 用 AVPlayer 事件，B/C 在 Native 引擎回调同一 `PerfProbe`。5 轮冷启动 + 5 轮热启动；每轮 10min 播放 + 3 次 seek（10%/50%/90%）；高速相机 240fps 拍屏幕（叠加时间码）测首帧/卡顿；外部 USB 功率计测整机功耗；Profiler/SmartPerf 采 CPU/GPU/PSS/温度；hitrace 采 RenderService/ACE 时序；结果写 T-06 证据。
- **HarmonyOS API**: 同 T-11；`batteryInfo` 电压/温度、`thermal` 等级；无权限。
- **最佳实践**: 固定屏幕亮度 50%/音量 30%/飞行模式/WiFi 固定 AP/电量 >80%/温度 <35°C；每次冷启动前清后台/重启；相机与设备同步时间码；功耗测 10min 稳定段，去掉首尾 30s；报告 P50/P95/最大值。
- **最新特性**: 120Hz 设备需同时报 60/120Hz 结果；HDR 模式单独测；API 23+ 系统统计可交叉验证（见 06 的 `getPlaybackStatisticMetrics` @23）。
- **动效 / 视觉 / 触觉**: N/A（测量）；测试视频叠加时间码不参与产品。
- **失败 / 降级**: 相机丢帧 → 用设备录屏 + 时间戳交叉；功率计不可用 → 用电池电流估算并标“估算”；温度失控 → 暂停并记录；结果波动 >20% → 增加样本/检查环境。
- **性能预算**: 同 T-11；另加启动响应/完成时延、seek 成功率、缓冲比、热节流时间。
- **测试与验收**: D：DEV-02..07 每台 ≥5 次；报告含原始 trace/视频/功率曲线；未验收。
- **风险 / Spike**: 无真机/功率计/高速相机；HDR 拍摄色彩影响人工判读；不同系统版本调度差异；测试成本高。

### T-14 稳定性 soak / 1000 seek / 100 切轨

- **优先级 / 里程碑**: P0 · M1.5
- **验收等级**: D（全部未验收）
- **用户行为**: 长时间播放、频繁拖动、反复切轨后不崩、不卡死、不越来越卡、不严重发热/耗电。
- **实现方案**: Engine A/B/C 均需进入 soak：A 用 AVPlayer 循环/切源，B/C 由 Router 暴露同一测试入口。
  - 8h soak：DevEco Testing 稳定性基础质量测试（官方建议 8h），循环播放 1080p30 H.264，叠加前后台切换/网络切换/息屏/通知；监控崩溃、冻屏、PSS、native heap、fd/线程数、温度。
  - 1000 seek：随机位置，前向/后向/暂停中/播放中/精确 seek 混合；记录成功率、P95、卡死、最终 A/V drift。
  - 100 切轨：音轨/字幕轨/视频轨交替（按片源能力），记录切换时延、失败回滚、字幕重同步、音频不断。
- **HarmonyOS API**: 同 T-11；`hidebug.getPss` @8；`faultLogger` @9；`thermal` @8；UiTest 驱动；PerfTest 可选。无权限（测试构建）。
- **最佳实践**: 每次运行前重启/清缓存/电量 >80%/温度正常；失败即存现场（日志/截图/`dumpLayout`/trace）；统计“恢复成功率”而不只是“崩溃次数”；8h 内至少一次网络切换/后台；1000 seek 分 10 组，组间休息避免热节流掩盖。
- **最新特性**: DevEco Testing 稳定性可检测资源过载/内存泄漏（官方）；API 26 内存泄漏测试要求 HarmonyOS 7+（社区转述，待验证）；PerfTest 不适合 8h，需外部工具。
- **动效 / 视觉 / 触觉**: N/A。
- **失败 / 降级**: 崩溃/冻屏 → P0 阻断；PSS 8h 增长 >10% 或 >50MB → P0；fd/线程持续增长 → P0；seek 成功率 <99.5% → P1；切轨失败 >1% → P1；热节流导致降级 → 记录但不判失败。
- **性能预算**: 8h 崩溃 0、冻屏 0；PSS 增长 ≤10%/≤50MB；seek 成功率 ≥99.5%，**本地 P95 ≤500ms（92 裁决；目标 350ms；关键帧/精确子集按 PB-SEEK-01/02）**，网络 P95 ≤1.5s；切轨成功率 ≥99%，P95 ≤2s；A/V drift ≤40ms；温度 ≤45°C（机身，待校准）。
- **测试与验收**: D：8h × 至少 2 台设备；1000 seek × 2 轮；100 切轨 × 2 轮；证据含报告/日志/曲线；未验收。
- **风险 / Spike**: 无真机；8h 测试成本；热节流/电量影响；第三方片源循环版权；DevEco Testing 版本/设备要求（HarmonyOS 5.0+）。

### T-15 自动化 / hdc / UI 测试 / 错误注入

- **优先级 / 里程碑**: P1 · M2
- **验收等级**: D（真机自动化/错误注入未验收）；E 可做脚本骨架/模拟器
- **用户行为**: N/A（内部）；发布前自动跑回归，错误注入不导致崩溃/数据损坏。
- **实现方案**: Engine A/B/C 的打开/seek/切轨统一由 EngineRouter 测试入口驱动，A 走 AVPlayer，B/C 走 Native 测试钩子；测试框架为 Hypium 单测 + UiTest 驱动 + PerfTest 白盒 + `hdc shell aa test`。错误注入：网络（netcopilot/代理/DNS/TLS/403/404/500/Range 忽略）、权限拒绝（Picker/通知/网络）、进程被杀、低存储、后台/息屏、重启、多窗口、折叠态、时区/语言/字体切换。
- **HarmonyOS API**: `@ohos.UiTest` @9；`@ohos.hypium`（ohpm 依赖，版本 pin）；`@ohos.test.PerfTest` @20；`abilityDelegatorRegistry`/`AbilityDelegator.executeShellCommand`（@9）；`hdc` 3.2.0f。无权限（测试构建）。
- **最佳实践**: 测试选择器用稳定 ID/语义，不用坐标；每个用例独立清理；失败自动截图/日志；CI 分 smoke/nightly；不把真机测试塞进每次 PR；错误注入要可恢复；测试数据用 manifest。
- **最新特性**: PerfTest @20；UiTest 的 `dumpLayout`/`screenCap` 便于证据；API 26 多窗口/折叠需新增用例；netcopilot 可脚本化弱网。
- **动效 / 视觉 / 触觉**: N/A。
- **失败 / 降级**: 设备离线 → 跳过并标 BLOCKED；自动化不稳定 → 隔离 flaky 用例，不直接删除；权限拒绝 → 断言错误提示与恢复路径；注入后状态不一致 → P0。
- **性能预算**: smoke <10min；nightly <60min；单用例超时 60s；不污染用户数据。
- **测试与验收**: E：脚本骨架在模拟器跑通；D：真机 smoke/nightly、错误注入矩阵、重启/多窗口/折叠；未验收。
- **风险 / Spike**: 无真机；UiTest 选择器受 UI 重构影响；`aa test` 参数/`uitest` CLI 版本差异；netcopilot 限制；Hypium 版本兼容。

---

## 4. 横向专题

### 4.1 指标定义（避免各文档口径不一）

| 指标 | 定义 | 采集 |
|---|---|---|
| 冷启动首帧 | 点击图标 → 首帧上屏 | PerfTest `APP_START_COMPLETE_TIME`（@20，首次）/相机 |
| 打开→首帧 | 确认打开 → `startRenderFrame`/首帧上屏 | `hiTraceMeter` + 相机 |
| seek 时延 | seek 调用 → `seekDone` + 目标帧上屏 | 埋点 + 相机 |
| 掉帧率 | 播放期间丢帧数/应渲染帧数 | Profiler/`getPlaybackStatisticMetrics` @23/SmartPerf |
| A/V drift | 音频时钟与视频呈现时间差 | PlaybackClock 埋点 + 唇音样本 |
| 缓冲比 | 缓冲时长/总播放时长 | 自建计数器 |
| PSS | 应用进程物理内存（含共享库） | `hidebug.getPss()` @8 |
| CPU | 应用进程 CPU 使用率 | `hidebug.getCpuUsage()` @9/Profiler |
| 功耗 | 整机/应用平均功率 | 外部功率计；电池电流仅估算 |
| 热等级 | `thermal.ThermalLevel` | `thermal` @8 |

- 所有报告同时给 P50/P95/最大值；样本 <5 次不给 P95；模拟器数据只做相对比较，不写绝对达标。

### 4.2 工具与版本基线

| 工具 | 版本/入口 | 用途 | 限制 |
|---|---|---|---|
| DevEco Studio | 本机 SDK 26.0.0.105 | 构建/Profiler/Testing | 版本需在证据记录 |
| hdc | 3.2.0f（本机） | 安装/日志/文件/测试/弱网 | 命令随设备版本变化 |
| Hypium | ohpm `@ohos/hypium` pin | 单测/UI 测试底座 | 版本需 pin |
| UiTest | `@ohos.UiTest` @9 | 控件查找/截图/layout | 不能读完整无障碍树 |
| PerfTest | `@ohos.test.PerfTest` @20 | 代码段/CPU/内存/启动/FPS | 仅 JsUnit、不可并发；适用手机/平板/PC-2in1/TV/车机 |
| DevEco Testing | 官方客户端 | 场景性能/稳定性/报告 | 设备版本要求 |
| SmartPerf | Device/daemon | CPU/GPU/FPS/RAM/温度 | 设备侧数据 |
| hitrace | `hdc shell hitrace` | 系统 trace | 类别/缓冲需按设备 |
| netcopilot | `hdc shell netcopilot` @20 | 弱网预设/自定义 | 仅手机/平板 |

### 4.3 缺陷分级与阻断

| 级别 | 例子 | 处理 |
|---|---|---|
| P0 | 崩溃/冻屏/数据丢失、无可朗读标签、关键文案 3.2x 截断、D 项冒充通过、隐私泄漏 | 阻断里程碑/发布，立即修 |
| P1 | 焦点顺序不合理、重复播报、对比度不足、seek 成功率 <99.5%、切轨失败可恢复 | 本迭代修 |
| P2 | 措辞、次要图标镜像、非关键 Toast 时长 | 排期 |

### 4.4 自检（README 第 5 节六类门禁）

| 门禁 | 结果 | 说明 |
|---|---|---|
| 技术准确性 | 部分通过（本域） | T-01..T-04/T-06..T-08 的 API 已逐条对本机 SDK 26；T-05 netcopilot 自定义命令、T-04 senior_mode、T-08 部分分享行为标“待验证”；文档级结论待红队复核 |
| 完备性 | 本域通过（文档级） | T-01..T-10 逐条覆盖；T-11..T-15 协同；设备/片源/网络矩阵在 T-05；待红队复核 |
| 动效/视觉 | 本域通过（文档级） | 每项有无 UI 的明确说明；减少动效/高对比有降级；无夸张特效；真机 D 未验收 |
| 安全/合规 | 本域条件通过（待法务复核） | 诊断脱敏、权限最小化、许可证/专利边界、个人使用边界；真机渗透未执行 |
| 产品 | 本域通过（文档级） | 对照“测试/无障碍/i18n”种子；未新增承诺；C/D 不夸大；产品边界待签字 |
| 红队 | **已执行 v1：FAIL（11 P0/20 P1）** | 见 `docs/REVIEWS_REDTEAM_v1.md`；本轮修复后待新红队复核，不得宣告通过 |

### 4.5 待验证 / Spike 清单（按优先级）

| 优先级 | 问题 | 影响 | 验证方法 |
|---|---|---|---|
| P0 | 无真机，设备/片源/网络/稳定性全部未验收 | M1.5/M1-A 不能成立 | 建立 DEV-02..07 设备与测试片源；按 T-05 执行 |
| P0 | `netcopilot` 自定义场景能否精确 1% 丢包/50ms 抖动 | T-05 NET-04 不成立 | API20 手机/平板实测 `hdc shell netcopilot -h`；对照主机 `tc netem` |
| P0 | `setLanguage`/`setAppPreferredLanguage` 的跟随系统语义与持久化 | T-01 语言切换错/一启动延迟 | API20/23/26 真机切换+重启矩阵 |
| P0 | 3.2x 字体下播放器 OSD 布局 | T-04 无障碍门禁失败 | 模拟器七档 + 真机系统字体 3.2x |
| P0 | 读屏焦点顺序/播报重复/视频 Surface 焦点 | T-03 不能通过 | 真机屏幕朗读逐页；AccessibilityExtensionAbility 记录事件 |
| P1 | 高对比度无检测 API，系统语义色是否自动适配 | T-04 高对比不达标 | 真机高对比开关 + 对比度测量 |
| P1 | `senior_mode` 元数据在 API 26 的实际行为 | T-04 长辈模式 | SDK modulecheck 未检出；API 26 真机 module.json5 验证 |
| P1 | PerfTest 能否满足端到端首帧/掉帧测量 | T-11/T-13 证据不足 | 与 Profiler/相机交叉；明确 PerfTest 只做白盒 |
| P1 | `systemShare` 在模拟器/2in1 的可用性 | T-08 分享降级 | `canIUse` + 真机/2in1 实测 |
| P1 | 文件名编码在 Picker/SMB/WebDAV 的原始字节可得性 | T-02 乱码 | 三层分别构造 GBK/Big5/UTF-8 样本 |
| P2 | `ANIMATOR_DURATION_SCALE` 读取是否被限制 | T-04 兜底 | API20/23 真机读取；失败则只用应用开关 |
| P2 | 8h soak 的热节流/电量影响 | T-14 结果失真 | 控温/控电量；记录 thermal 曲线 |
| P2 | HDR/DTS/杜比测试片源许可 | T-05 片源矩阵缺口 | 使用可授权样本或只做能力探测 |

### 4.6 参考

本机 SDK（逐 API 核实）：
- `E:\Program Files\Huawei\DevEco Studio\sdk\default\openharmony\ets\api\@ohos.test.PerfTest.d.ts`
- `E:\Program Files\Huawei\DevEco Studio\sdk\default\openharmony\ets\api\@ohos.UiTest.d.ts`
- `E:\Program Files\Huawei\DevEco Studio\sdk\default\openharmony\ets\api\@ohos.accessibility.d.ts`
- `E:\Program Files\Huawei\DevEco Studio\sdk\default\openharmony\ets\api\@ohos.application.AccessibilityExtensionAbility.d.ts`
- `E:\Program Files\Huawei\DevEco Studio\sdk\default\openharmony\ets\api\@ohos.i18n.d.ts`
- `E:\Program Files\Huawei\DevEco Studio\sdk\default\openharmony\ets\api\@ohos.intl.d.ts`
- `E:\Program Files\Huawei\DevEco Studio\sdk\default\openharmony\ets\api\@ohos.resourceManager.d.ts`
- `E:\Program Files\Huawei\DevEco Studio\sdk\default\openharmony\ets\api\@ohos.util.d.ts`
- `E:\Program Files\Huawei\DevEco Studio\sdk\default\openharmony\ets\api\@ohos.app.ability.Configuration.d.ts`
- `E:\Program Files\Huawei\DevEco Studio\sdk\default\openharmony\ets\api\application\ApplicationContext.d.ts`
- `E:\Program Files\Huawei\DevEco Studio\sdk\default\openharmony\ets\api\@ohos.arkui.UIContext.d.ts`
- `E:\Program Files\Huawei\DevEco Studio\sdk\default\openharmony\ets\component\common.d.ts`
- `E:\Program Files\Huawei\DevEco Studio\sdk\default\openharmony\ets\component\text.d.ts`
- `E:\Program Files\Huawei\DevEco Studio\sdk\default\openharmony\ets\component\units.d.ts`
- `E:\Program Files\Huawei\DevEco Studio\sdk\default\openharmony\ets\component\image.d.ts`
- `E:\Program Files\Huawei\DevEco Studio\sdk\default\openharmony\ets\api\@ohos.display.d.ts`
- `E:\Program Files\Huawei\DevEco Studio\sdk\default\openharmony\ets\api\@ohos.deviceInfo.d.ts`
- `E:\Program Files\Huawei\DevEco Studio\sdk\default\openharmony\ets\api\@ohos.net.connection.d.ts`
- `E:\Program Files\Huawei\DevEco Studio\sdk\default\openharmony\ets\api\@ohos.hilog.d.ts`
- `E:\Program Files\Huawei\DevEco Studio\sdk\default\openharmony\ets\api\@ohos.hiviewdfx.hiAppEvent.d.ts`
- `E:\Program Files\Huawei\DevEco Studio\sdk\default\openharmony\ets\api\@ohos.faultLogger.d.ts`
- `E:\Program Files\Huawei\DevEco Studio\sdk\default\openharmony\ets\api\@ohos.hidebug.d.ts`
- `E:\Program Files\Huawei\DevEco Studio\sdk\default\openharmony\ets\api\@ohos.zlib.d.ts`
- `E:\Program Files\Huawei\DevEco Studio\sdk\default\openharmony\ets\api\@ohos.settings.d.ts`
- `E:\Program Files\Huawei\DevEco Studio\sdk\default\openharmony\ets\api\@ohos.thermal.d.ts`
- `E:\Program Files\Huawei\DevEco Studio\sdk\default\openharmony\ets\api\@ohos.batteryInfo.d.ts`
- `E:\Program Files\Huawei\DevEco Studio\sdk\default\openharmony\native\sysroot\usr\include\hitrace\trace.h`
- `E:\Program Files\Huawei\DevEco Studio\sdk\default\openharmony\native\sysroot\usr\include\multimedia\player_framework\native_avcapability.h`
- `E:\Program Files\Huawei\DevEco Studio\sdk\default\hms\ets\api\@hms.collaboration.systemShare.d.ts`
- `E:\Program Files\Huawei\DevEco Studio\sdk\default\openharmony\toolchains\lib\PermissionDefinitions.json`
- `E:\Program Files\Huawei\DevEco Studio\sdk\default\openharmony\toolchains\modulecheck\configuration.json`
- `E:\Program Files\Huawei\DevEco Studio\sdk\default\openharmony\toolchains\hdc.exe`（3.2.0f）

官方文档（第一优先级）：
- 性能测试: https://developer.huawei.com/consumer/cn/doc/HarmonyOS-Guides/performance-testing
- 稳定性测试: https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/stability-testing
- 白盒性能测试: https://device.harmonyos.com/cn/docs/apiref/harmonyos-guides/perftest-guideline
- 单元测试: https://device.harmonyos.com/cn/docs/apiref/harmonyos-guides/unittest-guidelines
- 自动化测试框架: https://developer.huawei.com/consumer/en/doc/best-practices/bpta-automated-testing-frameworks
- SmartPerf: https://device.harmonyos.com/en/docs/apiref/harmonyos-guides/smartperf-guidelines
- 无障碍开发指导: https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/arkts-universal-attributes-accessibility
- 无障碍测试实践（官方博客）: https://developer.huawei.com/consumer/cn/blog/topic/03202596238521346
- 鸿蒙无障碍引擎（官方博客）: https://developer.huawei.com/consumer/cn/blog/topic/03203260554839406
- 资源分类与访问: https://developer.huawei.com/consumer/cn/doc/harmonyOS-guides/resource-categories-and-access
- UI 国际化: https://device.harmonyos.com/cn/docs/apiref/harmonyos-guides/arkts-internationalization
- 镜像能力: https://developer.huawei.com/consumer/en/doc/harmonyos-guides-V5/arkts-mirroring-display-V5
- app.json5 配置: https://device.harmonyos.com/cn/docs/apiref/harmonyos-guides/app-configuration-file
- 适老化: https://device.harmonyos.com/cn/docs/apiref/harmonyos-guides/arkui-support-for-aging-adaptation
- 网络领航员: https://device.harmonyos.com/cn/docs/apiref/harmonyos-guides/network-navigator
- netcopilot 命令: https://device.harmonyos.com/en/docs/apiref/harmonyos-guides/network-netcopilot

社区/二手来源（仅补充，未作为唯一依据）：
- 弱网 extreme 环境讨论: https://developer.huawei.com/consumer/cn/forum/topic/0203203273805085152
- HarmonyOS 无障碍体验实战（CSDN）: https://harmonyosdev.csdn.net/6a61a32210ee7a33f291a3b1.html
- DevEco Testing 稳定性实战（CSDN）: https://harmonyosdev.csdn.net/6a7ba5f3662f9a54cb9b6d71.html
- HarmonyOS @ohos/hypium 单元测试（CSDN）: https://harmonyosdev.csdn.net/6a58dbc910ee7a33f28e3421.html

---

## 5. 变更记录

| 日期 | 版本 | 变更 |
|---|---|---|
| 2026-11-10 | v1.0 | 初稿：T-01..T-10 + T-11..T-15 协同；设备/片源/网络矩阵、E/D/C 证据、claims matrix、诊断脱敏、审计与合规边界；SDK 26 逐 API 核实；待独立 review |
| 2026-11-10 | v1.1 | 独立审核修订：T-11/T-14 性能改引 92 PB-*；T-14 本地 seek 500ms/目标 350ms；M1.5 去投屏/SMB；设备矩阵指向 ROADMAP §3.6 |
| 2026-11-10 | v1.2 | 红队 v1 回填：状态改为文档评审 v1.1、证据门禁 OPEN；§4.4 红队由“待执行”改为“v1 FAIL，修复后待复核”；依据版本更新（修订者 D） |
