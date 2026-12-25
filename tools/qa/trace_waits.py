#!/usr/bin/env python3
"""Lane site-order: why does a company's building site get given up, and does it wait for ever in the line for goods?
  trace_waits.py patch TREE    puts prints into that tree's sim/econ (a throwaway worktree, never the game): they read only,
                               the town's HASH must be the one of the same tree without them
  trace_waits.py sum LOG...    the tables out of the logs
Rows: HC WAIT once a day for every open company site, HC DONE / HC GONE when it ends, HC DEAL for every line of
construction.line_up (pid:front:miss:h0:cash:units), HC BROKE for every company that closes."""
import re
import sys
from collections import Counter, defaultdict

ROW = '''
## The state of site p, as text (trace only).
func _tw_row(p: Dictionary) -> String:
	var e = econ()
	var m = e.market
	var own := int(p.owner)
	var fid := own - DE.ACC_FIRM
	var miss := ""
	var here := 0
	for mt in p.mats:
		var g: int = int(mt[0])
		here += int(mt[2]) * int(m.prices[g])
		var left: int = int(mt[1]) - int(mt[2])
		if left <= 0:
			continue
		var at := 0
		var n := 1
		var me := [0 if _makes_for(_sec(String(p.kind)), g) else 1, left, int(p.h0), int(p.pid)]
		for o in projects:
			if o == p or not _live(o) or not bool(o.approved) or int(o.owner) < DE.ACC_FIRM or _payer(o) != int(o.owner):
				continue
			for ot in o.mats:
				if int(ot[0]) == g and int(ot[1]) > int(ot[2]):
					n += 1
					if _line_before([0 if _makes_for(_sec(String(o.kind)), g) else 1, int(ot[1]) - int(ot[2]), int(o.h0), int(o.pid)], me):
						at += 1
		miss += "%d:%d:%d:%d:%d:%d:%d," % [g, left, int(mt[1]), at + 1, n, int(m.supply(g)), int(m.short_bp[g])]
	return "h=%d pid=%d kind=%s lv=%d x=%d age=%d idle=%d ok=%d done_h=%d work_h=%d mat_bp=%d here=%d crew=%d hands=%d contractor=%d fid=%d st=%d cash=%d loan=%d pc=%d spent=%d miss=%s" % [
		e.h, int(p.pid), p.kind, int(p.get("lv", 1)), int(p.get("x", 0)), int(e.h) - int(p.h0), int(e.h) - int(p.last_h), int(bool(p.approved)),
		int(p.done_mh) / 1000, int(p.work_h), int(p.materials_bp), here, int(p.crew), int(e.firms.crew_n[fid]), int(p.contractor), fid, int(e.firms.status_of(fid)),
		int(e.ledger.bal(own)), int(e.ledger.loan(own)), int(m.prices[_cg]), int(p.spent), miss]
'''


def patch(tree):
    def put(path, pairs, tail=""):
        t = open(path, encoding="utf-8", newline="").read()
        for old, new in pairs:
            if t.count(old) != 1:
                sys.exit("TREE BAD waits: %d times in %s: %r" % (t.count(old), path, old))
            t = t.replace(old, new)
        open(path, "w", encoding="utf-8", newline="").write(t + tail)
    put(tree + "/sim/econ/construction.gd", [
        ("func work_hour(h: int) -> void:\n", "func work_hour(h: int) -> void:\n\tif h % DE.HOURS_PER_DAY == 0:\n\t\tfor tw in projects:\n"
         "\t\t\tif _live(tw) and int(tw.owner) >= DE.ACC_FIRM:\n\t\t\t\tprint(\"HC WAIT \" + _tw_row(tw))\n"),
        ("\t\treturn\n\tvar e = econ()\n\tp.state = \"cancelled\"\n", "\t\treturn\n\tvar e = econ()\n\tif int(p.owner) >= DE.ACC_FIRM:\n"
         "\t\tprint(\"HC GONE cause=%d \" % cause + _tw_row(p))\n\tp.state = \"cancelled\"\n"),
        ("\tp.state = \"done\"\n", "\tif int(p.owner) >= DE.ACC_FIRM:\n\t\tprint(\"HC DONE \" + _tw_row(p))\n\tp.state = \"done\"\n"),
        ("\tvar b := buyers.duplicate()\n", "\tvar tw := \"\"\n\tfor i in line.size():\n\t\tvar r: Array = line[i]\n"
         "\t\ttw += \"%d:%d:%d:%d:%d:%d,\" % [r[3], r[0], r[1], r[2], int(e.ledger.bal(r[4])), take[i]]\n"
         "\tprint(\"HC DEAL h=%d good=%d price=%d pool=%d rows=%s\" % [e.h, g, pr, pool, tw])\n\tvar b := buyers.duplicate()\n"),
    ], ROW)
    put(tree + "/sim/econ/firms.gd", [
        ("func _bankrupt(e, fid: int, cause: int, gone := false) -> void:\n", "func _bankrupt(e, fid: int, cause: int, gone := false) -> void:\n"
         "\tprint(\"HC BROKE h=%d fid=%d si=%d cause=%d st=%d proj=%d cash=%d loan=%d distress=%d age_d=%d pay_d=%d int_d=%d\" % [e.h, fid, kind[fid], cause, status[fid], proj[fid], e.ledger.bal(DE.ACC_FIRM + fid), e.ledger.loan(DE.ACC_FIRM + fid), distress_d[fid], age_d[fid], pay_d[fid], int_d[fid]])\n"),
    ])


def num(d):
    return {k: int(v) if re.fullmatch(r"-?\d+", v) else v for k, v in d.items()}


def summary(logs):
    causes, all_gone, why, wait_all = Counter(), [], Counter(), []
    for n, log in enumerate(logs):
        days, ends, deals, broke = defaultdict(list), {}, defaultdict(list), {}
        for l in open(log, encoding="utf-8", errors="replace"):
            if not l.startswith("HC "):
                continue
            what = l.split()[1]
            if what not in ("WAIT", "DONE", "GONE", "DEAL", "BROKE"):
                continue
            d = num(dict(re.findall(r"(\w+)=(\S*)", l)))
            if what == "WAIT":
                days[d["pid"]].append(d)
            elif what in ("DONE", "GONE"):
                ends[d["pid"]] = (what, d)
            elif what == "BROKE":
                broke[(d["h"], d["fid"])] = d
            else:
                rows = [tuple(map(int, r.split(":"))) for r in d["rows"].split(",") if r]
                for i, (pid, front, miss, h0, cash, units) in enumerate(rows):
                    newer = sum(1 for r in rows[:i] if r[3] > h0 and r[5] > 0)
                    newer_same = sum(1 for r in rows[:i] if r[3] > h0 and r[5] > 0 and r[1] == front)
                    deals[pid].append((d["h"], d["good"], cash >= d["price"], units, newer, newer_same, i + 1, len(rows)))
        for pid in sorted(set(days) | set(ends)):
            what, d = ends.get(pid, ("OPEN", days[pid][-1] if days[pid] else None))
            dl = deals[pid]
            passed = [x for x in dl if x[2] and x[3] == 0 and x[5] > 0]      # it could pay and got nothing, a newer one of its class did
            passed_any = [x for x in dl if x[2] and x[3] == 0 and x[4] > 0]
            poor = [x for x in dl if not x[2]]
            # the longest time it could pay, was passed by newer ones and got none of that good
            longest, since = 0, {}
            for x in dl:
                if x[3] > 0 or not x[2]:
                    since.pop(x[1], None)
                elif x[4] > 0:
                    since.setdefault(x[1], x[0])
                    longest = max(longest, x[0] - since[x[1]])
            wait_all.append((longest, n, pid, what, d["kind"], d["age"], len(passed_any)))
            if what != "GONE":
                continue
            t0 = d["h"] - d["idle"]
            idle_rows = [r for r in days[pid] if r["h"] >= t0]
            cash0 = idle_rows[0]["cash"] if idle_rows else d["cash"]
            idle_deals = [x for x in dl if x[0] >= t0]
            miss = [m.split(":") for m in str(d["miss"]).split(",") if m]
            short_idle = len({x[0] for x in idle_deals})
            could = sum(1 for x in idle_deals if x[2])
            b = broke.get((d["h"], d["fid"]))
            causes[(d["cause"], "founding" if not d["x"] else "expansion")] += 1
            if d["cause"] == 11:
                key = "money gone, nothing missing (waits for builder-hours only)" if not miss else (
                    "missed goods, had no money for one unit in any line of its idle days" if idle_deals and could == 0 else
                    "missed goods, never in a line in its idle days" if not idle_deals else "missed goods, stood in the line with money, ran out of it later")
            elif d["cause"] == 21:
                key = "a running company went broke (its cause %s)" % (b["cause"] if b else "?")
            else:
                key = "other cause %d" % d["cause"]
            why[key] += 1
            all_gone.append((n, pid))
            print("HC GONE1 town=%d pid=%d %s lv%d %s cause=%d%s age=%.1fd idle=%.1fd done=%d/%dh mat=%d%% here=%dm crew=%d contractor=%d cash=%d->%d pc=%d loan=%d spent=%d | miss(good:left:need:place:line:offer:short)=%s | lines=%d got=%d no_money=%d passed=%d(same class %d) longest_passed=%.1fd | idle: lines=%d could_pay=%d | %s" % (
                n, pid, d["kind"], d["lv"], "grow" if d["x"] else "new", d["cause"], "/%d" % b["cause"] if b else "", d["age"] / 24, d["idle"] / 24, d["done_h"], d["work_h"], d["mat_bp"] // 100,
                d["here"], d["crew"], d["contractor"], cash0, d["cash"], d["pc"], d["loan"], d["spent"], " ".join(":".join(m) for m in miss) or "-",
                len(dl), sum(1 for x in dl if x[3] > 0), len(poor), len(passed_any), len(passed), longest / 24, short_idle, could, key))
            print("HC GONEDAYS town=%d pid=%d day:cash:done:mat%%:places " % (n, pid) + " ".join("%d:%d:%d:%d:%s" % (
                r["h"] // 24, r["cash"], r["done_h"], r["mat_bp"] // 100, "/".join("g%s=%s@%s-%s" % tuple(m.split(":")[i] for i in (0, 1, 3, 4)) for m in str(r["miss"]).split(",") if m) or "-") for r in days[pid]))
    print("HC CAUSES total=%d %s" % (len(all_gone), " ".join("%d/%s=%d" % (k[0], k[1], v) for k, v in sorted(causes.items()))))
    for k, v in why.most_common():
        print("HC WHY %d x %s" % (v, k))
    for what in ("DONE", "GONE", "OPEN"):
        w = sorted((x for x in wait_all if x[3] == what), reverse=True)
        print("HC PASSED %s sites=%d passed_ever=%d longest>=3d=%d >=8d=%d >=15d=%d worst: %s" % (what, len(w), sum(1 for x in w if x[6]), sum(1 for x in w if x[0] >= 72),
              sum(1 for x in w if x[0] >= 192), sum(1 for x in w if x[0] >= 360), " ".join("town%d/%d/%s/%.1fd(age %.1fd)" % (x[1], x[2], x[4], x[0] / 24, x[5] / 24) for x in w[:8])))


if __name__ == "__main__":
    if sys.argv[1] == "patch":
        patch(sys.argv[2])
    else:
        summary(sys.argv[2:])
