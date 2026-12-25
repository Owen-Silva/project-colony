extends RefCounted
## A ship's WaterRoute.validate, leg by leg, with the answers kept: a leg's answer hangs on the tiles on it and right beside it, so
## it holds until a tile of the map chunks there is edited (World.edit_ver). One tile turned to land or back makes only
## the legs near it be read again, not every route of the fleet. The code is always its own; last_* are not set.

const Defs = preload("res://sim/defs.gd")
const WaterRoute = preload("res://sim/transport/water_route.gd")
const CS := Defs.CHUNK_SIZE
const KEEP := 16384                  # legs kept, then it starts afresh
const NEAR := 3                      # tiles round a leg that count as beside it (the raster strays 1, the 2x2 square 1)
var wid := 0                         # the world the legs are in, and its load_ver
var lv := -1
var legs := {}                       # Vector4i leg -> [code, chunk keys, their edit_ver sum, water_ver it was last found good at]

func ask(world, pts: Array, max_len: int) -> int:
	var n := pts.size()
	if n < 2 or n > WaterRoute.MAX_PTS:
		return WaterRoute.R_TAMPERED
	for i: int in n:
		var p = pts[i]
		if typeof(p) != TYPE_VECTOR2I or p.x < 0 or p.x >= Defs.WORLD_W or p.y < 0 or p.y >= Defs.WORLD_H \
				or (i > 0 and p == pts[i - 1]):
			return WaterRoute.R_TAMPERED
	if WaterRoute.length_of(world, pts) > max_len:
		return WaterRoute.R_FAR
	if wid != world.get_instance_id() or lv != int(world.load_ver) or legs.size() >= KEEP:
		wid = world.get_instance_id()
		lv = int(world.load_ver)
		legs.clear()
	var out := WaterRoute.R_NONE
	for i: int in range(1, n):
		var c := _leg(world, pts[i - 1], pts[i])
		if c == WaterRoute.R_BLOCKED:           # validate looks for land on the whole route before any draught
			return c
		if c != WaterRoute.R_NONE:
			out = c
	return out

func _leg(world, a: Vector2i, b: Vector2i) -> int:
	var key := Vector4i(a.x, a.y, b.x, b.y)
	var wv := int(world.water_ver)
	var e = legs.get(key)
	if e == null:
		e = [WaterRoute.R_NONE, _chunks(a, b), -1, -1]
		legs[key] = e
	elif e[3] == wv:
		return e[0]
	var sum := 0
	for ck: int in e[1]:
		sum += int(world.edit_ver.get(ck, 0))
	if e[2] != sum:                      # each count only grows: the same sum = no edit there
		e[0] = WaterRoute.validate(world, [a, b], true, 1 << 30)
		e[2] = sum
	e[3] = wv
	return e[0]

## Every chunk with a tile on the leg or NEAR it, the leg taken in pieces of one chunk's length.
static func _chunks(a: Vector2i, b: Vector2i) -> PackedInt32Array:
	var dx := Defs.wrap_dx(b.x, a.x)
	var dy := b.y - a.y
	var n := maxi(maxi(absi(dx), absi(dy)), 1)
	var got := {}
	var t := 0
	while t < n:
		var u := mini(t + CS, n)
		var x0 := a.x + Defs.WORLD_W + dx * t / n   # never below 0: a leg over the seam goes left of tile 0
		var x1 := a.x + Defs.WORLD_W + dx * u / n
		var y0 := a.y + dy * t / n
		var y1 := a.y + dy * u / n
		for cy: int in range(maxi(mini(y0, y1) - NEAR, 0) / CS, mini(maxi(y0, y1) + NEAR, Defs.WORLD_H - 1) / CS + 1):
			for cx: int in range((mini(x0, x1) - NEAR) / CS, (maxi(x0, x1) + NEAR) / CS + 1):
				got[cy * Defs.WORLD_WIDTH_CHUNKS + posmod(cx, Defs.WORLD_WIDTH_CHUNKS)] = true
		t = u
	return PackedInt32Array(got.keys())
