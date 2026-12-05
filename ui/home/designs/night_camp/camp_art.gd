extends RefCounted
## Night Camp art: everything this home screen needs that the shared art set (game/art/) does not
## draw. Same house rules as game/art/recipes: palette.gd colours only (derived tones are lerps of
## palette entries), 1 px INK outline per silhouette, cel tones lit from the top-left, Px toolkit,
## deterministic (no global RNG, no time). Characters reuse the character recipe's own parts
## (heads, torso, arms, cape, sheep) so they match the in-game sprites exactly.
## Sizes are in art pixels: world sprites (people, fire, stumps, canopy) are drawn at the world
## scale; the signpost pieces (board, planks, lantern, note) at the UI scale.

const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")
const C = preload("res://game/art/recipes/characters.gd")
const UiArt = preload("res://ui/theme/ui_art.gd")
const PixelFont = preload("res://ui/theme/pixel_font.gd")

const CLEAR := Color(0, 0, 0, 0)
const CELL := 48
const ORIGIN := Vector2i(24, 42)                # people: between the feet (same as the recipe)
const FLAME_W := 24
const FLAME_H := 36
const FLAME_FRAMES := 12
const FLAME_ORIGIN := Vector2i(12, 34)
# Hair variants (palette ramps reused)
const HAIR_BLOND := P.WHEAT
const HAIR_RED := [P.ROOF[0], P.ROOF[1], P.ROOF[2], P.ROOF[3]]

# --- People sitting round the fire ----------------------------------------------------------------

## One seated person (faces right; flip the node for the other side). q keys: by (body bob),
## hb (head offset), blink, lean, cloth (ramp), hair (ramp), stick (roasting stick), cape frame,
## doze (head tipped forward), fh/bh (hand offsets from the torso centre).
static func seated(who: String, q: Dictionary) -> Image:
	var hero := who == "hero"
	var cloth: Array = q.get("cloth", P.CLOTH_RED if hero else P.CLOTH_TEAL)
	var by: int = q.get("by", 0)
	var hb: int = q.get("hb", by)
	var lean: int = q.get("lean", 1)
	var cx := 22.0 + lean
	var cy := 34.0 + by
	var c := Vector2(cx, cy)
	var im := Px.img(CELL, CELL)
	var L: Image
	if hero:
		L = Px.img(CELL, CELL)
		C._cape(L, cx - 1.0, cy, q.get("cape", 0))
		C._layer_on(im, L)
	var sf := Vector2(cx + 3.0, cy - 3.0)
	var sb := Vector2(cx - 3.5, cy - 3.0)
	var fh: Vector2 = c + q.get("fh", Vector2(8, -1))
	var bh: Vector2 = c + q.get("bh", Vector2(7, 0))
	# far arm
	L = Px.img(CELL, CELL)
	C._arm(L, sb, bh, cloth[1], P.SKIN[1], P.SKIN[2], c + Vector2(2, 2))
	C._layer_on(im, L)
	# legs: thigh forward along the seat, shin down to the boot (far leg darker, a px back)
	for k in 2:
		L = Px.img(CELL, CELL)
		var near := k == 1
		var base: Color = P.LEATHER[1] if near else P.LEATHER[0]
		var hi: Color = P.LEATHER[2] if near else P.LEATHER[1]
		var x0 := int(cx) + (0 if near else -1)
		var kx := x0 + 7
		Px.rect(L, x0, 37, kx - x0 + 2, 3, base)           # thigh
		Px.rect(L, x0, 37, kx - x0 + 1, 1, hi)
		Px.rect(L, kx - 1, 38, 3, 4, base)                 # shin
		Px.rect(L, kx - 1, 38, 1, 3, hi)
		Px.rect(L, kx - 1, 41, 5, 2, P.LEATHER[0] if not near else P.LEATHER[1])   # boot, toe forward
		Px.rect(L, kx - 1, 41, 2, 1, hi)
		C._layer_on(im, L)
	# torso
	L = Px.img(CELL, CELL)
	C._torso(L, cx, cy, 0, cloth, hero)
	C._layer_on(im, L)
	# head
	var head: Image = C._head_hero(q.get("blink", false)) if hero else C._head_colonist(q.get("blink", false))
	var hw := head.get_width()
	L = Px.img(CELL, CELL)
	var doze: int = q.get("doze", 0)
	L.blit_rect(head, Rect2i(Vector2i.ZERO, head.get_size()), Vector2i(int(cx) - (hw / 2 - 1) + doze, 12 + 3 + hb + doze - (hw - 18) / 2))
	C._layer_on(im, L)
	# roasting stick (held in the near hand, angled down toward the fire), then the near arm
	if q.get("stick", false):
		L = Px.img(CELL, CELL)
		var tip := fh + Vector2(15, 3 + q.get("tip", 0))
		C._seg(L, fh + Vector2(-2, 1), tip, P.BARK[2], 1)
		Px.rect(L, int(tip.x), int(tip.y) - 1, 3, 3, P.CANVAS[3])          # the treat on the end
		Px.rect(L, int(tip.x) + 1, int(tip.y), 2, 2, P.WHEAT[2])
		Px.put(L, int(tip.x) + 2, int(tip.y) + 1, P.WHEAT[1])
		C._layer_on(im, L)
	L = Px.img(CELL, CELL)
	C._arm(L, sf, fh, cloth[2], P.SKIN[2], P.SKIN[3], q.get("fe", null))
	C._layer_on(im, L)
	C._ink(im)
	if q.has("hair"):
		recolor(im, P.HAIR, q["hair"])
	if q.has("skin"):
		recolor(im, P.SKIN, q["skin"])
	return im

## Exact-colour ramp swap (palette variants: hair, skin).
static func recolor(im: Image, from: Array, to: Array) -> void:
	for y in im.get_height():
		for x in im.get_width():
			var k := im.get_pixel(x, y)
			if k.a < 0.5:
				continue
			for i in from.size():
				if k.is_equal_approx(from[i]):
					im.set_pixel(x, y, to[mini(i, to.size() - 1)])
					break

## A sheep curled up asleep: legs tucked, head down on the ground, eyes shut. `breath` 0..1 puffs
## the wool (the recipe's own regrow puff) so the frames breathe.
static func sleeping_sheep(breath: float) -> Image:
	return C._sheep_frame({"down": true, "blink": true, "by": 3, "hx": 23.0, "hy": 19.0,
		"legs": [[0, 3], [0, 3], [0, 3], [0, 3]], "grow": breath, "ear": 0})

# --- Fire -----------------------------------------------------------------------------------------

## The big campfire flame: same heat-band recipe as fx/flame (game/art/recipes/buildings.gd), one
## size up for the close-up. 12 frames; the noise scrolls exactly one period per cycle (seamless).
static func flame_frames(seed: int) -> Array:
	var frames: Array = []
	for f in FLAME_FRAMES:
		var im := Px.img(FLAME_W, FLAME_H)
		for y in FLAME_H:
			var h := (FLAME_H - 1.5 - y) / (FLAME_H - 3.0)
			if h < -0.05:
				continue
			var sway := sin(TAU * f / FLAME_FRAMES + h * 3.4) * h * 2.2
			var cx := FLAME_W * 0.5 + sway
			var bw := 8.6 * pow(clampf(1.0 - h, 0.0, 1.0), 0.7) + 0.5
			for x in FLAME_W:
				var d := absf(x + 0.5 - cx) / bw
				var n := Px.noise(x * 1.0, y + f * 4.0, seed + 91, 6.0, 48)
				var n2 := Px.rand01(x, (y + f * 4) % 48, seed + 92)      # cheap crackle, same period
				var heat := (1.0 - d) * (1.3 - h * 0.85) + (n - 0.5) * (0.55 + h * 0.9) + (n2 - 0.5) * 0.16 - h * 0.22
				var col := CLEAR
				if heat > 1.0:
					col = P.FIRE[4]
				elif heat > 0.72:
					col = P.FIRE[3]
				elif heat > 0.44:
					col = P.FIRE[2]
				elif heat > 0.18:
					col = P.FIRE[1]
				if col.a > 0.0:
					im.set_pixel(x, y, col)
		Px.outline(im, P.FIRE[0])
		frames.append(im)
	return frames

## Glowing logs + coals under the flame (drawn unlit: they are the light).
static func coals() -> Image:
	var im := Px.img(30, 12)
	Px.ellipse(im, 15.0, 7.5, 12.0, 3.6, P.FIRE[0])
	Px.ellipse(im, 15.0, 7.0, 9.0, 2.4, P.FIRE[1])
	for i in 9:
		Px.put(im, 6 + (i * 7) % 18, 6 + (i * 5) % 3, P.FIRE[3] if i % 3 == 0 else P.EMBER)
	# two crossed logs, charred ends glowing
	C._seg(im, Vector2(4, 9), Vector2(24, 3), P.BARK[1], 3)
	C._seg(im, Vector2(5, 3), Vector2(26, 9), P.BARK[2], 3)
	Px.edge_light(im, P.BARK[3], CLEAR)
	Px.rect(im, 23, 2, 2, 2, P.FIRE[2]); Px.rect(im, 4, 2, 2, 2, P.FIRE[3])
	Px.outline(im, P.INK)
	return im

# --- Seats, ground, canopy -------------------------------------------------------------------------

## A round log seat (end-on stump of firewood), 18x12, origin bottom centre.
static func seat_log(seed: int) -> Image:
	var im := Px.img(20, 13)
	Px.rect(im, 2, 4, 16, 7, P.BARK[2])
	Px.ellipse(im, 10.0, 10.5, 8.0, 2.0, P.BARK[1])
	Px.rect(im, 2, 4, 2, 7, P.BARK[3])
	for i in 4:
		Px.rect(im, 5 + i * 3 + Px.hash3(i, seed, 3) % 2, 6, 1, 3 + Px.hash3(i, seed, 4) % 3, P.BARK[1])
	Px.ellipse(im, 10.0, 4.0, 8.0, 2.6, P.WOOD[3])
	Px.ellipse(im, 10.0, 4.0, 5.0, 1.5, P.WOOD[4])
	Px.ellipse(im, 10.0, 4.0, 2.0, 0.6, P.WOOD[2])
	Px.outline(im, P.INK)
	return im

## Bare dirt round the fire: a ragged ellipse of the dirt ground material with a 1 px darker rim.
static func dirt_patch(dirt: Image, rx: int, ry: int, seed: int) -> Image:
	var w := rx * 2 + 4
	var h := ry * 2 + 4
	var im := Px.img(w, h)
	var dw := dirt.get_width()
	for y in h:
		for x in w:
			var u := (x - w * 0.5 + 0.5) / rx
			var v := (y - h * 0.5 + 0.5) / ry
			var wob := (Px.noise(x, y, seed, 5.0) - 0.5) * 0.35
			if u * u + v * v < 1.0 + wob:
				im.set_pixel(x, y, dirt.get_pixel(x % dw, y % dw))
	var rim: Image = im.duplicate()
	for y in range(1, h - 1):
		for x in range(1, w - 1):
			if rim.get_pixel(x, y).a > 0.0 and (rim.get_pixel(x, y - 1).a == 0.0 or rim.get_pixel(x - 1, y).a == 0.0
					or rim.get_pixel(x + 1, y).a == 0.0 or rim.get_pixel(x, y + 1).a == 0.0):
				im.set_pixel(x, y, P.DIRT[0])
	return im

## The leafy overhang along the top of the screen: clumps hang from the edge on both sides with a
## gap where the stars show (gap = [x0, x1] in px). Shaded clumps + one INK outline, like the trees.
static func canopy(w: int, h: int, gap: Vector2, seed: int) -> Image:
	var im := Px.img(w, h)
	var r := Px.rng(seed, 3)
	var x := -6.0
	var clumps: Array = []
	while x < w + 6:
		var in_gap := x > gap.x and x < gap.y
		var edge := minf(absf(x - gap.x), absf(x - gap.y))
		var depth := 0.0 if in_gap else clampf(edge / 50.0, 0.25, 1.0)
		if not in_gap:
			var ry := 5.0 + depth * (h * 0.42) + r.randf() * 5.0
			clumps.append([x, ry - 4.0 - r.randf() * 4.0, 7.0 + r.randf() * 6.0 + depth * 4.0, ry * 0.55 + 2.0])
		x += 6.0 + r.randf() * 6.0
	clumps.sort_custom(func(a, b): return a[1] < b[1])
	var ramp := [P.PINE[0], P.LEAF[0], P.LEAF[1], P.LEAF[2], P.LEAF[3]]
	for k: Array in clumps:
		Px.shaded_ellipse(im, k[0], k[1], k[2], k[3], ramp, 0, 3, true, 0.5)
	# a few hanging leaf tips and twigs below the line
	for i in 26:
		var tx := int(r.randf() * w)
		if tx > gap.x - 4 and tx < gap.y + 4:
			continue
		var ty := 0
		for yy in range(h - 1, -1, -1):
			if im.get_pixel(tx, yy).a > 0.0:
				ty = yy
				break
		if ty > 0:
			Px.rect(im, tx, ty, 2, 2 + r.randi() % 3, P.LEAF[1])
	Px.outline(im, P.INK)
	return im

## The distant tree line (pure silhouette band, unlit: it sits in the dark beyond the firelight).
static func far_trees(w: int, h: int, col: Color, seed: int) -> Image:
	var im := Px.img(w, h)
	var r := Px.rng(seed, 9)
	var x := -4.0
	while x < w + 4:
		var th := h * (0.45 + r.randf() * 0.5)
		var hw := 4.0 + r.randf() * 4.0
		var pts := PackedVector2Array([Vector2(x - hw, h), Vector2(x, h - th), Vector2(x + hw, h)])
		Px.poly(im, pts, col)
		Px.ellipse(im, x + 5.0, h - th * 0.45, hw + 3.0, th * 0.35, col)
		x += 5.0 + r.randf() * 7.0
	Px.rect(im, 0, h - 3, w, 3, col)
	return im

# --- The signpost (UI scale) ----------------------------------------------------------------------

## The post: a squared timber, lit from the left, with bark seams and a cut top.
static func post(h: int) -> Image:
	var w := 14
	var im := Px.img(w, h)
	Px.rect(im, 1, 2, w - 2, h - 2, P.WOOD[2])
	Px.rect(im, 1, 2, 3, h - 2, P.WOOD[3])
	Px.rect(im, w - 4, 2, 3, h - 2, P.WOOD[1])
	Px.rect(im, 1, 0, w - 2, 3, P.WOOD[4])                    # cut top
	Px.rect(im, 3, 1, w - 6, 1, P.WOOD[3])
	for i in int(h / 9.0):
		var y := 6 + i * 9 + Px.hash3(i, 5, 1) % 5
		var x := 4 + Px.hash3(i, 5, 2) % 5
		Px.rect(im, x, y, 1, 4 + Px.hash3(i, 5, 3) % 5, P.WOOD[1])
	Px.outline(im, P.INK)
	return im

## The top board: three planks with nails, a carved groove border, the game logo painted on it.
static func board(logo: Image) -> Image:
	var lw := logo.get_width()
	var lh := logo.get_height()
	var w := lw + 26
	var h := lh + 22
	var im := Px.img(w, h)
	var rows := 3
	var ph := int(ceil(float(h - 2) / rows))
	for i in rows:
		var y0 := 1 + i * ph
		var hh := mini(ph, h - 1 - y0)
		var dx := (Px.hash3(i, 11, 0) % 3) - 1                # hand-cut ends: a px in or out
		var pl := Px.img(w, h)
		Px.rect(pl, 1 + maxi(dx, 0), y0, w - 2 - absi(dx), hh, P.PLANK[2])
		Px.rect(pl, 1 + maxi(dx, 0), y0, w - 2 - absi(dx), 1, P.PLANK[3])
		Px.rect(pl, 1 + maxi(dx, 0), y0 + hh - 1, w - 2 - absi(dx), 1, P.PLANK[1])
		for g in 7:                                            # grain dashes
			var gx := 6 + Px.hash3(i, g, 21) % (w - 30)
			var gy := y0 + 3 + Px.hash3(i, g, 22) % maxi(hh - 6, 1)
			Px.rect(pl, gx, gy, 8 + Px.hash3(i, g, 23) % 16, 1, P.PLANK[1])
		Px.rect(pl, 1, y0 + hh - 1, w - 2, 1, P.PLANK[0])       # seam
		Px.paste(im, pl, 0, 0)
		for side in [5, w - 7]:                                # nails
			Px.rect(im, side, y0 + hh / 2 - 1, 2, 2, P.METAL[1])
			Px.put(im, side, y0 + hh / 2 - 1, P.METAL[3])
	# carved groove 4 px in
	var g := Px.img(w, h)
	Px.rect(g, 4, 4, w - 8, 1, P.PLANK[0]); Px.rect(g, 4, h - 6, w - 8, 1, P.PLANK[3])
	Px.rect(g, 4, 4, 1, h - 9, P.PLANK[0]); Px.rect(g, w - 5, 4, 1, h - 9, P.PLANK[3])
	Px.paste(im, g, 0, 0)
	Px.outline(im, P.INK)
	# the logo painted on, a touch weathered: a few paint flecks missing on the lit edges
	var lg: Image = logo.duplicate()
	for i in 14:
		var fx := Px.hash3(i, 41, 1) % lw
		var fy := Px.hash3(i, 41, 2) % lh
		var k := lg.get_pixel(fx, fy)
		if k.a > 0.5 and k.v > 0.6:
			lg.set_pixel(fx, fy, k.lerp(P.PLANK[2], 0.5))
	Px.paste(im, lg, 13, 11)
	return im

## A hanging lantern on a hook: brass cap and frame, warm glass. 12 x 20, the hook at the top centre.
static func lantern() -> Image:
	var im := Px.img(13, 21)
	Px.rect(im, 6, 0, 1, 3, P.METAL[1])                         # wire
	Px.rect(im, 3, 3, 7, 2, P.BRASS[2]); Px.rect(im, 4, 3, 5, 1, P.BRASS[3])
	Px.rect(im, 2, 5, 9, 11, P.BRASS[1])                         # frame
	Px.rect(im, 3, 6, 7, 9, P.FIRE[3])                           # glass
	Px.rect(im, 4, 7, 5, 6, P.FIRE[4])
	Px.rect(im, 6, 8, 1, 4, P.WHITE)
	Px.rect(im, 5, 6, 1, 9, P.BRASS[2]); Px.rect(im, 7, 6, 1, 9, P.BRASS[2])
	Px.rect(im, 3, 16, 7, 2, P.BRASS[2]); Px.rect(im, 3, 16, 7, 1, P.BRASS[3])
	Px.rect(im, 5, 18, 3, 1, P.BRASS[1])
	Px.outline(im, P.INK)
	return im

## A hook bracket for the lantern: a little iron arm out of the post.
static func bracket() -> Image:
	var im := Px.img(18, 6)
	Px.rect(im, 0, 1, 16, 2, P.METAL[1]); Px.rect(im, 0, 1, 16, 1, P.METAL[2])
	Px.rect(im, 14, 1, 2, 4, P.METAL[1])
	Px.outline(im, P.INK)
	return im

## One sign plank (an arrow-ended board) with its label painted on. dir +1 points right, -1 left.
## state: normal | hover | pressed. focus adds a brass ring + an ink ring outside it.
## The image has a 2 px clear margin on every side (room for the focus rings): the plank body
## starts at (2, 2).
static func plank(w: int, h: int, dir: int, text: String, state: String, focus: bool, seed: int) -> Image:
	var im := Px.img(w + 4, h + 4)
	var body := Px.img(w, h)
	var tip := h / 2
	var face: Array
	match state:
		"hover": face = [P.PLANK[1], P.PLANK[2], P.PLANK[3], P.WOOD[4]]
		"pressed": face = [P.PLANK[0], P.PLANK[1], P.PLANK[2], P.PLANK[2]]
		_: face = [P.PLANK[0], P.PLANK[1], P.PLANK[2], P.PLANK[3]]
	# silhouette: rectangle with a pointed end (and a notched tail on the other end)
	var pts := PackedVector2Array()
	if dir > 0:
		pts = PackedVector2Array([Vector2(0, 0), Vector2(w - tip, 0), Vector2(w, h * 0.5), Vector2(w - tip, h),
			Vector2(0, h), Vector2(3, h * 0.5)])
	else:
		pts = PackedVector2Array([Vector2(w, 0), Vector2(tip, 0), Vector2(0, h * 0.5), Vector2(tip, h),
			Vector2(w, h), Vector2(w - 3, h * 0.5)])
	Px.poly(body, pts, face[2])
	# bevel: light top/left, dark bottom/right
	var lit: Image = body.duplicate()
	Px.edge_light(lit, face[3], face[1])
	body = lit
	for g in 6:
		var gx := 6 + Px.hash3(seed, g, 31) % maxi(w - 24, 1)
		var gy := 4 + Px.hash3(seed, g, 32) % maxi(h - 8, 1)
		for x in range(gx, mini(gx + 6 + Px.hash3(seed, g, 33) % 14, w - 1)):
			if body.get_pixel(x, gy).is_equal_approx(face[2]):
				body.set_pixel(x, gy, face[1])
	# knot
	var kx := (w * 3) / 4 if dir < 0 else w / 5
	if body.get_pixel(kx, h / 2 + 3).a > 0.0:
		Px.rect(body, kx, h / 2 + 3, 3, 2, face[1]); Px.put(body, kx + 1, h / 2 + 3, face[0])
	Px.paste(im, body, 2, 2)
	Px.outline(im, P.INK)
	# painted label: cream paint (gold when hovered/focused) with a dark outline, centred on the body
	var tw := PixelFont.text_width(text)
	var body_x0 := 2 + (tip if dir < 0 else 3)
	var body_w := w - tip - 3
	var tx := body_x0 + (body_w - tw) / 2
	var ty := 2 + (h - 9) / 2 + 1 + (1 if state == "pressed" else 0)
	var paint: Color = P.BRASS[3] if (focus or state == "hover") else P.CANVAS[3]
	var x := tx
	for ch in text:
		var gl := PixelFont.glyph(ch)
		var ol := PixelFont.outlined_glyph(gl, P.PLANK[0])
		for yy in ol.get_height():
			for xx in ol.get_width():
				if ol.get_pixel(xx, yy).is_equal_approx(Color.WHITE):
					ol.set_pixel(xx, yy, paint)
		Px.paste(im, ol, x - 1, ty - 1)
		x += gl.get_width() + 1
	if focus:
		Px.outline(im, P.BRASS[3])
		Px.outline(im, P.INK)
	return im

## The parchment note pinned under the planks (planet + version). Two lines, dark ink.
static func note(lines: Array) -> Image:
	var tw := 0
	for l: String in lines:
		tw = maxi(tw, PixelFont.text_width(l))
	var w := tw + 12
	var h := 10 * lines.size() + 9
	var im := Px.img(w, h)
	var pts := PackedVector2Array([Vector2(0, 1), Vector2(w, 0), Vector2(w - 1, h), Vector2(1, h - 1)])
	Px.poly(im, pts, P.PARCHMENT[2])
	Px.edge_light(im, P.PARCHMENT[3], P.PARCHMENT[1])
	Px.rect(im, w - 6, h - 4, 4, 2, P.PARCHMENT[1])            # dog-ear shading
	var y := 5
	for l: String in lines:
		var x := (w - PixelFont.text_width(l)) / 2
		for ch in l:
			var gl := PixelFont.glyph(ch)
			for yy in gl.get_height():
				for xx in gl.get_width():
					if gl.get_pixel(xx, yy).a > 0.5:
						Px.put(im, x + xx, y + yy, P.UI_TEXT)
			x += gl.get_width() + 1
		y += 10
	Px.rect(im, w / 2 - 1, 1, 2, 2, P.METAL[1]); Px.put(im, w / 2 - 1, 1, P.METAL[3])   # the pin
	Px.outline(im, P.INK)
	return im

## Grass tufts round the foot of the post (UI scale).
static func post_foot(w: int) -> Image:
	var im := Px.img(w, 12)
	for i in 9:
		var x := 2 + (i * (w - 6)) / 8
		var hh := 4 + Px.hash3(i, 7, 1) % 6
		var ramp := P.GRASS
		Px.line(im, x, 11, x - 1, 11 - hh, ramp[2], 2)
		Px.line(im, x + 2, 11, x + 3, 12 - hh, ramp[3], 1)
	Px.ellipse(im, w * 0.5, 10.0, w * 0.5 - 1.0, 2.0, P.GRASS[1])
	Px.outline(im, P.INK)
	return im

# --- Sky ------------------------------------------------------------------------------------------

## A crescent moon (cool cel tones, warm white rim), ink outlined. 22 x 22.
static func moon() -> Image:
	var im := Px.img(22, 22)
	Px.shaded_ellipse(im, 11.0, 11.0, 9.0, 9.0, [P.ICE[1], P.ICE[2], P.ICE[3], P.WHITE], 0, -1, true, 0.5)
	for y in 22:
		for x in 22:
			var dx := x + 0.5 - 15.5
			var dy := y + 0.5 - 8.5
			if dx * dx + dy * dy < 64.0:
				im.set_pixel(x, y, CLEAR)
	Px.put(im, 6, 9, P.ICE[1]); Px.put(im, 8, 14, P.ICE[1]); Px.rect(im, 5, 12, 2, 1, P.ICE[1])   # craters
	Px.outline(im, P.INK)
	return im

## A 'z' for the sleeping sheep (pixel font glyph, light paint, ink outline).
static func zed() -> Image:
	var g := PixelFont.glyph("z")
	var ol := PixelFont.outlined_glyph(g, P.INK)
	for y in ol.get_height():
		for x in ol.get_width():
			if ol.get_pixel(x, y).is_equal_approx(Color.WHITE):
				ol.set_pixel(x, y, P.CANVAS[3])
	return ol

## Two iron nails, for where a plank crosses the post (UI scale).
static func nails(h: int) -> Image:
	var im := Px.img(4, h)
	for y in [4, h - 6]:
		Px.rect(im, 1, y, 2, 2, P.METAL[1]); Px.put(im, 1, y, P.METAL[3])
	return im

## A small woodpile: split logs stacked end-on (3 + 2 + 1), bark sides, pale cut faces. Origin bottom centre.
static func woodpile() -> Image:
	var im := Px.img(30, 22)
	var rows := [[3, 17.0], [2, 11.0], [1, 5.0]]
	for row: Array in rows:
		var n: int = row[0]
		for i in n:
			var cx := 15.0 + (i - (n - 1) * 0.5) * 8.0
			var cy: float = row[1]
			Px.ellipse(im, cx, cy, 4.2, 3.8, P.BARK[1])
			Px.ellipse(im, cx - 0.3, cy - 0.3, 3.2, 2.9, P.WOOD[3])
			Px.ellipse(im, cx - 0.3, cy - 0.3, 1.6, 1.4, P.WOOD[4])
			Px.put(im, int(cx), int(cy), P.WOOD[2])
	Px.outline(im, P.INK)
	return im
