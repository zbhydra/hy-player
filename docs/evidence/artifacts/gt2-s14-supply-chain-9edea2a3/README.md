# S-14 v2 签名包供应链核对

2026-11-23 核对的包为 com.hyplayer.s14assprobe 1.0.0，SHA‑256 为 9edea2a3f94b7af98dadc2b8d94cd0419c9f479318a7e92f272cab18888d36d4。前置签名回执记录 SDK 应用与调试配置验签通过。复算签名前 31 个归档成员逐字节相同，签名增加 .pages.info。51 个应用构建输入与来源清单复算一致。包内无申请权限。[完整来源记录](native-provenance.json)

## 入包组件和链接关系

| 组件 | 固定版本 | 双 ABI 中的角色 |
| --- | --- | --- |
| libass | 0.17.5 | libass.so.9，每个 ABI 重验上游 50 个公开函数。动态引用 FreeType、HarfBuzz、FriBidi 和 libc。 |
| FreeType | 2.13.3 | libfreetype.so.6，动态引用 libc。编入 TrueType 变量字体、CID、BDF、PCF。 |
| HarfBuzz | 10.4.0 | libharfbuzz.so.0，动态引用 FreeType 和 libc。WebAssembly、Cairo 关闭，独立 subsetter 未入包。 |
| FriBidi | 1.0.18 | libfribidi.so.0，动态引用 libc。命令行程序关闭，Unicode 18.0.0 表编入。 |
| DejaVu Sans | 2.37 | 一份 TTF 与归属文本，同上游归档逐字节一致。 |
| 探针 | 1.0.0 | libsubtitleass.so 两 ABI、ArkTS 字节码与本地合成 ASS。动态引用四库与三个系统库。 |

三项包外原生动态依赖为 libc.so、libace_napi.z.so 和 libdeviceinfo_ndk.z.so。设备上的版本和公告适用性待核。ArkTS 系统 API 由平台提供。编译 SDK 为 26.0.0.105，包装库使用 SDK LLVM 15.0.4 和 c++_static，ELF 中有 libc++、异常处理和 unwind 定义。链接参数还请求 compiler-rt。候选归档散列已登记，具体归档成员和发行许可待核。Meson、Ninja、Clang 与包签名工具属于构建链。[arm64-v8a CycloneDX 1.6](SBOM-arm64-v8a.cdx.json) · [x86_64 CycloneDX 1.6](SBOM-x86_64.cdx.json)

11 份包内许可或归属同步保存在 licenses 目录。10 份逐字节匹配锁定上游归档，Unicode v3 文本匹配原构建保留的副本。LLVM NOTICE 取自同版 SDK。[NOTICE 候选](NOTICE-candidate.md)

## 公告适用性

版本、构建功能与当前入口均以这份签名包为据。正常装载路径读取包内合成 ASS 与 DejaVu Sans，关闭 ASS 嵌字体提取、系统字体提供与文件选择。实际发行输入与构建仍需核对。[探针包装](../s14-ass-bitmap-app-v2-20261123/app/entry/src/main/cpp/AssBitmapTrack.cpp) · [探针页面](../s14-ass-bitmap-app-v2-20261123/app/entry/src/main/ets/pages/Index.ets)

| 公告 | 精确版本与构建结论 | 证据 |
| --- | --- | --- |
| libass CVE‑2026‑61626、61627 | 0.17.5 包含两项上游修复。签名 ELF 对应此次上游发布和本地链接布局、导出表。 | [上游 0.17.5 发布](https://github.com/libass/libass/releases/tag/0.17.5) |
| libass CVE‑2026‑95127 | 已发布记录点名 0.17.5，双 ABI 均含相关轮廓构建逻辑。Debian 对当前版本标为未修，Ubuntu 公告指向的上游修复在本次可查来源中未获确认。该版本发行前需证明处置。 | [Debian 公告](https://security-tracker.debian.org/tracker/CVE-2026-95127) · [Ubuntu 公告](https://ubuntu.com/security/CVE-2026-95127) |
| FreeType CVE‑2026‑23865 | **影响本包组件。** 上游 2.13.3 命中。两种 ABI 均开启 TrueType GX variation，签名 ELF 定义 tt_var_load_item_variation_store。锁定源码早于 fc85a255…，上游 2.14.2 首修。Debian 的 2.13.3+dfsg-1+deb13u1 包含回移修复。 | [Debian 公告和修复提交](https://security-tracker.debian.org/tracker/CVE-2026-23865) · [Ubuntu USN‑8086‑1](https://ubuntu.com/security/notices/USN-8086-1) |
| FreeType CVE‑2026‑95512 | **受影响的 CID 代码编入本包。** CID 已注册，签名 ELF 定义 cid_face_init、cid_read_subrs。锁定的 2.13.3 早于 f3ca71c9… 修复。Debian 的 deb13u1 仍受影响，deb13u2 回移修复，上游修复进入 2.15.0。 | [Debian 公告和修复提交](https://security-tracker.debian.org/tracker/CVE-2026-95512) · [Ubuntu 公告](https://ubuntu.com/security/CVE-2026-95512) |
| FreeType CVE‑2026‑50811 | 2.13.3 早于 2.14.0 引入点。锁定源码保留 Debian 细项所述的安全回填实现。 | [Debian 引入与修复提交](https://security-tracker.debian.org/tracker/CVE-2026-50811) · [Ubuntu USN‑8562‑1](https://ubuntu.com/security/notices/USN-8562-1) |
| FreeType CVE‑2025‑27363 | 公告范围截至 2.13.0，2.13.3 在范围之外。 | [CVE Program](https://www.cve.org/CVERecord?id=CVE-2025-27363) |
| HarfBuzz CVE‑2026‑113679、113680 | 10.4.0 命中公告版本。所需 WebAssembly shaper 在双 ABI 配置禁用，未进入编译单元和签名 ELF。 | [Debian 113679](https://security-tracker.debian.org/tracker/CVE-2026-113679) · [Debian 113680](https://security-tracker.debian.org/tracker/CVE-2026-113680) |
| HarfBuzz CVE‑2026‑22693、GHSA‑r62p‑jr5f‑3mjm | 版本范围命中。两项描述 subsetter 路径，构建将其编入独立 libharfbuzz-subset。签名包无此 ELF、无 hb_subset_preprocess 定义和动态引用。22693 跟踪记录标注 12.3.0 修复，r62p 修复发行待确认。 | [Debian 22693](https://security-tracker.debian.org/tracker/CVE-2026-22693) · [上游 r62p](https://github.com/harfbuzz/harfbuzz/security/advisories/GHSA-r62p-jr5f-3mjm) |
| HarfBuzz GHSA‑q4gc‑p4hh‑3765 | 版本命中且 UTF 处理代码编入。上游列出 14.0.0 修复。libass 正常路径传入长度大于零的区段，公告另有零长度前提。其他发行调用方待核。 | [上游 q4gc 公告](https://github.com/harfbuzz/harfbuzz/security/advisories/GHSA-q4gc-p4hh-3765) |
| HarfBuzz GHSA‑p965‑5rr7‑9mhq | 10.4.0 位于 ≤11.2.1 范围。HarfBuzz 导出相关消息注册 API。探针和 libass 默认路径未注册 HarfBuzz 调试消息。公告未列发布修复版本。 | [上游 p965 公告](https://github.com/harfbuzz/harfbuzz/security/advisories/GHSA-p965-5rr7-9mhq) |
| HarfBuzz GHSA‑f6q6‑4vjq‑m6j7 | 上游报告针对 fuzz 构建，版本区间、归因与发布修复未知。双 ABI 启用 FreeType 集成，含该回调所处代码，普通产品调用的适用性未知。 | [上游 f6q6 公告](https://github.com/harfbuzz/harfbuzz/security/advisories/GHSA-f6q6-4vjq-m6j7) |
| HarfBuzz CVE‑2024‑56732、CVE‑2023‑25193 | 公告上限为 10.0.1 与 6.0.0。10.4.0 在范围之外，Cairo 集成亦未编入。 | [Debian 56732](https://security-tracker.debian.org/tracker/CVE-2024-56732) · [Debian 25193](https://security-tracker.debian.org/tracker/CVE-2023-25193) |
| FriBidi CVE‑2022‑25308、25309、25310、CVE‑2019‑18397 | 公告固定范围低于 1.0.18，前三项为旧版命令行路径，此探针未构建该程序。上游 1.0.18 同时包含本版公告中的安全与稳健性修复。 | [Debian 组件公告](https://security-tracker.debian.org/tracker/source-package/fribidi) · [上游 v1.0.18](https://github.com/fribidi/fribidi/releases/tag/v1.0.18) |
| DejaVu Sans 2.37 | NVD 对 DejaVu Fonts 的准确关键词返回零条。上游发行与许可确认包内字体。字体文件自身的完整公告覆盖未知，解析组件按各自配置审查。 | [NVD 查询收据](public-metadata.json) · [上游 2.37 发布](https://github.com/dejavu-fonts/dejavu-fonts/releases/tag/version_2_37) |

2026-11-23 14:10 UTC 查询，14:30 UTC 对失败项重试。CVE Program 取到 10/16 项。NVD 返回一项 FreeType CPE 记录和零条 DejaVu Fonts 关键词记录。libass、HarfBuzz、FriBidi 的 NVD CPE 查询及 OSV 通用 PURL 批查询遇到 TLS 读取或握手失败。以上未取得的覆盖保留未知。项目与发行版安全公告给出表中可核的版本记录。[查询收据](public-metadata.json) · [查询脚本](collect-advisories.py)

## 发行待验

用包含上游修复的版本或固定补丁重建 FreeType，核实实际发行 libass 与 HarfBuzz 的公告处置和调用范围，再对最终签名 HAP 复算来源、配置及双 ABI 散列。发行仍需补最终 NOTICE、FriBidi 对应源码获取方式和重链接复验及许可审查。G‑T2 保持 OPEN。[门禁台账](../../docs/GATES.md) · [仓库 SBOM 草稿](../../docs/native/SBOM-draft.md)

## 本地复核

在仓库根目录用同版 OpenHarmony SDK 离线重新计算。两份清单沿用仓库 B28 的 CycloneDX 1.6 schema。

~~~powershell
$s14Audit = '.tmp/gt2-s14-supply-chain-20261123'
$s14Sdk = 'E:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony'
python -X utf8 -B "$s14Audit/s14_sbom.py" --sdk-native "$s14Sdk/native" --check
node "$s14Audit/validate-cdx.cjs" "$s14Sdk/ets/build-tools/ets-loader"
~~~

两项复核已通过。[复核记录](verification.log) · [证据 SHA-256](SHA256SUMS)
