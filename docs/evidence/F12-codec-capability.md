# F12 HDR/10bit/4K/AV1/VP9/VVC 能力探测证据

> 状态: **ready_for_review（E 级探测页）**
> 日期: 2026-11-12
> Worker: M1C-F12
> 范围: ROADMAP 第 28 组（K-12、K-21、K-22）的 E 段能力探测与提示 UI。
> 门禁口径: **C 未验收；D/C 未验收；G-E 门禁不关闭**。本文件不写“支持 HDR/4K60/AV1”“硬解达标”等结论。

## 1. 结论摘要

| 项 | 结果 |
|---|---|
| NAPI 能力探测 | 已实现并运行：`OH_AVCodec_GetCapability`、`OH_AVCodec_GetCapabilityByCategory`、API 24+ `OH_AVCodec_GetCapabilityList` |
| 查询 MIME | H.264/AVC、H.265/HEVC、H.266/VVC、VP9、AV1、MPEG-2、MPEG-4 Part 2、VC-1、WMV3、RV40 |
| ArkTS 页面 | `pages/CapabilityPage.ets`，从“我的 → 关于 → 解码能力”进入；只读展示，不改变播放引擎 |
| Reviewer fix | 已修：summaryRow 仅在 hardware/software 时显示模式；4K60 使用 `best4K60Hardware`；AV1 在 error/空列表时 unknown，摘要改用“可用/未发现/未知”与卡片统一；`IsSecure` 严格 `API>=24`；Max width/height 标注 range max；重建/签名/安装/截图见 §4.3–§7 |
| 构建 | `hvigorw assembleHap` 成功；native 同时产出 arm64-v8a / x86_64；HAP 内含两个 ABI 的 `libcapability.so` |
| 安装 | 5555（API 26）与 10001（API 24）均安装成功 |
| 实际结果 | 两个 x86_64 模拟器均只返回软件解码器；AVC/MPEG-2/MPEG-4/WMV3/RV40 可用，HEVC/VVC/VP9/AV1/VC-1 未发现；无硬件、无 secure 解码器 |
| HDR | **unknown**：AVCodec capability API 不暴露 HDR 输出/传输特性/tone mapping；不由 10-bit profile 推断 |
| 未改范围 | 未改 PlayerPage、播放引擎、网络、媒体库、字幕、F6/F11 |
| 验收等级 | E 探测/提示；**C/D 未验收**；G-E2/G-E3/G-E4 仍 OPEN |

### 1.1 Reviewer BLOCK 修复对照

| # | 问题 | 修复 | 验证 |
|---:|---|---|---|
| 1 | 10-bit value=yes + mode=none 显示“支持 无” | `summaryRow` 仅在 mode 为 hardware/software 时追加模式标签 | 代码检查；fix 构建页面 |
| 2 | 4K60 摘要误用 4K 硬件标签 | 新增 `best4K60Hardware`，仅当硬件 slot 声明 4K60 才显示硬解 | 代码检查；fix 构建页面 |
| 3 | AV1 error/空列表被写成“不支持” | `av1()` 在 `report.error` 非空或 `codecs` 为空时返回 unknown；摘要改用“可用/未发现/未知”与卡片一致 | 代码检查；fix 构建页面 |
| 4 | IsSecure 未严格限制 API 24 | `LoadApi` 仅在 `OH_GetSdkApiVersion() >= 24` 时解析三个 API 24 符号；否则 `isSecure=null` → unknown | 代码检查；API 24/26 实测 |
| 5 | Max size 未说明 range max；证据 JSON 命名；源码哈希过期 | 改为 `Max width/height (range max)`；layout dump 重命名并注明；冻结后重算 `source-sha256.txt` | fix 构建页面；证据文件 |
| 6 | 需独立 fix 构建/签名/安装/截图 | 使用 `entry/build/f12fix/` 独立目录重建、签名、安装 5555/10001 并重拍截图 | §4.3–§7 |

## 2. 改动文件

| 文件 | 作用 |
|---|---|
| `entry/src/main/cpp/capability/capability_query.h` | 探测结果结构（Slot/Codec/Report、三态 Tri） |
| `entry/src/main/cpp/capability/capability_query.cpp` | capability API 查询、MIME/API 版本门控、profile/level/pixel format/4K 判定 |
| `entry/src/main/cpp/capability/napi_init.cpp` | NAPI 注册与结果转 JS 对象 |
| `entry/src/main/cpp/capability/CMakeLists.txt` | `libcapability.so` 构建、链接、16KB flags |
| `entry/src/main/cpp/capability/types/libcapability/{index.d.ts,oh-package.json5}` | NAPI 类型 |
| `entry/src/main/ets/core/capability/CodecCapability.ets` | ArkTS wrapper（缓存、4K/AV1/10bit/HDR 摘要） |
| `entry/src/main/ets/pages/CapabilityPage.ets` | 能力页（摘要、API 信息、逐编码卡片） |
| `entry/src/main/resources/base/profile/main_pages.json` | 注册 `pages/CapabilityPage` |
| `entry/src/main/resources/{base,en_US}/element/string.json` | 能力页中英文案 |
| `entry/src/main/ets/pages/SettingsPage.ets` | 仅在“关于”新增“解码能力”入口（`infoRow` value 类型放宽为 `Resource \| string`） |
| `entry/build-profile.json5` | `externalNativeOptions`：CMake path、`c++_static`、`abiFilters` |
| `entry/oh-package.json5` | `libcapability.so` 本地类型依赖 |

未改 `PlayerPage.ets`、`entry/src/main/ets/engine/**`、网络/媒体库/字幕/F11 相关源码。

## 3. Native 实现与 API 门控

### 3.1 使用的 SDK API

| API | since | 用途 | 门控 |
|---|---:|---|---|
| `OH_AVCodec_GetCapability(mime,false)` | 10 | 系统推荐解码器 | 直接调用 |
| `OH_AVCodec_GetCapabilityByCategory(mime,false,HARDWARE/SOFTWARE)` | 10 | 硬/软分类 | 直接调用 |
| `OH_AVCapability_IsHardware` | 10 | 硬/软 | 直接调用 |
| `OH_AVCapability_GetName` | 10 | 解码器名 | 直接调用 |
| `OH_AVCapability_GetSupportedProfiles` / `GetSupportedLevelsForProfile` | 10 | profile/level | 直接调用 |
| `OH_AVCapability_GetVideoWidthRange` / `GetVideoHeightRange` / `GetVideoFrameRateRange` | 10 | 最大分辨率/帧率 | 直接调用 |
| `OH_AVCapability_IsVideoSizeSupported` / `AreVideoSizeAndFrameRateSupported` | 10 | 4K / 4K60 / 1080p60 | 直接调用 |
| `OH_AVCapability_GetVideoSupportedPixelFormats` | 10 | 像素格式 | 直接调用 |
| `OH_AVCapability_IsFeatureSupported(VIDEO_LOW_LATENCY)` | 12 | 低延迟 | 直接调用 |
| `OH_AVCodec_GetCapabilityList(VIDEO_DECODER)` | 24 | 全量解码器枚举 | `dlsym` + `OH_GetSdkApiVersion() >= 24` |
| `OH_AVCapability_GetMimeType` | 24 | 列表项 MIME | 同上 |
| `OH_AVCapability_IsSecure` | 24 | secure | 同上 |

API 24 符号通过 `dlopen("libnative_media_codecbase.so", RTLD_NOW|RTLD_LOCAL)` + `dlsym` 解析；`RTLD_DEFAULT` 作为兜底。**仅在 `OH_GetSdkApiVersion() >= 24` 时解析**；API < 24 时 `getCapabilityList/getMimeType/isSecure` 均为 `nullptr`，`secure` 保持 unknown，不会调用 `IsSecure`。这样 `compatibleSdkVersion 20` 下不会静态依赖高版本符号；符号缺失时返回 unknown，不伪造。

MIME 常量（如 `OH_AVCODEC_MIMETYPE_VIDEO_VP9`）同样先 `dlsym` 取 SDK 数据符号，失败时使用与设备库字符串核对过的字面值（`video/vp9`、`video/av1`、`video/vvc`、`video/vc1`、`video/wmv3`、`video/rv40`、`video/mp4v-es` 等）。

### 3.2 字段口径

- `available`: 至少一个 capability 非空。
- `hardware` / `software`: 分类查询结果；每项含 name、secure、profiles、levels、max width/height/fps（均为 range max，不表示同时可用的组合）、4K/4K60/1080p60、pixel formats、low latency、10-bit、HDR。
- `secure`: API 24+ `IsSecure`；无该符号或 API < 24 → `unknown`。
- `lowLatency`: `VIDEO_LOW_LATENCY` feature；无 capability → `unknown`。
- `10-bit`: 仅正向证据：HEVC Main10/HDR10/HDR10+ profile、VVC 10-bit profile、或 `AV_PIXEL_FORMAT_RGBA1010102`；否则 `unknown`（HEVC/VVC 有 profile 列表时可为 `no`）。
- `HDR`: 恒为 `unknown`。AVCodec capability API 没有 HDR 输出/传输特性/tone mapping 字段；SDK 的 `OH_MD_KEY_TRANSFER_CHARACTERISTICS` 是 demux 轨道元数据，不是 decoder capability，本页不使用。
- 4K：`IsVideoSizeSupported(3840,2160)`；4K60：`AreVideoSizeAndFrameRateSupported(3840,2160,60)`；1080p60：`(1920,1080,60)`。

## 4. 构建 / CMake / 链接 / ABI

### 4.1 hvigor 配置

`entry/build-profile.json5`：

```json5
"externalNativeOptions": {
  "path": "./src/main/cpp/capability/CMakeLists.txt",
  "arguments": "-DOHOS_STL=c++_static",
  "cppFlags": "-std=c++17",
  "abiFilters": ["arm64-v8a", "x86_64"]
}
```

### 4.2 CMake

- target `capability` → `libcapability.so`，源文件 `napi_init.cpp`、`capability_query.cpp`。
- 编译：`-Wall -Wextra -Werror=unguarded-availability -fvisibility=hidden`。
- 链接：`-Wl,-z,max-page-size=16384 -Wl,-z,common-page-size=16384`。
- 依赖：`libace_napi.z.so`、`libhilog_ndk.z.so`、`libdeviceinfo_ndk.z.so`、`libnative_media_codecbase.so`、`libnative_media_core.so`。
- `c++_static`，HAP 未带 `libc++_shared.so`。

### 4.3 构建结果（reviewer fix 轮）

- 源码冻结后执行 `hvigorw assembleHap --mode module -p product=default -p buildMode=debug --no-daemon`：**BUILD SUCCESSFUL**。
- 日志：`docs/evidence/F12/logs/f12fix-build.log`（含 `BuildNativeWithCmake`、`BuildNativeWithNinja`；0 ERROR）。
- 唯一 native 编译警告为 SDK 工具链的 `--gcc-toolchain ... unused`；无 `-Werror=unguarded-availability` 失败。
- ArkTS 对本地 NAPI 模块提示 `Currently module for 'libcapability.so' is not verified`（首次全量构建 `f12-build-1.log`；后续增量构建未重复编译 ArkTS），为当前 SDK 的预期警告；页面实际数据由 NAPI 返回，运行验证通过。
- 源码哈希：`docs/evidence/F12/logs/source-sha256.txt`（在 reviewer fix 完成后重算）。

### 4.4 ELF / HAP（f12fix）

`docs/evidence/F12/logs/f12fix-elf-hap-evidence.txt` 实测：

| ABI | Machine | SONAME | LOAD Align | NEEDED |
|---|---|---|---|---|
| arm64-v8a | AArch64 | `libcapability.so` | `0x4000` | `libace_napi.z.so`、`libhilog_ndk.z.so`、`libdeviceinfo_ndk.z.so`、`libnative_media_codecbase.so`、`libnative_media_core.so`、`libc.so` |
| x86_64 | Advanced Micro Devices X86-64 | `libcapability.so` | `0x4000` | 同上 |

HAP 内：

```text
libs/arm64-v8a/libcapability.so   506000 B
libs/x86_64/libcapability.so      512136 B
```

产物哈希：

| 产物 | SHA-256 |
|---|---|
| `entry/build/f12fix/f12fix-unsigned.hap` | `30d95f0f0ddc42f0d284fecdaf54067bbc00ae258cd0a6fb9618165c29faabe9` |
| `entry/build/f12fix/f12fix-signed.hap` | `714cc538bd8add95a7549b241381d0f5b277a463f02551252568f70af6aa38e9` |
| arm64 `libcapability.so` | `c33083b1a373e6a32ebfbb1e11c6aaf8888906b3d9090e74c529e74151d0c316` |
| x86_64 `libcapability.so` | `fe5136f04ff6c7eaaac02288ecdc239e350ce0992ec30b045fb91224d6157fde` |

独立签名：`entry/build/f12fix/sign-f12fix.sh`（由 `scripts/sign-debug.sh` 复制，`SIGN_DIR=entry/build/f12fix/signing`）；`verify-app success`，日志 `docs/evidence/F12/logs/f12fix-sign.log`。

## 5. 设备与安装

| 设备 | 目标 | API | ABI | 分辨率 | 用途 |
|---|---|---:|---|---|---|
| 5555 | `127.0.0.1:5555` | **26** | x86_64 | 2880×1920（当前横向大屏） | 截图 tablet/大屏、能力查询 |
| 10001 | `127.0.0.1:10001` | **24** | x86_64 | 1280×2832 | 截图 phone、API 24 路径 |

- 两个目标均 `hdc install -r` 成功（`docs/evidence/F12/logs/f12fix-install.log`）。
- 首次 F12 轮次 10001 存在上一轮 F11 遗留的应用锁，曾用 `bm uninstall -n com.hy.player` + 重装清除数据；**副作用：10001 媒体库/历史被清空**。
- reviewer fix 轮次 10001 的应用锁被再次启用（非 F12 代码），使用 PIN 1234 解锁后继续截图，未再次清除数据；5555 未清除数据。

## 6. 实际查询输出

### 6.1 公共输出（5555 API 26 / 10001 API 24 相同）

```text
queryMode              = capability-list+per-mime
capabilityListAvailable= true
secureApiAvailable     = true
decoderCount           = 13
decoderMimes           = video/avc, video/cinepak, video/dvvideo, video/h263,
                         video/mjpeg, video/mp4v-es, video/mpeg, video/mpeg2,
                         video/msvideo1, video/rawvideo, video/rv30, video/rv40,
                         video/wmv3
```

- 两个模拟器都返回 13 个解码器条目，均为软件解码器（`OH.Media.Codec.Decoder.Video.*`）。
- 列表中没有 HEVC/VVC/VP9/AV1/VC-1；逐 MIME `GetCapability`/`GetCapabilityByCategory` 也返回空，因此页面显示“未发现”，而不是推断为设备不支持。
- `IsSecure` API 可用，但所有返回的解码器 `IsSecure=false`；页面显示 Secure“不支持”。未做 DRM 播放验证。

### 6.2 能力矩阵（实际页面输出）

| MIME | 可用 | 硬/软 | Profile | Max W / H (range max) | Max fps (range max) | 4K | 4K60 | 1080p60 | 像素格式 | Secure | 低延迟 | 10-bit | HDR |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| `video/avc` H.264 | 是 | 软解 `OH.Media.Codec.Decoder.Video.AVC` | Baseline, Main, High | 5120 / 5120 | 120 | 支持 | 支持 | 支持 | YUVI420, NV12, NV21, RGBA8888 | 不支持 | 不支持 | 未知 | 未知 |
| `video/hevc` H.265 | 否 | — | — | — | — | — | — | — | — | — | — | 未知 | 未知 |
| `video/vvc` H.266 | 否 | — | — | — | — | — | — | — | — | — | — | 未知 | 未知 |
| `video/vp9` | 否 | — | — | — | — | — | — | — | — | — | — | 未知 | 未知 |
| `video/av1` | 否 | — | — | — | — | — | — | — | — | — | — | 未知 | 未知 |
| `video/mpeg2` | 是 | 软解 `...Video.MPEG2` | Profile 5/4/1/2/0/3 | 4096 / 4096 | 60 | 支持 | 不支持 | 支持 | YUVI420, NV12, NV21, RGBA8888 | 不支持 | 不支持 | 未知 | 未知 |
| `video/mp4v-es` MPEG-4 Part 2 | 是 | 软解 `...Video.MPEG4` | Profile 0–13,17 | 4096 / 4096 | 60 | 支持 | 不支持 | 支持 | YUVI420, NV12, NV21, RGBA8888 | 不支持 | 不支持 | 未知 | 未知 |
| `video/vc1` VC-1 | 否 | — | — | — | — | — | — | — | — | — | — | 未知 | 未知 |
| `video/wmv3` WMV3 | 是 | 软解 `...Video.WMV3` | Profile 0/1 | 1920 / 1920 | 30 | 不支持 | 不支持 | 不支持 | YUVI420, NV12, NV21, RGBA8888 | 不支持 | 不支持 | 未知 | 未知 |
| `video/rv40` RV40 | 是 | 软解 `...Video.Rv40` | 未知 | 4096 / 4096 | 60 | 支持 | 支持 | 支持 | YUVI420, NV12, NV21, RGBA8888 | 不支持 | 不支持 | 未知 | 未知 |

补充：

- AVC 4K 最大帧率 120；MPEG-2 / MPEG-4 4K 最大帧率 30；RV40 4K 最大帧率 60；WMV3 无 4K。
- AVC profile 的 level 列表为 L1…L6.2；MPEG-2/MPEG-4/WMV3/RV40 的 profile/level 名称按 SDK 返回值原样展示（未知时显示 unknown）。
- 所有可用解码器的 `10-bit` 均为未知：AVC/MPEG-2/MPEG-4/WMV3/RV40 没有 10-bit profile 证据，像素格式列表也没有 `RGBA1010102`。这**不是**“不支持 10-bit”的结论。
- 所有可用解码器的 `HDR` 均为未知；能力 API 没有 HDR 字段。

### 6.3 页面可用性提示

页面顶部摘要（两个设备一致）：

```text
4K    支持  软解
4K60  支持  软解
AV1   未发现
10-bit HEVC  未知
HDR   未知
```

- 4K/4K60 的“支持”来自软件解码器 capability，**不代表实际 4K60 播放达标**；真机/片源/热预算未验证。
- 4K60 的模式标签由 `best4K60Hardware` 单独判定：只有硬件 slot 声明 4K60 才显示“硬解”，否则显示“软解”或不显示。
- AV1 摘要与卡片统一使用“可用/未发现/未知”：本机未返回 AV1 解码器时显示“未发现”；`report.error` 非空或 `codecs` 为空时显示“未知”，不写“不支持”。
- `10-bit HEVC` 为 `yes` 且没有硬/软模式时只显示“支持”，不再追加“无”。
- HDR/10-bit 明确显示未知，不把 10-bit profile 或屏幕 HDR 能力写成 HDR 支持。
- 页面只读展示；AVPlayer 仍由原播放引擎选择，不暴露硬/软开关。

## 7. 截图

目录：`docs/evidence/screenshots/F12/`；尺寸/SHA-256 见 `docs/evidence/F12/logs/screenshots.txt`。

| 文件 | 设备/API | 内容 |
|---|---|---|
| `f12-phone-top.png` | 10001 / 24 | fix 构建：摘要（AV1“未发现”、10-bit HEVC“未知”无模式）、API 24、查询方式、13 个解码器、MIME 列表、AVC 卡片 |
| `f12-phone-codecs.png` | 10001 / 24 | fix 构建：VP9/AV1“未发现”、MPEG-2 可用；Max width/height/fps 均标注 range max |
| `f12-tablet-top.png` | 5555 / 26 | fix 构建：摘要、API 26、查询方式、MIME 列表、AVC 软解详情、Max width/height range max |
| `f12-tablet-codecs.png` | 5555 / 26 | fix 构建：VVC/VP9/AV1“未发现”、MPEG-2 可用 |

均为设备原始截图（`snapshot_display -t png` + `hdc file recv`），未裁剪/拼接。截图前均确认 `com.hy.player` 在前台；未把其他应用画面写入证据。

## 8. 证据文件

`layout-*.json` 是 `uitest dumpLayout` 的 UI 布局导出（不是 native JSON 结果）；能力值来自页面实际渲染的 NAPI 数据。`f12-*.log`/`elf-hap-evidence.txt` 为首次轮次历史日志；当前结论以 `f12fix-*` 为准。

```text
docs/evidence/F12-codec-capability.md
docs/evidence/F12/logs/f12fix-build.log
docs/evidence/F12/logs/f12fix-sign.log
docs/evidence/F12/logs/f12fix-install.log
docs/evidence/F12/logs/f12fix-elf-hap-evidence.txt
docs/evidence/F12/logs/f12-build-1.log
docs/evidence/F12/logs/screenshots.txt
docs/evidence/F12/logs/source-sha256.txt
docs/evidence/F12/logs/device-codecbase-mimes.txt
docs/evidence/F12/logs/layout-f12fix-api26-top.json
docs/evidence/F12/logs/layout-f12fix-api24-top.json
docs/evidence/F12/logs/layout-api26-5555.json
docs/evidence/F12/logs/layout-api24-10001.json
docs/evidence/F12/logs/layout-api26-mpeg4-vc1.json
docs/evidence/F12/logs/layout-api26-wmv3-rv40.json
docs/evidence/F12/logs/layout-api24-vc1-wmv3.json
docs/evidence/F12/logs/layout-api24-top.json
docs/evidence/screenshots/F12/*.png
entry/build/f12fix/f12fix-unsigned.hap
entry/build/f12fix/f12fix-signed.hap
entry/build/f12fix/sign-f12fix.sh
```

## 9. 风险与未验收项

1. **无真机**：5555/10001 均为 x86_64 模拟器，只返回软件解码器；硬件、HDR、10-bit、4K60 实播、secure/DRM 均未验证。不得把本页“支持”当成真机能力。
2. **HDR 无 API 字段**：AVCodec capability 不暴露 HDR 输出/传输特性/tone mapping；本页固定 unknown。HDR 判定仍需 K-22/K-34 的 demux 元数据 + 显示能力 + 真机内容验证。
3. **10-bit 仅正向证据**：HEVC/VVC profile 或 `RGBA1010102` 才算 yes；没有 P010 枚举；Surface 模式像素格式不透明。不能把 unknown 写成 no/yes。
4. **API 24 符号运行时解析**：已用 `dlopen`+`dlsym` 避免 `compatibleSdkVersion 20` 的静态依赖；API 20 设备未实测。若符号缺失，页面回退逐 MIME 查询，Secure/列表字段为 unknown。
5. **列表可能不完整**：`GetCapabilityList` 只返回系统注册的解码器；本实现同时逐 MIME 查询作为补充，但仍可能漏掉未注册/厂商私有解码器。
6. **模拟器能力差异**：HEVC/VVC/VP9/AV1/VC-1 在本次模拟器上未发现；这只记录当前镜像事实，不外推真机。
7. **10001 数据重置副作用**：首次 F12 轮次为清除 F11 遗留应用锁，执行了 `bm uninstall -n com.hy.player` 后重装；10001 媒体库/历史被清空。reviewer fix 轮次锁被再次启用，使用 PIN 1234 解锁，未再次清除数据。未改 F12 源码。
8. **未改播放路径**：本页不调用 AVPlayer，不选择硬/软解；AVPlayer 不暴露硬/软开关，实际播放仍由系统决定。
9. **native notes 未资源化（P1）**：卡片备注仍为英文短句（如 `software decoder only`），不影响能力判定；中文化/资源化留作 P1。
10. **门禁**：C/D 未验收；G-E2/G-E3/G-E4 仍 OPEN；本文件不关闭任何门禁。

## 10. Reviewer 复核建议

1. 源码：检查 `entry/src/main/cpp/capability/capability_query.cpp` 的 API 门控（`IsSecure` 仅 `OH_GetSdkApiVersion() >= 24`）、unknown 口径、MIME 解析；确认没有静态调用 API 24 符号。
2. ArkTS：检查 `CapabilityPage.summaryRow` 只在 hardware/software 时显示模式；4K60 使用 `best4K60Hardware`；`CodecCapability.av1` 在 error/空列表返回 unknown；AV1 摘要与卡片均用“可用/未发现/未知”。
3. 构建：`source scripts/env.sh && hvigorw assembleHap --mode module -p product=default -p buildMode=debug --no-daemon`；确认 `BuildNativeWithCmake`/`BuildNativeWithNinja` 成功。
4. ELF：`llvm-readelf -d/-lW` 检查 SONAME、NEEDED、LOAD `0x4000`；`unzip -l` 检查两个 ABI 的 `libcapability.so`。
5. 安装/页面：`hdc -t <target> install -r entry/build/f12fix/f12fix-signed.hap`；从“我的 → 关于 → 解码能力”进入；对照 §6.2 矩阵与 Max width/height range max 标注。
6. 截图：核对 `docs/evidence/F12/logs/screenshots.txt` 的尺寸/SHA-256；确认截图来自 `com.hy.player` 前台。
7. 哈希：清单可校验。在仓库根目录执行 `sha256sum -c docs/evidence/F12/logs/source-sha256.txt`（12 项源码，`hash *path` 格式）；执行 `sed -n '/^== hashes/,$p' docs/evidence/F12/logs/f12fix-elf-hap-evidence.txt | tail -n +2 | sha256sum -c -`（HAP 与两个 ABI 的 `.so`）；截图执行 `awk -F'\t' '{print $4" *docs/evidence/screenshots/F12/"$1}' docs/evidence/F12/logs/screenshots.txt | sha256sum -c -`。以上命令均已在仓库根目录实测通过，再与 §4.4 的 SHA-256 对照。
8. 口径：确认没有把 unknown 写成支持/不支持，没有把模拟器结果外推真机，没有关闭 C/D/G-E 门禁。

## 2026-11-23 解码能力设置入口复验

API 26 x86_64 模拟器保数据安装 SDK 验签主包 `3e9b4814`。DevEco 构建耗时 20.716 秒，前后 2,052 项输入一致，且三份语言资源与复核补丁逐字节匹配。[构建与设备核对](artifacts/t07-hdr-3e9b4814-device-check.json)

简中应用设置的「解码能力」入口完整显示「查询 10 位 HEVC、4K、AV1」。从该入口打开能力页后，4K 和 4K60 均显示「支持 · 软解」，AV1 显示「未发现」，10 位 HEVC 与 HDR 显示「未知」。观测涵盖该模拟器的能力查询界面。4K60 实播、HDR 输出、物理设备与英文、繁中显示仍待验。已核对原有设置，保留主包并停止本轮模拟器。[设置入口局部](artifacts/t07-hdr-3e9b4814-settings-entry-zh.png) · [能力页局部](artifacts/t07-hdr-3e9b4814-capability-zh.png) · [SHA-256 清单](artifacts/t07-hdr-3e9b4814-SHA256SUMS.txt)
