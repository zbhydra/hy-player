# 31b68a46 未签名 Release 原生 SBOM

SDK 26.0.0.105 的 Release 构建收据关联 2,077 项主线输入。对 HAP 直接核对后，两种 ABI 各登记 6 个 ELF 及其实际动态依赖。8 个 FFmpeg 库与已审查的 9.0.2 base 文件一致，原源码归档、许可文件和选定编译参数均通过对账。 [arm64-v8a SBOM](SBOM-arm64-v8a.cdx.json) · [x86_64 SBOM](SBOM-x86_64.cdx.json) · [原生来源和复验输入](native-provenance.json)

4 个应用原生库与独立链接重放所得的已剥离 ELF 逐字节一致。清单关联每个库实际提取的 `libc++_static.a`、`libunwind.a` 成员，另列出链接命令中的 4 个 SDK 启动对象及其在链接图中的贡献。应用许可、SDK 平台导入的设备实际版本以及最终 NOTICE 仍待交付复查。 [应用链接回执](../ge4-release-app-linkmap-replay-20261125/replay-receipt.json) · [归档成员](../ge4-release-app-linkmap-replay-20261125/archive-members.json)

## 已跟踪的 FFmpeg 公告

当前两种 ABI 的固定配置都关闭网络、RTSP 封装与解封装、HLS 封装与解封装、mbedTLS 和 TLS 协议。基于版本和编译范围的核对适用于这份 HAP 中的 FFmpeg base。

| 公告 | 9.0.2 的版本范围 | 本包编译范围 |
| --- | --- | --- |
| CVE-2026-107660 | 区间外 | mbedTLS 和 TLS 协议关闭。[公告](https://nvd.nist.gov/vuln/detail/CVE-2026-107660) |
| CVE-2026-107695 | 区间外 | HLS 封装和解封装关闭。[公告](https://nvd.nist.gov/vuln/detail/CVE-2026-107695) |
| CVE-2026-107696 | 区间内 | FFmpeg 网络及 RTSP 封装、解封装关闭。[发布方公告](https://www.vulncheck.com/advisories/ffmpeg-through-9.0.2-infinite-loop-via-rtsp-redirect-handling-in-rtsp-c) |

全量依赖扫描、发行签名、最终重打包验证与合规签收仍由项目门禁记录。 [已登记的版本区间与原始公告](../x11-advisory-applicability-b28ab668/checked-public-metadata.json) · [项目门禁](../../../GATES.md)

## 本地复验

```powershell
$sbomReport = 'docs/evidence/artifacts/x11-native-sbom-release-31b68a46'
$hyplayerSdk = 'E:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony'
python -B "$sbomReport/replay.py" --sdk-native "$hyplayerSdk/native" --check
node "$sbomReport/validate.cjs" "$hyplayerSdk/ets/build-tools/ets-loader"
```
