#!/usr/bin/env python3
"""Lane store-sells: what became of the town store's loans. python store_debts.py <folder with the logs of
cloud_wood_jobs.sh>... Reads the CITDEBT and CITDAY lines of mode "on". Each loan is followed for 20 game days; payments
go to the oldest loan first (only a wedding gives a family two)."""
import collections, glob, os, re, sys
DAY, WINDOW = 18000, 20
T = collections.Counter(); towns = 0; loans = []; rows = []; bad = 0; kinds = collections.defaultdict(lambda: [0, 0, 0])
for d in sys.argv[1:]:
    for f in sorted(glob.glob(d + "/**/*_*_on.log", recursive=True)):
        s = open(f, encoding="utf-8", errors="replace").read()
        end = re.findall(r"^CITDAY (\d+) .* hires (\d+) sold (\d+) .* lent (\d+) paid (\d+) off (\d+)\s*$", s, re.M)
        if not end:
            print("NO ROWS", f); bad += 1; continue
        last = int(end[-1][0]) * DAY
        owes = collections.defaultdict(list); town = []
        for l in re.findall(r"^CITDEBT (.*?)\s*$", s, re.M):
            w = l.split(); t = int(w[0]); fam = w[1]; v = int(w[3])
            if w[2] == "lent":
                x = dict(town=os.path.basename(f), t=t, fam=fam, v=v, kind=w[4], left=v, in20=0, off=0, done=None)
                owes[fam].append(x); town.append(x)
            elif w[2] == "wed":
                owes[w[4]] = sorted(owes[w[4]] + owes.pop(fam, []), key=lambda x: x["t"])
            else:
                for x in owes[fam]:
                    n = min(v, x["left"]); v -= n; x["left"] -= n
                    if w[2] == "off":
                        x["off"] += n
                    elif t - x["t"] <= WINDOW * DAY:
                        x["in20"] += n
                    if x["left"] == 0 and x["done"] is None and n:
                        x["done"] = t
                assert v == 0, (f, l)
        lent, paid, off = map(int, end[-1][3:])
        still = sum(x["left"] for x in town)
        if lent != sum(x["v"] for x in town) or lent - paid - off != still:
            print("SUMS DIFFER", f, lent, paid, off, still); bad += 1
        T.update(lent=lent, paid=paid, off=off, still=still); towns += 1; loans += [dict(x, full=x["t"] + WINDOW * DAY <= last) for x in town]
        rows.append("%s days %s loans %d lent %d paid %d off %d still %d hires %s sold %s" % (os.path.basename(f), end[-1][0], len(town), lent, paid, off, still, end[-1][1], end[-1][2]))
print("\n".join(rows))
n = max(1, towns)
print("TOWNS %d bad %d | value a town: lent %.0f paid back %.0f written off %.0f still owed %.0f | loans %d" % (towns, bad, T["lent"] / n, T["paid"] / n, T["off"] / n, T["still"] / n, len(loans)))
F = [x for x in loans if x["full"]]
for x in F:
    k = kinds[x["kind"]]; k[0] += 1; k[1] += x["v"]; k[2] += x["in20"]
v = sum(x["v"] for x in F); p = sum(x["in20"] for x in F)
print("LOANS SEEN FOR %d DAYS %d of %d: lent %d, paid back within %d days %d = %.1f%% (rule: under 50%% = stop)" % (WINDOW, len(F), len(loans), v, WINDOW, p, 100 * p / max(1, v)))
days = sorted((x["done"] - x["t"]) / DAY for x in F if x["done"] and x["off"] == 0)
print("   paid in full %d (median %.1f days), nothing paid in %d days %d, written off in part %d" % (len(days), days[len(days) // 2] if days else -1, WINDOW, sum(x["in20"] == 0 for x in F), sum(x["off"] > 0 for x in F)))
print("   by kind (loans, lent, paid in the window):", dict(kinds))
