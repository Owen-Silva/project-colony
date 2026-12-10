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

## Per frame (main._process, world on): follow the camera, keep the region cache fed, redraw on change.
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
	if not fed:
		regions.update(_mcx, _mcy, BUILD_BUDGET_USEC)
	var px := maxf(1.0, roundf(2.0 * zoom))   # dither block: an art pixel at 1x, a screen px when zoomed out
	MapView.set_fog_view(mat, _last, _vs, _mcx, _mcy, _ppt, px)
	var e = regions.ex
	var sig := PackedFloat64Array([_mcx, _mcy, _ppt, _vs.x, _vs.y, regions.fog_updates, regions.chunks_built,
		regions.regions.size(), e.version if e != null else -1.0, regions.pending.size()])
	if sig != _sig:
		_sig = sig
		queue_redraw()
	last_usec = Time.get_ticks_usec() - t0

func _draw() -> void:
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
