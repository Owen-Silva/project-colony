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
const Walls = preload("res://sim/army/walls.gd")
const Formations = preload("res://sim/army/formations.gd")
const OrdersArmy = preload("res://sim/army/orders_army.gd")
const MeView = preload("res://game/me_view.gd")
const SquadChips = preload("res://ui/squad_chips.gd")
const PixelFont = preload("res://ui/theme/pixel_font.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const Cmd = preload("res://ui/army_cmds.gd")            # v0.2.1 L16: wall upgrade / landmine command dicts
const WallInspector = preload("res://ui/wall_inspector.gd")
const TownPanel = preload("res://ui/town_panel.gd")   # war-l6
const CivMarks = preload("res://game/civ_marks.gd")
const CA = preload("res://sim/colony_army.gd")
const Arms = preload("res://sim/army/arms.gd")
const ArmyMapPanel = preload("res://ui/army_map_panel.gd")   # v0.2.1 map-command: the army panel on the M map
const Bridges = preload("res://sim/bridges.gd")             # v0.2.2: the bridge tool (drag bank to bank)
const Contract = preload("res://ui/contract.gd")           # cost_text for the bridge price
const NavyRouteView = preload("res://game/navy_route_view.gd")   # navy-n8: ship orders + route line, M map
const DistrictLayer = preload("res://game/district_layer.gd")   # lane tower2: painted tower district, M map
const CommandMode = preload("res://game/command_mode.gd")   # tag_spot: the nearest free place for a tag
const AirPanel = preload("res://ui/air_panel.gd")   # navy-n9: plane orders + range ring, M map

const DRAG_PX := 10.0                     # right-drag longer than this = a formation line
const RING_W := 2.0                       # the ring round a selected squad on the map, and the dark line round it
const RING_SHADOW_W := 3.0
const PICK_PX := 6.0                      # screen px around a soldier that counts as clicking him (map-1222: was 14, so a click beside him took him)
const BODY := Rect2(-0.3, -0.75, 0.6, 0.85)   # map-1222: a soldier's drawn body round his feet, in tiles (world view)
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
	Color(0.5, 0.75, 1.0), Color(0.7, 0.7, 0.75), Color(0.6, 0.9, 0.6), Color(0.55, 0.9, 0.95), Color(0.85, 0.6, 0.35)]
const SCOUT_COL := Color(0.55, 0.9, 0.95)          # map-command: OrdersArmy.Kind.SCOUT / BLOCKADE (KIND_COL 7, 8)
const LOG := Color(0.72, 0.48, 0.27)
const LOG_HI := Color(0.88, 0.66, 0.40)
const HINT_BACK := Color(0.07, 0.05, 0.07, 0.72)   # reach-3: behind the hint in its fixed place (a narrow window)
const HINT_EDGE := 6.0             # ... art px from the window's sides and the things under it
const HINT_PAD := 4.0              # ... and round its text
const BOX_FILL := Color(0.98, 0.82, 0.42, 0.12)
## map-command tools (the army panel's buttons / hotkeys): what the cursor label says.
const TOOL_TITLE := {"move": "Move", "attack": "Attack", "scout": "Scout area", "blockade": "Blockade", "patrol": "Patrol",
	"shell": "Shell a spot"}
const TOOL_HINT := {"move": "Click a spot, or drag a line to stand on.",
	"attack": "Click an enemy, or a spot / a dragged line to fight at.",
	"scout": "Click the area to sweep; drag to size it.",
	"blockade": "Drag a line across the road; a click blocks across the way.",
	"patrol": "Click points; right-click to start the loop.",
	"shell": "Click a spot to fire at. Ships must be close to it."}
## reach-2: what the Shell button says with no big gun picked (combat.gd AREA_FIRE_FLAGS: the units that take the order).
const NO_GUNS := "Only mortars, artillery and destroyers can shell a spot."
const TOOL_KEYS := {KEY_G: "move", KEY_F: "attack", KEY_E: "scout", KEY_B: "blockade", KEY_R: "patrol", KEY_H: "hold",
	KEY_X: "retreat", KEY_K: "shell"}
## Single-tile pieces (one click places one); the rest lay a run (drag).
const ONE_TILE := ["gate", "stone_gate", "tower", "gun_turret"]
const RUN_KINDS := ["palisade", "stone_wall", "concrete_wall", "spike_trap"]
const MINE := Cmd.TOOL_MINE                # v0.2.1 L16: the landmine tool (one tile; id "landmine" = the army screen Place and the L11 Defs row; it sends Cmd.mine)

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
var panel                                 # ui/army_map_panel.gd (map-command): my squads + the order buttons, M map
var town                                  # war-l6: ui/town_panel.gd: a town that was taken, the choice and its panel
var navy                                  # navy-n8: game/navy_route_view.gd (its ui/navy_panel.gd)
var air                                   # navy-n9: ui/air_panel.gd
var district                              # lane tower2: game/district_layer.gd on the M map, made the first time something is painted
var _tool := ""                           # map-command: armed order tool ("move", "attack", "scout", "blockade", "patrol")
var _pts: Array = []                      # patrol tool: Vector2i points clicked so far
var _ldown := false                       # tool: left press held
var _ldrag := false
var _l0 := Vector2()                      # tool / box: left press, screen
var _l1 := Vector2()
var _lt0 := Vector2()                     # tool: left press, fractional tiles
var _lpress := false                      # box-select: left press on empty map (panel open)
var hint_rect := Rect2()                 # where the last label block was drawn (reach-3: tests)
var _boxing := false                      # box-select: dragged past DRAG_PX
var _lshift := false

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
	inspector.squads_of = func(): return chips.selected if chips != null else PackedInt32Array()
	town = TownPanel.new()
	add_child(town)
	town.command.connect(func(c: Dictionary): command.emit(c))
	inspector.clear_of = _card_blocks
	panel = ArmyMapPanel.new()
	panel.ov = self
	add_child(panel)
	navy = NavyRouteView.new(self)
	air = AirPanel.new(self)

func setup(p_main, p_chips, p_sim, p_me: int) -> void:
	main = p_main
	chips = p_chips
	sim = p_sim
	me = p_me
	cancel_place()
	cancel_tool()
	inspector.close()
	town.setup(sim, me)
	_rdown = false
	_dragging = false
	_lpress = false
	_boxing = false

## The same world loaded again (somebody joined): only the Sim is another object. Open cards, tools and papers put away stay.
func repoint(p_sim) -> void:
	sim = p_sim
	inspector.sim = p_sim
	town.sim = p_sim

## Lane own-levers: what the wall card (bottom left) must not lie under: the squad strip, the hero's bars, the menu bar.
func _card_blocks() -> Array:
	var out: Array = []
	if chips != null:
		out.append_array(chips.strip_rects())
		for a in chips.above:
			if is_instance_valid(a) and a.is_visible_in_tree():
				out.append(a.get_global_rect())
	var hc = main.get("hud_colony") if main != null else null
	var mb = hc.get("menu_bar") if hc != null else null
	if mb != null and mb.bar.is_visible_in_tree():
		out.append(mb.bar_rect())
	return out

func _process(_delta: float) -> void:
	_sync_district()
	if _tool != "" and (not _in_map() or chips == null or not chips.has_selection()):
		cancel_tool()   # the tools live on the M map and act on the selection
	var want := _wants_draw()
	if want or _active:
		root.queue_redraw()
	_active = want
	if _place_kind != "" and tool_why() != _tool_why:   # small-9: he swims now, or the goods came or went
		_refresh_run()

## Lane tower2: my painted tower district on the big map, under the map's own cards. Nothing painted = no layer.
func _sync_district() -> void:
	var on := sim != null and _in_map() and not DistrictLayer.tiles_of(MeView.colony(sim, me)).is_empty()
	if district == null:
		if not on:
			return
		district = DistrictLayer.new()
		district.line_px = 2.0
		district.show_behind_parent = true      # the pins and markers stay on top
		district.colony_of = func(): return MeView.colony(sim, me)
		district.place_of = func(t: Vector2i) -> Array:
			return [main.map_view.tile_pos_to_screen(t.x, t.y), float(main.map_view.ppt), 1.0]
		main.map_view._overlay.add_child(district)
	district.show_layer(on)

func _wants_draw() -> bool:
	if sim == null or main == null:
		return false
	if _place_kind != "" or _dragging or _tool != "" or _boxing or (chips != null and chips.has_selection()) \
			or (inspector != null and inspector.is_open()):
		return true
	var army = _army()
	return _in_map() and army != null and army.orders != null and army.orders._blk_any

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

## The soldier under a screen point: mine (want_mine) or anyone else's, the nearest one when several are. -1 none.
## map-1222: only when the click is on him (hits_soldier), so a click beside him goes to what the player pointed at.
## Standing rows only (not downed, not garrisoned in a tower).
func unit_at(sp: Vector2, want_mine: bool) -> int:
	var army = _army()
	if army == null:
		return -1
	var fac := AD.player_faction(me)
	var ppt := _px_per_tile()
	var world := not _in_map()
	var best := -1
	var bd := INF
	for u in army.n:
		var s: int = army.state[u]
		if s == AD.St.FREE or s == AD.St.DOWNED or s == AD.St.GARRISON:
			continue
		if (army.faction[u] == fac) != want_mine:
			continue
		if not want_mine and main != null and main.has_method(&"fog_hides_tile") and main.fog_hides_tile(Vector2i(army.x[u] / Defs.SUB, army.y[u] / Defs.SUB)):
			continue   # lane world-fog: a foreign unit under my fog can't be picked
		var p := to_screen(army.x[u] / float(Defs.SUB), army.y[u] / float(Defs.SUB))
		if not hits_soldier(sp - p, ppt, world):
			continue
		var d := p.distance_squared_to(sp)
		if d <= bd:
			bd = d
			best = u
	return best

## map-1222: a click `off` screen px from a soldier's feet is on him: on the map his spot (PICK_PX, or half a tile when
## that is larger), in the world view his drawn body, or that small spot at his feet when he is tiny.
static func hits_soldier(off: Vector2, ppt: float, world: bool) -> bool:
	if off.length_squared() <= PICK_PX * PICK_PX:
		return true
	if world:
		return Rect2(BODY.position * ppt, BODY.size * ppt).has_point(off)
	return off.length_squared() <= ppt * ppt * 0.25

## Lane map-click: the squad a plain left press at `sp` picks, or -1. In the world: the soldier's under the cursor. On the
## map a building or a wall piece of mine under the cursor wins over the soldiers near or on it (they have no mark of their own there),
## except on the ring drawn round a selected squad; Shift-click still picks the squad standing on a building.
func _press_squad(sp: Vector2, shift: bool) -> int:
	if _in_map() and not shift and (_my_building_at(sp) or _my_wall_at(sp)):
		return _ring_at(sp)
	var u := unit_at(sp, true)
	return _army().squad[u] if u >= 0 else -1

## Map: a building of mine is drawn under `sp` (exactly: MapView.pick_building also snaps to one within 6 px).
func _my_building_at(sp: Vector2) -> bool:
	var v = main.map_view
	if v == null or not v.has_method(&"pick_building"):
		return false
	var c = MeView.colony(sim, me)
	var b = c.building(v.pick_building(sp)) if c != null else null
	return b != null and v.building_rect(v, b).has_point(sp)

## A building is in hand (main.build_kind: the hero's hand and the Build dock's are the same one).
func _hand_full() -> bool:
	var k = main.get("build_kind")
	return k is String and k != ""

## Map: a wall piece of mine is on the tile under `sp`, at a zoom where a click can open it (inspect_at).
func _my_wall_at(sp: Vector2) -> bool:
	if not main.map_view.can_place():
		return false
	var p := _tile_of(to_tile(sp))
	return int(inspector.info(sim, me, p.x, p.y).get("kind", -1)) >= 0   # a trap under a soldier: the soldier wins

## v030-clicks: my watchtower or bunker is under `sp`. A picked squad stays picked on that click, to go into it.
func _my_tower_at(sp: Vector2) -> bool:
	if _in_map() and not main.map_view.can_place():
		return false
	var p := _tile_of(to_tile(sp))
	return int(inspector.info(sim, me, p.x, p.y).get("slots", 0)) > 0

## Map: the selected squad whose drawn ring (its line, not the hole) is under `sp`, or -1.
func _ring_at(sp: Vector2) -> int:
	var army = _army()
	if army == null:
		return -1
	for sq in chips.selected:
		if sq >= army.squads.n or army.squads.alive[sq] == 0:
			continue
		var c := SquadChips.squad_centre(army, sq)
		if c.x < 0:
			continue
		var off := to_screen(c.x / float(Defs.SUB), c.y / float(Defs.SUB)).distance_to(sp) - _ring_r()
		if off >= -RING_W * 0.5 and off <= 1.0 + RING_SHADOW_W * 0.5:
			return sq
	return -1

## Map: the radius of the ring round a selected squad.
func _ring_r() -> float:
	return maxf(7.0, _px_per_tile() * 1.6)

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
	if navy.input(e): return true
	if air.input(e): return true
	if _place_kind != "":
		return _place_input(e)
	if _tool != "":
		return _tool_input(e)
	if _box_input(e):
		return true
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
	if b.button_index == MOUSE_BUTTON_LEFT and b.pressed and _hand_full():
		# Lane ui-left: a building in hand goes down where you click (main / build mode place it), also beside a soldier.
		if not b.shift_pressed:
			chips.clear()
		return false
	if b.button_index == MOUSE_BUTTON_LEFT and b.pressed:
		var sq := _press_squad(b.position, b.shift_pressed)
		if sq >= 0:
			chips.pick(sq, b.shift_pressed)
			if _in_map() and _town_at(b.position) >= 0:   # war-l6: its garrison stands on the sign of a town I took
				inspect_at(b.position)
			return true
		if chips.has_selection() and not b.shift_pressed and _my_tower_at(b.position):
			return inspect_at(b.position)
		_box_start(b)
		if chips.has_selection() and not b.shift_pressed:
			chips.clear()   # a click on anything else drops the squads (the click then does what it did before)
			return _in_map() and (_my_wall_at(b.position) or _town_at(b.position) >= 0) and inspect_at(b.position)   # a wall opens on that click, as a building does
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
		_send(Commands.army_order(t, ids, op, a.x, a.y, queue, 0, c.x, c.y))
		return
	var foe := -1 if engage else unit_at(sp, false)
	if foe >= 0:
		_send(Commands.army_order(t, ids, "attack", -1, -1, queue, 0, -1, -1, foe))
		return
	var p := _tile_of(to_tile(sp))
	if p.y < 0 or p.y >= Defs.WORLD_H:
		return
	_send(Commands.army_order(t, ids, op, p.x, p.y, queue))

## Sends an army order, unless it would attack someone I have a pact with: then the sim's own reason shows as a toast
## and nothing is sent (lane pacts; the sim refuses it too). False = not sent.
func _send(cmd: Dictionary) -> bool:
	var no: String = sim.relations.pact_refusal(sim, me, cmd) if sim != null and sim.relations != null else ""
	if no == "":
		command.emit(cmd)
		return true
	var hud = main.get("hud") if main != null else null
	if hud != null:
		hud.toast(no)
	return false

## war-l6: the taken town under `sp` that has a card for me: its sign on the M map, a house of it in the world. -1 = none.
func _town_at(sp: Vector2) -> int:
	if not town.any():
		return -1
	if not _in_map():
		return town.town_at(_tile_of(to_tile(sp)))
	var m: Dictionary = CivMarks.mark_at(main.map_view, sim, sp, main.map_view._wp_px() + 1)
	return int(m.sid) if not m.is_empty() and town.has_card(int(m.sid)) else -1

## Left-click with nothing else to do: my walls piece under the cursor opens the wall inspector (true = used);
## anything else closes it and passes the click on.
func inspect_at(sp: Vector2) -> bool:
	var tn := _town_at(sp)
	if tn >= 0 and town.open(tn):
		inspector.close()
		return true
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
	if navy.escape(): return true
	if air.escape(): return true
	if _place_kind != "":
		cancel_place()
		return true
	if _tool != "":
		cancel_tool()
		return true
	if _boxing:
		_lpress = false
		_boxing = false
		return true
	if inspector.is_open():
		inspector.close()
		return true
	if town.is_open():
		town.dismiss()
		return true
	if _rdown or _dragging:
		_rdown = false
		_dragging = false
		return true
	return chips != null and chips.clear()

# --- Map-command: the army panel, order tools, box-select (v0.2.1 map-command) -------------------------------

## The army panel is up: the M map is open, the HUD is shown and I have at least one squad.
func panel_on() -> bool:
	return _in_map() and chips != null and chips.shown and chips.has_squads()

func active_tool() -> String:
	return _tool

## A panel button / hotkey. "all" selects every squad of mine, "hold" / "retreat" order the selection at once, the
## rest arm a tool for the next left-click on the map (the same button again disarms it).
func start_tool(t: String) -> void:
	if t == "all":
		select_all()
		return
	if chips == null or not chips.has_selection():
		return
	if planes_picked():
		return     # navy-n9: planes take air orders only (the air panel); the sim refuses a ground order (E_PLANES)
	if t == "hold" or t == "retreat":
		cancel_tool()
		chips.order(t)
		return
	if not TOOL_TITLE.has(t):
		return
	if t == "shell" and gun_squads().is_empty():
		var hud = main.get("hud") if main != null else null
		if hud != null:
			hud.toast(NO_GUNS)
		return
	if _tool == t:
		cancel_tool()
		return
	cancel_place()
	inspector.close()
	_tool = t
	_pts.clear()
	_ldown = false
	_ldrag = false
	_rdown = false
	_dragging = false

## navy-n9: a selected squad has based planes, so the ground tools are off (the air panel has their orders).
func planes_picked() -> bool:
	return chips != null and AirPanel.has_planes(_army(), Array(chips.selected))

## reach-2: the selected squads that can shell a spot (a living mortar, artillery piece or destroyer in them).
func gun_squads() -> Array:
	var out: Array = []
	var army = _army()
	if army == null or chips == null:
		return out
	for sq in chips.selected:
		if sq >= army.squads.n or army.squads.alive[sq] == 0:
			continue
		for u in army.squads.members[sq]:
			if (army.flags[u] & (AD.F_INDIRECT | AD.F_SHORE_FIRE)) != 0 and army.state[u] != AD.St.FREE and army.state[u] != AD.St.DOWNED:
				out.append(sq)
				break
	return out

func cancel_tool() -> void:
	_tool = ""
	_pts.clear()
	_ldown = false
	_ldrag = false

## Every squad of mine (the panel's All, Ctrl+A).
func select_all() -> void:
	if chips == null:
		return
	var ids := PackedInt32Array()
	chips._mine(_army(), ids)
	chips.set_selection(Array(ids))

## M map keys while the army panel is up (main._screen_key, before its own letters). Ctrl+A = all my squads; with
## squads selected: G move, F attack, E scout, B blockade, R patrol, H hold, X home, K shell. True = used.
func map_key(e: InputEventKey) -> bool:
	if not e.pressed or e.echo or not panel_on():
		return false
	if e.keycode == KEY_A and (e.ctrl_pressed or e.meta_pressed) and not e.alt_pressed and not e.shift_pressed:
		select_all()
		return true
	if e.ctrl_pressed or e.alt_pressed or e.meta_pressed or not chips.has_selection():
		return false
	if TOOL_KEYS.has(e.keycode):
		start_tool(TOOL_KEYS[e.keycode])
		return true
	return false

func _tool_input(e: InputEvent) -> bool:
	if e is InputEventMouseMotion:
		_mouse = e.position
		if not _ldown:
			return false
		if not _ldrag and e.position.distance_to(_l0) > DRAG_PX:
			_ldrag = true
		if _ldrag:
			_l1 = e.position
		return true
	if not (e is InputEventMouseButton):
		return false
	var b := e as InputEventMouseButton
	if b.button_index == MOUSE_BUTTON_RIGHT:
		if b.pressed:
			return true
		if _tool == "patrol" and not _pts.is_empty():   # right-click finishes the patrol route
			for c in patrol_cmds(int(sim.tick), Array(chips.selected), _pts, b.shift_pressed):
				command.emit(c)
		cancel_tool()
		return true
	if b.button_index != MOUSE_BUTTON_LEFT:
		return false
	if b.pressed:
		_ldown = true
		_ldrag = false
		_l0 = b.position
		_l1 = b.position
		_lt0 = to_tile(b.position)
		return true
	if not _ldown:
		return true
	_ldown = false
	var drag := _ldrag
	_ldrag = false
	_apply_tool(b.position, drag, b.shift_pressed)
	return true

## Scout radius (tiles) of a drag from tile a to tile b (wrapped), 1..SCOUT_R_MAX.
static func scout_radius(a: Vector2, b: Vector2) -> int:
	var w := float(Defs.WORLD_W)
	var dx := fposmod(b.x - a.x + w * 0.5, w) - w * 0.5
	return clampi(roundi(Vector2(dx, b.y - a.y).length()), 1, OrdersArmy.SCOUT_R_MAX)

## Left release with a tool armed: the order for every selected squad. Shift = queue it and keep the tool.
func _apply_tool(sp: Vector2, drag: bool, queue: bool) -> void:
	var ids: Array = gun_squads() if _tool == "shell" else Array(chips.selected)
	if ids.is_empty():
		cancel_tool()
		return
	var t := int(sim.tick)
	var a := _tile_of(_lt0)
	var te := to_tile(sp)
	var c := _tile_of(te)
	if a.y < 0 or a.y >= Defs.WORLD_H or c.y < 0 or c.y >= Defs.WORLD_H:
		return
	var cmd := {}
	match _tool:
		"move":
			cmd = Commands.army_order(t, ids, "move", a.x, a.y, queue, 0, c.x, c.y) if drag \
				else Commands.army_order(t, ids, "move", c.x, c.y, queue)
		"attack":
			var foe := -1 if drag else unit_at(sp, false)
			if foe >= 0:
				cmd = Commands.army_order(t, ids, "attack", -1, -1, queue, 0, -1, -1, foe)
			elif drag:
				cmd = Commands.army_order(t, ids, "engage", a.x, a.y, queue, 0, c.x, c.y)
			else:
				cmd = Commands.army_order(t, ids, "engage", c.x, c.y, queue)
		"scout":
			cmd = scout_cmd(t, ids, a, scout_radius(_lt0, te) if drag else 0, queue)
		"blockade":
			cmd = blockade_cmd(t, ids, a, c if drag else Vector2i(-1, -1), queue)
		"shell":
			queue = false   # (the sim starts a barrage at once, it never waits in the queue)
			cmd = Commands.army_order(t, ids, "fire_area", c.x, c.y)
		"patrol":
			if (_pts.is_empty() or _pts[_pts.size() - 1] != c) and _pts.size() < OrdersArmy.QMAX - 1:
				_pts.append(c)   # (a fresh patrol takes one extra slot for the squad's start point)
			return
	if not cmd.is_empty() and not _send(cmd):
		return     # (the tool stays armed for another target)
	if not queue:
		cancel_tool()

## Scout the area around `at` (radius r tiles; 0 = the sim's default).
static func scout_cmd(t: int, ids: Array, at: Vector2i, r: int, q: bool) -> Dictionary:
	return Commands.army_order(t, ids, "scout", at.x, at.y, q, clampi(r, 0, OrdersArmy.SCOUT_R_MAX))

## Blockade the line a -> b (b.x < 0 or b == a: a short line across the squad's way at a).
static func blockade_cmd(t: int, ids: Array, a: Vector2i, b: Vector2i, q: bool) -> Dictionary:
	if b.x < 0 or b == a:
		return Commands.army_order(t, ids, "blockade", a.x, a.y, q)
	return Commands.army_order(t, ids, "blockade", a.x, a.y, q, 0, b.x, b.y)

## A patrol route through pts (Vector2i): the first point replaces the orders (q = queue it instead), the rest
## are queued; the sim loops the points while only patrol points are queued.
static func patrol_cmds(t: int, ids: Array, pts: Array, q: bool) -> Array:
	var out: Array = []
	for i in pts.size():
		var p: Vector2i = pts[i]
		out.append(Commands.army_order(t, ids, "patrol", p.x, p.y, q or i > 0))
	return out

## Box-select may start: a left press on the open M map (army panel up and unfolded), not on one of my soldiers.
func _box_start(b: InputEventMouseButton) -> void:
	if not panel_on() or panel == null or panel.collapsed:
		return
	_lpress = true
	_boxing = false
	_l0 = b.position
	_l1 = b.position
	_lshift = b.shift_pressed

## Box-select: while the left button is held from _box_start, motion draws the box (the map does not pan) and the
## release selects my squads with a standing soldier inside it (Shift adds). A release without a drag passes on
## (main opens the building under it). True = used.
func _box_input(e: InputEvent) -> bool:
	if not _lpress:
		return false
	if e is InputEventMouseMotion:
		_mouse = e.position
		if not (e.button_mask & MOUSE_BUTTON_MASK_LEFT):
			_lpress = false   # the release went elsewhere (a menu, off the window)
			_boxing = false
			return false
		if not _boxing and e.position.distance_to(_l0) > DRAG_PX:
			_boxing = true
		_l1 = e.position
		return true
	if e is InputEventMouseButton and e.button_index == MOUSE_BUTTON_LEFT and not e.pressed:
		_lpress = false
		if not _boxing:
			return false
		_boxing = false
		var ids := box_ids(Rect2(_l0, e.position - _l0).abs())
		if _lshift:
			for sq in chips.selected:
				if not ids.has(sq):
					ids.append(sq)
		if ids.is_empty() and not _lshift:
			chips.clear()
		else:
			chips.set_selection(Array(ids))
		return true
	return false

## My squads with a standing soldier inside screen rect r.
func box_ids(r: Rect2) -> PackedInt32Array:
	var out := PackedInt32Array()
	var army = _army()
	if army == null or chips == null:
		return out
	var mine := PackedInt32Array()
	chips._mine(army, mine)
	for sq in mine:
		for u in army.squads.members[sq]:
			var s: int = army.state[u]
			if s == AD.St.FREE or s == AD.St.DOWNED or s == AD.St.GARRISON:
				continue
			if r.has_point(to_screen(army.x[u] / float(Defs.SUB), army.y[u] / float(Defs.SUB))):
				out.append(sq)
				break
	return out

# --- Placement tool -----------------------------------------------------------------------------------------

## Start placing `kind` (a Defs.BUILDINGS_ARMY id). Left-click places (walls / traps: drag a run), right-click or
## Esc stops. The barracks closes the tool once placed.
func start_place(kind: String) -> void:
	if not Defs.BUILDINGS_ARMY.has(kind) and kind != MINE and not Defs.is_bridge(kind):
		return
	inspector.close()
	cancel_tool()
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
		if _place_kind in RUN_KINDS or Defs.is_bridge(_place_kind):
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

var _tool_why := ""                       # tool_why() of the run previewed now

## small-9: why the tool in hand can lay nothing anywhere ("" = it can): what the sim refuses before or beside the
## ground itself (Sim._run, _wall_run, _trap_run, Walls.place_paid). Bridges ask Bridges.error, a landmine the armoury.
func tool_why() -> String:
	if sim == null or Defs.is_bridge(_place_kind) or _place_kind == MINE:
		return ""
	var wet: String = MeView.swim_why(sim, me)
	if wet != "" or _place_kind == "barracks":
		return wet
	var col = MeView.colony(sim, me)
	if col == null:
		return ""
	if _place_kind != "spike_trap":
		if Walls.kind_id(_place_kind) >= Walls.KINDS.size() and col.tech != null and not col.tech.kind_unlocked(_place_kind):
			return "not researched"
	var cost: Array = Defs.BUILDINGS_ARMY[_place_kind]["cost"]
	for r in cost.size():
		if int(col.stock[r]) < int(cost[r]):
			return "not enough %s" % Defs.RES_NAMES[r]
	return ""

## Recompute the previewed tiles and their reasons only when the run's ends (or the tool's own reason) changed.
func _refresh_run() -> void:
	var a := _p0 if _p0.x >= 0 else _hover
	var key := Vector4i(a.x, a.y, _hover.x, _hover.y)
	var tw := tool_why()
	if key == _run_key and not _run.is_empty() and tw == _tool_why:
		return
	_run_key = key
	_tool_why = tw
	_run_ok.clear()
	_why = ""
	if _place_kind == "barracks":
		_run = [_hover]
		var e: String = tw if tw != "" else sim.placement_error_for("barracks", _hover.x, _hover.y, me)
		_run_ok.append(1 if e == "" else 0)
		_why = e
		return
	if Defs.is_bridge(_place_kind):
		_refresh_bridge(a)
		return
	_run = Industry.road_run(a.x, a.y, _hover.x, _hover.y) if _place_kind in RUN_KINDS else [_hover]
	var col = MeView.colony(sim, me)
	if _place_kind == MINE and _why == "" and mines_left() <= 0:
		_why = "no landmines in the armoury"
	for p: Vector2i in _run:
		var e: String = sim._wall_tile_why(col, p.x, p.y) if col != null else "no colony"
		if e == "" and _place_kind == "coastal_gun" and not sim.shore_tile(p.x, p.y):
			e = "a coastal gun needs a shore tile (land next to open water)"
		if tw != "":
			e = tw
		if e == "" and _place_kind == MINE and _why != "":
			e = _why
		_run_ok.append(1 if e == "" else 0)
		if e != "" and _why == "":
			_why = e

## v0.2.2 bridge tool: before the press only the hovered tile; while dragging the water span the drag makes (plus
## both banks) green with its length and price, or the whole drag line red with Bridges.error's reason.
var _bridge_n := 0                        # deck tiles of the current valid drag, 0 = none / refused

func _refresh_bridge(a: Vector2i) -> void:
	_bridge_n = 0
	var col = MeView.colony(sim, me) if sim != null else null
	if _p0.x < 0:
		_run = [_hover]
		var lock := ""
		if col != null and not col.tech.kind_unlocked(_place_kind):
			lock = Bridges.error(col, _place_kind, _hover.x, _hover.y, _hover.x, _hover.y)
		_run_ok.append(0 if lock != "" else 1)
		_why = lock
		return
	var e: String = Bridges.error(col, _place_kind, a.x, a.y, _hover.x, _hover.y) if col != null else "no colony"
	if e != "":
		_run = Bridges.line(a.x, a.y, _hover.x, _hover.y)
		if _run.is_empty():
			_run = [a, _hover]
		for _p in _run:
			_run_ok.append(0)
		_why = e
		return
	var sp := Bridges.span(col.world, a.x, a.y, _hover.x, _hover.y)
	_bridge_n = int(sp.n)
	_run = [sp.a]
	for i in _bridge_n:
		_run.append(Vector2i(posmod(int(sp.x) + (i if int(sp.ax) == 0 else 0), Defs.WORLD_W), int(sp.y) + (i if int(sp.ax) == 1 else 0)))
	_run.append(sp.b)
	for _p in _run:
		_run_ok.append(1)

## "6 tiles: 18 logs, 12 planks" for the valid drag being previewed ("" when there is none).
func bridge_price_text() -> String:
	if _bridge_n <= 0 or not Defs.is_bridge(_place_kind):
		return ""
	var per: Array = Defs.BUILDINGS_BRIDGE[_place_kind].cost
	var tot: Array = []
	for r in per.size():
		tot.append(int(per[r]) * _bridge_n)
	return "%d tiles: %s" % [_bridge_n, Contract.cost_text(tot)]

## The placement label as drawn ("<name> - <reason>"), for tests and the click-through harness.
func place_label() -> String:
	var nm := place_title(_place_kind)
	var label := nm
	if _place_kind in RUN_KINDS and _run.size() > 1:
		label = "%s x%d" % [nm, _run.size()]
	var price := bridge_price_text()
	if price != "":
		label = "%s, %s" % [nm, price]
	if _why != "":
		label += " - " + _why
	return label

func _send_place() -> void:
	if _run.is_empty():
		return
	var t := int(sim.tick)
	var a: Vector2i = _run[0]
	if Defs.is_bridge(_place_kind):     # v0.2.2: only a drag the sim would take goes out (the label says why not)
		if _p0.x >= 0 and _bridge_n > 0 and _why == "":
			command.emit(Commands.bridge(t, _p0.x, _p0.y, _hover.x, _hover.y, _place_kind))
		_run_key = Vector4i(-9, -9, -9, -9)
		return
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
	if army != null and _in_map() and army.orders != null and army.orders._blk_any:
		for sq in mini(int(army.squads.n), int(army.orders.cap)):   # my other blockades stay drawn on the map
			if army.orders.head_kind(sq) == OrdersArmy.Kind.BLOCKADE and army.squads.alive[sq] != 0 \
					and army.squads.faction[sq] == AD.player_faction(me) and (chips == null or not chips.selected.has(sq)):
				_draw_blockade(army, sq, 0)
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
					var r := _ring_r()
					root.draw_arc(p, r + 1.0, 0.0, TAU, 20, SHADOW, RING_SHADOW_W)
					root.draw_arc(p, r, 0.0, TAU, 20, RING, RING_W)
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
	if _boxing:
		var br := Rect2(_l0, _l1 - _l0).abs()
		root.draw_rect(br, BOX_FILL)
		root.draw_rect(br, SHADOW, false, 3.0)
		root.draw_rect(br, RING, false, 1.5)
	if _tool != "":
		_draw_tool()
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

## reach-2: the spot a squad's big guns shell (it is not in the order queue): a line from the squad and a crosshair.
func _draw_shelling(army, sq: int) -> void:
	if army.squads.op[sq] != AD.Op.FIRE_AREA or army.fire_area_tx(sq) < 0:
		return
	var c := SquadChips.squad_centre(army, sq)
	if c.x < 0:
		return
	var col: Color = KIND_COL[OrdersArmy.Kind.ATTACK]
	var p := to_screen(army.squads.ox[sq] / float(Defs.SUB), army.squads.oy[sq] / float(Defs.SUB))
	_dashed(to_screen(c.x / float(Defs.SUB), c.y / float(Defs.SUB)), p, col)
	_crosshair(p, col)

func _crosshair(p: Vector2, col: Color) -> void:
	for pass_i in 2:
		var ink := SHADOW if pass_i == 0 else col
		var w := 4.0 if pass_i == 0 else 2.0
		root.draw_arc(p, 8.0, 0.0, TAU, 20, ink, w)
		for d: Vector2 in [Vector2.UP, Vector2.DOWN, Vector2.LEFT, Vector2.RIGHT]:
			root.draw_line(p + d * 4.0, p + d * 13.0, ink, w)

## Squad centre -> each queued order point (attack: the target's position).
func _draw_path(army, sq: int) -> void:
	var O = army.orders
	if O == null:
		return
	var n: int = O.queue_len(sq)
	if n <= 0:
		_draw_shelling(army, sq)
		return
	var c := SquadChips.squad_centre(army, sq)
	if c.x < 0:
		return
	var prev := to_screen(c.x / float(Defs.SUB), c.y / float(Defs.SUB))
	var first := Vector2()
	var has_first := false
	var loop := n >= 2
	for i in n:
		var b: int = O._rec(sq, i)
		var k: int = O.q[b + OrdersArmy.F_KIND]
		if k != OrdersArmy.Kind.PATROL:
			loop = false
		if k == OrdersArmy.Kind.BLOCKADE:
			var m := _draw_blockade(army, sq, i)
			_dashed(prev, m, KIND_COL[k])
			prev = m
			continue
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
		if k == OrdersArmy.Kind.SCOUT:
			_dashed_arc(p, maxf(6.0, O.q[b + OrdersArmy.F_ARG] * _px_per_tile()), col)
		root.draw_circle(p, 4.0, SHADOW)
		root.draw_circle(p, 3.0, col)
		if not has_first:
			first = p
			has_first = true
		prev = p
	if loop and has_first and prev != first:
		_dashed(prev, first, KIND_COL[OrdersArmy.Kind.PATROL])   # patrol points cycle: close the loop

## Queue record i of squad sq is a blockade: the barrier (ink + a wooden log with X stakes; faint while the
## squad is not on the line yet). Returns the line's middle (screen).
func _draw_blockade(army, sq: int, i: int) -> Vector2:
	var O = army.orders
	var e: PackedInt32Array = O.blockade_ends(O._rec(sq, i))
	var a := to_screen(e[0] + 0.5, e[1] + 0.5)
	var b := to_screen(e[2] + 0.5, e[3] + 0.5)
	_draw_barrier(a, b, i == 0 and O.blockade_manned(army, sq))
	return a.lerp(b, 0.5)

func _draw_barrier(a: Vector2, b: Vector2, manned: bool) -> void:
	var ppt := _px_per_tile()
	var w := clampf(ppt * 0.5, 4.0, 12.0)
	var al := 1.0 if manned else 0.55
	var d := a.distance_to(b)
	if d < 1.0:
		b = a + Vector2(1.0, 0.0)
		d = 1.0
	var dir := (b - a) / d
	var nrm := Vector2(-dir.y, dir.x)
	root.draw_line(a - dir * w * 0.5, b + dir * w * 0.5, Color(SHADOW, 0.85 * al), w + 4.0)
	root.draw_line(a - dir * w * 0.5, b + dir * w * 0.5, Color(LOG, al), w)
	root.draw_line(a - dir * w * 0.5 - nrm * w * 0.25, b + dir * w * 0.5 - nrm * w * 0.25, Color(LOG_HI, al), maxf(1.0, w * 0.22))
	var step := maxf(12.0, ppt * 1.5)
	var nst := maxi(1, int(d / step))
	var s := w * 0.95
	for j in nst + 1:
		var p := a.lerp(b, float(j) / nst)
		for v in [Vector2(s, s), Vector2(s, -s)]:
			root.draw_line(p - v, p + v, Color(SHADOW, al), 4.0)
		for v in [Vector2(s, s), Vector2(s, -s)]:
			root.draw_line(p - v, p + v, Color(LOG_HI, al), 2.0)

## A dashed circle (the scout area).
func _dashed_arc(c: Vector2, r: float, col: Color) -> void:
	var segs := clampi(int(r * TAU / 10.0), 12, 96)
	for j in segs:
		if j % 2 == 1:
			continue
		var a0 := TAU * j / segs
		var a1 := TAU * (j + 1) / segs
		root.draw_arc(c, r, a0, a1, 3, SHADOW, 4.0)
		root.draw_arc(c, r, a0, a1, 3, col, 2.0)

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

## The armed tool's preview under the cursor and its label (the placement label's style).
func _draw_tool() -> void:
	var ppt := _px_per_tile()
	var col: Color = KIND_COL[0]
	match _tool:
		"move", "attack":
			col = KIND_COL[OrdersArmy.Kind.MOVE if _tool == "move" else OrdersArmy.Kind.ENGAGE]
			if _ldown and _ldrag:
				root.draw_line(_l0, _l1, SHADOW, 5.0)
				root.draw_line(_l0, _l1, col, 3.0)
			else:
				root.draw_arc(_mouse, 6.0, 0.0, TAU, 16, SHADOW, 4.0)
				root.draw_arc(_mouse, 6.0, 0.0, TAU, 16, col, 2.0)
		"shell":
			col = KIND_COL[OrdersArmy.Kind.ATTACK]
			_crosshair(_mouse, col)
		"scout":
			col = SCOUT_COL
			var c := _l0 if _ldown else _mouse
			var r := OrdersArmy.SCOUT_R_DEFAULT * ppt
			if _ldown and _ldrag:
				r = scout_radius(_lt0, to_tile(_l1)) * ppt
			_dashed_arc(c, maxf(6.0, r), col)
			root.draw_circle(c, 4.0, SHADOW)
			root.draw_circle(c, 3.0, col)
		"blockade":
			col = KIND_COL[OrdersArmy.Kind.BLOCKADE]
			if _ldown and _ldrag:
				_draw_barrier(_l0, _l1, true)
			else:
				var h := OrdersArmy.BLOCKADE_HALF_DEFAULT * ppt
				_draw_barrier(_mouse - Vector2(0.0, h), _mouse + Vector2(0.0, h), false)
		"patrol":
			col = KIND_COL[OrdersArmy.Kind.PATROL]
			var prev := Vector2()
			for i in _pts.size():
				var sp := to_screen(_pts[i].x + 0.5, _pts[i].y + 0.5)
				if i > 0:
					_dashed(prev, sp, col)
				root.draw_circle(sp, 5.0, SHADOW)
				root.draw_circle(sp, 4.0, col)
				prev = sp
			if not _pts.is_empty():
				_dashed(prev, _mouse, Color(col, 0.6))
				if _pts.size() >= 2:
					_dashed(_mouse, to_screen(_pts[0].x + 0.5, _pts[0].y + 0.5), Color(col, 0.35))
	var label := String(TOOL_TITLE.get(_tool, _tool))
	if _tool == "scout" and _ldown and _ldrag:
		label += "  r %d" % scout_radius(_lt0, to_tile(_l1))
	elif _tool == "patrol" and not _pts.is_empty():
		label += "  %d point%s" % [_pts.size(), "" if _pts.size() == 1 else "s"]
	var n: int = 0 if chips == null else (gun_squads().size() if _tool == "shell" else chips.selected.size())
	label += "  (%d squad%s)" % [n, "" if n == 1 else "s"]
	var hint := String(TOOL_HINT.get(_tool, "")) + (" Esc stops." if _tool == "shell" else " Shift = queue. Esc stops.")
	_cursor_label(label, hint, col.lerp(TEXT, 0.5))

func _cursor_label(label: String, hint: String, col: Color) -> void:
	if _font == null:
		_font = PixelFont.get_font_outlined()
	_label_block(label, hint, col)

## v0.2.2: the cursor label block (title in `col`, hint under it) drawn whole on screen at 1280 and 1920: a line
## wider than the screen wraps at spaces, the block stays inside the canvas (it flips above the cursor at the bottom
## edge), and it never covers the top-right badge ("PAUSED   Zoom 1x", the players chip under it) nor a waypoint name:
## it slides down past them. The bridge drag's "too long" reason reached the screen edge and sat on the badge.
func _label_block(label: String, hint: String, col: Color) -> void:
	var b := label_layout(label, hint)
	hint_rect = b.rect
	if b.back:
		root.draw_rect(b.rect, HINT_BACK)
	for i in b.lines.size():
		root.draw_string(_font, b.at + Vector2(0.0, b.lh * i), b.lines[i], HORIZONTAL_ALIGNMENT_LEFT, -1, b.fs,
			col if i < b.titles else HINT_TEXT)

## Where that block stands and how it is broken: {rect, at (first baseline), lines, titles, lh, fs, back}. Draws nothing.
## A15: on the map a block that finds no place clear of the cards in one long line is broken shorter.
const HINT_SHARES := [1.0, 0.6, 0.42, 0.33]    # of the longest line
func label_layout(label: String, hint: String) -> Dictionary:
	var first := _label_try(label, hint, 1.0)
	if not _in_map() or _off_cards(first.rect):
		return first
	for share: float in HINT_SHARES.slice(1):
		var b := _label_try(label, hint, share)
		if _off_cards(b.rect):
			return b
	return first

func _label_try(label: String, hint: String, share: float) -> Dictionary:
	if _font == null:
		_font = PixelFont.get_font_outlined()
	var k := float(GameTheme.ui_scale)
	var fs := PixelFont.size_for(GameTheme.ui_scale)
	var edge := 12.0 * k                     # the screen's gold frame is ~5k wide: keep text off it on the right
	var fixed := hint_fixed()
	var maxw := maxf(40.0 * k, (root.size.x - (2.0 * (HINT_EDGE + HINT_PAD) * k if fixed else 4.0 * k + edge)) * share)
	var top := wrap_text(_font, label, fs, maxw)
	var lines := top.duplicate()
	if hint != "":
		lines.append_array(wrap_text(_font, hint, fs, maxw))
	var w := 0.0
	for ln in lines:
		w = maxf(w, _font.get_string_size(ln, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x)
	var lh := float(fs) + 2.0 * k
	var h := lh * lines.size()
	var asc := _font.get_ascent(fs)
	var out := {"lines": lines, "titles": top.size(), "lh": lh, "fs": fs, "back": fixed}
	if fixed:
		var high := h + 2.0 * HINT_PAD * k
		out.rect = hint_spot(root.size, high, HINT_EDGE * k, _hint_blocks())
		if not _off_cards(out.rect):      # A15: at 320 wide with the key card open the strip climbed behind the goal cards
			var room := Rect2(Vector2.ZERO, root.size).grow(-HINT_EDGE * k)
			out.rect.size.x = minf(w + 2.0 * HINT_PAD * k, room.size.x)
			out.rect.position = CommandMode.tag_spot(out.rect.position, out.rect.size, room, map_cards(), k)
		out.at = out.rect.position + Vector2(HINT_PAD * k, HINT_PAD * k + asc)
		return out
	var at := _mouse + Vector2(10.0, 18.0) * k
	at.x = clampf(at.x, 4.0 * k, maxf(4.0 * k, root.size.x - w - edge))   # near the right edge it stays on screen
	if at.y - asc + h > root.size.y - 4.0 * k:                                  # near the bottom it goes above the cursor
		at.y = maxf(4.0 * k + asc, _mouse.y - 6.0 * k - h + asc)
	at = _off_wp_labels(at, w, fs, k, h)
	at = label_clear_of(at, w, asc, h, _hud_boxes(), Vector2.ZERO, 2.0 * k)
	at = off_keys(at, w, asc, h, k)
	out.at = at
	out.rect = Rect2(at.x, at.y - asc, w, h)
	return out

## Lane reach-3: on the map of a narrow window every hint has one fixed place instead of the pointer's.
func hint_fixed() -> bool:
	return _in_map() and GameTheme.narrow(root.size)

## Lane reach-3: a label block moved off the map's key card (the NAVY and AIR labels use it too, `more` = their panels).
func off_keys(at: Vector2, w: float, asc: float, h: float, k: float, more: Array[Rect2] = []) -> Vector2:
	if not _in_map() or not main.map_view.has_method("key_rects"):
		return at
	var boxes := _name_boxes()
	boxes.append_array(more)
	for r: Rect2 in main.map_view.key_rects():
		at = label_off_card(at, w, asc, h, Rect2(r.position - root.global_position, r.size), boxes, 2.0 * k)
	var up := Vector2(0.0, asc)
	if not _off_cards(Rect2(at - up, Vector2(w, h))):     # A15: the nearest place that lies on no card, name or the pointer
		boxes.append_array(map_cards())
		boxes.append(Rect2(_mouse, Vector2.ZERO).grow(4.0 * k))
		var room := Rect2(4.0 * k, 4.0 * k, root.size.x - 16.0 * k, root.size.y - 8.0 * k)
		at = CommandMode.tag_spot(at - up, Vector2(w, h), room, boxes, 2.0 * k) + up
	return at

## A15: every card, bar and button of the map page on screen now (screen rects): a tool's hint lies on none of them.
func map_cards() -> Array:
	var out := _hint_blocks()
	for n in [panel, navy.panel if navy != null else null, air]:
		if n is Control and n.is_visible_in_tree():
			out.append(n.get_global_rect())
	for nm in ["_wp_panel", "_power_btn", "_power_box"]:
		var c = main.map_view.get(nm)
		if c is Control and c.is_visible_in_tree():
			out.append(c.get_global_rect())
	for own in [["hud_colony", "top_rect"], ["hud", "_goal_cards_rect"], ["hud", "_clock_card_rect"], ["hud_survival", "banner_rect"]]:
		var h = main.get(own[0])
		if h is Object and is_instance_valid(h) and h.has_method(own[1]):
			out.append(h.call(own[1]))
	return out.filter(func(r: Rect2) -> bool: return r.has_area())

func _off_cards(at: Rect2) -> bool:
	for r: Rect2 in map_cards():
		if r.grow(-0.5).intersects(at):
			return false
	return true

## Lane reach-3: what the hint's fixed place in a narrow window stands above: the squad strip, the hero's bars, the menu
## bar (_card_blocks), the hotbar's row and the map's "Keys" button with its card.
func _hint_blocks() -> Array:
	var out := _card_blocks()
	var hc = main.get("hud_colony")
	if hc != null and is_instance_valid(hc) and hc.has_method("bottom_rects"):
		out.append_array(hc.bottom_rects())
	if main.map_view.has_method("key_rects"):
		out.append_array(main.map_view.key_rects())
	return out

## The lowest full-width strip `h` high in a window of `vp` that lies on none of `blocks` (screen rects). Pure (tests).
static func hint_spot(vp: Vector2, h: float, edge: float, blocks: Array) -> Rect2:
	var at := Rect2(edge, vp.y - edge - h, vp.x - 2.0 * edge, h)
	for _pass in blocks.size():
		var y := at.end.y
		for r: Rect2 in blocks:
			if r.has_area() and r.intersects(at):
				y = minf(y, r.position.y - edge * 0.5)
		if y >= at.end.y:
			break
		at.position.y = y - h
	return at

## The badge, the players chip and the waypoint names in this canvas's coordinates.
func _name_boxes() -> Array[Rect2]:
	var out := _hud_boxes()
	if main.map_view.has_method("wp_label_boxes"):
		var off: Vector2 = main.map_view.overlay_origin() - root.global_position
		for b: Rect2 in main.map_view.wp_label_boxes():
			out.append(Rect2(b.position + off, b.size))
	return out

## Lane reach-3: a label block (as in label_clear_of) that meets the map's key card goes above it or left of it: the
## shorter way that is on screen and clear of `boxes`; when both cover a name, the shorter one on screen. Pure (tests).
static func label_off_card(at: Vector2, w: float, asc: float, h: float, card: Rect2, boxes: Array[Rect2], gap: float) -> Vector2:
	if not card.grow(gap).intersects(Rect2(at.x, at.y - asc, w, h)):
		return at
	var ways: Array[Vector2] = []
	var up := Vector2(at.x, card.position.y - gap - h + asc)
	var left := Vector2(card.position.x - gap - w, at.y)
	if up.y - asc >= gap:
		ways.append(up)
	if left.x >= gap:
		ways.append(left)
	if ways.size() == 2 and at.distance_to(ways[1]) < at.distance_to(ways[0]):
		ways.reverse()
	for p in ways:
		var blk := Rect2(p.x, p.y - asc, w, h)
		if not boxes.any(func(b: Rect2) -> bool: return b.intersects(blk)):
			return p
	return ways[0] if not ways.is_empty() else at

## The top-right badge and the players chip under it, in this canvas's coordinates (none when hidden or absent).
func _hud_boxes() -> Array[Rect2]:
	var out: Array[Rect2] = []
	if not (main is Object) or root == null:
		return out
	var hud = main.get("hud")
	if not (hud is Object):
		return out
	for nm in ["status_label", "players_chip"]:
		var c = hud.get(nm)
		if c is Control and (c as Control).is_visible_in_tree():
			var r: Rect2 = (c as Control).get_global_rect()
			if r.size.x > 0.0 and r.size.y > 0.0:
				out.append(Rect2(r.position - root.global_position, r.size))
	return out

## `text` split at spaces into lines no wider than `maxw` at size `fs` (one line when it fits; a single word wider
## than `maxw` keeps its own line). Pure (tests).
static func wrap_text(font: Font, text: String, fs: int, maxw: float) -> PackedStringArray:
	var out := PackedStringArray()
	if font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x <= maxw:
		out.append(text)
		return out
	var line := ""
	for word in text.split(" "):
		var t: String = word if line == "" else line + " " + word
		if line != "" and font.get_string_size(t, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x > maxw:
			out.append(line)
			line = word
		else:
			line = t
	if line != "":
		out.append(line)
	return out

## v0.2.1 polish: on the map the two-line cursor label (title + hint, baseline `at`, `w` wide) never sits on a
## waypoint's name (the patrol hint covered "Home"): it slides down past the name boxes map_view drew last frame.
func _off_wp_labels(at: Vector2, w: float, fs: int, k: float, h := -1.0) -> Vector2:
	if not _in_map() or not main.map_view.has_method("wp_label_boxes"):
		return at
	var off: Vector2 = main.map_view.overlay_origin() - root.global_position
	return label_clear_of(at, w, _font.get_ascent(fs), h if h > 0.0 else 2.0 * fs + 2.0 * k, main.map_view.wp_label_boxes(), off, 2.0 * k)

## Baseline `at` of a label block (`asc` above the baseline, `h` tall, `w` wide) moved down until the block clears
## every box (boxes + `off` = this canvas's coordinates) by `gap`. Pure (tests); a few rect tests, no allocation.
static func label_clear_of(at: Vector2, w: float, asc: float, h: float, boxes: Array[Rect2], off: Vector2, gap: float) -> Vector2:
	for _pass in boxes.size() + 1:
		var hit := false
		var blk := Rect2(at.x, at.y - asc, w, h)
		for b: Rect2 in boxes:
			var r := Rect2(b.position + off, b.size)
			if r.grow(gap).intersects(blk):
				at.y = r.end.y + gap + asc
				hit = true
				break
		if not hit:
			break
	return at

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
	var label := place_label()
	if _in_map() and not main.map_view.can_place():
		label = "Zoom the map in to place " + nm
	var hint := "Drag to lay a line. Right-click or Esc to stop." if _place_kind in RUN_KINDS \
		else "Click to place. Right-click or Esc to stop."
	if Defs.is_bridge(_place_kind):
		hint = "Drag from one bank to the other. Right-click or Esc to stop."
	_label_block(label, hint, BAD_TEXT if _why != "" else TEXT)

## The placement label's name of `kind` (the landmine tool has its own title).
static func place_title(kind: String) -> String:
	if kind == MINE:
		return "Landmine"
	if Defs.is_bridge(kind):
		return String(Defs.BUILDINGS_BRIDGE[kind].name)
	return String(Defs.BUILDINGS_ARMY.get(kind, {}).get("name", kind))

## Landmines in my armoury (the mine tool spends one per tile), 0 none.
func mines_left() -> int:
	var col = MeView.colony(sim, me) if sim != null else null
	var ar = CA.arms_of(col) if col != null else null
	return int(ar.total(Arms.Arms.LANDMINE)) if ar != null else 0
