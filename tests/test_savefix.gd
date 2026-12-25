extends RefCounted
## Lane savefix (QA C2-1): Save & Quit -> Play Selected World, and the world store's load fallback. Auto-discovered by
## tests/run_tests.gd. Files only under user://test_tmp/<pid>/ (worlds_test_savefix*/), removed afterwards.
## C2-1 itself was the QA checklist picking a killed run's same-named world (tools/qa/checklist.gd); the game side
## kept here: the exact quit/play path with orders + a same-named older world, and that a fallback load to
## world.prev.json is never silent and never loses the newer file.

const Defs = preload("res://sim/defs.gd")
const Skies = preload("res://tests/sky.gd")
const Sim = preload("res://sim/sim.gd")
const Commands = preload("res://sim/commands.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const WorldStore = preload("res://game/world_store.gd")
const WorldLock = preload("res://game/world_lock.gd")

var TMP := "user://test_tmp/%d/" % OS.get_process_id()
var ROOT := TMP + "worlds_test_savefix/"
var SCENE_ROOT := TMP + "worlds_test_savefix_scene/"
var SAVES := TMP + "saves_test_savefix/"

func _init() -> void:
	DirAccess.make_dir_recursive_absolute(TMP)

func _fresh(dir: String):
	if DirAccess.dir_exists_absolute(dir):
		WorldStore._remove_tree(dir)
	return WorldStore.new(dir)

static func _files_like(dir: String, prefix: String) -> Array:
	var out: Array = []
	for f in DirAccess.get_files_at(dir):
		if f.begins_with(prefix):
			out.append(f)
	return out

static func _tick_of(path: String) -> int:
	var d = JSON.parse_string(FileAccess.get_file_as_string(path))
	return int(d["sim"]["tick"]) if d is Dictionary and d.get("sim") is Dictionary else -1

## A world with two saves: world.prev.json at tick 5 (returned hash h1), world.json at tick 25 (h2).
func _two_saves(st, name: String) -> Array:
	var meta: Dictionary = st.create_world(name, 4242, Defs.Difficulty.CHILL, "")
	var s1 = Sim.new()
	s1.new_game(4242)
	for i in 5:
		s1.step()
	st.save_sim(meta.id, s1, 1)
	var h1: int = s1.state_hash()
	for i in 20:
		s1.step()
	st.save_sim(meta.id, s1, 1)
	return [String(meta.id), h1, s1.state_hash(), s1]

## A crash between the end of the old meta.json / lock and the rename of the new one: the new one is found as .tmp. A .tmp
## cut short is nothing, and none ever wins over a file that is there.
func test_savefix_crash_before_the_rename(t) -> void:
	var st = _fresh(ROOT)
	var id := String(st.create_world("Gap", 4242, Defs.Difficulty.CHILL, "").id)
	var dir: String = st.world_dir(id)
	var lock := WorldLock.path(dir)
	WorldLock.take(dir, "server", 4242)
	for p in [dir + "meta.json", lock]:
		t.check(not FileAccess.file_exists(p + ".tmp"), "%s: a .tmp stayed after a good write" % p.get_file())
		_put(p + ".tmp", "{\"name\": \"Late\", \"port\": 7")
	t.check(String(st.world_meta(id).name) == "Gap" and int(WorldLock.read(dir).port) == 4242, "a cut .tmp won over a good file")
	for p in [dir + "meta.json", lock]:
		_put(p + ".tmp", "{\"name\": \"Late\", \"port\": 7}")
	t.check(String(st.world_meta(id).name) == "Gap" and int(WorldLock.read(dir).port) == 4242, "a whole .tmp won over a good file")
	for p in [dir + "meta.json", lock]:
		DirAccess.rename_absolute(p, p + ".tmp")
	t.check(String(st.world_meta(id).get("name", "")) == "Gap" and st.list_worlds().size() == 1, "the world is gone from the list")
	t.check(int(WorldLock.read(dir).get("port", 0)) == 4242, "the lock is gone")
	t.check(st.rename_world(id, "After") and String(st.world_meta(id).name) == "After" and FileAccess.file_exists(dir + "meta.json"), "the next write")
	t.check(WorldLock.release(dir) and WorldLock.read(dir).is_empty(), "the lock let go")
	for p in [dir + "meta.json", lock]:
		if FileAccess.file_exists(p):
			DirAccess.remove_absolute(p)
		_put(p + ".tmp", "{\"name\": \"Late\", \"port\": 7")
	# (lane save-safe: the write above kept the one before it as meta.json.old, "Gap": that one is read. A lock keeps none.)
	t.check(String(st.world_meta(id).get("name", "")) == "Gap" and WorldLock.read(dir).is_empty(), "a .tmp cut short was taken")
	WorldStore._remove_tree(ROOT)

static func _put(path: String, text: String) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(text)
	f.close()

# --- the load fallback is never silent, and the newer file is kept ----------------------------------

func test_savefix_clean_load_has_no_note(t) -> void:
	var st = _fresh(ROOT)
	var r := _two_saves(st, "Clean")
	var s = Sim.new()
	t.check(st.load_sim(r[0], s) == "" and s.state_hash() == r[2], "world.json did not load")
	t.check(st.load_note == "", "a clean load set a note: '%s'" % st.load_note)
	WorldStore._remove_tree(ROOT)

func test_savefix_corrupt_latest_is_reported_and_kept(t) -> void:
	var st = _fresh(ROOT)
	var r := _two_saves(st, "Corrupt")
	var id: String = r[0]
	var dir: String = st.world_dir(id)
	var f := FileAccess.open(dir + "world.json", FileAccess.WRITE)
	f.store_string("{ not json")
	f.close()
	var s = Sim.new()
	t.check(st.load_sim(id, s) == "" and s.state_hash() == r[1], "corrupt world.json did not fall back to world.prev.json")
	t.check(st.load_note.contains("Latest save unreadable") and st.load_note.contains("day %d" % s.day), "fallback not reported: '%s'" % st.load_note)
	var kept := _files_like(dir, "world.unread-")
	t.check(kept.size() == 1 and FileAccess.get_file_as_string(dir + String(kept[0])) == "{ not json", "the unreadable file was not kept aside: %s" % [kept])
	t.check(st.load_note.contains(String(kept[0]) if kept.size() > 0 else "?"), "the note does not say where the file went: '%s'" % st.load_note)
	t.check(not FileAccess.file_exists(dir + "world.json"), "the unreadable world.json is still in place (the next save would rotate it over world.prev.json)")
	# The next save keeps the good previous save as world.prev.json (main: the corrupt file was rotated over it).
	for i in 10:
		s.step()
	t.check(st.save_sim(id, s, 1) == "", "save after the fallback failed")
	t.check(_tick_of(dir + "world.prev.json") == 5 and _tick_of(dir + "world.json") == 15,
		"after the next save: prev tick %d (want 5), world tick %d (want 15)" % [_tick_of(dir + "world.prev.json"), _tick_of(dir + "world.json")])
	var s2 = Sim.new()
	t.check(st.load_sim(id, s2) == "" and st.load_note == "" and s2.tick == 15, "the save after a fallback does not load cleanly: '%s'" % st.load_note)
	WorldStore._remove_tree(ROOT)

func test_savefix_wrong_version_latest_is_kept(t) -> void:
	Skies.both(func(_live): _savefix_wrong_version_latest_is_kept(t))

func _savefix_wrong_version_latest_is_kept(t) -> void:
	# A save from a newer build: never thrown away by an older build that falls back.
	var st = _fresh(ROOT)
	var r := _two_saves(st, "Newer")
	var dir: String = st.world_dir(r[0])
	var d: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(dir + "world.json"))
	d["version"] = SaveSystem.WEATHER_SAVE_VERSION + 1      # newer than every version this build writes
	var text := JSON.stringify(d)
	var f := FileAccess.open(dir + "world.json", FileAccess.WRITE)
	f.store_string(text)
	f.close()
	var s = Sim.new()
	t.check(st.load_sim(r[0], s) == "" and s.state_hash() == r[1], "did not fall back from a newer-version world.json")
	t.check(st.load_note.contains("unsupported save version"), "note lacks the reason: '%s'" % st.load_note)
	var kept := _files_like(dir, "world.unread-")
	t.check(kept.size() == 1 and FileAccess.get_file_as_string(dir + String(kept[0])) == text, "the newer-version save was not kept: %s" % [kept])
	WorldStore._remove_tree(ROOT)

func test_savefix_missing_latest_with_unfinished_save(t) -> void:
	# A save cut off between its two renames: no world.json, and the whole newer save waits as world.tmp.json. It is the
	# world (it used to be set aside as world.unsaved-, and the player got the save before it).
	var st = _fresh(ROOT)
	var r := _two_saves(st, "Swap")
	var dir: String = st.world_dir(r[0])
	DirAccess.rename_absolute(dir + "world.json", dir + "world.tmp.json")
	var s = Sim.new()
	t.check(st.load_sim(r[0], s) == "" and s.state_hash() == r[2], "the newer save did not load (tick %d, want 25)" % s.tick)
	t.check(st.load_note.contains("The last save was cut off"), "the player is not told: '%s'" % st.load_note)
	t.check(_tick_of(dir + "world.json") == 25 and _tick_of(dir + "world.prev.json") == 5, "not in place, or the save before it is gone")
	t.check(_files_like(dir, "world.unsaved-").is_empty() and not FileAccess.file_exists(dir + "world.tmp.json"), "a part file stayed")
	t.check(st.save_sim(r[0], s, 1) == "" and _tick_of(dir + "world.prev.json") == 25, "the next save")
	WorldStore._remove_tree(ROOT)

func test_savefix_leftover_tmp_newer_than_latest(t) -> void:
	# world.json loads, but a newer save never landed (the old world.json could not be rotated): say so, keep it.
	var st = _fresh(ROOT)
	var r := _two_saves(st, "Stale")
	var dir: String = st.world_dir(r[0])
	var s1 = r[3]
	for i in 30:
		s1.step()
	var f := FileAccess.open(dir + "world.tmp.json", FileAccess.WRITE)
	f.store_string(SaveSystem.to_json(s1, 1))
	f.close()
	var s = Sim.new()
	t.check(st.load_sim(r[0], s) == "" and s.state_hash() == r[2], "world.json did not load")
	t.check(st.load_note.contains("An unfinished newer save kept as world.unsaved-"), "a newer unfinished save went unreported: '%s'" % st.load_note)
	t.check(_files_like(dir, "world.unsaved-").size() == 1 and not FileAccess.file_exists(dir + "world.tmp.json"), "leftover tmp not kept aside")
	WorldStore._remove_tree(ROOT)

func test_savefix_save_without_sim_is_an_error(t) -> void:
	# Checked before Sim.from_dict: a null "sim" used to be a script error with a half-loaded sim.
	var text := JSON.stringify({"format": SaveSystem.SAVE_FORMAT, "version": SaveSystem.SAVE_VERSION, "sim": null})
	t.check(SaveSystem.from_json(text, Sim.new()) != "", "a save with no sim data loaded")

# --- the exact Save & Quit -> Play Selected World path (QA C2-1) ------------------------------------

## A busy survival world as QA left it: colonist orders (target + work area), campfire sites (one cancelled), a
## waypoint added and one deleted, a grazer hit and alive, the hero walked off the start tile.
func _busy(m) -> void:
	var s = m.sim
	var home: Vector2i = s.colony.home
	var ids: Array = []
	for a in s.colony.agents:
		ids.append(int(a.id))
	ids.sort()
	s.enqueue(Commands.order(s.tick, "target", [ids[0]], home.x + 3, home.y + 2))
	if ids.size() > 1:
		s.enqueue(Commands.order(s.tick, "area", [ids[1]], home.x - 6, home.y - 6, home.x - 3, home.y - 3))
	var ht: Vector2i = s.hero_tile()
	s.enqueue(Commands.waypoint_add(s.tick, ht.x, ht.y, "QA Camp", 0))
	s.enqueue(Commands.waypoint_add(s.tick, ht.x + 1, ht.y, "QA Gone", 1))
	for i in 4:
		s.enqueue(Commands.place(s.tick, "campfire", home.x - 5 + i * 2, home.y + 5))
	s.enqueue(Commands.move(s.tick, 1, 1))
	for i in 60:
		s.step()
	s.enqueue(Commands.move(s.tick, 0, 0))
	s.enqueue(Commands.waypoint_delete(s.tick, 2))
	var hit: Dictionary = s.creatures.spawn(Defs.Creature.GRAZER, s.hero_tile() + Vector2i(1, 0))
	s.enqueue(Commands.attack(s.tick, true, int(hit.id)))
	for i in 40:
		s.step()
	s.enqueue(Commands.attack(s.tick, false, 0))
	for i in 600:
		s.step()

static func _core_hash(s) -> int:
	var a: Array = s.state_array()
	a[11] = 0      # the command queue length (play_world queues the held-input stops on load)
	return hash(a)

func scene_test_savefix_quit_then_play_selected(t) -> void:
	var m = load("res://game/main.gd").new()
	m.save_dir = SAVES
	m.worlds_dir = SCENE_ROOT
	m.quick_path = SAVES + "quick.json"
	if DirAccess.dir_exists_absolute(SCENE_ROOT):
		WorldStore._remove_tree(SCENE_ROOT)
	t.root.add_child(m)
	m.prefs.citizens = false   # lane cit-bal: QA C2-1 is the old colony (orders to colonists); not saved, setting untouched
	# QA run 2's state: a killed run left a same-named world with only its tick-0 creation save.
	var old: Dictionary = m.world_store.create_world("Savefix s7", 7, Defs.Difficulty.CHILL, "")
	var s0 = Sim.new()
	s0.new_game(7)
	t.check(m.world_store.save_sim(old.id, s0, 1) == "", "leftover world save failed")
	var id: String = m.title.create_from_form("Savefix s7", "7", Defs.Difficulty.CHILL)
	t.check(m.playing and m.world_id == id and id != String(old.id), "Create New World did not start its own world (%s vs %s)" % [id, old.id])
	t.check(String(m.world_store.world_meta(id).name) == "Savefix s7 (2)", "same-named world not suffixed: %s" % m.world_store.world_meta(id).name)
	_busy(m)
	var s = m.sim
	t.check(not s.orders.is_empty() and s.explore.waypoints.size() == 2, "setup (lane qol-wp: + Home): orders %s, waypoints %d" % [not s.orders.is_empty(), s.explore.waypoints.size()])
	var q_tick: int = s.tick
	var q_hero: Vector2i = s.hero_tile()
	var q_hash := _core_hash(s)
	var q_orders: String = str(s.orders.canonical())
	var q_wp: String = str(s.explore.waypoints)
	# Esc > Save & Quit to Title: the hud button's signal is wired to main.quit_to_title.
	m.open_menu()
	m.hud.quit_to_title.emit()
	t.check(m.title.visible and not m.playing, "Save & Quit did not return to the title")
	var wdir: String = m.world_store.world_dir(id)
	t.check(_tick_of(wdir + "world.json") == q_tick, "Save & Quit wrote tick %d, quit at %d" % [_tick_of(wdir + "world.json"), q_tick])
	t.check(_tick_of(wdir + "world.prev.json") == 0, "world.prev.json is not the creation save: tick %d" % _tick_of(wdir + "world.prev.json"))
	# Singleplayer > the world list > this world's row > Play Selected World.
	m.title.show_page("worlds")
	m.title.select_world(id)
	m.title.play_selected()
	var l = m.sim
	t.check(m.playing and m.world_id == id and l != s, "Play Selected World did not load world %s (playing %s, world %s)" % [id, m.playing, m.world_id])
	var note = m.world_store.get("load_note")    # get(): this check also runs on builds before load_note existed
	t.check(note == null or String(note) == "", "the load used a fallback: '%s'" % [note])
	t.check(l.tick == q_tick and l.hero_tile() == q_hero, "loaded tick %d hero %s, quit at tick %d hero %s" % [l.tick, l.hero_tile(), q_tick, q_hero])
	t.check(str(l.orders.canonical()) == q_orders, "orders did not round-trip")
	t.check(str(l.explore.waypoints) == q_wp, "waypoints did not round-trip: %s vs %s" % [l.explore.waypoints, q_wp])
	t.check(_core_hash(l) == q_hash, "the loaded state differs from the quit state")
	t.check(_tick_of(m.world_store.world_dir(String(old.id)) + "world.json") == 0, "the leftover world was touched")
	m.playing = false
	m.queue_free()
	WorldStore._remove_tree(SCENE_ROOT)

## Play Selected World after a fallback load says so on screen (held longer than a toast), never "Welcome back".
func scene_test_savefix_play_shows_fallback_note(t) -> void:
	var m = load("res://game/main.gd").new()
	m.save_dir = SAVES
	m.worlds_dir = SCENE_ROOT
	m.quick_path = SAVES + "quick.json"
	if DirAccess.dir_exists_absolute(SCENE_ROOT):
		WorldStore._remove_tree(SCENE_ROOT)
	t.root.add_child(m)
	var id: String = m.title.create_from_form("Savefix note", "7", Defs.Difficulty.CHILL)
	for i in 40:
		m.sim.step()
	m.quit_to_title()
	var f := FileAccess.open(m.world_store.world_dir(id) + "world.json", FileAccess.WRITE)
	f.store_string("{ broken")
	f.close()
	t.check(m.play_world(id) and m.sim.tick == 0, "play_world did not fall back to the creation save (tick %d)" % m.sim.tick)
	t.check(String(m.hud._toast).begins_with("Latest save unreadable") and not String(m.hud._toast).contains("Welcome back"),
		"no fallback message on screen: '%s'" % m.hud._toast)
	t.check(int(m.hud._toast_until) - Time.get_ticks_msec() > 5000, "the fallback message is a plain 2.5 s toast")
	m.playing = false
	m.queue_free()
	WorldStore._remove_tree(SCENE_ROOT)

## Save & Quit whose save fails stays in the world and says so; Save & Quit again leaves without saving.
func scene_test_savefix_failed_quit_save_stays(t) -> void:
	var m = load("res://game/main.gd").new()
	m.save_dir = SAVES
	m.worlds_dir = SCENE_ROOT
	m.quick_path = SAVES + "quick.json"
	if DirAccess.dir_exists_absolute(SCENE_ROOT):
		WorldStore._remove_tree(SCENE_ROOT)
	t.root.add_child(m)
	var id: String = m.title.create_from_form("Savefix fail", "7", Defs.Difficulty.CHILL)
	for i in 20:
		m.sim.step()
	m.world_store.delete_world(id)          # the folder is gone: save_sim fails ("no world")
	m.open_menu()
	m.hud.quit_to_title.emit()
	t.check(m.playing and not m.title.visible, "a failed Save & Quit left the world anyway")
	t.check(String(m.hud._toast).begins_with("Save failed"), "no save failure message: '%s'" % m.hud._toast)
	t.check(not m.hud.menu_open() and not m._menu_paused, "the pause menu state was left half open")
	m.hud.quit_to_title.emit()
	t.check(not m.playing and m.title.visible, "a second Save & Quit did not leave")
	m.queue_free()
	WorldStore._remove_tree(SCENE_ROOT)
