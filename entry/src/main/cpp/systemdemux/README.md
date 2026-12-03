# S-04 本地解封装探测

`hyplayer_systemdemux` 接收由调用方判定为明文的本地文件区间。它复制文件描述符，探测源与轨道格式，按显式选择的轨道读取压缩样本。应用持有的原 FD 可在 `Open` 返回后关闭。文件内容及长度应在会话内保持稳定。

`Sample` 保留 SDK 的微秒 PTS 和原始 flags。数据起点已按 SDK 的 offset 拷贝，`bytes` 由调用方持有。轨道到达 EOS 后重复读会返回同一 EOS。seek 对 SDK 已选轨道生效，成功时清除这些轨道的 EOS 与读错误，并递增样本的 generation。SDK seek 失败会暂停读取，直至重试成功或重新打开。检测到 SDK DRM 错误时会话停止读包与 seek。关闭按样本 buffer、demuxer、source、FD 的顺序释放，并等待当前读取结束。会话对象的销毁由调用方在线程退出后负责。

## 构建

从仓库根目录运行。探测可执行文件由独立 CMake 选项开启。

```powershell
$ndk = 'E:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/native'
$src = 'entry/src/main/cpp/systemdemux'
$stage = Join-Path ([IO.Path]::GetTempPath()) ('hyplayer-s04-' + [Guid]::NewGuid().ToString('N'))
foreach ($abi in 'arm64-v8a', 'x86_64') {
    cmake -S $src -B "$stage/$abi" -G Ninja "-DCMAKE_MAKE_PROGRAM=$ndk/build-tools/cmake/bin/ninja.exe" "-DCMAKE_TOOLCHAIN_FILE=$ndk/build/cmake/ohos.toolchain.cmake" "-DOHOS_ARCH=$abi" -DOHOS_COMPATIBLE_SDK_VERSION=20 -DOHOS_STL=c++_static -DHY_SYSTEMDEMUX_BUILD_PROBE=ON
    if ($LASTEXITCODE -ne 0) { throw "CMake configure failed for $abi" }
    cmake --build "$stage/$abi"
    if ($LASTEXITCODE -ne 0) { throw "CMake build failed for $abi" }
}
```

## 样本

MP4 使用 320×180、12 fps、固定 1 秒 GOP 的 H.264 和 48 kHz 单声道 AAC。`slice.bin` 把同一个 MP4 放进带前缀和后缀的文件，用于测试非零 offset，真实区间长度取生成的 MP4 大小。RMVB 样本使用 stock FFmpeg 提供的 RV20 编码，RV40 需单独取证。

```powershell
$fixtures = Join-Path $stage 'fixtures'
New-Item -ItemType Directory -Path $fixtures | Out-Null
$mp4 = Join-Path $fixtures 'baseline.mp4'
ffmpeg -hide_banner -loglevel error -n -f lavfi -i 'testsrc2=size=320x180:rate=12' -f lavfi -i 'sine=frequency=1000:sample_rate=48000' -t 2 -c:v libx264 -profile:v baseline -pix_fmt yuv420p -g 12 -keyint_min 12 -sc_threshold 0 -bf 0 -threads:v 1 -c:a aac -ac 1 -movflags +faststart $mp4
if ($LASTEXITCODE -ne 0) { throw 'MP4 fixture generation failed' }

$legacy = @(
    @{file='sample.avi'; codec='mpeg4'; format='avi'},
    @{file='sample.wmv'; codec='wmv2'; format='asf'},
    @{file='sample.asf'; codec='wmv2'; format='asf'},
    @{file='sample.rmvb'; codec='rv20'; format='rm'},
    @{file='sample.vob'; codec='mpeg2video'; format='vob'}
)
foreach ($item in $legacy) {
    ffmpeg -hide_banner -loglevel error -n -i $mp4 -map '0:v:0' -an -c:v $item.codec -f $item.format (Join-Path $fixtures $item.file)
    if ($LASTEXITCODE -ne 0) { throw "Fixture generation failed for $($item.file)" }
}
ffmpeg -hide_banner -loglevel error -n -i $mp4 -c copy -f flv (Join-Path $fixtures 'sample.flv')
if ($LASTEXITCODE -ne 0) { throw 'FLV fixture generation failed' }

$bytes = [IO.File]::ReadAllBytes($mp4)
$sliceLength = $bytes.Length
$envelope = [byte[]]::new(1024 + $sliceLength + 257)
[Array]::Copy($bytes, 0, $envelope, 1024, $sliceLength)
[IO.File]::WriteAllBytes((Join-Path $fixtures 'slice.bin'), $envelope)
```

## 宿主验证

以下命令使用 MSYS2 的 GCC 编译宿主桩。测试覆盖区间与非普通 FD 校验、复制 FD 后的生命周期、选轨、样本范围、原始 PTS、组合 EOS、seek 失败恢复、seek 和 close 与读取的互斥。系统解封装与解码行为由设备步骤验证。

```powershell
$msys = 'C:/tools/msys64/usr/bin'
$env:Path = "$msys;" + $env:Path
$hostTest = Join-Path $stage 'systemdemux_host_test.exe'
& "$msys/g++.exe" -std=gnu++17 -Wall -Wextra -Wno-attributes '-D__availability__(...)=' -pthread -I $src -idirafter "$ndk/sysroot/usr/include" "$src/SystemDemuxer.cpp" "$src/tests/SystemDemuxerHostTest.cpp" -o $hostTest
if ($LASTEXITCODE -ne 0) { throw 'Host test build failed' }
& $hostTest "$fixtures/slice.bin"
if ($LASTEXITCODE -ne 0) { throw 'Host test failed' }
```

## 设备和模拟器

为每个设备记录 OS/API、ABI、构建、样本 SHA-256 及原始输出。用对应 ABI 的 ELF，在专用设备或模拟器上的独立目录执行。下面的 `$device` 和 `$abi` 由当前目标确定。

```powershell
$hdc = Join-Path (Split-Path -Parent $ndk) 'toolchains/hdc.exe'
$remote = '/data/local/tmp/hyplayer-s04'
& $hdc -t $device shell "mkdir -p $remote"
& $hdc -t $device file send "$stage/$abi/s04_systemdemux_probe" "$remote/probe"
& $hdc -t $device shell "chmod 700 $remote/probe"
foreach ($file in (Get-ChildItem -LiteralPath $fixtures -File)) {
    & $hdc -t $device file send $file.FullName "$remote/$($file.Name)"
}

& $hdc -t $device shell "$remote/probe verify-mp4 $remote/baseline.mp4"
& $hdc -t $device shell "$remote/probe verify-mp4 $remote/slice.bin 1024 $sliceLength"
& $hdc -t $device shell "$remote/probe verify-mp4 $remote/slice.bin 1024 $($sliceLength + 258)"
& $hdc -t $device shell "$remote/probe surface-mp4 $remote/baseline.mp4"

foreach ($file in 'sample.avi', 'sample.wmv', 'sample.asf', 'sample.rmvb', 'sample.flv', 'sample.vob') {
    & $hdc -t $device shell "$remote/probe probe-clear $remote/$file"
}
```

`verify-mp4` 检查双轨元数据、包数量、PTS、双轨 EOS 以及 1 秒 seek 后双轨读包与 generation。正常 MP4 与合法文件区间预期退出码为 0，超出文件末尾的区间预期报 `invalid_argument`。`surface-mp4` 需要输出 `surface_acquired=1`，表明离屏 ImageReceiver 已取得 OHCodec 提交的画面。若 shell 缺少媒体或图形服务权限，记录失败点并用独立测试 HAP 的 Surface 执行相同探测。

传统容器逐个记录打开结果、轨道 MIME、样本数、原始 PTS 与 seek 状态。`probe-clear` 只读取已知明文样本的开头，`packets` 和 `eos` 描述本次探测范围。设备层证据仍待补齐，传统容器和播放支持按各设备实测登记。[ROADMAP §3.4](../../../../../docs/ROADMAP.md) · [K-15 与线程模型](../../../../../docs/research/01-playback-engine.md)

## 接入边界

控制线程在 seek 成功后清理提交队列并 flush 解码器，消费端用 generation 丢弃旧样本。视频链路在有效 Surface 租约内提交，持续渲染由播放时钟调度。音频链路负责解码 AAC、写入 OHAudio 和提供主时钟。传统容器的 PTS 缺失规则由设备探测确定，再由播放层统一决定时间戳合成策略。[解封装指南](https://developer.huawei.com/consumer/en/doc/harmonyos-guides/audio-video-demuxer/) · [同步视频解码指南](https://developer.huawei.com/consumer/en/doc/harmonyos-guides/synchronous-video-decoding/)

## 连续视频会话

`hyplayer_surface_video` 把已打开的本地解封装会话交给单一 worker。调用方保证 Surface 在整个会话内有效。`Poll` 用 SDK 输出 PTS 和稳态时钟调度画面，最多持有一个等待解码器输入的样本和一个待呈现的输出索引。暂停期间保留时钟偏移，恢复后继续推进。

seek 对视频轨取之前的同步点，释放持有输出、flush 并重启解码器。已验证的 SDK 从同步样本补给 AVC 参数集。会话沿新代次喂包，丢弃目标时间以前的解码输出。在真实输出 EOS 时进入 Drained。Stop 与 Cancel 用相同资源释放路径，状态按调用原因记录。

启动、进度和排空分别设解码等待预算。已取得的输出按 PTS 等待呈现，呈现或归还后开始计算下一段解码等待。暂停期间冻结这些预算。会话销毁会先归还持有的输出索引，再销毁解码器。同步查询可限时返回，文件读取、解码器刷新及 Surface 操作仍可能阻塞至系统调用返回。宿主桩 `tests/SurfaceVideoSessionHostTest.cpp` 可用上面的 GCC 参数编译，输入文件换为 `SurfaceVideoSession.cpp` 和该桩测试，运行时无需媒体文件。音频接入时由上层主时钟提供同步基准。

## AAC 到 PCM

`hyplayer_aac_pcm` 接收带 ASC 的原始 AAC 访问单元或带完整头部的 ADTS 帧。`ReadAacTrackConfig` 从本地 AAC 轨读取封装标志并复制可用的 ASC。解码器验证 ADTS 帧边界，按配置原样提交压缩数据。解码 worker 串行提交样本、读取 PCM、flush 和关闭。每次读取复制单块交织 S16LE，报告 SDK 的采样率、声道数、PTS、代次和 EOS，并在返回前归还 SDK 输出索引。

上游在 seek 后清理持有的包和 PCM，调用 `Flush` 以递增代次。`TryAgain` 时调用方保留同一个输入包。音频输出端以有界队列消费这些 PCM，渲染帧位可以用于后续主时钟接入。宿主桩 `tests/AacPcmDecoderHostTest.cpp` 可用上面的 GCC 参数和 `AacPcmDecoder.cpp` 编译，无需媒体文件。[同步音频解码指南](https://developer.huawei.com/consumer/en/doc/harmonyos-guides/synchronous-audio-decoding/)
