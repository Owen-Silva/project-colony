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
		T.BUSH, T.BUSH_PICKED:
			# A round, dark blue-green bush with a dark rim and a ground shadow, so it reads
			# against grass at any zoom; a ripe one carries big red berries.
			_speckle(img, ox, oy, Color8(86, 150, 70), Color8(110, 176, 84), Color8(70, 128, 58), seed, 9)
			var bx := 8.0 + float(v % 2) - 0.5
			_disc(img, ox, oy, bx + 1.0, 10.5, 6.2, Color8(40, 72, 36))       # shadow
			_disc(img, ox, oy, bx, 8.5, 6.0, Color8(22, 46, 30))              # rim
			_disc(img, ox, oy, bx, 8.5, 5.0, Color8(36, 96, 64))              # body (bluer than grass)
			_disc(img, ox, oy, bx - 1.5, 6.8, 2.2, Color8(62, 132, 88))       # highlight
			if t == T.BUSH:
				for q: Vector2i in [Vector2i(-3, -1), Vector2i(1, -3), Vector2i(2, 1), Vector2i(-2, 3), Vector2i(-1, 0), Vector2i(3, -1)]:
					var px := int(bx) + q.x + (v % 2)
					var py := 9 + q.y
					img.fill_rect(Rect2i(ox + px - 1, oy + py - 1, 2, 2), Color8(214, 28, 56))
					img.set_pixel(ox + px - 1, oy + py - 1, Color8(255, 150, 160))
			else:
				for q: Vector2i in [Vector2i(-2, 0), Vector2i(2, 2)]:
					img.set_pixel(ox + int(bx) + q.x, oy + 9 + q.y, Color8(120, 80, 60))   # bare twigs
		T.BOULDER:
			_speckle(img, ox, oy, Color8(86, 150, 70), Color8(110, 176, 84), Color8(70, 128, 58), seed, 9)
			var cx2 := 7.5 + float(v % 2)
			_disc(img, ox, oy, cx2 + 1.0, 10.0, 4.6, Color8(50, 90, 44))
			_disc(img, ox, oy, cx2, 9.0, 4.4, Color8(120, 116, 110))
			_disc(img, ox, oy, cx2 - 1.2, 7.8, 2.0, Color8(160, 156, 148))
		T.STUMP:
			_speckle(img, ox, oy, Color8(70, 130, 58), Color8(92, 150, 72), Color8(58, 110, 48), seed, 9)
			_disc(img, ox, oy, 8.0, 10.0, 3.2, Color8(96, 64, 40))
			_disc(img, ox, oy, 8.0, 9.6, 2.2, Color8(196, 160, 110))
			img.set_pixel(ox + 8, oy + 9, Color8(150, 112, 70))
		T.DIRT:
			_speckle(img, ox, oy, Color8(134, 104, 72), Color8(150, 120, 86), Color8(116, 90, 62), seed, 10)
		T.GRAVEL:
			_speckle(img, ox, oy, Color8(140, 134, 122), Color8(168, 162, 150), Color8(110, 104, 96), seed, 22)
		T.FARMLAND, T.CROP, T.RIPE:
			_speckle(img, ox, oy, Color8(110, 78, 50), Color8(124, 90, 60), Color8(96, 66, 42), seed, 8)
			for y in [2, 6, 10, 14]:
				for x in S:
					img.set_pixel(ox + x, oy + y, Color8(84, 58, 36))
			if t != T.FARMLAND:
				var leaf := Color8(110, 190, 80) if t == T.CROP else Color8(226, 190, 70)
				for y in [1, 5, 9, 13]:
					for x in range(2 + (v % 2), 15, 4):
						img.set_pixel(ox + x, oy + y, leaf)
						img.set_pixel(ox + x, oy + y - 1 if y > 0 else oy + y, leaf.lightened(0.2))
						if t == T.RIPE:
							img.set_pixel(ox + x + 1, oy + y, Color8(240, 214, 110))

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

# --- Colony art ---------------------------------------------------------------------

static func _img(w: int, h: int) -> Image:
	return Image.create_empty(w, h, false, Image.FORMAT_RGBA8)

static func _box(img: Image, r: Rect2i, fill: Color, edge: Color) -> void:
	img.fill_rect(r, edge)
	img.fill_rect(r.grow(-1), fill)

## Building sprite, footprint-sized (16 px per tile), drawn from the top-left tile.
static func build_building(kind: String, w: int, h: int) -> ImageTexture:
	var img := _img(w * S, h * S)
	var ol := Color8(40, 30, 26)
	var wood := Color8(150, 104, 62)
	var dark := Color8(104, 70, 42)
	match kind:
		"crate":
			_box(img, Rect2i(2, 4, 12, 10), wood, ol)
			img.fill_rect(Rect2i(3, 8, 10, 1), dark)
			img.fill_rect(Rect2i(7, 5, 2, 8), Color8(200, 170, 80))
		"shelter":
			for y in range(4, 28):
				var half := (y - 4) * 13 / 24
				for x in range(16 - half, 16 + half + 1):
					img.set_pixel(x, y, Color8(214, 196, 150) if x < 16 else Color8(184, 166, 124))
			img.fill_rect(Rect2i(14, 18, 4, 10), Color8(70, 56, 44))
			img.fill_rect(Rect2i(15, 2, 2, 4), dark)
		"storage", "woodcutter", "quarry", "forager", "farm", "sawmill":
			var wall: Color = {"storage": Color8(150, 110, 70), "woodcutter": Color8(140, 100, 64), "quarry": Color8(130, 126, 118),
				"forager": Color8(160, 120, 80), "farm": Color8(170, 70, 56), "sawmill": Color8(146, 108, 72)}[kind]
			var roof: Color = {"storage": Color8(96, 70, 50), "woodcutter": Color8(64, 110, 60), "quarry": Color8(90, 90, 96),
				"forager": Color8(150, 60, 80), "farm": Color8(110, 44, 38), "sawmill": Color8(80, 80, 110)}[kind]
			_box(img, Rect2i(3, 12, 26, 18), wall, ol)
			_box(img, Rect2i(1, 4, 30, 10), roof, ol)
			img.fill_rect(Rect2i(13, 20, 6, 10), Color8(60, 44, 34))
			match kind:
				"storage":
					_box(img, Rect2i(22, 22, 8, 8), wood, ol)
					_box(img, Rect2i(2, 22, 8, 8), wood, ol)
				"woodcutter":
					for i in 3:
						_box(img, Rect2i(20, 21 + i * 3, 11, 3), Color8(120, 82, 48), ol)
						img.set_pixel(29, 22 + i * 3, Color8(210, 180, 130))
				"quarry":
					_box(img, Rect2i(19, 22, 6, 6), Color8(168, 162, 150), ol)
					_box(img, Rect2i(24, 24, 6, 6), Color8(150, 144, 134), ol)
				"forager":
					_box(img, Rect2i(21, 22, 9, 7), Color8(190, 150, 90), ol)
					for i in 4:
						img.set_pixel(23 + i * 2, 23, Color8(210, 40, 70))
				"farm":
					img.fill_rect(Rect2i(4, 14, 24, 1), Color8(240, 236, 220))
					img.fill_rect(Rect2i(13, 20, 6, 1), Color8(240, 236, 220))
				"sawmill":
					for y in 12:
						for x in 12:
							if Vector2(x - 5.5, y - 5.5).length() < 5.8:
								img.set_pixel(19 + x, 18 + y, Color8(190, 196, 204) if (x + y) % 3 else Color8(120, 126, 134))
					img.set_pixel(25, 24, ol)
		"campfire":
			for i in 8:
				var a := TAU * i / 8.0
				img.set_pixel(8 + int(round(cos(a) * 5.0)), 9 + int(round(sin(a) * 4.0)), Color8(120, 116, 110))
			img.fill_rect(Rect2i(5, 9, 6, 2), dark)
			_disc(img, 0, 0, 8.0, 8.0, 2.6, Color8(236, 120, 40))
			_disc(img, 0, 0, 8.0, 8.6, 1.4, Color8(250, 220, 90))
	return ImageTexture.create_from_image(img)

## Construction site: dirt floor with a timber frame.
static func build_site(w: int, h: int) -> ImageTexture:
	var img := _img(w * S, h * S)
	var pw := w * S
	var ph := h * S
	img.fill_rect(Rect2i(1, 1, pw - 2, ph - 2), Color8(120, 92, 62, 200))
	var beam := Color8(200, 156, 96)
	var ol := Color8(70, 50, 30)
	for r in [Rect2i(1, 1, pw - 2, 2), Rect2i(1, ph - 3, pw - 2, 2), Rect2i(1, 1, 2, ph - 2), Rect2i(pw - 3, 1, 2, ph - 2)]:
		img.fill_rect(r, beam)
	for i in mini(pw, ph) - 4:
		img.set_pixel(2 + i, 2 + i, ol)
		img.set_pixel(pw - 3 - i, 2 + i, ol)
	return ImageTexture.create_from_image(img)

## Colonist placeholder (smaller than the hero, blue overalls). 16x16 canvas, feet at y=14.
static func build_colonist() -> ImageTexture:
	var img := _img(S, S)
	var rows := [
		"................",
		"................",
		"................",
		"................",
		"......ooo.......",
		".....osss o.....",
		".....osseo......",
		"......ooo.......",
		".....obbbo......",
		"....obbbbbo.....",
		"....osbbbso.....",
		".....obbbo......",
		".....odod.......",
		".....odod.......",
		"......o.o.......",
		"................",
	]
	var pal := {"o": Color8(30, 26, 32), "s": Color8(226, 180, 140), "e": Color8(40, 40, 60), "b": Color8(70, 120, 190), "d": Color8(56, 50, 44)}
	for y in S:
		for x in S:
			var ch: String = rows[y][x]
			if pal.has(ch):
				img.set_pixel(x, y, pal[ch])
	return ImageTexture.create_from_image(img)

## 8x8 icons for carried goods / output piles, indexed by Defs.Res.
static func build_goods() -> Array:
	var out: Array = []
	var ol := Color8(30, 26, 32)
	for r in Defs.RES_COUNT:
		var img := _img(8, 8)
		match r:
			Defs.Res.LOGS:
				_box(img, Rect2i(0, 2, 8, 4), Color8(130, 88, 50), ol)
				img.set_pixel(6, 3, Color8(214, 180, 126)); img.set_pixel(6, 4, Color8(214, 180, 126))
			Defs.Res.STONE:
				_box(img, Rect2i(1, 1, 6, 6), Color8(150, 146, 138), ol)
				img.set_pixel(2, 2, Color8(190, 186, 178))
			Defs.Res.FOOD:
				for p in [Vector2i(2, 3), Vector2i(5, 3), Vector2i(3, 5), Vector2i(4, 2)]:
					img.fill_rect(Rect2i(p.x - 1, p.y - 1, 2, 2), Color8(200, 36, 64))
			Defs.Res.PLANKS:
				_box(img, Rect2i(0, 1, 8, 3), Color8(214, 176, 112), ol)
				_box(img, Rect2i(0, 4, 8, 3), Color8(200, 160, 96), ol)
		out.append(ImageTexture.create_from_image(img))
	return out

# --- Stage 1B art ------------------------------------------------------------------------

static func _rows(rows: Array, pal: Dictionary) -> ImageTexture:
	var img := _img(rows[0].length(), rows.size())
	for y in rows.size():
		for x in rows[y].length():
			var ch: String = rows[y][x]
			if pal.has(ch):
				img.set_pixel(x, y, pal[ch])
	return ImageTexture.create_from_image(img)

## Grazer: a small tan, long-necked herd animal. 16x12, faces right, feet at y=11.
static func build_grazer() -> ImageTexture:
	return _rows([
		"............oo..",
		"...........ohho.",
		"...........ohheo",
		"..........ohhho.",
		"..oooooooohhho..",
		".ohhhhhhhhhhho..",
		"ohwhhhhhhhhhho..",
		".ohhhwwwwhhhho..",
		"..ohhhhhhhhho...",
		"..olo.olo.olo...",
		"..olo.olo.olo...",
		"..oo..oo..oo....",
	], {"o": Color8(52, 36, 26), "h": Color8(196, 150, 96), "w": Color8(236, 214, 170), "e": Color8(20, 16, 16), "l": Color8(120, 84, 52)})

## Night stalker: a low, dark, spiky shape with glowing eyes. 16x12, faces right.
static func build_stalker() -> ImageTexture:
	return _rows([
		"................",
		"...o..o..o......",
		"..oko.oko.oko...",
		".okkkokkkokkko..",
		"okkkkkkkkkkkkkoo",
		"okkkkkkkkkkeekko",
		".okkkkkkkkkkkkko",
		"..okkkkkkkkkkoo.",
		"..okoookoookoo..",
		"..oko..oko..oko.",
		"..oo...oo...oo..",
		"................",
	], {"o": Color8(10, 8, 16), "k": Color8(52, 40, 74), "e": Color8(255, 236, 90)})

## Soft radial light (white centre fading to transparent) for the 2D-lights option.
static func build_light(size: int) -> ImageTexture:
	var img := _img(size, size)
	var c := (size - 1) * 0.5
	for y in size:
		for x in size:
			var d := Vector2(x - c, y - c).length() / c
			var a := clampf(1.0 - d, 0.0, 1.0)
			img.set_pixel(x, y, Color(1, 1, 1, a * a))
	return ImageTexture.create_from_image(img)
