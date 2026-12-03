# X-04 播放列表锁事务前置验证

2026-11-25，隔离 V2 在宿主 SQLite 文件上验证播放列表锁事务，ArkData 与 Asset 的平台接口使用替身。v4 形态样本经现有媒体库解析器读取，保留中文、标点及共享条目的顺序。V1 原有十项通过，扩展到同一组十六项时通过十一项，V2 通过全部十六项。独立复跑得到相同结果。 [v4 样本与两版宿主结果](artifacts/x04-playlist-lock-transaction-v2/host-results.json) · [源文件及原始证据散列](artifacts/x04-playlist-lock-transaction-v2/verification.json)

V2 在读取验证数据及提交启用时复查会话。授权失效时，SQL 事务回滚，结果未定的保护保留占位。重开仓库时，已确认的解除和删除按原操作继续结算，待启用的保护只检查 Asset 属性。设备上的 ArkData 与 Asset 冷启动恢复待验。

## 官方 SDK 编译

SDK 26.0.0.105 的常规产出与 `ed3cd4a8` 同阶段的对应模式对照包具有逐字相同的 ABC，产物中未包含两项 X04 模块。隔离构建在 `EntryAbility` 增加一个私有方法及其导入来验证编译。反汇编确认该方法没有调用方，两个 X04 类及 ArkData、Asset 导入均编进 ABC。 [常规对照和编译验证](artifacts/x04-playlist-lock-transaction-v2/sdk-proof.json)

| 编译验证包 | 未签名 HAP SHA-256 | 字节 |
| --- | --- | ---: |
| Debug | `f6a15601997be3fdad734b117b832268546ffaeda6af7ec4fba5f4ce1f5a0d63` | 24,718,384 |
| Release | `30dd9ac4b97cb9af1fb29205e7b6f2546d0b7cfa7108bcf26ba2c1e69054877f` | 16,253,750 |

两包的路由配置和六项权限与对照一致，HLS 开关关闭。Release 的 12 个双 ABI ELF 与对照逐字相同，且沿用无 Debug 探针的构建。未签名产物未装机。构建收尾清理可再生文件 3,829 项与六处私有链接，回收 312,293,138 字节。 [产物和清理回执](artifacts/x04-playlist-lock-transaction-v2/sdk-proof.json)

生产迁移、锁策略界面、播放队列及备份恢复仍待验。 [归档 SHA-256](artifacts/x04-playlist-lock-transaction-v2/SHA256SUMS.txt)

## 播放列表迁移候选 V2

基于 `2848d87b` 的迁移候选通过 17 项宿主回归，另有原锁事务 16 项通过。官方 SDK 26.0.0.105 的未签名 Debug `e25156a1` 和 Release `a17619f5` 均包含迁移和只读恢复代码。从 ABC 核对迁移准备默认关闭，普通启动仍从 JSON 读取。显式准备时，旧 JSON 未确认或已有接管标记的路径只读打开已有库，在建表之前返回，并用一条 SELECT 一并读取导入标记和未锁定列表。构建目录清理回收 310,956,273 字节。 [宿主、两包与清理回执](artifacts/x04-playlist-migration-and-probe-20261125/migration-build.json)

## 独立探针加锁与冷启

M0 API 26 的独立签名探针 `f869d319` 首轮导入 v4 样本后，采集器未找到确认控件。另一次全新安装在窗口 28 核到确认控件为 Text。PID 3110 导入两个样本列表并加锁，取得占位和 Asset 属性存在回执。结束原进程后，PID 3249 冷启再次读到相同的受保护状态。 [实际确认、加锁与冷启](artifacts/x04-playlist-migration-and-probe-20261125/platform-probe.json)

在 PID 3249 确认解除后，探针回报 `stage=apply result=failed code=0`。该回执中的保护状态和 Asset 属性采自解除前，解除失败的原因和解除后的状态待核。本轮仅卸载探针并清退自有临时文件。`5d420a67` 主包的只读元数据对账一致，21:59:04.587 核到 M0 停机。生产迁移、界面、播放队列及备份恢复仍待验证。 [两轮设备和构建原件散列](artifacts/x04-playlist-migration-and-probe-20261125/verification.json) · [增补归档 SHA-256](artifacts/x04-playlist-migration-and-probe-20261125/SHA256SUMS.txt)

## V3 解除失败与 V4 设备复验

V3 `8593c7cc` 在 PID 3225 确认解除保护后，准备事务提交，Asset SDK 删除返回 401，随后跳过结算。诊断在操作后实际读到 `unlocking` 和 Asset 属性仍存在。 [V3 事务、SDK 返回与操作后读回](artifacts/x04-playlist-lock-probe-v4-de60104f/device-observations.json)

2026-11-26，V4 `de60104f` 在一次新安装中经普通界面导入 v4 样本并加锁，PID 3072 的保护状态在 PID 3410 冷启后仍可读取。确认解除后，准备和结算事务均提交，期间唯一一次 SDK 删除返回 0。当次读回复核两个列表及成员顺序，策略和占位均为零，对应 Asset 已不存在。PID 3494 再次冷启读到公开列表和零策略，该次查询未读取旧 Asset。 [V4 确认、删除、读回与冷启](artifacts/x04-playlist-lock-probe-v4-de60104f/device-observations.json)

V4 保留归属属性核对，SDK 删除仅提交已核对的别名。两种构建各对照 154 个函数，ABC 只有删除实参的一条指令变化，Debug 还更新了源码映射。V3 的具体参数拒绝条件仍待确认。 [源码、签包与 ABC 差异](artifacts/x04-playlist-lock-probe-v4-de60104f/compiled-delta.json)

两轮均卸载探针并清退自有临时文件，主包 `5d420a67` 的只读元数据对账一致。V4 于 00:26:20.556 核到 M0 停机，其他会话和转发记录一致，构建阶段已清退 19,909,030 字节。生产迁移、锁界面、播放队列和备份恢复仍待验。 [原始证据散列](artifacts/x04-playlist-lock-probe-v4-de60104f/verification.json) · [增补归档 SHA-256](artifacts/x04-playlist-lock-probe-v4-de60104f/SHA256SUMS.txt)

## 播放队列来源记录

首轮签名探针 `3afcaf55` 确认 v1 正文一致且文件已被替换。第 3 步只接受缺属性的错误码，实际返回的读源状态不满足该断言，记为 `pass=0 stage=4 code=0`。2026-11-26，隔离探针 V2 `778a7981` 在 M0 通过四步。PID 3055 写入带来源标记的 v1 队列，PID 3199 冷启后仍能读取标记。经确认按旧版实现写回相同正文后，v1 正文校验通过，文件已被替换，平台读回的来源属性为空字符串，最后清除探针队列。 [首轮设备日志](artifacts/x04-queue-origin-778a7981/probe-v1-hilog.log) · [V2 设备日志](artifacts/x04-queue-origin-778a7981/probe-v2-hilog.log)

两轮均卸载隔离探针并清退自有临时数据，主包 `5d420a67` 的只读安装元数据前后一致。V2 于 00:46:24.793 核到 M0 停机，自有监听已关闭，其他会话和转发记录一致。 [签包、设备和清退回执](artifacts/x04-queue-origin-778a7981/verification.json)

待合入的应用候选 V3 通过 35 项宿主回归，覆盖旧版读写兼容、P11 完成策略及普通播放交接。官方 SDK 26.0.0.105 的未签名 Debug `70e1d4bb` 和 Release `17b02d9f` 均编入队列来源读写与播放交接代码，原队列正文保留 v1 的六个字段，来源标记单独保存在文件扩展属性中。主树合入和正式应用签名包的普通入口冒烟待验。 [候选源码、构建及宿主回执](artifacts/x04-queue-origin-778a7981/verification.json) · [归档 SHA-256](artifacts/x04-queue-origin-778a7981/SHA256SUMS.txt)

## 受保护播放列表的读取授权

2026-11-26，隔离候选 `d7458e30` 通过 13 项读取授权测试和 19 项迁移、事务及别名删除兼容测试。宿主使用合成记录、SQLite 和 Node PBKDF2，并以替身模拟系统接口。应用 PIN 仍按记录中保存的旧迭代参数核验。 [读取授权测试](artifacts/x04-playlist-read-grant-d7458e30/protected-read-host.tap) · [兼容测试](artifacts/x04-playlist-read-grant-d7458e30/compatibility-host.tap)

官方 SDK 26.0.0.105 产出的未签名 Debug `434211c0` 和 Release `ef3765c5` 各通过 28 项读取授权的 ABC 指令检查。候选将授权绑定到已生效的列表策略、发起窗口和当前前台会话，期限为启动单调时钟上的五分钟。读取事务重查策略，只读取指定列表的标题和有序成员，返回前再次检查授权。两包的受保护读取方法尚未接入普通界面，应用默认仍从 JSON 加载媒体库。 [源码、构建及清理回执](artifacts/x04-playlist-read-grant-d7458e30/verification.json) · [归档 SHA-256](artifacts/x04-playlist-read-grant-d7458e30/SHA256SUMS.txt)

V4 设备记录覆盖经归属核对后的按别名解除保护。设备上的 Asset `ALL` 查询、系统 KDF 和受保护列表读取仍待验证。创建列表 PIN、错误尝试退避和窗口生命周期界面也待验。 [V4 解除保护设备记录](artifacts/x04-playlist-lock-probe-v4-de60104f/device-observations.json)

## 从媒体库冷启恢复保留队列

2026-11-26，M0 模拟器保留原数据安装签名候选 `1258bb59`。在原设置关闭保留队列的情况下，测试创建只含一个合成样片的播放列表 A，开启保留队列并从列表播放。PID 4178 播放到 1,053 ms 后强制停止。PID 5877 冷启进入媒体库，界面显示「已保留 1 项」，点击前的同进程日志未见打开播放源、首帧或进入播放状态。 [冷启界面与操作前日志](artifacts/x04-retained-queue-cold-1258bb59/cold-library-view.json)

点击「播放保留的队列」后，Engine A 通过 FD 打开 75 秒样片，收到 320×180 的准备结果、首帧回调和 playing 状态，进度推进到 1,091 ms。本轮覆盖普通媒体库入口。内部来源属性的读写由前述独立 FileKit 探针及宿主回归核对。 [点击后的播放日志](artifacts/x04-retained-queue-cold-1258bb59/cold-play-native.json) · [来源属性复验](artifacts/x04-queue-origin-778a7981/verification.json)

本轮创建的播放列表、样片行和临时文件已清理。保留数据重装原包 `5d420a67` 后，媒体库为 4 项媒体和 7 个列表，保持仅本地，保留队列已关闭。M0 于 01:45:36.432 停机，其他会话和转发记录一致。 [签包关联、设备与恢复回执](artifacts/x04-retained-queue-cold-1258bb59/verification.json) · [归档 SHA-256](artifacts/x04-retained-queue-cold-1258bb59/SHA256SUMS.txt)

## 隔离探针原生读取复验

2026-11-26，隔离签名探针 `e7d07c0b` 在 M0 以系统 KDF 准备合成保护记录，PID 3087 的准备结果为 0。PID 3423 冷启后，受保护列表读取被拒，公开列表仍可见。使用掩码输入并确认后，Asset `ATTRIBUTES` 查到记录，`ALL` 返回 0 和一条记录，归属及合成材料核对一致，系统 KDF 返回 0。探针读到所选受保护列表的预期标题及有序成员，公开列表保持可见。同一前台会话内再次读取通过。 [设备分阶段回执](artifacts/x04-native-protected-read-e7d07c0b/native-observations.json)

经普通 Home 操作离开并在同一 PID 返回后，受保护读取再次被拒，公开列表仍可见。此轮复验覆盖隔离探针的原生调用和切换前后台，五分钟到期、错误尝试退避及生产界面接线仍待验。 [签包与原始证据散列](artifacts/x04-native-protected-read-e7d07c0b/verification.json)

本轮卸载探针并清退自有临时文件。主包 `5d420a67` 的只读安装元数据前后一致。M0 于 02:09:22.276 停机，其他会话和转发记录一致。 [清退回执](artifacts/x04-native-protected-read-e7d07c0b/verification.json) · [归档 SHA-256](artifacts/x04-native-protected-read-e7d07c0b/SHA256SUMS.txt)

## 授权编辑与 PIN 重试组合验证

2026-11-26，基于 `3b6ae9cd` 的隔离候选 `5618894d` 通过五组宿主复跑。重试 22 项、旧契约兼容 19 项、编辑 12 项、读取 13 项和组合用例 1 项均通过。组合用例使用 SQLite 和平台替身。重试等待期拦住新 PIN 核验，同一窗口的现有授权仍可在原期限内完成确认后的编辑。用例同时核对恢复 ID 读取、仅含公开列表的快照，以及重开仓库后的编辑结果和等待状态。 [组合用例日志](artifacts/x04-scoped-operations-5618894d/host-combination.tap)

官方 SDK 26.0.0.105 产出的未签名 Debug `fe92d4d0` 和 Release `82e4e100` 各通过 48 项相关 ABC 指令检查。媒体库默认走 JSON 初始化，普通界面接线待验。之前的 `e7d07c0b` 设备证据覆盖隔离原生读取与系统 KDF。新组合在设备上的读、改、等待、重启持久性及整库恢复仍待验。构建收尾已清理 311,253,252 字节可再生文件。 [隔离原生读取](#隔离探针原生读取复验) · [源码、构建及清理回执](artifacts/x04-scoped-operations-5618894d/verification.json) · [归档 SHA-256](artifacts/x04-scoped-operations-5618894d/SHA256SUMS.txt)

## 播放列表 PIN 设置

2026-11-26，隔离候选 `58c5dcd1` 合并了设置列表 PIN、重试和授权编辑。组合宿主通过 12 项，重复确认通过 2 项。对同一次设置先后提交两次确认时，第一次完成设置，第二次返回冲突，最终策略仍生效。宿主记录一次 Asset 添加、零次额外查询和零次删除。合成测试使用 SQLite 和系统接口替身。 [组合用例](artifacts/x04-playlist-pin-enrollment-58c5dcd1/host-combined.tap) · [重复确认](artifacts/x04-playlist-pin-enrollment-58c5dcd1/host-repeat-confirmation.tap)

官方 SDK 26.0.0.105 产出的未签名 Debug `7fbf8ddf` 和 Release `ec3f5319` 各通过 60 项字节码检查，覆盖设置时的事务复查、旧校验记录兼容和系统 KDF 调用。普通界面接线与当前组合的设备验证待验。构建收尾清理了 311,418,170 字节可重建文件。 [源码与构建回执](artifacts/x04-playlist-pin-enrollment-58c5dcd1/verification.json) · [归档散列](artifacts/x04-playlist-pin-enrollment-58c5dcd1/SHA256SUMS.txt)

## PIN 设置、授权和编辑的原生复验

独立签名探针 `eeaafaaa` 在 M0 模拟器完成 7 项检查。第一个进程通过掩码输入设置合成 PIN。冷启后，受保护列表在授权前拒绝读取，正确 PIN 可授权读取，随后确认编辑。再次冷启仍需授权，授权后读回已保存的编辑。通过系统 Home 离开并返回同一进程后，读取再度被拒绝。 [原生步骤与结果](artifacts/x04-native-enrollment-eeaafaaa/native-observations.json)

探针逐字节复用候选的播放列表仓库、校验记录和隐私生命周期模块，模型依赖使用单独摘录。此次覆盖探针的普通可见操作，主应用界面接线与真机验收待完成。探针已卸载，清理了自有临时文件，主应用安装元数据和默认网络与测试前一致。命名模拟器已停止。 [构建与设备回执](artifacts/x04-native-enrollment-eeaafaaa/verification.json) · [归档散列](artifacts/x04-native-enrollment-eeaafaaa/SHA256SUMS.txt)

## 删除媒体后的列表结算

隔离候选 `58ac53e1` 将媒体库删除入口与冷启恢复接入列表事务。宿主通过 11 项入口检查和 17 项迁移回归。删除操作需确认媒体库主文件内容和 SQLite 事务均已提交，才公开变更后的列表。主文件损坏或缺失时保留待结算记录和备份文件。 [入口回归与构建回执](artifacts/x04-media-removal-entry-58ac53e1/verification.json)

DevEco SDK 26.0.0.105 产出的未签名 Debug `9ee55a8e` 和 Release `3302e7b4` 各通过 13 项字节码检查。此候选的迁移开关默认关闭。导入、备份恢复、普通列表修改的接线，以及冷启后的遗留媒体清理继续待验。构建收尾清理 312,171,277 字节可重建文件。 [验收范围与清理回执](artifacts/x04-media-removal-entry-58ac53e1/verification.json)

## 导入已有媒体和 HTTPS 条目

隔离候选 `f9653328` 通过 17 项入口回归和 17 项迁移回归。已有媒体直接在 RDB 创建列表。新增 HTTPS 条目经持久化意图协调媒体库主文件和 RDB，冷启按主文件内容结算，保留仍被引用的凭据。官方未签名 Debug `7f371b4c` 和 Release `1608df60` 各通过 23 项字节码检查。主应用默认继续使用 JSON，隔离入口的设备验证待执行。构建收尾清理了 312,356,321 字节可重建文件。 [源码、构建与清理回执](artifacts/x04-linked-import-f9653328/verification.json)

独立签名探针 `fed3b92d` 随后在 M0 完成 4 项设备检查。两个列表冷启后读回，删除本地媒体时同步移除两张列表中的成员和实际媒体文件。再次冷启保留 HTTPS 条目及其合成 Asset Store 记录。探针复用了候选的 12 个生产模块。实际 HTTPS 播放和异常中断仍待设备验证。 [原生复验](artifacts/x04-linked-import-native-fed3b92d/verification.json)

## 普通列表操作与备份恢复组合

隔离候选 `71f9ebf4` 合并普通列表编辑、媒体删除、导入和备份恢复。独立复审修复了空媒体库恢复列表失败、仅恢复设置时因主文件回执丢失而回滚设置的问题。80 次宿主检查覆盖 62 个独立用例。Debug `d1f1a823` 和干净 Release `45736c2f` 均通过 DevEco 编译及各 45 项字节码检查。默认启动仍使用 JSON。历史列表迁移、普通界面的加锁和设备验证待完成。 [源码与构建核验](artifacts/x04-public-backup-compose-71f9ebf4/verification.json)

## 媒体库界面加锁复验

独立应用 `e9e27470` 在 M0 的媒体库界面通过 7 项检查。用户新建两张列表，加入视频并设置 PIN，受保护列表随即隐藏标题和成员。冷启后错误 PIN 被拒绝，正确 PIN 可查看原列表与成员。用户明确解除锁后，再次冷启可直接读取该视频。测试应用已卸载，原主应用安装记录一致。 [界面验收回执](artifacts/x04-library-lock-m0-e9e27470/verification.json)

迁移后使用旧版回滚会读到空的 JSON 列表。回滚兼容性需要在识别迁移标记、继续读取 RDB 的构建上单独验证。测试应用的启用设置仅用于上述独立验收。

## 歌单迁移兼容复验

合入后的主工程签名调试包 `93d6e76d` 在 M0 保留数据安装并冷启动，界面与本地 JSON 均读到 4 项媒体和 7 张列表，应用保持仅本地。旧库未生成迁移标记。测试后恢复原包并停止模拟器。 [主工程冷启动回执](artifacts/x04-current-main-93d6e76d/verification.json)

独立签名候选 `8da62b27` 在 M0 通过设置启用的 4 项检查。取消后冷启动仍保留原 JSON。确认后迁移列表，设置页立即显示已启用，冷启动后仍可使用加锁入口。测试包已卸载，保留数据的主应用安装记录一致。正式发布仍待 G-E5 真机安全验收。 [启用流程回执](artifacts/x04-opt-in-m0-8da62b27/verification.json)

兼容版本 `32dec6a8` 对未迁移资料继续使用 JSON，对已迁移资料按标记读取 RDB。歌单锁界面默认关闭。API 26 模拟器使用同一个隔离测试包名执行保留安装。回到兼容版本并冷启动后，公开歌单仍可读取和编辑，受保护歌单保持隐藏。重新启用后，原 PIN 仍可打开受保护歌单，兼容版本中的公开歌单修改继续保留。旧版 `8dc00da4` 仅适用于迁移前的资料。生产启用和真机验收待完成。 [源文件、构建包与模拟器核对](artifacts/x04-playlist-adoption-compatible-20261126.json)
