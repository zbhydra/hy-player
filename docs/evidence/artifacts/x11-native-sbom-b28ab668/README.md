# P12 签名调试 HAP 原生 SBOM

两份 CycloneDX 1.6 清单对应 P12 调试 HAP `B28AB6685E0EFC31D9F8B939472A3A8A7B893CFB4FA6637A97AB40EE0D3587F7`。签名前的 36 个 ZIP 成员逐字节一致，签名包新增 `.pages.info`。原构建的 SDK 验签记录、打包收据及 2062 项源码清单均以 SHA-256 关联。 [arm64-v8a 清单](SBOM-arm64-v8a.cdx.json) [x86_64 清单](SBOM-x86_64.cdx.json) [来源与哈希](native-provenance.json) [CycloneDX 1.6 JSON 规范](https://cyclonedx.org/docs/1.6/json/)

| 每个 ABI 中的原生文件 | 来源与许可记录 |
|---|---|
| `libavcodec.so.63`、`libavformat.so.63`、`libavutil.so.61`、`libswresample.so.7` | FFmpeg 9.0.2 base，`LGPL-2.1-or-later`。四个文件的 SHA-256 同时匹配构建收据与原生库锁定清单。 |
| `libcapability.so`、`libsubtitlepgs.so` | HyPlayer 源码，NAPI 声明包版本 `1.0.0`。应用代码的许可记录待补。 |

FFmpeg 源码归档、两种 ABI 的配置和三份许可文件均有固定散列。许可文件与源码归档内对应文件逐字节一致。分析的配置启用共享库及 `file`、`pipe` 协议，禁用网络、GPL、nonfree 和 `version3`。 [早期 Native 台账](../../docs/native/SBOM-draft.md) [S1 构建记录](../../docs/evidence/S1-native-build.md)

ELF 的依赖表指向 7 个 HAP 外的系统库，SDK sysroot 中可查到对应文件，设备端实际版本待核对。包内 ELF 与动态依赖表中均无 libass、libsmb2、libcurl、OpenSSL 或 swscale。两项应用库的固定构建配置选择 `c++_static`，已记录 SDK 的 LLVM NOTICE 散列和 HAP 中的 GNU Build ID。逐个静态归档成员的链接来源待核对。

这批记录覆盖签名调试 HAP 的原生文件。发行范围的 CVE 扫描、最终 NOTICE、精确对象与静态库清单、用户重打包材料及书面合规结论待完成。既有 G-E4 重链接记录覆盖另一个测试包。 [G-E4 技术记录](../../docs/evidence/GE4-HAP-relink-20261123.md) [项目门禁](../../docs/GATES.md)

## 复核

在仓库根目录执行。Python 从锁定 HAP 读取 ELF 和构建材料，并比较三个生成文件的内容。Node 使用随 SDK 安装的 Ajv 校验 CycloneDX 1.6 JSON 与 ELF 依赖引用。去掉 `--check` 可重生清单。

```powershell
$x11Report = '.tmp/x11-native-sbom-20261123'
$x11Sdk = 'E:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony'
python "$x11Report/native_sbom.py" --sdk-native "$x11Sdk/native" --output "$x11Report" --check
node "$x11Report/validate-cdx.cjs" "$x11Sdk/ets/build-tools/ets-loader"
```
