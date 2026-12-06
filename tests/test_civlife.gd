extends RefCounted
## Lane civlife: the civs' trade API (civs.player_trade: the only way sim/trade.gd changes a civ), trade finding the
## economy at colony.econ (guarded until the econ lane writes the trade calls), and migrants reaching the player.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Trade = preload("res://sim/trade.gd")
const R = Defs.Res

## Econ adapter with the trade calls (what the econ lane will add to the facade).
class TradeEcon extends RefCounted:
	var settled: Array = []
	var fx = Fx.new()
	func trade_ready() -> bool:
		return true
	func trade_cash() -> int:
		return 50000
	func trade_settle(key: String, imp: int, exp: int, memo: String) -> void:
		settled.append([key, imp, exp, memo])

class Fx extends RefCounted:
	func convert(mills: int, _key: String) -> int:
		return mills

## A facade without the trade calls yet (today's econ.gd) and one whose fx is not an object.
class BareEcon extends RefCounted:
	var fx = {}

static func _game(seed: int = 4242):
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

## The civ holds plenty of food and no goods; you hold spare logs and lack food (test_trade._prime).
static func _prime(s, cid: int) -> void:
	var c = s.civs.life.civ[cid]
	c.food = maxi(int(c.need), 1000) * 20
	c.goods = 0
	c.wealth = 1000000
	s.colony.stock[R.LOGS] = 150
	s.colony.stock[R.FOOD] = 20
	s.colony.stock[R.STONE] = 10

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

# --- civs.player_trade ----------------------------------------------------------------------------

func test_civlife_player_trade_lands_in_stocks(t) -> void:
	var s = _game()
	var life = s.civs.life
	var cid := _near(s)
	var c = life.civ[cid]
	c.food = 5000
	c.goods = 3000
	c.wealth = 7000
	var n0: int = life.player_trades
	t.check(s.civs.player_trade(cid, 1200, -500, 2500, s.tick) == true, "player_trade on a living civ returns true")
	t.check(c.food == 6200 and c.goods == 2500 and c.wealth == 9500, "stocks moved by the amounts (%d %d %d)" % [c.food, c.goods, c.wealth])
	t.check(s.civs.player_trade(cid, -99999, 0, -99999, s.tick) and c.food == 0 and c.goods == 2500 and c.wealth == 0,
		"each stock floors at 0; a 0 amount leaves its stock alone (%d %d %d)" % [c.food, c.goods, c.wealth])
	t.check(life.player_trades == n0 + 2, "player_trades counts the calls (%d)" % (life.player_trades - n0))
	var other := {}
	for id in s.civs.civ_ids():
		if id != cid:
			other[id] = [life.civ[id].food, life.civ[id].goods, life.civ[id].wealth]
	t.check(s.civs.player_trade(9999, 500, 500, 500, s.tick) == false, "no such civ: false")
	var same := true
	for id in other:
		same = same and other[id] == [life.civ[id].food, life.civ[id].goods, life.civ[id].wealth]
	t.check(same and c.food == 0 and c.goods == 2500, "nothing else changed")

func test_civlife_trade_writes_civs_only_through_player_trade(t) -> void:
	for coin in [false, true]:
		var s = _game()
		var tr = s.trade
		var life = s.civs.life
		var cid := _near(s)
		tr.meet(s, cid, "explored")
		_prime(s, cid)
		var econ: TradeEcon = null
		if coin:
			life.civ[cid].tech = 3
			econ = TradeEcon.new()
			s.colony.econ = econ                   # found at colony.econ (no step runs here: no econ.tick needed)
		t.check(tr.uses_coin(s, cid) == coin, "coin=%s: uses_coin reads colony.econ" % coin)
		var c = life.civ[cid]
		var before := [int(c.food), int(c.goods), int(c.wealth)]
		var n0: int = life.player_trades
		var p: Dictionary = tr.plan(s, cid, s.tick)
		t.check(bool(p.ok), "coin=%s: a deal is planned (%s)" % [coin, p])
		if not bool(p.ok):
			continue
		tr._dispatch(s, cid, p, s.tick)
		tr.caravans[0].t1 = s.tick + 1
		_run_trade(s, s.tick + 4000)
		t.check(tr.deals.size() == 1, "coin=%s: one deal (%d)" % [coin, tr.deals.size()])
		t.check(life.player_trades > n0, "coin=%s: the swap went through civs.player_trade (%d calls)" % [coin, life.player_trades - n0])
		t.check([int(c.food), int(c.goods), int(c.wealth)] != before, "coin=%s: the civ's stocks moved" % coin)
		if coin and not tr.deals.is_empty():
			var d: Dictionary = tr.deals[0]
			t.check(econ.settled.size() == 1 and int(c.wealth) == before[2] + int(d.coin_out) - int(d.coin_in),
				"coin settled through colony.econ and the civ's coin moved the other way (%s)" % [econ.settled])

# --- Economy lookup ---------------------------------------------------------------------------------

func test_civlife_trade_econ_at_colony_guarded(t) -> void:
	var s = _game()
	var tr = s.trade
	var cid := _near(s)
	tr.meet(s, cid, "explored")
	s.civs.life.civ[cid].tech = 3
	t.check(not tr.uses_coin(s, cid), "no economy (colony.econ null): barter")
	s.colony.econ = BareEcon.new()
	t.check(not tr.uses_coin(s, cid) and tr._econ(s) == null, "a facade without trade_ready/trade_cash/trade_settle: barter, no error")
	var e := TradeEcon.new()
	s.colony.econ = e
	t.check(tr.uses_coin(s, cid) and tr._econ(s) == e, "the trade calls at colony.econ: coin")
	e.fx = {}
	t.check(tr._to_ours(e, cid, 1234) == 1234, "fx without convert(): par, no error")
	s.colony.econ = null
