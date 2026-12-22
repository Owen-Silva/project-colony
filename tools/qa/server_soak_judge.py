#!/usr/bin/env python3
"""Judge for tools/qa/cloud_server_soak.sh (lane fs-soak). Reads soak_out/ and prints the drift tables, writes
soak_out/clients.csv, and ends with exactly one line:
  SOAK OK ...   or   SOAK BAD <why; why> ...   (exit 1)
usage: server_soak_judge.py <out> <E seconds> <final server exit> <server starts>"""
import csv, glob, os, re, statistics, sys

out, E, srv_exit, nsrv = sys.argv[1], int(sys.argv[2]), int(sys.argv[3]), int(sys.argv[4])
fails, warns = [], []

def read(p):
    try:
        return open(p, errors="replace").read().replace("\r", "")
    except OSError:
        return ""

clogs = sorted(glob.glob(os.path.join(out, "p*-*.log")))
slogs = sorted(glob.glob(os.path.join(out, "server-*.log")), key=lambda p: int(re.search(r"-(\d+)\.log$", p).group(1)))
CT = {p: read(p) for p in clogs}
ST = {p: read(p) for p in slogs}

# --- hashes: every checkpoint (turn, tick) every friend logged ---
seen = {}
for p, t in CT.items():
    for m in re.finditer(r"^SOAK cp u=(\d+) tick=(\d+) h=(-?\d+)", t, re.M):
        seen.setdefault((int(m.group(1)), int(m.group(2))), {}).setdefault(m.group(3), []).append(os.path.basename(p))
multi = {k: v for k, v in seen.items() if sum(len(x) for x in v.values()) >= 2}
diff = sorted(k for k, v in multi.items() if len(v) > 1)
print("SOAK hashes: %d checkpoints logged, %d seen by 2+ friends, %d different" % (len(seen), len(multi), len(diff)))
if diff:
    k = diff[0]
    fails.append("hash differs at turn %d tick %d (%s)" % (k[0], k[1], "; ".join("%s:%s" % (h, ",".join(w)) for h, w in multi[k].items())))
if len(multi) < 20:
    fails.append("only %d checkpoints compared" % len(multi))

# --- desyncs and errors ---
desync = sum(len(re.findall(r"^SOAK ev .* (DESYNC|RESYNCED) ", t, re.M)) for t in CT.values())
desync += sum(len(re.findall(r"DESYNC|RESYNC", t)) for t in ST.values())
if desync:
    fails.append("%d desync lines" % desync)
ERR = r"SCRIPT ERROR|Parse Error|Compile Error|Program crashed|CrashHandler"
errs = {os.path.basename(p): len(re.findall(ERR, t)) for p, t in list(CT.items()) + list(ST.items())}
nerr = sum(errs.values())
if nerr:
    fails.append("%d script errors (%s)" % (nerr, ", ".join("%s %d" % kv for kv in errs.items() if kv[1])))

# --- every friend process attached at least once ---
att = {}
for p, t in CT.items():
    a = re.findall(r"^SOAK ev role=(\w+) t=([\d.]+) attached first=\w+ pid=(-?\d+) admin=\w+ turn=(\d+) tick=(\d+) players=(\d+)", t, re.M)
    att[os.path.basename(p)] = a
    if not a:
        fails.append("%s never attached" % os.path.basename(p))
joins_t = sorted(float(x[1]) for a in att.values() for x in a)
late = att.get("p4-1.log", [])
late_day = int(late[0][4]) / 18000.0 if late else -1
print("SOAK joins: %d attaches; late joiner p4 first attached at t=%s day=%.2f" % (len(joins_t), late[0][1] if late else "-", late_day))
if not late:
    fails.append("late joiner p4 never attached")

# --- the servers: one READY each, the last one stopped by the admin, saved, exit 0 ---
for p, t in ST.items():
    if len(re.findall(r"^COLONY SERVER READY ", t, re.M)) != 1:
        fails.append("%s: wanted one READY line" % os.path.basename(p))
last = ST[slogs[-1]] if slogs else ""
if srv_exit != 0:
    fails.append("final server exit %d" % srv_exit)
if "COLONY SERVER STOPPED" not in last or "stopping, world saved" not in last:
    fails.append("the final server never logged STOPPED + world saved")
if nsrv < 2:
    fails.append("no restart happened (%d server starts)" % nsrv)
timeouts = sum(t.count("timed out") for t in ST.values())

# --- windows: turn gaps and tick time ---
WIN = re.compile(r"^SOAK win role=(\w+) t=(\d+) turn=(\d+) tick=(\d+) day=([\d.]+) players=(\d+) online=(\d+) turns=(\d+) "
                 r"maxgap_ms=(\d+) tick_avg_us=(\d+) tick_max_us=(\d+) desyncs=(\d+) mem_mb=([\d.]+) objs=(\d+) pop=(\d+) bld=(\d+)(?: army=(\d+)/(\d+))?", re.M)
rows = []
for p, t in CT.items():
    for m in WIN.finditer(t):
        rows.append([os.path.basename(p)] + list(m.groups()))
cols = ["log", "role", "t", "turn", "tick", "day", "players", "online", "turns", "maxgap_ms", "tick_avg_us", "tick_max_us",
        "desyncs", "mem_mb", "objs", "pop", "bld", "army_mine", "army_all"]
with open(os.path.join(out, "clients.csv"), "w", newline="") as f:
    w = csv.writer(f); w.writerow(cols); w.writerows(rows)
# The window line lost a field once and nothing matched: the soak then printed turns=0, gap 0 and tick "-" and no check
# on them could fail. A line this script cannot read is a failure of the reading, never a zero.
n_win = sum(len(re.findall(r"^SOAK win ", t, re.M)) for t in CT.values())
if n_win == 0 or len(rows) < n_win * 0.98:
    fails.append("turn and tick readings missing: %d of %d SOAK win lines could be read" % (len(rows), n_win))
ev = [(int(r.split(",", 1)[0]), r.split(",", 1)[1]) for r in read(os.path.join(out, "events.csv")).splitlines()[1:] if "," in r]
restart_t = [t for t, e in ev if re.match(r"server \d+ exited", e)]
frozen_t = [t for t, e in ev if "SIGSTOP" in e]     # p3's own frozen window is not a server stall
def near(t, pts, before, after):
    return any(p - before <= t <= p + after for p in pts)
gap_join = gap_steady = gap_restart = gap_freeze = 0
worst = None
for r in rows:
    t, g = int(r[2]), int(r[9])
    if r[1] == "p3" and near(t, frozen_t, 0, 150):
        continue
    if near(t, frozen_t, 0, 75):     # the others wait for the frozen player until the host times it out (KICK_AFTER_MS 20 s)
        gap_freeze = max(gap_freeze, g)
    elif near(t, restart_t, 0, 120):
        gap_restart = max(gap_restart, g)
    elif near(t, joins_t, 0, 45):
        gap_join = max(gap_join, g)
    else:
        if g > gap_steady:
            worst = (r[0], t)
        gap_steady = max(gap_steady, g)
print("SOAK stalls (longest gap between turns, ms): around joins %d, around the restart %d, while p3 was frozen %d, steady %d (worst at %s)" % (
    gap_join, gap_restart, gap_freeze, gap_steady, worst))
if gap_freeze > 25000:
    fails.append("a frozen player stalled the others %d ms (the 20 s time-out did not fire)" % gap_freeze)
if gap_steady > 20000 or gap_join > 20000:
    fails.append("a turn stall over 20 s (join %d, steady %d ms)" % (gap_join, gap_steady))
elif gap_join > 5000 or gap_steady > 5000:
    warns.append("turn stall over 5 s (join %d, steady %d ms)" % (gap_join, gap_steady))

def drift(vals):
    vals = [v for v in vals if v is not None]
    if len(vals) < 8:
        return None
    q = max(2, len(vals) // 5)
    return statistics.median(vals[:q]), statistics.median(vals[-q:])
p0 = [r for r in rows if r[1] == "p0" and int(r[8]) >= 30]
tk = drift([int(r[10]) for r in p0])
mm = drift([float(r[13]) for r in p0])
ob = drift([int(r[14]) for r in p0])
pp = drift([int(r[15]) for r in p0])
bd = drift([int(r[16]) for r in p0])
tr = drift([int(r[8]) for r in p0])
days = max((float(r[5]) for r in rows), default=0)
turns = max((int(r[3]) for r in rows), default=0)
def fmt(d, f="%.0f"):
    return "-" if d is None else (f % d[0]) + "->" + (f % d[1])
print("SOAK p0 drift (first fifth -> last fifth, medians): tick_avg_us %s, godot_static_mb %s, objects %s, pop %s, buildings %s, turns/window %s" % (
    fmt(tk), fmt(mm, "%.1f"), fmt(ob), fmt(pp), fmt(bd), fmt(tr)))
if tk and tk[1] > 2 * max(tk[0], 200):
    warns.append("p0 tick time doubled (%s us)" % fmt(tk))
if mm and mm[1] > 1.5 * mm[0]:
    warns.append("p0 Godot static memory +50%% (%s MB)" % fmt(mm, "%.1f"))

# --- RSS and save size ---
met = [r for r in csv.DictReader(open(os.path.join(out, "metrics.csv")))]
by = {}
for r in met:
    by.setdefault((r["proc"], r["pid"]), []).append((int(r["t"]), int(r["rss_kb"]), int(r["cpu_ticks"])))
srv_rss = []
for (proc, pid), v in sorted(by.items(), key=lambda kv: kv[1][0][0]):
    if proc != "srv" or len(v) < 4:
        continue
    a = [x for x in v if x[0] >= v[0][0] + 60] or v
    mid = a[len(a) // 2]
    cpu = (a[-1][2] - a[0][2]) / max(1, a[-1][0] - a[0][0])   # ticks/s (100 = one core)
    srv_rss.append((pid, a[0][1] // 1024, mid[1] // 1024, a[-1][1] // 1024, a[-1][0] - a[0][0], cpu))
    print("SOAK server pid %s: rss %d -> %d -> %d MB over %d s; cpu %.0f%% of a core" % srv_rss[-1])
    if a[-1][1] > 1.3 * mid[1] and a[-1][0] - a[0][0] > 600:
        warns.append("server pid %s rss +%d%% over its second half" % (pid, 100 * (a[-1][1] - mid[1]) // max(1, mid[1])))
cl = []
for (proc, pid), v in by.items():
    if proc != "srv" and len(v) >= 4:
        cl.append((proc, pid, v[0][1] // 1024, v[-1][1] // 1024, v[-1][0] - v[0][0]))
for c in sorted(cl):
    print("SOAK client %s pid %s: rss %d -> %d MB over %d s" % c)
p0rss = max((c for c in cl if c[0] == "p0"), key=lambda c: c[4], default=None)
sv = [r for r in csv.DictReader(open(os.path.join(out, "saves.csv"))) if int(r["save_bytes"] or 0) > 0]
save0 = int(sv[0]["save_bytes"]) // 1024 if sv else 0
save1 = int(sv[-1]["save_bytes"]) // 1024 if sv else 0
print("SOAK save folder: %d KB -> %d KB (%s files at the end)" % (save0, save1, sv[-1]["files"] if sv else "?"))

# --- features exercised ---
allev = "\n".join(CT.values())
letters = len(re.findall(r" letter n=\d+", allev))
outposts = len(re.findall(r" outpost try=\d+ placed", allev))
out_why = re.findall(r" outpost try=\d+ not placed: (.*)$", allev, re.M)
army = len(re.findall(r" army engage squads=", allev))
spawned = re.findall(r" army spawned for (\d+) colonies", allev)
print("SOAK features: letters %d, outposts placed %d (refusals: %s), army spawned %s, engage orders %d, server time-outs %d" % (
    letters, outposts, "; ".join(sorted(set(out_why)))[:200] or "-", spawned or "-", army, timeouts))
p0army = [int(r[18]) for r in rows if r[1] == "p0" and r[18] is not None]
if p0army:
    print("SOAK army units in the world (p0 view): first %d, most %d, last %d" % (p0army[0], max(p0army), p0army[-1]))
line = "min=%d turns=%d days=%.1f servers=%d attaches=%d cps=%d hash_diff=%d desync=%d errors=%d gap_ms=join:%d/restart:%d/freeze:%d/steady:%d srv_rss_mb=%s p0_rss_mb=%s save_kb=%d->%d tick_us=%s letters=%d outposts=%d engage=%d" % (
    E // 60, turns, days, nsrv, len(joins_t), len(multi), len(diff), desync, nerr, gap_join, gap_restart, gap_freeze, gap_steady,
    ",".join("%d->%d" % (s[1], s[3]) for s in srv_rss) or "-", "%d->%d" % (p0rss[2], p0rss[3]) if p0rss else "-",
    save0, save1, fmt(tk), letters, outposts, army)
# --- lane navy-n12: ships, planes, freight, PvP (only when a client ran the navy driver) ---
if " NAVY " in allev:
    cnt_last = {}
    for m in re.finditer(r" NAVY cnt role=(\w+) proc=(\d+) t=\d+ (.*)$", allev, re.M):
        cnt_last[(m.group(1), m.group(2))] = dict(kv.split("=", 1) for kv in m.group(3).split() if "=" in kv)
    tot = {}
    for d in cnt_last.values():
        for k, v in d.items():
            try:
                tot[k] = tot.get(k, 0) + int(v)
            except ValueError:
                pass
    def ok_sent(tag):
        return max(0, tot.get("sent." + tag, 0) - tot.get("refused." + tag, 0))
    nav = {}
    nav["ships_recruited"] = tot.get("ships_recruited", 0)
    nav["ship_orders"] = ok_sent("ship:sail") + ok_sent("ship:home") + ok_sent("front:sail")
    nav["boards"] = ok_sent("ship:board")
    nav["unloads"] = ok_sent("ship:unload")
    nav["freight_trips_boat"] = tot.get("freight_boat", 0)
    nav["freight_trips_air"] = tot.get("freight_air", 0)
    nav["planes_recruited"] = tot.get("planes_recruited", 0)
    for op in ["go", "scout", "patrol", "strike", "home", "base"]:
        nav["sorties_" + op] = ok_sent("air:" + op)
    nav["refuels"] = tot.get("refuels", 0)
    nav["casualties_p0"] = tot.get("casualties_p0", 0)
    nav["casualties_p1"] = tot.get("casualties_p1", 0)
    nav["planes_shot_down"] = tot.get("planes_shot_down", 0)
    nav["ships_lost_or_hit"] = tot.get("ships_sunk", 0) + tot.get("ships_hit", 0)
    # a friend (p1) left with planes airborne / ships at sea and attached again
    MV = re.compile(r"^SOAK ev role=(\w+) t=([\d.]+) NAVY (leave|attach|ended) role=\w+ t=[\d.]+ tick=(\d+) ships=(\d+) at_sea=(\d+) planes=(\d+) airborne=(\d+) based=(\d+)", re.M)
    mv = sorted((float(m.group(2)), m.group(1), m.group(3), int(m.group(6)), int(m.group(8))) for m in MV.finditer(allev))
    rj_fly = rj_sea = 0
    for t, r, what, sea, air in mv:
        if what != "leave" or r != "p1":
            continue
        back = [x for x in mv if x[1] == r and x[2] == "attach" and x[0] > t]
        if back:
            rj_fly = max(rj_fly, 1 if air > 0 else 0)
            rj_sea = max(rj_sea, 1 if sea > 0 else 0)
    nav["rejoin_while_flying"] = rj_fly
    nav["rejoin_while_at_sea"] = rj_sea
    # the restart: p0's dump when the server stopped vs its first dump after attaching to the next server
    DUMP = re.compile(r"^SOAK ev role=p0 t=([\d.]+) NAVY dump role=p0 tag=(\w+) tick=(\d+) n=(\d+) rows=(\S*)", re.M)
    dumps = sorted((float(m.group(1)), m.group(2), int(m.group(3)), m.group(5)) for m in DUMP.finditer(allev))
    def parse_rows(s):
        out_rows = []
        for r in s.split(";"):
            f = r.split(":")
            if len(f) == 9:
                out_rows.append({"u": int(f[0]), "k": f[1], "fac": int(f[2]), "x": int(f[3]), "y": int(f[4]), "fuel": int(f[5]),
                                 "hp": int(f[6]), "st": int(f[7]), "vwp": int(f[8])})
        return out_rows
    same = 0
    rs_notes = []
    for i, d in enumerate(dumps):
        if d[1] != "ended":
            continue
        nxt = [x for x in dumps[i + 1:] if x[1] == "attach"]
        if not nxt:
            continue
        pre, post = parse_rows(d[3]), parse_rows(nxt[0][3])
        dt = abs(nxt[0][2] - d[2])
        tol = 3 * 256 + dt * 64          # sub-tile units: 3 tiles plus a generous move per tick between the two dumps
        moving = [r for r in pre if r["st"] == 2]
        used, matched, lost = set(), 0, []
        for r in pre:
            best = None
            for j, q in enumerate(post):
                if j in used or q["k"] != r["k"] or q["fac"] != r["fac"]:
                    continue
                dd = max(abs(q["x"] - r["x"]), abs(q["y"] - r["y"]))
                if dd <= tol and abs(q["fuel"] - r["fuel"]) <= 2 + dt and q["hp"] <= r["hp"] + 0 and (best is None or dd < best[1]):
                    best = (j, dd)
            if best is None:
                lost.append("%s/%d@%d,%d" % (r["k"], r["fac"], r["x"] // 256, r["y"] // 256))
            else:
                used.add(best[0]); matched += 1
        exact = dt == 0 and sorted((r["k"], r["fac"], r["x"], r["y"], r["fuel"], r["hp"], r["st"]) for r in pre) == \
            sorted((r["k"], r["fac"], r["x"], r["y"], r["fuel"], r["hp"], r["st"]) for r in post)
        rs_notes.append("pre tick %d rows %d (moving %d) -> post tick %d rows %d: matched %d%s%s" % (
            d[2], len(pre), len(moving), nxt[0][2], len(post), matched, " EXACT" if exact else "",
            (" lost " + ",".join(lost[:6])) if lost else ""))
        if moving and not lost and len(post) == len(pre):
            same = 1
    nav["restart_mid_flight_same"] = same
    print("NAVY restart: " + ("; ".join(rs_notes) if rs_notes else "no ended/attach dump pair from p0"))
    # why PvP did or did not bite: the per-window pvp lines (p0)
    pv = re.findall(r" NAVY (pvp t=\d+ tick=\d+ .*)$", allev, re.M)
    for x in pv[:: max(1, len(pv) // 6)][:8]:
        print("NAVY " + x[:200])
    for k in sorted(tot):
        if k.startswith("refused.") and tot[k] > 0:
            print("NAVY refused %s=%d of sent %d" % (k[8:], tot[k], tot.get("sent." + k[8:], 0)))
    reasons = sorted(set(re.findall(r" NAVY ev role=\w+ refused (\S+): (.*)$", allev, re.M)))
    for tg, why in reasons[:20]:
        print("NAVY why %s: %s" % (tg, why[:160]))
    # tick time per window (p0)
    p0tk = [(int(r[2]), int(r[10])) for r in rows if r[1] == "p0"]
    print("NAVY tick_avg_us p0 per window (t:us): %s" % (
        " ".join("%d:%d" % x for x in p0tk[:: max(1, len(p0tk) // 30)]) or "-"))
    zero = [k for k, v in nav.items() if v <= 0]
    nline = " ".join("%s=%d" % (k, v) for k, v in nav.items())
    if zero:
        fails.append("NAVY counters at 0: " + ",".join(zero))
        print("NAVY SOAK BAD zero=%s | %s" % (",".join(zero), nline))
    else:
        print("NAVY SOAK OK " + nline)

if warns:
    print("SOAK WARN " + "; ".join(warns))
if fails:
    print("SOAK BAD " + "; ".join(fails)[:600] + " | " + line)
    sys.exit(1)
print("SOAK OK " + line)
