#!/bin/bash
# 构建 app 内置的本地翻译 helper。llama.cpp 源码放在构建缓存里，不把大块第三方源码入库。
set -euo pipefail

ARCH="${MISCKIT_ARCH:-arm64}"
if [ "$ARCH" != "arm64" ]; then
    echo "跳过本地翻译 helper（仅 arm64 提供本地模型）"
    exit 0
fi

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SCRATCH="${MISCKIT_SCRATCH:-$HOME/.cache/misckit-build}"
HELPER_ROOT="$SCRATCH/translate-helper-$ARCH"
LLAMA_DIR="$HELPER_ROOT/llama.cpp"
BUILD_DIR="$HELPER_ROOT/build"
LLAMA_TAG="b13792"
CMAKE="${MISCKIT_CMAKE:-}"
if [ -z "$CMAKE" ]; then
    if command -v cmake >/dev/null 2>&1; then
        CMAKE="$(command -v cmake)"
    elif [ -x "$HOME/.cache/misckit-build/tools/cmake/bin/cmake" ]; then
        CMAKE="$HOME/.cache/misckit-build/tools/cmake/bin/cmake"
    else
        echo "缺少 cmake：请先安装 CMake 后重试"; exit 1
    fi
fi

mkdir -p "$HELPER_ROOT"
if [ ! -d "$LLAMA_DIR/.git" ]; then
    git clone --depth 1 --branch "$LLAMA_TAG" https://github.com/ggml-org/llama.cpp.git "$LLAMA_DIR"
fi
# 每次都重新配置：保证 CMakeLists 里的选项（如 LLAMA_OPENSSL=OFF）能覆盖旧缓存。
"$CMAKE" -S "$ROOT/Helper/TranslateHelper" -B "$BUILD_DIR" \
    -DCMAKE_BUILD_TYPE=Release \
    -DLLAMA_CPP_DIR="$LLAMA_DIR" \
    -DLLAMA_OPENSSL=OFF >/dev/null
"$CMAKE" --build "$BUILD_DIR" --target MiscKitTranslateHelper -j 8 >/dev/null
echo "$BUILD_DIR/MiscKitTranslateHelper"
