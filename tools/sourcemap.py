#!/usr/bin/env python3
"""Build a Rojo-style sourcemap.json for src/ so luau-lsp can resolve requires.

Usage: tools/sourcemap.py [src-dir] > sourcemap.json
"""
import json
import os
import sys

SUFFIXES = [(".server.luau", "Script"), (".client.luau", "LocalScript"), (".luau", "ModuleScript")]
CONTAINER_CLASSES = {"StarterPlayerScripts", "StarterCharacterScripts"}


def split(name):
    for suffix, cls in SUFFIXES:
        if name.endswith(suffix):
            return name[: -len(suffix)], cls
    return None, None


def build(path, rel, name, cls, depth):
    node = {"name": name.split("~")[0], "className": cls, "children": []}
    if os.path.isdir(path):
        entries = sorted(os.listdir(path))
        scripts = {}
        for e in entries:
            base, scls = split(e)
            if base is not None:
                scripts[base] = (e, scls)
        for e in entries:
            full = os.path.join(path, e)
            base, scls = split(e)
            if base is not None:
                child = build(os.path.join(path, base), os.path.join(rel, base), base, scls, depth + 1)
                child["filePaths"] = [os.path.join(rel, e)]
                node["children"].append(child)
            elif os.path.isdir(full) and e not in scripts:
                if depth == 0:
                    ccls = e
                elif e in CONTAINER_CLASSES:
                    ccls = e
                else:
                    ccls = "Folder"
                node["children"].append(build(full, os.path.join(rel, e), e, ccls, depth + 1))
    return node


def main():
    src = sys.argv[1] if len(sys.argv) > 1 else "src"
    root = build(src, src, "Game", "DataModel", 0)
    json.dump(root, sys.stdout, indent=1)


if __name__ == "__main__":
    main()
