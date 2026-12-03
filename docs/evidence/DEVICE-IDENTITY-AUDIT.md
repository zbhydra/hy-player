# 设备身份审计（DEVICE-IDENTITY-AUDIT）

> 状态：**ready_for_review**
> 时间：2026-11-13 10:14（本地时间）
> 范围：只读审计当前模拟器/AVD/hdc 身份，交叉核对 `docs/evidence` 下引用 phone/tablet/foldable/2in1 的证据与截图。
> 约束：未修改代码或旧证据；未安装/启动/停止/旋转/截图；未占用 10020/10021 做功能测试，仅做只读属性查询（`param get`、`bm get -u`、`hidumper`、`list targets -v`）。
> 本文件是本次审计唯一新增文件。

## 0. 结论摘要

1. **当前 5 个在线 target 已全部绑定到确定 AVD**：10020=M0_Phone_Land（phone）、10021=M1_2in1（2in1）、10055=M0_Tablet（tablet）、10057=M0_Foldable（foldable）、5559=Mate 90 Pro（phone）。每个绑定都有 UDID 内嵌 AVD uuid 作为强证据。
2. **5559 当前是 Mate 90 Pro phone，不是 foldable**：UDID `...602A8A1C3A9C4383882D8D6C24E024F8...` 与 `Mate 90 Pro` 的 uuid `602a8a1c-3a9c-4383-882d-8d6c24e024f8` 一致；分辨率 1280x2832，density 560，API 26。当前 foldable 在 **10057**（M0_Foldable）。
3. **5559=foldable 在历史时间窗内确实成立**：2026-11-10 09:11 至 2026-11-12 14:57 前，M0_Foldable 绑定 5559（`qemu.log` 有 `listen bridge socket port 5559`），E0.5/F2/F4F5/M1C/S3 的 foldable 截图也是 1080x2444/2210x2416，和该窗口一致。**不能把早期文档一概判为错标**；错标风险来自把旧端口标签沿用到 2026-11-12 14:57 之后。
4. **证据未发现伪造**：抽查的 DEVICE-LAB 4/4 张 PNG SHA-256 与文档一致；M1Cv2 44/44 张截图的尺寸、字节数、SHA-256 与 `screenshot-inventory.txt` 一致；全量 389 张证据图未发现“文件名设备类型 ↔ 分辨率”直接冲突。
5. **确认的标签风险**：
   - `DEVICE-LAB.md` 把离线 5555 写成“既有 phone”、5557 写成“既有 tablet”，与最后一次有 UDID 的清单相反（5555=tablet/M0_Tablet，5557=foldable/M0_Foldable）；属未实测的旧映射沿用。
   - `F11-openwith-share-privacy.md` 在 2026-11-12 16:29 仍把 5557/5559 叙述为 tablet/foldable；该时刻实际为 5557=foldable、5559=phone。其截图本身来自 10001 与 5555，未受影响。
   - `screenshots/F7/F7-5559-local-playing.png`、`F7-5559-speed-sheet.png` 是 2210x2416 的 foldable 图，但 F7 文档声明“未使用 5559”，且两张图未被任何文档引用；属孤儿证据，不能用作 F7 phone 指标证据。
6. **根因**：所有 AVD 的 `config.ini` 都是 `hw.hdc.port=notset`，端口由启动参数或自动分配决定。5555/5557/5559 在 2026-11-12 中午前后发生过重排，导致同一端口在不同时间代表不同类型/AVD。后续必须用 **UDID + AVD uuid + deviceType + 分辨率** 做身份断言，不能只用端口。
7. **后续建议**：10020（phone 横屏/竖屏）与 10021（2in1）可直接复用；tablet/foldable 已有正确的 M0_Tablet@10055、M0_Foldable@10057，无需重建 AVD；需固定端口、固定命名、启动前做 UDID 预检。

## 1. 当前设备映射

### 1.1 在线 hdc target（2026-11-13 10:14）

来源：`hdc list targets -v`、`param get`、`bm get -u`、`hidumper -s RenderService -a screen`、`Emulator.exe -list -details`、各 AVD `config.ini`。

| 端口 | 状态 | AVD | deviceType（AVD/系统） | productModel / deviceModel | 分辨率（运行态） | density（AVD 配置） | API | ABI | UDID |
|---|---|---|---|---:|---|---:|---|---|---|
| `127.0.0.1:10020` | Connected | `M0_Phone_Land` | phone / phone | Pura X View / PHEMU-FD00 | 1320x2232（应用内横屏时 2232x1320） | 480 | 26 | x86_64 | `454D55057494E05838360CB6B661D1FC04F3EA0189FD40656032500000000000` |
| `127.0.0.1:10021` | Connected | `M1_2in1` | 2in1 / 2in1 | MateBook Pro / PCEMU-FD00 | 3120x2080 | 304 | 26 | x86_64 | `454D55057494E0583836017529D57FC874984967F0D50C62F593600000000000` |
| `127.0.0.1:10055` | Connected | `M0_Tablet` | tablet / tablet | MatePad Pro 13 / PADEMU-FD00 | 2880x1920 | 320 | 26 | x86_64 | `454D55057494E058383603F881AD57C914CADA85BC8E800C7733300000000000` |
| `127.0.0.1:10057` | Connected | `M0_Foldable` | foldable / **phone**（系统属性值，见 §1.4） | Mate X7 / PHEMU-FD01 | 展开 2416x2210（当前运行方向；配置原生 2210x2416），折叠 cover 1080x2444 | 500 | 26 | x86_64 | `454D55057494E05838360E8B9829757CF4F289B19AE93CD7A9D0500000000000` |
| `127.0.0.1:5559` | Connected | `Mate 90 Pro` | phone / phone | Mate 90 Pro / PHEMU-FD00 | 1280x2832 | 560 | 26 | x86_64 | `454D55057494E05838360602A8A1C3A9C4383882D8D6C24E024F800000000000` |

补充：

- `hdc list targets`（不带 `-v`）只显示上述 5 个在线 target。
- `M0_Foldable` 的 `hidumper` 同时报告 `screen[0]`（展开，2416x2210，亮）与 `screen[1]`（cover，1080x2444，灭），`hw.lcd.number=2`，是 foldable 的双屏证据。
- `M0_Phone_Land` 当前运行态为 1320x2232；其 2232x1320 横屏由应用内 `setPreferredOrientation(LANDSCAPE)` 实现，不是面板原生分辨率。
- density 均取自 AVD `config.ini` / `Emulator -list -details`；运行态 density 无法用 `wm` 或已探测的 `param` 键取得（见 §1.4）。

### 1.2 离线 hdc 条目与最后可信身份

`hdc list targets -v` 还会显示 3 个 Offline 条目。它们不是当前可用设备，但会干扰“取第一个 target”的脚本。

| 端口 | 状态 | 最后可信身份 | UDID（历史） | 说明 |
|---|---|---|---|---|
| `127.0.0.1:10001` | Offline | `Mate 80 Pro` phone，API 24，1280x2832 | `454D55057494E0583836040622BB08FD84DF3B9814A3EEF3C7FF400000000000` | UDID 来自 `M1Cv2/logs/device-udids.txt`（2026-11-12）；当前 AVD `isRunning=false` |
| `127.0.0.1:5555` | Offline | `M0_Tablet` tablet，API 26，2880x1920 | `454D55057494E058383603F881AD57C914CADA85BC8E800C7733300000000000` | 2026-11-12 12:02 起为 tablet；更早（≤11:22）曾是 Mate 90 Pro phone |
| `127.0.0.1:5557` | Offline | `M0_Foldable` foldable，API 26，展开 2210x2416 | `454D55057494E05838360E8B9829757CF4F289B19AE93CD7A9D0500000000000` | 2026-11-12 14:57 起为 foldable；更早曾是 M0_Tablet tablet |

### 1.3 全部 AVD 注册表（`Emulator.exe -list -details` / `lists.json` / config.ini）

| AVD | 类型 | productModel | 分辨率 | density | API | 运行状态 | 端口 | AVD uuid |
|---|---|---|---:|---:|---:|---|---|---|
| `M0_Phone_Land` | phone | Pura X View | 1320x2232 | 480 | 26 | 运行中 | 10020 | `cb6b661d-1fc0-4f3e-a018-9fd406560325` |
| `M1_2in1` | 2in1 | MateBook Pro | 3120x2080 | 304 | 26 | 运行中 | 10021 | `17529d57-fc87-4984-967f-0d50c62f5936` |
| `M0_Tablet` | tablet | MatePad Pro 13 | 2880x1920 | 320 | 26 | 运行中 | 10055 | `3f881ad5-7c91-4cad-a85b-c8e800c77333` |
| `M0_Foldable` | foldable | Mate X7 | 折叠 1080x2444 / 展开 2210x2416 | 500 | 26 | 运行中 | 10057 | `e8b98297-57cf-4f28-9b19-ae93cd7a9d05` |
| `Mate 90 Pro` | phone | Mate 90 Pro | 1280x2832 | 560 | 26 | 运行中 | 5559 | `602a8a1c-3a9c-4383-882d-8d6c24e024f8` |
| `Mate 80 Pro` | phone | config 写 `Mate 90 Pro`（见 §1.4） | 1280x2832 | 560 | 24 | 未运行 | 无（历史 10001） | `40622bb0-8fd8-4df3-b981-4a3eef3c7ff4` |
| `Mate 60 Pro` | phone | config 写 `Mate 90 Pro`（见 §1.4） | 1280x2832 | 560 | 20 | 未运行 | 无 | `4bee1bdf-0469-4d8b-a16e-947cc18be90f` |
| `Huawei_Wearable` | wearable | MCHEMU-AL00CN | 466x466 | 320 | 20 | 未运行 | 无 | `526ea914-3648-4657-a1d9-141f2fbf7ab0` |

说明：

- `Emulator.exe -list -details` 与 `lists.json` 对 5 个运行实例均返回 `isRunning=true`；Mate 60 Pro、Mate 80 Pro、Huawei_Wearable 为 `false`。
- `M0_Phone_Land` 的 `productModel=Pura X View`，`deviceModel=PHEMU-FD00`；不要仅凭 `deviceModel` 把它与 Mate 90 Pro 混淆，二者分辨率/UDID 不同。
- `Mate 80 Pro` 与 `Mate 60 Pro` 的 `config.ini`/`lists.json` 中 `productModel` 都写着 `Mate 90 Pro`，这是克隆配置留下的值，不能作为身份依据；应以 AVD 名称 + uuid + API/软件版本为准。
- `Huawei_Wearable` 不属于本次 phone/tablet/foldable/2in1 验收范围，仅列出以保持注册表完整。

### 1.4 身份锚点与限制

1. **UDID 内嵌 AVD uuid**：本机 UDID 形如 `454D55057494E0583836` + `0` + 32 位 AVD uuid hex + 补零。已逐项核对：
   - 10020 中段 `cb6b661d1fc04f3ea0189fd406560325` = `M0_Phone_Land` uuid。
   - 10021 中段 `17529d57fc874984967f0d50c62f5936` = `M1_2in1` uuid。
   - 10055 中段 `3f881ad57c914cada85bc8e800c77333` = `M0_Tablet` uuid。
   - 10057 中段 `e8b9829757cf4f289b19ae93cd7a9d05` = `M0_Foldable` uuid。
   - 5559 中段 `602a8a1c3a9c4383882d8d6c24e024f8` = `Mate 90 Pro` uuid。
   这是当前最强的运行时身份证据，优先于端口、`const.product.model`（统一返回 `emulator`）和 AVD 显示名。
2. **foldable 的系统 deviceType 是 `phone`**：10057 的 `const.product.devicetype` 返回 `phone`，不能据此把它判为普通 phone。判定 foldable 应使用 AVD `config.ini` 的 `deviceType=foldable`、`hw.lcd.number=2`、双屏分辨率与 Mate X7 `productModel`。
3. **density 不是运行态实测**：该镜像没有 `wm`；`const.product.density` 等参数键不存在；`hidumper RenderService/DisplayManagerService` 未暴露 density。表中 density 全部来自 AVD `config.ini` 与 `Emulator -list -details`，与文档口径一致，但不应写成“运行时验证”。
4. **foldable 方向记法**：配置原生展开为 2210x2416，当前 RenderService 报告 2416x2210（旋转 90°）；E0.5 已记录同一现象。截图尺寸以 PNG 实际像素为准，验收时应同时接受 `2210x2416` / `2416x2210` / `1080x2444` / `2444x1080` 四种 foldable 形态尺寸。
5. **端口不是身份**：所有 `config.ini` 均为 `hw.hdc.port=notset`；5555/5557/5559 在 2026-11-12 期间发生过重排。端口只能作为本次会话的寻址方式，不能写进长期结论。

## 2. 证据交叉核对

### 2.1 判定口径

- **可信**：文档声明 + 截图实际分辨率 + 原始设备/日志证据一致；或 UDID/AVD uuid 直接匹配。
- **存疑**：主要证据支持，但端口→AVD 的采集时绑定或逐张 UDID 元数据缺失/不一致。
- **错标**：声明与同一时间窗内更权威的记录（UDID、deviceType、config、原始 layout bounds）矛盾。
- **无法验证**：设备离线、原始记录缺失或截图未被任何文档引用，无法确认也无法证伪。

### 2.2 分辨率 → 设备类矩阵（全量 389 张证据图）

| 分辨率 | 数量 | 对应设备类 | 说明 |
|---|---:|---|---|
| 1280x2832 / 2832x1280 | 239 + 13 | phone 1280 类 | Mate 90 Pro（当前 5559）；Mate 60/80 同分辨率，单靠截图不能区分个体 |
| 1320x2232 / 2232x1320 | 2 + 2 | M0_Phone_Land phone | Pura X View；仅 DEVICE-LAB 使用 |
| 2880x1920 | 68 | M0_Tablet tablet | MatePad Pro 13；当前 10055 |
| 2560x1600 | 1 | tablet 历史配置 | E0.4 截图；后续被外部改为 2880x1920 |
| 3120x2080 | 4 | M1_2in1 2in1 | 仅 DEVICE-LAB（PNG/JPEG 成对） |
| 1080x2444 / 2444x1080 | 17 + 2 | M0_Foldable 折叠 | 当前 10057 cover |
| 2210x2416 / 2416x2210 | 33 + 8 | M0_Foldable 展开 | 当前 10057 展开；方向可能相差 90° |

全量文件名关键词检查未发现“foldable/tablet/2in1/phone 文件名 ↔ 分辨率”直接冲突。唯一例外是 F7 目录中未被引用的 foldable 图（见 §2.4）。

### 2.3 端口身份时间线（关键）

| 时间窗 | 5555 | 5557 | 5559 | 证据 |
|---|---|---|---|---|
| 2026-11-10 至 2026-11-12 12:02 前 | Mate 90 Pro phone | M0_Tablet tablet | M0_Foldable foldable | `Mate 90 Pro/Log/qemu.log` 多次 `listen ... 5555`；`M0_Tablet/qemu.log` 2026-11-10 `5557`；`M0_Foldable/qemu.log` 2026-11-10 `5559`；M1C `m1cfinal-launch-5557-layout.txt`（2880 宽）与 `m1cfinal-launch-5559-layout.txt`（2210 宽，底部 Tabs） |
| 2026-11-12 12:02–14:56 | M0_Tablet tablet | 空闲/不确定 | M0_Foldable foldable | `M0_Tablet/qemu.log` 2026-11-12 12:02/12:14 `listen ... 5555`；F8 phone 图 11:13–11:22，tablet 图 13:08；F11 tablet 图 13:17–13:24；F12 tablet 图 15:37 |
| 2026-11-12 14:57 起 | M0_Tablet tablet | M0_Foldable foldable | Mate 90 Pro phone | `Mate 90 Pro/qemu.log` 14:57 `5559`；`M0_Foldable/qemu.log` 14:57 `5557`；M1Cv2 `devices.txt`/`device-udids.txt`（2026-11-12） |
| 2026-11-13 10:00 起（当前） | Offline（历史 tablet） | Offline（历史 foldable） | Mate 90 Pro phone | 本次 `hdc list targets -v`；M0_Tablet 10055、M0_Foldable 10057 |

结论：**同一端口在不同时间窗代表不同 AVD**。E0.x/S2/S3/F1/F2/F4F5/M1C/F10a 的早期标签在其采集时成立；F8/F11/F12/M1Cv2 的后期标签在后期成立；跨时间窗复用端口标签会错标。

### 2.4 证据风险清单

| ID | 文档/截图 | 声称 | 交叉核对 | 判定 | 影响与处理 |
|---|---|---|---|---|---|
| A1 | `DEVICE-LAB.md` §1（行 27–28） | 离线 5555 = “既有 phone”，5557 = “既有 tablet” | 最后有 UDID 的清单（M1Cv2）显示 5555=M0_Tablet、5557=M0_Foldable；两端口在 DEVICE-LAB 写作时均 Offline，未实测 | **错标（叙述）/无法验证** | 仅叙述，未用于截图；后续文档应改为“5555 最后已知 tablet、5557 最后已知 foldable”，或直接不写身份 |
| A2 | `F11-openwith-share-privacy.md` 行 29 | “5557/5559 ... tablet/foldable” | 文档 2026-11-12 16:29；该时刻 5557=M0_Foldable、5559=Mate 90 Pro phone | **存疑/叙述错标** | 实际截图来自 10001 phone 与 5555 tablet，尺寸正确，证据不受影响；只需修正叙述 |
| A3 | `screenshots/F7/F7-5559-local-playing.png`、`F7-5559-speed-sheet.png` | 未在 F7 文档中引用；F7 文档明确“未使用 5559” | 两图均为 2210x2416 foldable；mtime 2026-11-12 00:37；全仓库检索无引用、无同 SHA 文件 | **无法验证/孤儿证据** | 不得用作 F7 phone 指标证据；若需保留，应移入独立目录或标注“foldable 孤儿图，来源未确认” |
| A4 | E0.4/E0.5/S2/S3/F1/F2/F4F5/M1C/F10a 中“5559=foldable” | 5559 为 foldable | 采集时在 2026-11-10 至 2026-11-12 上午窗口内，qemu log 与分辨率均支持 | **可信（历史窗口）** | 当前不可复用；任何新证据不得再把 5559 写成 foldable |
| A5 | M1Cv2 `phone5559-*` | 5559 为 phone | 1280x2832；UDID 602A...=Mate 90 Pro；M1Cv2 `devices.txt` 明确 phone | **可信** | 与用户示例一致：5559 实为 Mate 90 Pro phone，不是 foldable |
| A6 | `E0.4-build-install-launch.md` / `E0.4-tablet.png` | tablet 5557，2560x1600 | 截图 2560x1600；E0.5 记录 10:16 被外部改为 2880x1920 | **可信（历史配置）** | 非错标，但当前 M0_Tablet 已是 2880x1920；复现 E0.4 需改回旧配置，不建议 |
| A7 | 各文档中的端口级设备标签（无 UDID） | 如“5555 phone”“5557 tablet” | 分辨率与设备类一致，但逐张截图无 UDID 元数据 | **可信（类）/无法唯一到 AVD 个体** | 低风险；后续验收应记录 UDID，避免同类同分辨率 AVD 混淆 |
| A8 | 各文档 density 值 | 480/500/560/320/304 | 与 AVD config 一致；运行态无法查询 | **可信（配置来源）/无法运行时验证** | 不要写成“实测 density”；在证据头注明来源为 config.ini |
| A9 | `F4F5-shell-library-settings.md` 行 6 / `E0.5` 折叠展开记法 | 展开 2416x2210 vs 2210x2416 | 截图实际 2210x2416；RenderService 可报 2416x2210 | **存疑（方向记法）** | 非设备错标；验收时按 PNG 实际尺寸与折叠状态记录 |
| A10 | `DEVICE-LAB.md` “当前同时运行 5559/10020/10021 三个模拟器” | 3 个运行实例 | 本次实测 5 个运行实例（另加 10055/10057） | **存疑（状态已漂移）** | 写作时状态；不影响 10020/10021/5559 身份结论 |

### 2.5 逐文档核对结果

| 文档 | 设备声明 | 截图分辨率核对 | 结论 |
|---|---|---|---|
| `E0.2-avd.md` | 5555 = Mate 90 Pro phone，1280x2832，API26 | 无截图或与 E0.5 一致 | 可信（历史） |
| `E0.4-build-install-launch.md` | 5555 phone 1280x2832；5557 tablet 2560x1600 | `E0.4-phone.png` 1280x2832；`E0.4-tablet.png` 2560x1600 | 可信（历史配置） |
| `E0.5-visual-baseline.md` | 5555 phone；5557 tablet 2880x1920；5559 foldable 1080x2444/2210x2416 | 6 张全部匹配；文档已记录 tablet 分辨率变更与 foldable 90° 记法 | 可信（历史） |
| `S2-avplayer-probe.md` | 5555 phone 1280x2832 | 截图 1280x2832 | 可信（历史） |
| `S3-surface-lease-pip.md` | 5555 phone；5559 foldable | phone 1280x2832；foldable 1080x2444/2210x2416/2416x2210 | 可信（历史） |
| `F1-engine-a.md` | 5555 phone 1280x2832 | phone 1280x2832/2832x1280 | 可信（历史） |
| `F2-player-ui.md` | 5555/10001 phone；5557 tablet；5559 foldable | 1280x2832/2832x1280；2880x1920；1080x2444/2210x2416 | 可信（历史） |
| `F3-subtitles.md` | 10001 phone API24；5555 仅安装 | 全部 1280x2832 | 可信 |
| `F4-resume-fix.md` | 5557 tablet 2880x1920 | 5 张均 2880x1920；M1C 06:55 layout 佐证 5557 当时为 2880 宽 tablet | 可信（历史） |
| `F4F5-shell*.md`、`F4F5-library.md` | 5555 phone/5557 tablet/5559 foldable；10001 phone API24 | 1280x2832、2880x1920、1080x2444/2210x2416 | 可信（历史） |
| `F6-session-background.md` | 10001 phone API24 | 1280x2832 | 可信 |
| `F7-metrics.md` | 5555 phone；声明未使用 5559 | 正文指标来自 5555；目录中另有 2 张未引用 foldable 图 | 正文可信；孤儿图存疑（A3） |
| `F8-network-sources.md` | 5555 先 phone 后 tablet；10001 phone API24 | phone 图 1280x2832（11:13–11:22），tablet 图 2880x1920（13:08） | 可信；并明确标注“5555（当时 phone）”，是正确做法 |
| `F10a-advanced-controls.md` | 10001 phone；5555 phone（11:09 一张）；5557 tablet（11:09） | 1280x2832；2880x1920 | 可信（历史窗口） |
| `F11-openwith-share-privacy.md` | 10001 phone；5555 tablet（13:17–13:24） | 1280x2832；2880x1920 | 截图可信；5557/5559 叙述存疑（A2） |
| `F12-codec-capability.md` | 10001 phone API24；5555 tablet（15:37） | 1280x2832；2880x1920 | 可信 |
| `M1C-integration.md` | 5555 phone/5557 tablet/5559 foldable（2026-11-12 06:55） | 1280x2832、2880x1920、2210x2416/2416x2210/2444x1080；layout bounds 佐证 5557=2880 宽、5559=2210 宽 | 可信（历史窗口） |
| `M1Cv2-integration.md` | 5555 tablet/5557 foldable/5559 phone；10001 phone API24 | 44 张尺寸与清单一致；UDID 与 AVD uuid 全部匹配 | **可信（当前参考标准）** |
| `DEVICE-LAB.md` | 10020 phone/10021 2in1/5559 Mate 90 Pro phone | 1320x2232、2232x1320、3120x2080；SHA-256 4/4 匹配 | 主体可信；5555/5557 旧标签错标（A1） |

### 2.6 完整性抽查

- DEVICE-LAB：`devicelab-2in1.png`、`devicelab-2in1-desktop.png`、`devicelab-phone-portrait.png`、`devicelab-phone-landscape.png` 的 SHA-256 与文档 §6 完全一致（4/4）。
- M1Cv2：44 张 PNG 的文件存在性、分辨率、字节数、SHA-256 与 `M1Cv2/logs/screenshot-inventory.txt` 全部一致（44/44）。
- 全量 389 张证据图（PNG/JPEG）已统计尺寸；未发现文件名设备类型与分辨率直接冲突。
- 未对旧证据做任何修改、重命名、移动或删除。

## 3. 后续视觉验收建议

### 3.1 可直接复用的实例

| 实例 | 端口 | 用途 | 复用注意 |
|---|---|---|---|
| `M0_Phone_Land` | 10020 | phone 横屏/竖屏视觉验收 | 当前即为横屏应用内方向；启动/截图前断言 UDID 中段 `CB6B661D1FC04F3EA0189FD406560325`；不要用 `Emulator -rotation` |
| `M1_2in1` | 10021 | 2in1 窗口/桌面视觉验收 | 当前 HyPlayer 为窗口模式（DEVICE-LAB 记录 2090x1394）；启动前断言 UDID 中段 `17529D57FC874984967F0D50C62F5936` |
| `M0_Tablet` | 10055 | tablet 2880x1920 验收 | 当前运行中；断言 UDID 中段 `3F881AD57C914CADA85BC8E800C77333`；res 必须为 2880x1920 |
| `M0_Foldable` | 10057 | foldable 折叠/展开验收 | 当前展开且运行方向 2416x2210；截图前记录 `screen[0]/screen[1]` 与折叠状态；断言 UDID 中段 `E8B9829757CF4F289B19AE93CD7A9D05` |
| `Mate 90 Pro` | 5559 | phone portrait 1280x2832 补充 | 共享实例，可能有其他 worker/Telegram 占用；仅在前台为本应用时截图；断言 UDID 中段 `602A8A1C3A9C4383882D8D6C24E024F8`；**永远标注为 phone** |

不建议复用：10001、5555、5557。它们是当前 `hdc list targets -v` 的 Offline 条目，且历史身份发生过变化，容易误连或误标。

### 3.2 tablet/foldable 是否需要重建

**当前不需要重建。**

- `M0_Tablet` 配置为 tablet / MatePad Pro 13 / 2880x1920 / density 320 / API26，正是当前验收所需。
- `M0_Foldable` 配置为 foldable / Mate X7 / 1080x2444 + 2210x2416 / density 500 / API26，正是当前验收所需。
- 两者均在运行，且 UDID 与 AVD uuid 匹配。

仅在以下情况考虑重建（需用户批准，禁止直接删除现有 AVD/数据）：

1. AVD 配置被外部改动（例如 tablet 又回到 2560x1600/density 360），且无法用现有 `-screen`/重建配置恢复。
2. AVD 镜像或 userdata 损坏，导致无法启动或分辨率异常。
3. 需要与共享/并行 worker 完全隔离的专用验收实例。

若重建，建议创建独立名称并固定端口，例如 `A_Tablet_10055`、`A_Foldable_10057`，启动命令显式带 `-hdcPort`，并在证据中记录新 UDID。不要复用 `M0_Tablet`/`M0_Foldable` 的旧 UDID 断言。

### 3.3 固定端口、UDID 与命名的 SOP

1. **端口规划**（建议写入 DEVICE-LAB 或验收脚本的 manifest）：

   | 用途 | AVD | 固定端口 |
   |---|---|---|
   | phone 横屏/竖屏 | `M0_Phone_Land` | 10020 |
   | 2in1 | `M1_2in1` | 10021 |
   | tablet | `M0_Tablet` | 10055 |
   | foldable | `M0_Foldable` | 10057 |
   | Mate 90 Pro phone（共享） | `Mate 90 Pro` | 5559（保留现状，不迁移） |
   | API24 phone（需要时） | `Mate 80 Pro` | 建议 10024，不使用旧 10001 |
   | API20 phone（需要时） | `Mate 60 Pro` | 建议 10026 |

2. **启动必须显式指定端口**：
   ```bash
   EMU="E:/Program Files/Huawei/DevEco Studio/tools/emulator/Emulator.exe"
   "$EMU" -start "M0_Tablet"   -hdcPort 10055 -bootMode coldboot -noWindow
   "$EMU" -start "M0_Foldable" -hdcPort 10057 -bootMode coldboot -noWindow
   "$EMU" -start "M0_Phone_Land" -hdcPort 10020 -bootMode coldboot -noWindow
   "$EMU" -start "M1_2in1"     -hdcPort 10021 -bootMode coldboot -noWindow
   ```
   不要依赖自动分配；`config.ini` 的 `hw.hdc.port=notset` 不会记住上次端口。

3. **每次验收前做身份预检**（只读）：
   ```bash
   HDC="E:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/toolchains/hdc.exe"
   "$HDC" list targets -v
   "$HDC" -t 127.0.0.1:10055 shell "param get const.product.devicetype"
   "$HDC" -t 127.0.0.1:10055 shell "param get const.ohos.apiversion"
   "$HDC" -t 127.0.0.1:10055 shell "bm get -u"
   "$HDC" -t 127.0.0.1:10055 shell "hidumper -s RenderService -a screen"
   ```
   断言：
   - target 在 `list targets -v` 中为 `Connected`；
   - `devicetype` 与 AVD 配置一致（foldable 例外：系统返回 phone，需结合双屏判断）；
   - UDID 中段包含预期 AVD uuid hex；
   - RenderService 分辨率与验收矩阵一致。
   任一不匹配即中止截图，不要“先拍了再说”。

4. **证据命名与文档头**：
   - 截图名建议包含：功能 + 设备类 + AVD + 端口 + UDID 前 8 位 + 分辨率 + 形态，例如：
     `F13-tablet-M0_Tablet-10055-3F881AD5-2880x1920-normal.png`
     `F13-foldable-M0_Foldable-10057-E8B98297-2416x2210-unfolded.png`
   - 证据文档头必须记录：AVD 名称、端口、UDID、AVD uuid、deviceType、分辨率、density（注明来自 config.ini）、API、采集时间、config.ini mtime/hash。
   - 不要只写端口；端口在重启后可能漂移。

5. **禁止/避免**：
   - 不要使用 `Emulator.exe -rotation`：DEVICE-LAB 记录本机连续两次 `00802003 Emulator crashed`；横屏用应用内 `window.setPreferredOrientation(LANDSCAPE)`。
   - 不要对共享 5559 执行 stop/install/清数据/旋转；若需使用，先只读确认前台与 UDID。
   - 不要把 `hdc list targets` 的第一个结果当作目标；必须 `-t` 显式指定并检查 Connected。
   - 不要用 `const.product.model`（统一为 `emulator`）或 `deviceModel`（多个 AVD 都是 PHEMU-FD00）区分实例。

### 3.4 验收矩阵建议

| 设备类 | AVD/端口 | 期望分辨率 | density | API | 关键断言 |
|---|---|---|---:|---:|---|---|
| phone 横屏 | M0_Phone_Land / 10020 | 2232x1320（应用内旋转） | 480 | 26 | UDID 含 `CB6B661D...`；方向日志 `LANDSCAPE` |
| phone 竖屏 | Mate 90 Pro / 5559 或 M0_Phone_Land / 10020 | 1280x2832 或 1320x2232 | 560/480 | 26 | UDID 含 `602A8A1C...` 或 `CB6B661D...`；标注具体 AVD |
| tablet | M0_Tablet / 10055 | 2880x1920 | 320 | 26 | UDID 含 `3F881AD5...`；宽屏侧轨/多列 |
| foldable 折叠 | M0_Foldable / 10057 | 1080x2444 | 500 | 26 | UDID 含 `E8B98297...`；screen[1] 亮 |
| foldable 展开 | M0_Foldable / 10057 | 2210x2416 或 2416x2210 | 500 | 26 | UDID 含 `E8B98297...`；screen[0] 亮；记录方向 |
| 2in1 | M1_2in1 / 10021 | 3120x2080 | 304 | 26 | UDID 含 `17529D57...`；窗口矩形记录 |

## 4. 限制与未覆盖

1. 本次为只读审计：没有安装/启动/停止/旋转/截图；没有修改任何旧证据；10020/10021 仅做只读属性查询。
2. density 无法在运行态查询，只能引用 AVD 配置；若后续镜像升级暴露 density 参数，应补充运行时校验。
3. 离线 AVD（Mate 60 Pro、Mate 80 Pro、Huawei_Wearable）无法采集当前 UDID；表中 UDID 为历史值或留空，不推断未验证值。
4. 未对全部 389 张截图逐张做 SHA-256 校验；已对 DEVICE-LAB（4/4）与 M1Cv2（44/44）做完整校验，其余做尺寸与文档声明交叉核对。
5. 5555/5557/5559 的历史端口身份来自 qemu.log、M1C layout bounds 与 M1Cv2 UDID 清单；若这些日志被后续清理，历史结论将退回“文档声明 + 分辨率”级别证据。
6. 当前宿主同时运行 5 个模拟器，资源占用较高；后续视觉验收应避免继续叠加实例，必要时先与用户确认停止哪个实例。

## 5. 审计结论

- **ready_for_review**。
- 当前设备映射清晰且可用 UDID 强绑定；5559 已确认是 Mate 90 Pro phone，foldable 当前在 10057。
- 旧证据整体可信，未发现伪造；主要风险是**端口漂移导致的叙述性错标**（DEVICE-LAB 的 5555/5557 离线标签、F11 的 5557/5559 配对）和**F7 的两张孤儿 foldable 图**。
- 建议后续验收复用 10020/10021/10055/10057，按 §3.3 的端口/UDID/命名 SOP 执行；不需要重建 tablet/foldable AVD。
