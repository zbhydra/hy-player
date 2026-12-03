# T-08 播放诊断导出

2026-11-23，API 26 x86_64 手机模拟器通过 SDK 调试签名 HAP 验证详细播放诊断保存。Hvigor 构建耗时 21.865 秒，构建前后的 2,041 项输入清单一致，SHA-256 为 `017d0308df9e3383b353cfe76d32e81aaedaaf0e3e9a44ab755337110307db9a`。签名 HAP 为 10,855,096 字节，SHA-256 为 `a6c3f2b3c661511b0dff602af0c1a3d3b2560b5d58a296fe363b757a6b9afd6d`。[调试签名 HAP](artifacts/t08-a6c3f2b3-signed.hap)

## 模拟器保存

对本地合成视频执行定位，AVPlayer 请求及回报均为 6,471 ms。进入设置中的播放诊断，选「详细」并通过系统保存选择器写入 `hyplayer-playback-diagnostics.zip`。应用提示保存成功。取回的 741 字节 ZIP 完成解压与 CRC 校验，SHA-256 为 `a510250c0b091d22c022d54f56dcba9b70dc6cc9c3b2f89e25e157eab1ac455d`。

ZIP 含 `manifest.json`、`device.json` 和 `playback.jsonl`。清单标记为 `detailed`，播放记录为 1 条摘要加 10 条状态或定位事件。对合成文件名、原始 URI／路径和私有原始字段的检测均为 false。已清除测试媒体和设备导出文件并停止模拟器。归档保留当时生成的校验摘要与文件哈希。[导出校验摘要](artifacts/t08-export-check.json) · [校验清单](artifacts/t08-SHA256SUMS.txt)

## 详细模式说明修复

上述装机中，详细模式选中后，预览说明仍显示「播放摘要。」。同轮独立宿主验证覆盖 Picker 授权返回、切路由与锁定后的权限处理、写入不足及取消。后续页面修正已合入，页面源码 SHA-256 为 `5adb9032bec5243c4c8c95dcc333745306e407876caafc69b427aef735c86637`。宿主验证基础／详细切换和事件数更新，隔离 SDK 构建的未签名 HAP SHA-256 为 `8a90045fea83b8b9633ae15042a2c38bb90f7bcd658cbe332bb12fc5213af009`。

### 预览装机复验 · 4be38724

2026-11-23，API 26 x86_64 手机模拟器以 SDK 验签后主包保数据安装。Hvigor 构建耗时 13.596 秒，前后 2,044 项输入清单一致，SHA-256 为 `bb66efc18d3a10b893fdccbc8c173e654ec46187db892cefed7e15541d5522ef`。清单包含上节的页面修正。签名 HAP 为 10,902,567 字节，SHA-256 为 `4be3872474b78d6881f8ed5018f01ee8a3c3cab38b9faaa66026d902f1056872`。[调试签名 HAP](artifacts/t08-n18-4be38724-signed.hap)

从设置打开播放诊断，依次选择基础、详细、基础。三次均在 `playback.jsonl` 行读取同一说明 Text 节点，行标题与说明的无障碍 ID 分别为 602、603。说明依次显示「播放摘要。」「播放摘要和 0 条近期记录。」「播放摘要。」，关闭了上一装机包的说明滞后问题。该装机覆盖预览，详细 ZIP 保存见本页 `a6c3f2b3` 记录。[去敏复验摘要](artifacts/t08-n18-preview-save-check.json) · [校验清单](artifacts/t08-n18-SHA256SUMS.txt)

真实故障日志与跨应用分享 D 待验收。[功能与验收范围](../research/13-testing-accessibility-i18n.md)
