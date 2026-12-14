"""Keeps only what building the Polyforge firmware needs from Espressif's Arduino index.

The full ESP32 core downloads every chip's libraries, debuggers and flash tools (over 2 GB);
compiling for a few chips needs a small part of that.

    python3 trim_index.py full_index.json package_polyforge_index.json 4.0.0 esp32,esp32s3,esp32c3
"""

import json
import sys

src, dst, version, chips = sys.argv[1:5]
keep = {"esp-x32", "esp-rv32", "esptool_py"} | {f"{c}-libs" for c in chips.split(",")}
with open(src) as f:
    index = json.load(f)
for package in index["packages"]:
    package["platforms"] = [p for p in package["platforms"] if p["version"] == version]
    if not package["platforms"]:
        sys.exit(f"version {version} is not in the index")
    for platform in package["platforms"]:
        platform["toolsDependencies"] = [
            t for t in platform["toolsDependencies"] if t["name"] in keep
        ]
    needed = {
        (t["name"], t["version"])
        for p in package["platforms"]
        for t in p["toolsDependencies"]
    }
    package["tools"] = [t for t in package["tools"] if (t["name"], t["version"]) in needed]
with open(dst, "w") as f:
    json.dump(index, f)
