extends SceneTree
## BIO-VIEW screenshots of gen 2 (biome) worlds in the REAL game (main.tscn: terrain shader, objects, species,
## ambient weather, grade, HUD). Per seed: the landing, one interior spot per biome of the planet's set, two biome
## borders (bisected to the tile) at 2x and one border at 0.5x, then the same seed on gen 1 (landing) for a side by
## side. The hero is teleported to each spot; the camera follows. Cloud: tools/cloud_biomes_view.sh.
##   godot --path . --resolution 1920x1080 --rendering-driver opengl3 -s tools/biomes_shots.gd -- --no-title --out=shots
## Optional: --seeds=1,77 (default 6 seeds). Prints a "BIOSHOT" line per shot (biome under the camera, weather kind and
## particle count) and ends with "BIOSHOTS shots: N, errors: E, weather_missing: W, wrong_biome: B".

const Defs = preload("res://sim/defs.gd")
const Biomes = preload("res://sim/biomes/biome_defs.gd")
const Ambient = preload("res://game/art/ambient.gd")
const Bake = preload("res://game/art/biome_bake.gd")
const Probe = preload("res://tools/bio_landing_probe.gd")   # BIO-LANDING: nearest tile of each biome from home

class Errs extends Logger:
	var count := 0
	func _log_error(_f: String, file: String, line: int, code: String, why: String, _e: bool, kind: int,
			_bt: Array[ScriptBacktrace]) -> void:
		if kind == ERROR_TYPE_ERROR or kind == ERROR_TYPE_SCRIPT:
			count += 1
			print("BIOSHOT error: %s:%d: %s" % [file, line, why if why != "" else code])

var SimS
var main
var out := "shots"
var seeds: Array = [1, 77, 424242, 20261205, 5, 99]
var _errs := Errs.new()
var _q: Array = []          # pending actions
var _t := 0.0
var _wait := 3.0
var _shots := 0
var _wx_missing := 0
var _wrong := 0
var _land = null            # a gen 2 landing being timed until its bake is swapped in (see _track_landing)
var _pre := -1              # usec the recipe preload started (main's title screen does it), until it is done

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
		elif a.begins_with("--seeds="):
			seeds = Array(a.substr(8).split(",")).map(func(x): return int(x))
	DirAccess.make_dir_recursive_absolute(out)
	OS.add_logger(_errs)
	SimS = load("res://sim/sim.gd")
	main = load("res://main.tscn").instantiate()
	_pre = Time.get_ticks_usec()
	root.add_child(main)
	Bake.preload_recipes()                   # what the title screen does (a no-op when main already started it)
	for s in seeds:
		_q.append({"seed": s, "gen": 2})
		_q.append({"plan": s})
		_q.append({"seed": s, "gen": 1})
		_q.append({"spot": "home", "zoom": 2.0, "tag": "gen1_home"})
	if not seeds.is_empty():                 # before/after: the first seed's landing again, baked on the main thread
		_q.append({"seed": seeds[0], "gen": 2, "sync": true})

func _process(d: float) -> bool:
	if _land != null and _track_landing(d):
		return false
	if _pre >= 0:                            # a player is on the title screen while the recipes load
		if not Bake.recipes_preloaded():
			return false
		print("BIOSHOT recipes preloaded on the loader threads %.0f ms after boot" % ((Time.get_ticks_usec() - _pre) / 1000.0))
		_pre = -1
	_t += d
	if _t < _wait:
		return false
	_t = 0.0
	_wait = 0.0
	if _q.is_empty():
		print("BIOSHOTS shots: %d, errors: %d, weather_missing: %d, wrong_biome: %d" % [_shots, _errs.count, _wx_missing, _wrong])
		quit()
		return true
	var a: Dictionary = _q.pop_front()
	var s = main.sim
	if a.has("seed"):
		var sync: bool = a.get("sync", false)
		if sync:
			Bake.reset()                         # the set is cached from this seed's first landing: bake it again
			main.chunks.async_bake = false
		var t0 := Time.get_ticks_usec()
		main.start_new_game(a.seed, 0, -1, a.gen)
		var start_ms := (Time.get_ticks_usec() - t0) / 1000.0
		main.chunks.async_bake = true
		if a.gen == 2:
			_land = {"seed": a.seed, "mode": "sync" if sync else "async", "start": start_ms, "n": 0, "worst": 0.0, "first": 0.0, "tail": false}
		print("BIOSHOT world seed %d gen %d (world gen_ver %d) set %s" % [a.seed, a.gen, main.sim.world.gen_ver,
			Array(main.sim.world.biome_set()).map(func(b): return Biomes.NAMES[b])])
		_wait = 2.0
	elif a.has("plan"):
		var spots: Array = _plan(s)
		for i in range(spots.size() - 1, -1, -1):
			_q.push_front(spots[i])
	elif a.has("spot"):
		if a.spot is Vector2i:
			_hero_to(s, _passable_near(s, a.spot))
		_q.push_front({"shot": a})
		main._set_zoom(a.zoom)
		_wait = 1.8
	elif a.has("shot"):
		_shot(s, a.shot)
	return false

## Hold the queue while a gen 2 landing's bake is on the workers, then print its timings. Frame 1's delta is
## the landing frame itself (start_new_game ran in it); "worst" covers the later frames up to and including the
## one after the swap (its delta holds the swap). Returns false when done.
func _track_landing(d: float) -> bool:
	var ms := d * 1000.0
	_land.n += 1
	if _land.n == 1:
		_land.first = ms
		return true
	_land.worst = maxf(_land.worst, ms)
	if main.chunks.bake_pending():
		return true
	if not _land.tail:
		_land.tail = true
		return true
	var c = main.chunks
	print("BIOSHOT landing seed %d %s: start_new_game %.0f ms (landing frame %.0f ms); landing on the main thread %.1f ms (swap %.1f ms); bake on the workers %.0f ms, %d frames; worst frame after the landing frame %.1f ms" % [
			_land.seed, _land.mode, _land.start, _land.first, c.landing_bake_ms, c.landing_swap_ms, c.landing_wait_ms, _land.n - 2, _land.worst])
	_land = null
	_t = 0.0
	return false

## The landing, one interior spot per biome of the set (sampled every 64 tiles, the same biome 48 tiles round it),
## and borders between two different land biomes (bisected along x to the tile).
func _plan(s) -> Array:
	var g = s.world.gen
	var set_: Array = Array(s.world.biome_set())
	var found := {}
	var borders: Array = []
	var seen_pairs := {}
	var H: int = Defs.WORLD_H
	var W: int = Defs.WORLD_W
	var step := 64
	for y in range(96, H - 96, step):
		for x in range(0, W, step):
			var b: int = g.biome_at(x, y)
			if not found.has(b) and b in set_ and g.biome_at(x - 48, y) == b and g.biome_at(x + 48, y) == b \
					and g.biome_at(x, y - 48) == b and g.biome_at(x, y + 48) == b and s.world.passable(x, y):
				found[b] = Vector2i(x, y)
			var e: int = g.biome_at(x + step, y)
			if e != b and borders.size() < 3 and s.world.passable(x, y) and s.world.passable(x + step, y):
				var key := "%d-%d" % [mini(b, e), maxi(b, e)]
				if not seen_pairs.has(key):
					var lo := x
					var hi := x + step
					while hi - lo > 1:
						var m := (lo + hi) / 2
						if g.biome_at(m, y) == b:
							lo = m
						else:
							hi = m
					seen_pairs[key] = true
					borders.append([Vector2i(hi, y), "border_%s_%s" % [Biomes.KEYS[b], Biomes.KEYS[e]]])
	var r: Array = [{"spot": "home", "zoom": 2.0, "tag": "home"}, {"spot": "home", "zoom": 0.5, "tag": "home"}]
	# BIO-LANDING: the NEAREST land tile of each other biome from home (what a new player meets first)
	var home: Vector2i = s.colony.home
	var tiles := {}
	var dist: Dictionary = Probe.nearest(g, home, set_, 6000, tiles)
	var hb: int = s.world.biome(home.x, home.y)
	print("BIOSHOT home biome %s at %d,%d" % [Biomes.NAMES[hb], home.x, home.y])
	for b in set_:
		if b == hb:
			continue
		if dist.has(b):
			var t: Vector2i = tiles[b]
			print("BIOSHOT nearest %s d=%d tile %d,%d" % [Biomes.NAMES[b], dist[b], t.x, t.y])
			r.append({"spot": t, "zoom": 2.0, "tag": "nearest_" + Biomes.KEYS[b]})
		else:
			print("BIOSHOT nearest %s d=>6000 (none found)" % Biomes.NAMES[b])
	for b in set_:
		if found.has(b):
			r.append({"spot": found[b], "zoom": 2.0, "tag": "biome_" + Biomes.KEYS[b], "want": b})
		else:
			print("BIOSHOT seed %d: no interior spot for %s" % [s.seed, Biomes.NAMES[b]])
	for i in borders.size():
		r.append({"spot": borders[i][0], "zoom": 2.0, "tag": borders[i][1]})
	if not borders.is_empty():
		r.append({"spot": borders[0][0], "zoom": 0.5, "tag": borders[0][1]})
	return r

func _shot(s, a: Dictionary) -> void:
	var hx: int = floori(float(s.hero_x) / Defs.SUB)
	var hy: int = floori(float(s.hero_y) / Defs.SUB)
	var b: int = s.world.biome(hx, hy)
	var amb = main.colony_view.ambient
	var kind: String = amb.weather
	var n: int = amb._wp.size()
	var expect := ""
	if b > 0 and b < Biomes.STORM.size() and Ambient.WX.has(Biomes.STORM[b]):
		expect = Biomes.STORM[b]
	var flag := ""
	if expect != "" and (kind != expect or n == 0):
		_wx_missing += 1
		flag += " WEATHER_MISSING(expected %s)" % expect
	if a.has("want") and b != a.want:
		_wrong += 1
		flag += " WRONG_BIOME(wanted %s)" % Biomes.NAMES[a.want]
	var img: Image = root.get_texture().get_image()
	var name := "s%d_%s_z%s.png" % [s.seed, a.tag, str(a.zoom).replace(".", "")]
	img.save_png(out.path_join(name))
	_shots += 1
	print("BIOSHOT %s tile %d,%d gen %d biome %s view_biome %d weather '%s' particles %d chunks %d%s" % [name, hx, hy,
		s.world.gen_ver, Biomes.NAMES[b], Ambient.view_biome, kind, n, main.chunks.loaded_count(), flag])

func _hero_to(s, t: Vector2i) -> void:
	s.hero_x = posmod(t.x, Defs.WORLD_W) * Defs.SUB + Defs.SUB / 2
	s.hero_y = t.y * Defs.SUB + Defs.SUB / 2
	s.prev_x = s.hero_x
	s.prev_y = s.hero_y

func _passable_near(s, t: Vector2i) -> Vector2i:
	for r in 10:
		for oy in range(-r, r + 1):
			for ox in range(-r, r + 1):
				if maxi(absi(ox), absi(oy)) == r and s.world.passable(t.x + ox, t.y + oy):
					return Vector2i(t.x + ox, t.y + oy)
	return t
