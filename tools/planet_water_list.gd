extends SceneTree
## Lane planet-look: how far every biome's water stands off its own shore and open ground, in every palette (numbers for
## whoever picks palettes or paints recipes; water that looks like land misleads the player).
##   <godot> --headless --path . -s tools/planet_water_list.gd
## Prints PLANETWATER lines: biome, water w, ground g, |water - shore|, |water - ground| (sum over r, g, b of the average
## colours, 0..3), LOW under 0.25. w0 g0 = the look on the home planet.
const Biomes = preload("res://sim/biomes/biome_defs.gd")
const Params = preload("res://sim/space/planet_params.gd")
const Bake = preload("res://game/art/biome_bake.gd")
const MapView = preload("res://game/map_view.gd")
const T = preload("res://sim/defs.gd").Terrain

func _d(a: Color, b: Color) -> float:
	return absf(a.r - b.r) + absf(a.g - b.g) + absf(a.b - b.b)

func _initialize() -> void:
	var lines := {}
	for ids in [range(1, 8), range(8, 14)]:
		for g in 3:
			for w in 4:
				var pv := PackedByteArray()
				pv.resize(ids.size())
				pv.fill(Params.pal_pack(0, g, w))
				var p = Bake.planet(PackedByteArray(ids), pv)
				for b in ids:
					var c := func(terrain: int) -> Color: return MapView._layer_avg(p.rows[p.mat(p.row_of[b], terrain)][0])
					var water: Color = c.call(T.WATER)
					var a := _d(water, c.call(T.SAND))
					var o := _d(water, c.call(T.GRASS))
					lines.get_or_add(b, []).append("w%dg%d %.2f/%.2f%s" % [w, g, a, o, " LOW" if minf(a, o) < 0.25 else ""])
	for b in lines:
		print("PLANETWATER %s: %s" % [Biomes.B.keys()[b], ", ".join(lines[b])])
	quit()
