extends RefCounted
## ALIEN (later planets) biome for the biome style sample (lane biomes-glow). VOLCANIC moved to
## biomes_mild.gd (lane ART-START-4) with its sample art unchanged.
## Same hand as plants.gd / characters.gd: chunky silhouettes, ONE 1 px INK outline per sprite, light from
## the top-left, 3-5 cel tones per material, hue-shifted ramps (shadows cool, highlights warm).
## Glow is reserved for spore / crystal cores: crisp pixel shapes plus at most two stepped
## semi-transparent rings (_halo), painted after the outline on empty pixels only. No gradients.
## Grounds (64x64 tileable): alien_fungus, alien_moss, alien_crystal_sand, alien_pool.
## Sprites (origin = base centre on the ground line unless noted):
##   bio/alien/ mushroom_tree/0..1, spore_plant/0..2, tuft/0..1, fungus/0..2, crystal/0..1, isopod (anim),
##     mote ("over" spore speck, origin = centre)
##   + "<name>.shadow" for trees, rocks and creatures.

const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")
const Plants = preload("res://game/art/recipes/plants.gd")
const Chars = preload("res://game/art/recipes/characters.gd")
const Terrain = preload("res://game/art/recipes/terrain.gd")
const Hub = preload("res://game/art/recipes/biomes_sample.gd")

# --- New ramps (a later lane moves these into palette.gd) ---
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
	s.add_ground("alien_fungus", _fungus(seed + 7))
	s.add_ground("alien_moss", _moss(seed + 8))
	s.add_ground("alien_crystal_sand", _csand(seed + 9))
	s.add_ground("alien_pool", _pool(seed + 10))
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
	var fr: Array[Image] = []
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
	return [_alien()]

## Entries whose art is lit from the top-left and must not be mirrored.
static func _no_flip(o: Array, keys: Array) -> void:
	for e: Array in o:
		for k: String in keys:
			if (e[0] as String).contains(k):
				e[3] = false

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
