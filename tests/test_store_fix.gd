extends RefCounted
## Lane store-fix (12-24): faults a second reader found in the town store's sale and credit before the charter. One test
## or more a fault; tools/store_findings.py takes each repair out again and expects its test to fail.
## Auto-discovered by run_tests.gd.

const Defs = preload("res://sim/defs.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")
const Citizens = preload("res://sim/citizens/citizens.gd")
const StoreSells = preload("res://tests/test_store_sells.gd")
const Sim = preload("res://sim/sim.gd")
const HostColony = preload("res://sim/citizens/host_colony.gd")
const Levels = preload("res://sim/levels.gd")

const LOGS := Defs.Res.LOGS
const STONE := Defs.Res.STONE
const FOOD := Defs.Res.FOOD
const VP := DC.BASE_VP

var ss = StoreSells.new()      # its town, its market day and its hands are used here too

# === A family that ends during the market day ====================================================================

## The market day begins the way it does in a game, and every family has made its offers.
func _open_market(t, host, cit) -> void:
	host._day = DC.MARKET_FROM_DAY
	host._day_time = DC.MARKET_TIME
	cit._mk_day = 0
	cit._market_step(DC.MARKET_FROM_DAY, false)
	while cit._mk_state == 1:
		cit._market_step(DC.MARKET_FROM_DAY, false)
	t.check(cit._mk_state == 2, "the market is on (%d)" % cit._mk_state)

func _end_market(cit) -> void:
	var guard := 0
	while cit._mk_state != 0 and guard < 5000:
		cit._market_step(DC.MARKET_FROM_DAY, false)
		guard += 1

func test_newcomers_do_not_get_a_dead_familys_goods(t) -> void:
	var ends := []
	for saved in [false, true]:
		var w: Array = ss._town(400)
		var host = w[0]
		var cit = w[1]
		var dead: int = cit.household_ids()[1]
		ss._put(host, cit, dead, STONE, 50)
		_open_market(t, host, cit)
		t.check(cit.held(dead, STONE) == 0, "its 50 stone lie in the market (%d in its hands)" % cit.held(dead, STONE))
		cit._dissolve(dead, -1)
		if saved:
			var d: Dictionary = JSON.parse_string(JSON.stringify(cit.to_save()))
			cit = Citizens.new()
			cit.setup(host, 3, 1, d)
			host.cit = cit                  # rebind only: attach() would pay the stock in a second time
		var fresh: int = cit.hh.create(0)
		var was: int = cit.pub[STONE]
		_end_market(cit)
		t.check(fresh != dead, "saved %s: the newcomers get another number than the dead family's %d" % [saved, dead])
		t.check(cit.held(fresh, STONE) == 0, "saved %s: and none of its stone (%d)" % [saved, cit.held(fresh, STONE)])
		t.check(int(cit.pub[STONE]) == was + 50, "saved %s: it goes to the public (%d)" % [saved, int(cit.pub[STONE]) - was])
		t.check(cit.check_ledger() == "", "saved %s: the ledger holds: %s" % [saved, cit.check_ledger()])
		t.check(cit.hh.create(0) == dead, "saved %s: with the market over the number is free again" % saved)
		ends.append(JSON.stringify(cit.canonical()).sha256_text())
	t.check(ends[0] == ends[1], "through a save the same")

func test_whose_goods_lie_in_the_market_is_in_the_hash(t) -> void:
	var w: Array = ss._town(400)
	var cit = w[1]
	_open_market(t, w[0], cit)
	t.check(not JSON.stringify(cit.canonical()).contains("\"mk\""), "every family is in it: nothing extra in the hash")
	cit._dissolve(cit.household_ids()[1], -1)
	var with := JSON.stringify(cit.canonical())
	t.check(with.contains("\"mk\""), "a family ended: the hash knows whose goods are there")
	var i: int = cit._mk_ids.size() - 1
	cit._mk_ids[i] += 1
	t.check(JSON.stringify(cit.canonical()) != with, "and it changes with them")
	cit._mk_ids[i] -= 1
	_end_market(cit)
	t.check(not JSON.stringify(cit.canonical()).contains("\"mk\""), "the market is over: nothing extra again")

# === On a real colony ===========================================================================================

## A landed Chill world with families and without citizens' wage jobs (so a family's site can be cancelled).
func _world():
	var was_c: bool = Sim.citizens_new_worlds
	var was_j: bool = HostColony.jobs_new_worlds
	Sim.citizens_new_worlds = true
	HostColony.jobs_new_worlds = false
	var s = Sim.new()
	s.new_game(4242)
	Sim.citizens_new_worlds = was_c
	HostColony.jobs_new_worlds = was_j
	s.enqueue({"type": "difficulty", "tick": 0, "value": Defs.Difficulty.CHILL})
	for _i in 3:
		s.step()
	return s

## The first of `kinds` that fits near the landing, an unfinished site of `own` (0 = public). 0 = none.
func _place(s, own: int, kinds: Array) -> int:
	var c = s.colony
	for kind in kinds:
		for off: Vector2i in c._rings(16):
			if maxi(absi(off.x), absi(off.y)) < 3:
				continue
			var x: int = posmod(c.home.x + off.x, Defs.WORLD_W)
			var y: int = c.home.y + off.y
			if c.placement_error(kind, x, y) != "":
				continue
			var id: int = c.place_for(kind, x, y, own)
			if id > 0:
				return id
	return 0

## The lowest `n` families there are.
func _families(s, n: int) -> Array:
	return Array(s.colony.cit.household_ids()).slice(0, n)

## Owner (0 = the town) holds exactly n of good r; storage follows.
func _holds(s, owner: int, r: int, n: int) -> void:
	var cit = s.colony.cit
	var d: int = n - int(cit.held(owner, r))
	if owner == 0:
		cit.pub[r] += d
	else:
		cit.hh.add_claim(owner, r, d)
	s.colony.stock[r] += d

const WORKSHOPS := ["farm", "woodcutter", "forager", "quarry"]

# === The store's floor ==========================================================================================

func test_the_store_keeps_goods_for_a_public_site_out_of_reach(t) -> void:
	var s = _world()
	var c = s.colony
	var host = c.cit_host
	host._need_tick = -1
	var before: int = host.cit_public_need(LOGS)
	var id := _place(s, 0, WORKSHOPS)
	t.check(id > 0, "a public site (%d)" % id)
	if id <= 0:
		return
	var b = c.building(id)
	var cost: int = int(Defs.cost_of(b)[LOGS])
	for away in [false, true]:
		b.unreach = int(c.tick) + 1000 if away else 0
		host._need_tick = -1
		t.check(cost > 0 and host.cit_public_need(LOGS) == before + cost, "site, out of reach %s: %d logs kept for it (%d)" % [away, cost, host.cit_public_need(LOGS) - before])
	t.check(host._site_need(0, LOGS) == before, "nobody is sent there meanwhile, as before (%d)" % host._site_need(0, LOGS))
	# A level up of a finished public building.
	b.unreach = 0
	c.debug_complete(id)
	var dl: Array = []
	dl.resize(Defs.RES_COUNT)
	dl.fill(0)
	b["up"] = 2
	b["up_dl"] = dl
	c._upg.append(id)
	var step: Array = Levels.step_cost(String(b.kind), 2)
	var r := 0
	while r < step.size() and int(step[r]) <= 0:
		r += 1
	t.check(r < step.size(), "its level up costs something")
	host._need_tick = -1
	var near: int = host.cit_public_need(r)
	b.unreach = int(c.tick) + 1000
	host._need_tick = -1
	t.check(near >= int(step[r]) and host.cit_public_need(r) == near, "level up: %d kept in reach, %d out of reach" % [near, host.cit_public_need(r)])

# === A load counts once =========================================================================================

func test_a_picked_out_load_counts_once(t) -> void:
	for who in ["family", "ordered"]:
		var s = _world()
		var c = s.colony
		var cit = c.cit
		var two := _families(s, 2)
		var h: int = two[0]
		var id := _place(s, h, ["forager", "woodcutter"])
		t.check(id > 0, "%s: the family's site (%d)" % [who, id])
		if id <= 0:
			return
		var b = c.building(id)
		cit.hh.plan_site[h] = id
		var cost: int = int(Defs.cost_of(b)[LOGS])
		_holds(s, h, LOGS, cost - 5)
		var a = c.agent(int(cit.hh.members[h if who == "family" else two[1]][0]))
		c._release(a)
		if who == "ordered":
			c.orders.by_agent[int(a.id)] = {"k": "build", "b": id, "spot": -1}
		t.check(_lack(cit, id) == 5, "%s: it lacks 5 logs (%d)" % [who, _lack(cit, id)])
		# Somebody goes to storage for 4 of the logs the family holds.
		a.task = {"k": "haul", "s": "src", "from": 0, "to": id, "r": LOGS, "n": 4}
		b.incoming[LOGS] += 4
		c.stock_reserved[LOGS] += 4
		t.check(_lack(cit, id) == 5, "%s: on the way to storage, still 5 (%d)" % [who, _lack(cit, id)])
		cit.hh.debt[h] = 100000
		cit.deposit(h, LOGS, 20)              # a load comes home and pays the debt, but never with what the site lacks
		c.stock[LOGS] += 20
		t.check(cit.held(h, LOGS) == cost, "%s: the 5 it lacks stay (%d held of %d)" % [who, cit.held(h, LOGS), cost])
		cit.hh.debt[h] = 0
		c._pickup(a)
		t.check(int(a.amt) == 4 and cit.held(h, LOGS) == cost - 4 and int(b.incoming[LOGS]) == 4, "%s: 4 picked up (%d)" % [who, int(a.amt)])
		t.check(_lack(cit, id) == 0, "%s: in hand they are on the way: nothing lacks (%d)" % [who, _lack(cit, id)])
		t.check(cit.check_ledger() == "", "%s: the ledger holds: %s" % [who, cit.check_ledger()])

func _lack(cit, bid: int) -> int:
	for e in cit.site_lacks(bid):
		if int(e[0]) == LOGS:
			return int(e[1])
	return 0

# === A family's site is cancelled ===============================================================================

func test_a_cancelled_site_gives_the_family_its_goods_back(t) -> void:
	for room in [-1, 3]:                       # -1 = as much as there is
		for debt in [0, 30, 100000]:
			var s = _world()
			var c = s.colony
			var cit = c.cit
			var h: int = _families(s, 1)[0]
			var id := _place(s, h, ["forager", "woodcutter"])
			t.check(id > 0, "the family's site (%d)" % id)
			if id <= 0:
				return
			c.building(id).delivered[LOGS] = 10
			cit.hh.debt[h] = debt
			if room >= 0:
				_holds(s, 0, STONE, int(cit.pub[STONE]) + c.storage_free() - room)
				t.check(c.storage_free() == room, "room for %d (%d)" % [room, c.storage_free()])
			else:
				t.check(c.storage_free() >= 10, "room for all (%d)" % c.storage_free())
			var fits: int = 10 if room < 0 else room
			var had: int = cit.held(h, LOGS)
			var town: int = cit.pub[LOGS]
			var tag := "room %d, owes %d" % [room, debt]
			t.check(c.cancel(id), "%s: cancelled" % tag)
			t.check(cit.held(h, LOGS) == had + fits, "%s: the family has %d logs back (%d)" % [tag, fits, cit.held(h, LOGS) - had])
			t.check(int(cit.pub[LOGS]) == town, "%s: the town got none (%d)" % [tag, int(cit.pub[LOGS]) - town])
			var left: int = maxi(0, debt - (10 - fits) * int(VP[LOGS]))
			t.check(int(cit.hh.debt[h]) == left, "%s: it owes %d (%d)" % [tag, left, int(cit.hh.debt[h])])
			t.check(cit.check_ledger() == "", "%s: the ledger holds: %s" % [tag, cit.check_ledger()])
	var p = _world()                           # a public site's goods are the town's, as before
	var pid := _place(p, 0, WORKSHOPS)
	p.colony.building(pid).delivered[LOGS] = 10
	var was: int = p.colony.cit.pub[LOGS]
	t.check(p.colony.cancel(pid) and int(p.colony.cit.pub[LOGS]) == was + 10, "a public site: 10 logs to the town (%d)" % (int(p.colony.cit.pub[LOGS]) - was))

# === What a family pays with ====================================================================================

## A site begun after the morning's offers: the logs the family offered are the logs its site needs.
func test_a_family_never_buys_its_own_offer_back(t) -> void:
	for stone in [0, 3]:
		var w: Array = ss._town(400)
		var host = w[0]
		var cit = w[1]
		var h: int = cit.household_ids()[0]
		ss._put(host, cit, h, LOGS, 4)
		ss._put(host, cit, h, STONE, stone)
		_open_market(t, host, cit)
		t.check(cit.held(h, LOGS) == 0 and cit.held(h, STONE) == 0, "stone %d: all of it is on offer" % stone)
		ss._site(host, cit, h, "shelter")
		var cost: int = int(Defs.bdef("shelter").cost[LOGS])
		t.check(cost >= 8, "the home needs more logs than that (%d)" % cost)
		_end_market(cit)
		t.check(int(cit.stats().get("store_sold", 0)) == stone, "stone %d: the store sold %d logs for it" % [stone, int(cit.stats().get("store_sold", 0))])
		t.check(cit.held(h, LOGS) == 4 + stone and cit.held(h, STONE) == 0, "stone %d: its own 4 logs and what the stone bought (%d)" % [stone, cit.held(h, LOGS)])
		t.check(cit.check_ledger() == "", "stone %d: the ledger holds: %s" % [stone, cit.check_ledger()])

# === A wedding while loads are on their way home ================================================================

func test_a_load_on_its_way_home_goes_to_the_new_family(t) -> void:
	for wed in [true, false]:
		var s = _world()
		var c = s.colony
		var cit = c.cit
		var two := _families(s, 2)
		var gone: int = two[0]
		var heir: int = two[1] if wed else 0
		var a = c.agents[0]
		var g = c.agents[1]
		var o = c.agents[2]
		for x in [a, g, o]:
			c._release(x)
			x.carry = -1
			x.amt = 0
			x.co = 0
		a.carry = STONE
		a.amt = 6
		a.co = gone
		a.cl = 1
		g.task = {"k": "gather", "s": "go", "b": 0, "t": -5, "co": gone}
		o.task = {"k": "gather", "s": "go", "b": 0, "t": -6, "co": -7}       # a bounty: nobody's family
		cit._dissolve(gone, heir)
		t.check(int(a.co) == heir and int(g.task.co) == heir, "wed %s: the load and the errand are %d's (%d, %d)" % [wed, heir, int(a.co), int(g.task.co)])
		t.check(int(o.task.co) == -7 and int(o.co) == 0, "wed %s: a bounty stays one" % wed)
		var had: int = cit.held(heir, STONE)
		var put: int = c.deposit(STONE, 6, a)
		t.check(put == 6 and cit.held(heir, STONE) == had + 6, "wed %s: brought home it is credited to them (%d)" % [wed, cit.held(heir, STONE) - had])
		t.check(cit.check_ledger() == "", "wed %s: the ledger holds: %s" % [wed, cit.check_ledger()])

# === A wedding while the market is open =========================================================================

## The goods the family offered in the morning go where the family goes: once or twice over, or to the town with the last.
func test_goods_in_the_market_go_to_the_new_family(t) -> void:
	for way in ["wed", "wed twice", "wed, then no heir"]:
		var ends := []
		for saved in [false, true]:
			var tag := "%s, saved %s" % [way, saved]
			var w: Array = ss._town(400)
			var host = w[0]
			var cit = w[1]
			var ids: PackedInt32Array = cit.household_ids().duplicate()
			ss._put(host, cit, ids[2], STONE, 50)
			_open_market(t, host, cit)
			t.check(cit.held(ids[2], STONE) == 0, "%s: its 50 stone lie in the market" % tag)
			cit._dissolve(ids[2], ids[1])
			if way != "wed":
				cit.hh.home[ids[1]] = 0           # nobody shares its home: no heir to be found there
				cit._dissolve(ids[1], ids[0] if way == "wed twice" else -1)
			if saved:
				var d: Dictionary = JSON.parse_string(JSON.stringify(cit.to_save()))
				cit = Citizens.new()
				cit.setup(host, 3, 1, d)
				host.cit = cit
			var town: int = cit.pub[STONE]
			_end_market(cit)
			var who: int = {"wed": ids[1], "wed twice": ids[0]}.get(way, 0)
			t.check(int(cit.held(who, STONE)) == (town if who == 0 else 0) + 50, "%s: they are %d's (%d)" % [tag, who, int(cit.held(who, STONE))])
			t.check(who == 0 or int(cit.pub[STONE]) == town, "%s: the town got none (%d)" % [tag, int(cit.pub[STONE]) - town])
			t.check(cit.check_ledger() == "", "%s: the ledger holds: %s" % [tag, cit.check_ledger()])
			t.check(not cit.to_save().has("mk_to"), "%s: nothing extra in the save with the market over" % tag)
			ends.append(JSON.stringify(cit.canonical()).sha256_text())
		t.check(ends[0] == ends[1], "%s: through a save the same" % way)

func test_the_heir_of_market_goods_is_in_the_hash(t) -> void:
	var w: Array = ss._town(400)
	var cit = w[1]
	var ids: PackedInt32Array = cit.household_ids().duplicate()
	_open_market(t, w[0], cit)
	cit._dissolve(ids[2], ids[1])
	t.check(cit._mk_to == PackedInt32Array([ids[2], ids[1]]), "the market knows the heir (%s)" % [cit._mk_to])
	if cit._mk_to.size() != 2:
		return
	var with := JSON.stringify(cit.canonical())
	cit._mk_to[1] = ids[0]
	t.check(JSON.stringify(cit.canonical()) != with, "another heir is another hash")

## A charter signed while the market is open pays each family for its goods there, and the heir for those of a family
## that ended.
func test_the_charter_counts_market_goods_as_the_heirs(t) -> void:
	var s = _world()
	var c = s.colony
	var cit = c.cit
	var two := _families(s, 2)
	_holds(s, two[0], STONE, 0)
	_holds(s, two[1], STONE, 0)
	cit._mk_ids = cit.hh.ids().duplicate()
	cit._mk_escrow.resize(cit._mk_ids.size() * Defs.RES_COUNT)
	cit._mk_escrow.fill(0)
	cit._mk_state = 2
	cit._mk_escrow[0 * Defs.RES_COUNT + STONE] = 3
	cit._mk_escrow[1 * Defs.RES_COUNT + STONE] = 4
	c.stock[STONE] += 7
	t.check(cit.check_ledger() == "", "the ledger holds: %s" % cit.check_ledger())
	cit._dissolve(two[1], two[0])
	var x := {}
	c._cit_charter_input(x)
	var got := -1
	for row in x.households:
		if int(row.hid) == two[0]:
			got = int(row.claims[STONE])
	t.check(got == 7, "its own 3 and the 4 of the family it took in (%d)" % got)

# === Words ======================================================================================================

func test_a_rounded_worth_says_about(t) -> void:
	var one: int = VP[LOGS]
	t.check(DC.worth_words(3 * one) == "goods worth 3 logs", "3 logs: %s" % DC.worth_words(3 * one))
	t.check(DC.worth_words(2 * one + one / 2) == "goods worth about 3 logs", "2 and a half: %s" % DC.worth_words(2 * one + one / 2))
