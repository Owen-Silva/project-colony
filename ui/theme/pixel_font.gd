extends RefCounted
## Project Colony's own bitmap font, built in code (no font file in the repo).
##
## Design: 5 px caps (7 rows tall), lowercase with a 5-row x-height, 2-row descenders, 1 px
## letter spacing, proportional widths (i, l, punctuation are narrow; digits are all 5 wide so
## counters never jitter). Glyph bitmaps live in GLYPHS below (rows top -> bottom, '#' = ink).
##
## Two faces, both FontFile bitmap fonts with fixed_size = SIZE (9) and
## fixed_size_scale_mode = INTEGER_ONLY, so a font_size of SIZE * k draws every font pixel as a
## crisp k x k block (use size_for(ui_scale)). Never use a font_size that is not a multiple of 9.
##   get_font()          plain glyphs (white, modulated by font_color). For body text on panels.
##   get_font_outlined() the same glyphs with a baked 1 px INK outline on all 8 sides plus a
##                       1 px deeper ink drop below. Readable over the busy world; Buttons,
##                       HudLabel and TitleLogo use it. font_color tints the fill; the ink is
##                       multiplied by it too (stays a near-black plum for light/warm colours).
## Why baked: Godot's font outline (outline_size) needs rasterised outline glyphs, which bitmap
## fonts do not have, so theme outline constants do nothing here. Shadows (font_shadow_color +
## shadow_offset_x/y) DO work with bitmap fonts and are used for the plain face where wanted.

const P = preload("res://game/art/palette.gd")

const SIZE := 9        # font pixels per line (ascent + descent) = the fixed_size
const ASCENT := 7      # rows above the baseline (cap height)
const DESCENT := 2

## Row strings separated by '/'. Missing trailing rows are blank. Width = longest row.
const GLYPHS := {
	" ": "...",
	"!": "#/#/#/#/#/./#",
	"\"": "#.#/#.#",
	"#": ".#.#./#####/.#.#./.#.#./.#.#./#####/.#.#.",
	"$": "..#../.####/#.#../.###./..#.#/####./..#..",
	"%": "##..#/##..#/...#./..#../.#.../#..##/#..##",
	"&": ".##../#..#./#.#../.#.../#.#.#/#..#./.##.#",
	"'": "#/#",
	"(": ".#/#./#./#./#./#./.#",
	")": "#./.#/.#/.#/.#/.#/#.",
	"*": "...../..#../#.#.#/.###./#.#.#/..#..",
	"+": "...../...../..#../..#../#####/..#../..#..",
	",": "../../../../../../.#/#.",
	"-": "..../..../..../..../####",
	".": "././././././#",
	"/": "....#/...#./...#./..#../.#.../.#.../#....",
	"0": ".###./#...#/#..##/#.#.#/##..#/#...#/.###.",
	"1": "..#../.##../..#../..#../..#../..#../.###.",
	"2": ".###./#...#/....#/...#./..#../.#.../#####",
	"3": ".###./#...#/....#/..##./....#/#...#/.###.",
	"4": "...#./..##./.#.#./#..#./#####/...#./...#.",
	"5": "#####/#..../####./....#/....#/#...#/.###.",
	"6": ".###./#..../#..../####./#...#/#...#/.###.",
	"7": "#####/....#/...#./..#../..#../..#../..#..",
	"8": ".###./#...#/#...#/.###./#...#/#...#/.###.",
	"9": ".###./#...#/#...#/.####/....#/....#/.###.",
	":": "./././#/././#",
	";": "../../../.#/../../.#/#.",
	"<": "...#/..#./.#../#.../.#../..#./...#",
	"=": "..../..../..../####/..../####",
	">": "#.../.#../..#./...#/..#./.#../#...",
	"?": ".###./#...#/....#/...#./..#../...../..#..",
	"@": ".###./#...#/#.###/#.#.#/#.###/#..../.###.",
	"A": ".###./#...#/#...#/#####/#...#/#...#/#...#",
	"B": "####./#...#/#...#/####./#...#/#...#/####.",
	"C": ".###./#...#/#..../#..../#..../#...#/.###.",
	"D": "####./#...#/#...#/#...#/#...#/#...#/####.",
	"E": "#####/#..../#..../####./#..../#..../#####",
	"F": "#####/#..../#..../####./#..../#..../#....",
	"G": ".###./#...#/#..../#.###/#...#/#...#/.####",
	"H": "#...#/#...#/#...#/#####/#...#/#...#/#...#",
	"I": "###/.#./.#./.#./.#./.#./###",
	"J": "....#/....#/....#/....#/#...#/#...#/.###.",
	"K": "#...#/#..#./#.#../##.../#.#../#..#./#...#",
	"L": "#..../#..../#..../#..../#..../#..../#####",
	"M": "#...#/##.##/#.#.#/#.#.#/#...#/#...#/#...#",
	"N": "#...#/##..#/#.#.#/#..##/#...#/#...#/#...#",
	"O": ".###./#...#/#...#/#...#/#...#/#...#/.###.",
	"P": "####./#...#/#...#/####./#..../#..../#....",
	"Q": ".###./#...#/#...#/#...#/#.#.#/#..#./.##.#",
	"R": "####./#...#/#...#/####./#.#../#..#./#...#",
	"S": ".###./#...#/#..../.###./....#/#...#/.###.",
	"T": "#####/..#../..#../..#../..#../..#../..#..",
	"U": "#...#/#...#/#...#/#...#/#...#/#...#/.###.",
	"V": "#...#/#...#/#...#/#...#/.#.#./.#.#./..#..",
	"W": "#...#/#...#/#...#/#.#.#/#.#.#/##.##/#...#",
	"X": "#...#/#...#/.#.#./..#../.#.#./#...#/#...#",
	"Y": "#...#/#...#/.#.#./..#../..#../..#../..#..",
	"Z": "#####/....#/...#./..#../.#.../#..../#####",
	"[": "###/#../#../#../#../#../###",
	"\\": "#..../.#.../.#.../..#../...#./...#./....#",
	"]": "###/..#/..#/..#/..#/..#/###",
	"^": "..#../.#.#./#...#",
	"_": "...../...../...../...../...../...../...../#####",
	"`": "#./.#",
	"a": "...../...../.###./....#/.####/#...#/.####",
	"b": "#..../#..../####./#...#/#...#/#...#/####.",
	"c": "..../..../.###/#.../#.../#.../.###",
	"d": "....#/....#/.####/#...#/#...#/#...#/.####",
	"e": "...../...../.###./#...#/#####/#..../.###.",
	"f": "..##/.#../####/.#../.#../.#../.#..",
	"g": "...../...../.####/#...#/#...#/#...#/.####/....#/.###.",
	"h": "#..../#..../####./#...#/#...#/#...#/#...#",
	"i": "#/./#/#/#/#/#",
	"j": "..#/.../..#/..#/..#/..#/..#/..#/##.",
	"k": "#.../#.../#..#/#.#./##../#.#./#..#",
	"l": "#./#./#./#./#./#./.#",
	"m": "...../...../####./#.#.#/#.#.#/#.#.#/#.#.#",
	"n": "...../...../####./#...#/#...#/#...#/#...#",
	"o": "...../...../.###./#...#/#...#/#...#/.###.",
	"p": "...../...../####./#...#/#...#/#...#/####./#..../#....",
	"q": "...../...../.####/#...#/#...#/#...#/.####/....#/....#",
	"r": "..../..../#.##/##../#.../#.../#...",
	"s": "...../...../.####/#..../.###./....#/####.",
	"t": ".#../.#../####/.#../.#../.#../..##",
	"u": "...../...../#...#/#...#/#...#/#...#/.####",
	"v": "...../...../#...#/#...#/#...#/.#.#./..#..",
	"w": "...../...../#...#/#.#.#/#.#.#/#.#.#/.#.#.",
	"x": "...../...../#...#/.#.#./..#../.#.#./#...#",
	"y": "...../...../#...#/#...#/#...#/#...#/.####/....#/.###.",
	"z": "...../...../#####/...#./..#../.#.../#####",
	"{": "..#/.#./.#./#../.#./.#./..#",
	"|": "#/#/#/#/#/#/#/#/#",
	"}": "#../.#./.#./..#/.#./.#./#..",
	"~": "...../...../...../.##.#/#.##.",
}

## Beyond ASCII, drawn but kept out of GLYPHS (world names still fold to GLYPHS, test_uifix2). Lane music: the
## in-game music credit names "écrivain" and uses a middle dot.
const EXTRA := {
	"é": "...#./..#../.###./#...#/#####/#..../.###.",
	"·": "././././#",
	"\u2713": "...../....#/...##/#.##./###../.#.../.....",   # tick (lane v024-simp: levels "What it needs")
	"\u2717": "...../#...#/.#.#./..#../.#.#./#...#/.....",   # cross
}

static var _plain: FontFile = null
static var _outlined: FontFile = null
static var _bitmaps := {}   # char -> Image (white glyph, SIZE rows tall, ASCENT rows above baseline)

static func get_font() -> FontFile:
	if _plain == null:
		_plain = _build(false)
	return _plain

static func get_font_outlined() -> FontFile:
	if _outlined == null:
		_outlined = _build(true)
	return _outlined

## The font_size to use for `ui_scale` (k = 2 makes 2x2 art px per font pixel, for titles).
static func size_for(ui_scale: int, k: int = 1) -> int:
	return SIZE * ui_scale * k

## One glyph as a white-on-transparent Image, SIZE rows tall (row ASCENT-1 sits on the baseline).
## Unknown characters fall back to '?'.
static func glyph(ch: String) -> Image:
	if _bitmaps.has(ch):
		return _bitmaps[ch]
	var src: String = GLYPHS.get(ch, EXTRA.get(ch, GLYPHS["?"]))
	var rows := src.split("/", true)
	var w := 0
	for r in rows:
		w = maxi(w, r.length())
	var im := Image.create_empty(w, SIZE, false, Image.FORMAT_RGBA8)
	for y in mini(rows.size(), SIZE):
		var r: String = rows[y]
		for x in r.length():
			if r[x] == "#":
				im.set_pixel(x, y, Color.WHITE)
	_bitmaps[ch] = im
	return im

## Advance of `text` in font pixels (unscaled, plain face, single line).
static func text_width(text: String) -> int:
	var w := 0
	for i in text.length():
		w += glyph(text[i]).get_width() + 1
	return maxi(w - 1, 0)

## The 8-neighbour ink ring plus a 1 px deeper drop around a white glyph (outlined face).
static func outlined_glyph(g: Image, ink: Color = P.INK) -> Image:
	var w := g.get_width() + 2
	var h := g.get_height() + 3
	var im := Image.create_empty(w, h, false, Image.FORMAT_RGBA8)
	for y in g.get_height():
		for x in g.get_width():
			if g.get_pixel(x, y).a < 0.5:
				continue
			for dy in range(0, 4):
				for dx in range(0, 3):
					if dy == 3 and dx != 1:
						continue
					im.set_pixel(x + dx, y + dy, ink)
	for y in g.get_height():
		for x in g.get_width():
			if g.get_pixel(x, y).a >= 0.5:
				im.set_pixel(x + 1, y + 1, Color.WHITE)
	return im

## Every code point the font draws: printable ASCII plus EXTRA.
static func _codes() -> Array:
	var out: Array = range(32, 127)
	for k in EXTRA:
		out.append(String(k).unicode_at(0))
	return out

static func _build(outlined: bool) -> FontFile:
	var f := FontFile.new()
	f.fixed_size = SIZE
	f.fixed_size_scale_mode = TextServer.FIXED_SIZE_SCALE_INTEGER_ONLY
	f.antialiasing = TextServer.FONT_ANTIALIASING_NONE
	f.hinting = TextServer.HINTING_NONE
	f.subpixel_positioning = TextServer.SUBPIXEL_POSITIONING_DISABLED
	f.generate_mipmaps = false
	f.allow_system_fallback = false
	f.modulate_color_glyphs = true   # font_color multiplies the (RGBA) glyph texture
	var sz := Vector2i(SIZE, 0)
	var pad := 1 if outlined else 0
	# Lay every glyph out in one strip texture.
	var ims := {}
	var total_w := 1
	for code in _codes():
		var ch := String.chr(code)
		var g := glyph(ch)
		var im := outlined_glyph(g) if outlined else g
		ims[code] = im
		total_w += im.get_width() + 1
	var atlas_h := SIZE + 3 * pad + 2
	var atlas := Image.create_empty(total_w, atlas_h, false, Image.FORMAT_RGBA8)
	var x := 1
	for code in _codes():
		var im: Image = ims[code]
		var gw := im.get_width()
		var gh := im.get_height()
		atlas.blit_rect(im, Rect2i(Vector2i.ZERO, im.get_size()), Vector2i(x, 1))
		var plain_w := gw - 2 * pad
		f.set_glyph_texture_idx(0, sz, code, 0)
		f.set_glyph_uv_rect(0, sz, code, Rect2(x, 1, gw, gh))
		f.set_glyph_size(0, sz, code, Vector2(gw, gh))
		f.set_glyph_offset(0, sz, code, Vector2(-pad, -ASCENT - pad))
		f.set_glyph_advance(0, SIZE, code, Vector2(plain_w + 1, 0))
		x += gw + 1
	f.set_texture_image(0, sz, 0, atlas)
	f.set_cache_ascent(0, SIZE, ASCENT + pad)
	f.set_cache_descent(0, SIZE, DESCENT + 2 * pad)
	return f
