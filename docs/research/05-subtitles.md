# 05 字幕系统（Subtitles）

> 版本: v1.1（独立审核修订，条件通过）
> 更新: 2026-11-10
> 状态: Phase R 研究稿；本轮独立审核已执行；S-12 allowlist 与 S-14 pin 本轮回填 12；D/C 未验收
> 范围: S-01..S-17（17 项，P0 11 / P1 4 / P2 2）
> 依据: `docs/research/README.md` v0.5、`docs/research/00-feature-inventory.md` v1.2、本机 SDK 26.0.0.105
> 结论口径: 无真机项全部标“未验收”；能力依赖项标“待验证”；不把模拟器 1080p30 H.264 结果外推到硬解/HDR/4K/功耗。

## 1. 结论与架构决策

### 1.1 已核实的关键事实

1. **系统字幕能力很窄**：官方 Media Kit 字幕格式表只列 `srt`、`vtt`（外挂；本地点播 fd / 网络点播 http/https/hls/dash）和 `webvtt`（仅 DASH 内置）。没有 ASS/SSA、PGS、VobSub、TTML、SMI、SUB 的系统级承诺。DASH 存在内置字幕时**不支持**再添加外挂字幕。
2. **AVPlayer 不画字幕**：`addSubtitleFromFd/Url` 只把字幕解析成文本事件，应用订阅 `on('subtitleUpdate')` 后自己渲染。`SubtitleInfo` 只有 `text/startTime/duration`，没有样式、位置、字体、位图。
3. **外挂字幕只能在播放开始前设置**：`addSubtitleFromFd` 必须在视频 `fdSrc` 赋值后、`prepare/play` 前调用；本地视频只支持 fd 路径；播放中换字幕要 `reset` 重开，不能热切换。
4. **内封字幕轨道**：`getTrackDescription()` 返回的 `MediaDescription` 用 `MD_KEY_TRACK_TYPE == 2` 表示字幕；`selectTrack()` 可选字幕轨。但 API 文档把它描述为“音视频轨道信息”，官方字幕矩阵只承诺 DASH WebVTT 内置字幕。MKV/MP4 内封 ASS/SRT 是否会被返回、选中后是否有 `subtitleUpdate`，**待真机验证**，不能按“已支持”设计。
5. **没有官方 SubtitleView/SubtitleTrack 组件**：本机 SDK 26 全量 grep 未发现 `SubtitleView`、`SubtitleTrack`、`media.createTrack`、`SubtitleFormat` 等符号。社区文章中出现的这些 API 是虚构/推演，禁止据此编码。
6. **文本渲染有足够能力**：`Text`/`Span` 支持逐段 `fontColor/fontSize/fontWeight/fontStyle/decoration/textShadow/textBackgroundStyle/baselineOffset`；`@ohos.graphics.text`（API 12+）支持 `ParagraphBuilder`、`TextStyle.backgroundRect`、`textShadows`、`fontFamilies`，API 26 增加 `fontTypefaces`；`@ohos.graphics.drawing` 有 `TextBlob`/`Font`/`Paint.setStrokeWidth`，可作为 native 描边备选（stroke 路径需 Spike）。SDK 26 的 `Text` **没有** `textStrokeWidth/textStrokeColor`，描边需 Canvas/native drawing 或文字阴影近似。
7. **编码转换可全在 ArkTS 完成**：`util.TextDecoder` 明确支持 `utf-8/utf-16le/utf-16be/gbk/gb18030/big5/euc-jp/iso-2022-jp/shift_jis/euc-kr/iso-8859-1` 等。SRT/VTT/ASS/SMI/SUB 的编码识别不需要 iconv/native。
8. **字体是最大不确定项**：`font.getUIFontConfig()` 暴露系统字体目录、generic/fallback 组，`graphics.text.getFontPathsByType()`（@23）还能返回系统字体文件路径，但应用沙箱能否直接读这些文件**待验证**；`UIContext.Font.registerFont`/`FontCollection.loadFontSync` 支持 `$rawfile` 与沙箱 `file://`。注意 `font.getSystemFontList()/getFontByName()` 已 deprecated since 18；其中 `getSystemFontList()` **仅 PC/2-in-1 生效**，手机/平板要用 `graphics.text.getSystemFontFullNamesByType()`（@14）。libass 可不依赖 fontconfig，用 `ass_add_font` + `ASS_FONTPROVIDER_NONE` 加载自带字体；这比 fontconfig 更适合 OHOS。
9. **libass 有 OHOS 移植先例**：OpenHarmony SIG `tpc_c_cplusplus` 的 `thirdparty/libass`（ISC；仓库记录的具体版本以 M0.5 复核为准）及 ijkplayer OHOS 分支都验证过 libass + freetype + harfbuzz + fribidi（可带 fontconfig）的构建链。构建细节仍需按 M0.5/12 文档复核。
10. **字幕叠层是 UI 层，不是视频 Surface 的一部分**：因此 PiP、投屏、系统截图/录屏是否包含字幕，取决于系统合成路径；**不能默认包含**，必须按 C-09/C-05/C-10 真机验收。M1 明确“PiP/投屏字幕不承诺”。

### 1.2 架构决策（供 01/03/06/09/11 协同）

| 决策 | 内容 | 理由 |
|---|---|---|
| **D1** | M1 外挂文本字幕全部走 **ArkTS 自有字幕引擎**（解析 + 时间轴 + 渲染），不依赖 `addSubtitleFromFd` | 支持 ASS/SMI/SUB、双字幕、样式、延迟、热切换；系统外挂只支持 SRT/VTT 且必须在播放前设置 |
| **D2** | 系统 `subtitleUpdate` 只用于**内封字幕轨**的文本回退；可选保留 `addSubtitleFromFd` 作为 SRT/VTT 本地兼容路径 | 不重复造轮子；但系统路径不承担 P0 主路径 |
| **D3** | 内封字幕的发现/选择先用 AVPlayer 轨道 API；MKV/MP4 内封 ASS/SRT 的能力不足时，M1 以 **SubtitleDemuxer Spike（OH_AVDemuxer）** 补齐枚举/抽取，M2 正式化 | 不能让 P0 S-06 只停留在 DASH WebVTT |
| **D4** | PGS/VobSub 位图字幕走 **旁路 demux + decode**（M2 优先 FFmpeg 的 `pgssub/dvdsub` 解码器），不要求 AVPlayer 支持 | AVPlayer 不暴露位图字幕；FFmpeg 仅做 demux/decode，不改变 Engine A 播放 |
| **D5** | 完整 ASS 走 **libass native 渲染器**（M2）；M1 只做基础 ASS 子集 | 复杂特效/卡拉 OK/矢量绘图自研成本高；libass 是成熟方案 |
| **D6** | 字幕时钟以 `PlaybackClock` 为准；不使用 `setInterval(16ms)` 轮询 | 与 03 的 AudioClock/seek/倍速/暂停一致；只在 cue 边界调度 |
| **D7** | 字幕 overlay 作为播放器页面根节点的 UI 层，不绑定 SurfaceLease；PiP/投屏字幕另做 M2 评估 | 避免 Surface 重建导致字幕丢失；PiP/投屏需要系统级合成，不能假设 UI 层可见 |
| **D8** | 每文件字幕配置用 RDB + 文件指纹，不用文件名做唯一键 | 防止移动/重命名丢失；隐私目录不写日志 |

### 1.3 组件与数据流

```
Picker/自动匹配/搜索下载
        │
        ▼
SubtitleSource (fd/URI/URL/内封轨 index)
        │  bytes + 格式嗅探 + 编码识别(S-04)
        ▼
SubtitleParser (TaskPool)  ──►  CueIndex (sorted, immutable)
        │                         │
        │                         ├─ SRT/VTT (S-01)
        │                         ├─ ASS/SSA basic (S-02)
        │                         ├─ SMI/MicroDVD/SubViewer (S-03)
        │                         └─ TTML (S-13)
        ▼
SubtitleCueTrack (cues + style/defaults + offset + language)
        │
        ├─ SubtitleClock ◄── PlaybackClock (AudioClock / steady clock)
        ▼
SubtitleLayout (safe area, lines, dual, collision)
        │
        ├─ ArkUI Text/Span renderer (M1, S-01/02/03/08/09/10)
        ├─ Canvas/native drawing outline (S-02/S-08)
        └─ libass native renderer (M2, S-14)
        │
        ▼
SubtitleOverlay (Stack over XComponent; HitTestMode.None)
```

- **解析线程**：TaskPool；单文件上限 10MB，超限拒绝并提示。
- **渲染线程**：ArkUI UI 线程只做“cue 变化时”的节点更新；libass/位图解码在 native/worker 线程。
- **缓存**：cue 索引（内存）、位图（LRU）、字体（进程级）、样式（per-file）。
- **状态**：`SubtitleState = Off | Loading | Ready | Error`；`SubtitleCueTrackState = Primary | Secondary | Off`。

### 1.4 明确不承诺（写入 claims matrix）

- 不承诺“全字幕格式/全 ASS 特效/全 PGS 变体”。
- 不承诺 PiP、投屏、系统截图/录屏包含字幕（M1）；不承诺 DRM 内容字幕导出。
- 不承诺 MKV/MP4 内封 ASS 一定可见；不承诺 DASH 内置字幕与外挂字幕共存。
- 不承诺 AI 翻译准确率；不默认上传字幕文本。
- 不把模拟器字幕渲染结果当作真机性能/字体/多窗口证据。

## 2. 平台能力与 API 事实（本机 SDK 26.0.0.105 逐项核对）

### 2.1 官方字幕支持矩阵（OpenHarmony Media Kit）

| 字幕容器 | 协议 | 加载方式 | 结论 |
|---|---|---|---|
| `srt` | 本地点播(fd) / 网络点播(http/https/hls/dash) | 外挂 | 系统可解析，应用渲染 |
| `vtt` | 本地点播(fd) / 网络点播(http/https/hls/dash) | 外挂 | 系统可解析，应用渲染 |
| `webvtt` | 网络点播(DASH) | 内置 | 系统可解析，应用渲染；DASH 有内置字幕时禁止外挂 |
| ASS/SSA、PGS、VobSub、TTML、SMI、MicroDVD/SubViewer | — | — | **无官方系统级承诺**；应用自研或 native |

官方限制原文：**“当 dash 协议存在内置字幕时，不支持添加外挂字幕。”** 另：AVTranscoder 不支持字幕轨，转码后字幕轨会被丢弃（影响“导出带字幕”叙事；与 S-15 字幕搜索无关）。

### 2.2 AVPlayer 字幕 API（ArkTS）

| API | @since | 权限/设备 | 错误码 | 说明 |
|---|---|---|---|---|
| `addSubtitleFromFd(fd, offset?, length?)` | 12 | 无特殊权限；`SystemCapability.Multimedia.Media.AVPlayer`；`@atomicservice` | 401、5400102 | 必须在视频 `fdSrc` 设置后、播放前；本地视频只支持 fd；只支持 srt/vtt（官方矩阵） |
| `addSubtitleFromUrl(url)` | 12 | 无特殊权限；同上 | 401、5400102 | SDK 注释同样要求 `fdSrc` 后；URL 视频源行为待验证；网络协议按官方矩阵 |
| `on('subtitleUpdate', cb)` | 12 | 同上 | — | 只允许一个订阅，后订阅覆盖前订阅；回调 `SubtitleInfo` |
| `off('subtitleUpdate', cb?)` | 12 | 同上 | — | 取消订阅 |
| `SubtitleInfo` | 12 | — | — | `duration?: number`、`startTime?: number`、`text?: string`；无样式/位置/位图 |
| `addSubtitleFromFd/Url` 原生版 | 23 | `libnative_media_avplayer.so` | `AV_ERR_INVALID_VAL` | `OH_AVPlayer_AddFdSubtitleSource`、`OH_AVPlayer_AddUrlSubtitleSource`；状态约束同 ArkTS |
| `OH_AVPlaybackStrategy_SetPreferredSubtitleLanguage` | 23 | native | `AV_ERR_INVALID_VAL` | 首选字幕语言提示，不保证一定选中 |
| `PlaybackStrategy.preferredSubtitleLanguage` | 13 | ArkTS | — | 单语言提示；最终仍需显式选轨 |
| `TrackSelectionFilter.preferredSubtitleLanguages` | 26.0.0 | ArkTS；`@stagemodelonly` | 5400102 | 多语言优先级数组；API 20 设备不支持，必须门控 |

### 2.3 轨道发现/选择 API

| API | @since | 关键约束 |
|---|---|---|
| `getTrackDescription()` / callback | 9 | 仅 `prepared/playing/paused`；否则 5400102 |
| `MediaDescriptionKey.MD_KEY_TRACK_INDEX/TRACK_TYPE/CODEC_MIME/LANGUAGE/TRACK_NAME` | 8/8/8/12/12 | `track_type == 2` 为字幕（`MediaType.MEDIA_TYPE_SUBTITLE = 2`，@since 12） |
| `selectTrack(index, mode?)` | 12 | 音轨/字幕轨；字幕轨可在 prepared/playing/paused/completed 设置；原生注释明确“原轨道失效” |
| `deselectTrack(index)` | 12 | 取消选择 |
| `getSelectedTracks()` | 12 | 返回已选索引；文档描述为 audio/video，字幕当前轨以 `getCurrentTrack` 为准 |
| `getCurrentTrack(MediaType)` | 26.0.0 | 按媒体类型取当前轨；API 20 不可用 |
| `on('trackChange')` / `on('trackInfoUpdate')` | 12 | 轨道变化/信息更新；只允许一个订阅 |
| `SwitchMode.SMOOTH/SEGMENT/CLOSEST` | 12 | 只对 DASH/HLS 视频轨切换有意义；字幕轨不需要 |

### 2.4 Native 轨道/解封装能力（Engine B/C 与 SubtitleDemuxer）

| API/常量 | 头文件 | @since | 用途 |
|---|---|---|---|
| `OH_MediaType.MEDIA_TYPE_SUBTITLE = 2` | `native_avcodec_base.h` | 12 | 字幕轨类型 |
| `OH_AVCODEC_MIMETYPE_SUBTITLE_SRT` | `native_avcodec_base.h` | 12 | SRT demuxer MIME |
| `OH_AVCODEC_MIMETYPE_SUBTITLE_WEBVTT` | `native_avcodec_base.h` | 12 | WebVTT demuxer MIME |
| `OH_AVSource_GetTrackFormat(source, index)` | `native_avsource.h` | 10 | 读取 `OH_MD_KEY_TRACK_TYPE`、MIME、语言 |
| `OH_AVDemuxer_SelectTrackByID` | `native_avdemuxer.h` | 10 | 选择字幕轨 |
| `OH_AVDemuxer_ReadSampleBuffer` | `native_avdemuxer.h` | 11 | 读取字幕样本（需要自行解析 SRT/VTT/ASS 负载） |
| `OH_MD_KEY_TRACK_TYPE` | `native_avcodec_base.h` | 9 | 轨道类型 |
| `OH_PLAYER_MD_KEY_HAS_SUBTITLE` | `avplayer_base.h` | 22 | 资源是否含字幕轨 |
| `OH_PLAYER_SUBTITLE_UPDATE_INFO_*` | `avplayer_base.h` | 23 | 原生 subtitleUpdate 键 |

**结论**：AVDemuxer 头文件层面支持字幕轨（syscap `SystemCapability.Multimedia.Media.Spliter`）；但每个容器（MKV/MP4/TS）是否实际暴露字幕轨、ASS 负载是否原样输出，**待真机/模拟器 Spike 验证**。这是 S-06 的关键风险。

### 2.5 字体 API

| API | @since | 说明 |
|---|---|---|
| `font.registerFont(options)`（静态） | 9，**deprecated since 18** | `@useinstead UIContext.Font#registerFont` |
| `UIContext.getFont().registerFont(options)` | 10 | `FontOptions.familyName/familySrc`；`familySrc` 支持 `$rawfile` 或 `file://` 沙箱路径 |
| `getSystemFontList()` | 10，**deprecated since 18** | **仅 PC/2-in-1 生效，其他设备返回空数组**；不要用于手机/平板字体列表 |
| `getFontByName(fontName)` | 10，**deprecated since 18** | 字体信息；设备限制以 SDK 为准；建议改用 `UIContext.Font#getFontByName` 或 `getFontDescriptorByFullName` |
| `graphics.text.getSystemFontFullNamesByType(fontType)` | 14 | 获取指定类型全部字体全名；`SystemFontType.ALL/GENERIC/STYLISH/INSTALLED`（@14） |
| `graphics.text.getFontPathsByType(fontType)` | 23 | 返回系统字体文件路径列表；**是否可读仍需 Spike**；API 20 不可用 |
| `graphics.text.getFontDescriptorByFullName(fullName, fontType)` | 14 | 字体描述符（族名/风格/字重等） |
| `font.getUIFontConfig()` | 11 | `fontDir: string[]`、`generic`、`fallbackGroups`；UI 上下文不明确时可能返回 undefined；完整信息建议用 `getSystemFontFullNamesByType` |
| `graphics.text.FontCollection.getGlobalInstance()` | 12 | `loadFontSync(name, path)`（TTF/OTF）；`loadFont` @18；`getLocalInstance` @22 |
| `graphics.text.TextStyle.fontFamilies` | 12 | 字体族优先级 |
| `graphics.text.TextStyle.fontTypefaces` | 26.0.0 | 直接传 `drawing.Typeface`，API 20 不可用 |
| `drawing.Typeface.makeFromFile(filePath)` | 12 | 支持自定义字体文件路径 |
| `drawing.Typeface.makeFromRawFile(rawfile)` | 18 | rawfile 字体 |
| `OH_Drawing_RegisterFont(fontCollection, family, path)` | 11 | 返回 0 成功、1 文件不存在、2 打开失败、3 读取失败、4 seek 失败、5 取大小失败、8 collection NULL、9 文件损坏 |
| `OH_Drawing_RegisterFontBuffer` | 11 | 从内存注册；返回 6/7/8 |
| `OH_Drawing_RegisterFontByIndex/BufferByIndex` | 23 | TTC/OTC 字体集合 |

**系统字体访问限制**：`getUIFontConfig()` 给出目录不等于进程可读。社区案例显示直接读 `/system/fonts/...` 在 native 库中可能失败，需复制到沙箱；官方 `OH_Drawing_RegisterFont` 的 `/system/fonts/...` 示例走图形字体管理器，不代表通用文件读取。**结论：libass 字体供应优先自带字体 + 沙箱，系统字体路径作为 Spike，不作为 M1 依赖。**

### 2.6 文本/图像/存储/网络 API

| 能力 | API | @since | 备注 |
|---|---|---|---|
| 字节解码 | `util.TextDecoder.create(encoding, {fatal, ignoreBOM})` / `decodeToString` | 7/12 | 支持 gbk/gb18030/big5/shift_jis/euc-jp/euc-kr/utf-16le/be 等；不能依赖其 BOM 语义，自行检测 |
| 文件读取 | `fs.openSync/readSync/statSync/listFile` | 9 | `Stat.size/mtime/ino`；沙箱无需权限 |
| 目录扫描 | `fs.listFile` | 9 | 自动匹配用；只扫用户导入目录 |
| 文件哈希 | `hash.hash(path, 'sha256')` | 9 | 指纹；大文件可只哈希首尾 1MB + size |
| 偏好 | `preferences.getPreferences/putSync/getSync/flush` | 9 | 全局默认 |
| 关系库 | `relationalStore.getRdbStore` | 9 | 逐文件配置；建议 S1 |
| XML | `xml.XmlPullParser` + `ParseOptions` | 8 | `supportDoctype:false`、`ignoreNameSpace:false`；TTML |
| 图像 | `image.createImageSource(buf)` / `image.createPixelMapSync(colors, opts)` | 9/12 | PGS/VobSub RGBA 位图；API 26 推荐 `createPixelMapFromPixelsSync` |
| Canvas | `CanvasRenderingContext2D.fillText/strokeText/drawImage(PixelMap)` | 8 | 描边/位图 |
| 逐帧回调 | `displaySync.create()` + `setExpectedFrameRateRange` + `on('frame')` | 11 | 字幕动画/位图刷新；不要用于文本轮询 |
| 线程池 | `taskpool.execute` | 9 | 解析/解码 |
| 网络 | `http.createHttp().request` | 6 | 搜索/下载字幕；HTTPS；INTERNET 权限 |
| 安全区 | `window.getWindowAvoidArea(type)`；`AvoidAreaType.TYPE_CUTOUT/TYPE_SYSTEM_GESTURE/TYPE_NAVIGATION_INDICATOR` | 9；7/9/11 | 字幕安全区；`TYPE_FLOAT_NAVIGATION` @26 |
| 触觉 | `vibrator.startVibration` | 9 | `ohos.permission.VIBRATE`（normal，system_grant） |

### 2.7 运行时门控（API 20 兼容）

```ts
const api = deviceInfo.sdkApiVersion;              // 26.0.0.105 编译，运行时可能是 20
const hasAvplayer = canIUse('SystemCapability.Multimedia.Media.AVPlayer');
const hasSubtitleTrack = api >= 12;                // MEDIA_TYPE_SUBTITLE / selectTrack
const hasPosition = api >= 18;                     // getPlaybackPosition
const hasPts = api >= 23;                          // getCurrentPresentationTimestamp
const hasTrackFilter = api >= 26;                  // preferredSubtitleLanguages
const hasFontTypefaces = api >= 26;                // TextStyle.fontTypefaces
```

- 禁止静态 `import` API 23/26 才存在的模块后直接调用；用 `canIUse`/`sdkApiVersion` 分支 + 动态加载。
- `TrackSelectionFilter` 只作“偏好提示”，不保证选中；最终以 `getCurrentTrack(MediaType.MEDIA_TYPE_SUBTITLE)`（@26）或 `trackChange` 事件为准（`getSelectedTracks()` 文档描述为 audio/video，字幕不作为唯一依据）。
- API 20 设备没有 `getCurrentTrack`、`preferredSubtitleLanguages`、`fontTypefaces`；降级为单语言字符串 + `fontFamilies`。

## 3. 通用设计

### 3.1 Cue 模型（所有文本格式统一）

```ts
interface SubtitleRun { text: string; style?: SubtitleRunStyle; }   // 一行内的样式片段
interface SubtitleLine { runs: SubtitleRun[]; }                      // 逻辑行
interface SubtitleCue {
  id: number;
  startMs: number; endMs: number;
  lines: SubtitleLine[];
  align?: 'start'|'center'|'end';       // SRT 无，VTT/ASS 有
  position?: { xPct?: number; yPct?: number; anchor?: 1|2|3|4|5|6|7|8|9 };
  layer?: number;                        // ASS layer
  source: 'srt'|'vtt'|'ass'|'ssa'|'smi'|'sub'|'ttml'|'pgs'|'vobsub'|'embedded';
  rawIndex: number;
}
```

- **不可变**：解析完成后 `CueIndex` 只读；延迟/样式变化生成派生视图，不改原数组。
- **排序 + 重叠**：按 `startMs` 排序；相同起点按 layer/格式优先级；活动 cue 用二分查找 + 重叠窗口扫描。
- **去重**：完全相同的 start/end/text 去重（常见于 SRT 合并）；保留 rawIndex 供调试。
- **上限**：单文件 20,000 cue；超过时截断并提示；单 cue 2000 字符；单行 400 字符（防布局爆炸）。

### 3.2 时钟与同步（与 03/01 协同）

- **主时钟**：`PlaybackClock` 的当前播放时间（ms）。优先 `AVPlayer.getCurrentPresentationTimestamp()/1000`（@23，µs），回退 `getPlaybackPosition()`（@18，ms），再回退 `currentTime`（@9，ms）。
- **插值**：两次权威时间之间用 `performance.now()` + `playbackRate` 插值；倍速切换/暂停/缓冲/seek/切轨/路由变化时立即重锚。
- **调度**：计算“下一个 cue 边界 - now”，`setTimeout` 到边界（clamp 8–250ms）；不要 16ms 轮询。`timeUpdate`（100ms）只做低频校正。
- **seek**：`seekDone` 后重算活动 cue；旧 generation 的定时器丢弃；seek 中隐藏字幕或保持旧字幕（建议隐藏，避免错位）。
- **暂停**：冻结当前 cue；恢复时重锚。
- **直播**：`timeUpdate` 不支持直播；字幕若来自外部时间轴，仍用 `getCurrentPresentationTimestamp`（若可用），否则不承诺直播字幕同步。
- **延迟**：`effectiveStart = cue.startMs + offsetMs`；渲染层只读派生时间。
- **漂移阈值**：|字幕时间 - 播放时间| > 80ms 时重锚；连续 3 次异常记诊断。

### 3.3 渲染层

| 层 | 内容 | 实现 | 性能 |
|---|---|---|---|
| L0 视频 | XComponent/Surface | Engine A/B/C | — |
| L1 字幕底 | 可选全宽渐变/暗底（提升可读性） | `LinearGradient`/半透明 Rect | 播放态默认关闭 |
| L2 主字幕 | 文本/描边/背景 | `Text`+`Span`；需要描边时 `Canvas`/native | SRT/VTT <2ms；ASS basic <4ms |
| L3 副字幕 | 第二语言 | 同 L2，字号更小 | 双 basic <6ms |
| L4 位图字幕 | PGS/VobSub | `Image(PixelMap)`/Canvas | <2ms blit，解码另算 |
| L5 交互 | 字幕菜单热区（默认无） | `HitTestMode.None`；仅面板交互 | 不拦截手势 |

- **overlay 节点常驻**：不要每个 cue 重建 `Text`；复用 2 个主/副字幕节点 + 可变 `Span` 列表。
- **HitTest**：字幕层默认 `HitTestMode.None`，不抢单击/双击/滑动；字幕菜单从控制栏进入。
- **z-order**：字幕在视频上、控制栏下；控制栏出现时字幕上移（S-09），避免遮挡。
- **PiP/投屏**：M1 不承诺；见 S-09/09 文档。

### 3.4 样式模型

```ts
interface SubtitleStyle {
  fontFamily: string;            // 系统族名或注册的别名
  fontScalePct: number;          // 相对视频高度，默认 4.8%，范围 2.5%–8%
  color: string;                 // #RRGGBB
  opacity: number;               // 0–1
  bold: boolean; italic: boolean; underline: boolean;
  outlineWidthPx: number;        // 0–6
  outlineColor: string;
  shadowRadiusPx: number; shadowColor: string; shadowOffsetXPx: number; shadowOffsetYPx: number;
  background: { color: string; opacity: number; paddingXPx: number; paddingYPx: number; radiusPx: number } | null;
  align: 'start'|'center'|'end';
  positionPct: number;           // 距底部安全区，0–100
  maxLines: number;              // 1–4，默认 3
  lineSpacingPct: number;        // 0–50
  letterSpacingPct: number;      // -5–20
}
```

- **优先级**：文件级 > 全局默认 > 系统主题默认；ASS 内联样式 > ASS 样式表 > 用户“强制样式”（用户显式开启时才覆盖 ASS）。
- **可读性预设**：默认（白字/黑边/轻阴影）、高对比（黄字/粗黑边/黑底）、极简（白字/无阴影）、影院（半透明黑底/白字）。
- **字体**：优先用户选择；缺失时按 `font.getUIFontConfig().fallbackGroups` 选择 CJK 回退；仍缺失则内置 Noto Sans CJK。
- **主题**：字幕颜色不跟随深/浅色主题自动反转，避免视频上不可读；仅菜单/面板跟随 V-09。
- **HDR**：字幕为 SDR UI 层，HDR 下的亮度/色彩匹配**未验收**；不承诺与 HDR 视频亮度一致。

### 3.5 编码/格式探测（S-04 的通用部分）

1. **嗅探顺序**：扩展名 → BOM → 声明（`<?xml encoding>`、SMI `<STYLE>`/meta、VTT `WEBVTT`）→ UTF-8 合法性 → UTF-16 NUL 模式 → 传统编码评分。
2. **BOM**：UTF-8 `EF BB BF`；UTF-16LE `FF FE`；UTF-16BE `FE FF`；UTF-32 不在 TextDecoder 支持列表，检测到则提示“不支持 UTF-32，请转 UTF-8”。
3. **UTF-8 校验**：`TextDecoder('utf-8', {fatal:true})`；失败再走传统编码。
4. **传统编码评分**：候选 `gb18030/gbk/big5/shift_jis/euc-jp/euc-kr`；对前 64KB 解码，统计 `U+FFFD`、CJK 比例、常见标点/助词命中；取最高分；分数接近时让用户选。
5. **误判修复**：保留原始字节或可重读源；用户切换编码时重新解码，不尝试“修复”已解码字符串。
6. **安全**：单文件 >10MB 拒绝；二进制/压缩包提示；不执行字幕中的 HTML/JS/CSS `url()`。

### 3.6 线程/缓存

| 任务 | 线程 | 预算 |
|---|---|---|
| 读文件/解码 | TaskPool worker | 5MB <50ms |
| 解析/排序/索引 | TaskPool worker | 10k cue <80ms（模拟器） |
| 文本布局 | UI 线程 | cue 变化 <2ms（SRT/VTT）/ <4ms（ASS basic） |
| libass 渲染 | native 渲染线程 | complex <8ms/帧（真机 D） |
| PGS/VobSub 解码 | worker/native | <5ms/display set；缓存命中 >90% |
| 位图上传 | UI/GPU | <2ms；避免每帧新建大 PixelMap |
| 自动匹配扫描 | TaskPool | 5000 文件 <300ms，可取消 |

- **cue 索引缓存**：按文件指纹 + 编码 + 格式；LRU 3 个文件；内存上限 24MB。
- **位图缓存**：LRU 16 个 display set / 32MB；seek 后清理不可达项。
- **字体缓存**：进程级 FontCollection；字体注册失败不阻塞播放。
- **避免 GC 抖动**：cue 文本用 string 池/去重；不在每帧创建新对象。

### 3.7 存储/隐私

- **全局默认**：`preferences`（`subtitle.global`）：默认语言、字号、位置、样式预设、自动匹配开关、搜索源开关。
- **逐文件**：RDB `subtitle_pref`（schema 见 DECISIONS ADR-011 canonical：`source_key` 主键；本地 = `media_item.file_id`，网络源 = 去 token 的 `scheme://host/path`）：
  - `source_key TEXT PRIMARY KEY`（本地 = file_id；网络 = 去 token URI）
  - `primary_ref TEXT`（外挂相对路径/内容 URI/内封轨 index/语言）
  - `secondary_ref TEXT`
  - `offset_ms INTEGER`、`secondary_offset_ms INTEGER`
  - `encoding TEXT`、`style_json TEXT`、`position_json TEXT`
  - `updated_at INTEGER`
- **指纹**：`sha256(canonical_uri + size + mtime)`；网络源用 URL + ETag/Last-Modified；无法取得时用 `sha256(首尾 1MB + size)`。
- **隐私**：字幕文本/文件名不写 info 日志；诊断导出用 `%{private}`/哈希；隐私目录（L-14）不扫描、不记忆；AI 翻译/搜索默认关闭且需显式同意。
- **迁移**：schema version；失败回退默认值，不阻塞播放；提供“清除全部字幕记忆”。

### 3.8 安全

- 字幕是**不可信输入**：SMI 可能含 HTML/CSS，TTML 是 XML，ASS 可含嵌入字体/绘图指令；全部按数据解析，不执行脚本、不加载外部 URL、不写系统目录。
- XML：`supportDoctype:false`；预扫描拒绝 `<!DOCTYPE`/`<!ENTITY`；限制深度 64、节点数 100k、文件 10MB。
- ASS 嵌入字体/`[Fonts]`：M1 忽略；M2 libass 仅从沙箱文件或内存加载，限制大小/类型，FreeType 解析失败即丢弃。
- 路径：外挂字幕保存到应用沙箱 `files/subtitles/`；文件名 sanitize，禁止 `..`/绝对路径；不覆盖用户文件。
- 网络：仅 HTTPS；证书校验；不跟随降级到 HTTP 的 30x；响应大小限制 10MB；不把 API key 写入日志。
- 分享/导出：不导出 DRM 内容；字幕文件可分享；搜索下载来源标注。

## 4. 功能条目

### S-01 SRT/VTT 文本字幕解析/渲染

- **优先级 / 里程碑**: P0 · M1-C。
- **验收等级**: E（模拟器可验收解析/渲染/状态机；真机字体/性能另行 D）。
- **用户行为**: 播放中打开字幕面板 → 选择 SRT/VTT 文件或自动匹配结果 → 字幕出现在视频下方；暂停/恢复/seek/倍速/切集后仍正确；关闭字幕后 overlay 消失；错误文件给出“无法解析/编码错误”，可重选编码。状态机：`Off → Loading → Ready → Error`；切换字幕 = 先 Ready 新轨再释放旧轨，失败保留旧轨。
- **实现方案**: ArkTS `SrtParser`/`VttParser` 状态机，TaskPool 解析，输出统一 `CueIndex`；UI 层 `SubtitleOverlay` 用 `Text`+`Span` 渲染；`SubtitleClock` 按 cue 边界调度；`SubtitleLayout` 负责换行/对齐/安全区；`SubtitleRepository` 记忆轨道与样式。SRT 支持 `\r\n`、BOM、2 位毫秒、超 99 小时、重叠 cue、`{\an8}`、`<i>/<b>/<font color>` 基础标签；VTT 支持 header、`NOTE`、`STYLE`、cue identifier、`align/line/position/size`，`REGION`/`vertical` 降级为默认布局。**不依赖 `addSubtitleFromFd`**，因为系统路径不支持 ASS/双字幕/热切换。
- **HarmonyOS API**: `taskpool.execute`（@9）；`util.TextDecoder`（@7/12）；`Text`/`Span`（`textShadow` @8、`textBackgroundStyle` @11）；`fs.readSync`（@9）；`image` 不需要；`AVPlayer.on('timeUpdate')`（@9）仅低频校正；`getPlaybackPosition`（@18）/`getCurrentPresentationTimestamp`（@23）取时间；`displaySync`（@11）仅在需要帧级刷新时使用。无权限。错误码：文件读取 `13900002/13900020` 等 FileIO 错误；解析错误为应用自定义 `SUB_PARSE_*`。
- **最佳实践**: 解析与渲染分离；cue 数组不可变；二分查找活动 cue；只在边界更新 UI；文本节点复用；不要每帧 `setState`；不要在主线程读 10MB 文件；seek/倍速/暂停必须重锚；VTT 的 `line/position` 只做安全区内的近似，不承诺浏览器级排版。
- **最新特性**: SDK 26 无专用字幕组件（已 grep 确认）；可用 `Span.textBackgroundStyle`（@11）、`Span.textShadow`、`graphics.text`（@12）做更精细排版；API 26 `fontTypefaces` 可用于自定义字体（运行时门控）；`displaySync`（@11）用于位图/动画刷新。HarmonyOS 6.1 的变量字体字重改进可用于粗体字幕（`graphics.text.fontWeight` 文档注明 6.1 起第三方可变字体支持字重）。
- **动效 / 视觉 / 触觉**: cue 切换默认无动画（防闪烁）；“字幕出现/消失”用 80ms opacity（可被 V-02 减少动效关闭）；面板打开 250ms 标准曲线；步进按钮轻触觉（`vibrator`，可关）。无 UI 的解析路径 N/A。
- **失败 / 降级**: 文件读取失败 → toast + 保留旧轨；编码错误 → 打开编码选择；有效 cue 为 0 → 错误态；>50% cue 非法 → 警告并只加载合法项；VTT 不支持 region/vertical → 默认底部居中；布局溢出 → 截断到 maxLines 并记诊断；性能不足 → 关闭阴影/描边，降为纯文本。
- **性能预算**: 解析 10k cue ≤80ms（模拟器，TaskPool）；活动 cue 查找 ≤0.05ms；cue 变化布局+绘制 ≤2ms（1080p，模拟器）；内存 ≤8MB/10k cue；seek 后 1 帧内恢复；连续 1000 次 seek 无泄漏/定时器堆积；漂移 ≤80ms。
- **测试与验收**: 片源：SRT（UTF-8 BOM/GBK/CRLF/2 位 ms/重叠/HTML 标签/超长行）、VTT（NOTE/STYLE/REGION/cue settings/实体）；操作：加载/切换/关闭/seek 1000 次/0.25x/4x/暂停 10min/切集；设备：模拟器 1080p30 H.264；通过阈值：无崩溃、无字幕错位 >80ms、无 ANR、内存增长 <5MB。真机字体/性能 D 未验收。
- **风险 / Spike**: overlay 与 XComponent 的 z-order/合成在模拟器与真机可能不同（Spike S-01-A）；VTT region/vertical 不完整；4x 下 `timeUpdate` 粒度不足（需 `getCurrentPresentationTimestamp`）；超长行/复杂 HTML 标签可能触发布局抖动。

### S-02 ASS/SSA 基础解析/渲染

- **优先级 / 里程碑**: P0 · M1-C。
- **验收等级**: E（基础子集）；复杂 ASS 的完整渲染见 S-14（D，M2）。
- **用户行为**: 选择 `.ass/.ssa` → 字幕按文件内样式显示（字体、字号、颜色、粗斜体、描边、阴影、对齐、位置）；不支持的特效（卡拉 OK、移动、裁剪、矢量绘图、模糊、旋转）被剥离但文本仍显示；面板提示“已简化复杂特效”；可开启“强制使用我的样式”覆盖 ASS 样式。
- **实现方案**: `AssParser` 解析 `[Script Info]`（`PlayResX/Y`、`WrapStyle`、`ScaledBorderAndShadow`）、`[V4 Styles]`/`[V4+ Styles]`（`Format:` 行 + `Style:` 行）、`[Events]`（`Dialogue:`/`Comment:`）。基础标签：`\N/\n/\h`、`\i \b \u \s`、`\c/\1c/\2c/\3c/\4c`、`\alpha/\1a`、`\fs`、`\bord`、`\shad`、`\an`、`\pos`、`\fad`、`\fscx/\fscy`（仅整体缩放）、`\q`。不支持：`\k/\K/\kf`、`\t`、`\move`、`\clip/\iclip`、`\p` 绘图、`\blur`、`\be`、`\org`、`\fr/\frz`、`\fax/\fay`、`\fn` 复杂字体回退。渲染：`Text`+`Span` 逐 run 应用样式；`textShadow` 近似描边/阴影（最多 4 个阴影）；`textBackgroundStyle` 做背景框；`\pos/\an` 转成 overlay 内偏移；`PlayRes` 到视口按比例缩放。样式表解析失败时用默认样式 + 行内标签。
- **HarmonyOS API**: `Span.fontColor/fontSize/fontStyle/fontWeight/decoration/textShadow/textBackgroundStyle/baselineOffset`（本机 SDK；`textBackgroundStyle` @11）；`graphics.text`（@12）可选用于 `Paragraph` 精确排版；`CanvasRenderingContext2D.strokeText`（@8）用于描边；`drawing.TextBlob`/`Paint.setStrokeWidth`（@11/8）作为 native 备选（stroke 路径需 Spike）；`font.getUIFontConfig()`（@11）做字体回退。无权限；设备限制：API20 无 `fontTypefaces`，用 `fontFamilies`；错误码：应用解析 `SUB_ASS_*`，字体注册 0–9（S-08）。
- **最佳实践**: 颜色是 ASS 的 `&HAABBGGRR`（BGR + alpha），必须转 RGBA；`\an` 1–9 与 `\pos` 组合要按锚点计算；`PlayRes` 缺失时用 384×288 默认；`WrapStyle` 0/2 的换行策略不同；`Comment` 行不渲染；未知标签剥离而不是整行丢弃；样式继承顺序为“默认 → Style → 行内”；CJK 字体缺失走 fallback。
- **最新特性**: `graphics.text.TextStyle.backgroundRect`（@12）、`textShadows`（@12）、`fontTypefaces`（@26）；`Span.textBackgroundStyle`（@11）；OpenHarmony 6.1 变量字体字重；API 26 的 `drawing.Typeface` 可直接喂 `fontTypefaces`。无系统 ASS 组件。
- **动效 / 视觉 / 触觉**: `\fad` 用 100–300ms opacity；`\fscx/\fscy` 只做静态缩放，不做动画；`\move` 降级为起点/终点静止；无触觉；面板开关/样式预览 250ms。减少动效时 `\fad` 立即切换。
- **失败 / 降级**: 复杂标签 → 剥离并统计；基础解析失败 → 尝试 UTF-8/编码重试；仍失败 → 纯文本提取（去 `{}` 标签）；libass 可用（M2）时提示“可切换完整渲染”；字体缺失 → 回退；颜色非法 → 白色；位置越界 → clamp 到安全区。
- **性能预算**: 解析 1MB/1000 events ≤120ms（TaskPool）；基础渲染 cue 变化 ≤4ms（1080p）；描边阴影 ≤2 层；内存 ≤12MB/1000 events；双 ASS basic ≤6ms（见 S-10）；不因未知标签导致每帧解析。
- **测试与验收**: 样本：标准 ASS（多 Style、`\an8`、`\pos`、`\c`、`\bord`、`\shad`、`\fad`）、SSA v4、CJK、1000 Dialogue、未知标签、坏 `Format:`、BGR 颜色、`PlayRes` 缺失；操作：加载/切换/强制样式/seek/倍速；通过：文本不丢、样式不串、无崩溃、无 >4ms 单次布局；复杂特效明确提示简化。完整 ASS/libass 见 S-14（D）。
- **风险 / Spike**: 基础子集与 libass 的视觉差异可能被用户认为“不支持 ASS”；描边用阴影近似在粗体/小字号下质量差；`\pos` + 多行 + 安全区冲突；ASS 嵌入字体/绘图的安全边界；SSA 旧格式变体。

### S-03 SMI/SUB best-effort

- **优先级 / 里程碑**: P0 · M1-C。
- **验收等级**: E（best-effort；不承诺全部变体）。
- **用户行为**: 选择 `.smi` 或 `.sub` → 能识别则显示；识别为 MicroDVD/SubViewer/SAMI 时按对应规则解析；无法识别（如二进制 VobSub 误选）给出“这是位图字幕，请使用 VobSub 轨道/转换”的提示；FPS 不对导致时间轴偏移时，面板可改 FPS（23.976/24/25/29.97/30）。
- **实现方案**: 嗅探：`<SAMI`/`<SYNC` → SMI；`{数字}{数字}` → MicroDVD；`[hh:mm:ss]` → SubViewer；二进制/`.idx` 同名 → VobSub（交给 S-12）。SMI 用容错 tokenizer（不是严格 XML）：提取 `<SYNC Start=...>`、`<P Class=...>`、`</SYNC>`，解析 `<STYLE>` 的 CSS class（颜色/字体/字号），支持多语言 Class（如 `ENCC`/`ZHCC`）；`Start` 为 ms，结束时间为下一个 SYNC。MicroDVD：`{startFrame}{endFrame}text`，`|` 换行，`{Y:i}`/`{y:i}` 样式；SubViewer：`[start][end]text`，`[br]` 换行。所有文本经 S-04 解码；HTML 实体解码；剥离标签。
- **HarmonyOS API**: `util.TextDecoder`（@7/12）；`fs.readSync`（@9）；`taskpool`（@9）；`Text`/`Span` 渲染（同 S-01）。无权限；无系统 SMI/SUB API；设备限制：全 API 可用；错误码：应用自定义 `SUB_SMI_*`/`SUB_SUB_*`。
- **最佳实践**: SMI 不是 XML，不能直接 `XmlPullParser` 强解析；MicroDVD 的帧率是元数据缺失时的最大误差源，必须允许用户覆盖；SMI 的 `Class` 多语言按用户语言选择，不要全部叠加；`&nbsp;` 转空格但要保留行内空格；坏文件跳过单条，不整文件失败。
- **最新特性**: 无新系统 API；沿用 TextDecoder/ArkUI。API 26 的字体/排版能力同 S-01。HarmonyOS 6.1 无 SMI 相关新增。
- **动效 / 视觉 / 触觉**: 同 S-01；FPS 选择器步进触觉；无额外动画。
- **失败 / 降级**: 未识别 → 错误提示 + 手动选格式/编码；SMI 变体不支持 → 尝试纯文本提取；MicroDVD FPS 错误 → 用户改 FPS 后重解析；二进制 `.sub` → 引导到 S-12；空文件 → 错误态；不崩溃。
- **性能预算**: 1MB SMI ≤100ms；MicroDVD 10k 行 ≤60ms；内存 ≤8MB；渲染同 S-01。
- **测试与验收**: 样本：SMI（GBK/Big5、多语言 Class、CSS、`&nbsp;`）、MicroDVD（23.976/25fps、`{Y:i}`、`|`）、SubViewer、二进制 `.sub` 误选、空/坏文件；通过：能识别的主流变体显示正确，不能识别的给出可执行提示，无崩溃。
- **风险 / Spike**: SMI 方言多（Ruby/多语言/滚动）；MicroDVD 帧率与丢帧；`.sub` 扩展名歧义（文本 vs VobSub）；SMI CSS 可能含 `url()`/脚本，必须剥离。

### S-04 字幕编码识别

- **优先级 / 里程碑**: P0 · M1-C。
- **验收等级**: E。
- **用户行为**: 加载字幕时自动识别 UTF-8/UTF-16/GBK/Big5/Shift-JIS 等；乱码时面板出现“编码”选择，实时预览前 3 条；选择后立即重载并记忆；状态栏/诊断显示识别结果与置信度。
- **实现方案**: `EncodingDetector`：BOM → 声明 → UTF-8 fatal 校验 → UTF-16 NUL 模式 → 传统编码评分（前 64KB）。评分维度：`U+FFFD` 数量、CJK 字符比例、中文常用字/标点命中、日文假名/韩文比例、控制字符比例。候选：`utf-8`、`utf-16le`、`utf-16be`、`gb18030`、`gbk`、`big5`、`shift_jis`、`euc-jp`、`euc-kr`、`iso-8859-1`。置信度 <0.8 时自动弹出选择；用户选择写回 S-11。保留原始字节用于重解码。
- **HarmonyOS API**: `util.TextDecoder.create(encoding, {fatal, ignoreBOM})`（@7/12）、`decodeToString`（@12）；`fs.readSync`（@9）；`taskpool`（@9）。TextDecoder 支持编码列表见 SDK 注释（gbk/gb18030/big5/euc-jp/iso-2022-jp/shift_jis/euc-kr/utf-16be/utf-16le/gb2312/iso-8859-1 等）。无权限；设备限制：TextDecoder 在 API20+ 可用；错误码：应用自定义 `SUB_ENC_*`。
- **最佳实践**: 不要依赖 `ignoreBOM` 的默认语义（SDK 注释称默认结果含 BOM），手动跳过 BOM；UTF-16 无 BOM 用 NUL 分布判断；GBK/Big5 仅靠编码合法性很难区分，必须用字符频率；Shift-JIS 与 GBK 的字节范围重叠，日文字符集命中是关键；探测只读前 64KB，避免大文件 IO；用户的编码选择优先于自动识别。
- **最新特性**: TextDecoder 编码集在本机 SDK 已覆盖所需传统编码；无 6.1/7 新增编码 API。API 26 无变化。无需 native iconv。
- **动效 / 视觉 / 触觉**: 编码选择面板 250ms 滑入；预览文本 100ms 淡入；选择成功轻触觉；无其他动画。
- **失败 / 降级**: 全部候选失败 → 提示“无法识别编码”，允许“按 UTF-8 强制加载”；UTF-32 → 不支持提示；二进制 → 拒绝；用户选错 → 重新解码，不修改原文件；记忆失败 → 仅本次生效。
- **性能预算**: 64KB 探测 ≤5ms；5MB 全量解码 ≤50ms（TaskPool）；内存 ≤2× 文件大小；不阻塞首帧；同一文件只探测一次（缓存）。
- **测试与验收**: 样本：UTF-8 BOM/无 BOM、UTF-16LE/BE BOM/无 BOM、GBK、GB18030、Big5、Shift-JIS、EUC-KR、ISO-8859-1、混合乱码、短文件（<100B）、空文件；通过：主流样本识别正确，歧义样本给出选择，无崩溃；用户覆盖生效并记忆。
- **风险 / Spike**: GBK/Big5/Shift-JIS 短文本歧义；TextDecoder 对某些非法序列的容错差异；BOM 语义与 Web 标准差异；UTF-32/GB18030 四字节生僻字覆盖；编码选择 UI 的 i18n。

### S-05 外挂字幕自动匹配

- **优先级 / 里程碑**: P0 · M1-C。
- **验收等级**: E（沙箱/媒体库目录可验收；外部 Picker URI 的兄弟目录访问受系统限制）。
- **用户行为**: 打开视频时，如果同目录存在字幕候选，面板显示“发现 N 条字幕”，按语言/格式/forced 排序；默认选最佳（可关闭自动加载）；多候选弹出选择；无候选显示“加载字幕文件”；隐私目录中的文件不出现。
- **实现方案**: `SubtitleMatcher` 在视频所在沙箱目录（媒体库导入目录）用 `fs.listFile` 扫描；只匹配已知扩展名 `.srt/.vtt/.ass/.ssa/.smi/.sub/.ttml/.dfxp/.sup/.idx`；basename 归一化（去视频扩展、去 `[]()` 发布组、小写）；语言后缀表：`zh/chs/chi/zh-cn/zh-hans/zh-hant/cht/zh-tw/en/eng/ja/jpn/ko/kor/fr/fre/de/ger/es/spa/ru/rus` + `forced/sdh/cc`；评分：basename 完全匹配 100、前缀匹配 70、语言匹配 +30（用户语言 +15）、格式优先级（用户偏好）、forced 标记、文件大小/编码置信度、mtime；取前 3 展示。外部 Picker 文件不做兄弟目录扫描（无目录权限），只允许手动选择；若视频 URI 本身来自沙箱库，则可扫。
- **HarmonyOS API**: `fs.listFile`（@9）、`fs.statSync`（@9）、`DocumentViewPicker.select`（@9）+ `DocumentSelectOptions.fileSuffixFilters`（@10）；`fileUri.getUriFromPath`（@10）；`preferences`/RDB 记忆；`taskpool`。无权限；若持久化 URI 使用 `FILE_ACCESS_PERSIST`（@11，normal，system_grant），见 X-01；设备限制：Picker 行为/URI 跨重启待验证；错误码：FileIO 13900002/13900020。
- **最佳实践**: 只扫用户显式导入的目录；不递归系统根/下载目录；隐私排除规则先于匹配（L-14）；扫描上限 5000 文件/深度 3；大小写不敏感但保留原路径；符号链接/路径穿越不跟随；自动加载只在“唯一最佳且分数≥阈值”时启用；多候选不自动猜。
- **最新特性**: API 26 无自动匹配 API；`DocumentViewPicker` 支持后缀过滤；`fs.listFile` 稳定。HarmonyOS 6.1/7 无新增；不依赖 HDS。
- **动效 / 视觉 / 触觉**: 候选列表从底部滑入 250ms；最佳候选高亮；选择轻触觉；加载中 skeleton 150ms 淡入。
- **失败 / 降级**: 目录不可读 → 手动选择；无候选 → 空态 + 文件选择；扫描超时 → 取消并显示部分结果；候选解析失败 → 标记“损坏”并跳过；隐私目录 → 完全不展示（不提示存在）。
- **性能预算**: 5000 文件扫描 ≤300ms（TaskPool，可取消）；匹配 ≤10ms；不阻塞首帧；内存 ≤4MB；不因自动匹配触发全库重扫。
- **测试与验收**: 目录：`movie.mp4` + `movie.zh.srt` + `movie.chs&eng.ass` + `movie.forced.srt` + 无关文件 + 隐私目录；场景：唯一最佳/多候选/无候选/损坏候选/外部 Picker/重命名/移动；通过：排序合理、隐私目录不出现、无权限申请、无 ANR。
- **风险 / Spike**: Picker URI 不提供目录列表（必须手动）；沙箱复制后路径变化导致指纹失效；语言后缀表覆盖不全；发布组命名复杂；隐私排除与扫描的边界。

### S-06 内嵌字幕轨发现/选择

- **优先级 / 里程碑**: P0 · M1-C（系统可暴露的轨道）；M2 补 MKV/MP4 抽取。
- **验收等级**: E（轨道 UI/选择路径）；C（容器内封字幕能力）；D（真机行为未验收）。
- **用户行为**: 打开含内封字幕的资源 → 字幕面板列出轨道（语言/名称/MIME/forced）；默认不自动选中（系统默认字幕轨不播放）；用户选择后显示；切换轨道无长时间黑屏；无字幕轨显示“无内封字幕，可加载外挂”；选择失败回滚并提示；DASH 有内置字幕时外挂入口置灰并说明。
- **实现方案**: AVPlayer `prepare` 后 `getTrackDescription()`；遍历返回项，按 `MD_KEY_TRACK_TYPE === MediaType.MEDIA_TYPE_SUBTITLE(2)` 过滤；读 `MD_KEY_TRACK_INDEX/CODEC_MIME/LANGUAGE/TRACK_NAME`；`selectTrack(index)`；`deselectTrack`；监听 `trackChange`/`trackInfoUpdate`；订阅 `subtitleUpdate` 拿文本，走 S-01 的渲染层（但样式来自 S-08 默认，不解析 ASS 样式）。官方承诺只覆盖 DASH WebVTT 内置；MKV/MP4 内封 ASS/SRT 走能力探测：如果返回项不含 subtitle 轨、或 `selectTrack` 失败、或成功但无 `subtitleUpdate`，判定“系统不支持”，提示外挂/转换。M1 Spike：`SubtitleDemuxer` 用 OH_AVDemuxer 枚举/读取字幕样本（本地 fd + HTTP DataSource），作为 M2 正式路径；不引入完整 Engine B 播放。
- **HarmonyOS API**: `getTrackDescription()`（@9）、`selectTrack()/deselectTrack()/getSelectedTracks()`（@12）、`getCurrentTrack(MediaType)`（@26）、`on('trackChange')/on('trackInfoUpdate')`（@12）、`on('subtitleUpdate')`（@12）、`PlaybackStrategy.preferredSubtitleLanguage`（@13）、`TrackSelectionFilter.preferredSubtitleLanguages`（@26）；`addSubtitleFromFd/Url`（@12，仅 SRT/VTT 外挂兼容路径）。错误：401、5400102、5400103、5400106。无权限。
- **最佳实践**: 字幕轨默认不选，不要假设系统自动选；`getTrackDescription` 必须在 prepared/playing/paused；切换前记录当前时间，失败回滚并恢复；DASH 内置字幕存在时不要调用外挂 API（会失败/冲突）；`subtitleUpdate` 只有一个订阅，切轨时复用；当前字幕轨用 `getCurrentTrack(MediaType.MEDIA_TYPE_SUBTITLE)`（@26）确认，API20 用 `trackChange` 事件/本地选择状态；不要在主线程解析大文本；切轨后清空旧 cue 与位图缓存；`preferredSubtitleLanguage` 只作提示。
- **最新特性**: API 26 `getCurrentTrack` + `TrackSelectionFilter.preferredSubtitleLanguages` 可做多语言偏好；API 23 原生 `AddFd/UrlSubtitleSource` 与字幕更新键；API 22 `OH_PLAYER_MD_KEY_HAS_SUBTITLE` 可快速判断有无字幕轨；API 20 设备需降级为单语言字符串/无 `getCurrentTrack`。无官方 SubtitleView。
- **动效 / 视觉 / 触觉**: 轨道列表底部面板 250ms；切轨时字幕 80ms 淡出/淡入；切轨按钮 loading；失败 toast；触觉轻。
- **失败 / 降级**: 无字幕轨 → 空态 + 外挂入口；`selectTrack` 5400102 → 回到原轨；选后无回调 → 判定不支持并提示；DASH 有内置字幕 → 外挂置灰；MKV/MP4 不支持 → 外挂/转换；切换超时 2s → 回滚；不崩溃。
- **性能预算**: `getTrackDescription` ≤50ms（prepared 后）；`selectTrack` ≤100ms；切轨中断 ≤200ms；无音频断音；字幕首条 ≤300ms；内存不随切轨增长（清缓存）。
- **测试与验收**: 片源：DASH+WebVTT、MP4 带 `tx3g/wvtt`（若系统暴露）、MKV 带 SRT/ASS/PGS、无字幕 MP4、多语言多轨；操作：列出/选择/取消/切换 100 次/seek 后切轨/暂停切轨/倍速切轨；通过：轨道列表准确、选择状态回显、失败回滚、无崩溃；MKV/MP4 结果记录为能力证据（待验证）。
- **风险 / Spike**: **P0 风险**：官方矩阵不含 MKV/MP4 内封字幕，S-06 的“MKV/MP4”预期可能无法由 AVPlayer 满足；AVDemuxer 是否能读字幕轨/ASS 负载待 Spike；`subtitleUpdate` 在 seek/倍速后的行为待验证；内封 ASS 样式丢失；DASH 内置字幕与外挂互斥。

### S-07 字幕延迟调整与记忆

- **优先级 / 里程碑**: P0 · M1-C。
- **验收等级**: E。
- **用户行为**: 字幕面板提供“字幕延迟” −/+（10ms 精细、50ms 常规、长按连续），显示当前值；调整立即生效；支持“重置为 0”；按文件记忆；与音频延迟（A-08）分开；正延迟字幕更晚、负延迟更早。
- **实现方案**: 自有文本轨：只改派生时间偏移 `cue.start + offset`，不重解析；二进制搜索用偏移后的时间；UI 立即刷新当前 cue。系统内封轨：`subtitleUpdate` 只给“当前文本”，正延迟可缓存文本并延时显示，负延迟无法提前获得未来文本；因此系统轨只承诺 `offset >= 0`，负延迟提示“需要抽取字幕轨/使用外挂”。M2 SubtitleDemuxer 抽取后，系统轨也走自有时间轴，支持双向。步进 10/50/100ms，范围 ±60s；长按 200ms 后连续，速度 10 步/秒。
- **HarmonyOS API**: `PlaybackClock`（03）、`getPlaybackPosition`（@18）、`getCurrentPresentationTimestamp`（@23）、`SubtitleClock`；`preferences`/RDB（S-11）；`vibrator`（@9，`ohos.permission.VIBRATE`）。无字幕专用 API；设备限制：系统内封轨依赖 S-06；错误码：应用自定义 `SUB_DELAY_*`，DB 失败仅本次不记忆。
- **最佳实践**: 延迟只影响显示，不改变视频时间；seek/倍速后保持偏移；切换字幕轨保留偏移（可配置“按语言记忆”）；不要用 `setTimeout` 累积误差；长时间运行用重锚；正延迟缓存要限制条数（防内存）；与双字幕各自独立偏移。
- **最新特性**: API 23 `getCurrentPresentationTimestamp`（µs）提升高倍速同步精度；API 18 `getPlaybackPosition` 兼容 API 20 以下；API 26 无字幕延迟 API。无系统新特性。
- **动效 / 视觉 / 触觉**: 数值滚动 150ms；步进轻触觉；长按连续时每 5 步一次触觉；重置时 100ms 回弹；无其他动画。
- **失败 / 降级**: 系统轨负延迟 → 提示限制，提供“抽取字幕轨/加载外挂”；偏移导致无 cue → 显示空，不报错；DB 写失败 → toast“仅本次生效”；偏移越界 → clamp ±60s；切轨丢失偏移 → 从记忆恢复。
- **性能预算**: 应用偏移 ≤1ms；当前 cue 重算 ≤0.1ms；100 次连续调整无卡顿/泄漏；长按 10 步/秒；内存无增长。
- **测试与验收**: 场景：+50ms/−50ms/±60s/0/长按/暂停调整/seek 后/倍速后/切轨后/双字幕独立；片源：SRT/VTT/ASS basic/内封 DASH WebVTT；通过：显示时间与设定一致（误差 ≤20ms）、记忆正确、负延迟限制有明确提示。
- **风险 / Spike**: 系统内封轨负延迟不可实现；`subtitleUpdate` 回调延迟本身可能 100–300ms（待验证），正延迟精度有限；与音频延迟叠加时用户困惑；4x 下偏移感知。

### S-08 字幕样式/字体/字号/颜色/描边/阴影/背景

- **优先级 / 里程碑**: P0 · M1-C。
- **验收等级**: E。
- **用户行为**: 字幕面板 → 样式：字体（系统字体列表/内置字体）、字号（相对视频高度）、颜色、不透明度、粗/斜/下划线、描边宽度/颜色、阴影、背景框（颜色/透明度/圆角/内边距）、对齐、位置、行距/字距、最大行数；实时预览；预设（默认/高对比/极简/影院）；“强制使用我的样式”覆盖 ASS；按文件记忆，可恢复全局默认。
- **实现方案**: `SubtitleStyleResolver`：全局默认 → 文件级 → 运行时；ASS 内联样式优先（除非 forceStyle）。渲染：`Text`+`Span` 应用 `fontColor/fontSize/fontWeight/fontStyle/decoration/textBackgroundStyle/textShadow`；描边优先用 Canvas/native `strokeText`/`Paint.setStrokeWidth`（质量），不可用时用 4 向 `textShadow`（radius 0，偏移 ±outlineWidth）近似；背景用 `textBackgroundStyle` 或外层半透明 Rect；位置用 `Stack` 偏移 + 安全区。字号按视频显示高度计算：`px = clamp(videoDisplayHeight * fontScalePct, 12vp, 96vp)`；默认 4.8%。字体通过 `UIContext.getFont().registerFont`（沙箱/rawfile）或 `graphics.text.FontCollection.loadFontSync`；系统字体用族名。
- **HarmonyOS API**: `Span.fontColor/fontSize/fontWeight/fontStyle/decoration/textShadow/textBackgroundStyle/baselineOffset`；`Text.textShadow`；`graphics.text.TextStyle.backgroundRect/textShadows/fontFamilies`（@12）、`fontTypefaces`（@26）；`CanvasRenderingContext2D.strokeText`（@8）；`drawing.TextBlob` + `Paint.setStrokeWidth`（@11/8，native 备选）；`graphics.text.getSystemFontFullNamesByType`（@14）、`getFontPathsByType`（@23）、`getFontDescriptorByFullName`（@14）；`font.getUIFontConfig`（@11）；`UIContext.Font.registerFont`（@10）；`graphics.text.FontCollection.loadFontSync`（@12）。`font.getSystemFontList` 仅 PC/2-in-1 生效，`getFontByName` 已 deprecated since 18；两者均不用于手机字体列表。无权限；设备限制：API20 无 `fontTypefaces`/`getFontPathsByType`；错误码：字体注册 0–9，样式解析失败回退默认。
- **最佳实践**: 字号用 px/vp 计算，避免系统字体缩放二次放大（`Span.fontSize` 数字单位是 fp，字幕建议传 `'52px'` 字符串）；默认白字 + 黑边 + 轻阴影，保证亮/暗画面可读；描边宽度随字号比例（默认 0.06×fontSize，1–6px）；背景框不宜全屏，避免遮挡；高对比预设要满足 WCAG 对比度（≥4.5:1）；系统字体缺失时回退 CJK 字体；字体枚举用 `getSystemFontFullNamesByType`，不要在手机上依赖返回空数组的 `getSystemFontList`；不要每次滑动都重建 FontCollection；字体注册失败不阻塞。
- **最新特性**: OpenHarmony 6.1 起第三方可变字体支持字重调整（`graphics.text.fontWeight` 文档）；API 26 `fontTypefaces` 可直接指定 Typeface；`font.getUIFontConfig` 提供 generic/fallback；HDS/材质不用于字幕本体，避免播放态重特效。API 20 无 `fontTypefaces`，降级 `fontFamilies`。
- **动效 / 视觉 / 触觉**: 样式面板 250ms 滑入；预览实时（≤16ms）；滑杆数值 100ms 跟随；选择字体/预设轻触觉；减少动效时面板直接出现；无模糊/光效（播放态禁用 V-12 类效果）。
- **失败 / 降级**: 字体加载失败 → 回退系统 CJK/内置 Noto；描边不可用 → 阴影近似；背景色非法 → 透明；样式 JSON 损坏 → 默认；性能不足 → 关闭阴影/背景，保留描边；用户强制样式导致 ASS 排版错位 → 提示可关闭。
- **性能预算**: 样式变更 ≤16ms 内生效；字体加载 ≤200ms/2MB（不阻塞播放）；描边文字 cue 变化 ≤4ms；背景框 ≤1ms；内存字体 ≤16MB；滑动预览不掉帧（模拟器 60fps）。
- **测试与验收**: 场景：字体切换/字号 2.5%–8%/颜色/描边 0–6px/阴影/背景/对齐/位置/行距/字距/最大行数/预设/强制样式/深色与亮色画面/高对比；片源：SRT/ASS basic/双字幕；通过：样式即时生效、无截断、字幕不超出安全区、字体缺失有回退、无崩溃。
- **风险 / Spike**: SDK 26 `Text` 无 textStroke，描边质量依赖 Canvas/native；系统字体文件可读性待验证；CJK 字体包体（Noto Sans CJK ~16–20MB）；字体授权（OFL/FTL）；高对比与 HDR 画面；字体缩放与无障碍冲突。

### S-09 字幕位置/安全区/行数/防重叠

- **优先级 / 里程碑**: P0 · M1-C。
- **验收等级**: E（模拟器可验收布局/安全区逻辑；折叠/多窗口/PiP 真机 D）。
- **用户行为**: 字幕默认在底部安全区上方；控制栏出现时上移；可拖动/滑杆调整垂直位置并吸附；横屏刘海/挖孔/手势区不遮挡；双字幕上下排列；最多 3 行（可配 1–4）；同时出现多条时自动堆叠，溢出时丢弃次要/ oldest；全屏/迷你/分屏切换后重新布局；PiP/投屏时 UI 明示“字幕不随画面显示”（M1）。
- **实现方案**: `SubtitleLayout` 输入：视频显示矩形（`videoDisplayWidth/Height`）、窗口安全区（`window.getWindowAvoidArea`）、控制栏高度/可见性、字幕行数/双字幕、用户位置；输出每条字幕的 `x/y/maxWidth/lineHeight/align`。底部基线 = 窗口底部 − 导航指示条 − 控制栏（可见时）− 用户边距（默认 8% 视频高，最小 24vp）；左右安全 = cutout + 16vp 手势区；最大宽度 90%；行高 = fontSize × 1.25；多 cue 按 start 排序向上堆叠，间距 4–8vp；超出可用高度时：先减副字幕到 1 行，再丢最旧 cue，最后 clamp 位置。窗口 `onAreaChange`/`window.on('windowSizeChange')` 重算；折叠/分屏使用同一套断点。
- **HarmonyOS API**: `window.getWindowAvoidArea(AvoidAreaType.TYPE_SYSTEM/CUTOUT/SYSTEM_GESTURE/NAVIGATION_INDICATOR)`（@9/7/9/11）、`on('avoidAreaChange')`；`AvoidAreaType.TYPE_FLOAT_NAVIGATION`（@26）；ArkUI `safeAreaPadding`/`expandSafeArea`；`Stack` + `position/offset`；`onAreaChange`；`display.getDefaultDisplaySync()`（@9）取屏幕尺寸/密度；`vibrator`（拖动吸附）。无权限；设备限制：折叠/多窗口/PiP 见 10/09；错误码：window 失败回退默认边距。
- **最佳实践**: 字幕不进入刘海/挖孔/手势区；控制栏可见时上移，隐藏后回落（150ms）；横屏左右安全区优先；不要用固定 px 适配所有设备；折叠/分屏/旋转必须重算；字幕层 `HitTestMode.None`，不拦截手势；拖动调整只在字幕设置模式启用，避免误触；双字幕总行数上限 5 行；ASS `\pos` 也要 clamp 到安全区。
- **最新特性**: API 26 `TYPE_FLOAT_NAVIGATION` 适配悬浮导航；`safeAreaPadding`/`expandSafeArea` 系统安全区；多窗口/折叠见 10；无字幕专用安全区 API。HDS/材质不参与。
- **动效 / 视觉 / 触觉**: 控制栏显隐时字幕 150ms `motion.exit` 曲线移动；拖动跟手 + 吸附 `motion.spring.snappy`（`springMotion(0.28, 0.82, 0)`，不写 duration）；到达安全区边界轻触觉；减少动效时立即切换；无模糊/光效。
- **失败 / 降级**: 安全区 API 失败 → 默认 24vp 边距；窗口尺寸异常 → 用视频矩形；行数溢出 → 截断并诊断；双字幕溢出 → 副字幕单行/隐藏；PiP/投屏 → 显示提示；旋转/折叠 → 1 帧内重排；不出现字幕跑出屏幕。
- **性能预算**: 布局重算 ≤1ms；窗口 resize 后 ≤16ms 完成；拖动 60fps；100 次旋转/分屏无泄漏；字幕区域绘制不超过屏幕面积 15%（背景框）。
- **测试与验收**: 设备/窗口：模拟器 phone 横竖屏、平板、分屏、折叠（若有）、2in1；场景：控制栏显隐/字幕 1–4 行/双字幕/长文本/ASS `\pos`/拖动/旋转/分屏/PiP（预期不显示）；通过：不遮挡关键 UI、不越安全区、无跳变、无手势冲突。
- **风险 / Spike**: PiP/投屏/截图不包含 UI overlay（待真机 C-09/C-05）；折叠悬停/多窗口安全区差异；`getWindowAvoidArea` 与 ArkUI `safeAreaPadding` 的坐标系（px vs vp）；字幕拖动与全局手势冲突。

### S-10 双字幕

- **优先级 / 里程碑**: P0 · M1-C/M1.5。
- **验收等级**: E（功能/布局）；D（双 ASS/真机性能未验收）。
- **用户行为**: 字幕面板开启“第二字幕” → 选择第二语言/文件 → 主字幕在下、副字幕在上（字号约 0.75×、透明度略低）；两条字幕各自延迟/样式/轨道；可快速切换/关闭副字幕；按文件记忆；双内封轨不支持时提示“需要外挂/抽取”。
- **实现方案**: `SubtitleCueTrack` 两个实例（primary/secondary），共享 `SubtitleClock`；`SubtitleLayout` 计算上下堆叠与总行数；渲染两个 `Text` 节点 + 各自 Span；主/副可分别为外挂文本、内封系统轨、M2 libass/位图。内封双轨：AVPlayer 同一时刻只选一条字幕轨（原生注释“原轨道失效”），因此不支持“两条内嵌字幕轨同时显示”；M1 第二轨必须外挂；M2 用 SubtitleDemuxer 抽取第二条。双 ASS：M1 两条都走 basic（≤6ms）；M2 libass 双实例/双 track，性能预算 12ms，超预算时副字幕降为纯文本。
- **HarmonyOS API**: 同 S-01/S-02/S-06/S-07/S-08；两个 `SubtitleClock` 调度器；`TaskPool` 并行解析；`displaySync` 可选；无系统双字幕 API。无权限；设备限制：双内封轨不支持，第二轨需外挂/抽取；错误码：第二轨加载失败按单轨降级。
- **最佳实践**: 两个轨道解析并行但渲染合并到一次布局；副字幕字号/行数上限更低；主副延迟独立；语言选择避免相同语言重复；双 ASS 时副字幕默认关闭特效；切轨只影响对应轨道；内存上限主 24MB + 副 12MB。
- **最新特性**: API 26 无原生双字幕；`TrackSelectionFilter` 只做偏好；HDS/材质无关。HarmonyOS 6.1/7 无新增；依赖自有渲染。
- **动效 / 视觉 / 触觉**: 副字幕开启/关闭 150ms 淡入淡出；主副位置重排 150ms；切换语言轻触觉；减少动效时立即。
- **失败 / 降级**: 第二轨加载失败 → 保留主字幕 + toast；双 ASS 超预算 → 副字幕简化；双内封不支持 → 提示；总行数溢出 → 副字幕单行/隐藏；内存压力 → 清副字幕缓存。
- **性能预算**: 双 SRT/VTT cue 变化 ≤4ms；双 ASS basic ≤6ms；双 ASS complex（libass）≤12ms/帧，超时降级；内存 ≤36MB；解析并行不阻塞主字幕首条 ≤300ms。
- **测试与验收**: 场景：主外挂+副外挂/主内封+副外挂/双 ASS basic/双 ASS complex（M2）/副字幕相同语言/延迟独立/seek/倍速/切集/内存压力；设备：模拟器 1080p30；通过：两条时间正确、布局不重叠、主字幕优先、无 >12ms 帧、无崩溃。真机双 ASS D 未验收。
- **风险 / Spike**: 双内封轨不可用；双 ASS 性能/内存；副字幕遮挡画面；字幕语言选择 UX；PiP/投屏双字幕不显示。

### S-11 字幕轨/延迟/样式按文件记忆

- **优先级 / 里程碑**: P0 · M1-C。
- **验收等级**: E。
- **用户行为**: 同一视频再次打开时自动恢复上次字幕轨（外挂路径/内封轨/语言）、主副延迟、样式、位置、编码、双字幕开关；文件移动/重命名后尽量通过指纹恢复；提供“清除本文件字幕记忆/清除全部”；隐私锁/隐私目录不记录。
- **实现方案**: `SubtitleRepository`：RDB `subtitle_pref`（ADR-011，`source_key` PK）+ `preferences` 全局默认；`source_key` 本地取 `file_id`（`SHA-256(相对路径 + size + mtime)`），网络源取去 token 的 `scheme://host/path`；外挂轨道存相对媒体库根路径/内容 URI + 文件 hash；内封存 `track_index` + `language` + `mime`（索引可能变，读取时重新匹配）；网络源存 URL + ETag/Last-Modified。写入节流 500ms；播放开始读取一次；迁移 schema version；隐私目录（L-14）跳过写入/读取；隐私锁下不显示“最近字幕”。
- **HarmonyOS API**: `relationalStore.getRdbStore/executeSql/insert/query`（@9）；`preferences.getPreferences/putSync/getSync/flush`（@9）；`file.hash`（@9）；`fs.statSync`（@9）；`fileUri`。无权限；RDB 在沙箱；建议 securityLevel S1；设备限制：API20+；错误码：DB/Preferences 失败回退内存，不阻塞播放。
- **最佳实践**: 不用文件名做唯一键；索引变化时按 language/mime 重新匹配；外挂文件被删除 → 清除对应记忆并提示一次；写入异步、失败不阻塞；DB 迁移失败回退默认；不存字幕正文（隐私/体积）；导出/备份（L-20）可选择是否包含字幕偏好；多用户/多设备不同步（Out）。
- **最新特性**: RDB/preferences 在 API 20 稳定；API 26 无字幕记忆 API；HarmonyOS 6.1/7 无新增。无 HDS。
- **动效 / 视觉 / 触觉**: 恢复成功无提示（沉浸）；清除记忆确认对话框；轻触觉；无其他动画。
- **失败 / 降级**: DB 打不开 → 用 preferences/内存；指纹变化 → 按路径+大小降级匹配；轨道索引失效 → 按语言/MIME；写入失败 → 本次不记忆；迁移失败 → 默认值 + 诊断；不崩溃。
- **性能预算**: 读取 ≤5ms；写入 ≤5ms（异步）；10k 行查询 ≤20ms；启动不因字幕记忆阻塞首帧；DB 大小 ≤5MB（10k 文件）。
- **测试与验收**: 场景：设置后重启/杀进程/换文件路径/重命名/删除外挂/换内封轨顺序/隐私目录/隐私锁/DB 迁移/清除；通过：恢复正确、失效有降级、无隐私泄漏、无 ANR。
- **风险 / Spike**: 指纹稳定性（mtime 变化）；内容 URI 持久化/重启行为（X-01/L-04）；轨道索引不稳定；DB 迁移；备份包含隐私路径。

### S-12 PGS/VobSub 位图字幕

- **优先级 / 里程碑**: P1 · M2。
- **验收等级**: E（功能可验收）；D（真机解码/渲染性能未验收）。
- **用户行为**: 打开含 PGS（`.sup`/MKV/TS 内嵌）或 VobSub（`.idx`+`.sub`/MKV 内嵌）的资源 → 字幕面板出现位图字幕轨；选择后显示图形字幕（位置/颜色/淡入淡出由位图自带）；可开关 forced；不显示时无空白遮挡；不支持时提示“位图字幕需要 M2/请转换”。
- **实现方案**: 旁路 `SubtitleDemuxer`：外部 `.sup` 用 FFmpeg `sup` demuxer + `pgssub` decoder；VobSub 外部用 `vobsub` demuxer（`.idx`+`.sub`）+ `dvdsub` decoder；MKV/TS 内嵌用 FFmpeg demux + 对应 decoder（Engine C 的 FFmpeg 依赖；不改变 Engine A 播放）。解码输出：palette + RLE bitmap + x/y/w/h + duration + forced；转 RGBA_8888 `PixelMap`，按显示矩形缩放/裁剪；用 `Image(PixelMap)` 或 Canvas `drawImage` 叠加。缓存：按 PTS/display set LRU 16 个/32MB；预解码下一 2s；seek 清空；forced 规则：仅显示 forced 或全部。PGS 动画（连续 display sets）按 24/30fps 刷新，迟到帧丢弃。VobSub 的 `.idx` 提供 palette/size/语言；`.sub` 是 MPEG-PS。
- **HarmonyOS API**: `image.createPixelMapSync(colors, {size, pixelFormat: RGBA_8888, alphaType})`（@12）；`Image(PixelMap)`；`Canvas.drawImage(PixelMap)`（@9/10）；FFmpeg demux/decode（LGPL，见 K-37）；NAPI；`displaySync`（@11）或 native 定时；`fs`/`http` 读取。无权限（本地）；网络/SMB 见 08；设备限制：位图解码性能 D 未验收；错误码：FFmpeg/应用自定义 `SUB_PGS_*`/`SUB_VOB_*`。
- **最佳实践**: 位图解码不要在主线程；PixelMap 复用/双缓冲；只绘制字幕矩形，不建全屏 4K RGBA；PGS 的 palette alpha 预乘处理；VobSub 的显示区域/缩放；forced 字幕默认只显示 forced（用户可切全部）；DRM 内容不截图/不导出；`.sub` 与 MicroDVD 同名歧义用内容嗅探。
- **最新特性**: 无系统位图字幕 API；依赖 FFmpeg/自研 decoder；API 26 `createEmptyPixelMap`/`createPixelMapSync` 可用；HDS/材质无关；HDR 下位图颜色未验收。
- **动效 / 视觉 / 触觉**: 位图字幕自身淡入淡出由 PGS 提供；UI 不额外动画；切换轨道 80ms 淡入；面板 250ms；轻触觉。
- **失败 / 降级**: 解码失败 → 跳过该 display set，连续失败 3 次隐藏轨道并提示；不支持的 PGS 变体 → 提示；缓存不足 → 降级为只保留当前；内存压力 → 清缓存；`.idx` 缺失 → 提示配对文件；不崩溃。
- **性能预算**: PGS display set 解码 ≤5ms（1080p）；blit ≤2ms；缓存命中 >90%；内存 ≤32MB；24fps 播放无 >1 帧/10s 丢失；seek 后首帧 ≤100ms。真机 D 未验收。
- **测试与验收**: 样本：PGS 1080p/720p、forced、动画、多 object、VobSub `.idx/.sub`、MKV 内嵌 PGS/VobSub、坏文件、缺 `.idx`；操作：加载/切换/seek/倍速/双字幕（第二轨位图）/内存压力；通过：位图位置/颜色正确、无残帧、无泄漏、无 ANR；性能记录（D）。
- **风险 / Spike**: 解码库选型/许可证；**12/K-37 已把 `sup,vobsub` demuxer 与 `pgssub,dvdsub` decoder 写入 allowlist（本轮修订）**；仍需 SBOM/许可证/样本回归证据。PGS 变体/4K；VobSub 分辨率/缩放；位图与 HDR/宽高比；内存/带宽；PiP/投屏不显示。

### S-13 TTML

- **优先级 / 里程碑**: P1 · M2。
- **验收等级**: E（外部 TTML/DFXP 功能）；D（DASH 分段 TTML 待验证）。
- **用户行为**: 选择 `.ttml/.dfxp/.xml` → 按 TTML 样式/区域显示；支持基本样式（颜色、字号、字体、对齐、背景、位置）、`<br/>`、时间格式；不支持的样式/动画降级；XML 非法/XXE 直接拒绝并提示；DASH 内嵌 TTML 暂不承诺。
- **实现方案**: `TtmlParser` 用 `xml.XmlPullParser`，`supportDoctype:false`、`ignoreNameSpace:false`；解析 `tt`/`head`/`styling`/`style`/`layout`/`region`/`body`/`div`/`p`/`span`/`br`；时间：`hh:mm:ss.mmm`、`hh:mm:ss:ff`（`ttp:frameRate`）、tick（`ttp:tickRate`）、`dur`；样式：`tts:color/backgroundColor/fontFamily/fontSize/fontStyle/fontWeight/textAlign/displayAlign/lineHeight/origin/extent/opacity/textDecoration`；百分比/px/cells 换算；`xml:lang`/`xml:space`；`region` 映射到安全区内的矩形；`p` 的 `begin/end/dur` 转 cue；`span` 转 run。安全：拒绝 `<!DOCTYPE`/`<!ENTITY`、外部实体、XInclude；深度 ≤64、节点 ≤100k、大小 ≤10MB；不加载 `url()`/外部字体。DASH 分段 TTML：M2 先支持外部完整文件；MPD 分段/`stpp` 轨道待 Spike（AVPlayer 不支持 TTML 内置）。
- **HarmonyOS API**: `xml.XmlPullParser`（@8）及 `ParseOptions`（@8；`attributeWithTagCallbackFunction` @20）；`util.TextDecoder`；`taskpool`；`Text`/`Span`/`graphics.text`；无权限；设备限制：DASH 分段 TTML 待验证；错误码：应用自定义 `SUB_TTML_*`/XML 解析错误。
- **最佳实践**: TTML 命名空间多（`tts`/`ttp`/`ttm`/`smpte`），属性按 localName + namespace 解析；时间基准（`media`/`smpte`/`clock`）要区分；`frameRateMultiplier`；`region` 百分比相对根容器；`fontSize` 的 `%` 相对父级；`displayAlign` 控制上下；不要用正则解析 XML；**XXE 必须在解析前做字节级预扫描拒 `<!DOCTYPE`/`<!ENTITY`/XInclude，再 `supportDoctype:false`**；`p` 重叠按开始时间排序。
- **最新特性**: API 20 `attributeWithTagCallbackFunction` 可简化属性解析；API 26 无 TTML 专用 API；HDS/材质无关；HarmonyOS 6.1/7 无新增。
- **动效 / 视觉 / 触觉**: TTML 动画（`set`/`animate`）暂不支持，静态样式；字幕出现/消失 80ms；面板 250ms；轻触觉。
- **失败 / 降级**: XML 非法 → 错误态；XXE/DOCTYPE → 拒绝并记安全日志（脱敏）；不支持样式 → 默认；时间解析失败 → 跳过该 cue；DASH 分段 → 提示不支持；区域超出安全区 → clamp；不崩溃。
- **性能预算**: 1MB TTML 解析 ≤150ms（TaskPool）；渲染同 S-01；内存 ≤12MB；XXE 检测 ≤1ms；不阻塞首帧。
- **测试与验收**: 样本：基本 TTML、DFXP、样式/区域/`br`、frameRate/tickRate、非法 XML、DOCTYPE/ENTITY、超深嵌套、DASH 分段（预期提示）；通过：合法文件正确显示、非法文件安全拒绝、无崩溃、无网络请求。
- **风险 / Spike**: TTML 规范大（IMSC/SMPTE-TT/EBU-TT），只做子集；DASH 分段/`stpp` 需要额外 demux；XXE/实体扩展；`xml:space`/换行；字体大小单位。

### S-14 完整 ASS/libass/字体子集

- **优先级 / 里程碑**: P1 · M2。
- **验收等级**: D（需真机性能/字体/渲染验收）；构建可行性 C/待验证。
- **用户行为**: 打开复杂 ASS（卡拉 OK、`\move`、`\clip`、`\p` 绘图、模糊、旋转、`\t` 动画）→ 选择“完整 ASS 渲染” → 特效接近桌面播放器；可回退“基础渲染”；字体缺失时提示并回退；嵌入字体（MKV 附件/ASS `[Fonts]`）自动加载；性能不足时降级。
- **实现方案**: Native `SubtitleRender` 模块（NAPI）：
  1. 构建 libass 0.17.x（ISC）+ FreeType（FTL）+ HarfBuzz（MIT）+ FriBidi（LGPL-2.1）；**12 §0.2 的 pin 表是本域唯一版本源，必须固定补丁号 + SHA256，并进 NOTICE/SBOM/NOTICE；未固定前不得把 S-14 写成可交付**；**默认关闭 fontconfig**，用 `ass_set_fonts(renderer, default_font, default_family, ASS_FONTPROVIDER_NONE, NULL, 0)` + `ass_add_font` 加载沙箱/内置字体；若需系统字体，Spike 读取 `font.getUIFontConfig().fontDir` 或 `graphics.text.getFontPathsByType(SystemFontType.ALL)`（@23）返回的路径，再 `ass_add_font`；读不到则只用内置。
  2. `ass_library_init/ass_renderer_init`；`ass_set_frame_size(videoW, videoH)`；`ass_set_margins`；`ass_set_use_margins`；`ass_set_font_scale`；`ass_set_line_spacing`；`ass_set_cache_limits`。
  3. ASS 文件/内封 ASS track → `ass_read_memory`/`ass_read_file`；嵌入字体 → `ass_add_font`。
  4. 每帧/每 16–33ms：`ass_render_frame(renderer, track, nowMs, &detectChange)` → `ASS_Image` 链表（RGBA + x/y/w/h/stride/color）；只合成字幕区域到双缓冲 RGBA `PixelMap`；UI 用 `Canvas.drawImage`/`Image` 提交；或 native Surface 层（M2 评估）。
  5. 时钟：`PlaybackClock` ms；seek 后 `ass_flush_events`/重设时间；暂停冻结；倍速按实际时间。
  6. 字体子集：构建期用 fonttools 子集化 Noto Sans CJK（GB2312/GBK + Big5 + JIS X 0208 + KS X 1001 + Latin），保留 OFL 许可；运行时 FreeType 缺字检测 → fallback 字体；包体目标 ≤8MB/字体，总 ≤20MB。
- **HarmonyOS API**: NAPI + `libnative_drawing`（可选）；`image.createPixelMapSync`；`Canvas.drawImage`；`font.getUIFontConfig`（@11）；`graphics.text.FontCollection`；`graphics.drawing.Typeface`；`taskpool`；`displaySync`。无权限；设备限制：libass 需 arm64-v8a/x86_64 构建，真机性能 D；错误码：字体注册 0–9，libass 加载失败回退 basic。原生库打包/ABI/SONAME 见 K-39。
- **最佳实践**: libass 渲染线程独立；不阻塞 UI/音频；只合成 dirty rect；双缓冲；限制 cache（`ass_set_cache_limits`）；字体加载失败回退；复杂 ASS 首帧可能慢，先显示基础文本再切完整；libass 的 `ASS_Image` 是“颜色 + 8-bit alpha coverage 位图”，按 `dst = src*alpha + dst*(1-alpha)` 合成，不要当预乘 RGBA；不要在主线程读字体/解析 ASS；LGPL 动态链接 + NOTICE/源码/重链接材料。
- **最新特性**: API 26 `fontTypefaces` 可用于 ArkUI 侧字体；libass 无 OHOS 官方 API；HDS/材质无关；HarmonyOS 6.1 变量字体可用于字体匹配；无系统 ASS 组件。降级：API 20 设备仅 `fontFamilies`，libass 仍可用自带字体。
- **动效 / 视觉 / 触觉**: 由 ASS 脚本驱动（`\fad/\move/\t/\k`）；UI 不额外加动画；切换“完整/基础”80ms 淡入；面板 250ms；轻触觉。
- **失败 / 降级**: libass 加载失败 → 基础 ASS；字体缺失 → fallback + 提示；渲染超时/内存 → 降分辨率/关闭特效/回基础；malformed ASS → libass 返回空 → 基础/纯文本；嵌入字体损坏 → 丢弃；不崩溃。
- **性能预算**: 1080p complex ASS `ass_render_frame` ≤8ms/帧（目标真机；模拟器仅功能）；init ≤300ms；内存 ≤48MB；字体加载 ≤300ms/字体；首条字幕 ≤500ms；连续 30min 无泄漏。D 未验收。
- **测试与验收**: 样本：karaoke、`\move`、`\clip`、`\p` 绘图、`\t`、模糊、旋转、嵌入字体、缺失字体、超大 ASS、坏 ASS；设备：真机（Kirin/骁龙）1080p/4K；通过：特效接近参考、无崩溃、CPU/内存/掉帧在预算内；模拟器只验功能。构建：arm64-v8a/x86_64、16KB 页、SONAME。
- **风险 / Spike**: **P0/高**：libass/freetype/harfbuzz/fribidi 在 OHOS 的构建与运行待验证；系统字体文件可读性；字体包体/授权；libass 性能；嵌入字体安全（FreeType CVE）；LGPL 合规；复杂 ASS 与 HDR/PiP/投屏的合成。

### S-15 字幕搜索/下载

- **优先级 / 里程碑**: P1 · M2。
- **验收等级**: D（网络/第三方 API/真机未验收）；C（提供方能力依赖）。
- **用户行为**: 播放器字幕面板 → “搜索字幕” → 自动带标题/文件名/哈希（需用户确认）→ 列表（语言/发布组/评分/下载量/格式）→ 预览前 3 条 → 下载 → 自动编码识别/加载 → 保存到沙箱并可分享；无结果/网络失败可重试；API key 缺失时引导配置；可关闭在线搜索。
- **实现方案**: `SubtitleProvider` 抽象；默认 OpenSubtitles REST（`/api/v1/subtitles`，`Api-Key` header，`User-Agent` 必填；支持 `moviehash`/`query`/`languages`；下载链接可能 gzip/zip）；中文提供方（Assrt/SubHD 等）仅在用户显式配置且有公开 API/ToS 时接入。`OpenSubtitlesHash`：文件大小 + 首 64KB + 尾 64KB 的 64 位小端累加；远程/SMB 无本地文件时不计算，改用文件名/标题。候选评分：语言精确 > 哈希匹配 > 发布组/标题 > 下载量/评分；下载后 S-04 编码识别、S-03/02/01 解析校验、失败可换候选。保存 `files/subtitles/<safeName>.<ext>`；来源/语言/哈希写入记忆。
- **HarmonyOS API**: `http.createHttp()`（@6）+ `HttpRequestOptions`（headers/method/connectTimeout/readTimeout）；`ohos.permission.INTERNET`（@9，normal，system_grant）；`GET_NETWORK_INFO`（@8，可选）；`Asset Store` 存 API key（X-05）；`fs` 写沙箱；`file.hash`；`preferences`。错误：HTTP 4xx/5xx、超时、DNS、TLS；应用自定义 `SUB_PROVIDER_*`。
- **最佳实践**: 仅 HTTPS；证书校验；限制重定向到 HTTPS；响应 ≤10MB；超时 10s；重试指数退避 3 次；不把 API key/字幕文本写日志；下载文件名 sanitize；压缩包防 zip-slip；下载后校验大小/扩展名；预览只显示前 3 条；不自动上传媒体；提供方 ToS/attribution；用户可关闭并清除历史。
- **最新特性**: API 26 无字幕搜索 API；Network Kit 稳定；HDS/材质无关；HarmonyOS 6.1/7 无新增。API 20 兼容。
- **动效 / 视觉 / 触觉**: 搜索 sheet 250ms 滑入；骨架屏 150ms；下载进度条；成功轻触觉；失败重试按钮；减少动效时直接显示。
- **失败 / 降级**: 无网络 → 离线提示 + 手动；无结果 → 建议换关键词/语言；API key 无效 → 引导；429 → 退避；下载损坏 → 换候选/提示；编码失败 → 手动；提供方不可用 → 隐藏该源；不阻塞播放。
- **性能预算**: 搜索请求 10s 超时；首屏结果 ≤1s（网络正常）；下载 5MB ≤10s；解析校验 ≤200ms；播放不中断；内存 ≤8MB。
- **测试与验收**: Mock provider：正常/空/429/500/超时/坏 zip/超大文件/非 UTF-8；真实 provider（若可用）：哈希匹配/语言过滤/下载/加载；隐私：确认后才发送哈希；通过：错误可恢复、无崩溃、无密钥泄漏、无播放卡顿。真机/第三方 D 未验收。
- **风险 / Spike**: 第三方 API/ToS/限流/密钥；中文源可用性；哈希隐私；版权/授权；下载内容安全；提供方变更。

### S-16 弹幕

- **优先级 / 里程碑**: P2 · M3。
- **验收等级**: E（功能/性能可在模拟器验证；真机 D 未验收）。
- **用户行为**: 打开弹幕开关 → 用户提供的弹幕文件/源加载 → 评论从右向左滚动（或顶部/底部固定）；可调字号/透明度/速度/显示区域/密度；屏蔽词/用户；暂停/恢复/seek 同步；关闭后消失；无源时提示；版权/来源说明。
- **实现方案**: `DanmakuSource` 支持本地 XML（B 站 `<d p="time,mode,size,color,...">text</d>`）、JSON、ASS?（不推荐）；M3 可选网络源（仅用户配置）。`DanmakuEngine`：按时间排序，轨道分配（scroll/top/bottom），碰撞检测（估计文本宽度/轨道占用时间），密度上限（同屏 200 条），滚动时长 8–12s；渲染用 Canvas 或自定义 `Text` 节点池；暂停冻结；seek 重算；倍速调整滚动速度；屏蔽词/用户过滤；透明度/字号/区域；内存 LRU。
- **HarmonyOS API**: `CanvasRenderingContext2D`/`displaySync`（@11）；`taskpool` 解析；`Text`/`Span` 可选；`fs`/`http`；无系统弹幕 API；无权限（网络源需 `ohos.permission.INTERNET`）；设备限制：性能 D 未验收；错误码：应用自定义 `SUB_DANMAKU_*`。
- **最佳实践**: 不在 UI 线程解析大 XML；节点池复用；只绘制可见弹幕；限制同屏数量/轨道数；文本测量缓存；暂停/seek 清空过期；不执行弹幕 HTML；来源标注；版权边界（仅用户提供/公开 API，不内置内容）；性能不足降密度/关闭描边。
- **最新特性**: API 26 无弹幕 API；Canvas/displaySync 可用；HDS/材质无关；HarmonyOS 6.1/7 无新增。
- **动效 / 视觉 / 触觉**: 滚动 8–12s 线性；顶部/底部固定 3–5s；开关 150ms 淡入；密度/速度面板 250ms；轻触觉；减少动效时减少滚动/关闭。
- **失败 / 降级**: 源解析失败 → 空态；过载 → 降密度/丢最旧；seek → 清屏重算；性能不足 → 关闭描边/减少轨道；网络失败 → 离线；不崩溃。
- **性能预算**: 同屏 200 条 ≤4ms/帧（模拟器）；1000 条/分钟解析 ≤100ms；内存 ≤16MB；暂停/恢复 ≤1 帧；CPU 不导致视频掉帧。
- **测试与验收**: 样本：B 站 XML（多模式/颜色/字号）、JSON、超大文件、坏 XML、屏蔽词、seek/倍速/暂停；通过：滚动平滑、无重叠/穿透、密度可控、无崩溃；真机 D 未验收。
- **风险 / Spike**: 弹幕源版权/ToS；渲染性能；碰撞算法；与字幕/控制栏遮挡；网络源合规。

### S-17 AI 字幕翻译

- **优先级 / 里程碑**: P2 · M3。
- **验收等级**: C（提供方/成本/隐私依赖）；E（功能可模拟）。
- **用户行为**: 字幕面板 → “翻译字幕” → 选择目标语言 → 明确提示“将把字幕文本发送到云端/使用端侧模型” → 生成翻译轨（可主/副显示）→ 翻译中显示进度/占位；失败保留原字幕；可关闭/删除翻译轨；不默认开启、不默认上传。
- **实现方案**: `TranslationProvider` 抽象：云端（用户自备 endpoint/API key，HTTPS；批量 cue，保留时间轴/样式标签/占位符；限流/重试/缓存）；端侧（MindSpore Lite + NMT 模型，模型体积/授权/性能待验证；本机 HMS 无 Translation Kit，`@hms.ai.nlp.textProcessing` 只做分词）。翻译结果生成新的 `SubtitleCueTrack`（同 cue 时间，text 替换），可保留原文做双字幕；样式继承（ASS 标签不翻译，只翻译可见文本）。成本/字符数预估；隐私同意；不记录文本日志。
- **HarmonyOS API**: `http.createHttp`（@6）+ `ohos.permission.INTERNET`；`Asset Store`（X-05）存 key；`@ohos.ai.mindSporeLite`（若端侧）；`taskpool`；`Text`/`Span`；无 HMS 翻译 Kit（已核对 hms/ets/api 无 Translation）；设备限制：端侧模型 C/待验证；错误码：网络/配额/鉴权/内容过滤，应用自定义 `SUB_TRANS_*`。
- **最佳实践**: 显式同意；最小化上传（只传 cue 文本，不传媒体/路径）；批量 ≤20 cue/请求；保留占位符/换行/ASS override 标签；字幕文本按“数据”传给翻译 API，不拼入系统提示，防提示注入；限流；失败回退原文；翻译轨标注“机器翻译”；不承诺准确率；API key 不入日志；可删除翻译缓存；成本提示。
- **最新特性**: 无系统翻译 API；端侧 MindSpore Lite 能力依赖设备/模型；HarmonyOS 6.1/7 无字幕翻译新增；HDS/材质无关。
- **动效 / 视觉 / 触觉**: 翻译进度条/占位 150ms；完成淡入；失败重试；轻触觉；不阻塞播放。
- **失败 / 降级**: 网络/配额 → 原文 + 提示；端侧模型不可用 → 关闭端侧选项；翻译质量差 → 用户可删；隐私拒绝 → 不启用；超时 → 取消；不崩溃。
- **性能预算**: 首批 ≤3s（网络正常）；不阻塞播放；单文件 1000 cue 分批；内存 ≤8MB；端侧首 token ≤1s（待验证）。
- **测试与验收**: Mock provider：正常/限流/超时/内容过滤/坏响应；隐私：未同意不发送；样式：ASS 标签保留；双字幕显示；通过：翻译轨时间正确、失败回退、无密钥泄漏、无播放卡顿。真机/第三方 C 未验收。
- **风险 / Spike**: 提供方/成本/隐私/合规；翻译准确率；端侧模型体积/授权；字幕文本敏感；内容过滤；与 S-15 的 provider 复用。

## 5. 横向要求

### 5.1 动效 / 视觉 / 触觉汇总

| 场景 | 规格 | 降级 |
|---|---|---|
| 字幕出现/消失 | 80ms opacity，标准曲线 | 减少动效 → 立即 |
| 字幕面板 | 250ms 滑入/滑出 | 减少动效 → 立即 |
| 控制栏显隐联动字幕上移 | 150ms | 减少动效 → 立即 |
| 延迟/样式步进 | 数值滚动 150ms + 轻触觉 | 关闭触觉 |
| 拖动字幕位置 | 跟手 + `motion.spring.snappy` 吸附（不写 duration） | 减少动效 → 直接吸附 |
| 双字幕开关 | 150ms 淡入淡出 | 立即 |
| 编码/轨道/候选列表 | 250ms 滑入 + 100ms 淡入 | 立即 |
| 搜索/翻译进度 | 150ms 骨架/进度 | 静态 |
| 位图字幕 | 由 PGS 自带淡入淡出；UI 不加 | — |

- 播放态禁止 blur/大阴影/点光源等 GPU 重特效（V-12/V-13）；字幕本体不使用 HDS 材质。
- 触觉仅在用户主动操作（步进/吸附/选择）触发，可全局关闭（G-19）。

### 5.2 无障碍 / i18n

- 字幕层默认 `HitTestMode.None`，不抢读屏焦点；字幕文本不作为可聚焦节点，避免读屏反复朗读。
- 提供“字幕朗读”开关（默认关）；开启后按 cue 节流（≤1 条/2s），走 TTS（Core Speech Kit），不与字幕渲染耦合。
- 字号支持系统字体缩放：`Configuration.fontSizeScale`（@12）用于 UI；字幕字号默认按视频高度，不随系统缩放，提供“跟随系统字体大小”开关（上限 1.5×）。
- 高对比：提供高对比预设；不依赖系统高对比 API（待验证 T-04）。
- i18n：字幕菜单/语言名/错误文案外置；字幕文件本身按 BCP-47 语言标签；CJK 换行/标点挤压；RTL 字幕用 `direction`/`textAlign` 自动；不翻译用户字幕内容（除 S-17 显式操作）。
- 文件名编码与字幕文本编码分开处理（T-01/T-02）。

### 5.3 性能预算汇总

| 指标 | 目标 | 证据等级 |
|---|---|---|
| SRT/VTT cue 变化渲染 | ≤2ms/次（1080p，模拟器） | E |
| ASS basic cue 变化 | ≤4ms/次（1080p，模拟器） | E |
| ASS complex (libass) | ≤8ms/帧（1080p，真机目标） | D 未验收 |
| 双字幕 basic/ complex | ≤6ms / ≤12ms | E / D |
| PGS/VobSub decode + blit | ≤5ms + ≤2ms | D 未验收 |
| 解析 10k SRT cue | ≤80ms（TaskPool，模拟器） | E |
| 编码探测 64KB | ≤5ms | E |
| 自动匹配 5000 文件 | ≤300ms，可取消 | E |
| 内存（字幕索引+缓存） | ≤24MB（单轨）/ ≤36MB（双轨） | E |
| 漂移 | ≤80ms（重锚阈值） | E |
| 播放中断 | 字幕操作不导致音频断音/视频停顿 >1 帧 | E |

测量：DevEco Profiler / SmartPerf-Host / hitrace；埋点 `hiTraceMeter`；模拟器只做功能与相对回归，真机 D 才能宣称性能达标（T-11/T-13）。

### 5.4 测试矩阵（与 94 协同）

| 维度 | 样本 |
|---|---|
| 格式 | SRT/VTT/ASS/SSA/SMI/MicroDVD/SubViewer/TTML/PGS/VobSub/内封轨 |
| 编码 | UTF-8 BOM/无 BOM、UTF-16LE/BE、GBK、GB18030、Big5、Shift-JIS、EUC-KR、坏文件 |
| 内容 | 重叠 cue、超长行、多语言、CJK、RTL、HTML/CSS/XML 实体、坏标签、空文件、10 万行压力 |
| 操作 | 加载/切换/关闭/双字幕/延迟/样式/位置/编码/seek 1000 次/0.25x/4x/暂停 10min/切集/旋转/分屏/折叠/后台/PiP/投屏 |
| 设备 | 模拟器 1080p30 H.264；真机 phone/tablet/2in1/折叠（D） |
| 网络 | 本地/HTTP/HLS/DASH/SMB（M2）；超时/断网/限速/证书错误 |
| 安全 | XXE、DOCTYPE、zip-slip、超大字幕、恶意字体、路径穿越、日志脱敏 |

### 5.5 设备分级 / 自动降级（T-12）

- **低端/低内存**：关闭描边阴影/背景框；单字幕默认；ASS basic 优先；位图缓存 ≤16MB；libass 关闭或降分辨率。
- **中端**：SRT/VTT/ASS basic + 双字幕；PGS/VobSub；libass 可选。
- **高端**：完整 libass/复杂特效/双 ASS/4K 位图；仍需 8ms 预算。
- 降级必须用户可见（“已简化字幕特效以保持流畅”），且可手动恢复；不得静默丢字幕。

## 6. 风险与 Spike

### 6.1 P0 风险

| # | 风险 | 影响 | 处置 |
|---|---|---|---|
| SUB-R01 | AVPlayer 官方只承诺 SRT/VTT 外挂 + DASH WebVTT 内置；MKV/MP4 内封 ASS/SRT 不在矩阵 | S-06 的 MKV/MP4 预期可能落空；P0 验收不完整 | M1 Spike `SubtitleDemuxer`（OH_AVDemuxer）；UI 明确能力；外挂/提取降级 |
| SUB-R02 | 外挂字幕只能在播放前设置；系统轨只给当前文本 | 播放中换字幕/双字幕/负延迟/复杂样式受系统路径限制 | M1 自有 ArkTS 引擎为主；系统路径仅兼容；不承诺系统热切换 |
| SUB-R03 | 字幕 overlay 是 UI 层，不是视频 Surface | PiP/投屏/录屏可能不显示字幕；投屏端无法带外挂字幕 | M1 明确不承诺；M2 评估 native 合成；C-05/C-09/C-10 真机验证 |
| SUB-R04 | 系统字体文件可读性/授权不确定；CJK 字体包体大 | S-08/S-14 字体回退/包体/许可证风险 | 内置 Noto Sans CJK（OFL）+ 子集；Spike 系统字体读取；许可证评审 |
| SUB-R05 | libass/freetype/harfbuzz/fribidi 的 OHOS 构建/性能未验证 | S-14 可能延期或降级 | M0.5/M2 Spike；tpc_c_cplusplus 参考；失败保留 basic |
| SUB-R06 | 位图字幕解码库/许可证/性能未验证 | S-12 可能延期 | FFmpeg pgssub/dvdsub（LGPL）构建确认；失败提示转换 |
| SUB-R07 | 编码 GBK/Big5/Shift-JIS 短文本歧义 | 乱码/用户困惑 | 置信度阈值 + 用户选择 + 记忆；预览 |
| SUB-R08 | 自动匹配受 Picker/沙箱目录限制 | S-05 只能覆盖媒体库目录 | 外部文件手动选择；不申请宽泛存储权限 |
| SUB-R09 | 第三方字幕源/AI 翻译的 ToS/隐私/成本 | S-15/S-17 不可用或合规风险 | 用户显式配置/同意；不内置凭据；默认关闭 |
| SUB-R10 | 复杂 ASS/双 ASS/4K 位图性能/内存 | 掉帧/发热/OOM | 预算/降级/缓存上限；真机 D 验收 |

### 6.2 Spike 列表

1. **S-01-A**：XComponent(SURFACE) 上 ArkUI `Text`/`Canvas` overlay 的 z-order、透明、旋转、Surface 重建行为（模拟器 + 真机）。
2. **S-06-A**：AVPlayer 对 MKV/MP4 内封 SRT/ASS 的 `getTrackDescription`/`selectTrack`/`subtitleUpdate` 行为矩阵。
3. **S-06-B**：OH_AVDemuxer 对 MKV/MP4/TS 字幕轨的枚举/读取；ASS/SRT 负载是否原样；PGS 轨是否可读。
4. **S-08-A**：读 `font.getUIFontConfig().fontDir` / `graphics.text.getFontPathsByType(SystemFontType.ALL)` 返回的系统字体文件（ArkTS `fs`/native `open`）是否成功；失败则只用内置字体。
5. **S-14-A**：libass 无 fontconfig（`ASS_FONTPROVIDER_NONE` + `ass_add_font`）在 OHOS 的构建/运行；NAPI + PixelMap 合成；1080p complex 性能。
6. **S-12-A**：FFmpeg pgssub/dvdsub 在 OHOS 的解码/许可/性能；PGS 4K/forced/VobSub 缩放。
7. **S-09-A**：PiP/投屏/录屏是否包含 UI 字幕层；投屏端是否能接收外挂字幕（预期否）。
8. **S-15-A**：OpenSubtitles/中文源 API 可用性、ToS、限流、哈希匹配。
9. **S-17-A**：云端翻译/端侧 MindSpore Lite NMT 的可用性、成本、隐私。

### 6.3 未解决项（必须在 review/实现前关闭）

1. MKV/MP4 内封字幕轨在 AVPlayer 与 AVDemuxer 的实际行为。
2. `subtitleUpdate` 在 seek/倍速/暂停/切轨后的触发时机与文本完整性。
3. `addSubtitleFromFd/Url` 对 URL 视频源、非 fdSrc、播放中调用的精确状态约束。
4. 系统字体文件可读性；libass 无 fontconfig 的字体匹配质量。
5. PiP/投屏/录屏字幕合成路径。
6. PGS/VobSub FFmpeg 解码器在 LGPL 配置下的可用性。
7. HDR 下字幕亮度/色彩匹配。
8. 第三方字幕源/AI 翻译合规。
9. 双 ASS/4K 位图的真机性能。
10. TTML DASH 分段/`stpp` 支持边界。

## 7. Review 记录

### 7.1 自检（2026-11-09）

| 检查 | 方法 | 结果 |
|---|---|---|
| 覆盖 S-01..S-17 | 逐条对照 `00-feature-inventory.md` 2.5 节 | 17/17 有独立条目；无合并/遗漏 |
| 模板字段 | 每条检查 12 个固定字段 | 17/17 均含优先级/等级/用户行为/实现/API/最佳实践/最新特性/动效/失败/性能/测试/风险 |
| API @since | 逐项对照本机 SDK 26 的 d.ts/头文件 | `addSubtitleFromFd/Url` 12、`subtitleUpdate` 12、`MEDIA_TYPE_SUBTITLE` 12、`getTrackDescription` 9、`selectTrack` 12、`getCurrentTrack` 26、`getPlaybackPosition` 18、`getCurrentPresentationTimestamp` 23、`TrackSelectionFilter` 26、`fontTypefaces` 26、`getUIFontConfig` 11、`TextDecoder` 7/12、`Span.textBackgroundStyle` 11、`canvas.strokeText` 8、`XmlPullParser` 8、`displaySync` 11、`createPixelMapSync` 12、`AvoidAreaType.TYPE_FLOAT_NAVIGATION` 26 |
| 官方字幕矩阵 | OpenHarmony `media-kit-intro.md` 与华为 guide 交叉核对 | srt/vtt 外挂、webvtt DASH 内置；DASH 内置时禁止外挂；无 ASS/PGS |
| 虚构 API 排除 | grep `SubtitleView/SubtitleTrack/createTrack/SubtitleFormat` | 0 命中；已在 1.1 明确禁止 |
| 权限 | `PermissionDefinitions.json` | INTERNET @9、GET_NETWORK_INFO @8、FILE_ACCESS_PERSIST @11、VIBRATE @7；字幕核心无权限 |
| 错误码 | SDK 注释 | 字幕 API：401/5400102；轨道：5400102/5400103/5400106；字体注册：0–9；网络 HTTP 自定义 |
| 无真机口径 | 全文检索“未验收/待验证” | D/C 项均标注；未把模拟器结果外推 |
| 安全 | 逐条检查字幕输入/XML/路径/网络/字体 | XXE/DOCTYPE、zip-slip、路径穿越、超大字幕、恶意字体、日志脱敏均有处置 |
| 性能/验收 | 每条有预算和测试矩阵 | 17/17 有量化或可执行阈值 |
| 许可证 | libass/FreeType/HarfBuzz/FriBidi/FFmpeg/Noto | 已在 S-14/S-12 标注；需 12/11 文档最终 SBOM |

### 7.2 自检发现与修复

| # | 发现 | 严重度 | 修复 |
|---|---|---|---|
| SF-01 | 初稿曾按社区文章设想 `SubtitleView/SubtitleTrack` | P0 | 已删除；本机 SDK 26 grep 0 命中；明确写“不存在” |
| SF-02 | 初稿把 `addSubtitleFromFd` 当作 ASS/双字幕主路径 | P0 | 改为 M1 自有 ArkTS 引擎；系统路径仅 SRT/VTT 兼容 |
| SF-03 | 初稿把“MKV 内封字幕”写成 AVPlayer 已支持 | P0 | 改为官方矩阵只承诺 DASH WebVTT；MKV/MP4 标 C/待验证 + SubtitleDemuxer Spike |
| SF-04 | 初稿假设字幕 overlay 会出现在 PiP/投屏 | P0 | 改为 M1 不承诺；S-09/6.1 风险；待真机 |
| SF-05 | 初稿用 fontconfig 作为 libass 必选 | P1 | 改为默认无 fontconfig（`ASS_FONTPROVIDER_NONE` + `ass_add_font`），fontconfig 仅可选 |
| SF-06 | 初稿未区分 `.sub` 文本/位图 | P1 | S-03/S-12 增加嗅探与分流 |
| SF-07 | 初稿把 `Text` 描边写成内置 | P1 | 改为 Canvas/native 或 4 向阴影近似；注明 SDK 26 无 textStroke |
| SF-08 | 初稿缺少系统轨负延迟限制 | P1 | S-07 明确正/负延迟差异与降级 |
| SF-09 | 初稿未写 Picker 目录限制 | P1 | S-05 明确只扫沙箱库；外部手动 |
| SF-10 | 初稿未写 DASH 内置与外挂互斥 | P1 | S-06/2.1 明确 |

### 7.3 红队抽查（本域 10 项）

| 抽查 ID | 问题 | 证据位置 | 结论 |
|---|---|---|---|
| S-01 | SRT 2 位毫秒/重叠/100 小时以上怎么处理？ | S-01 实现方案/失败降级/测试 | 2 位毫秒按 ×10 补齐；重叠按 start 排序堆叠；小时字段不设上限，解析为 ms |
| S-02 | ASS 的 BGR/alpha 颜色如何转？ | S-02 最佳实践 | `&HAABBGGRR` → RGBA；`\1c` 等通道分别处理；测试含 BGR 样本 |
| S-04 | GBK 与 Big5 短文本如何区分？ | S-04 实现方案 | 字符频率评分 + 置信度阈值 + 用户选择；不承诺 100% 自动 |
| S-06 | MKV 内封 ASS 能不能直接播？ | 1.1/2.1/S-06 风险 | 官方矩阵无承诺；标 C/待验证；SubtitleDemuxer Spike |
| S-09 | PiP 里字幕会显示吗？ | S-09 风险/6.1 SUB-R03 | UI overlay 不是 Surface；M1 不承诺；待 C-09 真机 |
| S-12 | PGS 用什么解码/许可？ | S-12 实现/8.4 | FFmpeg `pgssub`/`dvdsub`，LGPL；构建配置待确认 |
| S-14 | 系统字体能否给 libass 用？ | 2.5/S-14/S-08-A | `getFontPathsByType` @23 返回路径；可读性待 Spike；失败用内置 Noto |
| S-15 | 字幕匹配哈希怎么算？ | S-15 实现方案 | OpenSubtitles hash：size + 首尾 64KB 的 64 位小端累加 |
| S-16 | 弹幕同屏 200 条性能？ | S-16 性能预算 | ≤4ms/帧（模拟器）；真机 D 未验收 |
| S-17 | 翻译会不会默认上传字幕？ | S-17 用户行为/最佳实践 | 默认关闭；显式同意；只传 cue 文本；不写日志 |

### 7.4 独立审核记录（2026-11-10 已执行；见 `docs/REVIEWS.md`）

- 按 README 第 5 节：技术准确性（API/@since/权限/错误码）、完备性（17/17）、动效/视觉、安全/合规（XXE/字体/LGPL/字体授权）、产品（OPlayer/MX/VLC/nPlayer/Infuse/Kodi/PotPlayer 字幕功能对照）、红队随机抽查。
- 独立 review 必须给出 P0/P1/P2；P0/P1 清零后才能进入实现。
- 本文档不替代真机验收；所有 D/C 项保持“未验收/待验证”。

## 8. 参考与证据

### 8.1 本机 SDK（API 26.0.0.105，已逐项 grep）

- `E:\Program Files\Huawei\DevEco Studio\sdk\default\openharmony\ets\api\@ohos.multimedia.media.d.ts`
  - `addSubtitleFromFd` L2511、`addSubtitleFromUrl` L2524、`subtitleUpdate` L3739、`SubtitleInfo` L4826、`MEDIA_TYPE_SUBTITLE` L6945、`MediaDescriptionKey` L6996、`TrackSelectionFilter` L1689/L1822、`preferredSubtitleLanguage` L4694、`getCurrentTrack` L2454、`getPlaybackPosition` L2671、`getCurrentPresentationTimestamp` L2683、`setPlaybackRate` L3133。
- `...\native\sysroot\usr\include\multimedia\player_framework\avplayer.h`
  - `OH_AVPlayer_SelectTrack` L496、`OH_AVPlayer_AddFdSubtitleSource` L674、`OH_AVPlayer_AddUrlSubtitleSource` L690、`OH_AVPlaybackStrategy_SetPreferredSubtitleLanguage` L945。
- `...\player_framework\native_avcodec_base.h`
  - `OH_AVCODEC_MIMETYPE_SUBTITLE_SRT` L377、`WEBVTT` L385、`OH_MediaType` L2077、`MEDIA_TYPE_SUBTITLE` L2094。
- `...\player_framework\native_avsource.h` L179 `OH_AVSource_GetTrackFormat`；`native_avdemuxer.h` L132 `SelectTrackByID`、L205 `ReadSampleBuffer`；`avplayer_base.h` L540 `OH_PLAYER_MD_KEY_HAS_SUBTITLE`、L492 `OH_PLAYER_SUBTITLE_UPDATE_INFO_*`。
- `...\ets\api\@ohos.util.d.ts` L270–300 TextDecoder 支持编码列表。
- `...\ets\api\@ohos.graphics.text.d.ts` L1020 TextStyle、L1310 FontCollection、L2035 SystemFontType、L3119 ParagraphBuilder、L3873 getSystemFontFullNamesByType、L3883 getFontPathsByType。
- `...\ets\api\@ohos.graphics.drawing.d.ts` L2084 drawTextBlob、L2639 TextBlob、L2959 Font、L4681 setStrokeWidth。
- `...\ets\component\span.d.ts` L73 textBackgroundStyle、L337 textShadow；`text.d.ts` L714 textShadow。
- `...\ets\api\@ohos.font.d.ts` L53 FontOptions、L223 UIFontConfig、L510 getUIFontConfig。
- `...\ets\api\@ohos.window.d.ts` L153 AvoidAreaType、L4321 getWindowAvoidArea。
- `...\ets\api\@ohos.multimedia.image.d.ts` L3899 createPixelMapSync、L4182 createImageSource。
- `...\ets\api\@ohos.file.fs.d.ts` L2634 openSync、L2744 readSync、L3235 statSync、L4893 size、L4919 mtime。
- `...\ets\api\@ohos.file.picker.d.ts` L420 DocumentSelectOptions、L451 fileSuffixFilters、L679 select。
- `...\ets\api\@ohos.xml.d.ts` L526 ParseOptions。
- `...\ets\api\@ohos.graphics.displaySync.d.ts` L72 setExpectedFrameRateRange、L81 on('frame')、L114 create。
- `...\ets\api\@ohos.taskpool.d.ts` L47+；`@ohos.vibrator.d.ts` L34 VIBRATE；`toolchains\lib\PermissionDefinitions.json` L745/L912/L1738/L3684。

### 8.2 官方文档（第一优先级）

- OpenHarmony docs, Media Kit intro（字幕格式矩阵）：<https://gitcode.com/openharmony/docs/blob/f156cc9b386cfcee102fe74aa1fde0034078a7e0/zh-cn/application-dev/media/media/media-kit-intro.md>
- 华为开发者联盟：Using AVPlayer to Add External Subtitles to Videos (ArkTS)：<https://developer.huawei.com/consumer/en/doc/harmonyos-guides/video-subtitle>
- 华为开发者联盟：@ohos.multimedia.media（Media）API 参考：<https://developer.huawei.com/consumer/en/doc/harmonyos-references-V14/js-apis-media-V14>
- 华为开发者联盟：自定义字体的注册和使用（C/C++）：<https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/custom-font-c>
- 华为/Device：自定义字体的注册和使用（ArkTS）：<https://device.harmonyos.com/cn/docs/apiref/harmonyos-guides/custom-font-arkts>
- OpenHarmony docs：媒体数据解封装（AVDemuxer）：<https://device.harmonyos.com/cn/docs/apiref/harmonyos-guides/audio-video-demuxer>
- OpenHarmony SIG：tpc_c_cplusplus thirdparty/libass README：<https://gitcode.com/openharmony-sig/tpc_c_cplusplus/blob/12ef2c6bda572d6d60dacd115f5eb8dcf9fc3baf/thirdparty/libass/README_zh.md>

### 8.3 社区/第三方（仅补充，已标注）

- DeepWiki：OpenHarmony multimedia_player_framework Subtitle Support（社区解析，非官方）：<https://deepwiki.com/openharmony/multimedia_player_framework/10.1-subtitle-support>
- 社区：ffmpeg + libass + fontconfig OHOS 依赖树（CSDN，构建参考）：<https://blog.csdn.net/mrdeam/article/details/162016820>
- 社区：fontconfig NLS/OHOS 静态打包注意（GitHub MRFFToolChainBuildShell，构建参考）：<https://github.com/debugly/MRFFToolChainBuildShell/blob/master/tools/portal-site/markdown/ohos-fontconfig-nls.md>
- 社区：libass Font Setup（QtAV wiki，`ass_set_fonts` 用法参考）：<https://github.com/wang-bin/QtAV/wiki/libass-Font-Setup>
- 社区：HarmonyOS 外挂字幕示例（步骤参考，非官方）：<https://www.besthub.dev/articles/implementing-external-subtitles-with-harmonyos-avplayer-a-step-by-step-arkts-guide-b834704e519b>

**来源标注**：官方文档与 SDK 注释用于 API/@since/权限/格式矩阵；社区文章只用于构建/用法补充，不作为能力承诺依据。社区中出现的 `SubtitleView/SubtitleTrack/media.createTrack/SubtitleFormat` 未在本机 SDK 26 找到，已排除。

### 8.4 许可证

| 组件 | 许可证 | 处置 |
|---|---|---|
| libass | ISC | 动态/静态链接均可；NOTICE |
| FreeType | FTL 或 GPLv2 | 选 FTL；NOTICE |
| HarfBuzz | MIT | NOTICE |
| FriBidi | LGPL-2.1 | 动态链接；源码/重链接材料 |
| fontconfig（可选） | MIT 类 | 默认不引入；若引入，`-Dnls=disabled` |
| FFmpeg（PGS/VobSub） | LGPL（仅 `--disable-gpl --disable-nonfree`） | 动态 `.so` + 源码/构建脚本/NOTICE；确认 pgssub/dvdsub 在 LGPL 配置内 |
| Noto Sans CJK | OFL | 可内置/子集；保留许可证；不改成保留字体名（若 OFL RFN） |
| OpenSubtitles/翻译 API | 各自 ToS | 用户自备 key；不内置凭据；标注来源 |

---

**下一步**：进入 05 独立 review（技术准确性/完备性/动效/安全/产品/红队）；P0/P1 清零后，按 M1 实现 S-01/S-02/S-03/S-04/S-05/S-07/S-08/S-09/S-10/S-11，M2 实现 S-06 抽取/S-12/S-13/S-14/S-15，M3 实现 S-16/S-17。所有 D/C 项在真机与能力证据补齐前保持“未验收/待验证”。
