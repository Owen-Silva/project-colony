"""Cloud proof of tools/qa/laptop_speed.py on a Windows runner (lane speed-kit): every safety rule, then the whole plan.

    python tools/qa/cloud_laptop_speed_win.py <ProjectColony.exe> [quick]      (quick = without the whole 15-minute plan)

Start it through tools/qa/cloud_laptop_speed_win.sh. Never on a laptop somebody uses: it writes marker files into the
Project Colony user folder of the account it runs in. Last line: LAPTOP KIT CLOUD OK|BAD checks=N failed=M
"""
import os
import re
import shutil
import signal
import socket
import struct
import subprocess
import sys
import threading
import time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import laptop_speed as kit  # noqa: E402

KIT = os.path.join(HERE, "laptop_speed.py")
OUT = os.path.abspath("speedout")
FAILED = []
COUNT = 0


def check(name, ok, note=""):
	global COUNT
	COUNT += 1
	if not ok:
		FAILED.append(name)
	print("CHECK %s %s%s" % ("ok  " if ok else "FAIL", name, (" | " + note) if note else ""), flush=True)


def begin(name, exe, extra, fake=""):
	out = os.path.join(OUT, name)
	os.makedirs(out, exist_ok=True)
	env = dict(os.environ, LAPTOP_SPEED_FAKE=fake)
	f = open(os.path.join(out, "screen.txt"), "wb")
	return out, subprocess.Popen([sys.executable, KIT, "--exe", exe, "--out", out] + extra, stdout=f, stderr=subprocess.STDOUT, env=env)


def text_of(out):
	with open(os.path.join(out, "screen.txt"), encoding="utf-8", errors="replace") as f:
		return f.read()


def whole(name, exe, extra, fake="", limit=600):
	out, p = begin(name, exe, extra, fake)
	try:
		code = p.wait(limit)
	except subprocess.TimeoutExpired:
		p.kill()
		code = -99
	t = text_of(out)
	print("----- %s (exit %s)\n%s-----" % (name, code, t), flush=True)
	return out, code, t


def games():
	return [pid for pid, n in kit.processes() if n.lower() == "projectcolony.exe"]


def wait_text(out, needle, limit):
	end = time.time() + limit
	while time.time() < end:
		if needle in text_of(out):
			return True
		time.sleep(0.3)
	return False


def requests():
	r = subprocess.run(["powercfg", "/requests"], capture_output=True, text=True)
	return r.stdout


def pretend(name):
	"""A harmless program with a listed name: Windows' own ping under another file name."""
	d = os.path.abspath("fakeproc")
	os.makedirs(d, exist_ok=True)
	path = os.path.join(d, name)
	shutil.copyfile(os.path.join(os.environ["SystemRoot"], "System32", "PING.EXE"), path)
	return subprocess.Popen([path, "-n", "600", "127.0.0.1"], stdout=subprocess.DEVNULL)


class Listener:
	"""Stands on the dead local address and writes down who asks: the proof that the update check goes there."""
	def __init__(self):
		self.asked = []
		self.sock = socket.create_server(("127.0.0.1", 9))
		threading.Thread(target=self.serve, daemon=True).start()

	def serve(self):
		while True:
			try:
				c, _a = self.sock.accept()
			except OSError:
				return
			try:
				c.settimeout(5)
				self.asked.append(c.recv(4096).decode("latin-1"))
				c.sendall(b"HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n")
			except OSError:
				pass
			c.close()


def run_of(p50, p99, low1, mean, sim, sprites, tick):
	return dict(p50=p50, p99=p99, low1=low1, mean=mean, sim=sim, sprites=sprites, tick=tick)


def check_judge():
	"""The PASS / FAIL / CANNOT TELL rule on made-up pairs, and on the laptop's dusk and map pairs of 2026-12-24."""
	off = run_of(8.0, 16.0, 40.0, 8.0, 0.30, 0.60, 0.30)
	def pair(low, frame=1.0, machine=1.0):
		return off, run_of(8.0 * frame, 16.0 * frame, 40.0 * low, 8.0 * frame, 0.30 * frame * machine, 0.60 * machine, 0.30 * machine)
	dusk = [(run_of(7.83, 18.51, 38.6, 8.72, 0.323, 0.674, 0.3544), run_of(12.12, 25.96, 26.5, 12.19, 0.54, 0.94, 0.4293)),
		(run_of(7.14, 14.63, 48.8, 7.60, 0.25, 0.59, 0.3086), run_of(8.46, 25.00, 33.4, 9.69, 0.37, 0.76, 0.3702))]
	mapp = [(run_of(7.14, 16.07, 43.5, 7.89, 0.30, 0.01, 0.3590), run_of(7.91, 17.56, 38.3, 8.51, 0.35, 0.01, 0.3918)),
		(run_of(6.25, 13.83, 60.3, 6.94, 0.24, 0.00, 0.3253), run_of(7.14, 16.67, 43.3, 8.08, 0.30, 0.00, 0.3624))]
	for name, pairs, verdict, why in (
			("sun and weather cost, machine steady", [pair(0.7, 1.3)] * 4, "FAIL", "clearly"),
			("3 of 4 pairs worse is enough", [pair(0.7, 1.3)] * 3 + [pair(1.1, 1.3)], "FAIL", "clearly"),
			("2 of 3 pairs worse is not enough", [pair(0.7, 1.3)] * 2 + [pair(1.1, 1.3)], "CANNOT TELL", "disagree"),
			("no difference", [pair(0.98), pair(1.03), pair(0.95), pair(1.0)], "PASS", "within"),
			("half the pairs far worse", [pair(0.75), pair(1.05), pair(0.8), pair(1.0)], "CANNOT TELL", "disagree"),
			("a longer frame alone does not look like a slow machine", [pair(0.7, 1.4)] * 4, "FAIL", "clearly"),
			("everything slower by the same", [pair(0.7, 1.3, 1.3)] * 4, "CANNOT TELL", "machine"),
			("a small wobble of the machine does not spoil it", [pair(0.7, 1.05, 1.04)] * 4, "FAIL", "clearly"),
			("two pairs", [pair(0.7, 1.3)] * 2, "CANNOT TELL", "only 2"),
			("the laptop's dusk pairs, twice", dusk * 2, "CANNOT TELL", "machine"),
			("the laptop's map pairs, twice (no sprites there)", mapp * 2, "CANNOT TELL", "machine")):
		j = kit.judge(pairs)
		check("rule: " + name, j["verdict"] == verdict and why in j["why"], "%s, %s" % (j["verdict"], j["why"]))


def check_pairs(exe):
	"""--scenes: the order of the runs, the table, the time limit, STOP."""
	for bad in (["--scenes", "dusk,moon"], ["--pairs", "3"], ["--scenes", "dusk", "--rehearse"]):
		out, code, t = whole("args-" + str(len(" ".join(bad))), exe, bad)
		check("refuses the wrong arguments " + " ".join(bad), code == 2 and "error:" in t and os.listdir(out) == ["screen.txt"])
	out, code, t = whole("pairs", exe, ["--scenes", "dusk,map", "--pairs", "3"], limit=1100)
	runs = re.findall(r"^run \d+ (\w+) (\w+) pair (\d): middle", t, re.M)
	want = [(s, c, str(n)) for n in (1, 2, 3) for s in ("dusk", "map") for c in (("off", "both") if n % 2 else ("both", "off"))]
	check("pairs: off both, both off, off both, the scenes in turns", runs == want, "%d runs" % len(runs))
	mm = re.search(r"LAPTOP SPEED OK runs=12 script_errors=0 minutes=([\d.]+)", t)
	check("pairs: OK and inside 15 minutes", code == 0 and bool(mm) and float(mm.group(1)) <= 15.5, mm.group(0) if mm else "")
	check("pairs: a median and a decision for both scenes", len(re.findall(r"^MEDIAN .*\d%", t, re.M)) == 2
		and len(re.findall(r"^DECISION (?:dusk|map): (?:PASS|FAIL|CANNOT TELL), ", t, re.M)) == 2)
	check("pairs: nothing of the first mode is printed", "against off" not in t)
	check("pairs: result.txt holds it too", "DECISION map" in open(os.path.join(out, "result.txt"), encoding="utf-8").read())
	check("pairs: clean-up as before", "given back: yes" in t and "times unchanged" in t and "none seen" in t
		and not any(x.startswith("app-") for x in os.listdir(out)))

	out, code, t = whole("pairs-short", exe, ["--scenes", "dusk", "--minutes", "3.5"])
	runs = re.findall(r"^run \d+ dusk \w+ pair \d: middle", t, re.M)
	mm = re.search(r"minutes=([\d.]+)", t)
	check("pairs: out of time ends on a whole pair, and says it cannot tell", len(runs) % 2 == 0 and "no time left for another whole pair" in t
		and "CANNOT TELL" in t and bool(mm) and float(mm.group(1)) <= 4.0, "%d runs, %s" % (len(runs), mm.group(0) if mm else ""))

	out, p = begin("pairs-stop", exe, ["--scenes", "dusk"])
	wait_text(out, "run 1 dusk off", 240)
	time.sleep(5)
	t0 = time.time()
	open(os.path.join(out, "STOP"), "w").close()
	try:
		p.wait(30)
	except subprocess.TimeoutExpired:
		p.kill()
	took = time.time() - t0
	t = text_of(out)
	print(t)
	check("pairs: STOP ends everything within 5 s", took <= 5.0 and not games() and "LAPTOP SPEED BAD" in t.splitlines()[-1]
		and "given back: yes" in t, "%.1f s" % took)


def main():
	if os.environ.get("GITHUB_ACTIONS") != "true":
		print("this is for the cloud runner only")
		return 1
	exe = os.path.abspath(sys.argv[1])
	with open(exe, "rb") as f:
		head = f.read(4096)
	pe = struct.unpack_from("<I", head, 0x3C)[0]
	check("the game is a window program, so no console can flash", struct.unpack_from("<H", head, pe + 24 + 68)[0] == 2)

	real = os.path.join(os.environ["APPDATA"], "Godot", "app_userdata", "Project Colony")
	os.makedirs(os.path.join(real, "saves"), exist_ok=True)
	for n in ("marker.txt", os.path.join("saves", "marker.save"), "settings.cfg"):
		with open(os.path.join(real, n), "w") as f:
			f.write("do not touch\n")
	before = kit.file_list([real])
	c = socket.create_connection(("github.com", 443), 20)
	seen = kit.remote_addresses(os.getpid())
	check("the address watch does see an outside connection", c.getpeername()[0] in seen, "%d seen" % len(seen))
	c.close()
	files = sum(len(kit.file_list([r])) for r in kit.real_roots())

	for name, fake, words in (("battery", "battery", "Plug it in"), ("lowram", "lowram", "memory is free"), ("locked", "locked", "locked")):
		out, code, t = whole("refuse-" + name, exe, ["--rehearse"], fake)
		check("refuses: " + name, code == 2 and "REFUSED" in t and words in t and not any(x.startswith("logs-") for x in os.listdir(out)))
	for prog in ("VALORANT.exe", "ProjectColony.exe"):
		p = pretend(prog)
		time.sleep(1)
		out, code, t = whole("refuse-" + prog[:4], exe, ["--rehearse"])
		check("refuses while %s runs, and leaves it alone" % prog, code == 2 and prog in t and p.poll() is None)
		p.kill()
		p.wait()
	os.makedirs(os.path.join(OUT, "refuse-stop"), exist_ok=True)
	open(os.path.join(OUT, "refuse-stop", "STOP"), "w").close()
	out, code, t = whole("refuse-stop", exe, ["--rehearse"])
	check("refuses with an old STOP file", code == 2 and "STOP" in t)

	ear = Listener()
	out, code, t = whole("rehearse", exe, ["--rehearse"])
	ear.sock.close()
	check("rehearsal: 3 runs", code == 0 and re.search(r"LAPTOP SPEED OK runs=3 script_errors=0", t) is not None)
	m = re.search(r"its user folder: (.+)", t)
	check("the game used the kit's own folder", bool(m) and os.path.normcase(os.path.abspath(m.group(1).strip())).startswith(os.path.normcase(out)), m.group(1).strip() if m else "")
	check("the real folder is reported unchanged", "%d files, names, sizes and times unchanged" % files in t and files >= 3)
	check("no address outside the machine", "talked to: none seen" in t)
	check("keep-awake given back", "keep-awake given back: yes" in t)
	logs = ""
	for d, _s, files in os.walk(out):
		for n in files:
			if n.endswith((".log", ".out")):
				logs += open(os.path.join(d, n), encoding="utf-8", errors="replace").read()
	for line in sorted(set(re.findall(r"^UPDATER:.*$", logs, re.M))):
		print("game log: " + line)
	asked = [x for x in ear.asked if "ProjectColony-Updater" in x]
	check("the update check of every measured run goes to the dead local address", len(asked) >= 3, "%d asked there" % len(asked))
	check("no run got an update answer", "up to date" not in logs and "new version" not in logs)

	# The low-memory rule off, and the STOP file: started by --force-ram, awake while it runs, gone within 5 s.
	out, p = begin("stopfile", exe, ["--rehearse", "--force-ram"], "lowram")
	check("--force-ram starts with little memory", wait_text(out, "game version", 90))
	end = time.time() + 60
	while not games() and time.time() < end:
		time.sleep(0.3)
	time.sleep(6)
	check("our game runs", len(games()) == 1)
	q = requests()
	check("keeps the machine and the screen awake while it runs", q.lower().count("python") >= 2, " ".join(q.split())[:200])
	t0 = time.time()
	open(os.path.join(out, "STOP"), "w").close()
	try:
		p.wait(30)
	except subprocess.TimeoutExpired:
		p.kill()
	took = time.time() - t0
	print(text_of(out))
	check("STOP ends everything within 5 s", took <= 5.0 and not games(), "%.1f s" % took)
	check("STOP still prints the last line", "LAPTOP SPEED BAD" in text_of(out).splitlines()[-1])
	check("nothing keeps the machine awake afterwards", "python" not in requests().lower())

	# Another program of the same name starts in the middle: the kit stops, ends only its own game.
	out, p = begin("othergame", exe, ["--rehearse"])
	wait_text(out, "game version", 90)
	end = time.time() + 60
	while not games() and time.time() < end:
		time.sleep(0.3)
	other = pretend("ProjectColony.exe")
	try:
		p.wait(60)
	except subprocess.TimeoutExpired:
		p.kill()
	time.sleep(1)
	print(text_of(out))
	check("ends only the game it started, by its id", other.poll() is None and games() == [other.pid] and "ended our own game" in text_of(out))
	other.kill()
	other.wait()

	# Ctrl+Break is the Ctrl+C that can be sent to one program only.
	out = os.path.join(OUT, "ctrlc")
	os.makedirs(out)
	with open(os.path.join(out, "screen.txt"), "wb") as f:
		p = subprocess.Popen([sys.executable, KIT, "--exe", exe, "--out", out, "--rehearse"], stdout=f, stderr=subprocess.STDOUT,
			creationflags=subprocess.CREATE_NEW_PROCESS_GROUP)
	wait_text(out, "game version", 90)
	time.sleep(4)
	p.send_signal(signal.CTRL_BREAK_EVENT)
	try:
		p.wait(30)
	except subprocess.TimeoutExpired:
		p.kill()
	t = text_of(out)
	print(t)
	check("Ctrl+C ends the game and gives keep-awake back", "stopped early: Ctrl+C" in t and "given back: yes" in t and not games()
		and "python" not in requests().lower())

	out, code, t = whole("lockedmid", exe, ["--rehearse"], "locked_mid")
	check("a screen locked in the middle gives no number", code == 1 and t.count("SPOILED") == 3 and "DECISION day: no answer" in t)

	check_judge()
	check_pairs(exe)

	if "quick" not in sys.argv[2:]:
		out, code, t = whole("full", exe, [], limit=1100)
		runs = re.findall(r"^run \d+ \w+ \w+ round \d: middle", t, re.M)
		good = {(m.group(1), m.group(2), m.group(3)) for m in re.finditer(r"^run \d+ (\w+) (\w+) round (\d): middle", t, re.M)}
		need = {(s, c, n) for s in kit.REQUIRED for c in ("off", "both") for n in "12"}
		check("whole plan: a line for each of the 20 runs that decide", need <= good, "%d lines, missing %s" % (len(runs), sorted(need - good)))
		mm = re.search(r"LAPTOP SPEED OK .*minutes=([\d.]+)", t)
		check("whole plan: OK and inside 15 minutes", bool(mm) and float(mm.group(1)) <= 15.5, mm.group(0) if mm else "")
		check("whole plan: result.txt holds the table", "against off" in open(os.path.join(out, "result.txt"), encoding="utf-8").read())
	check("the real folder is untouched after everything", kit.file_list([real]) == before)
	for x in FAILED:
		print("failed: " + x)
	print("LAPTOP KIT CLOUD %s checks=%d failed=%d" % ("BAD" if FAILED else "OK", COUNT, len(FAILED)))
	return 1 if FAILED else 0


if __name__ == "__main__":
	sys.exit(main())
