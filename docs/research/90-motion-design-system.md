# 90 动效设计系统（Motion Design System）

> 版本: v1.1（独立审核修订）
> 更新: 2026-11-10
> 状态: Phase R 研究稿；两轮自检 + 红队 30 条 + 本轮独立审核；条件通过（V-07 定时器/spring 口径本轮修订，D 未验收）
> 所属: HyPlayer Phase R 研究文档
> 覆盖功能 ID: V-01 ~ V-08（8 个主责 ID）；另含跨域协同规格，覆盖 01~13 域文档中的相关 ID
> 适用基线: HarmonyOS 6.0+（compatibleSdkVersion 20，targetSdkVersion 26），使用本机 SDK API 26.0.0.105 编译；phone / tablet / 折叠 / 2in1；TV 仅 M3
> 证据来源: 本机 SDK `E:\Program Files\Huawei\DevEco Studio\sdk\default\openharmony\ets`（API 26.0.0.105）与 `hms`（API 26）d.ts 原文；官方在线文档未逐页抓取，无法确认处标“待验证”
> 验收口径: E=模拟器可验收，D=需真机，C=能力依赖；无真机，所有 D/C 项一律“未验收”
> 协同: 01（状态机/Surface/首帧/缓冲）、02（格式/HDR/错误）、03（时钟/VSync/帧率）、04（音量/倍速/音频焦点）、05（字幕叠层/ASS）、06（OSD/手势/触觉）、07（媒体库/海报墙/列表）、08（网络/缓冲/重连）、09（PiP/投屏/后台）、10（Navigation/HDS/断点/迷你宿主）、11（隐私锁/DRM/安全）、12（构建/特性开关/API 门控）、13（无障碍/减少动效/测试矩阵）

## 0. 结论摘要（先读）

### 0.1 十八条硬结论

1. **90 是动效 token 的唯一事实源**。06 的 4.4、10 的 G-21/G-24、07 的 L-16、04/05/08/11 的面板/手势数值都以本文 token 为准；域文档的局部数值是“场景覆盖值”，必须在表中登记，不得各自新增曲线族。V-01。
2. **M1 门禁只覆盖 V-01~V-05**。V-06 页面转场、V-07 迷你→全屏、V-08 列表/海报墙/播放列表按 inventory 为 P1·M2；M1 使用系统默认转场、硬切/淡入、基础列表，不把 M2 动效写成 M1 承诺。V-06/V-07/V-08。
3. **播放态禁止重特效**。视频播放中不得使用 `backgroundEffect`/实时 blur、`hdsMaterial`/`uiMaterial`、粒子/点光源/流光、`motionBlur`、共享元素大位移；只允许 opacity/translate/scale 的小幅动画与纯色 scrim。V-02/V-03/V-13 协同。
4. **完整动效基线**：`motion.fast` 120ms、`motion.normal` 200ms、`motion.exit` 150ms、`motion.panel` 300ms、`motion.sheet` 250ms、`motion.sheetLarge` 320ms、`motion.page` 300ms；标准曲线 `cubicBezier(0.2, 0, 0, 1)`，退出曲线 `cubicBezier(0.4, 0, 1, 1)`。V-01。
5. **弹簧基线**：`springMotion(response: 0.35, dampingFraction: 0.86, overlapDuration: 0)`；`duration` 对 spring 曲线无效，不得同时写“320ms + spring”并期待 320ms。V-01。
6. **减少动效有系统源与应用源**。API 23+ 用 `accessibility.isAnimationReduceEnabledSync()` 与 `onAnimationReduceStateChange()`；API 20 用应用内“完整/减少/关闭”开关；可 best-effort 读 `settings.display.ANIMATOR_DURATION_SCALE`（@7，@deprecated 21，读取可能受限，待验证）。系统“减少”不得被应用覆盖为“完整”。V-02/T-04。
7. **OSD 显隐基线**：显示 200ms 淡入 + 8vp 上移；隐藏 150ms 淡出；scrim 0→55%；播放 3s、暂停 5s 自动隐藏；面板/错误/锁定/拖动/读屏开启时不自动隐藏。V-03/G-01。
8. **手势 HUD 基线**：淡入 120ms、淡出 80ms；seek 每 5s 目标变化一次 `haptic.clock.timer`；亮度/音量到边界一次 `haptic.effect.hard`；长按倍速开始/结束各一次 `haptic.effect.soft`；禁止每帧触觉。V-04/G-04/G-05/P-05/G-19。
9. **加载基线**：初始 loading 延迟 200ms 显示；rebuffer 延迟 300ms 显示；spinner 1000ms 线性；错误行内 150ms、错误卡 200ms、整页错误 250ms；减少动效时 spinner 改静态文字/点。V-05/G-02/G-15。
10. **页面转场基线**：Navigation push 300ms、pop 250ms；替换 200ms 交叉淡入；交互式返回必须支持进度更新、取消、完成与 1000ms 超时；HdsNavigation 只是增强，标准 Navigation 永远可用。V-06/G-21。
11. **迷你→全屏不是“把 XComponent 做 geometryTransition”**。根 SurfaceHost 常驻，mini/full 是同一 Surface 的两种布局；共享元素只作用于占位容器/冻结帧快照，真实 Surface 用 `setXComponentSurfaceRect` 分批更新；目标 mini→full 320ms、full→mini 280ms、黑帧 ≤1 帧。该路径 D 未验收。V-07/G-24/K-04。
12. **PiP/投屏转场由系统负责**。应用不做自定义 Surface 淡入淡出、不做伪 PiP 转场；投屏用 200ms banner；进入 PiP 前 100ms 隐藏 OSD。V-06/V-07/C-09/C-10/C-05。
13. **列表/海报墙只在首屏做进入动画**。滚动不逐项动画；卡片进入 150ms 淡入 + 4vp 上移，最多 6 行 stagger（20ms/行）；播放列表拖拽/删除 200ms；1 万条库不得逐项建节点；同屏并行动画 ≤8 个。V-08/L-15/L-16/G-16。
14. **触觉是“确认”不是“装饰”**。只对播放/暂停、锁定/解锁、设 A/B、书签、切集、seek 每 5s、边界、成功/失败使用；≤10 次/min；去抖 80ms；队列最多 1 个；模拟器无马达时 no-op。V-04/G-19。
15. **默认不做 UI 音效**。SDK 26 未发现 `@ohos.multimedia.soundPool`；M1 不做点击音效，避免与媒体音频/音频焦点冲突；后续如做，必须用低音量、通知类流、播放中禁用，标“待验证”。V-04/G-19/A-04。
16. **版本门控**：API 20 不可用 `isAnimationReduceEnabledSync`（@23）、`hdsMaterial`（@23）、`HdsAnimationMode`（@23）、`uiMaterial`/`ImmersiveMaterial`（@26）；`HdsNavigation`（@18）、`HdsTabs`（@20）、`hdsEffect`（@20）可用但受 HMS/设备限制；禁止静态 import 高版本符号。V-01~V-08。
17. **性能预算**：OSD 显隐总预算 ≤4ms/帧（布局/绘制/动画合计，不是重效果预算）、HUD ≤2ms/次更新、页面转场 60fps、mini/full 60fps（120Hz 设备能力依赖）、列表滚动 60fps/掉帧 <1%、触觉 ≤10 次/min；所有绝对数值在真机上 D 未验收，模拟器只做相对回归。V-01~V-08/T-11。
18. **不承诺**：不承诺 120fps、geometryTransition 直接作用于 XComponent、视频上实时 blur、API 20 有系统“减少动效”、所有设备触觉一致、所有页面 300ms 精确、无黑帧。全部写入 claims matrix。V-02/V-03/V-06/V-07。

### 0.2 动效模式总表

| 模式 | 触发 | 页面转场 | OSD | HUD | 列表/卡片 | blur/材质/光效 | spring | 触觉 | 帧率目标 |
|---|---|---|---|---|---|---|---|---|---|
| Full（浏览态） | 无视频播放、系统未减少 | 300/250ms | 200/150ms | 120/80ms | 首屏 150ms，stagger 20ms×6 | 面板可用 `hdsMaterial`/`uiMaterial`（能力依赖） | 允许 | 允许 | 60/120 能力依赖 |
| Playback（播放态） | `Playing/Buffering/Seeking/Paused` | 仅进/出播放器，300/250ms；不做列表转场 | 200/150ms | 120/80ms | 不逐项动画 | 禁止实时 blur/材质/粒子/motionBlur | 仅 mini/full | 允许确认类 | OSD/HUD 60；hero 120 能力依赖 |
| Reduced（减少） | 系统减少或应用“减少” | 100ms 淡入/0ms 直切 | 100ms opacity | 80ms 或 0ms | 0ms | 禁止 | 禁止 | 保留确认类 | 60 上限 |
| Off（关闭） | 应用“关闭” | 0ms | 0ms | 0ms | 0ms | 禁止 | 禁止 | 保留确认类（可关） | 60 |
| LowEnd（低端） | T-12 分级/热节流 | 150ms 淡入 | 100ms | 80ms | 仅首屏 | 禁止 | 禁止 | 允许 | 60 |
| TV（M3） | TV 形态 | 150ms 焦点/淡入 | 150ms | N/A | 150ms 焦点 | 禁止 | 禁止 | 可选 | 60 |

- `Paused` 且视频画面可见按 91 `REDUCED`：只允许静态边框/静态阴影 ≤elev.1，无 spring/blur/材质/光效/动态阴影；`Preparing/Playing/Buffering/Seeking` 才是无条件 `OFF` 的 P0 播放态，且不按页面类型收窄。

### 0.3 明确不承诺（写入 claims matrix）

- 不承诺“所有设备 120Hz 动画”；120fps 只在 `display.supportedRefreshRates` 含 120 且设备分级非低端时尝试。
- 不承诺 `geometryTransition` 直接对 `XComponent`/SURFACE 生效；只承诺占位容器/快照路径，且 D 未验收。
- 不承诺 `backdropBlur`/`backgroundEffect` 能采样视频 Surface；可读性以 scrim 为准。
- 不承诺 API 20 有系统“减少动效”；只有应用开关。
- 不承诺 HDS/材质在非 HMS、API 20、TV 上可用。
- 不承诺所有设备触觉效果一致；不支持则 no-op。
- 不承诺 M1 有页面转场/共享元素/海报墙/播放列表拖拽动效（V-06~V-08 为 M2）。
- 不承诺“无黑帧”；V-07 目标是黑帧 ≤1 帧，D 未验收。
- 不承诺 M1 有 UI 音效。
- 不承诺动效不产生功耗；播放态以省电优先。

### 0.4 术语与单位

- **vp/ms/fps**：除特别注明外，位移单位 vp、时长 ms、帧率 fps；`setXComponentSurfaceRect` 使用 px，必须 `vp2px` 转换。
- **E/D/C**：沿用 README 与 00 inventory；本文所有 D/C 项当前均“未验收”。
- **Owner**：该规格的主责功能 ID；**Related**：必须协同的功能 ID。
- **播放态**：`PlayerUiState ∈ {Preparing, Buffering, Playing, Paused, Seeking, Completed, Error, Locked, Casting, PiP}` 中除 `Completed` 外的活动播放状态；浏览态为其余。
- **重特效**：实时 blur/材质、粒子/点光源/流光、`motionBlur`、大面积共享元素位移、逐帧滤镜。

## 1. 动效架构与总则

### 1.1 三层架构

```
MotionTokens（纯常量：时长/曲线/spring/位移/透明度/触觉 ID）
   ↓
MotionPolicy（有效模式：Full/Playback/Reduced/Off/LowEnd/TV + 设备/热/读屏/播放态）
   ↓
MotionEngine（UIContext.animateTo / keyframeAnimateTo / 组件 transition / geometryTransition 编排）
   ↓
Feature（V-03 OSD、V-04 HUD、V-05 loading、V-06 page、V-07 mini/full、V-08 lists）
```

- **Token 层不读状态、不做 I/O**；`ICurve` 在模块初始化时创建并缓存，禁止每帧 `curves.springMotion()` 新对象。V-01。
- **Policy 层只回答“用哪个 token 或是否降级”**；优先级固定为：系统减少 > 应用关闭 > 应用减少 > 播放态 > 低端/热节流 > 浏览态。V-02/T-12。
- **Engine 层统一封装 `UIContext.animateTo`**，禁止使用全局 `animateTo`（@since 7，@deprecated 18；`UIContext.animateTo` @10）。State V2 场景必须用 `UIContext` 版本，避免 `animateTo` 失效。V-01。
- **Feature 层不得自造时长/曲线**；域文档的局部数值必须在 §1.5 登记为覆盖值。V-01~V-08。

**动效层级（z-order）**

| 层 | 内容 | 动效 owner | 播放态限制 |
|---:|---|---|---|
| 0 | 视频 Surface | V-07 rect，不做内容动画 | 不重建、不 blur |
| 1 | 字幕层（05） | 05/S-01 cue 80ms；不随 OSD 淡出 | 无 UI 重特效 |
| 2 | 手势层（透明） | 无视觉；只把事件交给 V-04 | 不拦截面板 |
| 3 | OSD/HUD | V-03/V-04；opacity/translate | 60fps；无 blur |
| 4 | 面板/Sheet/队列 | V-06/V-08；250/300ms | 无 blur/材质/阴影叠层 |
| 5 | 全局对话框/toast/错误整页 | V-05；200/250ms | 无重特效 |
| 6 | 系统 UI（PiP/投屏/锁屏） | 系统负责；应用不自定义 | 系统转场 |

### 1.2 动效状态机与打断规则

| 场景 | 规则 |
|---|---|
| 新动画覆盖旧动画 | 同一属性只保留一个 owner；新动画从当前呈现值开始，禁止先归零 |
| 反向操作 | 从当前进度反向，不重播入场；OSD/HUD/面板/页面均适用 |
| 页面返回中途取消 | 交互式转场 `cancelTransition()`，路由栈回到原状态；非交互式不可取消 |
| 播放状态突变 | `Error/Locked/Casting/PiP` 立即取消装饰动画；只保留 100ms 淡入 |
| 后台/前台 | `onPageHide` 取消 OSD timer 与无限循环；回前台不自动重播入场 |
| 旋转/折叠/多窗 | 先隐藏 OSD（100ms），布局变化本身 0ms；不跨铰链做共享元素 |
| 减少动效切换 | 立即生效；正在运行的动画在下一帧跳到终态（duration 0） |

### 1.3 并发与预算上限

| 资源 | 上限 | 说明 |
|---|---:|---|
| 全屏转场 | 1 | 页面 push/pop、mini/full 二选一 |
| OSD 动画 | 1 | 顶部/底部作为同一组，不允许分别 spring |
| HUD 动画 | 1 | seek/亮度/音量/倍速同一时刻只显示一个 |
| 列表项并行动画 | 8 | 超过则只做透明度/直接更新 |
| spring 动画 | 2 | OSD/HUD/面板不用 spring；仅 hero/缩放回弹（`motion.spring`/`motion.spring.snappy`） |
| 快照 | 1 | mini/full 一次；≤4MB（缩放后） |
| 刷新率切换 | ≤0.5 次/s | 不允许每个动画都改 `expectedFrameRateRange` |
| 触觉 | ≤10 次/min；去抖 80ms | 队列最多 1，旧请求丢弃 |
| 重特效 | 播放态 0 | 浏览态按设备分级开启 |

### 1.4 关键 API 总览（本机 SDK 26 已核对）

| 能力 | API | @since | 权限 | 备注 |
|---|---|---|---:|---|
| 显式动画 | `UIContext.animateTo(AnimateParam, event)` | 10 | 无 | 全局 `animateTo` @7，@deprecated 18 |
| 立即派发 | `UIContext.animateToImmediately` | 12 | 无 | 避免动画宿主上下文丢失 |
| 关键帧 | `UIContext.keyframeAnimateTo` | 11 | 无 | 多段关键帧 |
| 属性动画 | `CommonMethod.animation(AnimateParam)` | 7 | 无 | 不适用于 `attributeModifier` 的某些场景 |
| 组件转场 | `transition(TransitionEffect)` | 7/10 | 无 | `TransitionEffect` @10；带 onFinish @12 |
| 贝塞尔 | `curves.cubicBezierCurve(x1,y1,x2,y2)` | 9 | 无 | 返回 `ICurve` |
| 弹簧 | `curves.springMotion(response,dampingFraction,overlapDuration)` | 9 | 无 | duration 无效 |
| 响应弹簧 | `curves.responsiveSpringMotion(...)` | 9 | 无 | 建议保留默认参数 |
| 物理弹簧 | `curves.springCurve(velocity,mass,stiffness,damping)` | 9 | 无 | 与 springMotion 二选一 |
| 插值弹簧 | `curves.interpolatingSpring(...)` | 10 | 无 | 与 springMotion 二选一 |
| 期望帧率 | `AnimateParam.expectedFrameRateRange` | 11 | 无 | `{min,max,expected}` |
| 帧回调 | `@ohos.graphics.displaySync` | 11 | 无 | UI/预览，不驱动 AVPlayer |
| 共享元素 | `geometryTransition(id, options?)` | 7/11 | 无 | 一个 id 只绑定两个组件；`follow` @11 |
| 导航自定义转场 | `Navigation.customNavContentTransition` | 11 | 无 | 返回 `NavigationAnimatedTransition`；交互字段 @12 |
| 目的地自定义转场 | `NavDestination.customTransition` | 15 | 无 | `NavDestinationTransition.curve` 只接受 `Curve` |
| 系统转场类型 | `NavDestination.systemTransition` | 14 | 无 | FADE/EXPLODE/SLIDE_RIGHT @15 |
| HDS 导航 | `HdsNavigation.customNavContentTransition` | 20 | 无 | HMS/设备门控；标准 Navigation 回退 |
| 减少动效 | `accessibility.isAnimationReduceEnabledSync` | 23 | 无 | API 20 无；监听 @23 |
| 减少动效监听 | `accessibility.onAnimationReduceStateChange` | 23 | 无 | 命名函数；必须 `off` 防泄漏/崩溃 |
| 实时模糊 | `backgroundEffect(options)` | 11 | 无 | 每帧渲染，高开销；播放态禁用 |
| 模糊样式 | `backgroundBlurStyle(BlurStyle, options?)` | 9 | 无 | `COMPONENT_*` @11；`policy` @14 |
| 组件模糊 | `blur(radius)` | 7 | 无 | 静态/低成本优先 |
| 运动模糊 | `motionBlur(MotionBlurOptions)` | 12 | 无 | 必须配合 `onFinish`；radius 初始 0 |
| 渲染组 | `renderGroup(true)` | 10 | 无 | 降低大量动画组件的卡顿 |
| 组件快照 | `componentSnapshot.getSync(id, options?)` | 12 | 无 | `SnapshotOptions.scale` @12 |
| Surface 取帧 | `image.createPixelMapFromSurface(surfaceId, region)` | 11 | 无 | 视频/相机流优先；DRM 受限 |
| Surface rect | `XComponentController.setXComponentSurfaceRect` | 12 | 无 | 单位 px；offset 相对 XComponent |
| 振动 | `vibrator.startVibration(effect, attribute)` | 9 | `ohos.permission.VIBRATE`（system_grant/normal @7） | 错误 201/401/801/14600101 |
| 触觉 preset | `vibrator.HapticFeedback` | 12 | 同上 | soft/hard/sharp/notice.* |
| 触觉支持 | `vibrator.isSupportEffectSync` | 12 | 同上 | 启动时缓存 |
| 刷新率枚举 | `display.supportedRefreshRates` | 20 | 无 | 可选字段；部分设备无 |
| 热等级 | `@ohos.thermal` | 8 | 无 | 降级依据 |
| 性能打点 | `@ohos.hiTraceMeter` | 8 | 无 | span 名 `HP.motion.*` |
| 性能测试 | `@ohos.test.PerfTest` | 20 | 无（测试构建） | 页面切换/列表 FPS |

### 1.5 与 13 个域文档的接口矩阵

| 域文档 | 90 提供给该域的动效规格 | 该域反哺 90 的硬约束 | 关键 ID |
|---|---|---|---|
| 01-playback-engine | 首帧前占位、首帧 120ms 淡入、初始 loading 200ms、rebuffer 300ms、错误卡 200ms、SurfaceLoss 120ms 淡入、引擎切换 200ms 淡出/淡入 | 首帧以 `startRenderFrame` 为准；`prepared` 到首帧空窗必须 loading；Surface 重建不得显示旧帧；禁止在播放路径用 blur | K-01/K-02/K-03/K-04/K-05/K-06/K-10/K-11/K-13/K-14 |
| 02-formats-codecs | 不支持格式错误卡 200ms、HDR/SDR 硬切 1 帧、能力探测不显示假进度、全景进出 300ms | HDR/SDR 切换不得做亮度渐变；DV/HDR10+ 徽标静态；探测过程无动画 | K-18~K-29 |
| 03-video-render-sync | UI 动画帧率/掉帧预算、`expectedFrameRateRange` 使用规则、OSD 动画期间允许 60/120 但不改视频时钟 | Engine A 不用 DisplaySoloist 驱动视频；刷新率切换 ≤0.5 次/s；24p cadence 由渲染层决定；UI 动画不改变 AudioClock | K-30~K-35 |
| 04-audio | 音轨/音频面板 250ms sheet、音量/倍速 HUD、路由切换 toast 200ms、中断暂停 OSD 200ms | 音量手势默认应用增益；音调/倍速失败要回读实际值；播放中调整不遮挡视频 >2s；无 UI 音效 | A-01~A-14 |
| 05-subtitles | 字幕面板 250ms、cue 切换 80ms（05 主责）、副字幕 150ms、字幕层不随 OSD 淡出 | cue 默认无动画；ASS `\fad` 100–300ms；减少动效关闭 `\fad`；字幕位置变化 150ms；播放态禁用模糊/光效 | S-01~S-17 |
| 06-player-ui-gestures | 全部 OSD/HUD/面板/触觉 token；OSD 3s/5s；HUD 120/80；锁定/解锁 150ms；列表/面板 300ms | 四层 Stack；手势仲裁先判轴；控件 `HitTestMode.Block`；读屏不自动隐藏；减少动效 0ms | P-01~P-18、G-01~G-20 |
| 07-media-library-files | 海报卡 150ms + 4vp、stagger 20ms×6、封面 crossfade 150ms、列表插入/删除 200ms、骨架 1200ms | 滚动不做逐项动画；1 万条分页/`cachedCount`；单张封面解码 ≤6ms；低端关闭 crossfade | L-01~L-21 |
| 08-network-sources | URL 大 sheet 320ms、重连倒计时 300ms、断网 banner 250ms、认证失败 shake 180ms、目录 skeleton 1200ms | 弱网错误由 06 错误态统一；不伪造进度；重连成功 200ms 淡出；敏感 header 无动画 | N-01~N-18 |
| 09-cast-background-pip | PiP 系统转场不接管、投屏 banner 200ms、投屏按钮 150ms、后台/息屏无装饰动画 | 投屏必须 mediaUri+LAN 代理；PiP 使用当前页 XComponent；不做自定义 Surface 淡入淡出；DRM 禁投屏/截图 | C-01~C-18 |
| 10-app-shell-adaptive | Navigation 300/250ms、Tab 250ms、mini/full 320/280ms、断点/折叠 0ms、HDS 增强门控 | 根 Surface 常驻；mini/full 只改 rect；HDS 不是唯一路径；多窗口/折叠先重排后动画 | G-21~G-27、C-17~C-18 |
| 11-security-privacy | 隐私锁 200ms 遮罩、无内容 crossfade、PIN 错误 240ms shake、外部打开确认 250ms、错误卡不泄露凭据 | 隐私锁不得显示上一帧；DRM/secure 禁快照；日志不含 URL/token；分享/深链确认不可动画跳过 | X-01~X-14 |
| 12-build-native | 动效 feature flag、API 门控静态扫描、`.so` 懒加载不得阻塞首帧动画 | 禁止静态 import @23/@26 符号；HDS/Native 模块不进入首屏关键路径；Release 关闭 debug 打点 | K-36~K-40 |
| 13-testing-accessibility-i18n | 减少动效/大字体/高对比/读屏测试用例；E/D/C 证据；性能工具/命令 | 系统减少动效 @23；API 20 应用开关；字体 3.2x；RTL 镜像；掉帧/触觉/120Hz 真机 D | T-01~T-15 |

> 结论：90 不是“通用原则”，而是上述 13 个域文档的动效参数、失败路径、测试证据的共同契约。任何域文档新增动效数值，必须回填 §1.6 的覆盖登记。

### 1.6 域文档覆盖值登记（避免 token 分叉）

| 场景 | 数值 | 归属域 | 与 90 的关系 |
|---|---|---|---|
| OSD 显示/隐藏 | 200ms/150ms，8vp | 06/G-01 | 等于 `motion.normal`/`motion.exit` |
| 面板（完整/队列/信息） | 300ms `motion.standard` | 06/G-16/G-14、07/L-12 | 等于 `motion.panel`；**不再写 spring** |
| 弹簧基线（最终值） | `springMotion(0.35, 0.86, 0)` | 90/06/91/92/93/94 | 唯一值；spring 不写 duration；0.85 禁止 |
| 按压/拖拽/吸附回弹 | `motion.spring.snappy`（`springMotion(0.28, 0.82, 0)`） | 05/S-09、06/P-02、07/L-10/L-11/L-12 | 登记为 token；不写 duration；不得自造 `springMotion(0.3,0.6)` 等参数 |
| 紧凑 sheet（音轨/字幕/章节） | 250ms | 04/A-01、05/S-06、06/P-09 | 等于 `motion.sheet` |
| 大 sheet（添加 URL） | 320ms | 08/N-05 | 等于 `motion.sheetLarge` |
| 错误行内/卡/整页 | 150/200/250ms | 01/K-10、02/K-25、06/G-15 | 等于 `motion.error.inline/card/page` |
| 初始 loading/rebuffer | 200ms/300ms | 01/K-01、06/G-02 | 等于 `motion.loadingDelay`/`motion.rebufferDelay` |
| 字幕 cue | 80ms opacity | 05/S-01 | 05 主责；90 只提供减少动效开关 |
| 副字幕开关 | 150ms | 05/S-10 | 等于 `motion.exit` |
| 音频路由 toast | 200ms | 04/A-05 | 等于 `motion.normal` |
| 隐私锁 | 200ms 遮罩 | 11/X-03 | 等于 `motion.normal`，无内容 crossfade |
| 海报卡进入 | 150ms + 4vp | 07/L-16 | 等于 `motion.exit` + `motion.translate.card` |
| URL 校验失败 shake | 180ms | 08/N-05 | 域内覆盖，登记为非 token 的错误反馈 |
| PIN 错误 shake | 240ms，3 次，4vp | 11/X-03 | 域内覆盖，减少动效只保留颜色/文案 |
| mini→full / full→mini | 目标 320ms / 280ms（`motion.spring`，不写 duration；仅监控目标） | 10/G-24 | 等于 `motion.hero`/`motion.heroExit`；完成以 `onFinish`/geometryTransition 回调为准 |
| Navigation 默认 | 约 300ms | 10/G-21 | 等于 `motion.page`；以自定义转场为准 |
| Tab 切换 | 250ms | 10/G-21 | 等于 `motion.sheet` 的时长，但用标准曲线 |
| 08 设备卡片 stagger | 80ms | 08/N-10 | 域内覆盖，仅浏览态、≤8 项 |
| 04 EQ 曲线 | 200ms | 04/A-07 | 域内覆盖，仅设置页、非播放态 |

## 2. V-01 动效 Token（时长/曲线/spring）

- **优先级 / 里程碑**: P0 · M1-C
- **验收等级**: E（token 常量、映射、单元测试）；D（真机手感/帧率）；C（120Hz/材质/触觉能力）
- **Owner**: V-01；**Related**: V-02~V-08、06/G-01~G-19、10/G-21/G-24、07/L-16、13/T-04/T-11/T-12

### 2.1 用户行为

用户不直接“看见 token”，但会感知为：同类操作时长一致、页面不忽快忽慢、播放态不出现廉价弹跳、减少动效后立即安静、低端设备不因动画卡顿。Token 变化必须通过设置页“动效”开关体现，不允许单个页面私自变慢/变快。

### 2.2 Token 定义

#### 2.2.1 时长

| Token | 值 | 用途 | Owner/Related |
|---|---:|---|---|
| `motion.instant` | 0ms | Off/减少动效直切、取消动画 | V-02 |
| `motion.micro` | 80ms | HUD 淡出、副字幕关闭、按压回弹结束 | V-04、05/S-10 |
| `motion.fast` | 120ms | 图标反馈、HUD 淡入、按压 scale、播放/暂停切换 | V-03/V-04、06/P-01 |
| `motion.exit` | 150ms | OSD 淡出、卡片进入、副字幕开关、投屏按钮回退 | V-03/V-08、06/G-01 |
| `motion.normal` | 200ms | OSD 淡入、列表插入/删除、音频路由 toast、隐私锁 | V-03/V-08、11/X-03 |
| `motion.sheet` | 250ms | 紧凑底部 sheet（音轨/字幕/章节/音频） | 04/A-01、05/S-06、06/P-09 |
| `motion.page` | 300ms | Navigation push、完整面板、结束卡 | V-06、06/P-11 |
| `motion.pageExit` | 250ms | Navigation pop | V-06 |
| `motion.panel` | 300ms / `motion.standard` | 队列/信息/设置面板；不写 spring | V-06/V-08、06/G-16 |
| `motion.sheetLarge` | 320ms | 添加 URL 大 sheet | 08/N-05 |
| `motion.hero` | 320ms | mini→full | V-07 |
| `motion.heroExit` | 280ms | full→mini | V-07 |
| `motion.loadingDelay` | 200ms | 初始 loading 延迟显示 | V-05、01/K-01 |
| `motion.rebufferDelay` | 300ms | rebuffer 延迟显示 | V-05、06/G-02 |
| `motion.minVisible` | 300ms | loading/buffer 最短可见，避免闪烁 | V-05 |
| `motion.toastHold` | 2000ms | toast 停留 | V-05、06/G-15 |
| `motion.spinner` | 1000ms/loop | spinner 线性循环 | V-05 |
| `motion.skeleton` | 1200ms/loop | 骨架屏脉冲 | V-05、07/L-15 |
| `motion.error.inline` | 150ms | 行内错误/按钮失败 | V-05、01/K-10 |
| `motion.error.card` | 200ms | 错误卡 | V-05、06/G-15 |
| `motion.error.page` | 250ms | 整页错误 | V-05、06/G-15 |
| `motion.stagger.card` | 20ms/行，最多 6 行 | 首屏卡片进入 | V-08、07/L-16 |
| `motion.stagger.device` | 80ms，最多 8 项 | 局域网设备卡片 | 08/N-10 |

> 规则：同一交互的进入/退出不得使用相同曲线方向；退出必须比进入短（150 vs 200、250 vs 300）。`motion.page` 只用于完整页面，不用于 HUD。

#### 2.2.2 曲线

| Token | 值 | 用途 | 说明 |
|---|---|---|---|
| `motion.standard` | `cubicBezier(0.2, 0, 0, 1)` | OSD、HUD、卡片、面板、页面 | 06 既有基线；快出慢停 |
| `motion.enter` | `cubicBezier(0, 0, 0, 1)` | 从外部进入、展开 | 减速进入 |
| `motion.exit` | `cubicBezier(0.4, 0, 1, 1)` | OSD/HUD/面板退出 | 加速离开 |
| `motion.emphasized` | `cubicBezier(0.2, 0, 0, 1)` + 300–400ms | hero/大面板 | 与 standard 同形，靠时长表达 |
| `motion.linear` | `Curve.Linear` | spinner、进度、倒计时环 | 不得用于 OSD/HUD |
| `motion.spring` | `springMotion(0.35, 0.86, 0)` | 缩放回弹、mini/full/hero | duration 无效 |
| `motion.spring.snappy` | `springMotion(0.28, 0.82, 0)` | 按压回弹、拖拽吸附 | 短响应 |
| `motion.spring.gentle` | `springMotion(0.45, 0.90, 0)` | 浏览态大卡片/封面展开 | 柔和 |
| `motion.spring.expressive` | `springMotion(0.40, 0.75, 0.10)` | 仅浏览态 hero，不得播放态 | 有轻微回弹 |

- 面板统一使用 `motion.panel`（300ms + `motion.standard`），spring 系列均不用于面板。
- `springMotion` 参数：`response` 秒（默认 0.15）、`dampingFraction` 0–1（默认 0.86）、`overlapDuration` 秒（默认 0.25，<0 取默认）。`duration` 在 `AnimateParam` 中对 spring 曲线无效。
- `springCurve(velocity, mass, stiffness, damping)` 仅用于需要固定物理参数的测试/关键帧；同一页面不得混用 `springMotion` 与 `springCurve`。
- `responsiveSpringMotion` 保留默认参数（0.15/0.86/0.25），只用于跟随手指的轻微回弹；不得用于全屏 hero。
- 页面转场若使用 `NavDestinationTransition`，其 `curve` 只接受 `Curve` 枚举，无法直接传 `ICurve`；此时用 `Curve.FastOutSlowIn` 300ms 作为近似，或改用 `NavigationAnimatedTransition` + `animateTo` 精确表达 `motion.standard`。V-06。

#### 2.2.3 位移/透明度/圆角/阴影/材质

| Token | 值 | 用途 |
|---|---|---|
| `motion.translate.osd` | 8vp | OSD 入场从下方 8vp |
| `motion.translate.exit` | 4vp | OSD/HUD 退场 |
| `motion.translate.card` | 4vp | 卡片入场 |
| `motion.translate.page` | 0vp（用页面级 slide） | 页面转场不用组件位移叠加 |
| `motion.scale.press` | 0.97 | 卡片/按钮按压 |
| `motion.scale.icon` | 0.92→1 | 播放/暂停图标 |
| `motion.scale.drag` | 1.02 | 拖拽预览 |
| `motion.scrim.osd` | 0→0.55 | OSD 可读性 |
| `motion.scrim.hud` | 0→0.35 | 手势 HUD |
| `motion.scrim.error` | 0→0.60 | 错误页 |
| `motion.radius.card` | 12vp | 卡片/迷你播放器 |
| `motion.radius.panel` | 16vp | 面板/Sheet |
| `motion.shadow.panel` | 12vp / 20% 黑 | 浏览态面板 |
| `motion.shadow.mini` | 8vp / 18% 黑 | 非播放态迷你播放器 |
| `motion.shadow.drag` | 12vp / 24% 黑 | 拖拽预览 |
| `motion.blur.panel` | `BlurStyle.COMPONENT_THICK` | 仅浏览态、非低端、非播放；播放态 0 |
| `motion.material` | `hdsMaterial` @23 / `uiMaterial` @26 | 仅浏览态设置/详情；播放器禁用 |
| `motion.motionBlur` | radius 0.4，仅浏览态拖拽/hero | 默认关闭；需 `onFinish`；低端/播放态禁用 |
| `motion.light.point` | 0（播放态）；浏览态静态点光源 | `hdsEffect` @20；仅设置/空态；不连续动画 |
| `motion.light.flow` | 禁用（M1） | 流光/P2；91/V-12；播放态禁止 |
| `motion.particle` | 禁用 | 播放态/低端禁止；不作为 M1 卖点 |

- 播放态可读性以 scrim 为准，不以 blur 为准；`backgroundEffect` 官方注释明确“每帧实时渲染、高开销”，不得在视频上使用。V-03/V-13。
- `motionBlur` 必须配合 `AnimateParam.onFinish`，初始 radius=0，锚点与缩放锚点一致；半径建议 <1.0；同一组件不得频繁改半径。V-07/V-08。
- 面板/卡片在播放态不使用阴影，避免 GPU 叠层；迷你播放器圆角 12vp、无播放态阴影。V-07/G-24。

#### 2.2.4 帧率 token

| Token | 值 | 用途 | 降级 |
|---|---:|---|---|
| `motion.fps.osd` | 60 | OSD 显隐 | 低端 60/30；减少动效无 |
| `motion.fps.hud` | 60 | 手势 HUD | 120Hz 设备也 cap 60，避免刷新率抖动 |
| `motion.fps.page` | 60 | 页面转场 | 低端 60；减少动效无 |
| `motion.fps.hero` | 120（能力依赖）/60 | mini/full | `display.supportedRefreshRates` 含 120 且非低端；否则 60 |
| `motion.fps.list` | 60 | 列表/海报墙 | 低端 60；减少动效无 |

- `AnimateParam.expectedFrameRateRange` 只在长动画/hero 上设置一次；不允许每个 OSD/HUD 动画都请求 120；刷新率切换 ≤0.5 次/s。V-01/V-07、03/K-32。
- 视频播放时 OSD 动画允许系统升到 60/120，但动画结束后恢复视频源帧率；Engine A 不受应用控制，不得用 DisplaySoloist 驱动视频。01/03。

### 2.3 实现方案（伪代码，不是业务代码）

```ts
// core_ui/motion/MotionTokens.ets
export class MotionTokens {
  static readonly fast = 120;
  static readonly normal = 200;
  static readonly exit = 150;
  static readonly panel = 300;
  static readonly sheet = 250;
  static readonly page = 300;
  static readonly pageExit = 250;
  static readonly hero = 320;
  static readonly heroExit = 280;
  static readonly standard: ICurve = curves.cubicBezierCurve(0.2, 0, 0, 1);
  static readonly enter: ICurve = curves.cubicBezierCurve(0, 0, 0, 1);
  static readonly leave: ICurve = curves.cubicBezierCurve(0.4, 0, 1, 1);
  static readonly spring: ICurve = curves.springMotion(0.35, 0.86, 0);
  static readonly springSnappy: ICurve = curves.springMotion(0.28, 0.82, 0);
}

// core_ui/motion/MotionEngine.ets
export function runMotion(ctx: UIContext, spec: MotionSpec, event: () => void): void {
  if (spec.mode === MotionMode.Off || spec.mode === MotionMode.Reduced && spec.decorative) {
    event(); // 直接到终态
    return;
  }
  ctx.animateTo({
    duration: spec.duration,
    curve: spec.curve,
    expectedFrameRateRange: spec.frameRateRange,
    onFinish: spec.onFinish
  }, event);
}
```

- `MotionSpec` 由 `MotionPolicy` 生成；`decorative` 标记“纯装饰”，减少动效时直接跳过；确认类反馈（触觉、状态文案）不跳过。V-02。
- `ICurve` 静态缓存；`MotionSpec` 对象复用，禁止每帧 new。V-01。
- 组件级 `animation()` 只用于持续属性变化；一次性状态变化用 `animateTo`。V-01。
- 页面转场优先 `NavigationAnimatedTransition`；HDS 可用时用 `HdsNavigation.customNavContentTransition`；标准 Navigation 始终回退。V-06。

### 2.4 HarmonyOS API

| API | @since | 权限 | 设备/限制 |
|---|---:|---|---|
| `curves.cubicBezierCurve` | 9 | 无 | 全设备 |
| `curves.springMotion` | 9 | 无 | 全设备；duration 无效 |
| `curves.responsiveSpringMotion` | 9 | 无 | 全设备 |
| `curves.springCurve` | 9 | 无 | 全设备 |
| `curves.interpolatingSpring` | 10 | 无 | 全设备 |
| `UIContext.animateTo` | 10 | 无 | 全设备；全局 `animateTo` @7 deprecated 18 |
| `AnimateParam.expectedFrameRateRange` | 11 | 无 | 全设备；范围受设备刷新率限制 |
| `UIContext.animateToImmediately` | 12 | 无 | 全设备 |
| `UIContext.keyframeAnimateTo` | 11 | 无 | 全设备 |
| `CommonMethod.motionBlur` | 12 | 无 | 全设备；GPU 开销；需 onFinish |
| `CommonMethod.renderGroup` | 10 | 无 | 全设备 |

- 无新增权限；不申请传感器/振动之外的任何权限（振动见 V-04）。
- 动画 API 无公开业务错误码；参数错误为 401（按 ArkUI 通用），实际以运行时日志为准。
- TV：仅焦点/透明度动画，不用 spring/材质；2in1：鼠标 hover 120ms，不做窗口 resize 动画。

### 2.5 最佳实践

- 只对 `opacity/translate/scale` 做动画，避免每帧 relayout；列表/面板动画期间固定尺寸，不触发布局测量。V-03/V-08。
- 大量组件同时动画时对容器 `renderGroup(true)`；不要对每个列表项单独 `renderGroup`。V-08。
- 动画期间禁止同步 I/O、DB 查询、图片解码；需要的数据在动画前准备好。V-05/V-06。
- 不要在 `aboutToAppear/aboutToDisappear` 里调用 `animateTo`；页面首帧后再播放。V-06。
- State V2 场景使用 `UIContext.animateTo`；不要在 V2 组件中依赖全局 `animateTo`。V-01。
- 动画结束必须清理 timer/listener；减少动效监听用命名函数并 `off`。V-02。
- 不用“动画掩盖慢”作为性能方案；首帧/seek/加载的真实时延由 01/92 负责。V-05。

### 2.6 最新特性

- API 20：`hdsEffect` @20、`HdsNavigation` 自定义转场 @20、`HdsTabs.animationDuration` @20；仍无系统减少动效。
- API 23：`isAnimationReduceEnabledSync`/`onAnimationReduceStateChange` @23、`hdsMaterial` @23、`HdsAnimationMode` @23、`HdsTabs` 悬浮/迷你栏 @23。
- API 26：`uiMaterial`/`ImmersiveMaterial` @26；`Navigation.configuration` @26 只限制栈大小，不是动效 API；`LoadingProgress` 支持 `WithTheme` @26；未发现新的曲线/时长 token API。
- 结论：动效收益在 API 23/26 主要来自“减少动效”和材质，不是新的动画曲线；不得为了“新特性”引入播放态重特效。V-13/91。

### 2.7 动效/视觉/触觉

本文即 token 规格；V-01 自身无 UI。视觉层级：OSD/HUD 0 层（贴视频），面板 2 层（阴影/材质仅浏览态），对话框系统层；触觉 token 见 §3。

### 2.8 失败/降级

| 失败 | 降级 |
|---|---|
| `animateTo` 不生效/上下文丢失 | 用 `UIContext.animateTo`；仍失败则直接改状态，记录诊断 |
| spring 参数被忽略/时长异常 | 改用 `motion.standard` + 固定 duration |
| 120Hz 请求被拒 | 回 60fps；不重试 |
| `renderGroup` 导致模糊/残影 | 关闭 renderGroup，仅对容器动画 |
| 低端/热节流 | 切 LowEnd：150ms 淡入、无 spring/blur/motionBlur |
| 减少动效监听注册失败 | 用应用开关；记录一次，不崩溃 |

### 2.9 性能预算

| 指标 | 目标 | 方法 | 等级 |
|---|---|---|---|
| token 解析/策略求值 | <0.2ms/次 | 单测/打点 | E |
| 动画首帧延迟 | ≤80ms（输入→首帧） | 240fps 相机/日志 | D |
| OSD 动画 | ≤4ms/帧，60fps | Profiler Frame | D |
| HUD 更新 | ≤2ms/次，60fps | Profiler/打点 | E/D |
| 页面转场 | 60fps，P95 ≤16.7ms | Profiler/相机 | D |
| hero | 60fps（120 能力依赖），黑帧 ≤1 | 录屏/相机 | D |
| 列表滚动 | 60fps，掉帧 <1% | Profiler/PerfTest | D |
| 触觉 | ≤10 次/min | 日志计数 | E |
| 减少动效 CPU | <1% | Profiler | E |

### 2.10 测试与验收

- E：token 常量单测（值、单位、映射）；`MotionPolicy` 六模式表驱动；`animateTo` 封装在模拟器上验证状态到终态；减少动效开关切换；OSD/HUD 时长日志；列表首屏动画；无崩溃。
- D：60/120Hz 真机、低端档、热节流、触觉手感、页面转场丢帧、hero 黑帧、读屏/大字体组合。
- C：HDS/材质/120Hz/触觉效果支持。
- 通过：token 无分叉；同一交互时长偏差 ≤1 帧；减少动效 0ms/100ms；无 ANR/泄漏。D 未验收。

### 2.11 风险/Spike

| 风险 | 级别 | 处置 |
|---|---|---|
| 06/91/92/93 的 `springMotion(0.35,0.85)` 与本文 0.86 不一致 | P1 | 本轮机械统一为 0.86（06/91/92/93/94）；CI 增加 `springMotion(0.35,0.85)` 禁入检查；0.85 不再保留为“场景值”；真机 D 未验收 |
| `duration` 与 spring 混用导致“看起来没生效” | P1 | 代码审查：spring 不写 duration；单测断言 |
| 120Hz 请求导致刷新率抖动/耗电 | P1 | 只在 hero 设置；≤0.5 次/s；D 验证 |
| `motionBlur` 残影/性能 | P2 | 默认关闭；仅浏览态；onFinish 清 0 |
| State V2 `animateTo` 失效 | P1 | 统一 `UIContext.animateTo`；Spike |

## 3. V-02 动效分级（完整/减少/关闭）

- **优先级 / 里程碑**: P0 · M1-C
- **验收等级**: E（应用开关、模式映射、布局）；D（系统减少动效、长辈模式、高对比真机）；C（API 23 能力）
- **Owner**: V-02；**Related**: V-01、T-03/T-04、G-13/G-19、V-09/V-13、T-12、C-17/C-18

### 3.1 用户行为

用户在设置中选择“动效：跟随系统/完整/减少/关闭”。开启系统“减少动画”后，页面转场、OSD 弹入、列表动效降为淡入/直切；播放/暂停、触觉、状态文案仍保留。API 20 设备没有系统开关时，应用开关仍可用。关闭动效后不出现“闪一下再消失”。

### 3.2 模式决策

| 输入 | API/来源 | @since | API 20 可用 | 优先级 |
|---|---|---:|---|---:|
| 系统减少动效 | `accessibility.isAnimationReduceEnabledSync()` | 23 | 否 | 1（最高） |
| 系统减少动效变化 | `accessibility.onAnimationReduceStateChange()` | 23 | 否 | 1 |
| 应用设置 | preferences `appearance.motion`（G-26） | - | 是 | 2 |
| 动画缩放设置 | `settings.display.ANIMATOR_DURATION_SCALE` | 7（deprecated 21） | best-effort | 3（值为 0 视为减少） |
| 播放态 | `PlayerUiState` | - | 是 | 4 |
| 设备分级 | T-12 `DeviceTier` | - | 是 | 5 |
| 热/电量 | `thermal` @8、`batteryInfo` | 8 | 是 | 5 |
| 读屏 | `accessibility.isScreenReaderOpenSync()` | 18 | 是 | 6（影响 OSD 自动隐藏/装饰动画） |
| RTL | 系统布局方向 | - | 是 | 7（镜像转场方向） |

有效模式：

```
if systemReduce == true -> Reduced
else if appMotion == off -> Off
else if appMotion == reduced -> Reduced
else if playerActive -> Playback
else if tier == low || thermal >= WARNING || powerSave -> LowEnd
else -> Full
```

- 系统“减少”不能被应用设置为“完整”；应用只能更保守。V-02/T-04。
- API 20：`isAnimationReduceEnabledSync` 不存在，**不得静态调用**；用 `deviceInfo.sdkApiVersion >= 23` 门控，否则只读应用开关。禁止用 `canIUse` 判断版本（`canIUse` 只查 syscap）。V-02/T-12。
- `ANIMATOR_DURATION_SCALE` 已 @deprecated 21，读取可能受限；只作 best-effort，不作为唯一依据。V-02/T-04。

### 3.3 减少动效映射

| 元素 | Full | Reduced | Off |
|---|---|---|---|
| 页面 push/pop | 300/250ms slide+fade | 100ms opacity 或 0ms | 0ms |
| OSD 显隐 | 200/150ms + 8vp | 100ms opacity，无位移 | 0ms |
| HUD | 120/80ms | 80ms opacity 或 0ms | 0ms |
| 面板 | 300ms `motion.panel`（标准曲线，不写 spring） | 100ms opacity | 0ms |
| 列表插入/删除 | 200ms | 0ms | 0ms |
| 海报卡进入 | 150ms + 4vp + stagger | 0ms | 0ms |
| mini/full | hero 目标 320/280ms（`motion.spring`，不写 duration）/共享元素 | 150ms crossfade | 0ms |
| spinner | 1000ms 线性 | 静态文字/点 | 静态 |
| 骨架屏 | 1200ms 脉冲 | 静态灰块 | 静态 |
| 错误 shake | 180–240ms | 只保留颜色/文案 | 只保留文案 |
| 触觉 | 允许 | 允许（确认类） | 允许（可关） |
| blur/材质/光效 | 浏览态允许 | 禁止 | 禁止 |
| motionBlur | 浏览态可选 | 禁止 | 禁止 |

- “关闭”不是“卸载页面”：状态变化仍即时完成；不得留空白/不可交互。
- 减少动效下 OSD 仍可自动隐藏；读屏开启时不自动隐藏（见 V-03）。V-02/G-13。
- 触觉不因减少动效自动关闭；用户有独立开关；减少动效与触觉是两个维度。V-02/G-19。

### 3.4 实现方案（伪代码）

```ts
export enum MotionMode { Full, Playback, Reduced, Off, LowEnd, TV }

export function resolveMotionMode(env: MotionEnv): MotionMode {
  if (env.systemReduce) return MotionMode.Reduced;
  if (env.appMotion === 'off') return MotionMode.Off;
  if (env.appMotion === 'reduced') return MotionMode.Reduced;
  if (env.playerActive) return MotionMode.Playback;
  if (env.tier === DeviceTier.LOW || env.thermal >= ThermalLevel.WARNING || env.powerSave) {
    return MotionMode.LowEnd;
  }
  return MotionMode.Full;
}

export function isDecorative(spec: MotionSpec): boolean {
  return spec.kind === MotionKind.Decorative;
}
```

- `MotionEnv` 由 Shell 注入；`systemReduce` 通过 API 23 监听更新；API 20 默认 false + 应用开关。V-02。
- `onAnimationReduceStateChange` 必须传命名函数，且在 `aboutToDisappear`/Ability `onDestroy` 调 `offAnimationReduceStateChange`；否则可能内存泄漏/崩溃。V-02。
- 监听失败：记录一次诊断，回退应用开关；不阻断启动。V-02。

### 3.5 HarmonyOS API

| API | @since | 权限 | 说明 |
|---|---:|---|---|
| `accessibility.isAnimationReduceEnabledSync()` | 23 | 无 | 系统“减少动画”同步查询；API 20 不可用 |
| `accessibility.onAnimationReduceStateChange(cb)` | 23 | 无 | 命名函数；变化监听 |
| `accessibility.offAnimationReduceStateChange(cb?)` | 23 | 无 | 必须成对 |
| `accessibility.isScreenReaderOpenSync()` | 18 | 无 | 读屏开启时不自动隐藏 OSD |
| `accessibility.sendAccessibilityEvent` | 9 | 无 | 状态变化播报，不依赖动画 |
| `settings.getValueSync(ctx, display.ANIMATOR_DURATION_SCALE, '1')` | 7（deprecated 21） | 无（读） | best-effort，读取可能受限 |
| `deviceInfo.sdkApiVersion` | 6 | 无 | 版本门控 |
| `thermal.getThermalLevel()` | 8 | 无 | 热节流降级 |
| `display.supportedRefreshRates` | 20 | 无 | 120Hz 能力；可选字段 |

- 无新增权限。
- 设备：phone/tablet/2in1 全支持；TV 仅焦点；模拟器可验应用开关，不可验系统减少动效（D）。
- 错误：`onAnimationReduceStateChange` 无公开业务错误码；监听生命周期错误会导致泄漏/崩溃，按官方注释处理。

### 3.6 最佳实践

- 应用设置默认“跟随系统”；API 20 默认“完整”，但首次启动提示可在设置中减少。V-02。
- 系统减少动效变化即时生效：已运行的无限动画停止；一次性动画下一帧到终态。V-02。
- 减少动效不改变信息层级/可点击区域；按钮仍 48vp，焦点顺序不变。V-02/T-03。
- 不使用“减少动效”掩盖性能问题；低端设备另走 LowEnd。V-02/T-12。
- 读屏 + 大字体 + 高对比 + 减少动效组合必须测试；OSD 在 3.2x 下改为底部可滚动面板。V-02/T-04。
- 不自动播放/循环闪烁；闪烁 <3Hz（WCAG 2.3.1）。V-02/T-04。

### 3.7 最新特性

- API 23（HarmonyOS 6.1）：系统级“减少动画”查询/监听；长辈模式/高对比/简化动画逐步系统化。V-02。
- API 26（HarmonyOS 7）：官方文档提到长辈模式元数据，但本机 SDK 26 modulecheck 未检出 `senior_mode` 键，标“待验证”；不依赖。V-02/T-04。
- HDS/材质不参与减少动效判断；减少动效优先于材质开关。V-02/V-10/V-11。

### 3.8 动效/视觉/触觉

本文即分级规格；减少动效下触觉保留确认类，视觉只保留颜色/文案/焦点框。V-02/G-19。

### 3.9 失败/降级

| 失败 | 降级 |
|---|---|
| API 23 查询抛错 | 应用开关；记录诊断一次 |
| 监听注册失败 | 应用开关；不重试循环 |
| `ANIMATOR_DURATION_SCALE` 读取被拒 | 只用应用开关 |
| 系统设置变化但应用未收到 | 每次页面 `onPageShow` 重新查询；不轮询 |
| 减少动效下仍有动画 | 检查是否走了 `animation()` 而非 `animateTo`；代码审查 |
| 用户设置“关闭”但触觉仍在 | 触觉独立开关；文案说明 |

### 3.10 性能预算

| 指标 | 目标 | 方法 | 等级 |
|---|---|---|---|
| 模式求值 | <0.2ms | 打点 | E |
| 减少动效动画 CPU | <1% | Profiler | E |
| 监听生命周期 | 0 泄漏/0 崩溃 | 100 次进出页面 | E/D |
| 设置切换生效 | ≤1 帧 | 录屏/日志 | E |
| 大字体 3.2x | 无裁切/重叠 | 截图 | E |

### 3.11 测试与验收

- E：应用开关四态；API 20 模拟器不调用 @23；减少动效下 OSD/页面/列表无 spring；关闭动效直接到终态；读屏模拟不可用，至少验证“不自动隐藏”逻辑开关；大字体 3.2x；100 次页面进出无监听泄漏。
- D：系统“减少动画”、长辈模式、高对比、读屏真机；重启保持；API 20/23/26 设备；未验收。
- C：HDS/材质在减少动效下不加载。
- 通过：系统减少不可被覆盖；无闪白/空白；无崩溃/泄漏。

### 3.12 风险/Spike

| 风险 | 级别 | 处置 |
|---|---|---|
| API 20 无系统减少动效 | P0 | 应用开关；首次启动提示；文档不承诺系统跟随 |
| 监听未 off 导致崩溃 | P1 | 命名函数 + 生命周期 off；单测 |
| `ANIMATOR_DURATION_SCALE` 读取受限 | P1 | best-effort；不作为唯一依据 |
| 系统/应用双开关冲突 | P1 | 优先级固定；UI 明示“系统已开启减少动画” |
| 长辈模式元数据未检出 | P2 | 标待验证；不依赖 |

## 4. V-03 OSD 显隐动效

- **优先级 / 里程碑**: P0 · M1-C
- **验收等级**: E（显隐/自动隐藏/状态/减少动效/读屏逻辑）；D（真机手感/安全区/折叠）；C（HDR/材质）
- **Owner**: V-03；**Related**: G-01/G-02/G-03/G-08/G-11/G-13/G-15/G-17、P-01/P-16、C-09/C-10、T-03/T-04、V-01/V-02/V-05

### 4.1 用户行为

进入播放器即沉浸式全屏；单击空白显示顶部/底部控制，播放 3s 后淡出，暂停 5s 后淡出；面板/错误/锁定/拖动/读屏时不隐藏；点击/滑动/按键可再次唤醒；旋转/折叠/分屏后控件仍可达，不被刘海/挖孔/手势条遮挡。减少动效时立即出现/消失，不做 8vp 位移。

### 4.2 状态机

```
Hidden --show--> Showing(200ms) --> Visible --autoHide--> Hiding(150ms) --> Hidden
   ^                                  |  ^
   |                                  v  |
   +----------- tap/gesture ----------+--+
Showing/Hiding 中再次 show/hide：从当前 opacity/translate 反向，取消旧 timer
```

| 状态 | 行为 |
|---|---|
| Hidden | 控件 `visibility` 不可见/`HitTestMode.None`；不拦截触摸；scrim=0 |
| Showing | opacity 0→1、translateY 8vp→0、scrim 0→0.55；200ms `motion.standard` |
| Visible | 启动 auto-hide timer；面板/错误/锁定/拖动时取消 |
| Hiding | opacity 1→0、translateY 0→4vp、scrim 0.55→0；150ms `motion.exit` |
| 反向 | 从当前值到目标值；不重置到 0/1；总时长按剩余距离比例缩短，最短 80ms |

### 4.3 显示/隐藏触发

| 触发 | 显示 | 隐藏/保持 | 备注 |
|---|---|---|---|
| 单击空白 | 显示/切换 | 若可见则隐藏 | 与双击互斥；Down 先显示，避免 300ms 等待 |
| 播放/暂停 | 显示 | 重新计时 | 图标 150ms |
| seek 开始/结束 | 显示 | seek 中不隐藏 | HUD 可独立显示 |
| 打开面板 | 显示 | 面板关闭前不隐藏 | 面板层 Block |
| 错误 | 显示 | 错误消失前不隐藏 | 错误卡 200ms |
| 锁定 | 显示锁图标 | 解锁前不隐藏 | 锁图标 150ms |
| 屏幕阅读器 | 显示 | **不自动隐藏** | `isScreenReaderOpenSync` @18 |
| 旋转/折叠/多窗 | 先隐藏 100ms | 布局后按需显示 | 避免旋转中控件跳变 |
| 进入 PiP/投屏 | 立即隐藏 | 系统转场 | 100ms 内 |
| 后台 | 取消 timer | 回前台不自动显示 | `onPageHide` |
| 播放完成 | 显示 | 结束卡接管 | P-11 |

### 4.4 自动隐藏策略

| 状态 | 延迟 | 说明 |
|---|---:|---|
| Playing | 3000ms | 最后一次交互后重新计时 |
| Paused | 5000ms | 给用户阅读时间 |
| Buffering | 5000ms | 显示“缓冲中”时可停留 |
| Seeking/拖动 | 不隐藏 | 松手后 3s |
| 面板打开 | 不隐藏 | 面板关闭后 3s |
| Error | 不隐藏 | 错误卡常驻，直到重试/返回 |
| Locked | 不隐藏锁图标 | 全屏拦截 |
| 读屏开启 | 不自动隐藏 | 无障碍优先 |
| 减少动效 | 仍 3s/5s | 但 0ms 切换 |
| 投屏/PiP/后台 | 立即隐藏 | 不占系统 UI |

- 自动隐藏 timer 使用页面级单调时钟/`setTimeout`，页面隐藏/后台清理；回前台重新计时。V-03/P-16。
- 读完 OSD 文案/播报不延长 timer；避免读屏用户被遮挡。V-03/T-03。

### 4.5 动效/视觉/触觉（视觉规格）

| 元素 | 规格 |
|---|---|
| 顶部/底部栏 | 贴安全区内边距；顶部 24vp 兜底（安全区为 0 时）；底部 16vp + 手势区 |
| scrim | 黑色 0→55%；无 blur；渐变可加 24vp 过渡，但不依赖 |
| 按钮 | 48vp 热区；图标 24vp；按下 scale 0.92→1 120ms |
| 时间码 | 等宽数字/`fontFeature('tnum')` @12；1Hz 更新，不用动画 |
| 进度条 | Slider + 缓冲 Progress + 章节刻度 2vp；拖动跟手，不用 spring |
| 面板 | 300ms `motion.panel`；播放态无 blur/材质 |
| 错误卡 | 200ms 淡入 + 8vp；减少动效直切 |
| 锁图标 | 150ms 出现；环形进度 1.5s 线性；减少动效用倒计时数字 |
| 转场 | 旋转前 100ms 隐藏；方向图标 200ms 旋转；减少动效无旋转 |

### 4.6 实现方案（伪代码）

```ts
class OsdController {
  private visible = false;
  private timer: number | undefined;

  show(reason: ShowReason): void {
    if (this.visible && reason !== ShowReason.Interrupt) { this.resetTimer(); return; }
    this.visible = true;
    runMotion(this.ctx, MotionPolicy.osdShow(), () => {
      this.opacity = 1;
      this.translateY = 0;
      this.scrim = 0.55;
    });
    this.resetTimer();
  }

  hide(reason: HideReason): void {
    if (reason === HideReason.Panel || reason === HideReason.Error ||
        reason === HideReason.Locked || reason === HideReason.Dragging ||
        this.screenReader) { return; }
    this.visible = false;
    runMotion(this.ctx, MotionPolicy.osdHide(), () => {
      this.opacity = 0;
      this.translateY = 4;
      this.scrim = 0;
    });
    this.clearTimer();
  }

  resetTimer(): void {
    this.clearTimer();
    if (this.screenReader) return;
    const delay = this.state === PlayerUiState.Paused ? 5000 : 3000;
    this.timer = setTimeout(() => this.hide(HideReason.Auto), delay);
  }
}
```

- `show`/`hide` 必须幂等；反向时读取当前 `opacity/translateY`，不要先归零。V-03。
- `onPageHide`/`aboutToDisappear` 清理 timer 与动画；避免后台定时器触发。V-03。
- 控件层 `HitTestMode.Block`；隐藏后不拦截触摸；视频层不参与命中；字幕层 `None`。V-03/06。

### 4.7 HarmonyOS API

| API | @since | 权限 | 说明 |
|---|---:|---|---|
| `Stack/Column/Row` | 7 | 无 | 四层布局 |
| `CommonMethod.opacity/translate/scale` | 7 | 无 | 只做合成属性 |
| `UIContext.animateTo` | 10 | 无 | OSD 显隐 |
| `HitTestMode` | 9 | 无 | 控件 Block、字幕 None |
| `accessibility.isScreenReaderOpenSync()` | 18 | 无 | 不自动隐藏 |
| `accessibility.sendAccessibilityEvent` | 9 | 无 | 状态播报 |
| `accessibility.textAnnouncedForAccessibility` | 12 | 无 | 文案播报 |
| `window.getWindowAvoidArea`/`on('avoidAreaChange')` | 9 | 无 | 安全区 |
| `expandSafeArea` | 10 | 无 | 视频层/背景扩展 |
| `setSpecificSystemBarEnabled` | 11 | 无 | 沉浸式系统栏 |
| `setWindowBrightness` | 9 | 无 | 亮度手势；错误 1300002/1300003 |
| `setPreferredOrientation` | 9 | 无 | 旋转；LOCKED 当前方向 |
| `XComponent.setXComponentSurfaceRect` | 12 | 无 | 沉浸式 surface 区域 |
| `isAnimationReduceEnabledSync` | 23 | 无 | 减少动效；API 20 应用开关 |

- 无新增权限；全设备 phone/tablet/2in1；TV 仅 D-pad 焦点，无触摸/OSD 自动隐藏同手机。
- 安全区：刘海、挖孔、手势区、底部导航条分别取，不固定 padding；折叠铰链区也算边缘。V-03/G-11。

### 4.8 最佳实践

- 只对 `opacity/translate` 动画；不要改 `width/height/padding`，避免每帧 relayout。V-03。
- `renderGroup(true)` 只包顶部/底部栏整体；不要包视频 Surface。V-03/V-01。
- OSD 显示时不要重建控件树；用 `visibility`/`opacity` 切换；隐藏后 `HitTestMode.None`。V-03。
- 播放态禁用 blur/材质；可读性用 scrim。V-03/D9。
- 旋转/折叠先隐藏 OSD 再布局；不要在旋转动画中更新 surface rect 与 OSD 同时进行。V-03/10。
- 读屏开启时不自动隐藏；控件必须有 `accessibilityText/Role/State`；进度用区间播报。V-03/T-03。
- 大字体 3.2x 下 OSD 改为底部可滚动控制面板；不截断时间码/标题。V-03/T-04。

### 4.9 最新特性

- API 20：`XComponent.hdrBrightness` @20 可调 HDR 亮度；OSD 不依赖。
- API 23：减少动效监听 @23；OSD 立即降级。
- API 26：`AvoidAreaType.TYPE_FLOAT_NAVIGATION` @26 适配悬浮导航；`onGestureCollectIntercept` @26 可细化手势，不改变 OSD 动效。
- HDS 组件不作为播放器布局依赖；HdsNavigation 只管页面，不管 OSD。V-10。

### 4.10 失败/降级

| 失败 | 降级 |
|---|---|
| 安全区为 0（模拟器） | 顶部 24vp/底部 16vp 兜底 |
| 系统栏隐藏失败 | 保留状态栏并内缩，不遮挡 |
| 旋转闪烁 | 先隐藏 OSD 100ms，布局后显示 |
| 折叠/分屏尺寸变化 | 重算安全区；不断播；不跨铰链动画 |
| Surface rect 失败 | 使用组件尺寸；记录诊断 |
| 读屏 API 不可用 | 应用“读屏模式”开关；不自动隐藏 |
| 减少动效 API 不可用 | 应用开关；0ms/100ms |
| 自动隐藏 timer 在后台触发 | `onPageHide` 清理；回前台重置 |

### 4.11 性能预算

| 指标 | 目标 | 方法 | 等级 |
|---|---|---|---|
| OSD 显隐 | ≤4ms/帧，60fps | Profiler Frame | D |
| JS 回调 | ≤2ms/次 | Profiler/打点 | E |
| 布局 | 一次完成，无整页重建 | 布局树/日志 | E |
| 内存增量 | ≤200KB | Profiler | D |
| 100 次显隐 | 无泄漏/无 ANR | soak | D |
| 120Hz | OSD cap 60 | 刷新率日志 | D |

### 4.12 测试与验收

- E：竖/横屏、安全区 0/刘海模拟、单击/双击、播放/暂停、seek、面板、错误、锁定、旋转、100 次显隐、减少动效、大字体 2x、按钮热区。
- D：真机刘海/挖孔/折叠/悬停/平板分栏/2in1 缩放、读屏、屏幕阅读器不自动隐藏、触控手感。
- 通过：控件不被遮挡；无掉帧；无 Surface 重建；OSD 不吞手势；隐藏后不拦截点击。
- 证据：录屏 60/240fps + `hdc shell uitest dumpLayout` + Profiler 截图；D 未验收。

### 4.13 风险/Spike

| 风险 | 级别 | 处置 |
|---|---|---|
| XComponent SURFACE 与安全区/transform 组合 | P1 | 真机 Spike；失败用组件尺寸 |
| 系统栏隐藏策略差异 | P1 | 保留状态栏回退 |
| 多窗口/折叠沉浸式差异 | P1 | D 验证；不承诺 |
| 读屏不自动隐藏的实现 | P1 | `isScreenReaderOpenSync` @18；应用开关兜底 |
| OSD 动画与视频帧竞争 | P1 | 只合成属性；播放态无重特效 |

## 5. V-04 手势 HUD 动效

- **优先级 / 里程碑**: P0 · M1-C
- **验收等级**: E（HUD 数值/显隐/边界/减少动效）；D（跟手/触觉/音量/亮度真机）；C（连续 seek/系统音量能力）
- **Owner**: V-04；**Related**: G-04/G-05/G-06/G-07、P-02/P-03/P-05、S-09、A-06、G-19、V-01/V-02

### 5.1 用户行为

横滑显示“目标时间 + 快进/快退秒数”；左半屏竖滑调亮度、右半屏调音量，HUD 显示图标+百分比；长按显示“2.0× 松开恢复”；到 0/100 有边界触觉；松手后 HUD 80ms 淡出；减少动效时直接跳变，不做淡入/缩放。

### 5.2 HUD 类型与规格

| HUD | 触发 | 主内容 | 次内容 | 入场 | 退场 | 触觉 |
|---|---|---|---|---|---|---|
| Seek | 横滑 Pan 锁定 | `h:mm:ss` 目标 | `+15s/-10s` | 120ms fade + 4vp | 80ms fade | 每 5s `haptic.clock.timer`；边界/松手不震 |
| 亮度 | 左半屏竖滑 | 太阳图标 + `%` | “亮度” | 120ms fade | 80ms fade | 0/100 `haptic.effect.hard` 一次 |
| 音量 | 右半屏竖滑 | 音量图标 + `%` | “应用音量” | 120ms fade | 80ms fade | 0/100 `haptic.effect.hard` 一次 |
| 长按倍速 | 长按 500ms | `2.0×` | “松开恢复” | 120ms fade + scale 0.96→1 | 80ms fade | 开始/结束各一次 `haptic.effect.soft` |
| 缩放复位 | 双击/松手 | 缩放倍数 | — | 120ms | 80ms | 到 1×/3× 一次 soft |

#### 5.2.1 HUD 通用视觉

- 居中或靠近手势侧；最大宽 200vp；内边距 12vp；圆角 12vp；背景黑色 35% + 1vp 白色 12% 描边；无 blur/材质/阴影。
- 数字使用等宽/tabular：`fontFeature('"tnum"')` @12 或等宽字体；时间码 `h:mm:ss`；百分比整数。
- 文本宽度预留（固定 `minWidth`），避免每帧文本变化导致布局；更新频率 ≤60ms/次（seek）或 ≤30ms/次（音量/亮度）。
- 数值策略：目标时间/百分比直接跳变，不做逐位滚动；条形填充可 80ms 线性插值。若产品坚持数字滚动，最多 100ms、仅数字、减少动效关闭；不得用 spring。V-04。
- HUD 层 `HitTestMode.None`，不拦截手势；HUD 不进入读屏焦点（状态用播报）。V-04/T-03。

#### 5.2.2 Seek 映射

- `seekSpan = clamp(duration * 0.1, 30s, 180s)`；`delta = Δx / viewportWidth * seekSpan`；拖动超过 2s 加速度 1.5–2×；目标 `clamp(0, duration)` 且 `getSeekableTimeRanges`（@26）限制。
- 连续 seek 支持时 60–100ms 更新画面；不支持只更新 HUD，松手一次 `SEEK_CLOSEST`。V-04/K-06。
- HUD 显示每 5s 目标变化触觉；不在每个 `onActionUpdate` 震动；松手不震动；取消不震动。
- 直播无 DVR 不进入 seek HUD；只显示“直播”。V-04/N-02。

#### 5.2.3 亮度/音量

- 亮度：`setWindowBrightness(0..1)`；进入时读 `getWindowProperties().brightness`（-1 表示跟随系统，起点取 0.5，不伪造系统值）；退出恢复 -1。V-04/G-05。
- 音量：默认 `AVPlayer.setVolume(0..1)` 应用增益；HUD 明示“应用音量”；系统音量用音量键/`AVVolumePanel` @12；读系统音量用 `AudioVolumeManager.getVolumeByStream` @20（只读）。V-04/A-06。
- 边界触觉 `haptic.effect.hard` 只在到达 0/100 时一次；离开边界不震；连续滑动不重复。
- 窗口亮度调用节流 ≤20 次/s；音量设置 ≤10 次/s；避免音频爆音。V-04。

#### 5.2.4 长按倍速

- 长按阈值 500ms（与系统长按一致）；`Exclusive` 手势组中优先于单击/双击；锁/面板/控件上不触发。
- 开始记录前值（不是硬编码 1x）；`setPlaybackRate`/`setSpeed` 只调用一次；松开恢复前值；临时倍速不写记忆。V-04/P-05。
- HUD 显示当前倍速 + “松开恢复”；倍速 pill scale 0.96→1 120ms；开始/结束各一次 soft；减少动效无缩放。V-04/P-05。

### 5.3 实现方案（伪代码）

```ts
class GestureHudController {
  private kind: HudKind = HudKind.None;
  private lastHapticAt = 0;

  onSeekUpdate(deltaMs: number, targetMs: number): void {
    this.show(HudKind.Seek);            // 120ms fade, no spring
    this.targetText = formatTime(targetMs);
    this.deltaText = formatDelta(deltaMs);
    if (this.shouldTick(deltaMs)) this.haptic(HapticFeedback.EFFECT_CLOCK_TIMER);
  }

  onBrightnessUpdate(value: number): void {
    this.show(HudKind.Brightness);
    this.valueText = `${Math.round(value * 100)}%`;
    if (value === 0 || value === 1) this.hapticOnce(HapticFeedback.EFFECT_HARD);
  }

  onLongPressSpeedStart(previousRate: number): void {
    this.show(HudKind.Speed);
    this.speedText = `${previousRate.toFixed(2)}×`; // 实际按当前临时倍速
    this.haptic(HapticFeedback.EFFECT_SOFT);
  }

  hide(): void { runMotion(this.ctx, MotionPolicy.hudHide(), () => { this.opacity = 0; }); }
}
```

- `shouldTick` 以“目标变化跨过 5s 整数点”为准，不用 timer；同一目标不重复。V-04/G-04。
- HUD 类型切换（如 seek→亮度）只在轴锁定后发生；不允许同屏两个 HUD；切换时 80ms 交叉淡入。V-04。
- 取消/滑出/来电/后台/锁屏/旋转：立即隐藏 HUD，不执行未提交的 seek；恢复原亮度/音量/倍速。V-04。

### 5.4 HarmonyOS API

| API | @since | 权限 | 说明 |
|---|---:|---|---|
| `PanGesture`/`GestureGroup`/`isFingerCountLimited` | 7/7/15 | 无 | 轴锁定、单指限制 |
| `TapGesture`/`LongPressGesture` | 7 | 无 | 双击/长按仲裁 |
| `UIContext.animateTo` | 10 | 无 | HUD 显隐 |
| `Slider.onChange` | 7 | 无 | 进度条拖动；无第二进度 |
| `Slider.enableHapticFeedback` | 18 | VIBRATE | 原生触觉；可选用 |
| `Text.fontFeature` | 12 | 无 | tabular numbers |
| `AVPlayer.setVolume` | 9 | 无 | 应用增益 |
| `AVPlayer.setSpeed/setPlaybackRate` | 9/20 | 无 | 长按倍速；4x 用 setPlaybackRate |
| `AVPlayer.seek`/`SEEK_CLOSEST`/`SEEK_CONTINUOUS` | 9/12/18 | 无 | 跟手/提交 |
| `isSeekContinuousSupported` | 18 | 无 | 连续 seek 能力 |
| `getSeekableTimeRanges` | 26 | 无 | 可 seek 区间 |
| `setWindowBrightness` | 9 | 无 | 亮度；错误 1300002/1300003 |
| `AudioVolumeManager.getVolumeByStream`/`on('streamVolumeChange')` | 20 | 无 | 系统音量只读 |
| `AVVolumePanel` | 12 | 无 | 系统音量面板 |
| `vibrator.startVibration` | 9 | VIBRATE | 预设触觉 |
| `vibrator.isSupportEffectSync` | 12 | VIBRATE | 支持探测 |
| `accessibility.isAnimationReduceEnabledSync` | 23 | 无 | 减少动效；API 20 应用开关 |

- 无新增权限；VIBRATE 为 system_grant/normal @7，无需运行时弹窗；错误 201/401/801/14600101。
- 设备：phone/tablet/2in1；TV 无触摸 HUD，只 D-pad；模拟器无马达，触觉 no-op。
- 亮度仅主窗/前台有效；2in1 不强制横屏；折叠/横屏半区分区按实际窗口宽度。V-04/G-05。

### 5.5 最佳实践

- 先判轴（`|dx| > |dy| * 1.2`）并整段锁定；不要中途改轴；边缘 16–24vp 排除系统返回；多指不进入。V-04/G-04。
- HUD 文本 60ms 节流；不每帧 setState；固定宽度/等宽数字；避免 `Text` 重新测量。V-04。
- 触觉只在“确认/边界/每 5s”触发；不在每帧/每 1s 触发；用户开关优先；静音/省电模式关闭。V-04/G-19。
- 亮度/音量释放后恢复；不要遗留窗口亮度；不要改变系统音量。V-04/G-05。
- 连续 seek 不支持/报错（5410002）→ 关闭跟手，回退节流 `SEEK_PREV_SYNC`；HUD 仍显示。V-04/K-06。
- 减少动效：HUD 直接出现/消失，不做 scale；数值仍更新；触觉保留。V-04/V-02。

### 5.6 最新特性

- API 18：连续 seek 提升跟手；API 26 `getSeekableTimeRanges` 限制目标。
- API 20：`AudioVolumeManager` 按流读音量；API 26 无新音量写 API。
- API 23：减少动效；API 26 `onGestureCollectIntercept` 可细化仲裁，不改变 HUD 规格。
- HDS 不参与 HUD；HDS 手势组件不作为唯一路径。V-10。

### 5.7 动效/视觉/触觉

本文即 HUD 规格；触觉映射见 §3；HUD 不使用 blur/材质/阴影；播放态同样适用。

### 5.8 失败/降级

| 失败 | 降级 |
|---|---|
| 连续 seek 不支持/超时 | 只更新 HUD，松手一次 seek |
| seek 3s 超时 | 保留旧位置 + toast；HUD 隐藏 |
| 源不可 seek/直播 | 禁用滑动 HUD；显示“直播” |
| 亮度设置失败 | 半透明遮罩调暗兜底；退出清理 |
| 系统音量读取失败 | 从 50% 开始；只显示应用增益 |
| 触觉不支持/权限拒绝 | no-op；设置项置灰说明 |
| 触觉队列堆积 | 丢弃旧请求；最多 1 个 |
| 多指/边缘误触 | 忽略且不反馈 |
| HUD 与 OSD 同时显示 | HUD 优先，OSD 不隐藏；HUD 结束再计时 |

### 5.9 性能预算

| 指标 | 目标 | 方法 | 等级 |
|---|---|---|---|
| HUD 帧率 | 60fps | Profiler | D |
| JS 更新 | ≤2ms/次 | 打点 | E |
| seek 提交 | ≤20 次/s | 日志 | E |
| 拖动 10s | 无掉帧 | 录屏/Profiler | D |
| 触觉 | ≤10 次/min | 计数 | E |
| 内存 | 无增长 | Profiler | D |

### 5.10 测试与验收

- E：慢拖/快甩/反向/取消/边缘/竖屏/横屏/4x/直播/1000 次；亮度左右半区/边界/退出恢复；音量应用增益/静音/蓝牙提示；长按开始/松开/滑出/来电/后台/锁屏；减少动效；HUD 与 OSD 互斥。
- D：真机跟手、触觉强度、亮度真机、系统音量同步、蓝牙/外放、折叠/2in1。
- 通过：目标误差 ≤1s（UI）/≤1 帧（D）；无卡死；无爆音；无 HUD 残留；每次恢复原倍速/亮度/音量。
- 证据：录屏 + 日志 + `hidebug`/Profiler；D 未验收。

### 5.11 风险/Spike

| 风险 | 级别 | 处置 |
|---|---|---|
| 系统返回手势与横滑冲突 | P0 | 边缘排除 + `setGestureBackEnabled` 仅播放器；D |
| 连续 seek 稳定性 | P1 | 能力探测 + 回退节流 |
| 系统媒体音量无公开写 API | P0（产品） | 默认应用增益；文案明确 |
| 触觉设备差异/权限 | P1 | `isSupportEffectSync` + no-op |
| HUD 文本布局抖动 | P1 | 等宽数字 + 固定宽度 |
| 亮度对 HDR 的影响 | P1 | D 验证；HDR 提示 |

## 6. V-05 加载/缓冲/错误动效

- **优先级 / 里程碑**: P0 · M1-C
- **验收等级**: E（延迟/状态/文案/减少动效）；D（弱网/首帧/错误真机）；C（播放统计/错误码能力）
- **Owner**: V-05；**Related**: G-02/G-15、K-01/K-02/K-03/K-10/K-13、N-06/N-18、C-06、S-07、T-08、V-01/V-02

### 6.1 用户行为

打开媒体时，若 200ms 内未出首帧才显示 loading；播放中卡顿 >300ms 显示“缓冲中”；错误显示分类错误卡/整页；重试有 loading；减少动效时 spinner 改静态文字/点；不出现“闪一下 spinner 又消失”或“假进度”。

### 6.2 时序表

| 场景 | 延迟 | 最短可见 | 入场 | 退场 | 减少动效 |
|---|---:|---:|---|---|---|
| 初始 loading | 200ms | 300ms | 100ms opacity + 40% scrim | 120ms opacity | 0ms |
| rebuffer | 300ms | 300ms | 150ms opacity（中央 pill） | 150ms opacity | 0ms |
| 首帧 | 首帧事件后 | — | 120ms 淡入（遮黑帧） | — | 0ms |
| 错误行内 | 0ms | 1.5s | 150ms | 150ms | 0ms |
| 错误卡 | 0ms | 用户关闭 | 200ms + 8vp | 150ms | 0ms |
| 整页错误 | 0ms | 用户离开 | 250ms | 200ms | 0ms |
| 重试 loading | 0ms | 300ms | 100ms | 120ms | 静态 |
| 网络重连 banner | 300ms | 1s | 250ms 顶部滑入 | 200ms 淡出 | 0ms |
| 骨架屏 | 0ms | 300ms | 静态灰块/1200ms 脉冲 | 150ms 淡出 | 静态 |
| toast | 0ms | 2s | 200ms | 150ms | 0ms |

- 初始 loading 与 rebuffer 分开计时：初始 200ms（避免起播闪烁），rebuffer 300ms（避免弱网抖动）。V-05/G-02。
- 已显示的 loading 至少 300ms，避免“闪一下”；若首帧在 300ms 内到达，等最短可见结束再 120ms 淡出。V-05。

### 6.3 视觉规格

| 元素 | 规格 |
|---|---|
| 初始 loading | 全屏 40% 黑 scrim + 居中 spinner + “正在打开”；spinner 1000ms 线性；文字 14fp |
| rebuffer | 中央 pill（黑色 55% + 12vp 圆角）+ spinner + “缓冲中”；不遮全屏 |
| 首帧 | 120ms 淡入；遮住黑帧/旧帧；不使用 blur |
| 错误卡 | 图标 + 标题 + 说明 + 重试/换引擎/复制诊断；200ms 淡入 + 8vp |
| 整页错误 | 空态插画/图标 + 主/次按钮；250ms |
| 错误文案 | 分类：网络/DNS/TLS/404/403/格式/DRM/权限/存储/解码/未知；不显示密钥/URL query/凭据 |
| 进度 | 不伪造百分比；只有系统 `BUFFERING_PERCENT` 时显示；否则不确定 spinner |
| skeleton | 灰块 1200ms 脉冲；仅首屏；低端静态；不逐项动画 |
| 重试 | 按钮 loading；失败轻触觉 `haptic.notice.fail`（可关）；不重复弹窗 |

### 6.4 错误分级与动效

| 错误类 | 展示 | 动效 | 触觉 | 备注 |
|---|---|---|---|---|
| 可重试网络错误 | 错误卡 | 200ms | fail（可关） | 重试/换引擎 |
| 源不可达/DNS/TLS | 错误卡 | 200ms | fail | 不显示证书细节 |
| 403/404/鉴权 | 错误卡 | 200ms | fail | 编辑 URL/凭据 |
| 格式不支持 | 错误卡 | 200ms | warning | 不假装可播 |
| DRM/secure | 整页/错误卡 | 250ms | warning | 不提供绕过 |
| 解码失败 | 错误卡 + 换引擎 | 200ms | fail | 记录诊断 |
| 存储满 | 错误卡 | 200ms | fail | 清理引导 |
| 权限拒绝 | 行内/卡 | 150/200ms | 无（避免负反馈） | 去设置 |
| 直播断开 | banner + 重连倒计时 | 250ms | 无 | 不无限重试 |

- 错误卡不得用动画延迟用户看到“重试”；动画只做 200ms 入场。V-05/G-15。
- 失败触觉只在用户主动重试失败/错误首次出现时一次；不在每次自动重连震动。V-05/G-19。
- 隐私/DRM 错误不含截图/封面/URL；动画快照也不得包含敏感内容。V-05/X-03/X-12。

### 6.5 实现方案（伪代码）

```ts
class LoadingMotionController {
  private showTimer?: number;
  private shownAt = 0;

  onOpen(): void {
    this.clear();
    this.showTimer = setTimeout(() => this.showInitial(), 200);
  }

  onFirstFrame(): void {
    this.clear();
    if (!this.initialVisible) return;
    const remain = Math.max(0, 300 - (now() - this.shownAt));
    setTimeout(() => this.fadeOut(120), remain);
  }

  onBufferingStart(): void {
    if (this.initialVisible) return;
    this.showTimer = setTimeout(() => this.showRebuffer(), 300);
  }

  onBufferingEnd(): void {
    if (this.rebufferVisible) this.fadeOut(150);
  }

  showError(kind: ErrorKind): void {
    this.hideLoading(0);
    this.errorMotion = kind === ErrorKind.Fatal ? 'page' : 'card';
    runMotion(this.ctx, MotionPolicy.error(this.errorMotion), () => this.errorVisible = true);
  }
}
```

- 所有 timer 在 `onPageHide`/`aboutToDisappear`/切源/错误清理；避免旧 timer 关闭新 loading。V-05。
- 重试必须创建一个新的 generation；旧请求回调丢弃。V-05/K-06。
- 减少动效：`runMotion` 直接执行；spinner 用 `Text('加载中…')` 或三点静态，不旋转。V-05/V-02。

### 6.6 HarmonyOS API

| API | @since | 权限 | 说明 |
|---|---:|---|---|
| `LoadingProgress` | 8 | 无 | 系统 spinner；`enableLoading(false)` 可静态 |
| `Progress` | 7 | 无 | 确定进度/缓冲区间 |
| `UIContext.animateTo` | 10 | 无 | 淡入/淡出 |
| `AVPlayer.on('bufferingUpdate')` | 8 | 无 | `BUFFERING_START/END/PERCENT/CACHED_DURATION` |
| `AVPlayer.on('startRenderFrame')` | 9 | 无 | 首帧事件 |
| `AVPlayer.on('stateChange')` | 9 | 无 | prepared/playing/paused/error |
| `AVPlayer.on('error')` | 9 | 无 | 错误码 5400101–5400108/5410002/5411001–5411012 |
| `getPlaybackStatisticMetrics()` | 23 | 无 | 卡顿次数/时长；API 20 自建 |
| `getSeekableTimeRanges()` | 26 | 无 | 直播/DVR 可 seek 区间 |
| `accessibility.sendAccessibilityEvent` | 9 | 无 | 状态播报 |
| `vibrator.startVibration` | 9 | VIBRATE | 失败触觉（可关） |

- 无新增权限；全设备；TV 仅焦点。
- 错误码映射以 `AVErrorCode`/06 G-15 为准；不把内部引擎名/URL 暴露给用户。

### 6.7 最佳实践

- 初始 loading 与 rebuffer 分开文案；不要用同一个 spinner 文案。V-05。
- 不在 spinner 上做缩放/弹跳；线性旋转即可；减少动效静态。V-05。
- 不用 `setInterval` 轮询状态；用 AVPlayer 事件；1Hz 时间更新。V-05/G-02。
- 错误卡保留重试/换引擎/复制诊断；不自动无限重试。V-05/K-10。
- 缓冲 10s 未恢复显示“网络较慢”+重试；准备超时 15s 错误卡；直播缓冲显示“直播缓冲”。V-05/N-06。
- skeleton 只在首屏；滚动不重复；低端静态；不伪造进度。V-05/L-15。

### 6.8 最新特性

- API 23：`PlaybackMetricsKey.STALLING_COUNT/TOTAL_STALLING_TIME` 可替换自建卡顿统计（门控）；API 20 无。
- API 26：`getSeekableTimeRanges` 决定拖动可用性；`seekToDefaultPosition`；错误态不变。
- API 26 `LoadingProgress` 支持 `WithTheme`；不改变动效规格。
- HDS 错误/空态组件不作为唯一路径；标准 ArkUI 优先。

### 6.9 动效/视觉/触觉

本文即 loading/error 规格；触觉仅失败确认，可关；播放态无 blur/材质。

### 6.10 失败/降级

| 失败 | 降级 |
|---|---|
| `startRenderFrame` 不触发 | `prepared` + 1–2 VSync 后超时；显示错误卡/提示 |
| bufferingUpdate 频率异常 | 300ms 去抖；只用 START/END |
| 首帧后黑帧 | 120ms 淡入遮罩；SurfaceLoss 走 01/K-13 |
| 错误卡动画中再次错误 | 复用卡片更新文案，不重复入场 |
| 减少动效 API 不可用 | 应用开关；静态 spinner |
| 触觉失败 | no-op；不阻断错误展示 |
| 网络重连 banner 堆叠 | 合并为一条；只更新倒计时 |

### 6.11 性能预算

| 指标 | 目标 | 方法 | 等级 |
|---|---|---|---|
| loading overlay | ≤2ms/帧 | Profiler | E/D |
| spinner GPU | 低成本，≤1ms | Profiler | D |
| 状态切换 | ≤2ms | 打点 | E |
| 错误卡入场 | 1 帧内启动 | 日志/录屏 | E |
| 内存 | ≤200KB | Profiler | D |
| 1Hz 时间更新 | 不掉 OSD 动画帧 | Profiler | D |

### 6.12 测试与验收

- E：正常起播、首帧快于 200ms、首帧慢、缓冲 >300ms、断网、404、DNS、TLS、格式不支持、DRM、解码失败、重试、减少动效、大字体、三语。
- D：弱网 1.2x 码率/1% 丢包/50ms 抖动、真机 spinner 流畅度、缓冲 10s、后台恢复、SurfaceLoss。
- 通过：无闪烁/无假死/无假进度；文案正确；重试可恢复；错误码分类正确；D 未验收。

### 6.13 风险/Spike

| 风险 | 级别 | 处置 |
|---|---|---|
| `BUFFERING_PERCENT` 语义/频率 | P1 | 只用 START/END；百分比可选 |
| `prepared` 到首帧空窗 | P1 | 初始 loading 保持到首帧或超时 |
| 弱网 spinner 与错误边界 | P1 | 10s/15s 阈值；D |
| 错误码与文案不一致 | P1 | 统一错误映射表；T-08 |
| 旧回调关闭新 loading | P1 | generation + timer 清理 |

## 7. V-06 页面转场

- **优先级 / 里程碑**: P1 · M2（M1 用系统默认转场/直接切换）
- **验收等级**: E（路由/方向/时长/返回/减少动效/回退）；D（真机手感/折叠/多窗/交互式返回）；C（HDS 可用性）
- **Owner**: V-06；**Related**: G-21/G-22/G-23/G-25/G-27、C-17/C-18、X-02/X-03、T-01/T-02、V-01/V-02/V-03

### 7.1 用户行为

从媒体库进入详情/播放器、从设置进入子页、从播放器返回时，页面有方向明确的转场：前进从右侧（RTL 从左侧）进入，返回反向退出；播放器页面不使用“卡片飞入”而是淡入+轻微缩放；交互式返回可跟手、可取消；减少动效时只淡入或直切；折叠/多窗口尺寸变化不播放页面转场。

### 7.2 转场矩阵

| 场景 | 类型 | 进入 | 退出 | 时长 | 曲线 | 减少动效 |
|---|---|---|---:|---|---|---|
| 库/列表 → 详情 | push | 从 inline-end 100% → 0，opacity 0.96→1 | 旧页 -25%，opacity 1→0.9 | 300ms | `motion.standard` | 100ms opacity/0ms |
| 详情 → 播放器（无 mini） | push | opacity 0→1，scale 0.98→1 | 旧页 opacity 1→0.9 | 300ms | `motion.standard` | 150ms opacity |
| 播放器 → 详情 | pop | 反向 | 旧页 0→100% | 250ms | `motion.exit` | 100ms opacity/0ms |
| 设置 → 子页 | push/pop | 同列表 | 同列表 | 300/250ms | `motion.standard`/`motion.exit` | 100ms/0ms |
| 替换（如重新打开） | replace | 交叉淡入 | 交叉淡出 | 200ms | `motion.standard` | 0ms |
| Tab 切换 | 非路由 | 内容 250ms 淡入/4vp | 旧内容 150ms 淡出 | 250ms | `motion.standard` | 0ms |
| 播放器 → mini | 非路由 | V-07 hero | V-07 hero | 280ms | `motion.spring` | 150ms crossfade |
| mini → 播放器 | 非路由 | V-07 hero | V-07 hero | 320ms | `motion.spring` | 150ms crossfade |
| 折叠/多窗 resize | 非路由 | 0ms 重排 | 0ms | 0ms | 无 | 0ms |
| PiP/投屏 | 系统 | 系统转场 | 系统转场 | 系统 | 系统 | 系统 |

- 表中 hero 两行的 280/320ms 仅为监控目标；spring 不写 duration，完成以 `onFinish`/geometryTransition 回调为准，不得用固定 280/320ms 定时器切 Surface。V-07。
- 页面转场不得与组件级 `transition` 叠加；一页只用一个 owner。V-06。
- 播放器页面不叠加页面 slide 与 mini/full hero；进入播放器时二选一。V-06/V-07。
- RTL：push 从 inline-end（阿拉伯语等从左侧），图标/返回箭头镜像；时间码/数字保持 LTR。V-06/T-02。
- 大字体 3.2x：页面内容滚动，不缩放页面；转场时长不变。V-06/T-04。

### 7.3 实现方案

**优先：`NavDestination.customTransition`（@15）**

```ts
@Builder
function pageBuilder() {
  NavDestination() { /* page content */ }
    .systemTransition(NavigationSystemTransitionType.NONE)
    .customTransition((operation, isEnter) => {
      const push = operation === NavigationOperation.PUSH && isEnter;
      return [{
        duration: push ? 300 : 250,
        curve: push ? Curve.FastOutSlowIn : Curve.Friction,
        event: () => {
          // 转场前由页面设置初始值：进入 opacity=0/offset=24，退出 opacity=1/offset=0
          this.pageOpacity = isEnter ? 1 : 0;
          this.pageOffset = isEnter ? 0 : -24;
        }
      }];
    })
}
```

- `NavDestinationTransition.curve` 只接受 `Curve` 枚举，无法直接使用 `ICurve`；因此用 `Curve.FastOutSlowIn` 300ms 近似 `motion.standard`，或用 `NavigationAnimatedTransition` + `animateTo` 精确表达 `motion.standard`。V-06。
- `NavDestinationTransition.event` 内只改页面自身状态（offset/opacity/scale），不重建页面；`onTransitionEnd` 清理状态。V-06。
- 必须先 `systemTransition(NONE)` 或确保自定义设置在其后（两者同时设置时后设置者生效）；避免双重动画。V-06。

**壳层：`Navigation.customNavContentTransition`（@11）**

```ts
Navigation(this.rootStack)
  .customNavContentTransition((from, to, operation) => {
    if (reduceMotion) return undefined; // 用系统默认/直接切换
    const anim: NavigationAnimatedTransition = {
      timeout: 1000,
      isInteractive: operation === NavigationOperation.POP,
      transition: (proxy) => {
        this.getUIContext().animateTo({
          duration: operation === NavigationOperation.PUSH ? 300 : 250,
          curve: operation === NavigationOperation.PUSH ? MotionTokens.standard : MotionTokens.leave,
          onFinish: () => proxy.finishTransition()
        }, () => { this.pageTransitionProgress = 1; });
      }
    };
    return anim;
  })
```

- `NavigationAnimatedTransition.timeout` 默认：非交互 1000ms；交互式无默认，必须显式设置并调用 `finishTransition()`，否则超时结束。V-06。
- 交互式返回：`isInteractive: true`（@12），`updateTransition(progress)` 跟手，`cancelTransition()` 取消，`finishTransition()` 完成；非交互不可取消。V-06。
- 不在 `aboutToAppear` 中 push；首屏路由在 `onReady` 或首帧后。V-06/G-21。
- 页面状态用 V2 `@Local`；转场状态放页面内，不放全局单例；退出清理。V-06/G-21。

**HDS 增强**

- `HdsNavigation.customNavContentTransition(delegate)` @since 6.0.0(20)；`HdsNavDestination.customTransition`/`systemTransition` @20；`enableModeChangeAnimation` @20。
- 只有 `canIUse('SystemCapability.UIDesign.HDSComponent.Core')` 且 feature flag 开启时使用；标准 `Navigation` 永远可用。V-06/V-10。
- HDS 与标准 Navigation 的转场 delegate 类型相同；切换实现不改变路由模型。V-06/G-21。

**关闭/减少**

- 减少动效：`pushPath(info, false)` / `pop(false)`（`animated` @10）或返回 `undefined` 使用系统默认；`Tabs.animationDuration(0)`；未提交的转场直接完成。V-06。
- 关闭：同上，0ms；不保留“淡入”以免误判为卡顿。V-06。

### 7.4 HarmonyOS API

| API | @since | 权限 | 说明 |
|---|---:|---|---|
| `Navigation`/`NavPathStack` | 8/10 | 无 | 路由 |
| `pushPath(info, animated?)` | 10 | 无 | `animated=false` 关闭 |
| `pushDestination(info, animated?)` | 11 | 无 | 异步；错误 401/100001/100005/100006 |
| `pop(animated?)` | 10 | 无 | 返回 |
| `Navigation.customNavContentTransition` | 11 | 无 | 返回 `NavigationAnimatedTransition` |
| `NavigationAnimatedTransition` | 11 | 无 | `timeout/transition/onTransitionEnd` |
| `isInteractive/updateTransition/cancelTransition` | 12 | 无 | 交互式返回 |
| `NavDestination.customTransition` | 15 | 无 | `NavDestinationTransition[]`；curve 仅 `Curve` |
| `NavDestination.systemTransition` | 14 | 无 | FADE/EXPLODE/SLIDE_RIGHT @15 |
| `NavigationSystemTransitionType` | 14 | 无 | DEFAULT/NONE/TITLE/CONTENT/FADE/EXPLODE/SLIDE_RIGHT |
| `HdsNavigation.customNavContentTransition` | 20 | 无 | HMS/设备门控 |
| `HdsNavDestination.customTransition/systemTransition` | 20 | 无 | 同上 |
| `HdsNavigation.enableModeChangeAnimation` | 20 | 无 | 标题模式变化 |
| `Tabs.animationDuration` | 7 | 无 | Tab 切换 250ms/0ms |
| `Tabs.barFloatingStyle` | 26 | 无 | 底栏悬浮；不改变转场 |
| `UIContext.animateTo` | 10 | 无 | 壳层转场 |
| `accessibility.isAnimationReduceEnabledSync` | 23 | 无 | 减少动效；API 20 应用开关 |

- 无新增权限；phone/tablet/2in1；TV 仅焦点转场 150ms；折叠/多窗 0ms。
- 错误：异步 push 失败要 catch 并提示；不能静默/重复 push。V-06/G-21。

### 7.5 最佳实践

- 一个 `NavPathStack` 只绑定一个 `Navigation`；不同 Tab 不共用栈。V-06/G-21。
- 转场期间不重建 Surface/播放器；播放器页面 push 前 SurfaceHost 已就绪。V-06/V-07。
- 页面 push 前准备好数据/图片；动画中不做 DB/网络；避免首帧卡顿。V-06。
- 交互式返回必须提供进度上限/下限；取消后路由栈回原状态；不重复 pop。V-06。
- 折叠/多窗 resize 不做页面转场；只重排；避免 Surface rect 与页面动画同时。V-06/C-17。
- 大字体/三语/RTL 下转场方向/宽度正确；文本不裁切。V-06/T-01/T-02/T-04。
- 不用页面转场掩盖加载；加载态由 V-05 处理。V-06/V-05。

### 7.6 最新特性

- API 14/15：`systemTransition` 与 FADE/EXPLODE/SLIDE_RIGHT；`NavDestination.customTransition`。
- API 20：HDS 转场、`enableModeChangeAnimation`；API 20 仍无系统减少动效。
- API 23：减少动效监听；HDS 材质/动画模式；API 26：`Tabs.barFloatingStyle`、`Navigation.configuration`（栈大小限制，不是动效）。
- 结论：页面转场 API 在 API 20 已足够；不需要 API 26 新动效 API。V-06。

### 7.7 动效/视觉/触觉

页面转场为视觉规格；触觉仅在“返回成功/切换 Tab”可选 soft，不在每次滑动震动。V-06/G-19。

### 7.8 失败/降级

| 失败 | 降级 |
|---|---|
| 自定义转场不生效 | 回退系统默认；记录一次 |
| `NavDestinationTransition` 曲线不支持 spring | 用 `Curve.FastOutSlowIn` 300ms 或 `NavigationAnimatedTransition` |
| 交互式返回取消异常 | 强制 pop 到原栈；不做动画 |
| HDS 不可用/崩溃 | 关闭 feature flag；标准 Navigation |
| 异步 push 失败 | 停留当前页 + Toast；不自动重试 |
| 折叠/多窗 resize 中转场 | 取消转场，0ms 重排 |
| 减少动效监听失败 | 应用开关；`pushPath(...,false)` |
| 页面转场与 V-07 双重动画 | 播放器页面禁用页面 slide；只用 hero |

### 7.9 性能预算

| 指标 | 目标 | 方法 | 等级 |
|---|---|---|---|
| push/pop | 60fps，P95 ≤16.7ms | Profiler/相机 | D |
| 转场启动 | 输入→首帧 ≤100ms | 日志/相机 | D |
| 页面重建 | 0 次 | 布局树/日志 | E |
| 内存 | ≤2MB/转场 | Profiler | D |
| 交互式返回 | 跟手，无跳变 | 录屏 | D |
| Tab 切换 | ≤250ms，60fps | 打点 | E |

### 7.10 测试与验收

- E：四 Tab push/pop、保栈、单例 push、异步失败、返回四分支、替换、RTL 模拟、大字体 2x、减少动效、关闭动效、HDS 关闭回退。
- D：真机手感、交互式返回、折叠展开/半折、2in1 窗口、进程恢复、HDS 真机视觉。
- 通过：无白屏/重复页/返回死循环；方向正确；减少动效 0/100ms；无双重动画；D 未验收。
- 证据：`hdc shell uitest screenCap`/录屏 + Profiler + 路由日志。

### 7.11 风险/Spike

| 风险 | 级别 | 处置 |
|---|---|---|
| `NavDestinationTransition.curve` 只支持枚举 | P1 | 用 `NavigationAnimatedTransition` 精确 token；或接受近似 |
| 自定义转场与系统默认双动画 | P1 | `systemTransition(NONE)` + 单 owner |
| 交互式返回与 Shell mini 状态冲突 | P1 | 播放器页面不做交互式 pop；先收 mini |
| HDS 转场在 API 20/非 HMS 不可用 | P1 | 标准 Navigation 回退 |
| 折叠/多窗转场卡顿 | P1 | resize 0ms；D |
| 页面转场与 Surface rect 更新竞争 | P0 | 播放器页面不同时做页面转场；V-07 统一 |

## 8. V-07 迷你→全屏共享元素/geometryTransition

- **优先级 / 里程碑**: P1 · M2（M1 只做全屏 + 硬切/淡入；mini 后置）
- **验收等级**: E（布局/状态/快照 fallback/减少动效）；D（真机 Surface 动画/黑帧/折叠/多窗）；C（HDS/材质/120Hz）
- **Owner**: V-07；**Related**: G-24、K-04/K-13、C-09/C-10/C-17/C-18、G-22/G-23、V-01/V-02/V-06/V-13

### 8.1 用户行为

全屏播放时返回收起到 mini，视频继续播放/暂停状态不变；点击 mini 回全屏，不黑屏、不重播、不重置进度；旋转/折叠/拖拽窗口时画面跟随目标区域，音频连续；动画可中断；减少动效时交叉淡入；关闭动效时直接切换。

### 8.2 架构决策

| 决策 | 内容 | 理由 |
|---|---|---|
| D-M1 | 根 `Stack` 常驻一个 `SurfaceHost`（`XComponent(SURFACE)`），mini/full 只改 `mode` 与目标 rect | 不重建 XComponent/解码器；SurfaceLease 保持 |
| D-M2 | **不直接把 `geometryTransition` 用在 XComponent/SURFACE 上** | Surface 内容不在 ArkUI 渲染树；官方未承诺；黑帧/拉伸风险 |
| D-M3 | 共享元素只作用于“占位容器 + 冻结帧快照”；真实 Surface 在动画期间按目标 rect 分批更新，结束后显示 | 兼顾视觉连续与 Surface 稳定 |
| D-M4 | mini 与 full 若在同一 `if/else` 分支，用同一 `geometryTransition` id 的占位容器；若两者同时存在（Shell overlay + 页面），用快照 overlay，不绑定两个活节点 | 一个 id 只能绑定两个组件 |
| D-M5 | PiP/投屏不使用本方案 | 系统转场/远端渲染；C-09/C-10/C-04/C-05 |
| D-M6 | 动画期间音频/时钟不暂停、不重建 Surface、不 re-prepare | 连续性 |

- 10 文档 G-24 已定“根 Surface + 单 lease”；本文只定动效编排，不改变 K-04 lease 语义。V-07/G-24/K-04。
- 若实测 `geometryTransition` 对占位容器也不稳定，降级为“快照 + 目标布局 320ms 曲线 + 结束切换”；仍好于直接改 Surface 布局。V-07。

### 8.3 动画阶段

**mini → full（目标 320ms，`motion.spring`；实际 settle 以完成回调为准，不写固定 timer）**

| 阶段 | 时间 | 动作 |
|---|---:|---|
| 0 | 0ms | 记录 mini rect/full rect；捕获冻结帧快照（缩放到 ≤4MB）；占位容器开始 geometryTransition 或手动 bounds 动画；真实 Surface 继续渲染 |
| 1 | 0–目标 320ms | 占位容器/快照从 mini 到 full；`SurfaceRectFollower` 每 2–3 帧（60Hz）或 4–6 帧（120Hz）更新 `setXComponentSurfaceRect`；目标 rect 与占位一致；实际 settle 以完成回调/帧稳定为准，不设固定 timer |
| 2 | settle 完成（目标约 320ms） | 显示真实 Surface（rect 已到位）；快照 80ms 淡出；清理快照/占位 |
| 3 | settle 后 0–80ms | OSD 200ms 淡入；恢复可交互 |

**full → mini（目标 280ms，`motion.spring`；实际 settle 以完成回调为准）**

| 阶段 | 时间 | 动作 |
|---|---:|---|
| 0 | 0ms | 捕获冻结帧；占位从 full 到 mini |
| 1 | 0–目标 280ms | 更新 surface rect（同上）；音频继续；实际 settle 以完成回调/帧稳定为准，不设固定 timer |
| 2 | settle 完成（目标约 280ms） | 显示真实 Surface；快照 80ms 淡出；mini 控件 150ms 淡入 |

- 黑帧目标 ≤1 帧；D 未验收。若 Surface rect 更新导致 buffer 重建/黑帧，减少更新次数到 0/50%/100% 三点，并延长快照覆盖到 400ms。V-07。
- 动画期间不改变 Surface 尺寸到 0；最小 rect 1×1；避免 Surface 销毁。V-07/K-13。
- 折叠/多窗：先完成窗口 resize（0ms 重排），再启动 hero；不在 resize 中做 hero。V-07/C-17。
- 中断：用户再次点击 mini/返回时，从当前 rect/opacity 反向；不重置快照；总时长按剩余进度比例缩短（最短 120ms）。V-07。
- 减少动效：150ms crossfade；关闭：0ms；低端：150ms crossfade，不更新 rect 动画，直接到目标后显示。V-07/V-02。

### 8.4 快照与降级

| 方案 | API | 适用 | 限制 |
|---|---|---|---|
| 组件快照 | `componentSnapshot.getSync(id, {scale: 0.25})` @12 | UI/占位/封面 | 不抓 XComponent Surface；只能抓 UI/占位 |
| Surface 取帧 | `image.createPixelMapFromSurface(surfaceId, region)` @11 | 视频最后一帧 | DRM/secure/HDR 可能黑图/不支持；异步 |
| 主题占位 | 纯色/渐变 + 标题 | 快照失败/DRM | 不泄露内容；无黑帧 |
| 上一帧缓存 | 播放器维护 1 张降采样帧 | 快照失败 | 内存 ≤4MB |

- 快照必须在动画前完成；主线程 `getSync` 可能阻塞，优先异步 `get`/Surface 取帧；超时 16ms 则用主题占位。V-07。
- 快照分辨率按目标显示尺寸降采样（如 480×270）；不要 1080p 全尺寸；动画结束释放 PixelMap。V-07。
- DRM/`enableSecure(true)`/隐私内容：禁止快照；用不透明主题占位；动画仍可做，但不显示内容。V-07/X-03/X-12。
- HDR：快照可能 tone map 不一致；优先 Surface 取帧；失败用 SDR 占位，避免亮度跳变。V-07/K-22。

### 8.5 实现方案（伪代码）

```ts
enum SurfaceMode { Hidden, Mini, Full, PiP, Cast, Preview }

class SurfaceMotionController {
  async expand(from: Rect, to: Rect): Promise<void> {
    const snapshot = await this.captureSnapshotSafe(); // ≤16ms or theme placeholder
    this.snapshotVisible = true;
    this.placeholderRect = from;
    // spring 不写 duration；320 只是监控目标，完成由 onFinish/geometryTransition 回调触发。
    await new Promise<void>((resolve) => {
      this.ctx.animateTo({
        curve: MotionTokens.spring, // springMotion(0.35,0.86,0)
        onFinish: () => resolve()
      }, () => {
        this.placeholderRect = to;               // geometryTransition/manual bounds
        this.snapshotOpacity = 1;
        this.mode = SurfaceMode.Full;
      });
    });
    this.rectFollower.start(to, { everyFrames: 3, targetMs: 320 });
    this.liveSurfaceVisible = true;
    runMotion(this.ctx, MotionPolicy.fadeOut(), () => this.snapshotOpacity = 0);
    this.releaseSnapshot();
  }

  async collapse(from: Rect, to: Rect): Promise<void> {
    const snapshot = this.lastSnapshot ?? this.themePlaceholder();
    this.snapshotVisible = true;
    this.placeholderRect = from;
    await new Promise<void>((resolve) => {
      this.ctx.animateTo({
        curve: MotionTokens.spring,
        onFinish: () => resolve()
      }, () => {
        this.placeholderRect = to;
        this.mode = SurfaceMode.Mini;
      });
    });
    this.rectFollower.start(to, { everyFrames: 3, targetMs: 280 });
    // 完成后显示真实 Surface，快照 80ms 淡出
  }
}
```

- `rectFollower` 使用 `displaySync`（@11）或 `setInterval` 30/60Hz；读取占位目标 rect，调用 `setXComponentSurfaceRect`；单次 <2ms；超过预算跳过该帧。V-07。
- `geometryTransition` 路径：占位容器 `geometryTransition('hp-player-hero')`；在 `if/else` 两个分支使用同一 id；`follow: true` 用于常驻组件；状态变化包在 `animateTo({curve: MotionTokens.spring})` 中，**不写 duration**；真实 Surface 的显示/快照淡出由 `onFinish` 或 geometryTransition 完成回调触发。320/280ms 只用于监控/埋点，不作为切换 timer。V-07。
- 若平台 `onFinish` 在 spring 下不回调，必须用 `geometryTransition` 完成事件或 UI 帧稳定检测兜底；不得以固定 320ms 定时器直接切换 Surface。
- 若 `geometryTransition` 不生效/闪烁：关闭该路径，改手动 `position/width/height` + 快照；记录能力。V-07。
- 动画期间不调用 `AVPlayer.pause()`/`reset()`；不改 `surfaceId`；只改 rect；结束后重报 `videoSizeChange`。V-07。

### 8.6 HarmonyOS API

| API | @since | 权限 | 说明 |
|---|---:|---|---|
| `XComponent`/`XComponentController` | 8/9 | 无 | 根 Surface |
| `getXComponentSurfaceId` | 9 | 无 | 只创建一次 |
| `setXComponentSurfaceRect` | 12 | 无 | px；offset 相对 XComponent |
| `onSurfaceCreated/Changed/Destroyed` | 12 | 无 | SurfaceLoss 恢复 |
| `AVPlayer.surfaceId` | 9 | 无 | initialized 首次；prepared/playing/paused/completed/stopped 可更新 |
| `geometryTransition(id, options?)` | 7/11 | 无 | 占位容器；一个 id 两个组件；`follow` @11 |
| `TransitionEffect` | 10 | 无 | 快照/占位淡出 |
| `componentSnapshot.getSync` | 12 | 无 | `SnapshotOptions.scale` @12 |
| `image.createPixelMapFromSurface` | 11 | 无 | 视频帧；DRM 受限 |
| `UIContext.animateTo` | 10 | 无 | hero |
| `displaySync` | 11 | 无 | rect follower 帧回调 |
| `CommonMethod.motionBlur` | 12 | 无 | 可选；默认关闭；播放态禁用 |
| `accessibility.isAnimationReduceEnabledSync` | 23 | 无 | 减少动效；API 20 应用开关 |

- 无新增权限；phone/tablet/2in1；TV 无 mini/PiP；折叠/多窗 D。
- 错误：`setXComponentSurfaceRect` 参数错误/不支持；AVPlayer surface 绑定错误 5400101/5400102/5400105；SurfaceLoss 按 K-13。
- `componentSnapshot` 不抓 XComponent；视频帧用 `createPixelMapFromSurface`；官方明确截图/视频流不用 `componentSnapshot`。V-07。

### 8.7 最佳实践

- 不重建 XComponent、不重建 AVPlayer、不重新 prepare；只改 rect/布局。V-07/G-24。
- Surface rect 更新不是越频繁越好；每 2–3 帧足够；每帧更新可能触发 buffer 重建/撕裂。V-07。
- 快照只用于“遮住切换瞬间”；不要用快照当视频层长期显示。V-07。
- 动画期间保持音频时钟；不暂停；不 seek；不切轨。V-07/03。
- mini 尺寸不要小于解码最小可显示区域；极小窗口用暂停+封面，不渲染视频。V-07/G-24。
- 播放态禁用 blur/材质/阴影叠层；mini 圆角 12vp，阴影只在非播放态。V-07/V-13。
- 快照必须释放；100 次进出无内存增长；PixelMap 不跨页面缓存。V-07。

### 8.8 最新特性

- API 12：`setXComponentSurfaceRect`/`onSurfaceCreated` 是根宿主方案基础。
- API 20：HDS/材质可用但不参与 hero；`display.supportedRefreshRates` 可决定 120fps。
- API 23：减少动效；API 26：`uiMaterial` 不用于播放态；`Tabs.barFloatingStyle` 不影响 mini。
- 折叠/多窗：`display.convertGlobalToRelativeCoordinate`（@20，待验证）可用于跨屏坐标；不承诺。V-07/G-22。

### 8.9 动效/视觉/触觉

hero 使用 `motion.spring`（320/280ms 仅为监控目标，不写 duration）；快照与真实 Surface 交叉 80ms；mini 展开/收起可选 soft 触觉；播放态无 blur/材质；减少动效 150ms crossfade。V-07/G-19。

### 8.10 失败/降级

| 失败 | 降级 |
|---|---|
| `geometryTransition` 不生效/闪烁 | 手动 bounds + 快照；记录能力 |
| Surface rect 更新黑帧 | 减少更新点（0/50%/100%）；延长快照；D |
| 快照失败/DRM | 主题占位；不泄露内容；仍可切换 |
| Surface 丢失 | K-13：flush、重建、恢复；音频不断 |
| 动画中旋转/折叠 | 取消 hero，0ms 重排，目标显示；不黑屏 |
| 用户中断 | 从当前进度反向；最短 120ms；不重置 |
| 120Hz 请求失败 | 60fps；不重试 |
| PiP/投屏冲突 | 停止 hero；系统转场；C-09/C-10 |

### 8.11 性能预算

| 指标 | 目标 | 方法 | 等级 |
|---|---|---|---|
| mini→full | 320ms，60fps（120 能力依赖） | 录屏/相机 | D |
| full→mini | 280ms，60fps | 录屏/相机 | D |
| 黑帧 | ≤1 帧 | 240fps 相机 | D |
| 快照 | ≤16ms，≤4MB | 打点/Profiler | E/D |
| rect 更新 | ≤2ms/次；每 2–3 帧 | 打点 | D |
| Surface 重绑 | <100ms | hitrace | D |
| 音频连续性 | 无中断/无重播 | 日志/听测 | D |
| 内存 | 100 次进出无增长 | Profiler | D |

### 8.12 测试与验收

- E：mini/full 布局、状态保持、快照 fallback、空 surface、减少动效、关闭动效、100 次切换、无崩溃。
- D：真机 1080p30/4K、黑帧、音频连续、旋转/折叠/半折、2in1 拖拽窗口、SurfaceLoss 注入、PiP/cast 互斥、100 次进出、120Hz。
- 通过：无黑屏/重播/进度重置；音频连续；mini 不遮底栏；Surface 恢复 <500ms；黑帧 ≤1；D 未验收。
- 证据：240fps 录屏 + hitrace + Profiler + 音频回环；未验收。

### 8.13 风险/Spike

| 风险 | 级别 | 处置 |
|---|---|---|
| XComponent/SURFACE 上 geometryTransition 行为未知 | P0 | 不用它直接做 Surface；只占位/快照；真机 Spike |
| Surface rect 动画导致 buffer 重建/黑帧 | P0 | 分批更新；快照覆盖；D 验证 |
| 快照对 DRM/HDR/secure 失败 | P0 | 主题占位；不泄露；D |
| 折叠/多窗坐标转换 | P1 | 先 resize 后 hero；待验证 |
| 120Hz 下 rect follower 压力 | P1 | 降频更新；60fps 回退 |
| 中断反向导致 Surface 抖动 | P1 | 从当前 rect 继续；最短 120ms |
| PiP/cast 与根 Surface lease 冲突 | P0 | 禁止 hero；C-09/C-10 联调 |

## 9. V-08 列表/卡片/海报墙/播放列表动效

- **优先级 / 里程碑**: P1 · M2（M1 只做基础列表/队列）
- **验收等级**: E（布局/动画/减少动效/1 万条功能）；D（大图解码/滚动/拖拽/真机掉帧）；C（HDS/材质/120Hz）
- **Owner**: V-08；**Related**: L-15/L-16/L-12/L-11、G-16/G-20、L-09/L-10、T-12、V-01/V-02

### 9.1 用户行为

媒体库/海报墙首屏卡片轻微淡入上移，滚动时不再逐项动画；按压卡片轻微缩小；选中勾选；播放列表/队列可拖拽排序、删除、聚拢；拖拽有预览和轻触觉；1 万条库滚动不卡、不逐项建节点；减少动效时直接更新。

### 9.2 媒体库列表/海报墙

| 元素 | 规格 |
|---|---|
| 首屏卡片进入 | 150ms 淡入 + 4vp 上移，`motion.standard`；每行 stagger 20ms，最多 6 行（120ms） |
| 滚动中 | 不逐项动画；不复用入场；不改变 opacity |
| 按压 | scale 0.97，120ms；松开回到 1；无 spring |
| 选中/勾选 | 150ms 背景/勾选过渡；不缩放卡片 |
| 封面加载 | 150ms 交叉淡入；低端直接显示；占位不闪烁 |
| 封面缺失 | 渐变占位+首字；静态；不播放动画 |
| 列数切换 | 200ms 内容淡入；不逐卡动画 |
| 下拉刷新 | 200ms 指示器；不弹跳 |
| 骨架屏 | 1200ms 脉冲；仅首屏；低端静态；300ms 内消失 |
| 10k 库 | 分页 50；`cachedCount` 20（低端 8）；固定卡片高；`@Reusable` |
| 悬停（2in1） | 120ms 遮罩/按钮淡入；不缩放布局 |

- 卡片 2:3、最小宽 120vp；封面解码到显示尺寸；滚动不做 blur/阴影；标题单行省略。V-08/L-16。
- 首屏 stagger 只对可见前 6 行；不要对 100 项做延迟；避免 120ms 后用户已滚动。V-08。
- 低端/减少动效：无 stagger/crossfade；直接显示；骨架静态。V-08/T-12。

### 9.3 播放列表/队列

| 交互 | 规格 |
|---|---|
| 面板打开 | 300ms `motion.panel`（标准曲线，不写 spring）；底部 sheet |
| 面板关闭 | 200ms 淡出/下滑；不反弹 |
| 新增项 | 200ms 淡入 + 从 0.96 scale 到 1；现有项位移 200ms |
| 删除项 | 200ms 高度收起 + 淡出；后续项 200ms 上移 |
| 拖拽开始 | 长按 300ms；预览 scale 1.02、阴影 12vp；一次 soft 触觉 |
| 拖拽移动 | 跟手，无动画；自动滚动到边缘（阈值 48vp，速度 8vp/帧）；不逐帧触觉 |
| 拖拽放下 | 200ms 归位/让位；一次 soft 触觉；不弹跳 |
| 拖拽取消 | 200ms 回原位；不震动 |
| 当前项高亮 | 150ms 背景/左侧条；切集 150ms 淡入 |
| 多选 | 150ms 勾选/背景；不缩放列表 |
| 滑动删除 | 200ms 露出/收起；确认后 200ms 删除 |
| 搜索过滤 | 150ms 结果淡入；不做逐项位移 |
| 聚拢（批量添加） | 现有项 200ms 位移；新项 150ms 淡入；>50 项不做 stagger |

- 拖拽只在编辑态/长按后启用；普通滚动不触发拖拽。V-08/G-16。
- 当前项不可静默删除；删除当前项先切下一项，再 200ms 更新。V-08/G-16。
- 1 万条队列滚动 60fps；不一次性建节点；`LazyForEach` + 稳定 key；`@Reusable`/`@ReusableV2`（门控）。V-08/L-15。
- 同屏并行动画 ≤8；批量操作（>8 项）只做透明度/直接更新；避免布局动画风暴。V-08。
- 播放态打开队列：面板 300ms，但视频不暂停；面板关闭后 OSD 3s；无 blur/材质。V-08/V-03。

### 9.4 实现方案（伪代码）

```ts
// 首屏卡片进入：只对可见前 6 行
function cardEnter(index: number): MotionSpec {
  const row = Math.floor(index / columns);
  if (row >= 6 || reduceMotion) return MotionSpec.instant();
  return MotionSpec.of({
    duration: 150,
    delay: row * 20,
    curve: MotionTokens.standard,
    from: { opacity: 0, translateY: 4 }
  });
}

// 队列拖拽
List() {
  ForEach(this.items, (item) => {
    ListItem() { QueueRow(item) }
      .transition(TransitionEffect.OPACITY.combine(
        TransitionEffect.translate({ y: 4 })
      ).animation({ duration: 200, curve: MotionTokens.standard }))
  }, (item) => item.fileKey)
}
.onItemDragStart((event, itemIndex) => this.dragPreview(itemIndex))
.onItemDragMove((event, itemIndex, insertIndex) => this.movePreview(itemIndex, insertIndex))
.onItemDrop((event, itemIndex, insertIndex, isSuccess) => this.commitDrop(itemIndex, insertIndex, isSuccess))
```

- `TransitionEffect.combine`/`animation` 的可用组合以 SDK 26 为准；若某组合不支持，用 `opacity/translate` 属性 + `animateTo` 替代。V-08。
- 拖拽预览用 `CustomBuilder`/`componentSnapshot` 生成；预览不要每帧重建；移动只改位置。V-08。
- 数据更新在 `onItemDrop` 一次性提交；动画只做视觉；失败回滚数据到原位置。V-08。
- 1 万条：分页/分段；`cachedCount` 20/8；固定高度；禁止 `onAreaChange` 每项；`LazyForEach` 内存优化（@26 门控）。V-08/L-15。

### 9.5 HarmonyOS API

| API | @since | 权限 | 说明 |
|---|---:|---|---|
| `List`/`ListItem`/`ListItemGroup` | 7/7/10 | 无 | 列表/分组 |
| `Grid`/`GridItem` | 7/8 | 无 | 海报墙 |
| `LazyForEach` | 7 | 无 | 虚拟化 |
| `List.onItemDragStart/onItemDragMove/onItemDrop` | 8 | 无 | 拖拽排序 |
| `Grid.editMode` | 8 | 无 | 网格拖拽编辑 |
| `List.editMode` | 7（deprecated 9） | 无 | 不采用；用 `onItemDrag*` |
| `ListItem.swipeAction` | 9 | 无 | 滑动删除 |
| `@Reusable` | 10 | 无 | 复用 |
| `@ReusableV2` | 18 | 无 | V2 复用；门控 |
| `CommonMethod.renderGroup` | 10 | 无 | 动画容器 |
| `CommonMethod.motionBlur` | 12 | 无 | 默认关闭；滚动/播放态禁用 |
| `TransitionEffect` | 10 | 无 | 插入/删除 |
| `Tabs.animationDuration` | 7 | 无 | 列表所在 Tab 切换 |
| `UIContext.animateTo` | 10 | 无 | 交互动画 |
| `componentSnapshot` | 10/12 | 无 | 拖拽预览/快照 |
| `accessibility.isAnimationReduceEnabledSync` | 23 | 无 | 减少动效；API 20 应用开关 |

- 无新增权限；phone/tablet/2in1；TV 只焦点列表，无拖拽/长按；折叠/多窗 D。
- `List.editMode` 已废弃，禁止使用；用 `onItemDragStart/onItemDrop` 或 `Grid.editMode`（@8）。V-08。

### 9.6 最佳实践

- 滚动中不做任何逐项动画/阴影/blur；卡片固定高度；`syncLoad(false)`；图片解码到显示尺寸。V-08/L-16。
- `LazyForEach` key 稳定（fileKey），不要用索引；数据变更用 `notifyDataAdd/Delete/Move`，不要全量刷新。V-08/L-15。
- 拖拽只改预览位置，不每帧写数据；drop 时一次提交；失败回滚。V-08/G-16。
- 批量操作 >8 项：不做 stagger/位移；只更新数据 + 局部淡入；避免布局抖动。V-08。
- 1 万条列表：分页 + 固定高度 + `cachedCount` + 低端降档；不一次性 `getAllObjects`。V-08/L-15。
- 海报墙 2:3 裁切可能损失竖屏视频画面；提供“原始比例”设置（L-16 风险）。V-08/L-16。
- 播放态列表无 blur/材质；队列面板无阴影；减少动效 0ms。V-08/V-13。

### 9.7 最新特性

- API 10/18：`@Reusable`/`@ReusableV2`；API 26 `LazyForEachOptions.memoryOptimizationStrategy`（06 G-16 提到，@26 门控）可降低大列表内存。
- API 26 `Tabs.barFloatingStyle` 可做底栏悬浮，不影响列表动效；HDS 列表非唯一路径。
- API 23 减少动效；API 20 无系统减少动效。
- 结论：列表动效不依赖高版本 API；优先标准 ArkUI + 虚拟化。V-08。

### 9.8 动效/视觉/触觉

本文即列表/卡片/队列规格；触觉仅在长按拖拽开始/放下/删除确认各一次 soft；滚动无触觉；减少动效无 scale/stagger。V-08/G-19。

### 9.9 失败/降级

| 失败 | 降级 |
|---|---|
| 10k 滚动卡顿 | 分页/分段；低端列数上限 4；关闭 crossfade/stagger |
| 拖拽数据错位 | drop 一次性提交 + 回滚；显示 toast |
| 封面解码失败 | 占位 + 断链角标；不重试循环 |
| 内存压力 | 清空缩略图 LRU、取消后台队列；列表占位 |
| 减少动效 API 不可用 | 应用开关；0ms |
| 拖拽中滚动 | 自动滚动阈值 48vp；松手停止；不震动 |
| 删除当前项 | 先切下一项再删；不静默 |
| 列表动画 >8 项 | 关闭 stagger/位移；只淡入 |

### 9.10 性能预算

| 指标 | 目标 | 方法 | 等级 |
|---|---|---|---|
| 首屏 20 张 | ≤600ms | 打点/Profiler | D |
| 滚动 | 60fps，掉帧 <1% | PerfTest/Profiler | D |
| 单张封面解码 | ≤6ms（360×540） | 打点 | D |
| 列数切换 | ≤200ms | 打点 | E |
| 队列打开 1k | ≤250ms | 打点 | E |
| 10k 滚动 | 60fps（D） | PerfTest | D |
| 内存 | 海报 ≤48MB；队列元数据 ≤30MB/10k | Profiler | D |
| 拖拽 | 跟手，60fps | 录屏 | D |

### 9.11 测试与验收

- E：0/1/100/10000 条；手机/平板/折叠/2in1 断点；横竖屏；深浅/AMOLED；封面缺失/损坏；长按多选；拖拽排序/取消/删除当前项；搜索过滤；减少动效；大字体；三语/RTL。
- D：真机滚动 60s、1 万条、拖拽手感、封面解码、折叠/多窗、内存 30min。
- 通过：无错位/白块 >300ms；列数正确；内存稳定；拖拽数据一致；D 未验收。
- 证据：录屏 + Profiler + PerfTest + `uitest dumpLayout`。

### 9.12 风险/Spike

| 风险 | 级别 | 处置 |
|---|---|---|
| 10k 列表逐项动画导致卡顿 | P1 | 只首屏；>8 项关闭；分页 |
| 拖拽与滚动手势冲突 | P1 | 长按 300ms 后启用；自动滚动阈值；D |
| 海报墙大图解码 | P1 | 显示尺寸解码；低端 240px；D |
| `@Reusable` 复用状态错乱 | P1 | 稳定 key；重置状态；D |
| 折叠/多窗列数变化 | P1 | 断点重排；0ms；D |
| 队列当前项删除 | P1 | 先切下一项；确认；不静默 |

## 10. 触觉与音效（G-19 协同）

> 里程碑口径：G-19 完整触觉/音效系统为 P1·M2；M1 只保留 P0 控件所需的确认类触觉（soft/clock/hard），不做音效、不做完整触觉设置页。V-04/G-19。

### 10.1 触觉映射

| 动作 | Token | effectId | Usage | 次数 | 条件 |
|---|---|---|---|---|---:|
| 播放/暂停 | `haptic.confirm` | `haptic.effect.soft` | `physicalFeedback` | 1 | 状态真正改变 |
| 锁定/解锁 | `haptic.confirm` | `haptic.effect.soft` | `physicalFeedback` | 1 | 成功/开始 |
| 设 A/B | `haptic.confirm` | `haptic.effect.soft` | `physicalFeedback` | 1/点 | 设置成功 |
| 书签 | `haptic.confirm` | `haptic.effect.soft` | `physicalFeedback` | 1 | 保存成功 |
| 切集 | `haptic.confirm` | `haptic.effect.soft` | `physicalFeedback` | 1 | 切集成功 |
| seek 每 5s | `haptic.tick` | `haptic.clock.timer` | `physicalFeedback` | 1/5s | 目标变化跨 5s |
| 逐帧步进 | `haptic.tick` | `haptic.clock.timer` | `physicalFeedback` | 1/步 | 每步 |
| 亮度/音量边界 | `haptic.boundary` | `haptic.effect.hard` | `physicalFeedback` | 1/到达 | 0/100，离开不震 |
| 缩放 1×/3× | `haptic.boundary` | `haptic.effect.soft` | `physicalFeedback` | 1/到达 | 到达边界 |
| 长按倍速开始/结束 | `haptic.confirm` | `haptic.effect.soft` | `physicalFeedback` | 1+1 | 开始/松开 |
| 拖拽开始/放下 | `haptic.confirm` | `haptic.effect.soft` | `physicalFeedback` | 1+1 | 编辑态 |
| 删除确认 | `haptic.confirm` | `haptic.effect.soft` | `physicalFeedback` | 1 | 确认 |
| 错误首次/重试失败 | `haptic.fail` | `haptic.notice.fail` | `notification` | 1 | 用户主动重试失败 |
| 成功（投屏连接/保存） | `haptic.success` | `haptic.notice.success` | `notification` | 1 | 成功 |
| DRM/不支持 | `haptic.warning` | `haptic.notice.warning` | `notification` | 1 | 首次提示 |

- 禁止：拖动每帧、每 1s、滚动列表、HUD 淡入淡出、普通按钮点击（避免噪音）、自动重连每次、静音/省电模式（默认关闭）。
- 去抖 80ms；队列最多 1；同一动作 300ms 内只发一次；`startVibration` 失败 no-op。V-04/G-19。
- 用户开关 `feedback.haptics` 优先；系统静音/勿扰策略尊重；减少动效不自动关闭触觉；触觉独立开关。V-02/G-19。
- `isSupportEffectSync` 启动时缓存；不支持则设置项置灰；模拟器无马达 no-op。V-04/G-19。
- 强度：默认 `intensity` 不设置/100；不要用 100 连续震动；错误/警告用 notice 级别，不用长震。V-04。
- 与音频共振：不在低频重音时震动；不在播放开始瞬间连续震。V-04/A-04。

### 10.2 音效

| 项 | 决策 |
|---|---|
| M1 | 默认无 UI 音效；不使用点击音/弹出音 |
| 原因 | SDK 26 未发现 `@ohos.multimedia.soundPool`；AVPlayer/AudioRenderer 会与媒体音频/焦点竞争；播放态音效会遮挡内容 |
| 后续（P2） | 如做，使用低音量（≤0.15）、短 PCM、通知类流/独立音量、播放中禁用；必须真机验证不打断音频焦点；标“待验证” |
| 现有系统音 | 使用系统提供的音量面板/触觉；不自造仿冒系统音 |
| 隐私 | 音效不含语音/内容；不录音；不申请麦克风 |

- 触觉是主要反馈通道；音效不是 P0/P1 需求。V-04/G-19。
- 若未来引入第三方音效资源，必须确认许可证（CC0/OFL 等）并记录 NOTICE；不得使用 GPL 音频库。V-04/X-11。

### 10.3 API 与权限

| API | @since | 权限 | 说明 |
|---|---:|---|---|
| `vibrator.startVibration(effect, attribute)` | 9 | `ohos.permission.VIBRATE` | system_grant/normal @7；错误 201/401/801/14600101 |
| `vibrator.stopVibration` | 9 | 同上 | 停止长震；本项目不用长震 |
| `vibrator.isSupportEffectSync` | 12 | 同上 | 启动缓存 |
| `vibrator.HapticFeedback` | 12 | 同上 | soft/hard/sharp/notice.success/fail/warning |
| `VibratePreset.intensity` | 12 | 同上 | 0–100；默认 100 |
| `VibrateAttribute.usage` | 9 | 同上 | `physicalFeedback`/`notification` |
| `vibrator.getVibratorInfoSync` | 19 | 同上 | 可选；设备能力 |
| `Slider.enableHapticFeedback` | 18 | VIBRATE | 进度条原生触觉；可选 |
| `AudioRenderer` | 8 | 无 | 未来音效；当前不用 |
| `AVPlayer` | 9 | 无 | 媒体播放；不用作 UI 音效 |

- 无新增权限；VIBRATE 为 system_grant/normal，不需要运行时弹窗；但用户可关闭。
- 设备：手机/平板/2in1 可能有马达；模拟器无马达；TV 遥控无触觉。V-04。

### 10.4 测试与验收

- E：触觉开关；播放/暂停、锁定、A/B、书签、切集、seek 每 5s、边界、长按倍速；日志计数 ≤10/min；去抖；模拟器 no-op 不崩溃；音效默认无。
- D：真机触觉强度/手感、静音/勿扰、省电模式、蓝牙/外放、连续 100 次无队列堆积。
- 通过：只在确认类触发；不连续震；用户关闭后不再触发；无 ANR。D 未验收。

## 11. 播放态/浏览态与设备降级

### 11.1 播放态规则（强制）

| 规则 | 说明 |
|---|---|
| 禁止实时 blur/材质 | `backgroundEffect`/`backgroundBlurStyle`/`hdsMaterial`/`uiMaterial` 全部关闭；可读性用 scrim |
| 禁止粒子/点光源/流光 | 不加载 `HdsVisualComponent`/hdsEffect 重特效 |
| 禁止 motionBlur | `motionBlur` 只在浏览态拖拽/hero，播放态 0 |
| 禁止大面积共享元素 | 只允许 V-07 hero（且用快照/占位），不做卡片飞入 |
| 只做合成属性 | opacity/translate/scale；不改 width/height/padding |
| 帧率优先 | OSD/HUD 60；hero 120 能力依赖；不因 UI 动画改视频时钟 |
| 音频连续 | 动画不 pause/reset/seek/re-prepare |
| 省电 | 后台/息屏/投屏/PiP 不做装饰动画 |

### 11.2 浏览态规则

- 允许 300ms 页面转场、300ms 面板 `motion.panel`（不写 spring）、首屏卡片 stagger、封面 crossfade；材质/光效按 V-13/91 门控。
- 仍禁止滚动中 blur/阴影/逐项动画；仍受并发/预算限制。
- HDS/材质只在非 video active 的设置/详情等页；不进入首屏关键路径；video active 时无条件 OFF，不按路由页类型收窄。V-10/V-11/V-13。

### 11.3 设备/形态降级矩阵

| 设备/形态 | 完整动效 | 减少/关闭 | 关键限制 |
|---|---|---|---|
| 手机 API 20 | OSD/HUD/页面/列表；无系统减少动效 | 应用开关 | 无 hdsMaterial/uiMaterial；HDS 可用但门控 |
| 手机 API 23 | 同上 + 系统减少动效 + hdsMaterial | 系统/应用 | hdsMaterial 设备差异 |
| 手机 API 26 | 同上 + uiMaterial/ImmersiveMaterial（浏览态） | 系统/应用 | 播放态仍禁用材质 |
| 平板 | 页面/分栏/列表；键盘焦点 | 系统/应用 | 不做单手；多窗口 D |
| 折叠展开 | 重排 0ms；不跨折痕 hero | 系统/应用 | Surface rect/坐标 D |
| 折叠半折 | 上画面/下控制；0ms/150ms 淡入 | 系统/应用 | 悬停姿态 D |
| 2in1 | hover 120ms；窗口 resize 0ms；键盘焦点 | 系统/应用 | 不强制横屏；最小窗口 |
| TV M3 | 焦点 150ms/淡入；无触摸/PiP/HDS | 应用 | 10ft；遥控 D |
| 模拟器 | 仅 E：布局/状态/应用开关 | 应用开关 | 无马达/硬解/120Hz/系统减少动效 |
| 低端/热节流 | 150ms 淡入；无 spring/blur/motionBlur | 自动/用户可覆盖 | T-12 分级 |
| 省电模式 | 关闭装饰动画/无限 spinner | 自动 | 保留状态反馈 |

### 11.4 降级顺序

```
1. 关闭 HDS 材质/光效（V-10~V-13）
2. 关闭 blur/backgroundEffect/motionBlur
3. 关闭共享元素/hero（改 150ms crossfade）
4. 关闭列表 stagger/crossfade（只首屏淡入）
5. 降低 spinner 为静态/低频
6. 降帧率 120→60，OSD/HUD cap 60
7. 保留 opacity/状态文案/触觉（最后才关）
```

- 降级可逆；用户设置可覆盖低端判断（T-12）；不因降级改变功能正确性。V-02/V-13。
- 每次启动重新评估内存/热状态；热节流动态降级并提示一次。V-02/T-12。

## 12. 性能预算与测量（T-11/T-12/T-13 协同）

### 12.1 指标定义

| 指标 | 定义 | 采集 |
|---|---|---|
| UI 帧时间 | 相邻 `displaySync`/Vsync 时间戳差 | `displaySync` @11、Profiler Frame |
| 掉帧率 | 超过刷新周期的帧数 / 总帧数 | Profiler/PerfTest/SmartPerf |
| 卡顿帧 | 60Hz >16.7ms；120Hz >8.3ms | 同上 |
| 严重卡顿 | >2× 刷新周期（33.4ms/16.7ms） | 同上 |
| 动画启动延迟 | 输入 Down → 首帧变化 | 240fps 相机/日志 |
| OSD 帧成本 | OSD 动画期间 UI 线程 + GPU | Profiler |
| 触觉频率 | 次/分钟；去抖 | 应用计数 |
| 刷新率切换 | 次/秒；目标/实际 | `display` 日志 |
| 内存 | PSS/快照 PixelMap | `hidebug.getPss` @8/Profiler |
| 功耗 | 整机/应用平均功率 | 外部功率计；电池估算仅参考 |
| 热等级 | `thermal.ThermalLevel` | `thermal` @8 |

- 所有报告给 P50/P95/最大值；样本 <5 次不给 P95；模拟器只做相对比较，不写绝对达标。V-01/T-11。
- UI 动效掉帧与视频播放掉帧分开报告；不得用视频掉帧掩盖 UI 卡顿，反之亦然。V-01/03/13。

### 12.2 预算表

| 场景 | 预算 | 测量 | 等级 |
|---|---|---|---|
| OSD 显隐 | ≤4ms/帧；60fps；启动 ≤80ms | Profiler/相机 | D |
| HUD | ≤2ms/JS 次；60fps；启动 ≤80ms | Profiler/打点 | E/D |
| 页面 push/pop | 60fps；P95 ≤16.7ms；启动 ≤100ms | Profiler/相机 | D |
| mini/full | 60fps；120 能力依赖；黑帧 ≤1；快照 ≤16ms | 录屏/相机 | D |
| 列表/海报墙 | 60fps；掉帧 <1%；首屏 20 张 ≤600ms | PerfTest/Profiler | D |
| 队列 1k | 打开 ≤250ms；滚动 60fps | 打点 | E/D |
| 10k 库 | 滚动 60fps；内存 ≤180MB（含缩略图，07 口径） | PerfTest | D |
| 减少动效 | CPU <1%；无动画 | Profiler | E |
| 触觉 | ≤10 次/min；去抖 80ms | 日志 | E |
| 内存 | OSD ≤200KB；快照 ≤4MB；页面 ≤2MB；海报 ≤48MB | Profiler | D |
| 刷新率切换 | ≤0.5 次/s | 日志 | D |
| 功耗 | 播放 + OSD 动画无明显增量 | 功率计 | D |

- **GPU/CPU 拆分目标**：OSD UI 线程 ≤4ms、GPU ≤4ms；HUD UI ≤2ms、GPU ≤2ms；页面转场 UI ≤8ms、GPU ≤8ms；列表滚动 UI ≤8ms、GPU ≤8ms；hero UI ≤8ms、GPU ≤8ms（120Hz 时按 8.3ms 帧预算减半）。以 DevEco Profiler Frame/GPU 与 SmartPerf 为准；模拟器数据只做相对比较，不作为绝对证据。V-03~V-08/T-11。
- **掉帧口径**：60Hz 超过 16.7ms、120Hz 超过 8.3ms 记为卡顿帧；掉帧率 = 卡顿帧/总帧；严重卡顿 >2× 刷新周期。UI 动效与视频播放的掉帧分开报告。V-01/03/13。

### 12.3 工具与命令

| 工具 | 用途 | 命令/入口 | 限制 |
|---|---|---|---|
| DevEco Profiler | Frame/CPU/GPU/Memory/Launch/Energy | DevEco Studio 26.0.0.105 | 版本写入证据 |
| SmartPerf | CPU/GPU/FPS/RAM/温度 | 设备侧 daemon | 设备差异 |
| `PerfTest` | 页面切换/列表 FPS/代码段 | `@ohos.test.PerfTest` @20 | 仅测试构建；不可并发 |
| `hiTraceMeter` | 自定义 span | `@ohos.hiTraceMeter` @8；span `HP.motion.*` | Release 关闭/低频 |
| `displaySync` | UI 帧回调 | `@ohos.graphics.displaySync` @11 | 不驱动 AVPlayer |
| hitrace | 系统 trace | `hdc shell hitrace -t 10 -b 8192 gfx graphic view ace input`（类别以 `hitrace -h` 为准） | 类别/缓冲随设备 |
| 高速相机 | 首帧/黑帧/掉帧 | 240fps，叠加时间码 | 需人工判读 |
| `hdc` | 安装/日志/截图/UI 测试 | `hdc list targets -v`、`hdc shell uitest screenCap`、`hdc shell aa test` | 命令随设备版本变化 |
| `hidebug` | PSS/CPU | `getPss` @8/`getCpuUsage` @9 | 仅调试/测试 |
| `thermal` | 热等级 | `getThermalLevel` @8 | 设备差异 |

### 12.4 E/D/C 证据要求

- **E（模拟器）**：布局/状态/应用开关/token 单测/日志/截图；不写“硬解/120Hz/触觉/系统减少动效达标”。模拟器 1080p30 H.264 只做功能与相对回归。V-01~V-08/T-06。
- **D（真机）**：5 次冷/热启动、5 次动画、240fps 录屏、Profiler/hitrace、触觉手感、折叠/多窗、系统减少动效、读屏；报告设备/构建/片源/日期/P50/P95。D 未验收。V-01~V-08/T-13。
- **C（能力依赖）**：HDS/材质/120Hz/触觉效果/LGPL 不受影响；先探测再承诺；不支持则隐藏/降级。V-02/V-06/V-07/V-13。
- 证据目录建议：`evidence/motion/<case-id>/{screen.mp4, trace.ftrace, profiler.png, log.txt, device.txt}`；由 T-06 统一索引。V-01~V-08/T-06。

## 13. API 20/23/26 动效特性映射

> 版本口径：HarmonyOS 6.0 = API 20，6.1 = API 23，7.0 = API 26。`@since` 指 SDK 注释 API 版本，不指产品版本。API 20 设备不能静态引用 @23/@26 符号；用 `deviceInfo.sdkApiVersion` 门控，`canIUse` 只查 syscap。

| 能力 | API | @since | API 20 | API 23 | API 26 | 门控/降级 |
|---|---|---:|---|---|---|---|
| 显式动画 | `UIContext.animateTo` | 10 | 有 | 有 | 有 | 全局 `animateTo` @7 deprecated 18 |
| 立即派发 | `UIContext.animateToImmediately` | 12 | 有 | 有 | 有 | 无 |
| 关键帧 | `keyframeAnimateTo` | 11 | 有 | 有 | 有 | 无 |
| 贝塞尔 | `curves.cubicBezierCurve` | 9 | 有 | 有 | 有 | 无 |
| 弹簧 | `curves.springMotion` | 9 | 有 | 有 | 有 | duration 无效 |
| 响应弹簧 | `responsiveSpringMotion` | 9 | 有 | 有 | 有 | 保留默认 |
| 物理弹簧 | `springCurve` | 9 | 有 | 有 | 有 | 不与 springMotion 混用 |
| 插值弹簧 | `interpolatingSpring` | 10 | 有 | 有 | 有 | 同上 |
| 期望帧率 | `AnimateParam.expectedFrameRateRange` | 11 | 有 | 有 | 有 | 120 需设备支持 |
| 帧回调 | `displaySync` | 11 | 有 | 有 | 有 | 不驱动视频 |
| 共享元素 | `geometryTransition` | 7/11 | 有 | 有 | 有 | 不直接用于 XComponent；Spike |
| 页面自定义转场 | `Navigation.customNavContentTransition` | 11 | 有 | 有 | 有 | 交互字段 @12 |
| 目的地自定义转场 | `NavDestination.customTransition` | 15 | 有 | 有 | 有 | curve 只 `Curve` |
| 系统转场类型 | `NavDestination.systemTransition` | 14 | 有 | 有 | 有 | FADE/EXPLODE/SLIDE_RIGHT @15 |
| HDS 导航转场 | `HdsNavigation.customNavContentTransition` | 20 | 有 | 有 | 有 | HMS/设备门控；标准回退 |
| HDS 目的地转场 | `HdsNavDestination.customTransition/systemTransition` | 20 | 有 | 有 | 有 | 同上 |
| HDS 标题模式动画 | `HdsNavigation.enableModeChangeAnimation` | 20 | 有 | 有 | 有 | 同上 |
| HDS Tabs | `HdsTabs`/`animationDuration` | 20 | 有 | 有 | 有 | HMS/设备门控 |
| HDS 动画模式 | `HdsAnimationMode` | 23 | 无 | 有 | 有 | API 20 不调用；标准 Tabs |
| HDS 悬浮/迷你栏 | `HdsTabsFloatingStyle` | 23 | 无 | 有 | 有 | API 20 不调用 |
| HDS 材质 | `hdsMaterial` | 23 | 无 | 有 | 有 | 浏览态；播放态禁用 |
| HDS 效果 | `hdsEffect` | 20 | 有 | 有 | 有 | 播放态禁用重特效 |
| 材质 | `uiMaterial`/`ImmersiveMaterial` | 26 | 无 | 无 | 有 | `isImmersiveMaterialSupported` @26；播放态禁用 |
| 实时模糊 | `backgroundEffect` | 11 | 有 | 有 | 有 | 高开销；播放态禁用 |
| 模糊样式 | `backgroundBlurStyle` | 9 | 有 | 有 | 有 | `COMPONENT_*` @11；`policy` @14 |
| 组件模糊 | `blur` | 7 | 有 | 有 | 有 | 静态优先 |
| 运动模糊 | `motionBlur` | 12 | 有 | 有 | 有 | 需 onFinish；播放态禁用 |
| 渲染组 | `renderGroup` | 10 | 有 | 有 | 有 | 只包动画容器 |
| 减少动效查询 | `accessibility.isAnimationReduceEnabledSync` | 23 | 无 | 有 | 有 | API 20 应用开关 |
| 减少动效监听 | `onAnimationReduceStateChange` | 23 | 无 | 有 | 有 | 命名函数 + off |
| 动画缩放 | `settings.display.ANIMATOR_DURATION_SCALE` | 7（deprecated 21） | best-effort | best-effort | best-effort | 读取可能受限 |
| 触觉 | `vibrator.startVibration` | 9 | 有 | 有 | 有 | VIBRATE；设备差异 |
| 触觉 preset | `HapticFeedback` | 12 | 有 | 有 | 有 | 同上 |
| 触觉支持 | `isSupportEffectSync` | 12 | 有 | 有 | 有 | 同上 |
| 刷新率枚举 | `display.supportedRefreshRates` | 20 | 有 | 有 | 有 | 可选字段 |
| 组件快照 | `componentSnapshot.getSync` | 12 | 有 | 有 | 有 | 不抓 XComponent |
| Surface 取帧 | `image.createPixelMapFromSurface` | 11 | 有 | 有 | 有 | DRM/HDR 受限 |
| Surface rect | `setXComponentSurfaceRect` | 12 | 有 | 有 | 有 | px；每 2–3 帧 |
| 列表拖拽 | `onItemDragStart/onItemDrop` | 8 | 有 | 有 | 有 | 编辑态 |
| 网格编辑 | `Grid.editMode` | 8 | 有 | 有 | 有 | 编辑态 |
| 滑动删除 | `ListItem.swipeAction` | 9 | 有 | 有 | 有 | 无 |
| 复用 | `@Reusable`/`@ReusableV2` | 10/18 | 有 | 有 | 有 | V2 门控 |
| Tab 动画 | `Tabs.animationDuration` | 7 | 有 | 有 | 有 | 0 关闭 |
| Tab 悬浮 | `Tabs.barFloatingStyle` | 26 | 无 | 无 | 有 | 门控 |
| 导航栈限制 | `Navigation.configuration` | 26 | 无 | 无 | 有 | 非动效；不依赖 |

**映射结论**：

1. **API 20 已具备完整动效基础**：曲线/spring/geometryTransition/自定义页面转场/HDS 导航/触觉/Surface rect；缺少的是系统减少动效与 hdsMaterial/uiMaterial。V-01~V-08。
2. **API 23 的关键增量是“可访问性 + 材质”**：系统减少动效、hdsMaterial、HdsAnimationMode、HdsTabs 悬浮/迷你栏；不是新的曲线。V-02/V-06/V-10。
3. **API 26 的关键增量是材质**：uiMaterial/ImmersiveMaterial；`Navigation.configuration` 不是动效；未发现新的时长/曲线 API。V-13/V-11。
4. **禁止写法**：在 API 20 设备上静态 import `hdsMaterial`/`uiMaterial`/`isAnimationReduceEnabledSync`；用 `canIUse` 代替版本判断；把 HDS 当唯一路径；把材质当播放态可选项。V-01~V-13。

## 14. 测试用例与验收

### 14.1 用例表（M-01~M-30）

| ID | 场景 | 覆盖 ID | 等级 | 通过阈值 |
|---|---|---|---|---|
| M-01 | token 常量/单位/映射单测 | V-01 | E | 值一致；无分叉 |
| M-02 | MotionPolicy 六模式表驱动 | V-01/V-02 | E | 模式正确；优先级正确 |
| M-03 | OSD 显示/隐藏/自动隐藏 3s/5s | V-03/G-01 | E | 时长偏差 ≤1 帧 |
| M-04 | OSD 反向/中断/重复单击 | V-03 | E | 不闪白；从当前值反向 |
| M-05 | 读屏开启不自动隐藏 | V-03/G-13/T-03 | E（逻辑）/D（读屏） | 不隐藏；控件可读 |
| M-06 | 旋转/折叠前隐藏 OSD | V-03/G-08/G-11 | E/D | 无跳变；无遮挡 |
| M-07 | 手势 HUD seek 数值/5s 触觉 | V-04/G-04/G-19 | E | 目标误差 ≤1s；触觉 ≤10/min |
| M-08 | 亮度/音量边界触觉/退出恢复 | V-04/G-05 | E/D | 0/100 一次；亮度 -1 恢复 |
| M-09 | 长按倍速开始/松开/滑出 | V-04/P-05 | E | 恢复前值；HUD 不残留 |
| M-10 | HUD 与 OSD 互斥/切换 | V-04/V-03 | E | 不重叠；80ms 切换 |
| M-11 | 初始 loading 200ms 延迟 | V-05/G-02 | E | 快速首帧不显示；慢首帧显示 |
| M-12 | rebuffer 300ms/最短 300ms | V-05/G-02 | E | 不闪烁；不假进度 |
| M-13 | 错误卡/整页错误/重试 | V-05/G-15 | E | 200/250ms；可重试 |
| M-14 | 减少动效下 loading 静态 | V-02/V-05/T-04 | E | 无旋转；0ms |
| M-15 | 页面 push/pop/替换/返回 | V-06/G-21 | E | 300/250/200ms；无白屏 |
| M-16 | 交互式返回跟手/取消/完成 | V-06/G-21 | D | 无跳变；栈正确 |
| M-17 | HDS 不可用回退标准 Navigation | V-06/V-10 | E | 标准路径可用 |
| M-18 | mini→full 320ms/黑帧/音频 | V-07/G-24 | E/D | 黑帧 ≤1；音频连续 |
| M-19 | full→mini 280ms/中断反向 | V-07/G-24 | E/D | 无重播；进度保持 |
| M-20 | 快照失败/DRM 占位 | V-07/X-03 | E/D | 不泄露；不崩溃 |
| M-21 | 减少动效 mini/full 150ms crossfade | V-02/V-07 | E | 无 hero；无黑屏 |
| M-22 | 海报墙首屏 stagger/滚动不动画 | V-08/L-16 | E | 只首屏；滚动 60fps |
| M-23 | 队列拖拽/删除/当前项 | V-08/G-16 | E | 数据一致；无错位 |
| M-24 | 1 万条列表滚动/内存 | V-08/L-15 | E（功能）/D（性能） | 无错位；内存稳定 |
| M-25 | 触觉开关/静音/省电/模拟器 no-op | V-04/G-19 | E/D | 关闭后不震；不崩溃 |
| M-26 | 大字体 3.2x/三语/RTL | V-02/V-03/V-06/V-08/T-02/T-04 | E | 不裁切；方向正确 |
| M-27 | API 20 不调用 @23/@26 符号 | V-01~V-08/T-12 | E | 静态扫描 0 命中 |
| M-28 | 低端/热节流降级 | V-02/T-12 | E（策略）/D（真机） | 顺序正确；可逆 |
| M-29 | 120Hz hero/OSD cap 60 | V-01/V-07/03 | D | 目标/实际记录；无抖动 |
| M-30 | 100 次页面/OSD/hero 进出无泄漏 | V-03/V-06/V-07 | E/D | 无 ANR/内存增长 |

### 14.2 E/D/C 验收口径

| 项 | E（模拟器） | D（真机） | C（能力依赖） |
|---|---|---|---|
| token/策略 | 单测/表驱动 | 手感 | 120Hz/触觉 |
| OSD/HUD | 时长/状态/布局/减少动效 | 跟手/安全区/读屏 | HDR 亮度 |
| loading/error | 延迟/文案/错误路径 | 弱网/首帧/错误恢复 | 播放统计 @23 |
| 页面转场 | 路由/方向/时长/回退 | 交互式返回/折叠/多窗 | HDS |
| mini/full | 布局/状态/快照 fallback | Surface 动画/黑帧/音频 | 120Hz/DRM |
| 列表/海报墙 | 布局/动画/1 万条功能 | 滚动/解码/拖拽 | HDS/材质 |
| 触觉 | 开关/日志/模拟器 no-op | 强度/静音/省电 | 设备马达 |
| 系统减少动效 | 不可验（API 20） | API 23+ 真机 | API 23 |

### 14.3 证据要求

- 每个 M 用例记录：设备/OS/API/构建号/片源/日期/操作步骤/期望/实际/截图或录屏/trace/Profiler 截图。
- D 项必须 5 次取 P50/P95；相机 240fps；音频回环；触觉日志；不接受“看起来可以”。
- E 项必须可在模拟器复现；API 20 模拟器不调用 @23/@26；HDS 关闭时标准路径可用。
- 未执行/无设备：写“未验收”，不得写“通过”。V-01~V-08/T-06。

## 15. 风险/Spike 登记

### 15.1 P0（阻断/必须 Spike）

| ID | 风险 | 影响 | 处置 |
|---|---|---|---|
| M-R01 | `geometryTransition`/`XComponent` SURFACE 行为未知 | V-07、G-24 | 不直接动画 Surface；占位+快照；真机 Spike；失败降级手动 bounds |
| M-R02 | Surface rect 动画导致 buffer 重建/黑帧/撕裂 | V-07、K-04/K-13 | 每 2–3 帧更新；快照覆盖；0/50%/100% 回退；D |
| M-R03 | API 20 无系统“减少动效” | V-02、T-04 | 应用开关 + 首次提示；不承诺系统跟随 |
| M-R04 | 无真机，120Hz/触觉/GPU/功耗不可验收 | 全部 | 标 D 未验收；模拟器只做相对回归 |
| M-R05 | HDS/材质在 API 20/非 HMS/TV 不可用 | V-06、V-10/V-11 | 标准路径回退；feature flag；不静态 import |
| M-R06 | 快照对 DRM/secure/HDR 失败/泄露 | V-07、X-03/X-12 | 禁止快照；主题占位；不泄露内容 |
| M-R07 | PiP/cast 与根 Surface lease 冲突 | V-07、C-09/C-10 | hero 禁用；系统转场；联调 |

### 15.2 P1（必须修/验证）

| ID | 风险 | 影响 | 处置 |
|---|---|---|---|
| M-R08 | `NavDestinationTransition.curve` 只支持 `Curve` | V-06 | 用 `NavigationAnimatedTransition` 或近似；记录 |
| M-R09 | State V2 `animateTo` 失效 | V-01 | 统一 `UIContext.animateTo`；Spike |
| M-R10 | 触觉 effect 设备差异/权限 | V-04/G-19 | `isSupportEffectSync` + no-op + 用户开关 |
| M-R11 | 120Hz 请求导致刷新率抖动/耗电 | V-01/V-07 | 只在 hero；≤0.5 次/s；D |
| M-R12 | 页面转场与 V-07 双重动画 | V-06/V-07 | 播放器页面禁用 slide；单 owner |
| M-R13 | OSD 自动隐藏与读屏/大字体冲突 | V-03/T-03/T-04 | 读屏不隐藏；3.2x 可滚动 |
| M-R14 | 10k 列表/海报墙掉帧 | V-08/L-15 | 分页/虚拟化/低端降档；D |
| M-R15 | 敏感 header/PIN 动效泄露 | V-04/V-05/X-03 | 无动画内容；错误脱敏；快照禁止 |
| M-R16 | `motionBlur` 残影/性能 | V-01/V-08 | 默认关闭；onFinish；浏览态 |
| M-R17 | 折叠/多窗坐标/尺寸变化 | V-07/G-22/C-17 | 先 resize 后 hero；D |
| M-R18 | 音频焦点中断与 HUD 动画竞争 | V-04/A-04 | 中断立即暂停+200ms OSD；不震动 |

### 15.3 P2（优化/待验证）

| ID | 风险 | 处置 |
|---|---|---|
| M-R19 | 06 的 spring damping 0.85 与 90 的 0.86 不一致 | 本轮文档统一为 0.86（06/91/92/93/94），CI 禁 0.85；D 未验收 |
| M-R20 | UI 音效方案（无 soundPool） | 默认不做；未来低音量/通知流；待验证 |
| M-R21 | 长辈模式元数据 `senior_mode` 未检出 | 不依赖；API 23+ 系统减少动效 |
| M-R22 | 08 设备卡片 80ms stagger 与 90 的 20ms 不同 | 登记为域内覆盖；仅浏览态 |
| M-R23 | 04/05 的 250ms sheet 与 300ms panel 不同 | 登记；按场景使用 |
| M-R24 | 02 错误卡 200ms 与 06 250ms 不一致 | 用 inline/card/page 三档；登记 |

## 16. Review 记录（本轮）

> 说明：作者进行两轮自检式 review + 红队抽样 30 条；本轮另由独立审核（`docs/REVIEWS.md`）复核，发现 V-07 spring/定时器口径与跨文档 token 冲突并在本轮文档修订中处理。以下为检查与修正记录，不是“D 已通过”声明；D/C 未验收。

### 16.1 第一轮：技术准确性（SDK 26 对照）

| # | 检查点 | 发现 | 修正 |
|---:|---|---|---|
| R1-01 | 全局 `animateTo` | @7，@deprecated 18 | 全文改用 `UIContext.animateTo` @10；保留说明 |
| R1-02 | `NavDestinationTransition.curve` | 只接受 `Curve` 枚举，不接受 `ICurve` | V-06 明确近似/改用 `NavigationAnimatedTransition` |
| R1-03 | `NavigationAnimatedTransition` | 交互字段 @12；`timeout` 非交互默认 1000ms | 补 @12 门控与 `finishTransition` 要求 |
| R1-04 | `HdsNavigation.customNavContentTransition` | @since 6.0.0(20)，不是 18 | 全文改 @20，并标注 HMS/设备门控 |
| R1-05 | `HdsNavDestination.customTransition/systemTransition` | @20 | 补 @20 |
| R1-06 | `HdsTabs.animationDuration` | @20；`HdsAnimationMode` @23 | 分别门控；API 20 不调用 @23 |
| R1-07 | `hdsMaterial` | @23；`hdsEffect` @20 | 分别标注；播放态禁用 |
| R1-08 | `uiMaterial`/`ImmersiveMaterial` | @26；`isImmersiveMaterialSupported` @26 | 只在 API 26 门控；播放态禁用 |
| R1-09 | `backgroundEffect` | @11，官方注释“每帧实时渲染、高开销” | 播放态禁用；V-03/V-13 |
| R1-10 | `motionBlur` | @12；需配合 `onFinish`；初始 radius 0 | V-01/V-07/V-08 补约束 |
| R1-11 | `accessibility.onAnimationReduceStateChange` | @23；命名函数；必须 `off` 防泄漏/崩溃 | V-02 补生命周期与命名函数 |
| R1-12 | `settings.display.ANIMATOR_DURATION_SCALE` | @7，@deprecated 21；读取可能受限 | V-02 标 best-effort，不作唯一依据 |
| R1-13 | `display.supportedRefreshRates` | @20，可选字段 | V-01/V-07 标能力依赖 |
| R1-14 | `componentSnapshot` | @10/12；不抓 XComponent | V-07 改用 `createPixelMapFromSurface` @11 + 主题占位 |
| R1-15 | `setXComponentSurfaceRect` | @12；单位 px；offset 相对 XComponent | V-07 补 vp2px/offset 约束 |
| R1-16 | `List.editMode` | @7，@deprecated 9 | V-08 改用 `onItemDragStart/onItemDrop`/`Grid.editMode` |
| R1-17 | `Tabs.animationDuration` | @7 | V-06 补 250/0ms |
| R1-18 | `vibrator` | startVibration @9；HapticFeedback @12；VIBRATE @7 system_grant/normal；错误 201/401/801/14600101 | §10 补全 |

### 16.2 第二轮：完备性/动效/安全/产品/红队

| 检查 | 方法 | 结果 |
|---|---|---|
| V ID 覆盖 | 提取 `### V-0x` 标题 | 8/8；V-01~V-08 连续 |
| 模板字段 | 每个 V 条目检查 12 字段 | 8/8 含优先级/验收/行为/实现/API/最佳实践/最新/动效/失败/性能/测试/风险 |
| 13 域交叉引用 | 检索 `01-`~`13-` 与 ID | 13/13 文档出现；§1.5 逐域接口 |
| 功能 ID 落地 | 每个 V/横向节列 Owner/Related | 覆盖 P/G/L/N/C/A/S/K/T/X 相关 ID |
| token 一致性 | 与 06/10/07/08/11 数值对照 | 0.85/0.86 本轮统一；200/250/300 与面板差异本轮登记 §1.6；真机手感/性能 D 未验收 |
| 动效/视觉 | 每个 V 检查 token/曲线/时长/层级/降级/预算 | 8/8 有规格；播放态禁用 blur/材质/粒子/motionBlur |
| 产品对照 | OPlayer/MX/VLC/nPlayer/Infuse/Kodi/PotPlayer | OSD/HUD/锁定/mini-full/海报墙/队列/减少动效/TV 差异覆盖；M1/M2 边界清楚 |
| 播放态重特效 | 检索 blur/material/particle/motionBlur | 全部标注“播放态禁用” |
| 安全/隐私 | 检索快照/DRM/URL/PIN | 快照禁 DRM；错误脱敏；隐私锁无 crossfade |
| 权限 | 检索 permission | 仅 VIBRATE；无新增权限 |
| 许可证 | 检索第三方/音效 | 无第三方动画库；音效默认不做；无 GPL |
| 红队抽样 | 随机 30 条结论要求 API/兜底/验收 | 28 条有 SDK 证据；2 条待验证（geometryTransition on XComponent、HDS 材质播放态性能） |

### 16.3 红队抽样 30 条（摘要）

| # | 断言 | 证据/结论 |
|---:|---|---|
| 1 | `UIContext.animateTo` @10 | SDK `@ohos.arkui.UIContext.d.ts` 4701 |
| 2 | 全局 `animateTo` deprecated 18 | SDK `common.d.ts` 5917 |
| 3 | `springMotion` @9；duration 无效 | SDK `@ohos.curves.d.ts` 371/AnimateParam 注释 |
| 4 | `geometryTransition` @7/11；一个 id 两组件 | SDK `common.d.ts` 21406/21421 |
| 5 | `Navigation.customNavContentTransition` @11 | SDK `navigation.d.ts` 2613 |
| 6 | `NavDestination.customTransition` @15；curve 仅 Curve | SDK `nav_destination.d.ts` 531/1189 |
| 7 | `systemTransition` @14；FADE @15 | SDK `nav_destination.d.ts` 111/1065 |
| 8 | `HdsNavigation` @18；custom @20 | HMS `hdsBaseComponent` 2509/2464 |
| 9 | `HdsTabs.animationDuration` @20 | HMS 5544/5556 |
| 10 | `HdsAnimationMode` @23 | HMS 5361 |
| 11 | `hdsMaterial` @23 | HMS `hdsMaterial.d.ets` 17 |
| 12 | `hdsEffect` @20 | HMS 17/22 |
| 13 | `uiMaterial` @26 | SDK `@ohos.arkui.uiMaterial.d.ts` 30/296 |
| 14 | `backgroundEffect` @11 高开销 | SDK `common.d.ts` 17962/17971 |
| 15 | `backgroundBlurStyle` @9；COMPONENT_* @11 | SDK 17891/6614 |
| 16 | `motionBlur` @12；onFinish | SDK 19157/19127 |
| 17 | `renderGroup` @10 | SDK 19659 |
| 18 | 减少动效 @23 | SDK `@ohos.accessibility.d.ts` 658 |
| 19 | 监听 @23 命名函数/off | SDK 634/648 注释 |
| 20 | 动画缩放 @7 deprecated 21 | SDK `@ohos.settings.d.ts` 214 |
| 21 | 触觉 @9/@12；VIBRATE @7 | SDK `@ohos.vibrator.d.ts` 159/401；PermissionDefinitions 745 |
| 22 | `isSupportEffectSync` @12 | SDK 291 |
| 23 | 快照 @12；不抓 XComponent | SDK `componentSnapshot` 664；06 事实 9 |
| 24 | Surface 取帧 @11 | SDK image 4085 |
| 25 | `setXComponentSurfaceRect` @12 | 10 文档 API 证据 |
| 26 | `List.onItemDragStart` @8 | SDK `list.d.ts` 1744 |
| 27 | `Grid.editMode` @8 | SDK `grid.d.ts` 633 |
| 28 | `ListItem.swipeAction` @9 | SDK `list_item.d.ts` 563 |
| 29 | `Tabs.animationDuration` @7 | SDK `tabs.d.ts` 1246 |
| 30 | `display.supportedRefreshRates` @20 | SDK `@ohos.display.d.ts` 1533 |

> 未闭合的 2 条：geometryTransition 对 XComponent/占位的真机行为；HDS 材质/光效在播放态/低端的性能。均标 P0/P1 Spike，不在文档中写成“已支持”。

### 16.4 Review 结论

- **技术准确性**：本机 SDK 26 已核对 30 条关键 API；发现并在本轮文档修订中处理 18 处 @since/类型/生命周期问题（§16.1）；真机/性能 D 未验收。
- **完备性**：V-01~V-08 全覆盖；13 域接口矩阵；P0/P1/P2 风险；测试 M-01~M-30。
- **动效/视觉**：token/曲线/spring/降级/性能预算齐全；域文档覆盖值登记；播放态重特效明确禁止。
- **安全/合规**：仅 VIBRATE 权限；DRM 禁快照；隐私锁无内容 crossfade；错误脱敏；无第三方动画库/音效许可证风险。
- **产品**：OSD 自动隐藏、手势 HUD、长按倍速、mini/full、海报墙、播放列表、减少动效、TV/折叠/2in1 差异均覆盖；M1/M2 边界清楚。
- **仍未完成**：真机 D 项；geometryTransition/Surface 动画 Spike；HDS/材质性能；V-07 完成回调的真机验证。文档级独立审核已执行并记录于 `docs/REVIEWS.md`；本文是研究稿，不是实现承诺。

## 17. 参考与证据

### 17.1 本机 SDK（第一优先级）

- `ets/component/common.d.ts`：`animateTo`/`animateToImmediately`/`AnimateParam`/`ExpectedFrameRateRange`/`geometryTransition`/`TransitionEffect`/`motionBlur`/`renderGroup`/`backgroundEffect`/`backgroundBlurStyle`/`blur`/`HitTestMode`。
- `ets/component/navigation.d.ts`：`Navigation`/`NavPathStack`/`customNavContentTransition`/`NavigationAnimatedTransition`/`NavigationTransitionProxy`/`NavContentInfo`/`NavigationOperation`。
- `ets/component/nav_destination.d.ts`：`NavDestinationTransition`/`customTransition`/`systemTransition`/`NavigationSystemTransitionType`。
- `ets/component/tabs.d.ts`：`Tabs.animationDuration`/`barFloatingStyle`。
- `ets/component/list.d.ts`/`grid.d.ts`/`list_item.d.ts`：拖拽/编辑/滑动删除。
- `ets/api/@ohos.curves.d.ts`：`cubicBezierCurve`/`springMotion`/`responsiveSpringMotion`/`springCurve`/`interpolatingSpring`。
- `ets/api/@ohos.arkui.UIContext.d.ts`：`animateTo`/`animateToImmediately`/`keyframeAnimateTo`。
- `ets/api/@ohos.accessibility.d.ts`：`isAnimationReduceEnabledSync`/`onAnimationReduceStateChange`/`offAnimationReduceStateChange`/`isScreenReaderOpenSync`。
- `ets/api/@ohos.settings.d.ts`：`display.ANIMATOR_DURATION_SCALE`（deprecated 21）。
- `ets/api/@ohos.vibrator.d.ts`：`startVibration`/`HapticFeedback`/`isSupportEffectSync`/`VibratePreset`。
- `ets/api/@ohos.arkui.componentSnapshot.d.ts`：`getSync`/`SnapshotOptions.scale`。
- `ets/api/@ohos.multimedia.image.d.ts`：`createPixelMapFromSurface`。
- `ets/api/@ohos.graphics.displaySync.d.ts`：`create`/`setExpectedFrameRateRange`/`on('frame')`。
- `ets/api/@ohos.display.d.ts`：`supportedRefreshRates` @20。
- `ets/api/@ohos.thermal.d.ts`/`@ohos.hiTraceMeter.d.ts`/`@ohos.hidebug.d.ts`/`@ohos.test.PerfTest.d.ts`。
- `hms/ets/api/@hms.hds.hdsBaseComponent.d.ets`：`HdsNavigation`/`HdsNavDestination`/`HdsTabs`/`HdsAnimationMode`/`hdsEffect`。
- `hms/ets/api/@hms.hds.hdsMaterial.d.ets`：`hdsMaterial` @23。
- `ets/api/@ohos.arkui.uiMaterial.d.ts`：`uiMaterial`/`ImmersiveMaterial` @26。
- `toolchains/lib/PermissionDefinitions.json`：`ohos.permission.VIBRATE` @7 system_grant/normal。

### 17.2 官方文档/docroot 引用

- `reference/apis-arkui/arkui-ts/ts-explicit-animation.md`
- `reference/apis-arkui/arkui-ts/ts-page-transition-animation.md`
- `reference/apis-arkui/arkui-ts/ts-basic-components-navigation.md`
- `reference/apis-arkui/arkui-ts/ts-basic-components-navdestination.md`
- `reference/apis-arkui/arkui-ts/ts-basic-components-xcomponent.md`
- 运动模糊/图像效果通用属性官方文档（具体 docroot 路径以 SDK 注释为准）
- `reference/apis-arkui/arkui-ts/ts-universal-attributes-image-effect.md`
- `reference/apis-arkui/arkui-ts/ts-container-list.md`
- `reference/apis-arkui/arkui-ts/ts-container-grid.md`
- `reference/apis-arkui/arkui-ts/ts-container-tabs.md`
- `ui/arkts-animation-usage.md` / `ui/arkts-animation-performance.md`（以 SDK 注释与在线文档为准）
- `device/sensor/vibrator-guidelines.md#vibration-effect-description`
- `security/AccessToken/permissions-for-all.md`

### 17.3 项目文档

- `docs/research/README.md` v0.5（编写时基线 v0.3；模板/权限/API/安全/许可证/Review 门禁）
- `docs/research/00-feature-inventory.md` v1.2（编写时基线 v1.0；V-01~V-08 优先级/里程碑/E-D-C）
- `docs/research/01-playback-engine.md` ~ `13-testing-accessibility-i18n.md`（13 域约束，见 §1.5）
- `06-player-ui-gestures.md` 4.4（既有 token，本文扩展并统一）
- `10-app-shell-adaptive.md` G-21/G-24（Navigation/mini/full）
- `13-testing-accessibility-i18n.md` T-04/T-11~T-15（减少动效/测试/性能）
- `07-media-library-files.md` L-15/L-16（海报墙/1 万条）
- `08-network-sources.md` N-05/N-06（sheet/重连）
- `11-security-privacy.md` X-03/X-12（隐私锁/DRM/分享）
- `09-cast-background-pip.md` C-09/C-10（PiP/SurfaceLease）

### 17.4 未使用/限制

- 本次运行无可用外网抓取通道；官方在线文档未逐页抓取；结论以本机 SDK 26 d.ts 注释和项目内 `docroot://` 引用为准。未确认处标“待验证”。
- 社区文章/第三方播放器只作产品对照，不作为 API 证据。

## 18. 变更记录

| 日期 | 版本 | 变更 | 作者 |
|---|---|---|---|
| 2026-11-10 | v1.0 | 初始动效设计系统：8 个 V ID、token/曲线/spring、OSD/HUD/loading/page/hero/list、触觉/音效、减少动效、性能预算、API20/23/26 映射、M-01~M-30、两轮自检+红队 30 条 | Phase R 动效研究员 |

---

**下一步（不阻塞本文件）**：

1. 对 M-R01/M-R02（geometryTransition/Surface rect）做真机 Spike，录屏 + hitrace；失败则锁定“快照 + 手动 bounds”方案。
2. 对 M-R03（API 20 减少动效）做产品确认：应用开关文案、首次启动提示。
3. 对 M-R05（HDS/材质）做逐设备探测；非 HMS/低端默认关闭。
4. **本轮文档对齐（2026-11-10，不替代真机/性能验收）**：06 的 4.4 统一 0.86；10 的 G-24 使用 `motion.hero/heroExit`（320/280ms 仅监控目标）；07 的 L-16 对齐 150ms/4vp；只改引用，不复制 token。
5. 按 README 第 5 节执行独立 review（技术/完备/动效/安全/产品/红队），把 P0/P1 清零后再进入实现。

