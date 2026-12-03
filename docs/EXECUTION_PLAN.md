# HyPlayer 执行计划（Hydra）

> 版本: v1.0
> 更新: 2026-11-10
> 依据: `docs/ROADMAP.md` v1.2、`docs/ARCHITECTURE.md` v1.1、`docs/DECISIONS.md` ADR-001..011、`docs/GATES.md`
> 定位: 个人使用/内部测试；HarmonyOS 6.0+（compatible 20 / target 26）；无真机，先 API26 x86_64 模拟器。
> 原则: 文档级已 PASS_WITH_GATES；19 个证据门禁 OPEN。未关闭门禁对应功能必须 feature-flag 关闭或标“未验收”，不得虚报完成。

## 1. 执行波次与依赖

```
W0 环境/骨架/可视化验收设施
  ├─ E0.1 安装 make/nasm + 构建 env 脚本
  ├─ E0.2 创建/启动 API26 phone AVD
  ├─ E0.3 HarmonyOS 工程骨架 + 最小 AppShell
  ├─ E0.4 unsigned HAP 构建 + 模拟器安装启动
  └─ E0.5 视觉验收基线（截图/设备矩阵/Reviewer 协议）
        │
W1 M0.5 Spike（可并行）
  ├─ S1 FFmpeg base + libsmb2/libcurl 构建（依赖 E0.1）
  ├─ S2 AVPlayer 能力探测/本地+HTTP 播放（依赖 E0.3）
  ├─ S3 SurfaceLease/旋转/PiP 生命周期（依赖 E0.3）
  ├─ S4 本地 Samba/WebDAV/DLNA 协议冒烟（依赖 E0.1/E0.3）
  └─ S5 视觉/动效/自适应壳层基线（依赖 E0.3/E0.5）
        │
W2 M1-C 可信播放器（P0；F1 先定接口，其余并行）
  ├─ F1 Engine A 播放核心：AVPlayer 状态机/本地/HTTP/HLS/错误恢复
  ├─ F2 播放器 UI/手势/OSD/锁屏/单手/无障碍
  ├─ F3 字幕：SRT/VTT/ASS basic/双字幕/编码/延迟/防重叠
  ├─ F4 媒体库/文件/历史/继续/收藏/播放列表
  ├─ F5 设置/主题/深浅色/i18n/动效分级
  ├─ F6 AVSession/后台/PiP/音频焦点
  └─ F7 性能埋点/诊断/证据设施
        │
W3 M2 差异化（按门禁拆批）
  ├─ N1 WebDAV/SMB/DLNA 浏览与播放（G-E2/G-E5/G-E7 门禁）
  ├─ N2 投屏 mediaUri + LAN 代理（G-E1/G-E5/G-E7/G-E10）
  ├─ N3 PGS/VobSub/libass 完整字幕（G-T2/G-T3）
  ├─ N4 EQ/音频延迟/音量/夜间/EAC3 直通实验
  ├─ N5 海报墙/TMDB/NFO/跳过片头/WiFi 传输/下载
  └─ N6 平板/折叠完整、隐私锁完整、儿童锁
        │
W4 M3 长尾/生态
  ├─ TV（独立设备验收）
  ├─ 云盘/媒体服务器/跨设备/DLNA server
  ├─ 录制/GIF/360/IPTV/远程控制/音乐模式
  └─ RTSP/RTMP/FTP/SFTP/NFS（G-E3 门禁，默认不构建 net 变体）
```

## 2. 任务卡格式

每个 worker 任务必须写：

- **ID/名称**：如 `W2-F1.1`
- **范围**：只允许改哪些文件/目录
- **依赖**：前置任务/门禁
- **验收**：构建、功能用例、视觉截图、设备矩阵、证据等级 E/D/C
- **不做**：明确范围外
- **交付**：代码/文档/截图/测试报告

Reviewer 必须独立于 worker，读取实际代码与产物，不接受 worker 自述。

## 3. 视觉验收协议

每个 UI 任务必须提供：

1. 模拟器截图（phone 竖屏/横屏；tablet；foldable 展开/折叠；2in1 如可创建）
2. 深浅色各一组（至少 phone）
3. 播放器页：控制层显示/隐藏、加载/错误、字幕双轨、长标题/长文件名
4. 检查：溢出/截断、安全区/刘海、触控目标 ≥44vp、对比度、焦点顺序、动效降级
5. Reviewer 使用图像读取能力逐张检查，不接受“代码看起来对”。

设备矩阵（先模拟器，真机后补）：
- phone 360×800vp 竖屏/横屏
- tablet 840×1280vp
- foldable 折叠 360vp / 展开 840vp
- 2in1 窗口 1280×800
- 若 DevEco 只能建 phone AVD，用 Previewer/窗口 resize/设备配置补齐，并标注“模拟器近似，真机未验收”。

## 4. 并行与所有权

- W0：E0.1/E0.2 可并行；E0.3 与 E0.1/E0.2 并行；E0.4 依赖 E0.2/E0.3；E0.5 依赖 E0.4。
- W1：S1 与 S2/S3/S5 可并行；S4 依赖 S1。
- W2：F1 先冻结 `PlaybackEngine`/`MediaSpec`/`PlayerState` 接口；之后 F2/F3/F4/F5/F7 可并行；F6 依赖 F1/F2。
- 文件所有权按模块划分；同一文件同一时间只允许一个 worker 修改。
- 独立任务尽量并行；有依赖的任务用集成卡收口。

## 5. 门禁与完成口径

- `G-E1..G-E9` / `G-T1..G-T10` OPEN 期间，对应功能默认开关关闭、入口隐藏或标“未验收”；不得把代码存在当验收通过。
- D 项必须有真机证据；C 项必须有设备能力探测 + 降级。无真机时最多到 M1-C。
- 每个 wave 结束跑：`assembleHap`、单元/功能用例、视觉矩阵、回归；更新 `docs/ROADMAP.md` 状态与进度日志。
- 全 roadmap 完成 = 所有 P0/P1 功能有 E 证据；D/C 项有真机/能力证据或明确书面 no-go；不允许用“代码写完”替代验收。

## 6. 第一批执行（W0）

| 任务 | 内容 | 依赖 | 并行 |
|---|---|---|---|
| E0.1 | 安装 make/nasm/MSYS2；写 `scripts/env.ps1`/`env.sh` | 无 | 与 E0.2/E0.3 |
| E0.2 | 创建 API26 phone AVD；启动；`hdc list targets` | 无 | 与 E0.1/E0.3 |
| E0.3 | 工程骨架：AppScope/entry/build-profile/hvigor/module.json5/Index 最小页 | 无 | 与 E0.1/E0.2 |
| E0.4 | unsigned HAP 构建、安装、启动、日志 | E0.2,E0.3 | 串行 |
| E0.5 | 截图/视觉基线/设备矩阵脚本；Reviewer 检查 | E0.4 | 串行 |

E0 通过后进入 W1。
