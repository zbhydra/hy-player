# G-E4 / K-37 / K-40 · HAP 重链接、验签与运行

## arm64 主机重链接与验签

2026-11-23 在 Windows 主机上用 OHOS SDK 26.0.0.105、Clang 15.0.4、CMake 3.28.2 和 MSYS2 构建。测试 HAP 的包名为 `com.hyplayer.relinkfixture`，包含独立包元数据和六个 arm64 共享库，其中一个是 K-16/N-09 原生桥。SDK 使用为该包新建的本地调试证书和已签名的调试 profile 完成两份 HAP 的打包、代码签名、权限签名与验签。[^sdk]

| 检查 | 结果 |
|---|---|
| FFmpeg 重编 | 用固定的 9.0.2 源码和 base 构建脚本，镜像脚本仅在 configure 增加 `--extra-version=hyplayer-relink-fixture`。组件配置逐字节相同，`CONFIG_GPL=0`、`CONFIG_NONFREE=0`、`CONFIG_NETWORK=0`。 |
| ABI 检查 | 两份 `libavformat.so.63` 的 AArch64、SONAME、NEEDED、`$ORIGIN`、16 KiB LOAD 对齐和 156 个带版本的动态导出一致。可选桥保留对 `libavformat.so.63` 和 `libsmb2.so.7` 的依赖。仓库的 `verify-elf.sh` 另行通过 staging 前缀七个共享库和 SDK 头校验。 |
| 重链接 | 同一 CMake/Ninja 构建目录仅执行 `[1/1] Linking CXX shared library libhyplayer_networkdemux.so`。四个链接对象和生成的桥接库 SHA-256 均一致。 |
| HAP 校验 | 两包均通过 `verify-app`、六个共享库的代码签名校验和权限签名校验。提取的 profile 字节与 `verify-profile` 校验成功的原 profile 一致。包内库字节与已检查的 ELF 一致。载荷哈希比较包含 SDK 生成的 `.pages.info`，仅 `libavformat.so.63` 变化。 |

| 实测 SHA-256 | 基线 | 替换 |
|---|---|---|
| `libavformat.so.63` | `d901737c3c3175729ca239b8fec33594313856cc82a34291116727dc9a6588a1` | `a3c28ad843ed032f6761e18b745c969f6644084edc553788964b74ec9487f5f1` |
| 签名 HAP | `f87a3b432efe211209020f2d84d2d34e30754fada286a46df3500887afb7d180` | `f87e355580937266f64ae1d8666682a1eb5afd2e3555f343c6f1802261933857` |

表中哈希来自隔离打包回归目录 `.tmp/ge4-relink-p2`。此回归复用 `.tmp/ge4-relink-proof` 的源码重编产物和原生桥。两包的 `.pages.info` SHA-256 均为 `fa2a4a6ebb300f24057e8c1a8893fff2e985190bd1da0f7930dd603a7c20d417`。独立的合成 ZIP 校验也确认，`.pages.info` 变化会使载荷比对失败。SDK 签名工具调整了 `module.json` 的序列化格式，解析后内容一致。每次运行新建调试密钥与 profile，签名 HAP 哈希会随运行变化。[^sdk]

独立复核关闭了两项 P2，分别核对替换包与构建记录的对应关系和完整载荷。九项载荷中仅 `libavformat.so.63` 变化，含 `.pages.info` 的一致性另有负向用例。[宿主与模拟器核验摘录](artifacts/ge4-relink-verification-excerpt.txt)

## 复现

在仓库根目录用 PowerShell 运行。需要本机 FFmpeg base 和已应用会话策略补丁的 libsmb2 arm64 前缀。干净环境可先按 N-09 的复现段构建策略前缀。 [N-09 构建](N09-SMB-transport-20261122.md#复跑独立构建和替身)

```powershell
$fixtureArgs = @(
    '--deveco', 'E:/Program Files/Huawei/DevEco Studio',
    '--msys-bash', 'C:/tools/msys64/usr/bin/bash.exe',
    '--smb-policy-root', '.tmp/k38-smb-transport-20261122/review/policy/entry/src/main/cpp/thirdparty/arm64-v8a',
    '--stage', '.tmp/ge4-relink-local'
)
python scripts/native/verify-hap-relink.py @fixtureArgs
```

脚本在新 staging 内复制构建输入，运行原有 FFmpeg 构建与 `verify-elf.sh`，再用 SDK packer 和 signer 生成两包。SDK 示例密钥库的临时副本仅用于此调试包，脚本退出时清理副本。[^sdk]

| staging 文件 | 用途 |
|---|---|
| `ffmpeg-rebuild.log`、`ffmpeg/entry/src/main/cpp/thirdparty/_work/src/ffmpeg-9.0.2-arm64-v8a/` | FFmpeg 固定源码展开、`V=1` 编译及链接命令、`ffbuild/config.mak`、`ffbuild/config.log` 和 libavformat 构建对象。 |
| `consumer-commands.txt`、`consumer-objects.sha256`、`consumer-build/CMakeFiles/hyplayer_networkdemux.dir/` | 消费桥原生链接命令、四个对象及 SHA-256。 |
| `verify-elf.log`、`baseline/*.elf.txt`、`replacement/*.elf.txt` | staging 库前缀验证与实际 HAP 载荷对应的 SDK ELF 检查。 |
| `baseline/build-info/`、`replacement/build-info/` | 基线保留原 FFmpeg 记录与配置。替换侧保存实际重编的 avformat 配置，包内其余 FFmpeg 库沿用基线。两侧均保留与包内 `libsmb2.so.7` 哈希一致的策略构建记录。 |
| `baseline/signed.hap`、`replacement/signed.hap`、`*/verify.log`、`profile-verified.json`、`hap-contents.sha256` | 两包、证书链和 profile 校验结果、包及载荷哈希。 |

FFmpeg 构建目录实留 85 个 libavformat `.o`，文件集合与编译日志中的 85 个输出一致。回归目录的 `libavformat-objects.sha256` 按路径登记这些文件。链接命令引用 `@libavformat/libavformat.so.63.objs`，Make 在链接后删除该临时响应文件。

## x86_64 模拟器装载验证

同一独立应用包名 `com.hyplayer.relinkruntime` 的两份 SDK 调试签名 HAP 均通过 SDK 验签。API 26 x86_64 模拟器安装基线并启动后，原生桥读到 `relink-marker=base`。停止进程并保数据安装替换包后，新进程读到 `relink-marker=rebuild`。随后卸载独立应用，查询确认它已移除。[宿主与模拟器核验摘录](artifacts/ge4-relink-verification-excerpt.txt)

| 签名 HAP | SHA-256 |
| --- | --- |
| 基线 | `cc8fef7a07c7ac6fe3ce8bdd86fe5f6b372ae3518e186e5b49b352aad9e32f3e` |
| 替换 | `abe7c1753754593adf31e241b7c5f21c1b2fbfb2cc1ac53aa72b6e4f8e03f567` |

对两包解包后比较 14 项载荷，变化项为 `libs/x86_64/libavformat.so.63`，SDK 的 `.pages.info` 一致。

## 发行材料与验收边界

仓库保留 FFmpeg 9.0.2 源码归档（SHA-256 `8c3850283eb25fa026482078a04051e0be17347b09ef81a0849bec15a96e002e`）、双 ABI base 构建配置、构建脚本、FFmpeg 许可证文本，以及可选 libsmb2 的固定源码、会话策略补丁和许可证文本。上述 staging 保留本次 FFmpeg 重编和 K-16/N-09 桥实际使用的对象与链接参数。 [FFmpeg 9.0.2 源码归档](https://ffmpeg.org/releases/ffmpeg-9.0.2.tar.xz) [FFmpeg 上游许可说明](https://ffmpeg.org/legal.html) [当前 SBOM 与许可证位置](../native/SBOM-draft.md)

arm64 证据覆盖主机打包与验签，x86_64 证据覆盖 SDK 调试包的模拟器重装与库加载。真实设备的安装、启动、加载替换库和同包升级仍需 arm64 可启动测试包，以及目标设备或分发渠道接受的签名证书和 profile。发行签名和更新身份由产品 release 流程管理，使用者自行重包后的签名取决于自己的签名身份与获准使用的 profile。 [K-40 签名与设备验收](../research/12-build-native.md#k-40-hap-打包--签名--agc--ci) [OpenHarmony SDK 签名指南](https://github.com/openharmony/docs/blob/master/en/application-dev/security/hapsigntool-guidelines.md)

G-E4 保持 OPEN。发行构建还要归档与最终二进制对应的对象及静态库清单、最终 NOTICE、源码获取方式与发行版重链接说明，并取得法务书面结论。 [G-E4 门禁](../GATES.md) [K-37 发行材料](../research/12-build-native.md#k-37-ffmpeg-lgpl-构建配置)

[^sdk]: [OpenHarmony SDK 签名工具与示例材料](https://github.com/openharmony/developtools_hapsigner)
