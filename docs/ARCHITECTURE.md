# HyPlayer 架构设计（ARCHITECTURE）

> 版本: v1.1（架构初稿 + 文档级复核 + REVIEWS_REDTEAM_v1 修复）
> 更新: 2026-11-10
> 状态: Phase R 收口文档；可作为实现前架构基线；`ROADMAP.md` v1.1（唯一进度源）、`DECISIONS.md` v1.1、`REVIEWS.md` v1.2、`REVIEWS_REDTEAM_v1.md` 已产出；ADR-001..011 见 `docs/DECISIONS.md`，本文只引用该文件编号、不另立 ADR；R-01 已由 ADR-006 裁决关闭
> Review: 文档级三轮复核 + 2026-11-10 独立审核（`docs/REVIEWS.md`）+ 红队复核（`docs/REVIEWS_REDTEAM_v1.md`）；文档级 P0/P1 已修复；证据门禁 OPEN，待人类签字/红队复核；真机/供应链/法务 P0 未关闭，本文不得视为“已最终通过”
> 依据: `docs/research/README.md` v0.5、`docs/research/00-feature-inventory.md` v1.2、`01-playback-engine.md` 至 `13-testing-accessibility-i18n.md`、`90-motion-design-system.md` 至 `94-test-matrix.md`、本机 SDK 26.0.0.105（`E:\Program Files\Huawei\DevEco Studio\sdk\default\openharmony`）
> 范围: 产品/技术目标、三引擎与 Router、Engine A/B/C 管线、SurfaceLease、PlaybackClock、seek/切轨/后台/错误恢复、字幕、来源适配、数据层、视觉/动效分层、安全/许可证/构建/打包、ADR、模块与目录
> 口径: 本文只写架构、接口契约、状态机与验收口径，不含业务实现代码。所有 D（真机）/C（能力依赖）项当前一律“未验收”；模拟器只能验证 E 级功能、状态机、错误路径与门控，不得替代真机证据。
> 唯一数值源: 性能目标/护栏/失败阈值以 `92-performance.md` 的三级预算为准；动效 token 以 `90-motion-design-system.md` 为准；视觉门控以 `91-visual-effects.md` 为准；安全不变量以 `93-security-threat-model.md` 的 INV-01..INV-22 为准。本文引用这些数值，不另立一套。

---

## 0. 阅读指南与架构总览

### 0.1 文档地位

| 文档 | 地位 | 本文关系 |
|---|---|---|
| `docs/research/README.md` | 研究章程与两轮审核后的架构基线 | 本文的最高约束来源；冲突时以 README + 本机 SDK 事实为准 |
| `docs/research/00-feature-inventory.md` | 功能 ID、优先级、里程碑、E/D/C 的唯一总表 | 本文不新增功能 ID；所有架构能力必须能回溯到 ID |
| `docs/research/01..13` | 各域技术事实、API、失败路径、验收 | 本文做跨域合成，不重复逐条 API 论证 |
| `docs/research/90..94` | 动效、视觉、性能、威胁模型、测试矩阵 | 本文只定义架构接口与门控，不复制全部规格 |
| `docs/ARCHITECTURE.md` | 本文：实现前架构基线 | 模块边界、状态机、所有权、ADR、目录建议 |
| `docs/DECISIONS.md`（v1.1） | ADR 的最终状态与裁决记录（ADR-001..011） | 本文 §13 只摘要与引用该文件，不另立编号/状态 |
| `docs/ROADMAP.md`（v1.1，唯一进度源） | 唯一进度源 | 本文不维护进度；功能状态/证据以 ROADMAP 为准 |
| `docs/REVIEWS.md` / `docs/REVIEWS_REDTEAM_v1.md` | 独立 review 与红队复核的 P0/P1/P2 记录 | 本文 §17 记录架构侧文档复核，不替代独立 review |
| `docs/GATES.md` | 证据门禁台账（G-E*/G-T*） | 本文只引用门禁 ID，不把 OPEN 写成已关闭 |

### 0.1.1 本文对任务要求的覆盖

| 要求 | 本文位置 | 关键产物 |
|---|---|---|
| 1 目标/约束/非目标；个人使用与未来上架边界 | §1 | 目标表、约束、Out 清单、上架增量要求、里程碑 |
| 2 三引擎职责、Router 决策流、能力探测、降级矩阵 | §2 | 职责矩阵、EnginePort、探测流程、路由表、Router 状态机、能力/降级矩阵 |
| 3 Engine A 生命周期；B SystemNative；C NetworkNative | §3/§4/§5 | AVPlayer 状态迁移、B/C 调用链/线程/seek/错误 |
| 4 SurfaceLease/SurfacePool；PiP/cast/mini/fullscreen/rotation/multi-window | §6 | lease/pool 状态机、根 Surface、SurfaceLoss、PiP/cast、多窗口/折叠/HDMI |
| 5 PlaybackClock/AudioClock/seek/切轨/后台/错误恢复 | §7 | 时钟/漂移/seek/切轨/焦点/后台/错误恢复状态机 |
| 6 字幕管线（ArkTS overlay + libass/PGS 分层） | §8 | cue 模型、时钟、渲染层、内封/外挂/PGS/libass、安全/限制 |
| 7 来源适配（Picker/沙箱、HTTP/HLS/DASH、WebDAV、SMB、DLNA、投屏代理） | §9 | MediaSpec/SourceAdapter、各来源、认证矩阵、代理 |
| 8 数据层（RDB/preferences/Asset Store/缩略图缓存） | §10 | schema、键空间、Asset 契约、缓存、迁移/备份 |
| 9 视觉/动效分层（API20/23/26，播放态降级） | §11 | L0–L5、token、门控矩阵、EffectPolicy、降级顺序 |
| 10 安全/许可证/构建/打包 | §12 | 信任边界、权限、日志、TLS、代理/DLNA/SMB、LGPL/SBOM、构建/HAP |
| 11 关键 ADR 列表 | §13 | `DECISIONS.md` ADR-001..011 摘要、依赖簇；旧候选编号已退役 |
| 12 模块/目录结构建议（docs only） | §14 | 模块地图、职责、native、目录树、依赖规则、flag、测试布局 |

**研究文档 → 本文落点**：

| 研究文档 | 本文主要落点 |
|---|---|
| 01 播放内核 | §2（Router/能力/回退）、§3（A）、§4（B）、§5（C）、§6（Surface）、§7（时钟/seek/切轨/后台/错误） |
| 02 格式/编码/HDR | §2.1/§2.7（矩阵/探测/降级）、§5.6（构建边界） |
| 03 渲染/同步 | §4.4（帧调度）、§7.2–7.4（时钟/漂移）、§11.4（UI/GPU 边界） |
| 04 音频 | §4.5（B/C 音频）、§7.7（焦点/路由）、§7.8（后台） |
| 05 字幕 | §8（全章） |
| 06 播放 UI/手势 | §3.3（UI 状态派生）、§7.5（seek UI）、§11（OSD/动效） |
| 07 媒体库/文件 | §9.2（Picker/沙箱）、§10（数据/缩略图） |
| 08 网络来源 | §2.3–2.4（探测/路由）、§9.3–9.9 |
| 09 投屏/后台/PiP | §6.6–6.9、§7.7–7.8、§9.10 |
| 10 应用外壳/自适应 | §6.4/§6.8、§14（模块/目录） |
| 11 安全/隐私/权限 | §10.4、§12（全章） |
| 12 构建/Native | §5.6、§12.6–12.9、§14.3 |
| 13 测试/无障碍/i18n | §11.6、§14.7、§17 |
| 90 动效 | §11.1–11.5（token/Policy/降级） |
| 91 视觉 | §11.1–11.6（分层/门控/预算） |
| 92 性能 | §1.2、§11.5、§16（三级预算） |
| 93 威胁模型 | §12.1/§12.5、§17.4（INV/SEC/RT） |
| 94 测试矩阵 | §7.10、§14.7、§17（用例/门禁） |

### 0.2 术语与符号

| 术语 | 含义 |
|---|---|
| Engine A | 系统 `media.AVPlayer` 路径；默认引擎与能力上限 |
| Engine B | SystemNative：`OH_AVSource` + `OH_AVDemuxer` + OHCodec + OHAudio |
| Engine C | NetworkNative：FFmpeg demux/自定义 AVIO + OHCodec + OHAudio；SMB/RTSP 等 |
| `PlayerSession` | 一次播放会话的应用层聚合根；拥有引擎、时钟、SurfaceLease、字幕、队列上下文 |
| `EngineRouter` | 源探测、引擎选择、回退与阶段闸门的唯一入口 |
| `SurfaceLease` | 渲染目标的租约；持有 `surfaceId`/`OHNativeWindow`/epoch，禁止裸 `surfaceId` 单例 |
| `SurfacePool` | 租约池；只管理 lease，不持有“全局 Surface” |
| `PlaybackClock` | 媒体时间唯一读源；AudioClock 为主，steady clock 兜底 |
| `generation` | 一次打开/seek/切源/错误恢复的代际号；旧代际回调一律丢弃 |
| `epoch` | 一次 Surface 绑定/丢失/重建的代际号；只增不减 |
| `E/D/C` | E=模拟器可验收，D=需真机，C=能力依赖（见 00 §0.3） |
| `M1-C / M1.5 / M1-A / M2 / M3` | 功能预览 / 真机性能验收 / 可信播放器 / 差异化 / 长尾（见 README §2.4） |
| 强制 A | DRM、HDR Vivid、PiP、投屏、后台系统播控等只允许 Engine A |
| 重特效 | 实时 blur、材质（HDS/uiMaterial/systemMaterial）、粒子/点光源/流光、motionBlur、逐帧滤镜 |

状态机记法：`S --事件[守卫]/动作--> S'`。所有状态机都必须满足：事件幂等；状态迁移只由事实事件落账；旧 `generation`/`epoch` 的事件不得改变当前状态。

### 0.3 架构总图

```
┌──────────────────────────────────────────────────────────────────────────┐
│ ArkTS / ArkUI 应用层                                                      │
│  AppShellRoot（单 UIAbility）                                             │
│   ├─ Navigation / Tabs / MiniPlayerOverlay                               │
│   ├─ PlayerPage：SurfaceHost + SubtitleOverlay + GestureLayer + Controls  │
│   ├─ Library / Sources / Settings / Diagnostics                          │
│   └─ SessionOwner（AVSession 单例） + PlaybackController（命令唯一入口）   │
├──────────────────────────────────────────────────────────────────────────┤
│ 播放领域层                                                                │
│  PlaybackSession ─ EngineRouter ─ CapabilityService ─ DeviceTierService   │
│  PlaybackClock ─ SeekController ─ TrackTransaction ─ ErrorRecovery       │
│  SurfacePool/SurfaceLease ─ SubtitleService ─ SourceRepository           │
│  PlaybackQueue ─ ResumeRepository ─ DiagnosticsService                   │
├──────────────────────────────────────────────────────────────────────────┤
│ 引擎适配层（统一接口 EnginePort）                                          │
│  EngineAAdapter（ArkTS AVPlayer）                                         │
│  EngineBAdapter（NAPI → SystemNative）                                    │
│  EngineCAdapter（NAPI → NetworkNative）                                   │
├──────────────────────────────────────────────────────────────────────────┤
│ Native 层（C ABI / NAPI）                                                  │
│  libhyplayer_napi.so（薄桥、路由、dlopen）                                 │
│  libhyplayer_engine_b.so / libhyplayer_engine_c.so                        │
│  libhyplayer_subtitle.so（libass / PGS / VobSub）                         │
│  FFmpeg / libsmb2 / libcurl / OpenSSL（LGPL/MIT/Apache-2.0，按需加载）      │
├──────────────────────────────────────────────────────────────────────────┤
│ HarmonyOS 系统能力                                                         │
│  Media Kit（AVPlayer/AVSource/AVDemuxer/AVCodec/AVSession/AVCast）        │
│  Audio Kit（OHAudio/AudioRouting/AudioSession/AVVolumePanel）             │
│  Graphics（XComponent/NativeWindow/NativeImage/NativeVSync/DisplaySoloist）│
│  Window/Display/PiP/BackgroundTasks/Asset/RelationalStore/Preferences     │
└──────────────────────────────────────────────────────────────────────────┘
```

### 0.4 架构不变量（A-INV）

| ID | 不变量 | 主责 | 违反后果 |
|---|---|---|---|
| A-INV-01 | M1 固定单 UIAbility、单 AVSession、单活动引擎；多实例只做 M2 Spike | G-21/C-01/C-18 | 双声、双播控卡片、Surface/会话冲突 |
| A-INV-02 | 任一时刻只有一个 `PlaybackTarget` 产生音频；投屏前必须本地暂停 | C-01/C-05/A-04 | 本地与远端双声 |
| A-INV-03 | 引擎回退必须“先释放旧引擎，再建新引擎”；不做运行时无缝 handoff | K-14 | 双解码、状态机撕裂 |
| A-INV-04 | `SurfaceLease.epoch` 只增不减；旧 epoch 的帧/回调必须丢弃 | K-04/K-13 | 残帧、绿屏、写入已销毁 Surface |
| A-INV-05 | 每个打开/seek/切源/恢复动作带 `generation`；`release()` 后不得再回调 | K-02/K-06/K-10 | 旧目标覆盖新状态 |
| A-INV-06 | `AVPlayer.state` 是 Engine A 的唯一播放事实源；UI 不得维护独立 `isPlaying` | P-01/G-02 | 图标与声音不一致 |
| A-INV-07 | 媒体时间只来自 `PlaybackClock`；禁止 `Date.now()` 作为播放时钟 | K-05/K-33 | 系统时间调整导致跳变 |
| A-INV-08 | seek/切轨/重开后必须 flush 解码器与队列并重锁时钟；不得沿用旧锚点 | K-06/K-08/K-33 | A/V 漂移、旧帧回闪 |
| A-INV-09 | 所有播放命令幂等短路；同一命令在错误状态返回分类错误，不“猜测执行” | K-07/K-10 | 5400102 状态错乱 |
| A-INV-10 | DRM、HDR Vivid、PiP、投屏、后台系统播控只允许 Engine A | K-17/K-23/C-04/C-09 | 安全/能力不可用、虚假支持 |
| A-INV-11 | 投屏期间本地不渲染、不本地解码；代理 token 随会话销毁、结束即停 | C-05/C-06/C-12 | 双声、凭据/内容泄露 |
| A-INV-12 | 凭据只进 Asset Store；日志/诊断默认 `%{private}`；密码不进 URL/RDB/preferences | X-05/X-06 | 凭据泄露 |
| A-INV-13 | 远程明文 HTTP 默认拒绝；只有局域网例外经系统配置 + 应用 allowlist 二次校验 | X-07/N-01 | 中间人、降级攻击 |
| A-INV-14 | 媒体库/进度/播放列表是 RDB 真相；标量设置是 preferences；缓存/大对象在沙箱且可淘汰 | G-26/L-07/L-08 | 升级丢数据或数据库膨胀 |
| A-INV-15 | 视频处于 PREPARING/PLAYING/BUFFERING/SEEKING（含 mini 可见）时，EffectLevel=OFF | V-13/G-24 | GPU 争用、掉帧、功耗 |
| A-INV-16 | API >20 的能力必须运行时门控；禁止静态 import/引用高版本符号后直接调用 | K-12/K-36/V-13 | API20 设备启动/调用崩溃 |
| A-INV-17 | 无 E/D/C 证据不得写“已支持/保证/全格式/全设备硬解”；模拟器不得代 D | T-06/T-07 | 虚假宣传 |
| A-INV-18 | Engine A 不依赖 B/C 的 `.so`；B/C 必须可 feature flag 关闭且懒加载失败不影响 A | K-15/K-16/K-39 | 启动失败、A 被拖垮 |
| A-INV-19 | HDS/材质/libass/PGS 都是可选增强；标准 ArkUI/基础字幕路径始终可用 | V-10/V-11/S-14/S-12 | 低端/非 HMS 设备不可用 |
| A-INV-20 | 所有外部输入（媒体、字幕、XML、URL、Want、代理请求）按不可信处理，限深/限长/限流/校验 | X-08/X-09/X-12/93 | 解析器 RCE/DoS/任意文件读 |

### 0.5 状态机共同约定

1. **状态落账**：每个状态机有一个 `state` 与一个 `generation`；所有异步回调携带 `(generation, payload)`，不匹配即丢弃。
2. **命令串行化**：每个 `PlayerSession` 只有一个 `CommandQueue` 控制线程（ArkTS 事件循环或 native 控制线程）；同一时刻只允许一个控制命令在飞。
3. **事实事件优先**：`stateChange`/`seekDone`/`trackChange`/`first-frame` 等事实事件驱动状态；命令返回值只用于错误分类，不用于猜测状态。
4. **幂等**：重复 `play/pause/stop/release/seek(同目标)` 必须安全；`release` 后所有命令返回 `Released`。
5. **失败关闭**：状态机遇到非法事件不“自动纠正”，进入 `Error` 或保持原状态并上报诊断。

---

## 1. 目标、约束与非目标

### 1.1 产品目标

HyPlayer（鸿影播放器）是一个 **本地优先、网络来源可选、能力诚实** 的 HarmonyOS 视频/音频播放器：

1. **能放**：以 Engine A 覆盖 MP4/MKV/TS、HLS、DASH（VOD）、HTTP-FLV、HTTP/HTTPS、DRM/CENC、HDR10/HLG/HDR Vivid 的设备能力路径；M2 的引擎新增只含 Engine B + Engine C SMB AVIO；RTSP/RTMP 为 M3，不进入 M2 发布（ADR-006）。
2. **放对**：音画同步、seek 准确、切轨原子、Surface 丢失可恢复；后台/息屏/投屏/PiP 状态一致，不双声、不黑屏永久、不假播放。
3. **放稳**：错误可解释、可重试、可回退；8h soak/1000 seek/100 切轨无泄漏；低端设备自动降级但不牺牲正确性。
4. **放得安心**：不申请受限媒体权限；凭据只进 Asset Store；代理/DLNA/SMB 有明确安全边界；许可证与 SBOM 可追溯。
5. **诚实**：所有能力按 E/D/C 与 claims matrix 表述；无真机不宣称性能/硬解/HDR/投屏达标。

### 1.2 技术目标（可验收）

| 目标 | 指标/口径 | 证据等级 |
|---|---|---|
| 正确性 | 状态机全迁移、错误路径、幂等、无 use-after-free；1000 次 seek/100 次切轨成功率 ≥99.5%/99%（8h soak；PB-SOAK-02/03 target） | E + D（T-14；92 §3.3/§13） |
| 首帧 | 本地 1080p30 ≤300ms（T）/500ms（G）；HTTP 1080p ≤800ms（T）；HLS VOD ≤1.5s（T）（PB-OPEN-01/02/03） | D 未验收（92 §3.3/§5） |
| seek | 本地关键帧 ≤120ms、精确 ≤250ms；网络 LAN ≤400ms；WAN ≤800ms（均为 target；guardrail/fail 见 92） | D 未验收（92 §3.3 PB-SEEK-01..04） |
| A/V 同步 | p95 ≤40ms、p99 ≤80ms；2h 无单调漂移（PB-AV-01/02） | D 未验收（92 §3.3/§5） |
| 内存 | 1080p 管线 ≤96MB（PB-MEM-03）；4K60 PSS ≤400MB（PB-MEM-02）；GPU 1080p ≤64MB / 4K ≤256MB（PB-MEM-04）；8h PSS 增长 ≤10% 且 ≤50MB | D 未验收（92 §5.2/§13） |
| 启动 | Shell 可交互 500ms（模拟器）/800ms（中端）；播放器页可见 300ms（PB-START-01/02） | E/D（92 §3.3/§5） |
| 稳定性 | 0 崩溃/冻屏/ANR；fd/线程不增长；1000 次 Surface 重建无泄漏 | D（T-14；92 §13） |
| 安全 | INV-01..INV-22 可断言；代理/DLNA/深链零 P0 | E/D（93） |
| 供应链 | LGPL 四件套、SBOM、CVE 门禁、ABI/16KB 检查全通过 | E（构建） |

> 以上为设计目标/护栏，不是实测承诺。完整三级表（target/guardrail/fail）见 92 §3.3/§5/§6；本文 §2.7/§7.10 只引用与架构相关的子集，不另立数值。

### 1.3 约束

1. **系统基线**：`compatibleSdkVersion 20`（HarmonyOS 6.0），`targetSdkVersion 26`，使用本机 SDK API 26.0.0.105 编译。API 20/23/26 是硬闸门；6.1≈API23、7≈API26 是推断，官方代际映射待验证。
2. **设备**：phone（含折叠，按 phone + 响应式）、tablet、2in1；TV 仅 M3，且不承诺 PiP/HdsTabs/HdsVisualComponent/hdsMaterial。模拟器只做 1080p30 H.264 软解功能验证。
3. **三引擎边界**：不做单体 NativeEngine；硬解直连 OHCodec；FFmpeg 只做 demux/协议/自定义 AVIO/软解兜底；DRM、HDR Vivid、PiP、投屏只走 A。
4. **无真机**：硬解、4K60、HDR、PiP、投屏、后台、SMB（M2）/RTSP（M3）吞吐、功耗全部“未验收”；不得用模拟器结果替代 D。
5. **性能优先**：播放态禁用重特效；所有增强可关闭、可降级；默认不做 UI 音效。
6. **安全/合规**：不申请 `READ_IMAGEVIDEO`/`READ_AUDIO`；FFmpeg 仅 LGPL（`--disable-gpl --disable-nonfree --disable-network`）；HAP 签名与 LGPL 重链接的张力必须显式登记。
7. **个人使用**：当前分发为个人使用/内部测试 HAP，不上架；未来上架必须重做隐私、许可、资质、专利、渗透测试评审。

### 1.4 非目标（明确不做）

| 非目标 | 理由 | 替代/边界 |
|---|---|---|
| 单体 NativeEngine | 维护/同步/许可证/崩溃面过大 | 三引擎 + Router |
| 运行时无缝引擎 handoff | 状态/时钟/Surface/音频不可原子迁移 | 短暂重启 + UI 明示（K-14） |
| 全格式/全设备硬解/4K60 全支持 | 能力依赖、无证据 | 能力矩阵 + 探测 + 降级 |
| Dolby Vision 全 Profile / HDR10+ 全支持 | 无官方 API 承诺、专利/设备依赖 | K-24 选择性/透传，不承诺 |
| AI 超分、madVR、8K、3D、PVR、文档预览 | OUT-01..OUT-08 | 不做，不进入 P0/P1 |
| 跨平台同步/云账号 | 个人使用、隐私/后端成本 | OUT-06；跨设备 handoff P2/M3 |
| DRM/防盗链绕过、GPL/nonfree FFmpeg | 合规/安全 | 只做合法路径，失败即提示 |
| 投屏转码/字幕烧录 | 成本/版权/远端能力 | 投屏只透传；字幕不上屏需明示 |
| 多实例同时播放（M1） | 单 AVSession/单音频目标 | 单实例；C-18 只读 Spike |

### 1.5 个人使用与未来上架边界

| 维度 | 当前（个人/内部测试） | 未来上架必须补 |
|---|---|---|
| 分发 | 侧载/内部 HAP，可能 unsigned 或调试证书；不上架 | AGC 正式签名、隐私标签、市场审核 |
| 隐私 | 最小权限、无统计/广告 SDK、诊断不自动上传 | 正式隐私政策、数据流图、第三方 SDK 清单、同意管理 |
| 许可 | LGPL 四件套（源码/构建脚本/NOTICE/重链接材料）、SBOM 内部留存 | 法务书面意见、对外源码获取方式、SBOM 对外 |
| 安全 | 威胁模型 + 自测；不承诺抵御 root/物理接触 | 独立渗透测试、漏洞响应流程、证书固定策略 |
| DRM | 只按系统能力，不承诺商业 DRM | DRM 认证/合规、内容协议 |
| 儿童/隐私锁 | 应用级元数据锁，不加密文件 | 家长控制合规、文件级加密评估 |
| HDS/UI Design Kit | 可选增强，保留移除方案 | 华为专有 SDK 许可/审核确认 |
| 版权/专利 | 不内置内容源、不提供下载绕过 | 内容合规、专利检索、地区合规 |
| 责任 | 不对外承诺“安全/全格式/全设备” | 对外 claims 逐条证据、SLA |

> 个人使用不是永久豁免。任何“上架/商用”动作都必须触发 T-10 合规复核、93 §8.3 的增量要求与 11 §9 的许可证重评。

### 1.6 里程碑与架构门禁

| 里程碑 | 架构必须成立 | 边界/未验收 |
|---|---|---|
| M0.5 | 构建工具链、FFmpeg/libsmb2/libcurl Spike、ABI/16KB/懒加载方案 | 所有运行时 D |
| M1-C | 单 Ability/单 Session/Engine A/Router/状态机/错误路径/AVSession/后台/PiP 的 API 与状态机/字幕 ArkTS/续播/队列/Picker/HTTP/HLS/Open With；B/C 与投屏 flag 关闭 | 真机硬解/HDR/PiP/后台/投屏/SMB 的 D 证据 |
| M1.5 | 真机硬解/4K60/HDR/帧率/功耗/PiP/后台/多窗口/折叠/2in1/音频路由；**不含 SMB/WebDAV/DLNA/投屏**（其前置 Spike 归 M0.5/M2，不计入 M1.5 承诺） | M2 功能（Engine B/C、SMB/WebDAV/DLNA、投屏、PGS/libass、EQ） |
| M1-A | M1-C + M1.5 全部通过；Surface/时钟/错误/后台/PiP 证据齐全；投屏/WebDAV/DLNA/SMB 属 M2，不作为 M1-A 门禁 | 无 |
| M2 | 引擎新增仅 Engine B、Engine C SMB AVIO；SMB/WebDAV/DLNA、投屏、PGS/libass、EQ、海报墙、WiFi 传输、下载、HDS/材质 | RTSP/RTMP（ADR-006，M3，不进入 M2 发布）；FTP/SFTP（N-11 移 M3）；Engine C 的 RTSP 不进入 M2 发布；FFmpeg net 变体不构建 |
| M3 | TV、云盘、媒体服务器、跨设备、DLNA server、IPTV、弹幕、AI 翻译、RTSP/RTMP、FTP/SFTP | 长尾全部 C |

> 范围口径（与 `ROADMAP.md` v1.1 RR-13、`DECISIONS.md` ADR-006/008 一致）：**M1.5 不含 SMB/WebDAV/DLNA/投屏；M2 的引擎范围只含 Engine B + Engine C SMB；RTSP/RTMP/FTP/SFTP 为 M3；Engine C 的 RTSP 不进入 M2 发布；FFmpeg net 变体不构建**。SMB/WebDAV/DLNA 浏览与投屏选择器（N-08/N-09/N-10、C-04/C-05/C-12）为 **M2/P1**；M1.5 只签收 P0 的硬解/HDR/PiP/后台/多窗口/音频路由。

---

## 2. 三引擎、EngineRouter、能力探测与降级矩阵

### 2.1 引擎职责矩阵

| 维度 | Engine A: AVPlayer | Engine B: SystemNative | Engine C: NetworkNative |
|---|---|---|---|
| 引入 | M1（唯一默认） | M2（flag） | M2（仅 SMB）/M3（RTSP/RTMP，flag） |
| 解封装 | 系统媒体服务 | `OH_AVSource` + `OH_AVDemuxer` | FFmpeg `libavformat` + 自定义 `AVIOContext` |
| 解码 | 系统策略（硬/软内部选择） | OHCodec（硬优先，软回退） | OHCodec（硬优先）+ FFmpeg 软解兜底 |
| 渲染 | ArkTS `surfaceId`（XComponent） | `OH_VideoDecoder_SetSurface` → `OHNativeWindow` | 同 B |
| 音频 | 系统音频管线 | OHAudio `AudioRenderer` | OHAudio / libswresample |
| 协议 | http/https/HLS/DASH/HTTP-FLV | 本地 FD / HTTP progressive | SMB（M2）；RTSP/RTMP（M3，不构建 net 变体）；+HTTP 补充 |
| 容器基线 | MP4/TS/MKV；音频 M4A/AAC/MP3/OGG/WAV/FLAC/AMR/APE | 以 `OH_AVSource` 实际可打开为准 | 以 FFmpeg demux 能力为准 |
| DRM | 是（`drm` + `setDecryptionConfig`） | 否 | 否 |
| HDR Vivid | 是 | 否（仅 SDR） | 否（仅 SDR） |
| PiP/投屏/后台系统播控 | 是（系统路径） | 不承诺 | 不承诺 |
| 音效（EQ/DRC/延迟） | 无 PCM 注入点，不做承诺 | 完整 PCM 链路，M2 | 完整 PCM 链路，M2 |
| 主要风险 | 容器边界、后台挂起、解码不可观测 | AVDemuxer 容器覆盖未知（R-02） | SMB 吞吐/协议/许可证/同步；RTSP/RTMP 为 M3 且受 ADR-006 门控 |
| 失败回退 | A 不支持的容器才考虑 B/C；DRM/HDR/PiP/投屏禁止回退 | B 失败不回退 A（A 本来不支持该容器） | C 失败不回退 A（协议不兼容） |

**所有权**：`PlayerSession` 只持有一个 `EnginePort` 实现。三引擎共享 `PlaybackClock`、`SurfaceLease`、`SeekController`、`TrackTransaction`、`ErrorRecovery` 的接口，但状态与实例相互隔离。

### 2.2 引擎统一接口 `EnginePort`（文档级契约，不是实现代码）

```
interface EnginePort {
  readonly kind: 'A' | 'B' | 'C';
  readonly generation: number;

  open(spec: MediaSpec, lease: SurfaceLease, plan: RoutePlan): Promise<OpenResult>;
  close(): Promise<void>;                         // 幂等；返回后不得再回调
  prepare(): Promise<void>;
  play(): Promise<void>;
  pause(): Promise<void>;
  stop(): Promise<void>;                          // A: stop；B/C: 停读/停解码/停音频，保留源
  seek(targetMs: number, mode: SeekMode): Promise<void>;
  setRate(rate: number): Promise<void>;
  setVolume(volume: number): Promise<void>;
  selectTrack(track: TrackRef, tx: TrackTransaction): Promise<void>;
  getSnapshot(): EngineSnapshot;                  // 位置/状态/轨道/时长/可 seek 区间
  on(event: EngineEvent, cb: (e: EngineEvent) => void): Unsubscribe;
}

type EngineEvent =
  | { type: 'state'; state: EngineState; reason?: string; generation: number }
  | { type: 'first-frame'; generation: number }
  | { type: 'seek-done'; targetMs: number; generation: number }
  | { type: 'buffering'; phase: 'start'|'end'|'percent'|'cached'; value?: number; generation: number }
  | { type: 'track-change'; tracks: TrackInfo[]; generation: number }
  | { type: 'error'; error: PlaybackError; generation: number }
  | { type: 'surface-lost'; leaseId: string; epoch: number }
  | { type: 'audio-interrupt'; event: AudioInterruptInfo; generation: number }
  | { type: 'stats'; metrics: PlaybackMetrics; generation: number };
```

契约要点：

1. `open()` 必须在内部完成“探测结果到引擎参数”的映射，不允许 UI 传裸 URL/裸 fd。
2. `close()` 必须停止生产者、释放解码器/音频、解绑 Surface、清空队列、注销回调；返回后旧 `generation` 的事件全部无效。
3. `seek()` 的 `mode` 由 `SeekController` 决定；引擎不得自行改写目标。
4. `getSnapshot()` 只在控制线程调用，返回不可变快照。

### 2.3 源探测：输入、输出与顺序

**输入**：`MediaSpec`（FD/URL/DataSource/Streams）、headers、用户显式 MIME（可选）、阶段开关、能力快照、Surface 能力、网络状态。

**输出 `ProbeResult`**：

| 字段 | 类型 | 说明 |
|---|---|---|
| `scheme` | `http/https/file/content/smb/rtsp/rtmp/...` | 未知 scheme 直接失败 |
| `container` | `mp4/mkv/ts/avi/wmv/flv/ps/rm/.../unknown` | 扩展名只作提示 |
| `video` | `{mime, profile?, level?, width?, height?, fps?, bitDepth?, hdr?}` | 全部允许 unknown |
| `audio` | `{mime?, channels?, sampleRate?, bitDepth?}` | 同上 |
| `drm` | `{present: bool, systems?: string[]}` | `#EXT-X-KEY`/`ContentProtection`/`pssh` |
| `size` | bytes? | 用于 Range/进度 |
| `seekable` | `bool/unknown` | Range/索引/直播共同决定 |
| `rangeSupported` | `bool/unknown` | `Accept-Ranges`/`Content-Range` |
| `live` | `bool/unknown` | HLS/FLV/RTSP；DASH dynamic 直接拒绝 |
| `confidence` | `low/medium/high` | 证据强度 |
| `evidence` | `string[]` | 探测依据（脱敏） |

**探测顺序（成本从低到高）**：

1. **协议解析**：http/https/hls/dash/flv、file/content、smb、rtsp、rtmp；未知 scheme 直接失败，不交给 AVPlayer。
2. **本地/网络头嗅探（前 64KB）**：`ftyp`（offset 4）、`1A45DFA3`（MKV/WebM）、TS `0x47`（188/192 间隔）、`RIFF....AVI `、`RIFF....WAVE`、ASF GUID、`FLV\x01`、`OggS`、`fLaC`、`ID3`/`0xFFEx`、`\x00\x00\x01\xBA`（MPEG-PS/VOB）、`.RMF`（RMVB）。**不得为探测下载完整文件**。
3. **网络元数据**：优先 `HEAD`；服务器拒绝时 `GET Range: bytes=0-65535`（目标 1.5s，硬上限 2s）；读取 `Content-Type/Length/Accept-Ranges/Content-Range` 与重定向终址。
4. **清单解析**：HLS `#EXTM3U`、`#EXT-X-KEY`；DASH `type="dynamic"`/`ContentProtection`；FLV 直播标记。
5. **DRM/HDR 标记**：DRM 只给“疑似/确定”；HDR 以容器/编码字段 + `OH_MD_KEY_VIDEO_IS_HDR_VIVID`（Native 探测）为准。
6. **平台 demuxer 探测（仅 B 候选）**：独立 FD/独立 URL 打开 `OH_AVSource`，读 source/track format；能打开且轨道可识别才算 B 候选；探测后立即 `OH_AVSource_Destroy`。**不得与 AVPlayer 共用同一个 fd**。
7. **解码能力探测**：`OH_AVCodec_GetCapability(mime,false)`、`OH_AVCapability_IsHardware`、profile/level/宽高/帧率/像素格式/实例数；只作预过滤，最终以实际打开结果为准。

**性能目标**：本地头嗅探 <50ms；网络预检目标 <800ms、硬上限 2s；缓存命中 <5ms；探测不得造成二次下载；首屏总时长中探测占比 ≤10%（D/E 证据按 92）。

**缓存**：key = `scheme + 规范化 URL（去 token）+ headers hash + size + mtime + 头 64KB hash + sdkApiVersion + 设备型号`；TTL 30 天；系统升级/解码器变化失效；失败结果缓存 10 分钟；用户手动“重试”绕过缓存；不写敏感 header。

### 2.4 强制路由与路由决策表

**不可被 UI 覆盖的强制规则**：

1. DRM 探测为真（HLS `SAMPLE-AES`、DASH `ContentProtection`、MP4 `pssh`）→ **只允许 A**。
2. HDR Vivid 元数据存在 → **只允许 A**。
3. 用户请求投屏、PiP、后台系统播控、AVSession 深度集成 → **只允许 A**。
4. `smb://`/`rtsp://`/`rtmp://` → **只允许 C**（SMB M2；RTSP/RTMP M3；M1/M2 对 RTSP/RTMP 显示“暂不支持该协议”）。
5. 本地/HTTP 容器为 AVI/WMV/ASF/RMVB/FLV/VOB 等 A 不承诺的容器 → **B 候选**（需探测通过），否则 C 候选；M1 显示“不支持 + 原因 + 替代建议”。
6. 其余未知源 → **默认 A**；只有 A `prepare()` 返回 5400106/801 后才可进入 B/C 候选（且受阶段/能力闸门限制）。
7. 同一会话只允许一个活动引擎；回退必须“先释放旧引擎，再建新引擎”。

**路由决策表**：

| 源类别 | 证据 | 路由 | 阶段 | 备注 |
|---|---|---|---|---|
| HTTP(S) progressive MP4/TS/MKV | 头嗅探 + A 可 prepare | A | M1 | headers 用 `createMediaSourceWithUrl` |
| HLS（m3u8） | `#EXTM3U`/MIME | A | M1 | 直播/点播/DRM；子分片 header 不保证透传 |
| DASH（mpd） | 清单 VOD | A | M1-C/M1.5 | **动态 MPD 拒绝**；多 Period/CMAF 未验证 |
| HTTP-FLV | `video/x-flv`/`FLV` | A | P1/M2 | 不支持 seek；多码率 @19 |
| 本地 MP4/TS/MKV/音频 | FD + 头嗅探 | A | M1 | 本地只允许 FD，禁止 file path |
| 本地/HTTP AVI/WMV/ASF/RMVB/FLV/VOB | `OH_AVSource` 可打开且轨道可解 | B | M2 | API20 容器覆盖受限 |
| 同上但 B 探测失败 | — | C（M3）或提示 | M3/M1 | 不承诺 |
| SMB | `smb://` + libsmb2 | C 或 A 经代理（本机回环 / 投屏 LAN） | M2 | 投屏必须 LAN 代理 |
| WebDAV/DLNA | HTTP URL | A | M2 | 浏览用 libcurl/SSDP；播放 A |
| RTSP | `rtsp://` | C | M3（ADR-006） | net 变体不构建；不进入 M2 发布 |
| RTMP | `rtmp://` | C | P2/M3 | 默认不做 |
| DRM/CENC | pssh/ContentProtection | A | M1-C/M2 | 禁止 B/C/投屏绕过 |
| HDR Vivid | 元数据/设备能力 | A | P1/M2 | Native 不做 |
| 投屏/PiP/后台 | 用户动作 | A | PiP/后台 M1.5；投屏 M2 | 强制 A |
| 未知 scheme | — | 拒绝 + 文案 | M1 | 不交给 AVPlayer |

### 2.5 EngineRouter 状态机

状态：`Idle → Probing → Planning → Opening → Active → Recovering → Failed → Released`。

| 迁移 | 触发 | 动作 |
|---|---|---|
| Idle → Probing | `open(spec)` | `generation++`；取消旧 in-flight；启动探测定时器（本地 50ms、网络 2s；探测目标 1.5s） |
| Probing → Planning | 探测完成/超时 | 产出 `ProbeResult`；超时按 unknown 处理 |
| Planning → Opening | 生成 `RoutePlan` | 校验阶段闸门、能力、DRM/HDR/PiP/投屏强制规则；选择 ladder |
| Opening → Active | 引擎 prepare + 首帧/就绪 | 绑定 `PlaybackClock`/`SurfaceLease`；发布 `route-changed` |
| Opening → Recovering | 引擎错误 | 错误分类；决定同引擎重试或跨引擎回退 |
| Active → Recovering | 运行期错误/服务死亡/Surface 丢失 | 暂停命令队列；执行恢复策略 |
| Recovering → Active | 恢复成功 | `generation++`；重锁时钟；重放 snapshot |
| Recovering → Failed | 重试/回退耗尽 | 保留 `ProbeResult`、错误链、能力快照；UI 分类文案 |
| Failed → Opening | 用户重试/换源 | `generation++`；新 `MediaSpec` |
| 任意 → Released | `close()`/页面真正退出 | 先 `Active/recover` 停止，引擎 `close()` 幂等；清 lease；回调注销 |

不变量：

- 任一时刻最多一个 `Active` 引擎；一个引擎最多一个显示 lease。
- `open` 期间收到新 `open`：旧 generation 标记取消；旧引擎 `close()` 必须幂等；新请求不得复用旧 `SurfaceLease`。
- 自动回退最多 1 次；同引擎重试最多 3 次（指数退避 1/2/4s）。
- `Failed` 不得自动循环重试；用户手动重试才进入 `Opening`。

### 2.6 能力探测（CapabilityService）与设备分级

**探测项**（后台 TaskPool/worker 一次性完成，只查 capability，不创建解码器）：

1. 视频 MIME：AVC/HEVC/MPEG2/MPEG4/H263/VC1/WMV3/VP8/VP9/AV1/VVC/RV30/RV40/DVVIDEO 等（字面量探测，避免静态引用高版本枚举）。
2. 音频 MIME：AAC/MP3/FLAC/Vorbis/Opus/APE/AMR/AC3/EAC3/DTS/TrueHD/ALAC/AudioVivid 等。
3. 每项：`IsHardware`、`IsSecure`（@24 门控）、`GetMaxSupportedInstances`、宽高/帧率范围、profile/level、像素格式、低延迟特性。
4. 设备：`deviceInfo.sdkApiVersion/deviceType/performanceClass`、内存上限、屏幕刷新率/HDR 格式、热等级。
5. 缓存 key = `sdkApiVersion + 设备型号 + OS build + abi + appVersion + schemaVersion`；系统升级/解码器变化失效；缓存损坏重探。

**与播放结果冲突**：以播放结果修正缓存（“探测说支持但实际失败”），不对外承诺探测结论。

**设备分级（T-12）**：

| 档位 | 判据（满足多数） | 播放策略 | UI/视觉 | 缩略图/库 | 字幕 |
|---|---|---|---|---|---|
| HIGH | 4K60 HEVC/AV1 硬解、RAM ≥8GB、120Hz/HDR、API ≥23 | 4K 优先、缓冲 5s、硬解 | 完整动效/材质/blur（受门控） | 并发 4、预取海报 | libass/双 ASS 允许（≤8ms） |
| MEDIUM | 4K30 或 1080p60、RAM 6–8GB、60/90Hz、API 20–23 | 1080p 优先、缓冲 4s、硬解优先 | 减少 blur/粒子，spring→曲线 | 并发 2 | ASS basic + 双字幕 |
| LOW | 1080p30、RAM ≤6GB、60Hz、软解为主 | 1080p30、缓冲 3s、软解兜底 | 无 blur/材质/光效，120ms 淡入 | 并发 1、关闭海报预取 | 单字幕、无阴影/描边 |

分级只影响体验，不影响正确性；未知能力按 MEDIUM 保守；用户手动“性能优先/画质优先”可覆盖自动档，但解码上限/安全限制不可覆盖。

### 2.7 能力/失败降级矩阵

| 故障/限制 | 检测 | 降级 | 用户提示 | 证据 |
|---|---|---|---|---|
| A 不支持容器（5400106/801） | `prepare` 错误码 | M2：B 候选（探测通过）；否则提示不支持；M1 直接提示 | “不支持该格式/容器” + 原因 | E/C |
| 设备无该视频编码 | Capability + 实际打开 | 软解（B/C）→降分辨率/码率（HLS/DASH）→停止 | “设备不支持该编码/分辨率” | C/D |
| 硬解失败（B/C） | `Create/Configure/Start` 失败 | 销毁→软解一次→报错；不改变进度/音轨 | 不弹全屏，toast/诊断 | D |
| DRM 无匹配方案 | `mediaKeySystemInfoUpdate` + drm 探测 | 停止，不降级明文 | “设备不支持该版权保护” | C/D |
| HDR Vivid 不支持 | 元数据 + 显示能力 | A 播 SDR/系统 tone map；Native 拒绝 | 隐藏“Vivid”标识 | C/D |
| HDR10/HLG 在 SDR 屏 | 显示能力 | A 播，系统 tone map；不叠应用 tone mapping | 不虚标 HDR | C/D |
| Surface 丢失 | `onSurfaceDestroyed`/尺寸 0 | 停渲染→重建 lease→`SetSurface`→从关键帧恢复；音频按策略继续 | “画面恢复中” | E/D |
| 后台被系统挂起/停止 | `StateChangeReason.BACKGROUND`/连续任务取消 | 保存进度→暂停/重建会话 | “后台播放受限” | D |
| 网络瞬态错误 | 5411002/5411003/5411004/5411005 | 退避重试（1/2/4s，最多 3 次）；VOD 保留位置；直播回边缘 | “网络异常，正在重连” | E/D |
| 网络非瞬态（403/404/DRM/格式） | 错误码 | 不重试；提示/换源/诊断 | 分类文案 | E |
| 投屏失败/断连 | cast error/outputDeviceChange | 停代理→重获 lease→seek 远端最后位置→本地恢复；最多一次自动重连 | “已回到本机播放” | D |
| PiP 不可用/失败 | `isPiPEnabled`/错误码 | 隐藏入口/回全屏；播放不中断 | “当前设备不支持画中画” | D |
| 字幕解析失败 | 解析错误/编码错误 | 保留旧轨或关闭字幕；提示重选编码/文件 | “字幕无法解析” | E |
| 设备低端/热/内存压力 | DeviceTier/thermal/onMemoryLevel | 按 T-12 固定顺序降级（见 §11.6） | “已为你优化性能” | D |
| API 缺失（@23/@26） | `sdkApiVersion`/`canIUse` | 使用 API20 等价路径/隐藏入口 | 不提示或“当前系统版本不支持” | E |
| Native 库加载失败 | `dlopen`/`dlerror` | B/C 功能不可用；A 正常 | “该来源需要完整版组件” | E/D |
| RDB 损坏/迁移失败 | 14800011/异常 | backup/restore→重命名坏库重建 | “媒体库索引重建，原文件不受影响” | E |
| 代理/凭据失败 | 代理 4xx/Asset 错误 | 停止投屏→本地恢复；提示重新登录 | 不泄露上游响应 | E/D |

### 2.8 引擎回退协议（K-14）

**不做运行时无缝 handoff**。回退流程：

1. `snapshot = session.getSnapshot()`：位置、音量、倍速、音轨偏好、字幕轨/延迟、A-B、画面比例、播放意图。
2. UI 进入 `EngineSwitching`：200ms 淡出→loading→200ms 淡入；禁止用户冲突命令；提供“取消等待”。
3. `old.close()` 完成（停止生产者→停解码→停音频→释放 Surface 引用→注销回调）。
4. `new.open(spec, lease, plan)`；`prepare()`；`seek(snapshot.positionMs)`；恢复轨道/倍速/音量。
5. 新引擎首帧后撤销旧占位；失败回原引擎一次（若原引擎仍可用），再失败进入错误页。
6. 自动回退 ≤1 次；DRM/HDR Vivid/PiP/投屏源禁止回退；回退原因写诊断，但不对用户暴露内部引擎名（用“兼容模式”）。

**回退矩阵**：

| 源 | ladder | 阶段 |
|---|---|---|
| 未知/普通 A 支持源 | `[A]` | M1 |
| A 不支持的传统容器 | `[A, B]` 或 `[A, C]`（探测后） | M2 |
| 本地/HTTP AVI/WMV/ASF/RMVB/FLV/VOB | `[B]`（探测通过），否则 `[C]`/提示 | M2/M3 |
| SMB | `[C]` 或 `[A(proxy)]` | M2 |
| RTSP/RTMP | `[C]` | M3（RTSP 受 ADR-006 门控；RTMP P2 不发布） |
| DRM/HDR Vivid/投屏/PiP/后台 | `[A]` | 全阶段 |

### 2.9 阶段闸门与 feature flag

| Flag | 默认 | 打开条件 | 关闭影响 |
|---|---|---|---|
| `engine_b` | 关 | M2 且构建包含 B；容器探测通过 | A 正常；传统容器提示不支持 |
| `engine_c` | 关 | M2；仅 SMB 构建可用（RTSP/RTMP 为 M3） | SMB/RTSP 入口隐藏/提示 |
| `avsession` | 开（M1） | M1-C；AVSession API 可用 | 系统播控/通知/锁屏不可用；前台播放继续 |
| `background` | 开（M1） | M1-C；KEEP_BACKGROUND_RUNNING + 音频 | 后台仅前台播放；不假装后台 |
| `pip` | 开（M1） | M1-C；设备支持 PiP | PiP 入口隐藏/回全屏 |
| `cast` | 关 | M2；AVCastPicker/Controller + 代理安全通过 | 投屏入口隐藏 |
| `lan_proxy` | 关 | M2；代理安全测试通过 | 本地/鉴权源不可投屏 |
| `smb` | 关 | M2；libsmb2 构建/凭证安全通过 | SMB 入口隐藏 |
| `dlna_browse` | 关 | M2；SSDP/SOAP/XML 安全通过 | DLNA 浏览隐藏 |
| `libass` | 关 | M2；libass 构建/性能通过 | 复杂 ASS 回退基础渲染 |
| `pgs` | 关 | M2；PGS/VobSub 解码通过 | 位图字幕提示不支持 |
| `hds` | 关 | API/syscap/设备满足且用户开启 | 标准 ArkUI |
| `ui_material` | 关 | API26 + 设备支持 + 用户开启 + 非播放态 | 纯色/半透明 |
| `diagnostics` | 调试开 | 用户主动打开 | 仅基础错误 |

**闸门求值顺序**：编译期关闭 → 阶段关闭 → syscap/API 不满足 → 设备档位/热/内存 → 用户关闭 → 默认值；任一不满足即关闭（fail closed）。引擎 B/C 的 `.so` 不得在首屏静态加载。

---

## 3. Engine A：AVPlayer 生命周期

### 3.1 所有权模型

- 每个 `PlayerSession` 拥有一个 `media.AVPlayer` 实例；M1 全局同一时刻最多一个活动播放会话（mini/full 共享）。
- 切源优先 `reset()` 复用实例（回 `idle`），只有实例损坏/服务死亡才 `release()` + 重建。
- `AVPlayer` 的 `stateChange` 是命令结果的唯一权威落账；命令返回值只用于错误分类。
- 回调先注册再设源；`surfaceId` 在 `prepare` 前设置；`audioRendererInfo`/`audioInterruptMode` 在首次 `prepare`/`play` 前设置。

### 3.2 AVPlayer 状态迁移（SDK 26 事实）

| 当前状态 | 命令/事件 | 目标状态 | 备注 |
|---|---|---|---|
| idle | 设置 `url`/`fdSrc`/`dataSrc`/`setMediaSource` | initialized | 无效源可能直接 error |
| initialized | `prepare()` | prepared | 5400102（状态）/5400106（格式）/5400104（超时） |
| prepared | `play()` | playing | 首帧由 `startRenderFrame` 标记 |
| playing | `pause()` | paused | — |
| playing | 自然播完 | completed | `loop=true` 时不进入 completed |
| paused | `play()` | playing | — |
| completed | `play()` | playing | **SDK 注释：从头重播**；产品层必须先拦截走 P-11 |
| prepared/playing/paused/completed | `stop()` | stopped | 释放内存资源，保留属性 |
| stopped | `prepare()` | prepared | 允许再次 prepare |
| initialized/prepared/playing/paused/completed/stopped/error | `reset()` | idle | 重置源与 loop，保留其他属性 |
| 除 released 外任意 | `release()` | released | 终态，不可复用 |
| 任意（播放服务错误） | `on('error')` | error 或不变 | SDK：并非所有 error 事件都进入 error 态 |
| 任意（系统后台） | `StateChangeReason.BACKGROUND` | 可能 paused/stopped | 无 Media Controller/后台任务时可能被挂起/停止 |
| prepared/playing/paused/completed | `seek()` | 不变 | `seekDone` 通知；连续模式无 `seekDone` |

命令白名单外的调用统一 5400102；实现层必须先校验状态，再调用 AVPlayer，避免把“状态错误”误报为格式/网络错误。`stop()` 后不能直接 `play()`；需 `prepare()`（或 `reset()` 后重设源）。

### 3.3 PlayerSession 应用状态机

状态：`Idle → Preparing → Ready → Playing ↔ Paused → Buffering ↔ Playing → Ended → Idle`，另有 `Seeking`、`Error`、`Releasing`、`EngineSwitching`。

| 迁移 | 触发 | 动作 |
|---|---|---|
| Idle → Preparing | `open(spec)` | 建/复用 AVPlayer；注册回调；设音频配置；绑定 lease；设源；`prepare()` |
| Preparing → Ready | `prepared` | 更新轨道/时长/尺寸；恢复字幕/音轨偏好；等待 `play` 或自动播放 |
| Ready → Playing | `play()`/autoPlay | 调 `play()`；保持 `wasPlaying=true` |
| Playing → Paused | `pause()`/焦点丢失/用户手势 | 调 `pause()`；记录 `userPaused` |
| Paused → Playing | `play()` | 只在 `prepared/paused` 允许 |
| Playing/Paused → Buffering | `bufferingUpdate(START)` 持续 >300ms | UI 显示缓冲；时钟冻结/继续按策略 |
| Buffering → Playing | `bufferingUpdate(END)` + 有数据 | 恢复；重锚时钟 |
| Playing → Ended | `completed` | 不自动 `play()`；交给 P-11 完成行为；保存进度 |
| Ended → Idle | `stop()`/`reset()` | 清理会话状态；保留历史/队列 |
| 任意 → Error | `on('error')` | 分类；停止命令；进入 `ErrorRecovery` |
| 任意 → Releasing | 页面销毁/切源 | `off` 所有回调→`release()`；释放 lease；清定时器 |
| 任意 → EngineSwitching | Router 回退 | 按 §2.8 |

**首帧**：`startRenderFrame` 只表示“送到显示模块”，不等于真实上屏；UI 在首帧前显示 loading，首帧后 120ms 淡入；禁止显示上一媒体残帧。

### 3.4 设源、命令与事件账本

**设源顺序（Engine A）**：

```
createAVPlayer() → 注册 stateChange/error/startRenderFrame/seekDone/timeUpdate/
bufferingUpdate/videoSizeChange/trackChange/audioInterrupt/mediaKeySystemInfoUpdate
→ 设 audioRendererInfo（initialized；首次 prepare 前）
→ 设 audioInterruptMode（首次 play 前）
→ 设 surfaceId（首次仅 initialized；之后 prepared/playing/paused/completed/stopped 可更新）
→ 设 url/fdSrc/dataSrc 或 setMediaSource(createMediaSourceWithUrl/fd/loader)
→ prepare() → play()
```

**事件账本**：

| 事件 | 用途 | 不用于 |
|---|---|---|
| `stateChange` | 唯一状态落账 | 不用命令返回值猜状态 |
| `error` | 错误分类；不一定进入 error 态 | 不把 error 字符串当分支 |
| `startRenderFrame` | 首个渲染帧；结束初始 loading | 不等于真实上屏 |
| `seekDone` | 匹配 generation 后解除 seeking | 连续 seek 不触发 |
| `timeUpdate` | UI 低频校正（100ms） | 不作主时钟；直播不支持 |
| `bufferingUpdate` | BUFFERING_START/END/PERCENT/CACHED_DURATION | 不重建第二套缓冲 |
| `videoSizeChange` | 更新画面比例/布局 | 不触发 Surface 重建 |
| `trackChange` | 切轨事务完成/失败判定 | 不假设同步完成 |
| `audioInterrupt` | 焦点状态机输入 | 不直接 play/pause 用户意图 |
| `mediaKeySystemInfoUpdate` | DRM 初始化 | 不在 prepare 后补设 |

### 3.5 关键 API 与版本闸门

| 能力 | API | @since | 约束 |
|---|---|---|---|
| 创建 | `media.createAVPlayer()` | 9 | 建议单应用 ≤16；芯片可能更低（RK3568 建议 6） |
| 源 | `url` / `fdSrc` / `dataSrc` | 9/9/10 | 本地只 FD；`dataSrc.fileSize=-1` 禁 seek/倍速/loop/replay；MP4 moov 必须前置或 <10MB |
| MediaSource | `createMediaSourceWithUrl(url, headers?)` | 12 | 注释列 HLS/HTTP-FLV/DASH/HTTPS |
| MediaSource | `setMediaSource(src, strategy?)` | 12 | idle 状态 |
| Loader | `MediaSourceLoader`/`setMediaResourceLoaderDelegate` | 18 | 回调立即返回；-2 停止/-3 缓冲满 |
| 多码率 FLV | `createMediaSourceWithStreamData` | 19 | 仅 HTTP-FLV 多码率 |
| FD/DataSource 封装 | `createMediaSourceWithFd/DataSource` | 26 | **M1 不可用** |
| 播放列表 | `addPlaybackMediaSource/advanceTo...` | 26 | **M1 不可用** |
| 控制 | `prepare/play/pause/stop/reset/release` | 9 | 按状态白名单 |
| seek | `seek(ms, mode)` | 9 | `SEEK_NEXT/PREV_SYNC` @8；`SEEK_CLOSEST` @12；`SEEK_CONTINUOUS` @18 |
| 连续 seek 探针 | `isSeekContinuousSupported()` | 18 | false → 普通 seek 节流 |
| 倍速 | `setSpeed(PlaybackSpeed)` / `setPlaybackRate(number)` | 9 / 20 | 枚举无 4x；`setPlaybackRate` API24 及以下 [0.125,4.0] |
| 位置 | `getPlaybackPosition()` | 18 | ms；不要用 `currentTime` 做精确判断 |
| 呈现时间 | `getCurrentPresentationTimestamp()` | 23 | µs；stagemodelonly |
| 统计 | `getPlaybackStatisticMetrics()` | 23 | API20 无；自建计数器 |
| 可 seek 区间 | `getSeekableTimeRanges()` | 26 | M1 不可用 |
| 轨道 | `getTrackDescription/selectTrack/deselectTrack/getSelectedTracks` | 9/12 | 字幕轨 `track_type==2` |
| 当前轨 | `getCurrentTrack(MediaType)` | 26 | API20 用 description + selected 反查 |
| 字幕外挂 | `addSubtitleFromFd/Url` | 12 | 必须 `fdSrc` 后、`prepare/play` 前；只 srt/vtt；播放中换字幕要 reset |
| DRM | `setDecryptionConfig`/`mediaKeySystemInfoUpdate` | 11 | 只在 A |
| AVSession | `createAVSession` 等 | 10 | 单 Ability 单 Session |

### 3.6 Engine A 失败与降级

1. `prepare` 5400106 → M2 进入 Router B/C 候选；M1 提示“不支持格式”，不假装可回退。
2. 5400105 服务死亡 → 重建 AVPlayer 一次，`seek(lastPos)`，恢复原播放态；再失败进错误页。
3. 5400107 音频中断 → 暂停并等待焦点；不自动恢复用户手动暂停。
4. 5400102 → 应用状态机 bug；记录诊断，修正状态，不让用户重试。
5. 201/5411012 → 权限/明文文案；不提供“忽略证书”。
6. Surface 相关错误 → 按 §6.5 先 `pause()`/合法状态更新 `surfaceId`，失败则 `reset()` 重建。
7. 网络错误 → 按 5411xxx 分类；只对瞬态错误重试；DRM/404/403/格式不重试。

---

## 4. Engine B：SystemNative 管线（M2）

### 4.1 范围与阶段

- **目标**：补 AVPlayer 不承诺或系统解码更合适的 **本地/HTTP 传统容器**：AVI/WMV/ASF/RMVB/FLV/VOB 等（以 `OH_AVSource` 实际能力为准）。
- **不承诺**：DRM、HDR Vivid、PiP、投屏、后台系统播控；这些强制 A。
- **阶段**：M2，`engine_b` flag；首版不进入 M1 用户可见路由。
- **API 基线**：`compatibleSdkVersion 20`。API20 的 `OH_AVSource` 容器覆盖有限（AVI/FLV/MPEG-PS 基础；WMV/3GP/M4V @22；RM/RMVB @23）。**禁止按 FFmpeg 容器表假设 B 可打开**。

### 4.2 调用链

```
MediaSpec(fd/url)
  → OH_AVSource_CreateWithFD / CreateWithURI（URI 仅 HTTP progressive，不支持 HLS/DASH）
  → OH_AVSource_GetSourceFormat / GetTrackFormat
  → OH_AVDemuxer_CreateWithSource
  → SelectTrackByID(video/audio/subtitle)
  → 循环 ReadSampleBuffer（@11）→ OH_AVBuffer_GetBufferAttr/GetAddr
      ├─ 视频 → OH_VideoDecoder_CreateByMime → Configure → SetSurface → Prepare/Start
      │        → OnNeedInputBuffer/OnNewOutputBuffer → RenderOutputBufferAtTime
      └─ 音频 → OH_AudioCodec_CreateByMime → Configure → Start
               → PCM → OHAudio AudioRenderer（NORMAL）
  → PlaybackClock（AudioClock/steady）→ 帧调度/字幕
```

### 4.3 解封装与时间戳

1. 只读选中轨的样本；`OH_AVDemuxer_ReadSampleBuffer` 的 `OH_AVCodecBufferAttr.pts`（µs）驱动时间轴。
2. **无 PTS 的容器**（AVI/MPG/WMV 官方明确可能没有 PTS）：按帧率/显示顺序合成时间戳；VFR 容器记录实测帧间隔，不做“均匀 30fps”假设。
3. EOS 用 flag 处理；seek 后清空所有队列；`OH_AVDemuxer_SeekToTime` 的 mode 用 `SEEK_MODE_NEXT_SYNC/PREVIOUS_SYNC/CLOSEST_SYNC`。
4. 索引缺失/损坏：可播放则禁用精确 seek；不可播放则错误提示，不做无限重试。

### 4.4 解码与渲染

- 解码器优先 `OH_AVCodec_GetCapabilityByCategory(mime,false,HARDWARE)`；为空/实例不足 → `SOFTWARE`；仍失败 → Engine C 软解（M2/M3）或报错。
- Surface 模式：`OH_VideoDecoder_SetSurface(codec, lease.window)` 必须在首次 `Prepare` 前；executing 态可切换；`Configure` 参数含 `OH_MD_KEY_CODEC_MIME/WIDTH/HEIGHT/PIXEL_FORMAT/FRAME_RATE/CODEC_CONFIG`。
- 零拷贝：不 `GetBufferHandle`、不 mmap、不 CPU 读回；`SET_USAGE` 清除 CPU_READ/WRITE；截图/缩略图走独立路径（P-13/P-14）。
- 帧调度：`OH_VideoDecoder_RenderOutputBufferAtTime(codec,index,targetNs)`；迟到 >40ms 丢帧，过早 >100ms 等待，队列 ≤3；不得把远期时间戳直接交给 Surface。
- 旋转：优先 demux 元数据 `OH_MD_KEY_ROTATION`/`OH_MD_KEY_VIDEO_TRANSFORM_TYPE`，UI 方向锁不重建 Surface。

### 4.5 音频管线

- 音轨解码 → PCM（内部 F32/48kHz/stereo 统一，末端按设备能力转 S16LE）→ OHAudio `AudioRenderer`。
- OHAudio 默认 `AUDIOSTREAM_LATENCY_MODE_NORMAL`；FAST 仅实验并需 `GetFastStatus` 验证。
- 重采样/downmix：Engine C 可用 libswresample；Engine B 用自研 resampler/API26 `OH_AudioConverter`（门控）。
- 音频时钟：`OH_AudioRenderer_GetAudioTimestampInfo`（@15）+ `GetLatency`（@23，起始/路由变化查，不高频调用）。
- EQ/DRC/音量增强/音频延迟校准仅在 B/C；AVPlayer 无 PCM 注入点，UI 必须置灰/说明。

### 4.6 seek/切轨/flush

**seek**：`generation++` → 停调度 → `OH_AudioRenderer_Flush` → `OH_VideoDecoder_Flush` → `OH_AVDemuxer_SeekToTime` → 清空 packet/PCM 队列 → 从关键帧喂入 → 新 generation 首帧上屏后解除 blackout → 重锁时钟。

**切轨**：`SelectTrackByID(new)` → 对应解码器 flush → 若编码参数变化则重建解码器 → 重新喂 `CODEC_CONFIG` → 音频 renderer 参数变化时重建/重配 → 等待首个新轨帧/音频时间戳 → 事务提交。失败回滚到旧轨并 flush 回旧轨。

### 4.7 线程、队列与背压

| 组件 | 线程 | 约束 |
|---|---|---|
| 控制 | 独立控制线程 | 命令串行；不跨线程直接调 OHCodec 控制 API |
| reader | demux 线程 | 有界 packet 队列：视频 32 包/32MB 取小；音频 64 包/8MB；高/低水位 75%/25% |
| 视频解码 | 系统回调线程 | 回调只入队；调度器出队渲染 |
| 音频解码 | 系统回调线程 | 只写 PCM ring；不阻塞 |
| 音频渲染 | 系统音频回调线程 | 不分配/不加锁/不做 I/O；PCM 不足输出静音并记 underrun |
| 时钟/统计 | 可选线程 | 1–10Hz 采样；不忙等 |

所有等待 50ms 超时并检查 cancel generation；错误回调只置原子错误码并唤醒控制线程，由控制线程统一 teardown。

### 4.8 Engine B 错误与降级

| 错误 | 分类 | 动作 |
|---|---|---|
| `OH_AVSource` 打不开 | 不适用 | B 不可用，交 C/提示；不是“格式损坏” |
| 解码器创建/配置失败 | FALLBACK | 软解一次（C）或提示“设备不支持该编码” |
| seek 失败/无索引 | DEGRADE | 近似关键帧 seek/禁用精确 seek，提示 |
| 音频解码失败 | DEGRADE | 静音视频 + 提示；尝试重建一次 |
| `SetSurface` 状态错误 | FATAL/RETRY | Stop→重建 decoder；buffer 模式检查 |
| 长时间 underrun | DEGRADE | 增大缓冲/降复杂度；记录 |
| 任何 B 失败 | — | 不回退 A（A 本来不支持该容器） |

### 4.9 Engine B 验收边界

- E：模拟器只验证 MP4(H.264/AAC) 链路、状态机、错误路径；**不代表 B 的目标容器**。
- D：AVI/WMV/RMVB/FLV/ASF/VOB 逐容器/逐设备；seek/切轨/长播；Surface 重建；30min soak。
- C：`OH_AVSource` 容器覆盖、profile/level、B 与 A 的重叠容器路由。

---

## 5. Engine C：NetworkNative 管线（M2 只 SMB；RTSP/RTMP 为 M3）

### 5.1 范围与协议

- **目标**：M2 只承诺 SMB（libsmb2 + FFmpeg 自定义 AVIO）；RTSP/RTMP 归 M3（ADR-006），不进入 M2 发布；FTP/SFTP/NFS 为 M3/P2，不作为 M2 承诺。
- **不承诺**：DRM、HDR Vivid、PiP、投屏；投屏需要 LAN 代理，不能直接把 C 的会话推给远端。
- **M1/M2**：M1 不打包/不打开；M2 仅 SMB 可用；M1/M2 对 RTSP/RTMP 显示“暂不支持该协议”。

### 5.2 网络后端

| 后端 | 用途 | 约束 |
|---|---|---|
| libsmb2 | SMB 浏览与读取候选 | 接入要求 SMB2/3、必需签名并支持 seal，禁用 SMB1、guest、NTLMv1 和明文 `NTLM_USER_FILE`。构建关闭 Kerberos（C/待验证）。CVE-2025-57632 覆盖待验，入口受 G-E2 约束。[K-38 构建配置](research/12-build-native.md#k-38-libsmb2--libcurl-构建与-pin) |
| libcurl 8.23.0 | WebDAV 浏览/鉴权/探测；FTP/SFTP（M3，可选） | TLS 校验不可关；不加载 `.netrc`；`CURLOPT_PROTOCOLS_STR` 限制；关闭未用协议 |
| FFmpeg（LGPL） | demux / 自定义 AVIO / 软解兜底 | 禁网 base，硬解直连 OHCodec。[K-37 构建配置](research/12-build-native.md#k-37-ffmpeg-lgpl-构建配置) |
| 自定义 AVIO | `avio_alloc_context(read/seek)` | read 支持超时/取消/短读/EOF；seek 返回实际位置；回调不阻塞 |

### 5.3 调用链

```
SMB: smb2_connect_share → smb2_pread
  → AVIOContext.read/seek → avformat_open_input/av_read_frame
RTSP: FFmpeg rtsp demuxer（M3；net 变体不构建，恢复需 ADR-006 修订；TCP interleaved 优先）
  → packet queue
  → OHCodec(video) → Surface / OHCodec(audio) → OHAudio
  → PlaybackClock → 渲染/字幕
```

- FFmpeg 只做 demux/AVIO/软解；硬解使用 `AVCodecParameters` → `OH_VideoDecoder_Configure/SetSurface/Start`；音频 → `OH_AudioCodec_*` → OHAudio。
- Annex-B 转换用 `h264_mp4toannexb`/`hevc_mp4toannexb` bsf；`CODEC_CONFIG` 从 `AVCodecParameters.extradata` 取。
- 每个 `AVFormatContext` 单线程使用；packet/frame 生命周期严格 alloc/unref；错误路径也释放。

### 5.4 协议适配

**SMB**：

- URL：`smb://[domain;]user@host/share/path`；凭据用 `smb2_set_user/password/domain`，不把密码放 URL。
- 浏览：`smb2_opendir/readdir`；播放：Engine C，或 A 经**本地回环 listener（仅 bind `127.0.0.1`，供 MediaSourceLoader/AVPlayer 使用）**或**投屏 LAN 代理（bind 具体 LAN IP，见 §9.10）**。两者是独立 listener，不复用同一端口/绑定地址；**不得把 `smb://` 直接塞给 AVPlayer 作为唯一方案**（loader 是否接收非 HTTP scheme 未验证）。
- SMB 禁用匿名、guest、SMB1 和 NTLMv1。签名失败时拒绝连接，seal 可选并须在 UI 明示。CVE-2025-57632 的上游修复记录见 K-38。SMB 保持禁用，等待 G-E2 的回归和 ASan 验证。[K-38 构建配置](research/12-build-native.md#k-38-libsmb2--libcurl-构建与-pin) · [G-E2 门禁](GATES.md)

**RTSP**：

- 默认 `rtsp_transport=tcp`（RTP/RTCP interleaved），UDP 仅 LAN 且用户开启；`fflags=nobuffer`、`flags=low_delay`、超时/抖动缓冲参数；keepalive 30s。
- 认证 Basic/Digest 由 FFmpeg；低延迟 0.5–1.5s 目标（D 未验收）；seek 不承诺。
- **R-01（已关闭）**：ADR-006 已裁决——M2 只构建/发布 base（`--disable-network`），net 变体不构建；RTSP/RTMP 归 M3，不进入 M2 发布。恢复前提：ADR-006 修订 + CVE-2026-107696 复核 + 重定向 ≤2 跳/超时/取消/URL 校验/ASan fuzz（G-E3）。

**RTMP**：P2/M3，只播不推；默认关闭；不打包/不启用；失败无回退（建议 HLS/HTTP-FLV）。

### 5.5 时钟与同步

- 与 B 共用 `PlaybackClock`：OHAudio 时间戳为主；无音频/失败用 steady；RTSP 可用 RTCP SR，无 SR 用到达时间。
- 直播：`targetNs = nowNs`，队列 ≤2；落后超过 1 GOP 追最新关键帧；不补旧帧。
- 重连：0.5/1/2/4/8s 退避，最多 5 次；重连后重建解码器/时钟；认证/404/格式错误不重试。

### 5.6 构建变体与许可证绑定

| 变体 | configure | 用途 | 风险 |
|---|---|---|---|
| base | `--disable-gpl --disable-nonfree --disable-network --disable-everything` + allowlist | SMB/本地/自定义 AVIO | 默认安全基线 |
| net（不构建） | `--enable-network` + allowlist `rtsp,rtmp,rtp,udp,tcp`；不开 FFmpeg TLS | RTSP/RTMP（M3；需 ADR-006 修订后才评估） | 当前不构建、不发布；单独 SBOM/CVE/评审 |

- 动态 `.so` + SONAME；提供源码/构建脚本/NOTICE/重链接材料；HAP 签名与 LGPL 重链接张力登记为 P0/P1。
- FFmpeg 和 libsmb2 的源码 pin 与组件配置由 K-37 和 K-38 的构建脚本锁定。其余版本 pin 以 `12-build-native.md` 为准。libcurl 8.23.0、OpenSSL 3.5.x LTS。[K-37 构建配置](research/12-build-native.md#k-37-ffmpeg-lgpl-构建配置) · [K-38 构建配置](research/12-build-native.md#k-38-libsmb2--libcurl-构建与-pin)

### 5.7 Engine C 验收边界

- E：模拟器只测 FFmpeg demux + OHCodec 软解桩（H.264/AAC 本地文件）、错误映射、重连状态机；不测 SMB/RTSP 吞吐。
- D（M2）：SMB2/3 signing/seal、断线重连、4K、seek、8h soak。
- D（M3，不进入 M2 发布）：RTSP TCP/UDP、RTSP 摄像头长尾；需 ADR-006 修订与 G-E3 证据。
- C：协议/服务器能力、Kerberos、SMB 服务器差异、RTSP 摄像头长尾。

---

## 6. SurfaceLease/SurfacePool 与呈现形态

### 6.1 角色与所有权

| 角色 | 用途 | 是否共享根 Surface | 是否 pin | 释放时机 |
|---|---|---|---|---|
| `fullscreen` | 全屏播放器 | 是（根 XComponent） | 否 | 真正退出播放/切源 |
| `mini` | 迷你播放器 | 是（同一 XComponent，只改 rect） | 否 | 关闭 mini/停止播放 |
| `pip` | 系统画中画 | 使用当前页 XComponent lease | 是 | STOPPED/ERROR/退出 |
| `preview` | 拖动预览/缩略图 | 独立 lease | 否 | 预览关闭 |
| `cast-local-placeholder` | 投屏时本地占位 | 无（cast 不本地渲染） | 否 | 回滚时重新 acquire |

- **单例只保留 SurfacePool，不保留 Surface**。渲染者只持 lease，不缓存裸 `surfaceId`。
- `fullscreen`/`mini` 共享同一 XComponent 与同一 lease，`mode` 变化不重建 Surface；PiP 仍按 C-10 使用当前页 XComponent 并 pin；预览独立 lease，不得与主画面共用。
- 一个 lease 同一时刻只允许一个渲染者；需要多渲染者时各自 lease（例如预览）。

### 6.2 SurfaceLease 状态机

状态：`free → bound → pinned → lost → released`。

| 迁移 | 触发 | 动作 |
|---|---|---|
| free → bound | `acquire(role, surfaceId)` | 校验 surfaceId 非空；`refs=1`；记录 epoch |
| bound → pinned | `pin('pip'/'fullscreen-transition')` | `pinCount++`；pin 期间禁止 release |
| pinned → bound | `unpin()` | `pinCount--`；为 0 可释放 |
| bound/pinned → lost | `onSurfaceDestroyed`/尺寸 0/窗口销毁 | `epoch++`；通知消费者；`AVPlayer.surfaceId` 不指向失效 id；渲染停止 |
| lost → bound | `rebind(newSurfaceId)` | `epoch++`；重建 `OHNativeWindow`；清残帧；从关键帧恢复 |
| bound/pinned → released | `release()`（refs=0 且 pinCount=0） | 释放 native window 引用；lease 不可复用 |
| lost → released | 页面销毁/引擎关闭 | 同上；幂等 |

**不变量**：

1. `surfaceId` 不为空字符串；`epoch` 只增不减。
2. 旧 epoch 的帧/回调必须丢弃；每个异步渲染回调携带 `(leaseId, epoch)`。
3. `pin` 计数成对；PiP 活跃期间不得 release。
4. native window 创建/销毁成对，引用计数成对；接口非线程安全，窗口操作只在控制线程/事件队列串行化。
5. `release()` 幂等；`released` 不可复用。

**SurfacePool 状态机**：`UNINITIALIZED → READY → DRAINING → DISPOSED`。

| 迁移 | 触发 | 动作 |
|---|---|---|
| UNINITIALIZED → READY | 首个 `acquire`/根 XComponent `onLoad` | 建立角色索引（fullscreen/mini/pip/preview/cast-placeholder）；不创建 Surface |
| READY → READY | acquire/pin/rebind/release | 维护 lease 表、引用计数、role→lease 映射；拒绝重复 role 的第二个活动 lease |
| READY → DRAINING | 页面退出/引擎关闭/应用销毁 | 停止新 acquire；通知所有 lease 停止渲染；等待 refs→0 |
| DRAINING → DISPOSED | 所有 lease released | 清表；允许根 XComponent 销毁；不得再 acquire |
| DRAINING → READY | 取消退出/重新进入播放 | 仅当无 lease 被强制释放时允许；epoch 继续单调 |

- `SurfacePool` 只管理 lease 生命周期与 role 索引，不持有“全局 Surface”，不跨引擎共享；`fullscreen`/`mini` 是同一 lease 的两种 mode，不是两个 lease。
- 根 XComponent 的销毁必须发生在 `DISPOSED` 之后；`DRAINING` 期间不得销毁根 XComponent，否则旧回调会访问已释放对象。

### 6.3 关键 API 与状态约束

| 能力 | API | @since | 约束 |
|---|---|---|---|
| Surface 获取 | `XComponentController.getXComponentSurfaceId()` | 9 | `XComponentType.SURFACE` |
| Surface 生命周期 | `onSurfaceCreated/Changed/Destroyed` | 12 | UI 线程 |
| Surface 区域 | `setXComponentSurfaceRect(rect)` | 12 | px；offset 相对 XComponent |
| AVPlayer 绑定 | `AVPlayer.surfaceId` | 9 | 首次仅 initialized；之后 prepared/playing/paused/completed/stopped 可更新 |
| NativeWindow | `OH_NativeWindow_CreateNativeWindowFromSurfaceId` | 12 | 本进程 Surface；成对 Destroy |
| Native 解码 | `OH_VideoDecoder_SetSurface` | 9 | 首次 Prepare 前；executing 态可切 |
| 缩放 | `OH_NativeWindow_NativeWindowSetScalingModeV2` | 12 | FIT/CROP |
| 旋转 | `OH_MD_KEY_ROTATION` / `OH_MD_KEY_VIDEO_TRANSFORM_TYPE` | 9/12 | 优先 transform type |
| 停帧 | `OH_MD_KEY_VIDEO_DECODER_BLANK_FRAME_ON_SHUTDOWN` | 20 | 停解码时输出黑帧，仅 surface 模式 |

### 6.4 根 Surface 宿主（mini/fullscreen）

```
AppShellRoot
└─ Stack
   ├─ SurfaceHost（根级 XComponent(SURFACE)，只创建一次）
   ├─ Navigation（页面占位/目标矩形）
   ├─ SubtitleOverlay（HitTestMode.None）
   ├─ GestureLayer（Transparent）
   ├─ Controls/OSD/Sheets（Block）
   └─ GlobalOverlay
```

- 根 `XComponent` 常驻；`onLoad` 后取 `surfaceId`；`AVPlayer.surfaceId` 首次在 initialized 设置，后续按合法状态更新。
- mini/full 只改布局与 `setXComponentSurfaceRect`；不重建 XComponent、不重启引擎、不重置进度。
- 目标矩形单位 px，用 `vp2px`；offset 相对 XComponent；动画期间可每 2–3 帧批量更新 rect，避免每帧重建 buffer；若真机出现黑帧，降级为“占位/封面交叉淡入 + 结束切换”。视频帧快照用 `image.createPixelMapFromSurface`（@11，非 DRM）；**不要用 `componentSnapshot` 抓 XComponent 视频**。
- SurfaceHost 放根 `Stack` 底层；页面占位透明；若必须置顶，`hitTestBehavior(HitTestMode.None)` 并把手势层独立 overlay。M1 采用“底层 + 透明占位”，避免 Surface 吃掉点击/滑动。
- 根 Surface 不随页面切换销毁；页面只清占位与监听。Surface 丢失按 §6.5。

### 6.5 SurfaceLoss/Flush/旋转恢复

```
onSurfaceDestroyed(surfaceId)
  → lease.markLost()；epoch++；停止推帧/隐藏 XComponent
  → 音频按策略继续（默认继续；若产品选择暂停则保存进度）
新 onSurfaceCreated(surfaceId)
  → lease.rebind()；epoch++
  → A: 更新 AVPlayer.surfaceId（合法状态）→ 等 startRenderFrame → 解除 blackout
  → B/C: OH_VideoDecoder_Flush → SetSurface(newWindow) → 从最近关键帧恢复 → 重锁 clock
  → 失败重试 3 次；仍失败 pause + 提示“画面恢复中”
```

- 顺序必须是“停推帧→换 Surface→Flush/清残帧→从关键帧恢复”，不得把旧帧写入新窗口。
- A 的 `surfaceId` 更新前先 `pause()`（若状态不允许）；更新后等首帧，期间隐藏 XComponent；不得重建 player，除非系统已 stop。
- B/C 的 `Flush` 会使所有旧 index 失效；Flush 前不得持有/使用旧 index；恢复后清空视频输出队列。
- 旋转/折叠/多窗口只更新 rect/lease，不重建页面；`onSurfaceChanged` 尺寸变化只改 rect；`onSurfaceDestroyed` 才进入 lost。
- 恢复期间允许显示最后一帧快照（`image.createPixelMapFromSurface`，@11，非 DRM；DRM/安全内容不抓帧）或黑色 scrim；减少动效时直接切；不新增持久全帧拷贝。

### 6.6 PiP（C-09/C-10）

**前置条件**：视频播放中；当前页 XComponent 可见且 lease 有效；`canIUse('SystemCapability.Window.SessionManager')`；`PiPWindow.isPiPEnabled()`；`getPiPSettingSwitch()`（@20）未关闭；投屏未活跃；audio-only 不显示入口；TV 不显示。

**状态机**：

| 状态 | 触发 | 动作 |
|---|---|---|
| `PIP_IDLE` | — | 入口可用性计算 |
| `PIP_CREATING` | `create(config)` | `templateType=VIDEO_PLAY`；`controlGroups` 二选一；`navigationId`/`handleId` 按需 |
| `PIP_ABOUT_TO_START` | `startPiP()` / `stateChange` | 隐藏 OSD（100ms）；准备 pin |
| `PIP_STARTED` | `stateChange(STARTED)` | `lease.pin('pip')`；保持同一 `surfaceId`；更新控制状态 |
| `PIP_STOPPING` | 用户关闭/回全屏/错误 | `stopPiP()`；幂等 |
| `PIP_STOPPED` | `stateChange(STOPPED)` | `unpin`；按 reason 恢复页面或暂停；Surface 丢失则重建 |
| `PIP_ERROR` | 错误码 1300011..1300015/1300034 | 回全屏；播放不中断；提示冲突/设置开关 |

**约束**：

- `startPiP()` 只能在前台可启动窗口调用；后台自动进入靠 `setAutoStartEnabled(true)`；系统设置开关关闭时仍不会启动。
- 不能在 PiP 活跃时重复 `create/startPiP`（1300015）；不能把 PiP 当自定义悬浮窗。
- `controlPanelActionEvent` @11 旧回调；@12 起优先 `controlEvent`；`updatePiPControlStatus`/`setPiPControlEnabled` @12 同步按钮。
- `navigationId` 只给 Navigation 路由；`handleId` @22 用于子页恢复，默认 -1 栈顶。
- PiP 与投屏互斥；PiP 期间不得 release lease；XComponent 销毁 → `stopPiP` + 重建页面。

### 6.7 投屏（C-04/C-05/C-06/C-12）

**只允许 Engine A**。状态机：

`CAST_IDLE → CAST_CONNECTING → CAST_READY → CAST_STARTING → CAST_PLAYING → CAST_STOPPING → LOCAL_RESUMING → LOCAL_PLAYING`，失败进入 `CAST_ERROR → LOCAL_RESUMING`。

**调用顺序**：

1. 本地 `prepared/playing`；AVSession active；`setAVMetadata`/`setAVQueueItems`（`mediaUri` 必填、`startPosition`）。
2. `setExtras({requireAbilityList:['url-cast']})`（API26 `ExtraKey`；API20 用字符串 key）。
3. `AVCastPicker`（`sessionType='video'`；@10）或 `AVCastPickerHelper.select()`（@14）；结果通过 `outputDeviceChange` 获取。
4. CONNECTED → `getAVCastController()`；能力预检 `getSupportedDecoders/getSupportedHdrCapabilities/getRecommendedResolutionLevel/getSupportedPlaySpeeds`（@19）。
5. 本地 `pause()`；释放 `SurfaceLease`；启动投屏 LAN HTTP 代理（bind 具体 LAN IP；本地/鉴权源必须）。
6. `castController.prepare(item)`（可仅元数据）→ `start(item)`（`mediaUri` 必填）。
7. 订阅 `playbackStateChange/mediaItemChange/validCommandChange/error/*`；AVSession 状态镜像远端；媒体键转发 controller。
8. 停止：`release()` → `session.stopCasting()` → 停代理 → 重新 acquire lease → `surfaceId` → `seek(lastRemotePosition)` → 恢复播放。

**回滚**：任何失败先 `stopCasting()`（幂等），停止代理，重获 lease，`seek(lastKnownPosition)`，恢复本地；最多一次自动重连；回滚期间拒绝新 cast/PiP；不重建 AVSession；进度误差 ≤2s。

**代理边界（ADR-004）**：投屏 LAN proxy 绑定当前 Wi-Fi/Ethernet 的具体 LAN IP（不是 0.0.0.0/::）；本地 AVPlayer 回环需求另开**仅 bind `127.0.0.1` 的独立 listener**，不复用投屏监听；128-bit token、每次 cast 轮换；路径 `/s/<token>/<assetId>/<sanitized-name>`（只含 token + opaque assetId + 清洗后的显示名，不含上游 URL/路径）；TTL ≤2h（硬上限 2h），空闲 90s；allowlist；路径规范化；GET/HEAD；单 Range、≤8MB/块、并发 ≤4、总连接 ≤16、空闲 30s；上游凭据剥离；结束/退出/网络切换即停；DRM 源禁止投屏；HLS 需重写清单内分片 URL，DASH/DRM 不作为 M2 承诺；外挂字幕不上屏需明示。

### 6.8 多窗口、折叠、旋转、外接显示

| 场景 | 处理 | 禁止 |
|---|---|---|
| 分屏/悬浮/窗口 resize | `window.on('windowSizeChange')` + `getWindowStatus()`；px→vp；150ms 去抖；只更新布局/surface rect | 重建页面/栈/播放器；每帧写状态 |
| 折叠展开/半折 | `display.on('foldStatusChange')` + `getCurrentFoldCreaseRegion()`；`FoldSplitContainer`；避免铰链区 | 跨折痕做共享元素；把折痕当可点区 |
| 旋转 | 播放页 `NavDestination.preferredOrientation`/`setPreferredOrientation`；只更新 rect | 重建 XComponent/解码器；方向锁与系统旋转混淆 |
| 多窗口音频 | 只有获得音频焦点的窗口出声；另一窗口暂停/静音 | 混音/双声 |
| HDMI/DP | `display.on('add'/'remove'/'change')`、`window.on('displayIdChange')`；音频由系统路由 | 自建系统悬浮窗（`SYSTEM_FLOAT_WINDOW` 不申请） |
| 后台/息屏 | 视频默认暂停/降载；PiP 活跃保持 PiP；音频按 C-08/C-11 | 后台继续视频解码耗电（除非 PiP/P-17 产品选择） |

**多窗口不变量**：窗口 `INACTIVE/PAUSED` 不等于退出；不释放 AVSession/AVPlayer/SurfaceLease；只有 `HIDDEN` + 后台策略决定暂停；Surface 丢失才走 K-13。

### 6.9 播放呈现状态机（唯一）

| 状态 | 本地画面 | 音频 | AVSession | SurfaceLease | 允许动作 |
|---|---|---|---|---|---|
| `LOCAL_FOREGROUND` | 有 | 本地 | active | 持有 `local` | 全功能；可进 PiP/投屏/后台 |
| `LOCAL_BACKGROUND_AUDIO` | 无 | 本地/后台 | active | 释放或保留空 lease | 媒体键/通知；禁止再建 Surface |
| `PIP` | PiP 窗口 | 本地 | active | pin `pip` | PiP 控制；可回全屏/投屏 |
| `CAST_CONNECTING` | 无（本地已暂停） | 无/远端 | active | 释放 | 取消、回滚 |
| `CASTING` | 无 | 远端 | active | 释放 | 远端控制；停止投屏 |
| `LOCAL_RESUMING` | 重建中 | 本地静音 | active | 重新 acquire | 恢复进度 |
| `ERROR` | 无/错误页 | 无 | active 或 deactivated | 释放 | 重试/退出 |

不变量：任一时刻只有一个 `PlaybackTarget` 产生音频；任一时刻只有一个 AVSession；`PIP` 与 `CASTING` 互斥；多窗口/折叠不改变呈现状态（只改变 lease rect/epoch）。

---

## 7. PlaybackClock、seek、切轨、后台与错误恢复

### 7.1 PlaybackClock 接口与公式

`PlaybackClock` 是应用内唯一的媒体时间读源。对外只暴露：

```
interface PlaybackClock {
  readonly state: ClockState;
  readonly epoch: number;
  readonly rate: number;
  nowMediaUs(): number;                 // 当前媒体时间（µs）
  relock(mediaUs: number, reason: RelockReason): void;
  setRate(rate: number): void;          // 倍速；内部重锚
  pause(): void;
  resume(): void;
  dispose(): void;
}
```

内部锚点：`(anchorMediaUs, anchorSteadyNs, rate)`；`nowMediaUs = anchorMediaUs + (steadyNowNs - anchorSteadyNs) * rate / 1000`。**禁止墙钟**；时间统一用 int64 的 ns/µs，换算集中在时钟模块，避免 double 累积误差。

**Engine A 采样**：播放中每 250ms 读一次 `getPlaybackPosition()`（@18，ms）；`getCurrentPresentationTimestamp()`（@23，µs）可用时优先；`timeUpdate`（@9）只驱动 UI；连续 3 次异常值丢弃；插值窗口上限 250ms。

**Engine B/C 采样**：`OH_AudioRenderer_GetAudioTimestampInfo`（@15）返回 `framePos` 与 `tsNs`（`CLOCK_MONOTONIC` ns）；`audioMediaUs = framePos * 1_000_000 / sampleRate`；减去输出延迟；`GetLatency`（@23）只在起始/路由变化查询。无音频/音频失败用 steady 锚点。

**视频目标上屏时刻**：`targetNs = tsNs + (ptsUs - audioMediaUs) * 1000 / rate`；`steady_clock` 与 `CLOCK_MONOTONIC` 是否同一时基必须真机 Spike，若不同则采样一次 offset 换算。

### 7.2 时钟状态机

| 状态 | 进入条件 | 主时钟 | 视频策略 | 退出 |
|---|---|---|---|---|
| `IDLE` | 未起播/停止 | 无 | 不渲染 | `start` |
| `PRIME` | 音频已 Start，等待时间戳稳定 | 采样中 | 前 200ms 可直出首帧，不做纠正 | 连续 2 次 position 递增 → `LOCKED_AUDIO`；200ms 超时 → `LOCKED_STEADY` |
| `LOCKED_AUDIO` | 音频有效 | AudioClock | 按 K-31 公式；>40ms 丢、>100ms 等 | 暂停/seek/缓冲/路由/倍速/音频失败 |
| `LOCKED_STEADY` | 无音轨/音频失败（用户静音仍以音频时钟为主） | steady 锚点 | 按锚点排程；倍速改变时重置锚点 | 音频恢复 → `PRIME` |
| `FREERUN_LIVE` | 直播 | wall/steady，目标延迟 1–3s | 立即上屏，队列 ≤2；落后 GOP 追关键帧 | 暂停 → `REBUFFER`；退出直播 |
| `REBUFFER` | `BUFFERING_START`/解码欠载 | 冻结上次媒体时间 | 保留最后帧，不推进时钟；不补帧 | END/数据恢复 → `PRIME` |
| `SEEKING` | seek 请求 | 冻结 | `generation++`；Flush；blackout；只渲染新 generation | `seekDone`/首帧 → `PRIME` |
| `ROUTE_CHANGE` | `deviceChange`/`audioInterrupt` | 冻结 | 暂停音频，等待新路由稳定 | 稳定 2 样本 → `PRIME` |
| `SPEED_CHANGE` | 倍速请求 | 冻结/重锚 | 先设音频 speed，再设视频 rate；不 seek | `speedDone`/`playbackRateDone` → `PRIME` |
| `PAUSED` | 用户暂停/焦点丢失 | 冻结 | 停渲染，保留帧 | 恢复 → `PRIME`（重置锚点） |

**重锁规则**：任何状态切换后必须重新采样音频时间戳，不得沿用旧 `tsNs` 外推；seek 后 position 可能重置，以“新位置 + 首帧 PTS”建立新锚点，保持媒体时间连续。

### 7.3 重锁原因与采样策略

| `RelockReason` | 触发 | 附加动作 |
|---|---|---|
| `SEEK` | 用户 seek/AB 循环 | 清字幕缓存；清音频队列；`generation++` |
| `SPEED_CHANGE` | `setRate` 成功 | 重设音频 speed/视频 rate；不 seek |
| `TRACK_SWITCH` | 音轨/字幕轨/视频轨切换 | 清音频/字幕队列；必要时重建解码器 |
| `ROUTE_CHANGE` | 耳机/蓝牙/HDMI/音频路由变化 | 暂停 100ms/等 2 个有效时间戳；重新校准延迟 |
| `AUDIO_INTERRUPT` | 来电/其他应用/焦点丢失 | 暂停/duck；用户暂停优先 |
| `UNDERRUN_END` | 恢复缓冲 | 重锚；不补帧 |
| `SURFACE_RECOVER` | Surface 重建 | 只重锚视频；音频时钟不重置 |
| `ENGINE_SWITCH` | 引擎回退 | 新引擎从 snapshot 恢复 |
| `BACKGROUND_RESUME` | 回前台/息屏恢复 | 重新查 Surface/音频路由；不重复 seek |
| `CLOCK_INVALID` | 连续 3 次时间戳无效 | 降 steady；记录诊断 |

每次重锁 `epoch++`；旧缓冲区/旧回调按 epoch 丢弃。

### 7.4 漂移与校正

| 条件（视频 PTS 与主时钟差） | 动作 |
|---|---|
| `abs(diff) ≤20ms` | 正常渲染 |
| `20 < diff ≤40ms` | 软校正：调整目标渲染时刻，不丢帧 |
| `diff >40ms` 且视频迟到 | 丢帧（先丢非关键帧） |
| `diff < -40ms`（视频过早） | 等待/延后；不重复上屏 |
| `abs(diff) >200ms` | 判定失锁：`Flush` + 视频重锚（不 seek 音频），记录事件；持续 >1s 回退 A 或提示 |
| 每分钟漂移斜率单调增大 | 时钟斜率/倍速不一致 → 重锚 + 诊断 |

单次校正 ≤40ms；连续校正间隔 ≥500ms；漂移 p95 ≤40ms、p99 ≤80ms；A/B/C 共用同一套阈值，具体帧调度归 03。

### 7.5 SeekController 状态机

状态：`Idle → Dragging → Committing → AwaitingDone → Idle`，另有 `Aborted`。

| 迁移 | 触发 | 动作 |
|---|---|---|
| Idle → Dragging | 用户开始拖动 | 记录 `wasPlaying`；节流 80–120ms；支持则 `seek(t, SEEK_CONTINUOUS)` |
| Dragging → Dragging | 拖动更新 | 仅发连续 seek；不排队；旧目标覆盖 |
| Dragging → Committing | 松手 | 若用过连续模式，`seek(-1, SEEK_CONTINUOUS)` 结束；`generation++`；记录目标 |
| Committing → AwaitingDone | 调用 `seek(target, SEEK_CLOSEST)` | 同刻只允许一个 in-flight；缓冲保持；blackout/loading |
| AwaitingDone → Idle | `seekDone` 匹配当前 generation | 解除 buffering；若 `wasPlaying` 再 `play()`；若用户已暂停保持暂停 |
| AwaitingDone → Aborted | 新 seek/切源/暂停/错误 | `generation++`；旧回调丢弃；不自动恢复 |
| 任意 → Idle | `close()` | 取消定时器/回调；清目标 |

**规则**：

1. 非连续模式同一时刻只允许一个 in-flight；新请求覆盖旧目标并 `generation++`。
2. `seekDone` 必须匹配 `(generation, targetMs)` 才解除 buffering；连续 seek 不触发 `seekDone`。
3. seek 期间保持用户暂停状态，不得自动恢复；`wasPlaying` 只记录 seek 前意图。
4. 直播/无 seekable range 禁用进度条；`SEEK_CONTINUOUS` 不支持（5410002）退回精确 seek 节流。
5. A-B 循环优先 `setPlaybackRange(start,end,mode)`（@18），到 B 点用 `timeUpdate`/位置轮询检查并 `seek(A)` 兜底；原生 API 不承诺循环语义。
6. Native seek：`generation++` → `OH_AudioRenderer_Flush` → `OH_VideoDecoder_Flush` → demux seek → 清队列 → 从关键帧喂入 → 新 generation 首帧解除 blackout → 重锁 clock。
7. 残帧处理：A 提交 seek 后显示 blackout（或隐藏 Surface）直到 `seekDone` + 1–2 VSync/80ms 超时；**不得用 `SetBufferHold` 清屏**（其语义是提前缓存一帧、延迟一帧上屏）。

### 7.6 TrackTransaction（切轨原子性）

```
snapshot = { selectedTracks, subtitleState, delayMs, audioVolume, rate }
order = [subtitle, audio, video]
for step in order:
   if target absent -> mark unsupported, skip
   apply(step)
   wait(trackChange | timeout 1s)
   if fail -> rollback all applied steps in reverse order
commit -> refresh track panel, subtitle controller, clock relock if audio
```

| 规则 | 说明 |
|---|---|
| 顺序 | 字幕→音频→视频；字幕失败不影响音频；音频失败回滚全部 |
| 视频码率 | `SwitchMode.SMOOTH/SEGMENT/CLOSEST` 只用于 HLS/DASH 视频轨；音频/字幕不得带 mode |
| 音频 | 切换后必须重锁时钟、清音频队列；必要时重建音频渲染器 |
| 字幕 | 切换不重建视频解码器；与 SubtitleService 生命周期绑定；失败保留旧轨 |
| 失败 | 目标轨无解码器→保持原轨并提示；401/5400102→回滚并记录；切轨后无声→自动回滚一次 |
| 记忆 | 成功后按文件指纹写 `track_pref`/`subtitle_pref`；失败不写 |

### 7.7 音频焦点与路由状态机

**焦点状态**：`PLAYING → PAUSED_BY_FOCUS → PLAYING`、`PLAYING → DUCKED → PLAYING`、`PLAYING → STOPPED_BY_FOCUS`。

| 事件 | 动作 |
|---|---|
| `InterruptType.BEGIN` + `FORCE` + `PAUSE/STOP` | 系统已暂停；只更新状态，不重复 `pause()` |
| `BEGIN` + `SHARE` + `PAUSE` | 应用决策：暂停；记录 `pausedByFocus=true` |
| `BEGIN` + `DUCK` | 降低增益（20–50ms ramp）；不暂停 |
| `END` + `RESUME` | 仅 `!userPaused && pausedByFocus` 才自动 `play()` |
| `MUTE/UNMUTE`（@20） | 应用静音状态；不改变用户音量意图 |
| 用户手动暂停 | `userPaused=true`；任何焦点恢复都不自动播放 |
| 永久失去焦点 | 暂停并保存进度；不循环抢焦点 |

Engine A 用 `audioInterruptMode`（默认 `SHARE_MODE`）+ `on('audioInterrupt')`；B/C 用 OHAudio 中断回调或 AudioSessionManager（@20）自建同一状态机。同一时刻只允许一条活动音频会话；AVPlayer 与 Native 不能同时持焦点。

**路由状态**：`OUTPUT_STABLE → OUTPUT_CHANGING → OUTPUT_STABLE`。

| 事件 | 动作 |
|---|---|
| 有线耳机拔出 | `pause()`；保留位置；不自动外放；提示“耳机已断开，已暂停” |
| 蓝牙断开 | 暂停；不自动切扬声器；蓝牙重连不自动播放 |
| HDMI/DP 插拔 | 先静音/暂停，等待系统路由稳定，再恢复 |
| 路由变化未收到事件 | 回前台轮询 `getOutputDevice()`/`getDevicesSync()` 校正 |
| 重复 pause | 200ms 去抖；系统已暂停则幂等短路 |

### 7.8 后台/前台与连续任务状态机

状态：`FG_IDLE → FG_PLAYING → BG_AUDIO → FG_RESUMING → FG_PLAYING`，另有 `BG_SUSPENDED`、`BG_VIDEO_PIP`。

| 迁移 | 触发 | 动作 |
|---|---|---|
| FG_PLAYING → BG_AUDIO | Home/锁屏/息屏；音频播放中 | 确保 AVSession active → `startBackgroundRunning(AUDIO_PLAYBACK)` → 保持真实音频；释放/暂停视频 Surface |
| BG_AUDIO → FG_RESUMING | 回前台 | 停连续任务？仅当不再需要；重建 Surface；重锁 clock；不重复 seek |
| BG_AUDIO → BG_SUSPENDED | 连续任务取消/系统回收/通知删除 | 保存进度；暂停；不假装播放 |
| FG_PLAYING → BG_VIDEO_PIP | 用户进入 PiP | PiP 活跃；视频继续；不额外申请连续任务（若系统允许） |
| BG_AUDIO → FG_IDLE | 用户停止/播完 | `stopBackgroundRunning`；AVSession deactivate（退出播放时） |
| 任意 → BG_SUSPENDED | 音频焦点丢失/无真实音频 | 暂停；保存；等待用户 |

**顺序**：先 AVSession（metadata/state/命令/activate）→ 再连续任务；反序会出现重复通知/任务不合规。API20 及以前一个 UIAbility 只能一个连续任务；API21+ `ContinuousTaskRequest` 可多个（最多 10）。**SDK 注释不完整，待真机/文档复核；仅作设计假设，不对外承诺。** 视频 session 后台默认 `DISABLE_BACKGROUND_PLAY`；API24+ 才可用 `setBackgroundPlayMode(ENABLE_BACKGROUND_PLAY)`；API20–23 视频后台按系统策略并真机验证，不承诺。

**约束**：连续任务只覆盖真实音频播放；任务开始后必须有音频；停止播放立即 stop；通知归属只留 AVSession 或任务之一；删除通知等同 pause；不循环申请；后台不保留视频解码（PiP 除外）。

### 7.9 ErrorRecovery 状态机

状态：`Normal → Degraded → Recovering → Failed → UserRetry`。

**错误模型**：

```
PlaybackError {
  code: number;                    // AVErrorCode/OH_AVErrCode/自定义
  category: 'RETRY'|'FALLBACK'|'USER_ACTION'|'FATAL';
  retryable: boolean;
  engine: 'A'|'B'|'C';
  stage: 'probe'|'open'|'prepare'|'play'|'seek'|'track'|'surface'|'cast'|'background';
  causeChain: string[];            // 脱敏
  probe?: ProbeResult;
  metrics?: PlaybackMetrics;
  userMessageKey: string;          // 资源 ID，不硬编码
}
```

| 分类 | 例子 | 动作 |
|---|---|---|
| `RETRY` | 超时、网络瞬态、5400104/5400105、5410005/5410006、5411002/5411003/5411004 | 指数退避 1/2/4s，最多 3 次；`5400105` 重建 player 一次 |
| `FALLBACK` | 5400106、801、无解码器、`5410002` | Router 允许时切 B/C；否则提示“不支持”；连续 seek 退回精确 seek |
| `USER_ACTION` | 201/401/403/404/证书/明文/DRM license 拒绝 | 引导设置/重新输入/换源；不自动重试 |
| `FATAL` | 内存/内部状态/5400102/5400108/DRM 解密失败 | 停止；诊断；不重试 |

**恢复流程**：

```
on error
  → classify()
  → RETRY: pause/清队列 → backoff → reset 或 rebuild → setSource → prepare
           → seek(lastPos) → 恢复轨道/倍速/音量 → 按原播放态恢复
  → FALLBACK: Router.fallback()（最多 1 次）→ snapshot → close old → open new
  → USER_ACTION/FATAL: 错误页 + 诊断；不循环
```

**不变量**：重试保留位置/倍速/音轨；错误只提示一次；同一错误 1s 内合并；诊断导出前脱敏；DRM/权限错误不自动重试；`Failed` 不自动循环。

### 7.10 时钟/seek/切轨/后台的验收与预算

> 数值唯一源：`92-performance.md` §3.3/§5/§6；本表只引用架构相关子集，不另立数值。

| 项 | 目标 | 证据 |
|---|---|---|
| 时钟读取 | <1µs；重锁 <1ms；采样 CPU <0.5% | E |
| A/V 漂移 | p95 ≤40ms、p99 ≤80ms；2h 无单调漂移 | D 未验收 |
| seek | 本地关键帧 ≤120ms、精确 ≤250ms；网络 LAN ≤400ms；WAN ≤800ms | D 未验收 |
| seek 成功率 | 1000 次 ≥99.5%；最终位置误差 ≤1 帧 | D（T-14） |
| 切轨 | 音轨 ≤300ms；字幕 ≤100ms；视频码率 ≤1.5s；成功率 ≥99% | E/D |
| 后台 | 30min 不断音；8h 电量可测；任务取消可恢复 | D 未验收 |
| 错误恢复 | 本地恢复到首帧 ≤1.5s；回退 ≤1.5s 本地/≤3s 网络 | E/D |

**测试矩阵**（详见 94）：状态机全迁移；快速 50 连点；100 次暂停/恢复；1000 次随机 seek；100 次切轨；来电/导航/闹钟/其他播放器；拔插耳机/蓝牙/HDMI；后台 30min/8h；Surface 重建 100 次；错误注入（201/401/403/404/5400101..5400108/5410002/5411001..5411012/DRM）。

---

## 8. 字幕管线

### 8.1 分层架构

```
SubtitleSource (外挂 fd/URI/URL | 内封轨 index | PGS/VobSub 旁路 | 搜索下载)
  → bytes + 格式嗅探 + 编码识别（S-04）
  → SubtitleParser（TaskPool）→ CueIndex（排序、不可变）
  → SubtitleCueTrack（cues + style/defaults + offset + language）
  → SubtitleClock ◄── PlaybackClock
  → SubtitleLayout（安全区、行数、双字幕、防重叠）
  → SubtitleRenderer：
       ├─ ArkUI Text/Span（M1：SRT/VTT/ASS basic/SMI/SUB）
       ├─ Canvas/native drawing（描边/位图）
       ├─ libass native（M2：完整 ASS）
       └─ PGS/VobSub 位图解码 → PixelMap
  → SubtitleOverlay（Stack over SurfaceHost；HitTestMode.None）
```

**M1 决策**：外挂文本字幕全部走 **ArkTS 自有字幕引擎**（解析 + 时间轴 + 渲染），不依赖 `addSubtitleFromFd`。系统 `subtitleUpdate` 只用于内封字幕轨的文本回退；`addSubtitleFromFd/Url` 只作为 SRT/VTT 本地兼容路径，不承担 P0。

### 8.2 Cue 模型与状态

```
SubtitleRun { text; style? }
SubtitleLine { runs[] }
SubtitleCue { id; startMs; endMs; lines[]; align?; position?; layer?; source; rawIndex }
SubtitleCueTrack { cues; styleDefaults; offsetMs; language; state }
```

| 上限 | 值 |
|---|---|
| 单文件大小 | 10MB（超过拒绝） |
| cue 数 | 20,000（超过截断并提示） |
| 单 cue 字符 | 2,000 |
| 单行字符 | 400 |
| 解析线程 | TaskPool；UI 线程只做 cue 变化时的节点更新 |
| cue 缓存 | LRU 3 个文件；内存 ≤24MB |

**状态**：`SubtitleState = Off | Loading | Ready | Error`；`SubtitleCueTrackState = Primary | Secondary | Off`。切换字幕 = 先 Ready 新轨再释放旧轨；失败保留旧轨。

**样式模型（S-08）**：`fontFamily`、`fontScalePct`（2.5–8%，默认 4.8%）、`color`/`opacity`、`bold`/`italic`/`underline`、`outlineWidth`（0–6px）/`outlineColor`、`shadowRadius`/`color`/`offset`、`background`（color/opacity/padding/radius）、`align`、`positionPct`、`maxLines`（1–4）、`lineSpacing`/`letterSpacing`。优先级：文件级 > 全局默认 > 系统主题；ASS 内联 > ASS 样式表 > 用户“强制样式”（仅显式开启）。默认白字/黑边/轻阴影；提供高对比/极简/影院预设；字幕颜色不跟随深/浅主题自动反转。

### 8.3 时钟、调度与延迟

- 主时钟：`PlaybackClock.nowMediaUs()`；优先 `getCurrentPresentationTimestamp()`（@23），回退 `getPlaybackPosition()`（@18），再回退 `currentTime`（@9）。
- 调度：计算“下一个 cue 边界 - now”，`setTimeout` clamp 8–250ms；**禁止 16ms 轮询**；`timeUpdate` 只做低频校正。
- seek：`seekDone` 后重算活动 cue；旧 generation 定时器丢弃；seek 中隐藏字幕或保持旧字幕（建议隐藏，避免错位）。
- 暂停：冻结当前 cue；恢复时重锚。
- 延迟：`effectiveStart = cue.startMs + offsetMs`；范围 ±60s，步进 10/50/100ms；按文件记忆；与音频延迟分开显示。系统内封轨只承诺 `offset >= 0`（负延迟无法提前获得未来文本），M2 SubtitleDemuxer 抽取后支持双向。
- 漂移：|字幕时间 - 播放时间| >80ms 重锚；连续 3 次异常记诊断。
- 直播：不承诺字幕同步（外部时间轴可用 `getCurrentPresentationTimestamp` 时尽力）。

### 8.4 渲染层与 z-order

| 层 | 内容 | 实现 | 性能目标 |
|---|---|---|---|
| L0 视频 | SurfaceHost | Engine A/B/C | — |
| L1 字幕底 | 可选全宽渐变/暗底 | 纯色/`LinearGradient` | 播放态默认关闭；无 blur |
| L2 主字幕 | 文本/描边/背景 | `Text`+`Span`；描边用 Canvas/native drawing | SRT/VTT <2ms；ASS basic <4ms |
| L3 副字幕 | 第二语言 | 同 L2，字号更小 | 双 basic <6ms |
| L4 位图字幕 | PGS/VobSub | `Image(PixelMap)`/Canvas | blit <2ms；解码另算 |
| L5 交互 | 字幕菜单热区 | 默认无；`HitTestMode.None` | 不拦截手势 |

- overlay 节点常驻，复用主/副字幕节点，不每个 cue 重建 `Text`。
- 字幕层默认 `HitTestMode.None`；控制栏出现时字幕上移（S-09），避免遮挡；字幕不抢读屏焦点。
- 字幕颜色不跟随深/浅主题自动反转；HDR 下字幕为 SDR UI 层，亮度匹配未验收。
- 字幕区域禁止材质/模糊/光效；字幕底只用 scrim/渐变。

### 8.5 内封字幕（S-06）

| 路径 | 能力 | 限制 |
|---|---|---|
| AVPlayer `getTrackDescription()` | `track_type==2` 字幕轨；`selectTrack()` 选择 | 官方字幕矩阵只承诺 DASH WebVTT；MKV/MP4 内封 ASS/SRT 是否返回待验证 |
| `on('subtitleUpdate')` | 文本事件（`SubtitleInfo.text/startTime/duration`） | 只支持一个订阅；无样式/位置/位图 |
| `addSubtitleFromFd/Url` | 外挂 SRT/VTT | 必须在 `fdSrc` 后、`prepare/play` 前；播放中换字幕需 reset |
| SubtitleDemuxer（M1 Spike/M2） | `OH_AVDemuxer` 枚举/抽取字幕样本 | 容器/负载支持待验证；FFmpeg 旁路用于 PGS/VobSub/ASS |

- 内封轨优先用 AVPlayer 轨道 API；若返回不足，再用 SubtitleDemuxer 补齐枚举/抽取（M1 Spike，M2 正式化）。DASH 存在内置字幕时，系统不支持再添加外挂字幕（官方限制）；此时以内置轨或 M2 自有解析为准。
- 内封字幕默认不自动选中（不假设系统默认字幕轨播放）；同一时刻 AVPlayer 只能选一条内封字幕轨，双字幕第二轨必须外挂或 M2 SubtitleDemuxer 抽取。
- 字幕轨切换与 `TrackTransaction` 绑定；字幕失败不影响音频/视频。
- 双字幕：主轨来自内封/外挂，副轨来自外挂；两轨独立 offset/样式/开关。

### 8.6 外挂文本格式

| 格式 | M1 | 能力 | 降级 |
|---|---|---|---|
| SRT | 是 | `\r\n`、BOM、2 位毫秒、>99h、重叠 cue、`{\an8}`、`<i>/<b>/<font color>` | 不支持标签转纯文本 |
| VTT | 是 | header、`NOTE`、`STYLE`、cue identifier、`align/line/position/size` | `REGION`/`vertical` 降级默认布局 |
| ASS/SSA 基础 | 是 | 对话/基础样式/位置/颜色 | 复杂特效走 M2 libass；未知标签忽略 |
| SMI/SUB | 是（best-effort） | 编码/时间轴兼容 | 失败提示；不承诺全部变体 |
| TTML | M2 | XML/样式/区域/时间格式 | 动画/外部字体不支持；XXE 拒绝 |
| PGS/VobSub | M2 | 位图 | 解码失败跳过 display set |
| 弹幕/AI 翻译 | M3 | 独立源/翻译轨 | 默认关闭、显式同意 |

**编码识别**：扩展名→BOM→声明→UTF-8 合法性→UTF-16 NUL 模式→传统编码评分（GB18030/GBK/Big5/Shift_JIS/EUC-JP/EUC-KR）；`util.TextDecoder` 支持这些编码；误判时保留原始字节/可重读源，让用户手选；不“修复”已解码字符串。

### 8.7 PGS/VobSub 管线（M2）

```
旁路 SubtitleDemuxer：
  外部 .sup → FFmpeg sup demuxer + pgssub decoder
  VobSub .idx/.sub → vobsub demuxer + dvdsub decoder
  MKV/TS 内嵌 → FFmpeg demux + 对应 decoder
  → palette + RLE bitmap + x/y/w/h + duration + forced
  → RGBA_8888 PixelMap
  → Image(PixelMap)/Canvas.drawImage（只绘制字幕矩形）
```

- 缓存：LRU 16 个 display set / 32MB；预解码下一 2s；seek 清空。
- forced：默认只显示 forced；用户可切全部。
- PGS 动画按 display set 刷新（24/30fps），迟到帧丢弃；VobSub 缩放/裁剪按显示区域。
- 解码在 worker/native 线程；PixelMap 复用/双缓冲；不建全屏 4K RGBA。
- 失败：跳过该 display set，连续 3 次隐藏轨道并提示；不崩溃。
- 性能目标：1080p display set 解码 ≤5ms、blit ≤2ms；D 未验收。

### 8.8 libass 完整 ASS（M2）

- Native `SubtitleRender`（NAPI）：libass 0.17.x + FreeType + HarfBuzz + FriBidi；**默认关闭 fontconfig**，用 `ass_set_fonts(..., ASS_FONTPROVIDER_NONE, ...)` + `ass_add_font` 加载沙箱/内置字体；系统字体路径只作 Spike。
- 流程：`ass_library_init/ass_renderer_init` → `ass_set_frame_size(videoW,videoH)` → `ass_set_margins/use_margins/font_scale/line_spacing/cache_limits` → `ass_read_memory/ass_read_file` → 每帧/每 16–33ms `ass_render_frame(nowMs,&detectChange)` → `ASS_Image` 链表（alpha coverage，不是预乘 RGBA）→ 只合成 dirty rect 到双缓冲 PixelMap → UI 提交。
- 时钟：`PlaybackClock` ms；seek 后 `ass_flush_events`/重设时间；暂停冻结；倍速按实际时间。
- 字体：构建期子集化 Noto Sans CJK（GB2312/GBK + Big5 + JIS + KS + Latin），OFL；运行时缺字检测 → fallback；包体目标 ≤8MB/字体、总 ≤20MB。
- 降级：libass 加载失败 → ASS basic；字体缺失 → fallback + 提示；渲染超时/内存 → 降分辨率/关特效/回 basic；malformed ASS → 空输出 → basic。
- 性能：1080p complex ≤8ms/帧（真机目标）；init ≤300ms；内存 ≤48MB；D 未验收。
- 安全：字体/ASS 是不可信输入；FreeType 解析失败即丢弃；嵌入字体只从沙箱/内存加载；不执行脚本/不加载外部 URL。

### 8.9 字幕安全、存储与限制

**安全**：

- 字幕是不可信输入：SMI 可能含 HTML/CSS，TTML 是 XML，ASS 可含嵌入字体/绘图指令；全部按数据解析，不执行脚本、不加载外部 URL、不写系统目录。
- XML：`supportDoctype:false`；预扫描拒绝 `<!DOCTYPE`/`<!ENTITY`；深度 ≤64、节点 ≤100k、文件 ≤10MB。
- 路径：外挂字幕保存到 `files/subtitles/`；文件名 sanitize；禁止 `..`/绝对路径；不覆盖用户文件。
- 网络：仅 HTTPS；证书校验；响应 ≤10MB；API key 入 Asset Store；不写日志。

**存储**：

| 数据 | 位置 | key |
|---|---|---|
| 全局默认 | preferences `subtitle.global` | 语言/字号/位置/样式预设/自动匹配/搜索源 |
| 逐文件 | RDB `subtitle_pref` | `source_key`（视频指纹）+ `primary_ref`/`secondary_ref`/`offset_ms`/`secondary_offset_ms`/`encoding`/`style_json`/`position_json` |
| 指纹 | `sha256(canonical_uri + size + mtime)` 或首尾 1MB+size | 网络源用 URL + ETag/Last-Modified |
| 字幕文件 | 沙箱 `files/subtitles/` | 下载/导入副本 |

**明确不承诺**：全字幕格式/全 ASS 特效/全 PGS 变体；PiP/投屏/系统截图/录屏包含字幕（M1）；DRM 内容字幕导出；MKV/MP4 内封 ASS 一定可见；DASH 内置字幕与外挂共存；AI 翻译准确率。

### 8.10 字幕 API 与验收

| 能力 | API | @since | 备注 |
|---|---|---|---|
| 字节解码 | `util.TextDecoder` | 7/12 | 支持 gbk/big5/shift_jis 等 |
| 解析线程 | `taskpool.execute` | 9 | 10k cue <80ms（模拟器） |
| 文本渲染 | `Text`/`Span`（`textShadow` @8、`textBackgroundStyle` @11） | 8/11 | 描边需 Canvas/native |
| 图形文本 | `graphics.text`/`drawing` | 12 | `fontFamilies`/`Typeface` |
| 字体注册 | `UIContext.Font.registerFont` | 10 | `$rawfile`/沙箱 `file://` |
| 位图 | `image.createPixelMapSync` | 12 | RGBA_8888 |
| 外挂系统路径 | `addSubtitleFromFd/Url` | 12 | 仅 SRT/VTT；播放前 |
| 内封轨 | `getTrackDescription/selectTrack` | 9/12 | `track_type==2` |
| 当前轨 | `getCurrentTrack` | 26 | API20 不可用 |
| 偏好 | `relationalStore`/`preferences` | 9 | — |
| XML | `xml.XmlPullParser` | 8 | `supportDoctype:false` |

**验收**：E 覆盖 SRT/VTT/ASS basic/SMI/SUB、编码、双字幕、防重叠、延迟、记忆、错误路径；D 覆盖真机字体/复杂 ASS/PGS/性能；C 覆盖内封轨、libass 构建、DASH 内置字幕。

---

## 9. 来源适配（Picker/沙箱、HTTP/HLS/DASH、WebDAV、SMB、DLNA、投屏代理）

### 9.1 `MediaSpec` 与 `SourceAdapter` 契约

```
type MediaSpec =
  | { kind:'fd'; fd:number; offset:number; length:number; closeOnce:boolean }
  | { kind:'url'; url:string; headers?:Record<string,string>; auth?:AuthRef }
  | { kind:'data'; fileSize:number; readAt(offset,length):Promise<Uint8Array> }
  | { kind:'streams'; streams:MediaStream[] }
  | { kind:'interactive'; adapterId:string; entryId:string };

interface SourceAdapter {
  readonly scheme: string;
  probe(spec: MediaSpec, ctx: ProbeContext): Promise<ProbeResult>;
  open(spec: MediaSpec, ctx: OpenContext): Promise<EngineInput>;   // fd/url/loader/avio
  browse?(path: string): Promise<SourceEntry[]>;                    // WebDAV/SMB/DLNA
  capabilities(): SourceCapabilities;                               // auth/range/live/drm
  close(handle: SourceHandle): Promise<void>;                       // 幂等
}
```

`MediaSpec` 必须携带 `generation` 与取消语义；关闭顺序：停止生产者 → 关 fd/连接 → 清回调。所有 spec 不允许把密码/token 放 URL；凭据通过 `AuthRef` 指向 Asset Store。

### 9.2 本地 Picker、沙箱与 URI 持久化

| 入口 | API | 约束 | 策略 |
|---|---|---|---|
| 文件导入 | `DocumentViewPicker.select` @9 | 视频/音频/字幕/多选 | 选择后复制到沙箱作为持久库；URI 跨重启不保证 |
| 照片/视频 | `PhotoViewPicker` @10/12、`PhotoPickerComponent` | 不申请 `READ_IMAGEVIDEO` | 选择后复制沙箱；Picker 行为真机待验证 |
| 音频 | `AudioViewPicker` | 不申请 `READ_AUDIO` | 复制沙箱 |
| 外部文件夹 | `fileShare.persistPermission` @11 + `FILE_ACCESS_PERSIST` | 仅用户显式“添加文件夹” | `checkPersistentPermission` 校验；失效标记需重新授权 |
| Open With | `Want.uri` + `FLAG_AUTH_READ_URI_PERMISSION` | 外部 URI 不可信 | 校验/确认；一次读取；不拼接路径 |

- 沙箱目录：`files/media/`（导入副本）、`files/subtitles/`、`files/thumbnails/`、`files/backups/`、`files/diagnostics/`；配额与清理在 L-15/L-19。
- Photo/Audio Picker URI 若 `fs.open` 失败（13900012/201），不得假装导入；回退 `DocumentViewPicker`（视频/音频后缀）并提示。
- 本地播放统一 `fs.open` 取 fd → `AVPlayer.fdSrc`（B/C 用独立 fd）；**禁止把 `file://` 路径直接交给 AVPlayer**（官方本地只承诺 file descriptor），也禁止与元数据/缩略图/其他播放器共享同一个 fd。引用模式（用户授权目录、不复制）也优先 `fs.open(uri)` 取 fd；Document URI 直接交给 AVPlayer 的支持性待真机验证，不作为 M1 承诺。
- 身份：媒体库稳定键用 `file_id`（07：`sha256(相对路径 + size + mtime)`；复制导入用头尾 1MB + size 做重复检测）；字幕/轨道记忆用 `source_key`（`sha256(canonical_uri + size + mtime)` 或网络 URL + ETag）。文件移动/改名后按媒体库 ID 跟随；指纹变化时降级匹配。
- 隐私目录（L-14）：仓库层统一过滤；不扫描/不缩略图/不搜索/不写日志。

### 9.3 HTTP/HTTPS（N-01）

- Engine A：`createMediaSourceWithUrl(url, headers)` → `setMediaSource` → `prepare`。
- 探测：`HEAD`（5s/8s）→ 失败 `GET Range: bytes=0-0`；读 `Content-Type/Content-Length/Accept-Ranges/Content-Range`；不下载完整文件。
- **AVPlayer 不暴露 CA/DNS/代理/连接超时/重试配置**；需要自签名 CA、Digest/NTLM、私有 DNS、精细超时的源走 `MediaSourceLoader`（@18）/本地回环代理（仅 bind `127.0.0.1`）/Engine C。
- 明文 HTTP：远程默认拒绝；LAN 例外经 `app.json5` + 应用 `assertCleartextAllowed` 二次校验；API20 无 5411012，需应用层拦截。
- 重定向：只允许 http/https；HTTPS→HTTP 默认拒绝；跨 host 需确认；记录最终 URL。
- 重试：AVPlayer 流媒体内置重试（官方口径 30s 内最多 10 次）；应用层不得叠加高频重试，只在 `on('error')` 上报后按 §7.9 指数退避（最多 3 次）。
- 失败：5411001 域名/5411002 超时/5411003 网络/5411004 不可用/5411005 权限/5411006 拒绝/5411007 404/5411009-10 证书/5411012 明文。

### 9.4 HLS（N-02）

- Engine A：`createMediaSourceWithUrl(m3u8, headers)`；VOD/直播；`availableBitrates` + `setBitrate` 手动码率（视频轨显式切换 `selectTrack` 仅 API24+）。
- **headers 不保证透传到子播放列表/key/分片**；token 鉴权 HLS 必须抓包验证；失败用 URL 签名/MediaSourceLoader 逐请求加头/服务端 token 继承。
- DRM：`mediaKeySystemInfoUpdate` → drm Kit → `setDecryptionConfig`；只 A。
- 直播：`preferredBufferDurationForPlaying` 2–4s；`thresholdForAutoQuickPlay` 比水位大 2s；不依赖 `durationUpdate`；延迟无直接 API，只能实测。
- 失败：分片 401/403 → token 失效；m3u8 解析失败 → 5400106/5411003；DRM 不支持 → 明确提示；API20 不支持 HLS 视频轨显式切换 → 回退 ABR。

### 9.5 DASH（N-03）

- **仅 VOD**；播放前解析 MPD，`type="dynamic"`/动态 `availabilityStartTime` → 明确拒绝“当前版本不支持 DASH 直播”，建议 HLS/HTTP-FLV。
- 自适应由 AVPlayer；手动码率用 `availableBitrates/setBitrate/bitrateDone`；API26 `TrackSelectionFilter` 限制码率/分辨率/帧率。
- 多 Period/CMAF/低延迟/字幕/DRM 边界未验证；失败提示“该 DASH 结构未验证”，不宣称完整支持。
- 起播用 `preferredWidth/Height` 选低码率，避免 4K 起播；DRM 只 A。

### 9.6 HTTP-FLV（N-04）

- M2/P1；`createMediaSourceWithUrl` 单码率；多码率 `createMediaSourceWithStreamData` @19。
- 直播、不可 seek；不显示总时长；缓冲 1–3s；不把 `setBitrate` 假定为支持多码率。
- 失败：连接失败/断流 → 退避重连/换 HLS；非直播 FLV 文件 → Engine B/提示。

### 9.7 WebDAV（N-08）

| 路径 | 实现 | 阶段 |
|---|---|---|
| 浏览 | native libcurl `PROPFIND`（Depth 0/1；207 Multi-Status；XML 解析） | M2 基线 |
| 浏览（API23+ lite） | `@ohos.net.http` `customMethod:'PROPFIND'`（@23） | API23+ 可选 |
| 播放（Basic/Bearer） | `createMediaSourceWithUrl(url, headers)` → A | M2 |
| 播放（Digest/NTLM/自签名 CA） | `MediaSourceLoader` + `serverAuthentication`/`caData`，或本地回环代理（仅 `127.0.0.1`） | M2 |
| 播放（API20） | **不能**用 `customMethod`（@23）；浏览必须 libcurl | API20 |

- XML：`supportDoctype:false`；按 localName 匹配（前缀 `D:/d:/lp1:` 都可能）；响应 ≤10MB；深度/条目上限；禁外部实体。
- `207` 不是错误；逐 response 解析；`href` 相对 base 解析后校验不得越出配置根；不信任 `..`/绝对路径。
- 凭据：Asset Store；Basic 仅 HTTPS 或显式警告；Digest/NTLM 禁 NTLMv1；自签名仅按主机指纹/用户 CA。
- 失败：401 重认证；403 权限；404 路径；405 非标准 WebDAV；Range 不支持 → 关闭精确 seek。

### 9.8 SMB（N-09）

| 路径 | 实现 | 阶段 |
|---|---|---|
| 浏览 | NAPI libsmb2 `connect/list/stat` | M2 |
| 播放（C） | libsmb2 `smb2_pread` → FFmpeg 自定义 AVIO → OHCodec | M2 |
| 播放（A 本机） | 本地回环 HTTP listener（仅 bind `127.0.0.1`，输出 Range） | M2 |
| 播放（投屏） | LAN HTTP 代理（bind 具体 LAN IP，libsmb2 读，输出 Range） | M2 |
| 凭据 | Asset Store；`smb2_set_user/password/domain`；密码不进 URL | M2 |

- 只 SMB2/3；signing required；seal 可选；禁 SMB1/guest/NTLMv1；Kerberos 需 libkrb5，M2 不做（C/待验证）。
- SMB 入口保持禁用。普通网络页显示不可用，独立传输目标已通过主机核对。正式接入、CVE-2025-57632 覆盖及真实服务端验收仍受 G-E2 约束。[N-09 独立目标](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/N09-SMB-transport-20261122.md) · [G-E2 门禁](GATES.md)
- 路径：share 内相对路径规范化，拒绝 `..` 越过 share 根、NUL、反斜杠混用；不跟随 reparse point/符号链接（默认拒绝，待验证）。
- 错误映射 NTSTATUS：`LOGON_FAILURE`→认证、`ACCESS_DENIED`→权限、`BAD_NETWORK_NAME`→共享不存在、`OBJECT_NAME_NOT_FOUND`→文件不存在、`NETWORK_NAME_DELETED`→连接断开。
- 失败：仅 SMB1 → 拒绝；签名不匹配 → 拒绝，不降级；seal 不支持 → 按用户设置回退“仅签名/未加密”，UI 明示；认证失败 3 次后停止；网络断开保留浏览缓存，播放回错误态。

### 9.9 DLNA/UPnP 浏览（N-10）

- 只做 **控制点（DMC）**：`MulticastSocket` 加入 `239.255.255.250:1900`；M-SEARCH（`MX:1-3`，`ST: MediaServer:1`/`MediaRenderer:1`/`ssdp:all`）；每 2s 最多 1 次、3s 窗口、jitter；只接受单播响应；USN 去重；≤100 设备。
- 描述：只接受 `LOCATION` 为 http/https（https 仅证书可校验）、私网/链路本地、无 userinfo/fragment、同网段；HTTP GET 2s/1MB/0 重定向；解析 `<serviceList>` 找 `ContentDirectory`；`controlURL` 同 origin。
- 浏览：SOAP `Browse(ObjectID,BrowseDirectChildren,StartingIndex,RequestedCount=200)`；解析 DIDL-Lite；`res` URL 相对解析并做 SSRF 校验。
- 播放：`res` URL 交 A；DLNA headers（`getcontentFeatures.dlna.org`/`transferMode.dlna.org`）通过 `createMediaSourceWithUrl` headers；`TimeSeekRange` 不被 A 支持 → seek 降级/提示。
- 安全：XML 禁 DTD/实体；LOCATION 私网；SSDP 限速；不响应 M-SEARCH；设备名纯文本；首次播放确认；不自动播放。
- 失败：无设备 → 手动 URL；LOCATION 非私网 → 丢弃；SOAP 701 → 刷新容器；组播被 AP 隔离 → 提示。

### 9.10 投屏代理（C-05/C-12/X-08）

**触发条件**：投屏源为本地文件、Picker URI、沙箱、SMB/RTSP、带鉴权的 HTTP/WebDAV，或 AVPlayer 无法直连的 TLS/认证源。

**代理状态机**：`Idle → Starting → Serving → Draining → Stopped`。

| 阶段 | 动作 |
|---|---|
| Starting | 取默认网络 `getDefaultNet`/`getConnectionProperties`；选择 Wi-Fi/Ethernet 的具体 LAN IP；校验 bearer 不含 CELLULAR；绑定具体 IP + 临时端口（禁止 0.0.0.0/::）。本地 AVPlayer 回环需求另开仅 bind `127.0.0.1` 的独立 listener，不复用本投屏 listener |
| Serving | 只服务已登记 `SourceEntry`；`/s/<token>/<assetId>/<sanitized-name>`；GET/HEAD；Range；流式转发；并发/速率限制 |
| Draining | cast 结束/网络丢失/用户停止：停止新连接、等待 in-flight、关闭 listener/socket |
| Stopped | 清 token/allowlist/fd；端口不可达；记录脱敏日志 |

**安全不变量**（与 93 INV-01..INV-11 对齐）：128-bit token、常量时间比较、每 cast 轮换、TTL ≤2h（硬上限 2h）、空闲 90s；请求中不出现上游 URL/路径；只路由已登记 assetId；DNS 解析一次并 pin；重定向同 origin ≤2 跳、禁止 HTTPS→HTTP/userinfo；文件源用预打开 fd，不把 URL 当路径；单 Range/64 位/clamp/206/416；只 GET/HEAD、无请求体；结束/退出/崩溃恢复即停；上游 Authorization/Cookie 不转发；日志 `%{private}`。

**不支持**：通用正向代理、任意 URL、公网监听、无 token、DRM 解密/转发、转码、字幕烧录。HLS 需重写清单内分片 URL 走同一 token；DASH/DRM 不作为 M2 承诺。

### 9.11 认证矩阵

| 认证 | 传输 | 实现位置 | AVPlayer 直连 | 备注 |
|---|---|---|---|---|
| Basic | HTTP/WebDAV | `Authorization` header | 是（静态 header） | 仅 HTTPS 或显式警告 |
| Digest | HTTP/WebDAV | `serverAuthentication` @18 / libcurl / loader | 否 | 挑战应答 |
| NTLM（HTTP） | HTTP | `serverAuthentication` @18 / libcurl | 否 | Windows IIS；禁 NTLMv1 |
| Bearer | HTTP/WebDAV/云盘 | `Authorization: Bearer` | 是 | token 入 Asset |
| SMB NTLMv2 | SMB2/3 | libsmb2 | 经 C/loader/代理 | signing required |
| SMB Kerberos | SMB2/3 | libkrb5（未构建） | 否 | C/待验证 |
| SFTP | SSH | libcurl+libssh2 | 经 C/代理 | 主机密钥必须校验 |
| RTSP Basic/Digest | RTSP | FFmpeg | 经 C | 凭据 Asset |
| DLNA | HTTP | 无 | 是 | 无认证；仅 LAN |
| FTP/FTPS | FTP | libcurl | 经 C/代理 | FTPS 默认 |

### 9.12 Source 适配状态机与阶段矩阵

`Idle → Resolving → Probing → Authorizing → Ready → Playing → Reconnecting → Error → Closed`。

- `Resolving`：URL 规范化、scheme 校验、DNS/网络状态；失败分类。
- `Probing`：§2.3；超时按 unknown 走默认 A。
- `Authorizing`：Asset 取凭据 → loader/代理创建；失败 401/403 分类。
- `Ready → Playing`：交给 Router；播放器状态由 PlayerSession 管理。
- `Reconnecting`：只对瞬态网络错误；VOD 保留位置，直播回边缘；退避 0.5/1/2/4/8s 最多 5 次；认证/404/DRM/格式不重试。
- `Closed`：停生产者→关 fd/连接→清回调；幂等。

| 来源 | M1 | M2 | M3 | 引擎 | 认证 | 代理 |
|---|---|---|---|---|---|---|
| 本地 Picker/沙箱 | 是 | — | — | A | 无 | 投屏时 |
| HTTP/HTTPS | 是 | — | — | A | Basic/Bearer；Digest→loader | 视源 |
| HLS | 是 | — | — | A | header/token | 视源 |
| DASH VOD | 是（C） | — | — | A | header/token/DRM | 视源 |
| HTTP-FLV | — | 是 | — | A | header | 视源 |
| WebDAV | — | 是 | — | A（播放） | Basic/Digest/NTLM | 视源 |
| SMB | — | 是 | — | C/A代理 | NTLMv2 | 投屏必须 |
| DLNA 浏览 | — | 是 | — | A（播放） | 无 | 视源 |
| FTP/SFTP/NFS | — | — | C（M3；N-11 FTP/SFTP、N-12 NFS P2/M3） | C | 密码/密钥 | 投屏时 |
| RTSP | — | — | 是（M3；ADR-006；不进入 M2 发布） | C | Basic/Digest | 投屏时 |
| RTMP | — | — | P2 | C | token | 否 |
| 云盘/媒体服务器/IPTV | — | — | C | A | OAuth/token | 视源 |

---

## 10. 数据层

### 10.1 存储分层

| 层 | 技术 | 内容 | 约束 |
|---|---|---|---|
| 关系库 | `@ohos.data.relationalStore` | 媒体库、进度、播放列表、来源元数据、字幕偏好、锁策略 | `securityLevel S2`；WAL/busy timeout；UI 不直接 SQL |
| 偏好 | `@ohos.data.preferences` | 标量设置（外观/播放/字幕/隐私/调试 flag） | 只小对象；变更 200ms 去抖 + 后台强制 flush |
| 凭据 | `@ohos.security.asset` | SMB/WebDAV/FTP/SFTP 密码/token、PIN verifier | `DEVICE_UNLOCKED`、`SYNC_NEVER`、默认 `IS_PERSISTENT=false` |
| 文件 | 应用沙箱 | 导入媒体副本、字幕、缩略图、备份、诊断 | 可清理；不进 RDB 大 BLOB |
| 内存 | `AppStorageV2`/`PersistenceV2` | UI 状态、上次 Tab/布局/主题 | `PersistenceV2` 只存小对象；不放凭据/大库 |

### 10.2 RDB schema（hyplayer.db，S2）

| 表 | 关键列 | 索引 | 说明 |
|---|---|---|---|
| `media_item` | `id PK`、`file_id UNIQUE`、`title`、`title_norm`、`file_name`、`media_type`、`duration_ms`、`width`、`height`、`size`、`mtime`、`sandbox_path`、`source_uri`、`root_id`、`hdr_type`、`video_codec`、`audio_codec`、`metadata_state`、`thumb_state`、`missing`、`excluded`、`date_added`、`last_played` | `file_id`、`(media_type,date_added)`、`title_norm`、`root_id` | 媒体库事实源；不存文件内容 |
| `playback_progress` | `media_id PK`、`position_ms`、`duration_ms`、`completed`、`updated_at`、`play_count` | `(completed,updated_at)` | 续播/最近；07 的 `history` 与本文同一事实 |
| `scan_root` | `id PK`、`uri`、`display_name`、`auth_state`、`enabled`、`last_scan_at`、`checkpoint`、`processed`、`total_est` | `auth_state` | 引用模式根（FILE_ACCESS_PERSIST） |
| `scan_entry` | `root_id`、`uri`、`ino`、`size`、`mtime`、`file_id`，PK(`root_id`,`uri`) | `file_id` | 增量扫描指纹 |
| `exclusion` | `id PK`、`type`、`value`、`enabled` | `(type,enabled)` | 隐私目录/排除规则 |
| `playlist` | `id PK`、`name`、`created_at`、`updated_at`、`cover_file_id` | — | 播放列表 |
| `playlist_item` | `id PK`、`playlist_id`、`media_id`、`order_index`、`added_at` | `(playlist_id,order_index)` | 队列/排序；`order_index` 步长 1024 |
| `source` | `id PK`、`type`、`host`、`path`、`display_name`、`credential_ref` | `type` | 网络源元数据；不含密码 |
| `subtitle_pref` | `source_key PK`、`primary_ref`、`secondary_ref`、`offset_ms`、`secondary_offset_ms`、`encoding`、`style_json`、`position_json`、`updated_at` | `source_key` | 字幕记忆 |
| `track_pref`（可选） | `source_key`、`audio_track`、`subtitle_track`、`rate`、`updated_at` | `source_key` | 音轨/倍速记忆 |
| `lock_policy`（X-04） | `id`、`scope_type`、`scope_id`、`pin_alias`、`hidden`、`child_allowed`、`updated_at` | `(scope_type,scope_id)` | 应用级锁；不加密文件 |

> schema 口径（ADR-011）：本节只列跨模块必须共享的核心表；完整媒体库表（`favorite`/`collection`/`collection_item`/`download`/`trakt_map`/`thumb_meta` 等）以 07 §0.4 为基线。统一命名为 `media_item(id PK, file_id UNIQUE, source_uri)`、`playback_progress(media_id PK)`、`subtitle_pref(source_key PK)`；`file_id` 是稳定身份，`source_uri` 是最后已知 URI；07 的 `history`/`file_id` 与 10 的 `uri/fingerprint` 均映射到本 schema（`history` 仅兼容视图，不双写）。详见 `DECISIONS.md` ADR-011。

- 查询分页/keyset；1 万条分页 p95 ≤50ms（D 未验收）；批量导入/扫描用事务；每批 500 行。
- 写冲突重试 3 次；多实例（M2）按 `updated_at` 合并，不静默覆盖较新进度。
- RDB 打开延迟到首帧后；只有“恢复上次播放”所需少量数据在首帧前读 preferences 缓存。
- 迁移：`RdbStore.version`（@10）；`version===0` 建表；`<N` 逐版本迁移；迁移前 `backup('hyplayer_pre_migrate.db')`；事务中执行；失败 `restore`；禁止半迁移启动；禁止自动删库。

### 10.3 preferences 键空间

| 前缀 | 内容 |
|---|---|
| `appearance.*` | 主题（SYSTEM/LIGHT/DARK/AMOLED）、语言、字号、减少动效、高对比 |
| `playback.*` | 默认倍速、完成行为、自动续播、A-B 记忆、画面比例、方向锁、睡眠定时 |
| `subtitle.*` | 默认语言、字号、位置、样式预设、自动匹配、搜索源 |
| `privacy.*` | 应用锁开关、锁超时、隐私目录、儿童模式、consentVersion/localOnly |
| `debug.*` | feature flag 覆盖（仅调试构建）、诊断开关 |
| `network.*` | URL 历史（脱敏）、header profile 引用、明文 LAN allowlist |
| `device.*` | 能力缓存引用、设备档位、上次探测版本 |

- `preferences.getPreferences(context,{name:'settings'})`（@9/10）；`on('change')`（@9）/`on('multiProcessChange')`（@10）；`flush` 去抖 200ms+后台强制。
- 敏感 header 默认不落盘；`Authorization/Cookie/X-Api-Key` 只进 Asset；导出/备份默认排除。

### 10.4 Asset Store 契约

| 条目 | Alias | 字段 |
|---|---|---|
| SMB 密码 | `cred.smb.<serverUUID>` | `SECRET`、`ACCESSIBILITY=DEVICE_UNLOCKED`、`SYNC_TYPE=NEVER`、`AUTH_TYPE=NONE/ANY`、`DATA_LABEL_CRITICAL_1`=scheme 与 serverUUID 拼接 |
| WebDAV 密码 | `cred.webdav.<serverUUID>` | 同上 |
| FTP/SFTP | `cred.ftp.<serverUUID>` / `cred.sftp.<serverUUID>` | 同上；私钥单独文件/只读句柄 |
| PIN verifier | `hyplayer.lock.pin` | PBKDF2-SHA256（210k 次，随机 salt）校验值；不放明文 PIN |
| API key（字幕/刮削） | `cred.api.<provider>` | token；`AUTH_TYPE=ANY`（读取需系统认证，可选） |

- 存在性检查用 `ReturnType.ATTRIBUTES`；取明文才 `ALL`；用完丢弃引用；native 用完 `memset_s`。
- `STORE_PERSISTENT_DATA`（@11，provisionEnable=false）默认不声明；`IS_PERSISTENT` 不设置（“记住密码”≠“卸载后保留”）。
- 错误映射：24000002 未找到/24000003 已存在/24000005 锁屏不匹配/24000007 损坏/24000009 加密失败/24000017 能力不支持。
- 删除服务器先删 Asset 再删元数据；失败记录待清理；诊断包不含 Asset 内容。

### 10.5 媒体资产与缩略图缓存

| 资产 | 位置 | 生成 | 淘汰 |
|---|---|---|---|
| 导入媒体副本 | `files/media/<id>/<safeName>` | Picker 后复制；校验大小/哈希 | 用户删除/配额 |
| 缩略图 | `files/thumbnails/<fingerprint>/<variant>.jpg` | `AVImageGenerator`（L-06）；DRM 禁止 | 内存 LRU + 磁盘 LRU；低内存先清 |
| 海报 | `files/thumbnails/<mediaId>/poster.*` | TMDB/NFO（L-17）；用户可关 | 同上；隐私目录不生成 |
| 字幕 | `files/subtitles/<safeName>.<ext>` | 导入/下载 | 用户删除/缓存上限 |
| 备份 | `files/backups/<version>.zip` | L-20 | 保留最近 N 份 |
| 诊断 | `files/diagnostics/<ts>.zip` | T-08/G-14 | 用户手动清理；不自动上传 |

- 缩略图内存缓存上限 32MB（默认）/16MB（低端）；磁盘 LRU 200MB（默认）/100MB（低端）；key = `fingerprint + variant + size`；只缓存成功结果；DRM/隐私目录不缓存。
- 单张显示尺寸缩略图解码 ≤6ms（目标；L-06 的 1080p 取帧 ≤120ms）；并发 HIGH 4 / MEDIUM 2 / LOW 1；不在播放首帧路径生成。
- 媒体库 1 万条：分页/虚拟列表/`LazyForEach`；搜索 p95 ≤250ms；冷启动不扫全盘。

### 10.6 迁移、备份、恢复与并发

| 场景 | 规则 |
|---|---|
| schema 升级 | `backup` → 事务迁移 → 写 version → 成功后可清理备份 |
| 迁移失败 | `restore` 备份；保留旧库；提示“媒体库索引重建”；不删媒体文件 |
| RDB 损坏（14800011） | 尝试恢复备份；无备份则重命名坏库并新建；媒体文件不受影响 |
| 磁盘满（14800029） | 阻止导入/下载；提示清理；设置写入保留内存值并标记 dirty |
| 备份/恢复（L-20） | RDB + 设置 JSON + 播放列表；排除 Asset/secret/缓存/隐私目录；校验版本/校验和 |
| 多实例（M2） | 共享 RDB；写冲突重试；进度按 `updated_at` 取新；preferences 用 `multiProcessChange` |
| 进程 kill | 事务回滚；下次启动检测未完成迁移标记并恢复备份 |
| 卸载重装 | Asset 未 `IS_PERSISTENT` → 凭据不保留；媒体库随应用数据删除（用户需重新导入） |

### 10.7 隐私与保留

- 隐私目录/隐藏项在 Repository 层统一过滤，覆盖列表、搜索、历史、继续观看、缩略图、备份、日志（INV-22）。
- 不写设备指纹；日志不含明文路径/URL/标题（隐私锁时）。
- 历史/进度可清理；退出播放不删除；卸载即清（除非用户显式备份）。
- 诊断默认不上传；导出前预览 + 二次脱敏；分享由用户主动触发。

---

## 11. 视觉/动效分层（API20/23/26、播放态降级）

### 11.1 设计原则与层级

**原则**：视频是主角，UI 是服务层；光感是反馈不是背景；材质只用于可被遮挡的 chrome；所有增强可关闭、可降级、可移除。

| 层 | z-index 建议 | 内容 | 允许效果 | 禁止 |
|---|---:|---|---|---|
| L0 视频/内容 | 0 | Surface/海报/封面 | 无 | blur/材质/光效/阴影 |
| L1 可读性遮罩 | 10 | OSD scrim、底部渐变、字幕底 | 纯色/线性渐变（0–70%） | blur/材质/点光源 |
| L2 播放 chrome | 20 | 控制栏、进度条、按钮、HUD | 半透明纯色、1px 边框、焦点环 | blur/材质/动态阴影/流光 |
| L3 面板/Sheet | 30 | 设置、字幕、播放列表、信息 | 非播放态：blur ≤24vp/半透明/静态阴影 | 播放态 blur/材质；嵌套 blur |
| L4 Dialog/Toast | 40/50 | 错误、确认、Snackbar | 非播放态：系统材质/纯色/静态阴影 | 播放态材质；大面积模糊 |
| L5 瞬时装饰 | 15（L2 下、L1 上） | 点光源、流光、按压高光 | 仅非播放态；`HitTestMode.None`；`accessibilityLevel('no')` | 播放态；滚动容器；>3s 常驻；遮挡文字 |

- `zIndex` 只在同一 `Stack` 内有效；跨页面用 Navigation 层级。
- AMOLED 下 L1–L4 全部纯黑/近黑 + 1px 边框；无阴影/blur/材质/光效。
- 字幕区域禁止材质/模糊；视频播放态 L3/L4 不得 blur。

### 11.2 动效 token（唯一事实源 = 90）

| Token | 值 |
|---|---|
| `motion.fast` | 120ms |
| `motion.normal` | 200ms |
| `motion.exit` | 150ms |
| `motion.panel` | 300ms |
| `motion.sheet` | 250ms |
| `motion.sheetLarge` | 320ms |
| `motion.page` | 300ms |
| 标准曲线 | `cubicBezier(0.2, 0, 0, 1)` |
| 退出曲线 | `cubicBezier(0.4, 0, 1, 1)` |
| 弹簧 | `springMotion(0.35, 0.86, 0)`；duration 无效 |
| OSD | 显示 200ms 淡入 + 8vp 上移；隐藏 150ms；scrim 0→55%；播放 3s/暂停 5s 自动隐藏 |
| HUD | 淡入 120ms/淡出 80ms；seek 每 5s 一次触觉；边界一次 |
| 加载 | 初始 200ms 延迟；rebuffer 300ms；spinner 1000ms 线性；错误行内 150ms/卡 200ms/整页 250ms |
| mini→full | 320ms spring；full→mini 280ms；黑帧 ≤1 帧 |

**动效优先级**：系统减少 > 应用关闭 > 应用减少 > 播放态 > 低端/热节流 > 浏览态。`MotionPolicy` 输出 `FULL/REDUCED/OFF`，`EffectPolicy` 输出 `FULL/REDUCED/OFF`；播放态强制 `EffectLevel.OFF`。

### 11.3 API20/23/26 分层与门控矩阵

| 能力 | API20（6.0） | API23（6.1） | API26（7.x） | 门控表达式 | 降级 |
|---|---|---|---|---|---|
| `hdsEffect` | 可用（HMS + Core syscap） | 可用 | 可用 | `api>=20 && canIUse(Core) && flag.hds && !tv` | 静态边框/透明度 |
| `HdsVisualComponent` | 可用（非 TV） | 可用 | 可用 | 同上 + `device!=tv` | 静态渐变卡片 |
| `HdsTabs` | 可用（非 TV） | 可用 | 可用 | 同上 | 标准 Tabs |
| `HdsTabs` 悬浮/迷你栏 | 不可用 | 悬浮可用 | 迷你可用 | `api>=23`（悬浮）/`api>=26`（迷你） | 标准 Tab 栏 |
| `HdsNavigation` | 可用（@18） | 可用 | 可用 | `api>=18 && canIUse(Core) && !tv` | 标准 Navigation |
| `hdsMaterial` | 不可用 | 可用（非 TV） | 可用 | `api>=23 && canIUse(Core) && !tv` | 纯色/blur |
| `uiMaterial`/`systemMaterial` | 不可用 | 不可用 | 可用 | `api>=26 && isImmersiveMaterialSupported() && !amoled && !playback` | 纯色/半透明 |
| `module.json5` UIMaterial.state | 忽略 | 忽略 | 读取（entry） | 静态配置；M1/M2 设 `disable` | 无 |
| `backgroundBlurStyle` | 可用 | 可用 | 可用 | `!playback && level!=OFF` | 纯色 |
| `backgroundEffect` | 可用（@11） | 可用 | 可用 | `!playback && level==FULL` | 纯色 |
| `shadow` | 可用 | 可用 | 可用 | `!amoled && !playback` | 边框 |
| 减少动效系统 API | 不可用 | 可用（@23） | 可用 | `api>=23` | 应用开关 |
| AMOLED | 应用 token | 应用 token | 应用 token | 用户选择 | 深色 |
| `display.supportedRefreshRates` | 可用（@20） | 可用 | 可用 | 默认空数组 ≠ 60Hz | 回退 `refreshRate` |
| `getBrightnessInfo` | 不可用 | 可用（@22） | 可用 | `api>=22` | 不查询 |

**关键规则**：

1. HDS 是 HMS 专有 SDK，不是 ArkUI 标准 API；所有 HDS 组件必须经适配层、`canIUse`、feature flag、try/catch 与标准 ArkUI 回退；禁止作为唯一路径。
2. `uiMaterial`/`systemMaterial` @26；M1/M2 metadata 设 `disable`，避免 API26 系统组件自动材质；只有材质版构建 + 用户开关才 `enable`；metadata 静态，不可运行时切换。
3. 禁止静态 import API23/26 符号；用 `sdkApiVersion`/`canIUse`/动态加载；HDS/Native 模块不进入首屏关键路径。
4. 单组件点光源最多 12 个（官方），本项目收敛为每组件 1 个、每屏 ≤4 个；不在滚动容器使用。
5. 同屏最多 1 层模糊、半径 8/16/24vp、覆盖 ≤30% 视口、禁止嵌套/列表项 blur；播放态 blur=0。
6. TV 默认不启用任何 HDS；M3 如显式 flag 仅允许评估 `hdsEffect`（非播放页、默认关），`HdsTabs`/`HdsNavigation`/`HdsVisualComponent`/`hdsMaterial`/`uiMaterial` 一律禁用。

### 11.4 播放态降级（EffectPolicy）

| 状态 | EffectLevel | 具体 |
|---|---|---|
| 视频 PREPARING/PLAYING/BUFFERING/SEEKING | OFF | 无 blur/材质/点光源/流光/动态阴影；OSD 仅 scrim+纯色 |
| 视频 PAUSED（画面可见） | REDUCED | 静态边框/半透明；无动画效果；可保留静态阴影 |
| 视频 COMPLETED/ERROR（播放页） | REDUCED/OFF | 结束卡纯色；不庆祝发光 |
| mini 播放器可见 | OFF | 媒体库页面也不得 blur/材质/光效 |
| PiP | OFF | 系统窗口；应用内不渲染效果 |
| CASTING | OFF | 本地 UI 扁平；远端不归应用 |
| 后台 | OFF | `HdsSceneController.stop()`/ShaderEffect stop；不空转 |
| 多窗口失焦 | REDUCED | 暂停动画；保留静态表面 |
| 窗口 resize/折叠 | OFF（临时） | 结束 200ms 后恢复 |
| audio-only | REDUCED | 静态表面；不播放持续流光 |

**降级顺序（严格，T-12）**：

1. 关闭粒子/流光/点光源/重材质；
2. blur 半径减半 → 关闭；
3. 动效完整→减少→关闭（200/300ms→100ms→0ms）；
4. 关闭 GLES 后处理；
5. 字幕重样式（阴影/描边/背景→关；双→单；libass→basic）；
6. 缩略图/海报并发 4→2→1、缓存减半；
7. 媒体库扫描/导入批大小减半、暂停后台；
8. 降低预加载/缓冲（仅网络源）；
9. 硬解→软解（仅 Native；A 由系统）；
10. 4K→1080p 建议（不擅自改源，用户可见可拒绝）。

**不得降级**：音频时钟/音画同步、字幕内容与时间轴、DRM/安全、错误提示与诊断、播放状态机正确性。

### 11.5 设备分级、热、内存与迟滞

| 条件 | 判定 | EffectLevel | 动作 |
|---|---|---|---|
| LOW / performanceClass 低 | T-12 | OFF | 纯色+边框；关闭 HDS 材质/光效 |
| MEDIUM | 默认 | REDUCED/FULL | 非播放页允许材质/轻 blur；无流光常驻 |
| HIGH | 默认 | FULL | 允许材质/blur/点光源/短流光 |
| thermal WARM(2) | `thermal.getLevel()` | REDUCED | 关流光/点光源；材质可保留 |
| thermal HOT(3) | 同上 | OFF | 关材质/blur/阴影/光效 |
| thermal OVERHEATED(4+) | 同上 | OFF | 全扁平；只保留 scrim/边框 |
| 内存/GPU 超预算 | hidebug/帧预算 | 逐级降 | 先关效果纹理，再关效果 |
| 掉帧超阈值 | 10s 窗口 | 逐级降 | 记录并提示“已优化视觉” |

**迟滞**：降级触发需连续 3 个 10s 窗口超 guardian 或 thermal ≥HOT；升级需连续 5min 达标且距上次变更 ≥5min；单会话自动变更 ≤6 次；用户手动覆盖 30min 内不自动改回（thermal ≥OVERHEATED/OOM 除外）。

### 11.6 无障碍、减少动效与性能契约

- 减少动效：API23+ 系统 `isAnimationReduceEnabledSync()`/`onAnimationReduceStateChange()`；API20 应用开关；系统“减少”不得被覆盖为“完整”；减少时 0ms/100ms 淡入，禁 spring/缩放/视差/连续流光；闪烁 <3Hz。
- 高对比：文字 4.5:1、非文本 3:1；不只靠颜色/阴影表达状态；高对比下关闭材质/光效。
- 大字体：正文 `fp` 跟随系统最大 3.2x；OSD 可换行/滚动；按钮 ≥48vp；时间码可 1.75x 但提供完整值。
- 读屏：装饰层 `accessibilityLevel('no')`；视频手势层不抢焦点；字幕层不作为可聚焦节点；播放控件有语义。
- 性能契约：播放态 UI 重效果/scrim/控件 GPU ≤1ms；OSD 总预算 ≤4ms/帧（含布局/绘制/动画，不是重效果预算）、HUD ≤2ms/次、页面转场 60fps、mini/full 60fps（120Hz 能力依赖）、列表滚动 60fps/掉帧 <1%、触觉 ≤10 次/min；材质/blur 预算见 91 §7；D 未验收。

---

## 12. 安全、许可证、构建与打包

### 12.1 信任边界与安全不变量

| 边界 | 信任级别 | 主要风险 | 控制 |
|---|---|---|---|
| 应用沙箱 | 较高（仍防注入/越权） | 解析器 RCE、路径穿越 | 限深/限长、路径规范化、签名校验 |
| 系统 Picker/Asset/UserAuth/AVSession | 系统 UI（返回值仍需校验） | 越权/伪造返回 | 二次校验、最小权限、错误分类 |
| 局域网 | 低 | ARP/DNS 欺骗、SSRF、token 重放 | token/TTL/绑定 IP/DNS pin/allowlist |
| 远程服务器/CDN | 低 | TLS 降级、恶意容器/字幕/XML | TLS、限深/限长、禁实体 |
| 投屏接收端 | 低 | mediaUri 转发、Range 滥用 | 代理 token/TTL/并发/结束即停 |
| 任意应用（深链/分享/Open With） | 低 | 任意文件读、凭据注入、开放重定向 | scheme/host 白名单、确认、无 file:// |

核心不变量：INV-01..INV-22（93）。本文强制：A-INV-11/12/13/20 与 93 全部不变量同时成立；任何架构变更不得引入新的 LAN 监听、无 token 代理或明文凭据路径。

### 12.2 权限矩阵（最小权限）

| 权限 | grantMode/level | @since | 用途 | 决策 |
|---|---|---|---|---|
| `ohos.permission.INTERNET` | system_grant/normal | 9 | HTTP/SMB/RTSP/DLNA/代理 | 声明 |
| `ohos.permission.GET_NETWORK_INFO` | system_grant/normal | 8 | 默认网络/LAN IP/网络类型 | 声明 |
| `ohos.permission.KEEP_BACKGROUND_RUNNING` | system_grant/normal | 8 | 后台音频连续任务 | 声明，按播放生命周期申请 |
| `ohos.permission.FILE_ACCESS_PERSIST` | system_grant/normal | 11 | 外部文件夹持久 URI | 仅“添加文件夹” |
| `ohos.permission.ACCESS_BIOMETRIC` | system_grant/normal | 6 | 隐私锁生物识别 | 声明（X-03） |
| `ohos.permission.PRIVACY_WINDOW` | system_grant/normal | 9 | 锁屏/凭据页防截屏 | 声明 |
| `ohos.permission.VIBRATE` | system_grant/normal | 7 | 触觉反馈（若启用） | 产品确认后声明 |
| `ohos.permission.STORE_PERSISTENT_DATA` | system_grant/normal | 11（provisionEnable=false） | Asset 卸载保留 | 默认不声明 |
| `READ_IMAGEVIDEO` / `READ_AUDIO` / `WRITE_IMAGEVIDEO` / `READ_DOCUMENT` | user_grant/system_basic | 9 | 直接读媒体库 | **不申请** |
| `DISTRIBUTED_DATASYNC` | user_grant/normal | 7 | 跨设备 | M3 再评审 |
| `ALLOW_COREDUMP` | system_grant/normal | 23（2in1） | coredump | 不申请 |

运行时只对 `system_grant` 做能力探测，不调用 `requestPermissionsFromUser`；文件访问走系统 Picker；后台任务失败降级前台；通知拒绝不阻断播放；不申请 `SYSTEM_FLOAT_WINDOW`（PiP 不需要）。

### 12.3 凭据、日志与诊断

- 凭据只进 Asset Store（见 §10.4）；密码/Token 不进 URL/RDB/preferences/日志/崩溃转储；导出/备份默认排除。
- `HYLog` 封装 `hilog`：格式串静态 + `%{public}`/`%{private}`；变量默认 private；禁止 `console.log`/字符串拼接后整体 public。
- `Redactor`：URL 去 userinfo/query/fragment；路径替换沙箱哈希；SMB 用户名保留首字符；IP 保留网段；token 全替换。
- Native：FFmpeg `av_log_set_callback` 转统一 sink；libcurl 关闭 `CURLOPT_VERBOSE`（Release 编译期排除）；libsmb2 关闭 debug。
- 崩溃：`hiAppEvent` 监听，本地 512KB 环形缓冲；不自动上传；Release `debug=false`、关 asan/tsan、去符号、`setrlimit(RLIMIT_CORE,0)`。
- 诊断导出：设备/能力/错误链/探测（脱敏）；用户预览确认；分享前二次扫描 URL/password/token/Authorization/smb://。

### 12.4 TLS 与明文策略

- 远程源默认 HTTPS；`app.json5` 的 `app.network.cleartextTraffic=false`；LAN 例外用 `securityConfig.domainSettings` 最小放行 + 应用 `assertCleartextAllowed`（仅 RFC1918/link-local/ULA + 用户确认）。
- AVPlayer 无应用级 CA/pinning 入口（待验证）；自签名/客户端证书/Digest/NTLM 走 MediaSourceLoader/代理/Engine C。
- `@ohos.net.http`：`caPath/caData`（@10/@20）、`serverAuthentication`（@18）、`certificatePinning`（@12）、`remoteValidation`（@18）、`maxRedirects`（@23）；不提供“忽略所有证书”开关。
- 错误：5411010/5411009 证书/SSL；5411012（@23）明文；2300060/2300997；重定向后重新校验 scheme/host，禁止 HTTPS→HTTP。
- 投屏代理必须 HTTP 时，UI 明示“局域网明文代理”；系统策略禁止时降级“不投屏”，不绕过。

### 12.5 LAN 代理、DLNA、SMB 安全控制

| 面 | 硬控制 |
|---|---|
| LAN 代理 | 投屏 listener 绑定具体 LAN IP（禁止 0.0.0.0/::）；本地回环 listener 仅 bind `127.0.0.1` 且与投屏 listener 独立；128-bit token；常量时间；只路由 assetId；DNS pin；同 origin ≤2 跳；路径/fd；单 Range/clamp/206/416；GET/HEAD；并发/速率/空闲限制；结束即停；剥离上游凭据；日志脱敏 |
| DLNA | XML 禁 DTD/实体；LOCATION 私网/同网段/无 userinfo；SSDP 限速/不响应 M-SEARCH；controlURL 同 origin；动作白名单 8 个；纯文本设备名；首次确认 |
| SMB | SMB2/3；signing required；seal；禁 SMB1/guest/NTLMv1；禁 `NTLM_USER_FILE`；凭据 Asset；路径规范化/不跟随链接；错误映射不泄露原始字符串 |
| 深链/分享 | scheme/host 白名单；单次 percent-decode；拒绝 file://、userinfo、CRLF/NUL；长度上限；确认；DRM/隐私不导出 |
| 诊断/测试设施 | 二次脱敏；测试后门只在 debug/ohosTest；Release 扫描；不自动上传 |

### 12.6 供应链、许可证与 SBOM

| 组件 | 许可证 | 链接 | 义务 | Pin |
|---|---|---|---|---|
| FFmpeg | LGPL-2.1-or-later | 动态 `.so` | 源码、configure/config.log、补丁、NOTICE、重链接材料 | [K-37 构建配置](research/12-build-native.md#k-37-ffmpeg-lgpl-构建配置) |
| libsmb2 | LGPL-2.1-or-later | 动态 `.so` | 同上 | 源码、提交和散列见构建记录。CVE 覆盖待验，SMB 启用受 G-E2 约束。[K-38 构建配置](research/12-build-native.md#k-38-libsmb2--libcurl-构建与-pin) |
| libcurl | MIT 风格 | 动态 `.so` | 版权/许可声明 | 8.23.0 |
| OpenSSL | Apache-2.0 | 动态/静态 | NOTICE/许可证 | 3.5.x LTS（固定补丁号） |
| zlib | zlib | SDK sysroot 优先 | 声明 | 1.3.1 |
| nghttp2/brotli | MIT | 可选 | 声明 | 按需 |
| libass | ISC | 动态 `.so`（M2，可选） | 版权/许可/源码 | 0.17.x（以 M0.5 复核为准） |
| FreeType | FTL | 动态/静态 | 版权/许可 | 随 libass pin |
| HarfBuzz | MIT | 动态/静态 | 版权/许可 | 随 libass pin |
| FriBidi | LGPL-2.1 | 动态 `.so` | 源码/NOTICE/重链接材料 | 随 libass pin |
| Noto Sans CJK 子集 | OFL-1.1 | 应用资源 | 许可证/署名 | 子集目标 ≤8MB/字体，总 ≤20MB |

- FFmpeg 仅 `--disable-gpl --disable-nonfree --disable-network`（base）；禁止 GPL/nonfree/网络库；`--disable-everything` + allowlist；保留 `libswresample/libswscale`。
- SBOM：CycloneDX 1.6（或 SPDX 2.3），每 ABI/每次发布；CI `syft` + `grype/osv-scanner/cve-bin-tool`；高危可修复 CVE 阻断发布；例外需书面风险接受。
- NOTICE：三库 + 传递依赖版权/许可证/源码获取/修改说明；HAP 内“关于”页与包根各一份。
- 个人使用不是永久豁免；上架/商用必须法务复核（尤其 HAP 签名 vs LGPL 重链接）。

### 12.7 构建矩阵与版本 pin

| 项 | Pin/值 |
|---|---|
| SDK native | 26.0.0.105 / API 26 |
| DevEco | 26.0.0.865 |
| hvigor | 6.26.9 |
| Node | 24.14.1 |
| JDK | JBR 25.0.2（或 ≥21 Temurin） |
| clang/LLVM | 15.0.4（所有 native 库同一版本） |
| CMake/Ninja | 3.28.2 / 1.13.2（SDK 自带） |
| ABI | arm64-v8a（真机）/ x86_64（模拟器）；不使用 armeabi-v7a |
| 兼容/目标 | `compatibleSdkVersion 20`、`targetSdkVersion 26` |
| FFmpeg/libsmb2/libcurl/OpenSSL | 见 §12.6 |

**构建矩阵**：Windows + DevEco SDK（已验证工具存在；FFmpeg configure 不便）；WSL2/Docker + Linux OHOS SDK（目标 CI；Linux SDK 获取是 P0 Spike）；CI Windows runner（HAP/签名备用）。Windows SDK 的 `.exe` 不能拷进 Linux 容器执行；Linux SDK 必须同版本 26.0.0.105。

### 12.8 ABI、SONAME、rpath、16KB、懒加载

- 每个库稳定 SONAME；`DT_NEEDED` 只用 SONAME；HAP 放实体 SONAME 文件，链接期 symlink 不进 HAP。
- `-Wl,-rpath,$ORIGIN -Wl,--enable-new-dtags`；OHOS loader 对 `$ORIGIN` 支持待验证；兜底 `dladdr()` + 绝对路径 `dlopen`。
- musl/libc++：工具链注入 `-D__MUSL__`；C++ 统一 libc++；`c++_shared` 需带 `libc++_shared.so`；`c++_static` 只在单个 `.so` 内自包含；NAPI 边界只暴露 C ABI。
- **16KB 页**：所有自建 `.so` 加 `-Wl,-z,max-page-size=16384 -Wl,-z,common-page-size=16384`；`llvm-readelf -lW` 验证 LOAD `Align >= 0x4000`。本机 SDK 的 `libc++_shared.so`/平台库实测 `0x1000`，因此 16KB 设备上必须自建 16KB 对齐 STL 或改 `c++_static`；不能假设 SDK 已适配。
- 懒加载：`libhyplayer_napi.so` 常驻，只做 ArkTS 接口/路由/`dlopen`；`libhyplayer_engine_b/c.so` 与 FFmpeg/libsmb2/libcurl 首次进入对应功能时加载；worker 线程加载；`RTLD_NOW|RTLD_LOCAL`；`dlsym` 函数表缓存；禁止静态构造函数里启动线程/调 FFmpeg。
- Release：`-O2` + `-ffunction-sections -fdata-sections -Wl,--gc-sections -Wl,--as-needed -Wl,--exclude-libs,ALL` + `llvm-strip --strip-unneeded`；保留 Build ID 与符号包；LTO 只在本项目包装库试 `-flto=thin`。

### 12.9 HAP、签名与 CI

- hvigor：`assembleHap --mode module -p product=default -p buildMode=release --no-daemon`；`products` 分 `default`（arm64）与 `emulator`（x86_64）；`externalNativeOptions.abiFilters` 单 ABI。
- 签名：`hap-sign-tool sign-app -mode localSign ... -compatibleVersion 20 -signCode 1`；`verify-app` 退出码 0；签名材料只在 CI secret，构建后删除；禁止入库。
- AGC：个人/内部测试不承诺上架；真机 debug 安装需 AGC debug profile（绑定 UDID）或 DevEco 自动签名；无账号/无设备只能 unsigned 或 OpenHarmony 调试证书（不保证 HarmonyOS 真机安装）。
- HAP 结构：`unzip -l` 检查 `ets/`、`libs/<abi>/`、`resources.index`、`module.json`、`pack.info`；解包 `.so` 做 SONAME/对齐/依赖检查。
- CI 顺序：源码/依赖 SHA256 → OpenSSL/zlib/libcurl/libsmb2/FFmpeg(base) → NAPI → HAP（两 ABI）→ 签名 + verify → 解包 ELF/ABI/16KB → SBOM/CVE/许可证 → 归档 unsigned/signed HAP、符号包、SBOM、build-info、NOTICE、源码包、报告 → 有设备时 `hdc install -r` + 冒烟；无设备标“未验收”。
- `build-info.json`：commit/dirty、SDK/toolchain/Node/hvigor/JDK、ABI、compatible/target、STL、组件版本+SHA256+license、产物 SHA256、签名证书指纹；不含密码/绝对路径。
- 版本：`versionCode` 单调递增；`versionName` 语义化；HAP 文件名含版本+ABI+commit 短哈希；签名/Profile 过期告警。

### 12.10 个人使用/未来上架的架构影响

| 决策 | 当前 | 未来上架 |
|---|---|---|
| 签名 | 内部/调试证书 | AGC 正式签名 + 隐私标签 |
| 更新 | 不自动更新 | 应用市场/自更新合规 |
| 隐私 | 最小化、无统计 SDK | 正式政策/同意管理/数据流图 |
| 许可 | 内部 LGPL 合规包 | 对外源码获取/法务意见 |
| 安全 | 威胁模型 + 自测 | 独立渗透/漏洞响应 |
| DRM | 系统能力，不承诺 | DRM 认证/内容协议 |
| 儿童 | 应用级锁 | 家长控制合规 |
| HDS | 可选、可移除 | 华为专有 SDK 许可确认 |

---

## 13. 关键 ADR 列表（以 `DECISIONS.md` 为唯一状态源）

> 说明：`docs/DECISIONS.md` v1.1 已产出，ADR-001..011 为最终编号与状态；本文只摘要，不另立编号/状态。旧稿的候选 ADR-002..030 已退役，不再作为引用 ID（追溯映射见下）。

| ADR | 决策 | 状态 |
|---|---|---|
| ADR-001 | AVPlayer 默认 / 三引擎分层（A/B/C）；Engine B M2 只补本地/HTTP 传统容器，Engine C M2 只承诺 SMB/自定义 AVIO；RTSP/RTMP 归 M3，不进入 M2 发布 | Accepted |
| ADR-002 | SurfaceLease / SurfacePool；mini/full 共享根 Surface 同一 lease；PiP pin 当前页 lease；cast 不本地渲染；preview 独立 lease | Accepted |
| ADR-003 | DRM / HDR Vivid 强制 Engine A；B/C 明确拒绝；能力必须运行时探测 | Accepted |
| ADR-004 | 投屏 `mediaUri` + LAN HTTP 代理；路径 `/s/<token>/<assetId>/<sanitized-name>`；投屏 listener 绑具体 LAN IP、回环 listener 仅 `127.0.0.1`；token 128-bit/空闲 90s/硬 TTL 2h；cleartext 默认 false | Accepted |
| ADR-005 | Picker 媒体库 / 沙箱复制；不申请受限读权限；目录授权只用于添加文件夹 | Accepted |
| ADR-006 | FFmpeg LGPL / 硬解直连 OHCodec / 网络变体：M2 只构建发布 base（`--disable-network`），net 变体不构建；RTSP/RTMP 归 M3；R-01 由此关闭 | Accepted（2026-11-10） |
| ADR-007 | 字幕 ArkTS + libass/PGS 分层；M1 ArkTS，M2 libass/PGS；字幕 overlay 不进 PiP/投屏 | Accepted |
| ADR-008 | M1-C/M1.5/M1-A 边界：M1.5 不含 SMB/WebDAV/DLNA/投屏；M2 引擎新增只含 Engine B + Engine C SMB；N-13 RTSP 归 M3；M1-C 不得写“28/28 E” | Accepted |
| ADR-009 | 个人使用 / 未来上架边界；安全/许可/隐私义务不因个人使用消失 | Accepted |
| ADR-010 | TV 独立 M3；不承诺 PiP/HdsTabs/HdsVisualComponent/hdsMaterial | Accepted |
| ADR-011 | 媒体库 schema 统一：`media_item(id PK, file_id UNIQUE, source_uri)` + `playback_progress(media_id PK)` + `subtitle_pref(source_key PK)`；`history` 仅兼容视图 | Accepted（2026-11-10） |

**旧候选编号退役映射（仅追溯用，不再引用）**：

- 旧 ADR-002（M1 只 A）→ ADR-001/008；旧 ADR-003（无 handoff）→ ADR-001；旧 ADR-004/005（Surface/根 XComponent）→ ADR-002；旧 ADR-006（AudioClock）→ 设计约束 §7；旧 ADR-007..009（generation/状态源/重锁）→ 设计约束 §3/§7。
- 旧 ADR-010/011/012（B 容器/C 构建/FFmpeg net）→ ADR-001/006；旧 ADR-013（强制 A）→ ADR-003；旧 ADR-014/015（单实例/后台）→ §1.4/§6.9/§7.8；旧 ADR-016（投屏代理）→ ADR-004；旧 ADR-017/018（字幕）→ ADR-007；旧 ADR-019（SourceAdapter）→ §9.12 设计约束；旧 ADR-020/021（WebDAV/SMB）→ ADR-001/006。
- 旧 ADR-022..025（数据/视觉/构建）→ §10/§11/§12 设计约束；旧 ADR-026（个人使用）→ ADR-009；旧 ADR-027（单实例）→ §1.4/§6.9；旧 ADR-028（Picker）→ ADR-005；旧 ADR-029（P2 清单）→ ADR-001/008/010；旧 ADR-030（性能源）→ 本文头部“唯一数值源”与 92 §3.3/§5/§6。

**ADR 依赖关系**：

- ADR-001/002/003 是引擎/Surface/DRM 路由的核心；ADR-006 门控 Engine C 的构建与协议范围。
- ADR-004 与 ADR-008 共同约束投屏/SMB/WebDAV/DLNA 的里程碑与代理安全。
- ADR-005/011 是媒体库/数据层基线；ADR-007 是字幕基线；ADR-009/010 是分发与 TV 边界。

---

## 14. 模块与目录结构建议（docs only）

### 14.1 模块地图

```
┌──────────────┐
│    entry     │  单 UIAbility、Shell、路由、DI、启动、页面装配
└──────┬───────┘
       │ 依赖
┌──────▼─────────────────────────────────────────────────────────────┐
│ features：feature_player / feature_library / feature_sources /    │
│ feature_subtitle / feature_settings / feature_cast / feature_diag  │
└──────┬─────────────────────────────────────────────────────────────┘
       │ 依赖 core_*；禁止反向依赖
┌──────▼─────────────────────────────────────────────────────────────┐
│ core：core_playback_api / core_media / core_data / core_ui /       │
│ core_common / core_security / core_capability / core_diagnostics   │
└──────┬─────────────────────────────────────────────────────────────┘
       │ NAPI（C ABI）
┌──────▼─────────────────────────────────────────────────────────────┐
│ native_bridge（libhyplayer_napi.so）                               │
│   ├─ engine_b（libhyplayer_engine_b.so）                           │
│   ├─ engine_c（libhyplayer_engine_c.so）                           │
│   └─ subtitle（libhyplayer_subtitle.so：libass/PGS/VobSub）        │
└──────┬─────────────────────────────────────────────────────────────┘
       │ 动态链接/懒加载
┌──────▼─────────────────────────────────────────────────────────────┐
│ third_party：FFmpeg / libsmb2 / libcurl / OpenSSL / zlib           │
└────────────────────────────────────────────────────────────────────┘
```

### 14.2 ArkTS 模块职责

| 模块 | 类型 | 职责 | 禁止 |
|---|---|---|---|
| `entry` | HAP | UIAbility、WindowStage、AppShellRoot、Navigation/Tabs、启动任务、DI、全局 overlay、页面装配 | 业务规则下沉；直接调 Native 引擎 |
| `core_playback_api` | HAR | `EnginePort`/`PlayerSession`/`PlaybackClock`/`SeekController`/`TrackTransaction`/`ErrorRecovery`/`SurfaceLease` 接口与纯领域逻辑 | 引 UI/具体引擎；裸 Surface/裸 URL |
| `core_media` | HAR | `MediaSpec`/`ProbeResult`/`SourceAdapter` 抽象、格式嗅探、能力模型 | 网络 I/O/具体协议实现 |
| `core_data` | HAR | RDB/preferences/Asset/sandbox repository、迁移/备份、缓存 | UI 直接 SQL；明文凭据 |
| `core_ui` | HAR | 主题/颜色/排版/动效 token、通用组件、EffectPolicy/MotionPolicy | 播放状态机；平台专有 HDS 作为唯一路径 |
| `core_capability` | HAR | CapabilityService、DeviceTierService、feature flag、API 门控 | 直接创建解码器；静态 import 高版本 |
| `core_security` | HAR | 日志脱敏、Redactor、明文策略、深链/路径校验、代理 token（ArkTS 层） | 存凭据；绕过证书 |
| `core_diagnostics` | HAR | 诊断快照、错误链、性能打点、导出 | 自动上传；含敏感信息 |
| `feature_player` | HAR | 播放页、SurfaceHost、字幕 overlay、手势、OSD、控制栏、队列 UI | 直接调 AVPlayer；直接处理引擎错误码文案 |
| `feature_library` | HAR | 媒体库/搜索/历史/播放列表/海报墙/缩略图 | 直接扫隐私目录；同步 DB |
| `feature_sources` | HAR | Picker/HTTP/HLS/DASH/WebDAV/SMB/DLNA 页面与适配器 | 把密码放 URL；无界 XML 解析 |
| `feature_subtitle` | HAR | 字幕面板、样式/延迟/双字幕、搜索/下载 UI | 在 UI 线程解析大文件；执行字幕脚本 |
| `feature_settings` | HAR | 设置/主题/语言/隐私锁/feature flag/关于/许可 | 存 secret；导出含凭据 |
| `feature_cast` | HAR | AVSession/投屏/PiP/后台入口与状态回显 | 自建媒体通知；自建悬浮窗 |
| `feature_diag` | HAR | 媒体信息/统计/网络诊断/错误诊断 | 伪造性能指标；上传诊断 |

### 14.3 Native 模块

| 模块 | 产物 | 职责 | 依赖 |
|---|---|---|---|
| `native_bridge` | `libhyplayer_napi.so` | NAPI 注册、ArkTS↔C ABI、`dlopen` 管理、事件队列、错误码映射、懒加载 | 平台 `libace_napi.z.so`、`libhilog_ndk.z.so` |
| `native_engine_b` | `libhyplayer_engine_b.so` | OH_AVSource/AVDemuxer/OHCodec/OHAudio、线程/队列/seek/切轨 | `libnative_media_*`、`libnative_window`、`libohaudio` |
| `native_engine_c` | `libhyplayer_engine_c.so` | FFmpeg AVIO/demux、libsmb2、libcurl、OHCodec/OHAudio | FFmpeg/libsmb2/libcurl/OpenSSL、平台库 |
| `native_subtitle` | `libhyplayer_subtitle.so` | libass 渲染、PGS/VobSub 解码、字体加载、位图输出 | libass/FreeType/HarfBuzz/FriBidi、平台 image/drawing |
| `native_common` | 静态/头文件 | 错误码、日志 sink、时间基、队列、取消、ABI 宏 | 无（C ABI） |

**Native 规则**：

1. NAPI 边界只暴露 C ABI；禁止跨 `.so` 传 C++ 对象/异常/RTTI。
2. 每个 `.so` 有稳定 SONAME；`DT_NEEDED` 只用 SONAME；HAP 内不放链接期 symlink。
3. 大库懒加载：FFmpeg/libsmb2/libcurl 不在 `libhyplayer_napi.so` 静态依赖；首次 Engine C 时 `dlopen`。
4. 所有 native 回调只入队/置原子状态，由控制线程统一处理；禁止在解码/音频回调里 destroy/阻塞。
5. 日志统一 sink；Release 关闭 verbose/debug；不输出 URL/路径/凭据。
6. 每个库构建后做 ELF 检查：machine、SONAME、NEEDED、RUNPATH、LOAD align、导出符号。

### 14.4 目录树建议

```
hy-player/
├─ AppScope/
│  ├─ app.json5                     # bundleName/version/network/debug
│  └─ resources/
├─ entry/
│  ├─ src/main/ets/
│  │  ├─ ability/EntryAbility.ets
│  │  ├─ shell/AppShellRoot.ets
│  │  ├─ shell/Navigation/…
│  │  ├─ bootstrap/                 # DI、AppStartup、feature flags
│  │  ├─ pages/                     # 页面装配（薄）
│  │  └─ overlay/                   # 全局错误/确认/诊断
│  ├─ src/main/resources/
│  │  ├─ base/profile/main_pages.json
│  │  ├─ base/profile/network_config.json
│  │  └─ base/element/…
│  ├─ src/main/module.json5
│  └─ build-profile.json5
├─ core/
│  ├─ playback_api/
│  │  └─ src/main/ets/…
│  ├─ media/
│  ├─ data/
│  ├─ ui/
│  ├─ capability/
│  ├─ security/
│  └─ diagnostics/
├─ features/
│  ├─ player/
│  ├─ library/
│  ├─ sources/
│  ├─ subtitle/
│  ├─ settings/
│  ├─ cast/
│  └─ diag/
├─ native/
│  ├─ bridge/
│  │  ├─ CMakeLists.txt
│  │  └─ src/…
│  ├─ engine_b/
│  ├─ engine_c/
│  ├─ subtitle/
│  ├─ common/
│  └─ third_party/
│     ├─ ffmpeg/                   # tarball + patches + build script + NOTICE
│     ├─ libsmb2/
│     ├─ libcurl/
│     └─ openssl/
├─ tests/
│  ├─ unit/                        # ArkTS 领域/状态机
│  ├─ integration/                 # 引擎/数据/适配器
│  ├─ uitest/                      # Hypium/UiTest
│  ├─ perf/                        # T-13/92 基准
│  ├─ soak/                        # 8h/1000 seek/100 切轨
│  └─ security/                    # 93 SEC/INV/RT
├─ tools/
│  ├─ build_native.sh
│  ├─ verify_elf.py
│  ├─ gen_sbom.sh
│  ├─ scan_claims.py               # 禁语/claims 检查
│  └─ check_api_gate.py            # 高版本 API 静态扫描
├─ docs/
│  ├─ research/
│  ├─ ARCHITECTURE.md
│  ├─ ROADMAP.md
│  ├─ DECISIONS.md
│  ├─ REVIEWS.md
│  ├─ PERFORMANCE.md
│  └─ TESTING.md
└─ oh-package.json5
```

> 目录是建议，不是实现约束；真正的约束是依赖方向、C ABI、feature flag 与证据路径。

### 14.5 依赖规则

1. `entry → features → core_*`；`core_*` 不得反向依赖 `features`/`entry`。
2. `core_playback_api` 不依赖 `core_data`/`core_ui`；通过接口注入（Repository/Probe/Capability）。
3. `feature_player` 只依赖 `core_playback_api`/`core_media`/`core_ui`/`core_capability`；不直接 import 具体 Engine 实现（通过 `EngineFactory`/`EnginePort`）。
4. `feature_sources` 依赖 `core_media`/`core_security`/`core_data`；不直接构造 `MediaSpec` 给 AVPlayer。
5. `native_bridge` 只依赖平台库与 `native_common`；`engine_b/c` 依赖 `native_common` + 第三方；`native_subtitle` 独立。
6. 第三方库不得被 ArkTS 直接 import；只能经 NAPI。
7. HDS/材质/HSP 只能动态 import/懒加载；不得进入首屏关键路径。
8. 任何跨模块事件使用不可变 DTO + 回调/事件总线；禁止共享可变单例。

### 14.6 feature flag 与构建产品

| 产品/flag | 内容 | 默认 |
|---|---|---|
| `default`（arm64-v8a） | 真机 HAP；A + M1 功能；B/C flag 关 | release |
| `emulator`（x86_64） | 模拟器 HAP；A + 功能预览；不含 Native 性能承诺 | debug |
| `engine_b` | B 模块/NAPI/容器 | off |
| `engine_c` | C 模块/FFmpeg/libsmb2/libcurl | off |
| `avsession` | AVSession/媒体通知/锁屏 | on（M1） |
| `background` | 后台连续任务/息屏音频 | on（M1） |
| `pip` | 系统画中画 | on（M1，设备支持时） |
| `cast` | AVCastPicker/Controller + 投屏代理 | off（M2） |
| `lan_proxy` | LAN HTTP 代理 | off（M2） |
| `libass` | libass 完整 ASS | off |
| `pgs` | PGS/VobSub | off |
| `hds` | HDS 组件/材质 | off |
| `ui_material` | API26 材质 | off |

### 14.7 测试布局与证据

| 目录 | 内容 | 证据 |
|---|---|---|
| `tests/unit` | 时钟/seek/切轨/错误分类/探测/编码/门控 | JUnit/Hypium 报告 |
| `tests/integration` | Engine A 状态机、MediaSource、数据迁移、字幕解析、代理 token/Range | 集成报告 + 日志 |
| `tests/uitest` | OSD/手势/字幕/设置/无障碍/深链 | UiTest 报告 + 截图 |
| `tests/perf` | T-13/92 基准、首帧/seek/内存/功耗 | PerfRecord + trace + 相机/功率计 |
| `tests/soak` | 8h/1000 seek/100 切轨/Surface 重建 | 报告 + hidumper |
| `tests/security` | SEC-001..080、INV-01..22、RT-01..08 | pcap/日志/扫描报告 |
| `docs/evidence/`（建议） | 每次发布的证据包 manifest | 设备/构建/片源/日期/结果 |

---

## 15. 跨模块契约

### 15.1 命令路由（唯一入口）

所有播放命令（应用内按钮、AVSession、媒体键、PiP 控制面板、投屏远端、网页遥控）统一进入 `PlaybackController.dispatch(command)`：

| 来源 | 入口 | 目标 |
|---|---|---|
| 应用内 | `PlaybackController` | `PlayerSession` → `EnginePort` |
| 播控中心/锁屏 | `AVSession.on('play'/'pause'/'seek'/'setSpeed'/...)` | 按当前 `PlaybackTarget` 转发 |
| 媒体键/耳机 | AVSession 命令 + `on('handleKeyEvent')` | 同上 |
| PiP 面板 | `on('controlEvent')` | 本地引擎 + AVSession |
| 投屏远端 | `AVCastController.on('playbackStateChange'/'...')` | 更新 UI/AVSession；不回写本地播放 |
| 网页遥控（M3） | WebSocket/HTTP | 复用命令白名单 |

**规则**：

1. 命令白名单：`play/pause/stop/seek/setRate/setVolume/selectTrack/next/previous`；文件操作/删除/分享/任意 URL 不在遥控白名单。
2. 幂等短路；投屏/回滚/引擎切换期间冲突命令丢弃或记录 pending，连接后合并一次。
3. 命令带 `generation`；旧命令不得作用于新会话。
4. 所有命令的最终状态以引擎 `stateChange` 为准；UI 乐观反馈 ≤100ms，状态回调校准。

### 15.2 状态与事件所有权

| 状态 | 唯一 owner | 消费者 |
|---|---|---|
| AVPlayer 原生状态 | `AVPlayer.stateChange` | PlayerSession/UI/AVSession/诊断 |
| 应用播放状态 | `PlayerSession.state` | UI/队列/完成行为/后台 |
| 时钟 | `PlaybackClock` | 渲染/字幕/UI/诊断 |
| Surface | `SurfaceLease`/`SurfacePool` | A/B/C/UI |
| 字幕 | `SubtitleService` | 播放器 UI/记忆 |
| 队列 | `PlaybackQueue` | 播放器/列表/AVSession |
| AVSession | `SessionOwner` | 系统/播放器/投屏 |
| 投屏 | `CastController` | AVSession/UI/代理 |
| 后台任务 | `BackgroundSession` | AVSession/播放器/UI |
| 数据 | Repository | 所有 feature（只读/命令） |

禁止双向写同一状态；UI 只读派生，命令经 Controller。

### 15.3 线程模型

| 线程/执行器 | 职责 | 禁止 |
|---|---|---|
| UI 主线程 | ArkUI、状态更新、OSD/手势、Surface 回调 | 同步 I/O、DB、网络、解析大文件 |
| TaskPool/Worker | 探测、解析、缩略图、编码检测、数据库读 | 直接更新 UI（需回调） |
| 播放控制线程（A 为 ArkTS 串行队列；B/C 为 native 控制线程） | 命令串行、生命周期、错误 teardown | 在解码/音频回调里 destroy |
| demux/reader 线程（B/C） | 读包/队列 | 阻塞 UI；无界队列 |
| 解码回调线程 | 入队/置状态 | 分配大对象/日志/锁 |
| 音频渲染回调 | 消费 PCM/输出静音 | 分配/锁/I/O/DSP |
| 帧调度线程（B/C） | RenderOutputBufferAtTime | 在回调里 sleep |
| 时钟/统计线程 | 采样/上报 | 忙等；高频 IPC |

### 15.4 错误模型与文案

- 统一 `PlaybackError`（§7.9）；UI 只读 `category` + `userMessageKey` + 可展开诊断；不显示原始错误字符串/引擎名。
- 错误码表以 01 §4.5 + 08 §5.6 + 11/93 为准；新增错误码必须补分类/文案/测试。
- 同一错误 1s 内合并；错误提示不阻塞返回；DRM/证书不提供“忽略/绕过”。

### 15.5 证据与 claims 契约

- 每个功能行（ROADMAP）必须有：ID、E/D/C、状态、证据路径、设备/构建/片源/日期；无证据 = 未验收。
- claims 文案只能来自 `claims.yaml`（建议）；禁语：全格式、全设备硬解、4K60 全支持、Dolby Vision 支持、HDR10+ 支持、性能极致、零卡顿、秒开、无黑帧、安全。
- C 项必须带“取决于设备/片源/系统版本”；D 项无证据时隐藏或标“未验收”。
- 每次发布前跑 `scan_claims.py` + 人工复核 100%。

### 15.6 架构变更流程

1. 变更提案写 DECISIONS.md（ADR 编号、动机、替代方案、影响面）。
2. 若影响 Surface/时钟/seek/错误/数据 schema/安全边界，必须更新本文对应状态机/不变量。
3. 更新 00 inventory/ROADMAP 的 ID/优先级/证据要求。
4. 补 E 级测试；D/C 项登记 Spike/未验收。
5. Review 通过（技术/完备/动效/安全/产品/红队）后才进入实现。

---

## 16. 开放问题与 Spike 登记

### 16.1 P0（进入实现/里程碑前必须关闭）

| ID | 问题 | 影响 | 关闭条件 |
|---|---|---|---|
| R-01 | **已关闭（ADR-006，2026-11-10）**：FFmpeg `--disable-network` 与 RTSP/RTMP 冲突 | Engine C M2 范围、RTSP 承诺 | M2 只构建/发布 base，net 变体不构建；RTSP/RTMP 归 M3，不进入 M2 发布；残余 CVE-2026-107696/重定向/超时/ASan fuzz 见 G-E3 |
| R-02 | `OH_AVSource`/`OH_AVDemuxer` 容器覆盖（AVI/WMV/RMVB/FLV/ASF/VOB） | Engine B 价值 | API20/22/23/26 设备逐容器记录 |
| R-03 | AVPlayer DASH 完整边界（多 Period/CMAF/低延迟/DRM/字幕） | N-03 承诺 | 逐设备/片源验证；失败可回退 |
| R-04 | AVPlayer 播放中切换 `surfaceId` 的连续性；PiP 绑定 | K-04/K-13/C-10 | 真机 100 次旋转/折叠/PiP/Surface 丢失 |
| R-05 | 无真机：硬解/HDR/4K60/PiP/后台（M1.5）与投屏/SMB/WebDAV/DLNA（M2）全部未验收 | M1.5/M2/M1-A | 建立设备矩阵与证据包；按里程碑分别签收；证据门禁见 GATES.md |
| R-06 | Linux OHOS SDK 26 获取/许可 | Docker/CI 构建 | 取得 26.0.0.105 Linux native 包并构建 |
| R-07 | 16KB 页要求与 SDK STL 对齐 | 安装/加载 | 真机 `getconf PAGE_SIZE` + 16KB 构建 + 安装复验 |
| R-08 | HAP 签名 vs LGPL 重链接 | 合规/发布 | 法务书面方案（源码/对象/脚本） |
| R-09 | HLS headers 不透传子播放列表/分片 | N-02 token 鉴权 | 抓包验证；loader/URL 签名/服务端方案 |
| R-10 | WebDAV API20 无 `customMethod` | N-08 浏览 | native libcurl 基线构建/联调 |
| R-11 | `MediaSourceLoader` 线程模型/是否接受非 HTTP scheme | N-07/SMB/A | 真机验证；否则只用 http(s) 代理 |
| R-12 | DLNA `LOCATION`/XML 解析器默认行为 | N-10/X-09 | 恶意样本实测；拒绝 DTD/实体 |
| R-13 | 投屏 M2 范围过大（HLS/DASH/DRM/字幕） | C-05 | 只承诺渐进 MP4/TS + HLS best-effort；其余另立 |
| R-14 | 视频后台默认关闭（API24 才有开关） | C-11/A-13 | API20–26 真机对比；不承诺 |
| R-15 | AudioClock 时间戳/延迟精度；倍速语义 | K-05/K-33 | 打印时间戳序列；蓝牙/HDMI 校准 |
| R-16 | libass/PGS 构建、字体可读性、性能 | S-12/S-14 | M2 构建/真机性能；失败保留基础 |
| R-17 | HDS/hdsMaterial/uiMaterial 逐设备可用性 | V-10/V-11 | `canIUse` + 真机矩阵；标准回退 |
| R-18 | XmlPullParser 对 DTD/外部实体 | X-09 | 恶意样本实测 |

> R-01 已由 ADR-006 裁决并关闭，保留在表内仅作追溯；当前开放的架构级 P0 为 R-02..R-18（其中 R-05..R-08 为架构/证据级未决）。证据门禁 G-E*/G-T* 另见 `docs/GATES.md`。

### 16.2 P1（里程碑前关闭或降级）

| ID | 问题 | 处置 |
|---|---|---|
| R-19 | `$ORIGIN` 在 OHOS loader 的支持性 | 最小 liba/libb 冒烟；否则绝对路径 dlopen |
| R-20 | libsmb2 seal 与签名接口及协商 | 已核对当前 pin 的链接接口，真实 NAS 协商与兼容性待验证。[K-38 构建配置](research/12-build-native.md#k-38-libsmb2--libcurl-构建与-pin) |
| R-21 | AVPlayer 自定义 CA/pinning | 待验证；高风险源走 loader/代理 |
| R-22 | `setWindowPrivacyMode` 对 PiP/投屏/多窗口影响 | 真机；投屏态关闭窗口隐私模式 |
| R-23 | MediaSourceLoader 回调线程/背压 | 真机；-3 等待 10–20ms |
| R-24 | 系统音量写入路径开放范围 | 只读 + 应用增益；`AVVolumePanel`/音量键 |
| R-25 | Picker/PhotoPickerComponent URI 持久化 | 沙箱复制 + FILE_ACCESS_PERSIST |
| R-26 | 多实例与单 AVSession 冲突 | 单实例；C-18 只读/拒绝 |
| R-27 | 睡眠定时后台可靠性 | 与 C-08 联测；后台任务存活时计时 |
| R-28 | HDMI 外接窗口权限 | 系统镜像优先；不自建系统窗口 |
| R-29 | 字幕搜索/下载/TMDB/Trakt/AI 合规 | M2/M3 前评审 |
| R-30 | 诊断包脱敏规则覆盖 | 构造 PII 样本 grep |

### 16.3 P2（长尾/生态）

- TV 焦点/过扫描/性能矩阵；云盘/媒体服务器/IPTV API 稳定性；跨设备 handoff 无公开 API；DLNA server/遥控安全；多用户/访客；HDS 移除/许可；字体/字幕版权；AI 翻译端侧模型。

---

## 17. Review 记录（文档级复核）

> 说明：独立审核记录见 `docs/REVIEWS.md`，红队复核见 `docs/REVIEWS_REDTEAM_v1.md`；本节是架构师对本文及所依据研究文档的**文档级复核**，不替代上述独立 review，也不替代 93 的安全渗透/真机验收。复核采用三轮：结构/API 准确性；状态机/一致性/完备性；安全/产品/红队抽查。发现按 P0（阻断）/P1（必须修）/P2（优化）记录；本文已修复可修项，残余项进入 §16。

### 17.1 复核方法

1. **结构检查**：逐项对照任务要求的 12 个主题（§1..§14 + ADR + 模块目录），并用脚本检查标题/表格/禁语。
2. **API 抽查**：对本机 SDK 26.0.0.105 的 `@ohos.multimedia.media.d.ts`、`@ohos.multimedia.avsession.d.ts`、`@ohos.PiPWindow.d.ts`、`xcomponent.d.ts`、`@ohos.resourceschedule.backgroundTaskManager.d.ts`、`@ohos.security.asset.d.ts`、`@ohos.data.preferences.d.ts` 与 native `native_avsource.h`、`native_avdemuxer.h`、`native_avcodec_videodecoder.h`、`native_audiorenderer.h` 逐符号抽查。
3. **交叉一致性**：README 基线 vs 01..13 vs 90..94 的数值/状态/术语；以 92 三级预算、90 token、91 门控、93 INV 为准。
4. **红队**：随机抽取 30 个架构问题，要求本文能在 1 分钟内给出 API/状态机/失败路径/验收；不能回答的进入 §16。
5. **安全/合规**：代理/DLNA/SMB/凭据/日志/明文/LGPL/SBOM/16KB 逐项检查。
6. **产品/claims**：检查“全格式/全特效/性能极致/保证支持”等禁语；确认 C/D 项均带条件/未验收。

### 17.2 第一轮：API 与事实复核

**已核实的 SDK 事实（节选）**：

| 事实 | 证据（本机 SDK 26.0.0.105） | 本文落点 |
|---|---|---|
| `AVPlayerState = idle/initialized/prepared/playing/paused/completed/stopped/released/error` | `@ohos.multimedia.media.d.ts` L1935 | §3.2 |
| `createMediaSourceWithUrl(url, headers?)` @12 | 同上 L185 | §3.5/§9.3 |
| `MediaSourceLoader` @18；`setMediaResourceLoaderDelegate` | 同上 L4354/L4589 | §3.5/§9.3 |
| `setMediaSource(src, strategy?)` @12 | 同上 L2469 | §3.4 |
| `seek(-1, SEEK_CONTINUOUS)` 结束连续 seek | 同上 L2340-2341/L7713 | §7.5 |
| `isSeekContinuousSupported()` @18 | 同上 L2649-2654 | §7.5 |
| `setPlaybackRate(number)` @20 | 同上 L3133 | §3.5/§7.2 |
| `selectTrack(index, mode?)` @12 | 同上 L2424 | §7.6 |
| `getCurrentTrack(trackType)` @26 | 同上 L2454 | §3.5 |
| `addSubtitleFromFd` @12 | 同上 L2511 | §8.5 |
| `AVMediaDescription.mediaUri` 类型为可选，但 `start()` 注释要求必填 | `@ohos.multimedia.avsession.d.ts` L3305/L1878 | §6.7 |
| `getAVCastController()` | 同上 L755/L767 | §6.7 |
| `PiPController.startPiP/stopPiP`、`stateChange`、`controlEvent`、`handleId`/`navigationId` | `@ohos.PiPWindow.d.ts` L824/L836/L975/L1024/L135/L152 | §6.6 |
| `XComponentController.setXComponentSurfaceRect`、`onSurfaceCreated/Destroyed` | `xcomponent.d.ts` L212/L263/L289 | §6.3/§6.4 |
| `ContinuousTaskRequest`、`startBackgroundRunning(context, request)` | `@ohos.resourceschedule.backgroundTaskManager.d.ts` L70/L807 | §7.8 |
| `asset.add/query`、`DEVICE_UNLOCKED`、`IS_PERSISTENT` | `@ohos.security.asset.d.ts` L58/L363/L516/L896 | §10.4 |
| `OH_AudioRenderer_GetAudioTimestampInfo` | `ohaudio/native_audiorenderer.h` L575 | §7.1 |
| `OH_VideoDecoder_RenderOutputBufferAtTime` | `native_avcodec_videodecoder.h` L455 | §4.4/§7.1 |
| `OH_AVSource_CreateWithDataSourceExt` @20 | `native_avsource.h` L94 | §2.3/§4.2 |

**本轮修正/收敛**：

| # | 发现 | 级别 | 处理 |
|---|---|---|---|
| API-01 | `mediaUri` 类型标注为可选，容易被写成“可空”；但 `AVCastController.start()` 注释明确要求 mediaUri，否则失败 | P1 | §6.7 明确“start 必填，prepare 可仅元数据” |
| API-02 | `setPlaybackRate` 的 4x 能力容易与 `setSpeed` 混淆（枚举无 4x） | P1 | §3.5/§7.2 明确 4x 必须 `setPlaybackRate`；API24 及以下上限 4.0 |
| API-03 | `getCurrentTrack` @26，API20 不可用 | P2 | §3.5/§7.6 标出替代路径 |
| API-04 | `addSubtitleFromFd` 必须在 `fdSrc` 后、`prepare/play` 前；播放中换字幕需 reset | P1 | §8.5 明确；M1 主路径改为 ArkTS 自有引擎 |
| API-05 | `surfaceId` 首次仅 initialized；之后仅 prepared/playing/paused/completed/stopped 可更新 | P1 | §6.3 明确状态约束 |
| API-06 | `SetBufferHold` 不是清残帧 API | P1 | §7.5 明确其语义，残帧用 blackout/generation |
| API-07 | `createMediaSourceWithFd/DataSource` 与播放列表 API 为 @26，M1 不可用 | P1 | §2.9/§3.5 明确；M1 用 fd/url/dataSrc + reset |
| API-08 | 后台 API20 单连续任务/API21+ 多任务（SDK 注释不完整，待真机/文档复核；仅作设计假设，不对外承诺）；视频 session 后台默认关闭，@24 才有开关 | P1 | §7.8 明确；不承诺 API20–23 视频后台 |
| API-09 | PiP `pin` 时机：应在 STARTED 后（或 ABOUT_TO_START）建立；重复 create/start 报 1300015 | P2 | §6.6 状态机明确 |
| API-10 | HLS headers 不保证透传子请求 | P1 | §9.4 明确抓包/loader/URL 签名 |
| API-11 | DASH 直播不支持是硬边界；动态 MPD 必须拒绝 | P1 | §2.4/§9.5 明确 |
| API-12 | WebDAV `customMethod` @23，API20 floor 不可用 | P1 | §9.7 明确 libcurl 基线 |
| API-13 | 16KB 页：本机 SDK STL/平台库 LOAD Align 0x1000，不能假设已适配 | P1 | §12.8 明确自建 16KB/`c++_static` |
| API-14 | FFmpeg `--disable-network` 与 RTSP/RTMP 冲突 | P0 | §5.2–5.6/ADR-006/§16 R-01（已关闭） |

### 17.3 第二轮：状态机与一致性复核

| 检查 | 结果 | 证据/修正 |
|---|---|---|
| 单活动引擎/单音频目标 | 通过 | A-INV-01/02；§6.9 |
| EngineRouter 迁移闭环（Idle..Released） | 通过 | §2.5；所有失败路径有 Failed/Recovering |
| AVPlayer 状态迁移与 SDK 注释一致 | 通过 | §3.2；completed→play 重播已标产品拦截 |
| SurfaceLease 状态闭环（free..released） | 通过 | §6.2；lost 只能 rebind/新 surface 恢复 |
| 时钟状态迁移闭环（IDLE..PAUSED） | 通过 | §7.2；所有重锁事件有出口 |
| seek/切轨原子性 | 通过 | §7.5/§7.6；generation + 回滚 |
| 后台/前台/取消 | 通过 | §7.8；任务取消→暂停保存 |
| 错误分类/重试/回退 | 通过 | §7.9；RETRY/FALLBACK/USER_ACTION/FATAL |
| 字幕状态 Off/Loading/Ready/Error | 通过 | §8.2；切换失败保留旧轨 |
| 来源适配状态机 | 通过 | §9.12；鉴权/重连/关闭闭环 |
| 数据迁移/备份 | 通过 | §10.6；失败恢复旧库 |
| 播放态视觉降级 | 通过 | §11.4；EffectLevel OFF |
| 跨文档数值一致 | 有冲突已收敛 | 首帧/seek/PSS 以 92 三级预算为准；本文只引用 target/guardrail/fail |
| 跨文档术语一致 | 通过 | Engine A/B/C、SurfaceLease、PlaybackClock、generation/epoch 统一 |
| 与 00 inventory ID 对齐 | 通过 | 附录 A 映射；未新增 ID |

**本轮发现并修复的一致性问题**：

| # | 问题 | 级别 | 处理 |
|---|---|---|---|
| CON-01 | 早期把“mini/full 两个 lease”写成默认；与 G-24 的单根 Surface/单 lease 冲突 | P1 | §6.1/§6.4 明确同一 lease，只改 mode/rect |
| CON-02 | 早期把 Surface 恢复写成“重建 player”；与 K-13 冲突 | P1 | §6.5 明确只有系统 stop 才重建 player |
| CON-03 | 早期把投屏写成“释放 AVSession”；与 C-05 冲突 | P1 | §6.7/§6.9 明确只改输出目标，不重建 session |
| CON-04 | 早期把字幕 overlay 写成 Surface 一部分；与 05 D7 冲突 | P1 | §8.1/§8.4 明确 UI 层，不绑 SurfaceLease |
| CON-05 | 早期把搜索下载字幕当 M1；与 S-15 P1/M2 冲突 | P2 | §8.9 标 M2/M3 |
| CON-06 | 早期把 HDS 写成默认路径；与 91/10 冲突 | P1 | §11.3/§14.5 明确可选/门控/标准回退 |
| CON-07 | 早期把 “16KB 已适配” 写成事实；与 12 实测冲突 | P1 | §12.8 改为逐设备验证 + 16KB 重建 |
| CON-08 | 早期把 RTSP 写进 M2 无条件承诺；与 R-01 冲突 | P0 | §5.4/§16 改为 M3；ADR-006 已裁决 |
| CON-09 | 早期把多实例同时播放当 M1；与单 AVSession 冲突 | P1 | A-INV-01/§1.4/§6.9；C-18 只读/后置 |
| CON-10 | 早期把“无音频”当静音即可；与 AudioClock 状态机冲突 | P1 | §7.2 LOCKED_STEADY；音频失败仍保视频 |

### 17.4 第三轮：安全/合规复核

| 检查 | 结果 | 备注 |
|---|---|---|
| 权限最小化 | 通过 | §12.2；不申请 READ_IMAGEVIDEO/READ_AUDIO；STORE_PERSISTENT_DATA 默认不声明 |
| 凭据 | 通过 | §10.4；Asset only；默认非持久；日志脱敏 |
| 明文/TLS | 通过 | §12.4；默认拒绝；LAN 例外二次 allowlist；不提供忽略证书 |
| LAN 代理 | 通过（设计） | §9.10；token/TTL/allowlist/DNS pin/Range/并发/停服；D 未验收 |
| DLNA | 通过（设计） | §9.9；禁 DTD/实体；LOCATION 私网；SSDP 限速；D 未验收 |
| SMB | 通过（设计） | §9.8；SMB2/3、signing、seal、禁弱协议；D 未验收 |
| 深链/分享 | 通过（设计） | §9.2/§12.5；白名单/确认/拒绝 file://；D 未验收 |
| LGPL/SBOM/CVE | 通过（设计） | §12.6；四件套/扫描/阻断；重链接法律结论待定 |
| 16KB/ABI/懒加载 | 通过（设计） | §12.8；构建门禁；真机 D 未验收 |
| 个人使用边界 | 通过 | §1.5/§12.10；未来上架增量要求 |
| 残余风险 | 已登记 | §16；R-01/R-05/R-06/R-07/R-08 为 P0 |

**安全复核发现**：

| # | 发现 | 级别 | 处理 |
|---|---|---|---|
| SECR-01 | 代理 token 放 path 可能进接收端日志；必须有 TTL/轮换/限速 | P1 | §9.10 明确；残余风险接受 |
| SECR-02 | HLS 投屏清单重写可能遗漏 key/绝对 URL | P1 | §9.10 明确全量重写 + 测试；M2 只 HLS best-effort |
| SECR-03 | `STORE_PERSISTENT_DATA` 语义是“卸载后保留”，与“记住密码”不同 | P1 | §10.4 明确两个概念；默认不设置 |
| SECR-04 | AVPlayer 无自定义 CA/pinning | P1 | §9.3/§12.4 走 loader/代理；R-21 |
| SECR-05 | 16KB/签名/LGPL 重链接是发布阻断风险 | P0 | §12.6/§12.8/§16 |
| SECR-06 | XML 解析器默认 DTD 行为未知 | P1 | §9.9/§16 R-18；预扫描拒绝 |

### 17.5 第四轮：产品/claims/红队抽查

**产品对照**（OPlayer/MX/VLC/nPlayer/Infuse/Kodi/PotPlayer）：

| 能力 | 本文覆盖 | 不承诺/边界 |
|---|---|---|
| 本地/网络播放 | A + B/C 规划 | 全格式/全设备硬解不承诺 |
| 手势/OSD/锁 | G-01..G-20 引用 | TV 手势/单手不做 M1 |
| 字幕 | ArkTS + libass/PGS 分层 | PiP/投屏字幕不承诺；DASH 内置+外挂不共存 |
| 投屏/后台/PiP | AVSession/AVCast/PiP 状态机 | 投屏字幕不上屏；不转码；DRM 不投 |
| 媒体库/海报墙 | RDB + 缩略图缓存 | 1 万条性能 D 未验收 |
| 隐私/安全 | Asset/日志/代理/DLNA/SMB | 元数据锁不等于加密 |
| 多窗口/折叠 | 保活+重排 | 多实例同时播放不做 M1 |
| 视觉/动效 | 分层/门控/降级 | HDS/材质 C；播放态无重特效 |

**红队 30 问抽查**（每题给出落点；不能回答的进入 §16）：

1. DRM 片源会回退 B/C 吗？不会，A-INV-10/§2.4。
2. 投屏本地文件如何到电视？LAN HTTP 代理 + `mediaUri`，§6.7/§9.10。
3. 旧 Surface 回调怎么处理？epoch 丢弃，§6.2/§6.5。
4. 无音频时时钟怎么走？LOCKED_STEADY，§7.2。
5. 快速拖动如何不排队爆炸？连续 seek + generation 覆盖，§7.5。
6. PlayPiP 中字幕会显示吗？M1 不承诺，§8.9。
7. AVPlayer 4x 怎么设？`setPlaybackRate(4.0)`，§3.5。
8. 后台视频默认能播吗？video session 默认关闭；API24+ 才可开关，§7.8。
9. 多窗口会重建播放器吗？不会，只重排/Surface 恢复，§6.8。
10. HDS 在 API20 一定可用吗？不，门控+标准回退，§11.3。
11. 播放态能用 blur 吗？不能，EffectLevel OFF，§11.4。
12. SMB 播放走哪？C，或 A 经本地回环 listener（仅 127.0.0.1）/投屏 LAN 代理，§9.8。
13. WebDAV API20 的 PROPFIND？native libcurl，§9.7。
14. 凭据存哪？Asset Store，§10.4。
15. 升级会丢媒体库吗？迁移+备份+恢复，§10.6。
16. 错误重试几次？3 次退避 + 回退 1 次，§7.9。
17. PiP 控制面板限制？一个互斥控制组、≤3 控件，§6.6。
18. DLNA LOCATION 能指向公网吗？不能，§9.9。
19. 字幕是系统还是自研？M1 ArkTS 自有；系统仅内封回退，§8.1。
20. Engine B 能播什么？以 `OH_AVSource` 实际能力为准，§4.1。
21. HDR Vivid 能走 Native 吗？不能，§2.1/§2.4。
22. 投屏时本地会双声吗？不会，先 pause + 释放 lease，§6.7。
23. 代理结束会停吗？会，状态机/结束即停，§9.10。
24. 明文 HTTP 能直接播吗？远程默认拒绝；LAN 例外二次校验，§12.4。
25. 16KB 页已适配吗？未证明；逐设备验证+16KB 重建，§12.8。
26. LGPL 重链接怎么满足？四件套+法务方案，§12.6。
27. 队列/切集是无缝的吗？M1 不是；API26 playlist 才可选，§2.9/§3.5。
28. 逐帧精确吗？`SEEK_CLOSEST` 近似；硬解精度待验证，§7.5。
29. 低端设备会降画质吗？按固定顺序降级，不改片源，§11.4。
30. 没真机能宣称达标吗？不能；D/C 未验收，A-INV-17/§1.2。

**红队发现的文档问题**：

| # | 问题 | 级别 | 处理 |
|---|---|---|---|
| AR-01 | 早期把“Engine B 价值”写成确定结论 | P1 | §4.1 改为以探测为准；R-02 |
| AR-02 | 早期把“投屏 HLS/DASH 全支持”写得太满 | P1 | §6.7/§9.10 只承诺渐进 MP4/TS + HLS best-effort |
| AR-03 | 早期把“字幕随 PiP/投屏”当默认 | P1 | §8.9 明确不承诺 |
| AR-04 | 早期把“16KB 已支持”当事实 | P1 | §12.8 纠正 |
| AR-05 | 早期把“HDS 默认开启”当设计 | P1 | §11.3 门控/默认关 |
| AR-06 | 早期把“多实例播放”当 M1 | P1 | §1.4/§6.9；C-18 只读/后置 |
| AR-07 | 早期把“错误自动重试”写成无限 | P1 | §7.9 上限 3 次/回退 1 次 |
| AR-08 | 早期把“无真机性能”写成达标 | P0 | §1.2/§17.6 全部标未验收 |

### 17.6 残余风险与结论

**复核统计**：

| 轮次 | 检查项 | 发现 | 已修/已收敛 | 残余 |
|---|---:|---:|---:|---:|
| API/事实 | 20+ 符号 | 14（API-01..API-14） | 14 | 0（事实待真机的转入 §16） |
| 状态机/一致性 | 15 项 | 10（CON-01..CON-10） | 10 | 0 |
| 安全/合规 | 11 项 | 6（SECR-01..SECR-06） | 6 | 0 |
| 红队 | 30 问 | 8（AR-01..AR-08） | 8 | 0 |
| 架构级未决 | — | 4 组 P0（R-05/R-06/R-07/R-08；R-01 已由 ADR-006 关闭） | 0 | 4，已登记 §16 |

**文档级阻断项**：0。本文所有状态机有闭环，所有 API 结论标注了 @since/门控/待验证；未把 D/C 写成“已支持”。

**架构级未决 P0（必须在实现/里程碑前关闭）**：

1. R-05 无真机导致的 D/C 证据缺口（M1.5/M2/M1-A 不能签收）。
2. R-06 Linux SDK 26 / R-07 16KB / R-08 LGPL 重链接（构建/合规可行性）。
3. 证据门禁 G-E1..G-E9、G-T1..G-T10 仍 OPEN 的项（见 `docs/GATES.md`）。

**独立 review 状态**：`docs/REVIEWS.md`（独立审核）与 `docs/REVIEWS_REDTEAM_v1.md`（红队）已执行；本文文档级 P0/P1 已修复，待人类签字/新红队复核。复核维度：

1. 技术准确性：抽查 30 个 API/@since/权限/设备限制（重点 K-12/K-19/K-20/K-23/C-08/C-09/V-10/V-11）。
2. 完备性：用 00 inventory 对照 215 个 ID，确认每个 P0/P1 有架构落点。
3. 动效/视觉：90/91 的 token/门控/播放态禁用是否与本文 §11 一致。
4. 安全/合规：93 INV/SEC/RT 与本文 §12 的映射；代理/DLNA/SMB/凭据/许可证。
5. 产品：28 组 P0 边界是否过宽；M2/M3 现实性；claims 是否收敛。
6. 红队：随机 30 个功能要证据/API/验收；不能回答即打回。

**结论**：本文可作为实现前的架构基线；在文档级 P0/P1 清零、证据门禁（GATES）关闭、独立复核通过前，不得把本文当作“实现已完成”或“能力已验收”的依据。所有 D/C 项仍为“未验收”。

---

## 附录 A：功能 ID → 架构落点

| 域 | ID | 架构章节 |
|---|---|---|
| 01 播放内核 | K-01..K-17 | §2（Router/能力/回退）、§3（A）、§4（B）、§5（C）、§6（Surface）、§7（时钟/seek/切轨/后台/错误） |
| 02 格式/编码/HDR | K-18..K-29 | §2.1/§2.7（矩阵/探测/降级）、§5.6（构建） |
| 03 渲染/同步 | K-30..K-35 | §4.4（帧调度）、§7.2–7.4（时钟/漂移）、§11.4（视觉边界） |
| 04 音频 | A-01..A-14 | §4.5（B/C 音频）、§7.7（焦点/路由）、§7.8（后台） |
| 05 字幕 | S-01..S-17 | §8 |
| 06 播放 UI/手势 | P-01..P-18、G-01..G-20 | §3.3（UI 状态）、§7.5（seek UI）、§11（动效/OSD） |
| 07 媒体库/文件 | L-01..L-21 | §9.2（Picker/沙箱）、§10（数据/缩略图） |
| 08 网络来源 | N-01..N-18 | §2.3–2.4（探测/路由）、§9.3–9.9 |
| 09 投屏/后台/PiP | C-01..C-16 | §6.6–6.9、§7.7–7.8、§9.10 |
| 10 应用外壳/自适应 | G-21..G-27、C-17..C-18 | §6.4/§6.8、§14（模块） |
| 11 安全/隐私/权限 | X-01..X-12 | §10.4、§12 |
| 12 构建/Native | K-36..K-40 | §5.6、§12.6–12.9、§14.3 |
| 13 测试/无障碍/i18n | T-01..T-10 | §11.6、§14.7、§17 |
| 90 动效 | V-01..V-08 | §11.1–11.5 |
| 91 视觉 | V-09..V-13 | §11.1–11.6 |
| 92 性能 | T-11..T-13 | §1.2、§11.5、§16 |
| 93 威胁模型 | X-13..X-14 | §12.1/§12.5、§17.4 |
| 94 测试矩阵 | T-14..T-15 | §7.10、§14.7、§17 |

## 附录 B：关键 API 速查（实现前以本机 SDK 为准）

| 用途 | API | @since | 备注 |
|---|---|---|---|
| 播放器 | `media.createAVPlayer()` | 9 | 单实例/会话 |
| 设源 | `url`/`fdSrc`/`dataSrc` | 9/9/10 | 本地只 FD |
| MediaSource | `createMediaSourceWithUrl`/`setMediaSource` | 12 | headers/Range |
| Loader | `MediaSourceLoader`/`setMediaResourceLoaderDelegate` | 18 | 背压/取消 |
| 控制 | `prepare/play/pause/stop/reset/release` | 9 | 状态白名单 |
| seek | `seek(ms,mode)`/`isSeekContinuousSupported` | 9/18 | 连续模式结束 `seek(-1)` |
| 倍速 | `setPlaybackRate`/`setSpeed` | 20/9 | 4x 用前者 |
| 位置 | `getPlaybackPosition`/`getCurrentPresentationTimestamp` | 18/23 | ms/µs |
| 统计 | `getPlaybackStatisticMetrics` | 23 | API20 无 |
| 轨道 | `getTrackDescription/selectTrack` | 9/12 | 字幕 `track_type==2` |
| 字幕 | `addSubtitleFromFd/Url`/`on('subtitleUpdate')` | 12 | 播放前；仅 SRT/VTT |
| Surface | `getXComponentSurfaceId`/`setXComponentSurfaceRect`/`onSurfaceDestroyed` | 9/12/12 | px；epoch |
| AVSession | `createAVSession`/`setAVMetadata`/`setAVQueueItems`/`activate` | 10 | 单 Ability 单 Session |
| 投屏 | `AVCastPicker`/`AVCastPickerHelper`/`getAVCastController`/`AVMediaDescription.mediaUri` | 10/14/10/10 | start 必填 mediaUri |
| PiP | `isPiPEnabled/create/startPiP/stopPiP/stateChange/controlEvent` | 11/11/11/11/11/12 | 设备限制 |
| 后台 | `startBackgroundRunning`/`ContinuousTaskRequest` | 9/21 | AUDIO_PLAYBACK；API20 单任务（SDK 注释不完整，待复核） |
| 音频焦点 | `audioInterruptMode`/`on('audioInterrupt')` | 9/9 | 首次 play 前设置 |
| 音频时钟 | `OH_AudioRenderer_GetAudioTimestampInfo` | 15 | Native |
| 视频解码 | `OH_VideoDecoder_SetSurface/RenderOutputBufferAtTime` | 9/12 | Surface 模式 |
| 源 | `OH_AVSource_CreateWithFD/URI/DataSourceExt` | 10/10/20 | URI 仅 HTTP progressive |
| 解封装 | `OH_AVDemuxer_*` | 10/11 | PTS/seek/flush |
| 数据 | `relationalStore`/`preferences`/`asset` | 9/9/11 | RDB/S2；Asset |
| 日志 | `hilog` `%{private}` | 7 | 默认 private |
| 明文 | `networkSecurity.isCleartextPermitted`/5411012 | 18/23 | API20 需应用拦截 |
| 视觉 | `hdsEffect`/`hdsMaterial`/`uiMaterial` | 20/23/26 | 门控/播放态 OFF |

## 附录 C：状态机索引

| 状态机 | 章节 | 状态数 | 关键不变量 |
|---|---|---|---|
| EngineRouter | §2.5 | 8 | 单 Active；回退 ≤1；generation |
| AVPlayer | §3.2 | 9 | 状态白名单；completed→play 重播 |
| PlayerSession | §3.3 | 10 | 命令幂等；首帧/错误账本 |
| Engine B 管线 | §4.2–4.6 | — | 队列有界；flush/generation |
| Engine C 管线 | §5.3–5.5 | — | 重连上限；AVIO 可取消 |
| SurfaceLease | §6.2 | 5 | epoch 单调；pin 成对；release 幂等 |
| PiP | §6.6 | 7 | 与 cast 互斥；lease pin；控制组互斥 |
| Cast | §6.7 | 8 | 本地 pause；mediaUri；代理停服 |
| 呈现 | §6.9 | 7 | 单音频目标；单 AVSession |
| PlaybackClock | §7.2 | 10 | AudioClock 主；重锁 epoch |
| SeekController | §7.5 | 5 | in-flight 1；generation；wasPlaying |
| TrackTransaction | §7.6 | 3（开始/应用/回滚） | 顺序；失败回滚；不重建视频解码器 |
| 音频焦点 | §7.7 | 4 | userPaused；FORCE 不重复 pause |
| 后台 | §7.8 | 6 | AVSession 先于任务；任务取消保存 |
| ErrorRecovery | §7.9 | 5 | 重试 3/回退 1；不循环 |
| Subtitle | §8.2 | 4 | 先新后旧；失败保留旧轨 |
| SourceAdapter | §9.12 | 8 | 鉴权/重连/关闭幂等 |
| 代理 | §9.10 | 5 | 绑定 LAN IP；token；结束即停 |
| EffectPolicy | §11.4 | 3 | 播放态 OFF；降级顺序 |

---

**文档结束。**

> 变更记录：
> | 日期 | 版本 | 变更 |
> |---|---|---|
> | 2026-11-10 | v1.0 | 初稿：12 项必含内容 + ADR 候选 + 模块目录 + 三轮文档级复核（API/状态机/安全/红队）；所有 D/C 项标未验收；P0 未决项 R-01/R-05/R-06/R-07/R-08 已登记 |
> | 2026-11-10 | v1.1 | 按 REVIEWS_REDTEAM_v1 修复：M1.5/M2/M3 范围统一（M2 只 Engine B + Engine C SMB；RTSP/RTMP/FTP/SFTP M3）；libsmb2 6.3 改为“宣称修复、覆盖未验证、SMB 禁用直到 G-E2”；ADR 统一引用 DECISIONS ADR-001..011、旧候选编号退役；R-01 标记已由 ADR-006 关闭；代理路径统一为 `/s/<token>/<assetId>/<sanitized-name>`、投屏/LAN/回环 listener 拆分；性能阈值统一引 92 §3.3/§5/§6；媒体库 schema 引 ADR-011 |
