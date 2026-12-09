extends RefCounted
## Home design "timelapse": contract, seamless loop maths, and the scene posed across the whole loop.
## Writes nothing to user:// (no prefs, no saves).

const SCENE := "res://ui/home/designs/timelapse/design.tscn"
const TL = preload("res://ui/home/designs/timelapse/timeline.gd")

func test_timelapse_loop_is_seamless(t) -> void:
	t.check(is_equal_approx(fposmod(TL.LOOP, TL.DAY), 0.0), "loop is a whole number of days")
	t.check(TL.LOOP >= 40.0 and TL.LOOP <= 60.0, "loop length 40..60 s: %.1f" % TL.LOOP)
	var e := 0.0001
	t.check(absf(TL.day_time(0.0) - TL.day_time(TL.LOOP - e)) < 0.001, "sky continuous at the seam")
	t.check(TL.g(0.0) == 0.0 and TL.g(TL.LOOP - e) == 0.0, "growth clock 0 at both ends")
	t.check(TL.fade(TL.LOOP - e) == 0.0, "colony fully faded before the seam")
	t.check(TL.g(TL.R0 - e) > 45.0, "grows ~48 s before the rewind")
	for b: Array in TL.BUILDINGS:
		t.check(float(b[6]) > 0.0, "%s appears after g = 0 (empty clearing at the seam)" % b[0])
		t.check(TL.build_progress(b, TL.R0 - 0.1) >= 1.0, "%s finished before the rewind" % b[0])
	var st: Array = TL.crop_state(0, 0.0)
	t.check(st[0] == 0.0 and st[1] == 0.0 and st[2] == 0.0, "fields bare at g = 0")
	# fields go green then gold at some point
	var green := false
	var gold := false
	for i in 200:
		var s: Array = TL.crop_state(3, 20.0 + i * 0.14)
		green = green or s[1] > 0.99
		gold = gold or s[2] > 0.99
	t.check(green and gold, "fields turn green and gold")
	# night and day both happen every day
	var dark := 0
	var light := 0
	for i in 60:
		var c: Array = preload("res://game/art/grade.gd").curve(TL.day_time(i * TL.DAY / 60.0))
		if c[1] > 0.6: dark += 1
		if c[1] < 0.05: light += 1
	t.check(dark > 5 and light > 20, "each day has night (%d) and daylight (%d)" % [dark, light])

func scene_test_timelapse_contract_and_frames(t) -> void:
	var n: Control = load(SCENE).instantiate()
	for s in ["singleplayer_pressed", "options_pressed", "quit_pressed"]:
		t.check(n.has_signal(s), "signal %s" % s)
	t.check(n.get("planet_name") == "Veyra", "planet_name default Veyra")
	t.check(n.get("version_text") == "v" + String(ProjectSettings.get_setting("application/config/version")), "version_text default")
	t.root.add_child(n)
	t.check(not n._standalone, "hosted design is not standalone (Quit must not close the game)")
	n.planet_name = "Ostra"
	n.version_text = "test build"
	var got := []
	n.singleplayer_pressed.connect(func(): got.append("s"))
	n.options_pressed.connect(func(): got.append("o"))
	n.quit_pressed.connect(func(): got.append("q"))
	var buttons: Array = n.find_children("*", "Button", true, false)
	var names := buttons.map(func(b): return b.text)
	t.check(names == ["Singleplayer", "Options", "Quit"], "exactly three buttons: %s" % str(names))
	for b in buttons:
		t.check(b.focus_mode == Control.FOCUS_ALL, "%s takes keyboard focus" % b.text)
		b.pressed.emit()
	t.check(got == ["s", "o", "q"], "buttons emit the contract signals: %s" % str(got))
	# pose every moment of the loop, then run frames
	for i in 216:
		n.seek(i * TL.LOOP / 216.0)
	for i in 120:
		n._process(1.0 / 60.0)
	n.seek(10.0)
	t.check(String(n._stamp.text).begins_with("OSTRA"), "stamp uses planet_name: %s" % n._stamp.text)
	t.check(n._version.text == "test build", "version line follows version_text")
	n.seek(44.0)
	t.check(n._world.lights.size() > 3 or n._world.darkness < 0.2, "lights exist once built")
	n.seek(TL.LOOP - 0.5)
	var vis := 0
	for d: Dictionary in n._world._blds:
		if (d["root"] as Node2D).visible:
			vis += 1
	t.check(vis == 0, "empty clearing just before the seam (%d buildings visible)" % vis)
	n.seek(44.0)
	vis = 0
	for d: Dictionary in n._world._blds:
		if (d["root"] as Node2D).visible:
			vis += 1
	t.check(vis >= 10, "full colony at t 44 (%d visible)" % vis)
	# Timing is informational here (the suite shares the CPU); startup is measured windowed instead.
	print("  timelapse design build %.0f ms (world %.0f ms)" % [n.startup_ms, n._world.ms.get("total", -1.0)])
	t.check(n._world.ms.get("total", 0.0) > 0.0, "world build timed")
	n.queue_free()
