extends RefCounted
## Strange biomes, fourth part: AMBER (25) and TITAN (23). BIOMES_CONTRACT.md section 8 interface (grounds, variants,
## build_variant, build, panels), discovered by game/art/biome_bake.gd by its file name.
## AMBER is a warm wood whose trees bleed resin: thick golden drops hang from them and set hard on the ground.
## TITAN is a meadow grown far too big: grass as tall as a home tree, dock leaves on red stems, one huge flower.
## Size classes are the home trees' (plants.gd: 33 to 48 px wide, 62 to 75 px tall), and the grass stands in clumps
## with gaps between the blades, so it hides a colonist no more than a home tree does.
## Colours: each belongs to one ramp of one channel (or "fixed"), so a palette pick recolours exactly.

const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")
const Plants = preload("res://game/art/recipes/plants.gd")
const Terrain = preload("res://game/art/recipes/terrain.gd")
const Kit = preload("res://game/art/recipes/strange_kit.gd")
const ArtSet = preload("res://game/art/art_set.gd")

const BIOMES := ["amber"]
const CHANNELS := ["foliage", "ground", "water"]
const IDS := {25: "amber"}
enum { K_OPEN, K_FOREST, K_ROCK, K_SHORE, K_WATER, K_HIGH, K_ICE, K_SPARE }

static func key(b: int) -> String:
	return IDS.get(b, "")

static func grounds(b: int) -> Dictionary:
	match key(b):
		"amber":
			return _amber_grounds()
	return {}

static func ramps(biome: String) -> Dictionary:
	match biome:
		"amber":
			return _amber_ramps()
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
		"amber":
			_build_amber(s, seed)

static func panels() -> Array:
	return [_amber_panel()]

# ==================================================================================================
# AMBER: weeping trees hung with golden drops, great lumps of set resin, leaf litter glazed with honey.
# ==================================================================================================

const ALITTER := [Color("#86582a"), Color("#b88438"), Color("#c49040"), Color("#d09e4c"), Color("#ecc97e")]
const ALOAM := [Color("#44281e"), Color("#6a422a"), Color("#774c30"), Color("#855838"), Color("#b98450")]
const AROCK := [Color("#26302e"), Color("#465450"), Color("#56665f"), Color("#687870"), Color("#9ca696")]
const ASHORE := [Color("#a8946c"), Color("#cfbd90"), Color("#dac99e"), Color("#e5d6ae"), Color("#f6eccc")]
const APOOL := [Color("#10302e"), Color("#1a4842"), Color("#265c52"), Color("#3f7866"), Color("#80ae88"), Color("#d4e8c0")]
const AHIGH := [Color("#4e4a2c"), Color("#736e3e"), Color("#7f7a47"), Color("#8c8752"), Color("#b8b07a")]
const AASH := [Color("#3c322c"), Color("#5e5046"), Color("#6b5c50"), Color("#78685a"), Color("#a09078")]
const ALEAF := [Color("#1c2e28"), Color("#33503a"), Color("#557244"), Color("#879a50"), Color("#bcc470")]
const AGOLD := [Color("#6e3016"), Color("#aa5c20"), Color("#d48a2c"), Color("#f0be50"), Color("#fff0b4")]
const ABARK := [Color("#2e1e20"), Color("#4c3230"), Color("#6c4a3c"), Color("#90684e"), Color("#b89070")]
const AGRASS := [Color("#5c4420"), Color("#8a6a2c"), Color("#b4943e"), Color("#dcc468")]

static func _amber_grounds() -> Dictionary:
	return {
		K_OPEN: ["amber_litter", 6.0, 5.0, 4.0, ALITTER[0]],
		K_FOREST: ["amber_loam", 7.0, 5.0, 5.0, ALOAM[0]],
		K_ROCK: ["amber_rock", 3.0, 4.0, 3.0, AROCK[0]],
		K_SHORE: ["amber_shore", 2.0, 3.0, 2.0, ASHORE[0]],
		K_WATER: ["amber_pool", 0.0, 0.0, 0.0, APOOL[0]],
		K_HIGH: ["amber_shelf", 9.0, 5.0, 4.0, AHIGH[0]],
		K_SPARE: ["amber_ash", 4.0, 3.0, 3.0, AASH[0]],
	}

static func _build_amber(s, seed: int) -> void:
	s.add_ground("amber_litter", _am_litter(seed + 25001, ALITTER, 9.0, 0.16))
	s.add_ground("amber_loam", _am_litter(seed + 25002, ALOAM, 7.0, 0.3))
	s.add_ground("amber_rock", Kit.g_rock(seed + 25003, AROCK))
	s.add_ground("amber_shore", Kit.g_sand(seed + 25004, ASHORE, 0.5, 0.4))
	s.add_ground("amber_pool", Kit.g_water(seed + 25005, APOOL, 0.3))
	s.add_ground("amber_shelf", _am_shelf(seed + 25006))
	s.add_ground("amber_ash", Kit.g_sand(seed + 25007, AASH, 0.3, 0.7))
	s.add_ground("amber_cliff", Kit.g_columns(seed + 25008, AROCK, 9))
	var w := "bio/amber/"
	for v in 3:
		Kit.add(s, w + "tree_weep%d" % v, _am_weep(v, seed + 25100 + v * 7))
		Kit.add(s, w + "tree_lump%d" % v, _am_lumps(v, seed + 25130 + v * 7))
	for v in 2:
		Kit.add(s, w + "tree_weep_low%d" % v, _am_weep_low(v, seed + 25150 + v * 7))
		Kit.add(s, w + "tree_snag%d" % v, _am_snag(v, seed + 25160 + v * 7))
		Kit.add(s, w + "stump%d" % v, _am_stump(v))
	Kit.add(s, w + "tree_lump_low0", _am_lumps(3, seed + 25180))
	for v in 3:
		Kit.add(s, w + "boulder%d" % v, _am_boulder(v, seed + 25200 + v * 7))
		Kit.add(s, w + "tuft%d" % v, Kit.stamp(ATUFTS[v], {"h": AGRASS[3], "l": AGRASS[2], "m": AGRASS[1], "d": AGRASS[0]}, Kit.SWAY))
		Kit.add(s, w + "flower%d" % v, _am_flower(v))
	Kit.add(s, w + "bush/berries", _am_bush(seed + 25300, true))
	Kit.add(s, w + "bush/picked", _am_bush(seed + 25300, false))

# --- Amber grounds ---

## Leaf litter: small leaves lying every way, `glaze` of them caught in a drop of resin that shines.
static func _am_litter(seed: int, r: Array, gap: float, glaze: float) -> Image:
	var im := Kit.soft(seed, [r[1], r[2], r[2], r[3]], [0.18, 0.5, 0.8], 4, 7)
	for p: Vector2i in Kit.spread(seed + 3, gap):
		var h := Px.hash3(p.x, p.y, seed)
		var rows: Array = [["12.", ".31", "..0"], [".21", "13.", "0.."], ["131", ".0."], [".1", "13", "10"]][h % 4]
		var up := Px.rand01(p.x, p.y, seed + 9) < glaze
		for y in rows.size():
			var row: String = rows[y]
			for x in row.length():
				if row[x] != ".":
					var k := int(row[x])
					Kit.wput(im, p.x + x, p.y + y, r[4] if up and k == 3 else r[k])
	return im

## High ground: red clay, worn smooth, a few leaves blown up on to it.
static func _am_shelf(seed: int) -> Image:
	var r := AHIGH
	var im := Kit.soft(seed, [r[1], r[2], r[2], r[3]], [0.2, 0.52, 0.8], 2, 6)
	for p: Vector2i in Kit.spread(seed + 5, 13.0):
		if Px.hash3(p.x, p.y, seed) % 3 == 0:
			for i in 5:
				Kit.wput(im, p.x + i, p.y, r[4] if i % 4 else r[3]); Kit.wput(im, p.x + i, p.y + 1, r[1])
		else:
			Kit.wput(im, p.x, p.y, r[3]); Kit.wput(im, p.x + 1, p.y, r[3]); Kit.wput(im, p.x, p.y + 1, r[1])
	return im

# --- Amber sprites ---

## A hanging drop of resin: a thread, a swelling body, one bright glint. (x, y) = where it hangs from.
static func _am_drop(c: Image, x: float, y: float, w: float, h: float) -> void:
	var L := Px.img(c.get_width(), c.get_height())
	for py in range(floori(y), ceili(y + h) + 1):
		var f := (py + 0.5 - y) / h
		if f > 1.0:
			continue
		var hw := 0.6 + w * (pow(maxf(f, 0.0), 1.7) * 1.45 if f < 0.7 else 0.79 * sqrt(maxf(1.0 - pow((f - 0.7) / 0.3, 2.0), 0.0)))
		for px in range(floori(x - hw), ceili(x + hw)):
			var u := (px + 0.5 - x) / hw
			if absf(u) > 1.0:
				continue
			var t := 2.6 - u * 1.1 - (f - 0.6) * 1.4
			Px.put(L, px, py, AGOLD[clampi(roundi(t), 1, 3)])
	if w > 1.8:                                              # light through the foot of the drop, a glint on its shoulder
		Px.tint(L, int(x + w * 0.2), int(y + h * 0.86), AGOLD[3])
		Px.tint(L, int(x - w * 0.42), int(y + h * 0.6), AGOLD[4])
		Px.tint(L, int(x - w * 0.42), int(y + h * 0.6) + 1, AGOLD[4])
	Kit.on(c, L, AGOLD[0])

## A mass of small leaves, thick at the top, with strands hanging from its underside.
static func _am_crown(c: Image, x: float, y: float, rx: float, ry: float, hang: float, sd: int) -> void:
	var L := Px.img(c.get_width(), c.get_height())
	for px in range(floori(x - rx), ceili(x + rx)):
		var u := (px + 0.5 - x) / rx
		var arc := sqrt(maxf(1.0 - u * u, 0.0))
		var top := y - arc * ry + (Px.hash3(px / 3, 1, sd) % 3) - 1.0
		var strand := 0.0 if px % 3 == 0 else hang * (0.35 + 0.65 * Px.rand01(px / 3, 2, sd))
		var low := y + arc * ry * 0.45 + strand
		for py in range(floori(top), ceili(low)):
			var f := (py - top) / maxf(ry * 1.7, 1.0)
			var t := 3.7 - f * 2.7 - u * 0.75 + (Px.noise(px, py, sd, 3.2) - 0.5) * 2.8
			if py > y + arc * ry * 0.45:
				t = 1.4 - u * 0.5 + (0.8 if px % 3 == 1 else 0.0)
			Px.put(L, px, py, ALEAF[clampi(roundi(t), 0, 4)])
	Kit.on(c, L, P.INK_SOFT)

## A trunk on splayed roots, resin running down it.
static func _am_trunk(c: Image, x: float, gy: float, top: Vector2, w: float, bow: float) -> void:
	var L := Px.img(c.get_width(), c.get_height())
	for q in [[-9.0, 0.5], [9.0, 0.0], [3.0, 1.5]]:
		Kit.limb(L, Vector2(x, gy - 6), Vector2(x + q[0], gy + q[1]), w * 0.7, 1.0, 0.0, ABARK)
	Kit.limb(L, Vector2(x, gy), top, w, w * 0.62, bow, ABARK)
	Kit.on(c, L, P.INK_SOFT)

## Resin that ran down the bark and stopped in a bead. Drawn along the trunk from y0 to y1.
static func _am_run(c: Image, x: int, y0: int, y1: int) -> void:
	for y in range(y0, y1):
		Px.tint(c, x, y, AGOLD[2]); Px.tint(c, x + 1, y, AGOLD[1])
	Px.tint(c, x - 1, y1 - 1, AGOLD[2]); Px.tint(c, x, y1 - 2, AGOLD[4]); Px.tint(c, x, y1 - 1, AGOLD[3])
	Px.tint(c, x + 1, y1 - 1, AGOLD[2]); Px.tint(c, x, y1, AGOLD[1]); Px.tint(c, x + 1, y1, AGOLD[1])

## Lead kind: a weeping tree hung with drops.
static func _am_weep(v: int, sd: int) -> Dictionary:
	var c := Px.img(96, 100)
	var gy := 86.0
	var x := 48.0
	var crowns: Array = [
		[[9, -44, 11.5, 7.0], [-9, -47, 12.0, 8.0], [1, -56, 14.0, 9.5]],
		[[-10, -40, 11.0, 7.0], [9, -48, 12.0, 8.0], [-2, -57, 13.5, 10.0]],
		[[11, -45, 10.5, 7.5], [-11, -46, 10.5, 7.5], [0, -52, 15.5, 10.5]],
	][v]
	var drops: Array = [
		[[-18, -40, 2.6, 15.0], [-7, -38, 3.4, 20.0], [6, -38, 2.4, 13.0], [16, -38, 3.2, 17.0]],
		[[-17, -34, 3.2, 16.0], [-4, -40, 2.4, 13.0], [8, -42, 3.6, 21.0], [18, -43, 2.4, 14.0]],
		[[-17, -40, 3.2, 18.0], [-8, -40, 2.2, 11.0], [9, -40, 2.6, 14.0], [18, -40, 3.4, 19.0]],
	][v]
	_am_trunk(c, x, gy, Vector2(x + [-1, 1, 0][v], gy - 46), 4.4, [3.0, -3.0, 0.5][v])
	Kit.dusk(c, int(gy) - 20, [ABARK], 1)
	_am_run(c, int(x) - 2, int(gy) - 32, int(gy) - 13)
	_am_run(c, int(x) + 1, int(gy) - 34, int(gy) - 22)
	for i in crowns.size():
		var q: Array = crowns[i]
		if i == 1:                                           # half the drops hang behind the front crown
			for j in drops.size():
				_am_drop(c, x + drops[j][0], gy + drops[j][1], drops[j][2], drops[j][3])
		_am_crown(c, x + q[0], gy + q[1], q[2], q[3], 6.0, sd + i * 5)
	return Kit.fin(c, Vector2i(48, 87), Kit.SWAY, 0, [15.0, 5.5, 3.0, 0.5])

## Knee high: a sapling bent over by its one drop.
static func _am_weep_low(v: int, sd: int) -> Dictionary:
	var c := Px.img(64, 50)
	var s := 1.0 if v == 0 else -1.0
	var gy := 40.0
	var L := Px.img(64, 50)
	Kit.limb(L, Vector2(32 - 3 * s, gy), Vector2(32 + 2 * s, gy - 18), 2.0, 1.3, 3.0 * s, ABARK)
	Kit.on(c, L, P.INK_SOFT)
	_am_drop(c, 32 + 11 * s, gy - 17, 2.8, 13.0)
	_am_crown(c, 32 + 8 * s, gy - 18, 7.0, 5.0, 3.0, sd)
	_am_crown(c, 32 - 3 * s, gy - 21, 9.0, 6.0, 4.0, sd + 3)
	return Kit.fin(c, Vector2i(32, 41), Kit.SWAY, 0, [11.0, 4.5, 2.0, 0.5])

const ABEETLE := ["..#.#..", "...#...", "#.###.#", ".#####.", "#.###.#", ".#####.", "#..#..#"]

## A lump of set resin: a tall drop standing on its broad end, clear enough to show the dark thing in its middle.
static func _am_lump(c: Image, x: float, gy: float, hw: float, h: float, lean: float, sd: int, kept: int) -> void:
	var L := Px.img(c.get_width(), c.get_height())
	for y in range(floori(gy - h), ceili(gy) + 1):
		var f := clampf((gy - y - 0.5) / h, 0.0, 1.0)
		var body := hw * pow(1.0 - f, 0.56) * (0.84 + 0.24 * sin(minf(f * 2.6, 1.0) * PI * 0.5)) + 0.7
		var xc := x + lean * f * f
		for px in range(floori(xc - body), ceili(xc + body)):
			var u := (px + 0.5 - xc) / body
			if absf(u) > 1.0:
				continue
			var t := 1.9 - u * 0.75 + (f - 0.4) * 1.1 + (Px.noise(px, y * 0.6, sd, 6.0) - 0.5) * 1.2
			if absf(u) > 0.72:                                             # the skin is darker than what shines through it
				t -= 1.1 if u > 0.0 else 0.4
			if u > -0.66 and u < -0.36 and f > 0.34 and f < 0.76:         # one long window of light
				t = 4.0 if f > 0.52 else 3.0
			Px.put(L, px, y, AGOLD[clampi(roundi(t), 0, 4)])
	var kx := int(x + lean * 0.1 + 1)
	var ky := int(gy - h * 0.36)
	match kept:
		1:                                                   # a fern leaf
			for i in 13:
				Px.tint(L, kx + i / 4, ky + 6 - i, AGOLD[0])
				if i % 3 == 1:
					for q in 3 - i / 5:
						Px.tint(L, kx + i / 4 - 1 - q, ky + 5 - i - q, AGOLD[0]); Px.tint(L, kx + i / 4 + 1 + q, ky + 5 - i - q, AGOLD[0])
		2:                                                   # a beetle
			for q in ABEETLE.size():
				var row: String = ABEETLE[q]
				for i in row.length():
					if row[i] == "#":
						Px.tint(L, kx - 3 + i, ky - 3 + q, AGOLD[0])
	Kit.on(c, L, AGOLD[0])

## Second kind: great drops that fell and set. 0 one with a fern in it, 1 two, a beetle in the taller, 2 three.
static func _am_lumps(v: int, sd: int) -> Dictionary:
	var c := Px.img(90, 90)
	var gy := 78.0
	match v:
		0:
			_am_lump(c, 57.0, gy - 2, 7.5, 22.0, 3.0, sd + 1, 0)
			_am_lump(c, 42.0, gy, 13.0, 47.0, 4.0, sd, 1)
		1:
			_am_lump(c, 37.0, gy - 2, 9.0, 29.0, -3.0, sd + 1, 0)
			_am_lump(c, 52.0, gy, 12.5, 43.0, 4.0, sd, 2)
		2:
			_am_lump(c, 46.0, gy - 4, 10.5, 49.0, -2.0, sd, 0)
			_am_lump(c, 34.0, gy, 7.5, 21.0, -2.0, sd + 1, 0)
			_am_lump(c, 57.0, gy, 9.5, 27.0, 3.0, sd + 2, 2)
		3:
			_am_lump(c, 39.0, gy, 9.0, 20.0, -2.0, sd, 0)
			_am_lump(c, 53.0, gy, 6.0, 13.0, 2.0, sd + 1, 0)
	Kit.dusk(c, int(gy) - (12 if v < 3 else 4), [AGOLD], 2)
	_am_litter_heap(c, 46.0, gy + 2, 16.0 if v < 3 else 13.0, sd)
	return Kit.fin(c, Vector2i(46, 80), Kit.SWAY, 0, [16.0 if v < 3 else 12.0, 5.5, 3.0, 0.5])

static func _am_litter_heap(c: Image, x: float, gy: float, hw: float, sd: int) -> void:
	for px in range(floori(x - hw), ceili(x + hw)):
		var u := (px + 0.5 - x) / hw
		var h := roundi((1.0 - u * u) * 3.0 + (Px.hash3(px, 3, sd) % 4) * 0.5)
		var d := roundi((1.0 - u * u) * 2.4)
		for y in range(1 - d, h):
			Px.put(c, px, int(gy) - y, ALOAM[4 if (px + y) % 5 == 0 else 3] if y == h - 1 else (ALOAM[2] if y > 0 else ALOAM[1]))

## The rare one: a dead tree holding a single enormous drop.
static func _am_snag(v: int, sd: int) -> Dictionary:
	var c := Px.img(100, 100)
	var gy := 86.0
	var s := 1.0 if v == 0 else -1.0
	var x := 50.0 - 6.0 * s
	_am_trunk(c, x, gy, Vector2(x - 3 * s, gy - 48), 4.8, 3.0 * s)
	var L := Px.img(100, 100)
	Kit.limb(L, Vector2(x - 2 * s, gy - 44), Vector2(x + 16 * s, gy - 58), 3.0, 1.8, -5.0 * s, ABARK)
	Kit.limb(L, Vector2(x + 15 * s, gy - 58), Vector2(x + 22 * s, gy - 54), 1.8, 1.0, -1.0 * s, ABARK)
	Kit.limb(L, Vector2(x - 3 * s, gy - 46), Vector2(x - 12 * s, gy - 66), 2.6, 1.0, 2.0 * s, ABARK)
	Kit.limb(L, Vector2(x - 6 * s, gy - 55), Vector2(x + 1 * s, gy - 70), 1.6, 0.8, 0.0, ABARK)
	Kit.on(c, L, P.INK_SOFT)
	Kit.dusk(c, int(gy) - 20, [ABARK], 1)
	_am_run(c, int(x) - 2, int(gy) - 38, int(gy) - 18)
	_am_drop(c, x + 17 * s, gy - 56, 7.0, 38.0)
	return Kit.fin(c, Vector2i(50, 87), Kit.SWAY, 0, [15.0, 5.5, 3.0, 0.5])

## A cut trunk, its rings pale, resin welling over the edge.
static func _am_stump(v: int) -> Dictionary:
	var c := Px.img(48, 34)
	var hw := 7.0 if v == 0 else 6.0
	var L := Px.img(48, 34)
	for q in [[-1.0, 1.0], [1.0, 0.0]]:
		Kit.limb(L, Vector2(24, 24), Vector2(24 + q[0] * (hw + 4.0), 27 + q[1]), 2.4, 1.0, 0.0, ABARK)
	for y in range(16, 28):
		for x in range(floori(24 - hw), ceili(24 + hw)):
			var u := (x + 0.5 - 24) / hw
			Px.put(L, x, y, ABARK[3] if u < -0.5 else (ABARK[2] if u < 0.25 else ABARK[1]))
	Px.ellipse(L, 24.0, 16.0, hw, 3.0, ABARK[4])
	Px.ellipse(L, 24.0, 16.0, hw - 2.0, 1.8, ABARK[3])
	Px.ellipse(L, 24.0, 16.0, hw - 4.0, 0.8, ABARK[2])
	Kit.on(c, L, P.INK_SOFT)
	_am_run(c, 21 if v == 0 else 26, 17, 24)
	return Kit.fin(c, Vector2i(24, 27), 0, 0, [9.0, 4.0, 1.5, 0.0])

static func _am_boulder(v: int, sd: int) -> Dictionary:
	var c := Px.img(64, 48)
	var gy := 38.0
	var rx: float = [13.0, 11.0, 14.0][v]
	match v:
		0:
			Kit.rock(c, 32.0, gy, rx, 9.5, sd, AROCK, P.INK_SOFT)
		1:                                                   # a nugget with a beetle in it
			_am_lump(c, 32.0, gy, rx, 19.0, 1.0, sd, 2)
			Kit.dusk(c, int(gy) - 4, [AGOLD], 2)
		2:                                                   # resin ran over this one and set
			Kit.rock(c, 32.0, gy, rx, 11.0, sd, AROCK, P.INK_SOFT)
			for q in [[24, 20, 27], [28, 18, 32], [33, 18, 25], [37, 20, 29]]:
				_am_run(c, q[0], q[1], q[2])
				_am_run(c, q[0] + 2, q[1], q[2] - 3)
	return Kit.fin(c, Vector2i(32, 38), 0, 0, [rx, rx * 0.4, 2.0, 0.0])

const ATUFTS := [
	["..h...h..", "..l..hl..", "h.lh.l..h", ".llml.lh.", ".lmlmlml.", "..mdmdm.."],
	[".h..h..", ".lh.l.h", "..lml.l", "h.mlmm.", ".lmdmm.", "..ddd.."],
	["...h..h.", "h..l.hl.", "lh.lml..", ".lmlml.h", ".mlmdml.", "..ddmd.."],
]

## Flat: a leaf caught in resin, a small gold bell, a puddle of resin.
static func _am_flower(v: int) -> Dictionary:
	var c := Px.img(26, 22)
	var g := {"a": AGOLD[0], "b": AGOLD[1], "c": AGOLD[2], "e": AGOLD[3], "w": AGOLD[4], "l": ALEAF[3], "m": ALEAF[2], "d": ALEAF[1]}
	match v:
		0:
			Plants._stamp(c, 5, 5, ["...bcc..", ".bcemcb.", "bcemlecb", "cwmlmecb", "bcedmccb", ".bbccbb."], g)
		1:
			Plants._stamp(c, 6, 4, ["..e...", ".ewc..", ".ecb.e", "l.d.ew", ".lm.cb", "..m.d.", "..dm.."], g)
		2:
			Plants._stamp(c, 5, 6, ["..bcccb..", ".bcewecb.", "bcewcccb.", ".bccccbbb", "...bb.bcb"], g)
	return Kit.fin(c, Vector2i(11, 12), 0)

## Food: a low round bush with small leaves.
static func _am_bush(sd: int, ripe: bool) -> Dictionary:
	var c := Px.img(52, 42)
	_am_crown(c, 19.0, 24.0, 9.0, 7.0, 2.0, sd)
	_am_crown(c, 34.0, 23.0, 9.5, 7.5, 2.0, sd + 3)
	_am_crown(c, 26.0, 27.0, 11.5, 9.0, 1.5, sd + 6)
	if ripe:
		for q in [[-9, -12], [-2, -14], [6, -13], [11, -10], [-12, -7], [0, -8], [-5, -5], [6, -6], [12, -5]]:
			Kit.berry(c, 26 + q[0], 32 + q[1])
	return Kit.fin(c, Vector2i(26, 32), 0, 0, [13.0, 5.0, 2.0, 0.0])

static func _amber_panel() -> Dictionary:
	var gr := _amber_grounds()
	var w := "bio/amber/"
	return Kit.panel("amber", "Amber woods", "strange planet", {".": gr[K_OPEN], "f": gr[K_FOREST], "r": gr[K_ROCK],
			"s": gr[K_SHORE], "~": gr[K_WATER], "^": gr[K_HIGH], "i": gr[K_WATER], "b": gr[K_SPARE]},
		{"tree": [w + "tree_weep0", w + "tree_weep1", w + "tree_weep2", w + "tree_weep_low0", w + "tree_weep_low1",
			w + "tree_lump0", w + "tree_lump1", w + "tree_lump2", w + "tree_lump_low0", w + "tree_snag0", w + "tree_snag1"],
			"boulder": [w + "boulder0", w + "boulder1", w + "boulder2"],
			"tuft": [w + "tuft0", w + "tuft1", w + "tuft2"], "flower": [w + "flower0", w + "flower1", w + "flower2"],
			"bush": [w + "bush/berries"]},
		{"cliff": "amber_cliff", "nomirror": ["cliff", "farmland", "amber_cliff"], "cliff_top": AHIGH[4],
			"shallow": APOOL[4], "foam": APOOL[5]}, 25500)

static func _amber_ramps() -> Dictionary:
	return {
		"fixed": [P.BERRY, ABARK],
		"foliage": [
			{"name": "honey resin", "ALEAF": ALEAF, "AGOLD": AGOLD, "AGRASS": AGRASS},
			{"name": "red resin", "ALEAF": Kit.hex("2c2a20 504a2c 7a7038 a89c4c d4cc7c"), "AGOLD": Kit.hex("5a1420 962a24 cc5232 f09058 ffdcb0"),
				"AGRASS": Kit.hex("44402a 6c6a3c 98965a c8c488")},
			{"name": "pale resin", "ALEAF": Kit.hex("1a2c36 2e4c54 4c7270 7c9e8a b4cca8"), "AGOLD": Kit.hex("5a4a1e 92803a c8b85c ece294 fffce0"),
				"AGRASS": Kit.hex("5c3428 8c5a40 b88a64 e0be98")},
		],
		"ground": [
			{"name": "honey litter", "ALITTER": ALITTER, "ALOAM": ALOAM, "AROCK": AROCK, "ASHORE": ASHORE, "AHIGH": AHIGH, "AASH": AASH},
			{"name": "russet litter", "ALITTER": Kit.hex("78402a a86440 b47048 c07e54 e2ae82"), "ALOAM": Kit.hex("3a2226 5c3a3a 684442 74504a a47e6a"),
				"AROCK": Kit.hex("2a2c38 4a4e5e 5a5e6e 6c7080 a0a2a8"), "ASHORE": Kit.hex("aa9060 d2b880 dcc48e e6d29e f6e8c0"),
				"AHIGH": Kit.hex("6e5630 9c8048 a88c54 b49a62 d8c08c"), "AASH": Kit.hex("3a3438 5a5256 665e62 72696c 9a9090")},
			{"name": "olive litter", "ALITTER": Kit.hex("5c5a28 868238 928e42 9e9a4e c8c484"), "ALOAM": Kit.hex("342c20 544a30 605538 6c6142 9c8e60"),
				"AROCK": Kit.hex("342a2a 585050 686060 7a7270 aca498"), "ASHORE": Kit.hex("a48c78 ccb49c d6c0a8 e0ccb4 f4e6d2"),
				"AHIGH": Kit.hex("64402c 90644a 9c7054 a87e60 cea986"), "AASH": Kit.hex("38382e 58584a 646454 70705e 989880")},
		],
		"water": [
			{"name": "green tea", "APOOL": APOOL},
			{"name": "dark blue", "APOOL": Kit.hex("16263c 223a54 304e6a 4a6a84 88aab4 d6e6e4")},
			{"name": "brown bog", "APOOL": Kit.hex("2a1a18 3e2822 52382c 6e503c a88c64 e4d4a8")},
		],
	}
