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
## Two processes taking a free lock in the same instant can both win: it guards against people, not races.

const WorldStore = preload("res://game/world_store.gd")

const FILE := "colony.lock"
const START_GRACE_S := 120

static var own_pid := 0        # tests: pretend to be another process (0 = OS.get_process_id())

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
	if pid == me() or not alive(pid, String(l.get("exe", ""))):
		return {}
	if String(l.get("kind", "")) == "server" and not serving(l):
		return {}
	return l

## Take the folder for this process: {} = taken (written), else the live holder (nothing written).
static func take(dir: String, kind: String, port: int = 0) -> Dictionary:
	var h := holder(dir)
	if not h.is_empty():
		return h
	var l := {"pid": me(), "port": port, "kind": kind, "started": int(Time.get_unix_time_from_system()),
		"exe": OS.get_executable_path().get_file()}
	if dir != "" and DirAccess.dir_exists_absolute(dir) and not WorldStore._write_atomic(path(dir), JSON.stringify(l, "\t"), false):
		push_warning("WorldLock: could not write %s" % path(dir))
	return {}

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
## on Windows. Unknown = true.
static func alive(pid: int, exe: String = "") -> bool:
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
			return DirAccess.dir_exists_absolute("/proc/%d" % pid)
	var code := OS.execute("ps", ["-p", str(pid)], [])
	return code != 1          # 0 found, 1 not found, anything else (no ps): unknown
