extends SceneTree
## OCEANS screenshots of gen 2 worlds in the REAL game (main.tscn: terrain shader with the baked deep / shallow /
## coast look, HUD minimap). Per seed: with --overview, a whole-world image (1 px = 16 tiles, from the generator:
## deep sea, sea, lakes / rivers, land by terrain; player homes white, civ settlements red, bandit camps orange, from
## the same 6-player world the tests build); then the nearest coast to the landing at 1x and 2x, the deep-water edge
## off that coast at 0.5x, and the in-game map (0.5 px per tile) round the coast after revealing it.
## Cloud: tools/cloud_oceans_shots.sh.
##   godot --path . --resolution 1280x720 --rendering-driver opengl3 -s tools/oceans_shots.gd -- --no-title --out=shots --overview
## Optional: --seeds=1,77. Prints an "OCEANSHOT" line per shot and ends with "OCEANSHOTS shots: N, errors: E, no_coast: C".

const Defs = preload("res://sim/defs.gd")
const TO = preload("res://tests/test_oceans.gd")
const WG = preload("res://sim/world_gen.gd")
const MapView = preload("res://game/map_view.gd")

class Errs extends Logger:
	var count := 0
	func _log_error(_f: String, file: String, line: int, code: String, why: String, _e: bool, kind: int,
			_bt: Array[ScriptBacktrace]) -> void:
		if kind == ERROR_TYPE_ERROR or kind == ERROR_TYPE_SCRIPT:
			count += 1
			print("OCEANSHOT error: %s:%d: %s" % [file, line, why if why != "" else code])

const OV_STEP := 16
const LAND_COL := {
	Defs.Terrain.GRASS: Color8(110, 168, 82), Defs.Terrain.FOREST: Color8(58, 112, 60),
	Defs.Terrain.ROCK: Color8(140, 132, 120), Defs.Terrain.SAND: Color8(226, 206, 150),
	Defs.Terrain.MOUNTAIN: Color8(112, 100, 92), Defs.Terrain.ICE: Color8(232, 240, 246),
	Defs.Terrain.DIRT: Color8(150, 120, 84), Defs.Terrain.GRAVEL: Color8(160, 150, 136),
}
const DEEP_COL := Color8(30, 62, 110)
const SEA_COL := Color8(58, 112, 168)
const LAKE_COL := Color8(96, 170, 214)

var main
var out := "shots"
var seeds: Array = [1, 77, 424242]
var overview := false
var _errs := Errs.new()
var _q: Array = []
var _t := 0.0
var _wait := 3.0
var _shots := 0
var _no_coast := 0

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
		elif a.begins_with("--seeds="):
			seeds = Array(a.substr(8).split(",")).map(func(x): return int(x))
		elif a == "--overview":
			overview = true
	DirAccess.make_dir_recursive_absolute(out)
	OS.add_logger(_errs)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	for s in seeds:
		_q.append({"seed": s})
		_q.append({"plan": s})

func _process(d: float) -> bool:
	_t += d
	if _t < _wait:
		return false
	_t = 0.0
	_wait = 0.0
	if _q.is_empty():
		print("OCEANSHOTS shots: %d, errors: %d, no_coast: %d" % [_shots, _errs.count, _no_coast])
		quit()
		return true
	var a: Dictionary = _q.pop_front()
	var s = main.sim
	if a.has("seed"):
		var t0 := Time.get_ticks_usec()
		main.start_new_game(a.seed, 0, -1, 2)
		print("OCEANSHOT world seed %d gen %d: start_new_game %.0f ms" % [a.seed, main.sim.world.gen_ver,
			(Time.get_ticks_usec() - t0) / 1000.0])
		if overview:
			_overview(a.seed)
		_wait = 2.5
	elif a.has("plan"):
		var spots: Array = _plan(s)
		for i in range(spots.size() - 1, -1, -1):
			_q.push_front(spots[i])
	elif a.has("spot"):
		_hero_to(s, a.spot)
		main._set_zoom(a.zoom)
		_q.push_front({"shot": a})
		_wait = 2.0
	elif a.has("map"):
		var g = s.world.gen
		s.explore.reveal_disc(s.world, a.at.x, a.at.y, 600)
		main.zoom_out_to_map()
		main.map_view.set_zoom_index(0)
		main.map_view.center_on(float(a.at.x), float(a.at.y))
		_q.push_front({"shot": a, "close_map": true})
		_wait = 2.5
	elif a.has("shot"):
		_shot(s, a.shot)
		if a.get("close_map", false):
			main.zoom_in_from_map()
			_wait = 1.0
	return false

## The nearest coast to the landing (rings every 4 tiles, an ocean tile with dry passable land within 3 tiles), the
## deep edge straight out from it, and the map round it.
func _plan(s) -> Array:
	var g = s.world.gen
	var home: Vector2i = s.colony.home
	var coast := Vector2i(-1, -1)
	var land := Vector2i(-1, -1)
	for r in range(4, 900, 4):
		for k in range(0, 8 * r / 4):
			var p := _ring(home, r, k)
			if not g.is_ocean(p.x, p.y):
				continue
			var l := _land_near(s, p, 3)
			if l.x >= 0:
				coast = p
				land = l
				break
		if coast.x >= 0:
			break
	if coast.x < 0:
		_no_coast += 1
		print("OCEANSHOT seed %d: no coast within 900 tiles of the landing %s" % [s.seed, home])
		return [{"spot": home, "zoom": 1.0, "tag": "home"}]
	var dir := Vector2(coast - home).normalized()
	var deep := coast
	for i in range(1, 400):
		var p := coast + Vector2i((dir * float(i * 4)).round())
		if g.is_ocean(p.x, p.y) and g.cont_c(p.x, p.y) < WG.OC_DEEP:
			deep = p
			break
	print("OCEANSHOT seed %d landing %s coast %s (%d tiles) deep edge %s" % [s.seed, home, coast,
		roundi(Vector2(coast - home).length()), deep])
	return [
		{"spot": land, "zoom": 1.0, "tag": "coast"},
		{"spot": land, "zoom": 2.0, "tag": "coast"},
		{"spot": deep, "zoom": 0.5, "tag": "deep_edge"},
		{"map": true, "at": coast, "zoom": 0.5, "tag": "map"},
	]

## Point k of the square ring of radius r round c (8r/4 points, every 4 tiles).
func _ring(c: Vector2i, r: int, k: int) -> Vector2i:
	var side := 2 * r / 4
	var e := k / side
	var o := (k % side) * 4 - r
	match e:
		0: return Vector2i(c.x + o, c.y - r)
		1: return Vector2i(c.x + r, c.y + o)
		2: return Vector2i(c.x - o, c.y + r)
		_: return Vector2i(c.x - r, c.y - o)

func _land_near(s, p: Vector2i, rad: int) -> Vector2i:
	for oy in range(-rad, rad + 1):
		for ox in range(-rad, rad + 1):
			var x := p.x + ox
			var y := p.y + oy
			if s.world.passable(x, y) and not s.world.gen.is_ocean(x, y):
				return Vector2i(x, y)
	return Vector2i(-1, -1)

func _overview(sd: int) -> void:
	var t0 := Time.get_ticks_msec()
	var g = main.sim.world.gen
	var W: int = Defs.WORLD_W / OV_STEP
	var H: int = Defs.WORLD_H / OV_STEP
	var img := Image.create(W, H, false, Image.FORMAT_RGB8)
	var water := 0
	var sea := 0
	for py in H:
		for px in W:
			var x := px * OV_STEP
			var y := py * OV_STEP
			var tt: int = g.terrain_at(x, y)
			var col: Color
			if tt == Defs.Terrain.WATER:
				water += 1
				if g.is_ocean(x, y):
					sea += 1
					col = DEEP_COL if g.cont_c(x, y) < WG.OC_DEEP else SEA_COL
				else:
					col = LAKE_COL
			else:
				col = LAND_COL.get(tt, Color8(110, 168, 82))
			img.set_pixel(px, py, col)
	# markers: the 6-player world the tests build (own Sim, same seed)
	var r: Array = TO.mp_world(sd, false, 200000)
	var ms = r[0]
	for sid in ms.civs.sets:
		var st: Dictionary = ms.civs.sets[sid]
		_dot(img, st.x / OV_STEP, st.y / OV_STEP, 2, Color8(220, 40, 40))
	var camps: PackedInt64Array = ms.raids.camps
	for c in camps.size() / TO.Raids.C_N:
		_dot(img, int(camps[c * TO.Raids.C_N + TO.Raids.C_X]) / OV_STEP,
			int(camps[c * TO.Raids.C_N + TO.Raids.C_Y]) / OV_STEP, 1, Color8(255, 150, 20))
	for p in ms.players:
		_dot(img, p.colony.home.x / OV_STEP, p.colony.home.y / OV_STEP, 3, Color.WHITE)
	var name := "s%d_world_overview.png" % sd
	img.save_png(out.path_join(name))
	_shots += 1
	print("OCEANSHOT %s: sea %.1f%% of samples, inland water %.1f%%, players %d civs %d settlements %d camps %d, bad %s (%d ms)" % [
		name, 100.0 * sea / (W * H), 100.0 * (water - sea) / (W * H), r[2].players, r[2].civs, r[2].sets, r[2].camps,
		r[1], Time.get_ticks_msec() - t0])

func _dot(img: Image, cx: int, cy: int, rad: int, col: Color) -> void:
	for oy in range(-rad - 1, rad + 2):
		for ox in range(-rad - 1, rad + 2):
			var x := posmod(cx + ox, img.get_width())
			var y := cy + oy
			if y < 0 or y >= img.get_height():
				continue
			var edge := maxi(absi(ox), absi(oy)) == rad + 1
			img.set_pixel(x, y, Color.BLACK if edge else col)

func _shot(s, a: Dictionary) -> void:
	var hx: int = floori(float(s.hero_x) / Defs.SUB)
	var hy: int = floori(float(s.hero_y) / Defs.SUB)
	var img: Image = root.get_texture().get_image()
	var name := "s%d_%s_z%s.png" % [s.seed, a.tag, str(a.zoom).replace(".", "")]
	img.save_png(out.path_join(name))
	_shots += 1
	var g = s.world.gen
	print("OCEANSHOT %s tile %d,%d ocean %s deep %s map %s chunks %d" % [name, hx, hy, g.is_ocean(hx, hy),
		g.cont_c(hx, hy) < WG.OC_DEEP, main.map_view.visible, main.chunks.loaded_count()])

func _hero_to(s, t: Vector2i) -> void:
	s.hero_x = posmod(t.x, Defs.WORLD_W) * Defs.SUB + Defs.SUB / 2
	s.hero_y = t.y * Defs.SUB + Defs.SUB / 2
	s.prev_x = s.hero_x
	s.prev_y = s.hero_y
