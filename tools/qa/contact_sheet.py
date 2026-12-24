#!/usr/bin/env python3
"""Many screenshots on one small sheet, each with its file name: contact_sheet.py out.jpg [--cols=4] [--w=480] a.png b.png ..."""
import os
import sys

from PIL import Image, ImageDraw

opt = {a[2:].split("=")[0]: int(a.split("=")[1]) for a in sys.argv[2:] if a.startswith("--")}
files = [a for a in sys.argv[2:] if not a.startswith("--")]
cols, w = opt.get("cols", 4), opt.get("w", 480)
h = w * 9 // 16
sheet = Image.new("RGB", (cols * w, -(-len(files) // cols) * (h + 14)))
draw = ImageDraw.Draw(sheet)
for i, f in enumerate(files):
    x, y = i % cols * w, i // cols * (h + 14)
    sheet.paste(Image.open(f).convert("RGB").resize((w, h)), (x, y + 14))
    draw.text((x + 2, y + 1), os.path.basename(f), fill=(255, 255, 255))
sheet.save(sys.argv[1], quality=85)
print("SHEET %s, %d pictures" % (sys.argv[1], len(files)))
