"""Lane old-world: the two six-day runs of one world side by side. python3 tools/old_world_table.py <dir> <world>"""
import collections, json, re, sys

d, w = sys.argv[1], sys.argv[2]
rows = {}
for tag in ("old", "new"):
    try:
        rows[tag] = json.load(open(f"{d}/{w}_{tag}.json"))
    except OSError:
        print("OW TABLE BAD no rows for", w, tag)
        sys.exit(0)

def pick(r, k):
    v = r
    for p in k.split("."):
        v = v.get(p, {}) if isinstance(v, dict) else {}
    return "-" if v == {} else v

COLS = ["pop", "families", "approval", "homeless", "hunger", "hh_hungry", "beds", "idle", "crew", "meals", "pubfood", "done", "sites",
        "soldiers", "walls", "med_us", "max_us"]
ECON = ["econ.treasury", "econ.u_bp", "econ.gdp", "econ.cpi", "econ.wage", "econ.loan", "econ.arrears", "econ.officials", "econ.listed", "econ.epop",
        "econ.firms.active", "econ.firms.distress", "econ.firms.mothball"]
FOOD = ["FOOD", "BREAD", "MEAT", "FISH", "GRAIN", "FLOUR", "MILK", "CHEESE", "VEG"]
for pid in sorted({r["pid"] for r in rows["old"]}):
    a = [r for r in rows["old"] if r["pid"] == pid]
    b = [r for r in rows["new"] if r["pid"] == pid]
    n = min(len(a), len(b))
    print(f"-- world {w} colony {pid}: old/new, start then every half day")
    keys = COLS + (ECON if a[0].get("chartered") or b[-1].get("chartered") else [])
    goods = sorted({g for r in a + b for g in r["stock"]}, key=lambda g: (g not in FOOD, g))
    for k in keys + ["stock." + g for g in goods]:
        cells = [f"{pick(x, k)}/{pick(y, k)}" for x, y in zip(a[:n], b[:n])]
        if set(cells) not in ({"-/-"}, {"0/0"}):
            print(f"{k:18s} " + " ".join(cells))
    for i in (0, 2, 6, n - 1):
        if i < n:
            print(f"buildings half {i} old", dict(sorted(a[i]["b"].items())))
            print(f"buildings half {i} new", dict(sorted(b[i]["b"].items())))
    for tag, rs in (("old", a), ("new", b)):
        for k in ("ledger_bad", "inv_bad"):
            bad = [r[k] for r in rs if k in r]
            if bad:
                print(f"OW {k} {tag} x{len(bad)}: {bad[0]}")
        for src in ("ev", "news"):
            c = collections.Counter()
            first = {}
            for r in rs:
                e = r.get(src, {})
                for t, m in (e.items() if isinstance(e, dict) else ((t, 1) for t in e)):
                    k = re.sub(r"[-+]?\d[\d,.]*", "#", t)
                    c[k] += m
                    first.setdefault(k, (r.get("half", 0), t))
            for k, m in c.most_common(45):
                print(f"  {src} {tag} x{m} half {first[k][0]}: {first[k][1][:170]}")
