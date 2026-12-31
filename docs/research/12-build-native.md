# 12 构建、Native 与打包（K-36..K-40）

> 版本: v0.3（文档级修订；条件通过（文档级），未通过真机渗透/供应链/法务）
> 更新: 2026-11-10
> 状态: Phase R 调研；本轮文档级审核已执行，P0 证据项见 `docs/REVIEWS.md`；G-E2/G-E3/G-E4/G-T2 等 OPEN，G-T3 外挂样本已关闭。详见 `docs/GATES.md`，未闭环前不进入 M2 发布
> 依据: `docs/research/README.md` v0.5、`docs/research/00-feature-inventory.md` v1.2、本机 SDK 26.0.0.105、DevEco Studio 26.0.0.865
> 范围: K-36..K-40（OHOS 工具链/CMake/Ninja、FFmpeg LGPL、libsmb2/libcurl、ABI/SONAME/rpath/16KB/懒加载、HAP/签名/CI）
> 不在本文: 引擎路由/状态机（01）、格式与编解码能力（02）、渲染同步（03）、音频（04）、字幕 Native 库（05）、网络协议行为（08）、投屏/后台（09）、权限与许可证策略正文（11）

本域的“用户”主要是构建/发布操作者与后续维护者；终端用户不可见，只有“关于/开源许可”页和安装包体积/启动时间受影响。所有条目按 README 第 4 节固定模板展开；无 UI 的动效/视觉/触觉统一写 N/A。本文严格对应 inventory 的 K-36..K-40，共 5 个功能 ID，不新增 ID；条目内的 K-36.x/K-37.x 只是实现分解，不计入功能总数。

## 0. 证据口径与结论摘要

### 0.1 本机 SDK 实测（2026-11-09）

| 项 | 实测值 | 证据 |
|---|---|---|
| DevEco Studio | 26.0.0.865（build 261.23567.138.36.2600865） | `E:/Program Files/Huawei/DevEco Studio/product-info.json` |
| SDK native | 26.0.0.105，`apiVersion: 26` | `sdk/default/openharmony/native/oh-uni-package.json` |
| 工具链文件 | `sdk/default/openharmony/native/build/cmake/ohos.toolchain.cmake` | 文件存在；`CMAKE_SYSTEM_NAME OHOS` |
| clang/LLVM | 15.0.4（`OHOS (dev) clang version 15.0.4`） | `native/llvm/bin/clang.exe --version` |
| CMake | 3.28.2（SDK 自带） | `native/build-tools/cmake/bin/cmake.exe --version` |
| Ninja | 1.13.2（SDK 自带） | `native/build-tools/cmake/bin/ninja.exe --version` |
| Node | v24.14.1（DevEco 自带） | `tools/node/node.exe --version` |
| hvigor | 6.26.9 | `tools/hvigor/bin/hvigorw.bat --version` |
| JDK | JBR 25.0.2（DevEco 自带；`minRequiredJavaVersion` 21） | `jbr/bin/java.exe -version` |
| ABI 目录 | `arm64-v8a`、`armeabi-v7a`、`x86_64`；HarmonyOS 产品只允许 arm64-v8a/x86_64 | `native/sysroot/usr/lib/{aarch64-linux-ohos,x86_64-linux-ohos}`；hvigor 对 armeabi-v7a 有显式拒绝逻辑 |
| sysroot | `native/sysroot`；musl libc；`-D__MUSL__` 由工具链注入 | `ohos.toolchain.cmake` |
| 预置第三方库 | **无** FFmpeg/libsmb2/libcurl/OpenSSL；zlib 1.3.1 头与 `libz.so` 存在 | `native/sysroot/usr/lib/aarch64-linux-ohos`、`usr/include/zlib.h` |
| libc++ | `libc++_shared.so`、`libc++_static.a` 位于 `native/llvm/lib/aarch64-linux-ohos/c++/`；SONAME `libc++_shared.so` | `llvm-readelf -d` |
| ELF 页对齐 | 本机 `libc++_shared.so` 与 `libnative_media_vdec.so` 的 LOAD `Align` 均为 `0x1000`（4KB） | `llvm-readelf -l`，2026-11-09 |
| 媒体 Native 库 | `libnative_media_{vdec,adec,avsource,avdemuxer,core,codecbase}.so`、`libnative_window.so`、`libnative_image.so`、`libohaudio.so`、`libace_napi.z.so`、`libhilog_ndk.z.so`、`libdeviceinfo_ndk.z.so` | sysroot `usr/lib/aarch64-linux-ohos` |
| 打包/签名工具 | `toolchains/lib/hap-sign-tool.jar`、`app_packing_tool.jar`、`app_unpacking_tool.jar`、`OpenHarmony.p12`、`UnsgnedDebugProfileTemplate.json` | SDK toolchains |
| hdc | 3.2.0f；当前无连接目标 | `toolchains/hdc.exe -v`、`list targets` 输出 `[Empty]` |

### 0.2 版本 pin 表（本域的唯一版本源）

| 组件 | Pin | 说明 |
|---|---|---|
| HarmonyOS SDK native | 26.0.0.105 / API 26 | 编译 SDK；产品 `compatibleSdkVersion 20`、`targetSdkVersion 26` |
| DevEco Studio | 26.0.0.865 | 与 SDK 同批；Windows 安装路径含空格，脚本必须引号 |
| hvigor | 6.26.9 | 随 DevEco；CI 用同一版本，禁止浮动 |
| Node | 24.14.1 | 随 DevEco；CI 固定 |
| JDK | JBR 25.0.2（或 ≥21 的 Temurin） | `hap-sign-tool` 运行环境 |
| clang/LLVM | 15.0.4 | FFmpeg/curl/libsmb2 与 NAPI 必须同一版本；混用 NDK 禁止 |
| CMake/Ninja | 3.28.2 / 1.13.2 | 使用 SDK 自带，禁止 PATH 中随机版本 |
| FFmpeg | [源码版本与散列](../../scripts/native/common.sh) | M2 构建禁网的 LGPL base。[实际组件配置](../../scripts/native/build-ffmpeg.sh) · [双 ABI 未签名 Release 候选](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/GE4-FFmpeg-forward-main-release-20261125.md) |
| libsmb2 | [源码版本、提交和散列](../../scripts/native/common.sh) | K-38 的双 ABI 共享库已核对。N-09 会话策略在独立目标中验证。正式 SMB 接入仍受 G-E2 约束。[K-38 双 ABI 记录](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/K38-libsmb2-20261122.md) · [N-09 独立目标](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/N09-SMB-transport-20261122.md) |
| libcurl | **8.23.0**（2026-10-14） | ≥ X-11 的 8.19.0 基线；24 个 CVE 修复；8.23 已移除 SMB（本项目 SMB 走 libsmb2，不依赖 curl SMB）；FTP/SFTP 不启用 |
| libass | **0.17.x**（M2 前固定补丁号 + SHA256） | ISC；S-14；动态 `.so`；进 NOTICE/SBOM |
| FreeType | **2.13.x**（M2 前固定补丁号 + SHA256） | 选 FTL（不选 GPLv2）；构建参数记录 `--without-harfbuzz`/`--without-bzip2` 等裁剪 |
| HarfBuzz | **8.x/10.x**（M2 前固定补丁号 + SHA256） | MIT；子集/整形；动态 `.so` |
| FriBidi | **1.0.x**（M2 前固定补丁号 + SHA256） | LGPL-2.1；动态 `.so`；重链接材料 |
| OpenSSL | **3.5.x LTS**，M0.5 固定补丁号与 SHA256 | 不写未核实的补丁号；Apache-2.0；静态链入 libcurl 或独立 `.so` 二选一 |
| zlib | SDK sysroot 1.3.1 优先 | 若符号/版本冲突，再构建 1.3.1 pin 版本 |
| 许可证 | FFmpeg LGPL-2.1-or-later；libsmb2 LGPL-2.1-or-later；libcurl MIT 风格；libass ISC；FreeType FTL；HarfBuzz MIT；FriBidi LGPL-2.1；OpenSSL Apache-2.0 | 全部进 NOTICE/SBOM/源码包；对象文件/重链接材料按 LGPL §6 |

证据门禁：G-T2（libass/FreeType/HarfBuzz/FriBidi 供应链：SHA256/ABI/CVE/SBOM/NOTICE + 构建 Spike）为 **OPEN**，见 `docs/GATES.md`；上表 pin 是目标，不是已验证结论。

### 0.3 核心结论（可直接作为实现门禁）

1. **Windows SDK 与 WSL2/Docker 不能混用**：本机 `native/llvm/bin` 是 `clang.exe`、`cmake.exe`、`ninja.exe`，Linux 容器无法执行；WSL2/Docker 路线必须另取 **Linux 版 OHOS SDK（API 26，native 包）**，并 pin 到同一 `26.0.0.105`。该 Linux SDK 是否随 DevEco 26 提供、从何处取得，**本机无法验证，列为 P0 Spike**。在取得前，唯一已验证的本机构建路径是 Windows + DevEco SDK。
2. **FFmpeg configure 使用 POSIX shell**。已在 Windows + MSYS2 下使用本机 Native SDK 完成 arm64-v8a 与 x86_64 构建，构建回执见 K-37。WSL2 和 Docker 仍依赖待验证的 Linux 版 SDK。
3. **16KB 页不是“已适配”**：本机 SDK 的 `libc++_shared.so` 和平台 `libnative_media_vdec.so` 实测 LOAD 对齐均为 `0x1000`。因此不能把“SDK 26 已支持 16KB”当作事实；必须逐目标设备 `getconf PAGE_SIZE`，并对所有自带 `.so` 用 `-Wl,-z,max-page-size=16384 -Wl,-z,common-page-size=16384` 重建后 `llvm-readelf -l` 验证。若使用 `OHOS_STL=c++_shared`，还要解决 SDK 自带 STL 的 4KB 对齐问题；推荐我们自己的 NAPI 包装库用 `c++_static`，或自建 16KB 对齐的 libc++。
4. **FFmpeg `--disable-network` 与 RTSP/RTMP 的冲突已书面裁决**：M2 只构建/发布 base；Engine C 的 SMB 走 libsmb2 自定义 AVIO，不需要 FFmpeg 网络；net 变体不构建、不发布，RTSP/RTMP 默认推迟到 M3/能力探测。恢复条件见 `DECISIONS.md` ADR-006：CVE-2026-107696 闭环 + 重定向上限/超时/URL 校验/fuzz。该裁决继承 01 章 R-01，P0 的“范围矛盾”已关闭，证据项仍未关闭。
5. **LGPL 动态链接与 HAP 签名存在合规张力**：HAP 签名后用户不能替换内部 `.so`。必须提供 FFmpeg 源码、configure 行、补丁、构建脚本、`config.log`、对象文件/静态库与重链接说明；个人使用可降低风险，但不能写“无合规义务”。该项为 P0/P1 法务/产品确认项。
6. **签名/AGC 不是构建细节**：无华为账号/无真机 UDID 时，只能产出 unsigned HAP 或使用 OpenHarmony 调试证书；HarmonyOS 真机安装需要 AGC 签发的 debug/release profile。CI 必须把签名材料作为 secret 注入，禁止入库。
7. **懒加载必须由我们控制**：NAPI `.so` 的静态 import 会在页面加载时触发加载；大库（FFmpeg、libsmb2、libcurl）不得进入首屏静态依赖。方案是“薄 NAPI 包装库常驻 + `dlopen` 引擎库”，或独立 NAPI 模块按需动态加载；FFmpeg 的 C API 用函数表 `dlsym`，禁止静态初始化里调用。
8. **本域没有“已验收”的 D 项**：无真机，K-36/K-37/K-38/K-39 的运行时验收全部标“未验收”；K-40 的构建/签名/校验可在主机 E 级验收，安装/启动仍为 D。

## 1. 构建矩阵与总流程

| 宿主 | 编译器 | 可做什么 | 不可做什么 | 状态 |
|---|---|---|---|---|
| Windows 11 + DevEco SDK 26.0.0.105 | `clang.exe` / `cmake.exe` / `ninja.exe` | hvigor 构建 HAP、CMake 交叉编译 C/C++ 库、签名，MSYS2 下构建 FFmpeg 双 ABI | 无 POSIX shell 时无法直接运行 FFmpeg `configure`，WSL 容器需要 Linux 版 SDK | 本机已验证工具和 FFmpeg 双 ABI 构建 |
| WSL2 Ubuntu + Linux OHOS SDK 26 | Linux clang/cmake/ninja | FFmpeg/curl/libsmb2 全量构建、hvigor（Node）、签名（JDK） | 使用本机 Windows SDK；SDK 许可证禁止镜像分发 | **P0：Linux SDK 未取得** |
| Docker Ubuntu 24.04 + 挂载 Linux SDK | 同上 | 可复现 CI、缓存、SBOM/CVE | 把 SDK 烘进镜像（许可证/体积）；无网络离线构建需预取源码 | **P0：依赖 Linux SDK** |
| CI（Windows runner） | DevEco SDK | HAP 构建/签名/安装冒烟 | FFmpeg 原生构建不便 | 备选 |
| CI（Linux runner + Linux SDK） | Linux SDK | 全链路 | SDK 获取/许可 | 目标形态 |

总流程（M0.5 起）：

```text
[1] 源码 pin 与 SHA256 校验
      -> [2] OpenSSL/zlib（如需） -> [3] libcurl / libsmb2
      -> [4] FFmpeg（仅 base 无网络；net 变体不构建）
      -> [5] NAPI 包装库（链接 OHCodec/OHAudio/NativeWindow）
      -> [6] hvigor assembleHap（arm64 / x86_64 两个产品）
      -> [7] 未签名 HAP -> hap-sign-tool sign-app -> verify-app
      -> [8] hdc install / 启动冒烟（有设备时）
      -> [9] SBOM + CVE + 许可证 + 构建记录归档
```

## 2. 功能条目

### K-36 OHOS 工具链 / CMake / Ninja 交叉构建

- **优先级 / 里程碑**: P1 · M0.5
- **验收等级**: D（真机运行需真机）；构建产物/构建记录可在主机 E 级验证
- **用户行为**: 构建操作者在 Windows 或 Linux 容器执行一条固定命令，得到 arm64-v8a 与 x86_64 的 `.so`/HAP；clean build 与 incremental build 行为一致；构建日志能回答“用了哪个 SDK/clang/CMake/Ninja、哪些 flags、产物哈希是多少”；构建失败时给出缺失 SDK/ABI/工具链的明确原因，而不是 CMake 的模糊错误。
- **实现方案**:
  - **宿主选择**：M0.5 先固定 Windows + DevEco SDK 26.0.0.105，产出可用的 arm64 库与 HAP；同时 Spike Linux SDK。CI 目标形态是 Ubuntu 24.04 容器挂载 Linux SDK，源码与产物通过 volume 进出，镜像只含构建依赖，不烘 SDK。
  - **工具链调用**：所有 CMake 工程统一传 `-DCMAKE_TOOLCHAIN_FILE=<SDK>/native/build/cmake/ohos.toolchain.cmake`、`-DOHOS_ARCH=arm64-v8a|x86_64`、`-DOHOS_STL=c++_static|c++_shared`、`-DOHOS_COMPATIBLE_SDK_VERSION=20`、`-DCMAKE_BUILD_TYPE=Release`、`-G Ninja`。不要手写 `--target`/`--sysroot` 替代工具链文件；工具链已设置 `CMAKE_SYSTEM_NAME OHOS`、`CMAKE_POSITION_INDEPENDENT_CODE TRUE`、`-fdata-sections -ffunction-sections -fstack-protector-strong -D__MUSL__`、`--rtlib=compiler-rt -fuse-ld=lld`、`-Wl,--build-id=sha1`、`-Wl,--no-undefined`、`-lunwind`。最小命令：

    ```sh
    cmake -S . -B "build/ohos-arm64" -G Ninja \
      -DCMAKE_TOOLCHAIN_FILE="$SDK/native/build/cmake/ohos.toolchain.cmake" \
      -DOHOS_ARCH=arm64-v8a -DOHOS_STL=c++_static \
      -DOHOS_COMPATIBLE_SDK_VERSION=20 -DCMAKE_BUILD_TYPE=Release
    cmake --build "build/ohos-arm64" -j
    ```
     x86_64 用 `-DOHOS_ARCH=x86_64` 与独立 build 目录；Windows 用 SDK 自带 `cmake.exe`/`ninja.exe`，Linux 容器用 Linux SDK 内的同名工具。
  - **兼容 API 闸门**：`OHOS_COMPATIBLE_SDK_VERSION=20` 会让工具链追加 `-Wunguarded-availability` 并链接 `libdeviceinfo_ndk.z.so`；我们自己的 NAPI 代码再加 `-Werror=unguarded-availability`，把 21/23/24/26 的 API 误用变成编译失败。禁止因为 SDK 是 26 就静态调用高版本符号。
  - **ABI**：arm64-v8a 是唯一真机目标；x86_64 只用于模拟器功能验证。两者分别构建、分别 HAP，不把两个 ABI 塞进同一个测试包（包体/加载路径都更清晰）。HarmonyOS 产品不接受 armeabi-v7a 作为唯一 ABI（hvigor 明确报错）。
  - **hvigor 接入**：在 `entry/build-profile.json5` 的 `buildOption.externalNativeOptions` 写 `path`、`arguments`、`cppFlags`、`abiFilters`；`abiFilters` 按产品/目标分别配置。CMake 的 install 输出再进入 `entry/libs/<abi>/` 或由 hvigor 原生任务直接打包。`buildOption.nativeLib.filter` 用于排除调试库/重复库，`collectAllLibs` 仅在确实需要收编全部依赖时打开。
  - **构建记录**：每次构建写 `build-info.json`：git commit + dirty、SDK 路径与版本、clang `--version`、CMake/Ninja 版本、Node/hvigor/JDK、每个第三方库版本 + tarball SHA256、configure/CMake 参数、ABI、`OHOS_STL`、`OHOS_COMPATIBLE_SDK_VERSION`、产物 SHA256、签名证书指纹。记录不得含密码、token、用户目录绝对路径（可用 `<SDK>` 占位）。
  - **官方参考**：华为最佳实践《CMake 构建工程配置 HarmonyOS 编译工具链》；OpenHarmony `build-with-ndk-overview`；工具链源码 `gitee.com/openharmony/build` 的 `ohos/ndk/cmake/ohos.toolchain.cmake`。本机工具链文件是最终事实源。
- **HarmonyOS API**:
  - 构建期无 HarmonyOS 权限；运行时用 `OH_GetSdkApiVersion()`（`deviceinfo.h`，`libdeviceinfo_ndk.z.so`，@since 10）做特性门控；`OH_GetDeviceType()`/`OH_GetProductModel()`（@10）只用于诊断，不用于决定能力（能力以 codec capability 为准）。
  - 媒体/NAPI 链接库：`libnative_media_{vdec,adec,avsource,avdemuxer,core,codecbase}.so`、`libnative_window.so`、`libohaudio.so`、`libace_napi.z.so`、`libhilog_ndk.z.so`；对应 syscap 为 `SystemCapability.Multimedia.Media.*`、`SystemCapability.Graphic.Graphic2D.NativeWindow`、`SystemCapability.Multimedia.Audio.Core`、`SystemCapability.ArkUI.ArkUI.Napi`。
  - 设备限制：phone/tablet/2in1 的 device-define 均包含 `SystemCapability.Multimedia.Media.VideoDecoder`；具体编码器仍逐设备 C 级探测。TV 独立 M3，HAP 的 `deviceTypes` 不承诺 TV。
  - 权限：构建与本地加载无权限；网络库运行时需要 `ohos.permission.INTERNET`（@since 9，system_grant/normal）与 `ohos.permission.GET_NETWORK_INFO`（@since 8，system_grant/normal）。
- **最佳实践**:
  - 只用 SDK 自带 CMake/Ninja；CI 不装系统 cmake/ninja 抢占 PATH。Windows 路径含空格，所有脚本对 `SDK`/`PROJECT` 变量加引号。
  - 不在源码树内做 in-source build；arm64 与 x86_64 使用不同 build 目录；clean 构建用独立目录，避免 CMakeCache 的 ABI 污染。
  - 交叉编译时 `pkg-config` 不可信；第三方库用显式 `*_DIR`/`CMAKE_PREFIX_PATH` 指向我们构建的 install 前缀，禁止找到宿主 Ubuntu 的 `libcurl`/`libssl`。
  - 对每个 `.so` 做 `llvm-readelf -d`（SONAME/NEEDED）、`-l`（对齐）、`-h`（machine）、`llvm-nm -D`（导出符号）四项门禁。
  - 构建脚本只读 SDK，不写 SDK；所有输出在 `build/` 与 `dist/`，CI 可缓存。
- **最新特性**:
  - API 20（HarmonyOS 6.0 基线）可用 `OH_AVSource_CreateWithDataSourceExt`（@20）、`OH_AVDataSourceExt`（@20）；这是 **Engine B**（AVSource/AVDemuxer）自定义数据源的正式入口。Engine C 的 FFmpeg 自定义 AVIO 用 `avio_alloc_context` + libsmb2，不依赖该 API。
  - API 21 `OH_AVPlayer_SetDataSource`（@21）、API 23 `OH_AVPlayer_SetMediaSource`（@23）、API 24 `OH_AVCodec_GetCapabilityList`（@24）/`OH_AVCapability_IsSecure`（@24）在 `compatibleSdkVersion 20` 下不得静态调用；必须 `OH_GetSdkApiVersion() >= 21/23/24` 运行时门控，并保留低版本路径。
  - HarmonyOS 6.1≈API23、7≈API26 是 README 的推断，官方代际映射待确认；构建上只认 `sdkApiVersion`，不认营销版本号。
- **动效 / 视觉 / 触觉**: N/A（构建流程无 UI；若设置页显示构建信息，仅静态文本，无动效/触觉）。
- **失败 / 降级**:
  - 未设置 `OHOS_ARCH` → 工具链默认 arm64-v8a；CI 必须显式传，避免“以为是 x86_64”。
  - 未找到 Linux SDK → 停止 Docker 路线，回落 Windows 构建；不得把 `.exe` 拷进容器硬跑。
  - CMake 找到宿主库 → 立即失败并打印 `*_DIR`；这是最危险的静默错误（会产出无法在 OHOS 加载的 `.so`）。
  - ABI 与设备不匹配 → 安装/加载失败；构建记录必须能反查 ABI。
  - clang/CMake/Ninja 版本漂移 → 构建记录不一致时阻断发布。
  - `--no-undefined` 失败 → 先补依赖或显式 `OHOS_ALLOW_UNDEFINED_SYMBOLS`；后者只允许用于插件/延迟加载库，且必须在评审中说明。
- **性能预算**: clean 构建（arm64+x86_64，含 FFmpeg/curl/libsmb2）目标 ≤ 20 分钟（8 vCPU/16GB，待实测）；增量 ≤ 3 分钟；CMake configure ≤ 60 秒；构建记录生成 ≤ 1 秒。运行时零开销。
- **测试与验收**:
  - E（主机）：`cmake --build` 两 ABI 成功；`llvm-readelf -h` 的 `Machine` 分别为 `AArch64`/`x86-64`；`file` 显示 `ELF 64-bit LSB shared object`；`llvm-nm -D` 含 NAPI 注册符号；`build-info.json` 字段齐全且与产物 SHA256 一致；同一源码两次 clean build 若哈希不一致，必须记录 build-id/时间戳差异并验证功能等价，不把“哈希一致”当作唯一通过条件，也不强行宣称可复现。
  - E：`hvigorw assembleHap --mode module -p product=default -p buildMode=release --no-daemon` 成功，产物可被 `hap-sign-tool verify-app` 解析。
  - D：真机/模拟器 `hdc install` 后启动，`OH_GetSdkApiVersion()` 与构建记录一致；arm64 真机与 x86_64 模拟器分别通过。
  - 通过阈值：两 ABI 100% 构建成功；无宿主库混入；构建记录可追溯到 commit 与 SDK。
- **风险 / Spike**:
  - **P0：Linux SDK 26 获取与许可**。本机只有 Windows SDK；WSL2/Docker 无 Linux SDK 就无法编译。Spike：从 DevEco/OpenHarmony 官方渠道取得 Linux native 包，校验 `oh-uni-package.json` 版本为 26.0.0.105。
  - **P0：Windows SDK 与 Linux SDK 的 clang/CMake/Ninja 版本可能不同**。若不同，必须分别记录，不能把 Windows 产物当作 Linux CI 的证据。
  - P1：Windows 路径空格/反斜杠导致 FFmpeg configure 失败；优先 Linux 容器。
  - P1：hvigor 版本与 SDK 版本强绑定；升级 DevEco 可能改变 HAP 结构/签名行为，必须回归。
  - P2：构建缓存污染（CMakeCache、pkg-config、ccache）导致“增量成功、clean 失败”；CI 每次至少一次 clean 构建。

### K-37 FFmpeg LGPL 构建配置

- **优先级 / 里程碑**: P1 · M2
- **验收等级**: D（运行时解码/吞吐需真机）；许可证/构建配置可 E 级检查
- **用户行为**: 用户使用 SMB/RTSP 等 Engine C 源时，FFmpeg 只负责解封装/协议/软解兜底；本地与 HTTP 常见容器仍由 Engine A 处理；失败时提示“设备不支持/格式不支持/网络错误”，不把 FFmpeg 原始日志直接暴露；设置“关于/开源许可”能看到 FFmpeg 版本、LGPL 许可证、源码获取方式。
- **实现方案**:
  - **版本与源码**由构建脚本锁定。更新时记录上游源码包、SHA-256 和采用的补丁。[源码版本与散列](../../scripts/native/common.sh) · [双 ABI 未签名 Release 候选](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/GE4-FFmpeg-forward-main-release-20261125.md)
  - **配置原则**：`--disable-gpl --disable-nonfree --disable-autodetect` 是硬门禁；不启用 `--enable-libx264/libx265/libvidstab/frei0r` 等 GPL/非 free 组件；默认 `--disable-network`。`--enable-shared --disable-static`，保留动态 `.so` 与 SONAME，满足 LGPL 动态链接/可替换性；禁止把 FFmpeg 静态链进我们的 NAPI `.so`。
  - **组件裁剪**从 `--disable-everything` 开始，按构建脚本启用解封装器、解析器、码流过滤器、解码器和协议。base 只启用 `file` 和 `pipe` 协议。SMB 使用自定义 AVIO。`sup`、`vobsub`、`pgssub` 和 `dvdsub` 均已列入配置，G‑T3 的外挂位图字幕样本验收记录见门禁台账。[实际组件配置](../../scripts/native/build-ffmpeg.sh) · [G‑T3 验收记录](../GATES.md)
  - **变体裁决**：
    - **base（唯一 M2 发布变体）**：`--disable-network`，供 SMB/本地/自定义 AVIO；这是安全基线，网络路径不编译。
    - **net（不构建、不发布）**：原方案 `--enable-network` + `rtsp,rtmp,rtp,udp,tcp` 与 CVE-2026-107696（9.0.2 仍受影响）冲突，且无重定向上限/超时证据；**M2 禁止构建**。RTSP/RTMP 默认推迟到 M3/能力探测；若未来恢复，必须先书面关闭 CVE（修复版或自研协议层）、实现重定向 ≤2 跳/超时/取消/URL 校验/ASan fuzz，并单独 SBOM/CVE 评估。不得把 base 的“无网络”结论套到 net 上，也不得悄悄打包 net 变体。
  - **OHCodec 直连**：FFmpeg 只做 demux/AVIO/软解；硬解路径是 `AVCodecParameters` → `OH_VideoDecoder_Configure/SetSurface/Start`（`native_avcodec_videodecoder.h`，@9），音频 → `OH_AudioCodec_*`（@11）→ OHAudio（@10）。不使用 FFmpeg 的 `hwaccel`/`hwdevice` 抽象，不把 OHCodec 注册进 FFmpeg。Annex-B 转换用 `h264_mp4toannexb`/`hevc_mp4toannexb` bsf；`CODEC_CONFIG`（SPS/PPS/VPS）从 `AVCodecParameters.extradata` 取。
  - **交叉编译**由构建脚本选择两种 ABI 的 SDK 工具、目标与硬化参数。[实际组件配置](../../scripts/native/build-ffmpeg.sh) · [arm64-v8a 构建证据](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/GE4-FFmpeg-forward-arm64-20261125.md) · [x86_64 构建证据](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/GE4-FFmpeg-forward-x86-20261125.md)
  - **汇编与 LTO**。按封存配置复现时，arm64-v8a 保留 ARMv8 和 NEON，x86_64 保留 NASM。`HYP_FFMPEG_DISABLE_ASM=1` 仅用于诊断汇编兼容问题。当前配置使用 `-O2`，LTO 仍按需评估。
  - **安装布局**：`$OUT/lib/libavcodec.so.<major>`、`libavformat.so.<major>`、`libavutil.so.<major>`、`libswresample.so.<major>`、`libswscale.so.<major>`；保留 `lib*.so` 链接用于链接期。HAP 内只放带 SONAME 的实体文件，避免只放 linker symlink。
  - **LGPL 四件套**：源码 tarball、`configure` 行 + `config.log` + `ffbuild/config.mak`、补丁与构建脚本、`NOTICE`/COPYING.LGPLv2.1；另附“重链接说明”（如何替换 `.so`、如何用源码重新构建、如何获取对象文件）。HAP 签名阻止用户直接替换内部 `.so`，因此必须提供可复现构建与对象/静态库材料，具体法律结论由 X-11/产品确认。
- **HarmonyOS API**:
  - FFmpeg 是纯 C 库，无 HarmonyOS `@since`；运行时通过 `libnative_media_*` 使用 OHCodec：`OH_VideoDecoder_CreateByMime`（@9）、`OH_VideoDecoder_Configure`（@9）、`OH_VideoDecoder_SetSurface`（@9）、`OH_VideoDecoder_Start`（@9）、`OH_VideoDecoder_PushInputBuffer`（@11）、`OH_VideoDecoder_RenderOutputBufferAtTime`（@12，渲染细节见 03）；音频 `OH_AudioCodec_*`（@11）。
  - `OH_AVSource_CreateWithDataSourceExt`/`OH_AVDataSourceExt` @20 用于 **Engine B** 的自定义数据源；Engine C 的 SMB 数据由 libsmb2 提供，FFmpeg `avio_alloc_context` 负责 `read/seek`，不使用 `OH_AVSource`。
  - 权限：base 变体仅本地文件不需要网络权限；net 变体需要 `ohos.permission.INTERNET`（@9）。设备限制：解码器能力逐设备 C 级探测；FFmpeg 软解不依赖硬件，但性能 D 级未验收。能力探测用 `OH_AVCodec_GetCapability(mime,false)`（@10）、`OH_AVCapability_IsHardware`（@10）、`OH_AVCapability_GetMaxSupportedInstances`（@10）、profile/level/宽高/帧率范围（@10，逐项）；API24+ 才用 `OH_AVCodec_GetCapabilityList`/`IsSecure`。
  - 错误码：FFmpeg `AVERROR(EAGAIN)`/`AVERROR_EOF`/`AVERROR_INVALIDDATA` 转内部错误；OHCodec 统一 `OH_AVErrCode`：`AV_ERR_UNSUPPORT`(9)、`AV_ERR_UNSUPPORTED_FORMAT`(11)、`AV_ERR_IO`(4)、`AV_ERR_TIMEOUT`(5)、`AV_ERR_SERVICE_DIED`(7)。网络类 5411001..5411012 只在 A/C 的网络路径使用，FFmpeg base 不产生。
- **最佳实践**:
  - 用 `avcodec_configuration()` 在启动诊断里回读 configure 行，确认 `--disable-gpl --disable-nonfree --disable-network` 真的生效；不要只看构建脚本。
  - 用 `avio_enum_protocols()` 验证 base 只有 `file/pipe`（以及我们注册的自定义协议），没有 `http/rtsp/rtmp/tls`；这是“网络路径未编译”的运行时证据。
  - 自定义 AVIO 的 `read` 必须支持超时/取消/短读/EOF；`seek` 必须返回实际位置；不要在 FFmpeg 回调里做阻塞网络重试（重试放上层，设置上限）。
  - `avformat_find_stream_info` 限制探测大小/时长；对损坏文件设置 `AVFormatContext` 的 `probesize/max_analyze_duration`，防内存/CPU 放大。
  - 每个 `AVFormatContext` 单线程使用；packet/frame 生命周期严格 `av_packet_alloc/unref`、`av_frame_alloc/unref`；错误路径也要 free。
  - 关闭 FFmpeg 的 stderr 默认日志，转 `av_log_set_callback` 到统一脱敏 sink；Release 不输出 URL/路径。
- **最新特性**:
  - 当前禁网 base 的版本以构建脚本为准。每次升级重跑 `avcodec_configuration()`、协议枚举、SBOM/CVE、样本回归。[源码版本与散列](../../scripts/native/common.sh) · [公告适用性核对](../native/SBOM-draft.md#ffmpeg-公告适用性核对)
  - Engine C 的 FFmpeg AVIO 是纯用户态 `avio_alloc_context`，在 `compatibleSdkVersion 20` 可用，不依赖 `OH_AVSource_CreateWithDataSourceExt`；后者（@20）是 Engine B 的自定义数据源入口。native AVPlayer 的 `OH_AVPlayer_SetDataSource` 要到 @21，不能作为 API20 路径。
  - 高版本 `OH_AVCodec_GetCapabilityList`（@24）只用于 24+ 设备的增强诊断；API20 设备继续用 `OH_AVCodec_GetCapability`（@10）。
- **动效 / 视觉 / 触觉**: N/A（无 UI）。
- **失败 / 降级**:
  - FFmpeg 构建失败（asm/clang 15）→ `--disable-asm` 回退并记录；仍失败→缩小组件 allowlist；不得改用 GPL 组件绕过。
  - 体积超预算 → 继续 `--disable-everything` 裁 demuxer/decoder；不要用 `--enable-small` 牺牲软解性能而不做基准。
  - 运行时 `dlopen` 失败 → 报 `NATIVE_LIB_LOAD_FAILED`，Engine C 不可用，提示“该来源需要完整版组件”；不影响 Engine A。
  - 软解失败 → 硬解优先已失败时才进入；软解仍失败→错误态“编码不支持/文件损坏”；不无限重试。
  - net 变体已裁决为不构建 → RTSP/RTMP 不做，UI 明确“暂不支持该协议”；SMB 不受影响（libsmb2 自定义 AVIO）。若有人尝试在 M2 打包 net 变体，CI 直接阻断。
  - 许可证扫描发现 GPL 符号/组件 → 阻断发布，退回配置，不接受“个人使用”豁免。
- **性能预算**: 基础 5 个 `.so` stripped 合计目标 ≤ 12MB/ABI（仅 demux + 少量软解；纯 demux 目标 ≤ 8MB，待实测）；Engine C 首次 `dlopen` ≤ 300ms；常驻内存增量 ≤ 32MB（不含解码帧）；软解 1080p30 H.264 在模拟器仅功能验证，性能不设通过阈值；真机 4K/HEVC 软解 D 级未验收。
- **测试与验收**:
  - E：`avcodec_configuration()` 含 `--disable-gpl --disable-nonfree --disable-network`；`avio_enum_protocols()` 无网络协议；`ldd`/`llvm-readelf -d` 的 NEEDED 只有允许项；`llvm-nm -D` 无 `x264_*`/`x265_*` 等 GPL 符号；`strings` 保留 LGPL 版权声明。
  - E：10 个样本（MP4/MKV/AVI/FLV/TS/ASF + H.264/HEVC/AAC/AC3）走 FFmpeg demux + OHCodec 软解桩，模拟器 1080p30 H.264 通过；损坏文件/超大 `probesize` 不崩溃。
  - E 样本回归覆盖外挂 `.sup` 及 `.idx/.sub`，另有 K-37 的 MKV 内嵌轨和坏文件用例。G-T3 已验证外挂位图和 PTS，MKV 与坏文件待验。[G-T3 外挂样本](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/F3-subtitles.md#g-t3-位图字幕设备复验与关闭)
  - E（G-T2 OPEN，见 `docs/GATES.md`）：libass/FreeType/HarfBuzz/FriBidi 版本/SHA256/许可证/SBOM 与 12 §0.2 一致；无 GPL 组件。
  - D：SMB/RTSP（若启用）真机 demux/seek/长稳；4K/HEVC/多音轨；PGS/libass 性能；吞吐/内存/功耗。
  - 通过阈值：配置门禁 100%；base 无网络符号；样本回归无崩溃；D 项在真机前一律“未验收”。
- **风险 / Spike**:
  - **P0：`--disable-network` 与 RTSP/RTMP 冲突（继承 R-01）——范围已裁决，证据未闭环**。M2 只发布 base；net 变体不构建；RTSP/RTMP 不进入 M2 发布。CVE-2026-107696 与重定向/重连上限证据仍是 P0 待办。
  - **P0：LGPL 重链接与 HAP 签名**。需要 X-11/法务书面结论；至少交付源码、configure/CMake、对象文件/静态库、可复现构建脚本、HAP 重打包/签名说明；未闭环前阻断发布。个人使用不是永久豁免。
  - P1 汇编配置已在两种 ABI 的 SDK 构建中核对。实际设备的软解吞吐仍待验。
  - P1：`--disable-everything` 的 allowlist 可能漏掉某个 bsf/parser，导致 OHCodec 输入格式错误；用样本矩阵覆盖。
  - P1 版本或组件变更后，按样本矩阵回归 AVCodec 参数和时间戳行为。
  - P2：FFmpeg 默认日志/错误字符串含路径/URL；必须脱敏。

### K-38 libsmb2 / libcurl 构建与 pin

- **优先级 / 里程碑**: P1 · M2
- **验收等级**: D（SMB/WebDAV 运行时与吞吐需真机）；许可证/SBOM/构建配置可 E 级检查
- **用户行为**: 用户添加 SMB/WebDAV 源，浏览目录、播放、seek、断线重连；认证失败/共享不存在/签名不匹配有可操作提示；密码不出现在 URL/日志；设置页可查看 libsmb2/libcurl/OpenSSL 版本与许可证。
- **实现方案**:
  - **libsmb2 构建与接入**。CMake 按源码锁定生成双 ABI 共享库，使用库内签名与加密，关闭外部 OpenSSL、Kerberos 和 GSSAPI。K-38 已核对基础库的 SONAME、16 KiB 对齐和链接接口。N-09 另用同一源码 pin 和会话策略补丁构建独立传输目标。接入要求 SMB2/3、必需签名和独立凭据，默认开启 seal，兼容模式由用户显式选择。禁用 SMB1、guest、NTLMv1 和 `NTLM_USER_FILE`。SMB 接入仍受 G-E2 约束。[源码版本、提交和散列](../../scripts/native/common.sh) · [实际构建配置](../../scripts/native/build-libsmb2.sh) · [K-38 双 ABI 记录](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/K38-libsmb2-20261122.md) · [N-09 独立目标](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/N09-SMB-transport-20261122.md)
  - **libcurl 8.23.0**：CMake 交叉构建，`BUILD_SHARED_LIBS=ON`、`BUILD_CURL_EXE=OFF`、`BUILD_TESTING=OFF`；TLS 统一走 OpenSSL 3.5.x LTS（`CURL_USE_OPENSSL=ON`，静态链入或独立 `.so` 二选一）；关闭未使用协议：`CURL_DISABLE_FTP/SFTP/LDAP/TELNET/TFTP/MQTT/WEBSOCKETS` 等（按实际功能裁剪；RTSP 是否保留取决于 N-13 裁决）；`CURL_DISABLE_SMB` 在 8.23 已无实际对象，SMB 走 libsmb2。保留 HTTP/HTTPS/PROPFIND/Digest/NTLM/Bearer/Range；`CURLOPT_SSL_VERIFYPEER=1`、`CURLOPT_SSL_VERIFYHOST=2`，不加载 `.netrc`，不关闭 hostname 校验。自签名 CA 仅按主机导入（X-07）。
  - **OpenSSL**：pin 3.5.x LTS 补丁号；`no-shared` + `-fPIC` 静态进 libcurl，或 `shared` 独立 `.so`。两种都要进 SBOM；静态方式必须 `-Wl,--exclude-libs,ALL` 避免符号泄漏。不要依赖 OHOS 平台 `libnet_ssl.so` 的私有 ABI。
  - **zlib**：优先 SDK sysroot 的 `libz.so`（1.3.1）；若 libcurl/FFmpeg 需要特定符号或版本，再构建 1.3.1 pin 版本并进 SBOM。
  - **构建顺序**：OpenSSL → zlib（如需）→ libcurl → libsmb2 → FFmpeg（如 FFmpeg 需要 curl；base 通常不需要）→ FreeType/HarfBuzz/FriBidi → libass（S-14；M2 前固定 SHA256/ABI/许可证）。每一步安装到独立 `$PREFIX/<lib>`，CMake 用 `CMAKE_PREFIX_PATH` 显式指向，禁止宿主库。
  - **SBOM/CVE**：每个库生成 CycloneDX 1.6 JSON（或 SPDX 2.3），字段含 name/version/supplier/hash/PURL/license/source/build flags/patch；CI 用 `syft` + `grype`/`osv-scanner`/`cve-bin-tool` 扫描，高危且可修复的 CVE 阻断发布；例外需书面风险接受与截止日期。每个 libsmb2 pin 均需重跑 CVE 扫描，并在 G-E2 验证 CVE-2025-57632 覆盖。libcurl 8.23.0 修复 24 个 CVE，但需确认没有引入本项目协议回归。
  - **许可证**：libsmb2 核心 LGPL-2.1-or-later（libdcerpc/示例为 BSD-2-Clause，但本项目关闭 libdcerpc）；libcurl MIT 风格；OpenSSL Apache-2.0；zlib zlib License。全部进 NOTICE；源码/补丁/构建脚本随包归档。
- **HarmonyOS API**:
  - 无系统 SMB/WebDAV API；libsmb2/libcurl 是 C 库，无 `@since`。运行需要 `ohos.permission.INTERNET`（@since 9）与 `ohos.permission.GET_NETWORK_INFO`（@since 8），均为 system_grant/normal，不需要用户弹窗。
  - 设备限制：网络能力不依赖设备形态；SMB 吞吐/加密开销 C/D 级，逐设备/逐 NAS 未验收。TV/2in1 的网卡/待机行为未验证。
  - 错误码：libsmb2 用负 errno/NTSTATUS 与 `smb2_get_error()`，在 NAPI 边界映射为内部错误码（连接/认证/共享/权限/签名/超时/IO）；libcurl 用 `CURLE_*`，映射为 TLS/超时/认证/Range/重定向/协议错误；不要把原始错误字符串直接给 UI。
- **最佳实践**:
  - libsmb2 的上下文/凭据/回调生命周期覆盖整个异步操作；NAPI 回调切回 ArkTS 前检查对象是否已释放；所有 SMB 调用放 worker/任务池，不阻塞 UI。
  - SMB 顺序预读 + 有界缓存，避免小块读放大；连接池按“服务器+共享+用户”隔离，防凭据串用；签名/seal 失败不降级。
  - libcurl 只做 WebDAV 浏览/鉴权/探测；播放 URL 尽量交 AVPlayer（08 章）。`CURLOPT_PROTOCOLS_STR`/`CURLOPT_REDIR_PROTOCOLS_STR` 限制协议；重定向只允许同源/同根；超时/取消/并发上限明确。
  - 日志：libcurl 关闭 `CURLOPT_VERBOSE`（Release 编译期排除）；libsmb2 关闭 debug 回调；URL/用户名/共享名脱敏。
  - 每个库构建后跑 `readelf -d`，确认没有宿主的 `libssl.so.3`/`libcurl.so.4` 绝对路径；`DT_NEEDED` 只允许 SONAME。
- **最新特性**:
  - libcurl 8.23.0 移除 SMB、保留 RTSP；本项目 SMB 不受影响，RTSP 的 curl 支持不能替代 FFmpeg RTP/RTCP 解包（见 K-37）。
  - 2026-10-21 上游 6.3 安全发布属于早期研究记录。K-38 已核对旧归档与官方标签的对应关系，并记录现行候选的来源、上游修复和双 ABI 构建。CVE-2025-57632 覆盖仍由 G-E2 验收。[K-38 来源记录](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/K38-libsmb2-20261122.md#来源与修复记录)
  - HarmonyOS 侧无新 API 可依赖；API 26 的 `networkSecurity` 校验能力与 SBOM 工具链只提升可验证性，不改变库构建。
- **动效 / 视觉 / 触觉**: N/A（无 UI；错误态 UI 见 06/08）。
- **失败 / 降级**:
  - 只支持 SMB1 → 拒绝并提示；签名不匹配 → 拒绝，不降级；seal 不支持 → 按用户设置回退“仅签名/未加密”，UI 明示。
  - 认证失败 → 3 次后停止，提示检查凭据；网络断开 → 保留浏览缓存，播放错误态；共享不存在 → 返回列表。
  - TLS 证书错误 → 不提供“忽略证书”按钮；自签名按主机指纹/CA 导入（X-07）。
  - libcurl 构建缺少 OpenSSL/CA → 关闭 HTTPS 功能并阻断发布（不能静默只用 HTTP）。
  - CVE 扫描高危无修复 → 禁用受影响协议/功能或延期发布，记录风险接受。
- **性能预算**: libsmb2 + libcurl + OpenSSL 合计 stripped 目标 ≤ 6MB/ABI（静态 OpenSSL 可能接近上限，待实测）；SMB 连接 < 2s（LAN）；读吞吐 ≥ 源码率 1.2 倍；LAN 1GbE 目标 ≥ 60MB/s（D 未验收）；TLS 握手 ≤ 800ms（LAN）；内存 ≤ 16MB/连接（不含缓存）。真机前不宣称。
- **测试与验收**:
  - E：`curl_version_info()`/`curl -V` 记录 features 与 protocols；协议列表无未用项；`llvm-readelf -d` 依赖正确；SBOM 可解析且与二进制哈希一致；CVE 扫描无未接受高危；许可证扫描通过。
  - E：当前 libsmb2 源码包、提交和 SHA-256 与 SBOM 一致；CVE-2025-57632 PoC/上游 diff 结果记录；ASan/UBSan SMB PDU fuzz（F-07）无越界/无崩溃；未通过则 SMB 保持禁用。
  - E：WebDAV mock（PROPFIND 207/401/403/404/405、Basic/Digest/Bearer、Range 206/200、重定向、XML 实体攻击）通过；路径规范化/凭据脱敏。
  - D：真实 NAS（群晖/威联通/Windows/Samba）SMB2/3、签名、seal、错误密码、账户锁定、4GB+ 文件、100 次 seek、网络切换、2h soak；WebDAV Apache/nginx/Nextcloud/IIS NTLM；吞吐/内存/CPU。
  - 通过阈值：认证/浏览/播放/seek 正常；无凭据泄漏；无 SMB1/guest 降级；D 项未真机前“未验收”。
- **风险 / Spike**:
  - **P0 CVE-2025-57632 覆盖待验**。K-38 已核对源码包散列和上游修复。回归与带 ASan/UBSan 的 PDU 验证仍待执行。SMB 在 G-E2 关闭前保持禁用。[G-E2 门禁](../GATES.md)
  - P1 当前 libsmb2 CMake 选项以构建脚本为准。基础库使用库内签名与加密，真实服务端的签名与 seal 协商待验证。[实际构建配置](../../scripts/native/build-libsmb2.sh)
  - P1：curl 8.23.0 移除 SMB 后，某些打包脚本/文档仍按 `--enable-smb` 配置会失败；本项目不依赖，但构建脚本要去掉。
  - P1：OpenSSL 3.5.x 补丁号/ABI 与 libcurl 的匹配；静态链接许可证/SBOM。
  - P1：libsmb2 与 16KB 页、libc++ 无关（纯 C），但其 OpenSSL 依赖可能引入对齐/符号问题。
  - P2：libcurl RTSP 与 FFmpeg RTSP 的能力重叠，避免两套实现同时维护。

### K-39 ABI / SONAME / rpath / 16KB 页 / 懒加载

- **优先级 / 里程碑**: P1 · M2
- **验收等级**: D（真机加载/启动需真机）；静态 ELF 检查可 E 级
- **用户行为**: 应用冷启动不被大库拖慢；只有进入 SMB/RTSP 等 Engine C 功能时才加载 FFmpeg/libsmb2；加载失败显示“组件不可用/重新安装”而不是崩溃；HAP 安装后播放正常；16KB 页设备上不崩溃。
- **实现方案**:
  - **ABI**：arm64-v8a 为主；x86_64 仅模拟器。每个 ABI 单独 HAP/产品；`.so` 放 `entry/libs/<abi>/` 或 hvigor 原生输出目录。禁止把 Android NDK 产物改名混入（triple 不同，`aarch64-linux-android` ≠ `aarch64-linux-ohos`）。
  - **SONAME/NEEDED**：每个库设置稳定 SONAME（FFmpeg 自动 `libavcodec.so.<major>` 等；libsmb2 `libsmb2.so.<soversion>`；libcurl `libcurl.so.4`）；`DT_NEEDED` 只用 SONAME，不用绝对路径。HAP 内放实体 SONAME 文件；链接期 symlink 不进 HAP。用 `llvm-readelf -d` 检查。
  - **rpath/$ORIGIN**：链接加 `-Wl,-rpath,$ORIGIN -Wl,--enable-new-dtags`，让依赖在同目录解析；CMake 转义 `-Wl,-rpath,\$ORIGIN`，configure 用 `-Wl,-rpath,'$ORIGIN'`。OHOS loader 是否支持 `$ORIGIN` **待验证**；因此同时准备绝对路径兜底：`dladdr()` 取当前 `.so` 路径，`dirname + "/libengine_c.so"` 再 `dlopen`。CI 用 `readelf -d` 允许的 RUNPATH 只有 `$ORIGIN`；禁止构建目录/`/data/...` 绝对 rpath。
  - **musl/libc++**：OHOS 是 musl，工具链注入 `-D__MUSL__`；不要用 glibc 专属 API（`secure_getenv`、`pthread_setname_np` 的 glibc 签名、`execinfo` 等）。C++ 统一 libc++；`OHOS_STL=c++_shared` 时 HAP 必须带 `libc++_shared.so`，且所有 C++ `.so` 用同一 clang/libc++；`c++_static` 只允许“单个 `.so` 内自包含”，禁止跨 `.so` 传 C++ 对象/异常/RTTI。NAPI 边界只暴露 C ABI。
  - **16KB 页**：所有我们构建的 `.so` 加 `-Wl,-z,max-page-size=16384 -Wl,-z,common-page-size=16384`；用 `llvm-readelf -lW` 检查每个 LOAD `Align >= 0x4000`。本机 SDK 的 `libc++_shared.so` 与平台库实测 `0x1000`，所以：若目标设备是 16KB 页且使用 `c++_shared`，必须自建 16KB 对齐的 libc++ 或改 `c++_static`；不能假设 SDK 自带 STL 可用。设备侧 `hdc shell getconf PAGE_SIZE`（命令可用性待验证）记录；安装后 `hdc file recv` 取回 `.so` 复验。HAP 若压缩 native lib，需确认安装解压后的对齐；Spike 用 `unzip -l`/安装目录检查。
  - **懒加载**：常驻 NAPI 包装库 `libhyplayer_napi.so` 只做 ArkTS 接口、引擎路由、`dlopen` 管理；FFmpeg/libsmb2 等放 `libhyplayer_engine_c.so` + 依赖库，首次进入 Engine C 时加载。加载在 worker/任务线程执行，不阻塞 UI。`dlopen(path, RTLD_NOW | RTLD_LOCAL)` 优先（缺符号立即可见、避免符号污染）；需要极致启动时可 `RTLD_LAZY`，但必须做符号冒烟。`dlsym` 函数表缓存；禁止在 `.so` 的静态构造函数里调用 FFmpeg/启动线程。
  - **strip/LTO/gc-sections**：Release 用 `-O2` + `-ffunction-sections -fdata-sections`（工具链已给）+ `-Wl,--gc-sections -Wl,--as-needed -Wl,-O1 -Wl,--exclude-libs,ALL`；`llvm-strip --strip-unneeded` 去符号，另存 `.debug`/符号包用于崩溃符号化。LTO 先只在我们自己的 NAPI 包装库试 `-flto=thin`；FFmpeg/curl 不开 LTO，避免 asm/visibility 回归。`-fvisibility=hidden`，只导出 NAPI 注册符号与必要 C API。
  - **加载错误**：`dlerror()` 文本转内部 `NATIVE_LIB_LOAD_FAILED`，附缺失库名/ABI/页对齐诊断；重试一次（同路径），仍失败则 Engine C 不可用，Engine A 不受影响。
- **HarmonyOS API**:
  - `dlopen`/`dlsym`/`dlerror` 为 POSIX/musl 接口，无 HarmonyOS `@since`；`RTLD_NOW`/`RTLD_LOCAL` 常量来自 `<dlfcn.h>`。
  - NAPI：`napi_module_register`（`napi/native_api.h`，`libace_napi.z.so`，syscap `SystemCapability.ArkUI.ArkUI.Napi`）；NAPI 模块名与 `lib<name>.so` 对应，`module.json5`/`oh-package` 的依赖名必须一致。
  - 链接 `libnative_window.so`（@8，NativeWindow）、`libnative_image.so`（@9，NativeImage）、`libohaudio.so`（@10）、`libnative_media_*`（@9/@10/@11）；这些是平台库，随系统提供，不打包。
  - 权限：无。设备限制：16KB 页与 loader 行为逐设备 D；TV/wearable 不在承诺范围。
- **最佳实践**:
  - 用 `llvm-readelf -d` 检查 `SONAME`、`NEEDED`、`RUNPATH`；用 `llvm-readelf -lW` 检查 LOAD 对齐；用 `llvm-nm -D --defined-only` 检查导出面；用 `llvm-readelf -p .comment` 检查编译器版本。
  - HAP 内不要出现两份同名不同版本的库；`nativeLib.filter` 排除重复/调试库；打包后解包 HAP 复查 `libs/<abi>/` 清单。
  - 懒加载路径不要放在可写数据目录；只从 HAP 的只读 lib 目录加载，防替换攻击。`$ORIGIN` 只用于同目录只读库。
  - 16KB 对齐会增加文件体积/映射碎片，发布前对比 4KB 构建的体积与启动；不要为了“看起来 16K”牺牲所有设备。
  - 保留 Build ID（工具链 `--build-id=sha1`）与符号包，崩溃栈才能符号化。
- **最新特性**:
  - HarmonyOS 6.0/API20 起 `OH_AVSource_CreateWithDataSourceExt`（@20）支持 **Engine B** 的自定义数据源；Engine C 的 FFmpeg AVIO 不依赖系统 API，因此两者都能落在 API20 基线。
  - API 23/24 的 `OH_AVPlayer_SetMediaSource`（@23）、`OH_AVCodec_GetCapabilityList`（@24）、`OH_AVCapability_IsSecure`（@24）只做高版本增强；低版本走 `OH_AVPlayer.SetSource`/`OH_AVCodec_GetCapability`（@10）。
  - 16KB 页适配在 HarmonyOS 6/7 的具体要求未在 SDK 文档中找到可引用条目；按“逐设备验证 + 16KB 构建”双保险处理，**待官方确认**。
- **动效 / 视觉 / 触觉**: N/A（加载态 UI 见 06/90；本域只保证不阻塞 UI）。
- **失败 / 降级**:
  - `$ORIGIN` 不支持 → 绝对路径 `dlopen`；仍失败 → 报组件不可用。
  - 16KB 对齐失败 → 阻断该 ABI 发布；不能用 4KB 库在 16KB 设备上硬跑。
  - `libc++_shared` 缺失/版本不符 → 优先改 `c++_static` 重编包装库；仍失败→阻断。
  - 符号未定义（`--no-undefined`/`RTLD_NOW`）→ 构建期或首次加载失败，附缺失符号名；不要在 Release 用 `RTLD_LAZY` 掩盖。
  - 懒加载失败 → Engine C 功能隐藏/提示，Engine A 正常；不自动降级到不安全路径。
- **性能预算**: 冷启动常驻 NAPI 库加载目标 ≤ 50ms；Engine C 首次 `dlopen` ≤ 300ms；1000 次加载/卸载无泄漏/崩溃；HAP 体积增量目标 ≤ 20MB/ABI（含 FFmpeg/curl/libsmb2）；`strip` 后单库符号导出面最小化。模拟器仅功能验证，真机 D 未验收。
- **测试与验收**:
  - E：`llvm-readelf -d` 的 SONAME/NEEDED/RUNPATH 符合规则；`-lW` 所有 LOAD `Align >= 0x4000`；`llvm-nm -D` 无意外符号；HAP 解包后 `libs/arm64-v8a` 清单正确；x86_64 模拟器 `dlopen`/NAPI 冒烟通过；1000 次加载/卸载。
  - D：真机 `getconf PAGE_SIZE` 记录；安装后取回 `.so` 复验对齐；冷启动/首帧/Engine C 首次加载时间；8h soak；低内存/后台杀进程恢复。
  - 通过阈值：加载失败率 0（1000 次）；无 UI 阻塞 > 100ms；16KB 设备无 SIGBUS/加载错误；D 项未真机前“未验收”。
- **风险 / Spike**:
  - **P0：16KB 页要求与 SDK STL 对齐不一致**；本机实测 4KB，必须 Spike 真机页大小与 loader 行为。
  - **P0：`$ORIGIN` 在 OHOS loader 的支持性**；做最小 `liba`/`libb` 冒烟，不支持就统一绝对路径。
  - P1：`libc++_shared` 由 hvigor 自动打包的行为未验证；构建后必须解包检查，不能假设。
  - P1：HAP 压缩 native lib 导致 `dlopen` 路径/对齐差异；验证 `compressNativeLibs` 与安装目录。
  - P1：LTO/gc-sections 可能删掉通过 `dlsym` 使用的符号；对懒加载库禁用 `--gc-sections` 或保留导出表。

### K-40 HAP 打包 / 签名 / AGC / CI

- **优先级 / 里程碑**: P1 · M2
- **验收等级**: E（构建/签名/校验可在主机验收）；安装/启动 D
- **用户行为**: 构建操作者一条命令得到签名 HAP；CI 产出可追溯的测试包；安装后版本号/ABI 正确；签名失败/证书过期/UDID 未注册有明确错误；终端用户只在“关于”页看到版本与许可，不看到构建主机/密钥。
- **实现方案**:
  - **hvigor 构建**：`hvigorw assembleHap --mode module -p product=default -p buildMode=release --no-daemon`（task 名以 `hvigorw tasks` 为准）。`build-profile.json5` 用 `products` 定义 `default`（arm64）与 `emulator`（x86_64），各自 `signingConfig`、`compatibleSdkVersion: 20`、`targetSdkVersion: 26`、`runtimeOS: "HarmonyOS"`；`buildModeSet` 至少 debug/release。若本机 hvigor/DevEco 要求字符串形式（如 `6.0.0(20)`/`7.0.0(26)`），以实际 SDK 文档为准，**待验证**；数值形式与 README 基线一致。`entry/build-profile.json5` 的 `externalNativeOptions.abiFilters` 按产品给单 ABI，避免通用包。
  - **签名配置**：`signingConfigs[].material` 字段已在本机 hvigor 类型中核实为 `storeFile`、`storePassword`、`keyAlias`、`keyPassword`、`signAlg`、`profile`、`certpath`；`type` 可选。CI 从 secret 写入临时文件，构建后立即删除；仓库只放模板/占位符。
  - **命令行签名（CI 可复现路径）**：`java -jar $SDK/toolchains/lib/hap-sign-tool.jar sign-app -mode localSign -keyAlias <alias> -keyPwd <pwd> -appCertFile <cert.cer> -profileFile <profile.p7b> -inFile <unsigned.hap> -signAlg SHA256withECDSA -keystoreFile <store.p12> -keystorePwd <pwd> -outFile <signed.hap> -compatibleVersion 20 -signCode 1`。`-compatibleVersion` 对 HAP 必填，必须与 `compatibleSdkVersion` 一致；`-profileSigned` 默认 1。签名后用 `verify-app -inFile signed.hap -outCertChain ... -outProfile ...` 校验，退出码 0 + 输出证书/Profile 可读才算通过。
  - **AGC/证书**：个人/内部测试不承诺上架。真机 debug 安装需要 AGC 的 debug profile（绑定设备 UDID）或 DevEco 自动签名；release profile 需要 AGC 应用/证书。无账号/无真机时只能产出 unsigned HAP，或用 OpenHarmony 调试证书做本地签名；后者不能保证 HarmonyOS 真机安装，不能宣称“可在 HarmonyOS 真机安装”。AGC 侧只用于签名材料，不创建公开应用条目；未来上架必须重做隐私/许可/资质评审（X-11/T-10）。
  - **HAP 结构校验**：HAP 是 zip；构建后 `unzip -l` 检查 `ets/`、`libs/<abi>/`、`resources.index`、`module.json`、`pack.info`；解包 `libs/<abi>/*.so` 做 ELF 检查（SONAME/对齐/依赖）。若需要手工打包，`app_packing_tool.jar` 的 `--mode hap --json-path ... --out-path ...` 必须记录参数；默认不手工打包，交给 hvigor。
  - **CI 流水线**：
    1. 源码/依赖 SHA256 校验；
    2. 容器内构建 OpenSSL/zlib/libcurl/libsmb2/FFmpeg（base）与 NAPI；
    3. Windows 或 Linux hvigor 构建 arm64/x86_64 HAP；
    4. 签名（secret）+ verify-app；
    5. 解包 HAP 做 ELF/ABI/16KB 检查；
    6. SBOM + CVE + 许可证门禁；
    7. 产物归档：unsigned/signed HAP、符号包、SBOM、build-info、NOTICE、源码包、测试报告；
    8. 有设备时 `hdc install -r` + 启动冒烟；无设备标“未验收”。
  - **版本 pin**：`app.json5` 的 `versionCode` 单调递增（CI 构建号/日期），`versionName` 语义化；`versionCode` 不得回退；HAP 文件名含版本+ABI+commit 短哈希。签名材料/Profile 有过期时间，CI 在到期前告警。
  - **构建记录/SBOM**：见 §3。SBOM 与二进制哈希绑定，不能只记录源码版本；每个 ABI 单独生成。
  - **个人分发边界**：不上架、不接入 AGC 公开分发、不自动更新；签名证书/Profile 不共享；测试包只给内部设备；未来上架重新评审。
- **HarmonyOS API**:
  - hvigor/hap-sign-tool 不是 HarmonyOS 运行时 API；HAP 安装由系统 `bm`/hdc 完成。应用侧可用 `@ohos.bundle.bundleManager` 读版本（@9+）用于“关于”页；不要读签名证书/设备 UDID 上传。
  - 权限：`module.json5` 的 `requestPermissions` 至少 `ohos.permission.INTERNET`（@9）与 `ohos.permission.GET_NETWORK_INFO`（@8）；其余权限按 X-01 矩阵，构建域不新增。
  - 设备限制：`deviceTypes` 写 `phone/tablet/2in1`；TV 独立 M3，不在本 HAP 承诺。x86_64 HAP 只用于模拟器，不发布给真机。
  - 错误：hdc 安装失败/签名校验失败/Profile 过期/UDID 未注册，一律以工具退出码 + stdout/stderr 为准；不要伪造错误码。
- **最佳实践**:
  - 签名密钥/密码只进 CI secret；本地开发用 DevEco 自动签名或临时调试证书；禁止把 `.p12`、`.p7b`、密码提交到 git。
  - 每次发布前 `verify-app`，并在解包后检查 `module.json` 的 `bundleName`/`versionCode`/`minAPIVersion`/`targetAPIVersion`；版本号错误比签名错误更常见。
  - HAP 体积按 ABI 拆分；不要把 x86_64 的 FFmpeg/curl 打进 arm64 包；用 `nativeLib.filter` 去重。
  - CI 缓存只缓存源码/构建中间物，不缓存签名产物；缓存 key 含 SDK/编译器/依赖版本。
  - 产物保留至少两个版本的回滚；发布说明记录 FFmpeg/libsmb2/libcurl/OpenSSL 版本与 CVE 状态。
- **最新特性**:
  - DevEco 26/hvigor 6.26.9 支持 API 26 编译；产品仍以 compatible 20 为运行基线。新 API 的构建门禁同 K-36：`OHOS_COMPATIBLE_SDK_VERSION=20` + 运行时 `OH_GetSdkApiVersion()`。
  - HAP 签名/打包工具随 SDK 更新；升级 DevEco 后必须重跑签名/安装回归，不能假设 manifest/签名格式不变。
  - HarmonyOS 6.1/7 的签名/分发策略（AGC、设备 UDID、调试证书）可能变化，**待官方文档确认**；本域只固定当前 SDK 26 工具链。
- **动效 / 视觉 / 触觉**: N/A（构建/CI 无 UI；“关于”页为静态文本）。
- **失败 / 降级**:
  - 无签名材料 → 产出 unsigned HAP，CI 标记“不可安装”，不冒充签名包。
  - 证书/Profile 过期 → 阻断发布，提示更新 AGC/DevEco 材料。
  - UDID 未注册 → debug 安装失败；提示在 AGC/DevEco 注册设备；不绕过。
  - ABI 不匹配/缺 `libc++_shared.so` → 安装或启动失败；解包检查提前拦截。
  - 版本号回退/重复 → CI 拒绝；保留上一版回滚。
  - CI secret 缺失 → 失败，不使用默认密码/空密码。
- **性能预算**: CI 全链路目标 ≤ 30 分钟（含两 ABI、SBOM/CVE）；HAP 目标 ≤ 200MB/ABI（待实测）；安装 ≤ 60 秒；签名/verify ≤ 30 秒；构建记录生成 ≤ 1 秒。运行时零开销。
- **测试与验收**:
  - E：`hvigorw assembleHap` 成功；`hap-sign-tool sign-app` 成功；`verify-app` 退出码 0；解包后 `module.json` 的 bundle/version/API 正确；`libs/<abi>` 清单与 ELF 检查通过；SBOM/CVE/许可证门禁通过；CI 产物哈希与构建记录一致。
  - D：`hdc install -r signed.hap` 成功；`bm dump -n <bundle>` 可见；启动到首页/播放一集；升级安装（versionCode 增加）保留数据；卸载重装；x86_64 模拟器与 arm64 真机分别通过。
  - 通过阈值：签名/校验 100%；安装成功率 100%（有设备时）；无 unsigned 包被标记为 release；D 项未真机前“未验收”。
- **风险 / Spike**:
  - **P1：AGC/真机签名材料不可用**。无账号/无设备时只能做 unsigned + verify-app 的静态验收；M1.5 真机安装必须补齐。
  - **P0：HAP 签名下的 LGPL 重链接**（与 K-37 同一 P0）：签名阻止替换 `.so`；必须交付源码、configure/CMake、对象文件/静态库、可复现构建脚本、HAP 重打包/签名说明，并取得法务书面结论；未闭环前阻断发布。
  - P1：hvigor 版本升级导致 `externalNativeOptions`/签名字段变化；锁定 6.26.9。
  - P1：CI secret 泄漏；使用临时目录、权限 0700、日志 mask。
  - P2：HAP 体积超预算；按 ABI/组件裁剪，不牺牲功能。

## 3. 横向：构建记录、SBOM、CI 门禁

### 3.1 `build-info.json` 最小字段

```json
{
  "schemaVersion": 1,
  "project": "hy-player",
  "commit": "<sha>",
  "dirty": false,
  "buildTimeUtc": "<ISO8601>",
  "host": {"os": "Windows|Linux", "arch": "x86_64"},
  "sdk": {"path": "<SDK>", "nativeVersion": "26.0.0.105", "apiVersion": 26},
  "toolchain": {"clang": "15.0.4", "cmake": "3.28.2", "ninja": "1.13.2"},
  "node": "24.14.1", "hvigor": "6.26.9", "jdk": "25.0.2",
  "abi": "arm64-v8a|x86_64",
  "compatibleSdkVersion": 20, "targetSdkVersion": 26,
  "stl": "c++_static|c++_shared",
  "components": [
    {"name": "ffmpeg", "version": "<source pin>", "sha256": "<tarball>", "configure": "<flags>", "license": "LGPL-2.1-or-later"},
    {"name": "libsmb2", "version": "<source pin>", "sha256": "<tarball>", "license": "LGPL-2.1-or-later"},
    {"name": "libcurl", "version": "8.23.0", "sha256": "<tarball>", "license": "curl"},
    {"name": "openssl", "version": "3.5.x", "sha256": "<tarball>", "license": "Apache-2.0"}
  ],
  "artifacts": [{"path": "dist/app-arm64-signed.hap", "sha256": "<hash>"}],
  "signing": {"certSha256": "<hash>", "profileExpiry": "<date>"}
}
```

### 3.2 产物清单（每次 CI）

- unsigned HAP（arm64/x86_64）、signed HAP（有材料时）；
- FFmpeg/curl/libsmb2/OpenSSL 的 `.so` 及其 `.debug`/符号包；
- `build-info.json`、`SBOM.cdx.json`、`NOTICE`、源码 tarball/补丁/构建脚本；
- `config.log`/`ffbuild/config.mak`/CMakeCache（脱敏）；
- 测试报告（构建、ELF、SBOM/CVE、安装冒烟）；
- HAP 解包检查报告（`libs/<abi>` 清单、SONAME、对齐、依赖）。

### 3.3 CI 门禁

| 门禁 | 工具 | 失败动作 |
|---|---|---|
| SDK/clang/CMake/Ninja 版本 | 版本命令 + build-info | 阻断 |
| ABI/ELF/SONAME/RUNPATH | llvm-readelf/llvm-nm | 阻断 |
| 16KB 对齐 | llvm-readelf -lW | 阻断（目标设备为 16KB 时） |
| 依赖混入宿主库 | readelf NEEDED + 白名单 | 阻断 |
| LGPL/GPL 配置 | `avcodec_configuration()` + 符号扫描 + 许可证扫描 | 阻断 |
| SBOM 生成/解析 | syft/CycloneDX | 阻断 |
| CVE 高危可修复 | grype/osv-scanner/cve-bin-tool | 阻断，例外需书面接受 |
| 签名/校验 | hap-sign-tool verify-app | 阻断 |
| 安装/启动 | hdc（有设备） | 标记未验收，不伪造通过 |

## 4. 验收矩阵（本域）

| ID | 功能 | 等级 | M0.5/M2 可做 | 真机缺口 |
|---|---|---|---|---|
| K-36 | 工具链/CMake/Ninja | D（构建 E） | 两 ABI 构建、构建记录、HAP | 真机运行/性能 |
| K-37 | FFmpeg LGPL | D（配置 E） | 配置/协议/许可证/SBOM、模拟器软解桩 | 4K/HEVC/SMB/RTSP 真机 |
| K-38 | libsmb2/libcurl | D（配置 E） | 构建/版本/协议/CVE、WebDAV mock | SMB 吞吐/seal/真机 TLS |
| K-39 | ABI/SONAME/16KB/懒加载 | D（ELF E） | ELF/对齐/加载冒烟/1000 次 | 真机页大小/冷启动 |
| K-40 | HAP/签名/CI | E（安装 D） | hvigor/签名/verify/解包/CI | 真机安装/升级 |

## 5. 未解决项与 Spike（按优先级）

1. **P0 Linux SDK 26**：本机只有 Windows SDK；WSL2/Docker 需要 Linux native 包，版本必须 26.0.0.105。未取得前 Docker CI 不成立。
2. **P0 16KB 页**：本机 SDK 的 `libc++_shared.so`/平台库 LOAD 对齐 0x1000；HarmonyOS 6/7 是否强制 16KB、哪些设备使用 16KB，未在 SDK 文档中找到可引用条目。需要真机 `getconf PAGE_SIZE` + 16KB 构建 + 安装复验。
3. **P0 FFmpeg network 变体**：已裁决 M2 只发布 base、net 变体不构建、RTSP/RTMP 默认 M3；剩余证据是 CVE-2026-107696 与重定向/超时/fuzz 闭环。
4. **P0 LGPL 重链接**：HAP 签名阻止替换 `.so`；需 X-11/法务书面结论 + 源码/对象/构建脚本/HAP 重打包说明；未闭环阻断发布。
5. **P1 AGC/签名材料**：无华为账号/无真机 UDID；debug/release profile 获取流程、过期策略待验证。
6. **P1 `$ORIGIN`**：OHOS loader 是否支持 RUNPATH `$ORIGIN` 未验证；需最小 `liba`/`libb` 冒烟，不支持则统一绝对路径 `dlopen`。
7. **P1 libsmb2 构建与实网协商**。基础库双 ABI 已通过主机核对，构建关闭 Kerberos。真实服务端的签名与 seal 协商待验。[K-38 双 ABI 记录](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/K38-libsmb2-20261122.md)
8. **P1 OpenSSL 3.5.x 补丁号**：M0.5 固定并记录 SHA256；静态/动态链接二选一，SBOM 必须覆盖。
9. **P1 x86_64 与 arm64 FFmpeg asm**。交叉编译项已收录两种 ABI 的 SDK 构建证据。实际设备的软解吞吐仍待验。
10. **P1 HAP native lib 压缩/对齐**：`compressNativeLibs` 与安装后 `.so` 对齐关系未验证；需安装后 `hdc file recv` 复验。
11. **P2 构建可复现**：签名时间戳/zip 顺序可能导致 HAP 哈希不同；只承诺“非签名产物可复现”，不承诺签名 HAP 位级一致。

## 6. Review 自检（不替代独立 review）

| 检查 | 方法 | 结果 |
|---|---|---|
| SDK 事实 | 逐项读取本机 `oh-uni-package.json`、toolchain、clang/cmake/ninja 版本、sysroot 库、ELF 对齐 | 已核实；16KB/HarmonyOS 强制要求标待验证 |
| API/@since | grep `native_avsource.h`、`native_avdemuxer.h`、`native_avcodec_videodecoder.h`、`native_avcapability.h`、`avplayer.h`、`deviceinfo.h` | 已核实 CreateWithDataSourceExt@20、SetDataSource@21、SetMediaSource@23、GetCapabilityList@24 等 |
| 权限 | `PermissionDefinitions.json` | INTERNET@9、GET_NETWORK_INFO@8，system_grant/normal |
| 覆盖 | 对照 inventory K-36..K-40 | 5/5 有实现方案/API/失败/性能/测试/风险 |
| 许可证 | FFmpeg LGPL、libsmb2 LGPL、curl MIT、OpenSSL Apache-2.0 | 已列 NOTICE/SBOM/源码/重链接要求；法律结论待 X-11 |
| 安全 | 宿主库混入、rpath、签名 secret、SMB 凭据、CVE | 已列门禁；真机/法务待办 |
| 产品 | 个人使用/不上架边界 | 已写明 unsigned/AGC/未来上架重评 |

### 6.1 本次自审发现与修复

| # | 发现 | 严重度 | 修复 |
|---:|---|---|---|
| SELF-12-01 | 初稿把 WSL2/Docker 当作可直接使用本机 Windows SDK | P0 | 明确 `.exe` 不可在 Linux 容器执行；Linux SDK 26 列为 P0 Spike |
| SELF-12-02 | 初稿未验证 16KB，只写“需适配” | P0 | 实测 `libc++_shared.so`/平台库 LOAD Align `0x1000`；改为逐设备验证 + 16KB 重建 |
| SELF-12-03 | FFmpeg `--cc` 带空格/target 的写法不稳定 | P1 | 改为 `--cc=clang` + `--extra-cflags/--extra-ldflags` 传 target/sysroot |
| SELF-12-04 | net 变体 allowlist 含 `tls` 却 `--disable-openssl`，自相矛盾 | P1 | 去掉 `tls/rtmps`，明确 `rtsps` 需单独评审 |
| SELF-12-05 | 把 `OH_AVPlayer_SetDataSource` 误写成 API 26 | P1 | 改为 @21，并说明 Engine B 走 `OH_AVSource_CreateWithDataSourceExt`、Engine C 走 FFmpeg AVIO |
| SELF-12-06 | “unsigned HAP + OpenHarmony 调试证书链”表述混淆 | P2 | 改为“unsigned，或用 OpenHarmony 调试证书本地签名，不能保证 HarmonyOS 真机安装” |
| SELF-12-07 | 构建哈希一致被写成硬性 E 验收 | P2 | 改为允许 build-id/时间戳差异，验证功能等价，不宣称可复现 |

**仍需独立 review 的问题**：Linux SDK 获取路径是否合法可行；16KB 是否为本项目目标设备的硬要求；FFmpeg net 变体是否进入 M2；LGPL 重链接在签名 HAP 下的可接受方案；AGC debug profile 的设备 UDID 流程。

## 7. 参考（官方优先，社区标注）

- 华为开发者联盟：《CMake 构建工程配置 HarmonyOS 编译工具链》 https://developer.huawei.com/consumer/cn/doc/best-practices/bpta-cmake-adapts-to-harmonyos
- OpenHarmony `build-with-ndk-overview`（官方文档镜像） https://github.com/wrrgit/openharmony_docs/blob/master/en/application-dev/napi/build-with-ndk-overview.md
- OpenHarmony `ohos.toolchain.cmake` 源码 https://gitee.com/openharmony/build/blob/master/ohos/ndk/cmake/ohos.toolchain.cmake
- 本机 SDK：`E:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/native/{build/cmake,llvm,sysroot}`；`toolchains/lib/{hap-sign-tool.jar,app_packing_tool.jar,PermissionDefinitions.json}`
- FFmpeg 官方平台说明 https://ffmpeg.org/platform.html；编译指南 https://trac.ffmpeg.org/wiki/CompilationGuide ；安全公告 https://ffmpeg.org/security.html
- curl 官方安装/CMake 说明 https://curl.se/docs/install.html；8.23.0 变更 https://curl.se/ch/8.23.0.html
- libsmb2 官方仓库/Release https://github.com/sahlberg/libsmb2/releases；许可证 https://github.com/sahlberg/libsmb2/blob/master/COPYING
- 社区参考（仅补充，不替代官方，均已标注为社区/论坛来源）：
  - FFmpeg 8.1 移植 OpenHarmony PC：https://harmonypc.csdn.net/69b0d3ad0a2f6a37c59686b5.html （社区文章）
  - libsmb2 交叉编译：https://juejin.cn/post/7637099002203488310 （社区文章）
  - 16KB 页对齐经验：https://blog.csdn.net/weixin_28454475/article/details/164789454 （社区文章；**未找到官方条目，待验证**）
  - 华为开发者论坛“三方库 arm64-v8a/x86_64 编译与调用”：https://developer.huawei.com/consumer/cn/forum/topic/0203218383838860511 （论坛帖，非正式规范）

> 本文件只写研究与构建方案，不含 TypeScript/C++ 实现。所有 D 级项在真机验收前不得写成“已支持/已验收”。
