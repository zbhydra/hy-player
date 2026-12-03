# N-18 网络诊断验证

## 当前网络摘要与详情

2026-11-23，API 26 x86_64 手机模拟器完成当前网络摘要与详情隐私的 E 子范围。Hvigor 构建耗时 19.562 秒。SDK 验签后的主包保数据安装并启动。构建前后的 143 项源码清单一致，SHA-256 为 `124b82099ef416ed778b07ed09dedd9f3d784a7d80cb69d7ccaca196f16a1601`。

| 产物 | 字节数 | SHA-256 |
| --- | ---: | --- |
| [未签名 HAP](artifacts/n18-9fc647d8-unsigned.hap) | 10,497,759 | `9fc647d82cdde7aca2ca6c18a81642195daea2d7feb26a034cc9cd40807b4f70` |
| [调试签名 HAP](artifacts/n18-954ac179-signed.hap) | 10,602,023 | `954ac1790c0836b6e24068a5980ebe8bb6f12aa8401781982241b602ba9fbb9f` |

临时同意联网后，从网络页进入「网络诊断」，看到了当前网络摘要。IP 与 DNS 地址默认均隐藏，展开时可见，收起后再次隐藏。归档记录仅保留两字段的可见性。复验后在设置确认恢复仅本地，移除临时布局文件并停止模拟器。[去敏设备摘录](artifacts/n18-device-excerpt.txt) · [校验清单](artifacts/n18-SHA256SUMS.txt)

宿主验证报告记录 8 项通过。设备复跑按中文或英文文案定位控件，该构建的两轮设备操作取得摘要和详情，恢复阶段曾遇到手势超时。[功能与验收范围](../research/08-network-sources.md)

## HTTPS 检测与保存取消

2026-11-23，API 26 x86_64 手机模拟器安装 SDK 验签后的 `c91541b3` 主包。Hvigor 构建耗时 21.333 秒，构建前后的 2,038 项输入清单一致，SHA-256 为 `d11bb0f3d4d547cf80f912c164cfa809d24ae9f1c8a462542a30567d31a88a6f`。签名 HAP 为 10,756,577 字节，SHA-256 为 `c91541b3942f3c526d39fe6c68301cec22606494359c86a8373ca780eec19979`。[调试签名 HAP](artifacts/n18-go-c91541b3-signed.hap)

确认 HTTPS 输入框取得焦点并接收完整地址后，发送一次 SDK 2054 键事件。设备结果如下。

| 检测项 | 结果 |
| --- | --- |
| DNS | 成功，5 ms |
| HTTP HEAD | 成功，608 ms，状态码 200 |
| TCP | 20 ms |
| TLS | 403 ms |

从同一结果打开系统保存选择器，确认显示预期的诊断文件名，取消后回到结果页。该构建验证了从结果页进入保存选择器并取消。计时取自该次模拟器结果。已恢复仅本地设置、清除临时界面布局并停止模拟器。[去敏设备摘录](artifacts/n18-go-device-excerpt.txt) · [校验清单](artifacts/n18-go-SHA256SUMS.txt)

## HTTPS 报告保存 · 4be38724

2026-11-23，API 26 x86_64 手机模拟器保数据安装 `4be38724`。输入框取得焦点后发送一次 SDK 2054 键事件，DNS 为 15 ms，HTTP HEAD 为 518 ms、状态码 200，TCP 为 5 ms，TLS 为 322 ms。这些值来自同一次诊断结果。[调试签名 HAP](artifacts/t08-n18-4be38724-signed.hap) · [构建与输入清单](T08-playback-diagnostics-20261123.md#预览装机复验--4be38724)

通过系统保存选择器在 Download 新建诊断 JSON，读回文件为 410 字节，`schemaVersion` 为 1，含 `network`、`dns`、`head`。原始 URL、IP 和 DNS 数据的检查结果均为 false。已删除本轮新建报告、恢复仅本地并停止模拟器。归档保留设备校验摘要。吞吐、异常连接与完整中英文流程待验。[去敏复验摘要](artifacts/t08-n18-preview-save-check.json) · [校验清单](artifacts/t08-n18-SHA256SUMS.txt)
