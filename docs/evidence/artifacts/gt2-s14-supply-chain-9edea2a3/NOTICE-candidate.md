# S-14 v2 独立探针 NOTICE 候选

适用包为 com.hyplayer.s14assprobe 1.0.0，签名 HAP SHA‑256 为 9edea2a3f94b7af98dadc2b8d94cd0419c9f479318a7e92f272cab18888d36d4。双 ABI 使用相同组件版本。[来源与入包散列](native-provenance.json)

This software is based in part on the work of the FreeType Team.

| 组件 | 许可与随附材料 |
| --- | --- |
| libass 0.17.5 | ISC。保留原版权和许可。探针构建使用 50 项上游公开函数的导出清单及本地链接布局。 [COPYING](licenses/libass-COPYING.txt) |
| FreeType 2.13.3 | 按仓库选择使用 FreeType License（FTL）。BDF 与 PCF 驱动已编入，随附其独立声明。 [上游许可说明](licenses/freetype-LICENSE.txt)、[FTL](licenses/freetype-FTL.txt)、[BDF](licenses/freetype-BDF.txt)、[PCF](licenses/freetype-PCF.txt) |
| HarfBuzz 10.4.0 | 上游称 Old MIT。双 ABI 编入 USE 整形器，保留其 Microsoft 声明。UCD 表取自 Unicode 16.0。 [COPYING](licenses/harfbuzz-COPYING.txt)、[Microsoft USE](licenses/harfbuzz-MS-USE-COPYING.txt)、[Unicode](licenses/unicode-data-LICENSE.txt) |
| FriBidi 1.0.18 | LGPL-2.1-or-later，按共享库装载。生成的字符数据来自 Unicode 18.0.0。S-14 的构建准备调整了生成器使用的 Meson 编译器，库 C 源取自锁定上游。 [LGPL 全文](licenses/fribidi-COPYING.txt)、[UCD 附注](licenses/fribidi-UCD-ReadMe.txt)、[Unicode](licenses/unicode-data-LICENSE.txt) |
| DejaVu Sans 2.37 | 许可包含 Bitstream Vera、Arev 字形声明和 DejaVu 公有领域新增内容。附上游发行档完整文本。 [DejaVu Fonts 许可](licenses/dejavu-LICENSE.txt) |
| OpenHarmony SDK LLVM 15.0.4 | NAPI 包装内有静态 C++、ABI 与异常展开代码。保留 SDK 自带 LLVM NOTICE，发布前核实归档成员及其许可。 [SDK NOTICE](licenses/sdk-llvm-NOTICE.txt) |

包内已有表中前五项的 11 份许可或归属文件。SDK LLVM NOTICE 和本文为外部候选材料。上游源码归档、Meson/CMake 构建入口、导出清单、链接布局和证据散列见来源记录。[来源与构建记录](native-provenance.json)

发行仍需落实 FriBidi 对应源码与构建修改的用户获取路径，核实最终签名 HAP 的库替换或重链接办法，并确认探针包装代码、SDK 内容和最终 NOTICE 的许可。G‑T2 保持 OPEN。[仓库许可选择](../../docs/research/11-security-privacy.md) · [门禁](../../docs/GATES.md)
