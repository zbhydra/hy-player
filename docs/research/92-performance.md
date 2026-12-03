# HyPlayer Phase R 性能工程与基准（92-performance）

> 版本: v1.2（独立审核 + REVIEWS_REDTEAM_v1 修复）
> 更新: 2026-11-10
> 状态: Phase R 研究完成；本域自检 + 独立审核已执行（`docs/REVIEWS.md`、`docs/REVIEWS_REDTEAM_v1.md`）；D 项仍未验收
> 主责功能: T-11 性能预算与测量、T-12 设备分级/自动降级、T-13 首帧/seek/启动/内存/功耗基准
> 协同功能: T-14 soak/1000 seek/100 切轨、T-15 自动化、K-12 能力探测、V-13 视觉门控、X-08 代理吞吐
> 证据口径: 本机 SDK 26.0.0.105 静态核对（`ets/api`、`native/sysroot/usr/include`）+ 官方文档 + 01..13 域文档交叉引用；无真机，所有 D/C 项标“未验收”；模拟器只做功能与相对回归，不作为硬解/4K/HDR/功耗/吞吐结论。
> 模板: 遵循 `docs/research/README.md` 第 4 节；T-11..T-13 逐字段展开，横向预算逐 ID 落到功能。

---

## 0. 先读：18 条硬结论

1. **性能结论只认端到端证据**：点击/确认打开 → 首帧真实上屏；`startRenderFrame` 只表示“送到显示模块”，不等于扫描上屏（K-07 已记录 SDK 语义），必须用高速相机或系统帧统计交叉验证。
2. **本文件是性能预算的唯一数值源**：01/03/06/07/09/10/13 中的首帧、seek、内存、CPU 数值若与本文件冲突，以本文件的“目标/护栏/失败”三级表为准；域文档保留其场景说明，但必须回填引用 92 的规范值。数值冲突已列入 §15.1 P0。
3. **三级预算，禁止单点数字**：每项给 `target`（设计目标）、`guardrail`（可接受上限）、`fail`（阻断/必须降级）。只有 target 达标才算达标；guardrail 内需记录并排期；超过 fail 必须降级或判失败。
4. **模拟器只能证明“埋点/状态机/相对回归”**：E 级不得写成“首帧达标/硬解达标/功耗达标”。1080p30 H.264 软解是模拟器唯一可做的播放性能场景，且不代表真机。
5. **AVPlayer 与 Native 不是“谁更快”的营销对比**：A 是默认与能力上限，B/C 只在 A 不支持的容器/协议或系统解码不合适时启用；B 必须过“≤1.2× A”、C 必须过“≤1.3× A”的回归门禁，否则该源仍归 A 或只保留协议能力、不承诺体验。
6. **热路径零 CPU 拷贝**：B/C 视频必须 Surface 模式直通；禁止 `glReadPixels`、整帧 `memcpy`、CPU 缩放；buffer 模式仅 SDR/非 DRM/非 HDR 后处理，1080p 单次拷贝预算 ≤3ms/帧（K-30、K-35）。
7. **线程与队列有界**：控制线程串行命令；reader 有界 packet 队列；视频输出队列 ≤3；PCM ring 500ms–1s；高/低水位 75%/25%；所有等待 50ms 超时并检查 cancel generation（K-09）。
8. **AudioClock 为主时钟**：视频漂移 p95 ≤40ms、p99 ≤80ms；校正单次 ≤40ms、间隔 ≥500ms；超过 200ms 硬重锁；2h 不允许单调漂移（K-05、K-33、A-02）。
9. **VSync/VRR 分引擎治理**：A 由系统内部调度，应用只能观测/请求策略；B/C 用 `OH_DisplaySoloist` @12、`OH_NativeVSync_SetExpectedFrameRateRange` @20；24p 在 60Hz 必须 3:2 cadence，不能假装 24Hz（K-31、K-32）。
10. **4K60/HDR 只走硬解与 A**：HDR10/HLG/HDR Vivid/DRM 强制 AVPlayer；B/C 仅 SDR。4K60 软解不承诺；4K60 掉帧目标 <0.5%，HDR 功耗相对 SDR +10–20% 为目标，均需功率计/真机（K-21、K-22、K-23、K-34）。
11. **字幕/缩略图/媒体库并发有硬上限**：字幕单帧 ≤2/4/8ms（SRT/ASS basic/libass）；缩略图并发按设备档 4/2/1；媒体库 1 万条搜索 p95 ≤250ms；任何后台任务不得抢占当前播放解码实例（S-01..S-16、L-06、L-15、K-12）。
12. **后处理默认关闭**：GLES 后处理 1080p ≤2ms、4K ≤6ms GPU，仅 SDR/非 DRM/非 HDR；播放态禁用模糊/材质/光效重特效（K-35、V-12、V-13）。
13. **动效/视觉必须有性能契约**：90/91 已产出（90 v1.1、91 v0.2，条件通过）；本文件不维护第二套 token，只保留性能约束与验收方法；token/曲线/时长/层级以 90 §2.2/91 §2.6 为唯一源，冲突时以 90/91 为准并在 REVIEWS 记录（V-01..V-13）。
14. **降级顺序固定且可逆**：重特效 → blur/光效 → 缩略图/海报预取 → 字幕重样式 → 并发/预加载 → 分辨率建议；不得先杀音频同步、字幕正确性或当前播放；降级必须用户可见、可恢复、有迟滞（T-12）。
15. **基准必须固定环境**：亮度 50%、音量 30%、飞行模式 + 固定 AP、电量 >80%、温度 <35°C、清后台、预热 30s、每项 ≥5 次、报 p50/p95/p99/max；冷/热启动分开；A/B 交替避免热偏差（T-13）。
16. **工具本身有误差与版本差异**：`hidebug.getCpuUsage` @9 返回 0–1 的小数而非百分数；`getPss` @8 读 `smaps_rollup` 且耗时；`getGraphicsMemorySync` @14 可能耗时数秒；PerfTest @20 仅测试构建、不可并发；hitrace/hidumper/SmartPerf 命令随设备版本变化，必须先 `-l`/`--help` 验证。
17. **8h soak/1000 seek/100 切轨是发布门禁**：0 崩溃/冻屏/ANR；PSS 增长 ≤10% 且 ≤50MB；fd/线程不增长；seek 成功率 ≥99.5%；切轨成功率 ≥99%；A/V drift ≤80ms；热节流只记录不掩盖（T-14）。
18. **无真机 = 全部 D/C 未验收**：本文件所有真机目标值都是“目标/待标定”，不得进入对外 claims；模拟器数据只可写“相对回归通过”，不得写“性能达标”。

---

## 1. 指标定义、口径与报告规范

### 1.1 端到端指标定义

| 指标 | 定义（起点 → 终点） | 采集方式 | 主要用途 / 功能 ID |
|---|---|---|---|
| 冷启动首帧 | 点击桌面图标 → 应用首个内容帧真实上屏 | PerfTest `APP_START_COMPLETE_TIME` @20（系统打点，非端到端）+ 高速相机 | G-21、G-21-A、T-13 |
| Shell 冷启动 | 点击图标 → 外壳首个可交互帧 | `hiTraceMeter` + Profiler Launch + 录屏 | G-21、G-26、T-13 |
| 热启动 | 后台/最近任务恢复 → 首帧 | `onWindowStageEvent(SHOWN)` + 相机 | G-21、C-17 |
| 打开→首帧 | 用户确认打开 → 首帧真实上屏 | 埋点 `open/startRenderFrame` + 相机校准 | K-01、K-07、N-01..N-04、T-13 |
| 首帧解码耗时 | `prepare` 完成 → 首个解码输出 | `PlaybackMetrics.PREPARE_DURATION` @23（A）；Native 自建 trace（B/C） | K-01、K-15、K-16 |
| 资源连接耗时 | `open` → 连接建立/首包 | `RESOURCE_CONNECTION_DURATION` @23（A）；Native 自建 | N-01、N-02、N-06 |
| seek 时延 | `seek()` 调用 → 目标帧真实上屏 | 埋点 `seek/seekDone` + 相机 | K-06、P-02、P-08、P-13 |
| seek 成功率 | 1000 次随机 seek 中，最终位置误差 ≤1 帧且无卡死 | 自建测试 | K-06、T-14 |
| 掉帧率 | 丢失/未按时呈现帧数 ÷ 应呈现帧数 | A：`STALLING_COUNT` @23 + 期望帧数 + Profiler；B/C：渲染计数；相机抽检 | K-31、K-32、T-13 |
| 卡顿次数/时长 | 播放中进入 buffering 的次数/累计时长 | `STALLING_COUNT`/`TOTAL_STALLING_TIME` @23；`bufferingUpdate` | K-09、N-06 |
| A/V drift | 音频呈现时间 − 视频呈现时间 | A：`LIP_ASYNC_COUNT`/`TOTAL_LIP_ASYNC_TIME` @26 + 相机唇音；B/C：AudioClock 与帧 PTS | K-05、K-33、A-02 |
| 应用 CPU | 应用进程 CPU 使用率 | `hidebug.getCpuUsage()` @9（0–1 小数，分母未在 d.ts 说明）；单核百分比以 Profiler 进程/线程 CPU 为准；报告同时给 raw 值与 Profiler 值 | K-11、K-19、T-11 |
| 系统 CPU | 整机 CPU 使用率 | `hidebug.getSystemCpuUsage()` @12（0–1，×100 得百分比） | T-12、T-13 |
| PSS | 应用进程物理内存（共享页按比例计入） | `hidebug.getPss()` @8（KB，读 `smaps_rollup`，勿主线程） | K-09、T-13 |
| Native heap | native 分配器占用 | `hidebug.getNativeHeapSize/AllocatedSize` @8；Profiler Memory | K-15、K-16、T-14 |
| GPU 内存 | GL + Graph 显存 | `hidebug.getGraphicsMemory()` @14 / `getGraphicsMemorySummary()` @21（KB） | K-30、K-35、T-13 |
| 功耗 | 整机平均功率 | USB 功率计（1kHz）；`batteryInfo.nowCurrent` @12（mA）× `voltage` @6（µV）估算 | T-13、K-22、A-13 |
| 热等级 | 设备热状态 | `thermal.getLevel()` @9；`batteryInfo.batteryTemperature` @6（0.1°C） | T-12、T-13 |
| 刷新率 | 当前显示刷新率 | `display.refreshRate` @7；`supportedRefreshRates` @20（默认空数组） | K-32 |
| 帧调度抖动 | 实际呈现间隔 − 目标间隔 | B/C 帧时间戳；A 用 Profiler/相机 | K-31、K-32 |
| 缓冲比 | 缓冲时长 ÷ 总播放时长 | 自建计数器 | K-09、N-06 |
| 启动主线程任务 | AppStartup 单任务耗时 | `hiTraceMeter`；主线程 >16ms 即告警 | G-21-A |
| 首次加载 Engine C | 首次 `dlopen` → 可用 | `hiTraceMeter` + 打点 | K-16、K-39 |

### 1.2 指标陷阱（必须写进测试脚本注释）

1. **`startRenderFrame` ≠ 上屏**：SDK 明确它只表示首帧送到显示模块；相机测到的可能晚 1–2 VSync。报告必须写“埋点值 + 相机值”，两者差异 >2 帧要查 Surface/合成链路。
2. **`hidebug.getCpuUsage()` 返回 0.5 表示 50%**，不是 0.5%；但 d.ts 未说明分母是单核还是整机，**不能未经标定直接乘核数换算**。统一报告三列：`hidebug` raw 值、Profiler 进程/单核百分比、`getSystemCpuUsage` 整机百分比，避免与 02/13 的单核/整机口径混用。
3. **`getPss()` 包含共享库且读 `/proc` 耗时**：在 TaskPool/worker 采样，采样间隔 ≥1s；8h soak 用 60s 间隔，避免测量本身造成卡顿。
4. **`getGraphicsMemorySync()` 可能耗时数秒**：主线程禁用；优先 `getGraphicsMemory()` @14 或 `getGraphicsMemorySummary()` @21。
5. **PerfTest 的启动指标不是端到端**：`APP_START_RESPONSE_TIME`/`APP_START_COMPLETE_TIME` 依赖系统打点，且“不能测当前应用、只采集首次启动”；必须与相机/埋点三角验证。
6. **AVPlayer 没有公开“丢帧数”**：只能用 `STALLING_COUNT` @23、`LIP_ASYNC_*` @26、`getPlaybackStatisticMetrics` 组合推断；API20 设备没有这些指标，必须用 Profiler/相机，不能把“无指标”写成“0 丢帧”。
7. **`getPlaybackPosition()` 是 ms，`getCurrentPresentationTimestamp()` 是 µs**：单位混用会造成 1000× 误差；埋点字段必须带单位后缀。
8. **`display.supportedRefreshRates` 默认空数组**：空数组 ≠ 60Hz；回退 `display.refreshRate` 并记录“能力未知”。
9. **热节流会污染所有性能结论**：每组测试必须记录 `thermal.getLevel()` 与电池温度；温度 >40°C 或等级 ≥HOT 时结果标“受热影响”，不得直接比较。
10. **模拟器 x86_64 软解不是硬解**：模拟器上的 CPU/掉帧只用于相对回归，不能外推到 arm64 硬解。
11. **PerfTest `MEMORY_PSS` 与 `hidebug.getPss()` 口径可能不同**：PerfTest d.ts 写的是“不含共享库”，`getPss()` 是 PSS（共享页按比例）；两者不能直接相减/比较，报告要注明来源。

### 1.3 报告规范

每次基准输出一个 `PerfRecord`，至少包含：

```
id: T-13/K-01/...
metric: openToFirstFrame | seekLatency | droppedFrameRate | ...
unit: ms | % | MB | W | °C
target / guardrail / fail: ...
result: p50 / p95 / p99 / max / n
device: DEV-02, marketName, productModel, sdkApiVersion, abi
build: git sha / HAP version / buildType
source: SRC-03, sha256, codec/profile/level/fps/bitrate
environment: brightness 50%, volume 30%, airplane+AP, battery %, ambient °C
tool: DevEco x.y, hdc 3.2.0f, SmartPerf x.y, hitrace buffer, camera fps, power meter model
raw: trace path, video path, Profiler session, power csv
verdict: PASS(target) | PASS(guardrail) | FAIL | BLOCKED | NOT_ACCEPTED(D)
notes: thermal level, throttling, anomalies
```

- 样本 <5 次不给 p95；样本 <20 次不给 p99。
- 报告必须同时给“埋点值”和“相机值”（若适用），差值 >2 帧要解释。
- 所有 D/C 项在无真机时 `verdict=NOT_ACCEPTED`，不得用 E 数据替代。

---

## 2. 基准环境、工具链与命令

### 2.1 环境固定条件

| 项 | 固定值 | 说明 |
|---|---|---|
| 屏幕亮度 | 50%（或 `getBrightnessInfo().brightnessPosition` 0.5） | HDR 单独记录 `sdrNits` |
| 音量 | 30% / 扬声器或固定耳机 | 蓝牙另测，记录编解码/延迟 |
| 网络 | 飞行模式 + 固定 5GHz AP；LAN 用千兆 | 弱网用 netcopilot / tc netem |
| 电量 | >80%，不充电 | 充电会改变功耗/热 |
| 温度 | 起始 <35°C，机身 ≤45°C | 每 10s 记录 thermal/batteryTemperature |
| 后台 | 清空最近任务、关自动更新/同步 | 减少干扰 |
| 预热 | 30s 播放或 1 次冷启动 | 不计入稳态 |
| 采样 | 稳态 10min；启动 5 次冷 + 5 次热 | 功耗去首尾 30s |
| 顺序 | A/B 交替或随机；每组前回到基准温度 | 避免热偏差 |
| 片源 | SHA-256 固定；`ffprobe` 记录 codec/profile/level/pix_fmt/fps/bitrate | 不用“最新版 URL” |

### 2.2 工具矩阵（本机 SDK/文档已核对）

| 工具 | 入口 / 版本 | 能力 | 限制 / 证据等级 |
|---|---|---|---|
| DevEco Studio Profiler | 本机 SDK 26.0.0.105 | CPU、GPU、Memory、Energy、Frame、Launch | 版本需记录；GPU 逐帧时间受驱动/版本影响，D |
| DevEco Testing | 官方客户端 | 场景性能、稳定性 8h、报告 | 设备版本要求；D |
| SmartPerf Device/Host | 设备侧 daemon / PC 工具 | FPS、CPU、GPU、RAM、温度、功耗 | 命令/服务名随版本变化；先 `-h`；D |
| hitrace | `hdc shell hitrace` | 系统 trace（gfx/ace/app/multimedia/audio/window/rs/power/sched/freq/idle/memory/binder 等） | 类别名/缓冲/`-o` 以 `hitrace -l`/`--help` 为准；待真机验证 |
| hidumper | `hdc shell hidumper` | 服务/进程内存/渲染统计 | 服务名用 `hidumper -ls` 查；参数随版本变化；D |
| hiTraceMeter | `@ohos.hiTraceMeter` @8；@19 新 API | 应用侧同步/异步打点、计数 | 旧 `startTrace/finishTrace/traceByValue` 将废弃，优先 @19 `startSyncTrace/startAsyncTrace`；`isTraceEnabled()` @19；监听 @22 |
| native hitrace | `hitrace/trace.h`；`OH_HiTrace_StartTraceEx` @19 | Native 打点 | API20 设备用 `OH_HiTrace_StartTrace` @10；D |
| PerfTest | `@ohos.test.PerfTest` @20 | DURATION、CPU_LOAD/USAGE、MEMORY_RSS/PSS、APP_START_*、PAGE_SWITCH、LIST_SWIPE_FPS | 仅测试构建；不可并发；启动指标非端到端；E/D |
| hidebug | `@ohos.hidebug` @8/9/12/14/21 | PSS/VSS/native heap/CPU/GPU/内存上限 | `getPss` 慢；`getCpuUsage` 0–1；E/D |
| thermal | `@ohos.thermal` @8/9 | ThermalLevel COOL..ESCAPE；回调 | 设备策略差异；E/D |
| batteryInfo | `@ohos.batteryInfo` @6/12 | SOC、电压、温度、电流 | 电流估算功耗误差 ±10–20%；E/D |
| display | `@ohos.display` @7/9/11/20/22 | 刷新率、HDR、亮度信息 | `supportedRefreshRates` @20 默认空；E |
| 高速相机 | 240fps 或 480fps，快门 ≥1/1000s | 首帧/seek/cadence/卡顿 | 240fps 分辨率 4.17ms；需时间码/同步；D |
| USB 功率计 | 1kHz 采样 | 整机电压/电流/功率 | 需串联；充电协议影响；D |
| netcopilot | `hdc shell netcopilot` @20 | 弱网预设/自定义 | 仅手机/平板；参数待验证 |
| tc netem（主机） | Linux 测试主机 | `loss 1%`、`delay 50ms 10ms` | 不影响设备侧射频；需标注方法差异 |
| ffprobe | 主机工具 | 片源真实编码参数 | 只读，不改片源 |

**syscap 与设备限制速查**（逐 API 细节见 01..13 域文档）：

| 能力 | syscap | 设备/权限 |
|---|---|---|
| hiTraceMeter | `SystemCapability.HiviewDFX.HiTrace` | 全设备；无权限 |
| hidebug | `SystemCapability.HiviewDFX.HiProfiler.HiDebug` | 应用进程；无权限；`getPss` 读 `/proc`，勿主线程 |
| PerfTest | `SystemCapability.Test.PerfTest` | 手机/平板/PC-2in1/TV/车机（官方）；仅测试构建；无权限 |
| thermal | `SystemCapability.PowerManager.ThermalManager` | 全设备；无权限；等级厂商策略差异 |
| batteryInfo | `SystemCapability.PowerManager.BatteryManager.Core` | 全设备；无权限；无电池设备返回默认值 |
| display | `SystemCapability.WindowManager.WindowManager.Core` / `Window.SessionManager` | 全设备；无权限；虚屏/HDR 能力不同 |
| AVPlayer metrics | `SystemCapability.Multimedia.Media.AVPlayer` / `Media.Core` | phone/tablet/2in1；TV M3 不承诺；无权限 |
| NativeWindow/NativeImage/NativeVSync/DisplaySoloist | `Graphic.Graphic2D.NativeWindow` / `NativeImage` / `NativeVsync` / `HyperGraphicManager` | phone/tablet/2in1；无权限；能力缺失时创建失败 |
| OHAudio renderer | `SystemCapability.Multimedia.Audio.Core` | phone/tablet/2in1；无权限；FAST 模式设备差异 |
| netcopilot | 官方 shell 工具 @20 | 仅手机/平板；无权限；参数待验证 |

### 2.3 命令模板（先验证，再写入证据）

```bash
# 设备与版本
hdc list targets
hdc shell param get const.product.model
hdc shell param get const.ohos.apiversion
hdc shell getconf PAGE_SIZE

# 应用进程与内存
hdc shell hidumper -ls
hdc shell hidumper --mem <pid>
hdc shell hidumper -s RenderService -a all

# trace（类别先列）
hdc shell hitrace -l
hdc shell hitrace -t 10 -b 8192 -o /data/local/tmp/hyplayer.ftrace gfx ace app multimedia audio window rs power sched freq idle memory binder
hdc file recv /data/local/tmp/hyplayer.ftrace ./evidence/

# 日志
hdc shell hilog -Q pidoff
hdc shell hilog -r

# 测试
hdc shell aa test -b <bundleName> -m <moduleName> -s unittest OpenHarmonyTestRunner -w <timeout>
```

> 以上 `hidumper` 服务名、`--mem` 参数、`hitrace -o`、`aa test` 参数在不同设备/版本上可能不同；每次测试前用 `hidumper -ls`、`hitrace --help`、`aa help` 验证，并在证据中记录实际命令与输出。无法验证的命令标“待验证”，不得写成“已执行”。

### 2.4 测量开销控制

- Release 包默认关闭 trace 与详细日志；性能包单独构建，埋点用编译开关隔离。
- 主线程禁止 `getPss`/`getGraphicsMemorySync`/同步文件 I/O；采样放 TaskPool/worker。
- trace 缓冲按 8–16MB、10–30s 片段采集；长时间 soak 用低频计数器（1s/60s），不全程开高码率 trace。
- PerfTest 只用于测试构建；不可与 Profiler 同时跑（互相干扰）。
- 相机与设备时间码对齐：开机 clap/闪光标记，或使用同一时间源；报告写明对齐误差。

---

## 3. T-11 性能预算与测量（主责条目）

### T-11 性能预算与测量

- **优先级 / 里程碑**: P0 · M1-C（埋点/预算/门禁）/ M1.5（真机基准）
- **验收等级**: E（埋点、单位、状态机、模拟器相对回归）；D（首帧/CPU/内存/功耗/掉帧绝对指标未验收）；C（解码/刷新率/HDR/设备能力）
- **用户行为**: 起播、seek、切轨、打开面板不出现可感知卡顿；掉帧/发热/耗电在预算内；低端设备自动降级而不是硬撑；诊断面板能解释“为什么降级/为什么卡”。
- **实现方案**:
  1. `PerfProbe` 统一埋点：ArkTS 用 `hiTraceMeter.startSyncTrace(HiTraceOutputLevel.INFO, name)` @19 / `finishSyncTrace` @19；异步跨线程用 `startAsyncTrace(level, name, taskId, category)` @19 / `finishAsyncTrace` @19；Native 用 `OH_HiTrace_StartTraceEx` @19/`FinishTraceEx` @19；API20 回退 `startTrace/finishTrace` @8（标注废弃）。
  2. 事件：`open`、`prepared`、`startRenderFrame`、`firstFrameShown`（相机/帧回调）、`seek`、`seekDone`、`trackSwitch`、`bufferingStart/End`、`error`、`engineFallback`、`surfaceRecover`、`degrade`。
  3. 聚合：App 内环形缓冲（≤256KB）+ 只读快照；诊断面板显示 p50/p95/最大值、当前 tier、降级原因；导出时脱敏。
  4. 测试侧：PerfTest @20 跑代码段/启动/列表 FPS；DevEco Profiler 采系统指标；SmartPerf/hitrace/hidumper 交叉；相机/功率计补端到端。
  5. 预算治理：92 是数值源；域文档引用 `92#预算ID`；超 guardrail 自动生成 `PerfFinding`，进入 ROADMAP/REVIEWS。
- **HarmonyOS API**:
  - `@ohos.hiTraceMeter` @8；`HiTraceOutputLevel` @19；`startSyncTrace/finishSyncTrace` @19；`startAsyncTrace/finishAsyncTrace` @19；`traceByValue` @19；`isTraceEnabled` @19；`registerTraceListener` @22。无权限。
  - `@ohos.hidebug`：`getPss` @8（KB）、`getVss` @11、`getNativeHeapSize/AllocatedSize/FreeSize` @8、`getCpuUsage` @9（0–1）、`getSystemCpuUsage` @12（0–1）、`getAppThreadCpuUsage` @12、`getAppMemoryLimit` @12、`getGraphicsMemory` @14（KB）、`getGraphicsMemorySummary` @21（KB）。无权限。
  - `@ohos.test.PerfTest` @20：`PerfMetric.DURATION/CPU_LOAD/CPU_USAGE/MEMORY_RSS/MEMORY_PSS/APP_START_RESPONSE_TIME/APP_START_COMPLETE_TIME/PAGE_SWITCH_COMPLETE_TIME/LIST_SWIPE_FPS`；`@test`，仅测试构建，不可并发。
  - `@ohos.thermal` @8/9；`@ohos.batteryInfo` @6/12；`@ohos.display` @7/9/11/20/22。
  - `AVPlayer.getPlaybackStatisticMetrics()` @23 + `PlaybackMetricsKey` @23（PREPARE_DURATION、RESOURCE_CONNECTION_DURATION、FIRST_FRAME_DECAPSULATION_DURATION、TOTAL_PLAYING_TIME、DOWNLOAD_REQUESTS_COUNT、TOTAL_DOWNLOAD_TIME、TOTAL_DOWNLOAD_SIZE、STALLING_COUNT、TOTAL_STALLING_TIME）；`LIP_ASYNC_COUNT/TOTAL_LIP_ASYNC_TIME` @26。
- **最佳实践**:
  - 指标必须端到端（点击→上屏），不能只测 API 返回；`startRenderFrame` 用相机校准。
  - 固定环境、5 次以上、p50/p95/p99/max；冷/热分开；A/B 交替。
  - 每次报告带设备/构建/片源/环境/工具版本/原始 trace；否则不可复现。
  - 预算只在 Release/性能包上判定；Debug 包不参与绝对指标。
  - 不把 trace 打进用户日志；诊断导出脱敏（X-06/T-08）。
- **最新特性**: API 19 hiTraceMeter 分级/同步异步新 API；API 20 PerfTest；API 23 `getPlaybackStatisticMetrics`/`getCurrentPresentationTimestamp`；API 26 `LIP_ASYNC_*`、`getSeekableTimeRanges`、`getLoadedTimeRanges`；API 20 `display.supportedRefreshRates`；API 21 `getGraphicsMemorySummary`；API 22 `getBrightnessInfo`。API20 设备缺 @23/@26 指标，必须回退相机/Profiler，不得伪造。
- **动效 / 视觉 / 触觉**: 性能预算约束动效：完整动效 200–300ms、减少 100ms/0ms；掉帧 >1% 时禁用 blur/spring；触觉不增加帧开销（G-19）。详细契约见 §12。
- **失败 / 降级**: 指标缺失 → 标“未验收/工具不支持”，不得补 0；超 guardrail → 自动降级（T-12）并记录；超 fail → 阻断该场景发布；测量工具崩溃 → 保留现场，换工具交叉。
- **性能预算**: 见 §3.3、§5、§6；本条目自身开销：埋点 <0.2ms/事件、环形缓冲 ≤256KB、诊断面板打开 ≤300ms、导出 ≤2s/10MB、不得使首帧增加 >10ms。
- **测试与验收**: E：埋点齐全、单位/时间戳正确、模拟器相对回归、诊断面板字段；D：§5 全部基准 + §14 证据；通过阈值见三级预算表。
- **风险 / Spike**: 无真机；Profiler/SmartPerf 版本差异；PerfTest 仅测试构建；A 引擎指标不透明；热节流；120Hz 阈值需按帧预算重算。

### 3.1 预算治理规则

1. **数值唯一源**：92 §3.3/§5/§6 是唯一预算源；01/03/06/07/09/10/13 的旧数值保留为“场景目标”，但判定以 92 的三级表为准。
2. **冲突处理**：域文档数值与 92 不一致时，先在 `REVIEWS.md` 记 P1，再由 92 维护者裁决；不得两份文档各自“达标”。
3. **变更流程**：调整 target/guardrail/fail 必须附真机证据、影响 ID、回归结果；无证据只能收紧，不能放宽。
4. **门槛**：M1-C 只验 E（埋点/相对回归）；M1.5 才验 D；M1-A 要求所有 P0 D 项有“通过”证据（不是仅“未验收”）。未验收项不得计入 M1-A，只能留在 M1.5 待办。

### 3.2 预算 ID 分组

| 组 | ID 范围 | 内容 |
|---|---|---|
| 启动/打开 | `PB-START-01..03`、`PB-OPEN-01..09` | 冷/热启动、本地/HTTP/HLS/DASH/FLV、4K、回退、Surface 恢复 |
| seek/切轨 | `PB-SEEK-01..06`、`PB-SWITCH-01..04` | 关键帧/精确/网络/4K/拖动预览；音轨/字幕/视频轨/稳定性 |
| 解码/内存/功耗 | `PB-DEC-01..04`、`PB-MEM-01..04`、`PB-PWR-01..05` | 硬/软解 CPU、PSS/管线/GPU、1080p/4K/HDR/后台 |
| 同步/帧 | `PB-AV-01..02`、`PB-FRAME-01..07` | A/V drift、掉帧、cadence、VRR、jitter |
| UI/字幕/缩略图/库 | `PB-UI-01..04`、`PB-SUB-01..08`、`PB-THUMB-01..03`、`PB-LIB-01..05` | OSD/手势/面板/列表；字幕；缩略图；1 万条库 |
| 网络/投屏/后台 | `PB-NET-01..06`、`PB-CAST-01..03`、`PB-BG-01..03` | HTTP/弱网/直播/重连/SMB/loader；投屏/代理；后台/PiP/多窗口 |
| 后处理/动效 | `PB-POST-01`、`PB-MOTION-01..02` | GLES 后处理；动效帧耗时/blur 材质 |
| 稳定性 | `PB-SOAK-01..03` | 8h、1000 seek、100 切轨 |

### 3.3 全场景预算总表（目标 / 护栏 / 失败）

> `T`=target（设计目标），`G`=guardrail（可接受上限），`F`=fail（阻断/必须降级）。所有数值是目标值，D 未验收；真机标定后回写本表。
> CPU 列口径：应用 CPU 用 Profiler 进程/单核百分比判定；整机 CPU 用 `getSystemCpuUsage()` @12 ×100；`hidebug.getCpuUsage()` @9 只作趋势与交叉，不单独判达标（分母未在 d.ts 说明）。

| ID | 场景 | 指标 | T | G | F | 测量 | 功能 ID |
|---|---|---|---|---:|---:|---:|---|
| PB-START-01 | 冷启动 | Shell 首帧 | 500ms 模拟器 / 800ms 中端 / 1.2s 低端 | 1.2s | 2.0s | PerfTest + 相机 | G-21、G-21-A |
| PB-START-02 | 冷启动 | 应用首帧 | 1.2s 中端 | 1.5s | 2.5s | 埋点 + 相机 | G-21、T-13 |
| PB-START-03 | 热启动 | 恢复首帧 | 200ms | 500ms | 1.0s | `SHOWN` + 相机 | G-21、C-17 |
| PB-OPEN-01 | 本地 1080p30 H.264 | 打开→首帧 | 300ms | 500ms | 800ms | 埋点 + 相机 | K-01、K-07 |
| PB-OPEN-02 | HTTP 1080p LAN | 打开→首帧 | 800ms | 1.2s | 2.0s | 埋点 + 相机 | N-01、N-06 |
| PB-OPEN-03 | HLS VOD 1080p | 首帧 | 1.5s | 2.5s | 3.5s | `PlaybackMetrics` + 相机 | N-02 |
| PB-OPEN-04 | DASH VOD 1080p | 首帧 | 1.5s | 2.5s | 4.0s | 同上 | N-03 |
| PB-OPEN-05 | HTTP-FLV 直播 | 首帧 | 1.0s | 1.5s | 2.5s | 同上 | N-04 |
| PB-OPEN-06 | 本地 4K60 HEVC | 首帧 | 500ms | 800ms | 1.5s | 埋点 + 相机 | K-21、K-30 |
| PB-OPEN-07 | HTTP 4K60 | 首帧 | 1.5s | 2.5s | 4.0s | 同上 | K-21、N-01 |
| PB-OPEN-08 | 引擎回退 B/C | 回退→首帧 | 1.5s 本地 / 3s 网络 | 2.5s/4s | 4s/6s | 埋点 | K-14、K-15、K-16 |
| PB-OPEN-09 | Surface/后台恢复 | 恢复首帧 | 300ms | 500ms | 800ms | `surfaceRecover` + 相机 | K-13、C-10、C-17 |
| PB-SEEK-01 | 本地 1080p | 关键帧 seek | 120ms | 200ms | 350ms | `seekDone` + 相机 | K-06、P-02 |
| PB-SEEK-02 | 本地 1080p | 精确 seek | 250ms | 350ms | 600ms | 同上 | K-06、P-08 |
| PB-SEEK-03 | 网络 LAN | seek | 400ms | 800ms | 1.5s | 同上 | K-06、N-06 |
| PB-SEEK-04 | 网络 WAN 20Mbps | seek | 800ms | 1.5s | 2.5s | 同上 | K-06、N-06 |
| PB-SEEK-05 | 4K 本地 | 关键帧/精确 | 200ms/400ms | 400ms/700ms | 800ms/1.2s | 同上 | K-21、K-30 |
| PB-SEEK-06 | 拖动预览 | seek 提交/预览帧 | ≤150ms / 50fps | 250ms / 30fps | 500ms / 20fps | 埋点 + 相机 | P-02、P-13、G-04 |
| PB-SWITCH-01 | 音轨 | 切换 | 300ms | 500ms | 1.0s | `trackChange` | K-08、A-01 |
| PB-SWITCH-02 | 字幕轨 | 切换 | 100ms | 200ms | 500ms | 埋点 | K-08、S-06 |
| PB-SWITCH-03 | 视频轨/码率 | 切换 | 1.5s | 2.0s | 4.0s | `bitrateDone`/`trackChange` | K-08、N-02 |
| PB-SWITCH-04 | 切轨稳定性 | 100 次成功率 | ≥99.5% | ≥99% | <99% | 自建 | K-08、T-14 |
| PB-DEC-01 | 1080p30 硬解 | 应用 CPU/整机 CPU | 15%/15% | 25%/20% | 35%/30% | hidebug + Profiler | K-11、K-19 |
| PB-DEC-02 | 1080p30 软解 | 应用 CPU/整机 CPU | 45%/25% | 60%/35% | 75%/45% | 同上 | K-19、K-21 |
| PB-DEC-03 | 4K60 硬解 | 应用 CPU/整机 CPU | 25%/25% | 35%/30% | 50%/40% | 同上 | K-21、K-30 |
| PB-DEC-04 | 4K60 HDR | 掉帧/功耗 | <0.5% / +10% | <1% / +20% | >2% / +30% | Profiler + 功率计 | K-22、K-34 |
| PB-MEM-01 | 1080p30 | PSS | 180MB | 250MB | 350MB | hidebug/Profiler | K-09、T-13 |
| PB-MEM-02 | 4K60 | PSS | 400MB | 500MB | 600MB | 同上 | K-30、K-34 |
| PB-MEM-03 | 管线缓冲 | 视频+音频+字幕 | 96MB+16MB+36MB | 1.25× | 1.5× | 自建计数 | K-09、S-10 |
| PB-MEM-04 | GPU | GL+Graph | 1080p ≤64MB / 4K ≤256MB | 1.25× | 1.5× | getGraphicsMemory | K-30、K-35 |
| PB-PWR-01 | 1080p30 硬解 | 整机 | ≤2.5W | 3.0W | 4.0W | 功率计 | K-11、T-13 |
| PB-PWR-02 | 1080p30 软解 | 整机 | ≤3.5W | 4.5W | 6.0W | 功率计 | K-19 |
| PB-PWR-03 | 4K60 SDR | 整机 | ≤4.5W | 5.5W | 7.0W | 功率计 | K-21、K-30 |
| PB-PWR-04 | 4K60 HDR | 整机 | ≤5.5W | 6.5W | 8.0W | 功率计 | K-22、K-34 |
| PB-PWR-05 | 后台音频 | 相对前台 | 30–60% | 70% | 90% | 功率计/电池 | A-13、C-08 |
| PB-AV-01 | 任意播放 | A/V drift | p95 ≤40ms | p99 ≤80ms | max >200ms | AudioClock + 相机 | K-05、K-33 |
| PB-AV-02 | 2h 播放 | 漂移斜率 | 首尾差 ≤20ms | ≤40ms | >80ms | 同上 | K-33 |
| PB-FRAME-01 | 1080p30 | 掉帧 | <0.2%/10min | <1% | >2% | 指标 + 相机 | K-31 |
| PB-FRAME-02 | 1080p60 | 掉帧 | <0.5%/10min | <1% | >2% | 同上 | K-31、K-32 |
| PB-FRAME-03 | 4K60 | 掉帧 | <0.5%/10min | <1% | >2% | 同上 | K-32 |
| PB-FRAME-04 | UI/动效 | 掉帧 | <1% | <3% | >5% | Profiler/帧统计 | V-01..V-13 |
| PB-FRAME-05 | 24p@60Hz | cadence | 3:2 可复现，±1 VSync | ±2 VSync | 随机卡顿 | 240fps 相机 | K-32 |
| PB-FRAME-06 | VRR | 切换频率 | ≤0.5 次/s | ≤1 次/s | 可见闪烁 | 日志/相机 | K-32 |
| PB-FRAME-07 | 帧调度 | jitter p99 | <2ms | <4ms | >8ms | trace | K-31 |
| PB-UI-01 | OSD | 显隐总预算（布局/绘制/动画） | ≤4ms/帧，60fps | 8ms/帧 | >16ms/帧 | Profiler | G-01、V-03；非重效果预算（播放态重效果目标 0） |
| PB-UI-02 | 手势 | 回调/HUD | ≤2ms，60fps | 4ms | 8ms | 埋点 | G-03..G-05、V-04 |
| PB-UI-03 | 面板 | 打开/关闭 | 300ms/200ms | 400/300ms | 600/500ms | 埋点 | G-17、V-06 |
| PB-UI-04 | 列表/海报墙 | 滚动 | 60fps，<1% 掉帧 | 50fps | <30fps | Profiler | L-16、V-08 |
| PB-SUB-01 | SRT/VTT | cue 渲染 | ≤2ms | 4ms | 8ms | Profiler | S-01 |
| PB-SUB-02 | ASS basic | cue 渲染 | ≤4ms | 6ms | 10ms | Profiler | S-02 |
| PB-SUB-03 | ASS complex/libass | 每帧 | ≤8ms | 12ms | 16ms | Profiler/GPU | S-14 |
| PB-SUB-04 | 双字幕 | basic/complex | 6ms/12ms | 8ms/16ms | 12ms/20ms | Profiler | S-10 |
| PB-SUB-05 | PGS/VobSub | 解码+blit | 5ms+2ms | 8ms+3ms | 12ms+5ms | Profiler | S-12 |
| PB-SUB-06 | 解析 | 10k SRT | ≤80ms（TaskPool） | 120ms | 200ms | 埋点 | S-01 |
| PB-SUB-07 | 自动匹配 | 5000 文件 | ≤300ms | 500ms | 1s | 埋点 | S-05 |
| PB-SUB-08 | 字幕内存 | 单/双轨 | 24MB/36MB | 32/48MB | 48/64MB | Profiler | S-10、S-11 |
| PB-THUMB-01 | 缩略图 | 单张 1080p | ≤120ms | 200ms | 400ms | 埋点 | L-06 |
| PB-THUMB-02 | 缩略图 | 首屏 20 张 | ≤500ms | 800ms | 1.5s | 埋点 | L-06、L-16 |
| PB-THUMB-03 | 缩略图 | 并发 | 4/2/1（高/中/低） | +1 | 超过解码实例 | 自建 | L-06、K-12 |
| PB-LIB-01 | 媒体库 | 冷启动首屏 | ≤1.5s | 2.0s | 3.0s | hitrace + 相机 | L-07、L-15 |
| PB-LIB-02 | 1 万条 | 搜索 p95 | ≤250ms | 400ms | 800ms | 埋点 | L-09、L-15 |
| PB-LIB-03 | 1 万条 | 扫描 | ≤90s | 120s | 180s | 计时 | L-07 |
| PB-LIB-04 | 导入 1000 条 | 后台 CPU | ≤30% | 40% | 60% | Profiler | L-01..L-04 |
| PB-LIB-05 | RDB | 写历史 | ≤2ms | 5ms | 10ms | 埋点 | L-08、L-11 |
| PB-NET-01 | HTTP | 探测 | ≤2s LAN/5s WAN | 3s/8s | 5s/12s | 埋点 | N-05 |
| PB-NET-02 | 弱网 | rebuffer | <1%（1.2×） | <2% | >5% | 计数器 | N-06、N-02 |
| PB-NET-03 | 直播 | 端到端延迟 | 3–6s HLS | 8s | 15s | 相机/日志 | N-02、N-04 |
| PB-NET-04 | 重连 | 恢复 | ≤5s | 8s | 15s | 埋点 | N-06 |
| PB-NET-05 | SMB | 连接/读吞吐/seek | 2s / ≥1.2× / 500ms | 3s / 1.1× / 800ms | 5s / <1× / 1.5s | 真机 | N-09 |
| PB-NET-06 | WebDAV/SMB loader | 回调延迟/内存 | <20ms / 32MB | 40ms / 48MB | 80ms / 64MB | 埋点 | N-07、N-08 |
| PB-CAST-01 | 投屏 | 首帧 | 3–8s | 10s | 15s | 录屏/相机 | C-04、C-05 |
| PB-CAST-02 | 投屏 | 暂停/回滚 | 100ms/500ms | 200/800ms | 500ms/1.5s | 埋点 | C-05、C-06 |
| PB-CAST-03 | 代理 | 吞吐/CPU/内存 | 20MB/s、<5%、32MB | 15MB/s、8%、48MB | <10MB/s、12%、64MB | iperf/Profiler | C-12、X-08 |
| PB-BG-01 | 后台音频 | 30min 断音/CPU | 0 次 / 30–60% | 1 次 / 70% | >1 次 / 90% | 真机 | A-13、C-08、C-11 |
| PB-BG-02 | PiP | 启动/首帧/100 次 | 300ms/100ms/0 泄漏 | 500/200ms | 800/300ms | 录屏/hidumper | C-09、C-10 |
| PB-BG-03 | 多窗口 | resize | 60fps，不重解码 | 50fps | 30fps | Profiler | C-17、G-24 |
| PB-POST-01 | GLES 后处理 | GPU 1080p/4K | 2ms/6ms | 3ms/8ms | 5ms/12ms | GPU Profiler | K-35、V-12 |
| PB-MOTION-01 | 动效 | 帧耗时 | 16.7ms@60 / 8.3ms@120 | 1.5× | 2× | Profiler/录屏 | V-01..V-08 |
| PB-MOTION-02 | blur/材质 | GPU/层数 | ≤2ms/层，≤1 层 | 3ms/层 | 5ms/层 | GPU Profiler | V-12、V-13 |
| PB-SOAK-01 | 8h | 崩溃/冻屏/PSS/fd | 0/0/≤10% 且 ≤50MB/0 增长 | 1 次/≤15% | >1 次/>20% | 自建 | T-14 |
| PB-SOAK-02 | 1000 seek | 成功率/P95 | ≥99.5% / ≤500ms | ≥99% / 800ms | <99% / 1.5s | 自建 | K-06、T-14 |
| PB-SOAK-03 | 100 切轨 | 成功率/P95/音频断 | ≥99% / 2s / ≤300ms | ≥98% / 3s | <98% / 5s | 自建 | K-08、T-14 |

---

## 4. T-12 设备分级与自动降级（主责条目）

### T-12 设备分级 / 自动降级

- **优先级 / 里程碑**: P0 · M1-C（分级/降级策略/提示可验收）；C（解码/内存/屏幕能力）；D（真机效果未验收）
- **验收等级**: E（三档模拟、降级顺序、提示、可恢复）；C（K-12 能力探测、display/HDR/thermal）；D（低端/旗舰对比未验收）
- **用户行为**: 低端设备自动关闭重特效/减少预加载/降低字幕开销，并明确提示“已为你优化性能”；用户可在设置中恢复；不会“越降越卡”；降级不影响播放正确性、字幕内容、音频同步。
- **实现方案**:
  1. `DeviceTierService` 启动后 50ms 内完成一次评分并缓存；输入：`deviceInfo.sdkApiVersion/deviceType/productModel`、`display.refreshRate/supportedRefreshRates/hdrFormats`、K-12 解码能力（H.264/HEVC/AV1 硬解、4K60、实例数）、`hidebug.getAppMemoryLimit()` @12（rssLimit/vmHeapLimit）、native `sysconf(_SC_PHYS_PAGES)`/`/proc/meminfo`（待验证）、`thermal.getLevel()` @9、当前电量/省电模式。
  2. 分档：`HIGH` / `MEDIUM` / `LOW`；未知能力 → `MEDIUM` 保守；用户手动“性能优先/画质优先”覆盖自动档，但安全/解码上限不可覆盖。
  3. 降级策略表（见下），按固定顺序、可逆、带迟滞；每次降级写 `degrade(reason, from, to, evidence)`。
  4. 运行时监控：10s 窗口的掉帧率、CPU、PSS、thermal；连续 3 个窗口超 guardrail 才降；连续 5min 稳定且 thermal ≤NORMAL 才升；最短 5min 一次变更。
  5. 提示：首次降级用 Toast/横幅 200ms 淡入，文案“已为你优化性能/画质，可在设置恢复”；不打断播放；诊断面板可查原因。
- **HarmonyOS API**:
  - `@ohos.deviceInfo` @6：`deviceType`、`marketName`、`productModel`、`hardwareModel`、`abiList`、`sdkApiVersion`；无总 RAM/CPU 频率 API（待验证 native/sysconf）。
  - `@ohos.display` @9/11/20：`getDefaultDisplaySync()`、`refreshRate`、`hdrFormats`、`supportedRefreshRates` @20（默认空）、`getBrightnessInfo()` @22。
  - `@ohos.thermal` @8/9：`getLevel()`、`registerThermalLevelCallback`；等级 COOL=0..ESCAPE=7（@11）。
  - `@ohos.hidebug` @12：`getAppMemoryLimit()`（rssLimit/vssLimit/vmHeapLimit/vmTotalHeapSize，KB）。
  - `OH_AVCodec_GetCapability`/`OH_AVCapability_IsHardware`/`GetMaxSupportedInstances` @10（K-12）。
  - 无权限；设备限制：TV/2in1 的 thermal/内存策略可能不同，逐设备验证。
- **最佳实践**:
  - 分级只影响体验，不影响正确性；不按品牌歧视；不因一次抖动降级。
  - 误判可手动覆盖；降级可逆；每次启动重新评估（内存/热会变）。
  - 不在首帧路径做重探测/重 IO；探测缓存键 `model + sdkApiVersion + build + abi + appVersion`。
  - 低内存回调 `onMemoryLevel` 先释放缩略图/海报缓存，不杀播放器、不清字幕。
  - 降级提示不重复弹；同一会话同一原因只提示一次。
- **最新特性**: API 20 `supportedRefreshRates`；API 22 `getBrightnessInfo`；API 26 新设备形态/材质 API 更重，V-13 门控；HDS 不可用时移除；API20 无 uiMaterial/hdsMaterial，必须走标准 ArkUI。
- **动效 / 视觉 / 触觉**: 低端关闭 blur/spring/粒子/光效，保留 100ms 淡入；中端 blur 半径减半、spring 改曲线；触觉不降级（成本低）；降级提示 200ms 淡入、2000ms 停留。
- **失败 / 降级**: 误判 → 设置可覆盖；能力探测失败 → 保守档；热节流 → 动态降级并提示；降级后仍卡 → 关闭后处理/降低 UI 动画帧率并记录；不得静默改用户片源分辨率。
- **性能预算**: 分级计算 <50ms；稳态降级决策 <1 次/10min，单会话 ≤6 次（§4.3）；不增加首帧 >10ms；提示动画 ≤200ms；降级日志 ≤1KB/次。
- **测试与验收**: E：三档模拟（内存/API/能力覆写）、降级顺序、提示、可恢复、迟滞、低内存；D：DEV-02/03/04 对比、热节流、8h 后档位稳定性；C：逐设备解码/显示能力。
- **风险 / Spike**: 无真机无法校准分档；`deviceInfo` 不直接给总 RAM/CPU 频率（待验证）；`getAppMemoryLimit` 不是总内存；用户反感“被降级”；热策略厂商差异；API20 设备缺指标导致误判。

### 4.1 分档建议

| 档位 | 判据（满足多数） | 播放策略 | UI/视觉 | 缩略图/库 | 字幕 |
|---|---|---|---|---|---|
| HIGH | 4K60 HEVC/AV1 硬解、RAM ≥8GB、120Hz/HDR、API ≥23 | 4K 优先、缓冲 5s、硬解 | 完整动效/材质/blur（受 V-13 门控） | 并发 4、预取海报 | libass/双 ASS 允许（≤8ms） |
| MEDIUM | 4K30 或 1080p60、RAM 6–8GB、60/90Hz、API 20–23 | 1080p 优先、缓冲 4s、硬解优先 | 减少 blur/粒子，spring→曲线 | 并发 2 | ASS basic + 双字幕 |
| LOW | 1080p30、RAM ≤6GB、60Hz、软解为主 | 1080p30、缓冲 3s、软解兜底 | 无 blur/材质/光效，120ms 淡入 | 并发 1、关闭海报预取 | 单字幕、无阴影/描边 |

> 判据是“建议”，不是硬编码；实际以 K-12 能力探测 + 运行时指标为准。HIGH 也不能承诺 4K60，必须逐片源验证。

### 4.2 降级顺序（严格）

| 顺序 | 动作 | 影响 ID | 说明 |
|---:|---|---|---|
| 1 | 关闭粒子/流光/点光源/重材质 | V-12、V-13、V-10、V-11 | 最大收益、最小正确性影响 |
| 2 | blur 半径减半 → 关闭 | V-12、V-13 | 播放态默认关闭；静态页可保留 |
| 3 | 动效分级：完整→减少→关闭 | V-02、V-01、T-04 | 200/300ms → 100ms → 0ms |
| 4 | 关闭 GLES 后处理 | K-35、V-12 | 默认关闭；开启才需降 |
| 5 | 字幕重样式：阴影/描边/背景→关；双→单；libass→basic | S-08、S-10、S-14 | 不丢字幕内容 |
| 6 | 缩略图/海报并发 4→2→1；缓存减半 | L-06、L-16 | 停止后台预取 |
| 7 | 媒体库扫描/导入批大小减半、暂停后台 | L-07、L-15 | 不打断当前播放 |
| 8 | 降低预加载/缓冲 | K-09 | 仅网络源；不牺牲 seek 正确性 |
| 9 | 硬解→软解（仅 Native；A 由系统） | K-11、K-15、K-16 | 软解再不行则提示 |
| 10 | 4K→1080p 建议（不擅自改源） | K-21、K-22 | 用户可见，可拒绝 |

**不得降级**：音频时钟/音画同步（K-05/K-33）、字幕内容与时间轴（S-01..S-11）、DRM/安全（K-17/X-*）、错误提示与诊断（K-10/T-08）、播放状态机正确性。

### 4.3 迟滞与回滚

- 降级触发：连续 3 个 10s 窗口掉帧 > guardrail，或 thermal ≥HOT，或 PSS > guardrail，或 CPU > guardrail 持续 30s。
- 升级触发：连续 5min 掉帧 < target、thermal ≤NORMAL、PSS < target、无 underrun；且距上次变更 ≥5min。
- 单会话最多 6 次自动变更；超过则锁定当前档并提示“设备性能受限”。
- 用户手动覆盖后 30min 内不再自动改回（除非 thermal ≥OVERHEATED 或 OOM 风险）。

---

## 5. T-13 首帧 / seek / 启动 / 内存 / 功耗基准（主责条目）

### T-13 首帧 / seek / 启动 / 内存 / 功耗基准

- **优先级 / 里程碑**: P0 · M1.5（全部真机）；M1-C 只做埋点/流程
- **验收等级**: D（全部未验收）；E 仅埋点/流程/模拟器相对回归；C 解码/HDR/刷新率能力
- **用户行为**: 同一片源/设备/构建下指标可重复；用户感知（相机/秒表）与数据一致；慢就是慢，不伪造“秒开”；失败/热节流有记录。
- **实现方案**:
  1. 启动：5 轮冷启动（每轮 force-stop + 清后台；至少 2 轮真正重启；回到基准温度）+ 5 轮热启动；PerfTest `APP_START_COMPLETE_TIME` @20 + 相机；分段记录 `onCreate`、`loadContent`、首帧、RDB open、首页数据。报告写明“force-stop”与“重启”的方法差异。
  2. 打开/首帧：A 用 `startRenderFrame` + `PlaybackMetrics` @23；B/C 在 Native 引擎回调同一 `PerfProbe`；相机 240fps 拍“点击→首帧”。
  3. seek：每轮 10min 播放 + 3 次 seek（10%/50%/90%）；另做 1000 次随机 seek（T-14）；记录 `seek`/`seekDone` 与目标帧上屏。
  4. 内存：每 10s 采 `getPss`/native heap/GPU 内存；8h soak 每 60s；记录 fd/线程数。
  5. 功耗：USB 功率计 1kHz，10min 稳态，去首尾 30s；`batteryInfo.nowCurrent` @12 × `voltage` @6 交叉；记录亮度/音量/网络/thermal。
  6. 画质/帧率：24p/30p/60p/120Hz 分档；24p 用 240fps 相机测 3:2；VRR 记录切换日志与闪烁。
  7. 结果写 `PerfRecord`（§1.3），原始 trace/视频/功率 csv 存证据目录。
- **HarmonyOS API**: 同 T-11；另用 `display.refreshRate` @7、`display.hdrFormats` @11、`display.supportedRefreshRates` @20、`display.getBrightnessInfo` @22、`thermal.getLevel` @9、`batteryInfo.batterySOC/voltage/batteryTemperature/nowCurrent` @6/12。
- **最佳实践**:
  - 冷启动前重启设备/清后台；热启动前保持应用在后台 30s。
  - 固定屏幕亮度 50%、音量 30%、飞行模式、Wi-Fi 固定 AP、电量 >80%、温度 <35°C。
  - 相机与设备时间码同步；首帧用“点击可见 + 画面变化”双标记。
  - 功耗测 10min 稳定段；HDR 单独测；120Hz 同时报 60/120Hz。
  - 结果波动 >20% 时增加样本/检查热/后台；不得挑最好的一次。
- **最新特性**: API 20 PerfTest；API 23 `getPlaybackStatisticMetrics`/`getCurrentPresentationTimestamp`；API 26 `LIP_ASYNC_*`；API 22 `getBrightnessInfo`；API 20 `supportedRefreshRates`。API20 设备缺 @23/@26，必须用相机/Profiler，报告中注明。
- **动效 / 视觉 / 触觉**: N/A（测量）；测试视频可叠加时间码，但不进入产品；相机拍摄 HDR 可能偏色，人工判读只用于帧数/卡顿，不用于画质结论。
- **失败 / 降级**: 相机丢帧 → 录屏 + 时间戳交叉；功率计不可用 → 电池电流估算并标“估算”；温度失控 → 暂停并记录；结果不可重复 → 增加样本/换设备；工具版本不符 → 标 BLOCKED。
- **性能预算**: 见 §3.3/§5.1；另加启动响应/完成时延、seek 成功率、缓冲比、热节流时间、8h 电量。
- **测试与验收**: D：DEV-02..DEV-07 每台 ≥5 次；报告含原始 trace/视频/功率曲线；未验收。E：埋点/流程/模拟器相对回归。
- **风险 / Spike**: 无真机/功率计/高速相机；HDR 拍摄色彩；不同系统版本调度；测试成本高；120Hz 掉帧阈值需按帧预算重算；SmartPerf/hidumper 命令差异。

### 5.1 启动/首帧/seek 分段预算

| 阶段 | 目标 | 护栏 | 失败 | 说明 |
|---|---:|---:|---:|---|
| 图标点击 → 首帧（冷启动，中端） | 1.2s | 1.5s | 2.5s | 含 Shell + 播放器页 + 本地 1080p |
| 图标点击 → Shell 可交互 | 500ms 模拟器 / 800ms 中端 / 1.2s 低端 | 1.2s | 2.0s | 不等待 RDB/网络 |
| 热启动 → 首帧 | 200ms | 500ms | 1.0s | 后台恢复 |
| 播放器页可交互 | 300ms | 500ms | 800ms | 控件可见/可点 |
| 本地 1080p 打开→首帧 | 300ms | 500ms | 800ms | 不含冷启动 |
| HTTP 1080p 打开→首帧 | 800ms | 1.2s | 2.0s | LAN |
| HLS VOD 首帧 | 1.5s | 2.5s | 3.5s | 不含直播边缘 |
| DASH VOD 首帧 | 1.5s | 2.5s | 4.0s | 边界待验证 |
| HTTP-FLV 首帧 | 1.0s | 1.5s | 2.5s | 直播 |
| 本地 4K60 首帧 | 500ms | 800ms | 1.5s | 硬解 |
| HTTP 4K60 首帧 | 1.5s | 2.5s | 4.0s | 硬解 |
| 引擎回退首帧 | 1.5s 本地 / 3s 网络 | 2.5/4s | 4/6s | 明示重启 |
| Surface/后台恢复 | 300ms | 500ms | 800ms | ≤2 帧黑 |
| 本地 seek 关键帧 | 120ms | 200ms | 350ms | 1080p |
| 本地 seek 精确 | 250ms | 350ms | 600ms | 1080p |
| 网络 seek LAN | 400ms | 800ms | 1.5s | 20Mbps |
| 网络 seek WAN | 800ms | 1.5s | 2.5s | 20Mbps |
| 4K 本地 seek | 200/400ms | 400/700ms | 800ms/1.2s | 关键帧/精确 |
| 缓冲恢复出声 | 200ms | 300ms | 500ms | A-02/A-03 |

### 5.2 内存预算分解

| 组件 | 1080p30 目标 | 4K60 目标 | 护栏 | 说明 |
|---|---:|---:|---:|---|
| 应用 PSS 总计 | ≤180MB | ≤400MB | 250/500MB | 含共享库；fail 350/600MB |
| 视频 packet 队列 | ≤32MB | ≤64MB | 1.25× | 32 包或 32MB 取小（1080p） |
| 音频 packet 队列 | ≤8MB | ≤16MB | 1.25× | 64 包或 8MB |
| PCM ring | ≤1MB | ≤2MB | 1.5× | 500ms–1s |
| 视频输出队列 | ≤3 帧 | ≤3 帧 | 4 帧 | Surface 模式由解码器持有 |
| 字幕索引+缓存 | ≤24MB 单/36MB 双 | 同 | 1.5× | S-10/S-11 |
| 缩略图 LRU | ≤64MB | ≤96MB | 1.5× | L-06 |
| 海报/列表缓存 | ≤32MB | ≤48MB | 1.5× | L-16 |
| 代理/网络缓存 | ≤32MB | ≤64MB | 1.5× | C-12/X-08 |
| Native 库常驻 | ≤32MB | ≤32MB | 48MB | FFmpeg/libsmb2/libcurl |
| GPU 内存 | ≤64MB | ≤256MB | 1.25× | `getGraphicsMemory` |

### 5.3 功耗/热预算

| 场景 | 目标 | 护栏 | 失败 | 测量 |
|---|---:|---:|---:|---|
| 1080p30 硬解本地 | ≤2.5W | 3.0W | 4.0W | USB 功率计，屏幕 50% |
| 1080p30 软解本地 | ≤3.5W | 4.5W | 6.0W | 同上 |
| 4K60 SDR 硬解 | ≤4.5W | 5.5W | 7.0W | 同上 |
| 4K60 HDR10 | ≤5.5W | 6.5W | 8.0W | 同上；相对 SDR +10–20% |
| 后台音频 30min | 前台 30–60% | 70% | 90% | 功率计/电池 |
| 暂停但 Surface 保持 | ≤1.0W | 1.5W | 2.5W | 目标待标定 |
| 机身温度 10min | ≤45°C | 48°C | 52°C | `batteryTemperature`/热像仪 |
| 热等级 10min | ≤HOT | WARNING | OVERHEATED | `thermal.getLevel()` |

> 功耗/温度是整机值，受屏幕亮度、网络、音量影响；报告必须带环境。HDR 亮度可能自动升高，需记录 `getBrightnessInfo().sdrNits` 与亮度位置。`batteryInfo.nowCurrent` @12 的充放电符号以设备为准，估算功率取绝对值并记录 `chargingStatus` @6。

### 5.4 性能测试用例清单（可执行）

> 统一前置：固定环境（§2.1）、性能包、片源 SHA-256、记录 §1.3。E 只做功能/相对回归；D 需真机。

| 用例 | 前置/步骤 | 指标 | 通过 | 等级 |
|---|---|---|---|---|
| PERF-01 冷启动 | force-stop/重启；点击图标；5 轮 | Shell/应用首帧 | PB-START-01/02 | D |
| PERF-02 热启动 | 后台 30s；返回；5 轮 | 恢复首帧 | PB-START-03 | D |
| PERF-03 本地 1080p 首帧 | SRC-01；打开→首帧；5 轮 | openToFirstFrame | PB-OPEN-01 | E/D |
| PERF-04 HTTP 1080p 首帧 | SRC-22；LAN；5 轮 | openToFirstFrame | PB-OPEN-02 | E/D |
| PERF-05 HLS VOD 首帧 | SRC-20；5 轮 | 首帧/rebuffer | PB-OPEN-03 | E/D |
| PERF-06 DASH VOD 首帧 | SRC-21；5 轮 | 首帧 | PB-OPEN-04 | E/C |
| PERF-07 HTTP-FLV 首帧 | SRC-11；直播 10min | 首帧/延迟 | PB-OPEN-05 | E/D |
| PERF-08 4K60 首帧 | SRC-02/03；硬解 | 首帧/掉帧/内存 | PB-OPEN-06、PB-MEM-02 | D |
| PERF-09 本地 seek | 10%/50%/90%；关键帧/精确；各 20 次 | P50/P95 | PB-SEEK-01/02 | E/D |
| PERF-10 网络 seek | LAN/WAN/1% 丢包；各 20 次 | P95/成功率 | PB-SEEK-03/04 | E/D |
| PERF-11 1000 seek | 10 组×100；混合模式 | 成功率/P95/漂移 | PB-SOAK-02 | D |
| PERF-12 100 切轨 | 音轨/字幕/视频轨交替 | 成功率/P95/音频断 | PB-SWITCH-01..04 | D |
| PERF-13 音轨/字幕切换 | 多轨 MKV/HLS | 切换时延/回滚 | PB-SWITCH-01/02 | E |
| PERF-14 字幕渲染 | SRT/VTT/ASS basic/双字幕 | 渲染 ms/内存 | PB-SUB-01..04/08 | E |
| PERF-15 位图/libass 字幕 | PGS/VobSub/复杂 ASS | 解码+blit/每帧 | PB-SUB-03/05 | D |
| PERF-16 缩略图 | 首屏 20；快速滚动 1000 项 | 首屏/单张/命中率/OOM | PB-THUMB-01..03 | D |
| PERF-17 媒体库 1 万条 | 搜索/扫描/分页/导入 1000 | P95/耗时/CPU/内存 | PB-LIB-01..05 | E/D |
| PERF-18 4K60 SDR/HDR | 10min 播放；60/120Hz | 掉帧/功耗/温度 | PB-DEC-03/04、PB-PWR-03/04 | D |
| PERF-19 功耗/热 | 1080p/4K/HDR 各 10min | 功率/温度/thermal | PB-PWR-01..04 | D |
| PERF-20 后台音频 | 30min 息屏；8h 待机 | 断音/CPU/电量 | PB-BG-01 | D |
| PERF-21 PiP | 进出 100 次；播放/暂停 | 启动/首帧/泄漏 | PB-BG-02 | D |
| PERF-22 投屏/代理 | 本地/鉴权源；4K；2h | 首帧/暂停/回滚/吞吐 | PB-CAST-01..03 | D |
| PERF-23 SMB/WebDAV | 4GB 文件；100 seek；2h | 连接/吞吐/seek/内存 | PB-NET-05/06 | D |
| PERF-24 UI/动效 | OSD/面板/列表/120Hz；减少动效 | 帧耗时/掉帧 | PB-UI-01..04、PB-MOTION-01 | E/D |
| PERF-25 8h soak | 循环播放 + 网络/前后台/息屏/旋转 | 崩溃/PSS/fd/漂移/温度 | PB-SOAK-01 | D |
| PERF-26 引擎回退 | A→B/C；本地/网络 | 回退首帧/进度 | PB-OPEN-08 | E/D |
| PERF-27 24p/VRR | 24p@60/120Hz；10min | cadence/切换/闪烁 | PB-FRAME-05/06 | D |
| PERF-28 包体/懒加载 | 构建产物；首次进 Engine C | HAP/so 体积/dlopen | K-37/K-38/K-39 | E/D |
| PERF-29 低端降级 | 强制 LOW；播放/UI/缩略图 | 降级顺序/可恢复/提示 | T-12 预算 | E/D |
| PERF-30 弱网/错误注入 | 1.2×/1%/50ms/断网/404/证书 | 恢复/错误分类/无 ANR | PB-NET-01..04 | E/D |

### 5.5 包体与加载预算

| 项 | 目标 | 护栏 | 失败 | 测量 | ID |
|---|---:|---:|---:|---|---|
| HAP 增量（含 Engine C） | ≤20MB/ABI | 24MB | 30MB | 构建产物 | K-37/K-38/K-39 |
| FFmpeg 5 个 `.so` stripped | ≤12MB/ABI | 14MB | 16MB | `llvm-size`/文件大小 | K-37 |
| FFmpeg 纯 demux 子集 | ≤8MB/ABI | 10MB | 12MB | 同上 | K-37 |
| libsmb2+libcurl+OpenSSL | ≤6MB/ABI | 8MB | 10MB | 同上 | K-38 |
| 常驻 NAPI 库加载 | ≤50ms | 80ms | 150ms | `hiTraceMeter` | K-39 |
| Engine C 首次 `dlopen` | ≤300ms | 500ms | 800ms | 打点 | K-16/K-39 |
| 1000 次加载/卸载 | 无泄漏/崩溃 | 1 次失败 | >1 次 | 自建 | K-39 |
| 符号/调试信息 | 不进入 HAP | — | 含 debug 符号 | `llvm-nm`/`readelf` | K-39 |
| ABI 拆分 | arm64/x86_64 分 HAP | — | 混包导致体积翻倍 | 构建产物 | K-36/K-39 |

> 包体不是“越小越好”而牺牲软解/兼容性；裁剪必须附能力矩阵与回归。不得为了包体关闭许可证/NOTICE/源码材料（X-11）。

---

## 6. 跨域性能预算矩阵（逐 ID 落地）

> 说明：本节把 §3.3 的预算按域拆开；每个域只列性能相关 ID 与新增约束，未列 ID 表示“无独立性能指标，引用所属域文档的 N/A/正确性要求”。所有数值是目标，D 未验收。

### 6.1 播放内核 K-01..K-17（01-playback-engine.md）

| ID | 性能条款 | 预算/门禁 | 测量 | E/D/C |
|---|---|---|---|---|
| K-01 | AVPlayer 生命周期/起播 | 本地 1080p 首帧 300/500/800ms；HTTP 800/1200/2000ms | `startRenderFrame` + `PlaybackMetrics` @23 + 相机 | E/D |
| K-02 | EngineRouter 探测 | 本地头嗅探 ≤64KB/<50ms；网络预检 <800ms（1.5s 超时）；缓存命中 <5ms；首帧增加 ≤200ms | `hiTraceMeter`；探测缓存 | E |
| K-03 | MediaSource 抽象 | loader 回调 <20ms（不含网络）；取消 <50ms；背压不丢数据 | 埋点/单测 | E/D |
| K-04 | SurfaceLease | bind/rebind <100ms；Surface 重建 ≤2 帧；不重建主画面根节点 | trace + 相机 | E/D |
| K-05 | PlaybackClock | 读 <1µs；重锁 <1ms；drift p95 40/p99 80ms；校正 ≤40ms、间隔 ≥500ms | AudioClock 日志/相机 | E/D |
| K-06 | seek 管线 | 本地 120/200/350ms（关键帧），250/350/600ms（精确）；网络 400/800/1.5s；1000 次成功率 ≥99.5% | `seekDone` + 相机 | E/D |
| K-07 | 起播/暂停/恢复 | 命令→UI ≤100ms；暂停/恢复 ≤150ms；错误恢复首帧 ≤1.5s | 打点 | E/D |
| K-08 | 切轨原子性 | 音轨 300ms、字幕 100ms、视频码率 1.5s；丢帧 ≤5；100 次成功率 ≥99% | `trackChange` | E/D |
| K-09 | 缓冲/队列/背压 | 视频 32 包/32MB；音频 64 包/8MB；PCM 500ms–1s；输出 ≤3 帧；VOD 5s 内二次缓冲 0；缓冲内存 ≤64+16MB | 自建计数/Profiler | E/D |
| K-10 | 错误/重试/诊断 | 错误页 <100ms；诊断生成 <200ms；重试退避 0.5/1/2/4/8s ×5；不阻塞 UI | 打点 | E |
| K-11 | 硬解/软解回退 | 回退决策 <300ms；回退首帧 ≤1.5s 本地；不得因回退重复起播 | trace | E/D |
| K-12 | 能力探测/设备分级 | 全量探测 ≤200ms；缓存命中 <5ms；探测内存 <2MB；缓存文件 <64KB；不与播放解码抢实例 | 打点/Profiler | E/C |
| K-13 | SurfaceLoss/旋转恢复 | 恢复 ≤300ms/≤2 帧；黑帧 ≤1；无旧 generation 残帧 | 相机/trace | E/D |
| K-14 | 引擎回退/切源重启 | 回退首帧 ≤1.5s 本地/3s 网络；进度保留误差 ≤2s；UI 明示 | 打点 | E |
| K-15 | Engine B | 首帧/seek/CPU/PSS ≤1.2× A（同源同设备）；仅 A 不支持容器 | A/B 对比 | D/C |
| K-16 | Engine C | 首帧/seek ≤1.3× A（纯 demux）；SMB 吞吐 ≥1.2× 源码率（M2）；RTSP 为 M3 目标、不进入 M2 发布；NAPI 开销 <5ms/回调 | A/C 对比 | D/C |
| K-17 | DRM/CENC | 不增加应用侧拷贝；DRM 失败不降级；首帧 +≤200ms（目标） | 打点 | C |

### 6.2 格式/编码 K-18..K-29（02-formats-codecs.md）

| ID | 性能条款 | 预算/门禁 | 测量 | E/D/C |
|---|---|---|---|---|
| K-18 | 容器/AVPlayer 边界 | 容器识别 <20ms；不整文件读；首帧不因探测增加 >200ms | 打点 | E/C |
| K-19 | 视频编码矩阵 | 1080p30 H.264 硬解应用 CPU ≤15/25/35%；软解 ≤45/60/75%；4K60 硬解 ≤25/35/50% | Profiler/hidebug | E/D/C |
| K-20 | 音频编码矩阵 | AAC 5.1 解码 ≤5% 整机；DTS/TrueHD 软解 ≤15%；切轨 <300ms | Profiler | C/D |
| K-21 | 10bit/4K60/AV1/VP9/VVC | 能力探测 ≤200ms；4K60 掉帧 <0.5/1/2%；软解不足则停止提示；不 4K 软解承诺 | Profiler/相机 | C/D |
| K-22 | HDR10/HLG | 探测 ≤50ms；不增加拷贝；4K60 HDR 掉帧 <0.5/1/2%；HDR/SDR 切换 <300ms；不每帧查 display | Profiler/相机 | C/D |
| K-23 | HDR Vivid | 识别 ≤50ms；切换 <500ms；强制 A；不增加应用拷贝；掉帧 <1/2% | 同上 | C/D |
| K-24 | HDR10+/DV | 容器解析 ≤20ms；不处理动态元数据；掉帧 <1/2%；不承诺全 Profile | 同上 | C/D |
| K-25 | 不支持格式提示 | 错误页 <100ms；诊断 <200ms；日志 ≤256KB；不阻塞 UI | 打点 | E |
| K-26 | faststart/moov/索引/怪例 | 容器扫描 ≤64KB/<20ms 本地、<800ms 网络；TS 有界 2MB/2s；内存 <4MB；不整文件读 | 打点/Profiler | E/D |
| K-27 | AVS3 | 1080p30 软解 ≤50% 整机（目标）；4K 不承诺；内存 <200MB；低端隐藏 | Profiler | C/D |
| K-28 | ISO/BDMV | ISO 打开 <2s；4K m2ts 起播 <3s；内存 <300MB；不整盘缓存 | 打点 | C/D |
| K-29 | 360/VR | 1080p30 60fps；4K60 GPU 不爆；传感器 ≤100Hz；功耗 +20% 可接受；低端降采样 | GPU Profiler | D |

### 6.3 渲染/同步 K-30..K-35（03-video-render-sync.md）

| ID | 性能条款 | 预算/门禁 | 测量 | E/D/C |
|---|---|---|---|---|
| K-30 | NativeWindow 零拷贝 | 1080p 提交 CPU <5%（不含解码）；4K60 Surface 6–8 buffer；无 `glReadPixels`/`memcpy` 热路径；1080p 掉帧 <0.2%，4K60 <0.5% | Profiler/代码审查 | D |
| K-31 | RenderOutputBufferAtTime | jitter p99 <2ms；迟到帧 <0.5%；输出队列 ≤3；seek 后首帧 ≤400ms；暂停无重复帧 | trace/相机 | D |
| K-32 | VSync/DisplaySoloist/VRR | 24p 3:2 ±1 VSync；刷新率切换 ≤0.5 次/s；VRR 省电 10–30%（目标）；无可见闪烁；暂停降频 | 240fps 相机/日志 | D |
| K-33 | A/V 同步 | p95 ≤40ms、p99 ≤80ms、max 200ms；2h 首尾差 ≤20ms；每秒校正 ≤2 次 | AudioClock/相机 | E/D |
| K-34 | HDR 元数据/CSC | 不增加应用拷贝；4K60 HDR 掉帧 <1%；HDR/SDR 切换 <300ms；亮度/功耗单独测 | Profiler/功率计 | C/D |
| K-35 | GLES/NativeImage 后处理 | 默认关闭；1080p ≤2ms、4K ≤6ms GPU；一次额外合成；延迟 +1 帧；仅 SDR/非 DRM/非 HDR | GPU Profiler | D/P2 |

### 6.4 音频 A-01..A-14（04-audio.md）

| ID | 性能条款 | 预算/门禁 | 测量 | E/D/C |
|---|---|---|---|---|
| A-01 | 音轨切换 | 本地 ≤300ms、网络 ≤1s；视频不停/≤1 帧黑；内存 +<2MB；100 次无句柄增长 | 打点 | E |
| A-02 | OHAudio 渲染 | 48k/2ch/S16LE 10ms 回调 CPU <3%；欠载 0/10min；seek 后 200ms 出声；内存 ≤1MB | Profiler/日志 | D |
| A-03 | 采样率/声道/PCM | 重采样 CPU <2%；5.1→2.0 <3%；转换延迟 <5ms；内存 <512KB；不使首帧 >300ms | Profiler | D |
| A-04 | 焦点/中断 | 事件→UI <100ms；增益渐变 20–50ms；1000 次无泄漏 | 埋点 | E/D |
| A-05 | 路由变化 | 事件→暂停 <150ms；静音间隙 <300ms；回调 <5ms；不频繁重建 renderer（>3/min 异常） | 日志 | D |
| A-06 | 音量/静音 | 手势→音量 <50ms；HUD 掉帧 <1%；增益渐变 ≥20ms 无爆音 | 打点 | E |
| A-07 | EQ | 10 段 CPU <3%（中端）；额外延迟 <10ms；内存 <1MB；100 次开关无泄漏 | Profiler | D |
| A-08 | 延迟校准 | 生效 <100ms；内存 500ms/48k/2ch ≈192KB；无爆音 | 打点 | D |
| A-09 | 音量增强 | 增益+限幅 CPU <2%；延迟 <5ms；内存 <256KB；无削波 | Profiler | D |
| A-10 | 夜间/DRC | CPU <2%；延迟 <10ms；内存 <256KB；无明显泵动 | Profiler/听感 | D |
| A-11 | EAC3/AC3 直通 | 直通 CPU/功耗低于 PCM；切换 <500ms；无爆音；PCM 回退不断同步 | 真机 | C/D |
| A-12 | AudioVivid | 解码 CPU/功耗待真机；内存设上限；downmix 不影响同步 | 真机 | C/D |
| A-13 | 后台/息屏音频 | CPU 为前台 30–60%；8h 电量可测；内存不增长；通知 ≤1Hz；无唤醒风暴 | 功率计/日志 | D |
| A-14 | 音乐模式 | 冷启动 <500ms（1k 库）；封面解码 <16ms/张；滚动 60fps；封面缓存 ≤32MB | Profiler | E |

### 6.5 字幕 S-01..S-17（05-subtitles.md）

| ID | 性能条款 | 预算/门禁 | 测量 | E/D/C |
|---|---|---|---|---|
| S-01 | SRT/VTT | cue 渲染 ≤2ms；10k 解析 ≤80ms；编码探测 64KB ≤5ms；内存 ≤24MB | Profiler | E |
| S-02 | ASS/SSA basic | cue 渲染 ≤4ms；复杂特效走 S-14；降级不丢内容 | Profiler | E |
| S-03 | SMI/SUB | best-effort 解析 ≤80ms；失败不阻塞播放；内存 ≤24MB | 打点 | E |
| S-04 | 编码识别 | 64KB ≤5ms；误判可手选；不整文件读 | 打点 | E |
| S-05 | 自动匹配 | 5000 文件 ≤300ms，可取消；不扫隐私目录；内存 <8MB | 打点 | E |
| S-06 | 内嵌轨 | 发现 ≤100ms（prepared 后）；切换 ≤100ms；无轨道提示 | 打点 | E |
| S-07 | 延迟调整 | 生效 <50ms；记忆写入 ≤2ms；不重置进度 | 打点 | E |
| S-08 | 样式/字体 | 样式变更 ≤4ms/次；字体加载不阻塞首帧；内存 ≤8MB | Profiler | E |
| S-09 | 位置/安全区/防重叠 | 布局 ≤2ms/次；旋转/折叠重排 ≤16ms；不遮挡 | 打点 | E |
| S-10 | 双字幕 | basic ≤6ms、complex ≤12ms；内存 ≤36MB；100 次切换无泄漏 | Profiler | E/D |
| S-11 | 按文件记忆 | RDB 写 ≤2ms；查询 O(1)/<5ms；不阻塞滚动 | 打点 | E |
| S-12 | PGS/VobSub | 解码 ≤5ms + blit ≤2ms；缓存 ≤16MB；4K 位图不 OOM | Profiler | D |
| S-13 | TTML | 解析 ≤80ms/10k cue；XXE 防护不增加 >5ms | 打点 | E |
| S-14 | libass/字体子集 | ≤8ms/帧 1080p；双 ASS ≤12ms；字体子集加载 ≤300ms；低端关闭/降分辨率 | Profiler | D |
| S-15 | 字幕搜索/下载 | 搜索 ≤2s（网络）；不阻塞播放；内存 <8MB | 打点 | D |
| S-16 | 弹幕 | 1080p 60fps；同屏 ≤200 条；GPU/CPU 预算 ≤4ms；可关闭 | Profiler | E |
| S-17 | AI 翻译 | 不默认上传；请求超时 ≤10s；不阻塞字幕显示；缓存 ≤8MB | 打点 | C |

### 6.6 播放控制/手势/UI P-01..P-18、G-01..G-20（06-player-ui-gestures.md）

| ID | 性能条款 | 预算/门禁 | 测量 | E/D/C |
|---|---|---|---|---|
| P-01 | 播放/暂停/OSD | 点击→状态 UI ≤100ms；OSD 动画 ≤4ms/帧；无重复起播 | 打点 | E |
| P-02 | 进度拖动/seek | seek 提交 ≤150ms；拖动不掉帧；seek ≤20/s；最终精确 | 打点/相机 | E |
| P-03 | 倍速 0.25–4x | 切换 ≤200ms 重锁；音调 CPU 增量 <5%；4x 不掉帧 | 打点 | E/D |
| P-04 | 音调校正 | 额外 CPU <5%；延迟 <20ms；0.25/4x 无爆音 | Profiler | D |
| P-05 | 长按临时倍速 | 按下→倍速 ≤100ms；松开恢复 ≤100ms；HUD 60fps | 打点 | E |
| P-06 | 倍速记忆 | 读 ≤5ms；写 ≤2ms；不阻塞起播 | 打点 | E |
| P-07 | A-B 循环 | 设点/清除 ≤50ms；边界误差 ≤1 帧；不重复解码 | 相机 | E |
| P-08 | 逐帧 | 单步 ≤150ms；硬解精度 D；连续 100 步无泄漏 | 相机 | E/D |
| P-09 | 章节 | 解析 ≤50ms；跳转 ≤300ms；无章节降级 | 打点 | E |
| P-10 | 续播 | 保存 ≤2ms；恢复误差 ≤2s；不阻塞首帧 | 打点 | E |
| P-11 | 完成行为 | 判定误差 ≤1s；倒计时 UI 60fps；不重复触发 | 打点 | E |
| P-12 | 跳过片头尾 | 跳转 ≤300ms；误跳可撤销；不重复 seek | 打点 | E |
| P-13 | 拖动预览 | 预览帧 ≤200ms/张；缓存 ≤64MB；拖动 50fps；可取消 | 打点 | E/D |
| P-14 | 截图 | 单张 ≤300ms；不阻塞播放；大图内存 ≤32MB | 打点 | E |
| P-15 | 书签 | 读/写 ≤5ms；列表 1k 滚动 60fps | 打点 | E |
| P-16 | 睡眠定时 | 触发误差 ≤1s；后台/息屏有效；不唤醒风暴 | 日志 | E/D |
| P-17 | 保持亮屏 | 不增加 CPU；退出即恢复；省电策略兼容 | 日志 | E |
| P-18 | 录制/GIF | 编码 CPU/存储待真机；DRM 禁止；不阻塞播放 | Profiler | D |
| G-01 | 布局/OSD 自动隐藏 | OSD 显隐 ≤4ms/帧；120Hz cap 60；自动隐藏 3/5s | Profiler | E |
| G-02 | 控制栏/缓冲/加载 | 状态切换 ≤100ms；缓冲指示延迟 200ms；无假进度 | 打点 | E |
| G-03 | 单击/双击 | 双击判定 ≤300ms；不误触；HUD 60fps | 打点 | E |
| G-04 | 横滑 seek | 回调 ≤2ms；HUD 60fps；seek ≤20/s；方向锁正确 | 打点 | E |
| G-05 | 竖滑亮度/音量 | 回调 ≤2ms；HUD 60fps；音量渐变 ≥20ms；系统权限 | 打点 | E |
| G-06 | 捏合缩放/平移 | 手势→矩阵 ≤16ms；GPU 合成不丢帧；双击复位 ≤200ms | Profiler | E |
| G-07 | 触摸锁 | 锁定/解锁 ≤100ms；防误触；状态可见 | 打点 | E |
| G-08 | 屏幕/方向锁 | 旋转恢复 ≤300ms；Surface 重建 ≤2 帧；状态保持 | 相机 | E/D |
| G-09 | 边缘防误触 | 命中判定 ≤2ms；不吞正常手势；可配置 | 打点 | E |
| G-10 | 画面比例/裁剪/旋转 | 应用 ≤50ms；GPU 缩放 ≤2ms；记忆写入 ≤2ms | 打点 | E |
| G-11 | 安全区/刘海 | 布局 ≤16ms；旋转/折叠重排 ≤32ms；不遮挡字幕 | 打点 | E |
| G-12 | 单手模式 | 切换 ≤150ms；布局不截断；平板不启用 | 打点 | E |
| G-13 | 无障碍布局 | 焦点移动 ≤50ms；语义树不阻塞帧；大字不截断 | 打点 | E |
| G-14 | 信息/统计面板 | 打开 ≤300ms；字段刷新 ≤1Hz；不增加播放开销 >1% | 打点 | E |
| G-15 | 空/错误/重试 | 错误页 ≤100ms；重试 ≤150ms 反馈；诊断 ≤200ms | 打点 | E |
| G-16 | 播放列表/队列 | 1k 项滚动 60fps；拖拽 ≤16ms/帧；内存 ≤10MB | Profiler | E |
| G-17 | 面板入口 | 打开 300ms/关闭 200ms；状态回显 ≤50ms；不可用置灰 | 打点 | E |
| G-18 | 分享/Open With | 分享面板 ≤300ms；准备 ≤300ms/100MB；不阻塞播放 | 打点 | E |
| G-19 | 触觉/音效 | 触觉 ≤10 次/min；音效 ≤100ms；不抢音频焦点；无帧开销 | 日志 | E |
| G-20 | 键盘/手柄 | 按键→动作 ≤50ms；焦点不丢；2in1 真机 D | 打点 | D |

### 6.7 媒体库 L-01..L-21（07-media-library-files.md）

| ID | 性能条款 | 预算/门禁 | 测量 | E/D/C |
|---|---|---|---|---|
| L-01 | DocumentPicker 导入 | 多选 1000 后台处理；UI 不卡；单条 ≤5ms 记录 | Profiler | E |
| L-02 | Photo/AudioPicker | 复制 1000 条 CPU ≤30%；不阻塞 UI；空间不足清理 `.part` | Profiler | E/D |
| L-03 | PhotoPickerComponent | 首屏 ≤500ms；滚动 60fps；内存 ≤64MB | Profiler | E/D |
| L-04 | 持久 URI/沙箱复制 | 单文件复制 ≥50MB/s（IO 允许）；校验 ≤100ms/GB；不半条记录 | 打点 | E |
| L-05 | 元数据提取 | 单文件 ≤200ms；批量 100 条 ≤20s；失败不阻塞；内存 <16MB | 打点 | E |
| L-06 | 缩略图 | 单张 ≤120ms；首屏 20 张 ≤500ms；并发 4/2/1；命中率 ≥95%；缓存 ≤64MB | 打点 | D |
| L-07 | 扫描/增量/重扫 | 1 万条 ≤90s；增量 ≤10s；断点续扫；CPU ≤30%；内存 ≤64MB | 打点 | E/D |
| L-08 | 历史/最近 | 查 ≤10ms；写 ≤2ms；1k 列表 60fps；续播误差 ≤2s | 打点 | E |
| L-09 | 搜索/筛选 | 1 万条 p95 ≤250ms；中文/emoji 正确；无注入；内存 <16MB | 打点 | E/D |
| L-10 | 收藏/合集 | 1k 项 60fps；排序 ≤50ms；写 ≤2ms | 打点 | E |
| L-11 | 播放列表 CRUD | 1 万条加载 ≤500ms；拖拽 60fps；重复项 O(1) | 打点 | E |
| L-12 | 队列 CRUD | 1k 队列 ≤10MB；拖拽/多选 60fps；去重 ≤100ms/1k | Profiler | E |
| L-13 | M3U/PLS | 1 万条解析 ≤300ms；编码探测 ≤5ms；路径校验 <5ms | 打点 | E |
| L-14 | 隐私目录排除 | 过滤 <5ms/1k；六出口全部过滤；不写日志 | 打点/grep | E |
| L-15 | 1 万条库性能 | 冷启动首屏 ≤1.5s；分页 ≤50ms/页；缩略图 LRU；内存 ≤180MB | Profiler | D |
| L-16 | 海报墙 | 滚动 60fps；掉帧 <1%；并发 4/2/1；1 万条无错位 | Profiler | E |
| L-17 | TMDB/NFO | 网络超时 ≤10s；解析 ≤100ms；失败占位；不阻塞滚动 | 打点 | D |
| L-18 | Wi-Fi 传输 | 局域网 ≥20MB/s；token；二维码；仅 LAN；CPU <5% | iperf | D |
| L-19 | 下载/离线 | 下载队列 ≤3；断点；校验 ≤100ms/GB；存储配额；不阻塞播放 | 打点 | D |
| L-20 | 备份/恢复 | 1 万条 ≤1s；版本兼容；不备份凭据；内存 <16MB | 打点 | E |
| L-21 | Trakt | 同步 ≤2s/100 条；失败不阻塞；隐私 | 打点 | C |

### 6.8 网络 N-01..N-18（08-network-sources.md）

| ID | 性能条款 | 预算/门禁 | 测量 | E/D/C |
|---|---|---|---|---|
| N-01 | HTTP/HTTPS | 首帧/seek 判定引用 §3.3 `PB-OPEN-02`（800/1200/2000ms）与 `PB-SEEK-03`（400/800/1500ms）；WAN 首帧场景目标 ≤3s、WAN seek 引用 `PB-SEEK-04`；缓冲内存 ≤16MB；软解 CPU ≤35% 单核 | 埋点 | E/D |
| N-02 | HLS | 首帧引用 `PB-OPEN-03`（1.5/2.5/3.5s）；码率切换引用 `PB-SWITCH-03`；rebuffer 引用 `PB-NET-02`；直播延迟 3–6s（场景目标）；内存 ≤24MB | 埋点/相机 | E/D |
| N-03 | DASH | 首帧引用 `PB-OPEN-04`（1.5/2.5/4.0s）；码率切换引用 `PB-SWITCH-03`；seek 引用 `PB-SEEK-03`；rebuffer <1%；内存 ≤24MB | 埋点 | E/C |
| N-04 | HTTP-FLV | 首帧引用 `PB-OPEN-05`（1.0/1.5/2.5s）；直播延迟 1–3s（场景目标）；rebuffer <1%；CPU 硬解 ≤10%；内存 ≤16MB | 埋点 | E/D |
| N-05 | 网络探测 | 探测 ≤2s LAN/5s WAN；历史 500 条搜索 <50ms；添加弹层 <200ms；内存 <8MB | 打点 | E |
| N-06 | Range/seek/缓存/重连 | seek 引用 `PB-SEEK-03/04`；重连 ≤5s；切网 ≤5s；rebuffer <1%；内存 ≤16MB | 打点 | E/D |
| N-07 | MediaSourceLoader | 回调 <20ms；单句柄 4 并发；块 256KB–1MB；缓存 4–8MB；内存 ≤32MB | 打点 | E/D |
| N-08 | WebDAV | 连接 ≤2s；浏览 ≤500ms/100 项；seek 引用 `PB-SEEK-03`；TLS 握手 ≤800ms；内存 ≤16MB | 打点 | D |
| N-09 | SMB（M2） | 连接 <2s；读 ≥1.2× 源码率；LAN 1GbE ≥60MB/s（目标）；seek <500ms；内存 ≤16MB/连接 | iperf/真机 | D |
| N-10 | DLNA（M2） | 发现 <3s；100 设备解析 <100ms；内存 <20MB；CPU <2% | 打点 | D |
| N-11 | FTP/SFTP（M3） | 连接 ≤3s；seek ≤2s；吞吐 ≥1.2×；内存 ≤16MB；不进入 M2 发布 | 真机 | D |
| N-12 | NFS（M3） | 连接/吞吐待验证；不阻塞 UI；内存 ≤16MB | 真机 | C |
| N-13 | RTSP（M3；不进入 M2 发布） | 首帧 ≤2s（LAN）；直播延迟 1–3s；重连 ≤5s；内存 ≤24MB | 真机 | D |
| N-14 | RTMP（M3） | P2/M3；不计入 M1/M2 性能承诺；若做，首帧 ≤2s、延迟 ≤3s | 真机 | C |
| N-15 | 云盘 | OAuth/限流；首帧 ≤3s；不阻塞；缓存 ≤64MB | 打点 | C |
| N-16 | Plex/Emby/Jellyfin | 浏览 ≤1s；直连/转码首帧 ≤3s；不承诺 4K 转码 | 打点 | C |
| N-17 | IPTV/EPG | 切台 ≤2s；EPG 解析 ≤500ms/万条；内存 ≤32MB | 打点 | C |
| N-18 | 网络诊断 | 连通性/DNS/RTT/带宽 ≤10s；不阻塞播放；日志脱敏 | 打点 | E |

> 判定口径：网络类首帧/seek 一律以 §3.3 的 `PB-OPEN-*`/`PB-SEEK-*` 三级表为准；上表出现的绝对秒数只是场景目标，不另立阈值。RTSP/RTMP/FTP/SFTP/NFS 为 M3，不进入 M2 性能承诺。

### 6.9 投屏/后台/PiP C-01..C-16（09-cast-background-pip.md）

| ID | 性能条款 | 预算/门禁 | 测量 | E/D/C |
|---|---|---|---|---|
| C-01 | AVSession | 状态更新 ≤1Hz；单次 IPC <2ms；不重复卡片 | 打点 | D |
| C-02 | 通知/锁屏 | 更新 ≤1Hz；封面解码 ≤16ms；不阻塞播放 | 打点 | D |
| C-03 | 耳机/媒体键 | 按键→动作 ≤100ms；不重复 | 打点 | D |
| C-04 | AVCastPicker | 打开 ≤300ms；设备发现 ≤3s；失败回滚 ≤500ms | 打点 | D |
| C-05 | 投屏 mediaUri+代理 | 首帧 3–8s；暂停 <100ms；回滚 <500ms；代理 ≥20MB/s | 录屏/iperf | D |
| C-06 | 投屏失败回滚 | 本地恢复 <500ms；进度误差 ≤2s；UI 明示 | 打点 | E |
| C-07 | DLNA 渲染器 | 发现 ≤3s；首帧 ≤5s；控制 ≤200ms | 真机 | D |
| C-08 | 后台连续任务 | 30min 不断音；8h 电量可测；CPU 30–60% 前台；无唤醒风暴 | 功率计 | D |
| C-09 | PiP 入口/控制 | 启动 <300ms；首帧 <100ms；100 次无泄漏 | 录屏/hidumper | D |
| C-10 | PiP SurfaceLease | pin/恢复 ≤300ms；无 Surface 泄漏；≤2 帧黑 | 打点 | D |
| C-11 | 息屏音频 | 30min 不断音；8h 电量；通知 ≤1Hz | 功率计 | D |
| C-12 | 投屏代理安全 | 1080p 20Mbps/4K 60Mbps；CPU 5%/8%/12%；内存 32/48/64MB；每 token 4/全局活动 4/socket 16；2h 无 fd 泄漏 | iperf/Profiler | D |
| C-13 | 外接显示/HDMI | 切换 ≤500ms；音频不断；分辨率/刷新率能力；不重解码 | 打点 | C/D |
| C-14 | 跨设备续播 | P2/M3；同步 ≤2s；失败不阻塞；不承诺 | 打点 | C |
| C-15 | DLNA server | P2/M3；并发 ≤4；CPU <10%；内存 <32MB | 真机 | D |
| C-16 | 远程控制 | 配对 ≤2s；指令 ≤200ms；4 并发；无句柄泄漏 | 真机 | D |

### 6.10 应用外壳/多窗口 G-21..G-27、C-17..C-18（10-app-shell-adaptive.md）

| ID | 性能条款 | 预算/门禁 | 测量 | E/D/C |
|---|---|---|---|---|
| G-21 | Navigation/外壳/V2 | Shell 冷启动 500/800/1200ms；热启动 <200ms；push <300ms；Tab <100ms | Profiler/相机 | E/D |
| G-22 | 响应式布局 | 断点重排 <16ms/帧；旋转不丢状态；无溢出 | Profiler | E |
| G-23 | 平板/折叠完整形态 | 悬停/分栏重排 ≤32ms；折叠切换 ≤300ms；无黑屏 | 打点 | D |
| G-24 | 迷你/全屏 Surface | 切换 60fps，黑帧 ≤1；Surface 不重建；音频不断 | 录屏 | E/D |
| G-25 | TV | P2/M3；焦点移动 ≤50ms；10-foot 布局；不承诺性能 | 真机 | D |
| G-26 | 设置/数据层 | 打开 <100ms；保存 <50ms；RDB 1 万条分页 <50ms；迁移 <2s | 打点 | E/D |
| G-27 | Open With/深链 | 冷启动 ≤1.5s；解析 ≤5ms；确认 ≤100ms；非法拒绝 | 打点 | E |
| C-17 | 多窗口基础 | resize <8ms 处理；60fps；不重解码；音频焦点正确 | Profiler | D |
| C-18 | 多窗口/折叠高级 | 拖拽 ≤16ms/帧；跨窗口恢复 ≤500ms；多实例 <1s | 打点 | D |

### 6.11 安全/构建 X-01..X-12、K-36..K-40

| ID | 性能条款 | 预算/门禁 | 测量 | E/D/C |
|---|---|---|---|---|
| X-01 | 权限矩阵 | 检查 <10ms，主线程一次并缓存；不阻塞首帧 | 打点 | E |
| X-02 | 首启/隐私 | 可交互 <500ms；隐私页 <100KB；不加载网络 | 打点 | E |
| X-03 | 隐私锁 | 锁屏 <150ms；PBKDF2 210k <400ms 后台；生物识别 <300ms；不阻塞音频 | 打点 | E/D |
| X-04 | 完整锁/儿童锁 | 查询 +<5ms/1000；锁表 <1MB；路由拦截 <2ms | 打点 | E |
| X-05 | Asset Store | add/query <50ms；启动不批量读；连接前最多一次 | 打点 | E |
| X-06 | 日志脱敏 | 日志 <1% CPU；单条 <1ms；环形 512KB；导出 <2s/10MB | 打点 | E |
| X-07 | TLS/cleartext | 握手 50–300ms；证书链 <20ms；会话级缓存；不每分片重验 | 抓包/打点 | E/D |
| X-08 | 局域网代理 | 1080p 20Mbps/4K 60Mbps；CPU 5%/8%/12%；内存 32/48/64MB；每 token 4/全局活动 4/socket 16；2h 无泄漏 | iperf/Profiler | D |
| X-09 | DLNA XXE/SSDP | 发现 <3s；100 设备 <100ms；内存 <20MB；CPU <2% | 打点 | D |
| X-10 | SMB 安全 | 连接 <2s；签名 +5–15%；seal +20–40%；读 ≥1.2×；seek <500ms | 真机 | D |
| X-11 | 许可证/CVE/SBOM | 构建产物 <8MB/ABI；SBOM <2MB；CI 扫描 <10min；运行时零开销 | 构建 | E |
| X-12 | 深链/分享 | 解析 <5ms；确认 <100ms；分享准备 <300ms/100MB；不阻塞冷启动 | 打点 | E |
| K-36 | 工具链/构建 | clean ≤20min；增量 ≤3min；configure ≤60s；构建记录 ≤1s | 构建 | E/D |
| K-37 | FFmpeg LGPL | 5 个 `.so` stripped ≤12MB/ABI；纯 demux ≤8MB；首次 `dlopen` ≤300ms；常驻 ≤32MB | 构建/运行时 | D |
| K-38 | libsmb2/libcurl | 三库 ≤6MB/ABI；SMB 连接 <2s；读 ≥1.2×；TLS 握手 ≤800ms；内存 ≤16MB/连接 | 构建/真机 | D |
| K-39 | ABI/SONAME/16KB/懒加载 | 常驻 NAPI 加载 ≤50ms；Engine C 首次 `dlopen` ≤300ms；HAP +≤20MB/ABI；1000 次加载无泄漏 | 构建/真机 | D |
| K-40 | HAP/签名/CI | 构建产物可复现；CI smoke <10min；安装/启动 D | 构建 | E/D |

### 6.12 测试/无障碍/i18n T-01..T-10（13-testing-accessibility-i18n.md）

| ID | 性能条款 | 预算/门禁 | 测量 | E/D/C |
|---|---|---|---|---|
| T-01 | i18n | 切换语言 ≤300ms；不重启应用；首屏不阻塞 | 打点 | E |
| T-02 | 字符串外置/pseudo | 长度膨胀 1.3–2× 不截断；RTL 布局 ≤16ms 重排 | 截图/Profiler | E |
| T-03 | 读屏语义 | 语义树构建 <50ms；焦点移动 ≤50ms；不阻塞帧 | 打点 | E/D |
| T-04 | 大字体/高对比/减少动效 | 字体 2× 布局重排 ≤32ms；减少动效 0/100ms；不截断 | 截图/录屏 | E |
| T-05 | 设备/片源/网络矩阵 | 单用例启动 <5s；100 条 <30min；能力探测 <2s/设备；证据 <20MB/条 | 测试 | E |
| T-06 | E/D/C 证据 | 每项证据含设备/构建/日期/原始数据；无真机标未验收 | 审计 | E |
| T-07 | claims | 禁止“全格式/全特效/性能极致”；性能只写目标/未验收 | 审计 | E |
| T-08 | 诊断导出 | 生成 ≤2s/10MB；脱敏；不阻塞播放 | 打点 | E |
| T-09 | 无障碍审计 | 检查表覆盖；回归 ≤1 天；无 P0 | 审计 | E |
| T-10 | 合规 | 个人使用边界；上架重评；无 GPL/nonfree | 审计 | E |

### 6.13 动效/视觉 V-01..V-13（对接 90/91）

> 90/91 已产出（90 v1.1、91 v0.2）；本节只保留性能契约并引用 90 §2.2/91 §2.6 的 token，不另立第二套。详细契约见 §12。

| ID | 性能条款 | 预算/门禁 | 测量 | E/D/C |
|---|---|---|---|---|
| V-01 | 动效 token | fast 120ms/normal 200ms/exit 150ms/panel 300ms；曲线固定；掉帧 <1% | 录屏/Profiler | E |
| V-02 | 动效分级 | 完整/减少/关闭；减少 100ms 或 0ms；无动效兜底 | 状态/录屏 | E |
| V-03 | OSD 显隐 | ≤4ms/帧；60fps cap；自动隐藏 3/5s | Profiler | E |
| V-04 | 手势 HUD | ≤2ms/回调；60fps；数值滚动无抖动 | 打点 | E |
| V-05 | 加载/错误动效 | 指示器 ≤2ms/帧；错误出现 ≤200ms；低端静态 | Profiler | E |
| V-06 | 页面转场 | push 300ms、pop 250ms、替换 200ms。检查白屏及返回手势跟手。 | 录屏 | E |
| V-07 | mini→全屏 | 目标 320ms（full→mini 280ms）；spring 实际 settle 以 onFinish/geometryTransition 完成为准，350ms 仅作 guardrail；Surface 不重建；黑帧 ≤1 | 录屏 | E/D |
| V-08 | 列表/卡片/海报墙 | 60fps；掉帧 <1%；虚拟列表；拖拽 ≤16ms/帧 | Profiler | E |
| V-09 | 主题 | 切换 ≤300ms；不重载内容；对比度达标 | 打点 | E |
| V-10 | HDS/hdsMaterial | 仅 API/设备可用时启用；不可用回退标准 ArkUI；GPU ≤3ms/层 | Profiler | C/D |
| V-11 | uiMaterial/ImmersiveMaterial | API26+；不可用回退；GPU ≤3ms/层；播放态禁用 | Profiler | C/D |
| V-12 | blur/阴影/光效/排版 | blur ≤2ms/层 1080p；总 ≤4ms；≤1 层；blur/材质二选一、流光/点光源二选一；粒子默认禁用；播放态禁用 | GPU Profiler | C/D |
| V-13 | 视觉门控/播放态禁用 | 逐 API/设备门控；播放态关闭重特效；可手动关；不影响解码/字幕 | 打点/Profiler | E |

---

## 7. AVPlayer vs Native 基准（A/B/C）

### 7.1 对比目的与边界

- **目的**：确认 B/C 是否值得为某容器/协议启用；不是证明 Native 更快。
- **A**：系统集成最深，HDR/DRM/PiP/投屏/后台/系统播控只有 A；应用拿不到 PCM 与逐帧解码耗时。
- **B**：AVDemuxer + OHCodec，补 AVI/WMV/RMVB/FLV/ASF/VOB 等本地/HTTP 传统容器；应用可控 Surface/队列/时钟，但多一次 NAPI 边界与自建管线。
- **C**：FFmpeg demux/自定义 AVIO + OHCodec；M2 只补 SMB/自定义 AVIO，RTSP/RTMP 为 M3（ADR-006，不进入 M2 发布）；开销最大，只应在协议不可替代时启用。
- **禁止**：把“B/C 在某个容器上首帧略快”写成“Native 引擎更快”；不得对 HDR/DRM/4K60 用 B/C 做性能宣传。

### 7.2 基准矩阵

| 片源 | 引擎 | 对比项 | 说明 |
|---|---|---|---|
| SRC-01 MP4 H.264 1080p30 | A vs B | 首帧/seek/CPU/PSS/掉帧/drift | B 支持但默认 A；验证 B 是否 ≤1.2× A |
| SRC-02 MP4 H.264 4K30 | A vs B | 首帧/解码 CPU/内存 | 硬解能力 C |
| SRC-03 MP4 HEVC 4K60 HDR10 | A only | 首帧/掉帧/功耗/热 | HDR 强制 A；B 不做 |
| SRC-07 MKV H.264 1080p | A vs B | 首帧/seek/字幕轨 | 容器支持边界 |
| SRC-10 TS H.264 | A vs B | 首帧/seek/时间戳 | A 原生支持；B 仅对比 |
| SRC-12 AVI Xvid | B only | 首帧/seek/CPU/PSS | A 不支持；无 A 基线，只报绝对值 |
| SRC-23 SMB MP4 | C vs A+代理 | 首帧/seek/吞吐/CPU | 两条路径都测；代理吞吐见 C-12 |
| SRC-24 RTSP | C only | 首帧/延迟/重连 | A 不支持 |
| SRC-25 损坏/截断 | A/B | 错误时延/无崩溃 | 不计入性能达标，只记正确性 |

### 7.3 测量流程

1. 同设备、同片源、同亮度/音量/网络/温度；A/B 交替 5 轮，每轮 30s 预热 + 10min 播放 + 3 次 seek。
2. 记录：`openToFirstFrame`、`prepare`、`firstFrameDecapsulation`（A @23）、`seek P50/P95`、应用 CPU、整机 CPU、PSS、GPU 内存、掉帧、stall、drift、功耗、thermal。
3. A 的 `PlaybackMetrics` @23 只在 API23+ 可用；API20 用埋点+相机；B/C 用同一 `PerfProbe`。
4. 结果按 §1.3 记录；比值 `B/A`、`C/A` 用 p50 与 p95 两列，不用单次最好值。
5. 统计：5 轮 p50/p95；若两组重叠区间 >20%，判“无显著差异”，不宣称优劣。

### 7.4 通过门禁

| 指标 | B vs A | C vs A（纯 demux） | 不通过处置 |
|---|---|---|---|
| 首帧 | ≤1.2× | ≤1.3× | 该容器仍归 A；C 只保留协议不可替代场景 |
| seek P95 | ≤1.2× | ≤1.3× | 同上 |
| 应用 CPU | ≤1.1× | ≤1.2× | 优化管线或回退 A |
| PSS | ≤1.1× | ≤1.2× | 缩队列/缓存 |
| 掉帧 | ≤A + 0.2pp | ≤A + 0.3pp | 查 Surface/队列 |
| A/V drift | p95 ≤40ms | p95 ≤40ms | 不允许上线 |
| 8h 泄漏 | PSS ≤10% | 同 | 阻断 |

> 若 A 不支持该源（AVI/RMVB/RTSP/SMB），没有 A 基线，则用“绝对预算 + 不劣化播放正确性”判定；不得伪造 A 数据。

### 7.5 零拷贝、线程、队列与背压（A/B/C 共用约束）

- **A**：AVPlayer 内部管线，应用只控制 Surface/策略；不得自建第二套缓冲；`PlaybackStrategy.preferredBufferDuration` @12、`preferredBufferDurationForPlaying` @18、`thresholdForAutoQuickPlay` @18、`keepDecodingOnMute` @20。
- **B/C**：
  - 视频解码必须 `OH_VideoDecoder_SetSurface` Surface 模式；`OH_NativeWindow_CreateNativeWindowFromSurfaceId` @12 或 `OH_ArkUI_XComponent_GetNativeWindow` @19。
  - `OH_NativeImage_Create` @9 + GLES 只用于 SDR/非 DRM/非 HDR 后处理；`OH_NativeImage_SetDropBufferMode` @17 丢旧帧；`CreateWithSingleBufferMode` @22 低延迟需 Spike，不默认开。
  - `OH_NativeWindow_SetBufferHold` @12 是“单帧预缓存、延迟一帧上屏”，不是清残帧；启用时额外 +1 VSync（60Hz ≈16.7ms），必须计入延迟预算。
  - 线程：控制线程（命令串行）、reader（demux）、视频解码回调、音频解码回调、音频渲染回调、时钟/统计；禁止跨线程直接调 OHCodec 控制 API；控制命令投递任务队列。
  - 队列：视频 packet 32 包或 32MB（取小）；音频 64 包或 8MB；PCM ring 500ms–1s；视频输出 ≤3 帧；高/低水位 75%/25%。
  - 背压：reader 高水位等待（条件变量 50ms 超时 + cancel 检查）；解码输入由回调驱动；音频回调不阻塞，PCM 不足输出静音并标记 underrun。
  - 内存：1080p 管线 ≤96MB；4K ≤256MB；低内存回调丢非关键帧 packet、清 PCM、降低预读；不在回调里分配大对象/打日志。
  - 错误：回调只置原子错误码 + 唤醒控制线程；控制线程统一 teardown，禁止回调里 destroy codec。
- **测量**：`OH_HiTrace_StartTraceEx` @19 包住 `readSample/decode/render`；每 5s 输出队列深度/水位/underrun 计数；8h 无单调增长。

---

## 8. AudioClock / VSync / VRR

### 8.1 时钟

| 引擎 | 主时钟 | 采样 | 重锁事件 | 预算 |
|---|---|---|---|---|
| A | `getPlaybackPosition()` @18（ms）/ `getCurrentPresentationTimestamp()` @23（µs） | 250ms；UI 插值 ≤250ms；不用 `timeUpdate` 作主时钟 | seek/切轨/倍速/路由/中断/后台恢复/引擎切换 | 读 <1µs；重锁 <1ms；drift p95 40/p99 80ms |
| B/C | `OH_AudioRenderer_GetAudioTimestampInfo` @15（framePosition+timestamp ns）− `GetLatency` @23 | 每回调或 50ms；`GetLatency` 只校准、勿高频 | flush/seek/路由/倍速/underrun/切轨 | 同 A；音频回调 CPU <3% |

- 无音频/音频失败 → steady clock；音频时间戳连续 3 次无效 → 降级并标记诊断。
- 漂移策略：|video-audio| >40ms 渐进校正；>80ms 丢/重复帧追；>200ms 硬重锁；单次 ≤40ms；间隔 ≥500ms；每秒校正 ≤2 次。
- 2h 验收：首尾漂移差 ≤20ms；不允许单调增长；`LIP_ASYNC_COUNT/TOTAL_LIP_ASYNC_TIME` @26 只作 A 的诊断，不替代相机唇音。

### 8.2 VSync / DisplaySoloist / VRR

- **A**：AVPlayer 内部调度；应用不能直接 `RenderOutputBufferAtTime`；只能通过 `PlaybackStrategy`/系统刷新率策略影响。验收用 `display.refreshRate` @7 + 相机。
- **B/C**：
  - `OH_DisplaySoloist_Create/Start/Stop/Destroy/SetExpectedFrameRateRange` @12；回调不得阻塞；期望范围 0–120。
  - `OH_NativeVSync_Create` @9 / `RequestFrame` @9 / `GetPeriod` @10 / `DVSyncSwitch` @14 / `SetExpectedFrameRateRange` @20。
  - `OH_NativeVSync_Create_ForAssociatedWindow` @14 绑定窗口；按需刷新。
  - `OH_MD_KEY_VIDEO_DECODER_OUTPUT_ENABLE_VRR` @15 仅 Native 直出硬解；需 `OH_MD_KEY_FRAME_RATE`；≤30fps 建议 30Hz。
- **cadence**：24p@60Hz 3:2（33/50ms）；25p→50/100Hz；30p→60/120Hz；50p→50/100Hz；60p→60/120Hz；避免 24p 落 50Hz。
- **暂停/静止**：期望帧率降到 1/30 或关闭 VSync 请求；OSD 动画期间允许升 60/120，但不得改变视频 PTS/触发重排。
- **VRR 预算**：切换 ≤0.5 次/s；无可见闪烁；省电 10–30%（目标，功率计）；24p cadence ±1 VSync；jitter p99 <2ms；late <0.5%。
- **测量**：240fps 相机拍 10s；数 3:2 周期；`display.refreshRate` 日志；VRR 用 trace/显示日志；HDR 单独测。

---

## 9. 4K60 / HDR / 功耗 / 热

### 9.1 能力与路由

- HDR10/HLG/HDR Vivid/HDR10+/DV、DRM：**强制 A**；B/C 仅 SDR/非 DRM。K-17/K-22/K-23/K-24/K-34。
- 4K60：优先硬解；A 自动选择；B/C 用 OHCodec 硬解；软解 4K60 不承诺，软解不足停止并提示（K-21）。
- 4K60 需要 6–8 个 Surface buffer（指显示缓冲数量，不是应用输出队列；后者 ≤3 帧）；P010 10bit 单帧 ≈12.4MB（03）；内存预算见 §5.2。
- HDR 显示：`display.hdrFormats` @11；`getBrightnessInfo` @22 记录 `sdrNits`/headroom；`preferredHdr` @12 只作策略，不保证。
- HDR 元数据/CSC：应用不能直接给 AVPlayer 设 HDR 元数据；Native 仅 SDR；`OH_MD_KEY_VIDEO_DECODER_OUTPUT_COLOR_SPACE` @12 仅 BT709_LIMIT，不能当 HDR 输出。

### 9.2 预算

| 项 | 目标 | 护栏 | 失败 | 说明 |
|---|---:|---:|---:|---|
| 4K60 SDR 首帧本地 | 500ms | 800ms | 1.5s | 硬解 |
| 4K60 SDR 首帧 HTTP | 1.5s | 2.5s | 4.0s | 硬解 |
| 4K60 seek 本地 | 200/400ms | 400/700ms | 800ms/1.2s | 关键帧/精确 |
| 4K60 掉帧 | <0.5%/10min | <1% | >2% | 相机/指标 |
| 4K60 PSS | ≤400MB | 500MB | 600MB | hidebug |
| 4K60 GPU 内存 | ≤256MB | 320MB | 384MB | getGraphicsMemory |
| 4K60 SDR 功耗 | ≤4.5W | 5.5W | 7.0W | 功率计 |
| 4K60 HDR 功耗 | ≤5.5W | 6.5W | 8.0W | 相对 SDR +10–20% |
| HDR 掉帧 | <1% | <2% | >3% | 相机/指标 |
| HDR/SDR 切换 | <300ms | 500ms | 1.0s | 打点 |
| 机身温度 10min | ≤45°C | 48°C | 52°C | 电池温度/热像 |
| 热节流后掉帧 | <1% | <2% | >5% | 记录并降级 |

### 9.3 热与降级

- 热等级：COOL/NORMAL 正常；WARM 开始减少重特效；HOT 关闭 blur/材质/光效、降低缩略图并发；OVERHEATED 停止后台缩略图/扫描，提示“设备过热，已降低特效”；WARNING/EMERGENCY 只保留播放核心，建议暂停/降低分辨率。
- 不得用降分辨率掩盖热节流而不提示；不得静默改用户片源。
- 热测试：10min 4K60/HDR，记录功率、温度、掉帧、热等级；若 5min 后掉帧上升 >1%，判“热节流影响”，需优化或降级。

---

## 10. 字幕 / 缩略图 / 媒体库并发

### 10.1 并发上限

| 资源 | HIGH | MEDIUM | LOW | 说明 |
|---|---:|---:|---:|---|
| 视频硬解实例（播放） | 1 | 1 | 1 | 预览/缩略图不得抢占 |
| 视频硬解实例（预览/缩略图） | ≤2 | ≤1 | 0（播放时） | K-12 `GetMaxSupportedInstances` 为 0/1 时禁用 |
| 缩略图任务 | 4 | 2 | 1 | L-06 |
| 字幕解析/渲染 | 2 轨 | 2 轨 | 1 轨 | S-10；同轨不并发 |
| 媒体库扫描/导入 | 1 | 1 | 1 | 后台串行 |
| 网络预取 | 3 | 2 | 1 | 不抢播放带宽 |
| 代理连接 | 4 | 4 | 2 | C-12 |
| 字幕搜索/AI | 1 | 1 | 0/1 | 不阻塞播放 |

### 10.2 字幕

- 解析放 TaskPool；单轨一个 parser；双字幕最多 2 轨；cue 索引按时间二分；渲染层独立，不触发视频重排。
- 预算：SRT/VTT ≤2ms；ASS basic ≤4ms；libass ≤8ms；双字幕 ≤6/12ms；PGS ≤5+2ms；10k SRT ≤80ms；编码探测 64KB ≤5ms；自动匹配 5000 ≤300ms；内存 24/36MB。
- 不阻塞：字幕操作不得导致音频断音/视频停顿 >1 帧；切换 ≤100ms；延迟生效 <50ms。
- 降级：低端关阴影/描边/背景；双→单；libass→basic；位图缓存 ≤16MB；不得丢字幕内容。

### 10.3 缩略图/海报墙

- `AVImageGenerator` 单任务；并发按档；每任务可取消；滚动时取消离屏任务；LRU 缓存；失败占位。
- 预算：单张 1080p ≤120ms；首屏 20 张 ≤500ms；滚动 60fps 掉帧 <1%；缓存 ≤64MB；命中率 ≥95%；4K 缩略图内存 ≤96MB。
- 播放时：LOW 档暂停缩略图生成；MEDIUM 限 1；HIGH 限 2 且不抢播放解码实例。
- 海报墙 1 万条：虚拟列表/分页；列数按断点；不一次性加载全部封面；内存 ≤48MB。

### 10.4 媒体库

- 1 万条：冷启动首屏 ≤1.5s；搜索 p95 ≤250ms；扫描 ≤90s；导入 1000 CPU ≤30%；RDB 写 ≤2ms；分页 ≤50ms；内存 ≤180MB。
- 主线程禁止 DB/文件扫描；批量事务；索引；隐私过滤 <5ms/1k；不得在滚动每项查 Asset。
- 播放中：扫描/导入降为后台低优先级；LOW 档暂停；不得触发解码/IO 抢占导致掉帧。

---

## 11. 后处理成本（K-35 / V-12）

| 项 | 预算 | 说明 |
|---|---|---|
| GLES 后处理开关 | 默认关闭 | 仅 SDR/非 DRM/非 HDR；HDR/DRM 强制 A |
| 1080p GPU | ≤2ms/帧 | 一次额外合成 |
| 4K GPU | ≤6ms/帧 | 4K60 时 ≤6ms 才可能 16.7ms 预算 |
| 延迟 | +1 帧 | 不得改变音频时钟 |
| 内存 | 1080p ≤32MB；4K ≤128MB | 纹理/中间缓冲 |
| 掉帧 | 开启后增量 <0.2pp | 超过则自动关闭 |
| 功耗 | 增量 ≤5%（目标） | 功率计 |
| 算法 | 锐化/色彩/360；不做超分/madVR | OUT-04/OUT-05 |

- 播放态禁用 blur/材质/光效重特效；OSD 可用 scrim/半透明，不用实时 blur 覆盖视频。
- 后处理开启必须用户可见开关；失败/超预算回退原生 Surface，不得黑屏。
- 测量：GPU Profiler + 关闭/开启 A/B + 240fps 相机；记录 GPU 时间、掉帧、功耗、温度。

---

## 12. 动效/视觉性能契约（对接 90/91，V-01..V-13）

> **90/91 已产出（90 v1.1、91 v0.2，条件通过），是动效/视觉 token 的唯一事实源。** 本节不再维护第二套 token 表；只保留性能约束与验收方法。任何数值冲突以 90 §2.2/91 §2.6 为准，并在 `REVIEWS.md` 记录。

### 12.1 Motion token（引用 90，不重复）

- 唯一来源：`90-motion-design-system.md` §2.2.1/§2.2.2。关键值：`motion.fast 120ms`、`motion.normal 200ms`、`motion.exit 150ms`、`motion.panel 300ms + motion.standard`、`motion.page 300ms`、`motion.pageExit 250ms`、`motion.hero 320ms`（spring 目标，实际 settle 为准）、`motion.heroExit 280ms`、`motion.stagger 20ms/行 ×6`、OSD 淡出 150ms、HUD 淡出 80ms、`motion.spring = springMotion(0.35,0.86,0)`。
- **spring 与 duration 的关系**：spring 曲线忽略 `AnimateParam.duration`；`motion.hero/heroExit` 不写固定 `duration`，320/280ms 只是验收/监控目标，完成以 `onFinish`/`geometryTransition` 回调为准。
- 本节只保留硬约束：OSD/HUD ≤4ms/帧；同屏并行动画 ≤2 层；同屏 blur/材质 ≤1 层；播放态重特效 0；减少动效无 spring/blur；掉帧 >1% 关闭 blur/spring。
- `motion.expressive`/粒子等不得在 90/91 之外新增；粒子默认禁用，只有 90/91 明确允许的浏览态 HIGH 才可评估，且必须先修订 90/91。

### 12.2 层级（z-order）与合成

| 层 | 内容 | 是否允许 blur/材质 | 说明 |
|---:|---|---|---|
| 0 | 视频 Surface | 否 | 不覆盖 blur；不 readPixels |
| 1 | 字幕层 | 否 | 独立文本层；HitTestMode.None |
| 2 | Scrim | 否 | 纯色半透明；播放态优先 |
| 3 | OSD 控件 | 可选（静态时） | 播放态禁用实时 blur |
| 4 | HUD/Toast | 可选轻材质 | ≤1 层；≤3ms GPU |
| 5 | 面板/对话框 | 可选材质 | API23/26 门控；≤2 层 |
| 6 | 系统覆盖（通知/PiP 边框） | 否 | 不归应用控制 |

- 同时动画层 ≤2；同时 blur/材质层 ≤1；粒子默认禁用（不在 90/91 白名单内）；禁止每帧创建 shader/纹理。
- 播放态（PREPARING/PLAYING/BUFFERING/SEEKING）禁用 blur/材质/光效/粒子；只保留 scrim 与 120–200ms 淡入淡出。
- **暂停且画面可见 = 91 的 `REDUCED`：不允许 blur/材质/光效/动态阴影**；只允许 scrim、纯色/半透明、1px 边框、静态阴影 ≤elev.1。若产品未来要求暂停态材质，必须先修订 90/91 的 P0 规则并补 30min 功耗/掉帧真机证据。

### 12.3 Blur/材质/光效预算

| 效果 | 参数 | GPU 预算（1080p） | 限制 |
|---|---|---:|---|
| `blur.light` | 半径 8vp | ≤1ms/层 | 仅非播放静态页；播放/暂停可见画面关 |
| `blur.medium` | 半径 16vp | ≤2ms/层 | ≤1 层；MEDIUM 减半 |
| `blur.heavy` | 半径 24vp | ≤3ms/层 | 仅 HIGH；面板/对话框；不得与材质同屏 |
| `material.hds` | hdsMaterial @23 | ≤3ms/层 | API23+；设备门控；与 blur 二选一 |
| `material.ui` | uiMaterial @26 | ≤3ms/层 | API26+；不可用回退 scrim；与 blur 二选一 |
| `light.point` | 点光源 1 个 | ≤1.5ms | 仅 HIGH；播放态关；与流光二选一 |
| `light.flow` | 流光 1 层 | ≤2ms | 仅 HIGH；静态页；与点光源二选一 |
| `particle` | 默认 0 | 0 | 不在 90/91 白名单；需先修订上游文档 |
| 总视觉特效 | — | ≤4ms/帧 | **所有效果合计**；按 91 §7.1 互斥矩阵；超预算按 flow→point→material→blur→shadow 降级 |

- API20：无 hdsMaterial/uiMaterial；用半透明 scrim/纯色；禁止静态 import 高版本。
- API23：hdsMaterial 可用但逐设备；`canIUse`/运行时探测；不可用回退标准 ArkUI。
- API26：uiMaterial/ImmersiveMaterial 可用；仍受 V-13 播放态禁用与 GPU 预算。
- HDS 组件：HdsNavigation @18、HdsTabs @20、HdsVisualComponent 逐符号；不作为唯一路径。

### 12.4 触觉/音效

- 触觉 token：`haptic.clock.timer`（定时）、`haptic.effect.soft/hard`（轻/重）、`haptic.notice.fail`（失败）；≤10 次/min；单次 ≤50ms；不随动画每帧触发。
- 音效：≤100ms；尊重静音/音量；不抢音频焦点；不打断播放；失败音不替代视觉错误提示。
- 触觉/音效不得增加帧开销；在 LOW 档保留（成本低），但可用户关闭（G-19）。

### 12.5 设备降级

| 档 | 动效 | Blur/材质/光效 | 列表/转场 |
|---|---|---|---|
| HIGH | 完整 token；spring/共享元素 | 完整，≤4ms/帧 | 60/120Hz，hero 320/280ms 目标 |
| MEDIUM | spring→曲线；hero 300ms | blur 半径减半；无流光/点光源 | 60fps，hero 250ms |
| LOW | 120ms 淡入/0ms；无 spring | 无 blur/材质/光效；scrim | 60fps cap；无共享元素 |
| 减少动效 | 100ms 淡入或 0ms | 无 | 直接切换 |

- 掉帧 >1% 或 thermal ≥HOT → 立即关闭 blur/粒子/spring；不再等 3 个窗口。
- 用户设置“减少动效”优先于档位；不得被自动升档覆盖。

### 12.6 验收方法

- **E（模拟器）**：token 常量、时长/曲线、状态切换、减少动效、层级顺序、播放态禁用；录屏逐帧计数 ±1 帧；截图 diff 非内容区 ≤1%。
- **D（真机）**：120Hz 帧耗时、blur/材质 GPU、触觉/音效、HDS/uiMaterial 设备可用性；DevEco Profiler GPU + 240fps 相机；记录设备/API/构建。
- **通过**：UI 帧 ≤16.7ms@60/8.3ms@120；OSD ≤4ms/帧；面板 300/200ms；hero 320/280ms（spring settle，350ms 为 guardrail）；列表 60fps 掉帧 <1%；所有视觉特效合计 ≤4ms；无可见闪烁/黑帧 >1；触觉 ≤10/min。
- **失败**：掉帧 >5%、面板 >600ms、共享元素黑帧 >2、blur 总 >8ms、材质不可用未回退、播放态仍开重特效。

---

## 13. T-14 稳定性 soak / 1000 seek / 100 切轨

> T-14 主责在 94-test-matrix.md；本节给性能侧执行细则与阈值，证据写 T-06。

### 13.1 8h soak

- 片源：SRC-01 本地 1080p30 H.264 循环；每 30min 插入一次网络切换/前后台/息屏/旋转/通知（可选 PiP）。
- 采样：每 60s 记录 PSS、native heap、fd 数、线程数、CPU、thermal、batteryTemperature、drift、stall；每 10min 记录一次帧率/掉帧。
- 通过：0 崩溃/冻屏/ANR；PSS 增长 ≤10% 且 ≤50MB；fd/线程不单调增长；A/V drift ≤80ms；温度 ≤45°C；无音频断音 >300ms；无 Surface 泄漏。
- 失败处置：崩溃/冻屏 P0；PSS >20% 或 >100MB P0；fd/线程持续增长 P0；seek/切轨失败 P1；热节流只记录，不判失败但必须解释。
- 工具：DevEco Testing 稳定性 8h（官方建议）；`hidebug.getPss` @8；`faultLogger` @9；`hidumper`；trace 低频；测试构建。

### 13.2 1000 seek

- 分 10 组 ×100；混合前向/后向、播放中/暂停中、关键帧/精确、0/duration/越界、连续拖动；每组间休息 30s 避免热节流。
- 通过：成功率 ≥99.5%；本地混合模式 P95 ≤500ms（关键帧子集按 PB-SEEK-01 目标 120ms/护栏 200ms；精确子集按 PB-SEEK-02 目标 250ms/护栏 350ms）；网络 P95 ≤1.5s；最终位置误差 ≤1 帧；无卡死/ANR；最终 drift ≤80ms；PSS 不增长 >5%。
- 记录：每次 seek 的目标/实际/模式/耗时/结果；失败截图 + trace；分组统计。
- 注意：01/03 的本地 seek 目标已改为引用 `PB-SEEK-01/02`；13 T-14 旧文写 P95 ≤1.5s，本文件裁决为“本地 P95 ≤500ms（目标 350ms），网络 ≤1.5s”，**13 已于 2026-11-10 回填**。

### 13.3 100 切轨

- 交替音轨/字幕轨/视频轨（按片源能力）；含播放中/暂停中、双字幕主副切换、HLS 码率切换。
- 通过：成功率 ≥99%；音轨 P95 ≤300ms、字幕 ≤100ms、视频码率 ≤1.5s；音频断音 ≤300ms；字幕重同步 ≤1 帧；无爆音/重复音频；最终 drift ≤80ms。
- 失败：切轨失败 >1% P1；黑屏 >2 帧 P1；音频断 >1s P0；状态机卡死 P0。

### 13.4 附加稳定性

| 项 | 次数 | 通过 |
|---|---:|---|
| PiP 进出 | 100 | 无 Surface 泄漏；PSS 增长 ≤10MB；无崩溃 |
| 手势/seek | 1000 | 无泄漏/ANR；帧率 ≥50fps |
| 缩略图滚动 | 1000 项 | 无 OOM；命中率 ≥95%；失败占位 |
| 引擎回退 | 100 | 首帧 ≤1.5s 本地；进度保留；无重复起播 |
| 网络切换 | 20 | 5s 内恢复或明确错误；无双声 |

---

## 14. E/D/C 证据与 claims

### 14.1 证据模板

| 字段 | 要求 |
|---|---|
| 功能 ID | T-11/T-12/T-13/被引用 ID |
| 指标/预算 ID | PB-* |
| 目标/护栏/失败 | 引用 92 表 |
| 结果 | p50/p95/p99/max/n |
| 设备 | DEV-02..07；型号/API/ABI/RAM/屏幕/刷新/HDR |
| 构建 | git sha、HAP 版本、buildType、是否性能包 |
| 片源 | SRC-*、sha256、ffprobe 输出 |
| 环境 | 亮度/音量/网络/电量/温度/thermal |
| 工具 | DevEco/hdc/SmartPerf/hitrace/camera/power meter 版本 |
| 原始数据 | trace、视频、Profiler session、功率 csv 路径 |
| 判定 | PASS(target)/PASS(guardrail)/FAIL/BLOCKED/NOT_ACCEPTED |
| 备注 | 热节流、异常、方法差异 |

### 14.2 E/D/C 规则

- **E**：模拟器可完成埋点/状态机/相对回归/UI 动效 token；不得写“首帧达标/硬解达标/功耗达标/4K 达标”。模拟器只做 1080p30 H.264 软解功能验证。
- **D**：真机 + 固定环境 + ≥5 次 + 原始数据；无真机 = `NOT_ACCEPTED`，不得用 E 替代。硬解/4K60/HDR/功耗/投屏（M2）/后台/PiP/SMB（M2）吞吐/多窗口/折叠全部 D。
- **C**：能力探测结果 + 设备型号 + 版本；不能写“保证支持”；不支持时必须有降级/提示。
- **C+D**：能力依赖且需真机体验（HDR Vivid、DV、AudioVivid、SMB Kerberos）——先 C 探测，再 D 体验；缺一不可。

### 14.3 Claims 口径

| 允许 | 禁止 |
|---|---|
| “目标 1080p30 本地首帧 ≤500ms（真机未验收）” | “秒开/首帧 300ms 已达标” |
| “4K60 目标掉帧 <0.5%，D 未验收” | “4K60 流畅播放” |
| “HDR Vivid 依赖设备，强制 AVPlayer” | “全设备 HDR Vivid” |
| “B/C 在 A 不支持容器上可用，性能目标 ≤1.2× A” | “Native 引擎更快/性能更强” |
| “模拟器 1080p30 H.264 软解功能验证通过” | “硬解/4K/HDR 通过” |
| “设备分档自动降级，可手动恢复” | “低端机也能 4K60” |
| “8h soak 目标 0 崩溃（未验收）” | “已通过 8h 稳定性” |

---

## 15. 风险、Spike 与未解决项

### 15.1 P0 风险

| # | 风险 | 影响 | 当前处置 |
|---:|---|---|---|
| P-01 | 无真机，所有 D/C 性能项无法验收 | T-11/T-12/T-13、K-11、K-21、K-22、K-30..K-35、C-*、N-09 | 全部标未验收；M1-C 只做 E；M1.5 补证据 |
| P-02 | 跨文档预算数值冲突（首帧/seek/PSS/CPU） | 01/03/06/07/09/10/13 判定不一致 | 92 三级表裁决；各域统一引用 §3.3/§5/§6，不另立数值（G-T6 跟踪） |
| P-03 | AVPlayer 指标不透明（无丢帧数、startRenderFrame 非上屏、@23 门槛） | A/B 对比与 T-13 首帧 | 相机 + Profiler 交叉；API20 回退 |
| P-04 | `hidebug.getCpuUsage` 0–1 语义易误报 | T-11/T-13 结论 | 报告双列（进程/整机）；脚本断言 0–1 |
| P-05 | 热节流污染 10min/8h 结果 | T-13/T-14 | 记录 thermal/温度；≥HOT 标“受热影响”；分组休息 |
| P-06 | SmartPerf/hidumper/hitrace 命令/服务名随版本变化 | 证据不可复现 | 每次先 `-l`/`--help`；记录实际命令；不可用标 BLOCKED |
| P-07 | 4K60/HDR 功耗/热无真机数据 | K-21/K-22/K-34 | 目标值；不承诺；M1.5 标定 |
| P-08 | 90/91 已产出，动效/视觉契约仍需随 token 变更复审 | V-01..V-13、T-11 | §12 引用 90 §2.2/91 §2.6；不另立 token；变更时复审 |
| P-09 | 缩略图/字幕/媒体库并发与播放解码抢实例 | L-06、S-10、K-12 | 并发上限 + 播放时降级；真机调参 |
| P-10 | SMB（M2）/投屏（M2）代理吞吐无真机 | N-09、C-05、C-12 | 目标值；M2 真机验收（M1.5 不含 SMB/投屏） |

### 15.2 P1 风险

- PerfTest @20 仅测试构建、不可并发、启动指标非端到端。
- hiTraceMeter 旧 `startTrace/finishTrace/traceByValue` 将废弃；新代码用 @19 API。
- GPU 逐帧时间无公开 API，只能 Profiler/相机；不同 GPU 驱动差异。
- `getPss` 跨进程读 `/proc` 慢；高频采样自身影响性能。
- `display.supportedRefreshRates` @20 默认空数组；不能据此判断 60Hz。
- `getAppMemoryLimit` 是进程上限，不是总 RAM；Tier 需 native/sysconf 或保守估计。
- HDR 高速相机拍摄偏色，只能用于帧数/卡顿，不用于画质。
- 120Hz 掉帧阈值需按 8.3ms 帧预算重算；不能沿用 60Hz 的 1%。
- `OH_NativeImage_CreateWithSingleBufferMode` @22 buffer 生命周期待 Spike。
- `OH_NativeWindow_SetBufferHold` @12 有 +1 VSync 延迟，不能当零成本。
- 字幕 libass/PGS/VobSub 真机性能未知（S-12/S-14）。
- 投屏代理 ArkTS TCP 吞吐可能不足，需 native（C-12/X-08）。

### 15.3 未解决项（必须在实现前关闭）

1. 首帧/seek/PSS/CPU 的跨文档数值统一（01/03/06/07/09/10/13）——本文件已给裁决，域文档需回填。
2. `getPlaybackStatisticMetrics` @23 在 API20 设备的替代指标；`LIP_ASYNC_*` @26 不可用时的相机流程。
3. AVPlayer 丢帧/卡顿的真实计数方式；`startRenderFrame` 与扫描上屏的差值标定。
4. 4K60/HDR 真机功耗/热/掉帧；HDR Vivid 显示链路。
5. 24p 在 60/120Hz 设备的实际 cadence 与 VRR 行为。
6. SMB/WebDAV/投屏代理（均为 M2）真机吞吐、seek、2h soak。
7. `hdsMaterial` @23/`uiMaterial` @26 的逐设备可用性与 GPU 成本。
8. libass/fontconfig/PGS/VobSub 在 OHOS 的构建、字体访问、许可证与性能。
9. 低端设备分档阈值（RAM/CPU/解码）无真机校准；`deviceInfo` 无总 RAM/频率。
10. 8h soak 的 DevEco Testing 版本/设备要求；API26 内存泄漏检测要求待验证。
11. 120Hz 掉帧阈值、VRR 省电比例、热节流阈值需真机标定。
12. AV1/VP9/VVC 4K 硬解/软解性能与功耗。

---

## 16. 自检与独立 Review

### 16.1 模板完备性自检

| 检查 | 结果 | 说明 |
|---|---|---|
| T-11/T-12/T-13 全字段 | 通过 | 优先级/里程碑、E/D/C、用户行为、实现、API、最佳实践、最新特性、动效/视觉/触觉、失败/降级、性能预算、测试验收、风险 |
| 13 域交叉引用 | 通过 | 01..13 均有 §6 预算表；引用具体 ID |
| 每结论落 ID | 通过 | §3.3/§6 每行带 ID；§7..§12 段落带 ID |
| E/D/C 证据 | 通过 | §5/§14；D 未验收明确 |
| 动效/视觉 token | 通过（90/91 已产出并复审） | §12 引用 90 §2.2/91 §2.6，不另立 token；保留性能预算/降级/验收 |
| 工具/命令 | 通过（待真机验证） | §2；命令模板标“先验证” |
| 安全/合规 | 通过 | 不引入 GPL/nonfree；日志/凭据脱敏引用 X-06/X-11 |
| 不夸大 | 通过 | 全部目标/未验收；claims 禁止表 |

### 16.2 本轮自检发现与修复

| # | 发现 | 严重度 | 修复 |
|---:|---|---|---|
| SELF-01 | 01 首帧 500ms、03 300ms、13 800ms 三套数值 | P1 | 92 统一为“打开→首帧 300/500/800ms（本地 1080p30）”；01/03/13 需回填 |
| SELF-02 | 01 seek 200/350ms、03 200/600ms、13 P95 1.5s | P1 | 92 统一本地 120/200/350ms、精确 250/350/600ms、网络 400/800/1.5s；13 T-14 回填 |
| SELF-03 | 01 PSS 180/400MB、03 200/600MB、13 350/600MB | P1 | 92 用 target/guardrail/fail 三级：180/250/350、400/500/600 |
| SELF-04 | 02 软解 25% 与 13 软解 35% 单核/整机混用 | P1 | 92 区分“应用进程占单核”与“整机 CPU”；02/13 回填 |
| SELF-05 | `hidebug.getCpuUsage` 0–1 易被写成百分比 | P0 | §1.2 明确 0.5=50%；脚本断言 |
| SELF-06 | `startRenderFrame` 被当成上屏 | P0 | §0/§1.2 明确；相机交叉 |
| SELF-07 | 13 T-14 seek P95 1.5s 与 01 目标冲突 | P1 | §13.2 裁决本地 500ms/目标 350ms |
| SELF-08 | 90/91 产出前动效 token 无主文档 | P1 | **已关闭**：90/91 已产出；§12.1 改为引用 90，不再维护第二套 token；本轮修正 HUD 80ms、stagger 20ms、hero 320/280、pause 无材质 |
| SELF-09 | SmartPerf/hidumper 命令未真机验证 | P1 | §2.3 标“先验证”；证据记录实际命令 |
| SELF-10 | 120Hz 掉帧阈值沿用 60Hz 1% | P2 | §3.3 分 30/60/120 预算；120Hz 目标 0.5% |
| SELF-11 | 06/10 的“播放器页/Shell 首帧”与 92“确认打开→播放首帧”口径不同 | P2 | §5.1 明确阶段拆分；06/10 引用 PB-START/PB-OPEN，避免混用 |

### 16.3 独立 Review 复核点（README 第 5 节；已执行，修复后待复审）

1. **技术准确性**：逐 API 对照本机 SDK 26.0.0.105；重点 `hidebug.getCpuUsage` 语义、`getPlaybackStatisticMetrics` @23、`LIP_ASYNC_*` @26、`PerfTest` @20、`thermal` 等级、`display.supportedRefreshRates` @20、`OH_DisplaySoloist` @12、`OH_NativeVSync_SetExpectedFrameRateRange` @20。
2. **完备性**：用 00 inventory 对照 T-11..T-13 与 §6 的 ID 覆盖；确认每个 P0 性能相关 ID 有预算/证据等级。
3. **动效/视觉**：90/91 已产出，复审 token/曲线/层级/blur/材质/触觉/API 门控/降级/预算；与 06 §4.4 一致。
4. **安全/合规**：性能工具/日志/诊断不泄露凭据/路径；不引入 GPL/nonfree；FFmpeg 构建引用 K-37/X-11。
5. **产品**：不夸大；D/C 未验收；claims 与 T-07 一致；预算可执行。
6. **红队**：随机抽 30 个 ID（建议 K-06/K-09/K-21/K-30/K-33/S-10/L-06/L-15/N-09/C-05/C-12/V-12/T-14），要求给出 API/预算/测量/证据；无法回答即打回。

### 16.4 Review 门禁

- P0 阻断：无真机却宣称达标、预算数值冲突未裁决、API @since 错误、把模拟器当 D、把 `startRenderFrame` 当上屏、CPU 0–1 误读、HDR/DRM 路由错误。
- P1 必须修：跨文档数值未回填、动效 token 缺失、工具命令不可复现、120Hz 阈值未分档、并发上限缺失。
- P2 优化：文案、表格、样本数、报告模板。

### 16.5 红队抽查（本域 10 项）

| 抽查 ID | API/证据 | 预算 | 测量 | 结论 |
|---|---|---|---|---|
| K-06 seek | `seek` @9、`SEEK_CLOSEST` @12、`SEEK_CONTINUOUS` @18 | PB-SEEK-01/02 | `seekDone` + 240fps 相机 | 可回答；D 未验收 |
| K-09 缓冲 | `bufferingUpdate` @9、`PlaybackStrategy` @12/18 | PB-MEM-03 | Profiler/自建队列计数 | 可回答；真机调参 |
| K-21 4K60 | `OH_AVCodec_GetCapability` @10、`IsHardware` @10 | PB-DEC-03/PB-FRAME-03 | Profiler/相机 | 可回答；C/D 未验收 |
| K-30 零拷贝 | `OH_NativeWindow_CreateNativeWindowFromSurfaceId` @12 | PB-FRAME-03/PB-MEM-04 | 代码审查/Profiler | 可回答；D 未验收 |
| K-33 A/V drift | `GetAudioTimestampInfo` @15、`LIP_ASYNC_*` @26 | PB-AV-01/02 | AudioClock + 相机唇音 | 可回答；D 未验收 |
| S-10 双字幕 | 字幕渲染层/缓存 | PB-SUB-04/08 | Profiler | 可回答；E/D |
| L-06 缩略图 | `AVImageGenerator` | PB-THUMB-01..03 | 打点/Profiler | 可回答；D 未验收 |
| N-09 SMB | 当前 libsmb2 pin、签名与 seal。CVE 覆盖待验，SMB 禁用直到 G-E2。[K-38 构建配置](12-build-native.md#k-38-libsmb2--libcurl-构建与-pin) | PB-NET-05 | iperf/真机 | 可回答；D 未验收 |
| C-05 投屏 | `mediaUri` + LAN 代理 | PB-CAST-01/03 | 录屏/iperf | 可回答；D 未验收 |
| V-12 blur | 层级/材质/GPU 预算 | PB-MOTION-02 | GPU Profiler | 可回答；C/D 未验收 |

> 抽查结论：10/10 能给出 API、预算、测量与证据等级；其中 8 项主验收为 D/C，2 项有 E 子集（K-09/S-10）但 D 仍未验收；M1.5 前不能标通过。

---

## 17. 参考与证据

### 17.1 本机 SDK（A 级，已逐项核对）

- `E:\Program Files\Huawei\DevEco Studio\sdk\default\openharmony\ets\api\@ohos.hiTraceMeter.d.ts`：@8；`HiTraceOutputLevel` @19；`startSyncTrace/finishSyncTrace` @19；`startAsyncTrace/finishAsyncTrace` @19；`isTraceEnabled` @19；`registerTraceListener` @22；旧 `startTrace/finishTrace/traceByValue` 将废弃。
- `@ohos.hidebug.d.ts`：`getPss` @8（KB，`smaps_rollup`）；`getCpuUsage` @9（0–1）；`getSystemCpuUsage` @12（0–1）；`getAppThreadCpuUsage` @12；`getAppMemoryLimit` @12（rssLimit/vssLimit/vmHeapLimit/vmTotalHeapSize）；`getGraphicsMemory` @14（KB）；`getGraphicsMemorySummary` @21（KB）。
- `@ohos.test.PerfTest.d.ts`：@20；`DURATION/CPU_LOAD/CPU_USAGE/MEMORY_RSS/MEMORY_PSS/APP_START_RESPONSE_TIME/APP_START_COMPLETE_TIME/PAGE_SWITCH_COMPLETE_TIME/LIST_SWIPE_FPS`；@test；不可并发；启动指标非端到端。
- `@ohos.multimedia.media.d.ts`：`getPlaybackStatisticMetrics` @23；`PlaybackMetricsKey` @23；`LIP_ASYNC_COUNT/TOTAL_LIP_ASYNC_TIME` @26；`getCurrentPresentationTimestamp` @23（µs）；`getPlaybackPosition` @18（ms）。
- `@ohos.thermal.d.ts`：`ThermalLevel` COOL..ESCAPE @8/@11；`getLevel` @9；`registerThermalLevelCallback` @9。
- `@ohos.batteryInfo.d.ts`：`batterySOC`/`voltage`（µV）/`batteryTemperature`（0.1°C）@6；`nowCurrent`（mA）@12。
- `@ohos.display.d.ts`：`getDefaultDisplaySync` @9；`refreshRate` @7；`hdrFormats` @11；`supportedRefreshRates` @20（默认空）；`getBrightnessInfo` @22（sdrNits）。
- `@ohos.deviceInfo.d.ts`：`deviceType`/`marketName`/`productModel`/`hardwareModel`/`abiList`/`sdkApiVersion` @6；无总 RAM/CPU 频率。
- `native/sysroot/usr/include/hitrace/trace.h`：`OH_HiTrace_StartTrace`/`FinishTrace`/`CountTrace` @10；`OH_HiTrace_StartTraceEx`/`FinishTraceEx`/`StartAsyncTraceEx` @19。
- `native/sysroot/usr/include/native_display_soloist/native_display_soloist.h`：`OH_DisplaySoloist_Create/Start/Stop/Destroy/SetExpectedFrameRateRange` @12。
- `native/sysroot/usr/include/native_vsync/native_vsync.h`：`OH_NativeVSync_Create` @9；`RequestFrame` @9；`GetPeriod` @10；`DVSyncSwitch` @14；`SetExpectedFrameRateRange` @20。
- `native/sysroot/usr/include/native_window/external_window.h`：`OH_NativeWindow_CreateNativeWindowFromSurfaceId` @12；`SetScalingModeV2` @12；`SetBufferHold` @12；`SetColorSpace` @12；`SetMetadataValue` @12。
- `native/sysroot/usr/include/native_image/native_image.h`：`OH_NativeImage_Create` @9；`SetDropBufferMode` @17；`CreateWithSingleBufferMode` @22；`GetColorSpace` @22。
- `native/sysroot/usr/include/native_avcodec/*`：`OH_VideoDecoder_SetSurface` @9；`RenderOutputBufferAtTime` @12；`OH_MD_KEY_VIDEO_DECODER_OUTPUT_ENABLE_VRR` @15；`OH_MD_KEY_FRAME_RATE` @9。
- `native/sysroot/usr/include/ohaudio/native_audiorenderer.h`：`GetAudioTimestampInfo` @15；`GetLatency` @23；`GetTimestamp` @10（不建议）。

### 17.2 官方文档（B 级）

- OpenHarmony/HarmonyOS Media Kit：AVPlayer 状态机、`PlaybackMetrics`、AV Synchronization 示例（40ms 阈值参考）。
- HarmonyOS 性能分析：DevEco Profiler、SmartPerf、hitrace、hidumper、DevEco Testing 稳定性 8h。
- HarmonyOS 音频：OHAudio 时间戳/延迟/FAST/NORMAL。
- HarmonyOS 图形：DisplaySoloist、NativeVSync、VRR、NativeWindow/NativeImage。
- HarmonyOS 功耗/热：thermal、batteryInfo、省电模式。
- 官方 AVPlayer 格式表：MP4/MPEG-TS/MKV、HLS/HTTP-FLV；DASH 边界见 08。

### 17.3 域文档交叉引用

| 文档 | 本文件引用章节 | 关键 ID |
|---|---|---|
| 01-playback-engine.md | §6.1、§7、§8 | K-01..K-17 |
| 02-formats-codecs.md | §6.2、§9 | K-18..K-29 |
| 03-video-render-sync.md | §6.3、§8、§9 | K-30..K-35 |
| 04-audio.md | §6.4、§8.1 | A-01..A-14 |
| 05-subtitles.md | §6.5、§10.2 | S-01..S-17 |
| 06-player-ui-gestures.md | §6.6、§12 | P-01..P-18、G-01..G-20 |
| 07-media-library-files.md | §6.7、§10.3/10.4 | L-01..L-21 |
| 08-network-sources.md | §6.8 | N-01..N-18 |
| 09-cast-background-pip.md | §6.9 | C-01..C-16 |
| 10-app-shell-adaptive.md | §6.10、§5.1 | G-21..G-27、C-17..C-18 |
| 11-security-privacy.md | §6.11 | X-01..X-12 |
| 12-build-native.md | §6.11 | K-36..K-40 |
| 13-testing-accessibility-i18n.md | §6.12、§13、§14 | T-01..T-15 |
| 90-motion-design-system.md（已产出） | §12 | V-01..V-08 |
| 91-visual-effects.md（已产出） | §12 | V-09..V-13 |
| 94-test-matrix.md（已产出） | §13 | T-14/T-15 |

> 覆盖统计：本文件为 213/215 个功能 ID 给出性能预算/门禁/证据要求；X-13/X-14（威胁模型/红队，93-security-threat-model.md 主责）不在本文覆盖范围，仅在覆盖说明中提及。T-11/T-12/T-13 为主责，其余 ID 以交叉引用方式出现，不改变其主责文档。

### 17.4 社区/第三方（C 级，仅线索）

- 播放器工程经验：首帧/seek/内存阈值参考 OPlayer/MX/VLC/nPlayer/Infuse/Kodi/PotPlayer，但不得作为 HarmonyOS 硬指标。
- 高速相机/功率计方法：240fps 帧计数、USB 功率计 1kHz；误差/环境控制为本项目方法，不是官方标准。
- SmartPerf 社区命令/脚本：仅线索；以设备实际 `-h` 输出为准。

---

## 18. 变更记录

| 日期 | 版本 | 变更 | 作者 |
|---|---|---|---|
| 2026-11-10 | v1.0 | 首版：T-11/T-12/T-13；三级预算；跨 13 域 ID 矩阵；A/B/C 基准；零拷贝/线程/队列/背压；AudioClock/VSync/VRR；4K60/HDR；字幕/缩略图/媒体库并发；后处理；90/91 动效契约；T-14 soak；E/D/C 证据；P0/P1 风险与自检 | Phase R 性能工程与基准研究员 |
| 2026-11-10 | v1.1 | 独立审核回填：90/91 引用、D/C 证据口径、跨域数值冲突登记 | Phase R 性能工程与基准研究员 |
| 2026-11-10 | v1.2 | 按 REVIEWS_REDTEAM_v1 修复：§6.8 N-01..N-04/N-06/N-08 统一引用 §3.3 PB 目标；RTSP/RTMP/FTP/SFTP/NFS 标 M3；SMB/投屏 P-10 改 M2；清理 90/91/94 的陈旧产出状态与 P-08 表述；N-09 标 G-E2 | Phase R 性能工程与基准研究员 |

---

**下一步**：独立审核与红队复核已记录在 `docs/REVIEWS.md` / `docs/REVIEWS_REDTEAM_v1.md`，本轮修复后待复审；01/03/06/07/09/10/13 继续以 92 §3.3/§5/§6 为唯一数值源回填；90/91 已产出并复审 §12；M1.5 有真机后按 §5/§13 标定并回写本文件，所有 D/C 项从“未验收”改为证据链接。
