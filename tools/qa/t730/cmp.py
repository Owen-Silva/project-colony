"""tick-730: cmp.py steps|hours <want file> name=glob ... - the least a tick cost over the repeats of each tree (the sim is the
same in every repeat, so the least is the tick's own work and the rest is the machine)."""
import glob, sys
mode, want, sides = sys.argv[1], sys.argv[2], []
for a in sys.argv[3:]:
    name, g = a.split('=', 1)
    runs = [[tuple(map(int, l.split())) for l in open(f)] for f in sorted(glob.glob(g))]
    runs = [r for r in runs if r]
    if not runs:
        print('CMP', name, 'NO DATA'); continue
    n = min(map(len, runs))
    sides.append((name, len(runs), [r[0] for r in runs[0][:n]], [min(r[i][1] for r in runs) for i in range(n)],
                  [sorted(r[i][1] for r in runs)[len(runs) // 2] for i in range(n)]))
if mode == 'steps':
    for name, k, tick, lo, mid in sides:
        top = sorted(range(1, len(lo)), key=lambda i: -lo[i])[:5]
        print('CMP %-10s runs=%d step730 (simtick %d) least=%d middle=%d avg=%.1f | heaviest: %s' % (name, k, tick[730], lo[730],
              mid[730], sum(lo) / len(lo), ' '.join('%d:%d' % (i, lo[i]) for i in top)))
else:
    (bn, bk, tick, blo, _), (hn, hk, _, hlo, _) = sides[0], sides[1]
    n = min(len(blo), len(hlo))
    print('CMP avg us/tick %s=%.1f %s=%.1f runs=%d/%d ticks=%d' % (bn, sum(blo[:n]) / n, hn, sum(hlo[:n]) / n, bk, hk, n))
    print('CMP hour marks (simtick % 750 == 0), ' + bn + '/' + hn + ' us: ' +
          ' '.join('h%d=%d/%d' % (tick[i] // 750, blo[i], hlo[i]) for i in range(n) if tick[i] % 750 == 0))
    for nm, lo in ((bn, blo), (hn, hlo)):
        print('CMP heaviest of ' + nm + ': ' + ' '.join('t%d(m750=%d)=%d/%d' % (tick[i], tick[i] % 750, blo[i], hlo[i])
              for i in sorted(range(1, n), key=lambda i: -lo[i])[:12]))
    print('CMP most added: ' + ' '.join('t%d(m750=%d)=%d/%d' % (tick[i], tick[i] % 750, blo[i], hlo[i])
          for i in sorted(range(1, n), key=lambda i: blo[i] - hlo[i])[:12]))
    print('CMP most saved: ' + ' '.join('t%d(m750=%d)=%d/%d' % (tick[i], tick[i] % 750, blo[i], hlo[i])
          for i in sorted(range(1, n), key=lambda i: hlo[i] - blo[i])[:16]))
    first = [i for i in range(n) if tick[i] in (750, 1500, 18000)]
    pick = first + sorted(range(1, n), key=lambda i: -hlo[i])[:4] + sorted(range(1, n), key=lambda i: blo[i] - hlo[i])[:3]
    open(want, 'w').write(','.join(str(i) for i in dict.fromkeys(pick)))
