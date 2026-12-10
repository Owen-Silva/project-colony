extends RefCounted
## Lane mp-backups: daily world backups (world.day<N>.json, newest KEEP_DAYS days kept) in game/world_store.gd.
## Auto-discovered by tests/run_tests.gd. Files only under user://test_tmp/<pid>/worlds_test_backups/, removed afterwards.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const WorldStore = preload("res://game/world_store.gd")

var TMP := "user://test_tmp/%d/" % OS.get_process_id()
var ROOT := TMP + "worlds_test_backups/"

func _init() -> void:
	DirAccess.make_dir_recursive_absolute(TMP)

func _fresh():
	if DirAccess.dir_exists_absolute(ROOT):
		WorldStore._remove_tree(ROOT)
	return WorldStore.new(ROOT)

func _new_world(st, name: String) -> Array:
	var meta: Dictionary = st.create_world(name, 4242, Defs.Difficulty.CHILL, "")
	var s = Sim.new()
	s.new_game(4242)
	return [String(meta.get("id", "")), s]

## The world.day* files in dir, sorted.
static func _backups(dir: String) -> Array:
	var out: Array = []
	for f in DirAccess.get_files_at(dir):
		if f.begins_with("world.day"):
			out.append(f)
	out.sort()
	return out

static func _tick_of(path: String) -> int:
	var d = JSON.parse_string(FileAccess.get_file_as_string(path))
	return int(d["sim"]["tick"]) if d is Dictionary and d.get("sim") is Dictionary else -1

static func _write(path: String, text: String) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f != null:
		f.store_string(text)
		f.close()

## Saves sim once on each day 1..last (one step between saves so each save differs). "" or the first error.
static func _save_days(st, id: String, s, last: int) -> String:
	for d in range(1, last + 1):
		s.day = d
		s.step()
		var err: String = st.save_sim(id, s, 1)
		if err != "":
			return "day %d: %s" % [d, err]
	return ""

func test_backups_keep_the_seven_highest_days(t) -> void:
	var st = _fresh()
	var w := _new_world(st, "Backups")
	var id := String(w[0])
	t.check(id != "", "create_world failed")
	var dir: String = st.world_dir(id)
	t.check(_save_days(st, id, w[1], 9) == "", "a save failed")
	var want: Array = []
	for d in range(3, 10):
		want.append("world.day%d.json" % d)
	var got := _backups(dir)
	t.check(got == want, "backups after days 1..9: %s" % [got])
	for d in range(3, 10):
		var l = Sim.new()
		var err: String = WorldStore._load_checked(dir + "world.day%d.json" % d, l)
		t.check(err == "" and int(l.day) == d, "world.day%d.json: '%s', day %d" % [d, err, int(l.day)])
	WorldStore._remove_tree(ROOT)

func test_backups_once_per_day_and_rotation_unchanged(t) -> void:
	var st = _fresh()
	var w := _new_world(st, "Same Day")
	var id := String(w[0])
	var s = w[1]
	var dir: String = st.world_dir(id)
	s.day = 2
	var ticks: Array = []
	for i in 3:
		s.step()
		t.check(st.save_sim(id, s, 1) == "", "save %d failed" % i)
		ticks.append(int(s.tick))
	t.check(_backups(dir) == ["world.day2.json"], "same-day backups: %s" % [_backups(dir)])
	t.check(_tick_of(dir + "world.day2.json") == ticks[0], "the day backup was rewritten by a later save that day")
	t.check(_tick_of(dir + "world.json") == ticks[2], "world.json is not the latest save")
	t.check(_tick_of(dir + "world.prev.json") == ticks[1], "world.prev.json is not the save before it")
	t.check(not FileAccess.file_exists(dir + "world.tmp.json"), "world.tmp.json left behind")
	var l = Sim.new()
	t.check(st.load_sim(id, l) == "" and int(l.tick) == ticks[2] and st.load_note == "", "load after backups: note '%s'" % st.load_note)
	# A new day backs up again; the next save that day does not.
	s.day = 3
	s.step()
	st.save_sim(id, s, 1)
	var t3 := int(s.tick)
	s.step()
	st.save_sim(id, s, 1)
	t.check(_backups(dir) == ["world.day2.json", "world.day3.json"], "after day 3: %s" % [_backups(dir)])
	t.check(_tick_of(dir + "world.day3.json") == t3, "day 3 backup is not the first day-3 save")
	WorldStore._remove_tree(ROOT)

func test_backups_prune_never_touches_other_files(t) -> void:
	var st = _fresh()
	var w := _new_world(st, "Foreign")
	var id := String(w[0])
	var dir: String = st.world_dir(id)
	var foreign := ["world.unread-1.json", "world.unsaved-2.json", "world.day.json", "world.day-1.json",
		"world.day1.json.bak", "world.dayx.json", "world.day+1.json"]
	for f in foreign:
		_write(dir + f, "{}")
	t.check(_save_days(st, id, w[1], 9) == "", "a save failed")
	for f in foreign:
		t.check(FileAccess.file_exists(dir + f), "pruning deleted %s" % f)
	for f in ["world.json", "world.prev.json", "meta.json"]:
		t.check(FileAccess.file_exists(dir + f), "%s missing after pruning" % f)
	t.check(not FileAccess.file_exists(dir + "world.day1.json") and not FileAccess.file_exists(dir + "world.day2.json"),
		"old day backups not pruned")
	t.check(WorldStore._backup_day_of("world.day12.json") == 12 and WorldStore._backup_day_of("world.day0.json") == 0,
		"backup names not matched")
	for f in foreign + ["world.json", "world.prev.json", "world.tmp.json", "meta.json", "xworld.day1.json"]:
		t.check(WorldStore._backup_day_of(f) == -1, "%s matched as a day backup" % f)
	WorldStore._remove_tree(ROOT)

func test_backups_delete_world_removes_them(t) -> void:
	var st = _fresh()
	var w := _new_world(st, "Doomed")
	var id := String(w[0])
	var dir: String = st.world_dir(id)
	t.check(_save_days(st, id, w[1], 3) == "", "a save failed")
	t.check(_backups(dir).size() == 3, "backups before delete: %s" % [_backups(dir)])
	t.check(st.delete_world(id), "delete_world returned false")
	t.check(not DirAccess.dir_exists_absolute(dir), "world folder still there after delete_world")
	WorldStore._remove_tree(ROOT)
