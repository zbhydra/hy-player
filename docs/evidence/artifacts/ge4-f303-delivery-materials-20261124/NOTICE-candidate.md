# HyPlayer 原生组件声明草案

本草案对应 HyPlayer `f303a4c9` SDK 调试签名 HAP 和 `2e3b9c66` 未签名 Release HAP。每种 ABI 包含四个 FFmpeg 动态库。完整散列和 ELF 依赖见[交付索引](delivery-index.json)。

## FFmpeg 9.0.2

HyPlayer 使用 FFmpeg 项目的 `libavcodec.so.63`、`libavformat.so.63`、`libavutil.so.61` 和 `libswresample.so.7`。上游许可为 GNU Lesser General Public License 2.1 或更高版本。双 ABI base 的 `config.h` 记录相同的许可文本，`CONFIG_GPL`、`CONFIG_NONFREE`、`CONFIG_VERSION3` 和 `CONFIG_NETWORK` 均为 0。 [FFmpeg 上游许可](https://ffmpeg.org/legal.html) [源码许可证说明](../../../../entry/src/main/cpp/thirdparty/licenses/ffmpeg/LICENSE.md)

配套源码为上游 `ffmpeg-9.0.2.tar.xz`，SHA-256 为 `8c3850283eb25fa026482078a04051e0be17347b09ef81a0849bec15a96e002e`。本地归档内的三个许可证文件与仓库保留文本逐字节一致。 [本地锁定源码](../../../../entry/src/main/cpp/thirdparty/sources/ffmpeg-9.0.2.tar.xz) [上游源码](https://ffmpeg.org/releases/ffmpeg-9.0.2.tar.xz) [LGPL 2.1 全文](../../../../entry/src/main/cpp/thirdparty/licenses/ffmpeg/COPYING.LGPLv2.1) [LGPL 3 全文](../../../../entry/src/main/cpp/thirdparty/licenses/ffmpeg/COPYING.LGPLv3)

## HarmonyOS SDK 原生工具链

`libcapability.so` 和 `libsubtitlepgs.so` 使用 HarmonyOS Native SDK 26.0.0.105 中的 OHOS Clang 15.0.4。build.ninja 的链接命令与该驱动的展开结果指向 SDK 中的 libc++、libc++abi、libunwind 和 compiler-rt 链接输入。SDK 自带的 `llvm/NOTICE` 将 LLVM Project 标为 Apache License v2.0 with LLVM Exceptions。索引列出实际链接器脚本、SDK archive 路径及散列，并记录独立的 SDK `NOTICE.txt`。最终声明还需核对从各 archive 纳入产品的对象及对应通知范围。 [SDK 文件索引](delivery-index.json)

## 发行交接

发布者需要把这一版对应的源码、构建配置、构建脚本和许可证全文与发行产物建立公开关联，并在 About/开源许可和下载页指向该来源。产品源码许可和包外系统组件的实际版本进入最后的发行核对。两份当前 HAP 的文件名中均无独立 NOTICE 或许可证全文；设置源码有组件摘要。最终公告、可用的发行源码获取地址和法务书面结论待定。 [发行与重打包指引](repackaging.md) [FFmpeg 上游交付清单](https://ffmpeg.org/legal.html#License-Compliance-Checklist)
