#!/usr/bin/env bash
# Static checks for src/: luau-lsp type analysis (Roblox API types + sourcemap for
# requires) and property-name validation of create("Class", {...}) tables.
#   LUAU_LSP=/path/luau-lsp ROBLOX_DEFS=/path/globalTypes.d.luau API_DUMP=/path/API-Dump.json tools/check.sh [files...]
# globalTypes.d.luau: github.com/JohnnyMorganz/luau-lsp (scripts/)
# API-Dump.json:      github.com/MaximumADHD/Roblox-Client-Tracker (roblox branch)
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
LUAU_LSP="${LUAU_LSP:-luau-lsp}"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
python3 tools/sourcemap.py src > "$TMP/sourcemap.json"
status=0
if [ $# -gt 0 ]; then TARGETS=("$@"); else TARGETS=(src); fi
"$LUAU_LSP" analyze --definitions="$ROBLOX_DEFS" --sourcemap="$TMP/sourcemap.json" "${TARGETS[@]}" 2>&1 \
  | grep -v "^\[INFO\]" | tee "$TMP/analyze.txt"
grep -q "Error" "$TMP/analyze.txt" && status=1
python3 tools/check_props.py "$API_DUMP" src || status=1
exit $status
