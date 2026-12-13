#!/usr/bin/env bash
# Builds Theaver's unified on-device speech recognition library (`tinyasr` + `tinylid`,
# GPL-3.0-or-later) for Android, Linux, macOS, iOS, or WebAssembly.
#
# Usage:
#   bash scripts/build_theaver_asr.sh <android|linux|macos|ios|web>
set -euo pipefail

TARGET="${1:-}"
if [ -z "$TARGET" ]; then
  echo "Usage: $0 <android|linux|macos|ios|web>" >&2
  exit 2
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FRONTEND_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
CRATE_DIR="$FRONTEND_DIR/native/theaver_asr"

echo "[theaver_asr] Building target=$TARGET from $CRATE_DIR ($(rustc --version))"

case "$TARGET" in
  android)
    rustup target add aarch64-linux-android armv7-linux-androideabi x86_64-linux-android
    if ! command -v cargo-ndk >/dev/null 2>&1; then
      echo "[theaver_asr] Installing cargo-ndk..."
      cargo install cargo-ndk --locked
    fi
    if [ -z "${ANDROID_NDK_HOME:-}" ]; then
      SDK_DIR="${ANDROID_SDK_ROOT:-${ANDROID_HOME:-}}"
      if [ -n "$SDK_DIR" ] && [ -d "$SDK_DIR/ndk" ]; then
        NDK_VER="$(ls -1 "$SDK_DIR/ndk" | sort -V | tail -n 1)"
        export ANDROID_NDK_HOME="$SDK_DIR/ndk/$NDK_VER"
      fi
    fi
    echo "[theaver_asr] Using ANDROID_NDK_HOME=${ANDROID_NDK_HOME:-<auto>}"
    OUT_DIR="$FRONTEND_DIR/android/app/src/main/jniLibs"
    mkdir -p "$OUT_DIR"
    (
      cd "$CRATE_DIR"
      # tinyasr/tinylid ARMv7 SIMD kernels use NEON (required on Android API >= 24).
      export CARGO_TARGET_ARMV7_LINUX_ANDROIDEABI_RUSTFLAGS="${CARGO_TARGET_ARMV7_LINUX_ANDROIDEABI_RUSTFLAGS:-} -C target-feature=+neon"
      cargo ndk \
        -t arm64-v8a \
        -t armeabi-v7a \
        -t x86_64 \
        -o "$OUT_DIR" \
        build --release
    )
    for abi in arm64-v8a armeabi-v7a x86_64; do
      ls -lh "$OUT_DIR/$abi/libtheaver_asr.so"
    done
    ;;

  linux)
    (
      cd "$CRATE_DIR"
      cargo build --release
    )
    OUT_DIR="$FRONTEND_DIR/linux/theaver_asr"
    mkdir -p "$OUT_DIR"
    cp "$CRATE_DIR/target/release/libtheaver_asr.so" "$OUT_DIR/libtheaver_asr.so"
    if command -v strip >/dev/null 2>&1; then
      strip --strip-unneeded "$OUT_DIR/libtheaver_asr.so" || true
    fi
    ls -lh "$OUT_DIR/libtheaver_asr.so"
    ;;

  macos)
    rustup target add aarch64-apple-darwin x86_64-apple-darwin
    (
      cd "$CRATE_DIR"
      MACOSX_DEPLOYMENT_TARGET=11.0 cargo build --release --target aarch64-apple-darwin
      MACOSX_DEPLOYMENT_TARGET=11.0 cargo build --release --target x86_64-apple-darwin
    )
    OUT_DIR="$FRONTEND_DIR/macos/theaver_asr"
    mkdir -p "$OUT_DIR"
    lipo -create \
      "$CRATE_DIR/target/aarch64-apple-darwin/release/libtheaver_asr.dylib" \
      "$CRATE_DIR/target/x86_64-apple-darwin/release/libtheaver_asr.dylib" \
      -output "$OUT_DIR/libtheaver_asr.dylib"
    install_name_tool -id "@rpath/libtheaver_asr.dylib" "$OUT_DIR/libtheaver_asr.dylib"
    codesign --force --sign - "$OUT_DIR/libtheaver_asr.dylib" || true
    ls -lh "$OUT_DIR/libtheaver_asr.dylib"
    lipo -info "$OUT_DIR/libtheaver_asr.dylib"
    ;;

  ios)
    rustup target add aarch64-apple-ios
    (
      cd "$CRATE_DIR"
      IPHONEOS_DEPLOYMENT_TARGET=14.0 cargo build --release --target aarch64-apple-ios
    )
    OUT_DIR="$FRONTEND_DIR/ios/theaver_asr_native"
    mkdir -p "$OUT_DIR"
    cp "$CRATE_DIR/target/aarch64-apple-ios/release/libtheaver_asr.a" "$OUT_DIR/libtheaver_asr.a"
    ls -lh "$OUT_DIR/libtheaver_asr.a"
    ;;

  web)
    rustup target add wasm32-unknown-unknown
    OUT_DIR="$FRONTEND_DIR/web/wasm"
    mkdir -p "$OUT_DIR"
    (
      cd "$CRATE_DIR/wasm_asr"
      RUSTFLAGS="-C target-feature=+simd128" \
        cargo build --release --target wasm32-unknown-unknown
      cp target/wasm32-unknown-unknown/release/theaver_tinyasr_wasm.wasm "$OUT_DIR/tinyasr.wasm"

      RUSTFLAGS="-C target-feature=+simd128,+relaxed-simd" \
        cargo build --release --target wasm32-unknown-unknown
      cp target/wasm32-unknown-unknown/release/theaver_tinyasr_wasm.wasm "$OUT_DIR/tinyasr-relaxed.wasm"
    )
    (
      cd "$CRATE_DIR/vendor/tinylid"
      RUSTFLAGS="-C target-feature=+simd128" \
        cargo rustc --release --features std,wasm --target wasm32-unknown-unknown --lib --crate-type cdylib
      cp target/wasm32-unknown-unknown/release/tinylid.wasm "$OUT_DIR/tinylid.wasm"
    )
    ls -lh "$OUT_DIR/tinyasr.wasm" "$OUT_DIR/tinyasr-relaxed.wasm" "$OUT_DIR/tinylid.wasm"
    ;;

  *)
    echo "Unknown target: $TARGET (expected: android|linux|macos|ios|web)" >&2
    exit 2
    ;;
esac
