extends RefCounted
## MILD start biomes, production art (lane ART-START-4): VOLCANIC (moved here from biomes_glow.gd, the
## approved sample art unchanged), AUTUMN woods and BLOSSOM highland.
## Same hand as plants.gd / characters.gd: chunky silhouettes, ONE 1 px INK outline per sprite, light from
## the top-left, 3-5 cel tones per material, hue-shifted ramps (shadows cool, highlights warm).
## Glow is reserved for lava: crisp pixel shapes plus at most two stepped semi-transparent rings (_halo),
## painted after the outline on empty pixels only. No gradients.
## Sample grounds (64x64 tileable): volcanic_basalt, volcanic_ash, volcanic_scorch, volcanic_lava (the
##   panel's "water": the shader's shallows / foam band become the hot shore), volcanic_crag (high
##   ground), volcanic_cliff (columnar basalt wall).
## Sample sprites (origin = base centre on the ground line unless noted):
##   bio/volcanic/ charred_tree/0..1, fire_lily/0..1, tuft/0..1, sulfur, obsidian, basalt/0..1, vent,
##     salamander (anim), smoke/0..2 ("over" puffs, origin = centre), crack/0..1 (flat glowing ground decals)
##   + "<name>.shadow" for trees, rocks, deposits and creatures.
## Production names per biome b (volcanic, autumn, blossom): grounds "<b>_*" (6-8), crop "bio/<b>/<crop>/0..3",
##   deposits "bio/<b>/<ore>/0..3", grazer + predator "bio/<b>/<animal>/idle" and "/walk" (6 frames), ambient
##   FX anim, all listed in each biome's region banner below.
## Sub-lane layout: each biome edits ONLY inside its own region (banner to "end of" marker); shared code
## above the VOLCANIC PRODUCTION banner and the contract section belong to the lane lead.

const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")
const Plants = preload("res://game/art/recipes/plants.gd")
const Chars = preload("res://game/art/recipes/characters.gd")
const Terrain = preload("res://game/art/recipes/terrain.gd")
const Hub = preload("res://game/art/recipes/biomes_sample.gd")
const ArtSet = preload("res://game/art/art_set.gd")

# --- Volcanic sample ramps (local consts, as dry / wet keep theirs) ---
const BASALT := [Color("#1e1824"), Color("#2e2533"), Color("#41364a"), Color("#5b4c5e"), Color("#7e6c74")]
const ASH := [Color("#4d4650"), Color("#6b636b"), Color("#8d8486"), Color("#b1a69f"), Color("#d3c7b6")]
const SCORCH := [Color("#2b1b22"), Color("#45292a"), Color("#633b31"), Color("#85543d")]
const CRUST := [Color("#2a1820"), Color("#45222a"), Color("#6a2e2c")]          # cooled lava skin
const CHAR := [Color("#1f1820"), Color("#2e2329"), Color("#433236"), Color("#64504c")]   # charred wood
const SULFUR := [Color("#7a5a22"), Color("#b8922c"), Color("#e8c843"), Color("#fdf08a")]
const OBSIDIAN := [Color("#1a1530"), Color("#272242"), Color("#3c3462"), Color("#6a5f9e"), Color("#b9b0e6")]
const SALAMANDER := [Color("#3d1531"), Color("#71203a"), Color("#aa363b"), Color("#d9603f")]

const N := 64
const SWAY := Plants.SWAY_M
const CLEAR := Color(0, 0, 0, 0)

static func build(s, seed: int) -> void:
	_build_volcanic_sample(s, seed)
	_build_volcanic(s, seed)
	_build_autumn(s, seed)
	_build_blossom(s, seed)

## The approved sample's volcanic set: names, seed offsets and pixels exactly as biomes_glow.gd drew them.
static func _build_volcanic_sample(s, seed: int) -> void:
	# grounds
	s.add_ground("volcanic_basalt", _basalt(seed + 1))
	s.add_ground("volcanic_ash", _ash(seed + 2))
	s.add_ground("volcanic_scorch", _scorch(seed + 3))
	s.add_ground("volcanic_lava", _lava(seed + 4))
	s.add_ground("volcanic_crag", _crag(seed + 5))
	s.add_ground("volcanic_cliff", _cliff(seed + 6))
	# volcanic sprites
	for v in 2:
		var t := _charred(v, seed + 100 + v)
		s.add("bio/volcanic/charred_tree/%d" % v, t["img"], t["origin"])
		_shadow(s, "bio/volcanic/charred_tree/%d" % v, 13.0, 4.5, 4.0, 0.5)
		var l := _lily(v, seed + 110 + v)
		s.add("bio/volcanic/fire_lily/%d" % v, l["img"], l["origin"])
		var tf := _tuft(v, [P.WHEAT[3], P.WHEAT[2], P.WHEAT[1], P.WHEAT[0]])
		s.add("bio/volcanic/tuft/%d" % v, tf["img"], tf["origin"])
		var b := _basalt_rock(v, seed + 120 + v)
		s.add("bio/volcanic/basalt/%d" % v, b["img"], b["origin"])
		_shadow(s, "bio/volcanic/basalt/%d" % v, 10.0 + v * 3.0, 4.0, 3.0, 0.0)
		var ck := _crack(v, seed + 130 + v)
		s.add("bio/volcanic/crack/%d" % v, ck["img"], ck["origin"])
	var su := _sulfur(seed + 140)
	s.add("bio/volcanic/sulfur", su["img"], su["origin"])
	_shadow(s, "bio/volcanic/sulfur", 14.0, 5.0, 3.0, 0.0)
	var ob := _obsidian(seed + 141)
	s.add("bio/volcanic/obsidian", ob["img"], ob["origin"])
	_shadow(s, "bio/volcanic/obsidian", 13.0, 4.5, 3.0, 0.0)
	var vt := _vent(seed + 142)
	s.add("bio/volcanic/vent", vt["img"], vt["origin"])
	_shadow(s, "bio/volcanic/vent", 16.0, 5.0, 3.0, 0.0)
	for v in 3:
		var sm := _smoke(v, seed + 150 + v)
		s.add("bio/volcanic/smoke/%d" % v, sm["img"], sm["origin"])
	var fr: Array[Image] = []
	for f in 4:
		fr.append(_salamander(f))
	s.add_anim("bio/volcanic/salamander", fr, 6.0, true, Vector2i(20, 24))
	_shadow(s, "bio/volcanic/salamander", 13.0, 3.5, 1.0, 0.0)

static func _shadow(s, name: String, rx: float, ry: float, dx: float, dy: float) -> void:
	var sh := Plants._shadow_sprite(rx, ry, dx, dy)
	s.add(name + ".shadow", sh["img"], sh["origin"])

# --- Shared helpers -------------------------------------------------------------------------------

## Crop to the art (+ `side` clear px left/right for sway, `pad` px all round for glow rings) and outline
## it once with INK. Returns {"img", "origin"}: origin = `foot` mapped into the new image.
static func _fin(c: Image, foot: Vector2i, side: int = 0, pad: int = 0) -> Dictionary:
	var u := c.get_used_rect()
	var mx := 1 + side + pad
	var my := 1 + pad
	var im := Px.img(u.size.x + mx * 2, u.size.y + my * 2)
	im.blit_rect(c, u, Vector2i(mx, my))
	Plants._outline(im)
	return {"img": im, "origin": foot - u.position + Vector2i(mx, my)}

## Opaque pixels of `mask`, shifted by `off` (glow sources for _halo).
static func _pts(mask: Image, off: Vector2i) -> Array:
	var out: Array = []
	var u := mask.get_used_rect()
	for y in range(u.position.y, u.end.y):
		for x in range(u.position.x, u.end.x):
			if mask.get_pixel(x, y).a > 0.5:
				out.append(Vector2i(x, y) + off)
	return out

## Stepped glow: EMPTY pixels within r1 px of a source pixel get `c` at alpha a1, within r2 px at a2.
## Two crisp rings, never a gradient. Paint after the outline (the INK ring is never touched).
static func _halo(im: Image, src: Array, c: Color, a1: float, a2: float, r1: float = 2.3, r2: float = 3.3) -> void:
	var w := im.get_width()
	var h := im.get_height()
	var best := PackedFloat32Array()
	best.resize(w * h)
	best.fill(99.0)
	var R := ceili(r2)
	for p: Vector2i in src:
		for dy in range(-R, R + 1):
			var y := p.y + dy
			if y < 0 or y >= h:
				continue
			for dx in range(-R, R + 1):
				var x := p.x + dx
				if x < 0 or x >= w:
					continue
				var d := sqrt(float(dx * dx + dy * dy))
				if d < best[y * w + x]:
					best[y * w + x] = d
	for y in h:
		for x in w:
			var d := best[y * w + x]
			if d > r2 or im.get_pixel(x, y).a > 0.01:
				continue
			im.set_pixel(x, y, Color(c, a1 if d <= r1 else a2))

## Tileable cellular noise (64 px period, k x k jittered cells): x = distance to the nearest cell point,
## y = distance to the cell border (F2 - F1), z = the cell's id (0..996).
static func _cells(x: float, y: float, k: int, seed: int) -> Vector3:
	var cs := float(N) / k
	var gx := floori(x / cs)
	var gy := floori(y / cs)
	var f1 := 1e9
	var f2 := 1e9
	var id := 0
	for j in range(-1, 2):
		for i in range(-1, 2):
			var cx := gx + i
			var cy := gy + j
			var wx := posmod(cx, k)
			var wy := posmod(cy, k)
			var px := (cx + 0.15 + 0.7 * Px.rand01(wx, wy, seed)) * cs
			var py := (cy + 0.15 + 0.7 * Px.rand01(wx, wy, seed + 1)) * cs
			var d := Vector2(x + 0.5 - px, y + 0.5 - py).length()
			if d < f1:
				f2 = f1
				f1 = d
				id = Px.hash3(wx, wy, seed + 2) % 997
			elif d < f2:
				f2 = d
	return Vector3(f1, f2 - f1, id)

## Faceted stone (plants.gd _rock with any 5-tone ramp): Voronoi facets, one cel tone each from the
## facet normal, lit top-left rim, a crack from the top facet.
static func _rock(im: Image, cx: float, gy: float, rx: float, ry: float, sd: int, ramp: Array) -> void:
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
	var kx := int(cx + rx * 0.15)
	var ky := int(cy - ry * 0.35)
	Px.tint(layer, kx, ky, ramp[1]); Px.tint(layer, kx + 1, ky + 1, ramp[1])
	Px.tint(layer, kx + 1, ky + 2, ramp[0]); Px.tint(layer, kx + 2, ky + 3, ramp[1])
	Px.paste(im, layer, 0, 0)

## Glassy prisms rising from the ground line gy, drawn in list order (back first); each entry
## [dx, height, half width, lean]. Lit left face, shaded right face with a dark rim, a bright top facet and
## a glint along the lit edge; overlapping prisms get a ramp[0] seam. `core` adds a glowing inner streak.
## Every prism pixel is also painted into `mask` (glow source for _halo).
static func _shards(c: Image, cx: float, gy: float, list: Array, ramp: Array, core: bool, mask: Image) -> void:
	for e in list:
		var L := Px.img(c.get_width(), c.get_height())
		var x0: float = cx + float(e[0])
		var h: float = e[1]
		var w: float = e[2]
		var ln: float = e[3]
		var tip := Vector2(x0 + ln * h, gy - h)
		var k := 0.72
		var sl := Vector2(x0 - w + ln * h * k, gy - h * k)
		var sr := Vector2(x0 + w + ln * h * k, gy - h * k)
		var rb := Vector2(x0 - w * 0.1, gy)
		var rt := Vector2(x0 - w * 0.1 + ln * h * k, gy - h * k)
		Px.poly(L, PackedVector2Array([Vector2(x0 - w, gy), sl, tip, sr, Vector2(x0 + w, gy)]), ramp[2])
		Px.poly(L, PackedVector2Array([Vector2(x0 - w, gy), sl, rt, rb]), ramp[3])
		Px.poly(L, PackedVector2Array([sl, tip, rt]), ramp[4])
		Px.line(L, roundi(x0 + w) - 1, int(gy) - 1, roundi(sr.x) - 1, roundi(sr.y) + 1, ramp[1])
		Px.line(L, roundi(x0 - w) + 1, int(gy) - 2, roundi(sl.x) + 1, roundi(sl.y) + 2, ramp[4])
		if core:
			var a := Vector2(x0 + w * 0.35, gy - 2.0)
			var b := Vector2(x0 + w * 0.35 + ln * h * 0.55, gy - h * 0.55)
			Px.line(L, roundi(a.x), roundi(a.y), roundi(b.x), roundi(b.y), ramp[4])
			var m := a.lerp(b, 0.5)
			Px.put(L, roundi(m.x), roundi(m.y), P.WHITE)
			Px.put(L, roundi(m.x), roundi(m.y) + 1, P.WHITE)
		Chars._layer_on(c, L, ramp[0])
		mask.blend_rect(L, Rect2i(Vector2i.ZERO, L.get_size()), Vector2i.ZERO)

## Pixel-map tuft (plants.gd TUFTS) in any 4-tone ramp [sun tip, lit, mid, shade].
static func _tuft(v: int, r: Array) -> Dictionary:
	var c := Px.img(20, 14)
	var rows: Array = Plants.TUFTS[v % Plants.TUFTS.size()]
	var w: int = (rows[0] as String).length()
	Plants._stamp(c, 10 - w / 2, 10 - rows.size() + 1, rows, {"h": r[0], "l": r[1], "m": r[2], "d": r[3]})
	return Plants._finish(c, Vector2i(10, 10), SWAY)

# --- Volcanic grounds -----------------------------------------------------------------------------

## Domain-warped cellular noise (breaks the Voronoi regularity): see _cells.
static func _wcells(x: int, y: int, k: int, seed: int, amp: float) -> Vector3:
	var wx := x + (Px.noise(x, y, seed + 20, 16.0, N) - 0.5) * amp
	var wy := y + (Px.noise(x, y, seed + 21, 16.0, N) - 0.5) * amp
	return _cells(wx, wy, k, seed)

## Cooled basalt = the worn tops of basalt columns: a thin warped joint network (a dark crack, or pale ash
## where the joint is filled), each slab one cel tone with a lit top-left lip; lit pebbles, ash specks.
static func _basalt(seed: int) -> Image:
	var b := BASALT
	var im := Px.img(N, N)
	var seam := PackedByteArray()
	seam.resize(N * N)
	var cid := PackedInt32Array()
	cid.resize(N * N)
	for y in N:
		for x in N:
			var c := _wcells(x, y, 4, seed, 10.0)
			seam[y * N + x] = 1 if c.y < 0.75 else 0
			cid[y * N + x] = int(c.z)
	for y in N:
		for x in N:
			var i := y * N + x
			if seam[i] == 1:
				im.set_pixel(x, y, ASH[1] if Px.noise(x, y, seed + 31, 9.0, N) > 0.66 else b[0])
				continue
			var v := Px.noise(x, y, seed + 5, 8.0, N)
			var t := 2 if v < 0.68 else 3
			if cid[i] % 5 == 1 and v > 0.3:
				t = 3
			if seam[posmod(y - 1, N) * N + x] == 1 or seam[y * N + posmod(x - 1, N)] == 1:
				t += 1
			im.set_pixel(x, y, b[clampi(t, 1, 4)])
	# grit: a lit pebble with a dark foot; ash caught in hollows
	Terrain._scatter(im, seed + 9, 7, 0.6, func(m: Image, x: int, y: int, h: int) -> void:
		Terrain._wput(m, x, y, b[4] if h % 4 == 0 else b[3]); Terrain._wput(m, x + 1, y, b[3])
		Terrain._wput(m, x, y + 1, b[1]); Terrain._wput(m, x + 1, y + 1, b[0]))
	Terrain._scatter(im, seed + 12, 13, 0.45, func(m: Image, x: int, y: int, h: int) -> void:
		Terrain._wput(m, x, y, ASH[1]); Terrain._wput(m, x + 1, y, ASH[2]); Terrain._wput(m, x + 2, y, ASH[1]))
	return im

## Grey volcanic ash: soft drifts with wind ripples, dark cinders poking through.
static func _ash(seed: int) -> Image:
	var a := ASH
	var im := Terrain._base(seed, [a[1], a[2], a[2], a[3]], [0.22, 0.48, 0.74], 10.0)
	Terrain._scatter(im, seed, 7, 0.8, func(m: Image, x: int, y: int, h: int) -> void:
		var n := 3 + h % 3
		for i in n:
			var oy := 0 if i % 3 else -1
			Terrain._wput(m, x + i, y + oy, a[3] if i < n - 1 else a[4])
			Terrain._wput(m, x + i, y + oy + 1, a[1]))
	Terrain._scatter(im, seed + 5, 6, 0.5, func(m: Image, x: int, y: int, h: int) -> void:
		Terrain._wput(m, x, y, BASALT[1])
		if h % 3 == 0:
			Terrain._wput(m, x + 1, y, BASALT[2]))
	return im

## Scorched earth: burnt soil, charcoal flecks with an ash speck, dead blades.
static func _scorch(seed: int) -> Image:
	var s := SCORCH
	var im := Terrain._base(seed, [s[1], s[2], s[2], s[3]], [0.25, 0.55, 0.85], 10.0)
	Terrain._scatter(im, seed + 4, 6, 0.7, func(m: Image, x: int, y: int, h: int) -> void:
		Terrain._wput(m, x, y, CHAR[1]); Terrain._wput(m, x + 1, y, CHAR[0])
		Terrain._wput(m, x, y - 1, ASH[2] if h % 2 else s[3]))
	Terrain._scatter(im, seed, 11, 0.5, func(m: Image, x: int, y: int, h: int) -> void:
		Terrain._wput(m, x, y, P.WHEAT[1]); Terrain._wput(m, x + 1, y - 1, P.WHEAT[2])
		Terrain._wput(m, x + 1, y, P.WHEAT[0]))
	return im

## Lava (drawn by the shader's water path): mostly molten. Calm flow bands (red-orange, orange, yellow)
## with one bright flow line, thin broken veins of cooling crust in the cooler bands only (dark, a crust
## lip above, a shadowed melt pixel below), a few small crust flakes and hot bubbles. No big shapes, so
## the 64 px repeat stays quiet.
static func _lava(seed: int) -> Image:
	var f := P.FIRE
	var im := Px.img(N, N)
	var band := PackedFloat32Array()
	band.resize(N * N)
	var vein := PackedByteArray()
	vein.resize(N * N)
	for y in N:
		for x in N:
			var v := Px.noise(x, y, seed, 16.0, N) * 0.65 + Px.noise(x, y, seed + 1, 7.0, N) * 0.35
			band[y * N + x] = v
			if v < 0.56 and absf(Px.noise(x, y, seed + 11, 11.0, N) - 0.5) < 0.02 \
					and Px.noise(x, y, seed + 13, 9.0, N) > 0.5:
				vein[y * N + x] = 1
	for y in N:
		for x in N:
			var i := y * N + x
			var v := band[i]
			var col: Color = f[1] if v < 0.3 else (f[2] if v < 0.67 else f[3])
			if absf(v - 0.5) < 0.011:
				col = f[3]
			if vein[i] == 1:
				col = CRUST[1] if Px.rand01(x, y, seed) < 0.7 else CRUST[0]
			elif vein[posmod(y + 1, N) * N + x] == 1:
				col = CRUST[2]
			elif vein[posmod(y - 1, N) * N + x] == 1:
				col = f[1] if v >= 0.3 else f[0]
			im.set_pixel(x, y, col)
	# small crust flakes (cool bands only) and hot bubbles (warm bands only)
	Terrain._scatter(im, seed + 9, 13, 0.5, func(m: Image, x: int, y: int, h: int) -> void:
		if band[posmod(y, N) * N + posmod(x, N)] >= 0.5:
			return
		var w := 2 + h % 2
		for k in w:
			Terrain._wput(m, x + k, y, CRUST[2]); Terrain._wput(m, x + k, y + 1, CRUST[1])
		Terrain._wput(m, x + w, y + 1, f[3]))
	Terrain._scatter(im, seed + 10, 11, 0.45, func(m: Image, x: int, y: int, h: int) -> void:
		if band[posmod(y, N) * N + posmod(x, N)] < 0.5:
			return
		Terrain._wput(m, x, y, f[4]); Terrain._wput(m, x + 1, y, f[3]); Terrain._wput(m, x - 1, y, f[3])
		Terrain._wput(m, x, y - 1, f[3]))
	return im

## Basalt high ground: ridged crack network (dark seam, lit lip above), pale ash in the hollows.
static func _crag(seed: int) -> Image:
	var b := BASALT
	var im := Terrain._base(seed, [b[2], b[3], b[3], b[4]], [0.3, 0.6, 0.86], 12.0)
	for y in N:
		for x in N:
			var r := absf(Px.noise(x, y, seed + 11, 14.0, N) - 0.5)
			if r < 0.03:
				im.set_pixel(x, y, b[0])
				im.set_pixel(x, posmod(y - 1, N), b[3])
			elif r < 0.07:
				im.set_pixel(x, y, b[1])
	Terrain._scatter(im, seed, 9, 0.6, func(m: Image, x: int, y: int, h: int) -> void:
		Terrain._wput(m, x, y, ASH[3]); Terrain._wput(m, x + 1, y, ASH[2]); Terrain._wput(m, x, y + 1, ASH[1]))
	return im

## Columnar basalt wall: narrow prism columns (lit left face, mid right face, dark seams) broken by joints.
static func _cliff(seed: int) -> Image:
	var b := BASALT
	var im := Px.img(N, N)
	im.fill(b[0])
	var x := 0
	var col := 0
	while x < N:
		var w := 5 + Px.hash3(col, 0, seed) % 3
		if x + w > N - 4:
			w = N - x
		var y := -(Px.hash3(col, 1, seed) % 20)
		var k := 0
		while y < N:
			var sh := 14 + Px.hash3(col, k + 2, seed) % 14
			var half := 1 + (w - 1) / 2
			for yy in range(y + 1, y + sh):
				for xx in range(x + 1, x + w):
					var lx := xx - x
					var ly := yy - y
					var t: Color = b[3] if lx <= half else b[2]
					if lx == 1 and ly < 3:
						t = b[4]
					elif ly == 1:
						t = b[4] if lx <= half else b[3]
					if lx == w - 1 or ly == sh - 1:
						t = b[1]
					im.set_pixel(posmod(xx, N), posmod(yy, N), t)
			y += sh
			k += 1
		x += w
		col += 1
	return im

# --- Volcanic sprites -----------------------------------------------------------------------------

## A dead, fire-blackened tree: charcoal trunk (plants.gd _trunk recoloured) and bare forked limbs,
## lit top-left, pale ash settled on the upper surfaces; v0 still smoulders in one crack.
static func _charred(v: int, sd: int) -> Dictionary:
	var c := Px.img(100, 120)
	var r := Px.rng(sd, v)
	var cx := 50.0
	var gy := 110
	var top := gy - (46 if v == 0 else 54)
	var lean := r.randf_range(-2.0, 2.0)
	Plants._trunk(c, cx, top, gy, 9.0 if v == 0 else 8.0, 14.0, lean, sd, top)
	for y in c.get_height():
		for x in c.get_width():
			var p := c.get_pixel(x, y)
			if p.a < 0.5:
				continue
			for i in 4:
				if p.is_equal_approx(P.BARK[i]):
					c.set_pixel(x, y, CHAR[i])
					break
	var L := Px.img(100, 120)
	var tx := cx + lean
	# [angle deg, length, width, start drop below the trunk top]
	var limbs: Array = [[-138.0, 34.0, 6, 4.0], [-52.0, 38.0, 6, 2.0], [-96.0, 18.0, 6, 0.0]] if v == 0 \
		else [[-122.0, 30.0, 5, 2.0], [-68.0, 42.0, 6, 0.0], [-22.0, 18.0, 4, 18.0]]
	for lb in limbs:
		_limb(L, tx + (2.0 if lb[3] > 10.0 else 0.0), top + 3.0 + lb[3], deg_to_rad(lb[0]), lb[1], lb[2], 2, r)
	Px.paste(c, L, 0, 0)
	Px.edge_light(c, CHAR[3], CHAR[1])
	# ash on the upper surfaces (pixels with open sky above), above the root flare
	var src := c.duplicate() as Image
	for y in range(1, gy - 8):
		for x in c.get_width():
			if src.get_pixel(x, y).a > 0.5 and src.get_pixel(x, y - 1).a < 0.5 and Px.rand01(x, y, sd) < 0.7:
				c.set_pixel(x, y, ASH[3] if Px.rand01(x, y, sd + 1) < 0.6 else ASH[2])
	if v == 0:
		var ex := int(cx) + 1
		for k in 4:
			Px.tint(c, ex + k / 2, gy - 22 + k, P.FIRE[1] if k % 3 else P.FIRE[2])
	return _fin(c, Vector2i(int(cx), gy), 0)

## One bare limb: three wobbling segments tapering in width (thick limbs stay >= 2 px); twigs fork off
## the 2nd and 3rd segments, alternating sides.
static func _limb(im: Image, x: float, y: float, ang: float, ln: float, w: int, depth: int, r: RandomNumberGenerator) -> void:
	var a := ang
	var px := x
	var py := y
	var side := 1.0 if r.randf() < 0.5 else -1.0
	for s in 3:
		a += r.randf_range(-0.2, 0.2)
		var nx := px + cos(a) * ln / 3.0
		var ny := py + sin(a) * ln / 3.0
		var ww := maxi(w - s * maxi(w / 3, 1), 2 if depth == 2 else 1)
		Px.line(im, roundi(px), roundi(py), roundi(nx), roundi(ny), CHAR[2], ww)
		if depth > 0 and s >= 1:
			_limb(im, nx, ny, a + side * r.randf_range(0.5, 0.8), ln * (0.5 if s == 1 else 0.38), maxi(ww - 1, 1), depth - 1, r)
			side = -side
		px = nx
		py = ny

const LILY := [
	"y.....o",
	"yo...oO",
	".oyWoO.",
	".oOOOr.",
	"..rOr..",
	"...r...",
]

## Fire-lily: a fan of dark strap leaves and 2-3 upturned flame-coloured trumpets on thin stems.
static func _lily(v: int, sd: int) -> Dictionary:
	var c := Px.img(30, 32)
	var cx := 15
	var gy := 26
	var L := Px.img(30, 32)
	for lf in [[-7, -4], [-5, -9], [5, -8], [7, -3], [1, -6]]:
		Px.line(L, cx, gy, cx + lf[0], gy + lf[1], P.LEAF[2], 2)
	Px.edge_light(L, P.LEAF[3], P.LEAF[1])
	Px.paste(c, L, 0, 0)
	var heads: Array = [[-3, -15], [3, -19]] if v == 0 else [[-4, -13], [2, -18], [6, -11]]
	var pal := {"y": P.FIRE[3], "o": P.FIRE[2], "O": P.FIRE[1], "r": P.FIRE[0], "W": P.FIRE[4]}
	for hd in heads:
		var hx: int = cx + hd[0]
		var hy: int = gy + hd[1]
		Px.line(c, cx + hd[0] / 3, gy - 3, hx, hy + 4, P.LEAF[1], 1)
		Plants._stamp(c, hx - 3, hy - 1, LILY, pal)
	return _fin(c, Vector2i(cx, gy), SWAY)

## Loose basalt rocks (faceted, dusted with ash on top).
static func _basalt_rock(v: int, sd: int) -> Dictionary:
	var c := Px.img(48, 40)
	var cx := 24.0
	var gy := 32
	if v == 1:
		_rock(c, cx + 7.0, gy, 6.0, 4.5, sd + 50, BASALT)
		_rock(c, cx - 2.0, gy - 1, 10.0, 7.5, sd, BASALT)
	else:
		_rock(c, cx, gy, 8.0, 6.0, sd, BASALT)
	_dust(c, sd, gy - 3)
	return _fin(c, Vector2i(int(cx), gy), 0)

## Pale ash on the top surfaces of whatever is drawn on `c` (rows above `below`).
static func _dust(c: Image, sd: int, below: int) -> void:
	var src := c.duplicate() as Image
	for y in range(1, below):
		for x in c.get_width():
			if src.get_pixel(x, y).a > 0.5 and src.get_pixel(x, y - 1).a < 0.5 and Px.rand01(x, y, sd) < 0.55:
				c.set_pixel(x, y, ASH[3])

## Sulfur deposit: a basalt outcrop crusted with blocky yellow crystals, nuggets spilled at its foot.
static func _sulfur(sd: int) -> Dictionary:
	var c := Px.img(48, 40)
	var cx := 24.0
	var gy := 32
	_rock(c, cx + 8.0, gy, 6.0, 4.5, sd + 1, BASALT)
	_rock(c, cx - 2.0, gy, 11.0, 8.0, sd, BASALT)
	# the crust: blocks (and a few spikes) sitting on the rock's top surface, back rows first
	var tops := {}
	for x in range(int(cx) - 14, int(cx) + 14):
		for y in c.get_height():
			if c.get_pixel(x, y).a > 0.5:
				tops[x] = y
				break
	for x in range(int(cx) - 11, int(cx) + 12, 3):
		if not tops.has(x):
			continue
		var ty: int = tops[x]
		var s := 3 + Px.hash3(x, 1, sd) % 3
		if Px.rand01(x, 2, sd) < 0.4 and x < int(cx) + 6:
			Px.rect(c, x, ty - 6, 2, 7, SULFUR[2])
			Px.rect(c, x, ty - 6, 1, 6, SULFUR[3])
			Px.put(c, x + 1, ty, SULFUR[1])
		_nugget(c, x - 1, ty - s + 2, s)
		if x < int(cx) + 9:
			_nugget(c, x + 1, ty + 1, maxi(s - 1, 2))
	for s in [[-14, -2, 3], [13, -1, 2], [-17, 0, 2]]:
		_nugget(c, int(cx) + s[0], gy + s[1], s[2])
	return _fin(c, Vector2i(int(cx), gy), 0)

## One sulfur crystal block: lit top, body, shaded right column and a dark foot pixel.
static func _nugget(c: Image, x: int, y: int, s: int) -> void:
	Px.rect(c, x, y, s, s, SULFUR[2])
	Px.rect(c, x, y, s, 1, SULFUR[3])
	Px.rect(c, x + s - 1, y + 1, 1, s - 1, SULFUR[1])
	Px.put(c, x + s - 1, y + s - 1, SULFUR[0])

## Obsidian outcrop: black volcanic glass shards on a low glassy mound.
static func _obsidian(sd: int) -> Dictionary:
	var c := Px.img(52, 48)
	var cx := 26.0
	var gy := 40
	var mask := Px.img(52, 48)
	Px.shaded_ellipse(c, cx, gy - 2.0, 13.0, 4.5, OBSIDIAN, 0, 3)
	_shards(c, cx, gy - 1.0, [[-6, 16.0, 4.0, -0.35], [3, 22.0, 4.5, 0.12], [9, 12.0, 3.5, 0.45], [-1, 11.0, 4.0, -0.1]],
		OBSIDIAN, false, mask)
	return _fin(c, Vector2i(int(cx), gy), 0)

## Fumarole: a squat crusted cone with a lava-lit crater, ash streaks and sulfur on the rim.
static func _vent(sd: int) -> Dictionary:
	var c := Px.img(64, 48)
	var cx := 32.0
	var gy := 40
	var top := gy - 16.0
	Px.poly(c, PackedVector2Array([Vector2(cx - 21, gy + 1), Vector2(cx - 12, gy - 8), Vector2(cx - 9, top),
		Vector2(cx + 9, top), Vector2(cx + 13, gy - 8), Vector2(cx + 21, gy + 1)]), BASALT[2])
	Chars._shade_blob(c, cx - 2.0, gy - 4.0, 22.0, 19.0, BASALT, 1, 4, 0.2)
	# ash streaks running down the flanks
	for k in 6:
		var sx := int(cx) - 12 + k * 5
		var dir := -1 if k < 3 else 1
		for j in 4 + k % 3:
			Px.tint(c, sx + dir * (j / 3), int(top) + 3 + j * 2, ASH[3] if k < 2 else (ASH[2] if k < 4 else ASH[1]))
	# crater: lit lip, dark throat, lava glowing at the bottom
	Px.ellipse(c, cx, top + 0.5, 10.0, 3.8, BASALT[4])
	Px.ellipse(c, cx + 0.5, top + 1.0, 8.0, 2.8, BASALT[0])
	Px.ellipse(c, cx + 0.5, top + 1.5, 6.0, 1.8, P.FIRE[1])
	Px.rect(c, int(cx) - 3, int(top) + 1, 6, 1, P.FIRE[2])
	Px.rect(c, int(cx) - 1, int(top) + 1, 3, 1, P.FIRE[3])
	Px.put(c, int(cx), int(top) + 1, P.FIRE[4])
	for s in [[-8, -1], [-6, -2], [-7, -2], [6, -2], [8, -1], [9, 0]]:
		Px.tint(c, int(cx) + s[0], int(top) + s[1] + 1, SULFUR[3] if s[0] < 0 else SULFUR[2])
	return _fin(c, Vector2i(int(cx), gy), 0)

## Smoke puff ("over" sprite, origin = centre): scalloped pale lobes lit top-left (seams between lobes),
## no ink; body alpha 0.75 and a 0.4 rim (two crisp steps, pixel edges). Bigger puffs for higher up.
static func _smoke(v: int, sd: int) -> Dictionary:
	var r: float = [8.0, 11.0, 14.0][v]
	var c := Px.img(72, 60)
	var cx := 36.0
	var cy := 30.0
	var ramp := [ASH[2], ASH[3], ASH[4], P.WHITE]
	var lobes := [[0.25, -0.5, 0.55], [-0.15, 0.0, 0.85], [-0.75, 0.3, 0.55], [0.7, 0.32, 0.6]]
	for i in lobes.size():
		var p: Array = lobes[i]
		var lx: float = cx + float(p[0]) * r
		var ly: float = cy + float(p[1]) * r
		var lr: float = r * float(p[2])
		Plants._clump(c, lx + 0.5, ly + 1.0, lr + 1.0, lr * 0.85 + 1.0, ramp, 0.0, sd + i, ASH[2], true, 4.0)
		Plants._clump(c, lx, ly, lr, lr * 0.85, ramp, 0.6, sd + i, CLEAR, false, 4.0, 0.0)
	var src := c.duplicate() as Image
	for y in c.get_height():
		for x in c.get_width():
			if src.get_pixel(x, y).a < 0.5:
				continue
			var rim := Px.get_a(src, x - 1, y) < 0.5 or Px.get_a(src, x + 1, y) < 0.5 or Px.get_a(src, x, y - 1) < 0.5 \
					or Px.get_a(src, x, y + 1) < 0.5
			c.set_pixel(x, y, Color(src.get_pixel(x, y), 0.4 if rim else 0.75))
	var u := c.get_used_rect()
	var im := c.get_region(u)
	return {"img": im, "origin": Vector2i(int(cx) - u.position.x, int(cy) - u.position.y)}

## Glowing lava fissure (flat ground decal, no ink): a jagged crack with a yellow core, orange and red
## rims, then two stepped glow rings on the rock around it.
static func _crack(v: int, sd: int) -> Dictionary:
	var c := Px.img(80, 40)
	var r := Px.rng(sd, v)
	var pts: Array[Vector2] = []
	var n := 9 if v == 0 else 6
	var span := 60.0 if v == 0 else 40.0
	var ph := r.randf_range(0.0, TAU)
	for i in n + 1:
		pts.append(Vector2(10.0 + span * i / n + r.randf_range(-1.5, 1.5), 20.0 + 5.0 * sin(i * 0.8 + ph) + r.randf_range(-1.5, 1.5)))
	var core := Px.img(80, 40)
	for i in n:
		var w := 2 if (i > 0 and i < n - 1) else 1
		Px.line(core, roundi(pts[i].x), roundi(pts[i].y), roundi(pts[i + 1].x), roundi(pts[i + 1].y), P.FIRE[3], w)
	var bi := n / 2
	var bend := pts[bi] + Vector2(r.randf_range(-6.0, 6.0), -9.0 if v == 0 else 8.0)
	Px.line(core, roundi(pts[bi].x), roundi(pts[bi].y), roundi(bend.x), roundi(bend.y), P.FIRE[3], 1)
	# rims: orange then red around the core (4-neighbour dilation)
	var rim1 := _grow(core)
	var rim2 := _grow(rim1)
	for y in c.get_height():
		for x in c.get_width():
			if core.get_pixel(x, y).a > 0.5:
				c.set_pixel(x, y, P.FIRE[4] if Px.rand01(x, y, sd) < 0.18 else P.FIRE[3])
			elif rim1.get_pixel(x, y).a > 0.5:
				c.set_pixel(x, y, P.FIRE[2])
			elif rim2.get_pixel(x, y).a > 0.5 and Px.rand01(x, y, sd + 1) < 0.85:
				c.set_pixel(x, y, P.FIRE[1])
	_halo(c, _pts(rim1, Vector2i.ZERO), P.FIRE[2], 0.3, 0.14, 2.3, 3.3)
	var u := c.get_used_rect()
	var im := c.get_region(u)
	return {"img": im, "origin": Vector2i(u.size.x / 2, u.size.y - 1)}

## Mask grown by one pixel (4-neighbour).
static func _grow(m: Image) -> Image:
	var o := m.duplicate() as Image
	for y in m.get_height():
		for x in m.get_width():
			if m.get_pixel(x, y).a > 0.5:
				continue
			if Px.get_a(m, x - 1, y) > 0.5 or Px.get_a(m, x + 1, y) > 0.5 or Px.get_a(m, x, y - 1) > 0.5 \
					or Px.get_a(m, x, y + 1) > 0.5:
				o.set_pixel(x, y, Color.WHITE)
	return o

## Cinder salamander (40x28 cell, faces right, origin (20, 24)): crimson body with yellow spots, a curled
## tail; frame f sways the tail tip and pulses the throat.
static func _salamander(f: int) -> Image:
	var im := Px.img(40, 28)
	var R := SALAMANDER
	var gy := 24
	var tw: int = [0, 1, 2, 1][f]
	var L := Px.img(40, 28)
	# far legs
	for lx in [14, 27]:
		Px.rect(L, lx, gy - 5, 2, 4, R[0])
		Px.rect(L, lx - 1, gy - 1, 4, 1, R[0])
	Chars._layer_on(im, L)
	# tail curling up behind
	L = Px.img(40, 28)
	Px.poly(L, PackedVector2Array([Vector2(14, gy - 10), Vector2(8, gy - 9), Vector2(4, gy - 12 - tw), Vector2(2, gy - 14 - tw),
		Vector2(2, gy - 11 - tw), Vector2(5, gy - 6), Vector2(14, gy - 4)]), R[1])
	Px.line(L, 13, gy - 9, 7, gy - 8, R[2])
	Chars._layer_on(im, L)
	# body + head, shaded as one form
	L = Px.img(40, 28)
	Px.ellipse(L, 21.0, gy - 7.0, 9.5, 4.2, R[2])
	Px.ellipse(L, 31.0, gy - 8.5, 5.2, 3.8, R[2])
	Chars._shade_blob(L, 23.0, gy - 10.0, 14.0, 7.0, R, 0, 3, 0.3)
	for s in [[15, gy - 10], [20, gy - 11], [25, gy - 10]]:
		Px.tint(L, s[0], s[1], P.FIRE[3]); Px.tint(L, s[0] + 1, s[1], P.FIRE[3]); Px.tint(L, s[0] + 1, s[1] + 1, P.FIRE[2])
	Px.tint(L, 32, gy - 10, P.INK); Px.tint(L, 33, gy - 10, P.INK); Px.tint(L, 32, gy - 11, P.WHITE)
	Px.tint(L, 33, gy - 11, P.INK)
	for x in range(31, 36):
		Px.tint(L, x, gy - 7 + (1 if f == 2 and x > 32 else 0), R[0])
	Chars._layer_on(im, L)
	# near legs
	L = Px.img(40, 28)
	for lx in [16, 29]:
		Px.rect(L, lx, gy - 5, 3, 4, R[1])
		Px.rect(L, lx, gy - 5, 1, 3, R[2])
		Px.rect(L, lx - 1, gy - 1, 5, 1, R[1])
	Chars._layer_on(im, L)
	Chars._ink(im)
	return im

# --- Panels ---------------------------------------------------------------------------------------

static func panels() -> Array:
	var out: Array = [_volcanic()]
	for p: Dictionary in [_autumn(), _blossom()]:
		if not p.is_empty():
			out.append(p)
	return out

## Entries whose art is lit from the top-left and must not be mirrored.
static func _no_flip(o: Array, keys: Array) -> void:
	for e: Array in o:
		for k: String in keys:
			if (e[0] as String).contains(k):
				e[3] = false

static func _volcanic() -> Dictionary:
	var m := Hub.grid("b")
	for y in Hub.MAP_H:
		for x in Hub.MAP_W:
			if y < 3 + int(Px.noise(x, y, 53, 5.0) * 4.0):
				Hub.put(m, x, y, "M")
			elif Px.noise(x, y, 51, 4.5) > 0.6:
				Hub.put(m, x, y, "a")
			# south-west: the field ends in scorched earth, then the start planet's grass
			var sw := float(x) + float(Hub.MAP_H - 1 - y) * 1.1 + Px.noise(x, y, 55, 3.0) * 4.0
			if sw < 7.0:
				Hub.put(m, x, y, ".")
			elif sw < 12.0:
				Hub.put(m, x, y, "s")
	# lava: a pool south-east (continues the view's pool), a channel from the crags, small pools
	for y in range(2, 22):
		var x := 25 + int((Px.noise(0, y, 64, 3.0) - 0.5) * 5.0)
		Hub.put(m, x, y, "~")
		if y > 12:
			Hub.put(m, x + 1, y, "~")
	Hub.blob(m, 24.0, 23.0, 5.0, 4.2, "~", 61, 0.3)
	Hub.blob(m, 27.5, 31.0, 3.0, 2.4, "~", 62, 0.3)
	Hub.blob(m, 6.5, 10.0, 2.4, 1.8, "~", 63, 0.3)
	Hub.blob(m, 22.0, 30.0, 3.0, 2.0, "a", 65, 0.35, "b")
	# west: a hot spring ringed by black sand; south-west: a small ash-field wheat plot (4 x 2 tiles)
	Hub.blob(m, 5.0, 19.0, 3.8, 3.0, "k", 81, 0.3, "ba")
	Hub.blob(m, 5.0, 19.0, 2.4, 1.8, "w", 82, 0.25, "k")
	for y in range(26, 28):
		for x in range(7, 11):
			Hub.put(m, x, y, "s")
	# the hand-laid scene (cols 12..19 x rows 14..21 = the 2x view)
	Hub.stamp(m, 11, 12, [
		"aaaabbbbbb",
		"aaaaabbbbb",
		"aaaaabbbbb",
		"aaaabbbbbb",
		"aaaabbbbbb",
		"aaabbbbbb~",
		"saabbbbb~~",
		"ssabbbb~~~",
		"sssbbb~~~~",
		"sssbbb~~~~",
		"ssssbbb~~~",
		"sssbbbbb~~",
	])
	var o: Array = []
	var over: Array = []
	# hand-laid
	o.append(Hub.obj("bio/volcanic/charred_tree/0", 13.5, 18.0))
	o.append(Hub.obj("bio/volcanic/charred_tree/1", 18.85, 16.85, true))
	o.append(Hub.obj("bio/volcanic/vent", 16.3, 17.0))
	for p in [[524, 509, 0.95], [518, 481, 0.75], [527, 450, 0.5]]:
		over.append(["bio/volcanic/smoke/%d" % (over.size() % 3), p[0], p[1], p[2]])
	o.append(Hub.obj("bio/volcanic/sulfur", 17.7, 17.7))
	o.append(Hub.obj("bio/volcanic/crack/0", 16.0, 20.0))
	o.append(Hub.obj("bio/volcanic/crack/1", 17.6, 19.05))
	o.append(Hub.obj("bio/volcanic/obsidian", 16.5, 21.4))
	o.append(Hub.obj("bio/volcanic/salamander", 14.6, 18.9))
	o.append(Hub.obj("bio/volcanic/basalt/0", 14.6, 15.4))
	o.append(Hub.obj("bio/volcanic/basalt/1", 14.4, 21.7))
	for p in [[12.7, 20.3, false], [13.6, 21.1, true], [12.6, 21.8, false]]:
		o.append(Hub.obj("bio/volcanic/fire_lily/%d" % (o.size() % 2), p[0], p[1], p[2], true))
	for p in [[14.1, 19.9], [12.4, 19.2], [13.2, 16.2]]:
		o.append(Hub.obj("bio/volcanic/tuft/%d" % (o.size() % 2), p[0], p[1], false, true))
	# the rest of the map
	Hub.scatter(m, "a", ["bio/volcanic/charred_tree/0", "bio/volcanic/charred_tree/1"], 0.16, 71, o)
	Hub.scatter(m, "b", ["bio/volcanic/basalt/0", "bio/volcanic/basalt/1", "bio/volcanic/crack/0",
		"bio/volcanic/crack/1"], 0.12, 72, o)
	Hub.scatter(m, "s", ["bio/volcanic/fire_lily/0", "bio/volcanic/fire_lily/1", "bio/volcanic/tuft/0",
		"bio/volcanic/tuft/1"], 0.45, 73, o, true)
	Hub.scatter(m, ".", ["tree/0", "tree/1", "tree/2"], 0.22, 74, o, true)
	Hub.scatter(m, ".", ["tuft/0", "tuft/1", "tuft/2", "tuft/3"], 0.4, 75, o, true, Hub.VIEW_2X, 18, 8)
	Hub.scatter(m, "M", ["bio/volcanic/obsidian", "bio/volcanic/basalt/1"], 0.06, 76, o)
	for p in [[6.5, 22.5], [21.5, 8.5], [29.5, 15.5], [4.5, 15.5], [12.5, 29.5]]:
		if Hub.at(m, int(p[0]), int(p[1])) == "~":
			continue
		o.append(Hub.obj("bio/volcanic/vent", p[0], p[1]))
		o.append(Hub.obj("bio/volcanic/sulfur", p[0] + 1.2, p[1] + 0.9))
		var px := roundi(p[0] * 32.0)
		var py := roundi(p[1] * 32.0)
		over.append(["bio/volcanic/smoke/0", px + 2, py - 34, 0.95])
		over.append(["bio/volcanic/smoke/1", px - 4, py - 61, 0.75])
		over.append(["bio/volcanic/smoke/2", px + 5, py - 92, 0.5])
	# obsidian along the lava shores, salamanders basking
	for y in Hub.MAP_H:
		for x in Hub.MAP_W:
			if m[y][x] != "b" or Hub.VIEW_2X.has_point(Vector2i(x * 32 + 16, y * 32 + 16)):
				continue
			var lava := Hub.at(m, x + 1, y) == "~" or Hub.at(m, x - 1, y) == "~" or Hub.at(m, x, y + 1) == "~"
			if lava and Px.rand01(x, y, 77) < 0.22:
				o.append(Hub.obj("bio/volcanic/obsidian", x + 0.5, y + 0.8))
			elif lava and Px.rand01(x, y, 78) < 0.12:
				o.append(Hub.obj("bio/volcanic/salamander", x + 0.5, y + 0.7, Px.rand01(x, y, 79) < 0.5))
	# production art (all outside the 2x view): ohia and ash shrubs, the wheat plot, ore, creatures, ashfall
	Hub.scatter(m, "a", ["bio/volcanic/ohia/0", "bio/volcanic/ohia/1"], 0.07, 83, o, true)
	Hub.scatter(m, "bk", ["bio/volcanic/ash_shrub/0", "bio/volcanic/ash_shrub/1"], 0.06, 84, o)
	var plot := Rect2i(7 * 32 - 16, 26 * 32, 5 * 32, 3 * 32 + 8)
	o = o.filter(func(e: Array) -> bool: return not plot.has_point(Vector2i(int(e[1]), int(e[2]) - 1)))
	var stages := [[3, 3, 2, 1], [3, 2, 1, 0]]
	for j in 2:
		for i in 4:
			o.append(Hub.obj("bio/volcanic/wheat/%d" % stages[j][i], 7.5 + i, 26.97 + j))
	for i in 4:
		o.append(Hub.obj("bio/volcanic/iron/%d" % i, 10.5 + 1.2 * i, 8.5 + 0.35 * (i % 2)))
	for p in [[2.5, 23.0, 0], [3.8, 23.7, 1], [2.2, 24.5, 2], [4.7, 24.6, 3]]:
		o.append(Hub.obj("bio/volcanic/coal/%d" % p[2], p[0], p[1]))
	for c in [["bio/volcanic/tortoise/idle", 8.6, 15.2, false], ["bio/volcanic/tortoise/walk", 21.0, 30.5, true],
			["bio/volcanic/salamander/walk", 9.3, 10.6, true], ["bio/volcanic/salamander/idle", 27.5, 28.4, true]]:
		if Hub.at(m, int(c[1]), int(c[2])) != "~":
			o.append(Hub.obj(c[0], c[1], c[2], c[3]))
	for ty in 3:
		for tx in 5:
			over.append(["bio/volcanic/ashfall", tx * 64, ty * 64, 0.8])
	_no_flip(o, ["basalt/", "sulfur", "obsidian", "vent", "crack/", "iron/", "coal/", "wheat/"])
	return {"id": "volcanic", "title": "Volcanic fields", "tag": "start planet",
		"grounds": {
			"b": ["volcanic_basalt", 2.0, 3.0, 2.0, BASALT[0]],
			"~": ["volcanic_lava", 0.0, 0.0, 0.0, CRUST[0]],
			"a": ["volcanic_ash", 3.0, 5.0, 4.0, ASH[0]],
			"s": ["volcanic_scorch", 4.0, 3.0, 3.0, SCORCH[0]],
			".": ["grass", 6.0, 6.0, 5.0, P.GRASS[0]],
			"M": ["volcanic_crag", 9.0, 4.0, 2.0, P.INK],
			"k": ["volcanic_blacksand", 2.5, 3.0, 2.0, VO_BLACKSAND[0]],
			"w": ["volcanic_spring", 1.0, 2.0, 2.0, VO_SPRING[0]],
		},
		"water": "~", "shallow": P.FIRE[2], "foam": P.FIRE[3],
		"mountain": "M", "cliff": "volcanic_cliff", "cliff_top": BASALT[4], "nomirror": ["volcanic_cliff"],
		"map": Hub.rows(m), "objects": o, "over": over}

# ==================================================================================================
# Variant ramps (shared machinery, as biomes_wet.gd). Per biome:
#   ramps(biome) -> {"fixed": [ramp or Color, ...],               colours that never vary
#                    "foliage": [v0, v1, ...], "ground": [...], "water": [...]}
#       vN = {"name": String, "<RAMP>": [Color, ...], ...}; every vN has v0's keys with ramps of the same
#       length (tone i of the base ramp -> tone i of the variant ramp). 3-4 variants per channel.
#   variant_count(biome, channel), variant_map(biome, {"foliage": i, "ground": i, "water": i}) -> rgb24 ->
#   Color, recolour(im, map) -> Image, palette(biome) -> rgb24 set of every colour the biome may draw,
#   owns(biome, name): sprite "bio/<biome>/...", swatch "ground/<biome>_..." or ground layer "<biome>_...".
# ==================================================================================================
const BIOMES := ["volcanic", "autumn", "blossom"]
const CHANNELS := ["foliage", "ground", "water"]

static func ramps(biome: String) -> Dictionary:
	match biome:
		"volcanic":
			return _volcanic_ramps()
		"autumn":
			return _autumn_ramps()
		"blossom":
			return _blossom_ramps()
	return {}

static func variant_count(biome: String, channel: String) -> int:
	return (ramps(biome).get(channel, []) as Array).size()

static func variant_name(biome: String, channel: String, v: int) -> String:
	var vs: Array = ramps(biome).get(channel, [])
	return String(vs[v].get("name", str(v))) if v >= 0 and v < vs.size() else "?"

## The rgb bytes Image.set_pixel actually stores for c (it truncates; Color.r8 rounds,
## so r8 misses colours like P.SHADOW whose channels are not whole bytes).
static func rgb24(c: Color) -> int:
	var im := Image.create(1, 1, false, Image.FORMAT_RGBA8)
	im.set_pixel(0, 0, Color(c.r, c.g, c.b, 1.0))
	var d := im.get_data()
	return (d[0] << 16) | (d[1] << 8) | d[2]

## rgb24 -> Color for one palette slot (channels left out or 0 keep the sample look).
static func variant_map(biome: String, pal: Dictionary) -> Dictionary:
	var out := {}
	var r := ramps(biome)
	for ch: String in CHANNELS:
		var vs: Array = r.get(ch, [])
		var v: int = pal.get(ch, 0)
		if v <= 0 or v >= vs.size():
			continue
		var base: Dictionary = vs[0]
		var alt: Dictionary = vs[v]
		for k: String in base:
			if k == "name" or not alt.has(k):
				continue
			var a: Array = base[k]
			var b: Array = alt[k]
			for i in mini(a.size(), b.size()):
				out[rgb24(a[i])] = b[i]
	return out

## A recoloured copy (alpha kept; colours not in the map kept).
static func recolour(im: Image, map: Dictionary) -> Image:
	var c := im.duplicate() as Image
	if map.is_empty():
		return c
	if c.get_format() != Image.FORMAT_RGBA8:
		c.convert(Image.FORMAT_RGBA8)
	var to := {}
	for k: int in map:
		to[k] = rgb24(map[k])
	var d := c.get_data()
	for i in range(0, d.size(), 4):
		if d[i + 3] == 0:
			continue
		var k := (d[i] << 16) | (d[i + 1] << 8) | d[i + 2]
		if to.has(k):
			var t: int = to[k]
			d[i] = (t >> 16) & 0xff
			d[i + 1] = (t >> 8) & 0xff
			d[i + 2] = t & 0xff
	return Image.create_from_data(c.get_width(), c.get_height(), false, Image.FORMAT_RGBA8, d)

## Every colour (rgb24 -> true) the biome's sprites and grounds may contain, at variant 0.
static func palette(biome: String) -> Dictionary:
	var all: Array = [P.INK, P.INK_SOFT, P.WHITE, P.SHADOW]
	var r := ramps(biome)
	for e in r.get("fixed", []):
		if e is Color:
			all.append(e)
		else:
			all.append_array(e)
	for ch: String in CHANNELS:
		var vs: Array = r.get(ch, [])
		if vs.is_empty():
			continue
		for k: String in vs[0]:
			if k != "name":
				all.append_array(vs[0][k])
	var out := {}
	for c: Color in all:
		out[rgb24(c)] = true
	return out

static func owns(biome: String, name: String) -> bool:
	return name.begins_with("bio/%s/" % biome) or name.begins_with("ground/%s_" % biome) or name.begins_with(biome + "_")

# ==================================================================================================
# BIOMES_CONTRACT.md section 8 art-recipe interface: grounds(b), variants(b), build_variant(s, seed, b,
# pal). Biome ids and kinds are Biomes' (sim/biomes/biomes.gd), literals here as in biomes_wet.gd
# (Biomes.VOLCANIC 8, AUTUMN 11, BLOSSOM 13; Biomes.Kind 0-7).
# ==================================================================================================
const IDS := {8: "volcanic", 11: "autumn", 13: "blossom"}
enum { K_OPEN, K_FOREST, K_ROCK, K_SHORE, K_WATER, K_HIGH, K_ICE, K_SPARE }

## Biomes.key(b) for the mild ids ("" for any other id).
static func key(b: int) -> String:
	return IDS.get(b, "")

## Biomes.Kind -> [ground layer, priority, spread, wobble, edge Color] (terrain_material look() row) for
## the kinds this biome restyles; a missing kind uses slot 0's look.
static func grounds(b: int) -> Dictionary:
	match key(b):
		"volcanic":
			return _volcanic_grounds()
		"autumn":
			return _autumn_grounds()
		"blossom":
			return _blossom_grounds()
	return {}

## {"foliage": n, "ground": n, "water": n}: curated ramps per channel (variant 0 = the sample look).
static func variants(b: int) -> Dictionary:
	var k := key(b)
	var out := {}
	for ch: String in CHANNELS:
		out[ch] = variant_count(k, ch) if k != "" else 0
	return out

## The 6-bit palette slot value (contract section 10: foliage bits 0-1, ground 2-3, water 4-5).
static func pal_dict(pal: int) -> Dictionary:
	return {"foliage": pal & 3, "ground": (pal >> 2) & 3, "water": (pal >> 4) & 3}

## Adds biome b's grounds, sprites and animations to s under their build() names, recoloured to palette
## slot value `pal` (pal 0 = build()'s pixels exactly; an index past a channel's count keeps variant 0).
static func build_variant(s, seed: int, b: int, pal: int) -> void:
	var k := key(b)
	if k == "":
		return
	var t = ArtSet.new()
	build(t, seed)
	var map := variant_map(k, pal_dict(pal))
	for i in t.ground_names.size():
		if owns(k, t.ground_names[i]):
			s.add_ground(t.ground_names[i], recolour(t.ground_images[i], map))
	for n: String in t.anims:
		if owns(k, n):
			var a: Dictionary = t.anims[n]
			var fr: Array = []
			for f: String in a["frames"]:
				fr.append(recolour(t.images[f], map))
			s.add_anim(n, fr, a["fps"], a["loop"], t.origins[a["frames"][0]])
	for n: String in t.images:
		if owns(k, n) and not n.contains("#") and not n.begins_with("ground/"):
			s.add(n, recolour(t.images[n], map), t.origins[n])

# --- Shared production helpers (lane lead) ---------------------------------------------------------

## Adds a {"img", "origin"} sprite, plus "<name>.shadow" when t has "sh": [rx, ry, dx, dy].
static func _add(s, name: String, t: Dictionary) -> void:
	s.add(name, t["img"], t["origin"])
	if t.has("sh"):
		var a: Array = t["sh"]
		var sh := Plants._shadow_sprite(a[0], a[1], a[2], a[3])
		s.add(name + ".shadow", sh["img"], sh["origin"])

## "3b2226 6a3a2c ..." -> [Color, ...] (variant ramps written compactly).
static func _hex(s: String) -> Array:
	var out: Array = []
	for h in s.split(" "):
		out.append(Color("#" + h))
	return out

# ==================================================================================================
# VOLCANIC PRODUCTION (sub-lane volcanic: edit only between this banner and "end of VOLCANIC", plus
# _volcanic() above; never the sample functions or _build_volcanic_sample, whose pixels are locked).
# Helpers and consts here start with _vo_ / VO_ so the three regions never collide.
# ==================================================================================================

const VO_BLACKSAND := [Color("#15131b"), Color("#211e29"), Color("#302b39"), Color("#463f4f"), Color("#8a8295")]
const VO_SPRING := [Color("#10262e"), Color("#163d45"), Color("#1f5a5c"), Color("#2f7f76"), Color("#6fb8a4")]
const VO_SHRUB := [Color("#2e3530"), Color("#46514a"), Color("#66726a"), Color("#8f9a8e"), Color("#c2c8b6")]
const VO_OHIA := [Color("#1e2e2a"), Color("#2c4436"), Color("#3f5e40"), Color("#5e7e4e"), Color("#8ea468")]
const VO_TORT := [Color("#2a2026"), Color("#46363a"), Color("#665250"), Color("#8c7468")]
const VO_SHELL := [Color("#231c14"), Color("#3b2f1f"), Color("#5a4728"), Color("#7d6535"), Color("#a68a4a")]
const VO_IRON := [Color("#4a1e1a"), Color("#7e3422"), Color("#b45a2e"), Color("#e08a48")]
const VO_COAL := [Color("#121116"), Color("#1e1d26"), Color("#2e2d3c"), Color("#4a4860"), Color("#8e8cac")]
## Ohia crown: wide and lumpy, wider than tall ([u, v, radius] x half width, as Plants._canopy).
const VO_OHIA_LAYOUT := [[0.0, -0.62, 0.34], [-0.48, -0.42, 0.36], [0.5, -0.38, 0.35], [-0.8, 0.12, 0.3],
	[0.82, 0.16, 0.29], [-0.3, 0.2, 0.4], [0.32, 0.26, 0.38]]
## Deposit stages, full -> worked out: [cx, ground y, rx, ry] per chunk (32x32, origin (16, 16)).
const VO_STAGES := [
	[[16.0, 24.0, 8.0, 7.5], [7.5, 26.0, 4.0, 3.5], [24.5, 26.0, 4.5, 4.0], [20.0, 28.0, 3.0, 2.5]],
	[[16.0, 24.0, 7.5, 6.5], [7.5, 26.0, 4.0, 3.5], [24.5, 26.0, 4.0, 3.5]],
	[[15.0, 25.0, 6.0, 5.0], [22.5, 27.0, 3.5, 3.0]],
	[[11.0, 27.0, 2.5, 2.0], [16.0, 26.0, 3.0, 2.5], [21.0, 27.5, 2.5, 2.0], [18.0, 29.0, 1.8, 1.5]],
]
const VO_SPROUT := ["H.L", ".M."]

## Production volcanic art added on top of the locked sample (seed offsets 300-399).
static func _build_volcanic(s, seed: int) -> void:
	s.add_ground("volcanic_blacksand", _vo_blacksand(seed + 300))
	s.add_ground("volcanic_spring", _vo_spring(seed + 301))
	for v in 2:
		var oh := _vo_ohia(v, seed + 302 + v)
		_add(s, "bio/volcanic/ohia/%d" % v, oh)
		var sh := _vo_shrub(v, seed + 304 + v)
		_add(s, "bio/volcanic/ash_shrub/%d" % v, sh)
	for st in 4:
		var w := _vo_wheat(st, seed + 306)
		s.add("bio/volcanic/wheat/%d" % st, w, Vector2i(16, w.get_height() - 1))
		s.add("bio/volcanic/iron/%d" % st, _vo_ore(st, seed + 310, false), Vector2i(16, 16))
		s.add("bio/volcanic/coal/%d" % st, _vo_ore(st, seed + 311, true), Vector2i(16, 16))
	# creatures: lava-field tortoise (grazer) and fire salamander (the sample's 4-frame crawl stays as is),
	# idle 5 fps and walk 10 fps, 6 frames each
	var tw: Array[Image] = []
	var ti: Array[Image] = []
	var sw: Array[Image] = []
	var si: Array[Image] = []
	for f in 6:
		tw.append(_vo_tortoise(f, true))
		ti.append(_vo_tortoise(f, false))
		sw.append(_vo_salamander(f, true))
		si.append(_vo_salamander(f, false))
	s.add_anim("bio/volcanic/tortoise/walk", tw, 10.0, true, Vector2i(22, 27))
	s.add_anim("bio/volcanic/tortoise/idle", ti, 5.0, true, Vector2i(22, 27))
	s.add_anim("bio/volcanic/salamander/walk", sw, 10.0, true, Vector2i(20, 24))
	s.add_anim("bio/volcanic/salamander/idle", si, 5.0, true, Vector2i(20, 24))
	for a in ["walk", "idle"]:
		_shadow(s, "bio/volcanic/tortoise/%s" % a, 14.0, 4.0, -1.0, 0.0)
		_shadow(s, "bio/volcanic/salamander/%s" % a, 13.0, 3.5, 1.0, 0.0)
	# ambient FX: ash drifting down with the odd ember rising, a seamless 64 px tile
	var ash: Array[Image] = []
	for f in 12:
		ash.append(_vo_ashfall(f, seed + 320))
	s.add_anim("bio/volcanic/ashfall", ash, 6.0, true, Vector2i(0, 0))

## Variant 0 of every channel is the sample's own colours, so pal 0 = the approved look.
## Lava stays fixed: P.FIRE and CRUST paint the lava ground, vents, cracks, fire-lilies, salamander
## spots, ohia blossoms and embers (and the glow rings around them); recolouring them would stop lava
## reading as lava. Charcoal, sulfur, obsidian, the animals' hides and the ores are fixed too: they are
## materials, not the land's mood.
static func _volcanic_ramps() -> Dictionary:
	return {
		"fixed": [P.FIRE, CRUST, CHAR, SULFUR, OBSIDIAN, SALAMANDER, P.WHEAT, VO_TORT, VO_SHELL, VO_IRON, VO_COAL],
		"foliage": [
			{"name": "ohia green", "LEAF": P.LEAF, "SHRUB": VO_SHRUB, "OHIA": VO_OHIA},
			{"name": "rust scrub", "LEAF": _hex("2a1c22 4a2a26 6e3e2a 985a34 c88a48"),
				"SHRUB": _hex("3a302c 574840 7a6656 a08a72 cab69a"),
				"OHIA": _hex("2c1e20 48302a 684634 8a6040 b48a58")},
			{"name": "silver frost", "LEAF": _hex("1c2a3a 28404e 3a5c66 5a8282 94b8a8"),
				"SHRUB": _hex("2c3238 444e56 66727a 909ca2 c6ced0"),
				"OHIA": _hex("1c2830 283c44 3a5656 587670 8aa896")},
			{"name": "sulfur green", "LEAF": _hex("26301a 3c4a1e 5a6a22 84902c bcc046"),
				"SHRUB": _hex("3a3a28 565638 78784a a2a062 cecc8a"),
				"OHIA": _hex("262c1a 3a4422 56622c 7a843a a8ae52")},
		],
		"ground": [
			{"name": "basalt black", "BASALT": BASALT, "ASH": ASH, "SCORCH": SCORCH, "BLACKSAND": VO_BLACKSAND},
			{"name": "red cinder", "BASALT": _hex("24141a 3a1f24 552c2e 74403a 9a5e4e"),
				"ASH": _hex("5a4440 7a5e56 9c7e70 bea08a dcc4a8"),
				"SCORCH": _hex("301a1a 4e2622 70382a 94523a"),
				"BLACKSAND": _hex("1e1216 2c1a1e 3e2428 583434 9a6a5e")},
			{"name": "pale tuff", "BASALT": _hex("2e2a2c 464040 625a56 847a70 aaa090"),
				"ASH": _hex("6e6a60 8e897c aea896 ccc6b0 e8e2cc"),
				"SCORCH": _hex("3a2c24 56402e 74583a 967448"),
				"BLACKSAND": _hex("262426 363234 4a4546 625c5a a8a090")},
			{"name": "olivine", "BASALT": _hex("141c1a 1e2e28 2e4436 445e46 667e58"),
				"ASH": _hex("3e4a40 5a6a58 7c8a72 a2aa90 c8ccae"),
				"SCORCH": _hex("1e2418 343a20 50542a 6e6e34"),
				"BLACKSAND": _hex("0f1612 18241c 26362a 3a4c3a 78a06a")},
		],
		"water": [
			{"name": "hot spring", "SPRING": VO_SPRING},
			{"name": "milky blue", "SPRING": _hex("1d3a52 2a5b7a 4a86a0 7fb4c4 c8e6e8")},
			{"name": "acid green", "SPRING": _hex("1c2a14 2c4418 4a6a1e 74962c b4cc5a")},
			{"name": "rust pool", "SPRING": _hex("2a1414 4a2218 74381e a2582a d89048")},
		],
	}

## Contract grounds(VOLCANIC): kind -> look row (see grounds()). Volcanic land is hotspot discs, so
## every kind but water can fall inside one; K_SPARE is the lava itself.
static func _volcanic_grounds() -> Dictionary:
	return {
		K_OPEN: ["volcanic_ash", 3.0, 5.0, 4.0, ASH[0]],
		K_FOREST: ["volcanic_scorch", 4.0, 3.0, 3.0, SCORCH[0]],
		K_ROCK: ["volcanic_basalt", 2.0, 3.0, 2.0, BASALT[0]],
		K_SHORE: ["volcanic_blacksand", 2.0, 3.0, 2.0, VO_BLACKSAND[0]],
		K_WATER: ["volcanic_spring", 0.0, 0.0, 0.0, VO_SPRING[0]],
		K_HIGH: ["volcanic_crag", 9.0, 4.0, 2.0, P.INK],
		K_SPARE: ["volcanic_lava", 0.0, 0.0, 0.0, CRUST[0]],
	}

## Black sand beach: volcanic grit in low ripples, glassy glints and the odd pale pumice pebble.
static func _vo_blacksand(seed: int) -> Image:
	var k := VO_BLACKSAND
	var im := Terrain._base(seed, [k[1], k[2], k[2], k[3]], [0.24, 0.52, 0.8], 9.0)
	Terrain._scatter(im, seed + 1, 8, 0.85, func(m: Image, x: int, y: int, h: int) -> void:
		var n := 4 + h % 3
		for i in n:
			var oy := -1 if i > 0 and i < n - 1 else 0
			Terrain._wput(m, x + i, y + oy, k[3])
			Terrain._wput(m, x + i, y + oy + 1, k[0]))
	Terrain._scatter(im, seed + 2, 5, 0.7, func(m: Image, x: int, y: int, h: int) -> void:
		Terrain._wput(m, x, y, k[4] if h % 3 == 0 else k[3]))
	Terrain._scatter(im, seed + 3, 13, 0.5, func(m: Image, x: int, y: int, h: int) -> void:
		Terrain._wput(m, x, y, ASH[3]); Terrain._wput(m, x + 1, y, ASH[2])
		Terrain._wput(m, x, y + 1, k[0]); Terrain._wput(m, x + 1, y + 1, k[0] if h % 2 else k[1]))
	return im

## Hot spring: deep teal water with a pale sheen, rising bubbles and sulfur scum.
static func _vo_spring(seed: int) -> Image:
	var w := VO_SPRING
	var im := Terrain._base(seed, [w[1], w[2], w[2], w[3]], [0.28, 0.56, 0.86], 14.0)
	Terrain._scatter(im, seed + 1, 9, 0.8, func(m: Image, x: int, y: int, h: int) -> void:
		var n := 3 + h % 4
		for i in n:
			Terrain._wput(m, x + i, y, w[4] if i == n - 1 else w[3])
			Terrain._wput(m, x + i + 1, y + 1, w[1]))
	Terrain._scatter(im, seed + 2, 11, 0.6, func(m: Image, x: int, y: int, _h: int) -> void:
		Terrain._wput(m, x, y, w[4]); Terrain._wput(m, x + 1, y, w[3])
		Terrain._wput(m, x, y + 1, w[3]); Terrain._wput(m, x + 1, y + 1, w[1]))
	Terrain._scatter(im, seed + 3, 16, 0.35, func(m: Image, x: int, y: int, h: int) -> void:
		Terrain._wput(m, x, y, SULFUR[2])
		if h % 2 == 0:
			Terrain._wput(m, x + 1, y, SULFUR[1]))
	return im

## Plants._trunk paints P.BARK; volcanic wood is charcoal-dark (CHAR, same four tones).
static func _vo_rebark(c: Image) -> void:
	for y in c.get_height():
		for x in c.get_width():
			var p := c.get_pixel(x, y)
			if p.a < 0.5:
				continue
			for i in 4:
				if p.is_equal_approx(P.BARK[i]):
					c.set_pixel(x, y, CHAR[i])
					break

## Ohia lehua, the first tree to root in new lava: a gnarled charcoal trunk under a wide, lumpy
## grey-green crown dotted with red pom-pom blossoms.
static func _vo_ohia(v: int, sd: int) -> Dictionary:
	var c := Px.img(100, 110)
	var r := Px.rng(sd, v)
	var hw := 25.0 + r.randf_range(-1.0, 1.5) - v * 2.5
	var hh := hw * 0.72
	var cx := 50.0
	var cy := 10.0 + hh
	var gy := int(cy + hh + 18.0)
	var lean := r.randf_range(-3.0, 3.0)
	Plants._trunk(c, cx, int(cy), gy, 6.0, 11.0, lean, sd, int(cy + hh * 0.8) + 3)
	_vo_rebark(c)
	# two gnarled limbs forking out of the trunk into the crown (seen through its gaps)
	for sg: int in [-1, 1]:
		var bx := int(cx + lean * 0.3)
		var by := int(cy + hh * 0.85)
		var ex := bx + sg * int(hw * (0.5 if v == 0 else 0.4))
		var ey := int(cy + hh * 0.15)
		var kx := (bx + ex) / 2 - sg * 2
		var ky := (by + ey) / 2
		Px.line(c, bx, by, kx, ky, CHAR[1], 2)
		Px.line(c, kx, ky, ex, ey, CHAR[1], 2)
		Px.line(c, bx - 1, by, kx - 1, ky, CHAR[2])
		Px.line(c, kx - 1, ky, ex - 1, ey, CHAR[2])
	var hi := [VO_OHIA[2], VO_OHIA[3], VO_OHIA[4], VO_OHIA[4]]
	var clumps: Array = Plants._canopy(c, VO_OHIA_LAYOUT, cx + lean, cy, hw, hh, VO_OHIA, r, sd, 1.1, -1.1, v == 1, hi)
	for i in clumps.size():
		var k: Array = clumps[i]
		var kv: float = k[3]
		if kv > 0.3:
			continue
		var kr: float = k[2]
		for j in 1 + Px.hash3(sd, i, 21) % 2:
			var a := -2.8 + Px.rand01(sd, i, j + 30) * 2.4
			var d := kr * (0.42 + 0.3 * Px.rand01(sd, j, i + 30))
			_vo_pompom(c, roundi(float(k[0]) + cos(a) * d), roundi(float(k[1]) + sin(a) * d))
	var t := Plants._finish(c, Vector2i(int(cx), gy), SWAY)
	t["sh"] = [hw * 0.75, hw * 0.28, hw * 0.25, 1.0]
	return t

## One lehua blossom: a red plus, lit top-left, shaded bottom-right (painted inside the crown only).
static func _vo_pompom(c: Image, x: int, y: int) -> void:
	Px.tint(c, x, y - 1, P.FIRE[2])
	Px.tint(c, x - 1, y, P.FIRE[1]); Px.tint(c, x, y, P.FIRE[1]); Px.tint(c, x + 1, y, SALAMANDER[2])
	Px.tint(c, x, y + 1, SALAMANDER[1])

## Ash-grey scrub: a low dusty shrub, dead charcoal twigs poking through, ash settled on its top.
static func _vo_shrub(v: int, sd: int) -> Dictionary:
	var c := Px.img(48, 40)
	var cx := 24.0
	var gy := 30
	var ramp := VO_SHRUB
	var parts: Array = [[-6.0, -10.0, 6.5, 0.35], [6.0, -11.0, 6.5, 0.3], [0.0, -14.0, 6.5, 0.55],
		[-8.0, -5.0, 5.5, -0.25], [8.5, -5.0, 5.5, -0.45], [0.5, -6.0, 7.5, -0.15]]
	if v == 1:
		parts = [[-9.0, -8.0, 6.0, 0.3], [2.0, -11.0, 6.5, 0.45], [10.0, -6.0, 5.0, -0.2],
			[-4.0, -4.5, 6.5, -0.2], [5.0, -4.0, 6.0, -0.4]]
	for i in parts.size():
		var p: Array = parts[i]
		var px: float = cx + p[0]
		var py: float = gy + p[1]
		var pr: float = p[2]
		var pb: float = p[3]
		Plants._clump(c, px, py, pr + 1.0, pr * 0.85 + 1.0, ramp, 0.0, sd + i, ramp[1], true, 4.0)
		Plants._clump(c, px, py, pr, pr * 0.85, ramp, pb, sd + i, CLEAR, false, 4.0)
		if pb > 0.0:
			var mx := px + cos(-2.3) * pr * 0.4
			var my := py + sin(-2.3) * pr * 0.4
			Plants._clump(c, mx + 1.0, my + 1.0, 2.8, 2.4, ramp, 0.0, sd, ramp[2], true, 4.0)
			Plants._clump(c, mx, my, 2.8, 2.4, ramp, pb + 1.2, sd + i + 9, CLEAR, false, 4.0, 0.0)
	# dead twigs poking out of the top
	for i in 3:
		var tx := int(cx) - 7 + i * 6 + Px.hash3(sd, i, 3) % 3
		var ty := gy - 14 - Px.hash3(sd, i, 4) % 4
		var lx := -1 if i == 0 else (1 if i == 2 else 0)
		Px.line(c, tx, ty, tx + lx * 3, ty - 6, CHAR[2])
		Px.put(c, tx + lx * 3, ty - 7, CHAR[3])
	_dust(c, sd, gy - 4)
	var t := Plants._finish(c, Vector2i(int(cx), gy), 0)
	t["sh"] = [12.0, 4.0, 3.0, 0.0]
	return t

## Ash-field wheat, 4 stages (sown, young, green ears, ripe): 4 rows x 5 plants on an 8 px pitch, odd
## rows offset 4, 32 px wide, origin (16, h - 1); the edge plants are halves so plots join up.
static func _vo_wheat(st: int, sd: int) -> Image:
	var h: int = [30, 34, 36, 38][st]
	var im := Px.img(32, h)
	var pal := {"H": P.LEAF[4], "L": P.LEAF[3], "M": P.LEAF[2], "S": P.LEAF[2]}
	for row in 4:
		var by := h - 25 + row * 8
		var off := 4 if row % 2 == 1 else 0
		for k in 5:
			var bx := off + k * 8 - 4
			var hs := Px.hash3(sd, row, k % 4)
			if st <= 1:
				# a hoed mound of dark soil under each plant
				for x in range(bx - 2, bx + 3):
					Px.put(im, x, by, SCORCH[3] if x == bx - 1 else SCORCH[1])
			if st == 0:
				Plants._stamp(im, bx - 1, by - 2, VO_SPROUT, pal)
			elif st == 1:
				var rows: Array = Plants.SPROUT_L if hs % 3 != 0 else Plants.SPROUT_S
				var sw: int = (rows[0] as String).length()
				Plants._stamp(im, bx - sw / 2, by - rows.size(), rows, pal)
			else:
				_vo_sheaf(im, bx, by, hs, st == 3)
	if st >= 2:
		# the gaps between bunches take the shaded stalk tone, so only the field's rim gets the outline
		var gap: Color = P.WHEAT[0] if st == 3 else P.LEAF[1]
		for x in 32:
			var seen := false
			for y in h - 1:
				if im.get_pixel(x, y).a > 0.5:
					seen = true
				elif seen:
					im.set_pixel(x, y, gap)
	Plants._outline(im)
	return im

## One wheat bunch in an 8 px cell: three 2 px ears over a bundled stalk. Green (stage 2): upright green
## ears just turning gold at the tips. Ripe (stage 3): heavy gold ears nodding right, each with an awn.
static func _vo_sheaf(im: Image, x: int, by: int, hs: int, ripe: bool) -> void:
	var lit: Color = P.WHEAT[3] if ripe else P.LEAF[4]
	var mid: Color = P.WHEAT[2] if ripe else P.LEAF[3]
	var dk: Color = P.WHEAT[1] if ripe else P.LEAF[2]
	var tops := [by - 10 - (hs & 1), by - 12, by - 10 - ((hs >> 1) & 1)]
	for e in 3:
		var ex: int = x + e * 3
		var et: int = tops[e] + (0 if ripe else 1)
		for r in 5:
			var nod := 1 if ripe and r < 2 else 0
			Px.put(im, ex + nod, et + r, lit if r < 4 else mid)
			Px.put(im, ex + 1 + nod, et + r, mid if r < 3 else dk)
		if ripe:
			Px.put(im, ex + 2, et - 1, P.WHEAT[3])
		else:
			Px.put(im, ex, et - 1, P.WHEAT[2])
	var s1: Color = P.WHEAT[2] if ripe else P.LEAF[3]
	var s0: Color = P.WHEAT[1] if ripe else P.LEAF[2]
	var foot: Color = P.WHEAT[0] if ripe else P.LEAF[1]
	for y in range(by - 6, by + 1):
		for cc in range(1, 7):
			var col: Color = s1 if (cc == 1 or cc == 3) else s0
			if y == by or cc == 6:
				col = foot
			Px.put(im, x + cc, y, col)

## Ore deposit, 4 stages (full -> worked out), 32x32, origin (16, 16). Iron: basalt chunks studded with
## rusty nodules. Coal: near-black chunks with glassy sparkles on their lit facets.
static func _vo_ore(st: int, sd: int, coal: bool) -> Image:
	var c := Px.img(32, 32)
	var ramp: Array = [VO_COAL[0], VO_COAL[0], VO_COAL[1], VO_COAL[2], VO_COAL[3]] if coal else BASALT
	var chunks: Array = (VO_STAGES[st] as Array).duplicate()
	chunks.sort_custom(func(a: Array, b: Array) -> bool: return a[1] < b[1])
	for k in chunks.size():
		var ch: Array = chunks[k]
		var cx: float = ch[0]
		var gy: float = ch[1]
		var rx: float = ch[2]
		var ry: float = ch[3]
		var L := Px.img(32, 32)
		_rock(L, cx, gy, rx, ry, sd + k * 7, ramp)
		var cy := gy - ry * 0.8
		if coal:
			# glassy sparkles on the lit facets (no seam: a dark slot beside a glint reads as an eye)
			for y in 32:
				for x in 32:
					if L.get_pixel(x, y).is_equal_approx(VO_COAL[3]) and Px.rand01(x, y, sd + k) < 0.16:
						L.set_pixel(x, y, VO_COAL[4])
		else:
			for i in int(rx * ry * 0.3) + 1:
				var nx := roundi(cx + (Px.rand01(k, i, sd + 3) - 0.6) * rx * 1.4)
				var ny := roundi(cy + (Px.rand01(k, i, sd + 4) - 0.55) * ry * 1.4)
				var tone := 1 + Px.hash3(k, i, sd + 5) % 3
				Px.tint(L, nx, ny, VO_IRON[tone])
				Px.tint(L, nx + 1, ny, VO_IRON[tone - 1])
				Px.tint(L, nx, ny + 1, VO_IRON[0])
		Chars._layer_on(c, L, ramp[0])
	Chars._ink(c)
	return c

## Lava-field tortoise, 44x30, facing right, feet on y 27: a high olive-ochre dome of raised scutes (lit
## centres, dark seams with lit lips, rims arched over neck and tail, ash dust on top) on elephantine
## grey-brown legs. Walk: diagonal leg pairs with a slow bob. Idle: grazes (head dips, chews a green sprig, blinks).
static func _vo_tortoise(f: int, walk: bool) -> Image:
	var im := Px.img(44, 30)
	var T := VO_TORT
	var gy := 27
	var bob: int = [0, -1, 0, 0, -1, 0][f] if walk else 0
	var adx: int = [2, 1, -1, -2, -1, 1][f] if walk else 0
	var alift: int = [0, 0, 0, 0, 1, 1][f] if walk else 0
	var bdx: int = [-2, -1, 1, 2, 1, -1][f] if walk else 0
	var blift: int = [0, 1, 1, 0, 0, 0][f] if walk else 0
	var hdip: int = [0, 0, -1, 0, 0, -1][f] if walk else [0, 1, 2, 2, 1, 0][f]
	var top := gy - 9 + bob
	# legs [x, near, pair a]: pair a = near front + far back, pair b = far front + near back
	var legs := [[13, false, true], [27, false, false], [9, true, false], [29, true, true]]
	var L := Px.img(44, 30)
	for near in [false, true]:
		L = Px.img(44, 30)
		for lg: Array in legs:
			if lg[1] != near:
				continue
			var lx: int = int(lg[0]) + (adx if lg[2] else bdx)
			var lift: int = alift if lg[2] else blift
			var h := gy - lift - top
			if near:
				Px.rect(L, lx, top, 6, h, T[1])
				Px.rect(L, lx, top, 1, h - 1, T[2])
				Px.rect(L, lx + 5, top, 1, h, T[0])
				Px.rect(L, lx - 1, gy - lift, 8, 1, T[1])
				Px.put(L, lx, gy - lift, T[3])
				Px.put(L, lx + 3, gy - lift, T[3])
				Px.put(L, lx + 6, gy - lift, T[2])
				Px.put(L, lx + 3, gy - 4 - lift, T[0])
				Px.put(L, lx + 2, gy - 2 - lift, T[0])
			else:
				Px.rect(L, lx, top, 4, h, T[0])
				Px.rect(L, lx, top + 1, 1, h - 2, T[1])
				Px.rect(L, lx - 1, gy - lift, 6, 1, T[0])
				Px.put(L, lx + 3, gy - lift, T[1])
		if not near:
			# stubby tail behind the shell
			Px.rect(L, 5, gy - 8 + bob, 3, 2, T[1])
			Px.put(L, 4, gy - 7 + bob, T[0])
		Chars._layer_on(im, L)
	# neck + head, shaded as one form; tucked under the shell's front rim
	L = Px.img(44, 30)
	var hy := gy - 11 + bob + hdip
	Px.poly(L, PackedVector2Array([Vector2(29, gy - 12 + bob), Vector2(35, hy - 2), Vector2(36, hy + 3),
		Vector2(30, gy - 5 + bob)]), T[1])
	Px.ellipse(L, 37.5, hy + 0.5, 4.2, 3.2, T[1])
	Chars._shade_blob(L, 35.5, hy - 1.0, 9.0, 6.0, T, 0, 3, 0.3)
	Px.tint(L, 32, gy - 9 + bob + hdip / 2, T[0])
	Px.tint(L, 33, gy - 8 + bob + hdip / 2, T[0])
	Px.tint(L, 31, gy - 7 + bob, T[0])
	var chew := not walk and (f == 2 or f == 3)
	for x in range(38, 42):
		Px.tint(L, x, hy + 2 + (1 if chew and f == 3 and x > 39 else 0), T[0])
	if not walk and f == 4:
		Px.tint(L, 38, hy - 1, T[0]); Px.tint(L, 39, hy - 1, T[0])
	else:
		Px.tint(L, 38, hy - 1, P.INK); Px.tint(L, 39, hy - 1, P.INK); Px.tint(L, 39, hy - 2, T[3])
	if chew:
		Px.put(L, 42, hy + 2, P.LEAF[3]); Px.put(L, 43, hy + 3, P.LEAF[2]); Px.put(L, 42, hy + 3, P.LEAF[2])
	Chars._layer_on(im, L)
	# the dome shell: raised scutes (Voronoi plates: lit centres, dark seams, lit lips) lit from the top-left,
	# the front and back rims arched up over the neck and tail, a notched marginal band, ash dust on top
	L = Px.img(44, 30)
	var S := VO_SHELL
	var scx := 20.0
	var scy := gy - 9.5 + bob
	var rim := gy - 5 + bob
	Px.ellipse(L, scx, scy, 13.5, 10.5, S[2])
	var edge := PackedInt32Array()
	edge.resize(44)
	for x in 44:
		var ex := rim - int(maxf(0.0, x - (scx + 6.0)) * 0.5) - int(maxf(0.0, (scx - 8.0) - x) * 0.35)
		edge[x] = ex
		for y in range(maxi(ex + 1, 0), 30):
			L.set_pixel(x, y, CLEAR)
	var plates := [[-6.5, -6.5], [0.5, -8.0], [7.5, -6.0], [-10.5, -1.0], [-3.5, -1.5], [3.5, -1.5], [10.0, -1.5]]
	for y in 30:
		for x in 44:
			if L.get_pixel(x, y).a < 0.5 or y > edge[x] - 3:
				continue
			var d1 := 99.0
			var d2 := 99.0
			for pl: Array in plates:
				var d := Vector2(x + 0.5 - scx - float(pl[0]), (y + 0.5 - scy - float(pl[1])) * 1.3).length()
				if d < d1:
					d2 = d1
					d1 = d
				elif d < d2:
					d2 = d
			var g := Vector2((x + 0.5 - scx + 4.0) / 13.0, (y + 0.5 - scy + 7.0) / 11.0).length()
			var t := 3 if d1 < 2.3 else 2
			if g > 1.0:
				t -= 1
			if d1 < 1.0 and g < 0.75:
				t = 4
			if d2 - d1 < 1.1:
				t = 0
			L.set_pixel(x, y, S[t])
	for x in 44:
		for k in 3:
			var y: int = edge[x] - k
			if y < 0 or L.get_pixel(x, y).a < 0.5:
				continue
			var c: Color = S[0] if k == 2 or x % 4 == 1 else (S[1] if k == 0 else S[2])
			L.set_pixel(x, y, c)
	_vo_lips(L, S)
	_dust(L, 7, rim - 6)
	Chars._layer_on(im, L)
	Chars._ink(im)
	return im

## Lit lips: a pixel just below or right of a seam (ramp[0]) steps one tone brighter.
static func _vo_lips(L: Image, ramp: Array) -> void:
	var src := L.duplicate() as Image
	for y in range(1, L.get_height()):
		for x in range(1, L.get_width()):
			var p := src.get_pixel(x, y)
			if p.a < 0.5 or p.is_equal_approx(ramp[0]):
				continue
			if not (src.get_pixel(x, y - 1).is_equal_approx(ramp[0]) or src.get_pixel(x - 1, y).is_equal_approx(ramp[0])):
				continue
			for i in range(1, ramp.size() - 1):
				if p.is_equal_approx(ramp[i]):
					L.set_pixel(x, y, ramp[i + 1])
					break

## Fire salamander walk / idle: the sample's drawing (_salamander), moved. Walk: diagonal leg pairs,
## swishing tail, a small bob. Idle: tail curls, a forked tongue flicks, a blink.
static func _vo_salamander(f: int, walk: bool) -> Image:
	var im := Px.img(40, 28)
	var R := SALAMANDER
	var gy := 24
	var tw: int = [0, 1, 2, 1, 0, -1][f] if walk else [0, 1, 2, 2, 1, 0][f]
	var bob: int = [0, 0, -1, 0, 0, -1][f] if walk else 0
	var adx: int = [2, 1, -1, -2, -1, 1][f] if walk else 0
	var alift: int = [0, 0, 0, 0, 1, 1][f] if walk else 0
	var bdx: int = [-2, -1, 1, 2, 1, -1][f] if walk else 0
	var blift: int = [0, 1, 1, 0, 0, 0][f] if walk else 0
	var by := gy + bob
	# far legs: back (pair a), front (pair b)
	var L := Px.img(40, 28)
	for lg in [[14, true], [27, false]]:
		var lx: int = int(lg[0]) + (adx if lg[1] else bdx)
		var lift: int = alift if lg[1] else blift
		Px.rect(L, lx, by - 5, 2, 4 - lift - bob, R[0])
		Px.rect(L, lx - 1, gy - 1 - lift, 4, 1, R[0])
	Chars._layer_on(im, L)
	L = Px.img(40, 28)
	Px.poly(L, PackedVector2Array([Vector2(14, by - 10), Vector2(8, by - 9), Vector2(4, by - 12 - tw), Vector2(2, by - 14 - tw),
		Vector2(2, by - 11 - tw), Vector2(5, by - 6), Vector2(14, by - 4)]), R[1])
	Px.line(L, 13, by - 9, 7, by - 8, R[2])
	Chars._layer_on(im, L)
	L = Px.img(40, 28)
	Px.ellipse(L, 21.0, by - 7.0, 9.5, 4.2, R[2])
	Px.ellipse(L, 31.0, by - 8.5, 5.2, 3.8, R[2])
	Chars._shade_blob(L, 23.0, by - 10.0, 14.0, 7.0, R, 0, 3, 0.3)
	for s in [[15, by - 10], [20, by - 11], [25, by - 10]]:
		Px.tint(L, s[0], s[1], P.FIRE[3]); Px.tint(L, s[0] + 1, s[1], P.FIRE[3]); Px.tint(L, s[0] + 1, s[1] + 1, P.FIRE[2])
	if not walk and f == 5:
		Px.tint(L, 32, by - 11, R[2]); Px.tint(L, 33, by - 11, R[2])
		Px.tint(L, 32, by - 10, P.INK); Px.tint(L, 33, by - 10, P.INK)
	else:
		Px.tint(L, 32, by - 10, P.INK); Px.tint(L, 33, by - 10, P.INK); Px.tint(L, 32, by - 11, P.WHITE)
		Px.tint(L, 33, by - 11, P.INK)
	for x in range(31, 36):
		Px.tint(L, x, by - 7, R[0])
	Chars._layer_on(im, L)
	# near legs: back (pair b), front (pair a)
	L = Px.img(40, 28)
	for lg in [[16, false], [29, true]]:
		var lx: int = int(lg[0]) + (adx if lg[1] else bdx)
		var lift: int = alift if lg[1] else blift
		Px.rect(L, lx, by - 5, 3, 4 - lift - bob, R[1])
		Px.rect(L, lx, by - 5, 1, 3 - lift - bob, R[2])
		Px.rect(L, lx - 1, gy - 1 - lift, 5, 1, R[1])
	Chars._layer_on(im, L)
	Chars._ink(im)
	if not walk and f == 3:
		Px.put(im, 37, by - 7, P.FIRE[1]); Px.put(im, 38, by - 7, P.FIRE[1])
		Px.put(im, 39, by - 8, P.FIRE[2]); Px.put(im, 39, by - 6, P.FIRE[2])
	return im

## Ashfall, 64x64 seamless tile: pale ash flakes drifting down and swaying (one full tile per loop),
## and a single ember rising against them.
static func _vo_ashfall(f: int, sd: int) -> Image:
	var im := Px.img(64, 64)
	var u := float(f) / 12.0
	for i in 16:
		var x0 := Px.hash3(i, 0, sd) % 64
		var y0 := Px.hash3(i, 1, sd) % 64
		var ph := Px.rand01(i, 2, sd)
		var x := x0 + roundi(2.5 * sin(TAU * (u * 2.0 + ph)))
		var y := y0 + roundi(u * 64.0)
		im.set_pixel(posmod(x, 64), posmod(y, 64), ASH[4] if i % 2 == 0 else ASH[3])
		if i % 4 == 0:
			im.set_pixel(posmod(x + 1, 64), posmod(y, 64), ASH[3])
			im.set_pixel(posmod(x, 64), posmod(y + 1, 64), ASH[2])
	var ex := Px.hash3(7, 3, sd) % 64 + roundi(3.0 * sin(TAU * (u + 0.3)))
	var ey := Px.hash3(7, 4, sd) % 64 - roundi(u * 64.0)
	im.set_pixel(posmod(ex, 64), posmod(ey, 64), P.FIRE[3])
	im.set_pixel(posmod(ex, 64), posmod(ey + 1, 64), P.FIRE[2])
	im.set_pixel(posmod(ex, 64), posmod(ey + 2, 64), P.FIRE[1])
	return im

# ---------------------------------------------------------------------------------- end of VOLCANIC


# ==================================================================================================
# AUTUMN PRODUCTION (sub-lane autumn: edit only between this banner and "end of AUTUMN").
# Helpers and consts here start with _au_ / AU_ so the three regions never collide.
# ==================================================================================================

## Autumn foliage (variant channel "foliage", 6 tones dark -> lit; canopies use [0..4] + highlight [2..5]).
const AU_OAK := [Color("#3d1f2c"), Color("#74332f"), Color("#b0542f"), Color("#dc8636"), Color("#f5c25a"), Color("#fde7a0")]
const AU_MAPLE := [Color("#381a30"), Color("#6c1f38"), Color("#a82c34"), Color("#d84a36"), Color("#f27a48"), Color("#fdb874")]
const AU_BIRCH := [Color("#383040"), Color("#6a5a36"), Color("#a6882e"), Color("#d6b43c"), Color("#f2dc6e"), Color("#fdf4b8")]
const AU_FIR := [Color("#16242e"), Color("#1f3b3a"), Color("#2d5a45"), Color("#4a7d4f"), Color("#7ea566"), Color("#bcd486")]
## Autumn grounds (variant channel "ground", 5 tones).
const AU_GRASS := [Color("#1e2e2c"), Color("#34502f"), Color("#557838"), Color("#7c9a42"), Color("#b0c262")]
const AU_LITTER := [Color("#2e1a22"), Color("#55282a"), Color("#86402e"), Color("#b4643a"), Color("#dc9a50")]
const AU_ROCK := [Color("#262a3a"), Color("#3e4556"), Color("#5c6574"), Color("#828b94"), Color("#b2b8b8")]
const AU_SHORE := [Color("#3a3036"), Color("#5e5050"), Color("#857464"), Color("#ab9a80"), Color("#d2c4a4")]
const AU_HEATH := [Color("#2c2430"), Color("#4a3a34"), Color("#6e5a3c"), Color("#96804a"), Color("#c2ac64")]
## Autumn water (variant channel "water"): slate brook.
const AU_WATER := [Color("#1c2338"), Color("#2a3c5c"), Color("#3a5878"), Color("#56789a"), Color("#88a8c0")]
## Fixed ramps (never recoloured).
const AU_BIRCH_BARK := [Color("#4a4250"), Color("#8a8494"), Color("#c4bec4"), Color("#ece6dc")]
const AU_PUMPKIN := [Color("#4a1e22"), Color("#8a3422"), Color("#c85a1e"), Color("#ec8a26"), Color("#fcc04a")]
const AU_VINE := [Color("#1e3328"), Color("#2e5232"), Color("#4a7a3a"), Color("#7aa84a")]
const AU_DEER := [Color("#2e1e26"), Color("#5a3628"), Color("#8a5a36"), Color("#b88450"), Color("#dcb57c")]
const AU_ANTLER := [Color("#6a5a4c"), Color("#a89478"), Color("#dccab0")]
const AU_LYNX := [Color("#2a2430"), Color("#4e4040"), Color("#7a6650"), Color("#a48c68"), Color("#cdb890")]
const AU_COAL := [Color("#121018"), Color("#1f1c28"), Color("#343044"), Color("#5c5874")]
const AU_IRON := [Color("#4a2420"), Color("#7e3a26"), Color("#b05e30"), Color("#d88a4a")]
const AU_CAP := [Color("#5a1a2a"), Color("#9a2a30"), Color("#d04a3a"), Color("#f08060")]
const AU_STEM := [Color("#8a7a78"), Color("#c8bcae"), Color("#ece2d0")]
const AU_NUT := [Color("#4a2e24"), Color("#7a4e30"), Color("#b07c48")]
const AU_HEART := [Color("#7a4a34"), Color("#a8744a"), Color("#d0a46a"), Color("#ecd09a")]

## Autumn woods (seed offsets 400-599).
static func _build_autumn(s, seed: int) -> void:
	s.add_ground("autumn_meadow", _au_meadow(seed + 401))
	s.add_ground("autumn_litter", _au_litter(seed + 402))
	s.add_ground("autumn_rock", _au_rock(seed + 403))
	s.add_ground("autumn_shore", _au_shore(seed + 404))
	s.add_ground("autumn_water", _au_water(seed + 405))
	s.add_ground("autumn_high", _au_high(seed + 406))
	# trees (two of each: v1 mirrored / taller)
	var r := RandomNumberGenerator.new()
	for v in 2:
		r.seed = seed + 410 + v
		_add(s, "bio/autumn/oak/%d" % v, _au_oak(r, v, seed + 410 + v))
		r.seed = seed + 412 + v
		_add(s, "bio/autumn/maple/%d" % v, _au_maple(r, v, seed + 412 + v))
		r.seed = seed + 414 + v
		_add(s, "bio/autumn/birch/%d" % v, _au_birch(r, v, seed + 414 + v))
		r.seed = seed + 416 + v
		_add(s, "bio/autumn/fir/%d" % v, _au_fir(r, v, seed + 416 + v))
	# small sprites
	_add(s, "bio/autumn/mushroom", _au_mushroom(seed + 420))
	_add(s, "bio/autumn/hazel", _au_hazel(seed + 421))
	_add(s, "bio/autumn/log", _au_log(seed + 422))
	_add(s, "bio/autumn/stump", _au_stump(seed + 423))
	for v in 2:
		_add(s, "bio/autumn/rock/%d" % v, _au_boulder(v, seed + 424 + v))
		_shadow(s, "bio/autumn/rock/%d" % v, 10.0 + v * 3.0, 4.0, 3.0, 0.0)
		var tr: Array = [AU_HEATH[4], AU_HEATH[3], AU_HEATH[2], AU_HEATH[1]] if v == 0 else [AU_GRASS[4], AU_GRASS[3], AU_GRASS[2], AU_GRASS[1]]
		var tf := _tuft(v, tr)
		s.add("bio/autumn/tuft/%d" % v, tf["img"], tf["origin"])
	# crop and deposits (4 stages each)
	for st in 4:
		_add(s, "bio/autumn/pumpkin/%d" % st, _au_crop(st, seed + 430))
		s.add("bio/autumn/coal/%d" % st, _au_deposit(st, seed + 440, AU_COAL, true), Vector2i(16, 16))
		s.add("bio/autumn/iron/%d" % st, _au_deposit(st, seed + 450, AU_IRON), Vector2i(16, 16))
	# creatures: red deer (grazer) and lynx (predator), idle 5 fps and walk 10 fps, 6 frames each
	var dw: Array[Image] = []
	var di: Array[Image] = []
	var lw: Array[Image] = []
	var li: Array[Image] = []
	for f in 6:
		dw.append(_au_deer(f, true))
		di.append(_au_deer(f, false))
		lw.append(_au_lynx(f, true))
		li.append(_au_lynx(f, false))
	s.add_anim("bio/autumn/deer/walk", dw, 10.0, true, Vector2i(24, 37))
	s.add_anim("bio/autumn/deer/idle", di, 5.0, true, Vector2i(24, 37))
	s.add_anim("bio/autumn/lynx/walk", lw, 10.0, true, Vector2i(22, 27))
	s.add_anim("bio/autumn/lynx/idle", li, 5.0, true, Vector2i(22, 27))
	var dsh := Plants._shadow_sprite(12.0, 3.0, 0.0, 0.0)
	var lsh := Plants._shadow_sprite(11.0, 3.0, -1.0, 0.0)
	for a in ["walk", "idle"]:
		s.add("bio/autumn/deer/%s.shadow" % a, dsh["img"], dsh["origin"])
		s.add("bio/autumn/lynx/%s.shadow" % a, lsh["img"], lsh["origin"])
	# ambient FX: falling leaves over everything
	var fall: Array[Image] = []
	for f in 12:
		fall.append(_au_fall(f, seed + 460))
	s.add_anim("bio/autumn/leaves", fall, 8.0, true, Vector2i(0, 0))

# --- autumn grounds (64x64, tileable: every write wraps) ------------------------------------------

## One fallen leaf (wrapped): a pointed paddle split by its midrib, the half facing the top-left light lit,
## a 1 px drop shadow `sh` under it. Tones 1..4 of `ramp`; `dk` drops every tone a step (older leaves).
static func _au_leaf(m: Image, x: int, y: int, h: int, ramp: Array, dk: int, sh: Color) -> void:
	var ang := float(h % 628) / 100.0
	var ln := 5.0 + float((h >> 4) % 3)
	var hw := 2.0 + float((h >> 8) % 2) * 0.5
	var ax := cos(ang)
	var ay := sin(ang)
	var r := int(ln * 0.5) + 2
	for k in 2:
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				var u := (dx * ax + dy * ay) / (ln * 0.5)
				var v := -dx * ay + dy * ax
				if absf(u) > 1.0:
					continue
				var wd := hw * sqrt(1.0 - u * u) * (1.0 - 0.35 * maxf(u, 0.0))
				if absf(v) > wd:
					continue
				if k == 0:
					Terrain._wput(m, x + dx + 1, y + dy + 1, sh)
					continue
				var i := 2
				if absf(v) < 0.5:
					i = 1
				elif v * (ay - ax) > 0.0:
					i = 4 if absf(v) > wd - 1.0 else 3
				elif absf(v) > wd - 1.0:
					i = 1
				Terrain._wput(m, x + dx, y + dy, ramp[clampi(i - dk, 0, ramp.size() - 1)])

## Fallen leaves on a jittered grid; each picks a ramp from `ramps`, every `old`-th one a tone darker.
## `edge` > 0 keeps every leaf that far from the tile's borders (see _au_edge).
static func _au_leaves(im: Image, sd: int, step: int, chance: float, ramps: Array, old: int, sh: Color,
		edge := 0) -> void:
	for gy in range(0, N, step):
		for gx in range(0, N, step):
			if Px.rand01(gx, gy, sd) > chance:
				continue
			var h := Px.hash3(gx, gy, sd + 3)
			var x := gx + Px.hash3(gx, gy, sd + 1) % step
			var y := gy + Px.hash3(gx, gy, sd + 2) % step
			if _au_edge(x, y) < edge:
				continue
			var ramp: Array = ramps[(h >> 12) % ramps.size()]
			_au_leaf(im, x, y, h, ramp, 1 if (old > 0 and h % old == 0) else 0, sh)

## Px distance from (x, y) to the nearest border of the 64 px tile (0 on the border row/column).
static func _au_edge(x: int, y: int) -> int:
	var px := posmod(x, N)
	var py := posmod(y, N)
	return mini(mini(px, N - 1 - px), mini(py, N - 1 - py))

## Autumn meadow: tawny-green grass with short lit blades, dry gold stalks and a few blown-in leaves.
## The terrain mirrors 64 px cells at random, so anything touching a tile border meets its own mirror
## image across the seam and reads as a bracket or ring glyph. Dark patches therefore shrink smoothly to
## nothing near the borders (the cut fades over 3..11 px), and stalks and leaves keep off them.
static func _au_meadow(sd: int) -> Image:
	var g := AU_GRASS
	var im := Px.img(N, N)
	for y in N:
		for x in N:
			var v := Px.noise(x, y, sd, 10.0, N) * 0.7 + Px.noise(x, y, sd + 77, 5.0, N) * 0.3
			var fade := clampf(float(_au_edge(x, y) - 3) / 8.0, 0.0, 1.0)
			im.set_pixel(x, y, g[2] if v <= 0.19 * fade else g[3])
	Terrain._scatter(im, sd + 4, 6, 0.5, func(m: Image, x: int, y: int, h: int) -> void:
		var n := 2 + h % 2
		var lean := 1 if (h >> 3) % 3 == 0 else (-1 if (h >> 3) % 3 == 1 else 0)
		Terrain._wput(m, x + 1, y + 1, g[2])
		for i in n:
			Terrain._wput(m, x + (lean if i == n - 1 else 0), y - i, g[4] if i == n - 1 else g[3]))
	Terrain._scatter(im, sd + 6, 14, 0.3, func(m: Image, x: int, y: int, h: int) -> void:
		if _au_edge(x, y) < 3:
			return
		var dir := 1 if h % 2 == 0 else -1
		Terrain._wput(m, x + 1, y + 1, g[1])
		for i in 3:
			Terrain._wput(m, x + (i >> 1) * dir, y - i, AU_HEATH[4] if i == 2 else AU_HEATH[3]))
	_au_leaves(im, sd + 8, 16, 0.2, [AU_LITTER, AU_OAK, AU_LITTER, AU_BIRCH], 2, g[1], 5)
	return im

## Leaf litter (forest floor): a deep drift of rust leaves matted into the soil, a fresh fall of oak, maple
## and birch leaves on top, a few twigs.
static func _au_litter(sd: int) -> Image:
	var s := AU_LITTER
	var im := Terrain._base(sd, [s[1], s[1], s[2], s[2]], [0.25, 0.5, 0.8], 8.0)
	_au_leaves(im, sd + 5, 9, 0.36, [AU_LITTER], 1, s[1])
	_au_leaves(im, sd + 6, 16, 0.3, [AU_OAK, AU_MAPLE, AU_BIRCH, AU_LITTER, AU_OAK], 3, s[1])
	Terrain._scatter(im, sd + 9, 20, 0.4, func(m: Image, x: int, y: int, h: int) -> void:
		var dir := 1 if h % 2 == 0 else -1
		for i in 5 + h % 4:
			Terrain._wput(m, x + i, y + 1 + dir * (i >> 2), s[0])
			Terrain._wput(m, x + i, y + dir * (i >> 2), P.BARK[3] if i % 3 == 0 else P.BARK[2]))
	return im

## Mossy outcrop: weathered slabs (warped joint network: dark crack, lit top-left lip, shaded lower-right
## lip), moss in the hollows, leaves caught on the stone.
static func _au_rock(sd: int) -> Image:
	var r := AU_ROCK
	var crack := PackedByteArray()
	crack.resize(N * N)
	var ids := PackedInt32Array()
	ids.resize(N * N)
	for y in N:
		for x in N:
			var cl := _wcells(x, y, 5, sd, 7.0)
			crack[y * N + x] = 1 if cl.y < 1.0 else 0
			ids[y * N + x] = int(cl.z)
	var im := Px.img(N, N)
	for y in N:
		for x in N:
			var col: Color = r[0]
			if crack[y * N + x] == 0:
				var id: int = ids[y * N + x]
				var t := 2 + (1 if id % 3 == 0 else 0) - (1 if id % 5 == 1 else 0)
				if Px.noise(x, y, sd + 3, 8.0, N) > 0.68:
					t += 1
				if crack[posmod(y - 1, N) * N + posmod(x - 1, N)] == 1 or crack[posmod(y - 1, N) * N + x] == 1:
					t = 4 if t >= 3 else 3
				elif crack[posmod(y + 1, N) * N + posmod(x + 1, N)] == 1:
					t = maxi(t - 1, 1)
				col = r[clampi(t, 1, 4)]
			im.set_pixel(x, y, col)
	for y in N:
		for x in N:
			if crack[y * N + x] == 1:
				continue
			var n := Px.noise(x, y, sd + 9, 10.0, N)
			if n > 0.7 or (n > 0.67 and Px.bayer(x, y) < 0.5):
				im.set_pixel(x, y, AU_GRASS[2] if n > 0.76 else AU_GRASS[1])
	_au_leaves(im, sd + 11, 16, 0.45, [AU_LITTER, AU_OAK], 2, r[0])
	return im

## Lake shore: damp grey-brown sand and gravel, wave ripples (shaded trough, lit crest), lit pebbles and a
## few leaves washed up.
static func _au_shore(sd: int) -> Image:
	var b := AU_SHORE
	var im := Terrain._base(sd, [b[1], b[2], b[2], b[3]], [0.12, 0.45, 0.88], 12.0)
	Terrain._scatter(im, sd + 4, 10, 0.65, func(m: Image, x: int, y: int, h: int) -> void:
		var n := 5 + h % 5
		for i in n:
			var yy := y - roundi(sin(float(i) / float(n) * PI))
			Terrain._wput(m, x + i, yy, b[1])
			Terrain._wput(m, x + i, yy - 1, b[4] if i > 0 and i < n - 1 else b[3]))
	Terrain._scatter(im, sd + 7, 8, 0.45, func(m: Image, x: int, y: int, h: int) -> void:
		var k := h % 6
		if k < 3:
			Terrain._wput(m, x + 1, y + 2, b[0]); Terrain._wput(m, x + 2, y + 1, b[0])
			Terrain._wput(m, x + 2, y + 2, b[1])
			Terrain._wput(m, x, y, AU_ROCK[3]); Terrain._wput(m, x + 1, y, AU_ROCK[2])
			Terrain._wput(m, x, y + 1, AU_ROCK[2]); Terrain._wput(m, x + 1, y + 1, AU_ROCK[1])
		elif k == 3:
			Terrain._wput(m, x, y, b[4])
		else:
			Terrain._wput(m, x, y, b[1]))
	_au_leaves(im, sd + 9, 20, 0.25, [AU_OAK, AU_LITTER, AU_MAPLE], 2, b[1])
	return im

## Slate brook water: calm deep tones, long soft wave dashes (the shader adds glints), a few floating leaves.
static func _au_water(sd: int) -> Image:
	var w := AU_WATER
	var im := Terrain._base(sd, [w[1], w[2], w[2], w[2]], [0.14, 0.55, 0.9], 12.0)
	Terrain._scatter(im, sd + 3, 10, 0.8, func(m: Image, x: int, y: int, h: int) -> void:
		var ln := 4 + h % 4
		for i in ln:
			Terrain._wput(m, x + i, y, w[3] if i > 0 and i < ln - 1 else w[2])
			Terrain._wput(m, x + i + 1, y + 1, w[1]))
	_au_leaves(im, sd + 5, 21, 0.3, [AU_OAK, AU_MAPLE], 0, w[0])
	return im

## Upland heath: russet heather and gold moor-grass in tussocks (dark base, mid crown, lit top-left),
## grey stones.
static func _au_high(sd: int) -> Image:
	var h := AU_HEATH
	var im := Terrain._base(sd, [h[1], h[2], h[2], h[3]], [0.3, 0.55, 0.8], 9.0)
	Terrain._scatter(im, sd + 4, 6, 0.7, func(m: Image, x: int, y: int, k: int) -> void:
		var w := 3 + k % 3
		for i in w:
			Terrain._wput(m, x + i, y + 1, h[0])
			Terrain._wput(m, x + i, y, h[3] if i == 0 else h[2])
			if i > 0 and i < w - 1:
				Terrain._wput(m, x + i, y - 1, h[4] if i == 1 else h[3]))
	Terrain._scatter(im, sd + 7, 16, 0.55, func(m: Image, x: int, y: int, k: int) -> void:
		var w := 3 + k % 2
		for i in w:
			Terrain._wput(m, x + i, y + 2, h[0])
			Terrain._wput(m, x + i, y + 1, AU_ROCK[2])
			Terrain._wput(m, x + i, y, AU_ROCK[4] if i == 0 else AU_ROCK[3])
		Terrain._wput(m, x + w, y + 1, AU_ROCK[1]))
	return im

# --- autumn trees (plants.gd builders, re-inked in the autumn ramps) -----------------------------

## Autumn oak: plants.gd _broadleaf in rust and orange, the sunlit top clumps pale gold. v1 mirrors.
static func _au_oak(r: RandomNumberGenerator, v: int, sd: int) -> Dictionary:
	var c := Px.img(110, 120)
	var hw := 22.0 + r.randf_range(-1.0, 1.5) - v * 1.0
	var hh := hw * r.randf_range(1.06, 1.12)
	var cx := 55.0
	var cy := 6.0 + hh
	var gy := int(cy + hh + 15.0 + r.randf_range(-1.0, 1.0))
	Plants._trunk(c, cx, int(cy), gy, 7.0, 11.0, r.randf_range(-1.5, 1.5), sd, int(cy + hh * 0.86) + 3)
	Plants._canopy(c, Plants.BROAD, cx, cy, hw, hh, AU_OAK.slice(0, 5), r, sd, 1.1, -1.1, v == 1, AU_OAK.slice(2, 6))
	var t := Plants._finish(c, Vector2i(int(cx), gy), SWAY)
	t["sh"] = [hw, hw * 0.42, hw * 0.35, 1.0]
	return t

## Sugar maple: the tall oval crown (plants.gd _tall) in scarlet, coral-lit on top.
static func _au_maple(r: RandomNumberGenerator, v: int, sd: int) -> Dictionary:
	var c := Px.img(110, 130)
	var hw := 16.5 + r.randf_range(-0.5, 1.5)
	var hh := 28.0 + r.randf_range(-2.0, 2.0)
	var cx := 55.0
	var cy := 7.0 + hh
	var gy := int(cy + hh + 12.0)
	Plants._trunk(c, cx, int(cy), gy, 6.0, 10.0, r.randf_range(-1.0, 1.0), sd, int(cy + hh * 0.85) + 3)
	Plants._canopy(c, Plants.TALL, cx, cy, hw, hh, AU_MAPLE.slice(0, 5), r, sd, 0.3, -1.2, v == 1, AU_MAPLE.slice(2, 6))
	var t := Plants._finish(c, Vector2i(int(cx), gy), SWAY)
	t["sh"] = [hw * 1.1, hw * 0.5, hw * 0.4, 1.0]
	return t

## Birch: a slender white trunk (the bark ramp swapped for birch bark, dark lenticel dashes) under a small
## airy gold crown.
static func _au_birch(r: RandomNumberGenerator, v: int, sd: int) -> Dictionary:
	var c := Px.img(110, 130)
	var hw := 12.5 + r.randf_range(-0.5, 1.0)
	var hh := 25.0 + r.randf_range(-2.0, 2.0) + v * 3.0
	var cx := 55.0
	var cy := 7.0 + hh
	var gy := int(cy + hh + 17.0)
	Plants._trunk(c, cx, int(cy), gy, 4.0, 7.0, r.randf_range(-2.0, 2.0), sd, int(cy + hh * 0.85) + 3)
	var swap := {}
	for i in 4:
		swap[(P.BARK[i] as Color).to_rgba32()] = AU_BIRCH_BARK[i]
	for y in c.get_height():
		for x in c.get_width():
			var k := c.get_pixel(x, y)
			if k.a < 0.5:
				continue
			var to: Variant = swap.get(k.to_rgba32())
			if to != null:
				c.set_pixel(x, y, to)
	for y in range(int(cy + hh * 0.5), gy - 2, 3):
		var h := Px.hash3(y, sd, 5)
		if h % 4 == 0:
			continue
		var x0 := -1
		var x1 := -1
		for x in range(35, 75):
			if c.get_pixel(x, y).a > 0.5:
				if x0 < 0:
					x0 = x
				x1 = x
		if x0 < 0:
			continue
		var ln := 2 + h % 2
		var xs := x0 + (h >> 3) % maxi(x1 - x0 - ln + 2, 1)
		for i in ln:
			if xs + i <= x1:
				c.set_pixel(xs + i, y, AU_BIRCH_BARK[0])
				if i < ln - 1 and xs + i + 1 <= x1:
					c.set_pixel(xs + i + 1, y + 1, AU_BIRCH_BARK[1])
	Plants._canopy(c, Plants.TALL, cx, cy, hw, hh, AU_BIRCH.slice(0, 5), r, sd, 0.6, -1.0, v == 1, AU_BIRCH.slice(2, 6))
	var t := Plants._finish(c, Vector2i(int(cx), gy), SWAY)
	t["sh"] = [hw * 1.0, hw * 0.42, hw * 0.35, 1.0]
	return t

## Fir: plants.gd _pine (drooping tiered skirts) in deep evergreen, the green foil to the turning woods.
static func _au_fir(r: RandomNumberGenerator, v: int, sd: int) -> Dictionary:
	var c := Px.img(110, 130)
	var tiers := 4 + v
	var hw := 21.0 + r.randf_range(-1.0, 1.0) - v * 3.0
	var ch := 66.0 + r.randf_range(-2.0, 2.0) + v * 6.0
	var cx := 55.0
	var top := 4.0
	var gy := int(top + ch + 9.0)
	Plants._trunk(c, cx, int(top + ch * 0.6), gy, 5.0, 10.0, 0.0, sd, int(top + ch) + 2)
	var tl := ch / tiers
	for k in range(tiers - 1, -1, -1):
		var yb := top + tl * (k + 1)
		var yt := top if k == 0 else yb - tl * 1.75
		var wb := hw * (0.4 + 0.6 * float(k + 1) / tiers)
		var bias := lerpf(2.1, -1.0, float(k) / float(maxi(tiers - 1, 1)))
		Plants._tier(c, cx, yt, yb, wb, AU_FIR, bias, sd + k, true)
		Plants._tier(c, cx, yt, yb, wb, AU_FIR, bias, sd + k, false)
	c.set_pixel(int(cx), int(top) - 1, AU_FIR[5])
	c.set_pixel(int(cx), int(top) - 2, AU_FIR[4])
	var t := Plants._finish(c, Vector2i(int(cx), gy), SWAY)
	t["sh"] = [hw * 0.95, hw * 0.4, hw * 0.3, 1.0]
	return t

# --- autumn small sprites ---------------------------------------------------------------------------

## One toadstool: white stem (lit left) with a gill shadow under the cap, a red dome cap lit top-left,
## dark underside lip, pale spots.
static func _au_cap(c: Image, cx: float, rim: float, rx: float, ry: float, base: int, sd: int) -> void:
	var sw := maxf(1.0, rx * 0.35)
	for y in range(int(rim), base + 1):
		for x in range(floori(cx - sw), ceili(cx + sw)):
			var u := (x + 0.5 - cx) / sw
			Px.put(c, x, y, AU_STEM[2] if u < -0.3 else (AU_STEM[1] if u < 0.5 else AU_STEM[0]))
	for x in range(floori(cx - sw), ceili(cx + sw)):
		Px.put(c, x, int(rim) + 1, AU_STEM[0])
	var l := Px.LIGHT.normalized()
	for y in range(floori(rim - ry) - 1, ceili(rim) + 1):
		for x in range(floori(cx - rx) - 1, ceili(cx + rx) + 1):
			var nx := (x + 0.5 - cx) / rx
			var ny := (y + 0.5 - rim) / ry
			if nx * nx + ny * ny > 1.0 or y + 0.5 > rim + 1.0:
				continue
			if y + 0.5 > rim:
				Px.put(c, x, y, AU_CAP[0] if absf(nx) < 0.7 else AU_CAP[1])
				continue
			var n := Vector3(nx, ny, sqrt(maxf(1.0 - nx * nx - ny * ny, 0.0)) + 0.3).normalized()
			var t := clampf((n.dot(l) + 0.2) / 1.2, 0.0, 0.999) * 3.0 + 1.0
			Px.put(c, x, y, AU_CAP[clampi(int(t), 1, 3)])
	for i in int(rx * 0.8) + 1:
		var sx := int(cx + (Px.rand01(i, 1, sd) - 0.5) * rx * 1.2)
		var sy := int(rim - ry * (0.3 + Px.rand01(i, 2, sd) * 0.45))
		Px.put(c, sx, sy, AU_STEM[2])
		if rx > 4.0 and i == 0:
			Px.put(c, sx + 1, sy, AU_STEM[1])

## Toadstool cluster: three fly-agarics, back to front, an ink seam between them.
static func _au_mushroom(sd: int) -> Dictionary:
	var c := Px.img(28, 26)
	var k := 0
	for m: Array in [[10.0, 10.0, 4.5, 3.5, 19], [17.5, 13.0, 3.5, 2.8, 20], [13.5, 16.0, 2.5, 2.0, 21]]:
		var L := Px.img(28, 26)
		_au_cap(L, m[0], m[1], m[2], m[3], m[4], sd + k)
		Chars._layer_on(c, L)
		k += 1
	var t := Plants._finish(c, Vector2i(14, 20))
	t["sh"] = [7.0, 2.0, 1.0, 0.0]
	return t

## Hazel: a round shrub of lobed clumps (green turning gold, lit top-left) hung with clusters of nuts.
static func _au_hazel(sd: int) -> Dictionary:
	var c := Px.img(44, 36)
	var ramp := [AU_VINE[0], AU_VINE[1], AU_VINE[2], AU_BIRCH[3], AU_BIRCH[4]]
	var cl := [[22.0, 15.0, 9.5, 0.6], [13.0, 20.0, 7.5, 0.1], [31.0, 20.5, 7.5, -0.2], [22.0, 23.5, 8.0, -0.8]]
	for i in cl.size():
		var k: Array = cl[i]
		Plants._clump(c, k[0], k[1], k[2] + 1.0, k[2] * 0.85 + 1.0, ramp, 0.0, sd + i, ramp[1])
		Plants._clump(c, k[0], k[1], k[2], k[2] * 0.85, ramp, k[3], sd + i)
	for i in 6:
		var nx := 10 + Px.hash3(i, sd, 1) % 24
		var ny := 14 + Px.hash3(i, sd, 2) % 12
		for j in 1 + i % 2:
			var x := nx + j * 2
			var y := ny + j
			if c.get_pixel(x, y).a < 0.5 or c.get_pixel(x + 1, y + 1).a < 0.5:
				continue
			c.set_pixel(x, y, AU_NUT[2])
			c.set_pixel(x + 1, y, AU_NUT[1])
			c.set_pixel(x, y + 1, AU_NUT[1])
			c.set_pixel(x + 1, y + 1, AU_NUT[0])
			c.set_pixel(x, y - 1, AU_VINE[3])
	var t := Plants._finish(c, Vector2i(22, 31), SWAY)
	t["sh"] = [13.0, 4.0, 3.0, 1.0]
	return t

## Fallen log: a bark cylinder lying left-right (lit top, grooves along the grain), the sawn end facing the
## light in heartwood rings, a moss cushion and two leaves on top.
static func _au_log(sd: int) -> Dictionary:
	var c := Px.img(48, 24)
	var x0 := 9
	var x1 := 39
	var cy := 13.0
	var ry := 5.5
	for y in range(floori(cy - ry), ceili(cy + ry)):
		var ny := (y + 0.5 - cy) / ry
		if absf(ny) > 1.0:
			continue
		for x in range(x0, x1 + int(sqrt(1.0 - ny * ny) * 2.5) + 1):
			var i := 3 if ny < -0.45 else (2 if ny < 0.25 else 1)
			if ny > 0.7:
				i = 0
			if absf(ny) < 0.8 and Px.rand01(x >> 2, y, sd) < 0.3:
				i -= 1
			Px.put(c, x, y, P.BARK[clampi(i, 0, 3)])
	var erx := 3.0
	for y in range(floori(cy - ry), ceili(cy + ry)):
		for x in range(x0 - 4, x0 + 4):
			var nx := (x + 0.5 - x0) / erx
			var ny := (y + 0.5 - cy) / ry
			var d := sqrt(nx * nx + ny * ny)
			if d > 1.0:
				continue
			var col: Color = AU_HEART[3] if int(d * 4.0) % 2 == 0 else AU_HEART[2]
			if d > 0.8:
				col = P.BARK[3] if ny < 0.0 else P.BARK[2]
			elif nx * 0.6 + ny > 0.75 or d < 0.15:
				col = AU_HEART[1]
			Px.put(c, x, y, col)
	Px.put(c, x0 + 1, int(cy), AU_HEART[0])
	Plants._clump(c, 27.0, cy - ry + 1.0, 6.0, 1.8, AU_VINE, 0.9, sd, CLEAR, true, 3.0, 0.0)
	for lf: Array in [[19, int(cy - ry) + 1, AU_MAPLE], [33, int(cy - ry) + 2, AU_OAK]]:
		var lr: Array = lf[2]
		Px.put(c, lf[0], lf[1], lr[4])
		Px.put(c, lf[0] + 1, lf[1], lr[3])
		Px.put(c, lf[0] + 1, lf[1] + 1, lr[2])
	var t := Plants._finish(c, Vector2i(24, int(cy + ry)))
	t["sh"] = [17.0, 3.5, 2.0, 0.0]
	return t

## Stump: a short bark column (lit left) flaring into roots, the sawn top in heartwood rings inside a lit
## bark rim, a little shelf fungus on the shaded side.
static func _au_stump(sd: int) -> Dictionary:
	var c := Px.img(32, 30)
	var cx := 16.0
	var gy := 24
	var hw := 6.5
	var top := 13
	var tr := 2.6
	for y in range(top, gy + 1):
		var t := float(y - top) / float(gy - top)
		var w := hw + t * t * t * 2.5
		for x in range(floori(cx - w), ceili(cx + w)):
			var u := (x + 0.5 - cx) / w
			var i := 3 if u < -0.5 else (2 if u < 0.2 else 1)
			if absf(u - 0.1) < 0.14 and Px.rand01(x, int(y / 3.0), sd) < 0.7:
				i -= 1
			if u > 0.78:
				i -= 1
			Px.put(c, x, y, P.BARK[clampi(i, 0, 3)])
	for sgn in [-1.0, 1.0]:
		var bx: float = cx + sgn * (hw + 0.5)
		var pts := PackedVector2Array([Vector2(bx - sgn * 1.5, gy - 4), Vector2(bx + sgn * 3.5, gy + 1.5), Vector2(bx - sgn * 2.5, gy + 1.5)])
		Px.poly(c, pts, P.BARK[2] if sgn < 0 else P.BARK[1])
	for y in range(floori(top - tr), ceili(top + tr) + 1):
		for x in range(floori(cx - hw), ceili(cx + hw)):
			var nx := (x + 0.5 - cx) / hw
			var ny := (y + 0.5 - top) / tr
			var d := sqrt(nx * nx + ny * ny)
			if d > 1.0:
				continue
			var col: Color = AU_HEART[3] if int(d * 4.5) % 2 == 0 else AU_HEART[2]
			if d > 0.8:
				col = P.BARK[3] if nx + ny < 0.3 else P.BARK[2]
			elif nx + ny > 0.75 or d < 0.12:
				col = AU_HEART[1]
			Px.put(c, x, y, col)
	# shelf fungus on the shaded flank: two stacked brackets, each a flat-bottomed half-disc growing out of
	# the bark (the lower one bigger), banded in growth rings from deep orange at the root to a pale rim,
	# with a dark lip of pores along its flat underside
	for tier: Array in [[21.0, 17, 3.6, 2.6], [21.0, 21, 4.8, 3.0]]:
		var fx: float = tier[0]
		var fy: int = tier[1]
		var rx: float = tier[2]
		var ry: float = tier[3]
		var L := Px.img(32, 30)
		for y in range(fy - ceili(ry), fy):
			for x in range(floori(fx), ceili(fx + rx)):
				var nx := (x + 0.5 - fx) / rx
				var ny := (y + 0.5 - fy) / ry
				var d := sqrt(nx * nx + ny * ny)
				if d > 1.0:
					continue
				Px.put(L, x, y, AU_PUMPKIN[4] if d > 0.74 else (AU_PUMPKIN[3] if d > 0.4 else AU_PUMPKIN[2]))
		for x in range(floori(fx), ceili(fx + rx * 0.85)):
			Px.put(L, x, fy, AU_PUMPKIN[1])
		Chars._layer_on(c, L, AU_PUMPKIN[0])
	var tt := Plants._finish(c, Vector2i(int(cx), gy))
	tt["sh"] = [9.5, 3.0, 2.0, 1.0]
	return tt

## Boulder (mild _rock in the autumn stone ramp; v1 = a big stone with a small one beside it), a moss cap
## and a couple of caught leaves.
static func _au_boulder(v: int, sd: int) -> Dictionary:
	var c := Px.img(48, 40)
	var cx := 24.0
	var gy := 32
	var my := 22.5
	if v == 1:
		_rock(c, cx + 7.0, gy, 6.0, 4.5, sd + 50, AU_ROCK)
		_rock(c, cx - 2.0, gy - 1, 10.0, 7.5, sd, AU_ROCK)
		my = 19.0
	else:
		_rock(c, cx, gy, 8.0, 6.0, sd, AU_ROCK)
	Plants._clump(c, cx - 2.0, my, 4.5, 1.6, AU_VINE, 1.0, sd, CLEAR, true, 3.0, 0.0)
	for i in 2:
		var x := int(cx) + 1 + i * 3
		var y := int(my) + 2 + i
		if c.get_pixel(x, y).a > 0.5 and c.get_pixel(x + 1, y).a > 0.5:
			c.set_pixel(x, y, AU_MAPLE[4] if i == 0 else AU_OAK[4])
			c.set_pixel(x + 1, y, AU_MAPLE[3] if i == 0 else AU_OAK[3])
	return _fin(c, Vector2i(int(cx), gy), 0)

## One gourd (ribbed ellipse, lit top-left, ribs as darker creases, a dimple round the stem).
static func _au_gourd(L: Image, cx: float, cy: float, rx: float, ry: float, ramp: Array, ribs: float) -> void:
	var l := Px.LIGHT.normalized()
	var top := ramp.size() - 1
	for y in range(floori(cy - ry), ceili(cy + ry)):
		for x in range(floori(cx - rx), ceili(cx + rx)):
			var nx := (x + 0.5 - cx) / rx
			var ny := (y + 0.5 - cy) / ry
			var r2 := nx * nx + ny * ny
			if r2 > 1.0:
				continue
			var n := Vector3(nx, ny, sqrt(1.0 - r2) + 0.3).normalized()
			var t := clampf((n.dot(l) + 0.3) / 1.3, 0.0, 0.999) * float(top) + 0.7
			var lon := asin(clampf(nx / sqrt(maxf(1.0 - ny * ny, 0.04)), -1.0, 1.0)) / PI
			if fposmod(lon * ribs + 0.5, 1.0) < 0.2 and absf(nx) < 0.9:
				t -= 1.0
			if ny < -0.7 and absf(nx) < 0.3:
				t -= 1.0
			Px.put(L, x, y, ramp[clampi(int(t), 0, top)])
	var sx := int(cx)
	var sy := int(cy - ry)
	Px.put(L, sx, sy, AU_NUT[1])
	Px.put(L, sx, sy - 1, AU_NUT[2])
	Px.put(L, sx + 1, sy - 2, AU_NUT[1])

## Pumpkin patch (4 stages): two seedlings; a runner with big leaves and yellow flowers; small green-gold
## pumpkins; ripe ribbed orange pumpkins under yellowing leaves.
static func _au_crop(st: int, sd: int) -> Dictionary:
	var c := Px.img(48, 36)
	var gy := 30
	if st == 0:
		for x: float in [17.0, 30.0]:
			Px.line(c, int(x), gy, int(x), gy - 3, AU_VINE[1])
			Px.shaded_ellipse(c, x - 2.0, gy - 4.0, 2.4, 1.5, AU_VINE, 0, 3)
			Px.shaded_ellipse(c, x + 2.0, gy - 4.6, 2.4, 1.5, AU_VINE, 0, 3)
		return Plants._finish(c, Vector2i(24, gy), SWAY)
	for x in range(6, 43):
		var y := gy - 1 - roundi(sin(float(x) * 0.35 + float(sd % 7)) * 1.2)
		Px.put(c, x, y, AU_VINE[1])
		Px.put(c, x, y + 1, AU_VINE[0])
	var ramp: Array = AU_VINE if st < 3 else [AU_VINE[0], AU_VINE[1], AU_VINE[2], AU_VINE[3], AU_BIRCH[3]]
	var leaves := [[8.0, gy - 4.0, 3.5], [40.0, gy - 4.5, 3.5], [13.0, gy - 7.0, 5.0], [33.0, gy - 7.5, 5.0], [23.0, gy - 9.0, 5.5]]
	for i in leaves.size():
		var lf: Array = leaves[i]
		Plants._clump(c, lf[0], lf[1], lf[2] + 1.0, lf[2] * 0.75 + 1.0, ramp, 0.0, sd + i, ramp[1])
		Plants._clump(c, lf[0], lf[1], lf[2], lf[2] * 0.75, ramp, 0.3, sd + i, CLEAR, false, 3.0)
	if st == 1:
		for fl: Array in [[17, gy - 3], [29, gy - 4], [38, gy - 2]]:
			Px.put(c, fl[0], fl[1], AU_PUMPKIN[4])
			Px.put(c, fl[0] + 1, fl[1], AU_PUMPKIN[3])
			Px.put(c, fl[0], fl[1] + 1, AU_PUMPKIN[3])
			Px.put(c, fl[0] + 1, fl[1] + 1, AU_PUMPKIN[2])
		return Plants._finish(c, Vector2i(24, gy), SWAY)
	var L := Px.img(48, 36)
	if st == 2:
		var green := [AU_VINE[0], AU_VINE[2], AU_VINE[3], AU_PUMPKIN[3], AU_PUMPKIN[4]]
		_au_gourd(L, 17.0, gy - 3.0, 3.5, 3.0, green, 4.0)
		_au_gourd(L, 31.0, gy - 2.5, 3.0, 2.5, green, 4.0)
		Chars._layer_on(c, L, AU_VINE[0])
	else:
		_au_gourd(L, 33.5, gy - 3.5, 4.5, 3.5, AU_PUMPKIN, 4.0)
		var L2 := Px.img(48, 36)
		_au_gourd(L2, 19.0, gy - 5.0, 7.5, 5.5, AU_PUMPKIN, 5.0)
		Chars._layer_on(c, L, AU_PUMPKIN[0])
		Chars._layer_on(c, L2, AU_PUMPKIN[0])
	var t := Plants._finish(c, Vector2i(24, gy), SWAY)
	t["sh"] = [14.0, 3.5, 2.0, 0.0]
	return t

## Coal / iron outcrop stages (32x32, origin 16,16): chunk table copied from the jungle iron (full, chipped,
## half, last rubble).
const AU_DEP_STAGES := [
	[[16.0, 24.0, 8.0, 7.5], [7.5, 26.0, 4.0, 3.5], [24.5, 26.0, 4.5, 4.0], [20.0, 28.0, 3.0, 2.5]],
	[[16.0, 24.0, 7.5, 6.5], [7.5, 26.0, 4.0, 3.5], [24.5, 26.0, 4.0, 3.5]],
	[[15.0, 25.0, 6.0, 5.0], [22.5, 27.0, 3.5, 3.0]],
	[[11.0, 27.0, 2.5, 2.0], [16.0, 26.0, 3.0, 2.5], [21.0, 27.5, 2.5, 2.0], [18.0, 29.0, 1.8, 1.5]],
]

## Coal or iron outcrop: faceted chunks each on its own layer (seamed). Iron: autumn stone with ore nodules
## tinted on (lit chip, darker neighbour, dark foot). Coal: the chunks ARE coal (near-black glassy facets with
## bright glints), so it never reads as grey rock. Moss and a fallen leaf on the two fuller stages.
static func _au_deposit(st: int, sd: int, ore: Array, coal: bool = false) -> Image:
	var c := Px.img(32, 32)
	var chunks: Array = (AU_DEP_STAGES[st] as Array).duplicate()
	chunks.sort_custom(func(a: Array, b: Array) -> bool: return a[1] < b[1])
	for k in chunks.size():
		var ch: Array = chunks[k]
		var cx: float = ch[0]
		var gy: float = ch[1]
		var rx: float = ch[2]
		var ry: float = ch[3]
		var L := Px.img(32, 32)
		var cy := gy - ry * 0.8
		if coal:
			# coal is the whole chunk: near-black glassy facets, one or two bright glints on lit facets
			_rock(L, cx, gy, rx, ry, sd + k * 7, [AU_COAL[0], AU_COAL[0], AU_COAL[1], AU_COAL[2], AU_COAL[3]])
			var gl: Array = [Vector2(cx - rx * 0.35, cy - ry * 0.45)]
			if rx >= 4.0:
				gl.append(Vector2(cx + rx * 0.3, cy + ry * 0.15))
			for g: Vector2 in gl:
				var gx := roundi(g.x)
				var gyi := roundi(g.y)
				if L.get_pixel(gx, gyi).a > 0.5 and L.get_pixel(gx - 1, gyi + 1).a > 0.5 \
						and L.get_pixel(gx + 1, gyi - 1).a > 0.5:
					L.set_pixel(gx, gyi, AU_BIRCH_BARK[3])
					L.set_pixel(gx - 1, gyi + 1, AU_BIRCH_BARK[2])
					if rx >= 4.0:
						L.set_pixel(gx + 1, gyi - 1, AU_BIRCH_BARK[2])
			Chars._layer_on(c, L, AU_COAL[0])
			continue
		_rock(L, cx, gy, rx, ry, sd + k * 7, AU_ROCK)
		for i in int(rx * ry * 0.3) + 1:
			var nx := roundi(cx + (Px.rand01(k, i, sd + 3) - 0.6) * rx * 1.4)
			var ny := roundi(cy + (Px.rand01(k, i, sd + 4) - 0.55) * ry * 1.4)
			var tone := 1 + Px.hash3(k, i, sd + 5) % (ore.size() - 1)
			Px.tint(L, nx, ny, ore[tone])
			Px.tint(L, nx + 1, ny, ore[tone - 1])
			Px.tint(L, nx, ny + 1, ore[0])
		Chars._layer_on(c, L, AU_ROCK[0])
	if st < 2:
		var mc: Array = AU_DEP_STAGES[st][0]
		var mx: float = mc[0] - 2.0
		var my: float = mc[1] - mc[3] * 1.6
		Plants._clump(c, mx + 1.0, my + 1.0, 4.5, 1.8, AU_VINE, 0.0, sd, AU_VINE[1], true, 3.0)
		Plants._clump(c, mx, my, 4.5, 1.8, AU_VINE, 1.0, sd + 1, CLEAR, true, 3.0, 0.0)
		var lx := int(mc[0]) + 3
		var ly := int(my) + 2
		if c.get_pixel(lx, ly).a > 0.5:
			c.set_pixel(lx, ly, AU_MAPLE[4])
			c.set_pixel(lx + 1, ly, AU_MAPLE[3])
			c.set_pixel(lx + 1, ly + 1, AU_MAPLE[2])
	Chars._ink(c)
	return c

static func _autumn_ramps() -> Dictionary:
	return {
		"fixed": [P.BARK, AU_BIRCH_BARK, AU_PUMPKIN, AU_VINE, AU_DEER, AU_ANTLER, AU_LYNX, AU_COAL, AU_IRON,
			AU_CAP, AU_STEM, AU_NUT, AU_HEART],
		"foliage": [
			{"name": "autumn gold", "AU_OAK": AU_OAK, "AU_MAPLE": AU_MAPLE, "AU_BIRCH": AU_BIRCH, "AU_FIR": AU_FIR},
			{"name": "scarlet", "AU_OAK": _hex("3a1830 6a1f36 a0303a cc4a3c ea7a4e f9b27a"),
				"AU_MAPLE": _hex("34142a 621434 981c30 c8283a ec4c4c fc8c78"),
				"AU_BIRCH": _hex("3a2c38 6c4a30 a8702e d8983a f2c05a fde49a"),
				"AU_FIR": _hex("14222c 1c3638 28523e 3f7046 6c9658 a8c27a")},
			{"name": "late brown", "AU_OAK": _hex("2e2228 4e3430 74503a 9a6e46 c09460 e2c08a"),
				"AU_MAPLE": _hex("302030 52282e 7c3a30 a4543a c47a4c e0a670"),
				"AU_BIRCH": _hex("34302e 5a4c36 86703e ae9450 cfb46a ead296"),
				"AU_FIR": _hex("1a2028 263432 344a3e 4a6448 6e8456 a2b07c")},
			{"name": "first turn", "AU_OAK": _hex("20302a 33502e 557030 82902e b4ae44 e2d47a"),
				"AU_MAPLE": _hex("3a1e2c 6e3030 a65034 d27a3c eea84c fcd67e"),
				"AU_BIRCH": _hex("283428 3e5a2e 6a8430 9cac3c cad05a f0ec9a"),
				"AU_FIR": _hex("162a2a 1f4038 2c5e44 46804c 74a860 b0d084")},
		],
		"ground": [
			{"name": "leaf fall", "AU_GRASS": AU_GRASS, "AU_LITTER": AU_LITTER, "AU_ROCK": AU_ROCK,
				"AU_SHORE": AU_SHORE, "AU_HEATH": AU_HEATH},
			{"name": "frost", "AU_GRASS": _hex("26303a 3c4c52 5c706c 8a9c90 c4d0c4"),
				"AU_LITTER": _hex("2c1e2a 4c2e34 74483e 9c6c58 c8a088"),
				"AU_ROCK": _hex("2a2e40 444c60 66707e 909aa2 c6ccd0"),
				"AU_SHORE": _hex("3a3440 5e5660 867c80 b0a8a4 dad4cc"),
				"AU_HEATH": _hex("2e2a36 4c4448 726a66 9c9488 cac4b4")},
			{"name": "rain-soaked", "AU_GRASS": _hex("18262a 26402e 3c5c32 5a7c3a 88a050"),
				"AU_LITTER": _hex("26141e 461f26 6e3028 964c30 bc7a40"),
				"AU_ROCK": _hex("1e2232 323a4a 4c5464 6c7682 9aa2a8"),
				"AU_SHORE": _hex("2e262e 4a3e42 6a5c56 8c7c6c b0a28a"),
				"AU_HEATH": _hex("241e2a 3c3030 5a4a34 7c6a40 a49054")},
			{"name": "golden", "AU_GRASS": _hex("2a2e28 46502e 6a7634 98a040 ccc664"),
				"AU_LITTER": _hex("361e20 643228 9a5230 c87c3c ecb45c"),
				"AU_ROCK": _hex("2e2c38 4a4a54 6e6c70 9a968e cac4b0"),
				"AU_SHORE": _hex("403434 685a50 928068 baa684 e0d0a8"),
				"AU_HEATH": _hex("342a2c 584432 806a3a aa9446 d6c262")},
		],
		"water": [
			{"name": "slate", "AU_WATER": AU_WATER},
			{"name": "teal brook", "AU_WATER": _hex("182a34 1f3e4a 2a5a64 3e7a80 70a8a8")},
			{"name": "grey-green tarn", "AU_WATER": _hex("1e2a2e 2c3e3e 3e5654 587470 8aa49a")},
			{"name": "indigo dusk", "AU_WATER": _hex("1a1a38 242858 323c78 4a5896 7c88c0")},
		],
	}

## Contract grounds(AUTUMN): kind -> look row (see grounds()).
static func _autumn_grounds() -> Dictionary:
	return {
		K_OPEN: ["autumn_meadow", 6.0, 6.0, 5.0, AU_GRASS[0]],
		K_FOREST: ["autumn_litter", 7.0, 5.0, 5.0, AU_LITTER[0]],
		K_ROCK: ["autumn_rock", 3.0, 4.0, 3.0, AU_ROCK[0]],
		K_SHORE: ["autumn_shore", 2.0, 3.0, 2.0, AU_SHORE[0]],
		K_WATER: ["autumn_water", 0.0, 0.0, 0.0, AU_WATER[0]],
		K_HIGH: ["autumn_high", 8.0, 3.0, 3.0, AU_HEATH[0]],
	}

# --- autumn creatures ---------------------------------------------------------------------------------

## Walk-cycle tables (6 frames, the jungle walkers' gait): diagonal pairs a / b swing dx and lift.
const AU_ADX := [2, 1, -1, -2, -1, 1]
const AU_ALIFT := [0, 0, 0, 0, 1, 1]
const AU_BDX := [-2, -1, 1, 2, 1, -1]
const AU_BLIFT := [0, 1, 1, 0, 0, 0]
const AU_BOB := [0, -1, 0, 0, -1, 0]
const AU_HBOB := [0, 0, -1, 0, 0, -1]

## One leg column (lit left edge) with a forward foot in `foot`; far legs one tone darker.
static func _au_leg(L: Image, x: int, top: int, bot: int, w: int, ramp: Array, far: bool, foot: Color) -> void:
	var d := 0 if far else 1
	Px.rect(L, x, top, w, bot - top + 1, ramp[d])
	Px.rect(L, x, top, 1, bot - top, ramp[d + 1])
	Px.rect(L, x, bot, w + 1, 1, foot)

## Four legs on two layers ([far hind, far fore, near hind, near fore]); walk swings diagonal pairs.
static func _au_legs(far: Image, near: Image, lx: Array, top: int, bot: int, w: int, ramp: Array,
		foot: Color, f: int, walk: bool) -> void:
	for i in 4:
		var pa := i == 0 or i == 3
		var dx := 0
		var lift := 0
		if walk:
			dx = AU_ADX[f] if pa else AU_BDX[f]
			lift = AU_ALIFT[f] if pa else AU_BLIFT[f]
		var x: int = lx[i]
		_au_leg(far if i < 2 else near, x + dx, top, bot - lift, w, ramp, i < 2, foot)

## Red deer stag facing right (48x40 cell, origin (24, 37)): russet coat lit top-left, cream rump patch and
## throat, slim legs, dark hooves, branching pale antlers. walk: 6 frames; idle: nods to graze, flicks an
## ear and the tail, blinks.
static func _au_deer(f: int, walk: bool) -> Image:
	var d := AU_DEER
	var by: int = AU_BOB[f] if walk else 0
	var hb: int = AU_HBOB[f] if walk else [0, 0, 1, 2, 1, 0][f]
	var c := Px.img(48, 40)
	var far := Px.img(48, 40)
	var near := Px.img(48, 40)
	_au_legs(far, near, [16, 29, 13, 31], 24 + by, 37, 2, [d[1], d[2], d[3]], d[0], f, walk)
	var b := Px.img(48, 40)
	Px.ellipse(b, 22.5, 23.0 + by, 10.5, 4.6, d[3])
	Px.ellipse(b, 15.0, 22.0 + by, 5.0, 5.0, d[3])
	Px.ellipse(b, 29.5, 22.0 + by, 5.0, 5.4, d[3])
	Chars._seg(b, Vector2(30.0, 20.0 + by), Vector2(34.0, 13.0 + by + hb), d[3], 4)
	Chars._shade_blob(b, 23.0, 19.0 + by, 14.0, 9.0, d, 1, 4, 0.4)
	for y in range(15, 29):
		for x in range(8, 14):
			if b.get_pixel(x, y).a > 0.5 and x < 12 and y < 25 + by:
				b.set_pixel(x, y, AU_ANTLER[2] if x < 11 else AU_ANTLER[1])
	var tw: int = 1 if (not walk and f == 4) else 0
	b.set_pixel(9, 18 + by - tw, d[1])
	b.set_pixel(10, 18 + by - tw, d[2])
	var hy := 12.0 + by + hb
	var iy := roundi(hy)
	var h := Px.img(48, 40)
	Px.ellipse(h, 36.0, hy, 3.6, 2.9, d[3])
	Px.ellipse(h, 39.8, hy + 1.4, 2.3, 1.6, d[3])
	Chars._shade_blob(h, 36.5, hy - 1.0, 5.5, 4.0, d, 1, 4, 0.5)
	h.set_pixel(35, iy + 2, AU_ANTLER[2])
	h.set_pixel(36, iy + 2, AU_ANTLER[1])
	var ef := 1 if (not walk and f == 1) else 0
	Px.rect(h, 32, iy - 3 + ef, 2, 3, d[2])
	h.set_pixel(32, iy - 3 + ef, d[3])
	h.set_pixel(33, iy - 1 + ef, d[1])
	h.set_pixel(37, iy - 1, d[1] if (not walk and f == 5) else P.INK)
	h.set_pixel(42, iy + 1, P.INK)
	var a := Px.img(48, 40)
	var ay := iy - 3
	for sg: Array in [[35, ay, 34, ay - 6], [34, ay - 3, 37, ay - 5], [34, ay - 6, 32, ay - 7],
			[34, ay - 6, 36, ay - 7], [35, ay, 38, ay - 4], [38, ay - 4, 40, ay - 5]]:
		Px.line(a, sg[0], sg[1], sg[2], sg[3], AU_ANTLER[1])
	for p: Vector2i in [Vector2i(34, ay - 4), Vector2i(32, ay - 7), Vector2i(36, ay - 7), Vector2i(40, ay - 5)]:
		Px.put(a, p.x, p.y, AU_ANTLER[2])
	Chars._layer_on(c, far, d[0])
	Chars._layer_on(c, b, d[0])
	Chars._layer_on(c, near, d[0])
	Chars._layer_on(c, h, d[0])
	Chars._layer_on(c, a, AU_ANTLER[0])
	Chars._ink(c)
	return c

## One lynx leg from the body (`top`) down to its paw (`bot`), drawn bottom-up as [x offset, width] rows: a
## forward-toed paw, a slim wrist or shank, and above it the forearm (fore) or the shin stepping forward to the
## knee so the hock shows at the back (hind). Near legs: 2-3 px, lit left edge; far legs: 2 px, a tone
## darker. The paw swings the full `dx`, the top half of it, so a swinging leg slants.
static func _au_lynx_leg(L: Image, x: int, dx: int, top: int, bot: int, hind: bool, near: bool, l: Array) -> void:
	var rows: Array
	if near:
		rows = [[0, 4], [0, 3], [0, 2], [0, 2], [1, 3]] if hind else [[0, 4], [0, 3], [0, 2], [0, 2], [0, 3]]
	else:
		rows = [[0, 3], [0, 2], [0, 2], [1, 2]] if hind else [[0, 3], [0, 2]]
	var n := bot - top
	for y in range(bot, top - 1, -1):
		var k := bot - y
		var r: Array = rows[mini(k, rows.size() - 1)]
		var sx: int = x + r[0] + roundi(dx * (1.0 - 0.5 * float(k) / float(maxi(n, 1))))
		for j in int(r[1]):
			var col: Color
			if near:
				col = l[3] if (j == 0 and k > 0) or (k == 1 and j == 1) else l[2]
			else:
				col = l[1] if k == 0 or j > 0 else l[2]
			L.set_pixel(sx + j, y, col)

## Lynx facing right (44x30 cell, origin (22, 27)): a compact cat, a round haunch and a deep chest on short
## thick legs with big paws, a black-tipped bob tail, a tawny-grey coat with dark spots, cream chest and
## beard ruff, black ear tufts. walk: 6 frames; idle: tail twitch, ear flick, blink.
static func _au_lynx(f: int, walk: bool) -> Image:
	var l := AU_LYNX
	var by: int = AU_BOB[f] if walk else 0
	var hb: int = AU_HBOB[f] if walk else 0
	var c := Px.img(44, 30)
	# the bob tail: a short thick stub off the rump with a black tip; idle twitches it up
	var t := Px.img(44, 30)
	var tw: int = 1 if (not walk and (f == 2 or f == 3)) else 0
	Chars._seg(t, Vector2(11.5, 14.5 + by), Vector2(8.0, 13.5 + by - tw), l[3], 3)
	Px.rect(t, 6, 12 + by - tw, 2, 3, l[0])
	var far := Px.img(44, 30)
	var near := Px.img(44, 30)
	# legs [far hind, far fore, near hind, near fore]: slim columns in two pairs (hind under the haunch, fore
	# under the chest) with a clear gap inside each pair and a wide one between the pairs; the far pair is a
	# tone darker and stands a pixel higher (further back)
	var lx := [15, 27, 11, 23]
	for i in 4:
		var pa := i == 0 or i == 3
		var dx: int = (AU_ADX[f] if pa else AU_BDX[f]) if walk else 0
		var lift: int = (AU_ALIFT[f] if pa else AU_BLIFT[f]) if walk else 0
		var fl := i < 2
		_au_lynx_leg(far if fl else near, lx[i], dx, 21 + by, (26 if fl else 27) - lift, i % 2 == 0, not fl, l)
	# body: round haunch, short tucked barrel, deep chest, a thick neck up to the head
	var b := Px.img(44, 30)
	Px.ellipse(b, 19.0, 17.0 + by, 6.5, 3.8, l[3])
	Px.ellipse(b, 14.0, 17.0 + by, 5.0, 5.0, l[3])
	Px.ellipse(b, 24.5, 17.5 + by, 5.0, 5.6, l[3])
	Chars._seg(b, Vector2(26.5, 15.0 + by), Vector2(30.0, 13.0 + by + hb), l[3], 5)
	Chars._shade_blob(b, 19.0, 14.5 + by, 12.5, 7.5, l, 1, 4, 0.45)
	# dark spots (3 px dots, darker still on shaded coat, only inside the coat), then the cream chest
	var spots := [Vector2i(12, 13), Vector2i(18, 14), Vector2i(23, 13), Vector2i(10, 16), Vector2i(15, 17),
		Vector2i(20, 16), Vector2i(25, 17), Vector2i(12, 19), Vector2i(17, 20), Vector2i(22, 19)]
	for k in spots.size():
		var sp: Vector2i = spots[k]
		var px: Array = [Vector2i(0, 0), Vector2i(1, 0), Vector2i(0, 1)] if k % 2 == 0 \
				else [Vector2i(0, 0), Vector2i(1, 0), Vector2i(1, 1)]
		for q: Vector2i in px:
			var x := sp.x + q.x
			var y := sp.y + q.y + by
			var cur := b.get_pixel(x, y)
			if cur.a < 0.5 or b.get_pixel(x, y - 1).a < 0.5 or b.get_pixel(x, y + 1).a < 0.5 \
					or b.get_pixel(x - 1, y).a < 0.5 or b.get_pixel(x + 1, y).a < 0.5 or cur == l[1]:
				continue
			b.set_pixel(x, y, l[0] if cur == l[2] else l[1])
	for y in range(16, 22):
		for x in range(27, 31):
			if b.get_pixel(x, y + by).a > 0.5 and not (x == 27 and y == 21):
				b.set_pixel(x, y + by, l[4])
	var hy := 12.0 + by + hb
	var iy := roundi(hy)
	var h := Px.img(44, 30)
	Px.ellipse(h, 31.5, hy, 4.0, 3.6, l[3])
	Px.ellipse(h, 34.0, hy + 1.3, 2.2, 1.8, l[3])
	Chars._shade_blob(h, 32.0, hy - 1.0, 6.0, 5.0, l, 1, 4, 0.5)
	# the cream ruff flares under the jaw to a point (the lynx's beard)
	for p: Vector2i in [Vector2i(29, 2), Vector2i(30, 3), Vector2i(31, 3), Vector2i(32, 2), Vector2i(33, 3),
			Vector2i(29, 3), Vector2i(30, 4), Vector2i(31, 4), Vector2i(32, 4), Vector2i(33, 4), Vector2i(31, 5)]:
		h.set_pixel(p.x, iy + p.y, l[4])
	h.set_pixel(28, iy + 2, l[1])
	h.set_pixel(28, iy + 1, l[1])
	var ef := 1 if (not walk and f == 4) else 0
	for e: Array in [[29, l[2]], [32, l[3]]]:
		var ex: int = e[0]
		Px.rect(h, ex, iy - 5 + ef, 2, 2, e[1])
		h.set_pixel(ex, iy - 6 + ef, l[0])
		h.set_pixel(ex, iy - 7 + ef, l[0])
	h.set_pixel(33, iy - 1, l[1] if (not walk and f == 3) else AU_PUMPKIN[4])
	h.set_pixel(36, iy + 1, P.INK)
	Chars._layer_on(c, t, l[0])
	Chars._layer_on(c, far, l[0])
	Chars._layer_on(c, b, l[0])
	Chars._layer_on(c, near, l[0])
	Chars._layer_on(c, h, l[0])
	Chars._ink(c)
	return c

## Falling leaves (64x64 tile, 12 frames at 8 fps, tiles and loops seamlessly): oak, maple and birch leaves
## drift down one tile per loop, swaying and tumbling (flat lit-top, tilted, edge-on, tilted back).
static func _au_fall(f: int, sd: int) -> Image:
	var im := Px.img(64, 64)
	var shapes := [
		[Vector2i(0, 0), Vector2i(1, 0), Vector2i(2, 0), Vector2i(0, 1), Vector2i(1, 1), Vector2i(2, 1)],
		[Vector2i(1, 0), Vector2i(2, 0), Vector2i(0, 1), Vector2i(1, 1), Vector2i(0, 2)],
		[Vector2i(0, 1), Vector2i(1, 1), Vector2i(2, 1)],
		[Vector2i(0, 0), Vector2i(1, 0), Vector2i(1, 1), Vector2i(2, 1), Vector2i(2, 2)],
	]
	var ramps := [AU_OAK, AU_MAPLE, AU_BIRCH]
	for i in 6:
		var x0 := Px.hash3(i, 0, sd) % 64
		var y0 := Px.hash3(i, 1, sd) % 64
		var ph := Px.rand01(i, 2, sd)
		var r: Array = ramps[i % 3]
		var u := float(f) / 12.0
		var x := x0 + roundi(3.0 * sin(TAU * (u + ph)))
		var y := y0 + roundi(u * 64.0)
		var sh: Array = shapes[(int(f / 3.0) + i) % 4]
		for k in sh.size():
			var p: Vector2i = sh[k]
			var col: Color = r[4] if p.y == 0 else (r[3] if p.x < 2 else r[2])
			if sh.size() == 3:
				col = r[3] if k == 0 else r[2]
			im.set_pixel(posmod(x + p.x, 64), posmod(y + p.y, 64), col)
	return im

## The autumn panel (PANEL CONTRACT in biomes_sample.gd): a clearing in the leaf fall (woods to the west,
## a mossy outcrop and the heath rise to the north, a tarn fed by a brook to the east, a pumpkin patch);
## under the clearing a showcase band with every pumpkin, coal and iron stage.
static func _autumn() -> Dictionary:
	var a := "bio/autumn/"
	var m := Hub.grid(".")
	for y in Hub.MAP_H:
		for x in Hub.MAP_W:
			if y < 3 + int(Px.noise(x, y, 83, 5.0) * 4.0):
				Hub.put(m, x, y, "h")
			elif Px.noise(x, y, 81, 4.5) > 0.58:
				Hub.put(m, x, y, "l")
	# the woods: a west stand, a north-east stand, a strip along the south edge
	for b: Array in [[4.5, 13.0, 4.5, 6.0], [27.5, 6.5, 4.0, 3.0], [6.0, 31.0, 5.0, 3.0], [17.0, 33.5, 4.0, 2.0]]:
		Hub.blob(m, b[0], b[1], b[2], b[3], "l", 84 + int(b[0]), 0.35)
	# outcrops
	for b: Array in [[3.5, 23.5, 2.4, 1.8], [29.0, 27.5, 2.2, 1.6], [10.0, 4.5, 2.0, 1.5]]:
		Hub.blob(m, b[0], b[1], b[2], b[3], "r", 90 + int(b[0]), 0.3)
	# a brook off the heath into the tarn east of the clearing, out again to the south edge; a woodland pond
	for y in Hub.MAP_H:
		if y > 16 and y < 23:
			continue
		var sc := 24.5 + 1.5 * sin(y * 0.4) if y <= 16 else 27.0 + 1.5 * sin((y - 23) * 0.35)
		var hw := 0.7 + 0.5 * Px.noise(0, y, 94, 3.0)
		for x in Hub.MAP_W:
			if absf(x + 0.5 - sc) < hw:
				Hub.put(m, x, y, "~")
	Hub.blob(m, 24.0, 19.5, 4.0, 3.6, "~", 95, 0.3)
	Hub.blob(m, 8.5, 9.5, 1.7, 1.2, "~", 96, 0.3)
	# shore round all water (rock keeps its own edge)
	var sh: Array = []
	for y in Hub.MAP_H:
		for x in Hub.MAP_W:
			var c: String = m[y][x]
			if c != "~" and c != "r" and (Hub.at(m, x + 1, y) == "~" or Hub.at(m, x - 1, y) == "~"
					or Hub.at(m, x, y + 1) == "~" or Hub.at(m, x, y - 1) == "~"):
				sh.append(Vector2i(x, y))
	for p: Vector2i in sh:
		Hub.put(m, p.x, p.y, "c")
	# the hand-laid scene (cols 12..19 x rows 14..21 = the 2x view)
	Hub.stamp(m, 11, 12, [
		"lllllllhhh",
		"lllllllrrh",
		"llllll.rrr",
		"lllll...rc",
		"llll....c~",
		"lll.....c~",
		"ll.....c~~",
		"l.FFF..c~~",
		".FFFF.c~~~",
		"......c~~~",
		"l.....cc~~",
		"ll.....c~~",
	])
	# the showcase band under the clearing: a pumpkin plot and an outcrop with the coal and iron stages
	Hub.fill_rect(m, 10, 24, 13, 25, "F")
	Hub.blob(m, 17.5, 25.3, 3.0, 1.7, "r", 97, 0.2)
	for x in range(14, 16):
		for y in range(24, 26):
			Hub.put(m, x, y, ".")
	var o: Array = []
	var over: Array = []
	# hand-laid
	for t in [["oak/1", 13.0, 13.8, true], ["maple/0", 14.5, 15.2, true], ["oak/0", 12.4, 16.4, false],
			["birch/1", 16.3, 14.5, false], ["birch/0", 11.8, 18.7, false], ["fir/1", 19.5, 14.3, false],
			["maple/1", 11.5, 22.7, true]]:
		o.append(Hub.obj(a + t[0], t[1], t[2], t[3], true))
	o.append(Hub.obj(a + "rock/0", 18.3, 15.0))
	o.append(Hub.obj(a + "rock/1", 18.9, 16.0))
	o.append(Hub.obj(a + "mushroom", 13.1, 16.6))
	o.append(Hub.obj(a + "hazel", 15.6, 16.4, false, true))
	o.append(Hub.obj(a + "log", 17.4, 17.1))
	o.append(Hub.obj(a + "stump", 16.6, 21.4))
	for p in [[17.2, 19.7], [14.6, 21.7], [16.0, 17.2], [12.9, 21.5], [18.2, 21.9]]:
		o.append(Hub.obj(a + "tuft/1", p[0], p[1], int(p[0] * 10.0) % 2 == 0, true))
	o.append(Hub.obj(a + "deer/idle", 15.9, 19.0))
	o.append(Hub.obj(a + "lynx/walk", 14.2, 17.9))
	for y in range(19, 21):
		for x in range(11, 21):
			if m[y][x] == "F":
				o.append(Hub.obj(a + "pumpkin/%d" % (2 if (x + y) % 3 == 0 else 3), x + 0.5, y + 0.85, (x + y) % 2 == 0, true))
	# showcase band: pumpkin stages 0..3 (a ripe row behind), coal stages 0..3, iron stages 0..3
	for i in 4:
		o.append(Hub.obj(a + "pumpkin/%d" % i, 10.5 + i, 24.85, false, true))
		o.append(Hub.obj(a + "pumpkin/%d" % [3, 2, 3, 3][i], 10.5 + i, 25.85, i % 2 == 1, true))
		o.append(Hub.obj(a + "coal/%d" % i, 15.6 + 1.05 * i, 24.6))
		o.append(Hub.obj(a + "iron/%d" % i, 15.6 + 1.05 * i, 25.9))
	o.append(Hub.obj(a + "lynx/idle", 8.6, 25.3))
	o.append(Hub.obj(a + "deer/walk", 22.3, 25.0, true))
	o.append(Hub.obj(a + "deer/idle", 22.8, 12.4, true))
	o.append(Hub.obj(a + "deer/walk", 6.5, 19.5))
	# the rest of the map (the scene and the band kept clear)
	var skip := Rect2i(320, 384, 400, 496)
	Hub.scatter(m, "l", [a + "oak/0", a + "oak/1", a + "maple/0", a + "maple/1", a + "birch/0", a + "birch/1",
		a + "fir/0"], 0.55, 101, o, true, skip)
	Hub.scatter(m, "h", [a + "fir/0", a + "fir/1", a + "fir/1"], 0.28, 102, o, true, skip)
	Hub.scatter(m, "h", [a + "tuft/0", a + "tuft/0", a + "rock/1"], 0.35, 103, o, true, skip, 24, 8)
	Hub.scatter(m, ".", [a + "birch/0", a + "oak/0", a + "maple/1"], 0.06, 104, o, true, skip)
	Hub.scatter(m, ".", [a + "tuft/1", a + "tuft/1", a + "tuft/0"], 0.3, 105, o, true, skip, 18, 8)
	Hub.scatter(m, "l", [a + "mushroom", a + "hazel", a + "log", a + "stump", a + "mushroom"], 0.14, 106, o,
		true, skip, 22, 8)
	Hub.scatter(m, "r", [a + "rock/0", a + "rock/1"], 0.4, 107, o, false, skip)
	Hub.scatter(m, "c", [a + "tuft/1"], 0.1, 108, o, true, skip, 20, 6)
	for d in [["coal/3", 2.6, 23.4], ["coal/2", 4.4, 24.2], ["iron/3", 28.6, 27.3], ["iron/1", 29.9, 28.0],
			["coal/1", 10.3, 4.5]]:
		o.append(Hub.obj(a + d[0], d[1], d[2]))
	_no_flip(o, ["rock/", "log", "stump", "coal/", "iron/"])
	# leaves falling over the whole map (the 64 px FX tile is seamless)
	for y in range(0, Hub.MAP_H * Hub.TILE, 64):
		for x in range(0, Hub.MAP_W * Hub.TILE, 64):
			over.append([a + "leaves", x, y, 0.5])
	return {"id": "autumn", "title": "Autumn woods", "tag": "start planet",
		"grounds": {
			".": ["autumn_meadow", 6.0, 6.0, 5.0, AU_GRASS[0]],
			"l": ["autumn_litter", 7.0, 5.0, 5.0, AU_LITTER[0]],
			"r": ["autumn_rock", 3.0, 4.0, 3.0, AU_ROCK[0]],
			"c": ["autumn_shore", 2.0, 3.0, 2.0, AU_SHORE[0]],
			"~": ["autumn_water", 0.0, 0.0, 0.0, AU_WATER[0]],
			"h": ["autumn_high", 8.0, 3.0, 3.0, AU_HEATH[0]],
			"F": ["farmland", 5.0, 2.0, 1.0, P.FARMLAND[0]],
		},
		"water": "~", "shallow": AU_WATER[3], "foam": AU_WATER[4],
		"map": Hub.rows(m), "objects": o, "over": over}

# ------------------------------------------------------------------------------------ end of AUTUMN


# ==================================================================================================
# BLOSSOM PRODUCTION (sub-lane blossom: edit only between this banner and "end of BLOSSOM").
# Helpers and consts here start with _bl_ / BL_ so the three regions never collide.
# ==================================================================================================

## Blossom highland (seed offsets 600-799): a green highland meadow under pink cherry and white plum
## orchards, pale granite ridges, dry-stone wheat terraces and a clear blue-green stream. The pinks stay
## dusky (violet shade, near-white tips) so they never go candy; every shadow is a cool grey-violet.
const BL_MEADOW := [Color("#25503f"), Color("#3a7448"), Color("#559a4e"), Color("#80b95a"), Color("#b8d878")]
const BL_ORCHARD := [Color("#2a3b33"), Color("#3d5640"), Color("#557548"), Color("#7a9456"), Color("#a6b56a")]
const BL_GRANITE := [Color("#4a4657"), Color("#6b6878"), Color("#8f8c98"), Color("#b5b1b8"), Color("#dbd6d6")]
const BL_TERRACE := [Color("#3d3340"), Color("#5e5058"), Color("#857265"), Color("#ab9a80"), Color("#d2c4a2")]
const BL_PEBBLE := [Color("#55505e"), Color("#7a7480"), Color("#a29a9e"), Color("#c6bdb5"), Color("#e8dfcf")]
const BL_BLOOM := [Color("#4f2d52"), Color("#8a4a73"), Color("#c67799"), Color("#eda7c0"), Color("#fcdbe4")]
const BL_PLUM := [Color("#584866"), Color("#8a7897"), Color("#bcaac3"), Color("#e6d6e2"), Color("#fff3f2")]
const BL_LEAF := [Color("#1f3f3a"), Color("#2d5e42"), Color("#437f49"), Color("#66a052"), Color("#9cc466")]
const BL_PINE := [Color("#16313a"), Color("#1e4a48"), Color("#2a6650"), Color("#438658"), Color("#74ad62")]
const BL_STREAM := [Color("#1d4a5a"), Color("#236e74"), Color("#2f9490"), Color("#52b8a6"), Color("#9ee0c8")]
const BL_STEM := [Color("#2f5a3a"), Color("#4f8a45"), Color("#7db552")]
const BL_IRON := [Color("#5a2a24"), Color("#8a4030"), Color("#b8653f"), Color("#d9925a")]
const BL_COAL := [Color("#1c1820"), Color("#2a2531"), Color("#3d3646"), Color("#5a5266"), Color("#8a83a0")]
const BL_IBEX := [Color("#3e2a26"), Color("#64463a"), Color("#8e6a4e"), Color("#b8936a"), Color("#dcc39a")]
const BL_HORN := [Color("#3a3036"), Color("#5e5258"), Color("#8a7c7a"), Color("#b8aa9e")]
const BL_LEOPARD := [Color("#4a4652"), Color("#726c78"), Color("#9d97a0"), Color("#c8c2c2"), Color("#ece6df")]
const BL_EYE := [Color("#d8b04a"), Color("#b4c47a")]
# 6-frame walk: pair A = near fore + far hind, pair B = far fore + near hind (foot dx, foot lift), body bob
const BL_ADX := [2, 1, -1, -2, -1, 1]
const BL_ALIFT := [0, 0, 0, 0, 1, 1]
const BL_BDX := [-2, -1, 1, 2, 1, -1]
const BL_BLIFT := [0, 1, 1, 0, 0, 0]
const BL_BOB := [0, -1, 0, 0, -1, 0]
const BL_HBOB := [0, 0, -1, 0, 0, -1]
const BL_SWING := [0, 1, 2, 2, 1, 0]

static func _build_blossom(s, seed: int) -> void:
	var sd := seed + 600
	s.add_ground("blossom_meadow", _bl_meadow(sd))
	s.add_ground("blossom_orchard", _bl_orchard(sd + 10))
	s.add_ground("blossom_granite", _bl_granite(sd + 20))
	s.add_ground("blossom_terrace", _bl_terrace(sd + 30))
	s.add_ground("blossom_pebble", _bl_pebble(sd + 40))
	s.add_ground("blossom_stream", _bl_stream(sd + 50))
	_bl_sprites(s, sd + 60)

## Trees (cherry, white plum, pine), flowering shrubs, tufts, rocks, wheat (4 stages), iron and coal
## (4 stages each), ibex (grazer), snow leopard (predator) and the falling-petal FX.
static func _bl_sprites(s, sd: int) -> void:
	var r := RandomNumberGenerator.new()
	for v in 2:
		r.seed = sd + v
		_add(s, "bio/blossom/cherry/%d" % v, _bl_cherry(r, v, sd + v))
		r.seed = sd + 2 + v
		_add(s, "bio/blossom/pine/%d" % v, _bl_pine(r, v, sd + 2 + v))
		_add(s, "bio/blossom/shrub/%d" % v, _bl_shrub(v, sd + 4 + v))
		_shadow(s, "bio/blossom/shrub/%d" % v, 12.0, 4.0, 1.0, 0.0)
		_add(s, "bio/blossom/rock/%d" % v, _bl_rock(v, sd + 6 + v))
		_shadow(s, "bio/blossom/rock/%d" % v, 11.0 + v * 2.0, 4.0, 3.0, 0.0)
		var tf := _tuft(v, [BL_MEADOW[4], BL_MEADOW[3], BL_MEADOW[2], BL_MEADOW[1]])
		s.add("bio/blossom/tuft/%d" % v, tf["img"], tf["origin"])
	r.seed = sd + 8
	_add(s, "bio/blossom/plum/0", _bl_plum(r, sd + 8))
	for st in 4:
		var w := _bl_wheat(st, sd + 10)
		s.add("bio/blossom/wheat/%d" % st, w, Vector2i(16, w.get_height() - 1))
		s.add("bio/blossom/iron/%d" % st, _bl_deposit(st, sd + 20, BL_IRON), Vector2i(16, 16))
		s.add("bio/blossom/coal/%d" % st, _bl_deposit(st, sd + 30, BL_COAL), Vector2i(16, 16))
	# creatures: alpine ibex (grazer) and snow leopard (predator), idle 5 fps and walk 10 fps, 6 frames each
	var iw: Array[Image] = []
	var ii: Array[Image] = []
	var lw: Array[Image] = []
	var li: Array[Image] = []
	for f in 6:
		iw.append(_bl_ibex(f, true))
		ii.append(_bl_ibex(f, false))
		lw.append(_bl_leopard(f, true))
		li.append(_bl_leopard(f, false))
	s.add_anim("bio/blossom/ibex/walk", iw, 10.0, true, Vector2i(22, 37))
	s.add_anim("bio/blossom/ibex/idle", ii, 5.0, true, Vector2i(22, 37))
	s.add_anim("bio/blossom/leopard/walk", lw, 10.0, true, Vector2i(28, 26))
	s.add_anim("bio/blossom/leopard/idle", li, 5.0, true, Vector2i(28, 26))
	var ish := Plants._shadow_sprite(12.0, 3.5, 0.0, 0.0)
	var lsh := Plants._shadow_sprite(15.0, 3.5, -2.0, 0.0)
	for a in ["walk", "idle"]:
		s.add("bio/blossom/ibex/%s.shadow" % a, ish["img"], ish["origin"])
		s.add("bio/blossom/leopard/%s.shadow" % a, lsh["img"], lsh["origin"])
	# ambient FX: cherry and plum petals drifting down over everything
	var pf: Array[Image] = []
	for f in 8:
		pf.append(_bl_petals(f, sd + 40))
	s.add_anim("bio/blossom/petals", pf, 6.0, true, Vector2i(0, 0))

## Cherry in full bloom: broad dusky-pink crown lit top-left (the brightest petals near white), a few
## fresh leaves peeking from the lower crown, dark bark trunk. v1 smaller and mirrored.
static func _bl_cherry(r: RandomNumberGenerator, v: int, sd: int) -> Dictionary:
	var c := Px.img(110, 110)
	var hw := (25.0 if v == 0 else 22.0) + r.randf_range(-1.0, 1.0)
	var hh := hw * r.randf_range(0.78, 0.84)
	var cx := 55.0
	var cy := 6.0 + hh
	var gy := int(cy + hh + 14.0 + r.randf_range(-1.0, 1.0))
	Plants._trunk(c, cx, int(cy), gy, 6.0, 10.0, r.randf_range(-2.0, 2.0), sd, int(cy + hh * 0.86) + 3)
	Plants._canopy(c, Plants.BROAD, cx, cy, hw, hh, BL_BLOOM, r, sd, 1.1, -1.1, v == 1,
		[BL_BLOOM[2], BL_BLOOM[3], BL_BLOOM[4], BL_PLUM[4]])
	_bl_leaves(c, cx, cy, hw, hh, sd, [BL_BLOOM[1], BL_BLOOM[2]])
	var t := Plants._finish(c, Vector2i(int(cx), gy), SWAY)
	t["sh"] = [hw, hw * 0.42, hw * 0.35, 1.0]
	return t

## A few two-pixel fresh leaves on the crown's lower half, only over its shaded tones (`under`).
static func _bl_leaves(c: Image, cx: float, cy: float, hw: float, hh: float, sd: int, under: Array) -> void:
	for i in 26:
		var lx := roundi(cx + (Px.rand01(i, 0, sd + 9) - 0.5) * hw * 1.7)
		var ly := roundi(cy + (Px.rand01(i, 1, sd + 9) * 0.85 - 0.1) * hh)
		if Px.get_a(c, lx, ly) < 0.5 or Px.get_a(c, lx + 1, ly) < 0.5:
			continue
		var u := c.get_pixel(lx, ly)
		if not (u.is_equal_approx(under[0]) or u.is_equal_approx(under[1])):
			continue
		c.set_pixel(lx, ly, BL_LEAF[3])
		c.set_pixel(lx + 1, ly, BL_LEAF[2])

## White plum: a tall oval crown of violet-white blossom with pink-eyed flowers, firmly shaded on the
## right, a little leaf showing low down.
static func _bl_plum(r: RandomNumberGenerator, sd: int) -> Dictionary:
	var c := Px.img(110, 130)
	var hw := 16.5 + r.randf_range(-1.0, 1.0)
	var hh := 27.0 + r.randf_range(-1.0, 1.0)
	var cx := 55.0
	var cy := 7.0 + hh
	var gy := int(cy + hh + 12.0)
	Plants._trunk(c, cx, int(cy), gy, 6.0, 10.0, r.randf_range(-1.0, 1.0), sd, int(cy + hh * 0.86) + 3)
	Plants._canopy(c, Plants.TALL, cx, cy, hw, hh, BL_PLUM, r, sd, 0.9, -1.2, false,
		[BL_PLUM[2], BL_BLOOM[3], BL_PLUM[4], BL_BLOOM[4]])
	_bl_leaves(c, cx, cy, hw, hh, sd, [BL_PLUM[1], BL_PLUM[2]])
	var t := Plants._finish(c, Vector2i(int(cx), gy), SWAY)
	t["sh"] = [hw * 1.1, hw * 0.5, hw * 0.4, 1.0]
	return t

## Highland pine: stacked dark blue-green tiers lit top-left on a short trunk. v1 taller, slimmer.
static func _bl_pine(r: RandomNumberGenerator, v: int, sd: int) -> Dictionary:
	var c := Px.img(110, 130)
	var tiers := 4 + v
	var hw := 20.0 + r.randf_range(-1.0, 1.0) - v * 3.0
	var ch := 64.0 + r.randf_range(-2.0, 2.0) + v * 6.0
	var cx := 55.0
	var top := 4.0
	var gy := int(top + ch + 9.0)
	Plants._trunk(c, cx, int(top + ch * 0.6), gy, 5.0, 9.0, 0.0, sd, int(top + ch) + 2)
	var tl := ch / tiers
	for k in range(tiers - 1, -1, -1):
		var yb := top + tl * (k + 1)
		var yt := top if k == 0 else yb - tl * 1.75
		var wb := hw * (0.4 + 0.6 * float(k + 1) / tiers)
		var bias := lerpf(2.1, -1.0, float(k) / float(maxi(tiers - 1, 1)))
		Plants._tier(c, cx, yt, yb, wb, BL_PINE, bias, sd + k, true)
		Plants._tier(c, cx, yt, yb, wb, BL_PINE, bias, sd + k, false)
	c.set_pixel(int(cx), int(top) - 1, BL_PINE[4])
	c.set_pixel(int(cx), int(top) - 2, BL_PINE[3])
	var t := Plants._finish(c, Vector2i(int(cx), gy), SWAY)
	t["sh"] = [hw * 0.95, hw * 0.4, hw * 0.3, 1.0]
	return t

## Flowering shrub (40x34 work canvas): three fresh-leaf lobes, a dark seam over each front lobe, and
## blossom clusters (v0 cherry pink, v1 white plum), brighter on the lit top.
static func _bl_shrub(v: int, sd: int) -> Dictionary:
	var c := Px.img(40, 34)
	var fl: Array = BL_BLOOM if v == 0 else BL_PLUM
	var lobes := [[19.5, 15.0, 10.0, 8.5], [12.5, 21.0, 9.0, 7.5], [27.0, 21.5, 9.5, 7.0]]
	for k in lobes.size():
		var lb: Array = lobes[k]
		if k > 0:
			Plants._clump(c, lb[0], lb[1] - 1.0, lb[2], lb[3], BL_LEAF, 0.0, sd + k, BL_LEAF[1], true)
		Plants._clump(c, lb[0], lb[1], lb[2], lb[3], BL_LEAF, 0.6 - k * 0.4, sd + k)
	for i in 14:
		var fx := 4 + Px.hash3(i, 0, sd) % 31
		var fy := 7 + Px.hash3(i, 1, sd) % 20
		if Px.get_a(c, fx, fy) < 0.5 or Px.get_a(c, fx + 1, fy + 1) < 0.5:
			continue
		var o := 1 if fy < 17 else 0
		Px.tint(c, fx, fy, fl[3 + o])
		Px.tint(c, fx + 1, fy, fl[2 + o])
		Px.tint(c, fx, fy + 1, fl[2 + o])
		Px.tint(c, fx + 1, fy + 1, fl[1 + o])
	return _fin(c, Vector2i(20, c.get_used_rect().end.y - 1))

## Granite boulder with a moss cap on the lit shoulder and a few fallen petals; v1 bigger with a
## small stone at its foot.
static func _bl_rock(v: int, sd: int) -> Dictionary:
	var c := Px.img(48, 36)
	var rx := 10.5 + v * 2.0
	var ry := 8.0 + v * 1.5
	_rock(c, 22.0, 30.0, rx, ry, sd, BL_GRANITE)
	if v == 1:
		var L := Px.img(48, 36)
		_rock(L, 34.0, 32.0, 4.5, 3.5, sd + 5, BL_GRANITE)
		Chars._layer_on(c, L, BL_GRANITE[0])
	var mx := 22.0 - rx * 0.3
	var my := 30.0 - ry * 1.6
	Plants._clump(c, mx + 1.0, my + 1.0, rx * 0.55, 2.0, BL_LEAF, 0.0, sd, BL_LEAF[1], true, 3.0)
	Plants._clump(c, mx, my, rx * 0.55, 2.0, BL_LEAF, 1.0, sd + 1, CLEAR, true, 3.0, 0.0)
	for i in 3:
		var px := roundi(22.0 + (Px.rand01(i, 0, sd) - 0.3) * rx)
		var py := roundi(30.0 - ry * (1.2 + Px.rand01(i, 1, sd) * 0.4))
		Px.tint(c, px, py, BL_BLOOM[4] if i != 1 else BL_BLOOM[3])
	return _fin(c, Vector2i(22, 30))

## Terrace wheat patch (32 px wide, 4 staggered rows of 5 plants on hoed mounds). 0: sprouts, 1: leafy
## tufts (a stray petal on the soil), 2: green ears, 3: heavy gold ears nodding right.
static func _bl_wheat(st: int, sd: int) -> Image:
	var h: int = [28, 32, 38, 39][st]
	var im := Px.img(32, h)
	for row in 4:
		var by := h - 25 + row * 8
		var off := 4 if row % 2 == 1 else 0
		for k in 5:
			var bx := off + k * 8 - 4
			var hs := Px.hash3(sd, row, k)
			if st <= 1:
				for x in range(bx - 2, bx + 3):
					Px.put(im, x, by, BL_TERRACE[3] if x == bx - 1 else BL_TERRACE[1])
				if hs % 4 == 0:
					Px.put(im, bx + 3, by, BL_BLOOM[3])
			if st == 0:
				Px.put(im, bx, by - 1, BL_STEM[1])
				Px.put(im, bx, by - 2, BL_STEM[2])
				Px.put(im, bx - 1 + (hs & 1) * 2, by - 3, BL_STEM[2])
			elif st == 1:
				for p: Array in [[-1, 6, 2], [2, 6, 2], [-1, 5, 2], [1, 5, 1], [2, 5, 1], [0, 4, 2], [1, 4, 1],
						[-1, 3, 1], [0, 3, 2], [1, 3, 1], [2, 3, 0], [0, 2, 1], [1, 2, 0], [0, 1, 1], [1, 1, 0]]:
					Px.put(im, bx + int(p[0]) - (hs & 1), by - int(p[1]), BL_STEM[p[2]])
			else:
				_bl_sheaf(im, bx, by, hs, st == 3)
	Plants._outline(im)
	return im

## One wheat bunch: three 2 px ears on stalks bundled at the mound. Green: upright, tips turning gold,
## two leaves. Ripe: gold, nodding right, each ear with an awn.
static func _bl_sheaf(im: Image, x: int, by: int, hs: int, ripe: bool) -> void:
	var lit: Color = P.WHEAT[3] if ripe else BL_STEM[2]
	var mid: Color = P.WHEAT[2] if ripe else BL_STEM[1]
	var dk: Color = P.WHEAT[1] if ripe else BL_STEM[0]
	var tops := [by - 10 - (hs & 1), by - 12, by - 10 - ((hs >> 1) & 1)]
	for e in 3:
		var ex: int = x - 3 + e * 3
		var et: int = tops[e]
		Px.line(im, ex, et + 5, x, by - 1, P.WHEAT[1] if ripe else BL_STEM[1])
		for rr in 5:
			var nod := 1 if ripe and rr < 2 else 0
			Px.put(im, ex + nod, et + rr, lit if rr < 4 else mid)
			Px.put(im, ex + 1 + nod, et + rr, mid if rr < 3 else dk)
		if ripe:
			Px.put(im, ex + 2, et - 1, P.WHEAT[3])
		else:
			Px.put(im, ex, et - 1, P.WHEAT[2])
	if not ripe:
		Px.put(im, x - 2, by - 4, BL_STEM[2])
		Px.put(im, x - 1, by - 3, BL_STEM[1])
		Px.put(im, x + 2, by - 5, BL_STEM[2])
		Px.put(im, x + 1, by - 4, BL_STEM[1])

## Deposit stages (32x32): [cx, ground y, rx, ry] granite chunks; 0 = full outcrop .. 3 = rubble.
const BL_DEP_STAGES := [
	[[16.0, 25.0, 7.5, 7.0], [8.0, 27.0, 4.5, 4.0], [24.5, 27.0, 5.0, 4.5]],
	[[15.0, 25.0, 7.0, 6.5], [23.5, 27.0, 4.5, 4.0]],
	[[16.0, 26.0, 7.0, 6.0], [8.5, 27.5, 3.2, 2.6]],
	[[10.5, 27.0, 3.6, 3.0], [16.5, 26.0, 4.2, 3.6], [22.5, 27.5, 3.6, 3.0], [17.0, 29.0, 2.6, 2.0]]]

## Iron: granite chunks studded with rust-orange ore (every chunk shows ore). Coal: near-black lumps
## with bright glints on the lit facets. Chunks shrink stage by stage; stages 0-1 keep a moss cap with
## a fallen petal.
static func _bl_deposit(st: int, sd: int, ore: Array) -> Image:
	var coal := ore == BL_COAL
	var base: Array = BL_COAL if coal else BL_GRANITE
	var c := Px.img(32, 32)
	var chunks: Array = (BL_DEP_STAGES[st] as Array).duplicate()
	chunks.sort_custom(func(a: Array, b: Array) -> bool: return a[1] < b[1])
	for k in chunks.size():
		var ch: Array = chunks[k]
		var cx: float = ch[0]
		var gy: float = ch[1]
		var rx: float = ch[2]
		var ry: float = ch[3]
		var L := Px.img(32, 32)
		_rock(L, cx, gy, rx, ry, sd + k * 7, base)
		var cy := gy - ry * 0.8
		if coal:
			for i in int(rx * ry * 0.12) + 2:
				var gx := roundi(cx + (Px.rand01(k, i, sd + 3) - 0.7) * rx * 1.1)
				var gy2 := roundi(cy + (Px.rand01(k, i, sd + 4) - 0.75) * ry * 1.1)
				Px.tint(L, gx, gy2, BL_COAL[4])
				Px.tint(L, gx + 1, gy2, BL_COAL[3])
		else:
			Px.tint(L, roundi(cx), roundi(cy), ore[3])
			Px.tint(L, roundi(cx) + 1, roundi(cy), ore[2])
			Px.tint(L, roundi(cx), roundi(cy) + 1, ore[1])
			for i in int(rx * ry * 0.3) + 1:
				var nx := roundi(cx + (Px.rand01(k, i, sd + 3) - 0.55) * rx * 1.2)
				var ny := roundi(cy + (Px.rand01(k, i, sd + 4) - 0.55) * ry * 1.2)
				var tone := 1 + Px.hash3(k, i, sd + 5) % (ore.size() - 1)
				Px.tint(L, nx, ny, ore[tone])
				Px.tint(L, nx + 1, ny, ore[tone - 1])
				Px.tint(L, nx, ny + 1, ore[0])
		Chars._layer_on(c, L, base[0])
	if st < 2:
		var mc: Array = BL_DEP_STAGES[st][0]
		var mx: float = mc[0] - 2.0
		var my: float = mc[1] - mc[3] * 1.6
		Plants._clump(c, mx + 1.0, my + 1.0, 4.5, 1.8, BL_LEAF, 0.0, sd, BL_LEAF[1], true, 3.0)
		Plants._clump(c, mx, my, 4.5, 1.8, BL_LEAF, 1.0, sd + 1, CLEAR, true, 3.0, 0.0)
		var lx := int(mc[0]) + 3
		var ly := int(my) + 1
		if Px.get_a(c, lx, ly) > 0.5:
			c.set_pixel(lx, ly, BL_BLOOM[4])
			Px.tint(c, lx + 1, ly, BL_BLOOM[3])
	Chars._ink(c)
	return c

## Four legs on two layers ([far hind, far fore, near hind, near fore]); each leg hangs from its hip
## and the walk swings the foot (diagonal pairs), lifting it on the forward stroke.
static func _bl_legs(far: Image, near: Image, lx: Array, top: int, bot: int, w: int, ramp: Array,
		foot: Color, f: int, walk: bool) -> void:
	for i in 4:
		var pa := i == 0 or i == 3
		var dx := 0
		var lift := 0
		if walk:
			dx = BL_ADX[f] if pa else BL_BDX[f]
			lift = BL_ALIFT[f] if pa else BL_BLIFT[f]
		var x: int = lx[i]
		var L := far if i < 2 else near
		var d := 0 if i < 2 else 1
		var fb := bot - lift
		for y in range(top, fb):
			var xo := x + roundi(dx * float(y - top) / float(maxi(fb - top, 1)))
			Px.rect(L, xo, y, w, 1, ramp[d])
			Px.put(L, xo, y, ramp[d + 1])
		Px.rect(L, x + dx, fb, w + 1, 1, foot)

## Alpine ibex facing right (44x40 cell, origin (22, 37)): stocky tawny-brown body lit top-left, pale
## belly line, dark legs and hooves, a goat beard and great ridged scimitar horns sweeping back.
## walk: 6 frames; idle: dips the head, flicks an ear and the tail, blinks.
static func _bl_ibex(f: int, walk: bool) -> Image:
	var d := BL_IBEX
	var by: int = BL_BOB[f] if walk else 0
	var hb: int = BL_HBOB[f] if walk else [0, 0, 1, 1, 1, 0][f]
	var c := Px.img(44, 40)
	var t := Px.img(44, 40)
	var tw: int = 1 if (not walk and (f == 2 or f == 3)) else 0
	Px.rect(t, 8, 18 + by - tw, 2, 3, d[1])
	t.set_pixel(8, 18 + by - tw, d[0])
	var far := Px.img(44, 40)
	var near := Px.img(44, 40)
	_bl_legs(far, near, [16, 28, 13, 30], 25 + by, 37, 2, [d[1], d[2], d[3]], d[0], f, walk)
	var b := Px.img(44, 40)
	Px.ellipse(b, 20.5, 23.5 + by, 9.5, 5.0, d[3])
	Px.ellipse(b, 13.5, 22.5 + by, 5.0, 5.2, d[3])
	Px.ellipse(b, 27.5, 22.5 + by, 5.2, 5.8, d[3])
	Chars._seg(b, Vector2(28.5, 20.0 + by), Vector2(31.5, 14.0 + by + hb), d[3], 4)
	Chars._shade_blob(b, 21.0, 19.0 + by, 14.0, 9.0, d, 1, 4, 0.4)
	for x in range(15, 27):
		for y in range(31 + by, 24 + by, -1):
			if Px.get_a(b, x, y) > 0.5:
				b.set_pixel(x, y, d[3])
				break
	var hy := 13.0 + by + hb
	var iy := roundi(hy)
	var h := Px.img(44, 40)
	Px.ellipse(h, 33.5, hy, 3.4, 2.8, d[3])
	Px.ellipse(h, 37.0, hy + 1.5, 2.3, 1.6, d[3])
	Chars._shade_blob(h, 34.0, hy - 1.0, 5.5, 4.0, d, 1, 4, 0.5)
	h.set_pixel(36, iy + 3, d[1])
	h.set_pixel(37, iy + 3, d[1])
	h.set_pixel(36, iy + 4, d[0])
	var ef := 1 if (not walk and f == 4) else 0
	Px.rect(h, 29, iy - 1 + ef, 2, 2, d[2])
	h.set_pixel(29, iy - 1 + ef, d[3])
	h.set_pixel(34, iy - 1, d[2] if (not walk and f == 5) else P.INK)
	h.set_pixel(39, iy + 1, P.INK)
	var a := Px.img(44, 40)
	var ht := float(iy - 2)
	var pts := [Vector2(33.0, ht), Vector2(32.0, ht - 3.0), Vector2(30.0, ht - 5.5), Vector2(27.0, ht - 7.0),
		Vector2(24.5, ht - 6.5), Vector2(23.0, ht - 5.0)]
	for k in pts.size() - 1:
		Chars._seg(a, pts[k], pts[k + 1], BL_HORN[2], 3 if k < 2 else (2 if k < 4 else 1))
	Chars._shade_blob(a, 28.0, ht - 6.0, 7.0, 5.0, BL_HORN, 1, 3, 0.4)
	var ctr := Vector2(28.0, ht - 1.5)
	for k in 7:
		var p: Vector2 = (pts[mini(k >> 1, 4)] as Vector2).lerp(pts[mini((k >> 1) + 1, 5)], 0.5 * (k % 2))
		var n := (p - ctr).normalized()
		Px.tint(a, roundi(p.x + n.x), roundi(p.y + n.y), BL_HORN[3])
	Chars._layer_on(c, t, d[0])
	Chars._layer_on(c, far, d[0])
	Chars._layer_on(c, b, d[0])
	Chars._layer_on(c, near, d[0])
	Chars._layer_on(c, h, d[0])
	Chars._layer_on(c, a, BL_HORN[0])
	Chars._ink(c)
	return c

## Snow leopard facing right (56x30 cell, origin (28, 26)): a long low-slung big cat on short sturdy
## shaded legs with big pale paws, smoky coat lit top-left (shadowed underside) with bold dark open rosettes, a raised head with round dark-backed
## ears and a pale green eye, and the long thick ringed tail sweeping low, curling up at the dark tip.
## walk: 6 frames (stride, tail tip swings); idle: tail sway, head dip, ear flick, blink.
static func _bl_leopard(f: int, walk: bool) -> Image:
	var l := BL_LEOPARD
	var by: int = BL_BOB[f] if walk else 0
	var hb: int = BL_HBOB[f] if walk else [0, 0, 1, 1, 1, 0][f]
	var sw: int = BL_SWING[f] if walk else [0, 0, 1, 2, 1, 0][f]
	var c := Px.img(56, 30)
	var t := Px.img(56, 30)
	var tp := [Vector2(14.0, 13.5 + by), Vector2(10.0, 16.5 + by), Vector2(7.0, 20.5 + by),
		Vector2(4.0, 22.5 + by), Vector2(2.0, 20.0 + by - sw), Vector2(2.5, 16.0 + by - sw)]
	for k in tp.size() - 1:
		Chars._seg(t, tp[k], tp[k + 1], l[3], 4 if k < 3 else 3)
	Chars._shade_blob(t, 8.0, 14.0 + by, 10.0, 9.0, l, 2, 4, 0.5)
	for k in [1, 2, 3]:
		var q: Vector2 = (tp[k] as Vector2).lerp(tp[k + 1], 0.5)
		var dv := ((tp[k + 1] as Vector2) - (tp[k] as Vector2)).normalized()
		for j in range(-3, 4):
			Px.tint(t, roundi(q.x - dv.y * j), roundi(q.y + dv.x * j), l[0])
	var tip: Vector2 = tp[5]
	for o: Vector2i in [Vector2i(0, 0), Vector2i(1, 0), Vector2i(0, -1), Vector2i(1, -1), Vector2i(0, 1)]:
		Px.tint(t, roundi(tip.x) + o.x, roundi(tip.y) + o.y, l[0])
	var far := Px.img(56, 30)
	var near := Px.img(56, 30)
	_bl_legs(far, near, [19, 34, 15, 31], 17 + by, 26, 3, [l[1], l[2], l[3]], l[3], f, walk)
	for p: Vector2i in [Vector2i(16, 22), Vector2i(17, 24), Vector2i(32, 22), Vector2i(33, 24)]:
		Px.tint(near, p.x, p.y + by, l[0])
	var b := Px.img(56, 30)
	Px.ellipse(b, 24.5, 15.5 + by, 10.5, 4.3, l[3])
	Px.ellipse(b, 16.5, 15.0 + by, 5.4, 5.0, l[3])
	Px.ellipse(b, 32.0, 15.0 + by, 5.0, 5.0, l[3])
	Chars._seg(b, Vector2(33.0, 13.0 + by), Vector2(38.5, 11.0 + by + hb), l[3], 5)
	Chars._shade_blob(b, 24.5, 12.0 + by, 16.0, 8.0, l, 2, 4, 0.45)
	for x in range(13, 37):
		for y in range(21 + by, 13 + by, -1):
			if Px.get_a(b, x, y) > 0.5:
				b.set_pixel(x, y, l[2])
				break
	for q: Vector2i in [Vector2i(13, 10), Vector2i(18, 11), Vector2i(23, 10), Vector2i(28, 11), Vector2i(16, 14),
			Vector2i(21, 14), Vector2i(26, 14), Vector2i(31, 13), Vector2i(34, 9)]:
		var qy := q.y + 2 + by
		for o: Vector2i in [Vector2i(1, -1), Vector2i(0, 0), Vector2i(2, 0), Vector2i(1, 1)]:
			Px.tint(b, q.x + o.x, qy + o.y, l[0])
		Px.tint(b, q.x + 1, qy, l[2])
	var hy := 11.0 + by + hb
	var iy := roundi(hy)
	var h := Px.img(56, 30)
	Px.ellipse(h, 41.0, hy, 4.0, 3.5, l[3])
	Px.ellipse(h, 44.6, hy + 1.3, 2.3, 1.9, l[3])
	var ef := 1 if (not walk and f == 4) else 0
	for e: Array in [[37, 0, l[1]], [40, ef, l[3]]]:
		var ex: int = e[0]
		var ey: int = iy - 6 + int(e[1])
		Px.rect(h, ex, ey + 1, 3, 2, e[2])
		h.set_pixel(ex + 1, ey, e[2])
	Chars._shade_blob(h, 41.0, hy - 1.5, 6.0, 5.5, l, 2, 4, 0.5)
	h.set_pixel(41, iy - 6 + ef, l[0])
	h.set_pixel(41, iy - 4 + ef, l[1])
	for p: Vector2i in [Vector2i(39, -2), Vector2i(41, -3), Vector2i(38, 0), Vector2i(40, 1)]:
		Px.tint(h, p.x, iy + p.y, l[1])
	for p: Vector2i in [Vector2i(44, 1), Vector2i(45, 1), Vector2i(44, 2)]:
		Px.tint(h, p.x, iy + p.y, l[4])
	h.set_pixel(42, iy - 2, l[1])
	h.set_pixel(43, iy - 2, l[1])
	h.set_pixel(43, iy - 1, l[1] if (not walk and f == 5) else BL_EYE[1])
	h.set_pixel(46, iy + 1, P.INK)
	Px.tint(h, 45, iy + 2, l[1])
	Chars._layer_on(c, t, l[0])
	Chars._layer_on(c, far, l[0])
	Chars._layer_on(c, b, l[0])
	Chars._layer_on(c, near, l[0])
	Chars._layer_on(c, h, l[0])
	Chars._ink(c)
	return c

## Falling petals (64x64 tile, 8 frames at 6 fps, tiles and loops seamlessly): cherry and plum petals
## drift down one tile per loop, fluttering side to side and turning (flat, tilted, edge-on).
static func _bl_petals(f: int, sd: int) -> Image:
	var im := Px.img(64, 64)
	var shapes := [
		[Vector2i(0, 0), Vector2i(1, 0), Vector2i(0, 1)],
		[Vector2i(0, 0), Vector2i(1, 1)],
		[Vector2i(0, 0), Vector2i(1, 0)],
		[Vector2i(1, 0), Vector2i(0, 1), Vector2i(1, 1)],
	]
	for i in 14:
		var x0 := Px.hash3(i, 0, sd) % 64
		var y0 := Px.hash3(i, 1, sd) % 64
		var ph := Px.rand01(i, 2, sd)
		var u := float(f) / 8.0
		var x := x0 + roundi(2.5 * sin(TAU * (u + ph)))
		var y := y0 + f * 8
		var sh: Array = shapes[(int(f / 2.0) + i) % 4]
		var lit: Color = BL_PLUM[4] if i % 3 == 0 else BL_BLOOM[4]
		var mid: Color = BL_PLUM[3] if i % 3 == 0 else BL_BLOOM[3]
		for k in sh.size():
			var p: Vector2i = sh[k]
			im.set_pixel(posmod(x + p.x, 64), posmod(y + p.y, 64), lit if k == 0 else mid)
	return im

# --- Blossom grounds (64x64, tile seamlessly: periodic noise, wrapped stamps; lit from the top-left) ---

## Wrapped ground write.
static func _bl_px(im: Image, x: int, y: int, c: Color) -> void:
	im.set_pixel(posmod(x, N), posmod(y, N), c)

## ramp[lo..hi] picked from t (0..1) through a 2x2 ordered dither, so tone edges read as pixel texture.
static func _bl_tone(ramp: Array, lo: int, hi: int, t: float, x: int, y: int) -> Color:
	var b: float = [0.0, 0.5, 0.75, 0.25][(x & 1) + (y & 1) * 2]
	var i := lo + floori(clampf(t, 0.0, 0.999) * (hi - lo + 1) + (b - 0.375) * 0.6)
	return ramp[clampi(i, lo, hi)]

## A fallen petal (2-3 px, pale tip): pink cherry, or white plum every third k.
static func _bl_petal(im: Image, x: int, y: int, k: int) -> void:
	var r: Array = BL_PLUM if k % 3 == 2 else BL_BLOOM
	_bl_px(im, x, y, r[3])
	_bl_px(im, x + 1, y, r[4])
	if k % 2 == 0:
		_bl_px(im, x, y + 1, r[2])

## Grass blades: dark root, mid stem, lit tip (only rooted on rows rows.x..rows.y-1).
static func _bl_blades(im: Image, n: int, sd: int, ramp: Array, rows: Vector2i = Vector2i(0, N)) -> void:
	for i in n:
		var x := Px.hash3(i, sd, 2) % N
		var y := Px.hash3(i, sd, 3) % N
		if y < rows.x or y >= rows.y:
			continue
		var h := 2 + Px.hash3(i, sd, 4) % 3
		var lean := 1 if Px.rand01(i, sd, 5) < 0.35 else 0
		_bl_px(im, x, y, ramp[1])
		for k in range(1, h + 1):
			_bl_px(im, x + (lean if k == h else 0), y - k, ramp[4] if k == h else ramp[3])

## Highland meadow: rolling green tones, blades, petals blown in from the orchards, white clover.
## The tile repeats across whole hillsides, so the broad 16 px octave is kept weak and the octave seeds
## (sd+3/+4/+6) are ones whose column and row means stay flat (no light stripe every 64 px).
static func _bl_meadow(sd: int) -> Image:
	var im := Px.img(N, N)
	for y in N:
		for x in N:
			var t := Px.noise(x, y, sd + 3, 16.0, N) * 0.3 + Px.noise(x, y, sd + 4, 8.0, N) * 0.45 \
					+ Px.noise(x, y, sd + 6, 4.0, N) * 0.25
			im.set_pixel(x, y, _bl_tone(BL_MEADOW, 2, 3, (t - 0.25) * 1.5, x, y))
	_bl_blades(im, 80, sd + 2, BL_MEADOW)
	for i in 6:
		_bl_petal(im, Px.hash3(i, sd, 7), Px.hash3(i, sd, 8), i)
	for i in 3:
		var x := Px.hash3(i, sd, 9)
		var y := Px.hash3(i, sd, 10)
		_bl_px(im, x, y, BL_PLUM[4])
		_bl_px(im, x + 1, y + 1, BL_PLUM[3])
		_bl_px(im, x - 1, y + 1, BL_PLUM[3])
		_bl_px(im, x, y + 2, BL_MEADOW[1])
	return im

## Orchard floor: darker turf in cool canopy dapple, drifts of fallen pink and white petals.
static func _bl_orchard(sd: int) -> Image:
	var im := Px.img(N, N)
	for y in N:
		for x in N:
			var t := Px.noise(x, y, sd, 16.0, N) * 0.6 + Px.noise(x, y, sd + 1, 8.0, N) * 0.4
			var dap := Px.noise(x, y, sd + 2, 32.0, N)
			im.set_pixel(x, y, _bl_tone(BL_ORCHARD, 0 if dap < 0.38 else 1, 3, (t - 0.22) * 1.6, x, y))
	_bl_blades(im, 45, sd + 3, BL_ORCHARD)
	for i in 90:
		var x := Px.hash3(i, sd, 4) % N
		var y := Px.hash3(i, sd, 5) % N
		if i < 12 or Px.noise(x, y, sd + 6, 16.0, N) > 0.55:
			_bl_petal(im, x, y, i)
	return im

## Pale granite: warped slabs split by thin dark joints, a lit lip on each slab's top-left edge, a
## shaded one bottom-right, feldspar speckle and moss in the joints.
static func _bl_granite(sd: int) -> Image:
	var im := Px.img(N, N)
	var crack := PackedByteArray()
	crack.resize(N * N)
	var ids := PackedInt32Array()
	ids.resize(N * N)
	for y in N:
		for x in N:
			var c := _wcells(x, y, 4, sd, 10.0)
			crack[y * N + x] = 1 if c.y < 1.3 else 0
			ids[y * N + x] = int(c.z)
	for y in N:
		for x in N:
			var i := y * N + x
			if crack[i] == 1:
				im.set_pixel(x, y, BL_GRANITE[0])
				continue
			var lit := crack[posmod(y - 1, N) * N + x] == 1 or crack[y * N + posmod(x - 1, N)] == 1
			var dim := crack[posmod(y + 1, N) * N + x] == 1 or crack[y * N + posmod(x + 1, N)] == 1
			var base := 2 if ids[i] % 3 == 0 else 3
			var c: Color = BL_GRANITE[base - (1 if Px.noise(x, y, sd + 3, 8.0, N) < 0.32 else 0)]
			var sp := Px.rand01(x, y, sd + 4)
			if lit:
				c = BL_GRANITE[4]
			elif dim:
				c = BL_GRANITE[1]
			elif sp < 0.04:
				c = BL_GRANITE[1]
			elif sp > 0.97:
				c = BL_GRANITE[4]
			im.set_pixel(x, y, c)
	for i in 40:
		var x := Px.hash3(i, sd, 5) % N
		var y := Px.hash3(i, sd, 6) % N
		if crack[y * N + x] == 1:
			_bl_px(im, x, y, BL_MEADOW[2])
			_bl_px(im, x + 1, y, BL_MEADOW[3] if i % 2 == 0 else BL_MEADOW[1])
	for i in 3:
		_bl_petal(im, Px.hash3(i, sd, 7), Px.hash3(i, sd, 8), i)
	return im

## Dry-stone terraces: two turf steps per tile, each held by a two-course wall of laid stones (lit
## tops, dark joints) under a pale coping, casting a cool shadow onto the turf below.
static func _bl_terrace(sd: int) -> Image:
	var im := Px.img(N, N)
	for y in N:
		for x in N:
			var w := int((Px.noise(x, 0, sd + 5, 16.0, N) - 0.5) * 3.0)
			var v := posmod(y + w, 32)
			var band := (y + w - v) / 32
			var c: Color
			if v < 21:
				var t := Px.noise(x, y, sd, 16.0, N) * 0.7 + Px.noise(x, y, sd + 1, 4.0, N) * 0.3
				c = _bl_tone(BL_MEADOW, 1, 3, (t - 0.22) * 1.6 + (0.3 if v >= 18 else 0.0), x, y)
				if v == 0 and (x & 1) == 0:
					c = BL_MEADOW[1]
			elif v == 21:
				c = BL_TERRACE[4] if Px.rand01(x, band, sd + 6) < 0.8 else BL_TERRACE[3]
			elif v < 30:
				var row := v - 22
				var course := row / 4
				var sx := posmod(x + course * 4 + band * 3, N)
				var id := sx / 8
				var lx := sx % 8
				var ly := row % 4
				if lx == 7 or ly == 3:
					c = BL_TERRACE[0]
				elif ly == 0:
					c = BL_TERRACE[4] if lx < 5 else BL_TERRACE[3]
				else:
					var tone := 2 + Px.hash3(id, course + band * 2, sd + 7) % 2
					c = BL_TERRACE[tone + (1 if lx == 0 else 0) - (1 if lx == 6 else 0)]
			else:
				c = BL_MEADOW[0] if v == 30 or (x + y) % 2 == 0 else BL_MEADOW[1]
			im.set_pixel(x, y, c)
	_bl_blades(im, 60, sd + 8, BL_MEADOW, Vector2i(3, 19))
	_bl_blades(im, 60, sd + 9, BL_MEADOW, Vector2i(35, 51))
	for i in 10:
		var x := Px.hash3(i, sd, 10) % N
		var y := 22 + 32 * (i % 2) + int((Px.noise(x, 0, sd + 5, 16.0, N) - 0.5) * -3.0)
		_bl_px(im, x, y, BL_MEADOW[3])
		_bl_px(im, x + 1, y, BL_MEADOW[2])
	return im

## Pebble shore: grey-violet grit strewn with rounded pebbles (lit top-left, a dark wet underside).
static func _bl_pebble(sd: int) -> Image:
	var im := Px.img(N, N)
	for y in N:
		for x in N:
			var t := Px.noise(x, y, sd, 8.0, N) * 0.5 + Px.rand01(x, y, sd + 1) * 0.5
			im.set_pixel(x, y, _bl_tone(BL_PEBBLE, 1, 3, (t - 0.15) * 1.4, x, y))
	for i in 34:
		var cx := Px.hash3(i, sd, 2) % N
		var cy := Px.hash3(i, sd, 3) % N
		var rx := 1.6 + Px.rand01(i, sd, 4) * 2.2
		var ry := rx * 0.72
		var k := Px.hash3(i, sd, 5) % 3
		for yy in range(-4, 5):
			for xx in range(-5, 6):
				var nx := (xx + 0.5) / rx
				var ny := (yy + 0.5) / ry
				var r2 := nx * nx + ny * ny
				if r2 <= 1.0:
					var c: Color = BL_PEBBLE[2 + k % 2]
					if nx + ny < -0.75:
						c = BL_PEBBLE[4]
					elif nx + ny > 0.8:
						c = BL_PEBBLE[1] if k == 2 else BL_PEBBLE[2]
					_bl_px(im, cx + xx, cy + yy, c)
				elif r2 <= 1.6 and yy >= 0 and xx >= -1:
					_bl_px(im, cx + xx, cy + yy, BL_PEBBLE[0])
	for i in 3:
		_bl_petal(im, Px.hash3(i, sd, 6), Px.hash3(i, sd, 7), i + 1)
	return im

## Clear stream: calm blue-green water, a few soft deeper patches, flow streaks and glints, floating petals.
static func _bl_stream(sd: int) -> Image:
	var im := Px.img(N, N)
	for y in N:
		for x in N:
			# calm: one mid tone, soft deeper patches (no dark checker, no big shapes; the 64 px repeat stays quiet)
			var t := Px.noise(x, y, sd, 16.0, N) * 0.6 + Px.noise(x, y, sd + 1, 8.0, N) * 0.4
			var c: Color = BL_STREAM[1] if t < 0.33 else BL_STREAM[2]
			if t >= 0.33 and t < 0.36 and (x + y) % 2 == 0:
				c = BL_STREAM[1]
			im.set_pixel(x, y, c)
	for i in 24:
		var x := Px.hash3(i, sd, 4) % N
		var y := Px.hash3(i, sd, 5) % N
		var l := 3 + Px.hash3(i, sd, 6) % 6
		for k in l:
			_bl_px(im, x + k, y, BL_STREAM[3])
		if i % 3 == 0:
			_bl_px(im, x + l / 2, y - 1, BL_STREAM[4])
			_bl_px(im, x + l / 2 + 1, y - 1, BL_STREAM[4])
	for i in 4:
		_bl_petal(im, Px.hash3(i, sd, 7), Px.hash3(i, sd, 8), i)
	return im

static func _blossom_ramps() -> Dictionary:
	return {
		"fixed": [P.BARK, P.WHEAT, BL_STEM, BL_IRON, BL_COAL, BL_IBEX, BL_HORN, BL_LEOPARD, BL_EYE],
		"foliage": [
			{"name": "sakura", "bloom": BL_BLOOM, "plum": BL_PLUM, "leaf": BL_LEAF, "pine": BL_PINE},
			{"name": "white plum", "bloom": _hex("7b6477 a48191 cdaeb6 edd6d9 fefbfa"),
				"plum": _hex("746376 9f8ea0 cabac7 ebe0e3 fffbf8"), "leaf": _hex("3a5f44 467c45 639a50 8fb363 bfce7c"),
				"pine": _hex("1d3544 254b52 306860 478368 69a36c")},
			{"name": "deep magenta", "bloom": _hex("452449 7d3a71 ba5296 df73b3 ee9ac6"),
				"plum": _hex("4e4467 766993 a292b9 d2b6d7 f7c4dd"), "leaf": _hex("183633 224f3c 336a42 468542 6eb042"),
				"pine": _hex("10232c 173639 204d43 33674b 50894b")},
			{"name": "peach", "bloom": _hex("6d3b43 9e544c d08b74 f1b89e fcdecd"),
				"plum": _hex("7c5965 a6828e cbadb2 e9d3cc fef5e4"), "leaf": _hex("325234 3f6c35 628847 8ba454 bbbf69"),
				"pine": _hex("20413a 274f3c 336740 498247 85a363")},
		],
		"ground": [
			{"name": "spring", "meadow": BL_MEADOW, "orchard": BL_ORCHARD, "granite": BL_GRANITE,
				"terrace": BL_TERRACE, "pebble": BL_PEBBLE},
			{"name": "golden", "meadow": _hex("436636 608541 8ba653 b6bc62 dcce7d"),
				"orchard": _hex("444f35 5b6643 79814c 9f9c58 bbaa6d"), "granite": _hex("685d61 83787c a09595 beb3af dcd1c7"),
				"terrace": _hex("614b4b 7b635c 9c8466 baa67e d9c99a"), "pebble": _hex("756766 928481 b2a399 cfbfac e9d9c2")},
			{"name": "misty", "meadow": _hex("4d6866 628375 769f80 90b28d b4cba7"),
				"orchard": _hex("4b5858 5c6d66 6a846d 849b7c a1b193"), "granite": _hex("61616e 7d7e8a 9b9ca5 b9bac1 d8d9dd"),
				"terrace": _hex("55505a 706970 8d8580 aaa49a cac5b8"), "pebble": _hex("6b6a75 898991 a9a8ac c6c4c3 e0dfdb")},
			{"name": "moss", "meadow": _hex("1c473b 2c6544 3a8443 52a440 84c94b"),
				"orchard": _hex("21342d 304939 3b623b 567b45 799f4b"), "granite": _hex("434950 5c6369 777d82 94999a b2b5af"),
				"terrace": _hex("3c383c 554e4e 736758 938669 b3a880"), "pebble": _hex("4f5157 6a6c70 898887 a6a396 c3bea6")},
		],
		"water": [
			{"name": "glacier", "stream": BL_STREAM},
			{"name": "azure", "stream": _hex("1d3b6d 225384 2b719f 489cbe 8acfde")},
			{"name": "jade", "stream": _hex("28594e 306d56 3c8663 5aa579 98cba5")},
			{"name": "dusk", "stream": _hex("2d294b 32335a 3e446f 55638b 8095b3")},
		],
	}

static func _blossom_grounds() -> Dictionary:
	return {
		K_OPEN: ["blossom_meadow", 6.0, 6.0, 5.0, BL_MEADOW[0]],
		K_FOREST: ["blossom_orchard", 7.0, 5.0, 5.0, BL_ORCHARD[0]],
		K_ROCK: ["blossom_granite", 3.0, 4.0, 3.0, BL_GRANITE[0]],
		K_SHORE: ["blossom_pebble", 2.0, 3.0, 2.0, BL_PEBBLE[0]],
		K_WATER: ["blossom_stream", 0.0, 0.0, 0.0, BL_STREAM[0]],
		K_HIGH: ["blossom_terrace", 8.0, 3.0, 3.0, BL_TERRACE[0]],
	}

## The blossom panel (PANEL CONTRACT in biomes_sample.gd): a granite ridge to the north with pines and the
## ore, a stream winding down from it between pebble banks, orchard groves on the meadow, a terraced wheat
## field in the south-west; the 2x view = an orchard corner by the stream with ibex and a snow leopard.
static func _blossom() -> Dictionary:
	var a := "bio/blossom/"
	var m := Hub.grid(".")
	for y in Hub.MAP_H:
		for x in Hub.MAP_W:
			if y < 3 + int(Px.noise(x, y, 113, 5.0) * 4.0):
				Hub.put(m, x, y, "r")
			elif Px.noise(x, y, 111, 4.5) > 0.63:
				Hub.put(m, x, y, "o")
	# granite spurs carrying the ore; orchard groves
	for b: Array in [[8.5, 4.6, 4.2, 2.2], [26.5, 5.0, 4.2, 2.2], [3.0, 19.0, 2.2, 1.6], [29.0, 30.5, 2.4, 1.7]]:
		Hub.blob(m, b[0], b[1], b[2], b[3], "r", 120 + int(b[0]), 0.25)
	for b: Array in [[5.0, 12.0, 4.0, 3.2], [27.5, 14.0, 3.4, 3.0], [14.0, 29.5, 3.6, 2.4], [25.0, 27.5, 4.0, 3.0]]:
		Hub.blob(m, b[0], b[1], b[2], b[3], "o", 130 + int(b[0]), 0.35)
	# the terraced field (south-west): terrace walls with three farmland strips and a stage row below
	Hub.blob(m, 6.0, 29.0, 5.8, 4.6, "t", 141, 0.25)
	for y in [26, 28, 30, 32]:
		Hub.fill_rect(m, 3, y, 9, y, "F")
	# the stream: in from beyond the north edge, down off the ridge, winding south past the view and out
	for y in range(0, Hub.MAP_H):
		var sc := 20.8 + 2.2 * sin(y * 0.3 + 1.0)
		var hw := 0.8 + 0.45 * Px.noise(0, y, 142, 3.0)
		for x in Hub.MAP_W:
			if absf(x + 0.5 - sc) < hw:
				Hub.put(m, x, y, "~")
	Hub.blob(m, 23.0, 31.0, 2.2, 1.6, "~", 143, 0.3)
	# the hand-laid scene (cols 12..19 x rows 14..21 = the 2x view): clear meadow (spaces keep the stream),
	# then an orchard tongue from the north-west and a granite knoll, both blobs so no edge runs straight
	Hub.stamp(m, 12, 13, [
		"......   ",
		"......   ",
		"......   ",
		"......   ",
		"......   ",
		"......   ",
		".......  ",
		".......  ",
		"........ ",
		".........",
	])
	Hub.blob(m, 12.6, 14.4, 3.0, 3.3, "o", 161, 0.3, ".o")
	Hub.blob(m, 12.2, 21.8, 2.0, 1.8, "r", 162, 0.3, ".o")
	# pebble banks round all water (granite keeps its own edge)
	var sh: Array = []
	for y in Hub.MAP_H:
		for x in Hub.MAP_W:
			var c: String = m[y][x]
			if c != "~" and c != "r" and (Hub.at(m, x + 1, y) == "~" or Hub.at(m, x - 1, y) == "~"
					or Hub.at(m, x, y + 1) == "~" or Hub.at(m, x, y - 1) == "~"):
				sh.append(Vector2i(x, y))
	for p: Vector2i in sh:
		Hub.put(m, p.x, p.y, "p")
	var o: Array = []
	var over: Array = []
	# hand-laid
	for t in [["cherry/1", 12.9, 15.4, false], ["cherry/0", 15.3, 17.3, true], ["plum/0", 12.7, 19.3, false],
			["pine/1", 16.1, 14.6, false], ["cherry/0", 19.4, 22.6, true]]:
		o.append(Hub.obj(a + t[0], t[1], t[2], t[3], true))
	for p in [[14.0, 18.2, 0], [17.0, 17.6, 1], [13.6, 16.3, 1]]:
		o.append(Hub.obj(a + "shrub/%d" % p[2], p[0], p[1], p[0] > 13.8, true))
	o.append(Hub.obj(a + "rock/1", 12.5, 20.6))
	o.append(Hub.obj(a + "iron/3", 13.5, 21.3))
	o.append(Hub.obj(a + "rock/0", 18.6, 20.5))
	for p in [[15.0, 20.2], [17.6, 21.9], [12.6, 17.4], [16.6, 21.8], [18.3, 18.4]]:
		o.append(Hub.obj(a + "tuft/%d" % (int(p[0] * 10.0) % 2), p[0], p[1], int(p[1] * 10.0) % 2 == 0, true))
	o.append(Hub.obj(a + "ibex/idle", 16.1, 19.4))
	o.append(Hub.obj(a + "leopard/walk", 14.8, 21.4, true))
	# the terraced field: ripe strips, a green strip, the stage row 0..3 (two tiles each)
	for x in range(3, 10):
		o.append(Hub.obj(a + "wheat/%d" % (3 if (x * 7) % 5 != 0 else 2), x + 0.5, 26.97, false, true))
		o.append(Hub.obj(a + "wheat/%d" % (3 if (x * 3) % 4 != 0 else 2), x + 0.5, 28.97, false, true))
		o.append(Hub.obj(a + "wheat/%d" % (1 if x % 3 != 0 else 2), x + 0.5, 30.97, false, true))
		o.append(Hub.obj(a + "wheat/%d" % clampi((x - 3) >> 1, 0, 3), x + 0.5, 32.97, false, true))
	# ore on the granite spurs: iron stages 0..3 north-west, coal stages 0..3 north-east
	for i in 4:
		o.append(Hub.obj(a + "iron/%d" % i, 6.6 + 1.25 * i, 4.6 + 0.35 * (i % 2)))
		o.append(Hub.obj(a + "coal/%d" % i, 24.6 + 1.25 * i, 5.0 + 0.35 * (i % 2)))
	# the rest of the map (the scene kept clear)
	var skip := Rect2i(352, 416, 320, 384)
	for t in [["plum/0", 3.4, 16.8], ["shrub/1", 6.3, 20.6], ["cherry/1", 7.6, 17.4], ["shrub/0", 1.6, 21.3],
			["cherry/1", 23.6, 8.7], ["shrub/0", 25.7, 9.8], ["plum/0", 22.8, 10.9]]:
		o.append(Hub.obj(a + t[0], t[1], t[2], int(t[1]) % 2 == 0, true))
	var trees: Array = []
	Hub.scatter(m, "o", [a + "cherry/0", a + "cherry/1", a + "plum/0", a + "cherry/0"], 0.5, 151, trees, true, skip, 26, 10)
	Hub.scatter(m, ".", [a + "cherry/1", a + "plum/0"], 0.05, 153, trees, true, skip, 26, 10)
	for e: Array in trees:
		var room := true
		for q: Array in o:
			var qn: String = q[0]
			if ((qn.contains("/cherry/") or qn.contains("/plum/") or qn.contains("/pine/"))
					and absi(int(q[1]) - int(e[1])) < 46 and absi(int(q[2]) - int(e[2])) < 34):
				room = false
				break
		if room:
			o.append(e)
	Hub.scatter(m, "o", [a + "shrub/0", a + "shrub/1", a + "tuft/0"], 0.25, 152, o, true, skip, 22, 8)
	Hub.scatter(m, ".", [a + "shrub/0", a + "shrub/1"], 0.03, 159, o, true, skip)
	Hub.scatter(m, ".", [a + "tuft/0", a + "tuft/1", a + "tuft/1"], 0.3, 154, o, true, skip, 18, 8)
	Hub.scatter(m, "r", [a + "pine/0", a + "pine/1"], 0.3, 155, o, true, skip)
	Hub.scatter(m, "r", [a + "rock/0", a + "rock/1"], 0.14, 156, o, false, skip, 22, 6)
	Hub.scatter(m, "p", [a + "tuft/1"], 0.12, 157, o, true, skip, 20, 6)
	Hub.scatter(m, "t", [a + "tuft/0"], 0.1, 158, o, true, skip, 20, 6)
	# ore and the farm field keep their own ground clear of scatter
	var keep := [Rect2i(2 * 32, 25 * 32, 9 * 32, 9 * 32), Rect2i(6 * 32, 3 * 32 + 16, 6 * 32, 2 * 32 + 8),
		Rect2i(24 * 32, 4 * 32, 6 * 32, 2 * 32)]
	var kept: Array = []
	for e: Array in o:
		var n: String = e[0]
		var clear := true
		if not (n.contains("/wheat/") or n.contains("/iron/") or n.contains("/coal/")):
			for k: Rect2i in keep:
				if k.has_point(Vector2i(int(e[1]), int(e[2]) - 1)):
					clear = false
		if clear:
			kept.append(e)
	o = kept
	for c in [["ibex/walk", 9.6, 8.2, false], ["ibex/idle", 28.2, 9.6, true], ["ibex/walk", 17.5, 26.5, true],
			["leopard/idle", 15.0, 3.2, false], ["leopard/walk", 4.5, 22.6, true]]:
		if Hub.at(m, int(c[1]), int(c[2])) != "~":
			o.append(Hub.obj(a + c[0], c[1], c[2], c[3]))
	# petals drifting over the middle of the map (the 64 px FX tile is seamless)
	for i in 80:
		over.append([a + "petals", 256 + (i % 8) * 64, 256 + (i >> 3) * 64, 0.9])
	_no_flip(o, ["rock/", "iron/", "coal/"])
	return {"id": "blossom", "title": "Blossom highland", "tag": "start planet",
		"grounds": {
			".": ["blossom_meadow", 6.0, 6.0, 5.0, BL_MEADOW[0]],
			"o": ["blossom_orchard", 7.0, 5.0, 5.0, BL_ORCHARD[0]],
			"r": ["blossom_granite", 3.0, 4.0, 3.0, BL_GRANITE[0]],
			"t": ["blossom_terrace", 8.0, 3.0, 3.0, BL_TERRACE[0]],
			"F": ["farmland", 5.0, 2.0, 1.0, P.FARMLAND[0]],
			"p": ["blossom_pebble", 2.0, 3.0, 2.0, BL_PEBBLE[0]],
			"~": ["blossom_stream", 0.0, 0.0, 0.0, BL_STREAM[0]],
		},
		"water": "~", "shallow": BL_STREAM[3], "foam": BL_STREAM[4], "nomirror": ["blossom_terrace", "farmland"],
		"map": Hub.rows(m), "objects": o, "over": over}

# ----------------------------------------------------------------------------------- end of BLOSSOM
