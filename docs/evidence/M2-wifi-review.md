# L-18 Wi-Fi 传输独立复核记录

> 复核方：Codex（gpt-6.1-sol；前三轮 xhigh，第四轮 high），只读静态审查；未修改仓库、未运行构建或设备命令。
> 复核对象：`features/wifi/WifiTransferService.ets`、`pages/WifiTransferPage.ets`、`SettingsPage.ets` 入口、`ImportService.ets` 的 `importPaths`、`module.json5`、`wifi_*` 文案。
> 最终结论（第四轮）：**PASS_WITH_NOTES（E 级；无 P0/P1）；D 未验收**。

## 1. 时间线

| 轮次 | 代码指纹 | 结论 | 主要问题 |
|---|---|---|---|
| 1 | 9f2a27e9 | **FAIL** | 3 × P1、9 × P2 |
| 2 | fdd8c9fa | **FAIL** | 1 × P1、5 × P2（部分修复未闭合） |
| 3 | 5b3cbc2d | **FAIL**（无 P0/P1） | 2 × P2（网络监听回滚/会话身份） |
| 4 | 414a8c4d | **PASS_WITH_NOTES** | 无 P0/P1；2 个 P2 关闭，保留说明 |

## 2. 第一轮（FAIL）

P1：

1. 离页停服无法取消尚未完成的 `start()`（server 尚未赋值，启动后仍 running）。
2. 上传准备阶段断开遗留 `.part`/fd，`uploadActive` 卡死。
3. 导入失败/取消/忙时仍删除收件箱原文件。

P2：重复头/宽松 `Content-Length`/GET 未检查禁止头；同批正文计入 16KB 头大小；无网络变化停服；日志打印 path/文件名；绝对路径/`..` 被改写接受；名称按字符而非 UTF-8 字节限制；上传完成不 notify；`conn.close()` Promise 丢弃；finalize 磁盘满回 500；`on('connect')` 注册顺序与 API 文档相反。

## 3. 第二轮（FAIL）

- 启动取消仍存在窗口：`start()` 在 `await stop()` 之后读取 generation，紧接的 stop/并发 start 可使取消失效。
- 已取消启动仍可覆盖新服务端口（listen 后先写 `this.port` 再检查）。
- 旧上传清理会释放新上传的锁（全局布尔锁无所有者）。
- 空值禁止头绕过；网络保护未闭合（register 失败仍 running、注销失败丢引用、地址变化未覆盖）；ImportService 其他日志仍打印子项名称/message；其余 P2 已落实。

## 4. 第三轮（FAIL，无 P0/P1）

- P2：`register()` 同步抛错后仍继续 running（只清引用）。
- P2：旧 `verifyNetwork`/register 回调可停止重启后的新服务（无会话身份）。

同时确认：生命周期队列无自等待死锁；端口字段在取消检查后才提交；上传 owner 锁、重复头、严格 CL、CRLF 顺序、路径拒绝、UTF-8 180B、`notifyInbox`、`close().catch`、finalize 507、日志去敏均通过。

## 5. 第四轮（PASS_WITH_NOTES）

修复：网络监听前 `sessionId++` 并捕获 session；register 异步失败仅在会话匹配时停服；同步注册失败 `await doStop()` 后抛错回滚；`verifyNetwork(session)` await 前后检查；`doStop()` 入口使旧会话失效。

复核结论：两个 P2 关闭，无新增 P0/P1。保留说明：register 同步失败时局部 NetConnection 可能已有部分监听但无法 unregister（无法确认监听对象完整释放）；连接 `close()` 未等待，底层关闭成功需 D 级验收。

## 6. 结论

L-18 代码以 PASS_WITH_NOTES（E 级）关闭，无 P0/P1；D 仍未验收，不能据此宣称 Wi-Fi 传输可用。
