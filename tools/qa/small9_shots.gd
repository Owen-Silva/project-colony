extends SceneTree
## Lane small-9, pictures of the running game at one window size (tools/qa/cloud_small9_shots.sh):
##   outline: a house in hand, on land and then with the hero in the water; laying a road there too
##   alarm:   the card of an army at the town, with nothing open, on every page, then its Show button pressed
## Staged, said here: the water under the hero is set by hand, and the words of the army's card are a fixed text.
## "S9P <size> ..." lines tell the places; ends with "S9P DONE <size> shots=N".

const QaLib = preload("res://tools/qa/qa_lib.gd")
const Town = preload("res://tests/test_crew_wage.gd")
const Defs = preload("res://sim/defs.gd")

var main
var s
var qa
var out := "shots"
var tag := "x"

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
		elif a.begins_with("--tag="):
			tag = a.substr(6)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	current_scene = main
	qa = QaLib.new(self, out)
	qa.main = main
	_run.call_deferred()

func say(what: String) -> void:
	print("S9P %s %s" % [tag, what])

## A fault: the script that runs this ends with SHOTS BAD.
func _bad(what: String) -> void:
	print("S9P BAD %s %s" % [tag, what])

func _run() -> void:
	await qa.frames(30)
	s = Town._town(43, true)
	main.prefs.path = "user://s9_prefs.cfg"
	main._attach(s)
	if main.title != null and main.title.visible:
		main.title.visible = false
	if main.landing_laws != null and main.landing_laws.is_open():
		main.landing_laws.close()
	main.hud_survival.close_help()
	main.playing = true
	s.paused = true
	await qa.wait(2.0)
	await _outline()
	await _alarm()
	print("S9P DONE %s shots=%d" % [tag, qa.shots.size()])
	quit(0)

func _outline() -> void:
	var h: Vector2i = s.hero_tile()
	var was: int = s.world.tile(h.x, h.y)
	var vp: Vector2 = root.get_visible_rect().size
	for step: Array in [["land", Defs.Terrain.GRASS], ["water", Defs.Terrain.WATER]]:
		s.world.set_tile(h.x, h.y, step[1])
		main.build_kind = "house"
		for at: Vector2 in [vp * Vector2(0.62, 0.42), vp * Vector2(0.4, 0.4), vp * Vector2(0.5, 0.62), vp * Vector2(0.35, 0.55)]:
			main.mouse_override = at
			await qa.wait(0.3)
			if main.ghost_ok:
				break
		say("house, hero on %s: outline %s, tip '%s'" % [step[0], "green" if main.ghost_ok else "red",
			main.hud_colony.tip.text if main.hud_colony._tip_box.is_visible_in_tree() else ""])
		await qa.shot("%s_outline_%s" % [tag, step[0]])
	main.build_kind = ""
	s.world.set_tile(h.x, h.y, was)
	await qa.wait(0.3)

func _alarm() -> void:
	main.mouse_override = Vector2(4, 4)
	var box = main.hud.army_banner
	var home: Vector2i = s.colony.home
	box.set_process(false)       # (no army is there: its own look would take the words away again)
	process_frame.connect(func(): main.hud.place_banner(box))
	box._row(s, 1, "Kaekhe's army has landed 217 tiles away: 11 soldiers")
	(box.find_child("Show", true, false) as Button).pressed.connect(func(): box.show_army.emit(home.x, home.y))
	await qa.wait(0.8)
	await _card("none", null)
	var pages := [
		["overview", main.overview, func(): main.overview.open(s)],
		["people", main.cit_ui.people, func(): main.cit_ui.people.open()],
		["research", main.tech_screen, func(): main.tech_screen.open(s)],
		["government", main.cit_ui.gov, func(): main.cit_ui.gov.open()],
		["economy", main.econ_screen, func(): main.econ_screen.open(s)],
		["trade", main.trade_screen, func(): main.trade_screen.open(s)],
		["army", main.army_screen, func(): main.army_screen.open(s)],
		["build", main.inventory, func(): main.inventory.open(s)],
	]
	for pg: Array in pages:
		(pg[2] as Callable).call()
		await qa.wait(1.2)
		await _card(pg[0], pg[1])
		if pg[0] == "people":
			qa.click((box.find_child("Show", true, false) as Button).get_global_rect().get_center())
			await qa.wait(0.8)
			if pg[1].is_open() or not box.is_visible_in_tree():
				_bad("Show pressed on %s: the page is still open or the card is away" % pg[0])
			say("Show pressed on %s: page %s, card %s" % [pg[0], "open" if pg[1].is_open() else "shut", "up" if box.is_visible_in_tree() else "away"])
			await qa.shot("%s_alarm_after_show" % tag)
		if pg[1].is_open():
			pg[1].close()
		await qa.wait(0.4)

## Where the card is, and which buttons and tiles of the open page lie under it.
func _card(name: String, page) -> void:
	var box = main.hud.army_banner
	var r: Rect2 = box.get_global_rect()
	var under := []
	if page != null:
		for b: Control in page.panel.find_children("*", "Control", true, false):
			var tile: bool = b is Container and not b is ScrollContainer and b.mouse_filter == Control.MOUSE_FILTER_STOP \
				and not b.gui_input.get_connections().is_empty()
			if (b is BaseButton or tile) and b.is_visible_in_tree() and _seen(b, page.panel).intersects(r):
				under.append(String(b.name))
	if not box.is_visible_in_tree():
		_bad("alarm on %s: the card is not shown" % name)
	elif not root.get_visible_rect().encloses(r):
		_bad("alarm on %s: the card %s is not wholly on the screen" % [name, r])
	elif page != null and r.intersects(page.panel.get_global_rect()) and main.hud._layer_of(box) <= main.hud._layer_of(page.panel):
		_bad("alarm on %s: the page lies over the card %s" % [name, r])
	if not under.is_empty():
		_bad("alarm on %s: the card covers %s" % [name, under])
	say("alarm on %s: %s %s, buttons under it %s" % [name, "up" if box.is_visible_in_tree() else "AWAY", r, under])
	await qa.shot("%s_alarm_%s" % [tag, name])

func _seen(c: Control, top: Control) -> Rect2:
	var r := c.get_global_rect()
	var p := c.get_parent()
	while p != null and p != top:
		if p is Control and (p is ScrollContainer or p.clip_contents):
			r = r.intersection(p.get_global_rect())
		p = p.get_parent()
	return r
