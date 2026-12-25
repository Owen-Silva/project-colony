#!/usr/bin/env python3
"""Lane site-order: why does a company's building site get given up, and does it wait for ever in the line for goods?
  trace_waits.py patch TREE    puts prints into that tree's sim/econ (a throwaway worktree, never the game): they read only,
                               the town's HASH must be the one of the same tree without them
  trace_waits.py sum LOG...    the tables out of the logs
Rows: HC WAIT once a day for every open company site, HC DONE / HC GONE when it ends, HC DEAL for every line of
construction.line_up (pid:front:miss:h0:cash:units), HC BROKE for every company that closes, HC CREW every hour for every site with its own crew (hands, work done, work its goods
allow), HC HOME for a crew sent home for want of goods, HC MATCH for every day's hiring by class (out of work, places, hired,
hired by building sites). `sum` ends with HC BACK (goods there -> first work) and HC PEOPLE (what became of those sent home)."""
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
        ("\t\t\tvar add: int = w * CREW_H_PER_DAY * 1000 / DE.HOURS_PER_DAY\n", "\t\t\tvar add: int = w * CREW_H_PER_DAY * 1000 / DE.HOURS_PER_DAY\n"
         "\t\t\tprint(\"HC CREW h=%d pid=%d fid=%d w=%d crew=%d before=%d cap=%d bp=%d\" % [h, int(p.pid), own - DE.ACC_FIRM, w, int(p.crew), before, cap_mh, _mat_frac(p)])\n"),
    ], ROW)
    put(tree + "/sim/econ/labor.gd", [
        ("\thh.emp_c[c] = mini(emp, hh.lf_c[c])\n\tvac_c[c] = vsum - hires\n", "\thh.emp_c[c] = mini(emp, hh.lf_c[c])\n\tvac_c[c] = vsum - hires\n"
         "\tvar tw := 0\n\tfor a in range(DE.ACC_FIRM, n_acct):\n\t\ttw += got[a] if e.firms.status_of(a - DE.ACC_FIRM) == DE.FS_BUILDING else 0\n"
         "\tprint(\"HC MATCH h=%d c=%d pool=%d places=%d hired=%d sites=%d lf=%d\" % [e.h, c, pool, vsum, hires, tw, hh.lf_c[c]])\n"),
    ])
    home = "\t\t_post_crew(e, fid, 0, false, DE.Cause.SHORTAGE)\n"
    if home in open(tree + "/sim/econ/firms.gd", encoding="utf-8", newline="").read():     # (a tree before the rule sends nobody home)
        put(tree + "/sim/econ/firms.gd", [(home, "\t\tprint(\"HC HOME h=%d fid=%d pid=%d n0=%d n1=%d n2=%d\" % [e.h, fid, proj[fid], e.labor.workers_at(acct, 0), e.labor.workers_at(acct, 1), e.labor.workers_at(acct, 2)])\n" + home)])
    put(tree + "/sim/econ/firms.gd", [
        ("func _bankrupt(e, fid: int, cause: int, gone := false) -> void:\n", "func _bankrupt(e, fid: int, cause: int, gone := false) -> void:\n"
         "\tprint(\"HC BROKE h=%d fid=%d si=%d cause=%d st=%d proj=%d cash=%d loan=%d distress=%d age_d=%d pay_d=%d int_d=%d\" % [e.h, fid, kind[fid], cause, status[fid], proj[fid], e.ledger.bal(DE.ACC_FIRM + fid), e.ledger.loan(DE.ACC_FIRM + fid), distress_d[fid], age_d[fid], pay_d[fid], int_d[fid]])\n"),
    ])


def num(d):
    return {k: int(v) if re.fullmatch(r"-?\d+", v) else v for k, v in d.items()}


def crews(logs):
    """HC BACK: from the hour a waiting site has work again (goods came) to its first hour with hands. HC PEOPLE: the hiring
    draws from all who are out of work alike, so of n sent home n x hired / out of work find a place that day."""
    every, tot, bares = [], Counter(), []
    for t, log in enumerate(logs):
        st, ends, cohorts, c, ev = {}, {}, [], Counter(), []
        for l in open(log, encoding="utf-8", errors="replace"):
            m = re.match(r"HC (CREW|HOME|MATCH|DONE|GONE) ", l)
            if not m:
                continue
            what, d = m.group(1), num(dict(re.findall(r"(\w+)=(\S*)", l)))
            if what == "CREW":
                s = st.setdefault(d["pid"], {"wait": False, "home": False, "ev": None, "had": False})
                if d["w"] > 0:
                    s["had"] = True
                bare = d["cap"] > d["before"] and d["w"] == 0 and s["had"]
                if bare:
                    s["bare"] = s.get("bare", 0) + 1
                elif s.get("bare", 0):
                    bares.append((s.pop("bare"), t, d["pid"], "back"))
                if d["cap"] <= d["before"]:
                    s["wait"] = True
                elif s["wait"]:
                    s["wait"] = False
                    s["ev"] = {"t": t, "pid": d["pid"], "h": d["h"], "home": s["home"], "back": -1, "half": -1, "w": 0, "crew": d["crew"], "full": d["bp"] >= 10000}
                    ev.append(s["ev"])
                    s["home"] = False
                x = s["ev"]
                if x and d["cap"] > d["before"]:
                    if x["back"] < 0 and d["w"] > 0:
                        x["back"], x["w"] = d["h"] - x["h"], d["w"]
                    if x["half"] < 0 and d["w"] * 2 >= d["crew"]:
                        x["half"] = d["h"] - x["h"]
                    if d["w"] == 0:
                        c["work, no hands, goods came %s" % ("after going home" if x["home"] else "with the crew kept")] += 1
                elif d["cap"] > d["before"] and d["w"] == 0:
                    c["work, no hands, %s" % ("lost them" if s["had"] else "first hiring")] += 1
                c["crew hours paid with nothing to do"] += d["w"] if d["cap"] <= d["before"] else 0
            elif what == "HOME":
                n = [d["n0"], d["n1"], d["n2"]]
                if sum(n) > 0:
                    if d["pid"] in st:
                        st[d["pid"]]["home"] = True
                    c["times sent home"] += 1
                    c["sent home"] += sum(n)
                    c["jobless hours x1000"] += sum(n) * (23 - d["h"] % 24) * 1000
                    cohorts += [[k, float(n[k]), 0, n[k]] for k in range(3) if n[k]]
            elif what == "MATCH":
                c["out of work after the hiring"] += d["pool"] - d["hired"]
                c["work force"] += d["lf"]
                for x in cohorts:
                    if x[0] == d["c"] and x[1] > 0.01:
                        took = x[1] * d["hired"] / max(1, d["pool"])
                        c["taken by a site x1000"] += int(1000 * took * d["sites"] / max(1, d["hired"]))
                        c["taken x1000"] += int(1000 * took)
                        if x[2] == 0:
                            c["taken the first day x1000"] += int(1000 * took)
                        x[1] -= took
                        x[2] += 1
                        c["jobless hours x1000"] += int(24000 * x[1])
            else:
                ends[d["pid"]] = (what, d["h"])
                if st.get(d["pid"], {}).get("bare", 0):
                    bares.append((st[d["pid"]].pop("bare"), t, d["pid"], what))
        bares += [(s["bare"], t, pid, "OPEN") for pid, s in st.items() if s.get("bare", 0)]
        for x in ev:
            x["end"] = ends.get(x["pid"], ("OPEN", 0))[0]
        every += ev
        tot.update(c)
        back(["town=%d" % t], ev, c)
    back(["ALL"], every, tot)
    # Every spell, not only the first return: work and goods there, nobody at it, on a site that had hands before.
    long = sorted((b for b in bares if b[0] > 48), reverse=True)
    print("HC HANDS work there but nobody at it, sites that had hands before: spells=%d hours=%d over 48h=%d: %s" % (
        len(bares), sum(b[0] for b in bares), len(long), " ".join("town=%d/pid=%d/%dh/%s" % (b[1], b[2], b[0], b[3]) for b in long[:12])))
    for x in sorted(every, key=lambda x: (x["back"] >= 0, -x["back"]))[:12]:
        print("HC BACK1 town=%d pid=%d goods_h=%d went_home=%s all_goods=%s back_after=%dh with=%d/%d half_after=%dh site=%s" % (x["t"], x["pid"], x["h"], x["home"], x["full"], x["back"], x["w"], x["crew"], x["half"], x["end"]))


def back(tag, ev, c):
    for home in (True, False):
        e = [x for x in ev if x["home"] == home]
        b = sorted(x["back"] for x in e if x["back"] >= 0)
        print("HC BACK %s %s: goods came=%d back: median=%s max=%s hours, over 24h=%d over 48h=%d never=%d | never by end: %s" % (tag[0], "crew had gone home" if home else "crew had stayed", len(e),
              b[len(b) // 2] if b else "-", b[-1] if b else "-", sum(x > 24 for x in b), sum(x > 48 for x in b), len(e) - len(b), dict(Counter(x["end"] for x in e if x["back"] < 0))))
    n = max(1, c["sent home"])
    print("HC PEOPLE %s sent home=%d in %d times | jobless days each=%.2f | found work the first day=%.0f%% ever=%.0f%% (at a building site %.0f%%) | town: out of work=%.2f%% | crew days paid with nothing to do=%d | hours with %s" % (
        tag[0], c["sent home"], c["times sent home"], c["jobless hours x1000"] / 24000 / n, c["taken the first day x1000"] / 10 / n, c["taken x1000"] / 10 / n,
        100 * c["taken by a site x1000"] / max(1, c["taken x1000"]), 100 * c["out of work after the hiring"] / max(1, c["work force"]), c["crew hours paid with nothing to do"] // 24,
        {k: v for k, v in sorted(c.items()) if k.startswith("work, no")}))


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
        crews(sys.argv[2:])
