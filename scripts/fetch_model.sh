#!/usr/bin/env bash
# 下载内置模型到 Resources/Models，构建时会被拷进 .app
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
MODEL_NAME="${MODEL_NAME:-qwen2.5-0.5b-instruct-q4_k_m.gguf}"
MODEL_URL="${MODEL_URL:-https://huggingface.co/Qwen/Qwen2.5-0.5B-Instruct-GGUF/resolve/main/qwen2.5-0.5b-instruct-q4_k_m.gguf}"
DEST="$ROOT/Resources/Models/$MODEL_NAME"

mkdir -p "$ROOT/Resources/Models"

if [ -f "$DEST" ]; then
  echo "==> 已有模型：$MODEL_NAME ($(du -h "$DEST" | cut -f1))"
  exit 0
fi

echo "==> 下载 $MODEL_URL"
curl -fL --retry 3 --retry-delay 5 --connect-timeout 30 -o "$DEST.part" "$MODEL_URL"

magic="$(head -c 4 "$DEST.part" || true)"
if [ "$magic" != "GGUF" ]; then
  echo "下载内容不是 GGUF，前 4 字节：$magic"
  rm -f "$DEST.part"
  exit 1
fi

mv "$DEST.part" "$DEST"
ls -lh "$DEST"
echo "==> 模型就绪"
