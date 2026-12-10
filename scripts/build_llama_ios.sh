#!/usr/bin/env bash
# 为 iOS（arm64 真机）编译 llama.cpp 静态库，并把所有 .a 合并成一个 libllama_all.a
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
LLAMA_TAG="${LLAMA_TAG:-v1.1.1}"
LLAMA_DIR="$ROOT/third_party/llama.cpp"
BUILD_DIR="$ROOT/build/llama-ios"
PRODUCTS="$ROOT/build/llama-products"
LIB_DIR="$ROOT/build/lib"
DEPLOYMENT_TARGET="${DEPLOYMENT_TARGET:-16.0}"

if [ ! -d "$LLAMA_DIR" ]; then
  echo "==> 拉取 llama.cpp $LLAMA_TAG"
  mkdir -p "$ROOT/third_party"
  git clone --depth 1 --branch "$LLAMA_TAG" https://github.com/ggml-org/llama.cpp "$LLAMA_DIR"
fi

echo "==> CMake 生成 iOS 工程"
cmake -S "$LLAMA_DIR" -B "$BUILD_DIR" -G Xcode \
  -DCMAKE_SYSTEM_NAME=iOS \
  -DCMAKE_OSX_ARCHITECTURES=arm64 \
  -DCMAKE_OSX_DEPLOYMENT_TARGET="$DEPLOYMENT_TARGET" \
  -DCMAKE_XCODE_ATTRIBUTE_ONLY_ACTIVE_ARCH=NO \
  -DCMAKE_XCODE_ATTRIBUTE_CODE_SIGNING_ALLOWED=NO \
  -DCMAKE_XCODE_ATTRIBUTE_CODE_SIGNING_REQUIRED=NO \
  -DBUILD_SHARED_LIBS=OFF \
  -DLLAMA_BUILD_COMMON=OFF \
  -DLLAMA_BUILD_TESTS=OFF \
  -DLLAMA_BUILD_TOOLS=OFF \
  -DLLAMA_BUILD_EXAMPLES=OFF \
  -DLLAMA_BUILD_SERVER=OFF \
  -DLLAMA_BUILD_APP=OFF \
  -DGGML_METAL=ON \
  -DGGML_METAL_EMBED_LIBRARY=ON \
  -DGGML_ACCELERATE=ON \
  -DGGML_BLAS=ON \
  -DGGML_OPENMP=OFF \
  -DGGML_NATIVE=OFF

echo "==> xcodebuild 编译 llama 静态库"
rm -rf "$PRODUCTS"
mkdir -p "$PRODUCTS"
xcodebuild -project "$BUILD_DIR/llama.cpp.xcodeproj" \
  -target llama \
  -configuration Release \
  -sdk iphoneos \
  ARCHS=arm64 \
  CONFIGURATION_BUILD_DIR="$PRODUCTS" \
  build

echo "==> 合并静态库"
mkdir -p "$LIB_DIR"
rm -f "$LIB_DIR/libllama_all.a"
count=$(find "$PRODUCTS" -maxdepth 1 -name '*.a' | wc -l | tr -d ' ')
if [ "$count" -eq 0 ]; then
  echo "没有生成任何 .a 文件，检查上面的 xcodebuild 日志"
  exit 1
fi
libtool -static -o "$LIB_DIR/libllama_all.a" "$PRODUCTS"/*.a

ls -lh "$LIB_DIR/libllama_all.a"
echo "==> llama.cpp 静态库就绪"
