extends RefCounted
## Lane tick-730: the hourly look at a quarry (Colony._tick_rock) floods the ground round it only when a short straight walk
## to the nearest rock doesn't settle the question. Counted in floods (Pathfind.reach_calls), not in time.

const Defs = preload("res://sim/defs.gd")
const Pathfind = preload("res://sim/pathfind.gd")
const F4 = preload("res://tests/test_simfix4.gd")
const T := Defs.Terrain
const R := 13                        # the quarry's range and one tile more

## A finished quarry on open grass; `rock` = tiles of rock, from the quarry's centre.
static func _town(t, rock: Array) -> Dictionary:
	var s = F4.new()._sim()
	var c = s.colony
	var q := Vector2i(c.home.x + 9, c.home.y - 1)
	_grass(s, q + Vector2i(1, 1))
	for p: Vector2i in rock:
		_put(s, q + Vector2i(1, 1) + p, T.ROCK)
	var id: int = c.place("quarry", q.x, q.y)
	t.check(id > 0, "the quarry stands: '%s'" % c.placement_error("quarry", q.x, q.y))
	c.debug_complete(id)
	return {"s": s, "c": c, "b": c.building(id), "m": q + Vector2i(1, 1)}

static func _put(s, p: Vector2i, k: int) -> void:
	if not s.world.blocked.has(Defs.tkey(p.x, p.y)):
		s.world.set_tile(posmod(p.x, Defs.WORLD_W), p.y, k)

static func _grass(s, m: Vector2i) -> void:
	for y in range(m.y - R, m.y + R + 1):
		for x in range(m.x - R, m.x + R + 1):
			_put(s, Vector2i(x, y), T.GRASS)

## As if nobody had asked about this ground yet.
static func _forget(c) -> void:
	c._reach_memo.clear()
	c._reach_area_memo.clear()

## An hour of looks; the floods they cost.
static func _hour(c) -> int:
	var n0 := Pathfind.reach_calls
	var now: int = c.tick
	for i in 25:
		c._tick_rock()
		c.tick += 30
	c.tick = now
	return Pathfind.reach_calls - n0

static func _block(x0: int, y0: int, n: int) -> Array:
	var out: Array = []
	for y in n:
		for x in n:
			out.append(Vector2i(x0 + x, y0 + y))
	return out

func test_look_at_a_quarry_with_rock_in_plain_sight_floods_nothing(t) -> void:
	for at: Vector2i in [Vector2i(5, 2), Vector2i(-9, -8), Vector2i(1, 5), Vector2i(-3, -3)]:
		var d := _town(t, _block(at.x, at.y, 4))
		_forget(d.c)
		var n := _hour(d.c)
		t.check(n == 0, "rock at %s: %d floods in the first hour" % [at, n])
		t.check(not d.b.has("dry"), "and it is not marked")

## Rock shut in by water isn't counted: the short walk must not say otherwise, and the look marks the quarry as before.
func test_look_still_marks_a_quarry_whose_rock_is_shut_in(t) -> void:
	var d := _town(t, _block(5, 2, 4))
	for y in range(0, 8):
		for x in range(3, 11):
			if y < 2 or y > 5 or x < 5 or x > 8:
				_put(d.s, d.m + Vector2i(x, y), T.WATER)
	_forget(d.c)
	t.check(d.c._gather_tiles_at(d.b) == 0, "nothing in reach")
	_forget(d.c)
	_hour(d.c)
	t.check(int(d.b.get("dry", 0)) == 2, "marked: dry=%s" % d.b.get("dry", 0))

## On random ground: whenever the short walk says "there is some", the count over the flood says so too.
func test_short_walk_never_contradicts_the_count(t) -> void:
	var d := _town(t, _block(5, 2, 4))
	var c = d.c
	if not c.has_method("_gather_near"):
		t.check(false, "Colony._gather_near is there")
		return
	var rng := RandomNumberGenerator.new()
	rng.seed = 730
	var yes := 0
	var none := 0
	var bad := 0
	for i in 240:
		var wet := rng.randf_range(0.0, 0.9)
		var hard := rng.randf_range(0.002, 0.08)
		for y in range(-R, R + 1):
			for x in range(-R, R + 1):
				var v := rng.randf()
				_put(d.s, d.m + Vector2i(x, y), T.ROCK if v < hard else (T.WATER if v < hard + wet else T.GRASS))
		_forget(c)
		var near: bool = c._gather_near(d.b)
		var n: int = c._gather_tiles_at(d.b)
		yes += int(near)
		none += int(n == 0)
		bad += int(near and n == 0)
	t.check(bad == 0, "%d of 240 grounds: 'some' where the count is 0" % bad)
	t.check(yes >= 60, "it settles many of them (%d of 240)" % yes)
	t.check(none >= 15, "and some have none (%d of 240)" % none)
