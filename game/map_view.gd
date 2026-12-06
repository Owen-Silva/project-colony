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
##
## Fog of exploration (sim/explore.gd, DESIGN "Map: explored only"): only explored land is drawn, as it
## looked when last seen. Each region also holds an RG8 fog image (one texel per 4x4-tile vision cell:
## explored, live) drawn by a second pass of map.gdshader over the terrain: unexplored = parchment with a
## burnt, ink-lined, dithered edge; remembered = washed toward the paper; live = full colour. A third
## draw (the backdrop) puts the same parchment under everything, so regions never built need nothing.
## Changes arrive as chunk keys (explore.fog_dirty / view_chunks) and only those cells / chunks are redone.

const Defs = preload("res://sim/defs.gd")
const Art = preload("res://game/art/art.gd")
const P = preload("res://game/art/palette.gd")
const PowerOverlay = preload("res://ui/power_overlay.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const REGION := 256                         # tiles per region side (8x8 chunks)
const REGIONS_X := Defs.WORLD_W / REGION
const ZOOMS := [0.5, 1.0, 2.0, 3.0, 4.0, 6.0, 8.0]   # screen px per tile
const PLACE_MIN_PPT := 2.0
const PAN_PX_PER_S := 700.0
const BUILD_BUDGET_USEC := 3000

## Terrain colours by Defs.Terrain id, all from the art palette (game/art/palette.gd).
const MAP_COLORS := [
	P.GRASS[2], P.LEAF[1], P.STONE[2], P.SAND[2],              # grass forest rock sand
	P.WATER[2], P.MOUNTAIN[2], P.ICE[2], P.BERRY[2],           # water mountain ice bush
	P.STONE[3], P.WOOD[2], P.DIRT[2], P.GRAVEL[2],             # boulder stump dirt gravel
	P.FARMLAND[2], P.GRASS[3], P.WHEAT[2], P.LEAF[2],          # farmland crop ripe picked bush
]
const UNEXPLORED := Color("#120f1a")
## Building colours (small map marks / minimap), from the palette; every Defs.BUILDINGS kind.
const KIND_COLORS := {
	"crate": P.WOOD[4], "shelter": P.CANVAS[2], "house": P.ROOF[3], "stone_house": P.STONE[4],
	"storage": P.WOOD[3], "warehouse": P.PLANK[3], "campfire": P.FIRE[3], "woodcutter": P.LEAF[3],
	"quarry": P.GRAVEL[3], "forager": P.BERRY[2], "farm": P.WHEAT[3], "ranch": P.WOOL[2],
	"sawmill": P.PLANK[2], "mill": P.THATCH[3], "bakery": P.FIRE[2], "weaver": P.CLOTH_TEAL[3],
	"mason": P.METAL[3],
	# stage 3
	"research_hut": P.CLOTH_TEAL[3], "mine": P.LEAF_AUTUMN[2], "smelter": P.FIRE[2], "machine_shop": P.METAL[2],
	"coal_generator": P.STONE[1], "wind_turbine": P.WOOL[3], "power_pole": P.WOOD[2], "well": P.WATER[3],
}
## Ore deposits: each region has a second R8 layer drawn over the terrain with the same palette (so the
## map, the minimap and every zoom get them for free): id = DEP_ID + Defs.Deposit kind - 1, + 2 when
## used up, DEP_NONE (transparent) elsewhere. The terrain id image stays exactly the World's tiles.
const DEP_ID := 40
const DEP_NONE := 39                        # deposit layer "no ore" = a transparent palette entry
const DEP_COLORS := [Color("#d0683a"), Color("#2a2236"), Color("#7d6660"), Color("#58525e")]   # iron, coal, iron spent, coal spent
const SPENT_CHECK_FRAMES := 30              # how often (frames) the region cache looks for newly used-up deposits
const Explore = preload("res://sim/explore.gd")
const CHUNKS_PER_REGION := REGION / Defs.CHUNK_SIZE
const FOG_CELLS := REGION / Explore.CELL    # vision cells per region side (64)
const FOG_N := FOG_CELLS + 2                # + a 1-cell apron each side (neighbours' edge cells)
const FOG_SRC := Rect2(1, 1, FOG_CELLS, FOG_CELLS)
const VOID := Color("#2a1f26")              # beyond the poles (the map clamps its centre to the world's rows)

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

var power_overlay := false    # stage 3: networks / wires / short machines (toggle_power_overlay; P in main)
var _power_btn: Button
var _power_legend: Label
var _zi := 3
var _terrain: Control
var _overlay: Control
var _fogbg: Control
var _fog: Control
var _fog_mat: ShaderMaterial
var _fog_last := PackedFloat32Array([NAN, NAN, NAN, NAN])
var _hint: Label
static var _tex := {}

func _ready() -> void:
	# Anchors AND offsets: set_anchors_preset() alone keeps the current rect (zero here, as the
	# node is already in the tree), which left the whole map view 0x0 and drew nothing (stage 1B).
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE     # main.gd routes all map input
	var bg := ColorRect.new()
	bg.color = VOID
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(bg)
	_fog_mat = make_fog_material()
	_fogbg = Control.new()
	_fogbg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_fogbg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_fogbg.material = _fog_mat
	_fogbg.draw.connect(_draw_fogbg)
	add_child(_fogbg)
	_terrain = Control.new()
	_terrain.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_terrain.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var mat := ShaderMaterial.new()
	mat.shader = load("res://game/map.gdshader")
	mat.set_shader_parameter("palette", palette_texture())
	_terrain.material = mat
	_terrain.draw.connect(_draw_terrain)
	add_child(_terrain)
	_fog = Control.new()
	_fog.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_fog.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_fog.material = _fog_mat
	_fog.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR     # smooth cell edges
	_fog.draw.connect(_draw_fog)
	add_child(_fog)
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
	# Stage 3: power overlay toggle (top left, under the resource bar) + its legend line, in a
	# full-screen holder that lets every other click through to main's map input.
	var pui := Control.new()
	pui.name = "PowerUI"
	pui.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	pui.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(pui)
	_power_btn = Button.new()
	_power_btn.name = "PowerToggle"
	_power_btn.text = "Power overlay (P)"
	_power_btn.toggle_mode = true
	_power_btn.focus_mode = Control.FOCUS_NONE
	_power_btn.theme = GameTheme.get_theme(GameTheme.scale_for(get_viewport_rect().size))
	_power_btn.theme_type_variation = &"GameButton"
	_power_btn.position = Vector2(8, 36)
	_power_btn.toggled.connect(set_power_overlay)
	pui.add_child(_power_btn)
	_power_legend = Label.new()
	_power_legend.name = "PowerLegend"
	_power_legend.add_theme_font_size_override("font_size", 13)
	_power_legend.add_theme_color_override("font_outline_color", Color.BLACK)
	_power_legend.add_theme_constant_override("outline_size", 3)
	_power_legend.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_power_legend.visible = false
	pui.add_child(_power_legend)

static var _palette_tex: ImageTexture
static var _fog_zero: ImageTexture

## A ShaderMaterial for the fog passes (map.gdshader mode 1), colours from the art palette.
static func make_fog_material() -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = load("res://game/map.gdshader")
	m.set_shader_parameter(&"mode", 1)
	m.set_shader_parameter(&"world_w", float(Defs.WORLD_W))
	m.set_shader_parameter(&"uv_per_tile", float(FOG_CELLS) / float(FOG_N) / float(REGION))
	m.set_shader_parameter(&"paper", P.PARCHMENT[2])
	m.set_shader_parameter(&"paper_dark", P.PARCHMENT[1])
	m.set_shader_parameter(&"paper_burn", P.PARCHMENT[0])
	m.set_shader_parameter(&"ink", P.INK_SOFT)
	m.set_shader_parameter(&"faded", Color(P.CANVAS[2], 0.34))
	return m

## Per frame: where the view is (the fog's patterns are anchored to the world). px = dither block size.
## Only changed values are sent: `last` = the caller's PackedFloat32Array(4) of what it sent last
static func set_fog_view(m: ShaderMaterial, last: PackedFloat32Array, view_size: Vector2, cx: float, cy: float, p_ppt: float, px: float) -> void:
	var ox := cx - view_size.x * 0.5 / p_ppt
	var oy := cy - view_size.y * 0.5 / p_ppt
	if ox != last[0] or oy != last[1]:
		last[0] = ox
		last[1] = oy
		m.set_shader_parameter(&"origin", Vector2(ox, oy))
	if p_ppt != last[2]:
		last[2] = p_ppt
		m.set_shader_parameter(&"ppt", p_ppt)
	if px != last[3]:
		last[3] = px
		m.set_shader_parameter(&"px", px)

## The parchment backdrop: one rect over the world's rows in view (fog texture of zeros = unexplored).
static func draw_fog_backdrop(ci: CanvasItem, view_size: Vector2, cy: float, p_ppt: float) -> void:
	if _fog_zero == null:
		var img := Image.create_empty(1, 1, false, Image.FORMAT_RG8)
		img.fill(Color(0, 0, 0))
		_fog_zero = ImageTexture.create_from_image(img)
	var top := maxf(0.0, view_size.y * 0.5 - cy * p_ppt)
	var bottom := minf(view_size.y, view_size.y * 0.5 + (Defs.WORLD_H - cy) * p_ppt)
	if bottom > top:
		ci.draw_texture_rect(_fog_zero, Rect2(0.0, top, view_size.x, bottom - top), false)

## The 256x1 terrain palette (id -> colour, 255 and unknown ids = UNEXPLORED), built once.
static func palette_texture() -> ImageTexture:
	if _palette_tex == null:
		var img := Image.create_empty(256, 1, false, Image.FORMAT_RGBA8)
		img.fill(UNEXPLORED)
		for i in MAP_COLORS.size():
			img.set_pixel(i, 0, MAP_COLORS[i])
		for i in DEP_COLORS.size():
			img.set_pixel(DEP_ID + i, 0, DEP_COLORS[i])
		img.set_pixel(DEP_NONE, 0, Color(0, 0, 0, 0))
		img.set_pixel(255, 0, Color(0, 0, 0, 0))       # never blitted: the fog backdrop shows through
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

## Power overlay on/off (the map's button, or main's P key in part B).
func set_power_overlay(on: bool) -> void:
	power_overlay = on
	if _power_btn != null:
		_power_btn.set_pressed_no_signal(on)
	if _power_legend != null:
		_power_legend.visible = on
	if _overlay != null:
		_overlay.queue_redraw()

func toggle_power_overlay() -> void:
	set_power_overlay(not power_overlay)

func update_frame(_delta: float) -> void:
	regions.update(mcx, mcy, BUILD_BUDGET_USEC)
	set_fog_view(_fog_mat, _fog_last, size, mcx, mcy, ppt, float(maxi(1, GameTheme.scale_for(size) - 1)))
	_fogbg.queue_redraw()
	_fog.queue_redraw()
	if power_overlay and _power_legend != null and sim != null and "power" in sim.colony:
		_power_legend.text = PowerOverlay.summary(sim)
		_power_legend.position = Vector2(8, 36 + _power_btn.size.y + 4)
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
	var spent := {}            # deposit id -> true once drawn as used up
	var dep_marks := {}        # deposit id -> [Vector2 centre (tiles), kind] for explored deposit centres
	var _spent_tick := 0
	var ex                     # sim.explore (null: a sim without exploration = everything shown)
	var fog_updates := 0       # fog texture uploads (debug/bench)
	var _fog_touched := {}
	var _cell_buf := PackedByteArray()
	var _cell_img := Image.create_empty(Explore.CPC, Explore.CPC, false, Image.FORMAT_RG8)

	func _init() -> void:
		_cell_buf.resize(Explore.CPC * Explore.CPC * 2)

	## Paint the ore deposit tiles of the n x n chunk at world tile (x0, y0) into `dep` (the region's
	## deposit layer, chunk at texel (ox, oy)): DEP_NONE everywhere, DEP_ID + kind - 1 on ore tiles
	## (+ 2 once the colony used the deposit up). Pure world data (seeded, wrap-safe). The terrain
	## id image stays exactly the World's tiles; the layer is drawn over it with the same palette.
	func stamp_deposits(dep: Image, x0: int, y0: int, n: int, ox: int, oy: int) -> void:
		dep.fill_rect(Rect2i(ox, oy, n, n), Color(DEP_NONE / 255.0, 0, 0))
		if not sim.world.has_method("deposits_in_rect"):
			return
		for d in sim.world.deposits_in_rect(x0 - Defs.DEPOSIT_CELL, y0 - Defs.DEPOSIT_CELL, n + 2 * Defs.DEPOSIT_CELL, n + 2 * Defs.DEPOSIT_CELL):
			var used: bool = sim.colony.deposit_left(int(d.id)) <= 0
			if used:
				spent[int(d.id)] = true
			var id: int = DEP_ID + int(d.kind) - 1 + (2 if used else 0)
			var clx := posmod(int(d.cx) - x0, Defs.WORLD_W)
			if clx < n and int(d.cy) >= y0 and int(d.cy) < y0 + n:
				dep_marks[int(d.id)] = [Vector2(int(d.cx) + 0.5, int(d.cy) + 0.5), int(d.kind)]
			var col := Color(id / 255.0, 0, 0)
			for t: Vector2i in d.tiles:
				var lx := posmod(t.x - x0, Defs.WORLD_W)
				var ly := t.y - y0
				if lx < n and ly >= 0 and ly < n:
					dep.set_pixel(ox + lx, oy + ly, col)

	## Deposit id at world tile (x, y) as drawn on the map (DEP_NONE = none / not built yet).
	func dep_texel(x: int, y: int) -> int:
		var wx := posmod(x, Defs.WORLD_W)
		var reg = regions.get(Vector2i(wx / REGION, y / REGION))
		if reg == null or reg[2] == null:
			return DEP_NONE
		return roundi((reg[2] as Image).get_pixel(wx % REGION, y % REGION).r * 255.0)

	## Deposits the colony used up since the last look: re-blit the chunks they cover (cheap: only
	## mined deposits are checked, every SPENT_CHECK_FRAMES calls).
	func _queue_spent() -> void:
		_spent_tick += 1
		if _spent_tick < SPENT_CHECK_FRAMES or not ("mined" in sim.colony):
			return
		_spent_tick = 0
		var wc := Defs.WORLD_WIDTH_CHUNKS
		for id in sim.colony.mined:
			if spent.has(int(id)) or sim.colony.deposit_left(int(id)) > 0:
				continue
			spent[int(id)] = true
			for t: Vector2i in sim.world.deposit(int(id)).get("tiles", []):
				var ck: int = (t.y / Defs.CHUNK_SIZE) * wc + posmod(t.x, Defs.WORLD_W) / Defs.CHUNK_SIZE
				if built.has(ck):
					built.erase(ck)
					queued[ck] = true
					pending.push_front(ck)

	func reset(p_sim) -> void:
		sim = p_sim
		ex = p_sim.get("explore") if p_sim != null else null
		regions.clear()
		built.clear()
		pending.clear()
		queued.clear()
		explored_seen = -1
		spent.clear()
		dep_marks.clear()
		fog_updates = 0
		if ex != null:              # a fresh cache: every region's fog is built from the explore state
			ex.fog_dirty.clear()
			ex.view_chunks.clear()

	## Queue newly explored / edited chunks (nearest tile (cx, cy) first), blit some of them within
	## budget_usec (at least one chunk), and repaint the fog cells that changed (sim.explore.fog_dirty).
	func update(cx: float, cy: float, budget_usec: int) -> void:
		if sim == null:
			return
		var fresh := _drain_explore()
		_queue_new_chunks(cx, cy, fresh)
		_queue_spent()
		_build_some(budget_usec)

	## Drains sim.explore: re-blits chunks whose remembered terrain changed (view_chunks), repaints the
	## fog cells of changed chunks in every built region whose window holds them (fog_dirty), and queues
	## chunks that just got their first explored cells (nearest first). Returns how many were queued.
	func _drain_explore() -> int:
		if ex == null:
			return 0
		var vc: Dictionary = ex.view_chunks
		if not vc.is_empty():
			for ck in vc:
				if built.has(ck):
					built.erase(ck)
					queued[ck] = true
					pending.push_front(ck)
			vc.clear()
		var fd: Dictionary = ex.fog_dirty
		if fd.is_empty():
			return 0
		var fresh := 0
		var wc := Defs.WORLD_WIDTH_CHUNKS
		for ck in fd:
			if not built.has(ck) and not queued.has(ck) and ex.masks.has(ck):
				queued[ck] = true
				pending.push_front(ck)
				fresh += 1
			var bits: Array = ex.chunk_bits(ck)
			var e: int = bits[0]
			var l: int = bits[1]
			var ccx: int = ck % wc
			var ccy: int = ck / wc
			var rx := ccx / CHUNKS_PER_REGION
			var ry := ccy / CHUNKS_PER_REGION
			var lcx := ccx % CHUNKS_PER_REGION
			var lcy := ccy % CHUNKS_PER_REGION
			# its own region, plus the neighbours whose 1-cell apron it borders
			for dy in range(-1, 2):
				if (dy == -1 and lcy != 0) or (dy == 1 and lcy != CHUNKS_PER_REGION - 1):
					continue
				for dx in range(-1, 2):
					if (dx == -1 and lcx != 0) or (dx == 1 and lcx != CHUNKS_PER_REGION - 1):
						continue
					var rk := Vector2i(posmod(rx + dx, REGIONS_X), ry + dy)
					var reg = regions.get(rk)
					if reg != null:
						_fog_paint(reg[4], rk, ck, e, l)
						_fog_touched[rk] = true
		fd.clear()
		for rk in _fog_touched:
			var reg: Array = regions[rk]
			if reg[5] != null:
				(reg[5] as ImageTexture).update(reg[4])
				fog_updates += 1
		_fog_touched.clear()
		return fresh

	func _queue_new_chunks(mcx: float, mcy: float, fresh: int) -> void:
		var wd: Dictionary = sim.world.map_dirty
		if not wd.is_empty():
			for ck in wd:
				if built.has(ck):
					built.erase(ck)
					queued[ck] = true
					pending.push_front(ck)
			wd.clear()
		# Chunks explored through sim.explore were queued by _drain_explore; a full scan only when
		# something else added explored chunks (old code / tests set sim.explored[ck] = true directly).
		var n: int = sim.explored.size()
		if n == explored_seen:
			return
		if explored_seen >= 0 and n == explored_seen + fresh:
			explored_seen = n
			return
		explored_seen = n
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
			if not sim.explored.has(ck):      # never explored (e.g. an edit next to the fog): not generated
				continue
			var cx := ck % wc
			var cy := ck / wc
			var data: PackedByteArray = sim.world.get_chunk(cx, cy)
			if ex != null:                    # remembered tiles show what was last seen there
				var patch: PackedInt32Array = ex.seen_patch(sim.world, ck)
				if not patch.is_empty():
					data = data.duplicate()
					for i in range(0, patch.size(), 2):
						data[patch[i]] = patch[i + 1]
			var img := Image.create_from_data(n, n, false, Image.FORMAT_R8, data)
			var rk := Vector2i(cx * n / REGION, cy * n / REGION)
			var reg = regions.get(rk)
			if reg == null:
				var ri := Image.create_empty(REGION, REGION, false, Image.FORMAT_R8)
				ri.fill(Color(1, 0, 0))                     # id 255: not blitted (transparent: fog shows)
				var di := Image.create_empty(REGION, REGION, false, Image.FORMAT_R8)
				di.fill(Color(DEP_NONE / 255.0, 0, 0))
				reg = [ri, null, di, null, _fog_build(rk), null]
				regions[rk] = reg
			(reg[0] as Image).blit_rect(img, Rect2i(0, 0, n, n), Vector2i((cx * n) % REGION, (cy * n) % REGION))
			stamp_deposits(reg[2], cx * n, cy * n, n, (cx * n) % REGION, (cy * n) % REGION)
			touched[rk] = true
			built[ck] = true
			chunks_built += 1
		for rk in touched:
			var reg: Array = regions[rk]
			if reg[1] == null:
				reg[1] = ImageTexture.create_from_image(reg[0])
				reg[3] = ImageTexture.create_from_image(reg[2])
				reg[5] = ImageTexture.create_from_image(reg[4])
			else:
				(reg[1] as ImageTexture).update(reg[0])
				(reg[3] as ImageTexture).update(reg[2])

	# --- Fog (sim.explore) ----------------------------------------------------------------
	# Each region has an RG8 fog image at vision-cell resolution (4x4 tiles a texel) with a 1-cell apron
	# copied from its neighbours, so the LINEAR-filtered edge is smooth across region borders:
	# FOG_N x FOG_N texels, texel (1, 1) = the region's first cell. R = explored, G = live (0 / 255).
	# Built whole when the region is made; afterwards only the cells of chunks in explore.fog_dirty.

	func _fog_build(rk: Vector2i) -> Image:
		var img := Image.create_empty(FOG_N, FOG_N, false, Image.FORMAT_RG8)
		if ex == null:                  # no exploration in this sim: everything explored and live
			img.fill(Color(1, 1, 0))
			return img
		var wc := Defs.WORLD_WIDTH_CHUNKS
		for dy in range(-1, CHUNKS_PER_REGION + 1):
			var cy := rk.y * CHUNKS_PER_REGION + dy
			if cy < 0 or cy >= Defs.WORLD_H / Defs.CHUNK_SIZE:
				continue
			for dx in range(-1, CHUNKS_PER_REGION + 1):
				var ck := cy * wc + posmod(rk.x * CHUNKS_PER_REGION + dx, wc)
				if not ex.masks.has(ck) and not ex.live.has(ck):
					continue
				var bits: Array = ex.chunk_bits(ck)
				_fog_paint(img, rk, ck, bits[0], bits[1])
		return img

	## Paint chunk ck's cells (explored bits e, live bits l) where they fall in region rk's fog window.
	func _fog_paint(img: Image, rk: Vector2i, ck: int, e: int, l: int) -> void:
		var wc := Defs.WORLD_WIDTH_CHUNKS
		var cpc := Explore.CPC
		var lx0 := posmod((ck % wc) * cpc - (rk.x * FOG_CELLS - 1), Explore.CELLS_W)
		if lx0 > Explore.CELLS_W - cpc:      # the chunk just left of the window (wrapped)
			lx0 -= Explore.CELLS_W
		var ly0 := (ck / wc) * cpc - (rk.y * FOG_CELLS - 1)
		var x0 := maxi(lx0, 0)
		var x1 := mini(lx0 + cpc, FOG_N)
		var y0 := maxi(ly0, 0)
		var y1 := mini(ly0 + cpc, FOG_N)
		if x0 >= x1 or y0 >= y1:
			return
		if (e == 0 or e == -1) and (l == 0 or l == -1):      # uniform chunk: one fill
			img.fill_rect(Rect2i(x0, y0, x1 - x0, y1 - y0), Color(1.0 if e != 0 else 0.0, 1.0 if l != 0 else 0.0, 0.0))
			return
		# mixed chunk: its 8x8 cells as RG8 bytes into a reused scratch image, then one blit
		var buf := _cell_buf
		for i in cpc * cpc:
			var bit := 1 << i
			buf[2 * i] = 255 if e & bit != 0 else 0
			buf[2 * i + 1] = 255 if l & bit != 0 else 0
		_cell_img.set_data(cpc, cpc, false, Image.FORMAT_RG8, buf)
		img.blit_rect(_cell_img, Rect2i(x0 - lx0, y0 - ly0, x1 - x0, y1 - y0), Vector2i(x0, y0))

	## Fog state drawn for a tile: 0 unexplored, 1 remembered, 2 live (reads the region's fog image;
	## -1 when the tile's region isn't built). For tests and tools.
	func fog_texel(x: int, y: int) -> int:
		var wx := posmod(x, Defs.WORLD_W)
		var reg = regions.get(Vector2i(wx / REGION, y / REGION))
		if reg == null:
			return -1
		var c: Color = (reg[4] as Image).get_pixel(1 + (wx % REGION) / Explore.CELL, 1 + (y % REGION) / Explore.CELL)
		if c.r < 0.5:
			return 0
		return 2 if c.g >= 0.5 else 1

	## Terrain id drawn for a tile (255 = not blitted; -1 = region not built). For tests and tools.
	func terrain_texel(x: int, y: int) -> int:
		var wx := posmod(x, Defs.WORLD_W)
		var reg = regions.get(Vector2i(wx / REGION, y / REGION))
		if reg == null:
			return -1
		return roundi((reg[0] as Image).get_pixel(wx % REGION, y % REGION).r * 255.0)

	## Draw the regions that overlap a view of `view_size` px centred on tile (mcx, mcy) at ppt px
	## per tile, onto `ci` (whose material is map.gdshader, mode 0). One textured rect per region
	## (+ one for its ore deposits).
	func draw(ci: CanvasItem, view_size: Vector2, mcx: float, mcy: float, ppt: float) -> void:
		var c := view_size * 0.5
		var x0 := mcx - c.x / ppt
		var x1 := mcx + c.x / ppt
		var y0 := maxf(0.0, mcy - c.y / ppt)
		var y1 := minf(float(Defs.WORLD_H) - 0.001, mcy + c.y / ppt)
		for ry in range(floori(y0 / REGION), floori(y1 / REGION) + 1):
			for rx in range(floori(x0 / REGION), floori(x1 / REGION) + 1):
				var reg = regions.get(Vector2i(posmod(rx, REGIONS_X), ry))
				if reg == null or reg[1] == null:
					continue
				var p := Vector2(c.x + (rx * REGION - mcx) * ppt, c.y + (ry * REGION - mcy) * ppt)
				ci.draw_texture_rect(reg[1], Rect2(p, Vector2(REGION, REGION) * ppt), false)
				ci.draw_texture_rect(reg[3], Rect2(p, Vector2(REGION, REGION) * ppt), false)   # ore deposits

	## The fog pass over the terrain (material map.gdshader mode 1, LINEAR filter): each built region's
	## fog image, its inner 64x64 cells stretched over the region (the apron only feeds the filter).
	func draw_fog(ci: CanvasItem, view_size: Vector2, mcx: float, mcy: float, ppt: float) -> void:
		var c := view_size * 0.5
		var x0 := mcx - c.x / ppt
		var x1 := mcx + c.x / ppt
		var y0 := maxf(0.0, mcy - c.y / ppt)
		var y1 := minf(float(Defs.WORLD_H) - 0.001, mcy + c.y / ppt)
		for ry in range(floori(y0 / REGION), floori(y1 / REGION) + 1):
			for rx in range(floori(x0 / REGION), floori(x1 / REGION) + 1):
				var reg = regions.get(Vector2i(posmod(rx, REGIONS_X), ry))
				if reg == null or reg[5] == null:
					continue
				var p := Vector2(c.x + (rx * REGION - mcx) * ppt, c.y + (ry * REGION - mcy) * ppt)
				ci.draw_texture_rect_region(reg[5], Rect2(p, Vector2(REGION, REGION) * ppt), FOG_SRC)

# --- Drawing ------------------------------------------------------------------------------

func _draw_terrain() -> void:
	regions.draw(_terrain, size, mcx, mcy, ppt)

func _draw_fogbg() -> void:
	draw_fog_backdrop(_fogbg, size, mcy, ppt)

func _draw_fog() -> void:
	regions.draw_fog(_fog, size, mcx, mcy, ppt)

## A building's map mark when zoomed in: its kind colour + its 16 px icon from the art atlas.
static func _draw_icon(o, kind: String, rect: Rect2, col: Color, a: float) -> void:
	o.draw_rect(rect, Color(col.darkened(0.35), a))
	var art = Art.get_set()
	var name: String = _ICON_NAMES.get(kind, "")
	if name == "":
		name = "icon/" + kind                 # once per kind (no string building per frame)
		_ICON_NAMES[kind] = name
	if not art.has(name):
		return
	var side := floorf(minf(rect.size.x, rect.size.y) / 16.0) * 16.0
	if side < 16.0:
		side = minf(rect.size.x, rect.size.y)
	var dst := Rect2(rect.get_center() - Vector2(side, side) * 0.5, Vector2(side, side)).abs()
	o.draw_texture_rect_region(art.atlas, Rect2(dst.position.round(), dst.size), Rect2(art.regions[name]), Color(1, 1, 1, a))

func _draw_overlay() -> void:
	if sim == null:                 # drawn before the first open (e.g. added visible by a tool)
		return
	var o := _overlay
	var c = sim.colony
	var r := float(Defs.COLONY_RADIUS)
	var hp0 := tile_pos_to_screen(c.home.x + 0.5 - r, c.home.y + 0.5 - r)
	o.draw_rect(Rect2(hp0, Vector2(2 * r, 2 * r) * ppt), Color(1, 1, 1, 0.25), false, 1.0)
	draw_marks(o, self, sim, selected_id)
	if power_overlay and "power" in c:
		var th := GameTheme.get_theme(GameTheme.scale_for(get_viewport_rect().size))
		PowerOverlay.draw(o, self, sim, size, th.default_font, GameTheme.scale_for(get_viewport_rect().size) * 9)
	if not ghost.is_empty():
		var d: Dictionary = Defs.bdef(ghost[0])
		var gp := tile_pos_to_screen(ghost[1].x, ghost[1].y)
		var gr := Rect2(gp, Vector2(d.size) * ppt)
		o.draw_rect(gr, Color(0.3, 1.0, 0.4, 0.35) if ghost[2] else Color(1.0, 0.25, 0.2, 0.4))
		o.draw_rect(gr, Color(0.3, 1.0, 0.4) if ghost[2] else Color(1.0, 0.3, 0.2), false, 1.0)

const DEP_ICON_PPT := 3.0
static var _ICON_NAMES := {}
## Hero mark: a diamond (unit points; drawn with a transform so nothing is allocated per frame).
const HERO_PTS := [Vector2(0, -1), Vector2(1, 0), Vector2(0, 1), Vector2(-1, 0), Vector2(0, -1)]
static var _hero_poly := PackedVector2Array(HERO_PTS.slice(0, 4))
static var _hero_line := PackedVector2Array(HERO_PTS)
const DEP_ICONS := ["", "icon/iron ore", "icon/coal"]     # by Defs.Deposit kind

## An ore icon (16 px, x2 from 8 px per tile) on every explored deposit's centre tile in view (the
## centre's vision cell explored); used-up deposits are drawn faded and grey.
static func draw_deposit_icons(o, v, regs) -> void:
	var art = Art.get_set()
	var ex = sim_explore(regs.sim)
	var side := 16.0 * maxf(1.0, floorf(float(v.ppt) / 8.0))
	var view := Rect2(Vector2(-side, -side), (o as Control).size + Vector2(side, side) * 2.0) if o is Control else Rect2(-1e9, -1e9, 2e9, 2e9)
	for id in regs.dep_marks:
		var m: Array = regs.dep_marks[id]
		var name: String = DEP_ICONS[clampi(int(m[1]), 0, 2)]
		if name == "" or not art.has(name):
			continue
		var p: Vector2 = v.tile_pos_to_screen(m[0].x, m[0].y)
		if not view.has_point(p):
			continue
		if ex != null and not ex.is_explored(floori(m[0].x), floori(m[0].y)):
			continue
		var used: bool = regs.spent.has(id)
		var dst := Rect2((p - Vector2(side, side) * 0.5).round(), Vector2(side, side))
		o.draw_texture_rect_region(art.atlas, dst, Rect2(art.regions[name]), Color(0.6, 0.6, 0.66, 0.6) if used else Color.WHITE)

static func sim_explore(s):
	return s.get(&"explore") if s != null else null

## The marks layer, shared with the minimap: campfire light circles, buildings (icons from 4 px per
## tile, else kind-coloured rects), colonist / creature dots and the hero. `v` is the view: it has
## `ppt` and `tile_pos_to_screen(tx, ty)` (MapView or Minimap). Draws onto `o` inside its _draw
## (`o` is untyped so tests can pass a recorder with the same draw_* methods).
## Fog: your own things (colonists, buildings, the hero) always show; creatures only inside live
## vision; ore deposits only where explored (draw_deposit_icons; the deposit tiles are under the fog).
static func draw_marks(o, v, sim, selected: int = 0) -> void:
	var c = sim.colony
	var ppt: float = v.ppt
	# Ore deposits (stage 3): the tiles are in the terrain; zoomed in, an ore icon on each centre.
	if ppt >= DEP_ICON_PPT and v.regions != null:
		draw_deposit_icons(o, v, v.regions)
	# Campfire light = where night creatures won't go.
	for b in c.buildings:
		if b.done and b.kind == "campfire":
			var fp: Vector2 = v.tile_pos_to_screen(b.x + 0.5, b.y + 0.5)
			o.draw_circle(fp, (Defs.LIGHT_RADIUS + 0.5) * ppt, Color(1.0, 0.6, 0.2, 0.16))
	for b in c.buildings:
		var rect := building_rect(v, b)
		var col: Color = KIND_COLORS.get(b.kind, Color.WHITE)
		if ppt >= 4.0:
			_draw_icon(o, b.kind, rect, col, 1.0 if b.done else 0.45)
		else:
			o.draw_rect(rect, col if b.done else Color(col, 0.45))
			o.draw_rect(rect, Color(0.08, 0.06, 0.05), false, 1.0)
		if not b.done:
			o.draw_rect(rect.grow(1), Color(1, 1, 1, 0.6), false, 1.0)
		if b.id == selected:
			o.draw_rect(rect.grow(2), Color(1, 0.95, 0.4), false, 2.0)
			var d: Dictionary = Defs.bdef(b.kind)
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
	var ex = sim_explore(sim)
	# Foreign things (creatures now; other civilizations' units, buildings and borders in later lanes)
	# show only where the player sees them now: check ex.is_live(tile) for every foreign mark.
	for cr in sim.creatures.list:
		if ex != null and not ex.is_live(cr.x / Defs.SUB, cr.y / Defs.SUB):
			continue
		var p: Vector2 = v.tile_pos_to_screen(cr.x / float(Defs.SUB), cr.y / float(Defs.SUB))
		if cr.k == Defs.Creature.STALKER:
			o.draw_circle(p, dot * 0.9 + 1.0, Color(0, 0, 0))
			o.draw_circle(p, dot * 0.9, Color(0.9, 0.15, 0.25))
		else:
			o.draw_circle(p, dot * 0.7, Color(0.85, 0.7, 0.45))
	# The hero: an orange diamond (grey when knocked out).
	var hp: Vector2 = v.tile_pos_to_screen(sim.hero_x / float(Defs.SUB), sim.hero_y / float(Defs.SUB))
	var hs := maxf(5.0, ppt * 1.2)
	o.draw_set_transform(hp, 0.0, Vector2(hs, hs))
	o.draw_colored_polygon(_hero_poly, Color(0.5, 0.5, 0.5) if sim.hero_down > 0 else Color(1.0, 0.55, 0.15))
	o.draw_polyline(_hero_line, Color(0.1, 0.06, 0.04), 1.5 / hs)
	o.draw_set_transform(Vector2.ZERO)
