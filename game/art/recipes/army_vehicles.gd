extends RefCounted
## Army vehicles and crew-served guns (v0.2.1, art lane L14): code-drawn frames in the house style of
## army_units.gd (one 1 px INK outline per frame, INK seams where parts overlap, top-left light, palette
## ramps only). Team colour is the KEY ramp (r255 g0 b200/210/220/230) on the hull side panels and the gun
## crews' tunics; army_art.gd's team shader turns it into the owner's colour.
##
## Frames are W x H = 96 x 64, facing right (the view flips for left). ORIGIN (48, 56) is the ground
## point: wheels, treads and feet rest on row GROUND (55), the outline sits on row 56, nothing below
## FLOOR_Y. Same API shape as army_units.gd: KINDS, ANIMS, frames(kind) -> {anim: Array[Image]} with
## idle 2, walk 4, attack 3, down 1 frames.
##
## arms_cart (view only) leaves a pennant slot: only the pole is drawn here. Whoever draws the family
## pennant (or the public brass standard) puts its pole top on PENNANT_ANCHOR, which is the top pixel of
## the cart's 2 px pole (columns x and x+1) in every idle / walk / attack frame (the cart never bobs).

const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")
const C = preload("res://game/art/recipes/characters.gd")
const AU = preload("res://game/art/recipes/army_units.gd")
const CV = preload("res://game/art/caravan_art.gd")

const W := 96
const H := 64
const ORIGIN := Vector2i(48, 56)
const GROUND := 55
const FLOOR_Y := 59
const CLEAR := Color(0, 0, 0, 0)
# Team key ramp, identical to army_units.KEY (exact bytes b = 200/210/220/230).
const KEY := [Color(1, 0, 200.25 / 255.0), Color(1, 0, 210.25 / 255.0), Color(1, 0, 220.25 / 255.0),
	Color(1, 0, 230.25 / 255.0)]
const KINDS := ["cannon", "mortar", "artillery", "armored_car", "apc", "light_tank", "heavy_tank",
	"sp_artillery", "bandit_technical", "arms_cart"]
const ANIMS := ["idle", "walk", "attack", "down"]
const COUNTS := {"idle": 2, "walk": 4, "attack": 3, "down": 1}
## Top pixel of the arms cart's pennant pole (pole columns x, x + 1).
const PENNANT_ANCHOR := Vector2i(9, 13)

const TYRE := [Color("#2a2638"), Color("#463e55"), Color("#675c72")]   # = MOUNTAIN[0..2]
const WRECK := [Color("#1d1728"), Color("#3a2c44"), Color("#2c2f45"), Color("#463e55"), Color("#555c78")]

static var _heads := {}

static func frames(kind: String) -> Dictionary:
	if not kind in KINDS:
		return {}
	var out := {}
	for a: String in ANIMS:
		var arr: Array[Image] = []
		for f in int(COUNTS[a]):
			arr.append(_frame(kind, a, f))
		out[a] = arr
	return out

# --- Frame pipeline -----------------------------------------------------------------------------------

static func _frame(kind: String, anim: String, f: int) -> Image:
	var s := {
		"f": f, "walk": anim == "walk", "fire": anim == "attack", "wreck": anim == "down",
		"blink": anim == "idle" and f == 1, "rot": f if anim == "walk" else 0,
		"recoil": [3, 2, 1][f] if anim == "attack" else 0,
		"m": Vector2(-1, -1), "u": Vector2.RIGHT, "gun": "big", "ex": Vector2(-1, -1),
		"smoke": Vector2(48, 40), "ox": -1,
	}
	var im := Px.img(W, H)
	match kind:
		"cannon": _cannon(im, s)
		"mortar": _mortar(im, s)
		"artillery": _artillery(im, s)
		"armored_car": _armored_car(im, s)
		"apc": _apc(im, s)
		"light_tank": _tank(im, s, false)
		"heavy_tank": _tank(im, s, true)
		"sp_artillery": _sp_artillery(im, s)
		"bandit_technical": _technical(im, s)
		"arms_cart": _cart(im, s)
	if s.wreck:
		_char(im)
	CV._outline(im)
	if int(s.ox) >= 0:
		Px.paste(im, CV._ox(int(s.ox)), 71 - CV.OW / 2, GROUND - (CV.OH - 1))
	var ex: Vector2 = s.ex
	if ex.x >= 0.0 and not s.wreck and not s.fire and (s.blink or (s.walk and f % 2 == 1)):
		_behind(im, _puffs([Vector3(ex.x - 2, ex.y - 1, 1.6), Vector3(ex.x - 5, ex.y - 3, 2.2)], P.WOOL, 1))
	if s.fire and (s.m as Vector2).x >= 0.0:
		_fire_fx(im, s)
	if s.wreck:
		_wreck_fx(im, s)
	im.fill_rect(Rect2i(0, FLOOR_Y, W, H - FLOOR_Y), CLEAR)
	return im

static func _L() -> Image:
	return Px.img(W, H)

static func _on(im: Image, L: Image) -> void:
	C._layer_on(im, L)

## Muzzle flash, recoil smoke drifting forward and up.
static func _fire_fx(im: Image, s: Dictionary) -> void:
	var m: Vector2 = s.m
	var u: Vector2 = s.u
	var f: int = s.f
	var mg: bool = s.gun == "mg"
	if f == 0 or (mg and f == 2):
		AU._muzzle_flash(im, m, u)
		if not mg:
			for k in 3:
				var p := m + u * (3.0 + k * 2.0) + Vector2(0, -2 - k)
				C._fx_put(im, roundi(p.x), roundi(p.y), P.FIRE[3])
				C._fx_put(im, roundi(p.x), roundi(p.y + 4 + k * 2), P.FIRE[2])
	var k2 := 0.55 if mg else 1.0
	var pts: Array = []
	match f:
		0:
			pts = [Vector3(m.x + u.x * 9 * k2, m.y + u.y * 9 * k2 - 2, 2.2 * k2 + 0.6)]
		1:
			pts = [Vector3(m.x + u.x * 4, m.y + u.y * 4 - 1, 2.0 * k2 + 0.8),
				Vector3(m.x + u.x * 9 * k2, m.y + u.y * 9 * k2 - 3, 3.0 * k2 + 0.8)]
		2:
			pts = [Vector3(m.x + u.x * 5, m.y + u.y * 5 - 3, 2.4 * k2 + 0.6),
				Vector3(m.x + u.x * 10 * k2, m.y + u.y * 10 * k2 - 6, 3.4 * k2 + 0.7)]
	_behind(im, _puffs(pts, P.WOOL, 1))

## A burning wreck: dark smoke rolling up on the view side, embers in the hull.
static func _wreck_fx(im: Image, s: Dictionary) -> void:
	var b: Vector2 = s.smoke
	var dark := [P.INK_SOFT, P.MOUNTAIN[1], P.MOUNTAIN[2], P.MOUNTAIN[3]]
	_front(im, _puffs([Vector3(b.x + 6, b.y + 3, 1.8), Vector3(b.x + 8, b.y + 1, 2.2)], [P.MOUNTAIN[1], P.MOUNTAIN[2], P.MOUNTAIN[3], P.MOUNTAIN[4]], 0))
	_front(im, _puffs([Vector3(b.x, b.y + 1, 3.6), Vector3(b.x - 2, b.y - 3, 4.6), Vector3(b.x + 1, b.y - 8, 5.0),
		Vector3(b.x - 2, b.y - 13, 5.6), Vector3(b.x - 6, b.y - 18, 5.4), Vector3(b.x - 10, b.y - 22, 4.4),
		Vector3(b.x - 14, b.y - 25, 3.2)], dark, 0))
	for k in 7:
		var x := roundi(b.x - 10 + Px.rand01(k, 3, 71) * 28.0)
		var y := roundi(b.y + 3 + Px.rand01(k, 5, 71) * 6.0)
		if Px.get_a(im, x, y) > 0.5 and Px.get_a(im, x, y - 1) > 0.5:
			Px.put(im, x, y, P.FIRE[3] if k % 2 == 0 else P.EMBER)
			Px.put(im, x, y - 1, P.FIRE[4] if k % 3 == 0 else P.FIRE[2])
	for k in 4:
		C._fx_put(im, roundi(b.x - 6 + k * 5), roundi(b.y - 30 + k * 3), P.EMBER if k % 2 == 0 else P.FIRE[3])

## A smoke cloud: shaded round puffs unioned on one layer, edged with the ramp's darkest tone.
static func _puffs(pts: Array, R: Array, lo: int) -> Image:
	var T := _L()
	for p: Vector3 in pts:
		Px.shaded_ellipse(T, p.x, p.y, p.z, p.z, R, lo + 1, R.size() - 1, false, 0.5)
	CV._outline(T, R[lo])
	return T

static func _behind(im: Image, T: Image) -> void:
	T.blend_rect(im, Rect2i(0, 0, W, H), Vector2i.ZERO)
	im.copy_from(T)

static func _front(im: Image, T: Image) -> void:
	im.blend_rect(T, Rect2i(0, 0, W, H), Vector2i.ZERO)

## Burn the frame: every opaque pixel to a dark wreck tone by brightness, team KEY dimmed to KEY[0].
static func _char(im: Image) -> void:
	var d := im.get_data()
	var k0: Color = KEY[0]
	for i in range(0, d.size(), 4):
		if d[i + 3] < 128:
			continue
		var c: Color
		if d[i] == 255 and d[i + 1] == 0:
			c = k0
		else:
			var l := (d[i] * 0.3 + d[i + 1] * 0.59 + d[i + 2] * 0.11) / 255.0
			var px := (i / 4) % W
			var py := (i / 4) / W
			var j := clampi(int(l * 6.0) + (1 if Px.hash3(px, py, 17) % 11 == 0 else 0), 0, 4)
			c = WRECK[j]
		d[i] = c.r8; d[i + 1] = c.g8; d[i + 2] = c.b8; d[i + 3] = 255
	im.set_data(W, H, false, Image.FORMAT_RGBA8, d)

# --- Shared parts ---------------------------------------------------------------------------------------

## Lit top/left edge, shaded bottom/right edge on one flat part layer (its own silhouette only).
static func _bevel(L: Image, hi: Color, lo: Color) -> void:
	var r := L.get_used_rect()
	var d := L.get_data()
	var row := W * 4
	for y in range(r.position.y, r.end.y):
		for x in range(r.position.x, r.end.x):
			var i := (y * W + x) * 4 + 3
			if d[i] < 128:
				continue
			if (y == 0 or d[i - row] < 128) or (x == 0 or d[i - 4] < 128):
				L.set_pixel(x, y, hi)
			elif (y == H - 1 or d[i + row] < 128) or (x == W - 1 or d[i + 4] < 128):
				L.set_pixel(x, y, lo)

static func _plate(pts: Array, R: Array, i: int, dy: int = 0) -> Image:
	var L := _L()
	var pv := PackedVector2Array()
	for p: Vector2 in pts:
		pv.append(p + Vector2(0, dy))
	Px.poly(L, pv, R[i])
	_bevel(L, R[mini(i + 1, R.size() - 1)], R[maxi(i - 1, 0)])
	return L

## Team panel on a hull side: lit top row, dark bottom row and right column.
static func _panel(L: Image, x: int, y: int, w: int, h: int) -> void:
	Px.rect(L, x, y, w, h, KEY[2])
	Px.rect(L, x, y, w, 1, KEY[3])
	Px.rect(L, x, y + h - 1, w, 1, KEY[1])
	Px.rect(L, x + w - 1, y + 1, 1, h - 1, KEY[1])

## Recolour opaque pixels of a horizontal run (panel seams, slats).
static func _tint_row(L: Image, x0: int, x1: int, y: int, c: Color) -> void:
	for x in range(x0, x1 + 1):
		Px.tint(L, x, y, c)

## Round tube along x (cannon / barrels): radius r0 at x0 tapering to r1, lit from the top.
static func _tube(L: Image, x0: int, x1: int, cy: float, r0: float, r1: float, R: Array, rings: Array) -> void:
	for x in range(x0, x1 + 1):
		var t := float(x - x0) / maxf(x1 - x0, 1)
		var rad := lerpf(r0, r1, t)
		var ring: bool = (x - x0) in rings
		if ring:
			rad += 0.8
		for y in range(floori(cy - rad), ceili(cy + rad)):
			var o := (y + 0.5 - cy) / rad
			var c: Color = R[3] if o < -0.45 else (R[2] if o < 0.25 else R[1])
			if ring:
				c = R[1] if o < 0.25 else R[0]
			Px.put(L, x, y, c)

## Thick straight barrel from a to b (any angle): body, lit top line, shaded underside.
static func _barrel(L: Image, a: Vector2, b: Vector2, w: int, R: Array) -> void:
	var n := (b - a).normalized().orthogonal()      # orthogonal of a rightward vector points up
	if n.y > 0.0:
		n = -n
	C._seg(L, a, b, R[2], w)
	C._seg(L, a + n * (w / 2), b + n * (w / 2), R[3], 1)
	if w >= 3:
		C._seg(L, a - n * (w / 2), b - n * (w / 2), R[1], 1)

## Rubber tyre with a steel rim; four tread lugs and four rim bolts turn with `rot` (walk frame).
static func _tyre(L: Image, cx: float, cy: float, r: float, rot: int) -> void:
	for y in range(floori(cy - r), ceili(cy + r)):
		for x in range(floori(cx - r), ceili(cx + r)):
			var dx := x + 0.5 - cx
			var dy := y + 0.5 - cy
			var dd := sqrt(dx * dx + dy * dy)
			if dd > r:
				continue
			var lit := dx + dy < -r * 0.6
			var c: Color
			if dd > r - 2.2:
				c = TYRE[2] if lit else (TYRE[0] if dx + dy > r * 0.7 else TYRE[1])
			elif dd > r - 3.2:
				c = P.METAL[1]
			else:
				c = P.METAL[3] if lit else P.METAL[2]
			Px.put(L, x, y, c)
	Px.rect(L, roundi(cx) - 1, roundi(cy) - 1, 2, 2, P.METAL[4])
	for k in 4:
		var a := deg_to_rad(rot * 22.5 + k * 90.0)
		var p := Vector2(cx, cy) + Vector2(cos(a), sin(a)) * (r - 1.0)
		Px.put(L, floori(p.x), floori(p.y), TYRE[2])
		var q := Vector2(cx, cy) + Vector2(cos(a + 0.785), sin(a + 0.785)) * (r - 4.2)
		Px.put(L, floori(q.x), floori(q.y), P.METAL[1])

## Wooden spoked wheel with an iron tyre; eight spokes turn 11.25 deg per walk frame (4 frames = 1 gap).
static func _spokes(L: Image, cx: float, cy: float, r: float, rot: int, R: Array) -> void:
	for y in range(floori(cy - r), ceili(cy + r)):
		for x in range(floori(cx - r), ceili(cx + r)):
			var dx := x + 0.5 - cx
			var dy := y + 0.5 - cy
			var dd := sqrt(dx * dx + dy * dy)
			if dd > r or dd < r - 2.6:
				continue
			var lit := dx + dy < 0.0
			var c: Color = (P.METAL[2] if lit else P.METAL[1]) if dd > r - 1.0 else (R[3] if lit else R[1])
			Px.put(L, x, y, c)
	var c0 := Vector2(cx, cy)
	for k in 8:
		var a := deg_to_rad(rot * 11.25 + k * 45.0)
		var e := c0 + Vector2(cos(a), sin(a)) * (r - 2.0)
		C._seg(L, c0, e, R[2] if k % 2 == 0 else R[3], 1)
	Px.ellipse(L, cx, cy, 2.2, 2.2, R[1])
	Px.put(L, floori(cx) - 1, floori(cy) - 1, R[3])

## Track band (stadium) from x0..x1, rows y0..y1, with nw road wheels. Tooth dots run along the top and
## bottom runs and scroll one pixel per walk frame (top forward, bottom back), a 4-frame cycle.
static func _tread(L: Image, x0: int, x1: int, y0: int, y1: int, rot: int, nw: int) -> void:
	var h := y1 - y0 + 1
	var rr := h / 2.0
	Px.rect(L, x0 + floori(rr), y0, x1 - x0 + 1 - 2 * floori(rr), h, TYRE[1])
	Px.ellipse(L, x0 + rr, y0 + rr, rr, rr, TYRE[1])
	Px.ellipse(L, x1 + 1 - rr, y0 + rr, rr, rr, TYRE[1])
	Px.rect(L, x0 + 3, y0 + 2, x1 - x0 - 5, h - 4, TYRE[0])
	var wr := (h - 5) / 2.0
	for k in nw:
		var wx := lerpf(x0 + rr, x1 + 1 - rr, float(k) / (nw - 1))
		var big := k == 0 or k == nw - 1
		var rw := wr - (0.0 if big else 0.6)
		Px.shaded_ellipse(L, wx, y0 + rr + (0.0 if big else 0.5), rw, rw, P.METAL, 1, 3, false, 0.4)
		Px.put(L, floori(wx), floori(y0 + rr), P.METAL[4] if big else P.METAL[0])
	_tint_row(L, x0 + floori(rr) - 1, x1 - floori(rr) + 1, y0, TYRE[2])
	for x in range(x0 + floori(rr) - 1, x1 - floori(rr) + 2):
		if posmod(x - rot, 4) < 2:
			Px.tint(L, x, y0 + 1, P.MOUNTAIN[4])
		if posmod(x + rot, 4) < 2:
			Px.tint(L, x, y1 - 1, P.MOUNTAIN[4])

static func _exhaust(L: Image, x: int, y: int) -> void:
	Px.rect(L, x, y, 2, 4, P.METAL[1])
	Px.rect(L, x, y, 2, 1, P.METAL[3])

# --- Crew (soldier scale, army_units proportions) -------------------------------------------------------

## Cached heads: era1 tricorn, era2 steel helmet, bandit thug / sapper. All 26x25 with the face at HEAD_P.
static func _hd(kind: String, blink: bool) -> Image:
	var key := "%s/%s" % [kind, blink]
	if _heads.has(key):
		return _heads[key]
	var im: Image
	match kind:
		"era1": im = AU._head("rifleman", blink)
		"thug": im = AU._head("bandit_thug", blink)
		"sapper": im = AU._head("bandit_sapper", blink)
		_:
			im = Px.img(AU.HEAD_W, AU.HEAD_H)
			im.blit_rect(C._head_colonist(blink), Rect2i(0, 0, 20, 20), AU.HEAD_P)
			var hx := AU.HEAD_P.x
			var hy := AU.HEAD_P.y
			var T := Px.img(AU.HEAD_W, AU.HEAD_H)
			Px.shaded_ellipse(T, hx + 10.0, hy + 6.5, 10.5, 7.5, P.STONE, 1, 4, false, 0.4)
			T.fill_rect(Rect2i(0, hy + 7, AU.HEAD_W, AU.HEAD_H - hy - 7), CLEAR)
			Px.rect(T, hx - 1, hy + 6, 23, 2, P.STONE[1])
			Px.rect(T, hx - 1, hy + 6, 23, 1, P.STONE[2])
			im.blend_rect(T, Rect2i(0, 0, AU.HEAD_W, AU.HEAD_H), Vector2i.ZERO)
	_heads[key] = im
	return im

## One crewman, feet on row `feet`, centred on cx. pose: 0 stand, 1 both hands forward (rammer, linstock),
## 2 kneel and aim / lay the gun, 3 carry (ball or shell held at the chest), 4 arms raised (pintle gun).
static func _crew(im: Image, cx: int, feet: int, head: Image, cloth: Array, legs: Array, pose: int,
		s: Dictionary, prop: String = "") -> void:
	var f: int = s.f
	var walk: bool = s.walk
	var kneel := pose == 2
	var cy := float(feet - 8 + (3 if kneel else 0))
	var c := Vector2(cx, cy)
	var fh := c + Vector2(-6, 3)
	var nh := c + Vector2(6, 3)
	match pose:
		1: fh = c + Vector2(4, -1); nh = c + Vector2(8, 0)
		2: fh = c + Vector2(6, -2); nh = c + Vector2(8, -1)
		3: fh = c + Vector2(4, 1); nh = c + Vector2(7, 1)
		4: fh = c + Vector2(4, -7); nh = c + Vector2(7, -6)
	var sx := 0
	var la := 0
	var lb := 0
	if walk and not kneel:
		sx = [1, 0, -1, 0][f]
		la = [0, 1, 0, 0][f]
		lb = [0, 0, 0, 1][f]
	var L := _L()
	C._arm(L, c + Vector2(-3.5, -3), fh, cloth[1], P.SKIN[1], P.SKIN[2])
	_on(im, L)
	L = _L()
	if kneel:
		Px.rect(L, cx - 8, feet - 2, 9, 3, legs[0])
		Px.rect(L, cx - 8, feet - 2, 9, 1, legs[1])
		C._seg(L, Vector2(cx + 1, cy + 3), Vector2(cx + 5, feet - 4), legs[0], 3)
		C._leg(L, cx + 4, feet - 4, feet, legs[0], legs[1])
	else:
		C._leg(L, cx - 4 + sx, int(cy) + 4, feet - la, legs[0], legs[1])
		C._leg(L, cx + 1 - sx, int(cy) + 4, feet - lb, legs[0], legs[1])
	C._torso(L, cx, cy, 0, cloth, false)
	var hb := 1 if walk and f % 2 == 1 else 0
	L.blend_rect(head, Rect2i(0, 0, AU.HEAD_W, AU.HEAD_H), Vector2i(cx - 9 - AU.HEAD_P.x, int(cy) - 21 + hb - AU.HEAD_P.y))
	_on(im, L)
	if prop != "":
		L = _L()
		match prop:
			"rammer":
				C._seg(L, c + Vector2(-5, 9), c + Vector2(15, -11), P.WOOD[3], 1)
				C._seg(L, c + Vector2(-4, 9), c + Vector2(16, -11), P.WOOD[2], 1)
				Px.ellipse(L, cx + 16.5, cy - 11.5, 2.2, 2.2, P.WOOL[0])
				Px.put(L, cx + 15, cy - 13, P.WOOL[1])
			"linstock":
				C._seg(L, c + Vector2(2, 8), c + Vector2(11, -10), P.WOOD[2], 1)
				Px.put(L, cx + 11, int(cy) - 11, P.FIRE[3])
				Px.put(L, cx + 12, int(cy) - 11, P.EMBER)
			"ball":
				Px.shaded_ellipse(L, cx + 6.0, cy + 0.5, 2.6, 2.6, P.METAL, 0, 2, false, 0.5)
			"shell":
				Px.rect(L, cx + 2, int(cy) - 1, 8, 3, P.BRASS[2])
				Px.rect(L, cx + 2, int(cy) - 1, 8, 1, P.BRASS[3])
				Px.rect(L, cx + 10, int(cy) - 1, 2, 3, P.METAL[2])
		_on(im, L)
	L = _L()
	C._arm(L, c + Vector2(3, -3), nh, cloth[2], P.SKIN[2], P.SKIN[3])
	_on(im, L)

const LEGS_E1 := [Color("#3b2330"), Color("#66393a")]          # LEATHER[0..1] breeches
const LEGS_E2 := [Color("#474e69"), Color("#6b7690")]          # STONE[1..2] field trousers
const LEGS_BANDIT := [Color("#4f3032"), Color("#77493b")]      # BARK[1..2]

# --- Crew guns ------------------------------------------------------------------------------------------

## Era 1 field cannon: bronze barrel on a wooden carriage and trail, big spoked wheel, crew of 3.
static func _cannon(im: Image, s: Dictionary) -> void:
	var r: int = s.recoil
	var wr: bool = s.wreck
	var hd := _hd("era1", s.blink)
	if not wr:
		_crew(im, 64, GROUND, hd, KEY, LEGS_E1, 3, s, "ball")
	var L := _L()
	if wr:
		C._seg(L, Vector2(22, 54), Vector2(50, 47), P.WOOD[2], 4)
	else:
		C._seg(L, Vector2(22, 53), Vector2(50, 42), P.WOOD[2], 4)
		C._seg(L, Vector2(22, 51), Vector2(50, 40), P.WOOD[3], 1)
	Px.rect(L, 18, 52, 6, 3, P.WOOD[1])
	var cy := 40 if not wr else 46
	_box(L, 44, cy - 2, 20, 7, P.WOOD, 2)
	Px.rect(L, 46, cy, 16, 1, P.METAL[1])
	_on(im, L)
	L = _L()
	var bx := 40 - r
	var by := 36.5 if not wr else 44.5
	if wr:
		_barrel(L, Vector2(42, 43), Vector2(74, 50), 5, P.BRASS)
	else:
		_tube(L, bx, bx + 38, by, 4.2, 2.8, P.BRASS, [6, 7, 20, 35, 36])
		Px.ellipse(L, bx - 1.5, by, 2.2, 2.2, P.BRASS[2])
		Px.put(L, bx - 2, int(by) - 1, P.BRASS[3])
	_on(im, L)
	L = _L()
	if wr:
		_spokes(L, 56, 50, 6.0, 2, P.WOOD)
	else:
		_spokes(L, 54, 46.5, 9.0, s.rot, P.WOOD)
	_on(im, L)
	if not wr:
		_crew(im, 33, GROUND, hd, KEY, LEGS_E1, 2, s)
		_crew(im, 12, GROUND, hd, KEY, LEGS_E1, 1, s, "rammer")
	s.m = Vector2(bx + 39, by - 0.5)
	s.smoke = Vector2(54, 40)

## Era 1 mortar: squat iron tube at 45 degrees in a wooden bed, a pile of shot, crew of 2.
static func _mortar(im: Image, s: Dictionary) -> void:
	var r: int = s.recoil
	var wr: bool = s.wreck
	var hd := _hd("era1", s.blink)
	var u := Vector2(0.707, -0.707) if not wr else Vector2(0.95, -0.31)
	var base := Vector2(54, 46) if not wr else Vector2(52, 49)
	var L := _L()
	var a := base - u * (3.0 + r)
	var b := base + u * (11.0 - r)
	C._seg(L, a, b, P.METAL[2], 9)
	var n := Vector2(-0.707, -0.707) if not wr else Vector2(-0.31, -0.95)
	C._seg(L, a + n * 3.0, b + n * 3.0, P.METAL[3], 2)
	C._seg(L, a - n * 3.0, b - n * 3.0, P.METAL[1], 2)
	C._seg(L, b - n * 6.0, b + n * 6.0, P.METAL[3], 2)
	C._seg(L, b - n * 6.0 - u, b + n * 6.0 - u, P.METAL[1], 1)
	var mid := base + u * (4.0 - r)
	C._seg(L, mid - n * 5.0, mid + n * 5.0, P.METAL[1], 1)
	Px.ellipse(L, b.x + u.x * 1.2, b.y + u.y * 1.2, 3.4, 2.6, P.INK_SOFT)
	_on(im, L)
	L = _L()
	_box(L, 42, 46, 24, 10, P.WOOD, 2)
	Px.rect(L, 47, 46, 2, 10, P.METAL[1])
	Px.rect(L, 59, 46, 2, 10, P.METAL[1])
	Px.ellipse(L, 54.5, 47.5, 2.2, 2.2, P.METAL[3])
	_on(im, L)
	for p: Vector3 in ([Vector3(72.5, 52.5, 2.8), Vector3(78.5, 52.5, 2.8), Vector3(75.5, 48.0, 2.8)] if not wr
			else [Vector3(74.5, 53.0, 2.6), Vector3(84.5, 53.0, 2.6)]):
		L = _L()
		Px.shaded_ellipse(L, p.x, p.y, p.z, p.z, P.METAL, 0, 3, false, 0.45)
		_on(im, L)
	if not wr:
		_crew(im, 34, GROUND, hd, KEY, LEGS_E1, 1, s, "linstock")
		_crew(im, 18, GROUND, hd, KEY, LEGS_E1, 3, s, "ball")
	s.m = b + u * 1.5
	s.u = u
	s.smoke = Vector2(54, 44)

## Era 2 towed field gun: long steel barrel on a recoil sleeve, gun shield, spoked steel-tyred wheel,
## split trail on the ground; 3 of the 4 crew shown (loader with a shell, layer kneeling, a spotter).
static func _artillery(im: Image, s: Dictionary) -> void:
	var r: int = s.recoil
	var wr: bool = s.wreck
	var hd := _hd("era2", s.blink)
	var u := Vector2(0.985, -0.174) if not wr else Vector2(0.97, 0.24)
	var pv := Vector2(50, 38) if not wr else Vector2(50, 44)
	if not wr:
		_crew(im, 44, GROUND, hd, KEY, LEGS_E2, 3, s, "shell")
	var L := _L()
	C._seg(L, Vector2(18, 53), Vector2(50, 43), P.METAL[1], 3)
	C._seg(L, Vector2(19, 51), Vector2(50, 41), P.METAL[2], 1)
	Px.rect(L, 16, 51, 4, 5, P.METAL[1])
	_on(im, L)
	L = _L()
	_barrel(L, pv - u * (7.0 + r), pv + u * (37.0 - r), 3, P.METAL)
	_on(im, L)
	L = _L()
	_barrel(L, pv - u * 5.0, pv + u * 12.0, 5, P.METAL)
	Px.rect(L, 44, int(pv.y) + 2, 12, 3, P.METAL[1])
	_on(im, L)
	L = _plate([Vector2(56, 27), Vector2(60, 25), Vector2(61, 25), Vector2(61, 47), Vector2(56, 47)]
		if not wr else [Vector2(58, 37), Vector2(63, 36), Vector2(66, 50), Vector2(61, 51)], P.METAL, 2)
	_on(im, L)
	L = _L()
	_spokes(L, 54, 46.5, 9.0, s.rot, P.WOOD)
	if wr:
		L.fill_rect(Rect2i(54, 38, 12, 7), CLEAR)
	_on(im, L)
	if not wr:
		_crew(im, 28, GROUND, hd, KEY, LEGS_E2, 2, s)
		_crew(im, 12, GROUND, hd, KEY, LEGS_E2, 0, s)
	s.m = pv + u * (38.0 - r)
	s.u = u
	s.smoke = Vector2(52, 42)

static func _box(im: Image, x: int, y: int, w: int, h: int, R: Array, i: int) -> void:
	Px.rect(im, x, y, w, h, R[i])
	Px.rect(im, x, y, w, 1, R[mini(i + 1, R.size() - 1)])
	Px.rect(im, x, y, 1, h, R[mini(i + 1, R.size() - 1)])
	Px.rect(im, x, y + h - 1, w, 1, R[maxi(i - 1, 0)])
	Px.rect(im, x + w - 1, y + 1, 1, h - 1, R[maxi(i - 1, 0)])

# --- Vehicles -------------------------------------------------------------------------------------------

## Armored car: tall riveted body, three big road wheels, small domed turret with a short gun.
static func _armored_car(im: Image, s: Dictionary) -> void:
	var r: int = [1, 0, 1][s.f] if s.fire else 0
	var wr: bool = s.wreck
	var dy: int = [0, 1, 0, 1][s.f] if s.walk else (2 if wr else 0)
	var L := _L()
	if not wr:
		Px.shaded_ellipse(L, 45, 26.5 + dy, 9.5, 6.5, P.METAL, 1, 3, false, 0.4)
		L.fill_rect(Rect2i(0, 27 + dy, W, H), CLEAR)
		Px.rect(L, 40, 19 + dy, 5, 1, P.METAL[4])
		_barrel(L, Vector2(53 - r, 23 + dy), Vector2(66 - r, 23 + dy), 2, P.METAL)
		_on(im, L)
	L = _plate([Vector2(16, 30), Vector2(21, 26), Vector2(62, 26), Vector2(72, 31), Vector2(81, 38),
		Vector2(81, 46), Vector2(16, 46)], P.METAL, 2, dy)
	_tint_row(L, 17, 80, 43 + dy, P.METAL[1])
	_panel(L, 24, 31 + dy, 34, 8)
	for x: int in [22, 62, 70]:
		Px.put(L, x, 33 + dy, P.METAL[4])
		Px.put(L, x, 40 + dy, P.METAL[4])
	C._seg(L, Vector2(65, 33 + dy), Vector2(71, 36 + dy), P.INK_SOFT, 1)
	Px.rect(L, 78, 39 + dy, 2, 2, P.BRASS[3])
	_exhaust(L, 14, 38 + dy)
	if wr:
		Px.rect(L, 40, 26 + dy, 9, 2, P.METAL[1])
	_on(im, L)
	for wx: int in [28, 48, 68]:
		L = _L()
		if wr and wx == 68:
			_tyre(L, wx + 6, 51.0, 4.5, 1)
		else:
			_tyre(L, wx, 48.0 if not wr else 49.0, 7.0, s.rot)
		_on(im, L)
	s.m = Vector2(67 - r, 22.5 + dy)
	s.gun = "mg"
	s.ex = Vector2(14, 38 + dy)
	s.smoke = Vector2(44, 38)

## APC: long tall box hull, four wheels, rear door, roof MG behind a small shield with a helmeted gunner.
static func _apc(im: Image, s: Dictionary) -> void:
	var r: int = [1, 0, 1][s.f] if s.fire else 0
	var wr: bool = s.wreck
	var dy: int = [0, 1, 0, 1][s.f] if s.walk else (2 if wr else 0)
	if not wr:
		_crew(im, 50, 46 + dy, _hd("era2", s.blink), KEY, LEGS_E2, 4, s)
	var L := _L()
	if not wr:
		C._seg(L, Vector2(52, 26 + dy), Vector2(52, 20 + dy), P.METAL[1], 1)
		_barrel(L, Vector2(46 - r, 19 + dy), Vector2(70 - r, 19 + dy), 2, P.METAL)
		Px.rect(L, 46 - r, 18 + dy, 6, 3, P.METAL[1])
		Px.rect(L, 57, 14 + dy, 2, 9, P.METAL[2])
		Px.rect(L, 57, 14 + dy, 1, 9, P.METAL[3])
		_on(im, L)
	L = _plate([Vector2(10, 26), Vector2(68, 26), Vector2(85, 37), Vector2(85, 47), Vector2(10, 47)],
		P.METAL, 2, dy)
	_panel(L, 28, 31 + dy, 34, 9)
	for y: int in [29, 44]:
		_tint_row(L, 13, 22, y + dy, P.METAL[1])
	for y in range(29, 45):
		Px.tint(L, 13, y + dy, P.METAL[1])
		Px.tint(L, 22, y + dy, P.METAL[1])
	Px.rect(L, 19, 36 + dy, 2, 2, P.BRASS[3])
	for x: int in [30, 40, 50]:
		Px.rect(L, x, 28 + dy, 4, 1, P.INK_SOFT)
	C._seg(L, Vector2(70, 30 + dy), Vector2(76, 34 + dy), P.INK_SOFT, 1)
	_tint_row(L, 11, 84, 44 + dy, P.METAL[1])
	Px.rect(L, 46, 25 + dy, 10, 1, P.METAL[3])
	_on(im, L)
	for wx: int in [22, 36, 62, 76]:
		L = _L()
		_tyre(L, wx, 49.5, 5.5, s.rot)
		_on(im, L)
	s.m = Vector2(71 - r, 18.5 + dy)
	s.gun = "mg"
	s.ex = Vector2(10, 32 + dy)
	s.smoke = Vector2(46, 40)

## Tanks: a low hull over a full tread band, a turret and a barrel. The heavy tank is the same parts
## bigger: taller treads, an angular turret with a mantlet, a long barrel ending in a muzzle brake.
static func _tank(im: Image, s: Dictionary, heavy: bool) -> void:
	var r: int = s.recoil
	var wr: bool = s.wreck
	var L := _L()
	if heavy:
		var t := 0 if not wr else 2
		var bend := 0.0 if not wr else 6.0
		_barrel(L, Vector2(64 - r, 23 + t), Vector2(87 - r, 23 + t + bend), 3, P.METAL)
		if not wr:
			Px.rect(L, 85 - r, 20, 5, 7, P.METAL[2])
			Px.rect(L, 85 - r, 20, 5, 1, P.METAL[3])
			Px.rect(L, 87 - r, 21, 1, 5, P.METAL[0])
		_on(im, L)
		L = _plate([Vector2(28, 19 + t), Vector2(54, 18 + t), Vector2(62, 22 + t), Vector2(62, 30 + t),
			Vector2(26, 30 + t)], P.METAL, 2)
		Px.rect(L, 60, 20 + t, 5, 8, P.METAL[2])
		Px.rect(L, 60, 20 + t, 5, 1, P.METAL[3])
		Px.rect(L, 36, 16 + t, 8, 3, P.METAL[2])
		Px.rect(L, 36, 16 + t, 8, 1, P.METAL[3])
		_tint_row(L, 29, 59, 26 + t, P.METAL[1])
		_on(im, L)
		L = _plate([Vector2(4, 30), Vector2(58, 29), Vector2(84, 35), Vector2(84, 42), Vector2(4, 42)], P.METAL, 2)
		_panel(L, 14, 32, 42, 7)
		_exhaust(L, 6, 25)
		_on(im, L)
		L = _L()
		_tread(L, 6, 80, 40, GROUND, s.rot, 6)
		_on(im, L)
		s.m = Vector2(91 - r, 23.5)
		s.ex = Vector2(6, 25)
		s.smoke = Vector2(40, 34)
	else:
		var t := 0 if not wr else 2
		_barrel(L, Vector2(56 - r, 32 + t), Vector2(73 - r, 32 + t + (4 if wr else 0)), 2, P.METAL)
		_on(im, L)
		L = _L()
		Px.shaded_ellipse(L, 47, 37.5 + t, 11, 8, P.METAL, 1, 3, false, 0.4)
		L.fill_rect(Rect2i(0, 37 + t, W, H), CLEAR)
		Px.rect(L, 42, 29 + t, 4, 1, P.METAL[4])
		_on(im, L)
		L = _plate([Vector2(14, 37), Vector2(62, 36), Vector2(80, 41), Vector2(80, 46), Vector2(14, 46)], P.METAL, 2)
		_panel(L, 24, 38, 34, 5)
		_exhaust(L, 16, 32)
		_on(im, L)
		L = _L()
		_tread(L, 16, 78, 45, GROUND, s.rot, 5)
		_on(im, L)
		s.m = Vector2(74 - r, 32.5)
		s.ex = Vector2(16, 32)
		s.smoke = Vector2(44, 38)

## Self-propelled gun: tracked hull, armoured casemate, big barrel elevated 30 degrees with a muzzle brake.
static func _sp_artillery(im: Image, s: Dictionary) -> void:
	var r: int = s.recoil
	var wr: bool = s.wreck
	var u := Vector2(0.866, -0.5) if not wr else Vector2(0.97, 0.22)
	var pv := Vector2(54, 30) if not wr else Vector2(54, 33)
	var L := _L()
	var e := pv + u * (34.0 - r)
	_barrel(L, pv - u * (4.0 + r), e, 3, P.METAL)
	if not wr:
		var n := Vector2(-u.y, u.x)
		C._seg(L, e - n * 2.5, e + n * 2.5 + u * 0.0, P.METAL[2], 3)
		C._seg(L, e - n * 2.5 - u * 2.0, e + n * 2.5 - u * 2.0, P.METAL[3], 1)
	_on(im, L)
	L = _plate([Vector2(18, 26), Vector2(50, 25), Vector2(60, 31), Vector2(60, 37), Vector2(18, 37)], P.METAL, 2)
	Px.ellipse(L, pv.x + 2.0, pv.y + 1.0, 4.0, 4.0, P.METAL[2])
	Px.put(L, int(pv.x), int(pv.y) - 2, P.METAL[3])
	_panel(L, 22, 29, 26, 6)
	_on(im, L)
	L = _plate([Vector2(12, 37), Vector2(66, 36), Vector2(82, 41), Vector2(82, 46), Vector2(12, 46)], P.METAL, 2)
	_tint_row(L, 13, 81, 43, P.METAL[1])
	_exhaust(L, 13, 32)
	_on(im, L)
	L = _L()
	_tread(L, 14, 80, 45, GROUND, s.rot, 6)
	_on(im, L)
	s.m = e + u * 2.0
	s.u = u
	s.ex = Vector2(13, 32)
	s.smoke = Vector2(40, 38)

## Bandit technical: a beat-up pickup (faded paint, rust, a plank-patched bed, ragged tarp), an MG on a
## tall pintle in the bed with a gunner, a driver behind a cracked window, a daubed team stripe on the door.
static func _technical(im: Image, s: Dictionary) -> void:
	var r: int = [1, 0, 1][s.f] if s.fire else 0
	var wr: bool = s.wreck
	var dy: int = [0, 1, 0, 1][s.f] if s.walk else (2 if wr else 0)
	if not wr:
		_crew(im, 54, 46 + dy, _hd("sapper", s.blink), KEY, LEGS_BANDIT, 0, s)
		_crew(im, 13, 45 + dy, _hd("thug", s.blink), KEY, LEGS_BANDIT, 1, s)
		var L0 := _L()
		C._seg(L0, Vector2(30, 44 + dy), Vector2(30, 33 + dy), P.METAL[1], 1)
		_barrel(L0, Vector2(23 - r, 31 + dy), Vector2(52 - r, 31 + dy), 2, P.METAL)
		Px.rect(L0, 24 - r, 30 + dy, 9, 4, P.METAL[1])
		Px.rect(L0, 24 - r, 30 + dy, 9, 1, P.METAL[3])
		Px.rect(L0, 27 - r, 34 + dy, 3, 2, P.BRASS[2])
		_on(im, L0)
	var L := _L()
	var cab := _plate([Vector2(42, 28), Vector2(56, 28), Vector2(64, 37), Vector2(64, 47), Vector2(42, 47)],
		P.GRAVEL, 2, dy)
	if not wr:
		Px.poly(cab, PackedVector2Array([Vector2(46, 31 + dy), Vector2(55, 31 + dy), Vector2(60, 36 + dy),
			Vector2(46, 36 + dy)]), P.STONE[1])
		_tint_row(cab, 46, 55, 31 + dy, P.STONE[0])
		C._seg(cab, Vector2(49, 32 + dy), Vector2(53, 35 + dy), P.STONE[3], 1)
		Px.put(cab, 51, 32 + dy, P.STONE[3])
	L.blend_rect(cab, Rect2i(0, 0, W, H), Vector2i.ZERO)
	_panel(L, 43, 39 + dy, 19, 3)
	L.set_pixel(52, 39 + dy, P.GRAVEL[2])
	L.set_pixel(58, 41 + dy, P.GRAVEL[1])
	var hood := _plate([Vector2(63, 37), Vector2(78, 38), Vector2(84, 41), Vector2(84, 47), Vector2(63, 47)],
		P.GRAVEL, 2, dy)
	L.blend_rect(hood, Rect2i(0, 0, W, H), Vector2i.ZERO)
	Px.rect(L, 85, 42 + dy, 2, 5, P.METAL[1])
	Px.rect(L, 81, 40 + dy, 2, 1, P.BRASS[3])
	var bed := _plate([Vector2(8, 36), Vector2(43, 36), Vector2(43, 47), Vector2(8, 47)], P.PLANK, 2, dy)
	L.blend_rect(bed, Rect2i(0, 0, W, H), Vector2i.ZERO)
	_tint_row(L, 9, 42, 40 + dy, P.PLANK[0])
	_tint_row(L, 9, 42, 44 + dy, P.PLANK[0])
	L.fill_rect(Rect2i(18, 36 + dy, 4, 2), CLEAR)
	Px.rect(L, 6, 42 + dy, 2, 4, P.METAL[1])
	for k in 22:
		var x := 9 + (Px.hash3(k, 1, 33) % 76)
		var y := 37 + (Px.hash3(k, 2, 33) % 9) + dy
		if Px.get_a(L, x, y) > 0.5 and not (L.get_pixel(x, y).r8 == 255 and L.get_pixel(x, y).g8 == 0):
			Px.put(L, x, y, P.DIRT[1] if k % 3 else P.ROOF[3])
			Px.tint(L, x + 1, y, P.DIRT[2])
	_on(im, L)
	L = _L()
	Px.poly(L, PackedVector2Array([Vector2(8, 35 + dy), Vector2(17, 35 + dy), Vector2(16, 40 + dy),
		Vector2(14, 38 + dy), Vector2(12, 42 + dy), Vector2(10, 39 + dy), Vector2(8, 41 + dy)]), P.CANVAS[1])
	_tint_row(L, 8, 17, 35 + dy, P.CANVAS[2])
	_on(im, L)
	for wx: int in [24, 70]:
		L = _L()
		if wr and wx == 24:
			_tyre(L, wx, 50.0, 5.5, 2)
		else:
			_tyre(L, wx, 48.0, 7.0, s.rot)
		_on(im, L)
	s.m = Vector2(53 - r, 30.5 + dy)
	s.gun = "mg"
	s.ex = Vector2(6, 44 + dy)
	s.smoke = Vector2(40, 40)

## Arms cart (view only): canvas-covered wagon on two spoked wheels, shafts to a walking ox (caravan_art's
## ox, pasted after the outline so it keeps its own ink). A 2 px pennant pole on the rear corner; its top
## pixel is PENNANT_ANCHOR. The flag itself is drawn by whoever owns the family / public banner.
static func _cart(im: Image, s: Dictionary) -> void:
	var wr: bool = s.wreck
	var L := _L()
	Px.shaded_ellipse(L, 28, 38.5, 21, 15, P.CANVAS, 1, 3, false, 0.5)
	L.fill_rect(Rect2i(0, 38, W, H), CLEAR)
	if wr:
		L.fill_rect(Rect2i(30, 20, 20, 12), CLEAR)
	for hx: int in [16, 28, 40]:
		for y in range(20, 38):
			Px.tint(L, hx, y, P.CANVAS[0])
	for y in range(26, 38, 5):
		_tint_row(L, 8, 48, y, P.ROPE[1])
	_on(im, L)
	L = _L()
	_box(L, 5, 37, 46, 7, P.PLANK, 2)
	_tint_row(L, 6, 49, 40, P.PLANK[1])
	Px.rect(L, 22, 38, 8, 5, P.WOOD[1])
	Px.rect(L, 23, 39, 6, 3, P.BRASS[2])
	Px.rect(L, 23, 39, 6, 1, P.BRASS[3])
	_on(im, L)
	if not wr:
		L = _L()
		C._seg(L, Vector2(50, 42), Vector2(63, 40), P.WOOD[2], 2)
		_on(im, L)
	L = _L()
	var top := PENNANT_ANCHOR.y if not wr else 30
	Px.rect(L, PENNANT_ANCHOR.x, top, 2, 44 - top, P.WOOD[2])
	Px.rect(L, PENNANT_ANCHOR.x, top, 1, 44 - top, P.WOOD[3])
	_on(im, L)
	L = _L()
	_spokes(L, 15, 47.0 if not wr else 49.0, 8.5 if not wr else 6.0, s.rot, P.WOOD)
	_on(im, L)
	L = _L()
	_spokes(L, 41, 48.5, 7.0, s.rot, P.WOOD)
	_on(im, L)
	if not wr:
		s.ox = int(s.f) if s.walk else 0
	s.smoke = Vector2(30, 36)
