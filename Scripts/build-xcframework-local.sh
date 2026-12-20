#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# Development-only fast build: builds a single-host-architecture macOS slice
# and packages it as an XCFramework under .build/ for local benchmarking.
# Usage: ADBLOCK_RUST_XCFRAMEWORK_PATH=.build/local/CAdblockRust.xcframework swift package benchmark ...
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CRATE_DIR="$ROOT_DIR/Native/adblock-rust-ffi"
INCLUDE_DIR="$ROOT_DIR/include"
OUT_DIR="$ROOT_DIR/.build/local"
XCFRAMEWORK="$OUT_DIR/CAdblockRust.xcframework"

if ! command -v rustup >/dev/null 2>&1; then
  if [[ -f "$HOME/.cargo/env" ]]; then
    source "$HOME/.cargo/env"
  fi
fi

ARCH="$(uname -m)"
case "$ARCH" in
  arm64) TARGET="aarch64-apple-darwin" ;;
  x86_64) TARGET="x86_64-apple-darwin" ;;
  *) echo "Unsupported architecture: $ARCH" >&2; exit 1 ;;
esac

cargo build --manifest-path "$CRATE_DIR/Cargo.toml" --release --target "$TARGET"

LIB="$CRATE_DIR/target/$TARGET/release/libadblock_rust_ffi.a"

rm -rf "$XCFRAMEWORK"
mkdir -p "$OUT_DIR"

xcrun xcodebuild -create-xcframework \
  -library "$LIB" -headers "$INCLUDE_DIR" \
  -output "$XCFRAMEWORK"

echo "Created $XCFRAMEWORK"
