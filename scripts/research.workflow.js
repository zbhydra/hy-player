export const meta = {
  name: 'hyplayer-phase-r-research',
  description: 'HarmonyOS 播放器全功能实现、API、最佳实践、动效/特效逐项调研，并完成多轮独立 review',
  phases: [
    { title: 'Inventory', detail: '功能总表与统一模板' },
    { title: 'Domain Research', detail: '13 个领域逐功能调研' },
    { title: 'Cross-cutting', detail: '动效/视觉/性能/安全/测试专题' },
    { title: 'Synthesis', detail: 'ROADMAP 与 ARCHITECTURE 合成' },
    { title: 'Audit', detail: '技术/完备/动效/安全/产品五类 review' },
    { title: 'Revision', detail: '按 P0/P1 修订并复核' },
  ],
}

const ROOT = 'E:/work/project/hy-player'
const DOCS = ROOT + '/docs'
const RESEARCH = DOCS + '/research'
const SDK = 'E:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony'
const HMS = 'E:/Program Files/Huawei/DevEco Studio/sdk/default/hms'

const SUMMARY_SCHEMA = {
  type: 'object',
  properties: {
    docPath: { type: 'string' },
    featureCount: { type: 'number' },
    p0Risks: { type: 'array', items: { type: 'string' } },
    unresolved: { type: 'array', items: { type: 'string' } },
    notes: { type: 'string' },
  },
  required: ['docPath', 'featureCount', 'p0Risks', 'unresolved', 'notes'],
}

const FINDINGS_SCHEMA = {
  type: 'object',
  properties: {
    findings: {
      type: 'array',
      items: {
        type: 'object',
        properties: {
          severity: { type: 'string', enum: ['P0', 'P1', 'P2'] },
          doc: { type: 'string' },
          feature: { type: 'string' },
          issue: { type: 'string' },
          evidence: { type: 'string' },
          fix: { type: 'string' },
        },
        required: ['severity', 'doc', 'feature', 'issue', 'evidence', 'fix'],
      },
    },
  },
  required: ['findings'],
}

const VERDICT_SCHEMA = {
  type: 'object',
  properties: {
    p0Count: { type: 'number' },
    p1Count: { type: 'number' },
    remaining: { type: 'array', items: { type: 'string' } },
    verdict: { type: 'string', enum: ['PASS', 'FAIL'] },
  },
  required: ['p0Count', 'p1Count', 'remaining', 'verdict'],
}

const COMMON = `
项目: HyPlayer / 鸿影播放器，HarmonyOS 6.0+（compatibleSdkVersion 20，targetSdkVersion 26），个人使用/内部测试，暂不上架。
架构基线（已通过两轮审核）:
- Engine A = AVPlayer 默认，覆盖 HLS/DASH/HTTP-FLV、MP4/MKV/TS、DRM、HDR Vivid、PiP/投屏/后台。
- Engine B = SystemNative（AVDemuxer + OHCodec），只补 AVPlayer 不支持的本地/HTTP 传统容器，M2。
- Engine C = NetworkNative（FFmpeg demux/自定义 AVIO + OHCodec），负责 SMB/RTSP/RTMP，M2/M3。
- 不做单体 NativeEngine；AVS3/GLES 后处理/RTMP 默认 P2；硬解直连 OHCodec，FFmpeg 只做 demux/协议/软解兜底。
- SurfaceLease 替代单例 Surface；DRM/HDR Vivid 强制 AVPlayer；投屏必须 mediaUri + LAN 代理；媒体库只用 Picker/沙箱复制。
- 无真机：性能/硬解/HDR/投屏/SMB 吞吐标“未验收”；模拟器只做 1080p30 H.264 软解功能验证。
- 验收等级: E=模拟器可验收，D=需真机，C=能力依赖。
- 必须遵守 docs/research/README.md 的模板、权限/API/@since/设备限制、安全与许可证要求。
`

const SEED = `
功能种子（需在 inventory 中展开为具体 ID，不要只保留这些标题）:
P0/M1: 播放内核与格式矩阵；硬解优先/软解回退/失败诊断；A/V 同步与 seek/起播/暂停/恢复；手势/触摸锁/边缘防误触/屏幕锁定；画面比例/裁剪/旋转/缩放/安全区/方向锁；倍速 0.25-4x/音调/长按/记忆；A-B/逐帧/章节；单手/无障碍布局；断点续播/完成行为（询问/连播/循环/停住/退出）；播放列表/队列 CRUD/排序/多选/去重/搜索；媒体库基础（导入/历史/继续/搜索/排序/隐私排除）；媒体信息面板；字幕工作流（SRT/VTT/ASS/SSA/基础/SMI/SUB best-effort/编码/自动匹配/延迟/样式/防重叠/记忆）；双字幕/音轨/字幕轨；AVSession/通知/锁屏/耳机/音频焦点；后台/PiP/息屏音频；睡眠定时/保持亮屏；分享/导出；首次启动/权限引导/隐私；空态/错误态/重试/诊断；无障碍；i18n 简中/繁中/英；主题深/浅/系统/AMOLED/动效分级；手机/平板/折叠/多窗口基础；隐私锁基础；性能预算/设备分级/自动降级；HTTP/HTTPS/HLS/DASH 能力探测 + URL 历史/headers；HDR10/HLG/10bit/4K60/帧率/AV1 能力探测与回退。
P1/M2: SMB/WebDAV/DLNA 浏览与播放；投屏（mediaUri+LAN 代理，实验）；PGS/VobSub/TTML；完整 ASS/libass/字体；EQ/音频延迟/音量增强/夜间模式/EAC3 直通实验；海报墙/TMDB/NFO；跳过片头片尾；WiFi 传输；下载/离线；隐私锁完整/儿童锁；平板/折叠完整；截图/书签/M3U/PLS；拖动预览；字幕搜索/下载；FTP/SFTP/NFS/RTSP/RTMP；HDR10+/DV 选择性；外接显示/HDMI；备份/恢复；诊断/反馈。
P2/M3: TV；云盘；媒体服务器（Plex/Emby/Jellyfin）；跨设备续播/handoff；DLNA server/renderer；录制/GIF；360；IPTV/EPG；远程控制/网页遥控；音乐模式；ISO/BDMV；Trakt；弹幕；AI 字幕翻译。
Out: 3D、文档/压缩包、PVR、AI 超分、madVR、跨平台同步、8K、全 Dolby Vision Profile。
`

const DOMAINS = [
  {
    id: '01',
    file: '01-playback-engine.md',
    title: '播放内核与引擎路由',
    scope: `Engine A/B/C 职责边界；源探测（协议/容器/编码/DRM/HDR/size）；EngineRouter 状态机；AVPlayer 状态机/建源/切源/释放；SystemNative（AVDemuxer+OHCodec）与 NetworkNative（FFmpeg AVIO+OHCodec）调用链；SurfaceLease/SurfacePool；PlaybackClock；seek/切轨/后台/错误恢复；缓冲/队列/线程模型；能力探测 OH_AVCodec_GetCapability；错误码映射；性能门禁。`,
    hints: `重点读 ${SDK}/ets/api/@ohos.multimedia.media.d.ts、${SDK}/native/sysroot/usr/include/multimedia/player_framework/*、${SDK}/native/sysroot/usr/include/native_window/external_window.h。`,
  },
  {
    id: '02',
    file: '02-formats-codecs.md',
    title: '格式、容器、编码与 HDR',
    scope: `AVPlayer/OHCodec 支持的容器/编码/像素格式；H.264/H.265/VVC/VP9/AV1/MPEG2/4/VC1/WMV3/RV40/AVS3；8/10bit；HDR10/HLG/HDR Vivid/DV；音频 AAC/MP3/AC3/EAC3/DTS/TrueHD/FLAC/ALAC/APE/Opus/Vorbis/WMA/AudioVivid；硬解/软解能力矩阵；per-device 探测；不支持矩阵与降级；格式与协议组合；MP4 moov/faststart；能力探测代码骨架。`,
    hints: `重点读 native_avcodec_base.h、native_avcapability.h、media.d.ts 的格式/协议注释；查 AVCodec 支持格式官方表。`,
  },
  {
    id: '03',
    file: '03-video-render-sync.md',
    title: '视频渲染、音画同步与帧调度',
    scope: `OHNativeWindow direct surface 零拷贝；OH_NativeImage+GLES 仅 SDR/非 DRM/非 HDR 后处理；RenderOutputBufferAtTime 语义；DisplaySoloist/VSync/VRR/24p cadence；AudioClock（GetAudioTimestampInfo/GetLatency）；无音频/音频失败/直播/倍速/seek/路由切换/underrun 的时钟状态机；seek 残帧/Flush/SetBufferHold；HDR 元数据/CSC/tone mapping；性能预算与测量。`,
    hints: `重点读 native_avcodec_videodecoder.h、native_window/external_window.h、native_image/native_image.h、native_display_soloist/*、ohaudio/native_audiorenderer.h。`,
  },
  {
    id: '04',
    file: '04-audio.md',
    title: '音频管线、音轨与音效',
    scope: `OHAudio NORMAL/FAST、采样率/声道/PCM 格式、低延迟限制；音轨切换；AC3/EAC3/DTS/TrueHD/AudioVivid 解码与直通边界；倍速 0.25-4x 与 Sonic；EQ/延迟/音量增强/夜间模式/声道平衡；EAC3 直通实验；音频焦点/中断/来电/耳机；后台音频；音频延迟校准；AudioSuite 评估；音轨记忆。`,
    hints: `重点读 ohaudio/*、@ohos.multimedia.audio.d.ts、media.d.ts 的 AudioRendererInfo/audioInterrupt；查官方 OHAudio/低延迟文档。`,
  },
  {
    id: '05',
    file: '05-subtitles.md',
    title: '字幕系统',
    scope: `SRT/VTT/ASS/SSA/SMI/SUB/PGS/VobSub/TTML；编码识别（UTF-8/UTF-16/GBK/Big5/Shift-JIS/BOM）；外挂自动匹配；内嵌字幕轨；双字幕；防重叠/安全区/行数；样式（字体/字号/颜色/描边/阴影/背景/位置）；延迟/逐文件记忆；ASS 基础 vs libass 完整；字体子集/fontconfig/系统字体访问限制；PGS 位图渲染；字幕搜索/下载；性能（SRT<2ms、ASS basic<4ms、complex<8ms）；独立线程/位图缓存。`,
    hints: `重点读 media.d.ts 的 addSubtitleFromFd/Url/subtitleUpdate/TrackDescription；查 libass/fontconfig 在 OHOS 的可行性与许可证。`,
  },
  {
    id: '06',
    file: '06-player-ui-gestures.md',
    title: '播放器 UI、手势与交互',
    scope: `播放器布局/OSD/控制栏/进度条/缓冲/错误/加载；手势矩阵（单击/双击/横滑/竖滑/长按/捏合/边缘/锁）；触摸锁 vs 屏幕锁定；单手模式；平板/折叠/2in1 布局；TV 不承诺项；媒体信息/stats overlay；播放列表/选集；字幕/音轨/倍速/投屏/PiP 入口；无障碍（读屏/焦点/大字体/高对比/减少动效）；动效规格；手势冲突与误触；性能预算。`,
    hints: `重点读 component/xcomponent.d.ts、navigation.d.ts、gesture 相关组件；查 HarmonyOS 设计规范/播放器样例。`,
  },
  {
    id: '07',
    file: '07-media-library-files.md',
    title: '媒体库、文件与元数据',
    scope: `DocumentViewPicker/PhotoViewPicker/PhotoPickerComponent/AudioViewPicker；持久 URI 与沙箱复制；不申请 READ_IMAGEVIDEO/READ_AUDIO；扫描/增量/大目录；AVMetadataExtractor；缩略图/封面/海报墙；搜索/排序/筛选/多选；历史/收藏/继续观看；播放列表/队列/M3U/PLS；文件操作边界（scoped storage）；隐私目录排除；1 万条性能；缩略图缓存/LRU。`,
    hints: `重点读 @ohos.file.picker.d.ts、@ohos.file.photoAccessHelper.d.ts、@ohos.file.PhotoPickerComponent.d.ets、@ohos.fileshare.d.ts、media.d.ts 的 AVMetadataExtractor/AVImageGenerator。`,
  },
  {
    id: '08',
    file: '08-network-sources.md',
    title: '网络来源与协议',
    scope: `HTTP/HTTPS、HLS、DASH、HTTP-FLV；WebDAV（PROPFIND/207/XML/认证/headers/Range）；SMB（libsmb2/FFmpeg AVIO/MediaSourceLoader/代理）；FTP/SFTP/NFS；DLNA/UPnP 浏览（SSDP/SOAP/DIDL）；RTSP/RTMP；认证（Basic/Digest/Bearer/SMB/NTLM/Kerberos）；Range/seek/缓存/重连/超时；URL 历史/自定义 headers；局域网代理安全；1.2x 码率/丢包/抖动测试。`,
    hints: `重点读 @ohos.net.http.d.ts、@ohos.net.socket.d.ts、media.d.ts 的 createMediaSourceWithUrl/MediaSourceLoader；查 WebDAV/SMB/DLNA 官方/社区资料。`,
  },
  {
    id: '09',
    file: '09-cast-background-pip.md',
    title: '投屏、后台、画中画与多设备',
    scope: `AVSession 创建/元数据/播放状态/requireAbilityList；AVCastPicker/AVCastController；start 必须 mediaUri；本地/鉴权源走 LAN HTTP 代理；DLNA 渲染器 P2；后台连续任务（API20 单任务/API21+ 多任务）；音频焦点；PiP（phone/tablet/2in1，TV 不支持）；navigationId/handleId/stateChange/controlPanelActionEvent；SurfaceLease 与 PiP pin；多窗口/折叠；跨设备续播 P2；锁屏/耳机/媒体键；失败回滚。`,
    hints: `重点读 @ohos.multimedia.avsession.d.ts、@ohos.multimedia.avCastPicker.d.ets、@ohos.PiPWindow.d.ts、@ohos.resourceschedule.backgroundTaskManager.d.ts、@ohos.multimedia.audio.d.ts。`,
  },
  {
    id: '10',
    file: '10-app-shell-adaptive.md',
    title: '应用外壳、导航、自适应、状态与存储',
    scope: `Navigation/NavPathStack、HdsTabs/标准 Tabs、断点/栅格、平板/折叠/2in1、多窗口；迷你播放器/全屏/持久 Surface 宿主；状态管理 V2（@ComponentV2/@Local/@Param/@ObservedV2/@Trace）与 V1 互操作；RDB/preferences/Asset Store；Open With/分享/深链；主题/深浅色/AMOLED；设置页；启动优化；模块化/feature flag。`,
    hints: `重点读 component/navigation.d.ts、HdsTabs/UIDesignKit、@ohos.data.relationalStore、@ohos.data.preferences、@ohos.security.asset；查 HarmonyOS 状态管理 V2 最佳实践。`,
  },
  {
    id: '11',
    file: '11-security-privacy.md',
    title: '安全、隐私与权限',
    scope: `权限矩阵（INTERNET/GET_NETWORK_INFO/KEEP_BACKGROUND_RUNNING/FILE_ACCESS_PERSIST/STORE_PERSISTENT_DATA/READ_IMAGEVIDEO 不申请）；凭据 Asset Store；日志脱敏/Release/coredump；TLS/cleartext/network_config；局域网代理（SSRF/DNS pin/redirect/路径穿越/Range/并发/token/TTL/绑定网卡/自动停止）；DLNA XXE/LOCATION/SSDP 放大；URL scheme/深链；FFmpeg/libsmb2/libcurl CVE；LGPL/NOTICE/SBOM；个人使用与未来上架边界。`,
    hints: `重点读 PermissionDefinitions.json、@ohos.net.networkSecurity.d.ts、@ohos.fileshare.d.ts、@ohos.security.asset.d.ts；查 FFmpeg/libsmb2/libcurl 许可证/CVE。`,
  },
  {
    id: '12',
    file: '12-build-native.md',
    title: '构建、Native 与打包',
    scope: `WSL2/Docker Ubuntu + OHOS SDK；FFmpeg 8.1.3+/9.0.2 LGPL 配置（--disable-gpl/nonfree/network/openssl，libcurl 统一 TLS）；libsmb2 6.3+；libcurl pin；CMake/Ninja；arm64-v8a + x86_64；OHCodec 直连；SONAME/rpath/$ORIGIN；musl/libc++_shared；16KB 页验证；HAP 打包/签名/AGC；SBOM/构建记录/CI；懒加载 .so；strip/LTO/gc-sections。`,
    hints: `重点读 ${SDK}/native/build/cmake/ohos.toolchain.cmake、native/llvm、native/sysroot；查 FFmpeg OHOS 交叉编译、libsmb2/libcurl 构建。`,
  },
  {
    id: '13',
    file: '13-testing-accessibility-i18n.md',
    title: '测试、性能基准、无障碍与国际化',
    scope: `E/D/C 验收矩阵；设备矩阵（API20/23/26、Kirin/骁龙、60/120Hz、平板/折叠/2in1）；片源矩阵（MP4/HEVC 4K60 HDR10/AV1/VP9/VVC/MKV+ASS/PGS/AVI/WMV/RMVB/FLV/TS/AC3/DTS/TrueHD/AudioVivid/FLAC 24/192）；网络条件（1.2x/1% 丢包/50ms 抖动）；稳定性 8h/1000 seek/100 切轨；性能测量（Profiler/SmartPerf/hitrace/高速相机/功率计）；无障碍（读屏/焦点/大字体/高对比/减少动效）；i18n/RTL/文件名编码；claims matrix。`,
    hints: `查 HarmonyOS 测试/性能工具、无障碍指南；结合本机 DevEco Profiler/SmartPerf。`,
  },
]

const CROSS = [
  {
    id: '90',
    file: '90-motion-design-system.md',
    title: '动效设计系统',
    scope: `全局 motion token（fast/normal/expressive、springCurve 参数）；页面转场（Navigation/HdsNavigation/customNavContentTransition）；播放器 OSD 显隐；迷你→全屏共享元素/geometryTransition；手势 HUD（seek/亮度/音量/长按倍速）；加载/缓冲/错误；列表/卡片/海报墙；播放列表聚拢/拖拽；触觉/音效；减少动效/无障碍；播放态与浏览态动效分级；性能预算（GPU/CPU/掉帧）；API20/23/26 动效特性映射。`,
  },
  {
    id: '91',
    file: '91-visual-effects.md',
    title: '视觉设计与 HarmonyOS 特效',
    scope: `HarmonyOS 设计语言/空间美学/沉浸光感；HDS 组件（HdsTabs/HdsActionBar/HdsListItem/HdsNavigation）；hdsEffect 点光源/按压阴影/双边流光；HdsVisualComponent；hdsMaterial（API23）；uiMaterial.ImmersiveMaterial/systemMaterial（API26）；module metadata；blur/材质/阴影/渐变；深浅色/AMOLED；逐 API/设备降级（TV 仅 hdsEffect）；播放态禁用重效果；GPU 预算/低端设备；效果验收方法。`,
  },
  {
    id: '92',
    file: '92-performance.md',
    title: '性能工程与基准',
    scope: `性能预算（首帧/seek/CPU/GPU/内存/功耗/掉帧/AV drift/启动/包体）；AVPlayer vs Native 基准；零拷贝/线程/队列/背压；AudioClock/VSync/VRR；4K60/HDR；字幕/缩略图/媒体库并发；后处理成本；DevEco Profiler/SmartPerf/hitrace/hidumper；高速相机/功率计；E/D/C 证据；降级顺序；8h soak/1000 seek/100 切轨。`,
  },
  {
    id: '93',
    file: '93-security-threat-model.md',
    title: '安全威胁模型与测试',
    scope: `局域网代理（绑定/token/SSRF/DNS pin/redirect/路径穿越/Range/并发/生命周期）；DLNA（XXE/LOCATION/SSDP 放大/无认证）；投屏 token；凭据/日志/TLS/cleartext；URL scheme/深链；FFmpeg/libsmb2/libcurl CVE；SBOM；个人使用与内部分发边界；测试用例与残余风险。`,
  },
  {
    id: '94',
    file: '94-test-matrix.md',
    title: '测试矩阵与验收',
    scope: `设备/片源/网络矩阵；E/D/C 验收表；功能回归/错误注入/权限/重启/多窗口/折叠；稳定性 soak；性能证据；无障碍/i18n；claims matrix（不夸大）；自动化脚本/hdc/云端真机边界。`,
  },
]

function domainPrompt(d) {
  return `你是 HyPlayer Phase R 的「${d.title}」研究员。只写研究文档，不写业务代码，不修改其他文件。

${COMMON}
${SEED}

必读:
1. ${RESEARCH}/README.md（章程、模板、架构基线）
2. ${RESEARCH}/00-feature-inventory.md（功能 ID 总表；如尚未生成，先读 README 并自行覆盖本域全部功能）
3. 本机 SDK 与官方文档。${d.hints}

你的范围:
${d.scope}

产出:
- 写入 ${RESEARCH}/${d.file}
- 使用 README 第 4 节的固定模板；本域每个相关功能 ID 至少一个条目，禁止只写概览。
- 每个条目必须包含：实现方案（Engine A/B/C/ArkTS/Kit）、精确 API/头文件/@since/权限/设备限制/错误码、官方最佳实践、HarmonyOS 6.0/6.1/7 最新特性与降级、动效/视觉/触觉（无 UI 写 N/A）、失败/降级、性能预算、测试与验收、风险/Spike。
- 用 bash grep 核实本机 SDK；官方文档为第一优先级，社区文章标注来源；不确定写“待验证”。
- 时间盒约 15 分钟；先保证覆盖面和可执行性，再补细节。文档建议 300-800 行，禁止空话。
- 只写文档，不要写 TypeScript/C++ 实现。

返回 JSON summary: 文档路径、功能条目数、P0 风险、未解决项、备注。`
}

function crossPrompt(d) {
  return `你是 HyPlayer Phase R 的「${d.title}」研究员。只写研究文档，不写业务代码，不修改其他文件。

${COMMON}

必读:
- ${RESEARCH}/README.md
- ${RESEARCH}/00-feature-inventory.md
- ${RESEARCH}/01-playback-engine.md 至 ${RESEARCH}/13-testing-accessibility-i18n.md（如已生成；未生成则先读 README/相关域文档）
- 本机 SDK 与官方文档。

你的范围:
${d.scope}

产出:
- 写入 ${RESEARCH}/${d.file}
- 必须与 13 个域文档交叉引用，不得只写通用原则；每个结论要能落到功能 ID。
- 对动效/视觉文档：给出具体 token、曲线参数、时长、层级、blur/材质/光效、触觉/音效、API20/23/26 门控、设备降级、性能预算和验收方法。
- 对性能/安全/测试文档：给出可执行预算、测试用例、工具/命令、E/D/C 证据要求。
- 时间盒约 15 分钟；官方文档优先，不确定写“待验证”。

返回 JSON summary: 文档路径、覆盖域/功能数、P0 风险、未解决项、备注。`
}

phase('Inventory')
log('生成功能总表与统一模板')
const inventory = await agent(`你是 HyPlayer Phase R 的功能架构师。只写文档，不写业务代码。

${COMMON}
${SEED}

必读 ${RESEARCH}/README.md。

任务:
1. 写 ${RESEARCH}/00-feature-inventory.md。
2. 把种子展开成 150-220 个可执行功能 ID，按域分组（01-13 + 90-94），每个功能一行：
   | ID | 功能 | 优先级 | 目标里程碑 | 验收等级 E/D/C | 研究文档 | 依赖/备注 |
3. ID 规则：K=内核,P=播放控制,G=手势/UI,S=字幕,A=音频,L=媒体库,N=网络,C=投屏/多窗口,V=视觉/动效,X=安全/权限,T=测试/长尾。示例 K-01、P-03。
4. 必须覆盖 P0/P1/P2 和 Out；Out 也列出但标“不做”，防止遗漏。
5. 给出域映射与“M1 P0 28 项”对照表。
6. 不要写实现代码。官方 API 不确定的标“待验证”。
7. 返回 JSON summary（docPath/featureCount/P0 风险/未解决项/备注）。`, { label: 'inventory', phase: 'Inventory', agentType: 'general-purpose', schema: SUMMARY_SCHEMA })

phase('Domain Research')
log('并行调研 13 个领域')
const domainResults = await parallel(DOMAINS.map(d => () =>
  agent(domainPrompt(d), {
    label: `domain:${d.id}`,
    phase: 'Domain Research',
    agentType: 'general-purpose',
    schema: SUMMARY_SCHEMA,
  })
))

phase('Cross-cutting')
log('并行调研动效/视觉/性能/安全/测试')
const crossResults = await parallel(CROSS.map(d => () =>
  agent(crossPrompt(d), {
    label: `cross:${d.id}`,
    phase: 'Cross-cutting',
    agentType: 'general-purpose',
    schema: SUMMARY_SCHEMA,
  })
))

phase('Synthesis')
log('合成 ROADMAP 与 ARCHITECTURE')
const synthesis = await parallel([
  () => agent(`你是 HyPlayer 的产品/交付架构师。只写文档，不写业务代码。

必读:
- ${RESEARCH}/README.md
- ${RESEARCH}/00-feature-inventory.md
- ${RESEARCH}/01-*.md 至 ${RESEARCH}/13-*.md
- ${RESEARCH}/90-*.md 至 ${RESEARCH}/94-*.md

任务: 写 ${DOCS}/ROADMAP.md（唯一进度源）。
要求:
1. 产品定位/分发边界/性能目标/验收等级 E/D/C 说明。
2. 里程碑: M0 环境与骨架、M0.5 Spike、M1-C 功能预览、M1.5 真机性能验收、M1-A 可信播放器、M2 差异化、M3 长尾/生态；每个里程碑写 exit criteria 和依赖。
3. 完整功能总表：ID、功能、优先级、目标里程碑、验收等级、状态 [ ]、实现文档链接、备注。按域分组，覆盖 inventory 全部条目。
4. M1 P0 28 项单独列出，并标注 E/D/C；无真机项标“未验收”。
5. 性能门槛表（引用 92-performance.md），标注目标/实测/设备/证据状态。
6. 进度日志区（初始一条：Phase R 调研进行中）。
7. 风险登记区（引用 review 结论）。
8. 不夸大“全格式/全特效/性能极致”；用能力矩阵和 E/D/C。
只写文档。`, { label: 'roadmap', phase: 'Synthesis', agentType: 'general-purpose' }),

  () => agent(`你是 HyPlayer 的架构师。只写文档，不写业务代码。

必读:
- ${RESEARCH}/README.md
- ${RESEARCH}/00-feature-inventory.md
- ${RESEARCH}/01-*.md 至 ${RESEARCH}/13-*.md
- ${RESEARCH}/90-*.md 至 ${RESEARCH}/94-*.md

任务: 写 ${DOCS}/ARCHITECTURE.md。
必须包含:
1. 目标/约束/非目标；个人使用与未来上架边界。
2. 三引擎 A/B/C 职责、Router 决策流、能力探测、降级矩阵。
3. Engine A AVPlayer 生命周期；Engine B SystemNative 管线；Engine C NetworkNative 管线。
4. SurfaceLease/SurfacePool 状态机；PiP/cast/mini/fullscreen/rotation/multi-window。
5. PlaybackClock/AudioClock/seek/切轨/后台/错误恢复状态机。
6. 字幕管线（ArkTS overlay + libass/PGS 分层）。
7. 来源适配（本地 Picker/沙箱、HTTP/HLS/DASH、WebDAV、SMB、DLNA、投屏代理）。
8. 数据层（RDB/preferences/Asset Store/缩略图缓存）。
9. 视觉/动效分层（API20/23/26，播放态降级）。
10. 安全/许可证/构建/打包。
11. 关键 ADR 列表（引用 DECISIONS.md 待写）。
12. 模块/目录结构建议（docs only）。
只写文档，中文，具体到 API/状态机。`, { label: 'architecture', phase: 'Synthesis', agentType: 'general-purpose' }),
])

phase('Audit')
log('五类独立 review：技术/完备/动效/安全/产品')
const auditResults = await parallel([
  () => agent(`你是技术准确性审核者。只读，不写文件。

审核 ${RESEARCH}/01-*.md 至 13-*.md 和 90-*.md 至 94-*.md。
逐项抽查至少 30 个功能条目，对照本机 SDK 26（${SDK}/ets/api、native、hms、toolchains/lib/PermissionDefinitions.json）核实:
- API/头文件是否存在、@since、权限、设备限制、错误码；
- 实现方案是否可行（Engine A/B/C/ArkTS）；
- 是否把“能力依赖”写成“保证支持”；
- 是否有静态 import 高版本模块、模拟器可验收等错误。
输出 JSON findings（P0/P1/P2），含文档/功能/问题/证据/修复。`, { label: 'audit:technical', phase: 'Audit', agentType: 'general-purpose', schema: FINDINGS_SCHEMA }),

  () => agent(`你是完备性审核者。只读，不写文件。

对比 ${RESEARCH}/00-feature-inventory.md 与 13 个域文档，检查:
- 每个 P0/P1 功能是否有实现方案、API、验收；
- 是否有域文档漏掉 inventory 条目；
- 是否遗漏竞品常见功能（OPlayer/MX/VLC/nPlayer/Infuse/Kodi/PotPlayer）；
- 是否有功能只写标题没有细节。
输出 JSON findings。`, { label: 'audit:completeness', phase: 'Audit', agentType: 'general-purpose', schema: FINDINGS_SCHEMA }),

  () => agent(`你是动效/UX 设计审核者。只读，不写文件。

审核 ${RESEARCH}/90-motion-design-system.md、91-visual-effects.md、06-player-ui-gestures.md，以及所有含 UI 的功能条目。检查:
- 是否给出具体 motion token/时长/曲线/spring 参数/转场/层级；
- 播放器 OSD、迷你→全屏、手势 HUD、加载/错误、列表/海报墙动效是否完整；
- HDS/hdsEffect/hdsMaterial/uiMaterial/沉浸光感是否逐 API/设备门控并有降级；
- 播放态是否禁用重特效，性能预算是否可验收；
- 无真机/模拟器下哪些视觉项标未验收。
输出 JSON findings。`, { label: 'audit:motion', phase: 'Audit', agentType: 'general-purpose', schema: FINDINGS_SCHEMA }),

  () => agent(`你是安全/合规审核者。只读，不写文件。

审核 ${RESEARCH}/11-security-privacy.md、93-security-threat-model.md、08-network-sources.md、09-cast-background-pip.md、12-build-native.md。检查:
- 局域网代理 SSRF/DNS pin/redirect/路径穿越/Range/并发/token/TTL/绑定/自动停止；
- DLNA XXE/LOCATION/SSDP 放大/无认证；
- 凭据/日志/TLS/cleartext/权限；
- FFmpeg LGPL/无 GPL/nonfree/network/OpenSSL 边界，libsmb2 6.3+，libcurl pin，SBOM/CVE；
- 个人使用 vs 内部分发 vs 未来上架边界；
- 是否有 P0 未关闭。
输出 JSON findings。`, { label: 'audit:security', phase: 'Audit', agentType: 'general-purpose', schema: FINDINGS_SCHEMA }),

  () => agent(`你是产品/交付审核者。只读，不写文件。

审核 ${DOCS}/ROADMAP.md、ARCHITECTURE.md、${RESEARCH}/00-feature-inventory.md 和 13 个域文档。检查:
- M1-C/M1.5/M1-A 边界是否清晰，M1 P0 28 项是否仍过宽；
- 是否有“比 OPlayer 强”的夸大承诺，是否给出 E/D/C 与证据；
- 无真机/模拟器下哪些功能标未验收；
- M2/M3 是否现实，是否有功能冲突/遗漏；
- 每个 P0 是否有验收标准和测试用例。
输出 JSON findings。`, { label: 'audit:product', phase: 'Audit', agentType: 'general-purpose', schema: FINDINGS_SCHEMA }),
])

const allFindings = auditResults.filter(Boolean).flatMap(r => r.findings || [])
const p0 = allFindings.filter(f => f.severity === 'P0')
const p1 = allFindings.filter(f => f.severity === 'P1')
log(`审核发现: P0=${p0.length}, P1=${p1.length}, P2=${allFindings.filter(f => f.severity === 'P2').length}`)

phase('Revision')
log('按 P0/P1 修订文档并写 REVIEWS/DECISIONS')
const revisionPrompt = `你是 HyPlayer Phase R 的修订架构师。你可以读写文档，但不写业务代码。

审核发现（JSON）:
${JSON.stringify({ p0, p1 }, null, 2)}

任务:
1. 逐条修复 P0/P1：更新对应的 docs/research/*.md、docs/ROADMAP.md、docs/ARCHITECTURE.md；不能修复的标“未解决”并说明原因。
2. 写 ${DOCS}/DECISIONS.md：ADR-001 AVPlayer 默认/三引擎分层；ADR-002 SurfaceLease；ADR-003 DRM/HDR Vivid 路由；ADR-004 投屏 mediaUri+LAN 代理；ADR-005 Picker 媒体库/沙箱复制；ADR-006 FFmpeg LGPL/直连 OHCodec；ADR-007 字幕 ArkTS+libass 分层；ADR-008 M1-C/M1.5/M1-A；ADR-009 个人使用边界/未来上架；ADR-010 TV 独立 M3。
3. 写 ${DOCS}/REVIEWS.md：记录 Phase R 的五类审核、P0/P1 数量、逐条处理结果、剩余风险。
4. 更新 ${RESEARCH}/README.md 的“状态/进度”段（Phase R 调研完成/待复核）。
5. 不要删除已有内容；保持 ROADMAP 状态标记。
6. 返回修改文件列表和剩余 P0/P1。`

const revision = await agent(revisionPrompt, {
  label: 'revision',
  phase: 'Revision',
  agentType: 'general-purpose',
})

const verdict = await agent(`你是最终红队复核者。只读，不写文件。

检查修订后的 ${DOCS}/ROADMAP.md、ARCHITECTURE.md、DECISIONS.md、REVIEWS.md 和 ${RESEARCH}/*.md。
- 是否还有 P0/P1 未处理；
- 是否有互相矛盾（引擎默认/ Surface/投屏/媒体库/API 版本/性能验收）；
- 是否每个 M1 P0 都有实现方案和验收；
- 是否仍有未经验证的绝对化承诺。
返回 JSON verdict（p0Count/p1Count/remaining/verdict）。`, {
  label: 'red-team',
  phase: 'Revision',
  agentType: 'general-purpose',
  schema: VERDICT_SCHEMA,
})

return {
  inventory,
  domains: domainResults.filter(Boolean),
  cross: crossResults.filter(Boolean),
  synthesis,
  audit: {
    total: allFindings.length,
    p0: p0.length,
    p1: p1.length,
    p2: allFindings.length - p0.length - p1.length,
    findings: allFindings,
  },
  revision,
  verdict,
}
