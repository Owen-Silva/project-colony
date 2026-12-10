extends RefCounted
## Home design "from_orbit": contract (signals, vars, buttons), the planet map really comes from the
## world generator, the animation loops without a seam, layout fits 1280x720 / 1920x1080 / 1366x768,
## and the scene runs frames without errors (the runner's Logger fails the test on any engine error).

const SCENE := "res://ui/home/designs/from_orbit/design.tscn"
const PlanetMap = preload("res://ui/home/designs/from_orbit/planet_map.gd")
const Defs = preload("res://sim/defs.gd")

func test_from_orbit_classifier_matches_world_gen(t) -> void:
	# planet_map._class() is WorldGen._classify() inlined for speed: they must agree everywhere.
	var m := PlanetMap.new(77, 64, 32)
	var rng := RandomNumberGenerator.new()
	rng.seed = 5
	var bad := 0
	for n in 3000:
		var px := rng.randf_range(-400.0, 400.0)
		var pz := rng.randf_range(-400.0, 400.0)
		var y := rng.randi_range(0, 1023)
		var e := m.gen._elev.get_noise_3d(px, pz, float(y))
		if m._class(px, pz, y, e) != m.gen._classify(px, pz, y, -1):
			bad += 1
	t.check(bad == 0, "inlined classifier disagrees with WorldGen._classify on %d / 3000 points" % bad)

func test_from_orbit_map_is_real_and_deterministic(t) -> void:
	var a := PlanetMap.new(77, 128, 64)
	a.build()
	var b := PlanetMap.new(77, 128, 64)
	b.build()
	t.check(a.color == b.color and a.cloud == b.cloud, "same seed -> same maps")
	var seen := {}
	for j in a.h:
		for i in a.w:
			seen[a.terrain(i, j)] = true
	for kind in [Defs.Terrain.GRASS, Defs.Terrain.FOREST, Defs.Terrain.WATER, Defs.Terrain.ICE, Defs.Terrain.MOUNTAIN]:
		t.check(seen.has(kind), "map has terrain %s" % Defs.TERRAIN_NAMES[kind])
	t.check(a.terrain(0, 0) == Defs.Terrain.ICE and a.terrain(5, a.h - 1) == Defs.Terrain.ICE, "ice caps at both poles")
	# The E-W wrap: the last column's neighbour is column 0 (same cylinder), so x = w is x = 0.
	for j in [10, 32, 50]:
		t.check(a.terrain(a.w, j) == a.terrain(0, j), "column w wraps to column 0 (row %d)" % j)
	var c := PlanetMap.new(78, 128, 64)
	c.build()
	t.check(c.color != a.color, "another seed -> another planet")

func test_from_orbit_loop_is_seamless(t) -> void:
	var d = load(SCENE).instantiate()
	var L: float = d.LOOP_SECONDS
	var s0: Dictionary = d.state_at(0.0)
	var s1: Dictionary = d.state_at(L)
	var se: Dictionary = d.state_at(L - 0.001)
	for key in ["f", "spin", "cloud_a", "cloud_b", "pulse"]:
		var gap := absf(float(s0[key]) - float(s1[key]))
		t.check(gap < 1e-6 or absf(gap - 1.0) < 1e-6, "%s identical at 0 and LOOP" % key)
		var near := absf(float(s0[key]) - float(se[key]))
		t.check(near < 0.01 or absf(near - 1.0) < 0.01, "%s continuous across the loop point (gap %.4f)" % [key, near])
	t.check((s0.sun as Vector3).distance_to(se.sun) < 0.001, "sun continuous across the loop point")
	t.check(absf(fposmod(float(s0.orbit) - float(s1.orbit), TAU)) < 1e-6 or absf(fposmod(float(s0.orbit) - float(s1.orbit), TAU) - TAU) < 1e-6, "ship orbit whole turns per loop")
	d.free()

func scene_test_from_orbit_contract_and_frames(t) -> void:
	var d = load(SCENE).instantiate()
	t.check(d.has_signal("singleplayer_pressed") and d.has_signal("options_pressed") and d.has_signal("quit_pressed"), "three signals")
	t.check("planet_name" in d and d.planet_name == "Veyra", "planet_name defaults to Veyra")
	t.check("version_text" in d and d.version_text == "v" + String(ProjectSettings.get_setting("application/config/version")), "version_text default")
	t.root.add_child(d)
	t.check(d.buttons.size() == 3, "three buttons")
	var names := []
	for b in d.buttons:
		names.append(b.text)
	t.check(names == ["Singleplayer", "Options", "Quit"], "button labels: %s" % [names])
	var got := []
	d.singleplayer_pressed.connect(func(): got.append("s"))
	d.options_pressed.connect(func(): got.append("o"))
	d.quit_pressed.connect(func(): got.append("q"))
	for b in d.buttons:
		b.pressed.emit()          # not standalone: Quit only emits, the tree keeps running
	t.check(got == ["s", "o", "q"], "buttons emit their signals: %s" % [got])
	d.planet_name = "Kestra"
	d.version_text = "test build"
	t.check(d._name_label.text == "K E S T R A" and d._version_label.text == "test build", "vars update the labels")
	# Keyboard: focus wraps left/right along the bar.
	var b0: Button = d.buttons[0]
	t.check(b0.focus_mode == Control.FOCUS_ALL and b0.get_node(b0.focus_neighbor_left) == d.buttons[2], "arrow focus wraps")
	d.build_map_now()
	t.check(d.map_ready, "planet map built and uploaded")
	# Layout at the three target sizes: everything inside the screen, buttons above nothing, globe clear of the bar.
	d.set_anchors_preset(Control.PRESET_TOP_LEFT)
	for sz in [Vector2(1280, 720), Vector2(1920, 1080), Vector2(1366, 768)]:
		d.size = sz
		d._layout()
		var screen := Rect2(Vector2.ZERO, sz)
		var ok := true
		for c in [d._logo, d._version_label, d._kicker_label, d._name_label, d._globe]:
			var r: Rect2 = c.get_global_rect()
			if not screen.encloses(r):
				ok = false
				t.check(false, "%s %s outside %s" % [c.name, r, sz])
		t.check(ok, "all parts on screen at %s" % sz)
		var bar_top: float = d._bar.position.y
		t.check(d._globe_c.y + d._globe_r * d.k <= bar_top, "globe disc clears the bar at %s" % sz)
		t.check(not d._name_label.get_global_rect().intersects(d._logo.get_global_rect()), "name clear of the logo at %s" % sz)
		# (the HBox sorts its children deferred, so check the row itself and that the buttons fit in it)
		var row: Rect2 = d._button_row.get_global_rect()
		t.check(absf(row.get_center().x - sz.x / 2.0) <= d.k * 2.0, "button row centred at %s: %s" % [sz, row])
		t.check(d._button_row.get_combined_minimum_size().x <= row.size.x + 0.5, "buttons fit the row at %s" % sz)
		t.check(screen.encloses(row) and row.position.y >= bar_top, "button row inside the bar at %s" % sz)
	# Run frames: every part of the loop, ship on both sides of the globe.
	var front := 0
	var back := 0
	for i in 240:
		d._process(1.0)
		if d._ship.get_index() > d._globe.get_index():
			front += 1
		else:
			back += 1
	t.check(front > 40 and back > 40, "ship passes in front of and behind the globe (%d / %d)" % [front, back])
	t.check(d._reveal >= 1.0, "surface fully revealed")
	d.queue_free()
