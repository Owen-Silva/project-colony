extends RefCounted
## Code-drawn HUD pieces for the theme (game_theme.gd) and a few loose HUD images.
## Every piece is drawn at 1x in art pixels, then scaled by an integer ui_scale with nearest
## filtering when it becomes a StyleBoxTexture (see box()), so pixels stay crisp.
## Look: carved warm wood (UI_WOOD), parchment wells (PARCHMENT), brass trim (BRASS), 1 art px
## INK outlines, cel bevels lit from the top-left. Corners are carved chamfers, not round.
## Rule for 9-slices: everything that stretches (the middle row/column) is uniform along the
## stretch direction; details (rivets, brackets, emblems) live inside the texture margins.

const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")
const PixelFont = preload("res://ui/theme/pixel_font.gd")

const CUT1 := [1]
const CUT2 := [2, 1]
const CUT3 := [3, 2, 1]
const CLEAR := Color(0, 0, 0, 0)

# --- Generic carved plate --------------------------------------------------------------------

## A chamfered rect filled in rings from the outside in. `bands` = Array of Dictionaries
## {t = thickness (omit on the last band = fill), c = colour, hi = top/left colour, lo =
## bottom/right colour}. Ring depth is the 4-neighbour distance to the outside, so bands follow
## the chamfered corners.
static func plate(w: int, h: int, cut: Array, bands: Array) -> Image:
	var im := Px.img(w, h)
	var d := _dist(w, h, cut)
	for y in h:
		for x in w:
			var k: int = d[y * w + x]
			if k == 0:
				continue
			var band: Dictionary = bands[bands.size() - 1]
			var acc := 0
			for b: Dictionary in bands:
				if not b.has("t"):
					band = b
					break
				acc += int(b["t"])
				if k <= acc:
					band = b
					break
			var c: Color = band["c"]
			if band.has("hi") or band.has("lo"):
				if _dd(d, w, h, x, y - 1) < k:
					c = band.get("hi", c)
				elif _dd(d, w, h, x, y + 1) < k:
					c = band.get("lo", c)
				elif _dd(d, w, h, x - 1, y) < k:
					c = band.get("hi", c)
				elif _dd(d, w, h, x + 1, y) < k:
					c = band.get("lo", c)
			im.set_pixel(x, y, c)
	return im

static func _dd(d: PackedInt32Array, w: int, h: int, x: int, y: int) -> int:
	if x < 0 or y < 0 or x >= w or y >= h:
		return 0
	return d[y * w + x]

## Manhattan distance to the outside of the chamfered rect (0 = outside).
static func _dist(w: int, h: int, cut: Array) -> PackedInt32Array:
	var d := PackedInt32Array()
	d.resize(w * h)
	const BIG := 1 << 20
	for y in h:
		var ry := mini(y, h - 1 - y)
		var c: int = cut[ry] if ry < cut.size() else 0
		for x in w:
			d[y * w + x] = BIG if (x >= c and x < w - c) else 0
	for y in h:
		for x in w:
			var i := y * w + x
			if d[i] == 0:
				continue
			d[i] = mini(d[i], mini(_dd(d, w, h, x, y - 1), _dd(d, w, h, x - 1, y)) + 1)
	for y in range(h - 1, -1, -1):
		for x in range(w - 1, -1, -1):
			var i := y * w + x
			if d[i] == 0:
				continue
			d[i] = mini(d[i], mini(_dd(d, w, h, x, y + 1), _dd(d, w, h, x + 1, y)) + 1)
	return d

static func ink(t: int = 1) -> Dictionary:
	return {"t": t, "c": P.INK}

static func wood(t: int, light: int = 2) -> Dictionary:
	return {"t": t, "c": P.UI_WOOD[light], "hi": P.UI_WOOD[mini(light + 1, 4)], "lo": P.UI_WOOD[maxi(light - 1, 0)]}

static func brass(t: int) -> Dictionary:
	return {"t": t, "c": P.BRASS[2], "hi": P.BRASS[3], "lo": P.BRASS[1]}

## 1 px inset ring: shadow on the top/left inner edge, a lighter lip bottom/right.
static func inset(c: Color, shadow: Color, lip: Color) -> Dictionary:
	return {"t": 1, "c": c, "hi": shadow, "lo": lip}

static func fill(c: Color) -> Dictionary:
	return {"c": c}

## Mirror a top-left decoration into all four corners of `im`.
static func four_corners(im: Image, deco: Image, x: int, y: int) -> void:
	var w := im.get_width()
	var h := im.get_height()
	var dw := deco.get_width()
	var dh := deco.get_height()
	Px.paste(im, deco, x, y)
	var fx := deco.duplicate() as Image
	fx.flip_x()
	Px.paste(im, fx, w - x - dw, y)
	var fy := deco.duplicate() as Image
	fy.flip_y()
	Px.paste(im, fy, x, h - y - dh)
	var fxy := fx.duplicate() as Image
	fxy.flip_y()
	Px.paste(im, fxy, w - x - dw, h - y - dh)

## A 2x2 brass rivet (lit top-left).
static func rivet() -> Image:
	var r := Px.img(2, 2)
	r.set_pixel(0, 0, P.BRASS[4]); r.set_pixel(1, 0, P.BRASS[3])
	r.set_pixel(0, 1, P.BRASS[3]); r.set_pixel(1, 1, P.BRASS[1])
	return r

## Brass L-bracket for panel corners (top-left orientation), ink outlined.
static func bracket(leg: int = 7) -> Image:
	var b := Px.img(leg + 2, leg + 2)
	Px.rect(b, 1, 1, leg, 2, P.BRASS[2])
	Px.rect(b, 1, 1, 2, leg, P.BRASS[2])
	Px.edge_light(b, P.BRASS[4], P.BRASS[1])
	b.set_pixel(2, 2, P.BRASS[0])     # the nail
	Px.outline(b, P.INK)
	return b

# --- Pieces (each returns {im, m = texture margins [l,t,r,b], c = content margins, ex = expand}) -

static func slot() -> Dictionary:
	var im := plate(24, 24, CUT2, [ink(), wood(2, 3), {"t": 1, "c": P.INK_SOFT},
		inset(P.PARCHMENT[2], P.PARCHMENT[1], P.PARCHMENT[2]), fill(P.PARCHMENT[2])])
	for p in [Vector2i(2, 2), Vector2i(21, 2), Vector2i(2, 21), Vector2i(21, 21)]:
		im.set_pixel(p.x, p.y, P.BRASS[3])
	return {"im": im, "m": [6, 6, 6, 6], "c": [4, 4, 4, 4]}

## The chosen slot: brass frame 2 art px bigger on every side (expand margin), brighter well.
static func slot_selected() -> Dictionary:
	var im := plate(28, 28, CUT3, [ink(), {"t": 1, "c": P.BRASS[3], "hi": P.BRASS[4], "lo": P.BRASS[2]},
		{"t": 2, "c": P.BRASS[2], "hi": P.BRASS[3], "lo": P.BRASS[1]}, {"t": 1, "c": P.INK_SOFT},
		inset(P.PARCHMENT[3], P.PARCHMENT[2], P.PARCHMENT[3]), fill(P.PARCHMENT[3])])
	im.set_pixel(4, 2, P.WHITE); im.set_pixel(3, 3, P.WHITE); im.set_pixel(2, 4, P.WHITE)
	return {"im": im, "m": [8, 8, 8, 8], "c": [4, 4, 4, 4], "ex": [2, 2, 2, 2]}

## The hotbar tray: a dark carved recess in a wood frame, brass rivets at the corners.
static func slot_bar() -> Dictionary:
	var im := plate(32, 32, CUT3, [ink(), wood(3, 2), {"t": 1, "c": P.INK_SOFT},
		inset(P.UI_WOOD[1], P.UI_WOOD[0], P.UI_WOOD[1]), fill(P.UI_WOOD[1])])
	four_corners(im, rivet(), 3, 3)
	return {"im": im, "m": [8, 8, 8, 8], "c": [5, 5, 5, 5]}

## The top resource strip: parchment plaque in a light wood frame.
static func resource_bar() -> Dictionary:
	var im := plate(24, 24, CUT2, [ink(), wood(2, 3), {"t": 1, "c": P.INK_SOFT},
		inset(P.PARCHMENT[2], P.PARCHMENT[1], P.PARCHMENT[3]), fill(P.PARCHMENT[2])])
	for p in [Vector2i(2, 2), Vector2i(21, 2), Vector2i(2, 21), Vector2i(21, 21)]:
		im.set_pixel(p.x, p.y, P.BRASS[3])
	return {"im": im, "m": [6, 6, 6, 6], "c": [7, 5, 7, 5]}

## Big panel: thick carved wood frame, brass corner brackets, parchment with faint fibres.
static func game_panel() -> Dictionary:
	var w := 48
	var im := plate(w, w, CUT3, [ink(), wood(3, 2), {"t": 1, "c": P.INK_SOFT},
		inset(P.PARCHMENT[2], P.PARCHMENT[1], P.PARCHMENT[3]), fill(P.PARCHMENT[2])])
	for y in range(13, w - 13):
		for x in range(13, w - 13):
			var r := Px.hash3(x, y, 77) % 100
			if r < 3:
				im.set_pixel(x, y, P.PARCHMENT[3])
			elif r < 5:
				im.set_pixel(x, y, P.PARCHMENT[1].lerp(P.PARCHMENT[2], 0.5))
	four_corners(im, bracket(7), 0, 0)
	return {"im": im, "m": [13, 13, 13, 13], "c": [11, 10, 11, 10], "tile": true}

## Buttons: a carved wood face on a 2 px darker lip with little brass corner caps;
## `state` = normal|hover|pressed|disabled. Pressed drops the face 1 art px onto the lip.
static func button(state: String) -> Dictionary:
	var w := 24
	var h := 21
	var face: Array = [P.UI_WOOD[3], P.UI_WOOD[4], P.UI_WOOD[2]]     # c, hi, lo
	var rim: Color = P.INK
	var trim := true
	match state:
		"hover": face = [P.UI_WOOD[4], P.BRASS[4], P.UI_WOOD[3]]
		"pressed": face = [P.UI_WOOD[2], P.UI_WOOD[1], P.UI_WOOD[3]]
		"disabled":
			var g := P.MOUNTAIN[1]
			face = [P.UI_WOOD[2].lerp(g, 0.55), P.UI_WOOD[3].lerp(g, 0.55), P.UI_WOOD[1].lerp(g, 0.55)]
			rim = P.INK.lerp(P.MOUNTAIN[0], 0.3)
			trim = false
	var bands := [{"t": 1, "c": rim}, {"t": 1, "c": face[0], "hi": face[1], "lo": face[2]}, fill(face[0])]
	var im := Px.img(w, h)
	var top := 1 if state == "pressed" else 0
	Px.paste(im, plate(w, h - top, CUT2, [{"t": 1, "c": rim}, fill(P.UI_WOOD[0] if trim else rim)]), 0, top)
	var f := plate(w, h - 3, CUT2, bands)
	# Grain: one darker seam under the top bevel (in the margin, never stretched).
	Px.rect(f, 4, 3, w - 8, 1, face[0].lerp(P.UI_WOOD[1], 0.35))
	if trim:
		var cap := Px.img(3, 3)
		Px.rect(cap, 0, 0, 3, 1, P.BRASS[3]); Px.rect(cap, 0, 1, 1, 2, P.BRASS[2])
		cap.set_pixel(0, 0, P.BRASS[4])
		four_corners(f, cap, 1, 1)
	Px.paste(im, f, 0, top)
	# content: 8 px sides; the label sinks with the face when pressed.
	return {"im": im, "m": [5, 5 + top, 5, 7 - top], "c": [8, 3 + top, 8, 5 - top]}

## Keyboard focus ring: a brass line 1 art px outside the control.
static func focus_ring(w: int = 24, h: int = 20) -> Dictionary:
	var im := plate(w + 2, h + 2, CUT3, [{"t": 1, "c": P.BRASS[3]}, fill(CLEAR)])
	return {"im": im, "m": [4, 4, 4, 4], "c": [0, 0, 0, 0], "ex": [1, 1, 1, 1]}

## World list rows: plain parchment with a seam / hover outline / selected brass highlight.
static func world_row(state: String) -> Dictionary:
	var w := 24
	var h := 16
	var im := Px.img(w, h)
	match state:
		"normal":
			Px.rect(im, 2, h - 1, w - 4, 1, P.PARCHMENT[1])
		"hover":
			im = plate(w, h, CUT2, [{"t": 1, "c": P.PARCHMENT[0]}, inset(P.PARCHMENT[3], P.WHITE, P.PARCHMENT[3]),
				fill(P.PARCHMENT[3])])
		"pressed":
			im = plate(w, h, CUT2, [ink(), {"t": 1, "c": P.BRASS[3], "hi": P.BRASS[4], "lo": P.BRASS[2]},
				fill(P.BRASS[4])])
			Px.rect(im, 3, 3, 2, h - 6, P.ROOF[2])
			Px.rect(im, 3, 3, 1, h - 6, P.ROOF[3])
	return {"im": im, "m": [6, 4, 6, 4], "c": [9, 4, 7, 4]}

static func tooltip() -> Dictionary:
	var im := plate(16, 16, CUT1, [ink(), {"t": 1, "c": P.PARCHMENT[3], "hi": P.WHITE, "lo": P.PARCHMENT[1]},
		fill(P.PARCHMENT[3])])
	return {"im": im, "m": [3, 3, 3, 3], "c": [5, 4, 5, 4]}

## Lane play-fix: the row under the cursor in an open drop-down list (parchment panel: tooltip()).
static func list_hover() -> Dictionary:
	var im := plate(16, 12, CUT1, [{"t": 1, "c": P.BRASS[2]}, fill(P.BRASS[4])])
	return {"im": im, "m": [3, 3, 3, 3], "c": [0, 0, 0, 0]}

## A drop-down list's mark: a small ink ring, filled roof red on the chosen row.
static func list_mark(on: bool, k: int) -> ImageTexture:
	var im := Px.img(7, 7)
	for y in 7:
		for x in 7:
			var d := (x - 3) * (x - 3) + (y - 3) * (y - 3)
			if d <= 10:
				im.set_pixel(x, y, P.INK_SOFT if d > 5 else (P.ROOF[2] if on else P.PARCHMENT[1]))
	im.resize(7 * k, 7 * k, Image.INTERPOLATE_NEAREST)
	return ImageTexture.create_from_image(im)

static func console_box() -> Dictionary:
	var im := plate(16, 16, CUT2, [{"t": 1, "c": Color(P.INK, 0.9)},
		{"t": 1, "c": Color(P.INK_SOFT, 0.8), "hi": Color(P.UI_WOOD[2], 0.85), "lo": Color(P.INK_SOFT, 0.8)},
		fill(P.UI_DIM)])
	return {"im": im, "m": [4, 4, 4, 4], "c": [6, 5, 6, 5]}

static func line_edit() -> Dictionary:
	var well := P.INK.lerp(P.INK_SOFT, 0.45)
	var im := plate(16, 14, CUT1, [ink(), inset(well, P.INK, P.INK_SOFT), fill(well)])
	return {"im": im, "m": [3, 3, 3, 3], "c": [5, 3, 5, 3]}

## Default ProgressBar: slim carved channel + a green fill (stamina-style).
static func bar_bg() -> Dictionary:
	var im := plate(16, 10, CUT2, [ink(), wood(1, 2), inset(P.INK_SOFT, P.INK, P.INK_SOFT), fill(P.INK_SOFT)])
	return {"im": im, "m": [4, 4, 4, 4], "c": [3, 1, 3, 1]}

static func bar_fill(ramp: Array = P.STAMINA) -> Dictionary:
	var im := plate(16, 10, CUT2, [{"t": 2, "c": CLEAR}, {"t": 1, "c": ramp[2], "hi": ramp[3], "lo": ramp[1]},
		fill(ramp[2])])
	return {"im": im, "m": [4, 4, 4, 4], "c": [0, 0, 0, 0]}

# --- Hero health: carved capsule + brass medallion with a red life gem ------------------------
# Texture 28x18. Left margin (0..17) = medallion, middle tile (18..23) = one 6 px segment,
# right margin (24..27) = channel end + frame. The fill texture has the same layout with the
# medallion and frame transparent, so ProgressBar's full-rect fill lines up with the channel.

const HB_W := 28
const HB_H := 18
const HB_L := 18
const HB_R := 4

static func health_bg(medal: Image = null) -> Dictionary:
	var im := Px.img(HB_W, HB_H)
	var cap := plate(HB_W - 8, 12, CUT2, [ink(), wood(2, 2), inset(P.INK_SOFT, P.INK, P.INK_SOFT), fill(P.INK_SOFT)])
	Px.paste(im, cap, 8, 3)
	# Empty-segment notches (same column as the fill's notches).
	for y in range(6, 12):
		if im.get_pixel(HB_L + 5, y) == P.INK_SOFT:
			im.set_pixel(HB_L + 5, y, P.INK)
	Px.paste(im, life_medallion() if medal == null else medal, 0, 0)
	return {"im": im, "m": [HB_L, 6, HB_R, 6], "c": [HB_L + 1, 9, HB_R + 1, 9], "tile": true}

## Hero breath (swim lane): the Health capsule with the bubble medallion; fill = health_fill(BREATH).
static func breath_bg() -> Dictionary:
	return health_bg(breath_medallion())

## The breath fill's ramp (dark -> light, as P.HEALTH): water blue.
const BREATH := [P.WATER[1], P.WATER[2], P.WATER[3], P.WATER[4]]
## Out of breath, the flash's dark beat (the bright beat is the plain health fill).
const BREATH_DIM := [P.HEALTH[0], P.HEALTH[0], P.HEALTH[1], P.HEALTH[1]]

static func health_fill(ramp: Array = P.HEALTH) -> Dictionary:
	var bg: Image = health_bg()["im"]
	var im := Px.img(HB_W, HB_H)
	var rows := [3, 2, 2, 2, 2, 1]
	for y in range(6, 12):
		for x in range(HB_L, HB_W - 3):
			var b := bg.get_pixel(x, y)
			if b != P.INK_SOFT and b != P.INK:
				continue
			var c: Color = ramp[rows[y - 6]]
			if x == HB_L + 5:
				c = ramp[2] if y == 6 else ramp[1]       # segment notch
			if x == HB_W - 4:
				c = ramp[3]                               # bright leading edge
			im.set_pixel(x, y, c)
	return {"im": im, "m": [HB_L, 6, HB_R, 6], "c": [0, 0, 0, 0], "tile": true}

## Low-health fill (hot orange-red); swap it in below ~30% (GameTheme.health_fill_low()).
static func health_fill_low() -> Dictionary:
	return health_fill([P.FIRE[0], P.FIRE[1], P.FIRE[2], P.FIRE[3]])

## 18x18 brass medallion holding a faceted red gem (our health emblem; not a heart).
static func life_medallion() -> Image:
	var m := Px.img(18, 18)
	Px.shaded_ellipse(m, 9, 9, 7.5, 7.5, P.BRASS, 1, 4)
	Px.ellipse(m, 9, 9, 5.5, 5.5, P.BRASS[0])
	Px.outline(m, P.INK)
	var g := Px.img(18, 18)
	Px.poly(g, PackedVector2Array([Vector2(9, 4.5), Vector2(13.5, 9), Vector2(9, 13.5), Vector2(4.5, 9)]), P.HEALTH[2])
	for y in 18:
		for x in 18:
			if g.get_pixel(x, y).a < 0.5:
				continue
			if x + y < 17 and x < 9:
				g.set_pixel(x, y, P.HEALTH[3])
			elif x + y > 18:
				g.set_pixel(x, y, P.HEALTH[1])
	Px.outline(g, P.INK)
	g.set_pixel(7, 7, P.WHITE)
	g.set_pixel(8, 6, P.WHITE)
	Px.paste(m, g, 0, 0)
	return m

## 18x18 brass medallion holding a water-blue air bubble (the breath emblem; health's gem is red and faceted,
## this one is round, so the two bars never read alike).
static func breath_medallion() -> Image:
	var m := Px.img(18, 18)
	Px.shaded_ellipse(m, 9, 9, 7.5, 7.5, P.BRASS, 1, 4)
	Px.ellipse(m, 9, 9, 5.5, 5.5, P.BRASS[0])
	Px.outline(m, P.INK)
	var g := Px.img(18, 18)
	Px.ellipse(g, 9, 9, 4.5, 4.5, P.WATER[2])
	for y in 18:
		for x in 18:
			if g.get_pixel(x, y).a < 0.5:
				continue
			if x + y > 19:
				g.set_pixel(x, y, P.WATER[1])      # shaded lower right
			elif x + y < 15:
				g.set_pixel(x, y, P.WATER[3])      # lit upper left
	Px.outline(g, P.INK)
	g.set_pixel(7, 6, P.WHITE)                     # the bubble's glint: a short bright arc
	g.set_pixel(6, 7, P.WHITE)
	g.set_pixel(8, 6, P.WATER[4])
	g.set_pixel(6, 8, P.WATER[4])
	g.set_pixel(11, 12, P.WATER[4])                # rim light, lower right
	Px.paste(m, g, 0, 0)
	return m

# --- Scroll bars --------------------------------------------------------------------------------

static func scroll_track() -> Dictionary:
	var im := plate(8, 8, CUT1, [{"t": 1, "c": Color(P.PARCHMENT[0], 0.7)}, fill(Color(P.PARCHMENT[1], 0.7))])
	return {"im": im, "m": [2, 2, 2, 2], "c": [1, 1, 1, 1]}

static func scroll_grabber(state: String = "normal") -> Dictionary:
	var l := 3 if state == "hover" else 2
	var im := plate(8, 12, CUT1, [ink(), wood(1, l), fill(P.UI_WOOD[l])])
	return {"im": im, "m": [3, 4, 3, 4], "c": [0, 0, 0, 0]}

# --- Loose HUD images ------------------------------------------------------------------------

## 11x11 sun (day) or moon (night) chip icon for the clock.
static func sky_icon(night: bool = false) -> Image:
	var im := Px.img(13, 13)
	if night:
		Px.shaded_ellipse(im, 6.5, 6.5, 4.5, 4.5, P.WOOL, 1, 3)
		var cut := Px.img(13, 13)
		Px.ellipse(cut, 8.5, 5, 3.6, 3.6, Color.WHITE)
		for y in 13:
			for x in 13:
				if cut.get_pixel(x, y).a > 0.5:
					im.set_pixel(x, y, CLEAR)
	else:
		for p in [Vector2i(6, 1), Vector2i(6, 11), Vector2i(1, 6), Vector2i(11, 6), Vector2i(2, 2), Vector2i(10, 2), Vector2i(2, 10), Vector2i(10, 10)]:
			im.set_pixel(p.x, p.y, P.FIRE[2])
		Px.shaded_ellipse(im, 6.5, 6.5, 3.5, 3.5, [P.FIRE[2], P.FIRE[3], P.BRASS[3], P.FIRE[4]])
	Px.outline(im, P.INK)
	return im

## Render `text` with the plain glyphs, `k` art px per font pixel, white on clear.
static func text_image(text: String, k: int = 1) -> Image:
	var w := PixelFont.text_width(text)
	var im := Px.img(w * k, PixelFont.SIZE * k)
	var x := 0
	for i in text.length():
		var g := PixelFont.glyph(text[i])
		for gy in g.get_height():
			for gx in g.get_width():
				if g.get_pixel(gx, gy).a > 0.5:
					Px.rect(im, (x + gx) * k, gy * k, k, k, Color.WHITE)
		x += g.get_width() + 1
	return im

## The game logo: chunky pixel letters (3 art px per font px), cel-banded gold -> orange fill,
## lit top edges, 2 px ink outline, a soft plum drop shadow, a little sprout-planet emblem on the
## left. `text` may contain "\n": earlier lines are drawn smaller (a kicker above the name).
## Returned texture is already scaled by `scale` (nearest).
static func logo_texture(text: String, scale: int = 2) -> ImageTexture:
	return ImageTexture.create_from_image(Px.scaled(logo_image(text), maxi(scale, 1)))

static func logo_image(text: String) -> Image:
	var lines := text.split("\n")
	var parts: Array[Image] = []
	for i in lines.size():
		var big := i == lines.size() - 1
		parts.append(_logo_line(lines[i], 5 if big else 3, big))
	var em := _logo_emblem()
	var w := 0
	var h := 0
	for p in parts:
		w = maxi(w, p.get_width())
		h += p.get_height() - 2
	var total_w := w + em.get_width() + 2
	var im := Px.img(total_w, maxi(h + 2, em.get_height()))
	var y := 0
	for i in parts.size():
		var p := parts[i]
		var x := em.get_width() + 2 + (w - p.get_width()) / 2
		Px.paste(im, p, x, y)
		y += p.get_height() - 2
	Px.paste(im, em, 0, im.get_height() - em.get_height() - 2)
	return im

static func _logo_line(text: String, k: int, big: bool) -> Image:
	var src := text_image(text, k)
	var w := src.get_width()
	var h := src.get_height()
	var letters := Px.img(w, h)
	var top := P.BRASS[4] if big else P.PARCHMENT[3]
	var bands: Array = [P.BRASS[4], P.BRASS[3], P.BRASS[3], P.BRASS[2], P.FIRE[2], P.FIRE[1]] if big \
		else [P.PARCHMENT[3], P.PARCHMENT[3], P.PARCHMENT[2], P.PARCHMENT[2], P.PARCHMENT[1], P.PARCHMENT[1]]
	var cap_h := PixelFont.ASCENT * k
	for y in h:
		for x in w:
			if src.get_pixel(x, y).a < 0.5:
				continue
			var t := clampi(y * bands.size() / cap_h, 0, bands.size() - 1)
			letters.set_pixel(x, y, bands[t])
	Px.edge_light(letters, top if not big else P.FIRE[4], CLEAR)
	# Bottom-edge shade so each stroke looks carved.
	var shade := letters.duplicate() as Image
	for y in h:
		for x in w:
			if shade.get_pixel(x, y).a > 0.5 and Px.get_a(shade, x, y + 1) < 0.5:
				letters.set_pixel(x, y, P.FIRE[0] if big else P.PARCHMENT[0])
	var pad := 4
	var out := Px.img(w + pad * 2, h + pad * 2 + 2)
	# Drop shadow (offset 2 down), then a 2 px ink outline.
	var body := Px.img(w + pad * 2, h + pad * 2 + 2)
	Px.paste(body, letters, pad, pad)
	Px.outline(body, P.INK, true)
	Px.outline(body, P.INK, true)
	for y in body.get_height():
		for x in body.get_width():
			if body.get_pixel(x, y).a > 0.5:
				Px.put(out, x, y + 2, Color(P.INK, 0.55))
	Px.paste(out, body, 0, 0)
	return out

## 40x48 tiny planet with a sprout on top (the colony's emblem).
static func _logo_emblem() -> Image:
	var w := 40
	var h := 48
	var cx := 20.0
	var cy := 31.0
	var im := Px.img(w, h)
	Px.shaded_ellipse(im, cx, cy, 15, 15, P.WATER, 1, 4)
	var land := Px.img(w, h)
	Px.ellipse(land, cx - 7, cy - 5, 6.5, 4.5, Color.WHITE)
	Px.ellipse(land, cx + 4, cy + 7, 7.5, 4.5, Color.WHITE)
	Px.ellipse(land, cx + 9, cy - 6, 3.5, 2.5, Color.WHITE)
	Px.ellipse(land, cx - 9, cy + 6, 2.5, 2, Color.WHITE)
	for y in h:
		for x in w:
			if land.get_pixel(x, y).a > 0.5 and im.get_pixel(x, y).a > 0.5:
				var lit := (x - cx) + (y - cy) < -6
				var dark := (x - cx) + (y - cy) > 10
				im.set_pixel(x, y, P.GRASS[4] if lit else (P.GRASS[1] if dark else P.GRASS[3]))
	# Specular glint + rim shade.
	Px.rect(im, 11, 22, 3, 1, P.WATER[4]); Px.rect(im, 10, 23, 1, 2, P.WATER[4])
	# Sprout: a 2 px stem and two leaves, lit from the top-left.
	Px.rect(im, 19, 7, 2, 10, P.LEAF[2])
	Px.rect(im, 19, 7, 1, 10, P.LEAF[3])
	Px.shaded_ellipse(im, 12.5, 8.5, 6.5, 3.5, P.LEAF, 2, 4)
	Px.shaded_ellipse(im, 27.5, 5.5, 6.5, 3.5, P.LEAF, 2, 4)
	Px.line(im, 8, 9, 15, 8, P.LEAF[2])
	Px.line(im, 23, 6, 31, 5, P.LEAF[2])
	Px.outline(im, P.INK, true)
	Px.outline(im, P.INK, false)
	return im

# --- StyleBox helper -------------------------------------------------------------------------

## Turn a piece dictionary into a StyleBoxTexture at `scale` (nearest, integer).
static func box(piece: Dictionary, scale: int) -> StyleBoxTexture:
	var s := StyleBoxTexture.new()
	s.texture = ImageTexture.create_from_image(Px.scaled(piece["im"], scale))
	var m: Array = piece["m"]
	var c: Array = piece["c"]
	var ex: Array = piece.get("ex", [0, 0, 0, 0])
	s.texture_margin_left = m[0] * scale
	s.texture_margin_top = m[1] * scale
	s.texture_margin_right = m[2] * scale
	s.texture_margin_bottom = m[3] * scale
	s.content_margin_left = c[0] * scale
	s.content_margin_top = c[1] * scale
	s.content_margin_right = c[2] * scale
	s.content_margin_bottom = c[3] * scale
	s.expand_margin_left = ex[0] * scale
	s.expand_margin_top = ex[1] * scale
	s.expand_margin_right = ex[2] * scale
	s.expand_margin_bottom = ex[3] * scale
	if piece.get("tile", false):
		s.axis_stretch_horizontal = StyleBoxTexture.AXIS_STRETCH_MODE_TILE
		s.axis_stretch_vertical = StyleBoxTexture.AXIS_STRETCH_MODE_TILE
	return s
