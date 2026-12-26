"""What the update left of build 41's settings and data.   compare41.py <before> <after>"""
import json
import plistlib
import sys
from pathlib import Path

before, after = Path(sys.argv[1]), Path(sys.argv[2])


def shown(value):
    if isinstance(value, bytes):
        try:
            return json.dumps(json.loads(value), sort_keys=True)[:200]
        except ValueError:
            return "%d bytes" % len(value)
    return str(value)[:200]


old = plistlib.loads((before / "settings.plist").read_bytes())
new = plistlib.loads((after / "settings.plist").read_bytes())
for key in sorted(old):
    if key not in new:
        print("setting gone:   ", key, "=", shown(old[key]))
    elif shown(old[key]) != shown(new[key]):
        print("setting changed:", key, "=", shown(old[key]), "->", shown(new[key]))
for key in sorted(set(new) - set(old)):
    print("setting new:    ", key, "=", shown(new[key]))

a = json.loads((before / "files/health.json").read_text())
b = json.loads((after / "files/health.json").read_text())
for key in sorted(set(a) | set(b)):
    x, y = a.get(key), b.get(key)
    size = lambda v: len(v) if isinstance(v, (dict, list)) else v
    print("health %-14s %s -> %s%s" % (key, size(x), size(y), "" if x == y else "   (not the same)"))
print("files:", sorted(p.name for p in (after / "files").iterdir()))
