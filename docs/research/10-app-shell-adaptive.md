# 10 应用外壳、导航、自适应、状态与存储

> 版本: v1.1（独立审核修订；六类 review 已执行；证据门禁 OPEN）
> 更新: 2026-11-10
> 所属: HyPlayer Phase R 研究文档
> 覆盖功能 ID: G-21 ~ G-27、C-17 ~ C-18（9 个主责 ID）；另含 7 个跨域协同附录（启动、设置页、模块化/feature flag、数据模型、主题应用层、分享、语言/i18n）
> 适用基线: HarmonyOS 6.0+（compatibleSdkVersion 20，targetSdkVersion 26），phone / tablet / 2in1；TV 仅 M3
> 证据来源: 本机 SDK `E:\Program Files\Huawei\DevEco Studio\sdk\default\openharmony`（API 26.0.0.105）与 `hms`（API 26）d.ts 原文；本文所有 `@since` 均指 SDK 注释中的 API 版本，不指产品版本
> 在线文档限制: 本次运行无可用外网抓取通道；官方在线文档未逐页抓取，结论以本机 SDK 注释和 `docroot://` 引用为准，未能确认处标“待验证”
> 验收口径: E=模拟器可验收，D=需真机，C=能力依赖；无真机，所有 D/C 项一律“未验收”
> 同口径的启动、滚动、多窗口和恢复指标见 [92 §3.3](92-performance.md#33-全场景预算总表目标--护栏--失败)，应用外壳的专项预算见 [92 §6.10](92-performance.md#610-应用外壳多窗口-g-21g-27c-17c-1810-app-shell-adaptivemd)。布局、折叠和 resize 重排动效为 0ms（90 §1.2）。协同附录 A1..A7 不占用功能 ID。

## 0. 结论摘要

1. **外壳基线用标准 ArkUI，不把 HDS 作为唯一路径。** 根容器为单 UIAbility + `AppShellRoot`；导航使用标准 `Navigation`/`NavPathStack`，顶部/侧边分栏使用标准 `Tabs`；`HdsNavigation`（@since 18）、`HdsTabs`（@since 20）、`HdsTabs` 悬浮/迷你栏（@since 23）只做增强，逐设备 `canIUse` 门控，必须保留标准实现回退。TV 按产品约束不使用 HDS。
2. **迷你/全屏共用同一个根级 `XComponent` Surface 宿主。** 根 `Stack` 常驻一个 `XComponent(SURFACE)`，`XComponentController.getXComponentSurfaceId()` 只创建一次；`AVPlayer.surfaceId` 在 initialized 首次设置、在 prepared/playing/paused/completed/stopped 可更新；mini ↔ full 只改布局和 `setXComponentSurfaceRect`，不重建 `XComponent`、不重启引擎。SurfaceLease 的权威定义仍在 K-04，本文只定义宿主布局、状态和失败恢复。
3. **新外壳统一使用状态管理 V2。** `@ComponentV2`/`@Local`/`@Param`/`@Once`/`@Event`/`@Provider`/`@Consumer`/`@Monitor`/`@Computed`（均 @since 12）、`@ObservedV2`/`@Trace`（@since 12）、`AppStorageV2`（@since 12）、`PersistenceV2`（@since 12，`globalConnect` @since 18）。V1 仅作为隔离页/历史组件存在，禁止在同一 struct 混用 V1/V2 装饰器；跨版本边界用不可变数据和回调适配。
4. **数据分层明确。** 媒体库/进度/播放列表/来源元数据放 RDB（`@ohos.data.relationalStore`，securityLevel S2；凭据不放 RDB）；标量设置放 preferences；密码/Token 放 Asset Store（`@ohos.security.asset`）；大对象/缓存放文件沙箱。`STORE_PERSISTENT_DATA` 只在用户显式“记住密码”时使用。
5. **自适应以官方 WidthBreakpoint 为准。** XS < 320vp、SM 320–600vp、MD 600–840vp、LG 840–1440vp、XL ≥ 1440vp（`WidthBreakpoint` @since 13）；优先用 `UIContext.getWindowWidthBreakpoint()`（@since 13）和 `@Env(SystemProperties.BREAK_POINT)`（@since 22）；API20 回退 `GridRow` 断点（默认 320/600/840vp）与 `mediaquery`。折叠用 `display` 折叠状态（@since 10）、`FoldSplitContainer`（@since 12）；大屏分栏用 `MultiNavigation`（@since 14）或 `Navigation` Split 模式。
6. **P0 风险集中在四个未验证面。** HDS 运行时可用性/API20 降级、根级 Surface 在 mini/full/折叠/多窗口下的黑帧与 SurfaceLoss、RDB 迁移/多实例并发、Open With/深链的权限与路径安全。全部需要 M1.5 真机或专项 Spike 关闭。

---

## 1. 本域架构决策

### 1.1 外壳分层

```
EntryAbility（单实例，M1）
└─ AppShellRoot（@ComponentV2，窗口级 Stack）
   ├─ SurfaceHost（根级 XComponent SURFACE，G-24）
   ├─ Navigation（rootStack，全局路由：Home / Player / Settings / Diagnostics / OpenUrl）
   │  └─ HomePage（NavDestination）
   │     └─ Tabs（compact: bottom；expanded: side rail）
   │        ├─ LibraryTab → 嵌套 Navigation（libraryStack）
   │        ├─ FilesTab   → 嵌套 Navigation（filesStack）
   │        ├─ RecentTab  → 嵌套 Navigation（recentStack）
   │        └─ SettingsTab→ 嵌套 Navigation（settingsStack）
   ├─ MiniPlayerOverlay（仅在 mini 态可见，叠在 Tabs 之上）
   └─ GlobalOverlay（确认框、错误 Sheet、诊断面板）
```

- 单 UIAbility 的理由：AVSession/音频焦点/PiP/连续任务均以 Ability 为粒度；M1 不做多实例，避免 Surface/会话冲突。C-18 再评估 `multiton`。
- 嵌套 `Navigation` 的理由：每个 Tab 保留独立返回栈；切换 Tab 不丢栈；根栈只承载跨 Tab 的 Player/Settings/DeepLink。`NavPathStack` 是每个栈的唯一 owner，禁止在 `aboutToAppear` 里做 push（SDK 明确不建议）。
- 所有页面路由名常量化，禁止字符串散落；`route_map.json` 使用系统路由表，`Navigation` 同时保留 `navDestination` builder 作为 HDS/动态构建路径。

### 1.2 导航与返回策略

| 场景 | 行为 | 实现 |
|---|---|---|
| 普通页面 push | 入栈、转场 | `NavPathStack.pushPath`/`pushDestination`（@since 10/11） |
| 同名页面去重 | 移到栈顶或弹到单例 | `LaunchMode.MOVE_TO_TOP_SINGLETON`/`POP_TO_SINGLETON`（@since 12） |
| 大屏分栏 | 列表/详情并排 | `Navigation.mode(NavigationMode.Split)` + `navBarWidthRange` + `minContentWidth`；或 `MultiNavigation` |
| 返回键 | 先弹当前栈；mini 态关闭 mini；Home 态退后台/最小化 | `UIAbility.onBackPressed`/`NavDestination.onBackPressed`；`moveAbilityToBackground`（@since 12，phone/tablet/TV）/`Window.minimize`（@since 11，2in1） |
| 深链/Open With | 冷启动入 pendingIntent，热启动通知 Shell | `UIAbility.onCreate`/`onNewWant` → `AppStorageV2` 队列；见 G-27 |
| 进程恢复 | 恢复栈与播放位置 | `Navigation.recoverable(true)`（@since 14）+ `NavDestination.recoverable(true)`（@since 14）+ `UIAbility.onSaveState`（@since 9）+ `appRecovery`（@since 9） |

- `pushDestination` 会返回 Promise 并抛 `401`/`100001`/`100005`/`100006`（builder 未注册、NavDestination 未找到）；所有异步 push 必须 catch，失败提示而不是静默。
- `NavPathStack.setInterception`（@since 12）用于统一登录/隐私锁/未保存确认；`getPathStack`（@since 19）用于诊断与恢复序列化。
- 返回键在播放器全屏页只“收起到 mini”，不直接退出播放；再次返回才关闭 mini。关闭 mini 不释放播放会话，只有用户明确“停止”才释放。

### 1.3 状态管理 V2 边界

| 数据 | 存放 | 理由 |
|---|---|---|
| 当前 Tab、各栈引用、mini/full 状态、OSD 可见性 | `@Local` + `@ObservedV2/@Trace` 的 `PlayerUiState` | 纯 UI，进程内，刷新即重建 |
| 跨页只读配置/回调 | `@Param`/`@Event`，必要时 `@Provider/@Consumer` | 单向数据流，避免双向绑定 |
| 应用级非持久会话（pendingIntent、当前来源、临时错误） | `AppStorageV2.connect`（@since 12） | 跨组件共享，不落盘 |
| 需要跨重启的 UI 偏好（上次 Tab、布局模式、主题模式） | `PersistenceV2.globalConnect`（@since 18） | 只存小对象；不存凭据/大库 |
| 业务真相（媒体库、进度、播放列表、来源） | RDB | 可查询、可迁移、可备份 |
| 标量设置 | preferences | 轻量、同步读缓存、变更通知 |
| 密码/Token | Asset Store | 系统加密、锁屏访问控制 |

- V2 规则：`@Param` 默认只读；需要本地修改时用 `@Once` 拷贝到 `@Local`；`@Event` 只传回调；`@Monitor` 只做副作用，不写递归修改；`@Computed` 只做纯函数派生。
- V1/V2 互操作：V2 组件可嵌 V1 组件，V1 组件可嵌 V2 组件；但**同一 struct 不能同时使用** `@Component` 与 `@ComponentV2`，也不能在 V2 中使用 `@State/@Link/@Prop/@Provide/@Consume/@Watch`，反之亦然。V1 的 `@ObjectLink` 不应直接观察 `@ObservedV2` 对象；跨边界用普通数据 + `@Event`，或适配为 V1 `@Observed` 对象。完整观察矩阵标“待验证”，实现时建立 `interop/README` 与编译期检查。
- `PersistenceV2` 只自动同步 `@Trace` 字段；非 `@Trace` 修改需显式 `PersistenceV2.save(Type)`；不要把它当数据库，避免大数组和频繁写。

### 1.4 数据层分层与事务边界

```
RDB hyplayer.db (S2)
  media_item / playback_progress / playlist / playlist_item / source / subtitle_pref
  （核心 schema 唯一源：docs/DECISIONS.md ADR-011 canonical：media_item.id/file_id/source_uri、playback_progress.media_id、subtitle_pref.source_key；本文件不另写字段集）
preferences settings (XML, flush)
  appearance.* / playback.* / subtitle.* / privacy.* / debug.*
Asset Store
  source credential (alias = source:<id>), CAST token? (短期 token 不落盘)
sandbox files
  imported media copies / thumbnails / backups / diagnostics
```

- 所有写操作走 repository，不允许 UI 直接拼 SQL；批量导入/扫描用事务；查询分页；UI 线程不做同步 DB。
- RDB 打开延迟到首帧后（AppStartup 任务或懒加载）；只有“恢复上次播放”需要的少量数据允许在首帧前读 preferences 缓存。
- 任何 schema 变更必须先 `backup` 再迁移；迁移失败保留旧库并提示，不自动删库。

### 1.5 模块化与 feature flag

- 模块：`entry`（Shell/路由/注入）、`core_ui`（token/通用组件）、`core_data`（RDB/preferences/asset）、`feature_player`、`feature_library`、`feature_sources`、`feature_settings`、`native_bridge`（Engine B/C JNI）。
- HAR 用于纯 ArkTS 复用；HSP 用于跨 HAP 共享和 Native `.so` 承载；`module.json5` 的 `dependencies` 管 HSP，`preloads` 只预加载首屏必需模块（`preloads[].moduleName`）。HSP 预加载与 AppStartup 的 `appPreloadHintStartupTasks` 只在确有收益时开启；收益未测前默认关闭。
- Feature flag 三层：编译期 `BuildProfile` 常量（可被 tree-shake）+ 运行时 `resources/rawfile/feature_flags.json`（版本化默认值）+ 调试覆盖（preferences `debug.flag.*`）。求值顺序：编译期关闭 → 设备/API/syscap 不满足 → 用户关闭 → 默认值；任一不满足即关闭（fail closed）。
- 高风险能力（HDS、Engine B/C、投屏、SMB、libass）默认关闭；HDS/Native 模块不得在 Shell 顶层静态 import，避免低端设备启动即加载。

### 1.6 自适应断点与形态矩阵

| 形态 | 宽度 | 导航 | 媒体库 | 播放器 |
|---|---|---|---|---|
| Compact | < 600vp | 底部 Tabs（56vp + 安全区） | 1–2 列 | 全屏/竖屏，手势优先 |
| Medium | 600–840vp | 底部 Tabs 或 80vp 侧轨 | 2–3 列 | 全屏，可侧栏信息 |
| Expanded | 840–1440vp | 96vp 侧轨 + 内容区 | 3–5 列 | 全屏 + 右侧信息面板 |
| Extra Large | ≥ 1440vp | 侧轨 + 列表/详情分栏 | 5–6 列 | 分栏，画中画式预览可选 |
| 折叠展开 | `FOLD_STATUS_EXPANDED` | 按宽度归类 | 按宽度 | 避免折痕区 |
| 折叠半折 | `FOLD_STATUS_HALF_FOLDED` | 悬停模式 | 上内容/下交互 | 上画面/下控制 |
| 2in1 | 自由窗口 | 侧轨 + 可拖拽分栏 | 自适应列 | 窗口内全屏，不强制横屏 |
| TV | 1920×1080 设计 | 无 Tabs/HDS，焦点导航 | 大卡片 | 全屏，无触摸手势 |

- 官方宽度断点以 `WidthBreakpoint` 为准（320/600/840/1440vp）；`HeightBreakpoint` 按窗口宽高比 <0.8 / 0.8–1.2 / ≥1.2 分 SM/MD/LG，用于判断横屏/半折。
- API20 上 `@Env`/`ContainerReader` 不可用，统一回退 `UIContext.getWindowWidthBreakpoint()`（@since 13）或 `GridRow.onBreakpointChange`；更老设备回退 `mediaquery.matchMediaSync` + `window.on('windowSizeChange')`。

### 1.7 Surface 宿主决策（与 K-04 的边界）

- K-04 定义 `SurfaceLease` 状态机、SurfacePool、PiP pin、cast 不本地渲染、SurfaceLoss 恢复；本文 G-24 只定义：根级 `XComponent` 的生命周期、mini/full 布局、页面占位与测量、窗口/折叠变化时的 surface rect、与播放器的绑定/解绑。
- 决策：**单根 Surface + 单 lease 常驻**；mini 与 full 是同一个 surface 的两种布局，不是两个 lease。PiP 仍按 C-10 使用当前页 XComponent 并 pin；cast 不本地渲染；预览独立 lease。
- 不允许在页面切换时销毁根 `XComponent`；页面只提供目标矩形。若系统在后台/窗口隐藏时销毁 surface，按 `onSurfaceDestroyed` → 标记 lease lost → 暂停渲染/保留音频 → 新 surface 到达后重绑 `AVPlayer.surfaceId` 恢复。

---

## 2. API 证据表（本机 SDK 26 核对）

| API/组件 | @since | 权限/设备/错误 | 用途 |
|---|---:|---|---|
| `Navigation` / `NavPathStack` | 8/9、10 | 无权限；全设备 | 根导航与栈 |
| `pushDestination` | 11 | 401、100001、100005、100006 | 异步 push 失败可见 |
| `NavigationOptions` / `LaunchMode` | 12 | 无 | 单例/去重/动画 |
| `Navigation.recoverable` | 14 | 需配合 `appRecovery` | 进程恢复 |
| `NavDestination.preferredOrientation` | 19 | 全设备；仅主窗全屏/整页条件 | 播放页方向 |
| `NavDestination.onNewParam` | 19 | 无 | 同页参数更新 |
| `Tabs` / `TabsController` | 7 | 无 | 标准 Tab |
| `TabsCacheMode` | 19 | 无 | Tab 缓存策略 |
| `Tabs.barFloatingStyle` | 26 | 无；低版本不可用 | 悬浮 Tab 栏 |
| `HdsNavigation` | 18 | `SystemCapability.UIDesign.HDSComponent.Core`；HMS 设备 | 可选增强 |
| `HdsTabs` / `HdsTabsController` | 20 | 同上；TV 产品禁用 | 可选增强 |
| `HdsTabs.barFloatingStyle` / `HdsTabsMiniBar` | 接口/多数字段 23；类型 24/设备 26 | 同上；`HdsBarLayoutMode` @24 | 悬浮/迷你栏；完整能力门控取 26 |
| `HdsBarLayoutMode` | 24 | 同上 | 迷你栏横/纵排 |
| `MultiWindowEntryInAPP` | 20 | 同上 | 应用内分屏入口 |
| `GridRow` / `GridCol` | 9 | 无 | 栅格/断点 |
| `WidthBreakpoint`/`HeightBreakpoint` | 13 | 无 | 官方断点 |
| `UIContext.getWindowWidthBreakpoint` | 13 | 无 | 宽度断点 |
| `@Env` / `SystemProperties.BREAK_POINT` | 22 | 无 | 响应式环境值 |
| `SystemProperties.WINDOW_SIZE`/`WINDOW_AVOID_AREA` | 23（atomicservice 26） | 无 | 窗口尺寸/安全区 |
| `ReadonlyEnvKey.WINDOW_SIZE`/`WINDOW_AVOID_AREA` | 26 | 无 | 类型化环境键 |
| `ContainerReader` | 26 | 无 | 组件级容器查询 |
| `display.isFoldable/getFoldStatus/on('foldStatusChange')` | 10 | 无；折叠设备 | 折叠状态 |
| `FoldStatus` 双折轴值 | 15 | 折叠设备 | 多折轴 |
| `FoldSplitContainer` | 12 | 无；折叠/大屏 | 悬停/分栏 |
| `MultiNavigation` / `MultiNavPathStack` | 14 | 无；大屏 | 多列导航 |
| `window.on('windowSizeChange')` | 7 | 无 | 窗口尺寸（px） |
| `window.getWindowAvoidArea` | 9 | 无 | 安全区 |
| `window.setWindowLimits` | 11 | 无；2in1/平板 | 窗口限制（px） |
| `window.setResizeByDragEnabled` | 14 | 无；2in1/平板 | 拖拽 resize |
| `WindowStage.setSupportedWindowModes` | 15 | `bundleManager.SupportWindowMode` | 全屏/分屏/悬浮 |
| `Window.setSupportedWindowModes` | 26 | `bundleManager.SupportWindowMode` | 单窗口模式 |
| `window.isInFreeWindowMode` | 22 | 2in1 | 自由窗口 |
| `window.getGlobalWindowMode` | 20 | 801/1300003/1300016 | 全屏模式探测 |
| `window.getAllWindowLayoutInfo` | 26 | 801/1300003/1300016 | 多窗布局 |
| `WindowStageLifecycleEventType` | 20 | 无 | SHOWN/RESUMED/PAUSED/HIDDEN |
| `ApplicationContext.getAllWindowStages` | 23 | 无 | 多窗口管理 |
| `ApplicationContext.getCurrentInstanceKey` | 14 | 16000011/16000078；2in1 | 多实例 |
| `Want` + `wantConstant` | 9/12 | 无 | Open With/深链 |
| `systemShare.ShareController.show` | 11 | `SystemCapability.Collaboration.SystemShare`；1003702001/1003702002 | 系统分享 |
| `@ohos.fileshare.persistPermission` | 11 | `ohos.permission.FILE_ACCESS_PERSIST` | URI 持久授权 |
| `relationalStore.getRdbStore` | 9 | 无；14800011/14800014/14800024 等 | 媒体库/进度 |
| `RdbStore.version` | 10 | 无 | schema 版本 |
| `RdbStore.createTransaction` | 14 | 14800024 等 | 批量事务 |
| `RdbStore.backup/restore` | 9 | 无 | 迁移前备份 |
| `preferences.getPreferences` | 9 | 无 | 设置 |
| `preferences.Options` | 10 | 无 | dataGroupId/name |
| `preferences.StorageType` | 18 | 无 | XML/GSKV |
| `preferences.on('multiProcessChange')` | 10 | 无 | 多实例同步 |
| `preferences.on('dataChange')` | 12 | 无 | 键级变更 |
| `asset.add/query/remove` | 11 | `STORE_PERSISTENT_DATA`（仅持久化）；24000002/03/05 | 凭据 |
| `asset.batchAdd/batchUpdate/batchRemove` | 26 | 同上；24000019 | 批量凭据 |
| `AssetMap`/`Tag`/`Accessibility` | 11 | 无 | 凭据属性 |
| `appStartup.StartupTask`/`startupManager.run` | 12/20 | 28800004 | 启动任务 |
| `UIAbility.onSaveState`/`appRecovery` | 9 | 无 | 状态恢复 |
| `ThemeControl.setDefaultTheme` | 12 | 无 | 主题 token |
| `ApplicationContext.setColorMode` | 11 | 16000011；需窗口已创建/页面已加载 | 深/浅色 |
| `ApplicationContext.setLanguage` | 11 | 16000011；需页面已加载 | 应用语言 |
| `i18n.System.setAppPreferredLanguage` | 11 | 无 | 首选语言 |
| `bundleManager.getBundleInfoForSelfSync` | 9 | 无 | 模块/能力探测 |
| `deviceInfo.sdkApiVersion`/`deviceType` | 6/20 | 无 | 运行时门控 |

---

## 3. 主责功能条目

### G-21 Navigation/应用外壳/状态管理 V2

- **优先级 / 里程碑**: P0 · M1-C
- **验收等级**: E（UI/状态/路由/深链可模拟器验收；启动耗时、折叠/多窗为 D，未验收）
- **用户行为**:
  - 冷启动进入 Shell，默认落在上次 Tab（首次为“媒体库”）；底部 Tabs 在 compact，侧轨在 expanded。
  - 点击媒体项进入详情，再进播放器；返回先回详情再回列表；切 Tab 不丢各 Tab 栈；重按当前 Tab 回到该栈根并滚到顶。
  - 全屏播放器返回 -> 收起到 mini；mini 返回 -> 关闭 mini（保留播放会话，可在通知/AVSession 恢复）；Home 返回 -> phone/tablet 退后台，2in1 最小化窗口。**M1-C 只验证全屏返回语义；mini 宿主为 G-24/P1/M2/M1.1，M1-C 不得按 P0 签收 mini 行为**（见 ROADMAP §3.5 与 DECISIONS ADR-008）。
  - 冷启动深链/Open With -> 直接进播放器或“外部来源确认”页；热启动 -> 不重建 Shell，只在当前栈上处理。
  - 进程被系统回收后恢复 -> 恢复 Tab、路由栈、播放 URI/位置（能力依赖，标 C）。
- **实现方案**:
  - 单 `EntryAbility`（`launchType: singleton`，M1），`onWindowStageCreate` 只做 `windowStage.loadContent('pages/Shell')`；Shell 内 `AppShellRoot` 用 `Stack` 叠 SurfaceHost、Navigation、MiniPlayerOverlay、GlobalOverlay。
  - `AppShellStore`（`@ObservedV2`，`@Trace` 字段：`activeTab`、`shellClass`、`miniState`、`pendingIntent`）用 `AppStorageV2.connect(AppShellStore, 'appShell', () => new AppShellStore())`（@since 12）注入；每个 Tab 的 `NavPathStack` 存在 `TabNavigator` 的 `@Local` 字段，禁止跨 Tab 复用同一个 stack。
  - 根 `Navigation` 的 `navDestination` builder 用 `switch(name)` 映射路由；路由名、参数类型、返回结果类型集中定义；`pushDestination` 包一层 `safePush`，捕获 `401/100001/100005/100006`。
  - 返回统一走 `BackDispatcher`：`NavDestination.onBackPressed` 先处理页面内（如未保存确认），再 `pathStack.pop()`；根页交给 `UIAbility.onBackPressed`，按设备选择 `moveAbilityToBackground`/`Window.minimize`/`terminateSelf`。
  - 状态恢复：`Navigation.recoverable(true)` + 每个 `NavDestination.recoverable(true)`；`UIAbility.onSaveState` 写入 `wantParam`（当前 URI、positionMs、activeTab、栈序列化 JSON）；`module.json5` ability `recoverable: true`，`appRecovery.enableAppRecovery`（@since 9）。恢复失败降级到 Home，不阻塞启动。
  - 状态 V2：Shell/导航/Mini 用 V2；历史 V1 页面通过 `V1Bridge` 包装，传入普通对象与 `@Event` 回调；禁止在 V2 中写 `@State`，禁止在 V1 中写 `@Local`。
- **HarmonyOS API**:
  - `Navigation`/`NavPathStack`（@since 8/10）、`pushPath`（@since 10）、`pushDestination`（@since 11，错误 401/100001/100005/100006）、`NavigationOptions`/`LaunchMode`（@since 12）、`NavPathStack.setInterception`（@since 12）、`getPathStack`（@since 19）、`Navigation.recoverable`/`NavDestination.recoverable`（@since 14）、`NavDestination.onShown/onHidden`（@since 10）、`onBackPressed`（@since 10）、`onReady`（@since 11）、`onWillShow/onWillHide`（@since 12）、`onNewParam`（@since 19）。
  - `Tabs`/`TabsController`（@since 7）、`TabsOptions`（@since 15）、`TabsCacheMode`（@since 19）、`barPosition`/`vertical`/`barMode`/`onChange`（@since 7/9/10）。
  - `@ComponentV2/@Local/@Param/@Once/@Event/@Provider/@Consumer/@Monitor/@Computed`（@since 12）、`@ObservedV2/@Trace`（@since 12）、`AppStorageV2.connect`（@since 12）、`PersistenceV2.globalConnect`（@since 18）。
  - `UIAbility.onCreate/onNewWant/onSaveState/onBackPressed`（@since 9/10）、`AbilityConstant.LaunchParam`（@since 9）、`appRecovery.enableAppRecovery`（@since 9）、`UIContext.getSharedLocalStorage/getHostContext`（@since 12）。
  - 无权限；全设备。窗口相关错误 801/1300002/1300003/1300016 仅在窗口分支出现。
- **最佳实践**:
  - 官方明确不建议在 `aboutToAppear` 中做栈操作；首屏路由放在 `onReady` 或首帧后。
  - 一个 `NavPathStack` 只绑定一个 `Navigation`；不要把同一个 stack 传给多个 Navigation。
  - 异步 push 必须 await/catch；失败要回到可交互状态，避免“按钮无反应”。
  - `NavDestination` 内不要持有页面级单例；页面销毁时释放监听/定时器/大对象。
  - V2 的 `@Param` 不要深度修改；需要编辑时 `@Once` 拷贝到 `@Local`，提交时通过 `@Event` 回传。
- **最新特性**:
  - API 18/20/23：`HdsNavigation`（@since 18）可提供 `onNavigationModeChange`（@since 18）、`dynamicHideTitleBar`（@since 20）、`splitPlaceholder`/`withTheme`（@since 23）；仅当 `canIUse('SystemCapability.UIDesign.HDSComponent.Core')` 且 feature flag 开启时使用，标准 `Navigation` 始终可用。
  - API 23/24：`HdsTabs` 悬浮栏/miniBar 接口/多数字段（@since 23）、`HdsTabsMiniBar` 类型 @24/设备 26、`HdsBarLayoutMode`（@since 24）、`MultiWindowEntryInAPP`（@since 20）；完整迷你栏门控取 26；仅增强入口，不改变路由模型。
  - API 26：`Tabs.barFloatingStyle`（@since 26）、`Tabs.nestedScroll`（@since 24）可用于底栏；低版本不调用（`deviceInfo.sdkApiVersion >= 26` 门控），否则用标准底栏。
  - API 26 的 `@Env` 可用于 Shell 响应窗口尺寸/安全区，但 Shell 首屏不能依赖它；必须保留 `UIContext` 回退。
- **动效 / 视觉 / 触觉**:
  - Navigation push/pop 默认转场 300ms；自定义转场遵循 V-06/V-01 token；低端/减少动效关闭共享元素，保留 150ms 淡入。
  - Tab 切换 250ms 淡入/位移；侧轨选中指示器 200ms；重按 Tab 滚顶 200ms。
  - mini -> full 由 G-24/V-07 定义；Shell 不重复做共享元素。
  - 触觉：Tab 切换轻震（`@ohos.vibrator` 的 `HapticFeedback.EFFECT_SOFT` 级别，@since 12；最终强度/类型由 V-01/90 统一）；成功/失败提示轻震；减少动效不关闭触觉，但提供开关。
- **失败 / 降级**:
  - `pushDestination` 失败：留在当前页，Toast/Sheet 提示，记录路由名与错误码；不自动重试。
  - 恢复失败/版本不兼容：清空恢复栈，回 Home，保留媒体库；提示“上次会话无法恢复”。
  - HDS 不可用/崩溃：feature flag 关闭，重建为标准 Navigation/Tabs；HDS 组件不进入首屏关键路径。
  - V2 观察异常：边界组件回退 V1 适配器；禁止运行时混用装饰器。
- **性能预算**:
  - 模拟器 1080p30 的 Shell 首个可交互帧按 [PB-START-01](92-performance.md#33-全场景预算总表目标--护栏--失败)。Tab 切换和 Navigation push 动画按 [92 §6.10 G-21](92-performance.md#610-应用外壳多窗口-g-21g-27c-17c-1810-app-shell-adaptivemd)。首屏 JS 堆 <30MB（D 未验收）。
  - 路由栈 < 20 层；每层参数序列化 < 8KB；`getPathStack` 诊断只在 debug 调用。
- **测试与验收**:
  - E：冷启动默认 Tab；四个 Tab 各自 push/pop；切 Tab 保栈；重复 push 单例；异步 push 失败提示；BackDispatcher 四分支；V1/V2 混合页编译与运行；减少动效；大字体下 Tab 不截断。
  - E：模拟器用 `hdc shell aa start` 带 `want.uri` 验证冷/热启动（见 G-27）。
  - D：折叠展开/半折、2in1 最小化/恢复、进程 kill 后恢复、启动耗时；全部“未验收”。
  - 通过阈值：无白屏、无重复页面、无返回死循环；路由错误必可见；恢复失败不崩溃。
- **风险 / Spike**:
  - `Navigation.recoverable` 与嵌套 Navigation 的恢复行为未验证；需 Spike：kill 进程后恢复根栈 + Tab 子栈。
  - V1/V2 互操作的深度观察矩阵未完全确认；先采用“数据+回调”边界，避免依赖隐式同步。
  - HDS 在 API20 模拟器/非 HMS 设备的加载行为未验证；必须保证标准路径可独立运行。

### G-22 手机/平板/折叠/2in1 响应式布局基础

- **优先级 / 里程碑**: P0 · M1-C/M1.5
- **验收等级**: E（模拟器可验断点/栅格/安全区/横竖屏）；折叠形态、2in1 窗口行为为 D，未验收
- **用户行为**:
  - 旋转、拖拽窗口、折叠/展开时，Shell 在“底部 Tabs / 侧轨 / 分栏”之间切换，当前页面和播放不中断。
  - 半折悬停时，播放器上屏显示画面、下屏显示控制；媒体库上屏内容、下屏筛选/操作。
  - 刘海/挖孔/手势条/键盘出现时，内容不被遮挡；播放器可进入沉浸式，但控制条避开安全区。
  - 2in1 自由窗口缩到很窄时不溢出，缩到最小尺寸时仍可操作；最大化不强制横屏。
- **实现方案**:
  - `AdaptiveScaffold`（@ComponentV2）读取 `WindowSizeClass`：优先 `@Env(SystemProperties.BREAK_POINT)`（@since 22）或 `UIContext.getWindowWidthBreakpoint()`（@since 13）；API20 回退 `GridRow.onBreakpointChange` + `mediaquery`；窗口尺寸用 `window.on('windowSizeChange')`（px）转 vp。
  - 断点映射：XS/SM -> compact；MD -> medium；LG -> expanded；XL -> extraLarge。`GridRow` 自定义 `value: ['320vp','600vp','840vp','1440vp']`，`reference: BreakpointsReference.WindowSize`，`columns` 按断点 2/4/8/12；`GridCol` 用 `span/offset/order` 的断点对象。
  - 布局只重排，不重建页面：`Tabs` 的 `barPosition: Start` + `vertical(true)` 实现侧轨；compact 用 `barPosition: End` + `vertical(false)`；切换时保留 `TabsController` 索引与各栈。
  - 折叠：`display.isFoldable()`/`getFoldStatus()`/`on('foldStatusChange')`（@since 10）；`FOLD_STATUS_HALF_FOLDED` 进入悬停模式；`getCurrentFoldCreaseRegion()` 得到折痕矩形，播放器画面/控制避开；`FoldSplitContainer`（@since 12）可直接承载 expanded/hover 两套布局。
  - 安全区：`window.getWindowAvoidArea(TYPE_SYSTEM/TYPE_CUTOUT/TYPE_NAVIGATION_INDICATOR)`（@since 9；导航条类型 @since 11）；组件用 `expandSafeArea`（@since 10）只对背景/视频层扩展，文本/按钮不扩展；API26 可用 `@Env(ReadOnlyEnvKey.WINDOW_AVOID_AREA)`。
  - 方向：`module.json5` `orientation` 设为 `auto_rotation`（不锁定）；播放页用 `NavDestination.preferredOrientation`（@since 19，要求主窗全屏、Navigation 占满页面、NavDestination 整页且 STANDARD 模式）按设置请求横屏/自动；全局 `window.setPreferredOrientation`（@since 9）仅作降级；2in1/平板不强制横屏。
  - 2in1：`module.json5` `supportWindowMode: ['fullscreen','split','floating']`、`minWindowWidth/minWindowHeight`；`window.setWindowLimits`（@since 11，单位 px）；`setResizeByDragEnabled`（@since 14）；`isInFreeWindowMode`/`freeWindowModeChange`（@since 22）；鼠标 hover 用 `onHover`，键盘用 `onKeyEvent`。
- **HarmonyOS API**:
  - `GridRow`/`GridCol`（@since 9）、`BreakPoints` 默认 `["320vp","600vp","840vp"]`、`BreakpointsReference.WindowSize`、`onBreakpointChange`。
  - `WidthBreakpoint`/`HeightBreakpoint`（@since 13）、`UIContext.getWindowWidthBreakpoint/getWindowHeightBreakpoint`（@since 13）、`@Env`（@since 22）、`SystemProperties.BREAK_POINT`（@since 22）、`SystemProperties.WINDOW_SIZE/WINDOW_AVOID_AREA`（@since 23，atomicservice 26）、`ReadonlyEnvKey.WINDOW_SIZE/WINDOW_AVOID_AREA`（@since 26）、`ContainerReader`（@since 26）。
  - `display.isFoldable/getFoldStatus/on('foldStatusChange')/getFoldDisplayMode/getCurrentFoldCreaseRegion`（@since 10）；`FoldStatus` 双折轴值（@since 15）；`FoldSplitContainer`（@since 12）。
  - `window.on('windowSizeChange')`（@since 7）、`getWindowAvoidArea`（@since 9）、`setWindowLayoutFullScreen`（@since 9）、`setPreferredOrientation`（@since 9）、`setWindowLimits`（@since 11）、`setResizeByDragEnabled`（@since 14）、`WindowStage.setSupportedWindowModes`（@since 15）、`Window.setSupportedWindowModes`（@since 26）、`isInFreeWindowMode`（@since 22）。
  - 无权限；折叠/2in1 为设备能力，`canIUse('SystemCapability.Window.SessionManager')` 可选；窗口错误 801/1300002/1300003/1300016。
- **最佳实践**:
  - 不要用设备型号判断布局；只用窗口尺寸/断点/方向/折叠状态。
  - `onBreakpointChange` 回调里不要动态改 `GridRow` 的 padding/margin（SDK 明确不推荐，可能循环）；改外层状态。
  - 窗口 resize 事件是 px，统一转 vp 再比较；不要每帧写状态，100–150ms 去抖。
  - 视频/背景扩展安全区，交互元素不扩展；折叠折痕不作为可点击区域。
  - 横竖屏切换不重建 `NavPathStack`；播放页仅更新 surface rect。
- **最新特性**:
  - API 22：`@Env(SystemProperties.BREAK_POINT)` 让断点成为响应式环境值，避免手写 mediaquery；API 26 支持 `SystemEnvKey<T>`/`ReadonlyEnvKey`/`CustomEnv` 类型化键。
  - API 23/26：`WINDOW_SIZE`、`WINDOW_AVOID_AREA` 直接提供 vp 尺寸/安全区；API 26 `ContainerReader` 支持组件级容器查询（海报卡片、侧栏），比窗口断点更细。
  - API 24：`NavigationMode.AUTO_WITH_ASPECT_RATIO` 按宽高比自动 Split，可用于大屏/半折；API20 回退 `NavigationMode.Auto`（600vp 阈值）。
  - 全部逐 API 门控：`deviceInfo.sdkApiVersion >= 22/23/26` 才调用；低版本走 `GridRow`/`mediaquery`/`window`。
- **动效 / 视觉 / 触觉**:
  - **布局变化与 90 §1.2/§7.2 对齐：断点切换、折叠/多窗 resize 的重排本身 0ms；不得对含视频 Surface 的区域做 200/250ms 布局动画。** 仅不含 Surface 的内容区允许 150ms 透明度过渡，且必须登记为 90 的场景覆盖值。
  - 侧轨展开/收起 250ms 仅限内容区；半折悬停切换 0ms 重排 + 100ms 透明度；不使用弹簧过冲，避免画面区域抖动。
  - 触觉：折叠展开/合上可轻震（设备支持时）；窗口拖拽不震；减少动效时只保留透明度变化。
- **失败 / 降级**:
  - 宽度为 0/窗口最小化：保留上一次 shellClass，不切到 XS 导致闪烁。
  - 折叠事件抖动：150ms 去抖，只处理最终状态；`FOLD_STATUS_UNKNOWN` 当作不可折叠。
  - `FoldSplitContainer` 不可用/异常：回退普通 `Row/Column` + 断点布局。
  - 安全区读取失败：使用保守 padding（顶部 24vp/底部 16vp），不把控制条压到系统手势区。
  - 方向请求失败：保持当前方向，提示“请旋转设备”，不循环请求。
- **性能预算**:
  - 断点重排帧耗时按 [92 §6.10 G-22](92-performance.md#610-应用外壳多窗口-g-21g-27c-17c-1810-app-shell-adaptivemd)，resize 事件处理耗时按 [92 §6.10 C-17](92-performance.md#610-应用外壳多窗口-g-21g-27c-17c-1810-app-shell-adaptivemd)。折叠去抖 150ms，无连续 3 帧以上掉帧。
  - 大屏媒体库为 5 列，每卡片缩略图 300×450。海报墙滚动帧率按 [PB-UI-04](92-performance.md#33-全场景预算总表目标--护栏--失败)。使用 `LazyForEach` 和复用。
  - 2in1 拖拽 resize 时播放器 surface 更新 < 100ms，音频不断。
- **测试与验收**:
  - E：模拟器 phone/tablet 分辨率切换、横竖屏、320/600/840/1440 边界值、超大字体、安全区模拟、底部 Tabs/侧轨切换、播放中旋转。
  - D：折叠展开/半折/双折轴、2in1 自由窗口/最小尺寸/最大化、HDMI/外接显示、窗口跨屏；全部未验收。
  - 通过阈值：无溢出/遮挡/截断；断点边界不闪回；旋转后播放位置/栈不变；安全区按钮可点。
- **风险 / Spike**:
  - 半折悬停模式在不同折叠形态上的可用区域/折痕坐标未验证；需真机抓 `getCurrentFoldCreaseRegion`。
  - `FoldSplitContainer` 与自定义播放器布局的组合未验证；Spike：半折上屏 Surface + 下屏控制。
  - 2in1 最小窗口与 `setWindowLimits` 单位（px）需真机核对；模拟器结果不代表。
  - `@Env` 在 API20 设备上的缺失行为未验证；必须保证回退路径不引用高版本符号。

### G-23 平板/折叠完整形态与悬停/分栏

- **优先级 / 里程碑**: P1 · M2
- **验收等级**: D（需真机；模拟器只能验布局，不代表折叠/悬停）
- **用户行为**:
  - 平板上媒体库左列表右详情；播放器可右侧信息面板；设置左分类右内容。
  - 折叠半折时，上屏播放/内容，下屏控制/筛选；折叠展开自动扩展为双栏；合上回到单栏。
  - 2in1 可拖拽分隔条调整列表/详情宽度，宽度记忆到下次。
  - 多窗口并排时，两个窗口各自保持布局和播放状态。
- **实现方案**:
  - 大屏分栏优先 `MultiNavigation`（@since 14）：`MultiNavPathStack` + `SplitPolicy.HOME_PAGE/DETAIL_PAGE/FULL_PAGE`；列表页 push `DETAIL_PAGE` 时右侧显示详情，返回只弹详情；compact 下同一 stack 退化为普通 push。
  - 或使用标准 `Navigation` Split：`mode(NavigationMode.Split)`、`navBarWidthRange([240, 360])`、`minContentWidth(360)`、`enableDragBar(true)`（@since 14）、`enableModeChangeAnimation`；`onNavigationModeChange` 同步 shellClass。
  - 半折：`FoldSplitContainer` 的 `expandedLayoutOptions`/`hoverModeLayoutOptions`；`showExtraRegion` 控制下屏区域；`PresetSplitRatio` 选择 1:1/3:2 等；折痕区用 `getCurrentFoldCreaseRegion` 校验。
  - 侧栏筛选/目录用 `SideBarContainer`（@since 9）：`showSideBar`、`sideBarWidth`、`minSideBarWidth`、`maxSideBarWidth`、`autoHide`、`onChange`；宽度持久化到 preferences。
  - 分栏宽度记忆：`LayoutStore`（PersistenceV2）保存 `librarySplitRatio`；拖动结束写一次，不逐帧写。
  - 多窗口并排：监听 `window.on('windowSizeChange')` 与 `windowStageLifecycleEvent`；每个窗口独立 Shell/路由栈；播放会话按 C-17/C-18 协调。
- **HarmonyOS API**:
  - `MultiNavigation`/`MultiNavPathStack`（@since 14）、`SplitPolicy`（@since 14）、`onNavigationModeChange`/`onHomeShowOnTop`。
  - `Navigation.mode`/`navBarWidthRange`/`minContentWidth`/`enableDragBar`（@since 14）/`onNavigationModeChange`。
  - `FoldSplitContainer`（@since 12）、`ExpandedRegionLayoutOptions`/`HoverModeRegionLayoutOptions`/`PresetSplitRatio`。
  - `SideBarContainer`（@since 9）、`display.getCurrentFoldCreaseRegion`（@since 10）。
  - 无权限；`SystemCapability.Window.SessionManager` 能力依赖；折叠/2in1 设备限制。
- **最佳实践**:
  - 分栏不是在每个页面手写 `Row`；用 `MultiNavigation`/`Navigation` 的栈语义，保证返回行为一致。
  - 半折悬停优先 `FoldSplitContainer`，不要自己算折痕坐标；只有自定义播放器布局才读折痕矩形。
  - 分栏宽度用比例而非固定 px；最小内容宽度 360vp，避免详情被压扁。
  - 拖动分隔条时禁用重布局动画；结束后再动画吸附。
  - 多窗口下不要共享可变 UI 单例；每个窗口一个 `AppShellStore`，RDB 共享。
- **最新特性**:
  - API 14 `MultiNavigation` 是官方大屏多列导航组件；API 20/23 的 HDS `HdsTabs`/`HdsNavigation` 可作为视觉增强，但不替代栈语义。
  - API 24 `NavigationMode.AUTO_WITH_ASPECT_RATIO` 可按宽高比自动分栏，适合半折/平板横屏；API20 回退 `Auto`。
  - API 26 `window.getAllWindowLayoutInfo` 可枚举窗口布局，用于多窗口调试/诊断；仅 2in1/平板，门控。
- **动效 / 视觉 / 触觉**:
  - 分栏展开/收起 300ms；拖动分隔条跟手，无动画；松手吸附 200ms。
  - 半折进入/退出悬停 250ms；上屏内容不缩放，只重排。
  - 触觉：分隔条吸附轻震；折叠状态切换轻震；减少动效关闭位移动画。
- **失败 / 降级**:
  - `MultiNavigation` 异常/深层嵌套：回退标准 `Navigation` Split 或单栏；记录路由深度。
  - 分栏宽度 < 最小内容宽度：自动收起到单栏，不出现横向滚动。
  - `FoldSplitContainer` 不支持：回退 `Row/Column` + 断点；半折按普通竖屏处理。
  - 多窗口尺寸过小：切 compact；播放器自动 full（不 mini 化，避免 surface 频繁变尺寸）。
- **性能预算**:
  - 分栏布局重排按 [92 §6.10 G-23](92-performance.md#610-应用外壳多窗口-g-21g-27c-17c-1810-app-shell-adaptivemd)。分隔条拖动 60fps，`MultiNavigation` push <300ms，双栏首屏 <800ms。
  - 双栏同时加载列表+详情时，缩略图并发 ≤ 4，内存增量 < 80MB（D 未验收）。
- **测试与验收**:
  - D：平板横竖屏、折叠展开/半折/合上、双折轴、分栏拖动/吸附/记忆、半折播放器、2in1 多窗口并排。
  - E：模拟器可验单栏/双栏布局和返回语义；不代表折叠/悬停。
  - 通过阈值：返回不跳错层级；分栏宽度记忆；半折控制区可点；无内容被折痕遮挡。
- **风险 / Spike**:
  - `MultiNavigation` 与嵌套 Navigation/自定义转场的兼容性未验证；先做单页 Spike。
  - 半折下 Surface 跨折痕/上屏区域裁剪未验证；需真机确认 surface rect 与屏幕坐标。
  - 2in1 分隔条拖动与窗口 resize 同时发生时的抖动未验证。

### G-24 迷你播放器/全屏持久 Surface 宿主

- **优先级 / 里程碑**: P1 · M2（M1 先做全屏 + 播放状态，mini 可后置）
- **验收等级**: E（mini/full 布局、返回、播放不中断可模拟器验收；Surface 动画/折叠/多窗为 D，未验收）
- **用户行为**:
  - 播放器全屏时占满窗口；返回收起到 mini，视频继续播放/暂停状态不变；点击 mini 再回全屏，不黑屏、不重播、不重置进度。
  - mini 浮在 Tab 栏之上，避开底部安全区；可关闭、暂停/播放、展开；关闭后通知/AVSession 仍可恢复（按 A-13/C-01 策略）。
  - 旋转/折叠/拖拽窗口时画面跟随目标区域，音频连续；短暂黑帧不超过 1 帧。
  - PiP 入口使用当前页 XComponent 并 pin lease（C-10），不使用 mini 宿主。
- **实现方案**:
  - 根 `Stack` 内常驻 `XComponent({ type: XComponentType.SURFACE, controller: this.surfaceController })`；`onLoad` 后 `surfaceId = controller.getXComponentSurfaceId()`；`AVPlayer.surfaceId = surfaceId` 仅在 initialized 首次设置，后续在 prepared/playing/paused/completed/stopped 更新。
  - `SurfaceHost` 由 G-24 管布局，K-04 管 lease；`SurfaceLease` 记录 `mode: hidden|mini|full|pip|cast|preview`、`surfaceId`、`generation`、`pinned`。mini/full 切换只改 `mode` 与目标矩形，不换 lease、不换 surface。
  - 目标矩形：页面通过 `onAreaChange`/占位组件上报 full 区域；mini 用固定尺寸（如 160×90vp + 边距）计算；根 `XComponent` 铺满窗口，`setXComponentSurfaceRect({ offsetX, offsetY, width, height })`（px，@since 12）把视频绘制到目标矩形；目标外区域是否透明/能否被上层 UI 覆盖，必须真机确认（待验证），文档不假设必然透明。
  - 动画：优先对 `SurfaceHost` 的占位容器做 `animateTo({ curve: MotionTokens.spring })`（`springMotion(0.35, 0.86, 0)`；spring 不写 duration，320/280ms 仅为监控目标），在 `onFinish`/geometryTransition 完成回调或每 2–3 帧批量更新 surface rect，避免每帧重建 buffer；若实测黑帧，降级为“快照交叉淡入 + 结束切换”（`componentSnapshot` @since 10）。动画期间保持音频时钟，不暂停。
  - 全屏：`window.setWindowLayoutFullScreen(true)` + `setWindowSystemBarEnable([])`，播放页 `NavDestination` 使用 `expandSafeArea([SYSTEM],[TOP,BOTTOM])`；退出时恢复系统栏。2in1 不做全屏系统栏，只最大化内容区。
  - 失败恢复：`onSurfaceDestroyed` -> `lease.markLost()`，暂停视频渲染（音频按策略继续），`AVPlayer.surfaceId` 不指向失效 id；新 `onSurfaceCreated` -> 新 surfaceId 绑定、清残帧、恢复播放/暂停状态；连续失败 2 次 -> 释放播放器并提示重试。
- **HarmonyOS API**:
  - `XComponent`/`XComponentController`（@since 8/9）、`getXComponentSurfaceId`（@since 9）、`setXComponentSurfaceRect/getXComponentSurfaceRect`（@since 12）、`setXComponentSurfaceRotation`（@since 12）、`onSurfaceCreated/Changed/Destroyed`（@since 12）、`XComponentOptions`（@since 12）。
  - `SurfaceRect`（@since 12，单位 px，offset 相对 XComponent 左上角）；`AVPlayer.surfaceId`（@since 9；initialized 首次设置，prepared/playing/paused/completed/stopped 可更新）；`AVPlayer.on('videoSizeChange')`（@since 9/11）。
  - `window.setWindowLayoutFullScreen`（@since 9）、`setWindowSystemBarEnable`（@since 9）、`setPreferredOrientation`（@since 9）；`expandSafeArea`（@since 10）。
  - 无权限；全设备，但 PiP/折叠/多窗受设备能力限制；Surface 相关错误按 K-04 统一映射（AVPlayer 5400101/5400102/5400105 等，待 K-01 核定）。
- **最佳实践**:
  - SurfaceHost 放在根 `Stack` 底层，播放页/mini 容器对应区域透明；若必须置顶，必须 `hitTestBehavior(HitTestMode.None)` 并把手势层放在独立 overlay，避免 Surface 吃掉点击/滑动。M1 采用“底层 + 透明占位”，实现简单且不拦截触摸。
  - 不要在页面 `aboutToDisappear` 释放根 Surface；页面只清占位和监听。
  - `setXComponentSurfaceRect` 单位是 px，必须用 `vp2px` 转换；offset 相对 XComponent，不是窗口。
  - Surface 尺寸变化时先更新 rect，再让播放器渲染；不要同时改 `surfaceId` 和 rect。
  - 全屏/退出全屏不要重建页面；用状态驱动系统栏和布局。
  - mini 尺寸不要小于视频解码最小可显示区域；极小窗口用暂停+封面，不渲染视频（省电）。
  - 播放态禁用 blur/材质/阴影叠层（V-13）；控制条用纯色/半透明，避免 GPU 争用。
- **最新特性**:
  - API 12+ 的 `XComponentOptions`/`onSurfaceChanged` 提供 Surface 生命周期回调，是根宿主方案的基础；API20+ 跨平台支持更好。
  - API 26 `Tabs.barFloatingStyle`、`@Env(WINDOW_AVOID_AREA)` 可让 mini 自动避开底栏/手势区；低版本用固定 16vp 安全边距 + `getWindowAvoidArea`。
  - API 23+ `HdsTabs` 悬浮栏/miniBar **接口/多数字段** @23；`HdsTabsMiniBar` 类型 @24、设备生效 @26，完整迷你栏门控取 26；`HdsBarLayoutMode` @24。它可作为底部栏视觉，但 mini 播放器仍由根 Surface 承载，二者不混用 Surface。
  - 折叠/多窗：surface rect 需按窗口坐标更新；API 20 `display.convertGlobalToRelativeCoordinate` 可用于跨屏坐标转换（待验证）。
- **动效 / 视觉 / 触觉**:
  - mini -> full 使用 `motion.hero`（`springMotion(0.35, 0.86, 0)`，不写 duration；320ms 仅监控目标）；透明度/圆角同步；避免缩放 Surface 纹理造成模糊。
  - full -> mini 使用 `motion.heroExit`（同一 spring 参数；280ms 仅监控目标）；中止时反向动画从当前进度继续；不闪黑。
  - mini 显示标题/进度条/播放按钮；圆角 12vp，阴影只在非播放态；播放态无 blur。
  - 触觉：展开/收起轻震；关闭 mini 轻震；错误重试失败重震（可关）。
- **失败 / 降级**:
  - `onLoad` 未触发/空 surfaceId：下一帧重试 3 次；仍失败 -> 用占位封面 + 音频播放，提示“视频渲染不可用”。
  - `setXComponentSurfaceRect` 抛错/不支持：回退为直接改变 XComponent 布局尺寸（可能闪一下），记录能力。
  - surface lost：按 K-04 恢复；恢复期间显示最后一帧快照（`componentSnapshot`），音频不断。
  - 旋转/折叠导致 rect 越界：clamp 到窗口内，保持宽高比 letterbox；不拉伸。
  - 2in1 窗口最小化：surface 可能销毁；恢复时重新绑 surface，必要时 seek 到当前时间。
- **性能预算**:
  - mini/full 切换帧率与黑帧上限按 [92 §6.10 G-24](92-performance.md#610-应用外壳多窗口-g-21g-27c-17c-1810-app-shell-adaptivemd)。Surface rect 更新 <2ms，Surface 重绑耗时见 [92 §6.1 K-04](92-performance.md#61-播放内核-k-01k-1701-playback-enginemd)。
  - 播放态 UI 叠层 GPU ≤1ms/帧（仅 scrim/控件；91 §7.1、ARCH §11.6）；mini 内存增量 < 10MB；CPU 增量 < 3%。
  - 120Hz 设备动画 120fps（能力依赖）；低端 60fps，减少动效时 150ms 淡入。
- **测试与验收**:
  - E：全屏播放 1080p30 H.264、返回 mini、再展开、进度不变；旋转；暂停/继续；关闭 mini；错误 surface 模拟（替换 controller 返回空）。
  - D：折叠展开/半折、2in1 拖拽窗口、PiP 进出、后台/息屏、SurfaceLoss 注入；全部未验收。
  - 通过条件为无黑屏、重播或进度重置，音频连续，mini 不遮挡底栏。Surface 重建后的恢复首帧按 [PB-OPEN-09](92-performance.md#33-全场景预算总表目标--护栏--失败)，D 未验收。
- **风险 / Spike**:
  - **P0**：根 Surface + `setXComponentSurfaceRect` 在动画中是否稳定、是否每帧触发 buffer 重建，未知；需真机 Spike（录屏 + hitrace）。
  - mini/full 共享 surface 时，视频宽高比与目标矩形不一致的裁剪策略未验证；需定义 letterbox/crop。
  - 折叠/多窗下 surface rect 坐标系与窗口坐标转换未验证；API20 与 26 行为可能不同。
  - PiP 与根 Surface 的 lease 冲突需与 C-10 联调。

### G-25 TV 模式/布局

- **优先级 / 里程碑**: P2 · M3
- **验收等级**: D（TV 真机；模拟器不代表遥控/焦点/性能）
- **用户行为**:
  - TV 上以大卡片/横向列表浏览，遥控器方向键移动焦点，OK 进入，返回逐级退出；播放全屏，无触摸手势。
  - 焦点框清晰可见，列表滚动跟随焦点；弹窗/设置页焦点不丢失；退出应用需确认。
  - 不显示 mini 播放器、PiP、投屏入口（TV 能力/产品约束）；HDS 组件不使用。
- **实现方案**:
  - `deviceInfo.deviceType === 'tv'` 进入 `TvShell`；`module.json5` `deviceTypes` 包含 `tv`，`supportWindowMode: ['fullscreen']`。
  - 布局：1920×1080 设计基准，外边距 5% 防过扫描；字号 24–32vp；卡片 300×450；每行 5–6 个；焦点缩放 1.08。
  - 焦点：根容器 `focusable(true)`/`defaultFocus(true)`；卡片 `focusable(true)`、`focusBox`（@since 12）；`onKeyEvent` 处理 `KEYCODE_DPAD_UP/DOWN/LEFT/RIGHT/CENTER/ENTER/BACK`；`UIContext.getFocusController().requestFocus(id)`（@since 12）在页面切换/弹窗关闭后恢复焦点；`activate(true)`（@since 14）进入 TV 焦点激活态。
  - 横向列表用 `List` + `LazyForEach`；焦点移动时 `scrollToIndex` 保证可见；不要用 `Tabs` 的滑动手势作为主交互。
  - 播放：全屏 `XComponent`，遥控器播放/暂停/快进/快退映射到 AVPlayer/AVSession；返回先收控制条，再退出播放，再退出页面。
  - 不使用 HDS/HdsTabs/HdsVisualComponent/hdsMaterial；不使用 PiP（TV 不支持）、多窗口、mini。
- **HarmonyOS API**:
  - `deviceInfo.deviceType`（@since 6）/`DeviceTypes.TYPE_TV`（@since 20）、`canIUse` 全局函数。
  - `focusable`（@since 8）、`defaultFocus`（@since 9）、`focusBox`（@since 12）、`onKeyEvent`（@since 7/11）、`KeyEvent`（@since 7）。
  - `UIContext.getFocusController()`（@since 12）、`requestFocus`（@since 12，错误 150001/150002/150003）、`activate`（@since 14）。
  - `@ohos.multimodalInput.keyCode` 的 `KEYCODE_DPAD_*`（2012–2015）、`KEYCODE_DPAD_CENTER`（2016）、`KEYCODE_ENTER`（2054）、`KEYCODE_BACK`（2）。
  - 无权限；TV 设备限制；PiP 不适用（C-09）。
- **最佳实践**:
  - 所有可操作元素必须可聚焦；不可聚焦的装饰不进入焦点链；焦点顺序与视觉顺序一致。
  - 页面切换/弹窗关闭后显式恢复焦点，不依赖系统记忆。
  - 焦点框不能被裁剪；列表边缘留 padding；滚动跟随焦点但不要每帧滚动。
  - 遥控器长按重复键要做节流；返回键处理优先级：弹窗 > 控制条 > 播放页 > 列表 > 退出确认。
  - TV 低端芯片避免 blur/材质/大阴影；用纯色卡片和 1px 边框。
- **最新特性**:
  - API 15+ `AxisModel`/焦点轴事件可用于游戏手柄，但 TV 遥控仍以 D-pad KeyCode 为主。
  - API 20 `DeviceTypes.TYPE_TV` 使设备判断不再依赖字符串魔法值；仍建议字符串比较兼容旧代码。
  - API 26 `@Env`/`ContainerReader` 在 TV 上可用性待验证；TV 布局固定 1080p，不依赖新 API。
- **动效 / 视觉 / 触觉**:
  - 焦点移动 150ms 缩放/描边；页面转场 300ms 淡入；列表滚动 200ms。
  - 焦点框 2vp 高对比描边 + 4vp 外发光；暗色背景；无 blur。
  - 触觉：TV 遥控无触觉，N/A；音效可选（V-01 统一）。
- **失败 / 降级**:
  - 焦点丢失：`requestFocus` 失败 150003 -> 延迟一帧重试，再失败则把焦点交给根容器。
  - 遥控器按键未映射：忽略并记录诊断，不误触退出。
  - 设备实际为 tablet/phone 但外接 TV：按窗口尺寸 + 输入设备判断，不只看 `deviceType`。
  - HDS 在 TV 上即使 syscap 存在也不启用（产品约束）。
- **性能预算**:
  - 遥控焦点移动按 [92 §6.10 G-25](92-performance.md#610-应用外壳多窗口-g-21g-27c-17c-1810-app-shell-adaptivemd)。TV 场景参考为页面切换 <300ms、列表滚动 60fps、内存 <150MB 和 1080p30 H.264 播放。
  - 低端 TV 首屏 < 1.5s（D 未验收）；不承诺 4K/HDR。
- **测试与验收**:
  - D：遥控器全键位、焦点顺序、长按、返回层级、弹窗焦点恢复、列表滚动、播放控制、退出确认、过扫描。
  - 模拟器不可替代；TV 项全部未验收。
  - 通过阈值：无焦点丢失/不可达控件；返回不误退出；文字 3m 可读。
- **风险 / Spike**:
  - TV 设备碎片化/遥控键值差异；需真机矩阵。
  - 焦点与 `Navigation`/`Tabs` 的交互未验证；TV 不使用 Tabs，降低风险。
  - 性能预算无证据；M3 前不做承诺。

### G-26 设置/feature flag/数据层

- **优先级 / 里程碑**: P0 · M1-C
- **验收等级**: E（设置读写、迁移、RDB/preferences/Asset 功能可模拟器验收；生物识别/锁屏访问为 D；性能为 D）
- **用户行为**:
  - 设置页分“通用/播放/字幕/音频/外观/隐私/关于”；修改即时生效或明确提示“下次播放生效”；恢复默认需确认。
  - 主题深/浅/系统/AMOLED 切换不重启；语言简中/繁中/英切换即时生效（个别系统级文案需重启，明确提示）。
  - 导入/导出设置不包含密码/Token；导出前展示内容摘要；导入校验版本，失败不覆盖现有设置。
  - 升级 App 后媒体库/进度/播放列表不丢；迁移失败有可恢复提示，不自动清库。
- **实现方案**:
  - `SettingsRepository`：preferences 为标量真相；启动时异步加载到 `SettingsStore`（@ObservedV2/@Trace）缓存，首帧用默认值，加载后 diff 应用。
  - `MediaRepository`：RDB `hyplayer.db`（securityLevel S2）；核心表 schema 以 **DECISIONS ADR-011** 为唯一源：canonical `media_item(id INTEGER PK, file_id TEXT UNIQUE, source_uri TEXT, ...)`、`playback_progress(media_id PK, position_ms, duration_ms, completed, updated_at, play_count)`、`subtitle_pref(source_key PK, ...)`；10 旧列名 `uri` → `source_uri`、`fingerprint` → `file_id`，`subtitle_pref(fingerprint)` → `source_key`，不再维护第二套列名。索引：`media_item(file_id)`、`media_item(source_uri)`、`playlist_item(playlist_id, order_index)`、`playback_progress(updated_at)`。
  - Schema 版本用 `RdbStore.version`（@since 10）；`version===0` 建表，`<N` 逐版本迁移；迁移前 `backup('hyplayer_pre_migrate.db')`（@since 9），失败 `restore`；迁移在事务中执行，失败回滚并保留旧库。
  - 批量导入/扫描用 `createTransaction`（@since 14）或 `beginTransaction/commit/rollBack`（@since 9）；查询用 `RdbPredicates` + limit/offset 或 keyset 分页；UI 线程不做同步查询。
  - preferences：`getPreferences(context, { name: 'settings' })`（@since 9/10）；`put/get/flush`；`on('change')`（@since 9）同进程刷新 UI；`on('multiProcessChange')`（@since 10）多实例；`on('dataChange')`（@since 12）键级监听。默认 XML 存储，`flush` 在变更后 200ms 去抖 + `onBackground` 强制；GSKV（@since 18）仅在高频写入场景评估，不默认开启。
  - Asset Store：`AssetMap` 是 `Map<Tag, Value>`，用 `new Map([...])` 构造；示例条目：`ALIAS=utf8('source:<id>')`、`SECRET=utf8(password)`、`ACCESSIBILITY=Accessibility.DEVICE_UNLOCKED`、`REQUIRE_PASSWORD_SET=true`、`IS_PERSISTENT=true`；`IS_PERSISTENT` 仅“记住密码”；查询用 `Tag.RETURN_TYPE=ReturnType.ALL` + `RETURN_LIMIT`；删除用别名；错误 24000002/24000003/24000005 分别映射“未找到/重复/锁屏状态不符”；secret 用后 `fill(0)`，不日志。
  - Feature flag：`FeatureFlagService` 读取 `rawfile/feature_flags.json`，合并 `BuildProfile` 与 `debug.flag.*`；`canUse(feature)` 依次检查编译期、`canIUse`、`deviceInfo.sdkApiVersion`、`deviceType`、用户开关；未知 key 返回 false。
- **HarmonyOS API**:
  - `relationalStore.getRdbStore`（@since 9）、`StoreConfig`（@since 9，`name`/`securityLevel`/`encrypt`/`customDir`/`allowRebuild`/`isReadOnly`/`cryptoParam`）、`RdbStore.version`（@since 10）、`createTransaction`（@since 14）、`backup/restore`（@since 9）、`batchInsert`/`query`/`executeSql`（@since 9）。
  - RDB 错误：14800000 内部错误、14800011 数据库损坏、14800014 已关闭、14800021 SQLite 通用、14800024 数据库锁、14800028 I/O、14800029 磁盘满、14800030 无法打开、14800031 超限、14800032 约束冲突、14800033 类型不匹配。
  - preferences：`getPreferences`（@since 9）、`Options`（@since 10）、`MAX_KEY_LENGTH=1024`/`MAX_VALUE_LENGTH=16MB`、`StorageType.XML/GSKV`（@since 18）、`on('change')`（@since 9）、`on('multiProcessChange')`（@since 10）、`on('dataChange')`（@since 12）、`flush`（@since 9）；错误 15500000。
  - Asset：`@ohos.security.asset`（@since 11）、`Tag`/`TagType`/`AssetMap`/`Accessibility`/`AuthType`/`ReturnType`/`ConflictResolution`；`ohos.permission.STORE_PERSISTENT_DATA`（@since 11，system_grant，normal）；错误 24000001–24000019（201 权限、401 参数、24000002 未找到、24000003 重复、24000004 拒绝、24000005 锁屏不匹配、24000008 数据库、24000009 加密、24000010 IPC）。
  - `bundleManager.getBundleInfoForSelfSync`（@since 9）`GET_BUNDLE_INFO_WITH_HAP_MODULE`；`BundleInfo.hapModulesInfo`/`HapModuleInfo.dependencies`；`deviceInfo.sdkApiVersion`（@since 6）/`deviceType`（@since 6）。
- **最佳实践**:
  - 凭据永不进 preferences/RDB/日志；导出/备份默认排除 Asset。
  - RDB 不要在主线程 `getRdbStoreSync`；首帧后再打开；迁移只做一次，成功后写 version。
  - 事务内不做网络/UI；批量插入分批（如 500 行/批），避免长事务锁库。
  - 多实例/多进程访问 RDB 用 WAL + busy timeout（SQLite 默认 WAL 由系统管理，具体 PRAGMA 待验证）；写冲突重试 3 次，仍失败提示。
  - preferences 只存小标量；大 JSON 放文件/RDB；flush 不要每键调用，合并写。
  - Asset 查询失败要区分“锁屏未解锁”和“凭据不存在”，前者提示解锁，后者提示重新输入。
  - feature flag 默认关闭，尤其是 HDS/Engine B/C/投屏/SMB；每个 flag 必须有 off 路径测试。
- **最新特性**:
  - API 26：`asset.batchAdd/batchUpdate/batchRemove`（@since 26）用于批量凭据导入；`BatchResult.failedErrorInfos` 支持部分失败；同批 `GROUP_ID`/`REQUIRE_ATTR_ENCRYPTED` 必须一致（24000019）。
  - API 18：preferences `StorageType.GSKV` 实时写、无需 flush；但存储类型创建后不可切换、不可直接迁移；仅在写入频繁且可接受重建时使用。
  - API 20/23：`ApplicationContext.getAllWindowStages`（@since 23）用于多窗口设置同步；`window.getAllWindowLayoutInfo`（@since 26）用于多窗诊断。
  - API 26：RDB 新增能力（`vector` 等）不在本域使用；不要为“最新”引入不必要依赖。
- **动效 / 视觉 / 触觉**:
  - 设置项点击 100ms 背景反馈；开关 150ms；子页 300ms 转场；保存成功 Toast 200ms。
  - 危险操作（清空媒体库/恢复默认/删除凭据）红色确认对话框，默认焦点在“取消”。
  - 触觉：开关切换轻震；保存失败重震；导出成功轻震；减少动效不影响开关状态反馈。
- **失败 / 降级**:
  - RDB 损坏（14800011）：尝试 `backup` 恢复；无备份则重命名坏库并新建，提示用户“媒体库索引重建，原文件不受影响”；不删除媒体文件。
  - 磁盘满（14800029）：阻止导入/下载，提示清理；设置写入失败保留内存值并标记 dirty，下次重试。
  - 迁移失败：回滚 + 恢复备份 + 保留旧版本；禁止半迁移状态启动。
  - preferences 解析失败：使用默认值，备份坏文件到 `settings.corrupt.<ts>.xml`，提示“设置已重置”。
  - Asset 锁屏不可用（24000005）：不缓存明文；提示解锁后重试；后台任务不使用需要解锁的凭据。
  - 多实例写冲突：重试/提示；不静默覆盖另一实例的进度（按 updated_at 取新）。
- **性能预算**:
  - 缓存命中的设置页打开和保存耗时按 [92 §6.10 G-26](92-performance.md#610-应用外壳多窗口-g-21g-27c-17c-1810-app-shell-adaptivemd)。冷启动的 RDB 打开 <100ms，异步且不阻塞首帧。
  - 1 万条媒体库分页查询和迁移按 [92 §6.10 G-26](92-performance.md#610-应用外壳多窗口-g-21g-27c-17c-1810-app-shell-adaptivemd)。扫描导入 1000 条事务 <2s，内存缓存 <20MB。
  - Asset 单次查询 < 20ms；批量 100 条 < 200ms（D 未验收）。
- **测试与验收**:
  - E：设置默认值/边界值/非法值；主题/语言切换；导出不含 secret；导入版本不兼容；RDB 建库/迁移/回滚；preferences 损坏回退；Asset 增删查改/重复/未找到/权限拒绝；feature flag off 路径。
  - D：生物识别/锁屏访问、磁盘满、进程 kill 时迁移、多实例并发写、1 万条性能；全部未验收。
  - 通过阈值：升级不丢数据；迁移失败可恢复；secret 不出现在日志/导出；设置切换不崩溃。
- **风险 / Spike**:
  - **P0**：RDB 迁移在多实例/进程 kill 下的原子性未验证；需故障注入。
  - Asset `IS_PERSISTENT` 与卸载保留行为需真机确认；个人设备也要避免残留凭据。
  - `multiProcessChange` 在多实例（同进程/多进程）下的触发时机未验证。
  - RDB 加密（`encrypt`/`cryptoParam`）对性能/备份/恢复的影响未测；M1 默认不加密，敏感数据靠 Asset。
  - 1 万条库的索引/分页方案需真机基准；模拟器不代表。

### G-27 Open With/深链/文件关联

- **优先级 / 里程碑**: P0 · M1-C
- **验收等级**: E（Want/URI 解析、冷/热启动、错误路径可模拟器/`hdc aa start` 验收；文件管理器/系统分享集成为 D）
- **用户行为**:
  - 从文件管理器“打开方式”选择 HyPlayer，冷启动或热启动后直接进入播放/确认页；多选时只接受 1 个文件（`maxFileSupported: 1`）。
  - 浏览器/其他 App 通过 `hyplayer://open?...` 深链打开；外部来源先显示来源与文件名，确认后播放。
  - 无效/越权/路径穿越/不支持的格式给出明确错误，不自动播放、不读取任意文件。
  - 从播放器“分享”调起系统分享面板；DRM/隐私库/凭据文件不允许分享。
- **实现方案**:
  - `module.json5` `abilities[0]`：`exported: true`；`skills` 两组：
    1. 文件关联：`actions: ['ohos.want.action.viewData']`，`uris: [{ scheme: 'file', utd: 'general.video', maxFileSupported: 1 }, { scheme: 'content', utd: 'general.video', maxFileSupported: 1 }]`；具体容器 UTD（`general.mpeg-4`、`org.matroska.mkv`、`general.avi`、`general.ts` 等）按需追加；FLV 等无独立 UTD 的用 `general.video`，实现时用 `uniformTypeDescriptor.getUniformDataTypeByFilenameExtension` 复核（待验证）。
    2. 自定义深链：`actions: ['ohos.want.action.viewData']`，`uris: [{ scheme: 'hyplayer', host: 'open', pathStartWith: '/play' }]`；不使用未验证的 https App Linking 域名（个人分发无域名，标 C）。
  - `UIAbility.onCreate(want, launchParam)` 解析 `want.uri`/`want.action`/`want.type`/`want.flags`，写入 `PendingIntentStore`（AppStorageV2）；`onNewWant` 同样写入并通知 Shell；Shell 首帧后消费，单飞队列，避免重复 push。
  - `IntentParser`：只允许 scheme `file`/`content`/`datashare`/`hyplayer`；`hyplayer` 只允许 host `open`、path `/play`；参数只允许 `uri`、`startMs`、`title`、`source`；长度上限（URI 8KB、参数 4KB）；`decodeURIComponent` 只做一次；拒绝 `..`、`%2e%2e`、`%00`、反斜杠、控制字符；用 `FileUri`/`uri.URI` 规范化，不手写路径拼接。
  - 文件权限：检查 `want.flags & wantConstant.Flags.FLAG_AUTH_READ_URI_PERMISSION`（0x1）；只读取该 URI；需要长期访问时，用户显式“导入媒体库”后复制到沙箱，或调用 `fileShare.persistPermission`（@since 11，`ohos.permission.FILE_ACCESS_PERSIST`）并记录 policy；不申请 `READ_IMAGEVIDEO`/`READ_AUDIO`。
  - 安全校验：`fs.stat` 确认存在/是文件/大小上限；UTD/MIME 与扩展名双检；拒绝目录、符号链接逃逸、沙箱外任意路径；DRM/加密文件不自动播放，提示用系统/授权源；外部来源必须确认一次。
  - 分享：`systemShare.SharedData` + `SharedRecord({ uri: fileUri.getUriFromPath(sandboxPath), title, description, thumbnail? })`；`new systemShare.ShareController(data).show(context, { selectionMode: SelectionMode.SINGLE, previewMode: ... })`；`canIUse('SystemCapability.Collaboration.SystemShare')` 不满足时隐藏分享入口；错误 1003702001/1003702002 映射“类型不支持/IPC 数据过大”。
  - `UIAbility` `launchType: singleton`（M1）；C-18 再评估 `multiton`。`onNewWant` 不重建 Shell，只投递 intent。
- **HarmonyOS API**:
  - `Want`（@since 9）字段 `uri`/`type`/`action`/`flags`/`parameters`/`entities`；`wantConstant.Flags.FLAG_AUTH_READ_URI_PERMISSION`（0x1，@since 9）、`FLAG_AUTH_WRITE_URI_PERMISSION`（0x2）。
  - `UIAbility.onCreate`/`onNewWant`（@since 9）、`AbilityConstant.LaunchParam.launchReason/lastExitReason`（@since 9）；`UIAbility.onSaveState`（@since 9）。
  - `@ohos.file.fileuri.FileUri`（@since 10）/`getUriFromPath`（@since 10）；`@ohos.fileshare.persistPermission`（@since 11，`FILE_ACCESS_PERSIST`）；`@ohos.data.uniformTypeDescriptor`（@since 10）`getUniformDataTypeByFilenameExtension`。
  - `systemShare`（@since 11，`SystemCapability.Collaboration.SystemShare`）；`SharedData`/`SharedRecord`/`ShareController.show`（@since 11）；错误 401、1003702001、1003702002。
  - 无自定义权限；`FILE_ACCESS_PERSIST` 仅持久导入时声明；文件 URI 读取依赖 Want 授权。
- **最佳实践**:
  - 永远把外部 URI 当不可信输入；先校验再打开；不要自动播放未知/外部来源。
  - 不要用 `file://` 字符串拼路径；用 `FileUri` 和系统 API 解析；拒绝 `..` 和编码绕过。
  - `onNewWant` 可能重复投递；用 `uri + action + 参数哈希 + 1s 窗口` 去重。
  - 分享前检查 DRM/隐私库/凭据文件；分享面板返回前不删除临时文件。
  - 冷启动时 UI 未就绪，intent 只入队，等 Shell `onReady` 再消费；消费失败保留在队列供重试。
  - `exported: true` 的 ability 必须做权限/来源校验；日志脱敏 URI 中的 token/路径。
- **最新特性**:
  - API 12 `UIAbilityContext.openLink`（@since 12）可用于打开 https App Linking；个人分发无域名，暂不使用，标 C。
  - API 26 `UnifiedData`/`File` 的 `uriAuthorizationPolicies`（@since 26）可为跨应用分享附加 URI 权限策略；低版本用默认授权，待验证。
  - API 23+ 系统分享/文件管理器行为随版本变化；按 `sdkApiVersion` 做兼容测试，不假设一套 UI。
  - 深链参数可带 `startMs`，但必须校验 0 ≤ startMs ≤ duration（duration 未知时忽略，等解析后 seek）。
- **动效 / 视觉 / 触觉**:
  - 外部来源确认页 250ms 淡入；文件名/来源/大小/格式清晰；主按钮“播放”，次按钮“取消/导入”。
  - 分享面板由系统提供，应用不自定义动画；分享成功 Toast 200ms。
  - 触觉：确认播放轻震；拒绝/错误重震；系统分享面板不额外震动。
- **失败 / 降级**:
  - 无读授权：提示“需要重新选择文件/授予读取权限”，提供“用选择器导入”入口；不尝试绕过。
  - URI 失效/文件不存在：提示并清理 pending；不崩溃。
  - 不支持格式：显示格式与建议（Engine B/C 是否可用），提供“仍尝试 AVPlayer”需用户确认。
  - 分享类型不支持（1003702001）：隐藏该文件分享或提示“此类型不支持系统分享”。
  - IPC 数据过大（1003702002）：只分享 URI，不内嵌大 thumbnail；仍失败则提示。
  - 冷启动重复 intent：去重；若用户已手动打开其他媒体，询问“替换当前播放/加入队列”。
- **性能预算**:
  - 从外部 Open With 冷启动到播放首帧的场景参考为 <1.2s（D 未验收），URI 解析加校验 <10ms。单独解析见 [92 §6.10 G-27](92-performance.md#610-应用外壳多窗口-g-21g-27c-17c-1810-app-shell-adaptivemd)。系统分享面板拉起按 [92 §6.6 G-18](92-performance.md#66-播放控制手势ui-p-01p-18g-01g-2006-player-ui-gesturesmd)。
  - 不因 intent 解析阻塞 UI；文件 stat/UTD 查询放异步；大文件不预读。
- **测试与验收**:
  - E：`hdc shell aa start -a EntryAbility -b <bundle> -U file://...` 冷/热启动；`hyplayer://open?uri=...`；编码 `..`/`%2e%2e`/`%00`；超长 URI；无效 scheme；重复 intent；无权限 URI；不支持类型；分享 DRM/隐私文件被拒。
  - D：文件管理器“打开方式”、系统分享面板目标、跨应用 URI 授权、多选、2in1 拖拽打开；全部未验收。
  - 通过阈值：合法文件 1 次确认内播放；非法输入 100% 拒绝且提示；无路径穿越/任意读；无重复页面。
- **风险 / Spike**:
  - **P0**：文件管理器实际传入的 scheme/UTD/flag 组合未验证；需真机抓 Want。
  - 自定义 scheme 被浏览器/其他 App 调用时的来源不可信；必须确认；是否会被系统拦截待验证。
  - `systemShare` 在模拟器/2in1/TV 的可用性未验证；不满足时隐藏入口。
  - FLV/部分容器的 UTD 映射不完整；用扩展名+内容探测双检，未知类型需确认。

### C-17 多窗口基础

- **优先级 / 里程碑**: P0 · M1-C/M1.5
- **验收等级**: D（分屏/悬浮/窗口尺寸/焦点必须真机；模拟器只能验布局）
- **用户行为**:
  - 分屏/悬浮窗口中打开 App，布局随窗口尺寸切换；播放中拖拽窗口，画面跟随、音频不断。
  - 窗口失焦不暂停（分屏并排时仍可见）；窗口隐藏/最小化按设置暂停视频或保留音频。
  - 两个窗口同时打开时，只有获得音频焦点的一方出声；另一方显示“被其他窗口暂停”或静音。
  - 窗口关闭再打开恢复上次页面/播放位置（能力依赖）。
- **实现方案**:
  - `module.json5` ability：`supportWindowMode: ['fullscreen','split','floating']`、`minWindowWidth`/`minWindowHeight`、`maxWindowRatio`/`minWindowRatio`；M1 `launchType: singleton`。
  - `WindowController` 监听：`windowStage.on('windowStageEvent')`（@since 9）与 `windowStageLifecycleEvent`（@since 20）；`window.on('windowSizeChange')`（@since 7）、`window.on('avoidAreaChange')`、`display.on('foldStatusChange')`。
  - 尺寸变化：px -> vp，150ms 去抖；更新 `shellClass`；播放页更新 `surfaceRect`；不重建页面/栈。
  - 生命周期策略：`ACTIVE/INACTIVE` 不暂停；`PAUSED`（窗口仍可见但不可交互）默认不暂停，除非用户设置“失焦暂停”；`HIDDEN` 默认暂停视频；若开启后台音频（C-08/A-13）则保留音频、释放/暂停视频渲染。
  - Surface：窗口 resize 时 `XComponent` `onSurfaceChanged` 更新 rect；若系统销毁 surface，按 G-24/K-04 恢复；音频时钟不重置。
  - 窗口模式：`window.isInFreeWindowMode()`（@since 22）、`on('freeWindowModeChange')`（@since 22）；`window.getGlobalWindowMode()`（@since 20）用于诊断；`setWindowLimits`（@since 11）限制最小/最大；`setResizeByDragEnabled`（@since 14）控制拖拽。
  - 多窗口会话：每个窗口一个 `WindowSession`（playback owner、route stack、surface lease）；共享 RDB；AVSession 每个 Ability 一个（C-01），音频焦点由 A-06 统一。
- **HarmonyOS API**:
  - `windowStage.on('windowStageEvent')`（@since 9）、`windowStageLifecycleEvent`（@since 20，`SHOWN/RESUMED/PAUSED/HIDDEN`）、`windowStage.getMainWindowSync()`（@since 9）。
  - `window.on('windowSizeChange')`（@since 7）、`getWindowAvoidArea`（@since 9；导航条类型 @since 11）、`setWindowLayoutFullScreen`（@since 9）、`setPreferredOrientation`（@since 9）、`setWindowLimits`（@since 11）、`setResizeByDragEnabled`（@since 14）、`WindowStage.setSupportedWindowModes`（@since 15）、`Window.setSupportedWindowModes`（@since 26）、`isInFreeWindowMode`/`freeWindowModeChange`（@since 22）、`getGlobalWindowMode`（@since 20）。
  - `bundleManager.SupportWindowMode`（@since 9）；`module.json5` ability `supportWindowMode`/`minWindowWidth`/`maxWindowRatio`。
  - 无权限；`SystemCapability.Window.SessionManager` 能力依赖；错误 801/1300002/1300003/1300016。
- **最佳实践**:
  - 用窗口尺寸而不是设备类型决定布局；分屏窗口可能比手机还窄。
  - `windowSizeChange` 高频，必须去抖；窗口拖拽中只更新必要状态，松手后再做重布局/动画。
  - 失焦不等于暂停；只在 `HIDDEN` 或用户设置时暂停，避免分屏并排时误停。
  - Surface 恢复与时钟解耦；surface 重建不 seek、不重置 position。
  - 多窗口下不要共享可变 UI 单例；用窗口 id/session id 分区。
- **最新特性**:
  - API 20 `WindowStageLifecycleEventType` 明确 SHOWN/RESUMED/PAUSED/HIDDEN，替代旧事件语义模糊；优先使用新事件，旧事件兼容。
  - API 20 `window.getGlobalWindowMode` 可探测分屏/悬浮/PiP 混合形态；API 26 `window.getAllWindowLayoutInfo` 可枚举窗口布局，用于诊断/多窗适配。
  - API 23 `ApplicationContext.getAllWindowStages` 可管理同进程多窗口；API 26 的 `@Env(WINDOW_SIZE)` 简化响应式尺寸。
- **动效 / 视觉 / 触觉**:
  - 窗口 resize 不做布局动画（跟手）；松手后 150ms 吸附/重排；窗口隐藏/显示 150ms 淡入。
  - 失焦/暂停覆盖层 150ms 淡入，显示原因（“窗口不可见/音频被其他应用占用”）。
  - 触觉：无（窗口系统操作），N/A。
- **失败 / 降级**:
  - 窗口尺寸为 0/异常：保留上一尺寸；延迟到下次有效事件。
  - Surface 重建失败：显示最后帧/封面 + 音频；重试 2 次；仍失败提示。
  - 音频焦点丢失：按 A-06 暂停/ duck；UI 显示被谁占用（C-01 元数据）。
  - 窗口模式不支持（801）：回退全屏；不阻塞播放。
  - 多窗口内存压力：释放缩略图缓存、暂停非前台窗口预加载；不杀播放器。
- **性能预算**:
  - 持续 resize 的画面帧率和解码连续性按 [PB-BG-03](92-performance.md#33-全场景预算总表目标--护栏--失败)，单次 resize 事件处理耗时按 [92 §6.10 C-17](92-performance.md#610-应用外壳多窗口-g-21g-27c-17c-1810-app-shell-adaptivemd)。布局更新 <16ms/帧，Surface 重配 <100ms，音频中断 <50ms 或无缝。
  - 双窗口同时播放时只允许一个出声；另一个视频渲染 CPU 降级/暂停；内存增量 < 100MB。
- **测试与验收**:
  - D：分屏上下/左右、悬浮窗、拖拽 resize、最大化/还原、失焦/隐藏、两个窗口同时播放、音频焦点、Surface 重建、窗口关闭恢复。
  - E：模拟器可验布局断点与状态机；不代表窗口系统行为。
  - 通过阈值：无黑屏/音画不同步；resize 后控制条可点；失焦不误停；音频不重叠。
- **风险 / Spike**:
  - **P0**：分屏/悬浮下 AVPlayer Surface 生命周期与音频焦点行为未验证；需真机。
  - 窗口 resize 与折叠事件叠加时的去抖/坐标转换未验证。
  - 多窗口下 AVSession 的唯一性与系统通知归属未验证；与 C-01 联调。

### C-18 多窗口/折叠高级

- **优先级 / 里程碑**: P1 · M2
- **验收等级**: D（2in1 多实例/拖拽/跨窗；真机未验收）
- **用户行为**:
  - 2in1 上“在新窗口打开”创建一个独立窗口/实例，两个窗口可显示不同媒体/页面；关闭一个不影响另一个。
  - 从一个窗口拖拽媒体卡片到另一个窗口，目标窗口打开/加入队列；拖拽有预览、放置反馈。
  - 每个窗口记住自己的布局、Tab、分栏宽度；重启后恢复（能力依赖）。
  - 同一时刻只有获得音频焦点的窗口出声；另一个显示暂停/静音状态。
- **实现方案**:
  - 多实例：`module.json5` `launchType: multiton`；`AbilityStage.onAcceptWant(want)` 返回实例 key（按文档/业务），`Want.parameters[wantConstant.Params.APP_INSTANCE_KEY]`（@since 14）指定实例；`CREATE_APP_INSTANCE_KEY`（@since 14）创建新实例；`ApplicationContext.getCurrentInstanceKey()`/`getAllRunningInstanceKeys()`（@since 14，仅 2in1）做状态命名空间；`getAllWindowStages()`（@since 23）管理窗口。
  - 跨窗拖拽：`onDragStart` 返回 `DragItemInfo`（`builder`/`pixelMap`/`extraInfo`）；`DragEvent.setData(UnifiedData)`（@since 10）写入 `unifiedDataChannel.Video`/`File` 记录（`videoUri`/`uri`）；目标窗口 `onDrop` `getData()` + `getRecords()`，校验 URI/类型后打开；`setResult(DragResult)`；`useCustomDropAnimation` 自定义落点动画；大文件用 `startDataLoading`（@since 15）异步取数据。
  - 跨窗打开：用 `startAbility` + `Want.uri` + `APP_INSTANCE_KEY`/`CREATE_APP_INSTANCE_KEY`；旧窗口按策略暂停并写进度；新窗口读进度续播；不承诺运行时无缝 handoff（架构基线）。
  - 状态隔离：每个实例一个 `InstanceStore`（key = instanceKey），RDB 共享；preferences 用 `multiProcessChange` 同步；播放进度按 `updated_at` 合并，避免旧窗口覆盖新进度。
  - 窗口布局：`window.getAllWindowLayoutInfo`（@since 26）枚举窗口；`setWindowLimits`/`setResizeByDragEnabled`/`setSupportedWindowModes`；`isInFreeWindowMode`/`freeWindowModeChange`；自由窗口吸附/分屏。
- **HarmonyOS API**:
  - `wantConstant.Params.APP_INSTANCE_KEY`/`CREATE_APP_INSTANCE_KEY`（@since 14）、`ApplicationContext.getCurrentInstanceKey/getAllRunningInstanceKeys`（@since 14）、`getAllWindowStages`（@since 23）。
  - `AbilityStage.onAcceptWant`（@since 9）/`onAcceptWantAsync`（@since 20）；`Want` 参数（@since 9）。
  - `onDragStart`/`onDrop`/`onDragEnter`/`onDragMove`/`onDragLeave`/`onDragEnd`（@since 7/10/11）；`DragEvent.setData/getData`（@since 10）、`setResult`、`useCustomDropAnimation`、`startDataLoading`（@since 15）；`unifiedDataChannel.UnifiedData`/`File`/`Video`/`PlainText`（@since 10）、`UnifiedRecord`。
  - `window.getAllWindowLayoutInfo`（@since 26）、`getGlobalWindowMode`（@since 20）、`setWindowLimits`（@since 11）、`setResizeByDragEnabled`（@since 14）、`WindowStage.setSupportedWindowModes`（@since 15）/`Window.setSupportedWindowModes`（@since 26）。
  - 无权限；多实例仅 2in1（16000078 不支持）；拖拽无权限；错误 16000078/801/1300003/1300016。
- **最佳实践**:
  - 多实例不是多进程；RDB 仍可能并发，必须事务/重试；不要假设内存状态共享。
  - 拖拽数据用 URI，不传大 payload；接收方重新校验类型/权限，不信任源窗口。
  - 只有焦点窗口持有音频；新窗口播放前通过 AVSession/音频焦点请求，旧窗口响应暂停。
  - 每个实例的 Surface/AVPlayer/AVSession 独立；禁止跨窗口复用 surfaceId。
  - 关闭窗口前保存进度/布局；不要依赖进程不退出。
- **最新特性**:
  - API 14 多实例 key API 是 2in1 多窗口的基础；API 23 `getAllWindowStages` 提供同进程窗口枚举；API 26 `getAllWindowLayoutInfo` 提供窗口布局信息。
  - API 26 UDMF `uriAuthorizationPolicies` 可为拖拽/分享附加 URI 权限策略；低版本默认授权，需真机验证。
  - API 26 `window.onApplicationFocusStateChange` 可监听应用进程焦点，用于多窗口音频/渲染降级（@since 26）。
- **动效 / 视觉 / 触觉**:
  - 拖拽预览 1.05 缩放 + 阴影；目标窗口高亮 150ms；放置 200ms 淡入/定位。
  - 新窗口打开 250ms 淡入；不跨窗口做共享元素（避免 Surface 重建）。
  - 触觉：拖拽开始/放置轻震；放置失败重震；键盘/鼠标拖拽不震动。
- **失败 / 降级**:
  - 多实例不支持（16000078）：回退单实例 + 应用内分屏/新标签；提示能力限制。
  - 拖拽数据无 URI/类型不支持：拒绝放置，显示“不支持的类型”；不读取任意路径。
  - 目标窗口无权限/URI 失效：提示重新选择；不自动复制。
  - 音频焦点冲突：新窗口请求失败则静音播放/提示；不混音。
  - 窗口布局 API 不可用：回退 `windowSizeChange` + 断点；不阻塞。
- **性能预算**:
  - 新实例启动按 [92 §6.10 C-18](92-performance.md#610-应用外壳多窗口-g-21g-27c-17c-1810-app-shell-adaptivemd)（D 未验收）。拖拽帧率 60fps，放置处理 <200ms，跨窗打开 <800ms。
  - 双实例内存 < 2× 单实例基线 + 20%；RDB 写冲突重试 < 3 次。
- **测试与验收**:
  - D：2in1 多实例创建/关闭、实例 key 路由、跨窗拖拽视频/文件、音频焦点、进度合并、布局恢复、窗口吸附、URI 权限。
  - 模拟器不支持/不代表；全部未验收。
  - 通过阈值：无重复播放声音；无进度回退；拖拽不崩溃；关闭一窗不影响另一窗。
- **风险 / Spike**:
  - **P0**：多实例在目标 2in1 设备上的支持范围未验证；`launchType: multiton` 与 `onAcceptWant` 的行为需 Spike。
  - 跨窗拖拽 URI 授权/生命周期未验证；可能需要在目标窗口重新授权。
  - 多实例 RDB 并发/音频焦点冲突未验证；先做单实例 + 应用内分屏，C-18 后置。

---

## 4. 附录 A：跨域协同条目（不新增主责 ID）

### 附录 A1 启动优化（G-21 协同；不是功能 ID）

- **优先级 / 里程碑**: P0 · M1-C（功能）/M1.5（性能）
- **验收等级**: E（流程/降级）；D（耗时/首帧）
- **用户行为**: 点击图标后 300ms 内出现品牌/骨架，媒体库/上次页面逐步可用；不因 DB/扫描/字体加载白屏；从后台回来秒回。
- **实现方案**:
  - `module.json5` `"appStartup": "$profile:startup_config"`；`resources/base/profile/startup_config.json` 的 `startupTasks` 声明 `SettingsWarmupTask`、`CapabilityProbeTask`、`DbWarmupTask`、`FeatureFlagTask`；`runOnThread: taskPool`、`waitOnMainThread: false` 用于非首屏关键任务；`excludeFromAutoStart: true` 的任务由首帧后 `startupManager.run` 手动触发（HAR/HSP 的自动启动限制按 schema，待验证）。
  - `AbilityStage.onCreate` 只注册 `ApplicationContext.on('environment')`、初始化日志/崩溃上报、启动 AppStartup；不做同步 I/O、不加载大 JSON、不初始化 Native 引擎。
  - `onWindowStageCreate` 先 `loadContent`，首帧后再打开 RDB、加载媒体库首页、预取缩略图；主题/语言从 preferences 缓存读，读不到用系统默认，避免闪变。
  - 恢复：`module.json5` ability `recoverable: true` + `appRecovery.enableAppRecovery`（@since 9）；`onSaveState` 保存 URI/position/activeTab；`onCreate` 从 `wantParam` 恢复；`Navigation.recoverable` 恢复栈。
  - 测量：`hiTraceMeter.startTrace/finishTrace` 包住 `onCreate`、`loadContent`、首帧、RDB open、首页数据；DevEco Profiler Launch 模板；`windowStageLifecycleEvent` 的 SHOWN/RESUMED 打点。
- **HarmonyOS API**: `appStartup.StartupTask`/`StartupConfig`/`startupManager.run`（@since 12/20，错误 28800004）；`UIAbility.onCreate/onWindowStageCreate/onSaveState`（@since 9）；`appRecovery`（@since 9）；`hiTraceMeter`（@since 8）；`windowStage.loadContent`（@since 9）。
- **最佳实践/失败**: 启动任务超时 28800004 不得阻塞 UI，捕获后继续默认值；首帧前禁止同步 DB/网络；低内存设备（`onMemoryLevel`）先释放缩略图缓存，不杀播放器。
- **最新特性**: API 20 `startupManager.run(tasks, context, config)` 支持 AbilityStageContext；API 26 `@Env` 可在首帧后响应窗口变化，不用于启动关键路径。
- **动效/视觉/触觉**: 启动图到骨架 200ms 淡出；骨架 shimmer 仅在加载 >300ms 出现；无触觉。
- **性能预算**: 冷启动的 Shell 可交互帧按 [PB-START-01](92-performance.md#33-全场景预算总表目标--护栏--失败)，热启动恢复首帧按 [PB-START-03](92-performance.md#33-全场景预算总表目标--护栏--失败)。真机耗时仍为 D。AppStartup 主线程单次任务 <16ms，RDB 打开 <100ms 且异步。
- **测试与验收**: E：冷/热/恢复启动、任务超时、preferences 缺失、RDB 损坏；D：启动耗时/首帧/内存峰值；通过阈值：无白屏 > 500ms、无 ANR、恢复不丢播放位置。
- **风险/Spike**: AppStartup 在 entry HAP 与 HSP 的自动/手动启动差异未验证；启动耗时无真机证据；主题首帧闪变需真机录屏。

### 附录 A2 设置页信息架构与交互（G-26 协同；不是功能 ID）

- **优先级 / 里程碑**: P0 · M1-C
- **验收等级**: E
- **用户行为**: 设置项可搜索、分组、滚动；开关/选择/滑块即时反馈；子页返回保留滚动位置；危险操作二次确认。
- **实现方案**: `Navigation` 子页 + `List`/`ListItemGroup`；`Toggle`/`Select`/`Slider`/`Radio`/`TextInput`；`Search` 过滤 key/label；`SettingsStore` 缓存；保存 300ms 去抖 + `preferences.flush`；`SettingsDraft` 用 `@ObservedV2/@Trace`，`@Computed` 计算 dirty；导出/导入走 picker + JSON schema 校验；重置走 `AlertDialog`。
- **HarmonyOS API**: `List`/`ListItem`/`Search`/`Toggle`/`Select`/`Slider`（@since 7–10）；`preferences`（见 G-26）；`promptAction.showDialog`/`AlertDialog`；`filePicker`（L-01）。
- **最佳实践/失败**: 不把 secret 放设置对象；非法输入即时校验不写盘；失败保留草稿并提示；导出前展示摘要；导入失败不覆盖。
- **最新特性**: HDS `HdsListItemCard`（@since 20）可用于视觉增强，门控；标准 `List` 始终可用。
- **动效/视觉/触觉**: 行点击 100ms 背景；开关 150ms；子页 300ms；危险确认红色；轻震。
- **性能预算**: 设置打开和保存按 [92 §6.10 G-26](92-performance.md#610-应用外壳多窗口-g-21g-27c-17c-1810-app-shell-adaptivemd)。搜索 1 万 key <50ms。
- **测试与验收**: E：全分组/搜索/边界值/重置/导入导出/大字体/读屏；D：真机触控/生物识别。
- **风险/Spike**: 设置项数量增长后的搜索索引；HDS 列表在低端设备性能。

### 附录 A3 模块化与 feature flag（G-26 协同；不是功能 ID）

- **优先级 / 里程碑**: P0 · M1-C（框架）/M2（Engine B/C 模块）
- **验收等级**: E（框架/开关/降级）；D（HSP 加载性能）
- **用户行为**: 未启用/不支持的入口隐藏或显示“不支持”；调试模式可覆盖 flag；关闭 Engine B/C 后仍可正常播放 AVPlayer 支持格式。
- **实现方案**: `entry` + `core_ui`/`core_data`/`feature_*`/`native_bridge`；HAR 静态复用，HSP 共享 Native/大模块；`module.json5` `dependencies`/`preloads`；`BuildProfile` 编译期常量 + `feature_flags.json` + `debug.flag.*`；`FeatureFlagService.canUse` 组合编译、`canIUse`、`sdkApiVersion`、`deviceType`、用户开关；HDS/Native 模块动态 import 或 HSP 懒加载，顶层不 import；`bundleManager.getBundleInfoForSelfSync(GET_BUNDLE_INFO_WITH_HAP_MODULE)` + `HapModuleInfo.dependencies` 做模块存在性校验。
- **HarmonyOS API**: `bundleManager.getBundleInfoForSelfSync`（@since 9）/`BundleFlag.GET_BUNDLE_INFO_WITH_HAP_MODULE`；`HapModuleInfo.dependencies`（@since 9）；`deviceInfo.sdkApiVersion/deviceType`；`canIUse`；`module.json5` `preloads`。
- **最佳实践/失败**: flag 默认关闭、未知 false；每个 flag 有 off 测试；不动态下载代码；HSP 加载失败回退 HAP 内置最小实现/隐藏功能；模块依赖禁止环。
- **最新特性**: API 20/23/26 新能力全部经 flag + API 门控；HDS 作为可选 HSP，不进入首屏关键路径。
- **动效/视觉/触觉**: 功能不可用提示 200ms Toast；N/A 其余。
- **性能预算**: feature flag 读取 <5ms（缓存）；HSP 懒加载 <300ms；首屏不加载非核心模块。
- **测试与验收**: E：全 flag 组合抽样（pairwise）、off 路径、模块缺失、HDS 不可用、Engine B/C 关闭；D：HSP 加载耗时/包体。
- **风险/Spike**: ArkTS 动态 import/HSP 运行时加载限制待验证；HDS 专有 SDK 移除方案需保留。

### 附录 A4 数据模型、迁移与备份契约（G-26 协同；不是功能 ID）

- **优先级 / 里程碑**: P0 · M1-C
- **验收等级**: E（功能/迁移）；D（1 万条/磁盘满/并发）
- **用户行为**: 升级不丢媒体库/进度/播放列表；迁移失败可恢复；备份/恢复不含凭据。
- **实现方案**: 表/索引/字段以 **DECISIONS ADR-011** 为唯一源：canonical `media_item(id INTEGER PK, file_id TEXT UNIQUE, source_uri TEXT, ...)`、`playback_progress(media_id PK, position_ms, duration_ms, completed, updated_at, play_count)`、`subtitle_pref(source_key PK, ...)`；其余表以 07 §0.4 为完整基线。10 旧列名 `uri`/`fingerprint` 分别映射到 `source_uri`/`file_id`，`subtitle_pref(fingerprint)` 映射到 `source_key`；G-26 与 07 §0.4 只引用、不再各写一套。迁移：`version` 递增，单事务，先 `backup`；`allowRebuild` 不默认开启；失败 `restore`。备份：`RdbStore.backup/restore`（@since 9）+ 设置 JSON + 播放列表导出；排除 Asset/secret/缓存；L-20 统一格式/版本/校验和。
- **HarmonyOS API**: 同 G-26；`RdbStore.backup/restore`（@since 9）；`createTransaction`（@since 14）；`RdbStore.version`（@since 10）；preferences `flush`（@since 9）。
- **最佳实践/失败**: 迁移幂等；不删媒体文件；损坏库重命名保留；磁盘满阻止写入；备份校验和；恢复前确认覆盖。
- **最新特性**: API 26 批量 Asset 不影响备份契约；RDB 新特性不改变 schema 版本策略。
- **动效/视觉/触觉**: 迁移进度条/骨架；失败对话框；N/A 触觉。
- **性能预算**: 1 万条迁移和分页查询按 [92 §6.10 G-26](92-performance.md#610-应用外壳多窗口-g-21g-27c-17c-1810-app-shell-adaptivemd)。备份 <1s/10MB，恢复 <1s。
- **测试与验收**: E：v0→v1→v2、kill 中断、损坏库、磁盘满模拟、备份/恢复、secret 排除；D：1 万条/多实例。
- **风险/Spike**: 迁移中断的原子性；RDB 加密/备份兼容；多实例并发写。

### 附录 A5 主题/AMOLED 应用层（V-09 协同；不是功能 ID）

- **优先级 / 里程碑**: P0 · M1-C
- **验收等级**: E（主题切换/持久化/对比度）；D（AMOLED 真机功耗/烧屏）
- **用户行为**: 深/浅/系统/AMOLED 切换即时生效；AMOLED 纯黑背景、无 blurb 材质；系统深浅切换跟随；启动无闪白。
- **实现方案**: `ThemeMode = SYSTEM|LIGHT|DARK|AMOLED` 存 preferences；`ApplicationContext.setColorMode`（@since 11）设置系统跟随/深/浅；AMOLED = 深色 + 自定义 token；`ThemeControl.setDefaultTheme({ colors, darkColors })`（@since 12/20）注入系统组件 token；应用 token 用资源 `base/dark` 双份；状态栏/导航栏图标色用窗口 API（V-09/91 细化）；播放态禁用 blur/材质（V-13）；启动图 dark/AMOLED 资源。
- **HarmonyOS API**: `ConfigurationConstant.ColorMode`（@since 9）、`ApplicationContext.setColorMode`（@since 11，需页面已加载）、`Configuration.colorMode`（@since 9）、`EnvironmentCallback.onConfigurationUpdated`（@since 9）、`ThemeControl.setDefaultTheme`（@since 12）、`CustomTheme.darkColors`（@since 20）。
- **最佳实践/失败**: 切换不重启；先写 preferences 再应用；系统跟随用 `COLOR_MODE_NOT_SET`；AMOLED 不用纯黑文字/图标对比不足；高对比模式覆盖；主题失败回退系统。`ThemeControl.setDefaultTheme` 对已打开页面的即时刷新范围需真机验证；若不刷新，在 Shell 顶层重建主题作用域或提示“部分页面重进后生效”。
- **最新特性**: API 20 `darkColors` 支持暗色独立 token；API 26 `Colors.primary` 等新 token；HDS material（@since 23）仅增强，不参与 AMOLED 纯黑路径。
- **动效/视觉/触觉**: 主题切换 200ms 颜色过渡；避免大面积重绘；AMOLED 关闭阴影/blur；无触觉。
- **性能预算**: 主题切换耗时按 [92 §6.13 V-09](92-performance.md#613-动效视觉-v-01v-13对接-9091)。首帧无闪白，GPU 材质在播放态为 0。
- **测试与验收**: E：四模式/系统切换/持久化/对比度/大字体/启动闪白；D：AMOLED 功耗/烧屏/真机材质。
- **风险/Spike**: `setColorMode` 调用时机（页面加载后）导致首帧闪变；需真机录屏；ThemeControl 对第三方组件覆盖范围待验证。

### 附录 A6 分享（systemShare）与接收分享（G-27 协同；不是功能 ID）

- **优先级 / 里程碑**: P0 · M1-C（分享出去）/P2（接收分享）
- **验收等级**: E（面板拉起/错误路径）；D（系统目标/跨应用）
- **用户行为**: 点击分享 -> 系统面板 -> 选择目标 -> 成功/取消；DRM/隐私文件入口隐藏或提示；接收其他 App 分享的视频时可导入/播放。
- **实现方案**: `systemShare.SharedData` + `SharedRecord({ uri, title, description, thumbnail })`；`ShareController.show(context, { selectionMode: SINGLE, previewMode })`；`shareCompleted` 监听；`canIUse('SystemCapability.Collaboration.SystemShare')` 门控；接收方用 `ShareExtensionAbility`（@since 10，继承 `UIExtensionAbility`）或 `Want` 处理，配置 `extensionAbilities` type=share（具体 type 值待验证）；DRM/private 拒绝。
- **HarmonyOS API**: `systemShare`（@since 11）；`ShareController.show`（@since 11，错误 401/1003702001/1003702002）；`fileUri.getUriFromPath`（@since 10）；`ShareExtensionAbility`（@since 10）。
- **最佳实践/失败**: 只分享 URI，不内嵌大文件；分享前校验可读/非 DRM/非隐私；面板不可用隐藏入口；取消不报错；接收分享重新校验类型/权限。
- **最新特性**: API 26 UDMF `uriAuthorizationPolicies` 可附 URI 权限策略；低版本默认授权，待验证。
- **动效/视觉/触觉**: 系统面板动画；成功 Toast 200ms；轻震。
- **性能预算**: 系统分享面板拉起按 [92 §6.6 G-18](92-performance.md#66-播放控制手势ui-p-01p-18g-01g-2006-player-ui-gesturesmd)。分享记录 <10 条/200KB IPC，缩略图 <100KB。
- **测试与验收**: E：合法/DRM/隐私/不支持类型/无目标/取消；D：真机系统面板/跨应用/接收分享。
- **风险/Spike**: 模拟器无分享目标；2in1/平板分享面板为 pop-up，需要 anchor 信息（SDK 注释），未验证；ShareExtension type 配置待验证；URI 授权生命周期。

### 附录 A7 语言/i18n 应用层（T-01 协同；不是功能 ID）

- **优先级 / 里程碑**: P0 · M1-C
- **验收等级**: E
- **用户行为**: 简中/繁中/英切换即时生效；日期/数字/文件大小本地化；不重启；系统语言变化跟随（若设置为“跟随系统”）。
- **实现方案**: 资源 `zh-Hans`/`zh-Hant`/`en`；`ApplicationContext.setLanguage`（@since 11）或 `i18n.System.setAppPreferredLanguage`（@since 11）；preferences 保存 `appearance.language`；`EnvironmentCallback.onConfigurationUpdated` 刷新 `@Local localeVersion`；`Intl`/`i18n` 格式化；RTL 预留（T-02）。
- **HarmonyOS API**: `@ohos.i18n`（@since 7/9）、`Configuration.language`（@since 9）、`ApplicationContext.setLanguage`（@since 11，需页面已加载）、`i18n.System.setAppPreferredLanguage`（@since 11）、`EnvironmentCallback`（@since 9）。
- **最佳实践/失败**: 字符串全外置；不拼字符串；切换后重建文案；失败回退系统语言；文件名编码与字幕编码分开。
- **最新特性**: API 20 `Configuration.locale`（@since 20）提供 Intl.Locale；API 21 `setLanguage` 跨平台；低版本门控。
- **动效/视觉/触觉**: 文案切换 150ms 淡入；布局按新语言重排；无触觉。
- **性能预算**: 语言切换耗时按 [92 §6.12 T-01](92-performance.md#612-测试无障碍i18n-t-01t-1013-testing-accessibility-i18nmd)。字符串加载 <10ms，无整页重建。
- **测试与验收**: E：三语/长文案/伪本地化/日期数字/系统语言切换；D：真机读屏语言。
- **风险/Spike**: `setLanguage` 与 `setAppPreferredLanguage` 的持久化/触发差异待验证；复杂 ASS 字体语言另见 05。

---

## 5. 失败与降级矩阵（本域汇总）

| 故障 | 检测 | 降级 | 用户提示 | 验收 |
|---|---|---|---|---|
| HDS 不可用/崩溃 | `canIUse` + try/catch + flag | 标准 Navigation/Tabs | 无（静默） | E |
| `Navigation` push 失败 | Promise 错误 100005/100006 | 留在当前页 | “页面打开失败” | E |
| 根 Surface 创建失败 | `onLoad` 空/id 空 | 封面 + 音频 | “视频渲染不可用” | E/D |
| SurfaceDestroyed | `onSurfaceDestroyed` | 暂停渲染/保音频；重绑 | 短暂加载 | D |
| 窗口 resize 异常 | 尺寸 0/事件抖动 | 保留上次布局 | 无 | D |
| 折叠状态未知 | `FOLD_STATUS_UNKNOWN` | compact | 无 | D |
| RDB 损坏/迁移失败 | 14800011/异常 | 备份恢复/重命名重建 | “索引重建，媒体文件不受影响” | E |
| 磁盘满 | 14800029 | 阻止写/导入 | “存储空间不足” | E |
| preferences 损坏 | 解析失败 | 默认值 + 备份坏文件 | “设置已重置” | E |
| Asset 锁屏不可用 | 24000005 | 不缓存明文 | “解锁后重试” | D |
| 无 URI 读权限 | `fs.open` 13900012/flag 缺失 | 选择器导入 | “请重新选择文件” | E |
| 非法深链 | 解析失败/白名单 | 拒绝 | “链接无效” | E |
| 分享不支持 | 1003702001 | 隐藏/提示 | “此类型不支持分享” | E |
| 多实例不支持 | 16000078 | 单实例 + 应用内分屏 | “设备不支持多窗口” | D |

---

## 6. 性能预算汇总

| 项目 | 目标 | 测量 | 等级 |
|---|---|---|---|
| Shell 冷启动首个可交互帧 | [PB-START-01](92-performance.md#33-全场景预算总表目标--护栏--失败) | `hiTraceMeter` + DevEco Profiler Launch | E/D |
| 热启动恢复首帧 | [PB-START-03](92-performance.md#33-全场景预算总表目标--护栏--失败) | `onWindowStageEvent(SHOWN)` + 相机确认实际上屏 | D |
| Tab 切换 | [92 §6.10 G-21](92-performance.md#610-应用外壳多窗口-g-21g-27c-17c-1810-app-shell-adaptivemd) | 帧耗时 | E |
| Navigation push | [92 §6.10 G-21](92-performance.md#610-应用外壳多窗口-g-21g-27c-17c-1810-app-shell-adaptivemd) | 转场结束回调 | E |
| 断点布局 | [92 §6.10 G-22](92-performance.md#610-应用外壳多窗口-g-21g-27c-17c-1810-app-shell-adaptivemd) | Profiler Frame | E |
| 窗口 resize 处理 | [92 §6.10 C-17](92-performance.md#610-应用外壳多窗口-g-21g-27c-17c-1810-app-shell-adaptivemd) | 事件打点 | D |
| mini/full 切换 | [92 §6.10 G-24](92-performance.md#610-应用外壳多窗口-g-21g-27c-17c-1810-app-shell-adaptivemd) | 录屏逐帧 | D |
| Surface 重配 | <100ms | hitrace | D |
| 设置打开/保存 | [92 §6.10 G-26](92-performance.md#610-应用外壳多窗口-g-21g-27c-17c-1810-app-shell-adaptivemd) | 打点 | E |
| RDB 1 万条分页 | [92 §6.10 G-26](92-performance.md#610-应用外壳多窗口-g-21g-27c-17c-1810-app-shell-adaptivemd) | SQL 计时 | D |
| 迁移 1 万条 | [92 §6.10 G-26](92-performance.md#610-应用外壳多窗口-g-21g-27c-17c-1810-app-shell-adaptivemd) | 事务计时 | D |
| 分享面板 | [92 §6.6 G-18](92-performance.md#66-播放控制手势ui-p-01p-18g-01g-2006-player-ui-gesturesmd) | 打点 | D |
| 多实例启动 | [92 §6.10 C-18](92-performance.md#610-应用外壳多窗口-g-21g-27c-17c-1810-app-shell-adaptivemd) | 打点 | D |

---

## 7. 测试与验收矩阵

| 用例组 | E（模拟器） | D（真机） | 通过阈值 |
|---|---|---|---|
| 导航/状态 | 四 Tab 保栈、单例 push、异步失败、V1/V2 边界、减少动效 | 进程 kill 恢复、折叠/2in1 | 无白屏/重复页/返回死循环 |
| 自适应 | 320/600/840/1440、横竖屏、安全区、大字体 | 折叠展开/半折/双折轴、2in1 自由窗口、HDMI | 无溢出/遮挡；旋转不丢状态 |
| HDS 降级 | flag off、`canIUse` false、组件异常 | 真机 HDS 视觉/性能 | 标准路径独立可用 |
| Mini/全屏 | 播放/返回/展开/进度、空 surface 模拟 | 折叠/多窗/PiP/SurfaceLoss | 无黑屏/重播/音频断 |
| 设置/数据 | 默认/边界/迁移/回滚/损坏/导出 | 1 万条/磁盘满/多实例/生物识别 | 升级不丢数据；secret 不泄露 |
| Open With/深链 | `hdc aa start`、编码攻击、重复 intent | 文件管理器/系统分享/URI 授权 | 非法 100% 拒绝；合法 1 次确认播放 |
| 多窗口 | 布局断点/状态机 | 分屏/悬浮/拖拽/音频焦点/多实例 | 无音画不同步/声音重叠 |
| TV | 不可替代 | 遥控焦点/10-foot/退出 | 无焦点丢失/不可达 |

---

## 8. Review 记录（本轮自检）

> 说明：本轮完成两轮自检式 review；六类 review 已执行（见 `docs/REVIEWS.md`）；仍需人类 reviewer 签字与真机 D/C 证据。

### 8.1 第一轮：API 准确性

- 对照 `component/navigation.d.ts`、`tabs.d.ts`、`grid_row.d.ts`、`common.d.ts`、`@ohos.window.d.ts`、`@ohos.display.d.ts`、`@ohos.data.relationalStore.d.ts`、`@ohos.data.preferences.d.ts`、`@ohos.security.asset.d.ts`、`@ohos.app.appstartup.*`、`@ohos.fileshare.d.ts`、`@ohos.file.fileuri.d.ts`、`@ohos.arkui.theme.d.ts`、`@ohos.arkui.StateManagement.d.ts`、`bundleManager/Skill.d.ts`、`modulecheck/module.json`。
- 修正 1：核对发现 SDK `WidthBreakpoint` 的 LG 上界是 1440vp（不是常见的 1280vp），本轮统一为 320/600/840/1440。
- 修正 2：`Tabs.barFloatingStyle` 为 @since 26，不是 API20；本轮加版本门控。
- 修正 3：`HdsTabs` 为 @since 20；悬浮/miniBar 接口/多数字段 @since 23；`HdsTabsMiniBar` 类型 @24、设备 26；`HdsBarLayoutMode` @since 24；本轮逐项标注。
- 修正 4：`Navigation.recoverable`/`NavDestination.recoverable` 为 @since 14，不是 12；本轮修正。
- 修正 5：`preferences` 的 `multiProcessChange` @since 10、`dataChange` @since 12；`RdbStore.version` @since 10；`createTransaction` @since 14；本轮修正。
- 修正 6：`asset.batchAdd/batchUpdate/batchRemove` @since 26；`IS_PERSISTENT` 需要 `STORE_PERSISTENT_DATA`；本轮标注。
- 核对记录：`HdsNavigation` 的 `dynamicHideTitleBar` @since 20、`splitPlaceholder`/`withTheme` @since 23、`onNavigationModeChange` @since 18；`HdsNavDestination` 的其余子属性未逐项展开，实现时再按 d.ts 核对。
- 未确认：`XComponent` Surface 在动画中逐帧改 rect 的黑帧行为；标 P0 Spike。

### 8.2 第二轮：完备性/安全/产品/红队抽样

- 完备性：G-21..G-27、C-17..C-18 均有独立条目，模板 12 项齐全；跨域启动/设置页/模块化/数据模型/主题/分享/语言有附录条目。
- 安全：深链白名单、路径规范化、URI 授权、分享 DRM/隐私排除、Asset 不放 RDB/preferences、日志脱敏、`STORE_PERSISTENT_DATA` 最小化；与 X-05/X-12 对齐。
- 产品：对照 OPlayer/MX/VLC/nPlayer/Infuse/Kodi/PotPlayer 的常见外壳能力，覆盖底部/侧轨、分栏、mini、深浅/AMOLED、Open With/分享；未发现本域 P0 遗漏。
- 红队抽样 5 问：
  1. “API20 设备上 HdsTabs 不可用怎么办？” -> 标准 Tabs 回退 + `canIUse` + flag，见 G-21/G-26-B。
  2. “mini 全屏会不会重播？” -> 同一根 Surface/lease，只改 rect，见 G-24。
  3. “升级后媒体库会不会丢？” -> RDB 版本迁移 + backup/restore，见 G-26-C。
  4. “恶意 `hyplayer://` 能不能读任意文件？” -> scheme/host/path 白名单 + 规范化 + URI 授权，见 G-27。
  5. “分屏拖窗口会不会声音重叠？” -> 每窗口独立会话 + AVSession/音频焦点，见 C-17/C-18。
- 发现的 P1 文档问题：HDS 设备矩阵未逐设备列全；已在 G-21/G-26-B 标“逐设备 `canIUse` + 真机未验收”，不写死支持。

### 8.3 残余风险

- 无真机：所有 D/C 项未验收；性能、折叠、多窗、Surface、TV 均无证据。
- 在线官方文档未抓取：`@since` 以本机 SDK 为准，个别 HDS 子属性/UTD/ShareExtension type 未确认。
- 六类 review 已执行（见 `docs/REVIEWS.md`）；待人类签字；真机 D/C 与证据门禁 OPEN。

### 8.4 Review 结论

- **文档级 P0 阻断：0。** 所有 P0 风险均有明确降级路径、Spike 或“未验收”标记，没有把 D/C 写成已支持。
- **P1 待办：0 个未记录项。** HDS 设备矩阵未逐设备列全，已用 `canIUse` + 标准回退 + 真机未验收处理，不构成文档级 P1。
- **进入实现前必须关闭：** R-10-01（Surface 动画/SurfaceLoss）、R-10-03（RDB 迁移）、R-10-04（Open With 输入）、R-10-05（折叠坐标）。其余 P1/P2 可在对应里程碑前关闭。

---

## 9. 风险与 Spike 清单

| ID | 风险 | 影响 | 概率 | Spike/关闭条件 | 优先级 |
|---|---|---|---|---|---|
| R-10-01 | 根 Surface + `setXComponentSurfaceRect` 动画黑帧/重建 | mini/full 体验 | 高 | 真机录屏 + hitrace，连续 20 次切换黑帧 ≤1 | P0 |
| R-10-02 | HDS 在 API20/非 HMS/TV 的可用性 | 首屏/导航 | 中 | `canIUse` + 标准回退 + 真机矩阵 | P0 |
| R-10-03 | RDB 迁移中断/多实例并发 | 数据丢失 | 中 | 故障注入 + 事务/备份；2 实例并发写 | P0 |
| R-10-04 | Open With 实际 scheme/UTD/flag 组合 | 打不开/越权 | 高 | 真机抓 Want；攻击用例 | P0 |
| R-10-05 | 折叠/半折 surface 坐标与折痕 | 画面遮挡 | 高 | 真机折叠 + 录屏 | P0 |
| R-10-06 | V1/V2 互操作观察异常 | UI 不刷新 | 中 | 编译期检查 + 边界适配测试 | P1 |
| R-10-07 | `Navigation.recoverable` 嵌套栈恢复 | 恢复失败 | 中 | kill 进程恢复测试 | P1 |
| R-10-08 | Asset 锁屏/持久化行为 | 凭据不可用/残留 | 中 | 真机锁屏/卸载重装 | P1 |
| R-10-09 | `Tabs.barFloatingStyle`/`@Env` API26 在 API20 缺失 | 崩溃/无效果 | 中 | 版本门控 + 低版本回归 | P1 |
| R-10-10 | 多实例支持范围/音频焦点 | 声音重叠 | 中 | 2in1 真机；先单实例 | P1 |
| R-10-11 | TV 遥控/焦点碎片化 | 不可用 | 高 | TV 真机矩阵（M3） | P2 |
| R-10-12 | HDS 专有 SDK 移除/许可 | 供应链 | 低 | 保持标准路径 + 移除方案 | P2 |

---

## 10. 参考

### 10.1 本机 SDK（第一优先级）

- `E:\Program Files\Huawei\DevEco Studio\sdk\default\openharmony\ets\component\navigation.d.ts`
- `...\ets\component\nav_destination.d.ts`
- `...\ets\component\tabs.d.ts`
- `...\ets\component\grid_row.d.ts` / `grid_col.d.ts`
- `...\ets\component\common.d.ts`（V2 装饰器、`@Env`、`geometryTransition`、`expandSafeArea`、焦点/按键）
- `...\ets\component\enums.d.ts`（`WidthBreakpoint`/`HeightBreakpoint`）
- `...\ets\component\xcomponent.d.ts`
- `...\ets\component\sidebar.d.ts`
- `...\ets\api\@ohos.window.d.ts`
- `...\ets\api\@ohos.display.d.ts`
- `...\ets\api\@ohos.arkui.UIContext.d.ts`
- `...\ets\api\@ohos.arkui.StateManagement.d.ts`
- `...\ets\api\@ohos.arkui.theme.d.ts`
- `...\ets\api\@ohos.arkui.advanced.FoldSplitContainer.d.ets`
- `...\ets\api\@ohos.arkui.advanced.MultiNavigation.d.ets`
- `...\ets\api\@ohos.arkui.components.ContainerReader.d.ts`
- `...\ets\api\@ohos.data.relationalStore.d.ts`
- `...\ets\api\@ohos.data.preferences.d.ts`
- `...\ets\api\@ohos.security.asset.d.ts`
- `...\ets\api\@ohos.data.unifiedDataChannel.d.ts`
- `...\ets\api\@ohos.file.fileuri.d.ts` / `@ohos.fileshare.d.ts`
- `...\ets\api\@ohos.app.appstartup.StartupTask.d.ets` / `StartupConfig.d.ts` / `startupManager.d.ts`
- `...\ets\api\@ohos.app.ability.UIAbility.d.ts` / `AbilityConstant.d.ts` / `wantConstant.d.ts`
- `...\ets\api\application\ApplicationContext.d.ts` / `UIAbilityContext.d.ts`
- `...\ets\api\bundleManager\BundleInfo.d.ts` / `HapModuleInfo.d.ts` / `Skill.d.ts`
- `...\ets\api\@ohos.deviceInfo.d.ts`
- `...\ets\api\@ohos.data.uniformTypeDescriptor.d.ts`
- `E:\Program Files\Huawei\DevEco Studio\sdk\default\hms\ets\api\@hms.hds.hdsBaseComponent.d.ets`
- `E:\Program Files\Huawei\DevEco Studio\sdk\default\hms\ets\kits\@kit.UIDesignKit.d.ts`
- `E:\Program Files\Huawei\DevEco Studio\sdk\default\hms\ets\api\@hms.collaboration.systemShare.d.ts`
- `E:\Program Files\Huawei\DevEco Studio\sdk\default\openharmony\toolchains\modulecheck\module.json` / `appStartupInner.json`
- `E:\Program Files\Huawei\DevEco Studio\sdk\default\openharmony\toolchains\lib\PermissionDefinitions.json`

### 10.2 SDK 注释中的官方 docroot 指引

- `docroot://ui/arkts-layout-development-grid-layout.md#breakpoints`
- `docroot://ui/state-management/arkts-new-appstoragev2.md`
- `docroot://ui/state-management/arkts-new-persistencev2.md`
- `docroot://ui/state-management/arkts-new-observedV2-and-trace.md`
- `docroot://application-models/ability-recover-guideline.md`
- `docroot://application-models/uiability-launch-type.md`
- `docroot://quick-start/multiInstance.md`
- `docroot://quick-start/module-configuration-file.md#devicetypes`
- `docroot://application-models/subscribe-system-environment-variable-changes.md`
- `docroot://ui/arkts-common-events-focus-event.md`
- `docroot://reference/apis-arkui/arkui-ts/ts-basic-components-navigation.md`
- `docroot://database/data-persistence-by-preferences.md`
- `docroot://reference/apis-ability-kit/js-apis-app-ability-wantConstant.md`
- `docroot://file-management/app-sandbox-directory.md`

### 10.3 社区来源

- 本轮未采用社区文章作为结论依据；如后续补充，必须标注 URL/作者/日期，并与 SDK 26 对照后再写入。所有未在本机 SDK 确认的结论均标“待验证”。
