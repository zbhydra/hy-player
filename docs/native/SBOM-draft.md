# HyPlayer Native SBOM 草稿

> 2026-11-23
>
> 前五节登记仓库保存的原生构建材料。[§6 调试包清单](#6-b28ab668-签名调试包清单)记录实际入包文件。发行 SBOM、CVE 扫描、NOTICE 和合规结论待验。[门禁台账](../GATES.md)

原始 S1 构建记录见 [S1 Native 构建](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/S1-native-build.md)。

## 1. 组件清单

| 组件 | 版本 / pin | 许可证 | 来源（SHA256 校验） | 链接方式 | 本仓库产物 |
|---|---|---|---|---|---|
| FFmpeg | 9.0.2 | LGPL-2.1-or-later（`--disable-gpl --disable-nonfree`） | `https://ffmpeg.org/releases/ffmpeg-9.0.2.tar.xz`；SHA256 `8c3850283eb25fa026482078a04051e0be17347b09ef81a0849bec15a96e002e` | 动态 `.so`（5 个库） | `<abi>/lib/libav*.so.*` |
| libsmb2 | 7.0.0（tag `libsmb2-7.0.0`，CMake 7.0.0），commit `62a861a043fadb69ee375464efb17e94099f8f76` | LGPL-2.1-or-later | SHA256 `b5a55dd1597f1de81f927015cf4cb865fe58ea48d80a0a6006f74c94eb915e29` [上游源码包](https://github.com/sahlberg/libsmb2/archive/62a861a043fadb69ee375464efb17e94099f8f76.tar.gz) | 共享库，当前 HAP 未打包 | `<abi>/lib/libsmb2.so.7`（SONAME）与 `libsmb2.so.7.0.0`（完整版本） |
| libcurl | 8.23.0 | curl license（MIT-style） | `https://curl.se/download/curl-8.23.0.tar.xz`；SHA256 `8dadd7d2536a314f982ad05a651b713f426bf7d02cc2c76cffb9796f2218e6c5` | 动态 `.so`；静态链入 OpenSSL | `<abi>/lib/libcurl.so.*` |
| OpenSSL | 3.5.9（3.5.x LTS） | Apache-2.0 | `https://github.com/openssl/openssl/releases/download/openssl-3.5.9/openssl-3.5.9.tar.gz`；SHA256 `603f5602e2eef00d77fbd429d34dcd5822bb301757a1bc9cdb24c670f1eb859a` | 静态 `.a`（仅 libcurl 使用） | `<abi>/openssl/lib/libcrypto.a`、`libssl.a` |
| zlib | 1.3.1（SDK sysroot） | zlib License | DevEco SDK 26.0.0.105 `native/sysroot`；平台库，不单独构建 | FFmpeg `--enable-zlib`；平台 `libz.so` | 不复制 |
| LLVM libc++ | 15.0.4（SDK 自带） | Apache-2.0 WITH LLVM-exception | DevEco SDK `native/llvm/lib/<target>/c++/libc++_shared.so` | 本 S1 仅有 C 库；NAPI/包装库后续使用 | 不复制（HAP 由 hvigor 打包） |
| musl libc | SDK sysroot | MIT | DevEco SDK `native/sysroot` | 平台 | 不复制 |
| compiler-rt / libunwind | SDK LLVM 15.0.4 | Apache-2.0 WITH LLVM-exception | DevEco SDK `native/llvm/lib/<target>` | 工具链默认静态运行库 | 不复制 |

许可证全文副本位于 `entry/src/main/cpp/thirdparty/licenses/`：
`ffmpeg/`（COPYING.LGPLv2.1、COPYING.LGPLv3、LICENSE.md）、`libsmb2/`（COPYING 摘要 + 从源码 tarball 提取的 `LICENCE-LGPL-2.1.txt` 全文）、`libcurl/COPYING`、`openssl/LICENSE.txt`。
zlib 的许可证以 SDK sysroot 头文件与上游 zlib 许可为准；SDK 未附带单独 license 文件（风险见 §5）。

## 2. 构建配置摘要

### FFmpeg（base，两 ABI）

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
--cc=<scripts/native/toolchain/ohos-clang-{arm64|x86_64}.sh>
--ar=<SDK>/llvm/bin/llvm-ar.exe --ranlib=<SDK>/llvm/bin/llvm-ranlib.exe --strip=<SDK>/llvm/bin/llvm-strip.exe
```

- 未启用 `--enable-gpl` / `--enable-nonfree` / `--enable-version3`；未启用任何 GPL 外部库/滤镜。
- `--disable-network` 保留 `file,pipe` 协议。SMB 接入方案使用 libsmb2 与自定义 AVIO。
- 未注册 OHCodec；硬解路径不在本 S1 范围。
- `--disable-hardcoded-tables` 为构建选择（避免宿主表生成工具依赖），记录于 configure 日志。
- 链接 flags 由脚本追加：16KB 尝试 `-Wl,-z,max-page-size=16384 -Wl,-z,common-page-size=16384`、`-Wl,-rpath,'$ORIGIN'`、`-Wl,--enable-new-dtags`、`--gc-sections`、`--exclude-libs,ALL`。实际 LOAD align 以 `llvm-readelf` 输出为准。

### OpenSSL（静态）

```text
./Configure linux-aarch64|linux-x86_64
  --prefix=<abi>/openssl --openssldir=<abi>/openssl/ssl --libdir=lib
  no-shared no-tests no-apps no-docs no-afalgeng
  -fPIC -O2 -ffunction-sections -fdata-sections
CC=<ohos-clang wrapper> AR=<ohos-ar wrapper> RANLIB=<ohos-ranlib wrapper>
```

### libcurl（共享，HTTP/HTTPS）

```text
CMake + OHOS toolchain; OHOS_ARCH=<abi>; OHOS_STL=c++_shared; OHOS_COMPATIBLE_SDK_VERSION=20
BUILD_SHARED_LIBS=ON; BUILD_STATIC_LIBS=OFF; BUILD_CURL_EXE=OFF; BUILD_TESTING=OFF
CURL_USE_OPENSSL=ON; OPENSSL_USE_STATIC_LIBS=TRUE
CURL_USE_LIBPSL=OFF; CURL_USE_LIBSSH2=OFF; USE_NGHTTP2=OFF; ENABLE_ARES=OFF
CURL_ZLIB=OFF; CURL_BROTLI=OFF; CURL_ZSTD=OFF
CURL_DISABLE_NETRC/FTP/FILE/LDAP/LDAPS/TELNET/TFTP/MQTT/WEBSOCKETS/RTSP/DICT/GOPHER/IMAP/POP3/SMTP=ON
shared linker flags: 16KB 尝试 + $ORIGIN + --gc-sections + --exclude-libs,ALL
```

- 保留 HTTP/HTTPS、Range、Basic/Digest/Bearer（WebDAV 用途）；不保留 FTP/SFTP/LDAP/邮件等。
- TLS 仅 libcurl 使用；FFmpeg base 不链 OpenSSL（由 ELF NEEDED 检查）。

### libsmb2（共享）

```text
CMake + OHOS toolchain; BUILD_SHARED_LIBS=ON; ENABLE_EXAMPLES=OFF; ENABLE_UTILS=OFF
ENABLE_LIBKRB5=OFF; ENABLE_GSSAPI=OFF; ENABLE_LIBDCERPC=OFF; ENABLE_OPENSSL=OFF
shared linker flags: 16 KiB + $ORIGIN + --gc-sections + --exclude-libs,ALL
```

- 2026-11-22 的 K-38 包内核对中，两种 ABI 均只打包 `libcapability.so`。SMB 入口保持禁用，等待 G-E2 验收。 [双 ABI 与 HAP 证据](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/K38-libsmb2-20261122.md)
- libsmb2 使用库内的签名与加密实现。基础库按锁定头文件和 SONAME 核对。N-09 的会话策略补丁用于独立目标。[源码版本、提交和散列](../../scripts/native/common.sh) · [N-09 独立目标](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/N09-SMB-transport-20261122.md)
- 双 ABI 未签名 Release 候选 `f5967583` 的 12 个包内 ELF 及其 `DT_NEEDED` 均无 libsmb2。主树网络页显示 SMB 不可用，普通媒体 URL 解析器接受 HTTP(S)。正式接入、真实 NAS 与安全验收仍待 G-E2。[候选包核对](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/artifacts/ge4-ffmpeg-forward-main-release-20261125/package-proof.json) · [网络界面](../../entry/src/main/ets/features/network/NetworkView.ets) · [媒体 URL 解析](../../entry/src/main/ets/engine/MediaSourceResolver.ets)

## 3. 产物与哈希

每个 ABI 的完整文件清单、大小、SHA256 见：

- `entry/src/main/cpp/thirdparty/arm64-v8a/ARTIFACTS.sha256`
- `entry/src/main/cpp/thirdparty/x86_64/ARTIFACTS.sha256`

实际 SONAME（两 ABI 相同，ELF Machine 分别为 AArch64 / x86-64）：

| 组件 | SONAME |
|---|---|
| FFmpeg | `libavcodec.so.63`、`libavformat.so.63`、`libavutil.so.61`、`libswresample.so.7`、`libswscale.so.10` |
| libcurl | `libcurl.so.4` |
| libsmb2 | `libsmb2.so.7` |

`llvm-readelf -lW` 实测全部自建 `.so` 的 LOAD Align 为 `0x4000`（16KB 尝试）；RUNPATH 为 `$ORIGIN`。未在 16KB 设备上运行。

`ARTIFACTS.sha256` 只覆盖主库与静态 OpenSSL 归档，不包含 `openssl/lib/ossl-modules/legacy.so`（无 SONAME、0x1000 对齐，不是 TLS/curl 运行依赖，已从安装树移除）。

构建记录（版本、源码 SHA256、configure/CMake 参数、SDK/clang）见：

- `entry/src/main/cpp/thirdparty/<abi>/build-info/*.txt`

## 4. LGPL 材料登记（草稿）

| 材料 | 位置 | 状态 |
|---|---|---|
| FFmpeg 源码 tarball + SHA256 | `entry/src/main/cpp/thirdparty/sources/ffmpeg-9.0.2.tar.xz` | 保留 |
| libsmb2 源码 tarball + commit + SHA256 | `entry/src/main/cpp/thirdparty/sources/libsmb2-7.0.0-62a861a043fadb69ee375464efb17e94099f8f76.tar.gz` | 保留 |
| libcurl 源码 tarball + SHA256 | `entry/src/main/cpp/thirdparty/sources/curl-8.23.0.tar.xz` | 保留 |
| OpenSSL 源码 tarball + SHA256 | `entry/src/main/cpp/thirdparty/sources/openssl-3.5.9.tar.gz` | 保留 |
| FFmpeg configure 行 / config.h / config_components.h / config.log / config.mak | `entry/src/main/cpp/thirdparty/<abi>/build-info/ffmpeg/` | 保留（每 ABI） |
| 构建脚本（可复现） | `scripts/native/build-ffmpeg.sh`、`build-openssl.sh`、`build-libcurl.sh`、`build-libsmb2.sh`、`build-all.sh`、`toolchain/` | 保留 |
| 许可证全文 | `entry/src/main/cpp/thirdparty/licenses/` | 保留 |
| NOTICE / 源码获取说明 / 重链接说明 | 尚未形成最终版本 | **未完成；G-E4 OPEN** |
| 设置页的开源许可 | [组件摘要](../../entry/src/main/ets/features/settings/SettingsCatalog.ets) | 设置页展示组件和许可版本，许可证全文随源码仓库提供 |

## 5. 未完成项与风险（不得写成已合规）

1. **G-E2 OPEN**。已核对 CVE-2025-57632 的上游修复与 7.0.0 来源，双 ABI 链接通过。安全和真机验收待完成，SMB 入口保持禁用。 [修复与验证记录](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/K38-libsmb2-20261122.md)
2. **G-E3 OPEN**。B28 调试包已核对 FFmpeg 的公告版本区间和实际编译范围。M2 只构建 base。net 变体的版本、重定向、超时和模糊测试仍待验。[公告适用性核对](#ffmpeg-公告适用性核对)
3. **G-E4 OPEN**：HAP 签名 vs LGPL 重链接未闭环；本文件不构成法务结论；最终 NOTICE、源码获取方式、对象文件/静态库/重链接说明未完成。
4. **发行 CVE 扫描待完成**。本地已记录 B28 调试包中三项 FFmpeg 公告的适用性。[公告适用性核对](#ffmpeg-公告适用性核对)
5. **SBOM**。调试包已生成绑定二进制散列的 CycloneDX 1.6 清单，发行与 CI 待完成。[§6 调试包清单](#6-b28ab668-签名调试包清单)
6. **zlib 许可证文件**：SDK sysroot 未附带独立 zlib LICENSE 文本；需在上架/对外分发前补齐。
7. **16KB 页**：脚本已加 16KB 链接参数；实际 LOAD align 以 [S1-native-build.md](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/S1-native-build.md) 的 readelf 记录为准，不假设 SDK 平台库已适配。
8. **FFmpeg 版本**。B28 调试包与 f5967583 未签名 Release 候选均核对为同一源码 pin 的禁网 base。正式发行包的完整 SBOM 与许可复核待完成。[源码版本与散列](../../scripts/native/common.sh) · [双 ABI 未签名 Release 候选](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/GE4-FFmpeg-forward-main-release-20261125.md)
9. **libsmb2 构建记录**。每个 ABI 的 `build-info/libsmb2.txt` 记录上游 tag、commit、CMake 版本和实际 SONAME。 [构建脚本](../../scripts/native/build-libsmb2.sh)
10. **OpenSSL legacy provider**：构建会生成 `ossl-modules/legacy.so`，但无 SONAME/默认页对齐，已从安装树移除且不进入 `ARTIFACTS.sha256`；TLS/curl 不需要该模块。

## 6. b28ab668 签名调试包清单

两份 CycloneDX 1.6 清单对应同一个 SDK 验签的 Debug HAP `b28ab668`。打包收据、签名回执和 2,062 项输入清单均有固定散列。签名前的 36 个归档成员逐字节一致，签名包新增 `.pages.info`。[arm64-v8a 清单](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/artifacts/x11-native-sbom-b28ab668/SBOM-arm64-v8a.cdx.json) · [x86_64 清单](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/artifacts/x11-native-sbom-b28ab668/SBOM-x86_64.cdx.json) · [构建与来源](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/artifacts/x11-native-sbom-b28ab668/native-provenance.json)

HAP 的每个 ABI 有 6 项原生文件，共 12 项。每个 ABI 的 4 个 FFmpeg 9.0.2 base 动态库为 `libavcodec.so.63`、`libavformat.so.63`、`libavutil.so.61`、`libswresample.so.7`。其 `LGPL-2.1-or-later` 许可文件与锁定源码归档逐字节相同。另外两项为应用的 `libcapability.so` 和 `libsubtitlepgs.so`，应用代码的许可记录待补。ELF 动态引用还指向 7 个包外系统库，设备上的实际版本待核对。[文件、ELF 引用与许可散列](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/artifacts/x11-native-sbom-b28ab668/native-provenance.json)

应用库的固定构建配置选择 `c++_static`。清单关联了 SDK LLVM NOTICE 散列和应用 ELF 的 GNU Build ID。逐个静态归档成员的来源与许可、发行扫描与清单、最终 NOTICE、用户重打包材料、arm64 真机和正式 CI 仍待验，G-E4 保持 OPEN。[重链接技术验证](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/GE4-HAP-relink-20261123.md) · [门禁台账](../GATES.md)

### 本地复核

从仓库根目录运行。脚本需要锁定的签名前后 HAP、源与打包收据以及同版 SDK。原始 HAP 和构建收据仍位于 `inputs.json` 指定的工作目录。归档的审查文件与原散列清单按字节保留，以下命令使用稳定归档路径。[锁定输入](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/artifacts/x11-native-sbom-b28ab668/inputs.json) · [SHA-256 清单](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/artifacts/x11-native-sbom-b28ab668/SHA256SUMS)

```powershell
$x11Report = 'docs/evidence/artifacts/x11-native-sbom-b28ab668'
$x11Sdk = 'E:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony'
python -X utf8 -B "$x11Report/native_sbom.py" --sdk-native "$x11Sdk/native" --output "$x11Report" --check
node "$x11Report/validate-cdx.cjs" "$x11Sdk/ets/build-tools/ets-loader"
```

两个命令均返回 0。Python 重新计算的清单与来源 JSON 逐字节一致，Node 校验了两种 ABI 的 CycloneDX 1.6 JSON schema 和 ELF 依赖引用。[复核日志](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/artifacts/x11-native-sbom-b28ab668/verification.log)

### FFmpeg 公告适用性核对

2026-11-23 的公开公告核对关联签名调试包 `b28ab668`。两种 ABI 的源码归档、四份配置头和 12 项包内 ELF 均有固定散列。以下配置仅描述该包中的 FFmpeg 9.0.2 base。[包与双 ABI 配置散列](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/artifacts/x11-advisory-applicability-b28ab668/b28-configuration.json) · [公告元数据与原响应散列](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/artifacts/x11-advisory-applicability-b28ab668/checked-public-metadata.json)

| 公告 | 9.0.2 的版本范围 | B28 两种 ABI 的编译范围 |
| --- | --- | --- |
| CVE-2026-107660，mbedTLS | 公布范围为低于 8.1.3，以及 9.0 至低于 9.0.2。9.0.2 位于排除端点。 | `CONFIG_MBEDTLS=0`，`CONFIG_TLS_PROTOCOL=0`。 |
| CVE-2026-107695，HLS | 公布范围为低于 8.1.3。9.0.2 在区间外。 | `CONFIG_HLS_DEMUXER=0`，`CONFIG_HLS_MUXER=0`。 |
| CVE-2026-107696，RTSP | 公布范围包含 9.0.2。 | `CONFIG_NETWORK=0`，RTSP 解封装和封装均关闭。实际 FFmpeg 协议只有 `file` 和 `pipe`。 |

OSV 用 `pkg:generic/ffmpeg@9.0.2` 查询返回空对象。按 CVE-2026-107696 查询则得到包含 `n9.0.2` 的记录。首个修复版本待从上游确认。发行双 ABI 与其他依赖的完整版本核对、CVE 扫描、CI 和合规仍待验，G-E3 保持 OPEN。[查询结果与原响应散列](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/artifacts/x11-advisory-applicability-b28ab668/catalog-lookup.json) · [归档 SHA-256](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/artifacts/x11-advisory-applicability-b28ab668/SHA256SUMS) · [门禁台账](../GATES.md)

2026-11-24 独立复核确认，`f303a4c9` 签名 Debug 与 `2e3b9c66` 未签名 Release 各 12 项原生成员均与 B28 对应包逐字节一致，FFmpeg 9.0.2 base 的公告适用性沿用上文核对，包、库与许可散列可按收据中的仓库相对路径复算，G-E3、G-E4 和 G-T2 的发行核验仍待完成。[原生成员、系统依赖与许可核对](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/artifacts/x11-native-delta-f303a4c9/native-delta.json) · [锁定输入](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/artifacts/x11-native-delta-f303a4c9/inputs.json) · [签名回执](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/artifacts/x11-native-delta-f303a4c9/sign-verification-derived.txt) · [归档 SHA-256](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/artifacts/x11-native-delta-f303a4c9/SHA256SUMS.txt)

## 7. 9edea2a3 S-14 签名探针清单

独立复核通过的 `9edea2a3` 签名探针登记 32 个 HAP 成员、双 ABI 共 10 个 ELF、每种 ABI 的 50 个 libass 公开函数、11 份包内许可与 3 个包外 SDK 动态依赖，两份 CycloneDX 1.6 清单均通过校验，公告处置和发行要求见 G-T2。[依赖归档与复查入口](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/artifacts/gt2-s14-supply-chain-9edea2a3/CHECK.md) · [G-T2 门禁](../GATES.md#2-证据-p1对应里程碑前关闭) · [v3 FreeType 回移复验](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/F3-subtitles.md#s-14-应用探针-freetype-回移复验)

## 8. 31b68a46 未签名 Release 原生清单

2026-11-26，主线 b83c4308 的未签名 Release `31b68a46` 完成双 ABI CycloneDX 1.6 清单和独立复核。12 个包内 ELF 有 44 条实际动态依赖引用。4 个应用库与链接重放逐字节一致，清单追溯了 106 次静态归档成员提取和 16 个直接启动对象引用。两种 ABI 的 FFmpeg 9.0.2 base 库与已审查文件相同，七个跟踪开关均关闭。完整发行扫描、正式签名和设备平台库版本仍待验。[清单与复验说明](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/artifacts/x11-native-sbom-release-31b68a46/README.md) · [独立审查回执](https://github.com/zbhydra/hy-player/blob/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence/artifacts/x11-native-sbom-release-31b68a46/verification.json)
