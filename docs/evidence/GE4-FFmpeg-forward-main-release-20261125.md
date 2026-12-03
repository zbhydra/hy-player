# G-E4 双 ABI FFmpeg 未签名 Release 候选

2026-11-25，Native SDK 26.0.0.105 的常规 Release 构建生成未签名候选 `f5967583`，16,167,302 字节。2,069 项构建镜像输入中，八个 FFmpeg ELF 替换为先前封存的新构建输出。相对原未签名包 `52a03ef7`，ZIP 的 22 个条目及顺序相同，八个 FFmpeg 成员与新构建逐字节一致，四个应用 ELF、应用字节码和资源逐字节相同。实际 Release 字节码的受检 HLS 门控为 `false`。[构建回执](artifacts/ge4-ffmpeg-forward-main-release-20261125/build-receipt.json) · [源码差异](artifacts/ge4-ffmpeg-forward-main-release-20261125/source-delta.json) · [包核验](artifacts/ge4-ffmpeg-forward-main-release-20261125/package-proof.json) · [字节码门控](artifacts/ge4-ffmpeg-forward-main-release-20261125/bytecode-gate.json) · [保留的未签名 HAP](../../.tmp/ge4-ffmpeg-forward-main-release-20261125/hyplayer-ffmpeg-forward-release-unsigned.hap)

实包保留六项声明权限，12 个原生 ELF 通过 16 KiB 加载对齐、RELRO、NOW、不可执行栈及无可写可执行加载段核对。两种 ABI 的字幕桥均静态核对到 `openPgs`、`openVobSub` 和 `frameAt`，每套有 25 个带版本的 FFmpeg 导入，版本来自 `LIBAVFORMAT_63`、`LIBAVCODEC_63` 和 `LIBAVUTIL_61`。[原生库和符号核验](artifacts/ge4-ffmpeg-forward-main-release-20261125/package-proof.json)

使用本次 SDK 生成的 12 个应用对象、链接图和实际参数，独立复核重新运行四条 LLD 链接。四个未剥离输出分别匹配本次 SDK 输出，剥离后与 HAP 的四个应用 ELF 逐字节一致。重放的 map 和成员提取记录与封存原文逐字节相同，累计 106 条 SDK 静态 archive 提取记录。[链接回执](artifacts/ge4-ffmpeg-forward-main-release-20261125/app-link-replay.json) · [独立重放回执](artifacts/ge4-ffmpeg-forward-main-release-20261125/independent-replay-proof.json) · [原应用对象归档](../../.tmp/ge4-ffmpeg-forward-main-release-20261125/app-link-objects.tar.gz)

| ABI | 应用库 | 提取记录 | 链接证据 |
| --- | --- | ---: | --- |
| arm64-v8a | `libcapability.so` | 21 | [map](artifacts/ge4-ffmpeg-forward-main-release-20261125/app-link-maps/arm64-v8a-libcapability.so.map.gz) · [提取 TSV](artifacts/ge4-ffmpeg-forward-main-release-20261125/app-link-maps/arm64-v8a-libcapability.so.why-extract.tsv) |
| arm64-v8a | `libsubtitlepgs.so` | 32 | [map](artifacts/ge4-ffmpeg-forward-main-release-20261125/app-link-maps/arm64-v8a-libsubtitlepgs.so.map.gz) · [提取 TSV](artifacts/ge4-ffmpeg-forward-main-release-20261125/app-link-maps/arm64-v8a-libsubtitlepgs.so.why-extract.tsv) |
| x86_64 | `libcapability.so` | 21 | [map](artifacts/ge4-ffmpeg-forward-main-release-20261125/app-link-maps/x86_64-libcapability.so.map.gz) · [提取 TSV](artifacts/ge4-ffmpeg-forward-main-release-20261125/app-link-maps/x86_64-libcapability.so.why-extract.tsv) |
| x86_64 | `libsubtitlepgs.so` | 32 | [map](artifacts/ge4-ffmpeg-forward-main-release-20261125/app-link-maps/x86_64-libsubtitlepgs.so.map.gz) · [提取 TSV](artifacts/ge4-ffmpeg-forward-main-release-20261125/app-link-maps/x86_64-libsubtitlepgs.so.why-extract.tsv) |

构建镜像及私有 Hvigor 缓存清理回执记 3,732 个常规文件、299,793,860 字节。原应用对象、两种 ABI 的 FFmpeg 对象归档及 HAP 继续由索引中的原路径与散列核对。[清理回执](artifacts/ge4-ffmpeg-forward-main-release-20261125/cleanup.json) · [原始输入与封存索引](artifacts/ge4-ffmpeg-forward-main-release-20261125/archive-check.json) · [归档 SHA-256](artifacts/ge4-ffmpeg-forward-main-release-20261125/SHA256SUMS.txt) · [arm64-v8a 新构建](GE4-FFmpeg-forward-arm64-20261125.md) · [x86_64 新构建](GE4-FFmpeg-forward-x86-20261125.md)

G-E4 为 OPEN。本包验收范围为主机构建、打包与链接重放。正式发行签名、本包设备运行、历史生产 FFmpeg 的原物交付和法务书面结论仍待验收。[G-E4 门禁](../GATES.md)
