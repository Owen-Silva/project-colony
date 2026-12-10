extends RefCounted
## Army beasts (lane army-beasts): the knight rider, the bandit rider, the brute, the swarmer and the two
## turrets. Same frame contract as army_units.gd: 48x48 RGBA8 frames facing right, ground point (24, 42)
## (feet on row 41, ink on row 42, nothing below row 44); anims idle x2, walk x4, attack x3, down x1.
## KEY pixels (r 255, g 0, b 200/210/220/230) are team-colour shades 0..3, swapped in at load time.
## Frame pipeline: parts layered with C._layer_on (ink seams), ONE C._ink per frame, then effects on
## empty pixels only (C._fx_put / _fx_seg / _smear / _burst, _puff, _bolt).

const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")
const C = preload("res://game/art/recipes/characters.gd")

const CELL := 48
const ORIGIN := Vector2i(24, 42)
const CLEAR := Color(0, 0, 0, 0)
const KEY := [Color(1, 0, 200.25 / 255.0), Color(1, 0, 210.25 / 255.0), Color(1, 0, 220.25 / 255.0),
	Color(1, 0, 230.25 / 255.0)]
const KINDS := ["rider", "bandit_rider", "brute", "swarmer", "gun_turret", "arc_turret"]

# Horse gait (dx, lift) per phase; phase = (step + leg) % 4 with legs front near, front far, hind near, hind far.
const GAIT_F := [[4, 1], [1, 0], [-3, 0], [-2, 4]]
const GAIT_H := [[3, 0], [0, 0], [-4, 1], [2, 4]]
const STAND_DX := [1, -1, -1, 1]
const HIPS := [Vector2(30, 31), Vector2(28, 30.5), Vector2(16, 31), Vector2(14, 30.5)]
const HORSE_BY := [0, -1, 0, -1]
const HORSE_HB := [1, 0, -1, 0]
const ZIG := [0, 1, 2, 1]
const RAG := [0, 2, 1, 3, 1, 0, 2, 3, 1]
# Rider attack poses: [hand, weapon angle (deg), torso lean].
const KNIGHT_ATK := [[Vector2(25, 21), -30.0, 0.0], [Vector2(28, 22), 0.0, 1.0], [Vector2(29, 22), 0.0, 1.0]]
const BANDIT_ATK := [[Vector2(18, 12), -150.0, -1.0], [Vector2(28, 16), -25.0, 1.0], [Vector2(29, 24), 35.0, 2.0]]

static func frames(kind: String) -> Dictionary:
	if not KINDS.has(kind):
		return {}
	match kind:
		"rider":
			return _mount_frames(false)
		"bandit_rider":
			return _mount_frames(true)
		"brute":
			return _brute_frames()
		"swarmer":
			return _swarmer_frames()
		"gun_turret":
			return _gun_frames()
		"arc_turret":
			return _arc_frames()
	return {}

# --- Shared helpers ----------------------------------------------------------------------------------

static func _layer() -> Image:
	return Px.img(CELL, CELL)

static func _pack(idle: Array, walk: Array, atk: Array, down: Image) -> Dictionary:
	return {"idle": _typed(idle), "walk": _typed(walk), "attack": _typed(atk), "down": _typed([down])}

static func _typed(a: Array) -> Array[Image]:
	var t: Array[Image] = []
	for im: Image in a:
		t.append(im)
	return t

## Keep rows 45..47 empty (effects may dip into the ground band, never below it).
static func _clip(im: Image) -> void:
	im.fill_rect(Rect2i(0, 45, CELL, CELL - 45), CLEAR)

## Smoke on empty pixels: CANVAS[3] on the lit (top-left) side, [2] in the middle, [1] lower right.
static func _puff(im: Image, c: Vector2, r: float) -> void:
	for y in range(floori(c.y - r), ceili(c.y + r) + 1):
		if y > 44:
			continue
		for x in range(floori(c.x - r), ceili(c.x + r) + 1):
			var v := Vector2(x + 0.5, y + 0.5) - c
			if v.length() > r:
				continue
			var s := (v.x + v.y) / maxf(r, 0.5)
			var col: Color = P.CANVAS[2]
			if s < -0.45:
				col = P.CANVAS[3]
			elif s > 0.55:
				col = P.CANVAS[1]
			C._fx_put(im, x, y, col)

## Lightning on empty pixels: the WHITE core first, then a WATER[4] glow above/left and WATER[3] below/right.
static func _bolt(im: Image, pts: PackedVector2Array) -> void:
	for i in pts.size() - 1:
		C._fx_seg(im, pts[i], pts[i + 1], P.WHITE)
	for i in pts.size() - 1:
		C._fx_seg(im, pts[i] + Vector2(0, -1), pts[i + 1] + Vector2(0, -1), P.WATER[4])
		C._fx_seg(im, pts[i] + Vector2(-1, 0), pts[i + 1] + Vector2(-1, 0), P.WATER[4])
		C._fx_seg(im, pts[i] + Vector2(0, 1), pts[i + 1] + Vector2(0, 1), P.WATER[3])
		C._fx_seg(im, pts[i] + Vector2(1, 0), pts[i + 1] + Vector2(1, 0), P.WATER[3])

## Stone courses on a shaded stone layer: STONE[1] mortar every 4 rows, vertical joints staggered per course.
static func _masonry(S: Image, top: int, bot: int) -> void:
	for y in range(top, bot + 1):
		var row := y - top
		if row % 4 == 3:
			for x in CELL:
				Px.tint(S, x, y, P.STONE[1])
		else:
			var off := 2 if (row / 4) % 2 == 0 else 5
			for x in range(off, CELL, 6):
				Px.tint(S, x, y, P.STONE[1])

## Scimitar held at `h`, pointing `deg` (0 = right, -90 = up): LEATHER grip, BRASS guard, a METAL blade
## that curves back toward its spine. Returns the tip.
static func _scimitar(L: Image, h: Vector2, deg: float) -> Vector2:
	var u := Vector2.from_angle(deg_to_rad(deg))
	var n := Vector2(u.y, -u.x)
	C._seg(L, h - u * 2.5, h + u * 1.0, P.LEATHER[2], 2)
	var prev := h + u * 3.0
	var pts: Array[Vector2] = [prev]
	for i in range(1, 12):
		var t := float(i)
		var p := h + u * (3.0 + t) + n * (0.035 * t * t)
		C._seg(L, prev, p, P.METAL[3], 2)
		pts.append(p)
		prev = p
	for p: Vector2 in pts:
		Px.put(L, roundi(p.x), roundi(p.y), P.METAL[4])
	C._seg(L, h + u * 2.0 + n * 2.0, h + u * 2.0 - n * 2.0, P.BRASS[3], 1)
	return prev

## Lance held at `h`: wooden pole from h - u*9 to h + u*14, METAL point to h + u*17, a KEY swallowtail
## pennon flying back from behind the point, a METAL vamplate over the hand. Returns the tip.
static func _lance(L: Image, h: Vector2, deg: float, fl: int) -> Vector2:
	var u := Vector2.from_angle(deg_to_rad(deg))
	var n := Vector2(u.y, -u.x)
	var tip := h + u * 17.0
	Px.poly(L, PackedVector2Array([h + u * 14.5, h + u * 14.5 + n * 3.5, h + u * 7.5 + n * (4.5 + fl),
		h + u * 10.0 + n * 2.2, h + u * 8.0 + n * (1.0 + fl * 0.5), h + u * 11.0]), KEY[2])
	C._seg(L, h + u * 14.5 + n * 3.0, h + u * 9.0 + n * (4.0 + fl), KEY[3], 1)
	C._seg(L, h - u * 9.0, h + u * 14.0, P.WOOD[3], 2)
	C._seg(L, h + u * 14.0, tip, P.METAL[3], 2)
	Px.put(L, roundi(tip.x), roundi(tip.y), P.METAL[4])
	var v := h + u * 2.5
	Px.shaded_ellipse(L, v.x + 0.5, v.y + 0.5, 2.0, 2.0, P.METAL, 1, 4, false, 0.6)
	return tip

## Speed lines behind a charge, ending at x0 (effects pass).
static func _speed(im: Image, x0: int, ys: Array) -> void:
	var k := 0
	for y: int in ys:
		var n := 4 + (k * 3) % 4
		C._fx_seg(im, Vector2(x0 - n, y), Vector2(x0, y), P.CANVAS[3])
		C._fx_put(im, x0 - n - 2, y, P.CANVAS[2])
		k += 1

# --- Mounts: rider (knight on a caparisoned horse) and bandit_rider (masked bandit on a pony) ------------

static func _mount_frames(bandit: bool) -> Dictionary:
	var rest_h := Vector2(26, 19) if bandit else Vector2(26, 21)
	var rest_d := -60.0 if bandit else -78.0
	var walk_d := -52.0 if bandit else -66.0
	var idle: Array = []
	for i in 2:
		idle.append(_mount(bandit, {"hb": i, "rb": i, "fl": i, "hand": rest_h + Vector2(0, i), "deg": rest_d}))
	var walk: Array = []
	for g in 4:
		var by: int = HORSE_BY[g]
		walk.append(_mount(bandit, {"g": g, "by": by, "hb": HORSE_HB[g], "fl": g % 2,
			"hand": rest_h + Vector2(0, by), "deg": walk_d}))
	var atk: Array = []
	var gs := [3, 0, 1]
	var bys := [-1, 0, 0]
	var hbs := [-1, 0, 1]
	for a in 3:
		var pose: Array = BANDIT_ATK[a] if bandit else KNIGHT_ATK[a]
		var by: int = bys[a]
		var hand: Vector2 = pose[0]
		atk.append(_mount(bandit, {"g": gs[a], "by": by, "hb": hbs[a], "fl": a % 2, "atk": a,
			"hand": hand + Vector2(0, by), "deg": pose[1], "lean": pose[2]}))
	var dn := _mount(bandit, {"by": 6, "hb": 17, "down": true})
	return _pack(idle, walk, atk, dn)

static func _mount(bandit: bool, q: Dictionary) -> Image:
	var g: int = q.get("g", -1)
	var by: int = q.get("by", 0)
	var hb: int = q.get("hb", 0)
	var fl: int = q.get("fl", 0)
	var atk: int = q.get("atk", -1)
	var down: bool = q.get("down", false)
	var ramp: Array = P.MOUNTAIN if bandit else P.WOOD
	var hair: Color = P.INK_SOFT if bandit else P.WOOD[0]
	var far := _layer()
	var near := _layer()
	if down:
		_folded_legs(far, near, ramp)
	else:
		for k in 4:
			var dx: float = STAND_DX[k]
			var lift := 0.0
			if g >= 0:
				var ph := (g + k) % 4
				var gt: Array = GAIT_F[ph] if k < 2 else GAIT_H[ph]
				dx = gt[0]
				lift = gt[1]
			var hip: Vector2 = HIPS[k]
			hip.y += by
			if k % 2 == 1:
				_horse_leg(far, hip, dx, lift, k < 2, ramp[1])
			else:
				_horse_leg(near, hip, dx, lift, k < 2, ramp[2])
	var tail := _layer()
	_tail(tail, by, fl, hair, bandit, down)
	var body := _layer()
	Px.ellipse(body, 15.5, 28.5 + by, 6.5, 5.5, ramp[2])
	Px.ellipse(body, 22.0, 30.0 + by, 9.0, 4.5, ramp[2])
	Px.ellipse(body, 29.0, 28.5 + by, 5.0, 5.0, ramp[2])
	C._shade_blob(body, 21.0, 26.5 + by, 14.0, 8.0, ramp, 1, ramp.size() - 1)
	C._rim(body, ramp[1])
	var cap := _layer()
	if bandit:
		_blanket(cap, body, by)
	else:
		_caparison(cap, body, by)
	var neck := _layer()
	_horse_head(neck, by, hb, ramp, hair, bandit, down)
	var seat := _layer()
	_saddle(seat, by, bandit)
	var F := _layer()
	for part: Image in [far, tail, body, near, cap, neck, seat]:
		C._layer_on(F, part)
	var tip := Vector2.ZERO
	if down:
		_rider_down(F, bandit)
	else:
		tip = _rider(F, bandit, q)
	C._ink(F)
	if atk >= 1:
		var lean: float = q.get("lean", 0.0)
		var s := Vector2(22.5 + lean, 16.0 + by)
		if bandit:
			if atk == 1:
				C._smear(F, s, 16.0, 4.0, -150.0, -15.0)
			else:
				C._smear(F, s, 15.0, 4.0, -100.0, 45.0)
				C._burst(F, tip, true)
		else:
			_speed(F, 7, [19, 25, 30, 35])
			if atk == 2:
				C._burst(F, tip + Vector2(1, 0), true)
	_clip(F)
	return F

## One horse leg: hip -> knee -> hoof. The knee bends forward on front legs, back (hock) on hind legs.
static func _horse_leg(im: Image, hip: Vector2, dx: float, lift: float, front: bool, col: Color) -> void:
	var foot := Vector2(hip.x + dx, 40.0 - lift)
	var v := foot - hip
	var d := maxf(v.length(), 0.01)
	var orth := Vector2(v.y, -v.x) / d
	var bend := sqrt(maxf(0.0, 22.0 - d * d / 4.0))
	var knee := (hip + foot) * 0.5 + orth * bend * (1.0 if front else -1.0)
	C._seg(im, hip, knee, col, 3)
	C._seg(im, knee, foot, col, 2)
	Px.rect(im, roundi(foot.x) - 1, roundi(foot.y), 3, 2, P.INK_SOFT)

static func _folded_legs(far: Image, near: Image, ramp: Array) -> void:
	C._seg(far, Vector2(27, 37), Vector2(31, 40), ramp[1], 3)
	C._seg(far, Vector2(14, 37), Vector2(10, 40), ramp[1], 3)
	Px.rect(far, 7, 40, 3, 2, P.INK_SOFT)
	C._seg(near, Vector2(30, 37), Vector2(34, 40), ramp[2], 3)
	Px.rect(near, 34, 40, 3, 2, P.INK_SOFT)
	C._seg(near, Vector2(17, 38), Vector2(13, 40), ramp[2], 3)
	Px.rect(near, 10, 40, 3, 2, P.INK_SOFT)

static func _tail(T: Image, by: int, fl: int, c: Color, bandit: bool, down: bool) -> void:
	if down:
		C._seg(T, Vector2(10, 35), Vector2(5, 40), c, 3)
		return
	var mid := Vector2(7, 28 + by)
	C._seg(T, Vector2(10, 25 + by), mid, c, 3)
	C._seg(T, mid, Vector2(6 + fl, 36 + by), c, 2)
	if bandit:
		C._seg(T, mid, Vector2(4 + fl, 33 + by), c, 1)
		C._seg(T, mid + Vector2(1, 2), Vector2(9 + fl, 37 + by), c, 1)

## Knight horse: KEY caparison over the body (x 12..31) with a zigzag skirt and a BRASS hem.
static func _caparison(K: Image, body: Image, by: int) -> void:
	var sb := mini(36 + by, 40)
	for x in range(12, 32):
		var bot: int = sb - ZIG[x % 4]
		for y in range(20 + by, bot + 1):
			if y >= 29 + by or body.get_pixel(x, y).a > 0.5:
				Px.put(K, x, y, KEY[2])
	C._shade_blob(K, 21.0, 27.0 + by, 13.0, 9.0, KEY, 0, 3)
	for x in range(12, 32):
		var bot: int = sb - ZIG[x % 4]
		Px.tint(K, x, bot, P.BRASS[2])
		if x % 5 == 1:
			for y in range(31 + by, bot):
				Px.tint(K, x, y, KEY[0])

## Bandit pony: a ragged KEY blanket thrown over the back.
static func _blanket(K: Image, body: Image, by: int) -> void:
	for x in range(13, 29):
		var bot: int = 31 + by + RAG[x % RAG.size()]
		for y in range(18 + by, bot + 1):
			if body.get_pixel(x, y).a > 0.5:
				Px.put(K, x, y, KEY[2])
	C._shade_blob(K, 20.0, 25.0 + by, 10.0, 8.0, KEY, 0, 3)
	for x in range(13, 29):
		Px.tint(K, x, 28 + by, KEY[0] if x % 3 != 0 else P.CLOTH_CREAM[2])

static func _horse_head(N: Image, by: int, hb: int, ramp: Array, mane: Color, bandit: bool, shut: bool) -> void:
	var b := float(by)
	var h := float(hb)
	Px.poly(N, PackedVector2Array([Vector2(32.5, 15 + h), Vector2(33.5, 9.5 + h), Vector2(36, 13.5 + h)]), ramp[2])
	Px.poly(N, PackedVector2Array([Vector2(25, 26 + b), Vector2(32, 16 + h), Vector2(35, 13 + h),
		Vector2(38, 14 + h), Vector2(43, 19.5 + h), Vector2(43, 22 + h), Vector2(40.5, 23 + h),
		Vector2(37, 21 + h), Vector2(34.5, 30 + b), Vector2(29, 31 + b)]), ramp[2])
	C._shade_blob(N, 35.0, 17.0 + (h + b) * 0.5, 10.0, 10.0, ramp, 1, ramp.size() - 1)
	for y in range(19 + hb, 24 + hb):
		for x in range(41, 44):
			Px.tint(N, x, y, ramp[1])
	Px.put(N, 42, 20 + hb, P.INK_SOFT)
	if shut:
		Px.rect(N, 37, 15 + hb, 2, 1, P.INK)
	else:
		Px.rect(N, 37, 15 + hb, 1, 2, P.INK)
		Px.put(N, 38, 15 + hb, ramp[4])
	var m0 := Vector2(25, 24 + b)
	var m1 := Vector2(33.5, 13.5 + h)
	C._seg(N, m0, m1, mane, 2)
	if bandit:
		for t: float in [0.1, 0.3, 0.5, 0.7, 0.9]:
			var p := m0.lerp(m1, t)
			C._seg(N, p, p + Vector2(-2.5, -2.0), mane, 1)
	else:
		Px.rect(N, 35, 12 + hb, 2, 2, mane)

static func _saddle(S: Image, by: int, bandit: bool) -> void:
	var y := 23 + by
	if bandit:
		Px.rect(S, 17, y, 9, 2, P.LEATHER[1])
		Px.rect(S, 17, y, 9, 1, P.LEATHER[2])
	else:
		Px.rect(S, 16, y, 11, 2, P.LEATHER[1])
		Px.rect(S, 16, y, 11, 1, P.LEATHER[2])
		Px.rect(S, 15, y - 2, 2, 3, P.LEATHER[2])
		Px.rect(S, 26, y - 2, 2, 2, P.BRASS[2])

# --- Riders -------------------------------------------------------------------------------------------

static func _rider(F: Image, bandit: bool, q: Dictionary) -> Vector2:
	var by: int = q.get("by", 0)
	var rb: int = q.get("rb", 0)
	var fl: int = q.get("fl", 0)
	var lean: float = q.get("lean", 0.0)
	var hand: Vector2 = q["hand"]
	var deg: float = q["deg"]
	var tx := 21.5 + lean
	var ty := 18.0 + by + rb
	var T := _layer()
	_rider_body(T, bandit, tx, ty)
	var Hd := _layer()
	if bandit:
		_bandit_head(Hd, 22.0 + lean, 11.0 + by + rb, fl, false)
	else:
		_knight_head(Hd, 22.0 + lean, 11.0 + by + rb, fl)
	var W := _layer()
	var tip := _scimitar(W, hand, deg) if bandit else _lance(W, hand, deg, fl)
	var A := _layer()
	_rider_arm(A, bandit, Vector2(tx + 1.0, ty - 2.0), hand)
	for part: Image in [T, Hd, W, A]:
		C._layer_on(F, part)
	return tip

static func _rider_body(T: Image, bandit: bool, tx: float, ty: float) -> void:
	var leg: Color = P.LEATHER[1] if bandit else P.METAL[2]
	var boot: Color = P.LEATHER[0] if bandit else P.METAL[1]
	var knee := Vector2(tx + 3.5, ty + 7.0)
	var foot := Vector2(tx + 3.0, ty + 11.0)
	C._seg(T, Vector2(tx, ty + 5.0), knee, leg, 3)
	C._seg(T, knee, foot, leg, 2)
	Px.rect(T, roundi(foot.x) - 1, roundi(foot.y), 4, 2, boot)
	var ix := roundi(tx)
	var iy := roundi(ty) + 2
	if bandit:
		Px.shaded_ellipse(T, tx, ty, 4.2, 5.0, P.LEATHER, 1, 3, false, 0.6)
		C._seg(T, Vector2(tx - 2.5, ty - 4.0), Vector2(tx + 3.0, ty + 1.5), KEY[1], 2)
		for x in range(ix - 5, ix + 6):
			Px.tint(T, x, iy, P.BARK[1])
	else:
		Px.shaded_ellipse(T, tx, ty, 4.2, 5.0, KEY, 0, 3, false, 0.6)
		for x in range(ix - 5, ix + 6):
			Px.tint(T, x, iy, P.LEATHER[1])
		Px.rect(T, ix + 1, iy, 2, 1, P.BRASS[3])
		Px.shaded_ellipse(T, tx + 0.5, ty - 2.5, 3.0, 2.3, P.METAL, 1, 4, false, 0.6)

static func _rider_arm(A: Image, bandit: bool, s: Vector2, h: Vector2) -> void:
	if bandit:
		C._arm(A, s, h, P.LEATHER[2], P.SKIN[2], P.SKIN[3])
	else:
		C._arm(A, s, h, P.METAL[2], P.METAL[1], P.METAL[3])

## Knight: METAL great helm with an INK visor slit, a KEY plume streaming back.
static func _knight_head(Hd: Image, hx: float, hy: float, fl: int) -> void:
	Px.ellipse(Hd, hx - 2.5, hy - 5.0, 3.5, 2.0, KEY[2])
	Px.ellipse(Hd, hx - 5.5, hy - 3.5 + fl * 0.5, 2.6, 1.6, KEY[1])
	Px.rect(Hd, roundi(hx) - 4, roundi(hy) - 7, 4, 1, KEY[3])
	Px.shaded_ellipse(Hd, hx, hy, 3.8, 4.0, P.METAL, 1, 4, false, 0.6)
	Px.rect(Hd, roundi(hx), roundi(hy) - 1, 4, 1, P.INK)
	Px.put(Hd, roundi(hx) + 2, roundi(hy) + 1, P.METAL[1])
	Px.put(Hd, roundi(hx) + 2, roundi(hy) + 2, P.METAL[1])

## Bandit: SKIN face, spiky HAIR, a KEY mask over the lower face whose tails flap behind.
static func _bandit_head(Hd: Image, hx: float, hy: float, fl: int, shut: bool) -> void:
	var root := Vector2(hx - 2.5, hy + 1.0)
	C._seg(Hd, root, Vector2(hx - 8.0, hy - 0.5 + fl), KEY[1], 2)
	C._seg(Hd, root + Vector2(0, 1), Vector2(hx - 7.0, hy + 3.0 + fl), KEY[0], 2)
	Px.poly(Hd, PackedVector2Array([Vector2(hx - 4.5, hy + 0.5), Vector2(hx - 6.5, hy - 2.5),
		Vector2(hx - 3.5, hy - 3.0), Vector2(hx - 4.5, hy - 6.5), Vector2(hx - 1.0, hy - 4.5),
		Vector2(hx + 0.5, hy - 7.5), Vector2(hx + 2.0, hy - 4.5), Vector2(hx + 4.5, hy - 5.5),
		Vector2(hx + 3.5, hy - 2.0), Vector2(hx - 1.0, hy - 1.0)]), P.HAIR[1])
	Px.shaded_ellipse(Hd, hx, hy, 3.6, 3.8, P.SKIN, 1, 3, false, 0.7)
	Px.ellipse(Hd, hx - 1.0, hy - 2.4, 3.2, 1.9, P.HAIR[1])
	Px.rect(Hd, roundi(hx) - 3, roundi(hy) - 4, 3, 1, P.HAIR[2])
	var ix := roundi(hx)
	var iy := roundi(hy)
	Px.rect(Hd, ix - 1, iy, 5, 3, KEY[2])
	Px.rect(Hd, ix - 1, iy, 5, 1, KEY[3])
	Px.rect(Hd, ix - 1, iy + 2, 5, 1, KEY[1])
	if shut:
		Px.rect(Hd, ix + 1, iy - 1, 2, 1, P.INK)
	else:
		Px.rect(Hd, ix + 1, iy - 2, 1, 2, P.INK)
		Px.rect(Hd, ix, iy - 3, 3, 1, P.HAIR[0])

## Down: the rider slumped over the horse's back, head drooped on the neck, no weapon.
static func _rider_down(F: Image, bandit: bool) -> void:
	var T := _layer()
	var leg: Color = P.LEATHER[1] if bandit else P.METAL[2]
	C._seg(T, Vector2(17, 29), Vector2(19, 32), leg, 3)
	C._seg(T, Vector2(19, 32), Vector2(18, 35), leg, 2)
	Px.rect(T, 17, 35, 4, 2, P.LEATHER[0] if bandit else P.METAL[1])
	if bandit:
		Px.shaded_ellipse(T, 21.0, 27.5, 5.5, 3.6, P.LEATHER, 1, 3, false, 0.6)
		C._seg(T, Vector2(17, 26), Vector2(25, 29), KEY[1], 2)
	else:
		Px.shaded_ellipse(T, 21.0, 27.5, 5.5, 3.6, KEY, 0, 3, false, 0.6)
		Px.shaded_ellipse(T, 24.0, 25.5, 2.6, 2.0, P.METAL, 1, 4, false, 0.6)
	var Hd := _layer()
	if bandit:
		_bandit_head(Hd, 27.5, 29.0, 0, true)
	else:
		_knight_head(Hd, 27.5, 29.0, 1)
	var A := _layer()
	_rider_arm(A, bandit, Vector2(24, 28), Vector2(26, 35))
	for part: Image in [T, Hd, A]:
		C._layer_on(F, part)

## Tint every opaque pixel of `dst` that `src` covers (masks a stripe/strap to a body part).
static func _stamp(dst: Image, src: Image) -> void:
	for y in CELL:
		for x in CELL:
			var c := src.get_pixel(x, y)
			if c.a > 0.5:
				Px.tint(dst, x, y, c)

# --- Brute: a hunched knuckle-walker, DIRT hide, bone back spikes, KEY war-straps -----------------------

const BRUTE_SW := [2, 0, -2, 0]
const BRUTE_LIFT := [0, 0, 0, 2]
const BRUTE_OY := [0, -1, 0, -1]
const BRUTE_ATK := [[Vector2(27, 5), Vector2(23, 6)], [Vector2(42, 19), Vector2(40, 17)],
	[Vector2(40, 41), Vector2(36, 41)]]
const BRUTE_LEAN := [-2.0, 1.0, 3.0]
const BRUTE_ATK_OY := [-3.0, -1.0, 1.0]

static func _brute_frames() -> Dictionary:
	var idle: Array = []
	for i in 2:
		idle.append(_brute({"oy": float(i), "fn": Vector2(37, 41), "ff": Vector2(31, 41)}))
	var walk: Array = []
	for g in 4:
		var h := (g + 2) % 4
		var fn := Vector2(37.0 + BRUTE_SW[g], 41.0 - BRUTE_LIFT[g])
		var ff := Vector2(31.0 + BRUTE_SW[h], 41.0 - BRUTE_LIFT[h])
		walk.append(_brute({"oy": float(BRUTE_OY[g]), "fn": fn, "ff": ff,
			"ln": Vector2(BRUTE_SW[h], BRUTE_LIFT[h]), "lf": Vector2(BRUTE_SW[g], BRUTE_LIFT[g])}))
	var atk: Array = []
	for a in 3:
		var fists: Array = BRUTE_ATK[a]
		atk.append(_brute({"oy": BRUTE_ATK_OY[a], "lean": BRUTE_LEAN[a], "fn": fists[0], "ff": fists[1],
			"atk": a}))
	return _pack(idle, walk, atk, _brute_down())

static func _brute(q: Dictionary) -> Image:
	var oy: float = q.get("oy", 0.0)
	var lean: float = q.get("lean", 0.0)
	var atk: int = q.get("atk", -1)
	var fn: Vector2 = q["fn"]
	var ff: Vector2 = q["ff"]
	var ln: Vector2 = q.get("ln", Vector2.ZERO)
	var lf: Vector2 = q.get("lf", Vector2.ZERO)
	var sn := Vector2(28.0 + lean, 21.0 + oy)
	var sf := Vector2(22.0 + lean, 19.0 + oy)
	var farA := _layer()
	_brute_arm(farA, sf, ff, P.DIRT[1], 5, 4, false)
	var farL := _layer()
	_brute_leg(farL, Vector2(14.0 + lean * 0.5, 31.0 + oy), lf, P.DIRT[1])
	var spk := _layer()
	_brute_spikes(spk, Vector2(lean, oy))
	var body := _layer()
	Px.ellipse(body, 18.5 + lean, 28.0 + oy, 9.0, 7.0, P.DIRT[2])
	Px.ellipse(body, 23.5 + lean, 20.0 + oy, 10.5, 8.5, P.DIRT[2])
	C._shade_blob(body, 21.5 + lean, 22.0 + oy, 12.0, 11.0, P.DIRT, 1, 3)
	C._rim(body, P.DIRT[0])
	var strap := _layer()
	C._seg(strap, Vector2(15.0 + lean, 12.0 + oy), Vector2(25.0 + lean, 32.0 + oy), KEY[2], 3)
	C._seg(strap, Vector2(16.0 + lean, 14.0 + oy), Vector2(25.0 + lean, 32.0 + oy), KEY[3], 1)
	_stamp(body, strap)
	var nearL := _layer()
	_brute_leg(nearL, Vector2(21.0 + lean * 0.5, 32.0 + oy), ln, P.DIRT[2])
	var head := _layer()
	_brute_head(head, Vector2(34.0 + lean, 23.0 + oy), false)
	var nearA := _layer()
	_brute_arm(nearA, sn, fn, P.DIRT[2], 6, 5, true)
	var F := _layer()
	for part: Image in [farA, farL, spk, body, nearL, head, nearA]:
		C._layer_on(F, part)
	C._ink(F)
	if atk == 1:
		C._smear(F, sn, 17.0, 5.0, -120.0, 10.0)
	elif atk == 2:
		C._burst(F, fn + Vector2(2, -3), true)
		C._burst(F, ff + Vector2(-2, -4), false)
		_puff(F, Vector2(45, 40), 2.5)
		_puff(F, Vector2(30, 41), 2.0)
	_clip(F)
	return F

## Brute arm: shoulder -> elbow (bowed forward) -> fist. A fist on the ground sits 2 px above its point.
static func _brute_arm(A: Image, s: Vector2, gp: Vector2, col: Color, wu: int, wl: int, near: bool) -> void:
	var f := gp - Vector2(0, 2) if gp.y >= 38.0 else gp
	var v := f - s
	var d := maxf(v.length(), 0.01)
	var orth := Vector2(v.y, -v.x) / d
	var el := (s + f) * 0.5 + orth * minf(3.0, sqrt(maxf(0.0, 121.0 - d * d / 4.0)))
	C._seg(A, s, el, col, wu)
	C._seg(A, el, f, col, wl)
	var fr := 3.0 if near else 2.6
	Px.shaded_ellipse(A, f.x, f.y, fr, fr - 0.4, P.DIRT, 1, 3, false, 0.6)
	if not near:
		return
	var band := _layer()
	var u := (el - s).normalized()
	var nu := Vector2(u.y, -u.x)
	for t: float in [2.0, 5.0]:
		var c := s + u * t
		C._seg(band, c - nu * 4.0, c + nu * 4.0, KEY[2], 2)
	var u2 := (f - el).normalized()
	var n2 := Vector2(u2.y, -u2.x)
	var w := el.lerp(f, 0.72)
	C._seg(band, w - n2 * 4.0, w + n2 * 4.0, KEY[3], 2)
	_stamp(A, band)

static func _brute_leg(L: Image, hip: Vector2, step: Vector2, col: Color) -> void:
	var foot := Vector2(hip.x + step.x, 39.0 - step.y)
	var knee := Vector2((hip.x + foot.x) * 0.5 + 2.0, (hip.y + foot.y) * 0.5)
	C._seg(L, hip, knee, col, 5)
	C._seg(L, knee, foot, col, 5)
	Px.shaded_ellipse(L, foot.x + 1.0, 40.2 - step.y, 3.2, 1.6, P.DIRT, 0, 2, false, 0.6)

static func _brute_spikes(S: Image, o: Vector2) -> void:
	var ctr := Vector2(23.5, 20.0) + o
	for b: Vector2 in [Vector2(14, 19), Vector2(18, 13.5), Vector2(24, 11.5)]:
		var base := b + o
		var dir := (base - ctr).normalized()
		var side := Vector2(dir.y, -dir.x)
		var lit := side if side.x + side.y < 0.0 else -side
		var tip := base + dir * 5.0
		Px.poly(S, PackedVector2Array([base - side * 2.2 - dir, tip, base + side * 2.2 - dir]), P.CLOTH_CREAM[2])
		C._seg(S, base + lit * 1.5, tip, P.CLOTH_CREAM[3], 1)

static func _brute_head(H: Image, c: Vector2, shut: bool) -> void:
	Px.shaded_ellipse(H, c.x, c.y, 4.5, 4.0, P.DIRT, 1, 3, false, 0.6)
	Px.shaded_ellipse(H, c.x + 1.5, c.y + 2.5, 3.5, 2.0, P.DIRT, 0, 2, false, 0.6)
	var ix := roundi(c.x)
	var iy := roundi(c.y)
	Px.rect(H, ix - 2, iy - 3, 6, 2, P.BARK[1])
	Px.rect(H, ix - 2, iy - 3, 6, 1, P.BARK[2])
	if shut:
		Px.rect(H, ix + 1, iy - 1, 2, 1, P.INK)
	else:
		Px.rect(H, ix + 1, iy - 1, 2, 1, P.EYE_GLOW)
	Px.rect(H, ix + 1, iy + 3, 4, 1, P.INK)
	Px.rect(H, ix + 4, iy + 1, 1, 2, P.CLOTH_CREAM[3])
	C._seg(H, Vector2(c.x - 3.0, c.y - 0.5), Vector2(c.x - 1.5, c.y + 1.5), KEY[3], 1)
	C._seg(H, Vector2(c.x - 2.0, c.y - 0.5), Vector2(c.x - 0.5, c.y + 1.5), KEY[2], 1)

## Down: flat on its back, legs and the far arm in the air, near arm limp on the ground, eye shut.
static func _brute_down() -> Image:
	var up := _layer()
	C._seg(up, Vector2(14, 34), Vector2(11, 27), P.DIRT[1], 5)
	Px.shaded_ellipse(up, 10.5, 25.5, 3.0, 2.0, P.DIRT, 0, 2, false, 0.6)
	C._seg(up, Vector2(20, 34), Vector2(20, 27), P.DIRT[2], 5)
	Px.shaded_ellipse(up, 20.5, 25.5, 3.0, 2.0, P.DIRT, 0, 2, false, 0.6)
	C._seg(up, Vector2(27, 35), Vector2(29, 29), P.DIRT[1], 4)
	Px.shaded_ellipse(up, 29.5, 28.0, 2.6, 2.2, P.DIRT, 1, 3, false, 0.6)
	var spk := _layer()
	for b: Vector2 in [Vector2(11, 38), Vector2(15, 40)]:
		Px.poly(spk, PackedVector2Array([b + Vector2(0, -2), b + Vector2(-5, 1), b + Vector2(0, 1.5)]),
			P.CLOTH_CREAM[2])
	var body := _layer()
	Px.ellipse(body, 21.0, 36.5, 11.5, 5.0, P.DIRT[2])
	C._shade_blob(body, 21.0, 34.5, 12.0, 6.0, P.DIRT, 1, 3)
	C._rim(body, P.DIRT[0])
	var strap := _layer()
	C._seg(strap, Vector2(12, 33), Vector2(30, 38), KEY[2], 3)
	_stamp(body, strap)
	var arm := _layer()
	_brute_arm(arm, Vector2(28, 37), Vector2(42, 41), P.DIRT[2], 6, 5, true)
	var head := _layer()
	_brute_head(head, Vector2(34, 34), true)
	var F := _layer()
	for part: Image in [up, spk, body, arm, head]:
		C._layer_on(F, part)
	C._ink(F)
	_clip(F)
	return F
