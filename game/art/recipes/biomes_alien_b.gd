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

const BIOMES := ["rust", "salt", "barren"]
const CHANNELS := ["foliage", "ground", "water"]
const IDS := {17: "rust", 18: "salt", 26: "barren"}
enum { K_OPEN, K_FOREST, K_ROCK, K_SHORE, K_WATER, K_HIGH, K_ICE, K_SPARE }

static func key(b: int) -> String:
	return IDS.get(b, "")

static func grounds(b: int) -> Dictionary:
	match key(b):
		"rust":
			return _rust_grounds()
		"salt":
			return _salt_grounds()
		"barren":
			return _barren_grounds()
	return {}

static func ramps(biome: String) -> Dictionary:
	match biome:
		"rust":
			return _rust_ramps()
		"salt":
			return _salt_ramps()
		"barren":
			return _barren_ramps()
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
		"salt":
			_build_salt(s, seed)
		"barren":
			_build_barren(s, seed)

## Biome b's grounds and sprites at palette slot value `pal` (only this biome is drawn, never the whole file).
static func build_variant(s, seed: int, b: int, pal: int) -> void:
	var k := key(b)
	if k == "":
		return
	var t = ArtSet.new()
	_build_one(t, seed, k)
	Kit.pour(s, t, variant_map(k, pal_dict(pal)))

static func panels() -> Array:
	return [_rust_panel(), _salt_panel(), _barren_panel()]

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
const RPAD := [Color("#1f3a3c"), Color("#33574f"), Color("#55796a"), Color("#82a08a"), Color("#b9ceb0")]
const ROCHRE := [Color("#3f2c26"), Color("#6b4a30"), Color("#977040"), Color("#bf9a5c"), Color("#e3cb94")]
const RPIPE := [Color("#3d2027"), Color("#6c363a"), Color("#9a5548"), Color("#c27f66"), Color("#e8b496")]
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
	s.add_ground("rust_shelf", Kit.g_shelf(seed + 17006, RHIGH, 19.0))
	s.add_ground("rust_slag", Kit.g_plates(seed + 17007, RSLAG, 8.0, 1.2, 1.3))
	s.add_ground("rust_cliff", Kit.g_strata(seed + 17008, RROCK, [[9, 2], [6, 1], [11, 3], [7, 2], [5, 1], [12, 2], [8, 3], [6, 1]]))
	var w := "bio/rust/"
	for v in 3:
		Kit.add(s, w + "tree_iron%d" % v, _ru_iron(v, seed + 17100 + v * 7))
	Kit.add(s, w + "tree_pipe_low0", _ru_pipe_low(seed + 17160))
	for v in 2:
		Kit.add(s, w + "tree_iron_low%d" % v, _ru_iron_low(v, seed + 17165 + v * 7))
		Kit.add(s, w + "tree_plate%d" % v, _ru_plate(v, seed + 17120 + v * 7))
		Kit.add(s, w + "tree_pipe%d" % v, _ru_pipes(v, seed + 17140 + v * 7))
		Kit.add(s, w + "hoodoo%d" % v, _ru_hoodoo(v, seed + 17180 + v * 7))
	for v in 3:
		Kit.add(s, w + "boulder%d" % v, _ru_boulder(v, seed + 17200 + v * 7))
		Kit.add(s, w + "tuft%d" % v, _ru_tuft(v))
		Kit.add(s, w + "flower%d" % v, _ru_flower(v))
	for v in 2:
		Kit.add(s, w + "stump/%d" % v, _ru_stump(v, seed + 17240 + v * 7))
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
	var im := Kit.soft(seed, [r[1], r[2], r[2], r[3]], [0.22, 0.52, 0.82], 4, 7)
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

## A crown of scale: lumps grown into one canopy with one outline, each with a dark belly over the lump behind it.
## lumps: rows of [x, y, rx, ry, lightest tone = 4], back to front.
static func _ru_crown(c: Image, lumps: Array, ramp: Array = RPAD) -> void:
	var L := Px.img(c.get_width(), c.get_height())
	for q in lumps:
		var x: float = q[0]
		var y: float = q[1]
		var rx: float = q[2]
		var ry: float = q[3]
		Px.ellipse(L, x, y + ry * 0.45, rx * 0.9, ry * 0.8, ramp[0])
		Px.shaded_ellipse(L, x, y, rx, ry, ramp, 1, q[4] if q.size() > 4 else 4, true)
		var row := 0
		for sy in range(int(y - ry) + 3, int(y + ry) - 1, 4):    # scales: short rows of hanging lips
			for sx in range(int(x - rx) + 2 + (row % 2) * 4, int(x + rx) - 3, 8):
				var u := (sx + 1.5 - x) / rx
				var v := (sy - y) / ry
				if u * u + v * v > 0.62:
					continue
				for i in 4:
					var qy := sy + (1 if i == 1 or i == 2 else 0)
					var at := Kit.idx(ramp, L.get_pixel(sx + i, qy))
					if at > 1:
						L.set_pixel(sx + i, qy, ramp[at - 1])
			row += 1
	Kit.on(c, L, P.INK_SOFT)

## Ironwood: a black-red trunk that forks low into two arms, one broad crown of dull ochre scale over both. Only the top
## lump takes the light: a whole wood is made of these.
static func _ru_iron(v: int, sd: int) -> Dictionary:
	var c := Px.img(96, 96)
	var cx := 48.0
	var gy := 84.0
	var s := -1.0 if v == 1 else 1.0
	var up := 13.0 if v == 2 else 0.0                        # the third stands lower and broader
	var L := Px.img(96, 96)
	_roots(L, cx, gy, 8.0, RWOOD)
	var fork := Kit.limb(L, Vector2(cx, gy), Vector2(cx + 2 * s, gy - 22 + up * 0.6), 4.8, 3.6, 2.0 * s, RWOOD)
	for a in [[-9, -40], [10, -41]]:
		Kit.limb(L, fork, Vector2(cx + a[0] * s, gy + a[1] + up), 2.9, 2.0, 3.0 * signf(a[0]) * s, RWOOD)
	Kit.on(c, L, P.INK_SOFT)
	var lumps: Array = [
		[[1.0, -56.0, 13.5, 9.5], [-12, -47, 11.0, 8.0, 3], [11, -46, 12.0, 8.5, 3], [0, -42, 9.5, 6.5, 2]],
		[[-3, -55, 12.0, 9.0], [11, -49, 12.0, 8.5, 3], [-12, -44, 11.5, 8.0, 3], [3, -40, 9.0, 6.0, 2]],
		[[6, -41, 13.0, 9.0], [-10, -37, 13.0, 8.5, 3], [14, -32, 9.5, 6.5, 3], [1, -28, 10.0, 6.0, 2]]][v]
	for q: Array in lumps:
		q[0] += cx
		q[1] += gy
	_ru_crown(c, lumps, ROCHRE)
	return Kit.fin(c, Vector2i(48, 85), Kit.SWAY, 0, [14.0, 6.0, 3.0, 0.5])

## Knee high ironwood: scale growing straight off a buried root.
static func _ru_iron_low(v: int, _sd: int) -> Dictionary:
	var c := Px.img(60, 44)
	var L := Px.img(60, 44)
	_roots(L, 30.0, 34.0, 13.0, RWOOD)
	Kit.on(c, L, P.INK_SOFT)
	var s := 1.0 if v == 0 else -1.0
	_ru_crown(c, [[30.0 + 2 * s, 22.0, 8.5, 6.5], [30.0 - 7 * s, 26.0, 7.5, 5.5, 3], [30.0 + 7 * s, 28.0, 7.0, 5.0, 3]], ROCHRE)
	return Kit.fin(c, Vector2i(30, 34), Kit.SWAY, 0, [13.0, 5.5, 2.0, 0.5])

## Plate tree: a straight trunk and flat green shelves thrown out left and right of it, no two trees alike.
static func _ru_plate(v: int, sd: int) -> Dictionary:
	var c := Px.img(96, 100)
	var cx := 48.0
	var gy := 88.0
	var s := 1.0 if v == 0 else -1.0
	var L := Px.img(96, 100)
	_roots(L, cx, gy, 7.0, RWOOD)
	Kit.limb(L, Vector2(cx, gy), Vector2(cx + s, gy - 60), 4.4, 1.8, 1.5 * s, RWOOD)
	Kit.on(c, L, P.INK_SOFT)
	var pads: Array = [[-9, -20, 13.5, 5.6], [9, -31, 14.5, 6.0], [-6, -45, 13.0, 5.8], [5, -57, 8.0, 5.0]] if v == 0 else \
		[[8, -28, 17.0, 6.8], [-9, -43, 12.5, 5.6], [2, -56, 9.0, 5.4]]
	for p in pads:
		_ru_crown(c, [[cx + p[0], gy + p[1], p[2], p[3]]])
	return Kit.fin(c, Vector2i(48, 89), Kit.SWAY, 0, [13.0, 5.5, 3.0, 0.5])

## One hollow pipe: a lit round body with growth rings, a dark mouth, a green stain under the lip.
static func _ru_pipe(c: Image, x: float, gy: float, h: float, hw: float, sd: int) -> void:
	var L := Px.img(c.get_width(), c.get_height())
	var top := gy - h
	var joint := int(h * (0.34 + 0.22 * Px.rand01(sd, 2, 9)))      # one welded collar, no more: many rings read as bamboo
	for y in range(int(top), int(gy) + 1):
		var up := int(gy - y)
		var collar := (up >= joint and up < joint + 3 and h > 24.0) or y - top < 4.0
		var w := hw + (1.0 if collar else 0.0) + (0.8 if up < 3 else 0.0)
		for px in range(floori(x - w), ceili(x + w)):
			var u := (px + 0.5 - x) / w
			if absf(u) > 1.0:
				continue
			var i := 4 if u < -0.52 and u > -0.8 and y - top < h * 0.4 else (3 if u < -0.2 else (2 if u < 0.38 else 1))
			if up < 2 or (h > 24.0 and up == joint - 1):
				i -= 1
			L.set_pixel(px, y, Kit.tone(RPIPE, i))
			var under := y - top - 3.0 if y - top < 20.0 else float(joint - 1 - up)
			var drip := Px.hash3(px / 2, 3, sd) % (6 if y - top < 20.0 else 4)
			if not collar and under >= 0.0 and under < drip:
				L.set_pixel(px, y, RPAD[3] if u < -0.3 else (RPAD[2] if u < 0.45 else RPAD[1]))
	Px.ellipse(L, x, top, hw + 1.6, hw * 0.5 + 0.8, RPIPE[3])
	Px.ellipse(L, x + 0.4, top + 0.4, hw - 0.3, hw * 0.5 - 0.4, RPIPE[0])
	Kit.on(c, L, P.INK_SOFT)

## Knee high: three broken stubs.
static func _ru_pipe_low(sd: int) -> Dictionary:
	var c := Px.img(60, 44)
	_ru_pipe(c, 38.0, 32.0, 15.0, 5.4, sd)
	_ru_pipe(c, 23.0, 32.0, 9.0, 5.0, sd + 1)
	_ru_pipe(c, 31.0, 35.0, 5.0, 4.4, sd + 2)
	return Kit.fin(c, Vector2i(30, 34), Kit.SWAY, 0, [13.0, 5.5, 2.0, 0.5])

## What is left of a felled one: an open pipe end; the second with a flake of its wall beside it.
static func _ru_stump(v: int, sd: int) -> Dictionary:
	var c := Px.img(48, 44)
	_ru_pipe(c, 22.0, 32.0, 8.0 - v * 2.0, 6.4 + v * 0.6, sd)
	if v == 1:
		Kit.rock(c, 33.0, 33.0, 3.6, 2.6, sd + 1, RSLAG)
	return Kit.fin(c, Vector2i(22, 32), 0, 0, [9.5, 4.0, 1.5, 0.5])

## Organ pipes: three hollow stalks from one foot: tall, half as tall, a stump.
static func _ru_pipes(v: int, sd: int) -> Dictionary:
	var c := Px.img(88, 96)
	var cx := 44.0
	var gy := 84.0
	var a: Array = [[7, -2, 62.0, 6.6], [-8, -1, 41.0, 6.2], [4, 1, 17.0, 5.6]] if v == 0 else \
		[[-7, -2, 56.0, 6.6], [9, -1, 30.0, 6.4], [-4, 1, 12.0, 5.4]]
	for i in a.size():
		_ru_pipe(c, cx + a[i][0], gy + a[i][1], a[i][2], a[i][3], sd + i * 3)
	Kit.dusk(c, int(gy) - 20, [RPIPE])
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
	var g := {"h": RPAD[4], "l": RPAD[3], "m": RPAD[2], "d": RPAD[1], "o": ROCHRE[3], "p": ROCHRE[4], "q": ROCHRE[2]}
	match v:
		0:
			Plants._stamp(c, 5, 5, ["..hl.lm..", ".hllhlmm.", "hl.pp.mm.", "llpooqmd.", ".l.oq.md.", ".mmddmmd.", "..md.md.."], g)
		1:
			var p := {"h": ROCHRE[4], "l": ROCHRE[3], "m": ROCHRE[2], "d": ROCHRE[1]}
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
		_ru_crown(c, [[26.0 + q[0], 32.0 + q[1], q[2], q[3]]])
	if ripe:
		for q in [[-9, -13], [-3, -11], [5, -15], [9, -10], [-12, -6], [0, -6], [-5, -4], [6, -5], [11, -4]]:
			Kit.berry(c, 26 + q[0], 32 + q[1])
	return Kit.fin(c, Vector2i(26, 32), 0, 0, [13.0, 5.0, 2.0, 0.0])

static func _rust_panel() -> Dictionary:
	var gr := _rust_grounds()
	var w := "bio/rust/"
	return Kit.panel("rust", "Rust flats", "strange planet", {".": gr[K_OPEN], "f": gr[K_FOREST], "r": gr[K_ROCK],
			"s": gr[K_SHORE], "~": gr[K_WATER], "^": gr[K_HIGH], "i": gr[K_WATER], "b": gr[K_SPARE]},
		{"tree": [w + "tree_iron0", w + "tree_iron1", w + "tree_iron2", w + "tree_iron_low0", w + "tree_iron_low1",
			w + "tree_pipe0", w + "tree_pipe1", w + "tree_pipe_low0", w + "tree_plate0", w + "tree_plate1"],
			"boulder": [w + "boulder0", w + "hoodoo0", w + "boulder1", w + "hoodoo1", w + "boulder2"],
			"tuft": [w + "tuft0", w + "tuft1", w + "tuft2"], "flower": [w + "flower0", w + "flower1", w + "flower2"],
			"bush": [w + "bush/berries"]},
		{"cliff": "rust_cliff", "nomirror": ["cliff", "farmland", "rust_cliff"], "cliff_top": RHIGH[4],
			"shallow": RPOOL[3], "foam": RPOOL[5]}, 17500)

static func _rust_ramps() -> Dictionary:
	return {
		"fixed": [P.BERRY, RWOOD],
		"foliage": [
			{"name": "verdigris and ochre", "RPAD": RPAD, "ROCHRE": ROCHRE, "RPIPE": RPIPE, "RWIRE": RWIRE},
			{"name": "blue patina and bone", "RPAD": Kit.hex("1f3050 2f4f74 4f7c9c 82aebe c0dede"), "ROCHRE": Kit.hex("54403c 86695a b4967c d8c0a0 f4e8cc"),
				"RPIPE": Kit.hex("272b38 434a5c 687286 94a0b0 ccd4da"),
				"RWIRE": Kit.hex("4e3a40 86666a c4a298 ecd6c4")},
			{"name": "sulphur and plum", "RPAD": Kit.hex("4a3c1c 786428 aa943a d2c25c f0e8a0"), "ROCHRE": Kit.hex("3a1e34 643350 92546e be8490 e4bcb8"),
				"RPIPE": Kit.hex("35211f 5e3c34 8a5e4c b78a6e e6c4a2"),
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

# ==================================================================================================
# SALT: white hexagon crust, rose brine. Dead trees hung with salt, bleached snags, salt pillars;
# red glasswort is the only thing that grows.
# ==================================================================================================

const SCRUST := [Color("#a89c98"), Color("#cfc7bf"), Color("#dfd9cf"), Color("#e8e3da"), Color("#f8f5ed")]
const SBLUSH := [Color("#8e6f70"), Color("#bfa09a"), Color("#d1b5ac"), Color("#dec7bd"), Color("#f2e3da")]
const SROCK := [Color("#4e4859"), Color("#7c7487"), Color("#a099a7"), Color("#c1bbc4"), Color("#e6e1e5")]
const SSHORE := [Color("#a07a78"), Color("#cca79c"), Color("#dabcaf"), Color("#e6cec1"), Color("#f6e6da")]
const SHIGH := [Color("#8b8794"), Color("#bcb9c3"), Color("#cfccd4"), Color("#dfdde3"), Color("#f5f3f7")]
const SGYP := [Color("#7d7066"), Color("#a89a8a"), Color("#bbae9c"), Color("#cabfae"), Color("#e6ddcd")]
const SBRINE := [Color("#7c3a5c"), Color("#a65479"), Color("#ba6a8b"), Color("#d08aa2"), Color("#e8b2bf"), Color("#fbe2e2")]
const SPIL := [Color("#574b62"), Color("#8b7c96"), Color("#bdb0c2"), Color("#e2d9e2"), Color("#fdfbf8")]
const SWOOD := [Color("#41363c"), Color("#6e5d5b"), Color("#9c897e"), Color("#c6b5a3"), Color("#e9ddca")]
const SWORT := [Color("#5d2536"), Color("#973f4b"), Color("#cb6c68"), Color("#f0a592")]
const SLEAF := [Color("#3c4634"), Color("#64734a"), Color("#929f62"), Color("#c3ca88")]
const SHAL := [Color("#8b5472"), Color("#bd829f"), Color("#e2b0c5"), Color("#fce6ee")]

static func _salt_grounds() -> Dictionary:
	return {
		K_OPEN: ["salt_crust", 6.0, 5.0, 4.0, SCRUST[0]],
		K_FOREST: ["salt_blush", 7.0, 5.0, 5.0, SBLUSH[0]],
		K_ROCK: ["salt_rock", 3.0, 4.0, 3.0, SROCK[0]],
		K_SHORE: ["salt_shore", 2.0, 3.0, 2.0, SSHORE[0]],
		K_WATER: ["salt_brine", 0.0, 0.0, 0.0, SBRINE[0]],
		K_HIGH: ["salt_terrace", 9.0, 5.0, 4.0, SHIGH[0]],
		K_SPARE: ["salt_gypsum", 4.0, 3.0, 3.0, SGYP[0]],
	}

static func _build_salt(s, seed: int) -> void:
	s.add_ground("salt_crust", _sa_crust(seed + 18001, SCRUST, 17.0))
	s.add_ground("salt_blush", _sa_crust(seed + 18002, SBLUSH, 9.0))
	s.add_ground("salt_rock", Kit.g_rock(seed + 18003, SROCK))
	s.add_ground("salt_shore", Kit.g_sand(seed + 18004, SSHORE, 0.7, 0.3))
	s.add_ground("salt_brine", Kit.g_water(seed + 18005, SBRINE, 0.4))
	s.add_ground("salt_terrace", Kit.g_shelf(seed + 18006, SHIGH, 16.0, 2.0))
	s.add_ground("salt_gypsum", Kit.g_sand(seed + 18007, SGYP, 0.4, 0.7))
	s.add_ground("salt_cliff", Kit.g_strata(seed + 18008, SROCK, [[12, 3], [5, 1], [8, 2], [14, 3], [4, 1], [9, 2], [7, 3], [5, 2]]))
	var w := "bio/salt/"
	for v in 3:
		Kit.add(s, w + "tree_hung%d" % v, _sa_hung(v, seed + 18100 + v * 7))
	Kit.add(s, w + "tree_hung_low0", _sa_hung_low(seed + 18160))
	Kit.add(s, w + "tree_pillar_low0", _sa_pillar_low(seed + 18170))
	for v in 2:
		Kit.add(s, w + "tree_snag%d" % v, _sa_snag(v, seed + 18120 + v * 7))
		Kit.add(s, w + "tree_pillar%d" % v, _sa_pillars(v, seed + 18140 + v * 7))
	for v in 3:
		Kit.add(s, w + "boulder%d" % v, _sa_boulder(v, seed + 18200 + v * 7))
		Kit.add(s, w + "tuft%d" % v, _sa_tuft(v))
		Kit.add(s, w + "flower%d" % v, _sa_flower(v))
	for v in 2:
		Kit.add(s, w + "stump/%d" % v, _sa_stump(v, seed + 18240 + v * 7))
	Kit.add(s, w + "bush/berries", _sa_bush(seed + 18300, true))
	Kit.add(s, w + "bush/picked", _sa_bush(seed + 18300, false))

# --- Salt grounds ---

## Dried brine pan: flat cells inside thin raised ridges (lit on top, a soft shade on the lee side).
static func _sa_crust(seed: int, r: Array, size: float) -> Image:
	var im := Px.img(64, 64)
	var ce := Kit.cells(Kit.spread(seed, size), 1.3)
	var id: PackedInt32Array = ce[0]
	var ed: PackedFloat32Array = ce[1]
	for y in 64:
		for x in 64:
			var i := y * 64 + x
			var t := 2 if Px.hash3(id[i], 7, seed) % 3 else 3
			var lee := posmod(y - 1, 64) * 64 + posmod(x - 1, 64)
			if ed[i] < 0.9 and Px.noise(x, y, seed + 9, 8.0, 64) > 0.3:       # ridges break off here and there
				t = 4
			elif ed[lee] < 0.9:
				t = 1
			im.set_pixel(x, y, r[t])
	for p: Vector2i in Kit.spread(seed + 7, 21.0):                      # single grains that catch the light
		Kit.wput(im, p.x, p.y, r[4]); Kit.wput(im, p.x + 1, p.y + 1, r[0])
	return im

# --- Salt sprites ---

## One shelf of salt on a bough: a rounded top and a hem of short drips.
static func _sa_shelf(c: Image, x: float, y: float, hw: float, hh: float, sd: int) -> void:
	var L := Px.img(c.get_width(), c.get_height())
	for px in range(floori(x - hw), ceili(x + hw)):
		var u := (px + 0.5 - x) / hw
		if absf(u) >= 1.0:
			continue
		var up := sqrt(1.0 - u * u) * hh
		var drip: float = [0.0, 2.0, 0.0, 4.0, 1.0][Px.hash3(int(px - x + 60.0) / 3, 3, sd) % 5]
		var low := (1.0 - u * u) * 3.0 + drip * (1.0 - absf(u) * 0.6) * (hw / 9.0)
		for py in range(floori(y - up), ceili(y + low)):
			var f := (py - (y - up)) / (up + low)
			var i := 4 if f + u * 0.3 < 0.1 else (3 if f + u * 0.22 < 0.5 else (2 if f < 0.8 else 1))
			if u > 0.72:
				i -= 1
			Px.put(L, px, py, SPIL[maxi(i, 1)])
	Kit.on(c, L, SPIL[0])

## A dead tree hung with salt: one great white cap on dark wood and a small one under it to the side.
static func _sa_hung(v: int, sd: int) -> Dictionary:
	var c := Px.img(88, 100)
	var cx := 44.0
	var gy := 88.0
	var s := -1.0 if v == 1 else 1.0
	var q: Array = [[-50.0, 22.0, 14.0, 15.0, -24.0, 8.5], [-41.0, 13.5, 13.0, -13.0, -21.0, 10.0],
		[-30.0, 20.0, 12.0, 16.0, -12.0, 7.0]][v]             # cap y, half width, height; bough x, y, half width
	var L := Px.img(88, 100)
	for r in [[-7.0, 0.5], [7.0, 0.0], [-2.5, 1.8]]:
		Kit.limb(L, Vector2(cx, gy - 5), Vector2(cx + r[0], gy + r[1]), 2.6, 1.0, 0.0, SWOOD)
	Kit.limb(L, Vector2(cx, gy), Vector2(cx + s, gy + q[0]), 4.4, 3.0, 2.0 * s, SWOOD)
	Kit.limb(L, Vector2(cx + s, gy + q[4] + 9), Vector2(cx + q[3], gy + q[4] + 1), 2.2, 1.6, 0.0, SWOOD)
	Kit.on(c, L, P.INK_SOFT)
	_sa_shelf(c, cx + s, gy + q[0], q[1], q[2], sd)
	_sa_shelf(c, cx + q[3], gy + q[4], q[5], 6.0, sd + 1)
	Kit.dusk(c, int(gy) - 20, [SPIL, SWOOD])
	return Kit.fin(c, Vector2i(44, 89), Kit.SWAY, 0, [13.0, 5.5, 3.0, 0.5])

## Knee high: a drowned stump under its cap.
static func _sa_hung_low(sd: int) -> Dictionary:
	var c := Px.img(60, 44)
	var L := Px.img(60, 44)
	for r in [[-9.0, 0.0], [9.0, 0.5]]:
		Kit.limb(L, Vector2(30, 29), Vector2(30 + r[0], 34 + r[1]), 2.4, 1.0, 0.0, SWOOD)
	Kit.limb(L, Vector2(30, 34), Vector2(30, 24), 4.0, 3.4, 0.0, SWOOD)
	Kit.on(c, L, P.INK_SOFT)
	_sa_shelf(c, 28.0, 25.0, 12.0, 7.5, sd)
	_sa_shelf(c, 40.0, 31.0, 5.5, 4.0, sd + 1)
	return Kit.fin(c, Vector2i(30, 35), Kit.SWAY, 0, [13.0, 5.5, 2.0, 0.5])

static func _sa_pillar_low(sd: int) -> Dictionary:
	var c := Px.img(60, 44)
	_sa_pillar(c, 37.0, 32.0, 18.0, 5.6, sd)
	_sa_pillar(c, 24.0, 33.0, 12.0, 5.2, sd + 1)
	_sa_pillar(c, 31.0, 35.0, 7.0, 4.2, sd + 2)
	Kit.dusk(c, 25, [SPIL], 3)
	return Kit.fin(c, Vector2i(30, 34), Kit.SWAY, 0, [13.0, 5.5, 2.0, 0.5])

## Bleached snag: bare forked wood, crusted white where the brine once stood.
static func _sa_snag(v: int, sd: int) -> Dictionary:
	var c := Px.img(88, 92)
	var cx := 44.0
	var gy := 80.0
	var s := 1.0 if v == 0 else -1.0
	var L := Px.img(88, 92)
	for q in [[-9.0, 0.5], [9.0, 0.0], [-3.0, 2.0], [4.0, 2.0]]:
		Kit.limb(L, Vector2(cx, gy - 6), Vector2(cx + q[0], gy + q[1]), 3.0, 1.0, 0.0, SWOOD)
	var f := Kit.limb(L, Vector2(cx, gy), Vector2(cx - 3 * s, gy - 28), 5.0, 3.6, -2.0 * s, SWOOD)
	for a in [[-13, -46, 3.0, -5.0], [8, -58, 3.4, 4.0]]:      # two bare arms, no twigs
		Kit.limb(L, f, Vector2(cx + a[0] * s, gy + a[1]), a[2], 1.4, a[3] * s, SWOOD)
	Kit.on(c, L, P.INK_SOFT)
	var H := Px.img(88, 92)                                  # the crust: a skirt of salt round the foot
	for y in range(int(gy) - 11, int(gy) + 1):
		for x in range(22, 68):
			if L.get_pixel(x, y).a < 0.5:
				continue
			var hem := gy - 5.0 - Px.hash3(x / 2, 1, sd) % 6
			if y >= hem:
				H.set_pixel(x, y, SPIL[4] if x < cx - 2 else (SPIL[3] if x < cx + 2 else SPIL[2]))
	c.blend_rect(H, Rect2i(0, 0, 88, 92), Vector2i.ZERO)
	return Kit.fin(c, Vector2i(44, 81), Kit.SWAY, 0, [12.0, 5.0, 3.0, 0.5])

## One salt spire, built drip on drip: a broad foot, a narrow tip, sleeves whose torn hems shade the one below, runs
## down its face, a lit left flank and a deep right one.
static func _sa_pillar(c: Image, x: float, gy: float, h: float, hw: float, sd: int) -> void:
	var L := Px.img(c.get_width(), c.get_height())
	var sl := 11.0 + 5.0 * Px.rand01(sd, 1, 2)
	var tipx := (Px.rand01(sd, 3, 2) - 0.5) * 5.0
	for y in range(int(gy - h), int(gy) + 1):
		var up := gy - y
		var f := clampf(up / h, 0.0, 1.0)
		var body := hw * (1.12 - 0.86 * pow(f, 0.9))
		var xc := x + tipx * f * f
		for px in range(floori(xc - body - 2.0), ceili(xc + body + 2.0)):
			var tear := float(Px.hash3(px / 2, 5, sd) % 5)               # how far the hem hangs here
			var k := (up + tear) / sl
			var g := k - floorf(k)                                        # 0 = the sleeve's hem, 1 = its top
			var w := body + (1.3 * (1.0 - g) if k >= 1.0 else 0.6)
			var u := (px + 0.5 - xc) / maxf(w, 0.6)
			if absf(u) > 1.0:
				continue
			var i := 4 if u < -0.38 and f > 0.55 else (3 if u < 0.0 else (2 if u < 0.5 else 1))
			if g > 0.86 and k < h / sl - 0.6:                          # in the shade of the hem above
				i -= 1
			elif u > -0.3 and posmod(px + sd, 4) == 0 and g < 0.7:     # a run
				i -= 1
			if up < 3:
				i -= 1
			L.set_pixel(px, y, SPIL[clampi(i, 0, 4)])
	Kit.on(c, L, P.INK_SOFT)

static func _sa_pillars(v: int, sd: int) -> Dictionary:
	var c := Px.img(80, 92)
	var gy := 80.0
	var a: Array = [[-3, -2, 60.0, 9.4], [12, 0, 32.0, 7.6], [-13, 1, 17.0, 5.8]] if v == 0 else \
		[[6, -2, 49.0, 9.2], [-9, 0, 37.0, 7.8]]
	for i in a.size():
		_sa_pillar(c, 40.0 + a[i][0], gy + a[i][1], a[i][2], a[i][3], sd + i)
	Kit.dusk(c, int(gy) - 20, [SPIL])
	return Kit.fin(c, Vector2i(40, 81), Kit.SWAY, 0, [16.0, 6.5, 2.5, 0.5])

## What is left of a felled one: a salt foot broken off flat; the second with a cube beside it.
static func _sa_stump(v: int, sd: int) -> Dictionary:
	var c := Px.img(48, 44)
	Kit.stub(c, 22.0, 32, 7.0 + v * 0.6, 8 - v, SPIL, [SPIL[4], SPIL[3], SPIL[2]], sd)
	if v == 1:
		_sa_cube(c, 31, 29, 4)
	return Kit.fin(c, Vector2i(22, 32), 0, 0, [9.5, 4.0, 1.5, 0.5])

static func _sa_boulder(v: int, sd: int) -> Dictionary:
	var c := Px.img(60, 46)
	var gy := 36.0
	var rx: float = [12.0, 9.0, 14.0][v]
	if v == 1:                                               # a heap of salt cubes
		for q in [[24, 27, 8, 3], [33, 29, 7, 3], [28, 21, 7, 3]]:
			_sa_cube(c, q[0], q[1], q[2])
	else:
		Kit.rock(c, 30.0, gy, rx, [9.0, 7.0, 10.0][v], sd, SPIL, P.INK_SOFT)
	if v == 2:
		_sa_cube(c, 40, 28, 7)
	return Kit.fin(c, Vector2i(30, int(gy)), 0, 0, [rx, rx * 0.4, 2.0, 0.0])

## Halite cube: lit top, mid front, shaded side.
static func _sa_cube(c: Image, x: int, y: int, a: int) -> void:
	var L := Px.img(c.get_width(), c.get_height())
	var d := maxi(a / 3, 2)
	for i in d:
		for k in a:
			L.set_pixel(x + k + d - i - 1, y - d + i, SHAL[3])
	for j in a:
		for k in a:
			L.set_pixel(x + k, y + j, SHAL[2] if j > 0 and k > 0 else SHAL[3])
		for i in d:
			L.set_pixel(x + a + i, y + j - i - 1, SHAL[1])
	for k in a:
		L.set_pixel(x + k, y + a - 1, SHAL[1])
	Kit.on(c, L, SHAL[0])

const STUFTS := [
	["..h...h...", "h.l.h.l.h.", "l.m.l.m.l.", "m.l.m.l.m.", ".mm.mlmm..", "..mdmdm...", "...ddd...."],
	[".h..h..", ".l.hl.h", "hm.lm.l", "lmlmmlm", ".mdmdm.", "..ddd.."],
	["...h....", "h..l.h..", "l.hm.l.h", "ml.mlm.l", ".mlmmdlm", "..mdmdm.", "...ddd.."],
]

## Glasswort: jointed fleshy fingers, red at the tips.
static func _sa_tuft(v: int) -> Dictionary:
	return Kit.stamp(STUFTS[v], {"h": SWORT[3], "l": SWORT[2], "m": SWORT[1] if v != 1 else SLEAF[2], "d": SWORT[0] if v != 1 else SLEAF[1]}, Kit.SWAY)

## Flat: a rose of salt blades, a small brine eye, scattered cubes.
static func _sa_flower(v: int) -> Dictionary:
	var c := Px.img(26, 22)
	var g := {"h": SHAL[3], "l": SHAL[2], "m": SHAL[1], "d": SHAL[0], "w": SPIL[4], "g": SPIL[2]}
	match v:
		0:
			Plants._stamp(c, 5, 5, ["...hl...", ".hl.lmh.", "hllhmlmm", ".lhhllm.", "hlmllmmd", ".mm.mdd.", "...md..."], g)
		1:
			Plants._stamp(c, 4, 6, ["..wwww...", ".wmmmmwg.", "wmddddmwg", "wmdddlmwg", ".wmllmwg.", "..wwwgg.."], g)
		2:
			Plants._stamp(c, 5, 8, ["hhl......", "hlm...hl.", "lmd...lm.", "...hh....", "...lm....", "........."], g)
	return Kit.fin(c, Vector2i(11, 12), 0)

## Food: a glasswort cushion, green heart and red fingers; the berries sit in the green.
static func _sa_bush(sd: int, ripe: bool) -> Dictionary:
	var c := Px.img(52, 42)
	for q in [[-6, -10, 8.0, 5.5], [6, -11, 8.5, 6.0], [0, -7, 10.0, 6.0], [-9, -5, 6.0, 4.6], [9, -5, 6.0, 4.6]]:
		var L := Px.img(52, 42)
		Px.shaded_ellipse(L, 26.0 + q[0], 32.0 + q[1], q[2], q[3], SLEAF, 0, 3, true)
		Kit.on(c, L, P.INK_SOFT)
	for i in 13:                                             # red tips all over the crown
		var a := Px.rand01(i, 1, sd) * TAU
		var r := sqrt(Px.rand01(i, 2, sd))
		var x := int(26 + cos(a) * r * 13.0)
		var y := int(23 + sin(a) * r * 8.0)
		Px.tint(c, x, y, SWORT[3]); Px.tint(c, x, y + 1, SWORT[2]); Px.tint(c, x, y + 2, SWORT[1])
	if ripe:
		for q in [[-9, -13], [-3, -11], [5, -15], [9, -10], [-12, -6], [0, -6], [-5, -4], [6, -5], [11, -4]]:
			Kit.berry(c, 26 + q[0], 32 + q[1])
	return Kit.fin(c, Vector2i(26, 32), 0, 0, [13.0, 5.0, 2.0, 0.0])

static func _salt_panel() -> Dictionary:
	var gr := _salt_grounds()
	var w := "bio/salt/"
	return Kit.panel("salt", "Salt flats", "strange planet", {".": gr[K_OPEN], "f": gr[K_FOREST], "r": gr[K_ROCK],
			"s": gr[K_SHORE], "~": gr[K_WATER], "^": gr[K_HIGH], "i": gr[K_WATER], "b": gr[K_SPARE]},
		{"tree": [w + "tree_hung0", w + "tree_hung1", w + "tree_hung2", w + "tree_hung_low0", w + "tree_pillar0",
			w + "tree_pillar1", w + "tree_pillar_low0", w + "tree_snag0", w + "tree_snag1"],
			"boulder": [w + "boulder0", w + "boulder1", w + "boulder2"],
			"tuft": [w + "tuft0", w + "tuft1", w + "tuft2"], "flower": [w + "flower0", w + "flower1", w + "flower2"],
			"bush": [w + "bush/berries"]},
		{"cliff": "salt_cliff", "nomirror": ["cliff", "farmland", "salt_cliff"], "cliff_top": SHIGH[4],
			"shallow": SBRINE[4], "foam": SBRINE[5]}, 18500)

static func _salt_ramps() -> Dictionary:
	return {
		"fixed": [P.BERRY, SWOOD, SPIL],
		"foliage": [
			{"name": "red glasswort", "SWORT": SWORT, "SLEAF": SLEAF, "SHAL": SHAL},
			{"name": "gold glasswort", "SWORT": Kit.hex("5e3a1c 9c6828 d29e44 f2d488"), "SLEAF": Kit.hex("344440 54706a 84a296 bcd0c0"),
				"SHAL": Kit.hex("8c6838 c09a58 e4c88a fcf0cc")},
			{"name": "violet glasswort", "SWORT": Kit.hex("38265e 5c4494 8e74c4 c4aeec"), "SLEAF": Kit.hex("2c4448 44706e 74a49a b4d2c2"),
				"SHAL": Kit.hex("4a688e 7a9ec0 aacce2 e4f4fc")},
		],
		"ground": [
			{"name": "white pan", "SCRUST": SCRUST, "SBLUSH": SBLUSH, "SROCK": SROCK, "SSHORE": SSHORE, "SHIGH": SHIGH, "SGYP": SGYP},
			{"name": "cream pan", "SCRUST": Kit.hex("ac9874 d2c49c e2d6b0 ece2c0 faf4dc"), "SBLUSH": Kit.hex("8c7850 b8a474 ccb88a dac8a0 f0e4c4"),
				"SROCK": Kit.hex("544a40 84766a a89a88 c8bca8 e8dfcc"), "SSHORE": Kit.hex("a08a50 c8b06e d8c284 e4d29c f6eac2"),
				"SHIGH": Kit.hex("948a78 c2b8a4 d4ccb8 e4decc f6f2e4"), "SGYP": Kit.hex("70665a 988c7c aca08e beb4a2 dcd4c4")},
			{"name": "blue pan", "SCRUST": Kit.hex("8c9cac b8c8d2 ccd8de dae4e8 f0f6f8"), "SBLUSH": Kit.hex("727c9c 9ca6c0 b2bad0 c4ccdc e2e6f0"),
				"SROCK": Kit.hex("3e4858 66748a 8a9aae b0bece dae4ec"), "SSHORE": Kit.hex("80909a aab8be bec8cc ced8da e6eeee"),
				"SHIGH": Kit.hex("7c8ca4 aab8ca c0ccda d2dce6 eef2f8"), "SGYP": Kit.hex("666e78 8c96a0 a2acb4 b6bec4 d6dce0")},
		],
		"water": [
			{"name": "rose brine", "SBRINE": SBRINE},
			{"name": "sky brine", "SBRINE": Kit.hex("38688c 5490b2 6ea6c4 90c0d8 bcdce8 ecf8fa")},
			{"name": "mint brine", "SBRINE": Kit.hex("2c7468 48988a 62ae9c 88c6b2 b4decc e8f8ec")},
		],
	}

# ==================================================================================================
# BARREN: grey dust, craters and standing stones. Nothing on it is alive, so nothing on it is green.
# ==================================================================================================

const BDUST := [Color("#54504d"), Color("#756f69"), Color("#857d74"), Color("#968e84"), Color("#bbb3a7")]
const BRUBBLE := [Color("#343036"), Color("#4d484d"), Color("#5a5558"), Color("#696466"), Color("#8a8481")]
const BROCK := [Color("#2c2b36"), Color("#484753"), Color("#62606c"), Color("#807e88"), Color("#adaab0")]
const BSILT := [Color("#716a62"), Color("#978e82"), Color("#a89f92"), Color("#b8b0a2"), Color("#d6cfc0")]
const BHIGH := [Color("#4c4b57"), Color("#737280"), Color("#8a8996"), Color("#9f9eaa"), Color("#c8c7cf")]
const BASH := [Color("#28262b"), Color("#3c393e"), Color("#48454a"), Color("#565357"), Color("#767276")]
const BPOOL := [Color("#1d2430"), Color("#2a3442"), Color("#384554"), Color("#50606e"), Color("#7a8a94"), Color("#b4c0c4")]
const BSTONE := [Color("#34313a"), Color("#575159"), Color("#7b757a"), Color("#a29c9b"), Color("#d0cbc5")]
const BBASALT := [Color("#1f1e28"), Color("#33323e"), Color("#4a4957"), Color("#676676"), Color("#9998a8")]
const BORE := [Color("#553a30"), Color("#8a6044"), Color("#c0905e"), Color("#ecc88e")]

static func _barren_grounds() -> Dictionary:
	return {
		K_OPEN: ["barren_dust", 6.0, 5.0, 4.0, BDUST[0]],
		K_FOREST: ["barren_rubble", 7.0, 5.0, 5.0, BRUBBLE[0]],
		K_ROCK: ["barren_rock", 3.0, 4.0, 3.0, BROCK[0]],
		K_SHORE: ["barren_silt", 2.0, 3.0, 2.0, BSILT[0]],
		K_WATER: ["barren_pool", 0.0, 0.0, 0.0, BPOOL[0]],
		K_HIGH: ["barren_shelf", 9.0, 5.0, 4.0, BHIGH[0]],
		K_SPARE: ["barren_ash", 4.0, 3.0, 3.0, BASH[0]],
	}

static func _build_barren(s, seed: int) -> void:
	s.add_ground("barren_dust", _ba_dust(seed + 26001))
	s.add_ground("barren_rubble", _ba_rubble(seed + 26002))
	s.add_ground("barren_rock", Kit.g_rock(seed + 26003, BROCK))
	s.add_ground("barren_silt", Kit.g_sand(seed + 26004, BSILT, 0.45, 0.5))
	s.add_ground("barren_pool", Kit.g_water(seed + 26005, BPOOL, 0.2))
	s.add_ground("barren_shelf", Kit.g_shelf(seed + 26006, BHIGH, 22.0))
	s.add_ground("barren_ash", Kit.g_sand(seed + 26007, BASH, 0.3, 0.8))
	s.add_ground("barren_cliff", Kit.g_cliff(seed + 26008, BROCK, 6, 11))
	var w := "bio/barren/"
	for v in 2:
		Kit.add(s, w + "tree_spire%d" % v, _ba_spire(v, seed + 26100 + v * 7))
		Kit.add(s, w + "tree_slab_low%d" % v, _ba_slab_low(v, seed + 26170 + v * 7))
	Kit.add(s, w + "tree_spire_low0", _ba_spire_low(seed + 26165))
	for v in 3:
		Kit.add(s, w + "tree_stack%d" % v, _ba_stack(v, seed + 26120 + v * 7))
		Kit.add(s, w + "tree_slab%d" % v, _ba_slab(v, seed + 26140 + v * 7))
	for v in 3:
		Kit.add(s, w + "boulder%d" % v, _ba_boulder(v, seed + 26200 + v * 7))
		Kit.add(s, w + "tuft%d" % v, _ba_pebbles(v, seed + 26220 + v * 7))
		Kit.add(s, w + "flower%d" % v, _ba_crater(v))
	for v in 2:
		Kit.add(s, w + "stump/%d" % v, _ba_stump(v, seed + 26240 + v * 7))
	Kit.add(s, w + "bush/berries", _ba_nest(seed + 26300, true))
	Kit.add(s, w + "bush/picked", _ba_nest(seed + 26300, false))

# --- Barren grounds ---

## A small impact: lit outer rim on the top left, dark inner wall under it, lit far wall. Wraps.
static func _ba_pit(im: Image, cx: int, cy: int, rad: float, r: Array) -> void:
	var n := ceili(rad) + 2
	for y in range(-n, n + 1):
		for x in range(-n, n + 1):
			var d := sqrt(x * x + y * y * 1.9) / rad
			var side := (x + y * 1.3) / (rad * 1.4)               # below 0 = the side the light comes from
			if d > 1.22:
				continue
			var t := -1
			if d > 0.98:
				t = 4 if side < -0.25 else (1 if side > 0.35 else 3)
			elif d > 0.66:
				t = 0 if side < -0.2 else (3 if side > 0.2 else 1)
			else:
				t = 1 if side < 0.1 else 2
			Kit.wput(im, cx + x, cy + y, r[t])

static func _ba_dust(seed: int) -> Image:
	var r := BDUST
	var im := Kit.soft(seed, [r[1], r[2], r[2], r[3]], [0.2, 0.5, 0.78])
	for p: Vector2i in Kit.spread(seed + 5, 8.5):
		var h := Px.hash3(p.x, p.y, seed)
		if h % 3 == 0:
			Kit.wput(im, p.x, p.y, r[4]); Kit.wput(im, p.x + 1, p.y, r[3]); Kit.wput(im, p.x + 1, p.y + 1, r[0])
		elif h % 3 == 1:
			Kit.wput(im, p.x, p.y, r[1])
	var i := 0
	for p: Vector2i in Kit.spread(seed + 9, 27.0):
		_ba_pit(im, p.x, p.y, [5.2, 2.8, 3.8, 2.4][i % 4], r)
		i += 1
	return im

static func _ba_rubble(seed: int) -> Image:
	var r := BRUBBLE
	var im := Kit.soft(seed, [r[1], r[2], r[2], r[3]], [0.24, 0.54, 0.78], 4, 8)
	for p: Vector2i in Kit.spread(seed + 7, 6.6):
		var h := Px.hash3(p.x, p.y, seed)
		if h % 4 == 0:                                          # a stone
			var w := 2 + h % 2
			for i in w:
				Kit.wput(im, p.x + i, p.y, r[4] if i < w - 1 else r[3]); Kit.wput(im, p.x + i, p.y + 1, r[3] if i == 0 else r[1])
				Kit.wput(im, p.x + i + 1, p.y + 2, r[0])
		elif h % 4 < 3:
			Kit.wput(im, p.x, p.y, r[3]); Kit.wput(im, p.x + 1, p.y + 1, r[0])
	return im

# --- Barren sprites ---

## A lone fang of basalt with splinters at its foot.
static func _ba_spire(v: int, sd: int) -> Dictionary:
	var c := Px.img(80, 92)
	var gy := 80.0
	if v == 0:
		Kit.crag(c, 49.0, gy - 2, 7.5, 34.0, sd + 1, BBASALT, 0.3, 4.0)
		Kit.crag(c, 38.0, gy, 11.5, 62.0, sd, BBASALT, 0.26, -3.0)
		Kit.crag(c, 28.0, gy + 1, 5.5, 17.0, sd + 2, BBASALT, 0.35, -2.0)
	else:
		Kit.crag(c, 31.0, gy - 2, 8.0, 43.0, sd + 1, BBASALT, 0.3, -4.0)
		Kit.crag(c, 42.0, gy, 11.0, 55.0, sd, BBASALT, 0.24, 4.0)
		Kit.crag(c, 52.0, gy + 1, 5.0, 14.0, sd + 2, BBASALT, 0.4, 1.0)
	Kit.rubble(c, 40.0, gy + 1, [[-15.0, 0.0, 3.0, 2.4], [16.0, 0.0, 3.4, 2.6]], sd + 9, BBASALT)
	Kit.dusk(c, int(gy) - 18, [BBASALT])
	return Kit.fin(c, Vector2i(40, 81), Kit.SWAY, 0, [16.0, 6.5, 2.5, 0.5])

static func _ba_spire_low(sd: int) -> Dictionary:
	var c := Px.img(60, 44)
	Kit.crag(c, 36.0, 31.0, 6.0, 16.0, sd, BBASALT, 0.35, 3.0)
	Kit.crag(c, 24.0, 32.0, 5.5, 12.0, sd + 1, BBASALT, 0.4, -2.0)
	Kit.rubble(c, 30.0, 34.0, [[1.0, 0.0, 4.0, 3.0], [13.0, -1.0, 3.0, 2.4]], sd + 9, BBASALT)
	return Kit.fin(c, Vector2i(30, 33), Kit.SWAY, 0, [13.0, 5.5, 2.0, 0.5])

## Balanced rocks, three builds: a tall one, a wide cap on a thin waist, a low lean one.
static func _ba_stack(v: int, sd: int) -> Dictionary:
	var c := Px.img(80, 92)
	var gy := 80.0
	var a: Array = [
		[[0, 0, 12.0, 8.5], [1, -12, 9.0, 6.5], [-1, -21, 6.5, 5.5], [2, -28, 13.5, 8.0], [0, -40, 8.0, 5.5]],
		[[-1, 0, 10.0, 10.0], [0, -14, 5.5, 7.0], [1, -24, 17.0, 9.5]],
		[[3, 0, 14.0, 10.0], [-3, -15, 11.0, 7.5], [-7, -27, 6.0, 5.0]]][v]
	for i in a.size():
		Kit.rock(c, 40.0 + a[i][0], gy + a[i][1], a[i][2], a[i][3], sd + i * 5, BSTONE)
	Kit.rubble(c, 40.0, gy + 1, [[14.0, 0.0, 3.6, 2.8], [-14.0, 0.0, 2.8, 2.2]], sd + 9, BSTONE)
	return Kit.fin(c, Vector2i(40, 81), Kit.SWAY, 0, [14.0, 6.0, 2.5, 0.5])

## One bed of flat-lying rock: a lit top seen from above, under it a banded front, every other band set back.
static func _ba_bed(c: Image, x: float, gy: float, hw: float, h: float, tilt: float, sd: int) -> void:
	var L := Px.img(c.get_width(), c.get_height())
	for px in range(floori(x - hw), ceili(x + hw)):
		var u := (px + 0.5 - x) / hw
		var top := gy - h + tilt * u + Px.hash3(floori((px - x + 60.0) / 9.0), 7, sd) % 2 + 5.0 * pow(absf(u), 6.0)
		var face := 5.0 - 2.5 * absf(u)                       # how deep the top reads
		for y in range(int(top), int(gy + 1.5 - 2.0 * u * u)):
			var d := y - top - face
			var i := 4 if y - top < 1.0 and u < 0.4 else 3
			if d >= 0.0:
				var f := fposmod(d - tilt * u * 0.5, 13.0)     # beds of 8 and 5 px in turn
				var k := floori((d - tilt * u * 0.5) / 13.0)
				var inset := f >= 8.0
				if inset and absf(u) > 1.0 - 1.6 / hw:
					continue
				i = 1 if inset else 2
				if u < -0.55:
					i += 1
				elif u > 0.5:
					i -= 1
				if d < 1.0 or (not inset and floori(px - x) == int(hw * (Px.rand01(sd, k, 5) - 0.6))):    # the lip's shade, a crack
					i -= 1
			L.set_pixel(px, y, Kit.tone(BSTONE, i))
	Kit.on(c, L, P.INK_SOFT)

## A layered outcrop: a high bed behind, a lower one before it. No ore: a mark on a wood tile repeats.
static func _ba_slab(v: int, sd: int) -> Dictionary:
	var c := Px.img(88, 84)
	var gy := 72.0
	var a: Array = [[[40.0, -3, 14.0, 44.0, 3.0], [51.0, 1, 12.5, 23.0, 2.0]],
		[[50.0, -3, 13.0, 33.0, -3.0], [37.0, 1, 14.0, 21.0, -2.0]],
		[[42.0, 0, 18.0, 29.0, 2.0]]][v]
	for i in a.size():
		_ba_bed(c, a[i][0], gy + a[i][1], a[i][2], a[i][3], a[i][4], sd + i * 3)
	Kit.dusk(c, int(gy) - 13, [BSTONE])
	return Kit.fin(c, Vector2i(44, 73), Kit.SWAY, 0, [16.0, 6.5, 2.5, 0.5])

static func _ba_slab_low(v: int, sd: int) -> Dictionary:
	var c := Px.img(60, 44)
	var s := 1.0 if v == 0 else -1.0
	_ba_bed(c, 30.0 - 2 * s, 33.0, 12.5, 14.0, 2.0 * s, sd)
	Kit.rubble(c, 30.0, 34.0, [[12.0 * s, 0.0, 4.5, 3.4], [-12.0 * s, 1.0, 3.0, 2.4]], sd + 9, BSTONE)
	return Kit.fin(c, Vector2i(30, 34), Kit.SWAY, 0, [13.0, 5.5, 2.0, 0.5])

## What is left of a felled one: one low bed of the slab, or a stub of the spire, in its chips.
static func _ba_stump(v: int, sd: int) -> Dictionary:
	var c := Px.img(48, 44)
	if v == 0:
		_ba_bed(c, 22.0, 32.0, 8.5, 9.0, 1.5, sd)
	else:
		Kit.crag(c, 22.0, 32.0, 7.6, 10.0, sd, BSTONE, 0.8)
	Kit.rubble(c, 22.0, 33.0, [[10.0 - v * 20.0, 0.0, 3.2, 2.6]], sd + 1, BSTONE)
	return Kit.fin(c, Vector2i(22, 32), 0, 0, [10.0, 4.2, 1.5, 0.5])

static func _ba_boulder(v: int, sd: int) -> Dictionary:
	var c := Px.img(60, 44)
	var gy := 34.0
	var rx: float = [12.0, 9.0, 14.0][v]
	Kit.rock(c, 30.0, gy, rx, [9.0, 7.0, 10.0][v], sd, BSTONE if v != 1 else BBASALT)
	if v == 0:                                               # one old hit on its face
		for q in [[27, 26, 0], [28, 26, 0], [29, 26, 0], [26, 27, 0], [27, 27, 1], [28, 27, 1], [29, 27, 1], [30, 27, 3], [27, 28, 1], [28, 28, 3], [29, 28, 3]]:
			Px.tint(c, q[0], q[1], BSTONE[q[2]])
	elif v == 2:
		Kit.rock(c, 44.0, gy + 1.0, 5.0, 4.0, sd + 4, BBASALT)
	return Kit.fin(c, Vector2i(30, int(gy)), 0, 0, [rx, rx * 0.4, 2.0, 0.0])

static func _ba_pebbles(v: int, sd: int) -> Dictionary:
	var c := Px.img(32, 20)
	var a: Array = [[[10, 13, 4.0, 3.2], [17, 14, 3.0, 2.4], [22, 12, 2.4, 2.0]], [[12, 13, 3.0, 2.6], [18, 14, 4.2, 3.2]],
		[[9, 12, 2.6, 2.2], [14, 14, 3.6, 2.8], [20, 13, 3.2, 2.8], [24, 14, 2.0, 1.6]]][v]
	for i in a.size():
		Kit.rock(c, a[i][0], a[i][1], a[i][2], a[i][3], sd + i, BSTONE if (i + v) % 2 == 0 else BBASALT)
	return Kit.fin(c, Vector2i(16, 14), 0)

## Flat: small craters in the dust (drawn under people's feet).
static func _ba_crater(v: int) -> Dictionary:
	var c := Px.img(30, 22)
	var pits: Array = [[[14, 11, 7.6]], [[11, 10, 5.0], [20, 13, 2.8]], [[10, 8, 2.6], [16, 12, 3.8], [22, 8, 2.0]]][v]
	for p in pits:
		_ba_pit(c, p[0], p[1], p[2], BDUST)
	return {"img": c, "origin": Vector2i(14, 13)}

## Forage: a ring of dark stones around a pocket of red ice beads.
static func _ba_nest(sd: int, ripe: bool) -> Dictionary:
	var c := Px.img(52, 42)
	for q in [[-7, -5, 5.5, 5.0], [1, -7, 6.0, 5.0], [9, -5, 5.0, 4.6]]:
		Kit.rock(c, 26.0 + q[0], 32.0 + q[1], q[2], q[3], sd + int(q[0]), BSTONE)
	var L := Px.img(52, 42)
	Px.ellipse(L, 26.5, 27.0, 9.5, 4.6, BROCK[0])
	Px.ellipse(L, 26.5, 27.6, 8.4, 3.6, BROCK[1])
	c.blend_rect(L, Rect2i(0, 0, 52, 42), Vector2i.ZERO)
	if ripe:
		for q in [[-7, -8], [-3, -9], [2, -10], [6, -8], [-5, -5], [0, -6], [4, -5]]:
			Kit.berry(c, 26 + q[0], 32 + q[1])
	for q in [[-10, 0, 4.4, 4.0], [-3, 1, 4.6, 3.6], [5, 1, 4.8, 3.8], [12, 0, 4.0, 3.8]]:
		Kit.rock(c, 26.0 + q[0], 32.0 + q[1], q[2], q[3], sd + 20 + int(q[0]), BSTONE)
	return Kit.fin(c, Vector2i(26, 32), 0, 0, [13.0, 5.0, 2.0, 0.0])

static func _barren_panel() -> Dictionary:
	var gr := _barren_grounds()
	var w := "bio/barren/"
	return Kit.panel("barren", "Barren", "strange planet", {".": gr[K_OPEN], "f": gr[K_FOREST], "r": gr[K_ROCK],
			"s": gr[K_SHORE], "~": gr[K_WATER], "^": gr[K_HIGH], "i": gr[K_WATER], "b": gr[K_SPARE]},
		{"tree": [w + "tree_slab0", w + "tree_slab1", w + "tree_slab2", w + "tree_slab_low0", w + "tree_slab_low1",
			w + "tree_spire0", w + "tree_spire1", w + "tree_spire_low0", w + "tree_stack0", w + "tree_stack1", w + "tree_stack2"],
			"boulder": [w + "boulder0", w + "boulder1", w + "boulder2"],
			"tuft": [w + "tuft0", w + "tuft1", w + "tuft2"], "flower": [w + "flower0", w + "flower1", w + "flower2"],
			"bush": [w + "bush/berries"]},
		{"cliff": "barren_cliff", "nomirror": ["cliff", "farmland", "barren_cliff"], "cliff_top": BHIGH[4],
			"shallow": BPOOL[3], "foam": BPOOL[5]}, 26500)

static func _barren_ramps() -> Dictionary:
	return {
		"fixed": [P.BERRY],
		"foliage": [
			{"name": "warm stone and basalt", "BSTONE": BSTONE, "BBASALT": BBASALT, "BORE": BORE},
			{"name": "bone and brown", "BSTONE": Kit.hex("4a4236 766a56 a2967c c8bea4 ece6d0"), "BBASALT": Kit.hex("2c2320 463a34 64564c 86766a b4a698"),
				"BORE": Kit.hex("2c4a50 4c7c80 80b2ac c4e4d4")},
			{"name": "blue slate", "BSTONE": Kit.hex("30363f 4e5864 727f8c 9caab4 ced8dc"), "BBASALT": Kit.hex("1e2030 32364a 4a5068 687088 98a2b6"),
				"BORE": Kit.hex("4c3452 7c5a82 b48cb4 e6c8e0")},
		],
		"ground": [
			{"name": "grey dust", "BDUST": BDUST, "BRUBBLE": BRUBBLE, "BROCK": BROCK, "BSILT": BSILT, "BHIGH": BHIGH, "BASH": BASH},
			{"name": "tan dust", "BDUST": Kit.hex("5a4c3e 7e6e5a 8e7d67 9e8d75 c0b094"), "BRUBBLE": Kit.hex("40372f 60544a 706358 807266 a09282"),
				"BROCK": Kit.hex("342c2a 544842 716459 8f8172 bcae98"), "BSILT": Kit.hex("766650 9c8c70 ac9b7e bcab8e d8caac"),
				"BHIGH": Kit.hex("524840 7c6e62 908274 a49686 cabeac"), "BASH": Kit.hex("2c2624 423a36 504642 5e5450 807468")},
			{"name": "blue dust", "BDUST": Kit.hex("3c4454 5a6476 687386 768296 9ca8b8"), "BRUBBLE": Kit.hex("2c3240 465062 525c70 606a7e 828ca0"),
				"BROCK": Kit.hex("262a38 404658 5a6274 788092 a4acbc"), "BSILT": Kit.hex("586270 7c8894 8b97a2 9ba7b0 bcc8ce"),
				"BHIGH": Kit.hex("3e4658 626c80 758094 8894a6 b0bcca"), "BASH": Kit.hex("20222c 32363f 3e424c 4c505a 6a707c")},
		],
		"water": [
			{"name": "slate pool", "BPOOL": BPOOL},
			{"name": "rust pool", "BPOOL": Kit.hex("38241e 50342a 664638 84604c ac8a70 dcc8b0")},
			{"name": "silver pool", "BPOOL": Kit.hex("444a58 646c7c 7e8896 9ca6b0 c0c8ce eaf0f0")},
		],
	}
