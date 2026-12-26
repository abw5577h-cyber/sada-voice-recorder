#!/usr/bin/env bash
set -euo pipefail

# Clones whisper.cpp into android/app/src/main/cpp/whisper.cpp for real offline ARM64 NEON STT.
CPP_DIR="$(cd "$(dirname "$0")/.." && pwd)/android/app/src/main/cpp"
WHISPER_DIR="$CPP_DIR/whisper.cpp"

if [ ! -d "$WHISPER_DIR" ]; then
  echo "Cloning whisper.cpp..."
  git clone --depth 1 https://github.com/ggml-org/whisper.cpp.git "$WHISPER_DIR"
else
  echo "whisper.cpp already exists at $WHISPER_DIR"
fi

echo "Done! Next, download a free quantized Arabic-capable model (once) to import into the app:"
echo "  Fastest (32 MB):  https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-tiny-q5_1.bin"
echo "  Balanced (60 MB): https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-base-q5_1.bin"
echo "  Accurate (185MB): https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-small-q5_1.bin"
echo ""
echo "Then build the APK:"
echo "  flutter build apk --release"
