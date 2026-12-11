extends RefCounted
## Lane v021-smallfix: G4 (the Developed city starts with the modern tree researched too) and G7 (on the landing_day
## home design the title menu's Continue button no longer sits on the "Planet" nameplate: it clears the whole
## bottom-right panel, the logo and the splash at 1280x720, 1366x768, 1920x1080 and 2560x1440).
## Auto-discovered by tests/run_tests.gd. Uses only user://test_tmp/<pid>/ (removed afterwards).

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const DevCity = preload("res://sim/dev_city.gd")
const Tech = preload("res://sim/tech.gd")
const WorldStore = preload("res://game/world_store.gd")
const UiPrefs = preload("res://ui/ui_prefs.gd")
const TitleMenu = preload("res://ui/title_menu.gd")

const SIZES := [Vector2i(1280, 720), Vector2i(1366, 768), Vector2i(1920, 1080), Vector2i(2560, 1440)]

var TMP := "user://test_tmp/%d/" % OS.get_process_id()
var ROOT := TMP + "worlds_test_smallfix/"
var PREFS := TMP + "ui_prefs_test_smallfix.cfg"
var _keep: Array = []

func _init() -> void:
	DirAccess.make_dir_recursive_absolute(TMP)

func _rm(dir: String) -> void:
	if DirAccess.dir_exists_absolute(dir):
		WorldStore._remove_tree(dir)

# --- G4: the Developed city's tech ---------------------------------------------------------------------------

func test_dev_city_starts_with_the_modern_tree(t) -> void:
	Sim.citizens_new_worlds = true
	var s = Sim.new()
	_keep.append(s)
	s.new_game(4242)
	Sim.citizens_new_worlds = false
	s.enqueue(Commands.set_difficulty(0, Defs.Difficulty.CHILL))
	var r: Dictionary = DevCity.setup_new(s, 4, false)
	t.check(s.colony.cit_host != null and int(r.get("placed", 0)) > 0, "the Developed city set up (placed %s)" % r.get("placed", 0))
	var tech = s.colony.tech
	var missing: Array = []
	for n in Tech.NODES:
		if not tech.unlocked(String(n.id)):
			missing.append(n.id)
	if tech.jobs_on:
		for n in Tech.JOBS_NODES:
			if not tech.unlocked(String(n.id)):
				missing.append(n.id)
	t.check(missing.is_empty(), "every tech node researched, the modern ones too (missing %s)" % [missing])
	t.check(tech.base_done() == Tech.BASE_NODE_COUNT, "the v0.2.0 tree is complete (%d of %d)" % [tech.base_done(), Tech.BASE_NODE_COUNT])
	var modern: Array = []
	for i in range(Tech.BASE_NODE_COUNT, Tech.NODES.size()):
		modern.append(String(Tech.NODES[i].id))
	t.check(modern.size() > 0, "the tree has modern nodes past the base tree (%d)" % modern.size())
	for id in modern:
		t.check(tech.unlocked(id), "modern node %s researched" % id)
	t.check(tech.era() == 2, "the city is in the modern era (era %d)" % tech.era())
	t.check(tech.current == "" and tech.queue.is_empty(), "nothing left in research")

# --- G7: Continue on the landing_day home design -------------------------------------------------------------

func scene_test_landing_day_continue_clears_the_panel(t) -> void:
	# Headless runs a 64x64 window, so the menu lives in its own SubViewport at real sizes (as test_ui_follow).
	var sv := SubViewport.new()
	sv.size = SIZES[0]
	t.root.add_child(sv)
	_rm(ROOT)
	DirAccess.remove_absolute(PREFS)
	var m = TitleMenu.new()
	m.store = WorldStore.new(ROOT)
	var p = UiPrefs.new()
	p.path = PREFS
	m.prefs = p
	m.version_text = "test build"
	sv.add_child(m)
	m.open()
	m.store.create_world("Alpha", 11, Defs.Difficulty.CHILL, "Veyra")
	m.show_page("worlds")
	m.show_page("home")
	var btn: Button = m.find_child("ContinueLast", true, false)
	for size: Vector2i in SIZES:
		sv.size = size
		m.set_design("landing_day")
		var d: Control = m.design
		_sort(d)   # no frame runs here: lay the panel's column out now, as the first frame would
		# The bug first: without the PanelTopBar strip Continue stops on the "Planet" nameplate.
		var strip := d.get_node_or_null("PanelTopBar") as Control
		t.check(strip != null, "%s: landing_day has the PanelTopBar strip" % size)
		if strip != null and btn != null:
			strip.visible = false
			m._dodge_continue()
			var old := Rect2(btn.global_position, btn.size)
			var hd := (d.get_node("Panel/Column/Header") as Control).get_global_rect()
			t.check(old.intersects(hd), "%s: without the strip Continue %s covers the nameplate %s (the G7 bug)" % [size, old, hd])
			strip.visible = true
		m._dodge_continue()
		m._place_age_note()
		t.check(String(m._design_id) == "landing_day", "%s: landing_day is the design (%s)" % [size, m._design_id])
		t.check(btn != null and btn.visible, "%s: Continue shows" % size)
		if btn == null or d == null:
			continue
		var cr := Rect2(btn.global_position, btn.size)
		var vr := Rect2(Vector2.ZERO, Vector2(size))
		t.check(vr.encloses(cr), "%s: Continue on screen %s" % [size, cr])
		t.check(m.continue_clear_of_design(), "%s: Continue clear of every design button" % size)
		t.check(absf(m.continue_panel_gap()) < 0.5, "%s: Continue's right edge lines up with the panel's (gap %.1f px)" % [size, m.continue_panel_gap()])
		for path in ["Panel", "Panel/Column/Header", "Logo", "Splash"]:
			var c := d.get_node_or_null(path) as Control
			t.check(c != null, "%s: landing_day has %s" % [size, path])
			if c != null:
				var r := c.get_global_rect()
				t.check(not cr.intersects(r), "%s: Continue %s clear of %s %s" % [size, cr, path, r])
		var panel := d.get_node("Panel") as Control
		t.check(cr.end.y <= panel.get_global_rect().position.y, "%s: Continue sits above the panel" % size)
		t.check(m.age_note_clear(), "%s: the under-13 line still clear" % size)
	_done(m)
	sv.free()

static func _sort(n: Node) -> void:
	if n is Container:
		n.notification(Container.NOTIFICATION_SORT_CHILDREN)
	for c in n.get_children():
		_sort(c)

func _done(m) -> void:
	m.get_parent().remove_child(m)
	m.free()
	_rm(ROOT)
