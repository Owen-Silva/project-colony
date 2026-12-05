extends SceneTree
## Dev helper: terrain distribution + chunk-gen timing. godot --headless --path . -s tools/gen_stats.gd
const Defs = preload("res://sim/defs.gd")
const WorldGen = preload("res://sim/world_gen.gd")
func _init() -> void:
	var g = WorldGen.new(12345)
	var counts := PackedInt32Array(); counts.resize(Defs.TERRAIN_COUNT)
	var t0 := Time.get_ticks_usec()
	var n := 0
	var worst := 0
	for i in 60:
		var cx := (i * 37) % Defs.WORLD_WIDTH_CHUNKS
		var cy := 20 + (i * 53) % (Defs.WORLD_HEIGHT_CHUNKS - 40)
		var s := Time.get_ticks_usec()
		var d: PackedByteArray = g.generate_chunk(cx, cy)
		worst = max(worst, Time.get_ticks_usec() - s)
		n += 1
		for b in d: counts[b] += 1
	var dt := (Time.get_ticks_usec() - t0) / 1000.0
	var total := n * 1024
	for k in Defs.TERRAIN_COUNT:
		print("%-8s %5.1f%%" % [Defs.TERRAIN_NAMES[k], 100.0 * counts[k] / total])
	print("avg chunk ms %.2f  worst %.2f" % [dt / n, worst / 1000.0])
	quit()
