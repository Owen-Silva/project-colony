extends RefCounted
## Lane tradeperf (the trade.step stutter): a caravan's approach search (sim/trade.gd `_approach`) for a storage it can't
## reach inside the search area ran its whole PATH_EXPAND budget (~16 ms on the cloud runner, every caravan on seed 11)
## because the component check that ends such a search early answered "don't know" (the far side of the area had no
## terrain or labels yet). Fix: in the WARM_LEAD ticks before the approach, `Trade._warm` readies one chunk of the area
## every WARM_GAP ticks (Pathfind.warm_area), and the search asks the check first. Time only: same game.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Trade = preload("res://sim/trade.gd")
const Pathfind = preload("res://sim/pathfind.gd")
const LC = preload("res://sim/civs/life_constants.gd")
const R = Defs.Res
const SEED := 4242

static func _game(seed: int = SEED):
	var s = Sim.new()
	s.new_game(seed)
	return s

static func _near(s) -> int:
	var best := -1
	var bd := 1 << 30
	for cid in s.civs.civ_ids():
		var d: int = s.trade.dist_of(cid)
		if d >= 0 and d < bd and s.civs.life.civ[cid].alive:
			bd = d
			best = cid
	return best

static func _prime(s, cid: int) -> void:
	var c = s.civs.life.civ[cid]
	c.food = maxi(int(c.need), 1000) * 20
	c.goods = 0
	c.wealth = 1000000
	s.colony.stock[R.LOGS] = 150
	s.colony.stock[R.FOOD] = 20
	s.colony.stock[R.STONE] = 10

## A caravan of the nearest civ on its "out" leg (the trade system alone, event to event).
static func _dispatched(s) -> Dictionary:
	var tr = s.trade
	var cid := _near(s)
	tr.meet(s, cid, "explored")
	_prime(s, cid)
	tr.far_ticks = 3
	var guard := 0
	while tr.caravans.is_empty() and guard < 400000:
		s.tick = tr.next_due
		tr.step(s)
		guard += 1
	return tr.caravans[0] if not tr.caravans.is_empty() else {}

## Water all round the storage the caravan will aim for, 2 tiles out from its ring: open goals nobody can reach.
static func _wall_off(s, cv: Dictionary) -> int:
	var entry := Vector2i(int(cv.entry[0]), int(cv.entry[1]))
	var goals: Dictionary = Trade._target(s, entry)[2]
	var x0 := 1 << 30
	var x1 := -(1 << 30)
	var y0 := 1 << 30
	var y1 := -(1 << 30)
	var hx := int(s.colony.home.x)
	for k: int in goals:
		var g := Defs.key_tile(k)
		var gx := hx + Defs.wrap_dx(g.x, hx)
		x0 = mini(x0, gx)
		x1 = maxi(x1, gx)
		y0 = mini(y0, g.y)
		y1 = maxi(y1, g.y)
	var n := 0
	for y in range(y0 - 2, y1 + 3):
		for x in range(x0 - 2, x1 + 3):
			if y == y0 - 2 or y == y1 + 2 or x == x0 - 2 or x == x1 + 2:
				s.world.set_tile(posmod(x, Defs.WORLD_W), y, Defs.Terrain.WATER)
				n += 1
	return n

## Step the trade system until the caravan's approach ran; its ap_log entry.
static func _to_approach(s) -> Dictionary:
	var tr = s.trade
	var guard := 0
	var n0: int = tr.ap_log.size()
	while tr.ap_log.size() == n0 and guard < 400000:
		s.tick = tr.next_due
		tr.step(s)
		guard += 1
	return tr.ap_log.back() if tr.ap_log.size() > n0 else {}

func test_tradeperf_unreachable_store_proved_fast(t) -> void:
	var out := {}
	for warm in [true, false]:
		Trade.warm_on = warm
		var s = _game()
		var cv := _dispatched(s)
		if cv.is_empty():
			t.check(false, "a caravan left")
			Trade.warm_on = true
			return
		var walled := _wall_off(s, cv)
		var w0 := Trade.warm_work
		var e := _to_approach(s)
		out[warm] = [e, Trade.warm_work - w0, JSON.stringify(s.trade.canonical())]
		t.check(walled > 0 and not e.is_empty(), "the approach ran (warm %s, %d water tiles)" % [warm, walled])
	Trade.warm_on = true
	var on: Dictionary = out[true][0]
	var off: Dictionary = out[false][0]
	print("TRADEPERF unreachable: warm exp=%s us=%s readied=%d | cold exp=%s us=%s" % [on.get("exp"), on.get("us"),
		int(out[true][1]), off.get("exp"), off.get("us")])
	t.check(int(on.get("len", 0)) == -1 and int(off.get("len", 0)) == -1, "no path either way (the storage is walled off)")
	t.check(int(out[true][1]) > 0, "chunks were readied ahead of the approach (%d)" % int(out[true][1]))
	t.check(int(on.get("exp", 1 << 30)) <= Pathfind.ORACLE_AT and int(on.get("proved", 0)) == 1,
		"warm: the component check ends the search (%s nodes expanded, proved %s)" % [on.get("exp"), on.get("proved")])
	t.check(int(off.get("exp", 0)) > Pathfind.ORACLE_AT,
		"cold (the old behaviour): the search expands past the first check (%s nodes): the scenario is a real one" % off.get("exp"))
	t.check(out[true][2] == out[false][2], "same trade state warm or cold (time only)")

func test_tradeperf_same_game_warm_or_cold(t) -> void:
	var hashes := []
	var deals := []
	for warm in [true, false]:
		Trade.warm_on = warm
		var s = _game(77)
		var cid := _near(s)
		s.trade.meet(s, cid, "explored")
		s.trade.far_ticks = 2
		_prime(s, cid)
		s.trade._check_at[cid] = s.tick + 5
		s.trade._update_due()
		for i in 3000:
			s.step()
		hashes.append(s.state_hash())
		deals.append(s.trade.deals.size())
	Trade.warm_on = true
	t.check(int(deals[0]) >= 1, "a deal happened in the full sim (%d)" % int(deals[0]))
	t.check(hashes[0] == hashes[1], "same state hash with and without readying ahead (%d / %d)" % [hashes[0], hashes[1]])

func test_tradeperf_save_load_mid_warm(t) -> void:
	var s = _game()
	var tr = s.trade
	var cv := _dispatched(s)
	t.check(not cv.is_empty(), "a caravan left")
	if cv.is_empty():
		return
	# Into the warm window, then save: the readied chunks are a cache (not saved); the loaded game is the same game.
	var guard := 0
	while int(cv.t1) - s.tick > Trade.WARM_LEAD / 2 and guard < 400000:
		s.tick = tr.next_due
		tr.step(s)
		guard += 1
	t.check(String(cv.leg) == "out" and int(cv.t1) - s.tick <= Trade.WARM_LEAD, "mid warm window (%d ticks to go)" % (int(cv.t1) - s.tick))
	var d = JSON.parse_string(JSON.stringify(s.to_dict()))
	var s2 = Sim.new()
	s2.from_dict(d)
	s2.trade.far_ticks = tr.far_ticks
	t.check(JSON.stringify(s2.trade.canonical()) == JSON.stringify(tr.canonical()), "same trade state after the JSON round trip")
	var until: int = s.tick + 2 * LC.DAY_TICKS
	for x in [s, s2]:
		var g := 0
		while g < 100000 and x.trade.next_due <= until:
			x.tick = maxi(x.tick, x.trade.next_due)
			x.trade.step(x)
			g += 1
	t.check(tr.deals.size() >= 1 and JSON.stringify(s2.trade.canonical()) == JSON.stringify(tr.canonical()),
		"after the approach, the swap and the walk home: identical (%d deals)" % tr.deals.size())
