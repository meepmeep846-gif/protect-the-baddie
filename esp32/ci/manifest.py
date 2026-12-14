"""Writes the ESP Web Tools manifest for the install page: one full image per chip, at 0x0.

    python3 manifest.py 1.0.0 > manifest.json
"""

import json
import sys

FAMILIES = {"esp32": "ESP32", "esp32s3": "ESP32-S3", "esp32c3": "ESP32-C3"}
print(
    json.dumps(
        {
            "name": "Polyforge ESP32",
            "version": sys.argv[1],
            "new_install_prompt_erase": True,
            "builds": [
                {"chipFamily": family, "parts": [{"path": f"full-{chip}.bin", "offset": 0}]}
                for chip, family in FAMILIES.items()
            ],
        },
        indent=2,
    )
)
