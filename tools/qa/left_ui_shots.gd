extends SceneTree
## Lane left-ui: the places it looks at, in the running game (main.tscn), opened with real keys and clicks where a key
## opens them. Pictures <out>/<step>.png; every measured overlap is a "LU ROW BAD" line, the rest "LU ROW ok".
##   godot --path . --resolution 1280x720 --rendering-driver opengl3 -s tools/qa/left_ui_shots.gd --no-title --seed=424242 -- --size=1280x720 --out=shots
## Last line: "LU DONE <size> shots=N bad=N errors=N". The same tool runs on an older tree (before pictures).

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const AD = preload("res://sim/army/army_defs.gd")
const CmdArmy = preload("res://sim/army/commands_army.gd")
const AS = preload("res://tests/test_army_screen.gd")
const QaLib = preload("res://tools/qa/qa_lib.gd")
const Sandbox = preload("res://sim/sandbox.gd")
const WaterRoute = preload("res://sim/transport/water_route.gd")
const Fake = preload("res://tools/econ_ui_fake.gd")
const F2 = preload("res://tests/test_simfix2.gd")
const NEWS := "The town charter is signed. The town's money is the crown. Your families can now earn, spend and save it, and the Economy screen shows where it goes."

class Errs extends Logger:
	var count := 0
	func _log_error(_f: String, file: String, line: int, code: String, why: String, _e: bool, kind: int,
			_bt: Array[ScriptBacktrace]) -> void:
		if kind == ERROR_TYPE_ERROR or kind == ERROR_TYPE_SCRIPT:
			count += 1
			print("LU error: %s:%d: %s" % [file, line, why if why != "" else code])

var main
var qa
var s
var c
var out := "shots"
var size := Vector2i(1280, 720)
var only := PackedStringArray()        # --only=a,b: just these pictures are kept (every step and row still runs)
var errs := Errs.new()
var bad := 0
var nshot := 0

func _initialize() -> void:
	OS.add_logger(errs)
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
		elif a.begins_with("--only="):
			only = a.substr(7).split(",", false)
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
	print("LU ROW %s | %s | %s" % ["ok " if good else "BAD", step, str(got).replace("\n", " / ")])

func info(step: String, got) -> void:
	print("LU INFO | %s | %s" % [step, str(got).replace("\n", " / ")])

func settle() -> void:
	await qa.frames(3)
	await qa.wait(0.6)
	await qa.frames(3)

func shot(name: String) -> void:
	await qa.frames(3)
	if not only.is_empty() and not only.has(name):
		return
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
	await step_desk()
	await step_map()
	await step_trade()
	await step_zones()
	await step_stone()
	await step_card()
	await step_hover_build()
	await step_works()
	await step_tall_cards()
	await step_econ()
	print("LU DONE %dx%d shots=%d bad=%d errors=%d" % [size.x, size.y, nshot, bad, errs.count])
	quit(0)

func desk_rows() -> Array:
	var ys: Array = []
	for l in main.civ_desk.panel.find_children("*", "Label", true, false):
		if l.is_visible_in_tree() and l.text != "":
			ys.append([l.text.left(24), roundi(l.global_position.y)])
	return ys

## A14: the Diplomacy desk: Close, a storm warning that starts over it, news over it.
func step_desk() -> void:
	var ids: Array = s.civs.civ_ids()
	for i in mini(3, ids.size()):
		s.players[0].trade.meet(s, ids[i], "test")
	await qa.tap(KEY_L)
	await settle()
	var desk = main.civ_desk
	if desk == null or not desk.panel.is_visible_in_tree():
		main.open_diplomacy()
		await settle()
		desk = main.civ_desk
	var cl: Vector2 = desk.close_btn.get_global_rect().size
	info("desk Close size", cl)
	if size.x < 620 or size.y < 620:
		row("desk Close is 44 high and wide on a phone", cl.x >= 43.5 and cl.y >= 43.5, cl)
	var calm := desk_rows()
	info("desk panel", desk.panel.get_global_rect())
	await shot("a14_desk_calm")
	storm(true)
	await settle()
	await shot("a14_desk_storm")
	var banner: Rect2 = main.hud_survival.banner_rect()
	info("storm warning", "%s clock card %s" % [banner, main.hud_survival.card_rect()])
	var words: Rect2 = rect(main.hud_survival.weather_label)     # the warning stands in the clock card, the red strip is the storage's
	row("storm warning is up", words.has_area(), main.hud_survival.weather_label.text)
	apart("storm warning and desk", desk.panel.get_global_rect(), words)
	main.hud.toast(NEWS)
	await settle()
	await shot("a14_desk_storm_news")
	var moved := 0
	var now := desk_rows()
	if now.size() != calm.size():
		row("the desk keeps its rows", false, "%d, were %d" % [now.size(), calm.size()])
	for i in mini(calm.size(), now.size()):
		moved = maxi(moved, absi(int(calm[i][1]) - int(now[i][1])))
	row("news leaves the desk's rows in place", moved <= 1, "rows moved %d px" % moved)
	info("news", "box %s desk %s" % [rect(main.hud.toast_box), desk.panel.get_global_rect()])
	if desk.civs.offer_btn.is_visible_in_tree():
		desk.civs.offer_btn.pressed.emit()
		await settle()
		var pr: Rect2 = desk.panel.get_global_rect()
		var past := []
		for n in desk.panel.find_children("*", "Label", true, false) + desk.panel.find_children("*", "Button", true, false):
			var r := rect(n)
			if r.has_area() and (r.position.x < pr.position.x or r.end.x > pr.end.x + 0.5):
				past.append([n.text.left(20), r])
		row("the agreement form is inside the desk", past.is_empty() and pr.end.x <= size.x, "desk %s, past it %s" % [pr, past.slice(0, 3)])
		info("news over the form", rect(main.hud.toast_box))
		await shot("a14_desk_form")
	storm(false)
	await qa.wait(1.0)
	desk.close_btn.pressed.emit()
	main.hud.clear_news()
	await settle()

## A15, A16: the map: a tool's hint and the key card, the ARMY list and the top bar, the squad strip and the hint.
func step_map() -> void:
	await qa.tap(KEY_M)
	await settle()
	var mv = main.map_view
	if not mv.visible:
		row("M opens the map", false, "closed")
		return
	mv.center_on(c.home.x, c.home.y)
	await settle()
	var ov = main.army_overlay
	info("army panel", "%s top bar %s" % [rect(ov.panel), main.hud_colony.top_rect()])
	apart("ARMY list and top bar", rect(ov.panel), main.hud_colony.top_rect())
	apart("ARMY list and squad strip", rect(ov.panel), rect(main.squad_chips._row))
	await shot("a16_map")
	mv.sim_explore(s, mv.me).knocked_out(c.home.x + 12, c.home.y)
	await settle()
	info("waypoint list", rect(mv._wp_panel))
	for p in mv._row_parts:
		var nm: Label = p[2]
		row("waypoint name is whole", nm.get_visible_line_count() >= nm.get_line_count() and nm.size.x >= nm.get_theme_font(&"font").get_multiline_string_size(nm.text,
			HORIZONTAL_ALIGNMENT_LEFT, nm.size.x if nm.autowrap_mode != 0 else -1.0, nm.get_theme_font_size(&"font_size")).x,
			"'%s' has %s, tip '%s'" % [nm.text, nm.get_global_rect(), p[0].tooltip_text])
	apart("waypoint list and top bar", rect(mv._wp_panel), main.hud_colony.top_rect())
	apart("waypoint list and ARMY list", rect(mv._wp_panel), rect(ov.panel))
	await shot("wp_list")
	await qa.tap(KEY_A, false, true)
	await settle()
	await shot("a16_squads")
	apart("ARMY list (squads) and top bar", rect(ov.panel), main.hud_colony.top_rect())
	await qa.tap(KEY_R)
	await settle()
	info("tool", ov.active_tool())
	var btn = mv.find_child("MapKeysBtn", true, false)
	for open in [false, true]:
		if btn != null and btn.is_visible_in_tree() and btn.button_pressed != open:
			btn.button_pressed = open
			btn.pressed.emit()
			await settle()
		var keys = mv.find_child("MapKeys", true, false)
		var k := rect(keys)
		if not k.has_area():
			info("key card", "not shown (asked open=%s)" % open)
			if open:
				continue
		var card := k if k.has_area() else Rect2(Vector2(size) * 0.7, Vector2(size) * 0.2)
		var spots := {"left": card.position + Vector2(-30, 24), "above": card.position + Vector2(30, -20),
			"corner": card.position + Vector2(-20, -16), "low": Vector2(card.position.x - 40, card.end.y - 10),
			"mid": Vector2(size) * 0.5}
		for name in spots:
			var p: Vector2 = spots[name].clamp(Vector2(6, 60), Vector2(size) - Vector2(6, 6))
			qa.point(p)
			main.mouse_override = p
			await qa.frames(4)
			await qa.wait(0.2)
			var h: Rect2 = ov.hint_rect
			for r in ov.map_cards():
				apart("Patrol hint (%s, keys open=%s) and a card" % [name, open], h, r)
			for r in main.squad_chips.strip_rects():
				apart("Patrol hint (%s, keys open=%s) and a squad button" % [name, open], h, r)
			apart("Patrol hint (%s, keys open=%s) and ARMY list" % [name, open], h, rect(ov.panel))
			apart("Patrol hint (%s, keys open=%s) and top bar" % [name, open], h, main.hud_colony.top_rect())
			if h.has_area():
				row("Patrol hint (%s) on screen" % name, Rect2(Vector2.ZERO, size).grow(1).encloses(h), h)
			if name in ["left", "mid"]:
				await shot("a15_patrol_%s_%s" % [name, "keys" if open else "nokeys"])
	main.mouse_override = Vector2(4, 4)
	ov.escape()
	await qa.frames(3)
	if mv.visible:
		await qa.tap(KEY_M)
	await settle()

## A16, A17: the trade screen: how much of its civ list shows.
func step_trade() -> void:
	main.trade_screen.open(s)
	await settle()
	await shot("a16_trade")
	var sc = main.trade_screen.civ_scroll
	info("civ list", "%s in %s" % [rect(sc), rect(main.trade_screen.panel)])
	if rect(sc).has_area():
		row("civ list is 120 px high or holds all its rows", rect(sc).size.y >= 120 or sc.get_child(0).size.y <= rect(sc).size.y + 1, rect(sc))
	main.trade_screen.close()
	await settle()

## The middle of a 16x10 box that is part land, part ocean (test_zone_tool_ui.shore).
func coast() -> Vector2i:
	for d in range(8, 900, 4):
		for q in [Vector2i(d, 0), Vector2i(-d, 0), Vector2i(0, d), Vector2i(0, -d), Vector2i(d, d), Vector2i(-d, -d)]:
			var p: Vector2i = Vector2i(c.home) + q
			if p.y < 200 or p.y > Defs.WORLD_H - 220:
				continue
			var n := 0
			for i in 160:
				n += int(s.world.gen.is_ocean(p.x - 8 + i % 16, p.y - 5 + i / 16))
			if n > 30 and n < 130:
				return p
	return Vector2i(-1, -1)

func zone_drag(name: String, a: Vector2, b: Vector2) -> void:
	main.mouse_override = a
	qa.press(a)
	await qa.frames(3)
	for i in 6:
		var p := a.lerp(b, (i + 1) / 6.0)
		qa.point(p)
		main.mouse_override = p
		await qa.frames(2)
	await settle()
	info(name + " tag", main.command.tag_rect)
	apart(name + ": tag and goals card", main.command.tag_rect, main.hud._goal_cards_rect())
	apart(name + ": tag and tool strip", main.command.tag_rect, main.command.tools_rect())
	await shot("a18_" + name)
	qa.release()
	await settle()

## A18: a zone over the shore, a zone on sea only, and a drag that ends beside the goals card.
func step_zones() -> void:
	main.open_command()
	await settle()
	var cm = main.command
	if not cm.active:
		row("Command mode opens", false, cm.active)
		return
	if not cm.zones_open:
		s.paused = false              # the button comes with the town's charter
		await qa.wait(1.0)
		s.paused = true
	info("zones", "open %s kinds %s goals %s" % [cm.zones_open, cm.zone_buttons.keys(), main.hud._goal_cards_rect()])
	if not cm.zone_buttons.is_empty():
		cm.zone_buttons[cm.zone_buttons.keys()[0]].pressed.emit()
	await settle()
	var mid := Vector2(size) * 0.5
	await zone_drag("home", mid - Vector2(60, 40), mid + Vector2(60, 40))
	var g: Rect2 = main.hud._goal_cards_rect()
	if g.has_area():
		await zone_drag("goals", mid, Vector2(clampf(g.get_center().x, 10, size.x - 10), clampf(g.end.y + 8, 10, size.y - 10)))
	var t := coast()
	info("coast", "%s home %s" % [t, c.home])
	if t.x != -1:
		cm.centre_on(Vector2(t) * Defs.TILE_PX)
		await settle()
		await zone_drag("shore", mid - Vector2(70, 50), mid + Vector2(70, 50))
		await shot("a18_shore_after")
	if cm.tool != "":
		await qa.tap(KEY_ESCAPE)
	await qa.tap(KEY_ESCAPE)
	await settle()
	if main.command.active:
		main.command.leave(true)
	await settle()

## Item 7: the stone lines: the early warning, no place near home, the outpost's price in logs.
func step_stone() -> void:
	qa.point(Vector2(size) * Vector2(0.5, 0.45))      # off the squad buttons: their tip lay in the picture
	main.mouse_override = Vector2(size) * Vector2(0.5, 0.45)
	c.stock[Defs.Res.STONE] = 0
	c.rock = {"low": 1, "none": 1, "out": 1, "ox": posmod(c.home.x + 40, Defs.WORLD_W), "oy": c.home.y - 30}
	for l in ["Rock near home is running low: about 60 stone left. Keep 20 stone for an outpost at %s, and build a quarry there." % c._way_seen(Defs.Res.STONE),
			"No place for another quarry is left near home. " + c._way_line(Defs.Res.STONE)]:
		main.hud.clear_news()
		main.hud.toast(l)
		await settle()
		info("stone line", "%s | box %s" % [l, rect(main.hud.toast_box)])
		for lb in main.hud.toast_box.find_children("*", "Label", true, false):
			if lb.is_visible_in_tree():
				row("stone line is whole", lb.get_visible_line_count() >= lb.get_line_count(), "%d of %d lines, %s" % [lb.get_visible_line_count(), lb.get_line_count(), lb.get_global_rect()])
		apart("stone line and top bar", rect(main.hud.toast_box), main.hud_colony.top_rect())
		apart("stone line and clock card", rect(main.hud.toast_box), main.hud_survival.card_rect())
		apart("stone line and goals card", rect(main.hud.toast_box), main.hud._goal_cards_rect())
		await shot("a7_line_" + ("low" if l.begins_with("Rock") else "none"))
	main.hud.clear_news()
	c.rock = {"low": 1, "none": 1}
	if c.cit_host != null:                            # the town's own store: none of its stone is left
		c.cit_host.cit.pub[Defs.Res.STONE] = 0
	c.tech.done["logistics"] = true
	main.mouse_override = Vector2(4, 4)
	await qa.tap(KEY_1)
	await settle()
	var dock = main.build_mode.dock
	dock.refresh(s)
	var r = dock.rows.get("outpost")
	if r != null:
		var sc: Node = r.get_parent()
		while not sc is ScrollContainer:
			sc = sc.get_parent()
		sc.scroll_vertical += int(r.get_global_rect().position.y - sc.get_global_rect().position.y)
		await settle()
		info("outpost row", "%s cost '%s' tip '%s'" % [rect(r), dock._cost_text.get("outpost"), r.tooltip_text])
	else:
		row("the dock lists the outpost", false, dock.rows.keys())
	row("the outpost row says logs, with the reason", int(c.outpost_cost()[Defs.Res.STONE]) == 0, c.outpost_cost_why())
	for b: Rect2 in main.squad_chips.strip_rects():
		apart("build list and squad button", rect(dock), b)
	await shot("a7_dock_outpost")
	await qa.tap(KEY_ESCAPE)
	await settle()

## An open building card and the hero's bars: a coal generator without coal (many lines), as a player clicks it.
func step_card() -> void:
	c.stock[Defs.Res.COAL] = 0
	var b: Dictionary = c._new_building("coal_generator", posmod(c.home.x + 6, Defs.WORLD_W), c.home.y)
	c._add_building(b)
	c.debug_complete(int(b.id))
	main.mouse_override = Vector2(4, 4)               # no person's tip over the card
	main.select_building(int(b.id))
	await settle()
	var hp: Rect2 = rect(main.hud_survival.hp_bar)
	var card: Rect2 = rect(main.hud_colony.panel)
	row("the card is open", card.has_area(), card)
	info("card and bars", "card %s health %s pack %s: they %s" % [card, hp, rect(main.hud_colony.pack_box), "meet" if card.intersects(hp) else "do not meet"])
	await shot("card_over_bars")
	main.deselect()
	await settle()

func add_done(kind: String) -> Dictionary:
	var p: Vector2i = F2.new()._spot(s, kind, c.home)
	if p.x == -1:
		row("a spot for a " + kind, false, p)
		return {}
	var b: Dictionary = c._new_building(kind, p.x, p.y)
	c._add_building(b)
	c.debug_complete(int(b.id))
	return b

## A building's hover box is up, then key 1 opens the Build panel under the still mouse.
func step_hover_build() -> void:
	var cv = main.selection.cit_view
	main.build_mode.enter()
	await settle()
	var dock := rect(main.build_mode.dock)
	main.build_mode.leave(true)
	await settle()
	main.mouse_override = dock.get_center()
	await qa.frames(3)
	cv._show_tip("Public - the government's. Your works crew work here.\nSawmill", dock.get_center(), "bld:1", 0)
	cv._pin_t = 0.0
	await qa.tap(KEY_1)
	await settle()
	dock = rect(main.build_mode.dock)
	row("the Build panel is open", dock.has_area(), dock)
	apart("hover box and Build panel", rect(cv.tip), dock)
	await shot("hover_build")
	main.build_mode.leave(true)
	main.mouse_override = Vector2(4, 4)
	await settle()

## The Works list (Government, Works crew) with a quarry that has no rock left to cut.
func step_works() -> void:
	var b := add_done("quarry")
	if b.is_empty() or c.cit_host == null:
		row("a quarry in a town", false, b)
		return
	b["dry"] = 1
	c.cit_host.recount_places()
	var g = main.cit_ui.gov
	g.open()
	g.show_tab("crew")
	await settle()
	var lb: Label = null
	for l in g.find_children("*", "Label", true, false):
		if l.is_visible_in_tree() and l.text == "No places now":
			lb = l
	row("the empty quarry says No places now", lb != null, "")
	if lb != null:
		var n: Node = lb.get_parent()
		while n != null:
			if n is ScrollContainer:
				n.ensure_control_visible(lb)
				await qa.frames(3)
			n = n.get_parent()
		info("empty quarry row", rect(lb))
	await shot("works_empty_quarry")
	g.close()
	await settle()

## How far a finger that goes up 60 px from `at` moves the list: a real touch, with the mouse events the engine makes of it.
func finger(box: ScrollContainer, at: Vector2) -> int:
	box.scroll_vertical = 0
	await qa.frames(2)
	var e := InputEventScreenTouch.new()
	e.position = at
	e.pressed = true
	Input.parse_input_event(e)
	await qa.frames(2)
	for i in 10:
		var d := InputEventScreenDrag.new()
		d.position = at - Vector2(0, 6 * (i + 1))
		d.relative = Vector2(0, -6)
		Input.parse_input_event(d)
		await qa.frames(1)
	var got := box.scroll_vertical
	var u := InputEventScreenTouch.new()
	u.position = at - Vector2(0, 60)
	Input.parse_input_event(u)
	await qa.frames(3)
	box.scroll_vertical = 0
	return got

## The tall cards on a small screen: a farm at level 3 and the mason: where they stand, and a finger on every part.
func step_tall_cards() -> void:
	Input.emulate_touch_from_mouse = true             # a touch screen, for ScrollContainer
	for kind: String in ["farm", "mason"]:
		var b := add_done(kind)
		if b.is_empty():
			continue
		if kind == "farm":
			row("the farm grows to level 3", c._econ_level(b, 2) and c._econ_level(b, 3), b.get("lv"))
		main.mouse_override = Vector2(4, 4)
		main.select_building(int(b.id))
		await settle()
		var h = main.hud_colony
		var card := rect(h.panel)
		info(kind + " card", "%s bottom bar %s pack %s" % [card, h._hotbar_rect(), rect(h.pack_box)])
		apart(kind + " card and the bottom bar", card, h._hotbar_rect())
		apart(kind + " card and the menu bar", card, h.menu_bar_rect())
		row(kind + " card on screen", Rect2(Vector2.ZERO, size).grow(1).encloses(card), card)
		await shot("card_" + kind)
		for box: ScrollContainer in [h._mid_box, h._info_box]:
			if box.vertical_scroll_mode == ScrollContainer.SCROLL_MODE_DISABLED or not box.is_visible_in_tree():
				continue
			var r := rect(box)
			info(kind + " card scrolls", "%s %s of %d" % [box.name, r, box.get_child(0).size.y])
			var dead := []
			var spots := 0
			for fx in [0.15, 0.5, 0.8]:
				for y in range(int(r.position.y) + 5, int(r.end.y) - 2, 12):
					var at := Vector2(r.position.x + r.size.x * fx, y)
					spots += 1
					if await finger(box, at) < 20:
						var on := root.gui_get_hovered_control()
						dead.append("%s %s" % [at, on.name if on != null else "-"])
			row(kind + " card: a finger moves the list", dead.is_empty(), "%d of %d spots do not: %s" % [dead.size(), spots, dead.slice(0, 6)])
		main.deselect()
		await settle()
	Input.emulate_touch_from_mouse = false

## Item 8: the exchange page's width and the arrows of the overview.
func step_econ() -> void:
	var e = main.econ_screen
	e.use_fake(Fake.make("boom"))
	e.open(null)
	await settle()
	for want in ["overview", "exchange"]:
		var id = null
		for i in e.PAGES.size():
			if want in str(e.PAGES[i]).to_lower():
				id = e.PAGES[i][0]
				break
		if id == null:
			row("page " + want, false, e.PAGES)
			continue
		e.show_page(id)
		e.refresh_current()
		await settle()
		var page: Rect2 = rect(e.panel)
		var right := 0.0
		for n in e.panel.find_children("*", "PanelContainer", true, false):
			if n.is_visible_in_tree() and n.size.x < page.size.x * 0.95:
				right = maxf(right, n.get_global_rect().end.x)
		if want == "exchange" and e.phone:
			right = e.pages[id].idx_chart.get_global_rect().end.x
		info("page " + want, "%s cards end at %d (%d left empty)" % [page, right, page.end.x - right])
		if want == "exchange" and size.x >= 1000:
			row("exchange uses its width", page.end.x - right <= 60, page.end.x - right)
		await shot("a8_" + want)
	e.close()
