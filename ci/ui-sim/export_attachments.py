"""Give attachments exported by `xcresulttool export attachments` readable names.

Usage: python3 -I export_attachments.py <export-dir>
Reads <export-dir>/manifest.json (written by xcresulttool) and copies each
exported file to <export-dir>/named/<suggestedHumanReadableName>, then lists them.
"""

import json
import os
import re
import shutil
import sys


def main():
    root = sys.argv[1]
    manifest_path = os.path.join(root, "manifest.json")
    if not os.path.exists(manifest_path):
        print("no manifest.json; leaving the exported files as they are")
        return
    with open(manifest_path, encoding="utf-8") as f:
        manifest = json.load(f)
    named = os.path.join(root, "named")
    os.makedirs(named, exist_ok=True)
    count = 0
    for test in manifest:
        for item in test.get("attachments", []):
            source = os.path.join(root, item.get("exportedFileName", ""))
            if not os.path.isfile(source):
                continue
            name = item.get("suggestedHumanReadableName") or os.path.basename(source)
            name = re.sub(r"[^A-Za-z0-9._-]+", "_", name)
            target = os.path.join(named, name)
            stem, ext = os.path.splitext(target)
            n = 2
            while os.path.exists(target):
                target = f"{stem}-{n}{ext}"
                n += 1
            shutil.copyfile(source, target)
            count += 1
            print(f"  {os.path.basename(target)}")
    print(f"{count} attachment(s) in {named}")


if __name__ == "__main__":
    main()
