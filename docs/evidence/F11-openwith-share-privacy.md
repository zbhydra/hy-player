# F11 Open With / 深链 / 分享 / 隐私锁基础证据

> 任务: M1C-F11（ROADMAP 第18组 分享/Open With/深链；第25组 隐私锁基础）
> 状态: **partial / ready_for_review（E 级，模拟器）**（reviewer BLOCK 修复后）。Open With(file)/hyplayer 深链/热启动替换/非法输入拒绝、系统分享面板、PIN 设置与加盐校验值、最终 HAP 冷启动锁页+窗口隐私模式、5 次错误退避/正确 PIN 解锁（诊断构建 UI）、私密项过滤已实测；最终 HAP 锁页 UI 为 D；系统隐式 Open With/分享目标投递为 D 未验收；content:// 成功打开、英文/深色截图未取得 E 证据，D/C 未验收。
> 日期: 2026-11-12
> 证据等级: **E（模拟器真实构建/安装/交互/截图/日志）**；D/C（真机文件管理器、系统分享目标投递、生物识别、多任务缩略图 OEM 行为）**未验收**。
> 边界: 未修改 `pages/PlayerPage.ets`、`engine/**`、字幕、网络、媒体库导入/元数据核心；PlayerPage 仅通过既有 `LibraryPlayback.consume()/openItem()` 与 route params 被复用。

## 1. 构建 / 安装

| 项 | 值 |
|---|---|
| 独立构建目录 | `entry/build/f11/` |
| unsigned | `entry/build/f11/f11-unsigned.hap`（11,608,688 B） |
| signed | `entry/build/f11/f11-signed.hap`（11,699,879 B） |
| signed SHA-256 | `90ab50aed83e8db5a9c9b29a349ea84ef9e6e6e7ae0650d66a8b799c7597ac01` |
| 签名 | `verify-app success`；`entry/build/f11/sign-f11.sh`（`SIGN_DIR=entry/build/f11/signing`，未复用共享 signing） |
| 构建日志 | `docs/evidence/F11/logs/f11-final-build.log`、`docs/evidence/F11/logs/f11-sign.log`；收口复核 `f11-verify-build.log`（BUILD SUCCESSFUL） |
| 源码清单哈希 | `745be4d10c21f11bbeafb1c2364a0f31adb21184b017426bd842cf90eaecaabf`（`find entry/src ... sha256sum`） |
| 安装 | `hdc -t 127.0.0.1:5555 install -r ...`、`hdc -t 127.0.0.1:10001 install -r ...` 均 `install bundle successfully.` |

设备：

| 设备 | API | 分辨率 | 用途 |
|---|---|---|---|
| `127.0.0.1:10001` | 24 | 1280x2832 | 深链/Open With/非法输入/PIN 设置/锁页隐私模式 |
| `127.0.0.1:5555` | 26 | 2880x1920（横屏 tablet 类） | 分享面板、私密项过滤/搜索/私密项管理、平板截图 |

5557/5559 在本轮收口时不可连接，未取得 tablet/foldable 独立设备截图；5555 的 2880x1920 横屏作为平板类视觉证据并已标注。

## 2. 改动

新增：

- `entry/src/main/ets/features/share/ExternalOpenTypes.ets`、`ExternalOpenParser.ets`、`ExternalOpenService.ets`
- `entry/src/main/ets/features/share/ShareService.ets`
- `entry/src/main/ets/features/privacy/PrivacyLockService.ets`、`PrivacyWindow.ets`、`PrivacyRuntime.ets`、`LockNavigator.ets`、`PrivateMediaService.ets`
- `entry/src/main/ets/pages/PrivacyLockPage.ets`
- 本文件与 `docs/evidence/screenshots/F11/**`、`docs/evidence/F11/logs/**`

修改：

- `entry/src/main/ets/entryability/EntryAbility.ets`：onCreate/onNewWant 接收外部 Want；生命周期驱动应用锁；锁页导航；应用锁启用时后台窗口隐私模式。
- `entry/src/main/ets/pages/Index.ets`：锁定时只渲染中性占位；解锁后才消费 pending 深链；错误 Toast。
- `entry/src/main/ets/pages/LibraryPage.ets`：选中项“分享/私密”入口；私密项从列表/搜索/最近/继续观看/收藏/播放列表详情过滤。
- `entry/src/main/ets/pages/SettingsPage.ets`：隐私分组（应用锁开关、修改 PIN、私密项管理）；PIN 设置/修改/关闭；私密项列表与取消私密。
- `entry/src/main/ets/data/LibraryRepository.ets`：`MediaEntry.privateItem` 字段、`setPrivate()`、`privateItems()`；JSON 兼容旧数据（缺省 false）。
- `entry/src/main/module.json5`：保留 launcher home skill；新增 `viewData` file/content + video/audio UTD/MIME 与 `hyplayer://open` skill；新增 `ohos.permission.PRIVACY_WINDOW`。
- `entry/src/main/resources/base|en_US/element/string.json`：新增 Open With/分享/隐私文案（base/en 各 414 key，已校验 key 对齐）。
- `entry/src/main/resources/base/profile/main_pages.json`：注册 `pages/PrivacyLockPage`。

未修改：`pages/PlayerPage.ets`、`engine/**`、`features/subtitles/**`、`features/network/**`、`features/library/ImportService.ets`、`MetadataService.ets`、`PlaybackHandoff.ets`。

## 3. Open With / 深链

### 3.1 解析与安全校验

`ExternalOpenParser` 只做一次入口解析：

- scheme 白名单：`file` / `content` / `hyplayer`；`hyplayer` 仅 host `open`，path 仅 `''`/`/`/`/play`。
- `hyplayer://open?url=` 的 `url` 仅允许绝对 `http/https`；拒绝 `file/content/smb/webdav/javascript/data/intent`，拒绝 userinfo、fragment。
- 本地 `file/content`：拒绝 query/fragment、userinfo、`%00/%0d/%0a/%2e%2e`、`%2f/%5c`、双重编码 `%25`、解码后 `..` 段、反斜杠、控制字符；`file://` authority 仅允许空/`localhost`/`docs`/`media`/`com.hy.player`，`file://evil.example/...` 拒绝。
- 长度上限 8192；title ≤256；startMs 0..7 天，非法忽略。
- 日志只记录 kind/source/scheme，不记录完整 query/token。
- 不绕过权限：本地文件先 `fs.stat/fs.open`，无权限/不存在即失败；复制走 `.part → fsync → rename` 到应用沙箱，不拼接路径。

### 3.2 路由

- `EntryAbility.onCreate/onNewWant` → `ExternalOpenService.acceptWant()`；pending 队列 + `AppStorage('external.open.seq')`。
- 冷启动由 `Index` 在首帧后消费；热启动 `onNewWant` 直接消费（未锁定时），`Index` watch 兜底。
- 本地文件：复制进沙箱 → `LibraryRepository.addEntry` → 写既有 `library.playback.pending` JSON → `PlayerPage` 的 `LibraryPlayback.consume()/openItem()` 打开，不创建第二个引擎。
- 网络深链：route params `url/title/startPositionMs/hls`，由 PlayerPage 既有 route-param 路径打开。
- 当前页是 `PlayerPage` 时使用 `router.replaceUrl`，避免叠第二个播放器。

### 3.3 实测

| 用例 | 设备 | 结果 |
|---|---|---|
| 冷启动 `aa start -a EntryAbility -U file://com.hy.player/.../sample_video_75s.mp4` | 10001 / 24 | PASS：`ExternalOpen: external open queued kind=local ... scheme=file` → `external file imported type=video bytes=1553304` → `PlayerController: open item id=xmwd0phml21ao ...` → 首帧。截图 `f11-phone-open-file.png`、`f11-phone-open-file-osd.png` |
| 冷启动 `hyplayer://open?url=https%3A%2F%2Fmedia.w3.org%2F...trailer.mp4&title=F11%20DeepLink` | 10001 / 24 | PASS：`queued kind=network source=deepLink scheme=https` → `PlayerPage: PAGE open title=F11 DeepLink` → HTTP 播放。截图 `f11-phone-deeplink-http.png` |
| 热启动（PlayerPage 已在前台）再发 `...title=F11%20Warm%20Two` | 10001 / 24 | PASS：`PAGE open title=F11 Warm Two`，页面被替换而非叠加。截图 `f11-phone-deeplink-warm.png` |
| `hyplayer://evil/path` | 10001 / 24 | PASS（拒绝）：`open_error_host`，Toast“不支持的深链主机或路径”。截图 `f11-phone-invalid-host.png` |
| `hyplayer://open?url=file%3A%2F%2F%2Fetc%2Fpasswd` | 10001 / 24 | PASS（拒绝）：`open_error_scheme`。截图 `f11-phone-invalid-file.png` |
| `hyplayer://open?url=https%3A%2F%2Fuser%3Apass%40example.com%2Fa.mp4` | 10001 / 24 | PASS（拒绝）：`open_error_credentials`。截图 `f11-phone-invalid-creds.png` |
| `file://evil.example/share/a.mp4` | 10001 / 24 | PASS（拒绝）：`open_error_file_network`。截图 `f11-phone-invalid-network-file.png` |
| `hyplayer://open?url=https%3A%2F%2Fexample.com%2F..%2F..%2Fetc%2Fpasswd` | 10001 / 24 | PASS（拒绝）：`open_error_traversal`。截图 `f11-phone-traversal.png` |
| `file://docs/.../does-not-exist.mp4` | 10001 / 24 | PASS（失败关闭）：`external file copy failed code=13900002` → `open_error_copy`。截图 `f11-phone-no-permission.png` |
| 系统隐式 `aa start -A ohos.want.action.viewData -U file://... -t video/mp4` | 10001 / 24 | **未命中本应用**：系统启动 `com.huawei.hmos.hipreview` 图库；module skills 已声明但系统默认关联/选择器未验证，按 D 未验收。 |

### 3.4 未验证 / 风险

- `content://` 成功打开：模拟器无可用且可授权的 content provider；解析器/复制路径支持 content scheme，缺失/无权限时 fail-closed。未取得成功 E 证据。
- 系统“打开方式”选择器与文件管理器实际 Want（scheme/UTD/flag 组合）未验证；隐式 viewData 实测被系统图库接管。
- 外部来源确认页未实现：当前严格白名单 + 应用锁后直接进入 PlayerPage；X-12 的“先显示来源再确认”列为后续 P1/体验项。
- 深链不触发登录/付费/删除；只打开媒体。

## 4. 分享

- `ShareService` 使用 Share Kit `systemShare.SharedData/ShareController`；只传沙箱文件 `fileUri.getUriFromPath()`、title、UTD `general.video/audio`；**不传 sourceUri**（可能是 WebDAV/SMB/HTTP 或带 token），不传凭据。
- 私密项直接拒绝；非视频/音频、缺失沙箱文件跳过并提示。
- `canIUse('SystemCapability.Collaboration.SystemShare')` 不满足时回退 `ohos.want.action.sendData` + `FLAG_AUTH_READ_URI_PERMISSION`；错误码 1003702001/1003702002 映射“类型不支持/IPC 过大”。
- LibraryPage 选中项底栏新增“分享”；多选时批量记录。

实测（5555 / API26，2880x1920）：

- 长按 `sample_video_c` → 选中 → “分享” → 系统分享面板拉起，layout dump 出现“分享”“华为分享”“复制”，日志 `SystemShare: [SystemShareModalIndex] ...`。截图 `f11-tablet-share-panel.png`。
- 未选择具体目标完成跨应用投递（模拟器/时间限制）；**面板拉起 PASS，目标投递与取消路径未 E 验收**，D 未验收。
- 私密项 `sample_video_b` 已从媒体库/搜索过滤，UI 无法选中分享；ShareService 对 `privateItem` 再次拒绝（双层防护）。

## 5. 隐私锁基础

### 5.1 实现

- PIN 4-6 位数字；`cryptoFramework.createRandom().generateRandomSync(16)` 生成 16B salt；`PBKDF2|SHA256`、210,000 次、32B verifier；常量时间比较；PIN 不写日志/AppStorage/明文文件。
- verifier 持久化在应用私有 preferences `hyplayer_privacy`：`lock.enabled/lock.salt/lock.verifier/lock.iterations/lock.failCount/lock.lockedUntil/lock.lastBackgroundAt`。实测文件内容仅 salt + verifier，无 `1234` 明文。
- enabled 但 salt/verifier 缺失时保持 enabled、`verifyPin` 返回 ERROR（fail-closed），无自动禁用/绕过路径；`setPin/disable` 成功后才清除该标志（§8.5）。
- 失败 5 次后 30s 延迟，后续指数退避至 15min；退避持久化。
- 会话：解锁后本次前台会话有效；进入后台立即失效，30s 内回前台保留会话，超过 30s 回前台重新锁；冷启动不继承上次进程的 30s grace。
- 锁页：自绘数字键盘（不依赖第三方 IME）、PIN 圆点、错误抖动、退避倒计时、返回键不可关闭；`window.setWindowPrivacyMode(true)`。
- 应用锁启用时 `onBackground` 打开窗口隐私模式，`onForeground` 在已解锁时关闭；锁页/私密项管理页期间保持开启。
- 私密 overlay：前台信号、tab 可见性变化时重断言窗口隐私模式；后台关闭 overlay 但保持窗口隐私模式；overlay 活跃时 EntryAbility 保持 on（§8.3）。
- 不做生物识别（P1）。

### 5.2 实测

| 用例 | 设备 | 结果 |
|---|---|---|
| 设置 PIN（1234 + 确认） | 10001 / 24 | PASS：`PrivacyLock: pin configured`；preferences 出现 salt/verifier。截图 `f11-phone-pin-set.png`、`f11-phone-lock-enabled.png` |
| verifier 非明文 | 10001 / 24 | PASS：`lock.salt=y8e1...`、`lock.verifier=ikF5...`、`lock.iterations=210000`，无明文 PIN |
| 冷启动锁页 | 10001 / 24 | PASS：`lock loaded enabled=true` → `AceRouter ... pushUrl pages/PrivacyLockPage` → `PrivacyLockPage: lock page shown`；`snapshot_display` 与 `uitest screenCap` 均为全黑（窗口隐私模式生效）。截图 `f11-phone-lock-cold.png`、`f11-phone-lock-cold-uitest.png` |
| 锁页 UI / PIN 校验 | 10001 / 24 | PASS（诊断构建 UI，仅 `PRIVACY_WINDOW_ENABLED=false`）：锁页可见（`f11-phone-lock-page-diagnostic.png`），输入 1234 → `pin verified` → 返回 Index（`f11-phone-final-unlocked.png`）。最终 HAP 的 secure window 阻止 uitest/`uinput` 注入，锁页 UI 标 D；服务层校验在诊断构建实测。 |
| 错误 5 次退避 | 10001 / 24 | PASS（诊断构建 UI）：连续 5 次错误 → `pin rejected failCount=1..5`、`pin delay armed failCount=5 delayMs=30000`，锁页显示“尝试次数过多，请 30 秒后重试”（`f11-phone-final-lockout.png`）；30s 后输入正确 PIN → `pin verified`，返回 Index（`f11-phone-final-unlocked.png`）。 |
| 解锁后返回 | 10001 / 24 | PASS（诊断构建）：修复 `depth>1 → back，否则 clear+replaceUrl(Index)` 后，解锁返回 Index 媒体库（`f11-phone-final-unlocked.png`）。 |
| 私密项标记 | 5555 / 26 | PASS：长按首项 → 私密 → 媒体库“共 5 项”，`sample_video_b` 消失。截图 `f11-tablet-private-filter.png` |
| 搜索过滤 | 5555 / 26 | PASS：搜索 `sample_video_b` → “共 0 项”“没有匹配的媒体”。截图 `f11-tablet-private-search-empty.png` |
| 私密项管理页 | 5555 / 26 | PASS（布局+隐私模式）：layout dump 显示 `sample_video_b` 与“取消私密”；`window privacy mode=on`，截图全黑。截图 `f11-tablet-private-manager-privacy-mode.png` |
| 最近任务缩略图 | — | 应用锁启用时后台设置 `setWindowPrivacyMode(true)`；OEM 多任务缩略图行为 **D 未验收** |
| 通知/AVSession 标题过滤 | — | **已实现（§8.4）**：私密项 title 改为“私密媒体”、artist 置空，metadata signature 含 private 标志；通知/锁屏/媒体中心不再显示真实标题。E 级系统媒体卡截图未单列，真机 D 未验收 |

说明：最终 HAP `90ab50ae…` 冷启动实测 `lock loaded enabled=true` → `lock page shown`，`snapshot_display` 全黑（`f11-phone-final-lock-privacy-mode.png`），窗口隐私模式生效。锁页 UI/错误退避/解锁使用诊断构建（仅关闭窗口隐私模式，其余代码相同）取得 E 证据；最终 HAP 的 secure window 阻止坐标/键盘注入，锁页 UI 标 D。

## 6. 截图

目录：`docs/evidence/screenshots/F11/`；SHA-256 清单：`docs/evidence/F11/logs/screenshots.sha256`。

| 文件 | 内容 |
|---|---|
| `f11-phone-open-file.png` / `f11-phone-open-file-osd.png` | file:// Open With 冷启动进入 PlayerPage / 控制层 |
| `f11-phone-deeplink-http.png` | `hyplayer://open?url=` 网络深链播放 |
| `f11-phone-deeplink-warm.png` | 热启动替换为 F11 Warm Two |
| `f11-phone-invalid-host/file/creds/network-file/traversal.png` | 非法 scheme/host/凭据/网络 file/穿越 拒绝 Toast |
| `f11-phone-no-permission.png` | 不存在/无权限文件失败提示 |
| `f11-phone-pin-set.png` | 设置应用锁 PIN（4-6 位） |
| `f11-phone-lock-enabled.png` | 设置页应用锁开启、修改 PIN、私密项入口 |
| `f11-phone-lock-cold.png` / `-uitest.png` | 冷启动锁页窗口隐私模式：两种截图均为全黑（证明 secure window） |
| `f11-phone-final-lock-privacy-mode.png` | 最终 HAP `90ab50ae…` 冷启动锁页窗口隐私模式，全黑 |
| `f11-phone-final-lockout.png` | 诊断构建 5 次错误后 30s 退避文案 |
| `f11-phone-final-unlocked.png` | 诊断构建 30s 后正确 PIN 解锁返回 Index |
| `f11-phone-lock-page-diagnostic.png` | 诊断构建（仅关闭窗口隐私模式）的锁页 UI |
| `f11-tablet-private-filter.png` | 私密项后媒体库 5 项 |
| `f11-tablet-private-search-empty.png` | 搜索私密项无结果 |
| `f11-tablet-private-manager-privacy-mode.png` | 私密项管理页（窗口隐私模式，截图全黑） |
| `f11-tablet-share-panel.png` | 系统分享面板（华为分享/复制） |
| `f11-tablet-5555-launch.png` | 5555 final HAP 启动媒体库 |

## 7. 残余风险 / 未验收

1. **content:// 成功路径**、系统 Open With 选择器/文件管理器 Want、跨应用 URI 授权：D/未验证；隐式 viewData 实测被系统图库接管。
2. **最终 HAP 锁页 UI 未自动操作**：窗口隐私模式阻止 `uitest`/`uinput` 注入；锁页 UI、5 次错误退避与解锁在诊断构建（仅关闭窗口隐私模式）取得 E 证据，最终 HAP 冷启动锁页+全黑截图+`lock page shown` 日志已取得；最终 HAP 的锁页 UI 仍需人工/真机复核（D）。
3. **PIN verifier 存储**：当前为应用私有 preferences 的 PBKDF2 加盐哈希（非明文）；迁移 Asset Store 为 P1 加固项。
4. **私密项是元数据级隐藏**，不移动/不加密文件；文件管理器/其他播放器仍可访问。缩略图文件未删除，只是 UI 不展示。文件页/最近/搜索/播放列表可见计数已按 §8.1/§8.2 过滤私密项；播放列表计数不再泄露私密项数量。
5. **分享只验证了面板拉起**，未选择目标完成投递；系统分享对沙箱 URI 的授权边界需真机 D。
6. **通知/最近任务**：应用锁启用时后台窗口隐私模式可遮挡最近任务缩略图；AVSession/通知标题已按 §8.4 过滤（私密项显示“私密媒体”）；OEM 多任务缩略图行为仍 D 未验收。
7. **英文/深色/无障碍**：新增 base/en 文案 key 对齐（414/414），但未取得英文/深色截图；锁页读屏未验证。
8. **D/C 未验收**：真机生物识别、最终 HAP 锁页 UI、系统隐式 Open With、文件管理器 Open With、系统分享目标投递、OEM 多任务缩略图均未验收。


## 8. Reviewer BLOCK 修复（2026-11-12）

1. **FilesView/最近/搜索一致过滤**：`FilesView.refreshEntries()` 与 `playEntry()` 均改为 `PrivateMediaService.visible(repo.items())`；文件页最近卡片、计数、播放队列不再包含私密项。
2. **播放列表可见计数**：`LibraryPage.visiblePlaylistCount()` 只统计非私密条目；播放列表卡片与“加入播放列表”列表均使用可见计数，不再泄露私密项数量。
3. **私密 overlay 生命周期**：新增 `PrivacyUiState` + AppStorage 前台/后台信号；`SettingsContent` 在 foreground 信号、tab 可见性变化时重断言 `setWindowPrivacyMode(true)`；后台信号关闭 overlay 但保持窗口隐私模式（EntryAbility 在 overlay 活跃时也保持 on），避免最近任务缩略图泄露标题。`EntryAbility.onForeground` 仅在“已解锁且无 overlay”时关闭隐私模式。
4. **AVSession 元数据过滤**：`AVSessionBridge.updateMetadata()` 查询 `LibraryRepository`，私密项 title 改为“私密媒体”、artist 置空，metadata signature 包含 private 标志；通知/锁屏/媒体中心不再显示真实标题。
5. **verifier 缺失 fail-closed**：`PrivacyLockService` 在 enabled 但 salt/verifier 缺失时不再自动禁用锁，而是保持 enabled、`verifierMissing=true`，`verifyPin` 返回 ERROR，无绕过路径；`setPin/disable` 成功时才清除该标志。
6. **最终 HAP 锁页/退避证据**：为锁页增加硬件/数字键盘 `onKeyEvent`（KEYCODE_0..9、NUMPAD、ENTER、DEL）；最终 HAP 的 secure window 仍阻止 `uitest`/`uinput` 注入，因此用诊断构建（仅 `PRIVACY_WINDOW_ENABLED=false`）完成 5 次错误、30s 退避、正确 PIN 解锁的 E 证据；最终 HAP 冷启动锁页 + 全黑截图 + `lock page shown` 日志作为窗口隐私模式证据。锁页 UI 在最终 HAP 上标 D。
7. **口径**：显式 `aa start -a EntryAbility -U file/hyplayer` PASS；系统隐式 Open With（实测被 `hipreview` 接管）、系统分享目标投递仍 D；D/C 不签收。
