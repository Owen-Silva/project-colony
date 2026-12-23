extends RefCounted
## Strange biomes, sixth part: GLOAM (16) and CAUSTIC (21). BIOMES_CONTRACT.md section 8 interface (grounds, variants,
## build_variant, build, panels), discovered by game/art/biome_bake.gd by its file name.
## GLOAM is a forest so deep that its plants carry lamps: parasol trees with lantern fruit under the rim, stems that
## hold one great lantern out over the path. The light is amber and small; the ground stays dim and blue.
## CAUSTIC is a fen that eats wood: drowned grey snags with a sulphur line where the water stood, old man's moss on what
## is left of their arms, and pitcher plants, the only thing that likes it here.
## Size classes are the home trees' (plants.gd: 33 to 48 px wide, 62 to 75 px tall).
## Colours: each belongs to one ramp of one channel (or "fixed"), so a palette pick recolours exactly.

const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")
const Plants = preload("res://game/art/recipes/plants.gd")
const Terrain = preload("res://game/art/recipes/terrain.gd")
const Kit = preload("res://game/art/recipes/strange_kit.gd")
const ArtSet = preload("res://game/art/art_set.gd")

const BIOMES := ["gloam", "caustic"]
const CHANNELS := ["foliage", "ground", "water"]
const IDS := {16: "gloam", 21: "caustic"}
enum { K_OPEN, K_FOREST, K_ROCK, K_SHORE, K_WATER, K_HIGH, K_ICE, K_SPARE }

static func key(b: int) -> String:
	return IDS.get(b, "")

static func grounds(b: int) -> Dictionary:
	match key(b):
		"gloam":
			return _gloam_grounds()
		"caustic":
			return _caustic_grounds()
	return {}

static func ramps(biome: String) -> Dictionary:
	match biome:
		"gloam":
			return _gloam_ramps()
		"caustic":
			return _caustic_ramps()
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
		"caustic":
			_build_caustic(s, seed)

static func panels() -> Array:
	return [_gloam_panel(), _caustic_panel()]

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
static func _gl_leaf(c: Image, x: float, y: float, d: float, n: float, ramp: Array = LLEAF) -> void:
	var L := Px.img(c.get_width(), c.get_height())
	for i in int(n) + 1:
		var f := i / n
		var px := int(x + d * i)
		var cy := y - sin(f * 2.3) * n * 0.55
		var w := sin(minf(f * 1.15 + 0.12, 1.0) * PI) * n * 0.2 + 0.8
		for py in range(floori(cy - w), ceili(cy + w)):
			Px.put(L, px, py, ramp[(3 if d < 0.0 else 2) if py < cy else 1])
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

# ==================================================================================================
# CAUSTIC: a fen that eats wood. Grey snags, one yellow tide line round everything that stands in it, pitcher plants.
# ==================================================================================================

const QMUD := [Color("#5e6436"), Color("#808650"), Color("#8a9058"), Color("#969b62"), Color("#b8bb8e")]
const QFEN := [Color("#30331f"), Color("#454928"), Color("#4f5330"), Color("#5b5f39"), Color("#82845a")]
const QROCK := [Color("#3a3228"), Color("#5a5040"), Color("#665c4a"), Color("#746a56"), Color("#a0967e")]
const QCHALK := [Color("#a49e84"), Color("#cac4aa"), Color("#d3ceb6"), Color("#dcd8c4"), Color("#f0eee0")]
const QPOOL := [Color("#544618"), Color("#7e6c2a"), Color("#968438"), Color("#b49e4e"), Color("#d2c07a"), Color("#f0e8c4")]
const QHIGH := [Color("#60664c"), Color("#848a68"), Color("#8f9572"), Color("#9ba17e"), Color("#bcc09e")]
const QSPARE := [Color("#48443a"), Color("#666252"), Color("#726e5c"), Color("#807c68"), Color("#a6a28c")]
const QSTONE := [Color("#3a3c3a"), Color("#5c605a"), Color("#84887e"), Color("#aeb0a4"), Color("#dadace")]
const QWOOD := [Color("#342c2a"), Color("#544a44"), Color("#786c62"), Color("#988a7c"), Color("#bcb0a0")]
const QMOSS := [Color("#2a341e"), Color("#3e4a26"), Color("#566430"), Color("#73803c"), Color("#9aa256")]
const QJUG := [Color("#424822"), Color("#666e2e"), Color("#868c3c"), Color("#a4a24e"), Color("#c4be78")]
const QLIP := [Color("#44161e"), Color("#842c36"), Color("#ba5c4e")]
const QREED := [Color("#3a4022"), Color("#60662e"), Color("#8e903e"), Color("#c2be6c")]
const QTIDE := [Color("#a0781a"), Color("#d2a82e"), Color("#eed266")]

static func _caustic_grounds() -> Dictionary:
	return {
		K_OPEN: ["caustic_mud", 6.0, 5.0, 4.0, QMUD[0]],
		K_FOREST: ["caustic_fen", 7.0, 5.0, 5.0, QFEN[0]],
		K_ROCK: ["caustic_rock", 3.0, 4.0, 3.0, QROCK[0]],
		K_SHORE: ["caustic_chalk", 2.0, 3.0, 2.0, QCHALK[0]],
		K_WATER: ["caustic_pool", 0.0, 0.0, 0.0, QPOOL[0]],
		K_HIGH: ["caustic_sedge", 9.0, 5.0, 4.0, QHIGH[0]],
		K_SPARE: ["caustic_silt", 4.0, 3.0, 3.0, QSPARE[0]],
	}

static func _build_caustic(s, seed: int) -> void:
	s.add_ground("caustic_mud", _cs_mud(seed + 21001, QMUD, 18.0, true))
	s.add_ground("caustic_fen", _cs_mud(seed + 21002, QFEN, 15.0, false))
	s.add_ground("caustic_rock", Kit.g_rock(seed + 21003, QROCK))
	s.add_ground("caustic_chalk", Kit.g_sand(seed + 21004, QCHALK, 0.2, 0.5))
	s.add_ground("caustic_pool", Kit.g_water(seed + 21005, QPOOL, 0.2))
	s.add_ground("caustic_sedge", _gl_litter(seed + 21006, QHIGH, 15.0, 0.0))
	s.add_ground("caustic_silt", Kit.g_sand(seed + 21007, QSPARE, 0.3, 0.6))
	s.add_ground("caustic_cliff", Kit.g_strata(seed + 21008, QSTONE, [[10, 3], [5, 1], [13, 2], [8, 3], [4, 1], [14, 2], [10, 2]]))
	var w := "bio/caustic/"
	for v in 3:
		Kit.add(s, w + "tree_snag%d" % v, _cs_snag(v, seed + 21100 + v * 7))
		Kit.add(s, w + "tree_pitcher%d" % v, _cs_pitcher(v, seed + 21130 + v * 7))
	for v in 2:
		Kit.add(s, w + "tree_snag_low%d" % v, _cs_snag_low(v, seed + 21150 + v * 7))
		Kit.add(s, w + "tree_stilt%d" % v, _cs_stilt(v, seed + 21160 + v * 7))
		Kit.add(s, w + "stump%d" % v, _cs_stump(v, seed + 21170 + v * 7))
	Kit.add(s, w + "tree_pitcher_low0", _cs_pitcher(3, seed + 21180))
	for v in 3:
		Kit.add(s, w + "boulder%d" % v, _cs_boulder(v, seed + 21200 + v * 7))
		Kit.add(s, w + "tuft%d" % v, Kit.stamp(QTUFTS[v], {"h": QREED[3], "l": QREED[2], "m": QREED[1], "d": QREED[0]}, Kit.SWAY))
		Kit.add(s, w + "flower%d" % v, _cs_flower(v))
	Kit.add(s, w + "bush/berries", _cs_bush(seed + 21300, true))
	Kit.add(s, w + "bush/picked", _cs_bush(seed + 21300, false))

# --- Caustic grounds ---

## Mud with quiet drifts. `crust`: thin plates of dried chalk lie on it in twos and threes; else sunk twigs and bubbles.
static func _cs_mud(seed: int, r: Array, gap: float, crust: bool) -> Image:
	var im := Kit.soft(seed, [r[1], r[2], r[2], r[3]], [0.16, 0.5, 0.84], 3, 6)
	var bits := [[".344.", "33343", ".111."], [".34", "333", "11."], ["343.", ".333", "..11"]] if crust \
		else [["3...", ".33.", "..13"], [".3.", "3.1", ".1."], ["33", "11"]]
	for p: Vector2i in Kit.spread(seed + 5, gap):
		var h := Px.hash3(p.x, p.y, seed)
		for i in 1 + (h >> 4) % 2:
			var rows: Array = bits[(h >> (i * 2)) % 3]
			for y in rows.size():
				var row: String = rows[y]
				for x in row.length():
					if row[x] != ".":
						Kit.wput(im, p.x + x + i * 6, p.y + y + i * 3, r[int(row[x])])
	return im

# --- Caustic sprites ---

## The tide line: a crust of sulphur round whatever stands there, at row `y`, two or three px thick and uneven.
static func _cs_tide(c: Image, y: int, sd: int) -> void:
	for x in c.get_width():
		var y0 := y + int(Px.noise(x, 3.0, sd, 3.0) * 3.0) - 1
		var n := 3 + Px.hash3(x / 2, 5, sd) % 2
		for i in n:
			Px.tint(c, x, y0 + i, QTIDE[2 if i == 0 and x < c.get_width() / 2 else (1 if i < n - 1 else 0)])

## An arm of a snag: two straight lengths with an elbow, a bare twig, and one curtain of old man's moss hanging off
## it. `moss`: [from, to along the arm 0..1, longest hank], empty = bare.
static func _cs_arm(c: Image, a: Vector2, m: Vector2, b: Vector2, w: float, moss: Array, sd: int) -> void:
	if moss:
		_cs_curtain(c, a, m, b, moss, sd)
	var L := Px.img(c.get_width(), c.get_height())
	Kit.bend(L, a, (a + m) * 0.5, m, w, w * 0.75, QWOOD)
	Kit.bend(L, m, (m + b) * 0.5, b, w * 0.75, 0.6, QWOOD)
	var o := (m - a).normalized()
	Kit.bend(L, m, m + o * 3.0, m + o * 6.0 + Vector2(0, 1.0), w * 0.6, 0.5, QWOOD)
	Kit.on(c, L, P.INK_SOFT)

## One mass of moss: three pixel strands side by side, two long points, darker the lower it hangs.
static func _cs_curtain(c: Image, a: Vector2, m: Vector2, b: Vector2, moss: Array, sd: int) -> void:
	var M := Px.img(c.get_width(), c.get_height())
	var p := a.lerp(m, moss[0] * 2.0) if moss[0] < 0.5 else m.lerp(b, moss[0] * 2.0 - 1.0)
	var q := a.lerp(m, moss[1] * 2.0) if moss[1] < 0.5 else m.lerp(b, moss[1] * 2.0 - 1.0)
	var x0 := roundi(minf(p.x, q.x))
	var x1 := roundi(maxf(p.x, q.x))
	for px in range(x0, x1 + 1):
		var f := float(px - x0) / maxf(x1 - x0, 1)
		var k := clampf((px - a.x) / (m.x - a.x), 0.0, 1.0)
		var top := lerpf(a.y, m.y, k) if k < 1.0 else lerpf(m.y, b.y, clampf((px - m.x) / (b.x - m.x), 0.0, 1.0))
		var st := (px - x0) / 3
		var n: float = moss[2] * (0.42 + 0.58 * absf(sin((f * 1.7 + 0.2) * PI))) - 3.0 * Px.rand01(st, 1, sd) - absf(posmod(px - x0, 3) - 1)
		for i in int(maxf(n, 2.0)):
			var t: float = 3.1 - 2.0 * i / moss[2] - f * 0.5 + [0.5, 0.0, -0.8][posmod(px - x0, 3)]
			Px.put(M, px, int(top) + i, QMOSS[clampi(roundi(t), 0, 4)])
	Kit.on(c, M, P.INK_SOFT)

## Trunk of a snag: a wide ridged foot like a swamp cypress, a torn top, splits in the bark.
static func _cs_trunk(c: Image, x: float, gy: float, h: float, lean: float, w: float, sd: int) -> void:
	var L := Px.img(c.get_width(), c.get_height())
	for py in range(int(gy - h - 8), int(gy) + 1):
		var k := gy - py
		var f := k / h
		var hw := lerpf(w, w * 0.6, minf(f, 1.0)) + w * 1.3 * exp(-k / 5.5)
		var cx := x + lean * f + sin(f * 5.0 + sd) * 0.8
		for px in range(roundi(cx - hw), roundi(cx + hw)):
			var u := (px + 0.5 - cx) / hw
			if k > h - 2.0 + 8.0 * maxf(0.0, 1.0 - absf(u + 0.25) * 1.5) - 4.0 * Px.rand01(px, 2, sd):
				continue                                                       # torn off, one long splinter left standing
			if k < 2.6 * absf(sin((u + 1.0) * PI * 1.5)) - 0.6:
				continue                                                       # the toes
			var t := 2.6 - u * 1.4
			if k < 20.0 and fposmod((u + 1.0) * 1.5 + 0.12, 1.0) < 0.24:
				t -= 1.1
			var g := Px.noise(px * 1.7, py * 0.28, sd, 2.4)
			t += -0.9 if g > 0.72 else (0.6 if g < 0.24 else 0.0)
			Px.put(L, px, py, QWOOD[clampi(roundi(t), 0, 4)])
	Kit.on(c, L, P.INK_SOFT)

## Lead kind: the snag.
static func _cs_snag(v: int, sd: int) -> Dictionary:
	var c := Px.img(96, 104)
	var gy := 92.0
	match v:
		0:
			_cs_arm(c, Vector2(48, gy - 38), Vector2(58, gy - 43), Vector2(65, gy - 52), 2.4, [0.3, 0.86, 23.0], sd + 1)
			_cs_trunk(c, 48.0, gy, 57.0, -2.0, 5.4, sd)
			_cs_arm(c, Vector2(46, gy - 47), Vector2(36, gy - 50), Vector2(28, gy - 47), 2.4, [0.34, 0.92, 26.0], sd + 2)
		1:
			_cs_arm(c, Vector2(50, gy - 33), Vector2(39, gy - 39), Vector2(30, gy - 37), 2.6, [0.36, 0.94, 23.0], sd + 1)
			_cs_trunk(c, 47.0, gy, 50.0, 5.0, 5.8, sd)
			_cs_arm(c, Vector2(52, gy - 40), Vector2(62, gy - 43), Vector2(68, gy - 51), 2.2, [], sd + 2)
		2:
			_cs_trunk(c, 47.0, gy, 40.0, 7.0, 5.6, sd + 3)
			_cs_arm(c, Vector2(48, gy - 26), Vector2(42, gy - 42), Vector2(38, gy - 63), 3.6, [], sd + 1)
			_cs_arm(c, Vector2(42, gy - 42), Vector2(33, gy - 45), Vector2(27, gy - 42), 2.0, [0.3, 0.94, 24.0], sd + 2)
			_cs_arm(c, Vector2(53, gy - 33), Vector2(62, gy - 38), Vector2(68, gy - 46), 2.2, [0.36, 0.84, 18.0], sd + 3)
	Kit.dusk(c, int(gy) - 7, [QWOOD, QMOSS], 2)
	_cs_tide(c, int(gy) - 12, sd)
	return Kit.fin(c, Vector2i(48, 93), Kit.SWAY, 0, [15.0, 5.0, 2.0, 0.5])

## Knee high: what the fen left of one.
static func _cs_snag_low(v: int, sd: int) -> Dictionary:
	var c := Px.img(64, 60)
	var gy := 48.0
	_cs_trunk(c, 32.0, gy, 17.0 if v == 0 else 13.0, -2.0 if v == 0 else 3.0, 4.6 if v == 0 else 5.2, sd)
	Kit.dusk(c, int(gy) - 4, [QWOOD], 2)
	_cs_tide(c, int(gy) - 8, sd)
	return Kit.fin(c, Vector2i(32, 49), Kit.SWAY, 0, [11.0, 4.0, 1.5, 0.5])

## One pitcher: a leaf rolled into a jug `h` tall and `w` wide each way, a red lip, a lid held over the mouth. `d` = lean.
static func _cs_jug(c: Image, x: float, gy: float, h: float, w: float, d: float, sd: int) -> void:
	var top := gy - h
	var mx := x + d * h * 0.16
	var lid := Px.img(c.get_width(), c.get_height())
	var lx := mx + d * w * 0.55
	var ly := top - w * 1.05
	for py in range(int(ly - w * 1.3), int(top + 1)):                     # the lid: a leaf held up over the mouth, on a strap
		for px in range(int(lx - w * 1.6), int(lx + w * 1.6)):
			var u := (px + 0.5 - lx) / (w * 1.15)
			var q := (py + 0.5 - ly - u * d * w * 0.5) / (w * (0.62 - 0.12 * u * d))
			if u * u + q * q < 1.0:
				var t := 3.2 - u * 0.7 - q * 1.1
				Px.put(lid, px, py, QLIP[1] if absf(q - 0.15) < 0.12 and absf(u) < 0.7 else QJUG[clampi(roundi(t), 1, 4)])
			elif py > ly and absf(px + 0.5 - mx - d * w * 0.5) < 1.6:
				Px.put(lid, px, py, QJUG[1])
	Kit.on(c, lid, P.INK_SOFT)
	var L := Px.img(c.get_width(), c.get_height())
	for py in range(int(top), int(gy) + 1):
		var f := (py - top) / h
		var hw := w * (lerpf(0.86, 0.66, smoothstep(0.0, 0.2, f)) if f < 0.2 else (lerpf(0.66, 1.1, smoothstep(0.2, 0.66, f)) if f < 0.66 else lerpf(1.1, 0.45, smoothstep(0.66, 1.06, f))))
		var cx := mx + (x - mx) * sin(f * PI * 0.5)
		for px in range(floori(cx - hw), ceili(cx + hw)):
			var u := (px + 0.5 - cx) / maxf(hw, 1.0)
			var t := 3.0 - u * 1.4 - f * 0.9
			if Px.noise(px * 1.4, py * 0.6, sd, 3.0) > 0.66:
				t += 0.6
			var col: Color = QJUG[clampi(roundi(t), 0, 4)]
			var a := asin(clampf(u, -1.0, 1.0)) / PI * 5.0
			if f < 0.5 - 0.26 * Px.rand01(int(floorf(a) + 9.0), 1, sd) and absf(fposmod(a, 1.0) - 0.5) < 0.16:
				col = QLIP[1 if u < 0.3 else 0]                                # veins run down from the lip
			Px.put(L, px, py, col)
	Px.ellipse(L, mx, top + 0.5, w * 0.98, w * 0.4 + 1.0, QLIP[1])
	for px in range(int(mx - w), int(mx + 1)):
		Px.tint(L, px, int(top - w * 0.3 * sqrt(maxf(1.0 - pow((px - mx) / w, 2.0), 0.0))) , QLIP[2])
		Px.tint(L, px, int(top + 1 + w * 0.36 * sqrt(maxf(1.0 - pow((px - mx) / w, 2.0), 0.0))), QLIP[2])
	Px.ellipse(L, mx + 0.4, top + 0.4, w * 0.66, w * 0.2 + 0.4, QLIP[0])
	Kit.on(c, L, P.INK_SOFT)

## Second kind, in clumps: pitcher plants as tall as a house. 3 is the knee-high one.
static func _cs_pitcher(v: int, sd: int) -> Dictionary:
	var c := Px.img(96, 104)
	var gy := 92.0
	match v:
		0:
			_cs_jug(c, 58.0, gy - 2, 27.0, 5.5, 1.0, sd + 5)
			_cs_jug(c, 45.0, gy, 47.0, 9.0, -0.6, sd)
		1:
			_cs_jug(c, 38.0, gy - 3, 36.0, 6.5, -1.0, sd + 5)
			_cs_jug(c, 52.0, gy, 43.0, 9.0, 0.7, sd)
		2:
			_cs_jug(c, 48.0, gy - 4, 53.0, 7.5, 0.4, sd)
			_cs_jug(c, 37.0, gy - 1, 25.0, 5.0, -1.0, sd + 3)
			_cs_jug(c, 60.0, gy, 32.0, 6.0, 1.0, sd + 5)
		3:
			_cs_jug(c, 45.0, gy, 17.0, 4.8, -0.7, sd)
			_cs_jug(c, 55.0, gy, 12.0, 3.8, 1.0, sd + 2)
	for q in [[-1, 11.0], [1, 11.0]] if v < 3 else [[-1, 6.0], [1, 6.0]]:
		_gl_leaf(c, 48.0 + q[0] * 3.0, gy, q[0], q[1], QMOSS)
	Kit.dusk(c, int(gy) - 8 if v < 3 else int(gy) - 3, [QJUG, QMOSS], 2)
	return Kit.fin(c, Vector2i(48, 93), Kit.SWAY, 0, [13.0 if v < 3 else 8.0, 4.6, 2.0, 0.5])

## Leaves in a round clump, ragged at the rim, lit from the upper left.
static func _cs_clump(c: Image, x: float, y: float, rx: float, ry: float, sd: int) -> void:
	var L := Px.img(c.get_width(), c.get_height())
	for py in range(int(y - ry - 1), int(y + ry + 2)):
		for px in range(int(x - rx - 1), int(x + rx + 2)):
			var nx := (px + 0.5 - x) / rx
			var ny := (py + 0.5 - y) / ry
			var r := 1.0 - 0.3 * Px.noise(px, py, sd, 2.6)
			if nx * nx + ny * ny < r * r:
				var t := 2.3 - nx * 0.9 - ny * 1.3 + (Px.noise(px + 40, py, sd, 2.4) - 0.5) * 2.4
				Px.put(L, px, py, QMOSS[clampi(roundi(t), 0, 4)])
	Kit.on(c, L, P.INK_SOFT)

## Rare: the one tree that beat the fen. It stands on stilts, crown and trunk well above the tide line.
static func _cs_stilt(v: int, sd: int) -> Dictionary:
	var c := Px.img(96, 104)
	var gy := 92.0
	var s := 1.0 if v == 0 else -1.0
	var hub := Vector2(48, gy - 27)
	for q in [[-9.0, -4.0], [8.0, -4.0], [-16.0, -1.0], [15.0, -1.0], [3.0, 0.0]]:
		var L := Px.img(96, 104)
		Kit.bend(L, hub, Vector2(48 + q[0] * 0.95, gy - 23), Vector2(48 + q[0], gy + q[1]), 2.4, 1.5, QWOOD)
		Kit.on(c, L, P.INK_SOFT)
	var T := Px.img(96, 104)
	Kit.bend(T, hub + Vector2(0, 3), hub + Vector2(-3 * s, -8), hub + Vector2(2 * s, -20), 3.6, 2.4, QWOOD)
	Kit.on(c, T, P.INK_SOFT)
	_cs_clump(c, 48 + 9 * s, gy - 49, 10.0, 7.5, sd + 1)
	_cs_clump(c, 48 - 9 * s, gy - 51, 11.0, 8.0, sd + 2)
	_cs_clump(c, 48 + 1 * s, gy - 58, 12.0, 9.5, sd + 3)
	Kit.dusk(c, int(gy) - 6, [QWOOD], 2)
	_cs_tide(c, int(gy) - 11, sd)
	return Kit.fin(c, Vector2i(48, 93), Kit.SWAY, 0, [17.0, 5.4, 1.0, 0.5])

static func _cs_stump(v: int, sd: int) -> Dictionary:
	var c := Px.img(48, 40)
	Kit.stub(c, 24.0, 28, 6.0 if v == 0 else 5.0, 6 if v == 0 else 5, QWOOD, [QWOOD[4], QWOOD[3], QWOOD[2]], sd)
	for x in range(14, 36):                                              # the tide line again, thin, on its bark only
		for y in range(25, 27):
			if Kit.idx(QWOOD, c.get_pixel(x, y)) in [0, 1, 2]:
				Px.tint(c, x, y, QTIDE[1 if y == 25 else 0])
	return Kit.fin(c, Vector2i(24, 29), 0, 0, [9.0, 4.0, 1.0, 0.0])

static func _cs_boulder(v: int, sd: int) -> Dictionary:
	var c := Px.img(64, 60)
	var gy := 48.0
	match v:
		0:
			Kit.rock(c, 32.0, gy, 14.0, 9.0, sd + 2, QSTONE, P.INK_SOFT)
		1:
			Kit.rock(c, 38.0, gy - 1, 9.0, 8.0, sd, QSTONE, P.INK_SOFT)
			Kit.rock(c, 26.0, gy, 7.5, 5.5, sd + 1, QSTONE, P.INK_SOFT)
		2:
			Kit.rock(c, 28.0, gy - 1, 9.0, 10.5, sd + 4, QSTONE, P.INK_SOFT)
			Kit.rock(c, 38.0, gy, 8.0, 7.0, sd + 9, QSTONE, P.INK_SOFT)
	_cs_tide(c, int(gy) - 5, sd)
	return Kit.fin(c, Vector2i(32, 48), 0, 0, [12.0, 4.8, 2.0, 0.0])

const QTUFTS := [
	["..h....h..", "..l.h..l..", ".hl.l.hl..", ".ll.l.lm.h", "..mlm.m.l.", "..mmdmmm..", "...ddmd..."],
	["...h...", ".h.l.h.", ".l.l.l.", "..mlm..", "..mdm..", "..ddd.."],
	[".h...h..", ".l.h.l..", ".l.l.lh.", "..mmlm..", "..mdmm..", "...dd..."],
]

## Flat: sundews, red drops on short stalks; the last is a lump of sulphur.
static func _cs_flower(v: int) -> Dictionary:
	var c := Px.img(26, 24)
	var g := {"r": QLIP[2], "k": QLIP[1], "l": QREED[2], "m": QREED[1], "d": QREED[0], "3": QTIDE[2], "2": QTIDE[1], "1": QTIDE[0]}
	match v:
		0:
			Plants._stamp(c, 5, 4, ["..r...r..", "r.k.r.k.r", "k.l.k.l.k", ".l.mlm.l.", "..mmdmm..", "...ddd..."], g)
		1:
			Plants._stamp(c, 6, 5, [".r..r..", ".k.rk.r", "r.lkl.k", "k.mlml.", ".mmdmd.", "..ddd.."], g)
		2:
			Plants._stamp(c, 6, 7, ["...33...", ".33322..", "33222233", ".1111221"], g)
	return Kit.fin(c, Vector2i(11, c.get_used_rect().end.y), 0)

## Food: a low round bush, the only soft thing here.
static func _cs_bush(sd: int, ripe: bool) -> Dictionary:
	var c := Px.img(56, 48)
	_cs_clump(c, 18.0, 27.0, 10.0, 8.0, sd)
	_cs_clump(c, 37.0, 27.0, 10.0, 8.0, sd + 3)
	_cs_clump(c, 27.0, 25.0, 12.0, 10.5, sd + 6)
	if ripe:
		for q in [[-10, -9], [-3, -14], [5, -12], [11, -9], [-13, -5], [0, -8], [-6, -4], [6, -5], [13, -5]]:
			Kit.berry(c, 27 + q[0], 34 + q[1])
	return Kit.fin(c, Vector2i(27, 35), 0, 0, [13.0, 5.0, 2.0, 0.0])

static func _caustic_panel() -> Dictionary:
	var gr := _caustic_grounds()
	var w := "bio/caustic/"
	return Kit.panel("caustic", "Caustic fen", "strange planet", {".": gr[K_OPEN], "f": gr[K_FOREST], "r": gr[K_ROCK],
			"s": gr[K_SHORE], "~": gr[K_WATER], "^": gr[K_HIGH], "i": gr[K_WATER], "b": gr[K_SPARE]},
		{"tree": [w + "tree_snag0", w + "tree_snag1", w + "tree_snag2", w + "tree_snag_low0", w + "tree_snag_low1",
			w + "tree_pitcher0", w + "tree_pitcher1", w + "tree_pitcher2", w + "tree_pitcher_low0", w + "tree_stilt0", w + "tree_stilt1"],
			"boulder": [w + "boulder0", w + "boulder1", w + "boulder2"],
			"tuft": [w + "tuft0", w + "tuft1", w + "tuft2"], "flower": [w + "flower0", w + "flower1", w + "flower2"],
			"bush": [w + "bush/berries"]},
		{"cliff": "caustic_cliff", "nomirror": ["cliff", "farmland", "caustic_cliff"], "cliff_top": QHIGH[4],
			"shallow": QPOOL[4], "foam": QPOOL[5]}, 21500)

static func _caustic_ramps() -> Dictionary:
	return {
		"fixed": [P.BERRY, QWOOD],
		"foliage": [
			{"name": "olive", "QMOSS": QMOSS, "QJUG": QJUG, "QLIP": QLIP, "QREED": QREED},
			{"name": "heather", "QMOSS": Kit.hex("3a2432 5e3c50 885c72 b08696 d2b0b4"), "QJUG": Kit.hex("5e3428 965a3c c48a58 e4b886 f6e0c0"),
				"QLIP": Kit.hex("2a1a4a 4e3480 8a68b0"), "QREED": Kit.hex("46323a 745460 a28088 d0b2ae")},
			{"name": "pond green", "QMOSS": Kit.hex("1a3630 2c584a 4a7e68 78a68a acccac"), "QJUG": Kit.hex("28503c 488060 78ac84 aed0a8 dcecd0"),
				"QLIP": Kit.hex("4a2a10 925218 d08c3c"), "QREED": Kit.hex("264238 446c56 749a7a aac8a2")},
		],
		"ground": [
			{"name": "mustard mud", "QMUD": QMUD, "QFEN": QFEN, "QROCK": QROCK, "QCHALK": QCHALK, "QHIGH": QHIGH, "QSPARE": QSPARE, "QSTONE": QSTONE},
			{"name": "clay", "QMUD": Kit.hex("7a5a42 9e7a5c a88464 b2906e d0b698"), "QFEN": Kit.hex("3c2a26 563e36 604840 6c544a 92786a"),
				"QROCK": Kit.hex("30323a 4c505a 585c66 666a74 9296a0"), "QCHALK": Kit.hex("a89690 cebcb4 d6c8c0 e0d4cc f4ece6"),
				"QHIGH": Kit.hex("6e6044 948460 9e8f6a aa9b76 cabe9c"), "QSPARE": Kit.hex("443c3c 625858 6e6464 7c7272 a29898"),
				"QSTONE": Kit.hex("423634 685852 927e76 baa89e e4d6cc")},
			{"name": "grey silt", "QMUD": Kit.hex("565e5e 768080 808a8a 8c9696 b2baba"), "QFEN": Kit.hex("26302f 384644 42504e 4e5c5a 748280"),
				"QROCK": Kit.hex("362e34 544a52 60565e 6e646c 9a9098"), "QCHALK": Kit.hex("969a9c bcc0c2 c6caca d0d4d4 e8ecec"),
				"QHIGH": Kit.hex("4e6660 6c8a80 78958a 84a096 a8c2b6"), "QSPARE": Kit.hex("3c4246 5a6066 666c72 747a80 9aa0a6"),
				"QSTONE": Kit.hex("2e3642 4e5868 78828e a4acb4 d2d8dc")},
		],
		"water": [
			{"name": "still yellow", "QPOOL": QPOOL, "QTIDE": QTIDE},
			{"name": "rust", "QPOOL": Kit.hex("4a1e10 6e3018 864020 aa6238 d29c74 f2dcc4"), "QTIDE": Kit.hex("8a3a1c c0643a e4a07a")},
			{"name": "milk green", "QPOOL": Kit.hex("1e4a40 326a5c 427e6e 68a490 a4ccba e0f0e6"), "QTIDE": Kit.hex("4a8a76 8cc0a8 cae6d4")},
		],
	}
