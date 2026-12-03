# S1 Native 构建证据（W1-S1）

> 状态: **READY_FOR_REVIEW / 待 reviewer 复核**
> 日期: 2026-11-10
> Worker: W1-S1（native 构建链与三方库产物）
> 范围: FFmpeg base、libsmb2、libcurl、OpenSSL 的 OHOS 交叉构建与静态 ELF 证据；不含 NativeEngine/NAPI/SMB/RTSP 业务实现。
> 门禁口径: **G-E2/G-E3/G-E4 仍 OPEN**；本文件不写“已合规/已验证/已修复”。

## 1. 结论摘要

| 项 | 结果 |
|---|---|
| FFmpeg 9.0.2 base（LGPL、禁网） | 构建完成（arm64-v8a + x86_64）；配置/ELF 证据见 §6/§7 |
| libsmb2 tag 6.3 / commit 5e75eeb / CMake 6.1.0 / SONAME libsmb2.so.1 | 构建完成（两 ABI）；SMB 业务仍禁用（G-E2 OPEN） |
| libcurl 8.23.0（HTTP/HTTPS） | 构建完成（两 ABI）；OpenSSL 静态链入 |
| OpenSSL 3.5.9 LTS | 构建完成（两 ABI，静态库） |
| 16KB LOAD align | 自建 `.so` 实测见 §6；未对设备/平台库做假设 |
| LGPL/禁网证据 | 见 §7；仅静态配置/ELF 证据，未做运行时验收 |
| 设备运行 | **未验证**（无真机；模拟器加载/播放属 S2+） |

## 2. 构建环境

| 项 | 值 |
|---|---|
| 宿主 | Windows 11 Pro for Workstations 10.0.26320 |
| POSIX 环境 | MSYS2 3.6.12 (`C:/tools/msys64`)，MINGW64_NT-10.0 |
| SDK native | DevEco Studio 26.0.0.865 / native 26.0.0.105 / API 26 |
| clang/LLVM | OHOS (dev) clang 15.0.4 (llvm-project 00dcd9ccdb860908f60ff11b32239084b0908a08) |
| CMake / Ninja | 3.28.2 / 1.13.2（SDK 自带） |
| 宿主 C 编译器 | MSYS2 gcc 16.2.0（FFmpeg 宿主表/预处理器；OpenSSL Configure 探测） |
| GNU make | 4.4.1 (`/usr/bin/make`) |
| Perl | 5.42.3（OpenSSL Configure） |
| NASM | 3.02（FFmpeg x86_64 asm） |
| 构建标识 | 所有目标库同一 clang 15.0.4 / sysroot；未混入 Android NDK 或宿主 glibc 产物 |

构建期新增的 MSYS2 包（仅宿主工具，不进入产物）：`gcc`、`perl`、`make`、`nasm`。安装命令：

```sh
C:/tools/msys64/usr/bin/pacman.exe -S --noconfirm --needed gcc perl make nasm curl tar xz
```

> 注意：从 Git Bash 直接调用 `C:/tools/msys64/usr/bin/bash.exe` 时，Git Bash 设置的任意环境变量（如 `HYP_ABIS`）不会跨运行时传入 MSYS2。脚本因此支持 `--abi/--jobs/--reuse` 命令行参数；`HYP_*` 变量应在 MSYS2 shell 内设置，或使用参数。

## 3. 版本 pin 与来源

| 组件 | Pin | 源码 URL | SHA256 | 许可证 |
|---|---|---|---|---|
| FFmpeg | 9.0.2 | `https://ffmpeg.org/releases/ffmpeg-9.0.2.tar.xz` | `8c3850283eb25fa026482078a04051e0be17347b09ef81a0849bec15a96e002e` | LGPL-2.1-or-later |
| libsmb2 | tag/发布 6.3；commit `5e75eebf922b338cdb548d60cffb3b997d2a12e8`；CMake project VERSION 6.1.0；SONAME `libsmb2.so.1` | `https://github.com/sahlberg/libsmb2/archive/5e75eebf922b338cdb548d60cffb3b997d2a12e8.tar.gz` | `390218ba651a1c19fa2cc3ea9b6655ac7796a308ae6176a8ccce30b0f6d67fc6` | LGPL-2.1-or-later |
| libcurl | 8.23.0 | `https://curl.se/download/curl-8.23.0.tar.xz` | `8dadd7d2536a314f982ad05a651b713f426bf7d02cc2c76cffb9796f2218e6c5` | curl license |
| OpenSSL | 3.5.9 | `https://github.com/openssl/openssl/releases/download/openssl-3.5.9/openssl-3.5.9.tar.gz` | `603f5602e2eef00d77fbd429d34dcd5822bb301757a1bc9cdb24c670f1eb859a` | Apache-2.0 |
| zlib | 1.3.1（SDK sysroot） | SDK `native/sysroot` | 平台库，未单独下载 | zlib License |

FFmpeg 9.0.2 是任务允许的优先候选（ARCH §12.6 的 8.1.3 为原 pin）；升级到 9.0.2 需要重跑 ABI/行为/CVE/许可证门禁，见 §9。

## 4. 构建命令

首选一条命令：

```sh
C:/tools/msys64/usr/bin/bash.exe scripts/native/build-all.sh
# 指定单 ABI / 并发：
C:/tools/msys64/usr/bin/bash.exe scripts/native/build-all.sh --abi arm64-v8a --jobs 8
```

执行顺序：OpenSSL → libcurl → libsmb2 → FFmpeg → `verify-elf.sh`。

单组件（均在 MSYS2 bash 内执行）：

```sh
scripts/native/build-openssl.sh [--abi ...] [--reuse]
scripts/native/build-libcurl.sh  [--abi ...]
scripts/native/build-libsmb2.sh  [--abi ...]
scripts/native/build-ffmpeg.sh   [--abi ...]
scripts/native/verify-elf.sh     [--abi ...]
```

脚本默认工作目录 `entry/src/main/cpp/thirdparty/_work`（可用 `HYP_WORK_DIR` 覆盖），下载源码到 `_work/downloads` 并校验 SHA256；输出到 `entry/src/main/cpp/thirdparty/<abi>/{include,lib}`。日志写入 `docs/evidence/s1-native/logs/`。

> 本次 S1 按组件脚本逐个执行（OpenSSL → libcurl → libsmb2 → FFmpeg → verify），**未单独端到端重跑 `build-all.sh`**；`build-all.sh` 只是同一顺序的封装。FFmpeg 两 ABI 在首次构建后修正了 `$ORIGIN` 双重展开问题并重链（脚本已修正），详见 §8 #10。

> 收口清理：`thirdparty/_work` 已清空并加入 `.gitignore`；四个固定源码 tarball 保留在 `thirdparty/sources/`，`fetch_verified` 在下载前优先校验并复用这些本地 tarball。`verify-elf.sh` 现从 `<abi>/build-info/ffmpeg/` 读取 `config.h/config.mak/config.log`，不再依赖 `_work/src`。

## 5. configure / CMake 参数

### 5.1 FFmpeg base（两 ABI 相同，仅 arch/cpu 不同）

```text
--target-os=linux --host-os=linux --arch={aarch64|x86_64} --cpu={armv8-a|x86-64}
--enable-cross-compile --enable-pic --enable-shared --disable-static
--disable-gpl --disable-nonfree --disable-autodetect --disable-network
--disable-everything --enable-zlib
--enable-demuxer=mov,matroska,avi,asf,flv,mpegps,mpegts,sup,vobsub,ogg,wav,flac,mp3,aac
--enable-parser=h264,hevc,mpeg4video,mpegvideo,aac,ac3,dca,flac,opus,vorbis,mpegaudio
--enable-bsf=h264_mp4toannexb,hevc_mp4toannexb,aac_adtstoasc
--enable-decoder=h264,hevc,mpeg4,mpeg2video,vc1,wmv3,rv40,aac,ac3,eac3,dca,flac,opus,vorbis,mp3,pcm_s16le,pcm_s24le,pcm_s32le,pcm_f32le,pcm_alaw,pcm_mulaw,pgssub,dvdsub
--enable-protocol=file,pipe
--disable-programs --disable-doc --disable-debug --disable-avdevice --disable-avfilter
--disable-hardcoded-tables
--cc=scripts/native/toolchain/ohos-clang-{arm64|x86_64}.sh
--ar/--ranlib/--strip = scripts/native/toolchain/ohos-{ar,ranlib,strip}.sh
--extra-cflags="-O2 -fPIC -ffunction-sections -fdata-sections"
--extra-ldflags="-fuse-ld=lld --rtlib=compiler-rt -Wl,--gc-sections -Wl,-z,relro,-z,now -Wl,-z,max-page-size=16384 -Wl,-z,common-page-size=16384 -Wl,--enable-new-dtags -Wl,--exclude-libs,ALL"
```

configure 后向 `ffbuild/config.mak` 追加 `LDFLAGS += -Wl,-rpath,'$$$$ORIGIN'`。FFmpeg 链接规则经两层 `$(call ...)` 展开：四个美元在两次 make 展开后变成一个字面 `$`，单引号再阻止 shell 展开，最终 RUNPATH 为 `$ORIGIN`；loader 支持性未验证。

- 未启用 `--enable-gpl` / `--enable-nonfree` / `--enable-version3`。
- 未启用任何外部 GPL 库（x264/x265/vidstab/frei0r 等）。
- `--disable-network` + 仅 `file,pipe` 协议；SMB 走 libsmb2 + 自定义 AVIO。
- 未把 OHCodec 注册进 FFmpeg；硬解路径不在 S1。
- 汇编：x86_64 实测 `HAVE_X86ASM 1`（nasm 3.02；configure 行 `x86 assembler nasm`）；arm64 实测 `HAVE_NEON 1`。未回退 `--disable-asm`。

### 5.2 OpenSSL

```text
./Configure linux-aarch64|linux-x86_64
  --prefix=<abi>/openssl --openssldir=<abi>/openssl/ssl
  no-shared no-tests no-apps no-docs no-afalgeng
  -fPIC -O2 -ffunction-sections -fdata-sections
CC=<ohos-clang wrapper> AR/RANLIB/NM=<no-space wrappers> MAKE=/usr/bin/make
```

### 5.3 libcurl

```text
CMake + OHOS toolchain; OHOS_ARCH=<abi>; OHOS_STL=c++_shared; OHOS_COMPATIBLE_SDK_VERSION=20
BUILD_SHARED_LIBS=ON; BUILD_STATIC_LIBS=OFF; BUILD_CURL_EXE=OFF; BUILD_TESTING=OFF
CURL_USE_OPENSSL=ON; OPENSSL_USE_STATIC_LIBS=TRUE
CURL_USE_LIBPSL=OFF; CURL_USE_LIBSSH2=OFF; USE_NGHTTP2=OFF; USE_NGTCP2=OFF; USE_QUICHE=OFF; USE_MSH3=OFF; ENABLE_ARES=OFF
CURL_ZLIB=OFF; CURL_BROTLI=OFF; CURL_ZSTD=OFF
CURL_DISABLE_NETRC=ON; CURL_DISABLE_FTP/FILE/LDAP/LDAPS/TELNET/TFTP/MQTT/WEBSOCKETS/RTSP/DICT/GOPHER/IMAP/POP3/SMTP=ON
CMAKE_SHARED_LINKER_FLAGS=<common ldflags>; CMAKE_INSTALL_RPATH=$ORIGIN
```

### 5.4 libsmb2

```text
CMake + OHOS toolchain; BUILD_SHARED_LIBS=ON; ENABLE_EXAMPLES=OFF
ENABLE_LIBKRB5=OFF; ENABLE_GSSAPI=OFF
CMAKE_SHARED_LINKER_FLAGS=<common ldflags>; CMAKE_INSTALL_RPATH=$ORIGIN
```

该 commit 的 CMakeLists 没有 `ENABLE_OPENSSL` 选项；6.3 使用自带 AES/CCM 实现，不依赖 OpenSSL。

## 6. 产物、ABI、SONAME、LOAD align

> 以下数据来自 `llvm-readelf`/`sha256sum` 实际产物；完整清单见
> `entry/src/main/cpp/thirdparty/<abi>/ARTIFACTS.sha256`（`sha256sum -c` 兼容）与 `ARTIFACTS.sizes.txt`。

### 6.1 关键产物

所有大小为 `stat -c %s` 的实际字节数；SHA256 与 `ARTIFACTS.sha256` 一致。`<abi>/lib` 中同时保留 SONAME 实体文件与带完整版本号的文件（两者内容相同；MSYS2/CMake 的符号链接被物化为副本），HAP 只需打包 SONAME 文件。

**arm64-v8a**

| 文件 | 大小 (bytes) | SHA256 |
|---|---:|---|
| `lib/libavcodec.so.63` | 3,760,304 | `a815889f964b6b9fe44a039cd08bd00b4015b7a949000bbe578f3c5370e45820` |
| `lib/libavformat.so.63` | 600,288 | `d901737c3c3175729ca239b8fec33594313856cc82a34291116727dc9a6588a1` |
| `lib/libavutil.so.61` | 685,176 | `3321f76b7e97ddd60ea61a8139d8a4226794d766692b866525eec02540401208` |
| `lib/libswresample.so.7` | 92,056 | `6e82b13f93c4c54c32d39e483cb1afc8bbe2fad30ebe63558447d2f4d38e3356` |
| `lib/libswscale.so.10` | 1,025,248 | `37f371b667cd75d79f5e8f0435bd296cc558b9635485111342089ffce7c0dbaf` |
| `lib/libcurl.so.4` | 6,138,872 | `54a4cf3bbd2e82263104ffd0a7e3e5f59870a042ab4fac348e166a0a04396764` |
| `lib/libsmb2.so.1` | 331,912 | `86b1362f042caadd89a746ca388c08673258dc727b7e2bdbae26802423ee9d11` |
| `openssl/lib/libcrypto.a` | 12,555,526 | `1430170a4bec406856bc4d975d3199b9aec83d239e89bc4f4d5b335b4aa0b6f9` |
| `openssl/lib/libssl.a` | 2,207,306 | `01b846cc40fadb4cc31a550c19ee1f2f6ffea202f4a6424d7bfb49cb86bdc7d7` |

**x86_64**

| 文件 | 大小 (bytes) | SHA256 |
|---|---:|---|
| `lib/libavcodec.so.63` | 5,003,368 | `47d51b6d540d664954da5de3e63dea5d47a0a2c580260646571d6bf1aa26ee61` |
| `lib/libavformat.so.63` | 630,024 | `8e91ebfd0cb172466c8b2917afffce78266852834a2b6866a2fbd7599e20203b` |
| `lib/libavutil.so.61` | 836,992 | `0172b5e23e54625f803af9ae151a0769f18be0dcd193d667157920155bb97001` |
| `lib/libswresample.so.7` | 135,656 | `1e970938a61b34dacb83864c1adb24f1b39267238cb5f6ff0923c1cd0d166902` |
| `lib/libswscale.so.10` | 1,636,328 | `2f67c568bf2b89dfa99a88d7a3c30173ba00fb8002c54a74abb051af70dbf61f` |
| `lib/libcurl.so.4` | 6,237,176 | `863520986adc3a50c0a81c09eb44cc327bf82b016f942fb9a38bca44b20e037a` |
| `lib/libsmb2.so.1` | 320,648 | `908f141fbdced382c3a507e11d6ad77e3ca24f3a50f2d322b2ab37f5430b5bc1` |
| `openssl/lib/libcrypto.a` | 12,513,540 | `9947de238a3bf5c51602ca9264d0e8c4b81dca182e42e57464f3194161e32a35` |
| `openssl/lib/libssl.a` | 2,193,794 | `05c09f3628bcd12690d559a87957fe8c914406c2996f725c3b28250a72d4c6fd` |

> OpenSSL 构建会生成可选的 `openssl/lib/ossl-modules/legacy.so`（无 SONAME、LOAD align 0x1000）。该文件不属于 TLS/curl 运行依赖，已从安装树移除，**不进入 `ARTIFACTS.sha256`**；`verify-elf.sh` 会扫描 `ossl-modules`，若其重新出现且不满足 SONAME/16KB 则报 FAIL。

### 6.2 SONAME / NEEDED / RUNPATH 规则

- 每个自建 `.so` 必须有 `SONAME`；HAP 放实体 SONAME 文件。
- MSYS2/CMake 可能把符号链接实现为链接或副本；构建脚本会：
  1. 把 SONAME 符号链接（`libfoo.so.N`）物化为真实文件；
  2. 删除与 versioned 文件同字节的 linker-only `libfoo.so`。
- 因此 `libfoo.so.N` 在最终目录中不是悬空链接；`libfoo.so` 可能不存在（链接期使用完整路径或 SONAME 文件）。
- libcurl/libsmb2 因 CMake 工具链 `OHOS_COMPATIBLE_SDK_VERSION=20` 带 `libdeviceinfo_ndk.z.so` NEEDED；FFmpeg 无此依赖。两者都只依赖平台库，未混入宿主库。

### 6.3 LOAD align

脚本对 FFmpeg/curl/libsmb2 均传 `-Wl,-z,max-page-size=16384 -Wl,-z,common-page-size=16384`。`llvm-readelf -lW` 实测（全部 LOAD 段）：

| ABI | 库 | LOAD Align | 16KB |
|---|---|---|---|
| arm64-v8a | FFmpeg 5 库 / libcurl / libsmb2 | 全部 `0x4000` | YES |
| x86_64 | FFmpeg 5 库 / libcurl / libsmb2 | 全部 `0x4000` | YES |

RUNPATH 实测（`llvm-readelf -d`）：FFmpeg 5 库、libcurl、libsmb2 均为 `$ORIGIN`（arm64 + x86_64）。`$ORIGIN` 在 OHOS loader 的实际解析仍未验证，见 §9。

`verify-elf.sh` 对主库额外断言：

```text
MAIN_SONAME_arm64-v8a: PASS (14/14 have SONAME)
MAIN_RUNPATH_arm64-v8a: PASS (14/14 RUNPATH=$ORIGIN)
MAIN_SONAME_x86_64: PASS (14/14 have SONAME)
MAIN_RUNPATH_x86_64: PASS (14/14 RUNPATH=$ORIGIN)
OSSL_MODULES_arm64-v8a: PASS (not shipped; ossl-modules absent)
OSSL_MODULES_x86_64: PASS (not shipped; ossl-modules absent)
```

`ARTIFACTS.sha256` 排除 `openssl/lib/ossl-modules/*`；若该目录重新出现，verify 会逐文件扫描 SONAME/16KB 并报 FAIL。

> 16KB 仅为“构建尝试 + readelf 证据”；未在 16KB 页设备上运行，未宣称 SDK 平台库已适配。

## 7. LGPL / 禁网 / GPL 证据

### 7.1 FFmpeg 配置

两 ABI 的 `build-info/ffmpeg/config.h` 实测：

```text
#define CONFIG_GPL 0
#define CONFIG_NONFREE 0
#define CONFIG_NETWORK 0
```

`config.mak` 的 `FFMPEG_CONFIGURATION` 含 `--disable-gpl --disable-nonfree --disable-network --disable-everything --enable-protocol=file,pipe`；configure 输出：

```text
License: LGPL version 2.1 or later
```

两 ABI 的完整 `config.h`、`config_components.h`、`config.log`、`config.mak` 已复制到：

- `entry/src/main/cpp/thirdparty/arm64-v8a/build-info/ffmpeg/{config.h,config_components.h,config.log,config.mak}`
- `entry/src/main/cpp/thirdparty/x86_64/build-info/ffmpeg/{config.h,config_components.h,config.log,config.mak}`

### 7.2 链接面

- FFmpeg 以 `--enable-shared --disable-static` 构建，产物是 5 个动态 `.so`；未静态链入 NAPI/应用。
- FFmpeg 产物 `NEEDED` 仅：内部 `libav*`、`libc.so`、`libz.so`；**无 `libssl.so` / `libcrypto.so`**（`FFMPEG_TLS_DEP_*: PASS`）。
- `llvm-nm -D` 扫描 `libav*` 未发现 `x264_*` / `x265_*` / `libvidstab` / `frei0r` 符号（`elf-<abi>.txt` 中 `(none)`）。
- libsmb2 为动态 `.so`（LGPL）；libcurl 为动态 `.so`，静态链入 OpenSSL 3.5.9（Apache-2.0），OpenSSL 不进入 FFmpeg。两 ABI 的 `curl_config.h` 实测 `USE_OPENSSL 1`，且 FILE/FTP/LDAP/LDAPS/MQTT/NETRC/RTSP/SMTP/WEBSOCKETS/TELNET/TFTP 均 `#define ... 1`（禁用）；保留 HTTP/HTTPS。副本位于 `<abi>/build-info/curl/curl_config.h`。

### 7.3 材料

- 源码：`entry/src/main/cpp/thirdparty/sources/` 下保留四个固定 tarball：`ffmpeg-9.0.2.tar.xz`、`libsmb2-6.3-5e75eeb….tar.gz`、`curl-8.23.0.tar.xz`、`openssl-3.5.9.tar.gz`（SHA256 见 §3）。
- 许可证全文：`entry/src/main/cpp/thirdparty/licenses/{ffmpeg,libsmb2,libcurl,openssl}/`；libsmb2 目录同时保留 `COPYING` 摘要与从源码 tarball 提取的 `LICENCE-LGPL-2.1.txt` 全文（26,530 bytes）。
- 构建脚本：`scripts/native/`（可复现；配置参数记录在 `<abi>/build-info/*.txt`）。
- NOTICE/重链接说明/HAP 内许可页：**未完成**；G-E4 OPEN，本文件不构成合规结论。

## 8. 失败与重试记录

| # | 现象 | 原因 | 处理 |
|---|---|---|---|
| 1 | FFmpeg configure `Unknown option "--disable-postproc"` | FFmpeg 9.0.2 已移除 postproc | 去掉该参数，重新 configure |
| 2 | FFmpeg configure `Unknown parser eac3/dts` | 9.0.2 无 `eac3` parser；DTS parser 名为 `dca` | parser/decoder 改为 `dca`，去掉 `eac3` parser |
| 3 | `chmod: cannot access 'C:Users...'` / `Unable to create and execute files` | 继承 Windows `TMPDIR=C:\...`，configure 的 POSIX shell 丢失反斜杠 | 使用项目内 `_work/tmp` 的 forward-slash 路径作为 `TMPDIR` |
| 4 | OpenSSL `clang: error: unable to make temporary file` / `E:\tmp` 不存在 | native clang.exe 将 `/tmp` 解释为当前盘根目录 | 同上，改用项目内 Windows 风格 TMPDIR |
| 5 | OpenSSL `make[1]: /e/Program: No such file or directory` | SDK 路径含空格；OpenSSL 生成 Makefile 未引用 `$(AR)`/`$(RANLIB)` | 增加 `ohos-ar.sh`/`ohos-ranlib.sh`/`ohos-nm.sh` 无空格 wrapper |
| 6 | MSYS2 `ln -s` 在部分目录退化为副本 | Windows 符号链接权限/实现差异 | 构建后物化 SONAME 文件、删除 linker-only 副本 |
| 7 | GitHub API 限流 / openssl.org TLS EOF | 网络/镜像 | libsmb2 用 commit archive 并校验 SHA；OpenSSL 用 GitHub release 镜像，并与上游 `.sha256` 一致 |
| 8 | pacman 首次下载镜像超时 | 镜像慢 | 重试后完成；记录宿主依赖版本 |
| 9 | Git Bash → MSYS2 任意环境变量不传递 | Cygwin/MSYS2 运行时边界 | 脚本支持 `--abi/--jobs` 参数；关键变量在 MSYS2 内设置 |
| 10 | FFmpeg `RUNPATH` 变成 `RIGIN` | FFmpeg 链接宏 `$(call LINK,$(call ...))` 双重展开，`$ORIGIN` 的 `$O` 被吃 | 改为 `'$$$$ORIGIN'`（两次 make 展开后为 `'$ORIGIN'`），对两 ABI 删除旧 `.so` 后 `make` 重链；readelf 复核为 `$ORIGIN` |
| 11 | OpenSSL x86_64 装到 `lib64`，脚本按 `lib` 失败 | `linux-x86_64` 默认 libdir=lib64 | Configure 增加 `--libdir=lib`；用已编译对象重跑装机 |
| 12 | OpenSSL x86_64 重装头文件 `Permission denied` | libcurl 构建同时读取 `openssl/evp.h`，Windows 文件共享冲突 | 等 libcurl 结束后单独 `make install_sw`；日志 `openssl-x86_64-install-retry.log` |
| 13 | libsmb2 SONAME 为符号链接/CMake 安装副本 | MSYS2/Windows 符号链接差异 | `materialize_sonames` 把 `libsmb2.so.1` 物化为实体文件，删除 `libsmb2.so` linker 副本 |
| 14 | review 发现 `build-info/ffmpeg/config.h` 缺失 | 首次只复制了 config.log/config.mak | 两 ABI 复制 `config.h`、`config_components.h`；verify 优先读 build-info，源码树仅作回退 |
| 15 | `ossl-modules/legacy.so` 无 SONAME、LOAD align 0x1000，却进入 ARTIFACTS | OpenSSL 默认构建可选 legacy provider | 从安装树移除；`build-openssl.sh` 装机后删除；`verify-elf.sh` 扫描 ossl-modules 并从 inventory 排除 |

## 9. 剩余风险与未关闭门禁

1. **G-E2 OPEN**：libsmb2 6.3 对 CVE-2025-57632 的覆盖未验证；无上游 diff/PoC/ASan/UBSan fuzz。SMB 业务保持禁用。
2. **G-E3 OPEN**：FFmpeg base 已 `--disable-network`，net 变体未构建；RTSP/RTMP CVE 与重定向/超时/fuzz 证据缺失。
3. **G-E4 OPEN**：HAP 签名 vs LGPL 重链接未闭环；NOTICE/源码获取/对象文件/重链接说明未完成。本文件不是法务结论。
4. **FFmpeg 9.0.2 vs ARCH pin 8.1.3**：需重跑 ABI/行为/CVE/许可证复核；不得把 8.1.3 的结论直接套到 9.0.2。
5. **16KB**：自建 C 库实测见 §6；SDK 自带 `libc++_shared.so` 之前实测 LOAD align 为 0x1000。若后续 NAPI 使用 `c++_shared`，16KB 设备上仍有风险；本 S1 不宣称已适配。
6. **`$ORIGIN`**：产物 RUNPATH 已实测为 `$ORIGIN`，但 OHOS loader 是否真正解析 `$ORIGIN` 未验证；后续 NAPI 仍需保留绝对路径 `dlopen` 兜底。FFmpeg 的最终 `.so` 是在修正 make 双重展开后重链的（脚本已修正；build 日志为原始编译日志，重链未单独存档）。
7. **libdeviceinfo 依赖**：CMake 工具链在 `OHOS_COMPATIBLE_SDK_VERSION=20` 下给 curl/smb2 加 `libdeviceinfo_ndk.z.so` NEEDED；属于平台库，需在目标系统验证。
8. **无 CVE 扫描**：未运行 grype/osv-scanner/cve-bin-tool；SBOM 草稿不构成“无高危 CVE”结论。
9. **无运行时验证**：未在模拟器/真机 `dlopen` 或播放；D 证据缺失。
10. **libsmb2 版本号差异**：tag 6.3 的 CMake `project(... VERSION 6.1.0)`，产物 SONAME `libsmb2.so.1`；SBOM 已同时记录 tag、commit、CMake VERSION、SONAME，不按 tag 推断 ABI。
11. **zlib 许可证文本**：SDK sysroot 未附独立 LICENSE；需在对外分发前补齐。
12. **curl 静态 OpenSSL**：OpenSSL 不是独立可替换 `.so`；Apache-2.0 义务与 NOTICE 需在 HAP 合规材料中覆盖。

## 10. Reviewer 验证建议

1. **哈希**：`cd entry/src/main/cpp/thirdparty/arm64-v8a && sha256sum -c ARTIFACTS.sha256`；对 x86_64 重复。
2. **ABI**：`llvm-readelf -h libavcodec.so.* libcurl.so.* libsmb2.so.*`，确认 Machine 为 `AArch64` / `Advanced Micro Devices X86-64`。
3. **SONAME/NEEDED**：`llvm-readelf -d`，确认 SONAME 存在、NEEDED 仅平台库（libc.so / libz.so / libdeviceinfo_ndk.z.so），FFmpeg 无 `libssl`/`libcrypto`。
4. **16KB**：`llvm-readelf -lW <so> | grep '^  LOAD'`，确认 Align 实际值（不要把 0x4000 推导到设备）。
5. **LGPL/禁网**：检查 `entry/src/main/cpp/thirdparty/<abi>/build-info/ffmpeg/config.h` 中 `CONFIG_GPL=0`、`CONFIG_NONFREE=0`、`CONFIG_NETWORK=0`；检查同目录 `config.mak` 的 `FFMPEG_CONFIGURATION` 与 `config.log` 的 `License:`；`llvm-nm -D` 无 `x264_*`/`x265_*`。
6. **重跑**：在干净 MSYS2 按 §2 安装依赖，执行 `C:/tools/msys64/usr/bin/bash.exe scripts/native/build-all.sh --jobs 8`，核对日志与哈希；注意首次需联网下载源码。
7. **门禁**：确认 G-E2/G-E3/G-E4 仍为 OPEN；不要因本文件通过而关闭门禁。
