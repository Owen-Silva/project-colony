extends RefCounted
## Home screen flow + multiple world saves (lane: controls/home). Auto-discovered by tests/run_tests.gd.
## Uses only user://test_tmp/<pid>/ (worlds_test_controls*/, ui_prefs_test_controls.cfg), removed afterwards.
## Per process: every worktree shares one user:// folder, and two suites at once used to delete each other's worlds.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const Names = preload("res://sim/names.gd")
const WorldStore = preload("res://game/world_store.gd")
const HomeLoader = preload("res://ui/home/home_loader.gd")
const UiPrefs = preload("res://ui/ui_prefs.gd")
const TitleMenu = preload("res://ui/title_menu.gd")

var TMP := "user://test_tmp/%d/" % OS.get_process_id()   # same folder as the runner's t.tmp_dir
var ROOT := TMP + "worlds_test_controls/"
var LEGACY := TMP + "worlds_test_controls_legacy/"
var PREFS := TMP + "ui_prefs_test_controls.cfg"

func _init() -> void:
	DirAccess.make_dir_recursive_absolute(TMP)

static func _rm(dir: String) -> void:
	if DirAccess.dir_exists_absolute(dir):
		WorldStore._remove_tree(dir)

func _fresh(dir: String = ""):
	if dir == "":
		dir = ROOT
	_rm(dir)
	return WorldStore.new(dir)

# --- WorldStore ---------------------------------------------------------------------

func test_home_store_create_list_rename_delete(t) -> void:
	var st = _fresh()
	t.check(st.list_worlds().is_empty(), "fresh store lists nothing")
	var a: Dictionary = st.create_world("Alpha", 11, Defs.Difficulty.PEACEFUL, "Veyra")
	var b: Dictionary = st.create_world("New World", 22, Defs.Difficulty.CHILL, "")
	var c: Dictionary = st.create_world("New World", 33, Defs.Difficulty.HARD, "Tal Oren")
	t.check(a.id == "alpha" and b.id == "new-world" and c.id == "new-world-2", "ids: %s %s %s" % [a.id, b.id, c.id])
	t.check(b.planet_name == Names.planet_name(22), "empty planet -> generated: %s" % b.planet_name)
	t.check(FileAccess.file_exists(ROOT + "alpha/meta.json") and not st.has_save("alpha"), "meta.json made, no sim save yet")
	for k in ["version", "id", "name", "planet_name", "seed", "difficulty", "created", "last_played", "play_time"]:
		t.check(a.has(k), "meta key " + k)
	# Order: most recently played first.
	for pair in [[a, 100], [b, 300], [c, 200]]:
		var m: Dictionary = st.world_meta(pair[0].id)
		m["last_played"] = pair[1]
		t.check(st.save_meta(m), "save_meta")
	var ids: Array = st.list_worlds().map(func(m): return m.id)
	t.check(ids == ["new-world", "new-world-2", "alpha"], "order by last_played: %s" % [ids])
	# Unknown keys survive; ints come back as ints.
	var m2: Dictionary = st.world_meta("alpha")
	m2["hotbar"] = ["sawmill", "", "", "", "", "", "", "", "storage"]
	st.save_meta(m2)
	var back: Dictionary = st.world_meta("alpha")
	t.check(back.get("hotbar", []).size() == 9 and back.hotbar[8] == "storage", "hotbar kept: %s" % [back.get("hotbar")])
	t.check(typeof(back.seed) == TYPE_INT and back.seed == 11, "seed int: %s" % [back.seed])
	# Rename keeps the folder id.
	t.check(st.rename_world("alpha", "  Alpha Prime "), "rename ok")
	t.check(st.world_meta("alpha").name == "Alpha Prime", "renamed: %s" % st.world_meta("alpha").name)
	t.check(not st.rename_world("alpha", "   "), "empty name refused")
	t.check(not st.rename_world("nope", "X"), "unknown id refused")
	# Play time accumulates fractions.
	st.add_play_time("alpha", 0.6)
	st.add_play_time("alpha", 0.6)
	st.add_play_time("alpha", 90.0)
	t.check(st.world_meta("alpha").play_time == 91, "play_time: %d" % st.world_meta("alpha").play_time)
	# Delete is recursive and guarded.
	FileAccess.open(ROOT + "new-world/world.json", FileAccess.WRITE).store_string("{}")
	t.check(st.delete_world("new-world"), "delete ok")
	t.check(not DirAccess.dir_exists_absolute(ROOT + "new-world"), "folder gone")
	t.check(not st.delete_world("") and not st.delete_world("..") and not st.delete_world("nope"), "bad ids refused")
	t.check(st.list_worlds().size() == 2, "2 left")
	t.check(WorldStore.slug("Con") == "world-con" and WorldStore.slug("!!!") == "world" and WorldStore.slug("Hi  There/..") == "hi-there", "slug rules")
	_rm(ROOT)

func test_home_store_save_load_and_prev_fallback(t) -> void:
	var st = _fresh()
	var meta: Dictionary = st.create_world("Saver", 4242, Defs.Difficulty.CHILL, "")
	var id: String = meta.id
	var s1 = Sim.new()
	s1.new_game(4242)
	for i in 5:
		s1.step()
	t.check(st.save_sim(id, s1, 1) == "", "first save")
	var h1: int = s1.state_hash()
	for i in 20:
		s1.step()
	var h2: int = s1.state_hash()
	t.check(h1 != h2, "state moved on")
	t.check(st.save_sim(id, s1, 1) == "", "second save")
	var dir: String = st.world_dir(id)
	t.check(FileAccess.file_exists(dir + "world.json") and FileAccess.file_exists(dir + "world.prev.json"), "world.json + world.prev.json")
	t.check(not FileAccess.file_exists(dir + "world.tmp.json"), "no tmp left")
	var s2 = Sim.new()
	t.check(st.load_sim(id, s2) == "" and s2.state_hash() == h2, "round trip = latest save")
	# Corrupt world.json -> previous save.
	var f := FileAccess.open(dir + "world.json", FileAccess.WRITE)
	f.store_string("{ this is not json")
	f.close()
	var s3 = Sim.new()
	t.check(st.load_sim(id, s3) == "" and s3.state_hash() == h1, "corrupt -> prev save (hash %d vs %d)" % [s3.state_hash(), h1])
	# Missing world.json -> previous save.
	DirAccess.remove_absolute(dir + "world.json")
	var s4 = Sim.new()
	t.check(st.load_sim(id, s4) == "" and s4.state_hash() == h1, "missing -> prev save")
	DirAccess.remove_absolute(dir + "world.prev.json")
	t.check(st.load_sim(id, Sim.new()) != "", "nothing to load -> error")
	t.check(not st.has_save(id), "has_save false")
	t.check(st.save_sim("ghost", s1, 1) != "", "unknown world -> error")
	t.check(st.world_meta(id).last_played > 0, "last_played set")
	_rm(ROOT)

func _legacy_file(path: String, seed: int, saved_at: int, ticks: int) -> int:
	var s = Sim.new()
	s.new_game(seed)
	for i in ticks:
		s.step()
	var d: Dictionary = JSON.parse_string(SaveSystem.to_json(s, 1))
	d["saved_at"] = saved_at
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(JSON.stringify(d, "\t"))
	f.close()
	return s.state_hash()

func test_home_store_migrate_legacy(t) -> void:
	var st = _fresh()
	_rm(LEGACY)
	DirAccess.make_dir_recursive_absolute(LEGACY)
	_legacy_file(LEGACY + "quick.json", 111, 500, 2)
	var h_new := _legacy_file(LEGACY + "auto_0.json", 111, 900, 6)     # same seed, newer: wins
	var h_other := _legacy_file(LEGACY + "auto_1.json", 222, 700, 3)
	var g := FileAccess.open(LEGACY + "auto_2.json", FileAccess.WRITE)
	g.store_string("garbage")
	g.close()
	t.check(st.migrate_legacy(LEGACY) == 2, "2 worlds from 2 seeds")
	var ws: Array = st.list_worlds()
	t.check(ws.size() == 2, "2 listed")
	for w in ws:
		t.check(String(w.name).contains("(from 1B)"), "name: %s" % w.name)
		t.check(w.planet_name == Names.planet_name(int(w.seed)), "planet: %s" % w.planet_name)
		t.check(st.has_save(w.id), "has save")
	var w111: Dictionary = ws.filter(func(w): return w.seed == 111)[0]
	t.check(w111.last_played == 900 and ws[0].seed == 111, "newest file wins + newest first")
	var s = Sim.new()
	t.check(st.load_sim(w111.id, s) == "" and s.state_hash() == h_new, "migrated sim loads (newest)")
	var w222: Dictionary = ws.filter(func(w): return w.seed == 222)[0]
	var s5 = Sim.new()
	t.check(st.load_sim(w222.id, s5) == "" and s5.state_hash() == h_other, "other seed loads")
	for fname in ["quick.json", "auto_0.json", "auto_1.json"]:
		t.check(not FileAccess.file_exists(LEGACY + fname) and FileAccess.file_exists(LEGACY + "migrated/" + fname), "moved " + fname)
	t.check(FileAccess.file_exists(LEGACY + "auto_2.json"), "unreadable file left alone")
	t.check(st.migrate_legacy(LEGACY) == 0 and st.list_worlds().size() == 2, "idempotent")
	t.check(st.migrate_legacy(TMP + "worlds_test_controls_none/") == 0, "missing dir -> 0")
	_rm(ROOT)
	_rm(LEGACY)

# --- Names ------------------------------------------------------------------------

func test_home_names_deterministic_and_varied(t) -> void:
	t.check(Names.planet_name(12345) == Names.planet_name(12345, 0), "same seed, same name")
	t.check(Names.planet_name(-7, 2) == Names.planet_name(-7, 2), "negative seed ok")
	var seen := {}
	var rerolls_differ := 0
	for sd in 200:
		var n := Names.planet_name(sd * 7919 + 3)
		seen[n] = true
		if Names.planet_name(sd * 7919 + 3, 1) != n:
			rerolls_differ += 1
	t.check(seen.size() >= 150, "distinct names over 200 seeds: %d" % seen.size())
	t.check(rerolls_differ >= 190, "reroll changes the name: %d/200" % rerolls_differ)
	t.check(Names.hash32(1) == Names.hash32(1) and Names.hash32(1) != Names.hash32(2), "hash32 stable")

func test_home_names_clean_and_shaped(t) -> void:
	var bad := 0
	var fallback := 0
	var first_bad := ""
	for sd in 2000:
		for v in 3:
			var n := Names.planet_name(sd, v)
			var low := n.to_lower().replace(" ", "")
			var ok := Names.is_clean(n) and Names.is_pronounceable(n)
			for b in Names.BLOCKLIST:
				if low.contains(b):
					ok = false
			ok = ok and low.length() >= 4 and low.length() <= 12 and n.split(" ").size() <= 2
			for w in n.split(" "):
				ok = ok and w.length() >= 3 and w[0] == w[0].to_upper() and w.substr(1) == w.substr(1).to_lower()
			if not ok:
				bad += 1
				if first_bad == "":
					first_bad = n
			if n == Names.FALLBACK:
				fallback += 1
	t.check(bad == 0, "%d bad names (first: %s)" % [bad, first_bad])
	t.check(fallback < 30, "fallback used %d times" % fallback)
	t.check(not Names.is_clean("Paris") and not Names.is_clean("Tal Rome") and not Names.is_clean("BASSO"), "blocklist + places, case-insensitive")
	t.check(Names.is_clean("Veyra") and Names.is_pronounceable("Kesh Andor") and not Names.is_pronounceable("Krsta"), "rule sanity")

# --- Home loader / prefs ---------------------------------------------------------------

func test_home_loader_fallback(t) -> void:
	var l := HomeLoader.list_designs()
	t.check(not l.is_empty() and not l.has("basic"), "basic never listed: %s" % [l])
	var def := HomeLoader.default_design()
	t.check(l.has(def), "default is listed")
	t.check(def == "valley_dawn" if l.has("valley_dawn") else def == l[0], "default = valley_dawn else first: %s" % def)
	t.check(HomeLoader.resolve("basic") == def and HomeLoader.resolve("no_such_design_xyz") == def and HomeLoader.resolve("") == def, "stale ids -> default")
	t.check(HomeLoader.resolve(l[-1]) == l[-1], "listed id kept")
	for id in ["no_such_design_xyz", "", "../evil", "basic"]:
		var n := HomeLoader.load_design(id)
		t.check(n != null and n.get_meta("design_id") == def, "'%s' -> default %s" % [id, def])
		for s in HomeLoader.SIGNALS:
			t.check(n.has_signal(s), "signal " + s)
		t.check("planet_name" in n and "version_text" in n, "contract vars")
		n.free()
	# Hidden last-resort fallback still loads and honours the contract.
	var b = load(HomeLoader.BASIC).instantiate()
	for s in HomeLoader.SIGNALS:
		t.check(b.has_signal(s), "fallback signal " + s)
	b.free()

func test_home_prefs_roundtrip(t) -> void:
	DirAccess.remove_absolute(PREFS)
	var p = UiPrefs.new()
	p.path = PREFS
	p.home_design = "valley_dawn"
	p.minimap = false
	p.save_cfg()
	var q = UiPrefs.new()
	q.path = PREFS
	q.load_cfg()
	t.check(q.home_design == "valley_dawn" and q.minimap == false, "prefs round trip")
	DirAccess.remove_absolute(PREFS)

func test_home_seed_from_text(t) -> void:
	t.check(TitleMenu.seed_from_text(" 77 ") == 77, "digits")
	t.check(TitleMenu.seed_from_text("hello") == TitleMenu.seed_from_text("hello") and TitleMenu.seed_from_text("hello") >= 0, "text hash")

# --- Scene tests ---------------------------------------------------------------------

func _menu(t):
	_rm(ROOT)
	DirAccess.remove_absolute(PREFS)
	var m = TitleMenu.new()
	m.store = WorldStore.new(ROOT)
	var p = UiPrefs.new()
	p.path = PREFS
	m.prefs = p
	m.version_text = "test build"
	t.root.add_child(m)
	m.open()
	return m

func _done(m) -> void:
	m.get_parent().remove_child(m)
	m.free()
	_rm(ROOT)
	DirAccess.remove_absolute(PREFS)

func scene_test_home_title_create_play_rename_delete(t) -> void:
	var m = _menu(t)
	t.check(m.current_page() == "home" and m.design != null, "opens on home with a design")
	t.check(m.design.version_text == "test build" and m.design.planet_name == "Veyra", "design vars set")
	m.back()
	t.check(m.current_page() == "home", "Esc on home stays home")
	m.design.emit_signal("singleplayer_pressed")
	t.check(m.current_page() == "worlds", "Singleplayer -> worlds")
	var got := []
	m.new_world.connect(func(id): got.append(id))
	var played := []
	m.play_world.connect(func(id): played.append(id))
	# Planet preview follows the seed, reroll moves to variant 1.
	m.show_page("create")
	t.check(m.current_page() == "create" and m.planet_preview() == Names.planet_name(m.form_seed(), 0), "preview from the random pick")
	var picked: int = m.form_seed()
	t.check(m.form_seed() == picked, "random seed stable while the page is open")
	m.reroll_planet()
	t.check(m.planet_preview() == Names.planet_name(picked, 1), "reroll -> variant 1")
	m.back()
	t.check(m.current_page() == "worlds", "Esc on create -> worlds")
	var id: String = m.create_from_form("My Colony", "12345", Defs.Difficulty.HARD)
	t.check(id != "" and got == [id], "new_world emitted: %s %s" % [id, got])
	var meta: Dictionary = m.store.world_meta(id)
	t.check(meta.name == "My Colony" and meta.seed == 12345 and meta.difficulty == Defs.Difficulty.HARD, "meta: %s" % meta)
	t.check(meta.planet_name == Names.planet_name(12345, 0) and not m.store.has_save(id), "planet from seed, no sim save")
	var id2: String = m.create_from_form("Second", "abc", Defs.Difficulty.PEACEFUL, "Kesh Andor")
	t.check(m.store.world_meta(id2).planet_name == "Kesh Andor" and m.store.world_meta(id2).seed == TitleMenu.seed_from_text("abc"), "typed planet + text seed")
	var mm: Dictionary = m.store.world_meta(id2)
	mm["last_played"] = 1
	m.store.save_meta(mm)
	m.show_page("worlds")
	t.check(m.selected_world() == id, "most recent world selected first: %s" % m.selected_world())
	m.play_selected()
	t.check(played == [id], "play_world emitted: %s" % [played])
	m.select_world(id2)
	m.show_page("rename")
	t.check(m.rename_selected("Renamed") and m.store.world_meta(id2).name == "Renamed" and m.current_page() == "worlds", "rename")
	m.select_world(id2)
	m.show_page("delete")
	t.check(m.current_page() == "delete", "delete confirm page")
	m.back()
	t.check(m.store.has_save(id2) or not m.store.world_meta(id2).is_empty(), "cancel keeps the world")
	m.show_page("delete")
	t.check(m.delete_selected() and m.store.world_meta(id2).is_empty() and m.current_page() == "worlds", "delete")
	m.back()
	t.check(m.current_page() == "home", "worlds -> home")
	t.check(m.design.planet_name == Names.planet_name(12345, 0), "home shows the latest world's planet: %s" % m.design.planet_name)
	var quits := []
	m.quit_pressed.connect(func(): quits.append(1))
	m.design.emit_signal("quit_pressed")
	t.check(quits.size() == 1, "Quit -> quit_pressed")
	_done(m)

func scene_test_home_options_swaps_design(t) -> void:
	var m = _menu(t)
	m.design.emit_signal("options_pressed")
	t.check(m.current_page() == "options", "Options -> options page")
	var old: Node = m.design
	var changed := []
	m._options.design_changed.connect(func(id): changed.append(id))
	var ids := HomeLoader.list_designs()
	var pick: String = ids[-1] if ids[-1] != m.design_id() else ids[0]
	m._options.select_design(pick)
	t.check(changed == [pick], "design_changed emitted")
	t.check(m.design != old and is_instance_valid(m.design) and m.design.is_inside_tree(), "design node swapped live")
	t.check(m.design.get_index() == 0, "design stays under the overlay")
	t.check(m.design_id() == pick and m.prefs.home_design == pick and FileAccess.file_exists(PREFS), "prefs saved")
	m.set_design("no_such_design_xyz")
	var def := HomeLoader.default_design()
	t.check(m.design_id() == def and m.prefs.home_design == def, "missing design -> default, saved")
	m.set_design("basic")
	t.check(m.design_id() == def and m.prefs.home_design == def, "basic -> default, saved")
	m.back()
	t.check(m.current_page() == "home", "Esc on options -> home")
	_done(m)

func scene_test_home_stale_basic_pref_maps_to_default(t) -> void:
	_rm(ROOT)
	DirAccess.remove_absolute(PREFS)
	var p = UiPrefs.new()
	p.path = PREFS
	p.home_design = "basic"
	p.save_cfg()
	var m = TitleMenu.new()
	m.store = WorldStore.new(ROOT)
	var q = UiPrefs.new()
	q.path = PREFS
	q.load_cfg()
	t.check(q.home_design == "basic", "stale pref on disk")
	m.prefs = q
	m.version_text = "test build"
	t.root.add_child(m)
	m.open()
	var def := HomeLoader.default_design()
	t.check(m.design_id() == def and q.home_design == def, "saved 'basic' -> default %s" % def)
	var r = UiPrefs.new()
	r.path = PREFS
	r.load_cfg()
	t.check(r.home_design == def, "corrected pref saved to disk")
	_done(m)
