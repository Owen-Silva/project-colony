extends RefCounted
## Code-drawn discs for the space map (ui/space_map.gd): planets, moons, suns and star dots. One art px per texture
## px, 1 px ink outline, light from the top left, flat cel tones. The look of a planet comes from what the galaxy
## says about it (kind, biomes, rings) and its seed, so the same body always gets the same disc.
## Pictures only: floats are fine here, nothing goes back to the sim. Textures are cached, at most CACHE of them.

const P = preload("res://game/art/palette.gd")
const Galaxy = preload("res://sim/space/galaxy.gd")
const Biomes = preload("res://sim/biomes/biome_defs.gd")
const Kind = Galaxy.Kind
const Star = Galaxy.Star

const CACHE := 160
const RING_OUT := 1.95               # ring edges in planet radii
const RING_IN := 1.35
const RING_TILT := 0.3
const GAS_BANDS := [
	[Color("#7d6450"), Color("#ad8f6a"), Color("#d2b78c"), Color("#eedcb4")],
	[Color("#24609a"), Color("#2f86b6"), Color("#56b3cf"), Color("#a8e6e4")],
	[Color("#8a4a3a"), Color("#c07a52"), Color("#e0a878"), Color("#f4d9b0")],
	[Color("#5a5f8c"), Color("#7f88b4"), Color("#a9b3d3"), Color("#d6def0")],
]
const SUN_TONES := [                 # edge, body, core per Galaxy.Star (twin stars: the big one)
	[Color("#a8322c"), Color("#d8553a"), Color("#f2925c")],
	[Color("#dc9e36"), Color("#ffd86b"), Color("#fff3bf")],
	[Color("#8db4da"), Color("#d5ecf7"), Color("#fff8ea")],
	[Color("#d4812e"), Color("#ffc94a"), Color("#fff3b8")],
]
const UNKNOWN_SUN := [Color("#98a6b8"), Color("#cfd8de"), Color("#fff8ea")]

static var _cache := {}
static var _works := {}              # key -> {task, out: [Image]}: planets a worker paints now (ahead)

static func _keep(key: String, im: Image) -> Texture2D:
	if _cache.size() >= CACHE:
		_cache.clear()
	var tex := ImageTexture.create_from_image(im)
	_cache[key] = tex
	return tex

static func _hash(x: int, y: int, s: int) -> int:
	return Galaxy.mix(Galaxy.mix(s, x + 4096), y + 4096)

## Smooth value noise, 0-1.
static func _noise(x: float, y: float, s: int) -> float:
	var ix := floori(x)
	var iy := floori(y)
	var fx := smoothstep(0.0, 1.0, x - ix)
	var fy := smoothstep(0.0, 1.0, y - iy)
	var a := float(_hash(ix, iy, s) % 1000) / 999.0
	var b := float(_hash(ix + 1, iy, s) % 1000) / 999.0
	var c := float(_hash(ix, iy + 1, s) % 1000) / 999.0
	var d := float(_hash(ix + 1, iy + 1, s) % 1000) / 999.0
	return lerpf(lerpf(a, b, fx), lerpf(c, d, fx), fy)

static func _in_disc(x: int, y: int, r: int) -> bool:
	return x * x + y * y <= r * r + r

## The one disc every unscanned body gets: flat grey, nothing to read from it.
static func unknown(r: int) -> Texture2D:
	var key := "u%d" % r
	if _cache.has(key):
		return _cache[key]
	var n := r + 1
	var im := Image.create_empty(n * 2 + 1, n * 2 + 1, false, Image.FORMAT_RGBA8)
	for y in range(-n, n + 1):
		for x in range(-n, n + 1):
			if _in_disc(x, y, r):
				im.set_pixel(x + n, y + n, P.STONE[2])
			elif _in_disc(x, y, n):
				im.set_pixel(x + n, y + n, P.INK)
	return _keep(key, im)

static func _planet_key(b: Dictionary, r: int) -> String:
	return "p%d_%d_%d" % [int(b.id), int(b.seed), r]

## A scanned body. `b` = Galaxy.body(id).
static func planet(b: Dictionary, r: int) -> Texture2D:
	var key := _planet_key(b, r)
	if _cache.has(key):
		return _cache[key]
	if _works.has(key):
		return _take(key)
	return _keep(key, _planet_image(b, r))

## planet(b, r) will be asked for soon: a worker paints it (a big one takes a slow machine a tenth of a second). Asking
## again is free, and puts a finished one away for planet(). true = it is ready.
static func ahead(b: Dictionary, r: int) -> bool:
	var key := _planet_key(b, r)
	if _cache.has(key):
		return true
	if _works.has(key):
		if WorkerThreadPool.is_task_completed(_works[key].task):
			_take(key)
		return _cache.has(key)
	var out := [null]
	_works[key] = {"task": WorkerThreadPool.add_task(func(): out[0] = _planet_image(b, r)), "out": out}
	return false

static func _take(key: String) -> Texture2D:
	var w: Dictionary = _works[key]
	WorkerThreadPool.wait_for_task_completion(w.task)
	_works.erase(key)
	return _keep(key, w.out[0])

## The screen that asked ahead() goes: wait for the workers and drop what they made. One that still paints when the
## program ends runs a script that is gone by then, and the program crashes.
static func settle() -> void:
	for w: Dictionary in _works.values():
		WorkerThreadPool.wait_for_task_completion(w.task)
	_works.clear()

## Any thread: it reads constants and its own arguments only.
static func _planet_image(b: Dictionary, r: int) -> Image:
	var ringed := int(b.rings) == 1
	var n := r + 1
	var hw := ceili(r * RING_OUT) + 2 if ringed else n
	var im := Image.create_empty(hw * 2 + 1, n * 2 + 1, false, Image.FORMAT_RGBA8)
	var s := int(b.seed) & 0xffffff
	for y in range(-n, n + 1):
		for x in range(-n, n + 1):
			if _in_disc(x, y, r):
				im.set_pixel(x + hw, y + n, _lit(_surface(b, float(x) / r, float(y) / r, s), float(x) / r, float(y) / r))
			elif _in_disc(x, y, n):
				im.set_pixel(x + hw, y + n, P.INK)
	if ringed:
		_draw_ring(im, r, hw, n)
	return im

## Three flat tones: a lit cap at the top left, the body, and a shaded edge at the bottom right.
static func _lit(c: Color, u: float, v: float) -> Color:
	var d := Vector2(u + 0.35, v + 0.35).length()
	if d < 0.5:
		return c.lightened(0.18)
	if d < 1.05:
		return c
	return c.darkened(0.25) if d < 1.3 else c.darkened(0.45)

static func _surface(b: Dictionary, u: float, v: float, s: int) -> Color:
	var n := _noise(u * 1.9 + 7.0, v * 1.9 + 3.0, s)
	var fine := _noise(u * 4.0 + 5.0, v * 4.0 + 9.0, s + 1)
	match int(b.kind):
		Kind.GAS:
			var tones: Array = GAS_BANDS[s % GAS_BANDS.size()]
			var band := floori((v + 1.0) * 3.5 + (n - 0.5) * 0.7 + u * 0.12)
			return tones[_hash(band, 0, s) % tones.size()]
		Kind.LAVA:
			if absf(n - 0.5) < 0.07:
				return P.FIRE[3] if absf(n - 0.5) < 0.03 else P.FIRE[2]
			return P.MOUNTAIN[1] if fine < 0.55 else P.MOUNTAIN[2]
		Kind.BARREN:
			if fine < 0.3:
				return P.MOUNTAIN[2]
			return P.MOUNTAIN[3] if n < 0.55 else P.MOUNTAIN[4]
		Kind.ICE:
			return P.ICE[1] if fine < 0.3 else (P.ICE[2] if n < 0.55 else P.ICE[3])
	var biomes: PackedByteArray = b.params.biomes
	var land := Color.hex((Biomes.map_rgb(biomes[clampi(int(_spread(n) * biomes.size()), 0, biomes.size() - 1)]) << 8) | 0xff)
	var sea := 0.62 if int(b.kind) == Kind.OCEAN else 0.38 + 0.07 * int(b.params.water)
	var h := _noise(u * 1.6 + 21.0, v * 1.6 + 13.0, s + 2) * 0.7 + fine * 0.3
	if h < sea:
		return P.WATER[2] if h < sea - 0.05 else P.WATER[3]
	return land

## Value noise bunches round the middle; this spreads it so every biome of the set shows up.
static func _spread(n: float) -> float:
	return clampf((n - 0.5) * 1.7 + 0.5, 0.0, 0.999)

static func _draw_ring(im: Image, r: int, hw: int, n: int) -> void:
	for y in range(-n, n + 1):
		for x in range(-hw, hw + 1):
			var d := Vector2(float(x), float(y) / RING_TILT).length() / r
			if d < RING_IN - 0.1 or d > RING_OUT + 0.1:
				continue
			if y < 0 and _in_disc(x, y, n):
				continue                     # the far half passes behind the planet
			var c: Color = P.SANDSTONE[3] if d < 1.62 else P.SANDSTONE[2]
			if y >= 0 and _in_disc(x, y, n) and x > 0:
				c = c.darkened(0.2)
			im.set_pixel(x + hw, y + n, c)

## The sun of a system, seen from close by. `star` -1 = its class is not known.
static func sun(star: int, r: int) -> Texture2D:
	var key := "s%d_%d" % [star, r]
	if _cache.has(key):
		return _cache[key]
	var t: Array = UNKNOWN_SUN if star < 0 else SUN_TONES[star]
	var n := r + 1
	var im := Image.create_empty(n * 2 + 1, n * 2 + 1, false, Image.FORMAT_RGBA8)
	for y in range(-n, n + 1):
		for x in range(-n, n + 1):
			if _in_disc(x, y, r):
				var d := Vector2(x, y).length() / r
				im.set_pixel(x + n, y + n, t[2] if d < 0.55 else (t[1] if d < 0.85 else t[0]))
			elif _in_disc(x, y, n):
				im.set_pixel(x + n, y + n, P.INK)
	return _keep(key, im)

## A star on the galaxy level. Unknown stars (-1) all share one pale dot.
static func dot(star: int, r: int) -> Texture2D:
	var key := "d%d_%d" % [star, r]
	if _cache.has(key):
		return _cache[key]
	var twin := star == Star.BINARY
	var n := r + 1
	var w := n * 2 + 1 + (r + 1 if twin else 0)
	var im := Image.create_empty(w, n * 2 + 1, false, Image.FORMAT_RGBA8)
	var t: Array = UNKNOWN_SUN if star < 0 else SUN_TONES[star]
	var at := [[n, r, t]]
	if twin:
		at.append([n + r + 1, maxi(r - 1, 1), SUN_TONES[Star.RED]])
	for one in at:
		for y in range(-n, n + 1):
			for x in range(-n, n + 1):
				if _in_disc(x, y, one[1]) and one[0] + x < w:
					im.set_pixel(one[0] + x, y + n, one[2][2] if x + y < 0 else one[2][1])
	for y in im.get_height():
		for x in w:
			if im.get_pixel(x, y).a > 0.0:
				continue
			for o: Vector2i in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
				var q := Vector2i(x, y) + o
				if q.x >= 0 and q.y >= 0 and q.x < w and q.y < im.get_height() and im.get_pixelv(q).a > 0.0 and im.get_pixelv(q) != P.INK:
					im.set_pixel(x, y, P.INK)
					break
	return _keep(key, im)

## The little ships by Ships.Kind, nose up: a rocket with red fins, a fighter with teal wings, a platform between its two
## glass panels (that one has no flame and no nose: draw it upright).
const CRAFT := [
	["....#....", "...#r#...", "..#rrr#..", "..#www#..", "..#wbw#..", "..#www#..", ".##www##.", "#r#www#r#", "#r#www#r#",
		"#########", "...yyy...", "...yyy...", "....y...."],
	["....#....", "...#w#...", "...#w#...", "..#wbw#..", "..#wbw#..", "..#www#..", ".#twwwt#.", ".#twwwt#.", "#ttwwwtt#",
		"#ttwwwtt#", "###yyy###", "...yyy...", "....y...."],
	["....###....", "...#sss#...", "###.#s#.###", "#g###w###g#", "#g#wwwww#g#", "#g#wlwlw#g#", "#g###w###g#", "###.#s#.###",
		"....###...."],
]

static func craft(kind: int) -> Texture2D:
	var k := clampi(kind, 0, CRAFT.size() - 1)
	var key := "craft%d" % k
	if _cache.has(key):
		return _cache[key]
	var rows: Array = CRAFT[k]
	var ink := {"#": P.INK, "r": P.HEALTH[2], "w": P.WHITE, "b": P.WATER[2], "y": P.BRASS[3], "t": P.CLOTH_TEAL[2],
		"g": P.GLASS[3], "s": P.METAL[3], "l": P.BRASS[2]}
	var im := Image.create_empty(String(rows[0]).length(), rows.size(), false, Image.FORMAT_RGBA8)
	for y in rows.size():
		for x in im.get_width():
			if ink.has(rows[y][x]):
				im.set_pixel(x, y, ink[rows[y][x]])
	return _keep(key, im)

## A little house: the home mark (7 x 7, amber with an ink edge).
static func house() -> Texture2D:
	if _cache.has("house"):
		return _cache["house"]
	var rows := ["....#....", "...#o#...", "..#ooo#..", ".#ooooo#.", "#ooooooo#", "##oo#oo##", ".#oo#oo#.", ".#######."]
	var im := Image.create_empty(9, rows.size(), false, Image.FORMAT_RGBA8)
	for y in rows.size():
		for x in 9:
			if rows[y][x] == "#":
				im.set_pixel(x, y, P.INK)
			elif rows[y][x] == "o":
				im.set_pixel(x, y, P.BRASS[3])
	return _keep("house", im)
