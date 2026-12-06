extends RefCounted
## Landing Day UI skin pieces, drawn like ui/theme/ui_art.gd (1x art px, scaled by the integer ui
## scale with nearest filtering): the button panel is a riveted METAL frame round carved plank WOOD
## (the colonists' high-tech kit built from frontier timber), with bolted corner plates; the header
## is a dark stamped metal nameplate.

const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")
const UiArt = preload("res://ui/theme/ui_art.gd")

const PLANK_H := 5

## Big panel: margins 12 art px; the stretched middle tiles (planks continue, rivet rows repeat).
static func panel() -> Dictionary:
	var w := 44
	var metal := {"t": 4, "c": P.METAL[2], "hi": P.METAL[3], "lo": P.METAL[1]}
	var im := UiArt.plate(w, w, UiArt.CUT3, [UiArt.ink(), metal, {"t": 1, "c": P.INK},
		UiArt.fill(P.PLANK[2])])
	# Planks: rows of PLANK_H with a dark seam, a lit top edge and a little grain.
	for y in range(6, w - 6):
		var row := posmod(y - 12, PLANK_H)
		for x in range(6, w - 6):
			var c: Color = P.PLANK[2]
			if row == 0:
				c = P.PLANK[0]
			elif row == 1:
				c = P.PLANK[3]
			elif Px.hash3(x, row, 5) % 11 == 0:
				c = P.PLANK[1]
			im.set_pixel(x, y, c)
	# Inner shadow under the top frame bar (the wood sits recessed in the metal).
	Px.rect(im, 6, 6, w - 12, 1, P.PLANK[0])
	# Rivets along the frame, one every 4 px so the tiled middle keeps a steady rhythm.
	for i in range(4, w - 4, 4):
		for p in [Vector2i(i, 2), Vector2i(i, w - 4), Vector2i(2, i), Vector2i(w - 4, i)]:
			im.set_pixel(p.x, p.y, P.METAL[4])
			im.set_pixel(p.x + 1, p.y + 1, P.METAL[0])
	UiArt.four_corners(im, _corner_plate(), 0, 0)
	return {"im": im, "m": [12, 12, 12, 12], "c": [12, 10, 12, 12], "tile": true}

## Bolted brass corner plate (top-left orientation).
static func _corner_plate() -> Image:
	var b := Px.img(11, 11)
	Px.poly(b, PackedVector2Array([Vector2(1, 3), Vector2(3, 1), Vector2(10, 1), Vector2(10, 5),
		Vector2(5, 5), Vector2(5, 10), Vector2(1, 10)]), P.BRASS[2])
	Px.edge_light(b, P.BRASS[4], P.BRASS[1])
	b.set_pixel(3, 3, P.BRASS[0]); b.set_pixel(7, 3, P.BRASS[0]); b.set_pixel(3, 7, P.BRASS[0])
	Px.outline(b, P.INK)
	return b

## Header nameplate: dark stamped metal with bright bolts at both ends.
static func nameplate() -> Dictionary:
	var w := 24
	var h := 14
	var im := UiArt.plate(w, h, UiArt.CUT2, [UiArt.ink(), {"t": 1, "c": P.METAL[1], "hi": P.METAL[2], "lo": P.METAL[0]},
		UiArt.fill(P.METAL[0])])
	for y in [4, h - 5]:
		im.set_pixel(3, y, P.METAL[4]); im.set_pixel(w - 4, y, P.METAL[4])
	return {"im": im, "m": [6, 5, 6, 5], "c": [8, 3, 8, 3]}

static func box(piece: Dictionary, k: int) -> StyleBoxTexture:
	return UiArt.box(piece, k)
