#!/usr/bin/env python3
"""What a player would miss in a Project Colony save (world.json), read without the game.
  world_facts.py show <world.json>            one line: day, clock, hero position, buildings by kind
  world_facts.py compare <before> <after>     exit 0 when day, hero position and every building (id, kind, place,
                                              finished or not) are equal and the world did not go back in time;
                                              prints FACTS SAME ... or one FACTS DIFF line per difference (exit 1)
  world_facts.py compare-nohero <before> <after>   the same without the hero position, for a save a server wrote
"""
import collections
import json
import sys


def load(path):
    with open(path, encoding="utf-8") as f:
        sim = json.load(f)["sim"]
    blds = {int(b["id"]): (b["kind"], int(b["x"]), int(b["y"]), bool(b["done"])) for b in sim["colony"]["buildings"]}
    return {
        "day": int(sim["day"]),
        "hero": tuple(int(v) for v in sim["hero"]),
        "buildings": blds,
        "tick": int(sim["tick"]),
        "clock": int(sim["day_time"]),
    }


def kinds(w):
    c = collections.Counter(b[0] for b in w["buildings"].values())
    return ",".join("%s:%d" % k for k in sorted(c.items()))


def line(w):
    return "day=%d clock=%d tick=%d hero=%d,%d buildings=%d (%s)" % (
        w["day"], w["clock"], w["tick"], *w["hero"], len(w["buildings"]), kinds(w))


def main(argv):
    if len(argv) == 3 and argv[1] == "show":
        print("FACTS " + line(load(argv[2])))
        return 0
    if len(argv) != 4 or argv[1] not in ("compare", "compare-nohero"):
        print(__doc__)
        return 2
    a, b = load(argv[2]), load(argv[3])
    keys = ("day", "hero") if argv[1] == "compare" else ("day",)
    diffs = ["%s: %s -> %s" % (k, a[k], b[k]) for k in keys if a[k] != b[k]]
    if not a["buildings"]:
        diffs.append("the first save has no buildings: nothing to compare")
    for i in sorted(set(a["buildings"]) | set(b["buildings"])):
        x, y = a["buildings"].get(i), b["buildings"].get(i)
        if x != y:
            diffs.append("building %d: %s -> %s" % (i, x, y))
    if b["tick"] < a["tick"]:
        diffs.append("tick went back: %d -> %d" % (a["tick"], b["tick"]))
    for d in diffs:
        print("FACTS DIFF " + d)
    if diffs:
        return 1
    print("FACTS SAME%s %s; %d ticks later" % (
        "" if "hero" in keys else " (hero not compared)", line(a), b["tick"] - a["tick"]))
    return 0


sys.exit(main(sys.argv))
