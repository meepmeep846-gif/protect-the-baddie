"""tools/lint.py: flag unknown globals in every script (typos, locals used before they are
declared...). Needs luau-analyze (https://github.com/luau-lang/luau/releases) on PATH or in
$LUAU_ANALYZE. Roblox's own globals are allowed."""
import glob
import os
import re
import subprocess
import sys

ROBLOX = set(
    """game workspace Workspace script plugin shared settings Enum Instance Vector3 Vector2 CFrame
    Color3 BrickColor UDim UDim2 Rect Ray Region3 Region3int16 Vector3int16 Vector2int16
    NumberRange NumberSequence NumberSequenceKeypoint ColorSequence ColorSequenceKeypoint
    TweenInfo RaycastParams OverlapParams Random Font PhysicalProperties DateTime Axes Faces
    Content SharedTable PathWaypoint Path2DControlPoint CatalogSearchParams
    DockWidgetPluginGuiInfo task warn tick time wait delay spawn typeof elapsedTime ElapsedTime
    gcinfo version stats UserSettings""".split()
)

exe = os.environ.get("LUAU_ANALYZE", "luau-analyze")
files = sorted(glob.glob("src/**/*.luau", recursive=True))
out = subprocess.run([exe, "--formatter=plain", *files], capture_output=True, text=True).stdout
bad = []
for line in out.splitlines():
    m = re.search(r"Unknown global '([^']+)'", line)
    if m and m.group(1) not in ROBLOX:
        bad.append(line)
print("\n".join(bad) if bad else f"lint: no unknown globals in {len(files)} scripts")
sys.exit(1 if bad else 0)
