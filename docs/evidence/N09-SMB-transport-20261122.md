# N-09 SMB 文件源验证

2026-11-22。`cpp/smb` 提供独立的 OHOS CMake 目标和 NAPI 请求接口。`SmbByteSource` 通过注入的传输适配 N-07 的 `SeekableByteSource`。异步准备取得文件长度和原生句柄。读取按偏移串行，最多排队四个请求，单次最多 1 MiB。来源持有原生句柄，调用方结束使用时调用来源的 `close()`。

连接使用显式 host、共享和独立的 NTLMSSP 凭据。签名必需。调用方必须提供加密策略，要求加密时仅协商 SMB3。目录和文件操作在同一个共享内按级打开并检查重解析属性，父目录句柄保持只读共享，直至上下文关闭。取消读取会作废调用方结果，已发请求在操作时限内收尾。关闭来源会停止 socket 等待并释放会话。通过主机名连接时，系统 DNS 返回前的等待仍取决于系统解析器。 [SMB2 CREATE](https://learn.microsoft.com/en-us/openspecs/windows_protocols/ms-smb2/e8fb45c1-a03d-44ca-b7ae-47385cfd7997)

上游 7.0.0 的高层连接 API 无法返回 SESSION_SETUP 的 Guest 和 Null 标志，因此可选构建应用 `libsmb2-client-session.patch`。补丁在原有认证回调中拒绝 Guest 和 Null，在启用 seal 前完成最后一条认证响应的签名检查。可选目标验证当前补丁的 SHA-256 和所链接 ELF 的 SHA-256。补丁 SHA-256 为 `5d0057547e8e47c5d51376408fcd938ec3a88c0645dcc846d10deda1a89de239`。 [会话标志规范](https://learn.microsoft.com/en-us/openspecs/windows_protocols/ms-smb2/0324190f-a31b-4666-9fa9-5c624273a694) [本项目补丁](../../scripts/native/patches/libsmb2-client-session.patch)

密码更换、清空和销毁时，libsmb2 擦除会话和 NTLMSSP 里的密码副本再释放。NTLMSSP 初始化失败走同一销毁路径。已确认的 UTF-16 密码、NT 哈希和客户端派生密钥临时缓冲区也在释放或离开作用域前擦除。正式接入从 Asset Store 按需取凭据并交给原生短生命周期缓冲区。独立验证桥接收的 ArkTS 字符串仍由运行时管理。

文件和目录会话检查 TREE_CONNECT 返回的磁盘共享类型。`IPC$` 的管道类型供共享枚举使用。枚举的正数 WERROR 单独映射，`ERROR_ACCESS_DENIED` 向调用方返回权限错误，`ERROR_MORE_DATA` 返回标记为截断的部分结果。 [TREE_CONNECT 类型](https://learn.microsoft.com/en-us/openspecs/windows_protocols/ms-smb2/dd34e26c-a75e-47fa-aab2-6efc27502e96) [NetrShareEnum 状态](https://learn.microsoft.com/en-us/openspecs/windows_protocols/ms-srvs/c4a98e7b-d416-439c-97bd-4d9f52f8ba52)

| 验证 | 结果 |
| --- | --- |
| OHOS SDK 26.0.0.105，目标 API 20 | `arm64-v8a` 和 `x86_64` 均编译和链接通过。桥的 DT_NEEDED 为 `libsmb2.so.7`，RUNPATH 为 `$ORIGIN`。 |
| MSYS 原生 API 替身 | 本地路径拒绝、`NTLM_USER_FILE` 拒绝、签名和 seal 参数、共享与目录列表、重解析拒绝、stat、4 GiB 以上偏移、短读、EOF 和关闭进行中的读取通过。 |
| 独立复审替身 | 在 `-O2` 下核对密码更换、清空和 NTLMSSP 分配失败时的释放前擦除。TREE_CONNECT 检查允许磁盘共享和 IPC 枚举并拒绝不匹配的类型。枚举覆盖权限错误与部分结果。N-API 创建、发布或排队失败后没有待处理的 Promise，读取状态可恢复。 |
| SDK TypeScript 严格编译及 Node 替身 | 门禁、4 GiB 以上偏移、请求串行、短读、EOF、取消后迟到回调、关闭及超时映射通过。 |
| SDK HAP packer | 独立 unsigned HAP 的两 ABI 均保留 `libhyplayer_smb.so` 和 `libsmb2.so.7` 的原始文件名和字节。 |

复审重建的两 ABI 导出符号与上一次可选构建一致。原始源码 tarball 和仓库内两 ABI 库通过 K-38 的哈希复查。当前补丁的可选构建拒绝旧补丁前缀。 两轮独立复审完成密码副本清除、deferred、共享类型和增量配置验证。

两 ABI 的 Ninja `RERUN_CMAKE` 均登记了补丁、构建记录与 `libsmb2.so.7` 的绝对路径。在同一构建目录把库和记录换成旧版后，`cmake --build` 自动重新配置并拒绝旧哈希，已生成的桥接库哈希保持一致。恢复两个文件后，再次执行同一命令成功并复现了初始哈希。 [双 ABI 哈希、可选 HAP 与增量构建摘录](artifacts/n09-transport-review.txt)

本次环境缺可用的本机 Samba，Docker daemon 未运行。真实 NTLMv2 认证、签名与 seal 协商、重解析服务端语义、NAS 范围读取、设备安装和动态加载仍待验收。G-E2 和 G-E4 仍控制正式发布，默认产品构建保持 SMB 关闭。

## 复跑独立构建和替身

从仓库根目录在 MSYS2 Bash 中运行。Git、Node 和 SDK 路径按本工作站填写。

```bash
export PATH="/c/Program Files/Git/cmd:/c/Program Files/nodejs:$PATH"
stage="$(mktemp -d .tmp/n09.XXXXXX)"
staged="$stage/policy"
native="$staged/entry/src/main/cpp/thirdparty"
cpp=entry/src/main/cpp/smb
sdk='/e/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/native'
cmake="$sdk/build-tools/cmake/bin/cmake.exe"
mkdir -p "$staged/scripts/native/patches" "$native/sources"
cp scripts/native/{common,build-libsmb2}.sh "$staged/scripts/native/"
cp scripts/native/patches/libsmb2-client-session.patch "$staged/scripts/native/patches/"
cp entry/src/main/cpp/thirdparty/sources/libsmb2-7.0.0-*.tar.gz "$native/sources/"
HYP_LIBSMB2_CLIENT_POLICY=1 bash "$staged/scripts/native/build-libsmb2.sh" --jobs 4

for abi in arm64-v8a x86_64; do
    "$cmake" -S "$cpp" -B "$stage/bridge-$abi" -G Ninja \
        -DCMAKE_MAKE_PROGRAM="$sdk/build-tools/cmake/bin/ninja.exe" \
        -DCMAKE_TOOLCHAIN_FILE="$sdk/build/cmake/ohos.toolchain.cmake" \
        -DOHOS_ARCH="$abi" -DOHOS_STL=c++_static -DOHOS_COMPATIBLE_SDK_VERSION=20 \
        -DCMAKE_BUILD_TYPE=Release -DHYP_SMB2_ROOT="$PWD/$native/$abi"
    "$cmake" --build "$stage/bridge-$abi"
    "$sdk/llvm/bin/llvm-readelf.exe" -d "$stage/bridge-$abi/libhyplayer_smb.so"
done

g++ -std=c++17 -D_POSIX_C_SOURCE=200809L -Wall -Wextra -Werror -pthread \
    -I"$native/x86_64/include" "$cpp/SmbTransport.cpp" "$cpp/tests/SmbTransportFixture.cpp" \
    -o "$stage/native-fixture.exe"
"$stage/native-fixture.exe"

adapter="$stage/adapter"
mkdir -p "$adapter/core/player" "$adapter/features/network"
cp entry/src/main/ets/core/player/SeekableByteSource.ets "$adapter/core/player/SeekableByteSource.ts"
cp entry/src/main/ets/features/network/SmbByteSource.ets "$adapter/features/network/SmbByteSource.ts"
cp "$cpp/tests/SmbByteSourceFixture.cjs" "$adapter/fixture.cjs"
tsc="$sdk/../ets/build-tools/ets-loader/node_modules/typescript/lib/tsc.js"
node "$tsc" --strict --skipLibCheck --target ES2022 --module commonjs \
    --outDir "$adapter/dist" "$adapter/features/network/SmbByteSource.ts"
node "$adapter/fixture.cjs"
```

解压现有 unsigned HAP 至临时目录，将两个构建产物放入对应的 `libs/<abi>/`，从该目录调用 SDK `toolchains/lib/app_packing_tool.jar`。复审产物位于 `.tmp/k38-smb-transport-20261122/review/smb-packing-check-unsigned.hap`。

```text
java -jar app_packing_tool.jar --mode hap --json-path module.json \
    --index-path resources.index --resources-path resources --lib-path libs \
    --ets-path ets --pack-info-path pack.info --pkg-context-path pkgContextInfo.json \
    --out-path smb-packing-check-unsigned.hap --force true
```
