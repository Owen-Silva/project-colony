extends Node2D
## From Orbit: the little colony ship. Three views built once with the art toolkit (Px + palette:
## cel-shaded hull, top-left light, 1 px ink outline): SIDE (nose +x; mirrored when flying left),
## NOSE (coming toward the viewer) and TAIL (flying away, engine glowing). The design picks the view
## from the orbit (the end-on views at the orbit's turning points), so the ship turns instead of
## flipping. Blinking lights and the engine flame are drawn live on the same art-px grid.

const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")

enum View { SIDE, NOSE, TAIL }
const SIDE_W := 40
const SIDE_H := 18
const SIDE_ORIGIN := Vector2i(22, 10)   # hull centre (art px): the node position is this point
const END_W := 22
const END_H := 18
const END_ORIGIN := Vector2i(11, 10)

var k := 2                             # screen px per art px
var phase := 0.0                       # loop fraction (0..1), drives the lights
var shade := 0.0                       # 0 = sunlit, 1 = in the planet's shadow
var view: int = View.SIDE
var facing := 1                        # SIDE only: 1 = nose right, -1 = nose left
var _img := {}                         # View -> Image (1x)
var _tex := {}                         # View -> ImageTexture (k x)

func _init() -> void:
	_img[View.SIDE] = build_side()
	_img[View.NOSE] = build_end(false)
	_img[View.TAIL] = build_end(true)

func set_scale_k(new_k: int) -> void:
	k = new_k
	for v in _img:
		_tex[v] = ImageTexture.create_from_image(Px.scaled(_img[v], k))
	queue_redraw()

## Side view at 1x (SIDE_W x SIDE_H). Deterministic.
static func build_side() -> Image:
	var im := Px.img(SIDE_W, SIDE_H)
	# Solar wing behind the hull: a blue cell panel on a mast.
	var wing := Px.img(SIDE_W, SIDE_H)
	Px.rect(wing, 13, 1, 13, 4, P.WATER[1])
	for x in [16, 19, 22]:
		Px.rect(wing, x, 1, 1, 4, P.WATER[0])
	Px.rect(wing, 13, 3, 13, 1, P.WATER[0])
	Px.rect(wing, 13, 1, 13, 1, P.WATER[3])
	Px.rect(wing, 19, 5, 1, 2, P.METAL[1])
	Px.paste(im, wing, 0, 0)
	# Hull: a long cel-shaded capsule, light from the top left.
	var hull := Px.img(SIDE_W, SIDE_H)
	Px.shaded_ellipse(hull, 22.5, 10.5, 13.5, 4.5, P.METAL, 1, 4)
	Px.ellipse(hull, 34.0, 10.5, 3.5, 3.0, P.METAL[3])           # rounded nose
	Px.rect(hull, 35, 9, 2, 1, P.METAL[4])
	for x in range(11, 33):                                       # warm cargo stripe (colony red)
		Px.tint(hull, x, 11, P.ROOF[2])
		Px.tint(hull, x, 12, P.ROOF[1])
	for x in [15, 18, 21, 24]:                                    # lit cabin windows
		Px.tint(hull, x, 9, P.BRASS[3])
	Px.ellipse(hull, 30.0, 8.5, 2.5, 1.5, P.WATER[2])             # cockpit glass
	Px.put(hull, 29, 8, P.WATER[4])
	Px.paste(im, hull, 0, 0)
	# Tail fin (top) and keel fin (bottom).
	var fin := Px.img(SIDE_W, SIDE_H)
	Px.poly(fin, PackedVector2Array([Vector2(9, 7), Vector2(14, 7), Vector2(10, 3), Vector2(8, 3)]), P.ROOF[2])
	Px.rect(fin, 8, 3, 2, 1, P.ROOF[3])
	Px.poly(fin, PackedVector2Array([Vector2(10, 14), Vector2(15, 14), Vector2(11, 17), Vector2(9, 17)]), P.ROOF[1])
	Px.paste(im, fin, 0, 0)
	# Engine block + nozzle bell at the back.
	var eng := Px.img(SIDE_W, SIDE_H)
	Px.rect(eng, 6, 7, 4, 7, P.METAL[1])
	Px.rect(eng, 6, 7, 4, 1, P.METAL[2])
	Px.poly(eng, PackedVector2Array([Vector2(3, 6), Vector2(7, 8), Vector2(7, 13), Vector2(3, 15)]), P.METAL[0])
	Px.rect(eng, 3, 7, 1, 7, P.INK_SOFT)
	Px.paste(im, eng, 0, 0)
	Px.outline(im, P.INK, true)
	return im

## End-on view at 1x (END_W x END_H): the round hull with the solar wing seen edge-on above it and
## the fins above/below. tail = the engine end (dark nozzle ring), else the nose (cockpit glass).
static func build_end(tail: bool) -> Image:
	var im := Px.img(END_W, END_H)
	var wing := Px.img(END_W, END_H)
	Px.rect(wing, 2, 2, 18, 2, P.WATER[1])                       # solar wing, edge-on
	Px.rect(wing, 2, 2, 18, 1, P.WATER[3])
	Px.rect(wing, 10, 4, 2, 2, P.METAL[1])                       # mast
	Px.paste(im, wing, 0, 0)
	var fin := Px.img(END_W, END_H)
	Px.rect(fin, 10, 4, 2, 3, P.ROOF[2])                          # top fin
	Px.rect(fin, 10, 14, 2, 3, P.ROOF[1])                         # keel fin
	Px.paste(im, fin, 0, 0)
	var hull := Px.img(END_W, END_H)
	Px.shaded_ellipse(hull, 11.0, 10.5, 5.0, 4.5, P.METAL, 1, 4)
	if tail:
		Px.ellipse(hull, 11.0, 10.5, 3.0, 2.5, P.METAL[0])         # nozzle bell
		Px.ellipse(hull, 11.0, 10.5, 1.5, 1.2, P.INK_SOFT)
	else:
		Px.ellipse(hull, 11.0, 9.5, 2.5, 1.6, P.WATER[2])          # cockpit glass
		Px.put(hull, 10, 9, P.WATER[4])
		Px.tint(hull, 8, 12, P.ROOF[2]); Px.tint(hull, 13, 12, P.ROOF[2])
	Px.paste(im, hull, 0, 0)
	Px.outline(im, P.INK, true)
	return im

func _draw() -> void:
	if not _tex.has(view):
		return
	var kk := float(k)
	var dim := Color(1, 1, 1).lerp(Color(P.TINT_NIGHT) * 0.75, shade)
	dim.a = 1.0
	var nav := 0.55 + 0.45 * sin(TAU * phase * 120.0)             # whole cycles per loop
	var flick := 0.5 + 0.3 * sin(TAU * phase * 300.0) + 0.2 * sin(TAU * phase * 470.0)
	var strobe_on := fposmod(phase * 160.0, 1.0) < 0.06
	if view == View.SIDE:
		var o := -Vector2(SIDE_ORIGIN) * kk
		draw_set_transform(Vector2.ZERO, 0.0, Vector2(facing, 1))
		draw_texture(_tex[view], o, dim)
		# Engine flame: 2-4 art px long.
		var flame := 2 + int(round(flick * 2.0))
		for i in flame:
			var c: Color = P.FIRE[4] if i == 0 else (P.FIRE[3] if i == 1 else P.FIRE[2])
			var hgt := 3 if i < 2 else 1
			draw_rect(Rect2(o + Vector2(2 - i, 11 - (hgt - 1) / 2.0 - 0.5) * kk, Vector2(1, hgt) * kk), c)
		draw_rect(Rect2(o + Vector2(8, 3) * kk, Vector2(kk, kk)), Color(P.HEALTH[3], nav))
		draw_rect(Rect2(o + Vector2(10, 16) * kk, Vector2(kk, kk)), Color(P.STAMINA[3], 1.0 - nav * 0.6))
		if strobe_on:
			draw_rect(Rect2(o + Vector2(36, 8) * kk, Vector2(kk * 3, kk * 3)), Color(P.WHITE, 0.35))
			draw_rect(Rect2(o + Vector2(37, 9) * kk, Vector2(kk, kk)), P.WHITE)
		draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	else:
		var o := -Vector2(END_ORIGIN) * kk
		draw_texture(_tex[view], o, dim)
		if view == View.TAIL:
			# Engine glow seen from behind: a hot core that breathes.
			var r := 1 if flick < 0.55 else 2
			draw_rect(Rect2(o + Vector2(11 - r, 10 - r) * kk + Vector2(0, kk * 0.5), Vector2(r * 2, r * 2) * kk), P.FIRE[3])
			draw_rect(Rect2(o + Vector2(10, 9.5) * kk, Vector2(2, 2) * kk), P.FIRE[4])
		elif strobe_on:
			draw_rect(Rect2(o + Vector2(9, 9) * kk, Vector2(kk * 4, kk * 4)), Color(P.WHITE, 0.35))
			draw_rect(Rect2(o + Vector2(10, 10) * kk, Vector2(kk * 2, kk * 2)), P.WHITE)
		# Nav lights on the wing tips (red port, green starboard; swapped seen from the nose).
		var left_c: Color = P.HEALTH[3] if view == View.TAIL else P.STAMINA[3]
		var right_c: Color = P.STAMINA[3] if view == View.TAIL else P.HEALTH[3]
		draw_rect(Rect2(o + Vector2(1, 2) * kk, Vector2(kk, kk)), Color(left_c, nav))
		draw_rect(Rect2(o + Vector2(20, 2) * kk, Vector2(kk, kk)), Color(right_c, 1.0 - nav * 0.6))
