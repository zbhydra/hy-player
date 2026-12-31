# HyPlayer 后继 AI 交接文档

> 2026-12-31 归档说明。旧验收材料已移出当前分支，文内旧报告链接指向归档前的 Git 版本。[查阅办法](../README.md#历史验收材料)。原报告仅对应当时的构建。

> 版本 v3.7（2026-11-22，WebDAV、播放器、TMDB、Native 与证据检查）
> 17:05 集成基线已验签及模拟器复验。验收范围包括 G-20 快捷键、P-13 拖动预览和 P-14 文件截图。[G-20、P-13、P-14 复验](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/G20-player-regression-20261122.md)
> 2026-11-23 复核修正下列 11 月 17 日暂停点的 P-12 归属。`4ea51c5f` 仅有撤销结果画面，其余留存截图分属此前安装。`TC-P12-001` 待同构建验收。[P-12 截图与安装归属](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/M2-skip.md#3-历史设备截图与安装归属)
> 2026-11-17 暂停点: P-12 跳过片头/片尾 E 设备行为完成（签名 4ea51c5f，10 图），代码复核第 19 轮 PASS（无 P0/P1，2 P2 残余）；引擎改为一次 open 一个 AVPlayer。最终源码 cf90f4ac 的 unsigned a52477c8 因无 keystore 密码未安装，最终版未设备回归，P-12 `[~]` 不整项签收；L-10 收藏/合集 E 子范围 PASS_WITH_NOTES（04eef32d，8 轮无 P0/P1，P2 后台元数据提交）；S-13 TTML E 子范围（76ecfb14）；P-15 书签 E；L-06 缩略图 E 子范围；X-13/X-14 安全子范围、整项 OPEN；L-13 子范围、L-19/L-20 E；L-18 E 完成、D 未验收。P-13 拖动预览 E 子范围代码+静态复核 PASS（3 轮无 P0/P1；unsigned b601241d，源码 b3c613d2）但因无签名凭据未设备验证，D 性能未验收，`[~]`。P-14 截图文件保存子范围代码+静态复核 PASS（2 轮无 P0/P1；unsigned a1948368，源码 03a49f42）但因无签名凭据未设备验证，相册/DRM/HDR/OSD/隐私锁未覆盖，`[~]`。P-12 后续补丁（teardown release 一次退避重试 + 显式再次 release 重试、ProbePage release 失败保留 raw fd）独立复核 P1 已闭合（2 P2 残余）；当前源码 28491781 的 unsigned 402694ca 未签名/未设备验证（artifacts/m2current-SHA256SUMS.txt）。下一步按 ROADMAP 选 E 项或 D/未复核面。
> 读者: 接手本项目的后继 AI/工程师。
> 定位: 个人使用/内部测试的 HarmonyOS 原生播放器；E 级模拟器证据已大量具备，**D/C（真机/硬件/外设/真实网络）未签收**。
> 唯一进度源: `docs/ROADMAP.md`。本文只做交接索引与操作说明，不替代 ROADMAP/证据文档。

---

## 0. 集成交接

17:05 的调试包见播放器复验，16:31 的包记录鉴权 WebDAV 与 TMDB 安装。双 ABI 和证据检查的待验项见对应记录。[N-07 验证](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/N07-webdav-seekable-20261122.md) · [L-17 TMDB 验证](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/M2-tmdb.md) · [K-38 ABI 验证](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/K38-libsmb2-20261122.md) · [T-15 核验](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/T15-evidence-check-20261122.md) · [G-20、P-13、P-14 复验](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/G20-player-regression-20261122.md)

### 既往功能级验收

M1-C P0 功能面（F1-F12）已在 API26 模拟器完成 E 级验收；M1Cv2 文案/可见 P1 已独立复核 `PASS_WITH_NOTES`。M2 F8（WebDAV/DLNA mock）E 完成；M2.2a 海报墙（L-16/V-08）E 级 PASS_WITH_NOTES（独立复核无阻塞，`[~]`，11 图）；M2.2b L-17 本地 NFO/手动封面 E 级 PASS_WITH_NOTES（独立复核最终无 P0/P1 阻塞，P1 选中栏/证据链已修复重拍，`[~]`，16 图，HAP `333f992c…`）。M2.2c L-19 下载/离线 **E 级 PASS_WITH_NOTES（独立完整复核通过）**：v14 5c4ca6cc 14 图，per-id 串行化/失败门禁/回滚；cap、暂停 3%→继续 1%、404→Retry、校验、删除、重启、离线通过；残余 P2 staging/有界过滤。断点续传、后台/杀进程/1GB/断网/磁盘满/切网 D 未验收。L-20 备份/恢复 **E 级 PASS_WITH_NOTES**（b9db68ba，47 图，无 P0/P1；残余 P2 + 回滚注入缺口）。L-18 Wi-Fi 传输 **E 实现完成（3ca41678，3 图，独立复核 4 轮 PASS_WITH_NOTES，无 P0/P1；D 未验收）**。L-13 M3U/PLS **E 子范围 PASS_WITH_NOTES**。已验库内逐项导入、外部 FILE 授权与公开 HTTPS 持久化播放。FOLDER、相对目录及当前包 PLS 待验。X-13/X-14 安全 **E 子范围 PASS_WITH_NOTES**（53237b9d；代理/DLNA/投屏/凭据/供应链未复核，整项 OPEN）。L-06 缩略图 **E 子范围 PASS_WITH_NOTES**。`7a8a3f6d` 验证系统导入、再生成、海报回显和 MP3 内嵌封面。P-15 保留书签列表、删除、跳转和导出记录。正式 E 用例待确认同构建新建书签与独立续播。[P-15 历史取证](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/M2-bookmarks.md#2-历史设备记录与归属) S-13 TTML **E 子范围 PASS_WITH_NOTES**（文本子集/DTD 拒绝；完整 XML/样式未实现）。L-19 的 D 级后台/杀进程/真实断点/1GB/磁盘满/切网未验收；不得宣称断点续传/后台下载已验收。PhotoViewPicker 真实选中与 100 条批量仍是 P1，在线匹配见 [L-17 TMDB 验证记录](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/M2-tmdb.md)。SMB、投屏、PGS/libass、真实 NAS/DLNA、HDR/DRM、真机性能均受证据门禁或设备限制，**不得宣称完成**。

接手前先读：

1. `docs/ROADMAP.md`（§5.1 28 组状态、§7 进度日志、§11 风险）——唯一进度源。
2. `docs/ARCHITECTURE.md`（三引擎、SurfaceLease、PlaybackClock、安全边界）。
3. `docs/DECISIONS.md`（ADR-001..011；AVPlayer 默认、B/C 边界、投屏走 mediaUri+LAN 代理、FFmpeg LGPL 等）。
4. `docs/GATES.md`（G-E1..G-E9 / G-T1..G-T10 全部 OPEN；未关闭的功能不得默认启用/对外宣称）。
5. `docs/EXECUTION_PLAN.md` + `docs/EXECUTION_STATE.md`（波次/任务状态）。
6. 查阅 14:51 集成、M1Cv2 与海报墙验收。[2026-11-22 集成记录](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/M2-integrated-audit-20261122.md) · [M1Cv2 集成](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/M1Cv2-integration.md) · [海报墙](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/M2-poster-wall.md)
7. `docs/research/00-feature-inventory.md` 及域文档（功能定义与实现调研，不是进度源）。

---

## 1. 环境与固定路径

- 主机: Windows 11，Git Bash（POSIX sh）；项目路径 `E:/work/project/hy-player`（无 git 仓库，不能靠 commit 回滚）。
- DevEco Studio: `E:\Program Files\Huawei\DevEco Studio`；SDK/compileSdk 26.0.0；hvigor 6.26.9；ohpm 26.0.0.630；OHOS clang 15.0.4；CMake 3.28.2；Ninja 1.13.2。
- MSYS2: `C:\tools\msys64`（make 4.4.1、nasm 3.02 已装）。
- 每次新 shell 先执行：
  ```bash
  cd E:/work/project/hy-player
  source scripts/env.sh
  ```
  该脚本只改当前 shell 的 `DEVECO_SDK_HOME/NODE_HOME/JAVA_HOME/MSYS2_HOME/PATH`，不写系统环境变量。
- 验证：
  ```bash
  hdc list targets
  hdc -t 127.0.0.1:10020 shell snapshot_display -f /data/local/tmp/probe.jpeg
  ```

### 1.1 模拟器/设备映射（先实测，不要只信端口）

| 端口（当前） | 角色 | 备注 |
|---|---|---|
| 10020 | phone `M0_Phone_Land` | 1320x2232；主手机流程 |
| 10021 | 2in1 `M1_2in1` | 3120x2080；窗口/横屏 |
| 10055 | tablet `M0_Tablet` | 2880x1920；端口可能因重启变为 5557 |
| 10057 | foldable `M0_Foldable` | 展开 2210x2416；端口可能变为 5555 |
| 5559 | phone | 历史上被 `com.telegram.haos` 抢占，**尽量避开** |
| 10001/5555/5557 | 旧端口/备用 | 可能离线或重分配；使用前核对 UDID/分辨率 |

规则：
- 端口会自动重分配；每次先 `hdc list targets`，再用 `snapshot_display` 分辨率 + UDID 核对身份（[DEVICE-IDENTITY-AUDIT.md](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/DEVICE-IDENTITY-AUDIT.md)）。
- 不要用 5559 做证据；若它被 Telegram 占用，换机，不要用 Telegram 画面冒充。
- 2in1/折叠屏的窗口形态差异（最大化/拖拽/分屏/cover/半折）目前仍是 D/P1，不能由默认展开态外推。

### 1.2 构建、签名、安装

```bash
cd E:/work/project/hy-player
source scripts/env.sh

# 1) clean + assemble（每个任务用独立产物目录，避免并行 clean 互删）
hvigorw clean --no-daemon
hvigorw assembleHap --mode module -p product=default -p buildMode=debug --no-daemon

# 2) 拷贝 unsigned（按任务命名，例如 m2poster）
mkdir -p entry/build/<unit>
cp entry/build/default/outputs/default/entry-default-unsigned.hap \
   entry/build/<unit>/entry-default-unsigned.hap

# 3) 签名（密码只经环境变量提供，绝不写入仓库/日志/截图）
OHOS_SIGN_KEYSTORE_PWD=<SDK demo keystore password> \
  bash scripts/sign-debug.sh \
  --unsigned entry/build/<unit>/entry-default-unsigned.hap \
  --out entry/build/<unit>/entry-default-signed.hap \
  --device-id <UDID>  # 可省略，脚本会自动检测在线设备

# 4) 安装
hdc -t 127.0.0.1:10020 install -r entry/build/<unit>/entry-default-signed.hap
```

注意：
- `hvigorw assembleHap` 会清理 `entry/build/default/outputs`；签名输出必须放到 `entry/build/<unit>/`，不要放回 default。
- **不要两个 worker 同时 clean/build**。上一次 M1Cv2 的并行 clean 删掉了 `entry/build/m1cv2fix/` 的 signed HAP，只留下日志/截图；并发构建前先协调或串行。
- 构建后记录：
  ```bash
  sha256sum entry/build/<unit>/entry-default-unsigned.hap
  sha256sum entry/build/<unit>/entry-default-signed.hap
  find entry/src -type f -print0 | sort -z | xargs -0 sha256sum | sha256sum  # 源码清单 hash
  ```
- 无 git 时源码 hash 是唯一基线；改动前可先复制 `entry/src` 或至少记录 hash。
- 阶段结束后，保留验收与复现所需的 HAP、日志和源码清单，清理本阶段在 `.tmp` 中可重建的构建镜像和缓存。设备试验结束时，清理本轮创建的测试数据和端口转发。

### 1.3 截图/视觉证据

```bash
HDC="$(command -v hdc)"   # source env.sh 后
"$HDC" -t 127.0.0.1:10020 shell snapshot_display -f /data/local/tmp/shot.jpeg
"$HDC" -t 127.0.0.1:10020 file recv /data/local/tmp/shot.jpeg ./shot.jpeg
```

- 原始图保存到 `docs/evidence/screenshots/<unit>/`；不要裁剪/拼接/PS。
- 每张图记录：设备/端口/UDID、分辨率、时间、页面/状态、尺寸/字节/SHA256。
- 视觉 reviewer 必须用图像读取能力逐张看：黑屏、纯彩条、浏览器/Telegram 前台、裁切、重叠、溢出、安全区/刘海、触控目标 <44vp、暗色对比度、错误空态、列数/比例。
- `snapshot_display` 对后缀敏感（历史上 `.jpeg` 更稳）；PNG 可在本地转码，保留原始 JPEG。

---

## 2. 证据等级与门禁（硬规则）

- **E**：模拟器真实构建/安装/交互/截图/日志可复现；只覆盖 1080p30 H.264 软解范围内的功能/状态机/UI。
- **D**：真机/硬件/外设/真实网络；需要固定环境、≥5 次、原始数据。模拟器不能替代。
- **C**：能力探测 + 降级；无真机时最多做探测，不能写“通过”。
- `G-E1..G-E9`、`G-T1..G-T10` 全部 OPEN（见 `GATES.md`）；对应功能默认关闭/隐藏/标“未验收”：
  - G-E2：SMB/libsmb2 CVE 未闭环 → SMB 保持禁用。
  - G-E1/E5/E7：LAN 明文/投屏代理/4K60 吞吐 → DLNA/投屏不宣称。
  - G-E3：FFmpeg net 变体不构建；RTSP/RTMP 归 M3。
  - G-T2/T3：libass/PGS/VobSub 供应链/样本未闭环。
  - G-E4 保持 OPEN。arm64 通过主机重链接及验签，x86_64 SDK 模拟器已加载替换库。发行材料、arm64 真机及法务仍待验，分发受门禁约束。[重链接与运行验证](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/GE4-HAP-relink-20261123.md)
- 任何文档不得把 OPEN 门禁写成“已修复/已通过”；不得用“代码写完”替代 E/D/C 证据。
- 隐私/安全：不申请 `READ_IMAGEVIDEO/READ_AUDIO`；私密项在库/搜索/历史/播放列表/AVSession 全链路过滤；日志脱敏；不记录密码/令牌/签名口令。

---

## 3. 代码地图

```
entry/src/main/ets/
  engine/            AvPlayerEngine.ets, PlayerController.ets, SurfaceLease.ets,
                     MediaSourceResolver.ets（Engine A 正式实现；接口冻结）
  core/player/       PlayerTypes.ets（MediaSpec/PlaybackSnapshot/错误分类）
  core/session/      AVSessionBridge, BackgroundTaskController, PlaybackSessionService
  core/metrics/      PlayerMetrics.ets
  core/capability/   CodecCapability.ets（NAPI 能力探测）
  pages/             PlayerPage, LibraryPage, SettingsPage, HomePage, Index,
                     CapabilityPage, PrivacyLockPage, ProbePage, SurfaceLeasePage
  features/library/  ImportService, MetadataService, PlaybackHandoff, Formatters,
                     components/MediaCard.ets,
                     components/PosterCard.ets（L-16 新增）,
                     components/PosterDataSource.ets（LazyForEach）
  features/player/   PlaybackExtras.ets（A-B/章节/媒体信息）
  features/subtitles/ 解析器/SubtitleController
  features/network/  WebDavClient, DlnaClient, NetworkProxy, NetworkView
  features/share/     ExternalOpenService/Parser
  features/privacy/   PrivateMediaService
  data/              LibraryRepository.ets（JSON 持久化，v2 增 posterPath）,
                     SettingsRepository.ets（ListViewMode LIST/GRID/POSTER）,
                     NetworkRepository.ets
  theme/             Tokens.ets（颜色/字号/libraryGridColumns/libraryPosterColumns/动效）
entry/src/main/cpp/  NAPI/能力探测；thirdparty/<abi> 为 FFmpeg/libsmb2/libcurl/OpenSSL 静态库
entry/src/main/resources/base|en_US/  中英文资源（所有新 UI 文案必须成对）
docs/               ROADMAP/ARCHITECTURE/DECISIONS/GATES/EXECUTION_*/REVIEWS/evidence/research
scripts/            env.ps1/env.sh, bootstrap-windows.ps1, sign-debug.sh, native/*.sh
```

- 所有播放都走 `PlayerController`/`AvPlayerEngine`（Engine A）；不要新建第二套播放状态机。
- Surface 用 `SurfaceLease` 的 leaseId/epoch/pin/lost/rebind；不要把 surfaceId 当全局缓存。
- 媒体库只保留沙箱副本；`sourceUri` 只是来源证据，不保证可重读。
- 字幕/章节的 fd 读取注意 `fs.read options.offset` 是**绝对文件偏移**（FdChapterSource 已修）。

---

## 4. 集成基线与历史验收

- 按 §1.2 安装前，从归档目录运行 `sha256sum --strict -c g20-SHA256SUMS.txt` 核对 17:05 调试包。[G-20、P-13、P-14 复验](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/G20-player-regression-20261122.md) · 调试 HAP `g20-5fd4ea98-signed.hap`（包体未入库） · [SHA-256](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/artifacts/g20-SHA256SUMS.txt)
- 14:51 构建保留联网设置、深链和 M3U 导入的历史验收。[2026-11-22 集成记录](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/M2-integrated-audit-20261122.md)

- M1-C（F1-F12）：E 级完成，PASS_WITH_NOTES；证据 [M1C-integration.md](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/M1C-integration.md)、`M1Cv2-integration.md`。
- M1Cv2：文案/P1 复核通过；残余 P1：
  - 英文 locale 下播放器“播放设置”子面板仍中文（More 根 sheet 已英文化）。
  - network 动态 toast/无障碍文案仍中文。
  - More 的“测试片源”和 rawfile 探针仍在生产 HAP（发布前门禁/移除）。
  - 章节 sheet 复位依赖 30ms 定时器；容器回退顺序可能被 `spec.title` 干扰。
  - 旧 `m1cv2fix` signed HAP 被并行 clean 删除；日志/6 张截图保留。
- L-19 v14 历史验收产物：`entry/build/l19fix14/entry-default-signed.hap`（`5c4ca6cc…`，8,421,209 B；unsigned `38562c8a…`；源码 `38904bb5…`；E 级 PASS_WITH_NOTES，残余 P2）。 持久副本 `docs/evidence/artifacts/m2download-5c4ca6cc-signed.hap`/`-unsigned.hap`；证据 `m2download-final-install-v14.log`、`m2download-http-v14.log`、`m2download-delete-v14.log`、`m2download-offline-play-v14.log`、`m2download-v14-*.json`、`m2download-sign-v14.log`、`m2download-SHA256SUMS.txt`；证据文档 [M2-download.md](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/M2-download.md)、`M2-download-review.md`。历史候选 `a3fb2302`、`8647975c`、`aa93a901`、`93b06ec2` 保留但不作为最终证据。上一阶段 `entry/build/m2nfo/entry-default-signed.hap`（`333f992c…`）及持久副本保留；`entry/build/m2poster/entry-default-signed.hap`（`2b901dda…`）及旧 HAP `afe95555…` 保留。
- M2 F8：WebDAV/DLNA mock E；真实 NAS/DLNA/SSDP/吞吐 D 未验收。
- M2.2a L-16/V-08：**E 级 PASS_WITH_NOTES（独立复核无阻塞，`[~]`）**。三视图 list→grid→poster 持久化；phone 竖屏 2 列、tablet 6 列、foldable 展开 3 列/折叠 2 列、2in1 窗口 6 列，2:3 比例 1.498–1.501；LazyForEach/PosterDataSource、首屏 150ms+4vp、reduceMotion、点星不播放/长按多选/空态/私密过滤通过。最终 signed HAP `2b901dda…`（8,024,978 B），持久副本 `docs/evidence/artifacts/m2poster-2b901dda-signed.hap` + `m2poster-final-install.log` + `m2poster-final-install-check.log`（汇总 `m2poster-SHA256SUMS.txt`；后者确认 10055/10057 安装后仍为 poster）；11 图 [screenshots/M2/poster/](https://github.com/zbhydra/hy-player/tree/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/screenshots/M2/poster)。残余 P1：phone 横屏短视口标题/时长需滚动、缺失文件角标未设备实测、foldable 半折无独立 hinge、2in1 最大化/拖拽/分屏、reduceMotion 帧级证明、读屏运行时 D。详见 [M2-poster-wall.md](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/M2-poster-wall.md) §7/§11。
- M2.2b L-17 本地 NFO/手动封面：**E 级 PASS_WITH_NOTES（独立复核最终无 P0/P1 阻塞，`[~]`）**。最终 signed HAP `333f992c…`（8,128,122 B），持久副本 `docs/evidence/artifacts/m2nfo-333f992c-signed.hap`、`m2nfo-build.log`、`m2nfo-sign.log`、`m2nfo-install.log`、`m2nfo-library-v3.json`、`m2nfo-library-priority.json`、`m2nfo-hilog.txt`、`m2nfo-restart.log`、`m2nfo-covers.txt`；16 图 [screenshots/M2/nfo/](https://github.com/zbhydra/hy-player/tree/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/screenshots/M2/nfo)。NFO ≤2 MB/DTD/ENTITY/XInclude/深度节点防护、CN/EN/JP/UTF-16/BOM/嵌套评分/字段优先级、v3 落库、封面先落库再按 id 回滚、重启保持；1/2 选中栏均无溢出、7/5 个操作首屏可见。残余 P1：PhotoViewPicker 真实选中未设备实测（模拟器图库空）、100 条批量未实现/未测；在线匹配见 [L-17 TMDB 验证记录](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/M2-tmdb.md)。详见 [M2-nfo.md](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/M2-nfo.md) §7/§11。
- M2.2 S-13 TTML：**E 子范围 PASS_WITH_NOTES（独立复核 4 轮，无 P0/P1）**。HAP `76ecfb14…`（8,855,949 B）、unsigned `36423eb6…`、源码 `602d1d01…`；5555 安装；3 图 `screenshots/M2/subtitle/`；证据 `M2-ttml.md`、`M2-ttml-review.md`、`artifacts/ttml-*`、`ttml-SHA256SUMS.txt`。文本子集 `<p begin/end/dur>`/`<br/>`/实体、样式简化提示、线性扫描/4 行/严格时间、DTD/ENTITY 拒绝；demo 3 cues/1.7s 显示/恶意样本 toast。**完整 XML/CDATA/嵌套 p/嗅探边界/30fps/样式区域未实现**。
- M2.2 P-15 书签保留历史列表、删除、跳转和 JSON 导出记录。签名包 `3c67ce5f` 有成功安装回执，截图运行构建待确认。独立代码复核四轮无 P0/P1。`TC-P15-001` 待同构建新建书签与独立续播记录。[P-15 历史取证](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/M2-bookmarks.md#2-历史设备记录与归属)
- L-06 缩略图 E 子范围通过。7a8a3f6d 已验证 Picker 导入、视频封面、滚动回显、重新生成和 MP3 内嵌封面。大媒体库、存储压力、实机并发和 HDR 待验。[L-06 验证](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/M2-thumbnail.md)
- K-15 / S-04 的容器探针 v2 通过 11 个用例，连续视频探针 v2 通过 4 个用例。AAC Sink v5 和 Decode v5 通过对应探针，独立音画 v3 通过 24 帧采集与音频尾部验证。生产 Engine B 路由、API 20 与真机播放待验。[S-04 / K-15 探针](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/S04-K15-native-probe-20261122.md)
- G-19 的 0cd691a5 验证触觉开关，e9ff9cf0 验证音效开关及 SDK 播放完成回调。实听、真机触觉与底栏触控锁入口待验。[G-19 播放反馈](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/G19-haptics-20261122.md)
- N-18 的 4be38724 补验系统保存 410 字节诊断 JSON，已检查原始 URL、IP 和 DNS 字段。吞吐和异常连接待补。[N-18 网络诊断](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/N18-network-diagnostics-20261123.md)
- N-04 的 64befa55 已验主包 HTTPS 首帧及 EOF、明文 HTTP 拒绝和本地 FD 回归。回环断流与 404 来自独立探针，真机 D 待验。[N-04 HTTP-FLV 验证](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/N04-http-flv-20261123.md#主包-https-直播入口)
- T-08 的 a6c3f2b3 验证详细 ZIP 保存与 CRC，4be38724 验证预览说明在基础和详细之间双向更新。真机日志与分享待验。[T-08 播放诊断导出](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/T08-playback-diagnostics-20261123.md)
- T-01 的 f8bd6615 验证繁体即时切换、冷启持久化与恢复跟随系统。全界面和真机 D 待验。[T-01 繁體中文切换](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/T01-language-switch-20261123.md)
- T-12 的 a0c8b0a9 验证中档及预取开关、恢复自动和本地首帧。5／30 分钟和变更上限来自宿主测试，真机热节流待验。[T-12 自动分级验证](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/T12-adaptive-performance-20261123.md)
- S-06 独立 v6 验证本地 SRT 播放及暂停避让。DASH #2 的独立 v4 结果已归档，DASH 可见覆盖、双轨和主包待验。[S-06 独立探针](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/F3-subtitles.md#2026-11-23-s-06-独立字幕探针)
- P-11 的 4565f332 验证自然连播、尾项结束及询问取消。倒计时到期、循环、退出及单文件覆盖待补。[P-11 结束行为](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/M2-playlist.md#p-11-播放结束行为)
- L-12 的 eca86403 补验单轮随机、实际上一首历史及重开顺序，原列表和 M3U 已核对。万项负载、搜索及跨轮待补。[L-12 随机播放](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/M2-playlist.md#l-12-随机播放)
- 归档了主工程 Debug 与 Release 同源输入的包隔离证据。发行签名、安全审查和真机装机待验。[Debug 与 Release 包隔离](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/E0.4-build-install-launch.md#2026-11-23-debug-与-release-包隔离)
- T-09 英文播放设置与 A-B 循环已在 4bd89438 上验证。5694007b 补验睡眠定时、保持亮屏、媒体信息和片头片尾面板。37fabcbb 补验英文回环 HTTP 404 及 Retry，其他中英文网络界面待验。[T-09 英文播放器](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/T09-player-i18n-20261122.md)
- M2 安全 X-13/X-14：**E 子范围 PASS_WITH_NOTES（独立复核 4 轮，无 P0/P1）；整项 OPEN**。HAP `53237b9d…`（8,743,087 B）、unsigned `53c8891b…`、源码 `7aaa9a46…`；证据 `X13-X14-security.md`、`X13-X14-security-review.md`、`artifacts/x13-*`、`x13-SHA256SUMS.txt`。Wi-Fi/备份/播放列表/隐私锁/日志/权限 STRIDE 与 SEC 用例；修复隐私锁后台宽限绕过、prefs fail-open、verifierMissing 重算、verifyPin/setPin 派生中断。**代理/DLNA/投屏/Asset Store/供应链本轮未复核；D 与门禁 OPEN，不关闭任何门禁**。
- M2.2c L-13 M3U/PLS 导入导出：**E 子范围 PASS_WITH_NOTES（独立复核 4 轮，无 P0/P1）**。signed HAP `2602b1c7…`（8,739,720 B）、unsigned `aed87865…`、源码 `6191dd12…`；证据 `M2-playlist.md`、`M2-playlist-review.md`、6 图 `screenshots/M2/playlist/`、`artifacts/l13-*`、`l13-SHA256SUMS.txt`。UTF-8/GBK/PLS/标题含 [playlist]/10,001 拒绝/导出回读通过；仅 basename 关联现有库；路径/网络/远端 file URI 拒绝；批量 Set。历史 P2 为 10k 列表渲染和 PLS 排序。60d3313a 验证库内预览、勾选和取消。04bc71f6 补验 FILE 逐项授权与复制、默认未选、保留 M3U 顺序和两条播放。37fabcbb 复验单项 FILE 授权和实播。375c1f44 通过公开 HTTPS 持久化、联网同意后播放和备份过滤。[L-13 HTTPS 验证](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/M2-playlist.md) · [此前集成记录](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/M2-integrated-audit-20261122.md)
- M2.2c L-18 Wi-Fi 传输：**E 实现完成（独立复核 4 轮，PASS_WITH_NOTES；无 P0/P1）；D 未验收**。最终 signed HAP `3ca41678…`（8,675,594 B）、unsigned `a025b000…`、源码 `414a8c4d…`；证据 `l18-3ca41678-*`、`l18-final-install.log`、`l18-SHA256SUMS.txt`、3 图 [screenshots/M2/wifi/](https://github.com/zbhydra/hy-player/tree/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/screenshots/M2/wifi)。仅绑定具体私有 IPv4、128-bit token/6 位配对码、二维码、.part 收件箱、限速/并发/超时、关开关/离页/TTL/换网停服；新增 GET_NETWORK_INFO。实测绑定 10.0.2.15:<port>、关闭/离页端口消失、重启 token/端口变化。**PC 浏览器 GET/上传/重放/穿越/状态码/吞吐 D 未验收**；详见 `M2-wifi.md`、`M2-wifi-review.md`。
- M2.2c L-20 备份/恢复：**E 级 PASS_WITH_NOTES（独立复核 3 轮，最终无 P0/P1）**。最终 signed HAP `b9db68ba…`（8,517,347 B）、unsigned `71d9731e…`、源码 `d49a6cb1…`；证据 `l20c-b9db68ba-*`、`l20c-export.hyplayer-backup`、`l20c-reservedids.hyplayer-backup`、`l20-empty.hyplayer-backup`、`l20-toomany.hyplayer-backup`、`l20b-manylists.hyplayer-backup`、`l20c-SHA256SUMS.txt`（61 项）、`l20c-install.log`；47 图 [screenshots/M2/backup/](https://github.com/zbhydra/hy-player/tree/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/screenshots/M2/backup)。导出 2/1、播放列表条目恢复、覆盖+设置、损坏/高版本/空/10,001 条/2,001 列表/51MB 拒绝、重复/保留 id 映射通过；隐私过滤与 pre-restore 快照。残余 P2：回滚重建列表 id/顺序、空名列表计数、错误文案合并、语言冷启动、覆盖无二次确认、仅 v1；验证缺口：回滚未设备故障注入。详见 [M2-backup.md](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/M2-backup.md)、`M2-backup-review.md`。
- M2.2c L-19 下载/离线：**E 级 PASS_WITH_NOTES（独立完整复核通过；`[~]`，残余 P2）**。最终 signed HAP `5c4ca6cc…`（8,421,209 B）、unsigned `38562c8a…`、源码 `38904bb5…`；证据 `m2download-5c4ca6cc-*`、`m2download-http-v14.log`、`m2download-delete-v14.log`、`m2download-offline-play-v14.log`、`m2download-v14-delete2-*`、`m2download-SHA256SUMS.txt`；14 图 [screenshots/M2/download/](https://github.com/zbhydra/hy-player/tree/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/screenshots/M2/download)。队列/2 并发+排队/暂停继续（从 0 重下）/404→Retry/校验/HLS/敏感 URL/删除/重启/离线通过；per-id 串行化与失败/回滚保护。残余 P1：后台/杀进程/真实断点/1GB/磁盘满/切网 D 未验收（续传 200 非 206）、DRM 仅拒绝 manifest；P2：staging 清理、有界过滤、无多选/重新下载。详见 [M2-download.md](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/M2-download.md) §9。
- D/C 未签收：真机安装/触控/读屏、硬解/HDR/10-bit/4K60、DRM、真实投屏/SMB/NAS、音频焦点、8h 后台/功耗、PiP/2in1 多窗口、最终锁页 UI、PGS/VobSub。

---

## 5. 后继工作顺序（建议）

先按验收条件准备 M1.5 真机、L-17 的真实 TMDB 账号、N-07 的真实 WebDAV NAS、G-20 的键盘/手柄和 2in1，以及 L-18/L-19 网络样本和 L-20 恢复故障注入环境。L-19 设备验证需要可确认的默认非计费 Wi-Fi。L-13 仍待验证小屏、键盘、预览外侧取消和当前包的 PLS 系统选择器导入。FOLDER、相对目录及 HTTPS 重定向与远程子请求仍待验证。[L-13 HTTPS 验证](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/M2-playlist.md)

用证据检查器核对待验构建、D 子能力备注与真机证据清单。G-E8、G-T7 仍在门禁台账中。[T-15 核验](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/T15-evidence-check-20261122.md) · [门禁](GATES.md)

N-09 SMB 传输和 K-16 AVIO 解封装已有独立目标的主机及双 ABI 结果。正式接入需 G-E2/G-E4、真实 NAS 和设备播放链路验证。[N-09 验证](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/N09-SMB-transport-20261122.md) · [K-16 验证](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/K16-networkdemux-20261122.md)

### 5.1 L-17 本地 NFO + 手动封面（已完成，E；归档）
- 结论：E 级 PASS_WITH_NOTES；独立复核无 P0；P1 选中栏回归/证据链/最终状态已修复并重拍；`[~]`，D/C 未签收。
- 实现：`features/library/NfoService.ets`（DocumentViewPicker `.nfo/.xml`；≤2 MB；字节+解码双扫描 DTD/ENTITY/XInclude；`supportDoctype:false`；深度 ≤64、节点 ≤100k；title>originaltitle、plot>outline、year>premiered；`<value>` 仅在 `<rating>` 内；`uniqueid` 落库）；`MediaEntry` v3 字段 `year/plot/genre/rating/scrapeSource/uniqueId`；`covers/` 封面、先 `updateEntryAndWait` 再删旧、`.part` 清理、删除目录边界；选中栏两行（Import NFO/Choose cover + 原 5 操作全部可见）；PhotoViewPicker 主路径 + 文件回退；海报墙 `posterPath > thumbPath > 渐变`。
- 证据：[M2-nfo.md](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/M2-nfo.md)、[screenshots/M2/nfo/](https://github.com/zbhydra/hy-player/tree/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/screenshots/M2/nfo)（16 图 + inventory）、`docs/evidence/artifacts/m2nfo-*`；HAP `333f992c…`。
- 残余 P1：PhotoViewPicker 真实选中未设备实测（模拟器图库空；文件回退共用复制/落库代码并实测）、100 条批量未实现/未测；在线匹配见 [L-17 TMDB 验证记录](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/M2-tmdb.md)。P2 见证据 §7。
- 注意：当前库只有沙箱副本，无法读取原始目录的同级 `.nfo`/`poster.jpg`；同目录自动发现需等 L-07 文件夹扫描。

### 5.1b L-19 下载/离线的 v14 设备验收
- 结论：v14 `5c4ca6cc` **E 级 PASS_WITH_NOTES**（独立完整复核通过；P0/P1 无，残余 P2 staging/有界过滤）。**断点续传不成立**，后台/1GB/切网等 D 未验收。见 [M2-download-review.md](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/M2-download-review.md) §13。
- 实现：`data/DownloadRepository.ets`（`downloads.json` v1、原子写、路径/状态规范化）；`features/download/DownloadService.ets`（2 并发、`http.requestInStream` 流式、暂停/继续/取消/重试、完成 stat+SHA-256、移动到 `filesDir/media/offline`、入库、删除、重启标记 interrupted）；`pages/DownloadsPage.ets`；`NetworkView` 文件行下载/队列入口；`MediaFingerprint.ets` 抽取复用。
- 重要：API26 模拟器 `request.downloadFile` 对 filesDir/cacheDir 均返回 13400001/2，**不使用系统下载服务**；系统分支保留但 `systemBroken=true`。不得把前台流式回退写成后台下载已验收。
- 证据：[M2-download.md](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/M2-download.md)（最终 5c4ca6cc，14 图）、`M2-download-review.md` §11、`screenshots/M2/download/`（inventory）、`artifacts/m2download-5c4ca6cc-*`。
- 已修并重拍：非 2xx 泄漏/Retry 卡死（二次 404 请求）、校验自动重试卡 queue（两次 GET + failed）、并发上限（2 运行+1 排队）、`%74oken`/AWS 过滤、启动窗口暂停失效、安装先于截图、暂停 3% 稳定；删除 6→5/4→3/4→3；重启保持；服务关闭后离线播放。
- 残余 P1：断点续传（继续 `base=0`，服务端 200，从 0 重下）、后台/杀进程/1GB/磁盘满/切网 D、DRM 仅拒绝 manifest；P2 见证据 §7。
- 注意：`systemBroken` 为进程级；completed URL 不能再次下载，需先删除；暂停/继续的“继续”不是字节续传。

### 5.2 再做（按独立性/风险）
1. **书签失败注入/上限性能（残余）**：持久化失败/短写/.bak 恢复/加载失败需故障注入；URL 碰撞、1000/500k、cloneAll 性能未验收。随后 X-13/X-14 D、L-13 完整范围、L-18 D。
2. L-18 Wi-Fi 传输（绑定具体 LAN IP/随机端口、私网校验、token、只允许 Android/PC 浏览器；需过 G-E1/E5 相关安全评审；未过门禁前默认关闭）。
3. V-06/V-07 页面转场、mini→全屏；G-23/G-24 平板/折叠/多窗口完整形态（需要真实交互验收）。
4. 音视频进阶（A-07..A-11 EQ/延迟/直通）只有在 Engine B/C 的 PCM 链路可用后做；当前 A 路径没有 PCM 回调。
5. SMB/投屏/PGS/libass/RTSP：**等 G-E2/G-E1/G-E5/G-E7/G-T2/G-T3/G-E3 关闭**；先做 Spike，不得直接进用户可见路由。

### 5.3 M1.5 真机
- 硬解/HDR/10-bit/4K60、音频路由/焦点、PiP/后台、2in1/折叠/多窗口、投屏/TV、真实 NAS/DLNA、功耗/热/8h soak。
- 需要 DEV-02..07、片源、5GHz AP/弱网、功率计/高速相机；owner/日期按 G-E9/G-T5。

---

## 6. 已知坑（务必先看）

1. **opencode-go 额度/路由**：当前 `CLAUDE_CODE_SUBAGENT_MODEL=opencode-go/deepseek-v4.1-flash` 可能 429（周额度）或 ECONNRESET；派 subagent 时显式传 `model: "sonnet"`（走 `group/hydra-deepseek-v4-1-flash`）或换可用模型。WorkBuddy 路由曾 404/403，勿用。不要把网关 token 写进仓库/日志。
2. **并发构建互删**：`hvigorw clean` 会清 `entry/build` 下其他任务产物；同一时间只允许一个 build/sign/install worker。需要并行时，先串行构建、再并行只读验图。
3. **5559 Telegram 抢占**：不要用 5559 截图；换 10020/10055/10057。
4. **端口漂移**：tablet/foldable 重启后可能从 10055/10057 变为 5557/5555；用 `hdc list targets` + 分辨率/UDID 核对。
5. **HAP 签名**：`scripts/sign-debug.sh` 用 SDK demo keystore；密码只经 `OHOS_SIGN_KEYSTORE_PWD` 环境变量，禁止写入命令日志/文档。旧证据中出现的字面密码已脱敏为 `<redacted>`。
6. **HLS MIME**：不要给 HLS 设 `APPLICATION_M3U8`（曾在 initialized 卡 >90s）；已移除并加 watchdog。
7. **AVPlayer 续播**：`pendingStartMs` 必须在 `beginOpen()` 之后、设置 fd/url 之前赋值；ENDED 时保存 0，重播先 seek(0)。
8. **Surface**：失效 surfaceId 不能复用；用 SurfaceLease epoch fence；错误/释放先清 surface。
9. **WebDAV**：PROPFIND 必须 `Depth: 1` + `Content-Type: application/xml; charset=utf-8`；207 XML；中文/空格路径 safeDecode；代理 idle 30min/max 8h，绑定 127.0.0.1。
10. **XML 安全**：先字节预扫描拒 DOCTYPE/ENTITY/XInclude，再 `supportDoctype:false`；NFO/TTML 都适用。
11. **fd 章节**：`fs.read options.offset` 是绝对偏移，不是相对指针。
12. **UTF-16 字幕**：先做 UTF-16 BOM/NUL 判定，再做 binary 拒绝；强制 `utf-16le/be`。
13. **隐私**：`setWindowPrivacyMode(true)` 会让截图全黑且阻止 uitest 注入；锁页 UI 需诊断构建（`PRIVACY_WINDOW_ENABLED=false`），不要拿黑图当 UI 证据。
14. **测试片**：`chapter_demo.mp4/mkv` 在 `docs/test-media/`，不要在 rawfile 重新加入；More 的 Test sources 发布前应移除/门禁。
15. **无 git**：不能 reset/revert；改动前记录源码 hash，重要节点备份 `entry/src`。
16. **NFO/封面（L-17）**：NFO 只接受 UTF-8/UTF-16，非 UTF-8 会明确拒绝；字段是“非空合并”，新 NFO 缺 rating/genre 时保留旧值；封面先 `updatePosterPathAndWait` 再删旧；模拟器图库为空时用“从文件选择封面”，PhotoViewPicker 真实选中仍为 P1；`posterPath` 只用于海报墙，列表/网格仍用 `thumbPath`。
17. **下载（L-19）**：API26 模拟器 `request.downloadFile` 对 `filesDir`/`cacheDir` 均 13400001/2，最终走 `http.requestInStream` 前台流式；系统分支保留但 `systemBroken=true`。完成后必须等最后一个 chunk 落盘（`dataEnd` 后 `fsyncSync` + 轮询到 total）再 stat/入库，否则大小校验会少一个 8KB。删除路径只允许 `dl*` basename + offline/staging 前缀；header 不落 JSON。**并发上限/启动暂停**：`start()` 必须在首个 await 前同步置 RUNNING，否则两个启动中的任务可让第三个越过 2 并发；`start()`/`startStream()` 每个 await 后必须检查记录仍为 RUNNING，否则启动窗口内 pause 会让 UI 已暂停但传输继续。**敏感 URL**：查询参数名先 decode 再比较，覆盖 `%74oken` 与 AWS/Google 预签名名；该表不是全量。**暂停/继续不是字节续传**：暂存文件在 API26 沙箱 `stat` 为 0（`fsyncSync` 也无效），继续 `base=0` 从 0 重下，服务端 200；不得写 Range/206 已验收。404 Retry、校验自动重试、并发/过滤已修复并重拍，D 未验收。

---

## 7. 独立审查清单（每个 worker 完成后）

- [ ] 构建/签名/安装日志与 HAP/SHA 自洽；源码 hash 与文档一致。
- [ ] 设备/端口/UDID/分辨率与截图矩阵一致；截图不是浏览器/Telegram/黑屏/纯彩条。
- [ ] 视觉：无裁切/重叠/溢出；安全区/刘海；触控 ≥44vp；浅色/深色；手机/平板/折叠/2in1（可用时）。
- [ ] 功能：主路径 + 错误路径 + 空态 + 私密项 + 长标题/长文件名；无回归（播放/字幕/库/网络/设置）。
- [ ] 安全：无密钥/令牌/密码/完整 UDID 泄露（必要时脱敏）；无测试后门进入生产 UI；明文/代理/证书不降级。
- [ ] 文档：ROADMAP §5.1/§7、EXECUTION_STATE 更新；证据文档有 inventory/哈希/日志；D/C 未签收；OPEN 门禁未写成通过。
- [ ] 结论：PASS/PASS_WITH_NOTES/BLOCK；BLOCK 必须给文件:行/截图，修后复审。

---

## 8. 交接时的第一组命令

```bash
cd E:/work/project/hy-player
source scripts/env.sh
hdc list targets
hdc -t 127.0.0.1:10020 shell snapshot_display -f /data/local/tmp/check.jpeg
# 读 ROADMAP §5.1/§7、HANDOFF、GATES、当前证据文档
# 选一个未完成且不依赖 OPEN 门禁的单元，开独立 build 目录
```

如果设备离线：用 DevEco Device Manager 启动对应 AVD；tablet/foldable 重启后核对新端口。若 `hdc` 不在 PATH，先 `source scripts/env.sh`；仍不行则用 `$DEVECO_SDK_HOME/default/openharmony/toolchains/hdc.exe`。

---

## 9. 文档维护规则

- 新增/修改功能必须同时更新：`ROADMAP.md`（状态/日志）、`EXECUTION_STATE.md`（波次表）、对应 `docs/evidence/*.md`（截图/哈希/日志/残余）。
- 研究文档只描述“怎么做”，不写进度；进度只写 ROADMAP。
- 每个证据文档必须写清：构建目录、HAP/源码 hash、设备 UDID/分辨率、截图 inventory、失败/降级、D/C 未验收项。
- 不把 worker 自述当验收结论；reviewer 必须独立读代码/图/日志。
- 交接前把当前阻塞、残余 P1、下一步第一件事写回本文 §4/§5。
- 阶段结束后，先把关键证据归档到稳定目录，保留回退包及唯一素材和证据。阶段释放后删除可重建的 `.tmp` 构建缓存，并核对实际释放量。
