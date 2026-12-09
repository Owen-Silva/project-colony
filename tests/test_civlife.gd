extends RefCounted
## Lane civlife: the civs' trade API (civs.player_trade: the only way sim/trade.gd changes a civ), trade finding the
## economy at colony.econ (guarded until the econ lane writes the trade calls), and migrants reaching the player
## (the frontier draw from calm civs in range; the colony's pull quartered while hungry, 0 while closed).

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Trade = preload("res://sim/trade.gd")
const CD = preload("res://sim/civs/civ_defs.gd")
const LC = preload("res://sim/civs/life_constants.gd")
const CivLife = preload("res://sim/civs/civ_life.gd")
const Families = preload("res://sim/families.gd")
const R = Defs.Res
const DAY := LC.DAY_TICKS
const YEAR := LC.YEAR_TICKS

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

# --- Migrants: the frontier draw and the pull (lane civlife tuning) --------------------------------

## The player's colony as the macro sim sees it (test_civ_life's stubs).
class Col extends RefCounted:
	var home := Vector2i.ZERO
	var families = null

class Fam extends RefCounted:
	var pull := 90
	var take := -1               # people accepted per group (-1 = everyone)
	var got: Array = []
	func pull_score() -> int:
		return pull
	func accept_migrants(group: Dictionary) -> int:
		got.append(group.duplicate())
		var n: int = int(group.adults) + int(group.children) + int(group.elders)
		return n if take < 0 else mini(take, n)

## Two calm civs (room to spare, normal rain): Calm 1000 tiles from the colony, Roomy 1500 tiles from Calm.
static func _calm_life() -> CivLife:
	var l := CivLife.new()
	l.add_civ(0, {"name": "Calm", "x": 1000, "y": 5000, "tech0": 2, "tech_steps": [], "room": 900, "pop": 300, "fert": 120, "mat": 100})
	l.add_civ(1, {"name": "Roomy", "x": 2500, "y": 5000, "tech0": 2, "tech_steps": [], "room": 900, "pop": 200, "fert": 120, "mat": 100})
	l.finish(4321, 0)
	l.rain_override = 100
	return l

static func _col(pull: int) -> Col:
	var col := Col.new()
	col.home = Vector2i(1000, 4000)
	var fam := Fam.new()
	fam.pull = pull
	col.families = fam
	return col

func test_civlife_frontier_rate_follows_pull_and_distance(t) -> void:
	var l := _calm_life()
	var col := _col(90)
	var c0 = l.civ[0]
	var d := CivLife.dist(c0.x, c0.y, col.home.x, col.home.y)
	var want := int(c0.ad) * CD.FRONTIER_PER_10K / 10000 * (90 - CD.FRONTIER_MIN_PULL) / (100 - CD.FRONTIER_MIN_PULL) \
		* (CD.PLAYER_MIGRATION_RANGE - d) / CD.PLAYER_MIGRATION_RANGE
	t.check(d == 1000 and want > 0 and l._frontier_leave(c0, col) == want, "pull 90, 1000 tiles: %d pm a day (want %d)" % [l._frontier_leave(c0, col), want])
	col.families.pull = 70
	var at70: int = l._frontier_leave(c0, col)
	t.check(at70 > 0 and at70 < want, "a lower pull draws fewer (%d < %d)" % [at70, want])
	col.families.pull = CD.FRONTIER_MIN_PULL
	t.check(l._frontier_leave(c0, col) == 0, "at FRONTIER_MIN_PULL: nobody")
	col.families.pull = 0
	t.check(l._frontier_leave(c0, col) == 0, "pull 0 (closed): nobody")
	col.families.pull = 90
	var far := _col(90)
	far.home = Vector2i(1000, 5000 - CD.PLAYER_MIGRATION_RANGE)
	t.check(l._frontier_leave(c0, far) == 0, "out of PLAYER_MIGRATION_RANGE: nobody")
	t.check(l._frontier_leave(c0, Col.new()) == 0 and l._frontier_leave(c0, null) == 0, "no families / no colony: nobody")
	l.frontier = false
	t.check(l._frontier_leave(c0, col) == 0, "frontier switched off (tests): nobody")

func test_civlife_frontier_trickle_to_a_thriving_colony(t) -> void:
	var l := _calm_life()
	var col := _col(90)
	var fam: Fam = col.families
	l.advance_to(YEAR, col)
	var ok := true
	for g in fam.got:
		var n := int(g.adults) + int(g.children) + int(g.elders)
		ok = ok and String(g.reason) == "opportunity" and int(g.children) == 0 and int(g.elders) == 0 \
			and n >= CD.MIN_GROUP and n <= CD.FRONTIER_GROUP_MAX
	t.check(fam.got.size() >= 3 and fam.got.size() <= 40, "a steady trickle: %d groups in a game year" % fam.got.size())
	t.check(ok, "frontier groups: adults only, %d..%d people, reason opportunity" % [CD.MIN_GROUP, CD.FRONTIER_GROUP_MAX])
	t.check(l.player_received > 0 and int(l.civ[0].emig) > 0 and l.alive(0) and l.alive(1), "accepted %d; Calm sent people and lives on" % l.player_received)
	var said := false
	for e in l.news:
		said = said or String(e[3]).contains("for your colony: looking for land and work")
	t.check(said, "the news says why they left")
	# deterministic: the same year again
	var l2 := _calm_life()
	var col2 := _col(90)
	l2.advance_to(YEAR, col2)
	t.check(JSON.stringify(l.to_save()) == JSON.stringify(l2.to_save()) and JSON.stringify(fam.got) == JSON.stringify(col2.families.got),
		"same inputs: same civs and the same groups")
	# a struggling colony (pull quartered by hunger: under the line) and a closed one (pull 0): nobody comes
	for p in [CD.FRONTIER_MIN_PULL, 20, 0]:
		var l3 := _calm_life()
		var col3 := _col(p)
		l3.advance_to(YEAR, col3)
		var to_player := 0
		for g in l3.groups:
			to_player += 1 if int(g.to) == CivLife.PLAYER else 0
		t.check(col3.families.got.is_empty() and to_player == 0, "pull %d: no group came (%d offered)" % [p, col3.families.got.size()])

func test_civlife_frontier_refused_walk_home(t) -> void:
	var l := _calm_life()
	var col := _col(90)
	var fam: Fam = col.families
	fam.take = 0                                       # full up: refuse everyone
	var guard := 0
	while fam.got.is_empty() and l.next_due <= YEAR and guard < 100000:
		guard += 1
		l.step(l.next_due, col)
	t.check(not fam.got.is_empty(), "a frontier group reached the colony")
	var home_bound := 0
	var elsewhere := 0
	for g in l.groups:
		if String(g.reason) != "opportunity":
			continue
		if bool(g.home):
			home_bound += 1 if int(g.to) == int(g.from) else 0
		elif int(g.to) != CivLife.PLAYER:
			elsewhere += 1
	t.check(home_bound >= 1 and elsewhere == 0, "refused: they walk home (%d), never on to another civ (%d)" % [home_bound, elsewhere])
	t.check(l.player_received == 0, "nobody accepted")

## A real colony: fed, free beds -> pull over the frontier line; hungry -> quartered; closed -> 0 at once.
func test_civlife_pull_hungry_quartered_closed_zero(t) -> void:
	var s = _game(77)
	var c = s.colony
	var f = s.families
	_place(c, "stone_house")
	_place(c, "stone_house")
	c.stock[R.FOOD] = 4000
	_new_day(c, f)
	var p_ok: int = f.pull_score()
	t.check(p_ok > CD.FRONTIER_MIN_PULL, "fed, free beds, safe: pull %d over the frontier line %d" % [p_ok, CD.FRONTIER_MIN_PULL])
	c.hunger = 2
	_new_day(c, f)
	var p_h: int = f.pull_score()
	t.check(p_h <= p_ok / Families.PULL_HUNGRY_DIV and p_h < CD.MIN_PULL, "hungry: quartered (%d -> %d), under MIN_PULL %d" % [p_ok, p_h, CD.MIN_PULL])
	c.hunger = 0
	_new_day(c, f)
	t.check(f.pull_score() > CD.FRONTIER_MIN_PULL, "fed again: back up (%d)" % f.pull_score())
	s.enqueue({"type": "set_immigration_policy", "policy": "closed"})
	s.apply_due()
	t.check(f.policy == "closed" and f.pull_score() == 0, "closed: pull 0 at once (%d)" % f.pull_score())
	s.enqueue({"type": "set_immigration_policy", "policy": "limited"})
	s.apply_due()
	t.check(f.pull_score() > CD.FRONTIER_MIN_PULL, "limited: the colony still draws (%d)" % f.pull_score())

## The whole chain on a real world (seed 77; civs only, the colony held still): a thriving colony gets frontier
## migrants into its families; a hungry one and a closed one get nobody, and nobody walks to them.
func test_civlife_real_colony_open_gets_migrants_hungry_closed_none(t) -> void:
	for mode in ["open", "hungry", "closed"]:
		var s = _game(77)
		var c = s.colony
		var f = s.families
		var life = s.civs.life
		_place(c, "stone_house")
		_place(c, "stone_house")
		c.stock[R.FOOD] = 4000
		if mode == "hungry":
			c.hunger = 3
		if mode == "closed":
			s.enqueue({"type": "set_immigration_policy", "policy": "closed"})
			s.apply_due()
		_new_day(c, f)
		var pull: int = f.pull_score()
		var pop0: int = c.population()
		var to_player := {}
		var end: int = 2 * YEAR
		var guard := 0
		while life.next_due <= end and guard < 200000:
			guard += 1
			s.civs.advance_to(life.next_due, c)
			for g in life.groups:
				if int(g.to) == CivLife.PLAYER and not bool(g.home):
					to_player[int(g.gid)] = String(g.reason)
		var opp := 0
		for gid in to_player:
			opp += 1 if String(to_player[gid]) == "opportunity" else 0
		if mode == "open":
			t.check(pull > CD.FRONTIER_MIN_PULL and opp >= 2, "open, pull %d: %d frontier groups set off in 2 game years" % [pull, opp])
			t.check(f.migrants_total > 0 and c.population() > pop0, "open: %d migrants joined (pop %d -> %d)" % [f.migrants_total, pop0, c.population()])
		else:
			t.check(to_player.is_empty() and f.migrants_total == 0, "%s, pull %d: nobody walked here (%d groups), nobody joined (%d)" % [mode, pull, to_player.size(), f.migrants_total])

static func _new_day(c, f) -> void:
	c.tick = (int(c.tick) / Defs.DAY_TICKS + 1) * Defs.DAY_TICKS
	f.step(c)

## A finished building of `kind` on the first free spot near the crate; its id (0 = none found).
static func _place(c, kind: String) -> int:
	for off: Vector2i in c._rings(16):
		if maxi(absi(off.x), absi(off.y)) < 2:
			continue
		var x: int = c.home.x + off.x
		var y: int = c.home.y + off.y
		if c.placement_error(kind, x, y) == "":
			var id: int = c.place(kind, x, y)
			if id > 0:
				c.debug_complete(id)
				return id
	return 0
