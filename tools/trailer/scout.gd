extends SceneTree
## Lane trailer (headless helper, no pictures): which seeds land the colony on a pretty coast? For each seed it makes
## the same new game the title makes and scores the 60 x 34 tiles (one 1920x1080 screen at 1x) round the landing.
##   godot --headless --path . -s tools/trailer/scout.gd -- --from=1 --to=400
## Prints "SCOUT <score> seed=.. home=.. sea=.. sand=.. forest=.. rock=.. dir=<where the sea is>" best first.

const Defs = preload("res://sim/defs.gd")
const Main = preload("res://game/main.gd")
const T = Defs.Terrain

func _initialize() -> void:
	var a := 1
	var b := 200
	for s in OS.get_cmdline_user_args():
		if s.begins_with("--from="):
			a = int(s.substr(7))
		elif s.begins_with("--to="):
			b = int(s.substr(5))
	var rows: Array = []
	for sd in range(a, b + 1):
		var s = Main.new_sim(sd, Defs.Difficulty.CHILL, 1)
		s.step()
		var h: Vector2i = s.colony.home
		var n := PackedFloat32Array()
		n.resize(Defs.TERRAIN_COUNT)
		var sx := 0.0
		var sy := 0.0
		var near := 0.0
		for y in range(-22, 23, 2):
			for x in range(-34, 35, 2):
				var t: int = s.world.tile(posmod(h.x + x, Defs.WORLD_W), clampi(h.y + y, 0, Defs.WORLD_H - 1))
				n[t] += 1.0 / (23.0 * 35.0)
				if t == T.WATER:
					sx += x
					sy += y
					if absi(x) < 10 and absi(y) < 8:
						near += 1.0
		var bad: float = n[T.MOUNTAIN] + n[T.ICE] + n[T.ROCK]
		if n[T.WATER] < 0.12 or n[T.WATER] > 0.45 or bad > 0.12 or near > 8.0:
			continue
		var calm := 0.0                            # share of temperate ground (the other biomes always draw their weather)
		for y in range(-24, 25, 6):
			for x in range(-36, 37, 6):
				calm += float(s.world.biome(h.x + x, h.y + y) == 0) / (9.0 * 13.0)
		if calm < 0.9:
			continue
		var score := 1.0 - absf(n[T.WATER] - 0.27) * 3.0 + n[T.SAND] * 2.0 + minf(n[T.FOREST], 0.25) * 2.0 - bad * 3.0
		rows.append([score, "SCOUT %.2f seed=%d home=%s sea=%.2f sand=%.2f forest=%.2f rock=%.2f calm=%.2f dir=%s" % [score, sd, h,
			n[T.WATER], n[T.SAND], n[T.FOREST], bad, calm, Vector2(sx, sy).normalized().snapped(Vector2(0.1, 0.1))]])
	rows.sort_custom(func(p, q): return p[0] > q[0])
	for r in rows.slice(0, 25):
		print(r[1])
	print("SCOUT END seeds=%d fits=%d" % [b - a + 1, rows.size()])
	quit(0)
