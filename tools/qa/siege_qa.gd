extends "res://tools/qa/civdesk_qa.gd"
## A civ that comes for an outpost, on the real screens (lane war-l5): the demand on the desk, the Raids tab of the Army
## screen, and the panel of the outpost once it is lost. Every text is held against the sim.
## Run by tools/cloud_civdesk_qa.sh with CIVDESK_SCRIPT=siege_qa.

const TW = preload("res://tests/test_civ_war.gd")
const TS = preload("res://tests/test_civ_siege.gd")
const CivWar = preload("res://sim/civs/civ_war.gd")
const ArmyScreen = preload("res://ui/army_screen.gd")
const Hud = preload("res://ui/colony_hud.gd")
const St = CivWar.St

func check(cond: bool, why := "") -> void:
	if not cond:
		ok("world", false, why)

func _run() -> void:
	await _frames(30)
	var w := TW._world(self)
	s = w[0]
	if s == null:
		_sum()
		return
	var a: int = w[1]
	var b = TS._post(s, a, 40)
	if not ok("outpost", b != null, "no room by the town"):
		_sum()
		return
	main._attach(s)
	if main.title != null and main.title.visible:
		main.title.visible = false
	if main.landing_laws != null and main.landing_laws.is_open():
		main.landing_laws.close()
	main.mouse_override = Vector2(4, 4)
	main.playing = true
	s.paused = true
	lui = NoHud.new()
	await settle()
	TW._anger(s, a)
	ok("arms", TW._go(self, s, s.tick + 3 * DAY, a, St.MUSTER), "state %d" % TW._state(s, a))
	var want: String = CivWar.CivSiege.want(CivWar.Aim.OUTPOST)
	await key(KEY_L)
	if not ok("l_opens", main.civ_desk != null and main.civ_desk.is_open(), "L did not open the desk"):
		_sum()
		return
	desk = main.civ_desk
	await hit("row", desk.civs.rows.get(a))
	ok("desk_says", txt("WarText") == CW.war_text(s, 0, a) and txt("WarText").contains(want), txt("WarText"))
	info("desk: " + txt("WarText"))
	await desk_fits("outpost_demand")
	await step_shot("outpost_demand")
	await key(KEY_L)
	ok("l_closes", not desk.is_open(), "still open")
	main.army_screen.open(s)
	await settle()
	await hit("raids_tab", main.army_screen.tab_buttons[ArmyScreen.T_RAIDS])
	var row = main.army_screen.body.find_child("Host_%d" % a, true, false)
	if ok("raids_row", row != null, "no row"):
		var said: String = row.find_child("Want", true, false).text
		ok("raids_want", said.begins_with(want), said)
	await shot("outpost_raids_tab")
	main.army_screen.close()
	var r: Dictionary = s.civ_war.rows[a]
	r.state = St.HERE
	ok("taken", TS._passes(s, r, TS.CivSiege._mid(b), 61) and b.has("held"), "%s" % [b])
	TS._soldier(s, TS.CivSiege._mid(b))
	r.state = St.REST
	for i in 21:
		s.civ_war.siege.step(s, s.civ_war)
	main.select_building(int(b.id))
	await settle()
	var lines: Array = Hud.held_lines(s, s.colony, b)
	ok("panel", lines.size() == 3 and String(lines[2]) == "Winning it back: 20 of 60 seconds", "%s" % [lines])
	var seen := false
	var dead := ""
	for l in root.find_children("*", "Label", true, false):
		seen = seen or (l.is_visible_in_tree() and String(l.text).contains(String(lines[0])))
		if l.is_visible_in_tree() and (String(l.text).begins_with("Hold left click to remove") or String(l.text).strip_edges() == "Workers"):
			dead = String(l.text)
	ok("panel_shown", seen, "%s" % [lines])
	ok("panel_no_dead_controls", dead == "", dead)
	await shot("outpost_held_panel")
	for e in s.players[0].trade.news.slice(-3):
		info("news: " + String(e.text))
	_sum()
