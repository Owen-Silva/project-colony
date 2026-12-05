extends RefCounted
## Art this design needs that the shared art system doesn't have, drawn with the same palette and
## recipe rules (1 px INK outline, top-left light, 3-4 tone ramps, no pure black/white):
## the camp tent, a lantern post (+ its night glow), construction scaffolding sized to a building,
## and the logo (pixel-font letters cel-banded like the game's logo, plus a sun/moon dial emblem
## that follows the time-lapse clock).

const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")
const UiArt = preload("res://ui/theme/ui_art.gd")
const PixelFont = preload("res://ui/theme/pixel_font.gd")

const CLEAR := Color(0, 0, 0, 0)

## 1 px outline with native blits (same result as Px.outline, ~50x faster for big images).
static func ink_outline(im: Image, ink: Color = P.INK, corners: bool = false) -> void:
	var r := Rect2i(Vector2i.ZERO, im.get_size())
	var solid := Px.img(r.size.x, r.size.y)
	solid.fill(ink)
	var out := Px.img(r.size.x, r.size.y)
	var offs := [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]
	if corners:
		offs.append_array([Vector2i(1, 1), Vector2i(-1, 1), Vector2i(1, -1), Vector2i(-1, -1)])
	for o: Vector2i in offs:
		out.blit_rect_mask(solid, im, r, o)
	out.blend_rect(im, r, Vector2i.ZERO)
	im.copy_from(out)

static func _pv(a: Array) -> PackedVector2Array:
	var out := PackedVector2Array()
	for p in a:
		out.append(p)
	return out

## 44x34 canvas A-frame tent, origin (16, 31) = the front pole's foot.
static func tent() -> Dictionary:
	var im := Px.img(46, 35)
	var side := Px.img(46, 35)
	Px.poly(side, _pv([Vector2(16, 6), Vector2(37, 3), Vector2(43, 30), Vector2(29, 32)]), P.CANVAS[1])
	# canvas seams on the side slope
	for i in 3:
		var x0 := 21 + i * 5
		Px.line(side, x0, 6 - i, x0 + 4, 31, P.CANVAS[0])
	Px.paste(im, side, 0, 0)
	var front := Px.img(46, 35)
	Px.poly(front, _pv([Vector2(16, 5), Vector2(2, 32), Vector2(30, 32)]), P.CANVAS[2])
	Px.edge_light(front, P.CANVAS[3], CLEAR)
	Px.paste(im, front, 0, 0)
	# door: dark inside, one flap folded back
	Px.poly(im, _pv([Vector2(16, 14), Vector2(10, 32), Vector2(22, 32)]), P.INK_SOFT)
	Px.poly(im, _pv([Vector2(16, 14), Vector2(20, 32), Vector2(25, 32)]), P.CANVAS[3])
	Px.line(im, 16, 14, 23, 31, P.CANVAS[1])
	# ridge pole + tips
	Px.line(im, 16, 5, 37, 2, P.WOOD[3])
	Px.rect(im, 15, 2, 2, 4, P.WOOD[2])
	Px.rect(im, 36, 0, 2, 4, P.WOOD[1])
	# guy rope + pegs
	Px.line(im, 3, 31, 1, 33, P.ROPE[1])
	Px.line(im, 43, 30, 45, 33, P.ROPE[1])
	ink_outline(im, P.INK)
	var sh := Px.img(46, 35)
	Px.ground_shadow(sh, 26, 31, 20, 4)
	return {"img": im, "origin": Vector2i(16, 32), "shadow": sh}

## 12x30 lantern post; origin = foot. "glow" = the lit pane + halo, drawn over it at night.
static func lantern() -> Dictionary:
	var im := Px.img(14, 32)
	Px.rect(im, 6, 9, 2, 21, P.WOOD[2])
	Px.rect(im, 6, 9, 1, 21, P.WOOD[3])
	Px.rect(im, 4, 29, 6, 2, P.WOOD[1])
	# lantern box with a cap and a hook
	Px.rect(im, 3, 3, 8, 7, P.METAL[1])
	Px.rect(im, 4, 4, 6, 5, P.INK_SOFT)
	Px.rect(im, 2, 2, 10, 2, P.METAL[2])
	Px.rect(im, 3, 1, 8, 1, P.METAL[3])
	Px.rect(im, 6, 0, 2, 1, P.METAL[1])
	ink_outline(im, P.INK)
	var glow := Px.img(14, 32)
	Px.rect(glow, 4, 4, 6, 5, P.FIRE[3])
	Px.rect(glow, 5, 5, 3, 2, P.FIRE[4])
	var sh := Px.img(14, 32)
	Px.ground_shadow(sh, 9, 30, 5, 2)
	return {"img": im, "glow": glow, "origin": Vector2i(7, 30), "shadow": sh}

## Construction scaffolding over a building sprite of size `sz` (same canvas + origin, so it lines up).
## Poles at the footprint corners and middle, ledger planks every 14 px, one cross brace per bay.
static func scaffold(sz: Vector2i, origin: Vector2i) -> Image:
	var w := sz.x
	var h := sz.y
	var im := Px.img(w, h)
	var base := origin.y
	var top := maxi(6, h - int((h - 6) * 0.92))
	var poles := [5, w / 2 - 1, w - 7]
	var braces := Px.img(w, h)
	for i in poles.size() - 1:
		var x0: int = poles[i] + 2
		var x1: int = poles[i + 1] - 1
		var y := base - 4
		while y - 14 > top:
			Px.line(braces, x0, y, x1, y - 13, P.WOOD[1])
			y -= 28
	Px.paste(im, braces, 0, 0)
	var y2 := base - 12
	while y2 > top + 2:
		Px.rect(im, 2, y2, w - 4, 3, P.PLANK[2])
		Px.rect(im, 2, y2, w - 4, 1, P.PLANK[3])
		Px.rect(im, 2, y2 + 2, w - 4, 1, P.PLANK[1])
		y2 -= 14
	for x: int in poles:
		Px.rect(im, x, top, 2, base - top + 1, P.WOOD[2])
		Px.rect(im, x, top, 1, base - top + 1, P.WOOD[3])
		Px.rect(im, x - 1, top + 2, 4, 1, P.ROPE[1])
	ink_outline(im, P.INK)
	return im

# --- Logo ---------------------------------------------------------------------------------------

## The compact logo text block: "PROJECT" kicker (parchment, 2 art px per font px) over "COLONY"
## (gold bands, 3 art px per font px), 2 px ink outline and a plum drop shadow. Art px, unscaled.
static func logo_text() -> Image:
	var kick := _line("PROJECT", 2, false)
	var big := _line("COLONY", 3, true)
	var w := maxi(kick.get_width(), big.get_width())
	var im := Px.img(w, kick.get_height() + big.get_height() - 6)
	Px.paste(im, kick, (w - kick.get_width()) / 2, 0)
	Px.paste(im, big, (w - big.get_width()) / 2, kick.get_height() - 6)
	return im

static func _line(text: String, k: int, big: bool) -> Image:
	var src := UiArt.text_image(text, k)
	var w := src.get_width()
	var h := src.get_height()
	var letters := Px.img(w, h)
	var bands: Array = [P.BRASS[4], P.BRASS[3], P.BRASS[3], P.BRASS[2], P.FIRE[2], P.FIRE[1]] if big \
		else [P.PARCHMENT[3], P.PARCHMENT[3], P.PARCHMENT[2], P.PARCHMENT[2], P.PARCHMENT[1], P.PARCHMENT[1]]
	var cap_h := PixelFont.ASCENT * k
	for y in h:
		for x in w:
			if src.get_pixel(x, y).a < 0.5:
				continue
			letters.set_pixel(x, y, bands[clampi(y * bands.size() / cap_h, 0, bands.size() - 1)])
	Px.edge_light(letters, P.FIRE[4] if big else P.WHITE, CLEAR)
	var shade := letters.duplicate() as Image
	for y in h:
		for x in w:
			if shade.get_pixel(x, y).a > 0.5 and Px.get_a(shade, x, y + 1) < 0.5:
				letters.set_pixel(x, y, P.FIRE[0] if big else P.PARCHMENT[0])
	var pad := 3
	var body := Px.img(w + pad * 2, h + pad * 2 + 2)
	Px.paste(body, letters, pad, pad)
	ink_outline(body, P.INK, true)
	ink_outline(body, P.INK, true)
	var out := Px.img(body.get_width(), body.get_height())
	for y in body.get_height() - 2:
		for x in body.get_width():
			if body.get_pixel(x, y).a > 0.5:
				out.set_pixel(x, y + 2, Color(P.INK, 0.55))
	Px.paste(out, body, 0, 0)
	return out

const DIAL := 36

## The emblem: a brass-rimmed round window onto the valley's sky. `sun` 0..1 moves the sun over
## the hill left -> right; at night (`sun` < 0) the moon crosses instead (`night_u` 0..1). `sky`
## = the sky tone, `built` 0..3 little roofs on the hill (the colony growing inside the logo too).
## Parts are cached; a new pose is a few native blits.
static var _dc := {}

static func _dial_part(key: String, make: Callable) -> Image:
	if not _dc.has(key):
		_dc[key] = make.call()
	return _dc[key]

static func _dial_ring() -> Image:
	var n := DIAL
	var c := (n - 1) * 0.5
	var im := Px.img(n, n)
	Px.shaded_ellipse(im, c + 0.5, c + 0.5, 17.0, 17.0, [P.BRASS[1], P.BRASS[2], P.BRASS[3], P.BRASS[4]], 0, 3, false, 0.2)
	var hole := _dial_mask()
	var ring := Px.img(n, n)
	ring.fill(P.INK_SOFT)
	var edge := Px.img(n, n)
	for o: Vector2i in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
		edge.blit_rect_mask(ring, hole, Rect2i(0, 0, n, n), o)
	im.blend_rect(edge, Rect2i(0, 0, n, n), Vector2i.ZERO)
	for p: Vector2i in [Vector2i(17, 2), Vector2i(2, 17), Vector2i(32, 17), Vector2i(17, 32)]:
		Px.rect(im, p.x, p.y, 2, 2, P.BRASS[4])
		Px.rect(im, p.x + 1, p.y + 1, 1, 1, P.BRASS[1])
	ink_outline(im, P.INK)
	return im

static func _dial_mask() -> Image:
	var n := DIAL
	var c := (n - 1) * 0.5
	var m := Px.img(n, n)
	Px.ellipse(m, c + 0.5, c + 0.5, 13.0, 13.0, Color.WHITE)
	return m

static func _dial_hill(day: bool, built: int) -> Image:
	var n := DIAL
	var c := (n - 1) * 0.5
	var hill := Px.img(n, n)
	Px.ellipse(hill, c + 3.0, c + 17.0, 20.0, 11.0, P.GRASS[2] if day else P.GRASS[0])
	Px.edge_light(hill, P.GRASS[3] if day else P.GRASS[1], CLEAR)
	for i in mini(built, 3):
		var hx := 10 + i * 6
		var hy := 21 - (1 if i == 1 else 0)
		Px.rect(hill, hx, hy + 2, 5, 3, P.PLANK[2])
		Px.poly(hill, _pv([Vector2(hx - 1, hy + 2), Vector2(hx + 2.5, hy - 1), Vector2(hx + 6, hy + 2)]), P.ROOF[2])
		if not day:
			Px.rect(hill, hx + 2, hy + 3, 1, 1, P.FIRE[3])
	return hill

static func dial(sun: float, night_u: float, sky: Color, built: int) -> Image:
	var n := DIAL
	var c := (n - 1) * 0.5
	var day := sun >= 0.0
	var mask: Image = _dial_part("mask", _dial_mask)
	var im: Image = (_dial_part("ring", _dial_ring) as Image).duplicate()
	var win := Px.img(n, n)
	win.fill(sky)
	var u := sun if day else night_u
	var ang := PI * (1.0 - clampf(u, 0.0, 1.0))
	var bx := roundi(c + cos(ang) * 9.0)
	var by := roundi(c + 4.0 - sin(ang) * 10.0)
	var body: Image = _dial_part("sun" if day else "moon", func(): return UiArt.sky_icon(not day))
	win.blend_rect(body, Rect2i(Vector2i.ZERO, body.get_size()), Vector2i(bx - 6, by - 6))
	var hill: Image = _dial_part("hill%d%d" % [int(day), built], func(): return _dial_hill(day, built))
	win.blend_rect(hill, Rect2i(0, 0, n, n), Vector2i.ZERO)
	im.blit_rect_mask(win, mask, Rect2i(0, 0, n, n), Vector2i.ZERO)
	return im
