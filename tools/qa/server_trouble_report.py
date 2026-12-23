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
if ids.get("Eve") != ids.get("Eve-good") or len(ids.get("Eve", [])) != 1:
    bad.append("Eve did not keep her colony")
if len(ids.get("Ben", [])) != 1:
    bad.append("Ben did not keep his colony")
if up != "yes":
    bad.append("the server was gone before the end")
if rc != "0":
    bad.append("server exit %s" % rc)
s = open(os.path.join(out, "server.log"), errors="replace").read().replace("\r", "")
print("--- the server's own words"); print("\n".join([l[:200] for l in s.split("\n") if re.search(r"waited for|timed out|refus|left|joined|slow frame|ERROR|kick", l)][-45:]))
print("SERVER TROUBLE %s scenes=%d save_kb=%d" % ("BAD " + "; ".join(bad) if bad else "OK", len(sc) - 1, int(save) // 1024))
sys.exit(1 if bad else 0)
