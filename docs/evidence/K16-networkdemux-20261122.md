# K-16 SMB 自定义 AVIO 验证

2026-11-22。`OpenSmbDemuxer` 持有 N-09 的只读文件句柄，按偏移向 FFmpeg 提供字节。独立目标公开流元数据、选择视频或音频流、读取该流的包以及按所选流时间基跳转。跳转后的实际位置由下一包的时间戳报告。调用方在同一 worker 上操作 demuxer，可从其他线程取消。 [实现目录](../../entry/src/main/cpp/networkdemux)

输入固定为 MOV/ISO MP4。传给 `avformat_open_input` 的文件名为空，数据来自 `AVFMT_FLAG_CUSTOM_IO`。`io_open` 拒绝额外打开，协议允许列表为空，关闭 MOV 外部数据引用和绝对路径。`avformat_close_input` 之后释放 FFmpeg 当前使用的 AVIO 缓冲区及上下文。 [AVFormatContext 接口](https://ffmpeg.org/doxygen/9.0/structAVFormatContext.html) [AVIO 回调与缓冲区示例](https://ffmpeg.org/doxygen/trunk/avio_read_callback_8c-example.html)

AVIO 支持已知长度和 `SIZE/SET/CUR/END`，在加法前检查范围。到达声明长度时返回 EOF，提前结束视为读取错误，正数短读按实际字节推进。底层单次请求最多 64 KiB，打开和探测合计最多 8 MiB，读包或跳转每次最多 16 MiB。单包交付上限 8 MiB，选择包的扫描上限 1024。AVIO 把操作的 30 秒总截止时间与 10 秒无读进展截止时间中较早的一项传给 SMB。底层等待取该截止时间和本次读取的 10 秒上限中较早的一项，超时会关闭仍有读取请求的上下文。N-09 四参数读取继续使用本次读取的 10 秒上限。SMB 连接阶段的系统 DNS 解析先于 AVIO 启动，AVIO 的读取时限从进入 FFmpeg 操作起算。取消终止当前 demux 会话。

## 主机与 SDK 结果

主机测试实际链接从仓库固定源码构建的 FFmpeg 9.0.2，`libavformat 63.1.102`。本机 FFmpeg 7.1.1 命令生成 3 秒 MPEG‑4 视频及 AAC 音频。样本大小 132029 字节，SHA-256 为 `93c0174f5825fe17d5da8b2c0bd18ab4a7849fed8fa12bd83b969d92d4f8eef9`。

| 检查 | 观测 |
| --- | --- |
| AVIO 位移和边界 | 真实 `avio_seek/avio_read` 到达 4294967333。SIZE/SET/CUR/END、越界与溢出检查通过。真实 EOF、提前 EOF、字节配额、无进展超时和取消的返回值有别。 |
| SMB 等待截止时间 | 主机测试验证 AVIO 传递两个绝对截止时间中较早的一项。无数据管道收到 20 ms 读取截止时间，等待探针记录 `poll` 参数为 19 ms，实测 22–33 ms 返回超时并关闭有未完成请求的上下文。 |
| 选流与跳转 | 视频首包 PTS 0，跳转目标和返回关键帧 PTS 均为 18432，时间基 1/12288。视频 EOF 后跳转至音频 PTS 23552，时间基 1/48000。只读内存输入完成 449 次短读，共提供 94737 字节。 |
| SMB 适配器替身 | 同一合成 MP4 经 N-09 文件替身完成 156 次范围读，跳转到视频 PTS 12288。随后取消并释放文件。 |
| 输入范围 | 固定 MOV 解析拒绝普通 concat 播放列表文本。 |
| OHOS SDK 26.0.0.105，目标 API 20 | arm64-v8a 与 x86_64 均链接成功。ELF 有 `$ORIGIN` RUNPATH 及 16 KiB LOAD 对齐，动态链接仓库 FFmpeg base 的 format、codec、util 和通过 N-09 策略校验的 `libsmb2.so.7`。 |

独立复验确认 SMB 读取采用调用方较早的截止时间，关闭了复审的 P2 项。 [宿主、截止时间和 SDK 校验摘录](artifacts/k16-networkdemux-review.txt)

本次验收限于解封装。真实 NAS 互操作、HAP 设备加载、OHCodec 与 Surface、音频与音画同步、吞吐及延迟仍待验收。默认路由保持关闭。

## 复跑

在仓库根目录用 MSYS2 Bash 运行，`ffmpeg` 用于生成本地合成素材。

```bash
stage="$(mktemp -d .tmp/k16.XXXXXX)"
archive=entry/src/main/cpp/thirdparty/sources/ffmpeg-9.0.2.tar.xz
printf '%s  %s\n' 8c3850283eb25fa026482078a04051e0be17347b09ef81a0849bec15a96e002e "$archive" | sha256sum -c -
mkdir -p "$stage/ffmpeg-src" "$stage/host-ffmpeg"
tar -xJf "$archive" -C "$stage/ffmpeg-src" --strip-components=1
(
    cd "$stage/host-ffmpeg"
    bash ../ffmpeg-src/configure --target-os=cygwin --host-os=cygwin --arch=x86_64 --cc=gcc --cxx=g++ \
        --disable-doc --disable-programs --disable-avdevice --disable-avfilter \
        --disable-swresample --disable-swscale --disable-autodetect --disable-x86asm \
        --disable-network --disable-gpl --disable-nonfree --disable-everything \
        --enable-demuxer=mov --enable-parser=mpeg4video,aac --enable-decoder=mpeg4,aac
    make -j8
)
ffmpeg -nostdin -hide_banner -loglevel error \
    -f lavfi -i 'testsrc2=size=160x96:rate=12' -f lavfi -i 'sine=frequency=440:sample_rate=48000' \
    -map 0:v:0 -map 1:a:0 -t 3 -threads 1 -c:v mpeg4 -g 6 -q:v 4 -c:a aac -b:a 64k \
    -movflags +faststart "$stage/fixture.mp4"
src=entry/src/main/cpp/networkdemux
vendor="$stage/host-ffmpeg"
g++ -std=c++17 -O2 -Wall -Wextra -Werror -pthread -I"$vendor" -I"$stage/ffmpeg-src" \
    "$src/NetworkDemuxer.cpp" "$src/ReadOnlyAvio.cpp" "$src/SmbDemuxSource.cpp" \
    "$src/tests/NetworkDemuxerFixture.cpp" "$src/tests/SmbDemuxSourceFixture.cpp" \
    -Wl,--start-group "$vendor/libavformat/libavformat.a" "$vendor/libavcodec/libavcodec.a" \
    "$vendor/libavutil/libavutil.a" -Wl,--end-group -lm -lbcrypt -o "$stage/fixture.exe"
"$stage/fixture.exe" "$stage/fixture.mp4"
```

交叉构建复用仓库 FFmpeg base 与 N-09 复审生成的 SMB 策略前缀。 [生成 SMB 策略前缀](N09-SMB-transport-20261122.md)

```bash
sdk='/e/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/native'
smb="$PWD/.tmp/k38-smb-transport-20261122/review/policy/entry/src/main/cpp/thirdparty"
cmake="$sdk/build-tools/cmake/bin/cmake.exe"
for abi in arm64-v8a x86_64; do
    "$cmake" -S "$src" -B "$stage/sdk-$abi" -G Ninja \
        -DCMAKE_MAKE_PROGRAM="$sdk/build-tools/cmake/bin/ninja.exe" \
        -DCMAKE_TOOLCHAIN_FILE="$sdk/build/cmake/ohos.toolchain.cmake" \
        -DOHOS_ARCH="$abi" -DOHOS_STL=c++_static -DOHOS_COMPATIBLE_SDK_VERSION=20 \
        -DCMAKE_BUILD_TYPE=Release -DHYP_SMB2_ROOT="$smb/$abi"
    "$cmake" --build "$stage/sdk-$abi"
    "$sdk/llvm/bin/llvm-readelf.exe" -h -d -lW "$stage/sdk-$abi/libhyplayer_networkdemux.so"
done
```
