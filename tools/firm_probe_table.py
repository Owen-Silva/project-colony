#!/usr/bin/env python3
"""Tables from tools/firm_probe.gd logs (lane firm-grow).
    python3 tools/firm_probe_table.py new_0_1.log new_0_2.log ...          one block per log
    python3 tools/firm_probe_table.py --firms=24 new_0_1.log               also every company on day 24
A log named old_* and one named new_* with the same rest are printed one after the other."""
import collections
import os
import re
import sys


def kv(line):
    return dict(re.findall(r"(\S+?)=(\S+)", line))


def main():
    firms_day = None
    logs = []
    for a in sys.argv[1:]:
        if a.startswith("--firms="):
            firms_day = a.split("=")[1]
        else:
            logs.append(a)
    logs.sort(key=lambda p: (os.path.basename(p).split("_", 1)[1], os.path.basename(p).split("_", 1)[0] == "new"))
    for path in logs:
        towns, scans, ups, banks, firms = [], [], collections.Counter(), collections.Counter(), []
        lived = []
        end = ""
        for line in open(path, encoding="utf-8", errors="replace"):
            tag = line.split(" ", 1)[0]
            if tag == "TOWN":
                towns.append(kv(line))
            elif tag == "SCAN":
                scans.append(kv(line))
            elif tag == "UP":
                ups["began" if " began to" in line else "done" if " done " in line else "dropped"] += 1
                m = re.search(r" day=(\d+) .* done lv=(\d+) began=(\d+)", line)
                if m:
                    lived.append(int(m.group(1)) - int(m.group(3)))
            elif tag == "BANK":
                w = kv(line)
                banks["%s/%s/L%s" % (w.get("cause"), w.get("kind", "?"), w.get("lv", "?"))] += 1
            elif tag == "FIRM":
                firms.append((kv(line), line))
            elif line.startswith("PROBE END"):
                end = line.strip()
        print("== %s" % os.path.basename(path))
        print("day | makers by level | upgraded | posts staff | builders queue_h cap_h short | public | unemployed | bankrupt | gdp_y treasury cpi | projects")
        for t in towns:
            print("%s | %s | %s | %s %s | %s %s %s %s | %s | %s u%s | %s | %s %s %s | %s" % (
                t["day"], t["makers"], t["upgraded"], t["posts"], t["staff"], t["builders"], t["constr_queue"], t["constr_cap"],
                t["constr_short"], t["public"], t["unemployed"], t["u_bp"], t["bankrupt"], t["gdp_y"], t["treasury"], t["cpi"], t["projects"] + (" | waits " + t["waits"] if "waits" in t else "")))
        for s in scans:
            print("scan day %s started %s: %s" % (s["day"], s["started_next"], s["makers"]))
        print("upgrades %s, days to build %s" % (dict(ups), sorted(lived)))
        print("bankruptcies %s" % dict(banks))
        gap = collections.defaultdict(list)
        busy = collections.Counter()
        for f, _ in firms:
            if "need" in f:
                gap[(f["day"], f["lv"])].append(int(f["need"]) - int(f["score"]))
                busy[(f["day"], "busy" if "busy" in f["parts"] else "idle" if "idle" in f["parts"] else "other")] += 1
        print("points missing for the next level (day,level: min median max of n): " + "  ".join(
            "%s,L%s: %d %d %d of %d" % (d, l, min(v), sorted(v)[len(v) // 2], max(v), len(v))
            for (d, l), v in sorted(gap.items(), key=lambda x: (int(x[0][0]), x[0][1]))))
        print("demand part: " + "  ".join("d%s %s=%d" % (d, w, n) for (d, w), n in sorted(busy.items(), key=lambda x: (int(x[0][0]), x[0][1]))))
        if firms_day:
            for f, line in firms:
                if f["day"] == firms_day:
                    print(line.strip().split(" ", 4)[4])
        print(end)


main()
