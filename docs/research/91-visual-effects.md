# 91 视觉设计与 HarmonyOS 特效（Visual Design & HarmonyOS Effects）

> 版本: v0.2
> 更新: 2026-11-10
> 状态: Phase R 调研稿；两轮自检 + 本轮独立审核修订；条件通过（P0 证据缺口未关闭，见 `docs/REVIEWS.md`）
> 覆盖功能 ID: V-09..V-13（5 个主责）；协同 V-01..V-08、G-21/G-22/G-24/G-25/G-26-D、G-01/G-02/G-19、L-16、S-06/S-08、C-09/C-10/C-11/C-17、K-35/X-05、T-03/T-04/T-11/T-12/T-13/T-15、X-01/X-02（共 33 个显式协同 ID；另有域级范围引用）
> 依据: `docs/research/README.md` v0.5、`docs/research/00-feature-inventory.md` v1.2、本机 SDK 26.0.0.105、华为官方文档与检索摘要（标注来源）
> 口径: 无真机；D/C 项一律“未验收”；模拟器只验功能、门控、降级、主题与可读性，不验 GPU 时间、材质真实观感、功耗、AMOLED 烧屏、120Hz。
> 协同: 01（播放状态机/Surface）、02（HDR/DRM）、03（GPU/GLES 边界）、04（音频）、05（字幕）、06（播放器 UI/手势/触觉）、07（媒体库）、08（网络错误态）、09（投屏/PiP/后台）、10（外壳/多窗口/TV）、11（安全/许可证）、12（构建/HDS 依赖）、13（测试/无障碍/性能）。

## 0. 结论摘要（先读）

### 0.1 二十条硬结论（API 事实来自本机 SDK 26.0.0.105；设计口径为本项目约束）

1. **V-09 是 P0/M1-C/E，其余 V-10..V-12 是 P1/M2/C+D；V-13 是 P0/M1-C/E。** 主题与“逐 API/设备门控、播放态禁用”必须在 M1-C 可验收；HDS、hdsEffect、hdsMaterial、uiMaterial 都只是可选增强，不能成为 M1-C 的阻断项（V-09、V-13、0.2）。
2. **HDS 是 HMS 专有 UI Design Kit，不是 ArkUI 标准 API，也不是唯一路径。** 所有 HDS 组件必须经适配层、能力探测、feature flag、try/catch 与标准 ArkUI 回退；禁止把 HDS 作为唯一导航/Tab/列表/播放器路径（V-10、V-13、G-21、G-25、X-05）。
3. **`hdsEffect` 为 `@since 6.0.0(20)`，syscap `SystemCapability.UIDesign.HDSComponent.Core`，设备为 phone/tablet/2in1/tv。** 这是本产品唯一允许在 TV 上评估使用的 HDS 视觉能力；TV 不使用 HdsTabs/HdsNavigation/HdsVisualComponent/hdsMaterial/uiMaterial（V-10、V-12、G-25）。
4. **点光源官方硬限制：单个组件最多同时受 12 个光源照亮。** 本产品进一步收敛为“每个组件 1 个光源、每屏 ≤4 个发光/受光组件”；官方指南/社区资料称点光源位置初始化为组件正中心且不随组件位移变化（待真机核对），因此 **不在滚动容器中使用**（V-10、V-12、L-16）。
5. **`HdsVisualComponent` 为 `@since 6.0.0(20)`，设备仅 phone/tablet/2in1，官方注释明确 TV 不适用；** 当前只有 `DUAL_EDGE_FLOW_LIGHT_WITH_BACKGROUND_MASK` 一个场景；必须用 `HdsSceneController.start/pause/resume/stop` 管理生命周期，页面不可见时必须 `stop()`（V-10、V-12）。
6. **`HdsTabs` 为 `@since 6.0.0(20)`，设备为 phone/tablet/2in1，无 TV；** `barFloatingStyle`/`miniBar` 字段与 `HdsTabsController.applyMiniBarStyle/applyHideAnimation/applyShowAnimation` 为 `@since 6.1.0(23)`；`HdsTabsMiniBar` 类型声明 `@since 6.1.1(24)`；`HdsBarLayoutMode` 为 `@since 6.1.1(24)`；`HdsTabsMiniBar` 在 SDK 设备元数据中“声明 @24、设备生效 @26.0.0”，完整迷你栏能力门控必须取 **26**（V-10、G-21）。
7. **`HdsNavigation` 接口 `@since 5.1.0(18)`，TV 部分子项在 SDK 中为 @19/@20，但本产品 TV 仍不使用 HDS；** `HdsActionBar`、`HdsListItem`、`HdsSideBar`、`HdsSideMenu`、`HdsSnackBar` 为 `@since 6.0.0(20)`，SDK 设备元数据含 TV，但“SDK 支持 ≠ 产品使用”，TV 走标准 ArkUI（V-10、G-21、G-25、G-26-A）。
8. **`hdsMaterial` 为 `@since 6.1.0(23)`，设备仅 phone/tablet/2in1，无 TV；** 只通过 `SystemMaterialParams` 作用于 `HdsNavigation` 标题栏与 `HdsTabs` 悬浮栏；只暴露 `MaterialType`/`MaterialLevel`，不暴露 blur 半径、颜色、透明度等细粒度参数；必须用 `getSystemMaterialTypes()` 探测（V-10、V-11）。
9. **`uiMaterial`/`ImmersiveMaterial`/`systemMaterial` 为 `@since 26.0.0`；** 应用级开关来自 `module.json5` 元数据 `ohos.arkui.UIMaterial.state`，值 `default|enable|disable`，仅 entry 模块；`getMaterialInfo()` 读取；`isImmersiveMaterialSupported()` 判设备支持；`getGlobalMaterialLevel()` 判算力档；组件级 `systemMaterial(material|undefined)` 优先级高于应用级（V-11）。
10. **API 26 的 `MaterialState.DEFAULT` 会对 Dialog/Toast/AlphabetIndexer 等默认启用系统材质；** 若应用不显式配置 metadata，API26 设备上这些系统组件可能自动出现材质，带来性能与视觉不可控。本产品 M1/M2 明确配置 `disable`，只有 V-11 feature flag 打开且构建为“材质版”时才改为 `enable`；metadata 是静态配置，不能运行时切换（V-11、V-13）。
11. **HDS 材质与 ArkUI 系统材质是两条并行路径：** API23 只有 `HdsNavigation`/`HdsTabs` + `hdsMaterial`；API26 才有标准 `Navigation` 标题栏 / `Tabs` 悬浮栏 / Dialog 的 `systemMaterial` + `uiMaterial`；API20 两者都没有。禁止在同一个组件上混用两套材质 API（V-10、V-11、G-21）。
12. **模糊是最大的 UI GPU 成本。** 本产品规则：同屏最多 1 层模糊、半径 8/16/24vp、覆盖面积 ≤30% 视口、禁止嵌套模糊、禁止在滚动列表项上模糊；视频播放态模糊必须为 0（V-12、V-13、K-35/X-05）。
13. **播放态禁用重效果是 P0 规则，不是页面自觉。** 只要视频会话处于 `PREPARING/PLAYING/BUFFERING/SEEKING`（含 mini 播放器可见），所有 blur/material/pointLight/flowLight/pressShadow 必须 OFF；只保留 scrim、纯色/半透明控件、边框、焦点环。暂停且画面仍可见时只允许静态效果（V-13、G-01、G-24、C-10）。
14. **AMOLED 是用户可选主题，不是自动检测。** 纯黑 `#000000` 背景、无 blur/材质/阴影/光效、用 1px 半透明边框表达层级；文字不用纯黑；大面积纯黑不搭配大面积纯白；烧屏/功耗必须 D 真机验收（V-09、G-26-D）。
15. **减少动效：API23 才有系统查询/监听；API20 用应用内“完整/减少/关闭”开关。** 减少动效下所有转场 0ms 直切或 100ms 淡入，禁止 spring、缩放、视差、连续流光；闪烁频率 <3Hz（V-02、V-13、T-04）。
16. **主题切换必须 200ms 颜色过渡、无整页重建、无启动闪白。** 主题模式与首帧主题在 `loadContent` 前决定；`setColorMode` 失败回退应用 token；状态栏/导航栏图标色同步（V-09、G-26-D）。
17. **排版是视觉系统的一部分：** 正文用 `fp`、跟随系统最大 3.2x；时间码用等宽数字；视频上文字必须放在 scrim 或渐变遮罩上，禁止 text shadow 作为主要可读性手段；字幕区域禁止材质/模糊（V-12、T-04、S-06/S-08）。
18. **性能预算是目标值，全部 D 未验收：** UI 重效果 GPU ≤4ms/帧（60Hz）、模糊 ≤2ms/层（24vp thick ≤2.5ms）、材质 ≤2ms/层（护栏 3ms，92 `PB-MOTION-02`）、流光 ≤1.5ms、点光源 ≤0.5ms、阴影 ≤0.3ms；效果相关 PSS 增量 ≤16MB、GPU 显存增量 ≤24MB；60fps 掉帧 ≤0.5%、30fps 掉帧 ≤1%；播放态 UI 重效果/scrim/控件 GPU ≤1ms（OSD 总预算另见 06/92 `PB-UI-01` ≤4ms/帧，不是重效果预算）（V-12、T-11、T-13）。
19. **所有视觉增强必须可关闭、可降级、可移除。** 用户设置“视觉增强”总开关；低端/热节流/内存压力/投屏/PiP/后台/多窗口失焦/减少动效/AMOLED/TV 都有明确降级；没有“全特效”“电影级”“零卡顿”的对外表述（V-13、T-07、T-12）。
20. **HDS/材质/光效全部是 C 项：** 只能写“在支持设备上可选提供”，不能写“全设备支持/默认开启/保证效果”；无真机证据的 D 项一律“未验收”（V-10、V-11、V-12、T-06）。

### 0.2 API / 设备速查（本机 SDK 26.0.0.105 核对）

| 能力 | @since | syscap | SDK 设备元数据 | 本产品口径 | 主责 ID |
|---|---:|---|---|---|---|
| `hdsEffect`（点光源/按压阴影/流光 shader） | 6.0.0(20) | `SystemCapability.UIDesign.HDSComponent.Core` | phone/tablet/2in1/tv | 可选增强；TV 唯一可评估的 HDS 视觉能力；默认关闭 | V-10/V-12 |
| `HdsVisualComponent` | 6.0.0(20)；@form 6.0.2(22) | `...HDSComponent.Core` | phone/tablet/2in1 | 可选增强；TV 禁止；只用于非播放页 | V-10/V-12 |
| `HdsTabs` / `HdsTabsController` | 6.0.0(20) | `...HDSComponent.Core` | phone/tablet/2in1 | 可选增强；TV 禁止；标准 Tabs 回退 | V-10/G-21 |
| `HdsTabs` 悬浮栏/`miniBar` 字段、`HdsAnimationMode` | 6.1.0(23) | `...HDSComponent.Core` | phone/tablet/2in1/car（部分） | 可选增强；播放态禁用 | V-10/G-21 |
| `HdsBarLayoutMode` | 6.1.1(24) | `...HDSComponent.Core` | phone/tablet/2in1/car | 可选增强；仅非播放页 | V-10/G-21 |
| `HdsTabsMiniBar` | 接口/多数字段 6.1.0(23)；类型声明 6.1.1(24) | `...HDSComponent.Core` | 设备生效 26.0.0 | 门控取 26；`HdsBarLayoutMode` @24；低版本隐藏 | V-10/G-21 |
| `HdsNavigation` | 5.1.0(18) | `...HDSComponent.Core` | phone/tablet/2in1；TV 部分子项 @19/@20 | 可选增强；TV 产品不用 | V-10/G-21 |
| `HdsActionBar` | 6.0.0(20) | `SystemCapability.UIDesign.HDSPattern.Standard` | phone/tablet/2in1/tv/car | 可选增强；TV 产品不用 | V-10/G-21 |
| `HdsListItem` / `HdsListItemCard` | 6.0.0(20) | `...HDSPattern.Standard` / `HDSComponent.Full` | phone/tablet/2in1/tv | 可选增强；TV 产品不用 | V-10/G-26-A |
| `hdsMaterial` | 6.1.0(23) | `...HDSComponent.Core` | phone/tablet/2in1 | 可选增强；TV 禁止；仅标题栏/悬浮栏 | V-10/V-11 |
| `uiMaterial` / `ImmersiveMaterial` / `systemMaterial` | 26.0.0 | `SystemCapability.ArkUI.ArkUI.Full` | phone/tablet/2in1/tv/car/wearable | 本产品仅 phone/tablet/2in1；默认 disable | V-11 |
| `module.json5` 元数据 `ohos.arkui.UIMaterial.state` | 26.0.0（系统读取） | 无 | API26 设备 | entry 模块；`default/enable/disable`；静态 | V-11 |
| ArkUI `blur`/`backdropBlur` | 7 | `ArkUI.Full` | 全设备 | 非播放页；受预算/降级约束 | V-12 |
| ArkUI `backgroundBlurStyle` | 9 | `ArkUI.Full` | 全设备 | 非播放页；`COMPONENT_*` @11 | V-12 |
| ArkUI `backgroundEffect` | 11 | `ArkUI.Full` | 全设备 | 非播放页；半径/饱和度/亮度可控 | V-12 |
| ArkUI `shadow` / 渐变 | 7 | `ArkUI.Full` | 全设备 | 非播放页；AMOLED 关闭阴影 | V-12 |
| `visualEffect(effect)` | 12 | `ArkUI.Full` | 全设备 | 承载 hdsEffect 的宿主属性 | V-10/V-12 |
| `deviceInfo.sdkApiVersion/deviceType` | 6 | `Startup.SystemInfo` | 全设备 | 版本/形态门控 | V-13 |
| `canIUse(syscap)` | 全局函数 | 无 | 全设备 | 只查 syscap，不查版本/符号 | V-13 |
| `thermal.getLevel()` | 9 | `PowerManager.ThermalManager` | 全设备 | 热降级 | V-13/T-12 |

> 本节“非播放页”是简写：判定以 V-13 的 `PlayerUiState`/video active 为准，不按路由页面类型；video active 时所有页面一律 `EffectScope=OFF`。
| `accessibility.isAnimationReduceEnabledSync()` | 23 | `Accessibility` | API23+ | 减少动效；API20 应用开关 | V-13/T-04 |
| `hidebug.getGraphicsMemorySync()` | 14 | 调试 | 测试构建 | GPU 显存证据 | V-12/T-11 |
| `hidebug.getPss()` | 8 | 调试 | 测试构建 | 内存证据 | V-12/T-11 |

### 0.3 明确不承诺（写入 T-07 claims matrix）

- 不承诺“所有设备都有 HDS/hdsEffect/hdsMaterial/uiMaterial”；C 项必须带“取决于设备/系统版本”。
- 不承诺“全特效/电影级/空间美学顶级/零卡顿/秒开”；对外只说“在支持设备上提供可选视觉增强，可关闭”。
- 不在视频播放态使用 blur、材质、点光源、流光、动态阴影；用户看不到“播放时也在发光”的效果。
- 不在 TV 上使用 HdsTabs/HdsNavigation/HdsVisualComponent/hdsMaterial/uiMaterial；TV 只在显式开关下评估 hdsEffect。
- 不把 HDS 当作唯一路径；所有 HDS 页面必须有标准 ArkUI 等价回退。
- 不自动检测 AMOLED；AMOLED 是用户主题选项；功耗/烧屏不承诺。
- 不保证系统材质在不同设备上的视觉一致；材质由系统按算力和配置自适应。
- 不用视觉效果掩盖解码/渲染/性能问题；V-12 不改变 K-35 的 GLES 后处理边界。

### 0.4 E/D/C 口径（与 13/00 一致）

| 等级 | 本文件允许的结论 | 禁止 |
|---|---|---|
| E | 主题切换/持久化/对比度/门控/降级/播放态禁用逻辑/可读性/无崩溃 | 不得写“材质效果通过/GPU 达标/AMOLED 功耗达标” |
| D | 真机上的 HDS 观感、材质、点光源、流光、120Hz、功耗、热、AMOLED 烧屏 | 不得用模拟器截图替代真机 D |
| C | `canIUse`/SDK 元数据/`isImmersiveMaterialSupported`/`getSystemMaterialTypes`/`getGlobalMaterialLevel` 探测 | 不得写“保证支持/默认可用” |

---

## 1. 设计语言、空间美学与沉浸光感

### 1.1 本项目对 HarmonyOS 6/6.1/7 设计语言的理解

HarmonyOS 6 起的视觉方向可概括为“空间美学 + 沉浸光感”：用层级、材质、光照、连续动效表达空间关系，而不是堆叠装饰。对应到 API：

- **6.0 / API20**：HDS 组件族（HdsNavigation 18、HdsTabs 20、HdsActionBar/HdsListItem 20）、`hdsEffect`（点光源/按压阴影/双边流光）、`HdsVisualComponent`。这一代把“光”和“材质”做成组件级能力（V-10）。
- **6.1 / API23**：`hdsMaterial` 把“沉浸光感”材质带入 HDS 标题栏与悬浮 Tab 栏；`HdsTabs` 增加悬浮栏/miniBar 字段、动画模式、温度控制（完整迷你栏类型在 @24 声明、设备 @26 生效）（V-10/V-11）。
- **7.x / API26**：ArkUI 原生 `uiMaterial.ImmersiveMaterial` + `systemMaterial` + 应用级 metadata，把系统材质扩展到标准 Navigation 标题栏、Tabs 悬浮栏、Dialog/Toast/Select/Slider/Toggle 等；`HdsTabsMiniBar` 设备生效（V-11）。

本项目的产品口径是：**视频是主角，UI 是服务层；光感是反馈，不是背景墙；材质只用于“内容可被遮挡”的 chrome 层；所有增强可关闭。** 这与 OPlayer/MX/VLC/nPlayer/Infuse 类播放器的“内容优先”一致，也避免把系统设计语言误用成“全屏炫光”。

### 1.2 五条设计原则（每条落到 ID）

| 原则 | 具体规则 | 落地 ID |
|---|---|---|
| P1 视频优先 | 视频 Surface 上不叠加任何 blur/材质/光效；播放态 UI 只保留 scrim、纯色控件、进度条 | V-13、G-01、G-24、K-35 |
| P2 层级表达空间 | 用 elevation + 边框 + 半透明表面表达 L0-L4，不靠大面积阴影 | V-12、V-09 |
| P3 光为反馈 | 点光源/流光只在 hover/focus/press/加载完成等短时反馈；不常驻、不循环 | V-10、V-12 |
| P4 材质不遮内容 | 材质只用于标题栏/悬浮栏/Dialog；不覆盖视频、字幕、海报主图 | V-11、S-06、L-16 |
| P5 可关闭可降级 | 用户总开关 + 设备/热/内存/播放态自动降级 + 标准 ArkUI 回退 | V-13、T-12、T-04 |

### 1.3 景深层级模型（z-order）

| 层 | z-index 建议 | 内容 | 允许效果 | 禁止 |
|---|---:|---|---|---|
| L0 视频/图像内容 | 0 | Surface、海报大图、封面 | 无（视频由 K-30/K-35 负责） | blur、材质、光效、阴影 |
| L1 可读性遮罩 | 10 | OSD scrim、底部渐变、字幕底 | 纯色/线性渐变；不透明度 0–70% | blur、材质、点光源 |
| L2 播放 chrome | 20 | 控制栏、进度条、按钮、HUD | 半透明纯色、1px 边框、焦点环 | blur、材质、动态阴影、流光 |
| L3 面板/Sheet | 30 | 设置、字幕面板、播放列表、信息面板 | 非播放态：blur ≤24vp / 半透明表面 / 静态阴影 | 播放态 blur/材质；嵌套 blur |
| L4 Dialog/Toast | 40/50 | 错误、确认、Snackbar、Toast | 非播放态：系统材质（API26）或纯色；静态阴影 | 播放态材质；大面积模糊 |
| L5 瞬时装饰 | 15（在 L2 下、L1 上） | 点光源、流光、按压高光 | 仅非播放态；`hitTestBehavior(None)`；`accessibilityLevel('no')` | 播放态；滚动容器；超过 3s 常驻；遮挡文字 |

- **L5 必须在 L2 之下**，避免光效盖住按钮文字；光效节点不得拦截触摸、不得进入焦点链、不得被读屏播报。
- 所有层级的 `zIndex` 只在同一个 `Stack` 内有效；跨页面用 Navigation 的层级，不靠全局 z-index。
- AMOLED 下 L1-L4 全部改为纯黑/近黑 + 边框，不允许 L3/L4 材质。

### 1.4 “沉浸光感”的落地边界

- **光感不是“发光滤镜”**：只在焦点、按压、连接中、加载完成等短时状态使用；静态页面默认无光。
- **光源位置**：`hdsEffect` 点光源初始化为组件中心，且不随组件位移更新；因此禁止在 `List`/`Grid`/`Scroll` 的滚动项上使用，避免光斑错位。
- **光源数量**：官方单组件最多 12 个；本产品每组件 1 个、每屏 ≤4 个；超过预算视为 P1 视觉缺陷。
- **流光**：只用于“连接中/扫描中/首次引导”等最长 3s 的瞬时场景；不做常驻背景流光；页面不可见立即 `stop()`。
- **材质**：只在“背后内容可被模糊”的 chrome 上使用；字幕、视频、海报主图、错误详情不铺材质。
- **颜色**：光色只使用 accent（系统强调色）或中性白，不使用彩虹/多色渐变；同屏不超过 2 种光色。

### 1.5 “空间美学”的层级表达

- **elevation 0**：视频/内容面，无阴影。
- **elevation 1**：卡片/列表项，y=2、blur=8、12% 黑；仅静止态，滚动中不加阴影。
- **elevation 2**：导航栏/Tab 栏/悬浮栏，y=4、blur=16、16% 黑；播放态改为 1px 边框。
- **elevation 3**：Sheet/面板，y=8、blur=24、20% 黑；仅非播放态。
- **elevation 4**：Dialog/Toast，y=12、blur=32、24% 黑；仅非播放态。
- **AMOLED**：全部 elevation 改为 1px `#1FFFFFFF` 边框；无阴影、无 blur、无材质、无光效。
- **高对比**：边框/焦点环增强到 3:1 非文本对比；不只靠阴影表达层级。

### 1.6 与 90 动效系统的边界

- **90 拥有**：时长/曲线/spring token、OSD 显隐、手势 HUD、页面转场、共享元素、列表动效、触觉/音效编排、减少动效策略（V-01..V-08）。
- **91 拥有**：颜色/表面/材质/模糊/阴影/光效/排版 token、HDS/材质/光效组件选型、API/设备门控、GPU 预算、播放态禁用、视觉验收。
- **91 不重复定义**动效 token；引用 90 的 `motion.fast/normal/exit/panel/spring`，只在“视觉特效自身时长”上补充（见 2.6）。
- 任何 90/91 冲突，以 90 的动效 token 为准；91 只决定“是否允许该效果存在”。

---

## 2. Token 系统（可直接落资源）

> 说明：以下颜色是起始值，不是“已验收”的最终值；所有对比度必须用工具计算/截图采样验证（T-04）。token 命名建议 `color.*`、`surface.*`、`elev.*`、`radius.*`、`space.*`、`type.*`、`motion.*`、`blur.*`、`light.*`。

### 2.1 颜色 token

| Token | Light | Dark | AMOLED | 用途 | 对比要求 |
|---|---|---|---|---|---|
| `color.bg.base` | `#F7F8FA` | `#121212` | `#000000` | 页面背景 | 文字 ≥4.5:1 |
| `color.bg.elevated` | `#FFFFFF` | `#1E1E1E` | `#000000` + 1px 边框 | 卡片/面板 | 同上 |
| `color.bg.sunken` | `#ECEEF2` | `#0D0D0D` | `#000000` | 分组底 | 非文本 ≥3:1 |
| `color.text.primary` | `#E6000000` | `#E6FFFFFF` | `#F2FFFFFF` | 标题/正文 | ≥4.5:1 |
| `color.text.secondary` | `#99000000` | `#99FFFFFF` | `#B3FFFFFF` | 次要信息 | ≥4.5:1 |
| `color.text.tertiary` | `#66000000` | `#66FFFFFF` | `#80FFFFFF` | 辅助/占位 | ≥3:1（大文本） |
| `color.text.onAccent` | `#FFFFFF` | `#0A0A0A` | `#0A0A0A` | accent 上文字 | ≥4.5:1 |
| `color.accent` | `#0A59F7` | `#5B8CFF` | `#7AA2FF` | 主操作/焦点 | 与底 ≥4.5:1 |
| `color.danger` | `#C62828` | `#FF8A80` | `#FF8A80` | 错误/删除 | ≥4.5:1 |
| `color.success` | `#1B7F3A` | `#6BD58A` | `#6BD58A` | 成功 | ≥4.5:1 |
| `color.warning` | `#8A5A00` | `#FFC46B` | `#FFC46B` | 警告 | ≥4.5:1 |
| `color.divider` | `#14000000` | `#1FFFFFFF` | `#1FFFFFFF` | 分割线 | 非文本 ≥3:1 |
| `color.border` | `#1F000000` | `#29FFFFFF` | `#1FFFFFFF` | 卡片/焦点底 | 非文本 ≥3:1 |
| `color.scrim` | `#000000` 55% | `#000000` 55% | `#000000` 70% | OSD/控件底 | 保证文字 4.5:1 |
| `color.gradient.bottom` | 黑 0→70% | 黑 0→70% | 黑 0→80% | 海报/标题底 | 保证文字可读 |
| `color.overlay.press` | 黑 12% | 白 12% | 白 10% | 按压态 | 不改变文字对比 |
| `color.overlay.hover` | 黑 8% | 白 8% | 白 6% | 悬停/焦点 | 同上 |
| `color.overlay.selected` | 黑 16% | 白 16% | 白 12% | 选中态 | 同上 |

- **禁止**在 AMOLED 上使用纯黑文字（`#000000`）或纯黑图标；禁止大面积 `#FFFFFF` 纯白背景。
- **高对比**：所有 token 同时满足 4.5:1（正文）/3:1（大文本、非文本控件、焦点环）；高对比开关只增强边框/焦点，不改变语义色。
- **语义色不单独承载状态**：必须同时有图标/文字/边框（T-04）。
- 对比度公式与验收见 8.4。

### 2.2 表面/材质 token

| Token | 值 | 用在哪 | 播放态 | AMOLED | API 门控 |
|---|---|---|---|---|---|
| `surface.solid` | Light `#FFFFFF` / Dark `#1E1E1E` / AMOLED `#000000` | 所有页面的保底表面 | 允许 | 允许 | 全 |
| `surface.translucent` | Light `#CCFFFFFF` / Dark `#B31E1E1E` / AMOLED `#0DFFFFFF` | 控制栏/悬浮栏 | 允许（不 blur） | 允许 | 全 |
| `surface.scrim` | `#000000` 55% | OSD/字幕底 | 允许 | 允许 | 全 |
| `surface.blur.thin` | `BlurStyle.COMPONENT_THIN` + 8vp | 悬浮栏/小面板 | 禁止 | 禁止 | API9/11 |
| `surface.blur.regular` | `BlurStyle.COMPONENT_REGULAR` + 16vp | Sheet/面板 | 禁止 | 禁止 | API9/11 |
| `surface.blur.thick` | `BlurStyle.COMPONENT_THICK` + 24vp | Dialog/大面板 | 禁止 | 禁止 | API9/11 |
| `surface.hdsMaterial` | `MaterialType.IMMERSIVE` + `MaterialLevel.ADAPTIVE` | HDS 标题栏/悬浮栏 | 禁止 | 禁止 | API23 |
| `surface.uiMaterial` | `ImmersiveStyle.REGULAR` | Navigation 标题栏/Tabs 悬浮栏/Dialog | 禁止 | 禁止 | API26 |
| `surface.flat` | 纯色 + 1px 边框 | 低端/减少动效/热节流 | 允许 | 允许 | 全 |

- 半透明表面必须与背景有 ≥3:1 的非文本对比；文字覆盖时按最差背景计算 4.5:1。
- 透明材质需要组件背景为透明/半透明；若同时设置 `backgroundColor`、`shadow`、`border`，系统材质可能被遮住（`systemMaterial` 文档明确建议不要与这些属性同用）。

### 2.3 阴影/发光 token

| Token | 值 | 用途 | 约束 |
|---|---|---|---|
| `elev.0` | 无 | 视频/内容 | 永远无阴影 |
| `elev.1` | `{offsetY:2, radius:8, color:#0000001F}` | 卡片 | 仅静止；滚动中关闭 |
| `elev.2` | `{offsetY:4, radius:16, color:#00000029}` | 导航/Tab | 播放态改边框 |
| `elev.3` | `{offsetY:8, radius:24, color:#00000033}` | Sheet | 非播放态 |
| `elev.4` | `{offsetY:12, radius:32, color:#0000003D}` | Dialog | 非播放态 |
| `focus.ring` | 2vp accent + 1vp 外白/内黑 | 键盘/遥控焦点 | 非文本 ≥3:1；TV 必须 |
| `press.shadow` | `PressShadowType.BLEND_GRADIENT`（卡片）/`BLEND_WHITE`（小按钮） | 按压反馈 | 120ms；仅非播放态 |
| `light.point` | `sourceType: SOFT/BRIGHT`，`illuminatedType: BORDER/BORDER_CONTENT`，`color: accent`，`intensity: 0.8`，`height: 24vp`，`bloom: 0.2` | 焦点/悬停 | 每组件 1 个、每屏 ≤4；滚动禁用；intensity/bloom 为起始值，待真机校准 |
| `light.flow` | 双边流光，`duration: 1200ms`，`iterations: 2`，`curve: EaseInOut`，`expected: 30/min:15/max:60` | 连接中/首次引导 | 最长 3s；页面隐藏 stop；TV 禁止；播放态禁止 |

- 阴影颜色在 Dark 下可提高到 1.5 倍 alpha，但 blur 半径不变；AMOLED 全部改为边框。
- 点光源的 `intensity` 默认 0、`bloom` 默认 0；SDK 未给公开取值范围，本文件的 0.8/0.2 是设计初值，必须真机校准（待验证）。
- 流光 `startPos/endPos` 是“周长比例”，SDK 未给公开范围；本文件按 0–1 使用，必须真机验证边界（待验证）。
- `light.flow` 的 duration/iterations 只适用于 `hdsEffect.shaderEffect` 的 `AnimationParams`；`HdsVisualComponent` 的场景时长由系统控制，应用只能用 3s 超时 `stop()`，不能假设 1200ms/2 次同样生效。

### 2.4 圆角、间距、栅格

| Token | 值 | 用途 |
|---|---|---|
| `radius.xs` | 4vp | 小徽标/进度条端点 |
| `radius.s` | 8vp | 输入框/小卡片 |
| `radius.m` | 12vp | 列表项/按钮 |
| `radius.l` | 16vp | 卡片/面板 |
| `radius.xl` | 20vp | 播放控制条/大卡片 |
| `radius.panel` | 24vp | 底部 Sheet 顶部 |
| `radius.pill` | 999vp | 胶囊按钮/搜索框 |
| `space.xs/s/m/l/xl/xxl` | 4/8/12/16/24/32vp | 组件内/组件间 |
| `space.page` | 16vp phone / 24vp tablet / 32vp 2in1 | 页面边距 |
| `grid.columns` | 4 phone / 8 tablet/2in1 | 栅格 |
| `touch.min` | 48×48vp | 所有可点击控件 |
| `control.player` | 56vp 高 | 播放器主控制 |
| `poster.ratio` | 2:3 | 海报卡 |
| `poster.minWidth` | 120vp | 海报卡最小宽 |

- 页边距/列数按 10 的断点（320/600/840/1440vp）执行；91 只定义视觉 token，不重复断点逻辑。
- 折叠屏/悬停态避免把光效跨折痕；折痕附近用纯色/边框。

### 2.5 排版 token

| Token | 字号/行高 | 字重 | 用途 |
|---|---|---|---|
| `type.display` | 28/36fp | Bold | 空态/大标题 |
| `type.title` | 20/28fp | Medium | 页面标题/面板标题 |
| `type.subtitle` | 16/24fp | Medium | 卡片标题/列表主文 |
| `type.body` | 16/24fp | Regular | 正文 |
| `type.caption` | 12/16fp | Regular | 辅助/时间码 |
| `type.label` | 14/20fp | Medium | 按钮/Tab |
| `type.timecode` | 12/16fp | Medium，tabular | 进度/时长 |

- 正文用 `fp`，跟随系统最大 3.2x；关键文案不设 `maxLines(1)`；时间码可限制 1.75x，但读屏/信息面板给完整值（T-04）。
- 视频上文字：优先 scrim，其次渐变底；不依赖 text shadow；字幕默认样式见 S-08。
- 中文/英文/繁中长度差异按 1.3x 预留；RTL 时镜像 padding 与方向图标（T-02）。

### 2.6 动效 token（引用 90，不重复定义）

| Token | 值 | 91 中的用途 |
|---|---|---|
| `motion.fast` | 120ms / `cubicBezier(0.2,0,0,1)` | 按压、图标反馈 |
| `motion.normal` | 200ms / 同上 | OSD 淡入、主题颜色过渡 |
| `motion.exit` | 150ms / `cubicBezier(0.4,0,1,1)` | OSD 淡出 |
| `motion.panel` | 300ms / `motion.standard`（固定曲线） | 面板/结束卡；不再写 spring |
| `motion.spring` | `springMotion(0.35,0.86,0)`（无 duration） | 仅交互回弹/hero；时长以实际 settle 为准 |
| `motion.reduce` | 0ms 或 100ms opacity | 减少动效/低端 |
| `motion.material` | 200ms（系统材质自身过渡） | 不叠加自定义动画 |
| `motion.theme` | 200ms 颜色 | 主题切换 |
| `motion.effect.flow` | 1200ms / `EaseInOut` / 2 次 | 流光 |
| `motion.effect.press` | 120ms | pressShadow |
| `motion.effect.out` | 120ms | 光效退出 |

- 90 的 `motion.*` 是唯一来源；91 只补充“效果自身时长”，不定义新的全局曲线。
- 减少动效下 `motion.effect.flow` 不播放；`motion.effect.press` 改为 0ms 颜色变化。

### 2.7 模糊/效果 token

| Token | ArkUI 参数 | 建议用途 | 预算 |
|---|---|---|---|
| `blur.thin` | `backgroundEffect({radius:8, saturation:1.2, brightness:1.0, color:'#33121212'})` 或 `backgroundBlurStyle(BlurStyle.COMPONENT_THIN)` | 悬浮栏/小面板 | ≤1ms |
| `blur.regular` | `radius:16, saturation:1.2, brightness:1.0` | Sheet/信息面板 | ≤2ms |
| `blur.thick` | `radius:24, saturation:1.1, brightness:1.0` | Dialog/大面板 | ≤2.5ms |
| `blur.none` | `BlurStyle.NONE` / `blur(0)` | 播放态/AMOLED/低端 | 0 |
| `shadow.static` | `shadow({radius, color, offsetX:0, offsetY})` | 卡片/面板 | ≤0.3ms |
| `gradient.static` | `linearGradient`/`radialGradient` 资源 | 海报底/空态 | 预渲染/静态 |
| `effect.visual` | `visualEffect(hdsEffectBuilder.buildEffect())` | 点光源/按压阴影/流光 | ≤0.5/0.3/1.5ms |

- 模糊只作用于“背景”，不对内容做 `blur()`；不对文字做 blur；不嵌套 `backgroundBlurStyle` + `backdropBlur`。
- `backgroundEffect` 的 `radius` 是必填；`saturation` 建议 0–50、默认 1；`brightness` 建议 0–2、默认 1；本文件取 1.1–1.2 饱和度，避免过艳。
- 渐变必须是静态资源或一次性绘制；禁止逐帧改变渐变颜色。

### 2.8 触觉/音效

- 91 不新增触觉/音效；触觉统一由 06 的 G-19 负责（`haptic.clock.timer`、`haptic.effect.soft/hard`、`haptic.notice.fail`）。
- 视觉光效不发声；不在主题切换、材质出现、点光源/流光播放时震动。
- 按压阴影可配合 G-19 的 `haptic.effect.soft`，但必须受用户“触觉反馈”开关控制；没有触觉时视觉反馈必须仍可感知（颜色/透明度/边框）。
- 减少动效不关闭触觉（T-04）；但流光/点光源关闭时不得用震动“补偿”。

### 2.9 Token 实现与测试

- 资源：`resources/base/element/color.json`、`resources/dark/element/color.json`；AMOLED 用应用级主题作用域（`ThemeControl.setDefaultTheme` + `CustomTheme.darkColors` @20）或独立 `amoled` 资源限定目录；不要用运行时硬编码色值。
- 主题：`ThemeMode = SYSTEM|LIGHT|DARK|AMOLED` 存 preferences；`ApplicationContext.setColorMode` 设置系统跟随/深/浅；AMOLED = 深色 + 自定义 token。
- 组件：`ThemeControl.setDefaultTheme({ colors, darkColors })` @12/@20 注入系统组件 token；系统组件（Dialog/Slider/Toggle）跟随。
- 测试：token JSON 与资源逐项比对；截图采样；对比度脚本；AMOLED 纯黑像素检查；暗色/亮色各 3 张基准图。
- 禁止：在组件里写 `#RRGGBB` 业务色；在播放页写 blur/材质；在 token 外新增“临时色”。

---

## 3. API 证据表（本机 SDK 26.0.0.105）

### 3.1 HDS 组件族

| API/组件 | @since | syscap | 设备 | 关键限制 | 本产品用途/回退 |
|---|---:|---|---|---|---|
| `HdsNavigation` | 5.1.0(18) | `UIDesign.HDSComponent.Core` | phone/tablet/2in1；TV 部分子项 19/20 | HMS；非标准 ArkUI；`titleBar`/`systemBarStyle`/`withTheme` | 外壳增强；回退 `Navigation`（G-21） |
| `HdsNavDestination` | 5.1.0(18) | 同上 | 同上 | 与 Navigation 路由绑定 | 详情页增强；回退 `NavDestination` |
| `HdsTabs` / `HdsTabsController` | 6.0.0(20) | 同上 | phone/tablet/2in1 | 无 TV；`barBackgroundBlurStyle`/`blurStrategy` | 底部 Tab 增强；回退 `Tabs`（G-21） |
| `HdsActionBar` | 6.0.0(20) | `UIDesign.HDSPattern.Standard` | phone/tablet/2in1/tv/car | 模式级组件；非 Core | 详情页操作栏；回退 Row/Button |
| `HdsListItem` / `HdsListItemCard` | 6.0.0(20) | `HDSPattern.Standard` / `HDSComponent.Full` | phone/tablet/2in1/tv | 列表项/卡片；非 Core | 设置/列表；回退 `ListItem` |
| `HdsSideBar` / `HdsSideMenu` | 6.0.0(20) | `HDSPattern.Standard` | phone/tablet/2in1/tv/car | 平板/2in1 分栏 | 侧栏；回退自定义侧栏（G-23） |
| `HdsSnackBar` | 6.0.0(20) | `HDSPattern.Standard` | phone/tablet/2in1/tv | 非阻断提示 | 提示；回退 `Toast` |
| `HdsColorPicker` | 26.0.0 | `HDSPattern.Standard` | phone/tablet | 颜色选择；本产品不需要 | 不使用 |
| `HdsTabs` 悬浮栏/迷你栏字段 | 6.1.0(23) | `HDSComponent.Core` | phone/tablet/2in1 | 接口/多数字段 @23；`HdsTabsMiniBar` 类型 @24/设备 26；`HdsBarLayoutMode` @24 | 媒体库底部栏增强；回退标准 Tabs |
| `HdsBarLayoutMode` | 6.1.1(24) | `HDSComponent.Core` | phone/tablet/2in1/car | 迷你栏横/纵排 | 可选；门控 24 |
| `HdsTabsMiniBar` | 接口/多数字段 23；类型 24；设备 26 | `HDSComponent.Core` | 设备 26 | `HdsBarLayoutMode` @24；低版本无效果 | 门控 26 |
| `HdsAnimationMode` | 6.1.0(23) | `HDSComponent.Core` | phone/tablet/2in1/car | SCROLL/CLICK 动画 | 可选；播放态禁用 |

- **能力探测必须分族**：`HDSComponent.Core`（HdsNavigation/HdsTabs/hdsEffect/HdsVisualComponent/hdsMaterial）与 `HDSPattern.Standard`（HdsActionBar/HdsListItem/HdsSideBar/HdsSideMenu/HdsSnackBar）是两个 syscap；`canIUse` 只判 syscap，不判具体符号/版本。
- **HDS 的 `@since` 与设备元数据可能不一致**（如 HdsTabsMiniBar）；门控取 `max(API 声明, 设备生效)`。
- **HDS 组件不在 TV 产品路径**；即使 SDK 元数据含 TV，也按 10/G-25 的“TV 标准 ArkUI”执行。

### 3.2 `hdsEffect` 类型与参数

| 类型/方法 | 值/签名 | 说明 |
|---|---|---|
| `PressShadowType` | `NONE=0`、`BLEND_GRADIENT=1`、`BLEND_WHITE=2` | 按压阴影；BLEND_GRADIENT 为白 85%→100% 径向渐变；BLEND_WHITE 为 15% 白混合 |
| `PointLightSourceType` | `NONE=0`、`SOFT=1`、`BRIGHT=2` | 光源类型 |
| `PointLightIlluminatedType` | `NONE=0`、`BORDER=1`、`CONTENT=2`、`BORDER_CONTENT=3`、`DEFAULT_FEATHERING_BORDER=20` | 受光区域 |
| `PointLightOptions` | `color?: ResourceColor`、`intensity?: number`（默认 0）、`height?: Dimension`、`bloom?: number`（默认 0） | 光色/强度/高度/泛光；范围未公开 |
| `PointLightEffect` | `sourceType?`、`illuminatedType?`、`options?` | 点光源配置 |
| `EffectType` | `DUAL_EDGE_FLOW_LIGHT=0`、`UV_BACKGROUND_FLOW_LIGHT=1` | 流光类型 |
| `FrameRateType` | 15/30/60 | 期望帧率 |
| `ExpectedFrameRateRange` | `expected`/`min`/`max` | 帧率范围 |
| `EdgeFlowLightParam` | `startPos: number`、`endPos: number`、`color: ResourceColor` | 周长比例；范围未公开 |
| `DualEdgeFlowLightParam` | `firstEdgeFlowLight`、`secondEdgeFlowLight` | 双边 |
| `UVFlowLightColorParam` | `colorSource: Array<ResourceColor>`、`colorTarget?: Array<ResourceColor>` | UV 流光 |
| `AnimationParams` | `duration?`（默认 1000ms）、`iterations?`（默认 1，-1 循环）、`curve?`、`delay?`、`autoPlay?`（默认 true）、`onFinish?`、`expectedFrameRateRange?` | 流光动画 |
| `ShaderEffectController` | `play/pause/resume/reverse/stop/setEffectParams` | 手动控制 |
| `HdsEffectBuilder` | `pressShadow(type)`、`pointLight(value)`、`shaderEffect(params)`、`buildEffect()` | 构建 `VisualEffect` |
| `visualEffect(effect)` | ArkUI `CommonMethod` @12 | 宿主属性 |

- 官方点光源约束：单组件最多 12 个光源；本产品 1 个/组件、4 个/屏。
- 官方指南/社区资料称点光源位置固定在组件中心、不随组件位移更新（待真机核对）；**禁止在滚动容器中使用**。
- 流光动画默认 1000ms/1 次；本产品用 1200ms/2 次，最长 3s；不常驻。
- `hdsEffect` 的 TV 支持是 SDK 元数据结论；本产品 TV 只允许“显式 flag + 非播放页 + 低端降级”下评估，默认关闭。

### 3.3 `HdsVisualComponent`

| 项 | 内容 |
|---|---|
| @since | 6.0.0(20)；`@form` 6.0.2(22) |
| syscap | `SystemCapability.UIDesign.HDSComponent.Core` |
| 设备 | phone/tablet/2in1；**TV 不适用**（官方注释） |
| 场景 | `HdsSceneType.DUAL_EDGE_FLOW_LIGHT_WITH_BACKGROUND_MASK = 0`（当前唯一） |
| 参数 | `DualEdgeFlowLightWithMaskParam { backgroundMaskColors: Array<ResourceColor>, firstEdgeFlowLight, secondEdgeFlowLight }` |
| 控制器 | `HdsSceneController.start/pause/resume/stop/setSceneParams` |
| 属性 | `scene(sceneType, controller, callback?, frameRateRange?)` |
| 生命周期 | `start()` 后必须 `stop()`；`pause()` 后 `resume()`；页面隐藏/后台/播放态 `stop()` |
| 帧率 | `hdsEffect.ExpectedFrameRateRange` 仅 15/30/60（`FrameRateType`，无 0）；推荐 `expected:30, min:15, max:60`，不锁 120 |
| 本产品用途 | 首次引导/连接中/空态装饰；不用于播放页、不用于 TV、不用于滚动列表 |

### 3.4 `hdsMaterial`

| 项 | 内容 |
|---|---|
| @since | 6.1.0(23) |
| syscap | `SystemCapability.UIDesign.HDSComponent.Core` |
| 设备 | phone/tablet/2in1；无 TV |
| `MaterialType` | `NONE=0`、`ADAPTIVE=100`、`IMMERSIVE=101` |
| `MaterialLevel` | `EXQUISITE=0`、`GENTLE=1`、`SMOOTH=2`、`ADAPTIVE=10` |
| 探测 | `getSystemMaterialTypes(): Array<MaterialType>` |
| 作用点 | `HdsNavigation` 的 `TitleBarStyleOptions.systemMaterialEffect`；`HdsTabsFloatingStyle.systemMaterialEffect` |
| 参数 | `SystemMaterialParams { materialType?, materialLevel? }`；默认 NONE/ADAPTIVE |
| 限制 | 不暴露 blur 半径/颜色/透明度；视觉由系统按机型和算力决定；不保证跨设备一致 |
| 本产品 | 仅 API23+ 非播放态、HDS 路径、`IMMERSIVE` 在 `getSystemMaterialTypes()` 中时启用；否则纯色 |

### 3.5 `uiMaterial` / `systemMaterial` / module metadata

| 项 | 内容 |
|---|---|
| @since | 26.0.0 |
| 模块 | `@ohos.arkui.uiMaterial`；`import { uiMaterial } from '@kit.ArkUI'`（仅 API26 可用） |
| `MaterialType` | `IMMERSIVE=2`（仅类型标识） |
| `MaterialState` | `DEFAULT=0`、`ENABLE=1`、`DISABLE=2` |
| `MaterialInfo` | `{ state, type }`；`getMaterialInfo()` 读取应用配置 |
| `ImmersiveStyle` | `ULTRA_THIN=0`、`THIN=1`、`REGULAR=2`、`THICK=3`、`ULTRA_THICK=4` |
| `MaterialLevel` | `EXQUISITE=0`、`GENTLE=1`、`SMOOTH=2`；`getGlobalMaterialLevel()` |
| 支持探测 | `isImmersiveMaterialSupported(): boolean` |
| `ImmersiveOptions` | `style?`（默认 REGULAR）、`materialColor?`（默认 Transparent，必须半透明）、`colorInvert?`（默认 false，仅 THIN/ULTRA_THIN 可能生效）、`applyShadow?`（默认 true）、`interactive?`（默认 false）、`lightEffect?`（默认 undefined，`{color?}` 默认白） |
| 组件属性 | `systemMaterial(material: SystemUiMaterial \| undefined)` @26；`Material.empty` 关闭单个组件 |
| 标准组件入口 | `NavigationTitleOptions.systemMaterial` @26；`TabsFloatingStyle.systemMaterial` @26；`promptAction`/Dialog 的 `systemMaterial` @26 |
| 应用级 metadata | `module.json5` entry 模块：`{ "name": "ohos.arkui.UIMaterial.state", "value": "default" \| "enable" \| "disable" }` |
| 默认行为 | `DEFAULT`：Dialog/Toast/AlphabetIndexer 等默认启用；其他组件由应用设置。`ENABLE`：系统材质样式优先于背景色/模糊/阴影/边框。`DISABLE`：任何组件都不生效，组件级 `systemMaterial` 也不能覆盖 |
| 设备 | SDK 设备元数据含 phone/tablet/2in1/tv/car/wearable @26；本产品只用 phone/tablet/2in1 |
| 限制 | 组件级材质需要组件背景透明/半透明；不要与 `backgroundColor`/`border`/`shadow` 同用；`materialColor` 不能完全不透明；效果随设备算力档变化 |

### 3.6 ArkUI 模糊/阴影/渐变/效果

| API | @since | 说明 |
|---|---:|---|
| `blur(value, options?)` | 7 | 内容模糊；本产品不用它做 chrome |
| `backdropBlur(radius, options?)` | 7 | 背景模糊；与 `backgroundBlurStyle` 不叠加 |
| `backgroundBlurStyle(style, options?)` | 9 | 背景材质；`BlurStyle.Thin/Regular/Thick`；`COMPONENT_*` @11 |
| `foregroundBlurStyle` | 10 | 前景材质；少用 |
| `backgroundEffect(options)` | 11 | 自定义半径/饱和/亮度/颜色；`radius` 必填 |
| `shadow(options)` | 7 | 静态阴影 |
| `linearGradient` / `radialGradient` | 7 | 静态渐变 |
| `blendMode` | 7/11 | 混合模式；谨慎使用 |
| `visualEffect(effect)` | 12 | 承载 HDS 效果 |

- `BlurStyle`：`Thin/Regular/Thick` @9；`BACKGROUND_*` @10；`COMPONENT_ULTRA_THIN..COMPONENT_ULTRA_THICK` = 8..12 @11；`NONE` @10。
- `BackgroundEffectOptions`：`radius` 必填；`saturation` 建议 0–50（默认 1）；`brightness` 建议 0–2（默认 1）；`color` 默认透明；`policy`/`inactiveColor` @14。
- 本产品只用 `backgroundBlurStyle` 或 `backgroundEffect` 二选一；禁止两者叠加。

### 3.7 门控/证据 API

| API | @since | 用途 | 注意 |
|---|---:|---|---|
| `deviceInfo.sdkApiVersion` | 6 | 版本门控 | 无权限 |
| `deviceInfo.deviceType` | 6 | 形态门控 | 字符串；`DeviceTypes` @20 |
| `canIUse(syscap)` | 全局 | syscap 探测 | 不查版本/符号 |
| `thermal.getLevel()` | 9 | 热等级 | 0–6；WARM=2、HOT=3、OVERHEATED=4 |
| `accessibility.isAnimationReduceEnabledSync()` | 23 | 减少动效 | API20 无 |
| `display.supportedRefreshRates` | 20 | 120Hz 判定 | 可选；不锁 120 |
| `hidebug.getPss()` | 8 | PSS | 测试构建 |
| `hidebug.getGraphicsMemorySync()` | 14 | GPU 显存 | 测试构建；主线程慎用 |
| `hidebug.getGraphicsMemorySummary()` | 21 | GPU 显存摘要 | 测试构建 |
| `uiMaterial.getGlobalMaterialLevel()` | 26 | 算力档 | 仅 API26 |
| `hdsMaterial.getSystemMaterialTypes()` | 23 | 材质类型 | 仅 API23+ |
| `uiMaterial.isImmersiveMaterialSupported()` | 26 | 设备支持 | 仅 API26 |

### 3.8 证据缺口（明确“待验证”）

- HDS 每个符号在 API20/23/26 真机上的可用性、HMS 是否存在、模拟器是否带 UIDesignKit。
- `uiMaterial` 的完整组件支持范围、`DEFAULT` 在“无 metadata 升级”场景的真实行为、`Material.empty` 对系统组件的覆盖范围。
- `HdsVisualComponent` 的实际 GPU 成本、场景时长、`start/stop` 与页面生命周期时序。
- `hdsMaterial` 的真实视觉参数、`IMMERSIVE` 在哪些设备返回、`MaterialLevel` 与 `getGlobalMaterialLevel` 的对应关系。
- `hdsEffect` 点光源 `intensity/bloom/height` 的可用范围、流光 `startPos/endPos` 的取值范围、超过 12 光源的行为。
- 动态 import/lazy import 在 `@kit.UIDesignKit`/`@hms.hds.*` 上的可行性；官方社区提示 `@kit.*` 不能用于动态 `import()`，需用 `@ohos.*`/`@hms.*` 路径（待验证）。
- 主题 `ThemeControl.setDefaultTheme` 对已打开页面的即时刷新范围；首帧前设置主题的时序。
- 无真机：GPU 时间、功耗、热、AMOLED 烧屏、120Hz、材质真实观感全部 D 未验收。

---

## 4. 主责功能条目

### V-09 主题（深/浅/系统/AMOLED）

- **优先级 / 里程碑**: P0 · M1-C
- **验收等级**: E（主题切换/持久化/对比度/AMOLED 纯黑/启动闪白可在模拟器验收）；D（AMOLED 功耗/烧屏、真机材质、系统栏观感未验收）；C（`setColorMode`/`ThemeControl` 行为依赖系统）
- **用户行为**:
  - 设置页提供“跟随系统 / 浅色 / 深色 / AMOLED 纯黑”四选一；切换即时生效，不重启；重启后保持。
  - 系统深浅变化时，“跟随系统”立即跟随；非跟随模式不被系统覆盖。
  - AMOLED：页面背景纯黑 `#000000`，卡片/面板用 1px 半透明边框，不出现 blur/材质/阴影/光效；文字仍满足 4.5:1。
  - 启动无闪白：冷启动第一帧就是目标主题；深色/AMOLED 下启动图、窗口背景、状态栏图标一致。
  - 播放页主题切换不打断播放；不重建 Surface；不改变视频色彩（视频色彩由 03/K-34 负责）。
- **实现方案**:
  - 数据：`ThemeMode` 存 preferences（`appearance.theme`）；在 `AbilityStage`/`EntryAbility.onCreate` 读取，`windowStage.loadContent` 前设置窗口背景/系统栏；页面通过 `@Local`/`@StorageLink` 读取主题版本号。
  - 系统跟随：`ApplicationContext.setColorMode(ConfigurationConstant.ColorMode.COLOR_MODE_NOT_SET)`；浅色 `COLOR_MODE_LIGHT`；深色/AMOLED `COLOR_MODE_DARK`；监听 `EnvironmentCallback.onConfigurationUpdated` 刷新 token。
  - 应用 token：`resources/base` + `resources/dark` 双份；AMOLED 用 `ThemeControl.setDefaultTheme({ colors, darkColors })`（@12/@20）注入，或独立 AMOLED 主题作用域；所有颜色走 token，不硬编码。
  - 系统组件：`ThemeControl.setDefaultTheme` 让 Dialog/Slider/Toggle/Text 等跟随；`CustomTheme.darkColors` @20 提供暗色独立 token。
  - 系统栏：`window.setWindowSystemBarProperties({ statusBarContentColor, navigationBarColor, ... })`（@9；2in1 不生效，SDK 注释）；`statusBarContentColor` @8。
  - AMOLED：不使用 HDS/材质/模糊；`ThemeMode.AMOLED` 直接映射到 `EffectLevel.OFF`（V-13）。
  - 主题切换动画：200ms 颜色过渡（`motion.theme`）；不整页重建；不重新加载图片；Surface 不动。
- **HarmonyOS API**:
  - `ConfigurationConstant.ColorMode` @9；`ApplicationContext.setColorMode` @11（错误 16000011，需窗口已创建/页面已加载；主线程）。
  - `Configuration.colorMode` @9；`EnvironmentCallback.onConfigurationUpdated` @9。
  - `ThemeControl.setDefaultTheme(theme: CustomTheme)` @12；`CustomTheme.colors` @12；`CustomTheme.darkColors` @20；`Colors`/`CustomDarkColors` 类型见 `@ohos.arkui.theme.d.ts`。
  - `window.setWindowSystemBarProperties` @9；`SystemBarProperties.statusBarContentColor` @8；`navigationBarColor` @6；`setWindowLayoutFullScreen` @9（按需）。
  - `preferences` @9；`PersistenceV2`（按需，见 10）。
  - 无权限；系统栏 API 对 2in1 不生效；`setColorMode` 失败不阻断。
- **最佳实践**:
  - 先写 preferences 再应用；失败回退系统主题并保留用户选择。
  - 主题切换只改 token/颜色，不重建页面栈；避免整树 `if/else` 重建导致 Surface/列表状态丢失。
  - 深色/AMOLED 下重新检查边框、分割线、图标、进度条、禁用态、错误态、Snackbar 的对比度。
  - 不使用纯黑文字/纯黑图标；不使用大面积纯白；AMOLED 用边框而不是阴影表达层级。
  - 启动图/窗口背景与主题一致；避免 `setColorMode` 在首帧后调用造成闪变；若必须后置，使用同色启动图过渡。
  - 系统栏图标色与主题同步；浅色用深色图标，深色/AMOLED 用浅色图标；2in1 不依赖系统栏 API。
  - 主题切换时暂停 HDS 光效/材质（V-13），避免颜色过渡与材质动画叠加。
- **最新特性**:
  - API20：`CustomTheme.darkColors` 支持暗色独立 token；`Colors` 新 token（具体字段以 `@ohos.arkui.theme.d.ts` 为准）。
  - API26：新颜色 token（`Colors.primary` 等，具体以 SDK 为准，待验证）；uiMaterial 不进入 AMOLED 路径。
  - HDS material（@23）仅增强，不作为主题正确性依赖；HDS 不可用时主题仍完整。
  - HarmonyOS 7 的沉浸光感/系统材质与主题联动，但本产品 AMOLED 强制扁平。
- **动效 / 视觉 / 触觉**:
  - 主题切换 200ms 颜色过渡（`motion.theme`）；不做整页淡入淡出；不做 blur 过渡。
  - 状态栏/导航栏图标色 200ms 同步；启动无过渡（首帧即目标色）。
  - 无触觉、无音效。
  - AMOLED 切换时如果当前有 HDS 光效/材质，先停效果再切色（同一帧内完成，避免残留）。
- **失败 / 降级**:
  - `setColorMode` 失败（16000011/其他）→ 仅应用 token 生效，提示“部分系统组件需重启后完全生效”（可选）；不阻断。
  - `ThemeControl` 不可用/异常 → 应用 token + 标准组件色；记录日志。
  - AMOLED 资源缺失 → 回退深色；不闪白。
  - 系统深浅事件抖动 → 200ms 去抖；只应用最后一次。
  - 主题切换与播放/暂停/seek 并发 → 主题只改颜色，不触碰播放状态机；Surface 不重建。
  - 启动闪白 → 启动图/窗口背景/首帧同色；仍闪白则 P0 视觉缺陷。
- **性能预算**:
  - 主题切换 <100ms 完成 token 应用；首帧无闪白；整页重绘 ≤1 次。
  - 主题相关内存 <1MB；GPU 效果 0（AMOLED/播放态）。
  - 对比度：正文 ≥4.5:1，大文本/非文本 ≥3:1（T-04）。
  - 启动首帧 ≤300ms（与 06/13 口径一致，D 未验收）。
- **测试与验收**:
  - E：四模式切换、系统跟随、重启保持、三语、字体 1x/2x/3.2x、四模式 × 三语 × 大字组合；截图比对；AMOLED 中心区域像素 `#000000`；无 blur/材质节点；启动录屏/连续截图无白帧；状态栏图标色正确。
  - E：对比度脚本对 token 计算 + 截图像素采样；正文 4.5:1、大文本/非文本 3:1；禁用态仍可辨。
  - D：AMOLED 真机功耗（10min 静态/播放对比）、烧屏/残影、系统栏观感、`setColorMode` 时序、ThemeControl 对系统组件的覆盖。
  - C：`setColorMode`/`ThemeControl`/`darkColors` 在 API20/26 设备上的可用性；失败回退。
  - 通过阈值：无闪白、无不可读文字、无纯黑文字、AMOLED 无 blur/材质/阴影、切换不重启、播放不中断。
- **风险 / Spike**:
  - R-91-09-1（P0）：`setColorMode` 在页面已加载后调用导致首帧闪变/重启；需真机录屏。
  - R-91-09-2（P1）：`ThemeControl.setDefaultTheme` 对已打开页面/第三方组件的刷新范围；需真机验证。
  - R-91-09-3（P1）：AMOLED 烧屏/残影/功耗；需 D。
  - R-91-09-4（P1）：系统栏 API 在 2in1/TV 不生效；按设备降级。
  - R-91-09-5（P2）：AMOLED 无法自动检测；用户选项即可，不做自动。

### V-10 HDS 组件 / hdsEffect / hdsMaterial

- **优先级 / 里程碑**: P1 · M2
- **验收等级**: C（HDS/UIDesignKit 能力依赖）；D（真机观感/GPU/材质未验收）；E（门控/回退/flag/无崩溃可模拟器验收）
- **用户行为**:
  - 支持的 phone/tablet/2in1 上，媒体库/设置页可选使用 HDS 视觉增强：HdsNavigation 标题栏、HdsTabs 底部栏、HdsActionBar 操作栏、HdsListItem 列表项、HdsSnackBar 提示、HdsVisualComponent 装饰、hdsEffect 点光源/按压阴影/流光、hdsMaterial 标题栏/悬浮栏材质。
  - 不支持的设备/版本/TV 上，外观与交互与标准 ArkUI 一致，功能不缺失；用户看不到“HDS 缺失”的错误。
  - 设置页“视觉增强”总开关（默认跟随设备能力；低端/TV/AMOLED 默认关）；关闭后所有 HDS 视觉元素消失，但布局/功能不变。
  - 播放页/播放态不使用 HDS 视觉增强；不因 HDS 导致播放卡顿、Surface 重建、字幕遮挡。
- **实现方案**:
  - **适配层**：`HdsAdapter` 接口 + `HdsAdapterImpl`（HDS）与 `StandardAdapter`（标准 ArkUI）；页面只依赖接口；HDS 实现放在独立 HAR/HSP `feature_hds`，入口页不顶层 import；用 `import lazy`（API12+）或动态 `import()`/HSP 懒加载（待验证），失败回退标准。
  - **能力探测**：`canIUse('SystemCapability.UIDesign.HDSComponent.Core')`、`canIUse('SystemCapability.UIDesign.HDSPattern.Standard')`、`deviceInfo.sdkApiVersion`、`deviceInfo.deviceType`、feature flag；逐组件再按 `@since` 门控；所有 HDS 调用 `try/catch`。
  - **组件映射**：
    - `HdsNavigation` → `Navigation`；`HdsNavDestination` → `NavDestination`。
    - `HdsTabs` → `Tabs`；`HdsTabsController` → `TabsController`。
    - `HdsActionBar` → `Row` + `Button`。
    - `HdsListItem`/`HdsListItemCard` → `ListItem`/自定义卡片。
    - `HdsSideBar`/`HdsSideMenu` → 自定义侧栏（平板/2in1）。
    - `HdsSnackBar` → `promptAction.showToast`/自定义 Snackbar。
    - `HdsVisualComponent` → 静态渐变/边框卡片。
    - `hdsEffect` → 按压缩放/透明度/边框高亮。
    - `hdsMaterial` → `backgroundBlurStyle` 或纯色。
  - **hdsEffect 用法**：`visualEffect(new hdsEffect.HdsEffectBuilder().pressShadow(...).pointLight({...}).buildEffect())`；流光用 `new HdsEffectBuilder().shaderEffect({ effectType, animation, params, controller }).buildEffect()`；`ShaderEffectController` 在 `onAppear` 播放、`onDisAppear`/后台 `stop`；`HdsVisualComponent` 用 `scene(type, controller, cb, frameRateRange)`。
  - **hdsMaterial 用法**：`HdsNavigation.titleBar({ style: { systemMaterialEffect: { materialType: ADAPTIVE/IMMERSIVE, materialLevel: ADAPTIVE } } })`；`HdsTabs.barFloatingStyle({ systemMaterialEffect: {...}, thermoCtrl: true })`；`getSystemMaterialTypes()` 不含 IMMERSIVE 时用 `NONE` + `backgroundBlurStyle` 或纯色。
  - **HdsTabs 播放态**：`blurStrategy(BlurStrategy.DISABLE)`；`barBackgroundBlurStyle` 不使用；`barBackgroundColor` 用纯色/半透明。
  - **HDS 组件只用于非播放页**：媒体库、设置、详情、空态；播放页/迷你播放器/PiP/投屏不引入 HDS。
- **HarmonyOS API**:
  - `hdsEffect` @20；`HdsEffectBuilder`/`ShaderEffectController`/`PointLightEffect`/`EdgeFlowLightParam`/`AnimationParams`/`ExpectedFrameRateRange`。
  - `HdsVisualComponent`/`HdsSceneController`/`DualEdgeFlowLightWithMaskParam`/`HdsSceneType` @20；`@form` @22。
  - `HdsNavigation` @18；`HdsTabs`/`HdsTabsController` @20；`HdsActionBar`/`HdsListItem`/`HdsSideBar`/`HdsSideMenu`/`HdsSnackBar` @20；`HdsTabs` 悬浮栏/miniBar 字段 @23；`HdsTabsMiniBar` 类型 @24/设备 @26；`HdsBarLayoutMode` @24。
  - `hdsMaterial` @23；`MaterialType`/`MaterialLevel`/`SystemMaterialParams`/`getSystemMaterialTypes`。
  - `BlurStrategy` @20（HdsNavigation/HdsTabs）；`thermoCtrl` @23。
  - syscap：`UIDesign.HDSComponent.Core` / `UIDesign.HDSPattern.Standard`；HMS 专有；无权限。
  - 错误码：HDS 无公开业务错误码；按异常/`canIUse`/flag 处理；不得依赖具体错误码。
- **最佳实践**:
  - HDS 只做“增强层”，不改变信息架构/路由/状态管理；页面结构以标准 ArkUI 为准（G-21）。
  - 不在滚动项上用点光源；不在列表滚动时用按压阴影/流光；`HdsVisualComponent` 不放进 `List`/`Grid`。
  - 点光源每组件 1 个、每屏 ≤4；流光 1 个/屏、最长 3s；不用多色/彩虹。
  - `HdsNavigation` 标题栏 blur/material 只在非播放态；`HdsTabs` 播放态 `DISABLE`；低端/热节流关闭。
  - `HdsTabs` 悬浮栏的 `thermoCtrl: true` 让系统按温度调节；`barOpacity` 不低于 0.85 以保证文字可读。
  - `hdsMaterial` 只用 `ADAPTIVE`/`IMMERSIVE`；`MaterialLevel.ADAPTIVE` 优先；不假设效果一致。
  - HDS 组件必须有 `accessibilityText`/焦点顺序；装饰光效 `accessibilityLevel('no')`；不抢焦点。
  - 所有 HDS 调用包 try/catch；失败静默回退并记录一次性日志；不向用户暴露 HDS 名称/错误。
- **最新特性**:
  - API20：HDS 组件族 + hdsEffect + HdsVisualComponent + HdsTabs。
  - API23：hdsMaterial、HdsTabs 悬浮栏/miniBar 字段、`HdsAnimationMode`、`thermoCtrl`、`HdsTabsController.apply*Animation`；`HdsTabsMiniBar` 完整能力在设备 26。
  - API24：`HdsBarLayoutMode`；API26：`HdsTabsMiniBar` 设备生效、`HdsColorPicker`（不使用）、`HdsListItemStateStylesOptions`（不使用）。
  - 6.0.2(22)：HdsVisualComponent 支持 `@form`；本产品不做卡片，仅记录。
- **动效 / 视觉 / 触觉**:
  - HDS 自身动效由系统定义，不叠加自定义曲线；`HdsTabs` 切换用系统 `animationDuration`（默认由系统，不硬编码）。
  - `pressShadow` 120ms；`pointLight` 静态，不做逐帧动画；`flow` 1200ms/2 次/最长 3s。
  - 触觉/音效不新增；按 G-19。
  - 低端/减少动效：HDS 动画关闭或 0ms；流光不播放；只保留静态边框/颜色。
- **失败 / 降级**:
  - `canIUse` false / 版本不足 / 非 HMS / TV → 标准 ArkUI，无提示。
  - HDS 符号缺失/运行异常 → flag off + 标准回退 + 一次性日志；不崩溃。
  - `hdsMaterial` 不支持/`getSystemMaterialTypes` 无 IMMERSIVE → `MaterialType.NONE` + 纯色/`backgroundBlurStyle`。
  - `HdsVisualComponent` 启动失败 → 静态渐变卡片；不阻塞页面。
  - GPU/热/内存超预算 → 关闭流光/点光源 → 关闭材质/blur → 纯色。
  - 播放态 → 所有 HDS 重效果 OFF；`HdsTabs.blurStrategy(DISABLE)`；不重建页面。
  - 窗口失焦/后台/多窗口 resize → 暂停/停止光效；恢复后 200ms 再启。
- **性能预算**:
  - HDS 外壳额外开销 <1ms/帧（非播放页）；hdsEffect 点光源 ≤0.5ms、按压阴影 ≤0.3ms、流光 ≤1.5ms；HdsVisualComponent ≤1.5ms；hdsMaterial ≤2ms（护栏 3ms，与 92 `PB-MOTION-02`/§6.13/§12.3 一致）。
  - 效果相关 PSS 增量 ≤8MB（HDS 单独）、GPU 显存 ≤16MB；流光纹理 ≤4MB。
  - 非播放页 60fps 掉帧 ≤0.5%；播放态 HDS 效果 0。
  - 热节流：WARM 关闭流光/点光源；HOT 关闭材质/模糊；OVERHEATED 全 OFF。
- **测试与验收**:
  - E：API20/23/26 三档 mock（`sdkApiVersion` 覆写 + `canIUse` stub + feature flag）验证组件映射/回退/无崩溃；TV 模式验证无 HDS；HDS 异常注入验证静默回退；播放态验证 blur/material/light 节点为 0；HdsVisualComponent `start/stop` 生命周期；HdsTabs 迷你栏 26 门控。
  - D：phone/tablet/2in1 真机 HDS 观感、点光源/流光/材质、GPU/热/功耗；TV M3 仅 hdsEffect flag；HDS 组件焦点/读屏。
  - C：`canIUse` 两族 syscap、逐组件 @since、`getSystemMaterialTypes`、HDS 符号存在性；证据为 capability snapshot + 回退截图。
  - 通过：无崩溃；回退后功能/布局完整；播放态无重效果；效果不超过预算；D 未验收则标“未验收”。
- **风险 / Spike**:
  - R-91-10-1（P0）：HDS 逐符号可用性/非 HMS/模拟器缺失；`canIUse` 只查 syscap，可能“syscap 有但符号无”；需 try/catch + 独立模块 + 真机矩阵。
  - R-91-10-2（P0）：HDS 静态 import 到 API20 设备导致模块加载失败；必须独立 HAR/HSP + lazy/dynamic import；待验证。
  - R-91-10-3（P1）：点光源固定中心，滚动错位；已禁止滚动使用。
  - R-91-10-4（P1）：12 光源上限；本产品 4/屏、1/组件；超限行为待验证。
  - R-91-10-5（P1）：HdsTabsMiniBar 接口/多数字段 23、类型 24/设备 26；完整能力门控取 26。
  - R-91-10-6（P1）：HDS 专有 SDK 移除/许可证；见 9。
  - R-91-10-7（P2）：HDS 视觉在不同设备差异大；不承诺一致。

### V-11 uiMaterial / ImmersiveMaterial / systemMaterial

- **优先级 / 里程碑**: P1 · M2
- **验收等级**: C（API26/设备支持/材质等级）；D（真机观感/GPU/功耗未验收）；E（门控/回退/metadata/无崩溃可模拟器验收）
- **用户行为**:
  - API26 且设备支持的 phone/tablet/2in1 上，标准 Navigation 标题栏、底部 Tabs 悬浮栏、Dialog/Toast 可选系统沉浸材质；不支持时纯色/半透明表面，功能不变。
  - 设置页“系统材质”开关（默认关；仅 API26、`isImmersiveMaterialSupported()` 为 true 且**构建 metadata 为 `enable` 的材质版**时显示；默认 `disable` 构建隐藏或置灰，避免“假开关”）；打开后只影响非播放页的 chrome；关闭立即回纯色。
  - 播放页/播放态不使用系统材质；AMOLED 强制关闭；低端/热节流关闭。
  - 系统材质出现/消失不改变布局、不遮挡文字、不降低对比度。
- **实现方案**:
  - **应用级 metadata**：entry `module.json5` 配置 `ohos.arkui.UIMaterial.state`。M1/M2 默认 `disable`；只有“材质版”构建/flavor 才 `enable`。metadata 是静态的，不能运行时切换；`disable` 构建不显示材质开关；`enable` 构建的用户开关只控制组件级是否 `systemMaterial`，不能覆盖应用级 `disable`。
  - **构建策略**：`defaultConfig` 用 `disable`；`product`/`buildProfile` 的 `materialPreview` flavor 用 `enable`（构建期替换 metadata 或使用不同 module.json5 片段；具体以 hvigor 配置为准，待验证）。
  - **组件级**：`const mat = new uiMaterial.ImmersiveMaterial({ style: uiMaterial.ImmersiveStyle.REGULAR, materialColor: '#33FFFFFF', colorInvert: false, applyShadow: false, interactive: false, lightEffect: null })`；`Navigation.titleBar({ systemMaterial: mat })` 或 `Tabs.barFloatingStyle({ systemMaterial: mat })` 或 Dialog `systemMaterial`；关闭用 `uiMaterial.Material.empty` 或 `undefined`。
  - **支持探测**：`sdkApiVersion >= 26` + `uiMaterial.isImmersiveMaterialSupported()` + `getMaterialInfo().state === ENABLE`（`DEFAULT` 不算启用，`DISABLE` 不算）+ `getGlobalMaterialLevel() !== SMOOTH` + 非播放态 + 非 AMOLED + 非减少动效 + 用户开关；默认构建 metadata=`disable`。
  - **降级**：不支持 → `surface.translucent` + 1px 边框 + 静态阴影（非播放态）；`SMOOTH` → 纯色；AMOLED → 纯黑 + 边框；播放态 → 纯色。
  - **不要混用**：同一组件不再设置 `backgroundColor`/`border`/`shadow`/`backgroundBlurStyle`；不再叠加 HDS `hdsMaterial`。
- **HarmonyOS API**:
  - `@ohos.arkui.uiMaterial` @26：`Material`/`MaterialType.IMMERSIVE`/`MaterialState`/`MaterialInfo`/`getMaterialInfo`/`ImmersiveStyle`/`MaterialLevel`/`getGlobalMaterialLevel`/`isImmersiveMaterialSupported`/`ImmersiveOptions`/`LightEffectOptions`/`ImmersiveMaterial`/`Material.empty`。
  - `CommonMethod.systemMaterial(material: SystemUiMaterial | undefined)` @26。
  - `NavigationTitleOptions.systemMaterial` @26；`TabsFloatingStyle.systemMaterial` @26；`promptAction`/Dialog 选项 `systemMaterial` @26。
  - metadata `ohos.arkui.UIMaterial.state`（entry 模块，`default|enable|disable`）。
  - 无权限；syscap `SystemCapability.ArkUI.ArkUI.Full`；设备元数据含 TV/wearable，但本产品只用 phone/tablet/2in1。
  - 错误码：无公开业务错误码；不支持时属性无效，不抛错（按文档语义）；仍 try/catch。
- **最佳实践**:
  - 默认 `disable`，避免 API26 Dialog/Toast 自动材质带来的性能/视觉不可控（SDK `MaterialState.DEFAULT` 注释明确部分组件默认启用）。
  - 只用 `REGULAR`/`THICK` 做标题栏/Tab；`ULTRA_THIN` 透明度过高，文字对比风险大，不用于承载文字。
  - `materialColor` 必须半透明；不要用完全不透明色（会完全挡住材质过滤）。
  - `colorInvert` 只在 `THIN/ULTRA_THIN` 且系统资源特殊值下可能生效；不依赖，必须做文字对比度检查。
  - `applyShadow: false`（AMOLED/深色/低端）；`interactive: false`（静态栏）；`lightEffect: null`（不做光感反馈，避免额外 GPU）。
  - 组件背景透明/半透明；不要与背景色/边框/阴影/模糊同用。
  - 组件级 `uiMaterial.Material.empty` 只能关闭“支持组件级材质”的组件；不支持组件级 API 的组件无法用 `empty` 关闭，只能依赖应用级 `disable` 或不使用（SDK 注释）。
  - 材质只用于 L3/L4 chrome；不覆盖视频、字幕、海报主图；播放页禁用。
  - 系统材质按设备算力自适应；不试图用自定义 blur 模拟；不承诺与设计稿像素一致。
  - 低端/热/内存/减少动效 → 关闭；多窗口失焦 → 保留静态材质，不播放材质动画。
- **最新特性**:
  - API26 新增 `uiMaterial`/`ImmersiveMaterial`/`systemMaterial`；应用级 metadata；`getGlobalMaterialLevel`/`isImmersiveMaterialSupported`。
  - API23 的 `hdsMaterial` 是并行路径，不是替代；API20 无系统材质。
  - HarmonyOS 7 的“沉浸光感”应用级开关与组件级材质；本产品默认 `disable`，只在材质版构建开启。
- **动效 / 视觉 / 触觉**:
  - 材质出现/消失由系统 200ms 过渡；不叠加自定义动画；不改变布局。
  - 无触觉、无音效；`lightEffect` 关闭（避免视觉噪声）。
  - 减少动效：材质直接切换（系统过渡缩短/关闭，具体待验证）；不做自定义缩放。
- **失败 / 降级**:
  - API<26 / 不支持 / metadata disable / level SMOOTH → 纯色/半透明 + 边框。
  - `isImmersiveMaterialSupported` false → 不显示开关；组件不设置材质。
  - `getMaterialInfo().state === DISABLE` → 组件级材质无效；不要重复尝试。
  - 材质导致文字对比不足 → 改 `REGULAR`/纯色；P1 视觉缺陷。
  - 材质与播放/主题/多窗口并发 → 播放态/AMOLED 直接 OFF；窗口失焦暂停材质动画。
  - 构建失败（API26 符号静态 import 到低版本）→ 独立模块 + 动态加载；不进入 API20 代码路径。
- **性能预算**:
  - 材质 ≤2ms GPU/层目标（护栏 3ms，92 `PB-MOTION-02`/§6.13/§12.3）；同屏 ≤1 层；覆盖面积 ≤30% 视口；PSS 增量 ≤16MB；GPU 显存增量 ≤24MB。
  - 非播放页 60fps 掉帧 ≤0.5%；播放态材质 0。
  - 开关切换 <100ms；无不必要整页重绘。
- **测试与验收**:
  - E：API26 mock + `isImmersiveMaterialSupported` false/true + metadata `default/enable/disable` 三态；组件级 `Material.empty`；播放态/AMOLED/低端/减少动效降级；API20/23 路径不加载 uiMaterial；截图/无崩溃。
  - D：API26 真机（phone/tablet/2in1）材质观感、GPU、功耗、热、120Hz、不同 `MaterialLevel`；TV 不使用；AMOLED 关闭。
  - C：`isImmersiveMaterialSupported`、`getGlobalMaterialLevel`、`getMaterialInfo`、`MaterialState` 实际值；设备矩阵。
  - 通过：无崩溃；文字对比达标；回退完整；播放态无材质；D 未验收标“未验收”。
- **风险 / Spike**:
  - R-91-11-1（P0）：API26 默认 `DEFAULT` 可能自动启用 Dialog/Toast 材质；必须显式 `disable`；升级设备行为待真机验证。
  - R-91-11-2（P0）：metadata 静态，无法运行时切换；用户开关只能控制组件级；若产品要求“运行时全局开关”，需重新设计构建/模块策略。
  - R-91-11-3（P1）：`uiMaterial` 组件支持范围/`Material.empty` 覆盖范围待验证。
  - R-91-11-4（P1）：材质视觉随设备算力变化，不保证一致；验收用“可读/不刺眼/不遮挡”而非像素一致。
  - R-91-11-5（P1）：静态 import 高版本模块导致 API20 崩溃；独立模块 + lazy import。
  - R-91-11-6（P2）：TV/wearable 元数据存在但产品不用；不要误开。

### V-12 模糊 / 材质 / 阴影 / 光效 / 排版

- **优先级 / 里程碑**: P1 · M2
- **验收等级**: C（HDS/材质/光效能力）；D（真机 GPU/功耗/观感未验收）；E（规则/降级/开关/无崩溃可模拟器验收）
- **用户行为**:
  - 非播放页的面板/悬浮栏有轻量模糊/静态阴影；播放页只保留 scrim 和纯色控件；AMOLED/低端/减少动效为扁平。
  - 用户设置“视觉增强”可一键关闭所有模糊/阴影/光效；关闭后布局不变、可读性不降。
  - 海报墙滚动不模糊、不阴影抖动；按压/选中反馈在 120ms 内完成；不出现光斑错位/闪烁。
  - 字幕/标题不被材质/光效遮挡；视频上文字始终可读。
- **实现方案**:
  - **统一 EffectPolicy**（V-13）：页面只请求 `EffectLevel` 与 `SurfaceStyle`，不直接写 blur/材质/光效；`SurfaceStyle = { background: solid|translucent|blur|material, shadow: elev0..4, border, light: none|point|flow }`。
  - **模糊**：优先 `backgroundBlurStyle(BlurStyle.COMPONENT_REGULAR)`；需要自定义半径时 `backgroundEffect({radius:16, saturation:1.2, brightness:1.0, color:'#33121212'})`；同屏 1 层；不嵌套；不用于滚动项；不对文字 `blur()`。
  - **阴影**：`shadow({radius, color, offsetX:0, offsetY})`；elev.1-4；播放态/AMOLED 用 1px 边框替代；滚动中关闭阴影。
  - **渐变**：海报底/空态用 `linearGradient`/`radialGradient` 静态资源；底部标题遮罩 0→70%；不使用动画渐变。
  - **光效**：`hdsEffect` 点光源/按压阴影/流光按 V-10；HdsVisualComponent 只用于非播放页；播放态/滚动/TV/AMOLED 全部 OFF。
  - **排版**：`type.*` token；正文 `fp`；时间码 tabular；视频文字 scrim；字幕样式由 S-08，91 只保证底/对比度。
  - **层级**：L0-L5 按 1.3；L5 光效 `hitTestBehavior(None)` + `accessibilityLevel('no')`。
  - **开关**：用户“视觉增强”总开关 → `EffectLevel.OFF`；低端/热/内存/减少动效自动降级；播放态强制 OFF。
- **HarmonyOS API**:
  - `blur` @7、`backdropBlur` @7、`backgroundBlurStyle` @9、`foregroundBlurStyle` @10、`backgroundEffect` @11；`BlurStyle` @9、`COMPONENT_*` @11；`BackgroundEffectOptions` @11（`radius` 必填；`saturation` 0–50 建议；`brightness` 0–2 建议；`color` 默认透明；`policy`/`inactiveColor` @14）。
  - `shadow` @7；`linearGradient`/`radialGradient` @7；`blendMode` @7/11；`visualEffect` @12。
  - `hdsEffect` @20；`HdsVisualComponent` @20（非 TV）；`hdsMaterial` @23；`uiMaterial` @26。
  - `hidebug.getGraphicsMemorySync` @14 / `getGraphicsMemorySummary` @21（测试构建）；`thermal.getLevel` @9。
  - 无权限；GPU/材质能力为 C；HDS 为 HMS 专有。
- **最佳实践**:
  - 先保证可读性，再谈材质：任何 blur 下文字必须有 scrim 或足够不透明度；对比度按最差背景算。
  - 模糊只做“背景”，不做“内容”；一个页面最多一个 blur 层；不在 `List`/`Grid` 的 item 上 blur。
  - 阴影只表达层级，不表达装饰；同屏 ≤3 个阴影层；滚动中关闭；AMOLED 用边框。
  - 光效只在交互反馈/瞬时状态；点光源固定中心，不滚动；流光最长 3s；不常驻。
  - 渐变用静态资源/一次性绘制；不在 `onAreaChange`/滚动回调里改渐变。
  - 排版：正文不设固定高度；标题不单行截断关键信息；3.2x 下可滚动；时间码等宽；字幕底不用材质。
  - 低端设备先关流光/点光源，再关材质/blur，最后关阴影；scrim/边框/焦点环永不关。
  - 性能回归：任何新增 blur/材质/光效必须带 GPU/掉帧/内存证据；没有证据不算通过。
- **最新特性**:
  - API20：HDS hdsEffect/HdsVisualComponent；`BlurStrategy` 可让 HDS 标题栏/Tab 自适应。
  - API23：hdsMaterial；`thermoCtrl` 让 HDS 按温度调节。
  - API26：uiMaterial 可替代自定义 blur 做系统组件；本产品只在材质版构建使用；不与自定义 blur 叠加。
- **动效 / 视觉 / 触觉**:
  - 按压 120ms；面板 300ms；流光 1200ms/2 次；光效退出 120ms；主题 200ms；减少动效 0/100ms。
  - 触觉/音效按 G-19；光效不发声、不震动。
  - 闪烁 <3Hz；不做频闪/呼吸灯；不做全屏流光。
- **失败 / 降级**:
  - GPU 超预算（连续 30 帧 >1.5ms 流光/2ms blur）→ 关闭对应效果；仍超 → 全部 OFF。
  - 掉帧 >1%（30fps）或 >0.5%（60fps）持续 5s → 降级一档。
  - 热：WARM 关流光/点光源；HOT 关材质/blur；OVERHEATED 全 OFF。
  - 内存：PSS/GPU 超预算 → 卸载效果纹理 → 关闭效果。
  - 播放/后台/PiP/投屏/多窗口失焦 → OFF/暂停；恢复 200ms 后再启。
  - AMOLED/减少动效/低端/TV → OFF 或仅边框/焦点环。
  - 效果不可用/异常 → 纯色 + 边框；不阻塞。
- **性能预算**:
  - 60Hz 帧预算 16.7ms；UI 重效果 GPU ≤4ms；blur ≤2ms/层（24vp thick ≤2.5ms）；材质 ≤2ms/层（护栏 3ms）；流光 ≤1.5ms；点光源 ≤0.5ms；阴影 ≤0.3ms。
  - 非播放页总 UI GPU ≤6ms；播放态 UI 重效果/scrim/控件 GPU ≤1ms（硬上限；OSD 总预算见 06/92 `PB-UI-01` ≤4ms/帧，不是重效果预算）。
  - 效果 PSS ≤16MB；GPU 显存 ≤24MB；流光纹理 ≤4MB。
  - 60fps 掉帧 ≤0.5%；30fps ≤1%；效果开关 <100ms；无逐帧分配。
  - 功耗：效果只在交互/瞬时；10min 浏览 +≤0.3W（目标，D 未验收）。
- **测试与验收**:
  - E：开关/降级/播放态/AMOLED/减少动效/低端/热 mock；blur/材质/光效节点数量；无崩溃；截图；内存相对回归。
  - D：真机 GPU/掉帧/功耗/热；1080p/4K/HDR 播放态 suppression；120Hz；AMOLED；2in1 窗口 resize。
  - C：blur/材质/光效能力；HDS/uiMaterial 支持。
  - 通过：预算内、无花屏/闪烁/错位、文字可读、播放态 0 重效果；D 未验收标“未验收”。
- **风险 / Spike**:
  - R-91-12-1（P0）：blur/材质与视频 GPU 竞争；必须 EffectPolicy 强制 OFF；真机验证。
  - R-91-12-2（P0）：文字在材质/渐变上对比不足；需截图采样。
  - R-91-12-3（P1）：流光/点光源观感与光斑错位；禁止滚动；真机校准 intensity/bloom。
  - R-91-12-4（P1）：AMOLED 纯黑与材质/阴影冲突；强制扁平。
  - R-91-12-5（P1）：渐变 banding/色带；用静态资源/抖动；真机检查。
  - R-91-12-6（P2）：不同 GPU 驱动差异；按设备降级。

### V-13 视觉特效 API / 设备门控与播放态禁用

- **优先级 / 里程碑**: P0 · M1-C
- **验收等级**: E（门控/降级/播放态禁用/无崩溃/开关可模拟器验收）；D（真机效果/GPU/热/功耗未验收）；C（HDS/材质/光效能力）
- **用户行为**:
  - 任何设备上打开 App 不因 HDS/高版本 API 崩溃；不支持的效果自动消失，功能不变。
  - 视频播放/缓冲/seek 时 UI 不出现 blur/材质/光效/动态阴影；暂停时最多静态边框；退出播放后效果恢复。
  - 低端/热/内存压力/减少动效/AMOLED/TV/投屏/PiP/后台自动降级，不出现“越降越卡”或“效果闪一下”。
  - 设置“视觉增强”可关闭全部效果；关闭后布局/可读性/功能不变。
  - 不出现“效果开关打开但实际不支持”的假象；不支持时开关隐藏或置灰并说明原因。
- **实现方案**:
  - **能力快照**：启动/配置变化时采集 `VisualCapability`：
    - `api = deviceInfo.sdkApiVersion`
    - `deviceType = deviceInfo.deviceType`（phone/tablet/2in1/tv）
    - `hdsCore = canIUse('SystemCapability.UIDesign.HDSComponent.Core')`
    - `hdsPattern = canIUse('SystemCapability.UIDesign.HDSPattern.Standard')`
    - `uiMaterialSupported = api >= 26 && uiMaterial.isImmersiveMaterialSupported()`
    - `hdsMaterialTypes = api >= 23 && hdsCore ? hdsMaterial.getSystemMaterialTypes() : []`
    - `materialLevel = api >= 26 ? uiMaterial.getGlobalMaterialLevel() : hdsMaterialLevelFromTypes()`
    - `reduceMotion = api >= 23 ? accessibility.isAnimationReduceEnabledSync() : userReduceMotion`
    - `thermal = thermal.getLevel()`
    - `userVisualPref = FULL|REDUCED|OFF`
    - `theme = SYSTEM|LIGHT|DARK|AMOLED`
  - **EffectLevel**：`FULL | REDUCED | OFF`。
    - `FULL`：允许 blur/材质/点光源/按压阴影/流光（非播放、非 AMOLED、非 TV、非低端）。
    - `REDUCED`：纯色/半透明 + 1px 边框 + 静态阴影（≤elev.1）；无 blur/材质/光效；100ms 过渡。
    - `OFF`：扁平；仅 scrim、边框、焦点环；0ms 过渡。
  - **播放态**：订阅播放状态机（01/K-05、06/G-01）：
    - `PREPARING/PLAYING/BUFFERING/SEEKING` → `OFF`（video active）。
    - `PAUSED` 且 Surface 可见 → `REDUCED`（无动画效果，允许静态边框）。
    - `IDLE/COMPLETED/ERROR` 且不在播放页 → 按能力给 `FULL/REDUCED`。
    - mini 播放器可见 → 视为 video active；投屏/PiP/后台视频 → `OFF`。
  - **作用域叠加（不得按 page 收窄）**：只要 video active（全屏/mini/PiP/投屏/后台视频，含 `PREPARING/PLAYING/BUFFERING/SEEKING`），无论当前是 `player`/`library`/`settings`/`detail`/`overlay` 哪一页，`EffectScope = OFF` 无条件生效；页面类型只能在非 video active 时进一步限制，不能覆盖/放开该 OFF。
  - **降级顺序**（成本从高到低）：流光 → 点光源 → 材质/blur → 动态阴影/按压阴影 → 装饰渐变；scrim/边框/焦点环永不降。
  - **门控实现**：
    - 先 `api >= since`，再 `canIUse`，再 `try/catch`，再 feature flag，再用户开关；四者全真才启用。
    - 禁止静态 import `@ohos.arkui.uiMaterial`/`@hms.hds.*` 到 API20 代码路径；HDS/材质代码放独立 HAR/HSP；`import lazy`（API12+）或动态 `import()`（`@ohos.*`/`@hms.*` 路径，待验证）。
    - 顶层只 import 标准 ArkUI；HDS/材质实现通过 `await import()`/HSP 懒加载；失败回退。
  - **播放态一致性**：主题切换/窗口 resize/折叠/多窗口切换时，先应用 `EffectLevel.OFF`，再改布局/颜色；恢复后 200ms 再启效果。
  - **日志**：记录能力快照、降级原因、效果开关；不记录用户视频内容；日志脱敏（X-05）。
- **HarmonyOS API**:
  - `deviceInfo.sdkApiVersion` @6、`deviceInfo.deviceType` @6；`DeviceTypes` @20。
  - `canIUse` 全局；`thermal.getLevel()` @9；`display.supportedRefreshRates` @20；`accessibility.isAnimationReduceEnabledSync()` @23、`onAnimationReduceStateChange()` @23。
  - `uiMaterial` @26；`hdsMaterial` @23；`hdsEffect` @20；HDS 组件 @18/20/23/24/26。
  - `hidebug.getPss()` @8、`getGraphicsMemorySync()` @14、`getGraphicsMemorySummary()` @21（测试构建）。
  - 无权限；无系统 API 可查“当前是否视频播放”，由应用状态机提供（01/06）。
  - 错误码：各 API 无公开业务错误码；按异常/不支持处理；`setColorMode` 16000011 见 V-09。
- **最佳实践**:
  - 门控不是“编译通过就调用”；`canIUse` 只查 syscap，必须叠加 API 版本/符号/try-catch。
  - 所有效果统一走 `EffectPolicy`，禁止页面直接写 `backgroundBlurStyle`/`hdsEffect`/`systemMaterial`。
  - 播放态判断用状态机事件，不用“页面是否可见”猜测；mini/PiP/投屏/后台都算 video active。
  - 效果开关切换要幂等；重复关闭不报错；恢复时从 `OFF` 逐级到 `FULL`，不跳变。
  - 低端/热/内存降级要可逆；用户设置可覆盖自动降级（但播放态不可覆盖）。
  - 每次启动重新评估（内存/热/系统版本会变）；能力快照缓存到配置变化/热事件/前后台切换。
  - 不向用户展示内部 API/错误码；只说“已为你优化视觉性能”或“当前设备不支持该效果”。
  - 不伪造效果：不支持时隐藏/置灰开关；不用静态图片假装材质。
- **最新特性**:
  - API20：HDS/hdsEffect 可用；无材质/减少动效 API；用应用开关。
  - API23：hdsMaterial + 减少动效系统 API + 温度控制；仍无 uiMaterial。
  - API26：uiMaterial/systemMaterial + metadata + 材质等级；默认 `disable`。
  - API26 设备元数据含 TV/wearable，但本产品 TV 只用标准 ArkUI；不要因“元数据有”就启用。
- **动效 / 视觉 / 触觉**:
  - `FULL`：90 token；`REDUCED`：100ms opacity/颜色，无 spring/缩放/流光；`OFF`：0ms 直切。
  - 触觉不因效果降级关闭（G-19）；但流光/点光源关闭不能用震动补偿。
  - 播放态 OSD：scrim 200ms 淡入、控件 120ms；不 blur、不材质、不发光。
- **失败 / 降级**:
  - HDS 符号缺失/异常 → 标准回退；不崩溃。
  - uiMaterial 不支持/`SMOOTH`/disable → 纯色。
  - 热 WARM → REDUCED（关流光/点光源）；HOT → OFF 材质/blur；OVERHEATED → 全 OFF。
  - 内存/GPU 超预算 → 逐级关闭；仍超 → OFF。
  - 播放/投屏/PiP/后台/多窗口失焦 → OFF/暂停。
  - AMOLED/减少动效/低端/TV → OFF 或仅边框/焦点环。
  - 门控失败/异常 → 保守 OFF + 日志；不重试循环。
- **性能预算**:
  - 能力探测 <50ms 启动、<10ms 配置变化；决策缓存，不逐帧计算。
  - 效果开关/降级 <100ms 完成；不造成掉帧；不重建 Surface/页面。
  - 播放态 UI 重效果/scrim/控件 GPU ≤1ms（OSD 总预算另见 06/92 `PB-UI-01` ≤4ms/帧）；非播放页效果 GPU ≤4ms；PSS/GPU 见 V-12。
  - 降级后 60fps 掉帧 ≤0.5%；无效果残留/闪烁。
- **测试与验收**:
  - E：3 API × 5 形态 × 6 播放状态 × 4 主题 × 3 动效等级 的组合矩阵（可抽样）；断言 `EffectLevel`、效果节点、无崩溃、无残留；HDS/材质不可用 mock；TV 无 HDS；AMOLED 无 blur/材质；reduce motion；用户开关；播放态 suppression；窗口 resize/失焦；注入异常。
  - E（本轮 P0 补充）：`settings`/`detail`/`overlay`/`library` 页面 × `miniVisible`/`pip`/`casting`/`backgroundVideo` 组合；断言 `computeEffectLevel` 一律返回 `OFF`，且节点树中 `backgroundBlurStyle`/`backgroundEffect`/`systemMaterial`/`hdsEffect`/`HdsVisualComponent` 节点数为 0；同样组合在 `PAUSED + Surface 可见` 时只允许 `REDUCED`（无 blur/材质/光效）。
  - D：真机 phone/tablet/2in1/TV（TV 仅 hdsEffect flag）；GPU/掉帧/功耗/热/120Hz；播放态 30min；AMOLED。
  - C：`canIUse`/`sdkApiVersion`/`isImmersiveMaterialSupported`/`getSystemMaterialTypes`/`getMaterialInfo`/`getGlobalMaterialLevel`/`thermal`；证据为 capability snapshot + fallback。
  - 通过：无崩溃；不支持时 100% 回退；播放态 0 重效果；降级可逆；D 未验收标“未验收”。
- **风险 / Spike**:
  - R-91-13-1（P0）：播放态 suppression 未强制执行/被页面绕过；需代码评审 + 测试钩子 + EffectPolicy 单一入口。
  - R-91-13-2（P0）：`canIUse` 假阳性/静态 import 高版本模块导致 API20 崩溃；独立模块 + 版本 + try/catch。
  - R-91-13-3（P1）：mini/PiP/投屏/后台状态与 EffectPolicy 的映射不一致；需状态机单测。
  - R-91-13-4（P1）：热/内存事件抖动导致效果反复开关；去抖/滞回。
  - R-91-13-5（P1）：用户开关与自动降级冲突；播放态优先，其他用户可覆盖。
  - R-91-13-6（P2）：不同设备/系统版本能力快照差异；日志 + 矩阵。

---

## 5. 与 13 个域文档的交叉引用（必须落地到 ID）

> 本节不是“泛泛协同”，而是接口契约：每个域文档需要向 91 提供什么，91 向它保证什么。

| 域文档 | 相关 ID | 91 需要的输入 | 91 保证的输出 | 边界/禁止 |
|---|---|---|---|---|
| 01 播放内核 | K-04/K-05/K-06/K-09/K-13/K-35 | 播放状态机（PREPARING/PLAYING/PAUSED/BUFFERING/SEEKING/COMPLETED/ERROR）、Surface 可见性、mini/PiP/cast 状态 | 播放态 `EffectLevel.OFF`；暂停 `REDUCED`；退出播放恢复；不重建 Surface | 91 不改播放状态机/不解码/不碰 Surface；K-35 的 GLES 后处理与 V-12 互斥预算 |
| 02 格式/编码/HDR | K-18..K-29 | HDR/DRM 标志、像素格式、能力探测结果 | HDR/DRM 播放时关闭所有 UI 重效果；不在 HDR 画面上叠材质/光效 | 91 不做 tone mapping；HDR 色彩由 K-34 |
| 03 视频渲染/同步 | K-30..K-35、X-05 | GPU 预算、GLES 后处理开关、帧调度 | 播放态 UI 重效果/scrim/控件 GPU ≤1ms；UI blur 与 GLES 后处理不同时开；效果不抢帧 | 91 不做 shader 后处理；K-35 的 1080p ≤2ms/4K ≤6ms 优先 |
| 04 音频 | A-01..A-14、A-05/A-06 | 音频焦点/中断、audio-only 状态 | audio-only 可用轻量视觉；焦点丢失/中断时暂停光效；不干扰音频线程 | 91 不创建音频/不改变音量；触觉/音效归 G-19 |
| 05 字幕 | S-01..S-17、S-06/S-08 | 字幕样式/位置/双字幕/延迟 | 字幕底只用 scrim/渐变；不用材质/blur；对比度 4.5:1；不遮挡 | 91 不解析字幕；样式由 S-08；字幕区域禁止 L5 光效 |
| 06 播放器 UI/手势 | P-01、G-01、G-02、G-19 | OSD 显隐、手势 HUD、触觉开关、减少动效 | OSD scrim/控件 token；播放态无重效果；HUD 120ms/60fps；触觉不新增 | 91 不重复 90 动效 token；不改变手势仲裁 |
| 07 媒体库/文件 | L-05、L-16、L-17 | 海报墙/列表/信息面板布局 | 海报墙滚动无 blur/阴影抖动；卡片静止才阴影；空态渐变占位 | 91 不做图片解码/懒加载；L-16 的 2:3/列数由 07 |
| 08 网络来源 | N-01..N-18 | 连接中/缓冲/错误状态 | “连接中”可短时流光（≤3s）；错误态扁平；不常驻 | 91 不改变网络重试/缓存；流光不代表真实进度 |
| 09 投屏/后台/PiP | C-01..C-16、C-09/C-10/C-11 | PiP/cast/后台状态、系统窗口 | PiP/cast 不渲染应用 UI 效果；后台 stop 光效；投屏页扁平 | 91 不控制 PiP 窗口/投屏；系统 PiP 材质不归 91 |
| 10 应用外壳/自适应/TV | G-21、G-22、G-24、G-25、G-26-D | 断点/形态/窗口状态/主题/多窗口 | HDS 外壳增强 + 标准回退；TV 无 HDS；2in1 材质；AMOLED token | 91 不改变路由/状态管理；G-25 TV 标准 ArkUI |
| 11 安全/隐私/权限 | X-01..X-12 | 权限/日志/许可证/隐私要求 | 视觉 API 无权限；日志脱敏；HDS 许可证/移除方案；测试截图用合成素材 | 91 不申请权限；不读用户内容；不网络上传 |
| 12 构建/Native/打包 | K-36..K-40、X-11 | HSP/HAR 划分、API26 编译、HDS 依赖、SBOM | HDS/材质独立模块 + lazy import；NOTICE/许可证；可移除 | 91 不引入 Native 依赖；不静态 import 高版本 |
| 13 测试/无障碍/性能 | T-01..T-15、T-03/T-04/T-11/T-12/T-13/T-15 | 测试矩阵/工具/证据格式/无障碍要求 | E/D/C 用例、预算、对比度、减少动效、截图/Profiler 证据 | 91 不替代 13 的测试框架；D 未验收不冒充 |

### 5.1 与 90 动效的具体接口

| 90 条目 | 91 依赖 | 91 约束 |
|---|---|---|
| V-01 token | `motion.fast/normal/exit/panel/spring` | 91 不新增全局曲线；只加效果自身时长 |
| V-02 动效分级 | `FULL/REDUCED/OFF` | 91 的 EffectLevel 与之一致；播放态强制 OFF |
| V-03 OSD | 淡入/位移 | 91 提供 scrim/控件 token；播放态无 blur/材质 |
| V-04 HUD | 数值滚动/防抖 | 91 提供 HUD 底/描边；不发光 |
| V-05 加载/错误 | 骨架/指示器 | 91 提供静态渐变/边框；流光仅连接中且 ≤3s |
| V-06 页面转场 | Navigation/自定义 | 91 提供材质/表面；减少动效 0ms |
| V-07 mini→全屏 | geometryTransition | 91 不重建 Surface；材质不参与共享元素 |
| V-08 列表/卡片 | 出现/排序/拖拽 | 91 提供卡片阴影/圆角；滚动中无 blur/阴影 |

### 5.2 与 06 的具体 token 对齐

- 06 已定义 `motion.fast 120ms`、`motion.normal 200ms`、`motion.exit 150ms`、`motion.panel 300ms motion.standard`、`scrim 0→55%`、触觉 `haptic.*`。91 完全复用，不另起一套；弹簧基线统一 `springMotion(0.35,0.86,0)`，且 spring 不写固定 duration。
- 06 的 OSD 性能预算“≤4ms/帧、60fps、120Hz cap 60”与 91 的“播放态 UI 重效果/scrim/控件 GPU ≤1ms”不冲突：4ms 是 OSD 总预算（布局/绘制/动画合计），不是重效果预算；1ms 是重效果/scrim/控件的硬上限，重效果目标为 0。
- 06 的减少动效“0ms/100ms”与 91 的 `REDUCED/OFF` 对齐；91 不新增第三种。

### 5.3 与 05 字幕的具体约束

- 字幕底：只用 `color.scrim` 或 `color.gradient.bottom`；禁止 `backgroundBlurStyle`/`hdsMaterial`/`uiMaterial`/`hdsEffect`。
- 字幕文字对比度：正文 4.5:1；描边/阴影只作辅助，不作主要可读性手段；AMOLED 不叠加发光。
- 双字幕/大字体：字幕区域高度变化时，不在字幕上做光效/材质；避免遮挡。
- S-08 的样式 token 与 91 的 `type.*` 对齐；字幕字号不由 91 强制。

### 5.4 与 09 的具体约束

- PiP 窗口由系统渲染，应用不控制其材质；应用内 PiP 入口按钮用标准控件，150ms 过渡、轻触觉（G-19），不做 blur/发光。
- 投屏页/本地后台：不渲染视频 Surface 时，UI 可用 `REDUCED`；不播放流光/点光源；不因投屏状态频繁切换效果。
- 后台：`HdsSceneController.stop()`、`ShaderEffectController.stop()`；恢复前台后 200ms 再启。
- PiP/投屏与播放态 suppression 的组合：`C-09/C-10` 状态变化 → EffectPolicy 立即 OFF，不等页面可见性。

### 5.5 与 10 的具体约束

- HDS 外壳只在 phone/tablet/2in1；TV 标准 ArkUI（G-25）。
- 2in1 窗口 resize/拖拽：暂停 blur/材质/光效；resize 结束 200ms 后恢复；避免逐帧重建材质。
- 多窗口失焦：暂停光效/材质动画；保留静态表面；不销毁页面。
- 主题/AMOLED：见 V-09/G-26-D；AMOLED 强制 `EffectLevel.OFF`（除边框/焦点）。
- 折叠/悬停：光效不跨折痕；悬停态用静态边框，不用流光。

### 5.6 与 03 的 GPU 边界

- K-35 的 GLES 后处理（1080p ≤2ms、4K ≤6ms、总 GPU ≤60%）是视频路径预算；V-12 的 UI 效果是独立预算；两者不同时开启（X-05）。
- 播放态 UI 重效果 0；GLES 后处理开启时 UI blur 0；反之亦然。
- 任何“视频滤镜/锐化/色彩”不在 91；91 不做 HDR tone mapping/AI 超分（OUT-04）。

### 5.7 与 13 的验收接口

- E 用例、D 用例、C 用例见第 8 节；证据格式与 T-06 一致；指标定义与 13 的 4.1 一致。
- 无障碍：T-03 语义/焦点、T-04 大字体/高对比/减少动效；91 的装饰层必须 `accessibilityLevel('no')`，不抢焦点。
- 性能：T-11/T-12/T-13；91 的 GPU/掉帧/内存/功耗预算必须进 92 的总预算；D 未验收。
- 测试工具：T-15 的 UiTest/hdc/PerfTest；91 的截图/对比度/帧率脚本作为测试资产。

---

## 6. API / 设备降级矩阵

### 6.1 逐 API 门控

| 能力 | API20（6.0） | API23（6.1） | API26（7.x） | 门控表达式 | 降级 |
|---|---|---|---|---|---|
| `hdsEffect` | 可用（HMS+Core syscap） | 可用 | 可用 | `api>=20 && canIUse(Core) && flag.hds && level==FULL && !playback`；TV 另加 `flag.hds.tv && !playback && tier!=low` | 静态边框/透明度 |
| `HdsVisualComponent` | 可用（非 TV） | 可用 | 可用 | `api>=20 && canIUse(Core) && flag.hds && !tv && !playback && level==FULL` | 静态渐变卡片 |
| `HdsTabs` | 可用（非 TV） | 可用 | 可用 | `api>=20 && canIUse(Core) && flag.hds && !tv && !playback` | 标准 Tabs |
| `HdsTabs` 悬浮栏 / 迷你栏 | 不可用 | 悬浮栏可用；迷你栏设备 26 | 可用 | `api>=23 && !tv && !playback`（悬浮）；`api>=26 && !tv && !playback`（迷你） | 标准 Tab 栏 |
| `HdsBarLayoutMode` | 不可用 | 不可用 | 可用（24+） | `api>=24 && !tv && !playback` | 默认布局 |
| `HdsNavigation` | 可用（18+） | 可用 | 可用 | `api>=18 && canIUse(Core) && flag.hds && !tv && !playback` | 标准 Navigation |
| `HdsActionBar` | 可用 | 可用 | 可用 | `api>=20 && canIUse(Pattern) && flag.hds && !tv && !playback` | Row/Button |
| `HdsListItem` | 可用 | 可用 | 可用 | `api>=20 && canIUse(Pattern) && flag.hds && !tv && !playback` | ListItem |
| `hdsMaterial` | 不可用 | 可用（非 TV） | 可用 | `api>=23 && canIUse(Core) && !tv && !playback && !amoled && !reduceMotion && level==FULL` | 纯色/背景 blur |
| `uiMaterial` | 不可用 | 不可用 | 可用 | `api>=26 && isImmersiveMaterialSupported() && !amoled && !playback && !reduceMotion && level==FULL && userVisualPref==FULL` | 纯色/半透明 |
| `systemMaterial` | 不可用 | 不可用 | 可用 | `api>=26 && isImmersiveMaterialSupported() && getMaterialInfo().state===ENABLE && !playback && !amoled && !reduceMotion && userVisualPref` | 纯色 |
| `metadata` | 忽略（待验证） | 忽略（待验证） | 读取 | entry 模块；默认 `disable` | 无 |
| `backgroundBlurStyle` | 可用 | 可用 | 可用 | `!playback && !amoled && !reduceMotion && level==FULL` | 纯色 |
| `backgroundEffect` | 可用（11+） | 可用 | 可用 | `!playback && !amoled && !reduceMotion && level==FULL` | 纯色 |
| `shadow` | 可用 | 可用 | 可用 | `!amoled && !playback`；REDUCED 仅静态 ≤elev.1 | 边框 |
| 减少动效系统 API | 不可用 | 可用 | 可用 | `api>=23` | 应用开关 |
| AMOLED | 应用 token | 应用 token | 应用 token | 用户选择 | 深色 |

### 6.2 设备矩阵

| 设备 | HDS 组件 | hdsEffect | hdsMaterial | uiMaterial | blur/材质 | 光效 | 备注 |
|---|---|---|---|---|---|---|---|
| phone | 可选（18/20+） | 可选 | 23+ 可选 | 26+ 可选 | 非播放态 | 非播放态、≤4/屏 | 主目标 |
| 折叠（按 phone） | 可选 | 可选 | 23+ 可选 | 26+ 可选 | 非播放态；折叠/resize 暂停 | 不跨折痕 | 折叠 D 未验收 |
| tablet | 可选（HdsNavigation/SideBar） | 可选 | 23+ 可选 | 26+ 可选 | 非播放态；面板可大 | 非播放态 | 平板 D 未验收 |
| 2in1 | 可选（Navigation/SideBar） | 可选 | 23+ 可选 | 26+ 可选 | 非播放态；resize 暂停 | 非播放态 | 窗口/键盘 D 未验收 |
| TV | **禁止**（产品） | 显式 flag 下可评估 | 禁止 | 禁止（产品） | 禁止 | 禁止（除焦点环） | G-25；TV M3 |
| wearable/car | 不支持 | 不支持 | 不支持 | 不支持 | 不支持 | 不支持 | 不在产品范围 |

- **TV 口径**：SDK 中 hdsEffect/HdsActionBar/HdsListItem 含 TV 元数据，但产品明确“TV 仅 hdsEffect 可评估，且默认关”；HdsTabs/HdsNavigation/HdsVisualComponent/hdsMaterial/uiMaterial 一律不用。
- **模拟器**：HDS/材质路径可能不存在；E 只用 mock/flag 验回退；不把模拟器 HDS 结果当 D。

### 6.3 降级顺序（从高成本到低成本）

1. 关闭连续流光（`HdsVisualComponent`/`ShaderEffectController`）。
2. 关闭点光源（`hdsEffect.pointLight`）。
3. 关闭系统/HDS 材质（`uiMaterial`/`hdsMaterial`）。
4. 关闭背景模糊（`backgroundBlurStyle`/`backgroundEffect`）。
5. 关闭动态/按压阴影（`pressShadow`/`shadow`）。
6. 关闭装饰渐变/半透明表面。
7. 保留：scrim、1px 边框、焦点环、纯色控件、文字对比度。

- 永不禁用：文字可读性 scrim、焦点环、错误/警告的语义色+图标、触控热区。
- 降级可逆：热/内存恢复后逐级恢复；用户手动开关优先于自动降级（播放态除外）。
- 降级不能改变布局/触控顺序/读屏语义。

### 6.4 播放态 / 后台 / PiP / 投屏 / 多窗口

| 状态 | EffectLevel | 具体 |
|---|---|---|
| 视频 PREPARING/PLAYING/BUFFERING/SEEKING | OFF | 无 blur/材质/点光源/流光/动态阴影；OSD 仅 scrim+纯色 |
| 视频 PAUSED（画面可见） | REDUCED | 静态边框/半透明；无动画效果；可保留静态阴影 |
| 视频 COMPLETED/ERROR（播放页） | REDUCED/OFF | 结束卡纯色；不庆祝发光 |
| mini 播放器可见 | OFF | 媒体库页面也不得 blur/材质/光效 |
| PiP | OFF | 系统窗口；应用内不渲染效果 |
| 投屏/CASTING | OFF | 本地 UI 扁平；远端不归 91 |
| 后台 | OFF | `stop()` 光效/材质动画；不空转 |
| 多窗口失焦 | REDUCED | 暂停动画；保留静态表面 |
| 窗口 resize/折叠 | OFF（临时） | 结束 200ms 后恢复 |
| audio-only 播放 | REDUCED | 可用静态表面；不播放持续流光；不干扰音频 |

### 6.5 低端 / 热 / 内存

| 条件 | 判定 | EffectLevel | 动作 |
|---|---|---|---|
| 低端设备 | T-12 DeviceTier=low / `performanceClass` 低 | OFF | 纯色+边框；关闭 HDS 材质/光效 |
| 中端 | 默认 | REDUCED/FULL | 非播放页允许材质/轻 blur；无流光常驻 |
| 高端 | 默认 | FULL | 允许材质/blur/点光源/短流光 |
| 热 WARM(2) | `thermal.getLevel()` | REDUCED | 关流光/点光源；材质可保留 |
| 热 HOT(3) | 同上 | OFF | 关材质/blur/阴影/光效 |
| 热 OVERHEATED(4+) | 同上 | OFF | 全扁平；只保留 scrim/边框 |
| 内存/GPU 超预算 | `hidebug` + 帧预算 | 逐级降 | 先关效果纹理，再关效果 |
| 掉帧超阈值 | 30 帧 >预算 / 5s 掉帧 | 逐级降 | 记录并提示“已优化视觉” |

- 触觉不降级（G-19）；但光效关闭时不得用触觉“补偿”。
- 热/内存事件要滞回：进入 OFF 后 30s 内不反复恢复；恢复需连续 10s 正常。

### 6.6 AMOLED

- 背景 `#000000`；卡片 `#000000` + 1px `#1FFFFFFF` 边框；无阴影/blur/材质/光效。
- 文字 `#F2FFFFFF`/`#B3FFFFFF`；强调色用 `#7AA2FF`；避免纯黑文字/纯黑图标。
- 大面积纯黑 + 小面积亮色；避免长时间静态高亮（烧屏风险）。
- 启动图/窗口背景纯黑；状态栏图标浅色。
- 主题切换先停效果再切色；播放态本来 OFF。
- D 验收：10min 静态/播放功耗对比、烧屏/残影、夜间可读性。

### 6.7 减少动效 / 高对比 / 大字体

- 减少动效（API23+ 系统 / API20 应用开关）：`EffectLevel.OFF` 或 `REDUCED`；流光/点光源/材质过渡关闭；页面转场 0ms/100ms；无 spring/缩放/视差。
- 高对比：始终按 4.5:1/3:1 设计；开关只增强边框/焦点；不用颜色单独表达状态；材质/光效在高对比下关闭（避免降低对比）。
- 大字体 3.2x：OSD 可换行/滚动；按钮 ≥48vp；时间码可 1.75x 但提供完整值；效果不遮挡文字；材质/光效关闭或降低。
- 闪烁 <3Hz；自动播放/循环有暂停入口；光效不做频闪。

### 6.8 TV

- 标准 ArkUI；无 HdsTabs/HdsNavigation/HdsVisualComponent/hdsMaterial/uiMaterial。
- `hdsEffect` 只在显式 feature flag、非播放页、低端降级允许时评估；默认关。
- 焦点环 2vp 高对比 + 外发光 4vp（不用 blur）；无材质/流光；卡片纯色+1px 边框。
- 10-foot：字号放大、对比增强、焦点顺序与视觉一致；遥控焦点不进入装饰光效。
- TV 性能：低端芯片避免 blur/材质/大阴影；用纯色/边框。

---

## 7. 性能预算与测量

### 7.1 帧预算（目标，D 未验收）

| 项 | 预算（60Hz） | 说明 |
|---|---:|---|
| 帧总预算 | 16.7ms | 60Hz；120Hz 时效果仍按 60fps 上限 |
| UI 主线程 | ≤8ms | 布局/状态/事件 |
| 渲染线程 | ≤8ms | 绘制/合成 |
| UI 重效果 GPU | ≤4ms | blur/材质/光效合计 |
| 模糊 | ≤2ms/层（24vp thick ≤2.5ms） | 1 层，面积 ≤30% 视口 |
| 材质（HDS/uiMaterial） | ≤2ms/层（护栏 3ms，92 `PB-MOTION-02`/§6.13/§12.3） | 1 层 |
| 流光 | ≤1.5ms | 瞬时，30fps 上限 |
| 点光源 | ≤0.5ms | 静态，≤4 组件/屏 |
| 阴影 | ≤0.3ms | 静态 |
| 播放态 UI 重效果 | 0ms | 重效果目标 0；scrim/控件硬上限 ≤1ms |
| 掉帧 | ≤0.5%（60fps）/≤1%（30fps） | 5s 窗口 |

- **组合上限（本轮裁定）**：上表单项预算不能相加。`UI 重效果 GPU ≤4ms/帧` 是**同屏所有效果合计**的硬上限；效果组合必须满足下列互斥矩阵，禁止以“每项都没超”推导总预算：
  - `blur` 与 `hdsMaterial/uiMaterial/systemMaterial` 二选一，不得同屏；
  - `flowLight` 与 `pointLight` 二选一，不得同屏；
  - 同屏最多 1 层 blur/材质、1 个光效、≤4 个点光源组件、静态阴影 ≤1 层；
  - 打开两个及以上效果时，先按 §6.3 顺序降级，直到合计 ≤4ms；实测顺序为 flow → point → material → blur → shadow。
- 验收必须增加 `max-effects` 用例：在允许的最大组合下测合计 GPU；超 4ms 按固定顺序降级并记录；只测单项预算不算通过。
- 120Hz 设备：效果 `expected=60/min=15/max=60`，不锁 120；视频帧率由 03 负责。
- 4K/HDR/DRM 播放：UI 重效果 0；不新增合成层。
- 低端：效果 0 或仅静态边框；帧预算优先给播放/滚动。

### 7.2 内存/功耗

| 项 | 预算 | 测量 |
|---|---:|---|
| 效果 PSS 增量 | ≤16MB | `hidebug.getPss()` 前后对比 |
| GPU 显存增量 | ≤24MB | `hidebug.getGraphicsMemorySync()` @14 / `getGraphicsMemorySummary()` @21 |
| 流光纹理 | ≤4MB | 测试构建 |
| 材质/模糊缓存 | ≤8MB | 测试构建 |
| 效果开关 | <100ms | 埋点 |
| 功耗增量 | ≤0.3W（10min 浏览，目标） | 外部功率计 D |
| 热 | 机身 ≤45°C（待校准） | `thermal` + 测温 D |

### 7.3 测量方法

- **E（模拟器/测试构建）**：
  - PerfTest：`PAGE_SWITCH_COMPLETE_TIME`、`LIST_SWIPE_FPS`（T-13/T-15）。
  - `hidebug.getPss()`/`getGraphicsMemorySync()` 前后对比。
  - UiTest `screenCap`/`dumpLayout` 记录节点树（效果节点数/层级）。
  - hitrace `gfx/graphic/view/ace` 看帧时序；模拟器只做相对回归。
- **D（真机）**：
  - DevEco Profiler/SmartPerf：GPU、帧率、掉帧、温度、功耗泳道；版本记录。
  - 外部功率计：10min 稳定段，去掉首尾 30s；报告 P50/P95。
  - 240fps 相机/录屏：首帧、效果出现/消失、闪烁、光斑。
  - AMOLED：10min 静态/播放功耗、烧屏/残影。
  - 120Hz：`display.supportedRefreshRates` + 帧率；效果不锁 120。
- **C（能力）**：
  - `canIUse`、`sdkApiVersion`、`deviceType`、`isImmersiveMaterialSupported`、`getGlobalMaterialLevel`、`getSystemMaterialTypes`、`getMaterialInfo`、`thermal.getLevel`。
  - 逐符号 try/catch 探测（HDS 组件构造/属性），记录成功/失败。
- **证据格式**：设备型号/系统 build/API/构建号/主题/字体/动效开关/播放状态/效果等级/时间戳/截图/录屏/trace/原始日志；D 至少 5 次 P50/P95；E 至少 1 次 + 截图。

### 7.4 自动降级算法（建议）

```ts
// 伪代码，不是业务实现
type EffectLevel = 'FULL' | 'REDUCED' | 'OFF';

function computeEffectLevel(cap: VisualCapability, playback: PlaybackSnapshot, page: PageKind): EffectLevel {
  // 播放态优先，任何页面都不能覆盖：与附录 B 及 §0.1 #13 的无条件抑制规则一致。
  // 不得按 page 收窄；settings/detail/overlay/library 在 mini/PiP/投屏/后台视频可见时同样 OFF。
  if (playback.videoActive || playback.miniVisible || playback.pip || playback.casting || playback.backgroundVideo) return 'OFF';
  if (page === 'player' || page === 'cast' || page === 'pip') return 'OFF';

  if (cap.theme === 'AMOLED') return 'OFF';
  if (cap.deviceType === 'tv') return 'OFF';
  if (cap.userVisualPref === 'OFF') return 'OFF';
  if (cap.reduceMotion) return 'REDUCED';
  if (cap.thermal >= ThermalLevel.HOT) return 'OFF';
  if (cap.thermal === ThermalLevel.WARM) return 'REDUCED';
  if (cap.materialLevel === 'SMOOTH') return 'REDUCED';
  if (!cap.hdsCore && !cap.uiMaterialSupported) return 'REDUCED';
  if (cap.userVisualPref === 'REDUCED') return 'REDUCED';
  return 'FULL';
}

function applyEffectPolicy(level: EffectLevel, page: PageKind): VisualTokens {
  if (level === 'OFF') return FLAT_TOKENS;       // 纯色 + 边框 + scrim
  if (level === 'REDUCED') return REDUCED_TOKENS; // 静态 + 100ms
  return FULL_TOKENS;                             // blur/材质/光效
}
```

- `videoActive` 严格定义为 PREPARING/PLAYING/BUFFERING/SEEKING；mini 可见、PiP、投屏、后台视频是**独立**的抑制条件，任一为真都必须 `OFF`。页面不可作为豁免条件：settings/detail/overlay 在 mini/PiP/投屏/后台视频可见时同样 `OFF`。
- `PAUSED` 且画面可见：`REDUCED`（无 blur/材质/光效/动态阴影），不算 `OFF`，但不允许动画效果。
- 热/内存事件去抖 30s；恢复需连续 10s 正常。
- 任何页面不得绕过 `computeEffectLevel` 直接写效果属性。

---

## 8. 验收方法（E/D/C）

### 8.1 测试资产

- 合成测试视频：1080p30 H.264 SDR、4K30 H.264、HDR10（D 用）、DRM（D 用）；不含隐私内容。
- 测试图：棋盘格、灰阶、彩色色块、2:3 海报、字幕样例。
- 主题：Light/Dark/AMOLED/System；字体 1x/2x/3.2x；三语。
- 设备：模拟器 phone（API26 编译，API20 兼容 mock）；真机 phone/tablet/2in1/TV（TV 仅 M3）。
- 工具：UiTest、PerfTest、hitrace、Profiler/SmartPerf、功率计、240fps 相机、对比度脚本。

### 8.2 E 用例（模拟器/测试构建）

| ID | 用例 | 步骤 | 通过阈值 | 证据 |
|---|---|---|---|---|
| VE-01 | 四主题切换 | System/Light/Dark/AMOLED 逐一切换 | 即时生效；不重启；无闪白；重启保持 | 截图×4/录屏 |
| VE-02 | 系统跟随 | 改系统深/浅，应用“跟随系统” | 200ms 内跟随；非跟随模式不变 | 录屏/日志 |
| VE-03 | AMOLED 纯黑 | 切 AMOLED，打开媒体库/设置/错误页 | 背景像素 `#000000`；无 blur/材质/阴影/光效节点 | 截图/节点树 |
| VE-04 | 对比度 | token + 截图像素计算 | 正文 ≥4.5:1；大文本/非文本 ≥3:1 | 脚本输出 |
| VE-05 | 大字体 | 1x/2x/3.2x × 四主题 × 三语 | 无截断/重叠；按钮 ≥48vp；可滚动 | 截图/`dumpLayout` |
| VE-06 | 启动无闪白 | 冷启动 Dark/AMOLED | 首帧即目标色；无白帧 | 录屏/连续截图 |
| VE-07 | HDS 不可用回退 | `canIUse=false` + flag off | 标准 Navigation/Tabs/List；功能完整；无崩溃 | 截图/日志 |
| VE-08 | API20 门控 | 强制 `sdkApiVersion=20` | 不加载 uiMaterial/hdsMaterial；HDS 可选；无崩溃 | 日志/节点树 |
| VE-09 | API23 材质门控 | 强制 23 + HDS mock | 仅 HDS 标题栏/悬浮栏材质；无 uiMaterial | 截图/日志 |
| VE-10 | API26 材质门控 | 强制 26 + `isImmersiveMaterialSupported` true/false | true 显示材质；false 纯色；metadata disable 不显示 | 截图/日志 |
| VE-11 | 播放态禁用 | 播放 1080p30，打开 OSD/媒体库/mini | blur/材质/光效/动态阴影节点 0；只 scrim/控件 | 节点树/截图 |
| VE-12 | 用户关闭 | 关闭“视觉增强” | 所有效果消失；布局不变；可恢复 | 截图/节点树 |
| VE-13 | 减少动效 | API23 mock + 应用开关 | 0ms/100ms；无 spring/流光；触觉保留 | 录屏/日志 |
| VE-14 | 热降级 | mock thermal WARM/HOT/OVERHEATED | WARM 关流光/点光源；HOT 关材质/blur；OVERHEATED 全 OFF | 节点树/日志 |
| VE-15 | 低端降级 | `/` mock low tier | 纯色+边框；无 HDS 材质/光效 | 截图 |
| VE-16 | 光源预算 | 构造 4 个点光源组件 | 每组件 1 光源；每屏 ≤4；无滚动使用 | 节点树/截图 |
| VE-17 | 流光生命周期 | 打开/离开页面、后台、播放 | 页面隐藏/后台/播放时 `stop()`；无空转 | 日志/帧率 |
| VE-18 | 迷你栏门控 | API24 vs 26 | 24 不显示/降级；26 显示；无崩溃 | 截图/日志 |
| VE-19 | TV 无 HDS | `deviceType=tv` | 无 HdsTabs/HdsNavigation/HdsVisualComponent/hdsMaterial/uiMaterial；焦点环正常 | 截图/节点树 |
| VE-20 | 2in1 resize | 拖动窗口/分屏 | resize 期间效果暂停；结束 200ms 恢复；无花屏 | 录屏/日志 |
| VE-21 | PiP/投屏 | 进入 PiP/投屏 | 应用内效果 OFF；无残留/闪烁 | 截图/日志 |
| VE-22 | 装饰无障碍 | 读屏/焦点遍历 | 装饰层 `accessibilityLevel('no')`；不抢焦点；不播报 | `dumpLayout`/日志 |
| VE-23 | 效果内存 | 开/关效果各 5 次 | PSS 增量 ≤16MB；GPU 显存 ≤24MB（模拟器相对） | `hidebug` 日志 |
| VE-24 | 截图证据 | 每用例保存 PNG | 命名/设备/构建/模式可追溯 | 证据目录 |

### 8.3 D 用例（真机）

| ID | 用例 | 设备 | 通过阈值 | 证据 |
|---|---|---|---|---|
| VE-D01 | HDS 观感 | phone/tablet/2in1 | 无错位/闪烁；文字可读；与标准回退一致 | 截图/录屏 |
| VE-D02 | 点光源/流光 GPU | 同上 | ≤0.5ms/≤1.5ms；掉帧 ≤0.5% | Profiler/SmartPerf |
| VE-D03 | hdsMaterial | API23+ 非 TV | `IMMERSIVE` 可用；无材质时纯色；对比度达标 | 截图/日志 |
| VE-D04 | uiMaterial | API26 phone/tablet/2in1 | 支持时材质正常；不支持纯色；无遮挡 | 截图/日志 |
| VE-D05 | AMOLED | AMOLED 真机 | 10min 功耗/烧屏/残影；纯黑无漏光 | 功率计/照片 |
| VE-D06 | 120Hz | 120Hz 真机 | 效果不锁 120；帧率/掉帧达标 | Profiler |
| VE-D07 | 热/功耗 | 30min 浏览+播放 | 温度/功耗在预算；降级生效 | 功率计/thermal |
| VE-D08 | 4K/HDR/DRM suppression | 旗舰机 | 播放态 0 重效果；无额外合成层 | Profiler/截图 |
| VE-D09 | TV hdsEffect | TV M3 | 仅显式 flag；无 HDS 组件；焦点正常 | 截图/日志 |
| VE-D10 | 2in1 窗口 | 2in1 | resize/多窗无花屏；效果暂停/恢复 | 录屏 |
| VE-D11 | 真实对比度 | phone/tablet | 4.5:1/3:1；强光下可读 | 色度计/截图 |
| VE-D12 | 减少动效/高对比 | 真机系统开关 | 效果降级；触觉保留；焦点可见 | 录屏/日志 |

### 8.4 C 用例（能力探测）

| ID | 用例 | 通过 | 证据 |
|---|---|---|---|
| VE-C01 | HDS syscap | `Core/Pattern` 两族结果 | capability snapshot |
| VE-C02 | HDS 逐符号 | 构造/属性探测成功/失败 | 日志 |
| VE-C03 | hdsMaterial 类型 | `getSystemMaterialTypes()` | 日志 |
| VE-C04 | uiMaterial 支持/等级 | `isImmersiveMaterialSupported`/`getGlobalMaterialLevel` | 日志 |
| VE-C05 | metadata 状态 | `getMaterialInfo()` default/enable/disable | 日志 |
| VE-C06 | 热等级 | `thermal.getLevel()` 0-6 | 日志 |
| VE-C07 | TV HDS | 无 HDS 组件；hdsEffect flag 关 | 截图/日志 |
| VE-C08 | AMOLED 用户设置 | 主题切换/持久化 | 截图 |

### 8.5 通过/失败阈值

- **P0 阻断**：API20 崩溃；播放态出现 blur/材质/光效；HDS 缺失导致功能不可用；AMOLED 出现白闪/材质；字幕/关键文字不可读；D 项冒充通过；隐私/DRM 截图泄露。
- **P1**：对比度不足；光效错位/闪烁；效果超预算；降级不可逆；HDS 回退布局错乱；用户开关无效。
- **P2**：材质观感差异；非关键过渡时长；文案。

### 8.6 命令与工具（本机 hdc 3.2.0f；具体子命令以设备版本为准）

```bash
hdc list targets -v
hdc install -r entry-default-signed.hap
hdc shell uitest screenCap -p /data/local/tmp/ve.png
hdc shell uitest dumpLayout -p /data/local/tmp/ve.json
hdc file recv /data/local/tmp/ve.png ./evidence/
hdc shell hitrace -t 10 -b 8192 gfx graphic view ace input
hdc shell aa test -b <bundle> -m <module> -s unittest OpenHarmonyTestRunner -s timeout 60000
hdc shell hilog
hdc bugreport ./evidence/bugreport.zip
```

- `uitest` CLI 子命令在不同 API 可能变化；执行前 `hdc shell uitest -h` 固化。
- GPU/功耗用 DevEco Profiler/SmartPerf/功率计；命令/指标以设备版本为准（待验证）。
- 对比度脚本：sRGB 线性化 + WCAG 公式；输出 token/截图两套结果。
- 截图证据：PNG + 设备/构建/模式/时间戳；D 证据含 5 次 P50/P95。

### 8.7 回归/CI

- E 集：每次 PR 跑门控/回退/播放态/主题/减少动效/截图；<10min。
- D 集：每里程碑跑 HDS/材质/GPU/AMOLED/120Hz/热；记录设备矩阵。
- 任何新增 blur/材质/光效必须附预算/证据；否则不合并。
- 任何 HDS/材质 API 变更必须更新 capability snapshot 与回退截图。

---

## 9. 安全、隐私、许可证

### 9.1 HDS/UIDesignKit

- HDS 是华为 HMS 专有 SDK（`@kit.UIDesignKit`/`@hms.hds.*`），非开源；使用受华为 SDK 许可约束。
- 不在应用中单独分发/反编译 HDS SDK；构建依赖由 HMS SDK 提供；NOTICE/SBOM 登记（12/X-11）。
- HDS 不可用时必须标准回退；保留“移除 HDS 依赖”的构建开关与代码路径。
- 需法务/许可证复核：个人使用/内部测试阶段可用；未来上架前重新评审（README 1）。
- HDS 不申请权限、不读用户数据、不网络上传（按当前 API 语义；待安全复核）。

### 9.2 ArkUI uiMaterial

- `uiMaterial` 是 ArkUI 系统 API（OpenHarmony/HarmonyOS），无权限；不涉及第三方库许可证。
- `module.json5` metadata 不包含用户数据；`getMaterialInfo` 只读应用配置。

### 9.3 隐私

- 视觉测试使用合成视频/图片，不使用用户媒体库；截图不含个人信息/DRM 内容。
- 效果日志只记录能力/开关/降级原因；不记录文件名、路径、视频内容、账号。
- 不上传截图/材质信息；不做“视觉分析”网络请求。
- 投屏/PiP 不因视觉效果改变媒体 URI/代理；V-12 不触碰 C-12 安全模型。

### 9.4 Claims / 合规

- 对外只写“可选视觉增强，支持设备上生效，可关闭”；禁止“全特效/电影级/空间美学顶级/零卡顿”。
- C 项必须带“取决于设备/系统版本”；D 项无真机证据写“未验收”。
- AMOLED 不承诺省电百分比；只说“纯黑主题，功耗取决于内容/亮度”。
- HDS 不承诺“与系统应用一致”；材质不承诺“与设计稿一致”。

### 9.5 移除方案

- HDS/材质代码独立 HAR/HSP；入口只依赖 `HdsAdapter`/`MaterialAdapter` 接口。
- 关闭 feature flag → 标准 ArkUI；移除 HAR/HSP 不改变页面结构。
- 构建脚本保留 `withoutHds` flavor；CI 验证无 HDS 依赖可编译/运行。
- 第三方许可证清单更新；SBOM 不含 HDS 源码。

---

## 10. 失败/降级矩阵（汇总）

| 故障/条件 | 检测 | 降级 | 用户提示 | 验收 |
|---|---|---|---|---|
| HDS syscap 缺失 | `canIUse` | 标准 ArkUI | 无 | E |
| HDS 符号缺失/异常 | try/catch + 逐符号探测 | 标准 ArkUI + flag off | 无 | E/D |
| HDS 组件崩溃 | 异常/日志 | 标准回退；本次会话禁用 HDS | 无 | E |
| hdsMaterial 不支持 | `getSystemMaterialTypes` | 纯色/背景 blur | 无 | E/C |
| uiMaterial 不支持 | `isImmersiveMaterialSupported` | 纯色/半透明 | 开关隐藏 | E/C |
| metadata disable | `getMaterialInfo` | 纯色 | 无 | E |
| 播放态 | 播放状态机 | OFF | 无 | E/D |
| 热 WARM/HOT/OVERHEATED | `thermal.getLevel` | REDUCED/OFF | 可选“已优化视觉” | D |
| 低端 | DeviceTier | OFF/REDUCED | 可选 | E/D |
| 内存/GPU 超预算 | 帧预算/hidebug | 逐级 OFF | 可选 | D |
| AMOLED | 主题 | OFF（材质/blur/阴影/光效） | 无 | E/D |
| 减少动效 | 系统/应用开关 | REDUCED/OFF | 无 | E |
| TV | deviceType | 标准 ArkUI；hdsEffect flag 关 | 无 | E/D |
| PiP/投屏/后台 | 状态机 | OFF/stop | 无 | E/D |
| 多窗口失焦/resize | 窗口事件 | 暂停/临时 OFF | 无 | D |
| 主题切换失败 | 16000011/异常 | 应用 token；重启提示 | 可选 | E |
| 启动闪白 | 录屏 | 启动图/窗口背景同色 | 无 | E/D |
| 文字对比不足 | 截图/token | 提高 scrim/改纯色/加边框 | 无 | E |
| 光效闪烁/错位 | 录屏/截图 | 关闭光效 | 无 | E/D |
| 效果开关无效 | 用户操作 | 修复；不支持则隐藏 | 说明原因 | E |

---

## 11. 风险 / Spike / 未解决项

### 11.1 P0 风险

| ID | 风险 | 影响 | 关闭条件 |
|---|---|---|---|
| R-91-01 | HDS 逐符号可用性/非 HMS/模拟器缺失/静态 import 崩溃 | V-10 全线；API20 启动崩溃 | 独立 HSP + lazy/dynamic import；API20/23/26 真机逐符号探测；无崩溃；标准回退 |
| R-91-02 | 播放态 suppression 未强制执行/被页面绕过 | 视频卡顿/掉帧/功耗 | EffectPolicy 单一入口 + 代码评审 + 播放态节点树为 0 的 E/D 证据 |
| R-91-03 | uiMaterial API26 默认自动材质 + metadata 静态 + 无运行时全局开关 | 视觉/性能不可控；用户开关受限 | metadata 显式 disable；材质版构建验证；`getMaterialInfo` 证据 |
| R-91-04 | 无真机：材质/光效/GPU/功耗/AMOLED/120Hz 全 D 未验收 | 不能宣称效果/性能达标 | M1.5 真机矩阵；P50/P95；Profiler/功率计 |
| R-91-05 | AMOLED/材质/光效导致文字对比不足或烧屏 | 可读性/硬件 | 截图/色度计；AMOLED 10min；4.5:1/3:1 |

### 11.2 P1 / P2

| ID | 风险 | 级别 | 处置 |
|---|---|---|---|
| R-91-06 | 点光源固定中心/滚动错位 | P1 | 禁止滚动；静态卡片 |
| R-91-07 | 12 光源上限/超限行为未知 | P1 | 1/组件、4/屏；真机探测 |
| R-91-08 | HdsTabsMiniBar 接口/多数字段 23、类型 24/设备 26 | P1 | 完整能力门控 26 |
| R-91-09 | ThemeControl 刷新范围/首帧时序 | P1 | 真机录屏；启动前主题 |
| R-91-10 | HDS 专有 SDK 许可证/移除 | P1 | 法务复核；独立模块；wire-off |
| R-91-11 | 材质/光效跨设备观感差异 | P1 | 不承诺一致；回退纯色 |
| R-91-12 | 渐变 banding/光斑 | P1 | 静态资源/抖动；真机 |
| R-91-13 | 热/内存事件抖动导致效果反复 | P1 | 30s 滞回/10s 恢复 |
| R-91-14 | 用户开关与自动降级冲突 | P1 | 播放态优先；其他用户覆盖 |
| R-91-15 | 高对比/大字体下效果遮挡 | P1 | 效果关闭/布局滚动 |
| R-91-16 | TV hdsEffect 低端性能 | P2 | 默认关；flag 评估 |
| R-91-17 | 2in1 resize 材质重建 | P2 | 暂停/恢复 |
| R-91-18 | 动态 import `@kit.*` 限制 | P2 | 用 `@ohos.*`/`@hms.*`；待验证 |

### 11.3 未解决项（必须 Spike/真机关闭）

1. HDS 在 API20 真机/模拟器上的实际存在性、HMS 依赖、逐符号可用性。
2. `uiMaterial` 的完整组件支持范围、`DEFAULT` 在升级设备的真实行为、`Material.empty` 覆盖范围。
3. `HdsVisualComponent` 的实际 GPU 成本、场景时长、`start/stop` 生命周期。
4. `hdsMaterial` 的真实视觉参数、`IMMERSIVE` 返回设备、`MaterialLevel` 与算力档映射。
5. `hdsEffect` 点光源 `intensity/bloom/height` 范围、流光 `startPos/endPos` 范围、超 12 光源行为。
6. 动态 import/lazy import 在 `@kit.UIDesignKit`/`@hms.hds.*` 的可行性；独立 HSP 的运行时加载。
7. `ThemeControl.setDefaultTheme` 对已打开页面/系统组件的刷新范围；首帧主题时序。
8. AMOLED 功耗/烧屏/残影；120Hz 下效果帧率；4K/HDR 播放态 GPU。
9. GPU 时间测量工具/命令（Profiler/SmartPerf 指标口径）；无真机无法校准。
10. HDS 许可证/隐私/SBOM 复核；HDS 移除构建验证。
11. `systemMaterial` 在标准 Navigation/Tabs 之外的组件范围；与 `backgroundColor`/`shadow` 的冲突边界。
12. HDS 材质 `thermoCtrl` 的实际行为；温度控制与 `thermal` 等级的关系。

---

## 12. Review 记录（自检）

> 说明：两轮自检式 review + 本轮独立审核（`docs/REVIEWS.md`）仅覆盖文档级检查；文档级矛盾本轮修订，但 R-91-01..04 的真机/代码评审证据未关闭，不能据此进入实现；D/C 未验收。

### 12.1 第一轮：API 准确性

- 对照 `hms/ets/api/@hms.hds.hdsBaseComponent.d.ets`、`@hms.hds.HdsVisualComponent.d.ets`、`@hms.hds.hdsMaterial.d.ets`、`@hms.hds.HdsActionBar.d.ets`、`@hms.hds.HdsStyle.d.ets`、`@hms.hds.HdsSnackBar.d.ets`、`@kit.UIDesignKit.d.ts`、`hms/ets/api/device-define/api-version/UIDesignKit.json`、`hms/ets/api/device-define/api-white-list.json`。
- 对照 `openharmony/ets/api/@ohos.arkui.uiMaterial.d.ts`、`openharmony/ets/component/common.d.ts`、`navigation.d.ts`、`tabs.d.ts`、`@ohos.promptAction.d.ts`、`@ohos.window.d.ts`、`@ohos.arkui.theme.d.ts`、`@ohos.thermal.d.ts`、`@ohos.hidebug.d.ts`、`@ohos.accessibility.d.ts`、`@ohos.display.d.ts`、`@ohos.deviceInfo.d.ts`、`@internal/full/global.d.ts`。
- 修正 1：HdsTabs 设备元数据无 TV（phone/tablet/2in1），与 HdsNavigation 不同；已分开写。
- 修正 2：HdsTabsMiniBar 声明 @24，但设备生效 @26.0.0；门控取 26。
- 修正 3：`uiMaterial` 文件条目在 ArkUI.json 中显示 since 23，但 d.ts/设备元数据为 26.0.0；以 26 为准。
- 修正 4：HdsActionBar/HdsListItem 的 syscap 是 `HDSPattern.Standard`，不是 `HDSComponent.Core`；已分族。
- 修正 5：标准 `Navigation` 的 `systemMaterial` 是 `NavigationTitleOptions` 子项，`Tabs` 的是 `TabsFloatingStyle` 子项；不是任意组件。
- 修正 6：`BlurStyle.COMPONENT_*` 值 8–12 @11；`BACKGROUND_*` @10；`Thin/Regular/Thick` @9；已列清。
- 修正 7：`hdsMaterial` 只在 HdsNavigation 标题栏/HdsTabs 悬浮栏；不暴露 blur 半径。
- 修正 8：`HdsVisualComponent` TV 不适用、仅一个场景；`hdsEffect` 才有 TV 元数据。
- 修正 9：点光源 12 上限、固定中心；写入硬约束。
- 修正 10：uiMaterial `DEFAULT` 对 Dialog/Toast/AlphabetIndexer 默认启用；写入 P0 风险。
- 修正 11：`hdsEffect.FrameRateType` 只有 15/30/60，没有 0；初稿 `min:0` 非法，已改为 `min:15`，并明确 `ExpectedFrameRateRange` 不能填 0。
- 修正 12：`HdsTabsMiniBar` 类型声明 @24、设备 @26，和 `barFloatingStyle/miniBar` 字段 @23 分开写，避免把“字段可用”误写成“迷你栏完整可用”。

### 12.2 第二轮：完备性/安全/产品/红队抽样

- 完备性：V-09..V-13 全部 12 项模板齐全；HDS 任务要求的 HdsTabs/HdsActionBar/HdsListItem/HdsNavigation/hdsEffect/HdsVisualComponent/hdsMaterial/uiMaterial/systemMaterial/metadata/blur/阴影/渐变/AMOLED/降级/播放态/GPU/验收均覆盖。
- 安全：视觉 API 无权限；日志脱敏；HDS 许可证/移除；测试素材合成；不触碰代理/DRM/投屏安全。
- 产品：对照系统设计语言与播放器场景，明确“视频优先/可关闭/可降级”；未新增“全特效”承诺。
- 红队抽样 20 问：
  1. API20 调用 hdsMaterial 会怎样？→ 门控 + 回退，见 6.1/V-10。
  2. TV 能用 HdsTabs 吗？→ SDK 无 TV，产品禁止，见 6.2/G-25。
  3. 播放时 blur 一定关吗？→ EffectPolicy OFF，见 V-13/6.4。
  4. AMOLED 自动识别吗？→ 不，用户主题，见 V-09。
  5. HDS 不可用怎么回退？→ 标准 ArkUI，见 6.1/V-10。
  6. uiMaterial 不支持怎么办？→ 纯色/半透明，见 V-11。
  7. 12 光源超限怎么办？→ 1/组件、4/屏，见 V-10/V-12。
  8. 流光会一直跑吗？→ 最长 3s + stop，见 V-10。
  9. 主题切换闪白吗？→ 首帧前主题 + 启动图，见 V-09。
  10. 3.2x 字体 OSD 怎么办？→ 换行/滚动，见 V-12/T-04。
  11. 高对比怎么验？→ token/截图 4.5:1/3:1，见 8.2。
  12. API20 减少动效？→ 应用开关，见 V-13/T-04。
  13. GPU 超预算？→ 逐级降级，见 7.4/6.3。
  14. 热节流？→ thermal WARM/HOT，见 6.5。
  15. 多窗口失焦？→ 暂停效果，见 6.4。
  16. PiP/投屏？→ 应用内 OFF，见 6.4/09。
  17. HDS 许可证？→ 专有 SDK/移除方案，见 9。
  18. 截图隐私？→ 合成素材，见 9.3。
  19. 系统材质默认开启？→ metadata disable，见 V-11。
  20. 如何证明 D？→ 真机证据，否则未验收，见 8.3/0.4。
- 发现的 P1 文档问题：HDS 逐符号矩阵/动态 import 未在真机验证；已列入 11.3，不作为“已支持”。

### 12.3 六类门禁结果（自检）

| 门禁 | 结果 | 说明 |
|---|---|---|
| 技术准确性 | 部分通过 | 本机 SDK 26 逐项核对；HDS 逐符号/动态 import/`uiMaterial` 默认行为/点光源固定中心仍待真机或 Spike |
| 完备性 | 条件通过（本域） | V-09..V-13 全部模板字段；33 个显式协同 ID 有接口；13 个域文档交叉引用；本轮独立审核发现 §7.4 播放态抑制被 page 收窄、§6.1 门控不完整，本轮修订；D/C 未验收 |
| 动效/视觉 | 条件通过 | token/曲线/时长/层级/blur/材质/光效/触觉/减少动效/性能预算/验收方法齐全；§7.1 单项预算相加超 4ms 的问题已补互斥矩阵 |
| 安全/合规 | 条件通过 | 无权限、日志脱敏、合成素材；HDS 专有 SDK 许可证/隐私待法务/安全复核；不得写“已合规” |
| 产品 | 条件通过 | 视频优先、可关闭、可降级、不承诺“全特效”；TV 仅 hdsEffect 可评估；P0 风险未关闭前不放行实现 |
| 红队 | 条件通过 | 20 问均可落到 API/降级/验收；本轮新增 settings/detail/overlay × mini/PiP/cast 用例 |

### 12.4 本稿 review 发现（按严重度）

| # | 发现 | 级别 | 处置 |
|---:|---|---|---|
| 1 | 初稿曾把 HdsTabs 写成 TV 可用 | P1 | 已改为 SDK 无 TV + 产品禁止 |
| 2 | 初稿未区分 `HDSComponent.Core` 与 `HDSPattern.Standard` | P1 | 已分族门控 |
| 3 | 初稿把 `uiMaterial` 文件条目 since 23 当成 API 23 | P1 | 已按 d.ts/设备元数据改为 26 |
| 4 | 初稿未注意 `HdsTabsMiniBar` 接口/多数字段 23、类型 24、设备 26 | P1 | 门控 26（文档级；D/C 未验收） |
| 5 | 初稿把 `systemMaterial` 当成任意组件通用 | P1 | 已限定标题栏/悬浮栏/Dialog 等 |
| 6 | 初稿未写点光源 12 上限/固定中心 | P1 | 已写硬约束/待验证 |
| 7 | 初稿未写 API26 `DEFAULT` 自动材质风险 | P0 | 已写 metadata disable + R-91-03 |
| 8 | 初稿未写播放态 suppression 的单一入口 | P0 | 已写 EffectPolicy + R-91-02 |
| 9 | 初稿未写 HDS/材质高版本静态 import 风险 | P0 | 已写独立模块/lazy import + R-91-01 |
| 10 | 初稿未区分 `hdsMaterial` 与 `uiMaterial` 两条路径 | P1 | 已写 API23/API26 并行矩阵 |
| 11 | 初稿未写 AMOLED 无自动检测 | P2 | 已写用户选项 |
| 12 | 初稿未写 TV 仅 hdsEffect 的产品口径 | P1 | 已写 6.2/6.8 |

### 12.5 Review 结论

- **独立审核结论：条件通过（文档级）。** 本轮文档修订处理了 §7.4 的播放态抑制绕过（P0）、§6.1 门控不完整（P1）、`systemMaterial` 放过 `DEFAULT`（P1）、GPU 单项预算可相加超限（P1）；仍保留的 P0 是证据缺口（R-91-01..04），真机/代码评审未验收，不是文档修订可关闭项。
- **进入实现前必须关闭：** R-91-01（HDS 逐符号/静态 import）、R-91-02（播放态 suppression 的代码评审与节点树证据）、R-91-03（uiMaterial metadata 默认行为）、R-91-04（真机证据）。其余 P1/P2 可在对应里程碑前关闭。
- **复核记录：** 见 `docs/REVIEWS.md` 的 RV-2026-11-10-091；P0 关闭前本文档不作为实现放行。

### 12.6 变更记录

| 版本 | 日期 | 变更 |
|---|---|---|
| v0.1 | 2026-11-10 | 初稿：V-09..V-13、HDS/hdsEffect/HdsVisualComponent/hdsMaterial/uiMaterial、门控/降级/预算/验收/自检 |
| v0.2 | 2026-11-10 | 独立审核修订：§7.4 无条件播放态抑制；§6.1 完整门控谓词；systemMaterial ENABLE；GPU 互斥矩阵；settings/detail/overlay 用例；spring 0.86/无 duration；状态改为条件通过 |

---

## 13. 参考与证据

### 13.1 本机 SDK（第一优先级）

- `E:\Program Files\Huawei\DevEco Studio\sdk\default\hms\ets\api\@hms.hds.hdsBaseComponent.d.ets`：`hdsEffect`、HdsNavigation、HdsTabs、HdsActionBar 相关类型。
- `...\hms\ets\api\@hms.hds.HdsVisualComponent.d.ets`：HdsVisualComponent/HdsSceneController/HdsSceneType。
- `...\hms\ets\api\@hms.hds.hdsMaterial.d.ets`：MaterialType/MaterialLevel/getSystemMaterialTypes。
- `...\hms\ets\api\@hms.hds.HdsActionBar.d.ets`、`@hms.hds.HdsStyle.d.ets`、`@hms.hds.HdsSnackBar.d.ets`、`@hms.hds.HdsSideBar.d.ets`、`@hms.hds.HdsSideMenu.d.ets`。
- `...\hms\ets\kits\@kit.UIDesignKit.d.ts`：导出符号。
- `...\hms\ets\api\device-define\api-version\UIDesignKit.json`、`api-white-list.json`：@since/设备/差异。
- `...\openharmony\ets\api\@ohos.arkui.uiMaterial.d.ts`：uiMaterial/ImmersiveMaterial/MaterialState/MaterialLevel。
- `...\openharmony\ets\component\common.d.ts`：`systemMaterial`、`BlurStyle`、`BackgroundEffectOptions`、`visualEffect`、`shadow`、渐变。
- `...\openharmony\ets\component\navigation.d.ts`：`NavigationTitleOptions.systemMaterial` @26。
- `...\openharmony\ets\component\tabs.d.ts`：`TabsFloatingStyle.systemMaterial` @26。
- `...\openharmony\ets\api\@ohos.promptAction.d.ts`：Dialog/Toast `systemMaterial` @26。
- `...\openharmony\ets\api\@ohos.window.d.ts`：`setWindowSystemBarProperties`、`SystemBarProperties`。
- `...\openharmony\ets\api\@ohos.arkui.theme.d.ts`：`ThemeControl`/`CustomTheme`/`darkColors`。
- `...\openharmony\ets\api\@ohos.thermal.d.ts`：`ThermalLevel`/`getLevel`。
- `...\openharmony\ets\api\@ohos.hidebug.d.ts`：`getPss`/`getGraphicsMemorySync`/`getGraphicsMemorySummary`。
- `...\openharmony\ets\api\@ohos.accessibility.d.ts`：`isAnimationReduceEnabledSync` @23。
- `...\openharmony\ets\api\@ohos.display.d.ts`：`supportedRefreshRates` @20。
- `...\openharmony\ets\api\@ohos.deviceInfo.d.ts`：`sdkApiVersion`/`deviceType`。
- `...\openharmony\ets\api\@internal\full\global.d.ts`：`canIUse`。

### 13.2 官方文档/检索（部分页面在本环境不可直接抓取，已标注）

- 点光源效果（官方指南，6.0.0(20)，单组件最多 12 光源）：https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/ui-design-visual-effect-point-light
- 双边流光（官方指南）：https://developer.huawei.com/consumer/en/doc/harmonyos-guides/ui-design-visual-effect-double-edge-streamer/
- 自带背景的双边流光（官方指南）：https://developer.huawei.com/consumer/cn/doc/doccenter-capabilities/ui-design-visual-effect-background-streamer-with-mask
- HdsVisualComponent（官方 API 参考）：https://developer.huawei.com/consumer/cn/doc/harmonyos-references/ui-design-hds-visual-component
- hdsEffect（官方 API 参考）：https://developer.huawei.com/consumer/en/doc/harmonyOS-references/ui-design-hdseffect
- 开启沉浸光感（官方指南，metadata `ohos.arkui.UIMaterial.state`）：https://device.harmonyos.com/cn/docs/apiref/harmonyos-guides/arkts-immersive-light-sense-enable
- 沉浸光感简介（官方指南）：https://device.harmonyos.com/cn/docs/apiref/harmonyos-guides/arkts-immersive-light-sense-overview
- `@ohos.arkui.uiMaterial`（官方 API 参考）：https://developer.huawei.com/consumer/cn/doc/doccenter-references/api/arkts-apis-uimaterial?docScope=all
- 请求动画帧率（官方指南，ExpectedFrameRateRange）：https://developer.huawei.com/consumer/en/doc/harmonyos-guides-V13/displaysync-animation-V13

### 13.3 社区来源（仅补充，不作为唯一结论）

- 华为开发者博客“鸿蒙延迟加载总结”（lazy import API12+）：https://developer.huawei.com/consumer/cn/blog/topic/03203104638735361
- 华为开发者博客“HarmonyOS 动态导入延迟加载：@kit 与 @ohos 的区分与陷阱”：https://developer.huawei.com/consumer/cn/blog/topic/03227186799168387
- CSDN“HarmonyOS 6.1 全栈实战录 - 沉浸式视效探索”：https://blog.csdn.net/sjw890821sjw/article/details/160481638
- CSDN“鸿蒙 hdsEffect 模块全解析”：https://blog.csdn.net/weixin_38514703/article/details/159713269
- 稀土掘金“仿 AI 唤起屏幕边缘流光特效”：https://juejin.cn/post/7545320732952887296

### 13.4 项目内文档

- `docs/research/README.md`：模板/门禁/口径。
- `docs/research/00-feature-inventory.md`：V-09..V-13、协同 ID、P0 风险。
- `docs/research/01-playback-engine.md`：K-04/K-05/K-09/K-35、播放状态机。
- `docs/research/02-formats-codecs.md`：HDR/DRM/格式能力。
- `docs/research/03-video-render-sync.md`：K-30..K-35、X-05、GPU 边界。
- `docs/research/04-audio.md`：A-05/A-06、audio-only。
- `docs/research/05-subtitles.md`：S-06/S-08、字幕样式。
- `docs/research/06-player-ui-gestures.md`：G-01/G-02/G-19、4.4 token、4.5 预算。
- `docs/research/07-media-library-files.md`：L-16 海报墙、L-05 信息面板。
- `docs/research/08-network-sources.md`：N-01..N-18、连接/错误态。
- `docs/research/09-cast-background-pip.md`：C-09/C-10/C-11、PiP/投屏/后台。
- `docs/research/10-app-shell-adaptive.md`：G-21/G-22/G-24/G-25/G-26-D、HDS 门控、主题应用层。
- `docs/research/11-security-privacy.md`：X-01..X-12、许可证/隐私。
- `docs/research/12-build-native.md`：K-36..K-40、HSP/HAR/API26 构建。
- `docs/research/13-testing-accessibility-i18n.md`：T-03/T-04/T-11/T-12/T-13/T-15、E/D/C 证据。

---

## 附录 A：Token JSON 示例（研究用，不是最终资源）

```json
{
  "color": {
    "bg.base":     { "light": "#F7F8FA", "dark": "#121212", "amoled": "#000000" },
    "bg.elevated": { "light": "#FFFFFF", "dark": "#1E1E1E", "amoled": "#000000" },
    "text.primary":{ "light": "#E6000000", "dark": "#E6FFFFFF", "amoled": "#F2FFFFFF" },
    "text.secondary":{ "light": "#99000000", "dark": "#99FFFFFF", "amoled": "#B3FFFFFF" },
    "accent":      { "light": "#0A59F7", "dark": "#5B8CFF", "amoled": "#7AA2FF" },
    "scrim":       { "light": "#0000008C", "dark": "#0000008C", "amoled": "#000000B3" }
  },
  "space": { "xs": 4, "s": 8, "m": 12, "l": 16, "xl": 24, "xxl": 32 },
  "radius": { "s": 8, "m": 12, "l": 16, "xl": 20, "panel": 24, "pill": 999 },
  "elev": {
    "1": { "offsetY": 2, "radius": 8, "color": "#0000001F" },
    "2": { "offsetY": 4, "radius": 16, "color": "#00000029" },
    "3": { "offsetY": 8, "radius": 24, "color": "#00000033" },
    "4": { "offsetY": 12, "radius": 32, "color": "#0000003D" }
  },
  "blur": { "thin": 8, "regular": 16, "thick": 24, "saturation": 1.2, "brightness": 1.0 },
  "motion": {
    "fast": { "duration": 120, "curve": [0.2, 0, 0, 1] },
    "normal": { "duration": 200, "curve": [0.2, 0, 0, 1] },
    "exit": { "duration": 150, "curve": [0.4, 0, 1, 1] },
    "panel": { "duration": 300, "curve": [0.2, 0, 0, 1] },
    "spring": { "response": 0.35, "dampingFraction": 0.86, "overlapDuration": 0 },
    "theme": { "duration": 200 }
  },
  "effect": {
    "flow": { "duration": 1200, "iterations": 2, "fps": 30 },
    "press": { "duration": 120 },
    "point": { "intensity": 0.8, "height": 24, "bloom": 0.2 }
  }
}
```

## 附录 B：EffectPolicy 伪代码（研究用）

```ts
// 不是业务实现；实现时必须遵守 91 的预算与门控
type EffectLevel = 'FULL' | 'REDUCED' | 'OFF';

interface VisualCapability {
  api: number;
  deviceType: 'phone' | 'tablet' | '2in1' | 'tv' | 'wearable' | 'car';
  hdsCore: boolean;
  hdsPattern: boolean;
  hdsMaterial: boolean;
  uiMaterialSupported: boolean;
  materialLevel: 'EXQUISITE' | 'GENTLE' | 'SMOOTH';
  reduceMotion: boolean;
  thermal: number; // 0..6
  theme: 'SYSTEM' | 'LIGHT' | 'DARK' | 'AMOLED';
  userVisualPref: EffectLevel;
}

interface PlaybackSnapshot {
  videoActive: boolean;
  pausedWithSurface: boolean;
  miniVisible: boolean;
  pip: boolean;
  casting: boolean;
  backgroundVideo: boolean;
}

function computeEffectLevel(cap: VisualCapability, pb: PlaybackSnapshot, page: PageKind): EffectLevel {
  if (pb.videoActive || pb.miniVisible || pb.pip || pb.casting || pb.backgroundVideo) return 'OFF';
  if (page === 'player' || page === 'pip' || page === 'cast') return 'OFF';
  if (cap.theme === 'AMOLED') return 'OFF';
  if (cap.deviceType === 'tv') return 'OFF';
  if (cap.userVisualPref === 'OFF') return 'OFF';
  if (cap.reduceMotion) return 'REDUCED';
  if (cap.thermal >= 3) return 'OFF';       // HOT+
  if (cap.thermal === 2) return 'REDUCED';  // WARM
  if (cap.materialLevel === 'SMOOTH') return 'REDUCED';
  if (cap.userVisualPref === 'REDUCED') return 'REDUCED';
  if (!cap.hdsCore && !cap.uiMaterialSupported) return 'REDUCED';
  return 'FULL';
}
```

## 附录 C：Capability Snapshot 字段（测试证据）

```json
{
  "device": "phone",
  "api": 26,
  "build": "0.1.0-rc1",
  "deviceType": "phone",
  "hdsCore": true,
  "hdsPattern": true,
  "hdsMaterial": true,
  "hdsMaterialTypes": ["ADAPTIVE", "IMMERSIVE"],
  "uiMaterialSupported": true,
  "materialLevel": "EXQUISITE",
  "materialInfo": { "state": "disable", "type": "IMMERSIVE" },
  "reduceMotion": false,
  "thermal": 1,
  "theme": "DARK",
  "userVisualPref": "FULL",
  "effectLevel": "REDUCED",
  "fallback": ["HDS 标题栏 -> 标准 Navigation"],
  "timestamp": "2026-11-10T12:00:00+08:00"
}
```

## 附录 D：实现前检查清单

- [ ] V-13 `EffectPolicy` 是唯一效果入口；页面无直接 blur/材质/光效调用。
- [ ] API20 代码路径不静态 import `uiMaterial`/`@hms.hds.*`；HDS/材质独立模块 + lazy/dynamic import。
- [ ] 播放态节点树中 blur/材质/点光源/流光/动态阴影为 0。
- [ ] AMOLED 无 blur/材质/阴影/光效；背景 `#000000`。
- [ ] 四主题 × 三语 × 1x/2x/3.2x 截图通过；对比度 4.5:1/3:1。
- [ ] `module.json5` 显式 `ohos.arkui.UIMaterial.state=disable`（非材质版）。
- [ ] HDS/材质能力快照 + 回退截图 + 无崩溃日志。
- [ ] 效果 GPU/掉帧/内存/功耗证据；D 未验收项已标“未验收”。
- [ ] HDS 许可证/隐私/SBOM/移除方案已复核。
- [ ] T-07 claims matrix 无“全特效/电影级/零卡顿”。
