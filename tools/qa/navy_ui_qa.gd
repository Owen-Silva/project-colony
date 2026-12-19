extends SceneTree
## Lane navy-n8 (govqa rule): the navy UI driven through the REAL controls in the running game (main.tscn).
## Every action below is a real key press or a real mouse click pushed into the viewport; the sim alone judges.
##   recruit   key 8 opens the Army screen; clicks on the Recruit tab, the Patrol boat row, the outpost dock in the
##             port picker and Recruit; the sim's new boat is checked (and a landing craft the same way).
##   select    a real click on the ship squad's chip; key M opens the map; the Navy panel shows each ship with the
##             sim's fuel.
##   sail      a click on Sail, three clicks on water, Enter: the sim holds the route and the boat moves.
##   refused   Sail, a click on land: the leg is red, the panel's text == the sim's own refusal for that route,
##             Send does nothing; Esc cancels.
##   unload    Unload, a click on a dry beach next to the channel, a click on Send: the landing craft holds the route.
##   return-plan (navy-n6) Return with no clicks from the far side of the land: the preview is the sim's planned
##             water way (green), Send sends pts [], the sim sails that way and the ships reach port on open water.
##   return    a click on Return, a corner waypoint click, a click on Send: the sim takes return_to_base, no refusal.
## Shots (navy_NN_<name>_<tag>.png): the Ships section + port picker, the Navy panel with fuel bars, a good route,
## a refused route, the unload beach, the planned way home, the ships home, the corner route.
##   godot --path . --resolution 1280x720 --rendering-driver opengl3 -s tools/qa/navy_ui_qa.gd --no-title -- --out=shots --tag=1280x720
## Output: "NAVYUI ROW PASS|FAIL|INFO | case | what | got", "NAVYUI SHOT", then
## "NAVYUI SUMMARY res=<tag> pass=N fail=M errors=E shots=S". Exit 0 when fail == 0 and errors == 0.

const Defs = preload("res://sim/defs.gd")
const AD = preload("res://sim/army/army_defs.gd")
const B = preload("res://sim/army/barracks.gd")
const Outposts = preload("res://sim/outposts.gd")
const WaterRoute = preload("res://sim/transport/water_route.gd")
const Supply = preload("res://sim/army/supply.gd")
const Ships = preload("res://sim/army/ship.gd")
const OP = preload("res://tests/test_outposts_port.gd")
const NC = preload("res://tests/test_navy_cmds.gd")
const R = Defs.Res

const SEED := 727272
const SETTLE_S := 0.4
const EVT := "Can't order that: "

class Errs extends Logger:
	var count := 0
	func _log_error(_f: String, file: String, line: int, code: String, why: String, _e: bool, kind: int,
			_bt: Array[ScriptBacktrace]) -> void:
		if kind == ERROR_TYPE_ERROR or kind == ERROR_TYPE_SCRIPT:
			count += 1
			print("NAVYUI error: %s:%d: %s" % [file, line, why if why != "" else code])

var main
var s
var c
var h := Vector2i.ZERO
var ida := 0
var idc := 0
var ob := 0
var out := "shots"
var tag := "x"
var errs := Errs.new()
var counts := {"PASS": 0, "FAIL": 0}
var nshot := 0
var sent: Array = []          # every command the map overlay emitted (observed, never sent by this script)
var nav = null
var panel = null
var sq := -1
var boat := -1
var craft := -1

func _initialize() -> void:
	OS.add_logger(errs)
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
		elif a.begins_with("--tag="):
			tag = a.substr(6)
	DirAccess.make_dir_recursive_absolute(out)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	_run.call_deferred()

# --- Plumbing -----------------------------------------------------------------------------------------------------

func _frames(n: int) -> void:
	for i in n:
		await process_frame

func settle() -> void:
	await _frames(2)
	await create_timer(SETTLE_S).timeout
	await _frames(2)

func steps(n: int) -> void:
	for i in n:
		s.step()

func row(v: String, where: String, what: String, got: String) -> void:
	if counts.has(v):
		counts[v] = int(counts[v]) + 1
	print("NAVYUI ROW %s | %s | %s | %s" % [v, where, what, got.replace("\n", " / ")])

## The cursor label is whole on screen and under neither the Navy nor the ARMY panel.
func label_clear(where: String) -> void:
	var lr: Rect2 = nav.label_rect
	var hit := false
	for r: Rect2 in nav.panel_rects:
		hit = hit or r.intersects(lr)
	var vs: Vector2 = main.get_viewport().get_visible_rect().size
	ok(where, "the cursor label clears the Navy / ARMY panels", lr.size.x > 0.0 and nav.panel_rects.size() > 0 and not hit
		and lr.position.x >= 0.0 and lr.end.x <= vs.x, "label=%s panels=%s" % [lr, nav.panel_rects])

func ok(where: String, what: String, cond: bool, got: String) -> bool:
	row("PASS" if cond else "FAIL", where, what, got)
	return cond

func shot(name: String) -> void:
	await _frames(3)
	var img: Image = root.get_texture().get_image()
	nshot += 1
	var p := out.path_join("navy_%02d_%s_%s.png" % [nshot, name, tag])
	img.save_png(p)
	print("NAVYUI SHOT %s %s" % [p, img.get_size()])

func _mouse_move(at: Vector2) -> void:
	main.mouse_override = at
	var mv := InputEventMouseMotion.new()
	mv.position = at
	mv.global_position = at
	root.push_input(mv, true)
	await process_frame

func _mouse_button(at: Vector2, down: bool, btn := MOUSE_BUTTON_LEFT) -> void:
	var e := InputEventMouseButton.new()
	e.button_index = btn
	e.pressed = down
	e.position = at
	e.global_position = at
	e.button_mask = (MOUSE_BUTTON_MASK_LEFT if btn == MOUSE_BUTTON_LEFT else MOUSE_BUTTON_MASK_RIGHT) if down else 0
	root.push_input(e, true)
	await process_frame

func _wheel(at: Vector2, up: bool) -> void:
	main.mouse_override = at
	for down in [true, false]:
		var e := InputEventMouseButton.new()
		e.button_index = MOUSE_BUTTON_WHEEL_UP if up else MOUSE_BUTTON_WHEEL_DOWN
		e.pressed = down
		e.factor = 1.0
		e.position = at
		e.global_position = at
		root.push_input(e, true)
		await process_frame

func click_at(at: Vector2, btn := MOUSE_BUTTON_LEFT) -> void:
	await _mouse_move(at)
	await _mouse_button(at, true, btn)
	await _mouse_button(at, false, btn)

func click(cn: Control) -> void:
	await click_at(cn.get_global_transform_with_canvas() * (cn.size * 0.5))

func key(k: Key) -> void:
	for down in [true, false]:
		var e := InputEventKey.new()
		e.keycode = k
		e.physical_keycode = k
		e.pressed = down
		root.push_input(e)
		await process_frame

## A real click on the Navy panel's button `id` ("sail", "unload", "return", "send", "cancel").
func press_panel(id: String) -> String:
	if panel == null or not panel.is_visible_in_tree():
		return "panel hidden"
	var r: Rect2 = panel.hit_rect(id)
	if r.size == Vector2.ZERO:
		return "no %s button" % id
	await click_at(panel.get_global_transform_with_canvas() * r.get_center())
	await settle()
	return ""

## A real click on the map tile t.
func click_tile(t: Vector2i, btn := MOUSE_BUTTON_LEFT) -> void:
	await click_at(main.map_view.tile_to_screen(t), btn)
	await settle()

func tile(dx: int, dy: int) -> Vector2i:
	return Vector2i(posmod(h.x + dx, Defs.WORLD_W), h.y + dy)

func utile(u: int) -> Vector2i:
	return Vector2i(s.army.x[u] >> 8, s.army.y[u] >> 8)

func kind_of(u: int) -> String:
	return String(AD.UNITS[int(s.army.kind[u])].id)

func ships_of_kind(k: String) -> Array:
	var r: Array = []
	for u in NC._rows(c):
		if kind_of(u) == k:
			r.append(u)
	return r

func order_event() -> String:
	var ev := ""
	for e in s.events:
		if String(e).begins_with(EVT):
			ev = String(e)
	return ev

func _find(name: String):
	var scr = main.army_screen
	return scr.root.find_child(name, true, false) if scr != null and scr.root != null else null

# --- World --------------------------------------------------------------------------------------------------------

func build_world() -> bool:
	var d := OP.claim_docks(SEED)
	s = d[0]
	c = d[1]
	h = d[2]
	ida = int(d[5])
	idc = int(d[6])
	ob = int(d[7])
	s.players[0].name = "Owen"
	if not ok("setup", "port arena: home dock, outpost dock", int(d[3]) != 0 and int(d[4]) != 0 and ob > 0,
			"ports %d / %d outpost %d" % [int(d[3]), int(d[4]), ob]):
		return false
	NC._navy_ready(c)
	NC._home_fuel(c, 40)
	Outposts.store_add(c, ob, R.FUEL, 60)
	row("INFO", "setup", "seed / home / docks", "seed=%d home=%s dock A=%d dock C=%d outpost=%d" % [SEED, h, ida, idc, ob])
	return true

# --- Cases --------------------------------------------------------------------------------------------------------

## Army screen (key 8): Recruit tab, a ship class, the outpost dock in the port picker, Recruit. Returns the new unit.
func recruit(cls: String, shots: bool) -> int:
	var before: Array = ships_of_kind(cls)
	if main.army_screen == null or not main.army_screen.is_open():
		await key(KEY_1 + main.menus.slot_of("army"))
		await settle()
	var scr = main.army_screen
	if not ok("recruit", "key %d opens the Army screen" % (main.menus.slot_of("army") + 1), scr != null and scr.is_open(),
			"army_screen=%s" % scr):
		return -1
	var tab = _find("Tab_Recruit")
	if tab != null:
		await click(tab)
		await settle()
	var cb = _find("Cls_" + cls)
	if not ok("recruit", "Ships section lists %s" % cls, cb != null and _find("Ships") != null and not cb.disabled,
			"row=%s disabled=%s" % [cb, cb.disabled if cb != null else "-"]):
		return -1
	scr.scroll.ensure_control_visible(cb)
	await settle()
	await click(cb)
	await settle()
	ok("recruit", "a click on the %s row picks it" % cls, String(B.CLASSES[scr._cls].id) == cls, "picked %s" % B.CLASSES[scr._cls].id)
	var pb = _find("Port_%d" % idc)
	if not ok("recruit", "the port picker lists the outpost dock", pb != null, "Port_%d" % idc):
		return -1
	scr.scroll.ensure_control_visible(pb)
	await settle()
	await click(pb)
	await settle()
	pb = _find("Port_%d" % idc)          # the screen rebuilds on a pick: look the button up again
	ok("recruit", "a click picks the outpost dock", int(scr._port) == idc, "port bid %d (want %d) '%s'" % [scr._port, idc,
		pb.text if pb != null else "-"])
	var fl = _find("PortFuel")
	var need: int = int(scr._n) * B.fuel_goods_of_cls(B.cls_index(cls), Supply.FUEL_PER_GOOD)   # the sim's numbers
	ok("recruit", "the fuel line reads the sim's need and the outpost store", fl != null and String(fl.text).contains("takes %d" % need)
		and String(fl.text).contains("(%d there)" % int(Outposts.store_of(c, ob).get(R.FUEL, 0))), String(fl.text) if fl != null else "-")
	if shots:
		await shot("ships_port_picker")
	var go = _find("Recruit")
	if not ok("recruit", "Recruit open", go != null and not go.disabled, "Recruit=%s why='%s'" % [go,
			String(_find("PortWhy").text) if _find("PortWhy") != null else ""]):
		return -1
	scr.scroll.ensure_control_visible(go)
	await settle()
	await click(go)
	await settle()
	steps(3)
	await settle()
	var after: Array = ships_of_kind(cls)
	var nu := -1
	for u in after:
		if not before.has(u):
			nu = int(u)
	var rv := ""
	for e in s.events:
		if String(e).begins_with("Can't recruit"):
			rv = String(e)
	ok("recruit", "the sim made one %s (no refusal)" % cls, nu >= 0 and rv == "", "new=%d refusal='%s'" % [nu, rv])
	if nu >= 0:
		var lt := utile(nu)
		var pt: Dictionary = s.transport.port(s.transport.port_of_building(idc))
		row("INFO", "recruit", "%s launch tile / outpost dock berth" % cls, "at %s berth %s" % [lt, pt.get("berth", "-")])
	return nu

func case_recruit() -> void:
	boat = await recruit("patrol_boat", true)
	craft = await recruit("landing_craft", false)
	await key(KEY_ESCAPE)
	await settle()
	ok("recruit", "Esc closes the Army screen", not main.army_screen.is_open(), "open=%s" % main.army_screen.is_open())

func case_select() -> bool:
	if boat < 0 or not NC._rows(c).has(boat):
		row("FAIL", "select", "a patrol boat to select", "boat=%d rows=%s" % [boat, NC._rows(c)])
		return false
	sq = int(s.army.squad[boat])
	var chips = main.squad_chips
	var ci: int = chips._ids.find(sq)
	if not ok("select", "a chip for the ship squad", ci >= 0 and chips._chips[ci].visible, "ids=%s sq=%d" % [chips._ids, sq]):
		return false
	await click(chips._chips[ci])
	await settle()
	ok("select", "a click on the chip selects the squad", chips.selected.has(sq), "selected=%s" % [chips.selected])
	await key(KEY_M)
	await settle()
	if not ok("select", "key M opens the map", main.map_view.visible, "map visible=%s" % main.map_view.visible):
		return false
	main.map_view.center_on(h.x + 45.0, h.y + 10.0)   # framing only: the route area clear of the top-right panels
	var mid: Vector2 = root.get_visible_rect().size * 0.5
	await _wheel(mid, true)
	await _wheel(mid, true)
	await settle()
	row("INFO", "select", "map zoom after 2 wheel notches", "ppt=%s" % main.map_view.ppt)
	nav = main.army_overlay.navy
	panel = nav.panel
	if not ok("select", "the Navy panel shows", panel.is_visible_in_tree() and nav.ship_squad() == sq, "visible=%s ship_squad=%d" %
			[panel.is_visible_in_tree(), nav.ship_squad()]):
		return false
	var rows: Array = nav.ship_rows(sq)
	var good := rows.size() == 2
	var got: Array = []
	for u in [boat, craft]:
		got.append("%s %d/%d" % [kind_of(u), int(s.army.fuel[u]), int(s.army.fuelmax[u])])
	for r in rows:
		var m := false
		for u in [boat, craft]:
			if int(r[1]) == int(s.army.fuel[u]) and int(r[2]) == int(s.army.fuelmax[u]):
				m = true
		good = good and m
	ok("select", "panel rows == the sim's ships and fuel", good, "rows=%s sim=%s" % [rows, got])
	ok("select", "Unload open (a landing craft is in the squad)", panel.enabled("unload"), "enabled=%s" % panel.enabled("unload"))
	await shot("navy_panel_fuel")
	return true

func case_sail() -> void:
	var st: Vector2i = utile(boat)
	var pts: Array = [Vector2i(st.x, h.y + 12), Vector2i(st.x, h.y + 21), tile(50, 21)]
	row("INFO", "sail", "boat tile / waypoints", "%s -> %s" % [st, pts])
	var e := await press_panel("sail")
	if not ok("sail", "a click on Sail arms the route", e == "" and nav.mode == "sail", "err='%s' mode='%s'" % [e, nav.mode]):
		return
	for p in pts:
		await click_tile(p)
	ok("sail", "three map clicks = three waypoints", nav.clicks == pts, "clicks=%s" % [nav.clicks])
	ok("sail", "the route is clear (sim's WaterRoute)", nav.code == WaterRoute.R_NONE and nav.why == "" and panel.enabled("send"),
		"code=%d why='%s'" % [nav.code, nav.why])
	await _mouse_move(main.map_view.tile_to_screen(tile(40, 21)))
	await settle()
	label_clear("sail")
	await shot("route_good")
	var n0 := sent.size()
	await key(KEY_ENTER)
	await settle()
	var cmd: Dictionary = sent[-1] if sent.size() > n0 else {}
	ok("sail", "Enter sends one ship_order for the squad", sent.size() == n0 + 1 and String(cmd.get("type", "")) == "ship_order"
		and int(cmd.get("sq", -1)) == sq, "sent=%s" % [cmd])
	s.events.clear()
	steps(3)
	ok("sail", "the sim took it: the boat holds the route", s.army.ships.route.has(boat) and order_event() == "",
		"route=%s refusal='%s'" % [s.army.ships.route.has(boat), order_event()])
	steps(240)
	await settle()
	var now := utile(boat)
	ok("sail", "the boat moves along the route", now != st and now.y > st.y, "%s -> %s" % [st, now])

func case_refused() -> void:
	var lead: Vector2i = utile(boat)
	var land := tile(60, 6)
	var e := await press_panel("sail")
	if not ok("refused", "Sail armed again", e == "" and nav.mode == "sail", "err='%s'" % e):
		return
	await click_tile(land)
	await _mouse_move(main.map_view.tile_to_screen(land))
	await settle()
	var why: String = nav.why
	var st: Array = panel.status()
	ok("refused", "a leg over land is red and Send greyed", why != "" and nav.legs.size() > 0 and nav.legs[nav.legs.size() - 1] == 0
		and not panel.enabled("send"), "why='%s' legs=%s" % [why, nav.legs])
	label_clear("refused")
	await shot("route_refused")
	var n0 := sent.size()
	await press_panel("send")
	ok("refused", "Send does nothing on a refused route", sent.size() == n0 and nav.mode == "sail", "sent %d -> %d mode '%s'" % [n0, sent.size(), nav.mode])
	# the oracle: the same route straight into the sim; its refusal text must be the panel's
	s.events.clear()
	var r: Array = nav.route.duplicate()
	s.enqueue(load("res://sim/commands.gd").ship_order(s.tick, sq, r))
	steps(2)
	var ev := order_event()
	ok("refused", "the panel's red text == the sim's own refusal", ev != "" and ev == EVT + why + "." and String(st[0]) == why,
		"panel='%s' sim='%s' route=%s lead=%s" % [st[0], ev, r, lead])
	await key(KEY_ESCAPE)
	await settle()
	ok("refused", "Esc cancels the armed route", nav.mode == "" and main.map_view.visible, "mode='%s' map=%s" % [nav.mode, main.map_view.visible])

## A dry beach next to the channel the landing craft is in, reachable in one leg (probed with the route view's own
## preview), nearest the craft first.
func find_beach() -> Vector2i:
	var ct := utile(craft)
	var cand: Array = []
	for dy in range(-6, 7):
		for dx in range(-6, 7):
			cand.append(Vector2i(ct.x + dx, ct.y + dy))
	cand.sort_custom(func(a, b): return a.distance_squared_to(ct) < b.distance_squared_to(ct))
	nav.start("unload")
	var best := Vector2i(-1, -1)
	for t in cand:
		if not nav.beach_ok(t):
			continue
		nav.beach = t
		nav.recalc()
		if nav.code == WaterRoute.R_NONE and not nav.planned and t.distance_to(ct) >= 2.0:
			best = t
			break
	nav.cancel()
	return best

## navy-n9 step 5: an armed order with a newer route result shows no stale "Can't order that" toast (the oracle's
## "Route blocked" from case_refused stayed up over "Route clear"), and no toast sits on the ARMY panel.
func toast_clear(c: String) -> void:
	var hd = main.hud
	var tt: String = hd.toast_text()
	ok(c, "no stale order refusal toast while the route is clear", not tt.begins_with("Can't order that: "), "toast='%s'" % tt)
	var tb: Control = hd.toast_box
	var amp: Control = nav.ov.panel
	var hit: bool = tb.is_visible_in_tree() and amp.is_visible_in_tree() and tb.get_global_rect().intersects(amp.get_global_rect())
	ok(c, "no toast over the ARMY panel", not hit, "toast %s '%s' / ARMY %s" % [tb.get_global_rect(), tt, amp.get_global_rect()])

func case_unload() -> void:
	if craft < 0:
		row("FAIL", "unload", "a landing craft", "none recruited")
		return
	var bt := find_beach()
	row("INFO", "unload", "craft tile / beach", "%s -> %s" % [utile(craft), bt])
	if not ok("unload", "a reachable dry beach by the channel", bt.x >= 0, "%s" % bt):
		return
	var e := await press_panel("unload")
	if not ok("unload", "a click on Unload arms it", e == "" and nav.mode == "unload", "err='%s'" % e):
		return
	await click_tile(bt)
	ok("unload", "the beach click is taken, route clear", nav.beach == bt and nav.code == WaterRoute.R_NONE and panel.enabled("send"),
		"beach=%s code=%d why='%s'" % [nav.beach, nav.code, nav.why])
	await settle()
	toast_clear("unload")
	label_clear("unload")
	await shot("unload_beach")
	var n0 := sent.size()
	await press_panel("send")
	var cmd: Dictionary = sent[-1] if sent.size() > n0 else {}
	ok("unload", "Send emits unload_at at the beach", String(cmd.get("type", "")) == "unload_at" and int(cmd.get("x", -1)) == bt.x
		and int(cmd.get("y", -1)) == bt.y, "sent=%s" % [cmd])
	s.events.clear()
	steps(3)
	ok("unload", "the sim took it: the craft holds the route", s.army.ships.route.has(craft) and order_event() == "",
		"route=%s refusal='%s'" % [s.army.ships.route.has(craft), order_event()])
	await settle()

func case_return() -> void:
	steps(120)
	await settle()
	var e := await press_panel("return")
	if not ok("return", "a click on Return arms it", e == "" and nav.mode == "return", "err='%s' mode='%s'" % [e, nav.mode]):
		return
	if not ok("return", "a base port found", not nav.base.is_empty(), "base=%s" % [nav.base]):
		return
	var at: Vector2i = nav.base.at
	var lt: Vector2i = nav.route[0] if not nav.route.is_empty() else Vector2i(-1, -1)
	var straight := WaterRoute.validate(s.army.los.world, [lt, at], true, WaterRoute.SHIP_RANGE)
	row("INFO", "return", "straight leg home / no-click preview", "straight code=%d route=%s code=%d planned=%s why='%s'"
		% [straight, nav.route, nav.code, nav.planned, nav.why])
	if straight != WaterRoute.R_NONE:
		# the straight leg crosses land: a real click on the channel corner, as a player would, then home
		await click_tile(Vector2i(at.x, h.y + 21))
		row("INFO", "return", "after a corner waypoint", "route=%s code=%d why='%s'" % [nav.route, nav.code, nav.why])
	ok("return", "the route home is clear, Send open", nav.code == WaterRoute.R_NONE and panel.enabled("send"),
		"code=%d why='%s'" % [nav.code, nav.why])
	label_clear("return")
	await shot("return_armed")
	var n0 := sent.size()
	await press_panel("send")
	var cmd: Dictionary = sent[-1] if sent.size() > n0 else {}
	ok("return", "Send emits return_to_base for the squad", String(cmd.get("type", "")) == "return_to_base" and int(cmd.get("sq", -1)) == sq,
		"sent=%s" % [cmd])
	s.events.clear()
	steps(3)
	ok("return", "the sim took it (no refusal)", order_event() == "" and (s.army.ships.route.has(boat) or s.army.ships.route.has(craft)),
		"refusal='%s' routes boat=%s craft=%s" % [order_event(), s.army.ships.route.has(boat), s.army.ships.route.has(craft)])
	await settle()
	ok("return", "the panel says nothing went wrong", nav.refusal == "", "refusal='%s'" % nav.refusal)

## navy-n6: Return with no clicks, from the far side of the land (where the corner row starts): the preview is the
## sim's own planned water way (green, Send open), Send sends pts [], the sim sails that same way and the ships reach
## the port's launch water, never leaving open water. Then a plain ship_order (the planned way reversed) sails them
## back out, so case_return's straight leg crosses the land again and its corner-click row runs as before.
func case_return_planned() -> void:
	steps(120)
	await settle()
	var e := await press_panel("return")
	if not ok("return-plan", "Return armed (no clicks)", e == "" and nav.mode == "return" and nav.clicks.is_empty()
			and not nav.base.is_empty(), "err='%s' mode='%s' base=%s" % [e, nav.mode, nav.base]):
		return
	var at: Vector2i = nav.base.at
	var pv: Array = nav.route.duplicate()
	var p0: Vector2i = pv[0] if not pv.is_empty() else Vector2i(-1, -1)
	var straight: int = WaterRoute.validate(s.army.los.world, [p0, at], true, WaterRoute.SHIP_RANGE)
	row("INFO", "return-plan", "straight leg home / planned way", "straight code=%d route=%s" % [straight, pv])
	ok("return-plan", "the straight leg home crosses land", straight != WaterRoute.R_NONE, "code=%d" % straight)
	ok("return-plan", "no-click preview = a planned water way, green, Send open", nav.planned and nav.code == WaterRoute.R_NONE
		and nav.why == "" and pv.size() > 2 and pv.back() == at and panel.enabled("send")
		and String(panel.status()[0]).begins_with("Water way found"),
		"route=%s code=%d why='%s' status='%s'" % [pv, nav.code, nav.why, panel.status()[0]])
	var all_ok: bool = nav.legs.size() == pv.size() - 1
	for i in nav.legs.size():
		all_ok = all_ok and nav.legs[i] == 1
	ok("return-plan", "every leg of the preview is clear water", all_ok, "legs=%s" % [nav.legs])
	if pv.size() < 3:
		await key(KEY_ESCAPE)
		return
	await _mouse_move(main.map_view.tile_to_screen(pv[pv.size() / 2]))
	await settle()
	label_clear("return-plan")
	await shot("return_planned")
	var n0 := sent.size()
	await press_panel("send")
	var cmd: Dictionary = sent[-1] if sent.size() > n0 else {}
	ok("return-plan", "Send emits return_to_base with no waypoints", String(cmd.get("type", "")) == "return_to_base"
		and int(cmd.get("sq", -1)) == sq and (cmd.get("pts", [0]) as Array).is_empty(), "sent=%s" % [cmd])
	s.events.clear()
	steps(3)
	var lu: int = s.army._navy_lead(sq, false)
	var want := Ships.make(pv, -1)
	var have: PackedInt32Array = s.army.ships.route.get(lu, PackedInt32Array())
	ok("return-plan", "the sim took it and sails the previewed way", order_event() == "" and have.size() > Ships.RN
		and have.slice(Ships.RN) == want.slice(Ships.RN), "refusal='%s' sim=%s preview=%s" % [order_event(), have, want])
	var home := false
	var wet := 0
	var dry := 0
	for i in 80:
		steps(50)
		for u in Array(s.army.squads.members[sq]):
			if s.army.mover[u] == AD.Mover.SHIP:
				if Ships.sail_ok(s.army.los, s.army.x[u] >> 8, s.army.y[u] >> 8):
					wet += 1
				else:
					dry += 1
		if Defs.tile_dist(utile(lu), at) <= 1:
			home = true
			break
	await settle()
	ok("return-plan", "Return with no clicks in the arena sails home round the land", home and dry == 0,
		"lead now %s port water %s, ship samples on water %d / off %d" % [utile(lu), at, wet, dry])
	await shot("return_home")
	# back out the way it came (a plain Sail order), for the corner-click row
	var back: Array = pv.duplicate()
	back.reverse()
	s.events.clear()
	s.enqueue(load("res://sim/commands.gd").ship_order(s.tick, sq, back))
	steps(3)
	var out_ok := order_event() == ""
	for i in 80:
		steps(50)
		if Defs.tile_dist(utile(lu), p0) <= 1:
			break
	row("INFO", "return-plan", "sailed back out for the corner row", "ok=%s lead %s (start %s)" % [out_ok, utile(lu), p0])
	await settle()

# --- Run ----------------------------------------------------------------------------------------------------------

func _run() -> void:
	await _frames(30)
	if not build_world():
		_finish()
		return
	main._attach(s)
	if main.title != null and main.title.visible:
		main.title.visible = false
	if main.landing_laws != null and main.landing_laws.is_open():
		main.landing_laws.close()
	var sh = main.get("hud_survival")
	if sh != null and sh.has_method("close_help"):
		sh.close_help()
	s.paused = true
	main.mouse_override = root.get_visible_rect().size * 0.5
	await settle()
	if main.army_overlay == null or main.army_overlay.get("navy") == null:
		ok("setup", "map overlay with the navy hook", false, "army_overlay=%s" % main.army_overlay)
		_finish()
		return
	main.army_overlay.command.connect(func(cmd): sent.append(cmd))
	await case_recruit()
	if await case_select():
		await case_sail()
		await case_refused()
		await case_unload()
		await case_return_planned()
		await case_return()
	_finish()

func _finish() -> void:
	print("NAVYUI SUMMARY res=%s pass=%d fail=%d errors=%d shots=%d" % [tag, counts.PASS, counts.FAIL, errs.count, nshot])
	quit(0 if counts.FAIL == 0 and errs.count == 0 else 1)
