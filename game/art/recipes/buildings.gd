extends RefCounted
## Buildings (every Defs.BUILDINGS kind), construction sites and the campfire flame.
## Canvas: the W*32 x H*32 footprint sits at the bottom with M px each side (roof overhang + outline)
## and `rise` px above it for roofs; 1 px transparent pad below. Origin = bottom-centre of the
## footprint (x = M + W*16, y = last footprint row). Each "building/<kind>" also gets
## "building/<kind>.shadow" (same origin, falls to the lower right).
## Look: chunky parts, each major part outlined in INK (internal part lines too, Tiny-Swords style),
## light from the top-left, 3-4 tones per material, seams/joints in INK_SOFT.
## fx/flame: origin = flame base centre. The campfire's pit centre is the tile centre, i.e. place the
## flame at the campfire origin - (0, 15).

const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")
const M := 4            # side margin: max roof overhang, keeps the outline inside the image
const R2 := 33          # rise above a 2x2 footprint (roof room): canvas 72 x 98, footprint rows 33..96

static func build(s, seed: int) -> void:
	_add(s, "building/crate", _crate(seed), 1, 1, 9, 14)
	_add(s, "building/shelter", _shelter(seed), 2, 2, R2, 34)
	_add(s, "building/storage", _storage(seed), 2, 2, R2, 30)
	_add(s, "building/campfire", _campfire(seed), 1, 1, 4, 10)
	_add(s, "building/woodcutter", _woodcutter(seed), 2, 2, R2, 30)
	_add(s, "building/quarry", _quarry(seed), 2, 2, R2, 24)
	_add(s, "building/forager", _forager(seed), 2, 2, R2, 28)
	_add(s, "building/farm", _farm(seed), 2, 2, R2, 30)
	_add(s, "building/sawmill", _sawmill(seed), 2, 2, R2, 30)
	var s1 := _site1(seed)
	s.add("site/1x1", s1, _origin(1, 1, 8))
	var s2 := _site2(seed)
	s.add("site/2x2", s2, _origin(2, 2, 24))
	s.add_anim("fx/flame", _flame_frames(seed), 10.0, true, Vector2i(8, 23))

# --- Canvas / registry ------------------------------------------------------------------------------

static func _canvas(w: int, h: int, rise: int) -> Image:
	return Px.img(w * 32 + 2 * M, rise + h * 32 + 1)

static func _origin(w: int, h: int, rise: int) -> Vector2i:
	return Vector2i(M + w * 16, rise + h * 32 - 1)

static func _add(s, name: String, im: Image, w: int, h: int, rise: int, depth: int) -> void:
	_outline(im, P.INK)
	var o := _origin(w, h, rise)
	s.add(name, im, o)
	s.add(name + ".shadow", _shadow(im, o, depth), o)

static func _lay(im: Image) -> Image:
	return Px.img(im.get_width(), im.get_height())

## Same result as Px.outline (4-neighbour, 1 px) but done with native blits: fast enough to outline
## every part layer separately, which is what gives the internal TS-style part lines.
static func _outline(im: Image, ink: Color) -> void:
	var w := im.get_width()
	var h := im.get_height()
	var r := Rect2i(0, 0, w, h)
	var solid := Px.img(w, h)
	solid.fill(ink)
	var out := Px.img(w, h)
	for o: Vector2i in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
		out.blit_rect_mask(solid, im, r, o)
	out.blend_rect(im, r, Vector2i.ZERO)
	im.copy_from(out)

## Outline a part layer in INK and paste it onto `dst`.
static func _stamp(dst: Image, lay: Image) -> void:
	_outline(lay, P.INK)
	Px.paste(dst, lay, 0, 0)

static func _pv(a: Array) -> PackedVector2Array:
	var out := PackedVector2Array()
	for i in range(0, a.size(), 2):
		out.append(Vector2(a[i], a[i + 1]))
	return out

## Rounded rect written straight into the pixels (no blending: used for flat translucent shadows).
static func _rrect(im: Image, x: int, y: int, w: int, h: int, rad: float, c: Color) -> void:
	var full := Rect2i(0, 0, im.get_width(), im.get_height())
	for yy in range(y, y + h):
		var d := 0.0
		var k := minf(float(yy - y), float(y + h - 1 - yy))
		if k < rad:
			var dy := rad - k - 0.5
			d = rad - sqrt(maxf(rad * rad - dy * dy, 0.0))
		var ins := roundi(d)
		var rr := Rect2i(x + ins, yy, w - 2 * ins, 1).intersection(full)
		if rr.size.x > 0 and rr.size.y > 0:
			im.fill_rect(rr, c)

## Ground shadow under the base, pushed to the lower right (two flat tones like Px.ground_shadow).
static func _shadow(im: Image, o: Vector2i, depth: int) -> Image:
	var u := im.get_used_rect()
	var sh := Px.img(im.get_width() + 6, o.y + 6)
	var x0 := u.position.x + 4
	var x1 := u.end.x + 4
	var y0 := o.y - depth
	var y1 := o.y + 5
	var c := P.SHADOW
	var a1 := c.a * 0.55
	var a2 := c.a * 0.6
	_rrect(sh, x0, y0, x1 - x0, y1 - y0, 6.0, Color(c.r, c.g, c.b, a1))
	_rrect(sh, x0 + 4, y0 + 3, x1 - x0 - 8, y1 - y0 - 5, 4.0, Color(c.r, c.g, c.b, a2 + a1 * (1.0 - a2)))
	return sh

# --- Material helpers ---------------------------------------------------------------------------------

## Box with a lit top/left edge and a dark bottom/right edge.
static func _box(im: Image, x: int, y: int, w: int, h: int, hi: Color, mid: Color, lo: Color) -> void:
	Px.rect(im, x, y, w, h, mid)
	Px.rect(im, x, y + h - 1, w, 1, lo)
	Px.rect(im, x + w - 1, y, 1, h, lo)
	Px.rect(im, x, y, w, 1, hi)
	Px.rect(im, x, y, 1, h, hi)

## Upright timber/log post: lit left column, dark right column (ramp indices 1..3).
static func _post(im: Image, x: int, y: int, w: int, h: int, ramp: Array) -> void:
	Px.rect(im, x, y, w, h, ramp[2])
	Px.rect(im, x, y, 1, h, ramp[3])
	Px.rect(im, x + w - 1, y, 1, h, ramp[1])

## Vertical boards: seams INK_SOFT, lit left column per board, the odd joint and knot.
static func _vboards(im: Image, x: int, y: int, w: int, h: int, ramp: Array, base: int, bw: int, r: RandomNumberGenerator) -> void:
	Px.rect(im, x, y, w, h, ramp[base])
	var bx := x
	while bx < x + w:
		var ww := mini(bw, x + w - bx)
		if bx > x:
			Px.rect(im, bx, y, 1, h, P.INK_SOFT)
		Px.rect(im, bx + 1, y, 1, h, ramp[base + 1])
		if r.randf() < 0.6 and h > 8:
			Px.rect(im, bx + 1, y + r.randi_range(3, h - 4), ww - 1, 1, ramp[base - 1])
		if r.randf() < 0.4:
			Px.put(im, bx + 2 + r.randi_range(0, maxi(ww - 4, 0)), y + r.randi_range(2, maxi(h - 3, 2)), ramp[base - 1])
		bx += bw

## Horizontal boards: seam row INK_SOFT under each board, lit top row, staggered butt joints.
static func _hboards(im: Image, x: int, y: int, w: int, h: int, ramp: Array, base: int, bh: int, r: RandomNumberGenerator) -> void:
	Px.rect(im, x, y, w, h, ramp[base])
	var by := y
	while by < y + h:
		Px.rect(im, x, by, w, 1, ramp[base + 1])
		if by + bh - 1 < y + h:
			Px.rect(im, x, by + bh - 1, w, 1, P.INK_SOFT)
		if w > 10:
			Px.rect(im, x + r.randi_range(4, w - 5), by, 1, bh - 1, P.INK_SOFT)
		by += bh

## Shingle courses inside a polygon: rows `rh` tall, shingles `sw` wide, staggered, dark course
## line + gap, lit top-left corner, a few tone-jittered shingles.
static func _shingles(im: Image, pts: PackedVector2Array, ramp: Array, base: int, rh: int, sw: int, seed: int) -> void:
	var lay := _lay(im)
	Px.poly(lay, pts, ramp[base])
	var u := lay.get_used_rect()
	var y0 := u.position.y
	var top := ramp.size() - 1
	for y in range(y0, u.end.y):
		var row := (y - y0) / rh
		var ly := (y - y0) % rh
		var off := (row % 2) * (sw / 2) + sw * 8
		for x in range(u.position.x, u.end.x):
			if lay.get_pixel(x, y).a < 0.5:
				continue
			var lx := (x + off) % sw
			var hv := Px.hash3((x + off) / sw, row, seed) % 9
			var t := base
			if hv == 0:
				t = base - 1
			elif hv == 1:
				t = mini(base + 1, top)
			var c: Color = ramp[t]
			if ly == rh - 1:
				c = ramp[maxi(base - 1, 0)] if lx > 0 and lx < sw - 1 else ramp[maxi(base - 2, 0)]
			elif lx == 0 or (ly == rh - 2 and lx == sw - 1):
				c = ramp[maxi(base - 1, 0)]
			elif ly == 0 or (lx == 1 and ly < rh - 2):
				c = ramp[mini(t + 1, top)]
			lay.set_pixel(x, y, c)
	Px.paste(im, lay, 0, 0)

## Course of foundation stones.
static func _stone_course(im: Image, x: int, y: int, w: int, h: int, r: RandomNumberGenerator) -> void:
	Px.rect(im, x, y, w, h, P.STONE[2])
	Px.rect(im, x, y, w, 1, P.STONE[3])
	Px.rect(im, x, y + h - 1, w, 1, P.STONE[1])
	var sx := x + r.randi_range(3, 6)
	while sx < x + w - 3:
		Px.rect(im, sx, y + 1, 1, h - 1, P.INK_SOFT)
		Px.put(im, sx + 1, y, P.STONE[4])
		sx += r.randi_range(6, 9)

## Thick sloped beam (bargeboard, brace): body ramp[2], lit top ramp[3], dark underside ramp[1].
static func _beam(im: Image, x0: int, y0: int, x1: int, y1: int, ramp: Array) -> void:
	Px.line(im, x0, y0, x1, y1, ramp[2], 3)
	Px.line(im, x0, y0 + 1, x1, y1 + 1, ramp[1], 1)
	Px.line(im, x0, y0 - 1, x1, y1 - 1, ramp[3], 1)

## Log end (cut face) seen head-on: bark rim, pale wood face, one growth ring, pith.
static func _log_end(im: Image, cx: float, cy: float, rad: float) -> void:
	Px.ellipse(im, cx, cy, rad, rad, P.BARK[1])
	Px.ellipse(im, cx - 0.3, cy - 0.3, rad - 1.0, rad - 1.0, P.PLANK[3])
	if rad >= 3.0:
		Px.ellipse(im, cx, cy, rad - 2.0, rad - 2.0, P.PLANK[2])
		Px.ellipse(im, cx, cy, maxf(rad - 2.8, 0.6), maxf(rad - 2.8, 0.6), P.PLANK[3])
	Px.put(im, int(cx), int(cy), P.PLANK[1])

## Log lying left-right, seen side-on, cut end on the right.
static func _log_side(im: Image, x: int, y: int, w: int, d: int) -> void:
	Px.rect(im, x, y, w, d, P.BARK[2])
	Px.rect(im, x, y, w, 1, P.BARK[3])
	Px.rect(im, x, y + d - 1, w, 1, P.BARK[1])
	for i in range(x + 3, x + w - 3, 5):
		Px.put(im, i, y + 1 + (i % 3) % maxi(d - 2, 1), P.BARK[1])
	_log_end(im, x + w - 1.0, y + d / 2.0, d / 2.0 + 0.3)

## Wooden crate (3/4 view): lit lid on top, plank front with a dark frame and corner nails.
static func _crate_box(im: Image, x: int, y: int, w: int, h: int, lid: int, r: RandomNumberGenerator) -> void:
	_box(im, x, y, w, lid, P.WOOD[4], P.WOOD[3], P.WOOD[2])
	for i in range(x + 4, x + w - 2, 4):
		Px.rect(im, i, y + 1, 1, lid - 1, P.WOOD[2])
	_hboards(im, x, y + lid, w, h - lid, P.WOOD, 3, 3, r)
	Px.rect(im, x, y + lid, w, 1, P.WOOD[1])
	Px.rect(im, x, y + lid, 2, h - lid, P.WOOD[1])
	Px.rect(im, x + w - 2, y + lid, 2, h - lid, P.WOOD[1])
	Px.rect(im, x, y + h - 2, w, 2, P.WOOD[1])
	Px.rect(im, x, y + lid + 1, 1, h - lid - 2, P.WOOD[2])
	Px.line(im, x + 2, y + h - 3, x + w - 3, y + lid + 1, P.WOOD[3])
	for p in [Vector2i(x, y + lid), Vector2i(x + w - 2, y + lid), Vector2i(x, y + h - 2), Vector2i(x + w - 2, y + h - 2)]:
		Px.rect(im, p.x, p.y, 2, 2, P.METAL[1])
		Px.put(im, p.x, p.y, P.METAL[3])

## Barrel: staves, two iron hoops, lit left side, round lid on top.
static func _barrel(im: Image, x: int, y: int, w: int, h: int) -> void:
	Px.rect(im, x + 1, y + 2, w - 2, h - 3, P.WOOD[2])
	Px.rect(im, x, y + 4, w, h - 7, P.WOOD[2])
	Px.rect(im, x + 1, y + 3, 2, h - 5, P.WOOD[3])
	Px.rect(im, x + w - 3, y + 3, 2, h - 5, P.WOOD[1])
	for i in range(x + 4, x + w - 3, 3):
		Px.rect(im, i, y + 4, 1, h - 6, P.WOOD[1])
	for hy in [y + 4, y + h - 5]:
		Px.rect(im, x, hy, w, 2, P.METAL[1])
		Px.rect(im, x + 1, hy, 3, 1, P.METAL[3])
	Px.ellipse(im, x + w / 2.0, y + 2.5, w / 2.0 - 0.5, 2.5, P.WOOD[1])
	Px.ellipse(im, x + w / 2.0, y + 2.5, w / 2.0 - 1.5, 1.6, P.WOOD[3])

## Grain sack: lumpy canvas body, tied neck, rope.
static func _sack(im: Image, cx: float, by: float, w: float, h: float, lo: int = 1) -> void:
	Px.shaded_ellipse(im, cx, by - h * 0.42, w / 2.0, h * 0.45, P.CANVAS, lo, lo + 2)
	Px.ellipse(im, cx, by - h * 0.86, w * 0.18, h * 0.14, P.CANVAS[lo + 1])
	Px.rect(im, int(cx - w * 0.2), int(by - h * 0.78), int(w * 0.4), 2, P.ROPE[1])

## Small berry (2x2) with a 1 px highlight.
static func _berry(im: Image, x: int, y: int) -> void:
	Px.rect(im, x, y, 2, 2, P.BERRY[2])
	Px.put(im, x + 1, y + 1, P.BERRY[1])
	Px.put(im, x, y, P.BERRY[3])

## Woven basket (rim + weave) heaped with berries.
static func _berry_basket(im: Image, x: int, y: int, w: int, h: int, seed: int, ramp: Array = P.BERRY) -> void:
	# heap of fruit first (sits inside the rim)
	Px.shaded_ellipse(im, x + w / 2.0, y + 2.0, w / 2.0 - 1.0, 3.5, ramp, 1, 2)
	for i in w / 2:
		var bx := x + 1 + (Px.hash3(i, seed, 3) % maxi(w - 3, 1))
		var bys := y - 1 + (Px.hash3(i, seed, 4) % 4)
		if ramp == P.BERRY:
			_berry(im, bx, bys)
		else:
			Px.rect(im, bx, bys, 2, 2, ramp[3])
	# basket body
	Px.rect(im, x, y + 3, w, h - 3, P.ROPE[1])
	Px.rect(im, x + 1, y + h - 1, w - 2, 1, P.ROPE[0])
	for yy in range(y + 4, y + h - 1):
		for xx in range(x, x + w):
			if (xx + yy * 2) % 4 == 0:
				Px.put(im, xx, yy, P.ROPE[0])
			elif (xx + yy * 2) % 4 == 2:
				Px.put(im, xx, yy, P.ROPE[2])
	Px.rect(im, x, y + 3, w, 1, P.ROPE[2])
	Px.rect(im, x - 1, y + 3, 1, 2, P.ROPE[1])
	Px.rect(im, x + w, y + 3, 1, 2, P.ROPE[0])

## Window with a warm glow: dark inset, wood frame, cross mullion, sill.
static func _window(im: Image, x: int, y: int, w: int, h: int) -> void:
	Px.rect(im, x - 1, y - 1, w + 2, h + 2, P.INK_SOFT)
	Px.rect(im, x, y, w, h, P.FIRE[3])
	Px.rect(im, x + w / 2, y, w - w / 2, h, P.FIRE[2])
	Px.rect(im, x, y, w, 2, P.WOOD[0])
	Px.put(im, x + 1, y + 2, P.FIRE[4])
	Px.put(im, x + 2, y + 2, P.FIRE[4])
	Px.put(im, x + 1, y + 3, P.FIRE[4])
	Px.rect(im, x + w / 2 - 1, y, 2, h, P.WOOD[1])
	Px.rect(im, x, y + h / 2, w, 1, P.WOOD[1])
	Px.rect(im, x - 2, y + h + 1, w + 4, 2, P.WOOD[2])
	Px.rect(im, x - 2, y + h + 1, w + 4, 1, P.WOOD[3])

# --- 1x1 ----------------------------------------------------------------------------------------------

## Supply crate: the big iron-banded landing crate (lid boards, brass latch), rope coil on top.
static func _crate(seed: int) -> Image:
	var r := Px.rng(seed, 100)
	var im := _canvas(1, 1, 9)              # 40 x 42, footprint rows 9..40
	var c := _lay(im)
	_box(c, 7, 11, 26, 10, P.WOOD[4], P.WOOD[3], P.WOOD[2])
	for i in [12, 17, 22, 27]:
		Px.rect(c, i, 12, 1, 8, P.WOOD[2])
	_vboards(c, 7, 21, 26, 19, P.WOOD, 2, 5, r)
	Px.rect(c, 7, 20, 26, 2, P.WOOD[1])
	Px.rect(c, 7, 38, 26, 2, P.WOOD[1])
	Px.rect(c, 7, 21, 2, 19, P.WOOD[1])
	Px.rect(c, 31, 21, 2, 19, P.WOOD[1])
	Px.rect(c, 9, 22, 1, 16, P.WOOD[3])
	for by in [25, 33]:
		Px.rect(c, 7, by, 26, 2, P.METAL[1])
		Px.rect(c, 7, by, 26, 1, P.METAL[2])
		for bx in [8, 31]:
			Px.put(c, bx, by, P.METAL[4])
	for bx in [7, 30]:
		Px.rect(c, bx, 11, 3, 3, P.METAL[2])
		Px.put(c, bx + 1, 12, P.METAL[4])
	Px.rect(c, 18, 20, 4, 5, P.BRASS[1])
	Px.rect(c, 18, 20, 3, 4, P.BRASS[3])
	Px.put(c, 19, 22, P.BRASS[1])
	_stamp(im, c)
	var rope := _lay(im)
	Px.ellipse(rope, 24.5, 15.5, 5, 2.6, P.ROPE[1])
	Px.ellipse(rope, 24.5, 15.0, 3, 1.2, P.WOOD[3])
	Px.rect(rope, 21, 14, 3, 1, P.ROPE[2])
	Px.put(rope, 27, 17, P.ROPE[0])
	_stamp(im, rope)
	return im

## Campfire: ring of chunky stones round an ash bed with two crossed logs (the flame is fx/flame).
static func _campfire(seed: int) -> Image:
	var im := _canvas(1, 1, 4)              # 40 x 37, footprint rows 4..35, pit centre (20, 20)
	var cx := 20.0
	var cy := 21.0
	var stones: Array = []
	var n := 10
	for i in n:
		var a := TAU * (i + 0.5) / n + 0.2
		var sx := cx + cos(a) * 12.5
		var sy := cy + sin(a) * 7.0
		var big := 1.0 + 0.25 * sin(a)       # front stones a touch bigger
		stones.append([sy, sx, 3.4 * big + (Px.hash3(i, seed, 7) % 2) * 0.5, 2.6 * big])
	stones.sort_custom(func(p, q): return p[0] < q[0])
	var back := stones.filter(func(p): return p[0] < cy)
	var front := stones.filter(func(p): return p[0] >= cy)
	for st: Array in back:
		var l := _lay(im)
		Px.shaded_ellipse(l, st[1], st[0], st[2], st[3], P.STONE, 1, 4)
		_stamp(im, l)
	var ash := _lay(im)
	Px.ellipse(ash, cx, cy, 9.5, 5.0, P.INK_SOFT)
	Px.ellipse(ash, cx, cy + 0.5, 7.0, 3.2, P.DIRT[0])
	for i in 7:
		Px.put(ash, int(cx) - 6 + Px.hash3(i, seed, 11) % 13, int(cy) - 2 + Px.hash3(i, seed, 12) % 5, P.FIRE[1] if i % 2 == 0 else P.EMBER)
	Px.paste(im, ash, 0, 0)
	for k in 2:
		var l := _lay(im)
		if k == 0:
			_beam(l, 12, 17, 27, 24, P.BARK)
			_log_end(l, 27.5, 24.0, 2.4)
		else:
			_beam(l, 13, 25, 28, 17, P.BARK)
			_log_end(l, 13.0, 25.0, 2.4)
		_stamp(im, l)
	for st: Array in front:
		var l := _lay(im)
		Px.shaded_ellipse(l, st[1], st[0], st[2], st[3], P.STONE, 1, 4)
		_stamp(im, l)
	return im

# --- 2x2 ----------------------------------------------------------------------------------------------
# Canvas 72 x 98: footprint x 4..67, rows 33..96 (96 = ground line), roofs may rise to row 1.

## Shelter: plaster-and-timber cottage, red shingled hip roof, porch gable, chimney, glowing windows.
static func _shelter(seed: int) -> Image:
	var r := Px.rng(seed, 101)
	var im := _canvas(2, 2, R2)
	# walls
	var wall := _lay(im)
	Px.rect(wall, 10, 60, 52, 32, P.CANVAS[2])
	for i in 14:
		Px.rect(wall, r.randi_range(14, 56), r.randi_range(68, 88), r.randi_range(1, 3), 1, P.CANVAS[3])
	Px.rect(wall, 10, 60, 52, 6, P.CANVAS[1])                  # cast shadow under the eave
	_post(wall, 10, 60, 4, 32, P.WOOD)
	_post(wall, 58, 60, 4, 32, P.WOOD)
	Px.rect(wall, 10, 60, 4, 6, P.WOOD[1])
	Px.rect(wall, 58, 60, 4, 6, P.WOOD[1])
	Px.rect(wall, 10, 87, 52, 3, P.WOOD[2])
	Px.rect(wall, 10, 87, 52, 1, P.WOOD[3])
	Px.rect(wall, 10, 89, 52, 1, P.WOOD[1])
	_stone_course(wall, 9, 90, 54, 6, r)
	_window(wall, 17, 71, 9, 9)
	_window(wall, 47, 71, 9, 9)
	# flower box under the left window
	Px.rect(wall, 15, 83, 13, 3, P.WOOD[1])
	Px.rect(wall, 15, 83, 13, 1, P.WOOD[2])
	for i in 6:
		var fx := 16 + i * 2
		Px.put(wall, fx, 82, P.LEAF[3])
		Px.put(wall, fx + (i % 2), 81, P.FLOWER[i % 2])
	# door (arched), frame, step, handle
	Px.rect(wall, 29, 72, 14, 19, P.WOOD[3])
	Px.ellipse(wall, 36.0, 73.0, 7.0, 4.0, P.WOOD[3])
	Px.rect(wall, 31, 74, 10, 17, P.WOOD[1])
	Px.ellipse(wall, 36.0, 74.5, 5.0, 3.0, P.WOOD[1])
	for i in [33, 36, 39]:
		Px.rect(wall, i, 73, 1, 18, P.WOOD[0])
	Px.rect(wall, 31, 74, 1, 17, P.WOOD[2])
	Px.rect(wall, 38, 82, 2, 2, P.BRASS[3])
	Px.rect(wall, 27, 91, 18, 3, P.STONE[3])
	Px.rect(wall, 27, 93, 18, 1, P.STONE[1])
	# lantern beside the door
	Px.rect(wall, 46, 76, 3, 1, P.METAL[1])
	Px.rect(wall, 47, 77, 3, 4, P.FIRE[3])
	Px.put(wall, 47, 77, P.FIRE[4])
	Px.rect(wall, 47, 81, 3, 1, P.METAL[1])
	_stamp(im, wall)
	# hip roof
	var roof := _lay(im)
	_shingles(roof, _pv([17, 12, 55, 12, 70, 63, 2, 63]), P.ROOF, 2, 5, 6, seed)
	Px.line(roof, 16, 13, 3, 62, P.ROOF[4])
	Px.line(roof, 56, 13, 69, 62, P.ROOF[1])
	Px.rect(roof, 2, 63, 68, 3, P.ROOF[1])
	Px.rect(roof, 2, 65, 68, 1, P.ROOF[0])
	Px.rect(roof, 3, 63, 66, 1, P.ROOF[3])
	_stamp(im, roof)
	# ridge cap
	var ridge := _lay(im)
	Px.rect(ridge, 16, 9, 41, 4, P.ROOF[2])
	Px.rect(ridge, 16, 9, 41, 1, P.ROOF[4])
	Px.rect(ridge, 16, 12, 41, 1, P.ROOF[1])
	for i in range(20, 56, 6):
		Px.rect(ridge, i, 10, 1, 2, P.ROOF[1])
	_stamp(im, ridge)
	# chimney (sits on the front slope)
	var ch := _lay(im)
	_box(ch, 46, 8, 9, 24, P.STONE[3], P.STONE[2], P.STONE[1])
	for yy in range(12, 31, 4):
		Px.rect(ch, 47, yy, 7, 1, P.INK_SOFT)
		Px.put(ch, 48 + (yy % 8) / 2, yy - 2, P.INK_SOFT)
	_box(ch, 44, 5, 13, 4, P.STONE[4], P.STONE[3], P.STONE[1])
	Px.rect(ch, 47, 5, 7, 1, P.INK_SOFT)
	_stamp(im, ch)
	# porch gable over the door
	var gab := _lay(im)
	Px.poly(gab, _pv([36, 42, 52, 69, 20, 69]), P.CANVAS[2])
	Px.poly(gab, _pv([36, 45, 49, 67, 23, 67]), P.CANVAS[1])
	Px.poly(gab, _pv([36, 49, 47, 67, 25, 67]), P.CANVAS[2])
	Px.ellipse(gab, 36.5, 59.5, 3.5, 3.5, P.WOOD[1])
	Px.ellipse(gab, 36.5, 59.5, 2.5, 2.5, P.FIRE[3])
	Px.rect(gab, 36, 57, 1, 6, P.WOOD[1])
	Px.rect(gab, 34, 59, 6, 1, P.WOOD[1])
	_beam(gab, 36, 41, 19, 70, P.WOOD)
	_beam(gab, 36, 41, 53, 70, P.WOOD)
	Px.rect(gab, 34, 38, 5, 4, P.WOOD[3])
	Px.rect(gab, 35, 38, 3, 1, P.WOOD[4])
	_stamp(im, gab)
	return im

## Storage: front-gabled plank barn with a braced double door and hay-loft hatch; crates, barrels, sacks.
static func _storage(seed: int) -> Image:
	var r := Px.rng(seed, 102)
	var im := _canvas(2, 2, R2)
	# roof slopes (behind the gable face), dark wood shingles
	var roof := _lay(im)
	_shingles(roof, _pv([36, 12, 36, 30, 6, 64, 6, 48]), P.WOOD, 2, 4, 5, seed)
	_shingles(roof, _pv([36, 12, 66, 48, 66, 64, 36, 30]), P.WOOD, 1, 4, 5, seed + 1)
	Px.line(roof, 36, 12, 36, 30, P.WOOD[4])
	_stamp(im, roof)
	# front wall + gable face
	var face := _lay(im)
	Px.poly(face, _pv([36, 30, 61, 58, 61, 94, 11, 94, 11, 58]), P.WOOD[3])
	var boards := _lay(im)
	_vboards(boards, 11, 28, 50, 66, P.WOOD, 2, 5, r)
	var wall := _lay(im)                                            # boards clipped to the face shape
	wall.blit_rect_mask(boards, face, Rect2i(Vector2i.ZERO, im.get_size()), Vector2i.ZERO)
	Px.rect(wall, 11, 58, 50, 3, P.WOOD[1])                       # cross beam
	Px.rect(wall, 11, 58, 50, 1, P.WOOD[3])
	_post(wall, 11, 58, 3, 36, P.WOOD)
	_post(wall, 58, 58, 3, 36, P.WOOD)
	# hay-loft hatch + hoist beam
	_box(wall, 31, 40, 11, 11, P.WOOD[1], P.INK_SOFT, P.WOOD[0])
	Px.rect(wall, 33, 42, 7, 8, P.INK)
	Px.rect(wall, 33, 47, 7, 3, P.WOOD[0])
	# double door: dark frame, two braced leaves
	Px.rect(wall, 23, 64, 26, 30, P.WOOD[1])
	for lx in [25, 37]:
		_vboards(wall, lx, 66, 10, 28, P.WOOD, 2, 5, r)
		Px.rect(wall, lx, 66, 10, 2, P.WOOD[3])
		Px.rect(wall, lx, 79, 10, 2, P.WOOD[3])
		Px.rect(wall, lx, 92, 10, 2, P.WOOD[1])
		Px.line(wall, lx, 92, lx + 9, 67, P.WOOD[3], 1)
		Px.line(wall, lx + 1, 92, lx + 9, 69, P.WOOD[1], 1)
	Px.rect(wall, 35, 66, 2, 28, P.INK_SOFT)
	Px.rect(wall, 33, 78, 2, 3, P.METAL[2])
	Px.rect(wall, 37, 78, 2, 3, P.METAL[2])
	_stamp(im, wall)
	# bargeboards + hoist
	var bb := _lay(im)
	_beam(bb, 36, 28, 7, 61, P.WOOD)
	_beam(bb, 36, 28, 65, 61, P.WOOD)
	Px.rect(bb, 33, 26, 7, 4, P.WOOD[3])
	_stamp(im, bb)
	var hoist := _lay(im)
	_box(hoist, 34, 33, 4, 4, P.WOOD[3], P.WOOD[2], P.WOOD[1])
	Px.rect(hoist, 36, 37, 1, 4, P.ROPE[1])
	_stamp(im, hoist)
	# props: crates (left), barrels + sack (right)
	var c1 := _lay(im)
	_crate_box(c1, 1, 82, 13, 13, 4, r)
	_stamp(im, c1)
	var c2 := _lay(im)
	_crate_box(c2, 3, 70, 11, 12, 4, r)
	_stamp(im, c2)
	var b1 := _lay(im)
	_barrel(b1, 58, 74, 10, 13)
	_stamp(im, b1)
	var b2 := _lay(im)
	_barrel(b2, 60, 82, 10, 13)
	_stamp(im, b2)
	var sk := _lay(im)
	_sack(sk, 54.0, 95.0, 9.0, 11.0, 0)
	_stamp(im, sk)
	return im

## Woodcutter: lean-to with a leafy branch roof over stacked firewood, log pile, chopping block + axe.
static func _woodcutter(seed: int) -> Image:
	var r := Px.rng(seed, 103)
	var im := _canvas(2, 2, R2)
	# back wall (in shade), firewood stack on the left, bow saw hung on the right
	var back := _lay(im)
	_vboards(back, 8, 40, 38, 52, P.WOOD, 1, 5, r)
	Px.rect(back, 8, 40, 38, 18, P.WOOD[0])
	for row in 3:
		for col in 3:
			_log_end(back, 13.5 + col * 7.0 + (row % 2) * 3.5, 89.0 - row * 6.0, 3.2)
	Px.line(back, 32, 70, 42, 70, P.METAL[3])
	Px.line(back, 32, 70, 34, 64, P.WOOD[3])
	Px.line(back, 34, 64, 40, 64, P.WOOD[3])
	Px.line(back, 40, 64, 42, 70, P.WOOD[3])
	_stamp(im, back)
	# leafy roof: clumps over a sloped frame, crown clumps break the top edge
	var roof := _lay(im)
	Px.poly(roof, _pv([4, 30, 50, 25, 53, 58, 6, 62]), P.LEAF[1])
	for row in 6:
		for col in 9:
			var x := 6.0 + col * 5.8 + (row % 2) * 2.9 + float(Px.hash3(col, row, seed) % 3)
			var y := 29.0 + row * 6.0 - x * 0.1
			if x > 53.0:
				continue
			Px.shaded_ellipse(roof, x, y, 4.6, 3.8, P.LEAF, 1, 4)
	for i in 6:
		Px.shaded_ellipse(roof, 8.0 + i * 8.6, 26.5 - i * 0.7 + (i % 2) * 1.5, 5.2, 4.4, P.LEAF, 1, 4)
	Px.shaded_ellipse(roof, 4.5, 44.0, 3.5, 5.0, P.LEAF, 1, 3)
	Px.shaded_ellipse(roof, 53.5, 40.0, 3.5, 5.0, P.LEAF, 1, 3)
	for i in 9:
		Px.shaded_ellipse(roof, 7.0 + i * 5.6, 60.5 - i * 0.45, 3.6, 3.2, P.LEAF, 1, 3)
	for i in 10:
		Px.put(roof, 8 + Px.hash3(i, seed, 61) % 42, 28 + Px.hash3(i, seed, 62) % 28, P.LEAF[4])
	_stamp(im, roof)
	# front beam + posts
	var fr := _lay(im)
	_post(fr, 5, 58, 4, 36, P.BARK)
	_post(fr, 46, 58, 4, 36, P.BARK)
	_log_side(fr, 3, 56, 50, 4)
	_stamp(im, fr)
	# log pile on the right (lying logs, ends to the viewer)
	var pile := _lay(im)
	for p in [[56.5, 88.5], [64.5, 88.5], [60.5, 81.5], [52.5, 81.5], [56.5, 74.5]]:
		_log_end(pile, p[0], p[1], 4.3)
	_stamp(im, pile)
	# chopping block with an axe
	var blk := _lay(im)
	Px.rect(blk, 29, 86, 14, 8, P.BARK[2])
	Px.rect(blk, 29, 86, 2, 8, P.BARK[3])
	Px.rect(blk, 40, 86, 3, 8, P.BARK[1])
	Px.ellipse(blk, 36.0, 86.0, 7.0, 3.0, P.PLANK[3])
	Px.ellipse(blk, 36.0, 86.0, 4.5, 1.8, P.PLANK[2])
	Px.ellipse(blk, 36.0, 86.0, 2.5, 1.0, P.PLANK[3])
	_stamp(im, blk)
	var axe := _lay(im)
	Px.line(axe, 37, 85, 45, 72, P.WOOD[3], 2)
	Px.line(axe, 38, 85, 46, 72, P.WOOD[1], 1)
	Px.poly(axe, _pv([31, 80, 38, 84, 37, 88, 32, 87]), P.METAL[2])
	Px.line(axe, 31, 81, 31, 86, P.METAL[4])
	_stamp(im, axe)
	for i in 5:
		Px.rect(im, 18 + Px.hash3(i, seed, 21) % 26, 94 + Px.hash3(i, seed, 22) % 2, 2, 1, P.PLANK[3])
	return im

## Quarry: cut rock face with drill marks, A-frame crane lifting a block, stacked cut stone, pickaxe.
static func _quarry(seed: int) -> Image:
	var im := _canvas(2, 2, R2)
	# craggy outcrop at the back (two boulders) and a squared-off cut ledge in front of it
	_crag(im, [44, 64, 42, 40, 50, 30, 60, 32, 68, 42, 68, 64], [42, 40, 50, 30, 60, 32, 56, 40, 46, 43],
		[56, 40, 60, 32, 68, 42, 68, 64, 58, 64])
	_crag(im, [21, 66, 22, 46, 29, 36, 39, 39, 45, 50, 45, 66], [22, 46, 29, 36, 39, 39, 35, 45, 25, 48],
		[35, 45, 39, 39, 45, 50, 45, 66, 38, 66])
	var rock := _lay(im)
	_stone_block(rock, 26, 58, 30, 16, 5)
	for dx in range(30, 52, 6):
		Px.rect(rock, dx, 65, 1, 6, P.STONE[1])
		Px.put(rock, dx + 1, 65, P.STONE[3])
	_stamp(im, rock)
	# crane: A-frame legs, cross bar with winch, boom, brace, rope + hanging block
	var crane := _lay(im)
	_beam(crane, 8, 93, 16, 30, P.WOOD)
	_beam(crane, 25, 93, 17, 30, P.WOOD)
	Px.rect(crane, 9, 72, 16, 3, P.WOOD[2])
	Px.rect(crane, 9, 72, 16, 1, P.WOOD[3])
	_beam(crane, 16, 30, 50, 25, P.WOOD)
	_beam(crane, 20, 54, 34, 28, P.WOOD)
	Px.ellipse(crane, 17.0, 73.5, 4.0, 4.0, P.WOOD[1])
	Px.ellipse(crane, 17.0, 73.5, 3.0, 3.0, P.ROPE[1])
	Px.rect(crane, 15, 72, 5, 1, P.ROPE[2])
	_stamp(im, crane)
	var rope := _lay(im)
	Px.line(rope, 48, 28, 48, 40, P.ROPE[1])
	Px.line(rope, 18, 31, 47, 27, P.ROPE[2])
	Px.rect(rope, 47, 40, 3, 2, P.METAL[1])
	_stamp(im, rope)
	var hang := _lay(im)
	_stone_block(hang, 41, 42, 15, 11, 4)
	_stamp(im, hang)
	for b in [[37, 82, 15, 13], [52, 82, 16, 13], [44, 70, 15, 12]]:
		var l := _lay(im)
		_stone_block(l, b[0], b[1], b[2], b[3], 4)
		_stamp(im, l)
	var pk := _lay(im)
	Px.line(pk, 27, 95, 34, 77, P.WOOD[3], 2)
	Px.line(pk, 28, 95, 35, 77, P.WOOD[1], 1)
	Px.line(pk, 28, 77, 35, 75, P.METAL[2], 2)
	Px.line(pk, 35, 75, 40, 79, P.METAL[2], 2)
	Px.put(pk, 28, 77, P.METAL[4])
	Px.put(pk, 34, 75, P.METAL[4])
	_stamp(im, pk)
	for st in [[12.0, 94.0, 3.2, 2.4], [19.5, 95.0, 2.4, 1.8], [33.0, 95.5, 2.2, 1.6]]:
		var l := _lay(im)
		Px.shaded_ellipse(l, st[0], st[1], st[2], st[3], P.STONE, 1, 4)
		_stamp(im, l)
	return im

## Angular boulder (outline, lit top facet, shaded right facet), outlined as its own part.
static func _crag(im: Image, body: Array, top: Array, side: Array) -> void:
	var l := _lay(im)
	Px.poly(l, _pv(body), P.STONE[2])
	Px.poly(l, _pv(top), P.STONE[3])
	Px.poly(l, _pv(side), P.STONE[1])
	for i in range(0, top.size() - 6, 2):
		Px.line(l, top[i], top[i + 1], top[i + 2], top[i + 3], P.STONE[4])
	_stamp(im, l)

## Cut stone block (3/4 view): pale top, lit front edge, darker right side, a chisel scratch.
static func _stone_block(im: Image, x: int, y: int, w: int, h: int, top: int) -> void:
	Px.rect(im, x, y, w, top, P.STONE[4])
	Px.rect(im, x + w - 2, y, 2, top, P.STONE[3])
	Px.rect(im, x, y + top - 1, w, 1, P.STONE[3])
	Px.rect(im, x, y + top, w, h - top, P.STONE[2])
	Px.rect(im, x, y + top, 1, h - top, P.STONE[3])
	Px.rect(im, x + w - 3, y + top, 3, h - top, P.STONE[1])
	Px.rect(im, x, y + h - 1, w, 1, P.STONE[1])
	Px.rect(im, x + 2, y + h - 4, 4, 1, P.STONE[1])
	Px.put(im, x + 6, y + h - 5, P.STONE[1])

## Forager: market stall, striped berry-red awning, plank counter with baskets of berries.
static func _forager(seed: int) -> Image:
	var r := Px.rng(seed, 105)
	var im := _canvas(2, 2, R2)
	# back wall (shade) between the posts
	var back := _lay(im)
	_vboards(back, 9, 50, 54, 26, P.WOOD, 1, 6, r)
	Px.rect(back, 9, 50, 54, 8, P.WOOD[0])
	_stamp(im, back)
	# posts
	var posts := _lay(im)
	_post(posts, 7, 46, 4, 48, P.WOOD)
	_post(posts, 61, 46, 4, 48, P.WOOD)
	_stamp(im, posts)
	# counter: lit top, plank front, baskets
	var ctr := _lay(im)
	_box(ctr, 5, 72, 62, 5, P.WOOD[4], P.WOOD[3], P.WOOD[2])
	_hboards(ctr, 6, 77, 60, 17, P.WOOD, 2, 4, r)
	Px.rect(ctr, 6, 77, 60, 1, P.WOOD[1])
	_stamp(im, ctr)
	var bx := [9, 25, 41, 54]
	var bw := [14, 13, 12, 10]
	for i in 4:
		var l := _lay(im)
		_berry_basket(l, bx[i], 65, bw[i], 9, seed + i, P.BERRY if i != 2 else P.LEAF)
		_stamp(im, l)
	# awning: canvas stripes sloping toward the viewer + scalloped valance
	var aw := _lay(im)
	Px.poly(aw, _pv([6, 26, 66, 26, 70, 52, 2, 52]), P.CANVAS[3])
	var u := aw.get_used_rect()
	for y in range(u.position.y, u.end.y):
		var t := float(y - 26) / 26.0
		for x in range(u.position.x, u.end.x):
			if aw.get_pixel(x, y).a < 0.5:
				continue
			var sx := (x - 36.0) / (1.0 + t * 0.13) + 36.0
			var red := (int(floor((sx - 2.0) / 8.0)) % 2) == 0
			var c: Color
			if red:
				c = P.BERRY[2] if t < 0.62 else P.BERRY[1]
				if y < 28:
					c = P.BERRY[3]
			else:
				c = P.CANVAS[3] if t < 0.62 else P.CANVAS[2]
			aw.set_pixel(x, y, c)
	for i in 9:
		var vx := 2.0 + i * 7.6
		var red := i % 2 == 0
		Px.ellipse(aw, vx + 3.8, 53.0, 3.9, 4.0, P.BERRY[1] if red else P.CANVAS[1])
		Px.ellipse(aw, vx + 3.6, 52.5, 3.2, 3.2, P.BERRY[2] if red else P.CANVAS[2])
	Px.rect(aw, 4, 50, 64, 2, P.WOOD[2])
	Px.rect(aw, 4, 50, 64, 1, P.WOOD[3])
	Px.rect(aw, 6, 24, 60, 3, P.WOOD[2])
	Px.rect(aw, 6, 24, 60, 1, P.WOOD[3])
	_stamp(im, aw)
	# overflow basket of berries on the ground at the corner
	var gb := _lay(im)
	_berry_basket(gb, 57, 86, 12, 9, seed + 9)
	_stamp(im, gb)
	return im

## Farm: thatched tool shed, hay bale, wheat sheaf, pitchfork, fence.
static func _farm(seed: int) -> Image:
	var r := Px.rng(seed, 106)
	var im := _canvas(2, 2, R2)
	# shed walls
	var wall := _lay(im)
	_vboards(wall, 9, 58, 38, 36, P.WOOD, 2, 5, r)
	Px.rect(wall, 9, 58, 38, 5, P.WOOD[1])
	Px.rect(wall, 21, 68, 12, 26, P.WOOD[0])
	Px.rect(wall, 22, 69, 10, 25, P.INK_SOFT)
	Px.rect(wall, 21, 68, 12, 1, P.WOOD[3])
	_window(wall, 37, 70, 6, 6)
	# hoe hanging inside the door
	Px.line(wall, 25, 92, 29, 72, P.WOOD[2], 1)
	Px.rect(wall, 27, 71, 4, 2, P.METAL[2])
	_stamp(im, wall)
	# thatch roof: thick rounded hip with layered straw and a ragged eave
	var th := _lay(im)
	Px.poly(th, _pv([11, 34, 45, 34, 53, 60, 3, 60]), P.THATCH[2])
	Px.ellipse(th, 28.0, 35.0, 18.0, 5.0, P.THATCH[2])
	var u := th.get_used_rect()
	for y in range(u.position.y, u.end.y):
		var band := (y - 18) % 7
		for x in range(u.position.x, u.end.x):
			if th.get_pixel(x, y).a < 0.5:
				continue
			var h := Px.hash3(x, y / 3, seed)
			var c: Color = P.THATCH[2]
			if band >= 5:
				c = P.THATCH[1] if (h % 3) != 0 else P.THATCH[0]
			elif h % 5 == 0:
				c = P.THATCH[3]
			elif h % 7 == 0:
				c = P.THATCH[1]
			if band == 0 and h % 2 == 0:
				c = P.THATCH[4]
			if x < 14.0 - (y - 34) * 0.31 and band < 5:
				c = P.THATCH[3] if h % 2 == 0 else c
			th.set_pixel(x, y, c)
	for x in range(5, 52):
		var k := Px.hash3(x, 9, seed) % 3
		Px.rect(th, x, 60, 1, 1 + k, P.THATCH[1] if x % 2 else P.THATCH[2])
	_stamp(im, th)
	# hay bale behind the fence
	var hay := _lay(im)
	Px.rect(hay, 50, 68, 17, 14, P.WHEAT[2])
	Px.rect(hay, 51, 67, 15, 1, P.WHEAT[3])
	Px.rect(hay, 50, 68, 17, 2, P.WHEAT[3])
	Px.rect(hay, 50, 80, 17, 2, P.WHEAT[1])
	for i in 12:
		Px.rect(hay, 51 + Px.hash3(i, seed, 41) % 15, 70 + Px.hash3(i, seed, 42) % 9, 2, 1, P.WHEAT[1] if i % 2 else P.WHEAT[3])
	Px.rect(hay, 54, 67, 1, 15, P.ROPE[0])
	Px.rect(hay, 62, 67, 1, 15, P.ROPE[0])
	_stamp(im, hay)
	# fence
	var fn := _lay(im)
	for px in [47, 57, 66]:
		_post(fn, px, 77, 3, 18, P.PLANK)
		Px.put(fn, px + 1, 76, P.PLANK[3])
	Px.rect(fn, 47, 81, 22, 2, P.PLANK[2])
	Px.rect(fn, 47, 81, 22, 1, P.PLANK[3])
	Px.rect(fn, 47, 88, 22, 2, P.PLANK[2])
	Px.rect(fn, 47, 88, 22, 1, P.PLANK[3])
	_stamp(im, fn)
	# wheat sheaf leaning by the shed
	var sh := _lay(im)
	for i in 7:
		Px.line(sh, 8 + i, 95, 5 + i * 2, 76, P.WHEAT[1] if i % 2 else P.WHEAT[2], 1)
	for i in 7:
		Px.rect(sh, 4 + i * 2, 72 + (i % 2), 2, 4, P.WHEAT[3])
		Px.put(sh, 4 + i * 2, 72 + (i % 2), P.WHEAT[3].lightened(0.15))
	Px.rect(sh, 7, 86, 8, 2, P.ROPE[1])
	_stamp(im, sh)
	return im

## Sawmill: open plank-roofed shed, saw bench with a big round blade, log on the rails, plank stacks.
static func _sawmill(seed: int) -> Image:
	var r := Px.rng(seed, 107)
	var im := _canvas(2, 2, R2)
	var back := _lay(im)
	_vboards(back, 9, 52, 54, 36, P.WOOD, 1, 6, r)
	Px.rect(back, 9, 52, 54, 7, P.WOOD[0])
	_stamp(im, back)
	var posts := _lay(im)
	_post(posts, 7, 52, 4, 43, P.WOOD)
	_post(posts, 61, 52, 4, 43, P.WOOD)
	_stamp(im, posts)
	# blade (its lower half hides behind the bench front)
	var bl := _lay(im)
	_blade(bl, 38.0, 73.0, 13.0)
	_stamp(im, bl)
	var lg := _lay(im)
	_log_side(lg, 10, 69, 15, 7)
	_stamp(im, lg)
	var bn := _lay(im)
	_box(bn, 8, 76, 56, 4, P.PLANK[3], P.PLANK[2], P.PLANK[1])
	_hboards(bn, 9, 80, 54, 8, P.WOOD, 2, 4, r)
	Px.rect(bn, 10, 88, 3, 7, P.WOOD[1])
	Px.rect(bn, 59, 88, 3, 7, P.WOOD[1])
	Px.rect(bn, 35, 81, 6, 5, P.METAL[1])
	Px.rect(bn, 36, 82, 4, 3, P.METAL[2])
	Px.put(bn, 36, 82, P.METAL[4])
	_stamp(im, bn)
	# plank roof: two courses of boards running down the slope, ridge beam, eave board
	var rf := _lay(im)
	Px.poly(rf, _pv([7, 30, 65, 30, 70, 54, 2, 54]), P.PLANK[2])
	var u := rf.get_used_rect()
	for y in range(u.position.y, u.end.y):
		var t := float(y - 30) / 24.0
		var low := y > 42
		for x in range(u.position.x, u.end.x):
			if rf.get_pixel(x, y).a < 0.5:
				continue
			var sx := (x - 36.0) / (1.0 + t * 0.12) + 36.0 + (3.0 if low else 0.0)
			var col := int(floor(sx / 6.0))
			var lx := posmod(int(floor(sx)), 6)
			var c: Color = P.PLANK[2] if Px.hash3(col, 1 if low else 0, seed) % 3 else P.PLANK[3]
			if lx == 0:
				c = P.PLANK[0]
			elif lx == 1:
				c = P.PLANK[3]
			if y == 42 or y == 43:
				c = P.PLANK[1] if y == 43 else P.PLANK[0]
			rf.set_pixel(x, y, c)
	Px.rect(rf, 2, 54, 68, 3, P.PLANK[1])
	Px.rect(rf, 2, 54, 68, 1, P.PLANK[2])
	Px.rect(rf, 6, 28, 60, 3, P.WOOD[2])
	Px.rect(rf, 6, 28, 60, 1, P.WOOD[3])
	_stamp(im, rf)
	# plank stacks out front (right) + sawdust (left)
	for k in 4:
		var l := _lay(im)
		var py := 93 - k * 3
		var x0 := 44 + (k % 2) * 2
		_box(l, x0, py, 24 - (k % 2) * 3, 3, P.PLANK[3], P.PLANK[2], P.PLANK[1])
		Px.rect(l, x0 + 23 - (k % 2) * 3, py, 1, 3, P.PLANK[0])
		_stamp(im, l)
	var dust := _lay(im)
	Px.shaded_ellipse(dust, 21.0, 95.0, 8.0, 3.0, P.PLANK, 2, 3)
	_stamp(im, dust)
	return im

## Circular saw blade: steel disc, cel-lit, teeth round the rim, hub.
static func _blade(im: Image, cx: float, cy: float, rad: float) -> void:
	for i in 24:
		var a := TAU * i / 24.0
		var tx := cx + cos(a) * (rad + 0.8)
		var ty := cy + sin(a) * (rad + 0.8)
		Px.rect(im, int(tx) - 1, int(ty) - 1, 2, 2, P.METAL[3] if cos(a) - sin(a) < 0.3 else P.METAL[2])
	Px.shaded_ellipse(im, cx, cy, rad, rad, P.METAL, 1, 4, false, 0.9)
	Px.ellipse(im, cx, cy, rad * 0.62, rad * 0.62, P.METAL[2])
	Px.ellipse(im, cx - 0.5, cy - 0.5, rad * 0.55, rad * 0.55, P.METAL[3])
	Px.ellipse(im, cx, cy, 3.0, 3.0, P.METAL[1])
	Px.ellipse(im, cx, cy, 1.6, 1.6, P.METAL[0])
	Px.put(im, int(cx - rad * 0.5), int(cy - rad * 0.5), P.METAL[4])
	Px.put(im, int(cx - rad * 0.5) + 1, int(cy - rad * 0.5), P.METAL[4])

# --- Construction sites -------------------------------------------------------------------------------

## Trampled dirt pad (soft-edged, no ink) under a site.
static func _dirt_pad(im: Image, x: int, y: int, w: int, h: int, seed: int) -> void:
	_rrect(im, x, y, w, h, 7.0, P.DIRT[2])
	_rrect(im, x + 1, y + 1, w - 2, h - 2, 6.0, P.DIRT[3])
	_rrect(im, x + 3, y + 3, w - 6, h - 5, 5.0, P.DIRT[2])
	for i in (w * h) / 30:
		Px.put(im, x + 3 + Px.hash3(i, seed, 51) % (w - 6), y + 3 + Px.hash3(i, seed, 52) % (h - 6), P.DIRT[1] if i % 3 else P.DIRT[3])

## Stake with a pointed top.
static func _stake(im: Image, x: int, y: int, h: int) -> void:
	_post(im, x, y + 2, 3, h - 2, P.WOOD)
	Px.rect(im, x + 1, y, 1, 2, P.WOOD[3])
	Px.put(im, x, y + 1, P.WOOD[3])

## Sagging rope between two points (drawn after the ink pass: thin, no outline).
static func _rope(im: Image, x0: int, y0: int, x1: int, y1: int, sag: float) -> void:
	var n := maxi(absi(x1 - x0), absi(y1 - y0))
	for i in n + 1:
		var t := float(i) / maxf(n, 1)
		var x := roundi(lerpf(x0, x1, t))
		var y := roundi(lerpf(y0, y1, t) + sag * 4.0 * t * (1.0 - t))
		Px.put(im, x, y, P.ROPE[1])
		Px.put(im, x, y + 1, P.ROPE[0])

static func _site1(seed: int) -> Image:
	var im := _canvas(1, 1, 8)              # 40 x 41, footprint rows 8..39
	_dirt_pad(im, 5, 14, 30, 26, seed)
	var obj := _lay(im)
	for p in [[7, 12], [30, 12]]:
		var l := _lay(im)
		_stake(l, p[0], p[1], 9)
		_stamp(obj, l)
	var pl := _lay(im)
	_box(pl, 11, 27, 18, 3, P.PLANK[3], P.PLANK[2], P.PLANK[1])
	_box(pl, 13, 24, 15, 3, P.PLANK[3], P.PLANK[2], P.PLANK[1])
	_stamp(obj, pl)
	var pl2 := _lay(im)
	Px.line(pl2, 12, 22, 26, 18, P.PLANK[2], 2)
	Px.line(pl2, 12, 21, 26, 17, P.PLANK[3], 1)
	_stamp(obj, pl2)
	for p in [[6, 30], [31, 30]]:
		var l := _lay(im)
		_stake(l, p[0], p[1], 9)
		_stamp(obj, l)
	Px.paste(im, obj, 0, 0)
	_rope(im, 9, 14, 30, 14, 1.5)
	_rope(im, 8, 14, 7, 32, 0.8)
	_rope(im, 31, 14, 32, 32, 0.8)
	_rope(im, 8, 32, 32, 32, 2.0)
	return im

static func _site2(seed: int) -> Image:
	var r := Px.rng(seed, 111)
	var im := _canvas(2, 2, 24)             # 72 x 89, footprint rows 24..87
	_dirt_pad(im, 5, 34, 62, 54, seed)
	var obj := _lay(im)
	# back stakes
	for p in [[7, 33], [62, 33]]:
		var l := _lay(im)
		_stake(l, p[0], p[1], 10)
		_stamp(obj, l)
	# scaffold: two poles, ledger, plank deck, cross brace, a started wall frame
	var sc := _lay(im)
	_post(sc, 14, 14, 3, 66, P.WOOD)
	_post(sc, 50, 14, 3, 66, P.WOOD)
	_post(sc, 32, 30, 3, 50, P.WOOD)
	Px.line(sc, 16, 76, 33, 34, P.WOOD[2], 2)
	Px.line(sc, 34, 76, 51, 34, P.WOOD[2], 2)
	Px.rect(sc, 12, 30, 44, 3, P.WOOD[2])
	Px.rect(sc, 12, 30, 44, 1, P.WOOD[3])
	_box(sc, 10, 44, 48, 4, P.PLANK[3], P.PLANK[2], P.PLANK[1])
	Px.rect(sc, 12, 62, 44, 3, P.WOOD[2])
	Px.rect(sc, 12, 62, 44, 1, P.WOOD[3])
	for p in [[15, 31], [51, 31], [15, 63], [51, 63], [33, 63]]:
		Px.rect(sc, p[0] - 1, p[1], 3, 2, P.ROPE[1])
	_stamp(obj, sc)
	# plank stack + a crate of nails
	for k in 3:
		var l := _lay(im)
		var x0 := 36 + (k % 2) * 3
		_box(l, x0, 82 - k * 3, 26, 3, P.PLANK[3], P.PLANK[2], P.PLANK[1])
		_stamp(obj, l)
	var cr := _lay(im)
	_crate_box(cr, 10, 74, 12, 11, 4, r)
	_stamp(obj, cr)
	# front stakes
	for p in [[6, 76], [63, 76]]:
		var l := _lay(im)
		_stake(l, p[0], p[1], 10)
		_stamp(obj, l)
	Px.paste(im, obj, 0, 0)
	_rope(im, 9, 35, 62, 35, 2.0)
	_rope(im, 8, 35, 7, 78, 1.0)
	_rope(im, 64, 35, 65, 78, 1.0)
	_rope(im, 8, 78, 64, 78, 3.0)
	return im

# --- Flame ----------------------------------------------------------------------------------------------

## 8-frame looping campfire flame, 16 x 24, base centre (8, 23). Noise scrolls up one period per loop.
static func _flame_frames(seed: int) -> Array:
	var frames: Array = []
	for f in 8:
		var im := Px.img(16, 24)
		for y in 24:
			var h := (22.5 - y) / 21.0          # 0 at the base, 1 at the tip
			if h < -0.05:
				continue
			var sway := sin(TAU * f / 8.0 + h * 3.2) * h * 1.6
			var cx := 8.0 + sway
			var bw := 6.2 * pow(clampf(1.0 - h, 0.0, 1.0), 0.75) + 0.4
			for x in 16:
				var d := absf(x + 0.5 - cx) / bw
				var n := Px.noise(x * 1.0, y + f * 4.0, seed + 77, 4.0, 32)
				var heat := (1.0 - d) * (1.25 - h * 0.9) + (n - 0.5) * (0.5 + h * 0.9) - h * 0.25
				var c := Color(0, 0, 0, 0)
				if heat > 0.95:
					c = P.FIRE[4]
				elif heat > 0.68:
					c = P.FIRE[3]
				elif heat > 0.4:
					c = P.FIRE[2]
				elif heat > 0.16:
					c = P.FIRE[1]
				if c.a > 0.0:
					im.set_pixel(x, y, c)
		_outline(im, P.FIRE[0])
		# rising embers (after the rim pass: no outline)
		var e1 := 13 - (f * 3) % 14
		Px.put(im, 11 + int(round(sin(f * 1.3))), e1, P.EMBER)
		var e2 := 13 - ((f + 4) * 3) % 14
		Px.put(im, 4 + int(round(cos(f * 1.1))), e2, P.FIRE[3])
		frames.append(im)
	return frames
