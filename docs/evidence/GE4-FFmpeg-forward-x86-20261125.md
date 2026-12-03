# G-E4 FFmpeg x86_64 新构建及链接证据

2026-11-25，使用固定的 FFmpeg 9.0.2 源包和 Native SDK 26.0.0.105，在隔离工作树离线生成五个 x86_64 共享库。归一化构建路径后，34 个 configure 参数与原配方一致，组件配置头逐字节一致。`config.h` 的 `HAVE_POD2MAN` 和 `CONFIG_MANPAGES` 从 `1` 变为 `0`。构建使用 NASM，`CONFIG_NETWORK=0`，只启用 `file`、`pipe` 协议。[构建回执](artifacts/ge4-ffmpeg-forward-x86-20261125/build-receipt.json) · [配置头](artifacts/ge4-ffmpeg-forward-x86-20261125/config/config.h) · [组件配置](artifacts/ge4-ffmpeg-forward-x86-20261125/config/config_components.h) · [源码散列](artifacts/ge4-ffmpeg-forward-x86-20261125/archive-check.json)

五次实际共享库链接均留有 Clang 和 LLD 实参、输入顺序、版本脚本、map 与 SDK archive 提取日志。567 个实际链接对象的 ELF 类型、大小和散列已逐件核对，其中 558 个对象名出现在链接 map。对象内容总计 13,576,040 字节，现存压缩归档为 3,999,641 字节。`libavutil` 和 `libswscale` 从 SDK 的 `libclang_rt.builtins.a` 分别提取五个和四个成员。[链接及对象索引](artifacts/ge4-ffmpeg-forward-x86-20261125/link-evidence.json) · [保留的对象归档](../../.tmp/ge4-ffmpeg-forward-x86-20261125/linked-objects.tar.gz)

| 库 | 历史对照 | map 中的对象数 | 链接证据 |
| --- | --- | ---: | --- |
| `libavcodec.so.63` | `52a03ef7` 中对应库 | 305 | [map](artifacts/ge4-ffmpeg-forward-x86-20261125/links/libavcodec.so.63.map.gz) · [提取记录](artifacts/ge4-ffmpeg-forward-x86-20261125/links/libavcodec.so.63.why-extract.tsv.gz) |
| `libavformat.so.63` | `52a03ef7` 中对应库 | 83 | [map](artifacts/ge4-ffmpeg-forward-x86-20261125/links/libavformat.so.63.map.gz) · [提取记录](artifacts/ge4-ffmpeg-forward-x86-20261125/links/libavformat.so.63.why-extract.tsv.gz) |
| `libavutil.so.61` | `52a03ef7` 中对应库 | 108 | [map](artifacts/ge4-ffmpeg-forward-x86-20261125/links/libavutil.so.61.map.gz) · [提取记录](artifacts/ge4-ffmpeg-forward-x86-20261125/links/libavutil.so.61.why-extract.tsv.gz) |
| `libswresample.so.7` | `52a03ef7` 中对应库 | 15 | [map](artifacts/ge4-ffmpeg-forward-x86-20261125/links/libswresample.so.7.map.gz) · [提取记录](artifacts/ge4-ffmpeg-forward-x86-20261125/links/libswresample.so.7.why-extract.tsv.gz) |
| `libswscale.so.10` | 仓库原 x86_64 安装目录 | 47 | [map](artifacts/ge4-ffmpeg-forward-x86-20261125/links/libswscale.so.10.map.gz) · [提取记录](artifacts/ge4-ffmpeg-forward-x86-20261125/links/libswscale.so.10.why-extract.tsv.gz) |

五个新 ELF 的散列均与历史对照不同。核对确认 SONAME、`DT_NEEDED` 顺序和动态导出含版本一致，ELF64 x86_64、16 KiB `PT_LOAD`、RELRO、NOW、非可执行栈、无可写可执行加载段及 `$ORIGIN` 运行路径均与对照相符。本次未剥离输出在清理前用 `llvm-strip -o -` 复核，输出散列与保留的安装产物一致。未剥离工作输出随隔离树清理，留有实际链接和安装剥离命令及输出散列。清理记录 11,810 个常规文件、157,261,619 字节，已复核工作目录不存在。[ELF 和剥离回执](artifacts/ge4-ffmpeg-forward-x86-20261125/link-evidence.json) · [清理回执](artifacts/ge4-ffmpeg-forward-x86-20261125/cleanup.json)

本次证据覆盖 x86_64 的独立新构建。历史生产 FFmpeg 对象与原链接响应、arm64 对应构建、HAP 集成及发行材料仍待完成，G-E4 为 OPEN。[原交付材料](artifacts/ge4-f303-delivery-materials-20261124/repackaging.md) · [Release 应用库重放](GE4-release-app-linkmap-20261125.md) · [归档 SHA-256](artifacts/ge4-ffmpeg-forward-x86-20261125/SHA256SUMS.txt) · [G-E4 门禁](../GATES.md)
