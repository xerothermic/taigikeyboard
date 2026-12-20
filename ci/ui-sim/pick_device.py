"""Pick a simulator device type and the newest iOS runtime that supports it.

Usage: python3 -I pick_device.py <small|large|ipad|ipad11> <simctl-list.json>
Prints one tab-separated line: <devicetype-id> <runtime-id> <devicetype-name>.
<simctl-list.json> is the output of `xcrun simctl list -j`.
"""

import json
import re
import sys


def version_key(text):
    return [int(n) for n in re.findall(r"\d+", text or "")]


def candidates(kind, names):
    if kind == "small":
        # 375-pt-wide phones, stand-ins for an iPhone 12 mini.
        wanted = ["iPhone SE (3rd generation)", "iPhone 13 mini", "iPhone 12 mini", "iPhone SE (2nd generation)"]
        return [n for n in wanted if n in names]
    if kind == "large":
        pro_max = sorted((n for n in names if re.fullmatch(r"iPhone \d+ Pro Max", n)), key=version_key, reverse=True)
        plus = sorted((n for n in names if re.fullmatch(r"iPhone \d+ Plus", n)), key=version_key, reverse=True)
        return pro_max + plus
    if kind == "ipad11":
        # 1180 x 820 pt like the iPad Air 4th gen (iPad13,1) of the iPad-landscape split report.
        air11 = sorted((n for n in names if n.startswith("iPad Air 11-inch")), key=version_key, reverse=True)
        air = sorted((n for n in names if re.fullmatch(r"iPad Air \((4th|5th) generation\)", n)), key=version_key, reverse=True)
        pro11 = sorted((n for n in names if n.startswith("iPad Pro 11-inch")), key=version_key, reverse=True)
        return air11 + air + pro11
    if kind == "ipad":
        # Wide inner screen of a foldable, roughly.
        pro13 = sorted((n for n in names if n.startswith("iPad Pro 13-inch")), key=version_key, reverse=True)
        air13 = sorted((n for n in names if n.startswith("iPad Air 13-inch")), key=version_key, reverse=True)
        pro129 = sorted((n for n in names if n.startswith("iPad Pro (12.9-inch)")), key=version_key, reverse=True)
        others = sorted((n for n in names if n.startswith("iPad")), key=version_key, reverse=True)
        return pro13 + air13 + pro129 + others
    raise SystemExit(f"unknown kind {kind!r}")


def main():
    kind, path = sys.argv[1], sys.argv[2]
    with open(path, encoding="utf-8") as f:
        data = json.load(f)
    types = {t["name"]: t["identifier"] for t in data.get("devicetypes", [])}
    runtimes = [
        r for r in data.get("runtimes", [])
        if r.get("isAvailable", True) and (r.get("platform") == "iOS" or r.get("name", "").startswith("iOS"))
    ]
    runtimes.sort(key=lambda r: version_key(r.get("version")), reverse=True)
    if not runtimes:
        raise SystemExit("no available iOS simulator runtime")
    for name in candidates(kind, types):
        type_id = types[name]
        for runtime in runtimes:
            supported = runtime.get("supportedDeviceTypes")
            if supported is None or any(s.get("identifier") == type_id for s in supported):
                print(f"{type_id}\t{runtime['identifier']}\t{name}")
                return
    raise SystemExit(f"no device type for {kind!r}; device types: {sorted(types)}")


if __name__ == "__main__":
    main()
