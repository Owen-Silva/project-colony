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
		regions.clear()
		built.clear()
		pending.clear()
		queued.clear()
		explored_seen = -1
		spent.clear()
		dep_marks.clear()

	## Queue newly explored / edited chunks (nearest tile (cx, cy) first) and blit some of them
	## within budget_usec (at least one chunk).
	func update(cx: float, cy: float, budget_usec: int) -> void:
		if sim == null:
			return
		_queue_new_chunks(cx, cy)
		_queue_spent()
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
				var di := Image.create_empty(REGION, REGION, false, Image.FORMAT_R8)
				di.fill(Color(DEP_NONE / 255.0, 0, 0))
				reg = [ri, null, di, null]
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
			else:
				(reg[1] as ImageTexture).update(reg[0])
				(reg[3] as ImageTexture).update(reg[2])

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
				ci.draw_texture_rect(reg[3], Rect2(p, Vector2(REGION, REGION) * ppt), false)   # ore deposits

# --- Drawing ------------------------------------------------------------------------------

func _draw_terrain() -> void:
	regions.draw(_terrain, size, mcx, mcy, ppt)

## A building's map mark when zoomed in: its kind colour + its 16 px icon from the art atlas.
static func _draw_icon(o: CanvasItem, kind: String, rect: Rect2, col: Color, a: float) -> void:
	o.draw_rect(rect, Color(col.darkened(0.35), a))
	var art = Art.get_set()
	var name := "icon/" + kind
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
const DEP_ICONS := ["", "icon/iron ore", "icon/coal"]     # by Defs.Deposit kind

## An ore icon (16 px, x2 from 8 px per tile) on every explored deposit's centre tile in view;
## used-up deposits are drawn faded and grey.
static func draw_deposit_icons(o: CanvasItem, v, regs) -> void:
	var art = Art.get_set()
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
		var used: bool = regs.spent.has(id)
		var dst := Rect2((p - Vector2(side, side) * 0.5).round(), Vector2(side, side))
		o.draw_texture_rect_region(art.atlas, dst, Rect2(art.regions[name]), Color(0.6, 0.6, 0.66, 0.6) if used else Color.WHITE)

## The marks layer, shared with the minimap: campfire light circles, buildings (icons from 4 px per
## tile, else kind-coloured rects), colonist / creature dots and the hero. `v` is the view: it has
## `ppt` and `tile_pos_to_screen(tx, ty)` (MapView or Minimap). Draws onto `o` inside its _draw.
static func draw_marks(o: CanvasItem, v, sim, selected: int = 0) -> void:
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
