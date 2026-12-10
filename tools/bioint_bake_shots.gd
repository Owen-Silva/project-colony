extends "res://tools/biomes_shots.gd"
## BIO-INT-BAKE review shots: tools/biomes_shots.gd (same args, same judge line) plus, per biome of the set, one
## spot at that biome's water edge and one under that biome's mountains (south face, where the cliff wall shows),
## both at 2x. The default plan only frames land interiors, so the baked waters, shallows, foam and cliffs are
## rarely in view. Found by a coarse scan of the generated terrain (gen.terrain_at, no chunk generation).
## Extra shots print "BIOSHOT <name> ..." like the rest; their tags are water_<biome> and cliff_<biome>.
##   godot --path . --resolution 1920x1080 --rendering-driver opengl3 -s tools/bioint_bake_shots.gd -- --no-title --out=shots --seeds=290,283

const STEP := 24

func _plan(s) -> Array:
	var r: Array = super._plan(s)
	var g = s.world.gen
	var set_: Array = Array(s.world.biome_set())
	var water := {}
	var cliff := {}
	var H: int = Defs.WORLD_H
	var W: int = Defs.WORLD_W
	var want := set_.size() * 2
	var y := 96
	while y < H - 96 and water.size() + cliff.size() < want:
		var x := 0
		while x < W:
			var t: int = g.terrain_at(x, y)
			if t == Defs.Terrain.WATER or t == Defs.Terrain.MOUNTAIN:
				var b: int = g.biome_at(x, y)
				if b in set_:
					if t == Defs.Terrain.WATER and not water.has(b):
						# a shore: land of the same biome 6 tiles east or west (the hero stands there, the water in view)
						for dx in [-6, 6]:
							if g.terrain_at(x + dx, y) != Defs.Terrain.WATER and g.biome_at(x + dx, y) == b:
								water[b] = Vector2i(x + dx, y)
								break
					elif t == Defs.Terrain.MOUNTAIN and not cliff.has(b):
						# the south face: 3..8 tiles below is land of the same biome
						for dy in range(3, 9):
							var u: int = g.terrain_at(x, y + dy)
							if u != Defs.Terrain.MOUNTAIN and u != Defs.Terrain.WATER and g.biome_at(x, y + dy) == b:
								cliff[b] = Vector2i(x, y + dy)
								break
			x += STEP
		y += STEP
	for b in set_:
		if water.has(b):
			r.append({"spot": water[b], "zoom": 2.0, "tag": "water_" + Biomes.KEYS[b]})
		else:
			print("BIOSHOT seed %d: no water edge for %s" % [s.seed, Biomes.NAMES[b]])
		if cliff.has(b):
			r.append({"spot": cliff[b], "zoom": 2.0, "tag": "cliff_" + Biomes.KEYS[b]})
		else:
			print("BIOSHOT seed %d: no mountain face for %s" % [s.seed, Biomes.NAMES[b]])
	return r
