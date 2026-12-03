# F4 续播修复证据：AvPlayerEngine pendingStartMs 被 beginOpen 清零

> 任务: 修复 F4 复核发现的续播 bug（startPositionMs 不生效）
> 状态: ready_for_review
> 日期: 2026-11-12
> 范围: 仅修改 `entry/src/main/ets/engine/AvPlayerEngine.ets` 的最小逻辑；新增本证据目录；未改 PlayerPage/UI/媒体库/状态机/命令顺序
> 证据等级: 模拟器实际构建/签名/安装/播放/日志/截图；非真机；不宣称 D/C

## 1. 结论

- 根因确认：`open()` 在调用 `beginOpen()` **之前**写入 `pendingStartMs`，而 `beginOpen()` 无条件执行 `this.pendingStartMs = 0`，导致 prepared 分支的 `pendingStartMs > 0` 永不成立，续播不 seek。
- 修复：把 `this.pendingStartMs = Math.max(0, openOptions.startPositionMs)` 移到 `beginOpen()` **之后**（`open()` 内），不改 `beginOpen()` 本身，不新增第二套 seek 逻辑。
- 修复覆盖 `open()` 的所有调用方，包括 `PlayerController.openItem/retry` 和 surface recovery 的 `this.open(spec, new OpenOptions(shouldPlay, targetMs))`（当前行 1405）。
- 5557 实测（同源码独立签名 HAP）：
  - “继续观看” `start=55972ms` → `seek(... reason=resume-position)` → `seekDone actual=55972ms` → 起播；截图烧录时间码约 1:00.3。
  - 二次干净用例 `start=36325ms`（>30s）→ `resume-position` → `seekDone actual=36325ms` → 起播；截图烧录时间码 00:00:41.800（36.325s + 约 5.5s 播放）。
- 回归：
  - ENDED 重播从 0：PASS（`play from ENDED: seek(0) then play`，`seekDone actual=0ms`，随后从 0 递增）。
  - retry / 同引擎 reopen：F6 既有 harness 实测同一 AVPlayer `reset+reopen`，第二次 open `start=35908ms` → `resume-position` → `seekDone actual=35908ms`；两次 open 仅 1 次 `createAVPlayer`。
  - surface recovery：代码路径已核对（recovery reopen 走同一个 `open()`，start 在 `beginOpen()` 之后写入）；生产 UI 上未能触发 XComponent destroy，未取得 surface recovery 的实机触发日志，标记 PARTIAL（见 §6）。

## 2. 根因与修复

### 2.1 根因（修复前）

`entry/src/main/ets/engine/AvPlayerEngine.ets`：

- `open()` 先执行 `this.pendingStartMs = Math.max(0, openOptions.startPositionMs)`（旧行 1008）；
- 随后 `this.beginOpen(...)`（旧行 1019）；
- `beginOpen()` 内无条件 `this.pendingStartMs = 0;`（当前行 919）；
- `handlePrepared()` 的续播分支 `else if (this.pendingStartMs > 0)`（当前行 604）因此永不成立，`resume-position` seek 不会发生。

F4 复核日志已记录 `PlayerController` 传入 `start=64655ms` 但引擎从 0 播放、无 `resume-position/seekDone`；本轮复现环境中的续播点为 55972ms/36325ms（同一 bug 路径）。

### 2.2 修复（当前代码）

`open()` 内删除 beginOpen 之前的赋值，改为 beginOpen 之后、设置 `fdSrc/url` 之前赋值：

```ts
        this.ownedResolved = resolved;
        this.beginOpen(spec.title.length > 0 ? spec.title : spec.logLabel(), generation);
        // beginOpen() resets pendingStartMs, so the resume target must be
        // captured after it (F4 continue-watching / surface recovery reopen).
        this.pendingStartMs = Math.max(0, openOptions.startPositionMs);
```

当前行号：`beginOpen` 调用 1018，`pendingStartMs` 赋值 1019-1021，`fdSrc`/URL 设置在 1022 起。

未改动：
- `beginOpen()` 的清零逻辑（仍作为新源默认状态）；
- `handlePrepared()` 的 pendingSeek/pendingStart 优先级与 `seekInternal`；
- 状态机、命令队列、自动播放、surface/lease/error 处理；
- PlayerPage/UI/媒体库/PlayerController 及其他文件。

### 2.3 覆盖路径

- `PlayerController.openItem()`：`new OpenOptions(false, startMs)`（续播/继续观看）。
- `PlayerController.retry()`：`item.startPositionMs = snapshot.positionMs` 后走 `openItem()`。
- `scheduleSurfaceRecovery()`：`this.open(spec, new OpenOptions(shouldPlay, targetMs))`（当前行 1405），与续播共用同一个 `open()` 赋值点。
- `openFd/openUrl/openHls` 探针路径仍在 `beginOpen()` 前显式清零、保持从 0 起播，不受影响。

## 3. 构建 / 签名 / 安装

环境：DevEco Studio 26.0.0.865，hvigor 6.26.9，API 26；设备 tablet `127.0.0.1:5557`（M0_Tablet，API 26，2880x1920）。

```bash
cd E:/work/project/hy-player
source scripts/env.sh
hvigorw assembleHap --mode module -p product=default -p buildMode=debug --no-daemon
# 独立目录：先复制 unsigned，再签名到 resume-fix
cp entry/build/default/outputs/default/entry-default-unsigned.hap \
   entry/build/resume-fix/resume-fix-unsigned.hap
OHOS_SIGN_KEYSTORE_PWD=<redacted> scripts/sign-debug.sh \
  --unsigned entry/build/resume-fix/resume-fix-unsigned.hap \
  --out entry/build/resume-fix/resume-fix-signed.hap
hdc -t 127.0.0.1:5557 install -r entry/build/resume-fix/resume-fix-signed.hap
```

结果：
- `BUILD SUCCESSFUL`；仅既有 deprecated/2in1 WARN，无新增错误。
- `verify-app success`。
- 安装：`install bundle successfully` / `AppMod finish`。
- 使用 `-r` 安装保留原媒体库数据。

产物哈希（SHA-256）：

| 产物 | SHA-256 |
|---|---|
| `entry/build/resume-fix/resume-fix-unsigned.hap` | `670e491a122636ddf91e7a4c0fed7eaa4ec9abcb4c38d74bb1ebbf66f685a87a` |
| `entry/build/resume-fix/resume-fix-signed.hap` | `6936e787dcd1536303fd25b6b9b3d65f19a992f46b3e6dd0501ff66a9b624f3f` |

说明：unsigned 复制自共享 `entry/build/default/outputs/default`；签名与安装均使用 `entry/build/resume-fix/` 独立产物。共享 unsigned 可能被并行任务重建，不作为本任务产物哈希。

## 4. 续播实测（5557）

测试素材：媒体库既有 rawfile 导入项“示例视频（非 Picker）”，`sample_video_75s.mp4`，75,000ms，320x180，fd 源（长度 1,553,304）。

### 4.1 继续观看：start=55972ms

操作：冷启动 app → 媒体库“继续观看”卡片（进度约 55.97s）→ 点击卡片。
日志（完整摘录见 `docs/evidence/F4-resume-fix/log-resume-55972.txt`）：

```
00:43:13.066 PlayerPage: LIBRARY request items=1 index=0 title=示例视频（非 Picker） ...
00:43:13.260 PlayerController: open item id=mmwcc1in51ib8 start=55972ms source=fd:41 ...
00:43:13.949 AvProbe: seek(55972, SEEK_CLOSEST) from=0ms duration=75000ms reason=resume-position
00:43:14.401 AvProbe: PLAYER state preparing -> ready seek-done actual=55972ms
00:43:14.484 AvProbe: seekDone requested=55972ms actual=55972ms state=prepared
00:43:14.499 AvProbe: startRenderFrame (first frame handed to display module)
00:43:14.536 AvProbe: PLAYER state ready -> playing
00:43:15.168 AvProbe: timeUpdate position=57006ms duration=75000ms
```

截图 `docs/evidence/F4-resume-fix/resumed-55972.png`（设备 `uitest screenCap`）：画面烧录时间码 `00:01:00.333`，约为 55972ms + 截图时已播放 4.4s；UI 从续播点起播，而非 0。卡片截图见 `library-continue-55972.png`。

### 4.2 二次干净用例：start=36325ms（>30s）

操作：从 0 播放约 36s → 返回媒体库（进度保存）→ “继续观看”卡片 → 点击标题区域。
日志（完整摘录见 `docs/evidence/F4-resume-fix/log-resume-36325.txt`）：

```
00:59:16.915 PlayerPage: LIBRARY request items=1 index=0 title=示例视频（非 Picker） ...
00:59:17.046 PlayerController: open item id=mmwcc1in51ib8 start=36325ms source=fd:42 ...
00:59:17.678 AvProbe: seek(36325, SEEK_CLOSEST) from=0ms duration=75000ms reason=resume-position
00:59:17.825 AvProbe: PLAYER state preparing -> ready seek-done actual=36325ms
00:59:17.869 AvProbe: seekDone requested=36325ms actual=36325ms state=prepared
00:59:17.876 AvProbe: startRenderFrame (first frame handed to display module)
00:59:17.996 AvProbe: PLAYER state ready -> playing
00:59:18.350 AvProbe: timeUpdate position=37091ms duration=75000ms
```

截图 `docs/evidence/F4-resume-fix/resumed-36325.png`：烧录时间码 `00:00:41.800`（36325ms + 约 5.5s 播放）。库内继续观看进度条约 36s，见 `library-continue-36325.png`。

两次均出现 `resume-position` 与 `seekDone`，且 `actual` 与请求值一致；修复前该分支不可达。

## 5. 回归

### 5.1 ENDED 重播从 0：PASS

播放到 `completed/ended` 后点击“重播”（PlayerPage 走 `PlayerController.play()` 的 ENDED 分支）。
日志（`docs/evidence/F4-resume-fix/log-ended-replay.txt`）：

```
00:44:45.527 PlayerController: play from ENDED: seek(0) then play
00:44:45.527 AvProbe: PLAYER state ended -> seeking seek target=0 reason=user
00:44:45.531 AvProbe: seek(0, SEEK_CLOSEST) from=74942ms duration=75000ms reason=user
00:44:45.725 AvProbe: PLAYER state seeking -> paused seek-done actual=0ms
00:44:45.729 AvProbe: seekDone requested=0ms actual=0ms state=paused
00:44:45.928 AvProbe: PLAYER state paused -> playing
00:44:46.549 AvProbe: timeUpdate position=1076ms duration=75000ms
```

结论：ENDED 重播仍从 0 开始，未受本次修复影响。截图 `ended-overlay.png`。

### 5.2 retry / 同引擎 reopen：代码路径 + F6 既有 harness 实测

`PlayerController.retry()` 设置 `item.startPositionMs = snapshot.positionMs` 后调用 `openItem()`，最终进入同一个 `open(OpenOptions(false, start))`，与续播修复点一致。

为取得“同一 AVPlayer 上 reset+reopen 且保留 start”的实机证据，使用项目既有的 F6 dev harness（`EntryAbility` 的 `f6Command`，正常启动无该参数时 inert，未修改代码）：

1. `f6Command start` 打开默认 rawfile `sample_audio_90s.mp3`（start=0），通过既有 `f6AutoSeekMs` 命令 seek 到 30,000ms；
2. 再次 `f6Command start` 打开同一 id，`PlayerController` 从内存 resumePositions 取到 35908ms；
3. 结束后 `f6Command release` 清理。

日志（`docs/evidence/F4-resume-fix/log-f6-reopen.txt`）：

```
01:03:29.897 PlayerController: open item id=f6-probe-rawfile:sample_audio_90s.mp3 start=0ms ...
01:03:29.939 AvProbe: createAVPlayer ok state=idle surfaces=false
01:03:33.267 AvProbe: seek(30000, SEEK_CLOSEST) from=3160ms duration=90044ms reason=user

01:03:39.354 PlayerController: open item id=f6-probe-rawfile:sample_audio_90s.mp3 start=35908ms ...
01:03:39.355 AvProbe: reset() before new source, state=playing
01:03:39.481 AvProbe: reset() resolved state=idle
01:03:39.485 AvProbe: PLAYER state idle -> preparing open F6 local probe
01:03:39.489 AvProbe: set fdSrc fd=39 offset=3418880 length=720604
01:03:39.590 AvProbe: seek(35908, SEEK_CLOSEST) from=0ms duration=90044ms reason=resume-position
01:03:39.626 AvProbe: seekDone requested=35908ms actual=35908ms state=prepared
01:03:39.689 AvProbe: PLAYER state ready -> playing
```

结论：同一 AVPlayer（`reset()` 复用，fd 仍为 39）第二次 open 时 start 未丢失，prepared 后执行 `resume-position` 并 `seekDone`。该路径与 `retry()`、surface recovery reopen 调用的 `open()` 相同。未通过 PlayerPage ERROR 重试按钮实机触发（需注入错误源，未在本次范围做 UI 错误注入）。

### 5.3 surface recovery reopen：代码路径核对 + 同一 open 路径实测（PARTIAL）

- `scheduleSurfaceRecovery()` 在当前行 1405 调用 `this.open(spec, new OpenOptions(shouldPlay, targetMs))`；`open()` 现在在 `beginOpen()` 之后写入 `pendingStartMs`，因此 recovery 的 `targetMs` 不再被清零。recovery reopen 走 `resetForNewSource()` 复用同一 AVPlayer，prepared 后以 `resume-position` seek。
- §5.2 的 F6 实测即为同一 `open()` 代码路径（同 AVPlayer reset+reopen、start=35908ms、无新 `createAVPlayer`），可作为引擎层等价证据。
- 生产 UI 上未取得“XComponent 被销毁 → SURFACE lost → recovery scheduled”的实机触发日志：在 5557 上尝试 Home 退后台、息屏/亮屏、横竖屏旋转，日志均无 `SURFACE destroyed/lost`（仅 `PAGE onPageHide/onPageShow`，播放继续）；`SurfaceLeasePage` 探针页在当前 UI 无入口，未修改 UI 添加入口。故 surface recovery 标记 PARTIAL（代码路径已核对，触发未实测），不作为已验收项。

### 5.4 createAVPlayer 计数

- F6 两次 open 的日志中 `createAVPlayer ok` 恰好 1 次（仅第一次）；第二次 reset+reopen 未新建 AVPlayer。
- 续播点击场景中 `createAVPlayer` 出现在 PlayerPage 新建后（返回媒体库时 PlayerPage 已 `release()`，属“release 后重开”的预期路径），resume seek 本身不创建新 player。
- 本次改动未触及 `ensurePlayer/createAVPlayer/release` 代码。

## 6. 未取得 / 不宣称

1. **surface recovery 实机触发未取得**：Home/息屏/旋转未销毁 XComponent；未修改 UI 增加触发入口。仅完成代码路径核对 + 同 open 路径的 F6 实测。
2. **retry 按钮实机触发未取得**：未注入 ERROR 场景；retry 与 F6 reopen 共用同一 `open()` 路径。
3. **5555/10001/5559 未用于本轮验收**：仅使用 5557；5557 上存在 Telegram benchmark 等并行应用抢前台，测试中途出现过系统文件选择器/前台切换干扰（已重跑并取到有效日志，未使用受干扰样本）。
4. **未验证真机、2in1、折叠、性能、深色/横屏完整矩阵**；不宣称 D/C。
5. 未改动 PlayerPage/UI/媒体库/PlayerController/状态机；未新增测试页面或第二套 seek 逻辑。

## 7. 剩余风险

1. surface recovery 的真实 XComponent destroy 时序（S3 的 lease/epoch/pause 竞争）未在本次实机回归；本次只证明 recovery reopen 的 start 不再被 `beginOpen()` 清零。
2. retry 的 ERROR→retry 全链路未实机跑通；引擎 open(start) 路径已由续播与 F6 reopen 覆盖。
3. 续播目标若在 `open()` 排队期间被用户新的 `seek()` 覆盖，仍按既有语义由 `pendingSeekMs/pendingStartMs` 优先级处理；本次未改该语义。
4. 模拟器 OpenHarmony 测试签名链只在当前模拟器验证，真机/发布签名未验证。
5. 并行任务/设备干扰可能导致日志缓冲区轮转；本证据引用的日志均来自实际 `hilog -x` 原始输出并保存于 `docs/evidence/F4-resume-fix/`。

## 8. 复现步骤（Reviewer）

1. `source scripts/env.sh`，构建后按 §3 复制到 `entry/build/resume-fix/` 并签名；核对 signed SHA-256 `6936e787...624f3f`。
2. `hdc -t 127.0.0.1:5557 install -r entry/build/resume-fix/resume-fix-signed.hap`。
3. 打开 app → 媒体库 → 播放“示例视频（非 Picker）”约 35s → 返回媒体库（出现“继续观看”）。
4. `hdc -t 127.0.0.1:5557 shell hilog -r`，点击“继续观看”卡片。
5. `hdc -t 127.0.0.1:5557 shell "hilog -x"`，确认 `open item ... start=~35s`、`reason=resume-position`、`seekDone requested=... actual=...`，且 UI 从对应时间码起播。
6. 回归：播放到 ENDED → “重播” → 确认 `seek(0)`/`seekDone actual=0`；如需同引擎 reopen，可用 `--ps f6Command start` 两次（既有 dev harness）。

## 9. 证据文件

目录：`docs/evidence/F4-resume-fix/`

| 文件 | 说明 | SHA-256 |
|---|---|---|
| `log-resume-55972.txt` | 继续观看 55.972s 精确日志摘录 | `788a3aa88178c916d07f9b96c73ac58c3a4f03b4edc5907084bd065623b01409` |
| `log-resume-36325.txt` | 二次续播 36.325s 精确日志摘录 | `b23c67c2103cfb32979419fb9f6adaaf2e80fb9ba0fd03522d3ea07e2eddae67` |
| `log-ended-replay.txt` | ENDED 重播从 0 日志摘录 | `1659a6c52c8fd2f67043485faea7521db9d384d6c9776fbee3e278ab2429eeca` |
| `log-f6-reopen.txt` | F6 同 AVPlayer reopen（start=35908ms）日志摘录 | `6137e95c53abf7850fca35db4390ba778b60fa6481e53fc80cf304c53dc11a47` |
| `library-continue-55972.png` | 继续观看卡片（55.972s 进度） | `c1f71a68cb11dc33de6ad431e7dcbe09bd2ee706f9347cda8255a8fd0356391f` |
| `resumed-55972.png` | 续播画面（烧录时间码 00:01:00.333） | `b83421a5ef6d3f7a16a2caf22f3126f7d1ed1bf36860709d831e36a3e193a0af` |
| `library-continue-36325.png` | 继续观看卡片（36.325s 进度） | `b710781f2683ce0f2d08618afaf61192da0fff18bccf0adfc3cbae3ea0c708a3` |
| `resumed-36325.png` | 续播画面（烧录时间码 00:00:41.800） | `0becf1ced5eac49e5847eca1a18a318db1a4b879cbd5c006a4db465facf88a2a` |
| `ended-overlay.png` | ENDED 覆盖层（重播按钮） | `3106f7ba46c8973944dbe1bdf965ff7cdba1c2b11dad43d2fcf0f71490f597d6` |

原始完整日志（未裁剪）保留在 `entry/build/resume-fix/`：`hilog-5557.txt`、`hilog-replay-5557.txt`、`hilog-resume36-5557.txt`、`hilog-f6-reopen-5557.txt`。
