extends Node2D
## World fog (lane world-fog): the map's fog of war over the main world view, at every zoom.
## Unexplored vision cells are covered by the map's parchment fog (map.gdshader mode 1, the same
## per-region RG8 fog images and fog runs as the map view and the minimap: MapView.Regions, shared);
## explored land, live or remembered, draws as before (the material's remembered wash is off).
##
## A child of main.world_root, after every world layer (z 1 + tree order: over the y-sorted world, the
## civ smoke and the couriers' x-ray copies), under the selection UI (z 2), the waypoint markers and the
## HUD (canvas layers 2+). The node's transform is set each frame so its local units are screen px: the
## shader's dither blocks sit on the screen's pixel grid, anchored to the world, like the map's.
##
## In multiplayer the cache follows main.me (Regions.me / MeView.explore): each player sees their own fog.
## View only: nothing here touches the sim.

const MapView = preload("res://game/map_view.gd")
const Explore = preload("res://sim/explore.gd")
const MeView = preload("res://game/me_view.gd")
const Defs = preload("res://sim/defs.gd")

const BUILD_BUDGET_USEC := 1000   # region blits per frame while neither the map nor the minimap drives the cache

var main
var regions                       # MapView.Regions (main.map_view.regions, shared with the minimap)
var mat: ShaderMaterial
var _last := PackedFloat32Array([NAN, NAN, NAN, NAN])
var _vs := Vector2.ZERO           # view size (screen px)
var _mcx := 0.0                   # view centre, unwrapped tiles
var _mcy := 0.0
var _ppt := 1.0                   # screen px per tile
var _sig := PackedFloat64Array()  # what the last _draw drew from
var rects := 0                    # rects issued by the last _draw (tests / bench)
var last_usec := 0                # update + draw cost of the last frame (bench)

const MARGIN := 64                # blocks painted past the view each side (a pan re-paints strips, not the view)
const SLACK := 6                  # tiles round a changed cell box its fog can reach: the shader's 4 LINEAR taps half a
                                  # cell from the block centre touch texels up to 1.5 cells away, so a cell's texel
                                  # reaches 1 cell (4 tiles) past its box; +2 tiles of float slack
const CLEAR_SHADER := "shader_type canvas_item;\nrender_mode blend_disabled;\nvoid fragment() { COLOR = vec4(0.0); }\n"
const BLIT_SHADER := "shader_type canvas_item;\nvoid fragment() { vec4 t = texture(TEXTURE, UV); COLOR = vec4(t.rgb, t.a * COLOR.a); }\n"
var legacy := false               # true: always draw straight from the region textures (the pre-cache path: A/B, tests)
var bakes := 0                    # cache paints so far (bench)
var _cache_on := false            # this frame's fog comes from the block cache (else the parent's _draw)
var _prev_ppt := -1.0
var _sv: SubViewport              # the cache: texel = global dither block mod its size
var _clr: Node2D                  # clears the rects about to be painted (blend off)
var _pnt: Array[Node2D] = []      # 4 painters: the quadrants of [A, A + 2 size) that land on the cache
var _pmat: ShaderMaterial         # the fog material, painter side (its own block0 / origin)
var _blit: Node2D                 # draws the cache on screen
var _key := []
var _cw := 0                      # cache size, blocks
var _ch := 0
var _px := 1.0
var _b0 := Vector2i.ZERO          # global block at the node's local (0, 0) (the screen's block0)
var _D := Vector2i.ZERO           # global block at the blit's local (0, 0)
var _B := Rect2i()                # blocks painted in the cache (global, x unwrapped)
var _A := Vector2i.ZERO           # paint anchor
var _pend: Array[Rect2i] = []
var _later: Array[Rect2i] = []     # off-screen pieces still to paint: a share each frame (spreads strips and built regions)
const PIECE := 64                  # blocks: pending rects split into pieces this big
const LATER_FRAMES := 4            # each frame paints 1/this of the off-screen pieces waiting
var _pieces := [[], [], [], []]
var _clr_rects: Array[Rect2i] = []
var _cover := {}                  # chunk key -> blit it (see _covers)
var _built := {}                  # region key -> the fog texture it was painted from (null: painted unbuilt)
var _last_cb := -1
var _want_plan := false
var _blit_dirty := false
var show_blit := true             # false: bake but don't blit (bench: the blit's fill vs the bakes')
var us_reg := 0                   # last frame's cost by part (bench): region upkeep when the fog drives it,
var us_plan := 0                  #   the plan (logs, rects), the painters' _draw, the blit's _draw
var us_paint := 0
var us_blit := 0
var bake_texels := 0              # cache texels painted so far (bench)
var blit_draws := 0               # blit re-issues so far (bench)

func setup(m) -> void:
	main = m
	regions = m.map_view.regions
	mat = MapView.make_fog_material()
	var f: Color = mat.get_shader_parameter(&"faded")
	f.a = 0.0                     # no remembered wash in the world: explored land looks as it always did
	mat.set_shader_parameter(&"faded", f)
	material = mat
	texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR   # smooth cell edges (as the map's fog)
	z_index = 1
	name = "WorldFog"
	process_priority = 1000       # _process after main and the minimap (they move the view and drain the explore)
	_pmat = MapView.make_fog_material()
	_pmat.set_shader_parameter(&"faded", f)
	_sv = SubViewport.new()
	_sv.name = "FogCache"
	_sv.transparent_bg = true
	_sv.disable_3d = true
	_sv.gui_disable_input = true
	_sv.size = Vector2i(2, 2)
	_sv.render_target_clear_mode = SubViewport.CLEAR_MODE_NEVER
	_sv.render_target_update_mode = SubViewport.UPDATE_DISABLED
	add_child(_sv)
	_clr = Node2D.new()
	var cm := ShaderMaterial.new()
	cm.shader = Shader.new()
	cm.shader.code = CLEAR_SHADER
	_clr.material = cm
	_clr.draw.connect(_clear_draw)
	_sv.add_child(_clr)
	for q in 4:
		var p := Node2D.new()
		p.material = _pmat
		p.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
		p.draw.connect(_paint.bind(q))
		_sv.add_child(p)
		_pnt.append(p)
	_blit = Node2D.new()
	_blit.name = "FogBlit"
	var bm := ShaderMaterial.new()
	bm.shader = Shader.new()
	bm.shader.code = BLIT_SHADER
	_blit.material = bm
	_blit.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_blit.visible = false
	_blit.draw.connect(_blit_draw)
	add_child(_blit)
	m.world_root.add_child(self)

## The explore state whose fog is drawn (MP: mine), or null (a sim without exploration: no fog).
func ex():
	var sim = main.sim if main != null else null
	if sim == null:
		return null
	var e = sim.get("explore")
	if e != null and MapView.is_mp(sim):
		e = MeView.explore(sim, main.me)
	return e

## True when the fog hides tile t (unexplored): hover and pick ignore what stands there.
func hides_tile(t: Vector2i) -> bool:
	var e = ex()
	return e != null and not e.is_explored(t.x, t.y)

## Per frame (main._process, world on): follow the camera, keep the region cache fed, then either draw from
## the block cache (most frames) or straight from the region textures (legacy, and frames zooming at 1 px blocks).
func update_view(cam_local: Vector2, ox: float, oy: float, zoom: float, view_size: Vector2) -> void:
	var t0 := Time.get_ticks_usec()
	position = cam_local - view_size * 0.5 / zoom
	scale = Vector2.ONE / zoom
	_vs = view_size
	_ppt = Defs.TILE_PX * zoom
	_mcx = (cam_local.x + ox) / Defs.TILE_PX
	_mcy = (cam_local.y + oy) / Defs.TILE_PX
	var mv = main.map_view
	var mm = main.minimap
	var fed: bool = (mv != null and mv.visible) or (mm != null and mm is CanvasItem and mm.is_visible_in_tree())
	us_reg = 0
	us_plan = 0
	us_paint = 0
	us_blit = 0
	if not fed:
		regions.update(_mcx, _mcy, BUILD_BUDGET_USEC)
		us_reg = Time.get_ticks_usec() - t0
	var px := maxf(1.0, roundf(2.0 * zoom))   # dither block: an art pixel at 1x, a screen px when zoomed out
	var e = regions.ex
	# zooming at 1 px blocks: a bake would cost a full view of fog plus the blit; drawing direct is cheaper
	var cache: bool = not legacy and e != null and not (px == 1.0 and _ppt != _prev_ppt)
	_prev_ppt = _ppt
	if cache != _cache_on:
		_cache_on = cache
		_sig = PackedFloat64Array()
		queue_redraw()                          # the parent's own draw: back on (direct) or empty (cache)
		_key = []
		if not cache:
			_blit.visible = false
			regions.fog_log = null
	if cache:
		_cache_view(px)
	else:
		MapView.set_fog_view(mat, _last, _vs, _mcx, _mcy, _ppt, px)
		var sig := PackedFloat64Array([_mcx, _mcy, _ppt, _vs.x, _vs.y, regions.fog_updates, regions.chunks_built,
			regions.regions.size(), e.version if e != null else -1.0, regions.pending.size()])
		if sig != _sig:
			_sig = sig
			queue_redraw()
	last_usec = Time.get_ticks_usec() - t0

func _draw() -> void:
	if _cache_on:
		return
	var t0 := Time.get_ticks_usec()
	rects = 0
	var e = regions.ex
	if e == null:
		return
	var R = MapView.Regions
	var c := _vs * 0.5
	var x0 := _mcx - c.x / _ppt
	var x1 := _mcx + c.x / _ppt
	var y0 := maxf(0.0, _mcy - c.y / _ppt)
	var y1 := minf(float(Defs.WORLD_H) - 0.001, _mcy + c.y / _ppt)
	var cs := Defs.CHUNK_SIZE * _ppt
	var cpc := float(Explore.CPC)
	for ry in range(floori(y0 / MapView.REGION), floori(y1 / MapView.REGION) + 1):
		for rx in range(floori(x0 / MapView.REGION), floori(x1 / MapView.REGION) + 1):
			var reg = regions.regions.get(Vector2i(posmod(rx, MapView.REGIONS_X), ry))
			var p := Vector2(c.x + (rx * MapView.REGION - _mcx) * _ppt, c.y + (ry * MapView.REGION - _mcy) * _ppt)
			if reg == null or reg[5] == null:
				_draw_unbuilt(e, posmod(rx, MapView.REGIONS_X), ry, p, cs)
				continue
			if reg[7] == null:
				reg[7] = R.fog_runs(reg[6])
			var runs: PackedInt32Array = reg[7]
			for i in range(0, runs.size(), 5):
				var k: int = runs[i]
				if k == MapView.FOG_REM:          # all explored within the filter's reach: nothing to cover
					continue
				var ax := p.x + runs[i + 1] * cs
				var ay := p.y + runs[i + 3] * cs
				var r := Rect2(ax, ay, p.x + runs[i + 2] * cs - ax, p.y + runs[i + 4] * cs - ay)
				if k == MapView.FOG_MIXED:
					draw_texture_rect_region(reg[5], r, Rect2(1.0 + runs[i + 1] * cpc, 1.0 + runs[i + 3] * cpc,
						(runs[i + 2] - runs[i + 1]) * cpc, (runs[i + 4] - runs[i + 3]) * cpc), Color.WHITE, false, false)
				else:
					draw_texture_rect(R.fog_flat(k), r, false)
				rects += 1
	last_usec += Time.get_ticks_usec() - t0

## A region the cache hasn't built yet (its first explored chunk still queued): deep fog over its
## chunks with no explored cell, one rect per row run. Chunks with explored cells stay clear until the
## region is built a frame or two later (never hide the land the player has seen).
func _draw_unbuilt(e, rxw: int, ry: int, p: Vector2, cs: float) -> void:
	var n: int = MapView.CHUNKS_PER_REGION
	var wc := Defs.WORLD_WIDTH_CHUNKS
	var deep: Texture2D = MapView.Regions.fog_flat(MapView.FOG_DEEP)
	for cy in n:
		var row := (ry * n + cy) * wc + rxw * n
		var x := 0
		while x < n:
			if e.chunk_bits(row + x)[0] != 0:
				x += 1
				continue
			var x1 := x + 1
			while x1 < n and e.chunk_bits(row + x1)[0] == 0:
				x1 += 1
			draw_texture_rect(deep, Rect2(p.x + x * cs, p.y + cy * cs, (x1 - x) * cs, cs), false)
			rects += 1
			x = x1

# --- Block cache (lane world-fog2) ---------------------------------------------------------------------------------
# The fog shader's output is a function of the dither block alone (its world position, the fog field there, the
# block's bayer cell): every screen px of a block shows the same colour. So the fog is painted once per block into
# a toroidal SubViewport (texel = global block index mod the cache size), with the same material params as the
# screen's (block0 / origin / ppt / px: the same ws per block), and each frame the covered chunks are blitted from
# it (NEAREST, a block per texel, the node's modulate alpha as the fade). Re-painted only where something changed:
# the view moved past the baked margin (strips), explored cells changed (regions.fog_log: their box plus the
# filter's reach), or a region was built (its rect). The zoom (ppt / px), the view size or a regions reset
# start the cache over.

## Follow the view in block units; start the cache over when the zoom, view size or explore state changed.
func _cache_view(px: float) -> void:
	_px = px
	var cw := int(ceil(_vs.x / px)) + 2 * MARGIN + 8
	var ch := int(ceil(_vs.y / px)) + 2 * MARGIN + 8
	var ox := _mcx - _vs.x * 0.5 / _ppt                  # as MapView.set_fog_view: the screen's block0
	var oy := _mcy - _vs.y * 0.5 / _ppt
	_b0 = Vector2i(int(roundf(ox * _ppt / px)), int(roundf(oy * _ppt / px)))
	var key := [regions.ex, regions.resets, _ppt, px, cw, ch]
	if key != _key:
		_key = key
		if cw != _cw or ch != _ch:
			_cw = cw
			_ch = ch
			_sv.size = Vector2i(cw, ch)
		for q in 4:
			var p: Node2D = _pnt[q]
			p.position = Vector2(-(q % 2) * cw, -(q / 2) * ch)
			p.scale = Vector2.ONE / px
		_B = Rect2i()
		_pend.clear()
		_later.clear()
		_cover.clear()
		_built.clear()
		_last_cb = regions.chunks_built
		regions.fog_log = {}
		_D = _b0
		_blit_dirty = true
	if absi(_b0.x - _D.x) > 8192 or absi(_b0.y - _D.y) > 8192:   # keep the blit's rect coordinates small
		_D = _b0
		_blit_dirty = true
	_blit.position = Vector2(_D - _b0) * px
	_blit.visible = show_blit
	_want_plan = true

func _process(_delta: float) -> void:
	if _want_plan:                # after main (update_view) and the minimap (its drain): this frame's changes
		_want_plan = false
		if _cache_on:
			_plan()

## What to re-paint this frame (view margin, changed cells, built regions), then paint it and re-blit.
func _plan() -> void:
	var t0 := Time.get_ticks_usec()
	var n := Rect2i(_b0 - Vector2i(2, 2), Vector2i(int(ceil(_vs.x / _px)) + 4, int(ceil(_vs.y / _px)) + 4))
	if not _B.has_area():
		_B = n
		_pend.append(n)
		_blit_dirty = true
	elif not _B.encloses(n.grow(MARGIN / 2)):
		var nb := n.grow(MARGIN)
		var ov := _B.intersection(nb)
		if ov.has_area():
			_pend.append_array(_minus(nb, ov))
		else:
			_pend.append(nb)
		_B = nb
		_blit_dirty = true
	var fl = regions.fog_log
	if fl != null and not fl.is_empty():
		_log_rects(fl)                          # sets _blit_dirty only if a blitted chunk's cover flipped
		fl.clear()
	if regions.chunks_built != _last_cb:
		_last_cb = regions.chunks_built
		_built_rects()
	if not _pend.is_empty() or not _later.is_empty():
		_sched(n)
		if not _pend.is_empty():
			_bake()
	if _blit_dirty:
		_blit_dirty = false
		_blit.queue_redraw()
	us_plan = Time.get_ticks_usec() - t0
	last_usec += us_plan

## Pending rects -> pieces: those on screen (n) paint now, the rest wait in _later; then the later pieces that
## came on screen and 1/LATER_FRAMES of the others join them.
func _sched(n: Rect2i) -> void:
	var now: Array[Rect2i] = []
	for r in _pend:
		if r.size.x <= PIECE and r.size.y <= PIECE:
			if r.intersects(n):
				now.append(r)
			else:
				_later.append(r)
			continue
		for y in range(r.position.y, r.end.y, PIECE):
			for x in range(r.position.x, r.end.x, PIECE):
				var t := Rect2i(x, y, mini(PIECE, r.end.x - x), mini(PIECE, r.end.y - y))
				if t.intersects(n):
					now.append(t)
				else:
					_later.append(t)
	_pend = now
	if _later.is_empty():
		return
	var rest: Array[Rect2i] = []
	for t in _later:
		if t.intersects(n):
			_pend.append(t)
		elif t.intersects(_B):
			rest.append(t)
	var k := ceili(rest.size() / float(LATER_FRAMES))
	for i in k:
		_pend.append(rest[i])
	_later = rest.slice(k)

## nb minus ov (ov inside nb) as up to 4 strips.
## Pieces painted the same frame -> fewer, bigger rects (fewer draw calls): joins side-by-side pieces of one row
## (same y and height, touching), then stacked runs (same x and width, touching). Same texels painted.
static func _coalesce(rs: Array[Rect2i]) -> Array[Rect2i]:
	if rs.size() < 2:
		return rs
	var a := rs.duplicate()
	a.sort_custom(func(p: Rect2i, q: Rect2i) -> bool:
		if p.position.y != q.position.y: return p.position.y < q.position.y
		if p.size.y != q.size.y: return p.size.y < q.size.y
		return p.position.x < q.position.x)
	var h: Array[Rect2i] = []
	for r: Rect2i in a:
		if not h.is_empty():
			var l: Rect2i = h[h.size() - 1]
			if l.position.y == r.position.y and l.size.y == r.size.y and l.end.x == r.position.x:
				h[h.size() - 1] = Rect2i(l.position, Vector2i(r.end.x - l.position.x, l.size.y))
				continue
		h.append(r)
	h.sort_custom(func(p: Rect2i, q: Rect2i) -> bool:
		if p.position.x != q.position.x: return p.position.x < q.position.x
		if p.size.x != q.size.x: return p.size.x < q.size.x
		return p.position.y < q.position.y)
	var v: Array[Rect2i] = []
	for r: Rect2i in h:
		if not v.is_empty():
			var l: Rect2i = v[v.size() - 1]
			if l.position.x == r.position.x and l.size.x == r.size.x and l.end.y == r.position.y:
				v[v.size() - 1] = Rect2i(l.position, Vector2i(l.size.x, r.end.y - l.position.y))
				continue
		v.append(r)
	return v

static func _minus(nb: Rect2i, ov: Rect2i) -> Array[Rect2i]:
	var out: Array[Rect2i] = []
	if ov.position.y > nb.position.y:
		out.append(Rect2i(nb.position.x, nb.position.y, nb.size.x, ov.position.y - nb.position.y))
	if nb.end.y > ov.end.y:
		out.append(Rect2i(nb.position.x, ov.end.y, nb.size.x, nb.end.y - ov.end.y))
	if ov.position.x > nb.position.x:
		out.append(Rect2i(nb.position.x, ov.position.y, ov.position.x - nb.position.x, ov.size.y))
	if nb.end.x > ov.end.x:
		out.append(Rect2i(ov.end.x, ov.position.y, nb.end.x - ov.end.x, ov.size.y))
	return out

## Tiles [x0, x1) x [y0, y1) (x unwrapped) -> the blocks touching them, one block of slack each side.
func _tile_blocks(x0: float, y0: float, x1: float, y1: float) -> Rect2i:
	var k := _ppt / _px
	var bx := floori(x0 * k) - 1
	var by := floori(y0 * k) - 1
	return Rect2i(bx, by, ceili(x1 * k) + 1 - bx, ceili(y1 * k) + 1 - by)

## The east-west shift (tiles, whole worlds) putting tile x on the copy nearest the cache.
func _near_shift(x: float) -> float:
	var bc := (_B.position.x + _B.size.x * 0.5) * _px / _ppt
	return roundf((bc - x) / Defs.WORLD_W) * Defs.WORLD_W

## Changed explored cells -> their box plus the filter's reach (SLACK) to re-paint; their chunk and its
## neighbours re-check whether they are covered.
func _log_rects(fl: Dictionary) -> void:
	var wc := Defs.WORLD_WIDTH_CHUNKS
	var cpc := Explore.CPC
	var cell := float(Explore.CELL)
	var rm: PackedInt64Array = MapView.Regions._reach_masks()
	var chk := {}
	for ck in fl:
		var m: int = fl[ck]
		var cx: int = ck % wc
		var cy: int = ck / wc
		var x0 := 0
		var x1 := cpc
		var y0 := 0
		var y1 := cpc
		if m != -1:
			x0 = cpc
			x1 = 0
			y0 = cpc
			y1 = 0
			for row in cpc:
				var rb := (m >> (row * cpc)) & 0xFF
				if rb == 0:
					continue
				y0 = mini(y0, row)
				y1 = row + 1
				for b in cpc:
					if rb & (1 << b):
						x0 = mini(x0, b)
						x1 = maxi(x1, b + 1)
		var tx := float(cx * Defs.CHUNK_SIZE)
		var ty := float(cy * Defs.CHUNK_SIZE)
		var sh := _near_shift(tx + Defs.CHUNK_SIZE * 0.5)
		var box := _tile_blocks(tx + sh + x0 * cell - SLACK, ty + y0 * cell - SLACK,
			tx + sh + x1 * cell + SLACK, ty + y1 * cell + SLACK).intersection(_B)
		if box.has_area():
			_pend.append(box)
		# the chunks whose reach holds a changed cell (m: -1 = all of them), once each
		for dy in range(-1, 2):
			for dx in range(-1, 2):
				if (m & rm[(1 - dy) * 3 + 1 - dx]) != 0:
					chk[(cy + dy) * wc + posmod(cx + dx, wc)] = true
	# the cache texture already holds the new fog; the blit's rects only change where a chunk's cover flips
	for k: int in chk:
		var old = _cover.get(k)
		if old == null:
			continue
		_cover.erase(k)
		if not _blit_dirty and _covers(k % wc, k / wc) != old:
			_blit_dirty = true

## Regions in the cache whose texture appeared since they were painted (painted as unbuilt): re-paint them.
func _built_rects() -> void:
	var R := MapView.REGION
	var n := MapView.CHUNKS_PER_REGION
	var wc := Defs.WORLD_WIDTH_CHUNKS
	var k := _px / _ppt
	var rx0 := floori(_B.position.x * k / R)
	var rx1 := floori(_B.end.x * k / R)
	var ry0 := maxi(0, floori(_B.position.y * k / R))
	var ry1 := mini(Defs.WORLD_H / R - 1, floori(_B.end.y * k / R))
	for ry in range(ry0, ry1 + 1):
		for rx in range(rx0, rx1 + 1):
			var rkw := Vector2i(posmod(rx, MapView.REGIONS_X), ry)
			if not _built.has(rkw):
				continue
			var reg = regions.regions.get(rkw)
			var cur = reg[5] if reg != null else null
			if _built[rkw] == cur:
				continue
			var r := _tile_blocks(rx * R, ry * R, (rx + 1) * R, (ry + 1) * R).intersection(_B)
			if r.has_area():
				_pend.append(r)
			for cy in n:
				for cx in n:
					_cover.erase((ry * n + cy) * wc + rkw.x * n + cx)
			_blit_dirty = true

## Split the pending rects into the 4 painters' quadrants of the cache (anchor A: a multiple of its size, the
## cache rect B always inside [A, A + 2 size)), clear them, paint them (render once).
func _bake() -> void:
	var a := Vector2i(_B.position.x - posmod(_B.position.x, _cw), _B.position.y - posmod(_B.position.y, _ch))
	_A = a
	_clr_rects.clear()
	for q in 4:
		(_pieces[q] as Array).clear()
	for r: Rect2i in _coalesce(_pend):
		var p := r.intersection(_B)
		if not p.has_area():
			continue
		for q in 4:
			var o := Vector2i((q % 2) * _cw, (q / 2) * _ch)
			var qr := Rect2i(a + o, Vector2i(_cw, _ch)).intersection(p)
			if qr.has_area():
				_pieces[q].append(qr)
				_clr_rects.append(Rect2i(qr.position - a - o, qr.size))
				bake_texels += qr.get_area()
	_pend.clear()
	if _clr_rects.is_empty():
		return
	_pmat.set_shader_parameter(&"block0", Vector2(a))
	_pmat.set_shader_parameter(&"origin", Vector2(a.x * _px / _ppt, a.y * _px / _ppt))
	_pmat.set_shader_parameter(&"ppt", _ppt)
	_pmat.set_shader_parameter(&"px", _px)
	_sv.render_target_update_mode = SubViewport.UPDATE_ONCE
	_clr.queue_redraw()
	for p: Node2D in _pnt:
		p.queue_redraw()
	bakes += 1

func _clear_draw() -> void:
	for r in _clr_rects:
		_clr.draw_rect(Rect2(r), Color.WHITE)

## Painter q: its pieces from the region fog textures (unbuilt regions: flat deep fog over their unexplored
## chunks), in painter units = screen px from the anchor block A (the painter's scale 1/px maps a block to a texel).
func _paint(q: int) -> void:
	var t0 := Time.get_ticks_usec()
	var e = regions.ex
	if e == null:
		return
	var p: Node2D = _pnt[q]
	var R := MapView.REGION
	var n := MapView.CHUNKS_PER_REGION
	var wc := Defs.WORLD_WIDTH_CHUNKS
	var rs := R * _ppt
	var cs := Defs.CHUNK_SIZE * _ppt
	var tpu := 1.0 / (Explore.CELL * _ppt)       # fog texels per painter unit
	var ax := _A.x * _px
	var ay := _A.y * _px
	var k := _px / _ppt
	var deep: Texture2D = MapView.Regions.fog_flat(MapView.FOG_DEEP)
	for pc: Rect2i in _pieces[q]:
		var l := Rect2((pc.position.x - _A.x) * _px, (pc.position.y - _A.y) * _px, pc.size.x * _px, pc.size.y * _px)
		var ty0 := maxf(0.0, pc.position.y * k)
		var ty1 := minf(float(Defs.WORLD_H) - 0.001, pc.end.y * k)
		if ty1 <= ty0:
			continue
		for ry in range(floori(ty0 / R), floori(ty1 / R) + 1):
			for rx in range(floori(pc.position.x * k / R), floori(pc.end.x * k / R) + 1):
				var rr := Rect2(rx * rs - ax, ry * rs - ay, rs, rs)
				var d := rr.intersection(l)
				if not d.has_area():
					continue
				var rkw := Vector2i(posmod(rx, MapView.REGIONS_X), ry)
				var reg = regions.regions.get(rkw)
				if reg != null and reg[5] != null:
					_built[rkw] = reg[5]
					p.draw_texture_rect_region(reg[5], d, Rect2(1.0 + (d.position.x - rr.position.x) * tpu,
						1.0 + (d.position.y - rr.position.y) * tpu, d.size.x * tpu, d.size.y * tpu), Color.WHITE, false, false)
					continue
				_built[rkw] = null
				var lx0 := clampi(floori((d.position.x - rr.position.x) / cs), 0, n - 1)    # the chunks under d
				var lx1 := clampi(ceili((d.end.x - rr.position.x) / cs), lx0 + 1, n)
				var ly0 := clampi(floori((d.position.y - rr.position.y) / cs), 0, n - 1)
				var ly1 := clampi(ceili((d.end.y - rr.position.y) / cs), ly0 + 1, n)
				for cy in range(ly0, ly1):
					var row := (ry * n + cy) * wc + rkw.x * n
					var x := lx0
					while x < lx1:
						if e.chunk_bits(row + x)[0] != 0:
							x += 1
							continue
						var x1 := x + 1
						while x1 < lx1 and e.chunk_bits(row + x1)[0] == 0:
							x1 += 1
						var cr := Rect2(rr.position.x + x * cs, rr.position.y + cy * cs, (x1 - x) * cs, cs).intersection(d)
						if cr.has_area():
							p.draw_texture_rect(deep, cr, false)
						x = x1
	var u := Time.get_ticks_usec() - t0
	us_paint += u
	last_usec += u

## Whether chunk (x unwrapped, y) needs the fog blitted: an unbuilt region, or a cell within the filter's reach
## unexplored (the direct draw's DEEP / MIXED runs minus the all-explored MIXED ones, which draw nothing).
func _covers(x: int, cy: int) -> bool:
	var wc := Defs.WORLD_WIDTH_CHUNKS
	var n := MapView.CHUNKS_PER_REGION
	var cxw := posmod(x, wc)
	var ck := cy * wc + cxw
	var c = _cover.get(ck)
	if c != null:
		return c
	var v := true
	var reg = regions.regions.get(Vector2i(cxw / n, cy / n))
	if reg != null and reg[5] != null:
		v = false
		var g: PackedInt64Array = reg[6]
		var rm: PackedInt64Array = MapView.Regions._reach_masks()
		var lx := cxw % n
		var ly := cy % n
		for dy in 3:
			var row := (ly + dy) * MapView.FOG_ST_W + lx
			for dx in 3:
				var m: int = rm[dy * 3 + dx]
				if (g[2 * (row + dx)] & m) != m:
					v = true
	_cover[ck] = v
	return v

## The covered chunk runs of chunk row cy as block intervals [x0, x1) inside the cache rect (Vector2i).
func _row_iv(cy: int, cx0: int, cx1: int, cpb: float) -> Array:
	var out := []
	if cy < 0 or cy >= Defs.WORLD_H / Defs.CHUNK_SIZE:
		return out
	var x := cx0
	while x <= cx1:
		if not _covers(x, cy):
			x += 1
			continue
		var x1 := x + 1
		while x1 <= cx1 and _covers(x1, cy):
			x1 += 1
		var a := maxi(floori(x * cpb), _B.position.x)
		var b := mini(ceili(x1 * cpb), _B.end.x)
		if b > a:
			out.append(Vector2i(a, b))
		x = x1
	return out

static func _union(a: Array, b: Array) -> Array:
	var all := a + b
	all.sort_custom(func(u: Vector2i, v: Vector2i) -> bool: return u.x < v.x)
	var out := []
	for iv: Vector2i in all:
		if not out.is_empty() and iv.x <= out[-1].y:
			out[-1] = Vector2i(out[-1].x, maxi(out[-1].y, iv.y))
		else:
			out.append(iv)
	return out

## Each frame's fog: the cache's texels over the covered chunks, a block per texel. Blocks are drawn once each
## (the fade is an alpha): a block row straddling two chunk rows draws the union of both rows' runs.
func _blit_draw() -> void:
	var t0 := Time.get_ticks_usec()
	rects = 0
	if not _B.has_area() or regions.ex == null:
		return
	var tex := _sv.get_texture()
	var cpb := Defs.CHUNK_SIZE * _ppt / _px      # blocks per chunk
	var cx0 := floori(_B.position.x / cpb)
	var cx1 := ceili(_B.end.x / cpb) - 1
	var cy0 := maxi(0, floori(_B.position.y / cpb))
	var cy1 := mini(Defs.WORLD_H / Defs.CHUNK_SIZE - 1, ceili(_B.end.y / cpb) - 1)
	if cy1 < cy0:
		return
	var prev := _row_iv(cy0 - 1, cx0, cx1, cpb)
	for cy in range(cy0, cy1 + 1):
		var cur := _row_iv(cy, cx0, cx1, cpb)
		var b := cy * cpb
		if b != floorf(b):
			_blit_band(tex, floori(b), floori(b) + 1, _union(prev, cur))
		_blit_band(tex, ceili(b), floori((cy + 1) * cpb), cur)
		prev = cur
	var be := (cy1 + 1) * cpb
	if be != floorf(be):
		_blit_band(tex, floori(be), floori(be) + 1, _union(prev, _row_iv(cy1 + 1, cx0, cx1, cpb)))
	blit_draws += 1
	us_blit = Time.get_ticks_usec() - t0
	last_usec += us_blit

## Block rows [y0, y1) x the intervals, clipped to the cache rect, split where the cache wraps.
func _blit_band(tex: Texture2D, y0: int, y1: int, ivs: Array) -> void:
	y0 = maxi(y0, _B.position.y)
	y1 = mini(y1, _B.end.y)
	if y1 <= y0 or ivs.is_empty():
		return
	for iv: Vector2i in ivs:
		var y := y0
		while y < y1:
			var ty := posmod(y, _ch)
			var ye := mini(y1, y - ty + _ch)
			var x := iv.x
			while x < iv.y:
				var tx := posmod(x, _cw)
				var xe := mini(iv.y, x - tx + _cw)
				_blit.draw_texture_rect_region(tex, Rect2((x - _D.x) * _px, (y - _D.y) * _px, (xe - x) * _px,
					(ye - y) * _px), Rect2(tx, ty, xe - x, ye - y))
				rects += 1
				x = xe
			y = ye

## Whether the drawn fog covers tile t (unwrapped ok): deep fog, or the unexplored side of a mixed
## run (the region's fog texel). For tests; mirrors _draw.
func covers_tile(t: Vector2i) -> bool:
	var e = regions.ex
	if e == null or t.y < 0 or t.y >= Defs.WORLD_H:
		return false
	var wx := posmod(t.x, Defs.WORLD_W)
	var reg = regions.regions.get(Vector2i(wx / MapView.REGION, t.y / MapView.REGION))
	var ck := (t.y / Defs.CHUNK_SIZE) * Defs.WORLD_WIDTH_CHUNKS + wx / Defs.CHUNK_SIZE
	if reg == null or reg[5] == null:
		return e.chunk_bits(ck)[0] == 0
	var lx := (wx % MapView.REGION) / Defs.CHUNK_SIZE
	var ly := (t.y % MapView.REGION) / Defs.CHUNK_SIZE
	var k := MapView.Regions.chunk_kind(reg[6], lx, ly)
	if k == MapView.FOG_DEEP:
		return true
	if k == MapView.FOG_MIXED:
		return regions.fog_texel(t.x, t.y) == 0
	return false

# --- Free camera bounds (lane world-fog: Build mode and command mode can't pan past what I have explored) ---------

var _box_ex = null
var _box_ver := -1
var _box := PackedFloat64Array()

## My explored land's bounding box, world px [x0, x1, y0, y1] (x unwrapped: x0 in [0, world), x1 > x0, a span of
## the whole world = explored all round), or empty (no explore / nothing explored). Cached by explore version.
func explored_box_px() -> PackedFloat64Array:
	var e = ex()
	if e == null:
		return PackedFloat64Array()
	if e != _box_ex or e.version != _box_ver:
		_box_ex = e
		_box_ver = e.version
		_box = explored_box(e)
	return _box

## The explored cells' bounding box (see explored_box_px). East-west: the box skips the widest run of chunk
## columns with nothing explored (the world wraps), then is trimmed to the outermost explored cell columns.
static func explored_box(e) -> PackedFloat64Array:
	var wc := Defs.WORLD_WIDTH_CHUNKS
	var cpc := Explore.CPC
	var colmin := PackedInt32Array()
	colmin.resize(wc)
	colmin.fill(cpc)
	var colmax := PackedInt32Array()
	colmax.resize(wc)
	colmax.fill(-1)
	var y0 := 1 << 30
	var y1 := -1
	for ck in e.masks:
		var m: int = e.chunk_bits(ck)[0]
		if m == 0:
			continue
		var cols := 0
		var rmin := -1
		var rmax := -1
		for r in cpc:
			var rb := (m >> (r * cpc)) & 0xFF
			if rb != 0:
				cols |= rb
				if rmin < 0:
					rmin = r
				rmax = r
		var kx: int = ck % wc
		var ky: int = ck / wc
		y0 = mini(y0, ky * cpc + rmin)
		y1 = maxi(y1, ky * cpc + rmax)
		var lo := 0
		while (cols & (1 << lo)) == 0:
			lo += 1
		var hi := cpc - 1
		while (cols & (1 << hi)) == 0:
			hi -= 1
		colmin[kx] = mini(colmin[kx], lo)
		colmax[kx] = maxi(colmax[kx], hi)
	if y1 < 0:
		return PackedFloat64Array()
	var best_len := 0
	var best_end := -1
	var run := 0
	for i in 2 * wc:
		if colmax[i % wc] < 0:
			run += 1
			if run > best_len and run < wc:
				best_len = run
				best_end = i
		else:
			run = 0
	var cpx := float(Explore.CELL * Defs.TILE_PX)
	var x0 := 0.0
	var x1 := float(Explore.CELLS_W)
	if best_len > 0:
		var first := (best_end + 1) % wc
		var last := posmod(best_end - best_len, wc)
		x0 = first * cpc + colmin[first]
		x1 = (last if last >= first else last + wc) * cpc + colmax[last] + 1
	return PackedFloat64Array([x0 * cpx, x1 * cpx, y0 * cpx, (y1 + 1) * cpx])

## Soft clamp of a free camera centre (x, y) (unwrapped world px, 64-bit: a Vector2 round trip would move it) to
## my explored box + half the view at `zoom` each side, never past the world's rows. (px, py) = the centre before
## this frame's move: a centre already outside (zoomed in at the edge, the box's margin shrank) may move back in but
## never further out, so nothing ever snaps back. Returns [x, y]; an axis not clamped comes back unchanged (==).
func clamp_center(x: float, y: float, px: float, py: float, view_size: Vector2, zoom: float) -> PackedFloat64Array:
	var hi_y := float(Defs.WORLD_H * Defs.TILE_PX)
	var b := explored_box_px()
	if b.size() == 4:
		var mx := view_size.x * 0.5 / zoom
		var my := view_size.y * 0.5 / zoom
		var wpx := float(Defs.WORLD_W * Defs.TILE_PX)
		if b[1] - b[0] < wpx:
			var shift := roundf((px - (b[0] + b[1]) * 0.5) / wpx) * wpx   # the box's copy nearest the camera
			x = clampf(x, minf(b[0] + shift - mx, px), maxf(b[1] + shift + mx, px))
		y = clampf(y, minf(maxf(0.0, b[2] - my), py), maxf(minf(hi_y, b[3] + my), py))
	return PackedFloat64Array([x, clampf(y, 0.0, hi_y)])
