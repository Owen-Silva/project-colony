extends SceneTree
## Lane small-10, point 5: the decoration's rain and snow beside live weather. A jungle and a snow land with live weather
## on (clear, rain or snow, storm), and the same jungle in a world without live weather.
##   godot --path . --resolution 1280x720 --rendering-driver opengl3 -s tools/qa/small10_wx_shots.gd --no-title -- --out=shots
## A line "S10 WX" per picture; BAD where the decoration rains or snows although live weather is on, or where the world
## without live weather lost its own; ends with "S10 WX DONE pictures N bad N".

const Defs = preload("res://sim/defs.gd")
const Biomes = preload("res://sim/biomes/biome_defs.gd")
const Weather = preload("res://sim/weather.gd")
const Probe = preload("res://tools/bio_landing_probe.gd")
const REAL := ["rain", "downpour", "snow", "blizzard", "sandstorm", "fog"]
const SEEDS := [1, 77, 424242, 20261205, 5, 99, 7, 8, 9, 10]

var SimS
var main
var out := "shots"
var _todo := {"jungle": [3], "snow": [5, 6]}
var _q: Array = []
var _seed_i := 0
var _t := 0.0
var _wait := 3.0
var _n := 0
var _bad := 0

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
	DirAccess.make_dir_recursive_absolute(out)
	SimS = load("res://sim/sim.gd")
	main = load("res://main.tscn").instantiate()
	root.add_child(main)

func _process(d: float) -> bool:
	_t += d
	if _t < _wait or (main.chunks != null and main.chunks.bake_pending()):
		return false
	_t = 0.0
	_wait = 0.1
	if not _q.is_empty():
		_step(_q.pop_front())
		return false
	if _todo.is_empty() or _seed_i >= SEEDS.size():
		if not _todo.is_empty():
			_bad += 1
			print("S10 WX BAD no land found for %s" % [_todo.keys()])
		print("S10 WX DONE pictures %d bad %d" % [_n, _bad])
		quit()
		return true
	_plan(SEEDS[_seed_i])
	_seed_i += 1
	return false

func _start(seed: int, live: bool) -> void:
	SimS.weather_new_worlds = live
	main.start_new_game(seed, 0, -1, 2)
	_wait = 2.0

func _plan(seed: int) -> void:
	_start(seed, true)
	var s = main.sim
	var tiles := {}
	Probe.nearest(s.world.gen, s.colony.home, Array(s.world.biome_set()), 6000, tiles)
	for land: String in _todo.keys():
		for b: int in _todo[land]:
			if not tiles.has(b):
				continue
			var at := _inside(s, tiles[b], b)
			for w in [["clear", Weather.CLEAR, 0], ["wet", Weather.RAIN if land == "jungle" else Weather.SNOW, 2], ["storm", Weather.RAIN if land == "jungle" else Weather.SNOW, 3]]:
				_q.append({"go": at, "force": w})
				_q.append({"shot": "%s_live_%s" % [land, w[0]], "biome": b, "want": w})
			_q.append({"start": seed})
			_q.append({"go": at})
			_q.append({"shot": "%s_no_live" % land, "biome": b})
			_q.append({"start": seed, "live": true})
			_todo.erase(land)
			break

## A tile with the same land round it, near `at`.
func _inside(s, at: Vector2i, b: int) -> Vector2i:
	for r in range(0, 400, 8):
		for oy in range(-r, r + 1, 8):
			for ox in range(-r, r + 1, 8):
				if maxi(absi(ox), absi(oy)) != r:
					continue
				var p := at + Vector2i(ox, oy)
				if p.y < 40 or p.y > Defs.WORLD_H - 40 or not s.world.passable(p.x, p.y):
					continue
				var ok := true
				for o in [Vector2i(0, 0), Vector2i(-24, 0), Vector2i(24, 0), Vector2i(0, -16), Vector2i(0, 16)]:
					ok = ok and s.world.biome(posmod(p.x + o.x, Defs.WORLD_W), p.y + o.y) == b
				if ok:
					return p
	return at

func _step(a: Dictionary) -> void:
	var s = main.sim
	if a.has("start"):
		_start(a.start, a.get("live", false))
	elif a.has("go"):
		s.hero_x = posmod(a.go.x, Defs.WORLD_W) * Defs.SUB + Defs.SUB / 2
		s.hero_y = a.go.y * Defs.SUB + Defs.SUB / 2
		s.prev_x = s.hero_x
		s.prev_y = s.hero_y
		main._set_zoom(2.0)
		if a.has("force"):
			Weather.force(s, a.force[1], a.go.x, a.go.y, 1000000, a.force[2])
		_wait = 6.0
	else:
		var hx: int = floori(float(s.hero_x) / Defs.SUB)
		var hy: int = floori(float(s.hero_y) / Defs.SUB)
		var amb = main.colony_view.ambient
		var env: int = Weather.cell_at(s, hx, hy) if s.weather_on else -1
		var bad := ""
		if s.world.biome(hx, hy) != a.biome:
			bad += " BAD(land is %s)" % Biomes.NAMES[s.world.biome(hx, hy)]
		if a.has("want"):
			if not s.weather_on or (env & 7) != a.want[1] or ((env >> 3) & 3) != a.want[2]:
				bad += " BAD(weather here is %d)" % env
			if amb.weather in REAL:
				bad += " BAD(the decoration draws %s)" % amb.weather
			if amb.storm != (a.want[0] == "storm"):
				bad += " BAD(storm %s)" % amb.storm
		elif s.weather_on or amb.weather != Biomes.STORM[a.biome] or amb._wp.is_empty():
			bad += " BAD(own weather lost)"
		root.get_texture().get_image().save_png(out.path_join("wx_%s.png" % a.shot))
		_n += 1
		_bad += 1 if bad != "" else 0
		print("S10 WX %s seed %d tile %d,%d live %s env %d decoration '%s' bits %d birds held %s%s" % [a.shot, s.seed, hx, hy, s.weather_on, env, amb.weather, amb._wp.size(), amb.night, bad])
