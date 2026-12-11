extends SceneTree
## Lane bio-landing measuring tool (gen 2): per seed, the landing (Sim.new_game exactly as Create New World makes
## it) and, from it, the distance to the nearest LAND tile (not water, not ice) of every other biome of the world's
## set, sampled on an 8-tile grid round home out to 400 tiles, 32 tiles to 4000, 128 tiles beyond (rings in
## Chebyshev order, Euclidean distance kept, stops once every biome is found or past BL_MAX). Also each joining
## player's landing (Player.pick_landing, BL_MP players in all) and the time new_game's landing took.
## headless: godot --headless --path . -s tools/bio_landing_probe.gd   (env BL_SEEDS=24 or BL_SEEDS=1,77,1186440069;
## BL_MP=4; BL_MAX=6000). Judge by "BIOLAND SUMMARY".

const Defs = preload("res://sim/defs.gd")
const World = preload("res://sim/world.gd")
const Sim = preload("res://sim/sim.gd")
const Biomes = preload("res://sim/biomes/biome_defs.gd")
const Player = preload("res://sim/player.gd")
const T = Defs.Terrain
const NEAR := 250

func _init() -> void:
	var t0 := Time.get_ticks_msec()
	var seeds: Array = []
	var env := OS.get_environment("BL_SEEDS")
	if env.contains(","):
		for s in env.split(","):
			seeds.append(int(s))
	else:
		for s in range(1, (int(env) if env != "" else 24) + 1):
			seeds.append(s)
		seeds.append(1186440069)
	var mp := int(OS.get_environment("BL_MP")) if OS.get_environment("BL_MP") != "" else 6
	var rmax := int(OS.get_environment("BL_MAX")) if OS.get_environment("BL_MAX") != "" else 6000
	var n_land := 0
	var n_one := 0
	var n_two := 0
	var nearest_all: Array = []
	var times: Array = []
	var share_lo := 100
	var join_ms: Array = []        # per join index (1..mp-1): worst pick_landing + add_player ms
	join_ms.resize(mp)
	join_ms.fill(0.0)
	var gaps: Array = []           # every player's nearest other player (tiles, x wraps)
	var modes := {}
	var harsh := 0
	var land_b := {}
	for sd: int in seeds:
		var was: int = Sim.gen_new_worlds
		Sim.gen_new_worlds = 2
		var s = Sim.new()
		var tg := Time.get_ticks_usec()
		s.new_game(sd & 0x7fffffff)
		var game_ms := (Time.get_ticks_usec() - tg) / 1000.0
		Sim.gen_new_worlds = was
		var g = s.world.gen
		# the landing alone, on a fresh world of the same seed (the same start new_game rolls)
		var s2 = Sim.new()
		s2.seed = sd & 0x7fffffff
		s2.world = World.new(s2.seed, 2, s.world.biome_set())
		s2.rng.seed = Sim._rng_seed(s2.seed)
		var p0: Vector2i = Player.land_point(s2.seed, 0)   # BIO-WIDE: new_game's gen 2 random start
		var sx: int = p0.x
		var sy: int = p0.y
		var tl := Time.get_ticks_usec()
		var spot: Vector2i = s2._ocean_landing(sx, sy, false)
		var land_ms := (Time.get_ticks_usec() - tl) / 1000.0
		times.append(land_ms)
		for i in range(1, mp):
			var tj := Time.get_ticks_usec()
			var pl = s.add_player("P%d" % i, "Free Folk", i)
			var jm := (Time.get_ticks_usec() - tj) / 1000.0
			join_ms[i] = maxf(join_ms[i], jm)
			var mode: String = Player.last_land_mode if pl != null else "none"
			modes[mode] = int(modes.get(mode, 0)) + 1
			print("BIOLAND seed %d join p%d %s %.0f ms" % [sd, i, mode, jm])
		for p in s.players:
			var best_d := -1
			for q in s.players:
				if q == p:
					continue
				var a: Vector2i = p.colony.home
				var b: Vector2i = q.colony.home
				var dx := absi(a.x - b.x)
				dx = mini(dx, Defs.WORLD_W - dx)
				var dd := int(sqrt(float(dx * dx + (a.y - b.y) * (a.y - b.y))))
				if best_d < 0 or dd < best_d:
					best_d = dd
			if best_d >= 0:
				gaps.append(best_d)
		var set_: Array = Array(s.world.biome_set())
		var names: Array = []
		for b in set_:
			names.append(Biomes.NAMES[b])
		print("BIOLAND seed %d set %s | landing %.0f ms (new_game %.0f ms)%s" % [sd, ", ".join(PackedStringArray(names)), land_ms, game_ms,
			"" if Defs.tile_dist(spot, s.colony.home) <= 4 else " SPOT MISMATCH %s" % spot])
		for p in s.players:
			var h: Vector2i = p.colony.home
			var t1 := Time.get_ticks_usec()
			var d: Dictionary = nearest(g, h, set_, rmax)
			var parts: Array = []
			var best := -1
			var within := 0
			var hb: int = s.world.biome(h.x, h.y)
			land_b[Biomes.NAMES[hb]] = int(land_b.get(Biomes.NAMES[hb], 0)) + 1
			if not Biomes.land_mild(hb):
				harsh += 1
			for b in set_:
				if b == hb:
					continue
				var v: int = d.get(b, -1)
				parts.append("%s %s" % [Biomes.NAMES[b], str(v) if v >= 0 else ">%d" % rmax])
				if v >= 0 and (best < 0 or v < best):
					best = v
				if v >= 0 and v <= NEAR:
					within += 1
			var share: int = s.landing_temperate(h.x, h.y) * 100 / Sim.LAND_BOX_AREA
			share_lo = mini(share_lo, share)
			n_land += 1
			if within >= 1:
				n_one += 1
			if within >= 2:
				n_two += 1
			nearest_all.append(best if best >= 0 else rmax + 1)
			print("BIOLAND seed %d p%d home %d,%d %s mild %d%% coast %d | nearest other %s | within %d: %d | %s (%.0f ms)" % [
				sd, p.pid, h.x, h.y, Biomes.NAMES[hb], share, g.coast_dist(h.x, h.y, 7), str(best) if best >= 0 else ">%d" % rmax, NEAR,
				within, " | ".join(PackedStringArray(parts)), (Time.get_ticks_usec() - t1) / 1000.0])
	nearest_all.sort()
	times.sort()
	gaps.sort()
	if not gaps.is_empty():
		print("BIOLAND PLAYERS nearest other player (tiles) over %d homes: min %d p10 %d p25 %d median %d p75 %d p90 %d max %d | under %d: %d" % [
			gaps.size(), gaps[0], gaps[gaps.size() / 10], gaps[gaps.size() / 4], gaps[gaps.size() / 2], gaps[gaps.size() * 3 / 4],
			gaps[gaps.size() * 9 / 10], gaps[-1], Player.LAND_PLAYER_GAP, gaps.filter(func(v): return v < Player.LAND_PLAYER_GAP).size()])
	var jt: Array = []
	for i in range(1, mp):
		jt.append("p%d %.0f" % [i, join_ms[i]])
	print("BIOLAND JOINS worst ms per join: %s | modes %s | landing biomes %s | harsh landings %d" % [", ".join(PackedStringArray(jt)), modes, land_b, harsh])
	print("BIOLAND SUMMARY seeds %d landings %d | >=1 other biome within %d: %d | >=2: %d | nearest other biome median %d (p25 %d, p75 %d, max %d) | min mild share %d%% | landing ms median %.0f max %.0f | %d s" % [
		seeds.size(), n_land, NEAR, n_one, n_two, nearest_all[nearest_all.size() / 2], nearest_all[nearest_all.size() / 4],
		nearest_all[nearest_all.size() * 3 / 4], nearest_all[-1], share_lo, times[times.size() / 2], times[-1],
		(Time.get_ticks_msec() - t0) / 1000])
	quit(0)

## Nearest land tile (Euclidean, rounded) of each biome of `want` from h: {biome: tiles}. Samples on a grid
## anchored at h (8 tiles out to 400, 32 to 4000, 128 beyond), ring by ring; stops once the ring passes every
## wanted biome's best (Euclid >= Chebyshev) or rmax.
## tiles (optional): filled with {biome: Vector2i tile} of each nearest hit (tools/biomes_shots.gd shoots them).
static func nearest(g, h: Vector2i, want: Array, rmax: int, tiles: Dictionary = {}) -> Dictionary:
	var best := {}
	var left := {}
	for b in want:
		if b != Biomes.B.TEMPERATE:
			left[b] = true
	var r := 0
	while r <= rmax:
		var step := 8 if r < 400 else (32 if r < 4000 else 128)
		var stop := true
		for b in left:
			if not best.has(b) or best[b] > r:
				stop = false
		if stop:
			break
		for oy in range(-r, r + 1, step if r > 0 else 1):
			var edge := absi(oy) == r
			for ox in range(-r, r + 1, step if edge else maxi(1, 2 * r)):
				var y := h.y + oy
				if y < 0 or y >= Defs.WORLD_H:
					continue
				var v: int = g._tile2(posmod(h.x + ox, Defs.WORLD_W), y)
				var t := v >> 8
				if t == T.WATER or t == T.ICE:
					continue
				var b := v & 255
				if not left.has(b):
					continue
				var d := int(round(sqrt(float(ox * ox + oy * oy))))
				if not best.has(b) or d < best[b]:
					best[b] = d
					tiles[b] = Vector2i(posmod(h.x + ox, Defs.WORLD_W), y)
		r += step if r > 0 else 8
	return best
