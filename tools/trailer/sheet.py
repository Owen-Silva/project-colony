"""Lane trailer: contact sheet. python tools/trailer/sheet.py out.png cols width img..."""
import sys, os
from PIL import Image, ImageDraw
out, cols, w = sys.argv[1], int(sys.argv[2]), int(sys.argv[3])
ims = sys.argv[4:]
h = w * 9 // 16
rows = (len(ims) + cols - 1) // cols
sheet = Image.new("RGB", (cols * (w + 6), rows * (h + 18)), (12, 12, 14))
d = ImageDraw.Draw(sheet)
for i, p in enumerate(ims):
    x, y = (i % cols) * (w + 6), (i // cols) * (h + 18)
    sheet.paste(Image.open(p).convert("RGB").resize((w, h), Image.LANCZOS), (x, y + 14))
    d.text((x + 3, y + 1), os.path.splitext(os.path.basename(p))[0], fill=(230, 230, 220))
sheet.save(out)
print(out, sheet.size)
