#!/usr/bin/env bash
# 直接调用 swiftc 把 Sources 编译成 .app，不依赖 xcodeproj，全程无签名
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD="$ROOT/build"
APP="$BUILD/LocalAI.app"
SDK="$(xcrun --sdk iphoneos --show-sdk-path)"
DEPLOYMENT_TARGET="${DEPLOYMENT_TARGET:-16.0}"
PB=/usr/libexec/PlistBuddy

rm -rf "$APP"
mkdir -p "$APP"
cp "$ROOT/Sources/Info.plist" "$APP/Info.plist"

if [ -f "$ROOT/Resources/AppIcon.png" ]; then
  echo "==> 生成图标"
  sips -s format png -z 120 120 "$ROOT/Resources/AppIcon.png" --out "$APP/AppIcon60x60@2x.png" >/dev/null
  sips -s format png -z 180 180 "$ROOT/Resources/AppIcon.png" --out "$APP/AppIcon60x60@3x.png" >/dev/null
fi

if compgen -G "$ROOT/Resources/Models/*.gguf" > /dev/null; then
  echo "==> 打包内置模型"
  mkdir -p "$APP/Models"
  cp "$ROOT/Resources/Models/"*.gguf "$APP/Models/"
  du -sh "$APP/Models"
else
  echo "==> 无内置模型（纯空包）"
fi

SOURCES=()
while IFS= read -r line; do SOURCES+=("$line"); done < <(find "$ROOT/Sources" -maxdepth 1 -name '*.swift' | sort)
if [ "${#SOURCES[@]}" -eq 0 ]; then
  echo "找不到 Swift 源文件"
  exit 1
fi

echo "==> swiftc 编译（${#SOURCES[@]} 个文件）"
xcrun --sdk iphoneos swiftc \
  -O -whole-module-optimization -parse-as-library -swift-version 5 \
  -target "arm64-apple-ios${DEPLOYMENT_TARGET}" \
  -sdk "$SDK" \
  -import-objc-header "$ROOT/Sources/LocalAI-Bridging-Header.h" \
  -I "$ROOT/third_party/llama.cpp/include" \
  -I "$ROOT/third_party/llama.cpp/ggml/include" \
  -L "$BUILD/lib" -lllama_all \
  -framework UIKit -framework SwiftUI -framework Foundation \
  -framework Metal -framework MetalKit -framework Accelerate \
  -framework CoreGraphics -framework CoreFoundation \
  -framework WebKit -framework PDFKit \
  -framework CoreLocation -framework Contacts -framework CoreBluetooth \
  -framework Photos -framework Vision -framework CoreTelephony -framework EventKit \
  -framework AVFoundation -framework Network -framework NetworkExtension \
  -lc++ \
  "${SOURCES[@]}" \
  -o "$APP/LocalAI"

chmod +x "$APP/LocalAI"

echo "==> 补全 dt* 元信息"
SDK_VERSION="$(xcrun --sdk iphoneos --show-sdk-version)"
XCODE_VERSION="$(xcodebuild -version | awk 'NR==1 {print $2}')"
XCODE_BUILD="$(xcodebuild -version | awk 'NR==2 {print $3}')"
XCODE_NUMBER="$(printf '%s' "$XCODE_VERSION" | awk -F. '{printf "%d%02d", $1, $2}')"

set_key() {
  "$PB" -c "Delete :$1" "$APP/Info.plist" >/dev/null 2>&1 || true
  "$PB" -c "Add :$1 string $2" "$APP/Info.plist"
}

set_key DTSDKName "iphoneos${SDK_VERSION}"
set_key DTPlatformVersion "$SDK_VERSION"
set_key DTXcode "$XCODE_NUMBER"
set_key DTXcodeBuild "$XCODE_BUILD"
set_key DTPlatformName "iphoneos"
set_key CFBundleExecutable "LocalAI"

echo "==> 校验产物"
plutil -lint "$APP/Info.plist"
file "$APP/LocalAI"
otool -L "$APP/LocalAI" | head -20 || true

echo "==> app 目录：$APP"
