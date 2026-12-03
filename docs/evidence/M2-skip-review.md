# P-12 跳过片头/片尾独立复核记录

> 复核方：Codex（gpt-6.1-sol；第一轮 xhigh，后续 high），只读静态审查；未修改仓库、未运行构建或设备命令。
> 最终结论：待回填。

## 1. 范围

- `features/player/SkipSegmentRepository.ets`：按 itemId 的片头/片尾标记、严格 JSON 加载、原子保存、快照回滚、上限。
- `pages/PlayerPage.ets`：打开/切源加载、区间检测、提示/撤销胶囊、标记 sheet、seek 确认、完成态撤销、生命周期失效。
- `data/SettingsRepository.ets`：`playback.skipSegments`。
- 资源、与 A-B loop/字幕/OSD 的关系。

## 2. 轮次

### 2.1 第一轮（xhigh）：FAIL，4 × P1 + 6 × P2

| 严重度 | 问题 | 处理 |
|---|---|---|
| P1 | 打开媒体/切源未加载标记，重新标记会覆盖另一段 | 所有 currentItemId 入口 refresh；openSkipSheet 保留 pending |
| P1 | 片尾跳过后 ENDED 态撤销未恢复播放，play 又从 0 覆盖 | ended 时 play→等待离开 ENDED→seek 回跳点→确认 |
| P1 | 损坏 JSON 静默 sanitize 后覆盖 | 严格校验 itemId/类型/唯一/版本/上限，异常 fail-closed |
| P1 | 页面隐藏清 timer 但保留撤销入口 | onPageHide/openSheet 同步清除提示与撤销 |
| P2 | 暂停/seek 后区间占用不更新、提示过期 | checkSkipPrompt 先重置占用/清理过期，再判断展示 |
| P2 | 撤销期间消耗另一段 shown | showSkipPrompt 返回 boolean，成功才置 shown |
| P2 | openSheet 未立即隐藏胶囊 | 公共 openSheet 同步 hide 两种胶囊并失效 seek token |
| P2 | A-B loop 与跳过冲突 | 循环激活时拒绝跳过并 toast |
| P2 | NaN 当清除、取整产生非法区间 | 只允许精确 -1/-1，先取整再校验 |
| P2 | seek 失败仍建立撤销 | 改为 seek 生效确认后再建立撤销 |

### 2.2 第二轮（high）：FAIL，4 × P1 + 3 × P2

| 严重度 | 问题 | 处理 |
|---|---|---|
| P1 | 底层 seek Promise resolve 不代表成功 | `awaitSkipSeek` 轮询位置/状态 ≤2s，确认后才建立撤销/提示成功 |
| P1 | 完成态 undo 仍与 play 的 seek(0) 竞争 | play 后等待离开 ENDED，再 seek 回跳点并确认 |
| P1 | null/字符串/布尔时间被 Math.round 转成合法值 | 四个时间字段先 typeof number+finite，再取整校验；未知版本/缺失版本 fail-closed |
| P1 | 异步 skip/undo 跨媒体/生命周期 | `skipSeekToken`，切源/隐藏/dispose/openSheet 自增；每个续接点校验 token/visible |
| P2 | openSheet 未隐藏两种胶囊 | 公共 openSheet 同步 hide + token |
| P2 | 区间重置被 UI 状态提前拦截 | 先重置占用/清理过期，再检查 locked/sheet/drag |
| P2 | 版本未校验 | 仅接受 version=1；未知版本拒绝写入 |

### 2.3 第三轮（high）：FAIL，3 × P1 + 1 × P2

| 严重度 | 问题 | 处理 |
|---|---|---|
| P1 | 位置轮询无法区分引擎乐观改写与真实 seek 成功 | PlayerController 新增 seekVerified：等待 engine seekDone（|actual-target|≤500）、SEEK error、2.5s 超时；页面只在确认后建立撤销 |
| P1 | 完成态 undo 未等 replay 归零 seek 完成 | play() 后直接 seekVerified(from)，利用 controller 队列顺序并在成功后检查非 ENDED；移除自建 waitReplay |
| P1 | 页面隐藏未失效异步 / 继续 toast/seek | onPageHide token++；skipNow/undo/续接检查 disposed/pageHidden/token；checkSkipPrompt 隐藏门禁 |
| P2 | 锁屏后旧成功回调重建撤销 | setLocked(true) token++ 并隐藏胶囊 |

第三轮确认已闭合：严格类型/版本、openSheet、区间重置、500ms 边界、A-B 拒绝。

### 2.4 第四轮（high）：FAIL，2 × P1

| 严重度 | 问题 | 处理 |
|---|---|---|
| P1 | seekDone 仅按位置匹配，相近目标/重播归零 seek 可误确认 | `verifiedSeekTail` 串行队列 + 唯一 waiter；每次 seekVerified 先失败旧 waiter，再等待自己的 seekDone |
| P1 | 完成态 undo 只保证派发顺序，未确认重播完成/成功 | 新增 `replayVerified`：play→确认归零 seek→检查非 error→确认回跳 seek→最终非 error/end；页面 ended 撤销使用，并检查 hasError/ENDED |

第四轮确认已闭合：hide/lock/dispose token、严格 v1/500ms、SEEK error/超时。

### 2.5 第五轮（high）：FAIL，3 × P1

| 严重度 | 问题 | 处理 |
|---|---|---|
| P1 | 串行 waiter 未隔离迟到/普通 seek | 全 controller seek 进入 `enqueueSeekConfirmed` 队列；engine 每笔 seek 分配 requestId，按 id 回调 seekDone/失败 |
| P1 | replay 未等底层 play 完成 | Engine 新增 playAndWait；replayVerified 改为 seek0→playAndWait→seek(from)，任一步失败终止 |
| P1 | 页面取消不阻止 replay 内部 seek | isCancelled 传入 seekVerified/replayVerified，入队/派发/await 后检查；skip 成功补 hasError |

### 2.6 第六轮（high）：FAIL，4 × P1

| 严重度 | 问题 | 处理 |
|---|---|---|
| P1 | 超时后迟到 seekDone 被标成下一 requestId | engine.isSeekPending + controller waitSeekIdle：下一 seek 派发前等待 engine 空闲，超时则不派发 |
| P1 | play 归零/handlePrepared seek 绕过队列 | controller.play ENDED 先 seekVerified(0)；seekExact 不写 deferred；prepared 内部 seek 由 idle 门禁等待 |
| P1 | playVerified 排队期间取消仍播放 | 入队任务内、playAndWait 前再次检查 isCancelled/released |
| P1 | deferred seek 返回 -1 仍留 pendingStart | seekExact 对 initialized/不可控直接 -1，无副作用 |

### 2.7 第七轮（high）：FAIL，1 × P1 + 2 × P2

| 严重度 | 问题 | 处理 |
|---|---|---|
| P1 | 切源/reset 复用 AVPlayer 时迟到 seekDone 仍会读取新 pending id | `resetForNewSource` 检测 seeking：释放旧 AVPlayer、ensurePlayer 新建实例；旧回调因 player 身份不符失效；四个 open 路径使用返回的新 player |
| P2 | ENDED play 的两次入队可被 pause 越过 | 新增 playIntentSeq；play 捕获 intent，seek0 后与入队任务内检查；pause 自增使旧续接失效 |
| P2 | seekDone 实际落点未参与确认 | onSeekDone 回传 actualMs；controller 按 requestId+±500ms 落点确认 |

### 2.8 第八轮（high）：FAIL，2 × P1 + 3 × P2

| 严重度 | 问题 | 处理 |
|---|---|---|
| P1 | 重建后 surfaceApplied=true，新实例无法绑 surface | 重建前 notifyRenderClear，清 surfaceApplied/prepareCalled/firstFrame/buffering/tracks，保留 surface lease；beginOpen 再清 applied |
| P1 | reset/stop 仍绕过迟到 seek | `recreateBeforeNextOpen`：reset/stop 遇 seeking 置位；下次 open/resetForNewSource 强制重建；release 失败恢复 player 并阻断切源 |
| P2 | replay 越过 pause | replayVerified 捕获并检查 playIntentSeq；stop/reset/openItem 自增 |
| P2 | 页面强写目标位置 | 删除 skip/undo 的 position/slider 强写，使用引擎 snapshot |
| P2 | 旧实例 release 失败仍新建 | 恢复旧 player 并抛错，阻断切源/owned source 释放 |

### 2.9 第九轮（high）：FAIL，2 × P1 + 3 × P2

| 严重度 | 问题 | 处理 |
|---|---|---|
| P1 | release 失败丢失重建标记 | 先置 recreateBeforeNextOpen=true；成功 release 后才清；失败保持 flag/seeking=true、恢复 player，禁止 seek |
| P1 | 切源失败仍关闭旧 fd | 页面 catch 保留 libraryOpened=previousLibrary，由 dispose/成功切换关闭 |
| P2 | replay intent 未覆盖队列执行 | cancelled=isCancelled‖intent 不匹配，传入 seek0/playVerified/最终 seek |
| P2 | openItem 未递增 intent | 入队前 playIntentSeq++ |
| P2 | beginOpen surfaceApplied 未最终清零 | beginOpen 显式 surfaceApplied=false |

### 2.10 第十轮（high）：FAIL，2 × P1 + 1 × P2

| 严重度 | 问题 | 处理 |
|---|---|---|
| P1 | release 失败后旧媒体事件归到新条目；迟到 seekDone 清 seeking | 新增独立 `seekFaulted`（迟到 seekDone 不清除），isSeekPending/seekExact 阻塞；controller.openItem 失败回滚 currentItemValue/index |
| P1 | dispose release 再失败仍关闭 fd | teardown 失败保留 player 并抛出，不释放 owned source；页面 release catch 不再 closeLibraryFile |
| P2 | 连续切源遗漏旧 fd 关闭 | 保留为残余：页面 libraryOpened 统一所有权重构未完成 |

### 2.11 第十一轮（high）：FAIL，2 × P1 + 3 × P2

| 严重度 | 问题 | 处理 |
|---|---|---|
| P1 | 无条件回滚 identity，未区分失败阶段；旧源 reset/新源 resolve 失败后 controller 回滚 A，但 engine currentSpec/错误 snapshot 属于 B | 未闭合，OPEN |
| P1 | 普通切源复用 AVPlayer 时，A 的迟到 TIME/PAUSED/ENDED 在 reset 期间仍可能归到 B | 未闭合，OPEN |
| P2 | `openItemAt` previousIndex 捕获过晚 | 残余 |
| P2 | teardown 失败资源无受控重试出口 | 残余（资源已保留，进程退出回收） |
| P2 | 连续切源 fd 所有权 | 残余 |

## 3. 第 12–19 轮（收敛过程，7 次复核；第 15 轮为修复检查点，未单独送审）

> 第 12–19 轮中的 7 次复核仍为 Codex（gpt-6.1-sol，high）只读静态审查；未修改仓库、未运行构建或设备命令。

| 复核次 | 结论 | P1 | P2 | 处理 |
|---|---|---|---|---|
| 12 | FAIL | 3 | 0 | 早期失败无 ERROR 收口；B 身份携带 A 的 positionMs/duration；旧 prepare 拒绝穿透。→ `failOpenAttempt` 全 open 任务 try/catch；`markSourceTransition`/`resetForNewSource` 同步清播放字段；prepare 代次校验 |
| 13 | FAIL | 3 | 0 | 旧字幕添加拒绝发 ERROR；表面恢复定时器重开 A；旧 initialized 无条件解除 transition。→ 字幕代次/transition 校验；恢复定时器 intent 校验；`initializedIntent` 只在赋源前置位 |
| 14 | FAIL | 2 | 2 | `activeOpenIntent` 提前更新；已启动后被取代的 open 失败仍取消 B 的 wantsPlay；initialized 后 prepared 前失败丢续播目标；ERROR 强制保存写 0。→ await 后复查 intent；`failOpenAttempt(err,intent)`；progressSeen/未开始 0 保存保护 |
| 16 | FAIL | 1 | 2 | 被取代的 open 在 await 后仍进入 beginOpen/赋源；表面恢复绕过 controller 导致 progressSeen 不重置；initialized 后失败仍写 0。→ 每个 await 复查 intent；引擎暴露 requestedStart；PREPARING 重置 progress；显式续播目标 |
| 17 | FAIL | 2 | 2 | 旧 prepare 拒绝在 B mark 后仍以 A generation 发 ERROR；正常 resolve 漏 `ownedResolved=resolved`；恢复目标下降被 max 拉回；失败 seek 提前置 seekIntent。→ promise catch 增加 transition/intent 校验；恢复所有权；retry 读引擎 intent；seek 成功后才置标志 |
| 18 | FAIL | 1 | 2 | stop/reset 成功后复用旧 AVPlayer，迟到 TIME/PAUSED/ENDED 仍可污染 B；恢复目标为 0 时 retry 回落旧续播；teardown 无重试。→ **每次切源重建 AVPlayer** + stop/reset 也置 recreateBeforeNextOpen；openItem 显式 start override；teardown 仍为残余 |
| 19 | **PASS** | **0** | 2 | stop/reset 复用缺口、显式 0 目标均已闭合；未发现新 P0/P1。残余：teardown release 失败无受控重试；连续切源失败→成功可延迟关闭旧库 fd |

## 4. 结论

- 代码复核：第 19 轮 **PASS**，无 P0/P1；2 项 P2 残余（teardown release 失败无重试出口、连续切源失败→成功可延迟关闭旧库 fd）。
- 关键不变量：一次 open 一个 AVPlayer。首次打开可复用空闲实例；切源、stop/reset 后、release 失败重试均重建；旧实例回调因 `player !== p` 失效。
- 媒体身份：controller 失败不回滚；engine `currentSpec` 在打开意图处提交；`sourceTransitioning`/`sourcePhase`/`initializedIntent`/`openIntentSeq` 共同阻止旧 initialized、旧原生 error、旧 Promise continuation 归到新源。
- 续播：显式 start override 区分“目标 0”和“未指定”；transition/未产生 TIME 的 0 不覆盖已有续播记录。
- 最终源码清单 `cf90f4acdc843f77246a6c0e0fe3a10b4a57b5597672be0d016643dc12ea56ba`；最终 unsigned HAP `a52477c8631d4f024e1d5c58a024e6ec49ce81b82fd641777ac3d9214de47e90`（9,055,859 B）。
- **最终 HAP 未签名、未安装**：`OHOS_SIGN_KEYSTORE_PWD` 不可用（用户明确没有），因此第 12 轮之后的引擎重构没有设备回归；历史截图分属多次安装，签名包 `4ea51c5f` 留存撤销结果。`TC-P12-001` 待同构建验收。[截图与安装归属](M2-skip.md#3-历史设备截图与安装归属)
