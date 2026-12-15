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
const KINDS := ["rider", "bandit_rider", "brute", "swarmer", "gun_turret", "arc_turret", "dragoon"]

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
		"dragoon":
			return _dragoon_frames()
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

# --- Dragoon: era-1 gunpowder cavalry. A team-coat rider in a tall black shako on a grey horse with a KEY
# shabraque: the pistol held straight up (idle/walk), aimed -> FIRE -> smoke; the sabre sheathed at the hip.

## Dragoon arm, relative to the shoulder: raised = upper arm level, forearm vertical, pistol pointing up.
const DRAGOON_ELBOW := Vector2(7, 0)
const DRAGOON_HAND := Vector2(7, -6)
## Dragoon attack poses (straight arm): [hand rel. shoulder, pistol angle (deg), torso lean]: aim -> FIRE
## (barrel kicked up) -> smoke.
const DRAGOON_ATK := [[Vector2(7.5, -8.0), -18.0, 1.0], [Vector2(7.5, -8.5), -32.0, 1.0],
	[Vector2(7.0, -7.5), -38.0, 0.0]]

static func _dragoon_frames() -> Dictionary:
	var idle: Array = []
	for i in 2:
		idle.append(_dragoon({"hb": i, "rb": i, "fl": i, "hr": DRAGOON_HAND, "er": DRAGOON_ELBOW, "deg": -90.0}))
	var walk: Array = []
	for g in 4:
		walk.append(_dragoon({"g": g, "by": HORSE_BY[g], "hb": HORSE_HB[g], "fl": g % 2, "hr": DRAGOON_HAND,
			"er": DRAGOON_ELBOW, "deg": -90.0}))
	var atk: Array = []
	var gs := [3, 0, 1]
	var bys := [-1, 0, 0]
	var hbs := [-1, 0, 1]
	for a in 3:
		var pose: Array = DRAGOON_ATK[a]
		atk.append(_dragoon({"g": gs[a], "by": bys[a], "hb": hbs[a], "fl": a % 2, "atk": a, "hr": pose[0],
			"deg": pose[1], "lean": pose[2]}))
	var dn := _dragoon({"by": 6, "hb": 17, "down": true})
	return _pack(idle, walk, atk, dn)

## The same horse build as _mount (same helpers, same layer order) on a STONE grey coat with a KEY shabraque.
static func _dragoon(q: Dictionary) -> Image:
	var g: int = q.get("g", -1)
	var by: int = q.get("by", 0)
	var hb: int = q.get("hb", 0)
	var fl: int = q.get("fl", 0)
	var atk: int = q.get("atk", -1)
	var down: bool = q.get("down", false)
	var ramp: Array = P.STONE
	var hair: Color = P.STONE[0]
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
	_tail(tail, by, fl, hair, false, down)
	var body := _layer()
	Px.ellipse(body, 15.5, 28.5 + by, 6.5, 5.5, ramp[2])
	Px.ellipse(body, 22.0, 30.0 + by, 9.0, 4.5, ramp[2])
	Px.ellipse(body, 29.0, 28.5 + by, 5.0, 5.0, ramp[2])
	C._shade_blob(body, 21.0, 26.5 + by, 14.0, 8.0, ramp, 1, ramp.size() - 1)
	C._rim(body, ramp[1])
	var cap := _layer()
	_shabraque(cap, body, by)
	var neck := _layer()
	_horse_head(neck, by, hb, ramp, hair, false, down)
	var seat := _layer()
	_saddle(seat, by, false)
	var F := _layer()
	for part: Image in [far, tail, body, near, cap, neck, seat]:
		C._layer_on(F, part)
	var muzzle := Vector2.ZERO
	if down:
		_dragoon_down(F)
	else:
		muzzle = _dragoon_rider(F, q)
	C._ink(F)
	if atk == 1:
		var deg: float = q["deg"]
		_flash(F, muzzle, Vector2.from_angle(deg_to_rad(deg)))
	elif atk == 2:
		_gun_smoke(F, muzzle)
	_clip(F)
	return F

## Dragoon horse: a KEY shabraque under the saddle (x 13..28) with a pointed rear corner, a cream hem
## along its lowest pixel per column and a cream front edge.
static func _shabraque(K: Image, body: Image, by: int) -> void:
	for x in range(13, 29):
		var bot: int = 31 + by + maxi(0, 16 - x)
		for y in range(22 + by, bot + 1):
			if body.get_pixel(x, y).a > 0.5:
				Px.put(K, x, y, KEY[2])
	C._shade_blob(K, 20.0, 25.0 + by, 10.0, 8.0, KEY, 0, 3)
	for x in range(13, 29):
		for y in range(34 + by, 21 + by, -1):
			if K.get_pixel(x, y).a > 0.5:
				Px.tint(K, x, y, P.CLOTH_CREAM[2])
				break
	for y in range(22 + by, 32 + by):
		Px.tint(K, 28, y, P.CLOTH_CREAM[2])

static func _dragoon_rider(F: Image, q: Dictionary) -> Vector2:
	var by: int = q.get("by", 0)
	var rb: int = q.get("rb", 0)
	var lean: float = q.get("lean", 0.0)
	var deg: float = q["deg"]
	var hr: Vector2 = q["hr"]
	var tx := 21.5 + lean
	var ty := 18.0 + by + rb
	var s := Vector2(tx + 1.0, ty - 2.0)
	var hand := s + hr
	var elbow: Variant = null
	if q.has("er"):
		var er: Vector2 = q["er"]
		elbow = s + er
	var T := _layer()
	_dragoon_body(T, tx, ty)
	var Sw := _layer()
	_sabre_sheathed(Sw, Vector2(tx - 0.5, ty + 3.5))
	var Hd := _layer()
	_dragoon_head(Hd, 22.0 + lean, 11.0 + by + rb, false)
	var W := _layer()
	var muzzle := _pistol(W, hand, deg, 1.0 if elbow != null else -1.0)
	var A := _layer()
	_dragoon_arm(A, s, hand, elbow)
	for part: Image in [T, Sw, Hd, W, A]:
		C._layer_on(F, part)
	return muzzle

## Cream breeches, tall black boots, a KEY coat with tails draped over the horse's back, a cream
## crossbelt and waist belt with a BRASS buckle.
static func _dragoon_body(T: Image, tx: float, ty: float) -> void:
	Px.poly(T, PackedVector2Array([Vector2(tx - 6.5, ty + 1.0), Vector2(tx - 1.0, ty + 3.0),
		Vector2(tx - 3.0, ty + 7.5), Vector2(tx - 8.0, ty + 6.5)]), KEY[1])
	var knee := Vector2(tx + 3.5, ty + 7.0)
	var foot := Vector2(tx + 3.0, ty + 11.0)
	C._seg(T, Vector2(tx, ty + 5.0), knee, P.CLOTH_CREAM[2], 3)
	C._seg(T, knee, foot, P.LEATHER[0], 2)
	Px.rect(T, roundi(knee.x) - 1, roundi(knee.y) - 1, 3, 1, P.LEATHER[1])
	Px.rect(T, roundi(knee.x) - 1, roundi(knee.y), 3, 1, P.LEATHER[0])
	Px.rect(T, roundi(foot.x) - 1, roundi(foot.y), 4, 2, P.LEATHER[0])
	Px.shaded_ellipse(T, tx, ty, 4.2, 5.0, KEY, 0, 3, false, 0.6)
	var ix := roundi(tx)
	var iy := roundi(ty)
	for k in 8:
		Px.tint(T, ix - 3 + k, iy - 4 + k, P.CLOTH_CREAM[3])
	for x in range(ix - 5, ix + 6):
		Px.tint(T, x, iy + 2, P.CLOTH_CREAM[2])
	Px.rect(T, ix + 1, iy + 2, 2, 1, P.BRASS[3])

## Sabre sheathed at the hip `hp`: a METAL scabbard trailing back-down to a BRASS chape, a BRASS guard
## and a LEATHER grip poking forward-up.
static func _sabre_sheathed(S: Image, hp: Vector2) -> void:
	C._seg(S, hp, hp + Vector2(-7.0, 5.5), P.METAL[2], 1)
	Px.put(S, roundi(hp.x - 7.0), roundi(hp.y + 5.5), P.BRASS[2])
	C._seg(S, hp + Vector2(1.0, -0.5), hp + Vector2(2.5, -1.5), P.LEATHER[1], 1)
	C._seg(S, hp + Vector2(0.5, -1.5), hp + Vector2(1.5, 0.5), P.BRASS[2], 1)

## Team-coat sleeve, a cream gauntlet glove, a BRASS epaulette on the shoulder.
static func _dragoon_arm(A: Image, s: Vector2, h: Vector2, elbow: Variant) -> void:
	C._arm(A, s, h, KEY[1], P.CLOTH_CREAM[2], P.CLOTH_CREAM[3], elbow)
	var sx := roundi(s.x)
	var sy := roundi(s.y)
	Px.rect(A, sx - 1, sy - 1, 3, 1, P.BRASS[2])
	Px.put(A, sx - 1, sy - 1, P.BRASS[3])

## Dragoon head: SKIN face with a moustache and a hair queue, a tall flat-topped black shako (KEY top band,
## BRASS plate, a forward visor) with a KEY pompom. Reads as a tall box, never the knight's round helm.
static func _dragoon_head(Hd: Image, hx: float, hy: float, shut: bool) -> void:
	var ix := roundi(hx)
	var iy := roundi(hy)
	Px.shaded_ellipse(Hd, hx, hy, 3.4, 3.6, P.SKIN, 1, 3, false, 0.7)
	Px.rect(Hd, ix - 4, iy - 2, 2, 4, P.HAIR[1])
	for r in 7:
		var x0 := ix - 4 if r < 2 else ix - 3
		Px.rect(Hd, x0, iy - 8 + r, ix + 4 - x0, 1, P.MOUNTAIN[1])
		Px.put(Hd, x0, iy - 8 + r, P.MOUNTAIN[2])
	Px.rect(Hd, ix - 4, iy - 8, 8, 1, KEY[2])
	Px.rect(Hd, ix - 4, iy - 7, 8, 1, KEY[1])
	Px.put(Hd, ix - 4, iy - 8, KEY[3])
	Px.rect(Hd, ix - 3, iy - 2, 9, 1, P.MOUNTAIN[0])
	Px.rect(Hd, ix + 1, iy - 5, 2, 2, P.BRASS[2])
	Px.put(Hd, ix + 1, iy - 5, P.BRASS[3])
	Px.rect(Hd, ix, iy - 9, 2, 1, KEY[3])
	if shut:
		Px.rect(Hd, ix + 1, iy, 2, 1, P.INK)
	else:
		Px.rect(Hd, ix + 1, iy - 1, 1, 2, P.INK)
	Px.rect(Hd, ix + 1, iy + 1, 3, 1, P.HAIR[1])

## Flintlock pistol held at `h`, barrel along `deg`: WOOD stock, METAL barrel, BRASS lock and butt cap.
## The grip drops from the hand toward -v (gs -1, aimed) or +v (gs 1, held up). Returns the muzzle.
static func _pistol(L: Image, h: Vector2, deg: float, gs: float) -> Vector2:
	var u := Vector2.from_angle(deg_to_rad(deg))
	var v := u.orthogonal()
	var butt := h - u * 1.0 + v * (2.0 * gs)
	C._seg(L, h, butt, P.WOOD[1], 2)
	Px.put(L, roundi(butt.x), roundi(butt.y), P.BRASS[2])
	C._seg(L, h, h + u * 3.5, P.WOOD[2], 2)
	C._seg(L, h + u * 3.0, h + u * 6.5, P.METAL[3], 1)
	var lk := h + u * 2.5
	Px.put(L, roundi(lk.x), roundi(lk.y), P.BRASS[3])
	var tp := h + u * 6.5
	Px.put(L, roundi(tp.x), roundi(tp.y), P.METAL[4])
	return h + u * 7.0

## Down: the dragoon slumped over the horse's back, eyes shut, the pistol dropped on the ground below.
static func _dragoon_down(F: Image) -> void:
	var T := _layer()
	C._seg(T, Vector2(17, 29), Vector2(19, 32), P.CLOTH_CREAM[2], 3)
	C._seg(T, Vector2(19, 32), Vector2(18, 35), P.LEATHER[0], 2)
	Px.rect(T, 17, 35, 4, 2, P.LEATHER[0])
	Px.shaded_ellipse(T, 21.0, 27.5, 5.5, 3.6, KEY, 0, 3, false, 0.6)
	for k in 9:
		Px.tint(T, 17 + k, roundi(26.0 + k * 0.375), P.CLOTH_CREAM[3])
	var Sw := _layer()
	_sabre_sheathed(Sw, Vector2(19.0, 29.5))
	var Hd := _layer()
	_dragoon_head(Hd, 27.5, 29.0, true)
	var W := _layer()
	Px.rect(W, 21, 42, 4, 1, P.WOOD[2])
	Px.rect(W, 21, 43, 2, 1, P.WOOD[1])
	Px.put(W, 23, 42, P.BRASS[3])
	Px.rect(W, 25, 42, 4, 1, P.METAL[3])
	var A := _layer()
	_dragoon_arm(A, Vector2(24, 28), Vector2(26, 35), null)
	for part: Image in [T, Sw, Hd, W, A]:
		C._layer_on(F, part)

## Pistol flash at `m` firing along `u` (army_units.gd _muzzle_flash, a shorter tongue for a pistol).
static func _flash(im: Image, m: Vector2, u: Vector2) -> void:
	var v := u.orthogonal()
	var mx := roundi(m.x)
	var my := roundi(m.y)
	for dy in range(-1, 2):
		for dx in range(-1, 2):
			C._fx_put(im, mx + dx, my + dy, P.FIRE[4])
	Px.put(im, mx, my, P.WHITE)
	var cols := [P.WHITE, P.FIRE[4], P.FIRE[3], P.FIRE[3], P.FIRE[2], P.FIRE[2]]
	for o: float in [-1.0, 0.0, 1.0]:
		var n := 5 if o == 0.0 else 3
		for i in n:
			var p := m + u * float(i + 1) + v * o
			var c: Color = cols[mini(i + (0 if o == 0.0 else 2), 5)]
			C._fx_put(im, roundi(p.x), roundi(p.y), c)
	for sg: float in [-1.0, 1.0]:
		for i in 2:
			var p := m + v * (sg * float(i + 2))
			C._fx_put(im, roundi(p.x), roundi(p.y), P.FIRE[4] if i == 0 else P.FIRE[3])

## Gun smoke after the shot (army_units.gd _smoke, smaller): three soft puffs off the muzzle `m`,
## on empty pixels only.
static func _gun_smoke(im: Image, m: Vector2) -> void:
	var S := _layer()
	for pf: Vector3 in [Vector3(m.x + 1.5, m.y - 0.5, 2.4), Vector3(m.x - 1.5, m.y - 2.0, 2.0),
			Vector3(m.x + 3.5, m.y - 2.5, 1.6)]:
		Px.ellipse(S, pf.x, pf.y, pf.z, pf.z, P.WOOL[2])
	C._shade_blob(S, m.x, m.y - 2.5, 5.0, 4.0, P.WOOL, 1, 3, 0.4)
	Px.outline(S, P.WOOL[0])
	var r := S.get_used_rect()
	for y in range(r.position.y, r.end.y):
		for x in range(r.position.x, r.end.x):
			var k := S.get_pixel(x, y)
			if k.a > 0.5:
				C._fx_put(im, x, y, k)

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
	_brute_head(head, Vector2(35.5 + lean, 19.5 + oy), false)
	var nearA := _layer()
	_brute_arm(nearA, sn, fn, P.DIRT[2], 6, 5, true)
	var F := _layer()
	for part: Image in [farA, farL, spk, body, nearL, nearA, head]:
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
	Px.shaded_ellipse(H, c.x + 2.0, c.y + 2.5, 4.0, 2.4, P.SKIN, 0, 2, false, 0.6)
	var ix := roundi(c.x)
	var iy := roundi(c.y)
	Px.rect(H, ix - 2, iy - 3, 6, 2, P.BARK[1])
	Px.rect(H, ix - 2, iy - 3, 6, 1, P.BARK[2])
	if shut:
		Px.rect(H, ix + 1, iy - 1, 3, 1, P.INK)
	else:
		Px.rect(H, ix + 1, iy - 1, 3, 1, P.INK)
		Px.rect(H, ix + 2, iy - 1, 2, 1, P.EYE_GLOW)
	Px.rect(H, ix + 2, iy + 3, 4, 1, P.INK)
	Px.rect(H, ix + 5, iy + 1, 1, 2, P.CLOTH_CREAM[3])
	Px.rect(H, ix + 2, iy + 1, 1, 2, P.CLOTH_CREAM[3])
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

# --- Swarmer: a low STALKER-chitin bug on six arched legs that skitters in tripods and leaps to bite ------

const SW_FOOT := [-7.0, -1.0, 6.0]
const SW_A := [2.0, 1.0, -1.0, 0.0]
const SW_B := [-1.0, 0.0, 2.0, 1.0]
const SW_OY := [-1.0, 0.0, -1.0, 0.0]

static func _swarmer_frames() -> Dictionary:
	var idle: Array = []
	for i in 2:
		idle.append(_swarmer({"oy": float(i), "sway": i}))
	var walk: Array = []
	for g in 4:
		walk.append(_swarmer({"oy": SW_OY[g], "sway": g % 2, "g": g}))
	var atk: Array = []
	atk.append(_swarmer({"bx": 18.0, "oy": 1.0, "open": true, "atk": 0}))
	atk.append(_swarmer({"bx": 25.0, "oy": -6.0, "open": true, "air": true, "atk": 1}))
	atk.append(_swarmer({"bx": 26.0, "oy": 0.0, "atk": 2}))
	return _pack(idle, walk, atk, _swarmer_down())

static func _swarmer(q: Dictionary) -> Image:
	var bx: float = q.get("bx", 17.0)
	var oy: float = q.get("oy", 0.0)
	var g: int = q.get("g", -1)
	var sway: int = q.get("sway", 0)
	var air: bool = q.get("air", false)
	var opened: bool = q.get("open", false)
	var atk: int = q.get("atk", -1)
	var far := _layer()
	var near := _layer()
	for k in 6:
		var side := 1 if k >= 3 else 0
		var j := k % 3
		var grp_a := (side == 0 and j != 1) or (side == 1 and j == 1)
		var off := 0.0
		var lift := 0.0
		if g >= 0:
			off = SW_A[g] if grp_a else SW_B[g]
			if (grp_a and g == 0) or (not grp_a and g == 2):
				lift = 2.0
		var fdx: float = SW_FOOT[j]
		var root := Vector2(bx + 6.5 + (j - 1) * 1.5 - side, 37.5 + oy - side)
		var foot := Vector2(root.x + fdx * (1.0 - side * 0.15) + off - side, 41.0 - lift)
		if air:
			foot = root + Vector2(fdx * 0.8 - 2.0, 5.0)
		var knee := Vector2((root.x + foot.x) * 0.5 + fdx * 0.5, minf(root.y, foot.y) - 1.0)
		var L := far if side == 1 else near
		var col: Color = P.STALKER[1] if side == 1 else P.STALKER[3]
		C._seg(L, root, knee, col, 1)
		C._seg(L, knee, foot, col, 1)
	var body := _layer()
	Px.ellipse(body, bx, 35.0 + oy, 6.5, 4.5, P.STALKER[2])
	Px.ellipse(body, bx + 6.5, 35.5 + oy, 3.5, 3.2, P.STALKER[2])
	C._shade_blob(body, bx + 2.0, 33.0 + oy, 9.0, 5.0, P.STALKER, 1, 3)
	C._rim(body, P.STALKER[0])
	var shell := _layer()
	Px.shaded_ellipse(shell, bx - 0.5, 34.0 + oy, 6.2, 4.0, KEY, 0, 3, false, 0.5)
	var cut := roundi(35.5 + oy)
	for y in range(cut, 48):
		for x in 48:
			shell.set_pixel(x, y, CLEAR)
	_stamp(body, shell)
	for sx: float in [-3.0, 1.0, 4.5]:
		for y in range(roundi(30.0 + oy), roundi(40.0 + oy)):
			Px.tint(body, roundi(bx + sx), y, KEY[0] if y < cut else P.STALKER[1])
	var head := _layer()
	var hx := bx + 10.0
	var hy := 36.0 + oy
	var m := 1.0 if opened else 0.0
	C._seg(head, Vector2(hx + 1.0, hy - 2.0), Vector2(hx + 4.0 + sway, hy - 7.0), P.STALKER[1], 1)
	C._seg(head, Vector2(hx, hy - 2.0), Vector2(hx + 1.5 + sway, hy - 8.0), P.STALKER[0], 1)
	Px.shaded_ellipse(head, hx, hy, 3.0, 2.6, P.STALKER, 1, 3, false, 0.6)
	Px.rect(head, roundi(hx), roundi(hy) - 1, 2, 1, P.EYE_GLOW)
	C._seg(head, Vector2(hx + 2.5, hy - 0.5), Vector2(hx + 4.5, hy - 1.0 - m), P.CLOTH_CREAM[3], 1)
	C._seg(head, Vector2(hx + 2.5, hy + 1.0), Vector2(hx + 4.5, hy + 1.5 + m), P.CLOTH_CREAM[2], 1)
	var F := _layer()
	for part: Image in [far, body, near, head]:
		C._layer_on(F, part)
	C._ink(F)
	if atk == 1:
		_speed(F, roundi(bx) - 8, [roundi(32.0 + oy), roundi(35.0 + oy), roundi(38.0 + oy)])
	elif atk == 2:
		C._burst(F, Vector2(hx + 6.0, hy), false)
	_clip(F)
	return F

## Down: flipped on its back, pale belly up, six legs curled in the air, eye shut.
static func _swarmer_down() -> Image:
	var legs := _layer()
	for k in 6:
		var x := 13.0 + k * 2.6
		var top := 30.0 + absf(k - 2.5) * 0.8
		var c: Color = P.STALKER[2] if k % 2 == 0 else P.STALKER[1]
		C._seg(legs, Vector2(x, 36), Vector2(x - 1.0, top), c, 1)
		C._seg(legs, Vector2(x - 1.0, top), Vector2(x + 0.5, top - 1.5), c, 1)
	var body := _layer()
	Px.ellipse(body, 19.0, 38.0, 6.5, 3.6, P.STALKER[2])
	Px.ellipse(body, 25.5, 38.5, 3.5, 2.8, P.STALKER[2])
	C._shade_blob(body, 21.0, 36.0, 9.0, 4.0, P.STALKER, 1, 3)
	for x in range(14, 27):
		Px.tint(body, x, 35, P.CLOTH_CREAM[1])
		Px.tint(body, x, 36, P.CLOTH_CREAM[0] if x % 3 == 0 else P.CLOTH_CREAM[1])
	var spots := _layer()
	Px.ellipse(spots, 19.0, 40.5, 6.5, 2.2, KEY[2])
	Px.rect(spots, 13, 41, 13, 1, KEY[1])
	_stamp(body, spots)
	var head := _layer()
	C._seg(head, Vector2(31, 37), Vector2(35, 34), P.STALKER[1], 1)
	Px.shaded_ellipse(head, 30.0, 39.0, 3.0, 2.4, P.STALKER, 1, 3, false, 0.6)
	Px.rect(head, 30, 38, 2, 1, P.INK)
	Px.put(head, 33, 40, P.CLOTH_CREAM[2])
	Px.put(head, 34, 41, P.CLOTH_CREAM[2])
	var F := _layer()
	for part: Image in [legs, body, head]:
		C._layer_on(F, part)
	C._ink(F)
	_clip(F)
	return F

# --- Gun turret: a twin-barrel gun on a stone emplacement, KEY banner on the base, KEY pennant on a pole ----

const FLAG_W := [[0.0, 1.0], [1.0, 0.0], [0.0, -1.0], [-1.0, 0.0]]
const GUN_RC := [2, 1, 0]

static func _gun_frames() -> Dictionary:
	var idle: Array = []
	for i in 2:
		idle.append(_gun({"fl": i * 2}))
	var walk: Array = []
	for g in 4:
		walk.append(_gun({"fl": g}))
	var atk: Array = []
	for a in 3:
		var rc: int = GUN_RC[a]
		atk.append(_gun({"fl": a, "gx": -rc, "atk": a}))
	return _pack(idle, walk, atk, _gun_down())

static func _pennant(L: Image, top: Vector2, fl: int) -> void:
	var w: Array = FLAG_W[fl % 4]
	var w1: float = w[0]
	var w2: float = w[1]
	Px.poly(L, PackedVector2Array([top, top + Vector2(-5, 0.5 + w1), top + Vector2(-10, 1.5 + w2),
		top + Vector2(-5, 3.5 + w1), top + Vector2(0, 5)]), KEY[2])
	C._seg(L, top, top + Vector2(-5, 0.5 + w1), KEY[3], 1)
	C._seg(L, top + Vector2(0, 4), top + Vector2(-5, 3.5 + w1), KEY[1], 1)

static func _gun_base(broken: bool) -> Image:
	var S := _layer()
	if broken:
		Px.poly(S, PackedVector2Array([Vector2(13, 42), Vector2(35, 42), Vector2(33.5, 35), Vector2(30, 33),
			Vector2(28.5, 30), Vector2(15, 30)]), P.STONE[3])
	else:
		Px.poly(S, PackedVector2Array([Vector2(13, 42), Vector2(35, 42), Vector2(33, 30), Vector2(15, 30)]),
			P.STONE[3])
	# v023-outart clean pass: flat dressed stone lit from the top-left (was a dome blob + dark joints): a lit
	# left edge, a 4 px shade side, big staggered blocks, the coping slab's shadow on row 30, a darker footing row.
	for y in range(30, 42):
		var x0 := -1
		var x1 := -1
		for x in CELL:
			if S.get_pixel(x, y).a > 0.5:
				if x0 < 0:
					x0 = x
				x1 = x
		if x0 < 0:
			continue
		for x in range(x0, x1 + 1):
			var c: Color = P.STONE[3]
			if y == 30 or y == 41:
				c = P.STONE[2]
			elif x == x0:
				c = P.STONE[4]
			elif x > x1 - 4:
				c = P.STONE[2]
			Px.put(S, x, y, c)
	for y in range(31, 41):
		var row := y - 31
		for x in CELL:
			if not S.get_pixel(x, y).is_equal_approx(P.STONE[3]):
				continue
			if row % 4 == 3 or (x - (3 if (row / 4) % 2 == 0 else 7)) % 8 == 0:
				Px.put(S, x, y, P.STONE[2])
	var bw := 13 if broken else 20
	Px.rect(S, 14, 28, bw, 2, P.STONE[3])
	Px.rect(S, 14, 28, bw, 1, P.STONE[4])
	Px.rect(S, 14 + bw - 2, 28, 2, 2, P.STONE[2])
	return S

static func _banner(K: Image, torn: bool) -> void:
	var pts := PackedVector2Array([Vector2(20, 31), Vector2(28, 31), Vector2(28, 37), Vector2(24, 39.5),
		Vector2(20, 37)])
	if torn:
		pts = PackedVector2Array([Vector2(20, 31), Vector2(28, 31), Vector2(28, 34), Vector2(26, 36),
			Vector2(24.5, 33.5), Vector2(22, 37), Vector2(20, 35)])
	Px.poly(K, pts, KEY[2])
	for y in range(31, 40):
		Px.tint(K, 20, y, KEY[3])
		Px.tint(K, 27, y, KEY[1])
	if not torn:
		Px.rect(K, 23, 33, 2, 2, P.CLOTH_CREAM[3])
		Px.put(K, 24, 34, P.CLOTH_CREAM[2])
	Px.rect(K, 19, 30, 10, 1, P.BRASS[2])

static func _gun(q: Dictionary) -> Image:
	var fl: int = q.get("fl", 0)
	var gx: int = q.get("gx", 0)
	var atk: int = q.get("atk", -1)
	var pole := _layer()
	_pennant(pole, Vector2(15, 10), fl)
	Px.rect(pole, 15, 10, 2, 20, P.WOOD[2])
	Px.rect(pole, 15, 10, 1, 20, P.WOOD[3])
	Px.rect(pole, 15, 9, 2, 1, P.BRASS[3])
	var base := _gun_base(false)
	var K := _layer()
	_banner(K, false)
	# v023-outart clean pass: a lighter gun (METAL 3 body, 4 top edge, one groove), flat shield without rivets.
	var gun := _layer()
	Px.rect(gun, 22, 25, 3, 5, P.METAL[2])
	Px.rect(gun, 22, 25, 1, 5, P.METAL[3])
	Px.rect(gun, 24, 25, 1, 5, P.METAL[1])
	Px.rect(gun, 15 + gx, 20, 3, 5, P.LEATHER[2])
	Px.rect(gun, 15 + gx, 20, 3, 1, P.LEATHER[3])
	Px.rect(gun, 17 + gx, 19, 12, 7, P.METAL[3])
	Px.rect(gun, 17 + gx, 19, 12, 1, P.METAL[4])
	Px.rect(gun, 17 + gx, 24, 12, 1, P.METAL[2])
	Px.rect(gun, 17 + gx, 25, 12, 1, P.METAL[1])
	Px.rect(gun, 18 + gx, 22, 9, 1, P.METAL[2])
	var drum := _layer()
	Px.shaded_ellipse(drum, 21.5 + gx, 17.5, 3.2, 2.8, P.BRASS, 1, 4, false, 0.6)
	var shield := _layer()
	Px.rect(shield, 28 + gx, 15, 3, 13, P.METAL[3])
	Px.rect(shield, 28 + gx, 15, 1, 13, P.METAL[4])
	Px.rect(shield, 28 + gx, 15, 3, 1, P.METAL[4])
	Px.rect(shield, 30 + gx, 16, 1, 12, P.METAL[2])
	Px.rect(shield, 29 + gx, 27, 2, 1, P.METAL[1])
	var bar := _layer()
	Px.rect(bar, 31 + gx, 20, 10, 1, P.METAL[4])
	Px.rect(bar, 31 + gx, 21, 10, 1, P.METAL[2])
	Px.rect(bar, 31 + gx, 22, 10, 1, P.METAL[3])
	Px.rect(bar, 31 + gx, 23, 10, 1, P.METAL[1])
	for bx: int in [32, 36]:
		Px.rect(bar, bx + gx, 20, 1, 4, P.BRASS[2])
	Px.rect(bar, 40 + gx, 20, 1, 4, P.METAL[1])
	var F := _layer()
	for part: Image in [pole, base, K, gun, drum, shield, bar]:
		C._layer_on(F, part)
	C._ink(F)
	var mz := Vector2(42 + gx, 21)
	if atk == 0:
		_muzzle(F, mz)
	elif atk == 1:
		_puff(F, mz + Vector2(2, -1), 2.5)
		for c: Vector2 in [Vector2(25, 13), Vector2(19, 11)]:
			C._fx_put(F, roundi(c.x), roundi(c.y), P.BRASS[3])
			C._fx_put(F, roundi(c.x), roundi(c.y) + 1, P.BRASS[1])
	elif atk == 2:
		_puff(F, mz + Vector2(3, -4), 3.0)
		_puff(F, mz + Vector2(0, -9), 2.0)
		C._fx_put(F, 27, 9, P.BRASS[3])
		C._fx_put(F, 27, 10, P.BRASS[1])
	_clip(F)
	return F

## Muzzle flash on empty pixels: a WHITE core, a FIRE[4] tongue between the barrels, FIRE[3] spikes.
static func _muzzle(F: Image, p: Vector2) -> void:
	C._fx_seg(F, p, p + Vector2(5, 0), P.FIRE[4])
	C._fx_seg(F, p + Vector2(0, 1), p + Vector2(5, 1), P.FIRE[4])
	C._fx_seg(F, p + Vector2(1, -1), p + Vector2(4, -4), P.FIRE[3])
	C._fx_seg(F, p + Vector2(1, 2), p + Vector2(4, 5), P.FIRE[3])
	C._fx_put(F, roundi(p.x) + 6, roundi(p.y), P.FIRE[2])
	C._fx_put(F, roundi(p.x) + 6, roundi(p.y) + 1, P.FIRE[2])
	C._fx_put(F, roundi(p.x), roundi(p.y), P.WHITE)
	C._fx_put(F, roundi(p.x) + 1, roundi(p.y), P.WHITE)
	C._fx_put(F, roundi(p.x), roundi(p.y) + 1, P.WHITE)

## Down: notched base, receiver tipped nose-down, a barrel snapped onto the ground, rubble, torn banner,
## a snapped pole with the pennant in the dirt, smoke.
static func _gun_down() -> Image:
	var pole := _layer()
	Px.rect(pole, 15, 22, 2, 8, P.WOOD[2])
	Px.put(pole, 16, 21, P.WOOD[2])
	C._seg(pole, Vector2(3, 40), Vector2(12, 37), P.WOOD[2], 2)
	Px.poly(pole, PackedVector2Array([Vector2(4, 38), Vector2(9, 37.5), Vector2(6, 41.5)]), KEY[2])
	var base := _gun_base(true)
	var K := _layer()
	_banner(K, true)
	var gun := _layer()
	var c := Vector2(22, 24.5)
	var u := Vector2.from_angle(deg_to_rad(22.0))
	var n := Vector2(-u.y, u.x)
	Px.poly(gun, PackedVector2Array([c - u * 6.0 - n * 3.5, c + u * 6.0 - n * 3.5, c + u * 6.0 + n * 3.5,
		c - u * 6.0 + n * 3.5]), P.METAL[3])
	C._seg(gun, c - u * 6.0 - n * 3.0, c + u * 6.0 - n * 3.0, P.METAL[4], 1)
	C._seg(gun, c + u * 6.0 - n * 1.0, c + u * 9.0 - n * 1.0, P.METAL[3], 2)
	var drum := _layer()
	Px.shaded_ellipse(drum, 19.0, 19.5, 3.0, 2.6, P.BRASS, 1, 3, false, 0.6)
	var bar := _layer()
	Px.rect(bar, 33, 39, 9, 1, P.METAL[4])
	Px.rect(bar, 33, 40, 9, 1, P.METAL[2])
	Px.rect(bar, 36, 39, 1, 2, P.BRASS[2])
	var rub := _layer()
	for r: Vector3 in [Vector3(10.5, 40.5, 1.5), Vector3(44.0, 40.0, 1.5), Vector3(30.5, 31.5, 1.2)]:
		Px.shaded_ellipse(rub, r.x, r.y, r.z, r.z, P.STONE, 1, 3, false, 0.5)
	var F := _layer()
	for part: Image in [pole, base, K, gun, drum, bar, rub]:
		C._layer_on(F, part)
	C._ink(F)
	_puff(F, Vector2(25, 16), 3.0)
	_puff(F, Vector2(29, 11), 2.5)
	_puff(F, Vector2(26, 6), 1.8)
	_clip(F)
	return F

# --- Arc turret: a coil mast with insulator rings and a charged sphere, on a stone plinth --------------

const SPARKS := [[Vector2(19, 4), Vector2(29, 10)], [Vector2(28, 3), Vector2(20, 11)],
	[Vector2(30, 6), Vector2(18, 8)], [Vector2(25, 1), Vector2(23, 13)]]
const RINGS := [[28.0, 6.5], [22.0, 5.5], [16.0, 4.5]]

static func _arc_frames() -> Dictionary:
	var idle: Array = []
	for i in 2:
		idle.append(_arc(i * 2, -1))
	var walk: Array = []
	for g in 4:
		walk.append(_arc(g, -1))
	var atk: Array = []
	for a in 3:
		atk.append(_arc(a, a))
	return _pack(idle, walk, atk, _arc_down())

static func _arc_plinth() -> Array:
	var S := _layer()
	Px.poly(S, PackedVector2Array([Vector2(14, 42), Vector2(34, 42), Vector2(32, 35), Vector2(16, 35)]),
		P.STONE[2])
	Px.rect(S, 18, 30, 12, 5, P.STONE[2])
	C._shade_blob(S, 22.0, 33.0, 11.0, 8.0, P.STONE, 1, 3)
	_masonry(S, 30, 41)
	var K := _layer()
	Px.rect(K, 19, 36, 10, 4, KEY[2])
	Px.rect(K, 19, 36, 10, 1, KEY[3])
	Px.rect(K, 19, 39, 10, 1, KEY[1])
	for p: Vector2 in [Vector2(25, 36), Vector2(24, 37), Vector2(23, 38), Vector2(24, 38), Vector2(23, 39)]:
		Px.put(K, roundi(p.x), roundi(p.y), P.WHITE)
	return [S, K]

static func _arc(sp: int, atk: int) -> Image:
	var parts: Array = _arc_plinth()
	var mast := _layer()
	Px.rect(mast, 22, 11, 4, 20, P.METAL[2])
	Px.rect(mast, 22, 11, 1, 20, P.METAL[3])
	Px.rect(mast, 25, 11, 1, 20, P.METAL[1])
	for y in range(12, 30, 2):
		Px.rect(mast, 22, y, 4, 1, P.BRASS[2])
		Px.put(mast, 22, y, P.BRASS[3])
	parts.append(mast)
	for r: Array in RINGS:
		var R := _layer()
		var ry: float = r[0]
		var rx: float = r[1]
		Px.ellipse(R, 24.0, ry, rx, 1.8, P.METAL[2])
		Px.ellipse(R, 24.0, ry - 0.5, rx - 0.8, 1.0, P.METAL[4])
		parts.append(R)
	var orb := _layer()
	if atk >= 0:
		Px.shaded_ellipse(orb, 24.0, 7.5, 4.5, 4.5, P.WATER, 2, 4, false, 0.6)
	else:
		Px.shaded_ellipse(orb, 24.0, 7.5, 4.5, 4.5, P.METAL, 1, 4, false, 0.5)
	Px.put(orb, 22, 5, P.WHITE)
	parts.append(orb)
	var F := _layer()
	for part: Image in parts:
		C._layer_on(F, part)
	C._ink(F)
	if atk < 0:
		var spk: Array = SPARKS[sp % 4]
		for p: Vector2 in spk:
			C._fx_put(F, roundi(p.x), roundi(p.y), P.WHITE)
			C._fx_put(F, roundi(p.x) + 1, roundi(p.y), P.WATER[4])
			C._fx_put(F, roundi(p.x), roundi(p.y) + 1, P.WATER[3])
	else:
		if atk == 0:
			_bolt(F, PackedVector2Array([Vector2(20, 4), Vector2(18, 2), Vector2(19, 0)]))
			_bolt(F, PackedVector2Array([Vector2(28, 10), Vector2(30, 12), Vector2(31, 10)]))
			_bolt(F, PackedVector2Array([Vector2(27, 3), Vector2(29, 1), Vector2(31, 2)]))
		elif atk == 1:
			_bolt(F, PackedVector2Array([Vector2(29, 8), Vector2(33, 5), Vector2(36, 10), Vector2(40, 7),
				Vector2(43, 12), Vector2(47, 9)]))
			_bolt(F, PackedVector2Array([Vector2(36, 10), Vector2(38, 14), Vector2(41, 15)]))
		else:
			_bolt(F, PackedVector2Array([Vector2(29, 9), Vector2(32, 12), Vector2(36, 8), Vector2(39, 13),
				Vector2(43, 10), Vector2(47, 14)]))
			C._burst(F, Vector2(44, 12), true)
		for a in range(0, 360, 30):
			var h := Vector2(24, 7.5) + Vector2.from_angle(deg_to_rad(float(a))) * 6.5
			C._fx_put(F, roundi(h.x), roundi(h.y), P.WATER[3])
	_clip(F)
	return F

## Down: the mast snapped at the plinth and fallen right, ring plates on it, the sphere cracked in the dirt.
static func _arc_down() -> Image:
	var parts: Array = _arc_plinth()
	var stub := _layer()
	Px.rect(stub, 22, 25, 4, 6, P.METAL[2])
	Px.rect(stub, 22, 25, 1, 6, P.METAL[3])
	Px.put(stub, 22, 24, P.METAL[2])
	Px.put(stub, 24, 23, P.METAL[2])
	for y: int in [26, 28]:
		Px.rect(stub, 22, y, 4, 1, P.BRASS[2])
	parts.append(stub)
	var ring := _layer()
	Px.ellipse(ring, 24.0, 28.0, 6.5, 1.8, P.METAL[2])
	Px.ellipse(ring, 24.0, 27.5, 5.7, 1.0, P.METAL[4])
	parts.append(ring)
	var fall := _layer()
	var a := Vector2(28, 31)
	var b := Vector2(40, 38)
	C._seg(fall, a, b, P.METAL[2], 4)
	C._seg(fall, a + Vector2(0, -1), b + Vector2(0, -1), P.METAL[3], 1)
	var dn := (b - a).normalized()
	var nn := Vector2(-dn.y, dn.x)
	for t: float in [0.35, 0.7]:
		var p := a.lerp(b, t)
		C._seg(fall, p - nn * 4.0, p + nn * 3.0, P.METAL[3], 2)
	parts.append(fall)
	var orb := _layer()
	Px.shaded_ellipse(orb, 42.5, 38.0, 3.5, 3.5, P.METAL, 1, 4, false, 0.5)
	C._seg(orb, Vector2(41, 35), Vector2(43, 38), P.INK, 1)
	C._seg(orb, Vector2(43, 38), Vector2(42, 40), P.INK, 1)
	parts.append(orb)
	var F := _layer()
	for part: Image in parts:
		C._layer_on(F, part)
	C._ink(F)
	_puff(F, Vector2(24, 20), 2.5)
	_puff(F, Vector2(27, 15), 2.0)
	_puff(F, Vector2(39, 30), 2.0)
	C._fx_put(F, 46, 33, P.WATER[4])
	C._fx_put(F, 47, 32, P.WHITE)
	_clip(F)
	return F
