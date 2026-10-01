#!/usr/bin/env python3
"""Validate property names in `create("Class", { Prop = ... })` / `Instance.new` tables.

The codebase builds UI from property tables, which no type checker sees through.
This walks every .luau file, finds create("ClassName", { ... }) calls and checks
each top-level key against the Roblox API dump (inherited members included).

Usage: tools/check_props.py <API-Dump.json> <src-dir>
"""
import json
import os
import re
import sys

CALL = re.compile(r'\b(?:create|UIKit\.create|new)\(\s*"([A-Za-z0-9]+)"\s*,\s*\{')
KEY = re.compile(r"^\s*([A-Za-z_][A-Za-z0-9_]*)\s*=(?!=)")
EXTRA_OK = {"Parent"}


def load_api(path):
    dump = json.load(open(path))
    classes = {c["Name"]: c for c in dump["Classes"]}
    cache = {}

    def members(name):
        if name in cache:
            return cache[name]
        out = {}
        n = name
        while n and n in classes:
            for m in classes[n]["Members"]:
                if m["MemberType"] == "Property":
                    out[m["Name"]] = m
            n = classes[n].get("Superclass")
        cache[name] = out
        return out

    return classes, members


def table_body(text, start):
    """Return the text between the `{` at start-1 and its matching `}`."""
    depth = 1
    i = start
    in_str = None
    while i < len(text) and depth:
        ch = text[i]
        if in_str:
            if ch == "\\":
                i += 2
                continue
            if ch == in_str:
                in_str = None
        elif ch in "\"'`":
            in_str = ch
        elif ch == "-" and text.startswith("--", i):
            nl = text.find("\n", i)
            i = len(text) if nl < 0 else nl
            continue
        elif ch in "{([":
            depth += 1
        elif ch in "})]":
            depth -= 1
        i += 1
    return text[start : i - 1]


def top_level_keys(body):
    keys = []
    depth = 0
    line = ""
    in_str = None
    for ch in body:
        if in_str:
            if ch == in_str:
                in_str = None
            if depth == 0:
                line += ch
            continue
        if ch in "\"'`":
            in_str = ch
        if ch in "{([":
            depth += 1
        elif ch in "})]":
            depth -= 1
        if depth == 0:
            if ch in ",\n":
                m = KEY.match(line)
                if m:
                    keys.append(m.group(1))
                line = ""
            else:
                line += ch
    m = KEY.match(line)
    if m:
        keys.append(m.group(1))
    return keys


def main():
    classes, members = load_api(sys.argv[1])
    problems = 0
    for root, _, files in os.walk(sys.argv[2]):
        for f in sorted(files):
            if not f.endswith(".luau"):
                continue
            path = os.path.join(root, f)
            text = open(path).read()
            for m in CALL.finditer(text):
                cls = m.group(1)
                if cls not in classes:
                    line = text.count("\n", 0, m.start()) + 1
                    print(f"{path}:{line}: unknown class {cls}")
                    problems += 1
                    continue
                props = members(cls)
                for key in top_level_keys(table_body(text, m.end())):
                    if key in EXTRA_OK:
                        continue
                    info = props.get(key)
                    line = text.count("\n", 0, m.start()) + 1
                    if info is None:
                        print(f"{path}:{line}: {cls} has no property {key}")
                        problems += 1
                    elif "ReadOnly" in (info.get("Tags") or []) or info.get("Security", {}).get("Write") not in (None, "None"):
                        print(f"{path}:{line}: {cls}.{key} is not writable")
                        problems += 1
                    elif "Deprecated" in (info.get("Tags") or []):
                        print(f"{path}:{line}: {cls}.{key} is deprecated")
    print(f"{problems} problem(s)")
    sys.exit(1 if problems else 0)


if __name__ == "__main__":
    main()
