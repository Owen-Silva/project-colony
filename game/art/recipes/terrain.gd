extends RefCounted
## Ground materials: one tileable 64x64 texture per ground type (2x2 tiles, so the pattern repeats
## less often), layered into a Texture2DArray that game/art/terrain.gdshader samples. Transitions,
## outlines, cliffs, foam and water motion happen in the shader, not here.
## Layer order = the order of add_ground calls (the shader gets the index per terrain id).

const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")
const N := 64

static func build(s, seed: int) -> void:
	s.add_ground("grass", _grass(seed))
	s.add_ground("forest", _forest(seed + 1))
	s.add_ground("rock", _rock(seed + 2))
	s.add_ground("sand", _sand(seed + 3))
	s.add_ground("water", _water(seed + 4))
	s.add_ground("mountain", _mountain(seed + 5))
	s.add_ground("ice", _ice(seed + 6))
	s.add_ground("dirt", _dirt(seed + 7))
	s.add_ground("gravel", _gravel(seed + 8))
	s.add_ground("farmland", _farmland(seed + 9))
	s.add_ground("cliff", _cliff(seed + 10))

## Fill with tone by thresholded tileable noise: tones[i] where noise passes cuts[i-1].
static func _base(seed: int, tones: Array, cuts: Array, cell: float, fine: float = 0.3) -> Image:
	# `fine` = weight of the half-cell octave: lower gives rounder, calmer patches (fewer angular shards).
	var im := Px.img(N, N)
	for y in N:
		for x in N:
			var v := Px.noise(x, y, seed, cell, N) * (1.0 - fine) + Px.noise(x, y, seed + 77, cell * 0.5, N) * fine
			var i := 0
			while i < cuts.size() and v > cuts[i]:
				i += 1
			im.set_pixel(x, y, tones[i])
	return im

## Scatter a small stamp on a jittered grid (wraps, so the texture tiles).
static func _scatter(im: Image, seed: int, step: int, chance: float, stamp: Callable) -> void:
	for gy in range(0, N, step):
		for gx in range(0, N, step):
			if Px.rand01(gx, gy, seed) > chance:
				continue
			var x := gx + Px.hash3(gx, gy, seed + 1) % step
			var y := gy + Px.hash3(gx, gy, seed + 2) % step
			stamp.call(im, x, y, Px.hash3(gx, gy, seed + 3))

static func _wput(im: Image, x: int, y: int, c: Color) -> void:
	im.set_pixel(posmod(x, N), posmod(y, N), c)

static func _grass(seed: int) -> Image:
	# Clean lawn (look-lk3): mostly the mid LAWN tone, a few soft round lighter patches and rare small dark ones,
	# sparse blades (lit tip, shaded root), a rare flower pair. No all-over clump speckle: the ground reads as a few
	# strong tones, objects add the detail.
	var g := P.LAWN
	var im := _base(seed, [g[1], g[2], g[2], g[3]], [0.17, 0.5, 0.75], 16.0, 0.15)
	_scatter(im, seed + 4, 8, 0.5, func(m: Image, x: int, y: int, h: int) -> void:
		if h % 3 == 0:   # a small V: two lit tips over a shaded root
			_wput(m, x, y, g[3]); _wput(m, x + 2, y, g[3]); _wput(m, x + 1, y + 1, g[1])
		else:            # one blade
			_wput(m, x, y, g[4] if h % 5 == 1 else g[3]); _wput(m, x, y + 1, g[1]))
	_scatter(im, seed + 9, 32, 0.35, func(m: Image, x: int, y: int, h: int) -> void:
		var c: Color = P.FLOWER[h % 4]
		_wput(m, x, y, c); _wput(m, x + 1, y, c); _wput(m, x, y + 1, g[1]))
	return im

static func _forest(seed: int) -> Image:
	var f := P.FOREST_FLOOR
	var im := _base(seed, [f[0], f[1], f[1], f[2]], [0.22, 0.55, 0.85], 9.0)
	_scatter(im, seed + 4, 4, 0.9, func(m: Image, x: int, y: int, h: int) -> void:
		_wput(m, x, y, f[2]); _wput(m, x + 1, y, f[2]); _wput(m, x, y + 1, f[0]); _wput(m, x + 1, y + 1, f[0]))
	_scatter(im, seed, 9, 0.5, func(m: Image, x: int, y: int, h: int) -> void:
		var c: Color = f[3] if h % 6 else P.LEAF_AUTUMN[2]
		_wput(m, x, y, c); _wput(m, x + 1, y, c); _wput(m, x, y + 1, f[0]))
	return im

static func _rock(seed: int) -> Image:
	# Bare stone (look-lk3): broad tone patches, a few long meandering cracks (dark seam, lit lower lip) and
	# small pebbles lit from the top left; fewer, longer marks than the old short strokes, so no plate pattern.
	var r := P.STONE
	var im := _base(seed, [r[1], r[2], r[2], r[3]], [0.2, 0.5, 0.77], 14.0, 0.2)
	_scatter(im, seed, 16, 0.85, func(m: Image, x: int, y: int, h: int) -> void:
		var len := 7 + h % 8
		var dy := 0
		var dir := 1 if (h >> 3) & 1 == 1 else -1
		for i in len:
			if i > 0 and (h >> (4 + i % 11)) & 1 == 1:
				dy += dir
			_wput(m, x + i, y + dy, r[0])
			_wput(m, x + i, y + dy + 1, r[3]))
	_scatter(im, seed + 5, 11, 0.35, func(m: Image, x: int, y: int, h: int) -> void:
		_wput(m, x, y, r[4]); _wput(m, x + 1, y, r[3]); _wput(m, x, y + 1, r[3]); _wput(m, x + 1, y + 1, r[1]))
	return im

static func _sand(seed: int) -> Image:
	var sd := P.SAND
	var im := _base(seed, [sd[1], sd[2], sd[2], sd[3]], [0.22, 0.5, 0.78], 12.0)
	# Wind ripples: wavy 3-4 px strokes, dark under light.
	_scatter(im, seed, 8, 0.75, func(m: Image, x: int, y: int, h: int) -> void:
		for i in 4:
			var oy := 0 if i % 3 else -1
			_wput(m, x + i, y + oy, sd[3]); _wput(m, x + i, y + oy + 1, sd[1]))
	_scatter(im, seed + 5, 7, 0.4, func(m: Image, x: int, y: int, h: int) -> void:
		_wput(m, x, y, sd[0]))
	return im

static func _water(seed: int) -> Image:
	# Clean flat teal (look-lk3, Tiny Swords): the mid TEAL body (deep enough for the white foam to pop) with a few
	# broad, slightly lighter patches. No marks: the shader draws the moving swells, the foam and the shallows.
	var w := P.TEAL
	return _base(seed, [w[2], w[2], w[3]], [0.3, 0.7], 21.0, 0.15)

static func _mountain(seed: int) -> Image:
	# Rocky highland: ridged crack network (dark seam, lit lip above), tone patches, loose rocks.
	var m := P.MOUNTAIN
	var im := _base(seed, [m[2], m[3], m[3], m[4]], [0.28, 0.6, 0.86], 12.0)
	for y in N:
		for x in N:
			var r := absf(Px.noise(x, y, seed + 11, 14.0, N) - 0.5)
			if r < 0.035:
				im.set_pixel(x, y, m[0])
				im.set_pixel(x, posmod(y - 1, N), m[4])
			elif r < 0.07:
				im.set_pixel(x, y, m[1])
	_scatter(im, seed, 9, 0.75, func(img: Image, x: int, y: int, h: int) -> void:
		_wput(img, x, y, m[4]); _wput(img, x + 1, y, m[4]); _wput(img, x + 2, y, m[3])
		_wput(img, x, y + 1, m[2]); _wput(img, x + 1, y + 1, m[1]); _wput(img, x + 2, y + 1, m[1])
		_wput(img, x + 1, y + 2, m[0]))
	return im

static func _cliff(seed: int) -> Image:
	# Rock face: columns of rounded slabs; lit left/top edges, shaded right/bottom, dark seams.
	var m := P.MOUNTAIN
	var im := Px.img(N, N)
	im.fill(m[0])
	var x := 0
	var col := 0
	while x < N:
		var w := 5 + Px.hash3(col, 0, seed) % 6
		if x + w > N - 4:
			w = N - x
		var y := -(Px.hash3(col, 1, seed) % 14)
		var k := 0
		while y < N:
			var sh := 9 + Px.hash3(col, k + 2, seed) % 12
			for yy in range(y + 1, y + sh):
				for xx in range(x + 1, x + w):
					var lx := xx - x
					var ly := yy - y
					var corner := (lx == 1 or lx == w - 1) and (ly == 1 or ly == sh - 1)
					if corner:
						continue
					var t: Color = m[2]
					if ly == 1 or lx == 1: t = m[3]
					if lx == 1 and ly < 4: t = m[4]
					if lx >= w - 2 or ly >= sh - 2: t = m[1]
					if t == m[2] and Px.rand01(xx, yy, seed) > 0.9: t = m[3]
					im.set_pixel(posmod(xx, N), posmod(yy, N), t)
			y += sh
			k += 1
		x += w
		col += 1
	return im

static func _ice(seed: int) -> Image:
	var c := P.ICE
	var im := _base(seed, [c[1], c[2], c[2], c[3]], [0.25, 0.55, 0.8], 14.0)
	_scatter(im, seed, 10, 0.6, func(m: Image, x: int, y: int, h: int) -> void:
		for i in 5:
			_wput(m, x + i, y - i / 2, c[0] if i % 2 == 0 else c[1])
		_wput(m, x + 1, y + 2, c[3]); _wput(m, x + 2, y + 2, c[3]))
	return im

static func _dirt(seed: int) -> Image:
	var d := P.DIRT
	var im := _base(seed, [d[1], d[2], d[2], d[3]], [0.28, 0.55, 0.8], 10.0)
	_scatter(im, seed, 6, 0.7, func(m: Image, x: int, y: int, h: int) -> void:
		_wput(m, x, y, d[3]); _wput(m, x + 1, y, d[3]); _wput(m, x, y + 1, d[0]); _wput(m, x + 1, y + 1, d[1]))
	return im

static func _gravel(seed: int) -> Image:
	var g := P.GRAVEL
	var im := _base(seed, [g[0], g[1], g[1], g[2]], [0.3, 0.6, 0.85], 8.0)
	_scatter(im, seed, 4, 0.9, func(m: Image, x: int, y: int, h: int) -> void:
		var w := 2 + h % 2
		for i in w:
			_wput(m, x + i, y, g[3]); _wput(m, x + i, y + 1, g[2])
		_wput(m, x, y + 2, g[0]); _wput(m, x + w - 1, y + 2, g[0]))
	return im

static func _farmland(seed: int) -> Image:
	# Furrows every 8 px (4 per tile): lit ridge, body, dark groove; clods for texture.
	var f := P.FARMLAND
	var im := Px.img(N, N)
	for y in N:
		var r := y % 8
		var t: Color = f[2]
		if r == 0: t = f[3]
		elif r >= 6: t = f[0] if r == 7 else f[1]
		for x in N:
			var c := t
			if r > 0 and r < 6 and Px.rand01(x, y, seed) > 0.9:
				c = f[3] if r < 3 else f[1]
			im.set_pixel(x, y, c)
	return im
