extends SceneTree
## Lane look-lk3: terrain and water shots in the REAL game (main.tscn, the terrain shader), for the BEFORE / AFTER
## contact sheet. Needs a display (cloud: --display, xvfb + llvmpipe). Per gen 2 seed (default 18: it rolls all 14
## home biomes): the landing, one interior spot per biome of the set, a stone (ROCK) patch near home, a river / lake,
## the nearest coast and open sea (shallow to deep at 1x, the deep edge at 0.5x). Per gen 1 seed (default 77, the
## look_shots world): the landing (plain grass), stone, a river / lake. 2x spots are shot at noon and at midnight,
## 0.5x / 1x spots at noon. The sim is paused for each shot.
##   godot --path . --resolution 1280x720 --rendering-driver opengl3 -s tools/look_lk3_sheet.gd -- --no-title --out=DIR
## Optional: --seeds=18,1 (gen 2), --seeds1=77 (gen 1; --seeds1= for none). Prints one "LK3SHOT <file> ..." line per
## shot and ends with "LK3SHOTS shots: N, errors: E, missing: M" (missing = a spot kind with no tile found).
## Cloud: tools/cloud_look_lk3_sheet.sh.

const Defs = preload("res://sim/defs.gd")
const Biomes = preload("res://sim/biomes/biome_defs.gd")
const WG = preload("res://sim/world_gen.gd")
const T = Defs.Terrain

class Errs extends Logger:
	var count := 0
	func _log_error(_f: String, file: String, line: int, code: String, why: String, _e: bool, kind: int,
			_bt: Array[ScriptBacktrace]) -> void:
		if kind == ERROR_TYPE_ERROR or kind == ERROR_TYPE_SCRIPT:
			count += 1
			print("LK3SHOT error: %s:%d: %s" % [file, line, why if why != "" else code])

var main
var out := "shots"
var seeds2: Array = [18]
var seeds1: Array = [77]
var _errs := Errs.new()
var _q: Array = []
var _t := 0.0
var _wait := 3.0
var _shots := 0
var _missing := 0
var _pre := ""

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
		elif a.begins_with("--seeds="):
			seeds2 = _ints(a.substr(8))
		elif a.begins_with("--seeds1="):
			seeds1 = _ints(a.substr(9))
	DirAccess.make_dir_recursive_absolute(out)
	OS.add_logger(_errs)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	for s in seeds1:
		_q.append({"seed": s, "gen": 1})
		_q.append({"plan": s})
	for s in seeds2:
		_q.append({"seed": s, "gen": 2})
		_q.append({"plan": s})

static func _ints(v: String) -> Array:
	return Array(v.split(",", false)).map(func(x): return int(x))

func _process(d: float) -> bool:
	_t += d
	if _t < _wait:
		return false
	if main.chunks != null and main.chunks.bake_pending():
		return false
	_t = 0.0
	_wait = 0.0
	if _q.is_empty():
		print("LK3SHOTS shots: %d, errors: %d, missing: %d" % [_shots, _errs.count, _missing])
		quit()
		return true
	var a: Dictionary = _q.pop_front()
	var s = main.sim
	if a.has("seed"):
		main.start_new_game(a.seed, 0, -1, a.gen)
		_pre = "g%ds%d" % [a.gen, a.seed]
		print("LK3SHOT world seed %d gen %d set %s" % [a.seed, main.sim.world.gen_ver,
			Array(main.sim.world.biome_set()).map(func(b): return Biomes.KEYS[b])])
		_wait = 2.5
	elif a.has("plan"):
		var spots: Array = _plan(s)
		for i in range(spots.size() - 1, -1, -1):
			_q.push_front(spots[i])
	elif a.has("spot"):
		_hero_to(s, a.spot)
		main.set_hand("")
		s.day_time = Defs.NIGHT_START + (Defs.DAY_TICKS - Defs.NIGHT_START) / 2 if a.night else Defs.NIGHT_START / 2
		s.paused = true
		main._set_zoom(a.zoom)
		_q.push_front({"shot": a})
		_wait = 1.6
	elif a.has("shot"):
		_shot(s, a.shot)
	return false

## Every spot kind: [tag, tile, zooms]; 2x is shot at noon and midnight, the rest at noon.
func _plan(s) -> Array:
	var home: Vector2i = s.colony.home
	var kinds: Array = [["home", home, [2.0, 0.5]]]
	var g = s.world.gen
	var gen2: bool = s.world.gen_ver >= 2
	if gen2:
		var found := _interiors(s)
		for b in Array(s.world.biome_set()):
			if found.has(b):
				kinds.append(["biome_" + Biomes.KEYS[b], found[b], [2.0, 0.5]])
			else:
				print("LK3SHOT %s: no interior spot for %s" % [_pre, Biomes.KEYS[b]])
	kinds.append(["stone", _near(s, home, 600, _is_stone), [2.0, 1.0]])
	kinds.append(["river", _near(s, home, 900, _is_river), [2.0, 1.0]])
	if gen2:
		var coast := _near(s, home, 900, _is_coast)
		kinds.append(["coast", coast, [2.0, 1.0]])
		var deep := Vector2i(-1, -1)
		if coast.x >= 0:
			var dir := Vector2(coast - home).normalized()
			for i in range(1, 400):
				var p := coast + Vector2i((dir * float(i * 4)).round())
				if g.is_ocean(p.x, p.y) and g.cont_c(p.x, p.y) < WG.OC_DEEP:
					deep = p
					break
		kinds.append(["sea", (coast + deep) / 2 if deep.x >= 0 else Vector2i(-1, -1), [1.0, 2.0]])
		kinds.append(["deep", deep, [0.5]])
	var r: Array = []
	for k in kinds:
		if k[1].x < 0:
			_missing += 1
			print("LK3SHOT %s: no %s tile found" % [_pre, k[0]])
			continue
		print("LK3SHOT %s spot %s tile %d,%d" % [_pre, k[0], k[1].x, k[1].y])
		for z in k[2]:
			r.append({"spot": k[1], "zoom": z, "tag": k[0], "night": false})
			if z == 2.0:
				r.append({"spot": k[1], "zoom": z, "tag": k[0], "night": true})
	return r

## One interior tile per biome of the set (sampled every 64 tiles, the same biome 48 tiles round it): biomes_shots.
func _interiors(s) -> Dictionary:
	var g = s.world.gen
	var set_: Array = Array(s.world.biome_set())
	var found := {}
	for y in range(96, Defs.WORLD_H - 96, 64):
		for x in range(0, Defs.WORLD_W, 64):
			var b: int = g.biome_at(x, y)
			if not found.has(b) and b in set_ and g.biome_at(x - 48, y) == b and g.biome_at(x + 48, y) == b \
					and g.biome_at(x, y - 48) == b and g.biome_at(x, y + 48) == b and s.world.passable(x, y):
				found[b] = Vector2i(x, y)
	return found

## The nearest tile (square rings every 2 tiles round c) where f says yes.
func _near(s, c: Vector2i, rmax: int, f: Callable) -> Vector2i:
	for r in range(2, rmax, 2):
		for k in range(0, 8 * r / 2):
			var p := _ring(c, r, k)
			if f.call(s, p):
				return p
	return Vector2i(-1, -1)

func _ring(c: Vector2i, r: int, k: int) -> Vector2i:
	var side := r
	var e := k / side
	var o := (k % side) * 2 - r
	match e:
		0: return Vector2i(c.x + o, c.y - r)
		1: return Vector2i(c.x + r, c.y + o)
		2: return Vector2i(c.x - o, c.y + r)
		_: return Vector2i(c.x - r, c.y - o)

func _tt(s, x: int, y: int) -> int:
	return s.world.terrain_peek(x, y)

## A 7 x 7 patch of ROCK ground.
func _is_stone(s, p: Vector2i) -> bool:
	if _tt(s, p.x, p.y) != T.ROCK:
		return false
	for oy in range(-3, 4):
		for ox in range(-3, 4):
			if _tt(s, p.x + ox, p.y + oy) != T.ROCK:
				return false
	return true

## Inland water (not ocean) with dry land 3-6 tiles off on both sides along x or along y: a river or a narrow lake.
func _is_river(s, p: Vector2i) -> bool:
	if _tt(s, p.x, p.y) != T.WATER or s.world.gen.is_ocean(p.x, p.y):
		return false
	for ax in [Vector2i(1, 0), Vector2i(0, 1)]:
		var a := false
		var b := false
		for i in range(3, 7):
			a = a or _dry(s, p + ax * i)
			b = b or _dry(s, p - ax * i)
		if a and b:
			return true
	return false

func _dry(s, p: Vector2i) -> bool:
	var t := _tt(s, p.x, p.y)
	return t != T.WATER and t != T.MOUNTAIN and t != T.ICE

## An ocean tile with dry land 2-3 tiles off (the camera sits on the waterline).
func _is_coast(s, p: Vector2i) -> bool:
	if not s.world.gen.is_ocean(p.x, p.y):
		return false
	for d in [Vector2i(3, 0), Vector2i(-3, 0), Vector2i(0, 3), Vector2i(0, -3)]:
		if _dry(s, p + d):
			return true
	return false

func _shot(s, a: Dictionary) -> void:
	var img: Image = root.get_texture().get_image()
	var name := "%s_%s_z%s_%s.png" % [_pre, a.tag, str(a.zoom).replace(".", ""), "night" if a.night else "day"]
	img.save_png(out.path_join(name))
	_shots += 1
	print("LK3SHOT %s tile %d,%d biome %s terrain %d chunks %d" % [name, a.spot.x, a.spot.y,
		Biomes.KEYS[s.world.biome(a.spot.x, a.spot.y)], _tt(s, a.spot.x, a.spot.y), main.chunks.loaded_count()])

func _hero_to(s, t: Vector2i) -> void:
	s.hero_x = posmod(t.x, Defs.WORLD_W) * Defs.SUB + Defs.SUB / 2
	s.hero_y = t.y * Defs.SUB + Defs.SUB / 2
	s.prev_x = s.hero_x
	s.prev_y = s.hero_y
	if "explore" in s and s.explore != null:   # a far spot is still fog: mark the whole view explored
		s.explore.reveal_disc(s.world, posmod(t.x, Defs.WORLD_W), t.y, 72)
