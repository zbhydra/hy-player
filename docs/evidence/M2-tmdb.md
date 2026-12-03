# L-17 TMDB 电影匹配与封面预览

2026-11-22，单条封面预览与批量逐项确认通过 19 个主机用例和独立复核。组合 HAP 已构建并在 API 26 手机模拟器安装。在线界面和真实 TMDB 账号联调待验收。[组合 HAP 与安装记录](N07-webdav-seekable-20261122.md)

## 操作入口

在设置的「媒体资料」下打开「TMDB 电影资料」，保存 API 读取令牌以启用搜索。长按选中一条普通视频，点「TMDB」，核对片名和可选年份。搜索结果显示片名、年份、原名和简介。选中对应电影后点「应用资料」，将片名、年份、简介、评分、类型和可用海报保存到媒体库。

本地 NFO 资料和手动设置的封面优先。令牌由系统 Asset Store 管理，「关闭并移除令牌」会删除凭据。搜索发送用户确认的片名和可选年份，应用资料时按所选电影的 TMDB ID 获取详情。本地海报保存在应用沙箱。接口和署名依据见 [TMDB 应用认证](https://developer.themoviedb.org/docs/authentication-application)、[海报地址](https://developer.themoviedb.org/docs/image-basics) 和 [署名要求](https://developer.themoviedb.org/docs/faq)。

## 封面预览与批量确认

单条匹配可先查看所选候选的封面，再决定是否应用资料。媒体库可对公开媒体或多选项发起批量搜索。各条目可以查看候选、确认或取消勾选，保存只处理已确认并勾选的项。只有返回第一页且总页数为一页、结果完整、片名与年份严格唯一时，才建议对应候选。应用仍需用户确认。

## 单条匹配的早期构建与回归

- Hvigor 6.26.9 执行 `assembleHap --mode module -p product=default -p buildMode=debug --no-daemon`，构建通过。归档包包含 TMDB 代码和署名图像。[未签名 HAP](artifacts/m2tmdb-0e5ef17c-unsigned.hap) · [SHA-256](artifacts/m2tmdb-SHA256SUMS.txt)
- 本地回归加载搜索、请求、凭据和媒体库源码，替换 HarmonyOS Kit 接口，在临时目录执行读写。覆盖旧版库、按文件名预填、查询参数编码、响应校验、令牌缺失和禁用、私密条目、搜索后确认、手动封面优先、海报下载失败和库写入失败回滚。
- 模拟 HTTP 401、429、超时和无效 JSON。验证停用令牌或将条目标记为私密时，在途搜索结果会被丢弃。检查凭据只随 API 请求发送，中英文资源引用一致。
- 早期构建从开发机匿名访问搜索地址时返回 HTTP 401。真实账号的搜索、预览和批量保存仍需设备验证。
