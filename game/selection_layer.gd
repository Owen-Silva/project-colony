extends Node2D
## Colonist selection + direct orders, the view side (lane orders, 2026-12-05; DESIGN "Orders (direct control)").
## The selection is VIEW ONLY (never sim state). Orders leave as Commands.order through main.sim.enqueue;
## sim/orders.gd decides what they mean when they apply (lockstep-safe).
## Nodes: this one sits in main.world_root after colony_view (same local px: unwrapped world px - floating origin)
## and draws work areas (child `areas_node`, redrawn only when they change), walk flags, idle markers and the drag
## rectangles; `under` (rings under the feet) sits just before the y-sort; `panel` (ui/selection_panel.gd) is screen UI.
## Input: main._unhandled_input asks handle_input() first (false = main's normal controls run, unchanged):
##   left click a colonist = select it (Shift toggles); left drag from open ground = box select (Shift adds; not while
##   a creature is within reach of the hero, so held-left fighting stays as it was); a left click on open ground clears;
##   WITH a selection: right click = order at that tile, right drag = work area. Without one, right click is untouched.
##   main.escape() calls escape() (Stop + clear); picking a building in the hotbar clears (main.select_slot).
## Cost: nothing is drawn or scanned while nothing is selected / ordered; areas are re-counted at 4 Hz.

const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const Orders = preload("res://sim/orders.gd")
const P = preload("res://game/art/palette.gd")
const PixelFont = preload("res://ui/theme/pixel_font.gd")
const SelectionPanel = preload("res://ui/selection_panel.gd")
const TPX := Defs.TILE_PX
const DRAG_PX := 6.0             # screen px the mouse must move before a press becomes a drag
const FLAG_S := 1.6              # seconds a walk flag / target mark takes to fade
const AREA_RECOUNT_S := 0.25

var main
var sim                          # the sim last seen (a new game / load clears everything)
var selected := {}               # colonist id -> true (view only)
var under: Node2D                # rings, under the y-sorted world
var areas_node: Node2D           # work areas (cached drawing)
var panel                        # ui/selection_panel.gd
var _now := 0.0
var _lpress := Vector2.INF       # left press on open ground (a possible box)
var _lshift := false
var _lground := false            # that press was on empty ground (a click there clears)
var _boxing := false
var _rpress := Vector2.INF       # right press with a selection (order or area)
var _rdrag := false
var _flags: Array = []           # [tile Vector2i, born seconds, "walk" | "target"]
var _alive := {}                 # colonist id -> agent dict, this frame (only built when needed)
var _drew := false               # the over layer drew something last frame (clear it once)
var _area_key := ""
var _area_t := 0.0
var _counts := {}                # area id -> gatherable tiles left (view count, 4 Hz)
var _ring_tex: ImageTexture
var _idle_tex: ImageTexture
var _done_tex: ImageTexture      # orders2: the idle bubble with a tick (their work area is cleared)
var _flag_tex: ImageTexture
var _mark_tex: ImageTexture

func setup(m) -> void:
	main = m
	_ring_tex = _make_ring()
	_idle_tex = _make_idle()
	_done_tex = _make_idle(true)
	_flag_tex = _make_flag()
	_mark_tex = _make_mark()
	m.world_root.add_child(self)
	under = Node2D.new()
	under.name = "SelectionRings"
	under.visible = false
	under.draw.connect(_draw_under)
	m.world_root.add_child(under)
	m.world_root.move_child(under, m.ysort.get_index())     # just under the y-sorted world
	areas_node = Node2D.new()
	areas_node.name = "WorkAreas"
	areas_node.draw.connect(_draw_areas)
	add_child(areas_node)
	panel = SelectionPanel.new()
	m.add_child(panel)
	panel.stop_pressed.connect(stop_selected)

# --- Queries ----------------------------------------------------------------------------------------

func has_selection() -> bool:
	return not selected.is_empty()

## main._update_ghost: no placement ghost while people are selected or a box is being drawn.
func hides_ghost() -> bool:
	return not selected.is_empty() or _boxing

## Selected ids that still exist and may be ordered, sorted (the command's id list).
func ids() -> Array:
	var out: Array = []
	if sim == null:
		return out
	for a in sim.colony.agents:
		if selected.has(a.id) and Orders.can_order(a, sim.colony):
			out.append(int(a.id))
	return out

## The colonist drawn under a screen point (body: ~9 art px either side of the foot, up to 26 above), or 0.
func colonist_at(sp: Vector2) -> int:
	if sim == null:
		return 0
	var best := 0
	var best_d := INF
	var z: float = main.zoom
	for a in sim.colony.agents:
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

func _to_screen(local: Vector2) -> Vector2:
	return (local - main.camera.position) * main.zoom + main.screen_center()

func _to_local(sp: Vector2) -> Vector2:
	return main.camera.position + (sp - main.screen_center()) / main.zoom

# --- Input --------------------------------------------------------------------------------------------

## main._unhandled_input calls this first. True = used (main stops); releases are never swallowed.
func handle_input(e: InputEvent) -> bool:
	if not (e is InputEventMouseButton) or main == null or main.sim == null:
		return false
	_sync()
	if not e.pressed:
		_release(e.button_index, e.position)
		return false
	var shift: bool = e.shift_pressed or main._key(KEY_SHIFT)
	match e.button_index:
		MOUSE_BUTTON_LEFT:
			return _left_press(e.position, shift)
		MOUSE_BUTTON_RIGHT:
			if selected.is_empty():
				return false              # no selection: right click is main's, exactly as before
			_rpress = e.position
			_rdrag = false
			return true
	return false

## Releases over UI never reach _unhandled_input: catch them here too (a second call is a no-op).
func _input(e: InputEvent) -> void:
	if e is InputEventMouseButton and not e.pressed:
		_release(e.button_index, e.position)

func _left_press(sp: Vector2, shift: bool) -> bool:
	if main.creature_at(sp) != 0:
		return false                      # fighting first
	# What main's held left would act on here (own building / gatherable tile in reach) keeps priority over
	# a colonist standing in front of it (existing controls unchanged); Shift-click always selects.
	var t: Vector2i = main.screen_to_tile(sp)
	var bid: int = main.building_at(t)
	var in_reach: bool = main._dist(t) <= main.break_reach()
	var gather_here: bool = Defs.GATHER.has(sim.world.tile(t.x, t.y)) and in_reach
	var hold_acts := gather_here
	if bid != 0:
		var b = sim.colony.building(bid)
		hold_acts = b != null and bool(Defs.bdef(b.kind).get("buildable", true)) and main._dist(t) <= main.BREAK_REACH
	var id := colonist_at(sp) if (shift or not hold_acts) else 0
	if id != 0:
		if shift and selected.has(id):
			selected.erase(id)
		else:
			if not shift:
				selected.clear()
			selected[id] = true
		return true
	# Not a colonist: main does its normal left press (swing / break / take down); a drag from here boxes.
	_lpress = sp
	_lshift = shift
	_boxing = false
	_lground = bid == 0 and not gather_here
	return false

func _box_allowed() -> bool:
	if not _lground and main._left_mode != "swing":
		return false                      # holding on a tree / own building in reach: main's hold actions
	var hx: int = sim.hero_x
	var hy: int = sim.hero_y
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
	for a in sim.colony.agents:
		if a.inside:
			continue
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
		var walk: bool = not sim.world.blocked.has(tk) and not Orders.gatherable(sim.colony, tk)
		_flags.append([a, _now, "walk" if walk else "target"])

## Stop button / Esc: the selected people drop their orders (back to normal work). Selection kept.
func stop_selected() -> void:
	var list := ids()
	var any := false
	for id in list:
		if sim.orders.has(id):
			any = true
	if any:
		main.sim.enqueue(Commands.order(main.sim.tick, "stop", list))

## main.escape(): cancel a drag, else Stop + clear the selection. False = nothing selected (Esc goes on).
func escape() -> bool:
	if _boxing or _rpress != Vector2.INF:
		_lpress = Vector2.INF
		_boxing = false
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
	_rpress = Vector2.INF
	_rdrag = false

func _sync() -> void:
	if main.sim != sim:
		sim = main.sim
		clear()
		_flags.clear()
		_counts.clear()
		_area_key = ""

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
	if _lpress != Vector2.INF and not _boxing and mp.distance_to(_lpress) > DRAG_PX and main._left_held and _box_allowed():
		_boxing = true
		main._left_released()             # no swinging while drawing a box
	if _rpress != Vector2.INF and not _rdrag and mp.distance_to(_rpress) > DRAG_PX:
		_rdrag = true
	var orders = sim.orders
	_alive.clear()
	if not selected.is_empty() or not orders.by_agent.is_empty():
		for a in sim.colony.agents:
			_alive[int(a.id)] = a
		for id in selected.keys():
			if not _alive.has(id):
				selected.erase(id)
	while not _flags.is_empty() and _now - float(_flags[0][1]) > FLAG_S:
		_flags.pop_front()
	under.visible = not selected.is_empty() and not away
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
	areas_node.visible = not away
	_area_t -= delta
	if orders.areas.is_empty() and _area_key == "":
		pass                              # nothing marked: no work
	elif _area_t <= 0.0 or orders.version != int(_counts.get(-1, -1)):
		_area_t = AREA_RECOUNT_S
		_update_areas()
	if panel != null:
		panel.refresh(sim, ids() if not selected.is_empty() else [], not away and not main.hud_hidden, _now)

## Re-count the areas (4 Hz or on a new order) and redraw them only when something visible changed.
func _update_areas() -> void:
	var orders = sim.orders
	_counts.clear()
	_counts[-1] = orders.version
	if orders.areas.is_empty():
		_area_key = ""
		areas_node.queue_redraw()          # clears the last outline once
		return
	var key := "%d|%.0f|%.0f|%.3f" % [orders.version, main.colony_view.origin.x, main.colony_view.origin.y, main.zoom]
	for id in orders.areas:
		var ar: Dictionary = orders.areas[id]
		var n := 0
		for tk in ar.left:
			if Orders.gatherable(sim.colony, tk):
				n += 1
		_counts[id] = n
		key += "|%d:%d:%.0f" % [id, n, main.colony_view.near_x(float(int(ar.x) * TPX))]
	if key != _area_key:
		_area_key = key
		areas_node.queue_redraw()

# --- Drawing (art px in the world's local space) -------------------------------------------------------

## Line weight in art px: 1 at >= 1x zoom, thicker when zoomed out so lines stay ~2 screen px.
func _k() -> float:
	return maxf(1.0, 1.0 / maxf(main.zoom, 0.01))

func _draw_under() -> void:
	var cv = main.colony_view
	var off := Vector2(_ring_tex.get_width() / 2, _ring_tex.get_height() / 2 - 1)
	for id in selected:
		var a = _alive.get(id)
		if a == null or a.inside:
			continue
		under.draw_texture(_ring_tex, cv._lerp_pos(a).round() - off)

func _draw() -> void:
	if sim == null:
		return                            # the first draw on entering the tree comes before any game
	var cv = main.colony_view
	# Idle markers: people whose order is done, standing by. A cleared work area: a tick bubble, and one
	# "Area cleared" tag per group standing together (4 x 4 tile cells), so it reads as finished, not stuck.
	var tagged := {}
	for id in sim.orders.by_agent:
		var o: Dictionary = sim.orders.by_agent[id]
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
			_tag(self, at + Vector2(-24, -44), "Area cleared", _k())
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
		_tag(self, r.position, "%d x %d" % [w, h], k)

func _draw_areas() -> void:
	if sim == null:
		return                            # the first draw on entering the tree comes before any game
	var cv = main.colony_view
	var k := _k()
	for id in sim.orders.areas:
		var ar: Dictionary = sim.orders.areas[id]
		var r := Rect2(cv._tile_pos(int(ar.x), int(ar.y)), Vector2(int(ar.w), int(ar.h)) * TPX)
		for tk in ar.left:                # still to clear: lightly marked
			if Orders.gatherable(sim.colony, tk):
				var p := Defs.key_tile(tk)
				areas_node.draw_texture(_mark_tex, cv._tile_pos(p.x, p.y), Color(1, 1, 1, 0.55))
		_dashed(areas_node, r, k, P.BRASS[3])
		var n := int(_counts.get(id, ar.left.size()))
		_tag(areas_node, r.position, "%d left" % n, k)

## Pixel dashed outline: 2-px light dashes on an ink backing, art-px aligned.
static func _dashed(ci: CanvasItem, r: Rect2, k: float, col: Color) -> void:
	var dash := 6.0 * k
	var gap := 4.0 * k
	var th := 2.0 * k
	var sides := [[r.position, Vector2(1, 0), r.size.x], [r.position + Vector2(0, r.size.y - th), Vector2(1, 0), r.size.x],
		[r.position, Vector2(0, 1), r.size.y], [r.position + Vector2(r.size.x - th, 0), Vector2(0, 1), r.size.y]]
	for s in sides:
		var at: Vector2 = s[0]
		var dir: Vector2 = s[1]
		var length: float = s[2]
		var d := 0.0
		while d < length:
			var l := minf(dash, length - d)
			var size := dir * l + Vector2(dir.y, dir.x) * th
			var rr := Rect2(at + dir * d, size)
			ci.draw_rect(rr.grow(k), P.INK)
			ci.draw_rect(rr, col)
			d += dash + gap

## A small parchment tag with ink text above a point (the area's top-left corner).
static func _tag(ci: CanvasItem, at: Vector2, text: String, k: float) -> void:
	var s := int(ceil(k))
	var w := float(PixelFont.text_width(text) * s)
	var h := float(PixelFont.SIZE * s)
	var box := Rect2(at + Vector2(0, -h - 5.0 * s), Vector2(w + 6.0 * s, h + 3.0 * s))
	ci.draw_rect(box.grow(s), P.INK)
	ci.draw_rect(box, P.PARCHMENT[3])
	ci.draw_string(PixelFont.get_font(), box.position + Vector2(3.0 * s, 8.0 * s), text, HORIZONTAL_ALIGNMENT_LEFT, -1, PixelFont.SIZE * s, P.UI_TEXT)

# --- Pixel textures (code-drawn, palette only) ------------------------------------------------------------

static func _tex(img: Image) -> ImageTexture:
	return ImageTexture.create_from_image(img)

## Selection ring under the feet: brass ellipse, lit top-left, ink both sides.
static func _make_ring() -> ImageTexture:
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
				img.set_pixel(x, y, P.BRASS[4] if ey < -0.2 or ex < -0.75 else P.BRASS[3])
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

## Tile mark (32 x 32): four corner ticks, light core on ink. Used for area items and target marks.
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
