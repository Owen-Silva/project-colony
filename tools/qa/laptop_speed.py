#!/usr/bin/env python3
"""Measures Project Colony on a real Windows laptop: real sun and live weather off against on (lane speed-kit).

    python laptop_speed.py --exe <ProjectColony.exe> --out <folder> [--minutes 15] [--rehearse] [--force-ram]

Standard library only, Windows only. It starts the released game with its own bench flags (game/bench.gd), one run at a
time, in a 1280x720 window, and compares "off" with "both" (sun + weather) by day, in rain, at dusk, on the map and in a
60-house town. One line per run as it goes (also in <out>/runs.txt), a table at the end (also <out>/result.txt).

Stop it:  put a file named STOP in <out>  (ends within 5 seconds), or Ctrl+C.
Last line: LAPTOP SPEED OK|BAD runs=N script_errors=N minutes=M    (BAD only = a run is missing or broke)

What it promises: the game gets its own empty user folder under <out>; no sound; the update check goes to a dead local
address and Discord status is off; only the process started here is ended, through its own handle; the machine is kept
awake only while this runs. With --rehearse it does 3 short runs.
"""
import argparse
import ctypes
import json
import os
import re
import shutil
import signal
import subprocess
import sys
import time
from ctypes import wintypes as wt

# Programs that must not run next to the test (lower case). A name that ends in * matches the start of a name.
BLOCKED = [
	"projectcolony.exe", "godot*",
	"valorant.exe", "valorant-win64-shipping.exe", "league of legends.exe", "cs2.exe", "csgo.exe",
	"fortniteclient-win64-shipping.exe", "robloxplayerbeta.exe", "minecraft.windows.exe", "javaw.exe",
	"rocketleague.exe", "r5apex.exe", "r5apex_dx12.exe", "overwatch.exe", "gta5.exe", "rdr2.exe", "eldenring.exe",
	"cod.exe", "destiny2.exe", "rainbowsix.exe", "nhl*", "fc25.exe", "fc26.exe", "genshinimpact.exe",
	"terraria.exe", "stardew valley.exe", "factorio.exe", "among us.exe",
]
MIN_FREE_GB = 2.0
MIN_DISK_GB = 1.0
HARD_EXTRA_MIN = 2.0          # hard stop = --minutes + this
FPS60_MS = 16.6               # "holds 60": middle frame at or under this
LOW_WORSE_MAX = 15.0          # percent the 1% low may be worse with both on
WARMUP_S = 2                  # game/bench.gd WARMUP: part of --bench=N, not measured
MEASURE_MAX, MEASURE_MIN = 18, 10
DEAD_URL = "http://127.0.0.1:9/"

SCEN = {
	"day": ["--bench-local=day", "--bench-sky=clear", "--bench-stay"],
	"rain": ["--bench-local=day", "--bench-sky=rain", "--bench-stay"],
	"dusk": ["--bench-local=dusk", "--bench-sky=clear", "--bench-stay"],
	"map": ["--bench-local=day", "--bench-sky=clear", "--bench-mapopen"],
	"town": ["--bench-downtown=60", "--bench-local=day", "--bench-sky=clear"],
	"fogsnow": ["--bench-local=day", "--bench-sky=fogsnow", "--bench-stay"],
}
CFG = {"off": [], "sun": ["--bench-sun"], "wx": ["--bench-wx"], "both": ["--bench-sun", "--bench-wx"]}
REQUIRED = ["day", "rain", "dusk", "map", "town"]
ERR_RE = re.compile(r"SCRIPT ERROR|Parse Error|Error calling method")

# Cloud checks only: a comma list of pretend facts (battery, lowram, locked, locked_mid). Printed loudly when set.
FAKE = set(x for x in os.environ.get("LAPTOP_SPEED_FAKE", "").split(",") if x)

k32 = ctypes.WinDLL("kernel32", use_last_error=True)
u32 = ctypes.WinDLL("user32", use_last_error=True)
iph = ctypes.WinDLL("iphlpapi", use_last_error=True)


# ---------------------------------------------------------------- Windows facts (no child programs)

class MEMSTAT(ctypes.Structure):
	_fields_ = [("len", wt.DWORD), ("load", wt.DWORD)] + [(n, ctypes.c_ulonglong) for n in (
		"total", "avail", "tpage", "apage", "tvirt", "avirt", "aext")]


class POWER(ctypes.Structure):
	_fields_ = [("ac", ctypes.c_ubyte), ("flag", ctypes.c_ubyte), ("pct", ctypes.c_ubyte), ("saver", ctypes.c_ubyte),
		("life", wt.DWORD), ("full", wt.DWORD)]


class PROCENTRY(ctypes.Structure):
	_fields_ = [("size", wt.DWORD), ("usage", wt.DWORD), ("pid", wt.DWORD), ("heap", ctypes.c_size_t),
		("module", wt.DWORD), ("threads", wt.DWORD), ("ppid", wt.DWORD), ("pri", ctypes.c_long),
		("flags", wt.DWORD), ("name", ctypes.c_wchar * 260)]


class THROTTLE(ctypes.Structure):
	_fields_ = [("version", wt.ULONG), ("control", wt.ULONG), ("state", wt.ULONG)]


k32.CreateToolhelp32Snapshot.restype = wt.HANDLE
k32.CreateToolhelp32Snapshot.argtypes = [wt.DWORD, wt.DWORD]
k32.Process32FirstW.argtypes = k32.Process32NextW.argtypes = [wt.HANDLE, ctypes.POINTER(PROCENTRY)]
k32.CloseHandle.argtypes = [wt.HANDLE]
k32.SetThreadExecutionState.restype = wt.DWORD
k32.SetThreadExecutionState.argtypes = [wt.DWORD]
k32.SetProcessInformation.argtypes = [wt.HANDLE, ctypes.c_int, ctypes.c_void_p, wt.DWORD]
u32.OpenInputDesktop.restype = wt.HANDLE
u32.OpenInputDesktop.argtypes = [wt.DWORD, wt.BOOL, wt.DWORD]
u32.CloseDesktop.argtypes = [wt.HANDLE]
u32.GetUserObjectInformationW.argtypes = [wt.HANDLE, ctypes.c_int, ctypes.c_void_p, wt.DWORD, ctypes.POINTER(wt.DWORD)]
u32.IsIconic.argtypes = u32.IsWindowVisible.argtypes = [wt.HWND]
u32.GetWindowThreadProcessId.argtypes = [wt.HWND, ctypes.POINTER(wt.DWORD)]
ENUMPROC = ctypes.WINFUNCTYPE(wt.BOOL, wt.HWND, wt.LPARAM)
u32.EnumWindows.argtypes = [ENUMPROC, wt.LPARAM]
iph.GetExtendedTcpTable.argtypes = [ctypes.c_void_p, ctypes.POINTER(wt.DWORD), wt.BOOL, wt.ULONG, ctypes.c_int, wt.ULONG]


def free_gb():
	if "lowram" in FAKE:
		return 1.2
	m = MEMSTAT()
	m.len = ctypes.sizeof(m)
	k32.GlobalMemoryStatusEx(ctypes.byref(m))
	return m.avail / 2 ** 30


def power():
	"""(on battery?, text)"""
	if "battery" in FAKE:
		return True, "on battery (pretend)"
	p = POWER()
	if not k32.GetSystemPowerStatus(ctypes.byref(p)):
		return False, "power state unknown"
	if p.ac == 0:
		return True, "on battery, %d%% left" % p.pct
	return False, "plugged in" if p.ac == 1 else "power state unknown (no battery reported)"


def _times():
	i, k, u = wt.FILETIME(), wt.FILETIME(), wt.FILETIME()
	k32.GetSystemTimes(ctypes.byref(i), ctypes.byref(k), ctypes.byref(u))
	f = lambda t: (t.dwHighDateTime << 32) | t.dwLowDateTime
	return f(i), f(k) + f(u)            # kernel time holds the idle time


def cpu_since(a):
	b = _times()
	total = b[1] - a[1]
	return 100.0 * (total - (b[0] - a[0])) / total if total > 0 else 0.0


def cpu_now(seconds=2.0):
	a = _times()
	time.sleep(seconds)
	return cpu_since(a)


def processes():
	snap = k32.CreateToolhelp32Snapshot(2, 0)
	out = []
	e = PROCENTRY()
	e.size = ctypes.sizeof(e)
	ok = k32.Process32FirstW(snap, ctypes.byref(e))
	while ok:
		out.append((e.pid, e.name))
		ok = k32.Process32NextW(snap, ctypes.byref(e))
	k32.CloseHandle(snap)
	return out


def blocked_program(own_pid=0):
	for pid, name in processes():
		low = name.lower()
		if pid == own_pid:
			continue
		for b in BLOCKED:
			if low == b or (b.endswith("*") and low.startswith(b[:-1])):
				return "%s (process %d)" % (name, pid)
	return ""


def lock_state():
	"""'open', 'locked' or 'unknown'. The lock screen is another desktop that a normal program cannot open."""
	if "locked" in FAKE:
		return "locked"
	h = u32.OpenInputDesktop(0, False, 0x0001)
	if not h:
		return "locked" if ctypes.get_last_error() == 5 else "unknown"
	buf = ctypes.create_unicode_buffer(256)
	need = wt.DWORD()
	ok = u32.GetUserObjectInformationW(h, 2, buf, ctypes.sizeof(buf), ctypes.byref(need))
	u32.CloseDesktop(h)
	if not ok:
		return "unknown"
	return "open" if buf.value.lower() == "default" else "locked"


def window_of(pid):
	found = []

	def cb(hwnd, _l):
		p = wt.DWORD()
		u32.GetWindowThreadProcessId(hwnd, ctypes.byref(p))
		if p.value == pid and u32.IsWindowVisible(hwnd):
			found.append(hwnd)
			return False
		return True
	u32.EnumWindows(ENUMPROC(cb), 0)
	return found[0] if found else None


def remote_addresses(pid):
	"""Every TCP address outside this machine that `pid` talks to right now."""
	out = set()
	for family, row in ((2, 24), (23, 56)):
		size = wt.DWORD(0)
		iph.GetExtendedTcpTable(None, ctypes.byref(size), False, family, 5, 0)
		buf = ctypes.create_string_buffer(size.value + 4096)
		size = wt.DWORD(len(buf))
		if iph.GetExtendedTcpTable(buf, ctypes.byref(size), False, family, 5, 0) != 0:
			continue
		raw = buf.raw
		for i in range(int.from_bytes(raw[:4], "little")):
			r = raw[4 + i * row:4 + (i + 1) * row]
			if int.from_bytes(r[-4:], "little") != pid:
				continue
			if family == 2:
				a = r[12:16]
				if a != b"\0\0\0\0" and a[0] != 127:
					out.add(".".join(str(x) for x in a))
			else:
				a = r[24:40]
				if a != b"\0" * 16 and a != b"\0" * 15 + b"\1":
					out.add(a.hex())
	return out


ES_ON = 0x80000000 | 0x1 | 0x2        # stay awake, and keep the screen on
ES_OFF = 0x80000000


def file_list(roots):
	"""Names, sizes and times below `roots`. Opens no file."""
	out = {}
	for root in roots:
		for d, _dirs, files in os.walk(root):
			for f in files:
				p = os.path.join(d, f)
				try:
					s = os.stat(p)
					out[p] = (s.st_size, s.st_mtime_ns)
				except OSError:
					out[p] = None
	return out


def real_roots():
	base = os.path.join(os.environ.get("APPDATA", ""), "Godot", "app_userdata")
	try:
		return [os.path.join(base, n) for n in os.listdir(base) if n.lower().startswith("project colony")]
	except OSError:
		return []


# ---------------------------------------------------------------- the kit

class Stop(Exception):
	pass


class Kit:
	def __init__(self, a):
		self.a = a
		self.t0 = time.monotonic()
		self.out = os.path.abspath(a.out)
		self.stop_file = os.path.join(self.out, "STOP")
		stamp = time.strftime("%H%M%S")
		self.logs = os.path.join(self.out, "logs-" + stamp)
		self.user = os.path.join(self.out, "user-" + stamp)
		self.app = os.path.join(self.out, "app-" + stamp)
		self.exe = os.path.join(self.app, "ProjectColony.exe")
		self.child = None
		self.results = []
		self.errors = 0
		self.starts = 0
		self.remote = set()
		self.stopped = ""
		self.lines = []
		self.renderer = ""
		self.overhead = {}

	def say(self, text=""):
		print(text, flush=True)
		self.lines.append(text)
		try:
			with open(os.path.join(self.out, "runs.txt"), "a", encoding="utf-8") as f:
				f.write(text + "\n")
				f.flush()
				os.fsync(f.fileno())
		except OSError:
			pass

	def used(self):
		return time.monotonic() - self.t0

	def soft(self):
		return self.a.minutes * 60.0

	def hard(self):
		return (self.a.minutes + HARD_EXTRA_MIN) * 60.0

	def refuse_reason(self):
		if os.path.exists(self.stop_file):
			return "a file named STOP is in the folder. Delete it to start."
		b = blocked_program()
		if b:
			return "%s is running. Close it first." % b
		on_battery, txt = power()
		if on_battery:
			return "the laptop is %s. Plug it in first." % txt
		if lock_state() == "locked":
			return "the screen is locked. Numbers from a locked screen cannot be trusted. Unlock it first."
		g = free_gb()
		if g < MIN_FREE_GB and not self.a.force_ram:
			return "only %.1f GB of memory is free, it needs %.1f. Close programs, or add --force-ram." % (g, MIN_FREE_GB)
		if shutil.disk_usage(self.out).free / 2 ** 30 < MIN_DISK_GB:
			return "less than %.0f GB of disk space is free." % MIN_DISK_GB
		return ""

	def end_child(self):
		"""Ends only the process started here, through its own handle."""
		p = self.child
		if p is None:
			return
		if p.poll() is None:
			p.kill()
			try:
				p.wait(4)
			except subprocess.TimeoutExpired:
				self.say("WARNING: the game (process %d) did not end within 4 s" % p.pid)
				return
			self.say("ended our own game, process %d" % p.pid)
		self.child = None

	def why_stop(self):
		if os.path.exists(self.stop_file):
			return "the STOP file is there"
		if self.used() > self.hard():
			return "hard stop at %.0f minutes" % (self.hard() / 60)
		return ""

	def start(self, tag, engine, game, limit, watch=True):
		"""One start of the game. Returns {ok, why, text, ...}."""
		log = os.path.join(self.logs, tag + ".log")
		std = os.path.join(self.logs, tag + ".out")
		env = dict(os.environ)
		tmp = os.path.join(self.user, "Temp")
		for sub in ("Roaming", "Local", "Temp"):
			os.makedirs(os.path.join(self.user, sub), exist_ok=True)
		env.update(APPDATA=os.path.join(self.user, "Roaming"), LOCALAPPDATA=os.path.join(self.user, "Local"),
			TEMP=tmp, TMP=tmp)
		env.pop("LAPTOP_SPEED_FAKE", None)
		cmd = [self.exe, "--audio-driver", "Dummy", "--log-file", log] + engine + ["--"] + game + ["--update-url=" + DEAD_URL]
		r = {"ok": False, "why": "", "spoiled": "", "min_free": free_gb()}
		busy = _times()
		began = time.monotonic()
		self.starts += 1
		with open(std, "wb") as f:
			flags = subprocess.CREATE_NO_WINDOW | subprocess.NORMAL_PRIORITY_CLASS
			self.child = subprocess.Popen(cmd, stdout=f, stderr=subprocess.STDOUT, stdin=subprocess.DEVNULL,
				env=env, cwd=self.app, creationflags=flags)
		p = self.child
		t = THROTTLE(1, 1, 0)                # full speed even when another window has the focus
		r["throttle_off"] = bool(k32.SetProcessInformation(int(p._handle), 4, ctypes.byref(t), ctypes.sizeof(t)))
		hwnd = None
		slow = 0.0
		try:
			while p.poll() is None:
				time.sleep(0.25)
				now = time.monotonic()
				why = self.why_stop()
				if why:
					raise Stop(why)
				if now - began > limit:
					r["why"] = "no end after %.0f s" % limit
					self.end_child()
					break
				self.remote |= remote_addresses(p.pid)
				if watch:
					if lock_state() == "locked" or ("locked_mid" in FAKE and now - began > 3):
						r["spoiled"] = "the screen was locked"
					hwnd = hwnd or window_of(p.pid)
					if hwnd and u32.IsIconic(hwnd):
						r["spoiled"] = "the game window was minimised"
				if now - slow > 3.0:
					slow = now
					r["min_free"] = min(r["min_free"], free_gb())
					b = blocked_program(p.pid)
					if b:
						raise Stop("%s was started" % b)
					if power()[0]:
						raise Stop("the laptop went to battery")
		finally:
			self.end_child()
		r["window"] = hwnd is not None
		r["cpu"] = cpu_since(busy)
		r["took"] = time.monotonic() - began
		r["exit"] = p.returncode
		texts = []
		for path in (std, log):
			try:
				with open(path, encoding="utf-8", errors="replace") as f:
					texts.append(f.read())
			except OSError:
				texts.append("")
		r["errors"] = max(len(ERR_RE.findall(x)) for x in texts)     # both hold the same lines: count one of them
		self.errors += r["errors"]
		r["texts"] = texts
		return r

	def bench(self, tag, scen, cfg, seconds, limit):
		game = ["--bench=%d" % (seconds + WARMUP_S), "--seed=77", "--worldgen=2"] + SCEN[scen] + CFG[cfg]
		r = self.start(tag, ["--resolution", "1280x720", "--always-on-top"], game, limit)
		r.update(scen=scen, cfg=cfg, seconds=seconds)
		text = next((x for x in r["texts"] if "BENCH scen:" in x and "BENCH result:" in x), "")
		del r["texts"]
		num = r"=(-?[\d.]+)"
		res = re.search(r"BENCH result: renderer=(.*?) avg_fps" + num + " low1_fps" + num + " worst_frame_ms" + num
			+ " worst_tick_ms" + num, text)
		sc = re.search(r"BENCH scen: sun=(\S+) wx=(\S+) .*?p50_ms" + num + " p90_ms" + num + " mean_ms" + num
			+ " tick_ms" + num + r" frames=(\d+)", text)
		if not res or not sc:
			r["why"] = r["why"] or "no result line (exit %s)" % r["exit"]
			return r
		self.renderer = res.group(1)
		r.update(avg_fps=float(res.group(2)), low1=float(res.group(3)), worst=float(res.group(4)),
			worst_tick=float(res.group(5)), p50=float(sc.group(3)), p90=float(sc.group(4)), mean=float(sc.group(5)),
			tick=float(sc.group(6)), frames=int(sc.group(7)))
		on = lambda s: s.lower() in ("1", "true", "on")
		want = (cfg in ("sun", "both"), cfg in ("wx", "both"))
		if (on(sc.group(1)), on(sc.group(2))) != want:
			r["why"] = "the game says sun=%s wx=%s, asked for %s" % (sc.group(1), sc.group(2), cfg)
			return r
		dw = re.search(r"placed (\d+) of (\d+)", text)
		if scen == "town":
			r["houses"] = "%s of %s" % dw.groups() if dw else "?"
			sp = re.search(r"BENCH spike #1 frame=(\d+) ", text)
			r["first_frame_worst"] = bool(sp and int(sp.group(1)) == 0)
		if r["exit"] != 0:
			r["why"] = "the game ended with code %s" % r["exit"]
		elif r["errors"]:
			r["why"] = "%d script errors" % r["errors"]
		else:
			r["ok"] = not r["spoiled"]
		return r

	def run_line(self, label, r):
		if r["spoiled"]:
			self.say("%s: SPOILED, %s. Its numbers do not count." % (label, r["spoiled"]))
		elif not r["ok"]:
			self.say("%s: BROKE, %s" % (label, r["why"]))
		else:
			extra = ""
			if "houses" in r:
				extra = " | houses " + r["houses"] + (" | worst frame is the first one (town warm-up)" if r["first_frame_worst"] else "")
			self.say("%s: middle %.2f ms (%.0f FPS) | 1%% low %.1f FPS | worst %.1f ms | tick %.2f ms | %d frames in %d s | "
				"CPU %.0f%% | free RAM %.1f GB | took %.0f s%s" % (label, r["p50"], 1000 / max(r["p50"], 0.001), r["low1"],
				r["worst"], r["tick"], r["frames"], r["seconds"], r["cpu"], r["min_free"], r["took"], extra))
		with open(os.path.join(self.logs, "runs.jsonl"), "a", encoding="utf-8") as f:
			f.write(json.dumps(dict(r, label=label)) + "\n")

	def prove_folder(self):
		"""Asks the game which user folder it uses before any real run. A wrong one ends everything."""
		roam = os.path.join(self.user, "Roaming")
		save = os.path.join(roam, "Godot", "app_userdata", "Project Colony")
		os.makedirs(save)
		with open(os.path.join(save, "settings_discord.cfg"), "w", encoding="utf-8") as f:
			f.write("[discord]\n\npresence=false\n")          # ui/settings.gd discord_on(): no Discord status
		r = self.start("folder", ["--headless", "--quit-after", "3"], ["--print-user-dir=1"], 90, watch=False)
		m = next((m for m in (re.search(r"USER DIR: (.+) \(([^)]*)\)", x) for x in r["texts"]) if m), None)
		if not m:
			raise Stop("the game did not say which user folder it uses (exit %s)" % r["exit"])
		got = os.path.normcase(os.path.abspath(m.group(1)))
		if not got.startswith(os.path.normcase(self.user) + os.sep):
			raise Stop("the game uses the wrong user folder: it is not the kit's own")
		self.say("game version %s, its user folder: %s" % (m.group(2), m.group(1)))

	def plan(self):
		if self.a.rehearse:
			for i, (s, c) in enumerate((("day", "off"), ("day", "both"), ("town", "both")), 1):
				r = self.bench("%02d-%s-%s" % (i, s, c), s, c, MEASURE_MIN - WARMUP_S, 240)
				r["round"] = 1
				self.results.append(r)
				self.run_line("run %d/3 %s %s" % (i, s, c), r)
			return
		# One start that does not count: it fills the graphics driver's shader store. The town loads longest.
		w = self.bench("00-warm", "town", "both", MEASURE_MIN - WARMUP_S, 240)
		self.run_line("warm-up, does not count", w)
		est = max(4.0, w["took"] - (MEASURE_MIN - WARMUP_S))
		self.overhead = {s: est for s in SCEN}
		todo = [(1, s, c, True) for s in REQUIRED for c in ("off", "both")]
		todo += [(2, s, c, True) for s in REQUIRED for c in ("both", "off")]
		extra = [(1, "fogsnow", "off"), (1, "fogsnow", "both"), (2, "fogsnow", "both"), (2, "fogsnow", "off")]
		extra += [(1, s, c) for s in ("day", "rain", "town", "dusk", "map") for c in ("sun", "wx")]
		todo += [(n, s, c, False) for n, s, c in extra]
		seconds = MEASURE_MAX
		left_out = []
		retry = []
		i = 0
		while todo:
			rnd, s, c, need = todo.pop(0)
			if not need and retry:            # a required run that broke gets one more try before any extra
				todo.insert(0, (rnd, s, c, need))
				rnd, s, c = retry.pop(0)
				need = True
			i += 1
			if need and c == ("off" if rnd == 1 else "both"):          # both halves of a pair run equally long
				ahead = [x for x in todo if x[3]]
				room = self.soft() - self.used() - self.overhead[s] - sum(self.overhead[x[1]] for x in ahead)
				seconds = int(max(MEASURE_MIN, min(MEASURE_MAX, room / (len(ahead) + 1))))
			if not need:
				seconds = 15
			if self.used() + self.overhead[s] + seconds > self.soft():
				left_out.append("%s %s (round %d)" % (s, c, rnd))
				if need:
					self.results.append({"scen": s, "cfg": c, "round": rnd, "need": True, "ok": False, "spoiled": "", "why": "no time"})
				continue
			tag = "%02d-%s-%s-r%d" % (i, s, c, rnd)
			r = self.bench(tag, s, c, seconds, min(seconds + 150, max(20, self.hard() - self.used())))
			r.update(round=rnd, need=need)
			self.overhead[s] = max(3.0, r["took"] - seconds) * 1.1
			if s != "town" and self.overhead["day"] == est:
				for k in SCEN:
					if k != "town":
						self.overhead[k] = self.overhead[s]
			self.run_line("run %d %s %s round %d" % (i, s, c, rnd), r)
			if need and not r["ok"] and not any(x["scen"] == s and x["cfg"] == c and x["round"] == rnd for x in self.results):
				retry.append((rnd, s, c))
			self.results = [x for x in self.results if not (x["scen"] == s and x["cfg"] == c and x["round"] == rnd)]
			self.results.append(r)
		if left_out:
			self.say("no time left for: " + ", ".join(left_out))

	def joined(self, s, c):
		"""The good runs of one scenario and setting, put together."""
		g = [r for r in self.results if r["scen"] == s and r["cfg"] == c and r["ok"]]
		if not g:
			return None
		mean = lambda k: sum(r[k] for r in g) / len(g)
		return {"n": len(g), "p50": mean("p50"), "low1": mean("low1"), "worst": max(r["worst"] for r in g),
			"tick": mean("tick"), "spread": max(r["p50"] for r in g) - min(r["p50"] for r in g)}

	def table(self):
		self.say()
		self.say("scenario  setting  runs  middle ms   FPS  1% low FPS  worst ms  tick ms  against off")
		offs = []
		for s in SCEN:
			off = self.joined(s, "off")
			for c in CFG:
				j = self.joined(s, c)
				if not j:
					continue
				if c == "off":
					offs.append(j["p50"])
				diff = ""
				if off and c != "off":
					d = j["p50"] - off["p50"]
					diff = "%+.2f ms (%+.0f%%)" % (d, 100 * d / off["p50"])
				self.say("%-9s %-8s %4d  %9.2f  %4.0f  %10.1f  %8.1f  %7.2f  %s" % (s, c, j["n"], j["p50"], 1000 / j["p50"],
					j["low1"], j["worst"], j["tick"], diff))
		self.say()
		for s in SCEN:
			off, both = self.joined(s, "off"), self.joined(s, "both")
			if not off or not both:
				if s in REQUIRED:
					self.say("DECISION %s: no answer, off or both has no good run" % s)
				continue
			worse = 100 * (off["low1"] - both["low1"]) / off["low1"]
			holds_off, holds = off["p50"] <= FPS60_MS, both["p50"] <= FPS60_MS
			good = (holds or not holds_off) and worse <= LOW_WORSE_MAX
			sixty = "holds 60 FPS" if holds else ("does not hold 60 FPS, off does" if holds_off else "does not hold 60 FPS, off does not either")
			self.say("DECISION %s: %s. Both on %s (middle %.2f ms, off %.2f ms); 1%% low %.1f FPS against %.1f, %s. "
				"The two runs differ by %.2f ms (off) and %.2f ms (both)." % (s, "PASS" if good else "FAIL", sixty, both["p50"],
				off["p50"], both["low1"], off["low1"], "%.0f%% worse" % worse if worse > 0 else "%.0f%% better" % -worse,
				off["spread"], both["spread"]))
		if len(offs) >= 3 and all(abs(x - 1000 / 60.0) < 0.15 for x in offs):
			self.say("WARNING: every middle frame is 16.7 ms. Something holds the game at 60, so these numbers hide the real cost.")

	def finish(self):
		if self.a.rehearse:
			good = sum(1 for r in self.results if r["ok"])
			ok = good == 3
		else:
			need = [(s, c, n) for s in REQUIRED for c in ("off", "both") for n in (1, 2)]
			have = {(r["scen"], r["cfg"], r["round"]) for r in self.results if r["ok"]}
			missing = [x for x in need if x not in have]
			good = sum(1 for r in self.results if r["ok"])
			broke = [r for r in self.results if not r["ok"] and not r.get("need")]
			ok = not missing and not broke
			if missing:
				self.say("missing or broken: " + ", ".join("%s %s round %d" % x for x in missing))
			for r in broke:
				self.say("broken extra: %s %s" % (r["scen"], r["cfg"]))
		if self.stopped:
			ok = False
			self.say("stopped early: " + self.stopped)
		ok = ok and self.errors == 0
		self.say("LAPTOP SPEED %s runs=%d script_errors=%d minutes=%.1f" % ("OK" if ok else "BAD", good, self.errors, self.used() / 60))
		with open(os.path.join(self.out, "result.txt"), "w", encoding="utf-8") as f:
			f.write("\n".join(self.lines) + "\n")
		return 0 if ok else 1

	def main(self):
		os.makedirs(self.out, exist_ok=True)
		self.say("Project Colony laptop speed test, %s%s" % (time.strftime("%Y-%m-%d %H:%M"), ", rehearsal" if self.a.rehearse else ""))
		if FAKE:
			self.say("TEST ONLY, pretending: " + ", ".join(sorted(FAKE)))
		if not os.path.isfile(self.a.exe):
			why = "there is no game at --exe"
		else:
			why = self.refuse_reason()
		if why:
			self.say("REFUSED: " + why)
			self.say("LAPTOP SPEED BAD runs=0 script_errors=0 minutes=%.1f" % (self.used() / 60))
			return 2
		before = file_list(real_roots())
		k32.SetThreadExecutionState(ES_ON)
		try:
			os.makedirs(self.logs)
			os.makedirs(self.app)
			shutil.copyfile(self.a.exe, self.exe)      # a copy: the game's updater tidies up next to its own exe
			self.say("before: CPU %.0f%% busy, %.1f GB RAM free, %s, screen %s" % (cpu_now(), free_gb(), power()[1], lock_state()))
			self.say("to stop: put a file named STOP in %s" % self.out)
			self.prove_folder()
			self.plan()
		except Stop as e:
			self.stopped = str(e)
		except KeyboardInterrupt:
			self.stopped = "Ctrl+C"
		except Exception as e:               # still print what was measured
			self.stopped = "the script failed: %s: %s" % (type(e).__name__, e)
		finally:
			self.end_child()
			k32.SetThreadExecutionState(ES_OFF)
			left = k32.SetThreadExecutionState(ES_OFF)
			self.say("keep-awake given back: %s" % ("yes" if left == ES_OFF else "NO (0x%08x)" % left))
			shutil.rmtree(self.app, ignore_errors=True)
		self.say("after: CPU %.0f%% busy, %.1f GB RAM free, %s, screen %s" % (cpu_now(), free_gb(), power()[1], lock_state()))
		after = file_list(real_roots())
		same = before == after
		self.say("the real Project Colony user folder: %d files, %s" % (len(after), "names, sizes and times unchanged" if same else "CHANGED while this ran"))
		self.say("addresses outside this machine the game talked to: %s" % (", ".join(sorted(self.remote)) or "none seen"))
		self.say("drawn by: %s" % (self.renderer or "unknown"))
		self.table()
		return self.finish()


def main():
	ap = argparse.ArgumentParser(description="Project Colony laptop speed test")
	ap.add_argument("--exe", required=True)
	ap.add_argument("--out", required=True)
	ap.add_argument("--minutes", type=float, default=15.0)
	ap.add_argument("--rehearse", action="store_true")
	ap.add_argument("--force-ram", action="store_true")
	a = ap.parse_args()
	a.minutes = min(a.minutes, 15.0)

	def brk(_s, _f):
		raise KeyboardInterrupt
	signal.signal(signal.SIGBREAK, brk)
	return Kit(a).main()


if __name__ == "__main__":
	sys.exit(main())
