#!/usr/bin/env python3
"""Pick the seamless loop window of a non-periodic gameplay take, and the shortest cross-fade that hides its seam.

usage: loopfind.py SRC_DIR --len=MIN:MAX [--end=A:B] [--fmax=45]
  SRC_DIR holds f00000.png.. (30 fps). Lengths and frame numbers are in frames.
  A window is (s, L): the clip shows frames s .. s+L-1, and after its last frame it plays frame s again, so the
  seam is good when frame e = s+L (what the game would have shown next) looks like frame s.
  --len=MIN:MAX  window lengths tried (MIN = MAX for a fixed length, e.g. the map pan's period)
  --end=A:B      only windows whose e = s+L lies in A..B (build: the house finishes just before the clip ends)
  --fmax=F       frames kept free before s for a cross-fade (s >= F) and the longest fade allowed
Difference = mean absolute RGB difference (0..255) at 640x360 (area-averaged; gameplay is 2 screen px per art px).
Search: every (s, e) pair at 160x90, the best 60 re-measured at 640x360.
Fade: typical motion T = median neighbour difference over the take. No fade if the seam difference D <= 1.5 T
(the jump is no bigger than normal motion); else the shortest F of 6, 10, 15, 23, 30, 45 frames with D / F <= 0.5 T
(the fade adds at most half the normal frame-to-frame change); else fmax.
Prints: LOOPFIND ... lines and a last line 'WINDOW s L F D T' that cloud_clips.sh reads."""
import glob, os, subprocess, sys
import numpy as np

src = sys.argv[1]
opt = dict(a.lstrip("-").split("=", 1) for a in sys.argv[2:])
lmin, lmax = (int(x) for x in opt["len"].split(":"))
fmax = int(opt.get("fmax", 45))
n = len(glob.glob(os.path.join(src, "f*.png")))


def load(w, h):
    r = subprocess.run(["ffmpeg", "-hide_banner", "-loglevel", "error", "-framerate", "30", "-i", os.path.join(src, "f%05d.png"),
                        "-vf", f"scale={w}:{h}:flags=area", "-f", "rawvideo", "-pix_fmt", "rgb24", "-"], capture_output=True)
    a = np.frombuffer(r.stdout, np.uint8)
    return a.reshape(-1, h * w * 3)[:n]


def diff(a, i, j):
    return float(np.abs(a[i].astype(np.int16) - a[j].astype(np.int16)).mean())


small = load(160, 90).astype(np.int16)
ea, eb = (int(x) for x in opt["end"].split(":")) if "end" in opt else (0, n - 1)
cands = []
for L in range(lmin, lmax + 1):
    s = np.arange(fmax, n - L)
    s = s[(s + L >= ea) & (s + L <= eb)]
    if s.size == 0:
        continue
    d = np.abs(small[s] - small[s + L]).mean(axis=1)
    for k in np.argsort(d)[:8]:
        cands.append((float(d[k]), int(s[k]), L))
if not cands:
    sys.exit(f"LOOPFIND no window: {n} frames, len {lmin}:{lmax}, end {ea}:{eb}, fmax {fmax}")
cands.sort()
big = load(640, 360)
T = float(np.median([diff(big, i, i + 1) for i in range(0, n - 1)]))
best = min((diff(big, s, s + L), s, L) for _, s, L in cands[:60])
D, s, L = best
F = 0
if D > 1.5 * T:
    F = next((f for f in (6, 10, 15, 23, 30, 45) if f <= fmax and D / f <= 0.5 * T), fmax)
print(f"LOOPFIND {os.path.basename(src)}: {n} frames, typical neighbour diff T {T:.3f}; best window s {s} L {L} "
      f"({L / 30:.3f} s), seam diff D {D:.3f} (= {D / max(T, 1e-6):.2f} T); fade {F} frames ({F / 30:.2f} s), "
      f"per-frame fade step D/F {D / max(F, 1):.3f}")
print(f"WINDOW {s} {L} {F} {D:.3f} {T:.3f}")
