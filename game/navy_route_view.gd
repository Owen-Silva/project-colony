extends Node
## navy-n8: ship orders on the M map. With a squad of mine that has a ship selected, the navy panel (ui/navy_panel.gd)
## arms one of three orders and this view takes the map clicks and draws the route line:
##   Sail    - left-click water for waypoints; Enter (or Send) sends Commands.ship_order.
##   Unload  - (landing craft) optional water waypoints, then a dry beach tile next to open water; sends unload_at.
##   Return  - sails to the nearest own dock / harbour (Army.navy_base); optional waypoints; sends return_to_base.
## Unload / Return with no clicked waypoints preview the sim's own no-click way (Army.unload_way / return_way): the
## straight leg, or (navy-n6) the water way it plans round the land, or the sim's refusal words in red.
## Right-click or Esc cancels. The preview checks the route with the sim's own WaterRoute.validate (deep water, the
## ship range) and shows the sim's own reason text (WaterRoute.reason_text), so the red line and its words are exactly
## what the sim would answer; a refused route can't be sent. Once sent, the sim's "Can't order that: ..." event (if
## any) is shown in the panel. Read-only on the sim: every order is a command through the overlay's `command` signal.
## Hooked into ui/map_overlays.gd with five lines (const, var, _init, _mouse_input, escape).

const AD = preload("res://sim/army/army_defs.gd")
const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const WaterRoute = preload("res://sim/transport/water_route.gd")
const Ships = preload("res://sim/army/ship.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const PixelFont = preload("res://ui/theme/pixel_font.gd")
const NavyPanel = preload("res://ui/navy_panel.gd")

const SAIL := "sail"
const UNLOAD := "unload"
const RETURN := "return"
const EVT := "Can't order that: "
const MAX_CLICKS := 32
const WATCH_S := 6.0                       # seconds the panel waits for the sim's refusal after a send
const PLAN_EVERY_MS := 500                 # a moving ship's no-click plan is redone at most this often
const ROUTE_COL := Color(0.55, 0.9, 0.95, 0.75)   # a ship's current sailing route (the overlay's SCOUT_COL family)

var ov = null                              # ui/map_overlays.gd
var panel = null                           # ui/navy_panel.gd
var mode := ""                             # "", SAIL, UNLOAD, RETURN
var sq := -1                               # the ship squad the armed order is for
var clicks: Array = []                     # Vector2i waypoints clicked so far
var beach := Vector2i(-1, -1)              # unload: the dry beach tile
var hover := Vector2i(-1, -1)              # tile under the cursor while an order is armed
var route: Array = []                      # Vector2i: the full route the preview checked (ship tile first)
var legs := PackedByteArray()              # per leg of `route`: 1 = that leg alone is clear water
var hover_ok := true                       # the dashed leg to the cursor is clear water
var code := 0                              # WaterRoute code of `route` (R_NONE = clear)
var why := ""                              # the sim's own reason text for `code` ("" = clear)
var base := {}                             # return: Army.navy_base(sq) ({} = none)
var refusal := ""                          # the sim's "Can't order that: ..." event for my last send
var sent := ""                             # the last order sent ("" none)
var label_rect := Rect2()                  # the cursor label last drawn, root coords (qa: clear of the panels)
var panel_rects: Array[Rect2] = []         # the Navy + ARMY panels it dodged, root coords
var planned := false                       # `route` is the sim's planned water way round land (no clicks)
var _pkey := ""                            # navy-n6: the no-click plan cache: "mode|target|lead tile"
var _pval: Array = []                      # [route, legs, code, why, planned] for _pkey
var _pms := -100000                        # Time.get_ticks_msec() of the last plan
var _snap: Array = []
var _watch := 0.0
var _t := 0.0

func _init(p_ov) -> void:
	name = "NavyRouteView"
	ov = p_ov
	p_ov.add_child(self)
	p_ov.root.draw.connect(_draw_route)
	panel = NavyPanel.new()
	panel.nav = self
	p_ov.add_child(panel)

# --- Read ---------------------------------------------------------------------------------------------------

## The first selected squad of mine with a ship that can sail (Army._navy_lead); -1 none.
func ship_squad() -> int:
	var army = ov._army() if ov != null else null
	if army == null or ov.chips == null:
		return -1
	var fac := AD.player_faction(ov.me)
	for s in ov.chips.selected:
		if s >= 0 and s < army.squads.n and army.squads.is_live(s) and army.squads.faction[s] == fac \
				and army._navy_lead(s, false) >= 0:
			return s
	return -1

## The navy panel and route are up: the M map is open, the HUD shown and a ship squad of mine selected.
func on() -> bool:
	return ov != null and ov.sim != null and ov.main != null and ov._in_map() and ov.chips != null \
		and ov.chips.shown and ship_squad() >= 0

## [name, fuel, fuelmax, landing] per ship of squad `s` (ascending id), read from the sim's army columns.
func ship_rows(s: int) -> Array:
	var out: Array = []
	var army = ov._army()
	if army == null or s < 0 or not army.squads.is_live(s):
		return out
	var m: Array = Array(army.squads.members[s])
	m.sort()
	for u in m:
		if army.mover[u] != AD.Mover.SHIP:
			continue
		var k: int = army.kind[u]
		var id := String(AD.UNITS[k].id) if k >= 0 and k < AD.UNITS.size() else "ship"
		var nm := id.replace("_", " ")
		nm = nm.substr(0, 1).to_upper() + nm.substr(1)
		out.append([nm, int(army.fuel[u]), int(army.fuelmax[u]), (army.flags[u] & AD.F_LANDING) != 0])
	return out

func has_landing(s: int) -> bool:
	var army = ov._army()
	return army != null and s >= 0 and army._navy_lead(s, true) >= 0

## navy-n14: (places held, places) over squad `s`'s live landing craft, read from the sim (Army.held_places, "carry").
func aboard(s: int) -> Vector2i:
	var army = ov._army()
	var r := Vector2i.ZERO
	if army == null or s < 0 or not army.squads.is_live(s):
		return r
	for u in army.squads.members[s]:
		if army.state[u] == AD.St.DOWNED or (army.flags[u] & AD.F_LANDING) == 0:
			continue
		r.x += army.held_places(u)
		r.y += int(AD.UNITS[army.kind[u]].get("carry", 0))
	return r

## navy-n14: the Load troops button: Commands.ship_board for the picked squad (its landing craft take aboard the own
## squads within Ships.BOARD_R); the panel then watches for the sim's refusal, as after a send.
func load_troops() -> bool:
	var s := ship_squad()
	if s < 0 or not has_landing(s):
		return false
	cancel()
	_snap = Array(ov.sim.events).duplicate()
	_watch = WATCH_S
	refusal = ""
	sent = "load"
	ov.command.emit(Commands.ship_board(int(ov.sim.tick), s))
	return true

## Army.navy_base(s): it reads the port registry through army.sim, which the Sim only sets around a command;
## the UI points it at the client's sim for the call and puts it back.
func navy_base(s: int) -> Dictionary:
	var army = ov._army()
	if army == null or s < 0:
		return {}
	var had = army.sim
	army.sim = ov.sim
	var b: Dictionary = army.navy_base(s)
	army.sim = had
	return b

func _lead_tile(landing: bool) -> Vector2i:
	var army = ov._army()
	var u: int = army._navy_lead(sq, landing) if army != null else -1
	if u < 0:
		return Vector2i(-1, -1)
	return Vector2i(army.x[u] >> 8, army.y[u] >> 8)

func _is_water(t: Vector2i) -> bool:
	var army = ov._army()
	return army != null and army.los.tile(t.x, t.y) == Defs.Terrain.WATER

## A dry tile with open ship water beside it (Army._beach_water), so unload_at can run onto it.
func beach_ok(t: Vector2i) -> bool:
	var army = ov._army()
	if army == null or t.y < 0 or t.y >= Defs.WORLD_H or _is_water(t):
		return false
	return army._beach_water(t, t).x >= 0

## Order `m` can be sent now (the route is clear, or the sim plans it and answers for itself).
func can_send() -> bool:
	if mode == "" or sq < 0:
		return false
	match mode:
		SAIL:
			return not clicks.is_empty() and code == WaterRoute.R_NONE
		UNLOAD:
			return beach.x >= 0 and code == WaterRoute.R_NONE
		RETURN:
			return base.is_empty() or code == WaterRoute.R_NONE
	return false

# --- Orders -------------------------------------------------------------------------------------------------

## Arm order `m` (SAIL / UNLOAD / RETURN) for the selected ship squad (the same order again disarms it).
func start(m: String) -> void:
	var s := ship_squad()
	if s < 0 or (m == UNLOAD and not has_landing(s)):
		return
	if mode == m:
		cancel()
		return
	if ov._tool != "":
		ov.cancel_tool()
	mode = m
	sq = s
	clicks.clear()
	beach = Vector2i(-1, -1)
	hover = Vector2i(-1, -1)
	refusal = ""
	sent = ""
	_watch = 0.0
	base = navy_base(s) if m == RETURN else {}
	recalc()

func cancel() -> void:
	mode = ""
	sq = -1
	clicks.clear()
	beach = Vector2i(-1, -1)
	hover = Vector2i(-1, -1)
	route.clear()
	legs.clear()
	code = WaterRoute.R_NONE
	why = ""
	planned = false
	_pkey = ""
	base = {}

## A left-click on tile `t` while an order is armed: a water waypoint, or (unload) the beach.
func add_point(t: Vector2i) -> void:
	if mode == "" or t.y < 0 or t.y >= Defs.WORLD_H:
		return
	t = Vector2i(posmod(t.x, Defs.WORLD_W), t.y)
	if mode == UNLOAD and not _is_water(t):
		if beach_ok(t):
			beach = t
		recalc()
		return
	if mode == UNLOAD:
		beach = Vector2i(-1, -1)
	var last: Vector2i = clicks.back() if not clicks.is_empty() else _lead_tile(mode == UNLOAD)
	if t == last or clicks.size() >= MAX_CLICKS:
		return
	if mode == RETURN and not base.is_empty() and t == base.at:
		return
	clicks.append(t)
	recalc()

## Rebuild `route` (what Send sends, the ship's tile first, as the sim builds it; no clicks = the sim's own plan) and check it with the sim's
## WaterRoute.validate; `why` = the sim's own reason text for a refused route.
func recalc() -> void:
	route.clear()
	legs.clear()
	code = WaterRoute.R_NONE
	why = ""
	planned = false
	hover_ok = true
	var army = ov._army()
	if army == null or sq < 0 or mode == "":
		return
	var st := _lead_tile(mode == UNLOAD)
	if st.x < 0:
		return
	var pts: Array = [st]
	pts.append_array(clicks)
	if clicks.is_empty() and ((mode == UNLOAD and beach.x >= 0) or (mode == RETURN and not base.is_empty())):
		_plan_route(army, st)
		_hover_leg(army, st)
		return
	match mode:
		UNLOAD:
			if beach.x >= 0:
				var wt2: Vector2i = army._beach_water(beach, clicks.back())
				if wt2 != pts.back():
					pts.append(wt2)
		RETURN:
			if not base.is_empty():
				var at: Vector2i = base.at
				if pts.back() != at:
					pts.append(at)
	route = pts
	if pts.size() >= 2:
		code = WaterRoute.validate(army.los.world, pts, true, WaterRoute.SHIP_RANGE)
		if code != WaterRoute.R_NONE:
			why = WaterRoute.reason_text(code, true, WaterRoute.SHIP_RANGE, WaterRoute.last_deck)
		for i in pts.size() - 1:
			legs.append(1 if WaterRoute.validate(army.los.world, [pts[i], pts[i + 1]], true, WaterRoute.SHIP_RANGE) \
				== WaterRoute.R_NONE else 0)
	_hover_leg(army, st)

func _hover_leg(army, st: Vector2i) -> void:
	var from: Vector2i = clicks.back() if not clicks.is_empty() else st
	if hover.x >= 0 and hover != from and (mode != UNLOAD or _is_water(hover)):
		hover_ok = WaterRoute.validate(army.los.world, [from, hover], true, WaterRoute.SHIP_RANGE) == WaterRoute.R_NONE

## navy-n6: Unload (beach picked) / Return with no clicked waypoints: the sim's own no-click way (Army.unload_way /
## Army.return_way: the straight leg when it is clear, else the planned water way round the land, else the sim's
## refusal words), so the green line is what the ship will sail and the red text is what the sim would answer.
## Planned once per order target and lead tile (cached; at most once per PLAN_EVERY_MS while the ship moves), never
## per frame or per mouse move.
func _plan_route(army, st: Vector2i) -> void:
	var tgt: Vector2i = beach if mode == UNLOAD else base.at
	var key := "%s|%d,%d" % [mode, tgt.x, tgt.y]
	var now := Time.get_ticks_msec()
	if not (_pkey.begins_with(key + "|") and (_pkey == "%s|%d,%d" % [key, st.x, st.y] or now - _pms < PLAN_EVERY_MS)):
		_pkey = "%s|%d,%d" % [key, st.x, st.y]
		_pms = now
		_pval = _plan_now(army, st, tgt)
	route = (_pval[0] as Array).duplicate()
	legs = (_pval[1] as PackedByteArray).duplicate()
	code = int(_pval[2])
	why = String(_pval[3])
	planned = bool(_pval[4])

func _plan_now(army, st: Vector2i, tgt: Vector2i) -> Array:
	var w: Dictionary = army.unload_way(st, tgt) if mode == UNLOAD else army.return_way(st, tgt)
	if w.has("err"):
		return [[st], PackedByteArray(), WaterRoute.R_BLOCKED, String(w.err), false]     # the sim's own words
	var pts: Array = w.pts
	if pts.is_empty():
		return [[st], PackedByteArray(), WaterRoute.R_NONE, "", false]     # already in port: the sim answers ""
	var c: int = WaterRoute.validate(army.los.world, pts, true, WaterRoute.SHIP_RANGE)
	var y := "" if c == WaterRoute.R_NONE else WaterRoute.reason_text(c, true, WaterRoute.SHIP_RANGE, WaterRoute.last_deck)
	var lg := PackedByteArray()
	for i in pts.size() - 1:
		lg.append(1 if WaterRoute.validate(army.los.world, [pts[i], pts[i + 1]], true, WaterRoute.SHIP_RANGE) \
			== WaterRoute.R_NONE else 0)
	return [pts, lg, c, y, c == WaterRoute.R_NONE and pts.size() > 2]

## Send the armed order (only when can_send()); the panel then watches for the sim's refusal.
func send() -> bool:
	if not can_send():
		return false
	var t := int(ov.sim.tick)
	var cmd: Dictionary
	match mode:
		SAIL:
			cmd = Commands.ship_order(t, sq, route)
		UNLOAD:
			cmd = Commands.unload_at(t, sq, beach.x, beach.y, [] if clicks.is_empty() else route)
		_:
			cmd = Commands.return_to_base(t, sq, [] if clicks.is_empty() else route)
	_snap = Array(ov.sim.events).duplicate()
	_watch = WATCH_S
	refusal = ""
	sent = mode
	cancel()
	ov.command.emit(cmd)
	return true

## The newest "Can't order that: ..." event to me (or everyone) added since the send ("" none). The events list keeps
## the last 20 lines, so the press-time copy is lined up with the current list by its longest matching tail.
func check_refusal() -> String:
	if ov == null or ov.sim == null:
		return ""
	var ev: Array = ov.sim.events
	var to = ov.sim.get("event_to")
	var n := _snap.size()
	var from := ev.size()
	for d in n + 1:
		var k := n - d
		if k <= ev.size() and _snap.slice(d) == ev.slice(0, k):
			from = k
			break
	for i in range(ev.size() - 1, from - 1, -1):
		var m := String(ev[i])
		var tgt := int(to[i]) if to is Array and i < (to as Array).size() else -1
		if m.begins_with(EVT) and (tgt == -1 or tgt == ov.me):
			return m
	return ""

func _process(delta: float) -> void:
	if mode != "" and (not on() or ship_squad() != sq):
		cancel()
	if _watch > 0.0:
		_watch -= delta
		_t -= delta
		if _t <= 0.0:
			_t = 0.2
			var r := check_refusal()
			if r != "":
				refusal = r
				_watch = 0.0
	elif mode == RETURN and Engine.get_process_frames() % 15 == 0:
		recalc()          # the ships move: the straight leg home follows them

# --- Input (ui/map_overlays.gd hooks) -------------------------------------------------------------------------

## Map mouse while an order is armed: motion = the hover leg (not eaten: the map still sees it), left = a waypoint
## or the beach, right = cancel. Wheel and the rest pass through.
func input(e: InputEvent) -> bool:
	if mode == "" or not ov._in_map():
		return false
	if e is InputEventMouseMotion:
		var h: Vector2i = ov._tile_of(ov.to_tile(e.position))
		if h != hover:
			hover = h
			recalc()
		return false
	if e is InputEventMouseButton and (e.button_index == MOUSE_BUTTON_LEFT or e.button_index == MOUSE_BUTTON_RIGHT):
		if e.pressed:
			if e.button_index == MOUSE_BUTTON_RIGHT:
				cancel()
			else:
				add_point(ov._tile_of(ov.to_tile(e.position)))
		return true
	return false

func escape() -> bool:
	if mode == "":
		return false
	cancel()
	return true

## Enter sends the armed order (not while a text field has the keyboard).
func _input(e: InputEvent) -> void:
	if mode == "" or not (e is InputEventKey) or not e.pressed or e.echo:
		return
	if e.keycode != KEY_ENTER and e.keycode != KEY_KP_ENTER:
		return
	var f := get_viewport().gui_get_focus_owner()
	if f is LineEdit or f is TextEdit:
		return
	send()
	get_viewport().set_input_as_handled()

# --- Draw (on the overlay's root) -----------------------------------------------------------------------------

func _draw_route() -> void:
	if not on():
		return
	var ci: Control = ov.root
	var k := float(GameTheme.ui_scale)
	var army = ov._army()
	if mode == "":
		_draw_current(ci, army, k)
		return
	for i in route.size() - 1:
		_leg(ci, route[i], route[i + 1], legs[i] == 1 if i < legs.size() else true, k, false)
	if not route.is_empty():
		var from: Vector2i = clicks.back() if not clicks.is_empty() else route[0]
		if hover.x >= 0 and hover != from and (mode != UNLOAD or beach.x < 0) and (mode != UNLOAD or _is_water(hover)):
			_leg(ci, from, hover, hover_ok, k, true)
		var s0: Vector2i = route[0]
		var sp: Vector2 = ov.to_screen(s0.x + 0.5, s0.y + 0.5)
		ci.draw_arc(sp, 6.0 * k, 0.0, TAU, 20, ov.SHADOW, 3.0 * k)
		ci.draw_arc(sp, 6.0 * k, 0.0, TAU, 20, ov.RING, 1.5 * k)
		for i in range(1, route.size()):
			var p: Vector2i = route[i]
			var q: Vector2 = ov.to_screen(p.x + 0.5, p.y + 0.5)
			ci.draw_circle(q, 3.5 * k, ov.SHADOW)
			ci.draw_circle(q, 2.2 * k, ov.OK_LINE if code == WaterRoute.R_NONE else ov.BAD_LINE)
	if mode == UNLOAD:
		var bt := beach if beach.x >= 0 else hover
		if bt.x >= 0 and (beach.x >= 0 or not _is_water(bt)):
			var a: Vector2 = ov.to_screen(bt.x, bt.y)
			var b: Vector2 = ov.to_screen(bt.x + 1.0, bt.y + 1.0)
			var r := Rect2(a, b - a)
			var good := beach.x >= 0 or beach_ok(bt)
			ci.draw_rect(r.grow(k), ov.SHADOW, false, 3.0 * k)
			ci.draw_rect(r, ov.OK_FILL if good else ov.BAD_FILL)
			ci.draw_rect(r, ov.OK_LINE if good else ov.BAD_LINE, false, 1.5 * k)
	var title := title_text()
	var hint := why if why != "" else hint_text()
	_label(title, hint, ov.BAD_TEXT if why != "" else ov.TEXT)

## The cursor label (map_overlays' _label_block, same wrap / edges / badge / waypoint-name dodging) that also keeps
## off the Navy and ARMY panels: it flips to the cursor's left when the right side would run under them (the q3 shots
## had "Route blocked (land in th" cut by the Navy panel at 1280).
func _label(label: String, hint: String, col: Color) -> void:
	if ov._font == null:
		ov._font = PixelFont.get_font_outlined()
	if ov.hint_fixed():   # reach-3: a narrow window
		ov._label_block(label, hint, col)
		label_rect = ov.hint_rect
		panel_rects = []
		return
	var f: Font = ov._font
	var root: Control = ov.root
	var k := float(GameTheme.ui_scale)
	var fs := PixelFont.size_for(GameTheme.ui_scale)
	var edge := 12.0 * k
	var maxw := maxf(40.0 * k, root.size.x - 4.0 * k - edge)
	var top: PackedStringArray = ov.wrap_text(f, label, fs, maxw)
	var lines := top.duplicate()
	if hint != "":
		lines.append_array(ov.wrap_text(f, hint, fs, maxw))
	var w := 0.0
	for ln in lines:
		w = maxf(w, f.get_string_size(ln, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x)
	var lh := float(fs) + 2.0 * k
	var h := lh * lines.size()
	var asc := f.get_ascent(fs)
	var m: Vector2 = ov._mouse
	var at := m + Vector2(10.0, 18.0) * k
	at.x = clampf(at.x, 4.0 * k, maxf(4.0 * k, root.size.x - w - edge))
	if at.y - asc + h > root.size.y - 4.0 * k:
		at.y = maxf(4.0 * k + asc, m.y - 6.0 * k - h + asc)
	var boxes: Array[Rect2] = []
	for c in [panel, ov.panel]:
		if c is Control and (c as Control).is_visible_in_tree() and (c as Control).size.x > 0.0:
			var r: Rect2 = (c as Control).get_global_rect()
			boxes.append(Rect2(r.position - root.global_position, r.size))
	for b in boxes:
		if b.grow(2.0 * k).intersects(Rect2(at.x, at.y - asc, w, h)):
			at.x = maxf(4.0 * k, m.x - 10.0 * k - w)       # left of the cursor
			break
	at = ov._off_wp_labels(at, w, fs, k, h)
	panel_rects = boxes.duplicate()
	boxes.append_array(ov._hud_boxes())
	at = ov.label_clear_of(at, w, asc, h, boxes, Vector2.ZERO, 2.0 * k)
	at = ov.off_keys(at, w, asc, h, k, boxes)
	label_rect = Rect2(at.x, at.y - asc, w, h)
	for i in lines.size():
		root.draw_string(f, at + Vector2(0.0, lh * i), lines[i], HORIZONTAL_ALIGNMENT_LEFT, -1, fs,
			col if i < top.size() else ov.HINT_TEXT)

func title_text() -> String:
	match mode:
		SAIL:
			return "Sail: %d waypoint%s" % [clicks.size(), "" if clicks.size() == 1 else "s"]
		UNLOAD:
			return "Unload: beach picked" if beach.x >= 0 else "Unload: pick a beach"
		RETURN:
			return "Return to port"
	return ""

## The line under the title when the route is clear (UI guidance; refusals are always the sim's own words).
func hint_text() -> String:
	match mode:
		SAIL:
			return "Click water to add waypoints. Right-click or Esc cancels." if clicks.is_empty() \
				else "Enter or Send sails. Click more water to add waypoints."
		UNLOAD:
			return "Click a dry beach tile next to open water (water clicks add waypoints)." if beach.x < 0 \
				else ("Enter or Send lands the troops." if not planned else "Enter or Send sails round the land and lands the troops.")
		RETURN:
			return "Enter or Send sails to the nearest dock or harbour." if not planned \
				else "Enter or Send sails home round the land (click water to steer)."
	return ""

## The selected ship squad's current sailing route (the sim's Ships record of its lead ship), drawn faint.
func _draw_current(ci: Control, army, k: float) -> void:
	if army == null or army.ships == null:
		return
	var s := ship_squad()
	var u: int = army._navy_lead(s, false)
	if u < 0 or not army.ships.route.has(u):
		return
	var r: PackedInt32Array = army.ships.route[u]
	var n: int = r[Ships.RN]
	var prev := Vector2(army.x[u] >> 8, army.y[u] >> 8)
	var start: int = clampi(int(army.vwp[u]) - 1, 0, n) if army.get("vwp") != null else 0
	for i in range(start, n):
		var key: int = r[Ships.RH + i]
		var p := Vector2(key % Defs.WORLD_W, key / Defs.WORLD_W)
		var a: Vector2 = ov.to_screen(prev.x + 0.5, prev.y + 0.5)
		var b: Vector2 = ov.to_screen(p.x + 0.5, p.y + 0.5)
		ci.draw_dashed_line(a, b, ov.SHADOW, 3.0 * k, 5.0 * k)
		ci.draw_dashed_line(a, b, ROUTE_COL, 1.5 * k, 5.0 * k)
		prev = p

func _leg(ci: Control, a: Vector2i, b: Vector2i, good: bool, k: float, dashed: bool) -> void:
	var pa: Vector2 = ov.to_screen(a.x + 0.5, a.y + 0.5)
	var pb: Vector2 = ov.to_screen(b.x + 0.5, b.y + 0.5)
	var col: Color = ov.OK_LINE if good else ov.BAD_LINE
	if dashed:
		ci.draw_dashed_line(pa, pb, ov.SHADOW, 4.0 * k, 4.0 * k)
		ci.draw_dashed_line(pa, pb, col, 2.0 * k, 4.0 * k)
	else:
		ci.draw_line(pa, pb, ov.SHADOW, 5.0 * k)
		ci.draw_line(pa, pb, col, 2.5 * k)
