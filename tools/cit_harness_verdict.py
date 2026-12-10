#!/usr/bin/env python3
"""CIT-BAL harness verdict: reads the CITH lines of tools/cit_harness.gd (files given, or stdin) and prints one
summary line per run, then the HARNESS VERDICT line (runs passing every rule that applies / runs, and the worst run
per rule). Exit 0 only when every run passes. Rules (plan self-running-citizens.md section 5):
  R1 Easy/Normal: zero starvation deaths, judged as zero missed meals (nothing in the colony dies of hunger)
  R2 every landing family has its own home by minute 20
  R3 Easy/Normal: population above the party  R4 Hard: keeps at least half its people
"""
import sys

DIFF = {0: "Easy", 1: "Normal", 2: "Hard"}


def parse(line):
    d = {}
    for tok in line.split()[1:]:
        if "=" in tok:
            k, v = tok.split("=", 1)
            d[k] = v
    return d


def deaths(d, starve_only):
    n = 0
    if d.get("deaths", "none") == "none":
        return 0
    for part in d["deaths"].split(","):
        cause, c = part.rsplit(":", 1)
        if not starve_only or "starv" in cause or "hunger" in cause:
            n += int(c)
    return n


def main():
    lines = []
    srcs = [open(p, encoding="utf-8", errors="replace") for p in sys.argv[1:]] or [sys.stdin]
    for f in srcs:
        for ln in f:
            ln = ln.strip()
            if ln.startswith("CITH "):
                lines.append(parse(ln))
    runs = sorted(lines, key=lambda d: (int(d["diff"]), int(d["seed"])))
    worst = {"R1": None, "R2": None, "R3": None, "R4": None}
    passed = 0

    def keep(rule, score, label, value):
        if worst[rule] is None or score > worst[rule][0]:
            worst[rule] = (score, label, value)

    for d in runs:
        diff, seed = int(d["diff"]), int(d["seed"])
        party, pop, housed = int(d["party"]), int(d["pop"]), int(d["housed"])
        label = "%s s%d" % (DIFF.get(diff, diff), seed)
        fails = []
        if diff in (0, 1):
            # The colony has no starvation death (hunger slows work only), so R1 is judged on the honest stand-in:
            # zero missed meals (and zero deaths by starvation, should a cause ever say so).
            st = deaths(d, True)
            miss = int(d["miss"])
            keep("R1", st * 100000 + miss, label, "%d starvation deaths, %d missed meals, %d hungry at once" % (st, miss, int(d["hmax"])))
            if st > 0 or miss > 0:
                fails.append("R1")
            keep("R3", party - pop, label, "pop %d vs party %d" % (pop, party))
            if pop <= party:
                fails.append("R3")
        else:
            keep("R4", party - 2 * pop, label, "pop %d of %d" % (pop, party))
            if 2 * pop < party:
                fails.append("R4")
        keep("R2", housed if housed >= 0 else 9999, label, "last landing family housed at min %s" % ("never" if housed == 999 else housed))
        if housed < 0 or housed > 20:
            fails.append("R2")
        if d.get("ledger", "") not in ("", "''"):
            fails.append("LEDGER")
        if not fails:
            passed += 1
        print("HARNESS %-9s party=%-2d pop=%-2d min=%-2s deaths=%s miss=%s hmax=%s housed=min%s fams=%s fam_wait=%s homes=%s births=%s arrivals=%s food=%s %s" % (
            label, party, pop, d.get("pop_min"), d.get("deaths"), d.get("miss"), d.get("hmax"), d.get("housed"), d.get("fams"),
            d.get("fam_wait"), d.get("homes"), d.get("births"), d.get("arrivals"), d.get("food"),
            "PASS" if not fails else "FAIL " + ",".join(fails)))
    w = "; ".join("%s worst %s: %s" % (k, v[1], v[2]) for k, v in worst.items() if v is not None)
    print("HARNESS VERDICT %s %d/%d passed; %s" % ("PASS" if runs and passed == len(runs) else "FAIL", passed, len(runs), w))
    return 0 if runs and passed == len(runs) else 1


if __name__ == "__main__":
    sys.exit(main())
