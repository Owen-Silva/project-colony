extends RefCounted
## Characters: colonist, hero, sheep, stalker. Every frame faces RIGHT (the game flips for left);
## no ground shadow is baked in (the scene adds one at the origin).
## Look: chunky, bright, big readable heads, bold 1 px INK silhouette (2 screen px at 2x),
## 3-4 tone cel shading lit from the top-left, warm hue-shifted ramps from palette.gd.
## Each part is drawn on its own full-cell layer and laid on with `_layer_on`, which draws a 1 px
## INK seam only where the part's edge crosses parts already painted (arm over body, head over
## tunic, near leg over far leg). Then ONE Px.outline(P.INK) pass for the silhouette. Swing smears
## and impact bursts are effects painted after the outline, on empty pixels only (never inked).
## People: 48x48 cell, origin (24, 42) = between the feet. Sheep 32x32 (16, 27). Stalker 40x40 (20, 35).

const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")

const CELL := 48
const ORIGIN := Vector2i(24, 42)
const SHEEP_CELL := 32
const SHEEP_ORIGIN := Vector2i(16, 27)
const STALK_CELL := 40
const STALK_ORIGIN := Vector2i(20, 35)
const FPS := 10.0
const CLEAR := Color(0, 0, 0, 0)

static func build(s, seed: int) -> void:
	_colonist(s)
	_hero(s)
	_sheep(s)
	_stalker(s)

# --- Shared helpers ---------------------------------------------------------------------------------

## Lay `part` (same size as `dst`) over `dst`. Where the part's outer edge touches pixels that are
## already painted, draw a 1 px `seam` so overlapping parts stay readable inside the silhouette.
static func _layer_on(dst: Image, part: Image, seam: Color = P.INK) -> void:
	var r := part.get_used_rect()
	if r.size.x <= 0 or r.size.y <= 0:
		return
	var w := part.get_width()
	var h := part.get_height()
	var w4 := w * 4
	var pd := part.get_data()
	var dd := dst.get_data()
	for y in range(maxi(r.position.y - 1, 0), mini(r.end.y + 1, h)):
		for x in range(maxi(r.position.x - 1, 0), mini(r.end.x + 1, w)):
			var i := (y * w + x) * 4 + 3
			if pd[i] > 127 or dd[i] < 128:
				continue
			if (x > 0 and pd[i - 4] > 127) or (x + 1 < w and pd[i + 4] > 127) \
					or (y > 0 and pd[i - w4] > 127) or (y + 1 < h and pd[i + w4] > 127):
				dst.set_pixel(x, y, seam)
	dst.blend_rect(part, r, r.position)

## Re-shade every opaque pixel of a layer as one pseudo-sphere (cx, cy, rx, ry), lit top-left:
## several shapes unioned on a layer then shade as ONE form (no pillow seams between them).
static func _shade_blob(im: Image, cx: float, cy: float, rx: float, ry: float, ramp: Array,
		lo: int, hi: int, flat: float = 0.35) -> void:
	var r := im.get_used_rect()
	var w := im.get_width()
	var d := im.get_data()
	var l := Px.LIGHT.normalized()
	var steps := hi - lo + 1
	for y in range(r.position.y, r.end.y):
		for x in range(r.position.x, r.end.x):
			if d[(y * w + x) * 4 + 3] < 128:
				continue
			var nx := (x + 0.5 - cx) / rx
			var ny := (y + 0.5 - cy) / ry
			var r2 := minf(nx * nx + ny * ny, 1.0)
			var n := Vector3(nx, ny, sqrt(1.0 - r2) + flat).normalized()
			var s := clampf((n.dot(l) + 0.15) / 1.15, 0.0, 0.999)
			im.set_pixel(x, y, ramp[clampi(lo + int(s * steps), lo, hi)])

## Darken the lower-right rim of a layer (pixels whose right or lower neighbour is empty).
static func _rim(im: Image, c: Color) -> void:
	var r := im.get_used_rect()
	var w := im.get_width()
	var h := im.get_height()
	var d := im.get_data()
	for y in range(r.position.y, r.end.y):
		for x in range(r.position.x, r.end.x):
			var i := (y * w + x) * 4 + 3
			if d[i] < 128:
				continue
			if (x + 1 < w and d[i + 4] < 128) or (y + 1 < h and d[i + w * 4] < 128):
				im.set_pixel(x, y, c)

## The one silhouette outline pass (cropped to the used area to keep the build fast).
static func _ink(im: Image) -> void:
	var r := im.get_used_rect().grow(1).intersection(Rect2i(Vector2i.ZERO, im.get_size()))
	if r.size.x <= 0 or r.size.y <= 0:
		return
	var sub := im.get_region(r)
	Px.outline(sub, P.INK)
	im.blit_rect(sub, Rect2i(Vector2i.ZERO, r.size), r.position)

static func _seg(im: Image, a: Vector2, b: Vector2, c: Color, w: int = 1) -> void:
	Px.line(im, roundi(a.x), roundi(a.y), roundi(b.x), roundi(b.y), c, w)

## Paint only on empty pixels (effects behind/around the inked sprite).
static func _fx_put(im: Image, x: int, y: int, c: Color) -> void:
	if Px.inside(im, x, y) and im.get_pixel(x, y).a < 0.5:
		Px.put(im, x, y, c)

static func _fx_seg(im: Image, a: Vector2, b: Vector2, c: Color) -> void:
	var n := maxi(int(ceil(a.distance_to(b))), 1)
	for k in n + 1:
		var p := a.lerp(b, float(k) / n)
		_fx_put(im, roundi(p.x), roundi(p.y), c)

## Swing smear: a crescent around `c`, angles in degrees (0 = right, +90 = down), from the thin
## tail `a0` to the thick head `a1` (a1 > a0, clockwise on screen). Bright rim, softer inside.
static func _smear(im: Image, c: Vector2, r_out: float, thick: float, a0: float, a1: float) -> void:
	var rim := P.WHITE
	var core := Color(P.METAL[4], 0.55)
	for y in range(floori(c.y - r_out) - 1, ceili(c.y + r_out) + 2):
		for x in range(floori(c.x - r_out) - 1, ceili(c.x + r_out) + 2):
			var v := Vector2(x + 0.5, y + 0.5) - c
			var r := v.length()
			if r > r_out or r < r_out - thick - 0.5:
				continue
			var ang := rad_to_deg(v.angle())
			while ang < a0:
				ang += 360.0
			if ang > a1:
				continue
			var t := (ang - a0) / (a1 - a0)
			var th := thick * (0.25 + 0.75 * t)
			if r < r_out - th:
				continue
			_fx_put(im, x, y, rim if r >= r_out - 1.6 else core)

## Impact burst: short bright dashes radiating from `p` (reads for wood chips and stone sparks).
static func _burst(im: Image, p: Vector2, big: bool) -> void:
	var dirs := [Vector2(1, -1), Vector2(1.3, 0.2), Vector2(0.4, 1.2), Vector2(-0.3, -1.3)]
	for d: Vector2 in dirs:
		var u := d.normalized()
		var a := p + u * 2.5
		var b := p + u * (7.0 if big else 5.0)
		_fx_seg(im, a, b, P.WHITE)
		_fx_seg(im, a + Vector2(0, 1), b + Vector2(0, 1), P.BRASS[3])

# --- Heads (18x18 / 20x20 layers; head centre lands on (cx + 0.5, 22.5 + head bob)) ---------------

static func _eyes(im: Image, x: int, y: int, blink: bool) -> void:
	if blink:
		Px.rect(im, x - 1, y + 1, 2, 1, P.SKIN[0])
		Px.rect(im, x + 2, y + 1, 2, 1, P.SKIN[0])
	else:
		Px.rect(im, x, y, 1, 2, P.INK)
		Px.rect(im, x + 3, y, 1, 2, P.INK)

static func _head_colonist(blink: bool) -> Image:
	var im := Px.img(20, 20)
	var cx := 9.5
	var cy := 11.5
	var ix := 9
	var iy := 11
	Px.shaded_ellipse(im, cx, cy, 8.0, 6.9, P.SKIN, 1, 3, false, 0.7)
	# ear
	Px.rect(im, ix - 2, iy + 1, 2, 2, P.SKIN[2])
	Px.rect(im, ix - 1, iy + 2, 1, 1, P.SKIN[1])
	# hair mop: covers the crown and the back of the head, face open at the front
	var hair := Px.img(20, 20)
	Px.shaded_ellipse(hair, cx - 0.6, cy - 1.2, 8.7, 7.2, P.HAIR, 0, 3, false, 0.35)
	hair.fill_rect(Rect2i(ix - 1, iy - 2, 13, 13), CLEAR)
	hair.fill_rect(Rect2i(0, iy + 5, 20, 10), CLEAR)
	hair.fill_rect(Rect2i(ix - 2, iy + 1, 2, 2), CLEAR)          # ear peeks out
	Px.rect(hair, ix + 1, iy - 2, 2, 2, P.HAIR[1])               # fringe locks over the brow
	Px.rect(hair, ix + 4, iy - 2, 3, 1, P.HAIR[2])
	Px.paste(im, hair, 0, 0)
	# cowlick on the crown + highlight streaks on the lit side
	Px.rect(im, ix - 2, iy - 9, 2, 1, P.HAIR[2])
	Px.rect(im, ix - 3, iy - 10, 2, 1, P.HAIR[2])
	Px.rect(im, ix - 5, iy - 6, 3, 1, P.HAIR[3])
	Px.rect(im, ix - 1, iy - 7, 3, 1, P.HAIR[3])
	Px.rect(im, ix - 6, iy - 2, 1, 3, P.HAIR[1])                 # part line behind the fringe
	# shadow of the fringe on the brow
	for x in range(ix - 1, ix + 9):
		var k := im.get_pixel(x, iy - 1)
		if k.is_equal_approx(P.SKIN[3]) or k.is_equal_approx(P.SKIN[2]):
			im.set_pixel(x, iy - 1, P.SKIN[1])
	_eyes(im, ix + 3, iy + 1, blink)
	# warm cheek
	Px.rect(im, ix + 6, iy + 3, 2, 1, P.SKIN[3].lerp(P.BERRY[3], 0.55))
	return im

static func _head_hero(blink: bool) -> Image:
	var im := Px.img(20, 20)
	var cx := 9.5
	var cy := 11.5
	var ix := 9
	var iy := 11
	Px.shaded_ellipse(im, cx, cy, 8.0, 6.9, P.SKIN, 1, 3, false, 0.7)
	# crimson crest sweeping back (behind the helmet)
	var crest := PackedVector2Array([Vector2(cx + 1.5, cy - 6), Vector2(cx + 1.0, cy - 9.8),
		Vector2(cx - 2.5, cy - 11.5), Vector2(cx - 7.5, cy - 10.8), Vector2(cx - 9.5, cy - 8),
		Vector2(cx - 9.5, cy - 4), Vector2(cx - 6.5, cy - 6), Vector2(cx - 2, cy - 5)])
	Px.poly(im, crest, P.CLOTH_RED[2])
	_seg(im, Vector2(cx - 6, cy - 10), Vector2(cx - 1, cy - 11), P.CLOTH_RED[3], 2)
	_seg(im, Vector2(cx - 8, cy - 7), Vector2(cx - 5, cy - 7), P.CLOTH_RED[1], 2)
	# helmet: grey steel dome + neck guard, wide face opening at the front
	var hm := Px.img(20, 20)
	Px.shaded_ellipse(hm, cx - 0.4, cy - 0.6, 8.7, 7.5, P.METAL, 1, 3, false, 0.3)
	hm.fill_rect(Rect2i(ix, iy - 1, 12, 12), CLEAR)
	hm.fill_rect(Rect2i(0, iy + 4, 20, 10), CLEAR)
	Px.paste(im, hm, 0, 0)
	Px.rect(im, ix - 4, iy - 6, 2, 1, P.METAL[4])            # specular glint
	# brow rim jutting forward, its shadow on the face
	Px.rect(im, ix - 8, iy - 2, 18, 1, P.METAL[3])
	Px.rect(im, ix, iy - 1, 9, 1, P.METAL[1])
	for x in range(ix, ix + 8):
		if im.get_pixel(x, iy).a > 0.5:
			im.set_pixel(x, iy, P.SKIN[1])
	Px.rect(im, ix - 1, iy - 1, 1, 5, P.METAL[1])            # rim edge of the face opening
	Px.rect(im, ix - 4, iy + 1, 2, 2, P.METAL[2])            # rivet on the cheek guard
	Px.rect(im, ix - 4, iy + 1, 1, 1, P.METAL[3])
	_eyes(im, ix + 3, iy + 1, blink)
	Px.rect(im, ix + 4, iy - 1, 2, 3, P.METAL[2])            # nose guard
	Px.rect(im, ix + 4, iy - 1, 1, 3, P.METAL[3])
	return im

# --- People ----------------------------------------------------------------------------------------

## One person frame. `who` = "colonist" | "hero"; `heads` = {"open": Image, "blink": Image}.
## Pose keys (all optional):
##   by: body bob (+down)  hb: head bob  lean: x lean  sq: 1 = squash (wider, 1 px shorter)
##   fl / bl: near / far leg [dx, lift]   fh / bh: near / far hand offset from the torso centre
##   tool: "" | "axe" | "sword"   ta: tool angle (deg, 0 = right, -90 = up)
##   back: near arm + tool go behind the head (wind-up)   blink   log: carry a log overhead
##   cape: cape flutter px (hero)   smear: [a0, a1, r, thick]   hit: impact burst at the tool head
static func _person(who: String, heads: Dictionary, q: Dictionary) -> Image:
	var hero := who == "hero"
	var cloth: Array = P.CLOTH_RED if hero else P.CLOTH_TEAL
	var im := Px.img(CELL, CELL)
	var by: int = q.get("by", 0)
	var hb: int = q.get("hb", by)
	var lean: int = q.get("lean", 0)
	var sq: int = q.get("sq", 0)
	var cx := 24.0 + lean
	var cy := 33.0 + by
	var c := Vector2(cx, cy)
	var fl: Array = q.get("fl", [0, 0])
	var bl: Array = q.get("bl", [0, 0])
	var fh: Vector2 = c + q.get("fh", Vector2(6, 2))
	var bh: Vector2 = c + q.get("bh", Vector2(-7, 2))
	var sf := Vector2(cx + 3.0, cy - 3.0)
	var sb := Vector2(cx - 3.5, cy - 3.0)
	var tool: String = q.get("tool", "")
	var ta: float = q.get("ta", 0.0)
	var back: bool = q.get("back", false)
	var L: Image
	if hero:
		L = Px.img(CELL, CELL)
		_cape(L, cx, cy, q.get("cape", 0))
		_layer_on(im, L)
	# far arm (behind everything else)
	L = Px.img(CELL, CELL)
	_arm(L, sb, bh, cloth[1], P.SKIN[1], P.SKIN[2], c + q["be"] if q.has("be") else null)
	if hero:
		Px.shaded_ellipse(L, sb.x - 1.5, sb.y - 0.5, 3.2, 2.6, P.METAL, 1, 3, false, 0.4)
	_layer_on(im, L)
	# legs: far, then near
	L = Px.img(CELL, CELL)
	_leg(L, 20 + bl[0], 37 + by, 41 - bl[1], P.LEATHER[0], P.LEATHER[1])
	_layer_on(im, L)
	L = Px.img(CELL, CELL)
	_leg(L, 25 + fl[0], 37 + by, 41 - fl[1], P.LEATHER[1], P.LEATHER[2])
	_layer_on(im, L)
	# torso
	L = Px.img(CELL, CELL)
	_torso(L, cx, cy, sq, cloth, hero)
	_layer_on(im, L)
	if back:
		_near_arm(im, who, cloth, sf, fh, tool, ta, c + q["fe"] if q.has("fe") else null)
	# head
	var head: Image = heads["blink" if q.get("blink", false) else "open"]
	L = Px.img(CELL, CELL)
	var hw := head.get_width()
	L.blit_rect(head, Rect2i(Vector2i.ZERO, head.get_size()), Vector2i(int(cx) - (hw / 2 - 1), 12 + hb - (hw - 18) / 2))
	_layer_on(im, L)
	if q.get("log", false):
		L = Px.img(CELL, CELL)
		_log(L, cx, 11.0 + q.get("lb", by))
		_layer_on(im, L)
	if not back:
		_near_arm(im, who, cloth, sf, fh, tool, ta, c + q["fe"] if q.has("fe") else null)
	_ink(im)
	var sm: Array = q.get("smear", [])
	if not sm.is_empty():
		_smear(im, sf, sm[2], sm[3], sm[0], sm[1])
	if q.get("hit", false):
		var u := Vector2.from_angle(deg_to_rad(ta))
		_burst(im, fh + u * 9.0 - u.orthogonal() * 5.5, true)
	return im

static func _near_arm(im: Image, who: String, cloth: Array, sf: Vector2, fh: Vector2, tool: String, ta: float, elbow) -> void:
	var L: Image
	if tool != "":
		L = Px.img(CELL, CELL)
		_tool(L, tool, fh, ta)
		_layer_on(im, L)
	L = Px.img(CELL, CELL)
	_arm(L, sf, fh, cloth[2], P.SKIN[2], P.SKIN[3], elbow)
	_layer_on(im, L)

static func _arm(im: Image, s: Vector2, h: Vector2, sleeve: Color, skin: Color, skin_hi: Color, elbow = null) -> void:
	if elbow != null:
		_seg(im, s, elbow, sleeve, 2)
		_seg(im, elbow, h, sleeve, 2)
	else:
		_seg(im, s, h, sleeve, 2)
	var hx := roundi(h.x)
	var hy := roundi(h.y)
	Px.rect(im, hx - 1, hy - 1, 3, 3, skin)
	Px.rect(im, hx - 1, hy - 1, 2, 1, skin_hi)

static func _leg(im: Image, x: int, top: int, bottom: int, base: Color, hi: Color) -> void:
	Px.rect(im, x, top, 3, bottom - top + 1, base)
	Px.rect(im, x, top, 1, bottom - top - 1, hi)
	Px.rect(im, x, bottom - 1, 4, 2, base)                  # boot, toe forward
	Px.rect(im, x, bottom - 1, 2, 1, hi)

static func _torso(im: Image, cx: float, cy: float, sq: int, cloth: Array, hero: bool) -> void:
	Px.shaded_ellipse(im, cx, cy, 7.5 + sq * 0.6, 6.0 - sq * 0.5, cloth, 1, 3, false, 0.6)
	_rim(im, cloth[0])
	var ix := int(cx)
	var iy := int(cy) + 1
	for x in range(ix - 8, ix + 9):
		Px.tint(im, x, iy, P.LEATHER[2])
		Px.tint(im, x, iy + 1, P.LEATHER[1])
	Px.rect(im, ix + 1, iy, 2, 2, P.BRASS[2])
	Px.rect(im, ix + 1, iy, 1, 1, P.BRASS[3])
	if hero:
		# tabard trim down the front
		for y in range(int(cy) - 4, iy):
			Px.tint(im, ix + 3, y, P.BRASS[2])
	else:
		# rolled collar at the neck
		Px.rect(im, ix - 2, int(cy) - 5, 5, 1, cloth[3])

static func _cape(im: Image, cx: float, cy: float, f: int) -> void:
	var pts := PackedVector2Array([Vector2(cx - 3, cy - 6), Vector2(cx + 1, cy - 6), Vector2(cx, cy + 5),
		Vector2(cx - 5 - f, cy + 7), Vector2(cx - 8 - f, cy + 5), Vector2(cx - 7, cy - 1)])
	Px.poly(im, pts, P.CLOTH_RED[1])
	_seg(im, Vector2(cx - 7, cy - 1), Vector2(cx - 3, cy - 5), P.CLOTH_RED[2], 2)
	_seg(im, Vector2(cx - 4, cy - 2), Vector2(cx - 6 - f, cy + 5), P.CLOTH_RED[0], 1)

static func _log(im: Image, cx: float, y: float) -> void:
	var x0 := int(cx) - 10
	var iy := int(y)
	Px.rect(im, x0 + 1, iy, 18, 5, P.WOOD[2])
	Px.rect(im, x0, iy + 1, 1, 3, P.WOOD[1])
	Px.rect(im, x0 + 1, iy, 17, 1, P.WOOD[3])
	Px.rect(im, x0 + 1, iy + 4, 17, 1, P.WOOD[1])
	Px.rect(im, x0 + 4, iy + 2, 3, 1, P.WOOD[1])             # bark marks
	Px.rect(im, x0 + 11, iy + 1, 2, 1, P.WOOD[1])
	Px.shaded_ellipse(im, x0 + 19.5, iy + 2.5, 2.2, 2.8, P.PLANK, 2, 3, false, 0.8)   # end grain
	Px.rect(im, x0 + 19, iy + 2, 1, 1, P.PLANK[1])

static func _tool(im: Image, kind: String, h: Vector2, deg: float) -> void:
	var u := Vector2.from_angle(deg_to_rad(deg))
	var v := u.orthogonal() * -1.0       # side the swing moves toward (clockwise)
	if kind == "axe":
		_seg(im, h - u * 2.0, h + u * 10.0, P.WOOD[2], 2)
		var e := h + u * 9.0
		var head := PackedVector2Array([e - u * 1.5 - v * 1.5, e + u * 1.5 - v * 1.5,
			e + u * 3.0 + v * 4.5, e - u * 3.0 + v * 4.5])
		Px.poly(im, head, P.METAL[2])
		_seg(im, e - u * 1.0 - v * 1.0, e + u * 1.0 - v * 1.0, P.METAL[1], 1)
		_seg(im, e - u * 2.5 + v * 4.0, e + u * 2.5 + v * 4.0, P.METAL[4], 1)
	elif kind == "sword":
		var g := h + u * 2.0
		var blade := PackedVector2Array([g + u * 0.5 - v * 1.3, g + u * 10.5 - v * 1.3, g + u * 13.0,
			g + u * 10.5 + v * 1.3, g + u * 0.5 + v * 1.3])
		Px.poly(im, blade, P.METAL[3])
		_seg(im, g + u * 1.0 - v * 0.6, g + u * 10.5 - v * 0.6, P.METAL[4], 1)
		_seg(im, g + u * 1.5 + v * 0.9, g + u * 10.0 + v * 0.9, P.METAL[2], 1)
		_seg(im, g - v * 2.6, g + v * 2.6, P.BRASS[2], 2)
		_seg(im, h - u * 2.0, h + u * 1.0, P.LEATHER[1], 2)
		var pm := h - u * 3.0
		Px.rect(im, roundi(pm.x) - 1, roundi(pm.y) - 1, 2, 2, P.BRASS[3])

# --- Person animations -----------------------------------------------------------------------------

# Walk cycle (6 frames, two steps): near / far leg [dx, lift], body bob, arm swing.
const WALK_FL := [[2, 0], [1, 0], [0, 0], [-2, 0], [-1, 1], [0, 2]]
const WALK_BL := [[-2, 0], [-1, 1], [0, 2], [2, 0], [1, 0], [0, 0]]
const WALK_BY := [0, 1, -1, 0, 1, -1]
const WALK_HB := [-1, 0, 1, -1, 0, 1]     # head lags the body by a frame (overlap, squash/stretch)
const WALK_SW := [-1, -1, 0, 1, 1, 0]     # near-hand swing (opposite the near leg)
const IDLE_BY := [0, 0, 1, 1, 0, 0]
const IDLE_HB := [0, 0, 0, 1, 1, 0]

static func _walk_pose(i: int) -> Dictionary:
	var sw: int = WALK_SW[i]
	return {"fl": WALK_FL[i], "bl": WALK_BL[i], "by": WALK_BY[i], "hb": WALK_HB[i],
		"fh": Vector2(6 + sw, 2 - maxi(sw, 0)), "bh": Vector2(-7 - sw, 2 - maxi(-sw, 0))}

static func _frames(who: String, heads: Dictionary, poses: Array) -> Array[Image]:
	var out: Array[Image] = []
	for q: Dictionary in poses:
		out.append(_person(who, heads, q))
	return out

static func _colonist(s) -> void:
	var heads := {"open": _head_colonist(false), "blink": _head_colonist(true)}
	var poses: Array = []
	for i in 6:
		poses.append({"by": IDLE_BY[i], "hb": IDLE_HB[i], "blink": i == 4})
	s.add_anim("colonist/idle", _frames("colonist", heads, poses), FPS, true, ORIGIN)
	poses = []
	for i in 6:
		poses.append(_walk_pose(i))
	s.add_anim("colonist/walk", _frames("colonist", heads, poses), FPS, true, ORIGIN)
	# chop / mine: ready -> big wind-up -> swing (smear) -> impact (squash, burst) -> recover
	poses = [
		{"tool": "axe", "ta": -45.0, "fh": Vector2(6, -1)},
		{"tool": "axe", "ta": -155.0, "fh": Vector2(-2, -12), "by": -1, "hb": -1, "lean": -1, "back": true,
			"bh": Vector2(-5, -1)},
		{"tool": "axe", "ta": -60.0, "fh": Vector2(6, -8), "lean": 1, "smear": [-165.0, -62.0, 19.0, 5.0]},
		{"tool": "axe", "ta": 15.0, "fh": Vector2(7, -1), "lean": 2, "by": 1, "hb": 1, "sq": 1, "hit": true,
			"fl": [1, 0], "bl": [-1, 0]},
		{"tool": "axe", "ta": 5.0, "fh": Vector2(6, 0), "lean": 1, "hb": 1},
		{"tool": "axe", "ta": -25.0, "fh": Vector2(4, -2)},
	]
	s.add_anim("colonist/chop", _frames("colonist", heads, poses), FPS, true, ORIGIN)
	# carry: walking with a log balanced overhead, elbows out
	poses = []
	for i in 6:
		var q := _walk_pose(i)
		q["fh"] = Vector2(8, -17); q["fe"] = Vector2(10, -7)
		q["bh"] = Vector2(-9, -17); q["be"] = Vector2(-11, -7)
		q["log"] = true
		q["lb"] = WALK_HB[i]
		poses.append(q)
	s.add_anim("colonist/carry", _frames("colonist", heads, poses), FPS, true, ORIGIN)

static func _hero(s) -> void:
	var heads := {"open": _head_hero(false), "blink": _head_hero(true)}
	var poses: Array = []
	var cape_idle := [0, 0, 1, 1, 1, 0]
	for i in 6:
		poses.append({"by": IDLE_BY[i], "hb": IDLE_HB[i], "blink": i == 4, "tool": "sword",
			"ta": -70.0 + IDLE_BY[i] * 4.0, "fh": Vector2(6, 1), "cape": cape_idle[i]})
	s.add_anim("hero/idle", _frames("hero", heads, poses), FPS, true, ORIGIN)
	poses = []
	var cape_walk := [2, 3, 2, 2, 3, 2]
	for i in 6:
		var q := _walk_pose(i)
		q["tool"] = "sword"
		q["ta"] = -62.0 + WALK_BY[i] * 5.0
		q["fh"] = Vector2(6 + WALK_SW[i] / 2, 1)
		q["cape"] = cape_walk[i]
		poses.append(q)
	s.add_anim("hero/walk", _frames("hero", heads, poses), FPS, true, ORIGIN)
	# attack: ready -> wind-up behind the head -> swing (big smear) -> follow-through (smear tail)
	poses = [
		{"tool": "sword", "ta": -60.0, "fh": Vector2(6, 1), "cape": 0},
		{"tool": "sword", "ta": -165.0, "fh": Vector2(-1, -12), "lean": -1, "by": -1, "hb": -1, "back": true,
			"bh": Vector2(-5, -1), "cape": 0},
		{"tool": "sword", "ta": -15.0, "fh": Vector2(7, -5), "lean": 2, "smear": [-170.0, -18.0, 20.0, 5.0],
			"cape": 3, "fl": [1, 0], "bl": [-2, 0]},
		{"tool": "sword", "ta": 25.0, "fh": Vector2(7, 1), "lean": 2, "by": 1, "hb": 1, "sq": 1,
			"smear": [-80.0, 22.0, 17.5, 3.0], "cape": 3, "fl": [1, 0], "bl": [-2, 0]},
		{"tool": "sword", "ta": 15.0, "fh": Vector2(6, 1), "lean": 1, "cape": 2},
		{"tool": "sword", "ta": -30.0, "fh": Vector2(6, 1), "cape": 1},
	]
	s.add_anim("hero/attack", _frames("hero", heads, poses), FPS, true, ORIGIN)

# --- Sheep (32x32, origin (16, 27)) ----------------------------------------------------------------

# Wool cloud = union of puffs [x, y, r]; each pixel is shaded by its own puff's normal blended with
# the whole body's, so the scallops read without pillow shading.
const PUFFS := [[8.0, 13.5, 4.5], [13.5, 11.8, 5.0], [19.0, 12.8, 4.5], [7.0, 18.0, 4.0],
	[12.5, 18.5, 5.0], [18.0, 18.5, 4.6], [21.8, 15.6, 3.8], [10.8, 9.2, 2.6], [16.8, 8.8, 2.6],
	[4.0, 15.2, 2.6], [5.2, 10.8, 2.4], [22.0, 11.0, 2.4]]

static func _wool(im: Image, ox: float, oy: float, grow: float) -> void:
	var l := Px.LIGHT.normalized()
	for y in range(int(6 + oy - 1), int(24 + oy + 2)):
		for x in range(1, 28):
			var best := -1.0
			var bn := Vector2.ZERO
			for p: Array in PUFFS:
				var d: Vector2 = Vector2(x + 0.5 - p[0] - ox, y + 0.5 - p[1] - oy) / (p[2] + grow)
				var k := 1.0 - d.length_squared()
				if k > best:
					best = k
					bn = d
			if best < 0.0:
				continue
			var g := Vector2((x + 0.5 - 14.0 - ox) / 12.0, (y + 0.5 - 15.5 - oy) / 8.5)
			var n2 := bn * 0.8 + g * 0.5
			var n := Vector3(n2.x, n2.y, sqrt(maxf(0.0, 1.0 - minf(n2.length_squared(), 1.0))) + 0.3).normalized()
			var s := clampf((n.dot(l) + 0.15) / 1.15, 0.0, 0.999)
			var t := int(s * 3.0)
			if t == 0 and g.y > 0.55 and g.x > -0.2:
				im.set_pixel(x, y, P.WOOL[0])      # deepest belly shadow, lower right
			else:
				im.set_pixel(x, y, P.WOOL[1 + t])

## q: by (body bob), grow (breath), legs [[dx, lift] x4: far back, far front, near back, near front],
## hx/hy head centre, down (grazing), chew (0/1), grass, blink, ear (0 rest, 1 flicked up)
static func _sheep_frame(q: Dictionary) -> Image:
	var im := Px.img(SHEEP_CELL, SHEEP_CELL)
	var by: int = q.get("by", 0)
	var legs: Array = q.get("legs", [[0, 0], [0, 0], [0, 0], [0, 0]])
	var lx := [6, 17, 9, 20]
	var L: Image
	for k in 4:
		L = Px.img(SHEEP_CELL, SHEEP_CELL)
		var x: int = lx[k] + legs[k][0]
		var top := 20 + by
		var bottom: int = 26 - legs[k][1]
		var near := k >= 2
		Px.rect(L, x, top, 2, bottom - top + 1, P.SHEEP_FACE[1] if near else P.SHEEP_FACE[0])
		if near:
			Px.rect(L, x, top, 1, bottom - top, P.SHEEP_FACE[2])
		_layer_on(im, L)
	L = Px.img(SHEEP_CELL, SHEEP_CELL)
	_wool(L, 0.0, by, q.get("grow", 0.0))
	_layer_on(im, L)
	var down: bool = q.get("down", false)
	var hx: float = q.get("hx", 24.0)
	var hy: float = q.get("hy", 16.5) + by
	var ix := int(hx)
	var iy := int(hy)
	# ear (behind the head): droops back, flicks up
	L = Px.img(SHEEP_CELL, SHEEP_CELL)
	if q.get("ear", 0) == 1:
		Px.rect(L, ix - 5, iy - 3, 3, 2, P.SHEEP_FACE[1])
		Px.rect(L, ix - 5, iy - 3, 2, 1, P.SHEEP_FACE[2])
	else:
		Px.rect(L, ix - 5, iy - 1, 3, 2, P.SHEEP_FACE[1])
		Px.rect(L, ix - 5, iy - 1, 2, 1, P.SHEEP_FACE[2])
	_layer_on(im, L)
	# head: skull + muzzle, wool tuft on the crown
	L = Px.img(SHEEP_CELL, SHEEP_CELL)
	var chew: int = q.get("chew", 0)
	Px.shaded_ellipse(L, hx, hy, 3.8, 3.4, P.SHEEP_FACE, 0, 2, false, 0.6)
	var mz := Vector2(hx + 1.4, hy + 2.8 + chew) if down else Vector2(hx + 2.4, hy + 1.6)
	Px.shaded_ellipse(L, mz.x, mz.y, 2.7, 2.3, P.SHEEP_FACE, 0, 2, false, 0.6)
	Px.shaded_ellipse(L, hx - 1.2, hy - 3.2, 3.0, 2.2, P.WOOL, 1, 3, false, 0.6)
	if q.get("blink", false):
		Px.rect(L, ix + 1, iy, 2, 1, P.SHEEP_FACE[0])
	else:
		Px.rect(L, ix + 1, iy - 1, 1, 2, P.WOOL[2])
		Px.rect(L, ix + 2, iy - 1, 1, 2, P.INK)
	if q.get("grass", false):
		_seg(L, mz + Vector2(2, 0), mz + Vector2(4, -2), P.GRASS[3], 1)
		_seg(L, mz + Vector2(2, 1), mz + Vector2(4, 1), P.GRASS[2], 1)
	_layer_on(im, L)
	_ink(im)
	return im

static func _sheep(s) -> void:
	var fr: Array[Image] = []
	var grow := [0.0, 0.0, 0.45, 0.45, 0.0, 0.0]
	for i in 6:
		fr.append(_sheep_frame({"grow": grow[i], "blink": i == 4, "ear": 1 if i == 1 or i == 2 else 0,
			"hy": 16.5 + (1.0 if i == 3 else 0.0)}))
	s.add_anim("sheep/idle", fr, FPS, true, SHEEP_ORIGIN)
	fr = []
	var chew := [0, 1, 0, 1, 0, 0]
	for i in 6:
		fr.append(_sheep_frame({"down": true, "hx": 25.0, "hy": 21.0, "chew": chew[i], "grass": i < 4,
			"grow": 0.45 if i >= 3 else 0.0, "ear": 1 if i == 5 else 0}))
	s.add_anim("sheep/graze", fr, FPS, true, SHEEP_ORIGIN)
	fr = []
	# diagonal pairs: (far back + near front) vs (far front + near back)
	var adx := [1, 0, -1, -1, 0, 1]
	var alift := [0, 0, 0, 0, 1, 0]
	var bdx := [-1, 0, 1, 1, 0, -1]
	var blift := [0, 1, 0, 0, 0, 0]
	var bob := [0, -1, 0, 0, -1, 0]
	var hbob := [0.0, 0.0, -1.0, 0.0, 0.0, -1.0]
	for i in 6:
		var a := [adx[i], alift[i]]
		var b := [bdx[i], blift[i]]
		fr.append(_sheep_frame({"by": bob[i], "legs": [a, b, b, a], "hy": 16.5 + hbob[i] - bob[i]}))
	s.add_anim("sheep/walk", fr, FPS, true, SHEEP_ORIGIN)

# --- Stalker (40x40, origin (20, 35)) --------------------------------------------------------------

static func _claw_arm(im: Image, s: Vector2, h: Vector2, base: Color) -> void:
	_seg(im, s, h, base, 2)
	var hx := roundi(h.x)
	var hy := roundi(h.y)
	Px.rect(im, hx - 1, hy - 1, 3, 2, base)
	_seg(im, Vector2(hx + 1, hy + 1), Vector2(hx + 3, hy + 3), P.WOOL[1], 1)
	_seg(im, Vector2(hx, hy + 1), Vector2(hx, hy + 3), P.WOOL[1], 1)
	_seg(im, Vector2(hx - 1, hy + 1), Vector2(hx - 2, hy + 3), P.WOOL[0], 1)

## q: by, hb, br (breath grow), fl / bl near / far leg [dx, lift], arm / farm (hand swing dx),
## tail (tip sway px), squint, glow (eye glow alpha)
static func _stalker_frame(q: Dictionary) -> Image:
	var im := Px.img(STALK_CELL, STALK_CELL)
	var by: int = q.get("by", 0)
	var hb: int = q.get("hb", by)
	var br: float = q.get("br", 0.0)
	var fl: Array = q.get("fl", [0, 0])
	var bl: Array = q.get("bl", [0, 0])
	var R: Array = P.STALKER
	var L := Px.img(STALK_CELL, STALK_CELL)
	# tattered tail wisps
	var tw: int = q.get("tail", 0)
	Px.poly(L, PackedVector2Array([Vector2(13, 19 + by), Vector2(12, 27 + by), Vector2(4 + tw, 31),
		Vector2(7 + tw, 27.5), Vector2(2 + tw, 26), Vector2(6 + tw, 23), Vector2(4 + tw, 19), Vector2(9, 20 + by)]), R[1])
	_seg(L, Vector2(11, 22 + by), Vector2(6 + tw, 28), R[0], 1)
	_layer_on(im, L)
	# far arm
	L = Px.img(STALK_CELL, STALK_CELL)
	_claw_arm(L, Vector2(16, 21 + by), Vector2(14 + q.get("farm", 0), 30 + by / 2), R[0])
	_layer_on(im, L)
	# legs
	for k in 2:
		L = Px.img(STALK_CELL, STALK_CELL)
		var g: Array = bl if k == 0 else fl
		var x: int = (14 if k == 0 else 20) + g[0]
		var top := 26 + by
		var bottom: int = 34 - g[1]
		Px.rect(L, x, top, 3, bottom - top + 1, R[k])
		Px.rect(L, x, top, 1, bottom - top - 1, R[k + 1])
		Px.rect(L, x, bottom - 1, 4, 2, R[k])
		Px.rect(L, x + 4, bottom, 1, 1, P.WOOL[1])          # toe claw
		_layer_on(im, L)
	# back spikes (own layer so the body's seam defines them), then the hunched body + shoulder hump
	L = Px.img(STALK_CELL, STALK_CELL)
	for sp in [[12, 18, 5], [16, 14.5, 6], [21, 12.5, 5]]:
		Px.poly(L, PackedVector2Array([Vector2(sp[0] - 2.5, sp[1] + 3 + by), Vector2(sp[0] + 2.5, sp[1] + 2 + by),
			Vector2(sp[0] - 2.5, sp[1] - sp[2] + by)]), R[2])
		_seg(L, Vector2(sp[0] - 2, sp[1] + 2 + by), Vector2(sp[0] - 2, sp[1] - sp[2] + 2 + by), R[3], 1)
	_layer_on(im, L)
	L = Px.img(STALK_CELL, STALK_CELL)
	Px.ellipse(L, 18.5, 23.0 + by, 8.5 + br, 6.8 + br, R[1])
	Px.ellipse(L, 21.5, 18.5 + by, 6.5 + br, 5.5 + br, R[1])
	_shade_blob(L, 19.0, 20.5 + by, 10.5, 9.5, R, 0, 3, 0.3)
	_layer_on(im, L)
	# head jutting forward: horns, grin, glowing eyes
	L = Px.img(STALK_CELL, STALK_CELL)
	var hx := 28.5
	var hy := 20.0 + hb
	var ix := int(hx)
	var iy := int(hy)
	Px.poly(L, PackedVector2Array([Vector2(hx - 3, hy - 2), Vector2(hx - 7, hy - 7), Vector2(hx, hy - 3.5)]), R[2])
	Px.shaded_ellipse(L, hx, hy, 5.2, 4.3, R, 0, 3, false, 0.35)
	Px.rect(L, ix - 1, iy + 2, 6, 1, R[0])                  # mouth
	Px.rect(L, ix + 1, iy + 3, 1, 2, P.WOOL[2])              # fangs
	Px.rect(L, ix + 4, iy + 3, 1, 2, P.WOOL[2])
	var eyes := [Vector2i(ix - 1, iy - 1), Vector2i(ix + 2, iy - 1)]
	for e: Vector2i in eyes:
		if q.get("squint", false):
			Px.rect(L, e.x, e.y + 1, 2, 1, P.EYE_GLOW)
		else:
			Px.rect(L, e.x, e.y, 2, 2, P.EYE_GLOW)
			Px.rect(L, e.x, e.y, 1, 1, P.WHITE)
		Px.rect(L, e.x - 1, e.y - 1, 2, 1, R[0])            # slanted brow
	_layer_on(im, L)
	# near arm, long, claws forward
	L = Px.img(STALK_CELL, STALK_CELL)
	_claw_arm(L, Vector2(23, 22 + by), Vector2(27 + q.get("arm", 0), 30 + by / 2), R[1])
	_layer_on(im, L)
	_ink(im)
	# eye glow halo (effect, after the outline)
	var ga: float = q.get("glow", 0.28)
	for e: Vector2i in eyes:
		for y in range(e.y - 2, e.y + 4):
			for x in range(e.x - 2, e.x + 4):
				var d := Vector2(x - e.x - 0.5, y - e.y - 0.5).length()
				if d > 1.2 and d < 2.9 and im.get_pixel(x, y).r < 0.6:
					Px.put(im, x, y, Color(P.EYE_GLOW, ga))
	return im

static func _stalker(s) -> void:
	var fr: Array[Image] = []
	var by := [0, 0, 1, 1, 0, 0]
	var tail := [0, 1, 1, 0, -1, -1]
	var glow := [0.22, 0.28, 0.36, 0.36, 0.28, 0.22]
	for i in 6:
		fr.append(_stalker_frame({"by": by[i], "hb": IDLE_HB[i], "br": 0.4 if by[i] == 1 else 0.0,
			"tail": tail[i], "arm": by[i], "squint": i == 4, "glow": glow[i]}))
	s.add_anim("stalker/idle", fr, FPS, true, STALK_ORIGIN)
	fr = []
	for i in 6:
		var sw: int = WALK_SW[i]
		fr.append(_stalker_frame({"fl": WALK_FL[i], "bl": WALK_BL[i], "by": maxi(WALK_BY[i], 0),
			"hb": maxi(WALK_HB[i], 0), "arm": sw, "farm": -sw, "tail": [1, 0, -1, 1, 0, -1][i]}))
	s.add_anim("stalker/walk", fr, FPS, true, STALK_ORIGIN)
