# W2-F7 播放性能埋点/诊断

> 任务: W2-F7 播放性能埋点/诊断；PlayerMetrics + AvPlayerEngine/PlayerController 纯增量埋点；不改 PlayerPage UI
> 状态: **ready_for_review（E 级，模拟器）**；本地 fd 源已取得 open/initialized/prepared/firstFrame/playing、用户 seek、1.5x speed、buffer/rebuffer、最终 summary；HTTP/HLS/error 未在本轮触发；D/C（真机硬解/HDR/4K/功耗/相机）未验收
> 日期: 2026-11-12
> 设备: phone `127.0.0.1:5555`（API **26**，x86_64 emulator，1280x2832；系统 `emulator 7.0.0.107`）
> 证据等级: **E（模拟器）**；不代表真机性能；不外推硬解/HDR/功耗结论

## 1. 结论

- 已实现 `core/metrics/PlayerMetrics.ets`：按源 generation 记录 open→initialized/prepared/firstFrame/playing 时间戳、seek 请求→seekDone、setSpeed→done、buffer/rebuffer 次数与时长、错误码/阶段、duration/videoSize/trackCount、engine/sourceKind；`snapshot()` 返回独立副本，`formatSummary()`/`formatSummaryLine()` 供后续 F2 debug overlay 使用。
- 已在 `engine/AvPlayerEngine.ets`、`engine/PlayerController.ets` 做**纯增量**埋点：不改状态机、命令顺序、事件语义；只记录 generation/engine/source 类型，不记录文件名、URL、query、headers。
- 结构化 hilog 前缀 `HYMETRIC`；`hilog -x -T HYMETRIC` 可过滤。本轮在 5555（API26）用媒体库本地 fd 源实测到完整起播链路、2 次用户进度条 seek、1 次 1.5x 倍速，以及 ended 自动 summary。
- 未伪造真机/硬解/HDR 指标；未改 PlayerPage/Index/媒体库/字幕/session/thirdparty/scripts/native。

## 2. 改动文件

新增:
- `entry/src/main/ets/core/metrics/PlayerMetrics.ets`
- `docs/evidence/F7-metrics.md`（本文件）

修改（均为纯增量）:
- `entry/src/main/ets/engine/AvPlayerEngine.ets`
  - 新增 `PlayerMetrics` 字段、`sourceGeneration`、`getMetricsSnapshot()`、`formatSummary()`、`recordCommand()`；
  - 在 open/openFd/openUrl/openHls、beginOpen、stateChange、prepared、startRenderFrame、seek/seekDone、setSpeed/playbackRateDone/speedDone、bufferingUpdate、error、tracks、completed、release 路径打点；
  - 源类型只记录 `rawfile/url/hls/fd`；generation 每次实际开始 open 时递增。
- `entry/src/main/ets/engine/PlayerController.ets`
  - 新增 `getMetricsSnapshot()`/`formatSummary()` 透传；
  - 对 open/play/pause/seek/setSpeed 增加命令计数（只记录数值参数，不记录 item id/source label）。

未改: `pages/PlayerPage.ets`、`pages/Index.ets`、`main_pages.json`、`resources/**`、`features/library/**`、`features/player/**`、`features/subtitles/**`、`core/session/**`、`thirdparty/**`、`scripts/native/**`。

源码 SHA-256（本轮构建所用当前源码）:
- `core/metrics/PlayerMetrics.ets` `5718c0ea0f9c2897a126efd21ffe4cd33e4986d0d4db5bedde8418b3d17313a0`
- `engine/AvPlayerEngine.ets` `df5dd23f898a0fc2de614c750103eac7ff74d534ca6b075e62aa4d32f2ea51ee`
- `engine/PlayerController.ets` `9f9df16e1393bf53340cd6c92f42157a224720348890017d0a27ac2078fc45be`

> 说明：上一轮 F7 构建（23:44）之后 `AvPlayerEngine.ets` 又合入了续播 fix，因此本轮从当前源码重新构建，旧 HAP 不再作为证据；上方哈希与本轮 unsigned HAP 对应。

## 3. 诊断 API 与指标字段

### 3.1 API

```ts
// AvPlayerEngine（PlayerController 同名透传）
getMetricsSnapshot(): PlayerMetricsSnapshot;
formatSummary(): string;              // 多行，适合 F2 debug overlay
recordCommand(kind: string, detail?: string): void; // 仅供 controller 命令计数
```

- `snapshot()` 在调用时创建新对象，读侧不共享可变状态；引擎/controller 侧单写者（ArkTS UI 线程），无锁、无跨线程共享。
- `formatSummary()` 示例（实际日志见 §5.3）：

```text
engine=A gen=1 src=fd state=ended
open: init=95ms prepared=806ms firstFrame=1124ms playing=1262ms
media: duration=72000ms video=320x180 tracks=2
seek: n=4 done=4 fail=0 last=559ms p50=257ms min/max=185ms/803ms
speed: n=1 done=1 fail=0 last=49ms p50=49ms
buffer: n=1 rebuffer=0 total=598ms rebufferTotal=0ms
errors: n=0 last=0/none/none
```

### 3.2 字段

| 字段 | 含义 |
|---|---|
| `engine` | 引擎类型；当前固定 `A` |
| `generation` | 源打开代数；每次实际开始 open 递增 |
| `sourceType` | `rawfile` / `url` / `hls` / `fd`；**不含文件名、URL、query、headers** |
| `state` | 当前应用播放状态 |
| `openedAtMs` / `initializedAtMs` / `preparedAtMs` / `firstFrameAtMs` / `playingAtMs` | 绝对墙钟时间戳（Date.now，ms） |
| `openToSourceMs` | open 请求→resolver 完成/开始赋值源 |
| `openToInitializedMs` | open 请求→AVPlayer initialized |
| `openToPreparedMs` | open 请求→prepared |
| `openToFirstFrameMs` | open 请求→`startRenderFrame`（仅表示首帧交给显示模块，不等于真实上屏） |
| `openToPlayingMs` | open 请求→playing |
| `durationMs` / `videoWidth` / `videoHeight` / `trackCount` | 媒体信息 |
| `stateChanges` | 当前 generation 的应用状态变更次数 |
| `seekRequests` / `seekDone` / `seekFailed` | seek 请求/完成/失败计数 |
| `seekLatencyLastMs` / `seekLatencyMinMs` / `seekLatencyMaxMs` / `seekLatencyAvgMs` / `seekLatencyP50Ms` | seek 请求→seekDone 时延；p50 基于最近 64 个样本 |
| `speedRequests` / `speedDone` / `speedFailed` | setSpeed 请求/完成/失败计数 |
| `speedLatencyLastMs` / `speedLatencyP50Ms` | setSpeed→playbackRateDone/speedDone 时延 |
| `bufferingCount` / `rebufferCount` | buffer 次数；首帧后发生的 buffer 计入 rebuffer |
| `bufferTotalMs` / `rebufferTotalMs` / `buffering` | 累计 buffer/rebuffer 时长；当前是否在 buffer |
| `errorCount` / `lastErrorCode` / `lastErrorStage` / `lastErrorCategory` / `lastErrorMessage` | 错误计数与最近一次错误；message 已脱敏并截断 |
| `commandOpen` / `commandPlay` / `commandPause` / `commandSeek` / `commandSpeed` | controller 命令计数 |

### 3.3 线程/开销

- 所有写操作发生在引擎事件回调与 controller 命令路径（同一 ArkTS UI 线程）；读侧 `snapshot()` 复制字段。没有共享可变对象跨线程，无锁。
- 只在生命周期/命令边界打点；`timeUpdate`、`bufferingUpdate` 的 PERCENT/CACHED_DURATION 等高频路径**不埋点、不分配**。
- seek/speed 时延使用固定 64 项环形数组；p50 只在 `snapshot()/formatSummary()` 时排序计算。
- 每个事件一次 `Date.now()` + 一次 hilog；设计目标 <0.2ms/事件（research 92 T-11 预算）。**本轮未用 Profiler 实测 CPU/PSS 开销**，不宣称实测数值。
- 错误 message 入库前经 `sanitizeMetricsText()`：URL、file URI、绝对路径、`rawfile:` 名称替换为 `<url>/<path>/rawfile:<redacted>`，并截断 160 字符；HYMETRIC error 日志不输出原始 message。

## 4. 构建 / 签名 / 安装（独立产物 `entry/build/f7/`）

```bash
cd E:/work/project/hy-player
source scripts/env.sh
hvigorw assembleHap --mode module -p product=default -p buildMode=debug --no-daemon
cp entry/build/default/outputs/default/entry-default-unsigned.hap \
   entry/build/f7/entry-default-unsigned-f7.hap
OHOS_SIGN_KEYSTORE_PWD=<SDK demo keystore password> \
  bash entry/build/f7/sign-f7.sh \
  --unsigned entry/build/f7/entry-default-unsigned-f7.hap \
  --out entry/build/f7/entry-default-signed-f7.hap \
  --device-id <5555 UDID>
hdc -t 127.0.0.1:5555 install -r entry/build/f7/entry-default-signed-f7.hap
```

- `BUILD SUCCESSFUL`（2026-11-12 01:09，增量 6s）；`CompileArkTS` 为 UP-TO-DATE，产物与当前源码哈希一致；无新增 ERROR。
- unsigned: `entry/build/f7/entry-default-unsigned-f7.hap`，5,692,316 B，SHA-256 `ddd95dc18f3b08b60949ee5c16a9e1fb72b8ad3ede015b7fcaed47fcd06e1cde`
- signed: `entry/build/f7/entry-default-signed-f7.hap`，5,738,594 B，SHA-256 `053a02a850cd37fc7c09fd071f9ab570b50289c3359ab59fa213bb9d03e3e7a3`
- `sign-f7.sh` 是 `scripts/sign-debug.sh` 的构建目录副本，仅把 `SIGN_DIR` 指向 `entry/build/f7/signing`；未改 `scripts/`。
- 安装到 **5555（API 26，x86_64）**：`install bundle successfully.`；未使用 10001（API24）、5557、5559。设备为共享模拟器，测试期间其他 benchmark 应用曾短暂抢占前台（见 §6）。

## 5. 实测样例（E 级，phone 5555 API26）

操作：媒体库 → 点开 `sample_long`（本地 fd 源，72s，320x180，2 轨，自动续播到 2.498s）→ 播放 → 进度条拖到 60.828s → 播完后重播 → 进度条拖到 70.660s → 倍速 sheet 选 1.5x。原始 hilog（`hilog -x -T HYMETRIC`）如下。

### 5.1 起播链路（open→initialized/prepared/firstFrame/playing/buffer/tracks）

```text
11-12 01:17:25.717  3673  3673 I A00000/HYMETRIC: HYMETRIC event=cmd name=open gen=0
11-12 01:17:25.724  3673  3673 I A00000/HYMETRIC: HYMETRIC event=open_request gen=1 engine=A src=fd
11-12 01:17:25.745  3673  3673 I A00000/HYMETRIC: HYMETRIC event=source_ready gen=1 open_to_source_ms=21
11-12 01:17:25.745  3673  3673 I A00000/HYMETRIC: HYMETRIC event=state from=idle to=preparing gen=1
11-12 01:17:25.819  3673  3673 I A00000/HYMETRIC: HYMETRIC event=initialized gen=1 open_to_initialized_ms=95
11-12 01:17:25.917  3673  3673 I A00000/HYMETRIC: HYMETRIC event=buffer_start gen=1 kind=initial count=1 rebuffer_count=0
11-12 01:17:26.514  3673  3673 I A00000/HYMETRIC: HYMETRIC event=buffer_end reason=avplayer duration_ms=598 total_buffer_ms=598 total_rebuffer_ms=0
11-12 01:17:26.514  3673  3673 I A00000/HYMETRIC: HYMETRIC event=buffer_end gen=1 total_buffer_ms=598 total_rebuffer_ms=0
11-12 01:17:26.530  3673  3673 I A00000/HYMETRIC: HYMETRIC event=seek_request gen=1 target_ms=2498 reason=resume-position
11-12 01:17:26.530  3673  3673 I A00000/HYMETRIC: HYMETRIC event=prepared gen=1 open_to_prepared_ms=806 duration_ms=72000 video=320x180
11-12 01:17:26.660  3673  3673 I A00000/HYMETRIC: HYMETRIC event=tracks gen=1 count=2
11-12 01:17:26.784  3673  3673 I A00000/HYMETRIC: HYMETRIC event=state from=preparing to=ready gen=1
11-12 01:17:26.787  3673  3673 I A00000/HYMETRIC: HYMETRIC event=seek_done gen=1 target_ms=2498 actual_ms=2498 latency_ms=257
11-12 01:17:26.848  3673  3673 I A00000/HYMETRIC: HYMETRIC event=first_frame gen=1 open_to_first_frame_ms=1124
11-12 01:17:26.986  3673  3673 I A00000/HYMETRIC: HYMETRIC event=playing gen=1 open_to_playing_ms=1262
11-12 01:17:26.986  3673  3673 I A00000/HYMETRIC: HYMETRIC event=state from=ready to=playing gen=1
```

### 5.2 用户 seek（进度条）与 1.5x 倍速

```text
11-12 01:18:28.349  3673  3673 I A00000/PlayerPage: ACTION seek 60828ms reason=slider
11-12 01:18:28.356  3673  3673 I A00000/HYMETRIC: HYMETRIC event=cmd name=seek target_ms=60828 gen=1
11-12 01:18:28.357  3673  3673 I A00000/HYMETRIC: HYMETRIC event=state from=playing to=seeking gen=1
11-12 01:18:28.361  3673  3673 I A00000/HYMETRIC: HYMETRIC event=seek_request gen=1 target_ms=60828 reason=user
11-12 01:18:29.158  3673  3673 I A00000/HYMETRIC: HYMETRIC event=state from=seeking to=playing gen=1
11-12 01:18:29.164  3673  3673 I A00000/HYMETRIC: HYMETRIC event=seek_done gen=1 target_ms=60828 actual_ms=60828 latency_ms=803
```

第二次用户 seek（重播后拖到 70.660s）：

```text
11-12 01:19:34.834  3673  3673 I A00000/PlayerPage: ACTION seek 70660ms reason=slider
11-12 01:19:34.852  3673  3673 I A00000/HYMETRIC: HYMETRIC event=cmd name=seek target_ms=70660 gen=1
11-12 01:19:34.855  3673  3673 I A00000/HYMETRIC: HYMETRIC event=state from=playing to=seeking gen=1
11-12 01:19:34.858  3673  3673 I A00000/HYMETRIC: HYMETRIC event=seek_request gen=1 target_ms=70660 reason=user
11-12 01:19:35.408  3673  3673 I A00000/HYMETRIC: HYMETRIC event=state from=seeking to=playing gen=1
11-12 01:19:35.417  3673  3673 I A00000/HYMETRIC: HYMETRIC event=seek_done gen=1 target_ms=70660 actual_ms=70660 latency_ms=559
```

倍速（播放结束态选择 1.5x；PlayerPage 的 speed sheet）：

```text
11-12 01:18:52.333  3673  3673 I A00000/PlayerPage: ACTION speed 1.5
11-12 01:18:52.334  3673  3673 I A00000/HYMETRIC: HYMETRIC event=cmd name=speed rate=1.5 gen=1
11-12 01:18:52.335  3673  3673 I A00000/HYMETRIC: HYMETRIC event=speed_request gen=1 rate=1.5
11-12 01:18:52.384  3673  3673 I A00000/HYMETRIC: HYMETRIC event=speed_done gen=1 rate=1.5 requested_rate=1.5 latency_ms=49
```

### 5.3 ended 自动 summary（包含 4 次 seek、1 次 speed）

```text
11-12 01:19:36.299  3673  3673 I A00000/HYMETRIC: HYMETRIC reason=ended event=summary engine=A gen=1 src=fd state=ended open_init=95ms open_prepared=806ms open_first_frame=1124ms open_playing=1262ms duration_ms=72000 video=320x180 tracks=2 seek=4/4/0 seek_p50=257ms seek_last=559ms seek_min_max=185ms/803ms speed=1/1/0 speed_p50=49ms buffer=1 rebuffer=0 buffer_ms=598 rebuffer_ms=0 errors=0 last_error=0/none/none cmd=1/1/0/2/1
```

### 5.4 指标汇总（单次会话，n 很小，不作统计结论）

| 指标 | 结果 | 说明 |
|---|---:|---|
| open→source ready | 21ms | resolver 完成 |
| open→initialized | 95ms | AVPlayer initialized |
| open→prepared | 806ms | 含首次 buffer |
| open→firstFrame | 1124ms | `startRenderFrame`，非上屏 |
| open→playing | 1262ms | |
| 首次 buffer | 598ms | `bufferingCount=1` |
| rebuffer | 0 次 / 0ms | 本地源 |
| duration / video / tracks | 72000ms / 320x180 / 2 | |
| 用户 seek #1 | 803ms | 60828ms，target=actual |
| 用户 seek #2 | 559ms | 70660ms，target=actual |
| seek 汇总 | n=4 done=4 fail=0，p50=257ms，min/max=185/803ms | 含续播 seek(2498) 与重播 seek(0) |
| speed 1.5x | 49ms | n=1，p50=49ms |
| error | 未触发 | 代码路径已埋点，本轮无样例 |

- **单次会话样本**：n 很小，p50/范围不能用于统计判断；`openToFirstFrame` 是 `startRenderFrame` 埋点值，不是相机上屏值。
- 本轮设备共享，测试中 01:17:42 出现一次 `PlayerPage: PAGE onPageHide`、01:18:23 `onPageShow`（其他 benchmark 应用抢占前台）；恢复后播放与指标连续，未重建引擎，不影响上述字段口径。

## 6. 限制 / 风险

1. **仅模拟器 E**：x86_64 phone AVD（API26），不是真机，不代表硬解/HDR/4K/功耗/发热；D/C 全部未验收。
2. **HTTP/HLS/error 未取得**：代码路径已埋点（`src=url/hls`、`event=error`），本轮只实测本地 fd 源；Reviewer 复跑时需补 HTTP/HLS/404。
3. **单次会话样本**：没有三次重复、没有 p50/p95 统计；seek/speed 的 p50 只是最近 64 个样本的中位数，不是跨会话统计。
4. **设备共享**：5555 上有其他 benchmark 应用反复抢占前台；本轮出现一次 onPageHide/onPageShow，但未发生 force-stop/重装，数据完整。
5. **开销未实测**：只有设计约束（边界事件、固定环形、按需 snapshot）；未跑 Profiler/hitrace 量化 CPU/PSS。
6. **buffer_end 双行**：`closeBuffer()` 与 `onBufferingEnd()` 各打一条 `buffer_end`（一条带 duration，一条带累计），仅为诊断冗余，不影响计数。
7. **UI overlay 未做**：本任务不改 PlayerPage；F2 后续接入。
8. **源类型/隐私**：只记录 `fd/url/hls/rawfile`，不记录文件名、URL、query、headers；error message 脱敏。
9. **seek 时延口径**：`seek_request→seek_done` 是 AVPlayer 回调时延，不是目标帧上屏时延；相机校准属于 D 级。

## 7. F2 后续 debug overlay handoff

- 入口：`PlayerController.getMetricsSnapshot()` / `PlayerController.formatSummary()`；引擎侧同名方法也可用于 Probe/诊断页。
- 建议 overlay 以 ≤1Hz 刷新，展示：
  - `engine/gen/src/state`；
  - `open_init/open_prepared/open_first_frame/open_playing`；
  - `duration/video/tracks`；
  - `seek n/done/fail, last, p50, min/max`；
  - `speed n/done/fail, last, p50`；
  - `buffer/rebuffer count + total ms`；
  - `errors n + last code/stage/category`（message 仅内部诊断，默认不显示原始串）。
- 示例（仅示意，不在本任务改 UI）：

```ts
const snap: PlayerMetricsSnapshot = this.controller.getMetricsSnapshot();
// 或直接显示多行摘要：
const summary: string = this.controller.formatSummary();
```

- 不要每帧调用 `getMetricsSnapshot()`；按 1Hz 定时器或 OSD 打开时调用一次。`formatSummary()` 会排序环形样本，适合低频诊断，不适合逐帧。

## 8. Reviewer 复跑建议

1. 按 §4 构建/签名/安装到可用模拟器（本轮 5555 API26）；确认未改 PlayerPage/Index/main_pages/resources/features/session。
2. 进入媒体库点开本地视频；`hdc shell "hilog -x -T HYMETRIC"` 应出现 `open_request/source_ready/initialized/prepared/first_frame/playing/tracks`。
3. 进度条拖动：`event=cmd name=seek` → `seek_request` → `seek_done`，检查 `latency_ms`；倍速 sheet 选择 1.5x：`event=cmd name=speed` → `speed_request` → `speed_done`。
4. 播放到结束：应出现 `event=summary`，含 seek/speed/buffer/error 计数；若触发 404，应出现 `event=error code=... stage=... category=...`，并在 snapshot 的 `lastError*` 中可见；确认日志无 URL/文件名。
5. 重复 ≥3 次后再计算 p50/范围；本轮单会话不作为统计证据。
