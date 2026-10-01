#!/usr/bin/env bash
# tools/check.sh: sync src/ into the place, re-bake the arenas, run the Lune tests, dump every
# arena and run the gameplay validator. Usage: tools/check.sh [--render]
set -euo pipefail
cd "$(dirname "$0")/.."
if command -v "${LUAU_ANALYZE:-luau-analyze}" >/dev/null 2>&1; then
	python3 tools/lint.py
fi
lune run tools/build sync
lune run tools/test
mkdir -p tools/out
for i in 1 2 3 4 5; do
	lune run tools/dump badie.rblx.rbxl "Workspace.World.Arenas.Arena$i" "tools/out/Arena$i.json" >/dev/null
done
python3 tools/validate.py tools/out
lune run tools/simnav
lune run tools/simai 150
if [[ "${1:-}" == "--render" ]]; then
	for i in 1 2 3 4 5; do
		python3 tools/render.py "tools/out/Arena$i.json" "tools/out/Arena$i.png" --width 960 --height 600 &
		python3 tools/render.py "tools/out/Arena$i.json" "tools/out/Arena${i}_top.png" --view top --width 700 --height 700 --span 125 --shadows 0 &
	done
	wait
fi
