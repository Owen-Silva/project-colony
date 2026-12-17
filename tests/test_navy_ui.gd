extends RefCounted
## Navy N8 UI (briefs/navy-n8.md). Scene tests (tree up): a real Sim from the navy N5 port arena (a home dock and an
## outpost-claim dock), the Army screen's buttons pressed through their `pressed` signals; every check reads what the
## screen emits or the rows it built. The sim is changed only by the test itself (the emitted command applied).

const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const AD = preload("res://sim/army/army_defs.gd")
const B = preload("res://sim/army/barracks.gd")
const Outposts = preload("res://sim/outposts.gd")
const ArmyScreen = preload("res://ui/army_screen.gd")
const OP = preload("res://tests/test_outposts_port.gd")
const NC = preload("res://tests/test_navy_cmds.gd")
const MO = preload("res://tests/test_map_overlays.gd")
const Overlay = preload("res://ui/map_overlays.gd")
const SquadChips = preload("res://ui/squad_chips.gd")
const WaterRoute = preload("res://sim/transport/water_route.gd")
const R = Defs.Res

func _screen(t, s):
	var scr = ArmyScreen.new()
	t.root.add_child(scr)
	scr.open(s)
	return scr

static func _find(scr, name: String):
	return scr.root.find_child(name, true, false)

static func _txt(scr, name: String) -> String:
	var n = _find(scr, name)
	return String(n.text) if n != null else ""

## Ships section: only the three warships, never a plane; the vehicle list holds no port row; the port picker names
## the home dock and the outpost dock as the Boat lines window does; the fuel line reads that port's store; an empty
## outpost store greys Recruit with the sim's own E_FUEL text; Recruit emits the real command with the port's id.
func scene_test_navy_ui_recruit_ships(t) -> void:
	var d := OP.claim_docks()
	var s = d[0]
	var c = d[1]
	var ida: int = d[5]
	var idc: int = d[6]
	var ob: int = d[7]
	if int(d[3]) == 0 or idc <= 0 or ob <= 0:
		t.check(false, "port arena built (home dock, outpost dock)")
		return
	NC._navy_ready(c)
	t.check(NC._home_fuel(c, 30) == 30, "30 FUEL at home")
	var scr = _screen(t, s)
	var got := []
	scr.command.connect(func(cmd): got.append(cmd))
	var ships = _find(scr, "Ships")
	t.check(ships != null, "a Ships section (finished docks, no barracks)")
	for id in ["patrol_boat", "landing_craft", "destroyer"]:
		t.check(ships != null and ships.find_child("Cls_" + id, true, false) != null, "Ships lists %s" % id)
	var dz = _find(scr, "Cls_destroyer")
	t.check(dz != null and dz.disabled and String(dz.tooltip_text) != "", "destroyer locked by its tech (%s)" %
		[dz.tooltip_text if dz != null else "-"])
	for i in B.CLASSES.size():
		if B.is_air_cls(i):
			t.check(_find(scr, "Cls_" + String(B.CLASSES[i].id)) == null, "no plane row: %s" % B.CLASSES[i].id)
	var veh = _find(scr, "Vehicles")
	t.check(veh == null or veh.find_child("Cls_patrol_boat", true, false) == null, "no ship in the vehicle list")
	var pb = _find(scr, "Cls_patrol_boat")
	if pb != null:
		pb.pressed.emit()
	var home = _find(scr, "Port_%d" % ida)
	var out = _find(scr, "Port_%d" % idc)
	t.check(home != null and out != null, "the port picker lists both docks")
	if home == null or out == null:
		scr.queue_free()
		return
	var pa: int = s.transport.port_of_building(ida)
	var pc: int = s.transport.port_of_building(idc)
	t.check(String(home.text) == "%s (home)" % s.transport.port_name(pa), "home dock named '%s'" % home.text)
	t.check(String(out.text) == "%s (outpost 1)" % s.transport.port_name(pc), "outpost dock named '%s'" % out.text)
	var need := B.fuel_goods_of_cls(B.cls_index("patrol_boat"), 100)
	t.check(_txt(scr, "PortFuel").contains("takes %d" % need), "fuel line: '%s'" % _txt(scr, "PortFuel"))
	out.pressed.emit()
	var have := int(Outposts.store_of(c, ob).get(R.FUEL, 0))
	t.check(_txt(scr, "PortWhy") == B.E_FUEL % [need, have], "outpost store short: '%s'" % _txt(scr, "PortWhy"))
	var go = _find(scr, "Recruit")
	t.check(go != null and go.disabled, "Recruit greyed while the port is short")
	_find(scr, "Port_%d" % ida).pressed.emit()
	go = _find(scr, "Recruit")
	t.check(go != null and not go.disabled and _txt(scr, "PortWhy") == "", "home dock: Recruit open")
	if go != null:
		go.pressed.emit()
	var want := Commands.recruit(s.tick, ida, "patrol_boat", 1)
	t.check(got.size() == 1 and str(got[0]) == str(want), "Recruit emits %s (got %s)" % [want, got])
	# the sim refuses (the fuel went elsewhere before the order landed): the screen shows the sim's own text
	if got.size() == 1:
		c.stock[R.FUEL] = 0
		NC._now(s, [got[0]])
		scr._refresh(true)
		var ev := ""
		for e in s.events:
			if String(e).begins_with("Can't recruit: "):
				ev = String(e)
		t.check(ev != "" and _txt(scr, "RecruitRefusal") == ev, "refusal shown as the sim said it: '%s' / '%s'" %
			[_txt(scr, "RecruitRefusal"), ev])
	scr.queue_free()

# --- Step 3: ship orders on the M map (game/navy_route_view.gd + ui/navy_panel.gd) -----------------------------

## The overlay rig of tests/test_map_overlays.gd round the navy arena: [ov, chips, main, got].
func _nav_rig(t, s, at: Vector2i) -> Array:
	var chips = SquadChips.new()
	t.root.add_child(chips)
	chips.setup(s, 0)
	var m := MO.StubMain.new()
	m.map_view = MO.StubMap.new()
	m.map_view.origin = Vector2(at.x, at.y)
	t.root.add_child(m)
	var ov = Overlay.new()
	t.root.add_child(ov)
	ov.setup(m, chips, s, 0)
	var got: Array = []
	ov.command.connect(func(c): got.append(c))
	return [ov, chips, m, got]

static func _free_rig(r: Array) -> void:
	for i in 3:
		r[i].queue_free()

## A tile within `rad` of `st` the ship can sail to in one leg (want_ok) or a dry tile it can't ((-1, -1) none).
static func _probe(a, st: Vector2i, rad: int, want_ok: bool) -> Vector2i:
	for r in range(2, rad + 1):
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if maxi(absi(dx), absi(dy)) != r:
					continue
				var p := Vector2i(posmod(st.x + dx, Defs.WORLD_W), st.y + dy)
				var wet: bool = a.los.tile(p.x, p.y) == Defs.Terrain.WATER
				var ok := WaterRoute.validate(a.los.world, [st, p], true, WaterRoute.SHIP_RANGE) == WaterRoute.R_NONE
				if want_ok and ok:
					return p
				if not want_ok and not wet and not ok:
					return p
	return Vector2i(-1, -1)

static func _order_ev(s) -> String:
	var ev := ""
	for e in s.events:
		if String(e).begins_with("Can't order that: "):
			ev = String(e)
	return ev

## Sail: the panel shows the selected boat with the sim's fuel; Sail arms the route, map clicks add waypoints, a
## clear route sends the real ship_order the sim takes; a leg over land is red with the sim's own reason, Send is
## refused, and the sim answers that same text when the route is forced through. Esc and right-click cancel.
func scene_test_navy_ui_sail_route(t) -> void:
	var b: Array = NC._boat_at_c()
	var s = b[0]
	var u: int = b[5]
	var sq: int = b[6]
	var st: Vector2i = b[7]
	t.check(u >= 0, "a patrol boat recruited at the outpost dock")
	if u < 0:
		return
	var a = s.army
	var r := _nav_rig(t, s, st)
	var ov = r[0]
	var got: Array = r[3]
	var nv = ov.navy
	var P = nv.panel
	t.check(nv != null and P != null, "the overlay builds the navy view and panel")
	P.refresh()
	t.check(not P.visible, "no panel with nothing selected")
	r[1].select_only(sq)
	P.refresh()
	t.check(P.visible and nv.ship_squad() == sq, "panel up for the selected ship squad")
	t.check(P.rows.size() == 1 and String(P.rows[0][0]) == "Patrol boat" and int(P.rows[0][1]) == int(a.fuel[u])
		and int(P.rows[0][2]) == int(a.fuelmax[u]) and int(a.fuelmax[u]) > 0, "fuel row read from the sim (%s)" % [P.rows])
	t.check(not P.enabled("unload"), "Unload greyed: no landing craft")
	t.check(P.is_in_group(&"banner_dodge"), "the STORAGE FULL banner keeps clear of the navy panel")
	var good := _probe(a, st, 6, true)
	var bad := _probe(a, st, 8, false)
	t.check(good.x >= 0 and bad.x >= 0, "water and land in reach (%s, %s)" % [good, bad])
	if good.x < 0 or bad.x < 0:
		_free_rig(r)
		return
	P.click("sail")
	t.check(nv.mode == "sail" and P.hit_rect("send").size.x > 0, "Sail armed, Send shown")
	t.check(not nv.can_send(), "nothing to send before a waypoint")
	var gp: Vector2 = MO._at(ov, good.x, good.y)
	ov.map_input(MO._move(gp))
	t.check(nv.hover == good and nv.hover_ok, "the hover leg over water is clear")
	t.check(ov.map_input(MO._btn(MOUSE_BUTTON_LEFT, true, gp)), "the map click is the navy's")
	ov.map_input(MO._btn(MOUSE_BUTTON_LEFT, false, gp))
	t.check(nv.clicks == [good] and nv.route == [st, good] and nv.why == "" and nv.can_send(), "one clear leg (%s)" % [nv.route])
	P.refresh()
	t.check(String(P.status()[0]).begins_with("Route clear"), "status: '%s'" % P.status()[0])
	P.click("send")
	var want := Commands.ship_order(s.tick, sq, [st, good])
	t.check(got.size() == 1 and str(got[0]) == str(want), "Send emits %s (got %s)" % [want, got])
	t.check(nv.mode == "", "the order closes after a send")
	if got.size() == 1:
		NC._now(s, [got[0]])
		t.check(_order_ev(s) == "" and a.ships.route.has(u), "the sim took the route ('%s')" % _order_ev(s))
	# a leg over land: red, the sim's words, no send
	got.clear()
	P.click("sail")
	var bp: Vector2 = MO._at(ov, bad.x, bad.y)
	ov.map_input(MO._btn(MOUSE_BUTTON_LEFT, true, bp))
	var st2: Vector2i = nv.route[0] if not nv.route.is_empty() else st
	var code := WaterRoute.validate(a.los.world, [st2, bad], true, WaterRoute.SHIP_RANGE)
	var txt := WaterRoute.reason_text(code, true, WaterRoute.SHIP_RANGE, WaterRoute.last_deck)
	t.check(code != WaterRoute.R_NONE and nv.why == txt and not nv.can_send(), "red with '%s' (%s)" % [nv.why, txt])
	t.check(nv.legs.size() == 1 and nv.legs[0] == 0, "the land leg is the red one")
	P.refresh()
	t.check(String(P.status()[0]) == txt and not P.enabled("send"), "panel shows the reason; Send greyed")
	P.click("send")
	t.check(got.is_empty(), "a refused route is never sent")
	NC._now(s, [Commands.ship_order(s.tick, sq, nv.route)])
	t.check(_order_ev(s) == "Can't order that: %s." % txt, "the sim answers the same words: '%s'" % _order_ev(s))
	t.check(ov.escape() and nv.mode == "", "Esc cancels the route")
	P.click("sail")
	t.check(ov.map_input(MO._btn(MOUSE_BUTTON_RIGHT, true, gp)) and nv.mode == "", "right-click cancels the route")
	_free_rig(r)

## Return to port: the base is the outpost dock's launch water (Army.navy_base); Send emits the real command; a
## refusal the UI can't foresee shows the sim's own event in the panel.
func scene_test_navy_ui_return_and_refusal(t) -> void:
	var b: Array = NC._boat_at_c()
	var s = b[0]
	var u: int = b[5]
	var sq: int = b[6]
	var st: Vector2i = b[7]
	if u < 0:
		t.check(false, "a patrol boat recruited at the outpost dock")
		return
	var r := _nav_rig(t, s, st)
	var ov = r[0]
	var got: Array = r[3]
	var nv = ov.navy
	var P = nv.panel
	r[1].select_only(sq)
	P.refresh()
	P.click("return")
	t.check(nv.mode == "return" and not nv.base.is_empty(), "Return armed with a base (%s)" % [nv.base])
	t.check(s.army.sim == null or s.army.sim == s, "army.sim put back after the base lookup")
	t.check(nv.can_send(), "Return can be sent")
	P.click("send")
	t.check(got.size() == 1 and str(got[0]) == str(Commands.return_to_base(s.tick, sq, [])), "Return emits %s" % [got])
	# the sim refuses an order (here: Unload forced for a patrol boat): the panel shows the sim's line
	nv._snap = Array(s.events).duplicate()
	nv._watch = 5.0
	NC._now(s, [Commands.unload_at(s.tick, sq, st.x + 1, st.y)])
	nv._process(0.3)
	t.check(nv.refusal == "Can't order that: only a landing craft unloads.", "refusal: '%s'" % nv.refusal)
	P.refresh()
	t.check(String(P.status()[0]) == nv.refusal, "the panel shows the sim's refusal")
	_free_rig(r)

# --- navy-n6 step 6: the ARMY map panel shortens a long squad name readably -----------------------------------------

func test_navy_ui_panel_name_fit(t) -> void:
	var Panel = preload("res://ui/army_map_panel.gd")
	var w6 := func(s: String) -> float: return 6.0 * s.length()
	var cases := [["Landing Craft", 55.0, "Landing."], ["Landing Craft", 66.0, "Landing Cr."], ["Landing Craft", 78.0, "Landing Craft"],
		["Destroyer", 55.0, "Destroyer"], ["Patrol Boat", 55.0, "Patrol."], ["Patrol Boat", 60.0, "Patrol Bo."], ["Rifleman", 12.0, "R."]]
	for c in cases:
		var got: String = Panel.fit_name(c[0], c[1], w6)
		t.check(got == c[2], "fit_name(%s, %d) = %s (want %s)" % [c[0], c[1], got, c[2]])
		t.check(not got.contains(" ."), "no space before the dot: %s" % got)
	# the real font at 1x and 2x: "Landing Craft" never becomes "Landing ." and always fits its column
	var PixelFont = preload("res://ui/theme/pixel_font.gd")
	var f: Font = PixelFont.get_font_outlined()
	for k in [1, 2]:
		var fs: int = PixelFont.size_for(k)
		var wf := func(s: String) -> float: return f.get_string_size(s, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		var got: String = Panel.fit_name("Landing Craft", (72 - 14 - 3) * k, wf)
		t.check(got.begins_with("Landing") and not got.contains(" .") and float(wf.call(got)) <= (72 - 14 - 3) * k,
			"x%d: Landing Craft -> %s" % [k, got])

# --- navy-n6 step 7: a Fire button freed while its ask is pending logs no error ---------------------------------------

## ui/fire_confirm.gd press() arms b and hooks one `off` lambda to b's mouse-out and a 3 s timer. Free b while armed,
## then run that lambda (the very Callable the timer holds; and the real timer fires later in the run): no script error.
func test_navy_ui_fire_confirm_freed_button(t) -> void:
	var FC = preload("res://ui/fire_confirm.gd")
	var b := Button.new()
	b.text = "Fire all"
	t.root.add_child(b)
	t.check(not FC.press(b, FC.ask(5, true)) and FC.armed(b), "armed: '%s'" % b.text)
	var cons: Array = b.mouse_exited.get_connections()
	t.check(cons.size() == 1, "one mouse-out hook (%d)" % cons.size())
	var off: Callable = cons[0].callable if cons.size() == 1 else Callable()
	b.get_parent().remove_child(b)
	b.free()
	if off.is_valid():
		off.call()   # what the timer does when it ends after the button is gone: nothing, and no error
	t.check(not is_instance_valid(b), "the button is gone")
	# a live button: the same hook still disarms it (the weak ref resolves)
	var b2 := Button.new()
	b2.text = "Fire all"
	t.root.add_child(b2)
	FC.press(b2, FC.ask(5, true))
	var c2: Array = b2.mouse_exited.get_connections()
	if c2.size() == 1:
		(c2[0].callable as Callable).call()
	t.check(not FC.armed(b2) and b2.text == "Fire all", "a live button: the hook disarms it ('%s')" % b2.text)
	b2.queue_free()
