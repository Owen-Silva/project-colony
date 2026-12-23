extends RefCounted
## Strange biomes, fifth part: FLOATSTONE (20) and GEYSER (24). BIOMES_CONTRACT.md section 8 interface (grounds, variants,
## build_variant, build, panels), discovered by game/art/biome_bake.gd by its file name.
## FLOATSTONE is ground that forgot to fall: pieces of turf and rock hang over the holes they were torn from, a tree on
## each, roots trailing. GEYSER is hot water building in stone: basins that spill into basins, chimneys that steam.
## Size classes are the home trees' (plants.gd: 33 to 48 px wide, 62 to 75 px tall). Every hanging thing has its foot
## (the hole) on the ground, so it sorts, falls and hides a colonist like a home tree.
## Colours: each belongs to one ramp of one channel (or "fixed"), so a palette pick recolours exactly.

const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")
const Plants = preload("res://game/art/recipes/plants.gd")
const Terrain = preload("res://game/art/recipes/terrain.gd")
const Kit = preload("res://game/art/recipes/strange_kit.gd")
const ArtSet = preload("res://game/art/art_set.gd")

const BIOMES := ["floatstone", "geyser"]
const CHANNELS := ["foliage", "ground", "water"]
const IDS := {20: "floatstone", 24: "geyser"}
enum { K_OPEN, K_FOREST, K_ROCK, K_SHORE, K_WATER, K_HIGH, K_ICE, K_SPARE }

static func key(b: int) -> String:
	return IDS.get(b, "")

static func grounds(b: int) -> Dictionary:
	match key(b):
		"floatstone":
			return _float_grounds()
		"geyser":
			return _geyser_grounds()
	return {}

static func ramps(biome: String) -> Dictionary:
	match biome:
		"floatstone":
			return _float_ramps()
		"geyser":
			return _geyser_ramps()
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
		"floatstone":
			_build_float(s, seed)
		"geyser":
			_build_geyser(s, seed)

static func panels() -> Array:
	return [_float_panel(), _geyser_panel()]

# ==================================================================================================
# FLOATSTONE: pieces of the ground hang in the air over their own holes, a tree on top, roots trailing.
# ==================================================================================================

const FLICHEN := [Color("#5c6a80"), Color("#788a9c"), Color("#8396a0"), Color("#91a6a2"), Color("#bacab8")]
const FSCAR := [Color("#30324a"), Color("#4a4f68"), Color("#555a74"), Color("#61667f"), Color("#8a8fa6")]
const FROCK := [Color("#40364a"), Color("#5e5066"), Color("#6a5b72"), Color("#78687e"), Color("#a698a6")]
const FSHORE := [Color("#a09a9c"), Color("#c6beb8"), Color("#d0c9c0"), Color("#dcd5ca"), Color("#f2ede2")]
const FPOOL := [Color("#0c3444"), Color("#124c5e"), Color("#1c6674"), Color("#3c888e"), Color("#86c0bc"), Color("#dcf2e8")]
const FHIGH := [Color("#4c6a54"), Color("#6c8e6c"), Color("#789a76"), Color("#86a684"), Color("#b4caa6")]
const FASH := [Color("#38363e"), Color("#56545c"), Color("#636068"), Color("#716e75"), Color("#9c989c")]
const FSTONE := [Color("#38365a"), Color("#5e5f86"), Color("#868aac"), Color("#a9aec6"), Color("#d6dbe6")]
const FTURF := [Color("#22463c"), Color("#3a6c46"), Color("#649650"), Color("#a0c25e"), Color("#dcea9c")]
const FGRASS := [Color("#2c5450"), Color("#467a66"), Color("#76a67c"), Color("#b6d09a")]
const FSTAR := [Color("#8a5a2c"), Color("#dca044"), Color("#f8dc82"), Color("#fffbe0")]
const FEARTH := [Color("#2a2028"), Color("#46363a"), Color("#684e48"), Color("#8e705e"), Color("#ba9c80")]

static func _float_grounds() -> Dictionary:
	return {
		K_OPEN: ["floatstone_lichen", 6.0, 5.0, 4.0, FLICHEN[0]],
		K_FOREST: ["floatstone_scar", 7.0, 5.0, 5.0, FSCAR[0]],
		K_ROCK: ["floatstone_rock", 3.0, 4.0, 3.0, FROCK[0]],
		K_SHORE: ["floatstone_shore", 2.0, 3.0, 2.0, FSHORE[0]],
		K_WATER: ["floatstone_pool", 0.0, 0.0, 0.0, FPOOL[0]],
		K_HIGH: ["floatstone_turf", 9.0, 5.0, 4.0, FHIGH[0]],
		K_SPARE: ["floatstone_ash", 4.0, 3.0, 3.0, FASH[0]],
	}

static func _build_float(s, seed: int) -> void:
	s.add_ground("floatstone_lichen", _fl_lichen(seed + 20001, FLICHEN, 15.0))
	s.add_ground("floatstone_scar", _fl_scar(seed + 20002))
	s.add_ground("floatstone_rock", Kit.g_rock(seed + 20003, FROCK))
	s.add_ground("floatstone_shore", Kit.g_sand(seed + 20004, FSHORE, 0.4, 0.5))
	s.add_ground("floatstone_pool", Kit.g_water(seed + 20005, FPOOL, 0.3))
	s.add_ground("floatstone_turf", _fl_lichen(seed + 20006, FHIGH, 13.0))
	s.add_ground("floatstone_ash", Kit.g_sand(seed + 20007, FASH, 0.3, 0.7))
	s.add_ground("floatstone_cliff", Kit.g_cliff(seed + 20008, FSTONE, 7, 11))
	var w := "bio/floatstone/"
	for v in 3:
		Kit.add(s, w + "tree_isle%d" % v, _fl_isle(v, seed + 20100 + v * 7))
		Kit.add(s, w + "tree_stack%d" % v, _fl_stack(v, seed + 20130 + v * 7))
	for v in 2:
		Kit.add(s, w + "tree_isle_low%d" % v, _fl_isle_low(v, seed + 20150 + v * 7))
		Kit.add(s, w + "tree_fall%d" % v, _fl_fall(v, seed + 20160 + v * 7))
		Kit.add(s, w + "stump%d" % v, _fl_stump(v, seed + 20170 + v * 7))
	Kit.add(s, w + "tree_stack_low0", _fl_stack(3, seed + 20180))
	for v in 3:
		Kit.add(s, w + "boulder%d" % v, _fl_boulder(v, seed + 20200 + v * 7))
		Kit.add(s, w + "tuft%d" % v, Kit.stamp(FTUFTS[v], {"h": FGRASS[3], "l": FGRASS[2], "m": FGRASS[1], "d": FGRASS[0]}, Kit.SWAY))
		Kit.add(s, w + "flower%d" % v, _fl_flower(v))
	Kit.add(s, w + "bush/berries", _fl_bush(seed + 20300, true))
	Kit.add(s, w + "bush/picked", _fl_bush(seed + 20300, false))

# --- Floatstone grounds ---

## Short lichen: calm drifts, small tufts of it standing a tone lighter over their own shade.
static func _fl_lichen(seed: int, r: Array, gap: float) -> Image:
	var im := Kit.soft(seed, [r[1], r[2], r[2], r[3]], [0.12, 0.5, 0.88], 4, 8)
	for p: Vector2i in Kit.spread(seed + 5, gap):
		var h := Px.hash3(p.x, p.y, seed)
		var rows: Array = [[".33.", "3223", ".11."], [".3.3", "3.32", ".1.1"], ["33", "11"], [".4.", "343", ".1."]][h % 4]
		for y in rows.size():
			var row: String = rows[y]
			for x in row.length():
				if row[x] != ".":
					Kit.wput(im, p.x + x, p.y + y, r[int(row[x])])
	return im

## Ground that has lost pieces: shallow scoops with a dark far wall and a lit near lip, loose grit.
static func _fl_scar(seed: int) -> Image:
	var r := FSCAR
	var im := Kit.soft(seed, [r[1], r[2], r[2], r[3]], [0.22, 0.52, 0.82], 4, 7)
	for p: Vector2i in Kit.spread(seed + 3, 12.0):
		var h := Px.hash3(p.x, p.y, seed)
		if h % 3 == 0:
			var n := 4 + (h >> 3) % 3
			for i in n:
				Kit.wput(im, p.x + i, p.y, r[0])
				Kit.wput(im, p.x + i, p.y + 1, r[1])
				if i > 0 and i < n - 1:
					Kit.wput(im, p.x + i, p.y + 2, r[3])
		else:
			Kit.wput(im, p.x, p.y, r[4] if h % 3 == 1 else r[3]); Kit.wput(im, p.x + 1, p.y, r[3]); Kit.wput(im, p.x, p.y + 1, r[0]); Kit.wput(im, p.x + 1, p.y + 1, r[1])
	return im

# --- Floatstone sprites ---

## The hole a piece was torn from: a dark bowl, its near lip in the light, crumbs around it.
static func _fl_hole(c: Image, x: float, gy: float, hw: float, sd: int) -> void:
	var L := Px.img(c.get_width(), c.get_height())
	Px.ellipse(L, x, gy - 2.5, hw + 1.5, 4.6, FEARTH[2])
	Px.ellipse(L, x, gy - 3.0, hw, 3.6, FEARTH[1])
	Px.ellipse(L, x - 0.5, gy - 2.6, hw - 1.5, 2.6, FEARTH[0])
	for i in range(floori(x - hw), ceili(x + hw)):
		if Px.hash3(i / 2, 1, sd) % 3 == 0:
			Px.tint(L, i, int(gy + 1.0 - absf(i - x) * 0.12), FEARTH[3])
	c.blend_rect(L, Rect2i(0, 0, L.get_width(), L.get_height()), Vector2i.ZERO)
	for q in 4:
		var px := int(x + (Px.rand01(q, 2, sd) * 2.0 - 1.0) * (hw + 4.0))
		var py := int(gy + 1.0 + Px.rand01(q, 3, sd) * 2.0)
		Px.put(c, px, py, FSTONE[3]); Px.put(c, px + 1, py, FSTONE[2]); Px.put(c, px, py + 1, FSTONE[1]); Px.put(c, px + 1, py + 1, FSTONE[1])

## A root trailing from a torn underside, one px wide, dying out in a hair.
static func _fl_root(c: Image, x: float, y: float, n: int, sd: int) -> void:
	var px := x
	for i in n:
		Px.put(c, int(px), int(y) + i, FEARTH[3] if i < n * 0.4 else FEARTH[2])
		if i < n * 0.35:
			Px.put(c, int(px) + 1, int(y) + i, FEARTH[1])
		px += (Px.rand01(sd, i / 2, 7) - 0.5) * 1.5

## A torn-off piece: a flat top hw wide at height y, broken rock below that tapers to points, `h` px deep. The upper
## third is brown soil, the rest stone. Turf hangs over the edge.
static func _fl_chunk(c: Image, x: float, y: float, hw: float, h: float, sd: int, lean: float = 0.0) -> void:
	var L := Px.img(c.get_width(), c.get_height())
	for px in range(floori(x - hw), ceili(x + hw)):
		var u := (px + 0.5 - x) / hw
		var slab := int(floorf((px - x + 42.0) / 7.0))                       # broad shards, 7 px wide, each its own length and tone
		var ln := h * (1.0 - pow(absf(u - lean * 0.3), 1.5) * 0.82) * (0.72 + 0.34 * Px.rand01(slab, 1, sd))
		var within := posmod(int(floorf(px - x + 42.0)), 7)
		ln -= absf(within - 2.6) * 1.2
		var tone := 2.85 - u * 1.2 + (Px.rand01(slab, 2, sd) - 0.5) * 0.9
		for py in range(int(y), int(y + maxf(ln, 3.0))):
			var f := (py - y) / h
			var t := tone - f * 1.9
			if within == 0:
				t += 0.8
			elif within > 4:
				t -= 0.8
			var soil := py - y < h * 0.24 + float(Px.hash3(px / 2, 5, sd) % 3)
			Px.put(L, px, py, FEARTH[clampi(roundi(t - 0.4), 1, 3)] if soil else FSTONE[clampi(roundi(t), 1, 4)])
	Kit.on(c, L, P.INK_SOFT)
	var T := Px.img(c.get_width(), c.get_height())
	var ry := maxf(hw * 0.24, 2.2)
	for px in range(floori(x - hw - 1.5), ceili(x + hw + 1.5)):
		var u := (px + 0.5 - x) / (hw + 1.5)
		if absf(u) > 1.0:
			continue
		var arc := sqrt(1.0 - u * u) * ry
		var hang := 1 + Px.hash3(px / 2, 6, sd) % 4
		for py in range(floori(y - arc), ceili(y + arc * 0.7) + hang):
			var t := 3
			if py > y + arc * 0.7 - 1.0:                                      # the ragged edge that hangs over
				t = 2 if u < 0.2 else 1
			elif (Px.noise(px, py * 1.8, sd + 3, 4.0) > 0.62):
				t = 4 if u < 0.3 else 2
			elif u > 0.55:
				t = 2
			Px.put(T, px, py, FTURF[t])
	Kit.on(c, T, FTURF[0])

## A leafy crown: leaf clumps of uneven size heaped up, each a small lit ball, the whole lit from the upper left.
static func _fl_crown(c: Image, x: float, y: float, rx: float, ry: float, sd: int) -> void:
	var L := Px.img(c.get_width(), c.get_height())
	var pts: Array = []
	var ny := maxi(roundi(ry / 2.4), 2)
	for j in ny:
		var nx := maxi(roundi(rx / 3.0 * (0.7 if j == 0 else 1.0)), 2)
		for i in nx:
			var u := (i + 0.5 + 0.5 * (j % 2) + (Px.rand01(i, j, sd) - 0.5) * 0.7) / nx * 2.0 - 1.0
			pts.append(Vector2(x + u * rx * 0.9, y + ((j + 0.5 + (Px.rand01(i, j, sd + 1) - 0.5) * 0.6) / ny * 2.0 - 1.0) * ry * 0.85))
	for py in range(floori(y - ry) - 2, ceili(y + ry) + 2):
		for px in range(floori(x - rx) - 2, ceili(x + rx) + 2):
			var q := Vector2(px + 0.5, py + 0.5)
			var ux := (q.x - x) / rx
			var uy := (q.y - y) / ry
			if sqrt(ux * ux + uy * uy) > 1.0 - 0.13 * absf(sin(atan2(uy, ux) * 3.5 + sd)):
				continue
			var best := Vector2.ZERO
			var bd := 1e9
			for p: Vector2 in pts:
				var d := q.distance_squared_to(p)
				if d < bd:
					bd = d
					best = q - p
			var t := 2.2 - ux * 0.8 - uy * 1.15 - best.x * 0.13 - best.y * 0.3
			Px.put(L, px, py, FTURF[clampi(roundi(t), 0, 4)])
	Kit.on(c, L, P.INK_SOFT)

## A small stone in the air: lit top, dark belly.
static func _fl_pebble(c: Image, x: int, y: int, big: bool) -> void:
	var rows: Array = [".34..", "34321", ".2211", "..11."] if big else [".43", "321", ".1."]
	Plants._stamp(c, x, y, rows, {"4": FSTONE[4], "3": FSTONE[3], "2": FSTONE[2], "1": FSTONE[1]})

## Lead kind: a piece of ground high in the air with its small tree still on it. The rock is the big shape, the tree the
## small one: in a full wood only the upper half of a sprite shows, and that half must hold turf AND rock.
static func _fl_isle(v: int, sd: int) -> Dictionary:
	var c := Px.img(96, 104)
	var gy := 90.0
	var x := 48.0
	var top: float = gy - [43.0, 36.0, 48.0][v]                           # where the turf is
	var hw: float = [15.0, 17.0, 13.0][v]
	var deep: float = [35.0, 29.0, 39.0][v]
	_fl_hole(c, x, gy, hw * 0.6, sd)
	for q in [[[-6, 11]], [[7, 9]], [[-4, 13]]][v]:
		_fl_root(c, x + q[0], top + deep * 0.62, int(q[1]), sd + int(q[0]))
	var B := Px.img(96, 104)
	match v:
		0:
			Kit.bend(B, Vector2(x - 2, top + 1), Vector2(x - 1, top - 6), Vector2(x - 4, top - 11), 2.2, 1.3, FEARTH)
		1:
			Kit.bend(B, Vector2(x + 5, top + 1), Vector2(x + 4, top - 6), Vector2(x + 6, top - 12), 2.2, 1.3, FEARTH)
		2:
			Kit.bend(B, Vector2(x, top + 1), Vector2(x - 2, top - 7), Vector2(x + 1, top - 12), 2.0, 1.2, FEARTH)
	_fl_chunk(c, x, top, hw, deep, sd + 1, [0.2, -0.2, 0.1][v])
	Kit.on(c, B, P.INK_SOFT)
	match v:
		0:
			_fl_crown(c, x - 4, top - 13, 10.5, 7.0, sd + 3)
		1:
			_fl_crown(c, x + 6, top - 14, 11.5, 7.5, sd + 3)
			_fl_crown(c, x - 9, top - 3, 5.0, 3.6, sd + 2)
		2:
			_fl_crown(c, x + 1, top - 13, 9.5, 6.5, sd + 3)
	_fl_pebble(c, int(x) + [15, -21, 13][v], int(top) + [21, 17, 26][v], v != 2)
	return Kit.fin(c, Vector2i(48, 91), Kit.SWAY, 0, [14.0, 5.0, 2.0, 0.5])

## Knee high: a sod with one sprout, just off the ground.
static func _fl_isle_low(v: int, sd: int) -> Dictionary:
	var c := Px.img(64, 50)
	var s := 1.0 if v == 0 else -1.0
	var gy := 40.0
	_fl_hole(c, 32.0, gy, 7.0, sd)
	_fl_root(c, 32 - 4 * s, gy - 9, 5, sd)
	var B := Px.img(64, 50)
	Kit.bend(B, Vector2(32, gy - 13), Vector2(32 + 2 * s, gy - 16), Vector2(32 - 1 * s, gy - 18), 1.4, 1.0, FEARTH)
	_fl_chunk(c, 32.0, gy - 13, 9.5, 9.0, sd + 1)
	Kit.on(c, B, P.INK_SOFT)
	_fl_crown(c, 32 - 1 * s, gy - 18, 6.5, 4.2, sd + 2)
	_fl_pebble(c, 32 + int(10 * s), int(gy) - 9, false)
	return Kit.fin(c, Vector2i(32, 41), Kit.SWAY, 0, [10.0, 4.5, 1.5, 0.5])

## A stone that hangs in the air: thickest a third of the way down, running out to a point below. Three plain faces, the
## left one in the light; `moss` px of turf lie on its shoulders. (x, y) = its top.
static func _fl_shard(c: Image, x: float, y: float, hw: float, h: float, sd: int, lean: float, moss: int) -> void:
	var L := Px.img(c.get_width(), c.get_height())
	var skin := PackedInt32Array()
	skin.resize(c.get_width())
	skin.fill(-1)
	for py in range(int(y), int(y + h)):
		var f := (py - y + 0.5) / h
		var w := hw * (0.42 + 0.58 * sin(minf(f / 0.32, 1.0) * PI * 0.5)) if f < 0.32 else hw * pow(1.0 - (f - 0.32) / 0.68, 0.72)
		w += (Px.rand01(py / 5, 1, sd) - 0.5) * 2.0
		var xc := x + lean * f * hw + (Px.rand01(py / 7, 2, sd) - 0.5) * 1.4
		for px in range(floori(xc - w), ceili(xc + w)):
			var u := (px + 0.5 - xc) / maxf(w, 1.0)
			var e1 := -0.3 + (Px.rand01(py / 9, 3, sd) - 0.5) * 0.34                  # the two edges between the faces
			var e2 := 0.42 + (Px.rand01(py / 8, 4, sd) - 0.5) * 0.3
			var t := 3 if u < e1 else (2 if u < e2 else 1)
			if f < 0.2 and u < e2:
				t += 1                                                          # the top looks at the light
			if f > 0.72:
				t -= 1
			if absf(u - e1) < 0.09 and f > 0.2 and f < 0.72:
				t = 4 if f < 0.45 else 3
			Px.put(L, px, py, FSTONE[clampi(t, 1, 4)])
			if Px.inside(c, px, py) and skin[px] < 0:
				skin[px] = py
	for px in skin.size():
		if skin[px] < 0 or skin[px] > y + h * 0.26:
			continue
		var n := moss + Px.hash3(px / 2, 5, sd) % 3
		for k in n:
			Px.tint(L, px, skin[px] + k, FTURF[(4 if k == 0 else 3) if px < x + 1 else 2] if k < n - 1 else FTURF[1])
	Kit.on(c, L, P.INK_SOFT)

## Second kind: bare stones that hang over their holes, a big one and a small one that keeps it company. 3 is the
## knee-high one.
static func _fl_stack(v: int, sd: int) -> Dictionary:
	var c := Px.img(80, 96)
	var gy := 82.0
	_fl_hole(c, 40.0, gy, [8.5, 9.0, 8.0, 6.0][v], sd)
	match v:
		0:
			_fl_shard(c, 38.0, gy - 58, 12.5, 48.0, sd, 0.12, 3)
			_fl_shard(c, 53.0, gy - 29, 4.5, 15.0, sd + 9, -0.1, 0)
		1:
			_fl_shard(c, 47.0, gy - 62, 9.5, 38.0, sd, -0.15, 2)
			_fl_shard(c, 32.0, gy - 43, 9.0, 33.0, sd + 9, 0.15, 2)
		2:
			_fl_shard(c, 42.0, gy - 50, 14.0, 41.0, sd, -0.15, 3)
			_fl_shard(c, 27.0, gy - 58, 4.5, 14.0, sd + 9, 0.1, 0)
		3:
			_fl_shard(c, 40.0, gy - 25, 8.0, 18.0, sd, 0.1, 2)
	return Kit.fin(c, Vector2i(40, 83), Kit.SWAY, 0, [13.0 if v < 3 else 9.0, 5.0, 2.0, 0.5])

## The rare one: a great piece with a spring on top, its water falling off the edge and blowing away before the ground.
static func _fl_fall(v: int, sd: int) -> Dictionary:
	var c := Px.img(100, 108)
	var gy := 94.0
	var s := 1.0 if v == 0 else -1.0
	var x := 50.0
	var top := gy - 48.0
	_fl_hole(c, x, gy, 13.0, sd)
	_fl_root(c, x - 8 * s, top + 20, 12, sd)
	_fl_root(c, x + 2 * s, top + 26, 13, sd + 3)
	_fl_chunk(c, x, top, 18.0, 38.0, sd + 1, 0.15 * s)
	_fl_crown(c, x - 9 * s, top - 5, 7.5, 5.0, sd + 2)
	_fl_crown(c, x - 4 * s, top - 9, 8.0, 6.0, sd + 4)
	var wx := int(x + 11 * s)
	for k in 7:                                                            # the pond it comes from
		Px.tint(c, wx - 4 + k, int(top) - 1, FPOOL[3]); Px.tint(c, wx - 3 + k, int(top), FPOOL[4] if k % 3 else FPOOL[3])
	for y in range(int(top) + 1, int(gy) - 7):
		var f := (y - top) / 42.0
		var out := int(f * f * 3.0 * s)
		for k in 5:
			if f > 0.55 and Px.hash3(k, y / 3, sd) % 10 < int((f - 0.55) * 22.0):   # it comes apart into drops
				continue
			Px.put(c, wx - 2 + k + out, y, [FPOOL[3], FPOOL[4], FPOOL[5], FPOOL[4], FPOOL[3]][k] if Px.hash3(k, y / 4, sd + 1) % 4 else FPOOL[4])
	_fl_pebble(c, int(x - 22 * s), int(top) + 15, true)
	_fl_pebble(c, int(x - 16 * s), int(top) + 28, false)
	return Kit.fin(c, Vector2i(50, 95), Kit.SWAY, 0, [16.0, 5.5, 2.0, 0.5])

## What is left: the hole, a torn root, a stone that lies still again.
static func _fl_stump(v: int, sd: int) -> Dictionary:
	var c := Px.img(48, 34)
	_fl_hole(c, 24.0, 24.0, 8.0 if v == 0 else 7.0, sd)
	for q in [[-4, 5], [2, 7]] if v == 0 else [[3, 5]]:
		for i in int(q[1]):
			Px.put(c, 24 + int(q[0]) + i / 3, 22 - i, FEARTH[3] if i > 2 else FEARTH[2]); Px.put(c, 25 + int(q[0]) + i / 3, 22 - i, FEARTH[1])
	Kit.rock(c, 32.0 if v == 0 else 16.0, 26.0, 4.0, 2.8, sd + 1, FSTONE, P.INK_SOFT)
	return Kit.fin(c, Vector2i(24, 26), 0, 0, [9.0, 4.0, 1.0, 0.0])

static func _fl_boulder(v: int, sd: int) -> Dictionary:
	var c := Px.img(64, 56)
	var gy := 44.0
	match v:
		0:                                                   # half awake: it hangs a hand above the ground
			_fl_hole(c, 32.0, gy, 8.0, sd)
			_fl_chunk(c, 32.0, gy - 17, 11.0, 13.0, sd)
		1:
			Kit.rock(c, 32.0, gy, 13.0, 9.0, sd, FSTONE, P.INK_SOFT)
			_fl_pebble(c, 41, int(gy) - 22, true)
		2:
			Kit.rock(c, 27.0, gy - 1, 9.0, 7.5, sd, FSTONE, P.INK_SOFT)
			Kit.rock(c, 38.0, gy, 7.0, 5.0, sd + 1, FSTONE, P.INK_SOFT)
			_fl_pebble(c, 34, int(gy) - 18, false)
	return Kit.fin(c, Vector2i(32, 45 if v == 0 else 44), 0, 0, [12.0, 4.8, 2.0, 0.0])

const FTUFTS := [
	["..h...h...", "...l.hl...", "h.l.hl..h.", ".ll.ml.lh.", ".mlmlmml..", "..mdmdm..."],
	["....h..", ".h.hl.h", "..llml.", "h.mlml.", ".lmdmm.", "..ddd.."],
	["h..h....", ".l.lh.h.", ".ll.ml.h", "..mlmml.", ".mdmlm..", "..ddmd.."],
]

## Flat: star flowers on the lichen, one of them with its petals adrift.
static func _fl_flower(v: int) -> Dictionary:
	var c := Px.img(26, 24)
	var g := {"o": FSTAR[1], "y": FSTAR[2], "w": FSTAR[3], "b": FSTAR[0], "l": FGRASS[2], "m": FGRASS[1], "d": FGRASS[0]}
	match v:
		0:
			Plants._stamp(c, 5, 4, ["..w......", ".wyw...w.", "..w...wyw", ".lm..l.w.", "..ml.ml..", "...dmd..."], g)
		1:
			Plants._stamp(c, 5, 5, [".w..w....", "wow..w.w.", ".wl...wyw", "..m.l..w.", ".ldmml...", "..dmd...."], g)
		2:
			Plants._stamp(c, 6, 2, ["....w..", ".w.....", "......w", "...w...", "..wyw.l", "l..w.m.", ".m.m.d.", "..dmd.."], g)
	return Kit.fin(c, Vector2i(11, c.get_used_rect().end.y), 0)

## Food: a low round bush.
static func _fl_bush(sd: int, ripe: bool) -> Dictionary:
	var c := Px.img(52, 44)
	_fl_crown(c, 18.0, 25.0, 9.0, 6.5, sd)
	_fl_crown(c, 34.0, 24.0, 9.0, 7.0, sd + 3)
	_fl_crown(c, 26.0, 25.0, 11.0, 8.5, sd + 6)
	if ripe:
		for q in [[-9, -10], [-2, -13], [6, -11], [11, -8], [-13, -5], [0, -7], [-5, -4], [6, -5], [12, -4]]:
			Kit.berry(c, 26 + q[0], 33 + q[1])
	return Kit.fin(c, Vector2i(26, 33), 0, 0, [13.0, 5.0, 2.0, 0.0])

static func _float_panel() -> Dictionary:
	var gr := _float_grounds()
	var w := "bio/floatstone/"
	return Kit.panel("floatstone", "Floatstone", "strange planet", {".": gr[K_OPEN], "f": gr[K_FOREST], "r": gr[K_ROCK],
			"s": gr[K_SHORE], "~": gr[K_WATER], "^": gr[K_HIGH], "i": gr[K_WATER], "b": gr[K_SPARE]},
		{"tree": [w + "tree_isle0", w + "tree_isle1", w + "tree_isle2", w + "tree_isle_low0", w + "tree_isle_low1",
			w + "tree_stack0", w + "tree_stack1", w + "tree_stack2", w + "tree_stack_low0", w + "tree_fall0", w + "tree_fall1"],
			"boulder": [w + "boulder0", w + "boulder1", w + "boulder2"],
			"tuft": [w + "tuft0", w + "tuft1", w + "tuft2"], "flower": [w + "flower0", w + "flower1", w + "flower2"],
			"bush": [w + "bush/berries"]},
		{"cliff": "floatstone_cliff", "nomirror": ["cliff", "farmland", "floatstone_cliff"], "cliff_top": FHIGH[4],
			"shallow": FPOOL[4], "foam": FPOOL[5]}, 20500)

static func _float_ramps() -> Dictionary:
	return {
		"fixed": [P.BERRY, FEARTH],
		"foliage": [
			{"name": "spring turf", "FTURF": FTURF, "FGRASS": FGRASS, "FSTAR": FSTAR},
			{"name": "wine turf", "FTURF": Kit.hex("3c1e36 6c3050 a24c62 d4847e f6ccae"), "FGRASS": Kit.hex("4c3a54 765a70 a88a90 d8c0b4"),
				"FSTAR": Kit.hex("3a4a86 7a94cc c4dcf4 fcffff")},
			{"name": "silver turf", "FTURF": Kit.hex("1a3454 2c5876 4a7f98 88b6bc d2e8dc"), "FGRASS": Kit.hex("3c4a3a 5e7050 8e9e6a c6cc94"),
				"FSTAR": Kit.hex("7a2a5a c25a8a f0a4bc fff0f4")},
		],
		"ground": [
			{"name": "blue slate", "FLICHEN": FLICHEN, "FSCAR": FSCAR, "FROCK": FROCK, "FSHORE": FSHORE, "FHIGH": FHIGH, "FASH": FASH, "FSTONE": FSTONE},
			{"name": "warm slate", "FLICHEN": Kit.hex("7a6664 9c8884 a6928c b09d96 d0c0b6"), "FSCAR": Kit.hex("3a2c34 584850 64545a 706066 9c8c8c"),
				"FROCK": Kit.hex("30384a 4a5468 566074 636d80 98a0ac"), "FSHORE": Kit.hex("9c9078 c4b898 cec4a6 dad1b4 f0ead0"),
				"FHIGH": Kit.hex("5e6440 828a5a 8e9666 9ca474 c8cc9c"), "FASH": Kit.hex("30343c 4c525a 595f67 676d74 949aa0"),
				"FSTONE": Kit.hex("4a2e40 7c5664 a48688 c0aaa2 e4d6c6")},
			{"name": "sea slate", "FLICHEN": Kit.hex("4c7470 6c9690 76a09a 82aaa4 aaccc4"), "FSCAR": Kit.hex("243a40 3c565a 476266 546f72 80989a"),
				"FROCK": Kit.hex("4a4034 685c4c 746858 827666 aea28e"), "FSHORE": Kit.hex("a4948c cab8ac d4c4b8 e0d0c4 f4e8de"),
				"FHIGH": Kit.hex("6a6244 90865c 9c9268 aa9f78 d2c8a2"), "FASH": Kit.hex("363c36 545c54 616960 6f776e 9aa298"),
				"FSTONE": Kit.hex("24484e 467478 709a9a 98b9b4 cee2d8")},
		],
		"water": [
			{"name": "deep teal", "FPOOL": FPOOL},
			{"name": "ink blue", "FPOOL": Kit.hex("1a2456 24367a 34509a 5678b8 9cbae0 e6f0fc")},
			{"name": "jade", "FPOOL": Kit.hex("12402e 1c5a40 2a7652 4c966c 98c8a0 e6f6de")},
		],
	}

# ==================================================================================================
# GEYSER: hot springs build in stone. Basins spill into basins, chimneys steam, a ring of ochre round every pool.
# ==================================================================================================

const GSINTER := [Color("#4e7680"), Color("#7098a0"), Color("#7aa2aa"), Color("#86acb2"), Color("#b4ced0")]
const GWET := [Color("#2c4450"), Color("#40606a"), Color("#486a73"), Color("#52767d"), Color("#7c9ca0")]
const GROCK := [Color("#382e34"), Color("#584c50"), Color("#65585a"), Color("#736566"), Color("#a4968e")]
const GMAT := [Color("#80482c"), Color("#ac7040"), Color("#b87c48"), Color("#c48a54"), Color("#e2b680")]
const GPOOL := [Color("#0c3a68"), Color("#125c90"), Color("#1c7caa"), Color("#3caabc"), Color("#90dccc"), Color("#e8f8ee")]
const GTERR := [Color("#a08872"), Color("#cab89c"), Color("#d6c6aa"), Color("#e2d4ba"), Color("#f6ecd8")]
const GASH := [Color("#3e3c40"), Color("#5e5c5e"), Color("#6a6869"), Color("#787675"), Color("#a29f9a")]
const GWALL := [Color("#5a3a32"), Color("#94664a"), Color("#b68860"), Color("#d2ac84"), Color("#eed8b2")]
const GCRUST := [Color("#54342e"), Color("#906048"), Color("#bc8c62"), Color("#dab888"), Color("#f2e2c0")]
const GLEAF := [Color("#1a3438"), Color("#2a5250"), Color("#427266"), Color("#749e84"), Color("#cfe6da")]
const GGRASS := [Color("#5a4a22"), Color("#8c7e30"), Color("#beb04c"), Color("#e6de8a")]
const GBELL := [Color("#8a3a4e"), Color("#d86c64"), Color("#f8b090")]
const GDEAD := [Color("#34303a"), Color("#544e5a"), Color("#7e7682"), Color("#aca6ac"), Color("#dedad8")]
const GSTEAM := [Color("#a6c6cc"), Color("#d2e6e6"), Color("#f6fcfa")]

static func _geyser_grounds() -> Dictionary:
	return {
		K_OPEN: ["geyser_sinter", 6.0, 5.0, 4.0, GSINTER[0]],
		K_FOREST: ["geyser_wet", 7.0, 5.0, 5.0, GWET[0]],
		K_ROCK: ["geyser_rock", 3.0, 4.0, 3.0, GROCK[0]],
		K_SHORE: ["geyser_mat", 2.0, 3.0, 2.0, GMAT[0]],
		K_WATER: ["geyser_pool", 0.0, 0.0, 0.0, GPOOL[0]],
		K_HIGH: ["geyser_terrace", 9.0, 5.0, 4.0, GTERR[0]],
		K_SPARE: ["geyser_ash", 4.0, 3.0, 3.0, GASH[0]],
	}

static func _build_geyser(s, seed: int) -> void:
	s.add_ground("geyser_sinter", _ge_scales(seed + 24001, GSINTER, 13.0, 0.3))
	s.add_ground("geyser_wet", _ge_wet(seed + 24002))
	s.add_ground("geyser_rock", Kit.g_rock(seed + 24003, GROCK))
	s.add_ground("geyser_mat", _ge_mat(seed + 24004))
	s.add_ground("geyser_pool", Kit.g_water(seed + 24005, GPOOL, 0.25))
	s.add_ground("geyser_terrace", _ge_scales(seed + 24006, GTERR, 10.0, 0.6))
	s.add_ground("geyser_ash", Kit.g_sand(seed + 24007, GASH, 0.3, 0.7))
	s.add_ground("geyser_cliff", Kit.g_strata(seed + 24008, GWALL, [[13, 2], [9, 1], [15, 2], [10, 3], [17, 2]]))
	var w := "bio/geyser/"
	for v in 3:
		Kit.add(s, w + "tree_terrace%d" % v, _ge_terrace(v, seed + 24100 + v * 7))
		Kit.add(s, w + "tree_vent%d" % v, _ge_vent(v, seed + 24130 + v * 7))
	for v in 2:
		Kit.add(s, w + "tree_terrace_low%d" % v, _ge_terrace_low(v, seed + 24150 + v * 7))
		Kit.add(s, w + "tree_rime%d" % v, _ge_rime(v, seed + 24160 + v * 7))
		Kit.add(s, w + "stump%d" % v, _ge_stump(v, seed + 24170 + v * 7))
	Kit.add(s, w + "tree_vent_low0", _ge_vent(3, seed + 24180))
	for v in 3:
		Kit.add(s, w + "boulder%d" % v, _ge_boulder(v, seed + 24200 + v * 7))
		Kit.add(s, w + "tuft%d" % v, Kit.stamp(GTUFTS[v], {"h": GGRASS[3], "l": GGRASS[2], "m": GGRASS[1], "d": GGRASS[0]}, Kit.SWAY))
		Kit.add(s, w + "flower%d" % v, _ge_flower(v))
	Kit.add(s, w + "bush/berries", _ge_bush(seed + 24300, true))
	Kit.add(s, w + "bush/picked", _ge_bush(seed + 24300, false))

# --- Geyser grounds ---

## Stone laid down by running water: low scalloped lips, each a bow with the light on its rim and shade under it.
static func _ge_scales(seed: int, r: Array, gap: float, bright: float) -> Image:
	var im := Kit.soft(seed, [r[1], r[2], r[2], r[3]], [0.12, 0.5, 0.88], 4, 8)
	for p: Vector2i in Kit.spread(seed + 5, gap):
		var h := Px.hash3(p.x, p.y, seed)
		var n := 5 + h % 5
		var hi := Px.rand01(p.x, p.y, seed + 2) < bright
		for i in n:
			var dip := roundi(sin((i + 0.5) / n * PI) * 1.9)
			Kit.wput(im, p.x + i, p.y + dip, r[4] if hi and i > 0 and i < n - 1 else r[3])
			Kit.wput(im, p.x + i, p.y + dip + 1, r[1])
	return im

## Wet dark ground under the basins: films of water that catch the light, small bubbles.
static func _ge_wet(seed: int) -> Image:
	var r := GWET
	var im := Kit.soft(seed, [r[1], r[2], r[2], r[3]], [0.2, 0.52, 0.84], 4, 8)
	for p: Vector2i in Kit.spread(seed + 3, 12.0):
		var h := Px.hash3(p.x, p.y, seed)
		if h % 4 == 0:                                                       # a bubble
			for q in [[1, 0, 4], [0, 1, 3], [2, 1, 3], [1, 2, 3], [1, 1, 0]]:
				Kit.wput(im, p.x + q[0], p.y + q[1], r[q[2]])
		else:
			var n := 3 + (h >> 3) % 4
			for i in n:
				Kit.wput(im, p.x + i, p.y, r[3] if i else r[4])
				Kit.wput(im, p.x + i + 1, p.y + 1, r[1])
	return im

## The ochre mat that grows round hot water: threads combed one way by the run-off.
static func _ge_mat(seed: int) -> Image:
	var r := GMAT
	var im := Kit.soft(seed, [r[1], r[2], r[2], r[3]], [0.2, 0.5, 0.82], 3, 9)
	for p: Vector2i in Kit.spread(seed + 3, 8.0):
		var h := Px.hash3(p.x, p.y, seed)
		var n := 4 + h % 6
		for i in n:
			var y := p.y + roundi(sin(i * 0.7 + h % 5) * 0.8)
			Kit.wput(im, p.x + i, y, r[4] if h % 5 == 0 and i > 1 and i < n - 1 else r[3])
			if i % 3:
				Kit.wput(im, p.x + i, y + 1, r[1])
	return im

# --- Geyser sprites ---

## A stone basin brim full of hot water: the pool seen from above, then the bowl under it, hung with dripstone, one or
## two runs of water spilling over the rim. (x, y) = middle of the pool, hw its half width, h the bowl's depth.
static func _ge_basin(c: Image, x: float, y: float, hw: float, h: float, sd: int, spill: Array) -> void:
	var L := Px.img(c.get_width(), c.get_height())
	var ry := hw * 0.36
	for px in range(floori(x - hw), ceili(x + hw)):
		var u := (px + 0.5 - x) / hw
		if absf(u) > 1.0:
			continue
		var rim := y + sqrt(1.0 - u * u) * ry
		var ln := h * (0.62 + 0.38 * sqrt(1.0 - u * u)) + Px.hash3(px / 2, 1, sd) % 4 - 1.5
		var flute := posmod(px - int(x) + 40, 4)
		for py in range(floori(y), ceili(rim + ln)):
			var f := (py - rim) / h
			var narrow := 1.0 - maxf(f, 0.0) * 0.34
			if absf(u) > narrow:
				continue
			var t := 3.1 - f * 2.0 - u * 1.0 + (0.5 if flute == 1 else (-0.6 if flute == 3 else 0.0))
			Px.put(L, px, py, GCRUST[clampi(roundi(t), 1, 4)])
	Px.ellipse(L, x, y, hw, ry + 0.6, GCRUST[4])
	Px.ellipse(L, x + 0.6, y + 0.5, hw - 0.6, ry, GCRUST[3])
	Px.ellipse(L, x, y, hw - 1.7, ry - 0.9, GPOOL[1])
	Px.ellipse(L, x, y + 0.7, hw - 2.0, ry - 1.4, GPOOL[3])
	if hw > 7.0:
		Px.ellipse(L, x + 0.5, y + 0.6, hw * 0.55, ry * 0.45, GPOOL[2])
		for i in 3:
			Px.tint(L, int(x - hw * 0.5) + i, int(y), GPOOL[5])
	for q in spill:
		var sx := int(x + hw * float(q[0]))
		var y0 := y + sqrt(maxf(1.0 - q[0] * q[0], 0.0)) * ry
		for i in int(q[1]):
			Px.put(L, sx, int(y0) - 1 + i, GPOOL[5] if i < 2 or (i + sx) % 5 == 0 else GPOOL[4])
			Px.put(L, sx + 1, int(y0) - 1 + i, GPOOL[4] if i % 4 else GPOOL[3])
	Kit.on(c, L, GCRUST[0])

## The stem that carries a basin: a short fluted pillar.
static func _ge_stem(c: Image, x: float, y0: float, y1: float, w: float, sd: int) -> void:
	var L := Px.img(c.get_width(), c.get_height())
	for py in range(int(y0), int(y1)):
		var hw := w * (0.86 + 0.3 * pow(clampf((py - y0) / maxf(y1 - y0, 1.0), 0.0, 1.0), 2.0))
		for px in range(floori(x - hw), ceili(x + hw)):
			var u := (px + 0.5 - x) / hw
			var t := 2.3 - u * 1.2 - (0.8 if posmod(px + Px.hash3(px, 2, sd) % 2, 3) == 0 else 0.0)
			Px.put(L, px, py, GCRUST[clampi(roundi(t), 1, 3)])
	Kit.on(c, L, GCRUST[0])

## The top pool simmers: a lick of foam on it and a little see-through steam over it.
static func _ge_jet(c: Image, x: int, y: int, h: int) -> void:
	for q in [[-1, 0, 5], [0, 0, 5], [0, -1, 4], [2, 1, 5]]:
		Px.tint(c, x + int(q[0]), y + int(q[1]), GPOOL[int(q[2])])
	_ge_puff(c, x + 0.5, y - h * 0.3, 2.2, 2.4, 0.46)
	_ge_puff(c, x + 1.5, y - h * 0.7, 3.2, 2.8, 0.38)
	_ge_puff(c, x + 3.5, y - h * 1.15, 2.6, 2.0, 0.26)

## The hard skin of stone the spill leaves round the foot.
static func _ge_foot(c: Image, x: float, gy: float, hw: float, sd: int) -> void:
	for y in range(int(gy) - 3, int(gy) + 3):
		for px in range(floori(x - hw), ceili(x + hw)):
			var u := (px + 0.5 - x) / hw
			var v := (y + 0.5 - gy) / 3.0
			if u * u + v * v < 0.8 + 0.2 * Px.rand01(px / 2, 3, sd):
				Px.put(c, px, y, GCRUST[2] if v < -0.2 and u < 0.2 else GCRUST[1])

## A step of a terrace: a pool that fills its whole top, a pale lip round it, the plain round wall under it. Broad light
## and shade only; a few darker flutes low down and one or two runs of water. (x, y) = middle of the pool, h the wall.
static func _ge_step(c: Image, x: float, y: float, hw: float, h: float, sd: int, spill: Array) -> void:
	var L := Px.img(c.get_width(), c.get_height())
	var ry := hw * 0.4
	for px in range(floori(x - hw - 1.0), ceili(x + hw + 1.0)):
		var u := (px + 0.5 - x) / hw
		var rim := y + sqrt(maxf(1.0 - u * u, 0.0)) * ry
		var flute := Px.hash3(px / 3, 1, sd) % 3 == 0
		for py in range(floori(y), ceili(rim + h)):
			var f := (py - rim) / h
			var w := 1.0 + 0.1 * maxf(f, 0.0)                                      # the foot is a little wider than the lip
			if absf(u) > w:
				continue
			var t := 2.6 - u * 1.1 - f * 0.9 - (0.7 if flute and f > 0.25 else 0.0)
			Px.put(L, px, py, GCRUST[clampi(roundi(t), 1, 3)])
	Px.ellipse(L, x, y, hw, ry + 0.4, GCRUST[4])
	Px.ellipse(L, x + 0.8, y + 0.8, hw - 0.8, ry - 0.2, GCRUST[3])
	Px.ellipse(L, x, y, hw - 2.0, ry - 1.3, GPOOL[2])
	Px.ellipse(L, x + 0.4, y + 0.9, hw - 2.8, ry - 2.2, GPOOL[3])
	if hw > 9.0:
		for i in int(hw * 0.4):
			Px.tint(L, int(x - hw * 0.55) + i, int(y - ry * 0.15), GPOOL[4])
	for q in spill:
		var sx := int(x + hw * float(q[0]))
		var y0 := y + sqrt(maxf(1.0 - q[0] * q[0], 0.0)) * ry
		for i in int(q[1]):
			Px.put(L, sx, int(y0) - 2 + i, GPOOL[4])
			Px.put(L, sx + 1, int(y0) - 2 + i, GPOOL[4] if i % 5 else GPOOL[3])
	Kit.on(c, L, GCRUST[0])

## Lead kind: a terrace hot water built. A broad basin at the foot with the next one standing in its pool, so the wood
## shows one bright pool a tile and thin rings of water round the walls, not a pile of pots.
static func _ge_terrace(v: int, sd: int) -> Dictionary:
	var c := Px.img(96, 100)
	var gy := 86.0
	var x := 48.0
	_ge_foot(c, x, gy, 17.0, sd)
	match v:
		0:
			_ge_step(c, x, gy - 10, 16.0, 5.0, sd, [[-0.5, 6]])
			_ge_step(c, x + 2, gy - 32, 11.0, 20.0, sd + 1, [[-0.45, 19]])
			_ge_jet(c, int(x) + 3, int(gy) - 33, 10)
		1:
			_ge_step(c, x, gy - 11, 16.5, 5.5, sd, [[0.45, 7]])
			_ge_step(c, x - 3, gy - 23, 11.5, 10.0, sd + 1, [[0.4, 10]])
		2:
			_ge_step(c, x, gy - 10, 15.5, 5.0, sd, [[0.2, 6]])
			_ge_step(c, x - 2, gy - 28, 11.5, 16.0, sd + 1, [[-0.5, 15]])
			_ge_step(c, x + 1, gy - 46, 7.5, 16.0, sd + 2, [[0.45, 15]])
			_ge_jet(c, int(x) + 1, int(gy) - 47, 9)
	Kit.dusk(c, int(gy) - 5, [GCRUST], 2)
	return Kit.fin(c, Vector2i(48, 88), 0, 0, [17.0, 5.5, 2.0, 0.5])

static func _ge_terrace_low(v: int, sd: int) -> Dictionary:
	var c := Px.img(64, 50)
	var gy := 40.0
	_ge_foot(c, 32.0, gy, 13.0, sd)
	_ge_step(c, 32.0, gy - 8, 12.0 if v == 0 else 10.5, 5.0, sd, [[-0.3 if v == 0 else 0.4, 7]])
	if v == 1:
		_ge_jet(c, 32, int(gy) - 9, 11)
	Kit.dusk(c, int(gy) - 4, [GCRUST], 2)
	return Kit.fin(c, Vector2i(32, 42), 0, 0, [13.0, 4.5, 1.5, 0.5])

## One puff of steam, see-through, so what stands behind it stays in sight.
static func _ge_puff(c: Image, x: float, y: float, rx: float, ry: float, a: float) -> void:
	for py in range(floori(y - ry), ceili(y + ry)):
		for px in range(floori(x - rx), ceili(x + rx)):
			var u := (px + 0.5 - x) / rx
			var w := (py + 0.5 - y) / ry
			var d := u * u + w * w
			if d > 1.0 or not Px.inside(c, px, py) or c.get_pixel(px, py).a > 0.49:
				continue
			var t := 2 if u + w * 1.2 < -0.35 else (1 if u + w < 0.55 else 0)
			c.set_pixel(px, py, Color(GSTEAM[t], a if d < 0.7 else a * 0.7))

## Second kind: a chimney of spat stone, steam drifting off it. 3 is the knee-high one.
static func _ge_vent(v: int, sd: int) -> Dictionary:
	var c := Px.img(96, 104)
	var gy := 90.0
	var x := 46.0
	var cones: Array = [
		[[9.0, 5.0, 16.0, 1.0], [0.0, 9.5, 43.0, 2.0]],
		[[-7.0, 7.5, 34.0, -2.0], [6.0, 8.0, 24.0, 1.0]],
		[[-10.0, 5.0, 14.0, 0.0], [8.0, 6.0, 20.0, 1.0], [-1.0, 8.5, 38.0, -3.0]],
		[[0.0, 7.0, 15.0, 1.0]],
	][v]
	_ge_foot(c, x, gy, 15.0 if v < 3 else 10.0, sd)
	for i in cones.size():
		var q: Array = cones[i]
		var L := Px.img(96, 104)
		var hw: float = q[1]
		var h: float = q[2]
		for y in range(int(gy - h), int(gy) + 1):
			var f := (gy - y) / h
			var w := hw * (0.44 + 0.56 * pow(1.0 - f, 1.4)) + (0.8 if f > 0.93 or posmod(int(gy) - y, 7) == 6 else 0.0)
			var xc: float = x + q[0] + q[3] * f * f
			for px in range(floori(xc - w), ceili(xc + w)):
				var u := (px + 0.5 - xc) / w
				if absf(u) > 1.0:
					continue
				var ring := posmod(int(gy) - y - int(u * u * 2.5) + Px.hash3(px / 4, i, sd) % 2, 7)     # rings bow with the round
				var t := 3.2 - u * 1.15 + (f - 0.5) * 0.9
				t += 0.8 if ring == 6 else (-0.9 if ring == 5 else 0.0)            # a pale lip, its shade under it
				Px.put(L, px, y, GCRUST[clampi(roundi(t), 1, 4)])
		var mx: float = x + q[0] + q[3]
		var mw := hw * 0.42 + 0.8
		Px.ellipse(L, mx, gy - h, mw, 2.0, GCRUST[4])
		Px.ellipse(L, mx, gy - h + 0.2, mw - 1.2, 1.1, GPOOL[2])
		for k in int(h * 0.5):                                             # one wet streak down the side
			Px.tint(L, int(mx - mw * 0.4) - k / 9, int(gy - h) + 2 + k, GPOOL[4] if k % 5 else GPOOL[3])
		Kit.on(c, L, GCRUST[0])
	Kit.dusk(c, int(gy) - (11 if v < 3 else 4), [GCRUST], 2)
	for i in cones.size():
		var q: Array = cones[i]
		if q[2] < 15.0:
			continue
		var big: float = clampf(q[2] / 40.0, 0.4, 1.0)
		for k in 5 if v < 3 else 3:
			_ge_puff(c, x + q[0] + q[3] + [0.5, 2.0, 1.0, 5.0, 9.0][k] * big, gy - q[2] - [2.0, 7.0, 13.0, 18.0, 24.0][k] * big,
				[2.4, 3.8, 5.0, 5.0, 3.6][k] * big + 0.6, [2.4, 3.4, 4.2, 3.6, 2.4][k] * big + 0.4, [0.44, 0.42, 0.36, 0.28, 0.2][k])
	return Kit.fin(c, Vector2i(46, 92), Kit.SWAY, 0, [15.0 if v < 3 else 10.0, 5.0, 2.0, 0.5])

## The rare one: a pine that drank the hot water. White stone up its foot, rime on the side the steam comes from.
static func _ge_rime(v: int, sd: int) -> Dictionary:
	var c := Px.img(80, 104)
	var gy := 90.0
	var s := 1.0 if v == 0 else -1.0
	var x := 40.0
	var T := Px.img(80, 104)
	Kit.bend(T, Vector2(x, gy), Vector2(x - 1 * s, gy - 34), Vector2(x + 3 * s, gy - 66), 3.2, 0.8, GDEAD)
	for y in range(int(gy) - 13, int(gy) + 1):                                 # the white sock
		for px in range(int(x) - 8, int(x) + 9):
			if Px.get_a(T, px, y) > 0.5 and y > gy - 13 + Px.hash3(px, 1, sd) % 4:
				Px.put(T, px, y, GCRUST[4] if px < x else GCRUST[3])
	Kit.on(c, T, P.INK_SOFT)
	var tiers: Array = [[20, 13.0], [29, 14.0], [38, 11.5], [47, 9.0], [55, 6.5], [63, 4.0]]
	for i in tiers.size():
		if (i == 1 and v == 1) or (i == 2 and v == 0):                          # it has lost some of its boughs
			for k in 7:
				Px.put(c, int(x) + int((k + 2) * s), int(gy) - int(tiers[i][0]) - k / 3, GDEAD[2 if k < 4 else 3])
			continue
		var L := Px.img(80, 104)
		var hw: float = tiers[i][1]
		var by: float = gy - tiers[i][0]
		var cx: float = x + 3.0 * s * pow(tiers[i][0] / 66.0, 2.0)
		for px in range(floori(cx - hw), ceili(cx + hw)):
			var u := (px + 0.5 - cx) / hw
			var top := by - 9.0 * (1.0 - absf(u))
			var low := by + 2.0 * absf(u) + Px.hash3(px / 2, i, sd) % 3
			for y in range(floori(top), ceili(low)):
				var f := (y - top) / maxf(low - top, 1.0)
				var t := 2.6 - f * 1.9 - u * 0.8 + (Px.rand01(px / 2, y / 2, sd + i) - 0.5)
				var rimed := f < 0.36 and Px.hash3(px / 2, i + 9, sd) % 5 > 0
				Px.put(L, px, y, GLEAF[4] if rimed else GLEAF[clampi(roundi(t), 0, 3)])
		Kit.on(c, L, GLEAF[0])
	_ge_foot(c, x, gy + 1, 8.0, sd)
	return Kit.fin(c, Vector2i(40, 92), Kit.SWAY, 0, [11.0, 4.5, 2.0, 0.5])

## What is left: the ring of the lowest basin, broken on one side, a puddle cooling in it.
static func _ge_stump(v: int, sd: int) -> Dictionary:
	var c := Px.img(48, 34)
	var hw := 9.0 if v == 0 else 8.0
	var s := 1.0 if v == 0 else -1.0
	_ge_foot(c, 24.0, 24.0, hw + 2.0, sd)
	var L := Px.img(48, 34)
	for y in range(16, 27):
		for x in range(int(24 - hw), int(24 + hw) + 1):
			var u := (x + 0.5 - 24) / hw
			if absf(u) < 1.0 and y < 20.5 + sqrt(1.0 - u * u) * 4.0 and y > 17.0 + (Px.hash3(x / 2, 1, sd) % 3):
				Px.put(L, x, y, GCRUST[2] if u < 0.1 else GCRUST[1])
	Px.ellipse(L, 24.0, 20.0, hw - 1.4, 2.7, GCRUST[1])
	Px.ellipse(L, 24.0, 20.6, hw - 2.4, 1.8, GPOOL[2])
	Px.tint(L, 21, 20, GPOOL[4]); Px.tint(L, 22, 20, GPOOL[4])
	Kit.on(c, L, GCRUST[0])
	Kit.rock(c, 24 + 12 * s, 27.0, 3.4, 2.6, sd, GCRUST, GCRUST[0])
	return Kit.fin(c, Vector2i(24, 26), 0, 0, [10.0, 4.0, 1.0, 0.0])

static func _ge_boulder(v: int, sd: int) -> Dictionary:
	var c := Px.img(64, 48)
	var gy := 38.0
	match v:
		0:                                                   # rock with a hot pool in its top
			Kit.rock(c, 32.0, gy, 13.0, 10.0, sd, GROCK, P.INK_SOFT)
			_ge_basin(c, 31.0, gy - 14, 8.0, 2.5, sd, [[0.3, 10]])
		1:
			Kit.rock(c, 32.0, gy, 12.0, 9.0, sd, GROCK, P.INK_SOFT)
			for x in range(21, 43):                                         # an old crust over its crown
				for y in range(18, 30):
					if Px.get_a(c, x, y) > 0.5 and Px.get_a(c, x, y - 2 - Px.hash3(x / 2, 2, sd) % 4) < 0.5 and c.get_pixel(x, y) != P.INK_SOFT:
						Px.put(c, x, y, GCRUST[4 if x < 32 else 3])
		2:
			Kit.rock(c, 26.0, gy - 1, 9.0, 7.0, sd, GROCK, P.INK_SOFT)
			_ge_basin(c, 37.0, gy - 6, 8.5, 5.0, sd + 1, [[-0.2, 6]])
	return Kit.fin(c, Vector2i(32, 38), 0, 0, [13.0, 5.0, 2.0, 0.0])

const GTUFTS := [
	["..h..h....", ".l.h.l.h..", "h.ll.lh..h", ".llml.lhl.", ".mlmlmlm..", "..mdmdm..."],
	[".h...h.", "..h.l.h", "h.ll.l.", ".lmlml.", ".mdmlm.", "..ddd.."],
	["...h.h..", "h.l.l..h", ".ll.lhl.", "..lmlml.", ".mlmdm..", "..ddmd.."],
]

## Flat: a mud pot in rings, a coral bell in the warm grass, a thumb-deep pool with its ochre ring.
static func _ge_flower(v: int) -> Dictionary:
	var c := Px.img(26, 22)
	var g := {"a": GMAT[0], "b": GMAT[1], "e": GMAT[3], "f": GMAT[4], "p": GPOOL[3], "q": GPOOL[2], "w": GPOOL[5], "o": GROCK[1], "u": GROCK[3], "n": GROCK[0], "v": GROCK[4],
		"r": GBELL[1], "s": GBELL[2], "k": GBELL[0], "l": GGRASS[2], "m": GGRASS[1], "d": GGRASS[0]}
	match v:
		0:
			Plants._stamp(c, 5, 6, ["...vvvu...", ".vuooouuo.", "vuovvuoouo", "vuoouoonuo", ".uuooonoo.", "...oooo..."], g)
		1:
			Plants._stamp(c, 6, 3, ["..s....", ".srk.s.", ".rk.srk", ".l..rk.", "..l.m.l", "l.ml.m.", ".mdmdm."], g)
		2:
			Plants._stamp(c, 5, 6, ["...ffee...", ".feppppeb.", "feppwppqeb", "eeppppqqbb", ".bbeqqebb.", "...bbbb..."], g)
	return Kit.fin(c, Vector2i(11, c.get_used_rect().end.y), 0)

## Food: heath that hugs the warm stone, a little rime on top.
static func _ge_bush(sd: int, ripe: bool) -> Dictionary:
	var c := Px.img(52, 44)
	for q in [[17.0, 27.0, 8.5, 6.0], [35.0, 26.0, 9.0, 6.5], [26.0, 26.0, 11.0, 8.0]]:
		var L := Px.img(52, 44)
		for y in range(12, 36):
			for x in range(4, 48):
				var u: float = (x + 0.5 - q[0]) / q[2]
				var w: float = (y + 0.5 - q[1]) / q[3]
				if u * u + w * w > 1.0 - 0.22 * Px.rand01(x / 2, y / 2, sd):
					continue
				var n := Px.rand01(x / 2 + (y / 2) % 2, y / 2, sd + 4)
				var t := 1.9 - u * 0.7 - w * 1.1 + (n - 0.5) * 1.5
				Px.put(L, x, y, GLEAF[4] if w < -0.62 and n > 0.45 else GLEAF[clampi(roundi(t), 0, 3)])
		Kit.on(c, L, GLEAF[0])
	if ripe:
		for q in [[-9, -9], [-2, -12], [6, -10], [11, -7], [-13, -5], [0, -7], [-5, -4], [6, -5], [12, -3]]:
			Kit.berry(c, 26 + q[0], 33 + q[1])
	return Kit.fin(c, Vector2i(26, 33), 0, 0, [13.0, 5.0, 2.0, 0.0])

static func _geyser_panel() -> Dictionary:
	var gr := _geyser_grounds()
	var w := "bio/geyser/"
	return Kit.panel("geyser", "Geyser fields", "strange planet", {".": gr[K_OPEN], "f": gr[K_FOREST], "r": gr[K_ROCK],
			"s": gr[K_SHORE], "~": gr[K_WATER], "^": gr[K_HIGH], "i": gr[K_WATER], "b": gr[K_SPARE]},
		{"tree": [w + "tree_terrace0", w + "tree_terrace1", w + "tree_terrace2", w + "tree_terrace_low0", w + "tree_terrace_low1",
			w + "tree_vent0", w + "tree_vent1", w + "tree_vent2", w + "tree_vent_low0", w + "tree_rime0", w + "tree_rime1"],
			"boulder": [w + "boulder0", w + "boulder1", w + "boulder2"],
			"tuft": [w + "tuft0", w + "tuft1", w + "tuft2"], "flower": [w + "flower0", w + "flower1", w + "flower2"],
			"bush": [w + "bush/berries"]},
		{"cliff": "geyser_cliff", "nomirror": ["cliff", "farmland", "geyser_cliff"], "cliff_top": GTERR[4],
			"shallow": GPOOL[4], "foam": GPOOL[5]}, 24500)

static func _geyser_ramps() -> Dictionary:
	return {
		"fixed": [P.BERRY, GDEAD, GSTEAM],
		"foliage": [
			{"name": "honey stone", "GCRUST": GCRUST, "GLEAF": GLEAF, "GGRASS": GGRASS, "GBELL": GBELL},
			{"name": "rose stone", "GCRUST": Kit.hex("4a2844 8a4a66 c4808c ecb8b2 fef0e8"), "GLEAF": Kit.hex("1e2c44 32486a 50708a 86a4ae dce8ea"),
				"GGRASS": Kit.hex("3e4c40 627458 92a67a ccd8a8"), "GBELL": Kit.hex("4a4a96 8488d4 c8ccf6")},
			{"name": "sulphur stone", "GCRUST": Kit.hex("40401e 767028 b8aa40 e0d47c faf6d0"), "GLEAF": Kit.hex("36243a 563c56 7c5c72 aa8e98 ece0e2"),
				"GGRASS": Kit.hex("4e2e2a 844c3c ba7a56 e6b48c"), "GBELL": Kit.hex("7a3078 b860a8 ecacdc")},
		],
		"ground": [
			{"name": "blue sinter", "GSINTER": GSINTER, "GWET": GWET, "GROCK": GROCK, "GMAT": GMAT, "GTERR": GTERR, "GASH": GASH, "GWALL": GWALL},
			{"name": "ash sinter", "GSINTER": Kit.hex("706e7c 928f9a 9c98a2 a6a2aa c8c4c6"), "GWET": Kit.hex("2a2636 423e50 4c475a 585366 8a8694"),
				"GROCK": Kit.hex("2a343a 44525a 505f66 5e6d74 949fa2"), "GMAT": Kit.hex("862e2e b4503e c05e48 cc6e56 eca688"),
				"GTERR": Kit.hex("8e9088 bcbeb2 c8cabe d4d6ca eef0e6"), "GASH": Kit.hex("44382e 64564a 706256 7e7064 a89a8c"),
				"GWALL": Kit.hex("46404e 72697a 968c98 bcb2b8 e6dedc")},
			{"name": "green sinter", "GSINTER": Kit.hex("5e7a60 809c80 8aa68a 96b096 c0d2ba"), "GWET": Kit.hex("20362c 344e42 3e5a4c 4a6858 809c88"),
				"GROCK": Kit.hex("3e2e2a 604a42 6e564c 7c645a aa9484"), "GMAT": Kit.hex("8a6e1e b4962c c0a236 ccb044 ecd888"),
				"GTERR": Kit.hex("aa8078 d2aca0 dcb8ac e6c6ba f8e4da"), "GASH": Kit.hex("343e44 525e64 5e6a70 6c787e 98a4a8"),
				"GWALL": Kit.hex("5a2e30 90504a b2726a d09c8e f0cebc")},
		],
		"water": [
			{"name": "hot blue", "GPOOL": GPOOL},
			{"name": "emerald", "GPOOL": Kit.hex("0c4a44 126a58 1c8a6a 44b482 9ce4a4 ecfae0")},
			{"name": "opal", "GPOOL": Kit.hex("34407e 4a5ea0 6680bc 8aaad4 bcdcea f4fafc")},
		],
	}
