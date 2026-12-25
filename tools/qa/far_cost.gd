extends SceneTree
## small-8: what the far view costs the processor while the camera glides. For each window size and wheel turn: the worst
## frame's time to ask "do the earlier tiles still show this one" (_far_covered) for every missing tile, how many were
## asked and over how many earlier tiles, the whole update_view of the worst frame, and the most tiles drawn in one frame.
##   godot --headless --path . -s tools/qa/far_cost.gd      (tools/qa/cloud_far_cost.sh)
## Lines: "FAR COST size= wheel= covered_us= asked= earlier= update_us= most_drawn= in_view=", then "FAR COST done".

const World = preload("res://sim/world.gd")
const ChunkRenderer = preload("res://game/chunk_renderer.gd")
const SIZES := [Vector2(1280, 720), Vector2(1920, 1080), Vector2(2560, 1440), Vector2(3840, 2160)]
const WHEELS := [[1.0, 0.5], [0.5, 0.25], [0.25, 0.5], [1.0, 0.25]]
const STEPS := 18

func _initialize() -> void:
	await process_frame                       # (the root is not in the tree before; without it no far tile is made)
	var c := Vector2(10.5, 6.5) * ChunkRenderer.CHUNK_PX
	for size: Vector2 in SIZES:
		for w: Array in WHEELS:
			var best := 1 << 40               # the worst frame, the best of three glides (another program's pause apart)
			var upd := 1 << 40
			var asked := 0
			var earlier := 0
			var drawn := 0
			var in_view := 0
			for run in 3:
				var holder := Node2D.new()
				root.add_child(holder)
				var r = ChunkRenderer.new()
				holder.add_child(r)
				r.setup(World.new(5))
				r.set_zoom(minf(w[0], w[1]))
				for i in 60:                  # every chunk of the wide view is built
					r.update_view(c.x, c.y, size / minf(w[0], w[1]))
					r.drain_async()
				in_view = r._ftiles.size()
				r.set_zoom(w[0])
				for i in 10:
					r.update_view(c.x, c.y, size / float(w[0]))
					r.drain_async()
				var worst := 0
				var worst_u := 0
				for i in range(1, STEPS + 30):
					var z := float(w[1]) if i >= STEPS else lerpf(w[0], w[1], 1.0 - pow(1.0 - i / float(STEPS), 3.0))
					r.set_zoom(z, w[1])
					var a := _ask(r, c, size / z) if r.far else [0, 0]
					if a[0] > worst:
						worst = a[0]
						asked = a[1]
						earlier = r._fback.size()
					var n0: int = r.far_renders
					var t0 := Time.get_ticks_usec()
					r.update_view(c.x, c.y, size / z)
					worst_u = maxi(worst_u, Time.get_ticks_usec() - t0)
					drawn = maxi(drawn, r.far_renders - n0)
					r.drain_async()
				best = mini(best, worst)
				upd = mini(upd, worst_u)
				holder.free()
			print("FAR COST size=%dx%d wheel=%s->%s covered_us=%d asked=%d earlier=%d update_us=%d most_drawn=%d in_view=%d" % [size.x, size.y, w[0], w[1], best, asked, earlier, upd, drawn, in_view])
			if in_view == 0 or drawn == 0:
				print("FAR COST BAD: no far tile was made, this measured nothing")
	print("FAR COST done")
	quit(0)

## [us, tiles asked]: the questions _far_update() is about to ask in this frame.
static func _ask(r, c: Vector2, view: Vector2) -> Array:
	if r._fback.is_empty():
		return [0, 0]
	var tw: float = r.far_tile_px() / r._tz
	var vis := Rect2(c - view * 0.5, view)
	var n := 0
	var t0 := Time.get_ticks_usec()
	for ty in range(maxi(0, floori(vis.position.y / tw)), floori(vis.end.y / tw) + 1):
		for tx in range(floori(vis.position.x / tw), floori(vis.end.x / tw) + 1):
			if not r._ftiles.has(Vector2i(tx, ty)):
				n += 1
				r._far_covered(Rect2(Vector2(tx, ty) * tw, Vector2(tw, tw)).intersection(vis))
	return [Time.get_ticks_usec() - t0, n]
