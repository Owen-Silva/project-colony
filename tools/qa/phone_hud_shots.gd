extends SceneTree
## Lane phone-hud: small windows. The crew and zone bar with the small map, the first steps beside BUILD, the PAUSED line
## with squad buttons, news on every full page. Pictures <out>/<step>.png; a measured overlap is a "PH ROW BAD" line.
##   godot --path . --resolution 320x568 --rendering-driver opengl3 -s tools/qa/phone_hud_shots.gd --no-title --seed=424242 -- --size=320x568 --out=shots
## Last line: "PH DONE <size> shots=N bad=N errors=N". The same tool runs on an older tree (before pictures).

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const AD = preload("res://sim/army/army_defs.gd")
const CmdArmy = preload("res://sim/army/commands_army.gd")
const AS = preload("res://tests/test_army_screen.gd")
const UL = preload("res://tests/test_ui_left.gd")
const QaLib = preload("res://tools/qa/qa_lib.gd")
const Sandbox = preload("res://sim/sandbox.gd")
const Fake = preload("res://tools/econ_ui_fake.gd")
const NEWS := "The town charter is signed. The town's money is the crown. Your families can now earn, spend and save it, and the Economy screen shows where it goes."

class Errs extends Logger:
	var count := 0
	func _log_error(_f: String, file: String, line: int, code: String, why: String, _e: bool, kind: int,
			_bt: Array[ScriptBacktrace]) -> void:
		if kind == ERROR_TYPE_ERROR or kind == ERROR_TYPE_SCRIPT:
			count += 1
			print("PH error: %s:%d: %s" % [file, line, why if why != "" else code])

var main
var qa
var s
var c
var out := "shots"
var size := Vector2i(1280, 720)
var errs := Errs.new()
var bad := 0
var nshot := 0

func _initialize() -> void:
	OS.add_logger(errs)
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
		elif a.begins_with("--size="):
			var p := a.substr(7).split("x")
			size = Vector2i(int(p[0]), int(p[1]))
	DirAccess.make_dir_recursive_absolute(out)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	_run.call_deferred()

func row(step: String, good: bool, got) -> void:
	if not good:
		bad += 1
	print("PH ROW %s | %s | %s" % ["ok " if good else "BAD", step, str(got).replace("\n", " / ")])

func info(step: String, got) -> void:
	print("PH INFO | %s | %s" % [step, str(got).replace("\n", " / ")])

func settle() -> void:
	await qa.frames(3)
	await qa.wait(0.6)
	await qa.frames(3)

func shot(name: String) -> void:
	await qa.frames(3)
	nshot += 1
	root.get_texture().get_image().save_png(out.path_join(name + ".png"))

func apart(step: String, a: Rect2, b: Rect2) -> void:
	if a.has_area() and b.has_area():
		row(step, not a.intersects(b), "%s and %s" % [a, b])

func storm(on: bool) -> void:
	s.storm_t = 0
	s.storm_next = s.tick + (Defs.STORM_WARN / 2 if on else Defs.STORM_WARN * 4)

func rect(n) -> Rect2:
	return n.get_global_rect() if n is Control and n.is_visible_in_tree() else Rect2()

func _run() -> void:
	qa = QaLib.new(self, out)
	qa.main = main
	await qa.set_window(size)
	await qa.frames(30)
	Sim.citizens_new_worlds = true
	s = AS._with_barracks(4242)[0]
	Sim.citizens_new_worlds = false
	c = s.colony
	c.tech.unlock_all(true)
	var kinds := ["militia", "archer", "mortar"]
	for i in 3:
		AS._apply_now(s, [CmdArmy.army_spawn(s.tick, kinds[i], AD.player_faction(0), posmod(c.home.x + 8 + i, Defs.WORLD_W), c.home.y, 5)])
	info("charter", Sandbox.charter(s))
	main._attach(s)
	if main.title != null and main.title.visible:
		main.title.visible = false
	if main.landing_laws != null and main.landing_laws.is_open():
		main.landing_laws.close()
	main.playing = true
	main.set_hand("")
	s.paused = true
	storm(false)
	main.mouse_override = Vector2(4, 4)
	await settle()
	if main.hud_survival.help.visible:
		main.hud_survival.help_close.pressed.emit()
	await settle()
	await step_goals()
	await step_bars()
	await step_squads()
	await step_pages()
	print("PH DONE %dx%d shots=%d bad=%d errors=%d" % [size.x, size.y, nshot, bad, errs.count])
	quit(0)

func map_rect() -> Rect2:
	return rect(main.minimap)

func step_goals() -> void:
	await shot("3_calm")
	await qa.tap(KEY_1)
	await settle()
	var g = main.get_node_or_null("GoalCards")
	if g != null and g.shown != "":
		var r: Rect2 = rect(g.wait_btn if g.shown == "wait" else g.col)
		row("first steps on the screen", Rect2(Vector2.ZERO, size).encloses(r), r)
		apart("first steps and BUILD", r, rect(main.build_mode.dock))
	await shot("3_steps")
	await qa.tap(KEY_ESCAPE)
	await settle()

func bar_rows(what: String, buttons: Dictionary) -> void:
	for kind in buttons:
		apart("%s %s and the small map" % [what, kind], rect(buttons[kind]), map_rect())

func step_bars() -> void:
	main.open_command()
	await settle()
	var cm = main.command
	if not cm.zones_open:
		s.paused = false              # the button comes with the town's charter
		await qa.wait(1.0)
		s.paused = true
	await settle()
	bar_rows("crew bar", cm.buttons)
	await shot("1_crew")
	if cm.zone_buttons.is_empty():
		row("the zone bar has buttons", false, cm.zones_open)
	else:
		cm.zone_buttons[cm.zone_buttons.keys()[0]].pressed.emit()
		await settle()
		bar_rows("zone bar", cm.zone_buttons)
		await shot("1_zones")
	cm.leave(true)
	await settle()

func step_squads() -> void:
	s.paused = true
	# A fourth squad: with three the row of buttons ends just where the line begins at 568x320.
	AS._apply_now(s, [CmdArmy.army_spawn(s.tick, "militia", AD.player_faction(0), posmod(c.home.x + 12, Defs.WORLD_W), c.home.y, 5)])
	await settle()
	main.squad_chips.set_selection([main.squad_chips._ids[0]])
	main.squad_chips.refresh()
	await settle()
	info("squad buttons", main.squad_chips.strip_rects())
	row("four squads and Hold / Stop / Retreat", main.squad_chips.strip_rects().size() >= 7, main.squad_chips.strip_rects().size())
	for r: Rect2 in main.squad_chips.strip_rects():
		apart("PAUSED line and a squad button", rect(main.hud.status_label), r)
	info("PAUSED line", "%s %s" % [main.hud.status_label.text, rect(main.hud.status_label)])
	await shot("4_paused")
	await qa.tap(KEY_ESCAPE)
	await settle()

## News while each full page is open.
func step_pages() -> void:
	var pages := [
		["overview", main.overview, func(): main.overview.open(s)],
		["people", main.cit_ui.people, func(): main.cit_ui.people.open()],
		["research", main.tech_screen, func(): main.tech_screen.open(s)],
		["government", main.cit_ui.gov, func(): main.cit_ui.gov.open()],
		["economy", main.econ_screen, func(): main.econ_screen.use_fake(Fake.make("boom")); main.econ_screen.open(s)],
		["trade", main.trade_screen, func(): main.trade_screen.open(s)],
		["army", main.army_screen, func(): main.army_screen.open(s)],
	]
	for p in pages:
		(p[2] as Callable).call()
		main.hud.clear_news()
		await settle()
		await shot("5_%s_calm" % p[0])
		main.hud.toast(NEWS)
		await settle()
		var news: Rect2 = rect(main.hud.toast_box)
		row("%s: the news is up" % p[0], news.has_area(), news)
		for w: Array in UL._words(p[1].panel):
			apart("%s: news and '%s'" % [p[0], String(w[0]).left(20)], news, w[1])
		await shot("5_%s" % p[0])
		main.hud.clear_news()
		p[1].close()
		await settle()
