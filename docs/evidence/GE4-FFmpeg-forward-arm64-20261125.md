# G-E4 FFmpeg arm64-v8a 新构建及链接证据

2026-11-25，使用固定的 FFmpeg 9.0.2 源包和 Native SDK 26.0.0.105，在隔离工作树离线生成五个 arm64-v8a 共享库。归一化构建路径后，33 个 configure 参数与原配方一致，组件配置头逐字节一致。ARMv8 和 NEON 启用，网络支持关闭，协议只启用 `file`、`pipe`。生成的 `config.h` 中 `HAVE_POD2MAN` 和 `CONFIG_MANPAGES` 由 `1` 变为 `0`。[构建回执](artifacts/ge4-ffmpeg-forward-arm64-20261125/build-receipt.json) · [配置头](artifacts/ge4-ffmpeg-forward-arm64-20261125/config/config.h) · [组件配置](artifacts/ge4-ffmpeg-forward-arm64-20261125/config/config_components.h) · [源码散列](artifacts/ge4-ffmpeg-forward-arm64-20261125/archive-check.json)

使用同一源包核对两种 ABI 的 FFmpeg 公共头，每套 137 项中有 135 项与源包逐字节相同。另外两项按生成值核对。`avconfig.h` 的字节序和非对齐访问宏与各自封存的构建配置一致，`ffversion.h` 的版本宏与源包 `RELEASE` 一致。本条记录保存两项生成值的对照回执。[头文件核对](artifacts/ge4-ffmpeg-forward-arm64-20261125/header-values.json)

五次实际共享库链接均留有 Clang 和 LLD 实参、输入顺序、版本脚本、map 和提取记录。525 个实际 ARM 对象合计 10,184,632 字节，其中 515 个对象名出现在链接 map。对象压缩件为 3,479,057 字节。`libavutil` 和 `libswscale` 分别从 SDK 的 `libclang_rt.builtins.a` 提取五个和四个成员，独立复核用原 archive 逐一核对了九个成员的大小和散列。[链接及对象索引](artifacts/ge4-ffmpeg-forward-arm64-20261125/link-evidence.json) · [保留的对象归档](../../.tmp/ge4-ffmpeg-forward-arm64-20261125/linked-objects.tar.gz)

| 库 | 历史对照 | map 中的对象数 | 链接证据 |
| --- | --- | ---: | --- |
| `libavcodec.so.63` | `52a03ef7` 中对应库 | 275 | [map](artifacts/ge4-ffmpeg-forward-arm64-20261125/links/libavcodec.so.63.map.gz) · [提取记录](artifacts/ge4-ffmpeg-forward-arm64-20261125/links/libavcodec.so.63.why-extract.tsv.gz) |
| `libavformat.so.63` | `52a03ef7` 中对应库 | 83 | [map](artifacts/ge4-ffmpeg-forward-arm64-20261125/links/libavformat.so.63.map.gz) · [提取记录](artifacts/ge4-ffmpeg-forward-arm64-20261125/links/libavformat.so.63.why-extract.tsv.gz) |
| `libavutil.so.61` | `52a03ef7` 中对应库 | 99 | [map](artifacts/ge4-ffmpeg-forward-arm64-20261125/links/libavutil.so.61.map.gz) · [提取记录](artifacts/ge4-ffmpeg-forward-arm64-20261125/links/libavutil.so.61.why-extract.tsv.gz) |
| `libswresample.so.7` | `52a03ef7` 中对应库 | 13 | [map](artifacts/ge4-ffmpeg-forward-arm64-20261125/links/libswresample.so.7.map.gz) · [提取记录](artifacts/ge4-ffmpeg-forward-arm64-20261125/links/libswresample.so.7.why-extract.tsv.gz) |
| `libswscale.so.10` | 仓库原 arm64-v8a 安装目录 | 45 | [map](artifacts/ge4-ffmpeg-forward-arm64-20261125/links/libswscale.so.10.map.gz) · [提取记录](artifacts/ge4-ffmpeg-forward-arm64-20261125/links/libswscale.so.10.why-extract.tsv.gz) |

五个新 ELF 的散列均与历史对照不同。核对确认 SONAME、`DT_NEEDED` 顺序、动态导出及符号版本一致，ELF64 AArch64、16 KiB `PT_LOAD`、RELRO、NOW、非可执行栈、无可写可执行加载段及 `$ORIGIN` 运行路径均与对照相符。五个本次未剥离输出共 7,050,352 字节，压缩件为 2,924,925 字节。SDK 剥离复核逐一重现五个安装产物，共 6,164,224 字节。原隔离工作树清理回执记 11,727 个常规文件、146,519,291 字节。[ELF 和剥离回执](artifacts/ge4-ffmpeg-forward-arm64-20261125/link-evidence.json) · [保留的未剥离归档](../../.tmp/ge4-ffmpeg-forward-arm64-20261125/linked-unstripped.tar.gz) · [清理回执](artifacts/ge4-ffmpeg-forward-arm64-20261125/cleanup.json)

本次证据覆盖 arm64-v8a 的独立新构建。历史生产 FFmpeg 对象与原链接响应仍待归档，未签名候选的 HAP 集成另行验收。最终 NOTICE、正式发行签名、arm64 真机和书面许可仍待完成，G-E4 为 OPEN。[x86_64 新构建](GE4-FFmpeg-forward-x86-20261125.md) · [原交付材料](artifacts/ge4-f303-delivery-materials-20261124/repackaging.md) · [归档 SHA-256](artifacts/ge4-ffmpeg-forward-arm64-20261125/SHA256SUMS.txt) · [G-E4 门禁](../GATES.md)
