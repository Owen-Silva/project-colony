## Army map overlays (army-ui, v0.2.0): draws and drives the army on the world view and the map.
##   - selection rings under the soldiers of the squads picked in ui/squad_chips.gd (one ring per squad on the map)
##   - order paths: from each selected squad through its queued orders (colour by order)
##   - right-click orders: click = move there (on an enemy = attack it), Ctrl = engage (fight on the way), Shift = queue
##     behind the current orders, right-drag = form up along the dragged line (facing away from the drag's left side)
##   - left-click one of my soldiers = select its squad (Shift adds); left-click elsewhere drops the squad selection
##   - the placement tool for the Army screen's Defences: walls, gates, towers, gun turrets, spike traps, the barracks,
##     with a preview of every tile (green = can go, red = cannot) and the reason under the cursor
## Every change goes out as a command (signal `command`; main routes it to the sim's queue), never into the sim.
## Draws only while something is selected / being placed; idle it costs one bool check per frame.
extends CanvasLayer

signal command(cmd: Dictionary)
signal placed_done()                      # the placement tool closed (placed a one-off or cancelled)

const AD = preload("res://sim/army/army_defs.gd")
const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const Industry = preload("res://sim/industry.gd")
const Formations = preload("res://sim/army/formations.gd")
const OrdersArmy = preload("res://sim/army/orders_army.gd")
const MeView = preload("res://game/me_view.gd")
const SquadChips = preload("res://ui/squad_chips.gd")
const PixelFont = preload("res://ui/theme/pixel_font.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const Cmd = preload("res://ui/army_cmds.gd")            # v0.2.1 L16: wall upgrade / landmine command dicts
const WallInspector = preload("res://ui/wall_inspector.gd")
const CA = preload("res://sim/colony_army.gd")
const Arms = preload("res://sim/army/arms.gd")

const DRAG_PX := 10.0                     # right-drag longer than this = a formation line
const PICK_PX := 14.0                     # screen px around a soldier that counts as clicking it
const RING := Color(0.98, 0.82, 0.42, 0.95)
const RING_DIM := Color(0.98, 0.82, 0.42, 0.35)
const OK_FILL := Color(0.35, 0.85, 0.45, 0.32)
const OK_LINE := Color(0.45, 0.95, 0.55, 0.9)
const BAD_FILL := Color(0.95, 0.3, 0.25, 0.32)
const BAD_LINE := Color(1.0, 0.4, 0.35, 0.9)
const SHADOW := Color(0.07, 0.05, 0.07, 0.85)
const TEXT := Color(1.0, 0.96, 0.88)                 # the placement label (the font carries its own ink outline)
const BAD_TEXT := Color(1.0, 0.52, 0.45)
const HINT_TEXT := Color(1.0, 0.96, 0.88, 0.85)
## Order path colour by OrdersArmy.Kind: move, attack, engage, hold, patrol, retreat, guard.
const KIND_COL := [Color(0.95, 0.93, 0.85), Color(1.0, 0.4, 0.35), Color(1.0, 0.55, 0.3), Color(0.98, 0.78, 0.35),
	Color(0.5, 0.75, 1.0), Color(0.7, 0.7, 0.75), Color(0.6, 0.9, 0.6)]
## Single-tile pieces (one click places one); the rest lay a run (drag).
const ONE_TILE := ["gate", "stone_gate", "tower", "gun_turret"]
const RUN_KINDS := ["palisade", "stone_wall", "spike_trap"]
const MINE := Cmd.CMD_MINE                 # v0.2.1 L16: the landmine tool (one tile; not a Defs.BUILDINGS_ARMY row)

var main = null                           # game/main.gd (duck-typed: camera, chunks, zoom, map_view, screen_center)
var chips = null                          # ui/squad_chips.gd: the selection
var sim = null
var me := 0
var root: Control

var _active := false                      # drew something last frame (clear once when it stops)
var _rdown := false
var _dragging := false
var _r0 := Vector2()                      # right press, screen
var _r1 := Vector2()
var _t0 := Vector2()                      # right press / drag end, fractional tiles
var _t1 := Vector2()
var _place_kind := ""                     # placement tool: kind, "" = off
var _hover := Vector2i(-1, -1)            # tile under the cursor (barracks: its top-left)
var _p0 := Vector2i(-1, -1)               # run start while dragging a run, (-1, -1) none
var _run: Array = []                      # Vector2i tiles of the previewed run / footprint
var _run_ok := PackedByteArray()
var _why := ""                            # first reason a previewed tile cannot take the piece
var _run_key := Vector4i(-9, -9, -9, -9)  # what _run was computed for
var _mouse := Vector2()
var _font: Font
var inspector                             # ui/wall_inspector.gd: left-click on my walls piece (v0.2.1 L16)

func _init() -> void:
	layer = 4   # above the map (3), under the HUD (10) and the full-screen menus (11)
	root = Control.new()
	root.name = "ArmyOverlay"
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.draw.connect(_draw_all)
	add_child(root)
	inspector = WallInspector.new()
	add_child(inspector)
	inspector.command.connect(func(c: Dictionary): command.emit(c))

func setup(p_main, p_chips, p_sim, p_me: int) -> void:
	main = p_main
	chips = p_chips
	sim = p_sim
	me = p_me
	cancel_place()
	inspector.close()
	_rdown = false
	_dragging = false

func _process(_delta: float) -> void:
	var want := _wants_draw()
	if want or _active:
		root.queue_redraw()
	_active = want

func _wants_draw() -> bool:
	return sim != null and main != null and (_place_kind != "" or _dragging or (chips != null and chips.has_selection())
		or (inspector != null and inspector.is_open()))

func _army():
	if sim == null:
		return null
	var a = sim.get("army")
	return a if a != null and a.get("squads") != null else null

func _in_map() -> bool:
	return main != null and main.map_view != null and main.map_view.visible

# --- Transforms (read only) ---------------------------------------------------------------------------------

## Screen point of a fractional tile position, on the view that is up (the wrapped copy nearest the camera).
func to_screen(tx: float, ty: float) -> Vector2:
	if _in_map():
		return main.map_view.tile_pos_to_screen(tx, ty)
	var wpx := float(Defs.WORLD_W * Defs.TILE_PX)
	var ox: float = main.chunks.origin_x
	var oy: float = main.chunks.origin_y
	var cam: Vector2 = main.camera.position
	var z: float = main.zoom
	var d := fposmod(tx * Defs.TILE_PX - fposmod(cam.x + ox, wpx) + wpx * 0.5, wpx) - wpx * 0.5
	return Vector2(d * z, (ty * Defs.TILE_PX - oy - cam.y) * z) + main.screen_center()

## Fractional tile under a screen point (x wrapped into [0, WORLD_W)).
func to_tile(sp: Vector2) -> Vector2:
	var f: Array = main.map_view.screen_to_tile_f(sp) if _in_map() else main.screen_to_world(sp)
	var k := 1.0 if _in_map() else 1.0 / Defs.TILE_PX
	return Vector2(fposmod(float(f[0]) * k, float(Defs.WORLD_W)), float(f[1]) * k)

func _px_per_tile() -> float:
	return float(main.map_view.ppt) if _in_map() else float(main.zoom) * Defs.TILE_PX

static func _tile_of(t: Vector2) -> Vector2i:
	return Vector2i(posmod(floori(t.x), Defs.WORLD_W), floori(t.y))

# --- Picking (read only) ------------------------------------------------------------------------------------

## The army row nearest a screen point within PICK_PX (or half a tile, if larger): mine (want_mine) or anyone
## else's. -1 none. Standing rows only (not downed, not garrisoned in a tower).
func unit_at(sp: Vector2, want_mine: bool) -> int:
	var army = _army()
	if army == null:
		return -1
	var fac := AD.player_faction(me)
	var r := maxf(PICK_PX, _px_per_tile() * 0.5)
	var best := -1
	var bd := r * r
	for u in army.n:
		var s: int = army.state[u]
		if s == AD.St.FREE or s == AD.St.DOWNED or s == AD.St.GARRISON:
			continue
		if (army.faction[u] == fac) != want_mine:
			continue
		var p := to_screen(army.x[u] / float(Defs.SUB), army.y[u] / float(Defs.SUB))
		var d := p.distance_squared_to(sp)
		if d <= bd:
			bd = d
			best = u
	return best

# --- Input --------------------------------------------------------------------------------------------------

## World view mouse (main._unhandled_input, after command / build mode). True = used.
func world_input(e: InputEvent) -> bool:
	return _mouse_input(e)

## Map view mouse (top of main._map_input). True = used.
func map_input(e: InputEvent) -> bool:
	return _mouse_input(e)

func _mouse_input(e: InputEvent) -> bool:
	if sim == null or main == null:
		return false
	if _place_kind != "":
		return _place_input(e)
	if e is InputEventMouseMotion:
		_mouse = e.position
		if not _rdown:
			return false
		if not _dragging and e.position.distance_to(_r0) > DRAG_PX:
			_dragging = true
		if _dragging:
			_r1 = e.position
			_t1 = to_tile(e.position)
		return true
	if not (e is InputEventMouseButton):
		return false
	var b := e as InputEventMouseButton
	if b.button_index == MOUSE_BUTTON_LEFT and b.pressed:
		var u := unit_at(b.position, true)
		if u >= 0:
			var army = _army()
			var sq: int = army.squad[u]
			if sq >= 0:
				chips.pick(sq, b.shift_pressed)
				return true
		if chips.has_selection() and not b.shift_pressed:
			chips.clear()   # a click on anything else drops the squads (the click then does what it did before)
			return false
		return inspect_at(b.position)
	if b.button_index != MOUSE_BUTTON_RIGHT or not chips.has_selection():
		return false
	if b.pressed:
		_rdown = true
		_dragging = false
		_r0 = b.position
		_r1 = b.position
		_t0 = to_tile(b.position)
		_t1 = _t0
		return true
	if not _rdown:
		return false
	_rdown = false
	var was_drag := _dragging
	_dragging = false
	_order(b.position, was_drag, b.shift_pressed, b.ctrl_pressed)
	return true

## Right-click released: one command for every selected squad.
func _order(sp: Vector2, drag: bool, queue: bool, engage: bool) -> void:
	var ids: Array = Array(chips.selected)
	if ids.is_empty():
		return
	var t := int(sim.tick)
	var op := "engage" if engage else "move"
	if drag:
		var a := _tile_of(_t0)
		var c := _tile_of(_t1)
		command.emit(Commands.army_order(t, ids, op, a.x, a.y, queue, 0, c.x, c.y))
		return
	var foe := -1 if engage else unit_at(sp, false)
	if foe >= 0:
		command.emit(Commands.army_order(t, ids, "attack", -1, -1, queue, 0, -1, -1, foe))
		return
	var p := _tile_of(to_tile(sp))
	if p.y < 0 or p.y >= Defs.WORLD_H:
		return
	command.emit(Commands.army_order(t, ids, op, p.x, p.y, queue))

## Left-click with nothing else to do: my walls piece under the cursor opens the wall inspector (true = used);
## anything else closes it and passes the click on.
func inspect_at(sp: Vector2) -> bool:
	if _in_map() and not main.map_view.can_place():
		inspector.close()
		return false
	var p := _tile_of(to_tile(sp))
	if inspector.open(sim, me, p.x, p.y):
		return true
	inspector.close()
	return false

## Esc: drop the placement tool, then the wall inspector, then a drag, then the squad selection. True = used.
func escape() -> bool:
	if _place_kind != "":
		cancel_place()
		return true
	if inspector.is_open():
		inspector.close()
		return true
	if _rdown or _dragging:
		_rdown = false
		_dragging = false
		return true
	return chips != null and chips.clear()

# --- Placement tool -----------------------------------------------------------------------------------------

## Start placing `kind` (a Defs.BUILDINGS_ARMY id). Left-click places (walls / traps: drag a run), right-click or
## Esc stops. The barracks closes the tool once placed.
func start_place(kind: String) -> void:
	if not Defs.BUILDINGS_ARMY.has(kind) and kind != MINE:
		return
	inspector.close()
	_place_kind = kind
	_p0 = Vector2i(-1, -1)
	_run_key = Vector4i(-9, -9, -9, -9)
	_run.clear()
	_why = ""
	if main != null:
		_hover_at(main.get_viewport().get_mouse_position())

func cancel_place() -> void:
	var was := _place_kind != ""
	_place_kind = ""
	_p0 = Vector2i(-1, -1)
	_run.clear()
	_run_ok.clear()
	_why = ""
	if was:
		placed_done.emit()

func placing() -> String:
	return _place_kind

func _place_input(e: InputEvent) -> bool:
	if e is InputEventMouseMotion:
		_mouse = e.position
		_hover_at(e.position)
		return (e.button_mask & MOUSE_BUTTON_MASK_LEFT) != 0
	if not (e is InputEventMouseButton):
		return false
	var b := e as InputEventMouseButton
	if b.button_index == MOUSE_BUTTON_RIGHT and b.pressed:
		cancel_place()
		return true
	if b.button_index != MOUSE_BUTTON_LEFT:
		return false   # wheel / middle: zoom and pan as before
	_hover_at(b.position)
	if _in_map() and not main.map_view.can_place():
		_p0 = Vector2i(-1, -1)
		return true   # too far out to see a tile: the label says zoom in
	if b.pressed:
		if _place_kind in RUN_KINDS:
			_p0 = _hover
			_refresh_run()
		else:
			_send_place()
		return true
	if _p0.x >= 0:
		_send_place()
		_p0 = Vector2i(-1, -1)
		_refresh_run()
	return true

func _hover_at(sp: Vector2) -> void:
	if main == null:
		return
	var t := to_tile(sp)
	if _place_kind == "barracks":
		var size: Vector2i = Defs.BUILDINGS_ARMY["barracks"]["size"]
		_hover = Vector2i(posmod(floori(t.x - (size.x - 1) * 0.5), Defs.WORLD_W), floori(t.y - (size.y - 1) * 0.5))
	else:
		_hover = _tile_of(t)
	_refresh_run()

## Recompute the previewed tiles and their reasons only when the run's ends moved.
func _refresh_run() -> void:
	var a := _p0 if _p0.x >= 0 else _hover
	var key := Vector4i(a.x, a.y, _hover.x, _hover.y)
	if key == _run_key and not _run.is_empty():
		return
	_run_key = key
	_run_ok.clear()
	_why = ""
	if _place_kind == "barracks":
		_run = [_hover]
		var e: String = sim.placement_error_for("barracks", _hover.x, _hover.y, me)
		_run_ok.append(1 if e == "" else 0)
		_why = e
		return
	_run = Industry.road_run(a.x, a.y, _hover.x, _hover.y) if _place_kind in RUN_KINDS else [_hover]
	var col = MeView.colony(sim, me)
	if _place_kind == MINE and _why == "" and mines_left() <= 0:
		_why = "no landmines in the armoury"
	for p: Vector2i in _run:
		var e: String = sim._wall_tile_why(col, p.x, p.y) if col != null else "no colony"
		if e == "" and _place_kind == MINE and _why != "":
			e = _why
		_run_ok.append(1 if e == "" else 0)
		if e != "" and _why == "":
			_why = e

func _send_place() -> void:
	if _run.is_empty():
		return
	var t := int(sim.tick)
	var a: Vector2i = _run[0]
	match _place_kind:
		"barracks":
			command.emit(Commands.place(t, "barracks", a.x, a.y))
			cancel_place()
		"spike_trap":
			command.emit(Commands.trap(t, a.x, a.y, _hover.x, _hover.y))
		MINE:
			if _run_ok.size() > 0 and _run_ok[0] == 1:
				command.emit(Cmd.mine(t, a.x, a.y))
			_run_key = Vector4i(-9, -9, -9, -9)   # the armoury count may have dropped: re-check the tile
		_:
			if _place_kind in RUN_KINDS:
				command.emit(Commands.wall(t, a.x, a.y, _hover.x, _hover.y, _place_kind))
			else:
				command.emit(Commands.wall(t, a.x, a.y, a.x, a.y, _place_kind))
	if _place_kind in RUN_KINDS:
		_run_key = Vector4i(-9, -9, -9, -9)

# --- Drawing ------------------------------------------------------------------------------------------------

func _draw_all() -> void:
	if not _wants_draw():
		return
	if _font == null:
		_font = PixelFont.get_font_outlined()   # the game's pixel letters, ink outline built in
	var army = _army()
	if army != null and chips != null and chips.has_selection():
		var map := _in_map()
		var ppt := _px_per_tile()
		for sq in chips.selected:
			if sq >= army.squads.n or army.squads.alive[sq] == 0:
				continue
			_draw_path(army, sq)
			if map:
				var c := SquadChips.squad_centre(army, sq)
				if c.x >= 0:
					var p := to_screen(c.x / float(Defs.SUB), c.y / float(Defs.SUB))
					var r := maxf(7.0, ppt * 1.6)
					root.draw_arc(p, r + 1.0, 0.0, TAU, 20, SHADOW, 3.0)
					root.draw_arc(p, r, 0.0, TAU, 20, RING, 2.0)
			else:
				var rr := maxf(5.0, ppt * 0.42)
				for u in army.squads.members[sq]:
					var s: int = army.state[u]
					if s == AD.St.FREE or s == AD.St.GARRISON:
						continue
					var p := to_screen(army.x[u] / float(Defs.SUB), army.y[u] / float(Defs.SUB) + 0.3)
					root.draw_set_transform(p, 0.0, Vector2(1.0, 0.55))
					root.draw_arc(Vector2.ZERO, rr, 0.0, TAU, 20, RING_DIM if s == AD.St.DOWNED else RING, 2.0)
				root.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	if _dragging:
		_draw_drag(army)
	if _place_kind != "":
		_draw_place()
	if inspector != null and inspector.is_open():
		_draw_inspected(inspector.tile)

## The walls piece the inspector is open on: a ring-coloured frame round its tile (v0.2.1 L16).
func _draw_inspected(t: Vector2i) -> void:
	if t.x < 0:
		return
	var a := to_screen(t.x, t.y)
	var r := Rect2(a, to_screen(t.x + 1, t.y + 1) - a).grow(2.0)
	root.draw_rect(r.grow(1.0), SHADOW, false, 3.0)
	root.draw_rect(r, RING, false, 2.0)

## Squad centre -> each queued order point (attack: the target's position).
func _draw_path(army, sq: int) -> void:
	var O = army.orders
	if O == null:
		return
	var n: int = O.queue_len(sq)
	if n <= 0:
		return
	var c := SquadChips.squad_centre(army, sq)
	if c.x < 0:
		return
	var prev := to_screen(c.x / float(Defs.SUB), c.y / float(Defs.SUB))
	for i in n:
		var b: int = O._rec(sq, i)
		var k: int = O.q[b + OrdersArmy.F_KIND]
		var tx: float = O.q[b + OrdersArmy.F_X] + 0.5
		var ty: float = O.q[b + OrdersArmy.F_Y] + 0.5
		var tgt: int = O.q[b + OrdersArmy.F_TGT]
		if k == OrdersArmy.Kind.ATTACK and tgt >= 0 and tgt < army.n and army.state[tgt] != AD.St.FREE:
			tx = army.x[tgt] / float(Defs.SUB)
			ty = army.y[tgt] / float(Defs.SUB)
		elif O.q[b + OrdersArmy.F_X] < 0:
			continue   # hold / retreat in place: nothing to point at
		var col: Color = KIND_COL[clampi(k, 0, KIND_COL.size() - 1)]
		var p := to_screen(tx, ty)
		_dashed(prev, p, col)
		root.draw_circle(p, 4.0, SHADOW)
		root.draw_circle(p, 3.0, col)
		prev = p

func _dashed(a: Vector2, b: Vector2, col: Color) -> void:
	var d := a.distance_to(b)
	if d < 1.0:
		return
	var step := 10.0
	var dir := (b - a) / d
	var s := 0.0
	while s < d:
		var e := minf(s + step * 0.6, d)
		root.draw_line(a + dir * s, a + dir * e, col, 2.0)
		s += step

## The formation line being dragged: the line, one dot per soldier along it, and an arrow the way it will face.
func _draw_drag(army) -> void:
	var a := _r0
	var b := _r1
	root.draw_line(a, b, SHADOW, 5.0)
	root.draw_line(a, b, RING, 3.0)
	var men := 0
	if army != null:
		for sq in chips.selected:
			if sq < army.squads.n and army.squads.alive[sq] != 0:
				men += army.squads.members[sq].size()
	men = clampi(men, 1, 60)
	for i in men:
		var f := (i + 0.5) / men
		root.draw_circle(a.lerp(b, f), 3.0, RING)
	var ta := _tile_of(_t0)
	var tb := _tile_of(_t1)
	var dxw := Defs.wrap_dx(tb.x, ta.x)
	var face := Formations.drag_facing(0, ta.y, dxw, tb.y)
	var ang := face * PI / 4.0
	var m := a.lerp(b, 0.5)
	var tip := m + Vector2(cos(ang), sin(ang)) * 22.0
	root.draw_line(m, tip, RING, 3.0)
	var back := Vector2(cos(ang), sin(ang)) * -8.0
	root.draw_line(tip, tip + back.rotated(0.6), RING, 3.0)
	root.draw_line(tip, tip + back.rotated(-0.6), RING, 3.0)

func _draw_place() -> void:
	var size := Vector2i.ONE
	if _place_kind == "barracks":
		size = Defs.BUILDINGS_ARMY["barracks"]["size"]
	for i in _run.size():
		var p: Vector2i = _run[i]
		var ok := i < _run_ok.size() and _run_ok[i] == 1
		var a := to_screen(p.x, p.y)
		var c := to_screen(p.x + size.x, p.y + size.y)
		var r := Rect2(a, c - a)
		root.draw_rect(r, OK_FILL if ok else BAD_FILL)
		root.draw_rect(r, OK_LINE if ok else BAD_LINE, false, 2.0)
	var nm := place_title(_place_kind)
	var label := nm
	if _place_kind in RUN_KINDS and _run.size() > 1:
		label = "%s x%d" % [nm, _run.size()]
	if _why != "":
		label += " - " + _why
	if _in_map() and not main.map_view.can_place():
		label = "Zoom the map in to place " + nm
	var k := float(GameTheme.ui_scale)
	var fs := PixelFont.size_for(GameTheme.ui_scale)
	var hint := "Drag to lay a line. Right-click or Esc to stop." if _place_kind in RUN_KINDS \
		else "Click to place. Right-click or Esc to stop."
	var w := maxf(_font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x,
		_font.get_string_size(hint, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x)
	var at := _mouse + Vector2(10.0, 18.0) * k
	at.x = clampf(at.x, 4.0 * k, maxf(4.0 * k, root.size.x - w - 4.0 * k))   # near the right edge it stays on screen
	root.draw_string(_font, at, label, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, BAD_TEXT if _why != "" else TEXT)
	root.draw_string(_font, at + Vector2(0.0, fs + 2.0 * k), hint, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, HINT_TEXT)

## The placement label's name of `kind` (the landmine is not a Defs.BUILDINGS_ARMY row).
static func place_title(kind: String) -> String:
	if kind == MINE:
		return "Landmine"
	return String(Defs.BUILDINGS_ARMY.get(kind, {}).get("name", kind))

## Landmines in my armoury (the mine tool spends one per tile), 0 none.
func mines_left() -> int:
	var col = MeView.colony(sim, me) if sim != null else null
	var ar = CA.arms_of(col) if col != null else null
	return int(ar.total(Arms.Arms.LANDMINE)) if ar != null else 0
