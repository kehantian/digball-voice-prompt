#!/usr/bin/env python3
"""Copy the attachment called NAME out of an `xcresulttool export attachments` folder.

usage: pick_attachment.py EXPORT_DIR NAME OUTPUT

manifest.json maps generated file names (exportedFileName) to names derived from
the XCTAttachment name (suggestedHumanReadableName, e.g. NAME_0_<UUID>.png).
The manifest is walked recursively so a changed layout still works; with test
retries the last match wins.
"""
import json
import os
import shutil
import sys


def entries(node):
    if isinstance(node, dict):
        if isinstance(node.get("exportedFileName"), str):
            yield node
        for value in node.values():
            yield from entries(value)
    elif isinstance(node, list):
        for value in node:
            yield from entries(value)


def matches(entry, name):
    for value in entry.values():
        if isinstance(value, str) and value != entry["exportedFileName"]:
            stem = os.path.splitext(value)[0]
            if stem == name or stem.startswith(name + "_"):
                return True
    return False


def main():
    export_dir, name, output = sys.argv[1:4]
    with open(os.path.join(export_dir, "manifest.json")) as handle:
        manifest = json.load(handle)
    found = [e["exportedFileName"] for e in entries(manifest) if matches(e, name)]
    found = [f for f in found if os.path.isfile(os.path.join(export_dir, f))]
    if not found:
        print(f"no attachment named {name!r} in {export_dir}", file=sys.stderr)
        return 1
    shutil.copyfile(os.path.join(export_dir, found[-1]), output)
    print(f"{name}: {found[-1]} -> {output}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
