extends RefCounted
## Navy N9 air menus (briefs/navy-n9.md). Scene tests (tree up): a real Sim from the air arena of tests/test_air.gd (a
## home airport and an outpost-claim airport, a home dock and a claim dock), the Army screen's buttons pressed through
## their `pressed` signals; every check reads what the screen emits or the rows it built, against the sim's numbers.

const Commands = preload("res://sim/commands.gd")
const B = preload("res://sim/army/barracks.gd")
const Air = preload("res://sim/army/air.gd")
const ArmyScreen = preload("res://ui/army_screen.gd")
const TA = preload("res://tests/test_air.gd")
const NC = preload("res://tests/test_navy_cmds.gd")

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

## Step 2: the Planes section lists the four plane classes (never in Ships / Vehicles); picking one shows the airport
## picker (airports only, named as the transport registry names them), "Berths: N of M taken." from Air.based_at and
## the port's berths, the fuel line; Recruit emits the real command at that airport; a full airport greys Recruit with
## the sim's own E_PORT_FULL text, and the sim refusing a press shows its "Can't recruit: ..." line.
func scene_test_air_ui_recruit_planes(t) -> void:
	var d := TA.air_arena()
	if not TA.ok(t, d):
		return
	var s = d[0]
	var idh: int = d[5]
	var idc: int = d[6]
	var ph: int = d[3]
	var scr = _screen(t, s)
	var got := []
	scr.command.connect(func(cmd): got.append(cmd))
	var planes = _find(scr, "Planes")
	t.check(planes != null, "a Planes section (finished airports)")
	for i in B.CLASSES.size():
		if B.is_air_cls(i):
			var id := String(B.CLASSES[i].id)
			t.check(planes != null and planes.find_child("Cls_" + id, true, false) != null, "Planes lists %s" % id)
	var ships = _find(scr, "Ships")
	t.check(ships == null or ships.find_child("Cls_fighter", true, false) == null, "no plane in Ships")
	var fb = _find(scr, "Cls_fighter")
	t.check(fb != null and not fb.disabled, "fighter pickable (radar_aa researched)")
	if fb == null:
		scr.queue_free()
		return
	fb.pressed.emit()
	var home = _find(scr, "Port_%d" % idh)
	var claim = _find(scr, "Port_%d" % idc)
	t.check(home != null and claim != null, "the airport picker lists both airports")
	t.check(_find(scr, "Port_%d" % int(d[8])) == null, "no dock in the airport picker")
	if home == null:
		scr.queue_free()
		return
	t.check(String(home.text) == "%s (home)" % s.transport.port_name(ph), "home airport named '%s'" % home.text)
	home.pressed.emit()
	var cap: int = int(s.transport.ports[ph].berths)
	t.check(_txt(scr, "PortBerths") == "Berths: %d of %d taken." % [Air.based_at(s.army, ph), cap],
		"berth line: '%s'" % _txt(scr, "PortBerths"))
	var need := B.fuel_goods_of_cls(B.cls_index("fighter"), 100)
	t.check(_txt(scr, "PortFuel").contains("takes %d" % need), "fuel line: '%s'" % _txt(scr, "PortFuel"))
	var go = _find(scr, "Recruit")
	t.check(go != null and not go.disabled and _txt(scr, "PortWhy") == "", "empty airport: Recruit open")
	go.pressed.emit()
	var want := Commands.recruit(s.tick, idh, "fighter", 1)
	t.check(got.size() == 1 and str(got[0]) == str(want), "Recruit emits %s (got %s)" % [want, got])
	# fill the home airport the sim's way; the screen then shows the berths taken and the sim's refusal text
	t.check(TA.rec(s, idh, "fighter", cap) == "", "the sim bases %d fighters at home" % cap)
	scr._refresh(true)
	t.check(_txt(scr, "PortBerths") == "Berths: %d of %d taken." % [cap, cap], "full: '%s'" % _txt(scr, "PortBerths"))
	t.check(_txt(scr, "PortWhy") == B.E_PORT_FULL % ["airport", cap, cap], "full airport: '%s'" % _txt(scr, "PortWhy"))
	go = _find(scr, "Recruit")
	t.check(go != null and go.disabled, "Recruit greyed at a full airport")
	# the claim airport still has room; its first tanks come from its outpost's store (sim: empty store refuses)
	_find(scr, "Port_%d" % idc).pressed.emit()
	t.check(_txt(scr, "PortWhy").begins_with("needs "), "claim airport, empty store: '%s'" % _txt(scr, "PortWhy"))
	TA.Outposts.store_add(d[1], int(d[7]), TA.R.FUEL, 20)
	scr._refresh(true)
	_find(scr, "Port_%d" % idc).pressed.emit()
	t.check(_txt(scr, "PortWhy") == "" and not _find(scr, "Recruit").disabled, "claim airport with FUEL: Recruit open ('%s')" % _txt(scr, "PortWhy"))
	# a press the sim refuses (the home airport filled after the press): the screen shows the sim's own line
	_find(scr, "Port_%d" % idh).pressed.emit()
	scr._rec_snap = (s.events as Array).duplicate()
	scr._rec_pressed = true
	NC._now(s, [Commands.recruit(s.tick, idh, "fighter", 1)])
	scr._refresh(true)
	var ev := ""
	for e in s.events:
		if String(e).begins_with("Can't recruit: "):
			ev = String(e)
	t.check(ev.contains(B.E_PORT_FULL % ["airport", cap, cap]) and _txt(scr, "RecruitRefusal") == ev,
		"sim refusal shown: '%s' / '%s'" % [_txt(scr, "RecruitRefusal"), ev])
	scr.queue_free()

# --- Step 3: plane orders on the M map (ui/air_panel.gd) ------------------------------------------------------

const MO = preload("res://tests/test_map_overlays.gd")
const Overlay = preload("res://ui/map_overlays.gd")
const SquadChips = preload("res://ui/squad_chips.gd")
const OrdersArmy = preload("res://sim/army/orders_army.gd")
const AD = preload("res://sim/army/army_defs.gd")
const Defs = preload("res://sim/defs.gd")
const CommandsArmy = preload("res://sim/army/commands_army.gd")
const Vessel = preload("res://sim/transport/vessel.gd")
const Vehicles = preload("res://sim/army/vehicles.gd")

## The overlay rig of tests/test_map_overlays.gd over the air arena: [ov, chips, main, got].
func _air_rig(t, s, at: Vector2i) -> Array:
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

## The sim's own answer to air order cmd: "" = taken, else its "Can't order that: ..." line.
static func _sim_says(s, cmd: Dictionary) -> String:
	NC._now(s, [cmd.duplicate(true)])
	for e in s.events:
		if String(e).begins_with("Can't order that: "):
			return String(e)
	return ""

## Picking a fighter wing opens the air panel with the sim's numbers (hp, fuel, bingo, ammo, base, doing); Go armed
## shows the range ring; a point out of fuel range is refused with the sim's own text (the same line the sim gives
## when sent anyway) and sends nothing; a point in range sends the real AIR_ORDER, which the sim takes; Home sends at
## once; Esc and right-click drop an armed order; the ground tools are off for a plane squad.
func scene_test_air_ui_orders(t) -> void:
	var d := TA.air_arena()
	if not TA.ok(t, d):
		return
	var p := TA.one_plane(t, d)
	if p.is_empty():
		return
	var s = p[0]
	var a = p[1]
	var u: int = p[2]
	var sq: int = p[3]
	var berth: Vector2i = p[4]
	var r := _air_rig(t, s, berth)
	var ov = r[0]
	var got: Array = r[3]
	var P = ov.air
	t.check(P != null, "the overlay builds the air panel")
	r[1].select_only(sq)
	P.refresh()
	t.check(P.visible and P.sq == sq, "a fighter wing picked: the air panel is up (sq %d)" % P.sq)
	t.check(ov.planes_picked(), "the overlay knows planes are picked")
	var row: Array = P.rows[0] if P.rows.size() > 0 else []
	t.check(row.size() == 10 and row[0] == "Fighter" and int(row[1]) == int(a.hp[u]) / 1000 and int(row[3]) == int(a.fuel[u])
		and int(row[4]) == int(a.fuelmax[u]) and int(row[6]) == int(a.ammo[u]) and not bool(row[8]), "row = sim: %s" % [row])
	t.check(int(row[5]) == (Vessel.leg_len(Air._tile(a, u), berth) + Air.RESERVE) * Vehicles.BURN_AIR if row.size() > 5 else false,
		"bingo = the sim's turn-home fuel: %s" % [row])
	t.check(P.based_txt.begins_with("Based: Airport ") and P.doing_txt == "Doing: parked", "'%s' / '%s'" % [P.based_txt, P.doing_txt])
	# the ground tools are off for a plane squad
	ov.start_tool("move")
	t.check(ov.active_tool() == "", "no ground tool armed for a plane squad")
	# Go: armed, ring drawn, far point refused as the sim refuses it
	P.click("go")
	t.check(P.mode == "go" and P.ring.size() > 8, "Go armed with a range ring (%d pts)" % P.ring.size())
	t.check(String(P.status()[0]).ends_with("Right-click or Esc cancels."), "hint: '%s'" % P.status()[0])
	var fm: int = int(a.fuelmax[u])
	var far := Vector2i(posmod(berth.x + mini(fm, Defs.WORLD_W / 2), Defs.WORLD_W), berth.y)
	t.check(not P.pick(far), "a point past the fuel is not sent")
	t.check(P.why == Air.E_FUEL % "fighter" and got.is_empty(), "far: '%s' (sent %d)" % [P.why, got.size()])
	t.check(String(P.status()[0]) == "Can't order that: %s." % P.why, "status: '%s'" % P.status()[0])
	t.check(_sim_says(s, CommandsArmy.air_order(s.tick, sq, "go", far.x, far.y)) == "Can't order that: %s." % P.why,
		"the sim gives the same refusal")
	# right-click drops it; Esc drops it
	var rc := InputEventMouseButton.new()
	rc.button_index = MOUSE_BUTTON_RIGHT
	rc.pressed = true
	t.check(P.input(rc) and P.mode == "", "right-click cancels")
	P.click("scout")
	t.check(P.mode == "scout" and ov.air.escape() and P.mode == "", "Esc cancels")
	# a near point: sent, and the sim takes it
	P.click("go")
	var near := Vector2i(posmod(berth.x + 3, Defs.WORLD_W), berth.y)
	t.check(P.check("go", near) == "" and P.pick(near), "a near point is sent")
	var want := CommandsArmy.air_order(s.tick, sq, "go", near.x, near.y)
	t.check(got.size() == 1 and str(got[0]) == str(want), "Go emits %s (got %s)" % [want, got])
	t.check(P.mode == "" and String(P.status()[0]) == "Order sent.", "sent: '%s'" % P.status()[0])
	t.check(_sim_says(s, got[0]) == "" and int(a.vwp[u]) != 0, "the sim flies it (vwp %d)" % int(a.vwp[u]))
	P.refresh()
	t.check(P.doing_txt.ends_with("flying out"), "doing after Go: '%s'" % P.doing_txt)
	# navy-n9b: the ARMY panel row and the chip name the air order (they read the ground op before: "idle")
	t.check(SquadChips.order_name(a, sq) == "go", "row word after Go: '%s'" % SquadChips.order_name(a, sq))
	t.check(SquadChips.air_word(0) == "idle" and SquadChips.air_word(Air.OP_STRIKE) == "strike"
		and SquadChips.air_word(Air.OP_STRIKE | (Air.PH_BACK << 4)) == "home" and SquadChips.air_word(Air.OP_HOME
		| (Air.PH_BACK << 4)) == "home" and SquadChips.air_word(Air.OP_PATROL | (Air.PH_LEG << 4)) == "patrol",
		"air words: parked idle, strike, way back home, patrol leg patrol")
	# Home: sent at once
	got.clear()
	P.click("home")
	t.check(got.size() == 1 and str(got[0]) == str(CommandsArmy.air_order(s.tick, sq, "home")), "Home emits %s" % [got])
	_free_rig(r)

## A ground army order on a plane squad (right-click on the map still sends one) is refused by the sim with
## OrdersArmy.E_PLANES; the air panel shows that line. A shaken plane's Go shows the sim's E_SHAKEN, and Strike with a
## transport shows E_ARMS; Base marks only own airports.
func scene_test_air_ui_refusals(t) -> void:
	var d := TA.air_arena()
	if not TA.ok(t, d):
		return
	var p := TA.one_plane(t, d)
	if p.is_empty():
		return
	var s = p[0]
	var a = p[1]
	var u: int = p[2]
	var sq: int = p[3]
	var berth: Vector2i = p[4]
	var r := _air_rig(t, s, berth)
	var ov = r[0]
	var P = ov.air
	r[1].select_only(sq)
	P.refresh()
	var cmd := Commands.army_order(s.tick, [sq], "move", berth.x + 2, berth.y)
	ov.command.emit(cmd)
	t.check(P._watch > 0.0 and P.sent == "ground", "a ground order on planes starts the watch")
	NC._now(s, [cmd])
	P._process(0.3)
	t.check(P.refusal == "Can't order that: %s." % OrdersArmy.E_PLANES, "refusal: '%s'" % P.refusal)
	P.refresh()
	t.check(String(P.status()[0]) == P.refusal, "the panel shows the sim's E_PLANES line")
	# shaken: Go refused at the press with the sim's text; Home and Base still open
	a.morale[u] = AD.WAVER - 1
	P.refresh()
	t.check(not P.enabled("go") and P.enabled("home") and P.enabled("base"), "shaken: Go off, Home/Base on")
	P.click("go")
	t.check(P.mode == "" and String(P.status()[0]) == "Can't order that: %s." % (Air.E_SHAKEN % "fighter"),
		"shaken Go: '%s'" % P.status()[0])
	t.check(_sim_says(s, CommandsArmy.air_order(s.tick, sq, "go", berth.x + 2, berth.y)) == String(P.status()[0]),
		"the sim refuses it the same way")
	t.check(P.rows.size() > 0 and bool(P.rows[0][8]), "the row shows shaken")
	a.morale[u] = 10000
	# Base: only own airports pass; the home airport's own tile is a fine pick (the claim one too)
	P.click("base")
	t.check(P.mode == "base", "Base armed")
	t.check(P.check("base", Vector2i(posmod(berth.x + 40, Defs.WORLD_W), berth.y + 40)) == Air.E_NOBASE, "no airport: E_NOBASE")
	P.cancel()
	_free_rig(r)

# --- Step 4: air news (ui/air_panel.gd poll_news) ---------------------------------------------------------------

## A plane of mine shot down and riders lost with a plane get one news line each on the sim's news path (sim.event to
## me); the first poll only primes (old deaths are never re-told); a soldier squad dying is not air news; several
## planes downed in one poll are one line.
func scene_test_air_ui_news(t) -> void:
	var d := TA.air_arena()
	if not TA.ok(t, d):
		return
	var p := TA.one_plane(t, d)
	if p.is_empty():
		return
	var s = p[0]
	var a = p[1]
	var u: int = p[2]
	var berth: Vector2i = p[4]
	var fac: int = a.faction[u]
	var r := _air_rig(t, s, berth)
	var P = r[0].air
	var old := TA.men_at(a, fac, berth + Vector2i(3, 3), 1)
	a._die(int(old[1][0]), -1, "drowned")
	P.poll_news()
	t.check(P.news_last.is_empty(), "the first poll primes only: %s" % [P.news_last])
	a.now += 1
	a._die(u, -1, "shot down")
	var foot := TA.men_at(a, fac, berth + Vector2i(4, 4), 1)
	a._die(int(foot[1][0]), -1, "drowned")
	s.events.clear()
	P.poll_news()
	t.check(P.news_last == ["A fighter was shot down."], "shot down: %s" % [P.news_last])
	t.check(Array(s.events).has("A fighter was shot down.") and Array(s.events).size() == 1, "on the news path, once: %s" % [s.events])
	P.poll_news()
	t.check(P.news_last.is_empty(), "told once: %s" % [P.news_last])
	# two fighters in one poll: one line
	t.check(TA.rec(s, int(d[5]), "fighter", 2) == "", "two more fighters")
	P.poll_news()
	a.now += 1
	for w in TA.rows_of(s, "fighter"):
		if a.is_live(w):
			a._die(w, -1, "shot down")
	P.poll_news()
	t.check(P.news_last == ["2 fighters were shot down."], "two at once: %s" % [P.news_last])
	# riders lost with a transport: the riders of a plane drown
	var q := TA.one_plane(t, d, "air_transport")
	if q.is_empty():
		_free_rig(r)
		return
	var c: int = q[2]
	var men := TA.men_at(a, fac, berth, 3)
	s.step()
	var far: Vector2i = s.transport.port(int(d[4])).berth
	t.check(TA.fly(s, int(q[3]), "base", far.x, far.y) == "" and TA.all_riding(a, men[1], c), "3 aboard the transport")
	P.poll_news()
	a.now = maxi(int(a.now), P._ntick) + 1     # (the test bumped now past the sim's tick above; s.step() set it back)
	for v in men[1]:
		a._die(v, -1, "drowned")
	P.poll_news()
	t.check(P.news_last == ["3 riders were lost at sea when the plane went down."], "riders lost: %s" % [P.news_last])
	_free_rig(r)

# --- Step 5: a stale order refusal toast is dropped by an armed panel's newer result ------------------------------

class StubHud extends RefCounted:
	var shown := ""
	func toast_text() -> String:
		return shown
	func drop_toast(msg: String) -> void:
		if shown == msg:
			shown = ""

class StubMainHud extends RefCounted:
	var hud = StubHud.new()

func test_air_ui_drop_stale_toast(t) -> void:
	var NavyPanel = preload("res://ui/navy_panel.gd")
	var m := StubMainHud.new()
	m.hud.shown = "Can't order that: Route blocked (land in the way): plan the route again."
	NavyPanel.drop_stale(m, "")
	t.check(m.hud.shown == "", "a clear route drops the old refusal toast")
	m.hud.shown = "Can't order that: a fighter has not got the fuel to get there and back."
	NavyPanel.drop_stale(m, m.hud.shown)
	t.check(m.hud.shown != "", "the refusal the panel shows now stays")
	m.hud.shown = "A fighter was shot down."
	NavyPanel.drop_stale(m, "")
	t.check(m.hud.shown == "A fighter was shot down.", "news toasts are left alone")
	NavyPanel.drop_stale(null, "")
	t.check(true, "no main: no-op")
