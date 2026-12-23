#!/usr/bin/env python3
"""The friends server for hours, as it will be used (lane server-soak, 2026-12-23). One script for Linux and Windows.
tools/qa/cloud_server_life.sh installs Godot and starts it. One real server (`-- --server <id>`; on Windows through the
host kit tools/host/colony-host.ps1, as on the mini PC) and six scripted friends (tools/qa/server_life.gd):
  p0 the admin; turns the sun and the weather on, declares the war, times a save every 5 minutes
  p1 leaves and returns at random times, closing properly        p2 the same, but its game is killed
  p3 its line goes dead for 25 s, or is cut, at random times      p4 a slow line (150 ms + 0..60 ms each way, 60 KB/s)
  p5 plays the first sixth, stays away for days, comes back at 55%
p1 and p2 join at the same moment (first join, and again at 30% and 70%). At 50% everybody leaves for a while.
The server: Stop Server at 20% and 80%, killed hard at 40% and 90%, the computer restarted at 60% (all of it killed).
Judged: the same hash on every machine at every checkpoint; no reload nobody asked for; every friend keeps the colony it
had; what a stop loses (Stop Server: nothing; a kill: at most the 180 s between saves); errors in any log.
Prints a table per game day and one last line, SERVER LIFE OK|BAD. Invite codes are taken out of everything it keeps.
python3 tools/qa/server_life.py --godot <exe> --minutes 10 [--seed 1] [--out out/life] [--speed 3]
python3 tools/qa/server_life.py --judge out/life          (the tables again, from the kept files)
"""
import argparse, asyncio, csv, json, os, random, re, shutil, subprocess, sys, threading, time
from collections import defaultdict

WIN = os.name == "nt"
PORT = 41791
AUTOSAVE = 180
CODE = re.compile(r"\b[A-Z0-9]{4}-[A-Z0-9]{4}\b")
ERRORS = re.compile(r"SCRIPT ERROR|Parse Error|Compile Error|Error calling method|Program crashed|CrashHandler|^ERROR:", re.M)


class Relay(threading.Thread):
    """One friend's line: a TCP relay with a delay, a speed, a cut (reset) and a dead time (nothing gets through)."""

    def __init__(self, port, delay=0.0, jitter=0.0, rate=0):
        super().__init__(daemon=True)
        self.port, self.delay, self.jitter, self.rate = port, delay, jitter, rate
        self.dead_until = 0.0
        self.writers = set()
        self.loop = asyncio.new_event_loop()

    def run(self):
        asyncio.set_event_loop(self.loop)
        self.loop.run_until_complete(asyncio.start_server(self.client, "127.0.0.1", self.port))
        self.loop.run_forever()

    async def client(self, r, w):
        try:
            r2, w2 = await asyncio.open_connection("127.0.0.1", PORT)
        except OSError:
            w.transport.abort()
            return
        self.writers |= {w, w2}
        await asyncio.gather(self.pipe(r, w2), self.pipe(r2, w))
        self.writers -= {w, w2}

    async def pipe(self, r, w):
        q = asyncio.Queue(maxsize=256)

        async def send():
            last = 0.0
            while True:
                due, data = await q.get()
                if data is None:
                    break
                last = max(last, due)
                await asyncio.sleep(max(0.0, last - time.monotonic()))
                while time.monotonic() < self.dead_until:
                    await asyncio.sleep(0.1)
                w.write(data)
                await w.drain()
                if self.rate:
                    await asyncio.sleep(len(data) / self.rate)

        task = asyncio.ensure_future(send())
        try:
            while True:
                data = await r.read(16384)
                await q.put((time.monotonic() + self.delay + random.random() * self.jitter, data or None))
                if not data:
                    break
            await task
        except (OSError, asyncio.CancelledError):
            task.cancel()
        try:
            w.close()
        except OSError:
            pass

    def cut(self):
        self.loop.call_soon_threadsafe(lambda: [w.transport.abort() for w in list(self.writers)])

    def dead(self, seconds):
        self.dead_until = time.monotonic() + seconds


def user_dir():
    if WIN:
        return os.path.join(os.environ["APPDATA"], "Godot", "app_userdata", "Project Colony")
    return os.path.expanduser("~/.local/share/godot/app_userdata/Project Colony")


def tree_bytes(d):
    total = 0
    for base, _, files in os.walk(d):
        for f in files:
            try:
                total += os.path.getsize(os.path.join(base, f))
            except OSError:
                pass
    return total


def read(path):
    try:
        with open(path, encoding="utf-8", errors="replace") as f:
            return f.read()
    except OSError:
        return ""


class Server:
    """The server and what keeps it running: the kit on Windows, the same rules in here on Linux."""

    def __init__(self, life):
        self.life = life
        self.dir = os.path.join(life.world, "")
        self.kit = None
        self.p = None
        self.up = False
        self.wanted = False
        self.pid = 0
        self.log = ""
        self.again = 0.0
        if WIN:
            self.kitdir = os.path.abspath("hostkit")
            shutil.copytree("tools/host", self.kitdir)
            shutil.copy(life.a.godot, "ProjectColony.exe")
            self.logs = os.path.join(self.kitdir, "logs")
        else:
            self.logs = os.path.abspath("../life_logs")
        os.makedirs(self.logs, exist_ok=True)

    def ps(self, *args):
        return ["powershell.exe", "-NoProfile", "-ExecutionPolicy", "Bypass", "-File",
                os.path.join(self.kitdir, "colony-host.ps1"), *args]

    def start(self):
        self.wanted = True
        self.seen = set(self.server_logs())
        if WIN:
            self.kit = subprocess.Popen(self.ps("-Unattended", "-Exe", os.path.abspath("ProjectColony.exe"), "-World", self.life.id,
                                                "-Port", str(PORT)), stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        else:
            name = os.path.join(self.logs, time.strftime("server-%Y-%m-%d_%H-%M-%S"))
            with open(name + ".log", "wb") as out, open(name + ".err.log", "wb") as err:
                self.p = subprocess.Popen([self.life.a.godot, "--headless", "--path", ".", "--", "--server", self.life.id,
                                           "--port=%d" % PORT], stdout=out, stderr=err)

    def server_logs(self):
        return sorted(f for f in os.listdir(self.logs) if f.startswith("server-") and not f.endswith(".err.log"))

    def poll(self):
        """Every turn of the main loop: has it come up, has it gone, does it have to be started again."""
        import psutil
        if not self.up:
            new = [f for f in self.server_logs() if f not in self.seen]
            if new and "COLONY SERVER READY" in read(os.path.join(self.logs, new[-1])):
                self.log = new[-1]
                self.seen |= set(new)
                self.pid = int(json.loads(read(os.path.join(self.dir, "colony.lock")))["pid"])
                self.up = True
                self.life.learn_code()
                self.life.event("server up", self.log)
            elif not WIN and self.wanted and self.p and self.p.poll() is not None and time.time() >= self.again:
                self.life.event("server exit", str(self.p.returncode))
                self.again = time.time() + 5
                self.start()
        elif not psutil.pid_exists(self.pid):
            self.up = False
            self.life.event("server gone", "asked" if not self.wanted or self.life.killed else "NOBODY ASKED")
            self.life.killed = False
            if not WIN and self.wanted:
                self.p.wait()
                self.again = time.time() + 5
                self.p = None
                threading.Timer(5, lambda: self.wanted and self.start()).start()

    def stop(self):
        self.wanted = False
        if WIN:
            r = subprocess.run(self.ps("-Stop"), stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=120)
            return r.returncode
        open(os.path.join(self.dir, "server.stop"), "w").close()
        try:
            return self.p.wait(60)
        except subprocess.TimeoutExpired:
            return -99

    def kill(self, everything):
        """Hard: no goodbye, no save. everything = the computer goes down: what keeps the server running dies too."""
        import psutil
        if everything:
            self.wanted = False
            if self.kit:
                self.kit.kill()
        self.life.killed = True
        try:
            psutil.Process(self.pid).kill()
        except psutil.NoSuchProcess:
            pass
        if self.p:
            self.p.wait()


class Friend:
    def __init__(self, life, i):
        self.life, self.i = life, i
        self.p = None
        self.runs = 0
        self.next = 0.0
        slow = dict(delay=0.15, jitter=0.06, rate=60000) if i == 4 else {}
        self.line = Relay(PORT + 10 + i, **slow) if i else None
        if self.line:
            self.line.start()

    def on(self):
        return self.p is not None and self.p.poll() is None

    def join(self):
        if self.on():
            return
        L = self.life
        self.runs += 1
        self.ctl = os.path.join(L.raw, "ctl-p%d-%d" % (self.i, self.runs))
        args = [L.a.godot, "--headless", "--path", ".", "-s", "tools/qa/server_life.gd", "--", "--role=p%d" % self.i,
                "--port=%d" % (self.line.port if self.line else PORT), "--t0=%.3f" % L.t0, "--ctl=" + self.ctl, "--speed=%d" % L.a.speed]
        if self.i:   # (profile 1 is the server's own key = p0, so p1 starts at 2)
            args += ["--profile=%d" % (self.i + 1), "--code=" + L.code]
        else:
            args += ["--war_at=%d" % (L.len * 0.15), "--army_at=%d" % (L.len * 0.35 if self.runs == 1 else -1)]
        if L.len < 1800:
            args += ["--order_s=35", "--save_s=60"]
        with open(os.path.join(L.raw, "p%d-%02d.log" % (self.i, self.runs)), "wb") as f:
            self.p = subprocess.Popen(args, stdout=f, stderr=subprocess.STDOUT)
        L.event("p%d joins" % self.i, "run %d" % self.runs)

    def leave(self, word="leave"):
        if self.on():
            self.life.event("p%d leaves" % self.i, "closes the game" if word == "leave" else word)
            with open(self.ctl, "w") as f:
                f.write(word)

    def die(self):
        if self.on():
            self.life.event("p%d leaves" % self.i, "game killed")
            self.p.kill()
            self.p.wait()


class Life:
    def __init__(self, a):
        self.a = a
        self.len = a.minutes * 60.0
        self.rng = random.Random(a.seed)
        self.raw = os.path.abspath("../life_raw")
        shutil.rmtree(self.raw, ignore_errors=True)
        os.makedirs(self.raw)
        os.makedirs(a.out, exist_ok=True)
        self.code = ""
        self.codes = set()
        self.killed = False
        self.t0 = time.time()
        self.events = open(os.path.join(a.out, "events.csv"), "w", newline="\n")
        self.events.write("t,what,detail\n")
        r = subprocess.run([a.godot, "--headless", "--path", ".", "-s", "tools/server_join_check.gd", "--", "--create=Friends"],
                           stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=300)
        m = re.search(r"^CHECK WORLD (\S+)", r.stdout.decode(errors="replace"), re.M)
        if not m:
            print(r.stdout.decode(errors="replace")[-1500:])
            sys.exit("SERVER LIFE BAD no world")
        self.id = m.group(1)
        self.world = os.path.join(user_dir(), "worlds", self.id)

    def t(self):
        return time.time() - self.t0

    def event(self, what, detail=""):
        self.events.write("%.1f,%s,%s\n" % (self.t(), what, detail))
        self.events.flush()
        print("  %6.0f s  %s  %s" % (self.t(), what, detail), flush=True)

    def learn_code(self):
        try:
            self.code = str(json.loads(read(os.path.join(self.world, "mp.json"))).get("code", ""))
        except ValueError:
            return
        if self.code:
            self.codes.add(self.code)

    def redact(self, text):
        for c in self.codes:
            text = text.replace(c, "XXXX-XXXX")
        return CODE.sub("XXXX-XXXX", text)

    def keep(self):
        """The logs without codes, for the artifact and the judge."""
        d = os.path.join(self.a.out, "logs")
        os.makedirs(d, exist_ok=True)
        for src in (self.raw, self.srv.logs):
            for f in os.listdir(src):
                if f.endswith(".log"):
                    with open(os.path.join(d, f), "w", encoding="utf-8", newline="\n") as o:
                        o.write(self.redact(read(os.path.join(src, f)).replace("\r\n", "\n")))

    def measure(self):
        import psutil
        cpu = rss = 0
        try:
            p = psutil.Process(self.srv.pid) if self.srv.up else None
            if p:
                cpu, rss = sum(p.cpu_times()[:2]), p.memory_info().rss
        except psutil.Error:
            pass
        save = os.path.join(self.world, "world.json")
        try:
            size = os.path.getsize(save)
        except OSError:
            size = 0
        self.metrics.writerow(["%.0f" % self.t(), rss // 1024, "%.1f" % cpu, size, tree_bytes(self.world), tree_bytes(self.srv.logs),
                               len(os.listdir(self.srv.logs)), psutil.virtual_memory().available // 1048576, sum(f.on() for f in self.friends)])
        self.mfile.flush()

    def wait(self, seconds):
        end = time.time() + seconds
        while time.time() < end:
            self.tick()

    def tick(self):
        time.sleep(0.5)
        self.srv.poll()
        if time.time() >= self.next_measure:
            self.next_measure = time.time() + 30
            self.measure()

    def wait_up(self, limit=240):
        end = time.time() + limit
        while not self.srv.up and time.time() < end:
            self.tick()
        return self.srv.up

    def away(self, lo, hi):
        """A random time between two shares of the run, never under 25 s."""
        return self.t() + max(25.0, self.rng.uniform(lo, hi) * self.len)

    def churn(self):
        t = self.t()
        for f in self.friends[1:]:
            if t < f.next or f.i == 5:
                continue
            if not f.on():
                f.join()
                f.next = self.away(0.03, 0.10) if f.i != 4 else self.away(0.12, 0.2)
            elif f.i == 3:
                if self.rng.random() < 0.5:
                    self.event("p3 line", "dead for 25 s")
                    f.line.dead(25)
                else:
                    self.event("p3 line", "cut")
                    f.line.cut()
                f.next = self.away(0.03, 0.09)
            else:
                f.die() if f.i == 2 else f.leave()
                f.next = self.away(0.01, 0.04)

    def twins(self):
        a, b = self.friends[1], self.friends[2]
        a.leave()
        b.die()
        self.wait(15)
        self.event("two at once")
        a.join()
        b.join()
        a.next, b.next = self.away(0.04, 0.09), self.away(0.04, 0.09)

    def empty(self):
        self.event("everybody leaves")
        for f in self.friends:
            f.leave()
        self.wait(min(180, self.len * 0.06))
        for f in self.friends[:5]:
            f.join()
            f.next = self.away(0.04, 0.09)

    def server_stop(self):
        self.event("stop server", "Stop Server.cmd")
        rc = self.srv.stop()
        self.event("stopped", "exit %s" % rc)
        self.wait(8)
        self.srv.start()
        self.wait_up()

    def server_kill(self):
        self.event("kill server", "the server process dies")
        self.srv.kill(False)
        self.wait(2)
        self.wait_up()

    def reboot(self):
        self.event("kill server", "the computer restarts")
        self.srv.kill(True)
        self.wait(35)
        self.srv.start()
        self.wait_up()

    def run(self):
        self.mfile = open(os.path.join(self.a.out, "metrics.csv"), "w", newline="\n")
        self.metrics = csv.writer(self.mfile, lineterminator="\n")
        self.metrics.writerow("t,rss_kb,cpu_s,save_bytes,world_bytes,log_bytes,log_files,free_mb,friends".split(","))
        self.next_measure = 0.0
        self.friends = []
        self.srv = Server(self)
        self.srv.start()
        if not self.wait_up():
            self.keep()
            print("SERVER LIFE BAD the server never came up")
            return
        self.friends = [Friend(self, i) for i in range(6)]
        L = self.len
        self.friends[0].join()
        self.wait(20)
        self.friends[1].join()
        self.friends[2].join()
        self.wait(20)
        for i in (3, 4, 5):
            self.friends[i].join()
            self.wait(5)
        for f in self.friends[1:]:
            f.next = self.away(0.05, 0.12)
        f5 = self.friends[5]
        plan = [(0.17, lambda: f5.leave()), (0.20, self.server_stop), (0.30, self.twins), (0.40, self.server_kill), (0.50, self.empty),
                (0.56, f5.join), (0.60, self.reboot), (0.70, self.twins), (0.80, self.server_stop), (0.90, self.server_kill)]
        keep_at = 1800.0
        while self.t() < L:
            self.tick()
            if plan and self.t() >= plan[0][0] * L:
                plan.pop(0)[1]()
            self.churn()
            if self.t() >= keep_at:
                keep_at += 1800
                self.keep()
        for f in self.friends:
            f.leave("end")
        self.wait(10)
        for f in self.friends:
            if f.on():
                f.p.kill()
        self.event("stop server", "the end")
        self.event("stopped", "exit %s" % self.srv.stop())
        self.measure()
        self.events.close()
        self.mfile.close()
        self.keep()


KV = re.compile(r"(\w+)=('[^']*'|\S+)")


def kv(line):
    return {k: v.strip("'") for k, v in KV.findall(line)}


def med(v):
    v = sorted(v)
    return v[len(v) // 2] if v else 0


def judge(out):
    ev = [(float(t), w, d) for t, w, d in (l.rstrip("\n").split(",", 2) for l in open(os.path.join(out, "events.csv")).readlines()[1:])]
    ups = [t for t, w, _ in ev if w == "server up"]
    bad = []
    cps, wins, saves, joins, facts, done = [], [], [], [], [], []
    colony = defaultdict(set)
    reloads = 0
    errors = defaultdict(int)
    d = os.path.join(out, "logs")
    for f in sorted(os.listdir(d)):
        text = read(os.path.join(d, f))
        for m in ERRORS.finditer(text):
            line = text[m.start():text.find("\n", m.start())]
            errors[(re.sub(r"[-\d].*", "", f), line[:150])] += 1
        for l in text.splitlines():
            if not l.startswith("LIFE "):
                continue
            k = kv(l)
            if l.startswith("LIFE cp"):
                cps.append((float(k["t"]), int(k["tick"]), k["turn"], k["h"], f))
            elif l.startswith("LIFE win"):
                wins.append(k)
            elif l.startswith("LIFE save"):
                saves.append(k)
            elif l.startswith("LIFE done"):
                done.append((f, k))
            elif l.startswith("LIFE ev"):
                facts.append((float(k["t"]), k["role"], l.split(" t=%s " % k["t"], 1)[1], f))
                if " attached first=false" in l:
                    reloads += 1   # somebody else joined: every machine loads the world again, as designed
                elif " attached " in l:
                    joins.append((float(k["t"]), k["role"], int(k["join_ms"]), int(k["tick"])))
                    colony[k["role"]].add(k["pid"])
    cps.sort()
    facts.sort()
    epoch = lambda t: sum(u <= t for u in ups)
    # 1. the same world everywhere
    by = defaultdict(set)
    count = defaultdict(int)
    for t, tick, turn, h, _ in cps:
        by[(epoch(t), turn, tick)].add(h)
        count[(epoch(t), turn, tick)] += 1
    split = [k for k, v in by.items() if len(v) > 1]
    compared = sum(1 for v in count.values() if v > 1)
    if split:
        bad.append("%d checkpoints with different hashes, first %s" % (len(split), split[0]))
    if not compared:
        bad.append("no hash was compared")
    # 2. ends and reloads nobody asked for
    asked = [(t, w, d2) for t, w, d2 in ev if w in ("kill server", "stop server", "p3 line")]
    odd = []
    for t, role, what, f in facts:
        if what.startswith(("DESYNC", "RESYNCED")):
            bad.append("%s at %.0f s: %s" % (role, t, what[:160]))
        if what.startswith("ended"):
            near = [w for a, w, _ in asked if -2 <= t - a <= (45 if w == "p3 line" else 90) and (w != "p3 line" or role == "p3")]
            if not near:
                odd.append((t, role, what[:140]))
    if odd:
        bad.append("%d times a friend was sent off and nobody asked" % len(odd))
    for r, c in colony.items():
        if len(c) > 1:
            bad.append("%s had more than one colony: %s" % (r, sorted(c)))
    for i in range(6):
        if not colony["p%d" % i]:
            bad.append("p%d never got in" % i)
        for j in range(i):
            if colony["p%d" % i] & colony["p%d" % j]:
                bad.append("p%d and p%d have the same colony" % (j, i))
    for t, w, d2 in ev:
        if d2 == "NOBODY ASKED" or w == "server exit":
            bad.append("the server ended by itself at %.0f s (%s)" % (t, d2))
        if w == "stopped" and d2 != "exit 0":
            bad.append("Stop Server at %.0f s: %s" % (t, d2))
    # 3. what each stop lost
    print("\n-- what each stop of the server lost --")
    stops = [(t, w, d2) for t, w, d2 in ev if w in ("kill server", "stop server") and d2 != "the end"]
    lost_max = 0.0
    for t, w, d2 in stops:
        up = next((u for u in ups if u > t), None)
        since = max([u for u in ups if u <= t] or [0.0])   # only this start of the server: the time it was down is not play
        before = [c for c in cps if since <= c[0] <= t + (5 if w == "stop server" else 0)]
        after = sorted(j for j in joins if up and j[0] > up)
        if not up or not before or not after:
            bad.append("the stop at %.0f s: %s" % (t, "the server did not come back" if not up else "nobody came back" if not after
                else "no hash since that start, so what it lost is not known"))
            continue
        first = min(after[:3], key=lambda j: j[3])
        last = max(before[-6:], key=lambda c: c[1])
        older = [c for c in before if c[1] <= first[3]]
        # (ticks first: a checkpoint comes only every few seconds, so the time is good to about 10 s)
        lost = max(0.0, last[0] - (max(older)[0] if older else since)) if last[1] > first[3] else 0.0
        limit = AUTOSAVE + 20 if w == "kill server" else 10
        lost_max = max(lost_max, lost)
        print("  %6.0f s  %-28s back after %3.0f s; last seen tick %d, came back at tick %d: about %.0f s of play lost (limit %d)" % (
            t, d2, up - t, last[1], first[3], lost, limit))
        if lost > limit:
            bad.append("the stop at %.0f s (%s) lost %.0f s" % (t, d2, lost))
    # 4. per game day
    metrics = list(csv.DictReader(open(os.path.join(out, "metrics.csv"))))
    day_at = sorted((float(k["t"]), float(k["day"])) for k in wins)
    first_t = {}
    for t, dy in day_at:
        first_t.setdefault(int(dy), t)
    days = sorted(first_t)
    print("\n-- per game day (medians; join = asking to playing; save = one save timed on the admin's PC; gap = longest stop of the world, seen by p0) --")
    print("day  hours people bld turns/s tick_ms gap_ms  srv_MB cpu%  save_KB save_ms world_MB log_KB  joins join_s")
    step = 1 if len(days) <= 40 else 2
    for i in range(0, len(days), step):
        a = first_t[days[i]]
        b = first_t[days[i + step]] if i + step < len(days) else 1e12
        w = [k for k in wins if a <= float(k["t"]) < b]
        m = [k for k in metrics if a <= float(k["t"]) < b and int(k["rss_kb"])]
        s = [k for k in saves if a <= float(k["t"]) < b]
        j = [x[2] / 1000.0 for x in joins if a <= x[0] < b]
        if not w or not m:
            continue
        cpu = [100 * (float(y["cpu_s"]) - float(x["cpu_s"])) / max(1, float(y["t"]) - float(x["t"])) for x, y in zip(m, m[1:])
               if float(y["cpu_s"]) >= float(x["cpu_s"])]
        row = [days[i], a / 3600, max(int(k["pop"]) for k in w), max(int(k["bld"]) for k in w),
               med([int(k["turns"]) / max(1.0, float(k["secs"])) for k in w]), med([int(k["tick_avg_us"]) / 1000 for k in w]),
               max(int(k["maxgap_ms"]) for k in ([k for k in w if k["role"] == "p0"] or w)), med([int(k["rss_kb"]) // 1024 for k in m]), med(cpu), int(m[-1]["save_bytes"]) // 1024,
               med([int(k["ms"]) + int(k["parse_ms"]) for k in s]), int(m[-1]["world_bytes"]) / 1048576, int(m[-1]["log_bytes"]) // 1024,
               len(j), max(j) if j else 0]
        print("%3d %6.2f %6d %3d %7.1f %7.1f %6d %7d %4.0f %8d %7d %8.1f %6d %6d %6.1f" % tuple(row))
    # 5. the rest
    print("\n-- friends sent off that nobody asked for: %d %s; world loaded again because somebody joined: %d --" % (
        len(odd), dict(sorted((r, sum(o[1] == r for o in odd)) for r in {o[1] for o in odd})), reloads))
    for o in odd[:12]:
        print("  %.0f s %s %s" % o)
    print("\n-- what they did --")
    last = {}
    for k in wins:
        last[k["role"]] = k
    for r in sorted(last):
        mine = [k for k in wins if k["role"] == r]
        tot = {}
        for key in ("laws", "letters", "offers", "accepts", "refused"):
            top = 0
            prev = 0
            for k in mine:
                v = int(k[key])
                top += v - prev if v >= prev else v
                prev = v
            tot[key] = top
        print("  %s colony %s joins %d %s" % (r, "/".join(sorted(colony[r])), sum(j[1] == r for j in joins), tot))
    seen = defaultdict(int)
    for t, role, what, f in facts:
        if what.startswith(("sky", "raid", "war", "no war", "militia")):
            print("  %.0f s %s %s" % (t, role, what[:150])) if seen["x"] < 25 else None
            seen["x"] += 1
        elif not what.startswith(("start", "join", "attached", "ended")):
            seen[re.sub(r"\d+", "N", what)[:110]] += 1
    seen.pop("x", None)
    for w, c in sorted(seen.items(), key=lambda x: -x[1])[:15]:
        print("  %5d  %s" % (c, w))
    print("\n-- error lines --")
    for (f, l), c in sorted(errors.items(), key=lambda x: -x[1])[:20]:
        print("  %5d  %s: %s" % (c, f, l))
    if errors:
        bad.append("%d error lines" % sum(errors.values()))
    lines = defaultdict(int)
    for f in sorted(os.listdir(d)):
        if f.startswith("server-") and not f.endswith(".err.log"):
            for l in read(os.path.join(d, f)).splitlines():
                lines[re.sub(r"\d+(\.\d+)?", "N", l)[:170]] += 1
    print("\n-- the server's own log, line kinds --")
    for l, c in sorted(lines.items(), key=lambda x: -x[1])[:60]:
        print("  %5d  %s" % (c, l))
    ticks = max([c[1] for c in cps] or [0])
    print("\nSERVER LIFE %s %shours=%.2f days=%.1f joins=%d compared=%d split=%d server_starts=%d lost_max_s=%.0f odd_ends=%d errors=%d" % (
        "BAD" if bad else "OK", ("[" + "; ".join(bad[:6]) + "] ") if bad else "", ev[-1][0] / 3600, ticks / 18000.0, len(joins), compared,
        len(split), len(ups), lost_max, len(odd), sum(errors.values())))
    return not bad


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--godot")
    ap.add_argument("--minutes", type=float, default=10)
    ap.add_argument("--seed", type=int, default=1)
    ap.add_argument("--speed", type=int, default=3)
    ap.add_argument("--out", default="out/life")
    ap.add_argument("--judge")
    a = ap.parse_args()
    if not a.judge:
        a.godot = os.path.abspath(a.godot)
        Life(a).run()
    sys.exit(0 if judge(a.judge or a.out) else 1)
