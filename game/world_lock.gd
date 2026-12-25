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
## Lane save-safe: two processes that take a free lock in the same instant: one gets it. The look and the write go under a
## folder only one can make (colony.lock.taking; one left by a crash is thrown away after GUARD_MS), and the lock is read
## back: who does not find itself in it gave way. A lock that can't be written (a read-only disk) keeps nobody out.

const WorldStore = preload("res://game/world_store.gd")

const FILE := "colony.lock"
const START_GRACE_S := 120
const GUARD := "colony.lock.taking"
const SETTLE_MS := 300         # after a guard folder was thrown away: the time another one who did the same has to write

static var own_pid := 0        # tests: pretend to be another process (0 = OS.get_process_id())
static var guard_ms := 5000    # tests: a short wait
static var wrote := Callable() # tests: called with the folder once the lock is written, before it is read back

static func me() -> int:
	return own_pid if own_pid != 0 else OS.get_process_id()

static func path(dir: String) -> String:
	return dir.path_join(FILE)

## The lock as written ({} = none, or unreadable).
static func read(dir: String) -> Dictionary:
	return WorldStore.read_atomic(path(dir)) if dir != "" else {}

## The live lock of another process in this folder ({} = free: none, stale, or this process's own).
static func holder(dir: String) -> Dictionary:
	var l := read(dir)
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
	var g := _guard(dir)
	var was := read(dir)
	var h := holder(dir)
	if h.is_empty() and read(dir) != was:   # (asking the system took a while: somebody wrote meanwhile)
		h = holder(dir)
	if h.is_empty():
		h = _write(dir, kind, port, g == "broken")
	if g != "none":
		DirAccess.remove_absolute(dir.path_join(GUARD))
	return h

## Written and read back: {} = it is ours, else the live lock of the one who wrote after us.
static func _write(dir: String, kind: String, port: int, settle: bool) -> Dictionary:
	var l := {"pid": me(), "port": port, "kind": kind, "started": int(Time.get_unix_time_from_system()),
		"exe": OS.get_executable_path().get_file(), "comm": _comm(OS.get_process_id())}
	if not WorldStore._write_atomic(path(dir), JSON.stringify(l, "\t"), false):
		print("Project Colony: could not write %s: another copy of the game will not see that this world is open" % path(dir))
		return {}
	if wrote.is_valid():
		wrote.call(dir)
	if settle:
		OS.delay_msec(SETTLE_MS)
	return holder(dir)

## "made" (ours: only one process can make a folder), "broken" (ours, after one a crash left was thrown away), or "none"
## (it can't be made: a read-only disk).
static func _guard(dir: String) -> String:
	var g := dir.path_join(GUARD)
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < guard_ms:
		if DirAccess.make_dir_absolute(g) == OK:
			return "made"
		if not DirAccess.dir_exists_absolute(g) and DirAccess.make_dir_absolute(g) != OK and not DirAccess.dir_exists_absolute(g):
			return "none"
		OS.delay_msec(15)
	DirAccess.remove_absolute(g)
	return "broken" if DirAccess.make_dir_absolute(g) == OK else "none"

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
	if os_name == "Windows":
		var out: Array = []
		if OS.execute("tasklist", ["/FI", "PID eq %d" % pid, "/NH", "/FO", "CSV"], out) != 0 or out.is_empty():
			return true
		for line in String("\n".join(out)).split("\n"):
			var row := String(line).strip_edges()
			if not row.begins_with("\""):
				continue           # "INFO: No tasks ..." (localized): no row = not running
			var cells := row.trim_prefix("\"").split("\",\"")
			if cells.size() >= 2 and String(cells[1]) == str(pid):
				return exe == "" or String(cells[0]).to_lower() == exe.to_lower()
		return false
	if os_name == "Linux" or os_name == "Android" or os_name.ends_with("BSD"):
		if DirAccess.dir_exists_absolute("/proc/self"):
			return DirAccess.dir_exists_absolute("/proc/%d" % pid) and (comm == "" or _comm(pid) in ["", comm])
	var code := OS.execute("ps", ["-p", str(pid)], [])
	return code != 1          # 0 found, 1 not found, anything else (no ps): unknown

## Linux: the name of a running process ("" = unknown).
static func _comm(pid: int) -> String:
	var p := "/proc/%d/comm" % pid
	var f := FileAccess.open(p, FileAccess.READ) if FileAccess.file_exists(p) else null
	return f.get_line().strip_edges() if f != null else ""
