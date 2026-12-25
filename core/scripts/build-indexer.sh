#!/bin/bash
# Build the macOS file-search helper. stdout is its absolute path; build logs go to stderr.
# FINDEX_INDEX_SOURCE_DIR can point to another checkout; the default is this workspace's sibling indexer/.
# FINDEX_CARGO_MIRROR=rsproxy selects the sparse mirror for this build only.
# CARGO_NET_OFFLINE=true reuses dependencies already cached for the selected registry.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SOURCE="${FINDEX_INDEX_SOURCE_DIR:-$ROOT/../indexer}"

if [[ "$(uname -s)" != Darwin ]]; then
  echo "DiskIndex requires macOS (FSEvents and getattrlistbulk)." >&2
  exit 1
fi
if [[ ! -f "$SOURCE/Cargo.toml" || ! -f "$SOURCE/Cargo.lock" ]]; then
  echo "DiskIndex source is missing at $SOURCE. Keep indexer/ beside core/, or set FINDEX_INDEX_SOURCE_DIR to its checkout." >&2
  exit 1
fi
if ! command -v cargo >/dev/null 2>&1; then
  echo "Building DiskIndex requires Rust and Cargo. Install the Rust toolchain, then run this script again." >&2
  exit 1
fi

SOURCE="$(cd "$SOURCE" && pwd)"
CARGO=(cargo)
case "${FINDEX_CARGO_MIRROR:-crates-io}" in
  crates-io) ;;
  rsproxy)
    CARGO+=(--config 'source.crates-io.replace-with="findex-rsproxy"'
            --config 'source.findex-rsproxy.registry="sparse+https://rsproxy.cn/index/"')
    ;;
  *)
    echo "Unknown FINDEX_CARGO_MIRROR. Use crates-io (default) or rsproxy." >&2
    exit 1
    ;;
esac
# Resolve Cargo configuration from Findex, not DiskIndex's benchmark-only target-cpu=native setting.
cd "$ROOT"
# Match Findex's deployment target, including when the build machine runs a newer macOS.
MACOSX_DEPLOYMENT_TARGET="${MACOSX_DEPLOYMENT_TARGET:-14.0}" \
  "${CARGO[@]}" build --manifest-path "$SOURCE/Cargo.toml" --release --locked --bin findex-index \
    --target-dir "$SOURCE/target" >&2
BIN="$SOURCE/target/release/findex-index"
if [[ ! -x "$BIN" ]]; then
  echo "DiskIndex build did not produce $BIN." >&2
  exit 1
fi
printf '%s\n' "$BIN"
