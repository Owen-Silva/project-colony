extends RefCounted
## Lane v021-farzoom: the far-view cache (chunk_renderer.gd FarTile). Below 1x the terrain draws through world-aligned
## tiles that render once and refresh on a zoom change / terrain edit (moving water a few tiles per frame); 1x and up
## take the old path (direct at 1x, the art-resolution buffer from 1.5x).

const Defs = preload("res://sim/defs.gd")
const World = preload("res://sim/world.gd")
const ChunkRenderer = preload("res://game/chunk_renderer.gd")

static func _make(t):
	var holder := Node2D.new()
	t.root.add_child(holder)
	var r = ChunkRenderer.new()
	holder.add_child(r)
	r.setup(World.new(5))
	return r

static func _view(r, z: float) -> void:
	var c := Vector2(10.5, 6.5) * ChunkRenderer.CHUNK_PX
	for i in 40:                                   # build every chunk of the view (budgeted per call)
		r.update_view(c.x, c.y, Vector2(1280, 720) / z)
		r.drain_async()

## 1x and up: no far tiles, the canvas item draws where it always did; below 1x the tiles sit right above it.
func scene_test_farzoom_old_path_at_1x_and_up(t) -> void:
	var r = _make(t)
	r.set_zoom(1.0)
	_view(r, 1.0)
	t.check(not r.far and r._ftiles.is_empty() and r.far_renders == 0, "1x: far cache used")
	r.set_zoom(2.0)
	_view(r, 2.0)
	t.check(r.offscreen and not r.far and r._ftiles.is_empty(), "2x: not the art buffer path")
	r.set_zoom(0.5)
	_view(r, 0.5)
	t.check(r.far and not r.offscreen and r._ftiles.size() > 0, "0.5x: no far tiles")
	t.check(r._fhold.get_parent() == r.get_parent() and r._fhold.get_index() == r.get_index() + 1, "far tiles must draw right above the terrain node")
	r.set_zoom(1.0)
	_view(r, 1.0)
	t.check(not r.far and not r._fhold.visible and r._ftiles.is_empty(), "back at 1x: far tiles still shown")
	r.farcache_on = false
	r.set_zoom(0.25)
	_view(r, 0.25)
	t.check(not r.far and r._ftiles.is_empty(), "farcache_on=false: far cache used at 0.25x")
	r.get_parent().queue_free()

## A zoom change drops every tile and the next update renders the view afresh at the new scale.
func scene_test_farzoom_refresh_on_zoom_change(t) -> void:
	var r = _make(t)
	r.set_zoom(0.5)
	_view(r, 0.5)
	var n0: int = r.far_renders
	var tiles0: int = r._ftiles.size()
	t.check(n0 >= tiles0 and tiles0 >= 15, "0.5x: %d renders for %d tiles" % [n0, tiles0])
	var d0: int = r.far_drops
	r.set_zoom(0.25)
	t.check(r.far_drops == d0 + 1 and r._ftiles.is_empty(), "zoom change kept stale tiles")
	r.update_view(10.5 * ChunkRenderer.CHUNK_PX, 6.5 * ChunkRenderer.CHUNK_PX, Vector2(1280, 720) / 0.25)
	t.check(r.far_renders > n0 and r._ftiles.size() > 0, "0.25x: no fresh renders after the zoom change")
	var ok := true
	for k in r._ftiles:
		var ft = r._ftiles[k]
		ok = ok and ft.spr.scale.is_equal_approx(Vector2(4, 4)) and ft.vp.canvas_transform.get_scale().is_equal_approx(Vector2(0.25, 0.25))
	t.check(ok, "0.25x tiles not at 1/zoom scale")
	r.get_parent().queue_free()

## A terrain edit (the sim marks the chunk dirty) re-renders the tiles over it, and only those.
func scene_test_farzoom_refresh_on_terrain_edit(t) -> void:
	var r = _make(t)
	r.set_zoom(0.5)
	_view(r, 0.5)
	var k := Vector2i(11, 6)                       # view x 9472..12032 world px: chunks 9..11 on screen
	t.check(r._live.has(k), "chunk %s not built" % k)
	var tw: float = ChunkRenderer.FAR_TILE / 0.5
	var hit := Vector2i(floori((k.x * ChunkRenderer.CHUNK_PX + 100) / tw), floori((k.y * ChunkRenderer.CHUNK_PX + 100) / tw))
	var far_t := Vector2i(hit.x - 4, hit.y)            # 4 tiles = 2 chunks left (chunk 9): not a neighbour
	t.check(r._ftiles.has(hit) and r._ftiles.has(far_t), "tiles %s / %s missing" % [hit, far_t])
	t.check(not r._ftiles[hit].dirty and not r._ftiles[far_t].dirty, "tiles still dirty before the edit")
	var x: int = k.x * Defs.CHUNK_SIZE + 3
	var y: int = k.y * Defs.CHUNK_SIZE + 3
	var w = r.world
	w.set_tile(x, y, 1 if w.tile(x, y) != 1 else 2)
	r.refresh_dirty()
	t.check(r._ftiles[hit].dirty, "edited chunk's tile not marked for a refresh")
	t.check(not r._ftiles[far_t].dirty, "a tile two chunks away was marked too")
	var n0: int = r.far_renders
	r.update_view(10.5 * ChunkRenderer.CHUNK_PX, 6.5 * ChunkRenderer.CHUNK_PX, Vector2(1280, 720) / 0.5)
	t.check(not r._ftiles[hit].dirty and r.far_renders > n0, "edited tile not re-rendered")
	r.get_parent().queue_free()

## No frozen water: any tile whose 3x3 block mixes land and water (the foam band) or shelf and deep water (the
## drop's sway) lies in a motion cell that refreshes; cells with neither are still pictures. 128 px tiles at 0.25x.
func scene_test_farzoom_motion_cells_cover_moving_water(t) -> void:
	var r = _make(t)
	r.set_zoom(0.25)
	_view(r, 0.25)
	t.check(r.far_tile_px() == 128 and not r._ftiles.is_empty(), "0.25x: not 128 px tiles")
	r._far_kinds()
	var per: int = Defs.CHUNK_SIZE / ChunkRenderer.FAR_CELL
	var n := Defs.CHUNK_SIZE
	var m: int = ChunkRenderer.MAP
	var bad := 0
	var mixed := 0
	var still := 0
	for k in r._live:
		var bits: int = r._chunk_motion(k)
		if r._fkind.is_empty():
			bad += 0 if bits == (1 << (per * per)) - 1 else 1
			continue
		var ids: PackedByteArray = r.id_map(k)
		for ty in n:
			for tx in n:
				var seen := 0
				for dy in 3:
					for dx in 3:
						seen |= 1 << r._fkind[ids[(ty + dy) * m + tx + dx]]
				if ((seen & 1) != 0 and (seen & 6) != 0) or (seen & 6) == 6:
					mixed += 1
					if ((bits >> (tx / ChunkRenderer.FAR_CELL + per * (ty / ChunkRenderer.FAR_CELL))) & 1) == 0:
						bad += 1
		for c in per * per:
			still += 1 - ((bits >> c) & 1)
	t.check(bad == 0, "%d moving tiles in still cells (%d mixed)" % [bad, mixed])
	print("  farzoom motion: %d live chunks, %d mixed tiles, %d still cells, water table %s" % [r._live.size(), mixed, still, not r._fkind.is_empty()])
	r.get_parent().queue_free()
