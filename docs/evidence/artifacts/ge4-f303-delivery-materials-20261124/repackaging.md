# G-E4 源码与重打包交接

| 产物 | 身份 | SHA-256 |
| --- | --- | --- |
| `s12-pixelmap-main-debug-signed.hap` | API 26 实验室 SDK 调试签名 | `f303a4c9309a998ecc4e5e6806e8dcbf5044e36160c8b3b81ebd70e7f8b38ea5` |
| `s12-pixelmap-main-release-unsigned.hap` | 仓库 Release 构建的未签名 HAP | `2e3b9c664f20490275c1ccf4719fe3cd10223fceb9c8992e4b92956158b18105` |

## 复核现有材料

在本归档目录使用 Windows Python 3.11 或更新版本。下列命令核对现有 HAP、源码和保留构建记录，调用 Ninja 只输出命令、Clang 只展开驱动参数、LLVM strip 只写标准输出。复核依赖 Python 断言，请关闭 `-O` 和 `PYTHONOPTIMIZE`。

```powershell
python -B ./index-delivery.py --sdk-native 'E:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/native' --check
```

索引绑定原 Windows 构建的 HAP、对象、SDK 和重链接 fixture。复核从脚本所在位置查找仓库。已清理任一所需输入时，复核报告其缺失路径并退出。

每个 HAP 的 12 项 ELF 都重新从 ZIP 读取并散列。四个 FFmpeg SONAME 在两种包模式下各 ABI 的字节相同，并与仓库中八个供应库相符。应用原生库在 Debug 和 Release 模式中的散列不同。保留的四张 Ninja 图索引了 24 个实际对象，按 ABI 和模式分别带编译、链接命令及原 Ninja 记录。Release 的四个未剥离输出均用 SDK `llvm-strip --strip-all` 在标准输出重现了对应 HAP 条目的散列。共享输出目录已由随后 Release 构建覆盖，Debug 对象与包的关联依据为同次 build 时间窗口和 Ninja 记录。 [交付索引](delivery-index.json) [独立原生差异核对](../x11-native-delta-f303a4c9/native-delta.json)

## 对应源码和构建参数

1. 归档索引中锁定的 FFmpeg 9.0.2 源码、三份许可证文本、`scripts/native/build-ffmpeg.sh`、`common.sh` 和 toolchain 脚本。把双 ABI 的 `ffmpeg.txt`、`config.log`、`config.mak`、`config.h`、`config_components.h` 与原始 make 日志一起登记。完整 configure 命令来自 `config.log` 首行。把 `config.mak` 的 `HYP_RPATH_APPENDED` 和当前脚本施加的 `$ORIGIN` 构建参数一并保留。 [源码与配置索引](delivery-index.json)
2. 使用隔离工作树验证替换构建，保留 `arm64-v8a` 和 `x86_64`，沿用 base、版本化 SONAME、`$ORIGIN`、导出符号、`DT_NEEDED` 和 16 KiB 装载对齐。固定官方 Native SDK 26.0.0.105。把替换库放在 CMake 已引用的 `entry/src/main/cpp/thirdparty/<abi>/lib/` 对应位置，再在隔离工作树根目录运行常规模块 Release 构建，生成新的 unsigned HAP。 [FFmpeg 构建脚本](../../../../scripts/native/build-ffmpeg.sh) [原生 ELF 核验脚本](../../../../scripts/native/verify-elf.sh) [产品 CMake](../../../../entry/src/main/cpp/subtitlepgs/CMakeLists.txt) [本次 SDK 产物证据](../../../../.tmp/s12-pixelmap-main-20261123/build-evidence.json)

```powershell
. ./scripts/env.ps1 -Quiet
hvigorw assembleHap --mode module -p product=default -p module=entry@default -p buildMode=release --no-daemon
```

3. 用重新生成的 HAP 检查包元数据、应用字节码、资源和各 ABI 原生条目，保存完整未签 HAP 和载荷散列。按目标设备或商店允许的证书、profile、bundle 和更新身份执行官方签名及验签，核签名后相同载荷。准备同包替换、冷启加载和 arm64 真机记录。 [官方 SDK 命令行构建与签名](https://developer.huawei.com/consumer/en/doc/HarmonyOS-Guides/ide-command-line-building-app/) [OpenHarmony 签名与验签指南](https://github.com/openharmony/docs/blob/master/en/application-dev/security/hapsigntool-guidelines.md)

## 既有重链接证据

2026-11-23 的 arm64 记录使用隔离 fixture 重编和重链接 `libhyplayer_networkdemux.so`，验证 SDK 打包、签名和载荷。x86_64 的独立 API 26 模拟器记录同包替换后读取 `relink-marker=rebuild`。原报告保留准确的测试包散列、复现参数、构建对象和日志。旧 fixture 的四种 FFmpeg 输出散列与当前产品条目均不同，索引记录了抽核的工作目录、原配置和输出。 [双 ABI 记录与复现](../../GE4-HAP-relink-20261123.md) [fixture 脚本](../../../../scripts/native/verify-hap-relink.py)

## 发行仍待对账

- 原版 FFmpeg 的双 ABI 生产工作目录 `entry/src/main/cpp/thirdparty/_work/src/ffmpeg-9.0.2-<abi>` 已不在。原始 make 日志显示八个产物的链接目标及编译对象名。原生产对象的字节散列、带具体输入顺序的最终响应文件、最终手工重链接的逐项记录仍缺。按发行构建同步保存这些材料，再与最终 HAP 散列绑定。
- 保留工具链 dry run 所解析的 SDK archive 和启动对象的路径与散列。补最终链接 map 或 archive 抽取记录，核定应用原生组件许可、SDK 组件通知范围和包外系统库版本。 [应用原生链接索引](delivery-index.json)
- K-37 规格仍列 8.1.3 为 M2 pin 和 9.0.2 为评估候选。本次候选的实际供应输入为 9.0.2 base。发行前依据同一版证据确认版本口径和源包，生成最终 NOTICE、可用源码交付地址和书面结论。正式签名、发行版重打包复跑和 arm64 真机验收仍待完成。G-E4 保持 OPEN。 [K-37 规格](../../../research/12-build-native.md#k-37-ffmpeg-lgpl-构建配置) [门禁](../../../GATES.md)
