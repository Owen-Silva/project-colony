extends RefCounted
## Lane trade (sim/trade.gd): contact, caravans, automatic barter, reserves and toggles, coin from stage 4
## (through a stub of the econ adapter), save/load mid-caravan, determinism, cost with many met civs.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Trade = preload("res://sim/trade.gd")
const LC = preload("res://sim/civs/life_constants.gd")
const R = Defs.Res

const SEED := 4242

## Econ adapter stub: ready, a cash balance, par exchange, records settlements.
class EconStub extends RefCounted:
	var ready := true
	var cash := 50000             # our mills
	var settled: Array = []
	var fx = FxStub.new()
	func trade_ready() -> bool:
		return ready
	func trade_cash() -> int:
		return cash
	func trade_settle(key: String, imp: int, exp: int, memo: String) -> void:
		settled.append([key, imp, exp, memo])
		cash += exp - imp

class FxStub extends RefCounted:
	func convert(mills: int, _key: String) -> int:
		return mills

static func _game(seed: int = SEED):
	var s = Sim.new()
	s.new_game(seed)
	return s

## The civ nearest your crate (alive), and its macro state.
static func _near(s) -> int:
	var best := -1
	var bd := 1 << 30
	for cid in s.civs.civ_ids():
		var d: int = s.trade.dist_of(cid)
		if d >= 0 and d < bd and s.civs.life.civ[cid].alive:
			bd = d
			best = cid
	return best

static func _far(s) -> int:
	var best := -1
	var bd := -1
	for cid in s.civs.civ_ids():
		var d: int = s.trade.dist_of(cid)
		if d > bd:
			bd = d
			best = cid
	return best

## The civ holds plenty of food and little goods (it sells food, takes goods); you hold spare logs, lack food.
static func _prime(s, cid: int) -> void:
	var c = s.civs.life.civ[cid]
	c.food = maxi(int(c.need), 1000) * 20
	c.goods = 0
	c.wealth = 1000000
	s.colony.stock[R.LOGS] = 150
	s.colony.stock[R.FOOD] = 20
	s.colony.stock[R.STONE] = 10

## Run the trade system alone from event to event (civs' days do not run) until `until` (tick).
static func _run_trade(s, until: int) -> void:
	var guard := 0
	while guard < 100000:
		guard += 1
		var due: int = s.trade.next_due
		if due > until:
			break
		s.tick = maxi(s.tick, due)
		s.trade.step(s)
	s.tick = maxi(s.tick, until)

static func _value(m: Dictionary, prices: Dictionary) -> int:
	var v := 0
	for r in m:
		v += int(m[r]) * int(prices[r])
	return v

## A civ out of finding range but within caravan range (nearest such).
static func _mid(s) -> int:
	var best := -1
	var bd := 1 << 30
	for cid in s.civs.civ_ids():
		var d: int = s.trade.dist_of(cid)
		if d > Trade.FIND_RANGE and d <= Trade.CARAVAN_RANGE and d < bd:
			bd = d
			best = cid
	return best

# --- Contact ------------------------------------------------------------------------------------

func test_trade_contact_by_exploration(t) -> void:
	var s = _game()
	var cid := _far(s)                                    # far: no scouts, only your explorers
	var sid: int = s.civs.civs[cid].settlements[0]
	var st: Dictionary = s.civs.sets[sid]
	_run_trade(s, s.tick + 120)
	t.check(not s.trade.is_met(cid), "not met before anyone explored its land")
	s.events.clear()
	s.explore.reveal_disc(s.world, int(st.x) + int(st.r) + 6, int(st.y), 10)   # just reaching the site's edge
	s.explore.version += 1
	_run_trade(s, s.tick + Trade.CONTACT_TICKS)
	t.check(s.trade.is_met(cid), "met once explored land reaches its settlement")
	t.check(String(s.trade.met.get(cid, [0, ""])[1]) == "explored", "met by exploring: %s" % [s.trade.met.get(cid)])
	var toast := false
	for e in s.events:
		toast = toast or String(e).begins_with("You met")
	t.check(toast, "a toast: %s" % [s.events])
	t.check(not s.trade.news.is_empty() and String(s.trade.news[-1].text).begins_with("Met "), "a news line")
	t.check(s.trade.has_state(), "trade now has state (hashed + saved)")

func test_trade_contact_by_migrants_and_caravan(t) -> void:
	var s = _game()
	var ids: Array = s.civs.civ_ids()
	var a: int = ids[0]
	s.civs.life.groups.append({"from": a, "to": -1, "adults": 3, "children": 0, "elders": 0, "reason": "famine",
		"arrive": s.tick + 30, "home": false, "x": 0, "y": 0, "tried": [], "gid": 999})
	_run_trade(s, s.tick + Trade.CONTACT_TICKS)
	t.check(s.trade.is_met(a) and String(s.trade.met[a][1]) == "migrants", "met when its migrants reach you: %s" % [s.trade.met.get(a)])
	# a scouting caravan of an unmet civ in reach: met when it reaches your storage, then it trades
	var s2 = _game()
	var b := _near(s2)
	t.check(s2.trade.dist_of(b) <= Trade.FIND_RANGE, "seed %d has a civ within FIND_RANGE (%d tiles)" % [SEED, s2.trade.dist_of(b)])
	_prime(s2, b)
	s2.trade.far_ticks = 1
	_run_trade(s2, Trade.FIND_AFTER_TICKS - 1)
	t.check(s2.trade.caravans.is_empty() and not s2.trade.is_met(b), "no scouts on day 1")
	_run_trade(s2, Trade.FIND_AFTER_TICKS + LC.DAY_TICKS)
	t.check(s2.trade.caravans.size() + s2.trade.deals.size() > 0, "day 2: its traders set out (found you)")
	_run_trade(s2, s2.tick + LC.DAY_TICKS)
	t.check(s2.trade.is_met(b) and String(s2.trade.met[b][1]) == "caravan", "met by its caravan: %s" % [s2.trade.met.get(b)])
	t.check(s2.trade.deals.size() >= 1, "and it traded (%d deals)" % s2.trade.deals.size())

func test_trade_no_trade_before_contact(t) -> void:
	var s = _game()
	var far := _mid(s)
	t.check(far >= 0, "seed %d has a civ between FIND_RANGE and CARAVAN_RANGE" % SEED)
	if far < 0:
		return
	for cid in s.civs.civ_ids():
		if s.trade.dist_of(cid) <= Trade.FIND_RANGE:
			s.civs.life.civ[cid].alive = false        # silence the near ones: only the far one could trade
	_prime(s, far)
	s.trade.far_ticks = 1
	_run_trade(s, 4 * LC.DAY_TICKS)
	t.check(s.trade.caravans.is_empty() and s.trade.deals.is_empty(), "no caravans or deals with a civ you have not met")
	t.check(not s.trade.has_state(), "no trade state at all (hash unchanged)")
	s.trade.meet(s, far, "explored")
	_prime(s, far)
	_run_trade(s, s.tick + 2 * LC.DAY_TICKS)
	t.check(s.trade.deals.size() >= 1, "after contact it trades (%d deals)" % s.trade.deals.size())

# --- The swap -----------------------------------------------------------------------------------

func test_trade_swap_fair_respects_reserves_and_toggles(t) -> void:
	var s = _game()
	var tr = s.trade
	var cid := _near(s)
	tr.meet(s, cid, "explored")
	_prime(s, cid)
	s.colony.stock[R.LOGS] = 100
	s.colony.stock_reserved[R.LOGS] = 30                 # promised to haulers: never traded
	s.colony.stock[R.STONE] = 40                         # 10 over its auto keep (30), but not for sale
	s.colony.stock[R.FOOD] = 0                           # you lack far more than 10 spare logs can pay for
	s.apply_due()
	s.enqueue(Trade.cmd_policy(R.STONE, null, false, null))        # stone: not for sale
	s.enqueue(Trade.cmd_policy(R.LOGS, 60, null, null))            # keep at least 60 logs
	s.enqueue(Trade.cmd_policy(R.MEAT, null, null, false))         # do not buy meat
	s.apply_due()
	t.check(tr.keep_of(s.colony, R.LOGS) == 60 and not tr.sell[R.STONE] and not tr.buy[R.MEAT], "policy commands applied")
	var p: Dictionary = tr.plan(s, cid, s.tick)
	t.check(bool(p.ok) and not (p.load as Dictionary).has(R.MEAT), "plan: a deal, no meat loaded (%s)" % [p])
	tr._dispatch(s, cid, p, s.tick)
	tr.far_ticks = 1
	var cv: Dictionary = tr.caravans[0]
	cv.t1 = s.tick + 1                                   # skip the long road
	var logs0: int = s.colony.stock[R.LOGS]
	_run_trade(s, s.tick + 4000)
	t.check(tr.deals.size() == 1, "one deal (%d)" % tr.deals.size())
	if tr.deals.is_empty():
		return
	var d: Dictionary = tr.deals[0]
	var got_v := _value(d.got, d.prices)
	var gave_v := _value(d.gave, d.prices)
	t.check(not (d.got as Dictionary).is_empty() and not (d.gave as Dictionary).is_empty(), "barter: got %s, gave %s" % [d.got, d.gave])
	var maxp := 0
	for r in d.gave:
		maxp = maxi(maxp, int(d.prices[r]))
	t.check(gave_v >= got_v and gave_v - got_v < maxp + 1, "fair: gave %d cents for %d (one unit over at most)" % [gave_v, got_v])
	t.check(not (d.gave as Dictionary).has(R.STONE) and s.colony.stock[R.STONE] == 40, "stone not for sale: untouched")
	t.check(not (d.got as Dictionary).has(R.MEAT), "no meat bought")
	t.check((d.gave as Dictionary).has(R.LOGS), "paid in logs")
	t.check(s.colony.stock[R.LOGS] >= 60 + 30, "logs kept >= keep 60 + reserved 30 (%d, was %d)" % [s.colony.stock[R.LOGS], logs0])
	t.check(s.colony.stock[R.FOOD] <= tr.keep_of(s.colony, R.FOOD), "food bought only up to the keep level")

func test_trade_no_trade_when_nothing_useful(t) -> void:
	var s = _game()
	var tr = s.trade
	var cid := _near(s)
	tr.meet(s, cid, "explored")
	_prime(s, cid)
	for r in Defs.RES_COUNT:                             # you lack nothing (keep 0) and spare nothing (sell off)
		s.enqueue(Trade.cmd_policy(r, 0, false, true))
	s.apply_due()
	var p: Dictionary = tr.plan(s, cid, s.tick)
	t.check(not bool(p.ok), "plan: nothing to do (%s)" % [p])
	tr.far_ticks = 1
	_run_trade(s, s.tick + 3 * LC.DAY_TICKS)
	t.check(tr.caravans.is_empty() and tr.deals.is_empty(), "no caravan comes when nothing is useful")
	# the other half: you lack things but have nothing it takes -> still nothing (barter needs both sides)
	s.enqueue(Trade.cmd_reset())
	s.apply_due()
	for r in Defs.RES_COUNT:
		s.enqueue(Trade.cmd_policy(r, null, false, null))
	s.apply_due()
	_run_trade(s, s.tick + 3 * LC.DAY_TICKS)
	t.check(tr.deals.is_empty(), "barter needs something you can spare")

# --- Save / load, determinism -------------------------------------------------------------------

func test_trade_save_load_mid_caravan(t) -> void:
	var s = _game()
	var tr = s.trade
	var cid := _near(s)
	tr.meet(s, cid, "explored")
	_prime(s, cid)
	tr.far_ticks = 2
	var guard := 0
	while (tr.caravans.is_empty() or String(tr.caravans[0].leg) != "in") and guard < 400000:
		s.tick = tr.next_due
		tr.step(s)
		guard += 1
	t.check(not tr.caravans.is_empty() and String(tr.caravans[0].leg) == "in", "a caravan on its approach path")
	s.tick += 5
	var d = JSON.parse_string(JSON.stringify(s.to_dict()))
	var s2 = Sim.new()
	s2.from_dict(d)
	s2.trade.far_ticks = 2
	t.check(JSON.stringify(s2.trade.canonical()) == JSON.stringify(tr.canonical()), "trade state identical after the JSON round trip")
	var c1: Dictionary = tr.caravans[0]
	var c2: Dictionary = s2.trade.caravans[0] if not s2.trade.caravans.is_empty() else {}
	t.check(not (c1.path as Array).is_empty() and JSON.stringify(c2.get("path", [])) == JSON.stringify(c1.path)
		and int(c2.get("t1", -1)) == int(c1.t1) and JSON.stringify(c2.get("load", {})) == JSON.stringify(c1.load),
		"the loaded caravan walks the same approach path (%d tiles) on the same clock" % (c1.path as Array).size())
	t.check(s2.trade.next_due == tr.next_due, "same next_due (%d / %d)" % [s2.trade.next_due, tr.next_due])
	var until: int = s.tick + 2 * LC.DAY_TICKS
	_run_trade(s, until)
	_run_trade(s2, until)
	t.check(tr.deals.size() >= 1 and JSON.stringify(s2.trade.canonical()) == JSON.stringify(tr.canonical()), "after the swap and the walk home: identical (%d deals)" % tr.deals.size())
	t.check(JSON.stringify(s2.colony.stock) == JSON.stringify(s.colony.stock), "same stock")
	var k1 = s.civs.life.civ[cid]
	var k2 = s2.civs.life.civ[cid]
	t.check(int(k1.food) == int(k2.food) and int(k1.goods) == int(k2.goods), "the civ got the same goods home")

func test_trade_deterministic_full_sim(t) -> void:
	var a = _game(77)
	var b = _game(77)
	for s in [a, b]:
		var cid := _near(s)
		s.trade.meet(s, cid, "explored")
		s.trade.far_ticks = 1
		_prime(s, cid)
		s.trade._check_at[cid] = s.tick + 5            # its check now (same in both)
		s.trade._update_due()
	for i in 2500:
		a.step()
		b.step()
	t.check(a.trade.deals.size() >= 1, "a deal happened in the full sim (%d)" % a.trade.deals.size())
	t.check(a.state_hash() == b.state_hash(), "same seed + same inputs: same state hash")
	t.check(JSON.stringify(a.trade.canonical()) == JSON.stringify(b.trade.canonical()), "same trade state")

# --- Coin (stage 4) -----------------------------------------------------------------------------

func test_trade_money_settles_in_coin_with_adapter(t) -> void:
	var s = _game()
	var tr = s.trade
	var cid := _near(s)
	tr.meet(s, cid, "explored")
	_prime(s, cid)
	s.civs.life.civ[cid].tech = 3                      # a coin-using civ (iron age +)
	t.check(not tr.uses_coin(s, cid), "no econ yet: barter")
	var stub := EconStub.new()
	tr.econ_stub = stub
	t.check(tr.uses_coin(s, cid), "econ ready + civ uses money: coin")
	var w0: int = s.civs.life.civ[cid].wealth
	var p: Dictionary = tr.plan(s, cid, s.tick)
	t.check(bool(p.ok) and bool(p.coin), "coin plan ok (%s)" % [p])
	tr._dispatch(s, cid, p, s.tick)
	tr.caravans[0].t1 = s.tick + 1
	_run_trade(s, s.tick + 4000)
	t.check(tr.deals.size() == 1 and String(tr.deals[0].how) == "coin", "a coin deal")
	if tr.deals.is_empty():
		return
	var d: Dictionary = tr.deals[0]
	t.check(stub.settled.size() == 1 and String(stub.settled[0][0]) == "civ:%d" % cid, "settled through the adapter: %s" % [stub.settled])
	t.check(int(d.coin_in) > 0 and int(d.coin_out) > 0, "bought (%d mills) and sold (%d mills) in coin" % [d.coin_out, d.coin_in])
	t.check(int(stub.settled[0][1]) == int(d.coin_out) and int(stub.settled[0][2]) == int(d.coin_in), "settled amounts match the deal")
	t.check(int(s.civs.life.civ[cid].wealth) == w0 + int(d.coin_out) - int(d.coin_in), "the civ's coin moved the other way")
	stub.ready = false
	t.check(not tr.uses_coin(s, cid), "adapter not ready: back to barter")

# --- Cost ---------------------------------------------------------------------------------------

func test_trade_cost_many_civs_within_budget(t) -> void:
	var s = _game(77)
	var tr = s.trade
	var n := 0
	for cid in s.civs.civ_ids():
		tr.meet(s, cid, "explored")
		_prime(s, cid)
		n += 1
	tr.far_ticks = 3
	var span := 3 * LC.DAY_TICKS
	var best := 1 << 40
	for rep in 3:
		for cid in s.civs.civ_ids():                     # fresh surpluses and needs: caravans every day
			_prime(s, cid)
		var t0 := Time.get_ticks_usec()
		_run_trade(s, s.tick + span)
		best = mini(best, Time.get_ticks_usec() - t0)
	var per_tick := float(best) / float(span)
	var per_20 := per_tick * 20.0 / float(maxi(1, n))
	print("  trade cost: %d civs met, %d deals, %.3f us/tick (%.3f us/tick scaled to 20 civs)" % [n, tr.deals.size(), per_tick, per_20])
	t.check(tr.deals.size() >= 1, "trades happened (%d)" % tr.deals.size())
	t.check(per_20 < 10.0, "trade cost %.3f us/tick for 20 met civs (budget 10)" % per_20)
