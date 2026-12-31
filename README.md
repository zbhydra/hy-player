# HyPlayer

HarmonyOS 媒体播放器。主工程在 [entry](entry/)，会话和播放设备切换在 [core/session](entry/src/main/ets/core/session/)，播放器在 [engine](entry/src/main/ets/engine/)，投屏在 [features/cast](entry/src/main/ets/features/cast/)。

## 本地开发

从项目根目录开始。需要提供 HarmonyOS SDK、Node、Java、ohpm 和 Hvigor 的 DevEco Studio 环境。目标 SDK 和模块以 [build-profile.json5](build-profile.json5) 为准。Windows 另有 [PowerShell 环境脚本](scripts/env.ps1)和 [Git Bash 环境脚本](scripts/env.sh)。

```sh
ohpm install
hvigorw assembleHap --mode module -p product=default -p buildMode=debug --no-daemon
```

仓库不包含个人签名材料。上述命令可生成未签名的调试 HAP。安装和真机验收需要另行签名。

[属性测试](tests/property/run-all.mjs)用 `node tests/property/run-all.mjs` 运行。需要 C++ 编译器和 DevEco 的 TypeScript 工具链，非默认安装位置先核对[测试加载器](tests/harness/ets-loader.mjs)中的查找路径。

## 按问题找资料

- [路线图](docs/ROADMAP.md)、[架构](docs/ARCHITECTURE.md)和[决策记录](docs/DECISIONS.md)解释功能范围和设计取舍。
- [验收台账](docs/GATES.md)记录仍需证据的事项。[交接记录](docs/HANDOFF.md)和[执行记录](docs/EXECUTION_STATE.md)中的设备、路径和结果属于当时的环境。
- 修改项目时遵守[协作约定](AGENTS.md)。

## 历史验收材料

这次移除的 2,718 个文件保存在 [Git 历史](https://github.com/zbhydra/hy-player/tree/8b6fe95c9829677763f8f24351eeaa55dd708512/docs/evidence)。查看单份旧报告可用以下命令，浅克隆需先取得这个提交。

```sh
git show 8b6fe95c9829677763f8f24351eeaa55dd708512:docs/evidence/M2-skip.md
```

运行 `python3 scripts/validate_evidence.py` 检查清单，运行 `python3 scripts/validate_claims.py` 检查声明。新克隆不含旧报告。检查清单通过、没有可核对的结果时，仍不能认定验收通过。

旧报告只说明当时构建的结果。需要核验新版本时，按台账采集当前构建的证据。缺少的材料仍标为未验证，不能用旧截图代替。
