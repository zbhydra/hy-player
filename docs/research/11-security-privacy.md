# 11 安全、隐私与权限

> 版本: v0.3（文档级修订；条件通过（文档级），未通过真机渗透/供应链/法务）
> 更新: 2026-11-10
> 证据门禁: G-E2/G-E5/G-T1/G-T2/G-T10 等仍为 OPEN，见 `docs/GATES.md`；未关闭前相关功能不得标“已完成/已验证”。
> 范围: X-01..X-12（权限矩阵、首次启动、隐私锁、Asset Store、日志、TLS/cleartext、LAN 代理、DLNA、SMB、许可证/CVE/SBOM、深链/分享）
> 不在本文: X-13/X-14 威胁模型与红队用例在 `93-security-threat-model.md`；构建细节在 `12-build-native.md`；投屏代理交互在 `09-cast-background-pip.md`。
> 证据基线: 本机 SDK `E:\Program Files\Huawei\DevEco Studio\sdk\default\openharmony`（API 26.0.0.105）与 `hms`；`toolchains\lib\PermissionDefinitions.json`；`toolchains\configcheck\configSchema_rich.json`；native `net_ssl_c.h`、`native_averrors.h`、`native_avsession_errors.h`。官方文档优先；社区/数据库结论在文中标注。

## 0. 结论摘要与硬门禁

- 本应用当前不需要任何 `user_grant` 危险权限。所需权限均为 `system_grant`：`INTERNET`、`GET_NETWORK_INFO`、`KEEP_BACKGROUND_RUNNING`、`FILE_ACCESS_PERSIST`、`ACCESS_BIOMETRIC`、`PRIVACY_WINDOW`，以及触觉功能启用时的 `VIBRATE`。`READ_IMAGEVIDEO`/`READ_AUDIO`/`WRITE_IMAGEVIDEO`/`READ_DOCUMENT`/`DISTRIBUTED_DATASYNC` 一律不申请。媒体文件只经系统 Picker 获取，照片/音频选择后复制进沙箱。
- `STORE_PERSISTENT_DATA` 的语义是“应用卸载后保留资产”（SDK `Tag.IS_PERSISTENT` 注释明确）。若申请，必须只对用户显式选择的“卸载后保留凭据”生效，并在 UI 明示；默认不申请、不设置 `IS_PERSISTENT`。这与 `README` 的“仅显式记住密码”不冲突，但需要把“记住密码”和“卸载后仍保留”拆成两个独立选项。
- 凭据只进 Asset Store Kit（`@ohos.security.asset`），密码/令牌不得进 preferences、RDB、URL、日志、崩溃转储。默认 `Accessibility.DEVICE_UNLOCKED`、`SyncType.NEVER`、`ReturnType.ATTRIBUTES` 做存在性检查，取明文时才 `ALL`。
- 明文 HTTP 默认禁止；仅对“用户显式确认的局域网源/投屏代理”开放，并在应用层做二次 allowlist。系统级 `cleartextTraffic` 是应用级开关，不能按运行时 LAN IP 精确放行；按 ADR-004，`domainSettings` 不能按 LAN IP/动态 IP 放行时，依赖明文 LAN HTTP 的功能明确不可用，**不退回全局明文**。这是一个必须记录的系统能力边界。
- 局域网代理的安全不变量：投屏 listener 绑定具体 LAN IP（禁止 `0.0.0.0`/`::`）、本地回环消费另开仅 bind `127.0.0.1` 的独立 listener、随机 128-bit token、只服务预登记 opaque ID、上游 URL 不在请求里出现、DNS 解析后 pin IP、拒绝重定向到非登记 origin、单 Range、并发/速率上限、结束即停、token 不落日志。
- DLNA 的 DIDL/SOAP 全部按不可信 XML 处理：拒绝 `DOCDECL` 与 `ENTITY_REFERENCE`，限制大小/深度/文本长度，`LOCATION` 必须通过 URL 与网段校验，SSDP 限速且只作为控制点。
- SMB 接入只允许 SMB2/3，要求签名并支持 seal。禁用匿名、guest、NTLMv1 和 SMB1，密码不得进入 `smb://` URL。K-38 已核对现行源码 pin 与上游修复。CVE-2025-57632 的回归与 ASan/UBSan PDU 验证待补，SMB 在 G-E2 关闭前保持禁用。[K-38 构建配置](12-build-native.md#k-38-libsmb2--libcurl-构建与-pin) · [G-E2 门禁](../GATES.md)
- FFmpeg 只允许 LGPL 配置，`--disable-gpl --disable-nonfree --disable-network`，动态 `.so` + 源码/构建脚本/重链接材料；libcurl 构建 pin 8.23.0（最低基线 8.19.0）并关闭未使用协议；SBOM 与 CVE 扫描进 CI 门禁。
- 深链/分享/open-with 的所有 `Want.uri` 与参数都按不可信输入处理：scheme/host 白名单、单次解码、路径不拼接、无凭据、无 DRM 导出、外源播放需确认。

## 1. 资产、信任边界与数据流

| 资产 | 存放 | 信任级别 | 泄露后果 | 约束 |
|---|---|---|---|---|
| SMB/WebDAV 密码、token | Asset Store | 系统可信 | 横向访问 NAS/服务器 | `DEVICE_UNLOCKED`、`SyncType.NEVER`、无日志 |
| PIN 校验值 | Asset Store（PBKDF2 verifier） | 系统可信 | 本地隐私库被打开 | 随机 salt、慢哈希、失败退避 |
| 播放 URL/headers | preferences/RDB（可脱敏） | 应用私有 | 内网地址/签名参数泄露 | query/userinfo 脱敏；headers 中的 Authorization 不入库 |
| 代理 token | 内存 + 会话表 | 应用私有 | LAN 内未授权拉流 | 128-bit、TTL、限速、随会话销毁 |
| DLNA 设备描述/DIDL | 内存/缓存 | 不可信 | XXE/SSRF/UI 欺骗 | 禁外部实体、LOCATION 校验、确认播放 |
| 日志/诊断包 | 沙箱 | 应用私有 | 路径/URL/用户名泄露 | `%{private}`、导出前二次脱敏 |
| 深链/分享参数 | Want/URI | 不可信 | 任意文件读/开放重定向/凭据注入 | 白名单、确认、无路径拼接 |

信任边界：
1. 应用沙箱内（可信，但仍需防注入与越权）。
2. 系统 Picker/Asset Store/UserAuth/AVSession（系统可信 UI，返回值仍需校验）。
3. 局域网（不可信：可被 ARP/SSDP/DNS 欺骗，代理和 DLNA 是主要攻击面）。
4. 远程服务器/CDN（不可信：TLS 之外仍要防恶意容器/字幕/XML）。
5. 投屏接收端（不可信：会看到 mediaUri，可能重放/转发 token）。
6. 其他应用（不可信：深链、分享、open-with 都可由任意应用构造）。

## 2. 权限矩阵

总表（来源：`toolchains\lib\PermissionDefinitions.json`，API 26 SDK）：

| 权限 | grantMode / level | since | provision / 设备 | 用途 | 决策 |
|---|---|---|---:|---|---|
| `ohos.permission.INTERNET` | system_grant / normal | 9 | true / 全设备 | HTTP(S)、SMB、RTSP、DLNA、代理 | 声明 |
| `ohos.permission.GET_NETWORK_INFO` | system_grant / normal | 8 | true / 全设备 | `getDefaultNet`、`getNetCapabilities`、LAN IP | 声明 |
| `ohos.permission.KEEP_BACKGROUND_RUNNING` | system_grant / normal | 8 | true / 全设备 | 后台音频连续任务 | 声明，按播放生命周期申请 |
| `ohos.permission.FILE_ACCESS_PERSIST` | system_grant / normal | 11 | true / 全设备 | 外部文件夹持久 URI | 仅“添加文件夹”用，媒体库仍复制沙箱 |
| `ohos.permission.STORE_PERSISTENT_DATA` | system_grant / normal | 11 | false / 全设备 | `asset.IS_PERSISTENT`（卸载后保留） | 默认不声明；如产品坚持则独立开关 |
| `ohos.permission.ACCESS_BIOMETRIC` | system_grant / normal | 6 | true / 生物识别设备 | `userAuth` 人脸/指纹 | 声明 |
| `ohos.permission.PRIVACY_WINDOW` | system_grant / normal | 9 | false / phone/tablet/2in1/tv/wearable/car | 锁屏/凭据页防截屏 | 声明 |
| `ohos.permission.VIBRATE` | system_grant / normal | 7 | true / phone/tablet/2in1/tv/wearable | `vibrator.startVibration`、`hapticFeedback`；G-19/90 §10.3/T-08 | 仅触觉功能启用时声明；用户可关；不支持设备 no-op |
| `ohos.permission.READ_IMAGEVIDEO` | user_grant / system_basic | 9 | true / 全设备 | 直接读相册 | 不申请 |
| `ohos.permission.READ_AUDIO` | user_grant / system_basic | 9 | true / 全设备 | 直接读音频库 | 不申请 |
| `ohos.permission.WRITE_IMAGEVIDEO` | user_grant / system_basic | 9 | true / 全设备 | 写相册 | 不申请 |
| `ohos.permission.READ_DOCUMENT` | user_grant / system_basic | 9 | true / 全设备 | 直接读文档目录 | 不申请 |
| `ohos.permission.DISTRIBUTED_DATASYNC` | user_grant / normal | 7 | true / 全设备 | 跨设备同步 | 不申请（M3 再评审） |
| `ohos.permission.ALLOW_COREDUMP` | system_grant / normal | 23 | false / 2in1 | 允许 coredump | 不申请 |

### X-01 权限矩阵与运行时权限引导

- **优先级 / 里程碑**: P0 · M1-C/M1.5
- **验收等级**: E（声明/引导/拒绝路径模拟器可验收）；后台连续任务与通知在真机 D 复核
- **用户行为**: 安装后不出现任何危险权限弹窗。首次使用网络源时，应用用自绘说明页解释“需要访问网络/局域网”，不调用系统权限框；首次后台音频时系统弹出通知授权，拒绝后仅前台播放并显示可恢复提示；首次“添加文件夹”时打开系统 Picker，选择动作本身即授权。任何拒绝都不得阻塞本地文件播放。
- **实现方案**: ArkTS `PermissionPolicy` 单一事实源，构建期与 `module.json5` 对账；运行期只对 `system_grant` 权限做能力探测，不对其调用 `requestPermissionsFromUser`。文件访问走 `DocumentViewPicker` / `PhotoViewPicker` / `AudioViewPicker`；只有用户显式“添加外部文件夹”才调用 `fileShare.persistPermission()`，启动时用 `checkPersistentPermission()` 校验，失效则重新选择。后台音频用 `backgroundTaskManager.startBackgroundRunning(context, BackgroundMode.AUDIO_PLAYBACK, wantAgent)`，失败降级前台。通知用 `notificationManager.requestEnableNotification(context)`，拒绝不重试轰炸。
- **HarmonyOS API**:
  - `ohos.permission.INTERNET`：`system_grant`、`normal`、since 9、`provisionEnable=true`；所有 HTTP/SMB/RTSP/DLNA/代理必需。
  - `ohos.permission.GET_NETWORK_INFO`：`system_grant`、`normal`、since 8；`connection.getDefaultNet()` / `getNetCapabilities()` / `getConnectionProperties()` 需要。
  - `ohos.permission.KEEP_BACKGROUND_RUNNING`：`system_grant`、`normal`、since 8；`startBackgroundRunning` 需要；API 20 单连续任务是设计约束，SDK 注释不完整，待真机/文档复核；API 21+ 多任务能力以 `ContinuousTaskRequest` @since 21 为准。
  - `ohos.permission.FILE_ACCESS_PERSIST`：`system_grant`、`normal`、since 11；`fileShare.persistPermission/revokePermission/activatePermission/deactivatePermission` @since 11，`checkPersistentPermission` @since 12（since 17 起该检查不再要求权限）。
  - `ohos.permission.STORE_PERSISTENT_DATA`：`system_grant`、`normal`、since 11、`provisionEnable=false`；只影响 `asset.Tag.IS_PERSISTENT`（卸载后保留）。
  - `ohos.permission.ACCESS_BIOMETRIC`：`system_grant`、`normal`、since 6；`userAuth` 生物识别调用需要。
  - `ohos.permission.PRIVACY_WINDOW`：`system_grant`、`normal`、since 9，设备 phone/tablet/2in1/tv/wearable/car；`window.setWindowPrivacyMode()` @since 9 需要。
  - `ohos.permission.VIBRATE`：`system_grant`、`normal`、since 7、`provisionEnable=true`；`vibrator.startVibration` / `hapticFeedback` 需要；调用点为 G-19 播放/暂停、锁定/解锁、A/B、书签、切集、seek 每 5s、边界；用户关闭触觉后不得调用；设备无马达时 no-op。
  - 不申请：`READ_IMAGEVIDEO`、`READ_AUDIO`、`WRITE_IMAGEVIDEO`（均 `user_grant`、`system_basic`、since 9）、`READ_DOCUMENT`、`DISTRIBUTED_DATASYNC`、`ALLOW_COREDUMP`（`system_grant`、`normal`、since 23，仅 2in1）。
  - 运行时权限请求（仅未来出现危险权限时）：`abilityAccessCtrl.createAtManager().requestPermissionsFromUser(context, permissions)` @since 8（Promise 形式 @since 9），错误码 201/401；`PermissionRequestResult.authResults`、`dialogShownResults`（@since 12）用于区分“本次拒绝”和“不再询问”。
- **最佳实践**: 最小权限；`system_grant` 权限不会弹系统框，不能拿“没弹窗”当“没权限”；不要声明 `READ_WRITE_DOWNLOAD_DIRECTORY`/`READ_WRITE_DOCUMENTS_DIRECTORY` 作为 Picker 的替代；不要申请 `MANAGE_*`/`SYSTEM_APP` 类权限。每次 targetSdk 升级重新跑权限对账。后台任务必须在 `onBackground` 前申请、在 `onForeground`/播完/用户暂停后及时 `stopBackgroundRunning`，否则系统会回收并可能影响后续申请。
- **最新特性**: API 18 起 `networkSecurity.isCleartextPermitted()` / `isCleartextPermittedByHostName()` 可用于诊断明文策略；API 23 起 AVPlayer 返回 `AV_ERR_IO_CLEARTEXT_NOT_PERMITTED = 5411012`，AVSession 投屏返回 `AV_SESSION_ERR_CODE_CAST_CONTROL_IO_CLEARTEXT_NOT_PERMITTED = 6612007`；API 26 起 `networkSecurity.verifyCertChain()` 可在应用内做证书链校验。权限模型本身无新增危险权限；不要为“新特性”引入额外权限。
- **动效 / 视觉 / 触觉**: 权限说明用底部半模态，约 250ms `ease-out` 进入，遮罩淡入 150ms；拒绝态用红色状态条 + “去设置”，不做震动。其余为 N/A。
- **失败 / 降级**: 通知被拒：仅前台播放，AVSession 仍可用，提示“后台播放需要通知权限”；后台任务失败 `9800005`（校验失败）、`9800006`（通知校验失败）、`9800004`（系统服务失败）：停止后台并回到前台；`FILE_ACCESS_PERSIST` 失效：标记该源“需重新授权”，不删除媒体库元数据；网络权限异常（不应发生）：所有网络入口统一显示“网络不可用”，本地播放不受影响。
- **性能预算**: 权限/能力检查在主线程 <10ms，且只做一次并缓存；不得在首帧路径查询 Asset/RDB；启动不等待通知授权结果。
- **测试与验收**: E：全新安装无危险权限弹窗；`hdc shell bm dump -n <bundle>` 只出现允许清单；Picker 选择/取消/多选；通知拒绝/允许；后台音频开始/停止；`persistPermission` 后杀进程重启仍可读，撤销后不可读。D：真机后台连续任务 30 分钟、锁屏、通知被用户关闭后恢复。负向：删除权限声明后构建期检查失败。
- **风险 / Spike**: `STORE_PERSISTENT_DATA` 的“卸载后保留”语义与隐私预期冲突，Spike 结论建议默认不申请；`GET_NETWORK_INFO` 在部分企业设备可能被策略限制（待验证）；API 20 单连续任务与 PiP/后台音频并发限制需真机验证；个人签名/未来上架的权限审核边界见 X-11。

## 3. 首次启动与隐私引导

### X-02 首次启动/隐私引导

- **优先级 / 里程碑**: P0 · M1-C
- **验收等级**: E
- **用户行为**: 首次启动显示 2 页以内说明：本地优先、哪些数据会离开设备、第三方组件与许可证入口、日志/诊断默认不上传。用户可选“仅本地使用”或“同意并启用网络”；选择“仅本地”后仍可播放本地文件，网络入口显示“未启用网络，去设置”。版本升级只有在数据流/第三方清单变化时才重新确认。拒绝不得导致应用退出。
- **实现方案**: `PrivacyConsentService` 用 `preferences` 保存 `consentVersion`、`localOnly`、`firstRunDone`，不保存设备标识；网络能力统一经 `PrivacyGate.allowNetwork(feature)` 闸门：未同意或 localOnly 时，HTTP/SMB/WebDAV/DLNA/投屏/更新检查全部拒绝并给出解释。隐私页从 `NOTICE`/SBOM 生成第三方清单（名称、版本、许可证、用途、是否联网），不内嵌远程网页。首次启动不发起任何网络请求、不初始化广告/统计 SDK（本项目无）。
- **HarmonyOS API**: `@ohos.data.preferences`：`getPreferences(context, name)` @since 9、`put/get/flush`；`@ohos.app.ability.UIAbility` 生命周期；`@ohos.window` 沉浸式与安全区按 10 章；无权限。隐私说明中的“系统选择器”对应 `@ohos.file.picker`（`DocumentViewPicker.select` @since 9）与 `photoAccessHelper.PhotoViewPicker`（@since 10/12，具体以 07 章为准）。
- **最佳实践**: 本地功能不设同意墙；同意与网络功能解耦；文案写“数据去向”而不是空泛“保护隐私”；不要在首次启动读取媒体库或扫描全盘；不要生成设备指纹；许可证清单与 SBOM 同源，避免两套事实。拒绝后提供可恢复入口，不反复弹窗。
- **最新特性**: API 20/21 的窗口与安全区能力可用于折叠/平板首启布局；API 26 无新增隐私同意 API。HDS/UI Design Kit 只用于视觉，不参与同意状态判定。
- **动效 / 视觉 / 触觉**: 页面转场 300ms `cubic-bezier(0.2,0,0,1)`；两个按钮层级明确（主按钮“同意并启用网络”，次按钮“仅本地使用”）；无震动；减少动效时改为淡入 120ms。
- **失败 / 降级**: preferences 写失败：本次会话不记忆，下次重新展示；读取失败：按“未同意”处理，仅本地；许可证页加载失败：显示内置最小清单与“查看安装包内 NOTICE 文件”路径。
- **性能预算**: 首启页面可交互 <500ms；不加载网络；隐私页资源 <100KB；preferences 写入异步，不阻塞导航。
- **测试与验收**: E：全新安装选择“仅本地”后，抓包/代理确认零网络请求；选择同意后可访问 HTTP；杀进程重启保持选择；升级 `consentVersion` 触发一次再确认；拒绝后从设置恢复；语言切换简/繁/英文案完整。
- **风险 / Spike**: 个人使用/内部测试是否需要正式隐私政策待产品确认；未来上架华为市场需要重新做隐私合规与第三方 SDK 披露；TMDB/云盘等 P1/P2 接入后数据流会变化，必须升级同意版本。

## 4. 应用锁与隐私锁

### X-03 隐私锁基础

- **优先级 / 里程碑**: P0 · M1-C/M1.5
- **验收等级**: E（PIN/生命周期/锁定/截图保护模拟器可验收）；生物识别与真机后台切换 D
- **用户行为**: 设置中开启“应用锁”，设置 4-6 位 PIN（二次确认），可选“使用指纹/人脸”。冷启动、从后台超过 30 秒返回、或手动点时显示锁屏；错误 PIN 抖动并计数，5 次后 30 秒内禁止再试，之后指数退避；生物识别失败/未录入自动回退 PIN。锁屏不打断正在后台播放的音频，但锁屏期间不允许进入媒体库、播放器 UI、设置中的敏感项。解锁后可正常使用。
- **实现方案**: ArkTS `PrivacyLockService` + `PrivacyLockPage`。PIN 不明文存储：`cryptoFramework.createRandom().generateRandomSync(16)` 生成 salt，`cryptoFramework.createKdf('PBKDF2|SHA256')` + `PBKDF2Spec{password, salt, iterations: 210000, keySize: 32}` 派生校验值，常量时间比较。校验值存 Asset：`ALIAS='hyplayer.lock.pin'`、`SECRET=verifier`、`ACCESSIBILITY=DEVICE_UNLOCKED`、`AUTH_TYPE=NONE`（应用自己做 PIN/生物识别，不用 Asset 的二次认证）、`SYNC_TYPE=NEVER`、不设 `IS_PERSISTENT`、`DATA_LABEL_CRITICAL_1='pin-verifier-v1'`。生物识别用 `userAuth.getUserAuthInstance(authParam, widgetParam)`：`AuthParam{challenge: 32 字节随机数, authType: [UserAuthType.FACE, UserAuthType.FINGERPRINT], authTrustLevel: AuthTrustLevel.ATL2}`，`UserAuthInstance.on('result')` 成功才解锁；`start()`/`cancel()` 绑定页面生命周期。锁屏页 `window.setWindowPrivacyMode(true)` 阻断截屏/录屏缩略图；解锁后关闭。生命周期：`UIAbility.onForeground/onBackground` + `AppStorage` 记录 `lastBackgroundAt`；超过 30 秒置锁。会话解锁 5 分钟，进入后台立即失效。
- **HarmonyOS API**:
  - Asset：`asset.add()` @since 11、`asset.query()` @since 11、`asset.update()` @since 11、`asset.remove()` @since 11；`preQuery/postQuery` @since 11（仅当使用 Asset 自身 `AUTH_TYPE=ANY` 时需要，本设计不需要）；错误码 201、401、24000001（服务不可用）、24000002（未找到）、24000003（已存在）、24000004（拒绝访问）、24000005（锁屏状态不匹配）、24000007（资产损坏）、24000009（密码学失败）、24000017（能力不支持）。
  - `@ohos.userIAM.userAuth`：`getUserAuthInstance(authParam, widgetParam)` @since 10（`getAuthInstance` 自 API 10 起废弃，勿用）；`AuthParam{challenge, authType[], authTrustLevel}` @since 10；`UserAuthType.PIN=1/FACE=2/FINGERPRINT=4`；`AuthTrustLevel.ATL1..ATL4`；`UserAuthInstance.on('result')`、`start()`、`cancel()`；`WidgetParam` @since 10；`getAuthLockState()` @since 22；错误码 12500001/12500002/12500003/12500004/12500005/12500006/12500007/12500009/12500010。
  - `@ohos.window`：`setWindowPrivacyMode(true)` @since 9，需要 `ohos.permission.PRIVACY_WINDOW`（`system_grant`、`normal`）。
  - `@ohos.security.cryptoFramework`：`createRandom()` @since 9、`Random.generateRandomSync(16)`；`createKdf()` @since 11、`PBKDF2Spec` @since 11。
  - `@ohos.data.preferences`：失败计数/退避时间；不要存 PIN。
- **最佳实践**: PBKDF2 在 `taskpool`/Worker 执行，避免 200-500ms 主线程卡顿；比较用常量时间；不要把 PIN 放进 `AppStorage`/日志/崩溃上报；锁屏页禁止截图、禁止分享、禁止跳转外部；生物识别必须提供 PIN 回退；不要用 `userAuth` 的 PIN 作为应用 PIN 的唯一实现（系统 PIN 不应被应用复用/采集）；失败退避时间用单调时钟，设备重启后不重置到 0 次。
- **最新特性**: API 10 起 `getUserAuthInstance` + `AuthParam` + `UserAuthInstance` 为推荐路径（`getAuthInstance` 已废弃）；API 22 新增 `getAuthLockState()` 可用于展示“系统认证已锁定”，但应用锁仍以自己的退避为准；API 23 起生物识别提示样式与系统一致，不要自绘仿系统弹窗。
- **动效 / 视觉 / 触觉**: 锁屏淡入 200ms；PIN 错误水平抖动 3 次、幅度 4vp、总时长 240ms；第 5 次错误触发 `notification` 级别的轻震（`hapticFeedback` 可选，需遵循系统触觉开关）；键盘使用系统安全键盘或自绘数字键盘（禁用第三方输入法）；减少动效时只保留颜色/文案反馈。
- **失败 / 降级**: Asset 服务不可用：若本次会话已有内存中的 verifier 校验通过可继续，否则显示“暂时无法解锁，请稍后重试”，不允许绕过；Asset 损坏/未找到：提供“重置应用锁”，要求先通过系统设备解锁（`userAuth` ATL2），重置会清除锁策略但不删除媒体；生物识别未录入/被锁定：回退 PIN，显示对应原因；忘记 PIN：仅提供“重置应用锁并退出登录式清除本地隐私库索引”的明确二次确认，不能静默清库。
- **性能预算**: 冷启动锁屏展示 <150ms；PBKDF2 210k 次在手机 <400ms（后台线程，显示进度）；生物识别系统弹窗 <300ms；锁屏页内存 <10MB；不得因锁屏阻塞 AVSession 音频。
- **测试与验收**: E：设置/修改/关闭 PIN；错误 5 次退避；杀进程冷启动；后台 31 秒回前台；截图/录屏被阻断；旋转/分屏/折叠后锁屏仍覆盖；无障碍读屏可操作。D：指纹/人脸成功/失败/未录入/锁定；真机后台 30 秒；多任务缩略图不含隐私内容；重启后失败计数保持。负向：Asset 删除后不能绕过；改系统时间不能重置退避。
- **风险 / Spike**: 无真机时生物识别不可验收；自绘 PIN 键盘的输入法/无障碍兼容性；`setWindowPrivacyMode` 对 PiP/投屏的影响需验证（投屏时不应把接收端画面变黑，需在投屏态关闭窗口隐私模式或仅锁 UI）；用户忘记 PIN 的恢复策略是产品/安全取舍；内存中的 PIN/verifier 无法保证清零（JS 字符串不可控），需尽量缩短生命周期。

### X-04 隐私锁完整/儿童锁

- **优先级 / 里程碑**: P1 · M2
- **验收等级**: E（策略/隐藏/儿童模式 UI 模拟器可验收）；生物识别/多用户真机 D
- **用户行为**: 用户可对“媒体库/文件夹/单个播放列表”分别加锁，可设置“隐藏”而非仅锁定；解锁会话 5 分钟，进入后台立即失效。儿童模式开启后：隐藏未允许的媒体库/文件夹，禁止修改设置、添加网络源、下载/删除、分享/投屏、退出应用锁；退出儿童模式必须输入 PIN。支持“紧急/家长重置”：通过设备解锁后重置儿童模式，但保留媒体文件。
- **实现方案**: RDB 表 `lock_policy(id, scope_type, scope_id, pin_alias, hidden, child_allowed, updated_at)`，`pin_alias` 指向 Asset 中的不同 PIN verifier（支持家长 PIN 与儿童 PIN 分离）。查询媒体库时统一注入 `LockFilter`，先过滤再分页；隐藏项不出现在搜索/历史/继续观看/推荐/播放列表。儿童模式为全局 `ChildModeSession`（内存 + preferences 持久化开关），限制路由与能力：`SettingsGuard`、`NetworkSourceGuard`、`DeleteGuard`、`ShareGuard`、`CastGuard`。解锁会话用内存 Map，键为 scope，值为过期时间；后台/锁屏清空。锁是元数据级，不加密文件；如需真正保密，M3 再评估文件级加密/HUKS。
- **HarmonyOS API**: `@ohos.data.relationalStore`（`getRdbStore` @since 9/10、`RdbPredicates`、事务）；`@ohos.data.preferences`；`asset` 多别名；`userAuth`；`window.setWindowPrivacyMode`；`@ohos.file.fs` 仅用于必要的文件操作；无系统级“儿童账户/家长控制”公共 API（`@ohos.account.osAccount` 不作为依赖），因此儿童锁是应用级，不能阻止其他应用/文件管理器访问同一文件。
- **最佳实践**: 锁策略与媒体索引同事务更新，避免“删了文件但锁策略残留”；隐藏项必须在所有查询入口统一过滤，不能只藏 UI；儿童模式默认拒绝网络源/外链/分享，白名单显式开启；PIN 尝试退避按 scope 或全局统一，防止枚举；备份/恢复时锁策略与凭据分开处理，恢复后要求重新验证；不要用文件名/路径作为 scope_id，使用稳定媒体 ID。
- **最新特性**: API 26 `asset.batchAdd/batchUpdate/batchRemove` 可批量迁移多 PIN；`GROUP_ID` @since 18 可用于把同一服务器的凭据分组；API 20+ 的多窗口/折叠形态下锁屏覆盖需按窗口独立处理（Spike）。
- **动效 / 视觉 / 触觉**: 锁定条目显示锁图标与“点击解锁”，不显示缩略图；解锁成功 150ms 淡入；儿童模式入口用独立主题色；错误 PIN 同上抖动；无音效。
- **失败 / 降级**: RDB 损坏：锁策略读取失败时“失败关闭”（隐藏所有可能加锁的 scope），提供重建索引；Asset 不可用：已解锁会话继续，未解锁 scope 不可进入；儿童模式状态与 UI 不一致：以持久化状态为准，重启恢复；多用户/访客模式：应用沙箱隔离，但同一系统用户下文件管理器仍可访问（残余风险）。
- **性能预算**: 媒体库查询增加 <5ms/1000 项；锁策略表 <1MB；解锁检查 O(1)；儿童模式路由拦截 <2ms；不得在滚动列表每项查询 Asset。
- **测试与验收**: E：加锁/隐藏/儿童模式开关；搜索/历史/继续观看不漏隐藏项；后台回前台重新锁定；RDB 迁移；崩溃恢复；家长 PIN 重置；无障碍读屏不朗读隐藏标题。D：指纹/人脸；多窗口；折叠；系统备份恢复后策略；其他应用仍能访问文件的边界说明。负向：直接构造路由/深链不能绕过儿童模式；删除 RDB 不能解锁（应从 Asset/偏好恢复或失败关闭）。
- **风险 / Spike**: 元数据锁不等于加密，需在产品文案明确；儿童锁可被文件管理器/其他播放器绕过；备份可能带出锁策略；多 PIN 的 Asset 别名管理复杂；未来上架需要家长控制合规评审。

## 5. 凭据存储

### X-05 凭据存储（Asset Store）

- **优先级 / 里程碑**: P1 · M2
- **验收等级**: E（存取/删除/重启/卸载模拟器可验收）；生物识别解锁读取 D
- **用户行为**: 添加 SMB/WebDAV/FTP/SFTP 服务器时，密码输入框下方“记住密码”默认不勾选；勾选后保存，下次自动填充但不回显明文；提供“删除已保存密码”。读取受保护凭据时如开启“打开需要验证”，先弹系统生物识别/PIN。删除服务器时同步删除对应 Asset；用户可在设置中一键清除全部凭据。
- **实现方案**: `CredentialStore` 封装 Asset。Alias 规范：`cred.<scheme>.<serverUUID>`，`serverUUID` 为本地生成的随机 UUID，不包含主机名/用户名。字段：`SECRET`=密码或 token 字节；`ACCESSIBILITY=DEVICE_UNLOCKED`；`AUTH_TYPE=NONE`（默认）或 `ANY`（用户开启“读取需验证”）；`SYNC_TYPE=NEVER`；`IS_PERSISTENT` 不设置；`DATA_LABEL_CRITICAL_1` 存 `scheme|serverUUID` 做完整性绑定；用户名/域用 `DATA_LABEL_NORMAL_1/2`（若需要），不要放 `SECRET`。存在性检查用 `ReturnType.ATTRIBUTES`，真正连接时才 `ReturnType.ALL` 取明文；用完立即丢弃引用。重复添加用 `ConflictResolution.OVERWRITE` 或先 `update`。mTLS 私钥不进 Asset，走证书管理/HUKS（待验证具体 API）。
- **HarmonyOS API**: `@ohos.security.asset`：`add/remove/update/query` @since 11；`addSync/querySync/removeSync/updateSync` @since 12；`preQuery/postQuery` @since 11；`batchAdd/batchRemove/batchUpdate` @since 26.0.0；`Tag.ALIAS/SECRET/ACCESSIBILITY/AUTH_TYPE/SYNC_TYPE/IS_PERSISTENT/DATA_LABEL_CRITICAL_*/RETURN_TYPE/CONFLICT_RESOLUTION/GROUP_ID/WRAP_TYPE`；`Accessibility.DEVICE_UNLOCKED` @since 11；`AuthType.NONE/ANY` @since 11；`SyncType.NEVER` @since 11；`ReturnType.ALL/ATTRIBUTES` @since 11；错误码见 X-03。`ohos.permission.STORE_PERSISTENT_DATA` 仅在设置 `IS_PERSISTENT=true` 时需要（本设计默认不需要）。设备：phone/tablet/2in1；TV 不在 M1 承诺；模拟器需验证 Asset 服务可用性。
- **最佳实践**: 密码绝不进 URL（`smb://user:pass@host` 会被日志/历史/分享带出）；绝不进 preferences/RDB/JSON 备份；不在异常信息中带用户名/主机名；不把 Asset 当通用 KV（有容量和查询限制）；`SECRET` 只接受 `Uint8Array`，避免 JS 字符串长期驻留；原生层使用后 `memset_s` 清零；删除服务器时先删 Asset 再删元数据，失败则记录待清理任务；导出诊断包永不包含 Asset 内容。
- **最新特性**: API 18 起 `GROUP_ID`/`WRAP_TYPE` 支持分组与受控导入导出；API 26 批量接口可减少多次 IPC；本应用不需要跨设备同步，保持 `SyncType.NEVER`。若未来做备份，使用 `WrapType.TRUSTED_ACCOUNT` 前必须重新做威胁建模。
- **动效 / 视觉 / 触觉**: 密码显示/隐藏用 150ms 图标切换；保存成功用轻提示，不震动；生物识别使用系统弹窗，不自绘。N/A（无播放器 UI）。
- **失败 / 降级**: 24000003 已存在：改为 `update`；24000002 未找到：正常提示重新输入；24000005 设备未解锁：提示先解锁设备，不缓存密码；24000009 密码学失败/24000007 损坏：删除该条并重新要求输入；24000017 能力不支持：降级为“本次会话记住”（仅在内存，退出即失）；`STORE_PERSISTENT_DATA` 未申请时绝不设置 `IS_PERSISTENT`。
- **性能预算**: 单次 add/query <50ms（IPC 为主）；启动不批量读取全部凭据；连接建立前最多一次查询；批量迁移仅在设置页执行。
- **测试与验收**: E：保存/读取/更新/删除；重启后仍在；卸载重装后不保留（未设 IS_PERSISTENT）；删除服务器级联删除；错误密码；Asset 服务异常注入；日志/诊断包搜索不到密码。D：锁屏状态下读取失败；生物识别读取；系统备份/恢复；多用户。负向：`IS_PERSISTENT=true` 必须被策略层禁止（若未申请权限会 201）。
- **风险 / Spike**: “记住密码”与“卸载后保留”必须是两个开关，当前 `README` 表述需澄清；Asset 的 `AUTH_TYPE=ANY` 与系统 PIN/生物识别交互在模拟器不可验收；mTLS 私钥存储方案待验证；未来上架需证明凭据不随备份外泄。

## 6. 日志、诊断与发布配置

### X-06 日志脱敏/Release 配置

- **优先级 / 里程碑**: P0 · M1-C
- **验收等级**: E
- **用户行为**: 普通使用不产生可见日志。设置中“导出诊断”生成一个本地 zip，包含版本、设备型号、最近错误码、脱敏后的时间线；用户可先预览再分享。Release 包不输出 URL、路径、用户名、token、密码、设备唯一标识；崩溃默认不上传，仅本地保留最近一次。
- **实现方案**: 统一 `HYLog` 封装 `hilog`：格式串只允许静态文本 + `%{public}`/`%{private}` 标记；变量默认 `%{private}`，静态枚举/错误码才 `%{public}`。禁止 `console.log`、禁止字符串拼接后整体 `%{public}s`。`Redactor` 规则：URL 去 userinfo/query/fragment（保留 scheme+host+path 的文件名散列）；文件路径替换为 `<sandbox>/<hash8>/<ext>`；SMB 用户名保留首字符；IP 保留网段/掩码；token 全量替换 `<redacted>`；Header 只记录名称不记录值。Native 层：FFmpeg `av_log_set_callback` 转到统一 sink 并脱敏；libcurl 禁止 `CURLOPT_VERBOSE`（Release 编译期 `#ifdef DEBUG`）；libsmb2 关闭 debug 回调。崩溃：`hiAppEvent.addWatcher` 监听 `APP_CRASH`/`APP_FREEZE`，写本地环形缓冲（512KB），不自动上传；`errorManager` 只记录错误码，不记录 message 原文中的路径。Release 构建：`AppScope/app.json5` `debug=false`（优先级高于 `build-profile.json5` 的 `buildOption.debuggable`，两者都要检查），关闭 `asan/tsan`，native `-s` 去符号，禁止 `ALLOW_COREDUMP` 权限，native 启动时 `setrlimit(RLIMIT_CORE, 0)` 作为纵深防御（是否被系统策略覆盖待验证）。
- **HarmonyOS API**: `@ohos.hilog`：`debug/info/warn/error(domain, tag, format, ...args)`，格式 `%{private}s`/`%{public}s`；未标记默认 private；`@since 7`。`@ohos.hiviewdfx.hiAppEvent`：`addWatcher/removeWatcher/write/clearData` @since 9，`setEventParam` @since 12，崩溃/冻屏事件随 API 版本扩展（以 SDK 26 为准）。`@ohos.app.ability.errorManager` 用于未捕获异常观测。`@ohos.deviceInfo` 只取 `productModel`/`osFullName`，不取序列号/ODID。`ohos.permission.ALLOW_COREDUMP`（since 23，仅 2in1）不申请。设备：全设备；2in1 额外注意 coredump 权限与调试开关。
- **最佳实践**: 日志分级：Release 只保留 info/warn/error，debug 编译期剥离；每条日志都要有明确的 public/private 判断；错误对象只打印 `code` 和白名单字段；诊断包生成前再做一次正则扫描（URL、`password=`、`token=`、`Authorization`、`smb://`、`file://`、`/data/`）；禁止把 `Want`/`uri` 原样序列化；崩溃转储可能含内存中的密码，必须关闭或限制；日志文件权限仅应用沙箱。
- **最新特性**: API 26 hiAppEvent 事件更丰富，但不要为了“可观测性”采集用户行为；Hilog 隐私标记语义未变；API 23+ 系统对 cleartext 错误的日志可能包含 URL，应用侧只记录错误码，避免二次泄露。
- **动效 / 视觉 / 触觉**: N/A（无播放 UI）；诊断导出进度用系统进度条，不震动。
- **失败 / 降级**: 日志缓冲满：丢弃最旧，保留错误级；hiAppEvent 不可用：退回本地 `fs` 环形文件，仍不上传；导出失败：生成纯文本摘要并提供复制；脱敏规则误伤：显示“已脱敏”标记，不提供关闭开关。
- **性能预算**: 日志 <1% CPU；单条 <1ms；环形缓冲 512KB；诊断导出 <2s/10MB；不得在主线程同步 flush。
- **测试与验收**: E：构造含 `http://user:pass@host/path?token=...`、SMB 密码、中文路径的用例，抓 `hilog` 确认全部 `<private>`；Release 包 `strings`/`grep` 不含测试密码；诊断包解压后二次扫描通过；崩溃后不产生上传请求；关闭 debug 后无 `console.log`。D：真机崩溃转储路径/权限；系统日志中不出现明文 URL。
- **风险 / Spike**: Native 第三方库默认 stderr 日志可能绕过 HYLog，需要逐库确认；FFmpeg 错误信息可能含输入 URL；coredump 的系统级开关是否可由应用完全关闭待验证；诊断包若用户主动分享，仍可能含元数据，需在 UI 明示。

## 7. 传输安全

### X-07 TLS/cleartext/network_config

- **优先级 / 里程碑**: P0 · M1-C
- **验收等级**: E（HTTP 拦截/告警/HTTPS 功能模拟器可验收）；自签 CA、证书固定、投屏明文策略 D
- **用户行为**: 远程源默认必须 HTTPS。用户输入 `http://` 远程地址时，先显示“不安全明文连接”说明，需二次确认才播放；局域网/本机代理的 HTTP 源在“仅限局域网”提示下允许，**但若当前系统无法按 LAN IP 精确放行明文，则依赖该 HTTP 的 DLNA/代理上游功能显示“当前系统不支持局域网明文”并禁用，不静默失败**。证书过期/域名不匹配/自签名时显示具体原因，不提供“忽略证书错误”一键按钮；高级设置可按主机添加证书指纹（SHA-256）或导入用户 CA，仅对该主机生效。投屏到接收端时，若 mediaUri 为 HTTP，应用明确标注“局域网明文代理”。
- **实现方案**: **唯一配置源裁决**：以系统实际读取的 `app.json5` `app.network.securityConfig` 为准（若 API20/26 实测只读取 `resources/base/profile/network_config.json`，以实测为准并在 `DECISIONS.md` ADR-004 记录），仓库只维护一份生成源，禁止两套配置并存。`cleartextTraffic=false` 是默认与发布基线；应用自身发起的明文 HTTP（DLNA 描述、WebDAV、AVPlayer 直连）一律被拦截，除非 `domainSettings` 能精确放行该 LAN 主机/IP。`domainSettings` 是否支持 IP 字面量/动态 LAN IP 仍是 P0 未决：**未验证通过前不发布依赖明文 LAN HTTP 的功能**（DLNA 浏览/投屏代理上游），UI 明确提示“当前系统不支持局域网明文，功能不可用”；不退回全局 `cleartextTraffic=true`，也不提供“忽略证书”开关。运行期再用 `NetworkPolicy.assertCleartextAllowed(url)` 做二次 allowlist（仅 RFC1918/link-local、用户确认、仅本次）。注意区分方向：应用作为**服务端**的投屏/Wi-Fi 代理监听不受 `cleartextTraffic` 出站策略约束，但接收端/AVPlayer 拉流和应用自身访问 `http://` 上游仍受约束。**HLS/DASH 传输校验**。当前直连路径将 URL 交给 AVPlayer 前，用系统 CA 对该 HTTPS 来源的根路径 `/` 发出独立 HEAD 请求，禁用自动重定向。清单、分片、密钥及实际播放请求中的重定向由 AVPlayer 处理。逐分片和密钥 URI 校验仍属 G-T1 门禁（OPEN，见 `docs/GATES.md`）。M2 计划走 MediaSourceLoader 或本地代理重写/校验每个分片与 key URI（SEC-049）；未实现则删除承诺并记录残余风险。HTTPS 使用系统信任库；HTTP 客户端 `@ohos.net.http` 的 `certificatePinning`（SHA-256，@since 12）、`caPath/caData`（@since 10/20）、`serverAuthentication`（@since 18）、`remoteValidation`（@since 18）、`tlsOptions`（@since 18）。需要离线校验证书链时用 `networkSecurity.certVerification()` @since 11 或 `verifyCertChain(cert[], caCert, hostname)` @since 26.0.0。AVPlayer 走系统网络栈，当前未发现应用级 CA/pinning 入口，标记“待验证”；不使用“全局关闭校验”的 native 选项。
- **HarmonyOS API**:
  - `app.json5` `app.network.cleartextTraffic: boolean`；`app.network.securityConfig.domainSettings.cleartextPermitted` + `domains[{name, subdomains}]`（`configSchema_rich.json`）。
  - `@ohos.net.networkSecurity`：`isCleartextPermitted()` @since 18、`isCleartextPermittedByHostName(hostName)` @since 18（需 `INTERNET`）；`certVerification(cert, caCert?)` @since 11、`certVerificationSync`；`verifyCertChain(cert[], caCert?, hostname?)` @since 26.0.0，错误码 2305001-2305027、2305062（hostname）、2305069（context）。
  - Native `net_ssl_c.h`：`OH_Netstack_IsCleartextPermitted` @since 18、`OH_Netstack_IsCleartextPermittedByHostName` @since 18、`OH_Netstack_IsCleartextCfgByComponent` @since 20、`OH_NetStack_CreateAndVerifySortedCertChain` @since 26.0.0。
  - 播放错误：`AV_ERR_IO_CLEARTEXT_NOT_PERMITTED=5411012` @since 23；`AV_ERR_IO_SSL_SERVER_CERT_UNTRUSTED=5411010`、`AV_ERR_IO_SSL_CONNECT_FAIL=5411009` @since 14；HTTP 2300060/2300007/2300028；投屏 `6612007` @since 23。设备：全设备；2in1/tablet 同样受 `app.network` 约束。
- **最佳实践**: 默认拒绝明文；不要把 `cleartextTraffic=true` 当作省事开关；不要关闭 hostname 校验；自签名只允许“按主机固定指纹”，并提供指纹查看/变更告警；证书固定要准备轮换窗口（双 pin 过渡）；重定向后重新校验 scheme/host，禁止 HTTPS→HTTP 降级；HLS/DASH 的变体/分片 URL 也要逐跳校验；libcurl 设置 `CURLOPT_SSL_VERIFYPEER=1`、`CURLOPT_SSL_VERIFYHOST=2`、`CURLOPT_PROTOCOLS_STR="https"`（仅 WebDAV 远程），不加载 `.netrc`。
- **最新特性**: API 18 明文查询、API 23 明文错误码、API 26 证书链排序校验是 6.0/6.1/7 的关键变化；API 26 的 `verifyCertChain` 可用于“导入用户 CA 前预检”，但仍需系统信任库参与实际连接。运行时用 `canIUse('SystemCapability.Communication.NetStack')` 与 API 版本门控。
- **动效 / 视觉 / 触觉**: 不安全连接警告用黄色/橙色条，不自动消失；证书详情页用可展开文本；无震动；确认按钮为“仅本次继续”，不提供“永久忽略”。
- **失败 / 降级**: 明文被系统拦截（5411012/6612007）：提示“系统禁止明文 HTTP”，引导改用 HTTPS 或仅限局域网；证书错误：显示原因与指纹，不自动重试；自签 CA 不可用：拒绝连接；投屏代理必须 HTTP 时，若系统策略禁止，降级为“本地播放/不投屏”，不做绕过。
- **性能预算**: TLS 握手 50-300ms（网络相关）；证书链校验 <20ms；pinning 无常驻开销；不得为每次分片重复做完整链校验（会话级缓存，按 host+SPKI）。
- **测试与验收**: E：HTTP 远程地址被拦截并出现确认；确认后仅本次生效；HTTPS 正常；自签/过期/错域名错误码正确；`isCleartextPermittedByHostName` 结果与行为一致；投屏 HTTP mediaUri 行为符合配置；**SEC-049 恶意 manifest**（分片指向 `http://127.0.0.1`、跨 host、HTTPS→HTTP 302、key URI 外跳）在 loader/代理路径被拒绝。D：导入用户 CA、证书固定、pinning 轮换、真实 CDN、HLS/DASH 分片降级。负向：没有“忽略所有证书错误”的隐藏开关；直连 HLS 不得宣称逐分片校验。
- **风险 / Spike**: `domainSettings` 是否支持 IP/动态 LAN IP 待验证（SEC-045/046/050）；AVPlayer 自定义 CA/pinning 能力待验证；投屏必须 HTTP 与默认禁明文存在结构性冲突：**裁决为安全优先**，系统不能按 LAN IP 放行时投屏/DLNA 该功能不可用并明确提示，不以“全局明文”换功能；ADR-004 不提供全局明文回退，任何重开裁决必须先完成威胁建模与 G-E1 证据。系统信任库更新不可控；证书固定会增加运维成本。

## 8. 局域网代理与 DLNA/SMB 安全

### X-08 局域网代理安全

- **优先级 / 里程碑**: P1 · M2
- **验收等级**: D（真机吞吐/Range/并发/投屏联调）；E 可验收 SSRF/路径/ token 状态机
- **用户行为**: 开始投屏或把本地/鉴权源交给接收端时，应用在后台启动一个仅 LAN 可达的 HTTP 服务，接收端通过带随机 token 的 URL 拉流；状态栏/投屏面板显示“局域网代理已开启”，可手动停止；停止投屏、退出应用、Wi-Fi 断开、空闲超时后自动停止。用户看不到上游 URL/凭据；token 不出现在通知/日志。
- **实现方案**: `LanProxyService` 状态机 `Idle -> Starting -> Serving -> Draining -> Stopped`。启动：从 `connection.getDefaultNet()` 取 `NetHandle`，`getConnectionProperties()` 的 `linkAddresses` 选具体 Wi-Fi/Ethernet IP，校验 `bearerTypes` 含 `WIFI`/`ETHERNET` 且不含 `CELLULAR`；`socket.constructTCPSocketServerInstance()` 绑定该 IP + 临时端口（禁止 `0.0.0.0`）；本地 AVPlayer 回环消费另开仅 bind `127.0.0.1` 的独立 listener，不复用投屏监听。每个媒体源注册为 `SourceEntry{assetId, kind(file|http), fd/上游origin, size, mime, etag, allowedOrigins}`，URL 只暴露 `/s/<token>/<assetId>/<sanitized-name>`（ADR-004；文件名仅展示/Content-Disposition，不映射文件系统），请求中不出现上游地址。Token：`cryptoFramework.createRandom().generateRandomSync(16)`，Base64URL；常量时间比较；每个 cast session 一个，空闲 90s/**硬 TTL 2h**（与 09 C-05/C-12、93 F-01 一致）；停止即销毁。SSRF：只服务登记过的 assetId；HTTP 上游在登记时校验 scheme/host，解析 DNS 后 pin IP，连接时用 pin 的 IP + 原 Host/SNI；重定向只允许同 origin 且最多 2 跳，禁止 scheme 降级、userinfo、`localhost`、`127.0.0.0/8`、`::1`、`169.254.0.0/16`、`0.0.0.0/8`、组播/广播；拒绝 `file://`/`data:`。路径：文件源用预打开 fd（`open` 后 `O_NOFOLLOW`/`openat`），不把 URL path 拼文件系统；如必须映射，`realpath` 后校验前缀+分隔符，拒绝 `..`、`%2e%2e`、`%5c`、`\0`、反斜杠、Unicode 归一化绕过。Range：仅单 range，支持 `bytes=start-end`/`start-`/`-suffix`，clamp 到 `[0,size-1]`，返回 206 + `Content-Range`，非法/多重 range 返回 416 或 200；`HEAD` 返回长度与 `Accept-Ranges`；`If-Range` 只接受强 ETag/日期。并发/限额：每 token 4 连接、全局活动 4、socket 硬顶 16（含 draining）、请求头 ≤8KB、请求行 ≤4KB、**会话空闲 90s**（连接级读超时 30s 为实现常量，不改变会话 TTL）、20 req/s/token、单次写 256KB、禁止请求体、只允许 GET/HEAD。并发/CPU 常量以 93 F-01/F-02/F-03/F-08 为唯一源（G-T10 OPEN，见 `docs/GATES.md`）。响应：`Cache-Control: no-store`、`X-Content-Type-Options: nosniff`、`Connection: close`，不回显内部错误/路径。自动停止：AVSession cast 结束、`connection.on('netLost')`、应用 `onDestroy`、代理空闲超时、用户停止；关闭 listener/所有 socket/释放 fd/清 token。

SSRF/路径拒绝矩阵（单元测试必须逐条覆盖）：

| 输入 | 处置 | 理由 |
|---|---|---|
| `http://127.0.0.1/`、`http://[::1]/` | 拒绝 | 本机服务/管理面 |
| `http://169.254.169.254/`、`fe80::/10` | 拒绝 | 云元数据/链路本地 |
| `http://0.0.0.0/`、`0.0.0.0/8`、组播/广播 | 拒绝 | 未指定地址/放大 |
| `http://user:pass@host/` | 拒绝 | 凭据注入/日志泄露 |
| `file://`、`data:`、`javascript:`、`intent:` | 拒绝 | 协议越界 |
| 公网 host 作为 LAN 代理上游 | 拒绝 | 代理只服务登记源 |
| 302 到不同 origin / HTTPS→HTTP | 拒绝 | 开放重定向/降级 |
| DNS 首次解析私网、二次解析公网 | 拒绝 | DNS rebinding |
| `../`、`%2e%2e`、`%5c`、`\0`、Unicode 归一化 | 拒绝 | 路径穿越 |
| 多 Range / 超长 Range / 负数 | 416 或忽略 Range | 解析歧义/DoS |
| 非 GET/HEAD、带请求体 | 405 | 代理只读 |
| token 错误/过期/超并发 | 401/429 | 未授权/滥用 |

- **HarmonyOS API**: `@ohos.net.socket`：`constructTCPSocketServerInstance()`、`TCPSocketServer.listen/on('connect')`、`TCPSocket.send/recv/close`（`constructTCPSocketServerInstance` 与 `listen` @since 10）；`@ohos.net.connection`：`getDefaultNet` @since 8、`getConnectionProperties` @since 8/10、`NetCapabilities.bearerTypes`；`@ohos.net.networkSecurity.isCleartextPermitted`（@since 18）与 native 版本；`@ohos.security.cryptoFramework.createRandom`；`@ohos.util.Base64Helper`；`@ohos.file.fs`（`open`/`read`/`stat`/`close`）；`@ohos.file.fileuri`；`@ohos.url.URL`。若 ArkTS 吞吐不足，M2 Spike 用 native `TCPSocket`/自定义 server（C++），但 token/allowlist 逻辑不得下沉到不可审计的脚本。设备：phone/tablet/2in1；无 Wi-Fi/仅蜂窝或 TV 不承诺代理。
- **最佳实践**: 代理不是通用 HTTP 服务器：无目录列表、无 PUT/POST、无 CONNECT、无 WebSocket；上游凭据只在服务端注入，绝不转发客户端 `Authorization`；token 放 path 会进接收端日志，必须短 TTL + 限速 + 可撤销，且日志脱敏；绑定具体 IP 而不是 `0.0.0.0`；启用 `SO_REUSEADDR` 但不 `SO_REUSEPORT`；对 `Host` 头不信任，路由只用 path 中的 id；DNS rebinding 防护用“解析一次 + 连接 pin + 禁止二次解析”；IPv6 同样校验 `fc00::/7`/`fe80::/10`，默认关闭 IPv6 listener；Range 边界用 64 位整数，防溢出；对 4GB+ 文件测试。
- **最新特性**: API 18 起可查询明文策略；API 20 起 `OH_Netstack_IsCleartextCfgByComponent` 可诊断组件级明文拦截；API 21+ 多连续任务可用于“投屏+后台”；API 26 的证书链校验可用于上游 HTTPS 预检。投屏侧 API 变化见 09 章。
- **动效 / 视觉 / 触觉**: 投屏面板显示“局域网代理”状态点（绿色/灰色），启动/停止 150ms 过渡；停止时轻提示“代理已关闭”；无震动。
- **失败 / 降级**: 无 LAN IP/仅蜂窝：拒绝启动并提示“请连接 Wi-Fi”；端口占用：重试 3 次随机端口；绑定失败：停止投屏，回退本地播放；上游 401/403：向内显示“源需要重新登录”，不把上游响应透传给接收端；Range 不支持：返回 200 全量但限制并发；网络切换：立即停止并提示重新投屏；token 失效：401，不泄露原因。
- **性能预算**: 1080p 20Mbps/4K 60Mbps 持续；单连接延迟 <100ms；CPU 目标 5% / 护栏 8% / 失败 12%（93 F-08 为唯一源；场景数值见 92 PB-CAST-03）；内存 32MB 目标 / 48MB 护栏；4 并发不丢包；2h soak 无 fd 泄漏；真机 D 未验收。
- **测试与验收**: E：SSRF 矩阵（`127.0.0.1`、`169.254.169.254`、`file://`、`http://user@host`、`http://[::1]`、重定向到内网、DNS rebinding 模拟）；路径穿越（`..`、`%2e%2e`、`%5c`、Unicode）；Range 模糊测试；token 暴力/重放/过期（2h 到期 401 且不续期）；URL 必须匹配 `/s/<token>/<assetId>/<sanitized-name>`，其他历史/兼容前缀一律 404；并发 4 活动/16 socket 超限 429；停止后端口不可达；日志无 token。D：真实投屏接收端 4K/2h、Wi-Fi 切换、锁屏、后台、IPv6、不同路由器 AP 隔离。通过阈值：无越权读取、无崩溃、无 fd 泄漏、吞吐 ≥ 源码率 1.2 倍。
- **风险 / Spike**: ArkTS TCP server 吞吐/背压是否足够待验证；系统后台回收可能中断代理；`cleartextTraffic` 应用级开关与 LAN 动态 IP 的冲突；接收端可能缓存/转发 token；无 TLS 的 LAN 代理可被同网段嗅探（投屏协议限制，需在产品中说明）；HAP 签名/权限对监听端口无额外限制。

### X-09 DLNA XXE/SSDP 放大

- **优先级 / 里程碑**: P1 · M2
- **验收等级**: D（真机多设备/路由器）；E 可验收 XML/URL 解析与限速
- **用户行为**: 打开“局域网设备”后 1-3 秒内列出 DLNA 设备；点选设备浏览目录，选中媒体后确认播放。恶意/异常设备不会导致崩溃、卡死、文件读取或把应用变成放大器；设备描述加载失败时该项显示“不可用”，不影响其他设备。
- **实现方案**: 仅做控制点（DMC），不做 DLNA server（server 为 P2/M3）。发现：`MulticastSocket` 加入 `239.255.255.250:1900`，`setMulticastTTL(2)`、`setLoopbackMode(false)`，发送标准 `M-SEARCH`（`MAN: "ssdp:discover"`，`MX: 1-3`，`ST: urn:schemas-upnp-org:device:MediaServer:1`（浏览）/`MediaRenderer:1`（投屏）/`ssdp:all`），每 2 秒最多 1 次、总时长 3 秒、随机 jitter；只接受单播响应，忽略 >8KB、非 2xx、来源非私网/链路本地的包；按 `USN` 去重，最多 100 个设备。解析：**所有 XML（设备描述/SOAP/DIDL）先做字节级预扫描**，发现 `<!DOCTYPE`/`<!ENTITY`/`XInclude` 立即中止并丢弃该设备，再交给 `xml.XmlPullParser`；解析时仍设置 `supportDoctype:false`，遇到 `EventType.DOCDECL` 或 `EventType.ENTITY_REFERENCE` 再次中止；限制 XML ≤1MB、深度 ≤32、属性 ≤64、单文本 ≤64KB、总节点 ≤10000；禁止 `ConvertXML` 处理不可信输入。预扫描是硬门禁，不能只依赖解析器默认行为。`LOCATION`：`url.URL` 解析，仅 `http`/`https`，禁止 userinfo/fragment，端口 1-65535，host 必须是私网/链路本地且与发现包来源同网段（或用户手动添加的固定 IP）；HTTP 获取超时 2s、≤1MB、重定向 0（或同 host 最多 2 跳）、不复用凭据、不跟随到公网；校验设备描述 `UDN` 与发现响应一致。SOAP/DIDL：只解析白名单字段（`friendlyName`、`UDN`、`deviceType`、`serviceType`、`controlURL`、`res`、`protocolInfo`、`duration`），`controlURL` 与 `LOCATION` 同 origin；动作白名单 `Browse/GetProtocolInfo/GetTransportInfo/Play/Pause/Stop/Seek/SetAVTransportURI`；`SetAVTransportURI` 只接受本应用代理 URL 或用户确认的 LAN URL；不回传本地文件路径。SSDP 放大防护：应用不响应 M-SEARCH；未来 DLNA server 只对私网单播响应、响应 ≤1KB、每秒 ≤10 条、禁止把 `LOCATION` 指向公网。

XML/URL 限制（硬编码，不可由设备描述覆盖）：

| 项 | 上限/规则 | 失败处置 |
|---|---|---|
| XML 字节数 | 1MB（设备描述/SOAP）；DIDL 4MB | 中止、丢弃设备 |
| 嵌套深度 | 32 | 中止 |
| 单文本/属性数 | 64KB / 64 | 截断或中止 |
| 总节点 | 10000 | 中止 |
| DTD/实体引用 | 一律拒绝 | 丢弃并计数 |
| 外部 DTD/XInclude | 一律不加载 | 丢弃 |
| 设备描述 HTTP | 2s 超时、1MB、0 重定向 | 标记不可用 |
| LOCATION | http/https、私网/同网段、无 userinfo/fragment | 丢弃 |
| SSDP 响应 | ≤8KB、单播、私网来源、USN 去重 | 忽略 |
| 控制动作 | 白名单 8 个 | 拒绝并记录 |

- **HarmonyOS API**: `@ohos.net.socket`：`constructMulticastSocketInstance()` @since 11、`addMembership/dropMembership`、`setMulticastTTL`、`setLoopbackMode`、`bind/send/on('message')`；`@ohos.net.http`（获取设备描述，`connectTimeout/readTimeout`）；`@ohos.xml`：`XmlPullParser.parseXml()` @since 8、`EventType.DOCDECL/ENTITY_REFERENCE`；`@ohos.url.URL`；`@ohos.util` 文本解码；`INTERNET` 权限。DLNA 无系统 API，需自研 SSDP/SOAP（与 N-10 协同）。设备：phone/tablet/2in1；TV 为 M3；需要网络支持组播，部分企业/酒店网络不可用。
- **最佳实践**: 所有 XML 都是不可信输入；禁用 DTD/外部实体是硬要求，不能只靠“解析器默认安全”；不要用正则解析 XML；不要递归展开实体；设备描述/控制 URL 必须重新做 SSRF 校验；SSDP 响应可伪造，UI 显示设备来源 IP，首次连接需确认；不要在发现阶段自动播放；不要把 `LOCATION` 直接交给 AVPlayer（先校验并代理）；IPv6 SSDP 默认不启用（待验证）。
- **最新特性**: API 26 无新的 DLNA API；`XmlPullParser` 的 token 事件足以实现拒绝策略；API 20+ 的网络安全配置可限制明文，但 DLNA 本身通常为 HTTP，需按 X-07 的 LAN 例外处理。
- **动效 / 视觉 / 触觉**: 发现中骨架屏/进度 1.5s 渐显；设备列表项 150ms 淡入；解析失败项显示灰色“不可用”；无震动。
- **失败 / 降级**: 无设备：空态 + “重试/手动输入 IP”；XML 过大/含 DTD：丢弃并计数，不弹每个错误；`LOCATION` 不可达：跳过；设备描述 UDN 不匹配：丢弃；控制超时：3s 后提示“设备无响应”；SSDP 被路由器阻断：提示“当前网络可能禁止组播”，允许手动添加 URL。
- **性能预算**: 发现 <3s；解析 100 个设备 <100ms；内存 <20MB；CPU <2%；不得在主线程解析 1MB XML（用 taskpool）。
- **测试与验收**: E：XXE（外部实体读 `/etc/passwd`）、billion laughs、外部 DTD、超大 XML、深嵌套、实体引用、畸形 UTF-8；`LOCATION` 指向 loopback/公网/重定向/带 userinfo；SSDP 伪造 1000 包限速；控制 URL 跨 origin。D：真实电视/音箱/AVR、不同路由器 AP 隔离、IPv6、休眠唤醒、2h 稳定。通过：无文件读取、无 SSRF、无 OOM、无崩溃。
- **风险 / Spike**: DLNA 设备实现差异大，部分设备返回非标准 XML；`XmlPullParser` 对 DTD 的默认行为需用恶意样本验证；SSDP 在部分企业/酒店网络被禁；无认证意味着同网段可冒充设备，需 UI 确认与来源展示；IPv6 组播支持待验证。

### X-10 SMB 安全

- **优先级 / 里程碑**: P1 · M2
- **验收等级**: D（真机 NAS/吞吐/认证）；E 可验收配置/错误映射
- **用户行为**: 添加 SMB 服务器时输入主机、共享名、用户名/域、密码；不提供“访客/匿名”开关；连接失败显示“认证失败/共享不存在/网络不可达/需要签名”等可操作原因，不回显密码。浏览目录、播放、seek；大文件 4GB+ 正常；服务器不支持 SMB2/3 或强制 SMB1 时明确拒绝。
- **实现方案**: Engine C 的接入按 K-38 锁定的源码构建。N-09 在独立目标验证传输与会话策略，正式启用仍受 G-E2 约束。上下文：`smb2_init_context()`；URL 仅 `smb2://host/share/path`，不含凭据；按当前头文件启用 SMB2/3，要求 seal 时限 SMB3；`smb2_set_security_mode(ctx, SMB2_NEGOTIATE_SIGNING_REQUIRED)`；SMB3 时 `smb2_set_seal(ctx, 1)`；`smb2_set_authentication(ctx, SMB2_SEC_NTLMSSP)` 并确保 NTLMv2，不回退 NTLMv1/LM；`smb2_connect_share()`；读用 `smb2_pread/smb2_read`，目录 `smb2_opendir/smb2_readdir`。凭据从 Asset 取，内存中只在连接生命周期存在，断开后清零。路径：share 内相对路径规范化，拒绝 `..` 越过 share 根、NUL、反斜杠混用；不跟随 reparse point/符号链接（默认拒绝，待验证 libsmb2 行为）。错误映射 NTSTATUS：`STATUS_LOGON_FAILURE`→认证失败、`STATUS_ACCESS_DENIED`→无权限、`STATUS_BAD_NETWORK_NAME`→共享不存在、`STATUS_OBJECT_NAME_NOT_FOUND`→文件不存在、`STATUS_NETWORK_NAME_DELETED`→连接断开、`STATUS_CONNECTION_REFUSED`→网络/端口。AVPlayer 路径经 X-08 代理，代理上游用 libsmb2 读 fd/流，不把 SMB 凭据交给接收端。[N-09 独立目标](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/N09-SMB-transport-20261122.md)
- **HarmonyOS API**: 无系统 SMB API；`@ohos.net.socket` 仅供代理；native libsmb2（`smb2_init_context`/`smb2_set_version`/`smb2_set_security_mode`/`smb2_set_seal`/`smb2_connect_share`/`smb2_pread`/`smb2_opendir`，具体签名以当前 pin 头文件为准）；`INTERNET`/`GET_NETWORK_INFO`；TLS 不适用于 SMB（SMB3 encryption 由 seal 提供）。错误码为 libsmb2 负 errno/NTSTATUS，需在 JNI/NAPI 边界映射，不把原始字符串直接给 UI。设备：phone/tablet/2in1；TV 不承诺；模拟器只做功能验证，吞吐/签名/seal 需真机 D。[K-38 构建配置](12-build-native.md#k-38-libsmb2--libcurl-构建与-pin)
- **最佳实践**: 禁 SMB1（libsmb2 本身不支持，仍要在 UI/配置层明确）；禁 guest/anonymous（空用户名/密码直接拒绝）；禁 NTLMv1（编译/运行时确认）；签名必需，seal 默认开启或“兼容模式”需用户显式选择；不读取/不生成 `NTLM_USER_FILE`；密码不进 URL/命令行/环境变量；不把服务器地址/用户名写日志；连接池按服务器+共享隔离，避免凭据串用；对服务器返回的路径/文件名做长度与字符校验，防 UI 注入。
- **最新特性**。早期 6.3 研究记录保留原发布说明与 CVE-2025-57632 的范围。K-38 核对了当前 pin 中的上游修复及后续调用端处理。G-E2 保持 OPEN，仍需回归与 ASan/UBSan PDU 验证。SMB3 seal 的性能开销须在真机验收。[K-38 来源记录](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/K38-libsmb2-20261122.md#来源与修复记录) · [G-E2 门禁](../GATES.md)
- **动效 / 视觉 / 触觉**: 连接中进度 1s 渐显；认证失败用错误卡片 + “重试/编辑”；无震动。
- **失败 / 降级**: 服务器仅 SMB1：拒绝并提示；签名不匹配：拒绝连接，不降级；seal 不支持：按用户设置回退签名明文（UI 明示“未加密”）；认证失败：不重试轰炸，3 次后提示检查凭据；网络断开：保留浏览缓存，播放回退错误态；凭据缺失：跳转登录。
- **性能预算**: 连接 <2s（LAN）；签名开销 5-15%；seal 20-40%；读吞吐 ≥ 源码率 1.2 倍；seek <500ms（LAN）；内存 <16MB/连接；真机 D 未验收。
- **测试与验收**: E：SMB2/3 连接、错误映射、路径穿越、凭据不落日志、4GB+ 文件、Unicode 文件名；**CVE-2025-57632 PoC/上游 diff + ASan/UBSan SMB PDU fuzz（F-07）**。D：真实 NAS（群晖/威联通/Windows/Samba）、禁 SMB1、强制签名、seal、错误密码、账户锁定、网络切换、吞吐/seek、2h soak。负向：不能通过 URL 注入凭据；不能匿名；不能降级 NTLMv1；CVE 证据未通过则 SMB 禁用。
- **风险 / Spike**。CVE-2025-57632 的当前 pin 回归与带 sanitizer 的验证待验。签名与 seal 已通过 ABI 核对，真实服务端协商与代理吞吐待真机。NTLMv2 的安全性依赖库实现，DFS 与 reparse point 的服务端行为待验证。Kerberos 所需 KDC 配置超出 P1。[K-38 双 ABI 记录](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/K38-libsmb2-20261122.md) · [G-E2 门禁](../GATES.md)

## 9. 供应链、许可证与 CVE

### X-11 FFmpeg/libsmb2/libcurl 许可证/CVE/SBOM

- **优先级 / 里程碑**: P1 · M2
- **验收等级**: E（构建配置/许可证文件/SBOM 可检查）；CVE 修复的真机回归 D
- **用户行为**: 用户不可见。设置“关于/开源许可”可查看 FFmpeg、libsmb2、libcurl 及传递依赖的版本、许可证、源码获取方式；不展示“绝对安全”宣传。发现高危 CVE 时，应用内不弹广告式提示，按发布节奏修复并在更新说明中披露。
- **实现方案**:
  - FFmpeg 使用 LGPL-2.1-or-later 的动态库配置。构建脚本关闭 GPL、非自由组件、自动探测和网络支持。M2 采用 ADR‑006 的禁网 base。应用从网络传给 FFmpeg 的数据通过自定义 AVIO 读取。构建脚本、`config.log`、源码包、NOTICE 和重链接材料随交付记录。[K-37 构建配置](12-build-native.md#k-37-ffmpeg-lgpl-构建配置)
  - libsmb2 使用 LGPL-2.1-or-later，源码包、提交和散列由 K-38 锁定。保留源码、补丁和构建脚本。G-E2 仍为 OPEN，安全回归与 ASan/UBSan PDU 验证通过前 SMB 保持禁用。[K-38 构建配置](12-build-native.md#k-38-libsmb2--libcurl-构建与-pin) · [G-E2 门禁](../GATES.md)
  - libcurl：MIT 风格许可证；**构建 pin 8.23.0（12 §0.2；最低基线 8.19.0）**；`--with-ssl`（OpenSSL 或系统 TLS，二选一并记录）、`--disable-smb --disable-ftp --disable-ldap --disable-telnet --disable-tftp --disable-mqtt --disable-rtsp --without-libssh2 --without-libidn2 --without-libpsl`（其余按 8.23.0 `configure --help` 裁剪；WebDAV 仅需 HTTP/HTTPS）；关闭未使用协议减少 CVE 面；`curl -V` 记录 features。
  - 传递依赖：OpenSSL（Apache-2.0）、zlib、nghttp2（MIT）、brotli（MIT）等，逐一进 NOTICE 与 SBOM；禁止 LGPLv3/GPL 依赖（如 libidn2）除非重新评审。
  - SBOM：CycloneDX 1.6 JSON（或 SPDX 2.3），每 ABI/每次发布生成，字段含 name/version/supplier/hash/PURL/license/source/build flags/patch；CI 用 `syft` + `grype`/`osv-scanner`/`cve-bin-tool` 扫描；高危/严重且可用修复的 CVE 阻断发布（例外需书面风险接受与截止日期）。
  - NOTICE：FFmpeg/libsmb2/libcurl 版权声明、许可证全文、源码下载/获取方式、修改说明；HAP 内“关于”页与安装包根目录各一份。

许可证与义务台账：

| 组件/依赖 | 许可证 | 链接方式 | 义务 | 备注 |
|---|---|---|---|---|
| FFmpeg | LGPL-2.1-or-later | 动态 `.so` | 源码、构建脚本、NOTICE、可重链接材料、修改说明 | 禁 GPL/nonfree/network |
| libsmb2 | LGPL-2.1-or-later | 动态 `.so` | 同上 | CVE 覆盖待验（G-E2）。[K-38 构建配置](12-build-native.md#k-38-libsmb2--libcurl-构建与-pin) |
| libcurl | curl（MIT 类） | 动态 `.so` | 版权与许可声明 | 构建 pin 8.23.0；关闭未用协议（FTP/SFTP/SMB 不启用） |
| libass | ISC | 动态 `.so` | 源码、构建脚本、NOTICE、可重链接材料 | 0.17.x；S-14；M2 前 pin/SBOM |
| FreeType | FTL 或 GPLv2（选 FTL） | 动态 `.so` | 版权与许可声明、NOTICE | 需明确 FTL 选项与构建参数；SBOM |
| HarfBuzz | MIT | 动态/静态 | 版权与许可声明 | 子集化/整形；SBOM |
| FriBidi | LGPL-2.1 | 动态 `.so` | 源码、构建脚本、NOTICE、可重链接材料 | 双向文本；不得静态链入 |
| OpenSSL | Apache-2.0 | 动态/系统 | NOTICE、许可证全文 | 确认实际 TLS 后端；3.5.x LTS pin |
| zlib | zlib | 动态/静态均可 | 声明 | 允许静态 |
| nghttp2 | MIT | 动态/静态 | 声明 | 仅 HTTP/2 需要 |
| brotli | MIT | 动态/静态 | 声明 | 可选 |
| libidn2 | LGPL-3.0 | 不引入 | 若引入需重新评审 | `--without-libidn2` |
| libpsl | MIT | 可不引入 | 声明 | `--without-libpsl` |

G-T2 的 libass 供应链门禁保持 **OPEN**。G-T3 已完成 PGS/VobSub 外挂样本解码和许可溯源。S-12 播放器接入与 G-E4 发行 LGPL 待验。[G-T3 位图字幕设备复验](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/F3-subtitles.md#g-t3-位图字幕设备复验与关闭)

- **HarmonyOS API**: 无直接 API；构建/打包见 12 章 K-37/K-38/K-40。运行时可用 `deviceInfo` 显示版本，不显示构建主机/路径。设备：arm64-v8a 真机为目标；x86_64 模拟器只做 1080p30 H.264 软解功能验证，硬解/吞吐不作为证据。
- **最佳实践**: 许可证合规从“源码 pin + 构建脚本 + NOTICE + 可重链接材料”四件套做起；不要用静态链接 LGPL 库；HAP 签名会阻止用户替换 `.so`，因此必须提供重链接对象/源码与链接脚本（LGPL §6），或与法务确认分发模式；每次升级 FFmpeg/libsmb2/libcurl 重跑 CVE 与许可证扫描；不把“个人使用”当作永久豁免，未来上架必须重新评审；二进制中保留版权字符串。
- **最新特性**。供应链侧无 HarmonyOS API 变化，可利用 API 26 的 `networkSecurity.verifyCertChain` 与 SBOM 工具链提升可验证性。FFmpeg 的 pin 见 K-37。libsmb2 的构建锁定与安全门禁见 K-38。libcurl 8.23.0 的构建值见 12 §0.2。8.19.0 是 libcurl 的最低基线。每次升级必须重跑 SBOM、CVE 与许可证门禁。[K-37 构建配置](12-build-native.md#k-37-ffmpeg-lgpl-构建配置) · [K-38 构建配置](12-build-native.md#k-38-libsmb2--libcurl-构建与-pin)
- **CVE 证据（截至 2026-11，需在 pin 时复核）**:

| 组件 | 条目 | 影响/修复 | 处置 |
|---|---|---|---|
| libsmb2 | CVE-2025-57632 | ≤6.2 堆越界写（chained PDU iovec），CVSS 7.5；6.3 宣称修复（commit `5e75eeb`） | **P0 未决**。当前源码锁定与上游修复已核对，回归与 ASan/UBSan PDU fuzz（F-07）待验。通过前 SMB 保持禁用。[K-38 来源记录](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/K38-libsmb2-20261122.md#来源与修复记录) |
| FFmpeg | CVE-2026-107660 | TLS 主机名校验缺陷（IP 字面量） | `--disable-network` 不编译；若启用 TLS 必须 8.1.3+/9.0.2+ |
| FFmpeg | CVE-2026-107695 | HLS 自引用 Master Playlist 无限循环 | 不编译 HLS 网络代码；8.1.3+ |
| FFmpeg | CVE-2026-107696 | RTSP 重定向/重连无界（9.0.2 仍受影响，待复核） | **M2 不构建 net 变体**；RTSP/RTMP 不进发布；若未来恢复，必须自研重定向上限/超时/URL 校验并留回归证据 |
| FFmpeg | CVE-2026-107677/-107678 | MP4 `pssh` 栈耗尽等 | 8.1.3+/9.0.2+；容器解析限深/限长 |
| FFmpeg | CVE-2026-8461/-12706/-30997/-30998/-30999/-66038/-70629/-70631 | 2026 年多类解码/解复用问题 | 8.1.3+/9.0.2+；SBOM 记录 |
| curl | CVE-2026-4873/-3805/-3784/-3783/-1965 | 连接复用/TLS 要求、SMB UAF、代理凭据、netrc 重定向泄露 | curl 8.19.0+；本项目不用 curl SMB |
| curl | CVE-2025-15224/-15079/-14819/-14524/-14017/-13034/-10966/-10148/-9086/-5399 | libssh/OpenSSL/QUIC/WebSocket/cookie 等 | 8.19.0+；关闭未用协议；不加载 netrc |
| 说明 | 以上 CVE 来自 ffmpeg.org/security.html、curl.se/docs/security.html、CVE 记录与发行版跟踪；提交前用 NVD/OSV 对 pin 版本逐条复核 | | |
- **动效 / 视觉 / 触觉**: N/A（关于页用普通列表，无动效要求）。
- **失败 / 降级**: 扫描工具不可用：CI 失败而不是跳过；SBOM 生成失败：阻断发布；许可证不明：阻断并人工评审；高危 CVE 无修复：禁用受影响功能（如关闭某 demuxer/协议）或延期发布，记录风险接受。
- **性能预算**: 构建产物体积：FFmpeg 动态库按裁剪目标 <8MB/ABI（待实测）；SBOM <2MB；扫描 CI <10 分钟；运行时零开销。
- **测试与验收**: E：`ffmpeg -version` 显示 `--disable-gpl --disable-nonfree --disable-network`；`curl -V` 无 SMB/FTP/LDAP 等未用协议；`readelf -d`/`objdump` 检查依赖；NOTICE 含三库与传递依赖；SBOM 可解析且与二进制哈希一致；CVE 扫描无未接受的高危。D：真机回归受影响格式/协议；升级后播放/seek/字幕/SMB 回归。
- **风险 / Spike**: HAP 签名与 LGPL 重链接要求的法律冲突是最大风险；FFmpeg 9.0.2 的 RTSP CVE 是否仍影响自研网络栈待复核；**构建 pin 为 libcurl 8.23.0**，之后仍可能快速出现新 CVE，需要订阅公告；传递依赖许可证（OpenSSL Apache-2.0、libidn2 LGPLv3）需逐个确认；`--disable-network` 与未来 RTSP/RTMP 自研协议的边界需在 12 章固化。

## 10. 外部入口：深链、Open With、分享

### X-12 URL scheme/深链/分享隐私

- **优先级 / 里程碑**: P0 · M1-C
- **验收等级**: E
- **用户行为**: 其他应用/浏览器通过 `hyplayer://play?...`、`hyplayer://open?...` 或系统“打开方式”把媒体交给本应用；应用先显示来源与目标（主机/文件名/是否需要登录），用户确认后才播放。分享当前媒体时只分享用户选择的文件或脱敏链接；DRM/受保护内容不提供分享/导出；分享链接不含本地路径、SMB 密码、代理 token。
- **实现方案**: `module.json5` 只导出必要的 `UIAbility`，`skills` 中声明 `hyplayer` scheme 的 `play`/`open` host；不使用通配 `*`。入口统一 `DeepLinkParser`：`url.URL` 解析，scheme 白名单 `hyplayer`/`https`（App Linking 另评），host 白名单；参数只接受 `url`/`id`/`title`，长度 ≤4096，单次 percent-decode，拒绝 CRLF/NUL/控制字符；`url` 必须是绝对 URL，scheme 限 `http/https/smb/webdav`；本地文件只接受系统 Want/Open With 授予的 `file://`/`content://`，且用 `fs.open` 验证可读、不拼接路径；深链参数里的 `file://` 一律拒绝，避免任意路径读取；禁止 `javascript:`/`data:`/`intent:`；`userinfo` 一律拒绝；不自动播放，先确认。Open With：`Want.uri` 来自系统，仍需 `fs.openSync(uri)` 验证并复制/引用；不把 URI 当文件路径。分享：`systemShare.ShareController` + `SharedRecord`，`utd` 用 `general.file`/`general.hyperlink`，`uri` 用 `fileUri.getUriFromPath()` 指向沙箱内用户选择的副本；不分享原始 SMB URL；分享链接如需 token，使用一次性、短 TTL、仅接收者可用的导出 token，不复用投屏代理 token。DRM：检测到 DRM/受保护源时禁用分享/导出/截图（与 01/09 章协同）。日志只记录 scheme/host，不记录完整 query。
- **HarmonyOS API**: `@ohos.app.ability.Want`（`uri`、`parameters`）、`UIAbility.onCreate/onNewWant`；`@ohos.app.ability.OpenLinkOptions` @since 12（`appLinkingOnly`、`parameters`）；`UIAbilityContext.openLink()` @since 12；`@ohos.file.fileuri.getUriFromPath()` @since 9/10；`@ohos.file.fs.openSync`；`@ohos.url.URL`；`@hms.collaboration.systemShare`：`SharedData`/`SharedRecord`/`ShareController` @since 4.1.0(11)，`show(context, options)`；`systemShare.ShareControllerOptions` 的 anchor 等 @since 12/23（按 SDK 门控）。URI 授权由系统分享面板/ Want 授权处理，应用不自行扩大权限（具体 grant API 在 SDK 中不可用，待验证）。设备：Share Kit 依赖 HMS Core，phone/tablet/2in1；无 HMS 或分享面板不可用时回退“复制链接/另存为”；TV 不在 M1 承诺。
- **最佳实践**: 所有外部输入按攻击者可控处理；scheme/host 白名单而不是黑名单；路径不拼接、不 `realpath` 后直接打开；深链不触发登录/付费/删除等副作用；分享前显示“将分享什么”；不把 token 放 query（会进历史/日志），必要时放 fragment 但仍在 UI 提示；导出文件名做非法字符过滤；不导出 DRM/解密内容；对 `Want.parameters` 做类型/长度校验，拒绝嵌套对象炸弹。
- **最新特性**: API 12 的 `OpenLinkOptions` 支持 App Linking；API 21 起 `appLinkingOnly` 行为有调整（以 SDK 为准）；API 23 systemShare 新增预览/描述字段，可用于更清晰的分享确认；运行时 `canIUse` 门控，低版本回退自定义 scheme。
- **动效 / 视觉 / 触觉**: 外部打开确认页 250ms 淡入；来源应用图标/名称展示；危险 URL 用红色标签；分享面板使用系统 UI，不自定义仿冒；无震动。
- **失败 / 降级**: URI 非法：Toast“链接无效”，不崩溃；scheme 不支持：提示支持的协议；无读取权限：引导重新选择文件；分享目标不可用：保留“复制链接/另存为”；DRM：提示“受保护内容不支持分享”；token 过期：重新生成，不复用旧 token。
- **性能预算**: 解析 <5ms；确认页 <100ms；分享准备（复制/缩略图）<300ms/100MB；不阻塞冷启动。
- **测试与验收**: E：模糊测试 scheme/host/query（`javascript:`、`data:`、`file:///etc/passwd`、`smb://user:pass@`、`%2e%2e`、CRLF、超长、双重编码）；外部应用构造 Want；Open With 多种文件；分享文件/链接/DRM；检查日志无 query/token；检查分享 URI 不含密码。D：App Linking 域名校验、系统分享面板、跨应用 URI 授权、DRM 内容。
- **风险 / Spike**: 自定义 scheme 可能被其他应用抢注（系统行为待验证）；App Linking 需要域名/签名配置，个人使用可先不上；systemShare 的 URI 授权边界需真机验证；分享代理 token 的生命周期与投屏 token 必须隔离；DRM 分享限制依赖引擎能力（01 章）。

## 11. 实施顺序与交叉依赖

| 顺序 | 工作 | 依赖 | 门禁 |
|---|---|---|---|
| 1 | X-01 权限清单 + 构建期对账；X-02 首启同意闸门 | 无 | 无危险权限；本地零网络 |
| 2 | X-06 日志封装/脱敏/Release 配置 | X-01 | 日志扫描需通过 |
| 3 | X-05 Asset 封装；X-03 PIN/生物识别 | X-01/X-06 | 凭据不落盘、锁屏可恢复 |
| 4 | X-07 cleartext/TLS 策略与错误映射 | X-01 | HTTP 默认拦截 |
| 5 | X-08 代理（与 C-05/C-12 联调） | X-05/X-07 | SSRF/路径/Range 测试需通过 |
| 6 | X-09 DLNA、X-10 SMB | X-07/X-08 | XML/XXE/认证测试需通过；SMB 另需 G-E2 |
| 7 | X-11 SBOM/CVE/许可证 | 构建流水线 | 扫描门禁 |
| 8 | X-12 深链/分享 | X-03/X-05 | 模糊测试需通过 |
| 9 | X-04 完整锁/儿童锁 | X-03/X-05 | 隐藏项全入口过滤 |

以上“门禁”列为目标条件，不代表已通过；G-E2/G-T1/G-T2/G-T10 等证据门禁仍为 OPEN，见 `docs/GATES.md`。

交叉文档：C-05/C-12（09）、N-09/N-10（08）、K-37/K-38（12）、T-08 诊断（13）、X-13/X-14（93）。

## 12. 待验证 / Spike 清单

1. `app.json5` `securityConfig.domainSettings`/`network_config.json` 的唯一读取源、是否支持 IP 字面量与动态 LAN IP；`cleartextTraffic=false` 下投屏代理/DLNA 的实际行为（P0；SEC-045/046/050）。
2. AVPlayer 是否支持自定义 CA/证书固定；HLS/DASH 分片是否复用同一 TLS 会话（X-07）。
3. ArkTS `TCPSocketServer` 的吞吐/背压/并发上限；4K 60Mbps 代理是否必须 native（X-08）。
4. `XmlPullParser` 对 `DOCDECL`/外部实体的默认处理；需用 XXE 样本实测（X-09）。
5. libsmb2 的签名与 seal 接口已通过 ABI 核对。真实协商和 CVE-2025-57632 回归待验（X-10）。[K-38 双 ABI 记录](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/K38-libsmb2-20261122.md)
6. FFmpeg 9.0.2 的 RTSP CVE-2026-107696 在“自研网络栈 + FFmpeg demux”下是否仍可达（X-11）。
7. HAP 签名下的 LGPL 重链接合规方案；是否必须提供对象文件/源码链接脚本（X-11）。
8. `STORE_PERSISTENT_DATA` 的“卸载后保留”是否与产品预期冲突；默认关闭（X-01/X-05）。
9. `setWindowPrivacyMode` 对 PiP/投屏/多窗口的影响（X-03）。
10. systemShare 对沙箱 URI 的授权边界；自定义 scheme 抢注行为（X-12）。

## 13. 证据与来源

- 本机 SDK：`E:\Program Files\Huawei\DevEco Studio\sdk\default\openharmony\ets\api\@ohos.net.networkSecurity.d.ts`、`@ohos.fileshare.d.ts`、`@ohos.security.asset.d.ts`、`@ohos.security.cryptoFramework.d.ts`、`@ohos.userIAM.userAuth.d.ts`、`@ohos.window.d.ts`、`@ohos.net.http.d.ts`、`@ohos.net.socket.d.ts`、`@ohos.xml.d.ts`、`@ohos.hilog.d.ts`、`@ohos.hiviewdfx.hiAppEvent.d.ts`、`@ohos.data.preferences.d.ts`、`@ohos.file.picker.d.ts`、`@ohos.app.ability.Want.d.ts`、`@hms.collaboration.systemShare.d.ts`。
- 本机 SDK 配置：`toolchains\lib\PermissionDefinitions.json`、`toolchains\configcheck\configSchema_rich.json`。
- 本机 Native：`native\sysroot\usr\include\multimedia\player_framework\native_averrors.h`（`AV_ERR_IO_CLEARTEXT_NOT_PERMITTED=5411012` @since 23）、`multimedia\av_session\native_avsession_errors.h`（`6612007` @since 23）、`network\netstack\net_ssl\net_ssl_c.h`（cleartext/cert chain @since 18/20/26）。
- FFmpeg 安全公告：https://ffmpeg.org/security.html （2026 年 CVE 列表与 8.1.3/9.0.2 修复基线；提交前复核）。
- curl 安全公告：https://curl.se/docs/security.html （8.19.0 修复版本与 2025-2026 CVE）。
- libsmb2 6.3 历史发布与现行源码锁定见 K-38。[K-38 来源记录](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/K38-libsmb2-20261122.md#来源与修复记录) · [CVE-2025-57632](https://www.cve.org/CVERecord?id=CVE-2025-57632)
- `app.json5` 配置（含 `debug` 字段）：https://device.harmonyos.com/cn/docs/apiref/harmonyos-guides/app-configuration-file ；Release 调试开关排查：https://developer.huawei.com/consumer/cn/doc/harmonyos-faqs/faqs-project-management-27 。
- 说明：CVE 编号与修复版本会变化，本文记录的是 2026-11-09 的检索结果；发布前必须在 pin 版本上重新跑 NVD/OSV 与 SBOM 扫描。

## 14. 自审与 Review 记录

自审 pass 1（2026-11-09，作者）：

- 完备性：X-01..X-12 共 12 个条目，12/12 均包含 README 第 4 节全部字段；每个条目有 E/D/C 验收、错误码/权限、失败降级、性能预算与风险。
- 技术准确性：逐条用本机 SDK 26 grep 核对；本 pass 修正：`userAuth.getAuthInstance` 已废弃，改为 `getUserAuthInstance(authParam, widgetParam)` @since 10；`getAuthLockState` @since 22（非 26）；`MulticastSocket` @since 11；`TCPSocketServer` @since 10；X-11 单独补“最新特性”字段；curl 裁剪参数改为可核对的 `--without-libssh2` 等。
- 安全红队（本文范围）：SSRF 矩阵、XXE/实体膨胀、LOCATION 伪造、SSDP 伪造/放大、Range 歧义、token 重放/暴力、路径穿越、DNS rebinding、深链 scheme/路径注入、分享 token 泄漏、日志/诊断包泄漏、Asset 卸载保留语义、cleartext 绕过均已有对应处置或标“待验证”。
- 未完成/待独立 review：真机 D 项（后台/PiP/生物识别/SMB 吞吐/投屏代理/证书固定）；`domainSettings` 对 IP/动态 LAN IP 的支持；AVPlayer 自定义 CA/pinning；`XmlPullParser` 对 DTD 的实际行为；libsmb2 6.3 对 CVE-2025-57632 的覆盖；HAP 签名下 LGPL 重链接方案。
- Review 门禁状态：技术准确性“自审通过，待独立复核”；完备性“条件通过（文档级）”；动效/视觉“已给出关键 UI 规格，播放器内部 N/A”；安全/合规“**条件通过（文档级）；未通过真机渗透/供应链/法务**（个人使用边界只降低合规压力，不降低安全要求；上架前必须重审）”；产品/红队“待 93/94 章联动”。
- 本轮独立审核新增/修正：X-01 补 `VIBRATE`；X-07 统一 cleartext 唯一配置源与安全优先裁决；X-08 TTL 统一为 2h、代理路径统一为 `/s/...`、并发/CPU 对齐 93；X-09 增加 XML 字节级预扫描；X-10 libsmb2 6.3 改为“宣称修复、证据未闭环”；X-11 明确 M2 只发布 base、不构建 net 变体，并补 libass/FreeType/HarfBuzz/FriBidi 许可证行。P0/P1 关闭台账见 `docs/REVIEWS.md`。

建议独立 reviewer 优先抽查：X-01 权限表与 `PermissionDefinitions.json` 逐项；X-03 的 Asset/UserAuth 调用顺序与错误码；X-07 的 cleartext 配置与 AVPlayer 错误码；X-08 的代理不变量；X-11 的 CVE/许可证表与构建参数；X-12 的 Want/URI 模糊测试用例。
