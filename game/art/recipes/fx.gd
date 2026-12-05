extends RefCounted
## Effects: ground shadows, ambient life (butterflies, falling leaves), sparks, selection marks.

const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")

static func build(s, seed: int) -> void:
	# Ground shadows, origin = centre (place at the object's foot point).
	for e in [["s", 7, 3], ["m", 11, 4], ["l", 16, 6], ["xl", 24, 8], ["xxl", 36, 11]]:
		var w: int = e[1] * 2 + 2
		var h: int = e[2] * 2 + 2
		var im := Px.img(w, h)
		Px.ground_shadow(im, w / 2.0, h / 2.0, e[1], e[2])
		s.add("shadow/" + e[0], im, Vector2i(w / 2, h / 2))
	# Butterflies: 3 colours x 4-frame flap (wings open -> closed), 8x6 px.
	var wings := [[P.FLOWER[0], P.BRASS[1]], [P.FLOWER[1], P.BERRY[2]], [P.FLOWER[2], P.WATER[2]]]
	for i in wings.size():
		var frames: Array = []
		for f in 4:
			var im := Px.img(9, 7)
			var span: int = [4, 3, 1, 3][f]
			var c: Color = wings[i][0]
			var d: Color = wings[i][1]
			Px.rect(im, 4, 2, 1, 4, P.INK_SOFT)               # body
			if span > 0:
				Px.rect(im, 4 - span, 1, span, 3, c)          # upper wings
				Px.rect(im, 5, 1, span, 3, c)
				Px.rect(im, 4 - span, 4, maxi(span - 1, 1), 2, d)  # lower wings
				Px.rect(im, 5, 4, maxi(span - 1, 1), 2, d)
			Px.outline(im, P.INK)
			frames.append(im)
		s.add_anim("fx/butterfly%d" % i, frames, 12.0, true, Vector2i(4, 6))
	# Falling leaf: 4-frame tumble (green and autumn).
	for li in 2:
		var ramp: Array = P.LEAF if li == 0 else P.LEAF_AUTUMN
		var frames: Array = []
		for f in 4:
			var im := Px.img(6, 6)
			match f:
				0: Px.rect(im, 1, 2, 4, 2, ramp[3]); Px.put(im, 1, 2, ramp[4])
				1: Px.rect(im, 2, 1, 2, 4, ramp[3]); Px.put(im, 2, 1, ramp[4])
				2: Px.rect(im, 1, 2, 4, 1, ramp[2])
				3: Px.line(im, 1, 4, 4, 1, ramp[3], 2)
			Px.outline(im, Color(P.INK, 0.85))
			frames.append(im)
		s.add_anim("fx/leaf%d" % li, frames, 8.0, true, Vector2i(3, 3))
	# Ember spark (2 px) and the tile cursor corner (UI-ish but drawn in the world).
	var sp := Px.img(2, 2)
	sp.fill(P.FIRE[3]); Px.put(sp, 0, 0, P.FIRE[4])
	s.add("fx/spark", sp, Vector2i(1, 1))
