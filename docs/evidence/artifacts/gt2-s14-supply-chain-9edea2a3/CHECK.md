# S-14 签名探针依赖归档

归档中的 22 个文件保留独立复核时的原始字节。原 `README.md`、`NOTICE-candidate.md` 及复查脚本沿用报告工作目录的相对路径。从原目录打开这两份报告可访问它们引用的源码与门禁。两份清单和公告查询回执可在本归档直接查看。[原报告](../../../../.tmp/gt2-s14-supply-chain-20261123/README.md) · [原 NOTICE 候选](../../../../.tmp/gt2-s14-supply-chain-20261123/NOTICE-candidate.md) · [SHA-256 清单](SHA256SUMS) · [arm64-v8a 清单](SBOM-arm64-v8a.cdx.json) · [x86_64 清单](SBOM-x86_64.cdx.json) · [公告查询回执](public-metadata.json)

签名包、未签名包、51 项应用输入及构建回执保留在 `.tmp/s14-ass-bitmap-app-v2-20261123/`。五个上游归档、双 ABI Meson 配置与编译记录保留在 `.tmp/s14-libass-20261123/`。RELRO 和公开符号复验目录保留链接配方及清单。完整路径和散列见来源记录。复查使用 OpenHarmony SDK 26.0.0.105 与仓库现有的 CycloneDX 1.6 schema。[签包与来源](native-provenance.json) · [上游锁定清单](../s14-libass-source-lock.json) · [复核结果](verification.log)

从仓库根目录执行。

```powershell
$s14Audit = '.tmp/gt2-s14-supply-chain-20261123'
$s14Sdk = 'E:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony'
python -X utf8 -B "$s14Audit/s14_sbom.py" --sdk-native "$s14Sdk/native" --check
node "$s14Audit/validate-cdx.cjs" "$s14Sdk/ets/build-tools/ets-loader"
```
