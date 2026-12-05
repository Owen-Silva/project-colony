extends SceneTree
## Dev tool (not loaded by the design): scans the real world generator for a frontier valley window
## (river + mountains + forest + open grass for a camp) and prints the best seeds/positions + an ASCII map.
##   <console> --headless --path . -s res://ui/home/designs/valley_dawn/find_valley.gd -- [--seeds=1-12]
## The winner is hard-coded in design.gd (SEED, ORIGIN).

const WorldGen = preload("res://sim/world_gen.gd")
const Defs = preload("res://sim/defs.gd")
const T = Defs.Terrain
const RW := 56
const RH := 34

func _init() -> void:
	var s0 := 1
	var s1 := 12
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--seeds="):
			var p := a.substr(8).split("-")
			s0 = int(p[0]); s1 = int(p[1])
	var best: Array = []
	for sd in range(s0, s1 + 1):
		var g = WorldGen.new(sd)
		var y := Defs.POLAR_BAND + 200
		while y < Defs.WORLD_H / 2:
			var x := 0
			while x < 4000:
				var sc := _score(g, x, y)
				if sc > 0.0:
					best.append([sc, sd, x, y])
				x += 37
			y += 211
	best.sort_custom(func(a, b): return a[0] > b[0])
	for i in mini(8, best.size()):
		print("score %.2f seed %d origin %d,%d" % best[i])
	for i in mini(3, best.size()):
		print("--- seed %d origin %d,%d" % [best[i][1], best[i][2], best[i][3]])
		_ascii(WorldGen.new(best[i][1]), best[i][2], best[i][3])
	quit()

func _score(g, x0: int, y0: int) -> float:
	var c := {}
	var n := 0
	var wrows := {}
	var wcols := {}
	for yy in range(0, RH, 2):
		for xx in range(0, RW, 2):
			var t: int = g.terrain_at(x0 + xx, y0 + yy)
			c[t] = c.get(t, 0) + 1
			n += 1
			if t == T.WATER:
				wrows[yy] = true; wcols[xx] = true
	var f := func(t): return float(c.get(t, 0)) / n
	var water: float = f.call(T.WATER)
	var mount: float = f.call(T.MOUNTAIN) + f.call(T.ROCK) * 0.5
	var forest: float = f.call(T.FOREST)
	var grass: float = f.call(T.GRASS) + f.call(T.BUSH) + f.call(T.BOULDER)
	var sand: float = f.call(T.SAND)
	if f.call(T.ICE) > 0.0 or water < 0.04 or water > 0.14 or mount < 0.05 or mount > 0.22 or forest < 0.15 or grass < 0.28 or sand < 0.01:
		return 0.0
	var spread := (wrows.size() / (RH / 2.0) + wcols.size() / (RW / 2.0)) * 0.5 + 0.5 * minf(wrows.size() / (RH / 2.0), wcols.size() / (RW / 2.0))   # a river crossing on a bend scores highest
	if spread < 0.6 or f.call(T.MOUNTAIN) < 0.03:
		return 0.0
	# open grass round the middle for the camp
	var mid := 0
	for yy in range(RH / 2 - 4, RH / 2 + 4):
		for xx in range(RW / 2 - 6, RW / 2 + 6):
			var t: int = g.terrain_at(x0 + xx, y0 + yy)
			if t == T.GRASS: mid += 1
	return spread + mid / 96.0 + minf(forest, 0.3) + minf(mount, 0.15)

func _ascii(g, x0: int, y0: int) -> void:
	var ch := {T.GRASS: ".", T.FOREST: "T", T.ROCK: "r", T.SAND: ":", T.WATER: "~", T.MOUNTAIN: "M", T.ICE: "I", T.BUSH: "b", T.BOULDER: "o"}
	for yy in RH:
		var row := ""
		for xx in RW:
			row += ch.get(g.terrain_at(x0 + xx, y0 + yy), "?")
		print(row)
