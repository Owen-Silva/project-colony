#!/usr/bin/env python3
"""Compare the icon group pulled out of the exported exe (wrestool -x -t 14 -> <dir>/*.ico) with icon/icon.ico,
size by size, pixel for pixel (RGBA). Saves the exe's 256 and 32 as PNGs.
  python3 tools/app_icon/compare_ico.py icon/icon.ico <dir with extracted .ico> <out dir>
Prints "ICON exe <size>: ..." lines and "ICON exe icon MATCH" or "ICON FAIL ..."; exit 1 on a mismatch."""
import glob
import os
import sys
from PIL.IcoImagePlugin import IcoFile


def load(path):
    with open(path, "rb") as f:
        ico = IcoFile(f)
        return {s: ico.getimage(s).convert("RGBA") for s in sorted(ico.sizes())}


ref = load(sys.argv[1])
found = sorted(glob.glob(os.path.join(sys.argv[2], "*.ico")))
if not found:
    print("ICON FAIL no icon group in the exe")
    sys.exit(1)
print("ICON exe icon groups: %s" % ", ".join(os.path.basename(p) for p in found))
got = load(found[0])
bad = 0
for s, im in ref.items():
    if s not in got:
        print("ICON exe %dx%d: MISSING" % s)
        bad += 1
        continue
    a = list(im.getdata())
    b = list(got[s].getdata())
    n = sum(1 for x, y in zip(a, b) if x != y and not (x[3] == 0 and y[3] == 0))
    print("ICON exe %dx%d: %s" % (s[0], s[1], "pixel-identical" if n == 0 else "%d pixels differ" % n))
    bad += n > 0
extra = [s for s in got if s not in ref]
if extra:
    print("ICON exe has extra sizes: %s" % extra)
for s in ((256, 256), (32, 32)):
    if s in got:
        got[s].save(os.path.join(sys.argv[3], "exe_icon_%d.png" % s[0]))
print("ICON exe icon MATCH" if bad == 0 else "ICON FAIL exe icon differs")
sys.exit(1 if bad else 0)
