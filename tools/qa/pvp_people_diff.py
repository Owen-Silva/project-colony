"""tools/qa/cloud_pvp_trees.sh: what differs between two folders of pvp_people.gd, first tick first.
python3 tools/qa/pvp_people_diff.py <name> <folder a> <folder b>"""
import collections
import json
import os
import sys

name, a, b = sys.argv[1:4]
ticks = sorted(int(f[:-5]) for f in os.listdir(a))
assert ticks and ticks == sorted(int(f[:-5]) for f in os.listdir(b)), "other ticks"


def walk(x, y, path, out):
    if type(x) is type(y) and isinstance(x, dict):
        for k in sorted(set(x) | set(y)):
            if k not in x or k not in y:
                out.append((path + "." + k, x.get(k, "absent"), y.get(k, "absent")))
            else:
                walk(x[k], y[k], path + "." + k, out)
    elif type(x) is type(y) and isinstance(x, list):
        if len(x) != len(y):
            out.append((path + ".size", len(x), len(y)))
        for i, (p, q) in enumerate(zip(x, y)):
            walk(p, q, path + ("[%d]" % i if path == "" else "[]"), out)
    elif x != y:
        out.append((path, x, y))


def show(t):
    out = []
    walk(json.load(open("%s/%d.json" % (a, t))), json.load(open("%s/%d.json" % (b, t))), "", out)
    by = collections.OrderedDict()
    for p, x, y in out:
        by.setdefault(p, []).append((x, y))
    print("  tick %d: %d values differ" % (t, len(out)))
    for p, v in by.items():
        num = all(isinstance(q, (int, float)) for w in v for q in w)
        d = collections.Counter(y - x for x, y in v) if num else {}
        print("    %s x%d first %s -> %s%s" % (p, len(v), str(v[0][0])[:80], str(v[0][1])[:80],
              " steps " + str(sorted(d.items())[:6]) if num else ""))


diff = [t for t in ticks if open("%s/%d.json" % (a, t)).read() != open("%s/%d.json" % (b, t)).read()]
print("PEOPLE %s: %d of %d ticks differ, first %s" % (name, len(diff), len(ticks), diff[0] if diff else "none"))
last = [t for t in diff if t % 900 == 0]
for t in sorted(set(diff[:1] + last[:1] + last[-6:])):
    show(t)
