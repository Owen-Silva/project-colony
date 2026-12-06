extends RefCounted
## Lane perf5-co (12-05: worst sim tick under 4 ms, same results). Colony's reachability memo now keeps answers across
## building changes that provably can't move them (`Colony._still`) instead of clearing on every change, and the
## gatherer counts read chunk rows. These tests hold the memo to "exact": with `Colony.reach_verify` on, every answer
## it keeps across a change is recomputed from scratch and compared (reach_stats[3] counts differences).

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Colony = preload("res://sim/colony.gd")
const Commands = preload("res://sim/commands.gd")
const T = Defs.Terrain

const SEED := 424242
const KINDS := ["woodcutter", "quarry", "forager", "campfire", "house", "stone_house"]

func _sim():
	var s = Sim.new()
	s.new_game(SEED)
	s.enqueue(Commands.set_difficulty(0, Defs.Difficulty.CHILL))
	s.step()
	return s

## Asks every probe site the memo answers for (placement checks fill _enclosed / _cut_off / _gather_reach).
func _ask(c, sites: Array) -> void:
	for p: Vector2i in sites:
		for kind in KINDS:
			c.placement_error(kind, p.x, p.y)
		c.gather_tiles("woodcutter", p.x, p.y)
		c.gather_tiles("quarry", p.x, p.y)

## A top-left where a w x h footprint and its ring are open ground, scanning outward from `near`, else (-1, -1).
func _open_spot(c, near: Vector2i, w: int, h: int, skip: int) -> Vector2i:
	for off: Vector2i in Colony._rings(20):
		if maxi(absi(off.x), absi(off.y)) < skip:
			continue
		var x := near.x + off.x
		var y := near.y + off.y
		var ok := true
		for oy in range(-1, h + 1):
			for ox in range(-1, w + 1):
				if not c.world.passable(x + ox, y + oy):
					ok = false
		if ok:
			return Vector2i(posmod(x, Defs.WORLD_W), y)
	return Vector2i(-1, -1)

func test_perf5_memo_kept_answers_match_fresh(t) -> void:
	var s = _sim()
	var c = s.colony
	Colony.reach_verify = true
	var st0: PackedInt64Array = Colony.reach_stats.duplicate()
	var h: Vector2i = c.home
	var sites: Array = []
	for dy in range(-24, 25, 4):
		for dx in range(-24, 25, 4):
			sites.append(Vector2i(posmod(h.x + dx, Defs.WORLD_W), h.y + dy))
	_ask(c, sites)
	var ids: Array = []
	# 3x3 and 2x2 sites going down near the probes (placed directly: tech locks don't matter here), each followed by
	# every probe again; then some come down again (removal), each followed by the probes.
	var plan := [["stone_house", Vector2i(-10, -6)], ["house", Vector2i(8, 4)], ["stone_house", Vector2i(-2, 9)],
		["warehouse", Vector2i(14, -12)], ["house", Vector2i(-16, 14)], ["stone_house", Vector2i(3, -3)]]
	for e in plan:
		var sz: Vector2i = Defs.bdef(e[0]).size
		var p := _open_spot(c, h + e[1], sz.x, sz.y, 0)
		t.check(p.x >= 0, "an open spot for %s near %s" % [e[0], e[1]])
		if p.x < 0:
			continue
		ids.append(c.place_checked(e[0], p.x, p.y))
		_ask(c, sites)
	for i in range(0, ids.size(), 2):
		t.check(c.cancel(ids[i]), "cancelled site %d" % ids[i])
		_ask(c, sites)
	var kept: int = Colony.reach_stats[0] - st0[0]
	var redone: int = Colony.reach_stats[1] - st0[1]
	var bad: int = Colony.reach_stats[3] - st0[3]
	var patched: int = Colony.reach_stats[4] - st0[4]
	Colony.reach_verify = false
	t.check(bad == 0, "%d kept memo answers differed from fresh ones" % bad)
	t.check(kept > 100, "answers kept across building changes: %d (recomputed %d)" % [kept, redone])
	t.check(redone > 0, "some answers were recomputed after a change beside them")
	t.check(patched > 0, "a 3x3 footprint inside a gatherer's range patched its kept reach (%d)" % patched)

## The chunk-row count equals the ring loop it replaced, reachable-only or not, for every gatherer kind.
func test_perf5_gather_count_matches_ring_loop(t) -> void:
	var s = _sim()
	var c = s.colony
	var h: Vector2i = c.home
	var regrow := {T.STUMP: T.FOREST, T.BUSH_PICKED: T.BUSH}
	var n := 0
	for dy in range(-30, 31, 6):
		for dx in range(-30, 31, 6):
			var x := posmod(h.x + dx, Defs.WORLD_W)
			var y := h.y + dy
			for kind in ["woodcutter", "quarry", "forager"]:
				var d: Dictionary = Defs.bdef(kind)
				var types: Array = d.gather
				var r := int(d.radius)
				var w2 := 2 * r + 1
				var cc := Vector2i(posmod(x + d.size.x / 2, Defs.WORLD_W), y + d.size.y / 2)
				var reach: PackedByteArray = c._gather_reach(kind, x, y)
				var all := 0
				var ok := 0
				for off: Vector2i in Colony._rings(r):
					var tt: int = c.world.tile(cc.x + off.x, cc.y + off.y)
					if types.has(tt) or types.has(regrow.get(tt, -1)):
						all += 1
						if reach[(off.y + r) * w2 + off.x + r] == 1:
							ok += 1
				t.check(c.gather_count(kind, x, y, false) == all, "%s at %d,%d: all %d" % [kind, x, y, all])
				t.check(c.gather_count(kind, x, y, true) == ok, "%s at %d,%d: reachable %d" % [kind, x, y, ok])
				n += int(all > 0)
	t.check(n > 10, "probes with goods in range: %d" % n)
