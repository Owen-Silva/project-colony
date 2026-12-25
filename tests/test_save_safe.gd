extends RefCounted
## Lane save-safe: a save, a write or a restore that stops half way never costs the player a world. Auto-discovered by
## tests/run_tests.gd. Files only under user://test_tmp/<pid>/save_safe/, removed afterwards.
## "It stops here" is WorldStore.gate: from step n on every move, copy and delete fails, which leaves the files a crash
## at that step leaves. _rough does what Windows does: the move takes the old file away first, then fails.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const WorldStore = preload("res://game/world_store.gd")
const WorldLock = preload("res://game/world_lock.gd")
const Backup = preload("res://game/server_backup.gd")
const App = preload("res://tests/test_server_app.gd")
const TitleMenu = preload("res://ui/title_menu.gd")
const OTHER := 999999999       # "we are another process": the test's own lock is then somebody else's live one
const DEAD := 1073741823       # no such process

var TMP := "user://test_tmp/%d/save_safe/" % OS.get_process_id()

func _fresh():
	WorldStore.gate = Callable()
	if DirAccess.dir_exists_absolute(TMP):
		WorldStore._remove_tree(TMP)
	DirAccess.make_dir_recursive_absolute(TMP)
	return WorldStore.new(TMP)

func _done() -> void:
	WorldStore.gate = Callable()
	WorldStore._remove_tree(TMP)

static func _put(path: String, text: String) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(text)
	f.close()

static func _text(path: String) -> String:
	return FileAccess.get_file_as_string(path)

static func _tick(path: String) -> int:
	return WorldStore._save_tick(path)

## Every step after the first n fails. steps[0] counts them all.
static func _stop_after(n: int, steps: Array) -> void:
	steps[0] = 0
	WorldStore.gate = func(_op: String, _from: String, _to: String) -> bool:
		steps[0] += 1
		return steps[0] <= n

## Moves onto this file name fail, and take the old file away first.
static func _rough(file: String) -> void:
	WorldStore.gate = func(op: String, _from: String, to: String) -> bool:
		if op != "move" or to.get_file() != file:
			return true
		if FileAccess.file_exists(to):
			DirAccess.remove_absolute(to)
		return false

## [id, folder, {tick: save text}] of a world whose saves at ticks 5, 25 and 40 are at hand; the folder holds only meta.json.
func _world(st) -> Array:
	var id := String(st.create_world("Safe", 4242, Defs.Difficulty.CHILL, "").id)
	var s = Sim.new()
	s.new_game(4242)
	var texts := {}
	for i in 40:
		s.step()
		if s.tick in [5, 25, 40]:
			texts[int(s.tick)] = SaveSystem.to_json(s, 1)
	return [id, String(st.world_dir(id)), texts]

## Leaves only these world files in the folder: {file name: text}.
static func _lay(dir: String, files: Dictionary) -> void:
	WorldStore.gate = Callable()
	for d in DirAccess.get_directories_at(dir):
		DirAccess.remove_absolute(dir + d)
	for f in DirAccess.get_files_at(dir):
		if f.begins_with("world."):
			DirAccess.remove_absolute(dir + f)
	for f in files:
		_put(dir + f, files[f])

## The tick a new start of the game loads (-1: none).
func _start(id: String) -> int:
	var s = Sim.new()
	return int(s.tick) if WorldStore.new(TMP).load_sim(id, s) == "" else -1

func _sim(text: String):
	var s = Sim.new()
	return s if SaveSystem.from_json(text, s) == "" else null

# --- 1: a swap cut off between its two renames ------------------------------------------------------

func test_save_safe_1_cut_swap_loads_the_newer_save(t) -> void:
	var st = _fresh()
	var w := _world(st)
	var id: String = w[0]
	var dir: String = w[1]
	var x: Dictionary = w[2]
	var s = Sim.new()
	_lay(dir, {"world.prev.json": x[5], "world.tmp.json": x[25]})
	t.check(st.load_sim(id, s) == "" and s.tick == 25, "the whole newer tmp: loaded tick %d, want 25" % s.tick)
	t.check(_text(dir + "world.json") == x[25] and _text(dir + "world.prev.json") == x[5], "it is world.json now, and prev stayed")
	t.check(st.load_note.begins_with("The last save was cut off") and st.load_note.length() < 80, "told in one sentence: '%s'" % st.load_note)
	t.check(st.load_sim(id, s) == "" and s.tick == 25 and st.load_note == "", "and the next start has nothing to say: '%s'" % st.load_note)
	_lay(dir, {"world.prev.json": x[5], "world.tmp.json": String(x[25]).left(String(x[25]).length() - 40)})
	t.check(st.load_sim(id, s) == "" and s.tick == 5, "a tmp cut short: loaded tick %d, want 5" % s.tick)
	_lay(dir, {"world.prev.json": x[25], "world.tmp.json": x[5]})
	t.check(st.load_sim(id, s) == "" and s.tick == 25, "a tmp older than prev: loaded tick %d, want 25" % s.tick)
	_lay(dir, {"world.json": x[25], "world.prev.json": x[5], "world.tmp.json": x[40]})
	t.check(st.load_sim(id, s) == "" and s.tick == 25 and _text(dir + "world.json") == x[25], "a tmp never wins over a good world.json (tick %d)" % s.tick)
	_done()

## A save that stops after each of its steps: the next start loads the newest whole world, and can save.
func test_save_safe_1_a_save_stopped_at_every_step(t) -> void:
	var st = _fresh()
	var w := _world(st)
	var id: String = w[0]
	var dir: String = w[1]
	var x: Dictionary = w[2]
	var last = _sim(x[40])
	for from_tmp in [false, true]:   # from a clean folder, and from one whose last save was cut off
		var steps := [0]
		var landed := false
		var n := 0
		while not landed and n < 30:
			_lay(dir, {"world.prev.json": x[5], ("world.tmp.json" if from_tmp else "world.json"): x[25]})
			_stop_after(n, steps)
			var store = WorldStore.new(TMP)
			if from_tmp:
				var s = Sim.new()
				t.check(store.load_sim(id, s) == "" and s.tick == 25, "stop after %d: the load itself gave tick %d" % [n, s.tick])
			landed = store.save_sim(id, last, 1) == ""
			WorldStore.gate = Callable()
			var whole := _tick(dir + "world.json") < 0 and _tick(dir + "world.tmp.json") == 40
			var got := _start(id)
			t.check(got == 40 if landed or whole else got >= 25, "from_tmp %s, stop after step %d: tick %d loads (%s)" % [from_tmp, n, got, DirAccess.get_files_at(dir)])
			t.check(WorldStore.new(TMP).save_sim(id, last, 1) == "" and _start(id) == 40, "from_tmp %s, stop after step %d: no save after it" % [from_tmp, n])
			n += 1
		t.check(landed and n >= 4, "the walk reached the whole save (%d steps)" % n)
	_done()

# --- 2: the only good copy --------------------------------------------------------------------------

func test_save_safe_2_the_only_copy_is_never_written_over(t) -> void:
	var st = _fresh()
	var w := _world(st)
	var id: String = w[0]
	var dir: String = w[1]
	var x: Dictionary = w[2]
	var last = _sim(x[40])
	for prev in ["", x[5]]:
		var files := {"world.tmp.json": x[25]}
		if prev != "":
			files["world.prev.json"] = prev
		_lay(dir, files)
		DirAccess.make_dir_absolute(dir + "world.json")   # nothing can be moved to world.json
		var s = Sim.new()
		t.check(st.load_sim(id, s) == "" and s.tick == 25, "loaded from the tmp (tick %d)" % s.tick)
		var err: String = st.save_sim(id, last, 1)
		t.check(err != "" and _text(dir + "world.tmp.json") == x[25], "the only copy was written over (error '%s')" % err)
		t.check(err.contains("world.tmp.json"), "the save says why: '%s'" % err)
		t.check(not FileAccess.file_exists(dir + "world.copy.json"), "no copy left lying")
		DirAccess.remove_absolute(dir + "world.json")
		t.check(st.save_sim(id, last, 1) == "" and _tick(dir + "world.json") == 40 and _tick(dir + "world.prev.json") == 25, "free again: it goes in place, then the save lands")
	_done()

## The same with a world.json that can not be read, nor moved out of the way.
func test_save_safe_2_with_an_unreadable_world(t) -> void:
	var st = _fresh()
	var w := _world(st)
	var id: String = w[0]
	var dir: String = w[1]
	var x: Dictionary = w[2]
	_lay(dir, {"world.json": "{ not json", "world.tmp.json": x[25]})
	WorldStore.gate = func(op: String, from: String, _to: String) -> bool:
		return not (op == "move" and from.get_file() in ["world.json", "world.tmp.json"])
	var s = Sim.new()
	t.check(st.load_sim(id, s) == "" and s.tick == 25, "loaded from the tmp (tick %d)" % s.tick)
	var err: String = st.save_sim(id, _sim(x[40]), 1)
	t.check(err != "" and _text(dir + "world.tmp.json") == x[25], "the only copy was written over (error '%s')" % err)
	WorldStore.gate = Callable()
	t.check(st.save_sim(id, _sim(x[40]), 1) == "" and _tick(dir + "world.json") == 40 and _tick(dir + "world.prev.json") == 25, "free again")
	_done()

## A program that holds the tmp open for reading (a virus scanner): Windows then refuses to move it, a copy still works.
func test_save_safe_2_tmp_held_open(t) -> void:
	var st = _fresh()
	var w := _world(st)
	var id: String = w[0]
	var dir: String = w[1]
	var x: Dictionary = w[2]
	_lay(dir, {"world.prev.json": x[5], "world.tmp.json": x[25]})
	var held := FileAccess.open(dir + "world.tmp.json", FileAccess.READ)
	var s = Sim.new()
	t.check(st.load_sim(id, s) == "" and s.tick == 25, "loaded (tick %d)" % s.tick)
	t.check(_text(dir + "world.json") == x[25], "in place, by a move or a copy")
	print("save_safe: tmp held open, still there after the load: %s" % FileAccess.file_exists(dir + "world.tmp.json"))
	held = null
	t.check(st.save_sim(id, _sim(x[40]), 1) == "" and _tick(dir + "world.json") == 40 and _tick(dir + "world.prev.json") == 25, "and it saves")
	_done()

## A world.json that can not be read and will not go (a virus scanner holds it): world.prev.json is the world, and no save
## may cost it, however often the player tries.
func test_save_safe_2_an_unreadable_world_that_will_not_go(t) -> void:
	var st = _fresh()
	var w := _world(st)
	var id: String = w[0]
	var dir: String = w[1]
	var x: Dictionary = w[2]
	var last = _sim(x[40])
	var held := func(op: String, from: String, to: String) -> bool:
		return not ("world.json" in [from.get_file(), to.get_file()] and op in ["move", "remove"])
	_lay(dir, {"world.json": "{ not json", "world.prev.json": x[25]})
	WorldStore.gate = held
	var s = Sim.new()
	t.check(st.load_sim(id, s) == "" and s.tick == 25, "loaded the one before it (tick %d)" % s.tick)
	for i in 2:
		var err: String = st.save_sim(id, last, 1)
		t.check(err.contains("world.tmp.json"), "try %d says where the save is: '%s'" % [i, err])
		t.check(_text(dir + "world.prev.json") == x[25], "try %d: the good save is gone" % i)
		t.check(_tick(dir + "world.tmp.json") == 40, "try %d: the new one waits, whole" % i)
	var tmp := _text(dir + "world.tmp.json")
	_put(dir + "world.tmp.json", tmp.left(tmp.length() / 2))   # the next try, cut off by a power cut
	t.check(_start(id) >= 25, "a world still loads")
	WorldStore.gate = Callable()
	t.check(st.save_sim(id, last, 1) == "" and _start(id) == 40 and _tick(dir + "world.prev.json") == 25, "free again: it lands")
	t.check(st.save_sim(id, last, 1) == "" and _tick(dir + "world.json") == 40 and _tick(dir + "world.prev.json") == 40, "and so does the next")
	var steps := [0]   # free again, and that save stops after each of its steps
	var landed := false
	var n := 0
	while not landed and n < 30:
		_lay(dir, {"world.json": "{ not json", "world.prev.json": x[25]})
		WorldStore.gate = held
		var store = WorldStore.new(TMP)
		store.load_sim(id, s)
		t.check(store.save_sim(id, last, 1) != "", "held")
		_stop_after(n, steps)
		landed = store.save_sim(id, last, 1) == ""
		WorldStore.gate = Callable()
		t.check(store.save_sim(id, last, 1) == "" and _tick(dir + "world.json") == 40 if n % 2 == 1 else _start(id) >= 25, "stop after step %d: %s" % [n, DirAccess.get_files_at(dir)])
		t.check(_start(id) >= 25, "stop after step %d, the next start: %s" % [n, DirAccess.get_files_at(dir)])
		n += 1
	t.check(landed and n >= 3, "the walk reached the whole save (%d steps)" % n)
	_done()

# --- 5: meta.json, mp.json ---------------------------------------------------------------------------

func test_save_safe_5_a_failed_move_never_goes_back_two_writes(t) -> void:
	_fresh()
	var p := TMP + "meta.json"
	_put(p + ".old", "{\"n\": 1}")
	_put(p, "{\"n\": 2}")
	_rough("meta.json")
	t.check(not WorldStore._write_atomic(p, "{\"n\": 3}"), "the failed move is told")
	t.check(int(WorldStore.read_atomic(p).get("n", 0)) == 3, "the whole new one is read: %s" % [WorldStore.read_atomic(p)])
	t.check(not WorldStore._write_atomic(p, "{\"n\": 4}") and int(WorldStore.read_atomic(p).get("n", 0)) == 3, "the only copy is not written over: %s" % [WorldStore.read_atomic(p)])
	WorldStore.gate = Callable()
	t.check(WorldStore._write_atomic(p, "{\"n\": 5}") and int(WorldStore.read_atomic(p).get("n", 0)) == 5, "free again")
	t.check(int(WorldStore._json(p + ".old").get("n", 0)) in [1, 3], "an .old stays")
	_done()

## A write that stops after each of its steps: the one before it or the new one is read, never an older one.
func test_save_safe_5_a_write_stopped_at_every_step(t) -> void:
	_fresh()
	var p := TMP + "meta.json"
	var steps := [0]
	for aged in [false, true]:   # aged: the .old is swapped out as well
		var landed := false
		var n := 0
		while not landed and n < 12:
			WorldStore.gate = Callable()
			_put(p + ".old", "{\"n\": 1}")
			_put(p, "{\"n\": 2}")
			if aged:
				DirAccess.remove_absolute(p + ".old")
			_stop_after(n, steps)
			landed = WorldStore._write_atomic(p, "{\"n\": 3}")
			WorldStore.gate = Callable()
			var got := int(WorldStore.read_atomic(p).get("n", 0))
			t.check(got == 3 if landed else got >= 2, "aged %s, stop after step %d: %d is read" % [aged, n, got])
			t.check(WorldStore._write_atomic(p, "{\"n\": 4}") and int(WorldStore.read_atomic(p).get("n", 0)) == 4, "the next write lands")
			n += 1
		t.check(landed, "the walk reached the whole write")
	_done()

# --- 3: two windows in one world ---------------------------------------------------------------------

static func _other_takes(dir: String) -> void:
	_put(WorldLock.path(dir), JSON.stringify({"pid": OS.get_process_id(), "port": 0, "kind": "game", "started": int(Time.get_unix_time_from_system()), "exe": ""}))

func _lock_reset() -> void:
	WorldLock.own_pid = 0
	WorldLock.guard_ms = 5000
	WorldLock.wrote = Callable()
	WorldLock.looked = Callable()

## Another process's guard: its file in the guard folder.
static func _mark(dir: String, pid: int) -> String:
	DirAccess.make_dir_absolute(dir + WorldLock.GUARD)
	var p := dir + WorldLock.GUARD + "/%d-1" % pid
	_put(p, JSON.stringify({"pid": pid, "port": 0, "kind": "game", "started": 1, "exe": ""}))
	return p

func test_save_safe_3_the_lock_is_read_back(t) -> void:
	_fresh()
	WorldLock.own_pid = OTHER
	WorldLock.wrote = _other_takes   # another program writes in the same instant, after us
	var h := WorldLock.take(TMP, "game")
	t.check(int(h.get("pid", 0)) == OS.get_process_id(), "who does not find itself in the lock gives up (%s)" % [h])
	t.check(int(WorldLock.read(TMP).get("pid", 0)) == OS.get_process_id() and not WorldLock.release(TMP), "the other one keeps it")
	t.check(not DirAccess.dir_exists_absolute(TMP + WorldLock.GUARD), "no guard folder left")
	_lock_reset()
	_done()

func test_save_safe_3_a_crash_or_a_read_only_disk_keeps_nobody_out(t) -> void:
	_fresh()
	WorldLock.guard_ms = 100
	DirAccess.make_dir_absolute(TMP + WorldLock.GUARD)
	_put(WorldLock.path(TMP), JSON.stringify({"pid": DEAD, "port": 0, "kind": "game", "started": 1, "exe": ""}))
	t.check(WorldLock.take(TMP, "game").is_empty() and int(WorldLock.read(TMP).get("pid", 0)) == OS.get_process_id(), "a crash's lock and guard folder: taken over")
	t.check(not DirAccess.dir_exists_absolute(TMP + WorldLock.GUARD), "and the guard folder is gone")
	WorldLock.release(TMP)
	_put(TMP + WorldLock.GUARD, "")                       # no guard folder can be made
	DirAccess.make_dir_absolute(WorldLock.path(TMP))      # nor can the lock be written
	t.check(WorldLock.take(TMP, "game").is_empty(), "a lock that can't be written lets the player in")
	DirAccess.remove_absolute(TMP + WorldLock.GUARD)
	WorldLock.guard_ms = 5000
	t.check(WorldLock.take(TMP, "game").is_empty(), "... with a guard as well")
	t.check(not DirAccess.dir_exists_absolute(TMP + WorldLock.GUARD), "... and no guard is left")
	_lock_reset()
	_done()

func test_save_safe_3_waits_for_the_one_who_is_taking_it(t) -> void:
	_fresh()
	var dir := ProjectSettings.globalize_path(TMP)
	var mark := _mark(dir, OS.get_process_id())
	var th := Thread.new()
	th.start(func() -> void:
		OS.delay_msec(200)
		_other_takes(dir)
		DirAccess.remove_absolute(mark))
	WorldLock.own_pid = OTHER
	t.check(not WorldLock.take(TMP, "game").is_empty(), "the other one was first")
	th.wait_to_finish()
	_lock_reset()
	_done()

## Who stalls so long that another one threw its guard away and took the world must not write over that one's lock.
func test_save_safe_3_who_lost_the_guard_starts_over(t) -> void:
	for slow: bool in [false, true]:
		_fresh()
		WorldLock.own_pid = OTHER
		WorldLock.guard_ms = 80 if slow else 5000
		var calls := [0]
		WorldLock.looked = func(dir: String) -> void:
			calls[0] += 1
			if calls[0] > 1:
				return
			if slow:                              # (held too long: the other one is about to throw it away)
				OS.delay_msec(200)
			else:
				for n in WorldLock._marks(dir + WorldLock.GUARD):
					DirAccess.remove_absolute(dir + WorldLock.GUARD + "/" + n)
			_other_takes(dir)
		var h := WorldLock.take(TMP, "game")
		t.check(calls[0] == 1 and int(h.get("pid", 0)) == OS.get_process_id(), "slow %s: it gives way (%s, %d)" % [slow, h, calls[0]])
		t.check(int(WorldLock.read(TMP).get("pid", 0)) == OS.get_process_id(), "slow %s: the other one's lock stands" % slow)
		t.check(not DirAccess.dir_exists_absolute(TMP + WorldLock.GUARD), "slow %s: no guard left" % slow)
		_lock_reset()
	_done()

func test_save_safe_3_a_dead_ones_guard_goes_at_once(t) -> void:
	_fresh()
	_mark(TMP, DEAD)
	var t0 := Time.get_ticks_msec()
	t.check(WorldLock.take(TMP, "game").is_empty() and int(WorldLock.read(TMP).get("pid", 0)) == OS.get_process_id(), "a crash's guard: taken")
	var ms := Time.get_ticks_msec() - t0
	t.check(ms < 3500, "without the long wait (%d ms)" % ms)
	t.check(not DirAccess.dir_exists_absolute(TMP + WorldLock.GUARD), "and it is gone")
	WorldLock.release(TMP)
	DirAccess.make_dir_absolute(TMP + WorldLock.GUARD)
	t.check(WorldLock.take(TMP, "game").is_empty() and int(WorldLock.read(TMP).get("pid", 0)) == OS.get_process_id(), "an empty guard folder: taken")
	WorldLock.release(TMP)
	# a live one that never goes on: waited for, then thrown away
	_mark(TMP, OS.get_process_id())
	WorldLock.own_pid = OTHER
	WorldLock.guard_ms = 600
	t0 = Time.get_ticks_msec()
	t.check(WorldLock.take(TMP, "game").is_empty() and int(WorldLock.read(TMP).get("pid", 0)) == OTHER, "a stuck one keeps nobody out")
	ms = Time.get_ticks_msec() - t0
	t.check(ms >= 600, "but it had its time (%d ms)" % ms)
	t.check(not DirAccess.dir_exists_absolute(TMP + WorldLock.GUARD), "and no guard is left")
	_lock_reset()
	_done()

## Play and Create in the game itself.
func scene_test_save_safe_3_play_gives_up_before_it_loads(t) -> void:
	_fresh()
	var was: int = App.Session.mp_ui
	var m = App._game(t, TMP)
	var w := _world(m.world_store)
	var id: String = w[0]
	var dir: String = w[1]
	var x: Dictionary = w[2]
	_lay(dir, {"world.prev.json": x[5], "world.tmp.json": x[25]})
	WorldLock.own_pid = OTHER
	WorldLock.wrote = _other_takes
	t.check(not m.play_world(id) and not m.playing and m._lock_id == "", "two windows at once: this one does not open it")
	t.check(m.load_error == m.busy_line(WorldLock.read(dir)) and m.load_error != "", "and says so: '%s'" % m.load_error)
	t.check(not FileAccess.file_exists(dir + "world.json") and _text(dir + "world.tmp.json") == x[25], "nothing there was touched")
	var id2 := String(m.world_store.create_world("Safe Two", 99, Defs.Difficulty.CHILL, "").id)
	t.check(m._land_new_world(id2) != "" and not m.playing and not m.world_store.has_save(id2), "a new world: nothing lands either ('%s')" % m.load_error)
	_lock_reset()
	DirAccess.remove_absolute(WorldLock.path(dir))
	_lay(dir, {"world.json": "{ not json"})
	t.check(not m.play_world(id) and not FileAccess.file_exists(WorldLock.path(dir)), "a world that can't be read is let go")
	_lay(dir, {"world.prev.json": x[5], "world.tmp.json": x[25]})
	t.check(m.play_world(id) and m.playing and m._lock_id == id, "alone: it opens")
	t.check(int(WorldLock.read(dir).get("pid", 0)) == OS.get_process_id(), "and is held")
	App._end(m, was)
	_done()

# --- 4: a restore cut off half way -------------------------------------------------------------------

const AT := 1798394400
const B_META := "{\"name\": \"Now\"}"
const A_META := "{\"name\": \"Then\"}"
const B_MP := "{\"code\": \"NOW\", \"banned\": [], \"players\": {\"b\": 1}}"
const A_MP := "{\"code\": \"THEN\", \"banned\": [], \"players\": {\"a\": 1}}"

## The folder as it is before the restore: the world of now (tick 40) and one backup (tick 5). Returns the backup's name.
func _before(dir: String, x: Dictionary, with_mp := true) -> String:
	WorldStore.gate = Callable()
	WorldStore._remove_tree(dir)
	var name := Backup.name_of(AT)
	DirAccess.make_dir_recursive_absolute(Backup.root(dir) + name)
	for f in [["world.json", x[40], x[5]], ["meta.json", B_META, A_META], ["mp.json", B_MP, A_MP]]:
		if with_mp or f[0] != "mp.json":
			_put(dir + f[0], f[1])
		_put(Backup.root(dir) + name + "/" + f[0], f[2])
	return name

## "now", "now, no mp.json", "then", or what else the three files are.
func _which(dir: String) -> String:
	var a := [_tick(dir + "world.json"), String(WorldStore._json(dir + "meta.json").get("name", "")), WorldStore._json(dir + "mp.json").get("players", {}).keys()]
	return {str([40, "Now", ["b"]]): "now", str([40, "Now", []]): "now, no mp.json", str([5, "Then", ["a"]]): "then"}.get(str(a), str(a))

static func _files(dir: String) -> Dictionary:
	var d := {}
	for f in DirAccess.get_files_at(dir):
		d[f] = _text(dir + f)
	return d

## The next start after each step a restore, and then the undoing of it, can be cut off at.
func test_save_safe_4_a_restore_stopped_at_every_step(t) -> void:
	var st = _fresh()
	var w := _world(st)
	var dir: String = w[1]
	for with_mp in [true, false]:
		var now := "now" if with_mp else "now, no mp.json"
		var steps := [0]
		var whole := false
		var n := 0
		var mixed := 0
		while not whole and n < 40:
			var name := _before(dir, w[2], with_mp)
			_stop_after(n, steps)
			var r := Backup.restore(dir, name, AT + 60)
			whole = steps[0] <= n
			WorldStore.gate = Callable()
			var cut := _files(dir)
			var raw := _which(dir)
			mixed += int(not raw in [now, "then"])
			var u := Backup.undo_restore(dir)
			t.check(u.error == "" and _which(dir) == ("then" if r.error == "" else now), "mp %s, stop after step %d (restore said '%s'): the next start has %s, was %s ('%s')" % [with_mp, n, r.error, _which(dir), raw, u.error])
			t.check(with_mp or r.error == "" or not FileAccess.file_exists(dir + "mp.json"), "no mp.json before: none after the undo")
			var left := Array(DirAccess.get_files_at(dir)).filter(func(f): return f.contains(".restore") or f.contains(".before") or f.begins_with("restore."))
			t.check(left.is_empty(), "nothing left lying: %s" % [left])
			# the undoing is cut off too
			var k := 0
			var undone := false
			while not undone and k < 30:
				for f in DirAccess.get_files_at(dir):
					DirAccess.remove_absolute(dir + f)
				for f in cut:
					_put(dir + f, cut[f])
				_stop_after(k, steps)
				Backup.undo_restore(dir)
				undone = steps[0] <= k
				WorldStore.gate = Callable()
				t.check(Backup.undo_restore(dir).error == "" and _which(dir) == ("then" if r.error == "" else now), "mp %s, restore cut at %d, its undo at %d: %s" % [with_mp, n, k, _which(dir)])
				k += 1
			n += 1
		t.check(whole and n >= 8 and mixed > 0, "the walk reached the whole restore (%d steps, %d of them a mix on the disk)" % [n, mixed])
	_done()

func test_save_safe_4_one_file_that_will_not_go(t) -> void:
	var st = _fresh()
	var w := _world(st)
	var dir: String = w[1]
	for file in ["mp.json", "meta.json", "world.json"]:
		var name := _before(dir, w[2])
		var once := [true]
		WorldStore.gate = func(op: String, from: String, to: String) -> bool:
			if op != "move" or to.get_file() != file or not from.ends_with(Backup.NEW) or not once[0]:
				return true
			once[0] = false
			DirAccess.remove_absolute(to)   # (Windows takes the old one away first)
			return false
		var r := Backup.restore(dir, name, AT + 60)
		t.check(not once[0] and r.error.contains("the world is as it was") and _which(dir) == "now", "%s once: '%s', the files are %s" % [file, r.error, _which(dir)])
		name = _before(dir, w[2])
		_rough(file)
		r = Backup.restore(dir, name, AT + 60)
		t.check(r.error != "", "%s never goes: told ('%s')" % [file, r.error])
		WorldStore.gate = Callable()
		t.check(Backup.undo_restore(dir).error == "" and _which(dir) == "now", "%s: the next start has %s" % [file, _which(dir)])
	_done()

## A restore cut off after its first swaps, then: an older build played on; or restore.json itself is unreadable.
func test_save_safe_4_an_odd_journal(t) -> void:
	var st = _fresh()
	var w := _world(st)
	var dir: String = w[1]
	var x: Dictionary = w[2]
	_cut_restore(dir, x)
	t.check(not _which(dir) in ["now", "then"], "a mix on the disk: %s" % _which(dir))
	_put(dir + "world.json", x[25])
	var u := Backup.undo_restore(dir)
	t.check(u.error == "" and _tick(dir + "world.json") == 25, "a save made since stays (tick %d)" % _tick(dir + "world.json"))
	_cut_restore(dir, x)
	_put(dir + Backup.JOURNAL, "{cut")
	u = Backup.undo_restore(dir)
	t.check(u.error == "" and _which(dir) == "now", "an unreadable restore.json: %s" % _which(dir))
	_done()

## mp.json stands only as .old or .tmp (a write was cut off), or as the copy of the last save: still today's bans and code.
func test_save_safe_4_the_bans_of_now_win(t) -> void:
	var st = _fresh()
	var w := _world(st)
	var dir: String = w[1]
	var now_mp := "{\"code\": \"NOW\", \"banned\": [\"new\"], \"players\": {\"b\": 1}}"
	for file in ["mp.json", "mp.json.old", "mp.json.tmp", Backup.MP_PREV]:
		var name := _before(dir, w[2], false)
		_put(dir + file, now_mp)
		_put(Backup.root(dir) + name + "/mp.json", "{\"code\": \"THEN\", \"banned\": [\"forgiven\"], \"players\": {\"a\": 1}}")
		var r := Backup.restore(dir, name, AT + 60)
		var d := WorldStore._json(dir + "mp.json")
		t.check(r.error == "" and _which(dir) == "then", "%s: restored ('%s', %s)" % [file, r.error, _which(dir)])
		t.check(d.get("banned") == ["new"], "%s: banned are %s" % [file, d.get("banned")])
		t.check(d.get("code") == "NOW", "%s: the code is the backup's" % file)
		t.check(_text(Backup.root(dir) + r.kept + "/mp.json") == now_mp, "%s: the kept copy of now has it too" % file)
	_done()

## The copy next to the file is damaged and the one in the kept backup can not be copied (a full disk): the world stays shut
## until it can, and never opens with the backup's records.
func test_save_safe_4_a_file_that_can_not_come_back_yet(t) -> void:
	var st = _fresh()
	var w := _world(st)
	var dir: String = w[1]
	_cut_restore(dir, w[2])
	_put(dir + "meta.json" + Backup.BEFORE, "{cut")
	WorldStore.gate = func(op: String, _from: String, _to: String) -> bool: return op != "copy"
	for i in 2:
		var u := Backup.undo_restore(dir)
		t.check(u.error.contains("meta.json") and FileAccess.file_exists(dir + Backup.JOURNAL), "try %d: told, and restore.json stays (%s)" % [i, u])
	WorldStore.gate = Callable()
	var v := Backup.undo_restore(dir)
	t.check(v.error == "" and _which(dir) == "now", "room again: %s (%s)" % [_which(dir), v])
	_cut_restore(dir, w[2])   # no copy left anywhere: told, and the world opens
	_put(dir + "meta.json" + Backup.BEFORE, "{cut")
	WorldStore._remove_tree(Backup.root(dir) + Backup.names(dir)[0])
	v = Backup.undo_restore(dir)
	t.check(v.error == "" and v.note.contains("meta.json could not be put back") and _tick(dir + "world.json") == 40, "no copy left: %s" % [v])
	_done()

## An older build played on after the restore was cut off, with a restore.json that can be read or not: no file of the world is
## touched, those from before the restore are kept, and that is told once. Also when this is cut off after each of its steps.
func test_save_safe_4_played_on_since(t) -> void:
	var st = _fresh()
	var w := _world(st)
	var dir: String = w[1]
	var x: Dictionary = w[2]
	for journal in ["whole", "cut"]:
		for file in ["world.json", "mp.json"]:
			var text: String = x[25] if file == "world.json" else "{\"code\": \"LATER\", \"banned\": [\"later\"], \"players\": {}}"
			var steps := [0]
			var whole := false
			var n := 0
			while not whole and n < 20:
				_cut_restore(dir, x)
				if journal == "cut":
					_put(dir + Backup.JOURNAL, "{cut")
				_put(dir + file, text)
				var was := [_text(dir + "world.json"), _text(dir + "meta.json"), _text(dir + "mp.json")]
				_stop_after(n, steps)
				var u := Backup.undo_restore(dir)
				whole = steps[0] <= n
				WorldStore.gate = Callable()
				if not whole:
					u = Backup.undo_restore(dir)
				var tag := "journal %s, %s written since, stop after step %d" % [journal, file, n]
				t.check(u.error == "" and was == [_text(dir + "world.json"), _text(dir + "meta.json"), _text(dir + "mp.json")], "%s: the world stays as it is (%s, '%s')" % [tag, _which(dir), u.error])
				var kept := []
				for f in DirAccess.get_files_at(dir):
					if f.contains(Backup.BEFORE + "-"):
						kept.append(_text(dir + f))
				t.check(kept.size() == 3 and x[40] in kept and B_META in kept and B_MP in kept, "%s: the files from before are kept (%d of 3)" % [tag, kept.size()])
				if whole:
					t.check(u.note.contains("it stays as it is") and not u.note.contains("\n"), "%s: told in one line: '%s'" % [tag, u.note])
				var v := Backup.undo_restore(dir)
				t.check(v.note == "" and v.error == "" and not FileAccess.file_exists(dir + Backup.LEAVE), "%s: the next start is quiet (%s)" % [tag, v])
				n += 1
			t.check(whole and n >= 5, "the walk reached all of it (%d steps)" % n)
	_done()

## Leaves a restore cut off before world.json is swapped.
func _cut_restore(dir: String, x: Dictionary) -> void:
	var name := _before(dir, x)
	var dead := [false]
	WorldStore.gate = func(op: String, from: String, to: String) -> bool:
		if op == "move" and to.get_file() == "world.json" and from.ends_with(Backup.NEW):
			dead[0] = true
		return not dead[0]
	Backup.restore(dir, name, AT + 60)
	WorldStore.gate = Callable()

## The same with a real meta.json and no mp.json (the game reads more in them than this file writes).
func _cut_real(dir: String, x: Dictionary, meta: String) -> void:
	_cut_restore(dir, x)
	_put(dir + "meta.json", meta)
	_put(dir + "meta.json" + Backup.BEFORE, meta)
	for f in ["mp.json", "mp.json" + Backup.BEFORE]:
		DirAccess.remove_absolute(dir + f)
	_put(dir + "world.json", x[5])   # (the backup's world had gone in)
	_put(dir + Backup.JOURNAL, "{cut")

## The next start itself: the game's Play, and a server.
func scene_test_save_safe_4_the_next_start_undoes_it(t) -> void:
	_fresh()
	var was: int = App.Session.mp_ui
	var m = App._game(t, TMP)
	var w := _world(m.world_store)
	var id: String = w[0]
	var dir: String = w[1]
	var meta := _text(dir + "meta.json")
	_cut_real(dir, w[2], meta)
	t.check(m.play_world(id) and int(m.sim.tick) == 40, "Play has the world of now (tick %d, '%s')" % [m.sim.tick if m.sim != null else -1, m.load_error])
	t.check(not FileAccess.file_exists(dir + Backup.JOURNAL), "and the restore is cleared away")
	App._end(m, was)   # (it deletes the worlds of this game)
	DirAccess.make_dir_recursive_absolute(dir)
	_cut_real(dir, w[2], meta)
	var sm = App._server(t, TMP, ["--server", id, "--port=%d" % App.free_port()])
	var s = sm.server
	t.check(s != null and s.state == "ready" and int(s.sim.tick) >= 40, "a server has it too (%s, '%s')" % [s.state if s != null else "", s.why if s != null else ""])
	if s != null and s.net != null:
		s.net.log_lines = false
	App._drop_server(t, sm)
	_done()

## Lane bid-order: the title page writes into a world whose restore was cut off. The restore is undone first, so the name goes
## into the meta.json of now and the next start finds the world of now whole.
func test_save_safe_4_renamed_after_a_cut_off_restore(t) -> void:
	var st = _fresh()
	var w := _world(st)
	var id: String = w[0]
	var dir: String = w[1]
	var meta := _text(dir + "meta.json")
	for real: bool in [true, false]:
		if real:
			_cut_real(dir, w[2], meta)
		else:
			_cut_restore(dir, w[2])
		t.check(FileAccess.file_exists(dir + Backup.JOURNAL), "setup: a restore was cut off")
		t.check(st.rename_world(id, "New"), "real files %s: renamed" % real)
		t.check(not FileAccess.file_exists(dir + Backup.JOURNAL) and not FileAccess.file_exists(WorldLock.path(dir)), "real files %s: the restore is cleared away and nobody holds the world" % real)
		var u := Backup.undo_restore(dir)
		t.check(u.error == "" and u.note == "", "real files %s: nothing is left for the next start (%s)" % [real, u])
		t.check(_tick(dir + "world.json") == 40 and String(st.world_meta(id).name) == "New", "real files %s: the world of now under its new name (tick %d, '%s')" % [real, _tick(dir + "world.json"), st.world_meta(id).name])
	_done()

## Refused, and not a file touched: another process has the world; or the undoing can not be finished now.
func test_save_safe_4_not_renamed_while_it_may_not_be(t) -> void:
	var st = _fresh()
	var w := _world(st)
	var id: String = w[0]
	var dir: String = w[1]
	_cut_restore(dir, w[2])
	var was := _all(dir)
	WorldLock.own_pid = OTHER
	_other_takes(dir)
	t.check(not st.rename_world(id, "New"), "somebody else has the world: refused")
	t.check(int(WorldLock.read(dir).get("pid", 0)) == OS.get_process_id(), "and he keeps it")
	_lock_reset()
	DirAccess.remove_absolute(WorldLock.path(dir))
	t.check(_all(dir) == was and FileAccess.file_exists(dir + Backup.JOURNAL), "no file changed: %s" % str(DirAccess.get_files_at(dir)))
	t.check(WorldLock.take(dir, "game").is_empty() and st.rename_world(id, "Mine"), "a world this game holds: renamed")
	t.check(int(WorldLock.read(dir).get("pid", 0)) == OS.get_process_id() and WorldLock.release(dir, "game"), "and it still holds it")
	_cut_restore(dir, w[2])
	_put(dir + "meta.json" + Backup.BEFORE, "{cut")
	var meta := _text(dir + "meta.json")
	WorldStore.gate = func(op: String, _from: String, _to: String) -> bool: return op != "copy"
	t.check(not st.rename_world(id, "New"), "the undoing can not be finished: refused")
	WorldStore.gate = Callable()
	t.check(_text(dir + "meta.json") == meta and FileAccess.file_exists(dir + Backup.JOURNAL) and not FileAccess.file_exists(WorldLock.path(dir)), "the name is as it was, restore.json stays, nobody holds the world")
	t.check(st.rename_world(id, "New") and _tick(dir + "world.json") == 40, "room again: renamed, the world of now")
	_done()

## The page's PvP switch, written before a server starts on the world.
func test_save_safe_4_pvp_after_a_cut_off_restore(t) -> void:
	var st = _fresh()
	var w := _world(st)
	var id: String = w[0]
	var dir: String = w[1]
	_cut_restore(dir, w[2])
	_put(dir + "world.json", w[2][5])
	_put(dir + "mp.json", A_MP)      # (the backup's had gone in)
	_put(dir + Backup.JOURNAL, "{cut")
	var m = TitleMenu.new()
	m.store = st
	m.host_pvp = not m.saved_pvp(id)
	var on: bool = m.host_pvp
	m.save_pvp_for_server(id)
	t.check(m.saved_pvp(id) == on and _text(dir + "mp.json").contains("NOW"), "the switch is in the mp.json of now: %s" % _text(dir + "mp.json"))
	var u := Backup.undo_restore(dir)
	t.check(u.error == "" and u.note == "" and _tick(dir + "world.json") == 40 and String(st.world_meta(id).name) == "Now", "and the world is the one of now (tick %d, %s)" % [_tick(dir + "world.json"), u])
	t.check(not FileAccess.file_exists(WorldLock.path(dir)), "nobody holds it: the server can start")
	m.free()
	_done()

static func _all(dir: String) -> Dictionary:
	var out := {}
	for f in DirAccess.get_files_at(dir):
		out[f] = FileAccess.get_md5(dir + f)
	return out
