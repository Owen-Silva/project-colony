"""Orbit port check: the real game's frames (ref_*) against the website port's (port_*).
python3 compare.py <refdir> <portdir> <outdir>
Per frame: PSNR (RGB, whole frame) and mean absolute difference (0..255, per channel), share of pixels that
differ at all / by more than 24 levels, split into the globe box and the rest (space + ship). Writes
side-by-side crops (game | port | difference x4) of the globe's lit limb, the terminator and the ship."""
import json, os, sys, glob
import numpy as np
from PIL import Image

ref, port, out = sys.argv[1:4]
os.makedirs(out, exist_ok=True)
rows = []
for rj in sorted(glob.glob(os.path.join(ref, 'ref_*x*.json'))):
    info = json.load(open(rj))
    W, H = [int(round(v)) for v in info['viewport']]
    pj = os.path.join(port, 'port_%dx%d.json' % (W, H))
    pst = {s['t']: s for s in json.load(open(pj))} if os.path.exists(pj) else {}
    gx, gy = [int(v) for v in info['globe_pos']]
    gs = int(info['globe_size'][0])
    for fr in info['frames']:
        t = fr['t']
        tag = fr['png'][len('ref_'):-4]
        pp = os.path.join(port, 'port_%s.png' % tag)
        if not os.path.exists(pp):
            print('MISSING', pp); continue
        a = np.asarray(Image.open(os.path.join(ref, fr['png'])).convert('RGB')).astype(np.int16)
        b = np.asarray(Image.open(pp).convert('RGB')).astype(np.int16)
        if a.shape != b.shape:
            print('SIZE', tag, a.shape, b.shape); continue
        d = np.abs(a - b)
        mse = float((d.astype(np.float64) ** 2).mean())
        psnr = float('inf') if mse == 0 else 10 * np.log10(255.0 ** 2 / mse)
        mask = np.zeros(d.shape[:2], bool)
        mask[max(gy, 0):gy + gs, max(gx, 0):gx + gs] = True
        dm = d.max(axis=2)
        def share(m, thr):
            n = int(m.sum())
            return 100.0 * float((dm[m] > thr).sum()) / max(n, 1)
        r = dict(frame=tag, psnr=psnr, mad=float(d.mean()), diff_any=100.0 * float((dm > 0).mean()), diff_24=100.0 * float((dm > 24).mean()),
                 globe_any=share(mask, 0), globe_24=share(mask, 24), space_any=share(~mask, 0), space_24=share(~mask, 24))
        rows.append(r)
        print('CMP %-22s PSNR %6.2f dB  MAD %.3f  differ: %5.2f%% of px (>24: %5.2f%%) | globe box %5.2f%% (>24: %5.2f%%) | space+ship %5.2f%% (>24: %5.2f%%)' % (
            tag, psnr, r['mad'], r['diff_any'], r['diff_24'], r['globe_any'], r['globe_24'], r['space_any'], r['space_24']))
        # side-by-side crops: game | port | |difference| x 4
        k = int(info['k'])
        cx, cy = [int(v) for v in info['globe_c']]
        R = int(info['globe_r']) * k
        sx, sy = [int(v) for v in fr['ship_pos']]
        crops = {'limb': (cx - R - 20 * k, cy - 60 * k, 120 * k, 120 * k),
                 'terminator': (cx + R // 3, cy - 40 * k, 120 * k, 80 * k),
                 'ship': (sx - 40 * k, sy - 22 * k, 80 * k, 44 * k)}
        for name, (x, y, w, h) in crops.items():
            x, y = max(0, min(W - w, x)), max(0, min(H - h, y))
            ca, cb = a[y:y + h, x:x + w], b[y:y + h, x:x + w]
            cd = np.clip(np.abs(ca - cb) * 4, 0, 255)
            strip = np.concatenate([ca, np.full((h, 4, 3), 255, np.int16), cb, np.full((h, 4, 3), 255, np.int16), cd], axis=1)
            Image.fromarray(strip.astype(np.uint8)).save(os.path.join(out, 'sbs_%s_%s.png' % (tag, name)))
        # where the differences are (any channel differs: white)
        Image.fromarray(((dm > 0) * 255).astype(np.uint8)).save(os.path.join(out, 'diffmap_%s.png' % tag))
json.dump(rows, open(os.path.join(out, 'compare.json'), 'w'), indent=1)
if rows:
    print('CMP SUMMARY %d frames: PSNR min %.2f dB / mean %.2f dB; MAD max %.3f; px differing max %.2f%%' % (
        len(rows), min(r['psnr'] for r in rows), float(np.mean([min(r['psnr'], 99) for r in rows])), max(r['mad'] for r in rows), max(r['diff_any'] for r in rows)))
