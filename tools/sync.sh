#!/usr/bin/env bash
# Round-trip Luau sources between badie.rblx.rbxl and src/.
#   tools/sync.sh extract   # place -> src/ (overwrites src/)
#   tools/sync.sh build     # src/ -> place (scripts in src/ are authoritative)
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PLACE="$ROOT/badie.rblx.rbxl"
BIN="$ROOT/tools/rbxl-sync/target/release/rbxl-sync"
[ -x "$BIN" ] || cargo build --release --manifest-path "$ROOT/tools/rbxl-sync/Cargo.toml"
case "${1:-}" in
  extract)
    rm -rf "$ROOT/src"
    "$BIN" extract "$PLACE" "$ROOT/src"
    ;;
  build)
    OPS="$ROOT/tools/place-ops.txt"
    TMP="$(mktemp --suffix=.rbxl)"
    "$BIN" apply "$PLACE" "$ROOT/src" "$TMP" ${OPS:+"$OPS"}
    mv "$TMP" "$PLACE"
    chmod 644 "$PLACE"
    ;;
  *)
    echo "usage: tools/sync.sh extract|build" >&2
    exit 2
    ;;
esac
