# M2.2b L-17 本地 NFO + 手动封面证据

> 状态：**PASS_WITH_NOTES（E 级；build9 最终复核无 P0/P1 阻塞；残余 P1/P2 见 §7）**
> 日期：2026-11-14
> 范围：单条本地 Kodi 风格 NFO 导入（安全解析、字段落库、海报墙展示）、手动 2:3 封面导入/替换、`posterPath > thumbPath > 渐变占位` 优先级、旧 JSON 兼容；phone 模拟器。
> 约束：未实现在线 TMDB、未内置 API key、未新增网络请求；未改播放器/引擎/网络来源；未记录密码/令牌；本证据仅代表 **E 级（个人使用/模拟器）**，**D/C 不签收**。

## 0. 结论摘要

| 验收项 | 结果 | 证据 |
|---|---|---|
| Document Picker 选 `.nfo/.xml`，≤2 MB | **PASS** | §4.1/§4.3；`valid_zh.nfo` 475 B；`oversize.nfo` 2.27 MB 被拒 |
| 字节预扫描拒绝 `<!DOCTYPE`/`<!ENTITY`/XInclude | **PASS** | §4.3；`entity`/`xinclude`/`xinclude_prefixed` 均 unsafe；`supportDoctype:false` |
| 深度 ≤64、节点 ≤100k、失败不阻塞播放 | **PASS（代码审查 + 实测失败路径）** | `NfoParser` 计数/中止；错误只 toast，条目不变 |
| 解析 `<title>/<year>/<plot>/<genre>/<rating>/<uniqueid>` | **PASS** | §4.1/§4.2；CN/EN/JP、UTF-16LE、UTF-8 BOM、嵌套评分、字段优先级 |
| `MediaEntry` 增 `year/plot/genre/rating/scrapeSource/uniqueId`，v1/v2 JSON 兼容 | **PASS** | §4.5；`LIBRARY_VERSION=3`；null/坏字段 normalize；year/rating clamp |
| 单项“导入 NFO”“选择封面” | **PASS** | §4.4；两行选中栏；1/2 选中均无溢出 |
| 封面复制到 `filesDir/covers/<id>-<ts>.<ext>` 并写 `posterPath` | **PASS** | §4.4；44–99 ms；先落库再删旧；失败按 id 回滚 |
| 海报墙优先 `posterPath`，其次 `thumbPath`，最后渐变+首字 | **PASS** | §4.1/§4.4；三张自定义封面 |
| 海报卡展示真实标题/年份/评分 | **PASS** | §4.1；`千与千寻 2001 ★9.3`、`Big Buck Bunny 2008 ★7.8`、`君の名は。2016 ★8.4` |
| 列表展示简介/类型，长标题省略 | **PASS** | §4.6；16 张证据图含长标题截图 |
| 重启/强停后保持 | **PASS** | §4.5；`m2nfo-restart.log` + 重启后截图 |
| 100 条批量导入 | **未实现/未测（P1）** | 本增量只有单条显式导入；同目录自动发现依赖 L-07 |
| PhotoViewPicker 选中真实照片 | **代码/UI PASS，选中 P1** | §4.4/§7；模拟器图库为空 |
| 读屏运行时 | **D（未验收）** | 沿用 M1Cv2/L-16 结论 |

## 1. 源码基线

本仓库不是 git 工作区。最终构建对应源码清单 SHA-256：

```text
find entry/src -type f -print0 | sort -z | xargs -0 sha256sum | sha256sum
ecf5956e188cd45a706e5ce39963fd13d4fdd3ba349852ec9beab6525987f18d
```

| 文件 | SHA-256 |
|---|---|
| `entry/src/main/ets/features/library/NfoService.ets` | `0d40536962ddb5f16d0f19ab5849dd3eaf9ca97ed6496dc193191f44d0929eb9` |
| `entry/src/main/ets/pages/LibraryPage.ets` | `2e8fb6b82efda08988e3ca2612f6ab17511eeb67d03fec8388900e3920660461` |
| `entry/src/main/ets/data/LibraryRepository.ets` | `88f778e1f9135cae5788fb6edbebe1697502b0f55888ece2d84308cfbda210d7` |
| `entry/src/main/ets/features/library/components/PosterCard.ets` | `3d3e12139f458c0f11c51e10c040b848f1fb7c71b0d00d1428b21a6a88b27cf6` |
| `entry/src/main/ets/features/library/components/MediaCard.ets` | `a0d26d32218c0f69dd1b21acaa50f1a1bb8943bdff30d506ee97576206e89508` |
| `entry/src/main/resources/base/element/string.json` | `49e8a80d09fcef33b8ead29573ab18fce0efe24c66139d38d09dc9196ac579e0` |
| `entry/src/main/resources/en_US/element/string.json` | `beb338172ec7bcffe077cda9b1d52e76ab66bafbc798e244ff927248d4614e2e` |

实现要点：

- 新增 `features/library/NfoService.ets`：`NfoParser`（字节扫描 + `XmlPullParser`）与 `NfoService`（Document/Photo Picker、沙箱封面复制、字段合并）。
- `MediaEntry` 新增 `year/plot/genre/rating/uniqueId/scrapeSource`；`LIBRARY_VERSION=3`；`cloneEntry/normalizeEntry` 覆盖新字段；null/类型不符回退；year 1800–2100、rating 0–10 clamp。
- `covers/` 目录由 `LibraryRepository` 创建；启动清理 media/cover 两个目录的 `.part`；替换封面 `updatePosterPathAndWait` 成功后才删旧文件，失败按 id 只回滚 `posterPath`；删除条目只删 media/thumb/covers 目录内路径，并拒绝 `..`。
- `LibraryPage` 单项选择第一行显示“导入 NFO”“选择封面”，第二行保留 Share/Private/Add/Delete/Exit；1-selected 底栏 112vp，2+ selected 64vp，均无溢出。
- `PosterCard` 元信息行展示年份/评分；`MediaCard` 列表增加年份、类型/简介行；`posterKey/cardKey` 纳入 title/size/year/rating/genre/plot。
- 解析字段优先级：`title > originaltitle`、`plot > outline`、`year > premiered`；`<value>` 仅在 `<rating>` 内作为评分；`uniqueid` 落库为 provenance。
- 新增中英文字符串 22 对；`nfo_error_read`/`cover_error_save` 已接入错误映射。

## 2. HAP 构建/签名/安装

| 产物 | 大小 | SHA-256 |
|---|---:|---|
| 最终 unsigned `entry/build/m2nfo/entry-default-unsigned.hap` | 8,034,850 B | `cb0a7d7d22408a82e3823eb2a6c81a13f49ae3fa8ceeb0452c6d725dac204681` |
| 最终 signed `entry/build/m2nfo/entry-default-signed.hap` | 8,128,122 B | `333f992cb2840dffc6707f4cd89434f019e9598bd0c3848b85e92e5065c694c6` |
| 持久副本 `docs/evidence/artifacts/m2nfo-333f992c-signed.hap` | 8,128,122 B | `333f992c…`（与 signed 一致） |

- 构建：`hvigorw assembleHap --mode module -p product=default -p buildMode=debug --no-daemon` → `BUILD SUCCESSFUL in 44 s 505 ms`；日志持久副本 SHA-256 `fa2e15f5b48cd220977ff133067b8db3a5a232bfdb3f02dc0e653db967c238f3`。
- 签名：`scripts/sign-debug.sh`（SDK demo keystore；密码仅经 `OHOS_SIGN_KEYSTORE_PWD` 传入，未落盘）；`verify-app success`；日志持久副本 SHA-256 `5d29a15588f20f26057453af5f642049b69e4e1c04832f2abf358dd04d58bce1`。
- 安装（2026-11-14 00:36:35–00:36:38，三机 exit=0）：
  - 10020 phone：功能/截图设备
  - 10057 foldable（折叠 1080x2444）：仅安装
  - 5555 Mate 90 Pro phone（1280x2832）：仅安装
  - 日志 `docs/evidence/artifacts/m2nfo-install.log`（SHA-256 `16e65be6e5d44661fbf13e6a9dd984ed01cd5924038d6d03a9df41097b592e60`）。
- 持久副本：
  - `m2nfo-library-v3.json` SHA-256 `2401ee765b74c9bed24fa4958af1a29a866ed60a687985aa3d1c0ceae9c6afcf`（build9 最终状态，三张封面 + `君の名は。`）
  - `m2nfo-library-priority.json` SHA-256 `5e1b795a44089b428d6f8440e54f937a50fd4c6dada1776a6ee0ea5a81c91e48`（priority_order 中间快照，随后已恢复 `valid_en`）
  - `m2nfo-hilog.txt` SHA-256 `7d564100e9b18479324cf08039d836420cd6ff25a0a9ad72ce653d8b18e9b5d8`（build9 原始日志节选，含 UTF-16/BOM/JA/long-title 补跑）
  - `m2nfo-restart.log` SHA-256 `812db78652c35d16618b8a99de88bc79b2cdfd93656111ecba08329e17fd1ba7`（两次 build9 force-stop/start）
  - `m2nfo-covers.txt` SHA-256 `2b98868ca68e7134693a3d239e299e0fe5adbb3ea847c778f213e00a5f817560`

## 3. 设备与测试素材

- 功能设备：`127.0.0.1:10020`，UDID `454D55057494E05838360CB6B661D1FC04F3EA0189FD40656032500000000000`，1320x2232，API 26；应用 locale `en-US`，系统 Picker 中文。
- 素材目录：`docs/test-media/nfo/`（16 个 NFO + 2 张 600x900 PNG；本地生成，不含真实个人数据）。
- 关键样本：
  - `valid_zh.nfo` 475 B / `valid_en.nfo` 329 B / `valid_ja.nfo` 244 B
  - `valid_utf16le.nfo` 736 B（BOM）/ `valid_utf8bom.nfo` 332 B
  - `rating_nested.nfo` 316 B（Kodi `<ratings><rating><value>`）
  - `priority_order.nfo` 343 B（originaltitle 在 title 前、outline 在 plot 前、premiered 在 year 前、rating 外有 `value`、`uniqueid`）
  - `malformed.nfo` 76 B / `empty.nfo` 105 B
  - `doctype.nfo` 132 B / `entity.nfo` 203 B / `xinclude.nfo` 178 B / `xinclude_prefixed.nfo` 137 B
  - `oversize.nfo` 2,274,896 B / `gbk.nfo` 421 B
  - `long_title.nfo` 5,200 B（title 320 字符 → 落库截到 256；plot 1,380 字符）
  - `cover_2x3_a.png` 75,077 B / `cover_2x3_b.png` 50,988 B

## 4. 功能证据

### 4.1 NFO 成功导入与海报墙展示

build9 原始日志（`m2nfo-hilog.txt`）：

```text
11-14 00:48:36.139  NfoService: nfo applied bytes=329 fields=5 titleLen=14 year=2008 rating=78 genreCount=2 hasPlot=true hasUniqueId=true elapsed=19ms
11-14 00:48:45.657  NfoService: nfo applied bytes=343 fields=4 titleLen=14 year=2024 rating=75 genreCount=0 hasPlot=true hasUniqueId=true elapsed=13ms
11-14 00:48:55.221  NfoService: nfo applied bytes=329 fields=5 titleLen=14 year=2008 rating=78 genreCount=2 hasPlot=true hasUniqueId=true elapsed=8ms
```

- `Big Buck Bunny`：title/year/plot/2 genres/rating/uniqueId 全部落库；toast `NFO imported: Big Buck Bunny`（`phone-nfo-imported.jpg`）。
- `千与千寻`：`2001 · ★9.3 · --:--`，类型 `动画 / 奇幻 / 冒险`，plot 列表可见。
- `君の名は。`：`2016 · ★8.4 · 1:15`，类型 `アニメ`，plot 日文。
- 三张卡均有自定义封面；截图 `phone-poster-metadata.jpg`、`phone-poster-3lang.jpg`、`phone-list-3lang-plot.jpg`。
- 字段优先级样本 `priority_order.nfo`（build9 日志 + `m2nfo-library-priority.json` 中间快照）：`Priority Title`、`2024`、`7.5`、`Priority plot`、`uniqueId=tmdb-42`；`originaltitle=Wrong Original`、`premiered=1999`、rating 外 `<value>9.9` 均未生效。随后已用 `valid_en` 恢复最终状态。

### 4.2 编码与评分变体

- UTF-16LE（带 BOM）：build9 `valid_utf16le.nfo` → `bytes=736 fields=5 year=2001 rating=93 elapsed=23ms`，中文标题正确。
- UTF-8 BOM：build9 `valid_utf8bom.nfo` → `bytes=332 fields=5 year=2008 rating=78 elapsed=14ms`。
- Kodi 嵌套评分：`rating_nested.nfo` → 第一个 `<rating><value>8.7` 生效（候选构建日志 `rating=87`，内部 ×10）；build9 的 priority 样本额外验证了 `<value>` 不在 `<rating>` 内时被忽略（7.5 生效，9.9 未生效）。
- 日文标题：build9 `valid_ja.nfo` → `bytes=244 fields=5 titleLen=5 year=2016 rating=84 elapsed=13ms`。
- 长标题/长简介：build9 `long_title.nfo` → `bytes=5200 titleLen=256 fields=3 elapsed=11ms`；列表单行省略、简介 2 行省略（`phone-nfo-long-title.jpg`、`phone-list-long-title.jpg`）。toast 截断到 20 字符，但仍可能折成两行并短暂覆盖第二行操作（P2）。

### 4.3 错误路径（条目不变、播放不受影响）

| 样本 | 结果 | 日志/截图 |
|---|---|---|
| `malformed.nfo` | parse，toast `Could not parse the NFO; the item was not changed` | `nfo rejected key=parse message=NFO XML is incomplete`；`phone-nfo-error-parse.jpg` |
| `entity.nfo` / `xinclude.nfo` / `xinclude_prefixed.nfo` | unsafe，toast `NFO contains DTD, entities or XInclude and was rejected` | build9 `nfo rejected key=unsafe ...`；`phone-nfo-error-unsafe.jpg` |
| `oversize.nfo`（2.27 MB） | size，toast `NFO is larger than 2 MB and was ignored` | stat 预检直接返回；`phone-nfo-error-size.jpg` |
| `gbk.nfo` | encoding，toast `Unsupported NFO encoding; convert it to UTF-8` | build9 `nfo rejected key=encoding ...`；`phone-nfo-error-encoding.jpg` |
| `empty.nfo` | 代码路径返回 empty；未单独设备实测（P2） | `NfoParser.isEmpty()` + `nfo_error_empty` |

安全实现（代码审查）：

- 原始字节扫描 `<!DOCTYPE`/`<!ENTITY`/`XINCLUDE`/`XI:INCLUDE`；解码后再扫描一次，覆盖 UTF-16 NUL 间隔。
- `supportDoctype:false`、`ignoreNameSpace:true`；深度 >64、节点 >100,000 时 abort；根未闭合/第二根元素视为 malformed。
- 文件 >2 MB 在 `fs.stat` 与读取循环双重拒绝；UTF-32/非 UTF-8/UTF-16 拒绝。
- 失败只 toast，不写 entry；日志只记录字节数、字段数、标题长度、年份、评分×10、类型数、是否有 plot/uniqueid；失败日志只记录错误码，不打印 `message`/路径。
- `NfoService` 未引入网络 API；未新增权限；在线 TMDB 保持未实现。

### 4.4 手动封面（PhotoViewPicker + 文件回退）

- “Choose cover” → “Choose cover source”：
  - “From gallery” → `PhotoViewPicker`（IMAGE_TYPE，单选）。build9 打开成功，但模拟器图库为空且媒体库不索引 shell 推送图片，**无法选中真实照片（P1）**；截图 `phone-cover-gallery-empty.jpg`。
  - “From files” → `DocumentViewPicker`（图片后缀），补充入口；两条路径共用 `copyFile → fsync → rename → updatePosterPathAndWait → 删旧文件`。
- build9 日志：

```text
11-14 00:46:18.084  NfoService: cover applied bytes=50988 ext=png replaced=true elapsed=44ms
11-14 00:46:28.931  NfoService: cover applied bytes=75077 ext=png replaced=true elapsed=99ms
```

- 封面文件命名 `<entryId>-<base36 timestamp>.<ext>`；替换先 `updatePosterPathAndWait`，成功后只删除 `covers/` 内旧文件；写失败只按 id 回滚 `posterPath`，保留并发 favorite/progress 修改。替换/删除路径拒绝 `/../`。
- 最终目录：

```text
mmwede14h173v-mwf5ren6.png  75,077
mmweekzwy17z5-mwf7lazk.png  75,077
mmwenhfar1xyk-mwf579l7.png  50,988
```

  每个条目恰好一个封面；旧封面已删除。
- 截图：`phone-cover-source.jpg`、`phone-cover-applied.jpg`、`phone-cover-replaced.jpg`（目标 Big Buck Bunny 在首屏可见，toast “Cover updated”）。

### 4.5 持久化、重启与旧 JSON 兼容

- `library.json` 版本 v3；旧 v1/v2 由 `normalizeEntry` 补默认值；null 条目/字段/数组跳过或回退；year/rating clamp；单条坏数据不再重置全库。
- `m2nfo-restart.log` 记录 build9 `aa force-stop` + `aa start` 成功；重启后海报墙仍为 poster，三张卡标题/年份/评分/封面保持。
- 最终 JSON（持久副本 `m2nfo-library-v3.json`；节选，另有 1 条私密音频未列出）：

```json
{
  "version": 3,
  "items": [
    {"id":"mmwenhfar1xyk","title":"千与千寻","year":2001,"genre":"动画 / 奇幻 / 冒险",
     "rating":9.3,"scrapeSource":"nfo","uniqueId":"129",
     "posterPath":"/data/storage/el2/base/haps/entry/files/covers/mmwenhfar1xyk-mwf579l7.png"},
    {"id":"mmweekzwy17z5","title":"Big Buck Bunny","year":2008,"genre":"Animation / Comedy",
     "rating":7.8,"scrapeSource":"nfo","uniqueId":"tt1254207",
     "posterPath":"/data/storage/el2/base/haps/entry/files/covers/mmweekzwy17z5-mwf7lazk.png"},
    {"id":"mmwede14h173v","title":"君の名は。","year":2016,"genre":"アニメ","rating":8.4,
     "scrapeSource":"nfo",
     "posterPath":"/data/storage/el2/base/haps/entry/files/covers/mmwede14h173v-mwf5ren6.png"}
  ]
}
```

- 删除条目时对 `sandboxPath/thumbPath/posterPath` 做 media/thumb/covers 前缀校验，并拒绝 `..`；目录外路径只记录并跳过（代码审查，未设备实测）。
- 启动清理 `media/` 与 `covers/` 的 `*.part`（代码审查）。

### 4.6 列表视图与长文本

- `MediaCard` 列表新增年份、`genre` + `plot` 两行。
- build9 列表 `phone-list-3lang-plot.jpg`：CN/EN/JP 三行，年份 + 类型 + 简介；长简介 2 行省略。
- 长标题 `phone-list-long-title.jpg`：256 字符标题单行省略；海报卡同样单行省略（`phone-nfo-long-title.jpg`）。
- 海报卡元信息：`year · ★rating · duration`；已有年份/评分时不再显示进度百分比（底部进度条保留）。

### 4.7 性能/非阻塞

- build9 单条 NFO 读取+解析+落库：`elapsed=8–23 ms`（244–5,200 B）；封面复制+落库：`44–99 ms`（50–75 KB）。
- 解析在 UI 线程同步执行；典型 NFO 远小于 2 MB，实测无可感知卡顿。2 MB/100k 节点最坏情况未测（P2）。
- 单条导入是显式用户动作；整库批量 NFO 未实现，100 条批量未测（P1）。

## 5. 截图清单

见 `docs/evidence/screenshots/M2/nfo/inventory.md`（16 张，1320x2232，含尺寸/字节/SHA-256/状态说明）。全部为原始 `snapshot_display` JPEG，未裁剪/拼接/PS。

## 6. 安全与隐私审查

- NFO：2 MB 上限；字节级 DTD/ENTITY/XInclude（含前缀 `XI:INCLUDE`）扫描；`supportDoctype:false`；深度/节点上限；字段白名单；失败不修改条目；不请求网络、不内置 key。
- 封面：只从系统 Picker 读 URI；复制到 `covers/`；`posterPath` 仅沙箱路径；替换先落库再删旧；删除/替换路径校验目录前缀并拒绝 `..`。
- 权限：未新增 manifest 权限；未申请 `READ_IMAGEVIDEO/READ_AUDIO`。
- 隐私：私密项仍由 `PrivateMediaService.visible()` 在所有入口过滤；选中态在 `refresh()` 中丢弃已变私密的 id；NFO/封面操作只能从可见选中项进入。
- 日志：只记录长度/计数/错误码，不记录标题、plot、uniqueid 值、URI/路径或凭据；签名日志无密码。
- 分发边界：HAP 仍为本地调试签名；RR-19（TMDB/内容合规）保持未实现/默认关闭。

## 7. 残余 P1/P2（不阻塞 E 收口）

**P1**

1. **PhotoViewPicker 选中真实照片未设备实测**：模拟器图库为空；`hdc file send` 到 `Pictures` 后 MediaLibrary 未索引（`mediatool query` 0 结果，重启后仍 0）。PhotoPicker UI 可打开；文件回退入口共享复制/落库代码并实测通过；真机图库/照片权限仍为 D。
2. **100 条批量 NFO 未实现/未测**：只有单条显式导入；整库批量刮削依赖在线 TMDB 或同目录自动发现（L-07）。

**P2**

1. NFO 采用“非空字段合并”语义：新 NFO 缺少 rating/genre 时保留旧值；无清除入口。
2. `empty.nfo`、`doctype.nfo` 未单独设备实测（`entity`/`xinclude_prefixed` 已覆盖同类防护）。
3. 2 MB 合法 XML / 100k 节点最坏解析时间未测。
4. 无“移除封面/恢复缩略图”动作。
5. “从文件选择封面”是超出 PhotoViewPicker 要求的补充入口。
6. 列表/网格缩略图仍只显示 `thumbPath`；自定义封面仅用于海报墙。
7. 安全扫描对正文中出现的 `XInclude`/`<!DOCTYPE` 字符串保守拒绝（可能误拒合法文本）；属有意策略。
8. `fileSuffixFilters` 描述硬编码中文（与既有 ImportService 一致；系统 Picker 语言可能不同）。
9. 长标题成功 toast 截到 20 字符后仍可能两行，短暂覆盖第二行操作（`phone-nfo-long-title.jpg`）。
10. 只支持 Kodi 标准 rating 结构：`<ratings><value>`（value 不在 rating 内）会被忽略；`<rating>文本<value>` 混合时 direct 文本不生效；仅 `uniqueid` 的 NFO 仍判 EMPTY。
11. `cardKey/posterKey` 直接拼接最多 2 KB 的 plot，100 条库会增加 key 字符串开销（P3）。
12. 读屏运行时未验收（D）。

## 8. 独立复核与修复

独立 reviewer 先后给出两轮结论：

1. 首轮：**PASS_WITH_NOTES，无 P0**；发现 P1 选中栏回归、源码/HAP/截图证据链过期、最终 JSON 与截图状态不一致；P2 若干。
2. 第二轮（复核修复后的 `e6d3aee8`）：该证据集自洽、**PASS_WITH_NOTES，无 P0**；但当前工作区已重建为 `3d54f9a7` 而证据仍指向 `e6d3`，判定 **BLOCK（仅证据链断点，不是功能阻塞）**；并指出 `updateEntryAndWait` 失败回滚按数组下标、`pathInside` 不拒绝 `..`、2+ 选中底栏 4vp、长标题 toast 两行等 P2。

处置：

| 复核项 | 处置 |
|---|---|
| P1 选中栏新增按钮挤出 Delete/Exit | **已修**：两行栏；1-selected `phone-selection-actions.jpg` 与 2-selected `phone-selection-2-items.jpg` 均 7/5 按钮完整可见 |
| P1 源码/HAP/截图证据链过期 | **已修**：最终 build9 `333f992c…`，00:36 三机安装，16 图全部重拍；源码/聚合/HAP/日志/文档哈希一致 |
| P1 最终 JSON 与截图状态不一致；长标题无提交截图 | **已修**：最终 JSON 为三语 + 三封面；补 `phone-nfo-long-title.jpg`/`phone-list-long-title.jpg` |
| P2 `nfo_error_read` 未映射 | **已修**：`nfoErrorText('read')` + 资源 |
| P2 封面 `.part` 不清理 | **已修**：启动清理 `covers/` |
| P2 删除 `posterPath` 无目录边界 / `..` 绕过 | **已修**：media/thumb/covers 前缀 + 拒绝 `..` |
| P2 替换封面先删旧、后异步落库 | **已修**：`updatePosterPathAndWait`；失败按 id 只回滚 `posterPath`，保留并发字段 |
| P2 解析字段顺序依赖/任意 `<value>` | **已修**：title>originaltitle、plot>outline、year>premiered；`value` 仅在 `rating` 内 |
| P2 `uniqueid` 只解析不落库 | **已修**：`MediaEntry.uniqueId` + clone/normalize/apply；中间快照 `m2nfo-library-priority.json` |
| P2 失败日志可能带路径 | **已修**：失败日志只记录 code |
| P2 null/损坏 JSON 可能整库重置 | **已修**：null 条目/字段/数组回退；year/rating clamp；单条坏数据不重置全库 |
| P2 `cardKey` 缺 title/size | **已修**：均纳入 key |
| P2 私密项选中残留 | **已修**：`refresh()` 丢弃已变私密的 id |
| P2 2+ 选中底栏 4vp | **已修**：非单项高度 64vp；补 2-selected 截图 |
| P2 长标题 toast 覆盖操作栏 | **部分修**：20 字符截断后仍可能两行；保留 P2 |
| P2 封面截图未显示目标卡 | **已修**：build9 对 Big Buck Bunny 执行替换，目标卡首屏可见 |
| P2 正文含 “XInclude” 被误拒 | **保留**：安全保守策略，列入 §7 |
| P2 `fileSuffixFilters` 中文描述 | **保留**：与既有 ImportService 一致，列入 §7 |
| P2 100 条批量 / PhotoViewPicker 选中 / empty/doctype / 2MB 最坏性能 | **保留为 P1/P2**，未写成 PASS |

第二轮之后已按“若交付 `3d54` 需重装/重拍/更新”的要求完成 build9 `333f992c` 的全套证据；文档、inventory、ROADMAP/EXECUTION_STATE/HANDOFF 均指向该构建。

第三轮（build9 最终复核）：**无 P0/P1 阻塞，维持 PASS_WITH_NOTES**。复核确认 25 项 SHA256SUMS 全通过，源码/HAP/安装/16 图/JSON/priority 快照/hilog/restart/covers 自洽；`updatePosterPathAndWait` 无死锁/丢更新，`pathInside` 不误拦正常路径，1/2 选中栏均完整。剩余 P2 为长标题 toast 两行、UTF-16/非标准 rating 边界、2MB 最坏性能等；已按第三轮意见补跑 build9 UTF-16/BOM/JA/long-title、补 post-restart poster 截图、修正 long-title meta 标注。若项目要求 P1 清零后才签收，PhotoViewPicker 选中与 100 条批量仍是阻塞项；按 E 级 PASS_WITH_NOTES 口径可收口。

## 9. D/C 未签收

- 真机 Photo/Document Picker、真实图库、照片权限/隐私弹窗；
- 真机解析性能/大文件、100 条级批量、低内存/发热；
- foldable 半折/2in1 多窗口下的选中栏与封面对话框；
- 读屏/TalkBack、动态字体、RTL；
- 在线 TMDB（未实现，不宣称）。
