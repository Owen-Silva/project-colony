extends RefCounted
## Home design "night_camp" (ui/home/designs/night_camp/): loads headless, honours the home contract
## (signals, planet_name, version_text, three buttons), lays out without clipping at the three target
## sizes, runs frames without errors, and every motion is periodic over LOOP (no seam at the wrap).

const HomeLoader = preload("res://ui/home/home_loader.gd")
const PATH := "res://ui/home/designs/night_camp/design.tscn"

func _make(t, sz: Vector2) -> Control:
	var d: Control = load(PATH).instantiate()
	t.root.add_child(d)
	d.set_anchors_preset(Control.PRESET_TOP_LEFT)     # free size (the headless viewport is 64x64)
	d.size = sz
	d._rebuild()
	return d

func scene_test_night_camp_contract(t) -> void:
	t.check(ResourceLoader.exists(PATH), "design.tscn exists")
	var d := _make(t, Vector2(1280, 720))
	for s in ["singleplayer_pressed", "options_pressed", "quit_pressed"]:
		t.check(d.has_signal(s), "signal " + s)
	t.check(d.planet_name == "Veyra", "planet_name default Veyra")
	t.check(d.version_text == "v" + String(ProjectSettings.get_setting("application/config/version")), "version_text default")
	t.check(d.buttons.size() == 3, "three buttons")
	var labels := []
	for b: Button in d.buttons:
		labels.append(b.text)
		t.check(b.focus_mode == Control.FOCUS_ALL, b.text + " takes keyboard focus")
	t.check(labels == ["Singleplayer", "Options", "Quit"], "button labels: %s" % str(labels))
	var b0: Button = d.buttons[0]
	t.check(b0.get_node(b0.focus_neighbor_top) == d.buttons[2] and b0.get_node(b0.focus_neighbor_bottom) == d.buttons[1],
		"arrow focus wraps top <-> bottom")
	var got := []
	d.singleplayer_pressed.connect(func(): got.append("s"))
	d.options_pressed.connect(func(): got.append("o"))
	d.quit_pressed.connect(func(): got.append("q"))
	for b: Button in d.buttons:
		b.pressed.emit()
	t.check(got == ["s", "o", "q"], "buttons emit their signals (not standalone: no quit): %s" % str(got))
	var before: Texture2D = d._note.texture
	d.planet_name = "Kesh"
	d.version_text = "test build"
	t.check(d._note.texture != before and d._note.texture.get_width() > 0, "note repaints on planet/version change")
	# focus shows on the plank (drawn in the signpost canvas)
	b0.grab_focus()
	d._update(false)
	t.check(String(d._planks[0]["key"]).ends_with("true"), "focused plank drawn with the focus ring")
	d.queue_free()

func scene_test_night_camp_layout_no_clipping(t) -> void:
	for sz: Vector2 in [Vector2(1280, 720), Vector2(1920, 1080), Vector2(1366, 768)]:
		var d := _make(t, sz)
		var view := Rect2(Vector2.ZERO, sz)
		for b: Button in d.buttons:
			t.check(view.encloses(Rect2(b.position, b.size)), "%s inside %s: %s" % [b.text, str(sz), str(Rect2(b.position, b.size))])
		var k: int = d.ui_scale
		t.check(k == int(sz.y / 360.0), "ui scale %d at %s" % [k, str(sz)])
		var note: Sprite2D = d._note
		var note_r := Rect2(note.position * k, Vector2(note.texture.get_size()) * k)
		t.check(view.encloses(note_r), "note inside at %s" % str(sz))
		var board: Vector2 = Vector2(d._tex["board"].get_size()) * k
		t.check(board.x < sz.x * 0.5 and board.y < sz.y * 0.4, "logo board fits the left side at %s" % str(sz))
		var fire_px: Vector2 = d._fire * 2.0 * k
		t.check(view.has_point(fire_px) and fire_px.x > d.buttons[0].position.x + d.buttons[0].size.x,
			"campfire on screen, right of the signpost at %s" % str(sz))
		var wc := Vector2(d._world_vp.size * 2 * k)
		var sc := Vector2(d._sign_vp.size * k)
		t.check(wc.x >= sz.x and wc.y >= sz.y and sc.x >= sz.x and sc.y >= sz.y, "canvases cover the window")
		d.queue_free()

func scene_test_night_camp_runs_frames(t) -> void:
	var d := _make(t, Vector2(1280, 720))
	for i in 600:                                     # 10 s at 60 fps, driven by hand (headless)
		d._process(1.0 / 60.0)
	t.check(d._t > 9.9 and d._t < 10.1, "clock advanced: %.2f" % d._t)
	for i in 600:                                     # then across the loop point with big steps
		d._process(0.25)
	t.check(d._t >= 0.0 and d._t < d.LOOP, "clock wraps inside the loop")
	d.queue_free()

func scene_test_night_camp_loops_seamlessly(t) -> void:
	var d := _make(t, Vector2(1280, 720))
	var L: float = d.LOOP
	var bad := 0
	for i in 200:
		var tt := i * 0.4813
		if absf(d.fire_strength(tt) - d.fire_strength(tt + L)) > 1e-4:
			bad += 1
		for a: Dictionary in d._actors:
			var seq: Array = a["seq"]
			var i0: int = seq[int(floor((tt + a["off"]) / a["step"])) % seq.size()]
			var i1: int = seq[int(floor((tt + L + a["off"]) / a["step"])) % seq.size()]
			if i0 != i1:
				bad += 1
	t.check(bad == 0, "fire light + every animation identical at t and t + LOOP (%d mismatches)" % bad)
	for a: Dictionary in d._actors:
		var steps: float = L / a["step"]
		t.check(absf(steps - roundf(steps)) < 1e-6 and int(roundf(steps)) % a["seq"].size() == 0,
			"animation cycle divides the loop (%d steps, seq %d)" % [int(steps), a["seq"].size()])
	for e: Array in d.EYES:
		t.check(e[0] >= 0.0 and e[0] + e[1] < L, "eye glint inside the loop")
	d.queue_free()

func scene_test_night_camp_loader_picks_it(t) -> void:
	t.check(HomeLoader.list_designs().has("night_camp"), "loader lists night_camp")
	var n: Node = HomeLoader.load_design("night_camp")
	t.check(n != null and n.get_meta("design_id", "") == "night_camp", "loader instances night_camp, not the fallback")
	if n:
		n.free()
