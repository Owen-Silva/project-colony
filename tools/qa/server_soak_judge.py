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
                 r"maxgap_ms=(\d+) tick_avg_us=(\d+) tick_max_us=(\d+) desyncs=(\d+) mem_mb=([\d.]+) objs=(\d+) pop=(\d+) bld=(\d+) sleeping=(\w+)(?: army=(\d+)/(\d+))?", re.M)
rows = []
for p, t in CT.items():
    for m in WIN.finditer(t):
        rows.append([os.path.basename(p)] + list(m.groups()))
cols = ["log", "role", "t", "turn", "tick", "day", "players", "online", "turns", "maxgap_ms", "tick_avg_us", "tick_max_us",
        "desyncs", "mem_mb", "objs", "pop", "bld", "sleeping", "army_mine", "army_all"]
with open(os.path.join(out, "clients.csv"), "w", newline="") as f:
    w = csv.writer(f); w.writerow(cols); w.writerows(rows)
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
sleeps = len(re.findall(r"^SOAK ev role=p0 .* sleeping=true", allev, re.M))
votes = len(re.findall(r" sleep vote day=", allev))
letters = len(re.findall(r" letter n=\d+", allev))
outposts = len(re.findall(r" outpost try=\d+ placed", allev))
out_why = re.findall(r" outpost try=\d+ not placed: (.*)$", allev, re.M)
army = len(re.findall(r" army engage squads=", allev))
spawned = re.findall(r" army spawned for (\d+) colonies", allev)
print("SOAK features: nights slept %d (votes %d), letters %d, outposts placed %d (refusals: %s), army spawned %s, engage orders %d, server time-outs %d" % (
    sleeps, votes, letters, outposts, "; ".join(sorted(set(out_why)))[:200] or "-", spawned or "-", army, timeouts))
p0army = [int(r[19]) for r in rows if r[1] == "p0" and r[19] is not None]
if p0army:
    print("SOAK army units in the world (p0 view): first %d, most %d, last %d" % (p0army[0], max(p0army), p0army[-1]))
if sleeps == 0:
    warns.append("no night was slept through")
line = "min=%d turns=%d days=%.1f servers=%d attaches=%d cps=%d hash_diff=%d desync=%d errors=%d gap_ms=join:%d/restart:%d/freeze:%d/steady:%d srv_rss_mb=%s p0_rss_mb=%s save_kb=%d->%d tick_us=%s sleeps=%d letters=%d outposts=%d engage=%d" % (
    E // 60, turns, days, nsrv, len(joins_t), len(multi), len(diff), desync, nerr, gap_join, gap_restart, gap_freeze, gap_steady,
    ",".join("%d->%d" % (s[1], s[3]) for s in srv_rss) or "-", "%d->%d" % (p0rss[2], p0rss[3]) if p0rss else "-",
    save0, save1, fmt(tk), sleeps, letters, outposts, army)
if warns:
    print("SOAK WARN " + "; ".join(warns))
if fails:
    print("SOAK BAD " + "; ".join(fails)[:600] + " | " + line)
    sys.exit(1)
print("SOAK OK " + line)
