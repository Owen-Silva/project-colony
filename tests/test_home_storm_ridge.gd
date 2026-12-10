extends RefCounted
## storm_ridge home design: contract (signals, properties, three buttons), a seamless weather loop,
## and the scene running frames headless without errors. Uses no user:// paths.

const SCENE := "res://ui/home/designs/storm_ridge/design.tscn"
const Design = preload("res://ui/home/designs/storm_ridge/design.gd")

func test_storm_ridge_loop_is_seamless(t) -> void:
	t.check(absf(Design.storm_at(0.0) - Design.storm_at(1.0)) < 1e-5, "storm strength loops")
	t.check(Design.storm_at(0.5) < 0.2 and Design.storm_at(0.0) > 0.95, "storm eases to a drizzle at mid-loop")
	var a: Dictionary = Design.lightning_at(0.0)
	var b: Dictionary = Design.lightning_at(1.0)
	t.check(absf(float(a["flash"]) - float(b["flash"])) < 1e-5 and absf(float(a["sheet"]) - float(b["sheet"])) < 1e-5,
		"lightning state identical at both ends of the loop")
	var peak := 0.0
	for i in 7200:
		peak = maxf(peak, float(Design.lightning_at(i / 7200.0)["flash"]))
	t.check(peak > 0.9, "a full white-blue flash happens in the loop (peak %.2f)" % peak)
	# Every lantern/flag/tree frequency is a whole number per loop: compare the angle at 0 and 1.
	t.check(absf(Design._lantern_angle(0.0, 1.0) - Design._lantern_angle(1.0, 1.0)) < 1e-4, "lantern swing loops")

func scene_test_storm_ridge_contract(t) -> void:
	var ps = load(SCENE)
	t.check(ps is PackedScene, "design.tscn loads")
	if not ps is PackedScene:
		return
	var d: Control = ps.instantiate()
	t.root.add_child(d)
	for s in ["singleplayer_pressed", "options_pressed", "quit_pressed"]:
		t.check(d.has_signal(s), "has signal " + s)
	t.check(d.get("planet_name") == "Veyra", "planet_name default Veyra")
	t.check(d.get("version_text") == "v" + String(ProjectSettings.get_setting("application/config/version")), "version_text default")
	d.planet_name = "Kestrel"
	d.version_text = "v test"
	t.check(d.get_node("Column/Panel/Buttons/Planet").text.contains("KESTREL"), "planet label follows planet_name")
	t.check(d.get_node("Version").text == "v test", "version label follows version_text")
	var names: Array = []
	for b in d.buttons:
		names.append(b.text)
	t.check(names == ["Singleplayer", "Options", "Quit"], "exactly the three buttons: %s" % [names])
	var got := []
	d.singleplayer_pressed.connect(func(): got.append("s"))
	d.options_pressed.connect(func(): got.append("o"))
	d.quit_pressed.connect(func(): got.append("q"))
	for b in d.buttons:
		b.pressed.emit()          # not standalone here, so Quit must not close the runner
	t.check(got == ["s", "o", "q"], "buttons emit their signals in order: %s" % [got])
	t.check(d.buttons[0].focus_mode == Control.FOCUS_ALL, "buttons take keyboard focus")
	t.check(d.buttons[2].focus_neighbor_bottom == d.buttons[2].get_path_to(d.buttons[0]), "arrow focus wraps")
	# Run the loop through several phases, including strikes and the lull.
	for u in [0.0, 0.021, 0.25, 0.5, 0.775, 0.862, 0.999]:
		d.set_phase(u)
		d._process(0.016)
	d.queue_free()
