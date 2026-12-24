extends "res://tools/qa/space_flight_qa.gd"
## SPACE routes in the running game (tools/qa/cloud_space_routes.sh): the Cargo route screen from the rocket's panel and from
## the travel map, every button pressed with the mouse, and a whole trip there and back. What the screens say is checked
## against sim/space/routes.gd, what was pressed against the ship's own row. Only the second town is made by orders without
## the screens, and the clock of a flight is turned forward.
## Prints the lines of space_flight_qa.gd ("FLYQA summary", "FLYQA GATE OK|BAD"). Shots (jpg) into --out=DIR.

const Routes = preload("res://sim/space/routes.gd")
const Commands = preload("res://sim/commands.gd")
const RouteScreen = preload("res://ui/route_screen.gd")
const StorageScreen = preload("res://ui/storage_screen.gd")
const F = preload("res://tests/test_space_flights.gd")
const SIX := ["logs", "stone", "planks", "bread", "iron", "coal"]

var rs                               # the route screen
var ship := 0                        # the ship that has the route

func _shot(name: String) -> void:
	await RenderingServer.frame_post_draw
	var img: Image = root.get_texture().get_image()
	if img != null and not img.is_empty():
		img.convert(Image.FORMAT_RGB8)
		img.save_jpg(out.path_join(name + ".jpg"), 0.85)

func _raw() -> Dictionary:
	return uni.fleet.ship(ship)

func _state() -> String:
	return String(Routes.state(uni, _raw())[0])

func _stock(id: int) -> Array:
	return uni.bodies[id].player(main.me).colony.stock

## The words on the screen are what the ship itself goes by (the screen looks four times a second).
func _says(what: String, name: String, before := "") -> void:
	var ok: bool = await qa.until(func(): return _words(name) == before + _state(), 3.0)
	check(what + ": the words are the ship's", ok, "'%s' / '%s'" % [_words(name), before + _state()])

func _second_town() -> bool:
	var to: int = uni.target()
	var spots: Array = uni.good_spots(to, main.me)
	if not check("a place for the second town", not spots.is_empty()):
		return false
	F._do(uni, Commands.space_load(0, int(pad.id), {"people": F._people(uni, 2), "goods": [[Defs.Res.BREAD, 60]]}), main.me)
	F._do(uni, Commands.space_launch(0, int(pad.id), to, spots[0].x, spots[0].y), main.me)
	if not check("the first ship is off", not uni.fleet.rows.is_empty() and int(uni.fleet.rows[0].ph) == 1, str(uni.fleet.rows)):
		return false
	uni.fleet.rows[0].t1 = uni.tick + 30
	if not check("a town over there", await qa.until(func(): return uni.population(main.me, to) >= 0, 20.0), str(uni.fleet.rows)):
		return false
	await qa.wait(4.0)
	await qa.esc_clear()
	pad["rk"] = {"s": Pad.STEPS.size(), "n": 0}
	return true

func _open_route() -> bool:
	await _panel_open()
	if not await _press("FlightRoute"):
		return false
	return check("the button opens the route screen", rs.is_open())

## No button of the list lies under its scroll bar.
func _bar_free(what: String) -> void:
	var bar: VScrollBar = rs.scroll.get_v_scroll_bar()
	if not bar.is_visible_in_tree():
		return
	var under: Array = []
	for b in rs.scroll.find_children("*", "Button", true, false):
		if b.is_visible_in_tree() and QA.rect_of(b).end.x > QA.rect_of(bar).position.x + 0.5:
			under.append(String(b.name))
	check(what + ": the scroll bar covers no button", under.is_empty(), "%s" % [under])

## Every good is one straight row under the first, inside the list, and no good's name is too long for its column.
func _rows_straight(what: String) -> void:
	var bad: Array = []
	var n: int = rs._mine().size()
	var view := QA.rect_of(rs.scroll)
	for i in n:
		var cells: Array = rs.rows[i].cells
		for c in cells.size():
			var r := QA.rect_of(cells[c])
			if absf(r.position.x - QA.rect_of(rs.rows[0].cells[c]).position.x) > 0.5 or r.end.x > view.end.x + 0.5 \
					or absf(r.get_center().y - QA.rect_of(cells[0]).get_center().y) > 1.5:
				bad.append("%d/%d %s" % [i, c, r])
	check(what + ": every good is one straight row", n > 1 and bad.is_empty(), str(bad))
	var l: Label = rs.rows[0].name
	var was := l.text
	var cut: Array = []
	for r in Defs.RES_COUNT:
		l.text = RouteScreen._good(r)
		if RouteScreen.trimmed(l):
			cut.append(l.text)
	l.text = was
	check(what + ": every good's name is whole", cut.is_empty(), "%s in %d" % [cut, int(l.size.x)])

## Long names end in "..." with the whole name as hover text, and the panel stays as wide as it was.
func _long_names(what: String) -> void:
	var wide: float = rs.panel.get_combined_minimum_size().x
	for c in [rs.title, rs.from_btn, rs.to_btn, rs.tabs[0]]:
		var was: String = c.text
		var tip: String = c.tooltip_text
		c.text = "Wandering Moose of the Far North: Launch pad 12 and more"
		RouteScreen._name_tip(c, "Why.")
		check("%s: a long %s is trimmed, whole on hover" % [what, c.name], RouteScreen.trimmed(c) and c.tooltip_text == c.text + "\nWhy."
			and rs.panel.get_combined_minimum_size().x == wide, "'%s' %s / %s" % [c.tooltip_text, rs.panel.get_combined_minimum_size().x, wide])
		c.text = was
		c.tooltip_text = tip

func _add(id: String) -> void:
	await _press("RouteAdd")
	await _press("RoutePick_" + id)

func _set_up() -> bool:
	await _panel_open()
	check("the rocket's panel has the button", qa.node("FlightRoute") != null)
	await _shot("r1-panel")
	if not await _open_route():
		return false
	check("no route yet", _words("RouteState") == "No route yet.", _words("RouteState"))
	check("Start waits for goods and says so", rs.start_btn.disabled and _words("RouteNote") == RouteScreen.E_GOODS, _words("RouteNote"))
	check("From is the pad it stands on", int(rs.plan.a) == int(pad.id) and _words("RouteFrom").contains("Launch pad 1"), _words("RouteFrom"))
	check("To names the planet", _words("RouteTo") == "%s: %s" % [uni.body_name(uni.target()), RouteScreen.ANY], _words("RouteTo"))
	check("Stop and Remove are not there", qa.node("RouteStop") == null and qa.node("RouteClear") == null)
	_fits("empty", rs, rs.panel)
	await _shot("r2-empty")
	await _press("RouteAdd")
	_fits("goods", rs, rs.panel)
	_bar_free("goods")
	await _shot("r3-goods")
	await _press("RoutePick_iron")
	for i in 3:
		await _press("RouteLess10_0")
	await _press("RouteMore1_0")
	await _press("RouteLess1_0")
	await _press("RouteKeepMore_0")
	await _press("RouteKeepMore_0")
	await _press("RouteKeepLess_0")
	check("20 iron, 10 stay", _words("RouteTake_0") == "20" and _words("RouteKeep_0") == "10", "%s" % [rs.plan])
	check("room is counted", _words("RouteRoom") == "Room for %d more of %d" % [Manifest.MAX_GOODS - 20, Manifest.MAX_GOODS], _words("RouteRoom"))
	await _press("RouteDaysMore")
	check("every day", int(rs.plan.days) == 1 and _words("RouteDays") == RouteScreen.days_line(1), _words("RouteDays"))
	await _press("RouteDaysLess")
	check("when all goods are there", int(rs.plan.days) == 0 and _words("RouteDays") == RouteScreen.days_line(0), _words("RouteDays"))
	await _press("RouteBack")
	check("the way back has its own list", rs.side == 1 and qa.node("RouteTake_0") == null)
	await _add("coal")
	await _press("RouteOff_0")
	check("x takes a good off", rs.plan.back.is_empty(), str(rs.plan))
	await _add("stone")
	for i in 4:
		await _press("RouteLess10_0")
	check("10 stone home", rs.plan.back == [[Defs.Res.STONE, 10, 0]], str(rs.plan))
	_fits("way back", rs, rs.panel)
	await _shot("r4-back")
	await _press("RouteOut")
	await _shot("r5-out")
	check("nothing was sent yet", not uni.fleet.rows.any(func(r): return r.has("route")))
	return true

func _start(s) -> bool:
	s.colony.stock[Defs.Res.IRON] = 5
	var want: Dictionary = rs.plan.duplicate(true)
	if not await _press("RouteStart"):
		return false
	await qa.until(func(): return uni.fleet.rows.any(func(r): return r.has("route")), 3.0)
	for r in uni.fleet.rows:
		if r.has("route"):
			ship = int(r.id)
	if not check("the ship has the route", ship > 0, str(s.events)):
		return false
	var rt: Dictionary = _raw().route
	check("it is what was pressed", int(rt.on) == 1 and rt.out == want.out and rt.back == want.back and int(rt.a) == int(pad.id) and int(rt.b) == 0 and int(rt.days) == 0, "%s / %s" % [rt, want])
	await _says("too little iron", "RouteState")
	check("it says which good and what stays", _words("RouteState") == "Waiting: not enough iron, keeps 10", _words("RouteState"))
	check("Save waits for a change", _words("RouteStart") == "Save the change" and rs.start_btn.disabled and rs.start_btn.tooltip_text == RouteScreen.E_SAME, rs.start_btn.tooltip_text)
	check("Stop and Remove are there", qa.node("RouteStop") != null and qa.node("RouteClear") != null)
	_fits("waiting", rs, rs.panel)
	qa.point(QA.center_of(rs.start_btn) + Vector2(9, 0))
	qa.point(QA.center_of(rs.start_btn))
	await qa.until(func(): return StorageScreen.tooltip_in(rs) != null, 4.0)
	check("a greyed button says why under the mouse", StorageScreen.tooltip_in(rs) != null)
	await _shot("r6-waiting")
	await qa.tap(KEY_ESCAPE)
	await qa.wait(0.3)
	check("Esc closes it, also with that open", not rs.is_open())
	await _panel_open()
	await _says("panel", "RouteInfo", "Route: ")
	for n in ["FlightLoad", "FlightWhere", "FlightLaunch"]:
		var b = qa.node(n)
		check("%s is off and says why" % n, b != null and b.disabled and b.tooltip_text == Routes.E_BUSY, "" if b == null else b.tooltip_text)
	await _shot("r7-panel-waiting")
	return true

func _turn_clock(p: float) -> void:
	var r := _raw()
	r.t0 = uni.tick - int(5400 * p)
	r.t1 = r.t0 + 5400

func _trip(s) -> void:
	var to: int = uni.target()
	s.colony.stock[Defs.Res.IRON] = 60
	if not check("with enough iron it leaves by itself", await qa.until(func(): return int(_raw().ph) == 1, 8.0), _state()):
		return
	check("20 iron are aboard", _raw().load.get("goods") == [[Defs.Res.IRON, 20]], str(_raw().load))
	await qa.wait(1.0)
	_turn_clock(0.45)
	await qa.esc_clear()
	await qa.tap(KEY_M)
	await qa.wait(0.8)
	if await _press("SpaceMapButton"):
		var sm = main.space_ui.space_map
		await qa.wait(0.6)
		var btn = null
		for b in sm.find_children("ShipDo*", "Button", true, false):
			if b.is_visible_in_tree() and b.text == "Show route":
				btn = b
		var line := "%s, route: %s" % [Routes.ship_name(_raw()), _state()]
		check("the map's list says what the route does", sm.find_children("Ship*", "Label", true, false).any(func(l): return l.is_visible_in_tree() and l.text == line), line)
		_fits("map", sm, sm.panel)
		await _shot("r8-map")
		if check("and has a button for it", btn != null):
			await _in_list(btn)
			await qa.click(btn)
			await qa.wait(0.4)
			check("Show route opens the route", rs.is_open() and rs.ship == ship and not sm.is_open())
			await _says("in flight", "RouteState")
			await _shot("r9-flying")
	_raw().t1 = uni.tick + 200
	check("it lands and unloads by itself", await qa.until(func(): return int(_raw().ph) == 0 and int(_raw().from) == to and _raw().load.is_empty(), 20.0), "%s %s" % [_state(), _raw()])
	if not uni.bodies.has(to) or int(_raw().ph) != 0:
		return
	check("the iron is in the town there", int(_stock(to)[Defs.Res.IRON]) >= 20, str(_stock(to)[Defs.Res.IRON]))
	check("no words about goods that wait", not main.hud.toast_text().contains("wait on the ship"), main.hud.toast_text())
	if int(_raw().ph) == 0 and _state() == "Waiting: not enough stone":
		await _says("waits for stone", "RouteState")
	_stock(to)[Defs.Res.STONE] = 40
	if not check("with stone it flies home", await qa.until(func(): return int(_raw().ph) == 1 and int(_raw().to) == 0, 8.0), _state()):
		return
	check("10 stone are aboard", _raw().load.get("goods") == [[Defs.Res.STONE, 10]], str(_raw().load))
	await _says("flying home", "RouteState")
	_raw().t1 = uni.tick + 200
	check("home again and empty", await qa.until(func(): return int(_raw().get("ph", 1)) == 0 and _raw().load.is_empty(), 20.0), "%s" % [_raw()])
	check("on its own pad", int(_raw().get("pad", 0)) == int(pad.id) and pad.has("rk"), str(_raw()))
	await _says("home", "RouteState")
	await _shot("r10-home")

func _change() -> void:
	if not rs.is_open() and not await _open_route():
		return
	await _press("RouteDaysMore")
	await _press("RouteDaysMore")
	await _press("RouteStart")
	check("Save sends the change", await qa.until(func(): return int(_raw().route.days) == 2 and int(_raw().route.on) == 1, 3.0), str(_raw().get("route")))
	await _press("RouteStop")
	check("Stop stops it and keeps the rest", await qa.until(func(): return int(_raw().route.on) == 0, 3.0) and int(_raw().route.days) == 2, str(_raw().get("route")))
	await _says("stopped", "RouteState")
	await qa.wait(0.4)
	check("it can be started again", _words("RouteStart") == "Start the route" and qa.node("RouteStop") == null, _words("RouteStart"))
	await _shot("r11-stopped")
	_raw()["name"] = "Wandering Moose of Mumm"
	await qa.wait(0.6)
	check("a long ship name is whole on hover", rs.title.text.ends_with("Mumm") and (rs.title.tooltip_text == rs.title.text) == RouteScreen.trimmed(rs.title), rs.title.tooltip_text)
	_fits("long name", rs, rs.panel)
	await _shot("r11b-long-name")
	await _press("RouteClear")
	check("Remove takes the route away", await qa.until(func(): return not _raw().has("route"), 3.0) and not rs.is_open(), str(_raw()))

## A full list and the list of goods, at this size.
func _full_list(tag: String, by_button := true) -> void:
	if not by_button:                    # the pad's own panel is not this test's at that size
		await qa.esc_clear()
		rs.open(uni, main.me, 0, int(pad.id))
		await qa.wait(0.4)
	if not rs.is_open() and not await _open_route():
		return
	for id in SIX:
		await _add(id)
	check("%s: six goods, 50 each" % tag, rs.plan.out.size() == 6 and rs._left() == 100, str(rs.plan.out))
	check("%s: a seventh is refused with the reason" % tag, rs.add_btn.disabled and rs.add_btn.tooltip_text.contains("6 kinds"), rs.add_btn.tooltip_text)
	await _press("RouteKeepMore_5")
	_fits(tag + " full list", rs, rs.panel)
	_rows_straight(tag)
	_long_names(tag)
	_bar_free(tag + " full list")
	await _shot("r12-%s-full" % tag)
	await _press("RouteOff_5")
	await _press("RouteAdd")
	_fits(tag + " goods", rs, rs.panel)
	_bar_free(tag + " goods")
	await _shot("r13-%s-goods" % tag)
	await qa.tap(KEY_ESCAPE)
	await qa.wait(0.3)
	check("%s: Esc closes it" % tag, not rs.is_open())

func _run() -> void:
	await qa.frames(10)
	if not check("game running", await qa.until(func(): return main.sim != null and main.hud_colony != null and main.space_ui != null, 30.0)):
		_end()
		return
	await qa.wait(2.0)
	uni = main.uni
	rs = main.space_ui.route_screen
	var s = main.sim
	if not _town(s):
		_end()
		return
	_light(s, false)
	main._set_zoom(1.0)
	s.paused = false
	await qa.wait(1.5)
	if await _second_town() and await _set_up() and await _start(s):
		await _trip(s)
		await _change()
		pad["rk"] = {"s": Pad.STEPS.size(), "n": 0}
		await _full_list("wide")
		if root.size.x == 1280:
			await qa.set_window(Vector2i(393, 852))
			await qa.wait(1.0)
			await _full_list("phone")
			await qa.set_window(Vector2i(640, 720))   # scale 2: 320 x 360 art px, the narrowest and lowest there is
			await qa.wait(1.0)
			await _full_list("small", false)
	_end()
