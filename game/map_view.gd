extends Control
## Strategic map view (M): the explored world at small scale, the colony's buildings as icons,
## the hero, colonists and creatures as dots. Pan with WASD or a drag, zoom with the wheel,
## click a building to open its panel, place buildings when zoomed in (>= 2 px per tile).
## Visual only: reads the sim; main.gd turns clicks into the same commands as the world view.
##
## Cheap by design: terrain is never drawn tile by tile. Each explored chunk's terrain ids
## (the World's own 32x32 byte arrays) are blitted into 256x256-tile R8 region images (one
## texel per tile), uploaded once, and drawn as a handful of textured rects through a palette
## shader (map.gdshader). Edits re-blit only the touched chunk (World.map_dirty).
## The region cache (`regions`, class Regions below) and the marks layer (`draw_marks`) are
## shared with the minimap (game/minimap.gd).

const Defs = preload("res://sim/defs.gd")
const TileArt = preload("res://game/tile_art.gd")
const REGION := 256                         # tiles per region side (8x8 chunks)
const REGIONS_X := Defs.WORLD_W / REGION
const ZOOMS := [0.5, 1.0, 2.0, 3.0, 4.0, 6.0, 8.0]   # screen px per tile
const PLACE_MIN_PPT := 2.0
const PAN_PX_PER_S := 700.0
const BUILD_BUDGET_USEC := 3000

const MAP_COLORS := [
	Color8(86, 150, 70), Color8(40, 100, 44), Color8(128, 122, 108), Color8(220, 200, 136),
	Color8(52, 104, 184), Color8(88, 84, 92), Color8(214, 232, 244), Color8(176, 66, 92),
	Color8(120, 116, 110), Color8(110, 130, 70), Color8(134, 104, 72), Color8(140, 134, 122),
	Color8(110, 78, 50), Color8(110, 170, 70), Color8(226, 190, 70), Color8(60, 110, 70),
]
const UNEXPLORED := Color8(14, 16, 24)
const KIND_COLORS := {
	"crate": Color8(214, 170, 96), "shelter": Color8(200, 124, 80), "storage": Color8(156, 112, 70),
	"campfire": Color8(255, 150, 40), "woodcutter": Color8(96, 160, 64), "quarry": Color8(160, 160, 160),
	"forager": Color8(210, 70, 96), "farm": Color8(230, 196, 80), "sawmill": Color8(190, 146, 100),
}

var sim
var ppt := 3.0                 # screen px per tile
var mcx := 0.0                 # map centre, unwrapped tiles (float64)
var mcy := 0.0
var selected_id := 0
var ghost: Array = []          # [kind, top-left tile, ok] while placing (set by main)

var regions := Regions.new()   # terrain region cache, shared with the minimap
var chunks_built: int:         # debug/bench
	get:
		return regions.chunks_built

var _zi := 3
var _terrain: Control
var _overlay: Control
var _hint: Label
static var _tex := {}

func _ready() -> void:
	# Anchors AND offsets: set_anchors_preset() alone keeps the current rect (zero here, as the
	# node is already in the tree), which left the whole map view 0x0 and drew nothing (stage 1B).
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE     # main.gd routes all map input
	var bg := ColorRect.new()
	bg.color = UNEXPLORED
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(bg)
	_terrain = Control.new()
	_terrain.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_terrain.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var mat := ShaderMaterial.new()
	mat.shader = load("res://game/map.gdshader")
	mat.set_shader_parameter("palette", palette_texture())
	_terrain.material = mat
	_terrain.draw.connect(_draw_terrain)
	add_child(_terrain)
	_overlay = Control.new()
	_overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_overlay.draw.connect(_draw_overlay)
	add_child(_overlay)
	_hint = Label.new()
	_hint.text = "MAP   WASD / drag: pan   wheel: zoom   click a building: open it   B: build (zoomed in)   C: colony   H: hero   M / Esc: close"
	_hint.add_theme_font_size_override("font_size", 13)
	_hint.add_theme_color_override("font_outline_color", Color.BLACK)
	_hint.add_theme_constant_override("outline_size", 3)
	_hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_hint)
	# Top right, under the resource bar (the build bar covers the bottom edge).
	_hint.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT, Control.PRESET_MODE_MINSIZE, 8)
	_hint.offset_top = 36
	_hint.grow_horizontal = Control.GROW_DIRECTION_BEGIN

static var _palette_tex: ImageTexture

## The 256x1 terrain palette (id -> colour, 255 and unknown ids = UNEXPLORED), built once.
static func palette_texture() -> ImageTexture:
	if _palette_tex == null:
		var img := Image.create_empty(256, 1, false, Image.FORMAT_RGBA8)
		img.fill(UNEXPLORED)
		for i in MAP_COLORS.size():
			img.set_pixel(i, 0, MAP_COLORS[i])
		_palette_tex = ImageTexture.create_from_image(img)
	return _palette_tex

## New world (new game / load): drop every cached region.
func reset(p_sim) -> void:
	sim = p_sim
	regions.reset(p_sim)

func open(p_sim, center_x: float, center_y: float) -> void:
	if p_sim != sim:
		reset(p_sim)
	mcx = center_x
	mcy = center_y
	visible = true

func center_on(x: float, y: float) -> void:
	mcx = x
	mcy = y

# --- Coordinates -------------------------------------------------------------------------

func _c() -> Vector2:
	return size * 0.5

## Tile coordinates (unwrapped floats) under a screen point: [x, y].
func screen_to_tile_f(sp: Vector2) -> Array:
	var c := _c()
	return [mcx + (sp.x - c.x) / ppt, mcy + (sp.y - c.y) / ppt]

func screen_to_tile(sp: Vector2) -> Vector2i:
	var f := screen_to_tile_f(sp)
	return Vector2i(posmod(floori(f[0]), Defs.WORLD_W), floori(f[1]))

## Screen point of a tile position (fractional tiles), at the wrapped copy nearest the centre.
func tile_pos_to_screen(tx: float, ty: float) -> Vector2:
	var w := float(Defs.WORLD_W)
	var d := fposmod(tx - mcx + w * 0.5, w) - w * 0.5
	var c := _c()
	return Vector2(c.x + d * ppt, c.y + (ty - mcy) * ppt)

func tile_to_screen(t: Vector2i) -> Vector2:
	return tile_pos_to_screen(t.x + 0.5, t.y + 0.5)

func can_place() -> bool:
	return ppt >= PLACE_MIN_PPT

# --- Input (called by main.gd) ------------------------------------------------------------

func pan(dir: Vector2, delta: float) -> void:
	mcx += dir.x * PAN_PX_PER_S * delta / ppt
	mcy = clampf(mcy + dir.y * PAN_PX_PER_S * delta / ppt, 0.0, Defs.WORLD_H)

func drag(rel: Vector2) -> void:
	mcx -= rel.x / ppt
	mcy = clampf(mcy - rel.y / ppt, 0.0, Defs.WORLD_H)

## Zoom one step in (+1) or out (-1), keeping the tile under the cursor where it is.
func zoom_at(sp: Vector2, step: int) -> void:
	var before := screen_to_tile_f(sp)
	_zi = clampi(_zi + step, 0, ZOOMS.size() - 1)
	ppt = ZOOMS[_zi]
	var after := screen_to_tile_f(sp)
	mcx += before[0] - after[0]
	mcy += before[1] - after[1]

## The building under a screen point (exact footprint, else the nearest icon within 6 px), or 0.
func pick_building(sp: Vector2) -> int:
	var t := screen_to_tile(sp)
	var bid = sim.world.blocked.get(Defs.tkey(t.x, t.y))
	if bid != null:
		return bid
	var best := 0
	var best_d := 6.0
	for b in sim.colony.buildings:
		var r := _building_rect(b)
		var d := maxf(maxf(r.position.x - sp.x, sp.x - r.end.x), maxf(r.position.y - sp.y, sp.y - r.end.y))
		if d < best_d:
			best_d = d
			best = b.id
	return best

func _building_rect(b: Dictionary) -> Rect2:
	return building_rect(self, b)

## A building's screen rect in view `v` (at least 5x5 px so tiny icons stay visible/clickable).
static func building_rect(v, b: Dictionary) -> Rect2:
	var p: Vector2 = v.tile_pos_to_screen(b.x, b.y)
	var s := Vector2(b.w, b.h) * float(v.ppt)
	if s.x < 5.0:                     # tiny at low zoom: keep icons clickable
		var c := p + s * 0.5
		return Rect2(c - Vector2(2.5, 2.5), Vector2(5, 5))
	return Rect2(p, s)

# --- Per frame ------------------------------------------------------------------------------

func update_frame(_delta: float) -> void:
	regions.update(mcx, mcy, BUILD_BUDGET_USEC)
	_terrain.queue_redraw()
	_overlay.queue_redraw()

## Terrain region cache: 256x256-tile R8 images (one texel per tile, terrain ids straight from
## World.get_chunk, 255 = not explored) and their textures. Owned by the map view, shared with
## the minimap; whoever is on screen calls update() (it drains World.map_dirty, so keep one per sim).
class Regions extends RefCounted:
	var sim
	var regions := {}          # Vector2i(region x wrapped, region y) -> [Image, ImageTexture]
	var built := {}            # chunk key -> true
	var pending: Array = []    # chunk keys waiting to be blitted
	var queued := {}           # the same keys, for O(1) lookups
	var explored_seen := -1
	var chunks_built := 0

	func reset(p_sim) -> void:
		sim = p_sim
		regions.clear()
		built.clear()
		pending.clear()
		queued.clear()
		explored_seen = -1

	## Queue newly explored / edited chunks (nearest tile (cx, cy) first) and blit some of them
	## within budget_usec (at least one chunk).
	func update(cx: float, cy: float, budget_usec: int) -> void:
		if sim == null:
			return
		_queue_new_chunks(cx, cy)
		_build_some(budget_usec)

	func _queue_new_chunks(mcx: float, mcy: float) -> void:
		var wd: Dictionary = sim.world.map_dirty
		if not wd.is_empty():
			for ck in wd:
				if built.has(ck):
					built.erase(ck)
					queued[ck] = true
					pending.push_front(ck)
			wd.clear()
		if sim.explored.size() == explored_seen:
			return
		explored_seen = sim.explored.size()
		var add: Array = []
		for ck in sim.explored:
			if not built.has(ck) and not queued.has(ck):
				add.append(ck)
				queued[ck] = true
		var wc := Defs.WORLD_WIDTH_CHUNKS
		var ccx := posmod(floori(mcx / Defs.CHUNK_SIZE), wc)
		var ccy := floori(mcy / Defs.CHUNK_SIZE)
		add.sort_custom(func(a, b):
			var ax := absi(posmod(a % wc - ccx + wc / 2, wc) - wc / 2) + absi(a / wc - ccy)
			var bx := absi(posmod(b % wc - ccx + wc / 2, wc) - wc / 2) + absi(b / wc - ccy)
			return ax < bx)
		pending.append_array(add)

	func _build_some(budget_usec: int) -> void:
		if pending.is_empty():
			return
		var t0 := Time.get_ticks_usec()
		var touched := {}
		var n := Defs.CHUNK_SIZE
		var wc := Defs.WORLD_WIDTH_CHUNKS
		while not pending.is_empty() and (touched.is_empty() or Time.get_ticks_usec() - t0 < budget_usec):
			var ck: int = pending.pop_front()
			queued.erase(ck)
			var cx := ck % wc
			var cy := ck / wc
			var data: PackedByteArray = sim.world.get_chunk(cx, cy)
			var img := Image.create_from_data(n, n, false, Image.FORMAT_R8, data)
			var rk := Vector2i(cx * n / REGION, cy * n / REGION)
			var reg = regions.get(rk)
			if reg == null:
				var ri := Image.create_empty(REGION, REGION, false, Image.FORMAT_R8)
				ri.fill(Color(1, 0, 0))                     # id 255: unexplored
				reg = [ri, null]
				regions[rk] = reg
			(reg[0] as Image).blit_rect(img, Rect2i(0, 0, n, n), Vector2i((cx * n) % REGION, (cy * n) % REGION))
			touched[rk] = true
			built[ck] = true
			chunks_built += 1
		for rk in touched:
			var reg: Array = regions[rk]
			if reg[1] == null:
				reg[1] = ImageTexture.create_from_image(reg[0])
			else:
				(reg[1] as ImageTexture).update(reg[0])

	## Draw the regions that overlap a view of `view_size` px centred on tile (mcx, mcy) at ppt px
	## per tile, onto `ci` (whose material is map.gdshader). One textured rect per region.
	func draw(ci: CanvasItem, view_size: Vector2, mcx: float, mcy: float, ppt: float) -> void:
		var c := view_size * 0.5
		var x0 := mcx - c.x / ppt
		var x1 := mcx + c.x / ppt
		var y0 := maxf(0.0, mcy - c.y / ppt)
		var y1 := minf(float(Defs.WORLD_H), mcy + c.y / ppt)
		for ry in range(floori(y0 / REGION), floori(y1 / REGION) + 1):
			for rx in range(floori(x0 / REGION), floori(x1 / REGION) + 1):
				var reg = regions.get(Vector2i(posmod(rx, REGIONS_X), ry))
				if reg == null or reg[1] == null:
					continue
				var p := Vector2(c.x + (rx * REGION - mcx) * ppt, c.y + (ry * REGION - mcy) * ppt)
				ci.draw_texture_rect(reg[1], Rect2(p, Vector2(REGION, REGION) * ppt), false)

# --- Drawing ------------------------------------------------------------------------------

func _draw_terrain() -> void:
	regions.draw(_terrain, size, mcx, mcy, ppt)

static func _btex(kind: String) -> Texture2D:
	if not _tex.has(kind):
		var s: Vector2i = Defs.BUILDINGS[kind].size
		_tex[kind] = TileArt.build_building(kind, s.x, s.y)
	return _tex[kind]

func _draw_overlay() -> void:
	var o := _overlay
	var c = sim.colony
	var r := float(Defs.COLONY_RADIUS)
	var hp0 := tile_pos_to_screen(c.home.x + 0.5 - r, c.home.y + 0.5 - r)
	o.draw_rect(Rect2(hp0, Vector2(2 * r, 2 * r) * ppt), Color(1, 1, 1, 0.25), false, 1.0)
	draw_marks(o, self, sim, selected_id)
	if not ghost.is_empty():
		var d: Dictionary = Defs.BUILDINGS[ghost[0]]
		var gp := tile_pos_to_screen(ghost[1].x, ghost[1].y)
		var gr := Rect2(gp, Vector2(d.size) * ppt)
		o.draw_rect(gr, Color(0.3, 1.0, 0.4, 0.35) if ghost[2] else Color(1.0, 0.25, 0.2, 0.4))
		o.draw_rect(gr, Color(0.3, 1.0, 0.4) if ghost[2] else Color(1.0, 0.3, 0.2), false, 1.0)

## The marks layer, shared with the minimap: campfire light circles, buildings (icons from 4 px per
## tile, else kind-coloured rects), colonist / creature dots and the hero. `v` is the view: it has
## `ppt` and `tile_pos_to_screen(tx, ty)` (MapView or Minimap). Draws onto `o` inside its _draw.
static func draw_marks(o: CanvasItem, v, sim, selected: int = 0) -> void:
	var c = sim.colony
	var ppt: float = v.ppt
	# Campfire light = where night creatures won't go.
	for b in c.buildings:
		if b.done and b.kind == "campfire":
			var fp: Vector2 = v.tile_pos_to_screen(b.x + 0.5, b.y + 0.5)
			o.draw_circle(fp, (Defs.LIGHT_RADIUS + 0.5) * ppt, Color(1.0, 0.6, 0.2, 0.16))
	for b in c.buildings:
		var rect := building_rect(v, b)
		var col: Color = KIND_COLORS.get(b.kind, Color.WHITE)
		if ppt >= 4.0:
			o.draw_texture_rect(_btex(b.kind), rect, false, Color(1, 1, 1, 1.0 if b.done else 0.45))
		else:
			o.draw_rect(rect, col if b.done else Color(col, 0.45))
			o.draw_rect(rect, Color(0.08, 0.06, 0.05), false, 1.0)
		if not b.done:
			o.draw_rect(rect.grow(1), Color(1, 1, 1, 0.6), false, 1.0)
		if b.id == selected:
			o.draw_rect(rect.grow(2), Color(1, 0.95, 0.4), false, 2.0)
			var d: Dictionary = Defs.BUILDINGS[b.kind]
			if d.has("radius"):
				var rr := float(d.radius)
				var tl: Vector2 = v.tile_pos_to_screen(b.x + b.w / 2 - rr, b.y + b.h / 2 - rr)
				o.draw_rect(Rect2(tl, Vector2(2 * rr + 1, 2 * rr + 1) * ppt), Color(1, 0.95, 0.4, 0.5), false, 1.0)
	var dot := maxf(2.0, ppt * 0.8)
	for a in c.agents:
		if a.inside:
			continue
		var p: Vector2 = v.tile_pos_to_screen(a.x / float(Defs.SUB), a.y / float(Defs.SUB))
		var col := Color(0.95, 0.3, 0.25) if a.down else Color(0.55, 0.8, 1.0)
		o.draw_rect(Rect2(p - Vector2(dot, dot) * 0.5, Vector2(dot, dot)), col)
	for cr in sim.creatures.list:
		var p: Vector2 = v.tile_pos_to_screen(cr.x / float(Defs.SUB), cr.y / float(Defs.SUB))
		if cr.k == Defs.Creature.STALKER:
			o.draw_circle(p, dot * 0.9 + 1.0, Color(0, 0, 0))
			o.draw_circle(p, dot * 0.9, Color(0.9, 0.15, 0.25))
		else:
			o.draw_circle(p, dot * 0.7, Color(0.85, 0.7, 0.45))
	# The hero: an orange diamond (grey when knocked out).
	var hp: Vector2 = v.tile_pos_to_screen(sim.hero_x / float(Defs.SUB), sim.hero_y / float(Defs.SUB))
	var hs := maxf(5.0, ppt * 1.2)
	var pts := PackedVector2Array([hp + Vector2(0, -hs), hp + Vector2(hs, 0), hp + Vector2(0, hs), hp + Vector2(-hs, 0)])
	o.draw_colored_polygon(pts, Color(0.5, 0.5, 0.5) if sim.hero_down > 0 else Color(1.0, 0.55, 0.15))
	pts.append(pts[0])
	o.draw_polyline(pts, Color(0.1, 0.06, 0.04), 1.5)
