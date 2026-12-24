extends RefCounted
## The space stage, drawn by code: the launch pad and its building stages, the heavy rocket and its fire, the
## lander, the pad kit, the sealed little town of the second planet and the people in suits.
##
## Same look as the towns (levels_art.gd): 1 px INK round every part, light from the top left, 3-5 flat tones,
## KEYED colours for whatever shines at night, a long cool shadow to the lower right. What says "the same people":
## red-orange caps and fins (their roofs), cream walls, teal doors, brass rings, brick footings, warm windows.
##
## Pure static functions: the same name gives the same pixels, so make() may run on a worker thread. image(), tex()
## and shadow() keep what they drew (main thread only). Every picture is made once; the only things that move are
## small frame lists (fire, smoke, drill, walking).
##
##   image(n) / tex(n)      the picture            origin(n)   the pixel that stands on the ground point
##   shadow(n)              {im, o} or {}          tiles(n)    the footprint in tiles (0 x 0 = an effect or a person)
##   frames(base)           ["flame.up0", ...]     anchors(n)  named points, px from the origin
##   lights(n)              [[px from the origin, radius in tiles, strength], ...] for grade.add_light

const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")
const B = preload("res://game/art/recipes/buildings.gd")
const People = preload("res://game/art/recipes/characters.gd")

const SEED := 20261205
const FPS := 10.0
const WHITE5 := P.CERAMIC
const STEEL := P.METAL

# Pad geometry (canvas px). The footprint is 5 x 5 tiles; its bottom centre is the origin.
const PAD_SIZE := Vector2i(184, 298)
const PAD_F := Rect2i(12, 132, 160, 160)
const PAD_O := Vector2i(92, 291)
const PAD_C := Vector2i(92, 226)          # middle of the launch table
const ROCKET_ON_PAD := Vector2i(0, -55)   # the rocket's origin, px from the pad's origin
const ROCKET_SIZE := Vector2i(136, 220)
const ROCKET_O := Vector2i(68, 214)
const ROCKET_H := 196

## base name: [footprint in tiles, frames (0 = one still picture), origin]
const PIECES := {
	"pad.b1": [Vector2i(5, 5), 0, PAD_O], "pad.b2": [Vector2i(5, 5), 0, PAD_O], "pad.b3": [Vector2i(5, 5), 0, PAD_O],
	"pad": [Vector2i(5, 5), 0, PAD_O], "pad.arms": [Vector2i(0, 0), 0, PAD_O],
	"pad.fuel": [Vector2i(0, 0), 4, PAD_O], "pad.fuel.fighter": [Vector2i(0, 0), 4, PAD_O], "pad.fuel.platform": [Vector2i(0, 0), 4, PAD_O],
	"pad.start": [Vector2i(0, 0), 4, Vector2i(160, 176)], "pad.launch": [Vector2i(0, 0), 4, Vector2i(160, 176)],
	"rocket": [Vector2i(3, 2), 0, ROCKET_O], "rocket.down": [Vector2i(3, 2), 0, ROCKET_O],
	"flame.up": [Vector2i(0, 0), 4, Vector2i(68, 14)], "flame.down": [Vector2i(0, 0), 4, Vector2i(68, 14)],
	"trail": [Vector2i(0, 0), 4, Vector2i(32, 32)],
	"lander": [Vector2i(2, 2), 0, Vector2i(52, 102)], "lander.open": [Vector2i(2, 2), 0, Vector2i(52, 102)],
	"lander.unload": [Vector2i(2, 2), 3, Vector2i(52, 102)],
	"lander.flame": [Vector2i(0, 0), 4, Vector2i(32, 8)],
	"kit": [Vector2i(2, 2), 0, Vector2i(38, 58)], "landpad": [Vector2i(3, 3), 0, Vector2i(56, 100)],
	"home.a": [Vector2i(2, 2), 0, Vector2i(42, 88)], "home.b": [Vector2i(2, 2), 0, Vector2i(42, 88)],
	"greenhouse": [Vector2i(3, 3), 0, Vector2i(56, 106)],
	"drill.ice": [Vector2i(3, 3), 4, Vector2i(62, 140)], "drill.ore": [Vector2i(3, 3), 4, Vector2i(62, 140)],
	"store": [Vector2i(3, 3), 0, Vector2i(56, 100)],
	"suit.settler.e": [Vector2i(0, 0), 6, People.ORIGIN], "suit.settler.w": [Vector2i(0, 0), 6, People.ORIGIN],
	"suit.settler.s": [Vector2i(0, 0), 6, People.ORIGIN], "suit.settler.n": [Vector2i(0, 0), 6, People.ORIGIN],
	"suit.hero.e": [Vector2i(0, 0), 6, People.ORIGIN], "suit.hero.w": [Vector2i(0, 0), 6, People.ORIGIN],
	"suit.hero.s": [Vector2i(0, 0), 6, People.ORIGIN], "suit.hero.n": [Vector2i(0, 0), 6, People.ORIGIN],
	"suit.settler.e.stand": [Vector2i(0, 0), 0, People.ORIGIN], "suit.settler.w.stand": [Vector2i(0, 0), 0, People.ORIGIN],
	"suit.settler.s.stand": [Vector2i(0, 0), 0, People.ORIGIN], "suit.settler.n.stand": [Vector2i(0, 0), 0, People.ORIGIN],
	"suit.hero.e.stand": [Vector2i(0, 0), 0, People.ORIGIN], "suit.hero.w.stand": [Vector2i(0, 0), 0, People.ORIGIN],
	"suit.hero.s.stand": [Vector2i(0, 0), 0, People.ORIGIN], "suit.hero.n.stand": [Vector2i(0, 0), 0, People.ORIGIN],
}

static var _images := {}
static var _texes := {}
static var _shadows := {}

# --- What the game asks ----------------------------------------------------------------------------------

static func base_of(n: String) -> String:
	if PIECES.has(n):
		return n
	return n.substr(0, n.length() - 1)

static func frames(base: String) -> Array:
	var k: int = PIECES[base][1]
	if k == 0:
		return [base]
	var out: Array = []
	for i in k:
		out.append("%s%d" % [base, i])
	return out

static func names() -> Array:
	var out: Array = []
	for b: String in PIECES:
		out.append_array(frames(b))
	return out

static func origin(n: String) -> Vector2i:
	return PIECES[base_of(n)][2]

static func tiles(n: String) -> Vector2i:
	return PIECES[base_of(n)][0]

static func image(n: String) -> Image:
	if not _images.has(n):
		_images[n] = make(n)
	return _images[n]

static func tex(n: String) -> ImageTexture:
	if not _texes.has(n):
		_texes[n] = ImageTexture.create_from_image(image(n))
	return _texes[n]

## The cast shadow as {im: Image, o: origin}, or {} for effects and people (the scene draws a person's blob).
static func shadow(n: String) -> Dictionary:
	var b := base_of(n)
	if not _shadows.has(b):
		_shadows[b] = make_shadow(b)
	return _shadows[b]

static func forget() -> void:
	_images.clear()
	_texes.clear()
	_shadows.clear()

static func anchors(n: String) -> Dictionary:
	match base_of(n):
		"pad":
			return {"rocket": ROCKET_ON_PAD, "smoke": Vector2i(0, -50), "door": Vector2i(-62, -78),
				"flag": Vector2i(-62, -232), "vent": Vector2i(60, -128), "cargo": Vector2i(56, -26)}
		"rocket", "rocket.down":
			return {"nose": Vector2i(0, -204), "engine": Vector2i(0, -8), "door": Vector2i(0, -50),
				"window": Vector2i(0, -126)}
		"lander", "lander.open", "lander.unload":
			return {"door": Vector2i(0, -30), "ramp": Vector2i(0, 4), "engine": Vector2i(0, -18), "top": Vector2i(0, -88)}
		"landpad":
			return {"lander": Vector2i(0, -30)}
		"home.a":
			return {"door": Vector2i(8, 2), "vent": Vector2i(-19, -76)}
		"home.b":
			return {"door": Vector2i(0, 2), "vent": Vector2i(18, -62)}
		"greenhouse":
			return {"door": Vector2i(0, 2)}
		"drill.ice", "drill.ore":
			return {"door": Vector2i(-37, 0), "bit": Vector2i(2, -18), "pile": Vector2i(38, -6)}
		"store":
			return {"door": Vector2i(-6, 2), "stack": Vector2i(42, -4)}
	return {}

static func lights(n: String) -> Array:
	match base_of(n):
		"pad":
			return [[Vector2i(-60, -90), 3.2, 0.9], [Vector2i(-70, -44), 3.0, 0.9], [Vector2i(70, -44), 3.0, 0.9],
				[Vector2i(0, -92), 3.2, 0.95]]          # the floodlight on the table and the engines
		"pad.start":
			return [[Vector2i(0, -44), 4.0, 0.9]]
		"pad.launch":
			return [[Vector2i(0, -40), 7.0, 1.0]]
		"flame.up":
			return [[Vector2i(0, 24), 5.0, 1.0]]
		"flame.down":
			return [[Vector2i(0, 14), 4.0, 0.95]]
		"rocket", "rocket.down":
			return [[Vector2i(0, -114), 3.0, 0.9]]   # its body shows at night, on the pad and in the air
		"lander":
			return [[Vector2i(0, -40), 2.6, 0.8]]
		"lander.open", "lander.unload":
			return [[Vector2i(0, -10), 3.2, 1.0]]
		"lander.flame":
			return [[Vector2i(0, 14), 3.0, 0.9]]
		"landpad":
			return [[Vector2i(-38, -14), 2.0, 0.75], [Vector2i(38, -14), 2.0, 0.75]]
		"home.a":
			return [[Vector2i(8, -10), 3.0, 0.95]]
		"home.b":
			return [[Vector2i(0, -10), 3.0, 0.95]]
		"greenhouse":
			return [[Vector2i(0, -44), 3.6, 0.95], [Vector2i(0, -4), 2.6, 0.6]]
		"drill.ice", "drill.ore":
			return [[Vector2i(-30, -12), 2.8, 0.95], [Vector2i(12, -30), 2.8, 0.8]]   # the hut, the work light on the bit
		"store":
			return [[Vector2i(-6, -8), 3.4, 1.0]]
	return []

## Rows of a "flame.up" or "flame.down" picture to draw while the rocket is `rise` px over its place on the pad: the
## fire ends on the launch table instead of hanging through it.
static func flame_rows(rise: int) -> int:
	return clampi(20 + rise, 0, 132)

## Where the foot of the rocket's shadow is, from its place on the pad, while it is `rise` px up: it slides off with the
## sun, stays on the ground and is drawn before smoke and flame.
static func shadow_slide(rise: int) -> Vector2i:
	return Vector2i(roundi(rise * 0.3), roundi(rise * 0.1))

## Everything into one art set (the shape of the other recipes): "space/<name>", its ".shadow", people as walks.
static func build(s, _seed: int = SEED) -> void:
	for b: String in PIECES:
		var list: Array = []
		for n: String in frames(b):
			list.append(make(n))
		if list.size() == 1:
			s.add("space/" + b, list[0], origin(b))
		else:
			s.add_anim("space/" + b, list, FPS, true, origin(b))
		var sh := make_shadow(b)
		if not sh.is_empty():
			s.add("space/" + b + ".shadow", sh["im"], sh["o"])

static func make(n: String) -> Image:
	var b := base_of(n)
	var i := 0 if PIECES.has(n) else int(n.substr(n.length() - 1))
	match b:
		"pad.b1":
			return _pad(1)
		"pad.b2":
			return _pad(2)
		"pad.b3":
			return _pad(3)
		"pad":
			return _pad(4)
		"pad.arms":
			return _arms()
		"pad.fuel", "pad.fuel.fighter", "pad.fuel.platform":
			return _fuel(i, b)
		"pad.start":
			return _blast(i, false)
		"pad.launch":
			return _blast(i, true)
		"rocket":
			return _rocket(false)
		"rocket.down":
			return _rocket(true)
		"flame.up":
			return _flames(i, true)
		"flame.down":
			return _flames(i, false)
		"trail":
			return _trail(i)
		"lander":
			return _lander(-1)
		"lander.open":
			return _lander(0)
		"lander.unload":
			return _lander(i + 1)
		"lander.flame":
			return _lander_flame(i)
		"kit":
			return _kit()
		"landpad":
			return _landpad()
		"home.a":
			return _home_a()
		"home.b":
			return _home_b()
		"greenhouse":
			return _dome()
		"drill.ice":
			return _drill(i, true)
		"drill.ore":
			return _drill(i, false)
		"store":
			return _store()
	if b.begins_with("suit."):
		var w := b.split(".")
		return _suit(w[1] == "hero", w[2], -1 if w.size() > 3 else i)
	return Px.img(1, 1)

static func make_shadow(b: String) -> Dictionary:
	if tiles(b) == Vector2i.ZERO:
		return {}
	var o := origin(b)
	var x := float(o.x)
	var f := float(o.y)
	var tall: int = o.y if tiles(b).x < 5 else 200
	var sh := Px.img(int(PIECES[b][2].x) * 2 + tall * 3 / 10 + 12, o.y + tall / 10 + 12)
	match b:
		"pad.b1", "pad.b2", "pad.b3", "pad":
			for z in range(0, 8 if b == "pad.b1" else 22):
				_sh_slab(sh, Rect2i(12, 134, 160, 156), 22, z)
			if b != "pad.b1":
				_pad_falls(sh, b == "pad")
		"rocket", "rocket.down":
			for q: Array in [[-54, -2, 8], [54, -2, 8], [0, 0, 7]]:       # three shoes, then the fins up to the hull
				_sh_disc(sh, x + q[0], f + q[1] - 1.0, q[2], 3.0, 0)
				_sh_rod(sh, Vector2(x + q[0], f + q[1] - 2.0), 0, Vector2(x + q[0] * 0.7, f - 4.0), 22, 5)
			_sh_solid(sh, make("rocket"), o, 22, 0.34, 9.0, 6)
		"lander", "lander.open", "lander.unload":
			for q: Array in [[-34, -2, 8], [34, -2, 8], [-28, -14, 5], [28, -14, 5]]:
				_sh_disc(sh, x + q[0], f + q[1], q[2], 3.5 if q[2] == 8 else 2.5, 0)
				_sh_rod(sh, Vector2(x + q[0], f + q[1]), 0, Vector2(x + q[0] * 0.7, f - 10.0), 36, 4)
			for z in range(18, 62):
				_sh_disc(sh, x, f - 10.0, 27.0, 11.0, z)
			for z in range(62, 88):
				var t := (z - 62) / 26.0
				_sh_disc(sh, x, f - 10.0, 22.0 * sqrt(1.0 - t * t) + 1.0, 9.0 * sqrt(1.0 - t * t) + 1.0, z)
		"kit":
			_sh_box(sh, 6, 70, o.y + 1, 26, 0, 46)
		"landpad":
			for z in 8:
				_sh_slab(sh, Rect2i(9, 22, 94, 78), 14, z)
		"home.a":
			_sh_box(sh, 14, 76, o.y + 1, 44, 0, 44)
			_sh_box(sh, 22, 68, o.y - 6, 30, 44, 60)
			_sh_disc(sh, 11.0, f - 13.0, 8.0, 5.0, 0)
			_sh_box(sh, 45, 71, o.y + 2, 10, 0, 30)
		"home.b":
			_sh_dome(sh, x, f + 1.0, 33.0, 16.0, 14, 62)
			_sh_box(sh, 29, 55, o.y + 2, 10, 0, 28)
		"greenhouse":
			_sh_dome(sh, x, f + 1.0, 49.0, 24.0, 14, 84)
			_sh_box(sh, 43, 69, o.y + 2, 10, 0, 28)
		"drill.ice", "drill.ore":
			_sh_disc(sh, 66.0, f - 20.0, 35.0, 16.0, 0)
			_sh_disc(sh, 66.0, f - 20.0, 35.0, 16.0, 3)
			for q: Array in [[-32, -11], [32, -11], [-20, -32], [20, -32]]:
				_sh_rod(sh, Vector2(66.0 + q[0], f + q[1]), 0, Vector2(66.0, f - 20.0), 114, 4)
			for z in range(66, 90):
				_sh_disc(sh, 66.0, f - 20.0, 11.0, 5.0, z)
			_sh_box(sh, 8, 44, o.y + 1, 22, 0, 34)
			for z in 18:
				_sh_disc(sh, 99.0, f - 6.0, 18.0 - z * 0.8, 7.0 - z * 0.3, z)
		"store":
			var u := image(b).get_used_rect() if _images.has(b) else make(b).get_used_rect()
			_sh_box(sh, u.position.x + 6, u.end.x - 2, o.y + 1, 40, 0, 40)
			_sh_box(sh, u.position.x + 16, u.end.x - 14, o.y - 4, 34, 40, 62)
	return {"im": sh, "o": o}

# --- Shadows ---------------------------------------------------------------------------------------------
# Light from the top left: a thing z px over the ground throws its shadow z * 0.3 to the right and z * 0.1 down,
# the same slope as the levels' shadows. fill_rect sets the tone, so parts that overlap never get darker.

static func _sh_c() -> Color:
	return Color(P.SHADOW.r, P.SHADOW.g, P.SHADOW.b, P.SHADOW.a * 0.85)

static func _sh_disc(sh: Image, x: float, y: float, rx: float, ry: float, z: float) -> void:
	var c := _sh_c()
	var cx := x + z * 0.3
	var cy := y + z * 0.1
	for yy in range(floori(cy - ry), ceili(cy + ry) + 1):
		var e := (yy + 0.5 - cy) / ry
		if absf(e) < 1.0:
			var hw := rx * sqrt(1.0 - e * e)
			sh.fill_rect(Rect2i(roundi(cx - hw), yy, maxi(roundi(hw * 2.0), 1), 1), c)

static func _sh_box(sh: Image, x0: int, x1: int, foot: int, depth: int, z0: int, z1: int) -> void:
	for z in range(z0, z1 + 1):
		sh.fill_rect(Rect2i(x0 + roundi(z * 0.3), foot - depth + roundi(z * 0.1), x1 - x0, depth), _sh_c())

static func _sh_slab(sh: Image, r: Rect2i, ch: int, z: int) -> void:
	for y in range(r.position.y, r.end.y):
		var d := maxi(ch - mini(y - r.position.y, r.end.y - 1 - y), 0)
		sh.fill_rect(Rect2i(r.position.x + d + roundi(z * 0.3), y + roundi(z * 0.1), r.size.x - 2 * d, 1), _sh_c())

## A post or leg from ground point a at height za to b at height zb.
static func _sh_rod(sh: Image, a: Vector2, za: float, b: Vector2, zb: float, w: int) -> void:
	var p := a + Vector2(za * 0.3, za * 0.1)
	var q := b + Vector2(zb * 0.3, zb * 0.1)
	var n := maxi(int(p.distance_to(q)), 1)
	for k in n + 1:
		var m := p.lerp(q, float(k) / n)
		sh.fill_rect(Rect2i(roundi(m.x - w * 0.5), roundi(m.y - 1.0), w, 3), _sh_c())

## A round house: a ring `wall` high, then a dome up to `h`, on a disc whose front edge is at `foot`.
static func _sh_dome(sh: Image, x: float, foot: float, rx: float, ry: float, wall: int, h: int) -> void:
	for z in h:
		var t := maxf(0.0, float(z - wall) / float(h - wall))
		var k := sqrt(maxf(0.0, 1.0 - t * t))
		_sh_disc(sh, x, foot - ry, rx * k + 0.6, ry * k + 0.6, z)

## Any round body, its width read off the picture row by row from height z0 up.
static func _sh_solid(sh: Image, im: Image, o: Vector2i, z0: int, squash: float, cap: float, back: int) -> void:
	var u := im.get_used_rect()
	for z in range(z0, o.y - u.position.y):
		var x0 := u.position.x
		var x1 := u.end.x - 1
		while x0 < x1 and im.get_pixel(x0, o.y - z).a < 0.5:
			x0 += 1
		while x1 > x0 and im.get_pixel(x1, o.y - z).a < 0.5:
			x1 -= 1
		var hw := (x1 - x0 + 1) * 0.5
		_sh_disc(sh, x0 + hw, o.y - back, hw, clampf(hw * squash, 1.0, cap), z)

## A shadow falling on something already painted.
static func _sh_onto(im: Image, sh: Image) -> void:
	var c := P.SHADOW
	for y in mini(im.get_height(), sh.get_height()):
		for x in mini(im.get_width(), sh.get_width()):
			if sh.get_pixel(x, y).a > 0.0:
				var q := im.get_pixel(x, y)
				if q.a > 0.5:
					im.set_pixel(x, y, Color(lerpf(q.r, c.r, c.a), lerpf(q.g, c.g, c.a), lerpf(q.b, c.b, c.a), 1.0))

## What stands on the pad: tower, ball tank, tall tank.
static func _pad_falls(sh: Image, done: bool) -> void:
	_sh_box(sh, 16 if done else 18, 60 if done else 56, 197, 16, 0, 28 if done else 8)
	_sh_box(sh, 20, 54, 195, 12, 0, 150 if done else 90)
	for lx: int in [143, 161]:
		_sh_rod(sh, Vector2(lx, 195.0), 0, Vector2(lx, 192.0), 20, 3)
	for z in range(10, 42):
		var e := (z - 26) / 16.0
		_sh_disc(sh, 152.0, 192.0, 16.0 * sqrt(maxf(0.04, 1.0 - e * e)), 7.0 * sqrt(maxf(0.04, 1.0 - e * e)), z)
	if done:
		for z in 46:
			_sh_disc(sh, 124.0, 178.0, 9.0, 4.0, z)

# --- Shapes ----------------------------------------------------------------------------------------------

## Tone k (0 dark .. 4 light) of a ramp of any length.
static func _t(ramp: Array, k: int) -> Color:
	return ramp[clampi(k + ramp.size() - 5, 0, ramp.size() - 1)]

static func _dim(ramp: Array) -> Array:
	var out: Array = []
	for i in ramp.size():
		out.append(ramp[maxi(i - 1, 0)])
	return out

## A round body standing upright. half[i] = half its width on row y0 + i. parts = [[v, ramp], ...] from the top:
## the skin from row v on (v counts at the sides; the middle of a ring hangs `bow` px lower, so it reads as round).
## A part with two ramps is a checker band.
static func _lathe(im: Image, cx: float, y0: int, half: Array, parts: Array, bow: float = 3.0) -> void:
	var n := half.size()
	var rmax := 0.5
	for q: float in half:
		rmax = maxf(rmax, q)
	var last: float = half[n - 1]
	for i in n + ceili(bow * last / rmax):
		var r: float = half[mini(i, n - 1)]
		var b := bow * r / rmax
		for x in range(ceili(cx - r - 0.5), floori(cx + r - 0.5) + 1):
			var f := clampf((x + 0.5 - cx) / maxf(r, 0.5), -1.0, 1.0)
			var s := b * sqrt(1.0 - f * f)
			if i >= n and i - n + 1 > s:
				continue
			var v := i - s
			var part: Array = parts[0]
			for p: Array in parts:
				if v < p[0]:
					break
				part = p
			var ramp: Array = part[1]
			if part.size() > 2 and (floori(asin(f) * 2.55 + 20.0) + floori((v - float(part[0])) / 5.0)) % 2 == 0:
				ramp = part[2]
			var k := 1
			if f < -0.84:
				k = 3
			elif f < -0.42:
				k = 4
			elif f < 0.24:
				k = 3
			elif f < 0.7:
				k = 2
			Px.put(im, x, y0 + i, _t(ramp, k))

static func _tube(r: float, n: int) -> Array:
	var out: Array = []
	for i in n:
		out.append(r)
	return out

## A dome of radius r and height d, then a tube n long.
static func _capsule(r: float, d: int, n: int, blunt: float = 0.5) -> Array:
	var out: Array = []
	for i in d:
		var t := (i + 0.7) / float(d)
		out.append(r * pow(maxf(0.0, 1.0 - (1.0 - t) * (1.0 - t)), blunt))
	out.append_array(_tube(r, n))
	return out

static func _flare(r0: float, r1: float, n: int) -> Array:
	var out: Array = []
	for i in n:
		out.append(lerpf(r0, r1, sqrt(float(i) / float(maxi(1, n - 1)))))
	return out

static func _ball(im: Image, cx: float, cy: float, r: float, parts: Array, bow: float = 4.0) -> void:
	var half: Array = []
	for i in int(2.0 * r):
		var d := (i + 0.5 - r) / r
		half.append(r * sqrt(maxf(0.0, 1.0 - d * d)))
	_lathe(im, cx, roundi(cy - r), half, parts, bow)

static func _poly(im: Image, a: Array, c: Color) -> void:
	Px.poly(im, B._pv(a), c)

## A round window in a brass ring: lit (KEYED) or dark.
static func _port(im: Image, cx: float, cy: float, r: float, lit: bool = true, ring: Array = P.BRASS) -> void:
	var l := B._lay(im)
	Px.ellipse(l, cx, cy, r + 2.0, r + 2.0, _t(ring, 2))
	Px.ellipse(l, cx - 0.7, cy - 0.7, r + 1.2, r + 1.2, _t(ring, 3))
	Px.ellipse(l, cx, cy, r + 0.6, r + 0.6, P.INK_SOFT)
	_glass(l, cx, cy, r, r, lit)
	B._stamp(im, l)

static func _glass(im: Image, cx: float, cy: float, rx: float, ry: float, lit: bool) -> void:
	if lit:
		Px.ellipse(im, cx, cy, rx, ry, P.LIT)
		Px.ellipse(im, cx - rx * 0.2, cy - ry * 0.25, rx * 0.62, ry * 0.55, P.LIT_HI)
	else:
		Px.ellipse(im, cx, cy, rx, ry, P.GLASS[1])
		Px.ellipse(im, cx - rx * 0.2, cy - ry * 0.2, rx * 0.7, ry * 0.7, P.GLASS[2])
		Px.ellipse(im, cx - rx * 0.4, cy - ry * 0.45, rx * 0.3, ry * 0.25, P.GLASS[5])

## The teal door of these people: arched, brass sill, a little lit pane. (x, y) = top left.
static func _door(im: Image, x: int, y: int, w: int, h: int) -> void:
	var l := B._lay(im)
	var cx := x + w / 2.0
	Px.ellipse(l, cx, y + 5.0, w / 2.0, 5.0, P.CLOTH_TEAL[1])
	Px.rect(l, x, y + 5, w, h - 5, P.CLOTH_TEAL[1])
	Px.ellipse(l, cx, y + 5.5, w / 2.0 - 1.0, 4.0, P.CLOTH_TEAL[2])
	Px.rect(l, x + 1, y + 6, w - 2, h - 6, P.CLOTH_TEAL[2])
	Px.rect(l, x + 1, y + 6, 1, h - 7, P.CLOTH_TEAL[3])
	Px.rect(l, x + 2, y + h - 6, w - 4, 1, P.CLOTH_TEAL[1])
	Px.rect(l, x, y + h - 1, w, 1, P.BRASS[2])
	Px.ellipse(l, cx, y + 6.5, w * 0.24, 2.5, P.LIT)
	Px.put(l, int(cx) - 1, y + 5, P.LIT_HI)
	Px.rect(l, x + w - 4, y + h - 9, 2, 1, P.BRASS[3])
	B._stamp(im, l)

## The hearth: the colony's mark, a small flame (w about 9, h about 11) with its foot at (cx, foot).
static func _mark(im: Image, cx: int, foot: int) -> void:
	_poly(im, [cx, foot - 12, cx + 5, foot - 5, cx + 3, foot, cx - 3, foot, cx - 5, foot - 5, cx - 2, foot - 7], P.ROOF[2])
	_poly(im, [cx, foot - 7, cx + 3, foot - 3, cx + 1, foot, cx - 1, foot, cx - 3, foot - 3], P.BRASS[3])

static func _lamp(im: Image, x: int, y: int) -> void:
	Px.rect(im, x - 1, y - 1, 4, 5, P.INK)
	Px.rect(im, x, y, 2, 2, P.LIT)
	Px.put(im, x, y, P.LIT_HI)
	Px.rect(im, x, y + 2, 2, 1, P.METAL[2])

static func _cham_d(x: float, y: float, r: Rect2, c: float) -> float:
	var a := minf(x - r.position.x, r.end.x - x)
	var b := minf(y - r.position.y, r.end.y - y)
	return minf(minf(a, b), (a + b - c) * 0.7071)

## A concrete plate with cut corners seen from above, `face` px thick at the front, a hazard rim if `rim`.
static func _slab(im: Image, r: Rect2i, cut: int, face: int, rim: bool, seed: int) -> void:
	var l := B._lay(im)
	var rf := Rect2(r)
	var mid := r.position.x + r.size.x / 2
	for y in range(r.position.y, r.end.y + face):
		for x in range(r.position.x, r.end.x):
			var d := _cham_d(x + 0.5, y + 0.5, rf, cut)
			if d < 0.0:
				if y > r.position.y + r.size.y / 2 and _cham_d(x + 0.5, y + 0.5 - face, rf, cut) >= 0.0:
					var f: Color = P.CONCRETE[1]
					if _cham_d(x + 0.5, y - 0.5, rf, cut) >= 0.0:
						f = P.CONCRETE[2]
					elif posmod(x - mid, 20) == 0:
						f = P.CONCRETE[0]
					l.set_pixel(x, y, f)
				continue
			var c: Color = P.CONCRETE[3]
			if d < 1.5:
				c = P.CONCRETE[4]
			elif rim and d >= 3.0 and d < 8.0:
				c = P.BRASS[3] if posmod(x + y, 12) < 6 else P.SLATE[1]
			elif rim and d >= 8.0 and d < 9.0:
				c = P.CONCRETE[2]
			else:
				var gx := posmod(x - mid, 32)
				var gy := posmod(y - r.position.y, 32)
				var q := Px.hash3(x, y, seed) % 101
				if gx == 0 or gy == 0:
					c = P.CONCRETE[2]
				elif gx == 1 or gy == 1:
					c = P.CONCRETE[4]
				elif q < 3:
					c = P.CONCRETE[2] if q < 2 else P.CONCRETE[4]
			l.set_pixel(x, y, c)
	B._stamp(im, l)

# --- The heavy rocket ------------------------------------------------------------------------------------

static func _rocket(down: bool) -> Image:
	var im := Px.img(ROCKET_SIZE.x, ROCKET_SIZE.y)
	var cx := ROCKET_O.x
	var fy := ROCKET_O.y
	# outer fins, behind the side boosters: the rocket stands on them
	for s: int in [-1, 1]:
		var a := B._lay(im)
		var lit: bool = s < 0
		_poly(a, [cx + s * 30, fy - 72, cx + s * 42, fy - 58, cx + s * 57, fy - 30, cx + s * 60, fy - 4,
			cx + s * 49, fy - 4, cx + s * 46, fy - 15, cx + s * 30, fy - 22], P.ROOF[3 if lit else 2])
		_poly(a, [cx + s * 30, fy - 62, cx + s * 40, fy - 48, cx + s * 45, fy - 16, cx + s * 30, fy - 22], P.ROOF[2 if lit else 1])
		for w in 2:
			Px.line(a, cx + s * (41 - w), fy - 58, cx + s * (56 - w), fy - 30, P.ROOF[4 if lit else 3])
		Px.line(a, cx + s * 56, fy - 30, cx + s * 58, fy - 6, P.ROOF[4 if lit else 3])
		B._stamp(im, a)
		var shoe := B._lay(im)
		B._box(shoe, cx - 61 if lit else cx + 47, fy - 5, 14, 5, STEEL[4], STEEL[3], STEEL[1])
		B._stamp(im, shoe)
	# side boosters
	for s: int in [-1, 1]:
		var bx := cx + s * 28
		var bell := B._lay(im)
		_lathe(bell, bx, fy - 20, _flare(5.0, 8.0, 10), [[0, P.SLATE], [6, STEEL]], 2.0)
		B._stamp(im, bell)
		var b := B._lay(im)
		_lathe(b, bx, fy - 124, _capsule(11.0, 22, 82, 0.6), [[0, P.ROOF], [20, P.BRASS], [22, WHITE5],
			[40, _dim(WHITE5)], [41, WHITE5], [72, P.ROOF], [80, WHITE5], [94, STEEL]], 2.5)
		B._stamp(im, b)
	# the middle engine and the body
	var e := B._lay(im)
	_lathe(e, cx, fy - 22, _flare(9.0, 14.0, 14), [[0, P.SLATE], [5, STEEL], [7, P.SLATE], [11, STEEL]], 3.0)
	B._stamp(im, e)
	var half: Array = []
	for i in 174:
		if i < 52:
			var t := (i + 0.6) / 52.0
			half.append(22.0 * pow(1.0 - (1.0 - t) * (1.0 - t), 0.66))
		else:
			var u := (i - 52) / 122.0
			half.append(22.0 + 2.8 * sin(PI * minf(1.0, u * 1.12)) - 3.5 * maxf(0.0, (u - 0.86) / 0.14))
	var body := B._lay(im)
	_lathe(body, cx, fy - ROCKET_H, half, [[0, P.ROOF], [30, _dim(P.ROOF)], [31, P.ROOF], [47, P.BRASS], [50, WHITE5],
		[86, P.CLOTH_TEAL], [89, P.ROOF], [98, WHITE5], [148, P.SLATE, WHITE5], [158, WHITE5], [160, P.ROOF], [167, STEEL]], 4.0)
	B._stamp(im, body)
	# straps between the boosters and the body
	for s: int in [-1, 1]:
		for y in [fy - 104, fy - 42]:
			var st := B._lay(im)
			B._box(st, cx + s * 20 - 4, y, 8, 4, P.BRASS[4], P.BRASS[3], P.BRASS[1])
			B._stamp(im, st)
	# windows: one big one to look out of, two small ones round the sides
	_port(im, cx, fy - 126, 7.5)
	for s: int in [-1, 1]:
		Px.ellipse(im, cx + s * 16.0, fy - 127.5, 2.8, 5.0, P.INK)
		Px.ellipse(im, cx + s * 16.0, fy - 127.5, 1.8, 4.0, P.LIT)
		Px.rect(im, cx + s * 16 - 1, fy - 130, 1, 3, P.LIT_HI)
	_mark(im, cx, fy - 79)
	_door(im, cx - 8, fy - 73, 16, 23)
	for y in range(fy - 144, fy - 30, 13):            # rivets down the lit side
		Px.put(im, cx - 13, y, WHITE5[1])
		Px.put(im, cx + 13, y, WHITE5[1])
	# the front fin, edge on
	var ff := B._lay(im)
	_poly(ff, [cx - 1, fy - 46, cx + 1, fy - 46, cx + 5, fy - 20, cx + 5, fy - 3, cx - 5, fy - 3, cx - 5, fy - 20], P.ROOF[3])
	_poly(ff, [cx + 1, fy - 46, cx + 5, fy - 20, cx + 5, fy - 3, cx + 1, fy - 3], P.ROOF[1])
	Px.line(ff, cx - 1, fy - 44, cx - 4, fy - 20, P.ROOF[4])
	Px.rect(ff, cx - 5, fy - 20, 1, 16, P.ROOF[4])
	B._box(ff, cx - 7, fy - 4, 14, 5, STEEL[4], STEEL[3], STEEL[1])
	B._stamp(im, ff)
	if down:                                          # air brakes out, engines sooted
		for s: int in [-1, 1]:
			var fl := B._lay(im)
			_poly(fl, [cx + s * 20, fy - 140, cx + s * 38, fy - 153, cx + s * 40, fy - 149, cx + s * 22, fy - 133], STEEL[3 if s < 0 else 2])
			Px.line(fl, cx + s * 21, fy - 139, cx + s * 38, fy - 152, STEEL[4 if s < 0 else 3])
			B._stamp(im, fl)
		for x in ROCKET_SIZE.x:                       # tongues of soot licking up from the engines
			var w := x / 4.0
			var lick := lerpf(Px.rand01(int(w), 1, 77), Px.rand01(int(w) + 1, 1, 77), w - int(w))
			var near := 1.0 - 0.55 * minf(1.0, absf(x - cx) / 54.0)
			var hot := int((14.0 + 46.0 * lick) * near)
			for y in range(fy - 6 - hot, fy - 5):
				var q := im.get_pixel(x, y)
				if q.a > 0.5:
					var k := 0.6 if y > fy - 6 - hot * 0.55 else 0.8
					im.set_pixel(x, y, Color(q.r * k, q.g * k * 0.97, q.b * k * 1.03, 1.0))
	Px.rect(im, cx - 1, fy - ROCKET_H - 6, 2, 7, STEEL[2])
	Px.rect(im, cx - 1, fy - ROCKET_H - 8, 2, 3, P.BEACON)
	B._outline(im, P.INK)
	return im

## A tongue of fire hanging from row y0: a dark red rim, orange, and the KEYED hot middle that shines at night.
# --- Fighter and platform ---------------------------------------------------------------------------------

const CRAFT := {"fighter": Vector2i(66, 111), "platform": Vector2i(140, 95)}   # the foot is the last row, the middle the origin

## The two small ships as they stand on the pad: the pieces and colours of the little pictures on the orbit screen
## (ui/orbit_art.gd), drawn as finely as the rocket.
static func craft(n: String) -> Image:
	return _fighter() if n == "fighter" else _platform()

## Nose up on two finned legs, as it takes off: engines free over the table, a gun on each wing, the cabin's long window.
static func _fighter() -> Image:
	var im := Px.img(CRAFT.fighter.x, CRAFT.fighter.y)
	var cx := im.get_width() / 2
	var fy := im.get_height() - 1
	for s: int in [-1, 1]:
		var lit: bool = s < 0
		var teal := 2 if lit else 1
		var w := B._lay(im)
		_poly(w, [cx + s * 7, fy - 68, cx + s * 27, fy - 36, cx + s * 27, fy - 22, cx + s * 7, fy - 24], P.CLOTH_TEAL[teal])
		_poly(w, [cx + s * 7, fy - 38, cx + s * 27, fy - 30, cx + s * 27, fy - 22, cx + s * 7, fy - 24], P.CLOTH_TEAL[teal - 1])
		for k in 2:
			Px.line(w, cx + s * 8, fy - 65 + k, cx + s * 26, fy - 36 + k, P.CLOTH_TEAL[teal + 1])
		_poly(w, [cx + s * 15, fy - 52, cx + s * 20, fy - 45, cx + s * 20, fy - 23, cx + s * 15, fy - 23], WHITE5[teal + 1])
		B._stamp(im, w)
		var barrel := B._lay(im)
		_lathe(barrel, cx + s * 27.5, fy - 62, _tube(1.6, 16), [[0, P.SLATE], [2, STEEL]], 1.0)
		B._stamp(im, barrel)
		var gun := B._lay(im)
		_lathe(gun, cx + s * 27.5, fy - 48, _capsule(3.6, 5, 26), [[0, P.BRASS], [5, WHITE5], [20, P.ROOF], [25, WHITE5]], 1.5)
		B._stamp(im, gun)
	for s: int in [-1, 1]:
		var k := 3 if s < 0 else 2
		var fin := B._lay(im)
		_poly(fin, [cx + s * 6, fy - 34, cx + s * 14, fy - 24, cx + s * 21, fy - 10, cx + s * 22, fy - 3, cx + s * 14, fy - 3,
			cx + s * 12, fy - 9, cx + s * 6, fy - 12], P.ROOF[k])
		_poly(fin, [cx + s * 6, fy - 28, cx + s * 11, fy - 18, cx + s * 13, fy - 9, cx + s * 6, fy - 12], P.ROOF[k - 1])
		Px.line(fin, cx + s * 14, fy - 24, cx + s * 21, fy - 10, P.ROOF[k + 1])
		B._stamp(im, fin)
		var shoe := B._lay(im)
		B._box(shoe, cx - 24 if s < 0 else cx + 13, fy - 4, 11, 4, STEEL[4], STEEL[3], STEEL[1])
		B._stamp(im, shoe)
	for s: int in [-1, 1]:
		var e := B._lay(im)
		_lathe(e, cx + s * 6, fy - 18, _flare(3.5, 6.0, 10), [[0, P.SLATE], [4, STEEL], [6, P.SLATE], [8, STEEL]], 2.0)
		B._stamp(im, e)
	var half: Array = []
	for i in 92:
		if i < 46:
			var t := (i + 0.6) / 46.0
			half.append(11.5 * pow(1.0 - (1.0 - t) * (1.0 - t), 0.72))
		else:
			var u := (i - 46) / 46.0
			half.append(11.5 + 0.9 * sin(PI * u) - maxf(0.0, (u - 0.8) / 0.2))
	var body := B._lay(im)
	_lathe(body, cx, fy - 108, half, [[0, P.ROOF], [19, P.BRASS], [22, WHITE5], [59, P.CLOTH_TEAL], [63, WHITE5],
		[79, P.ROOF], [85, STEEL]], 2.6)
	B._stamp(im, body)
	var rim := B._lay(im)
	Px.ellipse(rim, cx, fy - 66, 6.5, 14.0, P.BRASS[2])
	Px.ellipse(rim, cx - 0.6, fy - 66.6, 5.8, 13.0, P.BRASS[3])
	B._stamp(im, rim)
	Px.ellipse(im, cx, fy - 66, 5.0, 12.0, P.INK_SOFT)
	Px.ellipse(im, cx, fy - 66, 4.4, 11.4, P.GLASS[1])
	Px.ellipse(im, cx - 0.8, fy - 68, 3.4, 8.8, P.GLASS[2])
	Px.ellipse(im, cx - 1.4, fy - 70.5, 2.0, 5.0, P.GLASS[4])
	Px.rect(im, cx - 3, fy - 74, 1, 5, P.GLASS[5])
	Px.rect(im, cx - 4, fy - 62, 8, 1, P.INK_SOFT)     # the pilot's lamps, on at night
	Px.rect(im, cx - 3, fy - 59, 6, 2, P.LIT)
	Px.rect(im, cx - 2, fy - 57, 4, 1, P.LIT)
	Px.rect(im, cx - 3, fy - 59, 3, 1, P.LIT_HI)
	_mark(im, cx, fy - 31)
	for y in range(fy - 84, fy - 24, 11):
		Px.put(im, cx - 9, y, WHITE5[1])
		Px.put(im, cx + 9, y, WHITE5[1])
	B._outline(im, P.INK)
	return im

## A round house on two feet with a gun turret on its roof and a sun panel on an arm at each side.
static func _platform() -> Image:
	var im := Px.img(CRAFT.platform.x, CRAFT.platform.y)
	var cx := im.get_width() / 2
	var fy := im.get_height() - 1
	for s: int in [-1, 1]:
		var arm := B._lay(im)
		B._box(arm, cx - 44 if s < 0 else cx + 30, fy - 51, 14, 4, STEEL[4], STEEL[3], STEEL[1])
		B._stamp(im, arm)
		var p := B._lay(im)
		var x0 := cx - 68 if s < 0 else cx + 43
		B._box(p, x0, fy - 70, 25, 42, STEEL[4], STEEL[3], STEEL[1])
		for i in 8:
			var x := x0 + 2 + i % 2 * 11
			var y := fy - 68 + i / 2 * 10
			Px.rect(p, x, y, 10, 8, P.SOLAR[1])
			Px.rect(p, x, y, 10, 1, P.SOLAR[2])
			Px.rect(p, x + 4, y, 1, 8, P.SOLAR[0])
			Px.rect(p, x, y + 4, 10, 1, P.SOLAR[0])
			_poly(p, [x + 1, y + 1, x + 4, y + 1, x + 1, y + 4], P.GLASS[3])
		B._stamp(im, p)
	for s: int in [-1, 1]:
		var k := 2 if s < 0 else 1
		var leg := B._lay(im)
		_poly(leg, [cx + s * 16, fy - 20, cx + s * 24, fy - 20, cx + s * 31, fy - 4, cx + s * 25, fy - 4], STEEL[k])
		Px.line(leg, cx + s * 24, fy - 19, cx + s * 30, fy - 5, STEEL[k + 1])
		B._stamp(im, leg)
		var shoe := B._lay(im)
		B._box(shoe, cx - 35 if s < 0 else cx + 22, fy - 5, 13, 5, STEEL[4], STEEL[3], STEEL[1])
		B._stamp(im, shoe)
	var e := B._lay(im)
	_lathe(e, cx, fy - 18, _flare(7.0, 11.0, 10), [[0, P.SLATE], [4, STEEL], [6, P.SLATE], [8, STEEL]], 2.5)
	B._stamp(im, e)
	var neck := B._lay(im)
	_lathe(neck, cx, fy - 68, _tube(9.0, 12), [[0, P.SLATE]], 2.0)
	B._stamp(im, neck)
	var turret := B._lay(im)
	_lathe(turret, cx - 2, fy - 91, _capsule(15.0, 13, 9), [[0, WHITE5], [8, P.CLOTH_TEAL], [11, WHITE5], [17, P.BRASS]], 3.0)
	B._stamp(im, turret)
	for q: Array in [[8, 83, 12, 11, STEEL, 2], [20, 81, 24, 6, STEEL, 3], [44, 83, 7, 10, P.BRASS, 3]]:     # the gun, to the right
		var g := B._lay(im)
		B._box(g, cx + q[0], fy - q[1], q[2], q[3], q[4][4], q[4][q[5]], q[4][1])
		B._stamp(im, g)
	var half: Array = []
	for i in 46:
		if i < 6:
			half.append(23.0 + 7.0 * sqrt((i + 0.5) / 6.0))
		else:
			half.append(30.0 - 10.0 * pow(maxf(0.0, (i - 35) / 10.0), 1.4))
	var body := B._lay(im)
	_lathe(body, cx, fy - 60, half, [[0, WHITE5], [8, P.CLOTH_TEAL], [11, P.SLATE], [25, P.BRASS], [27, WHITE5], [33, P.ROOF],
		[38, STEEL]], 4.0)
	B._stamp(im, body)
	for q: Array in [[-20, 41.0, 3.0], [-7, 39.5, 3.4], [7, 39.5, 3.4], [20, 41.0, 3.0]]:
		_port(im, cx + q[0], fy - q[1], q[2])
	Px.rect(im, cx - 3, fy - 93, 2, 3, P.BEACON)
	B._outline(im, P.INK)
	return im

static func _tongue(im: Image, cx: float, y0: int, w: float, ln: int, i: int, seed: int) -> void:
	for j in ln:
		var t := (j + 0.5) / float(ln)
		var h := w * pow(1.0 - t, 0.7) * (0.78 + 0.42 * sin(PI * minf(1.0, t * 1.7)))
		h *= 1.0 + 0.16 * sin(j * 0.55 + i * PI * 0.5 + seed)
		var c := cx + 2.4 * t * sin(j * 0.16 - i * PI * 0.5 + seed)
		for x in range(floori(c - h - 1.0), ceili(c + h + 1.0)):
			var d := absf(x + 0.5 - c) / maxf(h, 0.6)
			if d > 1.0:
				continue
			var col: Color = P.FIRE[1]
			if d < 0.42 - 0.25 * t and t < 0.66:
				col = P.LIT_HI
			elif d < 0.7 - 0.2 * t and t < 0.86:
				col = P.LIT
			elif d < 0.88:
				col = P.FIRE[2]
			Px.put(im, x, y0 + j, col)
	for k in 3:                                       # sparks torn off the tip
		var a := fposmod(Px.rand01(k, seed, 31) + i * 0.25, 1.0)
		Px.rect(im, int(cx) + Px.hash3(k, seed, 32) % 11 - 5, y0 + ln - 6 + int(a * 16.0), 2, 2, P.LIT if a < 0.5 else P.FIRE[2])

static func _flames(i: int, up: bool) -> Image:
	var im := Px.img(ROCKET_SIZE.x, 132)
	var o := origin("flame.up")
	var jig: Array = [0, 7, 3, -4]
	for s: int in [-1, 1]:
		_tongue(im, o.x + s * 28.0, o.y - 9, 8.5 if up else 6.0, (62 if up else 26) + int(jig[(i + 1 + s) % 4]), i, 3 + s)
	_tongue(im, o.x, o.y - 6, 14.0 if up else 13.0, (100 if up else 54) + int(jig[i]), i, 9)
	return im

## Smoke puffs [x, y, r, heat] back to front: a shaded ball in four flat tones, lit from the top left. heat 1 = fire
## still under it (KEYED, shines at night), 2 = warm, 0 = cold.
static func _cloud(im: Image, puffs: Array) -> void:
	puffs.sort_custom(func(a, b): return a[1] + a[2] * 0.5 < b[1] + b[2] * 0.5)
	for q: Array in puffs:
		var r: float = q[2]
		if r < 2.0:
			continue
		var x := roundf(q[0])
		var y := roundf(q[1])
		var heat: int = q[3]
		Px.ellipse(im, x, y, r + 1.0, r * 0.94 + 1.0, P.WOOL[0] if heat == 0 else P.CLOTH_CREAM[0])
		Px.ellipse(im, x, y, r, r * 0.94, [P.WOOL[1], P.LIT, P.CLOTH_CREAM[1]][heat])
		Px.ellipse(im, x - r * 0.12, y - r * 0.2, r * 0.86, r * 0.74, [P.WOOL[2], P.CLOTH_CREAM[2], P.CLOTH_CREAM[2]][heat])
		Px.ellipse(im, x - r * 0.24, y - r * 0.34, r * 0.6, r * 0.5, P.WOOL[3] if heat == 0 else P.CLOTH_CREAM[3])

## Smoke rolling out over the pad. start0..3 = it builds up; launch0..3 = a loop at full thrust: every puff is born in
## the fire under the engines, rolls outwards, swells, climbs and thins out at the edge.
static func _blast(i: int, full: bool) -> Image:
	var im := Px.img(320, 208)
	var o := origin("pad.launch")
	var c := Vector2(o.x, o.y - 56)
	var g: float = 1.0 if full else [0.3, 0.5, 0.72, 0.9][i]
	var fire := B._lay(im)                            # the fire on the table, seen between the puffs
	Px.ellipse(fire, c.x, c.y, 50.0 * g, 15.0 * g, P.FIRE[2])
	Px.ellipse(fire, c.x, c.y, 44.0 * g, 12.0 * g, P.LIT)
	Px.ellipse(fire, c.x, c.y, 26.0 * g, 7.0 * g, P.LIT_HI)
	im.blend_rect(fire, Rect2i(0, 0, 320, 208), Vector2i.ZERO)
	var puffs: Array = []
	for k in 42:
		var side := -1.0 if k % 2 == 0 else 1.0
		var row := (k / 2) % 3                        # 0 behind the table, 1 beside it, 2 in front
		var ph := fposmod((k / 6) / 7.0 + Px.rand01(k, 5, 41) * 0.08 + (i * 0.25 if full else i * 0.06), 1.0)
		var d := pow(ph, 0.8)
		var x := (24.0 + 104.0 * d - 14.0 * absf(row - 1.0) * d) * (0.35 + 0.65 * g)
		var swell := sin(PI * clampf(0.22 + 0.66 * ph, 0.0, 1.0))
		var y := c.y + (row - 1) * (10.0 + 10.0 * d) - 34.0 * swell * Px.rand01(k, 6, 42) * g
		var r := (8.0 + 9.0 * swell + 9.0 * Px.rand01(k, 7, 43)) * swell * (0.35 + 0.65 * g)
		puffs.append([c.x + side * x, y, r, 1 if ph < 0.16 else (2 if ph < 0.34 else 0)])
	for k in 9:                                       # and out along the trench at the front
		var ph := fposmod(k / 9.0 + (i * 0.25 if full else 0.0), 1.0)
		var sx := (Px.rand01(k, 8, 44) - 0.5) * (22.0 + 44.0 * ph)
		puffs.append([c.x + sx, c.y + 22.0 + 34.0 * ph * g, (9.0 + 7.0 * Px.rand01(k, 9, 45)) * g * sin(PI * (0.3 + 0.56 * ph)),
			1 if ph < 0.4 else (2 if ph < 0.7 else 0)])
	_cloud(im, puffs)
	return im

## A puff left hanging in the air behind the rocket: born hot, swells, then breaks up.
static func _trail(i: int) -> Image:
	var im := Px.img(64, 64)
	var puffs: Array = [[32.0, 32.0, [9.0, 13.0, 13.0, 8.0][i], [1, 2, 0, 0][i]]]
	for k in 6:
		var a := k * TAU / 6.0 + 0.4
		var d: float = [5.0, 9.0, 12.0, 10.0][i] * (0.75 + 0.25 * Px.rand01(k, 3, 51))
		puffs.append([32.0 + cos(a) * d * 1.2, 32.0 + sin(a) * d * 0.8, (6.0 + 4.0 * Px.rand01(k, 4, 52)) * [0.8, 1.0, 0.9, 0.62][i], [2, 2, 0, 0][i]])
	_cloud(im, puffs)
	return im

# --- The launch pad --------------------------------------------------------------------------------------

const TOWER := Rect2i(24, 66, 26, 130)       # the steel tower: left, top, width, height above its base house

static func _pad(stage: int) -> Image:
	var im := Px.img(PAD_SIZE.x, PAD_SIZE.y)
	if stage == 1:
		return _pad_ground(im)
	var c := PAD_C
	_slab(im, Rect2i(12, 134, 160, 146), 22, 10, stage >= 4, 61)
	if stage == 2:
		return _pad_pour(im)
	# painted ring and the launch table
	if stage == 4:
		Px.ellipse(im, c.x, c.y, 73.0, 38.0, P.CLOTH_CREAM[3])
		Px.ellipse(im, c.x, c.y, 70.5, 36.0, P.CONCRETE[2])
	else:
		Px.ellipse(im, c.x, c.y, 72.0, 37.0, P.CONCRETE[2])
	for k in 260:                                     # scorched concrete
		var a := Px.rand01(k, 1, 62) * TAU
		var d := 0.82 + 0.3 * Px.rand01(k, 2, 63)
		Px.rect(im, int(c.x + cos(a) * d * 68.0), int(c.y + sin(a) * d * 34.0), 2, 1, P.CONCRETE[1] if stage == 4 else P.CONCRETE[3])
	var tb := B._lay(im)
	Px.ellipse(tb, c.x, c.y + 5.0, 63.0, 28.0, STEEL[0])
	Px.rect(tb, c.x - 63, c.y, 126, 5, STEEL[0])
	Px.ellipse(tb, c.x, c.y, 63.0, 28.0, STEEL[3])
	Px.ellipse(tb, c.x + 0.5, c.y + 0.8, 61.5, 26.5, STEEL[2])
	for k in 16:                                      # plates
		var a := k * TAU / 16.0 + 0.2
		Px.line(tb, int(c.x + cos(a) * 26.0), int(c.y + sin(a) * 12.0), int(c.x + cos(a) * 59.0), int(c.y + sin(a) * 25.0), STEEL[1])
	Px.ellipse(tb, c.x, c.y, 44.0, 19.0, STEEL[1])
	Px.ellipse(tb, c.x, c.y + 0.6, 43.0, 18.2, STEEL[2])
	Px.ellipse(tb, c.x, c.y, 27.0, 12.0, STEEL[3])
	Px.ellipse(tb, c.x, c.y + 0.5, 25.5, 10.8, P.INK)
	Px.ellipse(tb, c.x, c.y + 3.0, 22.0, 7.5, STEEL[0])
	B._stamp(im, tb)
	# the flame trench runs to the front edge
	var tr := B._lay(im)
	Px.rect(tr, c.x - 15, c.y + 27, 30, 38, P.CONCRETE[4])
	Px.rect(tr, c.x - 13, c.y + 27, 26, 27, P.INK_SOFT)
	for y in range(c.y + 29, c.y + 52, 5):
		Px.rect(tr, c.x - 13, y, 26, 2, STEEL[1])
		Px.rect(tr, c.x - 13, y, 26, 1, STEEL[2])
	Px.rect(tr, c.x - 15, c.y + 56, 30, 9, P.CONCRETE[2])     # its mouth in the front face
	Px.rect(tr, c.x - 11, c.y + 57, 22, 7, P.INK)
	Px.rect(tr, c.x - 11, c.y + 57, 22, 1, P.INK_SOFT)
	B._stamp(im, tr)
	# rests for the three fins
	for q in [Vector2i(c.x - 54, c.y + 7), Vector2i(c.x + 54, c.y + 7), Vector2i(c.x, c.y + 12)]:
		var rs := B._lay(im)
		B._box(rs, q.x - 9, q.y - 3, 18, 7, P.BRASS[4], P.BRASS[3], P.BRASS[1])
		B._stamp(im, rs)
	var falls := Px.img(PAD_SIZE.x, PAD_SIZE.y)
	_pad_falls(falls, stage == 4)
	_sh_onto(im, falls)
	_pad_tanks(im, stage == 4)
	_pad_tower(im, 6 if stage == 4 else 3, stage == 4)
	if stage == 4:
		_pad_yard(im)
	else:
		_pad_works(im)
	B._outline(im, P.INK)
	if stage == 4:
		for k in 7:                                   # lamps along the rim
			_lamp(im, [34, 60, 120, 146, 17, 164, 91][k], [271, 274, 274, 271, 210, 210, 137][k])
	return im

static func _pad_tanks(im: Image, both: bool) -> void:
	if both:
		var t := B._lay(im)
		_lathe(t, 124, 134, _capsule(9.0, 8, 34, 0.5), [[0, WHITE5], [16, P.ROOF], [22, WHITE5], [38, STEEL]], 2.5)
		B._stamp(im, t)
	for x: int in [142, 160]:
		var lg := B._lay(im)
		B._post(lg, x, 180, 3, 17, STEEL)
		B._stamp(im, lg)
	Px.line(im, 145, 194, 159, 184, STEEL[1])
	Px.line(im, 145, 184, 159, 194, STEEL[2])
	var b := B._lay(im)
	_ball(b, 152.0, 170.0, 16.0, [[0, WHITE5], [13, P.SIDING_BLUE], [18, WHITE5]], 4.0)
	B._stamp(im, b)
	var p := B._lay(im)                               # pipes to the table
	Px.rect(p, 151, 186, 3, 26, STEEL[3])
	Px.rect(p, 153, 186, 1, 26, STEEL[1])
	Px.rect(p, 142, 209, 12, 3, STEEL[3])
	Px.rect(p, 142, 211, 12, 1, STEEL[1])
	Px.rect(p, 149, 196, 7, 3, P.ROOF[3])
	B._stamp(im, p)

static func _pad_tower(im: Image, floors: int, done: bool) -> void:
	var x := TOWER.position.x
	var w := TOWER.size.x
	var base := TOWER.end.y - 24
	var fh := 18
	var top := base - floors * fh
	var t := B._lay(im)
	Px.rect(t, x, top, w, floors * fh, STEEL[0])
	for f in floors:
		var y := top + f * fh
		Px.line(t, x + 3, y + 1, x + w - 4, y + fh - 1, P.ROOF[2], 2)
		Px.line(t, x + w - 4, y + 1, x + 3, y + fh - 1, P.ROOF[1], 2)
	Px.rect(t, x, top, 4, floors * fh, P.ROOF[3])
	Px.rect(t, x, top, 1, floors * fh, P.ROOF[4])
	Px.rect(t, x + w - 4, top, 4, floors * fh, P.ROOF[2])
	Px.rect(t, x + w - 1, top, 1, floors * fh, P.ROOF[1])
	B._stamp(im, t)
	if done:                                          # the lift, on its way up
		var car := B._lay(im)
		B._box(car, x + 7, top + 58, 12, 15, WHITE5[4], WHITE5[3], WHITE5[1])
		Px.rect(car, x + 9, top + 61, 8, 6, P.LIT)
		Px.rect(car, x + 9, top + 61, 8, 2, P.LIT_HI)
		B._stamp(im, car)
	for f in floors + 1:
		var d := B._lay(im)
		B._box(d, x - 4, top + f * fh - 2, w + 8, 4, STEEL[4], STEEL[3], STEEL[1])
		B._stamp(im, d)
		if done and f < floors:
			Px.rect(im, x - 3, top + f * fh + 3, 2, 2, P.LIT)
			Px.put(im, x - 3, top + f * fh + 3, P.LIT_HI)
	if not done:                                      # its feet on a concrete block
		var ft := B._lay(im)
		Px.rect(ft, x, base + 2, w, 16, STEEL[0])
		Px.line(ft, x + 3, base + 2, x + w - 4, base + 17, P.ROOF[2], 2)
		Px.line(ft, x + w - 4, base + 2, x + 3, base + 17, P.ROOF[1], 2)
		Px.rect(ft, x, base + 2, 4, 16, P.ROOF[3])
		Px.rect(ft, x, base + 2, 1, 16, P.ROOF[4])
		Px.rect(ft, x + w - 4, base + 2, 4, 16, P.ROOF[2])
		B._stamp(im, ft)
		var bk := B._lay(im)
		B._box(bk, x - 6, base + 16, w + 12, 8, P.CONCRETE[4], P.CONCRETE[3], P.CONCRETE[1])
		B._stamp(im, bk)
	else:                                             # the house at its foot: brick, cream, red tiles, a teal door
		var h := B._lay(im)
		Px.rect(h, 17, base - 2, 42, 26, P.LIMEWASH[2])
		Px.rect(h, 17, base - 2, 2, 26, P.LIMEWASH[3])
		Px.rect(h, 55, base - 2, 4, 26, P.LIMEWASH[1])
		B._masonry(h, 17, base + 17, 42, 7, Px.rng(SEED, 71), 4, P.BRICK)
		B._stamp(im, h)
		var rf := B._lay(im)
		B._shingles(rf, B._pv([13, base + 3, 63, base + 3, 56, base - 11, 20, base - 11]), P.ROOF, 2, 4, 6, 72)
		B._stamp(im, rf)
		_door(im, 23, base + 7, 11, 17)
		Px.rect(im, 39, base + 7, 14, 9, P.INK)
		Px.rect(im, 40, base + 8, 12, 7, P.LIT)
		Px.rect(im, 40, base + 8, 12, 2, P.LIT_HI)
		Px.rect(im, 45, base + 8, 1, 7, P.WOOD[1])
	# the crane on top
	var j := B._lay(im)
	B._post(j, x + 10, top - 26, 5, 25, P.BRASS)
	B._stamp(im, j)
	var jb := B._lay(im)
	Px.rect(jb, x - 6, top - 25, 52, 4, P.BRASS[3])
	Px.rect(jb, x - 6, top - 25, 52, 1, P.BRASS[4])
	Px.rect(jb, x - 6, top - 22, 52, 1, P.BRASS[1])
	B._box(jb, x - 8, top - 26, 9, 8, STEEL[3], STEEL[2], STEEL[1])
	B._stamp(im, jb)
	Px.line(im, x + 12, top - 32, x + 42, top - 26, P.INK)
	Px.rect(im, x + 40, top - 21, 1, 12, P.INK)
	Px.rect(im, x + 38, top - 9, 5, 3, P.INK_SOFT)
	Px.rect(im, x + 11, top - 34, 3, 8, STEEL[2])
	if done:
		Px.rect(im, x + 11, top - 37, 3, 3, P.BEACON)

static func _pad_yard(im: Image) -> void:
	for x: int in [20, 161]:                               # floodlights on both front corners, clear of the fins
		var m := B._lay(im)
		B._post(m, x, 232, 3, 26, STEEL)
		B._box(m, x - 3, 256, 9, 4, P.CONCRETE[4], P.CONCRETE[3], P.CONCRETE[1])
		B._box(m, x - 5, 225, 13, 8, STEEL[4], STEEL[2], STEEL[1])
		Px.rect(m, x - 4, 227, 11, 4, P.LIT)
		Px.rect(m, x - 4, 227, 11, 1, P.LIT_HI)
		B._stamp(im, m)
	var g := B._lay(im)
	B._crate_box(g, 130, 252, 16, 14, 5, Px.rng(SEED, 73))
	B._stamp(im, g)
	var k := B._lay(im)
	B._barrel(k, 118, 256, 10, 13)
	B._stamp(im, k)

static func _pad_works(im: Image) -> void:            # stage 3: nearly there
	var g := B._lay(im)
	B._crate_box(g, 128, 250, 18, 15, 5, Px.rng(SEED, 74))
	B._stamp(im, g)
	for k in 3:
		var pl := B._lay(im)
		Px.rect(pl, 32 + k * 2, 262 - k * 4, 36, 4, P.WOOD[3 - k % 2])
		Px.rect(pl, 32 + k * 2, 262 - k * 4, 36, 1, P.WOOD[4])
		B._stamp(im, pl)
	for x: int in [134, 168]:                              # scaffold round the round tank
		var s := B._lay(im)
		B._post(s, x, 148, 3, 50, P.WOOD)
		B._stamp(im, s)
	for y in [150, 176]:
		var s2 := B._lay(im)
		Px.rect(s2, 131, y, 41, 3, P.WOOD[3])
		Px.rect(s2, 131, y + 2, 41, 1, P.WOOD[1])
		B._stamp(im, s2)

static func _pad_ground(im: Image) -> Image:          # stage 1: dug, staked out, the gravel is coming
	var c := PAD_C
	var l := B._lay(im)
	B._dirt_pad(l, 13, 136, 158, 152, 64)
	B._outline(l, P.DIRT[0])
	Px.paste(im, l, 0, 0)
	Px.ellipse(im, c.x, c.y - 4.0, 66.0, 38.0, P.DIRT[0])
	Px.ellipse(im, c.x, c.y, 63.0, 35.0, P.DIRT[1])
	Px.ellipse(im, c.x + 4.0, c.y + 5.0, 52.0, 26.0, P.GRAVEL[1])
	for k in 340:
		var a := Px.rand01(k, 3, 65) * TAU
		var d := sqrt(Px.rand01(k, 4, 66))
		Px.rect(im, int(c.x + 4 + cos(a) * d * 50.0), int(c.y + 5 + sin(a) * d * 24.0), 2, 1, P.GRAVEL[2 + k % 2])
	var pile := B._lay(im)
	_poly(pile, [122, 178, 130, 160, 143, 152, 156, 160, 164, 178], P.GRAVEL[2])
	_poly(pile, [122, 178, 130, 160, 143, 152, 138, 178], P.GRAVEL[3])
	for k in 60:
		Px.rect(pile, 128 + Px.hash3(k, 1, 67) % 30, 164 + Px.hash3(k, 2, 68) % 13, 2, 1, P.GRAVEL[1 + k % 3])
	B._stamp(im, pile)
	for k in 5:                                       # steel bars, stacked
		var rb := B._lay(im)
		Px.rect(rb, 24 + k * 2, 176 - k * 3, 46, 3, STEEL[3 - k % 2])
		Px.rect(rb, 24 + k * 2, 176 - k * 3, 46, 1, STEEL[4])
		B._stamp(im, rb)
	var cr := B._lay(im)
	B._crate_box(cr, 26, 254, 20, 17, 6, Px.rng(SEED, 75))
	B._barrel(cr, 50, 258, 11, 14)
	B._stamp(im, cr)
	var st := B._lay(im)
	for q in [Vector2i(16, 138), Vector2i(90, 132), Vector2i(165, 138), Vector2i(16, 272), Vector2i(90, 278), Vector2i(165, 272)]:
		B._stake(st, q.x, q.y, 14)
	B._stamp(im, st)
	for q in [[17, 142, 91, 136], [91, 136, 166, 142], [17, 276, 91, 282], [91, 282, 166, 276], [17, 142, 17, 276], [166, 142, 166, 276]]:
		B._rope(im, q[0], q[1], q[2], q[3], 0.8)
	return im

static func _pad_pour(im: Image) -> Image:            # stage 2: half the plate is poured, the steel shows
	for y in range(136, 278):
		for x in range(92, 171):
			if _cham_d(x + 0.5, y + 0.5, Rect2(12, 134, 160, 146), 22) < 3.0:
				continue
			var edge := 92 + int(6.0 * sin(y * 0.21) + 3.0 * sin(y * 0.53))
			if x < edge:
				continue
			var c: Color = P.DIRT[1] if x > edge + 2 else P.CONCRETE[1]
			if x > edge + 2 and (posmod(x, 8) == 0 or posmod(y, 8) == 0):
				c = STEEL[2] if posmod(x, 8) == 0 else STEEL[1]
			im.set_pixel(x, y, c)
	Px.ellipse(im, PAD_C.x, PAD_C.y, 40.0, 20.0, P.CONCRETE[4])
	Px.ellipse(im, PAD_C.x, PAD_C.y, 38.0, 18.5, P.DIRT[0])
	Px.ellipse(im, PAD_C.x, PAD_C.y + 3.0, 34.0, 14.0, P.DIRT[1])
	var falls := Px.img(PAD_SIZE.x, PAD_SIZE.y)
	_sh_box(falls, 20, 52, 197, 12, 0, 50)
	_sh_onto(im, falls)
	_pad_tower(im, 1, false)
	var wb := B._lay(im)                              # wooden forms along the front
	for k in 4:
		B._box(wb, 34 + k * 30, 276, 29, 9, P.WOOD[4], P.WOOD[3], P.WOOD[1])
	B._stamp(im, wb)
	var cr := B._lay(im)
	B._crate_box(cr, 128, 160, 20, 17, 6, Px.rng(SEED, 76))
	B._barrel(cr, 151, 164, 11, 14)
	B._stamp(im, cr)
	var sk := B._lay(im)
	for k in 3:
		B._sack(sk, 40.0 + k * 11.0, 262.0, 12.0, 9.0, 1)
	B._sack(sk, 46.0, 256.0, 12.0, 9.0, 1)
	B._stamp(im, sk)
	B._outline(im, P.INK)
	return im

## The two arms from the tower to a standing rocket (drawn between the pad and the rocket).
static func _arms() -> Image:
	var im := Px.img(PAD_SIZE.x, PAD_SIZE.y)
	var rk := PAD_O + ROCKET_ON_PAD
	for q in [[rk.y - 128, 74], [rk.y - 86, 62]]:
		var y: int = q[0]
		var x1: int = q[1]
		var a := B._lay(im)
		Px.rect(a, 50, y, x1 - 50, 4, STEEL[3])
		Px.rect(a, 50, y, x1 - 50, 1, STEEL[4])
		Px.rect(a, 50, y + 4, x1 - 50, 1, STEEL[1])
		Px.line(a, 50, y + 11, x1 - 6, y + 4, P.ROOF[2], 2)
		B._stamp(im, a)
	var h := B._lay(im)                               # the white room at the crew door
	B._box(h, 56, rk.y - 136, 14, 16, WHITE5[4], WHITE5[3], WHITE5[1])
	Px.rect(h, 59, rk.y - 131, 6, 6, P.LIT)
	Px.rect(h, 59, rk.y - 131, 6, 2, P.LIT_HI)
	Px.rect(h, 55, rk.y - 138, 16, 3, P.ROOF[3])
	B._stamp(im, h)
	return im

## Where the two hoses end on each ship and the cold vapour leaves it on its right and its left, px from its foot.
const HOSES := {
	"pad.fuel": [Vector2i(-16, -60), Vector2i(30, -40), Vector2i(38, -78), Vector2i(-38, -46)],
	"pad.fuel.fighter": [Vector2i(-8, -44), Vector2i(8, -30), Vector2i(14, -48), Vector2i(-14, -26)],
	"pad.fuel.platform": [Vector2i(-22, -53), Vector2i(23, -25), Vector2i(32, -44), Vector2i(-32, -30)],
}

## Fuelling, over the ship: two hoses, cold vapour rolling off the tanks, a red lamp that blinks.
static func _fuel(i: int, what: String) -> Image:
	var im := Px.img(PAD_SIZE.x, PAD_SIZE.y)
	var rk := PAD_O + ROCKET_ON_PAD
	var to: Array = HOSES[what]
	for q in [[52, rk.y - 78, rk.x + to[0].x, rk.y + to[0].y, P.CLOTH_TEAL], [153, rk.y - 26, rk.x + to[1].x, rk.y + to[1].y, P.ROOF]]:
		var h := B._lay(im)
		var ramp: Array = q[4]
		for k in 25:
			var t := k / 24.0
			var x := roundi(lerpf(q[0], q[2], t))
			var y := roundi(lerpf(q[1], q[3], t) + 40.0 * t * (1.0 - t))
			Px.rect(h, x - 1, y - 1, 3, 3, _t(ramp, 3))
			Px.put(h, x - 1, y - 1, _t(ramp, 4))
		B._box(h, int(q[2]) - 3, int(q[3]) - 3, 6, 6, P.BRASS[4], P.BRASS[3], P.BRASS[1])
		B._stamp(im, h)
	var puffs: Array = []
	for k in 12:                                      # off the round tank, off both sides of the ship
		var ph := fposmod(k * 0.37 + i * 0.25, 1.0)
		var at: Vector2 = [Vector2(156, 156), Vector2(rk + to[2]), Vector2(rk + to[3])][k % 3]
		var dir := -1.0 if k % 3 == 2 else 1.0
		puffs.append([at.x + dir * 15.0 * ph, at.y + (16.0 if k % 3 else -12.0) * ph, 5.5 * sin(PI * minf(0.95, 0.2 + 0.75 * ph)), false])
	_cloud(im, puffs)
	if i < 2:
		Px.rect(im, 47, rk.y - 139, 4, 4, P.INK)
		Px.rect(im, 48, rk.y - 138, 2, 2, P.BEACON)
	return im

# --- The lander ------------------------------------------------------------------------------------------

## unload: -1 door shut, 0 ramp down, 1..3 crates coming off.
static func _lander(unload: int) -> Image:
	var im := Px.img(104, 110)
	var o := origin("lander")
	var cx := o.x
	var fy := o.y
	for s: int in [-1, 1]:                                 # the two back legs
		var bl := B._lay(im)
		Px.line(bl, cx + s * 16, fy - 34, cx + s * 27, fy - 16, STEEL[1], 3)
		Px.ellipse(bl, cx + s * 28.0, fy - 14.0, 5.0, 2.5, STEEL[1])
		B._stamp(im, bl)
	var bell := B._lay(im)
	_lathe(bell, cx, fy - 24, _flare(7.0, 12.0, 12), [[0, P.SLATE], [7, STEEL], [9, P.SLATE]], 3.0)
	B._stamp(im, bell)
	var half: Array = []
	for i in 64:
		if i < 26:
			var t := (i + 0.6) / 26.0
			half.append(22.0 * pow(1.0 - (1.0 - t) * (1.0 - t), 0.55))
		elif i < 52:
			half.append(22.0 + 6.0 * sin((i - 26) / 26.0 * PI * 0.5))
		else:
			half.append(28.0 - 9.0 * pow((i - 52) / 12.0, 1.6))
	var b := B._lay(im)
	_lathe(b, cx, fy - 88, half, [[0, P.ROOF], [13, _dim(P.ROOF)], [14, P.ROOF], [23, P.BRASS], [26, WHITE5],
		[45, P.CLOTH_TEAL], [48, WHITE5], [53, P.SLATE], [56, STEEL], [58, P.SLATE]], 4.0)
	B._stamp(im, b)
	for s: int in [-1, 1]:                                 # small steering jets high on the sides
		var j := B._lay(im)
		B._box(j, cx + s * 25 - 3, fy - 58, 6, 6, STEEL[4], STEEL[3], STEEL[1])
		B._stamp(im, j)
	_port(im, cx - 14.0, fy - 53.0, 4.0)
	_port(im, cx + 14.0, fy - 53.0, 4.0)
	_mark(im, cx, fy - 56)
	if unload < 0:
		_door(im, cx - 8, fy - 51, 16, 24)
	else:
		var d := B._lay(im)
		Px.ellipse(d, cx, fy - 46.0, 9.0, 6.0, P.BRASS[2])
		Px.rect(d, cx - 9, fy - 46, 18, 19, P.BRASS[2])
		Px.ellipse(d, cx, fy - 45.0, 7.0, 5.0, P.LIT)
		Px.rect(d, cx - 7, fy - 45, 14, 18, P.LIT)
		Px.rect(d, cx - 5, fy - 44, 8, 8, P.LIT_HI)
		Px.rect(d, cx - 7, fy - 33, 14, 1, P.WOOD[3])
		B._stamp(im, d)
	for s: int in [-1, 1]:                                 # the two front legs
		var l := B._lay(im)
		var lit: bool = s < 0
		Px.line(l, cx + s * 24, fy - 42, cx + s * 33, fy - 6, STEEL[3 if lit else 2], 4)
		Px.line(l, cx + s * 24 - 1, fy - 42, cx + s * 33 - 1, fy - 6, STEEL[4 if lit else 3], 1)
		Px.line(l, cx + s * 17, fy - 28, cx + s * 31, fy - 14, STEEL[1], 2)
		Px.rect(l, cx + s * 30 - 3, fy - 21, 6, 4, P.ROOF[3 if lit else 2])
		Px.ellipse(l, cx + s * 34.0, fy - 2.0, 8.0, 3.5, STEEL[1])
		Px.ellipse(l, cx + s * 34.0, fy - 3.0, 8.0, 3.0, STEEL[3])
		B._stamp(im, l)
	Px.rect(im, cx - 1, fy - 95, 2, 8, STEEL[2])
	Px.rect(im, cx - 1, fy - 97, 2, 3, P.BEACON)
	if unload >= 0:
		var r := B._lay(im)
		_poly(r, [cx - 8, fy - 27, cx + 8, fy - 27, cx + 13, fy + 4, cx - 13, fy + 4], STEEL[2])
		_poly(r, [cx - 6, fy - 27, cx + 6, fy - 27, cx + 10, fy + 3, cx - 10, fy + 3], STEEL[3])
		for k in 6:
			var ry := fy - 24 + k * 5
			var rw := 5 + k
			Px.rect(r, cx - rw, ry, rw * 2, 1, STEEL[1])
		Px.rect(r, cx - 13, fy + 3, 26, 2, P.BRASS[2])
		B._stamp(im, r)
	for k in maxi(unload, 0):                         # what is off already stands to the right of the ramp
		if k == unload - 1:
			var c := B._lay(im)
			var at: Array = [[-6, -34], [-7, -20], [-8, -10]][k]
			B._crate_box(c, cx + int(at[0]), fy + int(at[1]), 12 + k * 2, 11 + k, 4, Px.rng(SEED, 81 + k))
			B._stamp(im, c)
		if k > 0:
			var g := B._lay(im)
			B._crate_box(g, cx + 17 + (k - 1) * 8, fy - 12 + (k - 1) * 3, 13, 12, 4, Px.rng(SEED, 85 + k))
			B._stamp(im, g)
	B._outline(im, P.INK)
	return im

static func _lander_flame(i: int) -> Image:
	var im := Px.img(64, 72)
	_tongue(im, 32.0, 2, 10.0, 42 + [0, 6, 2, -3][i], i, 5)
	return im

# --- The pad kit and the small landing pad it folds out to -----------------------------------------------

static func _kit() -> Image:
	var im := Px.img(76, 66)
	var o := origin("kit")
	var p := B._lay(im)                               # pallet
	Px.rect(p, 6, o.y - 9, 64, 4, P.WOOD[3])
	Px.rect(p, 6, o.y - 9, 64, 1, P.WOOD[4])
	for x: int in [7, 33, 59]:
		Px.rect(p, x, o.y - 5, 10, 5, P.WOOD[2])
		Px.rect(p, x, o.y - 5, 1, 5, P.WOOD[3])
	B._stamp(im, p)
	for k in 3:                                       # three plates of the pad, folded on top of each other
		var y := o.y - 16 - k * 7
		var x0 := 8 + k % 2
		var l := B._lay(im)
		if k == 2:                                    # the top one shows its paint: the ring and the arrow of the pad
			_poly(l, [x0 + 9, y - 17, x0 + 51, y - 17, x0 + 60, y - 9, x0 + 60, y, x0, y, x0, y - 9], P.CONCRETE[3])
			Px.line(l, x0 + 9, y - 17, x0 + 50, y - 17, P.CONCRETE[4])
			Px.line(l, x0, y - 9, x0 + 8, y - 16, P.CONCRETE[4])
			Px.ellipse(l, x0 + 30.0, y - 8.0, 17.0, 6.6, P.CLOTH_CREAM[3])
			Px.ellipse(l, x0 + 30.0, y - 8.0, 14.5, 5.0, P.CONCRETE[2])
			_poly(l, [x0 + 30, y - 12, x0 + 36, y - 7, x0 + 33, y - 4, x0 + 27, y - 4, x0 + 24, y - 7], P.CLOTH_CREAM[3])
		for x in range(x0, x0 + 60):
			for yy in range(y, y + 6):
				Px.put(l, x, yy, P.BRASS[3] if posmod(x + yy + k * 5, 12) < 6 else P.SLATE[1])
		Px.rect(l, x0, y, 60, 1, P.CONCRETE[4])
		Px.rect(l, x0, y + 5, 60, 1, P.CONCRETE[1])
		B._stamp(im, l)
	for x: int in [15, 57]:                                # straps over the stack
		var s := B._lay(im)
		var lean := 3 if x < 38 else -3
		_poly(s, [x + lean, o.y - 46, x + lean + 4, o.y - 46, x + 4, o.y - 30, x, o.y - 30], P.CLOTH_TEAL[3])
		Px.rect(s, x, o.y - 30, 4, 22, P.CLOTH_TEAL[2])
		Px.rect(s, x, o.y - 30, 1, 22, P.CLOTH_TEAL[3])
		Px.rect(s, x, o.y - 15, 4, 3, P.BRASS[3])
		B._stamp(im, s)
	for x: int in [28, 45]:                                # two beacons, folded down, behind the label
		var lm := B._lay(im)
		B._post(lm, x, o.y - 52, 3, 8, STEEL)
		Px.rect(lm, x - 1, o.y - 55, 5, 4, P.LIT)
		Px.rect(lm, x - 1, o.y - 55, 5, 1, P.LIT_HI)
		B._stamp(im, lm)
	var tg := B._lay(im)                              # the label
	Px.rect(tg, 30, o.y - 27, 16, 16, P.CLOTH_CREAM[3])
	Px.rect(tg, 30, o.y - 12, 16, 1, P.CLOTH_CREAM[1])
	Px.rect(tg, 30, o.y - 27, 16, 1, WHITE5[4])
	B._stamp(im, tg)
	_mark(im, 38, o.y - 14)
	B._outline(im, P.INK)
	return im

static func _landpad() -> Image:
	var im := Px.img(112, 106)
	_slab(im, Rect2i(8, 6, 96, 86), 16, 8, true, 91)
	Px.ellipse(im, 56.0, 50.0, 32.0, 26.0, P.CLOTH_CREAM[3])
	Px.ellipse(im, 56.0, 50.0, 29.5, 23.8, P.CONCRETE[2])
	_poly(im, [56, 30, 68, 50, 63, 65, 49, 65, 44, 50, 52, 45], P.CLOTH_CREAM[3])
	_poly(im, [56, 43, 62, 53, 59, 62, 53, 62, 50, 53], P.CONCRETE[2])
	for x: int in [40, 72]:                                # seams where the plates unfolded
		Px.rect(im, x, 15, 1, 69, P.CONCRETE[1])
		Px.rect(im, x + 1, 15, 1, 69, P.CONCRETE[4])
	for q in [Vector2i(17, 14), Vector2i(94, 14), Vector2i(17, 82), Vector2i(94, 82), Vector2i(55, 86), Vector2i(55, 9)]:
		_lamp(im, q.x, q.y)
	B._outline(im, P.INK)
	return im

# --- The small sealed town -------------------------------------------------------------------------------

## The home: a rounded, red-tiled hut like the ones at home, but tight: cream shell, white ribs, an air lock.
static func _home_a() -> Image:
	var im := Px.img(84, 94)
	var o := origin("home.a")
	var f := o.y
	var tk := B._lay(im)                              # air tank at the left end
	_lathe(tk, 11, f - 46, _capsule(7.0, 6, 32, 0.5), [[0, P.SIDING_BLUE], [12, WHITE5], [17, P.SIDING_BLUE], [34, STEEL]], 2.0)
	B._stamp(im, tk)
	var w := B._lay(im)                               # front wall
	Px.rect(w, 16, f - 32, 58, 32, WHITE5[3])
	Px.rect(w, 16, f - 32, 58, 5, WHITE5[1])
	Px.rect(w, 16, f - 27, 2, 27, WHITE5[4])
	Px.rect(w, 70, f - 27, 4, 27, WHITE5[2])
	B._masonry(w, 16, f - 8, 58, 8, Px.rng(SEED, 101), 4, P.BRICK)
	B._stamp(im, w)
	var r := B._lay(im)                               # the vault
	for y in range(f - 66, f - 26):
		var t := float(f - 26 - y) / 40.0
		var inset := int(7.0 * pow(t, 3.0))
		var tone := 1 if t < 0.1 else (2 if t < 0.42 else (3 if t < 0.84 else 4))
		var row := int(asin(clampf(t, 0.0, 1.0)) * 7.0)
		for x in range(12 + inset, 78 - inset):
			var k2 := tone
			if posmod(x + row * 4, 8) == 0:
				k2 -= 1
			elif Px.hash3((x + row * 4) / 8, row, 103) % 6 == 0:
				k2 += 1
			if x > 72 - inset:
				k2 -= 1
			Px.put(r, x, y, P.ROOF[clampi(k2, 0, 4)])
	for k in range(1, 7):                             # course lines, closer together towards the top
		var y2 := f - 26 - int(sin(k / 7.0 * PI * 0.5) * 40.0)
		Px.rect(r, 13, y2, 64, 1, P.ROOF[1])
	B._stamp(im, r)
	for x: int in [12, 43, 73]:                            # white ribs over the tiles
		var rb := B._lay(im)
		var ins := 3 if x != 43 else 0
		var ln := 36 if x == 43 else 60               # the end hoops stand on the ground, on steel shoes
		Px.rect(rb, x, f - 60, 5, ln, WHITE5[3])
		Px.rect(rb, x, f - 60, 1, ln, WHITE5[4])
		Px.rect(rb, x + 4, f - 60, 1, ln, WHITE5[1])
		if x != 43:
			B._box(rb, x - 1, f - 4, 7, 5, STEEL[4], STEEL[3], STEEL[1])
		_poly(rb, [x, f - 60, x + 5, f - 60, x + 5 + (ins if x < 43 else -ins), f - 67, x + (ins if x < 43 else -ins), f - 67], WHITE5[4])
		B._stamp(im, rb)
	_port(im, 28.0, f - 17.0, 5.0)
	var al := B._lay(im)                              # the air lock, standing out from the wall
	Px.ellipse(al, 58.0, f - 26.0, 13.0, 9.0, WHITE5[3])
	Px.rect(al, 45, f - 26, 26, 28, WHITE5[3])
	Px.ellipse(al, 57.0, f - 27.5, 10.0, 6.0, WHITE5[4])
	Px.rect(al, 45, f - 26, 2, 28, WHITE5[4])
	Px.rect(al, 67, f - 24, 4, 26, WHITE5[1])
	Px.rect(al, 45, f - 1, 26, 3, P.BRICK[2])
	B._stamp(im, al)
	_door(im, 51, f - 24, 14, 25)
	_lamp(im, 57, f - 31)
	var v := B._lay(im)                               # air pipe on the roof
	B._post(v, 25, f - 74, 5, 14, STEEL)
	Px.rect(v, 23, f - 77, 9, 4, P.ROOF[3])
	Px.rect(v, 23, f - 77, 9, 1, P.ROOF[4])
	B._stamp(im, v)
	B._outline(im, P.INK)
	return im

## The round home: a dome with a tiled cap, a porch lock and a planter behind glass.
static func _home_b() -> Image:
	var im := Px.img(84, 94)
	var f := origin("home.b").y
	var half: Array = []
	for i in 46:
		var t := (i + 0.7) / 46.0
		half.append(32.0 * pow(1.0 - (1.0 - t) * (1.0 - t), 0.5))
	half.append_array(_tube(32.0, 14))
	var d := B._lay(im)
	_lathe(d, 42, f - 64, half, [[0, P.ROOF], [6, _dim(P.ROOF)], [7, P.ROOF], [13, _dim(P.ROOF)], [14, P.ROOF],
		[20, _dim(P.ROOF)], [21, P.ROOF], [24, P.BRASS], [26, WHITE5], [44, _dim(WHITE5)], [45, WHITE5], [52, P.BRICK],
		[55, _dim(P.BRICK)], [56, P.BRICK]], 7.0)
	B._stamp(im, d)
	for x: int in [20, 64]:
		_port(im, x, f - 24.0, 4.5)
	for s: int in [-1, 1]:                                 # ribs
		for k in 26:
			var y := f - 38 - k
			var hw: float = half[clampi(26 - k, 0, 59)]
			Px.rect(im, 42 + int(s * hw * 0.52), y + 4, 2, 1, WHITE5[4 if s < 0 else 3])
	var p := B._lay(im)
	Px.ellipse(p, 42.0, f - 22.0, 13.0, 10.0, WHITE5[3])
	Px.rect(p, 29, f - 22, 26, 24, WHITE5[3])
	Px.ellipse(p, 41.0, f - 24.0, 10.0, 6.5, WHITE5[4])
	Px.rect(p, 29, f - 22, 2, 24, WHITE5[4])
	Px.rect(p, 51, f - 20, 4, 22, WHITE5[1])
	Px.rect(p, 29, f - 1, 26, 3, P.BRICK[2])
	B._stamp(im, p)
	_door(im, 35, f - 22, 14, 23)
	_lamp(im, 41, f - 29)
	var v := B._lay(im)
	B._post(v, 58, f - 68, 5, 16, STEEL)
	Px.rect(v, 56, f - 71, 9, 4, P.ROOF[3])
	Px.rect(v, 56, f - 71, 9, 1, P.ROOF[4])
	B._stamp(im, v)
	var a := B._lay(im)
	Px.rect(a, 41, f - 74, 2, 11, STEEL[3])
	B._stamp(im, a)
	Px.rect(im, 41, f - 76, 2, 3, P.BEACON)
	B._outline(im, P.INK)
	return im

## The greenhouse: rows of green under a ribbed glass dome on a brick ring.
static func _dome() -> Image:
	var im := Px.img(112, 112)
	var f := origin("greenhouse").y
	var c := Vector2(56, f - 30)
	var rx := 46.0
	var ry := 52.0
	var g := B._lay(im)
	Px.ellipse(g, c.x, c.y, rx, ry, P.GLASS[1])
	Px.ellipse(g, c.x, c.y + 4.0, rx, 24.0, P.GLASS[0])
	g.fill_rect(Rect2i(0, int(c.y) + 16, 112, 60), Color(0, 0, 0, 0))
	for row in 3:                                     # beds, back to front
		var y := int(c.y) - 12 + row * 13
		var hw := int(rx * [0.72, 0.86, 0.9][row])
		Px.rect(g, int(c.x) - hw, y, hw * 2, 3, P.DIRT[1])
		for x in range(int(c.x) - hw + 2, int(c.x) + hw - 3, 6):
			var h := 6 + Px.hash3(x, row, 111) % 6
			var k := 2 + Px.hash3(x, row, 112) % 2
			Px.rect(g, x + 1, y - h, 1, h, P.LEAF[1])
			Px.ellipse(g, x + 1.5, y - h + 1.0, 3.0, 3.0, P.LEAF[k])
			Px.ellipse(g, x + 2.5, y - h * 0.5, 2.5, 2.0, P.LEAF[k - 1])
			Px.put(g, x, y - h, P.LEAF[4])
			if Px.hash3(x, row, 113) % 3 == 0:
				Px.rect(g, x + 1, y - h + 2, 2, 2, P.BERRY[2] if row % 2 == 0 else P.BRASS[3])
	for y in range(0, int(c.y) + 17):                 # glass in front, as on the farms: tinted all over, two streaks
		for x in 112:
			if Px.get_a(g, x, y) < 0.5:
				continue
			var q := g.get_pixel(x, y)
			var e := (x - c.x) / rx + (y - c.y) / ry
			var up := (c.y - y) / ry
			if up > 0.74:                             # the top panes mirror the sky
				q = P.GLASS[4] if e < -0.8 else P.GLASS[3]
			elif e < -0.92:
				q = q.lerp(P.GLASS[4], 0.62)
			elif up > 0.42:
				q = q.lerp(P.GLASS[3], 0.5)
			else:
				q = q.lerp(P.GLASS[4], 0.2 if e > 0.5 else 0.28)
			if posmod(2 * x + y, 90) < 7 and up > -0.1:
				q = q.lerp(P.GLASS[5], 0.5)
			g.set_pixel(x, y, Color(q.r, q.g, q.b, 1.0))
	for row in 3:                                     # grow lamps on short rails under white hoods
		var y := int(c.y) - 28 + row * 13
		var n: int = [3, 4, 5][row]
		for k in n:
			var x := int(c.x) - n * 8 + 4 + k * 16
			Px.rect(g, x, y, 8, 1, WHITE5[4])
			Px.rect(g, x + 1, y + 1, 6, 1, P.GROW)
	B._stamp(im, g)
	for k in [-0.68, -0.25, 0.25, 0.68]:              # ribs
		for j in 160:
			var a := PI * j / 159.0
			var y := c.y - sin(a) * ry if j < 80 else c.y + (j - 80) * 0.2
			var x: float = c.x + k * rx * sqrt(maxf(0.0, 1.0 - pow(minf(0.0, y - c.y) / ry, 2.0)))
			Px.rect(im, int(x), int(y), 2, 1, WHITE5[4 if k < 0.0 else 3])
	for k in [0.42, 0.8]:
		var y := int(c.y - ry * k)
		var hw := rx * sqrt(1.0 - k * k)
		for x in range(int(c.x - hw), int(c.x + hw)):
			var fx := (x - c.x) / hw
			Px.rect(im, x, y + int(5.0 * sqrt(maxf(0.0, 1.0 - fx * fx))), 1, 2, WHITE5[4 if fx < 0.2 else 2])
	var b := B._lay(im)
	_lathe(b, 56, f - 17, _tube(48.0, 11), [[0, WHITE5], [3, P.BRICK], [6, _dim(P.BRICK)], [7, P.BRICK], [10, _dim(P.BRICK)]], 7.0)
	B._stamp(im, b)
	var p := B._lay(im)
	Px.ellipse(p, 56.0, f - 23.0, 13.0, 10.0, WHITE5[3])
	Px.rect(p, 43, f - 23, 26, 25, WHITE5[3])
	Px.ellipse(p, 55.0, f - 25.0, 10.0, 6.5, WHITE5[4])
	Px.rect(p, 43, f - 23, 2, 25, WHITE5[4])
	Px.rect(p, 65, f - 21, 4, 23, WHITE5[1])
	Px.rect(p, 43, f - 1, 26, 3, P.BRICK[2])
	B._stamp(im, p)
	_door(im, 49, f - 23, 14, 24)
	_lamp(im, 55, f - 30)
	var cap := B._lay(im)
	Px.ellipse(cap, 56.0, c.y - ry + 2.0, 9.0, 4.5, P.ROOF[2])
	Px.ellipse(cap, 55.0, c.y - ry + 1.0, 7.0, 3.0, P.ROOF[3])
	B._stamp(im, cap)
	B._outline(im, P.INK)
	return im

## The drill: a brass derrick over the hole, the motor head riding up and down, a cabin and a belt to the pile.
static func _drill(i: int, ice: bool) -> Image:
	var im := Px.img(112, 146)
	var f := origin("drill.ice").y
	var ore: Array = P.ICE if ice else P.STONE
	var cx := 60
	var top := f - 118
	var pl := B._lay(im)                              # floor plate and the hole
	Px.ellipse(pl, cx, f - 20.0, 34.0, 15.0, STEEL[1])
	Px.ellipse(pl, cx, f - 22.0, 34.0, 15.0, STEEL[3])
	Px.ellipse(pl, cx, f - 22.0, 17.0, 7.5, STEEL[1])
	Px.ellipse(pl, cx, f - 21.5, 15.0, 6.2, P.INK)
	B._stamp(im, pl)
	for s: int in [-1, 1]:                                 # back legs of the derrick
		var bl := B._lay(im)
		Px.line(bl, cx + s * 5, top + 8, cx + s * 20, f - 32, STEEL[1], 3)
		B._stamp(im, bl)
	var ride: int = [0, 7, 13, 7][i]
	var bit := B._lay(im)                             # pipe, bit, motor
	Px.rect(bit, cx - 2, top + 10, 5, f - 24 - top - 10, STEEL[3])
	Px.rect(bit, cx - 2, top + 10, 1, f - 24 - top - 10, STEEL[4])
	for k in 12:
		Px.line(bit, cx - 2, f - 50 + k * 4 - i, cx + 2, f - 48 + k * 4 - i, STEEL[1])
	bit.fill_rect(Rect2i(0, f - 22, 112, 40), Color(0, 0, 0, 0))
	B._stamp(im, bit)
	var m := B._lay(im)
	B._box(m, cx - 10, top + 30 + ride, 21, 18, P.ROOF[4], P.ROOF[3], P.ROOF[1])
	Px.rect(m, cx - 10, top + 38 + ride, 21, 3, P.CLOTH_CREAM[3])
	Px.rect(m, cx - 6, top + 48 + ride, 13, 5, STEEL[2])
	Px.rect(m, cx - 6, top + 33 + ride, 3, 3, P.LIT)
	B._stamp(im, m)
	for s: int in [-1, 1]:                                 # front legs with cross bars
		var fl := B._lay(im)
		var q := P.BRASS
		Px.line(fl, cx + s * 6, top + 4, cx + s * 31, f - 14, q[3 if s < 0 else 2], 4)
		Px.line(fl, cx + s * 6 - 1, top + 4, cx + s * 31 - 1, f - 14, q[4 if s < 0 else 3], 1)
		Px.rect(fl, cx + s * 32 - 5, f - 15, 11, 5, P.CONCRETE[3])
		Px.rect(fl, cx + s * 32 - 5, f - 11, 11, 1, P.CONCRETE[1])
		B._stamp(im, fl)
	for y in [f - 82, f - 50]:
		var hw := int(6.0 + 25.0 * float(y - top - 4) / float(f - 18 - top))
		var cb := B._lay(im)
		B._box(cb, cx - hw - 1, y, hw * 2 + 3, 4, P.BRASS[4], P.BRASS[3], P.BRASS[1])
		B._stamp(im, cb)
	var hd := B._lay(im)
	B._box(hd, cx - 11, top - 1, 23, 8, P.BRASS[4], P.BRASS[3], P.BRASS[1])
	Px.ellipse(hd, cx + 0.5, top - 4.0, 6.0, 6.0, STEEL[2])
	Px.ellipse(hd, cx + 0.5, top - 4.0, 3.0, 3.0, STEEL[4])
	B._stamp(im, hd)
	Px.rect(im, cx, top - 14, 2, 5, STEEL[2])
	Px.rect(im, cx, top - 16, 2, 3, P.BEACON)
	var pi := B._lay(im)                              # the pile
	for k in 26:
		var t := Px.rand01(k, 1, 121)
		var y := f - 3 - int(t * 15.0)
		var x := 93 + int((Px.rand01(k, 2, 122) - 0.5) * (30.0 - t * 22.0))
		var r := 3 + Px.hash3(k, 3, 123) % 2
		Px.ellipse(pi, x + 0.5, y, r + 1.0, r, _t(ore, 1))
		Px.ellipse(pi, x - 0.3, y - 0.8, r, r - 0.8, _t(ore, 3))
		Px.put(pi, x - 1, y - 2, _t(ore, 4))
		if not ice and k % 3 == 0:
			Px.rect(pi, x, y - 1, 2, 2, P.ROOF[2] if k % 2 else P.BRASS[3])
	B._stamp(im, pi)
	var bt := B._lay(im)                              # belt from the hole up to the pile
	Px.line(bt, cx + 12, f - 18, 92, f - 32, P.SLATE[1], 5)
	Px.line(bt, cx + 12, f - 20, 92, f - 34, P.SLATE[3], 1)
	Px.rect(bt, 86, f - 28, 3, 18, STEEL[2])
	B._stamp(im, bt)
	for k in 3:
		var t := fposmod(k / 3.0 + i / 12.0, 1.0)
		Px.rect(im, cx + 13 + int(t * 28.0), f - 24 - int(t * 14.0), 5, 4, P.INK)
		Px.rect(im, cx + 14 + int(t * 28.0), f - 23 - int(t * 14.0), 3, 2, _t(ore, 3))
	var h := B._lay(im)                               # the driver's cabin
	Px.rect(h, 5, f - 28, 30, 28, WHITE5[3])
	Px.rect(h, 5, f - 28, 2, 28, WHITE5[4])
	Px.rect(h, 31, f - 28, 4, 28, WHITE5[1])
	B._masonry(h, 5, f - 6, 30, 6, Px.rng(SEED, 125), 3, P.BRICK)
	B._stamp(im, h)
	var rf := B._lay(im)
	B._shingles(rf, B._pv([1, f - 25, 39, f - 25, 33, f - 38, 7, f - 38]), P.ROOF, 2, 4, 6, 126)
	B._stamp(im, rf)
	_door(im, 8, f - 22, 12, 22)
	Px.rect(im, 22, f - 21, 10, 9, P.INK)
	Px.rect(im, 23, f - 20, 8, 7, P.LIT)
	Px.rect(im, 23, f - 20, 8, 2, P.LIT_HI)
	B._outline(im, P.INK)
	var out := Px.img(120, 146)                       # the roof's eave and its outline need room on the left
	Px.paste(out, im, 6, 0)
	return out

## The store: a red ribbed half-round hall, its shutter half up, warm inside, crates in and out.
static func _store() -> Image:
	var im := Px.img(116, 106)
	var f := origin("store").y
	var c := Vector2(54, f - 28)
	var rx := 46.0
	var ry := 44.0
	var back := B._lay(im)                            # the roof running back, behind the front arch
	for k in 26:
		var y := c.y - 14.0 + k * 0.54
		Px.ellipse(back, c.x + 6.0 - k * 0.23, y, rx, ry, P.ROOF[(1 if k % 7 < 1 else 2) if k < 25 else 3])
	for y in range(0, 106):
		for x in 116:
			if Px.get_a(back, x, y) > 0.5 and (x - c.x) / rx + (y - c.y) / ry * 0.8 < -0.75:
				var q := back.get_pixel(x, y)
				back.set_pixel(x, y, P.ROOF[3] if q.is_equal_approx(P.ROOF[2]) else P.ROOF[4])
	back.fill_rect(Rect2i(0, f - 2, 116, 20), Color(0, 0, 0, 0))
	B._stamp(im, back)
	var w := B._lay(im)
	Px.ellipse(w, c.x, c.y, rx, ry, WHITE5[4])
	Px.rect(w, int(c.x - rx), int(c.y), int(rx * 2.0), 28, WHITE5[4])
	w.fill_rect(Rect2i(0, f, 116, 20), Color(0, 0, 0, 0))
	Px.ellipse(w, c.x + 0.5, c.y + 1.0, rx - 4.0, ry - 4.0, WHITE5[1])
	Px.ellipse(w, c.x + 1.0, c.y + 2.0, rx - 5.0, ry - 5.0, WHITE5[3])
	Px.rect(w, int(c.x - rx) + 4, int(c.y), int(rx * 2.0) - 8, 28, WHITE5[3])
	w.fill_rect(Rect2i(0, f, 116, 20), Color(0, 0, 0, 0))
	Px.rect(w, int(c.x + rx) - 8, int(c.y) - 10, 4, 38, WHITE5[2])
	B._masonry(w, int(c.x - rx), f - 9, int(rx * 2.0), 9, Px.rng(SEED, 131), 4, P.BRICK)
	B._stamp(im, w)
	var d := B._lay(im)                               # the gate
	Px.rect(d, 24, f - 40, 50, 40, P.BRASS[2])
	Px.rect(d, 26, f - 38, 46, 38, P.LIT)
	Px.rect(d, 26, f - 22, 46, 8, P.LIT_HI)
	for k in 4:
		Px.rect(d, 26, f - 38 + k * 4, 46, 4, STEEL[3])
		Px.rect(d, 26, f - 35 + k * 4, 46, 1, STEEL[1])
	Px.rect(d, 26, f - 23, 46, 2, P.CLOTH_TEAL[2])
	B._stamp(im, d)
	for q in [[29, 14, 13, 1], [44, 12, 12, 2], [31, 24, 11, 3]]:
		var cr := B._lay(im)
		B._crate_box(cr, q[0], f - int(q[1]) - (0 if q[3] < 3 else -2), q[2], 12 if q[3] < 3 else 10, 4, Px.rng(SEED, 132 + int(q[3])))
		_stamp_below(im, cr, f - 21)
	var sg := B._lay(im)                              # the sign: a crate in a brass ring
	Px.ellipse(sg, 50.0, f - 54.0, 11.0, 10.0, P.BRASS[3])
	Px.ellipse(sg, 50.5, f - 53.5, 9.0, 8.0, P.CLOTH_TEAL[1])
	Px.rect(sg, 45, f - 58, 11, 9, P.WOOD[3])
	Px.rect(sg, 45, f - 58, 11, 1, P.WOOD[4])
	Px.rect(sg, 45, f - 54, 11, 1, P.WOOD[1])
	Px.rect(sg, 50, f - 58, 1, 9, P.WOOD[1])
	B._stamp(im, sg)
	_lamp(im, 18, f - 34)
	_lamp(im, 79, f - 34)
	var g := B._lay(im)
	B._crate_box(g, 90, f - 15, 18, 16, 5, Px.rng(SEED, 137))
	B._stamp(im, g)
	var g2 := B._lay(im)
	B._crate_box(g2, 92, f - 27, 14, 12, 4, Px.rng(SEED, 138))
	B._stamp(im, g2)
	var br := B._lay(im)
	B._barrel(br, 77, f - 12, 11, 14)
	B._stamp(im, br)
	B._outline(im, P.INK)
	return im

## Stamp a layer but keep only what is below row y0 (things standing under a half-open shutter).
static func _stamp_below(im: Image, l: Image, y0: int) -> void:
	l.fill_rect(Rect2i(0, 0, l.get_width(), y0), Color(0, 0, 0, 0))
	B._stamp(im, l)

# --- People in suits -------------------------------------------------------------------------------------

const LIFT_L := [0, 2, 3, 0, 0, 0]
const LIFT_R := [0, 0, 0, 0, 2, 3]
const STEP := [[4, 0], [2, 0], [-1, 0], [-4, 1], [-2, 3], [2, 3]]   # the near boot [forward, up]; the far one is 3 frames off
const UP := -2                               # suits stand higher on their boots than bare colonists

## Frame i of the walk (i < 0 = standing still). "e" faces right, "w" is "e" turned over, "s" to us, "n" away.
static func _suit(hero: bool, dir: String, i: int) -> Image:
	if dir == "w":
		return Px.flipped(_suit(hero, "e", i))
	if dir == "e":
		return _suit_side(hero, i)
	return _suit_front(hero, i, dir == "n")

static func _limb(im: Image, a: Vector2, b: Vector2, glove: Color, dark: bool) -> void:
	var l := Px.img(48, 48)
	var k := 1 if dark else 2
	People._seg(l, a, b, P.CLOTH_CREAM[k], 4)
	if not dark:
		People._seg(l, a + Vector2(-1, -1), b + Vector2(-1, -1), P.CLOTH_CREAM[3], 1)
	Px.rect(l, int(b.x) - 1, int(b.y) - 1, 4, 4, glove)
	People._layer_on(im, l, P.INK)

static func _boot_leg(im: Image, x: int, bottom: int, trim: Array, dark: bool) -> void:
	var l := Px.img(48, 48)
	Px.rect(l, x, 33, 5, bottom - 34, P.CLOTH_CREAM[1 if dark else 2])
	Px.rect(l, x, 33, 1, bottom - 34, P.CLOTH_CREAM[2 if dark else 3])
	Px.rect(l, x, bottom - 3, 6, 4, trim[0 if dark else 1])
	Px.rect(l, x, bottom - 3, 5, 1, trim[1 if dark else 2])
	People._layer_on(im, l, P.INK)

static func _body(im: Image, by: int, trim: Array, back: bool) -> void:
	var l := Px.img(48, 48)
	Px.shaded_ellipse(l, 24.0, 33.0 + by, 7.5, 6.0, P.CLOTH_CREAM, 1, 3, false, 0.6)
	Px.rect(l, 17, 35 + by, 14, 2, trim[2])
	Px.rect(l, 17, 36 + by, 14, 1, trim[1])
	if not back:
		Px.rect(l, 22, 30 + by, 5, 4, P.METAL[2])
		Px.rect(l, 23, 31 + by, 1, 1, P.BRASS[4])
		Px.rect(l, 25, 31 + by, 1, 1, trim[3])
	People._layer_on(im, l, P.INK)

static func _pack(im: Image, r: Rect2i, trim: Array) -> void:
	var l := Px.img(48, 48)
	B._rrect(l, r.position.x, r.position.y, r.size.x, r.size.y, 2.0, P.METAL[3])
	Px.rect(l, r.position.x + r.size.x - 2, r.position.y + 2, 1, r.size.y - 3, P.METAL[1])
	Px.rect(l, r.position.x + 1, r.position.y + 4, r.size.x - 2, 2, trim[2])
	Px.rect(l, r.position.x + 2, r.position.y + 7, 2, 2, P.LIT)
	People._layer_on(im, l, P.INK)

## The bubble: glass over whatever head is already in `h` (20 x 20, centre 10, 11.5), a shell behind, a steel collar.
static func _helmet(im: Image, h: Image, x: int, y: int, hero: bool, dir: String) -> void:
	var trim: Array = P.CLOTH_RED if hero else P.CLOTH_TEAL
	var shell: Array = P.METAL if hero else P.CLOTH_CREAM
	var l := Px.img(48, 48)
	var c := Vector2(x + 10.0, y + 11.0)
	Px.ellipse(l, c.x, c.y, 10.0, 9.6, P.GLASS[2])
	Px.ellipse(l, c.x - 1.0, c.y - 1.0, 8.4, 8.0, P.GLASS[3])
	if h != null:
		Px.paste(l, h, x, y)
		for yy in 48:                                 # nothing pokes out of the glass
			for xx in 48:
				var e := Vector2((xx + 0.5 - c.x) / 10.0, (yy + 0.5 - c.y) / 9.6).length_squared()
				if e > 1.0:
					l.set_pixel(xx, yy, Color(0, 0, 0, 0))
				elif e > 0.78 and Px.get_a(l, xx, yy) > 0.5:
					l.set_pixel(xx, yy, l.get_pixel(xx, yy).lerp(P.GLASS[4], 0.6))
	var n := Px.img(48, 48)                           # the hard shell
	Px.shaded_ellipse(n, c.x, c.y, 10.0, 9.6, shell, shell.size() - 3, shell.size() - 1, false, 0.5)
	if dir == "e":
		for yy in 48:
			for xx in 48:
				if xx + 0.5 - c.x > -5.0 - 2.0 * sin((yy - c.y) * 0.16):
					n.set_pixel(xx, yy, Color(0, 0, 0, 0))
	elif dir == "s":
		n = Px.img(48, 48)
	Px.paste(l, n, 0, 0)
	if dir == "n":
		Px.rect(l, int(c.x) - 1, int(c.y) - 9, 3, 15, trim[2])
		Px.rect(l, int(c.x) - 1, int(c.y) - 9, 1, 15, trim[3])
	else:                                             # the shine
		var sx := 1 if dir == "e" else -6
		Px.rect(l, int(c.x) + sx, int(c.y) - 7, 4, 1, P.GLASS[5])
		Px.rect(l, int(c.x) + sx - 1, int(c.y) - 6, 2, 2, P.GLASS[5])
	Px.rect(l, int(c.x) - 6, int(c.y) + 8, 13, 3, P.METAL[2])
	Px.rect(l, int(c.x) - 6, int(c.y) + 8, 13, 1, P.METAL[4])
	if dir == "s":                                    # little lamps on the collar: the face reads at night
		Px.rect(l, int(c.x) + 5, int(c.y) + 8, 2, 2, P.LIT)
		Px.rect(l, int(c.x) - 6, int(c.y) + 8, 2, 2, P.LIT)
	People._layer_on(im, l, P.INK)
	if hero:                                          # the crest
		var k := Px.img(48, 48)
		if dir == "e":
			_poly(k, [c.x - 8, c.y - 6, c.x - 4, c.y - 13, c.x + 5, c.y - 13, c.x + 3, c.y - 9, c.x - 4, c.y - 8], P.CLOTH_RED[2])
			Px.line(k, int(c.x) - 4, int(c.y) - 13, int(c.x) + 4, int(c.y) - 13, P.CLOTH_RED[3])
		else:
			Px.rect(k, int(c.x) - 1, int(c.y) - 13, 3, 6, P.CLOTH_RED[2])
			Px.rect(k, int(c.x) - 1, int(c.y) - 13, 1, 6, P.CLOTH_RED[3])
		People._layer_on(im, k, P.INK)

static func _face_front(hero: bool) -> Image:
	var h := Px.img(20, 20)
	Px.shaded_ellipse(h, 10.0, 12.0, 7.6, 6.6, P.SKIN, 1, 3, false, 0.75)
	var r := Px.img(20, 20)
	Px.shaded_ellipse(r, 10.0, 10.5, 8.2, 7.0, P.HAIR, 0, 3, false, 0.35)
	r.fill_rect(Rect2i(4, 9, 12, 12), Color(0, 0, 0, 0))
	r.fill_rect(Rect2i(0, 14, 20, 6), Color(0, 0, 0, 0))
	Px.rect(r, 6, 9, 3, 1, P.HAIR[1])
	Px.rect(r, 11, 9, 2, 1, P.HAIR[2])
	Px.paste(h, r, 0, 0)
	Px.rect(h, 6, 11, 2, 3, P.INK)
	Px.rect(h, 12, 11, 2, 3, P.INK)
	Px.put(h, 6, 11, P.CLOTH_CREAM[3])
	Px.put(h, 12, 11, P.CLOTH_CREAM[3])
	for x: int in [4, 14]:
		Px.rect(h, x, 14, 2, 1, P.SKIN[3].lerp(P.BERRY[3], 0.55))
	if hero:
		Px.rect(h, 5, 10, 3, 1, P.HAIR[0])
		Px.rect(h, 12, 10, 3, 1, P.HAIR[0])
	return h

static func _suit_side(hero: bool, i: int) -> Image:
	var im := Px.img(48, 48)
	var q: Dictionary = People._walk_pose(i) if i >= 0 else {"fl": [0, 0], "bl": [0, 0], "by": 0, "hb": 0, "fh": Vector2(6, 2), "bh": Vector2(-7, 2)}
	var trim: Array = P.CLOTH_RED if hero else P.CLOTH_TEAL
	var by: int = int(q["by"]) + UP
	var hy := by + int(q["hb"])
	var near: Array = STEP[i] if i >= 0 else [0, 0]
	var far: Array = STEP[(i + 3) % 6] if i >= 0 else [0, 0]
	if hero:
		People._cape(im, 24.0, 33.0 + by, [0, 1, 2, 2, 1, 0][maxi(i, 0)])
	_limb(im, Vector2(20, 30 + by), Vector2(24, 33 + by) + (q["bh"] as Vector2), trim[1], true)
	_pack(im, Rect2i(11, 25 + by, 8, 12), trim)
	_boot_leg(im, 19 + int(far[0]), 41 - int(far[1]), trim, true)
	_boot_leg(im, 23 + int(near[0]), 41 - int(near[1]), trim, false)
	_body(im, by, trim, false)
	_helmet(im, People._head_colonist(false), 14, 10 + hy, hero, "e")
	_limb(im, Vector2(26, 31 + by), Vector2(24, 34 + by) + (q["fh"] as Vector2), trim[2], false)
	Px.rect(im, 27, 29 + hy, 2, 2, P.LIT)             # the collar lamp, over the arm: it must not blink with the steps
	People._ink(im)
	return im

static func _suit_front(hero: bool, i: int, back: bool) -> Image:
	var im := Px.img(48, 48)
	var trim: Array = P.CLOTH_RED if hero else P.CLOTH_TEAL
	var by: int = (int(People.WALK_BY[i]) if i >= 0 else 0) + UP
	var hy: int = by + (int(People.WALK_HB[i]) if i >= 0 else 0)
	var sw: int = People.WALK_SW[i] if i >= 0 else 0
	if not back:
		_pack(im, Rect2i(16, 24 + by, 16, 10), trim)
	_boot_leg(im, 18, 41 - (int(LIFT_L[i]) if i >= 0 else 0), trim, false)
	_boot_leg(im, 25, 41 - (int(LIFT_R[i]) if i >= 0 else 0), trim, false)
	_body(im, by, trim, back)
	_limb(im, Vector2(17, 31 + by), Vector2(14, 36 + by - sw), trim[2], false)
	_limb(im, Vector2(30, 31 + by), Vector2(32, 36 + by + sw), trim[1], false)
	if back:
		if hero:
			var cp := Px.img(48, 48)
			_poly(cp, [17, 28 + by, 31, 28 + by, 33 + sw, 40, 15 + sw, 40], P.CLOTH_RED[2])
			_poly(cp, [26, 28 + by, 31, 28 + by, 33 + sw, 40, 27 + sw, 40], P.CLOTH_RED[1])
			Px.line(cp, 18, 29 + by, 16 + sw, 39, P.CLOTH_RED[3])
			People._layer_on(im, cp, P.INK)
		_pack(im, Rect2i(18, 27 + by, 12, 10), trim)
	_helmet(im, null if back else _face_front(hero), 14, 10 + hy, hero, "n" if back else "s")
	People._ink(im)
	return im
