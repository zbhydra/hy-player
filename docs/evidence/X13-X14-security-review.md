# X-13 / X-14 安全证据独立复核记录

> 复核方：Codex（gpt-6.1-sol；前三轮 xhigh，第四轮 high），只读静态审查；未修改仓库、未运行构建或设备命令。
> 复核对象：`docs/evidence/X13-X14-security.md` 与对照实现（WifiTransferService、BackupService、PlaylistFileService、PrivacyLockService、LibraryRepository、module.json5）。
> 最终结论（第四轮）：**E 子范围 PASS_WITH_NOTES**；X-13/X-14 整项仍 OPEN。

## 1. 时间线

| 轮次 | 结论 | 主要问题 |
|---|---|---|
| 1 | **FAIL** | 2 × P1（应用锁后台宽限绕过、prefs 读取失败关闭锁）+ 文书记录 P2 |
| 2 | **FAIL** | 1 × P1（verifierMissing 首次失败后永不清除）+ 2 × P2 |
| 3 | **FAIL（无 P0/P1）** | 1 × P2（setPin 派生期间后台仍会解锁） |
| 4 | **PASS_WITH_NOTES** | 无 P0/P1；范围/门禁声明成立 |

## 2. 第一轮 findings 与处理

| 严重度 | 问题 | 处理 |
|---|---|---|
| P1 | `onForeground` 在“锁定时进入后台”30s 内返回直接 `sessionUnlocked=true` | 新增 `unlockedBeforeBackground`；仅进入后台前已解锁才允许宽限；冷启动/恢复后清零 |
| P1 | `initSync` prefs 读取异常时 `enabled=false`（fail-open） | 改为 `enabled=true/verifierMissing=true`（fail-closed） |
| P2 | 结论扩大范围（未复核代理/DLNA/投屏/凭据） | 改为 E 子范围；明确未复核面与 X-13/X-14 整项 OPEN |
| P2 | SEC-LOG-01 缺可追溯证据 | 改为“证据待补，不构成 PASS” |
| P2 | 六出口设备 PASS 超出引用 | 改为媒体库/备份 E 证据、其余静态复核 |
| P2 | 文件名“拒绝控制字符”与实现不符 | 改为“含 /、\、.. 拒绝；控制字符删除、超长截断” |
| P2 | 漏记明文/会话内重放边界 | 增加明文 HTTP、token 会话内可重放说明 |

## 3. 第二轮 findings 与处理

| 严重度 | 问题 | 处理 |
|---|---|---|
| P1 | 成功后不重算 `verifierMissing`，正确 PIN 永远 ERROR | 成功读取后按 `enabled && salt/verifier 缺失` 重算 |
| P2 | verifyPin 派生期间后台后仍解锁 | 新增 `lockGeneration`；onBackground 递增；verifyPin await 后校验 |
| P2 | `lockNow` 不清宽限标记 | lockNow 递增 generation、清 `unlockedBeforeBackground` |

## 4. 第三轮 findings 与处理

| 严重度 | 问题 | 处理 |
|---|---|---|
| P2 | `setPin` 派生期间后台仍会 `sessionUnlocked=true`；`onBackground` 在 enabled=false 时不递增 | setPin 派生前捕获 generation、写状态前校验；onBackground 无条件递增；新增 `pin_interrupted` 文案 |

## 5. 第四轮结论（原文要点）

- generation 保护成立：setPin/changePin 均在写状态前校验；onBackground 覆盖首次设置场景。
- 首次设置期间短暂后台导致失败可接受（未生效，需前台重试），已映射错误提示。
- fail-closed 边界已明确：prefs 持续不可读时即使 PIN 正确也无法解锁，恢复依赖后续成功初始化/进程重启。
- E 子范围 PASS_WITH_NOTES 与 X-13/X-14 整项 OPEN 不冲突；D/门禁仍 OPEN。

## 6. 残余

- D 级渗透/真实 LAN/第二客户端/供应链未执行，X-13/X-14 整项保持 OPEN。
- 代理、DLNA、投屏、Asset Store 凭据未在本轮逐项复核。
- 日志样本 grep 未归档，SEC-LOG-01 仍为“证据待补”。
- 旧 PIN 验证阶段被后台中断仍映射为 `pin_wrong`（提示精度 P2）。
