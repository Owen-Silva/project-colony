#!/usr/bin/env python3
"""Judge for tools/qa/cloud_server_rehearse.sh (lane srv-rehearse). Reads soak_out/, prints tables by world age and ends
with exactly one line, "REHEARSE OK ..." or "REHEARSE BAD <why; why> ..." (exit 1).
usage: server_rehearse_judge.py <out>"""
import csv, glob, os, re, statistics as st, sys

out = sys.argv[1]
HZ = 100.0          # /proc cpu ticks per second
BUCKET = 10         # days per row
fails = []

def read(p):
    return open(p, errors="replace").read().replace("\r", "")

def rows(name):
    with open(os.path.join(out, name)) as f:
        return list(csv.DictReader(f))

def med(v, d=0.0):
    return st.median(v) if v else d

logs = {}
for p in glob.glob(os.path.join(out, "p?-*-*.log")):
    r, ph, n = re.match(r"(p\d)-(\d+)-(\d+)\.log", os.path.basename(p)).groups()
    logs[(int(ph), r, int(n))] = read(p)
slogs = {os.path.basename(p): read(p) for p in glob.glob(os.path.join(out, "server-*.log"))}
phases = rows("phases.csv")

# --- hashes: every checkpoint any friend logged, compared by (phase, turn, tick) ---
seen = {}
for (ph, r, n), t in logs.items():
    for m in re.finditer(r"^SOAK cp u=(\d+) tick=(\d+) h=(-?\d+)", t, re.M):
        seen.setdefault((ph, int(m[1]), int(m[2])), {}).setdefault(m[3], set()).add(r)
multi = {k: v for k, v in seen.items() if sum(len(x) for x in v.values()) >= 2}
diff = sorted(k for k, v in multi.items() if len(v) > 1)
full = sum(1 for v in multi.values() if max(len(x) for x in v.values()) == 6)
print("REHEARSE hashes: %d checkpoints seen by 2+ friends (%d by all six), %d different" % (len(multi), full, len(diff)))
if diff:
    fails.append("%d checkpoints differ, first %s" % (len(diff), diff[0]))
if len(multi) < 20:
    fails.append("only %d checkpoints compared" % len(multi))
desync = sum(len(re.findall(r"^SOAK ev .* (?:DESYNC|RESYNCED) ", t, re.M)) for t in logs.values())
if desync:
    fails.append("%d desync lines" % desync)
ERR = r"SCRIPT ERROR|Parse Error|Compile Error|Program crashed|CrashHandler"
for name, t in list(slogs.items()) + [("%s-%d-%d" % (k[1], k[0], k[2]), v) for k, v in logs.items()]:
    c = len(re.findall(ERR, t))
    if c:
        fails.append("%s: %d script errors" % (name, c))
        print("  " + next(l for l in t.split("\n") if re.search(ERR, l))[:220])

# --- windows ---
WIN = re.compile(r"^SOAK win role=(\w+) t=(\d+) turn=\d+ tick=\d+ day=([\d.]+) players=(\d+) online=(\d+) turns=(\d+) "
                 r"maxgap_ms=(\d+) tick_avg_us=(\d+) tick_max_us=(\d+) desyncs=\d+ mem_mb=([\d.]+) objs=\d+ pop=(\d+) bld=(\d+)", re.M)
wins = []
for (ph, r, n), t in logs.items():
    for m in WIN.finditer(t):
        wins.append(dict(ph=ph, r=r, n=n, t=int(m[2]), day=float(m[3]), players=int(m[4]), online=int(m[5]), turns=int(m[6]),
                         gap=int(m[7]), avg=int(m[8]) / 1000.0, mx=int(m[9]) / 1000.0, mem=float(m[10]), pop=int(m[11]), bld=int(m[12])))
wins.sort(key=lambda w: w["t"])
own = [w for w in wins if w["r"] == "p0"]

def day_at(t):
    d = 0.0
    for w in own:
        if w["t"] > t + 30:
            break
        d = w["day"]
    return d

# --- joins: launch / first try to in the world ---
joins, pids = [], {}
for (ph, r, n), t in sorted(logs.items()):
    tries = [float(x) for x in re.findall(r"^SOAK ev role=\w+ t=([\d.]+) join try=", t, re.M)]
    att = re.findall(r"^SOAK ev role=\w+ t=([\d.]+) attached first=(\w+) pid=(-?\d+) admin=\w+ turn=\d+ tick=(\d+) players=(\d+)", t, re.M)
    firsts = [a for a in att if a[1] == "true"]
    if not firsts:
        fails.append("phase %d %s run %d never got in" % (ph, r, n))
        for l in re.findall(r"^SOAK ev .* ended why=.*$", t, re.M)[:3]:
            print("  " + l[:200])
        continue
    a = firsts[0]
    start = max([x for x in tries if x <= float(a[0])] or [float(a[0])])
    joins.append((day_at(float(a[0])), ph, r, float(a[0]) - tries[0], float(a[0]) - start, int(a[4])))
    for x in firsts:
        pids.setdefault(r, []).append((ph, int(x[2])))
    lost = re.findall(r"^SOAK ev role=\w+ t=([\d.]+) ended why='(.*)'", t, re.M)
    for tt, why in lost:
        if "stopped" not in why:
            print("REHEARSE lost: phase %d %s t=%s '%s'" % (ph, r, tt, why[:120]))
for r, v in sorted(pids.items()):
    if len({p for _, p in v}) != 1:
        fails.append("%s was not given the same colony each time: %s" % (r, v))
print("REHEARSE colonies: " + " ".join("%s=%s" % (r, "/".join(sorted({str(p) for _, p in v}))) for r, v in sorted(pids.items())) +
      "  (joins: %s)" % " ".join("%s:%d" % (r, len(v)) for r, v in sorted(pids.items())))
if len({p for v in pids.values() for _, p in v}) != 6:
    fails.append("wanted six colonies")

# --- processes ---
met = rows("metrics.csv")
sav = rows("saves.csv")

def cpu_ms_per_s(ph, r, lo, hi):   # CPU ms per wall second between two times
    v, last = [], {}
    for m in met:
        if int(m["phase"]) != ph or m["proc"] != r or not m["cpu_ticks"] or not (lo <= int(m["t"]) <= hi):
            continue
        k = m["pid"]
        if k in last and int(m["t"]) > last[k][0]:
            v.append((int(m["cpu_ticks"]) - last[k][1]) / HZ * 1000 / (int(m["t"]) - last[k][0]))
        last[k] = (int(m["t"]), int(m["cpu_ticks"]))
    return v

def rss(ph, r, lo, hi):
    return [int(m["rss_kb"] or 0) / 1024.0 for m in met if int(m["phase"]) == ph and m["proc"] == r and lo <= int(m["t"]) <= hi]

print("REHEARSE by age (tick = one player's PC per turn, server cpu = share of one core, rss MB):")
print("  phase  days    wall_min  pop  bld  tick_ms med/worst30s/max  gap_ms med/max  srv_cpu%  srv_rss  friend_rss  save_KB folder_KB  join_s med/max (n)  turns/s")
for ph in phases:
    n = int(ph["phase"])
    mine = [w for w in own if w["ph"] == n]
    if not mine:
        fails.append("phase %d: no windows" % n)
        continue
    b = int(mine[0]["day"] // BUCKET)
    while b * BUCKET <= mine[-1]["day"]:
        ww = [w for w in mine if b * BUCKET <= w["day"] < (b + 1) * BUCKET]
        if ww:
            lo, hi = ww[0]["t"] - 30, ww[-1]["t"]
            j = [x[4] for x in joins if x[1] == n and b * BUCKET <= x[0] < (b + 1) * BUCKET]
            sv = [(int(s["world_json"]) / 1024.0, int(s["save_bytes"]) / 1024.0) for s in sav if lo <= int(s["t"]) <= hi] or [(0, 0)]
            others = [w["gap"] for w in wins if w["ph"] == n and lo <= w["t"] <= hi]
            print("  %d %-8s %3d-%-3d %5.0f %6d %4d   %6.2f %6.2f %6.1f   %6d %6d   %5.1f   %6.0f   %6.0f   %6.0f  %6.0f   %5.1f %5.1f (%d)   %.1f" % (
                n, ph["ref"], b * BUCKET, (b + 1) * BUCKET, (hi - lo) / 60.0, ww[-1]["pop"], ww[-1]["bld"], med([w["avg"] for w in ww]),
                max(w["avg"] for w in ww), max(w["mx"] for w in ww), med(others), max(others), med(cpu_ms_per_s(n, "srv", lo, hi)) / 10.0,
                med(rss(n, "srv", lo, hi)), med(rss(n, "p0", lo, hi)), sv[-1][0], sv[-1][1], med(j), max(j or [0]), len(j),
                sum(w["turns"] for w in ww) / max(1.0, hi - lo)))
        b += 1
    if int(ph["server_exit"]) != 0:
        fails.append("phase %d server exit %s" % (n, ph["server_exit"]))
    if int(ph["server_starts"]) != 1:
        fails.append("phase %d: the server started %s times" % (n, ph["server_starts"]))

# --- a phase that opened the last one's save: same colonies, same people and buildings ---
for a, b in zip(phases, phases[1:]):
    x = [w for w in own if w["ph"] == int(a["phase"])]
    y = [w for w in own if w["ph"] == int(b["phase"])]
    if x and y:
        print("REHEARSE carry %s -> %s: day %.2f -> %.2f, players %d -> %d, pop %d -> %d, bld %d -> %d" % (a["ref"], b["ref"],
              x[-1]["day"], y[0]["day"], x[-1]["players"], y[0]["players"], x[-1]["pop"], y[0]["pop"], x[-1]["bld"], y[0]["bld"]))
        if y[0]["day"] < x[-1]["day"] - 0.5 or y[0]["players"] != 6:
            fails.append("the world did not carry over to phase %s" % b["phase"])

# --- who the others waited for (join-4 and later: the server's own summary lines) ---
waits = {}
for t in slogs.values():
    for who, c, ms in re.findall(r"(?:waited for |, )([\w ]+?) (\d+) times?, longest (\d+) ms", t):
        w = waits.setdefault(who, [0, 0]); w[0] += int(c); w[1] = max(w[1], int(ms))
print("REHEARSE waits (server log): " + (", ".join("%s %d times, longest %d ms" % (k, v[0], v[1]) for k, v in sorted(waits.items())) or "none logged"))
big = [w for w in wins if w["gap"] >= 1500]
print("REHEARSE freezes of 1.5 s or more on a friend's PC: %d of %d half-minutes, longest %d ms" % (len(big), len(wins), max([w["gap"] for w in wins] or [0])))

line = "days=%.1f phases=%d joins=%d compared=%d desyncs=%d" % (own[-1]["day"] if own else 0, len(phases), len(joins), len(multi), desync)
print("REHEARSE %s %s" % ("BAD " + "; ".join(fails) + " |" if fails else "OK", line))
sys.exit(1 if fails else 0)
