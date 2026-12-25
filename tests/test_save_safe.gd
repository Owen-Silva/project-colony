extends RefCounted
## Lane save-safe: a save, a write or a restore that stops half way never costs the player a world. Auto-discovered by
## tests/run_tests.gd. Files only under user://test_tmp/<pid>/save_safe/, removed afterwards.
## "It stops here" is WorldStore.gate: from step n on every move, copy and delete fails, which leaves the files a crash
## at that step leaves. _rough does what Windows does: the move takes the old file away first, then fails.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const WorldStore = preload("res://game/world_store.gd")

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
