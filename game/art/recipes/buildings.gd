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
const MILL_HUB := Vector2i(0, -62)   # fx/mill_sails origin relative to building/mill's origin (art px)
const R3 := 44          # rise above a 3x3 footprint: canvas 104 x 141, footprint rows 44..139, origin (52, 139)

static func build(s, seed: int) -> void:
	_add(s, "building/crate", _crate(seed), 1, 1, 9, 14)
	_add(s, "building/storage", _storage(seed), 2, 2, R2, 30)
	_add(s, "building/campfire", _campfire(seed), 1, 1, 4, 10)
	_add(s, "building/woodcutter", _woodcutter(seed), 2, 2, R2, 30)
	_add(s, "building/quarry", _quarry(seed), 2, 2, R2, 24)
	_add(s, "building/forager", _forager(seed), 2, 2, R2, 28)
	_add(s, "building/farm", _farm(seed), 2, 2, R2, 30)
	_add(s, "building/sawmill", _sawmill(seed), 2, 2, R2, 30)
	# stage 2
	_add_homes(s, seed)   # shelter, house, stone_house: era stages 0 and 1, variants (look-lk1)
	_add(s, "building/warehouse", _warehouse(seed), 3, 3, R3, 50)
	_add(s, "building/ranch", _ranch(seed), 3, 3, R3, 8)
	_add(s, "building/mill", _mill(seed), 2, 2, R2, 26)
	_add(s, "building/bakery", _bakery(seed), 2, 2, R2, 30)
	_add(s, "building/weaver", _weaver(seed), 2, 2, R2, 30)
	_add(s, "building/mason", _mason(seed), 2, 2, R2, 28)
	for k in LIT_KINDS:
		if not s.windows.has("building/" + k):
			s.windows["building/" + k] = _window_band(s.images["building/" + k], s.origins["building/" + k])
			_glass_safe(s.images["building/" + k], s.origins["building/" + k], s.windows["building/" + k])
	var s1 := _site1(seed)
	s.add("site/1x1", s1, _origin(1, 1, 8))
	var s2 := _site2(seed)
	s.add("site/2x2", s2, _origin(2, 2, 24))
	s.add("site/3x3", _site3(seed), _origin(3, 3, 30))
	s.add_anim("fx/mill_sails", _mill_sail_frames(), 6.0, true, Vector2i(33, 33))
	s.add_anim("fx/flame", _flame_frames(seed), 10.0, true, Vector2i(8, 23))

# --- Canvas / registry ------------------------------------------------------------------------------

static func _canvas(w: int, h: int, rise: int) -> Image:
	return Px.img(w * 32 + 2 * M, rise + h * 32 + 1)

## Kinds whose windows glow at night (game/night_overlay.gd lights them; must match its LIT table).
const LIT_KINDS := ["shelter", "house", "stone_house", "bakery"]

## Bounding box of a sprite's window-glass pixels (the FIRE[2..4] glass _window paints, plus a bakery's
## oven mouth), relative to the origin. The grade shader treats pixels of those colours inside this box
## as emissive at night, so a tree or colonist standing in front still hides the window correctly.
## Look-lk1: finds the glass with native PackedInt32Array.find over the RGBA8 words instead of get_pixel per
## pixel (same rect: glass is painted opaque; tools/look_lk1_sheet.gd --time checks every band against the scan).
static func _window_band(im: Image, o: Vector2i) -> Rect2i:
	var lo := Vector2i(1 << 20, 1 << 20)
	var hi := Vector2i(-1, -1)
	if im.get_format() == Image.FORMAT_RGBA8:
		var px := im.get_data().to_int32_array()
		var w := im.get_width()
		for c: Color in [P.FIRE[2], P.FIRE[3], P.FIRE[4]]:
			var key := c.r8 | (c.g8 << 8) | (c.b8 << 16) | (255 << 24)
			if key >= 1 << 31:
				key -= 1 << 32
			var i := px.find(key)
			while i >= 0:
				var x := i % w
				var y := i / w
				lo = Vector2i(mini(lo.x, x), mini(lo.y, y))
				hi = Vector2i(maxi(hi.x, x), maxi(hi.y, y))
				i = px.find(key, i + 1)
	else:
		var keys := [P.FIRE[2], P.FIRE[3], P.FIRE[4]]
		for y in im.get_height():
			for x in im.get_width():
				var c := im.get_pixel(x, y)
				if c.a > 0.5 and (c.is_equal_approx(keys[0]) or c.is_equal_approx(keys[1]) or c.is_equal_approx(keys[2])):
					lo = Vector2i(mini(lo.x, x), mini(lo.y, y))
					hi = Vector2i(maxi(hi.x, x), maxi(hi.y, y))
	if hi.x < 0:
		return Rect2i()
	return Rect2i(lo - o, hi - lo + Vector2i.ONE)

## RGBA8 word of an opaque colour, as PackedInt32Array stores it (for native find).
static func _word(c: Color) -> int:
	var key := c.r8 | (c.g8 << 8) | (c.b8 << 16) | (255 << 24)
	return key - (1 << 32) if key >= 1 << 31 else key

## [from, to, from, to, ...]: every tone grade.gdshader would take for window glass, then its night-safe twin.
static var _gs_pairs := PackedInt32Array()

static func _glass_safe_pairs() -> PackedInt32Array:
	if _gs_pairs.is_empty():
		for pair: Array in [[P.THATCH, P.THATCH_GS], [P.THATCH_OLD, P.THATCH_OLD_GS], [P.CANVAS, P.CANVAS_GS],
				[P.SANDSTONE, P.SANDSTONE_GS], [P.DAUB, P.DAUB_GS], [P.CLOTH_CREAM, P.CLOTH_CREAM_GS],
				[P.BRASS, P.BRASS_GS], [P.SAND, P.SAND_GS], [P.WHEAT, P.WHEAT_GS], [P.PARCHMENT, P.PARCHMENT_GS],
				[P.TAN, P.TAN_GS]]:  # lv-port: levels TAN joins main's look-lk2b twins
			for i in (pair[0] as Array).size():
				if pair[0][i] != pair[1][i]:
					_gs_pairs.append(_word(pair[0][i]))
					_gs_pairs.append(_word(pair[1][i]))
	return _gs_pairs

## Look-lk2b: the grade shader lights every glass-coloured pixel within 8 px of a window band (4 px emissive
## reach + the 4 px halo taps), and the band is the bbox of ALL the glass, so it spans the thatch, canvas,
## sandstone and brass between windows. If any such tone sits near the band, swap it for its night-safe twin
## (palette.gd *_GS) across the whole sprite (no seam by day); sprites with clean surroundings stay untouched.
## Only the FIRE glass is left to glow. `band` is relative to the origin `o`, as _window_band returns it.
static func _glass_safe(im: Image, o: Vector2i, band: Rect2i) -> void:
	if band.size.x <= 0 or band.size.y <= 0 or im.get_format() != Image.FORMAT_RGBA8:
		return
	var pairs := _glass_safe_pairs()
	var near := Rect2i(band.position + o, band.size).grow(8).intersection(Rect2i(Vector2i.ZERO, im.get_size()))
	var rpx := im.get_region(near).get_data().to_int32_array()
	var hit := false
	for k in range(0, pairs.size(), 2):
		if rpx.find(pairs[k]) >= 0:
			hit = true
			break
	if not hit:
		return
	var px := im.get_data().to_int32_array()
	for k in range(0, pairs.size(), 2):
		var key := pairs[k]
		var i := px.find(key)
		while i >= 0:
			px[i] = pairs[k + 1]
			i = px.find(key, i + 1)
	im.set_data(im.get_width(), im.get_height(), false, Image.FORMAT_RGBA8, px.to_byte_array())

static func _origin(w: int, h: int, rise: int) -> Vector2i:
	return Vector2i(M + w * 16, rise + h * 32 - 1)

static func _add(s, name: String, im: Image, w: int, h: int, rise: int, depth: int) -> void:
	_outline(im, P.INK)
	var o := _origin(w, h, rise)
	s.add(name, im, o)
	s.add(name + ".shadow", _shadow(im, o, depth), o)

static func _lay(im: Image) -> Image:
	return Px.img(im.get_width(), im.get_height())

## A/B hook for tools/look_lk2b_sheet.gd --ab: true = the pre-lk2b drawing paths (whole-canvas outline,
## per-pixel blends, every flame pixel sampled). Same pixels either way, only slower; never set in the game.
static var legacy_draw := false

## Same result as Px.outline (4-neighbour, 1 px) but done with native blits: fast enough to outline
## every part layer separately, which is what gives the internal TS-style part lines.
## Look-lk2b: works on the used rect (+1 px for the outline) only, like _stamp (nothing outside it changes).
static func _outline(im: Image, ink: Color) -> void:
	if legacy_draw:
		_ink(im, ink, false)
		return
	var u := im.get_used_rect()
	if u.size.x <= 0 or u.size.y <= 0:
		return
	u = u.grow(1).intersection(Rect2i(Vector2i.ZERO, im.get_size()))
	if u.size == im.get_size():
		_ink(im, ink, im.detect_alpha() != Image.ALPHA_BLEND)
		return
	var sub := im.get_region(u)
	_ink(sub, ink, sub.detect_alpha() != Image.ALPHA_BLEND)
	im.blit_rect(sub, Rect2i(Vector2i.ZERO, u.size), u.position)

## The outline pass itself. `solid` = no half-transparent pixels in `im`: then laying `im` back over its
## ink ring is a plain masked copy (an opaque pixel blended over anything is itself), not a per-pixel blend.
static func _ink(im: Image, ink: Color, solid_px: bool) -> void:
	var w := im.get_width()
	var h := im.get_height()
	var r := Rect2i(0, 0, w, h)
	var solid := Px.img(w, h)
	solid.fill(ink)
	var out := Px.img(w, h)
	for o: Vector2i in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
		out.blit_rect_mask(solid, im, r, o)
	if solid_px:
		out.blit_rect_mask(im, im, r, Vector2i.ZERO)
	else:
		out.blend_rect(im, r, Vector2i.ZERO)
	im.copy_from(out)

## Outline a part layer in INK and paste it onto `dst`. Works on the layer's used rect (+1 px for the
## outline) only: same pixels as outlining the whole canvas, a fraction of the work on big canvases.
## Look-lk2b: a layer with no half-transparent pixels (nearly all) is pasted with a masked copy, not a blend.
static func _stamp(dst: Image, lay: Image) -> void:
	var u := lay.get_used_rect()
	if u.size.x <= 0 or u.size.y <= 0:
		return
	u = u.grow(1).intersection(Rect2i(Vector2i.ZERO, lay.get_size()))
	var sub := lay.get_region(u)
	var fast := not legacy_draw and dst.get_format() == sub.get_format() and sub.detect_alpha() != Image.ALPHA_BLEND
	_ink(sub, P.INK, fast)
	if fast:
		dst.blit_rect_mask(sub, sub, Rect2i(Vector2i.ZERO, u.size), u.position)
	else:
		dst.blend_rect(sub, Rect2i(Vector2i.ZERO, u.size), u.position)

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
## line + gap, lit top-left corner, a few tone-jittered shingles. Drawn shingle by shingle with native
## rect fills into a pattern, then copied through the polygon's coverage (one hash per shingle, no
## per-pixel loop; same pixels as the old per-pixel pass, checked in test_look_lk1).
static func _shingles(im: Image, pts: PackedVector2Array, ramp: Array, base: int, rh: int, sw: int, seed: int) -> void:
	var cov := _lay(im)
	Px.poly(cov, pts, Color.WHITE)
	var u := cov.get_used_rect()
	if u.size.x <= 0 or u.size.y <= 0:
		return
	var pat := _lay(im)
	var top := ramp.size() - 1
	var dk1: Color = ramp[maxi(base - 1, 0)]
	var dk2: Color = ramp[maxi(base - 2, 0)]
	for row in (u.size.y + rh - 1) / rh:
		var py := u.position.y + row * rh
		var off := (row % 2) * (sw / 2) + sw * 8
		for si in range((u.position.x + off) / sw, (u.end.x - 1 + off) / sw + 1):
			var hv := Px.hash3(si, row, seed) % 9
			var t := base
			if hv == 0:
				t = base - 1
			elif hv == 1:
				t = mini(base + 1, top)
			var hi: Color = ramp[mini(t + 1, top)]
			var px := si * sw - off
			Px.rect(pat, px, py, sw, rh, ramp[t])
			Px.rect(pat, px + 1, py, sw - 1, 1, hi)              # lit top row
			Px.rect(pat, px + 1, py, 1, rh - 2, hi)              # lit left column
			Px.rect(pat, px, py, 1, rh - 1, dk1)                 # joint
			Px.rect(pat, px + sw - 1, py + rh - 2, 1, 1, dk1)    # gap under the next shingle
			Px.rect(pat, px + 1, py + rh - 1, sw - 2, 1, dk1)    # course line
			Px.rect(pat, px, py + rh - 1, 1, 1, dk2)
			Px.rect(pat, px + sw - 1, py + rh - 1, 1, 1, dk2)
	im.blit_rect_mask(pat, cov, u, u.position)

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
## Look-lk1: the era-1 ".t" look (variant 0 = the pre-lk1 base look); wall, roof and details come from lk (home_look).
static func _shelter(seed: int, lk: Dictionary = {}) -> Image:
	if lk.is_empty():  # callers outside the home atlas (ui/home storm_ridge) still pass a seed only: the pre-lk1 look
		lk = home_look("shelter", 1, 0)
	var r := Px.rng(seed, 101)
	var im := _canvas(2, 2, R2)
	var wr: Array = lk.wall
	var rr: Array = lk.roof
	# walls
	var wall := _lay(im)
	Px.rect(wall, 10, 60, 52, 32, wr[2])
	for i in 14:
		Px.rect(wall, r.randi_range(14, 56), r.randi_range(68, 88), r.randi_range(1, 3), 1, wr[3])
	Px.rect(wall, 10, 60, 52, 6, wr[1])                  # cast shadow under the eave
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
	if lk.boxes:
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
	_shingles(roof, _pv([17, 12, 55, 12, 70, 63, 2, 63]), rr, 2, 5, 6, seed)
	Px.line(roof, 16, 13, 3, 62, rr[4])
	Px.line(roof, 56, 13, 69, 62, rr[1])
	Px.rect(roof, 2, 63, 68, 3, rr[1])
	Px.rect(roof, 2, 65, 68, 1, rr[0])
	Px.rect(roof, 3, 63, 66, 1, rr[3])
	_stamp(im, roof)
	# ridge cap
	var ridge := _lay(im)
	Px.rect(ridge, 16, 9, 41, 4, rr[2])
	Px.rect(ridge, 16, 9, 41, 1, rr[4])
	Px.rect(ridge, 16, 12, 41, 1, rr[1])
	for i in range(20, 56, 6):
		Px.rect(ridge, i, 10, 1, 2, rr[1])
	_stamp(im, ridge)
	# chimney (sits on the front slope; lk.chim 1 right, 2 left, 0 none)
	if lk.chim > 0:
		var cx: int = 46 if lk.chim == 1 else 17
		var ch := _lay(im)
		_box(ch, cx, 8, 9, 24, P.STONE[3], P.STONE[2], P.STONE[1])
		for yy in range(12, 31, 4):
			Px.rect(ch, cx + 1, yy, 7, 1, P.INK_SOFT)
			Px.put(ch, cx + 2 + (yy % 8) / 2, yy - 2, P.INK_SOFT)
		_box(ch, cx - 2, 5, 13, 4, P.STONE[4], P.STONE[3], P.STONE[1])
		Px.rect(ch, cx + 1, 5, 7, 1, P.INK_SOFT)
		_stamp(im, ch)
	# porch gable over the door
	var gab := _lay(im)
	Px.poly(gab, _pv([36, 42, 52, 69, 20, 69]), wr[2])
	Px.poly(gab, _pv([36, 45, 49, 67, 23, 67]), wr[1])
	Px.poly(gab, _pv([36, 49, 47, 67, 25, 67]), wr[2])
	Px.ellipse(gab, 36.5, 59.5, 3.5, 3.5, P.WOOD[1])
	Px.ellipse(gab, 36.5, 59.5, 2.5, 2.5, P.FIRE[3])
	Px.rect(gab, 36, 57, 1, 6, P.WOOD[1])
	Px.rect(gab, 34, 59, 6, 1, P.WOOD[1])
	_beam(gab, 36, 41, 19, 70, P.WOOD)
	_beam(gab, 36, 41, 53, 70, P.WOOD)
	Px.rect(gab, 34, 38, 5, 4, P.WOOD[3])
	Px.rect(gab, 35, 38, 3, 1, P.WOOD[4])
	_stamp(im, gab)
	_home_details(im, lk, 1)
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
				# look-lk2b: noise is 0..1, so heat can't pass 0.16 here whatever it reads: skip the sample
				if not legacy_draw and (1.0 - d) * (1.25 - h * 0.9) + 0.5 * (0.5 + h * 0.9) - h * 0.25 < 0.15:
					continue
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

# --- Stage 2: shared helpers ------------------------------------------------------------------------

## Coursed stone wall: rows `rh` tall, staggered blocks with INK_SOFT joints, lit top/left edge per
## block, a few lighter or darker stones so the wall never looks tiled.
static func _masonry(im: Image, x: int, y: int, w: int, h: int, r: RandomNumberGenerator, rh: int = 5, ramp: Array = P.STONE) -> void:
	Px.rect(im, x, y, w, h, P.INK_SOFT)
	var row := 0
	var by := y
	while by < y + h:
		var bh := mini(rh, y + h - by)
		var bx := x - (row % 2) * r.randi_range(3, 5)
		while bx < x + w:
			var bw := r.randi_range(7, 11)
			var x0 := maxi(bx, x)
			var x1 := mini(bx + bw - 1, x + w)
			if x1 - x0 >= 2 and bh >= 2:
				var roll := r.randf()
				var mid: Color = ramp[2]
				var hi: Color = ramp[3]
				if roll < 0.18:
					mid = ramp[3]
					hi = ramp[mini(4, ramp.size() - 1)]
				elif roll < 0.3:
					mid = ramp[1]
					hi = ramp[2]
				Px.rect(im, x0, by, x1 - x0, bh - 1, mid)
				Px.rect(im, x0, by, x1 - x0, 1, hi)
				Px.rect(im, x0, by, 1, bh - 1, hi)
				Px.rect(im, x0 + 1, by + bh - 2, x1 - x0 - 1, 1, ramp[1] if mid != ramp[1] else ramp[0])
			bx += bw
		by += rh
		row += 1

## Hay bale (3/4 view): straw top, banded front, two twine ties.
static func _hay_bale(im: Image, x: int, y: int, w: int, h: int, top: int, seed: int) -> void:
	Px.rect(im, x, y, w, top, P.THATCH[3])
	Px.rect(im, x, y + top, w, h - top, P.THATCH[2])
	Px.rect(im, x, y + h - 1, w, 1, P.THATCH[1])
	Px.rect(im, x + w - 2, y + top, 2, h - top, P.THATCH[1])
	for i in (w * h) / 6:
		var px := x + Px.hash3(i, seed, 61) % w
		var py := y + Px.hash3(i, seed, 62) % h
		Px.rect(im, px, py, 2, 1, P.THATCH[4] if py < y + top else P.THATCH[1])
	for tx in [x + w / 4, x + (3 * w) / 4]:
		Px.rect(im, tx, y, 1, h, P.ROPE[0])

## Bread loaf: crust ramp, diagonal score marks, a lit floury top.
static func _loaf(im: Image, cx: float, cy: float, rx: float, ry: float) -> void:
	Px.shaded_ellipse(im, cx, cy, rx, ry, P.PLANK, 1, 3)
	for k in range(-1, 2):
		var sx := int(cx + k * rx * 0.5)
		Px.line(im, sx - 1, int(cy + 1), sx + 1, int(cy - ry * 0.6), P.WHEAT[3])
	Px.put(im, int(cx - rx * 0.5), int(cy - ry * 0.55), P.WHEAT[3])

## Cloth bolt (roll on its side): ramp body, lit top band, end spiral in front.
static func _bolt(im: Image, x: int, y: int, w: int, d: int, ramp: Array) -> void:
	Px.rect(im, x, y, w, d, ramp[2])
	Px.rect(im, x, y, w, 1, ramp[3])
	Px.rect(im, x, y + d - 1, w, 1, ramp[1])
	Px.rect(im, x + 3, y + 1, 1, d - 2, ramp[1])
	Px.ellipse(im, x + w - 0.5, y + d / 2.0, d / 2.0 - 0.2, d / 2.0, ramp[1])
	Px.ellipse(im, x + w - 0.5, y + d / 2.0, d / 2.0 - 1.2, d / 2.0 - 1.0, ramp[3])
	Px.put(im, x + w - 1, int(y + d / 2.0), ramp[0])

## Hanging cloth on a line: long strip with a lit left fold, a dark right fold and a ragged hem.
static func _hung_cloth(im: Image, x: int, y: int, w: int, h: int, ramp: Array) -> void:
	Px.rect(im, x, y, w, h, ramp[2])
	Px.rect(im, x, y, 1, h, ramp[3])
	Px.rect(im, x + w / 2, y + 2, 1, h - 3, ramp[1])
	Px.rect(im, x + w - 1, y, 1, h, ramp[1])
	Px.rect(im, x, y, w, 2, ramp[1])
	Px.rect(im, x, y, w, 1, ramp[3])
	for i in w:
		if i % 3 == 1:
			Px.put(im, x + i, y + h, ramp[2])
	Px.rect(im, x + 1, y + h - 4, w - 2, 1, ramp[3])

## Fence post with a rounded cap (PLANK, like the farm fence).
static func _fpost(im: Image, x: int, y: int, h: int) -> void:
	_post(im, x, y, 3, h, P.PLANK)
	Px.put(im, x + 1, y - 1, P.PLANK[3])

## Horizontal fence rail.
static func _frail(im: Image, x: int, y: int, w: int) -> void:
	Px.rect(im, x, y, w, 2, P.PLANK[2])
	Px.rect(im, x, y, w, 1, P.PLANK[3])

## Small gabled dormer on a roof: plaster face, lit window, roof cap in `ramp`.
static func _dormer(im: Image, x: int, y: int, w: int, ramp: Array) -> void:
	var face := _lay(im)
	Px.rect(face, x, y, w, 12, P.CANVAS[2])
	Px.rect(face, x, y, w, 2, P.CANVAS[1])
	Px.rect(face, x, y + 11, w, 1, P.CANVAS[1])
	_window(face, x + (w - 6) / 2, y + 3, 6, 6)
	_stamp(im, face)
	var cap := _lay(im)
	var cx := x + w / 2.0
	Px.poly(cap, _pv([cx, y - 8, x + w + 2, y + 2, x - 2, y + 2]), ramp[2])
	Px.poly(cap, _pv([cx, y - 8, cx, y + 2, x - 2, y + 2]), ramp[3])
	Px.rect(cap, x - 2, y + 1, w + 4, 2, ramp[1])
	_stamp(im, cap)

## Stone chimney with a cap.
static func _chimney(im: Image, x: int, y: int, w: int, h: int) -> void:
	var ch := _lay(im)
	_box(ch, x, y + 3, w, h - 3, P.STONE[3], P.STONE[2], P.STONE[1])
	for yy in range(y + 7, y + h - 1, 4):
		Px.rect(ch, x + 1, yy, w - 2, 1, P.INK_SOFT)
		Px.put(ch, x + 2 + (yy % 8) / 2, yy - 2, P.INK_SOFT)
	_box(ch, x - 2, y, w + 4, 4, P.STONE[4], P.STONE[3], P.STONE[1])
	Px.rect(ch, x + 1, y, w - 2, 1, P.INK_SOFT)
	_stamp(im, ch)

# --- Look-lk1: home era stages and seeded variants --------------------------------------------------------
# Stage 0 (era 0, muscle): building/<kind> = thatch / shakes over daub, oak frame or rubble stone, unglazed
# windows lit by the hearth. Stage 1 (era 1, gunpowder): building/<kind>.t = tile or slate roofs, plastered or
# dressed-stone walls, glazed sash windows (the pre-lk1 base looks). Stage 2 = modern_civ.gd (.m). Every stage
# and variant keeps the kind's canvas, origin, footprint and shadow depth. Variant v > 0 = name + "~" + v.

const TOWN_SUFFIX := ".t"        # game/art/art.gd TOWN_SUFFIX
const VARIANT_SEP := "~"         # game/art/art.gd VARIANT_SEP
const HOME_KINDS := ["shelter", "house", "stone_house"]
const HOME_VARIANTS := 3         # game/art/art.gd VARIANTS[kind]
## [footprint w, footprint h, rise, shadow depth]
const HOME_SPEC := {"shelter": [2, 2, R2, 34], "house": [2, 2, R2, 34], "stone_house": [3, 3, R3, 50]}

## Variant look v of `kind` at `stage` (0 or 1). v 0 = the canonical look. Keys: roof / wall / door (ramps;
## the stone house's wall is its stone), shake (stage 0: wooden shakes instead of thatch), chim (0 none,
## 1 right, 2 left; stone house: 1 both, 2 left only, 3 right only), boxes (stage 0 herb pots, stage 1
## window boxes), fence (front-left run: wattle / white pickets), lean (woodshed lean-to on the right
## gable), ivy (stone house).
static func home_look(kind: String, stage: int, v: int) -> Dictionary:
	v = posmod(v, HOME_VARIANTS)
	var stone := kind == "stone_house"
	var lk := {
		"shake": false, "chim": [1, 2, 0][v], "boxes": [true, false, true][v],
		"fence": [false, true, false][v], "lean": [false, false, true][v],
		"ivy": [true, false, true][v], "door": [P.WOOD, P.SHAKE, P.WOOD][v],
	}
	if stone:
		lk.chim = [1, 2, 3][v]
		lk.wall = [P.STONE, P.SANDSTONE, P.STONE][v]
	if stage == 0:
		lk.roof = [P.THATCH, P.THATCH_OLD, P.SHAKE][v]
		lk.shake = v == 2
		if not stone:
			lk.wall = [P.DAUB, P.LIMEWASH, P.CANVAS][v]
	else:
		match kind:
			"shelter":
				lk.roof = [P.ROOF, P.TILE_OCHRE, P.SLATE][v]
			"house":
				lk.roof = [P.CLOTH_TEAL, P.SLATE, P.TILE_BROWN][v]
				lk.door = [P.CLOTH_TEAL, P.CLOTH_RED, P.SLATE][v]
			_:
				lk.roof = [P.ROOF, P.SLATE, P.TILE_BROWN][v]
		if not stone:
			lk.wall = [P.CANVAS, P.LIMEWASH, P.PLASTER_ROSE][v]
	return lk

static func draw_home(kind: String, stage: int, v: int, seed: int) -> Image:
	var lk := home_look(kind, stage, v)
	match [kind, stage]:
		["shelter", 0]:
			return _shelter0(seed, lk, v)
		["house", 0]:
			return _house0(seed, lk, v)
		["stone_house", 0]:
			return _stone_house0(seed, lk, v)
		["shelter", 1]:
			return _shelter(seed, lk)
		["house", 1]:
			return _house(seed, lk)
		["stone_house", 1]:
			return _stone_house(seed, lk)
	return Px.img(1, 1)

## Registers stages 0 and 1 of every home with all variants, shadows and night window bands. Variants move
## no window, so they share their stage's band (one pixel scan per window layout).
static func _add_homes(s, seed: int) -> void:
	_tones.clear()      # every build starts cold (the cache only shares roof work between one build's variants)
	for kind: String in HOME_KINDS:
		var sp: Array = HOME_SPEC[kind]
		for stage in 2:
			var name := "building/" + kind + ("" if stage == 0 else TOWN_SUFFIX)
			for v in HOME_VARIANTS:
				var nm := name if v == 0 else name + VARIANT_SEP + str(v)
				_add(s, nm, draw_home(kind, stage, v, seed), sp[0], sp[1], sp[2], sp[3])
				# the shake variant swaps the eyebrow windows for dormers: its own band
				var own: bool = v == 0 or home_look(kind, stage, v).shake
				s.windows[nm] = _window_band(s.images[nm], s.origins[nm]) if own else s.windows[name]
				_glass_safe(s.images[nm], s.origins[nm], s.windows[nm])
	_tones.clear()

# --- Cached thatch tones: a thatch pattern is computed once per geometry, then painted per ramp with one
# native masked blit per tone (variants that only recolour a roof skip the per-pixel pass).

static var _tones := {}

static func _paint_tones(im: Image, m: Array, ramp: Array) -> void:
	var u: Rect2i = m[0]
	var solid := Image.create(u.size.x, u.size.y, false, Image.FORMAT_RGBA8)
	var src := Rect2i(Vector2i.ZERO, u.size)
	for t in range(1, m.size()):
		if m[t] == null:
			continue
		solid.fill(ramp[clampi(t - 1, 0, ramp.size() - 1)])
		im.blit_rect_mask(solid, m[t], src, u.position)

## A roof's coverage: [used rect, its RGBA8 bytes (rect-local)]. The tone passes read alpha from these
## bytes and write mask alpha into one packed buffer, no per-pixel Image calls.
static func _tone_cover(w: int, h: int, pts: PackedVector2Array) -> Array:
	var lay := Px.img(w, h)
	Px.poly(lay, pts, Color.WHITE)
	var u := lay.get_used_rect()
	return [u, lay.get_region(u).get_data()]

## Cache entry [u, mask per tone (null when unused)] from one buffer of n rect-sized RGBA8 masks.
static func _tone_done(key: String, u: Rect2i, big: PackedByteArray, stride: int, n: int, used: int) -> Array:
	var m: Array = [u]
	for t in n:
		m.append(Image.create_from_data(u.size.x, u.size.y, false, Image.FORMAT_RGBA8,
				big.slice(t * stride, (t + 1) * stride)) if (used & (1 << t)) != 0 else null)
	_tones[key] = m
	return m

## Thatch: straw laid in courses `ch` rows deep, vertical straw streaks, a shadowed lower edge per course,
## sun-caught tips; the left hip lit and the right hip in shade (light from the top-left). `pts` is the
## hip-roof quad [top-left, top-right, bottom-right, bottom-left].
static func _thatch_tones(w: int, h: int, pts: PackedVector2Array, ch: int, seed: int) -> Array:
	var key := "th|%d|%d|%s|%d|%d" % [w, h, pts, ch, seed]
	if _tones.has(key):
		return _tones[key]
	var cv := _tone_cover(w, h, pts)
	var u: Rect2i = cv[0]
	var a: PackedByteArray = cv[1]
	var uw := u.size.x
	var stride := uw * u.size.y * 4
	var big := PackedByteArray()
	big.resize(stride * 5)
	big.fill(0)
	var used := 0
	var y0 := pts[0].y
	var span := maxf(1.0, pts[2].y - y0)
	var hrow := PackedInt32Array()
	hrow.resize(uw)
	var hrow_of := -1
	for y in range(u.position.y, u.end.y):
		var f := clampf((y - y0) / span, 0.0, 1.0)
		var hl := pts[0].x + (pts[3].x - pts[0].x) * f * 0.45
		var hr := pts[1].x + (pts[2].x - pts[1].x) * f * 0.45
		var row := (y - u.position.y) / ch
		var ly := (y - u.position.y) % ch
		if row != hrow_of:      # the straw hash is per course and column: once per course, not per pixel
			hrow_of = row
			for k in uw:
				hrow[k] = Px.hash3(u.position.x + k, row, seed) % 8
		var ry := (y - u.position.y) * uw - u.position.x
		for x in range(u.position.x, u.end.x):
			var i := (ry + x) * 4 + 3
			if a[i] < 128:
				continue
			var hv := hrow[x - u.position.x]
			var t := 2
			if hv == 0:
				t = 1
			elif hv <= 2:
				t = 3
			if ly == ch - 1 and hv % 3 != 0:
				t = 1
			elif ly == 0 and hv == 3:
				t = 4
			if x < hl:
				t += 1
			elif x > hr:
				t -= 1
			t = clampi(t, 0, 4)
			big[t * stride + i] = 255
			used |= 1 << t
	return _tone_done(key, u, big, stride, 5, used)

## Thatched hip roof: coursed straw, a thick cut eave with ragged straw ends, a block-cut ridge pinned with
## hazel liggers and spars.
static func _thatch_roof(im: Image, pts: PackedVector2Array, ramp: Array, seed: int) -> void:
	var roof := _lay(im)
	_paint_tones(roof, _thatch_tones(im.get_width(), im.get_height(), pts, 5, seed), ramp)
	var tl := Vector2i(pts[0])
	var tr := Vector2i(pts[1])
	var br := Vector2i(pts[2])
	var bl := Vector2i(pts[3])
	var ew := br.x - bl.x
	Px.line(roof, tl.x, tl.y + 1, bl.x + 1, bl.y - 1, ramp[4])
	Px.rect(roof, bl.x, bl.y, ew, 4, ramp[2])
	Px.rect(roof, bl.x, bl.y, ew, 1, ramp[3])
	for x in range(bl.x + 1, br.x, 3):
		Px.rect(roof, x, bl.y + 1, 1, 2, ramp[1])
	Px.rect(roof, bl.x + 1, bl.y + 3, ew - 2, 1, ramp[1])
	for x in range(bl.x + 2, br.x - 1, 2):
		Px.put(roof, x, bl.y + 4, ramp[1])
	_stamp(im, roof)
	var rg := _lay(im)
	var rx := tl.x - 1
	var rw := tr.x - tl.x + 3
	Px.rect(rg, rx, tl.y - 5, rw, 6, ramp[2])
	Px.rect(rg, rx, tl.y - 5, rw, 1, ramp[4])
	Px.rect(rg, rx, tl.y - 4, rw, 1, ramp[3])
	for x in range(rx, rx + rw - 3, 4):
		Px.poly(rg, _pv([x, tl.y + 1, x + 4, tl.y + 1, x + 2, tl.y + 3]), ramp[2])
		Px.put(rg, x + 2, tl.y + 2, ramp[1])
	Px.rect(rg, rx + 1, tl.y - 2, rw - 2, 1, P.WOOD[3])
	Px.rect(rg, rx + 1, tl.y, rw - 2, 1, ramp[1])
	for x in range(rx + 2, rx + rw - 2, 5):
		Px.put(rg, x, tl.y - 3, P.WOOD[2])
		Px.put(rg, x + 1, tl.y - 1, P.WOOD[2])
	_stamp(im, rg)

## Stage-0 roof: thatch, or riven oak shakes under a board ridge (lk.shake).
static func _roof0(im: Image, pts: PackedVector2Array, lk: Dictionary, seed: int) -> void:
	if not lk.shake:
		_thatch_roof(im, pts, lk.roof, seed)
		return
	var rr: Array = lk.roof
	var tl := Vector2i(pts[0])
	var tr := Vector2i(pts[1])
	var br := Vector2i(pts[2])
	var bl := Vector2i(pts[3])
	var roof := _lay(im)
	_shingles(roof, pts, rr, 2, 4, 5, seed + 9)
	Px.line(roof, tl.x - 1, tl.y + 1, bl.x + 1, bl.y - 1, rr[4])
	Px.line(roof, tr.x + 1, tr.y + 1, br.x - 1, br.y - 1, rr[1])
	Px.rect(roof, bl.x, bl.y, br.x - bl.x, 3, rr[2])
	Px.rect(roof, bl.x, bl.y, br.x - bl.x, 1, rr[3])
	Px.rect(roof, bl.x, bl.y + 2, br.x - bl.x, 1, rr[0])
	_stamp(im, roof)
	var rg := _lay(im)
	Px.rect(rg, tl.x - 1, tl.y - 4, tr.x - tl.x + 3, 4, rr[2])
	Px.rect(rg, tl.x - 1, tl.y - 4, tr.x - tl.x + 3, 1, rr[4])
	Px.rect(rg, tl.x - 1, tl.y - 1, tr.x - tl.x + 3, 1, rr[1])
	_stamp(im, rg)

## Era-0 window: an unglazed opening with the hearth's glow inside (FIRE glass tones, so it lights at night),
## two oak bars, a plank sill; shutter 1/2 = a board shutter hung open on the left/right, 0 = none.
static func _window0(im: Image, x: int, y: int, w: int, h: int, shutter: int) -> void:
	Px.rect(im, x - 1, y - 1, w + 2, h + 2, P.WOOD[1])
	Px.rect(im, x, y, w, h, P.FIRE[2])
	Px.rect(im, x, y + h / 2, w, h - h / 2, P.FIRE[3])
	Px.rect(im, x, y, w, 1, P.WOOD[0])
	Px.put(im, x + 1, y + h - 2, P.FIRE[4])
	for k: int in [w / 3, (2 * w) / 3]:
		Px.rect(im, x + k, y, 1, h, P.WOOD[1])
	if shutter > 0:
		var sx := x - 5 if shutter == 1 else x + w + 1
		Px.rect(im, sx, y - 1, 4, h + 2, P.WOOD[2])
		Px.rect(im, sx, y - 1, 1, h + 2, P.WOOD[3])
		Px.rect(im, sx + 2, y - 1, 1, h + 2, P.WOOD[1])
	Px.rect(im, x - 2, y + h + 1, w + 4, 1, P.WOOD[3])
	Px.rect(im, x - 2, y + h + 2, w + 4, 1, P.WOOD[1])

## Eyebrow window: the thatch swells over a small hearth-lit window (stage-0 houses).
static func _eyebrow(im: Image, cx: int, y: int, w: int, ramp: Array) -> void:
	var l := _lay(im)
	Px.ellipse(l, cx + 0.5, y + 7.0, w / 2.0 + 5.0, 7.0, ramp[1])
	Px.ellipse(l, cx + 0.5, y + 6.0, w / 2.0 + 5.0, 6.0, ramp[3])
	Px.ellipse(l, cx + 0.5, y + 7.0, w / 2.0 + 3.0, 4.0, ramp[2])
	_window0(l, cx - w / 2, y + 5, w, 5, 0)
	Px.rect(l, cx - w / 2 - 2, y + 11, w + 4, 2, ramp[2])
	Px.rect(l, cx - w / 2 - 2, y + 12, w + 4, 1, ramp[1])
	_stamp(im, l)

## Stage-0 dormer: _dormer's gabled dormer with an unglazed, hearth-lit opening instead of the glazed sash.
static func _dormer0(im: Image, x: int, y: int, w: int, ramp: Array) -> void:
	_dormer(im, x, y, w, ramp)
	_window0(im, x + (w - 6) / 2, y + 4, 6, 5, 0)

## Rubble walling: uneven field stones in rough courses over dark mortar, each stone lit top-left.
static func _rubble(im: Image, x: int, y: int, w: int, h: int, r: RandomNumberGenerator, ramp: Array = P.STONE) -> void:
	Px.rect(im, x, y, w, h, ramp[1])
	var yy := y
	while yy < y + h:
		var chh := r.randi_range(3, 5)
		var xx := x - r.randi_range(0, 4)
		while xx < x + w:
			var sw := r.randi_range(4, 8)
			var x0 := maxi(xx, x)
			var x1 := mini(xx + sw - 1, x + w)
			var hh := mini(chh - 1, y + h - yy)
			if x1 - x0 >= 2 and hh >= 1:
				var t := 2 + (1 if r.randi() % 5 == 0 else 0) - (1 if r.randi() % 7 == 0 else 0)
				Px.rect(im, x0, yy, x1 - x0, hh, ramp[t])
				Px.rect(im, x0, yy, x1 - x0, 1, ramp[t + 1])
				Px.rect(im, x0, yy, 1, hh, ramp[t + 1])
			xx += sw
		yy += chh

## Three clay herb pots on the ground (stage-0 `boxes`).
static func _pots(im: Image, x: int, by: int) -> void:
	var l := _lay(im)
	for k in 3:
		var px := x + k * 4
		Px.rect(l, px, by - 4, 3, 4, P.BRICK[3])
		Px.rect(l, px, by - 4, 3, 1, P.BRICK[4])
		Px.rect(l, px + 2, by - 3, 1, 3, P.BRICK[2])
		Px.rect(l, px, by - 7, 3, 3, P.LEAF[2 + k % 2])
		Px.put(l, px + 1, by - 8, P.LEAF[4])
	_stamp(im, l)

## Fence run along the front: stage 0 a woven wattle hurdle, stage 1 white pickets.
static func _fence(im: Image, x0: int, x1: int, by: int, stage: int) -> void:
	var l := _lay(im)
	var w := x1 - x0 + 2
	if stage == 0:
		for x in range(x0, x1 + 1, 5):
			Px.rect(l, x, by - 9, 2, 10, P.WOOD[1])
			Px.put(l, x, by - 9, P.WOOD[3])
		for k in 4:
			var yy := by - 8 + k * 2
			Px.rect(l, x0, yy, w, 2, P.PLANK[1 + k % 2])
			Px.rect(l, x0, yy, w, 1, P.PLANK[2 + k % 2])
	else:
		Px.rect(l, x0, by - 6, w, 1, P.LIMEWASH[1])
		Px.rect(l, x0, by - 3, w, 1, P.LIMEWASH[1])
		for x in range(x0, x1 + 1, 3):
			Px.rect(l, x, by - 8, 2, 9, P.LIMEWASH[2])
			Px.put(l, x, by - 8, P.LIMEWASH[3])
	_stamp(im, l)

## Woodshed lean-to against the right gable: split logs stacked under a mono-pitch roof (`ramp`).
static func _lean_to(im: Image, x0: int, x1: int, by: int, ramp: Array) -> void:
	var w := x1 - x0
	var l := _lay(im)
	Px.rect(l, x0, by - 12, w, 12, P.WOOD[0])
	for row in 3:
		for col in range(0, w - 3, 4):
			_log_end(l, x0 + 2.5 + col + (row % 2) * 2, by - 2.5 - row * 4, 2.0)
	_post(l, x1 - 2, by - 12, 2, 12, P.WOOD)
	_stamp(im, l)
	var rf := _lay(im)
	Px.poly(rf, _pv([x0 - 2, by - 18, x1 + 1, by - 14, x1 + 1, by - 11, x0 - 2, by - 15]), ramp[2])
	Px.line(rf, x0 - 2, by - 18, x1 + 1, by - 14, ramp[3])
	Px.line(rf, x0 - 2, by - 15, x1 + 1, by - 11, ramp[1])
	_stamp(im, rf)

## The variant details every home stage shares: fence (front-left) and lean-to (right gable).
static func _home_details(im: Image, lk: Dictionary, stage: int) -> void:
	var w := im.get_width()
	var by := im.get_height() - 3
	if lk.lean:
		_lean_to(im, w - 13, w - 2, by, P.SHAKE if stage == 0 else lk.roof)
	if lk.fence:
		_fence(im, 2, 18 if w > 80 else 12, by, stage)

## Stage-0 shelter: a one-room wattle-and-daub cottage under a deep thatch: rough oak corner posts on a
## rubble footing, a plank door under a heavy lintel with strap hinges and an iron ring, two unglazed
## windows glowing from the hearth with board shutters hung open, a stone chimney.
static func _shelter0(seed: int, lk: Dictionary, v: int) -> Image:
	var r := Px.rng(seed + v, 131)
	var im := _canvas(2, 2, R2)
	var wr: Array = lk.wall
	var wall := _lay(im)
	Px.rect(wall, 11, 60, 50, 31, wr[2])
	for i in 18:
		Px.rect(wall, r.randi_range(15, 54), r.randi_range(70, 88), r.randi_range(1, 3), 1, wr[3])
	for i in 7:
		Px.rect(wall, r.randi_range(16, 54), r.randi_range(72, 87), 1, r.randi_range(1, 2), wr[1])
	Px.rect(wall, 11, 60, 50, 11, wr[1])
	Px.rect(wall, 11, 70, 50, 1, wr[0])
	_post(wall, 11, 60, 4, 31, P.WOOD)
	_post(wall, 57, 60, 4, 31, P.WOOD)
	Px.rect(wall, 11, 60, 4, 11, P.WOOD[0])
	Px.rect(wall, 57, 60, 4, 11, P.WOOD[0])
	_rubble(wall, 10, 89, 52, 7, r)
	_window0(wall, 20, 74, 7, 7, 1)
	_window0(wall, 46, 74, 7, 7, 2)
	Px.rect(wall, 28, 70, 17, 3, P.WOOD[2])
	Px.rect(wall, 28, 70, 17, 1, P.WOOD[3])
	Px.rect(wall, 28, 72, 17, 1, P.WOOD[1])
	Px.rect(wall, 30, 73, 13, 18, P.WOOD[0])
	_vboards(wall, 31, 73, 11, 18, lk.door, 2, 4, r)
	Px.rect(wall, 31, 77, 8, 1, P.METAL[1])
	Px.rect(wall, 31, 86, 8, 1, P.METAL[1])
	Px.put(wall, 39, 81, P.METAL[3])
	Px.put(wall, 39, 82, P.METAL[1])
	Px.rect(wall, 28, 91, 17, 3, P.STONE[3])
	Px.rect(wall, 28, 93, 17, 1, P.STONE[1])
	_stamp(im, wall)
	_roof0(im, _pv([17, 13, 55, 13, 70, 63, 2, 63]), lk, seed)
	if lk.chim > 0:
		_chimney(im, 46 if lk.chim == 1 else 18, 0, 8, 24)
	if lk.boxes:
		_pots(im, 15, 95)
	_home_details(im, lk, 0)
	return im

## Stage-0 house: a box-framed oak cottage (close studs and curved braces over daub panels) under a long
## thatch with an eyebrow window, plank door between door posts, shuttered hearth-lit windows, a rubble
## footing, a stone chimney stack. The panel over the door stays plain (housing_marks crest).
static func _house0(seed: int, lk: Dictionary, v: int) -> Image:
	var r := Px.rng(seed + v, 132)
	var im := _canvas(2, 2, R2)
	var wr: Array = lk.wall
	var wall := _lay(im)
	Px.rect(wall, 9, 56, 54, 34, wr[2])
	for i in 16:
		Px.rect(wall, r.randi_range(13, 57), r.randi_range(66, 86), r.randi_range(1, 3), 1, wr[3])
	Px.rect(wall, 9, 56, 54, 12, wr[1])
	Px.rect(wall, 9, 67, 54, 1, wr[0])
	_post(wall, 9, 56, 4, 34, P.WOOD)
	_post(wall, 59, 56, 4, 34, P.WOOD)
	_post(wall, 28, 63, 3, 27, P.WOOD)
	_post(wall, 42, 63, 3, 27, P.WOOD)
	for sx: int in [17, 22, 49, 54]:
		Px.rect(wall, sx, 66, 2, 6, P.WOOD[1])
		Px.put(wall, sx, 66, P.WOOD[2])
	Px.line(wall, 13, 71, 18, 66, P.WOOD[1], 2)
	Px.line(wall, 58, 71, 53, 66, P.WOOD[1], 2)
	for seg: Array in [[9, 19], [45, 18]]:
		Px.rect(wall, seg[0], 72, seg[1], 2, P.WOOD[2])
		Px.rect(wall, seg[0], 72, seg[1], 1, P.WOOD[3])
		Px.rect(wall, seg[0], 87, seg[1], 3, P.WOOD[2])
		Px.rect(wall, seg[0], 87, seg[1], 1, P.WOOD[3])
		Px.rect(wall, seg[0], 89, seg[1], 1, P.WOOD[1])
	_rubble(wall, 8, 90, 56, 6, r)
	_window0(wall, 17, 77, 7, 6, 1)
	_window0(wall, 48, 77, 7, 6, 2)
	Px.rect(wall, 31, 72, 11, 2, P.WOOD[2])
	Px.rect(wall, 31, 72, 11, 1, P.WOOD[3])
	_vboards(wall, 31, 74, 11, 16, lk.door, 2, 4, r)
	Px.rect(wall, 31, 78, 7, 1, P.METAL[1])
	Px.rect(wall, 31, 85, 7, 1, P.METAL[1])
	Px.put(wall, 39, 81, P.METAL[3])
	Px.rect(wall, 29, 90, 15, 3, P.STONE[3])
	Px.rect(wall, 29, 92, 15, 1, P.STONE[1])
	_stamp(im, wall)
	_roof0(im, _pv([16, 10, 56, 10, 70, 61, 2, 61]), lk, seed + 3)
	if not lk.shake:
		_eyebrow(im, 36, 34, 8, lk.roof)
	else:
		_dormer0(im, 30, 36, 12, lk.roof)
	if lk.chim > 0:
		_chimney(im, 50 if lk.chim == 1 else 13, 0, 9, 24)
	if lk.boxes:
		_pots(im, 18, 95)
	_home_details(im, lk, 0)
	return im

## Stage-0 stone house: a two-storey rubble-stone farmhouse with dressed quoins and lintels under a big
## thatch (or shakes), round-arched plank door, small shuttered hearth-lit windows, eyebrow windows in the
## roof, stone chimneys, ivy. The wall over the door stays plain stone (housing_marks crest).
static func _stone_house0(seed: int, lk: Dictionary, v: int) -> Image:
	var r := Px.rng(seed + v, 133)
	var im := _canvas(3, 3, R3)
	var sr: Array = lk.wall
	var wall := _lay(im)
	_rubble(wall, 9, 80, 86, 54, r, sr)
	Px.rect(wall, 9, 80, 86, 9, sr[1])
	Px.rect(wall, 9, 88, 86, 1, sr[0])
	Px.rect(wall, 8, 132, 88, 4, sr[1])
	Px.rect(wall, 8, 132, 88, 1, sr[2])
	for k in 7:
		var qy := 89 + k * 6
		var wide := 7 if k % 2 == 0 else 5
		for qx: int in [9, 95 - wide]:
			_box(wall, qx, qy, wide, 6, sr[4], sr[3], sr[1])
	for wx: int in [23, 73]:
		for wy: int in [95, 116]:
			_window0(wall, wx, wy, 8, 7, 1 if wx < 50 else 2)
			_box(wall, wx - 2, wy - 4, 12, 3, sr[4], sr[3], sr[1])
	Px.ellipse(wall, 52.0, 119.0, 10.0, 8.0, sr[3])
	Px.rect(wall, 42, 119, 21, 15, sr[3])
	for k in 7:
		var a := PI + PI * (k + 0.5) / 7.0
		Px.line(wall, 52 + int(cos(a) * 6.0), 119 + int(sin(a) * 5.0), 52 + int(cos(a) * 10.0), 119 + int(sin(a) * 8.0), sr[1])
	Px.ellipse(wall, 52.0, 120.0, 6.5, 5.0, P.WOOD[0])
	Px.rect(wall, 46, 120, 13, 14, P.WOOD[0])
	_vboards(wall, 46, 121, 13, 13, lk.door, 2, 4, r)
	Px.ellipse(wall, 52.0, 121.0, 5.5, 3.5, (lk.door as Array)[2])
	Px.rect(wall, 46, 124, 9, 1, P.METAL[1])
	Px.rect(wall, 46, 130, 9, 1, P.METAL[1])
	Px.put(wall, 56, 127, P.METAL[3])
	_stamp(im, wall)
	var steps := _lay(im)
	_box(steps, 42, 134, 21, 3, P.STONE[4], P.STONE[3], P.STONE[1])
	_box(steps, 39, 137, 27, 3, P.STONE[4], P.STONE[3], P.STONE[1])
	_stamp(im, steps)
	_roof0(im, _pv([24, 14, 80, 14, 101, 83, 3, 83]), lk, seed + 5)
	for ex: int in [32, 72]:
		if lk.shake:
			_dormer0(im, ex - 7, 52, 14, lk.roof)
		else:
			_eyebrow(im, ex, 50, 10, lk.roof)
	if lk.chim in [1, 2]:
		_chimney(im, 27, 0, 10, 26)
	if lk.chim in [1, 3]:
		_chimney(im, 68, 0, 10, 26)
	if lk.ivy:
		var ivy := _lay(im)
		for i in 30:
			var iy := 134 - (Px.hash3(i, seed, 70) % 40)
			var ix := 8 + (Px.hash3(i, seed, 71) % (4 + (134 - iy) / 6))
			Px.rect(ivy, ix, iy, 2, 2, P.LEAF[2 + (i % 2)])
			Px.put(ivy, ix, iy, P.LEAF[4] if i % 3 == 0 else P.LEAF[3])
		Px.paste(im, ivy, 0, 0)
	if lk.boxes:
		_pots(im, 27, 138)
	_home_details(im, lk, 0)
	return im

# --- Stage 2: homes ------------------------------------------------------------------------------------

## House: half-timbered cottage under a teal shingle hip roof, two dormers, chimney, painted door
## and shutters, flower boxes. Signature: the teal roof (the shelter's is red).
## Look-lk1: the era-1 ".t" look (variant 0 = the pre-lk1 base look); wall, roof and details come from lk (home_look).
static func _house(seed: int, lk: Dictionary = {}) -> Image:
	if lk.is_empty():  # a seed-only call gets the pre-lk1 look (same as _shelter)
		lk = home_look("house", 1, 0)
	var r := Px.rng(seed, 120)
	var im := _canvas(2, 2, R2)
	var wr: Array = lk.wall
	var rr: Array = lk.roof
	var dr: Array = lk.door
	var wall := _lay(im)
	Px.rect(wall, 9, 58, 54, 32, wr[2])
	for i in 10:
		Px.rect(wall, r.randi_range(13, 56), r.randi_range(68, 86), r.randi_range(1, 3), 1, wr[3])
	Px.rect(wall, 9, 58, 54, 5, wr[1])
	# timber frame: corner posts, studs, braces, head + sill beams
	_post(wall, 9, 58, 4, 32, P.WOOD)
	_post(wall, 59, 58, 4, 32, P.WOOD)
	_post(wall, 27, 63, 3, 27, P.WOOD)
	_post(wall, 43, 63, 3, 27, P.WOOD)
	Px.rect(wall, 9, 63, 54, 2, P.WOOD[2])
	Px.rect(wall, 9, 63, 54, 1, P.WOOD[3])
	Px.line(wall, 13, 72, 18, 65, P.WOOD[1], 2)
	Px.line(wall, 58, 72, 53, 65, P.WOOD[1], 2)
	Px.rect(wall, 9, 87, 54, 3, P.WOOD[2])
	Px.rect(wall, 9, 87, 54, 1, P.WOOD[3])
	Px.rect(wall, 9, 89, 54, 1, P.WOOD[1])
	_stone_course(wall, 8, 90, 56, 6, r)
	# windows with teal shutters and flower boxes
	for wx in [15, 49]:
		_window(wall, wx, 69, 8, 8)
		Px.rect(wall, wx - 4, 68, 3, 10, dr[2])
		Px.rect(wall, wx - 4, 68, 1, 10, dr[3])
		Px.rect(wall, wx + 9, 68, 3, 10, dr[1])
		if lk.boxes:
			Px.rect(wall, wx - 2, 81, 12, 3, P.WOOD[1])
			Px.rect(wall, wx - 2, 81, 12, 1, P.WOOD[2])
			for i in 5:
				Px.put(wall, wx - 1 + i * 2, 80, P.LEAF[3])
				Px.put(wall, wx + i * 2, 79, P.FLOWER[(i + wx) % 3])
	# teal door, arched frame, step, knob
	Px.rect(wall, 30, 70, 13, 20, P.WOOD[2])
	Px.ellipse(wall, 36.5, 71.0, 6.5, 4.0, P.WOOD[2])
	_vboards(wall, 32, 72, 9, 18, dr, 2, 3, r)
	Px.ellipse(wall, 36.5, 73.0, 4.5, 2.5, dr[2])
	Px.rect(wall, 32, 72, 9, 1, dr[1])
	Px.rect(wall, 38, 80, 2, 2, P.BRASS[3])
	Px.rect(wall, 28, 90, 17, 3, P.STONE[3])
	Px.rect(wall, 28, 92, 17, 1, P.STONE[1])
	_stamp(im, wall)
	# hip roof
	var roof := _lay(im)
	_shingles(roof, _pv([16, 10, 56, 10, 70, 61, 2, 61]), rr, 2, 5, 6, seed + 3)
	Px.line(roof, 15, 11, 3, 60, rr[3])
	Px.line(roof, 57, 11, 69, 60, rr[0])
	Px.rect(roof, 2, 61, 68, 3, P.WOOD[2])
	Px.rect(roof, 2, 61, 68, 1, P.WOOD[3])
	Px.rect(roof, 2, 63, 68, 1, P.WOOD[1])
	_stamp(im, roof)
	var ridge := _lay(im)
	Px.rect(ridge, 15, 7, 43, 4, rr[1])
	Px.rect(ridge, 15, 7, 43, 1, rr[3])
	for i in range(19, 56, 6):
		Px.rect(ridge, i, 8, 1, 3, rr[0])
	_stamp(im, ridge)
	if lk.chim > 0:
		_chimney(im, 47 if lk.chim == 1 else 17, 0, 8, 20)
	_dormer(im, 15, 34, 12, rr)
	_dormer(im, 45, 34, 12, rr)
	# little rain barrel at the corner
	if not lk.lean:
		var b := _lay(im)
		_barrel(b, 62, 82, 8, 12)
		_stamp(im, b)
	_home_details(im, lk, 1)
	return im

## Stone house: two-storey coursed-stone house under a big red tile hip roof, quoins, arched door
## with steps, two chimneys, three dormers, ivy on the left corner.
## Look-lk1: the era-1 ".t" look (variant 0 = the pre-lk1 base look); wall, roof and details come from lk (home_look).
static func _stone_house(seed: int, lk: Dictionary = {}) -> Image:
	if lk.is_empty():  # a seed-only call gets the pre-lk1 look (same as _shelter)
		lk = home_look("stone_house", 1, 0)
	var r := Px.rng(seed, 121)
	var im := _canvas(3, 3, R3)
	var sr: Array = lk.wall
	var rr: Array = lk.roof
	var wall := _lay(im)
	_masonry(wall, 9, 80, 86, 54, r, 5, sr)
	Px.rect(wall, 9, 80, 86, 4, sr[0])                       # eave shadow
	# quoins (big pale corner stones)
	for k in 8:
		var qy := 84 + k * 6
		var wide := 7 if k % 2 == 0 else 5
		for qx in [9, 95 - wide]:
			_box(wall, qx, qy, wide, 6, sr[4], sr[3], sr[1])
	# string course between floors
	Px.rect(wall, 9, 106, 86, 3, sr[3])
	Px.rect(wall, 9, 106, 86, 1, sr[4])
	Px.rect(wall, 9, 108, 86, 1, sr[1])
	# plinth
	Px.rect(wall, 8, 131, 88, 5, sr[1])
	Px.rect(wall, 8, 131, 88, 1, sr[3])
	# windows: 2 up, 2 down, stone lintels + sills
	for wx in [21, 72]:
		for wy in [90, 114]:
			_window(wall, wx, wy, 10, 10)
			_box(wall, wx - 2, wy - 3, 14, 3, sr[4], sr[3], sr[1])
	# arched door with voussoirs
	Px.ellipse(wall, 52.0, 113.0, 11.0, 9.0, sr[3])
	Px.rect(wall, 41, 113, 22, 21, sr[3])
	for k in 7:
		var a := PI + PI * (k + 0.5) / 7.0
		Px.line(wall, 52 + int(cos(a) * 6.0), 113 + int(sin(a) * 5.0), 52 + int(cos(a) * 11.0), 113 + int(sin(a) * 9.0), P.INK_SOFT)
	Px.ellipse(wall, 52.0, 114.0, 7.5, 6.5, P.WOOD[1])
	Px.rect(wall, 45, 114, 15, 20, P.WOOD[1])
	_vboards(wall, 46, 115, 13, 19, P.WOOD, 2, 4, r)
	Px.ellipse(wall, 52.0, 115.0, 6.0, 4.0, P.WOOD[2])
	Px.rect(wall, 46, 121, 13, 1, P.METAL[1])
	Px.rect(wall, 46, 128, 13, 1, P.METAL[1])
	Px.rect(wall, 55, 123, 2, 2, P.BRASS[3])
	Px.ellipse(wall, 52.0, 108.0, 2.0, 2.0, P.FIRE[3])          # fanlight
	_stamp(im, wall)
	var steps := _lay(im)
	_box(steps, 41, 134, 23, 3, sr[4], sr[3], sr[1])
	_box(steps, 38, 137, 29, 3, sr[4], sr[3], sr[1])
	_stamp(im, steps)
	# roof
	var roof := _lay(im)
	_shingles(roof, _pv([24, 14, 80, 14, 101, 83, 3, 83]), rr, 2, 6, 7, seed + 5)
	Px.line(roof, 23, 15, 4, 82, rr[4])
	Px.line(roof, 81, 15, 100, 82, rr[1])
	Px.rect(roof, 3, 83, 98, 3, rr[1])
	Px.rect(roof, 3, 85, 98, 1, rr[0])
	Px.rect(roof, 4, 83, 96, 1, rr[3])
	_stamp(im, roof)
	var ridge := _lay(im)
	Px.rect(ridge, 23, 10, 59, 5, rr[2])
	Px.rect(ridge, 23, 10, 59, 1, rr[4])
	Px.rect(ridge, 23, 14, 59, 1, rr[1])
	for i in range(27, 80, 7):
		Px.rect(ridge, i, 11, 1, 3, rr[1])
	_stamp(im, ridge)
	if lk.chim in [1, 2]:
		_chimney(im, 27, 0, 10, 24)
	if lk.chim in [1, 3]:
		_chimney(im, 70, 0, 10, 24)
	_dormer(im, 18, 50, 14, rr)
	_dormer(im, 45, 46, 14, rr)
	_dormer(im, 72, 50, 14, rr)
	# ivy climbing the left corner
	if lk.ivy:
		var ivy := _lay(im)
		for i in 34:
			var iy := 134 - (Px.hash3(i, seed, 70) % 44)
			var ix := 8 + (Px.hash3(i, seed, 71) % (4 + (134 - iy) / 6))
			Px.rect(ivy, ix, iy, 2, 2, P.LEAF[2 + (i % 2)])
			Px.put(ivy, ix, iy, P.LEAF[4] if i % 3 == 0 else P.LEAF[3])
		Px.paste(im, ivy, 0, 0)
	_home_details(im, lk, 1)
	return im

# --- Stage 2: storage and animals ----------------------------------------------------------------------

## Warehouse: long side-gabled hall (stone base, plank walls, orange plank-shingle roof), a front
## cross gable with loft door + hoist, wide open doorway full of goods, crates/barrels/sacks outside.
static func _warehouse(seed: int) -> Image:
	var r := Px.rng(seed, 122)
	var im := _canvas(3, 3, R3)
	var roof := _lay(im)
	_shingles(roof, _pv([12, 26, 92, 26, 101, 86, 3, 86]), P.PLANK, 2, 5, 7, seed + 7)
	Px.line(roof, 11, 27, 3, 85, P.PLANK[3])
	Px.line(roof, 93, 27, 101, 85, P.PLANK[0])
	Px.rect(roof, 3, 85, 98, 3, P.WOOD[1])
	Px.rect(roof, 3, 85, 98, 1, P.WOOD[3])
	_stamp(im, roof)
	var ridge := _lay(im)
	Px.rect(ridge, 10, 22, 84, 5, P.WOOD[2])
	Px.rect(ridge, 10, 22, 84, 1, P.WOOD[3])
	Px.rect(ridge, 10, 26, 84, 1, P.WOOD[1])
	_stamp(im, ridge)
	# front wall: plank upper, stone lower, posts
	var wall := _lay(im)
	_hboards(wall, 7, 88, 90, 30, P.WOOD, 2, 4, r)
	Px.rect(wall, 7, 88, 90, 4, P.WOOD[0])
	_masonry(wall, 7, 118, 90, 17, r)
	Px.rect(wall, 7, 118, 90, 1, P.STONE[3])
	for px in [7, 93]:
		_post(wall, px, 88, 4, 30, P.WOOD)
	# doorway: dark hall with goods inside, door leaves slid aside on a top rail
	Px.rect(wall, 36, 100, 32, 35, P.INK_SOFT)
	Px.rect(wall, 36, 100, 32, 4, P.INK)
	_crate_box(wall, 39, 116, 12, 12, 4, r)
	_crate_box(wall, 42, 106, 10, 10, 3, r)
	_sack(wall, 60.0, 134.0, 9.0, 11.0, 0)
	_barrel(wall, 53, 119, 8, 12)
	Px.rect(wall, 36, 131, 32, 4, P.WOOD[1])
	Px.rect(wall, 36, 131, 32, 1, P.WOOD[2])
	_box(wall, 22, 97, 60, 3, P.METAL[2], P.METAL[1], P.METAL[0])
	for lx in [23, 68]:
		_vboards(wall, lx, 100, 13, 33, P.WOOD, 2, 5, r)
		Px.rect(wall, lx, 100, 13, 2, P.WOOD[3])
		Px.rect(wall, lx, 131, 13, 2, P.WOOD[1])
		Px.line(wall, lx + 1, 130, lx + 11, 102, P.WOOD[3], 1)
		Px.line(wall, lx + 2, 130, lx + 12, 103, P.WOOD[1], 1)
	# small high windows
	_window(wall, 14, 100, 6, 6)
	_window(wall, 85, 100, 6, 6)
	_stamp(im, wall)
	# cross gable over the door
	var face := _lay(im)
	Px.poly(face, _pv([52, 36, 74, 64, 74, 97, 30, 97, 30, 64]), P.WOOD[3])
	var boards := _lay(im)
	_vboards(boards, 30, 34, 44, 63, P.WOOD, 2, 5, r)
	var gab := _lay(im)
	gab.blit_rect_mask(boards, face, Rect2i(Vector2i.ZERO, im.get_size()), Vector2i.ZERO)
	Px.rect(gab, 30, 64, 44, 3, P.WOOD[1])
	Px.rect(gab, 30, 64, 44, 1, P.WOOD[3])
	_box(gab, 44, 70, 16, 18, P.WOOD[1], P.INK_SOFT, P.WOOD[0])
	Px.rect(gab, 46, 72, 12, 15, P.INK)
	_crate_box(gab, 47, 78, 9, 9, 3, r)
	Px.rect(gab, 30, 94, 44, 3, P.WOOD[1])
	_stamp(im, gab)
	var bb := _lay(im)
	_beam(bb, 52, 33, 27, 68, P.WOOD)
	_beam(bb, 52, 33, 77, 68, P.WOOD)
	_box(bb, 48, 30, 8, 4, P.WOOD[4], P.WOOD[3], P.WOOD[1])
	_stamp(im, bb)
	var hoist := _lay(im)
	_box(hoist, 50, 44, 5, 5, P.WOOD[3], P.WOOD[2], P.WOOD[1])
	Px.ellipse(hoist, 52.5, 52.5, 2.5, 2.5, P.METAL[2])
	_stamp(im, hoist)
	Px.rect(im, 52, 55, 1, 12, P.ROPE[1])
	# goods outside: crates left, barrels + sacks right
	for c in [[2, 121, 15, 15, 5], [17, 125, 13, 12, 4], [4, 107, 13, 14, 5]]:
		var l := _lay(im)
		_crate_box(l, c[0], c[1], c[2], c[3], c[4], r)
		_stamp(im, l)
	for b in [[84, 113, 11, 14], [90, 123, 11, 14]]:
		var l := _lay(im)
		_barrel(l, b[0], b[1], b[2], b[3])
		_stamp(im, l)
	var sk := _lay(im)
	_sack(sk, 80.0, 138.0, 10.0, 12.0, 0)
	_stamp(im, sk)
	return im

## Ranch: fenced sheep pen (the whole footprint border, a gate in front) with a little red barn and
## a hay bale + water trough along the back. The pen floor stays OPEN (no props) inside
## RANCH_PEN (footprint-relative px): the game places the herd's sheep there.
const RANCH_PEN := Rect2i(10, 44, 76, 44)

static func _ranch(seed: int) -> Image:
	var r := Px.rng(seed, 123)
	var im := _canvas(3, 3, R3)
	var fx := M                     # footprint left
	var fy := R3                    # footprint top
	# trampled pen floor: dirt with worn grass round the edges
	var floor_l := _lay(im)
	_rrect(floor_l, fx + 4, fy + 10, 88, 84, 8.0, P.GRASS[2])
	_rrect(floor_l, fx + 7, fy + 14, 82, 77, 10.0, P.DIRT[3])
	_rrect(floor_l, fx + 14, fy + 22, 68, 62, 12.0, P.DIRT[2])
	for i in 160:
		var px := fx + 6 + Px.hash3(i, seed, 81) % 84
		var py := fy + 12 + Px.hash3(i, seed, 82) % 80
		var c := floor_l.get_pixel(px, py)
		if c == P.DIRT[2]:
			Px.put(floor_l, px, py, P.DIRT[1] if i % 2 else P.DIRT[3])
		elif c == P.DIRT[3]:
			Px.rect(floor_l, px, py, 2, 1, P.GRASS[2] if i % 3 else P.DIRT[2])
		elif c == P.GRASS[2]:
			Px.rect(floor_l, px, py, 1, 2, P.GRASS[3])
	Px.paste(im, floor_l, 0, 0)
	# back fence (behind the barn)
	var back := _lay(im)
	_frail(back, fx + 1, fy + 3, 94)
	_frail(back, fx + 1, fy + 8, 94)
	for i in 8:
		_fpost(back, fx + 1 + i * 13, fy + 1, 11)
	_fpost(back, fx + 92, fy + 1, 11)
	_stamp(im, back)
	# barn: red board walls with white trim, gambrel front, dark shingle roof behind
	var bx := fx + 14
	var roofb := _lay(im)
	_shingles(roofb, _pv([bx + 23, fy - 34, bx + 50, fy - 8, bx + 50, fy + 6, bx - 4, fy + 6, bx - 4, fy - 8]), P.WOOD, 1, 4, 5, seed + 9)
	_stamp(im, roofb)
	var face := _lay(im)
	var shape := _pv([bx + 23, fy - 30, bx + 36, fy - 22, bx + 44, fy - 6, bx + 44, fy + 40, bx + 2, fy + 40, bx + 2, fy - 6, bx + 10, fy - 22])
	Px.poly(face, shape, P.ROOF[2])
	var boards := _lay(im)
	_vboards(boards, bx + 2, fy - 32, 42, 72, P.ROOF, 2, 4, r)
	var barn := _lay(im)
	barn.blit_rect_mask(boards, face, Rect2i(Vector2i.ZERO, im.get_size()), Vector2i.ZERO)
	Px.rect(barn, bx + 2, fy - 6, 42, 3, P.CANVAS[3])
	Px.rect(barn, bx + 2, fy - 4, 42, 1, P.CANVAS[1])
	# hay loft door with hay poking out
	_box(barn, bx + 17, fy - 20, 12, 11, P.CANVAS[3], P.INK_SOFT, P.CANVAS[1])
	Px.rect(barn, bx + 19, fy - 18, 8, 8, P.INK)
	Px.rect(barn, bx + 19, fy - 14, 8, 4, P.THATCH[2])
	Px.rect(barn, bx + 19, fy - 14, 8, 1, P.THATCH[3])
	# big X door with white trim
	Px.rect(barn, bx + 11, fy + 10, 24, 30, P.CANVAS[3])
	Px.rect(barn, bx + 13, fy + 12, 20, 28, P.ROOF[1])
	_vboards(barn, bx + 13, fy + 12, 20, 28, P.ROOF, 1, 4, r)
	Px.line(barn, bx + 13, fy + 12, bx + 32, fy + 39, P.CANVAS[3], 2)
	Px.line(barn, bx + 32, fy + 12, bx + 13, fy + 39, P.CANVAS[3], 2)
	Px.rect(barn, bx + 22, fy + 12, 2, 28, P.CANVAS[2])
	# corner trim
	Px.rect(barn, bx + 2, fy - 4, 2, 44, P.CANVAS[3])
	Px.rect(barn, bx + 42, fy - 4, 2, 44, P.CANVAS[1])
	_stamp(im, barn)
	var trim := _lay(im)
	_beam(trim, bx + 23, fy - 33, bx + 9, fy - 22, P.CANVAS)
	_beam(trim, bx + 23, fy - 33, bx + 37, fy - 22, P.CANVAS)
	_beam(trim, bx + 9, fy - 22, bx + 1, fy - 5, P.CANVAS)
	_beam(trim, bx + 37, fy - 22, bx + 45, fy - 5, P.CANVAS)
	_stamp(im, trim)
	# hay bale + water trough along the back right (above the open pen)
	var hay := _lay(im)
	_hay_bale(hay, fx + 64, fy + 16, 22, 14, 5, seed)
	_stamp(im, hay)
	var hay2 := _lay(im)
	_hay_bale(hay2, fx + 70, fy + 8, 18, 11, 4, seed + 1)
	_stamp(im, hay2)
	var tr := _lay(im)
	_box(tr, fx + 62, fy + 33, 26, 8, P.WOOD[3], P.WOOD[2], P.WOOD[1])
	Px.rect(tr, fx + 64, fy + 34, 22, 3, P.WATER[2])
	Px.rect(tr, fx + 64, fy + 34, 22, 1, P.WATER[3])
	Px.put(tr, fx + 67, fy + 35, P.FOAM)
	Px.rect(tr, fx + 64, fy + 41, 3, 2, P.WOOD[1])
	Px.rect(tr, fx + 83, fy + 41, 3, 2, P.WOOD[1])
	_stamp(im, tr)
	# side fences: posts down both sides, rails seen end-on as vertical bands
	for sx in [fx + 1, fx + 92]:
		var side := _lay(im)
		Px.rect(side, sx, fy + 10, 3, 82, P.PLANK[2])
		Px.rect(side, sx, fy + 10, 1, 82, P.PLANK[3])
		Px.rect(side, sx + 2, fy + 10, 1, 82, P.PLANK[1])
		for i in 7:
			_fpost(side, sx, fy + 12 + i * 12, 8)
		_stamp(im, side)
	# front fence with a gate in the middle
	var front := _lay(im)
	_frail(front, fx + 1, fy + 89, 94)
	_frail(front, fx + 1, fy + 93, 94)
	for i in 8:
		var px := fx + 1 + i * 13
		if px > fx + 36 and px < fx + 58:
			continue
		_fpost(front, px, fy + 87, 9)
	_fpost(front, fx + 92, fy + 87, 9)
	_stamp(im, front)
	var gate := _lay(im)
	_post(gate, fx + 35, fy + 85, 4, 11, P.WOOD)
	_post(gate, fx + 57, fy + 85, 4, 11, P.WOOD)
	_box(gate, fx + 39, fy + 88, 18, 2, P.PLANK[3], P.PLANK[2], P.PLANK[1])
	_box(gate, fx + 39, fy + 93, 18, 2, P.PLANK[3], P.PLANK[2], P.PLANK[1])
	Px.line(gate, fx + 39, fy + 94, fx + 56, fy + 89, P.PLANK[2], 2)
	_stamp(im, gate)
	return im

# --- Stage 2: food chain --------------------------------------------------------------------------------

## Mill: whitewashed tower mill on a stone base, wooden gallery, shingled dome cap with the sail hub.
## The sails are the fx/mill_sails animation (drawn by _mill_sail_frames), placed at MILL_HUB.
static func _mill(seed: int) -> Image:
	var r := Px.rng(seed, 124)
	var im := _canvas(2, 2, R2)
	var tw := _lay(im)
	Px.poly(tw, _pv([24, 38, 48, 38, 56, 92, 16, 92]), P.CANVAS[2])
	Px.poly(tw, _pv([24, 38, 29, 38, 23, 92, 16, 92]), P.CANVAS[3])
	Px.poly(tw, _pv([43, 38, 48, 38, 56, 92, 47, 92]), P.CANVAS[1])
	for i in 12:
		Px.rect(tw, r.randi_range(26, 44), r.randi_range(44, 82), r.randi_range(1, 3), 1, P.CANVAS[1])
	Px.rect(tw, 24, 38, 24, 4, P.CANVAS[0])
	_masonry(tw, 15, 84, 42, 10, r, 5)
	_window(tw, 33, 48, 6, 7)
	_window(tw, 45, 70, 5, 6)
	# arched door
	Px.rect(tw, 29, 76, 13, 18, P.WOOD[2])
	Px.ellipse(tw, 35.5, 77.0, 6.5, 4.0, P.WOOD[2])
	_vboards(tw, 31, 78, 9, 16, P.WOOD, 1, 3, r)
	Px.ellipse(tw, 35.5, 79.0, 4.5, 2.5, P.WOOD[1])
	Px.rect(tw, 37, 85, 2, 2, P.BRASS[3])
	_stamp(im, tw)
	# gallery (stage) round the tower
	var gal := _lay(im)
	_box(gal, 11, 64, 50, 4, P.PLANK[3], P.PLANK[2], P.PLANK[1])
	for gx in range(12, 60, 6):
		Px.rect(gal, gx, 58, 2, 6, P.WOOD[2])
	Px.rect(gal, 11, 57, 50, 2, P.WOOD[3])
	Px.rect(gal, 11, 58, 50, 1, P.WOOD[1])
	Px.line(gal, 14, 68, 20, 74, P.WOOD[1], 2)
	Px.line(gal, 57, 68, 51, 74, P.WOOD[1], 2)
	_stamp(im, gal)
	# dome cap
	var cap := _lay(im)
	var pts := PackedVector2Array()
	for k in 13:
		var a := PI + PI * k / 12.0
		pts.append(Vector2(36.0 + cos(a) * 17.0, 40.0 + sin(a) * 15.0))
	_shingles(cap, pts, P.WOOD, 2, 4, 5, seed + 11)
	Px.rect(cap, 18, 38, 36, 4, P.WOOD[1])
	Px.rect(cap, 18, 38, 36, 1, P.WOOD[3])
	_stamp(im, cap)
	var fin := _lay(im)
	Px.rect(fin, 35, 21, 2, 5, P.WOOD[2])
	Px.ellipse(fin, 36.0, 21.0, 2.0, 2.0, P.BRASS[3])
	_stamp(im, fin)
	# hub (the sails turn round it)
	var hub := _lay(im)
	Px.shaded_ellipse(hub, 36.0, 34.0, 4.5, 4.5, P.WOOD, 1, 4)
	Px.ellipse(hub, 36.0, 34.0, 1.6, 1.6, P.METAL[2])
	_stamp(im, hub)
	# flour sacks at the foot
	for sk in [[60.0, 95.0, 9.0, 11.0], [54.0, 96.0, 8.0, 9.0], [12.0, 95.0, 8.0, 10.0]]:
		var l := _lay(im)
		_sack(l, sk[0], sk[1], sk[2], sk[3], 1)
		_stamp(im, l)
	return im

## Mill sails: 6 frames covering a quarter turn (4-fold symmetry, so the loop is seamless).
## Frame = 66 x 66, origin = hub (33, 33). Lattice sails: cream cloth framed in dark wood.
static func _mill_sail_frames() -> Array:
	var frames: Array = []
	var c := Vector2(33.0, 33.0)
	for f in 6:
		var im := Px.img(66, 66)
		var a0 := (PI / 2.0) * f / 6.0 + 0.2
		for i in 4:
			var a := a0 + i * PI / 2.0
			var d := Vector2(cos(a), sin(a))
			var n := Vector2(-sin(a), cos(a))
			var sail := Px.img(66, 66)
			var q := PackedVector2Array([c + d * 8.0 + n * 1.5, c + d * 30.5 + n * 1.5, c + d * 30.5 + n * 9.0, c + d * 8.0 + n * 9.0])
			Px.poly(sail, q, P.CANVAS[3] if sin(a + 0.6) < 0.0 else P.CANVAS[2])   # tone by absolute angle: seamless loop
			for rr: float in [8.0, 13.5, 19.0, 24.5, 30.0]:
				var p0 := c + d * rr + n * 1.5
				var p1 := c + d * rr + n * 8.5
				Px.line(sail, roundi(p0.x), roundi(p0.y), roundi(p1.x), roundi(p1.y), P.WOOD[1])
			var e0 := c + d * 8.0 + n * 8.5
			var e1 := c + d * 30.0 + n * 8.5
			Px.line(sail, roundi(e0.x), roundi(e0.y), roundi(e1.x), roundi(e1.y), P.WOOD[1])
			var s0 := c + d * 2.0
			var s1 := c + d * 31.5
			Px.line(sail, roundi(s0.x), roundi(s0.y), roundi(s1.x), roundi(s1.y), P.WOOD[2], 2)
			Px.paste(im, sail, 0, 0)
		Px.shaded_ellipse(im, c.x, c.y, 4.5, 4.5, P.WOOD, 1, 4)
		Px.ellipse(im, c.x, c.y, 1.6, 1.6, P.METAL[2])
		_outline(im, P.INK)
		frames.append(im)
	return frames

## Bakery: plastered bakehouse under a brown tile roof, a brick dome oven glowing at the side,
## a hanging bread sign, loaves in the window and a basket of bread by the door.
static func _bakery(seed: int) -> Image:
	var r := Px.rng(seed, 125)
	var im := _canvas(2, 2, R2)
	var wall := _lay(im)
	Px.rect(wall, 20, 58, 44, 33, P.CANVAS[2])
	for i in 8:
		Px.rect(wall, r.randi_range(24, 58), r.randi_range(66, 86), r.randi_range(1, 3), 1, P.CANVAS[3])
	Px.rect(wall, 20, 58, 44, 5, P.CANVAS[1])
	_post(wall, 20, 58, 4, 33, P.WOOD)
	_post(wall, 60, 58, 4, 33, P.WOOD)
	Px.rect(wall, 20, 63, 44, 2, P.WOOD[2])
	Px.rect(wall, 20, 63, 44, 1, P.WOOD[3])
	_stone_course(wall, 19, 90, 46, 6, r)
	# door
	Px.rect(wall, 25, 69, 13, 21, P.WOOD[3])
	Px.rect(wall, 27, 71, 9, 19, P.WOOD[1])
	_vboards(wall, 27, 71, 9, 19, P.WOOD, 1, 3, r)
	Px.rect(wall, 33, 80, 2, 2, P.BRASS[3])
	# display window with loaves on the sill
	_window(wall, 43, 69, 14, 9)
	Px.rect(wall, 41, 79, 18, 3, P.WOOD[2])
	_loaf(wall, 46.0, 77.5, 3.0, 2.0)
	_loaf(wall, 53.0, 77.5, 3.0, 2.0)
	_stamp(im, wall)
	# roof
	var roof := _lay(im)
	_shingles(roof, _pv([28, 16, 58, 16, 70, 62, 14, 62]), P.LEATHER, 2, 5, 6, seed + 13)
	Px.line(roof, 27, 17, 15, 61, P.LEATHER[3])
	Px.line(roof, 59, 17, 69, 61, P.LEATHER[0])
	Px.rect(roof, 14, 61, 56, 3, P.WOOD[1])
	Px.rect(roof, 14, 61, 56, 1, P.WOOD[3])
	_stamp(im, roof)
	var ridge := _lay(im)
	Px.rect(ridge, 27, 13, 33, 4, P.LEATHER[1])
	Px.rect(ridge, 27, 13, 33, 1, P.LEATHER[3])
	_stamp(im, ridge)
	_chimney(im, 50, 2, 9, 22)
	# brick dome oven on the left
	var ov := _lay(im)
	_masonry(ov, 2, 84, 26, 11, r, 5)
	Px.shaded_ellipse(ov, 15.0, 84.0, 12.5, 15.0, P.ROOF, 1, 4)
	Px.rect(ov, 2, 84, 26, 1, P.STONE[3])
	for k in 18:
		var bxp := 5 + Px.hash3(k, seed, 91) % 20
		var byp := 71 + Px.hash3(k, seed, 92) % 13
		if Px.get_a(ov, bxp, byp) > 0.5 and Px.get_a(ov, bxp + 3, byp) > 0.5:
			Px.rect(ov, bxp, byp, 3, 1, P.ROOF[1])
	# mouth: dark arch with the fire inside
	Px.ellipse(ov, 15.0, 83.0, 6.0, 5.5, P.INK)
	Px.rect(ov, 9, 83, 12, 6, P.INK)
	Px.ellipse(ov, 15.0, 87.0, 4.5, 2.5, P.FIRE[1])
	Px.ellipse(ov, 15.0, 87.5, 3.0, 1.5, P.FIRE[3])
	Px.put(ov, 14, 87, P.FIRE[4])
	Px.rect(ov, 8, 89, 14, 2, P.STONE[3])
	_stamp(im, ov)
	var pipe := _lay(im)
	_box(pipe, 12, 62, 6, 9, P.ROOF[3], P.ROOF[2], P.ROOF[1])
	_box(pipe, 11, 61, 8, 3, P.ROOF[4], P.ROOF[3], P.ROOF[1])
	_stamp(im, pipe)
	# hanging sign: iron bracket off the right corner, board with a loaf painted on
	var br := _lay(im)
	Px.rect(br, 56, 63, 14, 2, P.METAL[1])
	Px.line(br, 60, 67, 67, 64, P.METAL[1])
	_stamp(im, br)
	var sign := _lay(im)
	_box(sign, 57, 68, 13, 11, P.WOOD[4], P.WOOD[3], P.WOOD[1])
	_loaf(sign, 63.5, 73.5, 4.5, 3.0)
	_stamp(im, sign)
	Px.rect(im, 58, 65, 1, 3, P.METAL[2])
	Px.rect(im, 68, 65, 1, 3, P.METAL[2])
	# basket of bread by the door
	var bk := _lay(im)
	_berry_basket(bk, 42, 87, 14, 8, seed, P.PLANK)
	_stamp(im, bk)
	return im

# --- Stage 2: crafts ---------------------------------------------------------------------------------

## Weaver: open-fronted workshop with a big loom (red cloth on it), a drying rack of hanging cloth,
## a basket of wool and cloth bolts out front. Signature: the coloured cloth.
static func _weaver(seed: int) -> Image:
	var r := Px.rng(seed, 126)
	var im := _canvas(2, 2, R2)
	var back := _lay(im)
	_vboards(back, 6, 52, 42, 40, P.WOOD, 1, 5, r)
	Px.rect(back, 6, 52, 42, 7, P.WOOD[0])
	_stone_course(back, 5, 90, 44, 6, r)
	_stamp(im, back)
	# loom
	var lm := _lay(im)
	_post(lm, 12, 58, 3, 34, P.PLANK)
	_post(lm, 38, 58, 3, 34, P.PLANK)
	_box(lm, 10, 58, 33, 3, P.PLANK[3], P.PLANK[2], P.PLANK[1])
	Px.rect(lm, 15, 61, 23, 13, P.INK_SOFT)
	for wx in range(16, 38, 2):
		Px.rect(lm, wx, 61, 1, 13, P.CANVAS[3])
	_box(lm, 14, 66, 25, 2, P.PLANK[3], P.PLANK[2], P.PLANK[1])
	Px.rect(lm, 15, 74, 23, 9, P.CLOTH_RED[2])
	for wy in range(75, 83, 2):
		Px.rect(lm, 15, wy, 23, 1, P.CLOTH_RED[1])
	Px.rect(lm, 15, 74, 23, 1, P.CLOTH_RED[3])
	Px.rect(lm, 15, 78, 23, 1, P.FLOWER[0])
	_box(lm, 10, 83, 33, 3, P.PLANK[3], P.PLANK[2], P.PLANK[1])
	_stamp(im, lm)
	# roof: shingled lean-to sloping to the front
	var roof := _lay(im)
	_shingles(roof, _pv([4, 30, 50, 30, 54, 56, 0, 56]), P.WOOD, 2, 4, 5, seed + 15)
	Px.rect(roof, 0, 54, 54, 3, P.WOOD[1])
	Px.rect(roof, 0, 54, 54, 1, P.WOOD[3])
	_stamp(im, roof)
	var posts := _lay(im)
	_post(posts, 4, 55, 4, 40, P.WOOD)
	_post(posts, 46, 55, 4, 40, P.WOOD)
	_stamp(im, posts)
	# drying rack with hanging cloth
	var rack := _lay(im)
	_post(rack, 52, 46, 3, 49, P.WOOD)
	_post(rack, 65, 46, 3, 49, P.WOOD)
	_stamp(im, rack)
	var pole := _lay(im)
	Px.rect(pole, 50, 46, 20, 2, P.WOOD[3])
	Px.rect(pole, 50, 47, 20, 1, P.WOOD[1])
	_stamp(im, pole)
	for c in [[52, 7, 30, P.CLOTH_TEAL], [59, 6, 22, P.WHEAT], [64, 5, 26, P.BERRY]]:
		var l := _lay(im)
		_hung_cloth(l, c[0], 48, c[1], c[2], c[3])
		_stamp(im, l)
	# wool basket + cloth bolts in front
	var wb := _lay(im)
	_berry_basket(wb, 4, 86, 14, 9, seed, P.WOOL)
	_stamp(im, wb)
	for b in [[22, 89, 16, 6, P.CLOTH_TEAL], [24, 84, 14, 6, P.CLOTH_CREAM], [40, 90, 12, 5, P.CLOTH_RED]]:
		var l := _lay(im)
		_bolt(l, b[0], b[1], b[2], b[3], b[4])
		_stamp(im, l)
	return im

## Mason: small stone hut under a slate roof, a sturdy bench with a block being dressed (mallet +
## chisel), a stack of finished blocks, chips on the ground.
static func _mason(seed: int) -> Image:
	var r := Px.rng(seed, 127)
	var im := _canvas(2, 2, R2)
	var wall := _lay(im)
	_masonry(wall, 8, 58, 40, 34, r, 5)
	Px.rect(wall, 8, 58, 40, 4, P.STONE[0])
	Px.rect(wall, 24, 70, 13, 22, P.STONE[3])
	Px.rect(wall, 26, 72, 9, 20, P.INK)
	Px.rect(wall, 26, 72, 9, 2, P.INK_SOFT)
	_window(wall, 12, 70, 6, 6)
	_stamp(im, wall)
	var roof := _lay(im)
	_shingles(roof, _pv([14, 24, 42, 24, 54, 61, 2, 61]), P.STONE, 2, 4, 6, seed + 17)
	Px.line(roof, 13, 25, 3, 60, P.STONE[4])
	Px.line(roof, 43, 25, 53, 60, P.STONE[0])
	Px.rect(roof, 2, 60, 52, 3, P.WOOD[1])
	Px.rect(roof, 2, 60, 52, 1, P.WOOD[3])
	_stamp(im, roof)
	var ridge := _lay(im)
	Px.rect(ridge, 13, 21, 30, 4, P.STONE[1])
	Px.rect(ridge, 13, 21, 30, 1, P.STONE[3])
	_stamp(im, ridge)
	# workbench with a block being dressed
	var blk := _lay(im)
	_stone_block(blk, 46, 64, 15, 12, 5)
	_stamp(im, blk)
	var bench := _lay(im)
	_box(bench, 40, 76, 28, 4, P.PLANK[3], P.PLANK[2], P.PLANK[1])
	_post(bench, 42, 80, 3, 15, P.WOOD)
	_post(bench, 63, 80, 3, 15, P.WOOD)
	Px.rect(bench, 45, 87, 18, 2, P.WOOD[2])
	_stamp(im, bench)
	var mal := _lay(im)
	Px.line(mal, 62, 66, 66, 73, P.WOOD[3], 2)
	_box(mal, 58, 61, 8, 6, P.WOOD[4], P.WOOD[3], P.WOOD[1])
	_stamp(im, mal)
	var chi := _lay(im)
	Px.line(chi, 55, 60, 52, 66, P.METAL[3], 1)
	Px.line(chi, 56, 60, 53, 66, P.METAL[1], 1)
	Px.rect(chi, 55, 57, 2, 3, P.WOOD[2])
	_stamp(im, chi)
	# finished blocks stacked in front (pyramid)
	for b in [[2, 84, 12, 11], [14, 84, 12, 11], [8, 74, 12, 11]]:
		var l := _lay(im)
		_stone_block(l, b[0], b[1], b[2], b[3], 4)
		_stamp(im, l)
	# chips
	for k in 9:
		var cx := 36 + Px.hash3(k, seed, 95) % 30
		var cy := 92 + Px.hash3(k, seed, 96) % 4
		Px.rect(im, cx, cy, 2, 1, P.STONE[4] if k % 2 else P.STONE[2])
	return im

## 3x3 construction site: like site/2x2, wider: three scaffold poles, two decks, planks + cut stone.
static func _site3(seed: int) -> Image:
	var r := Px.rng(seed, 112)
	var im := _canvas(3, 3, 30)             # 104 x 127, footprint rows 30..125
	_dirt_pad(im, 5, 40, 94, 86, seed)
	var obj := _lay(im)
	for p in [[7, 39], [94, 39]]:
		var l := _lay(im)
		_stake(l, p[0], p[1], 10)
		_stamp(obj, l)
	var sc := _lay(im)
	for px in [16, 50, 84]:
		_post(sc, px, 14, 3, 96, P.WOOD)
	Px.line(sc, 18, 106, 51, 44, P.WOOD[2], 2)
	Px.line(sc, 52, 106, 85, 44, P.WOOD[2], 2)
	Px.rect(sc, 13, 30, 78, 3, P.WOOD[2])
	Px.rect(sc, 13, 30, 78, 1, P.WOOD[3])
	_box(sc, 11, 50, 82, 4, P.PLANK[3], P.PLANK[2], P.PLANK[1])
	Px.rect(sc, 13, 74, 78, 3, P.WOOD[2])
	Px.rect(sc, 13, 74, 78, 1, P.WOOD[3])
	_box(sc, 11, 88, 82, 4, P.PLANK[3], P.PLANK[2], P.PLANK[1])
	for p in [[17, 31], [51, 31], [85, 31], [17, 75], [51, 75], [85, 75]]:
		Px.rect(sc, p[0] - 1, p[1], 3, 2, P.ROPE[1])
	_stamp(obj, sc)
	# started stone wall along the front
	var sw := _lay(im)
	_masonry(sw, 20, 102, 44, 10, r, 5)
	_stamp(obj, sw)
	for k in 3:
		var l := _lay(im)
		var x0 := 64 + (k % 2) * 3
		_box(l, x0, 116 - k * 3, 30, 3, P.PLANK[3], P.PLANK[2], P.PLANK[1])
		_stamp(obj, l)
	for b in [[8, 108, 12, 10], [12, 116, 13, 9]]:
		var l := _lay(im)
		_stone_block(l, b[0], b[1], b[2], b[3], 4)
		_stamp(obj, l)
	var cr := _lay(im)
	_crate_box(cr, 30, 112, 12, 11, 4, r)
	_stamp(obj, cr)
	for p in [[6, 113], [95, 113]]:
		var l := _lay(im)
		_stake(l, p[0], p[1], 10)
		_stamp(obj, l)
	Px.paste(im, obj, 0, 0)
	_rope(im, 9, 41, 95, 41, 3.0)
	_rope(im, 8, 41, 7, 115, 1.5)
	_rope(im, 97, 41, 97, 115, 1.5)
	_rope(im, 8, 115, 96, 115, 4.0)
	return im
