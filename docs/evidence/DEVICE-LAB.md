# DeviceLab 设备与截图环境证据

> 任务：DeviceLab worker（设备/模拟器与截图环境），不改业务代码。
> 项目：`E:/work/project/hy-player`
> 时间：2026-11-13 09:35–09:56（本地时间）
> 结论：**ready_for_review**。2in1 镜像已下载并完成 AVD/安装/启动/截图；新增独立 phone 实例并成功切到横屏（应用内 orientation）。`Emulator -rotation` 在本机连续两次触发模拟器崩溃（00802003），未再使用。
> 约束遵守：未修改业务代码或 ROADMAP；未对 5555/5557/5559 执行安装、清数据、旋转等破坏性操作；新实例使用独立端口 10020/10021。

## 0. 结论摘要

| 目标 | 状态 | 实例/端口 | 关键证据 |
|---|---|---|---|
| HarmonyOS 2in1 镜像下载 | PASS | E:/SDK/system-image/HarmonyOS-7.0.0/pc_all_x86 | `-imageList -deviceType 2in1 -downloaded true` → `downloaded=true`；下载 2,383,721,240 B，解压后约 4.3 GB |
| 2in1 AVD 创建/启动 | PASS | `M1_2in1` @ `127.0.0.1:10021` | `isRunning=true`；`hdc tconn` → `Connect OK`；RenderService 3120x2080 |
| 2in1 安装/启动 HyPlayer | PASS | 同上 | `install bundle successfully.`；`aa start` → `start ability successfully.`；pid 3624；窗口 2090x1394 |
| 独立 phone 实例 | PASS | `M0_Phone_Land` @ `127.0.0.1:10020` | 1320x2232 @480，API 26/x86_64；HAP 安装/启动成功 |
| phone 横屏 | PASS（应用内旋转） | 同上 | `ORIENTATION applied=LANDSCAPE`；`SURFACE changed rect=2232x1320`；截图 2232x1320 |
| `Emulator -rotation` | FAIL（已规避） | 新 phone 实例 | 连续两次 `00802003 Emulator crashed`；改用应用内“旋转屏幕” |

## 1. 设备清单

| 实例 | 类型 | hdc 端口 | API | ABI | 分辨率（原生） | density | 状态 | 用途 |
|---|---|---|---|---:|---|---:|---|---|
| `M1_2in1` | 2in1（MateBook Pro，PCEMU-FD00） | 10021 | 26 | x86_64 | 3120x2080 | 304（AVD 配置） | 运行中，HyPlayer 窗口置前 | 2in1 窗口验收 |
| `M0_Phone_Land` | phone（Pura X View，PHEMU-FD00） | 10020 | 26 | x86_64 | 1320x2232 | 480（AVD 配置） | 运行中，横屏 2232x1320 | phone 横屏 UI 验收 |
| `Mate 90 Pro`（既有） | phone | 5559 | 26 | x86_64 | 1280x2832 | 560（AVD 配置） | 运行中，仅只读检查，未改动 | 共享实例，未用于本轮操作 |
| 既有 tablet | tablet | 5557 | — | — | — | — | Offline | 未使用 |
| 既有 phone | phone | 5555 | — | — | — | — | Offline | 未使用 |
| 既有 API24 phone | phone | 10001 | 24 | — | — | — | Offline | 未使用 |

补充：任务描述中的 5555/5557/5559 映射与当前实际状态不一致。本轮实测 `5559` 正在运行 `Mate 90 Pro`（`Emulator.exe -start "Mate 90 Pro" -noWindow`，1280x2832），并非 foldable；`5555`/`5557` 均为 Offline。仅对 5559 执行了只读 `bm dump`/`hidumper`，未安装、未清数据、未旋转。

## 2. 环境

| 项 | 值 |
|---|---|
| 宿主机 | Windows 11 Pro for Workstations 10.0.26320，Intel Core i7-8750H，Intel UHD Graphics 630，47.7 GB RAM |
| DevEco Studio | 26.0.0（SDK 26.0.0.105，API 26） |
| Emulator | `E:/Program Files/Huawei/DevEco Studio/tools/emulator/Emulator.exe`，版本 `26.0.0.402` |
| hdc | `E:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/toolchains/hdc.exe`，`Ver: 3.2.0f` |
| 镜像根目录 | `E:/SDK`（`Emulator26.0/.emu_config` 中 `imagePath:E:/SDK`、`emuPath:E:/Emulator`） |
| 实例目录 | `E:/Emulator` |
| 磁盘 | E: 下载前剩余 66 GB；安装后 60.1 GB |

`Emulator26.0/.emu_config` 已包含：

```
HarmonyOS_Software_Service_Agreement:agree
HarmonyOS_SDK_Agreement:agree
```

因此本轮下载未出现新的授权确认提示，也没有代替用户接受新协议。

## 3. 2in1 镜像下载与 AVD

### 3.1 下载前状态

```
$ Emulator.exe -imageList
{
  "SoftWareVersion": "7.0.0.107",
  "deviceType": "2in1",
  "downloaded": "false",
  "osVersion": "HarmonyOS 7.0.0(26.0.0)",
  "releaseType": "Release",
  "upgradable": "false"
}
```

### 3.2 下载/安装命令

```bash
cd "E:/Program Files/Huawei/DevEco Studio/tools/emulator"
./Emulator.exe -install -deviceType 2in1 \
  -osVersion "HarmonyOS 7.0.0(26.0.0)" \
  -imageRoot E:/SDK -force
```

原始输出（节选）：

```
the image will be download to E:/SDK/system-image/HarmonyOS-7.0.0/pc_all_x86/
0.0% (15594/2383721240 bytes)
...
100.0% (2383721240/2383721240 bytes)

The image is downloaded successfully.

EXIT:0
```

结果：

- 压缩包下载量 `2,383,721,240` 字节；解压目录 `E:/SDK/system-image/HarmonyOS-7.0.0/pc_all_x86/` 约 `4.3 GB`。
- `Emulator.exe -imageList -deviceType 2in1 -downloaded true` 返回 `downloaded=true`。
- 镜像文件包含 `bzImage`、`ramdisk.img`、`system.img`、`sys_prod.img`、`vendor.img`、`userdata.img`、`image_signature/`，启动时签名校验通过。

### 3.3 AVD 创建

```bash
./Emulator.exe -create "M1_2in1" \
  -deviceType 2in1 \
  -osVersion "HarmonyOS 7.0.0(26.0.0)" \
  -instancePath E:/Emulator -imageRoot E:/SDK
```

输出：

```
The hotBoot parameter is not set, the default startup mode is cold boot.

Device create success. You can use the '-start' command to start it.
```

`E:/Emulator/M1_2in1/config.ini` 关键值：

```ini
name=M1_2in1
deviceType=2in1
deviceModel=PCEMU-FD00
imageSubPath=system-image/HarmonyOS-7.0.0/pc_all_x86/
os.osVersion=HarmonyOS 7.0.0(26.0.0)
os.apiVersion=26.0.0
os.softwareVersion=7.0.0.107
hw.cpu.arch=x86_64
hw.cpu.ncore=4
hw.lcd.density=304
hw.lcd.number=1
hw.lcd.single.width=3120
hw.lcd.single.height=2080
hw.lcd.single.diagonalSize=14.2
productModel=MateBook Pro
productSeries=HAD
hw.ramSize=4096
hw.dataPartitionSize=6144
hw.hdc.port=notset
```

说明：`hw.hdc.port=notset` 表示端口由启动命令 `-hdcPort` 指定，不写回 config.ini；实际端口以 `hdc list targets` 为准。

### 3.4 启动与 hdc

```bash
./Emulator.exe -start "M1_2in1" -hdcPort 10021 -bootMode coldboot -noWindow
```

`-noWindow` 为无窗口启动；不影响 hdc、安装、启动应用和 `snapshot_display` 截图。

```
$ hdc tconn 127.0.0.1:10021
Connect OK

$ hdc list targets -v
127.0.0.1:10001  TCP  Offline    localhost  hdc
127.0.0.1:10020  TCP  Connected  localhost  hdc
127.0.0.1:10021  TCP  Connected  localhost  hdc
127.0.0.1:5555   TCP  Offline    localhost  hdc
127.0.0.1:5557   TCP  Offline    localhost  hdc
127.0.0.1:5559   TCP  Connected  localhost  hdc
```

设备属性：

```
$ hdc -t 127.0.0.1:10021 shell param get const.ohos.apiversion
26
$ hdc -t 127.0.0.1:10021 shell param get const.product.cpu.abilist
x86_64
$ hdc -t 127.0.0.1:10021 shell param get const.product.software.version
emulator 7.0.0.107(SP8DEVC00E47R1P3)
$ hdc -t 127.0.0.1:10021 shell param get const.product.model
emulator
$ hdc -t 127.0.0.1:10021 shell bm get -u
454D55057494E0583836017529D57FC874984967F0D50C62F593600000000000
```

屏幕：

```
$ hdc -t 127.0.0.1:10021 shell hidumper -s RenderService -a screen
screen[0]: id=0, powerStatus=POWER_STATUS_ON, ... render resolution=3120x2080,
           physical resolution=3120x2080, isVirtual=false, ...
activeMode: 3120x2080, refreshRate=60
name=express_display, phyWidth=300, phyHeight=200, ...
```

`bootevent.boot.completed` 在新实例上取不到：

```
$ hdc -t 127.0.0.1:10021 shell param get bootevent.boot.completed
Get parameter "bootevent.boot.completed" fail! errNum is:106!
```

因此“启动完成”以 RenderService、AbilityManager、`bm`/`aa` 可用为准，不以该参数为准。既有 5559 上该参数为 `true`。

## 4. 2in1 安装/启动/截图

使用最新 signed HAP：

- 路径：`E:/work/project/hy-player/entry/build/m1cv2/entry-default-signed.hap`
- `entry/build/m1cfinal` 不存在；`entry/build` 下只有 `default` 与 `m1cv2`，`m1cv2` 是当前最新 signed HAP（mtime 2026-11-12 17:01）。
- SHA-256：`b9fb36d32b5f4136fa9b9757813d13d7578b0f24621b65c7ae6fa5facbd1b71e`
- 构建信息：`com.hy.player`，versionName 1.0.0 / versionCode 1000000，target API 26，compatible API 20，deviceTypes `phone,tablet,2in1`，debug 签名。

安装（Windows 下 hdc 会把绝对正斜杠路径与 cwd 拼接，需先 `cd` 到 HAP 目录并用相对文件名）：

```bash
cd "E:/work/project/hy-player/entry/build/m1cv2"
hdc -t 127.0.0.1:10021 install -r entry-default-signed.hap
```

输出：

```
[Info]App install path:E:\work\project\hy-player\entry\build\m1cv2\entry-default-signed.hap msg:install bundle successfully.
AppMod finish
```

启动：

```bash
hdc -t 127.0.0.1:10021 shell power-shell wakeup
hdc -t 127.0.0.1:10021 shell uitest uiInput swipe 1560 1800 1560 700 800
hdc -t 127.0.0.1:10021 shell aa start -a EntryAbility -b com.hy.player
```

首次 `aa start` 返回：

```
error: failed to start ability.
Error Code:10106102  Error Message:The device screen is locked during the application launch, unlock screen failed.
Error cause: The current mode is developer mode, and the screen cannot be unlocked automatically
```

滑动解锁后系统仍在完成桌面初始化，稍后重试同一条 `aa start` 返回：

```
start ability successfully.
```

运行状态：

```
$ hdc -t 127.0.0.1:10021 shell pidof com.hy.player
3624

$ hdc -t 127.0.0.1:10021 shell hidumper -s WindowManagerService -a '-a'
player0  0  3624  71  1  102  0  110  0  [ 515 281 2090 1394 ]
Focus window: 71
Total window num: 67
```

即：桌面 3120x2080，HyPlayer 以 2in1 窗口模式运行，窗口矩形 `[515,281][2605,1675]` = 2090x1394，窗口在前台。窗口化是 2in1 的预期形态；本轮未做最大化/拖拽/缩放测试。

截图：

- `docs/evidence/screenshots/DEVICE-LAB/devicelab-2in1.png`（3120x2080，HyPlayer 窗口在 2in1 桌面中）
- `docs/evidence/screenshots/DEVICE-LAB/devicelab-2in1-desktop.png`（3120x2080，启动前桌面，证明 2in1 UI 已渲染）
- 原始 JPEG 同目录保留，PNG 为转换后的仓库证据。

## 5. 独立 phone 实例与横屏

### 5.1 创建

```bash
./Emulator.exe -create "M0_Phone_Land" \
  -deviceType phone \
  -osVersion "HarmonyOS 7.0.0(26.0.0)" \
  -instancePath E:/Emulator -imageRoot E:/SDK
```

输出：

```
The hotBoot parameter is not set, the default startup mode is cold boot.

Device create success. You can use the '-start' command to start it.
```

`E:/Emulator/M0_Phone_Land/config.ini` 关键值：

```ini
name=M0_Phone_Land
deviceType=phone
deviceModel=PHEMU-FD00
imageSubPath=system-image/HarmonyOS-7.0.0/phone_all_x86/
os.osVersion=HarmonyOS 7.0.0(26.0.0)
os.apiVersion=26.0.0
os.softwareVersion=7.0.0.107
hw.cpu.arch=x86_64
hw.cpu.ncore=4
hw.lcd.density=480
hw.lcd.number=1
hw.lcd.single.width=1320
hw.lcd.single.height=2232
hw.lcd.single.diagonalSize=6.39
productModel=Pura X View
productSeries=VOL
hw.ramSize=4096
hw.dataPartitionSize=6144
hw.hdc.port=notset
```

说明：首次创建时附加 `-screenProfile "Mate 90 Pro" -hotBoot false`，命令无输出且未生成实例目录；去掉这两个参数后创建成功，默认落到 Pura X View 配置。该失败不影响后续验收，已记录在 §7。

### 5.2 启动与 hdc

```bash
./Emulator.exe -start "M0_Phone_Land" -hdcPort 10020 -bootMode coldboot -noWindow
```

```
$ hdc tconn 127.0.0.1:10020
Connect OK
```

设备属性：

```
const.ohos.apiversion = 26
const.product.cpu.abilist = x86_64
const.product.software.version = emulator 7.0.0.107(SP8DEVC00E999R4P11)
const.product.model = emulator
```

UDID：

```
454D55057494E05838360CB6B661D1FC04F3EA0189FD40656032500000000000
```

屏幕（竖屏原生）：

```
screen[0]: render resolution=1320x2232, physical resolution=1320x2232, ...
activeMode: 1320x2232, refreshRate=60
```

### 5.3 安装、启动与竖屏基线

```bash
cd "E:/work/project/hy-player/entry/build/m1cv2"
hdc -t 127.0.0.1:10020 install -r entry-default-signed.hap
```

输出：

```
[Info]App install path:E:\work\project\hy-player\entry\build\m1cv2\entry-default-signed.hap msg:install bundle successfully.
AppMod finish
```

启动前需唤醒并滑动解锁：

```bash
hdc -t 127.0.0.1:10020 shell power-shell wakeup
hdc -t 127.0.0.1:10020 shell uitest uiInput swipe 660 2000 660 600 800
hdc -t 127.0.0.1:10020 shell aa start -a EntryAbility -b com.hy.player
```

```
start ability successfully.
```

```
$ hdc -t 127.0.0.1:10020 shell pidof com.hy.player
3125
```

竖屏时 `player0` 窗口矩形为 `[0,0][1320,2232]`，与截图一致；横屏后的窗口矩形见 §5.5。

竖屏基线截图：`docs/evidence/screenshots/DEVICE-LAB/devicelab-phone-portrait.png`（1320x2232，媒体库空态，非锁屏/黑屏）。

### 5.4 Emulator `-rotation` 失败（重要）

```bash
./Emulator.exe -instance "M0_Phone_Land" -rotation left
```

两次执行均返回：

```
Failed to obtain the command execution result of the emulator. The emulator is not started or does not exist.
```

并与模拟器崩溃同时发生。`crash_server.log`：

```
Crash type: "2"
[CRASH] ErrorType: Emulartor Crash
[CRASH] ErrorCode: 00802003
[CRASH] Detail: Emulator crashed.
...
KillEmulator 61432
```

两次崩溃时间分别为 09:40:46 和 09:46:53；两次都在发出 `-rotation left` 后数秒内发生，客机内存/宿主内存均无压力（宿主空闲约 21–23 GB），未执行 `-bootMode reset`，未清用户数据。随后冷启动实例并用 `install -r` 重装，数据保留。

结论：**不要使用 `Emulator -rotation`**（共享 5555 或独立实例均不建议）。横屏改用应用内 orientation。

### 5.5 应用内横屏（可用方法）

PlayerPage 顶部有“更多”按钮，MORE sheet 内有“旋转屏幕”行，点击后调用 `window.setPreferredOrientation(LANDSCAPE)`。

1. 通过 deep link 直接打开 PlayerPage（使用 HTTPS 测试片源，避免依赖空媒体库）：

```bash
hdc -t 127.0.0.1:10020 shell \
  "aa start -a EntryAbility -b com.hy.player -U 'hyplayer://open?url=https%3A%2F%2Fmedia.w3.org%2F2010%2F05%2Fsintel%2Ftrailer.mp4&title=Landscape%20Check'"
```

2. 点击顶部“更多”（OSD 可见时点击；首次点击可能只是显示 OSD）：

```bash
hdc -t 127.0.0.1:10020 shell uitest uiInput click 1139 222
```

3. 在 MORE sheet 内向下滚动，露出“旋转屏幕”行：

```bash
hdc -t 127.0.0.1:10020 shell uitest uiInput swipe 660 1900 660 1100 800
```

`uitest dumpLayout` 中该行 bounds：

```
Row | 旋转屏幕, 当前竖屏 · 点击切换横屏, 切换 | 当前竖屏 |
  [51,1894][1269,2050] | clickable=true | accessibilityId=265
```

4. 点击该行中心：

```bash
hdc -t 127.0.0.1:10020 shell uitest uiInput click 660 1972
```

验证日志：

```
PlayerPage: ACTION orientation=LANDSCAPE
PlayerPage: ORIENTATION applied=LANDSCAPE
PlayerPage: WINDOW size=744x440 landscape
PlayerPage: SURFACE changed len=13 rect=2232x1320
WMS: SCBSystemScene ... transformRect: [-456, 456, 2232, 1320] rotation: 270
```

WindowManagerService：

```
player0  0  3125  29  1  1  0  102  0  [ 0 0 2232 1320 ]
```

说明：RenderService 的 physical resolution 仍是面板原生 1320x2232；横屏由 WMS 的 `rotation: 270` / `transformRect: 2232x1320` 实现，截图输出为 2232x1320。

截图：

- `docs/evidence/screenshots/DEVICE-LAB/devicelab-phone-landscape.png`（2232x1320，PlayerPage 横屏，标题 “Landscape Check”，OSD/进度条/按钮可见，非黑屏/锁屏）
- 原始 JPEG 同目录保留。

当前 10020 实例仍处于横屏、应用在前台；后续 UI 横屏验收可直接复用该实例，或按上述步骤重新切换。

## 6. 截图清单

| 文件（绝对路径） | 分辨率 | SHA-256 | 内容 |
|---|---|---:|---|
| `E:/work/project/hy-player/docs/evidence/screenshots/DEVICE-LAB/devicelab-2in1.png` | 3120x2080 | `124b19780928e39aa1dabc6993a3dd3b85bb6ccdc2384b45eafaafbc38cf530a` | 2in1 桌面 + HyPlayer 窗口（2090x1394） |
| `E:/work/project/hy-player/docs/evidence/screenshots/DEVICE-LAB/devicelab-2in1-desktop.png` | 3120x2080 | `7d10e24fc785a0f9d4fc047b7dc170617b9c02e823917258b5b64176336c304c` | 2in1 启动前桌面（Dock/Wallpaper），证明镜像 UI 正常 |
| `E:/work/project/hy-player/docs/evidence/screenshots/DEVICE-LAB/devicelab-phone-portrait.png` | 1320x2232 | `274aab6e6ac3f74332dbd2bdda09725daf144007a6a1dd12a8379e42a18f7b7e` | 独立 phone 竖屏媒体库空态 |
| `E:/work/project/hy-player/docs/evidence/screenshots/DEVICE-LAB/devicelab-phone-landscape.png` | 2232x1320 | `ac9390fa3e2b275b14593290953e3079c534b6544ed3379d01a68b17156ddb05` | 独立 phone 横屏 PlayerPage（应用内旋转） |

同目录的 `.jpeg` 为 `snapshot_display` 原始输出；`snapshot_display` 只接受 `.jpeg` 后缀，PNG 为本地转码（保留 JPEG 原始文件）。

## 7. 失败与回滚记录

| 时间/对象 | 现象 | 处理 | 结果 |
|---|---|---|---|
| 09:36 `-create M0_Phone_Land`（带 `-screenProfile "Mate 90 Pro" -hotBoot false`） | 无输出，未生成实例目录 | 去掉两个参数重试 | 创建成功，默认 Pura X View |
| 09:40:46 / 09:46:53 `M0_Phone_Land` | `Emulator -rotation left` 后 `00802003 Emulator crashed`，实例退出 | 不再使用 `-rotation`；冷启动重开，`install -r` 重装 | 第三次启动稳定，应用内横屏成功 |
| 2in1 首次 `aa start` | `10106102` 屏幕锁定，开发者模式不能自动解锁 | `power-shell wakeup` + `uitest swipe`，系统初始化完成后重试 | `start ability successfully.` |
| hdc 文件传输/安装传绝对路径 `E:/...` | hdc 把 cwd 与绝对路径拼接，报 no such file | `cd` 到目标目录，传相对文件名 | 安装/回传成功 |
| `wm size`/`wm density` | 该镜像无 `wm` 命令 | 用 `hidumper -s RenderService -a screen` + AVD config.ini | 分辨率/density 可引用 |
| `bootevent.boot.completed` | 新实例返回 errNum 106 | 以 RenderService/`bm`/`aa` 就绪为准 | 不影响验收 |

回滚方式（本轮未执行，2in1 与横屏实例保留供后续验收）：

```bash
# 停止实例
Emulator.exe -stop "M1_2in1"
Emulator.exe -stop "M0_Phone_Land"

# 如确认不再需要，停止后再删除 AVD
Emulator.exe -delete "M1_2in1" -instancePath E:/Emulator -force
Emulator.exe -delete "M0_Phone_Land" -instancePath E:/Emulator -force

# 如确认不再需要 2in1 镜像（约 4.3 GB）
Emulator.exe -uninstall -deviceType 2in1 \
  -osVersion "HarmonyOS 7.0.0(26.0.0)" -imageRoot E:/SDK -force
```

未对 5555/5557/5559 执行安装、卸载、清数据、旋转或停止。

## 8. 风险与限制

1. **`Emulator -rotation` 不可用**：本机 Emulator 26.0.0.402 在独立实例上也会触发 `00802003` 崩溃；后续横屏验收必须走应用内“旋转屏幕”，不要再尝试 `-rotation`。
2. **2in1 为窗口模式**：本轮只验证默认窗口（2090x1394）与桌面共存，未验证最大化、拖拽、分屏、跨窗口缩放等 2in1 交互。
3. **调试签名与 UDID**：现有 profile 的 `device-ids` 未包含 10020/10021 的新 UDID，但模拟器仍接受安装；真机/更严格镜像可能拒绝，届时需用 `scripts/sign-debug.sh` 重新签名（需 `OHOS_SIGN_KEYSTORE_PWD`，本轮未执行）。
4. **仅为 API 26 x86_64 模拟器**：不代表 ARM64 真机、GPU/解码器、HDR/DRM、音频路由、真机性能。
5. **空媒体库与测试片源**：横屏截图通过 HTTPS 测试片源进入 PlayerPage，截图显示“播放结束”（0:52/0:52）；本轮不验证具体编解码/播放质量，只验证方向切换与布局。
6. **2in1 截图不是全屏应用**：窗口化是 2in1 的默认形态；若验收要求全屏自适应，需要额外点“最大化”或调整窗口后再截图。
7. **端口需显式指定**：新 AVD 的 `hw.hdc.port` 仍为 `notset`；启动时必须带 `-hdcPort 10020/10021`，否则可能回落默认 5555 并与其他实例冲突。
8. **多实例资源占用**：当前同时运行 5559（共享）、10020、10021 三个模拟器；若宿主变慢，可先停止 2in1（`-stop "M1_2in1"`）再继续 phone 横屏验收。
9. **启动完成参数缺失**：新实例 `bootevent.boot.completed` 不可用；自动化脚本应轮询 `hdc shell hidumper -s RenderService -a screen` 或 `aa dump`，不要只等该参数。

## 9. 复现命令摘要

```bash
EMU="E:/Program Files/Huawei/DevEco Studio/tools/emulator/Emulator.exe"
HDC="E:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/toolchains/hdc.exe"
HAP_DIR="E:/work/project/hy-player/entry/build/m1cv2"

# 2in1
"$EMU" -start "M1_2in1" -hdcPort 10021 -bootMode coldboot -noWindow
"$HDC" tconn 127.0.0.1:10021
cd "$HAP_DIR" && "$HDC" -t 127.0.0.1:10021 install -r entry-default-signed.hap
"$HDC" -t 127.0.0.1:10021 shell power-shell wakeup
"$HDC" -t 127.0.0.1:10021 shell uitest uiInput swipe 1560 1800 1560 700 800
"$HDC" -t 127.0.0.1:10021 shell aa start -a EntryAbility -b com.hy.player

# phone 横屏实例
"$EMU" -start "M0_Phone_Land" -hdcPort 10020 -bootMode coldboot -noWindow
"$HDC" tconn 127.0.0.1:10020
cd "$HAP_DIR" && "$HDC" -t 127.0.0.1:10020 install -r entry-default-signed.hap
"$HDC" -t 127.0.0.1:10020 shell power-shell wakeup
"$HDC" -t 127.0.0.1:10020 shell uitest uiInput swipe 660 2000 660 600 800
# 进入 PlayerPage 后：更多 → 下滑 → 旋转屏幕（见 §5.5）

# 截图（必须 .jpeg 后缀；设备路径需 MSYS_NO_PATHCONV=1）
MSYS_NO_PATHCONV=1 "$HDC" -t 127.0.0.1:10020 shell snapshot_display -f /data/local/tmp/shot.jpeg
cd "E:/work/project/hy-player/docs/evidence/screenshots/DEVICE-LAB"
MSYS_NO_PATHCONV=1 "$HDC" -t 127.0.0.1:10020 file recv /data/local/tmp/shot.jpeg shot.jpeg
```
