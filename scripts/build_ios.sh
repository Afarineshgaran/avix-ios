#!/usr/bin/env bash
set -euo pipefail

# Builds dkaraush/tinyasr into Frameworks/TinyASR.xcframework for Avix (iOS).
# Usage:
#   ./scripts/build_ios.sh [path-to-tinyasr-repo]

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
TINYASR_DIR="${1:-$ROOT_DIR/../tinyasr}"
OUT_DIR="$ROOT_DIR/Frameworks"

if [[ ! -d "$TINYASR_DIR" ]]; then
  echo "tinyasr repo not found at $TINYASR_DIR"
  echo "Clone it first: git clone https://github.com/dkaraush/tinyasr.git "$TINYASR_DIR""
  exit 1
fi

rustup target add aarch64-apple-ios aarch64-apple-ios-sim

pushd "$TINYASR_DIR" >/dev/null
echo "==> Building for iOS device (aarch64-apple-ios)..."
cargo build --release --features c-api --target aarch64-apple-ios

echo "==> Building for iOS Simulator (aarch64-apple-ios-sim)..."
cargo build --release --features c-api --target aarch64-apple-ios-sim
popd >/dev/null

mkdir -p "$OUT_DIR"
rm -rf "$OUT_DIR/TinyASR.xcframework" "$OUT_DIR/headers"
mkdir -p "$OUT_DIR/headers"
cp "$TINYASR_DIR/include/tinyasr.h" "$OUT_DIR/headers/"
cp "$TINYASR_DIR/include/tinylid.h" "$OUT_DIR/headers/"

echo "==> Creating TinyASR.xcframework..."
xcodebuild -create-xcframework \
  -library "$TINYASR_DIR/target/aarch64-apple-ios/release/libtinyasr.a" -headers "$OUT_DIR/headers" \
  -library "$TINYASR_DIR/target/aarch64-apple-ios-sim/release/libtinyasr.a" -headers "$OUT_DIR/headers" \
  -output "$OUT_DIR/TinyASR.xcframework"

echo "Done! Output: $OUT_DIR/TinyASR.xcframework"
echo "Add TinyASR.xcframework ONLY to AvixApp target in Xcode (NOT AvixKeyboard)."
