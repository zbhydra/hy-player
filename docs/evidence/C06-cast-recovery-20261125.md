# C-06 投屏失败回滚候选 V2

2026-11-25，C-06 V2 完成隔离宿主测试和官方 SDK 26.0.0.105 的 Debug、Release 构建。候选以主工程的 2,071 项输入为基线，替换四项并新增一项，共 2,072 项。恢复代码仍在独立候选。 [构建输入回执](artifacts/c06-cast-recovery-v2-b50e6968/source-receipt.json) · [源和包核对](artifacts/c06-cast-recovery-v2-b50e6968/archive-check.json)

## 宿主回归

普通本机播放前置 5/5，普通播放路由下的投屏恢复测试 17/17。测试以生产播放路径代码配合 SDK 和接收端替身运行。V1 原有两项失败在 V2 通过。远端 `Start` 未答复时，超时关闭本轮媒体授权并释放控制器，仍阻止本机自动播放。迟到的 `Start` 返回后才核对并停止对应的远端目标。 [本机前置](artifacts/c06-cast-recovery-v2-b50e6968/host-local.log) · [V1 失败](artifacts/c06-cast-recovery-v2-b50e6968/host-v1-red.log) · [V2 回归](artifacts/c06-cast-recovery-v2-b50e6968/host-v2.log)

普通 AVSession `STOP` 等已提交的本机回滚 `Play` 结算后再发出，终态为停止。关闭可在等待期间释放原播放器和 FD，换源后旧停止指令失效。独立重跑得到相同用例结果。回滚超时用例记录的返回值由原轮 `deferred` 变为重跑 `failed`，两轮均只有一次本机 Stop，且在 Play 结算后执行。 [重跑及原轮记录](artifacts/c06-cast-recovery-v2-b50e6968/archive-check.json)

## 未签名构建产物

| 构建 | HAP SHA-256 | 字节 |
| --- | --- | ---: |
| Debug | `b50e69683ede39006b471a11fd137ccd502842fc0ab1a20efc9d37e0e6095df1` | 24,674,623 |
| Release | `5ac34fca8fca2fbc0d4c4461164d322981358080826f6a3bd2adcfeaf231cfba` | 16,231,617 |

对照 G-24 V6 的同模式未签名包，两份 HAP 保留原页面路由、资源、六项权限，以及 arm64-v8a 和 x86_64 各六个原生库。Release 只有 `ets/modules.abc` 不同。Debug 另有 source map 及四个原生 ELF 的 GNU Build ID 变化。两份 ABC 均含 `CastRecovery` 和 `PlayerView` 的两个处理方法定义。反汇编核对未找到普通调用者、系统投屏入口调用或宿主替身。 [产物回执](artifacts/c06-cast-recovery-v2-b50e6968/build-receipt.json) · [ABC 与包成员核对](artifacts/c06-cast-recovery-v2-b50e6968/package-proof.json)

设备入口、接收端连接和实际故障回滚仍待 E/D 验收。构建目录已按回执清理 3,821 个可再生文件及 6 处私有链接，回收 310,162,016 字节。原 HAP、候选源和原始封条的复核路径见索引。 [清理回执](artifacts/c06-cast-recovery-v2-b50e6968/cleanup-proof.json) · [复核索引](artifacts/c06-cast-recovery-v2-b50e6968/archive-check.json) · [归档 SHA-256](artifacts/c06-cast-recovery-v2-b50e6968/SHA256SUMS.txt)

## 2026-11-26 当前主线基线的候选构建

从主线 b83c4308 重放隔离候选，111 项宿主用例通过。新的普通调试路径只读取已激活视频会话的系统输出，需要当前媒体、前台状态、联网同意和 SDK 能力。日志只记录类别计数与错误码。官方 SDK 生成 Debug 147bea48 和 Release 67923ed8。Release 的回调与观测函数仍在 ABC 内，调试条件使函数在读取系统能力和输出设备前返回。两个包的原生投屏适配器均未链接，接收端、媒体授权和设备回滚待验。已清理约 314 MB 构建缓存。[构建和证据范围](artifacts/c06-b83-sdk-67923ed8/verification.json)

## 普通播放的系统输出查询

独立签名包 c4275728 在 M0 以同一内置视频验证两种联网设置。两次均观测到首帧、播放状态和 AVSession 激活。仅本地模式无投屏诊断。选择允许联网后，空闲时无查询记录，实际播放时系统返回一个本机输出和零个远端输出。切换到后台并返回时使用同一进程，期间无新增查询。同一媒体的去重规则也适用。两轮均卸载试验包并核对原应用数据指纹一致。接收端选择和回滚待独立验收。[逐轮设备记录](artifacts/c06-output-query-c4275728/verification.json)

## C-05 和 C-12 本地文件授权候选

隔离候选 `0e1c58be` 将应用已打开的本地文件绑定到当前窗口、投屏尝试和媒体 ID。宿主独立重跑通过 53 项，覆盖有限范围读取、超时和撤销、停止确认、描述符关闭，以及本机暂停后撤权时阻止远端启动并恢复本机。SDK 已构建 Debug `69a97da5` 与 Release `76fd0613`。独立编译包核对了定位、读和关文件的字节码。授权模块尚待产品入口调用，局域网代理、真实接收端和真机仍待验。本轮清理 371 MB 可再生缓存。[补丁、测试和封存回执](artifacts/c05-c12-local-fd-0e1c58be/verification.json)

## C-05 和 C-12 本地媒体 HTTP 请求处理

隔离候选 `373d4cbe` 将独立随机令牌绑定到授权文件和当前投屏尝试，处理 HEAD、GET 和单段 Range。开放尾界的 Range 可以分成最多 8 MiB 的响应，响应头准确标记实际范围。独立重跑通过 68 项宿主检查。另在改变上层超时顺序后重跑 27 项，确认既有回滚用例允许两种调度结果，停止指令仍按相同顺序执行一次。SDK 编译、局域网监听、实际来源验证和接收端续拉待验。[请求处理与复验回执](artifacts/c05-c12-http-request-373d4cbe/verification.json)

候选 `0d1838a8` 补充已接受套接字的 HTTP 分帧、首部限制和响应发送，覆盖逐字节到达、异常正文长度、重复 Range 和写入中取消。独立宿主重跑通过 83 项。Debug `3c1c3a2b` 与 Release `6f531f9b` 构建成功，另用临时编译包核对真实 SDK 的消息、发送和关闭接口。产品接入仍需验证网卡和接收端绑定、全局连接额度及大文件长连接。[独立复验和构建](artifacts/c05-c12-http-connection-0d1838a8/verification.json)

候选 `95245756` 在响应中按已经确认的发送进度更新超时。以虚拟时钟复验，大文件完整 GET 在 80 秒结束并交付全部字节，停滞的文件读取或套接字发送在 30 秒关闭。独立重跑通过 85 项宿主检查，Debug `51a72184`、Release `6aa6cbf5` 和临时编译包均完成验证。实际局域网监听及接收端联调继续单独验收。[超时与构建回执](artifacts/c05-c12-http-progress-95245756/verification.json)

候选 `adcae053` 验证已知接收端地址时的局域网准入。它核对当前 Wi-Fi 或 Ethernet 的私有地址、监听端口以及每个已接受套接字的实际源地址。95 项独立宿主检查和 Debug、Release 构建通过。SDK 的 Cast+ 输出设备对象提供设备 ID 与能力，未提供可验证的接收端 IPv4。普通系统选择器按项目威胁模型继续接入会话令牌和局域网连接额度。真实接收端与网络切换的清退待验。[网卡、套接字及 SDK 审查](artifacts/c05-c12-lan-admission-adcae053/verification.json)

候选 `95965835` 将普通 Cast+ 的令牌绑定到同一个视频 AVSession 和已验证的当前输出设备。宿主复验覆盖 16 个保有套接字、4 个全局授权响应、对源地址和令牌限速，以及撤销同意或切换输出后关闭监听端点。同步验证了同一会话中持有被转发令牌仍可请求已授权媒体。平台监听与真实接收端待验。[普通 Cast+ 准入与额度](artifacts/c05-c12-standard-cast-policy-95965835/verification.json)
