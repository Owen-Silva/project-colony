extends RefCounted
## Drawing kit of the strange (non-Earth) biome recipes: biomes_alien_a.gd (FUNGAL, CRYSTAL) and
## biomes_alien_b.gd (RUST, SALT, BARREN). Not a recipe itself: the name begins with neither "biomes_" nor
## "alien_", so biome_bake.gd never lists it.
## Two halves: the palette machinery (biomes_cold.gd's rules: draw at variant 0, then recolour exact rgb24
## colours from a channel's v0 ramps to the picked variant's), and the shapes the five biomes share (prisms,
## crags, limbs, caps, 64 px wrapping grounds). House style: light from the top left, 4 to 6 flat tones per
## material, one INK outline. Pure functions, no statics: the bake runs them on worker threads.

const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")
const Plants = preload("res://game/art/recipes/plants.gd")
const Terrain = preload("res://game/art/recipes/terrain.gd")
const Chars = preload("res://game/art/recipes/characters.gd")

const N := 64
const SWAY := Plants.SWAY_M
const CLEAR := Color(0, 0, 0, 0)
const CHANNELS := ["foliage", "ground", "water"]

# --- Palette machinery ----------------------------------------------------------------------------

## The rgb bytes Image.set_pixel stores for c (it truncates; Color.r8 rounds).
static func rgb24(c: Color) -> int:
	var im := Image.create(1, 1, false, Image.FORMAT_RGBA8)
	im.set_pixel(0, 0, Color(c.r, c.g, c.b, 1.0))
	var d := im.get_data()
	return (d[0] << 16) | (d[1] << 8) | d[2]

static func hex(s: String) -> Array:
	var out: Array = []
	for h in s.split(" "):
		out.append(Color("#" + h))
	return out

static func pal_dict(pal: int) -> Dictionary:
	return {"foliage": pal & 3, "ground": (pal >> 2) & 3, "water": (pal >> 4) & 3}

## rgb24 -> Color for one palette pick over a biome's ramps (an index past a channel's count keeps v0).
static func variant_map(r: Dictionary, pal: Dictionary) -> Dictionary:
	var out := {}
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

## Every colour (rgb24 -> true) a biome may draw at variant 0.
static func palette(r: Dictionary) -> Dictionary:
	var all: Array = [P.INK, P.INK_SOFT, P.WHITE, P.SHADOW]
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

## Copy a freshly built set `t` (one biome only) into s, recoloured.
static func pour(s, t, map: Dictionary) -> void:
	for i in t.ground_names.size():
		s.add_ground(t.ground_names[i], recolour(t.ground_images[i], map))
	for n: String in t.images:
		if not n.contains("#") and not n.begins_with("ground/"):
			s.add(n, recolour(t.images[n], map), t.origins[n])

# --- Sprites: finishing ---------------------------------------------------------------------------

## Add a {"img", "origin"} sprite; "sh": [rx, ry, dx, dy] also bakes "<name>.shadow".
static func add(s, name: String, t: Dictionary) -> void:
	s.add(name, t["img"], t["origin"])
	if t.has("sh"):
		var a: Array = t["sh"]
		var sh := Plants._shadow_sprite(a[0], a[1], a[2], a[3])
		s.add(name + ".shadow", sh["img"], sh["origin"])

## Crop, outline once with INK (+ `side` clear px left/right for sway, `pad` all round for a glow).
static func fin(c: Image, foot: Vector2i, side: int = 0, pad: int = 0, sh: Array = []) -> Dictionary:
	var u := c.get_used_rect()
	var mx := 1 + side + pad
	var my := 1 + pad
	var im := Px.img(u.size.x + mx * 2, u.size.y + my * 2)
	im.blit_rect(c, u, Vector2i(mx, my))
	Plants._outline(im)
	var out := {"img": im, "origin": foot - u.position + Vector2i(mx, my)}
	if not sh.is_empty():
		out["sh"] = sh
	return out

## Put a part in front of what is drawn, with a 1 px seam between them.
static func on(c: Image, part: Image, seam: Color) -> void:
	Chars._layer_on(c, part, seam)

## The foot of a tall thing in the shade of its own crown: from row `y0` down every tone of `ramps` sinks one step and
## none stays lighter than `top`, so a stand carries its shape in its tops. The edge is dithered over 5 px.
static func dusk(c: Image, y0: int, ramps: Array, top: int = 2) -> void:
	var u := c.get_used_rect()
	for y in range(maxi(y0, u.position.y), u.end.y):
		for x in range(u.position.x, u.end.x):
			var col := c.get_pixel(x, y)
			if col.a < 0.5 or (y < y0 + 5 and Px.bayer(x, y) > (y - y0 + 1) / 6.0):
				continue
			for r: Array in ramps:
				var i := idx(r, col)
				if i >= 0:
					c.set_pixel(x, y, r[clampi(i - 1, 0, top)])
					break

## Which ramp tone a drawn pixel is (-1 = none); an image stores bytes, so an exact compare can miss.
static func idx(ramp: Array, c: Color) -> int:
	for i in ramp.size():
		var r: Color = ramp[i]
		if absf(r.r - c.r) + absf(r.g - c.g) + absf(r.b - c.b) < 0.013:
			return i
	return -1

static func tone(ramp: Array, i: int) -> Color:
	return ramp[clampi(i, 0, ramp.size() - 1)]

## Stepped glow: empty pixels within r1 px of a source get c at a1, within r2 at a2. Two crisp rings.
static func halo(im: Image, src: Array, c: Color, a1: float, a2: float, r1: float = 2.3, r2: float = 3.3) -> void:
	var w := im.get_width()
	var h := im.get_height()
	var best := {}
	var R := ceili(r2)
	for p: Vector2i in src:
		for dy in range(-R, R + 1):
			for dx in range(-R, R + 1):
				var q := p + Vector2i(dx, dy)
				if q.x < 0 or q.y < 0 or q.x >= w or q.y >= h:
					continue
				var d := sqrt(float(dx * dx + dy * dy))
				if d <= r2 and d < best.get(q, 99.0):
					best[q] = d
	for q: Vector2i in best:
		if im.get_pixelv(q).a < 0.01:
			im.set_pixelv(q, Color(c, a1 if best[q] <= r1 else a2))

# --- Sprites: shapes ------------------------------------------------------------------------------

## A faceted prism from `foot`, `ln` px long, half width w, leaning `ang` radians from upright (+ = right).
## Three long faces (lit, mid, shaded) and a cut tip; hair-thin inner cracks and one white glint.
## ramp: 6 tones, dark -> light. The bottom 3 px sink one tone (the foot sits in the ground).
## `calm`: for whole stands: long faces a tone down, no light hairs, no glint; only the cut tip is bright.
static func prism(c: Image, foot: Vector2, ln: float, w: float, ang: float, ramp: Array, sd: int, glint: bool = true,
		calm: bool = false) -> void:
	var L := Px.img(c.get_width(), c.get_height())
	var u := Vector2(sin(ang), -cos(ang))
	var v := Vector2(cos(ang), sin(ang))
	var sh := maxf(1.0 - w * 1.5 / ln, 0.55)               # shoulder height
	var tipx := (Px.rand01(sd, 1, 3) - 0.6) * 0.5            # the tip sits a little off the axis
	var a := -0.34
	var b := 0.42
	var at := func(side: float, up: float) -> Vector2: return foot + v * (side * w) + u * (up * ln)
	var tip: Vector2 = at.call(tipx, 1.0)
	var s0: Vector2 = at.call(-1.0, sh - 0.03)
	var s1: Vector2 = at.call(a, sh - 0.09)
	var s2: Vector2 = at.call(b, sh - 0.07)
	var s3: Vector2 = at.call(1.0, sh + 0.02)
	var f0: Vector2 = at.call(-1.0, 0.0)
	var f1: Vector2 = at.call(a, -0.02)
	var f2: Vector2 = at.call(b, -0.02)
	var f3: Vector2 = at.call(1.0, 0.0)
	# whole silhouette first, so the faces can never leave a hole between them
	Px.poly(L, PackedVector2Array([f0, s0, tip, s3, f3]), ramp[2])
	Px.poly(L, PackedVector2Array([f0, s0, s1, f1]), ramp[3 if calm else 4])
	Px.poly(L, PackedVector2Array([f1, s1, s2, f2]), ramp[2 if calm else 3])
	Px.poly(L, PackedVector2Array([f2, s2, s3, f3]), ramp[1])
	Px.poly(L, PackedVector2Array([s0, tip, s1]), ramp[5])
	Px.poly(L, PackedVector2Array([s1, tip, s2]), ramp[4])
	Px.poly(L, PackedVector2Array([s2, tip, s3]), ramp[2])
	# inner cracks: short diagonal hairs on the lit and the mid face
	var nc := int(ln / 21.0) if w > 5.0 else 0            # slim ones stay clean: a stand of them must not glitter
	for i in nc:
		var up := 0.15 + 0.6 * (i + Px.rand01(sd, i, 5) * 0.7) / nc
		var p: Vector2 = at.call(lerpf(-0.75, -0.45, Px.rand01(sd, i, 6)), up)
		var q := p + (v * w * 0.55 + u * 2.6)
		if not calm:
			_tline(L, p, q, ramp[5])
		var p2: Vector2 = at.call(0.0, up + 0.1)
		if i % 2 == 0:
			_tline(L, p2, p2 + (v * w * 0.4 - u * 2.0), ramp[1 if calm else 2])
	var used := L.get_used_rect()
	for y in range(maxi(int(foot.y) - 2, used.position.y), used.end.y):
		for x in range(used.position.x, used.end.x):
			var col := L.get_pixel(x, y)
			if col.a > 0.5:
				var i := idx(ramp, col)
				if i > 0 and (y > int(foot.y) - 1 or Px.bayer(x, y) < 0.5):
					L.set_pixel(x, y, ramp[i - 1])
	if glint and not calm and ln > 24.0:
		var g: Vector2 = at.call(-0.72, sh - 0.16)
		Px.tint(L, int(g.x), int(g.y), P.WHITE)
		Px.tint(L, int(g.x), int(g.y) + 1, P.WHITE)
		if w > 5.0:
			Px.tint(L, int(g.x), int(g.y) + 2, P.WHITE)
			Px.tint(L, int(g.x) + 1, int(g.y) - 1, P.WHITE)
	on(c, L, ramp[0])

## A line that only touches opaque pixels.
static func _tline(im: Image, a: Vector2, b: Vector2, c: Color) -> void:
	var n := maxi(int(maxf(absf(b.x - a.x), absf(b.y - a.y))), 1)
	for i in n + 1:
		var p := a.lerp(b, float(i) / n)
		Px.tint(im, floori(p.x), floori(p.y), c)

## Tall faceted rock: foot centre (cx, gy), half width hw at the base, height h, top half width hw * taper.
## Voronoi facets, one flat tone each (left and top faces lit), a lit top-left rim, a crack, a sunk foot.
## `band` > 0: rock layers, every band px a darker course (rust pillars). ramp: 5 tones.
static func crag(c: Image, cx: float, gy: float, hw: float, h: float, sd: int, ramp: Array, taper: float = 0.55,
		lean: float = 0.0, band: float = 0.0, seam: Color = CLEAR) -> void:
	var L := Px.img(c.get_width(), c.get_height())
	var rows := maxi(2, roundi(h / (hw * 0.95)))
	var sx := PackedFloat32Array()
	var sy := PackedFloat32Array()
	var st := PackedFloat32Array()
	for r in rows + 1:
		for k in 3:
			var su := -0.72 + 0.72 * k + (Px.rand01(sd, r * 3 + k, 1) - 0.5) * 0.5
			var sv := (r + 0.5 * (k % 2) + (Px.rand01(sd, r * 3 + k, 2) - 0.5) * 0.5) / rows
			sx.append(su)
			sy.append(sv * h / hw)
			var t := 2.0 - su * 1.25 + (sv - 0.45) * 1.7 + (Px.rand01(sd, r * 3 + k, 4) - 0.5) * 0.9
			st.append(t)
	var top := gy - h
	for y in range(maxi(floori(top) - 1, 0), mini(int(gy) + 1, L.get_height())):
		var f := clampf((gy - y - 0.5) / h, 0.0, 1.0)
		var w := hw * lerpf(1.0, taper, pow(f, 0.8))
		w *= 0.93 + 0.14 * Px.noise(3.5, y, sd + 7, 5.0)                      # stepped flanks
		if f > 0.8:                                                             # a blunt rounded top
			w *= sqrt(maxf(1.0 - pow((f - 0.8) / 0.2, 2.0) * 0.86, 0.0))
		var xc := cx + lean * f * f
		var wl := w * (0.95 + 0.12 * Px.noise(y, 9.5, sd + 8, 6.0))
		for x in range(maxi(floori(xc - wl), 0), mini(ceili(xc + w), L.get_width())):
			var d := x + 0.5 - xc
			if d < -wl or d > w:
				continue
			var pu := d / hw
			var pv := f * h / hw
			var bi := 0
			var bd := 1e9
			for i in sx.size():
				var e := (sx[i] - pu) * (sx[i] - pu) + (sy[i] - pv) * (sy[i] - pv)
				if e < bd:
					bd = e
					bi = i
			var t := st[bi]
			if band > 0.0:
				var bb := (gy - y) / band + 0.35 * Px.noise(x, y, sd + 9, 7.0)
				if posmod(int(bb), 2) == 1:
					t -= 0.9
			if gy - y < 2.5:
				t -= 1.0
			L.set_pixel(x, y, tone(ramp, floori(t)))
	Px.edge_light(L, ramp[4], CLEAR)
	# a crack from high on the shaded side
	var kx := cx + lean * 0.4 + hw * 0.12
	var ky := gy - h * 0.72
	for i in int(h * 0.3):
		Px.tint(L, int(kx), int(ky) + i, ramp[0] if i % 4 != 3 else ramp[1])
		kx += (Px.rand01(sd, i, 12) - 0.42) * 1.3
	on(c, L, seam if seam.a > 0.0 else ramp[0])

## Low boulder: the house rock (plants.gd) in any 5-tone ramp, as its own layer.
static func rock(c: Image, cx: float, gy: float, rx: float, ry: float, sd: int, ramp: Array, seam: Color = CLEAR) -> void:
	var L := Px.img(c.get_width(), c.get_height())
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
	for y in range(maxi(floori(cy - ry) - 2, 0), mini(int(gy) + 1, L.get_height())):
		for x in range(maxi(floori(cx - rx) - 2, 0), mini(ceili(cx + rx) + 2, L.get_width())):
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
			L.set_pixel(x, y, tone(ramp, floori(t)))
	Px.edge_light(L, ramp[4], CLEAR)
	on(c, L, seam if seam.a > 0.0 else ramp[0])

## Round-shouldered lump lit from the top left (salt domes, puffballs): shaded_ellipse as its own layer.
static func dome(c: Image, cx: float, cy: float, rx: float, ry: float, ramp: Array, seam: Color, lo: int = 0) -> void:
	var L := Px.img(c.get_width(), c.get_height())
	Px.shaded_ellipse(L, cx, cy, rx, ry, ramp, lo, ramp.size() - 1, true)
	on(c, L, seam)

## Tapered limb from a to b (half widths wa -> wb), sagging sideways by `bow` px: lit on its left / upper
## side. Returns the end point. ramp: 4+ tones (uses 1..3).
static func limb(im: Image, a: Vector2, b: Vector2, wa: float, wb: float, bow: float, ramp: Array) -> Vector2:
	var n := maxi(int(a.distance_to(b) * 1.6), 2)
	var side := (b - a).normalized().orthogonal()
	for i in n + 1:
		var t := float(i) / n
		var p := a.lerp(b, t) + side * (sin(t * PI) * bow)
		var w := lerpf(wa, wb, t)
		var r := ceili(w)
		for y in range(floori(p.y - r), ceili(p.y + r) + 1):
			for x in range(floori(p.x - r), ceili(p.x + r) + 1):
				var dx := x + 0.5 - p.x
				var dy := y + 0.5 - p.y
				if dx * dx + dy * dy > maxf(w * w, 0.45):
					continue
				var u := (dx * 0.85 + dy * 0.5) / maxf(w, 0.6)
				Px.put(im, x, y, ramp[3] if u < -0.35 else (ramp[2] if u < 0.35 else ramp[1]))
	return b

## Tapered limb along the bent line a -> m -> b (a quadratic curve; half widths wa -> wb, `fat` px thicker half way),
## with 5 tones: a lit left edge, a deep right one. `dark` sinks every tone (a limb at the back).
static func bend(im: Image, a: Vector2, m: Vector2, b: Vector2, wa: float, wb: float, ramp: Array, fat: float = 0.0,
		dark: int = 0) -> void:
	var n := maxi(int((a.distance_to(m) + m.distance_to(b)) * 1.3), 2)
	for i in n + 1:
		var t := float(i) / n
		var p := a.lerp(m, t).lerp(m.lerp(b, t), t)
		var w := lerpf(wa, wb, t) + fat * sin(t * PI)
		var r := ceili(w)
		for y in range(floori(p.y - r), ceili(p.y + r) + 1):
			for x in range(floori(p.x - r), ceili(p.x + r) + 1):
				var dx := x + 0.5 - p.x
				var dy := y + 0.5 - p.y
				if dx * dx + dy * dy > maxf(w * w, 0.45):
					continue
				var u := (dx * 0.9 + dy * 0.42) / maxf(w, 0.6)
				var k := 4 if u < -0.62 else (3 if u < 0.05 else (2 if u < 0.56 else 1))
				Px.put(im, x, y, ramp[maxi(k - dark, 0)])

## Mushroom cap seen a little from above: gills under the rim, then a shaded dome with a scalloped rim.
## ramp: 5 tones, gill: 4 tones. `spots`: pale warts (rows of [u, v, r]).
static func cap(c: Image, cx: float, cy: float, hw: float, hh: float, ramp: Array, gill: Array, sd: int,
		spots: Array = [], wart: Array = []) -> void:
	var L := Px.img(c.get_width(), c.get_height())
	var dh := hh * 0.40
	var l := Px.LIGHT.normalized()
	# gill cone: rays from the stalk, lit on the left, dark toward the middle
	var gx := hw * 0.88
	var gy := dh * 1.30
	var gc := cy + dh * 0.62
	for y in range(floori(gc), ceili(gc + gy) + 1):
		for x in range(floori(cx - gx), ceili(cx + gx) + 1):
			var nx := (x + 0.5 - cx) / gx
			var ny := (y + 0.5 - gc) / gy
			var r2 := nx * nx + ny * ny
			if r2 > 1.0:
				continue
			var ray := posmod(roundi(nx * gx * (0.55 + 0.45 * absf(nx))), 3)
			var i := 2 if ray != 0 else 1
			if nx < -0.35 and ray == 1:
				i = 3
			if r2 > 0.80 or absf(nx) < 0.28:
				i -= 1
			L.set_pixel(x, y, tone(gill, i))
	var lob := maxi(5, roundi(hw / 3.2))
	var ph := Px.rand01(sd, 2, 2)
	for y in range(floori(cy - hh), ceili(cy + dh) + 1):
		for x in range(floori(cx - hw), ceili(cx + hw) + 1):
			var nx := (x + 0.5 - cx) / hw
			var ny := (y + 0.5 - cy) / (hh if y + 0.5 < cy else dh)
			var r2 := nx * nx + ny * ny
			var lim := 1.0
			if ny > 0.0:
				var fr := fposmod(nx * lob * 0.5 + ph, 1.0)
				lim = 1.0 - 0.13 * pow(absf(fr * 2.0 - 1.0), 2.0)
			if r2 > lim * lim:
				continue
			var n := Vector3(nx, ny * 0.8 - 0.15, sqrt(maxf(1.0 - r2, 0.0)) + 0.3).normalized()
			var t := clampf((n.dot(l) + 0.12) / 1.12, 0.0, 0.999) * 5.0
			if ny > 0.25 and r2 > lim * lim * 0.72:
				t -= 1.0                                                   # the lip turns away from the sky
			L.set_pixel(x, y, Plants._pick(ramp, t, x, y, 0.12))
	for s in spots:
		var px: float = cx + float(s[0]) * hw
		var py: float = cy + float(s[1]) * hh
		var r: float = s[2]
		for y in range(floori(py - r), ceili(py + r) + 1):
			for x in range(floori(px - r), ceili(px + r) + 1):
				var ex := (x + 0.5 - px) / r
				var ey := (y + 0.5 - py) / (r * 0.72)
				if ex * ex + ey * ey > 1.0:
					continue
				Px.tint(L, x, y, wart[2] if ey < 0.0 or ex < -0.2 else wart[1])
		Px.tint(L, int(px), int(py + r * 0.72) + 1, ramp[1])
	on(c, L, P.INK_SOFT)

## Fibrous stalk from y0 (hidden under the cap) down to gy: lit left, long wood grain, shade under the cap,
## a swollen foot. ramp: 5 tones.
static func stalk(c: Image, cx: float, y0: float, gy: int, w_top: float, w_bot: float, lean: float, sd: int,
		shade_to: float, ramp: Array) -> void:
	var L := Px.img(c.get_width(), c.get_height())
	for y in range(int(y0), gy + 1):
		var t := float(y - y0) / maxf(gy - y0, 1.0)
		var hw := lerpf(w_top, w_bot, t * t * t) * 0.5
		if gy - y < 5:
			hw += 1.6 * sin(clampf((gy - y + 1.0) / 5.0, 0.0, 1.0) * PI)
		var xc := cx + lean * (1.0 - t) * (1.0 - t)
		for x in range(floori(xc - hw), ceili(xc + hw)):
			var u := (x + 0.5 - xc) / hw
			var i := 4 if u < -0.62 else (3 if u < -0.1 else (2 if u < 0.5 else 1))
			var g := Px.hash3(x - int(lean * (1.0 - t)), (y + Px.hash3(x, 1, sd) % 9) / 9, sd) % 5
			if g == 0 and absf(u) < 0.8:
				i -= 1
			if y < shade_to:
				i -= 2 if y < shade_to - 2.0 else 1
			if y >= gy - 1:
				i -= 1
			Px.put(L, x, y, tone(ramp, i))
	on(c, L, P.INK_SOFT)

## What a felled thing leaves: a short round foot (half width hw, h high) that spreads at the ground, and its cut face
## seen from above: `face` = [rim, inner, heart]. The house stump's size (plants.gd). ramp: 5 tones.
static func stub(c: Image, cx: float, gy: int, hw: float, h: int, ramp: Array, face: Array, sd: int) -> void:
	var L := Px.img(c.get_width(), c.get_height())
	var top := gy - h
	for y in range(top, gy + 1):
		var t := float(y - top) / h
		var w := hw + t * t * t * 2.6
		for x in range(floori(cx - w), ceili(cx + w)):
			var u := (x + 0.5 - cx) / w
			if absf(u) > 1.0:
				continue
			var i := 3 if u < -0.45 else (2 if u < 0.3 else 1)
			if Px.hash3(x, 1, sd) % 4 == 0 and absf(u) < 0.8:
				i -= 1
			L.set_pixel(x, y, tone(ramp, i - int(y >= gy - 1)))
	var ry := hw * 0.5
	Px.ellipse(L, cx, top + 0.5, hw, ry + 0.5, face[0])
	Px.ellipse(L, cx + 0.3, top + 0.8, hw - 1.2, ry - 0.5, face[1])
	Px.ellipse(L, cx + 0.5, top + 0.9, hw * 0.42, ry * 0.42, face[2])
	on(c, L, P.INK_SOFT)

## Pixel-map sprite: rows of characters into `pal`; foot = bottom row centre (+ dx).
static func stamp(rows: Array, pal: Dictionary, side: int = 0, dx: int = 0, foot_up: int = 0) -> Dictionary:
	var w := 0
	for r: String in rows:
		w = maxi(w, r.length())
	var c := Px.img(w + 4, rows.size() + 4)
	Plants._stamp(c, 2, 2, rows, pal)
	return fin(c, Vector2i(2 + w / 2 + dx, 1 + rows.size() - foot_up), side)

# --- Grounds (64 x 64, tile on every side) --------------------------------------------------------

static func wput(im: Image, x: int, y: int, c: Color) -> void:
	im.set_pixel(posmod(x, N), posmod(y, N), c)

## Even spread of points over the wrapping cell (blue noise): no clumps, so no landmark repeats every 64 px.
static func spread(seed: int, r: float, tries: int = 1500) -> Array:
	var mask := PackedByteArray()
	mask.resize(N * N)
	mask.fill(0)
	var pts: Array = []
	var ri := ceili(r)
	for i in tries:
		var h := Px.hash3(i, 0, seed)
		var p := Vector2i(h % N, (h >> 8) % N)
		if mask[p.y * N + p.x] != 0:
			continue
		pts.append(p)
		for dy in range(-ri, ri + 1):
			for dx in range(-ri, ri + 1):
				if dx * dx + dy * dy < r * r:
					mask[posmod(p.y + dy, N) * N + posmod(p.x + dx, N)] = 1
	return pts

## Wrapped Voronoi cells of `pts`: [cell id per pixel, distance to the border per pixel (second - first)].
static func cells(pts: Array, squash: float = 1.0) -> Array:
	var id := PackedInt32Array()
	var edge := PackedFloat32Array()
	id.resize(N * N)
	edge.resize(N * N)
	var n := pts.size()
	var ax := PackedFloat32Array()
	var ay := PackedFloat32Array()
	for p in pts:
		ax.append(p.x)
		ay.append(p.y)
	for y in N:
		for x in N:
			var d1 := 1e9
			var d2 := 1e9
			var b := 0
			for i in n:
				var dx := absf(x - ax[i])
				if dx > 32.0:
					dx = 64.0 - dx
				var dy := absf(y - ay[i])
				if dy > 32.0:
					dy = 64.0 - dy
				dy *= squash
				var d := dx * dx + dy * dy
				if d < d1:
					d2 = d1
					d1 = d
					b = i
				elif d < d2:
					d2 = d
			id[y * N + x] = b
			edge[y * N + x] = sqrt(d2) - sqrt(d1)
	return [id, edge]

## Value noise that lies flat: `nx` by `ny` soft bumps to a tile, so patches are wider than they are tall.
static func wide(x: int, y: int, sd: int, nx: int, ny: int) -> float:
	var fx := float(x * nx) / N
	var fy := float(y * ny) / N
	var ix := int(fx)
	var iy := int(fy)
	var tx := fx - ix
	var ty := fy - iy
	tx = tx * tx * (3.0 - 2.0 * tx)
	ty = ty * ty * (3.0 - 2.0 * ty)
	var x1 := (ix + 1) % nx
	var y1 := (iy + 1) % ny
	return lerpf(lerpf(Px.rand01(ix, iy, sd), Px.rand01(x1, iy, sd), tx),
		lerpf(Px.rand01(ix, y1, sd), Px.rand01(x1, y1, sd), tx), ty)

## The calm floor under every strange ground: flat drifts of tone, no upright smudges.
static func soft(sd: int, tones: Array, cuts: Array, nx: int = 3, ny: int = 6) -> Image:
	var im := Px.img(N, N)
	for y in N:
		for x in N:
			var v := wide(x, y, sd, nx, ny) * 0.8 + wide(x, y, sd + 77, nx * 3, ny * 3) * 0.2
			var i := 0
			while i < cuts.size() and v > cuts[i]:
				i += 1
			im.set_pixel(x, y, tones[i])
	return im

## Loose sand or grit: soft patches, wind ripples (a lit stroke over a dark one), a few dark grains.
static func g_sand(seed: int, r: Array, ripple: float = 0.55, grain: float = 0.4) -> Image:
	var im := soft(seed, [r[1], r[2], r[2], r[3]], [0.12, 0.5, 0.80])
	Terrain._scatter(im, seed, 9, ripple, func(m: Image, x: int, y: int, h: int) -> void:
		for i in 3 + h % 3:
			var oy := 0 if i % 3 else -1
			wput(m, x + i, y + oy, r[3]); wput(m, x + i, y + oy + 1, r[1]))
	Terrain._scatter(im, seed + 5, 8, grain, func(m: Image, x: int, y: int, h: int) -> void:
		wput(m, x, y, r[1] if h % 3 else r[4]))
	return im

## A low step in bare rock: a lit lip, a dark foot that thins out at both ends, sometimes a crack running off it.
static func g_ledge(im: Image, p: Vector2i, sd: int, r: Array) -> void:
	var h := Px.hash3(p.x, p.y, sd)
	var n := 9 + h % 11
	var y := p.y
	for i in n:
		if i % 3 == 2:
			y += [-1, 0, 0, 1][Px.hash3(p.x + i, p.y, sd + 1) % 4]
		var thin := i < 2 or i > n - 4
		wput(im, p.x + i, y - 1, r[3])
		wput(im, p.x + i, y, r[1] if thin else r[0])
		if not thin:
			wput(im, p.x + i, y + 1, r[1])
	if h % 3 == 0:
		for i in 5:
			wput(im, p.x + n - 2 + i / 2, y + 1 + i, r[1])

## Bare rock floor: many small flat drifts of tone (one big pale one would show up once in every 64 px), low ledges,
## a few loose stones.
static func g_rock(seed: int, r: Array, ledge: float = 21.0, stones: float = 0.14) -> Image:
	var im := soft(seed, [r[1], r[2], r[2], r[3]], [0.24, 0.5, 0.79], 5, 11)
	for p: Vector2i in spread(seed + 11, ledge):
		g_ledge(im, p, seed + 13, r)
	Terrain._scatter(im, seed + 3, 12, stones, func(m: Image, x: int, y: int, h: int) -> void:
		var w := 2 + h % 2
		for i in w:
			wput(m, x + i, y, r[4]); wput(m, x + i, y + 1, r[3] if i < w - 1 else r[2])
			wput(m, x + i, y + 2, r[1]))
	return im

## Calm liquid body, built like the home sea: one tone, a few small flat glints (some light, some deep) and short
## dashes. The shader moves the rest.
static func g_water(seed: int, r: Array, dash: float = 0.3) -> Image:
	var im := Px.img(N, N)
	im.fill(r[2])
	for p: Vector2i in spread(seed, 19.0):
		var h := Px.hash3(p.x, p.y, seed + 1)
		if h % 5 > 2:
			continue
		var rx := 3.0 + h % 3
		var ry := 1.6 + 0.4 * ((h >> 3) % 2)
		for y in range(-3, 4):
			for x in range(-6, 7):
				if (x * x) / (rx * rx) + (y * y) / (ry * ry) <= 1.0:
					wput(im, p.x + x, p.y + y, r[1] if h % 5 == 2 else r[3])
	Terrain._scatter(im, seed + 2, 14, dash, func(m: Image, x: int, y: int, h: int) -> void:
		for i in 3 + h % 3:
			wput(m, x + i, y, r[3]))
	return im

## Rock face for the cliff wall: columns of slabs (terrain.gd _cliff) in any 5-tone ramp. `wide` = column px.
static func g_cliff(seed: int, m: Array, wide: int = 5, tall: int = 9) -> Image:
	var im := Px.img(N, N)
	im.fill(m[0])
	var x := 0
	var col := 0
	while x < N:
		var w := wide + Px.hash3(col, 0, seed) % 6
		if x + w > N - 4:
			w = N - x
		var y := -(Px.hash3(col, 1, seed) % 14)
		var first := y
		var k := 0
		while y < first + N:
			var sh := tall + Px.hash3(col, k + 2, seed) % 12
			if y + sh > first + N - 5:
				sh = first + N - y
			for yy in range(y + 1, y + sh):
				for xx in range(x + 1, x + w):
					var lx := xx - x
					var ly := yy - y
					if (lx == 1 or lx == w - 1) and (ly == 1 or ly == sh - 1):
						continue
					var t: Color = m[2]
					if ly == 1 or lx == 1: t = m[3]
					if lx == 1 and ly < 4: t = m[4]
					if lx >= w - 2 or ly >= sh - 2: t = m[1]
					wput(im, xx, yy, t)
			y += sh
			k += 1
		x += w
		col += 1
	return im

# --- The biome panel (biomes_sample.gd's region format; ids match the biome key) -------------------

const Hub = preload("res://game/art/recipes/biomes_sample.gd")

## One landscape in the hub's 32 x 36 tile format, the same layout for each strange biome so they compare:
## a ridge along the north, stands of "trees" in blocks, open ground with tufts, flowers and boulders, a lake
## in the south-east, the spare ground in the west, outcrops of rock. g: char -> grounds row for . f r s ~ ^ i b;
## names: {"tree", "boulder", "tuft", "flower", "bush"} -> sprite names; looks: shallow, foam, cliff, ...
static func panel(id: String, title: String, tag: String, g: Dictionary, names: Dictionary, looks: Dictionary,
		sd: int) -> Dictionary:
	var m := Hub.grid(".")
	for y in Hub.MAP_H:
		for x in Hub.MAP_W:
			var n := Px.noise(x, y, sd + 1, 4.0)
			if y < 3 + int(n * 3.0) + int(3.0 * clampf((10.0 - x) / 6.0, 0.0, 1.0)):
				Hub.put(m, x, y, "^")
	for c in [[6.0, 13.0, 5.5, 3.6], [21.5, 11.5, 6.5, 3.4], [6.0, 28.5, 4.5, 4.2], [18.0, 33.5, 6.0, 2.4], [29.0, 15.5, 3.0, 3.0]]:
		Hub.blob(m, c[0], c[1], c[2], c[3], "f", sd + 2, 0.4, ".")
	Hub.blob(m, 14.0, 7.6, 3.2, 1.6, "r", sd + 3, 0.35, "f.")
	Hub.blob(m, 27.5, 6.4, 2.6, 1.6, "r", sd + 4, 0.35, "f.")
	Hub.blob(m, 24.5, 25.0, 8.2, 6.4, "s", sd + 5, 0.2, "f.")
	Hub.blob(m, 24.5, 25.0, 7.0, 5.2, "~", sd + 6, 0.2, "s")
	Hub.blob(m, 27.5, 21.4, 2.6, 1.2, "i", sd + 7, 0.3, "~")
	Hub.blob(m, 3.5, 21.5, 3.2, 2.2, "b", sd + 8, 0.35, "f.")
	Hub.stamp(m, 11, 13, [
		"ffffffffff",
		"fffff.ffff",
		"fff.....ff",
		"ff........",
		"f.........",
		"..........",
		"........ss",
		".......ss~",
		"......ss~~",
		".....ss~~~",
		"....ss~~~~",
	])
	var o: Array = []
	var none := Rect2i(0, 0, 0, 0)
	Hub.scatter(m, "f", names["tree"], 0.72, sd + 11, o, true, none, 26, 6)
	Hub.scatter(m, ".", names["tuft"], 0.16, sd + 12, o, true, none, 24, 9)
	Hub.scatter(m, ".f", names["flower"], 0.09, sd + 13, o, false, none, 20, 9)
	Hub.scatter(m, ".r", names["boulder"], 0.045, sd + 14, o, false, none, 26, 4)
	Hub.scatter(m, ".", names["bush"], 0.03, sd + 15, o, true, none, 26, 3)
	Hub.scatter(m, ".", names["tree"], 0.02, sd + 16, o, true, none, 26, 5)
	var out := {"id": id, "title": title, "tag": tag, "grounds": g, "water": "~", "mountain": "^",
		"map": Hub.rows(m), "objects": o, "over": []}
	out.merge(looks)
	return out

# --- Later additions ------------------------------------------------------------------------------

## One 2x2 berry (plants.gd _berry without its leaf-green shade pixel).
static func berry(im: Image, x: int, y: int) -> void:
	Px.put(im, x, y, P.BERRY[3])
	Px.put(im, x + 1, y, P.BERRY[2])
	Px.put(im, x, y + 1, P.BERRY[2])
	Px.put(im, x + 1, y + 1, P.BERRY[1])
	Px.tint(im, x, y + 2, P.BERRY[0])
	Px.tint(im, x + 1, y + 2, P.BERRY[0])

## Broken chunks around a foot: small faceted rocks, back to front. at: rows of [dx, dy, rx, ry].
static func rubble(c: Image, cx: float, gy: float, at: Array, sd: int, ramp: Array) -> void:
	for i in at.size():
		var q: Array = at[i]
		rock(c, cx + q[0], gy + q[1], q[2], q[3], sd + i * 5, ramp)

## Flat angular plates: Voronoi cells, one tone each, a lit upper-left lip and a dark joint. tones: 3 plate
## tones (dark, mid, light) that most cells share, so the ground stays quiet.
static func g_plates(seed: int, r: Array, size: float, squash: float = 1.35, joint: float = 1.1) -> Image:
	var im := Px.img(N, N)
	var ce := cells(spread(seed, size), squash)
	var id: PackedInt32Array = ce[0]
	var ed: PackedFloat32Array = ce[1]
	for y in N:
		for x in N:
			var i := y * N + x
			var h := Px.hash3(id[i], 7, seed) % 10
			var t := 2 if h < 6 else (1 if h < 8 else 3)
			var c: Color = r[t]
			if ed[i] < joint:
				c = r[0] if (x + y) % 5 else r[1]
			else:
				var ul := posmod(y - 2, N) * N + posmod(x - 1, N)
				var dr := posmod(y + 2, N) * N + posmod(x + 1, N)
				if id[ul] != id[i]:
					c = r[mini(t + 1, 4)]
				elif id[dr] != id[i]:
					c = r[maxi(t - 1, 0)]
			im.set_pixel(x, y, c)
	return im

## Worn bedrock for high ground: one calm tone with small drifts. The joints between its plates show for a stretch
## (a dark hair, a lit lip under it) and silt up again, so no plate stands out and nothing repeats at a glance.
static func g_shelf(seed: int, r: Array, size: float, squash: float = 1.8) -> Image:
	var im := soft(seed + 21, [r[1], r[2], r[2], r[3]], [0.16, 0.5, 0.83], 5, 10)
	var ed: PackedFloat32Array = cells(spread(seed, size), squash)[1]
	for y in N:
		for x in N:
			var bare := wide(x, y, seed + 3, 5, 9)
			if bare < 0.46:
				continue
			if ed[y * N + x] < 0.9:
				im.set_pixel(x, y, r[0] if bare > 0.76 else r[1])
			elif ed[posmod(y - 1, N) * N + x] < 0.9:
				im.set_pixel(x, y, r[3])
	for p: Vector2i in spread(seed + 7, 17.0):
		wput(im, p.x, p.y, r[4]); wput(im, p.x + 1, p.y + 1, r[1])
	return im

## Rock face of tall prism columns (crystal walls, basalt): a lit left face, a mid face, a shaded face, slanted
## breaks where a column steps back. Wraps both ways.
static func g_columns(seed: int, r: Array, wide: int = 7) -> Image:
	var im := Px.img(N, N)
	var x := 0
	var col := 0
	while x < N:
		var w := wide + Px.hash3(col, 0, seed) % 4
		if x + w > N - 6:
			w = N - x
		var a := maxi(2, int(w * 0.32))
		var b := maxi(a + 2, int(w * 0.72))
		var b0 := Px.hash3(col, 1, seed) % N
		var gap := 22 + Px.hash3(col, 2, seed) % 14
		for yy in N:
			var up := posmod(yy - b0, N)
			var seg := 0 if up < gap else 1
			var into := up if seg == 0 else up - gap
			var dim := Px.hash3(col, 3 + seg, seed) % 3 == 0
			for k in w:
				var t := 3 if k < a else (2 if k < b else 1)
				if dim:
					t -= 1
				var cut := into - k / 3
				if cut >= 0 and cut < 2:
					t = 4 if k < b else 3
				elif into - k / 3 < 0:
					t = 0
				if k == w - 1:
					t = 0
				elif k == 0 and cut >= 2:
					t = mini(t + 1, 4)
				wput(im, x + k, yy, r[clampi(t, 0, 4)])
		x += w
		col += 1
	return im

## Rock face in flat courses (rust and salt cliffs): each course has a lit lip, a body of one tone and a dark
## undercut; short upright joints. Wraps both ways. `rows`: [height, body tone] top to bottom, heights sum to 64.
static func g_strata(seed: int, r: Array, rows: Array) -> Image:
	var im := Px.img(N, N)
	var top: Array = []
	var y0 := 0
	for q in rows:
		top.append(y0)
		y0 += q[0]
	for x in N:
		for i in rows.size():
			var a: int = top[i] + roundi((Px.noise(x, i * 9 + 3, seed, 8.0, N) - 0.5) * 4.0)
			var j := (i + 1) % rows.size()
			var b: int = (top[j] if j > 0 else N) + roundi((Px.noise(x, j * 9 + 3, seed, 8.0, N) - 0.5) * 4.0)
			var body: int = rows[i][1]
			var blk := Px.hash3(posmod(x + Px.hash3(i, 2, seed), N) / 8, i, seed + 3) % 4
			for y in range(a, b):
				var t := body
				if y - a < 1:
					t = body + 2
				elif y - a < 2 and blk != 0:
					t = body + 1
				elif b - y <= 1:
					t = 0
				elif b - y <= 2:
					t = body - 1
				elif blk == 0:
					t = body - 1
				wput(im, x, y, r[clampi(t, 0, 4)])
	for i in rows.size():                                  # joints: broken, never through a whole course
		for k in 3:
			var x := Px.hash3(i, k + 5, seed) % N
			var h: int = rows[i][0]
			for y in range(2, h - 2):
				if Px.hash3(y / 3, x, seed) % 4:
					wput(im, x, top[i] + y, r[0])
					wput(im, x + 1, top[i] + y, r[mini(int(rows[i][1]) + 1, 4)])
	return im
