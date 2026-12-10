#!/usr/bin/env bash
# 把 .app 打成未签名 ipa（Payload 目录 + zip）
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP="$ROOT/build/LocalAI.app"
DIST="$ROOT/dist"
PB=/usr/libexec/PlistBuddy

if [ ! -d "$APP" ]; then
  echo "缺少 $APP"
  exit 1
fi

VERSION="$("$PB" -c "Print :CFBundleShortVersionString" "$APP/Info.plist")"
BUILD_NUMBER="$("$PB" -c "Print :CFBundleVersion" "$APP/Info.plist")"
SUFFIX="${IPA_SUFFIX:-}"
NAME="LocalAI-${VERSION}-b${BUILD_NUMBER}${SUFFIX:+-$SUFFIX}-unsigned.ipa"

rm -rf "$DIST"
mkdir -p "$DIST/Payload"
cp -R "$APP" "$DIST/Payload/LocalAI.app"
rm -rf "$DIST/Payload/LocalAI.app/_CodeSignature"

if [ ! -f "$DIST/Payload/LocalAI.app/LocalAI" ]; then
  echo "可执行文件缺失"
  exit 1
fi

(cd "$DIST" && zip -qry "$NAME" Payload)
rm -rf "$DIST/Payload"

ls -lh "$DIST/$NAME"
echo "IPA: $DIST/$NAME"
