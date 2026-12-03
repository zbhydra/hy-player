# T-10 / G-E4 当前 Release 交付材料

本索引固定 HyPlayer 1.0.0 的未签名 Release `31b68a46…` 与主线来源清单 `b83c4308…`。索引包含包、SBOM、许可全文、源码、脚本、配置、归档及历史验证材料各自的路径和 SHA-256。大文件由原位置复用。它们是本地技术交付输入，公开源码获取地址仍待落实。[交付材料索引](delivery-index.json) · [NOTICE 草案](NOTICE-candidate.md)

| 参考包 | 与当前 HAP 的包内差异 | 可沿用的证据 |
| --- | --- | --- |
| `52a03ef7` 未签名 Release | 22 个路径及顺序一致。`module.json`、`resources.index`、`ets/modules.abc` 三项变化，12 个原生 ELF 逐字节一致。 | 4 个应用原生 ELF 的既有链接重放以及 8 个历史 FFmpeg base 指纹。 |
| `f5967583` 未签名 FFmpeg 新构建候选 | 22 个路径及顺序一致。上述 3 项以及双 ABI 的 8 个 FFmpeg ELF 变化，4 个应用原生 ELF 逐字节一致。 | 4 个应用原生 ELF 的对象及链接关系。FFmpeg 新构建的归档和参数支持对候选自身的复查。 |

当前 ABC、模块描述和资源索引需要当前包的行为及交付核对。当前 Release 的 6 项声明权限登记在索引中，包含网络、文件授权持久化、后台运行、隐私窗口和振动范围。清单中没有 `READ_IMAGEVIDEO` 或 `READ_AUDIO`。这一核对覆盖构建产物声明，T-10 的完整依赖扫描、隐私与诊断和对外功能声明需另有验收记录。[当前包索引](delivery-index.json) · [T-10 验收条目](../../../research/13-testing-accessibility-i18n.md#t-10-合规--许可证--上架边界复核)

## 对应源码和重打包材料

- 当前双 ABI FFmpeg 交付材料包含 9.0.2 固定源码包、与源码包一致的 3 份许可文本、双 ABI 各 5 份配置记录及构建脚本。已有链接参数和日志见历史交付指南。当前包的 8 个供应 ELF 与 `52a03ef7` 一致，原生产 FFmpeg 对象和最终链接响应仍缺。新构建的 arm64-v8a 525 个及 x86_64 567 个对象均从归档逐一复验，覆盖交付候选的四个 FFmpeg 库和单独构建的 `libswscale`。[源码和构建记录索引](delivery-index.json) · [历史交付指南](../ge4-f303-delivery-materials-20261124/repackaging.md) · [新构建 Release 核验](../../GE4-FFmpeg-forward-main-release-20261125.md)
- 保留的 12 个 Release 应用对象已逐一核对，四个应用链接输出在去除符号后与当前 HAP 逐字节一致。现有链接回执附 SDK 归档、成员、启动对象和链接图。SDK 许可材料由本机安装的固定版本提供，索引复验其原件散列。[原应用链接重放](../../GE4-release-app-linkmap-20261125.md) · [独立重放回执](../ge4-ffmpeg-forward-main-release-20261125/independent-replay-proof.json) · [当前双 ABI SBOM](../x11-native-sbom-release-31b68a46/README.md)
- 重新打包沿用现有交付指南，核心步骤为在隔离目录恢复同 ABI 原生输入，核对 SONAME、动态导入、`$ORIGIN` 和 16 KiB 对齐，再由官方构建、签名及验签流程产生面向目标渠道的包，记录二进制等价与设备加载证据。已留存的 arm64 主机签验及 x86_64 调试模拟器库替换是独立测试包证据。当前签名发行包、arm64 真机替换加载和书面许可结论仍待验收，G-E4 保持 OPEN。[既有重打包指南](../ge4-f303-delivery-materials-20261124/repackaging.md) · [重链接和运行证据](../../GE4-HAP-relink-20261123.md) · [项目门禁](../../../GATES.md)

## 本地复验

从仓库根目录使用 Windows Python 3.11 或更新版本运行。脚本读取索引中的原位材料与固定 Native SDK，不解出归档或写入 SDK。

```powershell
$materialPath = 'docs/evidence/artifacts/ge4-release-delivery-31b68a46'
$nativeSdk = 'E:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/native'
python -B "$materialPath/index-delivery.py" --sdk-native $nativeSdk --check
```

索引复验会报告缺少的原始文件或散列不一致。保留已索引的未签名 HAP、独立重链接包和对象归档，以便复验。
