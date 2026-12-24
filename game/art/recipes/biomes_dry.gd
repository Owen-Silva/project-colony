extends RefCounted
## DRY START BIOMES: SAVANNA, DESERT and BADLANDS (mesa), production art grown from the approved biome
## style sample (Owen 2026-12-08: "all those biomes look good"; the sample look = every channel's variant 0).
## The game does not load this yet: biomes_sample.gd (the hub) calls build() and panels() (the hub keeps
## only ids in its ORDER, so the badlands panel shows in tools/biomes_variants_dry.gd only).
## House style as plants.gd / characters.gd: chunky clumps and cylinders lit from the top-left, 3-4 cel
## tones per material, warm highlights and cool shadows, ONE INK outline per sprite (Plants._finish or
## Characters._ink), overlapping parts split by 1 px seams. Leaf clumps, trunks, shadows and outlines
## reuse plants.gd; creature layering reuses characters.gd (_layer_on seams, _shade_blob, _ink).
## Swaying sprites (acacia/*, palm/*, tuft/*, ...) keep Plants.SWAY_M clear px left and right.
##
## FILE LAYOUT: parallel lanes edit disjoint sections, so keep every banner line exactly as it is.
##   SHARED    the contract API below, shared helpers (_cracked, _frock, _tube, _striped, _deposit), panels().
##   SAVANNA   ramps, SAVANNA_CHANNELS / _VARIANTS / _GROUNDS / _SHARED, _build_savanna, grounds, sprites, _savanna().
##   DESERT    the same for the desert.        BADLANDS   the same for the badlands.
## NAMES
##   Grounds "<biome>_<material>", 64x64 and tileable. Sprites "bio/<biome>/<thing>[/<n> or /<anim>]".
##   Every sprite's origin = foot centre on the ground line; "<name>.shadow" shares its sprite's origin.
##   Creatures follow the game's sheep / stalker anims: bio/<biome>/<animal>/idle | graze | walk.
##   The staple crop follows crop/young | crop/ripe: bio/<biome>/<crop>/young | ripe, 32 px wide,
##   origin (16, h - 1). Deposits follow deposit/iron/<n>. Fruit bushes follow bush/berries | bush/picked.
## CONTRACT (sim/biomes/BIOMES_CONTRACT.md section 8; b = Biomes id, IDS = {1 savanna, 2 desert, 9 badlands})
##   build(s, seed, pick = {})   every biome; pick = {"savanna": {"foliage": 2, "water": 1}, ...} (missing = 0).
##   panels()                    the hub's PANEL CONTRACT, one per drawn biome.
##   grounds(b)                  <KEY>_GROUNDS = {Biomes.Kind: [layer, priority, spread, wobble, edge Color]}.
##   variants(b)                 {"foliage": n, "ground": n, "water": n}; a channel the biome lacks counts 1.
##   build_variant(s, seed, b, pal)  ONLY biome b; foliage = pal & 3, ground = (pal >> 2) & 3,
##                               water = (pal >> 4) & 3, each % n. Same names as build().
## VARIANTS (curated only: never free hue jitter). CHANNEL_NAMES = foliage / ground / water / fixed.
##   <BIOME>_CHANNELS = {channel: [ramp const names]}: foliage = flora, ground = ground / rock / stone,
##     water = the biome's water, fixed = creatures, crop, ore, FX (never vary). Every ramp the biome owns sits
##     in exactly one channel; no colour appears in two channels or in _SHARED.
##   <BIOME>_VARIANTS = {channel: [{}, {"_name": "after the rains", "RAMP": [replacement tones], ...}, ...]},
##     3-4 per varying channel. Index 0 is always {} = the approved look; a replacement has its ramp's tone count.
##   <BIOME>_SHARED = the palette.gd colours (or ramps) the biome draws with outside its own ramps; never swapped.
##   Every image a biome adds goes through recolor(im, variant_map(biome, pick)), an exact tone-for-tone swap,
##   so draw every opaque pixel in a ramp tone (no lerped / darkened colours) or the swap misses it.
##   A biome with no (or an empty) <KEY>_GROUNDS is "not migrated yet": tests skip its name / count checks.

const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")
const Hub = preload("res://game/art/recipes/biomes_sample.gd")
const Terrain = preload("res://game/art/recipes/terrain.gd")
const Plants = preload("res://game/art/recipes/plants.gd")
const Ch = preload("res://game/art/recipes/characters.gd")

const PATH := "res://game/art/recipes/biomes_dry.gd"
const N := 64
const TILE := 32
const CLEAR := Color(0, 0, 0, 0)
const FPS := 6.0
const BIOMES := ["savanna", "desert", "badlands"]
const IDS := {1: "savanna", 2: "desert", 9: "badlands"}   # Biomes id -> key (BIOMES_CONTRACT.md section 8)
const CHANNEL_NAMES := ["foliage", "ground", "water", "fixed"]
const PAL_CHANNELS := ["foliage", "ground", "water"]   # the channels build_variant's pal picks, 2 bits each

# #####################################################################################################
# SHARED (lead only)
# #####################################################################################################

## Every dry biome. pick = {"savanna": {"foliage": 2, "water": 1}, ...} (missing = 0 = the approved look).
static func build(s, seed: int, pick: Dictionary = {}) -> void:
	for key: String in BIOMES:
		_build_key(s, seed, key, variant_map(key, pick))

## ONLY biome b (Biomes id), under the same names build() uses. pal = 6 bits: foliage = pal & 3,
## ground = (pal >> 2) & 3, water = (pal >> 4) & 3, each taken % that channel's variant count.
static func build_variant(s, seed: int, b: int, pal: int) -> void:
	var key := key_of(b)
	if key == "":
		push_error("biomes_dry: no dry biome id %d" % b)
		return
	_build_key(s, seed, key, variant_map(key, {key: pal_pick(b, pal)}))

## {channel: index} for build_variant's pal (each index already % the channel's count).
static func pal_pick(b: int, pal: int) -> Dictionary:
	var n := variants(b)
	var out := {}
	for i in PAL_CHANNELS.size():
		var ch: String = PAL_CHANNELS[i]
		out[ch] = ((pal >> (2 * i)) & 3) % maxi(int(n[ch]), 1)
	return out

## {"foliage": n, "ground": n, "water": n}: curated looks per channel (variant 0 included); missing = 1.
static func variants(b: int) -> Dictionary:
	var t: Dictionary = variant_table().get(key_of(b), {})
	var out := {}
	for ch: String in PAL_CHANNELS:
		out[ch] = maxi((t[ch] as Array).size(), 1) if t.get(ch) is Array else 1
	return out

## {Biomes.Kind: [ground layer, priority, spread, wobble, edge Color]} from <KEY>_GROUNDS ({} = not migrated).
static func grounds(b: int) -> Dictionary:
	var key := key_of(b)
	if key == "":
		return {}
	var v = _consts().get(key.to_upper() + "_GROUNDS")
	return v if v is Dictionary else {}

## Biomes id -> "savanna" | "desert" | "badlands" ("" for any other id); id_of is the reverse (-1).
static func key_of(b: int) -> String:
	return IDS.get(b, "")

static func id_of(key: String) -> int:
	for b: int in IDS:
		if IDS[b] == key:
			return b
	return -1

static func _build_key(s, seed: int, key: String, m: Dictionary) -> void:
	match key:
		"savanna":
			_build_savanna(s, seed, m)
		"desert":
			_build_desert(s, seed, m)
		"badlands":
			_build_badlands(s, seed, m)

static func _consts() -> Dictionary:
	return (load(PATH) as GDScript).get_script_constant_map()

## {biome: {channel: [ramp const names]}}
static func channels() -> Dictionary:
	return {"savanna": SAVANNA_CHANNELS, "desert": DESERT_CHANNELS, "badlands": BADLANDS_CHANNELS}

## {biome: {channel: [variant Dictionary, ...]}}; index 0 = {} = the approved look.
static func variant_table() -> Dictionary:
	return {"savanna": SAVANNA_VARIANTS, "desert": DESERT_VARIANTS, "badlands": BADLANDS_VARIANTS}

## The palette.gd colours a biome draws with outside its own ramps (flattened; never swapped).
static func shared_colours(biome: String) -> Array:
	var src: Array = {"savanna": SAVANNA_SHARED, "desert": DESERT_SHARED, "badlands": BADLANDS_SHARED}[biome]
	var out: Array = []
	for v in src:
		if v is Color:
			out.append(v)
		else:
			out.append_array(v)
	return out

## A ramp const of this file by name, always as an Array of Colors (a lone Color const gives [c]).
static func ramp(name: String) -> Array:
	var v = _consts().get(name)
	if v is Color:
		return [v]
	return v if v is Array else []

## The exact tone swap for one biome, {rgba32 int: Color}. Empty when every channel is variant 0.
static func variant_map(biome: String, pick: Dictionary) -> Dictionary:
	var m := {}
	var want: Dictionary = pick.get(biome, {})
	var vs: Dictionary = variant_table()[biome]
	for ch: String in want:
		var i := int(want[ch])
		if i == 0:
			continue
		if not vs.has(ch) or i < 0 or i >= vs[ch].size():
			push_error("biomes_dry: no %s variant %s/%d" % [biome, ch, i])
			continue
		var v: Dictionary = vs[ch][i]
		for name: String in v:
			if name.begins_with("_"):
				continue
			var a := ramp(name)
			var b: Array = v[name] if v[name] is Array else [v[name]]
			if a.size() != b.size():
				push_error("biomes_dry: %s %s has %d tones, variant gives %d" % [biome, name, a.size(), b.size()])
				continue
			for k in a.size():
				m[(a[k] as Color).to_rgba32()] = b[k]
	return m

## A copy of `im` with every pixel whose exact colour is a key of `m` swapped; `m` empty gives `im` itself.
static func recolor(im: Image, m: Dictionary) -> Image:
	if m.is_empty():
		return im
	var out := im.duplicate() as Image
	for y in out.get_height():
		for x in out.get_width():
			var k := out.get_pixel(x, y).to_rgba32()
			if m.has(k):
				out.set_pixel(x, y, m[k])
	return out

## Add helpers: every biome builder adds through these so a variant pick reaches every image.
static func _g(s, m: Dictionary, name: String, im: Image) -> void:
	s.add_ground(name, recolor(im, m))

static func _a(s, m: Dictionary, name: String, im: Image, origin) -> void:
	s.add(name, recolor(im, m), origin)

static func _an(s, m: Dictionary, name: String, frames: Array, fps: float, loop: bool, origin) -> void:
	var out: Array = []
	for f: Image in frames:
		out.append(recolor(f, m))
	s.add_anim(name, out, fps, loop, origin)

## Hub panels: one per biome whose panel is drawn (an empty Dictionary = not drawn yet).
static func panels() -> Array:
	var out: Array = []
	for p: Dictionary in [_savanna(), _desert(), _badlands()]:
		if not p.is_empty():
			out.append(p)
	return out

# =====================================================================================================
# Shared ground helper
# =====================================================================================================

## Sun-baked clay: flat plates split by a thin tileable Voronoi crack network (n x n cells per 64 px).
## Cracks are 1 px in tone 0 and break off here and there (so it never reads as paving); the plate edge
## just below a crack curls up and catches the light. Grit specks on the plates.
static func _cracked(seed: int, r: Array, n: int, jit: float) -> Image:
	var im := Px.img(N, N)
	var top := 3                                   # lit lip tone; cracks use tone 1 (low contrast)
	var cs := float(N) / n
	var pts: Array[Vector2] = []
	for j in n:
		for i in n:
			pts.append(Vector2((i + 0.5 + (Px.rand01(i, j, seed) - 0.5) * 2.0 * jit) * cs,
				(j + 0.5 + (Px.rand01(i, j, seed + 1) - 0.5) * 2.0 * jit) * cs))
	var crack := PackedByteArray()
	crack.resize(N * N)
	for y in N:
		for x in N:
			im.set_pixel(x, y, r[2] if Px.noise(x, y, seed + 7, 16.0, N) < 0.72 else r[3])
			var ci := floori(x / cs)
			var cj := floori(y / cs)
			var d1 := 1e9
			var d2 := 1e9
			for dj in range(-1, 2):
				for di in range(-1, 2):
					var ii := ci + di
					var jj := cj + dj
					var wi := posmod(ii, n)
					var wj := posmod(jj, n)
					var p: Vector2 = pts[wj * n + wi] + Vector2((ii - wi) / n * N, (jj - wj) / n * N)
					var d := p.distance_to(Vector2(x + 0.5, y + 0.5))
					if d < d1:
						d2 = d1
						d1 = d
					elif d < d2:
						d2 = d
			if d2 - d1 < 0.8 and Px.noise(x, y, seed + 9, 7.0, N) > 0.36:
				crack[y * N + x] = 1
				im.set_pixel(x, y, r[1])
	for y in N:
		for x in N:
			if crack[y * N + x] == 0 and crack[posmod(y - 1, N) * N + x] == 1 and Px.rand01(x, y, seed + 4) < 0.6:
				im.set_pixel(x, y, r[top])
	Terrain._scatter(im, seed + 5, 6, 0.35, func(m: Image, x: int, y: int, h: int) -> void:
		if crack[posmod(y, N) * N + posmod(x, N)] == 0:
			Terrain._wput(m, x, y, r[1] if h % 3 else r[top]))
	return im


# =====================================================================================================
# Shared sprite helpers
# =====================================================================================================

## Faceted rock (as Plants._rock) in any 5-tone ramp.
static func _frock(im: Image, cx: float, gy: float, rx: float, ry: float, sd: int, ramp: Array) -> void:
	var layer := Px.img(im.get_width(), im.get_height())
	var cy := gy - ry * 0.8
	var l := Px.LIGHT.normalized()
	var base := [[0.0, -0.62], [-0.55, -0.28], [0.5, -0.34], [-0.78, 0.32], [0.02, 0.22], [0.72, 0.3], [-0.3, 0.78], [0.38, 0.8]]
	var seeds: Array[Vector2] = []
	var tones: Array[float] = []
	for i in base.size():
		var sp := Vector2(base[i][0] + (Px.rand01(sd, i, 1) - 0.5) * 0.3, base[i][1] + (Px.rand01(sd, i, 2) - 0.5) * 0.3)
		seeds.append(sp)
		var n := Vector3(sp.x, sp.y * 1.1, sqrt(maxf(0.08, 1.0 - sp.length_squared())) + 0.2).normalized()
		tones.append(clampf((n.dot(l) + 0.2) / 1.1, 0.0, 0.999) * 4.0 + 0.5)
	for y in range(maxi(floori(cy - ry) - 2, 0), mini(int(gy) + 1, layer.get_height())):
		for x in range(maxi(floori(cx - rx) - 2, 0), mini(ceili(cx + rx) + 2, layer.get_width())):
			var nx := (x + 0.5 - cx) / rx
			var ny := (y + 0.5 - cy) / ry
			var a := atan2(ny, nx)
			var rr := 1.0 - 0.16 * Px.noise(cos(a) * 2.2 + 9.0, sin(a) * 2.2 + 9.0, sd, 1.0)
			if nx * nx + ny * ny > rr * rr or y + 0.5 > gy:
				continue
			var p := Vector2(nx, ny)
			var best := 0
			var bd := 1e9
			for i in seeds.size():
				var d := p.distance_squared_to(seeds[i])
				if d < bd:
					bd = d
					best = i
			var t: float = tones[best]
			if gy - (y + 0.5) < 2.0:
				t -= 1.0
			layer.set_pixel(x, y, ramp[clampi(floori(t), 0, 4)])
	Px.edge_light(layer, ramp[4], CLEAR)
	Ch._layer_on(im, layer, ramp[0])

## Thick quadratic-Bezier tube a -> b (control k), radius r0 -> r1, painted flat.
static func _tube(L: Image, a: Vector2, k: Vector2, b: Vector2, r0: float, r1: float, c: Color) -> void:
	var n := maxi(int((a.distance_to(k) + k.distance_to(b)) * 2.0), 4)
	for i in n + 1:
		var t := float(i) / n
		var p := a.lerp(k, t).lerp(k.lerp(b, t), t)
		var r := lerpf(r0, r1, t)
		Px.ellipse(L, p.x, p.y, r, r, c)

## Cel-shade every opaque pixel of a layer as one pseudo-sphere (as Characters._shade_blob); pixels
## where stripe(x, y) is true take the zebra stripe tone (lit or shaded variant).
static func _striped(im: Image, cx: float, cy: float, rx: float, ry: float, ramp: Array, lo: int, hi: int,
		stripe: Callable) -> void:
	var r := im.get_used_rect()
	var l := Px.LIGHT.normalized()
	var steps := hi - lo + 1
	for y in range(r.position.y, r.end.y):
		for x in range(r.position.x, r.end.x):
			if im.get_pixel(x, y).a < 0.5:
				continue
			var nx := (x + 0.5 - cx) / rx
			var ny := (y + 0.5 - cy) / ry
			var r2 := minf(nx * nx + ny * ny, 1.0)
			var n := Vector3(nx, ny, sqrt(1.0 - r2) + 0.35).normalized()
			var s := clampf((n.dot(l) + 0.15) / 1.15, 0.0, 0.999)
			var i := clampi(lo + int(s * steps), lo, hi)
			if stripe.is_valid() and stripe.call(x, y):
				im.set_pixel(x, y, ZEBRA_STRIPE[1] if i >= 2 else ZEBRA_STRIPE[0])
			else:
				im.set_pixel(x, y, ramp[i])

## Two or three faceted rocks with chunky ore nuggets (lit top-left px, dark bottom-right) and a glint.
static func _deposit(sd: int, ramp: Array, ore: Array) -> Dictionary:
	var c := Px.img(44, 34)
	var cx := 22.0
	var gy := 28
	_frock(c, cx + 8.0, gy, 6.5, 5.5, sd + 50, ramp)
	_frock(c, cx - 2.0, gy - 1, 10.5, 9.0, sd, ramp)
	_frock(c, cx - 11.5, gy, 4.5, 3.5, sd + 60, ramp)
	var spots := [[-6, -13], [0, -10], [-8, -6], [3, -16], [9, -6], [-2, -5]]
	for sp in spots:
		var x := int(cx) + int(sp[0])
		var y := gy + int(sp[1])
		Px.tint(c, x + 1, y, ore[3]); Px.tint(c, x + 2, y, ore[2])
		Px.tint(c, x, y + 1, ore[2]); Px.tint(c, x + 1, y + 1, ore[2]); Px.tint(c, x + 2, y + 1, ore[1])
		Px.tint(c, x + 1, y + 2, ore[1]); Px.tint(c, x + 2, y + 2, ore[0])
	Px.tint(c, int(cx) + 4, gy - 16, P.WHITE)
	return Plants._finish(c, Vector2i(int(cx), gy), 0)

## Tall dry tufts: blades leaning in the wind, pale seed heads (h tip, l lit, m mid, d shade).
## Procedural trees skip this area: the 2x view plus the rows below it whose crowns would hang in.
const TREE_SKIP := Rect2i(380, 430, 270, 380)

# #####################################################################################################
# END SHARED
# #####################################################################################################

# #####################################################################################################
# SAVANNA (lane dry-savanna edits only between this banner and "END SAVANNA")
# #####################################################################################################

# --- Ramps (a later lane moves these into palette.gd) ---
const SAVANNA_GRASS := [Color("#4d4630"), Color("#83723a"), Color("#b79a45"), Color("#dbbd62"), Color("#f2df98")]
const RED_EARTH := [Color("#55283a"), Color("#87403b"), Color("#b25f44"), Color("#d48a5c"), Color("#ecb680")]
const DRY_MUD := [Color("#43323d"), Color("#6a4f4d"), Color("#927259"), Color("#b6966f"), Color("#d6bb8c")]
const ASH := [Color("#231d2b"), Color("#383040"), Color("#524852"), Color("#706360")]
const ACACIA_LEAF := [Color("#22363a"), Color("#344f3d"), Color("#527040"), Color("#7f9445"), Color("#b6b860")]
const ACACIA_HI := [Color("#527040"), Color("#7f9445"), Color("#b6b860"), Color("#e4dc8c")]
const IRONSTONE := [Color("#2b1c2c"), Color("#4a2833"), Color("#723a37"), Color("#9c5640"), Color("#c47f55")]
const ZEBRA := [Color("#6a6278"), Color("#a59db2"), Color("#dbd5df"), Color("#fbf5e8")]
const ZEBRA_STRIPE := [Color("#221b2c"), Color("#3b2f47")]
const GRANITE := [Color("#3a3240"), Color("#5f5560"), Color("#877a7c"), Color("#ae9f98"), Color("#d2c4b2")]
const SV_SILT := [Color("#3b3237"), Color("#5c4f48"), Color("#7f6f5b"), Color("#a19073"), Color("#c3b28d")]
const SV_WATER := [Color("#0f262b"), Color("#1f3b3d"), Color("#325152"), Color("#4c6b69"), Color("#75908b")]
const BAOBAB := [Color("#33263a"), Color("#57434f"), Color("#7f6463"), Color("#a6877a"), Color("#c9ab92")]
const MARULA := [Color("#5e5226"), Color("#98902f"), Color("#c8c04a"), Color("#e8e48e")]
const SORGHUM_LEAF := [Color("#2d4433"), Color("#4a653a"), Color("#748b47"), Color("#a3ad66")]
const SORGHUM_HEAD := [Color("#47202b"), Color("#77342f"), Color("#a5523a"), Color("#cb7c50")]
const HYENA := [Color("#4e4146"), Color("#7d6a5e"), Color("#a78f71"), Color("#cbb48d")]
const HYENA_SPOT := [Color("#2a2130"), Color("#433540")]

const SAVANNA_CHANNELS := {
	"foliage": ["ACACIA_LEAF", "ACACIA_HI", "BAOBAB", "MARULA"],
	"ground": ["SAVANNA_GRASS", "RED_EARTH", "DRY_MUD", "ASH", "GRANITE", "SV_SILT"],
	"water": ["SV_WATER"],
	"fixed": ["IRONSTONE", "ZEBRA", "ZEBRA_STRIPE", "HYENA", "HYENA_SPOT", "SORGHUM_LEAF", "SORGHUM_HEAD"],
}
const SAVANNA_VARIANTS := {
	"foliage": [{}, {
		"_name": "late dry season",
		"ACACIA_LEAF": [Color("#2b3135"), Color("#494c38"), Color("#6e6a3f"), Color("#9a8c47"), Color("#c3b268")],
		"ACACIA_HI": [Color("#6e6a3f"), Color("#9a8c47"), Color("#c3b268"), Color("#e3d597")],
		"MARULA": [Color("#664a22"), Color("#a67c2c"), Color("#d6a843"), Color("#f2d283")],
	}, {
		"_name": "after the rains",
		"ACACIA_LEAF": [Color("#1e3337"), Color("#2e4f37"), Color("#46713b"), Color("#6d983f"), Color("#a3c058")],
		"ACACIA_HI": [Color("#46713b"), Color("#6d983f"), Color("#a3c058"), Color("#d5e088")],
		"MARULA": [Color("#3f5a2a"), Color("#6c8a36"), Color("#9cb44c"), Color("#cfdc86")],
	}, {
		"_name": "silver thorn",
		"ACACIA_LEAF": [Color("#24333b"), Color("#394f47"), Color("#597155"), Color("#849665"), Color("#b3b987")],
		"ACACIA_HI": [Color("#597155"), Color("#849665"), Color("#b3b987"), Color("#dcdaae")],
	}],
	"ground": [{}, {
		"_name": "late dry season",
		"SAVANNA_GRASS": [Color("#4e4533"), Color("#897849"), Color("#bba565"), Color("#dbc689"), Color("#efe2b2")],
		"DRY_MUD": [Color("#45343c"), Color("#6d534d"), Color("#967860"), Color("#bb9d78"), Color("#dbc398")],
	}, {
		"_name": "after the rains",
		"SAVANNA_GRASS": [Color("#3b4530"), Color("#657139"), Color("#929f47"), Color("#bebf61"), Color("#e1db95")],
		"RED_EARTH": [Color("#4f2638"), Color("#7e3c38"), Color("#a65841"), Color("#c98158"), Color("#e3ac7b")],
		"ASH": [Color("#1f1b29"), Color("#332d3d"), Color("#4b4550"), Color("#675f5d")],
	}, {
		"_name": "red laterite",
		"SAVANNA_GRASS": [Color("#50432f"), Color("#88703a"), Color("#bb9446"), Color("#dbb664"), Color("#f1d99a")],
		"GRANITE": [Color("#3e2b36"), Color("#654340"), Color("#8b614f"), Color("#ae8366"), Color("#cda784")],
		"SV_SILT": [Color("#40303a"), Color("#64494a"), Color("#89665a"), Color("#ab8a71"), Color("#caad8c")],
	}],
	"water": [{}, {
		"_name": "after the rains",
		"SV_WATER": [Color("#1c2e35"), Color("#2a444b"), Color("#3a5c62"), Color("#55797b"), Color("#8faea5")],
	}, {
		"_name": "late dry season",
		"SV_WATER": [Color("#22352d"), Color("#334c38"), Color("#496641"), Color("#68834f"), Color("#94a46e")],
	}, {
		"_name": "red laterite",
		"SV_WATER": [Color("#382a2e"), Color("#553a3a"), Color("#744f45"), Color("#946b56"), Color("#b68f73")],
	}],
	"fixed": [{}],
}
## Game kinds: 0 OPEN, 1 FOREST, 2 ROCK, 3 SHORE, 4 WATER (priority / spread / wobble as the game's look rows).
const SAVANNA_GROUNDS := {
	0: ["savanna_grass", 6.0, 6.0, 5.0, Color("#4d4630")],
	1: ["savanna_earth", 7.0, 5.0, 5.0, Color("#55283a")],
	2: ["savanna_rock", 3.0, 4.0, 3.0, Color("#3a3240")],
	3: ["savanna_coast", 1.0, 4.0, 3.0, Color("#3b3237")],
	4: ["savanna_water", 0.0, 0.0, 0.0, Color("#0f262b")],
}
const SAVANNA_SHARED := [P.INK, P.INK_SOFT, P.WHITE, P.BARK, P.FIRE, P.FLOWER, P.WHEAT, P.METAL]

## Seeds: the sample's assets keep their seeds; new savanna assets use seed + 1000 .. 1999.
static func _build_savanna(s, seed: int, m: Dictionary) -> void:
	_g(s, m, "savanna_grass", _gold_grass(seed + 1))
	_g(s, m, "savanna_earth", _red_earth(seed + 2))
	_g(s, m, "savanna_bed", _cracked(seed + 3, DRY_MUD, 8, 0.35))
	_g(s, m, "savanna_ash", _ash(seed + 4))
	for v in 2:
		var t := _acacia(v, seed + 100 + v)
		_a(s, m, "bio/savanna/acacia/%d" % v, t["img"], t["origin"])
		var sh := Plants._shadow_sprite(t["sh"][0], t["sh"][1], t["sh"][2], 1.0)
		_a(s, m, "bio/savanna/acacia/%d.shadow" % v, sh["img"], sh["origin"])
	var tm := _termite(seed + 120)
	_a(s, m, "bio/savanna/termite", tm["img"], tm["origin"])
	var tsh := Plants._shadow_sprite(12.0, 4.0, 3.0, 0.0)
	_a(s, m, "bio/savanna/termite.shadow", tsh["img"], tsh["origin"])
	var ir := _deposit(seed + 130, IRONSTONE, [P.METAL[1], P.METAL[2], P.METAL[3], P.METAL[4]])
	_a(s, m, "bio/savanna/deposit/iron/0", ir["img"], ir["origin"])
	var ish := Plants._shadow_sprite(15.0, 4.5, 3.0, 0.0)
	_a(s, m, "bio/savanna/deposit/iron/0.shadow", ish["img"], ish["origin"])
	for v in 3:
		var tf := _dry_tuft(v)
		_a(s, m, "bio/savanna/tuft/%d" % v, tf["img"], tf["origin"])
	var fr: Array = []
	for i in 4:
		fr.append(_zebra_frame({"down": true, "chew": i % 2, "tail": [0, -1, -2, -1][i]}))
	_an(s, m, "bio/savanna/zebra/graze", fr, FPS, true, Z_ORIGIN)
	fr = []
	for i in 4:
		fr.append(_zebra_frame({"ear": 1 if i == 2 else 0, "tail": [0, 0, -1, 0][i], "blink": i == 3}))
	_an(s, m, "bio/savanna/zebra/idle", fr, FPS, true, Z_ORIGIN)
	fr = []
	for i in 4:
		fr.append(_fire_frame(i))
	_an(s, m, "bio/savanna/fire", fr, 8.0, true, F_ORIGIN)
	_sv_build_new(s, seed, m)

# =====================================================================================================
# Savanna grounds (64x64 tileable; Terrain._base / _scatter / _wput)
# =====================================================================================================

static func _gold_grass(seed: int) -> Image:
	var g := SAVANNA_GRASS
	var im := Terrain._base(seed, [g[1], g[2], g[2], g[3]], [0.16, 0.5, 0.86], 10.0)
	# bare red soil showing through here and there
	Terrain._scatter(im, seed + 9, 16, 0.35, func(m: Image, x: int, y: int, h: int) -> void:
		Terrain._wput(m, x, y, RED_EARTH[3]); Terrain._wput(m, x + 1, y, RED_EARTH[2])
		Terrain._wput(m, x + 2, y, RED_EARTH[2]); Terrain._wput(m, x + 1, y + 1, RED_EARTH[1]))
	# dry blade clumps: three upright blades, sunlit tips, a shaded foot
	Terrain._scatter(im, seed + 4, 5, 0.8, func(m: Image, x: int, y: int, h: int) -> void:
		var tip: Color = g[4] if h % 3 == 0 else g[3]
		Terrain._wput(m, x, y, tip); Terrain._wput(m, x + 2, y + 1, g[3])
		Terrain._wput(m, x, y + 1, g[3]); Terrain._wput(m, x, y + 2, g[2])
		Terrain._wput(m, x + 1, y + 2, g[2]); Terrain._wput(m, x + 2, y + 2, g[2])
		Terrain._wput(m, x, y + 3, g[1]); Terrain._wput(m, x + 1, y + 3, g[1]); Terrain._wput(m, x + 2, y + 3, g[1]))
	# pale seed heads
	Terrain._scatter(im, seed, 11, 0.5, func(m: Image, x: int, y: int, h: int) -> void:
		Terrain._wput(m, x, y, g[4]); Terrain._wput(m, x + 1, y - 1, g[4]); Terrain._wput(m, x, y + 1, g[2]))
	return im

static func _red_earth(seed: int) -> Image:
	var e := RED_EARTH
	var im := Terrain._base(seed, [e[1], e[2], e[2], e[3]], [0.1, 0.55, 0.82], 10.0)
	# pebbles: lit top-left, shaded bottom-right
	Terrain._scatter(im, seed, 7, 0.65, func(m: Image, x: int, y: int, h: int) -> void:
		Terrain._wput(m, x, y, e[4] if h % 4 == 0 else e[3]); Terrain._wput(m, x + 1, y, e[3])
		Terrain._wput(m, x, y + 1, e[1]); Terrain._wput(m, x + 1, y + 1, e[0]))
	Terrain._scatter(im, seed + 5, 5, 0.4, func(m: Image, x: int, y: int, h: int) -> void:
		Terrain._wput(m, x, y, e[1]))
	# stray dry blades blown in from the grass
	Terrain._scatter(im, seed + 7, 13, 0.35, func(m: Image, x: int, y: int, h: int) -> void:
		Terrain._wput(m, x, y, SAVANNA_GRASS[3]); Terrain._wput(m, x, y + 1, SAVANNA_GRASS[2])
		Terrain._wput(m, x + 1, y + 1, SAVANNA_GRASS[1]))
	return im

static func _ash(seed: int) -> Image:
	var a := ASH
	var im := Terrain._base(seed, [a[1], a[2], a[2], a[1]], [0.3, 0.6, 0.85], 9.0)
	# charred stubble, grey ash flecks, a few live embers
	Terrain._scatter(im, seed + 3, 5, 0.6, func(m: Image, x: int, y: int, h: int) -> void:
		Terrain._wput(m, x, y, a[0]); Terrain._wput(m, x, y + 1, a[0]); Terrain._wput(m, x + 1, y + 1, a[3]))
	Terrain._scatter(im, seed + 4, 7, 0.5, func(m: Image, x: int, y: int, h: int) -> void:
		Terrain._wput(m, x, y, a[3]); Terrain._wput(m, x + 1, y, a[3]))
	Terrain._scatter(im, seed + 6, 16, 0.3, func(m: Image, x: int, y: int, h: int) -> void:
		Terrain._wput(m, x, y, P.FIRE[2]); Terrain._wput(m, x + 1, y, P.FIRE[1]))
	return im


# =====================================================================================================
# Savanna sprites
# =====================================================================================================

## Flat-topped acacia: a Y-forked trunk holding two flat foliage pads (the upper one smaller and set
## back), each with a cut-flat shaded underside and sunlit clusters along its top.
static func _acacia(v: int, sd: int) -> Dictionary:
	var W := 124
	var H := 100
	var c := Px.img(W, H)
	var cx := 62.0
	var gy := 94
	var hw := 42.0 - v * 6.0
	var cy := 32.0 + v * 4.0
	var dir := 1.0 if v == 0 else -1.0
	var fx := cx + 3.0 * dir
	var fy := float(gy - 30 + v * 2)
	var B := Px.img(W, H)
	var f := Vector2(fx, fy)
	_limb(B, f, Vector2(cx - hw * 0.5 * dir, cy + 1.0), 5.0, 3.0)
	_limb(B, f, Vector2(cx + hw * 0.44 * dir, cy + 1.0), 5.0, 3.0)
	_limb(B, f.lerp(Vector2(cx + hw * 0.44 * dir, cy), 0.35), Vector2(cx + hw * 0.08 * dir, cy - 1.0), 3.0, 2.0)
	_limb(B, f.lerp(Vector2(cx - hw * 0.5 * dir, cy), 0.55), Vector2(cx - hw * 0.2 * dir, cy - 9.0), 3.0, 2.0)
	_shade_limbs(B, int(cy) + 7)
	Px.paste(c, B, 0, 0)
	Plants._trunk(c, cx, int(fy), gy, 6.0, 9.0, fx - cx, sd, 0)
	_pad(c, cx - hw * 0.16 * dir, cy - 10.0, hw * 0.52, 6.0, 3, sd + 10, 0.6, dir, v == 1)
	_pad(c, cx, cy, hw, 7.5, 5, sd + 20, -0.1, dir, v == 1)
	var t := Plants._finish(c, Vector2i(int(cx), gy), Plants.SWAY_M)
	t["sh"] = [hw * 0.95, hw * 0.3, hw * 0.3]
	return t

static func _limb(B: Image, a: Vector2, b: Vector2, w0: float, w1: float) -> void:
	var n := maxi(int(a.distance_to(b) * 2.0), 2)
	for i in n + 1:
		var t := float(i) / n
		var p := a.lerp(b, t)
		var r := lerpf(w0, w1, t) * 0.5
		Px.ellipse(B, p.x, p.y, r, r, P.BARK[2])

## Bark shading for limbs drawn flat: lit left/top rim, shaded right/bottom rim, grooves; rows above
## shade_to sit in the crown's shade (one tone darker).
static func _shade_limbs(B: Image, shade_to: int) -> void:
	var src := B.duplicate() as Image
	var r := src.get_used_rect()
	for y in range(r.position.y, r.end.y):
		for x in range(r.position.x, r.end.x):
			if src.get_pixel(x, y).a < 0.5:
				continue
			var i := 2
			if Px.get_a(src, x - 1, y) < 0.5 or Px.get_a(src, x, y - 1) < 0.5:
				i = 3
			elif Px.get_a(src, x + 1, y) < 0.5 or Px.get_a(src, x, y + 1) < 0.5:
				i = 1
			elif Px.rand01(x, y / 3, 5) < 0.15:
				i = 1
			if y < shade_to:
				i -= 1
			B.set_pixel(x, y, P.BARK[clampi(i, 0, 3)])

## One flat foliage pad: n leaf clumps in a slightly domed row, underside cut flat and shaded,
## sunlit clusters on top. Laid onto `c` with a dark leaf seam.
static func _pad(c: Image, cx: float, cy: float, hw: float, ry: float, n: int, sd: int, bias: float,
		dir: float, bloom: bool) -> void:
	var L := Px.img(c.get_width(), c.get_height())
	var ramp := ACACIA_LEAF
	var rx := hw / n * 1.35 + 2.0
	var ks: Array = []
	for i in n:
		var u := (float(i) / (n - 1) - 0.5) * 2.0 * dir
		var kx := cx + u * (hw - rx * 0.8) + (Px.rand01(sd, i, 1) - 0.5) * 3.0
		var ky := cy - (1.0 - u * u) * ry * 0.35 + (Px.rand01(sd, i, 2) - 0.5) * 2.0
		ks.append(Vector2(kx, ky))
		Plants._clump(L, kx, ky, rx + 1.0, ry + 1.0, ramp, 0.0, sd + i, ramp[1], true, 6.0)
		Plants._clump(L, kx, ky, rx, ry, ramp, bias, sd + i, CLEAR, false, 6.0)
	# flat underside: cut below the base line, then a dark band
	var yb := int(cy + ry * 0.45)
	for x in L.get_width():
		for y in range(yb + 1, mini(int(cy + ry) + 3, L.get_height())):
			L.set_pixel(x, y, CLEAR)
		for y in range(yb, int(cy - ry) - 4, -1):
			if L.get_pixel(x, y).a > 0.5:
				L.set_pixel(x, y, ramp[0])
				if L.get_pixel(x, y - 1).a > 0.5:
					L.set_pixel(x, y - 1, ramp[1])
				break
	# sunlit leaf clusters along the top
	for i in ks.size():
		var k: Vector2 = ks[i]
		var mx := k.x - rx * 0.3 + (Px.rand01(sd, i, 7) - 0.5) * 4.0
		var my := k.y - ry * 0.45
		Plants._clump(L, mx + 1.0, my + 1.0, 4.0, 2.6, ramp, 0.0, sd, ramp[2], true, 4.0)
		Plants._clump(L, mx, my, 4.0, 2.6, ACACIA_HI, 0.4, sd + i + 9, CLEAR, false, 4.0, 0.0)
		if bloom:
			for j in 2:
				var bx := int(k.x + (Px.rand01(sd, i, j + 20) - 0.5) * rx * 1.4)
				var by := int(k.y - ry * 0.6 + Px.rand01(sd, j, i + 30) * ry * 0.6)
				if L.get_pixel(bx, by).a > 0.5:
					L.set_pixel(bx, by, P.FLOWER[0])
					L.set_pixel(bx + 1, by, P.WHEAT[3])
					L.set_pixel(bx, by + 1, P.WHEAT[2])
	Ch._layer_on(c, L, ramp[0])

## One termite spire: a lumpy cone of red earth, lit left, with mud ledges and rain runnels.
static func _spire(L: Image, ax: float, top: float, gy: int, hwb: float, sd: int) -> void:
	var e := RED_EARTH
	for y in range(int(top), gy + 1):
		var t := (y - top) / (gy - top)
		var hw := lerpf(2.4, hwb, pow(t, 0.7)) + (Px.noise(3, y, sd, 3.0) - 0.5) * 1.4
		var xc := ax + (Px.noise(7, y, sd, 9.0) - 0.5) * 1.6
		for x in range(floori(xc - hw), ceili(xc + hw)):
			var u := (x + 0.5 - xc) / hw
			var s := 0.62 - u * 0.5 + (0.3 if y < top + 3 else 0.0)
			var i := clampi(int(s * 4.0), 1, 4)
			# irregular mud courses: a lit lip over a shaded step every 5-9 rows
			var lip := Px.hash3(y, 0, sd) % 6 == 0
			var step := Px.hash3(y - 1, 0, sd) % 6 == 0
			if lip and u < 0.7:
				i = mini(i + 1, 4)
			elif step:
				i = maxi(i - 1, 1)
			elif Px.rand01(x, y / 4, sd) < 0.14:
				i = maxi(i - 1, 1)
			Px.put(L, x, y, e[i])

static func _termite(sd: int) -> Dictionary:
	var c := Px.img(44, 56)
	var gy := 50
	var e := RED_EARTH
	var L := Px.img(44, 56)
	_spire(L, 29.5, 26.0, gy, 6.0, sd + 1)          # back spire (right)
	Ch._layer_on(c, L, e[0])
	L = Px.img(44, 56)
	_spire(L, 21.0, 8.0, gy, 10.5, sd)              # the main tower
	# ventilation holes
	for hp in [[18, 22], [22, 31], [17, 38]]:
		Px.rect(L, hp[0], hp[1], 2, 2, P.INK_SOFT)
		Px.put(L, hp[0], hp[1] + 2, e[3])
	Ch._layer_on(c, L, e[0])
	L = Px.img(44, 56)
	_spire(L, 12.5, 33.0, gy, 5.0, sd + 2)          # small front spire (left)
	Ch._layer_on(c, L, e[0])
	# rubble skirt at the foot
	L = Px.img(44, 56)
	Px.shaded_ellipse(L, 21.0, gy - 1.5, 15.0, 3.5, e, 1, 4)
	Px.shaded_ellipse(L, 32.0, gy - 1.0, 3.0, 2.2, e, 1, 4)
	Ch._layer_on(c, L, e[0])
	return Plants._finish(c, Vector2i(21, gy), 0)

const DRY_TUFTS := [
	["....h......", "....l..h...", "..h.l..l...", "..l.lh.l.h.", ".hl.ll.lml.", ".l.mlm.lm..", "l.mlmmlmm.l",
		"lmlmmmmmmml", "lmmmmmmmmmd", "dmmmmmmmmmd"],
	["...h...", ".h.l.h.", ".l.l.l.", "hlmlmlm", "lmlmmmd", "dmmmmmd"],
	["h.....h..", "l..h..l..", "lm.l.hl.h", ".mlm.lmlm", "lmlmmmmml", "dmmmmmmmd"],
]

static func _dry_tuft(v: int) -> Dictionary:
	var c := Px.img(20, 16)
	var rows: Array = DRY_TUFTS[v]
	var w: int = (rows[0] as String).length()
	var gy := 13
	var g := SAVANNA_GRASS
	Plants._stamp(c, 10 - w / 2, gy - rows.size() + 1, rows, {"h": g[4], "l": g[3], "m": g[2], "d": g[1]})
	return Plants._finish(c, Vector2i(10, gy), Plants.SWAY_M)

# --- Zebra (40x34 cell, faces right, origin = between the hooves) ------------------------------------

const ZW := 40
const ZH := 34
const Z_ORIGIN := Vector2i(19, 31)

## One 2 px leg from the body (row 19) down to the hoof row `bot`; the hoof swings `dx` px (sheared).
static func _zleg(im: Image, x: int, near: bool, dx: int = 0, bot: int = 30) -> void:
	var L := Px.img(ZW, ZH)
	for y in range(19, bot + 1):
		var ox := roundi(dx * (y - 19) / float(bot - 19))
		for i in 2:
			var c: Color = (ZEBRA[3] if i == 0 else ZEBRA[2]) if near else ZEBRA[1]
			if posmod(y, 3) == 0 and y < bot - 1:
				c = ZEBRA_STRIPE[1] if near else ZEBRA_STRIPE[0]
			if y == bot:
				c = ZEBRA_STRIPE[0]
			L.set_pixel(x + i + ox, y, c)
	Ch._layer_on(im, L)

## q: down / chew / tail / ear / blink (graze, idle); walk adds "by" (body bob, px) and
## "legs" = [[dx, lift]] for far back, far front, near back, near front.
static func _zebra_frame(q: Dictionary) -> Image:
	var im := Px.img(ZW, ZH)
	var down: bool = q.get("down", false)
	var tail: int = q.get("tail", 0)
	var by: int = q.get("by", 0)
	var legs: Array = q.get("legs", [[0, 0], [0, 0], [0, 0], [0, 0]])
	_zleg(im, 11, false, legs[0][0], 30 - by - legs[0][1])
	_zleg(im, 23, false, legs[1][0], 30 - by - legs[1][1])
	# tail behind the rump
	var L := Px.img(ZW, ZH)
	Ch._seg(L, Vector2(9, 14), Vector2(7 + tail, 21), ZEBRA[1])
	Px.rect(L, 6 + tail, 21, 2, 3, ZEBRA_STRIPE[0])
	Ch._layer_on(im, L)
	# body: barrel + rump + shoulder, striped (vertical on the barrel, sweeping back on the rump)
	L = Px.img(ZW, ZH)
	Px.ellipse(L, 18.0, 16.5, 9.5, 5.5, ZEBRA[2])
	Px.ellipse(L, 11.5, 15.5, 4.5, 5.0, ZEBRA[2])
	Px.ellipse(L, 24.0, 16.0, 4.5, 5.5, ZEBRA[2])
	_striped(L, 17.0, 14.0, 12.0, 8.0, ZEBRA, 0, 3, func(x: int, y: int) -> bool:
		if y >= 20:
			return false
		if x < 13:
			return posmod(floori(y + (13 - x) * 0.7), 5) < 2
		return posmod(floori(x + (y - 15) * 0.45), 5) < 2)
	Ch._layer_on(im, L)
	_zleg(im, 13, true, legs[2][0], 30 - by - legs[2][1])
	_zleg(im, 25, true, legs[3][0], 30 - by - legs[3][1])
	# neck (stripes run across it) and the striped mane on its crest
	L = Px.img(ZW, ZH)
	var a := Vector2(24.0, 14.5)
	var k := Vector2(29.0, 20.0) if down else Vector2(28.0, 10.5)
	var b := Vector2(31.0, 25.0) if down else Vector2(31.0, 6.5)
	_tube(L, a, k, b, 4.0, 2.6, ZEBRA[2])
	var ax := (b - a).normalized()
	_striped(L, 26.0, 11.0, 7.0, 9.0, ZEBRA, 0, 3, func(x: int, y: int) -> bool:
		return posmod(floori(x * ax.x + y * ax.y), 4) < 2)
	Ch._layer_on(im, L)
	L = Px.img(ZW, ZH)
	var nrm := Vector2(ax.y, -ax.x) if ax.y > 0.0 else Vector2(-ax.y, ax.x)
	if nrm.y > 0.0:
		nrm = -nrm
	for i in 9:
		var p := a.lerp(k, i / 8.0).lerp(k.lerp(b, i / 8.0), i / 8.0) + nrm * 3.2
		Px.rect(L, roundi(p.x), roundi(p.y), 1, 2, ZEBRA_STRIPE[0] if i % 2 == 0 else ZEBRA[3])
	Ch._layer_on(im, L)
	# head: pale face, dark muzzle, ears, eye
	L = Px.img(ZW, ZH)
	var hc := Vector2(31.5, 25.5) if down else Vector2(32.0, 7.5)
	var mz := Vector2(33.0, 28.5) if down else Vector2(35.0, 9.5)
	Px.shaded_ellipse(L, hc.x, hc.y, 3.4, 3.0, ZEBRA, 1, 3, false, 0.6)
	Px.shaded_ellipse(L, mz.x, mz.y, 2.3, 2.0, ZEBRA_STRIPE, 0, 1, false, 0.6)
	var chew: int = q.get("chew", 0)
	if down and chew == 1:
		Px.put(L, roundi(mz.x) + 2, roundi(mz.y) + 1, SAVANNA_GRASS[3])
	var ear: int = q.get("ear", 0)
	var ex := roundi(hc.x) - 2
	var ey := roundi(hc.y) - 3
	if down:
		Px.rect(L, ex - 1, ey, 2, 2, ZEBRA[2])
		Px.put(L, ex - 2, ey, ZEBRA_STRIPE[0])
	else:
		Px.rect(L, ex, ey - 2 - ear, 2, 3, ZEBRA[2])
		Px.put(L, ex, ey - 2 - ear, ZEBRA_STRIPE[0])
	Px.rect(L, roundi(hc.x) - 2, roundi(hc.y) - 1, 1, 2, ZEBRA_STRIPE[1])
	if q.get("blink", false):
		Px.rect(L, roundi(hc.x) + 1, roundi(hc.y), 2, 1, ZEBRA_STRIPE[0])
	else:
		Px.put(L, roundi(hc.x) + 1, roundi(hc.y) - 1, P.INK)
		Px.put(L, roundi(hc.x) + 1, roundi(hc.y), P.INK)
	Ch._layer_on(im, L)
	if by != 0:
		im = _bob(im, by)
	Ch._ink(im)
	return im

## The frame moved `by` px down (negative = up); the legs were drawn to land on the ground line.
static func _bob(im: Image, by: int) -> Image:
	var sh := Px.img(im.get_width(), im.get_height())
	sh.blit_rect(im, Rect2i(0, maxi(-by, 0), im.get_width(), im.get_height() - absi(by)), Vector2i(0, maxi(by, 0)))
	return sh

# --- Grass fire (20x28, 4 frames, origin = base centre) ----------------------------------------------

const F_ORIGIN := Vector2i(11, 25)

static func _fire_frame(f: int) -> Image:
	var im := Px.img(22, 28)
	var base := 25
	var tongues := [[6.5, 12.0, 3.4, 1.7], [15.5, 14.0, 3.4, 3.1], [11.0, 20.0, 4.6, 0.0]]
	var scales := [1.0, 0.72, 0.48, 0.26]
	for tg in tongues:
		for li in 4:
			var sc: float = scales[li]
			var hh: float = tg[1] * sc * (1.0 + 0.1 * sin(f * PI * 0.5 + tg[3]))
			for y in range(base - ceili(hh), base + 1):
				var t := (base - y) / hh
				var hw: float = tg[2] * sc * pow(1.0 - t, 0.6) * minf(1.0, (t + 0.3) * 2.0)
				var sx: float = tg[0] + sin(t * 3.0 + f * PI * 0.5 + tg[3]) * 1.6 * t
				for x in range(floori(sx - hw), ceili(sx + hw)):
					Px.put(im, x, y, P.FIRE[1 + li])
	for k in 3:
		var sy := base - 18 - ((f * 3 + k * 4) % 7)
		var sx := 6 + k * 5 + (f + k) % 3
		Px.put(im, sx, sy, P.FIRE[3] if k % 2 == 0 else P.FIRE[2])
	Px.outline(im, P.FIRE[0])
	return im

# =====================================================================================================
# Savanna production art (new assets, seeds seed + 1000 .. 1999), in three blocks
# =====================================================================================================

static func _sv_build_new(s, seed: int, m: Dictionary) -> void:
	_sv_build_ground(s, seed, m)
	_sv_build_flora(s, seed, m)
	_sv_build_fauna(s, seed, m)


## --- SV BLOCK: GROUNDS + WATER (savanna_rock, savanna_coast, savanna_water) ------------------------
## Seeds seed + 1000 .. 1099.

static func _sv_build_ground(s, seed: int, m: Dictionary) -> void:
	_g(s, m, "savanna_rock", _sv_rock(seed + 1001))
	_g(s, m, "savanna_coast", _sv_coast(seed + 1002))
	_g(s, m, "savanna_water", _sv_water(seed + 1003))

## Tileable jittered-grid Voronoi on an n x n grid: per pixel the nearest cell ("id") and the gap to the
## second nearest ("gap", px), so gap < ~1 traces the joints between cells.
static func _sv_cells(seed: int, n: int, jit: float) -> Dictionary:
	var cs := float(N) / n
	var pts: Array[Vector2] = []
	for j in n:
		for i in n:
			pts.append(Vector2((i + 0.5 + (Px.rand01(i, j, seed) - 0.5) * 2.0 * jit) * cs,
				(j + 0.5 + (Px.rand01(i, j, seed + 1) - 0.5) * 2.0 * jit) * cs))
	var gap := PackedFloat32Array()
	var id := PackedInt32Array()
	gap.resize(N * N)
	id.resize(N * N)
	for y in N:
		for x in N:
			var ci := floori(x / cs)
			var cj := floori(y / cs)
			var d1 := 1e9
			var d2 := 1e9
			var best := 0
			for dj in range(-1, 2):
				for di in range(-1, 2):
					var wi := posmod(ci + di, n)
					var wj := posmod(cj + dj, n)
					var p: Vector2 = pts[wj * n + wi] + Vector2(float((ci + di - wi) * N) / n, float((cj + dj - wj) * N) / n)
					var d := p.distance_to(Vector2(x + 0.5, y + 0.5))
					if d < d1:
						d2 = d1
						d1 = d
						best = wj * n + wi
					elif d < d2:
						d2 = d
			gap[y * N + x] = d2 - d1
			id[y * N + x] = best
	return {"gap": gap, "id": id}

## Bevel a joint mask (1 = joint): a slab's top / left rim (facing the top-left light) takes `lit`,
## its bottom / right rim takes `shade`. Joint pixels are left alone.
static func _sv_bevel(im: Image, mask: PackedByteArray, lit: Color, lit_side: Color, shade: Color) -> void:
	for y in N:
		for x in N:
			if mask[y * N + x] == 1:
				continue
			if mask[posmod(y + 1, N) * N + x] == 1 or mask[y * N + posmod(x + 1, N)] == 1:
				im.set_pixel(x, y, shade)
			elif mask[posmod(y - 1, N) * N + x] == 1:
				im.set_pixel(x, y, lit)
			elif mask[y * N + posmod(x - 1, N)] == 1:
				im.set_pixel(x, y, lit_side)

## Nearest joint pixel to (x, y) within r px (wrapping), or Vector2i(-1, -1).
static func _sv_near(mask: PackedByteArray, x: int, y: int, r: int) -> Vector2i:
	for d in r + 1:
		for dy in range(-d, d + 1):
			for dx in range(-d, d + 1):
				if maxi(absi(dx), absi(dy)) == d and mask[posmod(y + dy, N) * N + posmod(x + dx, N)] == 1:
					return Vector2i(x + dx, y + dy)
	return Vector2i(-1, -1)

## Granite / laterite outcrop: rounded slabs split by joints (lit top-left rims, shaded bottom-right
## rims), weathering pits, mica glints, a little red grit and dry grass in the cracks.
static func _sv_rock(seed: int) -> Image:
	var g := GRANITE
	var sg := SAVANNA_GRASS
	var cl := _sv_cells(seed + 11, 3, 0.4)
	var gap: PackedFloat32Array = cl["gap"]
	var id: PackedInt32Array = cl["id"]
	var im := Px.img(N, N)
	var joint := PackedByteArray()
	joint.resize(N * N)
	for y in N:
		for x in N:
			var k := y * N + x
			# slab tone: tileable noise, nudged per slab so neighbouring slabs differ a little
			var v := Px.noise(x, y, seed, 9.0, N) * 0.7 + Px.noise(x, y, seed + 77, 4.5, N) * 0.3
			v += (Px.hash3(id[k], 3, seed) % 4) * 0.05 - 0.08
			im.set_pixel(x, y, g[1] if v < 0.27 else (g[2] if v < 0.64 else g[3]))
			# joints: broken in places so some slabs run together
			if gap[k] < 0.9 and Px.noise(x, y, seed + 9, 8.0, N) > 0.34:
				joint[k] = 1
				im.set_pixel(x, y, g[0])
	_sv_bevel(im, joint, g[4], g[3], g[1])
	# granite grain: dark mica flecks on the slab faces
	var st1 := func(m: Image, x: int, y: int, h: int) -> void:
		if joint[posmod(y, N) * N + posmod(x, N)] == 0 and m.get_pixel(posmod(x, N), posmod(y, N)) != g[4]:
			Terrain._wput(m, x, y, g[1])
	Terrain._scatter(im, seed + 2, 4, 0.32, st1)
	# weathering pits: shaded top-left wall, lit bottom-right wall
	var st2 := func(m: Image, x: int, y: int, h: int) -> void:
		if _sv_near(joint, x, y, 2).x >= 0:
			return
		Terrain._wput(m, x, y, g[0]); Terrain._wput(m, x + 1, y, g[1])
		Terrain._wput(m, x, y + 1, g[1]); Terrain._wput(m, x + 1, y + 1, g[3])
		if h % 3 == 0:
			Terrain._wput(m, x + 2, y, g[1]); Terrain._wput(m, x + 2, y + 1, g[2]); Terrain._wput(m, x + 2, y + 2, g[3])
	Terrain._scatter(im, seed + 3, 11, 0.6, st2)
	# mica glints
	var st3 := func(m: Image, x: int, y: int, h: int) -> void:
		if joint[posmod(y, N) * N + posmod(x, N)] == 0:
			Terrain._wput(m, x, y, g[4])
	Terrain._scatter(im, seed + 5, 6, 0.5, st3)
	# red grit washed into the joints
	var st4 := func(m: Image, x: int, y: int, h: int) -> void:
		var j := _sv_near(joint, x, y, 3)
		if j.x < 0:
			return
		Terrain._wput(m, j.x, j.y, RED_EARTH[1])
		if h % 2 == 0:
			Terrain._wput(m, j.x + 1, j.y, RED_EARTH[2])
	Terrain._scatter(im, seed + 7, 9, 0.5, st4)
	# dry grass rooted in the cracks: three blades, sunlit tips, foot in the joint
	var st5 := func(m: Image, x: int, y: int, h: int) -> void:
		var j := _sv_near(joint, x, y, 4)
		if j.x < 0:
			return
		var bx := j.x - 1
		var by := j.y - 3
		Terrain._wput(m, bx, by, sg[3] if h % 3 == 0 else sg[2]); Terrain._wput(m, bx + 2, by + 1, sg[2])
		Terrain._wput(m, bx, by + 1, sg[2]); Terrain._wput(m, bx, by + 2, sg[2]); Terrain._wput(m, bx + 1, by + 2, sg[1])
		Terrain._wput(m, bx + 2, by + 2, sg[1]); Terrain._wput(m, bx + 1, by + 3, sg[0]); Terrain._wput(m, bx, by + 3, sg[1])
	Terrain._scatter(im, seed + 8, 16, 0.35, st5)
	return im

## Waterhole shore: trampled silt, darker where it is still damp, the crust cracked into curling flakes
## where it has dried, and hoof pocks everywhere (a few still holding water).
static func _sv_coast(seed: int) -> Image:
	var s := SV_SILT
	var w := SV_WATER
	var cl := _sv_cells(seed + 21, 4, 0.4)
	var gap: PackedFloat32Array = cl["gap"]
	var im := Px.img(N, N)
	var dry := PackedByteArray()
	dry.resize(N * N)
	var crack := PackedByteArray()
	crack.resize(N * N)
	for y in N:
		for x in N:
			var k := y * N + x
			var v := Px.noise(x, y, seed, 12.0, N) * 0.7 + Px.noise(x, y, seed + 77, 6.0, N) * 0.3
			# wet / dry zones, dithered at the boundary
			var wn := Px.noise(x, y, seed + 31, 22.0, N)
			var wet := wn + (Px.bayer(x, y) - 0.5) * 0.1
			if wn < 0.31:
				# standing puddle in the trampled hollows
				dry[k] = 2
				im.set_pixel(x, y, w[1] if wn < 0.25 else w[2])
				continue
			if wet < 0.5:
				im.set_pixel(x, y, s[1] if v < 0.5 else s[2])
			else:
				im.set_pixel(x, y, s[2] if v < 0.8 else s[3])
			if wet > 0.68:
				dry[k] = 1
				if gap[k] < 0.8 and Px.noise(x, y, seed + 9, 7.0, N) > 0.3:
					crack[k] = 1
					im.set_pixel(x, y, s[0])
	_sv_bevel(im, crack, s[4], s[3], s[1])
	# puddle rims: shaded mud wall above the water, lit lip below it, a sky glint along the far edge
	for y in N:
		for x in N:
			var up := dry[posmod(y - 1, N) * N + x] == 2
			if dry[y * N + x] == 2:
				if not up:
					im.set_pixel(x, y, w[3])
			elif dry[posmod(y + 1, N) * N + x] == 2:
				im.set_pixel(x, y, s[0])
			elif up:
				im.set_pixel(x, y, s[3])
	# damp darks
	var st6 := func(m: Image, x: int, y: int, h: int) -> void:
		if dry[posmod(y, N) * N + posmod(x, N)] == 0:
			Terrain._wput(m, x, y, s[1])
	Terrain._scatter(im, seed + 6, 5, 0.4, st6)
	# loose crust flakes
	var st7 := func(m: Image, x: int, y: int, h: int) -> void:
		if dry[posmod(y, N) * N + posmod(x, N)] == 0 or crack[posmod(y, N) * N + posmod(x, N)] == 1:
			return
		Terrain._wput(m, x, y, s[4]); Terrain._wput(m, x + 1, y, s[3]); Terrain._wput(m, x + 1, y + 1, s[1])
	Terrain._scatter(im, seed + 2, 7, 0.5, st7)
	# hoof pocks in staggered pairs: shaded top wall, lit lower lip; in the damp some hold water
	var st8 := func(m: Image, x: int, y: int, h: int) -> void:
		for d in 2:
			var px := x + d * 4
			var py := y + (1 if (h >> 2) % 2 == 0 else -1) * d * 2
			var k := posmod(py, N) * N + posmod(px, N)
			if crack[k] == 1 or dry[k] == 2:
				continue
			var pool := dry[k] == 0 and (h >> (4 + d)) % 3 == 0
			Terrain._wput(m, px, py, s[0]); Terrain._wput(m, px + 1, py, s[0])
			Terrain._wput(m, px, py + 1, w[2] if pool else s[0]); Terrain._wput(m, px + 1, py + 1, w[3] if pool else s[1])
			Terrain._wput(m, px, py + 2, s[3]); Terrain._wput(m, px + 1, py + 2, s[4] if dry[k] == 1 else s[3])
	Terrain._scatter(im, seed + 4, 8, 0.4, st8)
	return im

## Deep green-teal waterhole, about #2f4e4f on the screen, so it never reads as the straw grass beside it: soft tone
## patches, long wave dashes (as Terrain._water) and floating scum.
static func _sv_water(seed: int) -> Image:
	var w := SV_WATER
	var im := Terrain._base(seed, [w[1], w[2], w[2], w[2]], [0.3, 0.55, 0.9], 16.0)
	var st9 := func(m: Image, x: int, y: int, h: int) -> void:
		var n := 4 + h % 4
		for i in n:
			Terrain._wput(m, x + i, y, w[3] if i > 0 and i < n - 1 else w[2])
			Terrain._wput(m, x + i + 1, y + 1, w[1])
	Terrain._scatter(im, seed, 10, 0.8, st9)
	var st10 := func(m: Image, x: int, y: int, h: int) -> void:
		Terrain._wput(m, x, y, w[4] if h % 3 == 0 else w[3])
		if h % 2 == 0:
			Terrain._wput(m, x + 1, y, w[3])
	Terrain._scatter(im, seed + 6, 13, 0.4, st10)
	return im

## --- END SV BLOCK: GROUNDS + WATER -----------------------------------------------------------------
## (keep this spacer so the blocks merge cleanly)
## ---------------------------------------------------------------------------------------------------


## --- SV BLOCK: FLORA + ROCKS + CROP (baobab, marula bush, kopje boulders, iron/1, sorghum) ---------
## Seeds seed + 1100 .. 1499.

static func _sv_build_flora(s, seed: int, m: Dictionary) -> void:
	for v in 2:
		var t := _sv_baobab(v, seed + 1100 + v)
		_a(s, m, "bio/savanna/baobab/%d" % v, t["img"], t["origin"])
		var sh := Plants._shadow_sprite(t["sh"][0], t["sh"][1], t["sh"][2], 1.0)
		_a(s, m, "bio/savanna/baobab/%d.shadow" % v, sh["img"], sh["origin"])
	var bb := _sv_bush(seed + 1110, true)
	_a(s, m, "bio/savanna/bush/berries", bb["img"], bb["origin"])
	var bp := _sv_bush(seed + 1110, false)
	_a(s, m, "bio/savanna/bush/picked", bp["img"], bp["origin"])
	for nm in ["bush/berries", "bush/picked"]:
		var bsh := Plants._shadow_sprite(13.0, 5.0, 3.0, 0.0)
		_a(s, m, "bio/savanna/%s.shadow" % nm, bsh["img"], bsh["origin"])
	for v in 2:
		var k := _sv_kopje(v, seed + 1120 + v * 10)
		_a(s, m, "bio/savanna/boulder/%d" % v, k["img"], k["origin"])
		var ksh := Plants._shadow_sprite(18.0, 5.5, 3.0, 0.0)
		_a(s, m, "bio/savanna/boulder/%d.shadow" % v, ksh["img"], ksh["origin"])
	var ir := _sv_iron(seed + 1140)
	_a(s, m, "bio/savanna/deposit/iron/1", ir["img"], ir["origin"])
	var ish := Plants._shadow_sprite(17.0, 4.5, 3.0, 0.0)
	_a(s, m, "bio/savanna/deposit/iron/1.shadow", ish["img"], ish["origin"])
	var sy := _sv_sorghum_young(seed + 1150)
	_a(s, m, "bio/savanna/sorghum/young", sy, Vector2i(16, sy.get_height() - 1))
	var sr := _sv_sorghum_ripe(seed + 1151)
	_a(s, m, "bio/savanna/sorghum/ripe", sr, Vector2i(16, sr.get_height() - 1))

## Baobab: fat bottle trunk with vertical bark folds, short thick root-like limbs. v0 carries sparse
## leaf clumps at the limb ends; v1 is the bare dry-season tree with twigs and hanging pods.
static func _sv_baobab(v: int, sd: int) -> Dictionary:
	var W := 96
	var H := 100
	var c := Px.img(W, H)
	var cx := 48.0
	var gy := 94
	var top := 48 + v * 4
	var B := BAOBAB
	var limbs := Px.img(W, H)
	var tips: Array[Vector2] = []
	var leafy: Array[bool] = []
	var n := 6 - v
	for i in n:
		var u := (i + 0.5) / n * 2.0 - 1.0
		var jx := (Px.rand01(sd, i, 1) - 0.5) * 6.0
		var jy := (Px.rand01(sd, i, 2) - 0.5) * 5.0
		var a := Vector2(cx + u * 5.0, top + 2.0)
		var b := Vector2(cx + u * 31.0 + jx, top - 12.0 - (1.0 - absf(u)) * 12.0 + jy)
		var k := Vector2(lerpf(a.x, b.x, 0.6), lerpf(a.y, b.y, 0.45))
		_tube(limbs, a, k, b, 3.4, 1.6, B[2])
		tips.append(b)
		leafy.append(true)
		var mid := a.lerp(k, 0.55).lerp(k.lerp(b, 0.55), 0.55)
		var side := -1.0 if u < 0.0 else 1.0
		var r := Px.rand01(sd, i, 3)
		var f := mid + Vector2(side * (7.0 + r * 3.0), -5.0 - r * 3.0)
		_tube(limbs, mid, mid.lerp(f, 0.5) + Vector2(side * 1.0, 0.0), f, 1.6, 1.0, B[2])
		tips.append(f)
		leafy.append(i % 2 == 0)
	Px.edge_light(limbs, B[3], B[1])
	var T := Px.img(W, H)
	Px.paste(T, limbs, 0, 0)
	for y in range(top, gy + 1):
		var t := float(y - top) / float(gy - top)
		var hw := 7.0 + 7.0 * sin(t * PI * 0.62) + (Px.noise(1.5, float(y), sd, 5.0) - 0.5) * 1.6
		if gy - y < 4:
			hw += float(4 - (gy - y)) * 0.8
		for x in range(floori(cx - hw) - 1, ceili(cx + hw) + 1):
			var u := (x + 0.5 - cx) / hw
			if absf(u) > 1.0:
				continue
			var tone := 3 if u < -0.35 else (2 if u < 0.25 else (1 if u < 0.7 else 0))
			var fold := fposmod(6.0 * asin(clampf(u, -1.0, 1.0)) + Px.noise(float(x), float(y), sd + 7, 6.0) * 1.2, 3.0)
			if fold < 0.5:
				tone -= 1
			if v == 0 and y < top + 2 + Px.hash3(x, sd, 11) % 3:
				tone -= 1
			if tone == 3 and u > -0.8 and u < -0.45 and Px.rand01(x, y, sd + 9) < 0.14:
				tone = 4
			elif tone >= 2 and Px.rand01(x, y, sd + 9) < 0.03:
				tone = 4
			T.set_pixel(x, y, B[clampi(tone, 0, 4)])
	Ch._layer_on(c, T, B[0])
	if v == 0:
		var Lf := Px.img(W, H)
		for i in tips.size():
			if not leafy[i]:
				continue
			var p: Vector2 = tips[i]
			var rx := 5.5 + Px.rand01(sd, i, 5) * 2.0
			var ry := 3.8 + Px.rand01(sd, i, 6) * 1.5
			Plants._clump(Lf, p.x, p.y, rx + 1.0, ry + 1.0, ACACIA_LEAF, 0.0, sd + i, ACACIA_LEAF[1], true, 4.0)
			Plants._clump(Lf, p.x, p.y, rx, ry, ACACIA_LEAF, 0.2, sd + i, CLEAR, false, 4.0)
			Plants._clump(Lf, p.x - 1.5, p.y - 2.0, rx * 0.55, ry * 0.55, ACACIA_HI, 0.4, sd + i + 20, CLEAR, true, 3.0, 0.0)
		Ch._layer_on(c, Lf, ACACIA_LEAF[0])
	else:
		var Tw := Px.img(W, H)
		for i in tips.size():
			var p: Vector2 = tips[i]
			for j in 2:
				var ang := -PI / 2.0 + (j - 0.5) * 1.1 + (Px.rand01(sd, i, 10 + j) - 0.5) * 0.3
				var ln := 4.0 + Px.rand01(sd, i, 20 + j) * 3.0
				Ch._seg(Tw, p, p + Vector2(cos(ang), sin(ang)) * ln, B[1])
			var uu := (floori(i / 2.0) + 0.5) / n * 2.0 - 1.0
			if i % 2 == 1 or absf(uu) > 0.5:
				var px := roundi(p.x) + (1 if Px.hash3(sd, i, 31) % 2 == 0 else -1)
				var py := roundi(p.y) + 1
				var sl := 3 + Px.hash3(sd, i, 30) % 3
				for yy in sl:
					Px.put(Tw, px, py + yy, B[1])
				var pt := py + sl
				Px.put(Tw, px, pt, B[4]); Px.put(Tw, px + 1, pt, B[3])
				Px.put(Tw, px, pt + 1, B[3]); Px.put(Tw, px + 1, pt + 1, B[2])
				Px.put(Tw, px, pt + 2, B[3]); Px.put(Tw, px + 1, pt + 2, B[2])
				Px.put(Tw, px, pt + 3, B[2]); Px.put(Tw, px + 1, pt + 3, B[1])
		Ch._layer_on(c, Tw, B[0])
	var out := Plants._finish(c, Vector2i(int(cx), gy), Plants.SWAY_M)
	out["sh"] = [27.0 - 2.0 * v, 7.0, 5.0]
	return out

## Marula: a copy of Plants._bush in ACACIA_LEAF, lifted onto a short bark stub, with yellow MARULA
## fruit (or the picked marks).
static func _sv_bush(sd: int, fruit: bool) -> Dictionary:
	var c := Px.img(48, 40)
	var cx := 24.0
	var gy := 30
	var L := ACACIA_LEAF
	var lift := 4.0
	Px.rect(c, int(cx) - 1, gy - 7, 3, 8, P.BARK[2])
	Px.rect(c, int(cx) - 1, gy - 7, 1, 8, P.BARK[3])
	Px.rect(c, int(cx) + 1, gy - 7, 1, 8, P.BARK[1])
	Px.put(c, int(cx) - 2, gy, P.BARK[2])
	Px.put(c, int(cx) + 2, gy, P.BARK[1])
	var parts := [[-6.0, -10.0, 6.5, 0.35], [6.0, -11.0, 6.5, 0.3], [0.0, -14.0, 6.5, 0.55],
		[-8.0, -5.0, 5.5, -0.25], [8.5, -5.0, 5.5, -0.45], [0.5, -6.0, 7.5, -0.15]]
	for i in parts.size():
		var p: Array = parts[i]
		var px: float = cx + p[0]
		var py: float = gy + p[1] - lift
		var pr: float = p[2]
		Plants._clump(c, px, py, pr + 1.0, pr * 0.85 + 1.0, L, 0.0, sd + i, L[1], true, 4.0)
		Plants._clump(c, px, py, pr, pr * 0.85, L, p[3], sd + i, CLEAR, false, 4.0)
		var a := -2.3
		Plants._clump(c, px + cos(a) * pr * 0.4 + 1.0, py + sin(a) * pr * 0.4 + 1.0, 2.6, 2.2, L, 0.0, sd, L[2], true, 4.0)
		Plants._clump(c, px + cos(a) * pr * 0.4, py + sin(a) * pr * 0.4, 2.6, 2.2, L, p[3] + 1.2, sd + i, CLEAR, false, 4.0, 0.0)
	var spots := [[-8, -12], [3, -16], [6, -9], [-3, -6], [9, -4], [-10, -4], [2, -11]]
	for i in spots.size():
		var bx: int = int(cx) + spots[i][0]
		var by: int = gy + spots[i][1] - int(lift)
		if fruit:
			_sv_fruit(c, bx, by)
			_sv_fruit(c, bx + 2, by + 1)
			if i % 2 == 0:
				_sv_fruit(c, bx, by + 2)
		else:
			c.set_pixel(bx + 1, by + 1, L[0])
			c.set_pixel(bx + 2, by + 2, L[1])
	return Plants._finish(c, Vector2i(int(cx), gy), 0)

## One 2x2 marula fruit (as Plants._berry): pale lit corner, deep corner, a dark leaf rim below and
## to the right so the fruit still reads when a variant turns MARULA green.
static func _sv_fruit(im: Image, x: int, y: int) -> void:
	Px.put(im, x, y, MARULA[3])
	Px.put(im, x + 1, y, MARULA[2])
	Px.put(im, x, y + 1, MARULA[2])
	Px.put(im, x + 1, y + 1, MARULA[1])
	Px.tint(im, x, y + 2, ACACIA_LEAF[0])
	Px.tint(im, x + 1, y + 2, ACACIA_LEAF[0])
	Px.tint(im, x + 2, y + 1, ACACIA_LEAF[1])

## Granite kopje: rounded faceted boulders stacked into a little tor, dry grass tufts at the foot.
const SV_TUFT_S := ["h.h", "lml", "dmm"]
const SV_TUFT_L := [".h..h", "hl.lm", "lmlmm", "dmmmd"]

static func _sv_kopje(v: int, sd: int) -> Dictionary:
	var c := Px.img(56, 44)
	var cx := 28.0
	var gy := 38
	var G := GRANITE
	if v == 0:
		_frock(c, cx + 10.0, gy, 8.0, 6.0, sd + 1, G)
		_frock(c, cx - 4.0, gy, 13.0, 9.5, sd, G)
		_frock(c, cx - 1.0, gy - 15, 7.0, 6.0, sd + 2, G)
		_frock(c, cx + 14.0, gy, 4.0, 3.0, sd + 3, G)
	else:
		_frock(c, cx + 6.0, gy, 9.0, 14.0, sd + 1, G)
		_frock(c, cx - 5.0, gy, 10.0, 10.0, sd, G)
		_frock(c, cx - 16.0, gy, 4.5, 3.5, sd + 2, G)
		_frock(c, cx + 16.0, gy, 5.0, 4.0, sd + 3, G)
	var SG := SAVANNA_GRASS
	var pal := {"h": SG[4], "l": SG[3], "m": SG[2], "d": SG[1]}
	var tufts: Array = [[-16, 1], [3, 0], [17, 1]] if v == 0 else [[-11, 1], [1, 0], [11, 0]]
	for tf in tufts:
		var rows: Array = SV_TUFT_L if int(tf[1]) == 1 else SV_TUFT_S
		var tw: int = (rows[0] as String).length()
		Plants._stamp(c, int(cx) + int(tf[0]) - tw / 2, gy - rows.size(), rows, pal)
	return Plants._finish(c, Vector2i(int(cx), gy), 0)

## Iron outcrop, the sibling of deposit/iron/0: big rock on the right, a vein of ore across it.
static func _sv_iron(sd: int) -> Dictionary:
	var c := Px.img(48, 32)
	var cx := 24.0
	var gy := 27
	_frock(c, cx - 9.0, gy, 7.0, 5.0, sd + 50, IRONSTONE)
	_frock(c, cx + 3.0, gy - 1, 11.0, 7.5, sd, IRONSTONE)
	_frock(c, cx + 13.5, gy, 4.0, 3.0, sd + 60, IRONSTONE)
	var ore := [P.METAL[1], P.METAL[2], P.METAL[3], P.METAL[4]]
	for i in 9:
		Px.tint(c, int(cx) - 3 + i, gy - 6 - i / 3, ore[0])
	var spots := [[-11, -6], [-1, -12], [5, -8], [8, -12], [-4, -5], [12, -4]]
	for sp in spots:
		var x := int(cx) + int(sp[0])
		var y := gy + int(sp[1])
		Px.tint(c, x + 1, y, ore[3]); Px.tint(c, x + 2, y, ore[2])
		Px.tint(c, x, y + 1, ore[2]); Px.tint(c, x + 1, y + 1, ore[2]); Px.tint(c, x + 2, y + 1, ore[1])
		Px.tint(c, x + 1, y + 2, ore[1]); Px.tint(c, x + 2, y + 2, ore[0])
	Px.tint(c, int(cx), gy - 12, P.WHITE)
	return Plants._finish(c, Vector2i(int(cx), gy), 0)

## Sorghum: broad arching sprouts (young); tall stalks with red-brown seed heads (ripe).
## Same layout as the wheat crop: 4 rows x 5 plants, 8 px pitch, odd rows offset 4.
const SV_SG_L := ["..H..", "H.L..", ".LS.M", "..SMM", ".MS..", "..S.."]
const SV_SG_S := [".H..", "HL.M", ".SM.", ".S.."]
const SV_HEAD := [".3.", "332", "322", "321", "221", ".1."]

static func _sv_sorghum_young(sd: int) -> Image:
	var im := Px.img(32, 34)
	var lf := SORGHUM_LEAF
	var pal := {"H": lf[3], "L": lf[2], "M": lf[1], "S": lf[2]}
	for row in 4:
		var by := 9 + row * 8
		var off := 4 if row % 2 == 1 else 0
		for k in 5:
			var bx := off + k * 8 - 4
			var big := Px.hash3(sd, row, k % 4) % 3 != 0
			var rows: Array = SV_SG_L if big else SV_SG_S
			var sw: int = (rows[0] as String).length()
			Plants._stamp(im, bx - sw / 2, by - rows.size(), rows, pal)
	Plants._outline(im)
	return im

static func _sv_sorghum_ripe(sd: int) -> Image:
	var im := Px.img(32, 44)
	for row in 4:
		var by := 18 + row * 8
		var off := 4 if row % 2 == 1 else 0
		for k in 5:
			_sv_sorghum_stalk(im, off + k * 8 - 4, by, Px.hash3(sd, row, k % 4))
	Plants._outline(im)
	return im

## One sorghum plant in an 8 px cell: a 2 px stalk (lit left), two arching leaves, a dense
## 3 x 6 seed head lit from the top-left, a dark foot.
static func _sv_sorghum_stalk(im: Image, x: int, by: int, hs: int) -> void:
	var lf := SORGHUM_LEAF
	var t := by - 16 - (hs & 1)
	for y in range(t + 5, by + 1):
		Px.put(im, x + 3, y, lf[2])
		Px.put(im, x + 4, y, lf[1])
	Px.put(im, x + 2, by - 5, lf[2]); Px.put(im, x + 1, by - 6, lf[3]); Px.put(im, x, by - 5, lf[2])
	Px.put(im, x + 5, by - 9, lf[1]); Px.put(im, x + 6, by - 10, lf[2]); Px.put(im, x + 7, by - 9, lf[1])
	for r in SV_HEAD.size():
		var row: String = SV_HEAD[r]
		for i in row.length():
			if row[i] != ".":
				Px.put(im, x + 2 + i, t + r, SORGHUM_HEAD[int(row[i])])
	Px.put(im, x + 3, by, lf[0]); Px.put(im, x + 4, by, lf[0])

## --- END SV BLOCK: FLORA + ROCKS + CROP ------------------------------------------------------------
## (keep this spacer so the blocks merge cleanly)
## ---------------------------------------------------------------------------------------------------


## --- SV BLOCK: CREATURES + FX (zebra/walk, hyena idle + walk, fireline) ----------------------------
## Seeds seed + 1500 .. 1999.

## Walk cycle shared by the zebra and the hyena: diagonal leg pairs A (far back + near front) and B
## (far front + near back), [dx, lift] per frame; B runs three frames behind A; the body rises 1 px
## at mid-stance.
const SV_WALK_ADX := [2, 0, -2, -1, 1, 2]
const SV_WALK_ALIFT := [0, 0, 0, 1, 2, 1]
const SV_WALK_BDX := [-1, 1, 2, 2, 0, -2]
const SV_WALK_BLIFT := [1, 2, 1, 0, 0, 0]
const SV_WALK_BOB := [0, -1, 0, 0, -1, 0]

static func _sv_build_fauna(s, seed: int, m: Dictionary) -> void:
	var fr: Array = []
	for i in 6:
		var a := [SV_WALK_ADX[i], SV_WALK_ALIFT[i]]
		var b := [SV_WALK_BDX[i], SV_WALK_BLIFT[i]]
		fr.append(_zebra_frame({"by": SV_WALK_BOB[i], "legs": [a, b, b, a], "tail": [0, -1, -2, -2, -1, 0][i]}))
	_an(s, m, "bio/savanna/zebra/walk", fr, 10.0, true, Z_ORIGIN)
	fr = []
	for i in 4:
		fr.append(_sv_hyena_frame(seed + 1520, {"ear": 1 if i == 2 else 0, "tail": [0, 1, 1, 0][i], "blink": i == 3}))
	_an(s, m, "bio/savanna/hyena/idle", fr, 6.0, true, SV_HY_ORIGIN)
	fr = []
	for i in 6:
		var a := [SV_WALK_ADX[i], SV_WALK_ALIFT[i]]
		var b := [SV_WALK_BDX[i], SV_WALK_BLIFT[i]]
		# the head rides 1 px lower than the bob on the push-off frames: it never jumps more than 1 px
		fr.append(_sv_hyena_frame(seed + 1520, {"by": SV_WALK_BOB[i], "legs": [a, b, b, a],
			"tail": [0, 1, 1, 0, 1, 1][i], "hy": 18.0 + [0, 1, 1, 0, 1, 1][i]}))
	_an(s, m, "bio/savanna/hyena/walk", fr, 10.0, true, SV_HY_ORIGIN)
	fr = []
	for f in 6:
		fr.append(_sv_fireline_frame(seed + 1700, f))
	_an(s, m, "bio/savanna/fireline", fr, 8.0, true, SV_FL_ORIGIN)

# --- Spotted hyena (38x30; idle + walk; origin = foot centre on the ground line) ---------------------

const SV_HY_W := 38
const SV_HY_H := 30
const SV_HY_FOOT := 26
const SV_HY_ORIGIN := Vector2i(17, 27)

## Topmost opaque row of column x, or -1.
static func _sv_hy_top(im: Image, x: int) -> int:
	for y in im.get_height():
		if Px.get_a(im, x, y) > 0.5:
			return y
	return -1

## One 2 px leg from `top` down to the paw row `bot`; the paw swings `dx` px (sheared); spotted.
static func _sv_hy_leg(im: Image, x: int, top: int, near: bool, dx: int, bot: int) -> void:
	var L := Px.img(SV_HY_W, SV_HY_H)
	for y in range(top, bot + 1):
		var ox := roundi(dx * (y - top) / float(maxi(bot - top, 1)))
		for i in 2:
			var c: Color = (HYENA[2] if i == 0 else HYENA[1]) if near else (HYENA[1] if i == 0 else HYENA[0])
			if y > top + 1 and y < bot - 1 and posmod(y + x, 3) == 0 and i == posmod(y, 2):
				c = HYENA_SPOT[1] if near else HYENA_SPOT[0]
			if y == bot:
				c = HYENA_SPOT[0]
			Px.put(L, x + i + ox, y, c)
	Px.put(L, x + 2 + dx, bot, HYENA_SPOT[0])
	Ch._layer_on(im, L)

## q: ear / tail / blink / hy (head centre row; 17 idle, 18-19 walking); walk adds "by" and "legs" =
## [[dx, lift]] for far back, far front, near back, near front (as _zebra_frame).
## High withers sloping to a low rump, dark crest, thick neck reaching down to a low head with round
## ears and a long dark muzzle; 2 px spots on the coat and legs.
static func _sv_hyena_frame(sd: int, q: Dictionary) -> Image:
	var im := Px.img(SV_HY_W, SV_HY_H)
	var by: int = q.get("by", 0)
	var tail: int = q.get("tail", 0)
	var hy: float = q.get("hy", 17.0)
	var ear: int = q.get("ear", 0)
	var legs: Array = q.get("legs", [[0, 0], [0, 0], [0, 0], [0, 0]])
	_sv_hy_leg(im, 8, 18, false, legs[0][0], SV_HY_FOOT - by - legs[0][1])
	_sv_hy_leg(im, 20, 17, false, legs[1][0], SV_HY_FOOT - by - legs[1][1])
	# short tail with a dark brush
	var L := Px.img(SV_HY_W, SV_HY_H)
	Ch._seg(L, Vector2(7, 15), Vector2(5 + tail, 19), HYENA[1])
	Px.rect(L, 4 + tail, 19, 2, 2, HYENA_SPOT[0])
	Ch._layer_on(im, L)
	# body + neck as one mass: straight back sloping up from the rump to the withers
	L = Px.img(SV_HY_W, SV_HY_H)
	for x in range(7, 22):
		var t := roundi(15.0 - (x - 7) * 0.3)
		Px.rect(L, x, t, 1, 19 - t, HYENA[2])
	Px.ellipse(L, 9.5, 17.5, 3.8, 3.6, HYENA[2])
	Px.ellipse(L, 15.0, 16.8, 6.5, 3.6, HYENA[2])
	Px.ellipse(L, 20.5, 14.8, 4.4, 4.6, HYENA[2])
	Px.ellipse(L, 22.5, 17.0, 3.0, 3.5, HYENA[2])
	_tube(L, Vector2(20.5, 13.0), Vector2(25.0, hy - 3.0), Vector2(27.5, hy - 1.0), 3.4, 2.6, HYENA[2])
	Ch._shade_blob(L, 13.0, 12.5, 11.0, 7.5, HYENA, 1, 3)
	var src := L.duplicate() as Image
	# 2 px spots on a staggered grid, only where the coat surrounds them
	var j := 0
	for sy in range(14, 20, 2):
		for sx in range(6 + (j % 2) * 2, 21, 4):
			var x := sx + Px.hash3(sx, sy, sd) % 2
			var ok := true
			for ddx in range(-1, 3):
				for ddy in range(-1, 2):
					if Px.get_a(src, x + ddx, sy + ddy) < 0.5:
						ok = false
			if not ok:
				continue
			for i in 2:
				var c := src.get_pixel(x + i, sy)
				var lit := c.is_equal_approx(HYENA[2]) or c.is_equal_approx(HYENA[3])
				L.set_pixel(x + i, sy, HYENA_SPOT[1] if lit else HYENA_SPOT[0])
		j += 1
	# dark crest along the back and neck, thicker over the shoulders
	for x in range(14, 28):
		var y := _sv_hy_top(src, x)
		if y >= 0:
			L.set_pixel(x, y, HYENA_SPOT[1])
			if x >= 19 and x % 2 == 0:
				L.set_pixel(x, y + 1, HYENA_SPOT[1])
	Ch._layer_on(im, L)
	_sv_hy_leg(im, 10, 18, true, legs[2][0], SV_HY_FOOT - by - legs[2][1])
	_sv_hy_leg(im, 22, 17, true, legs[3][0], SV_HY_FOOT - by - legs[3][1])
	# round ears standing clear of the crest (far ear dark, near ear mid-tone with a dark inner)
	L = Px.img(SV_HY_W, SV_HY_H)
	Px.ellipse(L, 28.0, hy - 5.0 - ear, 1.5, 1.9, HYENA[1])
	Ch._layer_on(im, L)
	L = Px.img(SV_HY_W, SV_HY_H)
	Px.ellipse(L, 30.2, hy - 5.2 - ear, 1.7, 2.1, HYENA[2])
	Px.put(L, 30, roundi(hy - 5.2 - ear), HYENA_SPOT[1])
	Px.put(L, 30, roundi(hy - 4.2 - ear), HYENA_SPOT[1])
	Ch._layer_on(im, L)
	# head: pale brow and cheek, long dark muzzle, nose, eye
	L = Px.img(SV_HY_W, SV_HY_H)
	Px.shaded_ellipse(L, 30.0, hy, 3.4, 2.9, HYENA, 1, 3, false, 0.6)
	Px.shaded_ellipse(L, 33.4, hy + 0.9, 2.8, 1.8, HYENA_SPOT, 0, 1, false, 0.6)
	Px.put(L, 36, roundi(hy), P.INK)
	if q.get("blink", false):
		Px.rect(L, 30, roundi(hy) - 1, 2, 1, HYENA_SPOT[0])
	else:
		Px.put(L, 30, roundi(hy) - 1, P.INK)
	# heavy dark brow running into the muzzle: the low, hard predator stare
	Px.put(L, 29, roundi(hy) - 2, HYENA_SPOT[1])
	Px.put(L, 30, roundi(hy) - 2, HYENA_SPOT[1])
	Px.put(L, 31, roundi(hy) - 1, HYENA_SPOT[1])
	Ch._layer_on(im, L)
	if by != 0:
		im = _bob(im, by)
	Ch._ink(im)
	return im

# --- Grass fire front (80x30, 6 frames, origin = base centre; loops on a 6-frame phase) ----------------

const SV_FL_W := 80
const SV_FL_H := 30
const SV_FL_ORIGIN := Vector2i(40, 27)

## A burning edge: a glowing ember line along the base and eleven flame tongues (four nested FIRE
## tones each, dithered tips) whose heights and sway run on one 6-frame cycle; sparks rise and respawn.
static func _sv_fireline_frame(sd: int, f: int) -> Image:
	var im := Px.img(SV_FL_W, SV_FL_H)
	var base := 27
	var ph := f * TAU / 6.0
	for x in range(2, 78):
		Px.put(im, x, base, P.FIRE[2] if Px.hash3(x, f, sd + 2) % 3 == 0 else P.FIRE[1])
		if Px.hash3(x, f, sd + 3) % 5 == 0:
			Px.put(im, x, base - 1, P.FIRE[3])
	var scales := [1.0, 0.72, 0.48, 0.26]
	for li in 4:
		for k in 11:
			var tx := 4 + k * 7.2
			var hs := Px.hash3(k, 7, sd + 1)
			var hh0: float = 9 + hs % 9
			if k == 0 or k == 10:
				hh0 *= 0.6
			var p := ((hs >> 4) % 628) / 100.0
			var hk := hh0 * (0.8 + 0.25 * sin(ph + p))
			var w0 := 2.6 + ((hs >> 8) % 3) * 0.5
			var sc: float = scales[li]
			var hh := hk * sc
			for y in range(base - ceili(hh), base + 1):
				var t := (base - y) / hh
				if t >= 1.0:
					continue
				var hw := w0 * sc * pow(1.0 - t, 0.6) * minf(1.0, (t + 0.3) * 2.0)
				var sx := tx + sin(t * 3.0 + ph + p) * 1.6 * t
				for x in range(floori(sx - hw), ceili(sx + hw)):
					if t > 0.85 and Px.bayer(x, y) < 0.5:
						continue
					Px.put(im, x, y, P.FIRE[1 + li])
	for k in 6:
		var sy := base - 16 - ((f * 2 + k * 5) % 12)
		var sx := 6 + k * 13 + (f + k) % 3
		Px.put(im, sx, sy, P.FIRE[3] if k % 2 == 0 else P.FIRE[2])
	Px.outline(im, P.FIRE[0])
	return im

## --- END SV BLOCK: CREATURES + FX ------------------------------------------------------------------

# =====================================================================================================
# Savanna panel
# =====================================================================================================

## Centre line (tile y) of the dry stream at column x: meanders along the bottom of the 2x view,
## runs down to the south-west and up to the north-east outside it.
static func _bed_y(x: int) -> float:
	var y := 21.2 + 1.1 * sin(x * 0.6 + 0.5)
	if x < 11:
		y += (11 - x) * 0.55
	elif x > 20:
		y -= (x - 20) * 0.8
	return y


static func _savanna() -> Dictionary:
	var g := {
		".": ["savanna_grass", 6.0, 6.0, 5.0, SAVANNA_GRASS[0]],
		"e": ["savanna_earth", 4.0, 3.0, 3.0, RED_EARTH[0]],
		"m": ["savanna_bed", 2.0, 3.0, 2.0, DRY_MUD[0]],
		"b": ["savanna_ash", 5.0, 4.0, 4.0, ASH[0]],
		"r": ["savanna_rock", 3.0, 4.0, 3.0, GRANITE[0]],
		"c": ["savanna_coast", 1.0, 4.0, 3.0, SV_SILT[0]],
		"~": ["savanna_water", 0.0, 0.0, 0.0, SV_WATER[0]],
		"F": ["farmland", 5.0, 2.0, 1.0, P.FARMLAND[0]],
	}
	var m := Hub.grid(".")
	var patches := [[12.9, 17.5, 1.25, 0.95],[5.0, 8.0, 2.5, 1.8], [26.0, 25.0, 2.8, 2.0], [8.0, 31.0, 2.2, 1.6],
		[27.0, 5.0, 2.0, 1.5], [21.0, 30.0, 1.8, 1.4], [3.0, 19.0, 1.6, 2.4], [17.0, 7.0, 2.0, 1.4]]
	for i in patches.size():
		var pt: Array = patches[i]
		Hub.blob(m, pt[0], pt[1], pt[2], pt[3], "e", 20 + i, 0.35)
	# dry stream: one tile wide (two where it bends), each column joined to the last; bare earth only
	# in a few spots along its banks
	var prev := roundi(_bed_y(0) - 0.5)
	for x in Hub.MAP_W:
		var yc := roundi(_bed_y(x) - 0.5)
		for y in range(mini(prev, yc), maxi(prev, yc) + 1):
			Hub.put(m, x, y, "m")
		if Px.noise(x, 0, 31, 3.0) > 0.62:
			Hub.put(m, x, yc + 1, "m")
		for dy in [-1, 1, 2]:
			if Hub.at(m, x, yc + dy) == "." and Px.rand01(x, yc + dy, 33) < 0.12:
				Hub.put(m, x, yc + dy, "e")
		prev = yc
	# burnt corner (top-left) where a grass fire is moving through
	for y in Hub.MAP_H:
		for x in Hub.MAP_W:
			if x + y * 0.9 < 9.5 + Px.noise(x, y, 41, 3.0) * 3.0:
				Hub.put(m, x, y, "b")
	# waterhole (north-east) where the stream ends: a trampled mud shore all the way round the water
	Hub.blob(m, 25.5, 11.8, 4.4, 3.2, "c", 61)
	Hub.blob(m, 25.5, 11.8, 3.0, 2.0, "~", 62, 0.25)
	for y in Hub.MAP_H:
		for x in Hub.MAP_W:
			if m[y][x] != "~":
				continue
			for dy in range(-1, 2):
				for dx in range(-1, 2):
					var ch: String = Hub.at(m, x + dx, y + dy)
					if ch != "" and ch != "~" and ch != "c":
						Hub.put(m, x + dx, y + dy, "c")
	# granite outcrops (kopjes) west and south-east, and a small sorghum farm in the south-west
	Hub.blob(m, 3.5, 13.0, 2.0, 1.6, "r", 63)
	Hub.blob(m, 29.0, 31.0, 2.4, 1.8, "r", 64)
	for y in range(32, 35):
		for x in range(3, 7):
			Hub.put(m, x, y, "F")
	var o: Array = []
	# --- hand-laid 2x view ---
	o.append(Hub.obj("bio/savanna/acacia/0", 17.7, 16.55, false, true))
	o.append(Hub.obj("bio/savanna/termite", 12.95, 17.75))
	o.append(Hub.obj("bio/savanna/deposit/iron/0", 13.9, 20.25))
	for z in [["graze", 15.3, 18.75, false], ["idle", 17.45, 19.3, true], ["graze", 16.4, 20.25, true]]:
		o.append(Hub.obj("bio/savanna/zebra/" + z[0], z[1], z[2], z[3]))
		o.append(Hub.obj("shadow/m", z[1], z[2]))
	# two hyenas stalking down on the herd from the top-left, and a berry bush behind the acacia
	for hy in [["walk", 14.6, 16.2], ["idle", 13.6, 15.3]]:
		o.append(Hub.obj("bio/savanna/hyena/" + hy[0], hy[1], hy[2]))
		o.append(Hub.obj("shadow/m", hy[1], hy[2]))
	o.append(Hub.obj("bio/savanna/bush/berries", 18.9, 18.2))
	# --- the rest of the map ---
	# at the waterhole: two zebras walking in to drink, one drinking, two hyenas watching from the far bank
	for z in [["walk", 19.6, 10.8, false], ["walk", 18.4, 11.6, false], ["graze", 21.7, 12.5, false],
			["hyena/walk", 23.3, 8.9, true], ["hyena/idle", 24.6, 8.4, true]]:
		var nm: String = z[0]
		o.append(Hub.obj("bio/savanna/" + (nm if nm.begins_with("hyena") else "zebra/" + nm), z[1], z[2], z[3]))
		o.append(Hub.obj("shadow/m", z[1], z[2]))
	for b in [[21.5, 7.5, false], [9.5, 12.5, true], [12.5, 33.0, false]]:
		o.append(Hub.obj("bio/savanna/baobab/%d" % (1 if b[2] else 0), b[0], b[1], b[2], true))
	# kopje boulders and the odd ironstone outcrop on the granite, never on the same tile
	for y in Hub.MAP_H:
		for x in Hub.MAP_W:
			if m[y][x] != "r":
				continue
			var h := Px.hash3(x, y, 54)
			var bx := x * TILE + 10 + h % 12
			var by := y * TILE + 20 + (h >> 4) % 8
			if Px.rand01(x, y, 54) < 0.4:
				o.append(["bio/savanna/boulder/%d" % ((h >> 8) % 2), bx, by, (h >> 9) % 2 == 0, false])
			elif Px.rand01(x, y, 57) < 0.25:
				o.append(["bio/savanna/deposit/iron/1", bx, by, (h >> 9) % 2 == 0, false])
	# sorghum rows on the farm: ripe at the back, young at the front
	for y in range(32, 35):
		for x in range(3, 7):
			o.append(["bio/savanna/sorghum/" + ("young" if y == 34 else "ripe"), x * TILE + 16, y * TILE + 31, false, false])
	Hub.scatter(m, ".", ["bio/savanna/acacia/0", "bio/savanna/acacia/1"], 0.045, 51, o, true, TREE_SKIP)
	Hub.scatter(m, "e", ["bio/savanna/termite"], 0.1, 52, o)
	Hub.scatter(m, "e", ["bio/savanna/deposit/iron/0"], 0.05, 53, o)
	Hub.scatter(m, ".", ["bio/savanna/bush/berries", "bio/savanna/bush/picked"], 0.02, 56, o)
	for hd in [[6.5, 15.0], [24.5, 29.0], [27.0, 17.5], [9.0, 25.5]]:
		for j in 3:
			var zx: float = hd[0] + [0.0, 1.3, -0.9][j]
			var zy: float = hd[1] + [0.0, 0.6, 1.2][j]
			o.append(Hub.obj("bio/savanna/zebra/" + ["graze", "idle", "graze"][j], zx, zy, j == 1))
			o.append(Hub.obj("shadow/m", zx, zy))
	# the fire front: a burning strip along the grass edge of the burn every third row
	for y in range(1, Hub.MAP_H, 3):
		for x in range(1, Hub.MAP_W):
			if m[y][x] == "." and m[y][x - 1] == "b":
				o.append(["bio/savanna/fireline", x * TILE + 8, y * TILE + 24, false, false])
				break
	# fire line on the grass side of the burn
	for y in Hub.MAP_H:
		for x in Hub.MAP_W:
			if m[y][x] != "." or not (Hub.at(m, x - 1, y) == "b" or Hub.at(m, x, y - 1) == "b"):
				continue
			var h := Px.hash3(x, y, 71)
			o.append(["bio/savanna/fire", x * TILE + 8 + h % 8, y * TILE + 14 + (h >> 4) % 6, h % 2 == 0, false])
			if h % 3 != 0:
				o.append(["bio/savanna/fire", x * TILE + 22 + (h >> 7) % 6, y * TILE + 28, (h >> 3) % 2 == 0, false])
	# dry tufts everywhere on the grass, a few on bare earth
	for y in Hub.MAP_H:
		for x in Hub.MAP_W:
			var ch: String = m[y][x]
			if ch != "." and ch != "e":
				continue
			var h := Px.hash3(x, y, 99)
			if Px.rand01(x, y, 7) < (0.42 if ch == "." else 0.08):
				o.append(["bio/savanna/tuft/%d" % (h % 3), x * TILE + 4 + h % 24, y * TILE + 8 + (h >> 5) % 22, h % 2 == 0, true])
	return {"id": "savanna", "title": "Savanna", "tag": "start planet", "grounds": g, "map": Hub.rows(m), "objects": o,
		"water": "~", "shallow": SV_WATER[3], "foam": SV_WATER[4]}

# #####################################################################################################
# END SAVANNA
# #####################################################################################################

# #####################################################################################################
# DESERT (lane dry-desert edits only between this banner and "END DESERT")
# #####################################################################################################

# --- Ramps (a later lane moves these into palette.gd) ---
const DUNE := [Color("#8a4f4c"), Color("#bd7350"), Color("#dc9a62"), Color("#f0c07e"), Color("#fbe2a8")]
const DUNE_LEE := Color("#cc8658")   # soft ripple shadow, between DUNE[1] and DUNE[2]
const HARDPAN :=[Color("#7d5a5c"), Color("#ad8574"), Color("#d2ae8e"), Color("#ecd3ad")]
const SANDSTONE := [Color("#3d2338"), Color("#6c3442"), Color("#9a4c46"), Color("#c47252"), Color("#e39d6b")]
const CACTUS := [Color("#1d3540"), Color("#27584e"), Color("#387c58"), Color("#5ca263"), Color("#9ecb7a")]
const PALM_BARK := [Color("#33232f"), Color("#553a3c"), Color("#7d5a4a"), Color("#a37f5f"), Color("#c7a67c")]
const DATE := [Color("#4e1f2e"), Color("#8a3434"), Color("#c25a35"), Color("#e8914a")]
const CAMEL := [Color("#43293a"), Color("#6e4a45"), Color("#98735a"), Color("#bf9a74"), Color("#e0c39a")]
const CHITIN_DRY := [Color("#24182a"), Color("#3e2834"), Color("#633d3a"), Color("#8f5a44")]
const MALACHITE := [Color("#1e4a4c"), Color("#2f8c7e"), Color("#5cc4a0"), Color("#a6ecc4")]
const PALM_LEAF := P.LEAF   # the palm fronds' tones (= palette LEAF), owned here so foliage variants reach them

# DESERT LAYOUT: this lane's three sub-lanes each own one block below, between its "[ds:<x>]" and
# "[ds:end <x>]" lines (keep those lines exactly as they are). Each block declares its own ramps, its channel
# lists (folded into DESERT_CHANNELS / _VARIANTS / _SHARED further down) and its build function.
#   [ds:grounds]  desert_oasis / _reg / _coast / _water, DESERT_GROUNDS, ground + water variants; and _desert().
#   [ds:flora]    shrub/*, boulder/*, deposit/copper/1, deposit/iron/0, date/young + ripe, foliage variants.
#   [ds:fauna]    camel/walk, scorpion/walk, haze; it may also edit the camel and scorpion code further down
#                 as long as the existing frames stay byte-identical.
# New top-level names in a block start with DS_ / _ds_ (they share one file with the other biomes).

# ----- [ds:grounds] --------------------------------------------------------------------------------------
const DS_OASIS := [Color("#5a3a3e"), Color("#7f5548"), Color("#a07152"), Color("#bf8f68")]    # damp sand under the palms
const DS_VARNISH := [Color("#3a2832"), Color("#5a3b3b"), Color("#7e5546"), Color("#a5765a")]  # varnished gibber stones
const DS_SALT := [Color("#b4a09c"), Color("#e2d5c8"), Color("#f4ece0")]                       # salt crust, never pure white
const DS_WATER := [Color("#1c4a62"), Color("#22708a"), Color("#2c94a4"), Color("#52bcb8"), Color("#a6e4d8")]  # spring turquoise

const DS_G_GROUND := ["DS_OASIS", "DS_VARNISH", "DS_SALT"]   # ground-channel ramp const names this block adds
const DS_G_WATER := ["DS_WATER"]                             # water-channel ramp const names
const DS_G_SHARED := []            # extra palette.gd colours / ramps this block draws with (P.GRASS is shared already)
# Curated ground looks; [0] = {} = the approved look. Each swaps every ground ramp together (SANDSTONE also
# colours boulders, deposits and the cliff; DUNE the haze).
const DS_GROUND_VARIANTS := [
	{},
	{"_name": "white gypsum",
		"DUNE": [Color("#8a7a78"), Color("#b5a89c"), Color("#d2c8b8"), Color("#e8e0d0"), Color("#f7f2e6")],
		"DUNE_LEE": Color("#c4b8a8"),
		"HARDPAN": [Color("#7a6a6a"), Color("#a3958c"), Color("#c6b9aa"), Color("#e0d6c6")],
		"SANDSTONE": [Color("#3a2c3a"), Color("#5e4a52"), Color("#85706e"), Color("#ab968a"), Color("#cdbaa8")],
		"DS_OASIS": [Color("#5a4a4c"), Color("#7e6c64"), Color("#9e8c7c"), Color("#bcab98")],
		"DS_VARNISH": [Color("#382a32"), Color("#574140"), Color("#7a5e54"), Color("#9c8070")],
		"DS_SALT": [Color("#a8a0a0"), Color("#ddd8d0"), Color("#f0ece4")]},
	{"_name": "red erg",
		"DUNE": [Color("#7c3c40"), Color("#ab5c4a"), Color("#cc7a56"), Color("#e2a070"), Color("#f2c898")],
		"DUNE_LEE": Color("#bc6a50"),
		"HARDPAN": [Color("#7a5050"), Color("#a8786a"), Color("#cfa48a"), Color("#ead0b0")],
		"SANDSTONE": [Color("#3a1e32"), Color("#622c3c"), Color("#92403e"), Color("#b8664e"), Color("#dc8a60")],
		"DS_OASIS": [Color("#56343a"), Color("#7a4c46"), Color("#9c6650"), Color("#ba8462")],
		"DS_VARNISH": [Color("#36222e"), Color("#562f34"), Color("#7a4840"), Color("#9e6450")],
		"DS_SALT": [Color("#b49896"), Color("#e0d0c4"), Color("#f2e8dc")]},
	{"_name": "noon glare",
		"DUNE": [Color("#9a6a60"), Color("#c98e6a"), Color("#e2b282"), Color("#f2d29c"), Color("#fbebc4")],
		"DUNE_LEE": Color("#d6a078"),
		"HARDPAN": [Color("#8c6e6a"), Color("#b89a88"), Color("#d8c0a4"), Color("#f0e0c4")],
		"SANDSTONE": [Color("#4c3040"), Color("#7c4a4e"), Color("#a8665a"), Color("#cc8c6c"), Color("#e8b488")],
		"DS_OASIS": [Color("#684846"), Color("#8e6654"), Color("#ae845e"), Color("#c8a074")],
		"DS_VARNISH": [Color("#463238"), Color("#684a46"), Color("#8c6a56"), Color("#b08a6c")],
		"DS_SALT": [Color("#bcaaa4"), Color("#e8dccc"), Color("#f6f0e4")]},
]
const DS_WATER_VARIANTS := [        # curated water looks
	{},
	{"_name": "deep spring",
		"DS_WATER": [Color("#1a3c58"), Color("#205a80"), Color("#2c7a9f"), Color("#50a0b6"), Color("#a2d6dc")]},
	{"_name": "jade pool",
		"DS_WATER": [Color("#1d4a52"), Color("#2a6e6c"), Color("#3c907e"), Color("#68b49a"), Color("#b0dcc6")]},
	{"_name": "milky blue",
		"DS_WATER": [Color("#2c5068"), Color("#3d7590"), Color("#5a9cb0"), Color("#88c2c8"), Color("#c6e6e0")]},
]
# {Biomes.Kind: [layer, priority, spread, wobble, edge Color]}. The edge is the ground's darkest tone, except
# the mesa, which keeps the approved panel's (and the game mountain's) ink outline.
const DESERT_GROUNDS := {
	0: ["desert_dune", 3.0, 5.0, 4.0, DUNE[0]],            # OPEN
	1: ["desert_oasis", 6.0, 6.0, 5.0, DS_OASIS[0]],       # FOREST
	2: ["desert_reg", 2.5, 3.0, 2.0, DS_VARNISH[0]],       # ROCK: the dune sand drifts over the pavement
	3: ["desert_coast", 1.0, 4.0, 3.0, HARDPAN[0]],        # SHORE
	4: ["desert_water", 0.0, 0.0, 0.0, DS_WATER[0]],       # WATER
	5: ["desert_mesa", 9.0, 4.0, 2.0, P.INK],              # HIGH
}

static func _ds_build_grounds(s, seed: int, m: Dictionary) -> void:
	_g(s, m, "desert_oasis", _ds_oasis(seed + 2000))
	_g(s, m, "desert_reg", _ds_reg(seed + 2010))
	_g(s, m, "desert_coast", _ds_coast(seed + 2020))
	_g(s, m, "desert_water", _ds_water(seed + 2030))

## Oasis floor: dark damp sand under sparse turf. Short grass lies flat in drifting patches (dithered at
## their edge) under lit-top clumps as terrain.gd's grass, the odd taller blade; lone clumps, wet seeps and
## dry grains between them.
static func _ds_oasis(seed: int) -> Image:
	var o := DS_OASIS
	var g := P.GRASS
	var im := Terrain._base(seed, [o[1], o[2], o[2], o[3]], [0.22, 0.6, 0.9], 10.0)
	var turf := PackedFloat32Array()
	turf.resize(N * N)
	for y in N:
		for x in N:
			var t := Px.noise(x, y, seed + 3, 16.0, N) * 0.75 + Px.noise(x, y, seed + 4, 8.0, N) * 0.25
			turf[y * N + x] = t
			if t > 0.62 or (t > 0.56 and Px.bayer(x, y) < (t - 0.56) / 0.06):
				im.set_pixel(x, y, g[1] if Px.noise(x, y, seed + 5, 6.0, N) < 0.4 else g[2])
	# wet seeps: dark hollows in the bare sand
	Terrain._scatter(im, seed + 6, 8, 0.45, func(m: Image, x: int, y: int, h: int) -> void:
		if turf[posmod(y, N) * N + posmod(x, N)] > 0.5:
			return
		Terrain._wput(m, x, y, o[0]); Terrain._wput(m, x + 1, y, o[0])
		Terrain._wput(m, x + (h % 2) * 3 - 1, y, o[1]); Terrain._wput(m, x, y - 1, o[1]))
	# grass clumps: packed in the patches, lone ones between
	Terrain._scatter(im, seed + 7, 5, 0.6, func(m: Image, x: int, y: int, h: int) -> void:
		if turf[posmod(y, N) * N + posmod(x, N)] < 0.48 and h % 9 != 0:
			return
		Terrain._wput(m, x, y, g[3]); Terrain._wput(m, x + 1, y, g[3])
		Terrain._wput(m, x - 1, y + 1, g[1]); Terrain._wput(m, x, y + 1, g[2]); Terrain._wput(m, x + 1, y + 1, g[1]))
	# taller blades in the patches
	Terrain._scatter(im, seed + 8, 10, 0.5, func(m: Image, x: int, y: int, h: int) -> void:
		if turf[posmod(y, N) * N + posmod(x, N)] < 0.52:
			return
		Terrain._wput(m, x, y, g[4]); Terrain._wput(m, x, y + 1, g[3]); Terrain._wput(m, x + 2, y + 1, g[3])
		Terrain._wput(m, x + 1, y + 2, g[0]); Terrain._wput(m, x, y + 2, g[1]))
	# dry grains on the bare sand
	Terrain._scatter(im, seed + 9, 7, 0.4, func(m: Image, x: int, y: int, h: int) -> void:
		if turf[posmod(y, N) * N + posmod(x, N)] < 0.45:
			Terrain._wput(m, x, y, o[3] if h % 3 else o[0]))
	return im

## Reg: a desert pavement of packed angular gibber stones (a tileable Voronoi, one stone per cell, each an
## octagon turned and stretched its own way, 1 px apart), dark with varnish: lit top-left facet, dark lower
## edge, the odd glint. A pale sandy matrix seats them with a shadow below; bare drifts and grit between.
static func _ds_reg(seed: int) -> Image:
	var v := DS_VARNISH
	var hp := HARDPAN
	var n := 9
	var cs := float(N) / n
	var im := Terrain._base(seed, [hp[2], hp[2], hp[3]], [0.5, 0.82], 8.0)
	var pts: Array[Vector2] = []
	var rad: Array[float] = []
	var ang: Array[float] = []
	var sx: Array[float] = []
	for j in n:
		for i in n:
			pts.append(Vector2((i + 0.5 + (Px.rand01(i, j, seed + 1) - 0.5) * 0.7) * cs,
				(j + 0.5 + (Px.rand01(i, j, seed + 2) - 0.5) * 0.7) * cs))
			var bare := Px.noise(i * cs, j * cs, seed + 3, 24.0, N) < 0.3 or Px.rand01(i, j, seed + 4) < 0.1
			rad.append(0.0 if bare else 2.3 + Px.rand01(i, j, seed + 5) * 1.5)
			ang.append(Px.rand01(i, j, seed + 6) * PI)
			sx.append(0.8 + Px.rand01(i, j, seed + 7) * 0.45)
	var id := PackedInt32Array()
	id.resize(N * N)
	for y in N:
		for x in N:
			var ci := floori(x / cs)
			var cj := floori(y / cs)
			var d1 := 1e9
			var d2 := 1e9
			var best := 0
			var bd := Vector2.ZERO
			for dj in range(-1, 2):
				for di in range(-1, 2):
					var ii := ci + di
					var jj := cj + dj
					var wi := posmod(ii, n)
					var wj := posmod(jj, n)
					var p: Vector2 = pts[wj * n + wi] + Vector2((ii - wi) / n * N, (jj - wj) / n * N)
					var dv := Vector2(x + 0.5, y + 0.5) - p
					var d := dv.length()
					if d < d1:
						d2 = d1
						d1 = d
						best = wj * n + wi
						bd = dv
					elif d < d2:
						d2 = d
			var q := bd.rotated(ang[best])
			q.x *= sx[best]
			var oct := maxf(maxf(absf(q.x), absf(q.y)), (absf(q.x) + absf(q.y)) * 0.75)
			id[y * N + x] = best if oct < rad[best] and d2 - d1 > 1.1 else -1
	for y in N:
		for x in N:
			var k := id[y * N + x]
			if k < 0:
				if id[posmod(y - 1, N) * N + x] >= 0 or id[posmod(y - 1, N) * N + posmod(x - 1, N)] >= 0:
					im.set_pixel(x, y, hp[1])
				continue
			var dark := Px.rand01(k, 0, seed + 8) < 0.6          # most stones carry a thick varnish
			var c: Color = v[1] if dark else v[2]
			if id[posmod(y + 1, N) * N + x] != k or id[y * N + posmod(x + 1, N)] != k:
				c = v[0]
			elif id[posmod(y - 1, N) * N + x] != k or id[y * N + posmod(x - 1, N)] != k:
				c = v[3] if not dark or Px.rand01(x, y, seed + 9) < 0.2 else v[2]
			im.set_pixel(x, y, c)
	# grit: lone pebbles with a shadow, between the stones
	Terrain._scatter(im, seed + 1, 5, 0.55, func(m: Image, x: int, y: int, h: int) -> void:
		for dy in range(-1, 3):
			if id[posmod(y + dy, N) * N + posmod(x, N)] >= 0:
				return
		Terrain._wput(m, x, y, v[2] if h % 3 else v[1]); Terrain._wput(m, x, y + 1, hp[1]))
	return im

## Salt shore: pale sand crusted with salt. Crust plates (a tileable Voronoi, whole cells in drifting
## patches) split by thin shaded cracks with a lit, upturned lip below each, a shaded lower rim where a plate
## ends on sand; salt grains and a few damp grains on the bare sand.
static func _ds_coast(seed: int) -> Image:
	var sl := DS_SALT
	var hp := HARDPAN
	var n := 6
	var cs := float(N) / n
	var im := Terrain._base(seed, [hp[2], hp[3], hp[3]], [0.36, 0.8], 10.0)
	var pts: Array[Vector2] = []
	var crust: Array[bool] = []
	for j in n:
		for i in n:
			pts.append(Vector2((i + 0.5 + (Px.rand01(i, j, seed + 1) - 0.5) * 0.8) * cs,
				(j + 0.5 + (Px.rand01(i, j, seed + 2) - 0.5) * 0.8) * cs))
			crust.append(Px.noise(i * cs, j * cs, seed + 3, 32.0, N) > 0.42 or Px.rand01(i, j, seed + 4) < 0.15)
	var st := PackedByteArray()                      # 0 sand, 1 plate, 2 crack
	st.resize(N * N)
	for y in N:
		for x in N:
			var ci := floori(x / cs)
			var cj := floori(y / cs)
			var d1 := 1e9
			var d2 := 1e9
			var b1 := 0
			var b2 := 0
			for dj in range(-1, 2):
				for di in range(-1, 2):
					var ii := ci + di
					var jj := cj + dj
					var wi := posmod(ii, n)
					var wj := posmod(jj, n)
					var p: Vector2 = pts[wj * n + wi] + Vector2((ii - wi) / n * N, (jj - wj) / n * N)
					var d := p.distance_to(Vector2(x + 0.5, y + 0.5))
					if d < d1:
						d2 = d1
						b2 = b1
						d1 = d
						b1 = wj * n + wi
					elif d < d2:
						d2 = d
						b2 = wj * n + wi
			if not crust[b1]:
				continue
			st[y * N + x] = 2 if d2 - d1 < 0.9 and crust[b2] and Px.noise(x, y, seed + 5, 7.0, N) > 0.3 else 1
	for y in N:
		for x in N:
			var k := st[y * N + x]
			if k == 0:
				continue
			if k == 2:
				im.set_pixel(x, y, sl[0])
				continue
			var up := st[posmod(y - 1, N) * N + x]
			var dn := st[posmod(y + 1, N) * N + x]
			var c: Color = sl[1]
			if dn == 0:
				c = sl[0]
			elif up != 1 and Px.rand01(x, y, seed + 6) < 0.7:
				c = sl[2]
			elif Px.noise(x, y, seed + 7, 8.0, N) > 0.62 and Px.bayer(x, y) < 0.5:
				c = sl[2]
			im.set_pixel(x, y, c)
	# salt grains and damp grains on the bare sand
	Terrain._scatter(im, seed + 8, 5, 0.5, func(m: Image, x: int, y: int, h: int) -> void:
		if st[posmod(y, N) * N + posmod(x, N)] == 0:
			Terrain._wput(m, x, y, sl[1] if h % 3 else sl[2]))
	Terrain._scatter(im, seed + 9, 11, 0.4, func(m: Image, x: int, y: int, h: int) -> void:
		if st[posmod(y, N) * N + posmod(x, N)] == 0:
			Terrain._wput(m, x, y, hp[1] if h % 4 else hp[0]))
	return im

## Spring water: terrain.gd's water (mottled body, short lit ripples over a shaded trough) in clear
## turquoise, plus a few sun glints.
static func _ds_water(seed: int) -> Image:
	var w := DS_WATER
	var im := Terrain._base(seed, [w[1], w[2], w[2], w[2]], [0.3, 0.55, 0.9], 16.0)
	Terrain._scatter(im, seed, 10, 0.8, func(m: Image, x: int, y: int, h: int) -> void:
		var ln := 4 + h % 4
		for i in ln:
			Terrain._wput(m, x + i, y, w[3] if i > 0 and i < ln - 1 else w[2])
			Terrain._wput(m, x + i + 1, y + 1, w[1]))
	Terrain._scatter(im, seed + 1, 16, 0.3, func(m: Image, x: int, y: int, h: int) -> void:
		Terrain._wput(m, x, y, w[4]); Terrain._wput(m, x + 1, y, w[3]))
	return im
# ----- [ds:end grounds] ----------------------------------------------------------------------------------

# ----- [ds:flora] ----------------------------------------------------------------------------------------
# Creosote + tamarisk shrubs, sandstone boulders, a second copper outcrop, a banded-iron outcrop, a barrel
# cactus and the date-palm crop. Seeds: seed + 2300 .. 2599.
const DS_CREOSOTE := [Color("#223236"), Color("#374634"), Color("#56603a"), Color("#7b7f44"), Color("#a8a65f")]
const DS_BLOOM := [Color("#b98a2e"), Color("#e8c24a"), Color("#f7e7a0")]     # creosote's tiny yellow flowers
const DS_TAMARISK := [Color("#2a3a40"), Color("#42564f"), Color("#627563"), Color("#8a9a7c"), Color("#b7c09c")]
const DS_PLUME := [Color("#8a4a5e"), Color("#c0708a"), Color("#e6a3b0")]     # tamarisk's pink flower plumes
const DS_HEMATITE := [Color("#2b1e2b"), Color("#4f3b4b"), Color("#7d6a7b"), Color("#b8aab6")]   # iron ore bands

const DS_F_FOLIAGE := ["DS_CREOSOTE", "DS_BLOOM", "DS_TAMARISK", "DS_PLUME"]   # foliage-channel ramps added here
# The date crop is "fixed" (crops never vary), so it draws with its own copies of the palm tones, each 1 RGB unit
# off PALM_LEAF[1..4] / PALM_BARK[1..3] / DATE[0..3] so no tone sits in two channels. Looks identical to the palm.
const DS_CROP_LEAF := [Color("#255a48"), Color("#34804f"), Color("#58a854"), Color("#9cd164")]
const DS_CROP_BARK := [Color("#563a3c"), Color("#7e5a4a"), Color("#a47f5f")]
const DS_CROP_DATE := [Color("#4f1f2e"), Color("#8b3434"), Color("#c35a35"), Color("#e9914a")]

const DS_F_FIXED := ["DS_HEMATITE", "DS_CROP_LEAF", "DS_CROP_BARK", "DS_CROP_DATE"]   # fixed-channel ramps (ore, crop)
const DS_F_SHARED := []
# Curated foliage looks; [0] = {} = the approved look. Same tone count per ramp, hand-picked, never more
# saturated than the sample.
const DS_FOLIAGE_VARIANTS := [{}, {
	"_name": "after the rains",
	"CACTUS": [Color("#1c3a3f"), Color("#2a604f"), Color("#3b855a"), Color("#63aa68"), Color("#a6d07f")],
	"PALM_BARK": [Color("#2e2230"), Color("#4c3640"), Color("#6f5250"), Color("#957563"), Color("#b99b7f")],
	"DATE": [Color("#5b3326"), Color("#93603a"), Color("#cf8f3a"), Color("#ecc160")],
	"PALM_LEAF": [Color("#1b3d3c"), Color("#27604b"), Color("#348650"), Color("#5cad56"), Color("#a3d56c")],
	"DS_CREOSOTE": [Color("#21363a"), Color("#334e3a"), Color("#4e6a40"), Color("#72904c"), Color("#a0b868")],
	"DS_BLOOM": [Color("#c0922f"), Color("#edc94f"), Color("#f9eba8")],
	"DS_TAMARISK": [Color("#283c3e"), Color("#3e5a4c"), Color("#5c7a5c"), Color("#84a072"), Color("#b2c890")],
	"DS_PLUME": [Color("#8e4862"), Color("#c46e90"), Color("#e8a6b8")],
}, {
	"_name": "dusty drought",
	"CACTUS": [Color("#2a3238"), Color("#44534a"), Color("#667556"), Color("#8f9a68"), Color("#bfc08e")],
	"PALM_BARK": [Color("#3a2a30"), Color("#5e4743"), Color("#887057"), Color("#ae9572"), Color("#cfbb94")],
	"DATE": [Color("#3a1e26"), Color("#5e2e2c"), Color("#8a4632"), Color("#ad6a45")],
	"PALM_LEAF": [Color("#26383a"), Color("#3a544a"), Color("#577054"), Color("#7e9264"), Color("#b1b886")],
	"DS_CREOSOTE": [Color("#2a3032"), Color("#423f34"), Color("#615a3e"), Color("#857c4e"), Color("#aca170")],
	"DS_BLOOM": [Color("#9c8e78"), Color("#cfc3aa"), Color("#ece4d0")],
	"DS_TAMARISK": [Color("#30383c"), Color("#4a5250"), Color("#6c7266"), Color("#949684"), Color("#bfbea6")],
	"DS_PLUME": [Color("#7a5260"), Color("#a6808a"), Color("#cdaab0")],
}, {
	"_name": "glaucous palms",
	"CACTUS": [Color("#1e3444"), Color("#2b5458"), Color("#42766c"), Color("#6a9c84"), Color("#a8c8a8")],
	"PALM_BARK": [Color("#30242e"), Color("#4f3b40"), Color("#74594f"), Color("#977d68"), Color("#b8a286")],
	"DATE": [Color("#421a2a"), Color("#742c34"), Color("#a6443a"), Color("#cc6c4c")],
	"PALM_LEAF": [Color("#1c3646"), Color("#285260"), Color("#3c7470"), Color("#63a08a"), Color("#a2ccb0")],
	"DS_CREOSOTE": [Color("#20303a"), Color("#33443e"), Color("#4e5e4a"), Color("#707e5c"), Color("#9ca67c")],
	"DS_BLOOM": [Color("#b48a3a"), Color("#e2c25c"), Color("#f4e6ac")],
	"DS_TAMARISK": [Color("#283844"), Color("#3e5458"), Color("#5c746e"), Color("#84988a"), Color("#b0c0b0")],
	"DS_PLUME": [Color("#84506a"), Color("#b87894"), Color("#dea8bc")],
}]

static func _ds_build_flora(s, seed: int, m: Dictionary) -> void:
	for v in 2:
		var t := _ds_creosote(seed + 2300) if v == 0 else _ds_tamarisk(seed + 2320)
		_a(s, m, "bio/desert/shrub/%d" % v, t["img"], t["origin"])
		var sh := Plants._shadow_sprite(13.0, 4.5, 3.0, 0.0)
		_a(s, m, "bio/desert/shrub/%d.shadow" % v, sh["img"], sh["origin"])
	for v in 2:
		var t := _ds_boulder(v, seed + 2400 + v * 20)
		_a(s, m, "bio/desert/boulder/%d" % v, t["img"], t["origin"])
		var sh := Plants._shadow_sprite(14.5 if v == 0 else 16.0, 5.0 if v == 0 else 4.5, 3.0, 0.0)
		_a(s, m, "bio/desert/boulder/%d.shadow" % v, sh["img"], sh["origin"])
	var cu := _ds_copper(seed + 2440)
	_a(s, m, "bio/desert/deposit/copper/1", cu["img"], cu["origin"])
	var csh := Plants._shadow_sprite(16.0, 4.5, 3.0, 0.0)
	_a(s, m, "bio/desert/deposit/copper/1.shadow", csh["img"], csh["origin"])
	var fe := _ds_iron(seed + 2460)
	_a(s, m, "bio/desert/deposit/iron/0", fe["img"], fe["origin"])
	var fsh := Plants._shadow_sprite(15.0, 4.5, 3.0, 0.0)
	_a(s, m, "bio/desert/deposit/iron/0.shadow", fsh["img"], fsh["origin"])
	var yi := _ds_date_young(seed + 2480)
	_a(s, m, "bio/desert/date/young", yi, Vector2i(16, yi.get_height() - 1))
	var ri := _ds_date_ripe(seed + 2490)
	_a(s, m, "bio/desert/date/ripe", ri, Vector2i(16, ri.get_height() - 1))
	var bc := _ds_barrel(seed + 2500)
	_a(s, m, "bio/desert/cactus/3", bc["img"], bc["origin"])
	var bsh := Plants._shadow_sprite(10.0, 3.5, 3.0, 0.0)
	_a(s, m, "bio/desert/cactus/3.shadow", bsh["img"], bsh["origin"])

## {rgba32: tone index} for one ramp, so a tone can be stepped and stay an exact ramp tone.
static func _ds_f_index(ramp: Array) -> Dictionary:
	var d := {}
	for i in ramp.size():
		d[(ramp[i] as Color).to_rgba32()] = i
	return d

## Tone index of the pixel in `idx`'s ramp, or -1 (outside the image, clear, or another colour).
static func _ds_f_tone(im: Image, x: int, y: int, idx: Dictionary) -> int:
	if x < 0 or y < 0 or x >= im.get_width() or y >= im.get_height():
		return -1
	return int(idx.get(im.get_pixel(x, y).to_rgba32(), -1))

## Paint ore onto host rock only (rock tones 1..4): seams, rims of other parts and the clear stay.
static func _ds_f_ore(im: Image, x: int, y: int, idx: Dictionary, c: Color) -> void:
	if _ds_f_tone(im, x, y, idx) >= 1:
		im.set_pixel(x, y, c)

## A 3x3 ore nodule like _deposit's (lit top-left, deep bottom-right), on host rock only.
static func _ds_f_nugget(im: Image, x: int, y: int, idx: Dictionary, ore: Array) -> void:
	_ds_f_ore(im, x + 1, y, idx, ore[3]); _ds_f_ore(im, x + 2, y, idx, ore[2])
	_ds_f_ore(im, x, y + 1, idx, ore[2]); _ds_f_ore(im, x + 1, y + 1, idx, ore[2]); _ds_f_ore(im, x + 2, y + 1, idx, ore[1])
	_ds_f_ore(im, x + 1, y + 2, idx, ore[1]); _ds_f_ore(im, x + 2, y + 2, idx, ore[0])

## Creosote: thin dark stems fanning out of a bare root crown, small dark-olive leaf tufts at their tips
## (airy, with see-through dark gaps), tiny yellow flowers on the lit tufts.
static func _ds_creosote(sd: int) -> Dictionary:
	var c := Px.img(48, 40)
	var cx := 24.0
	var gy := 33
	var R := DS_CREOSOTE
	# Small tufts spaced so the stems show between them: an open vase, wider than tall (not a ball).
	var tufts := [[-3.0, -24.0, 2.8, 0.5], [3.0, -23.0, 2.8, 0.4], [-8.0, -21.0, 2.8, 0.4], [8.0, -20.0, 2.8, 0.2],
		[0.0, -19.0, 2.6, 0.3], [-13.0, -16.0, 2.6, 0.2], [13.0, -15.0, 2.6, -0.3], [-6.0, -15.0, 2.6, 0.1],
		[6.0, -14.5, 2.6, -0.1], [-10.0, -10.0, 2.2, -0.2], [10.0, -9.5, 2.2, -0.5], [0.0, -12.0, 2.2, -0.3]]
	for i in tufts.size():
		var t: Array = tufts[i]
		var x0 := int(cx) + (i % 3) - 1
		Px.line(c, x0, gy - 1, int(cx) + int(t[0]), gy + int(t[1]) + 1, PALM_BARK[2] if i % 2 == 0 else PALM_BARK[1])
	for i in tufts.size():
		var t: Array = tufts[i]
		var px: float = cx + t[0]
		var py: float = gy + t[1]
		var pr: float = t[2]
		Plants._clump(c, px + 0.5, py + 0.5, pr + 1.0, pr * 0.8 + 1.0, R, 0.0, sd + i, R[1], true, 2.5)
		Plants._clump(c, px, py, pr, pr * 0.8, R, t[3], sd + i, CLEAR, false, 2.5, 0.08)
	var idx := _ds_f_index(R)
	var u := c.get_used_rect()
	for y in range(u.position.y, u.end.y):
		for x in range(u.position.x, u.end.x):
			var k := _ds_f_tone(c, x, y, idx)
			if k < 0:
				continue
			if k <= 2 and Px.hash3(x, y, sd + 30) % 17 == 0:
				c.set_pixel(x, y, R[0])            # see-through gap between the small leaves
			elif k >= 2 and Px.hash3(x, y, sd + 40) % 23 == 0 and _ds_f_tone(c, x + 1, y, idx) >= 1:
				var lit := x < int(cx) + 3
				c.set_pixel(x, y, DS_BLOOM[2] if lit else DS_BLOOM[1])
				c.set_pixel(x + 1, y, DS_BLOOM[1] if lit else DS_BLOOM[0])
	return Plants._finish(c, Vector2i(int(cx), gy), Plants.SWAY_M)

const DS_PLUME_A := [".a.", "aab", "abb", "abc", ".c."]
const DS_PLUME_B := ["a.", "ab", "ab", ".c"]

## Tamarisk (salt cedar): reddish stems under a tall mound of feathery grey-green sprays streaked with
## fine needles, a ragged hanging fringe, pink flower plumes on top.
static func _ds_tamarisk(sd: int) -> Dictionary:
	var c := Px.img(48, 42)
	var cx := 24.0
	var gy := 35
	var R := DS_TAMARISK
	var ends := [-9, -4, 1, 5, 9]
	for i in ends.size():
		Px.line(c, int(cx) + (i % 2), gy - 1, int(cx) + int(ends[i]), gy - 12, PALM_BARK[2] if i < 2 else PALM_BARK[1])
	var sprays := [[-4.0, -19.0, 4.5, 6.5, 0.3], [4.5, -19.0, 4.5, 6.5, 0.0], [-9.0, -13.0, 4.5, 6.0, -0.3],
		[9.0, -14.0, 4.5, 6.0, -0.6], [0.0, -12.0, 5.5, 6.0, -0.2]]
	for i in sprays.size():
		var p: Array = sprays[i]
		var px: float = cx + p[0]
		var py: float = gy + p[1]
		var rx: float = p[2]
		var ry: float = p[3]
		Plants._clump(c, px + 1.0, py + 1.0, rx + 1.0, ry + 1.0, R, 0.0, sd + i, R[1], true, 2.5)
		Plants._clump(c, px, py, rx, ry, R, p[4], sd + i, CLEAR, false, 2.5, 0.05)
	var idx := _ds_f_index(R)
	var u := c.get_used_rect()
	for y in range(u.position.y, u.end.y):
		for x in range(u.position.x, u.end.x):
			var k := _ds_f_tone(c, x, y, idx)
			if k >= 1 and Px.rand01(x, floori((y + Px.hash3(x, 0, sd) % 3) / 3.0), sd + 20) < 0.22:
				c.set_pixel(x, y, R[k - 1])         # short vertical needle streaks
			elif k >= 3 and y < gy - 17 and Px.hash3(x, y, sd + 30) % 17 == 0:
				c.set_pixel(x, y, DS_PLUME[1])      # a few flower specks inside the upper sprays
	for x in range(u.position.x, u.end.x):          # ragged hanging fringe under the sprays
		var low := -1
		for y in range(gy - 1, u.position.y - 1, -1):
			if _ds_f_tone(c, x, y, idx) >= 0:
				low = y
				break
		if low < 0 or low > gy - 6:
			continue
		var n := Px.hash3(x, sd, 9) % 3
		for j in n:
			if c.get_pixel(x, low + 1 + j).a < 0.5:
				c.set_pixel(x, low + 1 + j, R[1] if j == n - 1 else R[2])
	var pal := {"a": DS_PLUME[2], "b": DS_PLUME[1], "c": DS_PLUME[0]}
	for pl in [[-6, -28, 0], [-2, -27, 1], [3, -28, 0], [7, -26, 1], [-11, -22, 1], [10, -22, 0]]:
		var rows: Array = DS_PLUME_A if pl[2] == 0 else DS_PLUME_B
		Plants._stamp(c, int(cx) + int(pl[0]) - 1, gy + int(pl[1]), rows, pal)
	return Plants._finish(c, Vector2i(int(cx), gy), Plants.SWAY_M)

## Sandstone boulder (v0 one rounded rock, v1 a rock resting on a flat slab + a chip) with wavy bedding.
static func _ds_boulder(v: int, sd: int) -> Dictionary:
	var c := Px.img(48, 40)
	var cx := 24.0
	var gy := 32
	if v == 0:
		_frock(c, cx, gy, 12.5, 9.5, sd, SANDSTONE)
	else:
		_frock(c, cx - 1.0, gy, 13.0, 5.5, sd, SANDSTONE)
		_frock(c, cx - 3.0, gy - 8.0, 7.0, 5.5, sd + 1, SANDSTONE)
		_frock(c, cx + 12.0, gy, 3.5, 2.5, sd + 2, SANDSTONE)
	_ds_f_bedding(c, sd + 5)
	return Plants._finish(c, Vector2i(int(cx), gy), 0)

## Wavy, slightly tilted bedding lines: interior rock pixels on a line step one tone darker (rims and
## seams untouched), broken up by noise so they never read as stripes.
static func _ds_f_bedding(c: Image, sd: int) -> void:
	var idx := _ds_f_index(SANDSTONE)
	var u := c.get_used_rect()
	var ph := Px.rand01(sd, 1, 2) * TAU
	for y in range(maxi(u.position.y + 2, 1), mini(u.end.y - 2, c.get_height() - 1)):
		for x in range(maxi(u.position.x, 1), mini(u.end.x, c.get_width() - 1)):
			var k := _ds_f_tone(c, x, y, idx)
			if k < 2:
				continue
			if _ds_f_tone(c, x, y - 1, idx) < 0 or _ds_f_tone(c, x, y + 1, idx) < 0 \
					or _ds_f_tone(c, x - 1, y, idx) < 0 or _ds_f_tone(c, x + 1, y, idx) < 0:
				continue
			var w := y + x * 0.18 + 1.1 * sin(x * 0.4 + ph)
			if posmod(floori(w), 4) == 0 and Px.noise(x, y, sd, 5.0) > 0.3:
				c.set_pixel(x, y, SANDSTONE[k - 1])

## Copper outcrop #2: a low sandstone ledge with a beaded malachite vein running down it, nodules on the
## vein, loose green ore chips at its foot.
static func _ds_copper(sd: int) -> Dictionary:
	var c := Px.img(44, 34)
	var cx := 22.0
	var gy := 28
	_frock(c, cx + 7.0, gy, 8.5, 6.5, sd + 1, SANDSTONE)
	_frock(c, cx - 5.0, gy, 11.0, 7.5, sd, SANDSTONE)
	_frock(c, cx + 14.0, gy, 3.5, 2.5, sd + 2, SANDSTONE)
	var idx := _ds_f_index(SANDSTONE)
	var a := Vector2(cx - 13.0, gy - 9.0)
	var b := Vector2(cx + 11.0, gy - 4.0)
	var ph := Px.rand01(sd, 3, 4) * TAU
	for i in 33:
		var t := float(i) / 32.0
		var p := a.lerp(b, t) + Vector2(0.0, sin(t * 7.0 + ph) * 1.2)
		_ds_f_ore(c, roundi(p.x), roundi(p.y), idx, MALACHITE[2])
		_ds_f_ore(c, roundi(p.x), roundi(p.y) + 1, idx, MALACHITE[1])
	for t in [0.1, 0.36, 0.62, 0.88]:
		var p := a.lerp(b, t) + Vector2(0.0, sin(t * 7.0 + ph) * 1.2)
		_ds_f_nugget(c, roundi(p.x) - 1, roundi(p.y) - 1, idx, MALACHITE)
	var g := a.lerp(b, 0.1) + Vector2(0.0, sin(0.7 + ph) * 1.2)
	Px.tint(c, roundi(g.x), roundi(g.y) - 1, P.WHITE)
	for q in [[-17, -2], [18, -2]]:
		var qx := int(cx) + int(q[0])
		var qy := gy + int(q[1])
		Px.put(c, qx, qy, MALACHITE[2]); Px.put(c, qx + 1, qy, MALACHITE[1])
		Px.put(c, qx, qy + 1, MALACHITE[1]); Px.put(c, qx + 1, qy + 1, MALACHITE[0])
	return Plants._finish(c, Vector2i(int(cx), gy), 0)

## Iron outcrop: banded ironstone, tilted grey-black hematite bands through red sandstone (each band
## keeps the facet shading one step down the ore ramp), kidney-ore nodules, a metal glint.
static func _ds_iron(sd: int) -> Dictionary:
	var c := Px.img(44, 34)
	var cx := 22.0
	var gy := 28
	_frock(c, cx + 8.0, gy, 6.0, 5.0, sd + 1, SANDSTONE)
	_frock(c, cx - 2.0, gy, 9.0, 10.0, sd, SANDSTONE)
	_frock(c, cx - 11.0, gy, 4.5, 4.0, sd + 2, SANDSTONE)
	var idx := _ds_f_index(SANDSTONE)
	var u := c.get_used_rect()
	var ph := Px.rand01(sd, 5, 6) * TAU
	for y in range(u.position.y, u.end.y):
		for x in range(u.position.x, u.end.x):
			var k := _ds_f_tone(c, x, y, idx)
			if k < 1:
				continue
			var w := y - x * 0.3 + 0.7 * sin(x * 0.28 + ph)
			if posmod(floori(w), 5) < 2:
				c.set_pixel(x, y, DS_HEMATITE[k - 1])
	for sp in [[-6, -14], [-1, -9], [6, -6], [-10, -5]]:
		_ds_f_nugget(c, int(cx) + int(sp[0]), gy + int(sp[1]), idx, DS_HEMATITE)
	Px.tint(c, int(cx) - 5, gy - 14, P.WHITE)
	Px.tint(c, int(cx) + 7, gy - 6, P.WHITE)
	return Plants._finish(c, Vector2i(int(cx), gy), 0)

# Date-palm crop stamps, 7 px wide in an 8 px slot (H/L/M/S fronds lit -> shade, B/b/k bark, o/r/e dates).
const DS_PUP_L := ["...H...", ".H.L.M.", "H.LLM.S", ".LLLMS.", "..LBS..", "..bBk.."]
const DS_PUP_S := [".H.M.", "H.LMS", ".LLM.", ".bBk."]
const DS_DPALM := ["..H.M..", ".HLHMM.", "HL.LM.S", "L.oBkrS", ".orBkeD", "..eBk..", "...bk..", "...Bk..",
	"...bk..", "..bBkk."]

static func _ds_date_pal() -> Dictionary:
	return {"H": DS_CROP_LEAF[3], "L": DS_CROP_LEAF[2], "M": DS_CROP_LEAF[1], "S": DS_CROP_LEAF[0],
		"B": DS_CROP_BARK[2], "b": DS_CROP_BARK[1], "k": DS_CROP_BARK[0],
		"o": DS_CROP_DATE[3], "r": DS_CROP_DATE[2], "e": DS_CROP_DATE[1], "D": DS_CROP_DATE[0]}

## Date offshoots: crop/young's footprint (32x34, 4 rows x 5 plants at 8 px pitch, k % 4 hash so it tiles).
static func _ds_date_young(sd: int) -> Image:
	var im := Px.img(32, 34)
	var pal := _ds_date_pal()
	for row in 4:
		var by := 9 + row * 8
		var off := 4 if row % 2 == 1 else 0
		for k in 5:
			var big := Px.hash3(sd, row, k % 4) % 3 != 0
			var rows: Array = DS_PUP_L if big else DS_PUP_S
			var sw: int = (rows[0] as String).length()
			Plants._stamp(im, off + k * 8 - 4 + ((7 - sw) >> 1), by - rows.size(), rows, pal)
	Plants._outline(im)
	return im

## Fruiting date palms: crop/ripe's footprint (32x38), trunks one row shorter on half the hashes.
static func _ds_date_ripe(sd: int) -> Image:
	var im := Px.img(32, 38)
	var pal := _ds_date_pal()
	for row in 4:
		var by := 13 + row * 8
		var off := 4 if row % 2 == 1 else 0
		for k in 5:
			var rows: Array = DS_DPALM.duplicate()
			if Px.hash3(sd, row, k % 4) % 2 == 0:
				rows.remove_at(6)
			Plants._stamp(im, off + k * 8 - 4, by - rows.size(), rows, pal)
	Plants._outline(im)
	return im

## Barrel cactus pair: squat ribbed globes (ribs as meridians, so they bunch toward the rim), pale spines
## on the rib crests, a ring of small yellow flowers on the big one's crown.
static func _ds_barrel(sd: int) -> Dictionary:
	var c := Px.img(32, 30)
	var gy := 26
	var L := Px.img(32, 30)
	_ds_f_globe(L, 21.5 + float(Px.hash3(sd, 2, 3) % 2), gy, 4.5, 5.5, 3.0)
	Ch._layer_on(c, L, CACTUS[0])
	L = Px.img(32, 30)
	_ds_f_globe(L, 14.0, gy, 7.0, 8.5, 4.0)
	Ch._layer_on(c, L, CACTUS[0])
	# Crown of small yellow flowers, sitting on the big globe's top row (y 9).
	Plants._stamp(c, 11, 7, ["..a.b..", ".aabbc.", "..bcc.."], {"a": DS_BLOOM[2], "b": DS_BLOOM[1], "c": DS_BLOOM[0]})
	return Plants._finish(c, Vector2i(16, gy), 0)

## One ribbed globe: ribs are meridians (`nr` across the visible half) so they bunch toward the rim; a
## groove steps one tone down, lit crests one up, pale spines on every crest every third row.
static func _ds_f_globe(L: Image, cx: float, gy: int, rx: float, ry: float, nr: float) -> void:
	var l := Px.LIGHT.normalized()
	var cy := gy - ry
	for y in range(floori(cy - ry) - 1, gy):
		var ny := (y + 0.5 - cy) / ry
		var half := sqrt(maxf(1.0 - ny * ny, 0.0)) * rx
		if half < 0.5:
			continue
		for x in range(floori(cx - rx) - 1, ceili(cx + rx) + 1):
			var nx := (x + 0.5 - cx) / rx
			var r2 := nx * nx + ny * ny
			if r2 > 1.0:
				continue
			var n := Vector3(nx, ny, sqrt(1.0 - r2) + 0.3).normalized()
			var s := clampf((n.dot(l) + 0.15) / 1.15, 0.0, 0.999)
			var i := 1 + int(s * 4.0)
			var lon := _ds_f_lon(x + 0.5 - cx, half, nr)
			var d := absf(lon - roundf(lon))             # 0 in a groove, 0.5 on a crest
			if d < 0.14:
				i -= 1                                  # rib groove
			elif d > 0.38 and nx < 0.1:
				i += 1                                  # lit rib crest
			if gy - (y + 0.5) < 1.5:
				i -= 1                                  # contact shade
			var col: Color = CACTUS[clampi(i, 0, 4)]
			var l0 := _ds_f_lon(x - cx, half, nr)
			var l1 := _ds_f_lon(x + 1.0 - cx, half, nr)
			var crest := floori(l1 - 0.5)
			if crest != floori(l0 - 0.5) and posmod(y + crest, 3) == 0 and ny > -0.8:
				col = P.CANVAS[2] if nx < 0.2 else P.CANVAS[1]   # spine on the rib crest
			Px.put(L, x, y, col)

static func _ds_f_lon(dx: float, half: float, nr: float) -> float:
	return asin(clampf(dx / half, -1.0, 1.0)) / PI * nr
# ----- [ds:end flora] ------------------------------------------------------------------------------------

# ----- [ds:fauna] ----------------------------------------------------------------------------------------
# FX never vary, so the haze draws with a fixed copy of the lit dune tones (DUNE[3], DUNE[4]), 1 RGB unit off.
const DS_DUST := [Color("#f1c07e"), Color("#fce2a8")]
const DS_C_FIXED := ["DS_DUST"]    # fixed-channel ramp const names this block adds
const DS_C_SHARED := []
## The sheep's walk (characters.gd _sheep), copied: pair A = far back + near front, pair B the other diagonal.
const DS_WALK_ADX := [1, 0, -1, -1, 0, 1]
const DS_WALK_ALIFT := [0, 0, 0, 0, 1, 0]
const DS_WALK_BDX := [-1, 0, 1, 1, 0, -1]
const DS_WALK_BLIFT := [0, 1, 0, 0, 0, 0]
const DS_WALK_BOB := [0, -1, 0, 0, -1, 0]
const DS_WALK_HBOB := [0, 0, -1, 0, 0, -1]   # the head lags the body by a frame
## The camel's stride: the sheep's adx/bdx with their hold frames (2-3, 5-0) filled, so a planted foot moves
## back exactly 1 px every frame (ground speed 1 px a frame) and never slides; same lift frames as the sheep.
const DS_CAMEL_ADX := [1, 0, -1, -2, 0, 2]
const DS_CAMEL_BDX := [-2, 0, 2, 1, 0, -1]
const DS_WALK_FPS := 10.0
const DS_HAZE_W := 64
const DS_HAZE_H := 16
const DS_HAZE_N := 8
const DS_HAZE_ORIGIN := Vector2i(32, 16)

static func _ds_build_fauna(s, seed: int, m: Dictionary) -> void:
	var fr: Array = []
	for i in 6:
		var a := _ds_stride(DS_CAMEL_ADX, DS_WALK_ALIFT, i, 2)
		var b := _ds_stride(DS_CAMEL_BDX, DS_WALK_BLIFT, i, 2)
		fr.append(_camel_frame({"by": DS_WALK_BOB[i], "hy": DS_WALK_HBOB[i], "legs": [a, b, b, a],
			"tail": [1, 1, 0, -1, -1, 0][i]}))
	_an(s, m, "bio/desert/camel/walk", fr, DS_WALK_FPS, true, C_ORIGIN)
	fr = []
	for i in 6:
		var a := _ds_stride(DS_WALK_ADX, DS_WALK_ALIFT, i, 1)
		var b := _ds_stride(DS_WALK_BDX, DS_WALK_BLIFT, i, 1)
		fr.append(_scorpion_frame(0, {"by": -1, "legs": [a, b, a, b], "sway": [1.0, 1.0, 0.0, -1.0, -1.0, 0.0][i]}))
	_an(s, m, "bio/desert/scorpion/walk", fr, DS_WALK_FPS, true, S_ORIGIN)
	fr = []
	for t in DS_HAZE_N:
		fr.append(_ds_haze_frame(seed + 2600, t))
	_an(s, m, "bio/desert/haze", fr, FPS, true, DS_HAZE_ORIGIN)

## One leg's [dx, lift] at frame i of a walk table, the lift scaled by k; with k > 1 the foot also peels 1 px
## the frame before it swings, so the lift ramps 0, 1, k, 0 instead of popping.
static func _ds_stride(dx: Array, lift: Array, i: int, k: int) -> Array:
	var l: int = lift[i] * k
	if k > 1 and l == 0 and lift[(i + 1) % 6] > 0:
		l = 1
	return [dx[i], l]

## Blowing sand: short horizontal grain streaks in a low ribbon over the ground and a thin high wisp, all
## streaming +x at 2 px a frame. Each row repeats every 16 px and the flow moves 16 px a loop, so the strip
## wraps left-right and loops 7 -> 0 seamlessly. Density trims each streak from its tail (a length dither):
## under 2 px it is not drawn, so no lone pixels. Streak heads (3 px) are DS_DUST[1] (DUNE[4]'s tone) where dense, so they still
## show on the lit DUNE[3] bands; tails are DS_DUST[0] (DUNE[3]'s tone).
static func _ds_haze_frame(seed: int, t: int) -> Image:
	var im := Px.img(DS_HAZE_W, DS_HAZE_H)
	var tt := TAU * float(t) / float(DS_HAZE_N)
	for y in DS_HAZE_H:
		var ph := floori(Px.rand01(y, 1, seed) * 16.0)
		var ln := 4 + floori(Px.rand01(y, 2, seed) * 6.0)
		for x in DS_HAZE_W:
			var tip := ln - 1 - posmod(x - 2 * t + ph, 16)   # 0 at the streak's leading pixel
			if tip < 0:
				continue
			var w := TAU * float(x) / float(DS_HAZE_W)
			var low := 12.5 + 1.2 * sin(2.0 * w - tt)
			var high := 6.5 + 0.8 * sin(3.0 * w + tt + 1.3)
			var gust := 0.6 + 0.4 * sin(w + 0.7)
			var d := gust * exp(-pow((float(y) - low) / 2.0, 2.0)) \
				+ 0.7 * (1.0 - gust * 0.5) * exp(-pow((float(y) - high) / 1.1, 2.0))
			var n := floori(float(ln) * d)
			if n < 2 or tip >= n:
				continue
			im.set_pixel(x, y, DS_DUST[1] if tip < 3 and d > 0.4 else DS_DUST[0])
	return im
# ----- [ds:end fauna] ------------------------------------------------------------------------------------

const DESERT_CHANNELS := {
	"foliage": ["CACTUS", "PALM_BARK", "DATE", "PALM_LEAF"] + DS_F_FOLIAGE,
	"ground": ["DUNE", "DUNE_LEE", "HARDPAN", "SANDSTONE"] + DS_G_GROUND,
	"water": [] + DS_G_WATER,
	"fixed": ["CAMEL", "CHITIN_DRY", "MALACHITE"] + DS_F_FIXED + DS_C_FIXED,
}
const DESERT_VARIANTS := {"foliage": DS_FOLIAGE_VARIANTS, "ground": DS_GROUND_VARIANTS, "water": DS_WATER_VARIANTS,
	"fixed": [{}]}
const DESERT_SHARED := [P.INK, P.INK_SOFT, P.WHITE, P.BERRY, P.BRASS, P.CANVAS, P.FLOWER, P.GRASS, P.HAIR,
	P.WHEAT] + DS_G_SHARED + DS_F_SHARED + DS_C_SHARED

## Seeds: the sample's assets keep their seeds; new desert assets use seed + 2000 .. 2999.
static func _build_desert(s, seed: int, m: Dictionary) -> void:
	_g(s, m, "desert_dune", _dune(seed + 5))
	_g(s, m, "desert_pan", _cracked(seed + 6, HARDPAN, 7, 0.4))
	_g(s, m, "desert_mesa", _mesa(seed + 7))
	_g(s, m, "desert_cliff", _strata(seed + 8))
	for v in 2:
		var t := _palm(v, seed + 200 + v)
		_a(s, m, "bio/desert/palm/%d" % v, t["img"], t["origin"])
		var sh := Plants._shadow_sprite(t["sh"][0], t["sh"][1], t["sh"][2], 1.0)
		_a(s, m, "bio/desert/palm/%d.shadow" % v, sh["img"], sh["origin"])
	for v in 2:
		var cs := _saguaro(v, seed + 210 + v)
		_a(s, m, "bio/desert/cactus/%d" % v, cs["img"], cs["origin"])
		var sh := Plants._shadow_sprite(7.0, 3.0, 3.0, 0.0)
		_a(s, m, "bio/desert/cactus/%d.shadow" % v, sh["img"], sh["origin"])
	var pp := _prickly(seed + 220)
	_a(s, m, "bio/desert/cactus/2", pp["img"], pp["origin"])
	var psh := Plants._shadow_sprite(12.0, 3.5, 3.0, 0.0)
	_a(s, m, "bio/desert/cactus/2.shadow", psh["img"], psh["origin"])
	var cu := _deposit(seed + 230, SANDSTONE, MALACHITE)
	_a(s, m, "bio/desert/deposit/copper/0", cu["img"], cu["origin"])
	var csh := Plants._shadow_sprite(15.0, 4.5, 3.0, 0.0)
	_a(s, m, "bio/desert/deposit/copper/0.shadow", csh["img"], csh["origin"])
	var fr: Array = []
	for i in 4:
		fr.append(_camel_frame({"down": true, "chew": i % 2, "tail": [0, -1, 0, 1][i]}))
	_an(s, m, "bio/desert/camel/graze", fr, FPS, true, C_ORIGIN)
	fr = []
	for i in 4:
		fr.append(_camel_frame({"ear": 1 if i == 1 else 0, "blink": i == 3, "tail": [0, 0, 1, 0][i]}))
	_an(s, m, "bio/desert/camel/idle", fr, FPS, true, C_ORIGIN)
	fr = []
	for i in 2:
		fr.append(_scorpion_frame(i))
	_an(s, m, "bio/desert/scorpion/idle", fr, 3.0, true, S_ORIGIN)
	_ds_build_grounds(s, seed, m)
	_ds_build_flora(s, seed, m)
	_ds_build_fauna(s, seed, m)

# =====================================================================================================
# Desert grounds (64x64 tileable; Terrain._base / _scatter / _wput)
# =====================================================================================================

static func _dune(seed: int) -> Image:
	var d := DUNE
	var im := Px.img(N, N)
	# broad sunlit and shaded swells; wind ripples on them: wavy crests 8 px apart (lit lip over a
	# shaded lee), fading out in drifting patches
	for y in N:
		for x in N:
			var ph := y + 2.0 * sin(TAU * x / 32.0) + 1.2 * sin(TAU * x * 3.0 / 64.0 + 1.3)
			# broad calm swells running with the ripples: a sunlit face over open sand (32 px period)
			var sw := sin(TAU * (ph + 3.0 * sin(TAU * x / 64.0)) / 32.0) + (Px.noise(x, y, seed, 10.0, N) - 0.5) * 0.9
			var lit := sw > 0.7
			im.set_pixel(x, y, d[3] if lit else d[2])
			# a few long soft ripples (16 px apart, close tones), only in drifting patches
			if lit or Px.noise(x, y, seed + 5, 16.0, N) < 0.55:
				continue
			var k := posmod(floori(ph), 16)
			if k == 0:
				im.set_pixel(x, y, d[3])
			elif k == 1:
				im.set_pixel(x, y, DUNE_LEE)
	# rare grains and sun glints
	Terrain._scatter(im, seed + 7, 11, 0.3, func(m: Image, x: int, y: int, h: int) -> void:
		Terrain._wput(m, x, y, DUNE_LEE if h % 3 else d[4]))
	return im

## Mesa top: sun-bleached sandstone slabs, wavy bedding ledges (lit lip over a shaded step), short
## slab cracks, loose rocks and the odd tuft of dry grass.
static func _mesa(seed: int) -> Image:
	var s := SANDSTONE
	var im := Px.img(N, N)
	for y in N:
		for x in N:
			var ph := y + 2.0 * sin(TAU * x / 64.0 * 2.0 + 0.7) + 1.0 * sin(TAU * x / 64.0 * 5.0)
			var c: Color = s[3]
			# a few long bedding ledges (lit lip over one shaded row), only where the slab is exposed
			if posmod(floori(ph), 32) == 0 and Px.noise(x, y, seed + 3, 16.0, N) > 0.5:
				c = s[4]
			elif posmod(floori(ph), 32) == 1 and Px.noise(x, y - 1, seed + 3, 16.0, N) > 0.5:
				c = s[2]
			im.set_pixel(x, y, c)
	# short slab cracks (as terrain.gd's rock), sparse
	Terrain._scatter(im, seed + 4, 16, 0.45, func(m: Image, x: int, y: int, h: int) -> void:
		var ln := 3 + h % 3
		for i in ln:
			var oy := i / 2 if h % 2 else -i / 2
			Terrain._wput(m, x + i, y + oy, s[2]); Terrain._wput(m, x + i, y + oy + 1, s[4]))
	Terrain._scatter(im, seed, 16, 0.35, func(m: Image, x: int, y: int, h: int) -> void:
		Terrain._wput(m, x, y, s[4]); Terrain._wput(m, x + 1, y, s[4]); Terrain._wput(m, x + 2, y, s[3])
		Terrain._wput(m, x, y + 1, s[2]); Terrain._wput(m, x + 1, y + 1, s[1]); Terrain._wput(m, x + 2, y + 1, s[1])
		Terrain._wput(m, x + 1, y + 2, s[0]))
	return im

## Mesa wall: horizontal sandstone strata (lit top lip, shaded undercut), block joints, dark
## desert-varnish streaks running down from a few lips.
static func _strata(seed: int) -> Image:
	var s := SANDSTONE
	var im := Px.img(N, N)
	var starts := [0, 7, 12, 21, 25, 33, 39, 48, 53]    # band tops (64 px period)
	var tones := [3, 2, 4, 2, 3, 1, 3, 2, 3]
	var nb := starts.size()
	for x in N:
		# each band edge wobbles a little along x (tileable), so the strata read as rock, not brick
		var edge: Array[int] = []
		for b in nb:
			edge.append(int(starts[b]) + roundi((Px.noise(x, b * 7, seed, 9.0, N) - 0.5) * 3.0))
		for y in N:
			var b := nb - 1
			var y0: int = edge[nb - 1] - N
			for k in range(nb - 1, -1, -1):
				if y >= edge[k]:
					b = k
					y0 = edge[k]
					break
			var y1: int = edge[b + 1] if b + 1 < nb else edge[0] + (N if y >= edge[nb - 1] else 0)
			var ly := y - y0
			var bh := y1 - y0
			var t: int = tones[b]
			var c: Color = s[t]
			if Px.rand01(x, y, seed) > 0.94:
				c = s[clampi(t + (1 if Px.hash3(x, y, seed) % 2 else -1), 1, 4)]
			if ly == 0:
				c = s[mini(t + 1, 4)] if Px.rand01(x, b, seed + 1) > 0.15 else s[t]
			elif ly == bh - 1:
				c = s[0]
			elif ly == bh - 2 and bh > 4:
				c = s[maxi(t - 1, 1)]
			im.set_pixel(x, y, c)
	# a few long fractures across several bands (dark groove, its right wall lit)
	for k in 4:
		var fx := Px.hash3(k, 3, seed) % N
		var fy := Px.hash3(k, 4, seed) % N
		var ln := 14 + Px.hash3(k, 5, seed) % 18
		for i in ln:
			var x := posmod(fx + (i / 7 if k % 2 else -i / 9), N)
			var y := posmod(fy + i, N)
			im.set_pixel(x, y, s[0])
			im.set_pixel(posmod(x + 1, N), y, s[4] if i % 5 else s[3])
	# desert varnish: dark streaks hanging from a few lips
	for k in 6:
		var x := Px.hash3(k, 7, seed) % N
		var ys := Px.hash3(k, 8, seed) % N
		var ln := 6 + Px.hash3(k, 9, seed) % 14
		for i in ln:
			var y := posmod(ys + i, N)
			var c := im.get_pixel(x, y)
			if c != s[0]:
				im.set_pixel(x, y, s[1] if i < ln - 2 else s[2])
	return im

# =====================================================================================================
# Desert sprites
# =====================================================================================================

# Fronds: [angle deg (0 right, -90 up), length, droop, tone bias]; back (dark) first, front last.
const FRONDS := [
	[-105.0, 22.0, 4.0, -1.0], [-62.0, 24.0, 7.0, -0.8], [-140.0, 25.0, 9.0, -0.7],
	[-18.0, 31.0, 15.0, -0.3], [-168.0, 31.0, 16.0, -0.3],
	[-84.0, 19.0, 3.0, 0.2], [18.0, 27.0, 17.0, 0.3], [160.0, 27.0, 16.0, 0.3],
	[-36.0, 26.0, 11.0, 0.7], [-148.0, 25.0, 11.0, 0.7],
]

## Date palm: a leaning criss-cross trunk, a crown of drooping pinnate fronds, two date clusters.
static func _palm(v: int, sd: int) -> Dictionary:
	var W := 112
	var H := 118
	var c := Px.img(W, H)
	var cx := 56.0
	var gy := 112
	var ht := 76.0 - v * 12.0
	var lean := 9.0 if v == 0 else -7.0
	var top := gy - ht
	var T := Px.img(W, H)
	for y in range(int(top), gy + 1):
		var t := (gy - y) / ht
		var xc := cx + lean * t * t
		var hw := lerpf(4.8, 3.2, t)
		if y > gy - 3:
			hw += float(y - (gy - 3)) * 0.9
		for x in range(floori(xc - hw), ceili(xc + hw)):
			var u := (x + 0.5 - xc) / hw
			var i := 3 if u < -0.45 else (2 if u < 0.35 else 1)
			var dx := x - roundi(xc)
			if posmod(dx + (gy - y), 4) == 0 or posmod(dx - (gy - y), 4) == 0:
				i -= 1
			Px.put(T, x, y, PALM_BARK[clampi(i, 0, 4)])
		if posmod(gy - y, 4) == 0 and y < gy - 4:
			var side := -1.0 if posmod((gy - y) / 4, 2) == 0 else 1.0
			Px.put(T, roundi(xc + side * (hw + 0.5)), y, PALM_BARK[1] if side > 0 else PALM_BARK[3])
	Px.paste(c, T, 0, 0)
	var o := Vector2(cx + lean, top + 1.0)
	for i in FRONDS.size():
		var fd: Array = FRONDS[i]
		if fd[3] >= 0.0 and i == 5:
			# crown knot and the date clusters sit between the back and front fronds
			var K := Px.img(W, H)
			Px.shaded_ellipse(K, o.x, o.y + 1.0, 3.5, 3.0, PALM_BARK, 0, 3)
			Ch._layer_on(c, K, P.LEAF[0])
			_dates(c, o + Vector2(-4.0, 4.0), sd)
			_dates(c, o + Vector2(3.0, 5.0), sd + 1)
		var L := Px.img(W, H)
		var mir := -1.0 if v == 1 else 1.0
		var ang: float = fd[0]
		if mir < 0.0:
			ang = 180.0 - ang
		_frond(L, o, ang, fd[1] * (0.92 if v == 1 else 1.0), fd[2], fd[3])
		Ch._layer_on(c, L, P.LEAF[0])
	var t := Plants._finish(c, Vector2i(int(cx), gy), Plants.SWAY_M)
	t["sh"] = [22.0, 7.0, 10.0]
	return t

## One pinnate frond: a curved rib with comb-notched leaflets, sky side lit, underside shaded.
static func _frond(L: Image, o: Vector2, ang: float, ln: float, droop: float, bias: float) -> void:
	var r := P.LEAF
	var d := Vector2.from_angle(deg_to_rad(ang))
	var steps := int(ln * 2.5)
	for k in steps + 1:
		var t := float(k) / steps
		var p := o + d * ln * t + Vector2(0.0, droop * t * t)
		var tg := (d * ln + Vector2(0.0, 2.0 * droop * t)).normalized()
		var n := Vector2(-tg.y, tg.x)
		if n.y > 0.0:
			n = -n
		var w := 0.8 + 3.8 * sin(PI * pow(t, 0.7))
		var sl := ln * t
		var s := -w
		while s <= w:
			var a := absf(s)
			if a > 1.2 and posmod(floori(sl - a * 0.9), 3) == 0:
				s += 0.5
				continue
			var q := p + n * s
			var tone := 2.0 + bias
			if a < 0.6:
				tone = 3.3 + bias
			elif s > 0.0:
				tone = 3.0 + bias
			else:
				tone = 1.6 + bias
			if t > 0.8:
				tone += 0.4
			Px.put(L, roundi(q.x), roundi(q.y), r[clampi(floori(tone), 0, 4)])
			s += 0.5

## A hanging date cluster: a stalk and a cone of 2x2 dates.
static func _dates(c: Image, at: Vector2, sd: int) -> void:
	var L := Px.img(c.get_width(), c.get_height())
	var x0 := roundi(at.x)
	var y0 := roundi(at.y)
	Px.rect(L, x0, y0 - 2, 1, 3, P.WHEAT[2])
	var rows := [[-3, 0, 3], [-2, 1], [0]]
	for j in rows.size():
		for dx in rows[j]:
			var x: int = x0 + int(dx)
			var y: int = y0 + 1 + j * 2
			Px.put(L, x, y, DATE[3]); Px.put(L, x + 1, y, DATE[2])
			Px.put(L, x, y + 1, DATE[2]); Px.put(L, x + 1, y + 1, DATE[1])
	Ch._layer_on(c, L, DATE[0])

## Capsule shading: pseudo-normal from the nearest point on the segment (vertical = lit left,
## horizontal = lit top), ribs on vertical parts, sparse pale spines.
static func _capsule(L: Image, a: Vector2, b: Vector2, r: float, ribs: bool) -> void:
	var l := Px.LIGHT.normalized()
	var x0 := floori(minf(a.x, b.x) - r) - 1
	var x1 := ceili(maxf(a.x, b.x) + r) + 1
	var y0 := floori(minf(a.y, b.y) - r) - 1
	var y1 := ceili(maxf(a.y, b.y) + r) + 1
	var ab := b - a
	var vertical := absf(ab.x) < 0.01
	for y in range(y0, y1 + 1):
		for x in range(x0, x1 + 1):
			var p := Vector2(x + 0.5, y + 0.5)
			var t := clampf((p - a).dot(ab) / maxf(ab.length_squared(), 0.001), 0.0, 1.0)
			var dv := (p - a.lerp(b, t)) / r
			if dv.length_squared() > 1.0:
				continue
			var n := Vector3(dv.x, dv.y, sqrt(1.0 - dv.length_squared()) + 0.3).normalized()
			var s := clampf((n.dot(l) + 0.15) / 1.15, 0.0, 0.999)
			var i := 1 + int(s * 4.0)
			if ribs and vertical and (absf(dv.x + 0.42) < 0.12 or absf(dv.x - 0.22) < 0.12):
				i -= 1
			var col: Color = CACTUS[clampi(i, 0, 4)]
			if ribs and vertical and dv.y > -0.5:
				# sparse spine tufts on the rib crests, staggered between ribs
				if (absf(dv.x + 0.72) < 0.14 and posmod(y, 7) == 0) or (absf(dv.x - 0.5) < 0.14 and posmod(y + 3, 7) == 0):
					col = P.CANVAS[2] if dv.x < 0.0 else CACTUS[4]
			Px.put(L, x, y, col)

## Saguaro: a ribbed column with arms (v0 two arms and a bloom, v1 one arm).
static func _saguaro(v: int, sd: int) -> Dictionary:
	var c := Px.img(44, 66)
	var cx := 22.0
	var gy := 62
	var h := 50.0 - v * 9.0
	var arms: Array = []
	if v == 0:
		arms = [[cx - 3.0, gy - 24.0, cx - 10.0, gy - 36.0], [cx + 3.0, gy - 17.0, cx + 9.0, gy - 27.0]]
	else:
		arms = [[cx + 3.0, gy - 21.0, cx + 9.0, gy - 31.0]]
	for a in arms:
		var L := Px.img(44, 66)
		_capsule(L, Vector2(a[0], a[1]), Vector2(a[2], a[1]), 3.5, false)
		_capsule(L, Vector2(a[2], a[1]), Vector2(a[2], a[3]), 3.5, true)
		Ch._layer_on(c, L, CACTUS[0])
	var M := Px.img(44, 66)
	_capsule(M, Vector2(cx, gy - 2.0), Vector2(cx, gy - h + 5.0), 5.0, true)
	Ch._layer_on(c, M, CACTUS[0])
	if v == 0:
		var ty := int(gy - h)
		Px.rect(c, int(cx) - 1, ty, 3, 2, P.FLOWER[3])
		Px.put(c, int(cx), ty, P.FLOWER[0])
		Px.put(c, int(cx) + 1, ty + 1, P.FLOWER[1])
	return Plants._finish(c, Vector2i(int(cx), gy), 0)

## Prickly pear: overlapping round pads with spine dots and magenta fruit on the top pads.
static func _prickly(sd: int) -> Dictionary:
	var c := Px.img(40, 34)
	var gy := 30
	var pads := [[18.0, 8.0, 4.2, 5.0], [27.0, 12.0, 4.5, 5.5], [12.0, 14.0, 4.8, 5.8],
		[22.0, 22.0, 5.4, 6.4], [13.0, 24.0, 5.0, 5.8], [29.0, 25.0, 4.2, 4.8]]
	for i in pads.size():
		var pd: Array = pads[i]
		var L := Px.img(40, 34)
		Px.shaded_ellipse(L, pd[0], pd[1], pd[2], pd[3], CACTUS, 1, 4, false, 0.4)
		for yy in range(int(pd[1] - pd[3]) + 2, int(pd[1] + pd[3]) - 1, 3):
			for xx in range(int(pd[0] - pd[2]) + 2 + (yy % 2), int(pd[0] + pd[2]) - 1, 3):
				if L.get_pixel(xx, yy).a > 0.5:
					L.set_pixel(xx, yy, CACTUS[0])
					if Px.hash3(xx, yy, sd) % 3 == 0:
						Px.tint(L, xx, yy - 1, P.CANVAS[3])
		Ch._layer_on(c, L, CACTUS[0])
	for fp in [[16, 3], [20, 3], [26, 7], [30, 7]]:
		var L := Px.img(40, 34)
		Px.rect(L, fp[0], fp[1], 2, 3, P.BERRY[2])
		Px.put(L, fp[0], fp[1], P.BERRY[3])
		Px.put(L, fp[0] + 1, fp[1] + 2, P.BERRY[1])
		Ch._layer_on(c, L, P.BERRY[0])
	return Plants._finish(c, Vector2i(20, gy), 0)

# --- Camel (46x42 cell, faces right, origin = between the feet) --------------------------------------

const CW := 46
const CH := 42
const C_ORIGIN := Vector2i(21, 39)

## One leg. Walk args: dx = the foot's x offset (+ = forward), lift = how far the foot is raised, by = the
## body bob (moves the hip). Each draw row copies a row of the standing leg (upper 22-28, knee 29-30,
## shin 31-37, foot 38), offset along hip -> knee -> foot: straight while planted; lifted >= 2 the knee
## swings forward and the foot trails it. All zero = the standing leg, pixel for pixel.
static func _cleg(im: Image, x: int, near: bool, dx: int = 0, lift: int = 0, by: int = 0) -> void:
	var L := Px.img(CW, CH)
	var o := 1 if near else 0
	var top := 22 + by
	var kt := 29 - ceili(lift * 0.5)
	var ft := 38 - lift
	var kx := roundi(dx * float(kt - top) / float(ft - top)) + (1 if lift >= 2 else 0)
	for y in range(top, ft + 1):
		var r := 38
		var ox := dx
		if y < kt:
			r = 22
			ox = roundi(kx * float(y - top) / float(kt - top))
		elif y <= kt + 1:
			r = 29 + y - kt
			ox = kx
		elif y < ft:
			r = 31
			ox = kx + roundi((dx - kx) * float(y - kt - 1) / float(ft - kt - 1))
		var w := 2 if (r > 30 and r < 38) else 3
		for i in w:
			var col: Color = CAMEL[1 + o]
			if i == 0:
				col = CAMEL[2 + o]
			elif i == w - 1:
				col = CAMEL[o]
			if r == 38:
				col = CAMEL[o]
			# knee knob at 29-30; hind shins angle back from the hock
			var sx := -1 if (x < 20 and r > 30) else 0
			L.set_pixel(x + ox + i + sx - (1 if w == 3 and r > 28 else 0), y, col)
	Ch._layer_on(im, L)

## q: down (grazing), chew (0/1), tail (tip x), ear (0/1), blink; walk keys: by (body bob), hy (head bob, y),
## legs [[dx, lift] x4: far back, far front, near back, near front]. Missing walk keys = the standing camel.
static func _camel_frame(q: Dictionary) -> Image:
	var im := Px.img(CW, CH)
	var down: bool = q.get("down", false)
	var tail: int = q.get("tail", 0)
	var by: int = q.get("by", 0)
	var hy: int = q.get("hy", 0)
	var lg: Array = q.get("legs", [[0, 0], [0, 0], [0, 0], [0, 0]])
	_cleg(im, 13, false, lg[0][0], lg[0][1], by)
	_cleg(im, 27, false, lg[1][0], lg[1][1], by)
	var L := Px.img(CW, CH)
	Ch._seg(L, Vector2(10, 18 + by), Vector2(9 + tail, 26 + by), CAMEL[1])
	Px.rect(L, 8 + tail, 26 + by, 2, 3, P.HAIR[1])
	Ch._layer_on(im, L)
	# body: barrel, hump, haunch and shoulder shaded as one form
	L = Px.img(CW, CH)
	Px.ellipse(L, 20.0, 20.5 + by, 10.5, 5.5, CAMEL[2])
	Px.ellipse(L, 21.0, 23.0 + by, 8.0, 3.5, CAMEL[2])     # round belly
	Px.ellipse(L, 19.5, 13.5 + by, 6.8, 6.8, CAMEL[2])     # round hump
	Px.ellipse(L, 13.0, 21.5 + by, 4.0, 4.8, CAMEL[2])
	Px.ellipse(L, 28.0, 20.0 + by, 4.0, 4.5, CAMEL[2])
	Ch._shade_blob(L, 19.0, 16.5 + by, 12.5, 9.5, CAMEL, 1, 4)
	Ch._layer_on(im, L)
	_cleg(im, 15, true, lg[2][0], lg[2][1], by)
	_cleg(im, 29, true, lg[3][0], lg[3][1], by)
	# neck: forward and down from the shoulder, then up to the head (or down to graze)
	L = Px.img(CW, CH)
	var a := Vector2(29.0, 18.5 + by)
	var k := Vector2(36.0, 22.0) if down else Vector2(37.5, 22.0)
	var b := Vector2(37.0, 32.0) if down else Vector2(38.0, 11.0)
	k.y += (by + hy) * 0.5
	b.y += hy
	_tube(L, a, k, b, 4.2, 2.6, CAMEL[2])
	Ch._shade_blob(L, 33.0, 17.0 + (by + hy) * 0.5, 7.0, 10.0, CAMEL, 1, 4)
	Ch._layer_on(im, L)
	# head: long skull, drooping lip, small ear, heavy-lidded eye
	L = Px.img(CW, CH)
	var hc := Vector2(38.5, 34.5) if down else Vector2(40.0, 9.0)
	var mz := Vector2(40.0, 37.0) if down else Vector2(43.5, 10.5)
	hc.y += hy
	mz.y += hy
	Px.shaded_ellipse(L, hc.x, hc.y, 3.2 if down else 4.2, 3.2 if down else 2.6, CAMEL, 1, 4, false, 0.6)
	Px.shaded_ellipse(L, mz.x, mz.y, 2.3, 1.9, CAMEL, 1, 3, false, 0.6)
	var chew: int = q.get("chew", 0)
	if down and chew == 1:
		Px.put(L, roundi(mz.x) + 2, roundi(mz.y), P.GRASS[3])
	var ear: int = q.get("ear", 0)
	Px.rect(L, roundi(hc.x) - 3, roundi(hc.y) - 3 - ear, 2, 2, CAMEL[1])
	Px.put(L, roundi(mz.x) + 1, roundi(mz.y), P.INK_SOFT)
	if q.get("blink", false):
		Px.rect(L, roundi(hc.x), roundi(hc.y) - 1, 2, 1, CAMEL[0])
	else:
		Px.put(L, roundi(hc.x), roundi(hc.y) - 1, P.INK)
		Px.put(L, roundi(hc.x) + 1, roundi(hc.y) - 1, P.INK)
		Px.put(L, roundi(hc.x), roundi(hc.y) - 2, CAMEL[1])
	Ch._layer_on(im, L)
	Ch._ink(im)
	return im

# --- Scorpion (28x22 cell, faces right) --------------------------------------------------------------

const S_ORIGIN := Vector2i(13, 18)

## f: tail lift + upper claw (0/1). Walk keys in q: by (body y), legs [[dx, lift] x4, back to front], far
## (the far side's legs, same form, drawn behind in the darkest tone), sway (tail x, upper segments
## and stinger). Missing keys = the resting scorpion.
static func _scorpion_frame(f: int, q: Dictionary = {}) -> Image:
	var im := Px.img(28, 22)
	var r := CHITIN_DRY
	var by: int = q.get("by", 0)
	var sw: float = q.get("sway", 0.0)
	var L := Px.img(28, 22)
	var fl: Array = q.get("far", [])
	for k in fl.size():
		var fx := 9 + k * 2
		Ch._seg(L, Vector2(fx, 14 + by), Vector2(fx - 2 + k + fl[k][0], 17 - fl[k][1]), r[0])
	var lg: Array = q.get("legs", [[0, 0], [0, 0], [0, 0], [0, 0]])
	for k in 4:
		var lx := 8 + k * 2
		Ch._seg(L, Vector2(lx, 14 + by), Vector2(lx - 2 + k + lg[k][0], 17 - lg[k][1]), r[1])
	Ch._layer_on(im, L)
	# tail: segments arching over the back, amber stinger
	var lift := float(f) - by
	var pts := [Vector2(6.5, 12.0 + by), Vector2(5.0, 9.5 - lift * 0.5 + by * 0.5), Vector2(5.5 + sw * 0.5, 6.5 - lift),
		Vector2(8.0 + sw, 4.5 - lift), Vector2(11.0 + sw, 4.0 - lift)]
	for p: Vector2 in pts:
		L = Px.img(28, 22)
		Px.shaded_ellipse(L, p.x, p.y, 1.8, 1.6, r, 0, 3, false, 0.6)
		Ch._layer_on(im, L, r[0])
	L = Px.img(28, 22)
	Px.shaded_ellipse(L, 13.0 + sw, 5.5 - lift, 1.7, 1.6, [P.BRASS[1], P.BRASS[2], P.BRASS[3]], 0, 2, false, 0.6)
	Px.put(L, 14 + roundi(sw), roundi(7.5 - lift), P.INK_SOFT)
	Ch._layer_on(im, L, r[0])
	# body: segmented abdomen + head
	L = Px.img(28, 22)
	Px.shaded_ellipse(L, 11.0, 13.5 + by, 5.5, 3.2, r, 0, 3, false, 0.5)
	for sx in [8, 10, 12, 14]:
		for yy in range(11 + by, 17 + by):
			if L.get_pixel(sx, yy).a > 0.5 and yy > 11 + by:
				L.set_pixel(sx, yy, r[0])
	Ch._layer_on(im, L)
	L = Px.img(28, 22)
	Px.shaded_ellipse(L, 16.5, 13.8 + by, 3.0, 2.6, r, 0, 3, false, 0.5)
	Ch._layer_on(im, L)
	# pincers
	L = Px.img(28, 22)
	Ch._seg(L, Vector2(18, 13 + by), Vector2(21, 10 + f + by), r[2])
	Ch._seg(L, Vector2(18, 15 + by), Vector2(21, 16 + by), r[2])
	Px.shaded_ellipse(L, 23.0, 9.5 + f + by, 2.6, 1.8, r, 0, 3, false, 0.5)
	Px.shaded_ellipse(L, 23.0, 16.0 + by, 2.6, 1.8, r, 0, 3, false, 0.5)
	Px.put(L, 25, 10 + f + by, CLEAR)
	Px.put(L, 25, 16 + by, CLEAR)
	Ch._layer_on(im, L)
	Px.put(im, 18, 12 + by, P.BRASS[3])
	Ch._ink(im)
	return im

# =====================================================================================================
# Desert panel
# =====================================================================================================

static func _desert() -> Dictionary:
	var g := {
		".": ["desert_dune", 3.0, 5.0, 4.0, DUNE[0]],
		"p": ["desert_pan", 2.0, 3.0, 2.0, HARDPAN[0]],
		"r": ["desert_reg", 2.5, 3.0, 2.0, DS_VARNISH[0]],
		"o": ["desert_oasis", 6.0, 6.0, 5.0, DS_OASIS[0]],
		"c": ["desert_coast", 1.0, 4.0, 3.0, HARDPAN[0]],
		"~": ["desert_water", 0.0, 0.0, 0.0, DS_WATER[0]],
		"M": ["desert_mesa", 9.0, 4.0, 2.0, P.INK],
	}
	var m := Hub.grid(".")
	# the mesa: a plateau across the top, its stepped south rim crossing the 2x view
	for x in Hub.MAP_W:
		var rim := 11 + int(Px.noise(x, 0, 61, 4.0) * 4.0)
		for y in rim + 1:
			Hub.put(m, x, y, "M")
	Hub.stamp(m, 11, 12, [
		"MMMMMMMMMM",
		"MMMMMMMMMM",
		"MMMMMMMMMM",
		"....MMMMMM",
		"......MMM.",
	])
	# a butte and lone rock pillars
	Hub.blob(m, 25.5, 28.0, 3.0, 2.0, "M", 62, 0.25)
	for pp in [[5, 22], [9, 27], [28, 20], [20, 33]]:
		Hub.put(m, pp[0], pp[1], "M")
	# hardpan flats
	for bp in [[18.5, 18.2, 1.6, 0.9], [4.0, 18.0, 2.5, 1.6], [22.0, 24.0, 2.6, 1.6], [12.0, 31.0, 3.0, 1.8], [29.0, 32.0, 2.0, 1.5]]:
		Hub.blob(m, bp[0], bp[1], bp[2], bp[3], "p", 70 + int(bp[0]), 0.35, ".")
	# gibber plains (reg) along the mesa foot: one under the copper outcrop in the 2x view, two off-view
	for rp in [[12.6, 16.6, 2.6, 1.2], [24.5, 16.8, 4.0, 1.9], [3.5, 14.8, 3.2, 1.6]]:
		Hub.blob(m, rp[0], rp[1], rp[2], rp[3], "r", 90 + int(rp[0]), 0.35, ".")
	# close the reg along the mesa foot: a dune cell under the rim with reg beside it read as a flat patch
	for _pass in 2:
		var foot_r: Array = []
		for y in range(1, Hub.MAP_H):
			for x in Hub.MAP_W:
				if Hub.at(m, x, y) == "." and Hub.at(m, x, y - 1) == "M" \
						and (Hub.at(m, x - 1, y) == "r" or Hub.at(m, x + 1, y) == "r"):
					foot_r.append(Vector2i(x, y))
		for fc in foot_r:
			Hub.put(m, fc.x, fc.y, "r")
	# the oasis (in the 2x view) and a smaller one off to the south-west: spring water in a salt shore,
	# the damp oasis floor around it (it reaches the water under palm/0 and where the camel grazes)
	Hub.blob(m, 13.6, 21.3, 4.1, 2.9, "o", 64, 0.3, ".p")
	Hub.stamp(m, 11, 19, [          # hand-laid pool: stepped outline inside the 2x view, palms on its rim
		"ooccooo",
		"oc~~~co",
		"c~~~~~o",
		"c~~~~co",
		"oc~~co",
		"  cc",
	])
	Hub.blob(m, 5.5, 31.0, 3.3, 2.5, "o", 66, 0.3, ".p")
	Hub.blob(m, 5.5, 31.0, 1.4, 1.0, "~", 67, 0.2)
	for y in range(26, Hub.MAP_H):
		for x in 12:
			if Hub.at(m, x, y) != "o":
				continue
			for d: Vector2i in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
				if Hub.at(m, x + d.x, y + d.y) == "~":
					Hub.put(m, x, y, "c")
					break
	var o: Array = []
	# --- hand-laid 2x view ---
	o.append(Hub.obj("bio/desert/palm/0", 15.15, 19.75, false, true))
	o.append(Hub.obj("bio/desert/palm/1", 12.55, 19.45, false, true))
	o.append(Hub.obj("bio/desert/camel/graze", 17.25, 21.5, true))
	o.append(Hub.obj("shadow/l", 17.3, 21.5))
	o.append(Hub.obj("bio/desert/cactus/0", 18.75, 19.4))
	o.append(Hub.obj("bio/desert/cactus/2", 17.0, 18.0))
	o.append(Hub.obj("bio/desert/cactus/1", 19.3, 22.0))
	o.append(Hub.obj("bio/desert/deposit/copper/0", 13.2, 16.85))
	o.append(Hub.obj("bio/desert/scorpion/idle", 18.55, 20.4))
	o.append(Hub.obj("shadow/s", 18.6, 20.4))
	# --- the rest of the map ---
	Hub.scatter(m, ".", ["bio/desert/cactus/0", "bio/desert/cactus/1", "bio/desert/cactus/2"], 0.05, 81, o)
	Hub.scatter(m, "p", ["bio/desert/deposit/copper/0"], 0.12, 82, o)
	Hub.scatter(m, "o", ["bio/desert/palm/0", "bio/desert/palm/1"], 0.45, 83, o, true, TREE_SKIP)
	Hub.scatter(m, ".", ["bio/desert/scorpion/idle"], 0.008, 84, o)
	for cm in [[24.0, 31.5, false], [25.6, 32.3, true], [8.0, 30.5, true], [27.5, 22.5, false]]:
		o.append(Hub.obj("bio/desert/camel/" + ("idle" if cm[2] else "graze"), cm[0], cm[1], cm[2]))
		o.append(Hub.obj("shadow/l", cm[0], cm[1]))
	# green tufts on the oasis floor (the game's own tufts)
	for y in Hub.MAP_H:
		for x in Hub.MAP_W:
			if m[y][x] != "o":
				continue
			var h := Px.hash3(x, y, 98)
			if Px.rand01(x, y, 8) < 0.35:
				o.append(["tuft/%d" % (h % 4), x * TILE + 4 + h % 24, y * TILE + 8 + (h >> 5) % 22, h % 2 == 0, true])
	return {"id": "desert", "title": "Desert", "tag": "start planet", "grounds": g, "water": "~", "mountain": "M",
		"shallow": DS_WATER[3], "cliff": "desert_cliff", "cliff_top": SANDSTONE[4],
		"nomirror": ["desert_cliff", "desert_dune", "cliff", "farmland"], "map": Hub.rows(m), "objects": o}

# #####################################################################################################
# END DESERT
# #####################################################################################################

# #####################################################################################################
# BADLANDS (lane dry-badlands edits only between this banner and "END BADLANDS")
# #####################################################################################################

# --- Ramps (a later lane moves these into palette.gd) ---
# Warm, dry high ground: the warm twin of the highlands. Dark tones lean plum / slate (cool shadows),
# light tones lean peach / cream (warm light). Every hex below is unique across the badlands channels.

# ground: striped red-clay hardpan, cream and mauve strata, grey caprock, red silt
const BL_CLAY := [Color("#4b2238"), Color("#7b3540"), Color("#a84c46"), Color("#c96e54"), Color("#e39672")]
const BL_CREAM := [Color("#6b4c58"), Color("#9c7c78"), Color("#c6a88e"), Color("#e2cca6"), Color("#f4e6c4")]
const BL_MAUVE := [Color("#35253f"), Color("#563a55"), Color("#7c5868"), Color("#a27c82"), Color("#c4a29c")]
const BL_CAP := [Color("#2b2535"), Color("#463c4c"), Color("#675a64"), Color("#8e8080"), Color("#b8aa9e")]
const BL_SILT := [Color("#8a4a48"), Color("#b06a58"), Color("#cf9070"), Color("#e6b48c")]
# water: red-brown silty river (lightest = sky sheen on the ripples)
const BL_RIVER := [Color("#36283e"), Color("#583a48"), Color("#7a5050"), Color("#9e6c5c"), Color("#cfa58c")]
# foliage: juniper grey-green (+ dusty blue berries), sage silver, yucca blades, cream blooms, shaggy bark
const BL_JUNIPER := [Color("#1e2a33"), Color("#2c423f"), Color("#43594c"), Color("#62755a"), Color("#8e9a72")]
const BL_BERRY := [Color("#3c4466"), Color("#5e6c96"), Color("#93a2c4")]
const BL_SAGE := [Color("#36414a"), Color("#56665f"), Color("#7e8e80"), Color("#a7b6a0"), Color("#ccd6bc")]
const BL_YUCCA := [Color("#22383b"), Color("#355a4d"), Color("#5a8060"), Color("#93ad78")]
const BL_BLOOM := [Color("#a89478"), Color("#d4c69c"), Color("#efe6c6")]
const BL_BARK := [Color("#2a1f2e"), Color("#4a3a3e"), Color("#6e5c56"), Color("#968a78")]
# fixed: pronghorn tan + white bands, coyote grey-buff, beans, copper (chrysocolla), coal, flash flood
const BL_PRONGHORN := [Color("#4c2c36"), Color("#7c4a3e"), Color("#aa6e4c"), Color("#cd955e"), Color("#e8ba80")]
const BL_PALE := [Color("#7e7488"), Color("#aaa2ac"), Color("#d4ccc8"), Color("#f2ece0")]
const BL_COYOTE := [Color("#382c3a"), Color("#5a4a50"), Color("#807062"), Color("#a8957a"), Color("#cdbb98")]
const BL_BEAN := [Color("#1c3634"), Color("#2a563c"), Color("#467a42"), Color("#72a050"), Color("#a8c46c")]
const BL_POD := [Color("#5e4434"), Color("#8e6c4a"), Color("#bc9a64"), Color("#e2c88c")]
const BL_COPPER := [Color("#1d3f4a"), Color("#2b7882"), Color("#4eaeac"), Color("#98dacb")]
const BL_COAL := [Color("#221c2a"), Color("#38303f"), Color("#554c5c"), Color("#837a8a")]
const BL_FLOOD := [Color("#4a2e3c"), Color("#704436"), Color("#985e44"), Color("#c08458"), Color("#e4c49a")]

const BADLANDS_CHANNELS := {
	"foliage": ["BL_JUNIPER", "BL_BERRY", "BL_SAGE", "BL_YUCCA", "BL_BLOOM", "BL_BARK"],
	"ground": ["BL_CLAY", "BL_CREAM", "BL_MAUVE", "BL_CAP", "BL_SILT"],
	"water": ["BL_RIVER"],
	"fixed": ["BL_PRONGHORN", "BL_PALE", "BL_COYOTE", "BL_BEAN", "BL_POD", "BL_COPPER", "BL_COAL", "BL_FLOOD"],
}
const BADLANDS_VARIANTS := {
	"foliage": [{}, {
		"_name": "monsoon green",
		"BL_JUNIPER": [Color("#1c2d30"), Color("#2a4a3c"), Color("#40664a"), Color("#628a56"), Color("#93b06e")],
		"BL_SAGE": [Color("#34443f"), Color("#526c58"), Color("#789a76"), Color("#a2c092"), Color("#c8dcae")],
		"BL_YUCCA": [Color("#1f3a36"), Color("#2f6048"), Color("#52895a"), Color("#8cb872")],
		"BL_BLOOM": [Color("#8a7898"), Color("#b4a2c0"), Color("#ddd0e2")],
	}, {
		"_name": "frosted blue",
		"BL_JUNIPER": [Color("#1e2836"), Color("#2c3e48"), Color("#435a5e"), Color("#62786e"), Color("#8e9e8a")],
		"BL_BERRY": [Color("#40486e"), Color("#66749e"), Color("#9eacd0")],
		"BL_SAGE": [Color("#384250"), Color("#58666c"), Color("#808e90"), Color("#aab8b4"), Color("#d0dad4")],
		"BL_YUCCA": [Color("#243840"), Color("#365656"), Color("#587c6c"), Color("#90a888")],
		"BL_BLOOM": [Color("#8c8072"), Color("#b8ac94"), Color("#ddd4ba")],
	}, {
		"_name": "drought straw",
		"BL_JUNIPER": [Color("#2a2a30"), Color("#3e4238"), Color("#5a5c44"), Color("#7e7a52"), Color("#aaa06a")],
		"BL_SAGE": [Color("#45403f"), Color("#6a665a"), Color("#928c76"), Color("#bab294"), Color("#dcd4b4")],
		"BL_YUCCA": [Color("#2e3634"), Color("#4a5844"), Color("#727c52"), Color("#a8aa6c")],
		"BL_BLOOM": [Color("#9a7c5c"), Color("#c8a878"), Color("#e8d4a4")],
	}],
	"ground": [{}, {
		"_name": "painted hills",
		"BL_CLAY": [Color("#4e1f34"), Color("#80303e"), Color("#a94440"), Color("#c9644a"), Color("#e48c62")],
		"BL_CREAM": [Color("#6e4a40"), Color("#a07450"), Color("#c89a5c"), Color("#e2be78"), Color("#f2dca0")],
		"BL_MAUVE": [Color("#2a1d32"), Color("#40283e"), Color("#5c3a4c"), Color("#7e5460"), Color("#a07476")],
	}, {
		"_name": "pale caprock",
		"BL_CLAY": [Color("#5a3440"), Color("#8a5250"), Color("#b47a62"), Color("#d4a07c"), Color("#ecc69c")],
		"BL_CREAM": [Color("#76606a"), Color("#a8948e"), Color("#cec0aa"), Color("#e8dcc2"), Color("#f6eedc")],
		"BL_MAUVE": [Color("#3e3446"), Color("#625466"), Color("#887a84"), Color("#aca09e"), Color("#ccc2b6")],
		"BL_CAP": [Color("#33303c"), Color("#524c56"), Color("#767070"), Color("#a09a92"), Color("#c8c2b4")],
		"BL_SILT": [Color("#987062"), Color("#bc9278"), Color("#d8b496"), Color("#ecd2b0")],
	}, {
		"_name": "ochre hoodoos",
		"BL_CLAY": [Color("#52263a"), Color("#8a3e42"), Color("#ba5a48"), Color("#dc8256"), Color("#f0aa76")],
		"BL_CREAM": [Color("#784c5a"), Color("#ae7c7c"), Color("#d6a896"), Color("#efccb2"), Color("#fae6d2")],
		"BL_MAUVE": [Color("#3c2440"), Color("#663a52"), Color("#925866"), Color("#ba7e7e"), Color("#daa496")],
		"BL_SILT": [Color("#9a5244"), Color("#c27454"), Color("#dc9868"), Color("#f0bc88")],
	}],
	"water": [{}, {
		"_name": "clear spring",
		"BL_RIVER": [Color("#26344e"), Color("#334e68"), Color("#476c80"), Color("#6a8e96"), Color("#a8c2b8")],
	}, {
		"_name": "monsoon mud",
		"BL_RIVER": [Color("#42283a"), Color("#6a3c40"), Color("#925444"), Color("#b8704e"), Color("#dca070")],
	}, {
		"_name": "jade pool",
		"BL_RIVER": [Color("#1f3440"), Color("#2a4c52"), Color("#3a6a64"), Color("#5a8c78"), Color("#94b89a")],
	}],
	"fixed": [{}],
}
const BADLANDS_SHARED := [P.INK, P.INK_SOFT, P.WHITE, P.METAL]

## Seeds: badlands assets use seed + 3000 .. 3999: grounds 3000-3099, flora / rocks / crop 3100-3499,
## creatures / FX 3500-3899, panel 3900-3999.
static func _build_badlands(s, seed: int, m: Dictionary) -> void:
	_bl_grounds(s, seed, m)
	_bl_flora(s, seed, m)
	_bl_fauna(s, seed, m)

# ---- BL GROUNDS + PANEL (sub-lane bl-grounds edits only between this line and its END line) ----

## Kind -> [ground layer, priority, spread, wobble, edge = the ground's darkest drawn tone].
const BADLANDS_GROUNDS := {
	0: ["badlands_clay", 6.0, 4.0, 3.0, BL_CLAY[1]],       # OPEN: crisp hardpan edge
	1: ["badlands_scrub", 7.0, 5.0, 5.0, BL_MAUVE[0]],     # FOREST: litter spills over the clay
	2: ["badlands_talus", 4.0, 4.0, 4.0, BL_MAUVE[0]],     # ROCK: jagged scree edge
	3: ["badlands_coast", 1.0, 4.0, 3.0, BL_SILT[0]],      # SHORE
	4: ["badlands_water", 0.0, 0.0, 0.0, BL_RIVER[1]],     # WATER
	5: ["badlands_mesa", 9.0, 4.0, 2.0, BL_CAP[0]],        # HIGH
}

static func _bl_grounds(s, seed: int, m: Dictionary) -> void:
	_g(s, m, "badlands_clay", _bl_clay(seed + 3000))
	_g(s, m, "badlands_scrub", _bl_scrub(seed + 3001))
	_g(s, m, "badlands_talus", _bl_talus(seed + 3002))
	_g(s, m, "badlands_coast", _bl_coast(seed + 3003))
	_g(s, m, "badlands_water", _bl_water(seed + 3004))
	_g(s, m, "badlands_wash", _bl_wash(seed + 3005))
	_g(s, m, "badlands_mesa", _bl_mesa(seed + 3006))
	_g(s, m, "badlands_cliff", _bl_cliff(seed + 3007))

## Bedding phase (px) at x, y: gently wavy horizontal layers, tileable (64 px period in x).
static func _bl_ph(x: int, y: int, seed: int) -> float:
	return y + 1.5 * sin(TAU * x / 64.0 + 0.9) + 1.0 * sin(TAU * x * 2.0 / 64.0 + 1.3) \
		+ (Px.noise(x, y, seed, 16.0, N) - 0.5) * 2.0

## Striped red-clay hardpan: _cracked plates, two soft lighter bands (dithered edges), two thin broken
## strata stripes (cream, mauve), sparse grit. The most common tile: calm and low contrast.
static func _bl_clay(seed: int) -> Image:
	var r := BL_CLAY
	var im := _cracked(seed, r, 5, 0.45)
	# one plate tone: the big lit plates (r[3] where _cracked's seed + 7 noise >= 0.72) read as one blob
	# repeated every tile, so fold them back to r[2]; crack lips (r[3] under a crack) stay
	for y in N:
		for x in N:
			if im.get_pixel(x, y) == r[3] and im.get_pixel(x, posmod(y - 1, N)) != r[1] \
					and Px.noise(x, y, seed + 7, 16.0, N) >= 0.72:
				im.set_pixel(x, y, r[2])
	# break the net up (a fine, broken crack net): drop ~40% of the crack runs and their lit lips
	for y in N:
		for x in N:
			if im.get_pixel(x, y) != r[1] or Px.noise(x, y, seed + 13, 8.0, N) >= 0.42:
				continue
			im.set_pixel(x, y, r[2])
			var yb := posmod(y + 1, N)
			if im.get_pixel(x, yb) == r[3]:
				im.set_pixel(x, yb, r[2])
	# a fine dithered mottle (small cells, so nothing big repeats tile to tile)
	for y in N:
		for x in N:
			if im.get_pixel(x, y) == r[2] and (x + y) % 2 == 0 and Px.noise(x, y, seed + 20, 6.0, N) > 0.7:
				im.set_pixel(x, y, r[3])
	for y in N:
		for x in N:
			var c := im.get_pixel(x, y)
			if c == r[1]:
				continue                                   # cracks and grit stay
			var ph := _bl_ph(x, y, seed + 11)
			var b := sin(TAU * ph / 32.0)
			if c == r[2] and (b > 0.85 or (b > 0.55 and (x + y) % 2 == 0)):
				im.set_pixel(x, y, r[3])
			var k := posmod(floori(ph), 64)
			if (k == 13 or k == 45) and Px.noise(x, y, seed + 12, 12.0, N) > 0.35:
				im.set_pixel(x, y, BL_CREAM[2] if k == 13 else BL_MAUVE[3])
	return im

## Juniper-scrub floor: darker mottled clay and mauve, coarse grit (lit top, shaded foot), fallen needle
## litter and tiny dead twigs (a dark gap under each).
static func _bl_scrub(seed: int) -> Image:
	var c := BL_CLAY
	var u := BL_MAUVE
	var im := Terrain._base(seed, [u[2], c[1], c[2], c[2]], [0.22, 0.48, 0.82], 9.0)
	var grit := func(m: Image, x: int, y: int, h: int) -> void:
		var hi: Color = BL_CREAM[1] if h % 3 == 0 else c[3]
		Terrain._wput(m, x, y, hi); Terrain._wput(m, x + 1, y, hi if h % 2 else c[2])
		Terrain._wput(m, x, y + 1, u[1]); Terrain._wput(m, x + 1, y + 1, u[1])
	Terrain._scatter(im, seed + 4, 5, 0.75, grit)
	var needles := func(m: Image, x: int, y: int, h: int) -> void:
		var t: Color = BL_CAP[3] if h % 2 else u[3]
		var d := 1 if h % 4 < 2 else -1
		for i in 3:
			Terrain._wput(m, x + i, y + (i * d) / 2, t)
		Terrain._wput(m, x + 1, y + 2, u[1])
	Terrain._scatter(im, seed + 5, 6, 0.6, needles)
	var twig := func(m: Image, x: int, y: int, h: int) -> void:
		var ln := 4 + h % 3
		for i in ln:
			var oy := -i / 3 if h % 2 else i / 3
			Terrain._wput(m, x + i, y + oy, BL_CAP[4] if i < 2 else BL_CAP[3])
			Terrain._wput(m, x + i, y + oy + 1, u[0])
		Terrain._wput(m, x + 3, y - 1, BL_CAP[3])
	Terrain._scatter(im, seed + 6, 16, 0.55, twig)
	return im

## Broken banded scree: angular chips and a few slabs of caprock, cream and red clay, each lit on its top
## edge and left face, shaded on its foot and right, with a dark gap under it; mauve clay dust between.
static func _bl_talus(seed: int) -> Image:
	var u := BL_MAUVE
	var im := Terrain._base(seed, [u[1], u[2], BL_CLAY[1], BL_CLAY[2]], [0.2, 0.45, 0.75], 8.0)
	var chip := func(m: Image, x: int, y: int, h: int) -> void:
		var r: Array = [BL_CAP, BL_CREAM, BL_CLAY, BL_CAP, BL_CLAY][h % 5]
		var big := (h >> 4) % 4 == 0
		var w := (6 + h % 4) if big else (3 + h % 3)
		var ht := (3 + (h >> 2) % 2) if big else (2 + (h >> 3) % 2)
		var sk := 1 if (h >> 6) % 2 else -1             # lean of the side faces
		var cut := (h >> 7) % 2 == 0                     # which top corner is broken off
		for j in ht:
			var x0 := x + (j * sk) / 2
			for i in w:
				if j == 0 and ((i == 0 and cut) or (i == w - 1 and not cut)):
					continue
				var t: Color = r[2]
				if j == 0:
					t = r[4] if i < w - 1 else r[3]
				elif i == 0:
					t = r[3]
				elif j == ht - 1 or i == w - 1:
					t = r[1]
				Terrain._wput(m, x0 + i, y + j, t)
		var xb := x + ((ht - 1) * sk) / 2
		for i in range(1, w + 1):
			Terrain._wput(m, xb + i, y + ht, u[0])
	Terrain._scatter(im, seed + 4, 9, 0.8, chip)
	var bit := func(m: Image, x: int, y: int, h: int) -> void:
		Terrain._wput(m, x, y, BL_CREAM[3] if h % 3 == 0 else BL_CAP[3]); Terrain._wput(m, x, y + 1, u[0])
	Terrain._scatter(im, seed + 5, 6, 0.3, bit)
	return im

## Red silt shore: soft mottled silt, ripple marks (lit crest over a shaded trough) in drifting patches,
## a dried patch of mud cracks (_cracked in silt, dithered in), dark damp specks.
static func _bl_coast(seed: int) -> Image:
	var s := BL_SILT
	var im := Terrain._base(seed, [s[1], s[2], s[2], s[3]], [0.2, 0.55, 0.88], 12.0)
	var mud := _cracked(seed + 1, s, 4, 0.4)
	for y in N:
		for x in N:
			var dry := Px.noise(x, y, seed + 2, 21.0, N)
			if dry > 0.64 or (dry > 0.6 and (x + y) % 2 == 0):
				im.set_pixel(x, y, mud.get_pixel(x, y))
				continue
			if Px.noise(x, y, seed + 3, 16.0, N) < 0.45:
				continue
			var ph := y + 1.5 * sin(TAU * x / 32.0 + 0.4) + 0.8 * sin(TAU * x * 3.0 / 64.0)
			var k := posmod(floori(ph), 6)
			if k == 0:
				im.set_pixel(x, y, s[3])
			elif k == 1:
				im.set_pixel(x, y, s[1])
	var speck := func(m: Image, x: int, y: int, h: int) -> void:
		Terrain._wput(m, x, y, s[0])
	Terrain._scatter(im, seed + 5, 9, 0.4, speck)
	return im

## Red-brown silty river: an opaque mottled body, slow current streaks (lit crest, shaded trough below
## and downstream) and a sparing sky sheen.
static func _bl_water(seed: int) -> Image:
	var w := BL_RIVER
	var im := Px.img(N, N)
	for y in N:
		for x in N:                                        # long, low deep lanes along the flow (y x3)
			var n := Px.noise(x, y * 3, seed, 32.0, N)
			var deep := n < 0.36 or (n < 0.43 and (x + y) % 2 == 0)
			im.set_pixel(x, y, w[1] if deep else w[2])
	# ripple dashes: thin lit lines along the flow (no shadow under them, so they read as water, not sticks)
	var streak := func(m: Image, x: int, y: int, h: int) -> void:
		var ln := 4 + h % 8
		for i in ln:
			Terrain._wput(m, x + i, y, w[3])
		if h % 3 == 0:                                 # a paired shorter dash behind
			for i in ln / 2:
				Terrain._wput(m, x + i + 3, y + 2, w[3])
	Terrain._scatter(im, seed, 8, 0.75, streak)
	var sheen := func(m: Image, x: int, y: int, h: int) -> void:
		Terrain._wput(m, x, y, w[4]); Terrain._wput(m, x + 1, y, w[4]); Terrain._wput(m, x + 2, y, w[3])
	Terrain._scatter(im, seed + 1, 13, 0.4, sheen)
	return im

## Dry flash-flood wash: a pale sand channel with flow streaks running across, rounded cobbles of caprock
## and red clay lying long-way with the flow (lit top-left, shaded foot, a short shadow), pebbles.
static func _bl_wash(seed: int) -> Image:
	var c := BL_CREAM
	var im := Terrain._base(seed, [c[2], c[3], c[3], c[4]], [0.25, 0.6, 0.9], 12.0)
	var flow := func(m: Image, x: int, y: int, h: int) -> void:
		var ln := 5 + h % 5
		for i in ln:
			Terrain._wput(m, x + i, y, c[4] if i < ln - 1 else c[3])
			Terrain._wput(m, x + i + 1, y + 1, c[2])
	Terrain._scatter(im, seed + 1, 8, 0.7, flow)
	var cob := func(m: Image, x: int, y: int, h: int) -> void:
		var r: Array = BL_CAP if h % 3 else BL_CLAY
		var rx := 2.0 + h % 3
		var ry := 1.5 + ((h >> 3) % 2) * 0.5
		for pass_i in 2:
			for j in range(-2, 3):
				for i in range(-4, 6):
					var nx := (i + 0.5) / rx
					var ny := (j + 0.5) / ry
					if nx * nx + ny * ny > 1.0:
						continue
					if pass_i == 0:
						Terrain._wput(m, x + i + 1, y + j + 1, c[1])     # shadow on the sand
						continue
					var t: Color = r[2]
					if nx + ny < -0.7:
						t = r[4]
					elif nx + ny < -0.1:
						t = r[3]
					elif nx + ny > 0.9:
						t = r[1]
					Terrain._wput(m, x + i, y + j, t)
	Terrain._scatter(im, seed + 2, 9, 0.65, cob)
	var peb := func(m: Image, x: int, y: int, h: int) -> void:
		Terrain._wput(m, x, y, BL_CAP[3]); Terrain._wput(m, x + 1, y, BL_CLAY[3] if h % 2 else BL_CAP[2])
		Terrain._wput(m, x, y + 1, c[1])
	Terrain._scatter(im, seed + 3, 5, 0.35, peb)
	return im

## Mesa top: grey caprock in desert _mesa's hand (long bedding ledges, short slab cracks, loose rocks),
## a faint dithered mottle and cream grit blown up off the strata.
static func _bl_mesa(seed: int) -> Image:
	var s := BL_CAP
	var im := Px.img(N, N)
	for y in N:
		for x in N:
			var ph := y + 2.0 * sin(TAU * x / 64.0 * 2.0 + 0.7) + 1.0 * sin(TAU * x / 64.0 * 5.0)
			var c: Color = s[3]
			if posmod(floori(ph), 32) == 0 and Px.noise(x, y, seed + 3, 16.0, N) > 0.5:
				c = s[4]
			elif posmod(floori(ph), 32) == 1 and Px.noise(x, y - 1, seed + 3, 16.0, N) > 0.5:
				c = s[2]
			im.set_pixel(x, y, c)
	var crack := func(m: Image, x: int, y: int, h: int) -> void:
		var ln := 3 + h % 3
		for i in ln:
			var oy := i / 2 if h % 2 else -i / 2
			Terrain._wput(m, x + i, y + oy, s[2]); Terrain._wput(m, x + i, y + oy + 1, s[4])
	Terrain._scatter(im, seed + 4, 16, 0.45, crack)
	var rock := func(m: Image, x: int, y: int, h: int) -> void:
		Terrain._wput(m, x, y, s[4]); Terrain._wput(m, x + 1, y, s[4]); Terrain._wput(m, x + 2, y, s[3])
		Terrain._wput(m, x, y + 1, s[2]); Terrain._wput(m, x + 1, y + 1, s[1]); Terrain._wput(m, x + 2, y + 1, s[1])
		Terrain._wput(m, x + 1, y + 2, s[0])
	Terrain._scatter(im, seed, 16, 0.35, rock)
	var grit := func(m: Image, x: int, y: int, h: int) -> void:
		Terrain._wput(m, x, y, BL_CREAM[3] if h % 3 else BL_CREAM[2])
	Terrain._scatter(im, seed + 5, 6, 0.4, grit)
	return im

## Badlands cliff wall: soft banded strata (red clay, cream, mauve) between hard grey caprock ledges.
## Each band has a lit top row and a shaded foot; a caprock ledge stands out over a dark undercut; the
## soft bands are fluted by rain rills (dark groove, its right wall lit) that stop at the next ledge.
## Unlike desert_cliff's one-stone blocks and varnish.
static func _bl_cliff(seed: int) -> Image:
	# Starts sit 2..61 so the +-2 px edge wobble never leaves the tile (keeps the vertical wrap seamless).
	var bands := [[2, BL_CAP, 3, true], [7, BL_CLAY, 2, false], [16, BL_CREAM, 2, false], [20, BL_CLAY, 3, false],
		[28, BL_MAUVE, 3, false], [34, BL_CLAY, 2, false], [43, BL_CAP, 3, true], [47, BL_CREAM, 2, false],
		[51, BL_CLAY, 3, false], [59, BL_MAUVE, 2, false]]
	var nb := bands.size()
	var im := Px.img(N, N)
	var bi := PackedByteArray()
	bi.resize(N * N)
	for x in N:
		var edge: Array[int] = []
		for b in nb:
			edge.append(int(bands[b][0]) + roundi((Px.noise(x, b * 7, seed, 9.0, N) - 0.5) * 3.0))
		for y in N:
			var b := nb - 1
			var y0: int = edge[nb - 1] - N
			for k in range(nb - 1, -1, -1):
				if y >= edge[k]:
					b = k
					y0 = edge[k]
					break
			var y1: int = edge[b + 1] if b + 1 < nb else edge[0] + (N if y >= edge[nb - 1] else 0)
			var ly := y - y0
			var bh := y1 - y0
			var r: Array = bands[b][1]
			var t: int = bands[b][2]
			var hard: bool = bands[b][3]
			var under: bool = bands[posmod(b - 1, nb)][3]
			var c: Color = r[t]
			if Px.rand01(x, y, seed) > 0.93:
				c = r[clampi(t + (1 if Px.hash3(x, y, seed) % 2 else -1), 1, 4)]
			if under and ly <= 1:
				c = r[maxi(t - 2, 0)] if ly == 0 else r[maxi(t - 1, 1)]
			elif ly == 0:
				c = r[mini(t + 1, 4)]
			elif ly == 1 and hard:
				c = r[4] if Px.rand01(x, y, seed + 1) > 0.3 else r[3]
			elif ly == bh - 1:
				c = r[0] if hard else r[maxi(t - 2, 0)]
			elif ly == bh - 2 and bh > 4:
				c = r[maxi(t - 1, 1)]
			im.set_pixel(x, y, c)
			bi[y * N + x] = b
	# rain flutes: each starts under a caprock ledge (6 under the upper one, 4 under the lower), runs down
	# the soft bands, stops at the next ledge or dies out in a dithered tail
	for k in 10:
		var x := (Px.hash3(k, 11, seed) % 8) * 8 + Px.hash3(k, 12, seed) % 6
		var ys: int = int(bands[1 if k < 6 else 7][0]) + 3
		var ln := 10 + Px.hash3(k, 13, seed) % 20
		for i in ln:
			var y := posmod(ys + i, N)
			var b: int = bi[y * N + x]
			if bands[b][3]:
				break                                      # a rill stops at a caprock ledge
			if i >= ln - 4 and i % 2 == 1:
				continue
			var r: Array = bands[b][1]
			var t: int = bands[b][2]
			im.set_pixel(x, y, r[maxi(t - 2, 0)])
			var x2 := posmod(x + 1, N)
			var b2: int = bi[y * N + x2]
			if not bands[b2][3]:
				var r2: Array = bands[b2][1]
				im.set_pixel(x2, y, r2[mini(int(bands[b2][2]) + 1, 4)])
	return im

## Dry wash centre row (tiles) at column x: it crosses the whole map, through the 2x view.
static func _bl_wash_y(x: int) -> float:
	return 19.6 + 1.2 * sin(x * 0.42 + 1.1) + 0.6 * sin(x * 0.9)

## River centre row (tiles) at column x, across the south.
static func _bl_river_y(x: int) -> float:
	return 29.5 + 1.4 * sin(x * 0.3 + 0.4)

static func _badlands() -> Dictionary:
	var gr := BADLANDS_GROUNDS
	var g := {
		".": gr[0], "s": gr[1], "t": gr[2], "c": gr[3], "~": gr[4], "M": gr[5],
		"w": ["badlands_wash", 2.0, 3.0, 2.0, BL_CREAM[1]],
	}
	var m := Hub.grid(".")
	# the mesa: a caprock plateau along the top, and a stepped promontory running south into the 2x view
	for x in Hub.MAP_W:
		var rim := 5 + int(Px.noise(x, 0, 71, 4.0) * 4.0)
		for y in rim + 1:
			Hub.put(m, x, y, "M")
	Hub.stamp(m, 8, 6, [
		"MMMMMMMMMMMMMMMM",
		"MMMMMMMMMMMMMMMM",
		" MMMMMMMMMMMMMMM",
		" MMMMMMMMMMMMMM ",
		"  MMMMMMMMMMMMM ",
		"   MMMMMMMMMMMM ",
		"   MMMMMMMMMMM  ",
		"    MMMMMMMMMM  ",
		"    .MMMMMMM.   ",
		"     ..MMMM.    ",
	])
	# a stepped butte to the south-west
	Hub.stamp(m, 3, 24, [
		" MMMM  ",
		"MMMMMM ",
		"MMMMMMM",
		" MMMMM.",
	])
	# scree aprons under every cliff face
	for y in range(1, Hub.MAP_H):
		for x in Hub.MAP_W:
			if Hub.at(m, x, y) != "." or Hub.at(m, x, y - 1) != "M":
				continue
			if Px.noise(x, y, 73, 2.5) > 0.3:
				Hub.put(m, x, y, "t")
				if Px.noise(x, y, 74, 2.5) > 0.62:
					Hub.put(m, x, y + 1, "t")
	# juniper scrub
	for sb in [[4.5, 21.5, 3.2, 2.0], [18.2, 21.8, 1.8, 1.0], [27.0, 15.5, 2.6, 1.4], [15.0, 25.8, 3.0, 1.5],
			[24.0, 34.0, 3.5, 1.4], [8.5, 15.2, 2.2, 1.2], [3.2, 11.4, 2.6, 1.3], [27.6, 10.6, 2.4, 1.2]]:
		Hub.blob(m, sb[0], sb[1], sb[2], sb[3], "s", 75 + int(sb[0]), 0.35, ".t")
	# the hoodoo ridge: a spine of scree between the wash and the river
	for i in 6:
		Hub.blob(m, 21.5 + i * 1.5, 25.2 - i * 0.5, 1.4, 0.9, "t", 80 + i, 0.3, ".s")
	# the dry wash: one tile wide (two in spots), each column joined to the last
	var prev := roundi(_bl_wash_y(0) - 0.5)
	for x in Hub.MAP_W:
		var yc := roundi(_bl_wash_y(x) - 0.5)
		for y in range(mini(prev, yc), maxi(prev, yc) + 1):
			Hub.put(m, x, y, "w")
		if Px.noise(x, 0, 76, 3.0) > 0.58:
			Hub.put(m, x, yc + 1, "w")
		prev = yc
	# the river across the south, two tiles wide, ringed with red silt
	prev = roundi(_bl_river_y(0) - 0.5)
	for x in Hub.MAP_W:
		var yc := roundi(_bl_river_y(x) - 0.5)
		for y in range(mini(prev, yc), maxi(prev, yc) + 2):
			Hub.put(m, x, y, "~")
		prev = yc
	for y in Hub.MAP_H:
		for x in Hub.MAP_W:
			if Hub.at(m, x, y) == "~" or Hub.at(m, x, y) == "M":
				continue
			var wet := false
			for d in [[-1, -1], [0, -1], [1, -1], [-1, 0], [1, 0], [-1, 1], [0, 1], [1, 1]]:
				if x + d[0] >= 0 and x + d[0] < Hub.MAP_W and y + d[1] >= 0 and y + d[1] < Hub.MAP_H \
						and Hub.at(m, x + d[0], y + d[1]) == "~":
					wet = true
			var bulge := (y >= 2 and Hub.at(m, x, y - 2) == "~") or (y + 2 < Hub.MAP_H and Hub.at(m, x, y + 2) == "~")
			if wet or (bulge and Px.rand01(x, y, 77) < 0.4):
				Hub.put(m, x, y, "c")
	var o: Array = []
	var b := "bio/badlands/"
	# --- hand-laid 2x view ---
	o.append(Hub.obj(b + "hoodoo/0", 19.0, 16.9))
	o.append(Hub.obj(b + "deposit/copper/0", 17.5, 16.6))
	o.append(Hub.obj(b + "juniper/0", 18.3, 22.0, false, true))
	o.append(Hub.obj(b + "sage/0", 13.3, 21.0, false, true))
	o.append(Hub.obj(b + "yucca/0", 16.8, 18.2, false, true))
	for p in [["graze", 14.6, 17.9, false], ["idle", 13.2, 17.4, true]]:
		o.append(Hub.obj(b + "pronghorn/" + p[0], p[1], p[2], p[3]))
		o.append(Hub.obj("shadow/m", p[1], p[2]))
	o.append(Hub.obj(b + "coyote/walk", 15.6, 21.6, true))
	o.append(Hub.obj("shadow/s", 15.6, 21.6))
	# --- the rest of the map ---
	Hub.scatter(m, "s", [b + "juniper/0", b + "juniper/1"], 0.4, 91, o, true, TREE_SKIP)
	Hub.scatter(m, "s", [b + "sage/0", b + "sage/1"], 0.2, 92, o, true)
	Hub.scatter(m, ".", [b + "sage/0", b + "sage/1", b + "yucca/0", b + "yucca/1"], 0.035, 93, o, true)
	Hub.scatter(m, "t", [b + "deposit/copper/0", b + "deposit/copper/1", b + "deposit/iron/0"], 0.1, 94, o)
	for i in 6:                                             # hoodoos standing along the ridge
		o.append(Hub.obj(b + "hoodoo/%d" % (i % 2), 21.6 + i * 1.5, 25.0 - i * 0.5, i % 3 == 1))
	o.append(Hub.obj(b + "deposit/coal/0", 6.2, 28.4))       # a coal seam at the butte's foot
	o.append(Hub.obj(b + "deposit/iron/0", 25.5, 15.2))
	o.append(Hub.obj(b + "deposit/copper/1", 24.0, 24.9))    # every sprite placed at least once by hand
	o.append(Hub.obj(b + "yucca/1", 2.4, 16.2, false, true))
	o.append(Hub.obj(b + "yucca/0", 6.8, 13.6, true, true))
	for i in 6:                                             # a bean patch on the river terrace
		o.append(Hub.obj(b + ("beans/ripe" if i % 3 == 2 else "beans/young"), 10.8 + (i % 3) * 0.9, 25.7 + (i / 3) * 0.8))
	o.append(Hub.obj(b + "flood", 3.0, _bl_wash_y(3) + 0.5))  # a flash flood coming down the wash
	for pn in [[8.4, 23.2, "graze", false], [9.9, 23.9, "walk", true], [6.0, 22.9, "idle", false], [24.8, 32.6, "graze", true]]:
		o.append(Hub.obj(b + "pronghorn/" + pn[2], pn[0], pn[1], pn[3]))
		o.append(Hub.obj("shadow/m", pn[0], pn[1]))
	for cy in [[21.0, 27.0, "walk", false], [28.2, 17.6, "idle", true]]:
		o.append(Hub.obj(b + "coyote/" + cy[2], cy[0], cy[1], cy[3]))
		o.append(Hub.obj("shadow/s", cy[0], cy[1]))
	return {"id": "badlands", "title": "Badlands", "tag": "start planet", "grounds": g, "water": "~", "mountain": "M",
		"shallow": BL_RIVER[3], "foam": BL_RIVER[4], "cliff": "badlands_cliff", "cliff_top": BL_CAP[4],
		"nomirror": ["badlands_clay", "badlands_scrub", "badlands_talus", "badlands_coast", "badlands_water",
			"badlands_wash", "badlands_mesa", "badlands_cliff", "cliff", "farmland"],
		"map": Hub.rows(m), "objects": o}

# ---- END BL GROUNDS + PANEL ----

# ---- BL FLORA, ROCKS, CROP (sub-lane bl-flora edits only between this line and its END line) ----

## Seeds seed + 3100 .. 3499: plants (juniper, sage, yucca) 3100-3299, rocks + crop 3300-3499.
## Private copies on badlands ramps (the savanna / plants helpers hard-code their tones):
## _bl_fl_shade_bark (from _shade_limbs: BL_BARK with stringy fibres), _bl_fl_pad (from _pad:
## BL_JUNIPER masses with berries), _bl_fl_spire (from _spire + _striped: strata beds in BL_CLAY /
## BL_CREAM / BL_MAUVE instead of RED_EARTH and ZEBRA_STRIPE).
static func _bl_flora(s, seed: int, m: Dictionary) -> void:
	_bl_fl_plants(s, seed, m)
	_bl_fl_rocks(s, seed, m)

## -- BL FL PLANTS: juniper, sage, yucca (seeds 3100-3299) --

static func _bl_fl_plants(s, seed: int, m: Dictionary) -> void:
	for v in 2:
		var t := _bl_fl_juniper(v, seed + 3100 + v * 10)
		_a(s, m, "bio/badlands/juniper/%d" % v, t["img"], t["origin"])
		var sh := Plants._shadow_sprite(t["sh"][0], t["sh"][1], t["sh"][2], 1.0)
		_a(s, m, "bio/badlands/juniper/%d.shadow" % v, sh["img"], sh["origin"])
	for v in 2:
		var g := _bl_fl_sage(v, seed + 3140 + v * 10)
		_a(s, m, "bio/badlands/sage/%d" % v, g["img"], g["origin"])
		var gsh := Plants._shadow_sprite(g["sh"][0], g["sh"][1], 1.5, 0.0)
		_a(s, m, "bio/badlands/sage/%d.shadow" % v, gsh["img"], gsh["origin"])
	for v in 2:
		var yu := _bl_fl_yucca(v, seed + 3180 + v * 10)
		_a(s, m, "bio/badlands/yucca/%d" % v, yu["img"], yu["origin"])
		var ysh := Plants._shadow_sprite(yu["sh"][0], yu["sh"][1], 2.0, 0.0)
		_a(s, m, "bio/badlands/yucca/%d.shadow" % v, ysh["img"], ysh["origin"])

## Utah juniper: a gnarled, leaning trunk of shaggy bark twisting into crooked limbs (plus one bleached
## dead snag), dense grey-green foliage masses lit top-left with gaps that show the limbs, and a
## sprinkle of dusty-blue berries. Shorter and wider than the acacia; v 0 leans right with its snag
## out left, v 1 is a low, sprawling twin-stem with its snag out right.
static func _bl_fl_juniper(v: int, sd: int) -> Dictionary:
	var W := 100
	var H := 72
	var gy := 66
	var c := Px.img(W, H)
	var B := Px.img(W, H)       # live bark
	var D := Px.img(W, H)       # dead snag
	var k: Color = BL_BARK[2]
	var cx := 46.0 if v == 0 else 52.0
	var back: Array
	var front: Array            # [x, y, rx, ry, berries]
	var shade_to := 40
	if v == 0:
		_tube(B, Vector2(46, 66), Vector2(39, 57), Vector2(44, 51), 4.0, 3.0, k)
		_tube(B, Vector2(44, 51), Vector2(48, 47), Vector2(52, 44), 3.0, 2.6, k)
		_tube(B, Vector2(52, 44), Vector2(62, 43), Vector2(71, 34), 2.3, 1.2, k)
		_tube(B, Vector2(52, 44), Vector2(46, 36), Vector2(35, 30), 2.1, 1.1, k)
		_tube(B, Vector2(52, 44), Vector2(56, 34), Vector2(52, 24), 1.9, 1.0, k)
		Px.ellipse(B, 39.0, 59.0, 1.6, 1.5, k)      # burls
		Px.ellipse(B, 50.5, 46.5, 1.4, 1.2, k)
		_tube(D, Vector2(45, 37), Vector2(36, 39), Vector2(25, 33), 1.3, 0.6, k)
		_tube(D, Vector2(31, 36), Vector2(28, 38), Vector2(26, 41), 0.7, 0.5, k)
		back = [[60.0, 27.0, 11.0, 7.0], [42.0, 25.0, 9.0, 6.0]]
		front = [[71.0, 32.0, 11.0, 7.0, 3], [34.0, 28.0, 10.0, 6.5, 2], [52.0, 21.0, 9.0, 6.5, 3],
			[64.0, 41.0, 6.0, 4.0, 1], [39.0, 48.0, 5.0, 3.5, 1]]
	else:
		_tube(B, Vector2(50, 66), Vector2(45, 57), Vector2(37, 47), 3.2, 2.4, k)
		_tube(B, Vector2(54, 66), Vector2(59, 57), Vector2(57, 45), 3.0, 2.2, k)
		_tube(B, Vector2(37, 47), Vector2(28, 43), Vector2(19, 40), 2.0, 1.0, k)
		_tube(B, Vector2(38, 47), Vector2(37, 38), Vector2(41, 31), 1.8, 1.0, k)
		_tube(B, Vector2(57, 45), Vector2(65, 41), Vector2(71, 37), 1.8, 1.0, k)
		_tube(B, Vector2(57, 45), Vector2(57, 37), Vector2(53, 30), 1.7, 1.0, k)
		Px.ellipse(B, 41.5, 57.5, 1.5, 1.4, k)
		Px.ellipse(B, 60.0, 56.0, 1.4, 1.3, k)
		_tube(D, Vector2(58, 51), Vector2(69, 48), Vector2(79, 41), 1.2, 0.6, k)
		_tube(D, Vector2(73, 46), Vector2(75, 48), Vector2(77, 51), 0.7, 0.5, k)
		back = [[46.0, 27.0, 12.0, 6.5], [65.0, 31.0, 9.0, 6.0]]
		front = [[21.0, 38.0, 10.0, 6.0, 2], [38.0, 31.0, 10.0, 6.5, 3], [54.0, 26.0, 10.0, 6.5, 2],
			[44.0, 46.0, 6.0, 4.0, 1], [62.0, 47.0, 5.5, 3.5, 1],
			[71.0, 35.0, 8.0, 5.5, 2]]
		shade_to = 42
	# root flare: a low swelling and a splayed prong each side
	Px.ellipse(B, cx, gy - 0.5, 6.0, 2.0, k)
	for sg in [-1.0, 1.0]:
		Px.poly(B, PackedVector2Array([Vector2(cx + sg * 2.0, gy - 5), Vector2(cx + sg * 8.0, gy + 0.5),
			Vector2(cx, gy + 0.5)]), k)
	for x in W:
		for yy in range(gy + 1, H):
			B.set_pixel(x, yy, CLEAR)
	for i in back.size():
		var p: Array = back[i]
		_bl_fl_pad(c, p[0], p[1], p[2], p[3], sd + 10 + i, true, 0)
	_bl_fl_shade_bark(D, 0, sd + 1, true)
	_bl_fl_shade_bark(B, shade_to, sd, false)
	Ch._layer_on(c, D, BL_BARK[0])
	Ch._layer_on(c, B, BL_BARK[0])
	for i in front.size():
		var p: Array = front[i]
		_bl_fl_pad(c, p[0], p[1], p[2], p[3], sd + 20 + i, false, p[4])
	var t := Plants._finish(c, Vector2i(int(cx), gy), Plants.SWAY_M)
	t["sh"] = [27.0, 8.5, 12.0] if v == 0 else [31.0, 9.5, 4.0]
	return t

## Bark shading for limbs drawn flat (as _shade_limbs, on BL_BARK): lit left/top rim, shaded
## right/bottom rim, and inside them stringy fibres spiralling up the stem (dark grooves, lit
## strands). Rows above shade_to sit in the crown's shade; the dead snag is bleached one tone lighter.
static func _bl_fl_shade_bark(B: Image, shade_to: int, sd: int, dead: bool) -> void:
	var src := B.duplicate() as Image
	var r := src.get_used_rect()
	var k := BL_BARK
	for y in range(r.position.y, r.end.y):
		for x in range(r.position.x, r.end.x):
			if src.get_pixel(x, y).a < 0.5:
				continue
			var i := 2
			if Px.get_a(src, x - 1, y) < 0.5 or Px.get_a(src, x, y - 1) < 0.5:
				i = 3
			elif Px.get_a(src, x + 1, y) < 0.5 or Px.get_a(src, x, y + 1) < 0.5:
				i = 1
			else:
				var f := Px.hash3(x + y / 3, 0, sd) % 4
				if Px.rand01(x + y / 3, y / 6, sd) < 0.3:
					f = 2
				if f == 0:
					i = 1
				elif f == 1:
					i = 3
				elif Px.get_a(src, x + 2, y) < 0.5:
					i = 1
			if dead:
				i = mini(i + 1, 3)
			elif y < shade_to:
				i -= 1
			B.set_pixel(x, y, k[clampi(i, 0, 3)])

## One juniper foliage mass (as _pad, on BL_JUNIPER, rounded instead of cut flat): two or three
## overlapping clumps with small shaggy lobes and a dark seam where they overlap, a shaded underside,
## lit sprays on the top-left (front masses only), `berries` dusty-blue berries inside it.
static func _bl_fl_pad(c: Image, px: float, py: float, rx: float, ry: float, sd: int, back: bool,
		berries: int) -> void:
	var L := Px.img(c.get_width(), c.get_height())
	var j := BL_JUNIPER
	var hi := [j[2], j[3], j[4]]
	var n := 3 if rx >= 8.0 else 2
	var ks: Array = []
	for i in n:
		var u := (float(i) / float(n - 1) - 0.5) * 2.0
		var kx := px + u * rx * 0.42 + (Px.rand01(sd, i, 1) - 0.5) * 2.0
		var ky := py + absf(u) * ry * 0.22 + (Px.rand01(sd, i, 2) - 0.5) * 1.5
		var big := absf(u) < 0.5
		ks.append(Vector4(kx, ky, rx * (0.72 if big else 0.6), ry * (0.95 if big else 0.78)))
	var order := [0, n - 1, 1] if n == 3 else [0, 1]
	for i in order:
		var q: Vector4 = ks[i]
		Plants._clump(L, q.x, q.y, q.z + 1.0, q.w + 1.0, j, 0.0, sd + i, j[1], false, 3.4)
		Plants._clump(L, q.x, q.y, q.z, q.w, j, -0.7 if back else -0.2, sd + i, CLEAR, false, 3.4, 0.05)
	# shaded underside: the lowest two leaf rows of every column
	var r := L.get_used_rect()
	for x in range(r.position.x, r.end.x):
		for yy in range(r.end.y - 1, maxi(r.position.y, 1) - 1, -1):
			if L.get_pixel(x, yy).a > 0.5:
				L.set_pixel(x, yy, j[0])
				if L.get_pixel(x, yy - 1).a > 0.5:
					L.set_pixel(x, yy - 1, j[1])
				break
	if not back:
		for i in order:
			var q: Vector4 = ks[i]
			var mx := q.x - q.z * 0.3
			var my := q.y - q.w * 0.42
			var sx := maxf(q.z * 0.5, 2.5)
			var sy := maxf(q.w * 0.4, 2.0)
			Plants._clump(L, mx + 1.0, my + 1.0, sx, sy, j, 0.0, sd, j[2], true, 3.0)
			Plants._clump(L, mx, my, sx, sy, hi, 0.3, sd + i + 9, CLEAR, false, 3.0, 0.0)
	for b in berries:
		var bx := int(px + (Px.rand01(sd, b, 41) - 0.5) * rx * 1.4)
		var by := int(py + (Px.rand01(sd, b, 42) - 0.4) * ry * 1.1)
		if Px.get_a(L, bx - 1, by) < 0.5 or Px.get_a(L, bx + 1, by) < 0.5 or Px.get_a(L, bx, by - 1) < 0.5 \
				or Px.get_a(L, bx, by + 2) < 0.5:
			continue
		L.set_pixel(bx, by, BL_BERRY[2] if (bx < px and by < py) else BL_BERRY[1])
		if b % 2 == 0:
			L.set_pixel(bx, by + 1, BL_BERRY[0])
	Ch._layer_on(c, L, j[0])

## Sage tuft clumps per variant: [dx, dy from the foot, rx, ry].
const BL_FL_SAGE := [
	[[-3.5, -6.0, 4.8, 3.8], [3.5, -6.5, 5.0, 4.0], [-0.5, -9.0, 5.6, 4.6]],
	[[-5.0, -5.5, 4.4, 3.4], [4.5, -6.0, 4.8, 3.8], [-1.0, -8.5, 6.2, 5.0], [2.0, -10.5, 3.6, 3.0]],
]

## Sage tuft: a small round mound of silver-green leaves, its clumps unioned and shaded as ONE soft
## form with a fine dithered leaf texture, a few woody stems under the skirt; v 1 is in bloom with
## cream flecks (some poking out of the top).
static func _bl_fl_sage(v: int, sd: int) -> Dictionary:
	var c := Px.img(32, 26)
	var gy := 22
	var cx := 16.0
	var g := BL_SAGE
	for st in [-3, 0, 3]:
		Px.line(c, int(cx) + st, gy, int(cx) + st + signi(st), gy - 4, BL_BARK[1])
	var L := Px.img(32, 26)
	var lay: Array = BL_FL_SAGE[v]
	for i in lay.size():
		var e: Array = lay[i]
		Plants._clump(L, cx + float(e[0]), gy + float(e[1]), float(e[2]), float(e[3]), g, 0.0, sd + i, g[2],
			false, 2.4)
	var r := L.get_used_rect()
	var lv := Px.LIGHT.normalized()
	var hx := r.size.x * 0.5
	var hy := r.size.y * 0.5
	var ox := r.position.x + hx
	var oy := r.position.y + hy
	for yy in range(r.position.y, r.end.y):
		for x in range(r.position.x, r.end.x):
			if L.get_pixel(x, yy).a < 0.5:
				continue
			var nx := (x + 0.5 - ox) / hx
			var ny := (yy + 0.5 - oy) / hy
			var n := Vector3(nx, ny, sqrt(1.0 - minf(nx * nx + ny * ny, 1.0)) + 0.35).normalized()
			var tt := clampf((n.dot(lv) + 0.15) / 1.15, 0.0, 0.999) * 4.0 + 0.6
			tt += (Px.rand01(x, yy, sd) - 0.5) * 0.9
			L.set_pixel(x, yy, g[clampi(floori(tt), 1, 4)])
	Px.edge_light(L, CLEAR, g[1])
	Ch._layer_on(c, L, g[0])
	if v == 1:
		for q in 6:
			var bx := int(cx) - 6 + q * 2 + Px.hash3(sd, q, 5) % 2
			var top := -1
			for yy in range(0, gy):
				if c.get_pixel(bx, yy).a > 0.5:
					top = yy
					break
			if top < 0:
				continue
			if q % 2 == 0:
				Px.put(c, bx, top - 1, BL_BLOOM[2])
				Px.put(c, bx, top, BL_BLOOM[1])
			else:
				Px.put(c, bx, top + 2, BL_BLOOM[2] if bx < int(cx) else BL_BLOOM[1])
				Px.put(c, bx, top + 3, BL_BLOOM[0])
	var t := Plants._finish(c, Vector2i(int(cx), gy), Plants.SWAY_M)
	t["sh"] = [7.0 + v, 2.5]
	return t

## Yucca blades per variant: [angle deg from straight up (+ = right), length, tier 0 back .. 2 front].
const BL_FL_YUCCA := [
	[[-95, 11, 0], [-66, 15, 0], [-34, 18, 0], [-8, 20, 0], [16, 19, 0], [42, 16, 0], [70, 14, 0], [98, 10, 0],
		[-50, 14, 1], [-20, 16, 1], [4, 17, 1], [28, 15, 1], [56, 12, 1],
		[-112, 8, 2], [-78, 11, 2], [-40, 11, 2], [-6, 12, 2], [32, 11, 2], [84, 10, 2], [114, 7, 2]],
	[[-88, 10, 0], [-55, 13, 0], [-24, 15, 0], [12, 15, 0], [40, 13, 0], [74, 11, 0],
		[-40, 12, 1], [-8, 13, 1], [24, 12, 1], [56, 10, 1],
		[-104, 7, 2], [-66, 9, 2], [-28, 9, 2], [10, 9, 2], [44, 9, 2], [100, 7, 2]],
]

## Yucca: a rosette of stiff spiky blades fanning from one heart, in three tiers back to front (each a
## tone lighter and seamed onto the one behind), every blade two px wide at the base with a lit
## sunward edge, one px at the tip; v 1 is smaller and sends up a tall stalk of cream bells.
static func _bl_fl_yucca(v: int, sd: int) -> Dictionary:
	var W := 48
	var H := 64
	var gy := 58
	var cx := 24
	var heart := Vector2(cx, gy - 2)
	var yk := BL_YUCCA
	var c := Px.img(W, H)
	if v == 1:
		_bl_fl_stalk(c, cx, gy - 4, gy - 46)
	var blades: Array = BL_FL_YUCCA[v]
	for tier in 3:
		var L := Px.img(W, H)
		for bl in blades:
			if int(bl[2]) != tier:
				continue
			var a := deg_to_rad(float(bl[0]) + (Px.rand01(sd, int(bl[0]) + 200, 1) - 0.5) * 8.0)
			var ln := float(bl[1]) + (Px.rand01(sd, int(bl[0]) + 200, 2) - 0.5) * 2.0
			var d := Vector2(sin(a), -cos(a))
			var tip := heart + d * ln
			var mid := heart + d * ln * 0.6
			var sun := Vector2(-1, 0) if absf(d.x) < absf(d.y) else Vector2(0, -1)
			var body := clampi(tier + (1 if d.x < -0.2 else 0), 0, 3)
			var edge := mini(body + 1, 3)
			Px.line(L, int(heart.x), int(heart.y), roundi(tip.x), roundi(tip.y), yk[body])
			Px.line(L, int(heart.x + sun.x), int(heart.y + sun.y), roundi(mid.x + sun.x), roundi(mid.y + sun.y), yk[edge])
			if tier == 2:
				Px.put(L, roundi(tip.x), roundi(tip.y), yk[3])
		for x in W:
			for yy in range(gy + 1, H):
				L.set_pixel(x, yy, CLEAR)
		Ch._layer_on(c, L, yk[0])
	var t := Plants._finish(c, Vector2i(cx, gy), Plants.SWAY_M)
	t["sh"] = [12.0, 3.5] if v == 0 else [10.0, 3.0]
	return t

## Yucca bloom stalk: a two-px stem from the heart (x, y0) up to `top`, its top 18 rows a panicle of
## pendant cream bells on alternating sides (lit side left, smaller towards the tip), buds at the tip.
static func _bl_fl_stalk(c: Image, x: int, y0: int, top: int) -> void:
	var b := BL_BLOOM
	var yk := BL_YUCCA
	var pan := top + 18
	for yy in range(top, y0 + 1):
		Px.put(c, x, yy, b[0] if yy < pan else yk[2])
		Px.put(c, x + 1, yy, yk[1])
	for by in range(top + 2, pan, 3):
		var w := 1 if by < top + 6 else 2
		for dx in w:
			Px.put(c, x - 1 - dx, by, b[2])
			Px.put(c, x - 1 - dx, by + 1, b[1])
			Px.put(c, x + 2 + dx, by + 1, b[1])
			Px.put(c, x + 2 + dx, by + 2, b[0])
	Px.put(c, x, top - 1, b[2])
	Px.put(c, x + 1, top - 1, b[1])
	Px.put(c, x, top - 2, b[2])


## -- BL FL ROCKS + CROP: hoodoo, deposits, beans (seeds 3300-3499) --

static func _bl_fl_rocks(s, seed: int, m: Dictionary) -> void:
	for v in 2:
		var h := _bl_fl_hoodoo(v, seed + 3300 + v * 10)
		_a(s, m, "bio/badlands/hoodoo/%d" % v, h["img"], h["origin"])
		var hsh := Plants._shadow_sprite(13.0 + v, 4.5, 3.0, 0.0)
		_a(s, m, "bio/badlands/hoodoo/%d.shadow" % v, hsh["img"], hsh["origin"])
	var deps := {
		"copper/0": _deposit(seed + 3340, BL_CAP, BL_COPPER),
		"copper/1": _bl_fl_seamrock(seed + 3350, BL_CREAM, BL_COPPER, -0.4, 2, false),
		"iron/0": _deposit(seed + 3360, BL_CLAY, [P.METAL[1], P.METAL[2], P.METAL[3], P.METAL[4]]),
		"coal/0": _bl_fl_seamrock(seed + 3370, BL_MAUVE, BL_COAL, 0.12, 2, true),
	}
	for k in deps:
		var d: Dictionary = deps[k]
		_a(s, m, "bio/badlands/deposit/%s" % k, d["img"], d["origin"])
		var dsh := Plants._shadow_sprite(15.0, 4.5, 3.0, 0.0)
		_a(s, m, "bio/badlands/deposit/%s.shadow" % k, dsh["img"], dsh["origin"])
	var yb := _bl_fl_beans(seed + 3400, false)
	_a(s, m, "bio/badlands/beans/young", yb, Vector2i(16, yb.get_height() - 1))
	var rb := _bl_fl_beans(seed + 3410, true)
	_a(s, m, "bio/badlands/beans/ripe", rb, Vector2i(16, rb.get_height() - 1))

## Hoodoo bed id per canvas row, counted from the ground up, beds 2-5 rows thick (one sequence per
## hoodoo, so the beds line up across its spires).
static func _bl_fl_beds(sd: int, h: int) -> PackedInt32Array:
	var out := PackedInt32Array()
	out.resize(h)
	var bed := 0
	var left := 0
	for yy in range(h - 1, -1, -1):
		if left <= 0:
			bed += 1
			left = 2 + Px.hash3(sd, bed, 3) % 5
		out[yy] = bed
		left -= 1
	return out

## One banded spire (as _spire + _striped, on strata beds instead of RED_EARTH / ZEBRA_STRIPE): per row
## a lit-left cylinder in its bed's ramp; hard cream beds jut out, soft mauve beds recess, each bed's
## top row is a lit lip and its last row an undercut in shade, with a few rain runnels. A `capped`
## spire pinches to `waist` under its cap and sits in the cap's shadow at the neck; an open one
## rounds off at the top.
static func _bl_fl_spire(L: Image, ax: float, top: int, gy: int, hwb: float, waist: float, sd: int,
		beds: PackedInt32Array, capped: bool) -> void:
	var rmp := [BL_CLAY, BL_MAUVE, BL_CLAY, BL_CREAM, BL_CLAY, BL_MAUVE, BL_CREAM, BL_CLAY]
	var hard := [0.0, -0.5, 0.0, 0.7, 0.0, -0.5, 0.7, 0.0]
	var body := waist + (hwb - waist) * 0.45
	for y in range(top, gy + 1):
		var t := float(y - top) / float(maxi(gy - top, 1))
		var bed: int = beds[y]
		var bi := bed % rmp.size()
		var ramp: Array = rmp[bi]
		var hw := body + (hwb - body) * smoothstep(0.7, 1.0, t)
		if capped and t < 0.3:
			hw = lerpf(waist, body, smoothstep(0.0, 0.3, t))
		hw += float(hard[bi]) * (0.35 + 0.5 * t)
		var hi_i := 3 if float(hard[bi]) > 0.5 else 4
		hw += (Px.noise(3, y, sd, 3.0) - 0.5) * 0.8
		if not capped and y < top + 3:
			hw -= float(top + 3 - y) * 0.8
		var xc := ax + (Px.noise(7, y, sd, 9.0) - 0.5) * 1.4
		var lip := y > top and beds[y - 1] != bed
		var under := y + 1 < beds.size() and beds[y + 1] != bed
		for x in range(floori(xc - hw), ceili(xc + hw)):
			var u := (x + 0.5 - xc) / hw
			var i := clampi(int((0.62 - u * 0.5) * 4.0), 1, hi_i)
			if lip and u < 0.6:
				i = mini(i + 1, hi_i)
			elif under:
				i = maxi(i - 1, 0 if u > 0.4 else 1)
			elif Px.rand01(x, y / 4, sd) < 0.12:
				i = maxi(i - 1, 1)
			if capped and y < top + 4:
				i = maxi(i - 1, 0)
			Px.put(L, x, y, ramp[i])

## Hoodoo: banded red / cream / mauve spires pinched into a waist under wider grey cap rocks, on a
## talus skirt with fallen blocks. v 0 = tall, with a small capped sibling behind; v 1 = short and
## squat (a mushroom cap) with a capless stub in front.
static func _bl_fl_hoodoo(v: int, sd: int) -> Dictionary:
	var W := 48
	var H := 64
	var gy := 58
	var c := Px.img(W, H)
	var beds := _bl_fl_beds(sd + 5, H)
	var L := Px.img(W, H)
	var ax := 20.0 if v == 0 else 22.0
	if v == 0:
		_bl_fl_spire(L, 31.0, gy - 22, gy, 5.5, 2.2, sd + 1, beds, true)
		Ch._layer_on(c, L, BL_MAUVE[0])
		_frock(c, 31.0, float(gy - 20), 4.6, 2.8, sd + 2, BL_CAP)
		L = Px.img(W, H)
		_bl_fl_spire(L, ax, gy - 41, gy, 8.0, 2.8, sd, beds, true)
		Ch._layer_on(c, L, BL_MAUVE[0])
		_frock(c, ax + 0.5, float(gy - 39), 6.5, 3.8, sd + 3, BL_CAP)
	else:
		_bl_fl_spire(L, ax, gy - 25, gy, 10.0, 3.8, sd, beds, true)
		Ch._layer_on(c, L, BL_MAUVE[0])
		_frock(c, ax + 0.5, float(gy - 23), 8.5, 4.2, sd + 3, BL_CAP)
		L = Px.img(W, H)
		_bl_fl_spire(L, 10.0, gy - 10, gy, 4.8, 3.0, sd + 1, beds, false)
		Ch._layer_on(c, L, BL_MAUVE[0])
	L = Px.img(W, H)
	Px.shaded_ellipse(L, ax + 1.0, gy - 1.0, 11.0, 2.6, BL_CLAY, 1, 4)
	Px.shaded_ellipse(L, ax - 3.0, gy - 1.6, 6.0, 3.0, BL_CLAY, 1, 4)
	Px.shaded_ellipse(L, ax + 12.5, gy - 1.0, 2.0, 1.6, BL_CAP, 1, 4)
	Px.shaded_ellipse(L, ax - 10.5, gy - 0.8, 1.6, 1.3, BL_CREAM, 1, 3)
	for x in W:
		for yy in range(gy + 1, H):
			L.set_pixel(x, yy, CLEAR)
	Ch._layer_on(c, L, BL_CLAY[0])
	return Plants._finish(c, Vector2i(int(ax), gy), 0)

## One chunky ore nugget (as in _deposit): lit top-left px, dark bottom-right.
static func _bl_fl_nugget(c: Image, x: int, y: int, ore: Array) -> void:
	Px.tint(c, x + 1, y, ore[3]); Px.tint(c, x + 2, y, ore[2])
	Px.tint(c, x, y + 1, ore[2]); Px.tint(c, x + 1, y + 1, ore[2]); Px.tint(c, x + 2, y + 1, ore[1])
	Px.tint(c, x + 1, y + 2, ore[1]); Px.tint(c, x + 2, y + 2, ore[0])

## Deposit in the house footprint (44 x 34, foot (22, 28)): three faceted rocks cut by dipping mineral
## seams. Copper: thin turquoise veins (lit row, shaded row below, sparkles) with nuggets and a glint;
## coal: thick black seams with a few sheen flecks and coal lumps fallen at the foot.
static func _bl_fl_seamrock(sd: int, ramp: Array, ore: Array, dip: float, seams: int, coal: bool) -> Dictionary:
	var c := Px.img(44, 34)
	var cx := 22.0
	var gy := 28
	_frock(c, cx + 9.5, gy, 5.5, 4.5, sd + 50, ramp)
	_frock(c, cx - 3.0, gy - 1, 11.5, 8.5, sd, ramp)
	_frock(c, cx - 13.5, gy, 3.5, 2.8, sd + 60, ramp)
	var glint := Vector2i(-1, -1)
	for j in seams:
		var base := gy - 5 - j * 6 - Px.hash3(sd, j, 3) % 2
		for x in range(4, 40):
			var yy := base + roundi((x - cx) * dip + (Px.noise(float(x), float(j), sd, 5.0) - 0.5) * 1.5)
			var lit := float(x) < cx - 3.0
			if coal:
				Px.tint(c, x, yy, ore[1] if lit else ore[0])
				Px.tint(c, x, yy + 1, ore[0])
				Px.tint(c, x, yy + 2, ore[0] if Px.hash3(x, j, sd + 2) % 3 != 0 else ore[1])
				if Px.hash3(x, j, sd) % 9 == 0:
					Px.tint(c, x, yy, ore[3])
			else:
				Px.tint(c, x, yy, ore[2] if lit else ore[1])
				if Px.hash3(x, j, sd + 1) % 3 != 0:
					Px.tint(c, x, yy + 1, ore[1] if lit else ore[0])
				if Px.hash3(x, j, sd) % 6 == 0:
					Px.tint(c, x, yy - 1, ore[3])
				if (j == 0 and (x == int(cx) - 7 or x == int(cx) + 5)) or (j == 1 and x == int(cx) - 1):
					_bl_fl_nugget(c, x - 1, yy - 2, ore)
					if glint.x < 0:
						glint = Vector2i(x, yy - 2)
	if coal:
		var L := Px.img(44, 34)
		Px.shaded_ellipse(L, cx + 3.0, gy - 1.2, 3.2, 2.0, ore, 0, 3)
		Px.shaded_ellipse(L, cx - 9.0, gy - 0.8, 2.2, 1.5, ore, 0, 3)
		Ch._layer_on(c, L, ore[0])
	elif glint.x >= 0:
		Px.tint(c, glint.x, glint.y, P.WHITE)
	return Plants._finish(c, Vector2i(int(cx), gy), 0)

## Bean stamps, stem on the middle column: young seedlings (paired leaves) and ripe bushes with
## drying pods hanging on both sides (H/L/M/D/K/S = BL_BEAN 4 3 2 1 0 1; p/q/r/s = BL_POD 3 2 1 0).
const BL_FL_BEAN_YOUNG := [
	["HL.MD", ".LSM.", "..S..", "..S.."],
	["..HL.", "HLLMD", ".LSM.", "..S..", "..S.."],
]
const BL_FL_BEAN_RIPE := [
	["..HHL..", ".HLLLM.", "HLLMLMD", "LMLDMMD", "pMDMDDq", "pqDSDqr", "q.pS.r.", "r.qS.s.", "..rS..."],
	[".HL.HL.", "HLLMLLM", "LLMDLMD", ".LDMKMD", "pqDMKDq", "p.qS.qr", "q.rS.r.", "r..S.s.", "...S..."],
]

## Bean field (crop footprint: 4 rows x 5 plants at 8 px pitch, odd rows offset 4, 32 px wide).
static func _bl_fl_beans(sd: int, ripe: bool) -> Image:
	var b := BL_BEAN
	var o := BL_POD
	var pal := {"H": b[4], "L": b[3], "M": b[2], "D": b[1], "K": b[0], "S": b[1],
		"p": o[3], "q": o[2], "r": o[1], "s": o[0]}
	var top := 11 if ripe else 9
	var kinds: Array = BL_FL_BEAN_RIPE if ripe else BL_FL_BEAN_YOUNG
	var im := Px.img(32, top + 25)
	for row in 4:
		var by := top + row * 8
		var off := 4 if row % 2 == 1 else 0
		for k in 5:
			var bx := off + k * 8 - 4
			var rows: Array = kinds[Px.hash3(sd, row, k % 4) % kinds.size()]
			var sw: int = (rows[0] as String).length()
			Plants._stamp(im, bx - sw / 2, by - rows.size(), rows, pal)
	Plants._outline(im)
	return im

# ---- END BL FLORA, ROCKS, CROP ----

# ---- BL CREATURES + FX (sub-lane bl-fauna edits only between this line and its END line) ----

## Seeds seed + 3500 .. 3899 (flood: seed + 3700).
## Walk: the sheep's diagonal pairs (characters.gd _sheep), A = far back + near front, B = the other diagonal,
## with the sheep's hold frames filled so a planted foot moves back 1 px every frame and never slides.
const BL_WALK_ADX := [1, 0, -1, -2, 0, 2]
const BL_WALK_ALIFT := [0, 0, 0, 0, 1, 0]
const BL_WALK_BDX := [-2, 0, 2, 1, 0, -1]
const BL_WALK_BLIFT := [0, 1, 0, 0, 0, 0]
const BL_WALK_BOB := [0, -1, 0, 0, -1, 0]
const BL_WALK_HBOB := [0, 0, -1, 0, 0, -1]   # the head lags the body by a frame
const BL_WALK_FPS := 10.0

static func _bl_fauna(s, seed: int, m: Dictionary) -> void:
	var fr: Array = []
	for i in 4:
		fr.append(_bl_ph_frame({"ear": 1 if i == 2 else 0, "tail": [0, 1, 0, 0][i], "blink": i == 3}))
	_an(s, m, "bio/badlands/pronghorn/idle", fr, FPS, true, BL_PH_ORIGIN)
	fr = []
	for i in 4:
		fr.append(_bl_ph_frame({"down": true, "chew": i % 2, "tail": [0, 0, 1, 0][i]}))
	_an(s, m, "bio/badlands/pronghorn/graze", fr, FPS, true, BL_PH_ORIGIN)
	fr = []
	for i in 6:
		var a := _bl_stride(BL_WALK_ADX, BL_WALK_ALIFT, i, 2)
		var b := _bl_stride(BL_WALK_BDX, BL_WALK_BLIFT, i, 2)
		fr.append(_bl_ph_frame({"by": BL_WALK_BOB[i], "hb": BL_WALK_HBOB[i], "legs": [a, b, b, a],
			"tail": [0, 1, 1, 0, 0, 0][i]}))
	_an(s, m, "bio/badlands/pronghorn/walk", fr, BL_WALK_FPS, true, BL_PH_ORIGIN)
	fr = []
	for i in 4:
		fr.append(_bl_cy_frame({"ear": 1 if i == 1 else 0, "hb": 1 if i == 2 else 0, "tail": [0, 0, -1, 0][i],
			"blink": i == 3}))
	_an(s, m, "bio/badlands/coyote/idle", fr, FPS, true, BL_CY_ORIGIN)
	fr = []
	for i in 6:
		var a := _bl_stride(BL_WALK_ADX, BL_WALK_ALIFT, i, 2)
		var b := _bl_stride(BL_WALK_BDX, BL_WALK_BLIFT, i, 2)
		fr.append(_bl_cy_frame({"by": BL_WALK_BOB[i], "hb": BL_WALK_HBOB[i], "legs": [a, b, b, a],
			"tail": [0, 1, 1, 0, -1, -1][i]}))
	_an(s, m, "bio/badlands/coyote/walk", fr, BL_WALK_FPS, true, BL_CY_ORIGIN)
	fr = []
	for f in BL_FL_N:
		fr.append(_bl_flood_frame(seed + 3700, f))
	_an(s, m, "bio/badlands/flood", fr, 8.0, true, BL_FL_ORIGIN)

## One leg's [dx, lift] at frame i of a walk table, the lift scaled by k; with k > 1 the foot peels 1 px the
## frame before it swings, so the lift ramps 0, 1, k, 0 instead of popping.
static func _bl_stride(dx: Array, lift: Array, i: int, k: int) -> Array:
	var l: int = int(lift[i]) * k
	if k > 1 and l == 0 and int(lift[(i + 1) % 6]) > 0:
		l = 1
	return [int(dx[i]), l]

## One 2 px leg from `top` down to the hoof / paw row `bot`, the foot swung `dx` px (sheared); hind legs kink
## 1 px back below the hock. ramp = [far dark, far lit / near dark, near lit] tones, foot = the hoof tone.
static func _bl_leg(im: Image, x: int, top: int, bot: int, near: bool, dx: int, hock: int, ramp: Array,
		foot: Color) -> void:
	var L := Px.img(im.get_width(), im.get_height())
	for y in range(top, bot + 1):
		var ox := roundi(dx * (y - top) / float(maxi(bot - top, 1)))
		if hock > 0 and y >= top + hock:
			ox -= 1
		for i in 2:
			var c: Color = (ramp[2] if i == 0 else ramp[1]) if near else (ramp[1] if i == 0 else ramp[0])
			if y == bot:
				c = foot
			Px.put(L, x + i + ox, y, c)
	Ch._layer_on(im, L)

# --- Pronghorn (36x34, faces right; origin = foot centre on the ground line) -----------------------------

const BL_PH_W := 36
const BL_PH_H := 34
const BL_PH_FOOT := 31
const BL_PH_ORIGIN := Vector2i(17, 32)

## q: down (grazing), chew (0/1), tail (flick, px), ear (0/1), blink; walk: by (body bob), hb (head bob),
## legs [[dx, lift] x4: far back, far front, near back, near front].
## Slim tan antelope: crisp white belly, rump patch and two throat bars, dark nose bridge and cheek patch,
## short black pronged horns over big ears, long thin legs on black hooves.
static func _bl_ph_frame(q: Dictionary) -> Image:
	var im := Px.img(BL_PH_W, BL_PH_H)
	var by: int = q.get("by", 0)
	var hb: int = q.get("hb", 0)
	var down: bool = q.get("down", false)
	var tail: int = q.get("tail", 0)
	var ear: int = q.get("ear", 0)
	var legs: Array = q.get("legs", [[0, 0], [0, 0], [0, 0], [0, 0]])
	var oy := float(by)
	var lr := [BL_PRONGHORN[1], BL_PRONGHORN[2], BL_PRONGHORN[3]]
	var top := 20 + by
	var l0: Array = legs[0]
	var l1: Array = legs[1]
	_bl_leg(im, 9, top, BL_PH_FOOT - int(l0[1]), false, int(l0[0]), 6, lr, BL_COAL[0])
	_bl_leg(im, 21, top, BL_PH_FOOT - int(l1[1]), false, int(l1[0]), 0, lr, BL_COAL[0])
	# short white tail against the rump
	var L := Px.img(BL_PH_W, BL_PH_H)
	Px.rect(L, 5 - tail, 14 + by - tail, 2, 2, BL_PRONGHORN[2])
	Px.put(L, 5 - tail, 15 + by - tail, BL_PALE[2])
	Ch._layer_on(im, L)
	# body: barrel, rump and chest shaded as one tan form; white belly and rump patch with crisp edges
	L = Px.img(BL_PH_W, BL_PH_H)
	Px.ellipse(L, 16.0, 17.5 + oy, 8.5, 4.2, BL_PRONGHORN[2])
	Px.ellipse(L, 9.5, 17.0 + oy, 3.8, 4.3, BL_PRONGHORN[2])
	Px.ellipse(L, 22.0, 17.0 + oy, 3.8, 4.6, BL_PRONGHORN[2])
	Ch._shade_blob(L, 16.0, 15.0 + oy, 11.0, 7.0, BL_PRONGHORN, 1, 4)
	var src := L.duplicate() as Image
	for y in range(8, 26):
		for x in range(3, 30):
			if Px.get_a(src, x, y) < 0.5:
				continue
			var fy := y - by
			var rump := Vector2((x + 0.5 - 6.6) / 2.4, (fy + 0.5 - 18.2) / 3.2).length() <= 1.0
			var belly := fy >= (19 if x > 19 else 20)
			if not (rump or belly):
				continue
			var c: Color = BL_PALE[2]
			if Px.get_a(src, x, y + 1) < 0.5:
				c = BL_PALE[1]
			elif rump and x + fy < 23:
				c = BL_PALE[3]
			L.set_pixel(x, y, c)
	Ch._layer_on(im, L)
	var l2: Array = legs[2]
	var l3: Array = legs[3]
	_bl_leg(im, 11, top, BL_PH_FOOT - int(l2[1]), true, int(l2[0]), 6, lr, BL_COAL[0])
	_bl_leg(im, 23, top, BL_PH_FOOT - int(l3[1]), true, int(l3[0]), 0, lr, BL_COAL[0])
	# neck: up and forward (or down to graze), two white bars across the throat side
	L = Px.img(BL_PH_W, BL_PH_H)
	var hy := oy + hb
	var a := Vector2(22.5, 16.5 + oy) if down else Vector2(22.0, 15.5 + oy)
	var k := Vector2(26.5, 20.5 + oy) if down else Vector2(24.5, 11.5 + hy)
	var b := Vector2(29.5, 24.5 + oy) if down else Vector2(27.0, 8.0 + hy)
	_tube(L, a, k, b, 3.2 if down else 3.4, 2.0 if down else 2.2, BL_PRONGHORN[2])
	Ch._shade_blob(L, 24.0, 12.0 + oy, 5.0, 8.0, BL_PRONGHORN, 1, 4)
	var ax := (b - a).normalized()
	var fw := Vector2(-ax.y, ax.x)   # throat side
	var ln := (b - a).length()
	src = L.duplicate() as Image
	for y in BL_PH_H:
		for x in BL_PH_W:
			if Px.get_a(src, x, y) < 0.5:
				continue
			var p := Vector2(x + 0.5, y + 0.5) - a
			var t := p.dot(ax) / ln
			var sd := p.dot(fw)
			if sd > -0.5 and ((t > 0.3 and t < 0.46) or (t > 0.64 and t < 0.8)):
				L.set_pixel(x, y, BL_PALE[3] if sd < 1.2 else BL_PALE[2])
	Ch._layer_on(im, L, BL_PRONGHORN[1])
	# head: tan skull, pale jaw, dark nose bridge and cheek patch, big ear behind the horn
	L = Px.img(BL_PH_W, BL_PH_H)
	var hc := Vector2(30.5, 25.5 + oy) if down else Vector2(28.0, 7.0 + hy)
	var mz := Vector2(32.0, 28.2 + oy) if down else Vector2(31.0, 8.5 + hy)
	var hx := roundi(hc.x)
	var hyi := roundi(hc.y)
	Px.rect(L, hx - 3, hyi - 3 - ear, 2, 2, BL_PRONGHORN[3])
	Px.put(L, hx - 3, hyi - 4 - ear, BL_PRONGHORN[2])
	Ch._layer_on(im, L)
	L = Px.img(BL_PH_W, BL_PH_H)
	Px.shaded_ellipse(L, hc.x, hc.y, 2.9, 2.4, BL_PRONGHORN, 2, 4, false, 0.6)
	Px.shaded_ellipse(L, mz.x, mz.y, 1.5 if down else 2.0, 1.8 if down else 1.5, BL_PRONGHORN, 2, 4, false, 0.6)
	var mx := roundi(mz.x)
	var my := roundi(mz.y)
	if down:
		Px.put(L, mx, my + 1, BL_COAL[0])
		Px.put(L, mx + 1, my, BL_COAL[1])
		Px.put(L, mx - 1, my, BL_PALE[2])
		if int(q.get("chew", 0)) == 1:
			Px.put(L, mx + 2, my + 1, BL_SAGE[3])
	else:
		Px.put(L, mx + 1, my - 1, BL_COAL[0])
		Px.put(L, mx, my - 1, BL_COAL[1])
		Px.put(L, mx - 1, my - 1, BL_COAL[1])
		Px.put(L, mx - 1, my, BL_PALE[3])
		Px.put(L, mx, my, BL_PALE[2])
		Px.put(L, hx - 2, hyi + 1, BL_COAL[1])
	if q.get("blink", false):
		Px.put(L, hx, hyi - 1, BL_PRONGHORN[1])
	else:
		Px.put(L, hx, hyi - 1, P.INK)
	Ch._layer_on(im, L)
	# horn: black, rises from the brow, one prong forward, tip hooked back
	L = Px.img(BL_PH_W, BL_PH_H)
	Px.put(L, hx - 1, hyi - 3, BL_COAL[1])
	Px.put(L, hx - 1, hyi - 4, BL_COAL[3])
	Px.put(L, hx, hyi - 5, BL_COAL[2])
	Px.put(L, hx - 1, hyi - 5, BL_COAL[1])
	if not down:
		Px.put(L, hx - 1, hyi - 6, BL_COAL[1])
		Px.put(L, hx - 2, hyi - 7, BL_COAL[0])
	Ch._layer_on(im, L)
	Ch._ink(im)
	return im

# --- Coyote (38x28, faces right; origin = foot centre on the ground line) --------------------------------

const BL_CY_W := 38
const BL_CY_H := 28
const BL_CY_FOOT := 25
const BL_CY_ORIGIN := Vector2i(17, 26)

## q: tail (sway, px), ear (near ear flicked back), hb (head bob, + = down), blink; walk: by, legs (as above).
## A lean grey-buff predator: level back, head carried low and forward, tall pointed ears, long narrow
## muzzle, bushy tail hanging low with a dark tip, pale throat and belly, thin legs.
static func _bl_cy_frame(q: Dictionary) -> Image:
	var im := Px.img(BL_CY_W, BL_CY_H)
	var by: int = q.get("by", 0)
	var hb: int = q.get("hb", 0)
	var tail: int = q.get("tail", 0)
	var ear: int = q.get("ear", 0)
	var legs: Array = q.get("legs", [[0, 0], [0, 0], [0, 0], [0, 0]])
	var oy := float(by)
	var lr := [BL_COYOTE[1], BL_COYOTE[2], BL_COYOTE[3]]
	var top := 17 + by
	var l0: Array = legs[0]
	var l1: Array = legs[1]
	_bl_leg(im, 9, top, BL_CY_FOOT - int(l0[1]), false, int(l0[0]), 4, lr, BL_COYOTE[0])
	_bl_leg(im, 21, top, BL_CY_FOOT - int(l1[1]), false, int(l1[0]), 0, lr, BL_COYOTE[0])
	# bushy tail hanging low behind the haunch, dark tip
	var L := Px.img(BL_CY_W, BL_CY_H)
	_tube(L, Vector2(8.0, 12.5 + oy), Vector2(4.5, 15.5 + oy), Vector2(3.0 + tail, 20.5 + oy), 1.4, 2.2, BL_COYOTE[2])
	Ch._shade_blob(L, 5.0, 14.0 + oy, 5.0, 7.0, BL_COYOTE, 1, 3)
	var src := L.duplicate() as Image
	for y in BL_CY_H:
		for x in 12:
			if Px.get_a(src, x, y) > 0.5 and y >= 20 + by:
				L.set_pixel(x, y, BL_COYOTE[0] if y >= 21 + by else BL_COYOTE[1])
	Ch._layer_on(im, L)
	# lean body: level back, tucked belly, deep chest; pale underside
	L = Px.img(BL_CY_W, BL_CY_H)
	Px.ellipse(L, 15.5, 13.8 + oy, 8.0, 3.0, BL_COYOTE[2])
	Px.ellipse(L, 10.0, 14.2 + oy, 3.6, 3.6, BL_COYOTE[2])
	Px.ellipse(L, 21.0, 14.8 + oy, 3.8, 4.4, BL_COYOTE[2])
	Ch._shade_blob(L, 16.0, 12.0 + oy, 11.0, 6.0, BL_COYOTE, 1, 4)
	src = L.duplicate() as Image
	for y in BL_CY_H:
		for x in BL_CY_W:
			if Px.get_a(src, x, y) < 0.5:
				continue
			var fy := y - by
			if x >= 12 and Px.get_a(src, x, y + 2) < 0.5:
				L.set_pixel(x, y, BL_PALE[1] if Px.get_a(src, x, y + 1) < 0.5 else BL_PALE[2])
			elif fy == 12 and x >= 12 and x <= 20 and posmod(x, 3) == 0:
				L.set_pixel(x, y, BL_COYOTE[1])   # grizzled saddle
	Ch._layer_on(im, L)
	var l2: Array = legs[2]
	var l3: Array = legs[3]
	_bl_leg(im, 11, top, BL_CY_FOOT - int(l2[1]), true, int(l2[0]), 4, lr, BL_COYOTE[0])
	_bl_leg(im, 23, top, BL_CY_FOOT - int(l3[1]), true, int(l3[0]), 0, lr, BL_COYOTE[0])
	# neck: short and level, running forward to a low head; pale throat
	L = Px.img(BL_CY_W, BL_CY_H)
	var hy := oy + hb
	var a := Vector2(21.5, 13.0 + oy)
	var k := Vector2(25.0, 14.5 + oy + hb * 0.5)
	var b := Vector2(27.5, 16.5 + hy)
	_tube(L, a, k, b, 3.2, 2.4, BL_COYOTE[2])
	Ch._shade_blob(L, 24.0, 11.0 + oy, 5.0, 5.0, BL_COYOTE, 1, 4)
	src = L.duplicate() as Image
	for y in BL_CY_H:
		for x in BL_CY_W:
			if Px.get_a(src, x, y) > 0.5 and y >= roundi(lerpf(a.y, b.y, clampf((x - a.x) / (b.x - a.x), 0.0, 1.0))) + 2:
				L.set_pixel(x, y, BL_PALE[2])
	Ch._layer_on(im, L, BL_COYOTE[1])
	# far ear, then head + long narrow muzzle, then the near ear (tall, pointed, dark inside)
	var hc := Vector2(28.5, 17.0 + hy)
	var hx := roundi(hc.x)
	var hyi := roundi(hc.y)
	L = Px.img(BL_CY_W, BL_CY_H)
	Px.rect(L, hx - 3, hyi - 4, 2, 2, BL_COYOTE[1])
	Px.put(L, hx - 3, hyi - 5, BL_COYOTE[1])
	Ch._layer_on(im, L)
	L = Px.img(BL_CY_W, BL_CY_H)
	Px.shaded_ellipse(L, hc.x, hc.y, 2.8, 2.4, BL_COYOTE, 2, 4, false, 0.6)
	var mz := Vector2(32.2, hc.y + 1.2)
	Px.shaded_ellipse(L, mz.x, mz.y, 2.9, 1.2, BL_COYOTE, 2, 4, false, 0.6)
	var my := roundi(mz.y - 0.5)
	Px.put(L, 35, my, P.INK)
	for x in range(30, 35):
		if Px.get_a(L, x, my + 1) > 0.5:
			L.set_pixel(x, my + 1, BL_PALE[2])
	Px.put(L, hx, hyi + 2, BL_PALE[2])
	Px.put(L, hx + 1, hyi + 2, BL_PALE[2])
	if q.get("blink", false):
		Px.put(L, hx + 1, hyi - 1, BL_COYOTE[1])
	else:
		Px.put(L, hx + 1, hyi - 1, P.INK)
	Ch._layer_on(im, L)
	L = Px.img(BL_CY_W, BL_CY_H)
	Px.put(L, hx - 1, hyi - 3, BL_COYOTE[3])
	Px.put(L, hx, hyi - 3, BL_COYOTE[1])
	Px.put(L, hx - 1 - ear, hyi - 4, BL_COYOTE[3])
	Px.put(L, hx - ear, hyi - 4, BL_COYOTE[1])
	Px.put(L, hx - 1 - ear, hyi - 5, BL_COYOTE[3])
	Px.put(L, hx - 1 - ear, hyi - 6, BL_COYOTE[2])
	Ch._layer_on(im, L)
	Ch._ink(im)
	return im

# --- Flash flood (88x24, 6 frames, loops; origin = base centre) ------------------------------------------

const BL_FL_W := 88
const BL_FL_H := 24
const BL_FL_N := 6
const BL_FL_ORIGIN := Vector2i(44, 22)

## A muddy surge running +x down a wash: a churning brown body whose crest streaks roll 2 px a frame
## (periods 12 and 24 px, so 6 frames loop seamlessly), a foaming head that rises to a rounded front
## with a dithered foam toe, and debris flecks riding the fast middle at 4 px a frame (24 px apart).
## Opaque BL_FLOOD tones only; outlined in its darkest tone.
static func _bl_flood_frame(sd: int, f: int) -> Image:
	var im := Px.img(BL_FL_W, BL_FL_H)
	var ph := TAU * f / float(BL_FL_N)
	var front := BL_FL_W - 8
	var bot := BL_FL_H - 3
	var tops := PackedInt32Array()
	tops.resize(BL_FL_W)
	tops.fill(BL_FL_H)
	for x in range(1, front + 1):
		var d := front - x
		var u := float(x - 2 * f)
		# depth: a low sheet that swells into the surge head; the head's rounded nose drops to the bed at the front
		var dep := 5.0 + 0.6 * sin(TAU * u / 12.0) + 0.4 * sin(TAU * u / 6.0 + 1.3)
		if x < 10:
			dep -= (10 - x) * 0.35
		if d < 24:
			var t := clampf((24.0 - d) / 18.0, 0.0, 1.0)
			dep += (7.5 + 0.8 * sin(ph)) * t * t * (3.0 - 2.0 * t)
		if d < 5:
			var e := (5.0 - d) / 5.6
			dep *= sqrt(maxf(1.0 - e * e, 0.0))
		var top := float(bot) + 1.0 - dep
		var t0 := ceili(top)
		tops[x] = t0
		var fa := clampf(1.0 - d / 12.0, 0.0, 1.0)
		for y in range(t0, bot + 1):
			var dy := y - top
			# flow streaks: each row carries its own dashes, light or dark, 4 px a frame near the top, 2 lower down
			var fast := dy < 3.0
			var per := 24 if fast else 12
			var r := Px.rand01(sd, y, 7)
			var w := posmod(x - (4 if fast else 2) * f - int(r * per), per)
			var ti := 2
			if r < 0.5 and w * 3 < per:
				ti = 3
			elif r >= 0.5 and w < 3:
				ti = 1
			if dy < 1.0:
				ti = 4 if posmod(x - 2 * f + int(r * 12.0), 12) < 2 else 3
			if y == bot:
				ti = mini(ti, 1)
			elif y == bot - 1 and ti > 2:
				ti = 2
			# the head churns with foam, thickest at the crest and the nose
			var fo := sin(x * 0.9 + y * 1.3 + ph) + sin(x * 0.45 - y * 0.8 - 2.0 * ph)
			var fv := fo + 2.4 * fa - dy * 0.4
			if fa > 0.0 and fv > 1.4:
				ti = 4
			elif fa > 0.0 and fv > 0.8:
				ti = maxi(ti, 3)
			Px.put(im, x, y, BL_FLOOD[ti])
		# froth heaped on the crest, shifting every frame
		if d >= 1 and d <= 7 and posmod(x + f, 3) == 0:
			Px.put(im, x, t0 - 1, BL_FLOOD[4])
	# foam toe pushed out ahead of the nose along the bed
	Px.put(im, front + 1, bot - 2, BL_FLOOD[3])
	Px.put(im, front + 1, bot - 1, BL_FLOOD[4])
	Px.put(im, front + 1, bot, BL_FLOOD[4])
	Px.put(im, front + 2, bot, BL_FLOOD[3] if f % 2 == 0 else BL_FLOOD[4])
	if f % 2 == 0:
		Px.put(im, front + 2, bot - 1, BL_FLOOD[4])
	else:
		Px.put(im, front + 3, bot, BL_FLOOD[4])
	# debris: dark twigs riding mid-depth at the surface speed (24 px apart, so the loop closes)
	for k in 4:
		var x0 := posmod(5 + 4 * f, 24) + 24 * k
		var j := 1 if Px.rand01(sd, k, 1) < 0.5 else 0
		if x0 > 4 and x0 + 2 < front - 14 and tops[x0] < bot - 4:
			Px.put(im, x0, bot - 3 + j, BL_FLOOD[0])
			Px.put(im, x0 + 1, bot - 3 + j, BL_FLOOD[0])
			Px.put(im, x0 + 2, bot - 4 + j, BL_FLOOD[1])
	Px.outline(im, BL_FLOOD[0])
	return im

# ---- END BL CREATURES + FX ----

# #####################################################################################################
# END BADLANDS
# #####################################################################################################
