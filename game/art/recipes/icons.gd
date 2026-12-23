extends RefCounted
## HUD icons, 16x16 (origin = centre): every resource (Defs.RES_NAMES) and one per buildable kind
## (Defs.BUILD_ORDER). They sit in parchment slot wells at 2-3x, so they must read at 32-48 screen
## px: bold silhouettes, one INK outline round the whole icon, cel shading lit from the top-left.
## Art stays inside the 14x14 box (pixels 1..14) so the outline fits. No randomness needed.

const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")

const N := 16
const ORIGIN := Vector2i(8, 8)

static func build(s, seed: int) -> void:
	var _unused := seed
	s.add("icon/logs", _ink(_logs()), ORIGIN)
	s.add("icon/stone", _ink(_stone()), ORIGIN)
	s.add("icon/food", _ink(_food()), ORIGIN)
	s.add("icon/planks", _ink(_planks()), ORIGIN)
	s.add("icon/shelter", _ink(_shelter()), ORIGIN)
	s.add("icon/storage", _ink(_storage()), ORIGIN)
	s.add("icon/campfire", _ink(_campfire()), ORIGIN)
	s.add("icon/woodcutter", _ink(_woodcutter()), ORIGIN)
	s.add("icon/quarry", _ink(_quarry()), ORIGIN)
	s.add("icon/forager", _ink(_forager()), ORIGIN)
	s.add("icon/farm", _ink(_farm()), ORIGIN)
	s.add("icon/sawmill", _ink(_sawmill()), ORIGIN)
	# stage 2
	s.add("icon/wheat", _ink(_wheat()), ORIGIN)
	s.add("icon/flour", _ink(_flour()), ORIGIN)
	s.add("icon/bread", _ink(_bread()), ORIGIN)
	s.add("icon/wool", _ink(_wool()), ORIGIN)
	s.add("icon/cloth", _ink(_cloth()), ORIGIN)
	s.add("icon/meat", _ink(_meat()), ORIGIN)
	s.add("icon/cut stone", _ink(_cut_stone()), ORIGIN)
	s.add("icon/house", _ink(_house()), ORIGIN)
	s.add("icon/stone_house", _ink(_stone_house()), ORIGIN)
	s.add("icon/warehouse", _ink(_warehouse()), ORIGIN)
	s.add("icon/ranch", _ink(_ranch()), ORIGIN)
	s.add("icon/mill", _ink(_mill()), ORIGIN)
	s.add("icon/bakery", _ink(_bakery()), ORIGIN)
	s.add("icon/weaver", _ink(_weaver()), ORIGIN)
	s.add("icon/mason", _ink(_mason()), ORIGIN)
	# lane nits-1224: the scaled-down buildings were unreadable
	s.add("icon/dock", _ink(_dock()), ORIGIN)
	s.add("icon/harbour", _ink(_harbour()), ORIGIN)

# --- Helpers ---------------------------------------------------------------------------------------

static func _ink(im: Image) -> Image:
	Px.outline(im, P.INK)
	return im

static func _pts(a: Array) -> PackedVector2Array:
	var out := PackedVector2Array()
	for i in range(0, a.size(), 2):
		out.append(Vector2(a[i], a[i + 1]))
	return out

## Paste `src` over `dst`; where src's edge meets pixels dst already has, draw an INK_SOFT seam
## (inside the silhouette only, so the art never grows past the 14x14 box).
static func _layer(dst: Image, src: Image) -> void:
	var u := src.get_used_rect().grow(1).intersection(Rect2i(0, 0, N, N))
	for y in range(u.position.y, u.end.y):
		for x in range(u.position.x, u.end.x):
			var c := src.get_pixel(x, y)
			if c.a > 0.5:
				dst.set_pixel(x, y, c)
			elif dst.get_pixel(x, y).a > 0.5 and (Px.get_a(src, x - 1, y) > 0.5 \
					or Px.get_a(src, x + 1, y) > 0.5 or Px.get_a(src, x, y - 1) > 0.5 \
					or Px.get_a(src, x, y + 1) > 0.5):
				dst.set_pixel(x, y, P.INK_SOFT)

## Cel-shade every opaque pixel of a layer as a pseudo-sphere fitted to its bounding box.
static func _shade(im: Image, ramp: Array, lo: int = 0, hi: int = -1, flat: float = 0.35) -> void:
	if hi < 0:
		hi = ramp.size() - 1
	var u := im.get_used_rect()
	if u.size.x <= 0:
		return
	var cx := u.position.x + u.size.x / 2.0
	var cy := u.position.y + u.size.y / 2.0
	var rx := maxf(u.size.x / 2.0, 0.5)
	var ry := maxf(u.size.y / 2.0, 0.5)
	var l := Px.LIGHT.normalized()
	var steps := hi - lo + 1
	for y in range(u.position.y, u.end.y):
		for x in range(u.position.x, u.end.x):
			if im.get_pixel(x, y).a < 0.5:
				continue
			var nx := (x + 0.5 - cx) / rx
			var ny := (y + 0.5 - cy) / ry
			var r2 := minf(nx * nx + ny * ny, 1.0)
			var n := Vector3(nx, ny, sqrt(1.0 - r2) + flat).normalized()
			var sh := clampf((n.dot(l) + 0.15) / 1.15, 0.0, 0.999)
			im.set_pixel(x, y, ramp[clampi(lo + int(sh * steps), lo, hi)])

static func _poly_layer(a: Array, c: Color) -> Image:
	var im := Px.img(N, N)
	Px.poly(im, _pts(a), c)
	return im

## A log lying end-on to the viewer: bark body running back up-right, light end grain in front
## with one growth ring and a dark heart.
static func _log(fx: float, fy: float, r: float) -> Image:
	var im := Px.img(N, N)
	for t in 2:
		Px.ellipse(im, fx + t, fy - t, r, r, P.BARK[2])
	Px.edge_light(im, P.BARK[3], P.BARK[1])
	Px.ellipse(im, fx, fy, r, r, P.BARK[1])
	var fr := r - 1.0
	for y in range(floori(fy - fr), ceili(fy + fr) + 1):
		for x in range(floori(fx - fr), ceili(fx + fr) + 1):
			var dx := x + 0.5 - fx
			var dy := y + 0.5 - fy
			var d := sqrt(dx * dx + dy * dy)
			if d > fr + 0.15:
				continue
			var c: Color = P.WOOD[4] if dx + dy < 0.8 else P.WOOD[3]
			if d > 1.0 and d < 1.75:
				c = P.WOOD[3] if dx + dy < 0.8 else P.WOOD[2]
			if d < 0.8:
				c = P.WOOD[2]
			Px.put(im, x, y, c)
	return im

## A wooden crate: dark frame, light boards, diagonal brace, metal corner studs.
static func _crate(x: int, y: int, w: int, h: int) -> Image:
	var im := Px.img(N, N)
	Px.rect(im, x, y, w, h, P.WOOD[1])
	Px.rect(im, x + 1, y + 1, w - 2, h - 2, P.WOOD[3])
	Px.rect(im, x + 1, y + 1, w - 2, 1, P.WOOD[4])
	Px.rect(im, x, y, w, 1, P.WOOD[2])
	Px.line(im, x + 1, y + h - 2, x + w - 2, y + 1, P.WOOD[2])
	Px.put(im, x, y, P.METAL[3])
	Px.put(im, x + w - 1, y, P.METAL[2])
	Px.put(im, x, y + h - 1, P.METAL[2])
	Px.put(im, x + w - 1, y + h - 1, P.METAL[1])
	return im

## A board seen from the front-top: light top face, mid front, dark underside, end grain.
static func _board(x: int, y: int, w: int) -> Image:
	var im := Px.img(N, N)
	Px.rect(im, x, y, w, 1, P.PLANK[3])
	Px.rect(im, x, y + 1, w, 2, P.PLANK[2])
	Px.rect(im, x, y + 3, w, 1, P.PLANK[1])
	Px.rect(im, x + w - 2, y, 2, 4, P.PLANK[1])
	Px.put(im, x + w - 2, y, P.PLANK[2])
	Px.put(im, x + w - 1, y + 1, P.PLANK[0])
	# grain
	Px.rect(im, x + 2, y + 2, 3, 1, P.PLANK[1])
	Px.rect(im, x + w - 7, y + 1, 2, 1, P.PLANK[1])
	return im

static func _berry(cx: float, cy: float, r: float) -> Image:
	var im := Px.img(N, N)
	Px.shaded_ellipse(im, cx, cy, r, r, P.BERRY, 0, 3)
	Px.put(im, roundi(cx - r * 0.45) , roundi(cy - r * 0.55), P.WHITE)
	return im

static func _leaf(a: Array) -> Image:
	var im := _poly_layer(a, P.LEAF[3])
	_shade(im, P.LEAF, 1, 4)
	return im

# --- Resources ---------------------------------------------------------------------------------------

static func _logs() -> Image:
	var im := Px.img(N, N)
	_layer(im, _log(4.5, 11.5, 3.5))
	_layer(im, _log(11.0, 11.5, 3.5))
	_layer(im, _log(7.5, 6.0, 3.5))
	return im

static func _stone() -> Image:
	var im := Px.img(N, N)
	var big := _poly_layer([1.5, 10, 3, 5, 7, 2, 11, 3, 13, 7, 12, 11, 3, 12], P.STONE[2])
	_shade(big, P.STONE, 1, 4)
	Px.line(big, 6, 6, 8, 8, P.STONE[1])
	Px.line(big, 8, 8, 8, 10, P.STONE[1])
	_layer(im, big)
	var small := _poly_layer([7.5, 12, 10, 9, 13.5, 9.5, 15, 12.5, 13, 15, 8.5, 15], P.STONE[2])
	_shade(small, P.STONE, 1, 4)
	_layer(im, small)
	var pebble := _poly_layer([1, 13, 2.5, 11.5, 5, 12, 6, 15, 1.5, 15], P.STONE[2])
	_shade(pebble, P.STONE, 1, 4)
	_layer(im, pebble)
	return im

static func _food() -> Image:
	var im := Px.img(N, N)
	var stem := Px.img(N, N)
	Px.line(stem, 8, 2, 8, 6, P.LEAF[1])
	Px.put(stem, 9, 2, P.LEAF[1])
	_layer(im, stem)
	_layer(im, _leaf([8.5, 3.5, 11, 1, 14.5, 1.5, 13, 4.5, 10, 5]))
	_layer(im, _berry(8.0, 7.5, 3.2))
	_layer(im, _berry(4.5, 11.0, 3.2))
	_layer(im, _berry(11.5, 11.0, 3.2))
	return im

static func _planks() -> Image:
	var im := Px.img(N, N)
	_layer(im, _board(1, 11, 12))
	_layer(im, _board(3, 7, 12))
	_layer(im, _board(2, 3, 11))
	return im

# --- Buildings ---------------------------------------------------------------------------------------

static func _shelter() -> Image:
	var im := Px.img(N, N)
	var walls := Px.img(N, N)
	Px.rect(walls, 3, 8, 10, 7, P.WOOD[3])
	Px.rect(walls, 9, 8, 4, 7, P.WOOD[2])
	Px.rect(walls, 3, 14, 10, 1, P.WOOD[1])
	Px.rect(walls, 3, 9, 10, 1, P.WOOD[1])     # eave shadow
	Px.rect(walls, 6, 10, 3, 5, P.WOOD[0])     # door
	Px.rect(walls, 6, 10, 3, 1, P.WOOD[1])
	Px.put(walls, 8, 12, P.BRASS[3])           # knob
	Px.rect(walls, 10, 11, 2, 2, P.FIRE[3])    # lit window
	_layer(im, walls)
	var roof := _poly_layer([1, 9.5, 8, 1, 15, 9.5], P.ROOF[2])
	for y in N:
		for x in N:
			if roof.get_pixel(x, y).a < 0.5:
				continue
			var c: Color = P.ROOF[3] if x < 8 else P.ROOF[2]
			if (y % 3) == 0 and y > 2:
				c = P.ROOF[2] if x < 8 else P.ROOF[1]
			roof.set_pixel(x, y, c)
	Px.rect(roof, 1, 8, 14, 2, P.ROOF[1])
	Px.rect(roof, 1, 8, 7, 1, P.ROOF[2])
	Px.edge_light(roof, P.ROOF[4], Color(0, 0, 0, 0))
	_layer(im, roof)
	return im

static func _storage() -> Image:
	var im := Px.img(N, N)
	_layer(im, _crate(1, 8, 7, 7))
	_layer(im, _crate(8, 8, 7, 7))
	_layer(im, _crate(4, 1, 8, 7))
	return im

static func _campfire() -> Image:
	var im := Px.img(N, N)
	var logs := Px.img(N, N)
	Px.line(logs, 2, 11, 13, 14, P.BARK[2], 2)
	Px.line(logs, 2, 14, 13, 11, P.BARK[3], 2)
	Px.rect(logs, 1, 10, 2, 2, P.WOOD[4])
	Px.rect(logs, 13, 10, 2, 2, P.WOOD[4])
	_layer(im, logs)
	var outer := _poly_layer([8.5, 0.5, 11, 4, 13, 7.5, 12.5, 11, 10.5, 13, 5.5, 13, 3.5, 11, 3.5, 7.5, 5.5, 5, 6.5, 6.5], P.FIRE[1])
	Px.poly(outer, _pts([8.5, 3, 11, 7, 11.5, 10.5, 10, 12.5, 6, 12.5, 4.5, 10.5, 5, 8, 6.5, 9, 7, 6]), P.FIRE[2])
	Px.poly(outer, _pts([8.5, 6, 10, 9, 9.5, 12.5, 6.5, 12.5, 6, 10.5, 7.5, 10]), P.FIRE[3])
	Px.poly(outer, _pts([8, 10, 9, 11, 8.5, 12.5, 7, 12.5]), P.FIRE[4])
	_layer(im, outer)
	var stones := Px.img(N, N)
	Px.shaded_ellipse(stones, 3.0, 13.0, 2.0, 1.6, P.STONE, 1, 4)
	Px.shaded_ellipse(stones, 13.0, 13.0, 2.0, 1.6, P.STONE, 1, 4)
	_layer(im, stones)
	return im

static func _woodcutter() -> Image:
	var im := Px.img(N, N)
	var trunk := Px.img(N, N)
	Px.rect(trunk, 5, 9, 3, 6, P.BARK[2])
	Px.rect(trunk, 7, 9, 1, 6, P.BARK[1])
	Px.rect(trunk, 4, 14, 5, 1, P.BARK[1])
	_layer(im, trunk)
	var canopy := Px.img(N, N)
	Px.ellipse(canopy, 6.5, 6.0, 5.5, 5.0, P.LEAF[3])
	Px.ellipse(canopy, 3.5, 8.5, 2.5, 2.0, P.LEAF[3])
	Px.ellipse(canopy, 9.5, 8.5, 2.5, 2.0, P.LEAF[3])
	_shade(canopy, P.LEAF, 1, 4)
	Px.put(canopy, 4, 4, P.LEAF[4])
	Px.put(canopy, 9, 9, P.LEAF[1])
	_layer(im, canopy)
	var axe := Px.img(N, N)
	Px.line(axe, 8, 14, 13, 7, P.WOOD[3], 1)
	Px.line(axe, 9, 14, 14, 7, P.WOOD[2], 1)
	Px.poly(axe, _pts([10, 5, 13, 4, 15, 3, 15, 9, 13, 8]), P.METAL[2])
	Px.rect(axe, 14, 3, 1, 6, P.METAL[4])
	Px.rect(axe, 11, 5, 2, 1, P.METAL[3])
	Px.put(axe, 12, 7, P.METAL[1])
	_layer(im, axe)
	return im

static func _quarry() -> Image:
	var im := Px.img(N, N)
	var rock := _poly_layer([4.5, 15, 4.5, 12, 7.5, 9, 11, 8.5, 14, 10, 15, 13, 14, 15], P.STONE[2])
	_shade(rock, P.STONE, 1, 4)
	Px.line(rock, 11, 11, 12, 13, P.STONE[1])
	_layer(im, rock)
	var pebble := _poly_layer([1, 15, 1.5, 12.5, 3.5, 12, 5, 13.5, 4.5, 15], P.STONE[2])
	_shade(pebble, P.STONE, 1, 4)
	_layer(im, pebble)
	var pick := Px.img(N, N)
	Px.line(pick, 3, 13, 10, 4, P.WOOD[3], 1)
	Px.line(pick, 4, 13, 11, 4, P.WOOD[2], 1)
	Px.put(pick, 3, 14, P.WOOD[1]); Px.put(pick, 4, 14, P.WOOD[1])
	_layer(im, pick)
	# crescent head bowed up-right, 2 px thick in the middle, pointed tips
	var head := Px.img(N, N)
	Px.line(head, 3, 4, 5, 2, P.METAL[3])
	Px.line(head, 5, 2, 9, 1, P.METAL[4])
	Px.line(head, 5, 3, 9, 2, P.METAL[3])
	Px.line(head, 10, 1, 12, 2, P.METAL[3])
	Px.line(head, 10, 2, 12, 3, P.METAL[2])
	Px.line(head, 13, 3, 14, 5, P.METAL[2])
	Px.line(head, 12, 4, 13, 5, P.METAL[1])
	Px.put(head, 14, 6, P.METAL[1])
	Px.put(head, 14, 7, P.METAL[1])
	Px.rect(head, 10, 3, 2, 2, P.METAL[1])
	_layer(im, head)
	return im

static func _forager() -> Image:
	var im := Px.img(N, N)
	var handle := Px.img(N, N)
	Px.ellipse(handle, 8.0, 8.0, 5.0, 6.5, P.ROPE[1])
	var hole := Px.img(N, N)
	Px.ellipse(hole, 8.0, 8.0, 3.8, 5.3, Color.WHITE)
	for y in N:
		for x in N:
			if hole.get_pixel(x, y).a > 0.5:
				handle.set_pixel(x, y, Color(0, 0, 0, 0))
	Px.edge_light(handle, P.ROPE[2], P.ROPE[0])
	_layer(im, handle)
	_layer(im, _berry(5.5, 7.5, 2.3))
	_layer(im, _berry(10.5, 7.5, 2.3))
	_layer(im, _berry(8.0, 6.5, 2.4))
	var basket := _poly_layer([1, 8, 15, 8, 13, 15, 3, 15], P.ROPE[1])
	for y in range(8, 15):
		for x in range(1, 15):
			if basket.get_pixel(x, y).a < 0.5:
				continue
			var weave := ((x + (y / 2) * 2) / 2) % 2 == 0
			var c: Color = P.WHEAT[2] if weave else P.ROPE[1]
			if x >= 10:
				c = P.ROPE[1] if weave else P.ROPE[0]
			basket.set_pixel(x, y, c)
	Px.rect(basket, 1, 8, 14, 2, P.WHEAT[3])
	Px.rect(basket, 9, 8, 6, 2, P.WHEAT[2])
	Px.rect(basket, 1, 9, 14, 1, P.ROPE[1])
	_layer(im, basket)
	return im

static func _farm() -> Image:
	var im := Px.img(N, N)
	var soil := Px.img(N, N)
	Px.ellipse(soil, 8.0, 14.0, 6.5, 1.6, P.FARMLAND[2])
	Px.rect(soil, 3, 13, 4, 1, P.FARMLAND[3])
	Px.rect(soil, 9, 14, 4, 1, P.FARMLAND[1])
	_layer(im, soil)
	var stalks := Px.img(N, N)
	Px.poly(stalks, _pts([6, 9, 10, 9, 12, 14, 4, 14]), P.WHEAT[1])
	Px.poly(stalks, _pts([6, 9, 10, 9, 9, 6, 7, 6]), P.WHEAT[1])
	for x in [5, 7, 9, 11]:
		Px.line(stalks, 8 + (x - 8) / 2, 10, x, 13, P.WHEAT[2])
	Px.line(stalks, 7, 6, 7, 8, P.WHEAT[2])
	Px.rect(stalks, 5, 9, 6, 2, P.ROPE[0])
	Px.rect(stalks, 5, 9, 5, 1, P.ROPE[2])
	_layer(im, stalks)
	# four fanned ears with 1 px gaps so the outline separates them
	var ears := Px.img(N, N)
	for e in [[2, 3, 4, 8], [5, 1, 6, 7], [9, 1, 9, 7], [13, 3, 11, 8]]:
		Px.line(ears, e[0], e[1], e[2], e[3], P.WHEAT[2], 1)
		Px.line(ears, e[0] + 1, e[1], e[2] + 1, e[3], P.WHEAT[2], 1)
	for y in N:
		for x in N:
			if ears.get_pixel(x, y).a < 0.5:
				continue
			var left := Px.get_a(ears, x - 1, y) < 0.5
			var c: Color
			if left:
				c = P.WHEAT[3] if y % 2 == 0 else P.WHEAT[2]
			else:
				c = P.WHEAT[2] if y % 2 == 0 else P.WHEAT[1]
			ears.set_pixel(x, y, c)
	for e in [[2, 2], [5, 0], [10, 0], [14, 2]]:
		Px.put(ears, e[0], maxi(e[1], 1), P.WHEAT[3])
	_layer(im, ears)
	return im

static func _sawmill() -> Image:
	var im := Px.img(N, N)
	var blade := Px.img(N, N)
	var pts := PackedVector2Array()
	var cx := 8.0
	var cy := 7.5
	for k in 10:
		var a := TAU * k / 10.0 - 0.3
		pts.append(Vector2(cx + cos(a) * 6.6, cy + sin(a) * 6.6))
		pts.append(Vector2(cx + cos(a + 0.12) * 6.6, cy + sin(a + 0.12) * 6.6))
		pts.append(Vector2(cx + cos(a + 0.45) * 4.6, cy + sin(a + 0.45) * 4.6))
	Px.poly(blade, pts, P.METAL[2])
	_shade(blade, P.METAL, 1, 3)
	Px.ellipse(blade, cx, cy, 3.2, 3.2, P.METAL[3])
	Px.ellipse(blade, cx + 0.5, cy + 0.5, 2.6, 2.6, P.METAL[2])
	Px.ellipse(blade, cx, cy, 1.6, 1.6, P.METAL[1])
	Px.ellipse(blade, cx - 0.3, cy - 0.3, 0.9, 0.9, P.INK_SOFT)
	Px.put(blade, 6, 5, P.WHITE)
	_layer(im, blade)
	_layer(im, _board(1, 10, 14))
	return im

# --- Stage 2 resources -------------------------------------------------------------------------------

## Wheat: three loose ears on straight stems (the farm icon is a tied sheaf on soil).
static func _wheat() -> Image:
	var im := Px.img(N, N)
	for e in [[3, 3, -1], [8, 1, 0], [13, 3, 1]]:
		var st := Px.img(N, N)
		var cx: int = e[0]
		var ty: int = e[1]
		Px.line(st, cx, ty + 9, cx - e[2], 15, P.WHEAT[1])
		Px.rect(st, cx, ty, 1, 9, P.WHEAT[2])
		for j in 4:
			Px.rect(st, cx - 1, ty + 1 + j * 2, 1, 2, P.WHEAT[3])
			Px.rect(st, cx + 1, ty + 2 + j * 2, 1, 2, P.WHEAT[1])
			Px.put(st, cx, ty + 1 + j * 2, P.WHEAT[3])
		Px.put(st, cx, ty - 1, P.WHEAT[3])
		_layer(im, st)
	return im

## Flour: a tied canvas sack with a wheat ear printed on it and a little heap of flour spilled.
static func _flour() -> Image:
	var im := Px.img(N, N)
	var sack := Px.img(N, N)
	Px.ellipse(sack, 7.5, 10.0, 6.0, 5.0, P.CANVAS[2])
	Px.poly(sack, _pts([4, 7, 5.5, 3, 9.5, 3, 11, 7]), P.CANVAS[2])
	_shade(sack, P.CANVAS, 0, 3)
	Px.poly(sack, _pts([5, 1, 7.5, 3, 10, 1, 9.5, 3.5, 5.5, 3.5]), P.CANVAS[3])
	Px.rect(sack, 5, 4, 6, 1, P.ROPE[1])
	Px.rect(sack, 7, 7, 1, 6, P.WHEAT[1])
	for j in 2:
		Px.put(sack, 6, 8 + j * 2, P.WHEAT[2])
		Px.put(sack, 8, 8 + j * 2, P.WHEAT[2])
	_layer(im, sack)
	var heap := Px.img(N, N)
	Px.ellipse(heap, 13.0, 14.0, 2.5, 1.5, P.CLOTH_CREAM[3])
	Px.put(heap, 12, 13, P.WHITE)
	_layer(im, heap)
	return im

## Bread: a big scored loaf with a small roll behind it.
static func _bread() -> Image:
	var im := Px.img(N, N)
	var roll := Px.img(N, N)
	Px.ellipse(roll, 11.5, 5.5, 3.5, 3.0, P.PLANK[2])
	_shade(roll, P.PLANK, 0, 3)
	_layer(im, roll)
	var loaf := Px.img(N, N)
	Px.ellipse(loaf, 7.0, 10.0, 6.5, 4.5, P.PLANK[2])
	_shade(loaf, P.PLANK, 0, 3)
	for sx in [4, 7, 10]:
		Px.line(loaf, sx - 1, 11, sx + 1, 8, P.WHEAT[3])
	Px.rect(loaf, 2, 13, 10, 1, P.PLANK[0])
	_layer(im, loaf)
	return im

## Wool: a fluffy fleece puff (clustered curls).
static func _wool() -> Image:
	var im := Px.img(N, N)
	var f := Px.img(N, N)
	for c in [[5.0, 6.0, 3.6], [10.0, 5.5, 3.6], [8.0, 9.0, 4.4], [3.8, 10.5, 3.0], [12.2, 10.0, 3.0]]:
		Px.ellipse(f, c[0], c[1], c[2], c[2] * 0.9, P.WOOL[2])
	_shade(f, P.WOOL, 0, 3, 0.6)
	for c in [[5, 5], [10, 4], [7, 9], [3, 11], [12, 9], [9, 12]]:
		Px.rect(f, c[0], c[1], 2, 1, P.WOOL[1])
		Px.put(f, c[0], c[1] - 1, P.WOOL[3])
	_layer(im, f)
	return im

## Cloth: a teal bolt with its end unrolled down to the left.
static func _cloth() -> Image:
	var im := Px.img(N, N)
	var tail := _poly_layer([2, 9, 9, 9, 6, 15, 0.5, 15], P.CLOTH_TEAL[2])
	Px.rect(tail, 2, 9, 6, 1, P.CLOTH_TEAL[3])
	Px.line(tail, 3, 14, 6, 10, P.CLOTH_TEAL[1])
	Px.rect(tail, 1, 13, 5, 1, P.CLOTH_CREAM[2])
	_layer(im, tail)
	var roll := Px.img(N, N)
	Px.rect(roll, 2, 3, 10, 7, P.CLOTH_TEAL[2])
	Px.rect(roll, 2, 3, 10, 2, P.CLOTH_TEAL[3])
	Px.rect(roll, 2, 9, 10, 1, P.CLOTH_TEAL[1])
	Px.rect(roll, 5, 3, 1, 7, P.CLOTH_CREAM[2])
	Px.ellipse(roll, 12.0, 6.5, 2.8, 3.5, P.CLOTH_TEAL[1])
	Px.ellipse(roll, 12.0, 6.5, 1.6, 2.2, P.CLOTH_TEAL[3])
	Px.put(roll, 12, 6, P.CLOTH_TEAL[0])
	_layer(im, roll)
	return im

## Meat: a red drumstick with a pale bone.
static func _meat() -> Image:
	var im := Px.img(N, N)
	var bone := Px.img(N, N)
	Px.line(bone, 9, 9, 12, 12, P.CLOTH_CREAM[2], 2)
	Px.ellipse(bone, 13.5, 12.0, 1.6, 1.6, P.CLOTH_CREAM[3])
	Px.ellipse(bone, 12.0, 13.6, 1.6, 1.6, P.CLOTH_CREAM[2])
	Px.put(bone, 13, 11, P.WHITE)
	_layer(im, bone)
	var m := Px.img(N, N)
	Px.ellipse(m, 6.5, 6.5, 5.5, 5.0, P.CLOTH_RED[2])
	Px.poly(m, _pts([6, 10, 11, 7, 11.5, 10, 9, 11.5]), P.CLOTH_RED[2])
	_shade(m, P.CLOTH_RED, 0, 3)
	Px.put(m, 4, 4, P.WHITE)
	Px.line(m, 4, 9, 7, 6, P.CLOTH_RED[1])
	_layer(im, m)
	return im

static func _block(x: int, y: int, w: int, h: int, top: int) -> Image:
	var im := Px.img(N, N)
	Px.rect(im, x, y, w, top, P.STONE[4])
	Px.rect(im, x, y + top, w, h - top, P.STONE[2])
	Px.rect(im, x, y + top, 1, h - top, P.STONE[3])
	Px.rect(im, x + w - 2, y + top, 2, h - top, P.STONE[1])
	Px.rect(im, x + w - 2, y, 2, top, P.STONE[3])
	Px.rect(im, x + 2, y + h - 2, 3, 1, P.STONE[1])
	return im

## Cut stone: two squared blocks, pale tops (the raw stone icon is lumpy rocks).
static func _cut_stone() -> Image:
	var im := Px.img(N, N)
	_layer(im, _block(5, 1, 10, 7, 3))
	_layer(im, _block(1, 7, 11, 8, 3))
	return im

# --- Stage 2 buildings ---------------------------------------------------------------------------------

## House: plaster cottage, teal roof (the shelter's roof is red).
static func _house() -> Image:
	var im := Px.img(N, N)
	var walls := Px.img(N, N)
	Px.rect(walls, 2, 8, 12, 7, P.CANVAS[2])
	Px.rect(walls, 10, 8, 4, 7, P.CANVAS[1])
	Px.rect(walls, 2, 9, 12, 1, P.WOOD[2])
	Px.rect(walls, 2, 14, 12, 1, P.WOOD[1])
	Px.rect(walls, 7, 10, 3, 5, P.CLOTH_TEAL[1])
	Px.put(walls, 9, 12, P.BRASS[3])
	Px.rect(walls, 3, 11, 2, 2, P.FIRE[3])
	Px.rect(walls, 11, 11, 2, 2, P.FIRE[2])
	_layer(im, walls)
	var roof := _poly_layer([0.5, 9.5, 4, 2, 12, 2, 15.5, 9.5], P.CLOTH_TEAL[2])
	for y in N:
		for x in N:
			if roof.get_pixel(x, y).a > 0.5 and y % 3 == 1:
				roof.set_pixel(x, y, P.CLOTH_TEAL[1])
	Px.rect(roof, 1, 8, 14, 2, P.CLOTH_TEAL[1])
	Px.edge_light(roof, P.CLOTH_TEAL[3], Color(0, 0, 0, 0))
	_layer(im, roof)
	var ch := Px.img(N, N)
	Px.rect(ch, 10, 0, 3, 3, P.STONE[3])
	_layer(im, ch)
	return im

## Stone house: wide stone walls, red hip roof, two lit windows, chimney.
static func _stone_house() -> Image:
	var im := Px.img(N, N)
	var walls := Px.img(N, N)
	Px.rect(walls, 1, 8, 14, 7, P.STONE[2])
	for y in [10, 12]:
		Px.rect(walls, 1, y, 14, 1, P.STONE[1])
	for p in [[3, 8], [9, 8], [6, 10], [12, 10], [4, 12], [10, 12]]:
		Px.put(walls, p[0], p[1] + 1, P.STONE[1])
	Px.rect(walls, 1, 8, 1, 7, P.STONE[3])
	Px.rect(walls, 7, 10, 3, 5, P.WOOD[1])
	Px.rect(walls, 3, 10, 2, 2, P.FIRE[3])
	Px.rect(walls, 12, 10, 2, 2, P.FIRE[2])
	_layer(im, walls)
	var roof := _poly_layer([0.5, 9, 4, 2, 12, 2, 15.5, 9], P.ROOF[2])
	for y in N:
		for x in N:
			if roof.get_pixel(x, y).a > 0.5 and (x + (y / 2) * 2) % 4 == 0:
				roof.set_pixel(x, y, P.ROOF[1])
	Px.rect(roof, 1, 8, 14, 1, P.ROOF[1])
	Px.edge_light(roof, P.ROOF[4], Color(0, 0, 0, 0))
	_layer(im, roof)
	var ch := Px.img(N, N)
	Px.rect(ch, 3, 0, 3, 3, P.STONE[3])
	Px.rect(ch, 10, 0, 3, 3, P.STONE[3])
	_layer(im, ch)
	return im

## Warehouse: a big front-gabled barn with an open dark doorway and a crate inside.
static func _warehouse() -> Image:
	var im := Px.img(N, N)
	var face := _poly_layer([1, 15, 1, 7, 8, 1, 15, 7, 15, 15], P.WOOD[2])
	for x in range(3, 15, 3):
		for y in range(1, 15):
			Px.tint(face, x, y, P.WOOD[1])
	for y in range(7, 15):
		Px.tint(face, 1, y, P.WOOD[3])
	Px.rect(face, 4, 8, 8, 7, P.INK_SOFT)
	Px.rect(face, 5, 11, 4, 4, P.WOOD[3])
	Px.rect(face, 5, 11, 4, 1, P.WOOD[4])
	Px.rect(face, 7, 4, 2, 2, P.INK_SOFT)
	_layer(im, face)
	var eaves := Px.img(N, N)
	Px.line(eaves, 0, 8, 8, 0, P.PLANK[3], 1)
	Px.line(eaves, 0, 9, 8, 1, P.PLANK[2], 1)
	Px.line(eaves, 8, 0, 15, 7, P.PLANK[2], 1)
	Px.line(eaves, 9, 1, 15, 8, P.PLANK[1], 1)
	_layer(im, eaves)
	return im

## Ranch: a sheep behind a fence.
static func _ranch() -> Image:
	var im := Px.img(N, N)
	var sheep := Px.img(N, N)
	Px.ellipse(sheep, 9.0, 6.5, 5.5, 4.0, P.WOOL[2])
	Px.ellipse(sheep, 6.5, 4.5, 3.0, 2.5, P.WOOL[2])
	_shade(sheep, P.WOOL, 0, 3, 0.6)
	_layer(im, sheep)
	var head := Px.img(N, N)
	Px.ellipse(head, 3.0, 6.5, 2.5, 2.2, P.SHEEP_FACE[1])
	Px.put(head, 2, 6, P.WHITE)
	Px.put(head, 1, 5, P.SHEEP_FACE[2])
	_layer(im, head)
	var fence := Px.img(N, N)
	for x in [1, 7, 13]:
		Px.rect(fence, x, 8, 2, 7, P.PLANK[2])
		Px.put(fence, x, 8, P.PLANK[3])
	Px.rect(fence, 0, 10, 16, 2, P.PLANK[2])
	Px.rect(fence, 0, 10, 16, 1, P.PLANK[3])
	Px.rect(fence, 0, 13, 16, 1, P.PLANK[1])
	_layer(im, fence)
	return im

## Mill: whitewashed tower, dark cap, four lattice sails in an X.
static func _mill() -> Image:
	var im := Px.img(N, N)
	var tw := _poly_layer([5.5, 7, 10.5, 7, 12, 15, 4, 15], P.CANVAS[2])
	_shade(tw, P.CANVAS, 1, 3)
	Px.rect(tw, 7, 11, 2, 4, P.WOOD[1])
	_layer(im, tw)
	var cap := Px.img(N, N)
	Px.ellipse(cap, 8.0, 7.0, 3.5, 2.5, P.WOOD[2])
	Px.rect(cap, 4, 7, 8, 1, P.WOOD[1])
	_layer(im, cap)
	var sails := Px.img(N, N)
	Px.line(sails, 1, 0, 14, 12, P.WOOD[2], 1)
	Px.line(sails, 14, 0, 2, 12, P.WOOD[2], 1)
	for s in [[1, 1, 1], [12, 1, -1]]:
		for i in 4:
			Px.rect(sails, s[0] + s[2] * i, s[1] + i, 2, 1, P.CANVAS[3])
	for s in [[11, 9, 1], [3, 9, -1]]:
		for i in 3:
			Px.rect(sails, s[0] + s[2] * i, s[1] + i, 2, 1, P.CANVAS[3])
	Px.rect(sails, 7, 4, 2, 2, P.BRASS[3])
	_layer(im, sails)
	return im

## Bakery: brick dome oven with a glowing mouth and a loaf in front.
static func _bakery() -> Image:
	var im := Px.img(N, N)
	var ov := Px.img(N, N)
	Px.ellipse(ov, 7.5, 9.0, 6.5, 6.5, P.ROOF[2])
	Px.rect(ov, 1, 9, 13, 5, P.ROOF[2])
	_shade(ov, P.ROOF, 1, 4)
	Px.rect(ov, 1, 13, 13, 2, P.STONE[2])
	Px.rect(ov, 1, 13, 13, 1, P.STONE[3])
	Px.ellipse(ov, 7.5, 10.0, 3.0, 2.5, P.INK)
	Px.rect(ov, 5, 10, 6, 3, P.INK)
	Px.rect(ov, 6, 11, 4, 2, P.FIRE[2])
	Px.put(ov, 7, 11, P.FIRE[4])
	Px.rect(ov, 6, 1, 3, 2, P.ROOF[1])
	_layer(im, ov)
	var loaf := Px.img(N, N)
	Px.ellipse(loaf, 12.0, 13.0, 3.5, 2.5, P.PLANK[2])
	_shade(loaf, P.PLANK, 0, 3)
	Px.put(loaf, 11, 12, P.WHEAT[3])
	Px.put(loaf, 13, 12, P.WHEAT[3])
	_layer(im, loaf)
	return im

## Weaver: a wooden spool wound with red thread, loose end trailing.
static func _weaver() -> Image:
	var im := Px.img(N, N)
	var th := Px.img(N, N)
	Px.rect(th, 4, 4, 8, 8, P.CLOTH_RED[2])
	Px.rect(th, 4, 4, 2, 8, P.CLOTH_RED[3])
	Px.rect(th, 10, 4, 2, 8, P.CLOTH_RED[1])
	for y in [5, 7, 9]:
		Px.rect(th, 6, y, 4, 1, P.CLOTH_RED[1])
	Px.line(th, 12, 9, 14, 13, P.CLOTH_RED[2])
	Px.put(th, 15, 14, P.CLOTH_RED[2])
	_layer(im, th)
	for fy in [2.5, 12.5]:
		var fl := Px.img(N, N)
		Px.ellipse(fl, 8.0, fy, 6.0, 1.8, P.WOOD[2])
		Px.rect(fl, 3, int(fy) - 1, 6, 1, P.WOOD[3])
		Px.rect(fl, 9, int(fy) + 1, 4, 1, P.WOOD[1])
		_layer(im, fl)
	return im

## Mason: a squared block with a mallet and chisel on it.
static func _mason() -> Image:
	var im := Px.img(N, N)
	_layer(im, _block(1, 8, 14, 7, 3))
	var ch := Px.img(N, N)
	Px.line(ch, 11, 2, 9, 8, P.METAL[3], 1)
	Px.line(ch, 12, 2, 10, 8, P.METAL[1], 1)
	Px.rect(ch, 11, 0, 2, 2, P.WOOD[2])
	_layer(im, ch)
	var mal := Px.img(N, N)
	Px.line(mal, 4, 7, 7, 4, P.WOOD[2], 1)
	_layer(im, mal)
	var head := Px.img(N, N)
	Px.rect(head, 1, 1, 6, 4, P.WOOD[3])
	Px.rect(head, 1, 1, 6, 1, P.WOOD[4])
	Px.rect(head, 1, 4, 6, 1, P.WOOD[1])
	Px.rect(head, 6, 1, 1, 4, P.WOOD[1])
	_layer(im, head)
	return im

## A plank pier on posts in the water, a crate and a mooring post on its deck.
static func _dock() -> Image:
	var im := Px.img(N, N)
	Px.rect(im, 1, 10, 14, 4, P.WATER[2])
	Px.rect(im, 2, 14, 12, 1, P.WATER[1])
	Px.rect(im, 1, 10, 14, 1, P.WATER[3])
	Px.rect(im, 5, 12, 3, 1, P.WATER[4])
	Px.rect(im, 10, 13, 3, 1, P.WATER[4])
	for x: int in [2, 7, 12]:              # posts, foam round their feet
		Px.rect(im, x, 9, 2, 4, P.WOOD[1])
		Px.rect(im, x, 9, 1, 4, P.WOOD[2])
		Px.rect(im, maxi(x - 1, 1), 13, 3, 1, P.FOAM)
	Px.rect(im, 1, 6, 14, 1, P.PLANK[3])   # deck
	Px.rect(im, 1, 7, 14, 2, P.PLANK[2])
	Px.rect(im, 1, 9, 14, 1, P.PLANK[0])
	for x: int in [4, 8, 11]:
		Px.rect(im, x, 7, 1, 2, P.PLANK[1])
	Px.rect(im, 8, 1, 5, 5, P.WOOD[1])     # crate
	Px.rect(im, 9, 2, 3, 3, P.WOOD[3])
	Px.rect(im, 9, 2, 3, 1, P.WOOD[4])
	Px.rect(im, 8, 1, 5, 1, P.WOOD[2])
	Px.line(im, 9, 4, 11, 2, P.WOOD[2])
	Px.rect(im, 3, 3, 2, 3, P.WOOD[1])     # mooring post
	Px.rect(im, 3, 3, 1, 3, P.WOOD[2])
	Px.rect(im, 2, 2, 4, 1, P.BRASS[2])
	return im

## A sailing ship beside a stone quay.
static func _harbour() -> Image:
	var im := Px.img(N, N)
	Px.rect(im, 1, 11, 14, 3, P.WATER[2])
	Px.rect(im, 2, 14, 12, 1, P.WATER[1])
	Px.rect(im, 1, 11, 14, 1, P.WATER[3])
	Px.rect(im, 1, 8, 11, 1, P.WOOD[3])    # hull
	Px.rect(im, 2, 9, 9, 1, P.WOOD[2])
	Px.rect(im, 3, 10, 7, 2, P.WOOD[1])
	Px.rect(im, 2, 12, 9, 1, P.FOAM)
	Px.rect(im, 6, 1, 1, 7, P.WOOD[1])     # mast, sails
	for i in 5:
		Px.rect(im, 7, 2 + i, mini(2 + i, 5), 1, P.CANVAS[3])
	Px.rect(im, 8, 6, 4, 1, P.CANVAS[2])
	for i in 4:
		Px.rect(im, 5 - i, 3 + i, 1 + i, 1, P.CLOTH_RED[2])
	Px.rect(im, 12, 8, 3, 1, P.STONE[4])   # quay
	Px.rect(im, 12, 9, 3, 5, P.STONE[3])
	Px.rect(im, 12, 11, 3, 1, P.STONE[2])
	Px.rect(im, 12, 13, 3, 1, P.STONE[2])
	return im
