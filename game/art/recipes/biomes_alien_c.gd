extends RefCounted
## Strange biomes, third part: BONE (19) and CORAL (22). BIOMES_CONTRACT.md section 8 interface (grounds, variants,
## build_variant, build, panels), discovered by game/art/biome_bake.gd by its file name.
## BONE is dry ground with the ribs and shells of huge old animals standing in it; CORAL is a sea floor that dried
## out with its fans, tubes and brain corals still on it. What stands where a tree stands is stone in both (mined).
## Size classes are the home trees' (plants.gd: 33 to 48 px wide, 62 to 75 px tall).
## Colours: each belongs to one ramp of one channel (or "fixed"), so a palette pick recolours exactly.

const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")
const Plants = preload("res://game/art/recipes/plants.gd")
const Terrain = preload("res://game/art/recipes/terrain.gd")
const Kit = preload("res://game/art/recipes/strange_kit.gd")
const ArtSet = preload("res://game/art/art_set.gd")

const BIOMES := ["bone"]
const CHANNELS := ["foliage", "ground", "water"]
const IDS := {19: "bone"}
enum { K_OPEN, K_FOREST, K_ROCK, K_SHORE, K_WATER, K_HIGH, K_ICE, K_SPARE }

static func key(b: int) -> String:
	return IDS.get(b, "")

static func grounds(b: int) -> Dictionary:
	match key(b):
		"bone":
			return _bone_grounds()
	return {}

static func ramps(biome: String) -> Dictionary:
	match biome:
		"bone":
			return _bone_ramps()
	return {}

static func variant_count(biome: String, channel: String) -> int:
	return maxi((ramps(biome).get(channel, []) as Array).size(), 1)

static func variant_name(biome: String, channel: String, v: int) -> String:
	var vs: Array = ramps(biome).get(channel, [])
	return vs[v]["name"] if v < vs.size() else ""

static func variants(b: int) -> Dictionary:
	var k := key(b)
	var out := {}
	for ch: String in CHANNELS:
		out[ch] = variant_count(k, ch) if k != "" else 0
	return out

static func rgb24(c: Color) -> int:
	return Kit.rgb24(c)

static func pal_dict(pal: int) -> Dictionary:
	return Kit.pal_dict(pal)

static func variant_map(biome: String, pal: Dictionary) -> Dictionary:
	return Kit.variant_map(ramps(biome), pal)

static func palette(biome: String) -> Dictionary:
	return Kit.palette(ramps(biome))

static func owns(biome: String, name: String) -> bool:
	return Kit.owns(biome, name)

static func build(s, seed: int) -> void:
	for k: String in BIOMES:
		_build_one(s, seed, k)

static func build_variant(s, seed: int, b: int, pal: int) -> void:
	var k := key(b)
	if k == "":
		return
	var t = ArtSet.new()
	_build_one(t, seed, k)
	Kit.pour(s, t, variant_map(k, pal_dict(pal)))

static func _build_one(s, seed: int, biome: String) -> void:
	match biome:
		"bone":
			_build_bone(s, seed)

static func panels() -> Array:
	return [_bone_panel()]

# ==================================================================================================
# BONE: chalk ground, ribs standing in rows of two and three, great shells, a little dry sage.
# ==================================================================================================

const OCHALK := [Color("#9a8a6a"), Color("#c6b893"), Color("#d2c6a5"), Color("#dcd1b3"), Color("#f0e8cf")]
const OLOAM := [Color("#5e4c3c"), Color("#8a7355"), Color("#998161"), Color("#a78f6d"), Color("#cbb68f")]
const OROCK := [Color("#3c3440"), Color("#62566a"), Color("#786a78"), Color("#90828a"), Color("#b8aca8")]
const OSAND := [Color("#a67c50"), Color("#c89c66"), Color("#d5ab74"), Color("#dfba86"), Color("#efd6a8")]
const OPOOL := [Color("#1b3440"), Color("#28505c"), Color("#356672"), Color("#4c8286"), Color("#86b0a8"), Color("#cce0d0")]
const OHIGH := [Color("#76503f"), Color("#a67c67"), Color("#b58b75"), Color("#c29a84"), Color("#dfc1ab")]
const OASH := [Color("#4e4440"), Color("#75685e"), Color("#82746a"), Color("#8f8176"), Color("#b0a294")]
const OBONE := [Color("#4b3a3c"), Color("#8c7462"), Color("#c0a988"), Color("#e6d8b6"), Color("#fbf5e0")]
const OSHELL := [Color("#4a2a36"), Color("#855650"), Color("#bd8872"), Color("#e2b89c"), Color("#f8e4ca")]
const OSAGE := [Color("#33403a"), Color("#56684e"), Color("#7f8e64"), Color("#adb685")]
const OTHORN := [Color("#3e2c2c"), Color("#5c443c"), Color("#7a5e4c"), Color("#9c8066")]

static func _bone_grounds() -> Dictionary:
	return {
		K_OPEN: ["bone_chalk", 6.0, 5.0, 4.0, OCHALK[0]],
		K_FOREST: ["bone_loam", 7.0, 5.0, 5.0, OLOAM[0]],
		K_ROCK: ["bone_rock", 3.0, 4.0, 3.0, OROCK[0]],
		K_SHORE: ["bone_shore", 2.0, 3.0, 2.0, OSAND[0]],
		K_WATER: ["bone_pool", 0.0, 0.0, 0.0, OPOOL[0]],
		K_HIGH: ["bone_shelf", 9.0, 5.0, 4.0, OHIGH[0]],
		K_SPARE: ["bone_ash", 4.0, 3.0, 3.0, OASH[0]],
	}

static func _build_bone(s, seed: int) -> void:
	s.add_ground("bone_chalk", _bo_chalk(seed + 19001))
	s.add_ground("bone_loam", _bo_loam(seed + 19002))
	s.add_ground("bone_rock", Kit.g_rock(seed + 19003, OROCK))
	s.add_ground("bone_shore", Kit.g_sand(seed + 19004, OSAND, 0.55, 0.4))
	s.add_ground("bone_pool", Kit.g_water(seed + 19005, OPOOL, 0.3))
	s.add_ground("bone_shelf", _bo_shelf(seed + 19006))
	s.add_ground("bone_ash", Kit.g_sand(seed + 19007, OASH, 0.3, 0.7))
	s.add_ground("bone_cliff", Kit.g_strata(seed + 19008, OROCK, [[11, 2], [4, 1], [9, 3], [13, 2], [5, 1], [8, 3], [9, 2], [5, 1]]))
	var w := "bio/bone/"
	for v in 3:
		Kit.add(s, w + "tree_rib%d" % v, _bo_ribs(v, seed + 19100 + v * 7))
		Kit.add(s, w + "tree_shell%d" % v, _bo_shell(v, seed + 19130 + v * 7))
	for v in 2:
		Kit.add(s, w + "tree_rib_low%d" % v, _bo_ribs_low(v))
		Kit.add(s, w + "tree_thorn%d" % v, _bo_thorn(v, seed + 19160 + v * 7))
		Kit.add(s, w + "stump%d" % v, _bo_stump(v))
	Kit.add(s, w + "tree_shell_low0", _bo_shell_low(seed + 19180))
	for v in 3:
		Kit.add(s, w + "boulder%d" % v, _bo_boulder(v, seed + 19200 + v * 7))
		Kit.add(s, w + "tuft%d" % v, Kit.stamp(OTUFTS[v], {"h": OSAGE[3], "l": OSAGE[2], "m": OSAGE[1], "d": OSAGE[0]}, Kit.SWAY))
		Kit.add(s, w + "flower%d" % v, _bo_flower(v))
	Kit.add(s, w + "bush/berries", _bo_bush(seed + 19300, true))
	Kit.add(s, w + "bush/picked", _bo_bush(seed + 19300, false))

# --- Bone grounds ---

## Chalk: quiet, with short hairline cracks and chips that catch the light.
static func _bo_chalk(seed: int) -> Image:
	var r := OCHALK
	var im := Kit.soft(seed, [r[1], r[2], r[2], r[3]], [0.13, 0.5, 0.8])
	for p: Vector2i in Kit.spread(seed + 3, 24.0):
		var x := p.x
		var y := p.y
		for i in 5 + Px.hash3(p.x, 1, seed) % 6:
			Kit.wput(im, x, y, r[1] if i % 4 else r[0])
			Kit.wput(im, x, y + 1, r[4] if i % 3 == 1 else r[3])
			x += 1
			y += [0, 0, 1, -1, 0][Px.hash3(p.x, i, seed) % 5]
	for p: Vector2i in Kit.spread(seed + 7, 13.0):
		Kit.wput(im, p.x, p.y, r[4]); Kit.wput(im, p.x + 1, p.y, r[3]); Kit.wput(im, p.x + 1, p.y + 1, r[1])
	return im

## Under the ribs: brown earth full of slivers of bone, all lying much the same way.
static func _bo_loam(seed: int) -> Image:
	var r := OLOAM
	var im := Kit.soft(seed, [r[1], r[2], r[2], r[3]], [0.24, 0.52, 0.78], 4, 8)
	for p: Vector2i in Kit.spread(seed + 3, 9.0):
		var h := Px.hash3(p.x, p.y, seed)
		if h % 4 == 0:
			for i in 4:
				Kit.wput(im, p.x + i, p.y - [0, 1, 1, 0][i], r[4] if i < 3 else r[3])
				Kit.wput(im, p.x + i, p.y - [0, 1, 1, 0][i] + 1, r[0] if i % 2 else r[1])
		else:
			Kit.wput(im, p.x, p.y, r[1]); Kit.wput(im, p.x + 1, p.y, r[0])
	return im

## High ground: flat baked clay, wide soft bands and a few pebbles.
static func _bo_shelf(seed: int) -> Image:
	var r := OHIGH
	var im := Kit.soft(seed, [r[1], r[2], r[2], r[3]], [0.22, 0.52, 0.8], 2, 6)
	for p: Vector2i in Kit.spread(seed + 5, 12.0):
		if Px.hash3(p.x, p.y, seed) % 3 == 0:
			for i in 6:
				Kit.wput(im, p.x + i, p.y, r[4] if i % 5 else r[3]); Kit.wput(im, p.x + i, p.y + 1, r[1])
		else:
			Kit.wput(im, p.x, p.y, r[4]); Kit.wput(im, p.x + 1, p.y + 1, r[0])
	return im

# --- Bone sprites ---

## One rib: rises from its foot, swings out and closes over. in_x: where the tip ends up, out: how far it swings.
static func _bo_rib(c: Image, x: float, gy: float, h: float, out: float, in_x: float, w: float, dark: int = 0) -> void:
	var L := Px.img(c.get_width(), c.get_height())
	Kit.bend(L, Vector2(x, gy), Vector2(x + out, gy - h * 0.72), Vector2(x + in_x, gy - h), w, 1.3, OBONE, 0.5, dark)
	Kit.on(c, L, P.INK_SOFT if dark == 0 else OBONE[0])

## Earth heaped up round the foot of a bone, with a blade or two of sage in it.
static func _bo_heap(c: Image, x: float, gy: float, hw: float, sd: int) -> void:
	for px in range(floori(x - hw), ceili(x + hw)):
		var u := (px + 0.5 - x) / hw
		var h := roundi((1.0 - u * u) * 3.4 + (Px.hash3(px, 3, sd) % 3) * 0.5)
		var d := roundi((1.0 - u * u) * 2.4)
		for y in range(1 - d, h):
			Px.put(c, px, int(gy) - y, OLOAM[3] if y == h - 1 and u < 0.2 else (OLOAM[2] if y > 0 else OLOAM[1]))
	for i in 3:
		var q := int(x - hw * 0.7 + i * hw * 0.62)
		Px.put(c, q, int(gy) - 4, OSAGE[2]); Px.put(c, q, int(gy) - 3, OSAGE[1]); Px.put(c, q + 1, int(gy) - 5, OSAGE[3])

## A knuckle of the backbone: a drum with a wing on each side.
static func _bo_knuckle(c: Image, x: float, y: float, r: float) -> void:
	var L := Px.img(c.get_width(), c.get_height())
	Kit.limb(L, Vector2(x - r * 1.7, y + 1.5), Vector2(x + r * 1.7, y + 1.5), 1.6, 1.6, -1.5, OBONE)
	Px.shaded_ellipse(L, x, y, r, r * 0.86, OBONE, 1, 4, true)
	Kit.on(c, L, P.INK_SOFT)

## Lead kind: ribs of something enormous. 0 a pair closing over, a smaller pair behind; 1 three in a row, all swung
## the same way; 2 a hoop that still has its backbone on top.
static func _bo_ribs(v: int, sd: int) -> Dictionary:
	var c := Px.img(100, 100)
	var gy := 86.0
	var x := 50.0
	match v:
		0:
			_bo_rib(c, x - 7, gy - 7, 52.0, -13.0, 9.0, 2.6, 1)
			_bo_rib(c, x + 17, gy - 7, 48.0, 9.0, -8.0, 2.6, 1)
			_bo_rib(c, x - 14, gy, 62.0, -14.0, 9.0, 3.6)
			_bo_rib(c, x + 13, gy, 58.0, 14.0, -7.0, 3.6)
		1:
			_bo_rib(c, x + 14, gy - 5, 44.0, 8.0, -9.0, 2.9, 1)
			_bo_rib(c, x + 1, gy - 2, 56.0, 13.0, -10.0, 3.3)
			_bo_rib(c, x - 13, gy, 64.0, 14.0, -5.0, 3.7)
		2:
			_bo_rib(c, x + 15, gy - 3, 45.0, 9.0, -10.0, 3.0)
			_bo_rib(c, x - 12, gy, 58.0, -15.0, 8.0, 3.6)
			_bo_knuckle(c, x + 11.5, gy - 46, 3.2)
			_bo_knuckle(c, x + 4.5, gy - 52, 3.9)
			_bo_knuckle(c, x - 4.0, gy - 58, 4.6)
	Kit.dusk(c, int(gy) - 26, [OBONE], 2)
	for q in ([[-14, 7.0], [13, 7.0]] if v != 1 else [[-13, 7.0], [1, 6.0], [14, 5.0]]):
		_bo_heap(c, x + q[0], gy + (1.0 if v != 1 else 1.0 - (q[0] + 13) * 0.16), q[1], sd + int(q[0]))
	return Kit.fin(c, Vector2i(50, 87), Kit.SWAY, 0, [17.0, 6.0, 3.0, 0.5])

## Knee high: ribs snapped off short.
static func _bo_ribs_low(v: int) -> Dictionary:
	var c := Px.img(60, 46)
	var gy := 36.0
	var at: Array = [[[-10, 0, 18.0, -4.0, -1.0, 3.2], [2, -1, 12.0, 3.0, 2.0, 3.0], [12, 0, 21.0, 4.0, 1.0, 3.0]],
		[[-8, -1, 22.0, -4.0, 2.0, 3.2], [6, 0, 13.0, 3.0, 3.0, 3.2]]][v]
	for q in at:
		var L := Px.img(60, 46)
		Kit.bend(L, Vector2(30 + q[0], gy + q[1]), Vector2(30 + q[0] + q[3], gy - q[2] * 0.6), Vector2(30 + q[0] + q[4], gy - q[2]), q[5], q[5] - 0.9, OBONE)
		var tx := int(30 + q[0] + q[4])                      # the broken end: a dark hollow in it
		var ty := int(gy - q[2])
		Px.tint(L, tx - 1, ty - 1, OBONE[1]); Px.tint(L, tx, ty - 1, OBONE[0]); Px.tint(L, tx, ty, OBONE[1])
		Kit.on(c, L, P.INK_SOFT)
		_bo_heap(c, 30 + q[0], gy + 1, 6.0, int(q[0]) + 40)
	Kit.dusk(c, int(gy) - 7, [OBONE], 3)
	return Kit.fin(c, Vector2i(30, 37), Kit.SWAY, 0, [15.0, 5.0, 2.0, 0.5])

## A tall wound shell: whorls that swell between dark seams, a warm band on each. Foot at gy, tip leaning by `lean`.
static func _bo_spire(c: Image, x: float, gy: float, hw: float, h: float, lean: float, sd: int) -> void:
	var L := Px.img(c.get_width(), c.get_height())
	for y in range(floori(gy - h), ceili(gy) + 1):
		var f := clampf((gy - y - 0.5) / h, 0.0, 1.0)
		var xc := x + lean * f
		var body := hw * pow(1.0 - f, 0.86) + 0.9
		for px in range(floori(xc - body - 3), ceili(xc + body + 3)):
			var u := (px + 0.5 - xc) / body
			var s := f - u * 0.045 * (1.0 - f)                             # the seams slope
			var k := -log(maxf(1.0 - s, 0.015)) / 0.36 + 0.55                # whorls shrink towards the tip
			var g := k - floorf(k)
			var fat := 0.86 + 0.2 * sin(clampf(g, 0.0, 1.0) * PI)
			if absf(u) > fat:
				continue
			var t := 3.4 - (u + 0.35) * 2.0 - absf(g - 0.6) * 1.2
			if g < 0.14:
				t = 0.0 if u > -0.55 else 1.0
			elif g > 0.8:
				t += 0.5
			elif body > 3.2 and fposmod(asin(clampf(u / fat, -1.0, 1.0)) * 2.6 + int(k) * 0.37 + sd, 1.0) < 0.3:
				t -= 1.3                                                    # ribs down each whorl
			Px.put(L, px, y, OSHELL[clampi(roundi(t), 0, 4)])
	Kit.on(c, L, P.INK_SOFT)

## A coiled shell on edge, its mouth in the ground: whorls wound by a fixed ratio, ribbed across.
static func _bo_coil(c: Image, x: float, y: float, rad: float, turn: float, ribs: int = 17) -> void:
	var L := Px.img(c.get_width(), c.get_height())
	for py in range(floori(y - rad - 1), ceili(y + rad + 1)):
		for px in range(floori(x - rad - 1), ceili(x + rad + 1)):
			var d := Vector2(px + 0.5 - x, py + 0.5 - y)
			var r := d.length() / rad
			var a := fposmod(atan2(d.y, d.x) - turn, TAU) / TAU
			var q := -log(maxf(r, 0.02)) / 0.62 - a * 0.62
			if q < 0.0:
				continue
			var g := q - floorf(q)                                         # 0 = the outer edge of this whorl, 1 = its seam
			var n := d.normalized() * (0.75 - g * 1.7)
			var t := 2.3 - n.x * 1.5 - n.y * 1.5
			if r < 0.1:
				t = 0.0
			elif g > 0.86:
				t = 0.0
			elif fposmod(a * ribs + g * 0.7, 1.0) < 0.24:
				t -= 1.1
			Px.put(L, px, py, OSHELL[clampi(roundi(t), 0, 4)])
	Kit.on(c, L, P.INK_SOFT)

## Second kind: great shells. 0 a spire, 1 a coil on edge with a small spire, 2 two spires leaning apart.
static func _bo_shell(v: int, sd: int) -> Dictionary:
	var c := Px.img(100, 96)
	var gy := 84.0
	match v:
		0:
			_bo_spire(c, 45.0, gy, 13.0, 62.0, 13.0, sd)
			_bo_spire(c, 61.0, gy + 1, 7.0, 22.0, 6.0, sd + 1)
		1:
			_bo_coil(c, 48.0, gy - 17.0, 20.0, 1.25)
			_bo_spire(c, 66.0, gy + 1, 7.5, 28.0, 4.0, sd + 1)
		2:
			_bo_spire(c, 57.0, gy - 2, 9.5, 42.0, 11.0, sd)
			_bo_spire(c, 44.0, gy, 11.5, 54.0, -9.0, sd + 1)
	Kit.dusk(c, int(gy) - 18, [OSHELL], 2)
	_bo_heap(c, 50.0, gy + 2, 17.0, sd)
	return Kit.fin(c, Vector2i(50, 86), Kit.SWAY, 0, [17.0, 6.0, 3.0, 0.5])

static func _bo_shell_low(sd: int) -> Dictionary:
	var c := Px.img(60, 46)
	_bo_coil(c, 26.0, 26.0, 10.5, 1.2, 13)
	_bo_spire(c, 41.0, 36.0, 6.0, 17.0, 4.0, sd)
	_bo_heap(c, 31.0, 37.0, 14.0, sd)
	return Kit.fin(c, Vector2i(30, 36), Kit.SWAY, 0, [14.0, 5.0, 2.0, 0.5])

## The rare one, and the only living tree: a thorn tree with two flat pads of dry sage.
static func _bo_thorn(v: int, sd: int) -> Dictionary:
	var c := Px.img(96, 96)
	var s := 1.0 if v == 0 else -1.0
	var gy := 84.0
	var L := Px.img(96, 96)
	for q in [[-8.0, 0.5], [8.0, 0.0], [2.5, 1.5]]:
		Kit.limb(L, Vector2(48, gy - 6), Vector2(48 + q[0], gy + q[1]), 2.8, 1.0, 0.0, OTHORN)
	Kit.limb(L, Vector2(48, gy), Vector2(48 - 4 * s, gy - 26), 4.0, 3.0, 3.0 * s, OTHORN)
	Kit.limb(L, Vector2(48 - 4 * s, gy - 26), Vector2(48 - 11 * s, gy - 46), 2.6, 1.6, 2.0 * s, OTHORN)
	Kit.limb(L, Vector2(48 - 4 * s, gy - 25), Vector2(48 + 11 * s, gy - 38), 2.4, 1.5, -2.0 * s, OTHORN)
	Kit.on(c, L, P.INK_SOFT)
	for q in [[11.0 * s, -40.0, 12.0, 6.0], [-9.0 * s, -52.0, 16.0, 8.0]]:
		_bo_pad(c, 48 + q[0], gy + q[1], q[2], q[3], sd + int(q[2]))
	Kit.dusk(c, int(gy) - 16, [OTHORN], 1)
	return Kit.fin(c, Vector2i(48, 85), Kit.SWAY, 0, [14.0, 5.5, 3.0, 0.5])

## A flat pad of small leaves with a ragged underside and pale thorns along the top.
static func _bo_pad(c: Image, x: float, y: float, hw: float, hh: float, sd: int) -> void:
	var L := Px.img(c.get_width(), c.get_height())
	for px in range(floori(x - hw), ceili(x + hw)):
		var u := (px + 0.5 - x) / hw
		var up := sqrt(maxf(1.0 - u * u, 0.0)) * hh + (Px.hash3(px / 2, 1, sd) % 3) - 1.0
		var low := (1.0 - u * u) * 2.0 + Px.hash3(px / 2, 2, sd) % 3
		for py in range(floori(y - up), ceili(y + low)):
			var f := (py - y + up) / maxf(up + low, 1.0)
			var t := 3.3 - f * 3.2 - u * 0.8 + (Px.noise(px, py, sd, 3.0) - 0.5) * 2.6
			Px.put(L, px, py, OSAGE[clampi(roundi(t), 0, 3)])
	Kit.on(c, L, P.INK_SOFT)

## What is left of a rib that was cut: a short pale stub with a dark hollow, earth round it.
static func _bo_stump(v: int) -> Dictionary:
	var c := Px.img(48, 32)
	var hw := 5.5 if v == 0 else 4.6
	for y in range(16, 26):
		for x in range(floori(24 - hw), ceili(24 + hw)):
			var u := (x + 0.5 - 24) / hw
			Px.put(c, x, y, OBONE[3] if u < -0.45 else (OBONE[2] if u < 0.3 else OBONE[1]))
	Px.ellipse(c, 24.0, 16.0, hw, 2.7, OBONE[4])
	Px.ellipse(c, 24.3, 16.2, hw - 2.0, 1.4, OBONE[1])
	Px.put(c, 24, 16, OBONE[0]); Px.put(c, 25, 16, OBONE[0])
	_bo_heap(c, 24.0, 26.0, 9.0, 60 + v)
	if v == 1:
		Px.rect(c, 32, 22, 5, 2, OBONE[3]); Px.rect(c, 33, 24, 5, 1, OBONE[1])       # a chip beside it
	return Kit.fin(c, Vector2i(24, 25), 0, 0, [9.0, 4.0, 1.5, 0.0])

static func _bo_boulder(v: int, sd: int) -> Dictionary:
	var c := Px.img(64, 48)
	var gy := 38.0
	var rx: float = [13.0, 12.0, 14.0][v]
	match v:
		0:
			Kit.rock(c, 32.0, gy, rx, 9.5, sd, OROCK, P.INK_SOFT)
		1:                                                   # one lost knuckle of a backbone
			var L := Px.img(64, 48)
			Kit.limb(L, Vector2(31, gy - 12), Vector2(27, gy - 21), 2.8, 1.8, 0.0, OBONE)
			Kit.limb(L, Vector2(24, gy - 7), Vector2(15, gy - 11), 2.8, 1.6, 0.0, OBONE)
			Kit.limb(L, Vector2(40, gy - 7), Vector2(48, gy - 9), 2.8, 1.6, 0.0, OBONE)
			Kit.on(c, L, P.INK_SOFT)
			var D := Px.img(64, 48)                          # the drum lies on its side: a waist, a flat pale end
			for px in range(21, 42):
				var hh := 5.6 + absf(px - 31.0) * 0.17
				for y in range(floori(gy - 6.5 - hh), ceili(gy - 6.5 + hh)):
					var u := (y + 0.5 - gy + 6.5) / hh
					Px.put(D, px, y, OBONE[4 if u < -0.62 else (3 if u < 0.0 else (2 if u < 0.55 else 1))])
			Px.ellipse(D, 41.0, gy - 6.5, 3.6, 7.4, OBONE[3])
			Px.ellipse(D, 41.6, gy - 6.0, 2.0, 4.6, OBONE[2])
			Kit.on(c, D, P.INK_SOFT)
		2:                                                   # a rock with a coil in its face
			Kit.rock(c, 32.0, gy, rx, 11.0, sd, OROCK, P.INK_SOFT)
			_bo_coil(c, 30.0, gy - 9.0, 6.4, 0.9, 9)
	return Kit.fin(c, Vector2i(32, 38), 0, 0, [rx, rx * 0.4, 2.0, 0.0])

const OTUFTS := [
	["...h.....", "h..l..h..", "l..lh.l.h", "ml.ll.l.l", ".l.lm.ml.", ".mlmmlm..", "..mdmd..."],
	[".h...h.", ".l.h.l.", "hl.l.lh", ".lmlml.", ".mlmmm.", "..ddd.."],
	["....h...", ".h..l.h.", ".l.hl.l.", "hml.lml.", ".lmlmlmh", "..mdmmm.", "...ddd.."],
]

## Flat: a small shell lying down, a dry rosette in flower, two chips of bone.
static func _bo_flower(v: int) -> Dictionary:
	var c := Px.img(26, 22)
	var g := {"h": OSHELL[4], "l": OSHELL[3], "m": OSHELL[2], "d": OSHELL[1], "k": OSHELL[0], "b": OBONE[3], "w": OBONE[4],
		"n": OBONE[2], "s": OSAGE[2], "t": OSAGE[1]}
	match v:
		0:
			Plants._stamp(c, 5, 5, ["..hhl...", ".hlmhl..", "hlkmlhl.", "lmklmhlm", ".lmmhlmd", "..dlmmd."], g)
		1:
			Plants._stamp(c, 5, 5, ["..h...s..", ".hlh.sts.", "s.h.s.h..", ".sts.hlh.", "..t...h.."], g)
		2:
			Plants._stamp(c, 5, 6, ["bw.......", ".wbn..wb.", "..nbw.bn.", "....n.n..", "..wb.....", "...n....."], g)
	return Kit.fin(c, Vector2i(11, 12), 0)

## Food: a cushion of sage with pale thorns; the berries sit in the green.
static func _bo_bush(sd: int, ripe: bool) -> Dictionary:
	var c := Px.img(52, 42)
	for q in [[-6, -10, 8.0, 5.5], [6, -11, 8.5, 6.0], [0, -7, 10.0, 6.0], [-9, -5, 6.0, 4.6], [9, -5, 6.0, 4.6]]:
		var L := Px.img(52, 42)
		Px.shaded_ellipse(L, 26.0 + q[0], 32.0 + q[1], q[2], q[3], OSAGE, 0, 3, true)
		Kit.on(c, L, P.INK_SOFT)
	for i in 14:
		var a := Px.rand01(i, 1, sd) * TAU
		var r := sqrt(Px.rand01(i, 2, sd))
		var x := int(26 + cos(a) * r * 13.0)
		var y := int(22 + sin(a) * r * 8.0)
		Px.tint(c, x, y, OBONE[3]); Px.tint(c, x + 1, y + 1, OSAGE[1])
	if ripe:
		for q in [[-9, -13], [-3, -11], [5, -15], [9, -10], [-12, -6], [0, -6], [-5, -4], [6, -5], [11, -4]]:
			Kit.berry(c, 26 + q[0], 32 + q[1])
	return Kit.fin(c, Vector2i(26, 32), 0, 0, [13.0, 5.0, 2.0, 0.0])

static func _bone_panel() -> Dictionary:
	var gr := _bone_grounds()
	var w := "bio/bone/"
	return Kit.panel("bone", "Bone fields", "strange planet", {".": gr[K_OPEN], "f": gr[K_FOREST], "r": gr[K_ROCK],
			"s": gr[K_SHORE], "~": gr[K_WATER], "^": gr[K_HIGH], "i": gr[K_WATER], "b": gr[K_SPARE]},
		{"tree": [w + "tree_rib0", w + "tree_rib1", w + "tree_rib2", w + "tree_rib_low0", w + "tree_rib_low1",
			w + "tree_shell0", w + "tree_shell1", w + "tree_shell2", w + "tree_shell_low0", w + "tree_thorn0", w + "tree_thorn1"],
			"boulder": [w + "boulder0", w + "boulder1", w + "boulder2"],
			"tuft": [w + "tuft0", w + "tuft1", w + "tuft2"], "flower": [w + "flower0", w + "flower1", w + "flower2"],
			"bush": [w + "bush/berries"]},
		{"cliff": "bone_cliff", "nomirror": ["cliff", "farmland", "bone_cliff"], "cliff_top": OHIGH[4],
			"shallow": OPOOL[3], "foam": OPOOL[5]}, 19500)

static func _bone_ramps() -> Dictionary:
	return {
		"fixed": [P.BERRY, OTHORN],
		"foliage": [
			{"name": "ivory bone", "OBONE": OBONE, "OSHELL": OSHELL, "OSAGE": OSAGE},
			{"name": "grey bone", "OBONE": Kit.hex("34363e 6c7078 a0a6a8 d0d6d2 f2f6ee"), "OSHELL": Kit.hex("2c3448 4c607c 7a94a8 aec4cc e0ecec"),
				"OSAGE": Kit.hex("3a3e2e 646440 928c50 c2b878")},
			{"name": "smoked bone", "OBONE": Kit.hex("38242a 704a3c a47a54 d0aa78 f0d8a8"), "OSHELL": Kit.hex("3a2440 664a70 987a9c c8aac4 ecd8e6"),
				"OSAGE": Kit.hex("2c3c44 4a6468 74908a a4bcae")},
		],
		"ground": [
			{"name": "chalk", "OCHALK": OCHALK, "OLOAM": OLOAM, "OROCK": OROCK, "OSAND": OSAND, "OHIGH": OHIGH, "OASH": OASH},
			{"name": "red earth", "OCHALK": Kit.hex("9c6e54 c69a7c d2a888 dcb496 f0d6ba"), "OLOAM": Kit.hex("5a3630 875444 965f4c a46c57 c89478"),
				"OROCK": Kit.hex("3a2c38 5e4a56 745c66 8c747a b49e9e"), "OSAND": Kit.hex("a87848 ce9e60 dbb072 e5c087 f4dcac"),
				"OHIGH": Kit.hex("5e3c3c 8c5e58 9c6c64 aa7a70 cca296"), "OASH": Kit.hex("48363a 6c5454 7a605e 886c68 aa8e86")},
			{"name": "grey dust", "OCHALK": Kit.hex("7c7a74 a8a69c b6b4aa c2c0b6 dedcd0"), "OLOAM": Kit.hex("48443c 6e685a 7c7666 8a8472 aea690"),
				"OROCK": Kit.hex("2e343e 4e5866 626c78 7a848e a2acb0"), "OSAND": Kit.hex("8e8266 b0a482 beb290 cabf9e e0d8ba"),
				"OHIGH": Kit.hex("5c5a60 88868c 96949a a4a2a8 c6c4c8"), "OASH": Kit.hex("3c3a3a 5e5a58 6a6664 787270 989290")},
		],
		"water": [
			{"name": "ink pool", "OPOOL": OPOOL},
			{"name": "olive pool", "OPOOL": Kit.hex("28301e 3e4a2a 526038 6c7c4a a0ac78 d8dcb4")},
			{"name": "wine pool", "OPOOL": Kit.hex("341c2c 502c42 683c54 865468 b48a94 e4ccd0")},
		],
	}
