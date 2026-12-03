# G-24 旧全屏播放器回归

2026-11-25，PlayerView 提取候选在 Native SDK 26.0.0.105 构建。V1 在 `CompileArkTS` 因 `10605038` 的未定型对象字面量失败。V2 使用 `PlayerViewLifecycle` 类构造，产出签名 Debug `e14761e5` 与未签名 Release `8c9a4ddd`。候选宿主记录两组各 6 项和一组 7 项通过，独立复核确认两份 Debug 包使用同一证书和单台 M0 配置。V2 已清理 309,054,846 字节的可重建构建目录和缓存。[V1 编译失败](artifacts/g24-legacy-player-view-e14761e5/v1-build-failure.json) · [独立 SDK 复核](artifacts/g24-legacy-player-view-e14761e5/sdk-review.json) · [构建清理](artifacts/g24-legacy-player-view-e14761e5/build-cleanup.json)

M0_Phone_Land API 26 x86_64 以保留数据的 `install -r` 装入 `e14761e5`。进程 3439 在媒体库打开本轮导入的 75 秒合成样片，旧 `PlayerPage` 显示后由 Engine A 以 FD 打开，`gen=1`。SDK 记录首帧，`HYMETRIC` 的打开到首帧为 253 ms，首帧后按试次暂停。[候选安装](artifacts/g24-legacy-player-view-e14761e5/candidate-installed.json) · [页面生命周期](artifacts/g24-legacy-player-view-e14761e5/raw-PlayerPage.log) · [打开与首帧](artifacts/g24-legacy-player-view-e14761e5/raw-HYMETRIC.log)

打开「更多」后，面板显示「媒体信息」。第一次实际返回关闭面板，全屏仍在，采集窗口无页面退场和 SDK 释放事件。第二次实际返回触发页面隐藏并回到媒体库，SDK 在 12:56:24.980 记录 `release() resolved attempt=0`。[面板控件](artifacts/g24-legacy-player-view-e14761e5/more-panel-visible.json) · [首次返回](artifacts/g24-legacy-player-view-e14761e5/first-back.json) · [第二次返回](artifacts/g24-legacy-player-view-e14761e5/legacy-normal-release.json) · [SDK 原始日志](artifacts/g24-legacy-player-view-e14761e5/raw-AvProbe.log)

只删除本轮导入项，再通过 `install -r` 回退 `5d420a67`。回退后保有 4 项媒体、7 张播放列表和仅本地模式。设备安装时间相同，更新时间变为 `1795582615349`。两次安装均由主机签包、成功回执与只读设备元数据关联，设备包散列字段为空。12:57:33.691 核对 M0 已停机，专用端口 14151 无活动监听，早先的 HDC 离线项仍在，其他会话及转发记录前后相符。[回退安装](artifacts/g24-legacy-player-view-e14761e5/restored-main.json) · [媒体库恢复](artifacts/g24-legacy-player-view-e14761e5/library-restored.json) · [官方停机](artifacts/g24-legacy-player-view-e14761e5/stop-and-hdc.json)

本轮 E 证据覆盖旧全屏的起播和返回。迷你与全屏共用 Surface、窗口切换及正式设备范围待验。[来源与散列](artifacts/g24-legacy-player-view-e14761e5/archive-check.json) · [归档 SHA-256](artifacts/g24-legacy-player-view-e14761e5/SHA256SUMS.txt)
