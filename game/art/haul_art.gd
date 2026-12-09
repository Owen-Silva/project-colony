extends RefCounted
## Hauling art (lane colony-haul-art): felled trees lying on the ground, ground piles of logs / stone /
## iron ore / coal, loads carried overhead, and the hand cart. House style (palette.gd): ONE INK outline
## per sprite, INK_SOFT seams between parts, light from the top-left, cel tones from palette ramps.
## Reuses the plants clump / outline / finish helpers, industry_fx lumps + ramps and the colonist's log.
## Naming contract (game/ground_items_layer.gd draws these; origins in each sprite's own pixels):
##   haul/trunk/<style>/<d>    style 0 broadleaf, 1 pine, 2 tall; d (Hauling.DIRS order, 0 E .. 7 NE) in
##                             {0, 1, 2, 6, 7}; the layer flips 1/0/7 for 3/4/5. Origin = ground point
##                             under the cut end. Trunk ~40 px, then the crown flattened on the ground.
##   haul/trunk_shadow/<d>     d = 0..7 (never flipped, light stays top-left); same origin as the trunk.
##   haul/logs/<n>             n = 1..15: 1 = one log side-on, >= 2 = logs end-on in a pyramid.
##   haul/stone|ore|coal/<l>   l = 0..4 = amount buckets 1, 2-3, 4-6, 7-10, 11-15 (1, 3, 5, 8, 11 lumps).
##                             Piles: origin = bottom centre on the ground line, plus "<name>.shadow".
##   haul/carry/logs/<amt>     amt 2..5: amt-1 logs stacked on the colonist/carry log (rope from 3).
##   haul/carry/<res>/<amt>    res stone|ore|coal|cut_stone|iron, amt 1..5: a tray covering the carried
##                             log, goods heaped on it. Carry origins = the carrier's foot point (the art
##                             floats above it; drawn for the carry pose's log at lb 0: y -31..-27).
##   haul/cart (+ .shadow)     wheelbarrow facing right; origin = the pusher's foot point.
##   haul/cart/<res>/<lvl>     res logs|stone|ore|coal|cut_stone|iron, lvl 0..2 = 1-5, 6-10, 11-15 units;
##                             same origin as the cart, drawn over it (sits inside the tray).
## Derived colours: none beyond plants.LEAF_SUN and industry_fx _coal()/_rust() (palette entries only).

const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")
const PL = preload("res://game/art/recipes/plants.gd")
const IFX = preload("res://game/art/recipes/industry_fx.gd")
const CH = preload("res://game/art/recipes/characters.gd")

const CLEAR := Color(0, 0, 0, 0)
const FORE := 0.7                 # N/S ground foreshortening (screen y per world y)
## Same order as Hauling.DIRS (sim/hauling.gd): 0 E, 1 SE, 2 S, 3 SW, 4 W, 5 NW, 6 N, 7 NE.
const DIRS := [Vector2i(1, 0), Vector2i(1, 1), Vector2i(0, 1), Vector2i(-1, 1), Vector2i(-1, 0),
	Vector2i(-1, -1), Vector2i(0, -1), Vector2i(1, -1)]
const DRAWN := [0, 1, 2, 6, 7]

# Felled tree per style: bark radius at the cut / at the crown, trunk length (world px).
const TRUNK := [[5.3, 3.9, 40.0], [4.8, 3.0, 40.0], [5.0, 3.5, 40.0]]
const CROWN_H := 0.6               # crown clump heights squashed: it lies flat on the ground
const CROWN_W := 1.12              # and spreads a little wider than the standing canopy
# Crown clumps per style: [along (from the crown start), across, height, radius] in world px; the
# crown is the standing canopy laid along the fall direction and squashed onto the ground.
const CROWN := [
	[[30.0, -5.0, 5.0, 5.0], [30.0, 6.0, 5.0, 5.0], [24.0, -11.0, 5.0, 6.0], [24.0, 11.0, 5.0, 6.0],
		[25.0, 0.0, 9.0, 7.0], [14.0, -13.0, 5.0, 6.0], [14.0, 13.0, 5.0, 6.0], [15.0, -5.0, 11.0, 7.0],
		[15.0, 6.0, 10.0, 7.0], [5.0, -9.0, 6.0, 6.0], [5.0, 9.0, 6.0, 6.0], [6.0, 0.0, 8.0, 7.0]],
	[[36.0, 0.0, 3.0, 3.0], [31.0, -2.0, 4.0, 4.0], [31.0, 3.0, 4.0, 4.0], [25.0, -5.0, 4.0, 5.0],
		[25.0, 5.0, 4.0, 5.0], [24.0, 0.0, 7.0, 5.0], [17.0, -8.0, 4.0, 5.0], [17.0, 8.0, 4.0, 5.0],
		[16.0, 0.0, 8.0, 6.0], [8.0, -10.0, 5.0, 6.0], [8.0, 10.0, 5.0, 6.0], [8.0, 0.0, 9.0, 6.0],
		[1.0, -6.0, 5.0, 5.0], [1.0, 6.0, 5.0, 5.0]],
	[[34.0, 0.0, 5.0, 5.0], [27.0, -5.0, 5.0, 6.0], [27.0, 5.0, 5.0, 6.0], [24.0, 0.0, 9.0, 6.0],
		[16.0, -7.0, 5.0, 6.0], [16.0, 7.0, 5.0, 6.0], [16.0, 0.0, 10.0, 7.0], [6.0, -6.0, 6.0, 6.0],
		[6.0, 6.0, 6.0, 6.0], [7.0, 0.0, 9.0, 6.0]],
]

# Lump sizes (radius) for rock piles / loads; heaps = [x, lift, size] drawn back (high) to front.
const LUMP_R := [5.0, 4.1, 3.4, 2.8]
const LUMP_VARIANTS := 3
const PILE := [
	[[0, 0, 0]],
	[[0, 6, 1], [-4, 0, 0], [5, 0, 1]],
	[[-3, 6, 1], [4, 6, 2], [-7, 0, 0], [1, 0, 0], [8, 0, 1]],
	[[-1, 11, 2], [-6, 6, 1], [1, 6, 1], [7, 5, 2], [-10, 0, 1], [-3, 0, 0], [5, 0, 0], [11, 0, 1]],
	[[0, 14, 2], [-4, 10, 2], [4, 10, 2], [-9, 5, 1], [-3, 6, 1], [3, 6, 1], [9, 5, 1],
		[-11, 0, 1], [-4, 0, 0], [4, 0, 0], [11, 0, 1]],
]
const TRAY_HEAP := [
	[[0, 0, 1]],
	[[-4, 0, 1], [4, 0, 2]],
	[[0, 3, 2], [-5, 0, 1], [5, 0, 2]],
	[[-3, 3, 2], [4, 3, 2], [-7, 0, 2], [0, 0, 1], [7, 0, 2]],
	[[0, 5, 3], [-4, 3, 2], [4, 3, 2], [-7, 0, 1], [0, 0, 1], [7, 0, 1]],
]
const CART_HEAP := [
	[[-1, 4, 2], [-5, 0, 1], [2, 0, 1], [8, 0, 2]],
	[[-2, 8, 2], [4, 7, 2], [-6, 4, 1], [1, 4, 1], [7, 4, 2], [-7, 0, 1], [0, 0, 1], [7, 0, 1]],
	[[1, 12, 2], [-4, 10, 2], [5, 9, 2], [-6, 6, 1], [0, 7, 1], [7, 6, 1], [-8, 2, 1], [-1, 3, 0],
		[7, 2, 1], [-4, 0, 1], [4, 0, 1]],
]
# Squared goods (cut stone blocks, iron ingots): [x, lift] per piece, bottom row first is drawn LAST.
const TRAY_STACK := [
	[[0, 0]],
	[[-4, 0], [4, 0]],
	[[0, 5], [-4, 0], [4, 0]],
	[[-4, 5], [-8, 0], [0, 0], [8, 0]],
	[[-4, 5], [4, 5], [-8, 0], [0, 0], [8, 0]],
]
const CART_STACK := [
	[[-7, 0], [0, 0], [7, 0]],
	[[-3, 5], [4, 5], [-7, 0], [0, 0], [7, 0]],
	[[0, 10], [-3, 5], [4, 5], [-7, 0], [0, 0], [7, 0]],
]

static func build(s, seed: int) -> void:
	_felled_trees(s, seed)
	var lumps := {}
	for res in ["stone", "ore", "coal"]:
		lumps[res] = _lumps(res, seed)
	_log_piles(s, seed)
	_rock_piles(s, lumps)
	_carry(s, lumps)
	_cart(s, lumps)

# --- Shared helpers --------------------------------------------------------------------------------

## icons/industry _layer at an offset: paste src's opaque pixels over dst at (ox, oy) with INK_SOFT
## seams where src's silhouette meets art already on dst. Native image ops instead of a GDScript pixel
## loop (about 3x cheaper; the hauling sprites paste hundreds of layers): on a work box = src's used
## rect + 1 px, `ring` = dst's pixels with INK_SOFT stamped at the 4 one-pixel offsets of src's
## silhouette, written back only where dst was already opaque, then src's art on top. Same pixels as
## the byte loop it replaced (alpha > 127 tests) while every alpha is 0 or > 127, true for all the
## art pasted here (base vs lane sprite hashes equal, tools/haul_art_bench.gd).
static func _layer_at(dst: Image, src: Image, ox: int, oy: int) -> void:
	var u := src.get_used_rect()
	if u.size.x <= 0:
		return
	var sz := u.size + Vector2i(2, 2)
	var r := Rect2i(Vector2i.ZERO, sz)
	var at := u.position - Vector2i.ONE + Vector2i(ox, oy)
	var sp := Px.img(sz.x, sz.y)
	sp.blit_rect(src, u, Vector2i.ONE)
	var under := Px.img(sz.x, sz.y)
	under.blit_rect(dst, Rect2i(at, sz), Vector2i.ZERO)
	var ring := under.duplicate() as Image
	var k := P.INK_SOFT                           # exact r8/g8/b8 bytes, as the byte loop wrote them
	var ink := Image.create_from_data(1, 1, false, Image.FORMAT_RGBA8, PackedByteArray([k.r8, k.g8, k.b8, 255]))
	ink.resize(sz.x, sz.y, Image.INTERPOLATE_NEAREST)
	for off: Vector2i in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
		ring.blit_rect_mask(ink, sp, r, off)
	dst.blit_rect_mask(ring, under, r, at)
	dst.blit_rect_mask(sp, sp, r, at)

## plants._outline's INK outline (clear pixels 4-touching opaque art turn INK) done with native image
## ops instead of a GDScript pixel loop: an INK silhouette stamped at the 4 one-pixel offsets, the art
## back on top. Same pixels while every alpha is 0 or 255 (true for these sprites: hash-checked
## against plants._outline when written); about 15x cheaper on the 140x150 felled-tree canvases.
static func _outlined(im: Image) -> Image:
	var w := im.get_width()
	var h := im.get_height()
	var r := Rect2i(0, 0, w, h)
	var ink := Px.img(w, h)
	ink.fill(P.INK)
	var out := Px.img(w, h)
	for off: Vector2i in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
		out.blit_rect_mask(ink, im, r, off)
	out.blit_rect_mask(im, im, r, Vector2i.ZERO)
	return out

## Crop to the art (+1 px for the outline), keep the foot column inside the image (art_set needs
## origin.x >= 0), INK outline once. `clip_y` (foot-relative, > -999) clears rows at or below it after
## the outline (cart cargo sits inside the tray: no ink line along its bottom). `bound` (size > 0) = a
## box known to hold all the art: the used rect is then scanned there only (get_used_rect walks every
## pixel; the 140x150 felled canvases are mostly empty).
static func _finish(c: Image, foot: Vector2i, clip_y: int = 999, bound: Rect2i = Rect2i()) -> Dictionary:
	var u: Rect2i
	if bound.size.x > 0:
		var b := bound.intersection(Rect2i(Vector2i.ZERO, c.get_size()))
		u = c.get_region(b).get_used_rect()
		if u.size.x > 0:
			u.position += b.position
		else:
			u = Rect2i()
	else:
		u = c.get_used_rect()
	if foot.x < u.position.x:
		u = Rect2i(foot.x, u.position.y, u.end.x - foot.x, u.size.y)
	elif foot.x >= u.end.x:
		u.size.x = foot.x - u.position.x + 1
	var im := Px.img(u.size.x + 2, u.size.y + 2)
	im.blit_rect(c, u, Vector2i(1, 1))
	im = _outlined(im)
	var o := foot - u.position + Vector2i(1, 1)
	if clip_y < 999:
		var y0 := o.y + clip_y
		if y0 < im.get_height():
			im.fill_rect(Rect2i(0, maxi(y0, 0), im.get_width(), im.get_height() - maxi(y0, 0)), CLEAR)
	return {"img": im, "origin": o}

## Soft ground shadow (Px.ground_shadow look) centred (dx, dy) from the foot point; the image always
## contains the foot point so the origin stays valid.
static func _shadow(rx: float, ry: float, dx: float, dy: float) -> Dictionary:
	var w := ceili(rx * 2.0) + 4
	var h := ceili(ry * 2.0) + 4
	var cx := w / 2.0
	var cy := h / 2.0
	var ox := roundi(cx - dx)
	var oy := roundi(cy - dy)
	var padl := maxi(-ox, 0)
	var padt := maxi(-oy, 0)
	var im := Px.img(maxi(w + padl, ox + padl + 1), maxi(h + padt, oy + padt + 1))
	_ground_shadow(im, cx + padl, cy + padt, rx, ry)
	return {"img": im, "origin": Vector2i(ox + padl, oy + padt)}

## Px.ground_shadow on a CLEAR image, span by span: Px.ellipse's rows and spans, but each span is one
## native blit of a row already holding the pixel Px.put's per-pixel blend would leave there (outer
## tone on clear; inner tone over the outer, or over clear outside it). The 3 colours come from the
## same Px.put calls on a 1x1 image, so the bytes are the per-pixel path's own.
static func _ground_shadow(im: Image, cx: float, cy: float, rx: float, ry: float) -> void:
	var s := P.SHADOW
	var c1 := Color(s.r, s.g, s.b, s.a * 0.55)
	var c2 := Color(s.r, s.g, s.b, s.a * 0.6)
	var w := im.get_width()
	var tone := func(cols: Array) -> Image:
		var t := Px.img(1, 1)
		for c: Color in cols:
			Px.put(t, 0, 0, c)
		t.resize(w, 1, Image.INTERPOLATE_NEAREST)
		return t
	var row1: Image = tone.call([c1])
	var row12: Image = tone.call([c1, c2])
	var row2: Image = tone.call([c2])
	var outer := {}                                   # y -> [x0, x1) of the outer ellipse's span
	for pass_i in 2:
		var erx := rx if pass_i == 0 else rx * 0.72
		var ery := ry if pass_i == 0 else ry * 0.7
		if erx <= 0.0 or ery <= 0.0:
			continue
		for y in range(floori(cy - ery), ceili(cy + ery) + 1):
			var dy := (y + 0.5 - cy) / ery
			if absf(dy) > 1.0:
				continue
			var hw := erx * sqrt(1.0 - dy * dy)
			var x0 := roundi(cx - hw)
			var x1 := roundi(cx + hw)
			if x1 <= x0 or y < 0 or y >= im.get_height():
				continue
			x0 = maxi(x0, 0)
			x1 = mini(x1, w)
			if x1 <= x0:
				continue
			if pass_i == 0:
				im.blit_rect(row1, Rect2i(0, 0, x1 - x0, 1), Vector2i(x0, y))
				outer[y] = Vector2i(x0, x1)
				continue
			var o: Vector2i = outer.get(y, Vector2i(0, 0))
			im.blit_rect(row2, Rect2i(0, 0, x1 - x0, 1), Vector2i(x0, y))     # over clear ...
			var a := maxi(x0, o.x)
			var b := mini(x1, o.y)
			if b > a:
				im.blit_rect(row12, Rect2i(0, 0, b - a, 1), Vector2i(a, y))   # ... or over the outer tone

## Screen vector for a world ground vector (N/S foreshortened).
static func _proj(v: Vector2) -> Vector2:
	return Vector2(v.x, v.y * FORE)

## Lying bark cylinder: from centre `c0` (cut end) along screen unit `ah` for `len_s` screen px,
## radius r0 -> r1; the centre line drops as it thins (the log rests on the ground). Light top-left,
## grooves along the grain broken into plates. `dropy` = screen drop per radius lost (0 = none).
static func _cylinder(c: Image, c0: Vector2, ah: Vector2, len_s: float, r0: float, r1: float, ramp: Array,
		sd: int, dropy: float = 1.0) -> void:
	var ph := Vector2(-ah.y, ah.x)
	var l := Px.LIGHT.normalized()
	var p1 := c0 + ah * len_s
	var lo := Vector2(minf(c0.x, p1.x), minf(c0.y, p1.y)) - Vector2.ONE * (r0 + 2.0)
	var hi := Vector2(maxf(c0.x, p1.x), maxf(c0.y, p1.y)) + Vector2.ONE * (r0 + 2.0)
	var w := c.get_width()
	var h := c.get_height()
	var n_tones := float(ramp.size())
	var lut := PackedInt32Array()            # tone per u step of 1/32 across the log (normal . light)
	for k in 65:
		var uu := -1.0 + k / 32.0
		var nn := Vector3(uu * ph.x, uu * ph.y, sqrt(maxf(0.0, 1.0 - uu * uu)) + 0.35).normalized()
		lut.append(int(clampf((nn.dot(l) + 0.15) / 1.15, 0.0, 0.999) * n_tones + 0.35))
	# per row, only the columns that can pass the t and |s| tests below (each a band along / across the
	# log; bands widened 1.5 px so float rounding never drops a pixel): diagonal logs skip ~half the box
	var sr := maxf(r0, r1) + absf(r0 - r1) * absf(dropy)
	var xa := maxi(floori(lo.x), 0)
	var xb := mini(ceili(hi.x), w)
	for y in range(maxi(floori(lo.y), 0), mini(ceili(hi.y), h)):
		var qy := y + 0.5 - c0.y
		var x0 := xa
		var x1 := xb
		if absf(ah.x) > 0.001:
			var e0 := (0.0 - qy * ah.y) / ah.x
			var e1 := (len_s - qy * ah.y) / ah.x
			x0 = maxi(x0, floori(minf(e0, e1) + c0.x - 2.0))
			x1 = mini(x1, ceili(maxf(e0, e1) + c0.x + 1.5))
		if absf(ph.x) > 0.001:
			var f0 := (-sr - qy * ph.y) / ph.x
			var f1 := (sr - qy * ph.y) / ph.x
			x0 = maxi(x0, floori(minf(f0, f1) + c0.x - 2.0))
			x1 = mini(x1, ceili(maxf(f0, f1) + c0.x + 1.5))
		for x in range(x0, x1):
			var q := Vector2(x + 0.5, y + 0.5) - c0
			var t := q.dot(ah)
			if t < 0.0 or t > len_s:
				continue
			var rr := lerpf(r0, r1, t / len_s)
			var s := (q - ah * t - Vector2(0.0, (r0 - rr) * dropy)).dot(ph)
			var u := s / rr
			if absf(u) > 1.0:
				continue
			var i := lut[roundi((u + 1.0) * 32.0)]
			var g := absf(u - 0.12) < 0.17 or absf(u + 0.55) < 0.12
			if g and Px.rand01(roundi(u * 4.0), int(t / 3.0), sd) < 0.72:
				i -= 1
			c.set_pixel(x, y, ramp[clampi(i, 0, ramp.size() - 1)])

## Cut face of a log/trunk: an ellipse round `fc`, semi-axes `e` along the trunk (screen unit ah) and
## r across it. Bark lip (lit top-left), pale PLANK wood, a growth ring when big enough, the pith.
static func _end_face(c: Image, fc: Vector2, ah: Vector2, e: float, r: float) -> void:
	var ph := Vector2(-ah.y, ah.x)
	var b := ceili(maxf(e, r)) + 1
	var lip := 1.0 - 1.05 / r
	for y in range(maxi(floori(fc.y) - b, 0), mini(ceili(fc.y) + b + 1, c.get_height())):
		for x in range(maxi(floori(fc.x) - b, 0), mini(ceili(fc.x) + b + 1, c.get_width())):
			var q := Vector2(x + 0.5, y + 0.5) - fc
			var a := q.dot(ah) / e
			var bb := q.dot(ph) / r
			var r2 := a * a + bb * bb
			if r2 > 1.0:
				continue
			var rr := sqrt(r2)
			var lit := q.x + q.y < 0.0
			var col: Color
			if rr > lip:
				col = P.BARK[3] if lit else P.BARK[1]
			elif r >= 4.0 and e >= 3.0 and rr > 0.42 and rr < 0.42 + 1.0 / r:
				col = P.PLANK[2]
			elif rr < 0.5 / maxf(minf(e, r), 1.0):
				col = P.WOOD[2] if r >= 4.0 else P.PLANK[1]
			else:
				col = P.PLANK[3] if q.x + q.y < r * 0.5 else P.PLANK[2]
			c.set_pixel(x, y, col)

# --- Felled trees ----------------------------------------------------------------------------------

## World fall direction for d. N leans ~18 degrees east: a trunk straight up the screen from its stump
## reads as a standing tree, the lean makes it read as lying (shadow d = 6 follows the same line).
static func _fall_dir(d: int) -> Vector2:
	if d == 6:
		return Vector2(0.33, -1.0).normalized()
	return Vector2(DIRS[d]).normalized()

static func _felled_trees(s, seed: int) -> void:
	var cache := {}
	for style in 3:
		for d: int in DRAWN:
			var t := _felled(style, d, seed * 37 + style * 11 + d, cache)
			s.add("haul/trunk/%d/%d" % [style, d], t["img"], t["origin"])
	for d in 8:
		var sh := _trunk_shadow(d)
		s.add("haul/trunk_shadow/%d" % d, sh["img"], sh["origin"])

static func _felled(style: int, d: int, sd: int, cache: Dictionary) -> Dictionary:
	var c := Px.img(140, 150)
	var g := Vector2(36.0, 82.0)                 # ground point under the cut end
	var dw := _fall_dir(d)
	var ax := _proj(dw)                          # screen px per world px along the fall
	var pv := _proj(Vector2(-dw.y, dw.x))        # screen px per world px across it
	var ah := ax.normalized()
	var r0: float = TRUNK[style][0]
	var r1: float = TRUNK[style][1]
	var ln: float = TRUNK[style][2]
	var c0 := g + Vector2(0.0, -r0)              # centre of the cut end
	var len_s := (ln + 6.0) * ax.length()        # bark runs a little into the crown
	if d == 2:
		# falling toward the viewer: the cut faces away, only a lit rim of it shows above the bark
		_end_face(c, c0 - ah * 0.2, ah, 1.6, r0 + 0.3)
	_cylinder(c, c0, ah, len_s, r0, r1, P.BARK, sd)
	# broken branch stubs (one each side), pale wood at the break
	var ph := Vector2(-ah.y, ah.x)
	for k in 2:
		var t := len_s * (0.42 if k == 0 else 0.7)
		var side := -1.0 if k == 0 else 1.0
		var rr := lerpf(r0, r1, t / len_s)
		var base := c0 + ah * t + Vector2(0.0, r0 - rr) + ph * side * (rr - 1.0)
		var dirv := (ph * side + ah * 0.6).normalized()
		var tip := base + dirv * 4.0
		Px.line(c, roundi(base.x), roundi(base.y), roundi(tip.x), roundi(tip.y), P.BARK[2], 2)
		Px.put(c, roundi(tip.x), roundi(tip.y), P.PLANK[2])
	if d != 2:
		var e := 2.4 + maxf(0.0, -ah.y) * (r0 * 0.95 - 2.4)
		_end_face(c, c0, ah, e, r0 + 0.4 + maxf(0.0, -ah.y) * 0.4)
	var crown := _crown(c, style, g + ax * ln, ax, pv, sd, cache, CROWN_H * (0.6 if ah.y < -0.8 else 1.0))
	# all the art: the bark's box (r0 + 2 round its axis) grown 8 px for the stubs and the cut face, + the crown
	var p1 := c0 + ah * len_s
	var lo := Vector2i(floori(minf(c0.x, p1.x) - r0), floori(minf(c0.y, p1.y) - r0))
	var hi := Vector2i(ceili(maxf(c0.x, p1.x) + r0), ceili(maxf(c0.y, p1.y) + r0))
	var bound := Rect2i(lo, hi - lo).grow(10).merge(crown)
	return _finish(c, Vector2i(int(g.x), int(g.y)), 999, bound)

## The fallen crown: canopy clumps laid along the fall, sorted back to front. Lit tops on the high
## clumps, the low front ones a tone darker where they press on the ground. Clump images are cached
## per style / radius / tone level (every direction reuses them).
static func _crown(c: Image, style: int, cs: Vector2, ax: Vector2, pv: Vector2, sd: int, cache: Dictionary,
		hk: float) -> Rect2i:
	var items: Array = []
	var ymin := INF
	var ymax := -INF
	for e in CROWN[style]:
		var gp: Vector2 = cs + ax * float(e[0]) + pv * float(e[1]) * CROWN_W
		var sy: float = gp.y - float(e[2]) * hk
		ymin = minf(ymin, sy)
		ymax = maxf(ymax, sy)
		items.append([gp.y, float(e[2]), gp.x, float(e[3]), sy])
	items.sort_custom(func(a, b): return a[0] < b[0] or (a[0] == b[0] and a[1] < b[1]))
	var placed: Array = []
	var box := Rect2i()
	for it in items:
		var hgt: float = it[1]
		var v: float = (float(it[4]) - ymin) / maxf(ymax - ymin, 1.0)
		var lvl := 2 if hgt >= 8.0 else (1 if v < 0.55 else 0)
		var r := roundi(float(it[3]))
		var key := "%d/%d/%d" % [style, r, lvl]
		if not cache.has(key):
			cache[key] = _clump_img(style, float(r), lvl)
		var im: Image = cache[key]
		var at := Vector2i(roundi(float(it[2]) - im.get_width() / 2.0), roundi(float(it[4]) - im.get_height() / 2.0))
		var rc := Rect2i(at, im.get_size())
		box = rc if placed.is_empty() else box.merge(rc)
		placed.append([im, at])
	# clumps are opaque or clear (alpha 0 / 255): a masked blit = Px.paste's blend, about 2x cheaper
	var layer := Px.img(box.size.x, box.size.y)
	for pl in placed:
		var at: Vector2i = pl[1]
		var im: Image = pl[0]
		layer.blit_rect_mask(im, im, Rect2i(Vector2i.ZERO, im.get_size()), at - box.position)
	_underside(layer, P.LEAF if style == 0 else (P.PINE if style == 1 else PL.LEAF_SUN))
	c.blit_rect_mask(layer, layer, Rect2i(Vector2i.ZERO, layer.get_size()), box.position)
	return box

## Darkest tones along the bottom of each column: the crown pressed onto the ground.
static func _underside(im: Image, ramp: Array) -> void:
	var w := im.get_width()
	var h := im.get_height()
	var d := im.get_data()
	var c0: Color = ramp[0]
	var c1: Color = ramp[1]
	for x in w:
		var y := h - 1
		while y >= 0 and d[(y * w + x) * 4 + 3] < 128:
			y -= 1
		if y < 0:
			continue
		var i := (y * w + x) * 4
		d[i] = c0.r8; d[i + 1] = c0.g8; d[i + 2] = c0.b8
		if y > 0 and d[i - w * 4 + 3] > 127:
			d[i - w * 4] = c1.r8; d[i - w * 4 + 1] = c1.g8; d[i - w * 4 + 2] = c1.b8
	im.set_data(w, h, false, Image.FORMAT_RGBA8, d)

## One crown clump as plants._canopy draws it: a ramp[1] rim (the seam over clumps behind), the shaded
## clump, and on lit clumps 1-2 small sunlit leaf clusters on its top-left.
static func _clump_img(style: int, r: float, lvl: int) -> Image:
	var ramp: Array = P.LEAF if style == 0 else (P.PINE if style == 1 else PL.LEAF_SUN)
	var hi: Array = PL.LEAF_HI if style == 0 else ([P.PINE[2], P.PINE[3], P.PINE[4], P.PINE[4]] if style == 1 else
		[PL.LEAF_SUN[2], PL.LEAF_SUN[3], PL.LEAF_SUN[4], P.GRASS[4]])
	var lobe := 2.8 if style == 1 else 5.0
	var bias: float = ([-1.6, -0.7, 0.2] if style == 1 else [-1.1, 0.0, 0.9])[lvl]
	var sd := Px.hash3(style, roundi(r), lvl + 77)
	var sz := ceili(r * 2.0) + 6
	var im := Px.img(sz, sz)
	var m := sz / 2.0
	PL._clump(im, m, m, r + 1.0, r * 0.92 + 1.0, ramp, 0.0, sd, ramp[1], false, lobe)
	PL._clump(im, m, m, r, r * 0.92, ramp, bias, sd, CLEAR, false, lobe)
	if lvl == 2:
		for j in 1 + Px.hash3(sd, 1, 5) % 2:
			var a := -2.5 + Px.rand01(sd, 1, j) * 1.3
			var dd := r * (0.32 + 0.22 * Px.rand01(sd, j, 1))
			var mx := m + cos(a) * dd
			var my := m + sin(a) * dd
			var mr := 2.4 + Px.rand01(1, j, sd) * 1.2
			PL._clump(im, mx + 1.0, my + 1.0, mr, mr * 0.85, ramp, 0.0, sd, ramp[2], true, 4.0)
			PL._clump(im, mx, my, mr, mr * 0.85, hi, 0.4, sd + j + 9, CLEAR, false, 4.0, 0.0)
	return im

## Ground shadow of a felled tree (any of the 8 directions; never flipped): a band under the trunk
## and a wide patch under the crown, nudged bottom-right, two nested SHADOW tones (span fills: the
## translucent colours are set, never blended, so overlapping shapes stay one tone).
static func _trunk_shadow(d: int) -> Dictionary:
	var c := Px.img(180, 170)
	var g := Vector2(90.0, 85.0)
	var dw := _fall_dir(d)
	var ax := _proj(dw)
	var pv := _proj(Vector2(-dw.y, dw.x))
	var nudge := Vector2(2.0, 1.5)
	var s0 := g + nudge
	var cc := g + ax * 56.0 + nudge
	var bw := 4.0 * pv.length() + 1.0             # trunk band half-width
	var nrm := (cc - s0).orthogonal().normalized()
	var sh := P.SHADOW
	var c_out := Color(sh.r, sh.g, sh.b, sh.a * 0.55)
	var c_in := c_out.blend(Color(sh.r, sh.g, sh.b, sh.a * 0.6))
	var u := Rect2i()                              # = c.get_used_rect(): every span set is translucent, never clear
	for k in 2:
		var f := 1.0 if k == 0 else 0.7
		var col := c_out if k == 0 else c_in
		var n := nrm * bw * f
		u = _box(u, _span_poly(c, PackedVector2Array([s0 + n, cc + n, cc - n, s0 - n]), col))
		u = _box(u, _span_ellipse(c, s0, Vector2(bw * f, 0.0), Vector2(0.0, bw * f), col))
		u = _box(u, _span_ellipse(c, cc, ax * 17.0 * f, pv * 14.0 * f, col))
	var gi := Vector2i(int(g.x), int(g.y))
	u = u.merge(Rect2i(gi, Vector2i.ONE))
	return {"img": c.get_region(u), "origin": gi - u.position}

## Bounding box of two rects where a size-0 rect means "none yet" (get_used_rect's empty value).
static func _box(a: Rect2i, b: Rect2i) -> Rect2i:
	if b.size.x <= 0:
		return a
	return b if a.size.x <= 0 else a.merge(b)

## Px.poly's scanline, but each span is SET with fill_rect (translucent colours stay exact). Returns
## the box of the spans set (size 0 = none).
static func _span_poly(im: Image, pts: PackedVector2Array, col: Color) -> Rect2i:
	var ymin := INF
	var ymax := -INF
	for p in pts:
		ymin = minf(ymin, p.y)
		ymax = maxf(ymax, p.y)
	var w := im.get_width()
	var box := Rect2i()
	for y in range(maxi(floori(ymin), 0), mini(ceili(ymax) + 1, im.get_height())):
		var sy := y + 0.5
		var x0 := INF
		var x1 := -INF
		for i in pts.size():
			var a := pts[i]
			var b := pts[(i + 1) % pts.size()]
			if (a.y <= sy and b.y > sy) or (b.y <= sy and a.y > sy):
				var xx := a.x + (sy - a.y) / (b.y - a.y) * (b.x - a.x)
				x0 = minf(x0, xx)
				x1 = maxf(x1, xx)
		if x1 > x0:
			var l := clampi(roundi(x0), 0, w)
			var r := clampi(roundi(x1), 0, w)
			if r > l:
				im.fill_rect(Rect2i(l, y, r - l, 1), col)
				box = _box(box, Rect2i(l, y, r - l, 1))
	return box

## Filled ellipse spanned by semi-axis vectors a, b round c (pixels whose centre has
## (q.a/|a|^2)^2 + (q.b/|b|^2)^2 <= 1), spans SET with fill_rect. Returns the box of the spans set.
static func _span_ellipse(im: Image, c: Vector2, a: Vector2, b: Vector2, col: Color) -> Rect2i:
	var ka := a / maxf(a.length_squared(), 0.0001)
	var kb := b / maxf(b.length_squared(), 0.0001)
	var a2 := ka.x * ka.x + kb.x * kb.x
	var box := Rect2i()
	if a2 <= 0.0:
		return box
	var ext := absf(a.y) + absf(b.y) + 1.0
	var w := im.get_width()
	for y in range(maxi(floori(c.y - ext), 0), mini(ceili(c.y + ext) + 1, im.get_height())):
		var dy := y + 0.5 - c.y
		var b1 := 2.0 * dy * (ka.x * ka.y + kb.x * kb.y)
		var c1 := dy * dy * (ka.y * ka.y + kb.y * kb.y) - 1.0
		var disc := b1 * b1 - 4.0 * a2 * c1
		if disc < 0.0:
			continue
		var sq := sqrt(disc)
		var l := clampi(ceili(c.x + (-b1 - sq) / (2.0 * a2) - 0.5), 0, w)
		var r := clampi(floori(c.x + (-b1 + sq) / (2.0 * a2) - 0.5) + 1, 0, w)
		if r > l:
			im.fill_rect(Rect2i(l, y, r - l, 1), col)
			box = _box(box, Rect2i(l, y, r - l, 1))
	return box

# --- Log piles -------------------------------------------------------------------------------------

static func _log_piles(s, seed: int) -> void:
	var shadows := {}
	var ends: Array[Image] = []
	for v in 3:
		ends.append(_end_log(seed + 950 + v))
	for n in range(1, 16):
		var t := _log_pile(n, seed + 900 + n, ends)
		var nm := "haul/logs/%d" % n
		s.add(nm, t["img"], t["origin"])
		var wd: int = t["img"].get_width()
		if not shadows.has(wd):
			shadows[wd] = _shadow(wd / 2.0 + 1.0, 2.5 + wd / 14.0, 2.0, 0.0)
		s.add(nm + ".shadow", shadows[wd]["img"], shadows[wd]["origin"])

## n = 1: one log side-on. n >= 2: logs end-on in a pyramid (rows w, w-1, .. filled bottom-up), each
## log's bark body receding up/back behind its cut face.
## One log seen end-on (9x13): bark body receding up/back, cut face (centre (4.5, 9.5)) in front.
static func _end_log(sd: int) -> Image:
	var im := Px.img(9, 13)
	_cylinder(im, Vector2(4.5, 9.5), Vector2.UP, 6.5, 3.5, 3.2, P.BARK, sd, 0.0)
	_end_face(im, Vector2(4.5, 9.5), Vector2(0.0, 1.0), 3.5, 3.5)
	return im

static func _log_pile(n: int, sd: int, ends: Array[Image]) -> Dictionary:
	var c := Px.img(56, 56)
	var foot := Vector2i(28, 48)
	if n == 1:
		var c0 := Vector2(foot.x - 11.0, foot.y - 2.7)
		_cylinder(c, c0, Vector2.RIGHT, 20.0, 3.7, 3.5, P.BARK, sd, 1.0)
		_end_face(c, c0 + Vector2(20.0, 0.1), Vector2.RIGHT, 2.3, 3.8)
		return _finish(c, foot)
	var w := 1
	while w * (w + 1) / 2 < n:
		w += 1
	var rows: Array[int] = []
	var left := n
	var k := w
	while left > 0:
		rows.append(mini(k, left))
		left -= k
		k -= 1
	var pitch := 7.0
	var vp := 5.0
	var rad := 3.5
	var logs: Array = []          # [centre x, centre y]
	var prev: Array[float] = []
	for r in rows.size():
		var cnt := rows[r]
		var xs: Array[float] = []
		if r == 0:
			for i in cnt:
				xs.append(foot.x + 0.5 + (i - (cnt - 1) / 2.0) * pitch)
		else:
			# sit in the grooves of the row below, as central as the count allows
			var grooves := prev.size() - 1
			var st := (grooves - cnt) / 2
			for i in cnt:
				xs.append((prev[st + i] + prev[st + i + 1]) / 2.0)
		for x in xs:
			logs.append([x, foot.y + 1.0 - rad - r * vp])
		prev = xs
	# bottom row first: each upper log covers the bodies behind it and the tops of the faces below
	for i in logs.size():
		var lg: Array = logs[i]
		var e := ends[Px.hash3(sd, i, 3) % ends.size()]          # opaque / clear: masked blit = Px.paste
		c.blit_rect_mask(e, e, Rect2i(Vector2i.ZERO, e.get_size()), Vector2i(roundi(float(lg[0]) - 4.5), roundi(float(lg[1]) - 9.5)))
	return _finish(c, foot)

# --- Rock piles ------------------------------------------------------------------------------------

## Faceted lumps per resource (industry_fx _chunk look), LUMP_VARIANTS per size, each on its own
## small canvas; piles and loads paste them.
static func _lumps(res: String, seed: int) -> Array:
	var out: Array = []
	for si in LUMP_R.size():
		var r: float = LUMP_R[si]
		var row: Array = []
		for v in LUMP_VARIANTS:
			var rg := Px.rng(seed + 1300 + si * 7 + ["stone", "ore", "coal"].find(res) * 101, v)
			var sz := ceili(r * 2.0) + 4
			var m := sz / 2.0
			var im: Image
			match res:
				"stone":
					im = IFX._chunk(sz, sz, m, m, r, P.STONE, 1, 3, rg, P.STONE[4], 2 if r > 3.5 else 1, 6, 0.8)
				"ore":
					im = IFX._chunk(sz, sz, m, m, r, IFX._rust(), 0, 3, rg, P.METAL[4], 2 if r > 3.5 else 1, 6, 0.8)
					for f in 1 + int(r / 2.0):
						var fx := int(m + (Px.rand01(seed, si * 9 + v, f) - 0.5) * r * 1.2)
						var fy := int(m + (Px.rand01(seed, si * 9 + v, f + 20) - 0.5) * r * 0.9)
						Px.tint(im, fx, fy, P.LEAF_AUTUMN[3])
				_:
					im = IFX._chunk(sz, sz, m, m, r, IFX._coal(), 1, 4, rg, P.ICE[2], 2 if r > 3.5 else 1, 6, 0.8)
			row.append(im)
		out.append(row)
	return out

## Paste a heap of lumps: entries [x, lift, size] (x from cx, lift above the floor gy), highest first.
static func _heap(c: Image, lumps: Array, heap: Array, cx: float, gy: float, salt: int) -> void:
	var order := heap.duplicate()
	order.sort_custom(func(a, b): return a[1] > b[1])
	for i in order.size():
		var e: Array = order[i]
		var si: int = e[2]
		var im: Image = lumps[si][Px.hash3(salt, i, si) % LUMP_VARIANTS]
		var r: float = LUMP_R[si]
		var m := im.get_width() / 2.0
		var px := cx + float(e[0]) - m
		var py := gy - float(e[1]) - r * 0.8 - m
		_layer_at(c, im, roundi(px), roundi(py))

static func _rock_piles(s, lumps: Dictionary) -> void:
	var shadows := {}
	for res in ["stone", "ore", "coal"]:
		for l in PILE.size():
			var c := Px.img(48, 40)
			var foot := Vector2i(24, 34)
			_heap(c, lumps[res], PILE[l], foot.x + 0.5, foot.y + 1.0, l * 13 + res.length())
			var t := _finish(c, foot)
			var nm := "haul/%s/%d" % [res, l]
			s.add(nm, t["img"], t["origin"])
			if not shadows.has(l):
				var wd: int = t["img"].get_width()
				shadows[l] = _shadow(wd / 2.0 + 1.0, 2.0 + l * 0.6, 2.0, 0.0)
			s.add(nm + ".shadow", shadows[l]["img"], shadows[l]["origin"])

# --- Carried loads ---------------------------------------------------------------------------------

## Squared goods: a cut stone block (icons._block look) or a steel ingot (industry_fx._ingot look at
## 7x5: narrow lit top face, dark steel front, darker right end, one white glint).
static func _piece(kind: String) -> Image:
	if kind == "iron":
		var g := Px.img(7, 5)
		Px.rect(g, 0, 1, 7, 4, P.METAL[1])
		Px.rect(g, 1, 0, 5, 1, P.METAL[3])
		Px.put(g, 1, 0, P.METAL[4])
		Px.rect(g, 0, 1, 6, 1, P.METAL[2])
		Px.rect(g, 6, 1, 1, 4, P.METAL[0])
		Px.rect(g, 0, 4, 7, 1, P.METAL[0])
		Px.put(g, 2, 2, P.WHITE)
		Px.put(g, 3, 2, P.METAL[3])
		return g
	var im := Px.img(7, 6)
	Px.rect(im, 0, 0, 7, 2, P.STONE[4])
	Px.rect(im, 0, 2, 7, 4, P.STONE[2])
	Px.rect(im, 0, 2, 1, 4, P.STONE[3])
	Px.rect(im, 5, 2, 2, 4, P.STONE[1])
	Px.rect(im, 5, 0, 2, 2, P.STONE[3])
	Px.rect(im, 2, 4, 2, 1, P.STONE[1])
	return im

## Stack squared pieces: entries [x, lift] from (cx, floor gy), drawn top rows first.
static func _stack(c: Image, piece: Image, layout: Array, cx: float, gy: float) -> void:
	var order := layout.duplicate()
	order.sort_custom(func(a, b): return a[1] > b[1])
	var u := piece.get_used_rect()
	for e in order:
		var px := roundi(cx + float(e[0]) - u.size.x / 2.0) - u.position.x
		var py := roundi(gy - float(e[1]) - u.size.y) - u.position.y
		_layer_at(c, piece, px, py)

static func _carry(s, lumps: Dictionary) -> void:
	var foot := Vector2i(24, 56)
	# logs: extra logs (characters._log look) stacked on the carried one, roped together from 3
	var stack := [[-1, -36, false], [3, -39, true], [1, -42, false], [-2, -45, true]]
	for amt in range(2, 6):
		var c := Px.img(48, 60)
		var picks: Array = stack.slice(0, amt - 1)
		# back logs (peeking above, staggered) first, then the front ones; a seam where they meet
		for back in [true, false]:
			for e in picks:
				if bool(e[2]) != back:
					continue
				var L := Px.img(48, 60)
				CH._log(L, foot.x + int(e[0]), foot.y + int(e[1]))
				_layer_at(c, L, 0, 0)
		var t := _finish(c, foot)
		if amt >= 3:
			_rope(t)
		s.add("haul/carry/logs/%d" % amt, t["img"], t["origin"])
	# tray loads (tray + squared pieces built once: pasting only reads them)
	var tray := _tray()
	var pieces := {"cut_stone": _piece("cut_stone"), "iron": _piece("iron")}
	for res in ["stone", "ore", "coal", "cut_stone", "iron"]:
		for amt in range(1, 6):
			var c := Px.img(48, 60)
			if res == "cut_stone" or res == "iron":
				_stack(c, pieces[res], TRAY_STACK[amt - 1], foot.x + 0.5, foot.y - 31.0)
			else:
				_heap(c, lumps[res], TRAY_HEAP[amt - 1], foot.x + 0.5, foot.y - 31.0, amt * 7 + res.length())
			_layer_at(c, tray, foot.x - 11, foot.y - 31)
			var t := _finish(c, foot)
			s.add("haul/carry/%s/%d" % [res, amt], t["img"], t["origin"])

## Rope binding round the carried bundle: two twisted 2 px bands from the top log down over the held
## log (to y -27), drawn after the outline so they wrap the ink too (the image grows to reach -27).
static func _rope(t: Dictionary) -> void:
	var im: Image = t["img"]
	var o: Vector2i = t["origin"]
	var need := o.y - 26
	if im.get_height() < need:
		var big := Px.img(im.get_width(), need)
		big.blit_rect(im, Rect2i(Vector2i.ZERO, im.get_size()), Vector2i.ZERO)
		im = big
		t["img"] = big
	for bx: int in [-5, 4]:
		var y0 := 0
		while y0 < im.get_height() and im.get_pixel(o.x + bx, y0).a < 0.5:
			y0 += 1
		for y in range(y0, need):
			var odd := (y + bx) % 2 == 0
			im.set_pixel(o.x + bx, y, P.ROPE[2] if odd else P.ROPE[1])
			im.set_pixel(o.x + bx + 1, y, P.ROPE[1] if odd else P.ROPE[0])

## The carrying tray: a shallow plank box 23x5 (covers the carried log), lit left end, dark right end.
static func _tray() -> Image:
	var im := Px.img(23, 5)
	Px.rect(im, 0, 0, 23, 5, P.PLANK[2])
	Px.rect(im, 0, 0, 23, 1, P.PLANK[3])
	Px.rect(im, 1, 2, 21, 1, P.PLANK[1])
	Px.rect(im, 0, 4, 23, 1, P.PLANK[1])
	Px.rect(im, 0, 0, 1, 5, P.PLANK[3])
	Px.rect(im, 22, 0, 1, 5, P.WOOD[1])
	Px.put(im, 2, 1, P.METAL[3])
	Px.put(im, 20, 1, P.METAL[2])
	Px.put(im, 2, 3, P.METAL[2])
	Px.put(im, 20, 3, P.METAL[1])
	return im

# --- Hand cart -------------------------------------------------------------------------------------

static func _cart(s, lumps: Dictionary) -> void:
	var foot := Vector2i(4, 40)
	var c := Px.img(48, 48)
	var f := Vector2(foot)
	# far handle + rail (behind the wheel), darker
	var L := Px.img(48, 48)
	Px.line(L, foot.x + 3, foot.y - 10, foot.x + 26, foot.y - 6, P.WOOD[1])
	Px.line(L, foot.x + 3, foot.y - 11, foot.x + 12, foot.y - 9, P.WOOD[2])
	_layer_at(c, L, 0, 0)
	# spoked wheel under the front of the tray
	L = Px.img(48, 48)
	var wc := f + Vector2(27.5, -4.5)
	Px.ellipse(L, wc.x, wc.y, 5.0, 5.0, P.METAL[1])
	Px.ellipse(L, wc.x, wc.y, 4.0, 4.0, P.WOOD[2])
	Px.ellipse(L, wc.x, wc.y, 3.0, 3.0, P.WOOD[0])
	Px.line(L, int(wc.x) - 3, int(wc.y), int(wc.x) + 3, int(wc.y), P.WOOD[3])
	Px.line(L, int(wc.x), int(wc.y) - 3, int(wc.x), int(wc.y) + 3, P.WOOD[3])
	Px.rect(L, int(wc.x) - 1, int(wc.y) - 1, 2, 2, P.METAL[2])
	Px.put(L, int(wc.x) - 1, int(wc.y) - 1, P.METAL[4])
	Px.put(L, int(wc.x) - 3, int(wc.y) - 4, P.METAL[3])
	Px.put(L, int(wc.x) - 4, int(wc.y) - 3, P.METAL[3])
	_layer_at(c, L, 0, 0)
	# back leg
	L = Px.img(48, 48)
	Px.rect(L, foot.x + 13, foot.y - 9, 2, 6, P.WOOD[1])
	Px.put(L, foot.x + 13, foot.y - 9, P.WOOD[2])
	_layer_at(c, L, 0, 0)
	# the tray: far rim, dark inside, lit near rim, plank side panel, iron band
	L = Px.img(48, 48)
	var x0 := foot.x + 10
	var y0 := foot.y - 17
	Px.poly(L, PackedVector2Array([Vector2(x0, y0), Vector2(x0 + 23, y0), Vector2(x0 + 20, y0 + 9),
		Vector2(x0 + 3, y0 + 9)]), P.PLANK[2])
	Px.rect(L, x0, y0, 23, 1, P.PLANK[3])
	Px.rect(L, x0 + 1, y0 + 1, 21, 3, P.WOOD[0])
	Px.rect(L, x0 + 1, y0 + 1, 21, 1, P.WOOD[1])
	Px.rect(L, x0 + 1, y0 + 4, 22, 1, P.PLANK[3])
	Px.rect(L, x0 + 2, y0 + 6, 20, 1, P.PLANK[1])
	Px.rect(L, x0 + 3, y0 + 8, 18, 1, P.PLANK[1])
	Px.line(L, x0, y0, x0 + 3, y0 + 8, P.PLANK[3])
	Px.line(L, x0 + 23, y0, x0 + 20, y0 + 8, P.WOOD[1])
	Px.rect(L, x0 + 11, y0 + 4, 2, 5, P.METAL[1])
	Px.put(L, x0 + 11, y0 + 4, P.METAL[3])
	Px.put(L, x0 + 11, y0 + 6, P.METAL[2])
	_layer_at(c, L, 0, 0)
	# near handle + rail in front, grip at the pusher's hands
	L = Px.img(48, 48)
	Px.line(L, foot.x + 4, foot.y - 9, foot.x + 27, foot.y - 5, P.WOOD[2])
	Px.line(L, foot.x + 4, foot.y - 8, foot.x + 12, foot.y - 7, P.WOOD[1])
	Px.line(L, foot.x + 4, foot.y - 10, foot.x + 12, foot.y - 8, P.WOOD[3])
	Px.rect(L, foot.x + 2, foot.y - 10, 3, 2, P.WOOD[1])
	Px.put(L, int(wc.x), int(wc.y), P.METAL[3])
	_layer_at(c, L, 0, 0)
	var t := _finish(c, foot)
	s.add("haul/cart", t["img"], t["origin"])
	var sh := _shadow(13.0, 3.0, 22.0, 0.5)
	s.add("haul/cart.shadow", sh["img"], sh["origin"])
	# cargo: heaped in the tray, clipped at the near rim
	var cx := foot.x + 21.5
	var floor_y := foot.y - 13.0
	for res in ["logs", "stone", "ore", "coal", "cut_stone", "iron"]:
		for lvl in 3:
			var g := Px.img(48, 48)
			match res:
				"logs":
					var logs := [[0, -18, false], [2, -21, true], [-1, -24, false], [1, -27, true], [0, -30, false]]
					var cnt: int = [2, 3, 5][lvl]
					for back in [true, false]:
						for e in logs.slice(0, cnt):
							if bool(e[2]) != back:
								continue
							var LL := Px.img(48, 48)
							CH._log(LL, int(cx) + int(e[0]), foot.y + int(e[1]))
							_layer_at(g, LL, 0, 0)
				"cut_stone", "iron":
					_stack(g, _piece(res), CART_STACK[lvl], cx, floor_y)
				_:
					_heap(g, lumps[res], CART_HEAP[lvl], cx, floor_y, lvl * 5 + res.length())
			var tc := _finish(g, foot, -13)
			s.add("haul/cart/%s/%d" % [res, lvl], tc["img"], tc["origin"])
