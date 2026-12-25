extends RefCounted
## Lane sm2-lock: one world folder, one process. A small JSON lock in the world's folder (user://worlds/<id>/, next
## to its save and mp.json): {pid, port, kind: "server"|"game", started (unix s), exe (file name of the binary)}.
## The world store is shared by every --profile on this PC, so one lock per folder covers them all.
##   - game/server_main.gd takes a "server" lock before it loads and refuses (exit 3) a world a game has open.
##   - game/main.gd takes a "game" lock when it opens a world and lets it go when it leaves; the title will not open a
##     world a server is running (it offers Join), and Run as server joins a running server instead of starting one.
## A lock is stale (free, and replaced by take) when its process is gone or is this process. A "server" lock is only
## live while its port answers, or in its first START_GRACE_S seconds (it is taken before the world loads and listens).
## OS.is_process_running only knows this process's own children, so liveness asks the OS (tasklist / /proc / ps);
## when that cannot tell, the process counts as alive (the safe side: the lock file can be deleted by hand).
## Lane save-safe: two processes that take a free lock in the same instant: one gets it. The write goes under a
## guard: a file of its own, alone in the folder colony.lock.taking, which then becomes the lock. So one that stalled and lost
## its guard has nothing left to write with and looks again. A guard left by a crash goes at once (its process is gone), a
## live one's after guard_ms. The lock is read back: who does not find itself in it gave way. A lock that can't be written (a read-only disk) keeps nobody out.

const WorldStore = preload("res://game/world_store.gd")

const FILE := "colony.lock"
const START_GRACE_S := 120
const GUARD := "colony.lock.taking"
const SETTLE_MS := 300         # after a live one's guard was thrown away, or without a guard: the time another one has to write
const ASK_MS := 150            # another's guard this old: is its process still there?

static var own_pid := 0        # tests: pretend to be another process (0 = OS.get_process_id())
static var guard_ms := 5000    # tests: a short wait
static var looked := Callable() # tests: called with the folder when it is free, before the lock is written
static var wrote := Callable() # tests: called with the folder once the lock is written, before it is read back

# small-9: Windows is asked about a process with a program of its own (tasklist: 0.2 to several seconds). An answer is good
# for FRESH_MS, so what the wait's thread learned (game/lock_wait.gd) is not asked again by whoever acts on it.
const FRESH_MS := 2000
const ASK_MAX_MS := 20000      # no answer by then: unknown
static var ask := Callable()   # tests: (pid, exe) -> bool, asked instead of Windows
static var stop := false       # the game quits: a wait in a thread ends at once, and nothing is taken any more
static var _told := {}         # "pid exe" -> [ticks_msec of the answer, the answer]
static var _told_mutex := Mutex.new()

static func me() -> int:
	return own_pid if own_pid != 0 else OS.get_process_id()

static func path(dir: String) -> String:
	return dir.path_join(FILE)

## The lock as written ({} = none, or unreadable).
static func read(dir: String) -> Dictionary:
	return WorldStore.read_atomic(path(dir)) if dir != "" else {}

## The live lock of another process in this folder ({} = free: none, stale, or this process's own).
static func holder(dir: String) -> Dictionary:
	return _live(read(dir))

## small-9: whose lock this is only Windows can say, and it has not just been asked: holder() and take() wait for it.
static func asks(dir: String) -> bool:
	if dir == "" or not (ask.is_valid() or OS.get_name() == "Windows"):
		return false
	var l := read(dir)
	var pid := int(l.get("pid", 0))
	return pid > 0 and pid != me() and pid != OS.get_process_id() and _answer(pid, String(l.get("exe", ""))).is_empty()

## A server's lock that still serves, by its port alone: Windows is not asked (for whoever looks again and again).
static func still_serves(dir: String) -> bool:
	var l := read(dir)
	return String(l.get("kind", "")) == "server" and serving(l)

static func _live(l: Dictionary) -> Dictionary:
	if l.is_empty():
		return {}
	var pid := int(l.get("pid", 0))
	if pid == me() or not alive(pid, String(l.get("exe", "")), String(l.get("comm", ""))):
		return {}
	if String(l.get("kind", "")) == "server" and not serving(l):
		return {}
	return l

## Take the folder for this process: {} = taken (written), else the live holder (nothing written).
static func take(dir: String, kind: String, port: int = 0) -> Dictionary:
	if dir == "" or not DirAccess.dir_exists_absolute(dir):
		return {}
	var until := Time.get_ticks_msec() + 2 * guard_ms
	while true:
		var last := Time.get_ticks_msec() >= until   # (never for ever: this time without the guard)
		var was := read(dir)
		var h := _live(was)               # (asking the system can take a second: before the guard, not under it)
		if not h.is_empty():
			return h
		if stop:
			return {"kind": kind}
		var text := JSON.stringify({"pid": me(), "port": port, "kind": kind, "started": int(Time.get_unix_time_from_system()),
			"exe": OS.get_executable_path().get_file(), "comm": _comm(OS.get_process_id())}, "\t")
		var g: Dictionary = {} if last else _guard(dir, was, text, until)
		var mark: String = g.get("mark", "")
		if stop:
			_let_guard(dir, mark)
			return {"kind": kind}
		if not last and (g.has("changed") or read(dir) != was):   # (somebody wrote meanwhile)
			_let_guard(dir, mark)
			continue
		if looked.is_valid():
			looked.call(dir)
		var ok := false
		if mark != "":
			var e := _mark_to_lock(dir, mark, int(g.at))
			if e == ERR_TIMEOUT:
				_let_guard(dir, mark)
				continue
			ok = e == OK
		if not ok:
			ok = WorldStore._write_atomic(path(dir), text, false)
		_let_guard(dir, mark)
		if not ok:
			print("Project Colony: could not write %s: another copy of the game will not see that this world is open" % path(dir))
			return {}
		if wrote.is_valid():
			wrote.call(dir)
		if g.get("broke", true):
			OS.delay_msec(SETTLE_MS)
		var l := read(dir)
		h = _live(l)
		if not h.is_empty() or int(l.get("pid", 0)) == me() or last:
			return h
	return {}

## The guard: a file of our own, the only one in the guard folder. It holds the lock's text and becomes the lock by a move
## (_mark_to_lock), so who lost it can not write. {mark, at (ms, before it was made), broke (a live one's was thrown away)};
## {changed} = the lock is not `was` any more: look again; {} = there is none to be had (a read-only disk, or no end of others).
static func _guard(dir: String, was: Dictionary, text: String, until: int) -> Dictionary:
	var g := dir.path_join(GUARD)
	var rng := RandomNumberGenerator.new()
	rng.randomize()
	var seen := {}                        # another's mark -> when it was first seen here
	var asked := {}                       # ... -> true: the system was asked about its process
	var broke := false
	var fails := 0
	while Time.get_ticks_msec() < until and fails < 10 and not stop:
		if read(dir) != was:
			return {"changed": true}
		DirAccess.make_dir_absolute(g)
		var others := _marks(g)
		var now := Time.get_ticks_msec()
		if others.is_empty():
			var n := "%d-%x" % [me(), rng.randi()]
			var mark := g.path_join(n)
			if _put(mark, text) and _marks(g) == [n]:
				return {"mark": mark, "at": now, "broke": broke}
			if FileAccess.file_exists(mark):
				DirAccess.remove_absolute(mark)
			fails = fails + 1 if _marks(g).is_empty() else 0
		for n: String in others:
			if not seen.has(n):
				seen[n] = now
			var age: int = now - int(seen[n])
			var pid := n.get_slice("-", 0).to_int()
			var gone := pid == me()
			if not gone and age >= ASK_MS and not asked.has(n):
				asked[n] = true
				var l := WorldStore._json(g.path_join(n))
				gone = not alive(pid, String(l.get("exe", "")), String(l.get("comm", "")))
			if gone or age >= guard_ms:
				broke = broke or not gone
				DirAccess.remove_absolute(g.path_join(n))
		OS.delay_msec(rng.randi_range(5, 40))
	return {}

static func _marks(g: String) -> Array:
	var d := DirAccess.open(g)
	return Array(d.get_files()) if d != null else []

static func _put(p: String, text: String) -> bool:
	var f := FileAccess.open(p, FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(text)
	f.close()
	return FileAccess.get_file_as_string(p) == text

## OK = our mark is the lock now. ERR_TIMEOUT = we held the guard too long, or another one threw our mark away: start over.
## FAILED = it does not go (a scanner holds a file, a read-only disk).
static func _mark_to_lock(dir: String, mark: String, at: int) -> Error:
	for i in 20:
		# (The time and the mark right before the move: on Windows the engine deletes the lock that is there first.)
		if Time.get_ticks_msec() - at >= guard_ms * 3 / 4 or not FileAccess.file_exists(mark):
			return ERR_TIMEOUT
		if WorldStore._move(mark, path(dir)) == OK:
			return OK
		OS.delay_msec(15)
	return FAILED

## Our mark goes, and the folder with it when nobody else's is in there.
static func _let_guard(dir: String, mark: String) -> void:
	if mark != "" and FileAccess.file_exists(mark):
		DirAccess.remove_absolute(mark)
	var g := dir.path_join(GUARD)
	if DirAccess.dir_exists_absolute(g) and _marks(g).is_empty():
		DirAccess.remove_absolute(g)

## Let this process's lock go (kind "" = any kind). True = a lock file was removed.
static func release(dir: String, kind: String = "") -> bool:
	var l := read(dir)
	if l.is_empty() or int(l.get("pid", 0)) != me() or (kind != "" and String(l.get("kind", "")) != kind):
		return false
	if FileAccess.file_exists(path(dir) + ".tmp"):   # (left by a crash: read() would take it for the lock)
		DirAccess.remove_absolute(path(dir) + ".tmp")
	return not FileAccess.file_exists(path(dir)) or DirAccess.remove_absolute(path(dir)) == OK

## A server lock is serving while its port answers, or while it may still be loading.
static func serving(l: Dictionary) -> bool:
	if int(Time.get_unix_time_from_system()) - int(l.get("started", 0)) < START_GRACE_S:
		return true
	return port_answers(int(l.get("port", 0)))

## Something listens on 127.0.0.1:<port> (the same probe as Session.port_problem).
static func port_answers(port: int) -> bool:
	if port < 1 or port > 65535:
		return false
	var probe := TCPServer.new()
	var err := probe.listen(port, "127.0.0.1")
	probe.stop()
	return err != OK

## Is process <pid> running (any process, not only our children)? exe: its binary's file name, to catch a reused pid
## on Windows. comm: its name as Linux keeps it (_comm), for the same there. Unknown = true.
static func alive(pid: int, exe: String = "", comm: String = "") -> bool:
	if pid <= 0:
		return false
	if pid == OS.get_process_id():
		return true
	var os_name := OS.get_name()
	if os_name == "Windows" or ask.is_valid():
		var got := _answer(pid, exe)
		if got.is_empty():
			got = [0, bool(ask.call(pid, exe)) if ask.is_valid() else _ask_windows(pid, exe)]
			if not stop:
				got[0] = Time.get_ticks_msec()
				_told_mutex.lock()
				_told["%d %s" % [pid, exe]] = got
				_told_mutex.unlock()
		return got[1]
	if os_name == "Linux" or os_name == "Android" or os_name.ends_with("BSD"):
		if DirAccess.dir_exists_absolute("/proc/self"):
			return DirAccess.dir_exists_absolute("/proc/%d" % pid) and (comm == "" or _comm(pid) in ["", comm])
	var code := OS.execute("ps", ["-p", str(pid)], [])
	return code != 1          # 0 found, 1 not found, anything else (no ps): unknown

## The answer about this process if it is fresh, else [].
static func _answer(pid: int, exe: String) -> Array:
	_told_mutex.lock()
	var a: Array = _told.get("%d %s" % [pid, exe], [])
	_told_mutex.unlock()
	return a if not a.is_empty() and Time.get_ticks_msec() - int(a[0]) < FRESH_MS else []

## tasklist, read while it runs, so that a quitting game (stop) need not wait for its end. No answer = unknown = true.
static func _ask_windows(pid: int, exe: String) -> bool:
	var p := OS.execute_with_pipe("tasklist", ["/FI", "PID eq %d" % pid, "/NH", "/FO", "CSV"], false)
	if p.is_empty():
		return true
	var io: FileAccess = p.stdio
	var out := PackedByteArray()
	var until := Time.get_ticks_msec() + ASK_MAX_MS
	var runs := true
	while runs:
		runs = OS.is_process_running(p.pid)     # (first, then read: its last words are in the pipe when it has ended)
		out.append_array(io.get_buffer(4096))
		if runs and (stop or Time.get_ticks_msec() >= until):
			OS.kill(p.pid)
			return true
		if runs:
			OS.delay_msec(5)
	if OS.get_process_exit_code(p.pid) != 0 or out.is_empty():
		return true
	return _in_list(out, pid, exe)

## tasklist's answer: is <pid> in it, under this name? A name with other than plain letters can't be compared here (the
## console's own letters): then the number alone says yes.
static func _in_list(out: PackedByteArray, pid: int, exe: String) -> bool:
	var plain := true
	for i in out.size():
		if out[i] > 127:
			plain = false
			out[i] = 63            # "?"
	for line in out.get_string_from_ascii().split("\n"):
		var row := String(line).strip_edges()
		if not row.begins_with("\""):
			continue               # "INFO: No tasks ..." (localized): no row = not running
		var cells := row.trim_prefix("\"").split("\",\"")
		if cells.size() >= 2 and String(cells[1]) == str(pid):
			return exe == "" or not plain or String(cells[0]).to_lower() == exe.to_lower()
	return false

## Linux: the name of a running process ("" = unknown).
static func _comm(pid: int) -> String:
	var p := "/proc/%d/comm" % pid
	var f := FileAccess.open(p, FileAccess.READ) if FileAccess.file_exists(p) else null
	return f.get_line().strip_edges() if f != null else ""
