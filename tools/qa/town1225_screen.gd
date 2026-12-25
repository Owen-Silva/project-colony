extends SceneTree
## Lane play-1225: the chartered town of town1225.gd (--world=FILE) in the real window, looked at as its player does: Economy
## on its key, each tab clicked, a reserve set with + and Apply, then the Auto button, all with the mouse. "S25 ..." lines.

const QaLib = preload("res://tools/qa/qa_lib.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const Sim = preload("res://sim/sim.gd")

var main
var s
var qa
var out := "shots"
var world := ""
var pre := ""

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
		elif a.begins_with("--world="):
			world = a.substr(8)
		elif a.begins_with("--pre="):
			pre = a.substr(6)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	current_scene = main
	qa = QaLib.new(self, out)
	qa.main = main
	_run.call_deferred()

func say(what: String) -> void:
	print("S25 %s" % what)

## Every piece of text on the screen inside `n`, in reading order of the tree.
func words(n: Node) -> String:
	var a := []
	var todo: Array = [n]
	while not todo.is_empty():
		var x: Node = todo.pop_back()
		if x is Control and not (x as Control).is_visible_in_tree():
			continue
		if (x is Label or x is Button or x is RichTextLabel) and String(x.text).strip_edges() != "":
			a.append(String(x.text).strip_edges().replace("\n", " / "))
		var ch := x.get_children()
		ch.reverse()
		todo.append_array(ch)
	return " | ".join(a)

func _run() -> void:
	await qa.frames(30)
	s = Sim.new()
	var err: String = load("res://sim/save_system.gd").load_file(world, s)
	say("LOAD err='%s' tick=%d people=%d buildings=%d" % [err, s.tick, s.colony.population(), s.colony.buildings.size()])
	if err != "":
		quit(1)
		return
	main.prefs.path = "user://town1225_prefs.cfg"
	main._attach(s)
	if main.title != null and main.title.visible:
		main.title.visible = false
	if main.landing_laws != null and main.landing_laws.is_open():
		main.landing_laws.close()
	main.hud_survival.close_help()
	await qa.wait(12.0)
	await qa.shot(pre + "01_town")
	await qa.wheel(Vector2(640, 300), false, 10, true)       # Ctrl and the wheel: the wheel alone picks the slot
	await qa.wait(3.0)
	await qa.shot(pre + "02_town_far")
	await qa.wheel(Vector2(640, 300), true, 10, true)
	await qa.wait(1.0)
	await qa.tap(KEY_Y)                                  # Economy; 6 is Government
	await qa.wait(1.5)
	var scr = main.econ_screen
	say("ECON open=%s" % scr.is_open())
	for id in scr.tab_buttons:
		var b: Button = scr.tab_buttons[id]
		if not b.is_visible_in_tree():
			say("TAB %s not shown" % id)
			continue
		await qa.click(b)
		await qa.wait(1.2)
		await qa.shot(pre + "03_econ_%s" % id)
		if id in ["overview", "business", "levers", "news"]:
			say("TEXT %s: %s" % [id, words(scr.pages[id]).left(1500)])
	await _reserve(scr)
	await qa.tap(KEY_ESCAPE)
	await qa.wait(0.8)
	for m in [[KEY_4, "04_people"], [KEY_5, "05_research"], [KEY_7, "06_trade"]]:
		await qa.tap(m[0])
		await qa.wait(1.5)
		await qa.shot(pre + m[1])
		await qa.tap(KEY_ESCAPE)
		await qa.wait(0.6)
		await qa.esc_clear()
	await _panels()
	say("DONE shots=%d" % qa.shots.size())
	quit(0)

func _reserve(scr) -> void:
	await qa.click(scr.tab_buttons.levers)
	await qa.wait(1.0)
	var pg = scr.pages.levers
	var gov = s.colony.econ.gov
	for good in ["planks", "concrete"]:
		var g: int = DE.good(good)
		var pick: Button = pg.pick_buttons[g] if g < pg.pick_buttons.size() else null
		if pick == null:
			say("RESERVE %s has no button" % good)
			continue
		await qa.scroll_into_view(pick)
		await qa.wait(0.3)
		await qa.click(pick)
		await qa.wait(0.6)
		var row: Control = pg.find_child("Row_reserve", true, false)
		await qa.scroll_into_view(row)
		await qa.wait(0.5)
		var d: Dictionary = pg.lv.reserve
		say("RESERVE %s picked=%d row: %s | auto shown=%s own=%s" % [good, pg.picked, words(row), pg.auto_res.is_visible_in_tree() if "auto_res" in pg else "no such button", str(gov.reserve_own) if "reserve_own" in gov else "-"])
		await qa.shot(pre + "07_%s_a" % good)
		await qa.click(d.st.plus)
		await qa.click(d.st.plus)
		await qa.wait(0.4)
		await qa.shot(pre + "07_%s_b_plus" % good)
		await qa.click(d.ap)
		await qa.wait(2.5)
		say("RESERVE %s after Apply: %s | auto shown=%s own=%s" % [good, words(row), pg.auto_res.is_visible_in_tree() if "auto_res" in pg else "-", str(gov.reserve_own) if "reserve_own" in gov else "-"])
		await qa.shot(pre + "07_%s_c_applied" % good)
		if not "auto_res" in pg:
			continue
		await qa.scroll_into_view(pg.auto_res)
		await qa.click(pg.auto_res)
		await qa.wait(2.5)
		say("RESERVE %s after Auto: %s | auto shown=%s own=%s" % [good, words(row), pg.auto_res.is_visible_in_tree(), str(gov.reserve_own)])
		await qa.shot(pre + "07_%s_d_auto" % good)

## The building panels the post speaks of: the power plant, a mine, a cement works, a company's site.
func _panels() -> void:
	var c = s.colony
	var done := {}
	for b in c.buildings:
		var k := String(b.kind)
		var co: bool = b.has("eo")
		if not b.done and co:
			k = "company_site"
		elif not b.done:
			k = "town_site"
		if done.has(k) or not k in ["coal_generator", "mine", "cement_works", "company_site", "town_site", "glassworks", "warehouse", "house"]:
			continue
		done[k] = true
		main.select_building(int(b.id))          # the panel a click on it opens; the camera stays with the hero
		await qa.wait(1.2)
		await qa.shot(pre + "08_%s" % k)
		say("PANEL %s #%d: %s" % [k, b.id, words(main.hud_colony.panel).left(1000)])
		await qa.esc_clear()
