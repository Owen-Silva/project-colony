extends RefCounted
## Home design "landing_day": contract (signals, vars, three buttons), the timeline loops without a
## seam, and the scene runs a whole landing loop of frames without errors. Writes nothing to user://.

const DESIGN := "res://ui/home/designs/landing_day/design.tscn"
const TL = preload("res://ui/home/designs/landing_day/timeline.gd")
const Loader = preload("res://ui/home/home_loader.gd")

## The picture at the loop point: what fades in at the end must be exactly the start.
func test_landing_day_timeline_is_seamless(t) -> void:
	var eps := 0.0005
	t.check(TL.fade_w(0.0) == 0.0 and TL.fade_w(TL.LOOP - TL.FADE) == 0.0, "no fade outside the last FADE s")
	t.check(absf(TL.fade_w(TL.LOOP - eps) - 1.0) < 0.01, "fully crossfaded at the loop end")
	# the incoming state at LOOP - eps is state(-eps), which must match state(0)
	var a := TL.craft_ground(-eps)
	var b := TL.craft_ground(0.0)
	t.check(a.distance_to(b) < 0.1, "craft ground continuous at the loop point: %s vs %s" % [a, b])
	t.check(absf(TL.craft_alt(-eps) - TL.craft_alt(0.0)) < 0.1, "altitude continuous at the loop point")
	t.check(TL.ground_thrust(TL.LOOP - TL.FADE) < 0.001, "engines off before the crossfade starts")
	# continuity everywhere in the cycle (no pops): small steps never jump far
	var prev: Vector2 = TL.craft_draw(-TL.FADE)[0]
	var worst := 0.0
	var x := -TL.FADE
	while x < TL.LOOP:
		x += 1.0 / 120.0
		var p: Vector2 = TL.craft_draw(x)[0]
		worst = maxf(worst, p.distance_to(prev))
		prev = p
	t.check(worst < 3.5, "craft never moves more than 3.5 art px per 1/120 s (max %.2f)" % worst)
	t.check(absf(TL.craft_alt(TL.T_TOUCH + 1.0)) < 0.01, "craft on the ground after touchdown")
	# everyone is out, standing still, before the crossfade starts
	for i in TL.PEOPLE.size():
		var q := TL.person(i, TL.LOOP - TL.FADE)
		t.check(q["visible"] and q["anim"] == "idle", "colonist %d idle before the fade (%s)" % [i, q.get("anim", "-")])
	for i in TL.CRATES.size():
		var c := TL.crate(i, TL.LOOP - TL.FADE)
		t.check(c["visible"] and c["lift"] == 0.0, "crate %d landed before the fade" % i)

func scene_test_landing_day_contract_and_frames(t) -> void:
	t.check(ResourceLoader.exists(DESIGN), "design.tscn exists")
	t.check(Loader.list_designs().has("landing_day"), "the home loader lists landing_day")
	var d = Loader.load_design("landing_day")
	t.check(d != null and d.get_meta("design_id", "") == "landing_day", "loader instances landing_day (no basic fallback)")
	if d == null:
		return
	for s in ["singleplayer_pressed", "options_pressed", "quit_pressed"]:
		t.check(d.has_signal(s), "signal " + s)
	t.check(d.get("planet_name") == "Veyra", "planet_name default Veyra")
	t.check(d.get("version_text") == "v" + String(ProjectSettings.get_setting("application/config/version")), "version_text default")
	t.root.add_child(d)
	d.planet_name = "Tessa"
	d.version_text = "test build"
	t.check(d.get_node("Panel/Column/Header/Planet").text.contains("Tessa"), "planet_name shown in the header")
	t.check(d.get_node("Version").text == "test build", "version_text shown")
	var names: Array = []
	for b in d.buttons:
		names.append(b.text)
	t.check(names == ["Singleplayer", "Options", "Quit"], "exactly the three buttons in order: %s" % [names])
	var got: Array = []
	d.singleplayer_pressed.connect(func(): got.append("s"))
	d.options_pressed.connect(func(): got.append("o"))
	d.quit_pressed.connect(func(): got.append("q"))
	for b in d.buttons:
		b.pressed.emit()          # not standalone: Quit only emits, never closes the runner
	t.check(got == ["s", "o", "q"], "buttons emit their signals: %s" % [got])
	t.check(d.buttons[0].focus_mode == Control.FOCUS_ALL, "buttons take keyboard focus")
	t.check(String(d.buttons[0].focus_neighbor_top) != "", "arrow focus wraps")
	# Run a whole landing loop plus the wrap (incl. both crossfade layers) at 30 fps of game time.
	d.paused_anim = false
	var steps := int(TL.LOOP * 30.0) + 60
	for i in steps:
		d._process(1.0 / 30.0)
	t.check(d.cycle_time() >= 0.0 and d.cycle_time() < TL.LOOP, "cycle time wraps inside the loop")
	# Also a bigger layout (1080p) to exercise the scale switch.
	d.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT)
	d.size = Vector2(1920, 1080)
	t.check(d.ui_scale == 3, "1080p uses ui scale 3 (got %d)" % d.ui_scale)
	var panel: Control = d.get_node("Panel")
	var r := Rect2(panel.position, panel.size)
	t.check(Rect2(Vector2.ZERO, d.size).encloses(r), "panel inside the screen at 1080p: %s" % r)
	var logo: Control = d.get_node("Logo")
	t.check(Rect2(Vector2.ZERO, d.size).encloses(Rect2(logo.position, logo.size)), "logo inside the screen at 1080p")
	t.check(not r.intersects(Rect2(logo.position, logo.size)), "logo and panel do not overlap")
	for i in 30:
		d._process(1.0 / 30.0)
	d.queue_free()
