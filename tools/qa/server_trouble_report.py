#!/usr/bin/env python3
"""Report for tools/cloud_server_trouble.sh: per scene, what each person read, how long the world stood still for them.
usage: server_trouble_report.py <out> <server up at the end yes|no> <server exit> <save bytes>"""
import csv, glob, os, re, sys

out, up, rc, save = sys.argv[1:5]
sc = [(int(t), n) for t, n in csv.reader(open(os.path.join(out, "scenes.csv")))]
L = {}
for p in glob.glob(os.path.join(out, "*.log")):
    n = os.path.basename(p)[:-4]
    t = open(p, errors="replace").read().replace("\r", "")
    ev = [(float(m[2]), m[1], m[3]) for m in re.finditer(r"^TR (\w+) +who=.*? t=([\d.]+) ?(.*)$", t, re.M)]
    if ev:
        L[n] = ev
    err = re.findall(r"^.*(?:SCRIPT ERROR|Program crashed).*$", t, re.M)
    if err:
        print("TROUBLE errors in %s: %d, first: %s" % (n, len(err), err[0][:200]))
bad = []
for i, (a, name) in enumerate(sc):
    if name == "end":
        break
    b = sc[i + 1][0]
    print("=== %s (%d s)" % (name, b - a))
    for who, ev in sorted(L.items()):
        e = [x for x in ev if a <= x[0] < b]
        if not e:
            continue
        gaps = [int(x[2].split("=")[1]) for x in e if x[1] == "gap"]
        beats = [int(re.search(r"tick=(\d+)", x[2])[1]) for x in e if x[1] == "beat"]
        print("  %-9s stood still: %d times over 250 ms, %d over 1 s, longest %d ms, %.0f s in all; ticks %s" % (who, len(gaps), sum(g >= 1000 for g in gaps),
              max(gaps or [0]), sum(gaps) / 1000.0, "%d->%d" % (beats[0], beats[-1]) if beats else "-"))
        shown = 0
        prev = None
        for t, k, x in e:
            if k in ("gap", "beat") or (k, x) == prev or name == "age" and k != "end":
                continue
            prev = (k, x)
            shown += 1
            if shown <= 14:
                print("      +%5.1f %-4s %s" % (t - a, k, x[:200]))
        if shown > 14:
            print("      ... %d more lines" % (shown - 14))
ids = {n: sorted({re.search(r"pid=(\d+)", x[2])[1] for x in ev if x[1] == "in"}) for n, ev in L.items()}
print("TROUBLE colonies: %s" % ", ".join("%s=%s" % (k, "/".join(v) or "never in") for k, v in sorted(ids.items())))
full = any(n == "slow" for _, n in sc)   # (JUST=load plays no Eve)
if full and (ids.get("Eve") != ids.get("Eve-good") or len(ids.get("Eve", [])) != 1):
    bad.append("Eve did not keep her colony")
if full and len(ids.get("Ben", [])) != 1:
    bad.append("Ben did not keep his colony")
for who, load in (("Dot", 1), ("Gus", 2)):   # their game stands still right after "loaded": still in, nothing lost
    ev = L.get(who, [])
    fr = [(t, dict(re.findall(r"(\w+)=(-?\d+)", x))) for t, k, x in ev if k == "froze"]
    end = [x for _, k, x in ev if k == "end"]
    why = ""
    if len(fr) != 1 or int(fr[0][1]["load"]) != load or int(fr[0][1]["ms"]) < 13000 or int(fr[0][1]["after_ms"]) > 2000:
        why = "was not frozen as planned: %s" % fr
    elif end:
        why = "was thrown out: %s" % end[0]
    else:
        pid = fr[0][1]["pid"]
        after = [int(re.search(r"tick=(\d+)", x)[1]) for t, k, x in ev if k == "beat" and t > fr[0][0]]
        if len(ids[who]) != 1 or [x for _, k, x in ev if k == "bye"] != ["pid=" + pid] or ids[who] != [pid]:
            why = "did not keep the colony"
        elif len(after) < 2 or after[-1] <= after[0]:
            why = "did not play on"
        elif any("out of step" in x for _, k, x in ev if k == "say"):
            why = "needed a new copy of the world"
    print("TROUBLE %s after a 13 s freeze at load %d: %s" % (who, load, why or "still in, same colony, plays on"))
    if why:
        bad.append("%s %s" % (who, why))
if up != "yes":
    bad.append("the server was gone before the end")
if rc != "0":
    bad.append("server exit %s" % rc)
for name in ("server-load", "server"):
    p = os.path.join(out, name + ".log")
    if not os.path.exists(p):
        continue
    s = open(p, errors="replace").read().replace("\r", "")
    print("--- the server's own words (%s)" % name); print("\n".join([l[:200] for l in s.split("\n") if re.search(r"waited for|timed out|refus|left|joined|slow frame|ERROR|kick", l)][-45:]))
print("SERVER TROUBLE %s scenes=%d save_kb=%d" % ("BAD " + "; ".join(bad) if bad else "OK", len(sc) - 1, int(save) // 1024))
sys.exit(1 if bad else 0)
