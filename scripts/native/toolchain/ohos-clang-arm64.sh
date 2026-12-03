#!/usr/bin/env bash
# OHOS clang driver wrapper for aarch64-linux-ohos (FFmpeg/OpenSSL/autotools).
# Uses the Windows DevEco SDK clang.exe with an explicit target and sysroot.
set -euo pipefail
SDK="${HYP_OHOS_SDK_NATIVE:-E:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/native}"
exec "${SDK}/llvm/bin/clang.exe"   --target=aarch64-linux-ohos   --sysroot="${SDK}/sysroot"   -D__MUSL__ "$@"
