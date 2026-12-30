#!/bin/bash
# Builds Telegram TinyASR (Apache-2.0), the on-device speech recognition runtime:
# pinned commit of dkaraush/tinyasr as a static library (Vendor/tinyasr/lib/libtinyasr.a)
# with headers in Vendor/tinyasr/include (all out of git).
# Only builds on macOS (Darwin). Does nothing when that build stamp is already present.
set -euo pipefail
cd "$(dirname "$0")/.."

OS=$(uname -s)
if [[ $OS != Darwin ]]; then
  exit 0
fi

COMMIT=c2e03f26442ab2e4b9e14c3919a85eede2f86d84
SOURCE="${TINYASR_SOURCE:-Vendor/tinyasr-src}"
OUT=Vendor/tinyasr
STAMP="$COMMIT macos-$(uname -m)"

if [[ -f "$OUT/lib/libtinyasr.a" && -f "$OUT/include/tinyasr.h" && -f "$OUT/include/tinylid.h" \
      && "$(cat "$OUT/BUILD" 2>/dev/null)" == "$STAMP" ]]; then
  exit 0
fi

if ! command -v cargo > /dev/null; then
  echo "cargo is required to build tinyasr" >&2
  exit 1
fi

if [[ ! -d "$SOURCE/.git" ]]; then
  mkdir -p "$(dirname "$SOURCE")"
  git -c advice.detachedHead=false clone --quiet --depth 1 https://github.com/dkaraush/tinyasr "$SOURCE"
fi

if [[ "$(git -C "$SOURCE" rev-parse HEAD 2>/dev/null || true)" != "$COMMIT" ]]; then
  git -C "$SOURCE" fetch --quiet --depth 1 origin "$COMMIT"
  git -C "$SOURCE" checkout --quiet --force "$COMMIT"
fi

if [[ "$(git -C "$SOURCE" rev-parse HEAD)" != "$COMMIT" ]]; then
  echo "tinyasr isn't commit $COMMIT here: not building it" >&2
  exit 1
fi

echo "==> Building tinyasr ($COMMIT) static C library"
MACOSX_DEPLOYMENT_TARGET=14.0 cargo build --release --features c-api --manifest-path "$SOURCE/Cargo.toml"

LIB="$SOURCE/target/release/libtinyasr.a"
if [[ ! -f "$LIB" ]]; then
  echo "Missing built static library: $LIB" >&2
  exit 1
fi

mkdir -p "$OUT/lib" "$OUT/include"
cp "$LIB" "$OUT/lib/libtinyasr.a"
cp "$SOURCE/include/tinyasr.h" "$SOURCE/include/tinylid.h" "$OUT/include/"
echo "$STAMP" > "$OUT/BUILD"
echo "Built tinyasr ($COMMIT) into $OUT"
