# The table of tools/qa/cloud_coal_town_step.sh: python3 coal_town_step.py <out>/<world> reads <world>_old1, new2, new3, old4 .txt
import sys

COLS = ["step", "second", "build", "people", "colony"]


def read(name):
    return [list(map(int, x.split())) for x in open(name)]


def mean(v):
    return sum(v) / len(v)


w = sys.argv[1]
name = w.split("/")[-1]
try:
    runs = {k: read("%s_%s.txt" % (w, k)) for k in ("old1", "new2", "new3", "old4")}
except OSError as e:
    print("CS TABLE", name, "BAD", e)
    sys.exit(0)
side = {}
for s, (a, b) in {"old": ("old1", "old4"), "new": ("new2", "new3")}.items():
    side[s] = [[x[0]] + [min(p, q) for p, q in zip(x[1:], y[1:])] for x, y in zip(runs[a], runs[b])]
print("CS RUNS %s mean_us %s" % (name, " ".join("%s=%.0f" % (k, mean([r[1] for r in v])) for k, v in runs.items())))
for i, col in enumerate(COLS, 1):
    o, n = ([r[i] for r in side[s]] for s in ("old", "new"))
    so, sn = sorted(o), sorted(n)
    q = len(so) * 99 // 100
    print("CS TABLE %s %-7s mean_us old=%.0f new=%.0f (%+.1f%%) p99 old=%d new=%d max_ms old=%.1f new=%.1f" % (
        name, col, mean(o), mean(n), 100.0 * (mean(n) / max(1e-9, mean(o)) - 1), so[q], sn[q], so[-1] / 1000, sn[-1] / 1000))
for s in ("old", "new"):
    top = sorted(side[s], key=lambda r: -r[1])[:5]
    print("CS LONGEST %s %s over33ms=%d %s" % (name, s, sum(r[1] > 33000 for r in side[s]),
        " ".join("t%d%%750=%d:%.1fms(col %.1f sec %.1f build %.1f people %.1f)" % (r[0], r[0] % 750, r[1] / 1000, r[5] / 1000, r[2] / 1000,
            r[3] / 1000, r[4] / 1000) for r in top)))
