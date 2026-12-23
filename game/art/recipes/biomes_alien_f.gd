extends RefCounted
## Strange biomes, sixth part: GLOAM (16). BIOMES_CONTRACT.md section 8 interface (grounds, variants,
## build_variant, build, panels), discovered by game/art/biome_bake.gd by its file name.
## GLOAM is a forest so deep that its plants carry lamps: parasol trees with lantern fruit under the rim, stems that
## hold one great lantern out over the path. The light is amber and small; the ground stays dim and blue.
## Size classes are the home trees' (plants.gd: 33 to 48 px wide, 62 to 75 px tall).
## Colours: each belongs to one ramp of one channel (or "fixed"), so a palette pick recolours exactly.

const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")
const Plants = preload("res://game/art/recipes/plants.gd")
const Terrain = preload("res://game/art/recipes/terrain.gd")
const Kit = preload("res://game/art/recipes/strange_kit.gd")
const ArtSet = preload("res://game/art/art_set.gd")

const BIOMES := ["gloam"]
const CHANNELS := ["foliage", "ground", "water"]
const IDS := {16: "gloam"}
enum { K_OPEN, K_FOREST, K_ROCK, K_SHORE, K_WATER, K_HIGH, K_ICE, K_SPARE }

static func key(b: int) -> String:
	return IDS.get(b, "")

static func grounds(b: int) -> Dictionary:
	match key(b):
		"gloam":
			return _gloam_grounds()
	return {}

static func ramps(biome: String) -> Dictionary:
	match biome:
		"gloam":
			return _gloam_ramps()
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
		"gloam":
			_build_gloam(s, seed)

static func panels() -> Array:
	return [_gloam_panel()]

# ==================================================================================================
# GLOAM: a forest so deep that its plants carry their own lamps. Parasol trees with lantern fruit under the rim.
# ==================================================================================================

const LMOSS := [Color("#324a5a"), Color("#465e70"), Color("#4e6778"), Color("#587282"), Color("#7e949c")]
const LMOULD := [Color("#1e2438"), Color("#2c3450"), Color("#343d5a"), Color("#3e4864"), Color("#626e88")]
const LROCK := [Color("#30282e"), Color("#4c4046"), Color("#584b50"), Color("#66585b"), Color("#928488")]
const LSHORE := [Color("#7c7074"), Color("#a29490"), Color("#aea098"), Color("#bcafa4"), Color("#dcd2c4")]
const LPOOL := [Color("#0e1832"), Color("#162648"), Color("#203660"), Color("#3a5a84"), Color("#7c9cb4"), Color("#d6e2e2")]
const LHIGH := [Color("#405c50"), Color("#587866"), Color("#62846e"), Color("#6e9078"), Color("#9cb694")]
const LASH := [Color("#2e2c36"), Color("#484650"), Color("#54525b"), Color("#625f67"), Color("#8c898e")]
const LSTONE := [Color("#28293e"), Color("#464a62"), Color("#666c84"), Color("#8c93a4"), Color("#bec6cc")]
const LLEAF := [Color("#142e36"), Color("#22504e"), Color("#3a745c"), Color("#669c6a"), Color("#a8c884")]
const LFERN := [Color("#1e3e46"), Color("#306058"), Color("#568a6e"), Color("#92bc8a")]
const LLAMP := [Color("#7e3826"), Color("#c8682e"), Color("#f0a03a"), Color("#fcd470"), Color("#fff4c8")]
const LMOTH := [Color("#6a4e72"), Color("#b48cac"), Color("#ecd0d8")]
const LBARK := [Color("#261e24"), Color("#463634"), Color("#6a5246"), Color("#94785e"), Color("#c2a482")]

static func _gloam_grounds() -> Dictionary:
	return {
		K_OPEN: ["gloam_moss", 6.0, 5.0, 4.0, LMOSS[0]],
		K_FOREST: ["gloam_mould", 7.0, 5.0, 5.0, LMOULD[0]],
		K_ROCK: ["gloam_rock", 3.0, 4.0, 3.0, LROCK[0]],
		K_SHORE: ["gloam_shore", 2.0, 3.0, 2.0, LSHORE[0]],
		K_WATER: ["gloam_pool", 0.0, 0.0, 0.0, LPOOL[0]],
		K_HIGH: ["gloam_sward", 9.0, 5.0, 4.0, LHIGH[0]],
		K_SPARE: ["gloam_ash", 4.0, 3.0, 3.0, LASH[0]],
	}

static func _build_gloam(s, seed: int) -> void:
	s.add_ground("gloam_moss", _gl_litter(seed + 16001, LMOSS, 17.0, 0.0))
	s.add_ground("gloam_mould", _gl_litter(seed + 16002, LMOULD, 11.0, 0.6))
	s.add_ground("gloam_rock", Kit.g_rock(seed + 16003, LROCK))
	s.add_ground("gloam_shore", Kit.g_sand(seed + 16004, LSHORE, 0.4, 0.5))
	s.add_ground("gloam_pool", Kit.g_water(seed + 16005, LPOOL, 0.3))
	s.add_ground("gloam_sward", _gl_litter(seed + 16006, LHIGH, 15.0, 0.0))
	s.add_ground("gloam_ash", Kit.g_sand(seed + 16007, LASH, 0.3, 0.7))
	s.add_ground("gloam_cliff", Kit.g_cliff(seed + 16008, LSTONE, 6, 10))
	var w := "bio/gloam/"
	for v in 3:
		Kit.add(s, w + "tree_parasol%d" % v, _gl_parasol(v, seed + 16100 + v * 7))
		Kit.add(s, w + "tree_lamp%d" % v, _gl_lamp(v, seed + 16130 + v * 7))
	for v in 2:
		Kit.add(s, w + "tree_parasol_low%d" % v, _gl_parasol_low(v, seed + 16150 + v * 7))
		Kit.add(s, w + "tree_veil%d" % v, _gl_veil(v, seed + 16160 + v * 7))
		Kit.add(s, w + "stump%d" % v, _gl_stump(v, seed + 16170 + v * 7))
	Kit.add(s, w + "tree_lamp_low0", _gl_lamp(3, seed + 16180))
	for v in 3:
		Kit.add(s, w + "boulder%d" % v, _gl_boulder(v, seed + 16200 + v * 7))
		Kit.add(s, w + "tuft%d" % v, Kit.stamp(LTUFTS[v], {"h": LFERN[3], "l": LFERN[2], "m": LFERN[1], "d": LFERN[0]}, Kit.SWAY))
		Kit.add(s, w + "flower%d" % v, _gl_flower(v))
	Kit.add(s, w + "bush/berries", _gl_bush(seed + 16300, true))
	Kit.add(s, w + "bush/picked", _gl_bush(seed + 16300, false))

# --- Gloam grounds ---

## Fallen leaves on soft ground: broad quiet drifts, single small leaves lying about. `deep` = how many lie in heaps.
static func _gl_litter(seed: int, r: Array, gap: float, deep: float) -> Image:
	var im := Kit.soft(seed, [r[1], r[2], r[2], r[3]], [0.14, 0.5, 0.86], 3, 7)
	var leaf := [["33.", ".32", "..1"], [".33", "23.", "1.."], ["3..", "233", ".11"], [".3.", "232", ".1."]]
	for p: Vector2i in Kit.spread(seed + 5, gap):
		var h := Px.hash3(p.x, p.y, seed)
		var n := 2 if Px.rand01(p.x, p.y, seed + 1) < deep else 1
		for i in n:
			var rows: Array = leaf[(h >> (i * 3)) % 4]
			for y in rows.size():
				var row: String = rows[y]
				for x in row.length():
					if row[x] != ".":
						var k := int(row[x])
						if k == 3 and h % 7 == 0 and i == 0:
							k = 4
						Kit.wput(im, p.x + x + i * 4, p.y + y + i * 2, r[k if k != 1 else (0 if deep > 0.0 else 1)])
	return im

# --- Gloam sprites ---

## A lantern fruit on its thread: `n` px of thread, a dark calyx, a paper-thin skin with the light inside it.
## `size` 0 a bud, 1 small, 2 big. Remembers where it hangs in `src`, for the glow.
static func _gl_lantern(c: Image, x: int, y: int, n: int, size: int, src: Array) -> void:
	for i in n:
		Px.put(c, x, y + i, LBARK[1])
	var rows: Array = [[".g.", "3a2", "aa1"], ["..g..", ".gdg.", "1aa21", "aywa2", "ayya1", ".221."],
		["....g....", "..ggdg...", ".1aaa221.", "1aayaaa21", "aaywwyaa1", "aaywwyaa1", "1ayyyaa21", ".1aaaa21.", "..12211..", "....1...."]][size]
	var L := Px.img(c.get_width(), c.get_height())
	var ox: int = x - [1, 2, 4][size]
	Plants._stamp(L, ox, y + n, rows, {"g": LLEAF[2], "d": LLEAF[1], "1": LLAMP[1], "2": LLAMP[1], "a": LLAMP[2], "3": LLAMP[3], "y": LLAMP[3], "w": LLAMP[4]})
	Kit.on(c, L, LLAMP[0])
	src.append(Vector2i(x, y + n + [1, 3, 5][size]))

## Finish a lamp-bearing thing: outline, then two crisp rings of light round every lantern.
static func _gl_fin(c: Image, foot: Vector2i, src: Array, r: float, sh: Array) -> Dictionary:
	var t := Kit.fin(c, foot, Kit.SWAY, 3, sh)
	var o: Vector2i = t["origin"]
	var at: Array = []
	for p: Vector2i in src:
		at.append(p - foot + o)
	Kit.halo(t["img"], at, LLAMP[2], 0.26, 0.12, r, r + 2.6)
	return t

## A canopy like an open parasol, seen a little from above: broad leaves run from the crown to the rim and hang over it
## in points. (x, y) = middle of the rim, hw wide each way, hh high; the dark underside shows below.
static func _gl_canopy(c: Image, x: float, y: float, hw: float, hh: float, blades: int, sd: int, stem := true) -> void:
	var U := Px.img(c.get_width(), c.get_height())
	Px.ellipse(U, x, y + 1.0, hw * 0.84, hh * 0.42, LLEAF[0])
	c.blend_rect(U, Rect2i(0, 0, U.get_width(), U.get_height()), Vector2i.ZERO)
	var L := Px.img(c.get_width(), c.get_height())
	for px in range(floori(x - hw), ceili(x + hw)):
		var u := (px + 0.5 - x) / hw
		if absf(u) >= 1.0:
			continue
		var arch := sqrt(1.0 - u * u)
		var bl := (asin(u) / PI + 0.5) * blades
		var tip := (1.0 - absf(fposmod(bl, 1.0) * 2.0 - 1.0)) * (4.0 + 2.0 * Px.rand01(int(bl), 3, sd))
		var top := y - hh * pow(arch, 0.85)
		var bot := y + hh * 0.2 * arch - 1.5 + tip
		for py in range(floori(top), ceili(bot)):
			var h := clampf((y - py) / hh, 0.0, 0.98)
			var a := asin(clampf(u / sqrt(1.0 - h * h), -1.0, 1.0))
			var b := (a / PI + 0.5) * blades
			var fr := fposmod(b, 1.0)
			var t := 1.7 - u * 0.85 + h * 1.5 + (0.35 if fr < 0.5 else -0.35)
			if fr < 0.14:
				t -= 0.8                                                       # the fold between two leaves
			if py > bot - 2.0:
				t -= 0.7
			if Px.noise(px, py * 1.7, sd + int(b) * 5, 3.4) > 0.66:
				t += 0.7
			Px.put(L, px, py, LLEAF[clampi(roundi(t), 1, 4)])
	for i in (3 if stem else 0):
		Px.put(L, int(x), int(y - hh) - i, LBARK[3 if i else 2])
	Kit.on(c, L, P.INK_SOFT)

## Trunk with three root toes.
static func _gl_trunk(c: Image, x: float, gy: float, tx: float, ty: float, bow: float, w: float, sd: int) -> void:
	var L := Px.img(c.get_width(), c.get_height())
	Kit.bend(L, Vector2(x - 1, gy - 5), Vector2(x - 4, gy - 2), Vector2(x - 8, gy), w * 0.7, 0.8, LBARK)
	Kit.bend(L, Vector2(x + 1, gy - 5), Vector2(x + 4, gy - 3), Vector2(x + 8, gy - 1), w * 0.7, 0.8, LBARK, 0.0, 1)
	Kit.bend(L, Vector2(x, gy), Vector2(x + bow, (gy + ty) * 0.5), Vector2(tx, ty), w, w * 0.55, LBARK, 0.0)
	Kit.on(c, L, P.INK_SOFT)

## Lead kind: the parasol tree, lantern fruit under its rim.
static func _gl_parasol(v: int, sd: int) -> Dictionary:
	var c := Px.img(96, 104)
	var gy := 92.0
	var src: Array = []
	match v:
		0:
			_gl_trunk(c, 48.0, gy, 47.0, gy - 44, -3.0, 3.0, sd)
			_gl_canopy(c, 47.0, gy - 45, 18.0, 17.0, 6, sd)
			_gl_lantern(c, 36, int(gy) - 41, 5, 1, src)
			_gl_lantern(c, 58, int(gy) - 41, 9, 1, src)
		1:
			_gl_trunk(c, 48.0, gy, 50.0, gy - 38, 4.0, 3.2, sd)
			_gl_canopy(c, 50.0, gy - 38, 19.0, 15.0, 7, sd)
			_gl_lantern(c, 39, int(gy) - 34, 8, 1, src)
			_gl_lantern(c, 60, int(gy) - 35, 4, 1, src)
		2:
			_gl_trunk(c, 48.0, gy, 48.0, gy - 52, 3.0, 2.8, sd)
			_gl_canopy(c, 47.0, gy - 33, 16.5, 11.0, 6, sd + 1)
			_gl_canopy(c, 48.0, gy - 52, 12.0, 12.0, 5, sd)
			_gl_lantern(c, 37, int(gy) - 29, 4, 1, src)
			_gl_lantern(c, 57, int(gy) - 48, 5, 1, src)
	Kit.dusk(c, int(gy) - 14, [LBARK], 2)
	return _gl_fin(c, Vector2i(48, 93), src, 4.6, [15.0, 5.0, 2.0, 0.5])

## The knee-high one: a parasol still in the grass, one bud under it.
static func _gl_parasol_low(v: int, sd: int) -> Dictionary:
	var c := Px.img(64, 60)
	var gy := 48.0
	var s := 1 if v == 0 else -1
	var src: Array = []
	Kit.bend(c, Vector2(32, gy), Vector2(32 - 2 * s, gy - 5), Vector2(32 + s, gy - 10), 1.8, 1.2, LBARK)
	_gl_canopy(c, 32.0 + s, gy - 10, 11.0, 9.0, 5, sd)
	_gl_lantern(c, 32 + 7 * s, int(gy) - 8, 1, 0, src)
	return _gl_fin(c, Vector2i(32, 49), src, 2.4, [9.0, 3.6, 1.5, 0.5])

## Second kind, in clumps: a stem that curls over at the top and holds one great lantern out, like a street lamp.
## 3 is the knee-high one.
static func _gl_lamp(v: int, sd: int) -> Dictionary:
	var c := Px.img(96, 104)
	var gy := 92.0
	var src: Array = []
	var stems: Array = [[[46, 60, 1, 2]], [[41, 56, -1, 2], [54, 38, 1, 1]], [[51, 64, -1, 2], [44, 36, -1, 1]], [[47, 24, 1, 1]]][v]
	for q in stems:
		var x: float = q[0]
		var h: float = q[1]
		var d: float = q[2]
		var big: int = q[3]
		var r := 7.5 if big == 2 else 5.0
		if v == 3:
			r = 4.0
		var L := Px.img(96, 104)
		var w := 2.8 if big == 2 else 2.0
		var top := gy - h + r
		Kit.bend(L, Vector2(x, gy), Vector2(x - d * 5.0, gy - h * 0.45), Vector2(x - d * 1.0, top), w, w * 0.72, LLEAF)
		for i in 15:                                                     # the crook
			var a := PI - i / 14.0 * PI * 1.08
			var p := Vector2(x - d * 1.0 + d * (r + cos(a) * r), top - sin(a) * r)
			Kit.bend(L, p, p, p + Vector2(0.4, 0.2), w * (0.74 - i * 0.02), w * (0.74 - i * 0.02), LLEAF)
		Kit.on(c, L, P.INK_SOFT)
		var ex := int(x - d * 1.0 + d * r * 2.0)
		_gl_lantern(c, ex, int(top) + 1, 2 if big == 2 else 1, big, src)
		if big == 2:                                                     # a leaf half way up, on the outer side
			_gl_leaf(c, x - d * 3.0, gy - h * 0.5, -d, 11.0)
	for q in [[-1, 10.0], [1, 9.0]] if v != 3 else [[-1, 6.0], [1, 5.0]]:
		_gl_leaf(c, 47.0 + q[0], gy - 1.0, q[0], q[1])
	Kit.dusk(c, int(gy) - 12 if v < 3 else int(gy) - 3, [LLEAF], 2)
	return _gl_fin(c, Vector2i(47, 93), src, 6.4 if v < 3 else 4.0, [11.0 if v < 3 else 7.0, 4.2, 2.0, 0.5])

## One broad leaf reaching out and drooping, `d` = -1 left, 1 right.
static func _gl_leaf(c: Image, x: float, y: float, d: float, n: float) -> void:
	var L := Px.img(c.get_width(), c.get_height())
	for i in int(n) + 1:
		var f := i / n
		var px := int(x + d * i)
		var cy := y - sin(f * 2.3) * n * 0.55
		var w := sin(minf(f * 1.15 + 0.12, 1.0) * PI) * n * 0.2 + 0.8
		for py in range(floori(cy - w), ceili(cy + w)):
			Px.put(L, px, py, LLEAF[(3 if d < 0.0 else 2) if py < cy else 1])
	Kit.on(c, L, P.INK_SOFT)

## Rare: a veil tree. A round crown whose shoots hang to the ground like a curtain, buds of light caught in it.
static func _gl_veil(v: int, sd: int) -> Dictionary:
	var c := Px.img(96, 104)
	var gy := 92.0
	var x := 48.0
	var src: Array = []
	var hw := 18.0 if v == 0 else 16.0
	var top := gy - (62.0 if v == 0 else 68.0)
	_gl_trunk(c, x, gy, x, gy - 40, 2.0, 4.0, sd)
	var L := Px.img(96, 104)
	for px in range(int(x - hw), int(x + hw)):
		var u := (px + 0.5 - x) / hw
		var arch := sqrt(maxf(1.0 - u * u, 0.0))
		var st := int(floorf((px - x + 40.0) / 4.0))
		var within := posmod(int(px - x + 40.0), 4)
		var y0 := top + 17.0 * (1.0 - arch)
		var ln := (0.62 + 0.36 * Px.rand01(st, 1, sd)) * (gy - top)
		if absf(u) < 0.34:
			ln *= 0.62                                                     # parted in the middle: the trunk shows
		var y1 := minf(top + ln, gy - 4.0) - absf(within - 1.5) * 1.6
		var tn := 2.2 - u * 0.9 + (Px.rand01(st, 2, sd) - 0.5) * 1.1
		for py in range(floori(y0), ceili(y1)):
			var f := (py - top) / (gy - top)
			var t := tn + 1.1 * clampf(1.0 - f * 2.6 + (Px.rand01(st, 4, sd) - 0.5) * 0.7, 0.0, 1.0) - f * 0.9 + (0.5 if within == 0 else (-0.6 if within == 3 else 0.0))
			if Px.noise(px * 1.3, py * 0.8, sd + st, 3.6) > 0.68:
				t += 0.7
			Px.put(L, px, py, LLEAF[clampi(roundi(t), 0, 4)])
	Kit.on(c, L, P.INK_SOFT)
	for q in ([[-11, 26], [9, 20], [-4, 38], [13, 40]] if v == 0 else [[-9, 34], [8, 24], [11, 46]]):
		_gl_lantern(c, int(x) + q[0], int(top) + q[1], 0, 0, src)
	Kit.dusk(c, int(gy) - 14, [LLEAF, LBARK], 2)
	return _gl_fin(c, Vector2i(48, 93), src, 2.6, [16.0, 5.4, 2.0, 0.5])

static func _gl_stump(v: int, sd: int) -> Dictionary:
	var c := Px.img(48, 40)
	var src: Array = []
	Kit.stub(c, 22.0 if v == 0 else 26.0, 28, 5.0 if v == 0 else 6.0, 6 if v == 0 else 4, LBARK, [LBARK[4], LBARK[3], LBARK[2]], sd)
	if v == 0:                                                           # a lantern left lying, out
		var L := Px.img(48, 40)
		Plants._stamp(L, 30, 24, [".34.", "2332", "1221"], {"4": LFERN[3], "3": LFERN[2], "2": LFERN[1], "1": LFERN[0]})
		Kit.on(c, L, P.INK_SOFT)
	return Kit.fin(c, Vector2i(24, 29), 0, 0, [9.0, 4.0, 1.0, 0.0])

static func _gl_boulder(v: int, sd: int) -> Dictionary:
	var c := Px.img(64, 60)
	var gy := 48.0
	var src: Array = []
	match v:
		0:
			Kit.rock(c, 32.0, gy, 13.0, 9.5, sd, LSTONE, P.INK_SOFT)
			_gl_moss(c, sd, 3)
		1:
			Kit.rock(c, 27.0, gy - 1, 10.0, 8.5, sd, LSTONE, P.INK_SOFT)
			Kit.rock(c, 39.0, gy, 7.0, 5.0, sd + 1, LSTONE, P.INK_SOFT)
			_gl_moss(c, sd, 2)
		2:
			Kit.rock(c, 33.0, gy, 11.0, 11.0, sd, LSTONE, P.INK_SOFT)
			_gl_moss(c, sd, 4)
	return Kit.fin(c, Vector2i(32, 48), 0, 0, [12.0, 4.8, 2.0, 0.0])

## Moss on whatever faces up, `n` px thick, ragged below.
static func _gl_moss(c: Image, sd: int, n: int) -> void:
	for x in c.get_width():
		for y in c.get_height():
			if c.get_pixel(x, y).a > 0.5:
				if Kit.idx(LSTONE, c.get_pixel(x, y + 1)) < 0:
					break
				var k := n + Px.hash3(x / 2, 7, sd) % 3
				for i in k:
					Px.tint(c, x, y + i, LLEAF[(4 if x < c.get_width() / 2 else 3) if i == 0 else (3 if i < k - 1 else 2)])
				break

const LTUFTS := [
	["...hh.....", "..h..l.h..", ".h.l..l.h.", ".l.l.ml.l.", "..mlmm.m..", "...mdmm..."],
	["..h....", ".h.l.h.", ".l.m..h", "..lm.l.", "..mdm..", "..ddm.."],
	[".hh..h..", "h..l..h.", "l.h.l.l.", ".l.lm.m.", ".m.mdm..", "..mdd..."],
]

## Flat: pale moth flowers, open at dusk; the last one is two lantern buds on the ground.
static func _gl_flower(v: int) -> Dictionary:
	var c := Px.img(26, 24)
	var g := {"a": LMOTH[0], "p": LMOTH[1], "w": LMOTH[2], "o": LLAMP[1], "y": LLAMP[3], "l": LFERN[2], "m": LFERN[1], "d": LFERN[0]}
	match v:
		0:
			Plants._stamp(c, 5, 4, ["w.w......", "pyp..w.w.", ".a...pyp.", ".l.m..a..", "..ml.ml..", "...dmd..."], g)
		1:
			Plants._stamp(c, 5, 5, ["...w.w...", ".l.pyp...", "..m.a..l.", "..ml..m..", "...dmd..."], g)
		2:
			Plants._stamp(c, 6, 5, [".l...l..", "l.m.m.l.", "yo.m.yo.", "oo.d.oo."], g)
	return Kit.fin(c, Vector2i(11, c.get_used_rect().end.y), 0)

## Food: a low heap of broad leaves.
static func _gl_bush(sd: int, ripe: bool) -> Dictionary:
	var c := Px.img(56, 48)
	_gl_canopy(c, 18.0, 29.0, 9.5, 10.0, 4, sd, false)
	_gl_canopy(c, 37.0, 29.0, 9.5, 9.5, 4, sd + 3, false)
	_gl_canopy(c, 27.0, 32.0, 11.0, 13.0, 5, sd + 6, false)
	if ripe:
		for q in [[-10, -9], [-3, -13], [5, -12], [11, -9], [-13, -4], [0, -7], [-6, -3], [6, -5], [13, -4]]:
			Kit.berry(c, 27 + q[0], 34 + q[1])
	return Kit.fin(c, Vector2i(27, 36), 0, 0, [13.0, 5.0, 2.0, 0.0])

static func _gloam_panel() -> Dictionary:
	var gr := _gloam_grounds()
	var w := "bio/gloam/"
	return Kit.panel("gloam", "Gloam forest", "strange planet", {".": gr[K_OPEN], "f": gr[K_FOREST], "r": gr[K_ROCK],
			"s": gr[K_SHORE], "~": gr[K_WATER], "^": gr[K_HIGH], "i": gr[K_WATER], "b": gr[K_SPARE]},
		{"tree": [w + "tree_parasol0", w + "tree_parasol1", w + "tree_parasol2", w + "tree_parasol_low0", w + "tree_parasol_low1",
			w + "tree_lamp0", w + "tree_lamp1", w + "tree_lamp2", w + "tree_lamp_low0", w + "tree_veil0", w + "tree_veil1"],
			"boulder": [w + "boulder0", w + "boulder1", w + "boulder2"],
			"tuft": [w + "tuft0", w + "tuft1", w + "tuft2"], "flower": [w + "flower0", w + "flower1", w + "flower2"],
			"bush": [w + "bush/berries"]},
		{"cliff": "gloam_cliff", "nomirror": ["cliff", "farmland", "gloam_cliff"], "cliff_top": LHIGH[4],
			"shallow": LPOOL[4], "foam": LPOOL[5]}, 16500)

static func _gloam_ramps() -> Dictionary:
	return {
		"fixed": [P.BERRY, LBARK],
		"foliage": [
			{"name": "amber lamps", "LLEAF": LLEAF, "LFERN": LFERN, "LLAMP": LLAMP, "LMOTH": LMOTH},
			{"name": "rose lamps", "LLEAF": Kit.hex("2a2048 443664 665284 9478a4 ccaac4"), "LFERN": Kit.hex("30304e 4e4a6c 7a7096 b4a6c0"),
				"LLAMP": Kit.hex("7a2440 c04c5a ee8478 fcc0a0 fff0dc"), "LMOTH": Kit.hex("4a6a5a 8cb494 d4ecc8")},
			{"name": "straw lamps", "LLEAF": Kit.hex("3a2424 5e3c32 865c40 b48a56 e0c084"), "LFERN": Kit.hex("443430 6a5040 987850 c8ac74"),
				"LLAMP": Kit.hex("5e5a1e 989430 ccc84c ecec8c fcfcd8"), "LMOTH": Kit.hex("3e5a80 7ea0c0 cce4ee")},
		],
		"ground": [
			{"name": "blue dusk", "LMOSS": LMOSS, "LMOULD": LMOULD, "LROCK": LROCK, "LSHORE": LSHORE, "LHIGH": LHIGH, "LASH": LASH, "LSTONE": LSTONE},
			{"name": "plum dusk", "LMOSS": Kit.hex("4e3e58 665470 705e79 7c6a84 a090a4"), "LMOULD": Kit.hex("2a2034 40304c 4a3a56 564662 7a6a84"),
				"LROCK": Kit.hex("262c36 3e4854 4a5460 58626e 848e98"), "LSHORE": Kit.hex("867868 ac9c86 b8a892 c6b8a2 e4dac4"),
				"LHIGH": Kit.hex("565a40 727852 7e845a 8c9266 b6ba8a"), "LASH": Kit.hex("342c30 4e464a 5a5256 686064 928a8c"),
				"LSTONE": Kit.hex("38283a 5c485a 80687a a68e9a d2c2c2")},
			{"name": "green dusk", "LMOSS": Kit.hex("36503e 4c6a54 56755e 62826a 889f88"), "LMOULD": Kit.hex("1c3028 2a463a 325042 3e5e4e 647f70"),
				"LROCK": Kit.hex("363028 544c40 60584a 6e6656 9a9280"), "LSHORE": Kit.hex("747a78 989e98 a4aaa2 b2b8ae d4d8cc"),
				"LHIGH": Kit.hex("6a6040 8a7e54 968a5e a4986c c8be92"), "LASH": Kit.hex("2a3032 444c4c 505858 5e6666 889090"),
				"LSTONE": Kit.hex("303028 50524a 74766a 9a9c8c c8c8b4")},
		],
		"water": [
			{"name": "night blue", "LPOOL": LPOOL},
			{"name": "wine dark", "LPOOL": Kit.hex("260e2a 3a1a40 502856 744a78 aa88a8 e8dae2")},
			{"name": "pine dark", "LPOOL": Kit.hex("0a2626 123a38 1a4e4a 367268 7ca898 d8eadc")},
		],
	}
