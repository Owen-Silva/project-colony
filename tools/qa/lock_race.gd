extends SceneTree
## Lane save-safe, cloud only (tools/qa/cloud_save_safe.sh): one of several programs that take the same world's lock at the
## same moment. godot --headless -s tools/qa/lock_race.gd -- <folder/> <my number> <how many> <rounds>
## Each round has a world folder r<round>/; the answer goes to res<round>_<number>: WIN, or HELD <pid>.

const WorldLock = preload("res://game/world_lock.gd")
const WAIT_MS := 120000

func _init() -> void:
	var a := OS.get_cmdline_user_args()
	var dir := a[0]
	var me := int(a[1])
	var n := int(a[2])
	for r in int(a[3]):
		_put(dir + "go%d_%d" % [r, me], "")
		if not _all(dir + "go%d_" % r, n):
			break
		var h: Dictionary = WorldLock.take(dir + "r%d/" % r, "game")
		_put(dir + "res%d_%d" % [r, me], "WIN" if h.is_empty() else "HELD %d" % int(h.get("pid", 0)))
		if not _all(dir + "res%d_" % r, n):   # (a winner that has quit no longer holds it)
			break
	quit()

static func _put(path: String, text: String) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(text)
	f.close()

static func _all(path: String, n: int) -> bool:
	var t0 := Time.get_ticks_msec()
	for i in n:
		while not FileAccess.file_exists(path + str(i)):
			if Time.get_ticks_msec() - t0 > WAIT_MS:
				print("lock_race: %s%d never came" % [path, i])
				return false
			OS.delay_msec(1)
	return true
