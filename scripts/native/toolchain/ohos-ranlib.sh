#!/usr/bin/env bash
# Wrapper for SDK llvm-ranlib.exe so build systems never see a path with spaces.
set -euo pipefail
SDK="${HYP_OHOS_SDK_NATIVE:-E:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/native}"
exec "${SDK}/llvm/bin/llvm-ranlib.exe" "$@"
