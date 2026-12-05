extends RefCounted
## Valley Dawn's own sprites, drawn with the art system's toolkit (game/art/px.gd) and palette, in the
## same recipe style: 1 px INK outline, top-left light, 3-4 crisp tones, SHADOW-coloured ground shadows.
## The shared art set has no birds, smoke, mist or logo glow, so they live here (design folder only).
## Everything is built once per process and cached (`get_art()`).

const Px = preload("res://game/art/px.gd")
const P = preload("res://game/art/palette.gd")

## Gull, seen from above, 3 wing poses (15x8). X = body. Light top edge, cool under edge, ink outline.
const BIRD := [
	["X.............X",
	 "XX...........XX",
	 ".XX.........XX.",
	 "..XXX.....XXX..",
	 "....XXX.XXX....",
	 ".....XXXXX.....",
	 "......XXX......",
	 ".......X......."],
	["...............",
	 "...............",
	 ".XXX.......XXX.",
	 "XXXXXX...XXXXXX",
	 "...XXXXXXXXX...",
	 "......XXX......",
	 ".......X.......",
	 "..............."],
	["...............",
	 "...............",
	 "......XXX......",
	 "...XXXXXXXXX...",
	 ".XXXX.XXX.XXXX.",
	 "XX.....X.....XX",
	 "X.............X",
	 "..............."],
]

static var _cached: Dictionary = {}

static func get_art() -> Dictionary:
	if _cached.is_empty():
		_cached = build()
	return _cached

static func build() -> Dictionary:
	var out := {}
	var birds: Array[Texture2D] = []
	var bird_shadows: Array[Texture2D] = []
	for f in BIRD:
		birds.append(ImageTexture.create_from_image(_bird(f, false)))
		bird_shadows.append(ImageTexture.create_from_image(_bird(f, true)))
	out["birds"] = birds
	out["bird_shadows"] = bird_shadows
	var puffs: Array[Texture2D] = []
	for r in [3, 5, 7, 9]:
		puffs.append(ImageTexture.create_from_image(_puff(r)))
	out["puffs"] = puffs
	out["noise"] = _noise_tex()
	return out

static func _bird(rows: Array, shadow: bool) -> Image:
	var h := rows.size() + 2
	var w: int = (rows[0] as String).length() + 2
	var im := Px.img(w, h)
	for y in rows.size():
		var row: String = rows[y]
		for x in row.length():
			if row[x] == "X":
				im.set_pixel(x + 1, y + 1, P.SHADOW if shadow else P.WOOL[2])
	if shadow:
		return im
	Px.edge_light(im, P.WHITE, P.WOOL[0])
	Px.outline(im, P.INK)
	return im

## A chunky smoke puff: cel-shaded warm grey ball with a soft ink-plum outline (smoke is lighter than
## solid objects, so the outline is INK_SOFT, not INK).
static func _puff(r: int) -> Image:
	var s := r * 2 + 4
	var im := Px.img(s, s)
	var ramp := [P.WOOL[0], P.WOOL[1], P.CLOTH_CREAM[3], P.WHITE]
	Px.shaded_ellipse(im, s / 2.0, s / 2.0, r, r * 0.9, ramp, 0, 3, true)
	Px.outline(im, P.INK_SOFT)
	return im

## 64x64 tileable two-octave value noise (R8, repeat) for the mist and the river sheen.
static func _noise_tex() -> ImageTexture:
	var n := 64
	var im := Image.create_empty(n, n, false, Image.FORMAT_R8)
	for y in n:
		for x in n:
			var v := Px.noise(x, y, 811, 16.0, n) * 0.65 + Px.noise(x, y, 812, 8.0, n) * 0.35
			im.set_pixel(x, y, Color(v, 0, 0))
	return ImageTexture.create_from_image(im)

## The soft logo glow: a wide ellipse in 5 hard alpha bands with a 1-step ordered dither between bands,
## drawn at art scale (scale it by ui_scale with nearest filtering).
static func glow_image(w: int, h: int) -> Image:
	var im := Px.img(w, h)
	var bands := 5
	for y in h:
		for x in w:
			var nx := (x + 0.5 - w / 2.0) / (w / 2.0)
			var ny := (y + 0.5 - h / 2.0) / (h / 2.0)
			var d := 1.0 - sqrt(nx * nx + ny * ny)
			if d <= 0.0:
				continue
			var f := d * bands
			var i := int(f)
			if f - i > 0.5 and Px.bayer(x, y) < (f - i - 0.5) * 2.0:
				i += 1
			if i <= 0:
				continue
			var a := float(i) / bands
			var c: Color = P.BRASS[4].lerp(P.GLOW, 1.0 - a)
			im.set_pixel(x, y, Color(c.r, c.g, c.b, 0.22 + a * a * 0.7))
	return im
