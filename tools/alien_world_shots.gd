extends "res://tools/biomes_shots.gd"
## The strange biomes in the REAL game: a gen 2 planet that has only ONE of them (PlanetParams.neutral([biome])), with
## the developed town on it. Per biome: the town by day (2x, 1x) and by night, the wild by day (2x, 1x) and by night,
## a shore and a cliff foot. The planet comes in the way a saved one does (params in the save text), as
## tests/test_space_worldgen.gd does it. Cloud: tools/cloud_alien_world.sh.
##   godot --path . --resolution 1920x1080 --rendering-driver opengl3 -s tools/alien_world_shots.gd -- --no-title --out=shots --biomes=14,15
## Optional: --fell (only: every other tree round the wood spot felled, goods on the ground, by day and by night),
## --pal=f,g,w (a colour variant), --panel (the build panel open, town by day), --seed=77.
## Ends with "ALIENWORLD shots: N, errors: E".

const SaveSystem = preload("res://sim/save_system.gd")
const WorldGen = preload("res://sim/world_gen.gd")
const World = preload("res://sim/world.gd")
const Params = preload("res://sim/space/planet_params.gd")
const Landing = preload("res://sim/space/landing.gd")
const Sandbox = preload("res://sim/sandbox.gd")
const NOON := Defs.DAY_TICKS * 3 / 10
const NIGHT := Defs.NIGHT_START + (Defs.DAY_TICKS - Defs.NIGHT_START) / 2

var biomes: Array = [14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26]
var pal := 0
var with_panel := false
var with_fell := false
var world_seed := 77
var _hold := NOON

func _initialize() -> void:
	seeds = []
	super._initialize()
	seeds = []
	_q = []
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--biomes="):
			biomes = Array(a.substr(9).split(",", false)).map(func(x): return int(x))
		elif a.begins_with("--pal="):
			var c := a.substr(6).split(",")
			pal = Params.pal_pack(int(c[0]), int(c[1]), int(c[2]))
		elif a.begins_with("--seed="):
			world_seed = int(a.substr(7))
		elif a == "--panel":
			with_panel = true
		elif a == "--fell":
			with_fell = true
	for b in biomes:
		_q.append({"planet": b})

func _planet(b: int):
	var p := Params.neutral(PackedByteArray([b]))
	p["pal"] = PackedByteArray([pal]) if pal else p["pal"]
	var w := World.new(world_seed, 2, PackedByteArray(), p)
	var at: Dictionary = Landing.find(w, Defs.WORLD_W / 3, Defs.WORLD_H / 2)
	print("ALIENWORLD %s landing %s" % [Biomes.KEYS[b], JSON.stringify(at)])
	var s = SimS.new()
	var spot: Vector2i = at["spot"] if at["spot"].x >= 0 else Vector2i(Defs.WORLD_W / 3, Defs.WORLD_H / 2)
	s.new_game(world_seed, spot.x, spot.y, 2)
	var d: Dictionary = JSON.parse_string(SaveSystem.to_json(s, 1))
	d["sim"]["biomes"] = p.biomes.hex_encode()
	d["sim"]["params"] = w.gen.params_to_save()
	var r = SimS.new()
	var err: String = SaveSystem.from_json(JSON.stringify(d, "", true, true), r)
	if err != "":
		print("ALIENWORLD error: load %s" % err)
	r.sun_on = false
	Sandbox.setup_new(r, "town", true)
	return r

## --pal: the view still asks for the neutral colours of every planet (chunk_renderer.gd _sync_planet), so the colour
## variant is baked here first and left as the current planet under the neutral key: the landing then takes it as is.
func _tint(world) -> void:
	var slots: PackedByteArray = world.biome_set()
	var pv := PackedByteArray()
	pv.resize(slots.size())
	pv.fill(pal)
	var p = Bake.planet(slots, pv)
	var neutral := PackedByteArray()
	neutral.resize(slots.size())
	p.pal = neutral
	print("ALIENWORLD colours %s: rows %s" % [pv.hex_encode(), p.row_pal.hex_encode()])

func _process(d: float) -> bool:
	if main != null and main.sim != null:
		main.sim.day_time = _hold
	if _q.is_empty() and _land == null and _t >= _wait:
		print("ALIENWORLD shots: %d, errors: %d" % [_shots, _errs.count])
		quit()
		return true
	if not _q.is_empty() and _land == null and _pre < 0 and _t + d >= _wait and _q[0].has("planet"):
		var b: int = _q.pop_front()["planet"]
		var land = _planet(b)
		if pal:
			_tint(land.world)
		main._attach(land)
		_land = {"seed": world_seed, "mode": "async", "start": 0.0, "n": 0, "worst": 0.0, "first": 0.0, "tail": false}
		var sp := _spots(main.sim, b)
		for i in range(sp.size() - 1, -1, -1):
			_q.push_front(sp[i])
		_t = 0.0
		_wait = 4.0
		return false
	if not _q.is_empty() and _q[0].has("time"):
		_hold = _q[0]["time"]
		_q.pop_front()
		return false
	if not _q.is_empty() and _q[0].has("fell"):
		_fell(main.sim, _q.pop_front()["fell"])
		return false
	if not _q.is_empty() and _q[0].has("open"):
		_q.pop_front()
		main.open_build()
		return false
	return super._process(d)

## Fell the wood in a chequer round a tile, lay logs, stone and food on the ground there and bring six people.
func _fell(s, at: Vector2i) -> void:
	var n := 0
	for oy in range(-6, 7):
		for ox in range(-10, 11):
			if (ox + oy) & 1 and s.world.tile(at.x + ox, at.y + oy) == Defs.Terrain.FOREST:
				s.world.set_tile(at.x + ox, at.y + oy, Defs.Terrain.STUMP)
				n += 1
	var hero := _passable_near(s, at)
	for q in [[Defs.Res.LOGS, Vector2i(3, -1)], [Defs.Res.STONE, Vector2i(-3, 1)], [Defs.Res.FOOD, Vector2i(2, 3)]]:
		s.colony.ground.drop(s.colony, q[0], 5, hero + q[1])
	var people := 0
	for a in s.colony.agents:
		if people >= 6:
			break
		var p := _passable_near(s, hero + Vector2i(-5 + people * 2, -3 + (people % 3) * 3))
		a.x = posmod(p.x, Defs.WORLD_W) * Defs.SUB + Defs.SUB / 2
		a.y = p.y * Defs.SUB + Defs.SUB / 2
		a.px = a.x
		a.py = a.y
		people += 1
	print("ALIENWORLD felled %d trees, %d people there" % [n, people])

## Places to look at: the town, the thickest wood within reach, a shore, the foot of a cliff.
func _spots(s, b: int) -> Array:
	var g = s.world.gen
	var home: Vector2i = s.colony.home
	var k: String = Biomes.KEYS[b]
	var wood := Vector2i(-1, -1)
	var best := -1
	var shore := Vector2i(-1, -1)
	var cliff := Vector2i(-1, -1)
	for r in range(5, 90):
		for i in 16:
			var a := TAU * i / 16.0
			var x := home.x + int(cos(a) * r * 8)
			var y := home.y + int(sin(a) * r * 8)
			if y < 64 or y > Defs.WORLD_H - 64:
				continue
			var t: int = g.terrain_at(x, y)
			if t == Defs.Terrain.FOREST and best < 81:
				var n := 0
				for oy in range(-4, 5):
					for ox in range(-4, 5):
						n += int(g.terrain_at(x + ox * 2, y + oy * 2) == Defs.Terrain.FOREST)
				if n > best:
					best = n
					wood = Vector2i(x, y)
			elif t == Defs.Terrain.WATER and shore.x < 0:
				for dx in [-5, 5]:
					if g.terrain_at(x + dx, y) != Defs.Terrain.WATER and g.terrain_at(x + dx, y) != Defs.Terrain.MOUNTAIN:
						shore = Vector2i(x + dx, y)
			elif t == Defs.Terrain.MOUNTAIN and cliff.x < 0:
				for dy in range(3, 9):
					var u: int = g.terrain_at(x, y + dy)
					if u != Defs.Terrain.MOUNTAIN and u != Defs.Terrain.WATER:
						cliff = Vector2i(x, y + dy)
						break
	var r: Array = [{"time": NOON}, {"spot": home, "zoom": 2.0, "tag": k + "_town_day"}, {"spot": home, "zoom": 1.0, "tag": k + "_town_day"},
		{"time": NIGHT}, {"spot": home, "zoom": 2.0, "tag": k + "_town_night"}, {"time": NOON}]
	if with_panel:
		r = [{"time": NOON}, {"open": true}, {"spot": home, "zoom": 2.0, "tag": k + "_panel"}]
		return r
	if wood.x >= 0:
		r.append_array([{"spot": wood, "zoom": 2.0, "tag": k + "_wild_day"}, {"spot": wood, "zoom": 1.0, "tag": k + "_wild_day"},
			{"time": NIGHT}, {"spot": wood, "zoom": 1.0, "tag": k + "_wild_night"}, {"time": NOON}])
	else:
		print("ALIENWORLD %s: no wood found" % k)
	if with_fell:
		var at := wood if wood.x >= 0 else home
		return [{"time": NOON}, {"fell": at}, {"spot": at, "zoom": 2.0, "tag": k + "_fell_day"}, {"time": NIGHT}, {"fell": at},
			{"spot": at, "zoom": 2.0, "tag": k + "_fell_night"}, {"spot": at, "zoom": 1.0, "tag": k + "_fell_night"}, {"time": NOON}]
	for q in [[shore, "_shore"], [cliff, "_cliff"]]:
		if q[0].x >= 0:
			r.append({"spot": q[0], "zoom": 2.0, "tag": k + q[1]})
		else:
			print("ALIENWORLD %s: no%s found" % [k, q[1]])
	return r
