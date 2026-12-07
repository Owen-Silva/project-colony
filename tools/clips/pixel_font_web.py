#!/usr/bin/env python3
"""The game's pixel font (ui/theme/pixel_font.gd GLYPHS, drawn from code) as a web font.

usage: python tools/clips/pixel_font_web.py OUT_DIR
Writes OUT_DIR/ProjectColonyPixel.woff2 + .ttf and OUT_DIR/specimen.png (rendered BY the generated font).
Every lit glyph pixel becomes part of one merged square outline (pixel edges traced into contours, no seams).
Metrics match the game: 9 px line (ascent 7, descent 2), advance = glyph width + 1 px.
1 font px = 100 units, unitsPerEm = 900: in CSS use font-size: 9px * k (18px, 27px, 36px...) and
-webkit-font-smoothing: none / font-smooth: never for hard edges.
Needs fonttools + brotli (pip install fonttools brotli) and Pillow for the specimen."""
import os, re, sys
from fontTools.fontBuilder import FontBuilder
from fontTools.pens.ttGlyphPen import TTGlyphPen

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
SRC = os.path.join(ROOT, "ui", "theme", "pixel_font.gd")
U = 100
SIZE, ASCENT, DESCENT = 9, 7, 2


def parse_glyphs():
    text = open(SRC, encoding="utf-8").read()
    body = text[text.index("const GLYPHS := {"):]
    body = body[:body.index("\n}")]
    out = {}
    for m in re.finditer(r'^\t"((?:\\.|[^"\\])+)":\s*"([^"]*)"', body, re.M):
        key = m.group(1).encode().decode("unicode_escape")
        out[key] = m.group(2).split("/")
    return out


def contours(rows):
    """Trace the union of lit pixels into closed clockwise (y-up) loops, collinear points removed."""
    lit = {(x, y) for y, r in enumerate(rows[:SIZE]) for x, c in enumerate(r) if c == "#"}
    edges = {}
    for (x, y) in lit:
        # y-up corners: row y spans (ASCENT - y - 1) .. (ASCENT - y)
        b, t = ASCENT - y - 1, ASCENT - y
        if (x, y - 1) not in lit: edges.setdefault((x, t), []).append((x + 1, t))
        if (x + 1, y) not in lit: edges.setdefault((x + 1, t), []).append((x + 1, b))
        if (x, y + 1) not in lit: edges.setdefault((x + 1, b), []).append((x, b))
        if (x - 1, y) not in lit: edges.setdefault((x, b), []).append((x, t))
    loops = []
    while edges:
        start = next(iter(edges))
        loop = [start]
        p = start
        while True:
            nxt = edges[p].pop()
            if not edges[p]:
                del edges[p]
            if nxt == start:
                break
            loop.append(nxt)
            p = nxt
        simp = []
        n = len(loop)
        for i in range(n):
            a, b, c = loop[i - 1], loop[i], loop[(i + 1) % n]
            if (b[0] - a[0]) * (c[1] - b[1]) - (b[1] - a[1]) * (c[0] - b[0]) != 0:
                simp.append(b)
        loops.append(simp)
    return loops


def build(out_dir):
    glyphs = parse_glyphs()
    order = [".notdef"]
    cmap, glyf, hmtx = {}, {}, {}
    pen = TTGlyphPen(None)
    glyf[".notdef"] = pen.glyph()
    hmtx[".notdef"] = (4 * U, 0)
    for ch, rows in sorted(glyphs.items()):
        name = "uni%04X" % ord(ch)
        order.append(name)
        cmap[ord(ch)] = name
        w = max((len(r) for r in rows), default=0)
        pen = TTGlyphPen(None)
        loops = contours(rows)
        lsb = min((pt[0] for l in loops for pt in l), default=0) * U
        for loop in loops:
            pen.moveTo((loop[0][0] * U, loop[0][1] * U))
            for pt in loop[1:]:
                pen.lineTo((pt[0] * U, pt[1] * U))
            pen.closePath()
        glyf[name] = pen.glyph()
        hmtx[name] = ((w + 1) * U, lsb)
    fb = FontBuilder(SIZE * U, isTTF=True)
    fb.setupGlyphOrder(order)
    fb.setupCharacterMap(cmap)
    fb.setupGlyf(glyf)
    fb.setupHorizontalMetrics(hmtx)
    fb.setupHorizontalHeader(ascent=ASCENT * U, descent=-DESCENT * U)
    fb.setupNameTable({"familyName": "Project Colony Pixel", "styleName": "Regular",
                       "uniqueFontIdentifier": "ProjectColonyPixel-Regular", "fullName": "Project Colony Pixel",
                       "psName": "ProjectColonyPixel-Regular", "version": "Version 1.000"})
    fb.setupOS2(sTypoAscender=ASCENT * U, sTypoDescender=-DESCENT * U, sTypoLineGap=0,
                usWinAscent=ASCENT * U, usWinDescent=DESCENT * U, fsType=0)
    fb.setupPost()
    os.makedirs(out_dir, exist_ok=True)
    ttf = os.path.join(out_dir, "ProjectColonyPixel.ttf")
    fb.save(ttf)
    fb.font.flavor = "woff2"
    fb.save(os.path.join(out_dir, "ProjectColonyPixel.woff2"))
    print(f"FONT {len(cmap)} glyphs -> {out_dir}")
    return ttf, glyphs


def specimen(ttf, glyphs, out_dir, k=4):
    from PIL import Image, ImageDraw, ImageFont
    f = ImageFont.truetype(ttf, SIZE * k)
    lines = ["ABCDEFGHIJKLMNOPQRSTUVWXYZ", "abcdefghijklmnopqrstuvwxyz", "0123456789",
             "".join(c for c in sorted(glyphs) if not c.isalnum() and c != " "),
             "Project Colony - land, build, survive the night."]
    pad, lh = 6 * k, (SIZE + 3) * k
    w = max(int(f.getlength(l)) for l in lines) + 2 * pad
    im = Image.new("RGB", (w, pad * 2 + lh * len(lines)), (34, 30, 46))
    d = ImageDraw.Draw(im)
    d.fontmode = "1"                      # no anti-aliasing: hard pixel edges
    for i, l in enumerate(lines):
        d.text((pad, pad + i * lh), l, font=f, fill=(244, 234, 214))
    p = os.path.join(out_dir, "specimen.png")
    im.save(p)
    print(f"SPECIMEN {p} {im.size}")


if __name__ == "__main__":
    out = sys.argv[1] if len(sys.argv) > 1 else "font_out"
    ttf, g = build(out)
    specimen(ttf, g, out)
