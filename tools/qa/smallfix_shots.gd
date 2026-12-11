extends SceneTree
## Lane v021-smallfix (G7): the main menu's home page on the landing_day design with one saved world, so Continue
## shows, at 1280x720, 1366x768, 1920x1080 and 2560x1440. "before" hides the design's PanelTopBar strip (the only
## G7 change), so Continue dodges as it did before the fix; "after" is the shipped layout. Reports what Continue
## overlaps (Panel, the Planet nameplate, Logo, Splash) and saves a shot per size and phase.
## Needs a real renderer (cloud: xvfb + opengl3, tools/qa/cloud_smallfix_shots.sh). Test only.
## Lines: "SF <size> <phase> cont=<rect> hits=[...] path=..." per shot, last "SF END shots=N after_bad=M".

const TitleMenu = preload("res://ui/title_menu.gd")
const WorldStore = preload("res://game/world_store.gd")
const UiPrefs = preload("res://ui/ui_prefs.gd")
const Defs = preload("res://sim/defs.gd")

const OUT := "suite_out/smallfix"
const TMP := "user://smallfix_shot_tmp/"
const SIZES := [Vector2i(1280, 720), Vector2i(1366, 768), Vector2i(1920, 1080), Vector2i(2560, 1440)]
const PARTS := ["Panel", "Panel/Column/Header", "Logo", "Splash"]

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	DirAccess.make_dir_recursive_absolute(OUT)
	if DirAccess.dir_exists_absolute(TMP + "worlds/"):
		WorldStore._remove_tree(TMP + "worlds/")
	DirAccess.make_dir_recursive_absolute(TMP)
	DirAccess.remove_absolute(TMP + "prefs.cfg")
	var m = TitleMenu.new()
	m.store = WorldStore.new(TMP + "worlds/")
	var p = UiPrefs.new()
	p.path = TMP + "prefs.cfg"
	m.prefs = p
	m.version_text = "v0.2.1 smallfix shot"
	root.add_child(m)
	m.open()
	m.store.create_world("Alpha", 11, Defs.Difficulty.CHILL, "Veyra")
	m.show_page("worlds")
	m.show_page("home")
	m.set_design("landing_day")
	var n := 0
	var bad := 0
	for sz: Vector2i in SIZES:
		DisplayServer.window_set_size(sz)
		DisplayServer.window_set_position(Vector2i.ZERO)
		root.size = sz
		for f in 6:
			await process_frame
		for phase in ["before", "after"]:
			var strip := m.design.get_node_or_null("PanelTopBar") as Control
			if strip != null:
				strip.visible = phase == "after"
			m._dodge_continue()
			m._place_age_note()
			for f in 6:
				await process_frame
			var btn: Button = m.find_child("ContinueLast", true, false)
			var cr := Rect2(btn.global_position, btn.size)
			var hits: Array = []
			for path in PARTS:
				var c := m.design.get_node_or_null(path) as Control
				if c != null and cr.intersects(c.get_global_rect()):
					hits.append(path)
			if not Rect2(Vector2.ZERO, Vector2(root.size)).encloses(cr):
				hits.append("offscreen")
			if not m.continue_clear_of_design():
				hits.append("button")
			if not m.age_note_clear():
				hits.append("age_note")
			if phase == "after" and absf(m.continue_panel_gap()) >= 0.5:
				hits.append("gap %.1f" % m.continue_panel_gap())   # lane v021-ownerflags: right edges line up
			if phase == "after" and not hits.is_empty():
				bad += 1
			var fpath := "%s/%dx%d_%s.png" % [OUT, sz.x, sz.y, phase]
			var img: Image = root.get_texture().get_image()
			var err := img.save_png(fpath)
			print("SF %dx%d %s cont=%s panel=%s strip=%s hits=%s path=%s err=%d img=%dx%d" % [sz.x, sz.y, phase, cr,
				m.design.get_node("Panel").get_global_rect(), strip.get_global_rect() if strip else Rect2(), hits, fpath,
				err, img.get_width(), img.get_height()])
			n += 1
	print("SF END shots=%d after_bad=%d" % [n, bad])
	quit(0 if bad == 0 and n > 0 else 1)
