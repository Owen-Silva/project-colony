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

## One frame of a camera glide: the zoom step, then the view. [tiles drawn, screen points with no tile under them].
static func _glide_frame(r, z: float, goal: float, size := Vector2(1280, 720)) -> Array:
	var n0: int = r.far_renders
	r.set_zoom(z, goal)
	var c := Vector2(10.5, 6.5) * ChunkRenderer.CHUNK_PX
	var view := size / z
	r.update_view(c.x, c.y, view)
	var holes := 0
	if r.far:
		var all: Array = (r._fback + r._ftiles.values()).filter(func(ft): return ft.last >= 0).map(func(ft):
			return Rect2(ft.spr.position + Vector2(r.origin_x, r.origin_y), ft.spr.scale * ft.px))   # where it is drawn
		for y in 19:
			for x in 33:
				var p := c - view * 0.5 + view * Vector2(x + 0.5, y + 0.5) / Vector2(33, 19)
				holes += int(not all.any(func(q): return q.has_point(p)))
	return [r.far_renders - n0, holes]

static func _tiles_exact(r, z: float) -> bool:
	return r._fback.is_empty() and r._fhold.texture_filter == CanvasItem.TEXTURE_FILTER_NEAREST and r._ftiles.values().all(func(ft):
		return ft.last >= 0 and not ft.dirty and ft.spr.scale == Vector2.ONE / z and ft.vp.canvas_transform.get_scale().is_equal_approx(Vector2(z, z)) and ft.vp.size.x == r.far_tile_px())

## Lane build-smooth: opening Build glides 2x -> 0.5x in ~18 frames. The far tiles are drawn once, for 0.5x, as they come
## into view, not all of them again at every step; and closing it again draws none.
func scene_test_farzoom_glide_draws_each_tile_once(t) -> void:
	var r = _make(t)
	r.set_zoom(0.5)
	_view(r, 0.5)                                  # every chunk of the wide view is built
	var full: int = r._ftiles.size()
	r.set_zoom(2.0)
	r.far_period_fixed = 1000000                   # moving water apart: only new tiles are counted
	var sum := 0
	var worst := 0
	var holes := 0
	for i in range(1, 19):
		var e := 1.0 - pow(1.0 - i / 18.0, 2.0)
		var f: Array = _glide_frame(r, 0.5 if i == 18 else lerpf(2.0, 0.5, e), 0.5)
		sum += f[0]
		worst = maxi(worst, f[0])
		holes += f[1]
	for i in 12:
		sum += _glide_frame(r, 0.5, 0.5)[0]
	print("  farzoom glide 2x -> 0.5x: %d tiles drawn for %d kept, most in a frame %d, holes %d" % [sum, r._ftiles.size(), worst, holes])
	t.check(sum <= full + 8, "glide out: %d tiles drawn, the view keeps %d" % [sum, full])
	t.check(worst <= full / 2, "glide out: %d of %d tiles drawn in one frame" % [worst, full])
	t.check(holes == 0, "glide out: %d screen points without ground" % holes)
	t.check(_tiles_exact(r, 0.5), "after the glide the tiles are not the ones of 0.5x")
	sum = 0
	holes = 0
	for i in range(1, 25):
		var f: Array = _glide_frame(r, 2.0 if i == 24 else lerpf(0.5, 2.0, 1.0 - pow(1.0 - i / 24.0, 3.0)), 2.0)
		sum += f[0]
		holes += f[1]
	t.check(sum == 0 and holes == 0, "glide in: %d tiles drawn, %d points without ground" % [sum, holes])
	t.check(r.offscreen and not r.far and r._ftiles.is_empty() and r._fback.is_empty(), "2x again: far tiles left")
	r.get_parent().queue_free()

## Between two far zooms (the wheel in Build, an opening from 0.75x) the earlier tiles stand in, and the new ones come a
## few a frame; a wheel that turns on in the middle, and a glide that is dropped, end at exact tiles too.
func scene_test_farzoom_glide_between_far_zooms(t) -> void:
	var r = _make(t)
	for way: Array in [[0.25, 0.5], [0.5, 0.25], [0.75, 0.5], [0.4, 0.6]]:
		r.far_period_fixed = 0
		r.set_zoom(minf(way[0], way[1]))
		_view(r, minf(way[0], way[1]))
		r.set_zoom(way[0])
		_view(r, way[0])
		r.far_period_fixed = 1000000
		var pool0: int = r._fpool.size() + r._ftiles.size()
		var most := 0
		var seen: Array = []
		var holes := 0
		for i in range(1, 24):
			var f: Array = _glide_frame(r, way[1] if i >= 11 else lerpf(way[0], way[1], i / 11.0), way[1])
			most = maxi(most, f[0])
			seen.append(f[0])
			holes += f[1]
		var more: int = r._fpool.size() + r._ftiles.size() - pool0
		print("  farzoom glide %s: tiles drawn %s, tiles made anew %d, holes %d" % [way, seen, more, holes])
		t.check(holes == 0, "%s: %d screen points without ground" % [way, holes])
		if way[1] > way[0]:
			t.check(most <= ChunkRenderer.FAR_GLIDE_TILES, "%s: %d tiles drawn in one frame" % [way, most])
		else:
			t.check(most <= r._ftiles.size() / 2, "%s: %d of %d tiles drawn in one frame" % [way, most, r._ftiles.size()])
		t.check(_tiles_exact(r, way[1]), "%s: not the tiles of %s after the glide (%d earlier ones left)" % [way, way[1], r._fback.size()])
	# the wheel turns on: a new end every other frame
	var z := 0.6
	r.set_zoom(z)
	_view(r, z)
	var holes2 := 0
	for goal: float in [0.5, 0.42, 0.35, 0.3, 0.42, 0.5, 0.6]:
		for i in 2:
			z = lerpf(z, goal, 0.3)
			holes2 += _glide_frame(r, z, goal)[1]
	var kept: int = ceili(r._far_back_px() / 65536.0)
	for i in 20:
		z = 0.6 if i > 3 else lerpf(z, 0.6, 0.5)
		holes2 += _glide_frame(r, z, 0.6)[1]
	t.check(holes2 == 0 and kept <= ChunkRenderer.FAR_BACK_MAX, "a turning wheel: %d points without ground, %d earlier tiles (of 256 px)" % [holes2, kept])
	t.check(_tiles_exact(r, 0.6), "a turning wheel ends at other tiles than 0.6x")
	# dropped halfway: the zoom it stands at counts
	_glide_frame(r, 0.55, 0.3)
	_view(r, 0.55)
	t.check(_tiles_exact(r, 0.55), "a dropped glide keeps the tiles of its end")
	r.get_parent().queue_free()

## A wide screen shows more small tiles at 0.25x than FAR_BACK_MAX: all of them stand in when the wheel turns in, so no
## frame draws the holes anew (in the cloud 64 tiles in the wheel's first frame, 230 ms against 77).
func scene_test_farzoom_a_wide_screen_wheels_in(t) -> void:
	var r = _make(t)
	var size := Vector2(1920, 1080)
	r.far_period_fixed = 0
	r.set_zoom(0.25)
	for i in 120:                                  # every chunk of the wide view is built
		_glide_frame(r, 0.25, 0.25, size)
		r.drain_async()
	r.far_period_fixed = 1000000
	var small: int = r._ftiles.size()
	var most := 0
	var holes := 0
	for i in range(1, 80):
		var f: Array = _glide_frame(r, 0.5 if i >= 11 else lerpf(0.25, 0.5, i / 11.0), 0.5, size)
		most = maxi(most, f[0])
		holes += f[1]
	print("  farzoom 1920x1080 0.25x -> 0.5x: %d small tiles, at most %d new ones in a frame, holes %d" % [small, most, holes])
	t.check(small > ChunkRenderer.FAR_BACK_MAX, "only %d small tiles: this proves nothing" % small)
	t.check(most <= ChunkRenderer.FAR_GLIDE_TILES and holes == 0, "wheel in on a wide screen: %d tiles drawn in one frame, %d points without ground" % [most, holes])
	t.check(_tiles_exact(r, 0.5), "wheel in on a wide screen: not the tiles of 0.5x in the end")
	r.get_parent().queue_free()

## Where a frame takes long, 3 tiles a frame would leave the earlier ones on screen for seconds after the wheel. Once the
## glide has ended the new ones come by the clock (180 a second), never more than 9 in a frame; under the glide still 3.
func scene_test_farzoom_a_slow_machine_catches_up(t) -> void:
	var r = _make(t)
	# Every chunk of a view is built in that view's frame, however slow this machine is: one still being built while the
	# frames below are counted has its tile drawn again at once, on top of the new ones (changed ground does not wait).
	r.budget_usec = 1 << 30
	var lefts: Array = []
	for row: Array in [[60.0, 3], [30.0, 6], [10.0, 9]]:   # frames a second, tiles in a frame
		r.far_period_fixed = 0
		r.set_zoom(0.25)
		_view(r, 0.25)
		r.set_zoom(0.5)
		_view(r, 0.5)
		r.far_period_fixed = 1000000
		r.far_fps_fixed = row[0]
		var glide := 0
		var most := 0
		var left := 0
		var holes := 0
		for i in range(1, 3):
			var f: Array = _glide_frame(r, lerpf(0.5, 0.25, i / 3.0), 0.25)
			holes += f[1]
		t.check(r.far_late_tiles() == ChunkRenderer.FAR_GLIDE_TILES, "%d fps: %d tiles a frame under the glide" % [row[0], r.far_late_tiles()])
		glide = r._fback.size()
		for i in 40:
			var f: Array = _glide_frame(r, 0.25, 0.25)
			holes += f[1]
			if i > 0:                              # (its first frame shows ground no earlier tile covers)
				most = maxi(most, f[0])
			left += int(not r._fback.is_empty())
		print("  farzoom %d fps: earlier tiles %d at the end of the glide, gone after %d frames, at most %d new ones in a frame, holes %d" % [row[0], glide, left, most, holes])
		t.check(glide > 0 and most <= row[1] and holes == 0, "%d fps: %d new tiles in a frame, %d points without ground, %d earlier ones" % [row[0], most, holes, glide])
		t.check(r.far_late_tiles() == row[1], "%d fps: %d tiles a frame after the glide" % [row[0], r.far_late_tiles()])
		lefts.append(left)
		t.check(_tiles_exact(r, 0.25), "%d fps: not the tiles of 0.25x in the end" % row[0])
	t.check(lefts[1] < lefts[0] and lefts[2] < lefts[1], "the earlier tiles stood for %s frames after the glide" % [lefts])
	r.get_parent().queue_free()

## The loading picture's far view draws both kinds of tile, smooth and exact, and the smooth one is exact a frame later.
func scene_test_farzoom_first_frame_has_both_kinds(t) -> void:
	var r = _make(t)
	var c := Vector2(10.5, 6.5) * ChunkRenderer.CHUNK_PX
	var smooth := func() -> int:
		return r._ftiles.values().filter(func(ft): return ft.spr.texture_filter == CanvasItem.TEXTURE_FILTER_LINEAR).size()
	for spell in 3:
		r.set_zoom(0.5)
		r.update_view(c.x, c.y, Vector2(1280, 720) / 0.5)
		t.check(smooth.call() == (1 if spell < 2 else 0), "far view %d: %d smooth tiles in its first frame" % [spell + 1, smooth.call()])
		t.check(r._fhold.texture_filter == CanvasItem.TEXTURE_FILTER_NEAREST, "far view %d: the others are not exact" % (spell + 1))
		if spell < 2:
			t.check(r._first != null and r._far_rect(r._first).has_point(c), "far view %d: the smooth tile is not the one in the middle of the screen" % (spell + 1))
		r._first_f = -1                            # (the runner does not wait for frames: as if one had passed)
		r.update_view(c.x, c.y, Vector2(1280, 720) / 0.5)
		t.check(smooth.call() == 0, "far view %d: a smooth tile stays" % (spell + 1))
		r.set_zoom(2.0)
		r.update_view(c.x, c.y, Vector2(1280, 720) / 2.0)
	r.get_parent().queue_free()

## The wheel 0.5x -> 0.25x, its frames drawn up to number n (from the 3rd on the camera stands at 0.25x).
static func _wheel_out(r, from: int, to: int) -> int:
	var holes := 0
	for i in range(from, to + 1):
		holes += _glide_frame(r, lerpf(0.5, 0.25, i / 3.0) if i < 3 else 0.25, 0.25)[1]
	return holes

static func _wheel_ready(r) -> void:
	r.far_period_fixed = 0
	r.set_zoom(0.25)
	_view(r, 0.25)
	r.set_zoom(0.5)
	_view(r, 0.5)
	r.far_period_fixed = 1000000
	r.far_fps_fixed = 60.0

## Lane small-8: after the wheel the earlier tiles stand in for many frames. Ground that changes meanwhile is drawn next,
## then the ground beside it, then the rest; still 3 a frame. (Its turn came by the distance from the middle.)
func scene_test_farzoom_changed_ground_is_drawn_next(t) -> void:
	for at: int in [1, 4]:                         # before the wheel's first frame (no new tile yet), and after its end
		var r = _make(t)
		_wheel_ready(r)
		var holes: int = _wheel_out(r, 1, at - 1)
		var hit := Vector2i(23, 12)                 # chunk (11, 6), at the edge of what 0.5x showed
		t.check(not r._ftiles.has(hit) or r._ftiles[hit].z != 0.25, "at %d: the tile is drawn already, this proves nothing" % at)
		var w = r.world
		var x: int = 12 * Defs.CHUNK_SIZE - 3
		var y: int = 6 * Defs.CHUNK_SIZE + 3
		w.set_tile(x, y, 1 if w.tile(x, y) != 1 else 2)
		var came := {}
		var most := 0
		for i in range(at, at + 30):
			var had: Array = r._ftiles.keys()
			holes += _wheel_out(r, i, i)
			var new: Array = r._ftiles.keys().filter(func(k): return not had.has(k))
			for k in new:
				came[k] = i
			if i > 3:
				most = maxi(most, new.size())
		var own: Array = [Vector2i(22, 12), Vector2i(22, 13), hit, Vector2i(23, 13)].map(func(k): return came.get(k, 0) - at + 1)
		print("  farzoom edit before frame %d: its four tiles came in frame %s after it, at most %d new ones in a frame" % [at, own, most])
		t.check(came.has(hit) and own.max() <= 2, "at %d: the changed ground came in frame %s" % [at, own])
		if at == 4:
			var beside: int = maxi(came.get(Vector2i(23, 11), 999), came.get(Vector2i(23, 14), 999))
			var other: int = mini(came.get(Vector2i(18, 12), 0), came.get(Vector2i(18, 13), 0))
			t.check(beside <= other, "the ground beside it came in frame %d, the far side in %d" % [beside, other])
		t.check(most <= ChunkRenderer.FAR_GLIDE_TILES and holes == 0, "at %d: %d new tiles in a frame, %d points without ground" % [at, most, holes])
		t.check(_tiles_exact(r, 0.25) and r._fnew.is_empty(), "at %d: not the tiles of 0.25x in the end" % at)
		r.get_parent().queue_free()

## Lane small-8: a world left while the earlier zoom's tiles still stood in, and another one opened: the first frame
## showed the ground of the world before.
func scene_test_farzoom_a_new_world_shows_no_old_ground(t) -> void:
	var r = _make(t)
	_wheel_ready(r)
	_wheel_out(r, 1, 4)
	t.check(not r._fback.is_empty() and not r._ftiles.is_empty(), "no earlier tiles: this proves nothing")
	var old: Array = r._fback.duplicate()
	r.setup(World.new(6))
	r.clear()                                      # main._attach, then _reset_view
	var n0: int = r.far_renders
	r.update_view(10.5 * ChunkRenderer.CHUNK_PX, 6.5 * ChunkRenderer.CHUNK_PX, Vector2(1280, 720) / 0.25)
	var shown: int = r._fhold.get_children().filter(func(s): return s.visible).size()
	t.check(r._fback.is_empty() and shown == r._ftiles.size(), "%d of %d earlier tiles are still shown" % [r._fback.size(), old.size()])
	t.check(r.far_renders - n0 == r._ftiles.size(), "%d tiles drawn, %d shown" % [r.far_renders - n0, r._ftiles.size()])
	r.get_parent().queue_free()

## Lane small-8: hidden tiles were kept for good. The wheel out and back again makes none anew, on a small and on a wide
## screen; what is over the limit goes, two a frame while the camera stands; at the title none is left.
func scene_test_farzoom_hidden_tiles_have_a_limit(t) -> void:
	for size: Vector2 in [Vector2(1280, 720), Vector2(1920, 1080)]:
		var r = _make(t)
		r.far_fps_fixed = 60.0
		r.far_period_fixed = 1000000
		var stand := func(n: int) -> void:
			for i in n:
				r.update_view(10.5 * ChunkRenderer.CHUNK_PX, 6.5 * ChunkRenderer.CHUNK_PX, size / r.zoom)
				r.drain_async()
		var wheel := func(a: float, b: float) -> void:
			for i in range(1, 12):
				_glide_frame(r, b if i == 11 else lerpf(a, b, i / 11.0), b, size)
			stand.call(120)
			t.check(r._glide_n < 0 and r._fback.is_empty(), "%s: the glide to %sx has not ended" % [size, b])
		r.set_zoom(1.0)
		wheel.call(1.0, 0.5)
		for i in 2:
			wheel.call(0.5, 0.25)
			wheel.call(0.25, 0.5)
		wheel.call(0.5, 1.0)
		var made: Dictionary = {}
		for s in r._fhold.get_children():
			made[s] = true
		var was: int = made.size()
		wheel.call(1.0, 0.5)
		wheel.call(0.5, 0.25)
		wheel.call(0.25, 0.5)
		wheel.call(0.5, 1.0)
		var anew: int = r._fhold.get_children().filter(func(s): return not made.has(s)).size()
		print("  farzoom %s: %d tiles kept for a glide out and back, %d made anew" % [size, was, anew])
		t.check(was > 0 and anew == 0, "%s: %d tiles made anew by the same glide" % [size, anew])
		# more than any glide leaves behind
		var px := func() -> int: return r._fpool.reduce(func(n: int, ft) -> int: return n + ft.px * ft.px, 0)
		r.set_zoom(0.5)
		stand.call(1)
		for i in 400:
			r._far_new(Vector2i(1000 + i, 0))
		r._far_drop()
		var n0: int = r._fpool.size()
		var kept: Array = r._fpool.duplicate()
		var px0: int = px.call()
		stand.call(1)
		var n1: int = r._fpool.size() + r._ftiles.size()
		t.check(n1 >= n0 - 2 and n1 < n0, "%s: %d of %d let go in one frame" % [size, n0 - n1, n0])
		stand.call(300)
		var side := 2 * (ChunkRenderer.FAR_MARGIN + ChunkRenderer.FAR_TILE)
		var one: float = (size.x + side) * (size.y + side)
		t.check(px.call() <= one + maxf(one, ChunkRenderer.FAR_BACK_MAX * ChunkRenderer.FAR_TILE * ChunkRenderer.FAR_TILE) and px.call() > one, "%s: %d px of %d stay hidden" % [size, px.call(), px0])
		t.check(kept.filter(func(ft): return is_instance_valid(ft.spr) and not ft.spr.is_queued_for_deletion()).size() == r._fpool.size() + r._ftiles.size(), "%s: a tile was dropped without its picture" % size)
		r.far_close()
		t.check(r._fpool.is_empty() and r._ftiles.is_empty() and r._fhold.get_children().all(func(s): return s.is_queued_for_deletion()), "%s: pictures are left at the title" % size)
		stand.call(1)
		t.check(r._ftiles.size() > 0 and r._ftiles.values().all(func(ft): return ft.last >= 0), "%s: the next world has its far view" % size)
		r.get_parent().queue_free()

## Both ways back to the title let the pictures go.
func scene_test_farzoom_the_title_keeps_no_pictures(t) -> void:
	for way in ["quit_to_title", "_host_back_to_title"]:
		var m = load("res://game/main.gd").new()
		m.show_title = false
		m.save_dir = t.tmp_dir + "farzoom_saves_%s/" % way
		m.worlds_dir = t.tmp_dir + "farzoom_worlds_%s/" % way
		t.root.add_child(m)
		m.settings.path = t.tmp_dir + "farzoom_%s.cfg" % way
		m._set_zoom(0.5)
		m._process(0.016)
		m._process(0.016)
		t.check(m.chunks._ftiles.size() > 0, way + ": no far tiles, this proves nothing")
		m.call(way)
		t.check(m.chunks._ftiles.is_empty() and m.chunks._fpool.is_empty() and m.chunks._fback.is_empty(), way + ": %d + %d tiles are kept" % [m.chunks._ftiles.size(), m.chunks._fpool.size()])
		m.queue_free()

## The earlier tiles by their place, counted anew: what _fgrid has to be.
static func _places(r) -> Dictionary:
	var grid := {}
	for ft in r._fback:
		var at: Dictionary = grid.get_or_add(ft.px / ft.z, {})
		at[ft.key] = at.get(ft.key, 0) + 1
	return grid

## What _far_covered() has to answer: the question put to every earlier tile, one after the other.
static func _covered(r, q: Rect2) -> bool:
	var left: Array = [q]
	for ft in r._fback:
		var c: Rect2 = r._far_rect(ft)
		var next: Array = []
		for a: Rect2 in left:
			var i := a.intersection(c)
			if not i.has_area():
				next.append(a)
				continue
			next.append_array([Rect2(a.position, Vector2(a.size.x, i.position.y - a.position.y)),
				Rect2(a.position.x, i.end.y, a.size.x, a.end.y - i.end.y),
				Rect2(a.position.x, i.position.y, i.position.x - a.position.x, i.size.y),
				Rect2(i.end.x, i.position.y, a.end.x - i.end.x, i.size.y)].filter(func(b): return b.size.x > 0.02 and b.size.y > 0.02))
		left = next
		if left.is_empty():
			return true
	return false

## Lane small-8: each new tile asked every earlier tile whether it is still covered (4K: 49 ms in one frame of the wheel).
## Now it asks the few under it. While the wheel turns this way and that and the camera moves, the answers are the same.
func scene_test_farzoom_asks_only_the_tiles_under_it(t) -> void:
	var size := Vector2(1920, 1080)
	var r = _make(t)
	r.far_period_fixed = 1000000
	r.far_fps_fixed = 60.0
	r.set_zoom(0.25)
	for i in 120:
		_glide_frame(r, 0.25, 0.25, size)
		r.drain_async()
	var c := Vector2(10.5, 6.5) * ChunkRenderer.CHUNK_PX
	var z := 0.25
	var yes := 0
	var no := 0
	var wrong := 0
	var stale := 0
	var most := 0
	var twice := 0
	for goal: float in [0.5, 0.25, 0.6, 0.3, 0.8, 0.4, 0.25, 0.7, 0.25, 0.5, 0.25]:
		for i in 7:
			z = goal if i == 6 else lerpf(z, goal, 0.4)
			c += Vector2(37.0, -11.0)
			r.set_zoom(z, goal)
			var grid := _places(r)
			for side in grid:
				twice += grid[side].values().filter(func(m): return m > 1).size()
			stale += int(grid != r._fgrid)
			most = maxi(most, r._fback.size())
			var tw: float = r.far_tile_px() / r._tz
			var view := size / z
			var vis := Rect2(c - view * 0.5, view)
			for ty in range(floori(vis.position.y / tw) - 1, floori(vis.end.y / tw) + 2):
				for tx in range(floori(vis.position.x / tw) - 1, floori(vis.end.x / tw) + 2):
					for q: Rect2 in [Rect2(Vector2(tx, ty) * tw, Vector2(tw, tw)).intersection(vis), Rect2(Vector2(tx + 0.3, ty + 0.6) * tw, Vector2(tw, tw) * 0.8)]:
						var want := _covered(r, q)
						yes += int(want)
						no += int(not want)
						wrong += int(r._far_covered(q) != want)
			r.update_view(c.x, c.y, view)
			r.drain_async()
	print("  farzoom earlier tiles: asked %d, covered %d, at most %d tiles, one place twice %d times" % [yes + no, yes, most, twice])
	t.check(yes > 500 and no > 500 and most > 60 and twice > 0, "this proves nothing: %d covered, %d not, %d tiles, twice %d" % [yes, no, most, twice])
	t.check(wrong == 0, "%d of %d answers are not those of a walk over all earlier tiles" % [wrong, yes + no])
	t.check(stale == 0, "in %d frames the places were not those of the earlier tiles" % stale)
	# a 4K screen has more of them than FAR_BACK_MAX lets stay: the oldest go when the wheel turns
	size = Vector2(3840, 2160)
	r.set_zoom(0.25)
	r.update_view(c.x, c.y, size / 0.25)
	var gone := 0
	stale = 0
	z = 0.25
	for goal: float in [0.5, 0.25, 0.7, 0.3]:
		z += 0.01
		var had: int = r._fback.size() + r._ftiles.values().filter(func(ft): return ft.last >= 0).size()
		r.set_zoom(z, goal)
		gone += had - r._fback.size()
		stale += int(_places(r) != r._fgrid)
		r.update_view(c.x, c.y, size / z)
		stale += int(_places(r) != r._fgrid)
	print("  farzoom earlier tiles on a 4K screen: %d over the limit went" % gone)
	t.check(gone > 100, "4K: only %d tiles went, this proves nothing" % gone)
	t.check(stale == 0, "4K: %d times the places were not those of the earlier tiles" % stale)
	r.far_close()
	t.check(r._fgrid.is_empty(), "closed: %d sides are kept" % r._fgrid.size())
	r.get_parent().queue_free()
