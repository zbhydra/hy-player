# 07 媒体库、文件与元数据

> 版本: v0.2（独立审核修订，条件通过）
> 更新: 2026-11-10
> 范围: `L-01..L-21`（Picker、持久 URI、沙箱复制、扫描、元数据、缩略图、搜索/排序、历史/收藏、播放列表/队列/M3U/PLS、隐私目录、1 万条性能、海报墙、TMDB/NFO、Wi-Fi 传输、下载、备份、Trakt）
> 依据: `docs/research/README.md` v0.5；`00-feature-inventory.md` v1.2；本机 SDK API 26.0.0.105（`E:\Program Files\Huawei\DevEco Studio\sdk\default\openharmony`）
> 证据口径: 本会话 Web/MCP 检索工具不可用（web-reader/web-search 连接失败），因此**逐条以本机 SDK 26 的 `.d.ts` 为第一证据**；官方文档中被 d.ts 注释明确引用的结论直接采用，其余标注“官方文档待核”。社区文章未作为结论依据。无真机，所有 D/C 项“未验收”。
> 性能数值: 本文绝对值为场景参考，判定以 `92-performance.md` §3.3 的 `PB-*` T/G/F 为唯一源（`PB-LIB-*`/`PB-THUMB-*`）；冲突以 92 为准。
> 版本口径: 沿用项目基线，API 20 = HarmonyOS 6.0，API 21/22/23 = 6.1，API 26 = 7（官方版本名以 Release Notes 为准）。每个条目的“最新特性”均给出 API 20 可用/不可用与降级路径。

## 0. 本域结论摘要（先读）

1. **媒体库的唯一一等公民是“应用沙箱副本”**。Picker/Document 返回的 URI 只作为一次性输入；入库、缩略图、播放、分享都指向沙箱路径。理由：Picker URI 跨重启不保证；`FILE_ACCESS_PERSIST` 只解决 Document URI，不解决媒体库 URI；README 2.3 已裁决“Photo/Audio 选择后复制沙箱”。
2. **不申请 `READ_IMAGEVIDEO`/`READ_AUDIO`**。二者在 `PermissionDefinitions.json` 中均为 `user_grant + availableLevel=system_basic`，普通 APL 应用无法获得；申请即偏离 README 基线。由此产生的读取路径风险见 L-02/L-04。
3. **`FILE_ACCESS_PERSIST` 可以申请**：`system_grant`、`availableLevel=normal`、`since 11`，属于普通权限，声明后自动授予。它是“目录引用模式”（L-07 扫描用户目录）唯一的合法持久化手段。
4. **视频/音频元数据与缩略图都基于 FD**：`AVMetadataExtractor`（@since 11）与 `AVImageGenerator`（@since 12）。FD 不能与 `AVPlayer`/另一个 Extractor 共享；必须 `fs.dup` 后各用各的，用完 `release` + `close`。
5. **AVPlayer 原生 playlist 是 API 26 能力**（`addPlaybackMediaSource`、`advanceToNextMediaSource` 等均 @since 26.0.0），API 20 设备不存在。因此 M1 的队列/播放列表必须**自管**，不能把播放顺序交给 AVPlayer；API 26+ 可选优化（跨 01 文档）。
6. **PhotoPickerComponent 只能选图片/视频，不能选音频**；音频导入走 `AudioViewPicker` 或 `DocumentViewPicker`（后缀过滤）。
7. **`AudioViewPicker` 的返回 URI 属于媒体库 URI**，无 `READ_AUDIO` 时能否 `fs.open` 存在不确定性（L-02）。产品必须提供 Document 后缀过滤作为确定性回退。
8. **批量缩略图 API（`fetchFramesByTimes`）@since 23**，`fetchMetadataWithTimeout` @since 26.0.0；API 20 设备只能单帧 `fetchFrameByTime`，必须运行时门控。
9. **单库上限按 1 万条设计、10 万条硬顶**；RDB 是唯一事实源，preferences 只存 UI 偏好；“扫描进度/缩略图索引”都在 RDB，不在内存。
10. **隐私目录排除是数据层规则**，不是 UI 隐藏：扫描、入库、搜索、缩略图、历史写入、备份导出、日志六个出口必须统一过滤。

### 0.1 ID 与文档映射

| ID | 功能 | 优先级 | 里程碑 | 等级 | 主要 API |
|---|---|---|---|---|---|
| L-01 | DocumentViewPicker 文件导入 | P0 | M1-C | E | `picker.DocumentViewPicker` |
| L-02 | PhotoViewPicker/AudioViewPicker 导入 | P0 | M1-C/M1.5 | E | `photoAccessHelper.PhotoViewPicker`、`picker.AudioViewPicker` |
| L-03 | PhotoPickerComponent 内嵌选择 | P0 | M1-C/M1.5 | E | `@ohos.file.PhotoPickerComponent` |
| L-04 | 持久 URI 与沙箱复制 | P0 | M1-C | E | `fileshare`、`fileuri`、`fs` |
| L-05 | 元数据提取 | P0 | M1-C | E | `media.AVMetadataExtractor` |
| L-06 | 缩略图/封面生成 | P1 | M2 | E | `media.AVImageGenerator`、`image` |
| L-07 | 媒体库扫描/增量/重扫 | P0 | M1-C | E | `picker`、`fs.listFile`、`fs.stat` |
| L-08 | 历史/最近/继续观看 | P0 | M1-C | E | RDB、`AVPlayer` 进度回调 |
| L-09 | 搜索/筛选/排序 | P0 | M1-C | E | RDB、ArkUI `Search`/`List` |
| L-10 | 收藏/合集 | P1 | M2 | E | RDB |
| L-11 | 播放列表 CRUD | P0 | M1-C | E | RDB |
| L-12 | 队列 CRUD/排序/多选/去重/搜索 | P0 | M1-C | E | ArkTS 状态机 + RDB 快照 |
| L-13 | M3U/PLS 导入导出 | P1 | M2 | E | `fs.readText`、`picker.DocumentSaveOptions` |
| L-14 | 隐私目录排除 | P0 | M1-C | E | RDB + 统一过滤器 |
| L-15 | 1 万条库性能与缓存 | P1 | M1.5 | D | RDB 索引、LazyForEach、LRU |
| L-16 | 海报墙 | P1 | M2 | E | `Grid` + `LazyForEach` |
| L-17 | TMDB/NFO 刮削 | P1 | M2 | D | `net.http`、`xml.XmlPullParser` |
| L-18 | Wi-Fi 传输 | P1 | M2 | D | `net.socket.TCPSocketServer`、`QRCode` |
| L-19 | 下载/离线 | P1 | M2 | D | `request.downloadFile` |
| L-20 | 备份/恢复 | P1 | M2 | E | `DocumentViewPicker.save`、RDB backup |
| L-21 | Trakt 同步 | P2 | M3 | C | `net.http`、OAuth、Asset Store |

### 0.2 领域架构（所有条目共用）

```
Picker/PhotoPicker/AudioPicker/DocumentPicker
   │  返回 URI（临时/持久授权）
   ▼
ImportService（校验 → 去重 → 复制到沙箱 → 计算身份 → 写 RDB → 触发元数据/缩略图）
   │
   ├─ 沙箱布局: filesDir/library/{video,audio,subtitle,cover,thumb}/<yyyymm>/<hash>.<ext>
   ├─ 引用模式: RDB scan_root（根 URI + 授权状态）+ FILE_ACCESS_PERSIST（仅用户显式选择“扫描此文件夹”）
   └─ 索引: RDB（media_item/playlist/playback_progress/...；核心 schema 见 DECISIONS ADR-011），preferences 只存 UI 偏好
```

- 线程：UI 线程只做状态与列表；文件 I/O、元数据、缩略图、M3U 解析走 TaskPool；RDB 全部异步 API；UI 线程禁止 `*Sync` 文件 API。
- 身份：`file_id = SHA-256(相对路径 + size + mtime)`（ADR-011 canonical 稳定键；离线/网络源用规范化 `source_key` 的 SHA-256）；`source_uri` 是最后已知 URI（可变，不作唯一键）；10 旧列名 `uri`/`fingerprint` 分别映射到 `source_uri`/`file_id`。复制后以内容 `SHA-256` 秒级采样（头 1MB + 尾 1MB + size）做**重复检测**，完整 hash 仅下载校验用，避免 4K 大文件每次导入全量哈希。
- 事务：导入 = 一个 RDB 事务 + 一次文件落盘；先写临时文件 `*.part`，`fs.fsync` 后 `fs.rename` 到最终名，再提交 RDB；失败清理 `.part`。
- 存储配额：导入前 `statvfs.getFreeSize(filesDir)`，预留 500MB + 单文件大小；低于阈值拒绝并提示清理。
- 统一过滤器（隐私/类型/缺失）必须在 RDB 查询层实现，不允许只在 UI 层过滤。

### 0.3 文件操作边界（scoped storage 口径）

| 操作 | 允许路径 | 依据/备注 |
|---|---|---|
| 读 | 应用沙箱 `filesDir/cacheDir/tempDir` | 无权限 |
| 读 | Picker 返回的 URI（Document/Photo/Audio） | 临时授权；Document 可 `FILE_ACCESS_PERSIST` 持久化 |
| 读 | 用户授权的目录树 | `persistPermission(READ_MODE)`；子文件覆盖范围待 Spike |
| 写 | 应用沙箱 | 无权限 |
| 写 | `DocumentViewPicker.save()` 返回的 URI | 用户逐次授权；`DocumentPickerMode.DOWNLOAD` @since 12 可保存到下载目录（无访问隔离，官方提示不要放敏感数据） |
| 读/写 | 任意 `/storage/...`、其他应用沙箱、系统媒体库 | **禁止**；不申请 `MANAGE_FILE`/`FILE_ACCESS_MANAGER`/`READ_WRITE_DOWNLOAD_DIRECTORY`/`READ_DOCUMENT` |
| 删除 | 沙箱内；授权目录内（若授予 DELETE_MODE @since 20） | 删除源文件必须二次确认；默认只删沙箱副本 |

- `environment.getUserDownloadDir()` 等公共目录 API 自 API 12 起不再标注权限（d.ts `@permission [since 11 - 11]`），但**直接按路径读写是否仍受沙箱限制待验证**；本设计不依赖，统一走 Picker。
- 目标：应用永远不需要“全盘文件访问”权限；所有外部文件进入媒体库都必须经过 Picker 或用户授权目录。

### 0.4 数据模型（RDB 表/关键列，实现与 review 的共同基线）

> **唯一 schema 源：`docs/DECISIONS.md` ADR-011（2026-11-10 Accepted）。** canonical 身份为 `media_item(id INTEGER PK, file_id TEXT UNIQUE, source_uri TEXT, ...)`：`file_id` 是稳定键（本地 = `SHA-256(相对路径 + size + mtime)`；离线/网络源 = 规范化 `source_key` 的 SHA-256），`source_uri` 是最后已知 URI、可变且不作为唯一键。进度唯一表为 `playback_progress(media_id PK, position_ms, duration_ms, completed, updated_at, play_count)`；`history` 仅兼容视图（`playback_progress` JOIN `media_item`），禁止双写。字幕偏好为 `subtitle_pref(source_key PK, ...)`。10 的 `uri`/`fingerprint` 是本 ADR 之前的别名，分别映射到 `source_uri`/`file_id`；不得再维护第二套列名。

| 表 | 关键列 | 说明 |
|---|---|---|
| `media_item` | `id INTEGER PK`, `file_id UNIQUE`, `title`, `title_norm`, `file_name`, `media_type`, `duration_ms`, `width`, `height`, `size`, `mtime`, `ino`, `sandbox_path`, `source_uri`, `root_id`, `hdr_type`, `video_codec`, `audio_codec`, `metadata_state`, `thumb_state`, `missing`, `excluded`, `date_added`, `last_played` | canonical（ADR-011）；`file_id` 为稳定键，`source_uri` 可变 |
| `playback_progress` | `media_id PK`, `position_ms`, `duration_ms`, `completed`, `updated_at`, `play_count` | 唯一进度表（ADR-011）；`history` 只是兼容视图，不建表、不双写 |
| `scan_root` | `id PK`, `uri`, `display_name`, `auth_state`, `enabled`, `last_scan_at`, `checkpoint`, `processed`, `total_est` | 引用模式根；auth_state 0/1/2（未授权/有效/失效） |
| `scan_entry` | `root_id`, `uri`, `ino`, `size`, `mtime`, `file_id`, PK(`root_id`,`uri`) | 增量扫描指纹；`file_id` 与 ADR-011 同义 |
| `favorite` | `file_id PK`, `created_at` | 收藏 |
| `collection` / `collection_item` | `id/name/cover_file_id/sort_order`；`collection_id/file_id/sort_order` | 合集多对多；封面引用 `file_id` |
| `playlist` / `playlist_item` | `id/name/created_at/updated_at/cover_file_id`；`playlist_id/file_id/order_index` | 播放列表；`order_index` 整数步长 1024 |
| `download` | `id PK`, `url`, `file_id`, `state`, `bytes`, `total`, `etag`, `updated_at` | 离线下载队列 |
| `exclusion` | `id PK`, `type`, `value`, `enabled` | 隐私排除规则 |
| `trakt_map` | `file_id PK`, `trakt_id`, `last_synced_at` | Trakt 映射（M3） |
| `thumb_meta`（可选） | `file_id`, `width`, `last_access`, `size_bytes` | 磁盘 LRU 的内存加速索引；可仅用文件系统 mtime |

索引：canonical `media_item(file_id)` 为 `UNIQUE`；`source_uri` 可建非唯一查询索引（ADR-011，可变列不作唯一键）；媒体库域扩展索引为 `media_item(media_type, date_added DESC)`、`(date_added DESC)`、`(title_norm)`、`(root_id)`、`(duration_ms)`、`(size)`；`playlist_item(playlist_id, order_index)`、`playback_progress(completed, updated_at)`、`search_ngram(ngram, file_id)`（若启用中文 2-gram）。迁移用 `RdbStore.version` + `schemaVersion`，只前进不后退；降级应用拒绝打开新库（提示升级）。

---

### L-01 DocumentViewPicker 文件导入

- **优先级 / 里程碑**: P0 · M1-C
- **验收等级**: E（模拟器可验收 UI/状态机；Picker 在模拟器的文件来源与桌面端差异待验证）
- **用户行为**: 媒体库空态点“导入文件”→ 系统文件选择器 → 可多选视频/音频/字幕（默认文件类型）→ 返回后显示导入队列：每个文件“校验中/复制中 x%/完成/失败（原因）/跳过（重复）”。用户取消选择返回空数组，界面保持原状，不报错。选择文件夹入口单独放在“扫描文件夹”（L-07）。
- **实现方案**: ArkTS + CoreFileKit。`new picker.DocumentViewPicker(uiAbilityContext)`（推荐带 context 的构造，@since 12）→ `select(options)`。`fileSuffixFilters` 按导入类型分组：视频 `['视频|.mp4,.mkv,.mov,.ts,.m4v,.webm']`、音频 `['音频|.mp3,.flac,.m4a,.aac,.wav,.ogg']`、字幕 `['字幕|.srt,.ass,.ssa,.vtt,.smi,.sub']`；用户可切换“全部文件”（`['所有文件|.*']`，2in1 默认支持；手机自 API 17 起支持，需运行时按 `deviceInfo`/API 判断）。返回 URI 数组后进入 ImportService：`fs.open(uri, READ_ONLY)` 校验可读 → `fs.stat` 拿 size → `fs.copyFile(srcFd, tmpPath)`（以 fd 为源，避免依赖 copyFile 的 URI 支持）→ `fs.fsync` → `fs.rename` → RDB 事务 → 释放 fd。
- **HarmonyOS API**:
  - `@ohos.file.picker.d.ts` / `picker.DocumentViewPicker`：class @since 9；`constructor(context: Context)` @since 12（推荐）；`constructor(context, window)` @since 13（2in1/tablet @since 19）；`select(option?: DocumentSelectOptions): Promise<Array<string>>` @since 9。
  - `DocumentSelectOptions` @since 9：`defaultFilePathUri` @since 10、`fileSuffixFilters` @since 10、`maxSelectNumber` @since 10（API 20 及以前上限 500、默认 500；API 21+ 不限制，官方建议 ≤10000）、`selectMode` @since 11、`authMode` @since 12（仅 2in1）、`multiAuthMode`/`multiUriArray` @since 15（仅手机）、`mergeMode` @since 15（仅手机）、`isEncryptionSupported` @since 19、`allowsMulFolderSelection` @since 26.0.0（仅 2in1）。
  - `DocumentSelectMode` FILE=0 / FOLDER=1 / MIXED=2 @since 11；`DocumentPickerMode` DEFAULT/DOWNLOAD @since 12。
  - 权限：**无**（系统 Picker 授予临时访问）。只有需要跨重启持久化时才申请 `ohos.permission.FILE_ACCESS_PERSIST`（见 L-04）。
  - 设备限制：`SystemCapability.FileManagement.UserFileService`；folder 选择依赖 `...UserFileService.FolderSelection`；文件选择跨平台 @since 12；必须在 UIAbility 中调用，否则 Picker 无法启动（d.ts 文件头明确）。
  - 错误码：d.ts 的 `select` 未声明 `@throws`，以官方 Picker 文档为准（常见 401 参数错误、13900001 操作不允许、13900012 权限拒绝、13900020 参数无效、13900042 未知错误）——**官方错误码表待核**。应用层统一映射为“取消/无权限/参数/IO/未知”。
- **最佳实践**: 每个 `fileSuffixFilters` 元素字符串 ≤100 字符（d.ts 明确），选项数量建议 ≤10；大于 100 个文件时用分批导入（每批 20，事务批量提交）；`defaultFilePathUri` 只在用户明确“再次从这里选”时设置，避免 Picker 每次打开慢；不要用 `constructor()` 无参构造（d.ts 明确“可能失败”）；导入流程可取消：TaskPool 任务持有 token，返回时置取消位，复制循环每 1MB 检查一次。
- **最新特性**: 手机端 wildcard `.*` @since 17；`multiAuthMode` 批量授权 @since 15（手机）；`mergeMode` 聚合视图 @since 15（手机，AUDIO/VIDEO/DOCUMENT/PICTURE）；`isEncryptionSupported` @since 19；`allowsMulFolderSelection` @since 26.0.0（2in1）。前四项按 `canIUse('SystemCapability.FileManagement.UserFileService.FolderSelection')` + API 版本门控，不支持则退化为普通多选。
- **动效 / 视觉 / 触觉**: 导入队列项进入 150ms `ease-out` 淡入 + 4vp 上移；进度条 120ms 线性；完成打勾 200ms scale 0.8→1.0 + 一次轻触觉（`hapticFeedback` 由 G-19 统一封装，可关闭）；失败项红色 12% 背景，不抖动。
- **失败 / 降级**: Picker 启动失败（非 UIAbility/系统能力缺失）→ 提示“系统文件选择器不可用”，提供“用路径导入”（仅 2in1/调试）；单个文件不可读 → 标记失败并继续后续；重复文件 → 默认“跳过”，可展开“仍然导入”；空间不足 → 整批停止并提示已用/可用；取消 → 静默。所有失败写诊断环形缓冲（不含完整用户路径，见 X-06）。
- **性能预算**: Picker 拉起 ≤400ms（冷启动首次可能 1s，计为系统侧）；100 个 50MB 文件导入总耗时 ≤ 文件总大小/80MBps + 2s；UI 帧率不掉 55fps；RDB 批量写入 100 条 ≤50ms。
- **测试与验收**: 模拟器：多选 0/1/50/500 个；三种后缀过滤；取消；重复导入；空间不足注入（用大文件）；文件名含中文/空格/emoji；URI 含百分号编码（d.ts 明确中文/非数字会转 ASCII）。通过阈值：所有项有终态、无悬挂进度、RDB 无重复行、崩溃 0。
- **风险 / Spike**: 模拟器 Picker 的文件来源与真机不同（可能只有沙箱/下载目录）——待验证；API 20 的 500 上限与 API 21+ 无上限需双分支测试；`fileSuffixFilters` 只按后缀不按 MIME，改扩展名文件可能被误选，需导入后嗅探（L-05）。

### L-02 PhotoViewPicker/AudioViewPicker 导入

- **优先级 / 里程碑**: P0 · M1-C/M1.5
- **验收等级**: E（功能）；真机 D 未验收（媒体库 URI 授权、相册内容、音频 URI 行为）
- **用户行为**: “从相册导入”→ 系统图库选择器（图片/视频，可多选）→ 返回后逐项复制进媒体库；“从音乐导入”→ 系统音频选择器 → 同样复制。选择器内不能选音频/视频混选；不支持的类型不出现在列表。用户拒绝/取消 → 无副作用。
- **实现方案**: 
  - 视频：`photoAccessHelper.PhotoViewPicker().select({ MIMEType: photoAccessHelper.PhotoViewMIMETypes.VIDEO_TYPE, maxSelectNumber: 200, isOriginalSupported: true })`。返回 `PhotoSelectResult.photoUris`（d.ts 注明具有永久授权，但“只能通过 `photoAccessHelper.getAssets` 使用”）。ImportService 对每个 URI 先 `fs.open(uri, fs.OpenMode.READ_ONLY)`；成功则 `fs.copyFile` 到沙箱；抛 13900012/201 时判定“无媒体读取权限”，转 L-01 回退并提示。
  - 音频：`picker.AudioViewPicker(context).select({ maxSelectNumber: 200 })`；返回音频媒体 URI，同样 `fs.open` + 复制；失败回退 DocumentViewPicker（音频后缀）。
  - **不调用** `PhotoAccessHelper.getAssets`/`PhotoAsset.open`/`getThumbnail`：这三者在 d.ts 中均要求 `ohos.permission.READ_IMAGEVIDEO`（user_grant + system_basic，普通应用不可得）。
- **HarmonyOS API**:
  - `@ohos.file.photoAccessHelper.d.ts`：`PhotoViewPicker` @since 10；`select(option?: PhotoSelectOptions): Promise<PhotoSelectResult>` @since 10；`PhotoSelectOptions extends BaseSelectOptions` @since 10/12，`isEditSupported` @since 11、`isOriginalSupported` @since 12、`maxPhotoSelectNumber`/`maxVideoSelectNumber` @since 23、`isSelectionNumberVisible`/`isSelectionOrderAdjustable` @since 26.0.0；`PhotoSelectResult.photoUris`/`isOriginalPhoto` @since 10；`PhotoViewMIMETypes.VIDEO_TYPE` @since 10；`BaseSelectOptions.maxSelectNumber` 默认 50、最大 500；`mimeTypeFilter`/`fileSizeFilter`/`videoDurationFilter` @since 19；`combinedMediaTypeFilter` @since 20。
  - `@ohos.file.picker.d.ts`：`picker.AudioViewPicker` @since 9；`AudioSelectOptions.maxSelectNumber` 默认 1、范围 1..500 @since 12；`select(): Promise<Array<string>>` @since 9。
  - 权限：选择动作**无权限**。不申请 `READ_IMAGEVIDEO`（`PermissionDefinitions.json`: user_grant/system_basic/since 9）、不申请 `READ_AUDIO`（同）。本域只声明 `FILE_ACCESS_PERSIST`（可选，L-04）。
  - 错误码：401、13900042、23800151（PhotoSelectOptions 非法枚举/场景参数）；`AudioViewPicker` 以官方文档为准（待核）。
  - 设备：MediaLibraryKit `SystemCapability.FileManagement.PhotoAccessHelper.Core`；图库选择器在 phone/tablet/2in1 由系统提供，TV/wearable 待验证。
- **最佳实践**: 永远请求 `isOriginalSupported: true`（视频不需要转码副本，避免二次压缩）；`maxSelectNumber` 手机端设 200，超过 500 由系统截断；选择后**立即复制**，不要保存 picker URI 作为库主键；复制前 `fs.stat` 与配额校验；视频复制用 FD 流式（`copyFile` 内部流式），不要 `readText`/整块 ArrayBuffer；导入后按 `AVMetadataExtractor` 的 `videoWidth/Height/duration` 校验是否为视频，避免相册返回异常项。
- **最新特性**: `contextRecoveryInfo` @since 21（恢复上次 Picker 位置）；`isDestroyedWithNavigation` @since 23；`isSelectionNumberVisible` @since 26.0.0；`ADD/SET_SELECTED_INFO` 仅组件侧（L-03）。API 20 设备无这些字段——按 API 版本构造 options，低版本传了也不会报错（未知字段被忽略），但不要依赖其行为。
- **动效 / 视觉 / 触觉**: 与 L-01 共用导入队列；图库返回的首次预览用 120ms 淡入；复制完成触觉同 L-01（可关闭）。N/A（无自绘 Picker UI）。
- **失败 / 降级**: `fs.open` 无权限（最坏情况）→ 不静默失败：弹“系统图库资源无法直接复制，请用文件导入”，一键切 L-01 并保留已选数量提示；`photoUris` 为空 → 视为取消；部分失败 → 成功项入库、失败项列出；音频选择器不可用（设备无音乐库）→ 直接进 Document 音频后缀。
- **性能预算**: 200 个 1080p 视频（每个 ~200MB）复制目标 ≥60MB/s（真机 D，未验收）；UI 不阻塞；内存峰值 ≤80MB（流式复制）；列表首屏 300ms 内出现“导入中”占位。
- **测试与验收**: 模拟器：图库为空/1 个/50 个/500 个；取消；复制中退出页面再进入；无权限注入（mock `fs.open` 抛 13900012）；音频 1/50 个；中文文件名。通过：无重复、无残留 `.part`、失败可重试、错误文案可理解。真机 D：真实相册视频（4K/HEVC）、音频（FLAC/APE）、授权跨重启行为。
- **风险 / Spike**: **P0 风险**——`PhotoSelectResult.photoUris` 的 d.ts 注释与“picker 授予临时读权限”的官方指南存在冲突；必须做 30 分钟 Spike：在真机/模拟器上用 `fs.open(photoUri)` 读取 1 个视频并复制，记录返回值（成功/13900012/201）。若失败，L-02 视频导入降级为“仅 DocumentViewPicker”，Photo 入口隐藏或只用于“查看”。音频 URI 同理。Pick 结果“永久授权”不等于“可 `fs.open`”，不得写进产品承诺。

### L-03 PhotoPickerComponent 内嵌选择

- **优先级 / 里程碑**: P0 · M1-C/M1.5
- **验收等级**: E（组件 UI/回调/状态）；真机 D 未验收（相册数据、性能、折叠/平板）
- **用户行为**: 媒体库“导入”页顶部内嵌系统图库网格，用户直接在应用页面内多选，已选数量显示在底部按钮；支持取消选择、全选当前相册、达到上限 toast；点“完成”后开始复制。组件内不能选音频。
- **实现方案**: ArkTS UI + MediaLibraryKit。页面声明 `PhotoPickerComponent({ pickerOptions, onSelect, onDeselect, onExceedMaxSelected, onPickerControllerReady, pickerController })`；`PickerOptions` 设 `MIMEType: VIDEO_TYPE`、`maxVideoSelectNumber: 200`、`selectMode: SelectMode.MULTI_SELECT`、`isSlidingSelectionSupported: true`、`checkBoxColor`/`backgroundColor` 跟随主题；`onSelect(uri)` 把 URI 放入选择集并立即触发“预校验”（`fs.open` 可读 + stat），`onDeselect` 移除；完成时对选择集执行 L-04 的复制管线。`PickerController.setMaxSelected({ data: new Map([[MaxCountType.TOTAL_MAX_COUNT, 200]]) })` 在 `onPickerControllerReady` 后调用，避免时序问题。
- **HarmonyOS API**:
  - `@ohos.file.PhotoPickerComponent.d.ets`，`@kit MediaLibraryKit`，`@syscap SystemCapability.FileManagement.PhotoAccessHelper.Core`，`@Component export declare struct PhotoPickerComponent` @since 12。
  - 回调：`onSelect?: (uri: string) => void`、`onDeselect?`、`onItemClicked?` @since 12、`onExceedMaxSelected?`/`onSelectedItemsDeleted?` @since 13、`onVideoPlayStateChanged?` @since 14、`onError?` @since 23、`onPhotoBrowserZoom?` @since 26.0.0。
  - `PickerController` @Observed @since 12：`setData(DataType, Object)`、`setMaxSelected(MaxSelected)`、`setPhotoBrowserItem`、`saveTrustedPhotoAssets` @since 15、`updatePickerOptions` @since 22、`completed()` @since 26.0.0。
  - `PickerOptions extends photoAccessHelper.BaseSelectOptions` @since 12：`maxPhotoSelectNumber`/`maxVideoSelectNumber` @since 12、`maxSelectedReminderMode`（NONE/TOAST/MASK）、`orientation`、`selectMode`（SINGLE_SELECT=0/MULTI_SELECT=1）、`isSlidingSelectionSupported` @since 13、`photoBrowserMargin` @since 14。
  - `DataType`：SET_SELECTED_URIS=1 / SET_ALBUM_URI=2 @since 12；SET_SELECTED_INFO=3 / SET_BADGE_CONFIGS=4 @since 21；`MaxCountType` TOTAL_MAX_COUNT=0 / PHOTO_MAX_COUNT=1 / VIDEO_MAX_COUNT=2 @since 12。
  - 权限：**无**（组件直接访问系统图库，由系统代授权）。不得为组件额外申请 READ_IMAGEVIDEO。
  - 设备/限制：需 Stage 模型与 ArkUI 页面；`@stagemodelonly` 出现在部分新属性；组件只支持图片/视频；音频用 L-02/L-01。
  - 错误码：组件错误通过 `onError`（@since 23）回调，错误对象由系统定义；低版本无 `onError`，用 `onSelect` 空/异常与日志兜底。具体错误码**待核**。
- **最佳实践**: 组件高度用 `layoutWeight(1)` 或固定 60% 屏高，避免与底部栏争抢；页面销毁前清空选择集并 `exitPhotoBrowser()`（@since 13），防止返回时仍停留在浏览器；`onSelect` 只做轻量校验，复制在点击“完成”后批量执行；不要同时用 `PhotoViewPicker` 和组件，避免双入口状态不一致；`setData` 只在 controller ready 后调用。
- **最新特性**: `onError` @since 23、`updatePickerOptions` @since 22、`completed()` @since 26.0.0、`saveTrustedPhotoAssetsEx` @since 23；API 20 设备只走基础能力（@since 12/13）。新回调按 `deviceInfo.sdkApiVersion` 条件传入；低版本系统对未知属性应忽略，但不得把“是否触发新回调”作为功能前置条件。
- **动效 / 视觉 / 触觉**: 组件内部动效由系统提供，不自定义；应用侧底部“完成”按钮：选中数变化 120ms 数字滚动 + 按钮背景 150ms 淡变；达上限触发一次 warning 触觉（可关闭）；组件外层背景使用 AMOLED 纯黑（主题 V-09）。
- **失败 / 降级**: 组件初始化失败（设备不支持/系统能力缺失）→ 自动切换为“弹出式图库选择”按钮（L-02）；`onSelect` 返回不可读 URI → 标记该 URI 不可用并在完成时跳过，提示 N 项失败；组件崩溃/白屏 → 页面级 error boundary 显示“图库组件不可用，改用文件导入”并记录诊断（不含缩略图）。
- **性能预算**: 首屏组件渲染 ≤300ms；快速滑动 60fps（系统侧）；选择 200 项时 `onSelect` 总耗时 ≤200ms（只入 Set，不复制）；内存不随选择数线性增长（不预加载 PixelMap）。
- **测试与验收**: 模拟器：单选/多选/反选/全选/达上限/删除已选项/退出重进；浅色/深色/AMOLED；横竖屏；折叠屏展开态；`onError` 注入（如可控）。通过：选择数与按钮一致、完成回调只触发一次、无重复 URI、返回键行为符合预期。真机 D：真实相册 1 万张滑动、视频预览、2in1 鼠标多选。
- **风险 / Spike**: PhotoPickerComponent 在模拟器是否可用、是否需要系统图库数据（模拟器可能无媒体）——待验证；组件生命周期与页面 `Navigation` 返回的交互（`isDestroyedWithNavigation` @since 23）需真机；组件内视频预览的音频焦点是否抢占播放（与 A-09 协同）——Spike。

### L-04 持久 URI 与沙箱复制

- **优先级 / 里程碑**: P0 · M1-C
- **验收等级**: E
- **用户行为**: 用户导入后，重启应用仍能看到并播放；如果源文件被删除/移动，条目显示“文件缺失”，提供“重新定位”（再次选择）与“删除记录”。用户选择“扫描文件夹”时，应用记住该文件夹；若系统撤销授权，下次启动提示“重新授权文件夹”，已入库的沙箱副本不受影响。
- **实现方案**: 两条路径：
  1. **复制模式（默认，媒体库主路径）**：Picker URI → `fs.open(uri, READ_ONLY)` 得 srcFd → `fs.open(tmp, CREATE|TRUNC|WRITE_ONLY)` 得 tmpFd → `fs.copyFile(srcFd, tmpFd)` → `fs.fsync(tmpFd)` → 关闭两 fd → `fs.rename(tmp, final)` → RDB 写 `sandbox_path`。复制后 URI 不再使用；播放用 `file://` 沙箱路径或 fd。
  2. **引用模式（仅目录扫描，L-07）**：对 Document 目录 URI 调 `fileShare.persistPermission([{ uri, operationMode: READ_MODE }])`；冷启动对每个持久根 `activatePermission`；`checkPersistentPermission` 失败则标记该根失效；删除根时 `revokePermission`。文件不复制，播放用 Document URI（`AVPlayer` 支持 URI，需实测）。
  - 沙箱命名：`<sha256前16位>_<sanitizedBaseName>.<ext>`，避免中文/非法字符；目录 `filesDir/library/video/2026-11/`。字幕与视频同目录同名，便于自动匹配（S-05）。
  - 复制校验：复制后 `fs.stat` 比对 size；`fs.hash(path,'sha256')` 仅用于下载文件/用户手动“校验”，导入大文件默认不做全量 hash。
  - 配额：`statvfs.getFreeSize(filesDir)`；单文件上限（可配置 20GB）；总库上限（默认 200GB 或可用空间的 80%）。
- **HarmonyOS API**:
  - `@ohos.fileshare.d.ts`：`persistPermission(policies)`、`revokePermission`、`activatePermission`、`deactivatePermission` @since 11；`checkPersistentPermission(policies): Promise<Array<boolean>>` @since 12（@since 17 另一重载去掉了权限声明）；`PolicyInfo{uri, operationMode}` @since 11；`OperationMode` READ=1/WRITE=2 @since 11，CREATE=4/DELETE=8/RENAME=16 @since 20；`PolicyErrorCode` 1 PERSISTENCE_FORBIDDEN / 2 INVALID_MODE / 3 INVALID_PATH / 4 PERMISSION_NOT_PERSISTED；`PathPolicyInfo`/`PolicyType` @since 15。
  - 权限：`ohos.permission.FILE_ACCESS_PERSIST`（`grantMode: system_grant`、`availableLevel: normal`、`since 11`）。错误码：201/401/801/13900001/13900042。
  - `@ohos.file.fileuri.d.ts`：`FileUri(uriOrPath)` @since 10、`getUriFromPath(path)` @since 9、`isRemoteUri()` @since 12、`getFullDirectoryUri()` @since 11。
  - `@ohos.file.fs.d.ts`：`open` @since 9（明确支持 URI）、`copyFile(src: string|number, dest: string|number, mode?)` @since 9（以 fd 为源最稳）、`fsync` @since 9、`rename` @since 9、`stat` @since 9、`dup` @since 10、`close` @since 9。
  - `@ohos.file.statvfs.d.ts`：`getFreeSize(path)` @since 9。
  - 设备限制：FILE_ACCESS_PERSIST 为普通权限，phone/tablet/2in1 可用；TV 待核。目录授权数量有系统上限（官方未在 d.ts 给出，待验证，建议 ≤64 个根）。
- **最佳实践**: `persistPermission` 必须在用户完成选择后的同一会话内调用；不要对每个子文件重复 persist（根 URI 一次即可）；冷启动 `activatePermission` 只对仍存在的根执行，失效的根直接移除并提示；`deactivatePermission` 只在明确“停止使用此文件夹”时调用，避免误伤；复制时用 `OpenMode.READ_ONLY`，目标用 `CREATE|TRUNC|WRITE_ONLY`；`.part` 文件定期清理（启动时扫描 >24h 的 `.part`）；不要把 Document URI 直接写进播放历史作为唯一键。
- **最新特性**: `PathPolicyInfo`/`PolicyType.PERSISTENT_TYPE` @since 15（按路径而非 URI 授权，适合 2in1）；`checkPersistentPermission` 无权限重载 @since 17；`OperationMode.CREATE/DELETE/RENAME` @since 20（目录内新建/删除/重命名，M2 的“在源目录导出”才需要）。低版本设备只请求 READ_MODE。
- **动效 / 视觉 / 触觉**: 复制进度用系统 `Progress` 样式；完成态 200ms 对勾；缺失文件图标为灰色断链，长按无触觉（避免误触）；无其他动画。N/A（后台复制）。
- **失败 / 降级**: `persistPermission` 返回 801 → 说明设备不支持目录持久化，退回“每次启动重新选择目录”；PolicyErrorCode 1 → 该 URI 禁止持久化（如系统目录），提示；复制失败 13900025（空间不足）→ 保留 `.part` 供重试，不写 RDB；`13900041` 配额超限 → 提示清理；源被删除 → RDB 标记 `missing=1`，播放前 `fs.access` 复查。
- **性能预算**: 复制吞吐 ≥ 存储介质顺序写 70%（UFS 3.1 目标 ≥700MB/s，真机 D 未验收）；1GB 文件复制期间 UI 线程阻塞 0ms；`persistPermission` 冷启动批量 64 个 ≤300ms；RDB 事务提交 ≤20ms/100 条。
- **测试与验收**: 模拟器：导入→杀进程→重启→播放；源文件删除→缺失提示；撤销授权（可控注入）→重新授权流程；复制中断（杀进程）→重启清理 `.part` 且不出现半条记录；重复导入同一文件→去重；文件名 255 字符/中文/emoji。通过：重启后 100% 可播放沙箱副本；无孤儿 RDB 行；无残留 `.part`（>24h）。
- **风险 / Spike**: Document URI 的 `AVPlayer` 播放稳定性（尤其 MKV/大文件）需真机；`persistPermission` 对“下载/桌面/文档”系统目录是否允许（PolicyErrorCode 1）待验证；目录授权是否覆盖子文件（官方指南称覆盖，d.ts 未明确）——Spike 必做；`deactivatePermission` 的语义（临时停用 vs 撤销）需实测。

### L-05 元数据提取

- **优先级 / 里程碑**: P0 · M1-C
- **验收等级**: E（功能/降级）；真机 D 未验收（4K/HEVC/10bit/损坏文件耗时）
- **用户行为**: 导入后 1 秒内列表出现标题、时长、分辨率、大小；点“信息”面板显示容器/编码/码率/音轨/字幕轨/HDR/旋转（G-14 展示）。元数据失败不阻塞入库：显示文件名 + “未知时长”，可手动重试。
- **实现方案**: TaskPool 任务（并发 2）：
  1. `fs.open(sandboxPath, READ_ONLY)` → `fs.dup(fd)` 得到独立 fd（避免与播放器/缩略图竞争）。
  2. `media.createAVMetadataExtractor()` → `extractor.fdSrc = { fd, offset: 0, length: size }` → `fetchMetadata()`。
  3. 映射：`duration`（字符串，官方文档单位 ms，d.ts 未注明 → 解析为 number，异常回退 0）、`videoWidth/Height`、`videoOrientation`、`hdrType`、`mimeType`、`hasVideo/hasAudio`、`trackCount`、`sampleRate`、`title/artist/album`、`tracks`（@since 20，`MediaDescription` 键值对，取编码/码率/语言）。
  4. 音频封面：`fetchAlbumCover()` → `PixelMap` → 压缩为 512px WebP 存 `cover/`；失败则用占位。
  5. 写 RDB（一个事务），`release()` + `fs.close(fd)`。
  - 网络源（URL 历史/海报墙预取）：`setUrlSource(url, headers)` @since 20，只支持 MP4/TS/MKV 与常见音频，不支持 HLS/DASH/直播；仅用于“网络文件信息”，不用于媒体库扫描。
- **HarmonyOS API**:
  - `@ohos.multimedia.media.d.ts`：`media.createAVMetadataExtractor()` @since 11；`AVMetadataExtractor.fdSrc: AVFileDescriptor` / `dataSrc` @since 11；`fetchMetadata(): Promise<AVMetadata>` @since 11；`fetchAlbumCover(): Promise<image.PixelMap>` @since 11；`setUrlSource(url, headers?)` @since 20；`fetchFrameByTime` @since 20；`fetchFramesByTimes(timesUs: number[], ..., callback)` @since 23（数组长度 ≤4096）；`cancelAllFetchFrames()` @since 23；`fetchMetadataWithTimeout(timeoutMs)` @since 26.0.0（范围 (0,20000] ms）；`release()` @since 11。
  - `AVMetadata` 字段：`duration?: string`、`videoWidth/Height?: string`、`videoOrientation?: string`、`hdrType?: HdrType` @since 12、`tracks?: Array<MediaDescription>` @since 20、`customInfo?: Record<string,string>` @since 12、`location` @since 12、`description` @since 23、`encoder` @since 26.0.0。
  - 错误码：5400101（无内存）、5400102（操作不允许）、5400104（超时）、5400106（不支持格式）、5400108（参数错误）、5411012（HTTP 明文不允许，@since 23）。
  - 权限：**无**。设备：`SystemCapability.Multimedia.Media.AVMetadataExtractor`；跨平台 @since 12。DRM 内容不保证可读元数据（受保护内容可能 5400102）。
- **最佳实践**: 每个 Extractor 实例只处理一个源，处理完立即 `release`；不要复用 fd（d.ts 明确多个实例共享 fd 会竞争）；`fdSrc.length` 必须准确，否则解析越界/失败；字符串字段全部做 `parseInt` 兜底（d.ts 类型是 string，不是 number）；视频封面统一走 `fetchFrameByTime(0, AV_IMAGE_QUERY_CLOSEST_SYNC, {width:512,height:288})` 而非 `fetchAlbumCover`；失败重试 1 次（换 dup fd），仍失败写 `metadata_state=2`，UI 显示“未知”；不要在主线程调用。
- **最新特性**: `fetchMetadataWithTimeout`、`fetchFrameByTimeWithTimeout` @since 26.0.0（API 20 无，需门控；低版本用 Promise.race + 主动 release 兜底）；`fetchFramesByTimes` 批量 @since 23（一次解码多帧，用于时间轴预览 P-13，不用于列表）；`tracks` @since 20（API 20 可用，正好覆盖最低版本）；`HdrType.AV_HDR_TYPE_VIVID` @since 12。
- **动效 / 视觉 / 触觉**: 元数据到达时列表项时长/分辨率文字 120ms 淡入（不改变布局高度）；信息面板骨架屏 shimmer 1200ms `motion.skeleton` 循环（减少动效时静态灰块）；无触觉。
- **失败 / 降级**: 5400106 → 标记“格式不支持元数据”，仍可尝试播放（EngineRouter 决定）；5400104/超时 → 10s 后放弃，重试按钮；5400102（DRM）→ 不显示封面/时长，提示“受保护内容”；文件被删除 → 标记缺失；Extractor 崩溃/服务死亡（5400105，批量 API 有）→ 重建实例，降级为“仅文件名+大小”；解析出 0×0/0ms → 视为未知。
- **性能预算**: 1080p MP4 元数据 ≤150ms/文件；4K MKV ≤500ms（真机 D）；并发 2 时 CPU ≤1 核 20%；1000 个文件后台补齐 ≤5 分钟；内存峰值 ≤64MB；失败重试不超过 2 次。
- **测试与验收**: 模拟器：MP4/MKV/MP3/FLAC/WAV/SRT；无元数据文件；损坏文件（截断）；中文/日文标签；旋转 90/180/270；HDR 样本（能读出 `hdrType` 即可）；DRM 样本（预期失败）；批量 1000 个导入后台任务不 ANR。通过：95% 常见文件元数据正确（时长误差 ≤1s、分辨率精确）、失败不阻塞列表、无 fd 泄漏（连续 1000 次后 fd 数稳定）。
- **风险 / Spike**: `duration` 单位需用 3 个样本核对（官方文档 ms vs 实际）；`videoOrientation` 与容器 rotate 的符号约定；HEVC/AV1 的 `tracks` 编码字符串是否稳定（用于信息面板）；MKV 内嵌字幕轨是否能从 `tracks` 识别（S-05 依赖）——Spike。

### L-06 缩略图/封面生成

- **优先级 / 里程碑**: P1 · M2
- **验收等级**: E（生成/缓存/失败路径）；真机 D 未验收（并发解码耗时、内存、10bit/HDR 取帧）
- **用户行为**: 列表/海报墙滚动时缩略图快速出现；未生成时显示类型占位（视频胶片/音乐音符/字幕文本）；生成失败显示断链图标，不反复重试；长按“重新生成封面”。缩略图不因滚动反复闪烁。
- **实现方案**: 两级队列：
  - L1 首屏：列表可见项 + 预取 20 项，优先级最高，尺寸 320×180（16:9）或按容器比例，WebP q75。
  - L2 后台：整个库补齐，尺寸 512×288，空闲/充电时执行（不接 `backgroundTaskManager`，仅前台）。
  - 生成：`fs.open` + `fs.dup` → `createAVImageGenerator()` → `fdSrc` → `fetchScaledFrameByTime(1_000_000, AV_IMAGE_QUERY_CLOSEST_SYNC, {width:320,height:180})`（@since 20）；API 12–19 用 `fetchFrameByTime(...,{width,height})`。音频用 L-05 的 `fetchAlbumCover`。
  - 落盘：`image.ImagePacker.packToFile(pixelMap, fd, {format:'image/webp', quality:75})`；磁盘路径 `thumb/<file_id>_<w>.webp`；写 RDB `thumb_state=1`。
  - 内存：`PixelMap` 用后 `release()`；内存 LRU 以“像素字节”计（预算 32MB），不是条目数；磁盘 LRU 200MB。
- **HarmonyOS API**:
  - `media.createAVImageGenerator()` @since 12；`AVImageGenerator.fdSrc` @since 12；`fetchFrameByTime(timeUs, AVImageQueryOptions, PixelMapParams)` @since 12；`fetchScaledFrameByTime(timeUs, queryMode, outputSize?: OutputSize)` @since 20；`release()` @since 12；错误码 5400102/5400106。
  - `AVImageQueryOptions`：NEXT_SYNC=0 / PREVIOUS_SYNC=1 / CLOSEST_SYNC=2 / CLOSEST=3 @since 12。
  - `PixelMapParams{width?,height?}` @since 12：必须 >0 且 ≤ 原视频宽高，否则**不缩放**（d.ts 明确）；`OutputSize` @since 20。
  - `@ohos.multimedia.image.d.ts`：`createImageSource(uri|fd)` @since 6/9；`createPixelMap`；`ImagePacker.packToFile(source: PixelMap, fd, options)` @since 11；`PackingOption{format,quality}`，format 支持 image/jpeg、image/webp、image/png、image/heic @since 12；`quality` 0–100。
  - `@ohos.file.fs.d.ts`：`open`/`close`/`dup`/`stat`。
  - 权限：无。设备：`SystemCapability.Multimedia.Media.AVImageGenerator`；DRM 内容禁止生成（预期 5400102/权限失败）。
- **最佳实践**: 每帧一个 generator 实例或串行复用（d.ts 未承诺并发安全，按“一任务一实例”实现最稳）；`timeUs` 用 1s 或 10% 时长，避免黑场首帧；`CLOSEST_SYNC` 比 `CLOSEST` 快 3–10 倍，列表用前者，拖动预览（P-13）用后者；磁盘文件先写 `.tmp` 再 rename；缩略图 URL 带 `file_id+mtime` 版本，源文件替换后自动失效；滚动快速滑动时取消未开始的 L1 任务（generation token），已开始的允许完成并写缓存；不在 `aboutToAppear` 同步读盘。
- **最新特性**: `fetchScaledFrameByTime` @since 20（直接缩放，省一次 PixelMap 缩放）；`OutputSize` @since 20；API 23 的 `fetchFramesByTimes` 适合一次生成 10 张时间轴缩略图（P-13），但列表不要用；`image/heic` 编码 @since 12（封面归档可选，不作为列表格式）。API 20 以下用 `fetchFrameByTime` + `PixelMap.scale`（内存多一份，需计入预算）。
- **动效 / 视觉 / 触觉**: 图片加载 150ms 交叉淡入（`opacity` 0→1，`ease-out`），占位为中性灰 + 类型图标；失败图标 12% 红底；滚动时不播放缩放动画；减少动效模式直接切换无淡入。
- **失败 / 降级**: 5400106 → 用文件类型占位，不再重试；超时（自定义 8s）→ 标记 `thumb_state=3`，24h 后重试一次；磁盘满 → 停止后台队列，保留内存 LRU；图片解码失败 → 删除损坏缓存并重建；DRM → 占位 + 锁图标；生成期间文件被删除 → 清理任务并标记缺失。
- **性能预算**: 首屏 20 张 ≤500ms（并行 2）；单张 1080p ≤120ms、4K ≤300ms（真机 D）；滚动 60fps，单帧主线程 ≤8ms；内存 LRU 32MB + 解码峰值 ≤48MB；磁盘写入 ≤30MB/1000 张；后台补齐 1000 张 ≤10 分钟、CPU ≤30%。
- **测试与验收**: 模拟器：MP4/MKV/TS/MP3/FLAC；竖屏视频；黑场开头；损坏文件；DRM 样本；快速滚动 1000 项；断网；磁盘满注入；缓存删除后重建。通过：无 OOM、无重复生成（同一 file_id 只生成一次）、滚动无白块超过 300ms、失败率 <2%（正常样本）。
- **风险 / Spike**: 模拟器软解取帧速度可能极慢（4K 数秒），不能作为真机性能证据；10bit/HDR 取帧是否输出 SDR 需确认（与 K-34 协同）；`fetchScaledFrameByTime` 的 `OutputSize` 宽高比失真问题（只传 width 时按比例，需实测）；并发 2 是否触发 codec 实例上限（与 K-12 协同）。

### L-07 媒体库扫描/增量/重扫

- **优先级 / 里程碑**: P0 · M1-C
- **验收等级**: E（流程/增量/断点）；真机 D 未验收（1 万文件真实目录耗时）
- **用户行为**: “扫描文件夹”→ DocumentViewPicker 选目录（FOLDER）→ 显示“发现 N 个视频/音频/字幕”→ 确认导入 → 进度“已处理/总数”，可暂停/继续/取消；再次进入同一目录只处理新增/修改文件；支持“完全重扫”（重建索引，不重复复制）。扫描中断后重启从 checkpoint 继续。
- **实现方案**: 显式 BFS，不用 `recursion:true`（避免一次性返回巨大数组）：
  1. 目录 URI 持久化（L-04），`fs.listFile(dir, { listNum: 500 })` 取一批（**不带 suffix filter**：Filter 可能把子目录一起过滤掉，导致遍历中断）；对每个名字 `fs.stat` 分类：目录入队、文件按扩展名白名单（大小写不敏感）与大小阈值筛选。
  2. 深度上限 12、单目录条目上限 5000、总条目上限 100000；跳过 `.` 开头、`@` 缓存目录、`Android/`、`LOST.DIR`、`*.tmp`、`*.part`。
  3. 步骤 1 已取得 `ino/size/mtime`；与 RDB `scan_entry(uri, ino, size, mtime, file_id)` 比对：相同 → 跳过；size/mtime 变 → 重新提取元数据+缩略图；ino 变 → 视为新文件。
  4. 字幕按同名同目录自动关联（S-05）；视频旁 `poster.jpg`/`<basename>.jpg` 作为候选封面（L-16）。
  5. checkpoint 每 200 个文件写 RDB（`scan_root.last_uri`, `processed`, `total_est`），事务提交。
  6. 扫描导入是“引用模式”：不复制文件；播放用 Document URI；若用户选择“复制到媒体库”，则走 L-04 复制管线（大目录默认不复制，避免双倍空间）。
- **HarmonyOS API**:
  - `@ohos.file.picker.d.ts`：`DocumentSelectMode.FOLDER` @since 11、`DocumentSelectOptions.selectMode` @since 11、`authMode` @since 12（2in1，配合 `defaultFilePathUri` 预授权）。
  - `@ohos.file.fs.d.ts`：`listFile(path, options?: ListFileOptions)` @since 11；`ListFileOptions{recursion?, listNum?, filter?}`；`Filter{suffix?, displayName?, mimeType?(reserved), fileSizeOver?, lastModifiedAfter?, excludeMedia?}` @since 10；`listFileExt(path, options?: ListFileExtOptions)` + `FileFilter` @since 26.0.0（更细的文件名过滤，API 20 不可用）；`stat` @since 9（`ino: bigint`, `size`, `mtime`, `isFile()`, `isDirectory()`）；`access` @since 9。
  - `@ohos.file.fileuri.d.ts`：`FileUri(uri).getFullDirectoryUri()`、`isRemoteUri()`。
  - `@ohos.fileshare.d.ts`：`persistPermission`/`activatePermission`/`checkPersistentPermission`（L-04）。
  - 权限：FILE_ACCESS_PERSIST；无媒体读权限（扫描通过 Document 授权，不通过媒体库）。
  - 错误码：13900002（不存在）、13900012（权限拒绝）、13900018（不是目录）、13900022（fd 过多）、13900025（空间不足）、13900042。
- **最佳实践**: `listFile` 的 `listNum` 必须设上限（官方建议分页）；不要用 suffix filter 做目录遍历（可能过滤掉目录），先 list 再 stat 分类；每批之间 `await` 一个宏任务让 UI 呼吸；`fs.stat` 失败的文件跳过并计数（不要中断整批）；目录循环用 Set 去重（符号链接/大小写）；`ino` 是 bigint，不能直接 JSON 序列化，转字符串存 RDB；扫描期间禁止同时做“复制导入”大批任务（I/O 争抢）；`excludeMedia:true` 会排除媒体库文件（本场景保持 false）。
- **最新特性**: API 26 新增 `listFileExt` + `ListFileExtOptions`/`FileFilter` @since 26.0.0（支持按文件名模式/大小/时间更细过滤；API 20 不可用，需运行时按 API 版本门控，低版本继续用 `listFile`+`Filter`）；`fileUri.isRemoteUri()` @since 12（识别远程 URI，避免对 SMB/云盘误扫描）；API 21+ Picker 无选择数上限（但目录选择仍限 1 个，d.ts 明确“一次最多一个目录”）。低版本保持 API 11 能力。
- **动效 / 视觉 / 触觉**: 扫描进度条 200ms 平滑插值（不要每文件跳）；发现计数数字 300ms 滚动；暂停按钮切换 100ms；无触觉（长任务避免打扰）。
- **失败 / 降级**: 目录授权失效 → 停止扫描、保留已入库条目、提示重新授权；子目录 13900012 → 跳过该子树并计入“无权限 N”；扫描中拔出存储（SD/USB）→ 13900002，暂停并提示；条目超限 10 万 → 停止并提示“目录过大，请选择子目录”；checkpoint 损坏 → 从头扫（幂等，不重复复制）；`ino` 不可用（部分远程 URI）→ 退化为 `path+size+mtime`。
- **性能预算**: 1 万文件（无复制）扫描 ≤90s（真机 D，未验收）；每 1000 文件 RDB 写入 ≤1s；内存恒定 ≤32MB（不累积文件数组）；UI 帧率 ≥55fps；扫描期间播放不卡顿（I/O 优先级低于播放）。
- **测试与验收**: 模拟器：100/1000/10000 个文件（脚本生成）；新增/修改/删除/重命名；中文/日文/特殊字符路径；深层嵌套 12 层；符号链接循环；权限撤销；中断恢复；重复扫描幂等。通过：无重复 RDB 行、增量扫描处理数=变更数、断点续扫不重头、取消后无后台任务残留。
- **风险 / Spike**: Document 目录授权是否覆盖子目录（**P0**，L-04 同）；`listFile` 对 Document URI 的支持与性能（d.ts 未明确 URI，但 fs 系列普遍支持）——Spike 必做；`ino` 在分布式/远程 URI 的稳定性；模拟器目录选择器是否支持 FOLDER——待验证。

### L-08 历史/最近/继续观看

- **优先级 / 里程碑**: P0 · M1-C
- **验收等级**: E
- **用户行为**: 首页“继续观看”卡片显示上次未看完的 5 项（封面/进度条/剩余时长）；“最近播放”按时间倒序；点击卡片从上次位置续播；播放完成（≥90% 或最后 30s）从“继续观看”移除并进入历史；可单条删除/清空历史；隐私锁开启时，锁定的条目在锁屏态显示为“已锁定”，不显示标题/封面。
- **实现方案**: RDB `playback_progress(media_id PK, position_ms, duration_ms, completed, updated_at, play_count)`（ADR-011 canonical；`history` 仅兼容视图，禁止双写）；`media_item` 存标题/封面。播放器每 5s 或进度变化 ≥1% 写一次（节流，事务批量合并）；暂停/退出/切后台立即 flush；`position_ms` 以 AudioClock 为准（K-05）。续播判断：`position > 30s && position < duration*0.95 && !completed`；完成阈值可配置（90%/95%/最后 30s，P-11）。写进度前过统一过滤器（L-14 隐私/缺失）。列表查询：`ORDER BY updated_at DESC LIMIT 20`，索引 `(updated_at)`；继续观看索引 `(completed, updated_at)`。
- **HarmonyOS API**:
  - `@ohos.data.relationalStore.d.ts`：`getRdbStore(context, config)` @since 9；`StoreConfig.securityLevel` S1–S4；`executeSql`、`batchInsert`、`querySql`、`beginTransaction/commit/rollBack` @since 9；`RdbStore.version`。
  - `@ohos.data.preferences.d.ts`：`getPreferences` @since 9（只存“完成行为默认值/是否显示继续观看”等 UI 偏好）。
  - 播放进度来源：`AVPlayer.currentTime` / `on('timeUpdate')`（01 文档）；Native 引擎由 PlaybackClock 上报。
  - 错误码：RDB 14800000（内部错误）、14800011（数据库损坏）、14800014（实例已关闭）、14800015（数据库无响应/忙）；文件缺失用 `fs.access` 的 13900002。
  - 权限：无。设备：全设备。
- **最佳实践**: 写频率上限 0.2Hz（5s），用“脏标记 + 定时 flush”而非每次 timeUpdate 写库；`updated_at` 用单调时钟+墙钟组合，防止用户改时间导致排序错乱；完成阈值只在“自然播放到结尾”时用 90%，用户手动 seek 到 99% 不自动完成（避免误判）；删除文件时级联删除 playback_progress（`ON DELETE CASCADE` 或应用层事务）；清空历史保留收藏；隐私锁条目不写缩略图到磁盘缓存（或加密缓存）。
- **最新特性**: RDB 支持 `querySqlWithoutRowCount` @since 23（大列表少一次 count，性能更好，API 20 不可用）；`batchInsertWithConflictResolution` @since 18（upsert 历史，避免先查后写）；API 26 的 `LiteResultSet` 降低内存。低版本用 `INSERT OR REPLACE`。
- **动效 / 视觉 / 触觉**: 继续观看卡片进度条 `motion.fast` 120ms 宽度过渡；删除条目 `motion.normal` 200ms 高度+透明度收起（列表重排 250ms `motion.pageExit`）；清空历史二次确认，确认后 `motion.exit` 150ms 淡出；无触觉。
- **失败 / 降级**: RDB 打开失败（损坏）→ 重建空库并提示“历史已重置”，不阻塞播放；写历史失败 → 内存队列重试 3 次，仍失败丢弃（播放优先）；文件缺失 → 卡片显示“文件已移动”，点击提示重新定位；隐私锁开启 → 查询层过滤。
- **性能预算**: 写历史 ≤2ms/次（批量 20 条 ≤15ms）；首页继续观看查询 ≤10ms（1 万条）；列表滚动 60fps；冷启动读取 ≤50ms。
- **测试与验收**: 模拟器：播放 10s/1min/95%/结束；杀进程恢复；暂停写库；快速 seek 不刷爆；删除文件；清空历史；隐私锁；系统时间修改；1 万条历史查询。通过：续播位置误差 ≤2s、完成判定符合配置、无重复行、无丢失最近一条。
- **风险 / Spike**: 多引擎（A/B/C）进度单位统一（ms）；后台被杀时最后一次 flush 可能丢失（接受 ≤5s 误差，需在文档声明）；隐私锁与缩略图缓存的边界（X-03）。

### L-09 搜索/筛选/排序

- **优先级 / 里程碑**: P0 · M1-C
- **验收等级**: E（1 万条模拟数据可验功能与粗略性能）；真机 D 未验收（真实 1 万条 + 缩略图并发）
- **用户行为**: 顶部搜索框输入即搜（200ms 防抖），结果显示标题/文件名/文件夹匹配；筛选器：类型（视频/音频/字幕）、时长（<10min/10–60min/>60min）、分辨率（SD/HD/FHD/4K）、文件夹、收藏；排序：最近添加/名称/时长/大小/最近播放；清空条件一键恢复。搜索中显示“N 个结果”，无结果空态给出“清除筛选”。
- **实现方案**: RDB 查询 + 预计算列：
  - `media_item` 扩展列：`title_norm, file_name_norm, pinyin_norm, folder_id, media_type, duration_ms, width, height, size, date_added, last_played`（canonical `id`/`file_id`/`source_uri` 见 ADR-011）。
  - 搜索：ASCII 用 `LIKE 'q%'` 走索引；中文用 `search_ngram` 表（2-gram 倒排：`ngram, file_id`），查询 `q` 的 2-gram 交集，再回表；单字查询退化为 `LIKE '%q%'`（限制 ≤200 结果）。
  - 排序：白名单枚举映射到固定 SQL，不拼接用户字符串；分页用 keyset（`WHERE sort_key < ? LIMIT 50`），不用大 OFFSET。
  - 过滤组合：动态 WHERE + 预编译绑定；最多 6 个条件。
  - UI：`Search` 组件 + `List`/`Grid` + `LazyForEach`；输入法组合期不查询（`onSubmit`/防抖）。
- **HarmonyOS API**:
  - `@ohos.data.relationalStore.d.ts`：`querySql(sql, bindArgs)` @since 9；`ResultSet.getColumnIndex/getString/getLong`；索引通过 `executeSql('CREATE INDEX ...')`。
  - ArkUI：`Search` 组件（`ets/component/search.d.ts`，@since 8）、`List`/`Grid`/`LazyForEach`（@since 7/8）、`TextInput` 的 `enterKeyType`。
  - 权限：无。设备：全设备。
- **最佳实践**: 所有搜索输入参数化绑定（防 SQL 注入）；`title_norm` 在导入时统一 `toLowerCase` + Unicode NFKC + 去首尾空格；中文 2-gram 表在导入/改名时增量维护（同一事务）；搜索结果上限 200，超出提示“缩小范围”；排序变化时重置滚动到顶部（或保持位置，按产品决策：本设计选择重置）；1 万条以内不引入搜索引擎（如 FlexSearch），RDB 足够。
- **最新特性**: RDB `querySqlWithoutRowCount` @since 23（搜索计数分离）；`LiteResultSet` @since 23（大结果集内存更低）；ArkUI `Search` 的 `searchIcon`/`cancelButton` 样式随主题（V-09）。API 20 设备用普通 `querySql`，结果集及时 `close()`。
- **动效 / 视觉 / 触觉**: 结果列表过滤 150ms 交叉淡入（仅变化项）；筛选 chip 选中 120ms 背景/边框过渡；空态图标 200ms 淡入；输入无触觉；下拉刷新用系统动效。
- **失败 / 降级**: 查询超时（>500ms）→ 取消并提示“搜索较慢，请加关键词”；RDB 异常 → 回退内存过滤（仅当前已加载 200 条）并提示；无拼音库 → 拼音搜索关闭（设置项灰显）；中文单字查询 → 限制结果并提示；筛选无结果 → 空态。
- **性能预算**: 1 万条：前缀搜索 p95 ≤80ms、2-gram 中文 ≤150ms、单字 LIKE ≤300ms；筛选+排序 ≤120ms；输入到首屏结果 ≤250ms（含 200ms 防抖）；滚动 60fps。
- **测试与验收**: 模拟器：1 万条脚本数据；中英文混合；emoji；重名；空查询；6 条件组合；排序稳定性；快速输入 20 字符；SQL 注入字符串（`' OR 1=1 --`）；结果分页 10 页。结果正确、无注入且滚动无白块时通过。模拟器 p95 用于相对回归。真机搜索 p95 按 `PB-LIB-02` 判定。[92 §3.3](92-performance.md#33-全场景预算总表目标--护栏--失败)
- **风险 / Spike**: 2-gram 表使库体积增加约 15–25%，1 万条可接受，10 万条需评估；中文分词边界（“流浪地球” vs “地球”）用 2-gram 可覆盖子串，但语义搜索不做承诺；拼音库需内置（体积/许可证）——若引入，选 MIT/Apache 的轻量库并记 NOTICE。

### L-10 收藏/合集

- **优先级 / 里程碑**: P1 · M2
- **验收等级**: E
- **用户行为**: 条目心形按钮一键收藏；可建“合集”（如“诺兰”“纪录片”），一个条目可属于多个合集；合集页可排序/重命名/删除（删除合集不删条目）；收藏与合集可导出为 M3U（L-13）；隐私锁定时收藏内容不在锁屏预览显示。
- **实现方案**: RDB `favorite(file_id PK, created_at)`、`collection(id, name, cover_file_id, created_at, sort_order)`、`collection_item(collection_id, file_id, sort_order, added_at, PK(collection_id,file_id))`。查询：合集列表带 count 与 4 宫格封面（取前 4 个 item 的缩略图）。删除条目级联清理。导出：生成 M3U8（相对路径）。导入：暂不支持合集导入（M3 可选 JSON）。
- **HarmonyOS API**: RDB（同 L-08；错误码 14800000/14800011/14800014/14800015）；ArkUI `Grid`/`List`、`Menu`、`Dialog`；缩略图来自 L-06 缓存。权限：无。设备：全设备。
- **最佳实践**: 收藏/取消收藏乐观更新（先 UI 后写库，失败回滚 + toast）；合集封面不单独生成，动态取前 4 项缩略图拼贴（避免额外存储）；合集名唯一（`UNIQUE(name)`）且长度 ≤50；排序用 `sort_order` 整数间隔 1024，插入取中值，间隔耗尽时后台重排；删除合集用事务；导出前过隐私过滤器（L-14）。
- **最新特性**: RDB `batchInsertWithConflictResolution` @since 18（批量加入合集）；`Grid` 的 `cachedCount` 与 `LazyForEach`（API 20 可用）。低版本无差异。
- **动效 / 视觉 / 触觉**: 心形 `motion.spring.snappy`（`springMotion(0.28, 0.82, 0)`，不写 duration）填充 + 一次轻触觉（可关闭）；合集卡片 150ms 按压缩放 0.97（`motion.exit`）；删除合集 200ms 收起（`motion.normal`）；网格 4 宫格无动画。
- **失败 / 降级**: 写库失败 → 回滚 UI 并提示；合集重名 → 输入框即时校验；封面缺失 → 用首个 item 类型占位；隐私过滤导致合集为空 → 显示“内容已隐藏”。
- **性能预算**: 收藏切换 ≤16ms UI 响应；1000 个合集查询 ≤50ms；合集详情 1 万条分页 ≤30ms/页；封面拼贴解码 ≤4 张缩略图。
- **测试与验收**: 模拟器：收藏/取消/重复点；建 100 个合集；重名；删除；条目多合集；隐私锁定；导出。通过：状态与 DB 一致、无重复、删除不误删条目。
- **风险 / Spike**: 合集封面拼贴在小屏的视觉一致性（V-08）；合集数量上限（建议 1000）；导出大合集（1 万条）耗时。

### L-11 播放列表 CRUD

- **优先级 / 里程碑**: P0 · M1-C
- **验收等级**: E
- **用户行为**: “新建播放列表”→ 命名 → 从媒体库多选加入；列表页可重命名/删除/复制；详情页可拖动排序、左滑移除、多选删除、去重、搜索；重复添加同一文件默认忽略并提示“已在列表中”；删除播放列表不删除媒体文件。
- **实现方案**: RDB `playlist(id, name, created_at, updated_at, cover_file_id)`、`playlist_item(playlist_id, file_id, order_index, added_at, PK(playlist_id,file_id))`。所有变更单事务；`updated_at` 触发列表重排。排序：`order_index` 整数步长 1024，拖拽后只更新受影响项（写区间），间隔不足时重排（1..N*1024）。去重：`PRIMARY KEY(playlist_id,file_id)` + `INSERT OR IGNORE`。播放：把列表项快照成运行时队列（L-12），不直接绑定 DB 游标（避免播放中编辑导致跳项）。
- **HarmonyOS API**: RDB（`beginTransaction/commit/rollBack` @since 9、`executeSql`、`batchInsert`；错误码 14800000/14800001/14800011/14800014/14800015）；ArkUI `List` 的 `onItemDragStart/onItemDrop`（@since 8）、`SwipeAction`、`Checkbox`。权限：无。设备：全设备。
- **最佳实践**: 播放列表名称唯一性不做全局唯一（允许同名，界面加“（2）”），避免用户命名冲突；拖动排序时禁用列表懒加载的 item 复用错位（key 用 `file_id+order_index`）；1 万条列表只渲染可视区 + `cachedCount: 20`；删除播放列表先确认（含条目数）；导入/导出走 L-13；列表封面取第一项缩略图，空列表用占位。
- **最新特性**: API 18 `batchInsertWithConflictResolution` 批量加入；API 23 `querySqlWithoutRowCount` 大数据量；ArkUI 拖拽在 2in1 支持鼠标（G-20）。低版本用循环插入（100 条内可接受）。
- **动效 / 视觉 / 触觉**: 列表项拖拽 `motion.spring.snappy` 让位（`springMotion(0.28, 0.82, 0)`，不写 duration）；删除 `motion.normal` 200ms 高度收起 + `motion.fast` 120ms 背景红；新建对话框 150ms 淡入（`motion.exit`）；拖拽开始一次轻触觉（可关闭）；空列表插画淡入 200ms（`motion.normal`）。
- **失败 / 降级**: 事务失败 → 整体回滚并 toast；文件缺失项在列表显示灰色“缺失”，播放时跳过并提示；1 万条上限（超出拒绝并建议拆分）；RDB 损坏 → 只读模式，禁止编辑并提示导出备份（L-20）。
- **性能预算**: 打开 1000 条列表 ≤150ms；拖动排序写库 ≤20ms；批量加入 200 条 ≤100ms；1 万条列表首屏 ≤300ms。
- **测试与验收**: 模拟器：建/改名/删/复制；0/1/1000/10000 条；重复加入；拖拽到首尾/中间；多选删除；播放中编辑列表（队列不受影响）；文件缺失；杀进程恢复。通过：顺序持久化正确、无重复、无丢失、播放不中断。
- **风险 / Spike**: 大规模重排（1 万条）写放大；拖拽与滚动冲突（长按阈值）；列表项 key 复用导致缩略图错位——需 UI 测试。

### L-12 队列 CRUD/排序/多选/去重/搜索

- **优先级 / 里程碑**: P0 · M1-C
- **验收等级**: E
- **用户行为**: 播放任意条目后形成“当前队列”；队列面板可看当前项/下一项、拖动排序、删除、清空、去重、搜索、多选加入播放列表；上一首/下一首遵循队列顺序；随机/循环模式改变播放顺序但不改列表顺序；关闭播放器后队列可选择“保留/清空”（设置）。
- **实现方案**: ArkTS 状态机 + 内存队列（`QueueItem[]`，含 `file_id/uri/title/duration`），不直接把 AVPlayer playlist 当队列（API 26 才有）。播放调度由 QueueController 负责：`next/prev` 按模式（顺序/单曲循环/列表循环/随机）计算；随机用 Fisher–Yates 预生成顺序数组，保证一轮内不重复（“随机不重复直到一轮结束”）。队列可持久化为 `queue_snapshot`（单行 JSON 或表），冷启动恢复但**不自动播放**。多选/去重/搜索复用 L-11 的组件与逻辑；队列项去重 key = `sandbox_path + size`。与 G-16（播放列表 UI）、P-06（上一首/下一首）协同。AVPlayer 原生 playlist（@since 26）仅在 API 26+ 且“连续同容器文件”场景可选，默认不用，避免行为分叉。
- **HarmonyOS API**:
  - 播放：`AVPlayer`（01 文档）或 Native 引擎；`AVPlayer` 播放列表 API：`addPlaybackMediaSource(src, id?)`、`removePlaybackMediaSource(id)`、`clearPlaybackList()`、`advanceToNextMediaSource()`、`advanceToPrevMediaSource()`、`getCurrentMediaSource()`、`advanceToMediaSource(id)` 全部 **@since 26.0.0**（API 20 不存在 → 必须自管）。
  - RDB（快照/多选加入播放列表；错误码 14800000/14800011/14800014/14800015）；ArkUI `List` 拖拽/多选/`Search`。
  - 权限：无。设备：全设备。
- **最佳实践**: 队列只存轻量字段，播放时再解析 URI/元数据（避免队列持有大量 PixelMap）；切歌前预取下一项 `fd`/`MediaSource`（≤2 项），但不预解码；随机模式切换时保留当前项，重排其余；删除当前项 → 自动播下一项（若队列空则停止）；队列快照 1 万项上限；队列编辑与播放线程通过消息串行化，避免竞态；`currentIndex` 用 id 而非索引，防插入后错位。
- **最新特性**: AVPlayer playlist @since 26（可选优化，需真机验证 gapless/切轨行为）；RDB batch @since 18；ArkUI `List` 的 `childrenMainSize` @since 12 可优化大列表滚动（API 20 可用）。低版本无差异。
- **动效 / 视觉 / 触觉**: 队列面板从底部 300ms `motion.panel`（标准曲线，不写 spring）上滑；当前项高亮 150ms（`motion.exit`）；拖动让位 `motion.spring.snappy`（不写 duration）；删除 200ms（`motion.normal`）；切歌时列表轻微 80ms 淡变（`motion.micro`）；无触觉（避免频繁）。
- **失败 / 降级**: 下一项文件缺失 → 跳过并 toast“N 项已跳过”，继续下一项；全部缺失 → 停止并回到空闲态；预取失败 → 正常起播（首帧变慢）；队列快照损坏 → 丢弃并提示；随机模式一轮结束 → 重新洗牌且避免与上一轮末项相同。
- **性能预算**: 队列 1 万项操作（增删/排序/搜索）≤50ms；切歌调度 ≤10ms（不含解码）；预取不阻塞 UI；内存队列 1 万项 ≤5MB；播放中编辑队列不掉帧。
- **测试与验收**: 模拟器：0/1/2/1000/10000 项；顺序/循环/单曲/随机；删除当前/首/尾；拖动；去重；搜索；清空；杀进程恢复；播放中编辑；全部缺失。通过：顺序符合模式、无重复播放（一轮内）、无越界、无停止后仍出音。
- **风险 / Spike**: API 20 与 26 的队列行为差异（是否启用 AVPlayer playlist）需 A/B 测试；随机算法“一轮不重复”的边界（队列变更时）；预取 fd 与播放器 fd 竞争（必须 dup）。

### L-13 M3U/PLS 导入导出

- **优先级 / 里程碑**: P1 · M2
- **验收等级**: E
- **用户行为**: 导入 `.m3u/.m3u8/.pls` → 解析出条目并预览（可勾选）→ 加入媒体库/新播放列表；导出播放列表/队列为 `.m3u8` 或 `.pls` → 系统保存对话框 → 成功提示路径（不含隐私目录）；相对路径条目在导出时按播放列表所在目录转换。
- **实现方案**: 
  - 读取：`DocumentViewPicker` 过滤 `['播放列表|.m3u,.m3u8,.pls']` → `fs.readText(path, {encoding})`，先按 UTF-8 严格解码；失败用 `util.TextDecoder('gbk')`（d.ts 支持 gbk/gb18030/big5）。限制文件 ≤2MB、条目 ≤10000。
  - M3U：识别 `#EXTM3U`、`#EXTINF:<duration>,<title>`、`#EXTGRP`、`#EXTVLCOPT`（忽略但保留原始行用于导出注释）；相对路径相对列表文件目录解析；`http/https` 保留 URL（进入 N 域）；`file://` 转 URI。
  - PLS：INI 解析 `[playlist]`、`FileN/TitleN/LengthN`，N 从 1 连续；缺失 Title 用文件名。
  - 导入：解析结果先展示（标题/时长/类型/是否存在），用户确认后批量加入；本地条目默认**复制到沙箱**（L-04），也可选“仅引用”（要求来源目录已被授权，L-07）；本地路径必须位于已授权根或沙箱内，拒绝 `..` 穿越与绝对路径越界。
  - 导出：`DocumentViewPicker.save({ newFileNames:['HyPlayer-<name>.m3u8'], fileSuffixChoices:['M3U8|.m3u8'] })` → 写 `#EXTM3U` + `#EXTINF` + 相对路径（同设备）/绝对 URL；不导出隐私条目；不写入凭据 header。
- **HarmonyOS API**:
  - `@ohos.file.fs.d.ts`：`readText(filePath, {encoding})` @since 9（`ReadTextOptions` 继承 `Options{encoding}` @since 11）、`open/write/close`、`stat`。
  - `@ohos.util.d.ts`：`TextDecoder(encoding)` 支持 utf-8/gbk/gb18030/big5/utf-16le 等（d.ts 列表）。
  - `@ohos.file.picker.d.ts`：`DocumentSaveOptions{newFileNames, defaultFilePathUri, fileSuffixChoices}` @since 9/10；`DocumentViewPicker.save()` @since 9；`getSelectedIndex()` @since 14。
  - 错误码：fs 13900002/13900012/13900025/13900042；Picker 401（参数）/13900012（权限）。
  - 权限：无（Picker 保存授权）。设备：全设备。
- **最佳实践**: 不允许用 M3U 中的路径直接 `fs.open` 未授权路径（安全：路径穿越/SSRF）；导入前把条目映射到 `file://` 或 http(s) 白名单；`#EXTINF` 时长仅作展示，实际以 L-05 元数据为准；导出统一 UTF-8 无 BOM、LF；标题中的逗号/换行转义；相对路径使用 `/`；不覆盖已有文件（Picker 处理冲突）；导入后不自动播放。
- **最新特性**: `DocumentSaveOptions.autoCreateEmptyFile` @since 23（2in1，可选）；`DocumentPickerMode.DOWNLOAD` @since 12（导出到下载目录）；API 26 `allowsMulFolderSelection` 不影响本功能。低版本用默认保存流程。
- **动效 / 视觉 / 触觉**: 导入预览列表 150ms 淡入；勾选 120ms；导出成功 200ms 对勾 + 轻触觉（可关闭）；解析失败红色 banner 120ms 滑入。
- **失败 / 降级**: 编码识别失败 → 提示选择编码（UTF-8/GBK）；超大文件 → 拒绝并提示；单条路径无效 → 跳过并计数；网络 URL 在导入时不探测（播放时 N 域处理）；PLS 序号断裂 → 按存在的最大 N 解析；导出失败（空间/权限）→ 保留内存结果并提供“重试/复制文本”。
- **性能预算**: 1 万条 M3U 解析 ≤300ms；导出 1 万条 ≤200ms；内存 ≤16MB；UI 不阻塞（TaskPool）。
- **测试与验收**: 模拟器：UTF-8/GBK/BOM/CRLF；相对/绝对/网络路径；含逗号标题；PLS 1/1000 条；路径穿越样本（`../../etc/passwd`）；导出后重新导入一致性；1 万条。通过：条目数/顺序/标题正确、危险路径被拒、导出可回读。
- **风险 / Spike**: GBK 编码的 `.m3u`（老播放器）覆盖率；`TextDecoder` 对 gb18030 支持已在 d.ts，但实际设备需验证；导出相对路径在“保存到其他目录”后失效（应提示或改用绝对 URI）。

### L-14 隐私目录排除

- **优先级 / 里程碑**: P0 · M1-C
- **验收等级**: E
- **用户行为**: 设置 → 隐私 → “排除的文件夹/规则”：可添加文件夹（从 Picker 选目录）、按名称通配符、按媒体类型；添加后列表/搜索/历史/缩略图立即不再出现（已生成缩略图要清理）；规则可临时停用；开启隐私锁后，被排除内容即使被直接播放也不写入历史、不生成缩略图、不出现在最近列表；删除规则不自动恢复已删除的库条目（需重扫）。
- **实现方案**: 统一定义 `ExclusionRule{type: folder_uri|path_prefix|name_glob|media_type|collection, value, enabled}`，存 RDB `exclusion`。**六个出口统一调用** `isExcluded(file_id, path, uri)`：
  1. 扫描/导入（L-07）：跳过并不写 RDB；
  2. 搜索/列表查询：SQL 层 `NOT EXISTS` 或预计算 `excluded` 列（性能优先，导入/规则变更时重算）；
  3. 历史写入（L-08）：拒绝写；
  4. 缩略图（L-06）：不生成，若已有则删除；
  5. 备份导出（L-20）：过滤；
  6. 日志/诊断（X-06）：路径 `%{private}`，规则值不打印。
  规则变更 → 事务内更新 `media_item.excluded` + 删除对应缩略图 + 清历史（可选，默认保留但隐藏）。隐私锁（X-03）是“显示层+写入层”双重门，与排除规则独立但叠加。
- **HarmonyOS API**: RDB/Preferences；`fs.unlink` 清理缩略图（错误码 13900002/13900012/13900042）；`fileUri` 规范化路径（`FileUri` 继承 `@ohos.uri.URI`，可用 `path`/`scheme`/`authority` 属性，另见 `getFullDirectoryUri()`；URI 解码与大小写归一仍需应用层处理）。权限：无。设备：全设备。
- **最佳实践**: 路径比较前统一 URI 解码、大小写归一（Windows 来源/2in1）、去除末尾 `/`；规则只允许“用户选择的目录 URI”或沙箱内相对路径，禁止用户手输绝对路径（防误伤系统目录）；通配符只支持 `*`/`?`，长度 ≤128；隐私规则本身不写入崩溃日志；导出备份时排除规则也导出（用于恢复），但默认不导出被排除条目的标题；删除规则后不自动重新扫描（用户可控）。
- **最新特性**: 无专门系统 API；依赖 RDB `querySqlWithoutRowCount` @since 23 提升大库过滤性能；`fileUri.isRemoteUri()` @since 12 识别网络路径（网络源不参与本地排除）。API 20 用普通查询。
- **动效 / 视觉 / 触觉**: 规则添加 150ms 淡入（`motion.exit`）；删除 150ms 收起（`motion.exit`）；生效时列表 120ms 交叉淡出（`motion.fast`；不弹 toast，状态栏显示“已隐藏 N 项”）；无触觉。
- **失败 / 降级**: 规则 URI 失效（目录删除）→ 保留规则但标灰，不阻塞；路径规范化失败 → 该规则不生效并提示；过滤导致当前播放项被排除 → 不打断播放，仅不写历史/不显示封面；数据库 `excluded` 列与规则不一致 → 启动时后台重算（一次性任务）。
- **性能预算**: 1 万条规则匹配 ≤5ms/次（预计算列）；规则变更重算 ≤200ms/1 万条；搜索不受明显影响（p95 增量 ≤20ms）；缩略图清理 1000 张 ≤2s。
- **测试与验收**: 模拟器：目录/通配符/类型规则；规则叠加；规则停用；删除规则；搜索/历史/缩略图/备份四出口验证；路径大小写/URI 编码/中文；规则指向不存在目录；隐私锁叠加。通过：六出口一致、无泄漏（用日志 grep 路径验证）、性能达标。
- **风险 / Spike**: “隐私目录”与系统媒体库（相册）的边界：我们只排除自己库内的引用，不承诺从系统相册隐藏；URI 规范化在不同来源（docs/media/沙箱）差异需统一测试；规则误配导致用户“文件消失”的申诉路径（提供“查看全部”临时开关，需隐私锁）。

### L-15 1 万条库性能与缓存

- **优先级 / 里程碑**: P1 · M1.5
- **验收等级**: D（真机性能；模拟器只验功能/分页正确性，不能作为性能证据）
- **用户行为**: 1 万条媒体库冷启动 1.5s 内出现首屏；滚动 60fps；搜索 ≤250ms；切换排序 ≤300ms；导入 1000 条后台任务不影响前台；内存稳定不随滚动增长；低端设备自动降级（缩略图尺寸减半、预取减少）。
- **实现方案**: 
  - 冷启动：RDB 只查首屏 50 条（不 count 全表）；`COUNT(*)` 延迟到“总数”可见时异步；缩略图路径直接拼磁盘（不查表）。
  - 列表：`LazyForEach` + `cachedCount: 20`（低端 8）；item 固定高度，避免测量；`Grid` 用固定列数断点。
  - 分页：keyset（`date_added < ?`），每页 50；预取下一页在滚动剩余 10 项时触发。
  - 缩略图：内存 LRU 32MB（低端 16MB）+ 磁盘 200MB LRU（低端 100MB）；磁盘清理启动后延迟 30s 执行，按 `last_access` 删除；写入节流。
  - 索引：`(media_type, date_added DESC)`、`(date_added DESC)`、`(title_norm)`、`(folder_id)`、`(duration_ms)`、`(size)`；`search_ngram(ngram, file_id)`。
  - 设备分级：`deviceInfo.hardwareModel`/`sdkApiVersion` + 可配置性能档位（用户设置可覆盖）；低端：缩略图 240px、并发 1、预取 8、内存 LRU 16MB、关闭模糊/光效。
  - 测量：`@ohos.hiTraceMeter` 打点（cold_start、first_screen、scroll_jank、thumb_gen）；DevEco Profiler 抓 CPU/内存；自定义 `PerfLog`（Release 关闭）。
- **HarmonyOS API**:
  - RDB：`getRdbStore`、`querySql`、`executeSql`、索引；`querySqlWithoutRowCount` @since 23（可选）。
  - ArkUI：`LazyForEach`、`List.cachedCount`、`Grid`、`childrenMainSize` @since 12；`@ohos.arkui.StateManagement` V2（10 文档）。
  - `@ohos.deviceInfo.d.ts`：`deviceInfo.sdkApiVersion`、`hardwareModel`、`productModel`（用于分级，不是精确性能）。
  - `@ohos.hiTraceMeter.d.ts`：`hiTraceMeter.startTrace(name, taskId)`/`finishTrace(name, taskId)` @since 8（打点用，Release 关闭）。
  - 内存档位：先用设备分级配置 + 用户“性能模式”设置；不依赖系统内存查询（`@ohos.hidebug` 仅调试用途，Release 不启用）。
  - 权限：无。设备：真机 D。
- **最佳实践**: 禁止在 `build()` 中做查询/字符串拼接/日期格式化；时间格式化用预计算或 `Intl` 缓存；缩略图 `Image` 用 `syncLoad(false)`；列表项用 `@Reusable`（@since 10）减少创建；避免每次滚动触发 `onAreaChange`；RDB 结果集用完立即 `close()`；1 万条不一次性 `getAllObjects`；冷启动不预热全部缩略图。
- **最新特性**: API 23 `LiteResultSet`/`querySqlWithoutRowCount`（API 20 不可用，需门控）；ArkUI `@Reusable` @since 10、`@ReusableV2` @since 18（API 20 可用，需实测复用正确性）；API 26 本域无必需新增 API。降级路径：普通 `ForEach`（仅小列表）+ 减少预取。
- **动效 / 视觉 / 触觉**: 首屏骨架屏 300ms 内消失；列表滚动不做逐项动画；下拉刷新 200ms；低端设备关闭交叉淡入；无触觉。
- **失败 / 降级**: 内存压力（`onMemoryLevel`，10 文档）→ 清空内存缩略图 LRU、取消后台队列；磁盘满 → 停写缩略图，列表用占位；RDB 查询 >1s → 取消并显示“加载中”重试；低端设备自动降档并提示一次（可关闭）。
- **性能预算**: 冷启动首屏 ≤1.5s（真机 D，未验收）；1 万条滚动 60fps（掉帧 <1%）；搜索 p95 ≤250ms；内存峰值 ≤180MB（含缩略图）；缩略图命中率 ≥95%（二次进入）；导入 1000 条后台 CPU ≤30%。
- **测试与验收**: 模拟器：1 万条数据分页/滚动/搜索正确性；真机 D：冷启动 10 次取中位数、滚动 60s 掉帧统计、内存 30 分钟稳定性、低端机（若有）降档验证。通过阈值如上；未达则记录为“未验收”，不得宣称性能达标。
- **风险 / Spike**: 无真机 → 性能项全部“未验收”；`@Reusable` 与 `LazyForEach` 的组合在 API 20 的行为需验证；缩略图磁盘 LRU 的 `last_access` 更新频率（每次读都写会放大 I/O，改为内存记录+批量落盘）；1 万条 RDB 体积（含 2-gram）估算 20–40MB。

### L-16 海报墙

- **优先级 / 里程碑**: P1 · M2
- **验收等级**: E（布局/懒加载/空态）；真机 D 未验收（大图解码/滚动）
- **用户行为**: 媒体库切换“海报墙”视图：2:3 卡片网格，显示封面、标题、时长/进度、收藏标记；手机 2–3 列、平板 4–6 列、2in1 6–8 列（断点）；滚动懒加载；无封面用渐变占位+首字；点击进入详情/播放；长按多选。
- **实现方案**: `Grid` + `LazyForEach` + 断点（`display`/`windowSize` 或 `GridRow` 断点）；卡片宽高比 2:3，封面 `objectFit: Cover`，底部 48vp 渐变遮罩放标题（避免 text shadow 性能）；封面来源优先级：用户指定 poster > 同目录 `<basename>.jpg/png` > 视频首帧（L-06）> 类型占位；`cachedCount` 按列数 ×2；预取下一行；大图解码到显示尺寸（不加载原图）；平板/折叠用 `GridRow` 断点 600/840vp。
- **HarmonyOS API**: ArkUI `Grid`/`GridItem`/`LazyForEach`/`GridRow`（`ets/component/*`，@since 7/8/9）；`Image` 的 `objectFit`/`syncLoad(false)`/`alt`（解码失败走 `onError`，无业务错误码）；`@ohos.display` 获取窗口尺寸（或用 `onAreaChange`）；`@ohos.mediaquery`（`matchMediaSync`）做断点。权限：无。设备：phone/tablet/2in1。
- **最佳实践**: 卡片高度固定（宽度由列数决定），避免 `LazyForEach` 测量；封面统一 2:3 裁切，禁止在滚动中做 blur/阴影；标题单行省略，副标题一行；长按多选用 300ms 阈值；空态/加载态占位保持网格结构（防跳动）；下载/生成封面时只更新可见项；2in1 悬停显示 120ms 遮罩按钮（G-20）。
- **最新特性**: `Grid` 的 `cachedCount`/`columnsTemplate` 在 API 20 可用；不使用 HDS/`@ohos.arkui.advanced` 专用卡片（避免设备门控与视觉依赖）；断点用 `GridRow` + 窗口宽度，不依赖新 API。API 26 无必需新增能力。
- **动效 / 视觉 / 触觉**: 卡片进入 150ms 淡入+4vp 上移（仅首屏，滚动不重复）；按压缩放 0.97（120ms）；选中勾选 150ms；封面加载 150ms 交叉淡入；无触觉（除长按一次）。
- **失败 / 降级**: 封面缺失 → 渐变占位（按标题 hash 取色，低饱和）；解码失败 → 占位 + 断链角标；列数过多导致文字过小 → 最小卡片宽 120vp；低端设备列数上限 4、封面 240px；隐私条目 → 锁图标占位。
- **性能预算**: 首屏 20 张 ≤600ms；滚动 60fps；单张封面解码 ≤6ms（显示尺寸 360×540）；内存 ≤48MB；列数切换 200ms 内完成。
- **测试与验收**: 模拟器：0/1/100/10000 条；手机/平板/折叠/2in1 断点；横竖屏；深浅/AMOLED；封面缺失/损坏；隐私锁定；长按多选；滚动 60s。通过：无错位、无白块 >300ms、列数正确、内存稳定。
- **风险 / Spike**: 2:3 裁切对竖屏视频/横屏电影的视觉损失（允许设置“原始比例”模式）；平板断点与 HdsTabs（10 文档）协同；大图解码在模拟器上偏慢，不能作为真机证据。

### L-17 TMDB/NFO 刮削

- **优先级 / 里程碑**: P1 · M2
- **验收等级**: D（网络/真实片源/API key；模拟器只验解析与缓存逻辑）
- **用户行为**: 设置中开启“在线刮削”并填入 TMDB API Key（或使用本地 NFO）；对选中条目/整个库执行刮削 → 显示匹配候选（标题/年份/海报）→ 用户确认或自动取最高分 → 更新封面/简介/年份/评分/类型；失败不影响播放，列表显示原文件名；可关闭在线刮削，只用 NFO。
- **实现方案**: 
  - NFO 优先：同目录 `<basename>.nfo`（Kodi 风格 XML）→ `fs.readText`（≤2MB）→ `@ohos.xml.XmlPullParser` 解析 `<title>/<year>/<plot>/<genre>/<uniqueid>`；本地海报 `<basename>-poster.jpg`。
  - 在线：`@ohos.net.http` 调 TMDB v3（`/search/movie`、`/movie/{id}`、`/tv/{id}`），语言按系统 locale（zh-CN/en-US）；文件名片名解析：去除分辨率/编码/组名（正则），提取 title+year；匹配分数 = 标题相似度 + 年份 + 时长容差；阈值 <0.6 不自动应用。
  - 缓存：`scrape_cache(key, json, fetched_at)` 30 天；海报下载到 `cover/`，尺寸 w342；失败指数退避（1/5/30 分钟，最多 3 次）。
  - 隐私：默认关闭；API key 存 Asset Store（X-05）；请求只发标题/年份，不发本地路径/设备 ID；日志不打印 key/标题（`%{private}`）。
- **HarmonyOS API**:
  - `@ohos.net.http.d.ts`：`createHttp()`、`request(url, {method, header, readTimeout, connectTimeout, expectDataType})` @since 6/9；错误码 2300006（主机解析失败）、2300007（连接服务器失败）、2300008（服务器响应无效）、2300009（访问被拒绝）、2300028（超时）、2300047（重定向过多）。HTTP 4xx/5xx 通过响应码判断，不是 BusinessError。
  - `@ohos.xml.d.ts`：`XmlPullParser` @since 8、`parse(option)`。
  - `@ohos.file.fs.d.ts`：`readText`、`open/write`（海报落盘）；`@ohos.multimedia.image` 解码/压缩。
  - 权限：`ohos.permission.INTERNET`（user_grant? 实际为 system_grant normal，需在 module.json5 声明；以 PermissionDefinitions.json 为准——INTERNET 为 system_grant normal）。
  - 设备：D（网络真实可达性、TMDB 在部分地区不可达）。
- **最佳实践**: 不内置 API key；用户 key 只存 Asset Store；请求串行 3/秒（TMDB 限流 50/s，但移动端保守）；不自动重试 4xx；**NFO 解析禁止外部实体（XXE）：解析前字节级预扫描拒绝 `<!DOCTYPE`/`<!ENTITY`/XInclude，解析时 `supportDoctype:false`，限制大小 ≤2MB/深度/节点；不得假设“XmlPullParser 默认安全”**；与 S-13 TTML 共用 XML 安全封装；文件名解析只在本地做；刮削结果写 `scrape_source(nfo/tmdb/manual)`，用户手动覆盖优先；离线时只用缓存/NFO。
- **最新特性**: 无系统级新 API；`http` 的 `expectDataType`/`usingCache`（@since 9）可减少重复下载；API 26 的网络栈改进不影响接口。降级：无网络 → 本地 NFO/占位；TMDB 不可达 → 提示并保留手动编辑。
- **动效 / 视觉 / 触觉**: 匹配候选卡片 150ms 淡入；海报替换 200ms 交叉淡入；自动匹配成功轻触觉（可关闭）；失败 inline banner 120ms。
- **失败 / 降级**: 401（key 无效）→ 设置页提示；429 → 退避；超时 → 3 次后标记失败；无匹配 → 保留文件名并可手动搜索；NFO 损坏 → 跳过并记录；海报下载失败 → 保留首帧封面；用户关闭在线刮削 → 只读 NFO。
- **性能预算**: 单条刮削 ≤2s（网络正常）；100 条批量 ≤5 分钟（3/s）；内存 ≤32MB；海报 342×513 ≤40KB/张；不阻塞播放/滚动。
- **测试与验收**: 模拟器：NFO 正常/损坏/XXE 样本（`<!DOCTYPE`/`<!ENTITY`/外部实体/billion laughs）；无网络；401/429/超时注入；100 条批量；中文/英文/日文片名；手动覆盖。真机 D：TMDB 实际连通性、运营商网络、海外/国内差异。通过：无崩溃、无 key 泄漏、无文件读取/网络请求、失败可恢复、匹配准确率人工抽检 ≥80%（样本 50）。
- **风险 / Spike**: TMDB 服务在目标网络环境的可达性（**D 风险**）；API 条款/署名要求（TMDB 要求 attribution，个人使用也要显示 “This product uses the TMDB API but is not endorsed...”）；NFO 的编码（GBK/UTF-8）；文件名解析误匹配（如 “S01E01” 剧集）——M2 只做电影/单文件，剧集留 M3。

### L-18 Wi-Fi 传输

- **优先级 / 里程碑**: P1 · M2
- **验收等级**: D（真机局域网；模拟器只能验 UI/服务启动/二维码）
- **用户行为**: 设置 → “Wi-Fi 传输” → 显示二维码 + `http://<LAN IP>:<port>/<token>` + 6 位配对码 → 同一 Wi-Fi 下电脑浏览器打开 → 上传视频/字幕到“收件箱” → 手机端列表实时出现并可导入 → 关闭开关立即停止服务并失效 token。
- **实现方案**: ArkTS + `@ohos.net.socket` TCP 服务（不引入 native HTTP 服务器，降低构建/许可证复杂度）：
  - 启动时用 `@ohos.net.connection` 获取当前 Wi-Fi/Ethernet 的**具体 LAN IP**（`getDefaultNet` + `getConnectionProperties(netHandle)` @since 8，需 `GET_NETWORK_INFO`；校验 `bearerTypes` 含 `WIFI`/`ETHERNET`、不含 `CELLULAR`），绑定该 IP + 随机端口（49152–65535）；**禁止 `0.0.0.0`/`::`**。若无法取得具体 LAN IP → 显示“请连接 Wi-Fi”并禁用服务，不退回 any。仍对每个请求做私网来源校验作为第二道闸门（10/8、172.16/12、192.168/16、fe80::/10），但不能替代绑定。
  - 极简 HTTP/1.1：GET `/` 返回内嵌 HTML（无 JS 框架、无 CDN）；POST `/upload?token=` 流式写入 `filesDir/inbox/<uuid>.part`，校验 `Content-Length` ≤4GB、文件名白名单后缀、路径 basename；完成后 rename 并写 `inbox` 表。
  - 安全：token 128-bit 随机、URL 一次性（关闭即失效）、TTL 30 分钟、限速 1 并发上传、每 IP 10 次/分钟、拒绝 `Range`/`Expect: 100-continue` 以外的复杂请求、不提供目录列表、不提供下载（M2 只上传）。
  - 二维码：ArkUI `QRCode(value)` 组件（@since 7），内容为完整 URL。
- **HarmonyOS API**:
  - `@ohos.net.socket.d.ts`：`constructTCPSocketServerInstance()` @since 10、`TCPSocketServer.listen(address: NetAddress)`、`on('connect')`、`close()`；`TLSSocketServer` @since 10（自签证书，M2 不启用）。
  - `@ohos.net.connection.d.ts`：`getDefaultNet` @since 8、`getConnectionProperties(netHandle)` @since 8（需 `ohos.permission.GET_NETWORK_INFO`，system_grant/normal/since 8）。
  - `QRCode` 组件：`ets/component/qrcode.d.ts` @since 7，`color`/`backgroundColor`。
  - `@ohos.file.fs`、`@ohos.util`（UUID/字符串）。
  - 权限：`ohos.permission.INTERNET`（system_grant/normal/since 9）；`GET_NETWORK_INFO`（system_grant/normal/since 8，读取网络信息）；**不申请** `GET_WIFI_INFO`（除非必须 SSID，M2 不需要）。
  - 设备：D；模拟器的 LAN IP/端口映射行为与真机不同。
- **最佳实践**: 服务只在页面可见时运行，`onPageHide`/`aboutToDisappear` 立即关闭；token 不做持久化；上传文件先 `.part`，校验 size 后 rename；文件名过滤 `/ \ : * ? " < > |` 与控制字符；拒绝绝对路径与 `..`；HTML 不使用 `eval`/内联事件；响应头 `X-Content-Type-Options: nosniff`、`Content-Security-Policy: default-src 'none'; style-src 'unsafe-inline'`；日志不打印 token/文件名（`%{private}`）。**绑定具体 LAN IP，禁止 `0.0.0.0`**；蜂窝/VPN/其他网卡不可达是必测项。
- **最新特性**: `TCPSocketServer` @since 10 覆盖 API 20；`TLSSocketServer` @since 10 可选（自签证书导入麻烦，默认关；与本节 API 表一致）；ArkUI QRCode 稳定。降级：无法获取 LAN IP → 显示“请连接 Wi-Fi”并禁用开关；端口被占 → 重试 3 次随机端口。
- **动效 / 视觉 / 触觉**: 开关 150ms；二维码出现 200ms 淡入；收到文件列表项 120ms 滑入；上传完成轻触觉（可关闭）；服务运行时有呼吸点（1.2s 循环，减少动效时静态）。
- **失败 / 降级**: Wi-Fi 断开 → 自动停止服务并提示；token 错误 → 404（不泄露存在性）；上传中断 → 删除 `.part`；磁盘满 → 507 并停止接收；超大文件 → 413；非法后缀 → 415；浏览器兼容问题 → 页面提供极简说明。
- **性能预算**: 上传吞吐（百兆 Wi-Fi）≥30MB/s（真机 D，未验收）；服务空闲 CPU ≈0；内存 ≤20MB；100 个文件列表实时刷新 ≤200ms；二维码生成 ≤50ms。
- **测试与验收**: 模拟器：开关/二维码/URL 正确/关闭失效；真机 D：电脑浏览器上传 1GB/100 个文件、断网、token 重放、路径穿越、超大文件、并发 2、iOS/Android/Windows 浏览器；**绑定为具体 Wi-Fi/Ethernet IP，蜂窝 IP、VPN、其他网卡不可达；`hidumper`/`netstat` 断言无 `0.0.0.0`/`::` 监听**。通过：无路径穿越、无未授权上传、蜂窝不可达、吞吐达标（未验收则记录）。
- **风险 / Spike**: 应用在后台时 TCP 服务是否被冻结（连续任务不适用于此，M2 只前台）；`getConnectionProperties` 返回的 LAN IPv4/IPv6 选择与多网卡场景需真机验证；**绑定具体 LAN IP 后手机热点/多网卡切换会中断服务，必须自动停服并提示，不得回落 `0.0.0.0`**；Windows 防火墙/企业 Wi-Fi 隔离导致不可达；明文 HTTP 在公共 Wi-Fi 的风险必须明示“仅可信局域网”。

### L-19 下载/离线

- **优先级 / 里程碑**: P1 · M2
- **验收等级**: D（网络/后台/断点；模拟器只验队列与状态机）
- **用户行为**: 网络视频页“下载”→ 选择清晰度（若 URL 支持）→ 加入下载队列 → 通知/应用内显示进度、暂停/继续/取消 → 完成后进入“离线”列表，断网可播；失败显示原因并重试；删除下载同时删文件。
- **实现方案**: 使用系统 `request.downloadFile`（单文件 HTTP/HTTPS）：
  - `DownloadConfig{url, header, enableMetered:false, enableRoaming:false, filePath: filesDir/offline/<id>.<ext>, background:true, title, description}`；权限 INTERNET。**filePath 用最终文件名**，断点临时文件由系统下载服务管理；不要自行加 `.part`（否则完成后的文件仍带 `.part`）。
  - `DownloadTask.on('progress')` 更新 RDB `download(id, url, file_id, state, bytes, total, etag, updated_at)`；`pause/resume/delete`。
  - 完成后 `fs.stat` 校验 size、`fs.hash(path,'sha256')` 校验（若服务端给 hash），写 `media_item`（离线副本；`source_uri` = 沙箱 URI，ADR-011），L-05 元数据。
  - **限制**：HLS/DASH 不能直接下载（m3u8 只是索引）；M2 对 HLS 只做“不支持下载”提示，不承诺合并分片；DRM 内容禁止下载；需要鉴权 header 的 URL 可传 `header`，但 token 不落库明文（Asset Store/内存）。
  - 队列：RDB 串行 2 并发；Wi-Fi-only 默认；后台下载依赖系统下载服务，应用被杀后由系统继续（`background:true` @since 9）。
- **HarmonyOS API**:
  - `@ohos.request.d.ts`：`downloadFile(context, config, callback)` @since 6；`DownloadConfig`（url/header/enableMetered/enableRoaming/description/networkType/filePath/title/background @since 9）；`DownloadTask`（`on('progress'|'complete'|'fail')`、`pause`/`resume` @since 7、`delete` @since 9）；权限 `ohos.permission.INTERNET`。
  - `request.agent`（@since 10）提供更完整队列/后台任务，但后台/不可见任务相关权限更严格（`START_INVISIBLE_TASK` 等为受限权限）→ 普通应用不用。
  - `@ohos.file.hash` `hash(path,'sha256')` @since 9；`statvfs.getFreeSize` @since 9。
  - 错误码：13400001（文件/文件系统错误）、13400002（路径不支持或无效）、13400003（任务服务错误）；HTTP 403/404/5xx 由响应状态映射。
  - 设备：D；后台下载策略随系统版本/省电模式变化。
- **最佳实践**: 下载目录固定在沙箱 `filesDir/offline`，不写用户公共目录（避免权限与隐私）；文件名用 id，不用远程文件名（防穿越）；同一 URL 只允许一个任务；进度写库节流 1s；暂停后保留 `.part`（系统任务支持断点）；删除任务先 `delete()` 再 `fs.unlink`；移动网络默认禁止，用户可单次允许；校验 `Content-Length` 与最终 size。
- **最新特性**: `background:true` @since 9；`request.agent` 新队列（API 10+，权限受限，不采用）；API 26 可能新增下载策略（待核）。降级：系统下载服务不可用 → 回退应用内 `http.request` 流式下载（前台，页面不可离开），并明确提示。
- **动效 / 视觉 / 触觉**: 进度条 100ms 平滑；完成 200ms 对勾 + 轻触觉；失败项红色 12% 背景；下载中列表项显示速度（1s 更新，避免抖动）；通知由系统样式。
- **失败 / 降级**: 断网 → 暂停并保留 `.part`，恢复后 `resume`；403/404 → 失败不重试；空间不足 → 暂停并提示；校验失败 → 删除并重试一次；HLS/DASH → 明确“暂不支持离线”；DRM → 拒绝；后台被杀 → 系统任务状态查询后恢复 UI。
- **性能预算**: 下载速度接近带宽上限（真机 D）；进度写库 ≤2ms/s；内存 ≤16MB；100 个任务队列 UI 60fps；离线列表打开 ≤300ms。
- **测试与验收**: 模拟器：队列增删/暂停/继续/取消（mock 网络）；真机 D：1GB 文件断点续传、Wi-Fi/5G 切换、锁屏后台、杀进程、磁盘满、403/404、HLS 拒绝。通过：断点续传 bytes 不回退、完成后可播、删除无残留。
- **风险 / Spike**: `request.downloadFile` 在 HarmonyOS 6.0 的后台策略（省电模式可能暂停）；`header` 中鉴权 token 的生命周期；HLS 下载需求（M3 可能需要 native 分片下载，成本高）；离线文件与媒体库的去重。

### L-20 备份/恢复

- **优先级 / 里程碑**: P1 · M2
- **验收等级**: E
- **用户行为**: 设置 → 备份与恢复 → “导出备份” → 系统保存对话框 → 生成 `.hyplayer-backup`（JSON+可选 DB）→ 提示大小/条目数；“恢复” → 选择文件 → 预览将恢复的内容（设置/播放列表/历史/收藏）→ 确认 → 合并或覆盖 → 完成后重启生效；不备份凭据/隐私条目/日志/缓存。
- **实现方案**: 
  - 导出：打包 JSON（`schemaVersion`, `appVersion`, `exportedAt`, `settings`, `playlists`, `playlist_items`, `playback_progress`, `favorites`, `collections`, `exclusion_rules`）；不包含绝对路径（用 `file_id` + basename），恢复时按 `file_id` 匹配；不含 Asset Store 凭据、网络 URL 的 header token、隐私目录条目。
  - 可选 DB 快照：`RdbStore.backup(destName)` @since 9、`restore(srcName)` @since 9；`destName` 的落盘位置/是否限沙箱以官方 RDB 文档为准（待核）。使用时先把快照复制到用户选择位置；**仅在同一 schema 版本**恢复，跨版本走 JSON 迁移。
  - 导入：`DocumentViewPicker` 选文件 → `fs.readText`/流式 → JSON 校验 → 预览 → 事务合并（默认“合并”，同 id 保留最新 updated_at；提供“覆盖”）。
  - 迁移：`schemaVersion` 1→2→...，每步纯函数；未知高版本拒绝并提示升级应用。
- **HarmonyOS API**:
  - `@ohos.file.picker.d.ts`：`DocumentSaveOptions{newFileNames, fileSuffixChoices}` @since 10；`save()` @since 9；`DocumentViewPicker.select` @since 9。
  - `@ohos.file.fs.d.ts`：`readText`/`write`/`copyFile`/`stat`。
  - `@ohos.data.relationalStore.d.ts`：`RdbStore.backup(destName)`/`restore(srcName)` @since 9；事务。
  - `@ohos.application.BackupExtensionAbility`（系统备份框架，可选 M3）：类与 `onBackup`/`onRestore` @since 10。个人使用不启用系统云备份。
  - 错误码：fs 13900002/13900012/13900025/13900042；RDB 14800011（损坏）/14800014/14800015；JSON 校验失败为应用自定义错误。
  - 权限：无（用户选择文件）；不申请 `BACKUP`（system_basic）。
- **最佳实践**: 导出文件用 UTF-8、无 BOM、字段稳定排序（便于 diff）；大小上限 50MB（JSON）；1 万条历史约 2–5MB；导出前过 L-14；恢复前强制备份当前库（自动生成 `pre-restore` 快照）；恢复过程显示进度，失败整体回滚（事务或临时库+切换）；不恢复 `file_id` 对应的沙箱路径（路径可能变），用 basename+size+hash 重新匹配，匹配不到标记“缺失”。
- **最新特性**: RDB backup/restore @since 9 覆盖 API 20；API 23+ 的 `LiteResultSet` 不影响；系统 BackupExtension 可作为 M3 的“整机迁移”补充，但个人使用不承诺。降级：RDB backup 失败 → 仅 JSON；JSON 过大 → 分片（M3）。
- **动效 / 视觉 / 触觉**: 导出/恢复进度 200ms 平滑；完成 200ms 对勾 + 轻触觉；恢复确认对话框 150ms；错误 banner 120ms。
- **失败 / 降级**: JSON 损坏 → 拒绝并提示行号；版本过高 → 拒绝；空间不足 → 中止；恢复中断 → 回滚到快照；重复条目 → 按 updated_at 合并；凭据字段 → 忽略并计数；隐私条目 → 不导入。
- **性能预算**: 1 万条导出 ≤1s、文件 ≤10MB；恢复 ≤3s；内存 ≤32MB；UI 不阻塞（TaskPool）。
- **测试与验收**: 模拟器：空库/1 万条；导出→清库→恢复；合并/覆盖；版本 1→2 迁移；损坏 JSON；高版本；含凭据/隐私样本（验证被剔除）；中断恢复。通过：条目数/顺序/进度一致、无凭据泄漏、失败可回滚。
- **风险 / Spike**: `RdbStore.backup` 的目标目录限制（是否只能沙箱）；跨设备恢复的 `file_id` 匹配率；JSON 中长标题/emoji 编码；系统备份框架的隐私合规（M3 再评估）。

### L-21 Trakt 同步

- **优先级 / 里程碑**: P2 · M3
- **验收等级**: C（第三方服务/账号/OAuth；不承诺可用性）
- **用户行为**: 设置 → “Trakt 同步”（默认关闭）→ 授权（设备码或浏览器）→ 选择“同步观看进度/评分/收藏” → 手动同步或播放完成自动 scrobble；可随时断开并清除 token；未授权时功能完全隐藏。
- **实现方案**: OAuth 2.0 Device Code（Trakt 支持）/或授权码 + 系统浏览器；token/refresh token 存 Asset Store（X-05）；`@ohos.net.http` 调用 `/sync/history`、`/sync/collection`、`/scrobble/start|pause|stop`；请求串行 1/s；失败静默重试 3 次（指数退避），不阻塞播放；匹配用 TMDB/IMDb id（来自 L-17）或 title+year；本地 `trakt_map(file_id, trakt_id, last_synced_at)`。隐私：只在用户开启后发送标题/进度；日志 `%{private}`；断开时删除 token 与映射。
- **HarmonyOS API**: `@ohos.net.http`（INTERNET）；`@ohos.security.asset`（Asset Store Kit，存 token，@since 11）；`@ohos.app.ability.common` 打开浏览器（`startAbility` with `ohos.want.action.viewData`）；无系统 Trakt API。
  - 权限：INTERNET；不申请账号/联系人权限。设备：C。
- **最佳实践**: 默认关闭、显式同意；token 不写 preferences/日志；scrobble 节流（start 一次、pause 最多 1/min、stop 一次）；离线队列最多 100 条，超过丢弃最旧；不做后台定时同步（M3 仅前台手动/播放事件）；遵守 Trakt 速率限制与署名；提供“导出同步日志”（脱敏）。
- **最新特性**: 无；依赖第三方 API 版本（Trakt API v2）。降级：服务不可达 → 本地队列；token 失效 → 提示重新授权；用户拒绝 → 关闭并清除。
- **动效 / 视觉 / 触觉**: 设置项开关 150ms；授权二维码/码 200ms 淡入；同步状态点（灰/绿/红）；无触觉（避免后台打扰）。
- **失败 / 降级**: 401 → 刷新 token，失败则断开；429 → 退避 60s；网络错误 → 队列；匹配失败 → 跳过并计数；用户播放本地无 TMDB id 的文件 → 不 scrobble；隐私模式 → 完全禁用。
- **性能预算**: 单次 scrobble ≤500ms（网络正常）；内存 ≤8MB；不影响播放/滚动；同步队列 ≤100 条。
- **测试与验收**: 模拟器：授权流程 mock、token 存取、队列重试、断开清理；真机/真实账号 D（可选）：scrobble 准确率、重复提交、离线恢复。通过：无 token 泄漏、播放不受阻、可完全关闭。
- **风险 / Spike**: Trakt 服务条款/隐私（个人使用也需用户同意）；OAuth 回调在 HarmonyOS 的深链配置（10 文档 G-27）；第三方 API 变更；M3 不承诺 SLA。

---

## 1. 权限与合规矩阵（本域）

| 权限 | 用途 | grantMode / level | since | 是否申请 | 备注 |
|---|---|---|---|---|---|
| `ohos.permission.FILE_ACCESS_PERSIST` | Document URI/目录持久授权 | system_grant / normal | 11 | **是**（仅引用模式） | 声明即授予；不是 user_grant |
| `ohos.permission.INTERNET` | TMDB/Trakt/下载/Wi-Fi 服务 | system_grant / normal | 9 | 是（按功能） | 网络域共用 |
| `ohos.permission.GET_NETWORK_INFO` | 获取 LAN IP/网络类型 | system_grant / normal | 8 | 条件申请 | Wi-Fi 传输需要 |
| `ohos.permission.READ_IMAGEVIDEO` | 读相册 | user_grant / **system_basic** | 9 | **否** | 普通应用不可得；README 禁止 |
| `ohos.permission.WRITE_IMAGEVIDEO` | 写相册 | user_grant / system_basic | 9 | **否** | 不需要 |
| `ohos.permission.READ_AUDIO` | 读音频媒体库 | user_grant / system_basic | 9 | **否** | README 禁止 |
| `ohos.permission.READ_DOCUMENT` | 读文档 | user_grant / system_basic | 9 | **否** | 用 Picker 代替 |
| `ohos.permission.BACKUP` | 系统备份 | system_grant / system_basic | 9 | **否** | 用用户导出代替 |
| `ohos.permission.FILE_ACCESS_MANAGER` | 文件管理 | system_grant / system_basic | 9 | **否** | 系统应用 |

合规要点：
- Picker/PhotoPickerComponent 的“系统代授权”不等于应用获得媒体库读权限；不得在隐私政策/文案中写“读取您的相册”。
- 备份不含凭据；Asset Store 的 token 不出现在导出文件。
- 所有日志中的路径、标题、token 用 `%{private}`（X-06）。
- 第三方 TMDB/Trakt 需要署名与隐私说明；个人使用也不例外。

## 2. 错误码与统一映射（本域）

| 来源 | 错误码 | 含义 | 应用映射/动作 |
|---|---|---|---|
| fs | 13900002 | 不存在 | 缺失/重新定位 |
| fs | 13900012 | 权限拒绝 | 无权限/回退 Picker |
| fs | 13900018 | 不是目录 | 重新选择根 |
| fs | 13900022 | fd 过多 | 释放 fd、重试一次 |
| fs | 13900025 | 空间不足 | 停止导入/清理提示 |
| fs | 13900041 | 配额超限 | 清理/降低分辨率 |
| fs | 13900042 | 未知 | 诊断上报（脱敏） |
| fileshare | 201/801/13900001/13900042 | 权限/能力/操作/未知 | 关闭引用模式/重新授权 |
| fileshare Policy | 1/2/3/4 | 禁止持久化/模式/路径/未持久 | 提示并退回复制模式 |
| AVMetadataExtractor | 5400101/5400102/5400104/5400106/5400108/5411012 | 内存/不允许/超时/格式/参数/明文 | 降级“未知元数据”/重试 |
| AVImageGenerator | 5400102/5400106 | 不允许/格式 | 占位图/不重试 |
| photoAccessHelper | 401/13900042/23800151 | 参数/未知/场景 | 提示/回退 Document |
| picker | 401/13900001/13900012/13900020/13900042 | 参数/操作/权限/无效/未知 | 统一“取消/无权限/失败” |

> picker/fileshare 的部分错误码来自官方文档而非 d.ts（d.ts 未逐方法声明），已在对应条目标注“待核”。

## 3. 性能预算汇总（本域）

| 指标 | 目标 | 验收等级 | 测量方法 |
|---|---|---|---|
| 媒体库冷启动首屏 | ≤1.5s | D | hiTrace + 视频/计时 |
| 1 万条搜索 p95 | ≤250ms | D（模拟器仅逻辑） | 埋点 100 次 |
| 1 万条扫描 | ≤90s | D | 计时/文件计数 |
| 缩略图首屏 20 张 | ≤500ms | D | 埋点 |
| 缩略图单张 1080p | ≤120ms | D | 埋点 |
| 列表滚动 | 60fps，掉帧 <1% | D | Profiler/帧统计 |
| 导入 1000 条后台任务 | CPU ≤30%，UI 不卡 | D | Profiler |
| 内存（含缩略图） | ≤180MB | D | Profiler/内存快照 |
| RDB 写历史 | ≤2ms/次 | E/D | 埋点 |
| M3U 1 万条解析 | ≤300ms | E | 埋点 |
| 备份 1 万条 | ≤1s | E | 埋点 |

无真机：以上 D 项全部“未验收”，不得用模拟器结果替代；模拟器只验功能、状态机、分页正确性。

## 4. 测试矩阵（本域抽样）

| 类别 | 用例 | 预期 |
|---|---|---|
| Picker | 多选 0/1/500/1000；取消；重复；中文名 | 终态正确、无重复、无残留 |
| 授权 | 导入→杀进程→重启→播放；撤销目录授权 | 沙箱可播；引用模式提示重授权 |
| 复制 | 杀进程中断；空间不足；配额 | 清理 `.part`、无半条记录 |
| 元数据 | MP4/MKV/TS/MP3/FLAC/损坏/DRM/旋转 | 95% 正确；失败不阻塞 |
| 缩略图 | 快速滚动 1000 项；黑场；4K；缓存删除 | 无 OOM、失败占位、命中率 ≥95% |
| 扫描 | 100/1000/10000；增删改；断点；符号链接 | 幂等、增量正确、断点续扫 |
| 历史 | 10s/50%/95%/结束；杀进程；时间修改 | 续播误差 ≤2s；完成判定正确 |
| 搜索 | 中英混合/emoji/注入/6 条件 | 结果正确、无注入。真机搜索 p95 按 `PB-LIB-02` 判定。[92 §3.3](92-performance.md#33-全场景预算总表目标--护栏--失败) |
| 播放列表 | 0/1/1000/10000；拖拽；重复；播放中编辑 | 顺序正确、无重复、播放不中断 |
| M3U/PLS | UTF-8/GBK/BOM/穿越/1 万条 | 解析正确、危险路径拒绝 |
| 隐私 | 目录/通配符/类型；六出口；日志 grep | 全部过滤、无泄漏 |
| 海报墙 | 断点/横竖屏/缺封面/1 万条 | 列数正确、无错位 |
| 备份 | 导出→清库→恢复；损坏/高版本/凭据 | 一致、回滚、无凭据 |
| 下载/传输 | 断点/断网/大文件/穿越/token 重放 | 状态正确、安全拒绝 |

## 5. 风险与未解决项

### 5.1 P0 风险

1. **R-07-01 媒体库 URI 可读性**：`PhotoViewPicker`/`AudioViewPicker` 返回 URI 在无 `READ_IMAGEVIDEO`/`READ_AUDIO` 时能否 `fs.open`，d.ts 注释与官方指南存在冲突。影响 L-02 全链路。必须 30 分钟 Spike；失败则入口降级为 DocumentViewPicker。
2. **R-07-02 目录授权覆盖范围**：`FILE_ACCESS_PERSIST` 对目录 URI 是否覆盖子文件、`listFile` 是否支持 Document URI 未在 d.ts 明确。影响 L-07。Spike + 回退“每次会话重新选目录”。
3. **R-07-03 无真机**：L-15/L-16/L-17/L-18/L-19 的 D 项无法验收；不得宣称性能/吞吐/后台达标。
4. **R-07-04 1 万条性能**：模拟器数据可验逻辑，但滚动/解码/内存不具代表性；低端机降档策略需真机校准。

### 5.2 P1/P2 风险

- `AVMetadataExtractor.duration` 单位未在 d.ts 注明（官方文档称 ms）——3 样本核对。
- API 20 与 API 21/23/26 的 Picker/缩略图字段差异需双分支；静态 import 高版本 API 会在 API 20 设备失败（README 口径：运行时门控）。
- AVPlayer playlist @since 26，M1 不能依赖；若 API 26 真机验证良好，可作为 M2 优化。
- 系统下载服务的后台策略（省电模式）不可控。
- TMDB/Trakt 第三方条款、可达性、key 管理。
- 备份 JSON 的跨版本迁移与 `file_id` 匹配率。
- 隐私排除的 URI 规范化（docs/media/沙箱三种 scheme）。

### 5.3 未解决项（需在实现前关闭）

1. L-02 的 `fs.open(photoUri/audioUri)` Spike（P0）。
2. L-07 的 Document 目录 `listFile`/授权覆盖 Spike（P0）。
3. `duration` 单位与 `videoOrientation` 符号核对。
4. API 20 设备上 PhotoPickerComponent 的可用性/相册数据。
5. `FILE_ACCESS_PERSIST` 的根数量上限与 `deactivatePermission` 语义。
6. 模拟器 Picker（Document/Photo/Audio）的行为差异。
7. Wi-Fi 传输在真机的 LAN IP 获取、端口可达性与后台冻结行为（模拟器不可代表）。
8. `RdbStore.backup` 的目标目录限制。
9. 1 万条 2-gram 索引的实际体积/写入放大。
10. 低端设备分级阈值（需真机数据）。

## 6. 评审记录

### 6.1 自检（2026-11-09，首版）

| 检查 | 方法 | 结果 |
|---|---|---|
| ID 覆盖 | 对照 `00-feature-inventory.md` L-01..L-21 | 21/21 有条目 |
| 模板字段 | 逐条检查 11 个固定字段 | 21/21 全部包含 |
| API @since | 逐条 grep 本机 SDK 26 d.ts | 关键 API 均标注 @since；官方文档待核处已标注 |
| 权限 | `PermissionDefinitions.json` 核对 | READ_IMAGEVIDEO/READ_AUDIO 为 system_basic；FILE_ACCESS_PERSIST 为 normal/system_grant |
| 设备限制 | d.ts 注释 | @stagemodelonly/2in1/phone 限制已写；未知标“待验证” |
| 错误码 | d.ts @throws + 已知官方码 | 已列；picker 部分标“待核” |
| 性能 | 预算表 | D 项全部标“未验收” |
| 安全 | 路径穿越/token/日志/备份 | 已在 L-13/L-14/L-18/L-20/L-21 写明 |
| 无实现代码 | 全文检查 | 仅 API 名与流程，无 TS/C++ 实现 |

### 6.2 待独立 Review 的重点（README 第 5 节）

1. 技术准确性：L-01/L-02/L-04/L-07 的 Picker/URI/授权 API，逐条对照 SDK 26 与官方 Picker/媒体库文档。
2. 完备性：L-01..L-21 是否漏项（特别是 L-12 与 G-16/P-06 的边界、L-17 与 N 域）。
3. 动效/视觉：L-06/L-16/L-18 的动效规格是否符合 90 文档 token。
4. 安全/合规：L-13 路径穿越、L-14 六出口、L-18 token/HTTP、L-20 凭据、L-21 OAuth。
5. 产品：与 OPlayer/MX/VLC/nPlayer/Infuse/Kodi 对照，是否遗漏“最近添加/批量重命名”等；**独立文件夹视图/目录树已明确为 OUT-09（不承诺）**，L-07 只做扫描导入、L-09 只做文件夹筛选；若产品改判，需新增 ID 并单独立项。
6. 红队：随机抽 L-02/L-04/L-07/L-15/L-18，要求给出 API、错误码、验收方法；无法回答即打回。

### 6.3 下一步

- 先做 L-02/L-07 两个 P0 Spike（各 30 分钟），结果回填本文档 0.1/5.3。
- Spike 通过后，冻结 L-01/L-04 的导入管线接口，进入 01/08/10 文档的交叉评审。
- 模拟器可用性确认后，补 L-15 的模拟器基线数据（仅功能，不作为性能证据）。
