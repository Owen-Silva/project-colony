extends SceneTree
## Lane navy-n9 (govqa rule): the air UI driven through the REAL controls in the running game (main.tscn).
## Every action below is a real key press or a real mouse click pushed into the viewport; the sim alone judges.
##   recruit   key 8 opens the Army screen; clicks on the Recruit tab, a plane in the Planes section, the home airport
##             in the airport picker and Recruit (a fighter, a bomber, an air transport); the sim's new planes are
##             checked. Then the airport is full: the berths line reads 3 of 3, the refusal is the sim's own text,
##             Recruit is greyed and a click on it makes nothing.
##   select    a real click on the wing's chip; key M opens the map; the AIR panel shows each plane with the sim's hp,
##             fuel, bingo point, ammo and morale, where it is based and what it is doing.
##   ground    a click on the ARMY panel's Move tool arms nothing for a plane squad; a right-click on the map (a ground
##             move order) is refused by the sim with OrdersArmy.E_PLANES and the AIR panel shows that line; no toast
##             sits on the map panels.
##   go        Go arms the range ring; a click past the fuel range is refused with the sim's own text (sends nothing);
##             right-click and Esc drop it; a click in range sends the air order the sim takes.
##   strike / scout / patrol   the button, a map click: the sim flies that order.
##   home      a click on Home sends at once: the sim turns the wing home.
##   base      Base, a hover off any airport (the sim's E_NOBASE), a click on the claim airport: the sim re-bases
##             the wing there and the panel's Based line follows.
## Shots (air_NN_<name>_<tag>.png) for every panel state.
##   godot --path . --resolution 1280x720 --rendering-driver opengl3 -s tools/qa/airqa.gd --no-title -- --out=shots --tag=1280x720
## Output: "AIRQA ROW PASS|FAIL|INFO | case | what | got", "AIRQA SHOT", then
## "AIRQA SUMMARY res=<tag> pass=N fail=M errors=E shots=S". Exit 0 when fail == 0 and errors == 0.

const Defs = preload("res://sim/defs.gd")
const AD = preload("res://sim/army/army_defs.gd")
const B = preload("res://sim/army/barracks.gd")
const Air = preload("res://sim/army/air.gd")
const Outposts = preload("res://sim/outposts.gd")
const Vessel = preload("res://sim/transport/vessel.gd")
const Vehicles = preload("res://sim/army/vehicles.gd")
const OrdersArmy = preload("res://sim/army/orders_army.gd")
const CommandsArmy = preload("res://sim/army/commands_army.gd")
const TA = preload("res://tests/test_air.gd")
const Supply = preload("res://sim/army/supply.gd")
const R = Defs.Res

const SEED := 727272
const SETTLE_S := 0.4
const EVT := "Can't order that: "
const OPS := {"go": Air.OP_GO, "strike": Air.OP_STRIKE, "scout": Air.OP_SCOUT, "patrol": Air.OP_PATROL,
	"home": Air.OP_HOME}

class Errs extends Logger:
	var count := 0
	func _log_error(_f: String, file: String, line: int, code: String, why: String, _e: bool, kind: int,
			_bt: Array[ScriptBacktrace]) -> void:
		if kind == ERROR_TYPE_ERROR or kind == ERROR_TYPE_SCRIPT:
			count += 1
			print("AIRQA error: %s:%d: %s" % [file, line, why if why != "" else code])

var main
var s
var c
var h := Vector2i.ZERO
var ph := 0          # home airport port id
var pc := 0          # claim (outpost) airport port id
var idh := 0         # home airport building id
var idc := 0
var ob := 0
var out := "shots"
var tag := "x"
var errs := Errs.new()
var counts := {"PASS": 0, "FAIL": 0}
var nshot := 0
var sent: Array = []          # every command the map overlay emitted (observed, never sent by this script)
var ov = null
var air = null
var sq := -1
var planes: Array = []        # the recruited rows: fighter, bomber, air transport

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
	print("AIRQA ROW %s | %s | %s | %s" % [v, where, what, got.replace("\n", " / ")])

func ok(where: String, what: String, cond: bool, got: String) -> bool:
	row("PASS" if cond else "FAIL", where, what, got)
	return cond

func shot(name: String) -> void:
	await _frames(3)
	var img: Image = root.get_texture().get_image()
	nshot += 1
	var p := out.path_join("air_%02d_%s_%s.png" % [nshot, name, tag])
	img.save_png(p)
	print("AIRQA SHOT %s %s" % [p, img.get_size()])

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

## A real click on the AIR panel's button `id` (go, strike, scout, patrol, home, base, cancel).
func press_air(id: String) -> String:
	if air == null or not air.is_visible_in_tree():
		return "air panel hidden"
	var r: Rect2 = air.hit_rect(id)
	if r.size == Vector2.ZERO:
		return "no %s button" % id
	await click_at(air.get_global_transform_with_canvas() * r.get_center())
	await settle()
	return ""

## Framing only (the camera, not an order): the map centred on tile t, so a click on t lands clear of the panels.
func frame(t: Vector2i) -> void:
	main.map_view.center_on(t.x + 0.5, t.y + 0.5)
	await settle()

## A real mouse move then a real click on the map tile t.
func click_tile(t: Vector2i, btn := MOUSE_BUTTON_LEFT) -> void:
	var at: Vector2 = main.map_view.tile_to_screen(t)
	await _mouse_move(at)
	await settle()
	await click_at(at, btn)
	await settle()

func hover_tile(t: Vector2i) -> void:
	await _mouse_move(main.map_view.tile_to_screen(t))
	await settle()

func kind_of(u: int) -> String:
	return String(AD.UNITS[int(s.army.kind[u])].id)

func rows_of(k: String) -> Array:
	return TA.rows_of(s, k)

func order_event() -> String:
	var ev := ""
	for e in s.events:
		if String(e).begins_with(EVT):
			ev = String(e)
	return ev

## The sim's own answer to `cmd` (the oracle, as navyqa's refused route): "" = taken, else its "Can't order that" line.
## Only ever used on an order the panel refused, so the sim changes nothing.
func sim_says(cmd: Dictionary) -> String:
	s.events.clear()
	var cm := cmd.duplicate(true)
	cm["tick"] = s.tick
	s.enqueue(cm)
	steps(1)
	return order_event()

func _find(name: String):
	var scr = main.army_screen
	return scr.root.find_child(name, true, false) if scr != null and scr.root != null else null

func berth(pid: int) -> Vector2i:
	return s.transport.port(pid).get("berth", Vector2i(-1, -1))

## The wing's lead: the first member Air.order flies (the panel's row 0).
func lead() -> int:
	var m: PackedInt32Array = air.members(s.army, sq)
	return int(m[0]) if m.size() > 0 else -1

## No toast sits on a map panel (ARMY / AIR / Navy) or on the hotbar.
func toast_clear(where: String) -> void:
	var hd = main.hud
	var tb: Control = hd.toast_box
	var hit := ""
	if tb.is_visible_in_tree():
		for r: Rect2 in hd.map_panel_rects():
			if tb.get_global_rect().intersects(r):
				hit += " %s" % r
		var bot: Rect2 = hd._colony_hud.bottom_rect() if hd._colony_hud != null else Rect2()
		if bot.has_area() and tb.get_global_rect().intersects(bot):
			hit += " hotbar %s" % bot
	ok(where, "no toast over the ARMY / AIR panels or the hotbar", hit == "", "toast %s '%s' over%s" % [tb.get_global_rect(),
		hd.toast_text(), hit])
	var lb: Label = hd._toast_label
	if tb.is_visible_in_tree() and lb.is_visible_in_tree():
		ok(where, "the toast's box holds all its lines", lb.get_visible_line_count() >= lb.get_line_count()
			and tb.get_global_rect().encloses(lb.get_global_rect()), "lines %d/%d label %s box %s" % [
			lb.get_visible_line_count(), lb.get_line_count(), lb.get_global_rect(), tb.get_global_rect()])

# --- World --------------------------------------------------------------------------------------------------------

func build_world() -> bool:
	var d := TA.air_arena(SEED)
	s = d[0]
	c = d[1]
	h = d[2]
	ph = int(d[3])
	pc = int(d[4])
	idh = int(d[5])
	idc = int(d[6])
	ob = int(d[7])
	s.players[0].name = "Owen"
	if not ok("setup", "air arena: home airport, claim airport", ph != 0 and pc != 0 and ob > 0,
			"ports %d / %d outpost %d" % [ph, pc, ob]):
		return false
	Outposts.store_add(c, ob, R.FUEL, 60)
	row("INFO", "setup", "seed / home / airports", "seed=%d home=%s home airport bid %d port %d berth %s, claim bid %d port %d berth %s"
		% [SEED, h, idh, ph, berth(ph), idc, pc, berth(pc)])
	return true

# --- Cases --------------------------------------------------------------------------------------------------------

func open_recruit() -> bool:
	if main.army_screen == null or not main.army_screen.is_open():
		await key(KEY_1 + main.menus.slot_of("army"))
		await settle()
	var scr = main.army_screen
	if not ok("recruit", "key %d opens the Army screen" % (main.menus.slot_of("army") + 1), scr != null and scr.is_open(),
			"army_screen=%s" % scr):
		return false
	var tab = _find("Tab_Recruit")
	if tab != null:
		await click(tab)
		await settle()
	return true

## Planes section: a click on plane class `cls`, then on the home airport. Returns false when a control is missing.
func pick_plane(cls: String) -> bool:
	var scr = main.army_screen
	var cb = _find("Cls_" + cls)
	if not ok("recruit", "Planes section lists %s" % cls, cb != null and _find("Planes") != null and not cb.disabled,
			"row=%s disabled=%s" % [cb, cb.disabled if cb != null else "-"]):
		return false
	scr.scroll.ensure_control_visible(cb)
	await settle()
	await click(cb)
	await settle()
	ok("recruit", "a click on the %s row picks it" % cls, String(B.CLASSES[scr._cls].id) == cls, "picked %s" % B.CLASSES[scr._cls].id)
	var pb = _find("Port_%d" % idh)
	if not ok("recruit", "the airport picker lists the home airport", pb != null and _find("Port_%d" % idc) != null,
			"Port_%d / Port_%d" % [idh, idc]):
		return false
	scr.scroll.ensure_control_visible(pb)
	await settle()
	await click(pb)
	await settle()
	ok("recruit", "a click picks the home airport", int(scr._port) == idh, "port bid %d (want %d)" % [scr._port, idh])
	return true

func berth_line() -> String:
	var bl = _find("PortBerths")
	return String(bl.text) if bl != null else "-"

func recruit(cls: String, shots: bool) -> int:
	if not await pick_plane(cls):
		return -1
	var cap := int(s.transport.ports[ph].berths)
	var taken := Air.based_at(s.army, ph)
	ok("recruit", "the berths line == the sim's planes based there", berth_line() == "Berths: %d of %d taken." % [taken, cap],
		"'%s' (sim %d of %d)" % [berth_line(), taken, cap])
	var fl = _find("PortFuel")
	var need: int = int(main.army_screen._n) * B.fuel_goods_of_cls(B.cls_index(cls), Supply.FUEL_PER_GOOD)   # the sim's numbers
	ok("recruit", "the fuel line reads the sim's need and the airport's store", fl != null and String(fl.text).contains("takes %d" % need),
		"'%s' need %d" % [String(fl.text) if fl != null else "-", need])
	if shots:
		await shot("planes_airport_picker")
	var before := rows_of(cls)
	var go = _find("Recruit")
	if not ok("recruit", "Recruit open", go != null and not go.disabled, "Recruit=%s why='%s'" % [go,
			String(_find("PortWhy").text) if _find("PortWhy") != null else ""]):
		return -1
	main.army_screen.scroll.ensure_control_visible(go)
	await settle()
	s.events.clear()
	await click(go)
	await settle()
	steps(3)
	var rv := ""
	for e in s.events:
		if String(e).begins_with("Can't recruit"):
			rv = String(e)
	await settle()
	var nu := -1
	for u in rows_of(cls):
		if not before.has(u):
			nu = int(u)
	ok("recruit", "the sim made one %s based at the home airport (no refusal)" % cls,
		nu >= 0 and rv == "" and int(s.army.base[nu]) == ph, "new=%d base=%s refusal='%s'" % [nu,
		s.army.base[nu] if nu >= 0 else "-", rv])
	return nu

func case_recruit() -> void:
	if not await open_recruit():
		return
	for cls in ["fighter", "bomber", "air_transport"]:
		planes.append(await recruit(cls, cls == "fighter"))
	# the home airport is now full (DT.PORT_BERTHS 3): the berths line, the sim's refusal, Recruit greyed
	if not await pick_plane("fighter"):
		return
	var cap := int(s.transport.ports[ph].berths)
	var taken := Air.based_at(s.army, ph)
	ok("recruit-full", "berths line reads the full airport", taken == cap and berth_line() == "Berths: %d of %d taken." % [cap, cap],
		"'%s' (sim %d of %d)" % [berth_line(), taken, cap])
	var sim_e := TA.rec(s, idh, "fighter", 1) if taken >= cap else "(not full)"   # the sim's own recruit refuses
	var pw = _find("PortWhy")
	ok("recruit-full", "the refusal line == the sim's own text", pw != null and sim_e != "" and String(pw.text) == sim_e,
		"panel='%s' sim='%s'" % [String(pw.text) if pw != null else "-", sim_e])
	var go = _find("Recruit")
	ok("recruit-full", "Recruit greyed at a full airport", go != null and go.disabled, "Recruit=%s" % go)
	var before := rows_of("fighter")
	if go != null:
		main.army_screen.scroll.ensure_control_visible(go)
		await settle()
		await click(go)
		await settle()
		steps(3)
		await settle()
	ok("recruit-full", "a click on the greyed Recruit makes no plane", rows_of("fighter") == before,
		"fighters %s -> %s" % [before, rows_of("fighter")])
	await shot("berths_full")
	await key(KEY_ESCAPE)
	await settle()
	ok("recruit", "Esc closes the Army screen", not main.army_screen.is_open(), "open=%s" % main.army_screen.is_open())

## The AIR panel's rows == the sim's columns, computed here from the sim (not from the panel's helpers).
## navy-n9b: the ARMY panel's row for the wing names the lead plane's air mission (the sim's vwp), not the ground op
## (air orders never set it: a striking wing read "idle"). Own oracle from vwp; parked = idle, way back = home.
func check_army_row(where: String) -> void:
	ov.panel.refresh()
	var u := lead()
	var m := int(s.army.vwp[u]) if u >= 0 else 0
	var want := "idle"
	if m != 0:
		want = "home" if (m & 15) == Air.OP_HOME or (m >> 4) == Air.PH_BACK else ""
		if want == "":
			for k in OPS:
				if int(OPS[k]) == (m & 15):
					want = String(k)
	var got := "?"
	for row in ov.panel.rows:
		if int(row[0]) == sq:
			got = String(row[5])
	ok(where, "ARMY panel row's word == the wing's air order", got == want, "row '%s' want '%s' (vwp op %d phase %d)" % [
		got, want, m & 15, m >> 4])

func check_rows(where: String) -> void:
	air.refresh()
	var a = s.army
	var mem: PackedInt32Array = air.members(a, sq)
	var want: Array = []
	var was_sim = a.sim
	a.sim = s     # Air's port lookups read army.sim, which is null between ticks (else every bingo reads -1)
	for u in mem:
		var hp: Dictionary = Air._own_airport(a, int(a.base[u]), AD.faction_pid(a.faction[u]))
		var bg := (Vessel.leg_len(Air._tile(a, u), hp.berth) + Air.RESERVE) * Vehicles.BURN_AIR if not hp.is_empty() else -1
		var rid := 0
		if a.ships.cargo.has(u):
			rid = (a.ships.cargo[u] as PackedInt32Array).size()
		var nm := kind_of(u).replace("_", " ")
		want.append([nm, int(a.hp[u]) / 1000, int(a.hpmax[u]) / 1000, int(a.fuel[u]), int(a.fuelmax[u]), bg,
			int(a.ammo[u]), int(a.ammomax[u]), int(a.morale[u]) < AD.WAVER, rid])
	a.sim = was_sim
	var good: bool = air.rows.size() == want.size() and mem.size() == 3
	for i in mini(air.rows.size(), want.size()):
		var g: Array = air.rows[i]
		var w: Array = want[i]
		good = good and String(g[0]).to_lower() == String(w[0]).to_lower()
		for j in range(1, 10):
			good = good and str(g[j]) == str(w[j])
	ok(where, "panel rows (hp, fuel, bingo, ammo, shaken, riders) == the sim's", good, "panel=%s sim=%s" % [air.rows, want])

func doing_want(u: int) -> String:
	var m := int(s.army.vwp[u])
	if m == 0:
		return "Doing: parked"
	return "op %d phase %d" % [m & 15, m >> 4]

func case_select() -> bool:
	var fi: int = planes[0] if planes.size() > 0 else -1
	if fi < 0 or not rows_of("fighter").has(fi):
		row("FAIL", "select", "a fighter to select", "planes=%s" % [planes])
		return false
	sq = int(s.army.squad[fi])
	var same := true
	for u in planes:
		same = same and int(u) >= 0 and int(s.army.squad[u]) == sq
	ok("select", "one airport's planes = one squad", same, "squads %s" % [planes.map(func(u): return s.army.squad[u] if u >= 0 else -1)])
	var chips = main.squad_chips
	var ci: int = chips._ids.find(sq)
	if not ok("select", "a chip for the plane squad", ci >= 0 and chips._chips[ci].visible, "ids=%s sq=%d" % [chips._ids, sq]):
		return false
	await click(chips._chips[ci])
	await settle()
	ok("select", "a click on the chip selects the wing", chips.selected.has(sq), "selected=%s" % [chips.selected])
	var shown_acts: Array = []
	for b in chips._acts:
		if (b as Button).visible:
			shown_acts.append((b as Button).text)
	ok("select", "the chip strip offers no ground orders (Hold / Stop / Retreat) for a plane wing", shown_acts.is_empty(),
		"shown=%s" % [shown_acts])
	await key(KEY_M)
	await settle()
	if not ok("select", "key M opens the map", main.map_view.visible, "map visible=%s" % main.map_view.visible):
		return false
	ov = main.army_overlay
	air = ov.get("air")
	var bh := berth(ph)
	await frame(bh)
	var mid: Vector2 = root.get_visible_rect().size * 0.5
	await _wheel(mid, true)
	await _wheel(mid, true)
	await settle()
	row("INFO", "select", "map zoom after 2 wheel notches", "ppt=%s" % main.map_view.ppt)
	if not ok("select", "the AIR panel shows the wing", air != null and air.is_visible_in_tree() and air.plane_squad() == sq,
			"air=%s visible=%s plane_squad=%d" % [air, air.is_visible_in_tree() if air != null else false,
			air.plane_squad() if air != null else -1]):
		return false
	check_rows("select")
	var want_b := "Based: %s" % s.transport.port_name(ph)
	ok("select", "Based line == the sim's home airport", air.based_txt == want_b, "'%s' want '%s'" % [air.based_txt, want_b])
	ok("select", "Doing line == the sim (parked)", air.doing_txt == "Doing: parked" and int(s.army.vwp[lead()]) == 0,
		"'%s' vwp=%d" % [air.doing_txt, s.army.vwp[lead()]])
	ok("select", "status: Pick an order.", String(air.status()[0]) == "Pick an order.", "'%s'" % air.status()[0])
	var kc: Control = main.map_view.get("_keys_panel")
	ok("select", "the AIR panel does not sit on the map's key card (the card hides under it)", kc == null
		or not kc.is_visible_in_tree() or not air.get_global_rect().intersects(kc.get_global_rect()),
		"air %s keys %s" % [air.get_global_rect(), kc.get_global_rect() if kc != null else Rect2()])
	await shot("air_panel")
	return true

## No ground orders for planes: the ARMY panel's Move tool and key G arm nothing; a right-click (the ground move
## order) is refused by the sim with OrdersArmy.E_PLANES, which the AIR panel shows.
func case_ground() -> void:
	var amp = ov.panel
	var mr: Rect2 = amp.hit_rect("tool:move")
	if mr.size != Vector2.ZERO:
		await click_at(amp.get_global_transform_with_canvas() * mr.get_center())
		await settle()
	ok("ground", "a click on the ARMY panel's Move arms no ground tool", mr.size != Vector2.ZERO and ov.active_tool() == "",
		"move rect %s tool '%s'" % [mr, ov.active_tool()])
	await key(KEY_G)
	await settle()
	ok("ground", "key G arms no ground tool", ov.active_tool() == "", "tool '%s'" % ov.active_tool())
	var t := berth(ph) + Vector2i(-6, 4)
	await frame(t)
	var n0 := sent.size()
	s.events.clear()
	await click_tile(t, MOUSE_BUTTON_RIGHT)
	var cmd: Dictionary = sent[-1] if sent.size() > n0 else {}
	ok("ground", "a right-click sends a ground army order (the map's own)", String(cmd.get("type", "")) == "army_order"
		and Array(cmd.get("squads", [])).has(sq), "sent=%s" % [cmd])
	steps(3)
	await settle()
	var want := EVT + OrdersArmy.E_PLANES + "."
	ok("ground", "the AIR panel shows the sim's line", air.refusal == want and String(air.status()[0]) == want,
		"panel='%s' want '%s'" % [air.status()[0], want])
	# main hands sim.events to the panel and clears them each frame, so the oracle re-sends the same order (refused:
	# no state change) and reads the sim's event directly.
	var ev := sim_says(cmd)
	ok("ground", "the sim refuses it with OrdersArmy.E_PLANES", ev == want, "sim='%s'" % ev)
	await settle()
	toast_clear("ground")
	await shot("ground_refused")

## Arm `op`, click tile t (framed at the centre), check the sent air order and the sim flying it.
func fly(op: String, t: Vector2i, shot_name: String) -> void:
	var e := await press_air(op)
	if not ok(op, "a click on %s arms it with the range ring" % op.capitalize(), e == "" and air.mode == op and air.ring.size() > 0,
			"err='%s' mode='%s' ring=%d" % [e, air.mode, air.ring.size()]):
		return
	await frame(t)
	await hover_tile(t)
	ok(op, "the hint names the order (no refusal at the point)", air.why == "" and String(air.status()[0]) == air.hint_text()
		+ " Right-click or Esc cancels.", "why='%s' status='%s'" % [air.why, air.status()[0]])
	await shot(op + "_armed")
	var n0 := sent.size()
	s.events.clear()
	await click_tile(t)
	var cmd: Dictionary = sent[-1] if sent.size() > n0 else {}
	ok(op, "one click sends the air order", sent.size() == n0 + 1 and String(cmd.get("type", "")) == "air_order"
		and String(cmd.get("op", "")) == op and int(cmd.get("sq", -1)) == sq and Vector2i(int(cmd.get("x", -9)),
		int(cmd.get("y", -9))) == t and air.mode == "", "sent=%s mode='%s'" % [cmd, air.mode])
	steps(3)
	var ev := order_event()
	await settle()
	var u := lead()
	var m := int(s.army.vwp[u]) if u >= 0 else 0
	ok(op, "the sim took it: the lead flies %s" % op, ev == "" and (m & 15) == int(OPS[op]),
		"vwp op %d phase %d refusal='%s'" % [m & 15, m >> 4, ev])
	ok(op, "panel: Order sent., Doing names the order", String(air.status()[0]) == "Order sent." and air.doing_txt.contains(op),
		"status='%s' doing='%s' (%s)" % [air.status()[0], air.doing_txt, doing_want(u)])
	check_rows(op)
	check_army_row(op)
	toast_clear(op)
	await shot(shot_name)

func case_go() -> void:
	var bh := berth(ph)
	# a point past the fuel range (there and back): the first tile west of home the panel refuses, the sim's text
	var e := await press_air("go")
	if not ok("go", "a click on Go arms it with the range ring", e == "" and air.mode == "go" and air.ring.size() > 0,
			"err='%s' mode='%s' ring=%d" % [e, air.mode, air.ring.size()]):
		return
	var far := Vector2i(-1, -1)
	for d in range(20, 1200, 10):
		var t := Vector2i(posmod(bh.x - d, Defs.WORLD_W), bh.y)
		if air.check("go", t) != "":
			far = t
			break
	row("INFO", "go", "first refused tile west of home", "%s" % far)
	if far.x >= 0:
		await frame(far)
		var n0 := sent.size()
		await click_tile(far)
		var why: String = air.why
		var st := String(air.status()[0])
		ok("go", "a click past the fuel range sends nothing and stays armed", sent.size() == n0 and air.mode == "go"
			and why != "", "sent %d -> %d mode '%s' why '%s'" % [n0, sent.size(), air.mode, why])
		await shot("go_out_of_range")
		var sim_e := sim_says(CommandsArmy.air_order(int(s.tick), sq, "go", far.x, far.y))
		await settle()
		ok("go", "the panel's red text == the sim's own refusal", sim_e != "" and st == sim_e and sim_e == EVT + why + ".",
			"panel='%s' sim='%s'" % [st, sim_e])
	await click_tile(far if far.x >= 0 else bh, MOUSE_BUTTON_RIGHT)
	ok("go", "right-click drops the armed order", air.mode == "" and air.ring.size() == 0, "mode='%s'" % air.mode)
	await press_air("go")
	await key(KEY_ESCAPE)
	await settle()
	ok("go", "Esc drops the armed order (the map stays)", air.mode == "" and main.map_view.visible, "mode='%s' map=%s" % [air.mode,
		main.map_view.visible])
	await fly("go", bh + Vector2i(-8, 6), "go_sent")

func case_home() -> void:
	var n0 := sent.size()
	s.events.clear()
	var e := await press_air("home")
	var cmd: Dictionary = sent[-1] if sent.size() > n0 else {}
	ok("home", "a click on Home sends at once (no point)", e == "" and String(cmd.get("type", "")) == "air_order"
		and String(cmd.get("op", "")) == "home" and air.mode == "", "err='%s' sent=%s" % [e, cmd])
	steps(3)
	var ev := order_event()
	await settle()
	var u := lead()
	var m := int(s.army.vwp[u])
	ok("home", "the sim turns the wing home", ev == "" and ((m & 15) == Air.OP_HOME or m == 0),
		"vwp op %d phase %d refusal='%s'" % [m & 15, m >> 4, ev])
	ok("home", "panel: Doing flying home", air.doing_txt == "Doing: flying home" or air.doing_txt == "Doing: parked",
		"'%s'" % air.doing_txt)
	check_army_row("home")
	await frame(berth(ph))
	await shot("home_sent")
	steps(400)
	await settle()

func all_based(pid: int) -> bool:
	for u in planes:
		if int(u) < 0 or int(s.army.base[u]) != pid:
			return false
	return true

func case_base() -> void:
	var bc := berth(pc)
	var e := await press_air("base")
	if not ok("base", "a click on Base arms it", e == "" and air.mode == "base", "err='%s' mode='%s'" % [e, air.mode]):
		return
	var off := bc + Vector2i(10, 8)
	await frame(off)
	await hover_tile(off)
	ok("base", "a point off any airport: the sim's E_NOBASE", air.why == Air.E_NOBASE and String(air.status()[0]) == EVT
		+ Air.E_NOBASE + ".", "why='%s' status='%s'" % [air.why, air.status()[0]])
	var n0 := sent.size()
	await click_at(main.map_view.tile_to_screen(off))
	await settle()
	ok("base", "a click there sends nothing", sent.size() == n0 and air.mode == "base", "sent %d -> %d" % [n0, sent.size()])
	var sim_e := sim_says(CommandsArmy.air_order(int(s.tick), sq, "base", off.x, off.y))
	ok("base", "the sim refuses that point with the same text", sim_e == EVT + Air.E_NOBASE + ".", "sim='%s'" % sim_e)
	await shot("base_no_airport")
	await frame(bc)
	await hover_tile(bc)
	ok("base", "the claim airport is a base the sim takes", air.why == "", "why='%s'" % air.why)
	await shot("base_armed")
	n0 = sent.size()
	s.events.clear()
	await click_tile(bc)
	var cmd: Dictionary = sent[-1] if sent.size() > n0 else {}
	ok("base", "one click sends the base order", String(cmd.get("type", "")) == "air_order" and String(cmd.get("op", "")) == "base",
		"sent=%s" % [cmd])
	steps(3)
	var ev := order_event()
	await settle()
	ok("base", "the sim took it (no refusal)", ev == "", "refusal='%s'" % ev)
	var moved: int = TA.steps_until(s, 900, func(): return all_based(pc))
	ok("base", "the sim re-bases every plane at the claim airport", moved >= 0, "bases %s (want %d) after %d steps" % [
		planes.map(func(u): return s.army.base[u] if u >= 0 else -1), pc, moved])
	steps(300)
	await settle()
	air.refresh()
	var p: Dictionary = s.transport.port(pc)
	var want_b := "Based: %s%s" % [s.transport.port_name(pc), " (outpost)" if int(p.get("ob", 0)) != 0 else ""]
	ok("base", "Based line == the sim's new airport", air.based_txt == want_b, "'%s' want '%s'" % [air.based_txt, want_b])
	check_rows("base")
	await frame(bc)
	await shot("base_rebased")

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
	if main.army_overlay == null or main.army_overlay.get("air") == null:
		ok("setup", "map overlay with the air hook", false, "army_overlay=%s" % main.army_overlay)
		_finish()
		return
	main.army_overlay.command.connect(func(cmd): sent.append(cmd))
	await case_recruit()
	if await case_select():
		await case_ground()
		await case_go()
		var bh := berth(ph)
		await fly("strike", bh + Vector2i(-10, -6), "strike_sent")
		await fly("scout", bh + Vector2i(-14, 8), "scout_sent")
		await fly("patrol", bh + Vector2i(-12, -10), "patrol_sent")
		await case_home()
		await case_base()
	_finish()

func _finish() -> void:
	print("AIRQA SUMMARY res=%s pass=%d fail=%d errors=%d shots=%d" % [tag, counts.PASS, counts.FAIL, errs.count, nshot])
	quit(0 if counts.FAIL == 0 and errs.count == 0 else 1)
