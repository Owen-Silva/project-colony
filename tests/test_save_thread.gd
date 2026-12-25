extends RefCounted
## Lane join-hitch: the running server's save is written on a thread of its own (WorldStore.save_sim_start).
## Auto-discovered by tests/run_tests.gd. Files only under user://test_tmp/<pid>/, removed afterwards.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Commands = preload("res://sim/commands.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const Lockstep = preload("res://net/lockstep.gd")
const WorldStore = preload("res://game/world_store.gd")
const App = preload("res://tests/test_server_app.gd")
const Bot = preload("res://tests/lockstep_bot.gd")

var TMP := "user://test_tmp/%d/save_thread/" % OS.get_process_id()

func _fresh():
	if DirAccess.dir_exists_absolute(TMP):
		WorldStore._remove_tree(TMP)
	DirAccess.make_dir_recursive_absolute(TMP)
	return WorldStore.new(TMP)

## [world id, a sim walked a few steps in]
func _world(st) -> Array:
	var meta: Dictionary = st.create_world("Threaded", 4242, Defs.Difficulty.CHILL, "")
	var s = Sim.new()
	s.new_game(4242)
	s.enqueue(Commands.move(s.tick, 1, 0))
	for i in 120:
		s.step()
	return [String(meta.get("id", "")), s]

static func _read(path: String) -> String:
	return FileAccess.get_file_as_string(path)

static func _tick(path: String) -> int:
	return WorldStore._save_tick(path)

## The text without the wall clock second it was made in.
static func _same(text: String) -> String:
	var r := RegEx.create_from_string("\"saved_at\":\\d+")
	return r.sub(text, "\"saved_at\":0")

func test_save_thread_writes_the_world_as_it_was(t) -> void:
	var st = _fresh()
	var w := _world(st)
	var s = w[1]
	var dir: String = st.world_dir(w[0])
	var want := _same(SaveSystem.to_json(s, 1))
	var h: int = Lockstep.state_hash(s)
	t.check(st.save_sim_start(w[0], s, 1) == "", "started")
	for i in 300:   # (the world goes on while its save is written)
		s.step()
	var r: Dictionary = st.save_wait()
	t.check(r.get("error", "?") == "" and r.get("id", "") == w[0], "landed (%s)" % [r])
	var got := _read(dir + "world.json")
	t.check(got.length() > 1000 and _same(got) == want, "the file is the world of the step it was asked at (%d / %d chars)" % [got.length(), want.length()])
	var b = Sim.new()
	t.check(st.load_sim(w[0], b) == "" and st.load_note == "" and Lockstep.state_hash(b) == h, "and loads as that world")
	t.check(int(st.world_meta(w[0]).get("last_played", 0)) > 0 and not st.save_busy(), "meta written, nothing left running")
	t.check(st.save_wait().is_empty() and st.save_poll().is_empty(), "told once")
	t.check(FileAccess.file_exists(dir + "world.day%d.json" % int(b.day)), "with the day's copy")
	WorldStore._remove_tree(TMP)

func test_save_thread_saves_never_overlap(t) -> void:
	var st = _fresh()
	var w := _world(st)
	var s = w[1]
	var dir: String = st.world_dir(w[0])
	var ticks: Array = []
	for i in 3:   # each start waits for the one before it
		ticks.append(int(s.tick))
		t.check(st.save_sim_start(w[0], s, 1) == "", "start %d" % i)
		s.step()
	t.check(st.save_busy(), "the last one runs")
	ticks.append(int(s.tick))
	t.check(st.save_sim(w[0], s, 1) == "", "a save in the frame waits for it, then lands")
	t.check(not st.save_busy(), "nothing runs after it")
	t.check(_tick(dir + "world.json") == ticks[3] and _tick(dir + "world.prev.json") == ticks[2],
		"the newest two are kept in order (%d, %d of %s)" % [_tick(dir + "world.json"), _tick(dir + "world.prev.json"), ticks])
	t.check(not FileAccess.file_exists(dir + "world.tmp.json"), "no part file left")
	s.step()
	t.check(st.save_sim_start(w[0], s, 1) == "", "started, and the store dropped at once")
	st = null
	t.check(_tick(dir + "world.json") == int(s.tick), "it still landed whole")
	WorldStore._remove_tree(TMP)

## What a killed save can leave on disk, at each point of the write: the newest whole world loads.
func test_save_thread_killed_halfway_loads_the_last_good_world(t) -> void:
	var st = _fresh()
	var w := _world(st)
	var s = w[1]
	var id := String(w[0])
	var dir: String = st.world_dir(id)
	t.check(st.save_sim(id, s, 1) == "", "the good save")
	var good := int(s.tick)
	var h: int = Lockstep.state_hash(s)
	var old := _read(dir + "world.json")
	for i in 60:
		s.step()
	var new_text := SaveSystem.to_json(s, 1)
	for part in [0.0, 0.01, 0.5, 0.999, 1.0]:
		_put(dir + "world.tmp.json", new_text.left(int(new_text.length() * part)))
		_put(dir + "world.json", old)
		_loads(t, st, id, good, h, "%d%% of the part file written" % int(part * 100.0))
	_put(dir + "world.tmp.json", new_text)   # between the two renames
	_put(dir + "world.prev.json", old)
	DirAccess.remove_absolute(dir + "world.json")
	_loads(t, st, id, int(s.tick), Lockstep.state_hash(s), "the old one set aside, the new one not in place")
	_put(dir + "world.json", new_text)       # swapped; the day copy and meta.json not written
	_put(dir + "world.prev.json", old)
	_loads(t, st, id, int(s.tick), Lockstep.state_hash(s), "the new one in place")
	t.check(st.save_sim_start(id, s, 1) == "" and st.save_wait().error == "", "and it saves again after")
	WorldStore._remove_tree(TMP)

static func _put(path: String, text: String) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(text)
	f.close()

func _loads(t, st, id: String, tick: int, h: int, what: String) -> void:
	var b = Sim.new()
	var err: String = st.load_sim(id, b)
	t.check(err == "" and int(b.tick) == tick and Lockstep.state_hash(b) == h, "%s: tick %d, want %d (%s)" % [what, int(b.tick), tick, err])

func test_save_thread_a_failed_save_says_so(t) -> void:
	var st = _fresh()
	var w := _world(st)
	var id := String(w[0])
	var dir: String = st.world_dir(id)
	t.check(st.save_sim(id, w[1], 1) == "", "the good save")
	var was := _read(dir + "world.json")
	DirAccess.make_dir_recursive_absolute(dir + "world.tmp.json")   # (a folder in the way: the file can't be written)
	w[1].step()
	t.check(st.save_sim_start(id, w[1], 1) == "", "started")
	t.check(String(st.save_wait().get("error", "")).begins_with("cannot write"), "the reason comes back")
	t.check(_read(dir + "world.json") == was, "the last good save is untouched")
	t.check(st.save_sim_start("no-such-world", w[1], 1) != "" and not st.save_busy(), "no such world: said at once")
	WorldStore._remove_tree(TMP)

## A started save whose thread is over and gave `got` back, with no new file (null: what a script error leaves).
static func _broke_off(st, id: String, day: int, got) -> void:
	st._saving = st._job(id, day)
	st._thread = Thread.new()
	st._thread.start(func(): return got)

func test_save_thread_a_writer_that_breaks_off(t) -> void:
	var st = _fresh()
	var w := _world(st)
	var id := String(w[0])
	var dir: String = st.world_dir(id)
	t.check(st.save_sim(id, w[1], 1) == "", "the good save")
	var was := _read(dir + "world.json")
	var meta := _read(dir + "meta.json")
	w[1].step()
	for got in [null, ""]:
		_broke_off(st, id, int(w[1].day), got)
		var r: Dictionary = st.save_wait()
		t.check(String(r.get("error", "")) != "" and r.get("id", "") == id, "%s: it did not land, and says so (%s)" % [var_to_str(got), r])
		t.check(not st.save_busy(), "%s: nothing is left running" % var_to_str(got))
		t.check(_read(dir + "world.json") == was and _read(dir + "meta.json") == meta, "%s: the last good save is untouched" % var_to_str(got))
	t.check(st.save_sim_start(id, w[1], 1) == "" and st.save_wait().get("error", "?") == "", "the next one lands")
	t.check(_tick(dir + "world.json") == int(w[1].tick), "with the world as it is")
	WorldStore._remove_tree(TMP)

## The running server after such a save: "autosave failed" with a reason, the old file kept, and it goes on saving.
func scene_test_save_thread_server_writer_breaks_off(t) -> void:
	var dir: String = App._tmp(t) + "save_thread_broke/"
	var store = WorldStore.new(dir + "worlds/")
	var id := String(store.create_world("Srv Broke", 1357, Defs.Difficulty.CHILL, "").get("id", ""))
	var file: String = store.world_dir(id) + "world.json"
	var m = App._server(t, dir, ["--server", id, "--port=%d" % App.free_port()])
	var s = m.server
	t.check(s.state == "ready" and s.saves == 1, "up (%s)" % s.why)
	if s.net == null:
		App._drop_server(t, m)
		return
	s.net.log_lines = false
	var was := _read(file)
	s.live_sim().step()
	_broke_off(m.world_store, id, int(s.live_sim().day), null)
	s._saving_why = "a test"
	s._collect(true)
	t.check(s.save_error != "", "it knows the save failed: '%s'" % s.save_error)
	t.check(s._saving_why == null and not m.world_store.save_busy(), "and waits for it no longer")
	t.check(was.length() > 1000 and _read(file) == was, "the old save is kept")
	s._save_start("")
	s._collect(true)
	t.check(s.save_error == "" and _tick(file) == int(s.live_sim().tick), "the next save lands ('%s')" % s.save_error)
	App._drop_server(t, m)
	store.delete_world(id)

## A world late in a game (tools/qa/join_worlds): buildings, war, trade, everything a save holds.
static func _late():
	var raw := FileAccess.get_file_as_bytes("res://tools/qa/join_worlds/save_last.json.zst")
	var s = Sim.new()
	return s if SaveSystem.from_json(raw.decompress(16 << 20, FileAccess.COMPRESSION_ZSTD).get_string_from_utf8(), s) == "" else null

## Writes into every array and dictionary under v, the packed ones too; n counts them. (Untyped: a packed array in a
## typed variable would be a copy.)
static func _scribble(v, n: Dictionary) -> void:
	match typeof(v):
		TYPE_DICTIONARY:
			for k in v.keys():
				_scribble(v[k], n)
			if not v.is_typed():
				v["scribble"] = 1
			n["dicts"] = int(n.get("dicts", 0)) + 1
		TYPE_ARRAY:
			for x in v:
				_scribble(x, n)
			v.resize(v.size() + 1)
			n["arrays"] = int(n.get("arrays", 0)) + 1
		TYPE_PACKED_BYTE_ARRAY, TYPE_PACKED_INT32_ARRAY, TYPE_PACKED_INT64_ARRAY, TYPE_PACKED_FLOAT32_ARRAY, \
		TYPE_PACKED_FLOAT64_ARRAY, TYPE_PACKED_STRING_ARRAY, TYPE_PACKED_VECTOR2_ARRAY, TYPE_PACKED_COLOR_ARRAY:
			v.resize(v.size() + 1)
			n["packed"] = int(n.get("packed", 0)) + 1

## What a thread writes is its own: the live world never changes it, and nothing in it is the live world's.
func test_save_thread_the_copy_is_its_own(t) -> void:
	for which in ["new", "late"]:
		var s = _world(_fresh())[1] if which == "new" else _late()
		t.check(s != null, which + ": the world loads")
		if s == null:
			continue
		var copy := SaveSystem.to_save_copy(s, 1)
		var was := SaveSystem.to_text(copy)
		var tick := int(s.tick)
		var bot := Bot.new(0)
		for i in 60:   # a turn of the bot's orders before each step: building, walking, workers, roads
			bot.act(s, 60 + i * 5)
			s.step()
		t.check(int(s.tick) == tick + 60, "%s: 60 steps ran (%d)" % [which, int(s.tick) - tick])
		t.check(_same(SaveSystem.to_json(s, 1)) != _same(was), which + ": the world went on")
		t.check(SaveSystem.to_text(copy) == was, which + ": the copy did not")
		var now := _same(SaveSystem.to_json(s, 1))
		var h: int = Lockstep.state_hash(s)
		var n := {}
		_scribble(SaveSystem.to_save_copy(s, 1), n)
		print("save copy, %s world: written into %s" % [which, n])
		t.check(int(n.get("dicts", 0)) > 10 and int(n.get("arrays", 0)) > 10, "%s: it was written into everywhere %s" % [which, n])
		t.check(_same(SaveSystem.to_json(s, 1)) == now and Lockstep.state_hash(s) == h, which + ": the live world has none of it")
	WorldStore._remove_tree(TMP)

## The server: its timed save is written while it runs; Stop waits for that one, then saves the world as it is.
func scene_test_save_thread_server(t) -> void:
	var dir: String = App._tmp(t) + "save_thread_srv/"
	var store = WorldStore.new(dir + "worlds/")
	var id := String(store.create_world("Srv Thread", 1357, Defs.Difficulty.CHILL, "").get("id", ""))
	var wd: String = store.world_dir(id)
	var m = App._server(t, dir, ["--server", id, "--port=%d" % App.free_port()])
	var s = m.server
	t.check(s.state == "ready" and s.saves == 1, "up (%s)" % s.why)
	if s.net == null:
		App._drop_server(t, m)
		return
	s.net.log_lines = false
	s._save_start("a test")
	t.check(s.saves == 2 and m.world_store.save_busy(), "a save is being written")
	s._colonies = -1   # (a colony landed meanwhile: it asks for the next save)
	s._process(0.0)
	t.check(s.saves == 2 or s._saving_why == "a new colony landed", "the next one never starts beside it (saves %d)" % s.saves)
	for i in 600:
		if s.saves == 3 and s._saving_why == null:
			break
		await t.process_frame
		if s.saves == 3 and s._saving_why == null:
			break
		s._process(0.0)
	t.check(s.saves == 3 and s._saving_why == null and s.save_error == "", "it is made after, and both landed (saves %d, '%s')" % [s.saves, s.save_error])
	s.sim.step()
	s._save_start("")
	s.live_sim().step()
	var tick := int(s.live_sim().tick)
	s.stop()
	t.check(s.saves == 5 and s.save_error == "" and not m.world_store.save_busy(), "Stop waits for it and saves (saves %d)" % s.saves)
	t.check(_tick(wd + "world.json") == tick and _tick(wd + "world.prev.json") == tick - 1, "both on disk, newest last")
	App._drop_server(t, m)
	store.delete_world(id)
