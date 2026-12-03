# S2 AVPlayer 能力探测与最小播放验证

> 任务: W1-S2 AVPlayer 能力探测 / 本地 rawfile + HTTP MP4 + HLS
> 状态: **ready_for_review**
> 日期: 2026-11-10
> 设备: phone `127.0.0.1:5555`（Mate 90 Pro，API 26 / x86_64，1280x2832，density 560）
> 证据等级: **E（模拟器）**；D/C 未验收（真机硬解/HDR/PiP/后台/Surface 生命周期均未覆盖）
> 范围: 最小 Engine A 包装 + ProbePage + 证据；未实现播放器 UI、媒体库、SurfaceLease、PiP、字幕

## 1. 结论

- 本地 rawfile、HTTPS MP4、HLS 三类源均实际进入 `playing`，有画面、有状态文本和真实 hilog。
- 状态机完整跑通：
  - 本地：`idle → initialized → prepared → playing → paused → stopped → idle → released`
  - HTTP：`idle → initialized → prepared → playing`，`seek+10s` 与 `setPlaybackRate(1.5)` 生效
  - HLS：`idle → initialized → prepared → playing`，`seek+10s` 与 `1.5x` 生效
  - 错误源：`idle → initialized → error`，`on('error') = 5411007`，`prepare()` 拒绝 `5400102`
- 关键发现：对**远程** HLS 使用 `MediaSource.setMimeType(AVMimeTypes.APPLICATION_M3U8)` 时，AVPlayer 停在 `initialized` 且 `prepare()` promise 异常地 resolve、无 `prepared`/`error`；**去掉 setMimeType** 后同一 URL 约 2s 进入 `prepared`/`playing`。最终代码保留 `MediaSource` 路径，并带 URL/备用源/`url` 属性回退链。
- 未伪造结果；模拟器共享导致的干扰见 §8。

## 2. 改动文件（均在允许范围）

新增:

- `entry/src/main/ets/engine/AvPlayerEngine.ets`
- `entry/src/main/ets/pages/ProbePage.ets`
- `entry/src/main/resources/rawfile/probe_local.mp4`（1,128,375 bytes）
- `scripts/probe/s2_probe.py`（UI 桩驱动辅助：dump/click/screencap/logs）
- `docs/evidence/screenshots/S2/*.png`（见 §7）
- `docs/evidence/S2-avplayer-probe.md`（本文件）

修改:

- `entry/src/main/ets/pages/Index.ets`：增加“进入播放探测”入口
- `entry/src/main/resources/base/profile/main_pages.json`：注册 `pages/ProbePage`

未修改: `module.json5`（已有 `ohos.permission.INTERNET`，无需新增）、`ROADMAP.md`、`ARCHITECTURE.md`、`EXECUTION_PLAN.md`、`EXECUTION_STATE.md`、`thirdparty/`、`scripts/native/`、`docs/native/`。

## 3. 实现摘要

### 3.1 API 与调用顺序

`AvPlayerEngine` 统一封装 `media.AVPlayer`：

1. `media.createAVPlayer()` → `idle`。
2. 先注册回调和事件：`stateChange`、`error`、`timeUpdate`、`seekDone`、`videoSizeChange`、`startRenderFrame`、`audioInterrupt`、`bufferingUpdate`、`trackChange`、`speedDone`、`playbackRateDone`。
3. 设源：
   - 本地：`resourceManager.getRawFd('probe_local.mp4')` → `player.fdSrc = {fd, offset, length}`（资源在页面切换源/释放后 `closeRawFd`）。
   - HTTP MP4：`player.url = https://...`。
   - HLS：`media.createMediaSourceWithUrl(url)` → `player.setMediaSource(source)`（**不设 MIME**）。
4. `stateChange initialized` 时：设 `audioRendererInfo(USAGE_MOVIE)` → 设 `surfaceId`（XComponent `onLoad` 通过 `getXComponentSurfaceId()` 获得）→ `prepare()`。
5. `stateChange prepared` 时：设 `audioInterruptMode(SHARE_MODE)`、`videoScaleType(FIT)`、`getTrackDescription()`，打印音/视频/字幕轨；有自动播放标记时 `play()`。
6. 控制：`play/pause/stop/reset/seek(ms, SEEK_CLOSEST)/setPlaybackRate(1.5)/release`。
7. 释放：先置 `released`、清 `player` 引用、`off(...)` 全部事件，再 `release()`；所有回调先校验 `released` 和 `player !== p`，避免访问已释放对象。

### 3.2 ProbePage

- `XComponent(type=SURFACE)` + `XComponentController`；`onLoad` 取 surfaceId 交给引擎，`onDestroy` 记录丢失。
- 状态区显示：AVPlayer 状态/原因、源、位置/时长、画面尺寸/首帧、速率、seek 结果、surface、错误。
- 按钮：本地 rawfile / HTTP MP4 / HLS / 错误源 / 播放 / 暂停 / seek+10s / 1.5x / Stop / Reset / Release。
- 页面使用 base/dark 资源颜色；视频区黑色；控制区与日志区可滚动，状态区固定，手机竖屏无溢出。

## 4. 测试片源

| 类型 | 来源 | 大小 | SHA-256 | 实测媒体信息 |
|---|---|---|---|---|
| 本地 rawfile | `https://interactive-examples.mdn.mozilla.net/media/cc0-videos/flower.mp4`（MDN CC0） | 1,128,375 B | `0cd83d944a6ca7822b4a8306cecc60a36e859b041f6702c6a1ad9ead78924451` | MP4，H.264 + AAC，960x540，30000/1001 fps，5.055s |
| HTTP MP4 | `https://media.w3.org/2010/05/sintel/trailer.mp4` | 4,372,373 B（仅本地校验，未入 rawfile） | `b670602fa00934ca27c4351bb0efe7ea7a07fae57284e44226025eeed7c51254` | MP4，H.264 + AAC，854x480，24 fps，52.209s |
| HLS | `https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8` | master 752 B | master: `f6cd6ff83097063b6ba86ab6dcb739fe55eff1c8402569448b2994f8e7a455f2` | HLS master（720/480/380/240）；AVPlayer 选中 848x480 `video/avc`；总时长 634.600s；6 条轨（5 视频 + 1 音频） |
| 错误源（仅错误注入） | `https://media.w3.org/2010/05/sintel/s2-missing-probe.mp4` | — | — | HTTP 404 → AVPlayer `5411007` |

本地文件由 `resourceManager.getRawFd` 读取，实测 `offset` 随 HAP 打包变化（本次为 193488），`length=1128375` 与源文件一致。

## 5. 构建 / 签名 / 安装

```bash
cd E:/work/project/hy-player
source scripts/env.sh
hvigorw assembleHap --mode module -p product=default -p buildMode=debug --no-daemon
OHOS_SIGN_KEYSTORE_PWD=<SDK demo keystore password> scripts/sign-debug.sh
hdc -t 127.0.0.1:5555 install -r entry/build/signed/entry-default-signed.hap
hdc -t 127.0.0.1:5555 shell aa force-stop com.hy.player
hdc -t 127.0.0.1:5555 shell aa start -a EntryAbility -b com.hy.player
```

结果:

- `BUILD SUCCESSFUL in 26 s 652 ms`（最终构建，仅有 `getContext`/`router.back` deprecated 警告）。
- `sign-profile success` / `verify-profile success` / `sign-app success` / `verify-app success`。
- 安装输出 `install bundle successfully.`，启动 `start ability successfully.`。
- 最终产物:
  - unsigned: `entry/build/default/outputs/default/entry-default-unsigned.hap`，1,314,401 B，SHA-256 `d5b63681e0aff2ddcfbfcd7eb1ec09c78f0e51cd1958cdad9682200e688bc80e`
  - signed: `entry/build/signed/entry-default-signed.hap`，1,346,715 B，SHA-256 `5cf1dc7d9f6b96bdb46df1565f5a374b1ec88468bf7207e3037f185060fa8938`

## 6. 实测状态迁移与日志

日志 tag: `AvProbe` / `ProbePage`，domain `0x0000`。采集命令:

```bash
hdc -t 127.0.0.1:5555 shell "hilog -x -T AvProbe,ProbePage"
```

### 6.1 本地 rawfile

```text
createAVPlayer ok state=idle
stateChange initialized reason=USER
audioRendererInfo usage=MOVIE rendererFlags=0
surfaceId bound state=initialized
prepare() call
stateChange prepared reason=USER
prepared duration=5055ms video=960x540
audioInterruptMode SHARE_MODE
videoScaleType FIT
play() call from prepared
getTrackDescription count=2
track#0 type=video codec=video/avc size=960x540 lang=- name=video
track#1 type=audio codec=audio/mp4a-latm size=-1x-1 lang=und name=audio
startRenderFrame (first frame handed to display module)
stateChange playing reason=USER
playing duration=5055 video=960x540
timeUpdate position=1044ms duration=5055ms
...
stateChange completed reason=USER
completed position=4995ms; play() from completed restarts from 0
```

### 6.2 HTTP MP4（含 seek 与倍速）

```text
ACTION http mp4
stateChange idle reason=USER
stateChange initialized reason=USER
stateChange prepared reason=USER
prepared duration=52209ms video=854x480
play() call from prepared
track#0 type=video codec=video/avc size=854x480 lang=- name=video
track#1 type=audio codec=audio/mp4a-latm size=-1x-1 lang=und name=audio
startRenderFrame (first frame handed to display module)
stateChange playing reason=USER
seek(14496, SEEK_CLOSEST) from=4507ms duration=52209ms
seekDone requested=14496ms actual=14528ms
setPlaybackRate(1.5) call state=playing
playbackRateDone rate=1.5
```

另一次 HTTP seek 到 `52009ms`（clamp 到 duration-200）得到 `seekDone requested=52009ms actual=52000ms`，随后 `completed`。

### 6.3 HLS（MediaSource，去掉 MIME 后）

```text
ACTION hls attempt 0 hls-mux-mediasource
reset() before new source, state=completed
stateChange idle reason=USER
setMediaSource(HLS) url=https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8
stateChange initialized reason=USER
surfaceId bound state=initialized
prepare() call
stateChange prepared reason=USER
prepared duration=634600ms video=848x480
play() call from prepared
getTrackDescription count=6
track#0 type=video codec=video/avc1 size=1280x720 ...
track#1 type=video codec=video/avc1 size=320x184 ...
track#2 type=video codec=video/avc1 size=512x288 ...
track#4 type=video codec=video/avc size=848x480 ...
track#5 type=video codec=video/avc1 size=1920x1080 ...
track#3 type=audio codec=audio/mp4a-latm size=-1x-1 ...
startRenderFrame (first frame handed to display module)
stateChange playing reason=USER
seek(96250, SEEK_CLOSEST) from=86252ms duration=634600ms
seekDone requested=96250ms actual=96292ms
setPlaybackRate(1.5) call state=playing
playbackRateDone rate=1.5
```

1.5x 生效验证：`114078→118084ms`（media +4006ms）实测约 2677ms wall，约 1.5x。

### 6.4 错误注入（404）

```text
open source: error-404
set url=https://media.w3.org/2010/05/sintel/s2-missing-probe.mp4
stateChange initialized reason=USER
prepare() call
stateChange error reason=USER
AVPlayer entered error state
ERROR stage=prepare code=5400102 message=failed to prepare, avplayer enter error status, please check error callback messages!
on(error) code=5411007 message=IO Resource Not Found: IO error, IO resource not found, requestError: true, errorType: server error, errorCode: 404, contentType: HTTP_MEDIA_DATA, maskUrl: https://media.w3.org/***/s2-missing-probe.mp4-
```

### 6.5 Stop / Reset / Release

```text
stateChange paused reason=USER
pause() promise resolved state=paused
ACTION stop
stop() call
stateChange stopped reason=USER
stop() resolved state=stopped
ACTION reset
reset() call state=stopped
stateChange idle reason=USER
reset() resolved state=idle
ACTION release
release() call
release() resolved
```

释放后短时间内未见该 player 的后续 `AvProbe` 事件；未做 60s 泄漏 soak。

### 6.6 未成功的尝试（保留为限制）

在 11:45 之前的构建中，HLS 使用 `source.setMimeType(media.AVMimeTypes.APPLICATION_M3U8)`：

```text
setMediaSource(HLS application/m3u8) url=https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8
setMediaSource resolved state=idle
stateChange initialized reason=USER
prepare() call
prepare() promise resolved state=initialized
（等待 >90s：无 prepared、无 error、无画面）
```

去掉 `setMimeType` 后同一 URL 正常。该行为仅在此模拟器/API26 观察，未在真机验证；最终代码不再对远程 HLS 设置 MIME，并保留备用源与 `url` 属性回退链（本次未触发）。

## 7. 截图

所有截图均为设备侧 `uitest screenCap` 后 `hdc file recv`，页面可见视频与状态。

| 文件 | 内容 | SHA-256 |
|---|---|---|
| `docs/evidence/screenshots/S2/S2-local.png` | 本地 rawfile：`playing / USER`，位置 0:01.3/0:05.0，960x540，首帧 yes，1.0x，无错误 | `03ae6b7d50ddd4475b00ff25b51954285f7762036ccdcec30d67edfc3b00ec53` |
| `docs/evidence/screenshots/S2/S2-local-paused.png` | 补充：本地暂停，`paused / USER`，0:01.8/0:05.0（中间构建；seek 行含旧值） | `75b3c38c38e9224d2d8e26e7ab68f84673fe4f78a867425a955f982a305ee4e8` |
| `docs/evidence/screenshots/S2/S2-local-speed.png` | 补充：本地 1.5x，`playing`，0:04.9/0:05.0（中间构建；seek 行含旧值） | `1e732a59007b0ebb34b8bfffc7e20ec5cdf23fc596f539f3ff677d31ddccc93b` |
| `docs/evidence/screenshots/S2/S2-http.png` | HTTPS MP4：`playing`，0:01.7/0:52.2，854x480，首帧 yes，1.0x | `e7f957c5cabd591e3d7a00426e3a42d058ded7dd5304535b8377386f30ee7ebb` |
| `docs/evidence/screenshots/S2/S2-http-seek.png` | HTTP seek：`playing`，0:16.2/0:52.2，seek done req=14496ms actual=14.5；画面为源在 16s 的暗场景 | `ba9434f9b51056bb522e02431a92f227ba15553d65283bad608287d99c805949` |
| `docs/evidence/screenshots/S2/S2-http-speed.png` | HTTP 1.5x：`playing`，0:05.9/0:52.2，速率 1.5x，画面可见 | `2d2ace27efb39a4082ed7353ec3474fca874d31e7052565d8bd24f2871dfd613` |
| `docs/evidence/screenshots/S2/S2-hls.png` | HLS：`playing`，0:37.7/10:34.6，848x480，首帧 yes，1.0x，轨道列表；画面为 Big Buck Bunny | `6874718c21b12ae161c624dd67386b194718acfbbe303776c09f5e5809d08ae3` |
| `docs/evidence/screenshots/S2/S2-hls-seek.png` | HLS seek 请求瞬间：`playing`，1:26.2/10:34.6，画面可见；seekDone 随后在日志中 | `fe8d5d8b874c426daaf6789c9174fd37e113d4cfd0cabfa6cc750c0ccdd72a36` |
| `docs/evidence/screenshots/S2/S2-hls-speed.png` | HLS 1.5x + seek 结果：`playing`，1:56.9/10:34.6，速率 1.5x，seek done req=96250ms actual=1:36.2，画面可见 | `62fb3f9ac1f0124c886a559c4b5ebad545d1a373b66dd927785563da90e0a2e3` |
| `docs/evidence/screenshots/S2/S2-error.png` | 404 错误：状态 `error / USER`，错误行 `code=5411007 IO Resource Not Found`，无画面 | `cf0e2a9c81f55e1ff14e4f78f53df585c362b72308d028e8791d3a9ac3ae57ae` |

## 8. 限制 / 剩余风险

1. **仅模拟器 E 证据**：无真机硬解/HDR/PiP/后台/锁屏/耳机/蓝牙/Surface 旋转验证；D/C 未验收。
2. **HLS MIME 行为**：远程 HLS + `setMimeType(APPLICATION_M3U8)` 在此环境挂起 `initialized`，无错误码；最终实现规避。真实设备/其他 HLS 源可能不同，需逐设备复验。
3. **模拟器共享/休眠**：phone 5555 同时被其他 worker 使用，且空闲后系统休眠/切前台；测试中多次出现应用转 `BACKGROUND`、截图落到其他 App（曾截到 native-smoke）。所有保留截图均人工确认是 HyPlayer 页面；建议后续验证独占设备或使用独立 AVD。`power-shell timeout -o` 在该镜像上不能可靠阻止休眠。
4. **错误覆盖有限**：只注入 404（5411007/5400102）；未验证 401/5400104/5400106/5411xxx 等分类。
5. **seek 精度**：仅 `SEEK_CLOSEST`；HTTP 长片 seek 到 52000ms 后立即 completed；HLS seek 实际 96292ms。未做 1000 次 seek/快速来回。
6. **倍速**：只验证 1.5x；HLS 直播/DASH 未覆盖；`playbackRateDone` 是 SDK 报告值，未做音调/音画同步测量。
7. **首帧语义**：`startRenderFrame` 仅表示送到显示模块，不等于真实扫描上屏；截图是画面存在的补充证据，但未用高速相机验证。
8. **资源释放**：`release()` 后短窗口无回调；未做 fd/实例泄漏计数与长时间 soak。
9. **没有 SurfaceLease/PiP/字幕/媒体库**：surfaceId 仅在 `onLoad` 绑定一次；旋转/surface 丢失/切回前台重建由 S3 负责。
10. **UI 非最终稿**：ProbePage 仅用于探测，硬编码中文/URL；深色跟随系统资源，但未在多设备矩阵、深浅色、横屏/平板/折叠上逐张验收。
11. **远程依赖**：公共测试 URL 可能变更/失效；已记录下载片源哈希与 HLS master 哈希。
12. **签名链**：仍为 SDK OpenHarmony demo keystore + 自生成 debug profile，只在模拟器验证；真机/发布签名未验证。

## 9. Reviewer 验证建议

1. 检查改动文件清单，确认未触碰 `ROADMAP/ARCHITECTURE/EXECUTION_PLAN/EXECUTION_STATE/thirdparty/scripts/native`。
2. 复跑构建/签名/安装：

   ```bash
   cd E:/work/project/hy-player
   source scripts/env.sh
   hvigorw assembleHap --mode module -p product=default -p buildMode=debug --no-daemon
   OHOS_SIGN_KEYSTORE_PWD=<SDK demo keystore password> scripts/sign-debug.sh
   hdc -t 127.0.0.1:5555 install -r entry/build/signed/entry-default-signed.hap
   hdc -t 127.0.0.1:5555 shell aa start -a EntryAbility -b com.hy.player
   ```

3. 进入 ProbePage，依次点 `本地 rawfile`、`HTTP MP4`、`HLS`，确认状态区从 `initialized` 到 `prepared` 到 `playing`，画面出现，`画面` 显示 960x540 / 854x480 / 848x480，`首帧 yes`。
4. 点 `暂停` → `paused`；点 `播放` → `playing`；点 `seek+10s` → 日志出现 `seek(... SEEK_CLOSEST)` 与 `seekDone`；点 `1.5x` → `playbackRateDone rate=1.5` 且状态速率变为 `1.5x`。
5. 点 `Stop` → `stopped`；`Reset` → `idle`；`Release` → `release() resolved`；随后再点源能重新创建 player。
6. 点 `错误源`，确认状态 `error`、错误行 `5411007`、日志 `prepare 5400102`，不崩溃。
7. 执行 `hdc -t 127.0.0.1:5555 shell "hilog -x -T AvProbe,ProbePage"`，核对状态迁移与错误码；对照 §7 打开截图确认视频与状态文本。
8. 校验 rawfile SHA-256 `0cd83d94…924451` 与 §4 来源；校验最终 signed HAP SHA-256 `5cf1dc7d…fa8938`（重新签名会产生新 profile UUID/哈希，属预期）。
