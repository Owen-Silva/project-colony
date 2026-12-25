#!/usr/bin/env python3
"""The judge of tools/qa/cloud_server_reopen.sh.
  mp <before> <after>    two mp.json files: "players=<n> players_same=yes|no banned=<n> banned_same=yes|no code_same=yes|no"
                         (only counts and yes / no: no code and no key is ever printed)
  kill <pid> <file>      waits for <file> (a save being written), freezes the process, looks again, kills it (-9): "kill=mid_save"
  judge <folder>         the logs of the three phases; last line "SERVER REOPEN OK ..." or "SERVER REOPEN BAD <why; why>"
"""
import json, os, re, signal, sys, time

DAY = 18000            # sim/defs.gd DAY_TICKS
SLACK = 1800           # a tenth of a day: the clock may have run this far between a load and a friend's first look
AUTOSAVE = 180 * 90 + SLACK   # ticks in one autosave time (180 s) at speed 3 (90 a second): the most a kill may cost
ERRORS = re.compile(r"SCRIPT ERROR|Parse Error|Error calling method")


def yes(b):
    return "yes" if b else "no"


def mp(a, b):
    x, y = (json.load(open(f, encoding="utf-8")) for f in (a, b))
    print("players=%d players_same=%s banned=%d banned_same=%s code_same=%s" % (
        len(y["players"]), yes(x["players"] == y["players"]), len(y["banned"]),
        yes(sorted(x["banned"]) == sorted(y["banned"])), yes(x["code"] == y["code"] and y["code"] != "")))


def kill(pid, path):
    while True:
        os.kill(pid, 0)
        if os.path.exists(path):
            os.kill(pid, signal.SIGSTOP)
            time.sleep(0.05)
            if os.path.exists(path):
                size = os.path.getsize(path)
                os.kill(pid, signal.SIGKILL)
                print("kill=mid_save tmp_bytes=%d world_json=%s" % (
                    size, yes(os.path.exists(os.path.join(os.path.dirname(path), "world.json")))))
                return
            os.kill(pid, signal.SIGCONT)
        time.sleep(0.0005)


def read(path):
    try:
        return open(path, encoding="utf-8", errors="replace").read().replace("\r", "")
    except OSError:
        return ""


def states(text, at):
    out = []
    for m in re.finditer(r"^REOPEN at=%s role=(\S+) pid=(-?\d+) tick=(\d+) day=(\d+) players=(\d+) bld=(\d+) list=(.*)$" % at, text, re.M):
        out.append({"role": m[1], "pid": int(m[2]), "tick": int(m[3]), "day": int(m[4]), "players": int(m[5]),
                    "bld": set(x for x in m[7].split(",") if x)})
    return out


def judge(d):
    bad, notes = [], []

    def need(ok, why):
        if not ok:
            bad.append(why)

    log = {n[:-4]: read(os.path.join(d, n)) for n in sorted(os.listdir(d)) if n.endswith(".log")}
    job = log.get("job", "")
    cps_all = 0
    for ph, roles in (("A", "p0 p1 p2 p3"), ("B", "p0 p1 p2"), ("C", "p0 p1 p2 p4")):
        cp = {}
        for r in roles.split():
            t = log.get("%s-%s" % (r, ph), "")
            need(states(t, "attach"), "%s %s never came in" % (ph, r))
            mine = [int(x) for x in re.findall(r"\bdesyncs=(\d+)", t)]
            need(mine and max(mine) == 0 and "DESYNC" not in t and "RESYNCED" not in t, "%s %s desync or no count" % (ph, r))
            for u, tick, h in re.findall(r"^SOAK cp u=(\d+) tick=(\d+) h=(-?\d+)", t, re.M):
                cp.setdefault((int(u), int(tick)), {})[r] = h
        shared = [v for v in cp.values() if len(v) > 1]
        cps_all += len(shared)
        need(len(shared) >= 20, "%s only %d checkpoints to compare" % (ph, len(shared)))
        need(all(len(set(v.values())) == 1 for v in shared), "%s the friends' hashes differ" % ph)
    for n, t in log.items():
        if ERRORS.search(t):
            bad.append("script error in %s.log" % n)

    disk = {}
    for ph in "ABC":
        s = states(log.get("disk-" + ph, ""), "disk")
        need(s, "%s the saved world does not load" % ph)
        disk[ph] = s[0] if s else None

    def ended(ph):   # the last thing the friends had
        s = [x for r in ("p0", "p1", "p2") for x in states(log.get("%s-%s" % (r, ph), ""), "ended")]
        return max(s, key=lambda x: x["tick"]) if s else None

    def came_in(ph):   # the first of them to be in again
        s = [x for r in ("p0", "p1", "p2") for x in states(log.get("%s-%s" % (r, ph), ""), "attach")]
        return min(s, key=lambda x: x["tick"]) if s else None

    def played(ph):
        a, e = came_in(ph), ended(ph)
        return (e["tick"] - a["tick"]) / DAY if a and e else 0.0

    # a normal stop loses nothing: what the friends had is what is on disk
    for ph in "AC":
        e, k = ended(ph), disk[ph]
        need(e, "%s nobody saw the server stop" % ph)
        if e and k:
            gap = k["tick"] - e["tick"]
            need(0 <= gap <= SLACK, "%s stop: disk is %d ticks from the friends' last" % (ph, gap))
            need(e["bld"] <= k["bld"], "%s stop: %d buildings not saved" % (ph, len(e["bld"] - k["bld"])))
    # a kill costs at most the time since the last save
    lost = -1
    e, k = ended("B"), disk["B"]
    need(e, "B nobody saw the server go")
    if e and k:
        lost = e["tick"] - k["tick"]
        need(-SLACK <= lost <= AUTOSAVE, "B kill cost %d ticks" % lost)
    # and what is on disk is what they come back to
    back = {}
    for ph, nxt in (("A", "B"), ("B", "C")):
        k, a = disk[ph], came_in(nxt)
        if k and a:
            back[nxt] = a
            need(0 <= a["tick"] - k["tick"] <= SLACK, "%s opened at tick %d, saved at %d" % (nxt, a["tick"], k["tick"]))
            need(a["players"] == k["players"], "%s has %d colonies, saved %d" % (nxt, a["players"], k["players"]))
            need(k["bld"] <= a["bld"], "%s: %d buildings gone" % (nxt, len(k["bld"] - a["bld"])))
            need(len(a["bld"] - k["bld"]) <= 3, "%s: %d buildings nobody built" % (nxt, len(a["bld"] - k["bld"])))
    pids = {}
    for ph in "ABC":
        for r in ("p0", "p1", "p2"):
            for x in states(log.get("%s-%s" % (r, ph), ""), "attach"):
                pids.setdefault(r, set()).add(x["pid"])
    need(len(pids) == 3 and all(len(v) == 1 for v in pids.values()) and len(set(min(v) for v in pids.values())) == 3,
         "a friend came back to another colony")
    built = {}
    if disk["A"]:
        first = {}
        for r in ("p1", "p2"):
            s = states(log.get(r + "-A", ""), "attach")
            if s and r in pids:
                pre = "%d:" % s[0]["pid"]
                first[r] = sum(1 for b in s[0]["bld"] if b.startswith(pre))
                built[r] = sum(1 for b in disk["A"]["bld"] if b.startswith(pre)) - first[r]
    need(len(built) == 2 and min(built.values()) >= 1, "the two friends built nothing (%s)" % built)
    for ph in "BC":
        need(played(ph) >= 1.0, "%s played on only %.2f days" % (ph, played(ph)))

    # the job's own lines
    for ph in "AC":
        need("phase %s server exit=0" % ph in job, "%s the server did not close by itself" % ph)
    need("new_code_after_ban=yes" in job, "the ban made no new code")
    for ph in "BC":
        m = re.search(r"phase %s code_kept=(\S+) players=(\d+) players_same=(\S+) banned=(\d+) banned_same=(\S+) code_same=(\S+)" % ph, job)
        need(m and m[1] == m[3] == m[5] == m[6] == "yes" and m[4] == "1", "%s code, players or ban not kept" % ph)
    need("kill=mid_save" in job, "the kill was not in the middle of a save")
    p3 = log.get("p3-B", "")
    need("You can't join this world" in p3 and not states(p3, "attach"), "the banned one was not refused")
    note = re.search(r"^REOPEN note (.*)$", log.get("disk-B", ""), re.M)
    print("REOPEN after the kill: %s" % (note[1] if note else "no answer"))
    for ph in "ABC":
        if disk[ph]:
            print("REOPEN disk %s day=%.2f colonies=%d buildings=%d" % (
                ph, disk[ph]["tick"] / DAY, disk[ph]["players"], len(disk[ph]["bld"])))
    notes = "days_B=%.2f days_C=%.2f built=%s lost_by_kill=%d ticks checkpoints=%d" % (
        played("B"), played("C"), "/".join(str(built.get(r, "?")) for r in ("p1", "p2")), lost, cps_all)
    if bad:
        print("SERVER REOPEN BAD %s (%s)" % ("; ".join(bad), notes))
        return 1
    print("SERVER REOPEN OK desyncs=0 same day, buildings, colonies, ban and code after a stop and after a kill (%s)" % notes)
    return 0


if __name__ == "__main__":
    what = sys.argv[1]
    if what == "mp":
        mp(sys.argv[2], sys.argv[3])
    elif what == "kill":
        kill(int(sys.argv[2]), sys.argv[3])
    else:
        sys.exit(judge(sys.argv[2]))
