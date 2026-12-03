# G-E4 Release 应用库链接重放

2026-11-25，使用保留的 12 个 Release 应用对象和 Native SDK 26.0.0.105 的原链接输入，重放 arm64-v8a、x86_64 的 `libcapability.so` 与 `libsubtitlepgs.so`。四条 LLD 参数保持原工作目录和顺序，只将 `-o` 指向隔离路径，并增加 `--Map` 和 `--why-extract`。四个未剥离输出与旧交付索引中的原件相符，剥离后的 ELF 与未签名 Release `52a03ef7` 对应 HAP 条目逐字节一致。[重放回执](artifacts/ge4-release-app-linkmap-replay-20261125/replay-receipt.json) · [原交付索引](artifacts/ge4-f303-delivery-materials-20261124/delivery-index.json)

独立复核重新运行四条链接，重现了四份 map 和四份提取日志。`--why-extract` 合计 106 条记录，按 ABI 和 archive 去重为 64 个成员。两种 ABI 各使用 `libc++_static.a` 28 个成员、`libunwind.a` 4 个成员。复核以 `llvm-ar t`、`llvm-ar p` 核对成员顺序和字节，成员索引保留 archive 内偏移、长度、散列和触发符号。[SDK 成员索引](artifacts/ge4-release-app-linkmap-replay-20261125/archive-members.json)

| ABI | 应用库 | 提取记录 | 链接资料 |
| --- | --- | ---: | --- |
| arm64-v8a | `libcapability.so` | 21 | [压缩 map](artifacts/ge4-release-app-linkmap-replay-20261125/arm64-v8a-libcapability.so.map.gz) · [提取 TSV](artifacts/ge4-release-app-linkmap-replay-20261125/arm64-v8a-libcapability.so.why-extract.tsv) |
| arm64-v8a | `libsubtitlepgs.so` | 32 | [压缩 map](artifacts/ge4-release-app-linkmap-replay-20261125/arm64-v8a-libsubtitlepgs.so.map.gz) · [提取 TSV](artifacts/ge4-release-app-linkmap-replay-20261125/arm64-v8a-libsubtitlepgs.so.why-extract.tsv) |
| x86_64 | `libcapability.so` | 21 | [压缩 map](artifacts/ge4-release-app-linkmap-replay-20261125/x86_64-libcapability.so.map.gz) · [提取 TSV](artifacts/ge4-release-app-linkmap-replay-20261125/x86_64-libcapability.so.why-extract.tsv) |
| x86_64 | `libsubtitlepgs.so` | 32 | [压缩 map](artifacts/ge4-release-app-linkmap-replay-20261125/x86_64-libsubtitlepgs.so.map.gz) · [提取 TSV](artifacts/ge4-release-app-linkmap-replay-20261125/x86_64-libsubtitlepgs.so.why-extract.tsv) |

归档中的 Python 检查器可在保留对应 HAP、Release 对象、旧交付索引和固定 SDK 的环境中用 `--check` 核对输入及归档。回执记录和压缩 map 归属本次重放，旧交付材料提供原对象与未剥离产物的锚点。本轮清理了重放临时目录中的 12,610,661 字节。[检查器](artifacts/ge4-release-app-linkmap-replay-20261125/replay-release-links.py) · [原封存清单索引](artifacts/ge4-release-app-linkmap-replay-20261125/archive-check.json) · [归档 SHA-256](artifacts/ge4-release-app-linkmap-replay-20261125/SHA256SUMS.txt) · [旧交付材料](artifacts/ge4-f303-delivery-materials-20261124/repackaging.md)

G-E4 为 OPEN。原 FFmpeg 生产对象和最终链接响应、最终 NOTICE、正式发行签名及重打包、arm64 真机和书面许可结论仍待归档或验收。[G-E4 门禁](../GATES.md)
