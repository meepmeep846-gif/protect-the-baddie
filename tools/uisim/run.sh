#!/usr/bin/env bash
# Run a uisim scenario: tools/uisim/run.sh [boot|tour|...]
# Needs: LUNE (lune >= 0.10), API_DUMP (Roblox API-Dump.json)
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
LUNE="${LUNE:-lune}"
API_LUAU="${API_LUAU:-$ROOT/tools/uisim/.api.luau}"
if [ ! -f "$API_LUAU" ] || [ "$API_DUMP" -nt "$API_LUAU" ]; then
  python3 "$ROOT/tools/uisim/gen_api.py" "$API_DUMP" "$API_LUAU" >/dev/null
fi
cd "$ROOT"
exec "$LUNE" run tools/uisim/run.luau "$API_LUAU" src "${1:-tour}"
