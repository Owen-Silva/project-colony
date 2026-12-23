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

const BIOMES := ["amber", "titan"]
const CHANNELS := ["foliage", "ground", "water"]
const IDS := {25: "amber", 23: "titan"}
enum { K_OPEN, K_FOREST, K_ROCK, K_SHORE, K_WATER, K_HIGH, K_ICE, K_SPARE }

static func key(b: int) -> String:
	return IDS.get(b, "")

static func grounds(b: int) -> Dictionary:
	match key(b):
		"amber":
			return _amber_grounds()
		"titan":
			return _titan_grounds()
	return {}

static func ramps(biome: String) -> Dictionary:
	match biome:
		"amber":
			return _amber_ramps()
		"titan":
			return _titan_ramps()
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
		"titan":
			_build_titan(s, seed)

static func panels() -> Array:
	return [_amber_panel(), _titan_panel()]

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

## High ground: dry moss, worn smooth, a few leaves blown up on to it.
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
	Kit.limb(L, Vector2(32 - 3 * s, gy), Vector2(32 + 2 * s, gy - 15), 2.0, 1.3, 3.0 * s, ABARK)
	Kit.on(c, L, P.INK_SOFT)
	_am_drop(c, 32 + 11 * s, gy - 14, 2.6, 11.0)
	_am_crown(c, 32 + 8 * s, gy - 15, 7.0, 4.6, 3.0, sd)
	_am_crown(c, 32 - 3 * s, gy - 18, 9.0, 5.6, 4.0, sd + 3)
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
	return Kit.fin(c, Vector2i(11, c.get_used_rect().end.y), 0)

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

# ==================================================================================================
# TITAN: a meadow seen by an ant. Clumps of grass as tall as home trees, dock leaves on red stems, one huge flower.
# ==================================================================================================

const TMOSS := [Color("#2e5a4a"), Color("#4a7c62"), Color("#56886c"), Color("#629478"), Color("#8cb694")]
const TEARTH := [Color("#3a2e34"), Color("#5a4a48"), Color("#665552"), Color("#72605c"), Color("#9c8a78")]
const TROCK := [Color("#3c3a4c"), Color("#5e5c70"), Color("#6e6c80"), Color("#7e7c90"), Color("#b0aeb8")]
const TSHORE := [Color("#9c8a60"), Color("#c6b684"), Color("#d0c292"), Color("#dccfa4"), Color("#f0e8c8")]
const TPOOL := [Color("#16304e"), Color("#20486a"), Color("#2e5e80"), Color("#4a7c98"), Color("#8cb8c0"), Color("#dcf0ea")]
const THIGH := [Color("#5a5c30"), Color("#868a4c"), Color("#929658"), Color("#9ea466"), Color("#c6cc94")]
const TASH := [Color("#34363a"), Color("#545654"), Color("#61645f"), Color("#6f726b"), Color("#9a9c90")]
const TBLADE := [Color("#1a3a34"), Color("#2c5e48"), Color("#4a8a54"), Color("#82b45c"), Color("#c4dc84")]
const TDOCK := [Color("#20343a"), Color("#30544e"), Color("#466e58"), Color("#6e9262"), Color("#aabe82")]
const TSTEM := [Color("#40182a"), Color("#742c3a"), Color("#a44a48"), Color("#cc7c64"), Color("#eeb48c")]
const TPETAL := [Color("#5e2244"), Color("#a03e60"), Color("#d46a7c"), Color("#f2a09a"), Color("#ffdcc8")]
const TSEED := [Color("#6a4420"), Color("#a87430"), Color("#dcae4c"), Color("#f8e294")]
const TFLUFF := [Color("#64747c"), Color("#9cacac"), Color("#d0d8ce"), Color("#f6f6e8")]

static func _titan_grounds() -> Dictionary:
	return {
		K_OPEN: ["titan_moss", 6.0, 5.0, 4.0, TMOSS[0]],
		K_FOREST: ["titan_earth", 7.0, 5.0, 5.0, TEARTH[0]],
		K_ROCK: ["titan_rock", 3.0, 4.0, 3.0, TROCK[0]],
		K_SHORE: ["titan_shore", 2.0, 3.0, 2.0, TSHORE[0]],
		K_WATER: ["titan_pool", 0.0, 0.0, 0.0, TPOOL[0]],
		K_HIGH: ["titan_down", 9.0, 5.0, 4.0, THIGH[0]],
		K_SPARE: ["titan_ash", 4.0, 3.0, 3.0, TASH[0]],
	}

static func _build_titan(s, seed: int) -> void:
	s.add_ground("titan_moss", _ti_moss(seed + 23001))
	s.add_ground("titan_earth", _ti_earth(seed + 23002))
	s.add_ground("titan_rock", Kit.g_rock(seed + 23003, TROCK, 17, 0.2))
	s.add_ground("titan_shore", Kit.g_sand(seed + 23004, TSHORE, 0.4, 0.6))
	s.add_ground("titan_pool", Kit.g_water(seed + 23005, TPOOL, 0.35))
	s.add_ground("titan_down", _ti_down(seed + 23006))
	s.add_ground("titan_ash", Kit.g_sand(seed + 23007, TASH, 0.3, 0.7))
	s.add_ground("titan_cliff", Kit.g_columns(seed + 23008, TROCK, 12))
	var w := "bio/titan/"
	for v in 3:
		Kit.add(s, w + "tree_blade%d" % v, _ti_grass(v, seed + 23100 + v * 7))
		Kit.add(s, w + "tree_dock%d" % v, _ti_dock(v, seed + 23130 + v * 7))
	for v in 2:
		Kit.add(s, w + "tree_blade_low%d" % v, _ti_sprouts(v, seed + 23150 + v * 7))
		Kit.add(s, w + "tree_dock_low%d" % v, _ti_dock_low(v))
		Kit.add(s, w + "tree_bloom%d" % v, _ti_bloom(v, seed + 23160 + v * 7))
		Kit.add(s, w + "stump%d" % v, _ti_stump(v))
	for v in 3:
		Kit.add(s, w + "boulder%d" % v, _ti_boulder(v, seed + 23200 + v * 7))
		Kit.add(s, w + "tuft%d" % v, Kit.stamp(TTUFTS[v], {"h": TBLADE[4], "l": TBLADE[3], "m": TBLADE[2], "d": TBLADE[1]}, Kit.SWAY))
		Kit.add(s, w + "flower%d" % v, _ti_flower(v))
	Kit.add(s, w + "bush/berries", _ti_bush(seed + 23300, true))
	Kit.add(s, w + "bush/picked", _ti_bush(seed + 23300, false))

# --- Titan grounds ---

## Moss as a carpet of round cushions, a clover leaf here and there.
static func _ti_moss(seed: int) -> Image:
	var r := TMOSS
	var im := Kit.soft(seed, [r[1], r[2], r[2], r[3]], [0.2, 0.5, 0.8], 4, 6)
	for p: Vector2i in Kit.spread(seed + 3, 8.0):
		var h := Px.hash3(p.x, p.y, seed) % 9
		if h == 0:                                            # three round leaves
			for q in [[1, 0, 3], [0, 1, 3], [1, 1, 2], [2, 1, 3], [3, 1, 2], [0, 2, 2], [1, 2, 0], [2, 2, 2], [1, 3, 0]]:
				Kit.wput(im, p.x + q[0], p.y + q[1], r[q[2]])
		elif h < 5:                                           # the lit edge of a cushion, its foot dark
			for i in 3 + h % 2:
				Kit.wput(im, p.x + i, p.y, r[3])
				Kit.wput(im, p.x + i, p.y + 1, r[1])
		else:
			Kit.wput(im, p.x, p.y, r[1])
	return im

## Under the grass: dark crumbs of earth, pale root hairs.
static func _ti_earth(seed: int) -> Image:
	var r := TEARTH
	var im := Kit.soft(seed, [r[1], r[2], r[2], r[3]], [0.22, 0.5, 0.8], 3, 5)
	for p: Vector2i in Kit.spread(seed + 3, 7.0):
		var h := Px.hash3(p.x, p.y, seed) % 6
		if h == 0:
			for i in 6:
				Kit.wput(im, p.x + i, p.y + [0, 0, 1, 1, 0, 1][i], r[4] if i < 3 else r[3])
		elif h < 4:
			Kit.wput(im, p.x, p.y, r[3]); Kit.wput(im, p.x + 1, p.y, r[3])
			Kit.wput(im, p.x, p.y + 1, r[0]); Kit.wput(im, p.x + 1, p.y + 1, r[1])
	return im

## High ground: short dry turf, combed one way by the wind.
static func _ti_down(seed: int) -> Image:
	var r := THIGH
	var im := Kit.soft(seed, [r[1], r[2], r[2], r[3]], [0.2, 0.52, 0.8], 2, 6)
	for p: Vector2i in Kit.spread(seed + 5, 10.0):
		var up := Px.hash3(p.x, p.y, seed) % 5 == 0
		for i in 4:
			Kit.wput(im, p.x + i, p.y - i / 2, r[4] if up and i > 1 else r[3])
			Kit.wput(im, p.x + i, p.y - i / 2 + 1, r[1])
	return im

# --- Titan sprites ---

## One blade: broad in the middle, a dark midrib, its tip bent over. a = foot, m = the pull, b = tip.
static func _ti_blade(c: Image, a: Vector2, m: Vector2, b: Vector2, fat: float, dark: int) -> void:
	var L := Px.img(c.get_width(), c.get_height())
	Kit.bend(L, a, m, b, 1.7, 0.5, TBLADE, fat, dark)
	var n := int(a.distance_to(m) + m.distance_to(b))
	for i in range(int(n * 0.12), int(n * 0.86)):
		var t := float(i) / n
		var p := a.lerp(m, t).lerp(m.lerp(b, t), t)
		Px.tint(L, int(p.x), int(p.y), TBLADE[2 - mini(dark, 1)])
	Kit.on(c, L, P.INK_SOFT)

## A stalk of seed: thin, bowed by a hanging row of husks.
static func _ti_ear(c: Image, a: Vector2, m: Vector2, b: Vector2) -> void:
	var L := Px.img(c.get_width(), c.get_height())
	Kit.bend(L, a, m, b, 1.2, 0.7, TBLADE, 0.0, 1)
	for i in 6:
		var t := 0.66 + i * 0.068
		var p := a.lerp(m, t).lerp(m.lerp(b, t), t)
		var side := 1.0 if i % 2 == 0 else -1.0
		Px.shaded_ellipse(L, p.x + side * 1.6, p.y + 2.0, 1.9, 2.7, [TSEED[0], TSEED[1], TSEED[2], TSEED[3]])
	Kit.on(c, L, P.INK_SOFT)

## Lead kind: a clump of five or six blades with room between them. 0 leans both ways, 1 with an ear of seed, 2 combed left.
static func _ti_grass(v: int, _sd: int) -> Dictionary:
	var c := Px.img(100, 100)
	var o := Vector2(50, 86)
	var rows: Array = [
		[[5, -2, 12, -60, 21, -50, 1.7, 1], [-4, -2, -8, -62, -4, -70, 2.0, 1], [-6, 0, -9, -66, -21, -38, 2.2, 0],
			[2, 0, 0, -84, 11, -58, 2.6, 0], [6, 1, 14, -44, 21, -22, 2.0, 0], [-2, 1, -8, -34, -16, -18, 1.7, 0]],
		[[-5, -2, -12, -58, -20, -54, 1.7, 1], [5, -2, 13, -70, 20, -44, 2.2, 0], [-5, 0, -8, -48, -20, -28, 2.0, 0],
			[-1, 0, -3, -78, -9, -62, 2.5, 0], [6, 1, 10, -32, 17, -20, 1.8, 0]],
		[[5, -2, 8, -58, 16, -62, 1.8, 1], [-1, -2, 0, -80, -13, -62, 2.2, 1], [-5, 0, -12, -60, -22, -30, 2.2, 0],
			[3, 0, 5, -76, -3, -48, 2.6, 0], [6, 1, 14, -40, 20, -30, 1.9, 0], [-4, 1, -10, -30, -18, -14, 1.6, 0]],
	][v]
	for i in rows.size():
		var q: Array = rows[i]
		if v == 1 and i == 1:
			_ti_ear(c, o + Vector2(2, -1), o + Vector2(3, -92), o + Vector2(14, -58))
		_ti_blade(c, o + Vector2(q[0], q[1]), o + Vector2(q[2], q[3]), o + Vector2(q[4], q[5]), q[6], q[7])
	Kit.dusk(c, 72, [TBLADE], 2)
	return Kit.fin(c, Vector2i(50, 87), Kit.SWAY, 0, [14.0, 5.5, 3.0, 0.5])

## Knee high: 0 short sprouts beside a giant acorn, 1 three curled fern heads.
static func _ti_sprouts(v: int, sd: int) -> Dictionary:
	var c := Px.img(64, 56)
	var o := Vector2(32, 44)
	if v == 0:
		_ti_blade(c, o + Vector2(5, 0), o + Vector2(6, -20), o + Vector2(14, -18), 1.4, 1)
		_ti_blade(c, o + Vector2(3, 0), o + Vector2(3, -25), o + Vector2(-3, -23), 1.6, 0)
		_ti_blade(c, o + Vector2(7, 1), o + Vector2(11, -12), o + Vector2(16, -9), 1.3, 0)
		var L := Px.img(64, 56)
		Px.shaded_ellipse(L, 24.0, 38.0, 6.0, 7.0, [TSEED[0], TSEED[0], TSEED[1], TSEED[2]])
		for y in range(28, 36):
			var hw := 7.4 * sqrt(clampf(1.0 - pow((y + 0.5 - 35.5) / 8.0, 2.0), 0.0, 1.0))
			for x in range(floori(24 - hw), ceili(24 + hw)):
				Px.put(L, x, y, TEARTH[clampi((3 if x < 23 else 2) - (1 if (x + y) % 3 == 0 else 0) - (1 if y == 35 else 0), 0, 4)])
		Px.rect(L, 23, 26, 2, 3, TEARTH[1])
		Kit.on(c, L, P.INK_SOFT)
	else:
		for q in [[-3, -10, 17.0, 1], [4, 9, 13.0, 0], [0, -1, 21.0, 0]]:
			var L := Px.img(64, 56)
			var tip: Vector2 = o + Vector2(q[1], -q[2])
			Kit.bend(L, o + Vector2(q[0], 0), o + Vector2(q[0], -q[2] * 0.7), tip, 1.8, 1.3, TBLADE, 0.0, q[3])
			for i in 30:                                     # the curl
				var a := i * 0.33
				var rr := 4.4 - i * 0.13
				Px.ellipse(L, tip.x + 3.2 - cos(a) * rr, tip.y + 0.5 - sin(a) * rr, 1.2, 1.2, TBLADE[(4 if i % 3 == 0 else 3) - q[3]] if sin(a) > -0.2 else TBLADE[2 - q[3]])
			Kit.on(c, L, P.INK_SOFT)
	Kit.dusk(c, 36, [TBLADE], 2)
	return Kit.fin(c, Vector2i(32, 45), Kit.SWAY, 0, [12.0, 4.5, 2.0, 0.5])

## A paddle leaf along a curve: a red rib, side veins, the half that faces the light a tone up, a waved rim.
## a = foot, m = the pull, b = tip, w = half its width at the widest, stalk = the bare part of its length.
static func _ti_paddle(c: Image, a: Vector2, m: Vector2, b: Vector2, w: float, stalk: float, dark: int = 0,
		red: bool = true) -> void:
	var L := Px.img(c.get_width(), c.get_height())
	var n := int((a.distance_to(m) + m.distance_to(b)) * 1.7)
	var rib: Array = []
	for i in n + 1:
		var t := float(i) / n
		var p := a.lerp(m, t).lerp(m.lerp(b, t), t)
		var d := (m - a).lerp(b - m, t).normalized()
		var q := clampf((t - stalk) / (1.0 - stalk), 0.0, 1.0)
		var hw := 1.2 if t < stalk else maxf(w * pow(sin(PI * pow(q, 0.72)), 0.75) * (1.0 + 0.09 * sin(i * 0.42)), 0.8 if q > 0.5 else 1.3)
		var lit := -(-d.y * -0.55 + d.x * -0.83)              # which half looks up and left
		for k in range(-ceili(hw * 2.0), ceili(hw * 2.0) + 1):
			var o := k * 0.5
			if absf(o) > hw:
				continue
			var at := p + Vector2(-d.y, d.x) * o
			var tn := 2.2 - signf(o) * lit * 0.95 - (0.6 if absf(o) > hw - 1.0 and o * lit > 0.0 else 0.0)
			if fposmod(i * 0.6 - absf(o) * 0.9, 6.0) < 0.9 and absf(o) < hw - 0.8:
				tn -= 0.75
			Px.put(L, int(at.x), int(at.y), TDOCK[clampi(roundi(tn) - dark, 0, 4)])
		if q < 0.86:
			rib.append(p)
	for i in rib.size():
		Px.put(L, int(rib[i].x), int(rib[i].y), TSTEM[(3 if i % 5 else 2) - dark] if red else TDOCK[4 - dark])
	Kit.on(c, L, P.INK_SOFT)

## The seed spire of a dock: rust beads packed round a thin stem.
static func _ti_spire(c: Image, a: Vector2, b: Vector2, start: float, sd: int) -> void:
	var L := Px.img(c.get_width(), c.get_height())
	Kit.limb(L, a, b, 1.3, 0.7, 1.0, TSTEM)
	for i in 15:
		var t := start + (1.0 - start) * i / 14.0
		var p := a.lerp(b, t)
		var h := Px.hash3(i, 2, sd)
		var r := 1.9 - i * 0.06
		Px.shaded_ellipse(L, p.x + [-1.7, 1.5, 0.0][i % 3] * (1.0 - i * 0.04) + (h % 3 - 1) * 0.3, p.y, r, r * 0.9, TSTEM)
	Kit.on(c, L, P.INK_SOFT)

## Second kind: dock, broad leaves with red ribs round a rust spire of seed.
static func _ti_dock(v: int, sd: int) -> Dictionary:
	var c := Px.img(100, 100)
	var o := Vector2(50, 86)
	_ti_spire(c, o + Vector2([1, -2, 3][v], -2), o + Vector2([4, -5, 1][v], [-73, -70, -74][v]), 0.42, sd)
	if v == 1:
		_ti_spire(c, o + Vector2(4, -2), o + Vector2(9, -56), 0.5, sd + 1)
	var rows: Array = [                                       # foot, pull, tip, half width, stalk, dark
		[[-3, -1, -9, -50, -14, -56, 6.0, 0.2, 1], [4, -1, 13, -36, 19, -40, 6.0, 0.2, 1], [-4, 0, -16, -34, -20, -17, 6.0, 0.18, 0], [3, 1, 11, -34, 18, -12, 6.5, 0.2, 0]],
		[[-4, -1, -14, -40, -20, -42, 6.0, 0.2, 1], [4, -1, 14, -30, 20, -27, 5.5, 0.2, 1], [-3, 1, -11, -30, -19, -10, 6.5, 0.2, 0], [2, 1, 6, -48, 13, -28, 6.5, 0.18, 0]],
		[[3, -1, 11, -52, 16, -56, 6.0, 0.2, 1], [-4, -1, -13, -40, -20, -34, 6.0, 0.2, 1], [4, 0, 15, -32, 20, -14, 6.0, 0.18, 0], [-2, 1, -7, -42, -15, -18, 6.5, 0.2, 0]],
	][v]
	for q in rows:
		_ti_paddle(c, o + Vector2(q[0], q[1]), o + Vector2(q[2], q[3]), o + Vector2(q[4], q[5]), q[6], q[7], q[8])
	Kit.dusk(c, 74, [TSTEM, TDOCK], 2)
	return Kit.fin(c, Vector2i(50, 87), Kit.SWAY, 0, [14.0, 5.5, 3.0, 0.5])

## Knee high: a young dock, leaves only.
static func _ti_dock_low(v: int) -> Dictionary:
	var c := Px.img(64, 50)
	var o := Vector2(32, 39)
	var s := 1.0 if v == 0 else -1.0
	for q in [[-2, -1, -7, -23, -10, -24, 4.0, 1], [3, 0, 10, -17, 15, -11, 4.0, 0], [-3, 1, -10, -15, -15, -7, 4.0, 0], [1, 0, 3, -21, 6, -24, 4.2, 0]]:
		_ti_paddle(c, o + Vector2(q[0] * s, q[1]), o + Vector2(q[2] * s, q[3]), o + Vector2(q[4] * s, q[5]), q[6], 0.2, q[7])
	Kit.dusk(c, 33, [TSTEM, TDOCK], 2)
	return Kit.fin(c, Vector2i(32, 40), Kit.SWAY, 0, [11.0, 4.5, 2.0, 0.5])

## The rare one: a single flower as tall as a house. 0 open and pink, 1 gone to a ball of down.
static func _ti_bloom(v: int, sd: int) -> Dictionary:
	var c := Px.img(100, 110)
	var o := Vector2(50, 94)
	var L := Px.img(100, 110)
	var hx := 52.0 if v == 0 else 48.0
	var hy := 38.0 if v == 0 else 36.0
	Kit.bend(L, o, Vector2(50 - (hx - 50) * 2.0, 66), Vector2(hx, hy + 4), 2.7, 1.9, TBLADE, 0.0, 0)
	Kit.on(c, L, P.INK_SOFT)
	_ti_blade(c, o + Vector2(-2, 0), o + Vector2(-7, -34), o + Vector2(-18, -22), 2.6, 0)
	_ti_blade(c, o + Vector2(3, 0), o + Vector2(9, -28), o + Vector2(18, -26), 2.4, 1)
	L = Px.img(100, 110)
	if v == 0:
		var rx := 19.0
		var ry := 13.5
		for y in range(floori(hy - ry), ceili(hy + ry) + 1):
			for x in range(floori(hx - rx), ceili(hx + rx) + 1):
				var u := (x + 0.5 - hx) / rx
				var w := (y + 0.5 - hy) / ry
				var a := atan2(w, u) + 0.2
				var d := sqrt(u * u + w * w)
				var lobe := absf(cos(a * 4.5))
				if d > 0.76 + 0.24 * sqrt(lobe):
					continue
				var t := 2.7 - u * 0.5 - w * 0.9 + (d - 0.6) * 0.9
				if lobe < 0.26:
					t = minf(t, 2.0) - 1.0                     # the gap between two petals
				Px.put(L, x, y, TPETAL[clampi(roundi(t), 0, 4)])
		Px.shaded_ellipse(L, hx, hy + 0.5, 6.0, 4.4, TSEED)
		for q in [[-2, 1], [1, 2], [3, 0], [0, -1], [-4, 0], [2, -2]]:
			Px.tint(L, int(hx) + q[0], int(hy) + 1 + q[1], TSEED[0])
	else:
		var rr := 14.0
		for y in range(floori(hy - rr), ceili(hy + rr) + 1):
			for x in range(floori(hx - rr), ceili(hx + rr) + 1):
				var u := (x + 0.5 - hx) / rr
				var w := (y + 0.5 - hy) / rr
				var d := sqrt(u * u + w * w)
				var a := atan2(w, u)
				var bin := int((a + PI) * 5.2)
				if d > 0.84 + 0.16 * Px.rand01(bin, 1, sd):    # tufts of every length, air between them
					continue
				var t := 1.9 - u * 0.7 - w * 0.8 + (Px.hash3(x, y, sd) % 3 - 1) * 0.55
				if d < 0.62 and absf(sin(a * 6.0)) < 0.3:      # the threads that carry them
					t -= 0.9
				Px.put(L, x, y, TFLUFF[clampi(roundi(t), 0, 3)])
		Px.ellipse(L, hx, hy, 1.8, 1.6, TFLUFF[0])
	Kit.on(c, L, P.INK_SOFT)
	Kit.dusk(c, 80, [TBLADE], 2)
	return Kit.fin(c, Vector2i(50, 95), Kit.SWAY, 0, [13.0, 5.5, 3.0, 0.5])

## Cut stalks: a hollow ring of green, pith inside. 0 one thick stalk, 1 two.
static func _ti_stump(v: int) -> Dictionary:
	var c := Px.img(48, 34)
	for q in ([[24.0, 7.5, 13]] if v == 0 else [[29.0, 5.0, 11], [19.0, 5.5, 15]]):
		var L := Px.img(48, 34)
		var top := 28 - int(q[2])
		for y in range(top, 28):
			for x in range(floori(q[0] - q[1]), ceili(q[0] + q[1])):
				var u: float = (x + 0.5 - q[0]) / q[1]
				Px.put(L, x, y, TBLADE[0 if y > 25 else ((3 if u < -0.45 else (2 if u < 0.3 else 1)) - (1 if (x % 3) == 0 else 0))])
		Px.ellipse(L, q[0], top, q[1], 2.8, TBLADE[4])
		Px.ellipse(L, q[0], top, q[1] - 1.8, 1.7, TBLADE[1])
		Px.ellipse(L, q[0], top + 0.5, q[1] - 2.8, 1.0, TBLADE[0])
		Kit.on(c, L, P.INK_SOFT)
	return Kit.fin(c, Vector2i(24, 28), 0, 0, [11.0, 4.0, 2.0, 0.0])

## 0 a round pebble, 1 a tall one leaning on a small one, 2 mossed over on top.
static func _ti_boulder(v: int, sd: int) -> Dictionary:
	var c := Px.img(64, 48)
	var rx: float = [13.0, 14.0, 13.5][v]
	match v:
		0:
			Kit.rock(c, 32.0, 38.0, 13.0, 10.0, sd, TROCK, P.INK_SOFT)
		1:
			Kit.rock(c, 28.0, 37.0, 9.0, 12.0, sd, TROCK, P.INK_SOFT)
			Kit.rock(c, 39.0, 38.0, 7.5, 6.0, sd + 1, TROCK, P.INK_SOFT)
		2:
			Kit.rock(c, 32.0, 38.0, 13.5, 11.0, sd, TROCK, P.INK_SOFT)
			for x in range(20, 45):
				var y0 := -1
				for y in range(4, 38):                        # moss follows the top edge of the stone
					if y0 < 0 and c.get_pixel(x, y).a > 0.9 and c.get_pixel(x, y) != P.INK_SOFT and c.get_pixel(x, y) != P.INK:
						y0 = y
				if y0 >= 0 and y0 < 30:
					var deep := 3 + Px.hash3(x / 2, 1, sd) % 4
					for i in deep:
						Px.tint(c, x, y0 + i, TBLADE[4 if i == 0 and x < 32 else (3 if i < 2 else (2 if i < deep - 1 else 1))])
	return Kit.fin(c, Vector2i(32, 38), 0, 0, [rx, rx * 0.4, 2.0, 0.0])

const TTUFTS := [
	["..hl..lh..", ".hllm.llm.", ".lmm..mmd.", "..d.hl.d..", "...hllmd..", "...lmmd...", "....md...."],
	["...hh....", "..h..l...", "..l..m.h.", "...m.l.l.", ".h...l.m.", ".l..mm.m.", ".mm.mdmd.", "..dddd..."],
	["h....h...", "lh..hl.hh", ".lm.lm.l.", ".ml.mllm.", "..mlmmm..", "..ddmdd.."],
]

## Flat: a daisy, a fallen petal, a clover leaf.
static func _ti_flower(v: int) -> Dictionary:
	var c := Px.img(26, 22)
	match v:
		0:
			Plants._stamp(c, 5, 5, ["..w.w...", ".wwbww..", "bwyywwb.", ".wyoywb.", "bwwoww..", "..wbw...", "...b...."],
				{"w": TFLUFF[3], "b": TFLUFF[1], "y": TSEED[2], "o": TSEED[1]})
		1:
			Plants._stamp(c, 5, 6, ["....hh.", "..hhll.", ".hllmm.", "hllmmd.", ".mmdd.."], {"h": TPETAL[4], "l": TPETAL[3], "m": TPETAL[2], "d": TPETAL[1]})
		2:
			Plants._stamp(c, 5, 4, ["...hh...", "..hllm..", "..lllm..", ".hhmmhl.", "hlllllmd", "llmdmmmd", ".md.s.d.", "....s..."],
				{"h": TDOCK[4], "l": TDOCK[3], "m": TDOCK[2], "d": TDOCK[1], "s": TSTEM[1]})
	return Kit.fin(c, Vector2i(9, c.get_used_rect().end.y), 0)

## Food: a low rosette of leaves, berries as big as fists held over it.
static func _ti_bush(_sd: int, ripe: bool) -> Dictionary:
	var c := Px.img(60, 48)
	var o := Vector2(30, 37)
	for q in [[-2, -4, -8, -24, -14, -20, 4.5, 1], [2, -4, 8, -25, 14, -21, 4.5, 1], [0, -4, 1, -26, 1, -25, 4.5, 0],
			[-2, -2, -14, -20, -18, -7, 4.5, 0], [2, -2, 14, -20, 18, -7, 4.5, 0], [-1, -1, -6, -20, -9, -2, 4.5, 0], [1, -1, 6, -21, 9, -1, 4.5, 0]]:
		_ti_paddle(c, o + Vector2(q[0], q[1]), o + Vector2(q[2], q[3]), o + Vector2(q[4], q[5]), q[6], 0.1, q[7], false)
	if ripe:
		for q in [[-12, -19], [-1, -22], [10, -20], [-16, -10], [-5, -13], [5, -14], [15, -11], [0, -5]]:
			Kit.berry(c, 30 + q[0], 37 + q[1])
	return Kit.fin(c, Vector2i(30, 36), 0, 0, [13.0, 5.0, 2.0, 0.0])

static func _titan_panel() -> Dictionary:
	var gr := _titan_grounds()
	var w := "bio/titan/"
	return Kit.panel("titan", "Giant meadow", "strange planet", {".": gr[K_OPEN], "f": gr[K_FOREST], "r": gr[K_ROCK],
			"s": gr[K_SHORE], "~": gr[K_WATER], "^": gr[K_HIGH], "i": gr[K_WATER], "b": gr[K_SPARE]},
		{"tree": [w + "tree_blade0", w + "tree_blade1", w + "tree_blade2", w + "tree_blade_low0", w + "tree_blade_low1",
			w + "tree_dock0", w + "tree_dock1", w + "tree_dock2", w + "tree_bloom0", w + "tree_bloom1"],
			"boulder": [w + "boulder0", w + "boulder1", w + "boulder2"],
			"tuft": [w + "tuft0", w + "tuft1", w + "tuft2"], "flower": [w + "flower0", w + "flower1", w + "flower2"],
			"bush": [w + "bush/berries"]},
		{"cliff": "titan_cliff", "nomirror": ["cliff", "farmland", "titan_cliff"], "cliff_top": THIGH[4],
			"shallow": TPOOL[4], "foam": TPOOL[5]}, 23500)

static func _titan_ramps() -> Dictionary:
	return {
		"fixed": [P.BERRY],
		"foliage": [
			{"name": "spring grass", "TBLADE": TBLADE, "TDOCK": TDOCK, "TSTEM": TSTEM, "TPETAL": TPETAL, "TSEED": TSEED, "TFLUFF": TFLUFF},
			{"name": "hay", "TBLADE": Kit.hex("3a3224 6a5a30 9c8844 cab868 eee2a0"), "TDOCK": Kit.hex("2a2c24 4c5034 70744a 989a66 c8c898"),
				"TSTEM": Kit.hex("38202e 60384a 8a5664 b48288 dcb4ac"), "TPETAL": Kit.hex("2e2c5a 4c4e90 7478bc a4a8dc dcdcf4"),
				"TSEED": Kit.hex("5a3820 8e6234 c09a58 e6d09c"), "TFLUFF": Kit.hex("74706c a8a298 dad2c0 faf4e2")},
			{"name": "blue rushes", "TBLADE": Kit.hex("1a2e48 2c4e6a 487a8c 7aaaa8 bcdcc8"), "TDOCK": Kit.hex("30203c 543654 7c5272 a47c94 d0b0ba"),
				"TSTEM": Kit.hex("20302c 385448 5a7c60 8aa67c bccc9e"), "TPETAL": Kit.hex("6a3414 ae5e22 e2923a f8c46c ffecb8"),
				"TSEED": Kit.hex("50203a 843c56 b86a7a e4a8a8"), "TFLUFF": Kit.hex("667086 9ca6b8 ced4dc f4f6f8")},
		],
		"ground": [
			{"name": "deep moss", "TMOSS": TMOSS, "TEARTH": TEARTH, "TROCK": TROCK, "TSHORE": TSHORE, "THIGH": THIGH, "TASH": TASH},
			{"name": "yellow moss", "TMOSS": Kit.hex("585c2c 868a46 929652 9ea25e c6c88c"), "TEARTH": Kit.hex("36281e 58442e 645038 725c42 a08a66"),
				"TROCK": Kit.hex("3a3634 5e5854 6e6862 7e7872 b2aca2"), "TSHORE": Kit.hex("a08070 c8a894 d2b4a0 dec2ae f2e0ce"),
				"THIGH": Kit.hex("3a5a4c 5a7e6a 668a74 72967e a0bca0"), "TASH": Kit.hex("3a3230 5c5250 685e5a 766c66 a29890")},
			{"name": "plum moss", "TMOSS": Kit.hex("4a3a58 6e5c7c 7a6888 867494 b0a0b8"), "TEARTH": Kit.hex("2a2a30 46464c 525258 606066 8c8c8c"),
				"TROCK": Kit.hex("30403c 50645e 5e726a 6c8278 a0b0a4"), "TSHORE": Kit.hex("909480 b8bca2 c4c8ae d0d4ba e8ead4"),
				"THIGH": Kit.hex("6a4a48 96706a a27c74 ae8880 d2b2a4"), "TASH": Kit.hex("303438 4e5458 5a6064 686e72 949a9a")},
		],
		"water": [
			{"name": "deep blue", "TPOOL": TPOOL},
			{"name": "duckweed", "TPOOL": Kit.hex("1c3a2a 2a5238 3a6646 5a8658 a0be7c e6f0c4")},
			{"name": "dusk violet", "TPOOL": Kit.hex("28203e 3e345c 524874 72688e aca4b8 e8e2e8")},
		],
	}
