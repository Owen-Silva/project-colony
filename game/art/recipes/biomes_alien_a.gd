extends RefCounted
## Strange biomes, first half: FUNGAL (14) and CRYSTAL (15). BIOMES_CONTRACT.md section 8 interface
## (grounds, variants, build_variant, build, panels), discovered by game/art/biome_bake.gd by its file name.
## What stands where a tree stands: a mushroom on a woody stalk (chopped) or a crystal spire in its own
## rubble (mined). Size classes are the home trees' (plants.gd: 33 to 48 px wide, 62 to 75 px tall).
## Colours: each belongs to one ramp of one channel (or "fixed"), so a palette pick recolours exactly.

const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")
const Plants = preload("res://game/art/recipes/plants.gd")
const Terrain = preload("res://game/art/recipes/terrain.gd")
const Kit = preload("res://game/art/recipes/strange_kit.gd")
const ArtSet = preload("res://game/art/art_set.gd")

const BIOMES := ["fungal", "crystal"]
const CHANNELS := ["foliage", "ground", "water"]
const IDS := {14: "fungal", 15: "crystal"}
enum { K_OPEN, K_FOREST, K_ROCK, K_SHORE, K_WATER, K_HIGH, K_ICE, K_SPARE }

static func key(b: int) -> String:
	return IDS.get(b, "")

static func grounds(b: int) -> Dictionary:
	match key(b):
		"fungal":
			return _fungal_grounds()
		"crystal":
			return _crystal_grounds()
	return {}

static func ramps(biome: String) -> Dictionary:
	match biome:
		"fungal":
			return _fungal_ramps()
		"crystal":
			return _crystal_ramps()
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
		"fungal":
			_build_fungal(s, seed)
		"crystal":
			_build_crystal(s, seed)

## Biome b's grounds and sprites at palette slot value `pal` (only this biome is drawn, never the whole file).
static func build_variant(s, seed: int, b: int, pal: int) -> void:
	var k := key(b)
	if k == "":
		return
	var t = ArtSet.new()
	_build_one(t, seed, k)
	Kit.pour(s, t, variant_map(k, pal_dict(pal)))

static func panels() -> Array:
	return [_fungal_panel(), _crystal_panel()]

# ==================================================================================================
# FUNGAL: a floor of mycelium felt under stands of parasols, bells and bracketed snags. Dusty mauve
# ground, buff and plum caps, ochre gills, tan woody stalks. No glow, no neon.
# ==================================================================================================

const FCAP := [Color("#574450"), Color("#8c7069"), Color("#b99981"), Color("#dabd9d"), Color("#f2e0c0")]
const FROSE := [Color("#3f1f3a"), Color("#65314f"), Color("#8c4a64"), Color("#b37380"), Color("#d9a7a2")]
const FGILL := [Color("#59352f"), Color("#8c5a40"), Color("#bd8952"), Color("#dfb679")]
const FBRACK := [Color("#49292b"), Color("#743f33"), Color("#a16540"), Color("#c98e56"), Color("#e9c68c")]
const FTHREAD := [Color("#705c7e"), Color("#9e89aa"), Color("#cdbed2"), Color("#f1e8ee")]
const FSTALK := [Color("#412c34"), Color("#6e4e4a"), Color("#9a755e"), Color("#c6a27d"), Color("#e8cfa8")]
const FMAT := [Color("#4a3450"), Color("#6c4c72"), Color("#866290"), Color("#a07ca4"), Color("#c8aac2")]
const FLOAM := [Color("#33253b"), Color("#4c3751"), Color("#64485f"), Color("#7f6076"), Color("#a5889a")]
const FROCK := [Color("#393245"), Color("#58506a"), Color("#7c738a"), Color("#a298a8"), Color("#cac0c8")]
const FMUD := [Color("#6b4b49"), Color("#96705f"), Color("#b8937a"), Color("#d2b295"), Color("#e8d2b4")]
const FSHELF := [Color("#5c4a6c"), Color("#7f6b8e"), Color("#a38fae"), Color("#c2b0c8"), Color("#e2d6e2")]
const FROT := [Color("#291f30"), Color("#3e2f40"), Color("#554050"), Color("#6d5562"), Color("#94786f")]
const FPOOL := [Color("#1c3245"), Color("#264858"), Color("#336069"), Color("#4b817f"), Color("#7fb2a4"), Color("#c3dfcc")]

static func _fungal_grounds() -> Dictionary:
	return {
		K_OPEN: ["fungal_mat", 6.0, 5.0, 4.0, FMAT[0]],
		K_FOREST: ["fungal_loam", 7.0, 5.0, 5.0, FLOAM[0]],
		K_ROCK: ["fungal_rock", 3.0, 4.0, 3.0, FROCK[0]],
		K_SHORE: ["fungal_mud", 2.0, 3.0, 2.0, FMUD[0]],
		K_WATER: ["fungal_pool", 0.0, 0.0, 0.0, FPOOL[0]],
		K_HIGH: ["fungal_shelf", 9.0, 5.0, 4.0, FSHELF[0]],
		K_SPARE: ["fungal_rot", 4.0, 3.0, 3.0, FROT[0]],
	}

static func _build_fungal(s, seed: int) -> void:
	s.add_ground("fungal_mat", _fg_mat(seed + 14001))
	s.add_ground("fungal_loam", _fg_loam(seed + 14002))
	s.add_ground("fungal_rock", Kit.g_rock(seed + 14003, FROCK))
	s.add_ground("fungal_mud", Kit.g_sand(seed + 14004, FMUD, 0.4, 0.5))
	s.add_ground("fungal_pool", Kit.g_water(seed + 14005, FPOOL))
	s.add_ground("fungal_shelf", _fg_shelf(seed + 14006))
	s.add_ground("fungal_rot", _fg_rot(seed + 14007))
	s.add_ground("fungal_cliff", Kit.g_cliff(seed + 14008, FROCK, 6, 10))
	var w := "bio/fungal/"
	for v in 2:
		Kit.add(s, w + "tree_parasol%d" % v, _fg_parasol(v, seed + 14100 + v * 7))
		Kit.add(s, w + "tree_bell%d" % v, _fg_bell(v, seed + 14120 + v * 7))
		Kit.add(s, w + "tree_shelf%d" % v, _fg_snag(v, seed + 14140 + v * 7))
		Kit.add(s, w + "tree_cluster%d" % v, _fg_cluster(v, seed + 14160 + v * 7))
		Kit.add(s, w + "tree_parasol_low%d" % v, _fg_low(v, FCAP, seed + 14180 + v * 7))
	Kit.add(s, w + "tree_bell_low0", _fg_low(1, FROSE, seed + 14195))
	for v in 3:
		Kit.add(s, w + "boulder%d" % v, _fg_boulder(v, seed + 14200 + v * 7))
	for v in 3:
		Kit.add(s, w + "tuft%d" % v, _fg_tuft(v))
	for v in 3:
		Kit.add(s, w + "flower%d" % v, _fg_flower(v))
	for v in 2:
		Kit.add(s, w + "stump/%d" % v, _fg_stump(v, seed + 14240 + v * 7))
	Kit.add(s, w + "bush/berries", _fg_bush(seed + 14300, true))
	Kit.add(s, w + "bush/picked", _fg_bush(seed + 14300, false))

# --- Fungal grounds ---

## Mycelium felt: soft mauve patches, short pale threads that fork, a rare pin head. Calm: people stand on it.
static func _fg_mat(seed: int) -> Image:
	var r := FMAT
	var im := Terrain._base(seed, [r[1], r[2], r[2], r[3]], [0.14, 0.5, 0.83], 16.0, 0.15)
	Terrain._scatter(im, seed + 4, 11, 0.55, func(m: Image, x: int, y: int, h: int) -> void:
		var dir := 1 if h % 2 == 0 else -1
		for i in 4 + h % 3:                                     # one thread, a dark hair under it
			var yy := y - (i * (1 + (h >> 3) % 2)) / 2
			Kit.wput(m, x + i * dir, yy, r[3])
			if i % 2 == 0:
				Kit.wput(m, x + i * dir, yy + 1, r[1])
		if h % 3 == 0:
			Kit.wput(m, x + 2 * dir, y - 2, r[3])
			Kit.wput(m, x + 3 * dir, y - 3, r[4]))
	return im

## Dark loam under the stands: leaf-like scraps of old cap, pale thread ends.
static func _fg_loam(seed: int) -> Image:
	var r := FLOAM
	var im := Terrain._base(seed, [r[1], r[2], r[2], r[3]], [0.2, 0.52, 0.86], 12.0, 0.25)
	Terrain._scatter(im, seed + 4, 8, 0.5, func(m: Image, x: int, y: int, h: int) -> void:
		if h % 4 < 2:   # a curled scrap: lit top edge, dark below
			Kit.wput(m, x, y, r[3]); Kit.wput(m, x + 1, y - 1, r[3]); Kit.wput(m, x + 2, y - 1, r[3])
			Kit.wput(m, x + 1, y, r[1]); Kit.wput(m, x + 2, y, r[0]); Kit.wput(m, x + 3, y, r[1])
		elif h % 4 == 2:
			Kit.wput(m, x, y, r[4]); Kit.wput(m, x, y + 1, r[0])
		else:
			Kit.wput(m, x, y, r[1]); Kit.wput(m, x + 1, y, r[0]))
	return im

## High ground: pale stone with a net of mycelium grown over it. The threads wander, fade out and come back; a few
## button caps sit between them.
static func _fg_shelf(seed: int) -> Image:
	var r := FSHELF
	var im := Kit.soft(seed, [r[1], r[2], r[2], r[3]], [0.14, 0.5, 0.86], 5, 10)
	var ed: PackedFloat32Array = Kit.cells(Kit.spread(seed + 3, 15.0), 1.5)[1]
	for y in 64:
		for x in 64:
			var bare := Kit.wide(x, y, seed + 9, 5, 8)
			if bare < 0.44:
				continue
			var wx := posmod(x + roundi(2.6 * sin(y * TAU * 3.0 / 64.0)), 64)
			var wy := y + roundi(2.0 * sin(x * TAU * 4.0 / 64.0))
			if ed[posmod(wy, 64) * 64 + wx] < 0.9:
				im.set_pixel(x, y, r[4] if bare > 0.74 else r[3])
			elif ed[posmod(wy - 1, 64) * 64 + wx] < 0.9:
				im.set_pixel(x, y, r[1])
	for p: Vector2i in Kit.spread(seed + 7, 18.0):
		var w := 2 + Px.hash3(p.x, p.y, seed) % 2
		for i in w:
			Kit.wput(im, p.x + i, p.y, r[4]); Kit.wput(im, p.x + i, p.y + 1, r[3] if i < w - 1 else r[1])
			Kit.wput(im, p.x + i, p.y + 2, r[0] if i else r[1])
	return im

## Rot hollow: black wet mud, bubbles, a dull film of light.
static func _fg_rot(seed: int) -> Image:
	var r := FROT
	var im := Terrain._base(seed, [r[0], r[1], r[2], r[3]], [0.2, 0.5, 0.86], 14.0, 0.2)
	Terrain._scatter(im, seed + 4, 11, 0.5, func(m: Image, x: int, y: int, h: int) -> void:
		if h % 3 == 0:       # a bubble
			Kit.wput(m, x, y, r[4]); Kit.wput(m, x + 1, y, r[3]); Kit.wput(m, x, y + 1, r[3]); Kit.wput(m, x + 1, y + 1, r[0])
		else:
			for i in 3 + h % 3:
				Kit.wput(m, x + i, y, r[3]))
	return im

# --- Fungal sprites ---

## A ragged ring of skin around the stalk, sagging at the front.
static func _fg_ring(c: Image, cx: float, y: float, hw: float) -> void:
	var L := Px.img(c.get_width(), c.get_height())
	for x in range(floori(cx - hw), ceili(cx + hw)):
		var u := (x + 0.5 - cx) / hw
		var dy := 2.4 * sqrt(maxf(1.0 - u * u, 0.0))
		var hgt := 3 + Px.hash3(x, 5, int(cx * 3.0)) % 2
		for k in hgt:
			var i := 4 if k == 0 and u < 0.4 else (3 if u < 0.1 else 2)
			if k == hgt - 1:
				i -= 1
			Px.put(L, x, int(y + dy) + k, FCAP[i])
	Kit.on(c, L, FSTALK[0])

## Small mushroom at a big one's foot.
static func _fg_small(c: Image, x: float, gy: int, h: float, hw: float, ramp: Array, sd: int) -> void:
	Kit.stalk(c, x, gy - h, gy, hw * 0.55, hw * 0.7, 0.0, sd, gy - h + 3.0, FSTALK)
	Kit.cap(c, x, gy - h, hw, hw * 0.85, ramp, FGILL, sd)

## Parasol: a wide cream cap on a tall woody stalk, a skin ring, ochre warts. v1 leans and doubles its cap.
static func _fg_parasol(v: int, sd: int) -> Dictionary:
	var c := Px.img(88, 96)
	var cx := 44.0
	var gy := 86
	var lean := 0.0 if v == 0 else 4.0
	var top := gy - (45 if v == 0 else 34)
	Kit.stalk(c, cx, top, gy, 7.0, 10.0, lean, sd, top + 12.0, FSTALK)
	_fg_ring(c, cx + lean * 0.35, gy - (26 if v == 0 else 19), 7.5)
	if v == 1:
		Kit.cap(c, cx + lean * 0.6 + 1.0, top + 10, 15.0, 7.0, FCAP, FGILL, sd + 3)
	var spots := [[-0.42, -0.52, 2.4], [0.12, -0.72, 2.0], [0.38, -0.30, 2.2], [-0.12, -0.18, 2.6], [-0.70, -0.08, 1.7], [0.70, 0.02, 1.6]]
	Kit.cap(c, cx + lean, top, 23.0 if v == 0 else 18.0, 17.0 if v == 0 else 14.0, FCAP, FGILL, sd, spots if v == 0 else [], [FBRACK[1], FBRACK[2], FBRACK[3]])
	if v == 0:
		_fg_small(c, cx + 13.0, gy + 1, 8.0, 5.5, FCAP, sd + 9)
	else:
		_fg_small(c, cx - 12.0, gy + 1, 7.0, 5.0, FCAP, sd + 9)
	Kit.dusk(c, gy - 24, [FSTALK, FGILL, FCAP])
	return Kit.fin(c, Vector2i(int(cx), gy), Kit.SWAY, 0, [15.0, 6.5, 3.0, 1.0])

## Knee high: a huddle of young caps, the stand's open places.
static func _fg_low(v: int, ramp: Array, sd: int) -> Dictionary:
	var c := Px.img(60, 44)
	var s := 1.0 if v == 0 else -1.0
	_fg_small(c, 30.0 + 8.0 * s, 33, 11.0, 7.0, ramp, sd + 1)
	_fg_small(c, 30.0 - 4.0 * s, 35, 14.0, 9.5, ramp, sd + 2)
	_fg_small(c, 30.0 + 10.0 * s, 37, 5.0, 5.0, ramp, sd + 3)
	Kit.dusk(c, 24, [FSTALK, FGILL, ramp])
	return Kit.fin(c, Vector2i(30, 36), Kit.SWAY, 0, [13.0, 5.5, 2.0, 0.0])

## What is left of a felled one: the foot of the stalk, pale and spongy where it was cut; the second has a new cap.
static func _fg_stump(v: int, sd: int) -> Dictionary:
	var c := Px.img(48, 44)
	Kit.stub(c, 22.0, 32, 6.4 + v * 0.8, 8 - v, FSTALK, [FSTALK[4], FSTALK[3], FGILL[2]], sd)
	if v == 1:
		_fg_small(c, 32.0, 33, 5.0, 4.6, FCAP, sd + 1)
	return Kit.fin(c, Vector2i(22, 32), 0, 0, [9.0, 4.0, 1.5, 0.5])

## Bell: a tall narrow cap hanging low over its stalk, a torn hem.
static func _fg_bell(v: int, sd: int) -> Dictionary:
	var c := Px.img(72, 100)
	var cx := 36.0
	var gy := 88
	var lean := -2.0 if v == 0 else 3.0
	var hem := gy - (30 if v == 0 else 26)
	var hh := 40.0 if v == 0 else 37.0
	var hw := 13.5 if v == 0 else 15.0
	Kit.stalk(c, cx, hem - 8, gy, 6.0, 9.0, lean, sd, hem + 8.0, FSTALK)
	var L := Px.img(c.get_width(), c.get_height())
	var l := Px.LIGHT.normalized()
	var xc := cx + lean
	for y in range(int(hem - hh), int(hem) + 7):
		var f := clampf((hem - y) / hh, 0.0, 1.0)                    # 0 = hem, 1 = tip
		var w := hw * (1.0 - pow(f, 2.3)) + 1.2 * sin(clampf(f * 7.0, 0.0, PI))
		w += 2.0 * pow(1.0 - f, 6.0)                                    # the hem flares
		for x in range(floori(xc - w), ceili(xc + w)):
			var u := (x + 0.5 - xc) / maxf(w, 0.5)
			var hang := hem + 2.5 * sqrt(maxf(1.0 - u * u, 0.0)) + float(Px.hash3(int(x / 2.0), 3, sd) % 3)
			if y > hang or absf(u) > 1.0:
				continue
			var n := Vector3(u, -0.35 - f * 0.45, sqrt(maxf(1.0 - u * u, 0.0)) + 0.3).normalized()
			var t := clampf((n.dot(l) + 0.1) / 1.1, 0.0, 0.999) * 5.0
			if posmod(roundi(u * 5.5 + 20.0), 2) == 0 and f < 0.72:        # soft pleats running to the hem
				t -= 0.7
			if y > hem - 1:
				t -= 0.8
			L.set_pixel(x, y, Plants._pick(FROSE, t, x, y, 0.12))
	Kit.on(c, L, P.INK_SOFT)
	_fg_small(c, cx + (10.0 if v == 0 else -10.0), gy + 1, 9.0, 4.5, FROSE, sd + 5)
	Kit.dusk(c, gy - 37, [FROSE, FSTALK, FGILL])
	return Kit.fin(c, Vector2i(int(cx), gy), Kit.SWAY, 0, [11.0, 5.0, 2.5, 1.0])

## One bracket growing out of a trunk: a thick rounded shelf that hugs the bark, growth rings on top, a pale young
## rim, pores under the lip. dir -1 / +1 = the side it leans out to; x0 = the trunk's edge.
static func _fg_bracket(c: Image, x0: float, y: float, dir: int, w: float, h: float) -> void:
	var L := Px.img(c.get_width(), c.get_height())
	var mx := x0 + dir * w * 0.36
	var hw := w * 0.72
	for yy in range(floori(y - h), ceili(y + 5.0)):
		for xx in range(floori(mx - hw), ceili(mx + hw)):
			var u := (xx + 0.5 - mx) / hw
			if absf(u) >= 1.0:
				continue
			var k := sqrt(1.0 - u * u)
			var top := y - h * k
			var bot := y + 3.6 * k
			if yy + 0.5 < top or yy + 0.5 > bot:
				continue
			if yy > y + 0.4 * k:
				L.set_pixel(xx, yy, FGILL[2 if yy < y + 1.6 and u < 0.4 else 1])
				continue
			var d := Vector2((xx + 0.5 - x0) / (w * 1.08), (yy + 0.5 - y + h * 0.45) / (h * 0.75)).length()
			var i := 2 if d < 0.3 else (3 if d < 0.52 else (2 if d < 0.66 else 3))
			if yy > y - 1.4 * k or (yy - top < 1.3 and u < 0.45):
				i = 4                                                    # the young rim, and the lit upper edge
			if u > 0.55:
				i -= 1
			L.set_pixel(xx, yy, FBRACK[clampi(i, 0, 4)])
	Kit.on(c, L, FSTALK[0])

## Snag: a dead, woody trunk stacked with ochre brackets, one cap left at its crown.
static func _fg_snag(v: int, sd: int) -> Dictionary:
	var c := Px.img(84, 100)
	var cx := 42.0
	var gy := 88
	var top := gy - (58 if v == 0 else 52)
	Kit.stalk(c, cx, top, gy, 8.5, 13.0, 2.0 if v == 0 else -3.0, sd, top + 5.0, FSTALK)
	var lay := [[12, 1, 12.0, 6.0], [22, -1, 16.0, 8.0], [34, 1, 17.0, 8.5], [45, -1, 12.0, 6.5]] if v == 0 else \
		[[13, -1, 13.0, 6.5], [24, 1, 17.0, 8.5], [36, -1, 15.0, 7.5]]
	for b in lay:
		_fg_bracket(c, cx + b[1] * 3.0, top + float(b[0]), b[1], b[2], b[3])
	Kit.cap(c, cx + (2.0 if v == 0 else -3.0), top, 12.0 if v == 0 else 14.0, 9.0, FBRACK, FGILL, sd + 2)
	Kit.dusk(c, gy - 24, [FBRACK, FSTALK, FGILL])
	return Kit.fin(c, Vector2i(int(cx), gy), Kit.SWAY, 0, [12.0, 5.5, 2.5, 1.0])

## Cluster: three stout buff mushrooms from one foot, stepping up.
static func _fg_cluster(v: int, sd: int) -> Dictionary:
	var c := Px.img(88, 92)
	var cx := 44.0
	var gy := 80
	var a: Array = [[7.0, -36.0, 13.5, 12.0, 4.0], [-9.0, -27.0, 13.0, 11.0, -3.0], [10.0, -15.0, 9.5, 8.0, 3.0]] if v == 0 else \
		[[-6.0, -38.0, 14.0, 12.5, -4.0], [10.0, -25.0, 12.5, 10.5, 3.0], [-10.0, -13.0, 9.0, 7.5, -2.0]]
	for i in 3:
		var q: Array = a[i]
		var x: float = cx + q[0] * 0.62
		Kit.stalk(c, x, gy + q[1], gy + (i if i < 2 else 2), 5.0 + (2 - i), 7.5 + (2 - i), q[4], sd + i, gy + q[1] + 8.0, FSTALK)
	for i in 3:
		var q: Array = a[i]
		if i > 0:                                        # stalks of the front ones stand before the cap behind
			var x: float = cx + q[0] * 0.62
			Kit.stalk(c, x, gy + q[1], gy + i, 5.0 + (2 - i), 7.5 + (2 - i), q[4], sd + i, gy + q[1] + 8.0, FSTALK)
		var big := i == (1 if v == 0 else 0)
		var spots := [[-0.35, -0.5, 1.9], [0.25, -0.62, 1.6], [0.45, -0.1, 1.8], [-0.1, -0.05, 1.7]] if big else []
		Kit.cap(c, cx + q[0] * 0.62 + q[4], gy + q[1], q[2], q[3], FCAP, FGILL, sd + 20 + i, spots,
			[FBRACK[1], FBRACK[2], FBRACK[3]])
	Kit.dusk(c, gy - 22, [FSTALK, FGILL, FCAP])
	return Kit.fin(c, Vector2i(int(cx), gy + 1), Kit.SWAY, 0, [14.0, 6.0, 2.5, 1.0])

## Mauve boulder with felt on its crown and a few little caps in its lee.
static func _fg_boulder(v: int, sd: int) -> Dictionary:
	var c := Px.img(56, 48)
	var gy := 36
	var rx: float = [12.0, 9.0, 14.0][v]
	var ry: float = [9.0, 7.0, 10.0][v]
	Kit.rock(c, 28.0, gy, rx, ry, sd, FROCK)
	# felt running down from the crown
	for x in range(int(28 - rx), int(28 + rx)):
		var d := int(2.0 + 2.6 * Px.noise(x, 3, sd, 3.0) * (1.0 - absf(x - 27.0) / rx))
		var k := 0
		for y in range(0, gy):
			if c.get_pixel(x, y).a > 0.5:
				if k < d and absf(x - 26.0) < rx * 0.66:
					Px.put(c, x, y, FTHREAD[2] if k == 0 else FTHREAD[1])
				k += 1
	if v != 1:
		_fg_small(c, 28.0 + rx * 0.72, gy + 1, 6.0, 4.0, FROSE if v == 0 else FCAP, sd + 3)
	if v == 2:
		_fg_small(c, 28.0 - rx * 0.8, gy + 1, 4.0, 3.2, FROSE, sd + 4)
	return Kit.fin(c, Vector2i(28, gy), 0, 0, [rx, ry * 0.5, 2.0, 0.0])

const FTUFTS := [
	["..o.....o..", "..h..o..h..", "o.l..h..l.o", "h.lh.l.hl.h", "lmh.ll.mhml", ".mlmhlmlmm.", "..mmlmmmm.."],
	["..l...l..l.", "l.l.l.l.l..", "ll.lsl.ll.l", ".lsl.sl.sl.", "..lsslssl..", "...sssss...", "....dsd...."],
	["....hhh....", "...hhllm...", ".hhllllmhh.", "hhllmlmhhlm", "hllmmmhhllm", "mmmmm.mmmm."],
]

static func _fg_tuft(v: int) -> Dictionary:
	if v == 1:       # coral fungus
		return Kit.stamp(FTUFTS[1], {"l": FROSE[4], "s": FROSE[3], "d": FROSE[2]}, Kit.SWAY)
	return Kit.stamp(FTUFTS[v], {"o": FBRACK[3], "h": FTHREAD[3], "l": FTHREAD[2], "m": FTHREAD[1]}, Kit.SWAY)

## The small ground bloom (drawn flat under people): ochre cups, veiled bells, a ring of buttons.
static func _fg_flower(v: int) -> Dictionary:
	var c := Px.img(26, 22)
	var cup := [".hhll.", "hkkkkl", "hkkklm", ".lmmm.", "..mm.."]
	var p := {"h": FBRACK[4], "l": FBRACK[3], "m": FBRACK[2], "k": FBRACK[0]}
	var small := [".hl.", "hkkm", ".mm."]
	match v:
		0:
			Plants._stamp(c, 4, 6, cup, p)
			Plants._stamp(c, 12, 10, cup, p)
			Plants._stamp(c, 13, 4, small, p)
		1:
			for q in [[5, 8], [11, 6], [16, 10]]:
				Plants._stamp(c, q[0], q[1], [".l.", "hls", "hls", "lsd", ".k.", ".k."], {"h": FROSE[4], "l": FROSE[3], "s": FROSE[2], "d": FROSE[1], "k": FTHREAD[1]})
		2:
			for i in 7:
				var a := TAU * i / 7.0
				var x := 12 + roundi(cos(a) * 7.5)
				var y := 10 + roundi(sin(a) * 4.2)
				Plants._stamp(c, x - 1, y - 1, ["hl", "lm"], {"h": FCAP[4], "l": FCAP[3], "m": FCAP[2]})
	return Kit.fin(c, Vector2i(12, 14), 0)

## Food: a low clump of plump red button caps on felt; picked = pale stubs.
static func _fg_bush(sd: int, ripe: bool) -> Dictionary:
	var c := Px.img(48, 40)
	var gy := 30
	Kit.dome(c, 24.0, gy - 4.0, 13.0, 6.0, FTHREAD, FTHREAD[0])
	for x in range(10, 38):                                # felt hem: a few dark roots at the ground
		if Px.hash3(x, 1, sd) % 3 == 0:
			Px.tint(c, x, gy, FTHREAD[0])
	var at := [[-3.0, -11.0, 5.0], [6.0, -10.0, 4.4], [-9.0, -6.0, 4.4], [1.0, -5.0, 5.0], [10.0, -4.0, 3.8]]
	for i in at.size():
		var q: Array = at[i]
		var x: float = 24.0 + q[0]
		var y: float = gy + q[1]
		var r: float = q[2]
		if ripe:
			var L := Px.img(48, 40)
			Px.rect(L, int(x) - 1, int(y), 3, 5, FCAP[3])
			Px.shaded_ellipse(L, x, y, r, r * 0.85, P.BERRY)
			Px.tint(L, int(x - r * 0.35), int(y - r * 0.4), P.WHITE)
			Kit.on(c, L, P.INK_SOFT)
		else:
			var L := Px.img(48, 40)
			Px.rect(L, int(x) - 1, int(y) + 1, 3, 4, FCAP[2])
			Px.rect(L, int(x) - 1, int(y) + 1, 3, 1, FCAP[4])
			Kit.on(c, L, FTHREAD[0])
	return Kit.fin(c, Vector2i(24, gy), 0, 0, [13.0, 5.0, 2.0, 0.0])

static func _fungal_panel() -> Dictionary:
	var gr := _fungal_grounds()
	var w := "bio/fungal/"
	return Kit.panel("fungal", "Fungal", "strange planet", {".": gr[K_OPEN], "f": gr[K_FOREST], "r": gr[K_ROCK],
			"s": gr[K_SHORE], "~": gr[K_WATER], "^": gr[K_HIGH], "i": gr[K_WATER], "b": gr[K_SPARE]},
		{"tree": [w + "tree_parasol0", w + "tree_parasol1", w + "tree_bell0", w + "tree_bell1", w + "tree_shelf0",
			w + "tree_shelf1", w + "tree_cluster0", w + "tree_cluster1", w + "tree_parasol_low0", w + "tree_parasol_low1",
			w + "tree_bell_low0"], "boulder": [w + "boulder0", w + "boulder1", w + "boulder2"],
			"tuft": [w + "tuft0", w + "tuft1", w + "tuft2"], "flower": [w + "flower0", w + "flower1", w + "flower2"],
			"bush": [w + "bush/berries"]},
		{"cliff": "fungal_cliff", "nomirror": ["cliff", "farmland", "fungal_cliff"], "cliff_top": FSHELF[4],
			"shallow": FPOOL[3], "foam": FPOOL[5]}, 14500)

static func _fungal_ramps() -> Dictionary:
	return {
		"fixed": [FSTALK, P.BERRY],
		"foliage": [
			{"name": "buff and plum", "FCAP": FCAP, "FROSE": FROSE, "FGILL": FGILL, "FBRACK": FBRACK, "FTHREAD": FTHREAD},
			{"name": "honey and rust", "FCAP": Kit.hex("60443a 9a6a42 cc974e e8c06e f8e2a4"),
				"FROSE": Kit.hex("4a2420 7a3a2a ab5a38 d18350 edb880"), "FGILL": Kit.hex("50403e 827064 b2a088 d8cab0"),
				"FBRACK": Kit.hex("4a2a3a 7c4456 aa6876 d0929a ecc4c0"), "FTHREAD": Kit.hex("7a6470 a89298 d6c6c2 f6eee4")},
			{"name": "ash and slate blue", "FCAP": Kit.hex("4a4e62 7a8094 a8aeba ced2d6 eef0ec"),
				"FROSE": Kit.hex("28304e 404e74 627498 8ca0ba bed0da"), "FGILL": Kit.hex("543a50 80607a ac8ca4 d2bac8"),
				"FBRACK": Kit.hex("40343c 6a5860 948288 bcaeae e2dad2"), "FTHREAD": Kit.hex("626480 9094ae c2c6d6 eceef2")},
		],
		"ground": [
			{"name": "mauve felt", "FMAT": FMAT, "FLOAM": FLOAM, "FROCK": FROCK, "FMUD": FMUD, "FSHELF": FSHELF, "FROT": FROT},
			{"name": "plum and umber", "FMAT": Kit.hex("50303e 744858 8e5e6c a87a84 ceaaac"),
				"FLOAM": Kit.hex("38242c 52363e 6c4a50 886466 ac8c88"), "FROCK": Kit.hex("40323c 625058 867278 aa989a d0c2c0"),
				"FMUD": Kit.hex("5e4440 866658 aa8a72 c8aa8c e2ceae"), "FSHELF": Kit.hex("664858 886878 a88c98 c6b0b6 e6d8d8"),
				"FROT": Kit.hex("2c1e26 422e34 5a4244 745a56 9a7e6e")},
			{"name": "dusk violet", "FMAT": Kit.hex("38345a 545080 6c6a9c 8886b4 b4b4d0"),
				"FLOAM": Kit.hex("282640 3c3a58 52506e 6c6a86 9290a8"), "FROCK": Kit.hex("303448 4c526c 6e768e 969eb0 c0c8d2"),
				"FMUD": Kit.hex("56505c 7e7680 a29a9c c0b8b2 dcd6ca"), "FSHELF": Kit.hex("48506e 687294 8a96b4 aebacc d6e0e6"),
				"FROT": Kit.hex("1e2032 302f46 454358 5e5a6c 867e84")},
		],
		"water": [
			{"name": "still teal", "FPOOL": FPOOL},
			{"name": "wine", "FPOOL": Kit.hex("321c34 4e2a48 6c3c5a 8e5c74 ba8e9c e4c8cc")},
			{"name": "moss tea", "FPOOL": Kit.hex("2a2a20 40422c 585c3a 7c8052 aaac7c d8d8b4")},
		],
	}

# ==================================================================================================
# CRYSTAL: pale quartz sand, stands of violet, clear and sea-green spires in their own broken rubble,
# prism-column cliffs. The spires stand in slate chips and show cut faces: a thing one mines.
# ==================================================================================================

const CVIO := [Color("#2c2050"), Color("#493480"), Color("#6d52a6"), Color("#987dc8"), Color("#c5aee3"), Color("#eee3f8")]
const CROSE := [Color("#3b3654"), Color("#605c80"), Color("#9190ae"), Color("#bdbdd0"), Color("#dddde8"), Color("#f8f7fa")]
const CSEA := [Color("#1b3550"), Color("#285873"), Color("#3f8096"), Color("#6ba8b4"), Color("#a6d2d2"), Color("#e6f7f2")]
const CFROST := [Color("#4e6b86"), Color("#7d9cb1"), Color("#b1ccd5"), Color("#ebf7f7")]
const CSAND := [Color("#5f7f9c"), Color("#86adc4"), Color("#9fc6d8"), Color("#b5d8e4"), Color("#e4f4f7")]
const CSHARD := [Color("#3d4662"), Color("#5b6a84"), Color("#73849b"), Color("#8fa1b3"), Color("#bfced9")]
const CSMOKE := [Color("#352f3e"), Color("#554d5e"), Color("#787083"), Color("#a098a8"), Color("#d0c9d1")]
const CGRAV := [Color("#6d5d86"), Color("#9485a7"), Color("#b1a2c0"), Color("#cbbfd6"), Color("#ece5f1")]
const CPLATE := [Color("#57617e"), Color("#7e8aa4"), Color("#a0adc0"), Color("#c3ced9"), Color("#edf3f5")]
const CGEODE := [Color("#3a3562"), Color("#585288"), Color("#7871a8"), Color("#9b95c4"), Color("#d2cfe8")]
const CLAKE := [Color("#1d3b67"), Color("#275589"), Color("#3974a7"), Color("#5d9dc5"), Color("#8ec5dd"), Color("#d1eff5")]

static func _crystal_grounds() -> Dictionary:
	return {
		K_OPEN: ["crystal_sand", 6.0, 5.0, 4.0, CSAND[0]],
		K_FOREST: ["crystal_shards", 7.0, 5.0, 5.0, CSHARD[0]],
		K_ROCK: ["crystal_smoke", 3.0, 4.0, 3.0, CSMOKE[0]],
		K_SHORE: ["crystal_gravel", 2.0, 3.0, 2.0, CGRAV[0]],
		K_WATER: ["crystal_lake", 0.0, 0.0, 0.0, CLAKE[0]],
		K_HIGH: ["crystal_plates", 9.0, 5.0, 4.0, CPLATE[0]],
		K_SPARE: ["crystal_geode", 4.0, 3.0, 3.0, CGEODE[0]],
	}

static func _build_crystal(s, seed: int) -> void:
	s.add_ground("crystal_sand", _cr_sand(seed + 15001))
	s.add_ground("crystal_shards", _cr_shards(seed + 15002))
	s.add_ground("crystal_smoke", Kit.g_rock(seed + 15003, CSMOKE))
	s.add_ground("crystal_gravel", _cr_gravel(seed + 15004))
	s.add_ground("crystal_lake", Kit.g_water(seed + 15005, CLAKE))
	s.add_ground("crystal_plates", _cr_plates(seed + 15006))
	s.add_ground("crystal_geode", Kit.g_plates(seed + 15007, CGEODE, 9.0, 1.2, 1.4))
	s.add_ground("crystal_cliff", Kit.g_columns(seed + 15008, CSHARD))
	var w := "bio/crystal/"
	for v in 2:
		Kit.add(s, w + "tree_spire_low%d" % v, _cr_low(v, CVIO, seed + 15160 + v * 7))
		Kit.add(s, w + "tree_quartz%d" % v, _cr_quartz(v, seed + 15120 + v * 7))
		Kit.add(s, w + "tree_fan%d" % v, _cr_fan(v, seed + 15140 + v * 7))
	Kit.add(s, w + "tree_fan_low0", _cr_low(1, CSEA, seed + 15180))
	for v in 3:
		Kit.add(s, w + "tree_spire%d" % v, _cr_spire(v, seed + 15100 + v * 7))
	for v in 3:
		Kit.add(s, w + "boulder%d" % v, _cr_boulder(v, seed + 15200 + v * 7))
		Kit.add(s, w + "tuft%d" % v, _cr_tuft(v))
		Kit.add(s, w + "flower%d" % v, _cr_flower(v))
	for v in 2:
		Kit.add(s, w + "stump/%d" % v, _cr_stump(v, seed + 15240 + v * 7))
	Kit.add(s, w + "bush/berries", _cr_bush(seed + 15300, true))
	Kit.add(s, w + "bush/picked", _cr_bush(seed + 15300, false))

# --- Crystal grounds ---

## Quartz sand: one calm pale tone, low frost-cut facets (a lit stroke with a sharp bend over a soft shadow), a few
## chips that catch the light (never a grid of sparkles).
static func _cr_sand(seed: int) -> Image:
	var r := CSAND
	var im := Kit.soft(seed, [r[2], r[2], r[3]], [0.5, 0.78])
	for p: Vector2i in Kit.spread(seed + 5, 11.0):
		var h := Px.hash3(p.x, p.y, seed + 6)
		if h % 3 == 0:
			continue
		var a := 3 + h % 3
		var b := 2 + (h >> 2) % 3
		for i in a + b:
			var y := p.y + (-(i / 2) if i < a else -(a / 2) + (i - a) + 1)
			Kit.wput(im, p.x + i, y, r[3])
			Kit.wput(im, p.x + i, y + 1, r[1])
	for p: Vector2i in Kit.spread(seed + 7, 19.0):
		if Px.hash3(p.x, p.y, seed) % 2 == 0:                          # a chip: lit left, shaded right
			Kit.wput(im, p.x, p.y, r[4]); Kit.wput(im, p.x + 1, p.y, r[3]); Kit.wput(im, p.x, p.y - 1, r[4])
			Kit.wput(im, p.x + 1, p.y + 1, r[0]); Kit.wput(im, p.x, p.y + 1, r[1])
	return im

## High ground: bare quartz, calm, with cut faces lying flush in it: small lozenges, lit half and shaded half, and
## short cleavage strokes that all run one way.
static func _cr_plates(seed: int) -> Image:
	var r := CPLATE
	var im := Kit.soft(seed, [r[1], r[2], r[2], r[3]], [0.12, 0.5, 0.85], 5, 10)
	for p: Vector2i in Kit.spread(seed + 3, 10.5):
		var h := Px.hash3(p.x, p.y, seed)
		if h % 5 < 2:                                                    # a stroke, lit above, dark under
			for i in 4 + (h >> 4) % 5:
				Kit.wput(im, p.x + i, p.y - i / 2, r[3]); Kit.wput(im, p.x + i, p.y - i / 2 + 1, r[1])
			continue
		if h % 5 == 2:
			continue
		var a := 3 + (h >> 4) % 4
		var b := 2 + (h >> 7) % 2
		for y in range(-b, b + 1):
			var w := roundi(a * (1.0 - absf(y) / (b + 1.0)))
			for x in range(-w, w + 1):
				var t := 3 if x + y * 2 < 1 else 1
				if x == -w and y <= 0:
					t = 4
				elif x == w and y >= 0:
					t = 0 if y == b else 1
				Kit.wput(im, p.x + x, p.y + y, r[t])
	return im

## Slate chips under the stands: little chevrons, each with a lit edge and a dark foot.
static func _cr_shards(seed: int) -> Image:
	var r := CSHARD
	var im := Kit.soft(seed, [r[1], r[2], r[2], r[3]], [0.2, 0.52, 0.8], 4, 7)
	for p: Vector2i in Kit.spread(seed + 7, 8.0):
		var h := Px.hash3(p.x, p.y, seed)
		if h % 4 == 0:
			continue
		var n := 2 + h % 3
		for i in n:
			Kit.wput(im, p.x + i, p.y - i / 2, r[4] if i == 0 and h % 5 == 0 else r[3])
			Kit.wput(im, p.x + i, p.y - i / 2 + 1, r[1])
		Kit.wput(im, p.x + n - 1, p.y - (n - 1) / 2 + 2, r[0])
	return im

## Amethyst gravel: round pebbles in two sizes.
static func _cr_gravel(seed: int) -> Image:
	var r := CGRAV
	var im := Terrain._base(seed, [r[1], r[2], r[2], r[3]], [0.2, 0.5, 0.84], 12.0, 0.2)
	for p: Vector2i in Kit.spread(seed + 7, 7.0):
		var h := Px.hash3(p.x, p.y, seed)
		if h % 3 == 0:
			Kit.wput(im, p.x, p.y, r[4]); Kit.wput(im, p.x + 1, p.y, r[3]); Kit.wput(im, p.x, p.y + 1, r[1]); Kit.wput(im, p.x + 1, p.y + 1, r[0])
		elif h % 3 == 1:
			Kit.wput(im, p.x, p.y, r[3]); Kit.wput(im, p.x, p.y + 1, r[1])
	return im

# --- Crystal sprites ---

## The leading crystal: one broad violet spire, one or two low ones leaning off it. Calm faces: a whole wood is made of
## these, only the cut tips are light.
static func _cr_spire(v: int, sd: int) -> Dictionary:
	var c := Px.img(88, 96)
	var cx := 44.0
	var gy := 84.0
	match v:
		0:
			_cr_calm(c, cx - 7, gy - 2, 39.0, 6.5, -0.24, CVIO, sd + 1)
			_cr_calm(c, cx, gy, 64.0, 9.5, -0.03, CVIO, sd + 3)
			_cr_calm(c, cx + 9, gy + 1, 25.0, 5.5, 0.30, CVIO, sd + 5)
		1:
			_cr_calm(c, cx + 7, gy - 2, 45.0, 7.0, 0.17, CVIO, sd + 1)
			_cr_calm(c, cx - 3, gy, 57.0, 9.0, -0.12, CVIO, sd + 2)
		2:
			_cr_calm(c, cx - 8, gy - 1, 28.0, 6.0, -0.30, CVIO, sd + 1)
			_cr_calm(c, cx + 2, gy, 47.0, 10.0, 0.07, CVIO, sd + 2)
	Kit.dusk(c, int(gy) - 20, [CVIO])
	Kit.rubble(c, cx, gy + 2, [[-13.0, 0.0, 5.0, 3.8], [12.0, 1.0, 4.5, 3.4]], sd + 20, CSMOKE)
	return Kit.fin(c, Vector2i(44, 85), Kit.SWAY, 0, [15.0, 6.5, 3.0, 0.0])

static func _cr_calm(c: Image, x: float, y: float, ln: float, w: float, ang: float, ramp: Array, sd: int) -> void:
	Kit.prism(c, Vector2(x, y), ln, w, ang, ramp, sd, false, true)

## Knee high: broken stubs in their own shards, the crystal wood's open places.
static func _cr_low(v: int, ramp: Array, sd: int) -> Dictionary:
	var c := Px.img(60, 40)
	var s := 1.0 if v == 0 else -1.0
	_cr_calm(c, 30.0 - 6 * s, 30.0, 12.0, 4.5, -0.50 * s, ramp, sd + 1)
	_cr_calm(c, 30.0 + 7 * s, 30.0, 14.0, 4.5, 0.42 * s, ramp, sd + 2)
	_cr_calm(c, 30.0, 32.0, 17.0, 5.5, -0.08 * s, ramp, sd + 3)
	Kit.dusk(c, 24, [ramp])
	Kit.rubble(c, 30.0, 33.0, [[-12.0, 0.0, 4.5, 3.4], [11.0, 0.0, 5.0, 3.6]], sd + 20, CSMOKE)
	return Kit.fin(c, Vector2i(30, 32), Kit.SWAY, 0, [13.0, 5.5, 2.0, 0.0])

static func _cr_quartz(v: int, sd: int) -> Dictionary:
	var c := Px.img(88, 96)
	var cx := 44.0
	var gy := 84.0
	var s := 1.0 if v == 0 else -1.0
	Kit.prism(c, Vector2(cx - 9 * s, gy - 2), 34.0, 6.0, -0.22 * s, CROSE, sd + 1)
	Kit.prism(c, Vector2(cx + 1 * s, gy), 60.0 if v == 0 else 53.0, 11.0 if v == 0 else 12.5, 0.07 * s, CROSE, sd + 2)
	Kit.prism(c, Vector2(cx + 11 * s, gy + 1), 27.0, 5.5, 0.24 * s, CROSE, sd + 3)
	if v == 1:
		Kit.prism(c, Vector2(cx + 3, gy + 2), 19.0, 4.5, -0.12, CROSE, sd + 4)
	Kit.rubble(c, cx, gy + 2, [[-14.0, 0.0, 5.0, 4.0], [15.0, 1.0, 4.0, 3.0], [-5.0, 1.0, 5.0, 3.2]], sd + 20, CSMOKE)
	return Kit.fin(c, Vector2i(44, 85), Kit.SWAY, 0, [15.5, 6.5, 3.0, 0.0])

static func _cr_fan(v: int, sd: int) -> Dictionary:
	var c := Px.img(100, 92)
	var cx := 50.0
	var gy := 80.0
	var fan: Array = [[-0.52, 33.0, 5.5], [0.50, 37.0, 5.8], [-0.24, 48.0, 6.5], [0.12, 55.0, 7.5]] if v == 0 else \
		[[0.56, 31.0, 5.5], [-0.42, 42.0, 6.2], [0.26, 46.0, 6.5], [-0.08, 51.0, 7.5]]
	for i in fan.size():
		var f: Array = fan[i]
		_cr_calm(c, cx + sin(f[0]) * 9.0, gy - (0.0 if i == 3 else 2.0), f[1], f[2], f[0], CSEA, sd + i)
	Kit.dusk(c, int(gy) - 18, [CSEA])
	Kit.rubble(c, cx, gy + 2, [[-10.0, 0.0, 5.0, 3.8], [10.0, 0.0, 5.0, 3.6]], sd + 20, CSMOKE)
	return Kit.fin(c, Vector2i(50, 81), Kit.SWAY, 0, [15.0, 6.0, 3.0, 0.0])

## What is left of a felled one: the foot of the prism, snapped off on a slant, in its own splinters.
static func _cr_stump(v: int, sd: int) -> Dictionary:
	var c := Px.img(48, 44)
	var s := 1.0 if v == 0 else -1.0
	var cx := 23.5
	var gy := 32
	var L := Px.img(48, 44)
	for x in range(16, 32):
		var u := (x + 0.5 - cx - 0.5) / 8.0
		var up := 8.0 + 3.5 * u * s                               # the break climbs to one side
		var back := 4.0 * (1.0 - absf(u)) + 1.0                    # how deep the broken face reads
		var i := 3 if u < -0.35 else (2 if u < 0.4 else 1)
		for y in range(roundi(gy - up - back), gy + 1 - int(absf(u) > 0.8)):
			var face := y < roundi(gy - up)
			var rim := y == roundi(gy - up)
			L.set_pixel(x, y, CVIO[5] if rim and u < 0.3 else ((CVIO[4] if u * s < 0.2 else CVIO[3]) if face or rim else CVIO[i - int(y >= gy - 1)]))
	Kit.on(c, L, P.INK_SOFT)
	Kit.rubble(c, cx, 33.0, [[-9.0 * s, 0.0, 3.6, 2.8], [9.5 * s, 1.0, 3.0, 2.4]], sd + 1, CSMOKE)
	return Kit.fin(c, Vector2i(24, 32), 0, 0, [10.0, 4.2, 1.5, 0.5])

static func _cr_boulder(v: int, sd: int) -> Dictionary:
	var c := Px.img(60, 48)
	var gy := 38.0
	match v:
		0:
			Kit.rock(c, 28.0, gy, 12.0, 9.0, sd, CSMOKE)
			Kit.prism(c, Vector2(38, gy), 13.0, 3.0, 0.24, CVIO, sd + 1, false)
			Kit.prism(c, Vector2(34, gy + 1), 8.0, 2.4, -0.15, CVIO, sd + 2, false)
		1:
			Kit.rock(c, 29.0, gy, 9.0, 7.0, sd, CSMOKE)
		2:   # an open geode: dark rind, a violet hollow
			Kit.rock(c, 30.0, gy, 14.0, 11.0, sd, CSMOKE)
			Px.ellipse(c, 30.0, gy - 9.0, 9.0, 6.0, CSMOKE[0])
			Px.ellipse(c, 30.0, gy - 8.6, 7.6, 4.8, CVIO[0])
			for i in 7:
				var x := 24 + i * 2
				var y := int(gy) - 5 - int(2.4 * sin(PI * i / 6.0)) - i % 2
				Px.tint(c, x, y, CVIO[3]); Px.tint(c, x, y - 1, CVIO[4]); Px.tint(c, x, y + 1, CVIO[2]); Px.tint(c, x + 1, y, CVIO[1])
			Px.tint(c, 26, int(gy) - 9, CVIO[5]); Px.tint(c, 32, int(gy) - 10, CVIO[5])
	var rx: float = [12.0, 9.0, 14.0][v]
	return Kit.fin(c, Vector2i(30, int(gy)), 0, 0, [rx, rx * 0.4, 2.0, 0.0])

const CTUFTS := [
	["....h......", "....l...h..", ".h..lm..l..", ".l..lm.lm.h", ".lm.lmhlm.l", "h.lmlmllmlm", "lmlmlmlmmlm", ".mdmdmdmdm."],
	["..h....", "..l..h.", "h.lm.l.", "l.lmlm.", "lmlmlmd", ".mdmdm."],
	["...h....h..", ".h.l...hl..", ".lmlm.hlm.h", "..lmlmlm.hl", "h..lmlmmhlm", "lhmlmlmmlm.", ".mmdmdmdm.."],
]

## Hoarfrost needles: a tuft that never bends far.
static func _cr_tuft(v: int) -> Dictionary:
	return Kit.stamp(CTUFTS[v], {"h": CFROST[3], "l": CFROST[2], "m": CFROST[1], "d": CFROST[0]}, Kit.SWAY)

## Flat on the ground: a rosette of petals of stone, loose violet chips, a frost star.
static func _cr_flower(v: int) -> Dictionary:
	var c := Px.img(26, 22)
	match v:
		0:
			var p := {"h": CROSE[5], "l": CROSE[4], "m": CROSE[3], "d": CROSE[2], "k": CROSE[1]}
			Plants._stamp(c, 5, 5, ["...hl....", ".hlhlml..", "hlllhlmm.", ".hlkklmd.", "llmkkmmdd", ".lmmdmmd.", "...mdd..."], p)
		1:
			var p := {"h": CVIO[4], "l": CVIO[3], "m": CVIO[2], "d": CVIO[1]}
			Plants._stamp(c, 5, 8, ["..h.", ".hl.", "hlmd", ".md."], p)
			Plants._stamp(c, 12, 5, [".h.", "hlm", "lmd", ".d."], p)
			Plants._stamp(c, 15, 12, ["hl.", "lmd"], p)
		2:
			var p := {"h": CSEA[4], "l": CSEA[3], "m": CSEA[2]}
			Plants._stamp(c, 5, 5, ["....h....", ".h..l..h.", "..l.l.m..", "...hlm...", "hllhhlmmm", "...lmm...", "..l.m.m..", ".l..m..m.", "....m...."], p)
	return Kit.fin(c, Vector2i(11, 12), 0)

## Food: a frost thorn bush with red berries among its needles.
static func _cr_bush(sd: int, ripe: bool) -> Dictionary:
	var c := Px.img(52, 42)
	var gy := 32
	var cx := 26.0
	for row in 3:
		var L := Px.img(52, 42)
		var n := 9 - row * 2
		for i in n:
			var a := lerpf(-1.25, 1.25, float(i) / (n - 1)) + (Px.rand01(sd, i, row) - 0.5) * 0.12
			var ln := (17.0 - row * 4.0) * (0.86 + 0.22 * Px.rand01(sd, i, row + 9)) * (1.0 - 0.12 * absf(a))
			var f := Vector2(cx + a * 5.0, gy - 1)
			Kit.limb(L, f, f + Vector2(sin(a), -cos(a) * 0.9) * ln, 2.4, 0.6, 0.0, CFROST)
		Kit.on(c, L, CFROST[0])
	if ripe:
		for q in [[-8, -11], [-2, -14], [5, -12], [9, -7], [-11, -5], [0, -7], [-5, -4], [5, -4]]:
			Kit.berry(c, int(cx) + q[0], gy + q[1])
	return Kit.fin(c, Vector2i(int(cx), gy), 0, 0, [13.0, 5.0, 2.0, 0.0])

static func _crystal_panel() -> Dictionary:
	var gr := _crystal_grounds()
	var w := "bio/crystal/"
	return Kit.panel("crystal", "Crystal", "strange planet", {".": gr[K_OPEN], "f": gr[K_FOREST], "r": gr[K_ROCK],
			"s": gr[K_SHORE], "~": gr[K_WATER], "^": gr[K_HIGH], "i": gr[K_WATER], "b": gr[K_SPARE]},
		{"tree": [w + "tree_spire0", w + "tree_spire1", w + "tree_spire2", w + "tree_spire_low0", w + "tree_spire_low1",
			w + "tree_fan0", w + "tree_fan1", w + "tree_fan_low0", w + "tree_quartz0", w + "tree_quartz1"], "boulder": [w + "boulder0", w + "boulder1", w + "boulder2"],
			"tuft": [w + "tuft0", w + "tuft1", w + "tuft2"], "flower": [w + "flower0", w + "flower1", w + "flower2"],
			"bush": [w + "bush/berries"]},
		{"cliff": "crystal_cliff", "nomirror": ["cliff", "farmland", "crystal_cliff"], "cliff_top": CPLATE[4],
			"shallow": CLAKE[3], "foam": CLAKE[5]}, 15500)

static func _crystal_ramps() -> Dictionary:
	return {
		"fixed": [P.BERRY],
		"foliage": [
			{"name": "amethyst and sea glass", "CVIO": CVIO, "CROSE": CROSE, "CSEA": CSEA, "CFROST": CFROST},
			{"name": "citrine and garnet", "CVIO": Kit.hex("4a2418 80431e b06f2a d6a044 eecb7c fbf0cc"),
				"CROSE": Kit.hex("3c1426 681f38 983650 c2606c e2a09e f8dcd4"), "CSEA": Kit.hex("38323e 5a5466 867f92 b2abb8 d8d3da f8f4f4"),
				"CFROST": Kit.hex("6e6470 a0949c ccc2c4 f8f2ec")},
			{"name": "emerald and clear quartz", "CVIO": Kit.hex("123c3a 1c6250 328c68 62b488 a2d8b0 e4f8e4"),
				"CROSE": Kit.hex("36445e 566a88 8296b0 aec0d0 d6e2ea f8fcfc"), "CSEA": Kit.hex("26305c 3a4c8c 5874b8 86a2d6 b8cdec e8f1fb"),
				"CFROST": Kit.hex("486c70 789e9c accec6 e8f8f0")},
		],
		"ground": [
			{"name": "pale quartz", "CSAND": CSAND, "CSHARD": CSHARD, "CSMOKE": CSMOKE, "CGRAV": CGRAV, "CPLATE": CPLATE, "CGEODE": CGEODE},
			{"name": "rose quartz", "CSAND": Kit.hex("866f8a a896ac c0b0c0 d4c6d0 f0e8ec"),
				"CSHARD": Kit.hex("48405c 6a607e 867c98 a49ab0 cec6d6"), "CSMOKE": Kit.hex("402f38 624c56 866e78 ac969c d8c8c8"),
				"CGRAV": Kit.hex("80647a a88a9c c4a8b4 dcc6cc f4e8e8"), "CPLATE": Kit.hex("665a7a 8e80a0 b0a2bc cfc4d4 f2ecf2"),
				"CGEODE": Kit.hex("50305a 744a7c 966c9a b892b8 e2cce0")},
			{"name": "deep ice", "CSAND": Kit.hex("40628a 5f88ac 789fc0 95b9d2 d0e6ef"),
				"CSHARD": Kit.hex("26405e 3e5e7e 567a98 7498b2 aeccda"), "CSMOKE": Kit.hex("28344a 42526c 627590 8c9eb4 c4d2dc"),
				"CGRAV": Kit.hex("4c6a90 7090b4 90aecb b0cadc e0eff4"), "CPLATE": Kit.hex("3e5c84 6284a8 86a8c6 aecadc e6f4f8"),
				"CGEODE": Kit.hex("24406c 3a5e90 5880b0 80a6cc c4def0")},
		],
		"water": [
			{"name": "clear blue", "CLAKE": CLAKE},
			{"name": "violet deep", "CLAKE": Kit.hex("2c2460 423a86 625aac 8a84cc b6b2e4 e6e4f8")},
			{"name": "mint", "CLAKE": Kit.hex("14484e 1f686a 338a86 5cb0a4 96d2c2 d8f4e8")},
		],
	}
