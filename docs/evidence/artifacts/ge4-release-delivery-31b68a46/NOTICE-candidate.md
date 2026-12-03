# HyPlayer 原生组件公告草案

适用产物为 HyPlayer 1.0.0，包名 `com.hy.player`，未签名 Release HAP SHA-256 为 `31b68a4638dad6d963ce965b5ccf2626d0920438a717c59fdc7e220ab2a192c5`。本草案与该包中的 arm64-v8a 和 x86_64 原生文件对账。[交付材料索引](delivery-index.json)

## FFmpeg 9.0.2

HyPlayer 包含 FFmpeg 项目的 `libavcodec.so.63`、`libavformat.so.63`、`libavutil.so.61` 和 `libswresample.so.7` 动态库。两种 ABI 的这四个库均带有 LGPL 2.1 或更高版本标识，供库配置使用共享库，并关闭 GPL、nonfree、version3 和 FFmpeg 网络支持。对应源码为 FFmpeg 9.0.2，源码包 SHA-256 为 `8c3850283eb25fa026482078a04051e0be17347b09ef81a0849bec15a96e002e`。源码内的三份许可文本与下列仓库副本逐字节一致。[源码包](../../../../entry/src/main/cpp/thirdparty/sources/ffmpeg-9.0.2.tar.xz) · [项目许可说明](../../../../entry/src/main/cpp/thirdparty/licenses/ffmpeg/LICENSE.md) · [LGPL 2.1 全文](../../../../entry/src/main/cpp/thirdparty/licenses/ffmpeg/COPYING.LGPLv2.1) · [LGPL 3 全文](../../../../entry/src/main/cpp/thirdparty/licenses/ffmpeg/COPYING.LGPLv3)

## HarmonyOS Native SDK 工具链

`libcapability.so` 和 `libsubtitlepgs.so` 使用 HarmonyOS Native SDK 26.0.0.105 的归档成员和启动对象。两种 ABI 都有来自 `libc++_static.a` 和 `libunwind.a` 的成员。链接图还列出 `crti.o`、`crtn.o`、`clang_rt.crtbegin.o` 和 `clang_rt.crtend.o` 四个输入，前三个有 Release ELF 可装载段贡献。

SDK 的 `llvm/NOTICE` 记录 LLVM Project 的 Apache License v2.0 with LLVM Exceptions 以及相关项目的历史许可文本。保留 `llvm/NOTICE` 完整文本与 SDK 根目录的 `NOTICE.txt` 一并送审。索引中的 `$SDK_NATIVE` 指本机安装的对应版本 Native SDK，二者分别以 SHA-256 `636907296da575ead84810f7caa8a3c804c4416b7ef8290e3ee103277195bc04` 和 `234ac32f4bd70a7ccdf16b38ad86fe54a99b42c298d88a56e5dd2c01b03cb435` 锁定。项目代码和 SDK 公告的最终分发范围仍需确认。[SDK 文件索引](delivery-index.json) · [静态归档成员来源](../ge4-release-app-linkmap-replay-20261125/archive-members.json) · [双 ABI 链接图摘要](../x11-native-sbom-release-31b68a46/native-provenance.json)

## 包内资产与系统依赖

当前 HAP 带有 `tmdb_attribution.png`，现有设置页的 TMDB 归属文案通过资源文件定义。七个系统库名称按 ABI 作为平台动态导入记录，其中 zlib 对应 `libz.so`，实际设备版本待确认。[归属资源](../../../../entry/src/main/resources/base/element/string.json) · [包与双 ABI 来源](../x11-native-sbom-release-31b68a46/native-provenance.json)

当前 HAP 的 22 个条目中，独立 NOTICE 和许可全文文件均为 0。交付索引登记了内部可访问的源码、配置、脚本和许可全文。正式发布材料仍需落实用户可访问的对应源码入口、公告全文和发行签名重打包验收。[源码与重打包核对](README.md)
