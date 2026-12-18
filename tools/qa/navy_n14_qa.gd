extends SceneTree
## Lane navy-n14 (govqa rule): the N14 chain in the running game (main.tscn), the player's steps pressed as real keys
## and clicks pushed into the viewport; the sim alone judges.
##   sandbox  key / opens the console, "sandbox on" typed, Enter: the sim's tech holds the transport + navy + air
##            nodes (the unlock_all fix) and an airport / harbour place is no longer "locked".
##   build    (setup, the sim's own place_checked; not the Build menu) an airport, a power row (pole, 4 coal
##            generators), a vehicle factory and an arms factory, staffed (workers command).
##   arms     key 8 opens the Army screen; clicks on the Arms tab, ">" until Hull light, "-", Add: the sim's queue holds
##            the order; the same for Naval gun; the sim then crafts both (vehicle factory / arms factory).
##   recruit  Recruit tab: Patrol boat and Landing craft at the outpost dock (Cls_ / Port_ / Recruit). A fighter at
##            the airport the same way when the Planes row is in this build (navy-n9's d6ee3263), else BLOCKED and
##            the host's army_spawn (a WORLD command, as world_requests sends it) parks a fighter on the berth.
##   load     (setup: host army_spawn of 2 riflemen + an armored car beside the craft) a click on the ship chip,
##            key M, a click on Load troops: ship_board sent; the sim boards 6 of 12; nav.aboard == the sim.
##   unload   Unload, a click on a dry beach, Send: unload_at; the sim sails and lands every rider on dry land.
##   godot --path . --resolution 1280x720 --rendering-driver opengl3 -s tools/qa/navy_n14_qa.gd --no-title -- --out=shots --tag=1280x720
## Output: "N14QA ROW PASS|FAIL|BLOCKED|INFO | case | what | got", "N14QA SHOT", then
## "N14QA SUMMARY res=<tag> pass=N fail=M blocked=B errors=E shots=S". Exit 0 when fail == 0 and errors == 0.

const Defs = preload("res://sim/defs.gd")
const AD = preload("res://sim/army/army_defs.gd")
const B = preload("res://sim/army/barracks.gd")
const CA = preload("res://sim/army/commands_army.gd")
const Commands = preload("res://sim/commands.gd")
const Outposts = preload("res://sim/outposts.gd")
const WaterRoute = preload("res://sim/transport/water_route.gd")
const Industry = preload("res://sim/industry.gd")
const ArmsScr = preload("res://sim/army/arms.gd")
const OP = preload("res://tests/test_outposts_port.gd")
const NC = preload("res://tests/test_navy_cmds.gd")
const R = Defs.Res
const T = Defs.Terrain
const A = ArmsScr.Arms

const SEED := 727272
const SETTLE_S := 0.4
const EVT := "Can't order that: "
const LOCKED_BEFORE := ["seafaring", "shipbuilding_heavy", "aviation", "radar_aa", "motor_vehicles", "automatic_weapons"]
const CRAFT_BUDGET := 12000      # ticks the two factories get to make one of each part
const LAND_BUDGET := 2400        # ticks the landing craft gets to sail to the beach and land its riders

class Errs extends Logger:
	var count := 0
	func _log_error(_f: String, file: String, line: int, code: String, why: String, _e: bool, kind: int,
			_bt: Array[ScriptBacktrace]) -> void:
		if kind == ERROR_TYPE_ERROR or kind == ERROR_TYPE_SCRIPT:
			count += 1
			print("N14QA error: %s:%d: %s" % [file, line, why if why != "" else code])

var main
var s
var c
var h := Vector2i.ZERO
var idc := 0
var ob := 0
var air := 0
var vf := 0
var af := 0
var out := "shots"
var tag := "x"
var errs := Errs.new()
var counts := {"PASS": 0, "FAIL": 0, "BLOCKED": 0}
var nshot := 0
var sent: Array = []          # every command the Army screen / map overlay emitted (observed, never sent by this script)
var nav = null
var panel = null
var sq := -1
var boat := -1
var craft := -1
var berths_seen := ""      # navy-n13: the PortBerths line right after the port pick (recruit())
var riders: Array = []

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

# --- Plumbing (as tools/qa/navy_ui_qa.gd) -------------------------------------------------------------------------

func _frames(n: int) -> void:
	for i in n:
		await process_frame

func settle() -> void:
	await _frames(2)
	await create_timer(SETTLE_S).timeout
	await _frames(2)

## n sim ticks with the clock held in daylight (the factories' crews sleep at night), as tests/test_industry_arms.gd.
func steps(n: int) -> void:
	for i in n:
		if s.day_time > Defs.NIGHT_START - Defs.DUSK_CALL - 600:
			s.enqueue(Commands.cheat(s.tick, "time_set", ["day"]))
		s.step()

func row(v: String, where: String, what: String, got: String) -> void:
	if counts.has(v):
		counts[v] = int(counts[v]) + 1
	print("N14QA ROW %s | %s | %s | %s" % [v, where, what, got.replace("\n", " / ")])

func ok(where: String, what: String, cond: bool, got: String) -> bool:
	row("PASS" if cond else "FAIL", where, what, got)
	return cond

func shot(name: String) -> void:
	await _frames(3)
	var img: Image = root.get_texture().get_image()
	nshot += 1
	var p := out.path_join("n14_%02d_%s_%s.png" % [nshot, name, tag])
	img.save_png(p)
	print("N14QA SHOT %s %s" % [p, img.get_size()])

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

func key(k, uni: int = 0) -> void:
	for down in [true, false]:
		var e := InputEventKey.new()
		e.keycode = k
		e.physical_keycode = k
		e.unicode = uni
		e.pressed = down
		root.push_input(e)
		await process_frame

## Typed text, one real key event per character (the console's LineEdit takes the unicode).
func type_text(txt: String) -> void:
	for ch in txt:
		var u := ch.unicode_at(0)
		var k: int = KEY_SPACE if ch == " " else (KEY_A + (u - 97) if u >= 97 and u <= 122 else KEY_UNKNOWN)
		await key(k, u)

## A real click on the Navy panel's button `id` ("load", "unload", "send", ...).
func press_panel(id: String) -> String:
	if panel == null or not panel.is_visible_in_tree():
		return "panel hidden"
	var r: Rect2 = panel.hit_rect(id)
	if r.size == Vector2.ZERO:
		return "no %s button" % id
	await click_at(panel.get_global_transform_with_canvas() * r.get_center())
	await settle()
	return ""

func click_tile(t: Vector2i, btn := MOUSE_BUTTON_LEFT) -> void:
	await click_at(main.map_view.tile_to_screen(t), btn)
	await settle()

func utile(u: int) -> Vector2i:
	return Vector2i(s.army.x[u] >> 8, s.army.y[u] >> 8)

func kind_of(u: int) -> String:
	return String(AD.UNITS[int(s.army.kind[u])].id)

func units_of_kind(k: String) -> Array:
	var r: Array = []
	for u in s.army.n:
		if s.army.is_live(u) and kind_of(u) == k:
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

func _land(t: Vector2i) -> bool:
	return s.world.tile(t.x, t.y) != T.WATER and s.world.passable(t.x, t.y)

var _hooked := false

func open_army() -> bool:
	if main.army_screen == null or not main.army_screen.is_open():
		await key(KEY_1 + main.menus.slot_of("army"))
		await settle()
	if main.army_screen != null and not _hooked:
		_hooked = true
		main.army_screen.command.connect(func(cmd): sent.append(cmd))
	return main.army_screen != null and main.army_screen.is_open()

func press_named(name: String) -> bool:
	var b = _find(name)
	if b == null or b.disabled:
		return false
	var p = b.get_parent()
	while p != null and not (p is ScrollContainer):
		p = p.get_parent()
	if p != null:
		p.ensure_control_visible(b)
	await settle()
	await click(b)
	await settle()
	return true

# --- World --------------------------------------------------------------------------------------------------------

func build_world() -> bool:
	var d := OP.claim_docks(SEED)
	s = d[0]
	c = d[1]
	h = d[2]
	idc = int(d[6])
	ob = int(d[7])
	s.players[0].name = "Owen"
	if not ok("setup", "port arena: home dock, outpost dock", int(d[3]) != 0 and int(d[4]) != 0 and ob > 0,
			"ports %d / %d outpost %d" % [int(d[3]), int(d[4]), ob]):
		return false
	NC._navy_ready(c)              # naval_yards, 40 colonists, 20 of every arms item (the ship kits)
	NC._home_fuel(c, 40)
	Outposts.store_add(c, ob, R.FUEL, 60)
	row("INFO", "setup", "seed / home / outpost dock", "seed=%d home=%s dock C=%d outpost=%d" % [SEED, h, idc, ob])
	return true

# --- Cases --------------------------------------------------------------------------------------------------------

## The console: "/sandbox on" typed for real. The fix under test: unlock_all opens TRANSPORT_NODES + NAVY_NODES.
func case_sandbox() -> bool:
	var was: Array = []
	for id in LOCKED_BEFORE:
		if c.tech.unlocked(id):
			was.append(id)
	ok("sandbox", "the navy / air / factory nodes start locked", was.is_empty(), "unlocked already: %s" % [was])
	await key(KEY_SLASH, 47)
	await settle()
	ok("sandbox", "key / opens the console", main.console.edit.visible, "text='%s'" % main.console.edit.text)
	await type_text("sandbox on")
	await settle()
	ok("sandbox", "the console line reads /sandbox on", String(main.console.edit.text) == "/sandbox on", "'%s'" % main.console.edit.text)
	await key(KEY_ENTER)
	steps(2)
	var ev := ""
	for e in s.events:
		if String(e).begins_with("Sandbox on"):
			ev = String(e)
	await settle()
	if ev == "" and main.hud._toast_label != null and String(main.hud._toast_label.text).begins_with("Sandbox on"):
		ev = "toast: " + String(main.hud._toast_label.text)    # main drained the event into the on-screen toast first
	var still: Array = []
	for id in LOCKED_BEFORE + ["boatbuilding", "naval_yards"]:
		if not c.tech.unlocked(id):
			still.append(id)
	ok("sandbox", "the sim is in sandbox and every listed node is open", bool(c.sandbox) and still.is_empty() and ev != "",
		"sandbox=%s locked=%s event='%s'" % [c.sandbox, still, ev])
	var why: String = c.placement_error("airport", h.x + 20, h.y - 30)
	return ok("sandbox", "an airport place is no longer 'locked'", not why.begins_with("locked"), "placement_error='%s'" % why)

## Footprint (x, y, size) Chebyshev distance to tile p.
func _foot_dist(kind: String, x: int, y: int, p: Vector2i) -> int:
	var sz: Vector2i = Defs.bdef(kind).size
	var dx := maxi(0, maxi(x - p.x, p.x - (x + sz.x - 1)))
	var dy := maxi(0, maxi(y - p.y, p.y - (y + sz.y - 1)))
	return maxi(dx, dy)

## The sim's own placement (place_checked + debug_complete) at the free spot nearest `p` within `reach` of it.
func place_near(kind: String, p: Vector2i, reach: int) -> int:
	var cand: Array = []
	for dy in range(-reach - 4, reach + 2):
		for dx in range(-reach - 4, reach + 2):
			var t := Vector2i(posmod(p.x + dx, Defs.WORLD_W), p.y + dy)
			if _foot_dist(kind, t.x, t.y, p) <= reach:
				cand.append(t)
	cand.sort_custom(func(a, b): return a.distance_squared_to(p) < b.distance_squared_to(p))
	for t in cand:
		if c.placement_error(kind, t.x, t.y) == "":
			return OP._done(c, kind, t.x, t.y)
	return 0

## Room round pole tile t for both factories and a generator (placement_error only, nothing placed).
func _room(t: Vector2i) -> bool:
	for kind in ["vehicle_factory", "arms_factory", "coal_generator"]:
		var any := false
		for dy in range(-Defs.POLE_REACH - 4, Defs.POLE_REACH + 2):
			for dx in range(-Defs.POLE_REACH - 4, Defs.POLE_REACH + 2):
				if not any and _foot_dist(kind, t.x + dx, t.y + dy, t) <= Defs.POLE_REACH \
						and c.placement_error(kind, posmod(t.x + dx, Defs.WORLD_W), t.y + dy) == "":
					any = true
		if not any:
			return false
	return true

func case_build() -> bool:
	air = OP._done(c, "airport", h.x + 20, h.y - 30)
	ok("build", "an airport (sim placement)", air > 0 and s.transport.port_of_building(air) > 0,
		"bid=%d port=%d" % [air, s.transport.port_of_building(air) if air > 0 else 0])
	var pole := 0
	var pp := Vector2i(-1, -1)
	var why0 := ""
	for r in range(0, 30, 2):
		for dy in range(-r, r + 1, 2):
			for dx in [24 + r, 24 - r]:
				var t := Vector2i(posmod(h.x + dx, Defs.WORLD_W), h.y + dy)
				if pole != 0:
					continue
				var why: String = c.placement_error("power_pole", t.x, t.y)
				if why == "" and _room(t):
					pp = t
					pole = OP._done(c, "power_pole", pp.x, pp.y)
				elif why0 == "":
					why0 = why if why != "" else "no room for the factories"
	if pole == 0:
		row("INFO", "build", "first power_pole refusal", why0)
	var reach: int = Defs.POLE_REACH
	vf = place_near("vehicle_factory", pp, reach) if pole > 0 else 0
	af = place_near("arms_factory", pp, reach) if pole > 0 else 0
	var gens: Array = []
	for i in 4:
		var g := place_near("coal_generator", pp, reach) if pole > 0 else 0
		if g > 0:
			gens.append(g)
	row("INFO", "build", "pole / vehicle factory / arms factory / generators", "pole %d at %s, vf %d, af %d, gens %s" % [pole, pp, vf, af, gens])
	if not ok("build", "pole, both factories and 4 generators placed", pole > 0 and vf > 0 and af > 0 and gens.size() == 4,
			"vf=%d af=%d gens=%d" % [vf, af, gens.size()]):
		return false
	for id in gens:
		s.enqueue(Commands.set_workers(s.tick, int(id), 1))
	s.enqueue(Commands.set_workers(s.tick, vf, 4))
	s.enqueue(Commands.set_workers(s.tick, af, 4))
	steps(1)
	return true

func _status(id: int) -> String:
	var b = c.building(id)
	if b == null:
		return "gone"
	var extra: Array = []
	for k in b.keys():
		if not (String(k) in ["kind", "workers", "pw", "id", "x", "y"]):
			extra.append("%s=%s" % [k, str(b[k]).left(60)])
	return "%s workers=%d pw=%d status='%s' %s" % [b.kind, int(b.workers), int(b.get("pw", 0)), c.building_status(b), " ".join(extra)]

## Arms tab: ">" until `item`, "-" once (10 -> 5), Add. The sim's queue then holds the row.
func order(item: int) -> bool:
	var scr = main.army_screen
	var title: String = String(Industry.ARMS_NAMES[item]).capitalize()
	var n := 0
	while int(scr._ord_item) != item and n < 40:
		var nx := await press_named("ItemNext")
		if not nx:
			break
		n += 1
	var il = _find("ItemName")
	ok("arms", "'>' reaches %s; the label reads it" % title, int(scr._ord_item) == item and il != null and String(il.text) == title,
		"item=%d clicks=%d label='%s'" % [scr._ord_item, n, il.text if il != null else "-"])
	var tries := 0
	while int(scr._ord_n) != 5 and tries < 110:    # the count stays from the last order: '-' / '+' in steps of 5
		tries += 1
		if not await press_named("OrdMinus" if int(scr._ord_n) > 5 else "OrdPlus"):
			break
	var cl = _find("OrdCount")
	ok("arms", "'-' / '+' set the count to 5", int(scr._ord_n) == 5 and cl != null and String(cl.text).contains("5"),
		"n=%d label='%s'" % [scr._ord_n, cl.text if cl != null else "-"])
	var q0: int = c.arms.queue_size()
	var n0 := sent.size()
	var pressed := await press_named("AddOrderGo")
	var cmd: Dictionary = sent[-1] if sent.size() > n0 else {}
	steps(2)
	await settle()
	var r: PackedInt32Array = c.arms.queue_row(c.arms.queue_size() - 1)
	return ok("arms", "Add sends arms_order and the sim queues %s x5" % title, pressed and c.arms.queue_size() == q0 + 1
		and r.size() >= 2 and int(r[0]) == item and int(r[1]) == 5, "sent=%s queue %d -> %d last=%s" % [cmd, q0, c.arms.queue_size(), r])

func case_arms() -> void:
	var op := await open_army()
	if not ok("arms", "key %d opens the Army screen" % (main.menus.slot_of("army") + 1), op, ""):
		return
	var tb := await press_named("Tab_Arms")
	if not ok("arms", "a click on the Arms tab shows New order", tb and _find("AddOrder") != null, "tab=%s" % tb):
		return
	var h0: int = c.arms.total(A.HULL_LIGHT)
	var g0: int = c.arms.total(A.NAVAL_GUN)
	var o1 := await order(A.HULL_LIGHT)
	var o2 := await order(A.NAVAL_GUN)
	await shot("arms_orders")
	if not (o1 and o2):
		return
	var t := 0
	while t < CRAFT_BUDGET and (c.arms.total(A.HULL_LIGHT) <= h0 or c.arms.total(A.NAVAL_GUN) <= g0):
		steps(300)
		t += 300
	row("INFO", "arms", "after %d ticks" % t, "%s | %s" % [_status(vf), _status(af)])
	ok("arms", "the vehicle factory crafted a Hull light", c.arms.total(A.HULL_LIGHT) > h0,
		"hulls %d -> %d" % [h0, c.arms.total(A.HULL_LIGHT)])
	ok("arms", "the arms factory crafted a Naval gun", c.arms.total(A.NAVAL_GUN) > g0,
		"guns %d -> %d" % [g0, c.arms.total(A.NAVAL_GUN)])
	await settle()
	await shot("arms_made")
	await case_air_parts()

## navy-n13: the fighter's air parts through the real Arms tab. Remove the rest of the Light Hulls row (its
## "Remove" button) so the vehicle factory turns to the air rows, then order Airframes + Aero Engines x5 and
## wait for one of each.
func case_air_parts() -> void:
	var hi := -1
	for i in c.arms.queue_size():
		if hi < 0 and int(c.arms.queue_row(i)[0]) == A.HULL_LIGHT:
			hi = i
	if hi >= 0:
		var q0: int = c.arms.queue_size()
		var rm := await press_named("Remove_%d" % hi)
		steps(2)
		await settle()
		var left := false
		for i in c.arms.queue_size():
			left = left or int(c.arms.queue_row(i)[0]) == A.HULL_LIGHT
		ok("arms", "a click on Remove drops the rest of the Light Hulls row", rm and not left and c.arms.queue_size() == q0 - 1,
			"pressed=%s queue %d -> %d hull row left=%s" % [rm, q0, c.arms.queue_size(), left])
	var a0: int = c.arms.total(A.AIRFRAME)
	var e0: int = c.arms.total(A.AERO_ENGINE)
	var o1 := await order(A.AIRFRAME)
	var o2 := await order(A.AERO_ENGINE)
	if not (o1 and o2):
		return
	var t := 0
	while t < CRAFT_BUDGET and (c.arms.total(A.AIRFRAME) <= a0 or c.arms.total(A.AERO_ENGINE) <= e0):
		steps(300)
		t += 300
	row("INFO", "arms", "air parts after %d ticks" % t, _status(vf))
	ok("arms", "the vehicle factory crafted an Airframe", c.arms.total(A.AIRFRAME) > a0,
		"airframes %d -> %d" % [a0, c.arms.total(A.AIRFRAME)])
	ok("arms", "the vehicle factory crafted an Aero engine", c.arms.total(A.AERO_ENGINE) > e0,
		"aero engines %d -> %d" % [e0, c.arms.total(A.AERO_ENGINE)])
	await settle()
	await shot("air_parts_made")

## Recruit tab: class `cls`, port button `bid`, Recruit. Returns the new unit (-1 when refused or missing).
func recruit(cls: String, bid: int, what: String) -> int:
	var before: Array = units_of_kind(cls)
	berths_seen = ""
	var op := await open_army()
	if not op:
		return -1
	await press_named("Tab_Recruit")
	var cb := await press_named("Cls_" + cls)
	if not cb:
		return -2              # the row is not in this build (or shut)
	var scr = main.army_screen
	ok("recruit", "a click on the %s row picks it" % cls, String(B.CLASSES[scr._cls].id) == cls, "picked %s" % B.CLASSES[scr._cls].id)
	var pb := await press_named("Port_%d" % bid)
	ok("recruit", "a click picks the %s" % what, pb and int(scr._port) == bid, "port bid %d (want %d)" % [scr._port, bid])
	var bl = _find("PortBerths")
	berths_seen = String(bl.text) if bl != null else ""
	s.events.clear()
	var go := await press_named("Recruit")
	if not ok("recruit", "Recruit open and clicked", go, "why='%s'" %
			[String(_find("PortWhy").text) if _find("PortWhy") != null else ""]):
		return -1
	steps(3)
	await settle()
	var nu := -1
	for u in units_of_kind(cls):
		if not before.has(u):
			nu = int(u)
	var rv := ""
	for e in s.events:
		if String(e).begins_with("Can't recruit"):
			rv = String(e)
	ok("recruit", "the sim made one %s (no refusal)" % cls, nu >= 0 and rv == "", "new=%d refusal='%s'" % [nu, rv])
	return nu

func case_recruit() -> void:
	boat = await recruit("patrol_boat", idc, "outpost dock")
	craft = await recruit("landing_craft", idc, "outpost dock")
	if boat >= 0:
		await shot("ships_recruited")
	var pid: int = s.transport.port_of_building(air)
	var pt: Dictionary = s.transport.port(pid)
	var nb := int(pt.get("berths", 0))
	var tk0: int = s.transport.berths_taken(s, pid)
	var a0: int = c.arms.total(A.AIRFRAME)
	var e0: int = c.arms.total(A.AERO_ENGINE)
	var f := await recruit("fighter", air, "airport")
	if ok("recruit", "the Recruit tab has the fighter row (Planes)", f != -2, "row Cls_fighter %s" % ("found" if f != -2 else "missing")):
		ok("recruit", "before: the Berths line reads the sim (%d of %d)" % [tk0, nb],
			berths_seen == "Berths: %d of %d taken." % [tk0, nb], "line='%s' sim taken=%d berths=%d" % [berths_seen, tk0, nb])
	if f >= 0:
		await _fighter_checks(f, pid, pt, nb, tk0, a0, e0)
	await key(KEY_ESCAPE)
	await settle()
	ok("recruit", "Esc closes the Army screen", not main.army_screen.is_open(), "open=%s" % main.army_screen.is_open())

## navy-n13: the recruited fighter against the sim and the Recruit tab's Berths line.
func _fighter_checks(f: int, pid: int, pt: Dictionary, nb: int, tk0: int, a0: int, e0: int) -> void:
	ok("recruit", "the fighter is based at that airport and parked on its berth",
		int(s.army.base[f]) == pid and str(utile(f)) == str(pt.get("berth", "")) and (int(s.army.flags[f]) & AD.F_AIRBORNE) == 0,
		"base=%d (want %d) at %s berth %s" % [int(s.army.base[f]), pid, utile(f), pt.get("berth", "-")])
	ok("recruit", "the recruit took one Airframe and one Aero engine from the armoury",
		c.arms.total(A.AIRFRAME) == a0 - 1 and c.arms.total(A.AERO_ENGINE) == e0 - 1,
		"airframes %d -> %d, aero engines %d -> %d" % [a0, c.arms.total(A.AIRFRAME), e0, c.arms.total(A.AERO_ENGINE)])
	var tk1: int = s.transport.berths_taken(s, pid)
	ok("recruit", "the sim's berth count went up by one", tk1 == tk0 + 1, "taken %d -> %d" % [tk0, tk1])
	await press_named("Port_%d" % air)
	await settle()
	var bl = _find("PortBerths")
	var txt := String(bl.text) if bl != null else ""
	ok("recruit", "after: the Berths line reads the sim (%d of %d)" % [tk1, nb], txt == "Berths: %d of %d taken." % [tk1, nb],
		"line='%s' sim taken=%d" % [txt, tk1])
	await shot("fighter_recruited")

## Setup: 2 riflemen and an armored car on dry land within Ships.BOARD_R of the landing craft (host army_spawn).
func case_troops() -> bool:
	if craft < 0:
		return ok("load", "a landing craft", false, "none recruited")
	var ct := utile(craft)
	var spots: Array = []
	for dy in range(-2, 3):
		for dx in range(-2, 3):
			var t := Vector2i(posmod(ct.x + dx, Defs.WORLD_W), ct.y + dy)
			if _land(t):
				spots.append(t)
	var foot := Vector2i(-1, -1)
	for t in spots:
		if foot.x < 0 and spots.has(Vector2i(posmod(t.x + 1, Defs.WORLD_W), t.y)):
			foot = t
	var car := Vector2i(-1, -1)
	for t in spots:
		if car.x < 0 and t != foot and t != Vector2i(posmod(foot.x + 1, Defs.WORLD_W), foot.y):
			car = t
	row("INFO", "load", "craft tile / rifle spot / car spot", "%s / %s / %s (land tiles %d)" % [ct, foot, car, spots.size()])
	if not ok("load", "dry land beside the craft", foot.x >= 0 and car.x >= 0, ""):
		return false
	var b0: Array = units_of_kind("rifleman") + units_of_kind("armored_car")
	s.enqueue(CA.army_spawn(s.tick, "rifleman", AD.Faction.PLAYER, foot.x, foot.y, 2, -2))
	s.enqueue(CA.army_spawn(s.tick, "armored_car", AD.Faction.PLAYER, car.x, car.y, 1, -2))
	steps(2)
	riders.clear()
	for u in units_of_kind("rifleman") + units_of_kind("armored_car"):
		if not b0.has(u):
			riders.append(int(u))
	return ok("load", "2 riflemen + 1 armored car beside the craft", riders.size() == 3, "riders=%s" % [riders])

func case_select() -> bool:
	sq = int(s.army.squad[craft])
	var chips = main.squad_chips
	await settle()    # the chip row refreshes on a timer: let it take in the spawned squads and re-lay out first
	await settle()
	var ci: int = chips._ids.find(sq)
	if not ok("select", "a chip for the landing craft's squad", ci >= 0 and chips._chips[ci].visible, "ids=%s sq=%d" % [chips._ids, sq]):
		return false
	await click(chips._chips[ci])
	await settle()
	ok("select", "a click on the chip selects the squad", chips.selected.has(sq), "selected=%s ids=%s" % [chips.selected, chips._ids])
	await key(KEY_M)
	await settle()
	if not ok("select", "key M opens the map", main.map_view.visible, "map visible=%s" % main.map_view.visible):
		return false
	var ct := utile(craft)
	main.map_view.center_on(ct.x + 0.5, ct.y + 0.5)    # framing only
	var mid: Vector2 = root.get_visible_rect().size * 0.5
	await _wheel(mid, true)
	await _wheel(mid, true)
	await _wheel(mid, true)
	await settle()
	nav = main.army_overlay.navy
	panel = nav.panel
	return ok("select", "the Navy panel shows with Load troops", panel.is_visible_in_tree() and nav.ship_squad() == sq and panel.hit_rect("load").size.x > 0.0,
		"visible=%s ship_squad=%d load=%s" % [panel.is_visible_in_tree(), nav.ship_squad(), panel.hit_rect("load")])

## navy-n13: the squad-chip row against the Navy panel. Every visible chip / action button sits inside the
## viewport and clear of the Navy panel, and every squad has its chip on screen; at this size, then at the phone
## sizes 393x852 and 320x568 (reached through 1024x600, ui scale 1, as tools/qa/topbar_fit_qa.gd does), then back.
func case_chip_fit() -> void:
	await _chips_clear("%dx%d" % [root.size.x, root.size.y])
	await shot("chips_navy")
	var was: Vector2i = root.size
	await _resize(Vector2i(1024, 600))
	for sz in [Vector2i(393, 852), Vector2i(320, 568)]:
		await _resize(sz)
		var ct := utile(craft)
		main.map_view.center_on(ct.x + 0.5, ct.y + 0.5)    # framing only
		await settle()
		ok("chips", "the Navy panel still shows at %dx%d" % [sz.x, sz.y], panel.is_visible_in_tree(), "visible=%s" % panel.is_visible_in_tree())
		await _chips_clear("%dx%d" % [sz.x, sz.y])
		await shot("chips_navy_%dx%d" % [sz.x, sz.y])
	await _resize(was)
	var ct2 := utile(craft)
	main.map_view.center_on(ct2.x + 0.5, ct2.y + 0.5)
	await settle()
	ok("chips", "back at %dx%d the Navy panel shows with Load troops" % [was.x, was.y],
		panel.is_visible_in_tree() and panel.hit_rect("load").size.x > 0.0, "load=%s" % panel.hit_rect("load"))

func _resize(sz: Vector2i) -> void:
	DisplayServer.window_set_size(sz)
	if DisplayServer.get_name() != "headless":
		DisplayServer.window_set_position(Vector2i.ZERO)
	root.size = sz
	await _frames(4)
	await settle()
	await settle()      # the chip row re-lays out on a timer

func _chips_clear(at: String) -> void:
	var chips = main.squad_chips
	var vp := Rect2(Vector2.ZERO, root.get_visible_rect().size).grow(0.5)
	var pr: Rect2 = panel.get_global_rect() if panel.is_visible_in_tree() else Rect2()
	var hits: Array = []
	var outs: Array = []
	var shown := 0
	var btns: Array = []
	btns.append_array(chips._chips)
	btns.append_array(chips._acts)
	for b in btns:
		if b == null or not b.is_visible_in_tree():
			continue
		var r: Rect2 = b.get_global_rect()
		if chips._chips.has(b):
			shown += 1
		if pr.size.x > 0.0 and r.intersects(pr):
			hits.append("%s %s" % [b.text, r])
		if not vp.encloses(r):
			outs.append("%s %s" % [b.text, r])
	ok("chips", "%d squad chips all on screen at %s" % [chips._ids.size(), at], shown == chips._ids.size() and shown > 0,
		"shown=%d ids=%s" % [shown, chips._ids])
	ok("chips", "no chip or action button over the Navy panel at %s" % at, hits.is_empty(), "panel=%s hits=%s" % [pr, hits])
	ok("chips", "every chip and action button inside the window at %s" % at, outs.is_empty(), "vp=%s out=%s" % [vp, outs])

func case_load() -> void:
	var cap: int = int(AD.UNITS[int(s.army.kind[craft])].get("carry", 0))
	ok("load", "before: Aboard 0 of %d (nav == sim)" % cap, nav.aboard(sq) == Vector2i(s.army.held_places(craft), cap) and s.army.held_places(craft) == 0,
		"nav=%s sim held=%d" % [nav.aboard(sq), s.army.held_places(craft)])
	await shot("load_before")
	var n0 := sent.size()
	var e := await press_panel("load")
	var cmd: Dictionary = sent[-1] if sent.size() > n0 else {}
	ok("load", "a click on Load troops sends ship_board for the squad", e == "" and String(cmd.get("type", "")) == "ship_board"
		and int(cmd.get("sq", -1)) == sq, "err='%s' sent=%s" % [e, cmd])
	s.events.clear()
	steps(3)
	await settle()
	var aboard := 0
	for u in riders:
		if s.army.ships.riding.has(u):
			aboard += 1
	var held: int = s.army.held_places(craft)
	ok("load", "the sim boarded both riflemen and the car: 6 of %d places" % cap, aboard == 3 and held == 6 and order_event() == "",
		"aboard %d/3 held=%d refusal='%s'" % [aboard, held, order_event()])
	ok("load", "the panel's Aboard line reads the sim (%d of %d)" % [held, cap], nav.aboard(sq) == Vector2i(held, cap), "nav=%s" % nav.aboard(sq))
	ok("load", "the drawn text is 'Aboard: %d of %d' and ends inside the panel" % [held, cap],
		panel.aboard_drawn == "Aboard: %d of %d" % [held, cap] and panel.aboard_end_x <= panel.size.x - 2.0 * panel._k,
		"drawn='%s' end=%.0f panel w=%.0f" % [panel.aboard_drawn, panel.aboard_end_x, panel.size.x])
	await shot("load_aboard")

## A dry beach reachable in one leg (the route view's own preview), 3+ tiles from the craft, nearest first.
func find_beach() -> Vector2i:
	var ct := utile(craft)
	var cand: Array = []
	for dy in range(-8, 9):
		for dx in range(-8, 9):
			cand.append(Vector2i(ct.x + dx, ct.y + dy))
	cand.sort_custom(func(a, b): return a.distance_squared_to(ct) < b.distance_squared_to(ct))
	nav.start("unload")
	var best := Vector2i(-1, -1)
	for t in cand:
		if not nav.beach_ok(t):
			continue
		nav.beach = t
		nav.recalc()
		if nav.code == WaterRoute.R_NONE and not nav.planned and t.distance_to(ct) >= 3.0:
			best = t
			break
	nav.cancel()
	return best

func case_unload() -> void:
	var bt := find_beach()
	row("INFO", "unload", "craft tile / beach", "%s -> %s" % [utile(craft), bt])
	if not ok("unload", "a reachable dry beach", bt.x >= 0, "%s" % bt):
		return
	var e := await press_panel("unload")
	if not ok("unload", "a click on Unload arms it", e == "" and nav.mode == "unload", "err='%s'" % e):
		return
	await click_tile(bt)
	ok("unload", "the beach click is taken, route clear", nav.beach == bt and nav.code == WaterRoute.R_NONE and panel.enabled("send"),
		"beach=%s code=%d why='%s'" % [nav.beach, nav.code, nav.why])
	await shot("unload_beach")
	var n0 := sent.size()
	await press_panel("send")
	var cmd: Dictionary = sent[-1] if sent.size() > n0 else {}
	ok("unload", "Send emits unload_at at the beach", String(cmd.get("type", "")) == "unload_at" and int(cmd.get("x", -1)) == bt.x
		and int(cmd.get("y", -1)) == bt.y, "sent=%s" % [cmd])
	s.events.clear()
	var t := 0
	var still := riders.size()
	while t < LAND_BUDGET and still > 0:
		steps(30)
		t += 30
		still = 0
		for u in riders:
			if s.army.ships.riding.has(u):
				still += 1
	var bad: Array = []
	for u in riders:
		var ut := utile(u)
		if not s.army.is_live(u) or s.army.ships.riding.has(u) or s.world.tile(ut.x, ut.y) == T.WATER or s.army.state[u] == AD.St.GARRISON \
				or absi(Defs.wrap_dx(ut.x, bt.x)) > 2 or absi(ut.y - bt.y) > 2:
			bad.append("%s@%s" % [kind_of(u), ut])
	ok("unload", "every rider landed on dry ground by the beach (%d ticks)" % t, still == 0 and bad.is_empty() and order_event() == "",
		"aboard=%d off=%s refusal='%s' held=%d" % [still, bad, order_event(), s.army.held_places(craft)])
	main.map_view.center_on(bt.x + 0.5, bt.y + 0.5)    # framing only
	await settle()
	await shot("landed")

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
	var sb := await case_sandbox()
	if sb and case_build():
		await case_arms()
	await case_recruit()
	var tr := case_troops()
	var se := false
	if tr:
		se = await case_select()
	if se:
		await case_chip_fit()
		await case_load()
		await case_unload()
	_finish()

func _finish() -> void:
	print("N14QA SUMMARY res=%s pass=%d fail=%d blocked=%d errors=%d shots=%d" % [tag, counts.PASS, counts.FAIL, counts.BLOCKED, errs.count, nshot])
	quit(0 if counts.FAIL == 0 and errs.count == 0 else 1)
