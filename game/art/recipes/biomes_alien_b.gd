extends RefCounted
## Strange biomes, second half: RUST (17), SALT (18) and BARREN (26). BIOMES_CONTRACT.md section 8 interface
## (grounds, variants, build_variant, build, panels), discovered by game/art/biome_bake.gd by its file name.
## What stands where a tree stands: rust brakes and plate trees with real wood in them (chopped), salt pillars and
## bleached snags, bare standing stones (mined; nothing on a barren world is alive). Size classes are the home trees' (plants.gd: 33 to 48 px wide, 62 to 75 px tall).
## Colours: each belongs to one ramp of one channel (or "fixed"), so a palette pick recolours exactly.

const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")
const Plants = preload("res://game/art/recipes/plants.gd")
const Terrain = preload("res://game/art/recipes/terrain.gd")
const Kit = preload("res://game/art/recipes/strange_kit.gd")
const ArtSet = preload("res://game/art/art_set.gd")

const BIOMES := ["rust"]
const CHANNELS := ["foliage", "ground", "water"]
const IDS := {17: "rust"}
enum { K_OPEN, K_FOREST, K_ROCK, K_SHORE, K_WATER, K_HIGH, K_ICE, K_SPARE }

static func key(b: int) -> String:
	return IDS.get(b, "")

static func grounds(b: int) -> Dictionary:
	match key(b):
		"rust":
			return _rust_grounds()
	return {}

static func ramps(biome: String) -> Dictionary:
	match biome:
		"rust":
			return _rust_ramps()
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

static func _build_one(s, seed: int, k: String) -> void:
	match k:
		"rust":
			_build_rust(s, seed)

## Biome b's grounds and sprites at palette slot value `pal` (only this biome is drawn, never the whole file).
static func build_variant(s, seed: int, b: int, pal: int) -> void:
	var k := key(b)
	if k == "":
		return
	var t = ArtSet.new()
	_build_one(t, seed, k)
	Kit.pour(s, t, variant_map(k, pal_dict(pal)))

static func panels() -> Array:
	return [_rust_panel()]

# ==================================================================================================
# RUST: red iron flats. Dark ironwood with verdigris crowns, plate trees, ochre organ pipes; banded
# red cliffs, green copper water. The green is only ever on what grows and in the water.
# ==================================================================================================

const RSAND := [Color("#6a2e22"), Color("#96492d"), Color("#a95a37"), Color("#bb6c43"), Color("#dc9a6a")]
const RLITTER := [Color("#3f2321"), Color("#603529"), Color("#744132"), Color("#89523d"), Color("#b87b55")]
const RROCK := [Color("#3a2830"), Color("#5e3d3d"), Color("#805549"), Color("#a4745c"), Color("#cc9e7c")]
const RSHORE := [Color("#7b4b35"), Color("#ab744e"), Color("#c08c60"), Color("#d2a476"), Color("#edcda1")]
const RHIGH := [Color("#5a3031"), Color("#85483c"), Color("#a05d49"), Color("#b7755a"), Color("#e0aa84")]
const RSLAG := [Color("#2c2228"), Color("#453335"), Color("#594240"), Color("#6f544e"), Color("#98786a")]
const RPOOL := [Color("#1c383c"), Color("#274c4c"), Color("#36645f"), Color("#528478"), Color("#86b4a0"), Color("#cce4cc")]
const RWOOD := [Color("#2d1f25"), Color("#4d3333"), Color("#6f473d"), Color("#97694f"), Color("#c39569")]
const RPAD := [Color("#1d3f43"), Color("#2e625d"), Color("#4b8b79"), Color("#79b399"), Color("#b5ddbb")]
const RPIPE := [Color("#4c3027"), Color("#7f5531"), Color("#af8141"), Color("#d5ad5d"), Color("#f1d991")]
const RWIRE := [Color("#552a27"), Color("#92502f"), Color("#d0905a"), Color("#f0c48e")]

static func _rust_grounds() -> Dictionary:
	return {
		K_OPEN: ["rust_sand", 6.0, 5.0, 4.0, RSAND[0]],
		K_FOREST: ["rust_litter", 7.0, 5.0, 5.0, RLITTER[0]],
		K_ROCK: ["rust_rock", 3.0, 4.0, 3.0, RROCK[0]],
		K_SHORE: ["rust_shore", 2.0, 3.0, 2.0, RSHORE[0]],
		K_WATER: ["rust_pool", 0.0, 0.0, 0.0, RPOOL[0]],
		K_HIGH: ["rust_shelf", 9.0, 5.0, 4.0, RHIGH[0]],
		K_SPARE: ["rust_slag", 4.0, 3.0, 3.0, RSLAG[0]],
	}

static func _build_rust(s, seed: int) -> void:
	s.add_ground("rust_sand", _ru_sand(seed + 17001))
	s.add_ground("rust_litter", _ru_litter(seed + 17002))
	s.add_ground("rust_rock", Kit.g_rock(seed + 17003, RROCK))
	s.add_ground("rust_shore", Kit.g_sand(seed + 17004, RSHORE))
	s.add_ground("rust_pool", Kit.g_water(seed + 17005, RPOOL))
	s.add_ground("rust_shelf", Kit.g_plates(seed + 17006, RHIGH, 17.0))
	s.add_ground("rust_slag", Kit.g_plates(seed + 17007, RSLAG, 8.0, 1.2, 1.3))
	s.add_ground("rust_cliff", Kit.g_strata(seed + 17008, RROCK, [[9, 2], [6, 1], [11, 3], [7, 2], [5, 1], [12, 2], [8, 3], [6, 1]]))
	var w := "bio/rust/"
	for v in 2:
		Kit.add(s, w + "tree_iron%d" % v, _ru_iron(v, seed + 17100 + v * 7))
		Kit.add(s, w + "tree_plate%d" % v, _ru_plate(v, seed + 17120 + v * 7))
		Kit.add(s, w + "tree_pipe%d" % v, _ru_pipes(v, seed + 17140 + v * 7))
		Kit.add(s, w + "hoodoo%d" % v, _ru_hoodoo(v, seed + 17180 + v * 7))
	for v in 3:
		Kit.add(s, w + "boulder%d" % v, _ru_boulder(v, seed + 17200 + v * 7))
		Kit.add(s, w + "tuft%d" % v, _ru_tuft(v))
		Kit.add(s, w + "flower%d" % v, _ru_flower(v))
	Kit.add(s, w + "bush/berries", _ru_bush(seed + 17300, true))
	Kit.add(s, w + "bush/picked", _ru_bush(seed + 17300, false))

# --- Rust grounds ---

## Iron sand: soft drifts, ripples, a few dark ore grains with a lit side.
static func _ru_sand(seed: int) -> Image:
	var r := RSAND
	var im := Kit.g_sand(seed, r, 0.5, 0.2)
	for p: Vector2i in Kit.spread(seed + 7, 15.0):
		var h := Px.hash3(p.x, p.y, seed)
		Kit.wput(im, p.x, p.y, r[4]); Kit.wput(im, p.x + 1, p.y, r[1]); Kit.wput(im, p.x + 1, p.y + 1, r[0])
		if h % 3 == 0:
			Kit.wput(im, p.x, p.y + 1, r[1]); Kit.wput(im, p.x + 2, p.y + 1, r[0]); Kit.wput(im, p.x + 1, p.y - 1, r[4])
	return im

## Flakes of rust shed under the brakes: short curled scales.
static func _ru_litter(seed: int) -> Image:
	var r := RLITTER
	var im := Terrain._base(seed, [r[1], r[2], r[2], r[3]], [0.2, 0.52, 0.86], 12.0, 0.25)
	for p: Vector2i in Kit.spread(seed + 7, 7.5):
		var h := Px.hash3(p.x, p.y, seed)
		match h % 5:
			0, 1:
				Kit.wput(im, p.x, p.y, r[3]); Kit.wput(im, p.x + 1, p.y - 1, r[3]); Kit.wput(im, p.x + 2, p.y - 1, r[4] if h % 2 else r[3])
				Kit.wput(im, p.x + 1, p.y, r[1]); Kit.wput(im, p.x + 2, p.y, r[0])
			2:
				Kit.wput(im, p.x, p.y, r[4]); Kit.wput(im, p.x, p.y + 1, r[0])
			3:
				Kit.wput(im, p.x, p.y, r[1]); Kit.wput(im, p.x + 1, p.y, r[0]); Kit.wput(im, p.x + 1, p.y - 1, r[3])
	return im

# --- Rust sprites ---

static func _roots(c: Image, cx: float, gy: float, w: float, ramp: Array) -> void:
	for q in [[-1.0, 1.0], [1.0, 0.6], [-0.35, 1.8], [0.5, 2.0]]:
		Kit.limb(c, Vector2(cx + q[0] * 1.5, gy - 5), Vector2(cx + q[0] * w, gy + q[1]), 2.6, 1.1, 0.0, ramp)

## A verdigris crown: one lump with a dark belly.
static func _ru_crown(c: Image, x: float, y: float, rx: float, ry: float) -> void:
	var L := Px.img(c.get_width(), c.get_height())
	Px.ellipse(L, x, y + ry * 0.45, rx * 0.86, ry * 0.8, RPAD[0])
	Px.shaded_ellipse(L, x, y, rx, ry, RPAD, 1, 4, true)
	for i in 5:                                           # crumbs of patina: lit specks with a dark foot
		var a := Px.rand01(int(x) * 3 + i, int(y), 5) * TAU
		var p := Vector2(x + cos(a) * rx * 0.55, y + sin(a) * ry * 0.5)
		Px.tint(L, int(p.x), int(p.y), RPAD[3 if a > PI else 2]); Px.tint(L, int(p.x) + 1, int(p.y) + 1, RPAD[1])
	Kit.on(c, L, P.INK_SOFT)

## Ironwood: a black-red trunk that forks low, wiry arms, crowns of green scale held flat to the sky.
static func _ru_iron(v: int, sd: int) -> Dictionary:
	var c := Px.img(96, 96)
	var cx := 48.0
	var gy := 84.0
	var s := 1.0 if v == 0 else -1.0
	var L := Px.img(96, 96)
	_roots(L, cx, gy, 8.0, RWOOD)
	var fork := Kit.limb(L, Vector2(cx, gy), Vector2(cx + 3 * s, gy - 25), 4.6, 3.4, 2.0 * s, RWOOD)
	var arms: Array = [[-15, -42, 11.0, 6.5], [15, -47, 11.5, 6.5], [-3, -56, 12.5, 7.0]] if v == 0 else [[-13, -50, 12.5, 7.0], [16, -38, 10.5, 6.0], [4, -58, 10.5, 6.5]]
	for a in arms:
		Kit.limb(L, fork, Vector2(cx + a[0] * s, gy + a[1]), 2.7, 1.5, 3.0 * signf(a[0]) * s, RWOOD)
	Kit.on(c, L, P.INK_SOFT)
	for a in arms:
		_ru_crown(c, cx + a[0] * s, gy + a[1], a[2], a[3])
	return Kit.fin(c, Vector2i(48, 85), Kit.SWAY, 0, [14.0, 6.0, 3.0, 0.5])

## Plate tree: one crooked trunk and flat green shelves stepping up it, widest low.
static func _ru_plate(v: int, sd: int) -> Dictionary:
	var c := Px.img(96, 100)
	var cx := 48.0
	var gy := 88.0
	var L := Px.img(96, 100)
	_roots(L, cx, gy, 7.0, RWOOD)
	var mid := Kit.limb(L, Vector2(cx, gy), Vector2(cx + (3 if v == 0 else -4), gy - 30), 4.2, 3.2, 2.5, RWOOD)
	Kit.limb(L, mid, Vector2(cx + (-1 if v == 0 else 2), gy - 58), 3.2, 2.0, -2.5, RWOOD)
	Kit.on(c, L, P.INK_SOFT)
	var pads: Array = [[-9, -25, 13.0, 4.5], [10, -34, 14.0, 5.0], [-6, -46, 13.0, 4.8], [1, -59, 10.5, 4.8]] if v == 0 else \
		[[9, -23, 12.0, 4.5], [-10, -36, 14.5, 5.0], [7, -49, 13.0, 4.8], [-1, -61, 8.5, 4.4]]
	for p in pads:
		_ru_crown(c, cx + p[0], gy + p[1], p[2], p[3])
	return Kit.fin(c, Vector2i(48, 89), Kit.SWAY, 0, [13.0, 5.5, 3.0, 0.5])

## One hollow pipe: a lit round body with growth rings, a dark mouth, a green stain under the lip.
static func _ru_pipe(c: Image, x: float, gy: float, h: float, hw: float, sd: int) -> void:
	var L := Px.img(c.get_width(), c.get_height())
	var top := gy - h
	for y in range(int(top), int(gy) + 1):
		var f := (gy - y) / h
		var w := hw * (1.0 + 0.10 * sin(f * 7.0 + sd % 5)) + (0.8 if gy - y < 3 else 0.0)
		for px in range(floori(x - w), ceili(x + w)):
			var u := (px + 0.5 - x) / w
			if absf(u) > 1.0:
				continue
			var i := 4 if u < -0.62 and u > -0.9 else (3 if u < -0.12 else (2 if u < 0.42 else 1))
			var ring := posmod(int(gy - y) + int(u * u * 2.0) + sd % 7, 10)
			if ring == 0:
				i -= 1
			elif ring == 1 and u < 0.3:
				i += 1
			if gy - y < 2:
				i -= 1
			L.set_pixel(px, y, Kit.tone(RPIPE, i))
			var drip := 4 + Px.hash3(px, 3, sd) % 6
			if y - top < drip and y - top > 1:
				L.set_pixel(px, y, RPAD[3] if u < -0.4 else (RPAD[2] if u < 0.4 else RPAD[1]))
	Px.ellipse(L, x, top, hw + 0.9, hw * 0.5 + 0.6, RPIPE[4])
	Px.ellipse(L, x + 0.4, top + 0.4, hw - 0.7, hw * 0.5 - 0.5, RPIPE[0])
	Kit.on(c, L, P.INK_SOFT)

## Organ pipes: a clump of hollow ochre stalks, tall behind, short in front.
static func _ru_pipes(v: int, sd: int) -> Dictionary:
	var c := Px.img(88, 96)
	var cx := 44.0
	var gy := 84.0
	var a: Array = [[-6, -2, 48.0, 4.6], [6, -2, 60.0, 5.2], [-13, 0, 27.0, 4.2], [14, 0, 38.0, 4.4], [0, 1, 34.0, 4.8], [7, 2, 17.0, 4.0]] if v == 0 else \
		[[4, -2, 45.0, 4.6], [-6, -2, 57.0, 5.4], [12, 0, 31.0, 4.4], [-14, 0, 34.0, 4.2], [2, 1, 25.0, 4.6]]
	for i in a.size():
		_ru_pipe(c, cx + a[i][0], gy + a[i][1], a[i][2], a[i][3], sd + i * 3)
	return Kit.fin(c, Vector2i(44, 85), Kit.SWAY, 0, [16.0, 6.5, 2.5, 0.5])

## A banded pillar with a hard cap, waist high beside a person.
static func _ru_hoodoo(v: int, sd: int) -> Dictionary:
	var c := Px.img(60, 60)
	Kit.crag(c, 30.0, 50.0, 8.0, 24.0 if v == 0 else 19.0, sd, RROCK, 0.62, 0.0, 5.0)
	Kit.rock(c, 30.0 + (1.0 if v == 0 else -1.0), 50.0 - (20.0 if v == 0 else 15.0), 9.0, 5.0, sd + 1, RROCK)
	Kit.rubble(c, 30.0, 51.0, [[-7.0, 0.0, 3.5, 2.6], [8.0, 0.0, 3.0, 2.4]], sd + 9, RROCK)
	return Kit.fin(c, Vector2i(30, 50), 0, 0, [10.0, 4.0, 2.0, 0.0])

static func _ru_boulder(v: int, sd: int) -> Dictionary:
	var c := Px.img(60, 44)
	var gy := 34.0
	var rx: float = [12.0, 9.0, 14.0][v]
	Kit.rock(c, 30.0, gy, rx, [9.0, 7.0, 10.0][v], sd, RROCK)
	if v != 1:                                               # a green copper stain running off the top
		for i in 5:
			var x := 28 + i
			for y in range(int(gy) - 13, int(gy) - 13 + 5 + Px.hash3(i, 1, sd) % 6):
				if c.get_pixel(x, y).a > 0.5 and Kit.idx(RROCK, c.get_pixel(x, y)) > 0:
					Px.tint(c, x, y, RPAD[3] if i < 2 else RPAD[2])
	if v == 2:
		Kit.rock(c, 44.0, gy + 1.0, 5.0, 4.0, sd + 4, RROCK)
	return Kit.fin(c, Vector2i(30, int(gy)), 0, 0, [rx, rx * 0.4, 2.0, 0.0])

const RTUFTS := [
	["..hh.....hh.", ".h..l...h..h", "l...l..l...l", "..h..l.l.hh.", ".l.m.m.mh..l", ".m..mmmm.l..", "..m.mmm.m...", "...mdmdmd..."],
	[".hh...h.", "l..l.l.h", "...m.l..", ".h.mmm.h", "l.mmmml.", "..dmdd.."],
	["...hh....", "..l..h.hh", "hh.l..l..", "..l.m.l.h", ".m.mmmml.", "..mmdmm..", "...dmd..."],
]

## Wire grass: stiff copper strands with curled tips.
static func _ru_tuft(v: int) -> Dictionary:
	return Kit.stamp(RTUFTS[v], {"h": RWIRE[3], "l": RWIRE[2], "m": RWIRE[1], "d": RWIRE[0]}, Kit.SWAY)

## Flat on the ground: a patina rosette, loose ore, a ring of scale.
static func _ru_flower(v: int) -> Dictionary:
	var c := Px.img(26, 22)
	var g := {"h": RPAD[4], "l": RPAD[3], "m": RPAD[2], "d": RPAD[1], "o": RPIPE[3], "p": RPIPE[4], "q": RPIPE[2]}
	match v:
		0:
			Plants._stamp(c, 5, 5, ["..hl.lm..", ".hllhlmm.", "hl.pp.mm.", "llpooqmd.", ".l.oq.md.", ".mmddmmd.", "..md.md.."], g)
		1:
			var p := {"h": RPIPE[4], "l": RPIPE[3], "m": RPIPE[2], "d": RPIPE[1]}
			Plants._stamp(c, 5, 7, [".hl.", "hlmm", "lmmd", ".dd."], p)
			Plants._stamp(c, 11, 5, ["hl.", "lmd", ".d."], p)
			Plants._stamp(c, 13, 11, ["hlm", "lmd"], p)
		2:
			Plants._stamp(c, 5, 5, ["..hll...", ".l...mm.", "h..h...m", "l.hlm..m", "l..m...d", ".m...dd.", "..mdd..."], g)
	return Kit.fin(c, Vector2i(11, 12), 0)

## Food: a low green scale bush; red berries stand out on the patina.
static func _ru_bush(_sd: int, ripe: bool) -> Dictionary:
	var c := Px.img(52, 42)
	for q in [[-6, -11, 8.0, 5.5], [6, -12, 8.5, 6.0], [0, -7, 9.5, 6.0], [-9, -5, 6.5, 4.8], [9, -5, 6.5, 4.8]]:
		_ru_crown(c, 26.0 + q[0], 32.0 + q[1], q[2], q[3])
	if ripe:
		for q in [[-9, -13], [-3, -11], [5, -15], [9, -10], [-12, -6], [0, -6], [-5, -4], [6, -5], [11, -4]]:
			Kit.berry(c, 26 + q[0], 32 + q[1])
	return Kit.fin(c, Vector2i(26, 32), 0, 0, [13.0, 5.0, 2.0, 0.0])

static func _rust_panel() -> Dictionary:
	var gr := _rust_grounds()
	var w := "bio/rust/"
	return Kit.panel("rust", "Rust flats", "strange planet", {".": gr[K_OPEN], "f": gr[K_FOREST], "r": gr[K_ROCK],
			"s": gr[K_SHORE], "~": gr[K_WATER], "^": gr[K_HIGH], "i": gr[K_WATER], "b": gr[K_SPARE]},
		{"tree": [w + "tree_iron0", w + "tree_iron1", w + "tree_plate0", w + "tree_plate1", w + "tree_pipe0", w + "tree_pipe1"],
			"boulder": [w + "boulder0", w + "hoodoo0", w + "boulder1", w + "hoodoo1", w + "boulder2"],
			"tuft": [w + "tuft0", w + "tuft1", w + "tuft2"], "flower": [w + "flower0", w + "flower1", w + "flower2"],
			"bush": [w + "bush/berries"]},
		{"cliff": "rust_cliff", "nomirror": ["cliff", "farmland", "rust_cliff"], "cliff_top": RHIGH[4],
			"shallow": RPOOL[3], "foam": RPOOL[5]}, 17500)

static func _rust_ramps() -> Dictionary:
	return {
		"fixed": [P.BERRY, RWOOD],
		"foliage": [
			{"name": "verdigris and ochre", "RPAD": RPAD, "RPIPE": RPIPE, "RWIRE": RWIRE},
			{"name": "blue patina and bone", "RPAD": Kit.hex("1f3050 2f4f74 4f7c9c 82aebe c0dede"), "RPIPE": Kit.hex("54403c 86695a b4967c d8c0a0 f4e8cc"),
				"RWIRE": Kit.hex("4e3a40 86666a c4a298 ecd6c4")},
			{"name": "sulphur and plum", "RPAD": Kit.hex("4a3c1c 786428 aa943a d2c25c f0e8a0"), "RPIPE": Kit.hex("3a1e34 643350 92546e be8490 e4bcb8"),
				"RWIRE": Kit.hex("48321c 80602a c0a048 ecd886")},
		],
		"ground": [
			{"name": "iron red", "RSAND": RSAND, "RLITTER": RLITTER, "RROCK": RROCK, "RSHORE": RSHORE, "RHIGH": RHIGH, "RSLAG": RSLAG},
			{"name": "ochre flats", "RSAND": Kit.hex("74501e a07434 b08440 c0964e e2c484"), "RLITTER": Kit.hex("40301c 604a2a 745a34 886c42 b49a62"),
				"RROCK": Kit.hex("382e2c 5a4a3e 7c6850 a08a68 ccb88e"), "RSHORE": Kit.hex("84683c b0925c c4a870 d6be88 f0e0b4"),
				"RHIGH": Kit.hex("60482c 8a6a40 a48252 ba9a66 e2ca96"), "RSLAG": Kit.hex("2a2624 423a34 564c42 6c6052 968870")},
			{"name": "purple ore", "RSAND": Kit.hex("4c2838 704054 805064 926074 bc909c"), "RLITTER": Kit.hex("2c1e2c 46303f 563c4c 684c5c 947482"),
				"RROCK": Kit.hex("2a2434 463c50 645668 867688 b2a2ae"), "RSHORE": Kit.hex("624858 8c6c7c a28290 b698a4 dcc6cc"),
				"RHIGH": Kit.hex("442c44 68485f 805e76 98768c c6a8b8"), "RSLAG": Kit.hex("201c26 342e3a 443c48 564c58 7c707c")},
		],
		"water": [
			{"name": "copper green", "RPOOL": RPOOL},
			{"name": "tea brown", "RPOOL": Kit.hex("38201c 522e24 704230 946248 c0946e ecd4ac")},
			{"name": "ink blue", "RPOOL": Kit.hex("18284a 223a62 325480 5078a0 82a8c2 cce0e6")},
		],
	}
