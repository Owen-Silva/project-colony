extends RefCounted
## Home design "valley_dawn" (ui/home/designs/valley_dawn/): loads headless, honours the home contract
## (3 signals, planet_name, version_text, three buttons), runs frames across the whole loop without
## errors, and the loop point is seamless (phase 1 == phase 0 for every loop-driven value).

const SCENE := "res://ui/home/designs/valley_dawn/design.tscn"
const HomeLoader = preload("res://ui/home/home_loader.gd")

func test_valley_dawn_scene_loads(t) -> void:
	t.check(ResourceLoader.exists(SCENE), "design.tscn exists")
	var ps = load(SCENE)
	t.check(ps is PackedScene, "design.tscn is a PackedScene")
	t.check(HomeLoader.list_designs().has("valley_dawn"), "loader lists valley_dawn")

func scene_test_valley_dawn_contract_and_loop(t) -> void:
	var n: Control = load(SCENE).instantiate()
	for s in ["singleplayer_pressed", "options_pressed", "quit_pressed"]:
		t.check(n.has_signal(s), "signal %s" % s)
	t.check(n.get("planet_name") == "Veyra", "planet_name default Veyra")
	t.check(n.get("version_text") == "v" + String(ProjectSettings.get_setting("application/config/version")), "version_text default")
	t.root.add_child(n)
	# the default design shows the real project version (vX.Y.Z) out of the box, not a hard-coded stage text
	var shown := "v" + String(ProjectSettings.get_setting("application/config/version"))
	t.check(_texts(n).has(shown), "project version %s shown on the title" % shown)
	# contract values reach the screen
	n.planet_name = "Tessaly"
	n.version_text = "test build 9"
	var texts := _texts(n)
	t.check(texts.any(func(s): return s.contains("Tessaly")), "planet name shown")
	t.check(texts.has("test build 9"), "version text shown")
	# exactly three buttons, in order, focusable, wrapping focus
	var labels: Array = []
	for b in n.buttons:
		labels.append((b as Button).text)
		t.check((b as Button).focus_mode == Control.FOCUS_ALL, "%s focusable" % b.text)
	t.check(labels == ["Singleplayer", "Options", "Quit"], "buttons: %s" % [labels])
	t.check(n.buttons[0].get_node(n.buttons[0].focus_neighbor_top) == n.buttons[2], "up from Singleplayer wraps to Quit")
	# signals fire from the buttons (not standalone: Quit must not close the test run)
	var got: Array = []
	n.singleplayer_pressed.connect(func(): got.append("sp"))
	n.options_pressed.connect(func(): got.append("opt"))
	n.quit_pressed.connect(func(): got.append("quit"))
	for b in n.buttons:
		(b as Button).pressed.emit()
	t.check(got == ["sp", "opt", "quit"], "signals emitted: %s" % [got])
	# run frames over the whole loop (5 s steps + some 60 fps frames) without script errors
	for i in 40:
		n._process(5.0)
	for i in 120:
		n._process(1.0 / 60.0)
	# loop point: every loop-driven value at u = 1 equals u = 0
	var a: Dictionary = n.state_at(0.0)
	var b2: Dictionary = n.state_at(1.0)
	t.check((a["cam"] as Vector2).distance_to(b2["cam"]) < 0.01, "camera returns to its start: %s vs %s" % [a["cam"], b2["cam"]])
	t.check(absf(float(a["morning"]) - float(b2["morning"])) < 1e-6, "light returns to its start")
	t.check((a["tint"] as Color).is_equal_approx(b2["tint"]) and absf(float(a["dark"]) - float(b2["dark"])) < 1e-6, "tint/darkness match at the loop point")
	t.check((a["birds"] as Array).is_empty() and (b2["birds"] as Array).is_empty(), "no birds on screen at the loop point")
	# the camera never jumps: max step between 1/600-loop samples stays small
	var worst := 0.0
	var prev: Vector2 = n.state_at(0.0)["cam"]
	for i in range(1, 601):
		var c: Vector2 = n.state_at(i / 600.0)["cam"]
		worst = maxf(worst, c.distance_to(prev))
		prev = c
	t.check(worst < 8.0, "camera moves smoothly (max %.2f px per 0.25 s)" % worst)
	# the world is real terrain from the generator and covers the whole drift path
	var w = n.get_node("WorldViewport/Valley")
	t.check(w.map.size() == w.RH and (w.map[0] as Array).size() == w.RW, "region built %dx%d" % [w.RW, w.RH])
	for sz in [Vector2(1280, 720), Vector2(1920, 1080), Vector2(1366, 768), Vector2(2560, 1080)]:
		var k := floorf(sz.y / 360.0)
		var half: Vector2 = sz / k / 2.0 + Vector2(2, 2)
		var inside := true
		for i in 101:
			var c: Vector2 = n.state_at(i / 100.0)["cam"]
			if c.x - half.x < 0.0 or c.y - half.y < 0.0 or c.x + half.x > w.RW * 32 or c.y + half.y > w.RH * 32:
				inside = false
		t.check(inside, "view stays inside the generated region at %dx%d" % [sz.x, sz.y])
	n.seek(0.5)
	t.check(n.state_at(0.5)["morning"] > 0.99, "golden light half way")
	n.queue_free()

func _texts(n: Node) -> Array:
	var out: Array = []
	for c in n.find_children("*", "Label", true, false):
		out.append((c as Label).text)
	return out
