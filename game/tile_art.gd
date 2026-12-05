extends RefCounted
## Placeholder pixel art generated in code (no downloaded assets).
## Atlas: 8 columns x 4 rows of 16 px tiles; tile id = terrain * VARIANTS + variant.

const Defs = preload("res://sim/defs.gd")
const T = Defs.Terrain
const VARIANTS := 4
const COLS := 8
const S := Defs.TILE_PX

static func _h(a: int, b: int, c: int) -> int:
	var h := (a * 374761393 + b * 668265263 + c * 2147483647) & 0xffffffff
	h = ((h ^ (h >> 13)) * 1274126177) & 0xffffffff
	return h ^ (h >> 16)

static func build_atlas() -> ImageTexture:
	var rows := ceili(float(Defs.TERRAIN_COUNT * VARIANTS) / COLS)
	var img := Image.create_empty(COLS * S, rows * S, false, Image.FORMAT_RGBA8)
	for t in Defs.TERRAIN_COUNT:
		for v in VARIANTS:
			var id := t * VARIANTS + v
			_paint(img, (id % COLS) * S, (id / COLS) * S, t, v)
	return ImageTexture.create_from_image(img)

static func _speckle(img: Image, ox: int, oy: int, base: Color, light: Color, dark: Color, seed: int, density: int) -> void:
	for y in S:
		for x in S:
			var r := _h(x, y, seed) % 100
			var c := base
			if r < density:
				c = light
			elif r < density * 2:
				c = dark
			img.set_pixel(ox + x, oy + y, c)

static func _disc(img: Image, ox: int, oy: int, cx: float, cy: float, rad: float, c: Color) -> void:
	for y in S:
		for x in S:
			if Vector2(x + 0.5 - cx, y + 0.5 - cy).length() <= rad:
				img.set_pixel(ox + x, oy + y, c)

static func _paint(img: Image, ox: int, oy: int, t: int, v: int) -> void:
	var seed := t * 31 + v * 7 + 3
	match t:
		T.GRASS:
			_speckle(img, ox, oy, Color8(86, 150, 70), Color8(110, 176, 84), Color8(70, 128, 58), seed, 9)
			if v == 3:
				img.set_pixel(ox + 5, oy + 6, Color8(240, 220, 90))
				img.set_pixel(ox + 11, oy + 10, Color8(230, 120, 150))
		T.FOREST:
			_speckle(img, ox, oy, Color8(62, 118, 52), Color8(76, 136, 62), Color8(50, 98, 42), seed, 8)
			var cx := 8.0 + float(v % 2) - 0.5
			var cy := 7.0 + float(v / 2) - 0.5
			_disc(img, ox, oy, cx + 1.0, cy + 2.0, 6.0, Color8(30, 66, 30))       # shadow
			img.fill_rect(Rect2i(ox + int(cx), oy + int(cy) + 4, 2, 4), Color8(96, 64, 40))
			_disc(img, ox, oy, cx, cy, 5.5, Color8(40, 104, 44))
			_disc(img, ox, oy, cx - 1.5, cy - 1.5, 2.5, Color8(70, 140, 62))
		T.ROCK:
			_speckle(img, ox, oy, Color8(128, 122, 108), Color8(150, 144, 128), Color8(104, 98, 88), seed, 12)
			_disc(img, ox, oy, 4.0 + v * 2, 10.0 - v, 2.5, Color8(92, 88, 84))
			_disc(img, ox, oy, 4.0 + v * 2 - 0.7, 9.3 - v, 1.2, Color8(168, 162, 150))
		T.SAND:
			_speckle(img, ox, oy, Color8(220, 200, 136), Color8(236, 220, 162), Color8(196, 176, 116), seed, 10)
		T.WATER:
			_speckle(img, ox, oy, Color8(52, 104, 184), Color8(64, 120, 200), Color8(46, 94, 170), seed, 6)
			var wy := 3 + v * 3
			for x in range(2 + v, 8 + v):
				img.set_pixel(ox + x, oy + wy, Color8(120, 170, 230))
		T.MOUNTAIN:
			_speckle(img, ox, oy, Color8(88, 84, 92), Color8(104, 100, 108), Color8(70, 66, 74), seed, 10)
			for y in range(2, 14):
				var half := (y - 2) / 2
				for x in range(8 - half, 8 + half + 1):
					var shade := Color8(128, 122, 130) if x < 8 else Color8(100, 96, 104)
					if y < 5 and v >= 2:
						shade = Color8(236, 240, 246)
					img.set_pixel(ox + x, oy + y, shade)
		T.ICE:
			_speckle(img, ox, oy, Color8(214, 232, 244), Color8(236, 246, 252), Color8(190, 212, 230), seed, 7)
			for i in 6:
				img.set_pixel(ox + 3 + i + v, oy + 4 + (i * (v + 1)) % 9, Color8(160, 190, 214))

## 16x16 hero placeholder: a small colonist in an orange suit.
static func build_hero() -> ImageTexture:
	var img := Image.create_empty(S, S, false, Image.FORMAT_RGBA8)
	var outline := Color8(30, 26, 32)
	var rows := [
		"................",
		"......oooo......",
		".....osssso.....",
		".....osesso.....",
		".....osssso.....",
		"......oooo......",
		"....oyyyyyyo....",
		"...oyyyyyyyyo...",
		"...oyywyyyyyo...",
		"...osyyyyyyso...",
		"....oyyyyyyo....",
		"....obbbbbbo....",
		"....obbo.bbo....",
		"....obbo.bbo....",
		"....oddo.ddo....",
		".....oo...oo....",
	]
	var pal := {"o": outline, "s": Color8(236, 196, 160), "e": Color8(40, 40, 60),
		"y": Color8(232, 132, 44), "w": Color8(250, 230, 120), "b": Color8(60, 72, 110), "d": Color8(48, 40, 36)}
	for y in S:
		for x in S:
			var ch: String = rows[y][x]
			if pal.has(ch):
				img.set_pixel(x, y, pal[ch])
	return ImageTexture.create_from_image(img)
