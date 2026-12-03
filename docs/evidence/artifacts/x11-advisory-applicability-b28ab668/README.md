# X‑11 / G‑E3 公告适用性复核

2026‑11‑23 UTC 查阅公开记录。B28 签名调试包 `B28AB6685E0EFC31D9F8B939472A3A8A7B893CFB4FA6637A97AB40EE0D3587F7` 的两个 ABI 均使用 FFmpeg 9.0.2 base。重新核对源码清单、FFmpeg 源码归档、两种 ABI 的四份配置头及 12 个包内 ELF 的散列。FFmpeg 只编译 `file` 和 `pipe` 协议。下表的配置结论限于这个包中的 FFmpeg。 [原生 SBOM](../../docs/evidence/artifacts/x11-native-sbom-b28ab668/README.md) · [包与配置散列](b28-configuration.json)

| 公告 | 公布的版本范围 | B28 编译范围 |
|---|---|---|
| CVE‑2026‑107660，mbedTLS | 公告列出低于 8.1.3 及 9.0 至低于 9.0.2。9.0.2 位于第二段的排除端点。 | `CONFIG_MBEDTLS=0`，`CONFIG_TLS_PROTOCOL=0`。 [CVE Program 记录](https://raw.githubusercontent.com/CVEProject/cvelistV5/main/cves/2026/107xxx/CVE-2026-107660.json) |
| CVE‑2026‑107695，HLS | 公告列出低于 8.1.3。9.0.2 在该范围之外。 | `CONFIG_HLS_DEMUXER=0`，`CONFIG_HLS_MUXER=0`。 [CVE Program 记录](https://raw.githubusercontent.com/CVEProject/cvelistV5/main/cves/2026/107xxx/CVE-2026-107695.json) |
| CVE‑2026‑107696，RTSP | 发布记录包含 9.0.2，NVD 的 CPE 条件也包含该端点。OSV 的 Git 记录列出 `n9.0.2`。 | `CONFIG_RTSP_DEMUXER=0`，`CONFIG_RTSP_MUXER=0`，`CONFIG_NETWORK=0`。版本符合公告区间，本包排除了公告所述 RTSP 路径。 [CVE Program 记录](https://raw.githubusercontent.com/CVEProject/cvelistV5/main/cves/2026/107xxx/CVE-2026-107696.json) · [NVD API](https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2026-107696) · [OSV 记录](https://osv.dev/vulnerability/CVE-2026-107696) |

上游发布页确认 9.0.2 于 2026‑09‑18 发布，9.1 于 2026‑11‑20 发布。9.1 位于 CVE‑2026‑107696 已公布的受影响区间之外。此次查到的公告元数据没有明确列出首个修复版本。FFmpeg 安全索引本次未列出上述三个编号。 [FFmpeg 发布页](https://ffmpeg.org/download.html) · [FFmpeg 安全索引](https://ffmpeg.org/security.html) · [公告与上游元数据](checked-public-metadata.json)

两份 B28 SBOM 的 FFmpeg PURL 均为 `pkg:generic/ffmpeg@9.0.2`。使用该 PURL 单独查询 OSV 得到 HTTP 200 和空对象，且无分页。按同一个 CVE 编号查询 OSV 则查到含 `n9.0.2` 的记录。以该 PURL 为唯一匹配键会漏掉这一条。 [OSV API 说明](https://google.github.io/osv.dev/api/) · [查询结果](catalog-lookup.json)

G‑E3 继续开放。现有 ADR‑006 的 FFmpeg base 范围仍适用。发行复核需对最终签名包的两种 ABI 保存公告库日期、SBOM 扫描及逐项适用性结果，补充直接编号或经校验的上游 Git 版本映射，并继续评估非网络组件和其他依赖。若后续恢复 RTSP/RTMP，需先按 ADR‑006 留档修复版本或经评审的替代协议层及现有验收证据。 [G‑E3](../../docs/GATES.md#L27) · [ADR‑006](../../docs/DECISIONS.md#adr-006-ffmpeg-lgpl--直连-ohcodec--网络变体)
