extends SceneTree
## Lane play-1225: which building panels cut the line that says why nothing happens, and Research with long news up.
## Runs on this tree and on v0.3.2's, so it names nothing that is new here.
## "P25 <tag> <kind>: cut [...] reason [...]" per building; a line counts as cut when less than 90 % of its height is
## inside the scroll boxes and the window. Staged: the buildings are finished by debug_complete, the news is a fixed text.
## Ends with "P25 DONE <tag> shots=N". Run: tools/qa/cloud_post1225.sh

const QaLib = preload("res://tools/qa/qa_lib.gd")
const Town = preload("res://tests/test_crew_wage.gd")
const Defs = preload("res://sim/defs.gd")
const Spot = preload("res://sim/sandbox.gd")
const LONG := "The town charter is signed. The town's money is the crown. Your families can now earn, spend and save it, and the Economy screen shows where it goes."
const KINDS := ["coal_generator", "smelter", "machine_shop", "glassworks", "cement_works", "electronics_plant", "kiln",
	"wind_turbine", "farm", "mill", "bakery", "sawmill", "quarry", "warehouse", "house"]
const REASONS := ["not connected", "no power", "status", "no ore", "worked out", "nothing left", "waiting", "needs a", "no worker", "stopped"]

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
	print("P25 %s %s" % [tag, what])

func _run() -> void:
	await qa.frames(30)
	s = Town._town(43, true)
	main.prefs.path = "user://p25_prefs.cfg"
	main._attach(s)
	if main.title != null and main.title.visible:
		main.title.visible = false
	if main.landing_laws != null and main.landing_laws.is_open():
		main.landing_laws.close()
	main.hud_survival.close_help()
	s.paused = true
	await qa.wait(2.0)
	for k: String in KINDS:
		var id := _put(k)
		if id > 0:
			await _panel(k, id)
	await _mines()
	await _research()
	print("P25 DONE %s shots=%d" % [tag, qa.shots.size()])
	quit(0)

func _put(kind: String, as_kind := "") -> int:
	var c = s.colony
	if Defs.bdef(kind).is_empty():
		say("%s: no such building here" % kind)
		return 0
	var p: Vector2i = Spot._spot(s, as_kind if as_kind != "" else kind, c.home)
	if p.x < 0:
		say("%s: no place found" % kind)
		return 0
	var id: int = c.place_checked(kind, p.x, p.y)
	if id <= 0:
		say("%s: not placed" % kind)
		return 0
	c.debug_complete(id)
	return id

func _panel(name: String, id: int) -> void:
	main.select_building(id)
	await qa.wait(0.8)
	var h = main.hud_colony
	if h.panel == null or not h.panel.is_visible_in_tree():
		say("%s: no panel" % name)
		return
	var box: Rect2 = root.get_visible_rect()
	for r: Control in [h._info_box, h._mid_box]:
		box = box.intersection(r.get_global_rect())
	var cut := []
	var why := []
	for l: Array in _lines(h._info):
		var r: Rect2 = l[1]
		var seen := maxf(0.0, r.intersection(box).size.y) / maxf(1.0, r.size.y) if r.intersects(box) else 0.0
		var pct := int(round(seen * 100.0))
		if pct < 90:
			cut.append("%d%% %s" % [pct, l[0]])
		for w: String in REASONS:
			if w in String(l[0]).to_lower():
				why.append("%d%% %s" % [pct, l[0]])
				break
	var alert: Label = h._alert
	say("%s: cut %s | reason %s | red %s | panel %s" % [name, cut, why, alert.text if alert.is_visible_in_tree() else "none", h.panel.get_global_rect()])
	await qa.shot("%s_%s" % [tag, name])
	main.deselect()
	await qa.frames(4)

## The label's text by the lines it is wrapped into: [text, place on the screen].
func _lines(lab: Label) -> Array:
	var res := []
	if not lab.is_visible_in_tree():
		return res
	var at := lab.get_global_rect().position
	var t := lab.text
	var y := -1.0e9
	for i in t.length():
		var b: Rect2 = lab.get_character_bounds(i)
		if b.size.y <= 0.0 or t[i] == "\n":
			continue
		if absf(b.position.y - y) > 1.0:
			y = b.position.y
			res.append(["", Rect2(at + b.position, b.size)])
		res[-1][0] += t[i]
		res[-1][1] = (res[-1][1] as Rect2).merge(Rect2(at + b.position, b.size))
	return res

func _mines() -> void:
	var c = s.colony
	var dep := {}
	for r: int in [40, 80, 160]:
		for d: Dictionary in c.world.deposits_in_rect(c.home.x - r, c.home.y - r, 2 * r + 1, 2 * r + 1):
			if dep.is_empty() and c.deposit_left(int(d.id)) > 0:
				dep = d
	var id := _put("mine", "sawmill")
	if id <= 0 or dep.is_empty():
		say("mine: deposit %s id %d" % [dep, id])
		return
	c.building(id)["dep"] = int(dep.id)
	await _panel("mine_digs", id)
	c.mined[int(dep.id)] = int(dep.amount)
	c.cit_host.recount_places()
	await _panel("mine_worked_out", id)
	var q := _put("quarry")
	if q > 0:
		c.building(q)["dry"] = 1
		c.cit_host.recount_places()
		await _panel("quarry_worked_out", q)

func _research() -> void:
	main.tech_screen.open(s)
	await qa.wait(0.8)
	await qa.shot("%s_research" % tag)
	main.hud.toast(LONG, [], 600000)
	await qa.wait(0.8)
	var n: Rect2 = main.hud.toast_box.get_global_rect()
	var under := []
	for x: Node in main.tech_screen.find_children("*", "Control", true, false) if main.tech_screen is Node else []:
		if (x is Button or x is Label) and (x as Control).is_visible_in_tree() and n.intersects((x as Control).get_global_rect()):
			under.append("%s '%s'" % [x.get_class(), String(x.get("text")).left(30)])
	say("research with news %s: under it %s" % [n if main.hud.toast_box.is_visible_in_tree() else "not up", under])
	await qa.shot("%s_research_news" % tag)
	main.tech_screen.show_stage(6)
	await qa.wait(0.8)
	await qa.shot("%s_research_stage6_news" % tag)
	main.tech_screen.close()
