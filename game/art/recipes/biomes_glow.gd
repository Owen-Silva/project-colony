extends RefCounted
## VOLCANIC (start planet) and ALIEN (later planets) biomes for the biome style sample (lane biomes-glow).
## Same hand as plants.gd / characters.gd: chunky silhouettes, ONE 1 px INK outline per sprite, light from
## the top-left, 3-5 cel tones per material, hue-shifted ramps (shadows cool, highlights warm).
## Glow is reserved for lava (volcanic) and spore / crystal cores (alien): crisp pixel shapes plus at most
## two stepped semi-transparent rings (_halo), painted after the outline on empty pixels only. No gradients.
## Grounds (64x64 tileable): volcanic_basalt, volcanic_ash, volcanic_scorch, volcanic_lava (the panel's
##   "water": the shader's shallows / foam band become the hot shore), volcanic_crag (high ground),
##   volcanic_cliff (columnar basalt wall); alien_fungus, alien_moss, alien_crystal_sand, alien_pool.
## Sprites (origin = base centre on the ground line unless noted):
##   bio/volcanic/ charred_tree/0..1, fire_lily/0..1, tuft/0..1, sulfur, obsidian, basalt/0..1, vent,
##     salamander (anim), smoke/0..2 ("over" puffs, origin = centre), crack/0..1 (flat glowing ground decals)
##   bio/alien/ mushroom_tree/0..1, spore_plant/0..2, tuft/0..1, fungus/0..2, crystal/0..1, isopod (anim),
##     mote ("over" spore speck, origin = centre)
##   + "<name>.shadow" for trees, rocks, deposits and creatures.

const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")
const Plants = preload("res://game/art/recipes/plants.gd")
const Chars = preload("res://game/art/recipes/characters.gd")
const Terrain = preload("res://game/art/recipes/terrain.gd")
const Hub = preload("res://game/art/recipes/biomes_sample.gd")

# --- New ramps (a later lane moves these into palette.gd) ---
const BASALT := [Color("#1e1824"), Color("#2e2533"), Color("#41364a"), Color("#5b4c5e"), Color("#7e6c74")]
const ASH := [Color("#4d4650"), Color("#6b636b"), Color("#8d8486"), Color("#b1a69f"), Color("#d3c7b6")]
const SCORCH := [Color("#2b1b22"), Color("#45292a"), Color("#633b31"), Color("#85543d")]
const CRUST := [Color("#2a1820"), Color("#45222a"), Color("#6a2e2c")]          # cooled lava skin
const CHAR := [Color("#1f1820"), Color("#2e2329"), Color("#433236"), Color("#64504c")]   # charred wood
const SULFUR := [Color("#7a5a22"), Color("#b8922c"), Color("#e8c843"), Color("#fdf08a")]
const OBSIDIAN := [Color("#1a1530"), Color("#272242"), Color("#3c3462"), Color("#6a5f9e"), Color("#b9b0e6")]
const SALAMANDER := [Color("#3d1531"), Color("#71203a"), Color("#aa363b"), Color("#d9603f")]
const FUNGUS := [Color("#2b1a3c"), Color("#43275a"), Color("#5f3777"), Color("#7f4d93"), Color("#a674ad")]
const MOSS := [Color("#16323a"), Color("#1f4e52"), Color("#2c6e69"), Color("#4b9580"), Color("#8cc495")]
const CSAND := [Color("#6a5a86"), Color("#9a86ad"), Color("#c4aecb"), Color("#e8d6dc")]
const POOL := [Color("#13304a"), Color("#1a4a5e"), Color("#22686e"), Color("#3c9688")]
const POOL_FOAM := Color("#c9f2d6")
const CAP := [Color("#1b2348"), Color("#1d4a66"), Color("#217782"), Color("#40a796"), Color("#c4e3a0")]   # alien parasol caps
const STALK := [Color("#5d4c6e"), Color("#8b7d99"), Color("#bcb0bb"), Color("#e8dccd")]
const SPORE := [Color("#1d5c5a"), Color("#2fa18a"), Color("#74e2a6"), Color("#dcffc2")]
const CRYSTAL := [Color("#1e2c5c"), Color("#2b5794"), Color("#3b91c2"), Color("#79cfe0"), Color("#d2f6ee")]

const N := 64
const SWAY := Plants.SWAY_M
const CLEAR := Color(0, 0, 0, 0)

static func build(s, seed: int) -> void:
	# grounds
	s.add_ground("volcanic_basalt", _basalt(seed + 1))
	s.add_ground("volcanic_ash", _ash(seed + 2))
	s.add_ground("volcanic_scorch", _scorch(seed + 3))
	s.add_ground("volcanic_lava", _lava(seed + 4))
	s.add_ground("volcanic_crag", _crag(seed + 5))
	s.add_ground("volcanic_cliff", _cliff(seed + 6))
	s.add_ground("alien_fungus", _fungus(seed + 7))
	s.add_ground("alien_moss", _moss(seed + 8))
	s.add_ground("alien_crystal_sand", _csand(seed + 9))
	s.add_ground("alien_pool", _pool(seed + 10))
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
	# alien sprites
	for v in 2:
		var m := _mushroom(v, seed + 200 + v)
		s.add("bio/alien/mushroom_tree/%d" % v, m["img"], m["origin"])
		var hw: float = m["hw"]
		_shadow(s, "bio/alien/mushroom_tree/%d" % v, hw * 1.0, hw * 0.4, hw * 0.35, 1.0)
		var tf := _tuft(v + 2, [MOSS[4], MOSS[3], MOSS[2], MOSS[1]])
		s.add("bio/alien/tuft/%d" % v, tf["img"], tf["origin"])
		var cr := _crystal(v, seed + 210 + v)
		s.add("bio/alien/crystal/%d" % v, cr["img"], cr["origin"])
		_shadow(s, "bio/alien/crystal/%d" % v, 14.0, 4.5, 3.0, 0.0)
	for v in 3:
		var sp := _spore(v, seed + 220 + v)
		s.add("bio/alien/spore_plant/%d" % v, sp["img"], sp["origin"])
		var fg := _shrooms(v, seed + 230 + v)
		s.add("bio/alien/fungus/%d" % v, fg["img"], fg["origin"])
	var mo := _mote()
	s.add("bio/alien/mote", mo, Vector2i(3, 3))
	fr = []
	for f in 4:
		fr.append(_isopod(f))
	s.add_anim("bio/alien/isopod", fr, 5.0, true, Vector2i(22, 28))
	_shadow(s, "bio/alien/isopod", 14.0, 4.0, 0.0, 0.0)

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

# --- Alien grounds --------------------------------------------------------------------------------

## Violet fungal mat: spongy pores (a dent: shaded top-left, lit lower-right) and pale mycelium knots.
static func _fungus(seed: int) -> Image:
	var f := FUNGUS
	var im := Terrain._base(seed, [f[1], f[2], f[2], f[3]], [0.1, 0.55, 0.86], 9.0)
	Terrain._scatter(im, seed + 4, 6, 0.45, func(m: Image, x: int, y: int, h: int) -> void:
		Terrain._wput(m, x, y, f[0]); Terrain._wput(m, x + 1, y, f[1])
		Terrain._wput(m, x, y + 1, f[1]); Terrain._wput(m, x + 1, y + 1, f[3]))
	Terrain._scatter(im, seed + 8, 11, 0.5, func(m: Image, x: int, y: int, h: int) -> void:
		Terrain._wput(m, x, y, f[4]); Terrain._wput(m, x + 1, y, f[3]); Terrain._wput(m, x, y + 1, f[2]))
	return im

## Teal moss (the grass of this world): lit-top clumps and star sprigs.
static func _moss(seed: int) -> Image:
	var g := MOSS
	var im := Terrain._base(seed, [g[1], g[2], g[2], g[3]], [0.15, 0.5, 0.88], 9.0)
	Terrain._scatter(im, seed + 4, 5, 0.7, func(m: Image, x: int, y: int, h: int) -> void:
		Terrain._wput(m, x, y, g[3]); Terrain._wput(m, x + 1, y, g[3])
		Terrain._wput(m, x - 1, y + 1, g[1]); Terrain._wput(m, x, y + 1, g[2]); Terrain._wput(m, x + 1, y + 1, g[1]))
	Terrain._scatter(im, seed, 10, 0.45, func(m: Image, x: int, y: int, h: int) -> void:
		Terrain._wput(m, x, y, g[4]); Terrain._wput(m, x - 1, y + 1, g[3]); Terrain._wput(m, x + 1, y + 1, g[3])
		Terrain._wput(m, x, y + 1, g[2]); Terrain._wput(m, x, y + 2, g[0]))
	return im

## Pale crystal sand: wind ripples and glassy chips (lit facet over a dark one).
static func _csand(seed: int) -> Image:
	var s := CSAND
	var im := Terrain._base(seed, [s[1], s[2], s[2], s[3]], [0.22, 0.5, 0.8], 12.0)
	Terrain._scatter(im, seed, 8, 0.7, func(m: Image, x: int, y: int, h: int) -> void:
		for i in 4:
			var oy := 0 if i % 3 else -1
			Terrain._wput(m, x + i, y + oy, s[3]); Terrain._wput(m, x + i, y + oy + 1, s[1]))
	Terrain._scatter(im, seed + 6, 12, 0.5, func(m: Image, x: int, y: int, h: int) -> void:
		Terrain._wput(m, x, y, CRYSTAL[4]); Terrain._wput(m, x + 1, y, CRYSTAL[3])
		Terrain._wput(m, x, y + 1, CRYSTAL[2]); Terrain._wput(m, x + 1, y + 1, CRYSTAL[1]))
	return im

## Dark teal pool liquid (the shader adds shallows, foam and glints).
static func _pool(seed: int) -> Image:
	var w := POOL
	var im := Terrain._base(seed, [w[1], w[2], w[2], w[2]], [0.3, 0.55, 0.9], 16.0)
	Terrain._scatter(im, seed, 10, 0.75, func(m: Image, x: int, y: int, h: int) -> void:
		var n := 3 + h % 4
		for i in n:
			Terrain._wput(m, x + i, y, w[3] if i > 0 and i < n - 1 else w[2])
			Terrain._wput(m, x + i + 1, y + 1, w[0]))
	return im

# --- Alien sprites --------------------------------------------------------------------------------

## Giant parasol mushroom: a stout ringed pale stalk (skirt, bulb foot) under a wide teal cap with radial
## rib grooves and a lobed rim, a glowing gill band and a fringe of threads tipped with spore beads.
## v1: a taller, narrower one with a small mushroom in front of its foot (ink seam between them).
static func _mushroom(v: int, sd: int) -> Dictionary:
	var c := Px.img(110, 124)
	var r := Px.rng(sd, v)
	var cx := 55.0
	var gy := 116
	var hw := 29.0 if v == 0 else 21.0
	var hh := 16.0 if v == 0 else 13.0
	var cy := float(gy - (50 if v == 0 else 66))
	var lean := r.randf_range(-2.0, 2.0) if v == 0 else 3.0
	var beads: Array = []
	_stalk(c, cx, cy, gy, 11.0 if v == 0 else 9.0, 15.0 if v == 0 else 13.0, lean, sd, cy + hh * 0.35 + 5.0, true)
	_fringe(c, cx + lean, cy + hh * 0.35 + maxf(hh * 0.28, 2.0), hw * 0.82, sd, beads)
	_cap(c, cx + lean, cy, hw, hh, sd, beads)
	if v == 1:
		var L := Px.img(110, 124)
		var bx := cx - 14.0
		var by := float(gy - 24)
		_stalk(L, bx, by, gy + 2, 6.0, 9.0, -3.0, sd + 5, by + 6.0, false)
		_cap(L, bx - 3.0, by, 11.0, 7.0, sd + 9, beads)
		Chars._layer_on(c, L, P.INK)
	var t := _fin(c, Vector2i(int(cx), gy), SWAY, 2)
	var off: Vector2i = t["origin"] - Vector2i(int(cx), gy)
	var src: Array = []
	for b: Vector2i in beads:
		for k in 4:
			src.append(b + off + Vector2i(k % 2, k / 2))
	_halo(t["img"], src, SPORE[2], 0.34, 0.14)
	t["hw"] = hw
	return t

## Hanging threads under a cap rim (only on empty pixels, so the stalk stays in front); every third
## thread ends in a 2x2 spore bead (its top-left pixel is appended to `beads`).
static func _fringe(c: Image, cx: float, y0: float, hw: float, sd: int, beads: Array) -> void:
	var i := 0
	var x := cx - hw
	while x <= cx + hw:
		var ix := roundi(x)
		var ln := 2 + Px.hash3(ix, 0, sd) % 4
		for k in ln:
			if c.get_pixel(ix, int(y0) + k).a < 0.5:
				c.set_pixel(ix, int(y0) + k, CAP[1] if k < ln - 1 else CAP[0])
		if i % 3 == 1:
			var by := int(y0) + ln
			if c.get_pixel(ix, by).a < 0.5 and c.get_pixel(ix + 1, by + 1).a < 0.5:
				c.set_pixel(ix, by, SPORE[3]); c.set_pixel(ix + 1, by, SPORE[2])
				c.set_pixel(ix, by + 1, SPORE[2]); c.set_pixel(ix + 1, by + 1, SPORE[1])
				beads.append(Vector2i(ix, by))
		x += 3.0
		i += 1

## Stalk from the cap (y0) to the ground (gy): cel column lit left, fibre grooves, shade under the cap,
## an optional skirt ring and a bulb foot.
static func _stalk(c: Image, cx: float, y0: float, gy: int, w_top: float, w_bot: float, lean: float, sd: int,
		shade_to: float, skirt: bool) -> void:
	for y in range(int(y0), gy + 1):
		var t := float(y - y0) / maxf(gy - y0, 1.0)
		var hw := lerpf(w_top, w_bot, t * t * t) * 0.5
		var xc := cx + lean * (1.0 - t) * (1.0 - t)
		for x in range(floori(xc - hw), ceili(xc + hw)):
			var u := (x + 0.5 - xc) / hw
			var i := 3 if u < -0.45 else (2 if u < 0.3 else 1)
			if absf(u - 0.1) < 0.12 and Px.rand01(x, y / 4, sd) < 0.6:
				i -= 1
			if y < shade_to:
				i -= 1
			if posmod(y - int(y0), 7) < 2 and y < gy - 5:      # ringed bands up the stalk
				i -= 1
			c.set_pixel(x, y, STALK[clampi(i, 0, 3)])
	# bulb foot
	var fx := cx
	var bw := w_bot * 0.5 + 2.5
	for y in range(gy - 5, gy + 1):
		for x in range(floori(fx - bw) - 1, ceili(fx + bw) + 1):
			var nx := (x + 0.5 - fx) / bw
			var ny := (y + 0.5 - (gy - 2.0)) / 3.6
			if nx * nx + ny * ny > 1.0:
				continue
			var i := 3 if nx < -0.4 and ny < 0.2 else (2 if nx < 0.35 else 1)
			if y >= gy - 1:
				i -= 1
			c.set_pixel(x, y, STALK[clampi(i, 0, 3)])
	if skirt:
		var sy := y0 + (gy - y0) * 0.3
		var t := (sy - y0) / maxf(gy - y0, 1.0)
		var xc := cx + lean * (1.0 - t) * (1.0 - t)
		var sw := lerpf(w_top, w_bot, t * t * t) * 0.5 + 2.5
		for y in range(int(sy) - 1, int(sy) + 3):
			for x in range(floori(xc - sw), ceili(xc + sw)):
				var u := (x + 0.5 - xc) / sw
				var droop := absf(u) * 1.5
				if y + 0.5 < sy - 1.0 + droop or y + 0.5 > sy + 2.0 + droop * 0.5:
					continue
				var i := 3 if u < -0.2 else 2
				if y + 0.5 > sy + 1.0 + droop * 0.5:
					i = 1
				c.set_pixel(x, y, STALK[i])

## Parasol cap: shaded dome with radial rib grooves and a deeply lobed rim (lip in shade); under the rim a
## glowing gill band (its lit pixels go to `glow` for the halo).
static func _cap(c: Image, cx: float, cy: float, hw: float, hh: float, sd: int, glow: Array = []) -> void:
	var l := Px.LIGHT.normalized()
	var rim := cy + hh * 0.35
	var gh := maxf(hh * 0.28, 2.0)
	for y in range(int(rim) - 1, ceili(rim + gh) + 1):
		for x in range(floori(cx - hw), ceili(cx + hw)):
			var nx := (x + 0.5 - cx) / (hw * 0.9)
			var ny := (y + 0.5 - rim) / gh
			if nx * nx + ny * ny > 1.0:
				continue
			var gill := posmod(x + roundi(nx * 3.0), 3) == 0
			c.set_pixel(x, y, CAP[0] if gill else (SPORE[2] if y + 0.5 > rim + 0.5 else SPORE[1]))
			if not gill:
				glow.append(Vector2i(x, y))
	var ph := Px.rand01(sd, 0, 7)
	var apex := cy - hh * 0.9
	for y in range(floori(cy - hh) - 1, ceili(rim) + 3):
		for x in range(floori(cx - hw) - 1, ceili(cx + hw) + 1):
			var nx := (x + 0.5 - cx) / hw
			var ny := (y + 0.5 - cy) / hh
			var r2 := nx * nx + ny * ny
			var edge := rim + 2.4 * Plants._tri((x + 0.5) / 7.0 + ph)      # deep scallops: a lobed parasol
			if r2 > 1.0 or y + 0.5 > edge:
				continue
			var n := Vector3(nx, ny, sqrt(1.0 - r2) + 0.3).normalized()
			var t := clampf((n.dot(l) + 0.15) / 1.15, 0.0, 0.999) * 5.0
			# radial rib grooves fanning down from the crown
			var a := atan2(y + 0.5 - apex, x + 0.5 - cx)
			if ny > -0.5 and fposmod(a / PI * 12.0 + ph, 1.0) < 0.2:
				t -= 1.0
			if y + 0.5 > edge - 1.6:
				t -= 1.2
			c.set_pixel(x, y, Plants._pick(CAP, t, x, y))

## Spore plant: curving teal stems from a leafy rosette, each tipped with a glowing bulb (two stepped
## glow rings) and a few loose spores drifting off.
static func _spore(v: int, sd: int) -> Dictionary:
	var c := Px.img(40, 44)
	var cx := 20.0
	var gy := 38
	var stems: Array = [[[-6, -15], [1, -22], [7, -12]], [[-7, -11], [-2, -19], [4, -24], [8, -10]], [[0, -17], [-5, -9], [5, -8]]][v]
	var L := Px.img(40, 44)
	for st in stems:
		var tip := Vector2(cx + float(st[0]), gy + float(st[1]))
		var mid := Vector2(cx + float(st[0]) * 0.25, gy + float(st[1]) * 0.55)
		Px.line(L, int(cx), gy - 1, roundi(mid.x), roundi(mid.y), MOSS[2], 2)
		Px.line(L, roundi(mid.x), roundi(mid.y), roundi(tip.x), roundi(tip.y), MOSS[2], 2)
	Px.edge_light(L, MOSS[3], MOSS[1])
	for k in 3:
		var lx := cx + (k - 1) * 4.0
		Plants._clump(L, lx + 1.0, gy - 1.0, 4.0, 2.6, MOSS, 0.0, sd + k, MOSS[1], true, 3.0)
		Plants._clump(L, lx, gy - 2.0, 4.0, 2.6, MOSS, 0.5 - k * 0.3, sd + k, CLEAR, false, 3.0, 0.0)
	var bulbs: Array = []
	for i in stems.size():
		var st: Array = stems[i]
		var bx := cx + float(st[0])
		var by := gy + float(st[1]) - 1.0
		var br := 3.4 if i % 2 == 0 else 2.8
		Px.shaded_ellipse(L, bx, by, br, br, SPORE, 1, 3)
		Px.put(L, int(bx - br * 0.4), int(by - br * 0.45), P.WHITE)
		bulbs.append([bx, by, br])
	var t := _fin(L, Vector2i(int(cx), gy), SWAY + 2, 2)
	var im: Image = t["img"]
	var off: Vector2i = t["origin"] - Vector2i(int(cx), gy)
	var src: Array = []
	for b in bulbs:
		var bc := Vector2(b[0], b[1]) + Vector2(off)
		var br: float = b[2]
		for y in range(floori(bc.y - br), ceili(bc.y + br) + 1):
			for x in range(floori(bc.x - br), ceili(bc.x + br) + 1):
				if Vector2(x + 0.5, y + 0.5).distance_to(bc) <= br:
					src.append(Vector2i(x, y))
	_halo(im, src, SPORE[2], 0.36, 0.15)
	for k in 3:
		var b: Array = bulbs[k % bulbs.size()]
		var sx := int(b[0]) + off.x + (5 if k % 2 == 0 else -5)
		var sy := int(b[1]) + off.y - 4 - k
		if Px.inside(im, sx, sy) and im.get_pixel(sx, sy).a < 0.5:
			im.set_pixel(sx, sy, SPORE[3])
	return t

## Small mushroom cluster (ground filler): 2-3 little caps on pale stems; v2 = pale caps.
static func _shrooms(v: int, sd: int) -> Dictionary:
	var c := Px.img(28, 22)
	var cx := 14
	var gy := 17
	var caps: Array = [[[-3, 5, 3.0], [3, 7, 3.6]], [[-5, 4, 2.4], [5, 3, 2.2], [0, 8, 4.2]], [[3, 4, 2.6], [-2, 6, 3.2]]][v]
	var ramp: Array = CAP if v < 2 else [STALK[0], STALK[1], STALK[2], STALK[3], P.WHITE]
	for cp in caps:
		var x0: int = cx + cp[0]
		var h: int = cp[1]
		var r: float = cp[2]
		Px.rect(c, x0 - 1, gy - h, 2, h + 1, STALK[2])
		Px.rect(c, x0 - 1, gy - h, 1, h + 1, STALK[3])
		var ty := float(gy - h)
		for y in range(floori(ty - r * 0.8) - 1, int(ty) + 2):
			for x in range(floori(x0 - r) - 1, ceili(x0 + r) + 1):
				var nx := (x + 0.5 - x0) / r
				var ny := (y + 0.5 - (ty + 0.5)) / (r * 0.8)
				if nx * nx + ny * ny > 1.0 or y > int(ty) + 1:
					continue
				var t := 3.6 - (nx + 1.0) * 1.1 - (ny + 1.0) * 0.8
				if y == int(ty) + 1:
					t = 1.0
				c.set_pixel(x, y, ramp[clampi(int(t), 1, 4)])
	return _fin(c, Vector2i(cx, gy), 0)

## Crystal deposit: cyan prisms (glowing inner streak, two stepped glow rings) bursting from a dark rock.
static func _crystal(v: int, sd: int) -> Dictionary:
	var c := Px.img(60, 60)
	var cx := 30.0
	var gy := 50
	var mask := Px.img(60, 60)
	var back: Array = [[-5, 24.0, 4.0, -0.22], [5, 30.0, 4.5, 0.12], [0, 20.0, 4.0, 0.02]] if v == 0 \
		else [[-3, 22.0, 4.0, -0.15], [4, 18.0, 3.5, 0.3]]
	var front: Array = [[-10, 13.0, 3.5, -0.5], [9, 14.0, 3.5, 0.42], [-2, 10.0, 3.5, -0.05]] if v == 0 \
		else [[-8, 11.0, 3.0, -0.45], [1, 9.0, 3.0, 0.15]]
	_shards(c, cx, gy - 4.0, back, CRYSTAL, true, mask)
	_rock(c, cx, gy, 13.0 if v == 0 else 10.0, 5.5, sd, P.MOUNTAIN)
	_shards(c, cx, gy - 1.0, front, CRYSTAL, true, mask)
	var t := _fin(c, Vector2i(int(cx), gy), 0, 2)
	var off: Vector2i = t["origin"] - Vector2i(int(cx), gy)
	_halo(t["img"], _pts(mask, off), CRYSTAL[3], 0.3, 0.13)
	return t

## A drifting spore ("over" sprite): one bright pixel with two stepped rings.
static func _mote() -> Image:
	var im := Px.img(7, 7)
	im.set_pixel(3, 3, SPORE[3])
	_halo(im, [Vector2i(3, 3)], SPORE[2], 0.45, 0.18, 1.0, 1.5)
	return im

## Shell isopod (44x32 cell, faces right, origin (22, 28)): a pale segmented dome on six stubby legs,
## three little eyes and two antennae with coral knobs; frames shuffle the legs and bob the antennae.
static func _isopod(f: int) -> Image:
	var im := Px.img(44, 32)
	var S := STALK
	var gy := 28
	var lg := f % 2
	var ab: int = [0, 1, 1, 0][f]
	var L := Px.img(44, 32)
	# far legs
	for k in 3:
		Px.rect(L, 11 + k * 7 + lg, gy - 3, 2, 3, FUNGUS[0])
	Chars._layer_on(im, L)
	# antennae (behind the head)
	L = Px.img(44, 32)
	for a in [[0, 0], [1, -2]]:
		var tip := Vector2(40 - a[0] * 3, gy - 18 + a[1] + ab)
		Chars._seg(L, Vector2(33 - a[0], gy - 9), Vector2(37 - a[0] * 2, gy - 15 + a[1] + ab), FUNGUS[1])
		Chars._seg(L, Vector2(37 - a[0] * 2, gy - 15 + a[1] + ab), tip, FUNGUS[1])
		Px.rect(L, int(tip.x), int(tip.y) - 1, 2, 2, CAP[3])
		Px.put(L, int(tip.x), int(tip.y) - 1, CAP[4])
	Chars._layer_on(im, L)
	# head
	L = Px.img(44, 32)
	Px.ellipse(L, 32.5, gy - 6.0, 4.5, 4.0, FUNGUS[2])
	Chars._shade_blob(L, 32.0, gy - 8.0, 6.0, 5.0, FUNGUS, 1, 4, 0.3)
	Px.tint(L, 34, gy - 8, P.WHITE); Px.tint(L, 36, gy - 7, P.WHITE); Px.tint(L, 34, gy - 5, P.WHITE)
	Chars._layer_on(im, L)
	# segmented shell, shaded as one dome, plate seams with a lit leading edge
	L = Px.img(44, 32)
	Px.ellipse(L, 19.0, gy - 7.0, 13.0, 8.0, S[2])
	Px.ellipse(L, 8.0, gy - 4.0, 4.0, 4.0, S[2])
	Chars._shade_blob(L, 19.0, gy - 6.0, 15.0, 10.0, S, 0, 3, 0.35)
	for k in 4:
		var sx := 11 + k * 5
		for y in 32:
			if L.get_pixel(sx, y).a > 0.5:
				L.set_pixel(sx, y, S[0])
				if L.get_pixel(sx + 1, y).a > 0.5 and y < gy - 7:
					L.set_pixel(sx + 1, y, S[3])
	Px.rect(L, 6, gy - 1, 28, 1, S[0])
	Chars._layer_on(im, L)
	# near legs
	L = Px.img(44, 32)
	for k in 3:
		Px.rect(L, 13 + k * 7 - lg, gy - 2, 2, 3, FUNGUS[1])
	Chars._layer_on(im, L)
	Chars._ink(im)
	return im

# --- Panels ---------------------------------------------------------------------------------------

static func panels() -> Array:
	return [_volcanic(), _alien()]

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
	_no_flip(o, ["basalt/", "sulfur", "obsidian", "vent", "crack/"])
	return {"id": "volcanic", "title": "Volcanic fields", "tag": "start planet",
		"grounds": {
			"b": ["volcanic_basalt", 2.0, 3.0, 2.0, BASALT[0]],
			"~": ["volcanic_lava", 0.0, 0.0, 0.0, CRUST[0]],
			"a": ["volcanic_ash", 3.0, 5.0, 4.0, ASH[0]],
			"s": ["volcanic_scorch", 4.0, 3.0, 3.0, SCORCH[0]],
			".": ["grass", 6.0, 6.0, 5.0, P.GRASS[0]],
			"M": ["volcanic_crag", 9.0, 4.0, 2.0, P.INK],
		},
		"water": "~", "shallow": P.FIRE[2], "foam": P.FIRE[3],
		"mountain": "M", "cliff": "volcanic_cliff", "cliff_top": BASALT[4], "nomirror": ["volcanic_cliff"],
		"map": Hub.rows(m), "objects": o, "over": over}

static func _alien() -> Dictionary:
	var m := Hub.grid("v")
	for y in Hub.MAP_H:
		for x in Hub.MAP_W:
			if Px.noise(x, y, 81, 4.5) > 0.63:
				Hub.put(m, x, y, "t")
			var sw := float(x) + float(Hub.MAP_H - 1 - y) * 1.1 + Px.noise(x, y, 88, 3.0) * 4.0
			if sw < 12.0:
				Hub.put(m, x, y, "t")
	Hub.blob(m, 25.5, 9.5, 5.5, 5.0, "c", 82, 0.3)
	Hub.blob(m, 22.5, 12.0, 3.2, 3.0, "~", 83, 0.3)
	Hub.blob(m, 7.0, 6.0, 4.0, 3.0, "c", 84, 0.3)
	Hub.blob(m, 7.0, 6.0, 2.2, 1.6, "~", 85, 0.25)
	Hub.blob(m, 25.0, 28.0, 4.0, 3.5, "c", 86, 0.3)
	Hub.stamp(m, 11, 12, [
		"vvvvvvvc~~",
		"vvvvvvcc~~",
		"vvvvvvcc~~",
		"vvvvvvccc~",
		"tvvvvvvccc",
		"ttvvvvvccc",
		"tttvvvvvcc",
		"ttttvvvvvc",
		"ttttvvvvvv",
		"tttttvvvvv",
		"tttttvvvvv",
		"ttttttvvvv",
	])
	var o: Array = []
	var over: Array = []
	o.append(Hub.obj("bio/alien/mushroom_tree/0", 15.3, 17.4))
	o.append(Hub.obj("bio/alien/mushroom_tree/1", 17.2, 21.4, true))
	o.append(Hub.obj("bio/alien/crystal/0", 18.3, 15.6))
	o.append(Hub.obj("bio/alien/crystal/1", 19.3, 18.0))
	for p in [[12.8, 19.5, 0], [13.9, 21.4, 1], [13.6, 18.7, 2]]:
		o.append(Hub.obj("bio/alien/spore_plant/%d" % p[2], p[0], p[1], p[2] == 1, true))
		over.append(["bio/alien/mote", roundi(p[0] * 32.0) + 7, roundi(p[1] * 32.0) - 30, 0.9])
	over.append(["bio/alien/mote", 470, 640, 0.7])
	over.append(["bio/alien/mote", 395 + 40, 600, 0.6])
	o.append(Hub.obj("bio/alien/isopod", 15.5, 20.0))
	for p in [[16.6, 18.1, 0], [13.4, 17.6, 1], [18.3, 19.8, 2], [13.1, 16.0, 0], [19.0, 21.9, 1]]:
		o.append(Hub.obj("bio/alien/fungus/%d" % p[2], p[0], p[1], p[0] > 16.0))
	for p in [[12.6, 20.9], [14.8, 21.8], [12.4, 17.9]]:
		o.append(Hub.obj("bio/alien/tuft/%d" % (o.size() % 2), p[0], p[1], false, true))
	# groves of giant mushrooms, spore plants on the moss, crystals on the flats
	for y in Hub.MAP_H:
		for x in Hub.MAP_W:
			if m[y][x] != "v" or Hub.VIEW_2X.has_point(Vector2i(x * 32 + 16, y * 32 + 16)):
				continue
			if Px.noise(x, y, 87, 3.0) > 0.56 and Px.rand01(x, y, 89) < 0.75:
				o.append(Hub.obj("bio/alien/mushroom_tree/%d" % (Px.hash3(x, y, 90) % 2), x + 0.5, y + 0.85,
					Px.rand01(x, y, 91) < 0.5))
	Hub.scatter(m, "v", ["bio/alien/fungus/0", "bio/alien/fungus/1", "bio/alien/fungus/2"], 0.16, 92, o)
	Hub.scatter(m, "t", ["bio/alien/spore_plant/0", "bio/alien/spore_plant/1", "bio/alien/spore_plant/2"], 0.2, 93, o, true)
	Hub.scatter(m, "t", ["bio/alien/tuft/0", "bio/alien/tuft/1"], 0.35, 94, o, true, Hub.VIEW_2X, 18, 8)
	Hub.scatter(m, "c", ["bio/alien/crystal/0", "bio/alien/crystal/1"], 0.16, 95, o)
	for p in [[6.5, 20.5], [23.5, 25.5], [9.5, 13.5]]:
		o.append(Hub.obj("bio/alien/isopod", p[0], p[1], p[0] > 12.0))
	_no_flip(o, ["crystal/"])
	return {"id": "alien", "title": "Alien world", "tag": "later planets",
		"grounds": {
			"v": ["alien_fungus", 5.0, 5.0, 4.0, FUNGUS[0]],
			"~": ["alien_pool", 0.0, 0.0, 0.0, POOL[0]],
			"c": ["alien_crystal_sand", 1.0, 4.0, 3.0, CSAND[0]],
			"t": ["alien_moss", 6.0, 6.0, 5.0, MOSS[0]],
		},
		"water": "~", "shallow": POOL[3], "foam": POOL_FOAM,
		"map": Hub.rows(m), "objects": o, "over": over}
