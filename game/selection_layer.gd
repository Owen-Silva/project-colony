extends Node2D
## Colonist selection + direct orders, the view side (lane orders, 2026-12-05; DESIGN "Orders (direct control)").
## The selection is VIEW ONLY (never sim state). Orders leave as Commands.order / Orders.cmd_edit through
## main.sim.enqueue; sim/orders.gd decides what they mean when they apply (lockstep-safe).
## Nodes: this one sits in main.world_root after colony_view (same local px: unwrapped world px - floating origin)
## and draws walk flags, idle markers and the drag rectangles; `areas_node` holds one AreaView per work area;
## `under` (rings under the feet) sits just before the y-sort; `panel` (ui/selection_panel.gd) and `menu`
## (ui/area_menu.gd, the right-click area menu) are screen UI.
## Input: main._unhandled_input asks handle_input() first (false = main's normal controls run, unchanged); while
## command mode is on (main.command.active, game/command_mode.gd) command mode asks it instead and keeps the
## wheel / middle / pan / area tool. Outside command mode:
##   left click a colonist = select it (Shift toggles); left drag from open ground = box select (Shift adds; not while
##   a creature is within reach of the hero, so held-left fighting stays as it was); a left click on open ground clears;
##   right press on an area's LABEL = the area menu (even with nobody selected);
##   WITH a selection: right click = order at that tile, right drag = work area (the selection's own "clear" area).
##   Without one, right click is untouched. main.escape() calls escape() (menu, else Stop + clear).
## In command mode: left on a colonist = select (no hero-reach rules), Shift+left anywhere else = box, other left
##   presses = command mode's pan; right on an area (body or label) = the menu, else with a selection order / area
##   as above, else swallowed.
## Work areas (lane command-areas): one AreaView child per area, redrawn only when ITS look changes (count, workers,
## kind, priority, paused, zoom weight, menu highlight); moved, not redrawn, when the floating origin / near copy
## moves; hidden (no draw, no recount) off screen. Remaining tiles: a mask texture (1 texel per tile) drawn with one
## draw_texture_rect through a shared shader (corner ticks per tile, a soft tint below TINT_ZOOM), rebuilt natively
## (Image.set_data) only when a recount pass found a change. Recounts are SLICED: at most SCAN_BUDGET listed tiles
## per frame for all areas (SCAN_RATE per second spread over the frames), round-robin, each area at most every
## AREA_RECOUNT_S and, when nothing that could change it moved (its list, its chunks' terrain, buildings, orders),
## only every AREA_QUIET_S; a frame's recount also stops past SCAN_USEC. Idle frames allocate nothing.

const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const Orders = preload("res://sim/orders.gd")
const P = preload("res://game/art/palette.gd")
const PixelFont = preload("res://ui/theme/pixel_font.gd")
const SelectionPanel = preload("res://ui/selection_panel.gd")
const AreaMenu = preload("res://ui/area_menu.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const AreaStyle = preload("res://game/area_style.gd")
const ViewApi = preload("res://sim/citizens/view_api.gd")   # lane cit-view
const MeView = preload("res://game/me_view.gd")
const TPX := Defs.TILE_PX
const DRAG_PX := 6.0             # screen px the mouse must move before a press becomes a drag
const FLAG_S := 1.6              # seconds a walk flag / target mark takes to fade
const AREA_RECOUNT_S := 0.25     # an on-screen area is re-counted at most this often...
const AREA_QUIET_S := 10.0       # ...and only this often when nothing that could change its count moved
const SCAN_RATE := 16384.0       # listed tiles per second all recounts together may check...
const SCAN_BUDGET := 384         # ...but never more than this many in one frame
const SCAN_MIN := 32             # (and at least this many, so a pass always ends)
const SCAN_USEC := 300           # a frame's recount also stops past this many usec (a slow machine stays smooth)
const WORKERS_S := 0.25          # orders.workers_by_area refresh
const MENU_S := 0.1              # area menu text refresh
const TINT_ZOOM := 0.75          # below this zoom the remaining tiles get a soft tint instead of corner ticks
const DASH_STRIP := 2060         # px of the pre-made dash strip (a 64-tile side + ink; multiple of the 10-px period)

const MARK_SHADER := """
shader_type canvas_item;
// One draw for every remaining tile of a work area: TEXTURE is the area's mask (1 texel per tile, R = still to do),
// mark_tex the 32 x 32 corner-tick mark. tint = 1 below 0.75x zoom: a soft inset square per tile instead.
uniform sampler2D mark_tex : filter_nearest, repeat_enable;
uniform float tint = 0.0;
void fragment() {
	float on = texture(TEXTURE, UV).r;
	float ma = COLOR.a;                       // the node's modulate alpha (paused areas are dimmed)
	vec2 f = fract(UV / TEXTURE_PIXEL_SIZE);
	vec4 m = texture(mark_tex, f);
	m.a *= 0.55;
	vec2 e = abs(f - vec2(0.5));
	vec4 soft = vec4(1.0, 1.0, 1.0, max(e.x, e.y) < 0.36 ? 0.24 : 0.07);
	vec4 c = mix(m, soft, tint);
	COLOR = vec4(c.rgb, c.a * on * ma);
}
"""

## One work area on screen (a child of areas_node; position = the area's top-left in local px). Draws its outline
## and tag (connected by the layer, cached by Godot until queue_redraw); `marks` draws the remaining-tile mask.
## Also runs its own recount pass (in place on its own byte arrays: no copies).
class AreaView extends Node2D:
	const DefsV = preload("res://sim/defs.gd")
	var id := 0
	var w := 0
	var h := 0
	var img: Image
	var tex: ImageTexture
	var bits := PackedByteArray()     # published marks, 1 byte per tile (255 = still to do)
	var nxt := PackedByteArray()      # the pass being counted
	var marks: Node2D
	var count := -1                   # published "N left" (-1 = the first pass has not ended)
	var scan_list: Array = []         # the list the running pass walks (the area's list when it started)
	var scan_i := -1                  # next index; -1 = no pass running
	var scan_n := 0
	var due := 0.0                    # earliest start of the next pass (layer seconds)
	var last_pass := -1.0e9
	var sig_list: Array = []          # what could change the count, as of the last pass start
	var sig_size := -1
	var sig_blocked := -1
	var chunks: Array = []            # Vector2i chunk coords the rect covers (<= 3 x 3 for a 64-tile area)
	var snaps: Array = []             # hash() of those chunks (the world edits chunk arrays in place: no reference)
	var sig_ver := -1
	var shown := false                # on screen (visible)
	var stale := true                 # its look changed while it was hidden: redraw when shown
	var d_count := -2                 # the look last laid out
	var d_workers := -1
	var d_kind := ""
	var d_prio := -1
	var d_paused := -1
	var d_open := -1
	var d_k := -1.0
	var d_hl := false
	var d_t := -1.0                   # tag world scale last laid out (GameTheme.ui_scale / zoom)
	var t_s := 1                      # tag layout in tag px (art px x t_s = GameTheme.ui_scale): screen px
	var t_inv := 1.0                  # tag px -> local (world) px: 1 / zoom, so the tag is a constant screen size
	var t_box := Rect2()
	var t_text := ""
	var t_text_x := 0.0
	var t_glyph_x := -1.0
	var t_work := ""
	var t_work_x := 0.0
	var t_prio_x := -1.0
	var tag_rect := Rect2()           # hit box of the label (tag + icon), local
	var t_dy := 0.0                   # lane integ3: the label pushed down (local px) to clear command mode's bar
	var redraws := 0                  # tests: redraws asked for

	func setup(ar: Dictionary) -> void:
		id = int(ar.id)
		w = maxi(1, int(ar.w))
		h = maxi(1, int(ar.h))
		bits.resize(w * h)
		nxt.resize(w * h)
		img = Image.create_from_data(w, h, false, Image.FORMAT_R8, bits)
		tex = ImageTexture.create_from_image(img)
		var cn: int = DefsV.CHUNK_SIZE
		var xs := {}
		var ys := {}
		for dx in w:
			xs[posmod(int(ar.x) + dx, DefsV.WORLD_W) / cn] = true
		for dy in h:
			var ty := int(ar.y) + dy
			if ty >= 0 and ty < DefsV.WORLD_H:
				ys[ty / cn] = true
		for cy in ys:
			for cx in xs:
				chunks.append(Vector2i(cx, cy))
				snaps.append(0)

	func begin(list: Array) -> void:
		scan_list = list
		scan_i = 0
		scan_n = 0
		nxt.fill(0)

	## Checks up to `budget` listed tiles of the running pass, stopping early past `stop_usec`; returns how many it
	## checked. The check is Orders.fits inlined (`fit` = its answer per terrain for this kind, from the same
	## constants; terrain read straight from the chunk, fetched once per chunk run): ~8x cheaper than calling it.
	## The pass end publishes the count and, only if a tile changed, the mask (one native upload).
	func scan(world, ar: Dictionary, budget: int, fit: PackedByteArray, stop_usec: int) -> int:
		var end := mini(scan_list.size(), scan_i + budget)
		var start := scan_i
		var x0 := int(ar.x)
		var y0 := int(ar.y)
		var ww: int = DefsV.WORLD_W
		var wh: int = DefsV.WORLD_H
		var cn: int = DefsV.CHUNK_SIZE
		var blocked: Dictionary = world.blocked
		var ck := -1
		var chunk := PackedByteArray()
		var i := scan_i
		while i < end:
			if (i - start) & 31 == 31 and Time.get_ticks_usec() > stop_usec:
				break                         # out of time this frame: go on next frame
			var tk: int = scan_list[i]
			i += 1
			var ty := tk / ww
			if ty < 0 or ty >= wh:
				continue
			var tx := tk - ty * ww
			var cx := tx / cn
			var cy := ty / cn
			var k := cy * 1000003 + cx
			if k != ck:
				ck = k
				chunk = world.get_chunk(cx, cy)
			if fit[chunk[(ty - cy * cn) * cn + (tx - cx * cn)]] == 0 or blocked.has(tk):
				continue
			var lx := posmod(tx - x0, ww)
			var ly := ty - y0
			if lx >= w or ly < 0 or ly >= h:
				continue
			var at := ly * w + lx
			if nxt[at] == 0:
				nxt[at] = 255
				scan_n += 1
		var used := i - start
		scan_i = i
		if scan_i >= scan_list.size():
			scan_i = -1
			count = scan_n
			if nxt != bits:
				var t := bits
				bits = nxt
				nxt = t
				img.set_data(w, h, false, Image.FORMAT_R8, bits)
				tex.update(img)
		return used

	## Tests: tiles the published mask marks.
	func marked() -> int:
		return bits.count(255)

var main
var me := 0                      # MP-VIEW: my pid (main._push_me). Selection, orders and areas are MY colony's only
var _me_seen := 0                # the pid the selection / area views belong to (a change clears them, like a new sim)
var sim                          # the sim last seen (a new game / load clears everything)
var selected := {}               # colonist id -> true (view only)
var under: Node2D                # rings, under the y-sorted world
var areas_node: Node2D           # one AreaView per work area
var panel                        # ui/selection_panel.gd
var menu                         # ui/area_menu.gd
var scan_spent := 0              # bench / tests: listed tiles the recounts checked last frame
var area_usec := 0               # bench / tests: usec of the work-area view work last frame
var _now := 0.0
var _lpress := Vector2.INF       # left press on open ground (a possible box)
var _lshift := false
var _lground := false            # that press was on empty ground (a click there clears)
var _lcmd := false               # that press was command mode's Shift+press (a box is always allowed)
var _boxing := false
var cit_view                     # game/citizen_view.gd (lane cit-view): crests, ghosts, bubbles, citizen tooltip
var _rpress := Vector2.INF       # right press with a selection (order or area)
var _rdrag := false
var _flags: Array = []           # [tile Vector2i, born seconds, "walk" | "target"]
var _alive := {}                 # colonist id -> agent dict, this frame (only built when needed)
var _drew := false               # the over layer drew something last frame (clear it once)
var _views := {}                 # area id -> AreaView
var _scan_ids: Array = []        # area ids, recount order
var _scan_at := 0
var _seen_ver := -1              # orders.version the views were last synced to
var _workers := {}               # area id -> colonist ids on it (orders.workers_by_area, WORKERS_S)
var _workers_t := 0.0
var _zoom_seen := -1.0
var _look_dirty := true          # something an area tag shows may have changed (see _update_views)
var _cam_seen := Vector2.INF     # camera / origin / near copy / screen / away as of the last view pass
var _half_seen := Vector2.ZERO
var _org_seen := Vector2.INF
var _ux_seen := INF
var _away_seen := false
var _bar_seen := Rect2()          # lane integ3: command mode's bar (screen rect) as of the last view pass
var _menu_area := 0              # the area the menu is about (0 = closed)
var _menu_t := 0.0
var _mark_mat: ShaderMaterial
var _ring_tex: ImageTexture
var _ring_w_tex: ImageTexture    # the ring in light grey, tinted per area kind (the menu area's workers)
var _idle_tex: ImageTexture
var _done_tex: ImageTexture      # orders2: the idle bubble with a tick (their work area is cleared)
var _flag_tex: ImageTexture
var _mark_tex: ImageTexture
static var _dash_tex: Array = [] # [horizontal strip, vertical strip] (white core on ink, modulated per kind)
static var _fits := {}           # area kind -> PackedByteArray: Orders.fits per terrain id (see _fit)

func setup(m) -> void:
	main = m
	_ring_tex = _make_ring()
	_ring_w_tex = _make_ring(true)
	_idle_tex = _make_idle()
	_done_tex = _make_idle(true)
	_flag_tex = _make_flag()
	_mark_tex = _make_mark()
	var sh := Shader.new()
	sh.code = MARK_SHADER
	_mark_mat = ShaderMaterial.new()
	_mark_mat.shader = sh
	_mark_mat.set_shader_parameter("mark_tex", _mark_tex)
	m.world_root.add_child(self)
	cit_view = preload("res://game/citizen_view.gd").new()   # lane cit-view: draws above the selection marks
	cit_view.setup(m)
	under = Node2D.new()
	under.name = "SelectionRings"
	under.visible = false
	under.draw.connect(_draw_under)
	m.world_root.add_child(under)
	m.world_root.move_child(under, m.ysort.get_index())     # just under the y-sorted world
	areas_node = Node2D.new()
	areas_node.name = "WorkAreas"
	add_child(areas_node)
	panel = SelectionPanel.new()
	m.add_child(panel)
	panel.stop_pressed.connect(stop_selected)
	menu = AreaMenu.new()
	m.add_child(menu)
	menu.chose.connect(_menu_chose)
	menu.closed.connect(_menu_closed)

# --- Queries ----------------------------------------------------------------------------------------

## MP-VIEW: MY colony / orders. In a shared world sim.colony / sim.orders are player 0's between steps; single
## player returns them exactly as before. Others' colonists are never hit-tested, selected or ordered here.
func _col():
	return MeView.colony(sim, me) if MeView.is_mp(sim) else sim.colony

const NONE := []

## My people; nobody when I have no colony in this world.
func _agents() -> Array:
	var c = _col()
	return c.agents if c != null else NONE

func _ord():
	return MeView.orders(sim, me) if MeView.is_mp(sim) else sim.orders

func has_selection() -> bool:
	return not selected.is_empty()

## Command mode (game/command_mode.gd) is on.
func in_command() -> bool:
	if main == null:
		return false
	var c = main.get("command")
	return c != null and c.get("active") == true

## main._update_ghost: no placement ghost while people are selected, a box is drawn, the area menu is open or
## command mode is on.
func hides_ghost() -> bool:
	return not selected.is_empty() or _boxing or _menu_area != 0 or in_command()

## Selected ids that still exist and may be ordered, sorted (the command's id list).
func ids() -> Array:
	var out: Array = []
	if sim == null:
		return out
	var col = _col()
	for a in _agents():
		if selected.has(a.id) and Orders.can_order(a, col):
			out.append(int(a.id))
	return out

## The colonist drawn under a screen point (body: ~9 art px either side of the foot, up to 26 above), or 0.
func colonist_at(sp: Vector2) -> int:
	if sim == null:
		return 0
	var best := 0
	var best_d := INF
	var z: float = main.zoom
	for a in _agents():
		if a.inside:
			continue
		var s := _to_screen(main.colony_view._lerp_pos(a))
		var dx := absf(sp.x - s.x) / z
		var up := (s.y - sp.y) / z
		if dx <= 9.0 and up >= -3.0 and up <= 26.0:
			var d := dx + absf(up - 12.0)
			if d < best_d:
				best_d = d
				best = int(a.id)
	return best

## The work area under a screen point: its label (newest first), else with `body` the newest area whose rect
## holds the tile there; 0 = none.
func area_hit(sp: Vector2, body: bool) -> int:
	if main == null or main.sim == null:
		return 0
	_sync()
	if _ord().areas.is_empty():
		return 0
	var ords = _ord()
	if _seen_ver != ords.version or _views.size() != ords.areas.size():
		_sync_views()
		_update_views(false)
	var lp := _to_local(sp)
	var best := 0
	for id in _views:
		var v: AreaView = _views[id]
		if id > best and v.tag_rect.has_point(lp - v.position - Vector2(0, v.t_dy)):
			best = id
	if best != 0 or not body:
		return best
	var t: Vector2i = main.screen_to_tile(sp)
	return _ord().area_at(t.x, t.y)

func menu_open() -> bool:
	return menu != null and menu.is_open()

## Shuts the area menu; true if one was open (command mode's Esc and main.escape() ask this first).
func close_menu() -> bool:
	_look_dirty = true
	if not menu_open():
		_menu_area = 0
		return false
	menu.close()
	_menu_area = 0
	return true

func _to_screen(local: Vector2) -> Vector2:
	return (local - main.camera.position) * main.zoom + main.screen_center()

func _to_local(sp: Vector2) -> Vector2:
	return main.camera.position + (sp - main.screen_center()) / main.zoom

# --- Input --------------------------------------------------------------------------------------------

## main._unhandled_input (or command mode) calls this first. True = used; releases are never swallowed.
func handle_input(e: InputEvent) -> bool:
	if not (e is InputEventMouseButton) or main == null or main.sim == null:
		return false
	_sync()
	if not e.pressed:
		_release(e.button_index, e.position)
		return false
	var cmd := in_command()
	var b: int = e.button_index
	if menu_open() and (b == MOUSE_BUTTON_LEFT or b == MOUSE_BUTTON_RIGHT):
		close_menu()                      # a click outside the card shuts it and does nothing else...
		if b == MOUSE_BUTTON_RIGHT:
			var again := area_hit(e.position, cmd)
			if again != 0:
				_open_menu(again, e.position) # ...unless it is a right-click on another area
		return true
	var shift: bool = e.shift_pressed or main._key(KEY_SHIFT)
	match b:
		MOUSE_BUTTON_LEFT:
			if cmd:
				return _cmd_left(e.position, shift)
			return _left_press(e.position, shift)
		MOUSE_BUTTON_RIGHT:
			var hit := area_hit(e.position, cmd)
			if hit != 0:
				_open_menu(hit, e.position)
				return true
			if selected.is_empty():
				return cmd                # command mode swallows it; outside, right click is main's as before
			_rpress = e.position
			_rdrag = false
			return true
	return false

## Releases over UI never reach _unhandled_input: catch them here too (a second call is a no-op).
func _input(e: InputEvent) -> void:
	if e is InputEventMouseButton and not e.pressed:
		_release(e.button_index, e.position)

func _left_press(sp: Vector2, shift: bool) -> bool:
	_lcmd = false
	if main.creature_at(sp) != 0:
		return false                      # fighting first
	# What main's held left would act on here (own building / gatherable tile in reach) keeps priority over
	# a colonist standing in front of it (existing controls unchanged); Shift-click always selects.
	var t: Vector2i = main.screen_to_tile(sp)
	# v024-simp: the building the way main's left press finds it (main.building_under): the ground tile's, else a
	# tall tower's upper body drawn over this point, with reach measured from the tower's own lot.
	var under: Array = main.building_under(sp)
	var bid: int = int(under[0])
	var bt: Vector2i = under[1]
	var in_reach: bool = main._dist(t) <= main.break_reach() and not MeView.away()   # (no gathering from afar)
	var gather_here: bool = Defs.GATHER.has(sim.world.tile(t.x, t.y)) and in_reach
	var hold_acts := gather_here
	if bid != 0:
		var mc = _col()
		var b = mc.building(bid) if mc != null else null
		hold_acts = b != null and bool(Defs.bdef(b.kind).get("buildable", true)) and main._dist(bt) <= main.BREAK_REACH
	var id := colonist_at(sp) if (shift or not hold_acts) else 0
	if id != 0:
		_toggle(id, shift)
		return true
	# Not a colonist: main does its normal left press (swing / break / take down); a drag from here boxes.
	_lpress = sp
	_lshift = shift
	_boxing = false
	_lground = bid == 0 and not gather_here
	return false

## Command mode: a colonist = select (Shift toggles; the hero's reach plays no part); Shift elsewhere = a box;
## anything else is command mode's (pan; a click without movement clears the selection there).
func _cmd_left(sp: Vector2, shift: bool) -> bool:
	var id := colonist_at(sp)
	if id != 0:
		_toggle(id, shift)
		return true
	if not shift:
		return false
	_lpress = sp
	_lshift = true
	_lground = true
	_lcmd = true
	_boxing = false
	return true

## Can a click select this person? Citizens off: anyone (as before). On: the works crew only (lane cit-view).
func selectable(id: int) -> bool:
	if sim == null or not ViewApi.on(sim):
		return true
	var mc = _col()
	var a = mc.agent(id) if mc != null else null
	return a != null and ViewApi.is_crew(a)

func _toggle(id: int, shift: bool) -> void:
	if not selectable(id):
		# lane cit-view: citizens on = only the works crew take orders; a private citizen's click shows who they are
		if cit_view != null:
			cit_view.pin_citizen(id, main._mouse_pos())
		return
	if shift and selected.has(id):
		selected.erase(id)
	else:
		if not shift:
			selected.clear()
		selected[id] = true

func _box_allowed() -> bool:
	if _lcmd:
		return true                       # command mode: no hero, no swinging
	if not _lground and main._left_mode != "swing":
		return false                      # holding on a tree / own building in reach: main's hold actions
	var pid := me if MeView.is_mp(sim) else 0   # MP-VIEW: MY hero's reach (pid 0 = the compat fields, as before)
	var hx: int = MeView.hero_x(sim, pid)
	var hy: int = MeView.hero_y(sim, pid)
	for c in sim.creatures.list:          # a creature in reach: held left keeps swinging, no box
		if absi(Defs.wrap_delta_sub(c.x, hx)) <= Defs.HERO_ATTACK_REACH + Defs.SUB and absi(c.y - hy) <= Defs.HERO_ATTACK_REACH + Defs.SUB:
			return false
	return true

func _release(button: int, pos: Vector2) -> void:
	if button == MOUSE_BUTTON_LEFT and _lpress != Vector2.INF:
		if not _boxing and pos.distance_to(_lpress) > DRAG_PX and _box_allowed():
			_boxing = true
		if _boxing:
			_select_box(_lpress, pos, _lshift)
		elif _lground and not _lshift:
			selected.clear()              # a click on open ground
		_lpress = Vector2.INF
		_boxing = false
		_lcmd = false
	elif button == MOUSE_BUTTON_RIGHT and _rpress != Vector2.INF:
		var a: Vector2i = main.screen_to_tile(_rpress)
		if _rdrag or pos.distance_to(_rpress) > DRAG_PX:
			var b: Vector2i = main.screen_to_tile(pos)
			_order("area", a, b)
		else:
			_order("target", a, a)
		_rpress = Vector2.INF
		_rdrag = false

func _select_box(p0: Vector2, p1: Vector2, add: bool) -> void:
	var r := Rect2(p0, Vector2.ZERO).expand(p1)
	if not add:
		selected.clear()
	var cit := ViewApi.on(sim)
	for a in _agents():
		if a.inside:
			continue
		if cit and not ViewApi.is_crew(a):
			continue                      # lane cit-view: a box picks the works crew only
		var s := _to_screen(main.colony_view._lerp_pos(a)) + Vector2(0, -10.0 * main.zoom)   # body centre
		if r.grow(4.0 * main.zoom).has_point(s):
			selected[int(a.id)] = true

func _order(op: String, a: Vector2i, b: Vector2i) -> void:
	var list := ids()
	if list.is_empty():
		return
	main.sim.enqueue(Commands.order(main.sim.tick, op, list, a.x, a.y, b.x, b.y))
	if op == "target":
		var tk := Defs.tkey(a.x, a.y)
		var walk: bool = not sim.world.blocked.has(tk) and not Orders.gatherable(_col(), tk)
		_flags.append([a, _now, "walk" if walk else "target"])

## Stop button / Esc: the selected people drop their orders (back to normal work). Selection kept.
func stop_selected() -> void:
	var list := ids()
	var any := false
	for id in list:
		if _ord().has(id):
			any = true
	if any:
		main.sim.enqueue(Commands.order(main.sim.tick, "stop", list))

## main.escape(): shut the area menu, else cancel a drag, else Stop + clear the selection. False = nothing to do.
func escape() -> bool:
	if close_menu():
		return true
	if _boxing or _rpress != Vector2.INF:
		_lpress = Vector2.INF
		_boxing = false
		_lcmd = false
		_rpress = Vector2.INF
		_rdrag = false
		return true
	if selected.is_empty():
		return false
	stop_selected()
	clear()
	return true

func clear() -> void:
	selected.clear()
	_lpress = Vector2.INF
	_boxing = false
	_lcmd = false
	_rpress = Vector2.INF
	_rdrag = false

func _sync() -> void:
	if main.sim != sim or me != _me_seen:
		sim = main.sim
		_me_seen = me
		clear()
		close_menu()
		_flags.clear()
		_workers = {}
		_seen_ver = -1
		for id in _views:
			_views[id].queue_free()
		_views.clear()
		_scan_ids.clear()

# --- The area menu ---------------------------------------------------------------------------------------

func _open_menu(id: int, sp: Vector2) -> void:
	_look_dirty = true                    # (the area highlight)
	_menu_area = id
	_workers_t = 0.0                      # fresh worker list (rings + the header) this frame
	menu.open(sp)
	_menu_t = 0.0
	_refresh_menu()

func _menu_closed() -> void:
	_look_dirty = true
	_menu_area = 0

func _refresh_menu() -> void:
	var ar = _ord().areas.get(_menu_area)
	if ar == null:
		close_menu()
		return
	if _now < _menu_t:
		return
	_menu_t = _now + MENU_S
	var v = _views.get(_menu_area)
	var n: int = v.count if v != null else -1
	var ws = _workers.get(_menu_area)
	menu.set_state(String(ar.get("kind", "clear")), n, ws.size() if ws != null else 0, int(ar.get("paused", 0)) == 1,
		int(ar.get("prio", 1)), int(ar.get("open", 0)) == 1, ids().size())

## A menu button: one Orders.cmd_edit for the menu's area. Remove / Pause / Assign shut the menu; Change type and
## Priority keep it open (it shows the new value once the command has applied).
func _menu_chose(op: String, v) -> void:
	var id := _menu_area
	if id == 0 or sim == null or not _ord().areas.has(id):
		close_menu()
		return
	var list: Array = []
	if op == "area_assign":
		list = ids()
		if list.is_empty():
			return
	main.sim.enqueue(Orders.cmd_edit(main.sim.tick, op, id, v, list))
	if op == "area_remove" or op == "area_pause" or op == "area_assign":
		close_menu()

# --- Per frame ----------------------------------------------------------------------------------------

func _process(delta: float) -> void:
	_now += delta
	if main == null:
		return
	_sync()
	if sim == null:
		return
	var away: bool = main.title.visible or main.map_view.visible
	var mp: Vector2 = main._mouse_pos()
	if _lpress != Vector2.INF and not _boxing and mp.distance_to(_lpress) > DRAG_PX and (_lcmd or main._left_held) and _box_allowed():
		_boxing = true
		if not _lcmd:
			main._left_released()         # no swinging while drawing a box
	if _rpress != Vector2.INF and not _rdrag and mp.distance_to(_rpress) > DRAG_PX:
		_rdrag = true
	var orders = _ord()
	_alive.clear()
	if not selected.is_empty() or not orders.by_agent.is_empty() or _menu_area != 0:
		for a in _agents():
			_alive[int(a.id)] = a
		for id in selected.keys():
			if not _alive.has(id):
				selected.erase(id)
	while not _flags.is_empty() and _now - float(_flags[0][1]) > FLAG_S:
		_flags.pop_front()
	if _menu_area != 0 and (away or not orders.areas.has(_menu_area) or not menu_open()):
		close_menu()                      # the area ended / was removed, or the map / title is up
	under.visible = (not selected.is_empty() or _menu_area != 0) and not away
	if under.visible:
		under.queue_redraw()
	var idle := false
	if not away:
		for id in orders.by_agent:
			if String(orders.by_agent[id].k) == "hold" and _alive.has(id):
				idle = true
				break
	var want: bool = not away and (idle or not _flags.is_empty() or _boxing or _rdrag)
	if want or _drew:
		queue_redraw()
	_drew = want
	if not orders.areas.is_empty() or not _views.is_empty():
		var t0 := Time.get_ticks_usec()
		if _seen_ver != orders.version or _views.size() != orders.areas.size():
			_sync_views()
		_update_views(away)               # positions, on screen or not (the recount only runs for those on screen)
		_scan(delta)
		_update_views(away)               # a count published just now is drawn this frame (else returns at once)
		if _menu_area != 0:
			_refresh_menu()
		area_usec = Time.get_ticks_usec() - t0
	else:
		scan_spent = 0
		area_usec = 0
	if panel != null:
		panel.refresh(sim, ids() if not selected.is_empty() else [], not away and not main.hud_hidden, _now, in_command())

## The area set (or an area's kind / list) changed: views for new areas, none for gone ones, everything re-counted now.
func _sync_views() -> void:
	_look_dirty = true
	var orders = _ord()
	_seen_ver = orders.version
	for id in _views.keys():
		if not orders.areas.has(id):
			_views[id].queue_free()
			_views.erase(id)
	for id in orders.areas:
		if not _views.has(id):
			_views[id] = _new_view(orders.areas[id])
	for id in _views:
		_views[id].due = 0.0
	_scan_ids = _views.keys()
	_scan_ids.sort()
	_scan_at = 0
	_workers_t = 0.0

func _new_view(ar: Dictionary) -> AreaView:
	var v := AreaView.new()
	v.name = "Area%d" % int(ar.id)
	v.setup(ar)
	v.visible = false
	v.draw.connect(_draw_area.bind(v))
	var mk := Node2D.new()
	mk.name = "Marks"
	mk.show_behind_parent = true          # under the outline and the tag
	mk.material = _mark_mat
	mk.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	mk.draw.connect(func(): mk.draw_texture_rect(v.tex, Rect2(Vector2.ZERO, Vector2(v.w, v.h) * TPX), false))
	v.marks = mk
	v.add_child(mk)
	areas_node.add_child(v)
	return v

## Per area: position (floating origin / near copy), on screen or not, and its look (relaid out and redrawn only
## when one of the values it shows changed). Skipped outright while the camera is still and nothing it shows can
## have changed (no count published, no worker refresh, no order, no zoom / menu change). Allocates nothing
## unless something changed (workers_by_area builds its small dictionary WORKERS_S apart).
func _update_views(away: bool) -> void:
	var orders = _ord()
	if _now >= _workers_t:
		_workers_t = _now + WORKERS_S
		_workers = orders.workers_by_area(_col()) if _col() != null else {}
		_look_dirty = true
	var z: float = main.zoom
	if z != _zoom_seen:
		_zoom_seen = z
		_mark_mat.set_shader_parameter("tint", 1.0 if z < TINT_ZOOM else 0.0)
		_look_dirty = true
	var cv = main.colony_view
	var cam: Vector2 = main.camera.position
	var half: Vector2 = main.screen_center() / maxf(z, 0.01)
	var org: Vector2 = cv.origin
	var ux: float = cv.cam_ux
	var bar := _bar_rect()
	if not _look_dirty and cam == _cam_seen and half == _half_seen and org == _org_seen and ux == _ux_seen \
			and away == _away_seen and bar == _bar_seen:
		return
	_bar_seen = bar
	_cam_seen = cam
	_half_seen = half
	_org_seen = org
	_ux_seen = ux
	_away_seen = away
	_look_dirty = false
	var k := _k()
	var view := Rect2(cam - half, half * 2.0)
	var tt := _tag_t()
	var tag_h := 20.0 * tt
	for id in _views:
		var v: AreaView = _views[id]
		var ar = orders.areas.get(id)
		if ar == null:
			continue
		var pos := Vector2(cv.near_x(float(int(ar.x) * TPX)) - cv.origin.x, float(int(ar.y) * TPX) - cv.origin.y)
		if pos != v.position:
			v.position = pos
		var on: bool = not away and view.intersects(Rect2(pos.x, pos.y - tag_h, v.w * TPX, v.h * TPX + tag_h))
		if on != v.shown:
			v.shown = on
			v.visible = on
			if on:
				v.due = 0.0               # back on screen: re-count now
		var ws = _workers.get(id)
		var wk: int = ws.size() if ws != null else 0
		var kind := String(ar.get("kind", "clear"))
		var prio := int(ar.get("prio", 1))
		var paused := int(ar.get("paused", 0))
		var op := int(ar.get("open", 0))
		var hl: bool = id == _menu_area
		if v.count != v.d_count or wk != v.d_workers or kind != v.d_kind or prio != v.d_prio or paused != v.d_paused \
				or op != v.d_open or k != v.d_k or hl != v.d_hl or tt != v.d_t:
			if paused != v.d_paused:
				v.modulate = Color(1, 1, 1, 0.5 if paused == 1 else 1.0)
			v.d_count = v.count
			v.d_workers = wk
			v.d_kind = kind
			v.d_prio = prio
			v.d_paused = paused
			v.d_open = op
			v.d_k = k
			v.d_hl = hl
			v.d_t = tt
			_layout_tag(v)
			v.stale = true
		var dy := _tag_push(v, pos, cam - half, z, bar)
		if dy != v.t_dy:
			v.t_dy = dy
			v.stale = true
		if v.stale and v.shown:
			v.stale = false
			v.redraws += 1
			v.queue_redraw()

## Lane integ3: command mode's bar (screen rect) while it shows, else an empty rect.
func _bar_rect() -> Rect2:
	var cm = main.get("command")
	if cm == null or not cm.is_active() or cm.card == null or not cm.card.is_visible_in_tree():
		return Rect2()
	return cm.card.get_global_rect()

## Lane integ3: how far (local px) v's label must move down so it does not tuck under the bar, at most to the
## area's bottom edge. `top_left` = the view's top-left in local px.
func _tag_push(v: AreaView, pos: Vector2, top_left: Vector2, z: float, bar: Rect2) -> float:
	if not bar.has_area() or v.tag_rect.size == Vector2.ZERO:
		return 0.0
	var scr := Rect2((pos + v.tag_rect.position - top_left) * z, v.tag_rect.size * z)
	var clear := bar.end.y + 2.0 * GameTheme.ui_scale
	if not scr.intersects(bar) or scr.position.y >= clear:
		return 0.0
	return minf(clear - scr.position.y, float(v.h * TPX) * z) / z

## The sliced recount: this frame's budget of listed tiles, round-robin over the on-screen areas that are due.
func _scan(delta: float) -> void:
	scan_spent = 0
	var n := _scan_ids.size()
	if n == 0:
		return
	var budget := clampi(int(ceil(SCAN_RATE * delta)), SCAN_MIN, SCAN_BUDGET)
	var stop := Time.get_ticks_usec() + SCAN_USEC
	var areas: Dictionary = _ord().areas
	var looked := 0
	while budget > 0 and looked < n:
		_scan_at %= n
		var v = _views.get(_scan_ids[_scan_at])
		var ar = areas.get(_scan_ids[_scan_at])
		if v == null or ar == null or not v.shown or (v.scan_i < 0 and not _start_pass(v, ar)):
			_scan_at += 1
			looked += 1
			continue
		var used: int = v.scan(sim.world, ar, budget, _fit(String(ar.get("kind", "clear"))), stop)
		budget -= used
		scan_spent += used
		if v.scan_i >= 0:
			break                         # mid-pass: this frame's tiles (or time) are used up
		_look_dirty = true                # its pass ended (count published): the next area's turn
		_scan_at += 1
		looked += 1

## Orders.fits per terrain id for an area kind (cached): gatherable terrain (Defs.GATHER or a ripe crop) of the
## kind's tiles (Orders.KIND_TILES; "clear" = all). The scan adds the building check (blocked) per tile.
static func _fit(kind: String) -> PackedByteArray:
	var f = _fits.get(kind)
	if f == null:
		var b := PackedByteArray()
		b.resize(256)                     # chunk bytes are terrain ids
		for t in Defs.TERRAIN_COUNT:
			var ok: bool = Defs.GATHER.has(t) or t == Defs.Terrain.RIPE or (kind == "stumps" and Defs.DIG.has(t))   # lane v021-qol2
			if ok and Orders.KIND_TILES.has(kind):
				ok = Orders.KIND_TILES[kind].has(t)
			b[t] = 1 if ok else 0
		_fits[kind] = b
		f = b
	return f

## Starts a recount of v when it is due; false = not due, or nothing that could change its count moved since
## the last one: its list (same array, same size), the buildings (count), the orders (version) and the terrain of
## the chunks under it (a native hash() of each chunk array, against the one taken at the last pass start: a tile
## edit changes it). Then the next look is AREA_RECOUNT_S away (a pass every AREA_QUIET_S regardless).
func _start_pass(v: AreaView, ar: Dictionary) -> bool:
	if _now < v.due:
		return false
	var w = sim.world
	var left: Array = ar.left
	v.due = _now + AREA_RECOUNT_S
	var quiet: bool = v.count >= 0 and _now - v.last_pass < AREA_QUIET_S and is_same(left, v.sig_list) \
			and left.size() == v.sig_size and w.blocked.size() == v.sig_blocked and _ord().version == v.sig_ver
	if quiet:
		for i in v.chunks.size():
			var cc: Vector2i = v.chunks[i]
			if hash(w.get_chunk(cc.x, cc.y)) != v.snaps[i]:
				quiet = false
				break
	if quiet:
		return false
	v.sig_list = left
	v.sig_size = left.size()
	v.sig_blocked = w.blocked.size()
	v.sig_ver = _ord().version
	for i in v.chunks.size():
		var cc: Vector2i = v.chunks[i]
		v.snaps[i] = hash(w.get_chunk(cc.x, cc.y))
	v.last_pass = _now
	v.begin(left)
	return true

# --- Drawing (art px in the world's local space) -------------------------------------------------------

## Line weight in art px: 1 at >= 1x zoom, thicker when zoomed out so lines stay ~2 screen px.
func _k() -> float:
	return maxf(1.0, 1.0 / maxf(main.zoom, 0.01))

## Tag scale in world px per art px: GameTheme.ui_scale on screen at every zoom (the HUD's pixel text size).
func _tag_t() -> float:
	return float(GameTheme.ui_scale) / maxf(main.zoom, 0.01)

func _draw_under() -> void:
	var cv = main.colony_view
	var off := Vector2(_ring_tex.get_width() / 2, _ring_tex.get_height() / 2 - 1)
	for id in selected:
		var a = _alive.get(id)
		if a == null or a.inside:
			continue
		under.draw_texture(_ring_tex, cv._lerp_pos(a).round() - off)
	if _menu_area == 0:
		return
	var ws = _workers.get(_menu_area)          # the menu's area: who is on it, rings in the kind's colour
	var ar = _ord().areas.get(_menu_area)
	if ws == null or ar == null:
		return
	var col := AreaStyle.color(String(ar.get("kind", "clear")))
	for id in ws:
		var a = _alive.get(id)
		if a == null or a.inside or selected.has(id):
			continue
		under.draw_texture(_ring_w_tex, cv._lerp_pos(a).round() - off, col)

func _draw() -> void:
	if sim == null:
		return                            # the first draw on entering the tree comes before any game
	var cv = main.colony_view
	# Idle markers: people whose order is done, standing by. A cleared work area: a tick bubble, and one
	# "Area cleared" tag per group standing together (4 x 4 tile cells), so it reads as finished, not stuck.
	var tagged := {}
	var by_agent: Dictionary = _ord().by_agent
	for id in by_agent:
		var o: Dictionary = by_agent[id]
		var a = _alive.get(id)
		if a == null or a.inside or String(o.k) != "hold" or not a.task.is_empty() or not a.path.is_empty():
			continue
		var at: Vector2 = cv._lerp_pos(a).round()
		if String(o.get("done", "")) != "area":
			draw_texture(_idle_tex, at + Vector2(-6, -42))
			continue
		draw_texture(_done_tex, at + Vector2(-6, -42))
		var cell := Vector2i(int(a.x) / (Defs.SUB * 4), int(a.y) / (Defs.SUB * 4))
		if not tagged.has(cell):
			tagged[cell] = true
			_tag(self, at + Vector2(-24, -44), "Area cleared", _tag_t())
	# Walk flags (fade) and target marks.
	for f in _flags:
		var t: Vector2i = f[0]
		var age := (_now - float(f[1])) / FLAG_S
		var col := Color(1, 1, 1, clampf(1.0 - age * age, 0.0, 1.0))
		var tp: Vector2 = cv._tile_pos(t.x, t.y)
		if f[2] == "walk":
			draw_texture(_flag_tex, tp + Vector2(14, 30 - _flag_tex.get_height()), col)
		else:
			draw_texture(_mark_tex, tp, col)
	var k := _k()
	if _boxing:
		var r := Rect2(_to_local(_lpress), Vector2.ZERO).expand(_to_local(main._mouse_pos()))
		draw_rect(r, Color(P.WHITE, 0.18))
		draw_rect(r.grow(k), P.INK, false, k)
		draw_rect(r, P.WHITE, false, k)
	if _rdrag:
		var a: Vector2i = main.screen_to_tile(_rpress)
		var b: Vector2i = main.screen_to_tile(main._mouse_pos())
		var dx := Defs.wrap_dx(b.x, a.x)
		var w := mini(absi(dx) + 1, Orders.AREA_MAX)
		var h := mini(absi(b.y - a.y) + 1, Orders.AREA_MAX)
		var x0 := a.x if dx >= 0 else a.x - w + 1
		var y0 := a.y if b.y >= a.y else a.y - h + 1
		var r := Rect2(cv._tile_pos(x0, y0), Vector2(w, h) * TPX)
		draw_rect(r, Color(P.BRASS[3], 0.10))
		_dashed(self, r, k, P.BRASS[3])
		_tag(self, r.position, "%d x %d" % [w, h], _tag_t())

## One area (v's own canvas item, local px from its top-left): kind-coloured dashed outline (a faint fill while
## its menu is open) and the tag. The remaining-tile marks are v.marks (the mask shader).
func _draw_area(v: AreaView) -> void:
	var col := AreaStyle.color(v.d_kind)
	var r := Rect2(Vector2.ZERO, Vector2(v.w, v.h) * TPX)
	if v.d_hl:
		v.draw_rect(r, Color(col, 0.14))
	_dashed(v, r, maxf(v.d_k, 1.0), col)
	v.draw_set_transform(Vector2(0, v.t_dy), 0.0, Vector2(v.t_inv, v.t_inv))   # tag px: whole screen px at any zoom
	var s := float(v.t_s)
	var box := v.t_box
	v.draw_rect(box.grow(s), P.INK)
	v.draw_rect(box, P.PARCHMENT[3])
	var icon := AreaStyle.icon(v.d_kind)
	var isz := Vector2(icon.get_width(), icon.get_height()) * s
	v.draw_texture_rect(icon, Rect2(Vector2(box.position.x + s, box.position.y + box.size.y * 0.5 - isz.y * 0.5), isz), false)
	var font := PixelFont.get_font()
	var fs := PixelFont.SIZE * v.t_s
	var base := box.position.y + 8.0 * s
	v.draw_string(font, Vector2(v.t_text_x, base), v.t_text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, P.UI_TEXT)
	var y0 := box.position.y
	if v.t_glyph_x >= 0.0:                # person glyph + how many work it
		v.draw_rect(Rect2(v.t_glyph_x + s, y0 + 2.0 * s, 3.0 * s, 3.0 * s), P.UI_TEXT)
		v.draw_rect(Rect2(v.t_glyph_x, y0 + 6.0 * s, 5.0 * s, 4.0 * s), P.UI_TEXT)
		v.draw_string(font, Vector2(v.t_work_x, base), v.t_work, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, P.UI_TEXT)
	if v.t_prio_x >= 0.0:
		var px := v.t_prio_x
		if v.d_prio >= 2:                 # high: a red "!"
			v.draw_rect(Rect2(px + s, y0 + 2.0 * s, 2.0 * s, 5.0 * s), P.ROOF[2])
			v.draw_rect(Rect2(px + s, y0 + 8.0 * s, 2.0 * s, 2.0 * s), P.ROOF[2])
		else:                             # low: a down arrow
			v.draw_rect(Rect2(px + 2.0 * s, y0 + 2.0 * s, s, 4.0 * s), P.STONE[1])
			v.draw_rect(Rect2(px, y0 + 6.0 * s, 5.0 * s, s), P.STONE[1])
			v.draw_rect(Rect2(px + s, y0 + 7.0 * s, 3.0 * s, s), P.STONE[1])
			v.draw_rect(Rect2(px + 2.0 * s, y0 + 8.0 * s, s, s), P.STONE[1])
	v.draw_set_transform(Vector2.ZERO)

## The tag's layout from the look values (only when one changed): parchment box above the area's top-left corner,
## the kind icon on its left end, "[Paused] N left", person glyph + workers, priority mark. Laid out in tag px
## (art px x GameTheme.ui_scale, i.e. screen px) and drawn under a 1 / zoom transform: the same screen size as
## the HUD's pixel text at every zoom.
func _layout_tag(v: AreaView) -> void:
	var s := GameTheme.ui_scale
	v.t_s = s
	v.t_inv = v.d_t / float(s)
	var text := ("%d left" % v.d_count) if v.d_count >= 0 else "..."
	if v.d_paused == 1:
		text = "Paused  " + text
	v.t_text = text
	var x := 19                           # art px: icon (16) + gaps
	v.t_text_x = float(x * s)
	x += PixelFont.text_width(text)
	v.t_glyph_x = -1.0
	v.t_work = ""
	if v.d_workers > 0:
		x += 4
		v.t_glyph_x = float(x * s)
		x += 6
		v.t_work = str(v.d_workers)
		v.t_work_x = float(x * s)
		x += PixelFont.text_width(v.t_work)
	v.t_prio_x = -1.0
	if v.d_prio != 1 and v.d_open == 1:
		x += 4
		v.t_prio_x = float(x * s)
		x += 5
	x += 3
	v.t_box = Rect2(0, -16 * s, x * s, 12 * s)
	var inv := v.t_inv                    # the hit box in local (world) px: the ink edge round the box and the icon
	v.tag_rect = Rect2(Vector2(-s, -19 * s) * inv, Vector2((x + 2) * s, 17 * s) * inv)

## Pixel dashed outline: 2-px light dashes (6 on, 4 off) on an ink backing, art-px aligned. O(1) draws: each side
## is one region of a pre-made strip (white core on ink) modulated by `col`.
static func _dashed(ci: CanvasItem, r: Rect2, k: float, col: Color) -> void:
	var d := _dashes()
	ci.draw_set_transform(r.position, 0.0, Vector2(k, k))
	var sz := r.size / k
	_strip(ci, d[0], Vector2(-1, -1), sz.x + 2.0, true, col)
	_strip(ci, d[0], Vector2(-1, sz.y - 3.0), sz.x + 2.0, true, col)
	_strip(ci, d[1], Vector2(-1, -1), sz.y + 2.0, false, col)
	_strip(ci, d[1], Vector2(sz.x - 3.0, -1), sz.y + 2.0, false, col)
	ci.draw_set_transform(Vector2.ZERO)

static func _strip(ci: CanvasItem, tex: Texture2D, at: Vector2, length: float, horizontal: bool, col: Color) -> void:
	var done := 0.0
	while done < length:                  # one draw unless a side is longer than the strip (never for areas)
		var l := minf(length - done, float(DASH_STRIP))
		if horizontal:
			ci.draw_texture_rect_region(tex, Rect2(at + Vector2(done, 0), Vector2(l, 4)), Rect2(0, 0, l, 4), col)
		else:
			ci.draw_texture_rect_region(tex, Rect2(at + Vector2(0, done), Vector2(4, l)), Rect2(0, 0, 4, l), col)
		done += l

static func _dashes() -> Array:
	if _dash_tex.is_empty():
		var hi := Image.create_empty(DASH_STRIP, 4, false, Image.FORMAT_RGBA8)
		var vi := Image.create_empty(4, DASH_STRIP, false, Image.FORMAT_RGBA8)
		for x in DASH_STRIP:
			var p := x % 10                # ink 0..7 (the dash 1..6 + its ink ends), gap 8..9
			if p > 7:
				continue
			for y in 4:
				var c := Color(1, 1, 1) if (p >= 1 and p <= 6 and y >= 1 and y <= 2) else P.INK
				hi.set_pixel(x, y, c)
				vi.set_pixel(y, x, c)
		_dash_tex = [_tex(hi), _tex(vi)]
	return _dash_tex

## A small parchment tag with ink text above a point (the area's top-left corner). `t` = world px per art px
## (_tag_t(): GameTheme.ui_scale screen px at every zoom); drawn in tag px under a t / ui_scale transform.
static func _tag(ci: CanvasItem, at: Vector2, text: String, t: float) -> void:
	var s := GameTheme.ui_scale
	var inv := t / float(s)
	var w := float(PixelFont.text_width(text) * s)
	var h := float(PixelFont.SIZE * s)
	var box := Rect2(Vector2(0, -h - 5.0 * s), Vector2(w + 6.0 * s, h + 3.0 * s))
	ci.draw_set_transform(at, 0.0, Vector2(inv, inv))
	ci.draw_rect(box.grow(s), P.INK)
	ci.draw_rect(box, P.PARCHMENT[3])
	ci.draw_string(PixelFont.get_font(), box.position + Vector2(3.0 * s, 8.0 * s), text, HORIZONTAL_ALIGNMENT_LEFT, -1, PixelFont.SIZE * s, P.UI_TEXT)
	ci.draw_set_transform(Vector2.ZERO)

# --- Pixel textures (code-drawn, palette only) ------------------------------------------------------------

static func _tex(img: Image) -> ImageTexture:
	return ImageTexture.create_from_image(img)

## Selection ring under the feet: brass ellipse, lit top-left, ink both sides. `light` = light greys instead of
## brass (tinted per area kind for the menu area's workers).
static func _make_ring(light := false) -> ImageTexture:
	var w := 24
	var h := 11
	var img := Image.create_empty(w, h, false, Image.FORMAT_RGBA8)
	for y in h:
		for x in w:
			var ex := (x + 0.5 - w * 0.5) / (w * 0.5 - 0.5)
			var ey := (y + 0.5 - h * 0.5) / (h * 0.5 - 0.5)
			var e := ex * ex + ey * ey
			if e > 1.0 and e <= 1.42:
				img.set_pixel(x, y, P.INK)
			elif e <= 1.0 and e >= 0.52:
				var lit := ey < -0.2 or ex < -0.75
				if light:
					img.set_pixel(x, y, Color(1, 1, 1) if lit else Color(0.78, 0.78, 0.78))
				else:
					img.set_pixel(x, y, P.BRASS[4] if lit else P.BRASS[3])
			elif e < 0.52 and e >= 0.30:
				img.set_pixel(x, y, Color(P.INK, 0.8))
	return _tex(img)

## Idle marker: a parchment speech bubble with three ink dots and a tail (13 x 10); `done` = an ink tick instead
## of the dots (orders2: the work area is cleared).
static func _make_idle(done := false) -> ImageTexture:
	var img := Image.create_empty(13, 10, false, Image.FORMAT_RGBA8)
	for y in 8:
		for x in 13:
			var edge := x == 0 or x == 12 or y == 0 or y == 7
			var corner := (x == 0 or x == 12) and (y == 0 or y == 7)
			if corner:
				continue
			img.set_pixel(x, y, P.INK if edge else P.PARCHMENT[3])
	if done:
		for p in [Vector2i(3, 4), Vector2i(4, 5), Vector2i(5, 6), Vector2i(6, 5), Vector2i(7, 4), Vector2i(8, 3), Vector2i(9, 2)]:
			img.set_pixel(p.x, p.y, P.INK)
			img.set_pixel(p.x, p.y - 1, P.INK)   # 2 px thick, readable at 1x
	for dx in ([] if done else [3, 6, 9]):
		img.set_pixel(dx, 3, P.INK)
		img.set_pixel(dx + 1, 3, P.INK)
		img.set_pixel(dx, 4, P.INK)
		img.set_pixel(dx + 1, 4, P.INK)
	img.set_pixel(4, 7, P.PARCHMENT[3])
	img.set_pixel(3, 8, P.INK)
	img.set_pixel(4, 8, P.PARCHMENT[3])
	img.set_pixel(5, 8, P.INK)
	img.set_pixel(4, 9, P.INK)
	return _tex(img)

## Walk flag: wooden pole, brass pennant, ink outline (9 x 16; the pole foot is at x 1, bottom row).
static func _make_flag() -> ImageTexture:
	var img := Image.create_empty(9, 16, false, Image.FORMAT_RGBA8)
	for y in 16:
		img.set_pixel(0, y, P.INK)
		img.set_pixel(1, y, P.WOOD[3] if y > 0 else P.INK)
		img.set_pixel(2, y, P.INK)
	for y in range(1, 8):
		var reach := 8 - absi(y - 4)          # pointed pennant
		for x in range(3, reach + 1):
			var edge := x == reach or y == 1 or y == 7
			img.set_pixel(x, y, P.INK if edge else (P.ROOF[3] if y < 4 else P.ROOF[2]))
	return _tex(img)

## Tile mark (32 x 32): four corner ticks, light core on ink. Used for target marks and (through the area mask
## shader) every remaining area tile.
static func _make_mark() -> ImageTexture:
	var img := Image.create_empty(TPX, TPX, false, Image.FORMAT_RGBA8)
	var n := 7
	for c in [Vector2i(0, 0), Vector2i(1, 0), Vector2i(0, 1), Vector2i(1, 1)]:
		var sx := 1 if c.x == 0 else -1
		var sy := 1 if c.y == 0 else -1
		var ox := 2 if c.x == 0 else TPX - 3
		var oy := 2 if c.y == 0 else TPX - 3
		for i in n:                            # ink first (one px around), then the light core
			for t in range(-1, 3):
				_px(img, ox + sx * i, oy + sy * t - sy, P.INK)
				_px(img, ox + sx * t - sx, oy + sy * i, P.INK)
		for i in n:
			for t in 2:
				_px(img, ox + sx * i, oy + sy * t, P.WHITE)
				_px(img, ox + sx * t, oy + sy * i, P.WHITE)
	return _tex(img)

static func _px(img: Image, x: int, y: int, c: Color) -> void:
	if x >= 0 and y >= 0 and x < img.get_width() and y < img.get_height():
		img.set_pixel(x, y, c)
