extends RefCounted
## simfix4 (lane colony-simfix4-bread): Chill seed 2 never got bread in 50 game min. Seed 2's landing has no rock
## within 50 tiles, only scattered boulders. The scripted balance player (tests/test_balance.gd) put each quarry by
## the nearest boulder: the first had 10 boulders in range and ran dry at 4.3 min, its replacement had 5 and ran dry
## at 23 min, and then `_spot` found no place near the next boulder, so the player gave up for good: stone stayed
## at 0 and the bakery (20 stone + 6 cut stone) never went up. A sensible player rebuilds a dry gatherer where it
## has plenty in range (Player._gather_spot). The sim was right all along: it posts "has run out" and leaves
## hundreds of quarry spots inside the colony radius.

const Defs = preload("res://sim/defs.gd")
const Bal = preload("res://tests/test_balance.gd")
const T = Defs.Terrain

## Stone the rest of the PLAN needs once the first quarry stands is ~130 (mill 20, mason 30, bakery 20 + 6 cut
## stone = 12, sawmill 30, campfires, research hut): 40 rock/boulder tiles = 80-120 stone.
const WANT_TILES := 40

func test_simfix4b_dry_quarry_rebuilt_where_rock_lasts(t) -> void:
	var p = Bal.Player.new(2, Defs.Difficulty.CHILL)
	var s = p.s
	var c = s.colony
	var qi := -1
	for i in Bal.PLAN.size():
		if Bal.PLAN[i][0] == "quarry":
			qi = i
			break
	# The first quarry where the player puts it (by the nearest boulder), finished, then run dry.
	var near: Vector2i = p._nearest_terrain(T.BOULDER, c.home, 60)
	var q0: Vector2i = p._spot("quarry", near)
	var id: int = c.place("quarry", q0.x, q0.y)
	t.check(id > 0, "seed 2: first quarry placed at %s" % q0)
	if id <= 0:
		return
	c.debug_complete(id)
	c.building(id)["dry"] = 1
	p.ids[qi] = id
	p._think()
	t.check(p.pend.has(qi), "seed 2: the dry quarry was not rebuilt anywhere (the player gave up)")
	if not p.pend.has(qi):
		return
	var w: Array = p.pend[qi]
	var n: int = c.gather_tiles("quarry", w[1], w[2])
	t.check(n >= WANT_TILES, "seed 2: the quarry was rebuilt at (%d,%d) with %d rock in range, want >= %d" % [w[1], w[2], n, WANT_TILES])
	t.check(s.placement_error("quarry", w[1], w[2]) == "", "seed 2: rebuilt quarry spot not placeable: %s" % s.placement_error("quarry", w[1], w[2]))
