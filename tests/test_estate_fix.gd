extends RefCounted
## Lane estate-fix (12-24): what becomes of a family's goods, house, plan, loads and debts when it ends, and what a raid
## may take. One test or more a fault; tools/estate_findings.py takes each repair out again and expects its test to fail.
## Auto-discovered by run_tests.gd.

const Defs = preload("res://sim/defs.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")
const StoreSells = preload("res://tests/test_store_sells.gd")
const StoreFix = preload("res://tests/test_store_fix.gd")
const Housing = preload("res://sim/citizens/housing.gd")
const Storage = preload("res://sim/citizens/storage.gd")

const LOGS := Defs.Res.LOGS
const STONE := Defs.Res.STONE
const FOOD := Defs.Res.FOOD
const RES := Defs.RES_COUNT
const VP := DC.BASE_VP

var ss = StoreSells.new()      # its town on the stub host
var sf = StoreFix.new()        # its market day and its real colony

func _ledger(t, cit, tag: String) -> void:
	t.check(cit.check_ledger() == "", "%s: the ledger holds: %s" % [tag, cit.check_ledger()])

# === 1: a raid while the market is open =========================================================================

func test_a_raid_leaves_what_lies_in_the_market(t) -> void:
	var s = sf._world()
	var c = s.colony
	var cit = c.cit
	for h in cit.household_ids():
		sf._holds(s, h, STONE, 0)
	var h0: int = sf._families(s, 1)[0]
	sf._holds(s, 0, STONE, 5)
	sf._holds(s, h0, STONE, 2)
	cit._mk_ids = cit.hh.ids().duplicate()
	cit._mk_escrow.resize(cit._mk_ids.size() * RES)
	cit._mk_escrow.fill(0)
	cit._mk_state = 2
	cit._mk_escrow[STONE] = 7
	c.stock[STONE] += 7
	_ledger(t, cit, "the market is open")
	t.check(c.stock_take(STONE, 1000) == 7, "taken: the town's 5 and the 2 a family has at home")
	t.check(int(c.stock[STONE]) == 7 and int(cit.pub[STONE]) == 0 and cit.held(h0, STONE) == 0, "the 7 on offer stay (%d)" % int(c.stock[STONE]))
	_ledger(t, cit, "after the raid")
	t.check(c.stock_take(STONE, 1000) == 0, "a second raid finds nothing")
	cit._mk_state = 0
	cit._mk_escrow.fill(0)
	cit.hh.add_claim(h0, STONE, 7)
	t.check(c.stock_take(STONE, 1000) == 7, "with the market over they are the family's, and can be taken")
	_ledger(t, cit, "after the market")

# === 2: a dead family's number goes to newcomers ================================================================

func _spot(host, kind: String, owner: int) -> int:
	var p: Vector2i = host.free_spot(kind, host.cit_center())
	return host.place_done(kind, p.x, p.y, owner)

func test_newcomers_do_not_get_a_dead_landlords_house(t) -> void:
	for let_to in [false, true]:
		var w: Array = ss._town(400)
		var host = w[0]
		var cit = w[1]
		var ids: PackedInt32Array = cit.household_ids().duplicate()
		var dead: int = ids[1]
		var b := _spot(host, "shelter", 0)
		t.check(b > 0, "a spare house (%d)" % b)
		cit._index(b)
		cit._set_owner(b, dead)
		cit.hh.home[dead] = 0                 # nobody shares its home: no heir
		var hs = cit.hh.hs()
		hs._add(b, dead, 2, 100, 0, Housing.Mode.NONE, 1)
		if let_to:
			hs.tenant[0] = ids[0]
		cit._dissolve(dead, -1)
		var fresh: int = cit.hh.create(0)
		t.check(fresh == dead, "let %s: the newcomers get the number (%d, %d)" % [let_to, fresh, dead])
		hs._validate(cit, 2)
		t.check(int(host.cit_building(b).own) == 0, "let %s: the house is the town's, not the newcomers' (%d)" % [let_to, int(host.cit_building(b).own)])
		t.check(not hs.has_house(b) and hs.spares_of(fresh) == 0, "let %s: and no spare house of theirs" % let_to)

func test_an_heir_gets_the_rent_of_a_let_house(t) -> void:
	for has in [0, Housing.MAX_SPARE]:           # what the heir lets already
		var w: Array = ss._town(400)
		var host = w[0]
		var cit = w[1]
		var ids: PackedInt32Array = cit.household_ids().duplicate()
		var dead: int = ids[1]
		var heir: int = ids[2]
		var lodger: int = ids[0]
		var home := _spot(host, "shelter", 0)     # the two families share a home: that makes the heir
		cit._index(home)
		cit.hh.home[dead] = home
		cit.hh.home[heir] = home
		for aid in cit.hh.members[heir]:
			host.cit_set_home(aid, home)
		var hs = cit.hh.hs()
		var b := _spot(host, "shelter", 0)
		cit._index(b)
		cit._set_owner(b, dead)
		hs._add(b, dead, 2, 300, 0, Housing.Mode.RENT, 1)
		hs._set_home(cit, lodger, b)
		hs.tenant[hs._find(b)] = lodger
		for _k in has:
			var x := _spot(host, "shelter", 0)
			cit._index(x)
			cit._set_owner(x, heir)
			hs._add(x, heir, 2, 100, 0, Housing.Mode.RENT, 1)
		ss._put(host, cit, lodger, STONE, 50)
		cit._dissolve(dead, -1)
		t.check(int(host.cit_building(b).own) == heir, "has %d: the heir owns the house (%d)" % [has, int(host.cit_building(b).own)])
		if has > 0:
			t.check(not hs.has_house(b) and hs.spares_of(heir) == has, "has %d: and lets no more than it may (%d)" % [has, hs.spares_of(heir)])
			continue
		t.check(hs.owner_of(b) == heir and hs.tenant_of(b) == lodger, "the heir lets it to the same family (%d, %d)" % [hs.owner_of(b), hs.tenant_of(b)])
		t.check(hs.price_of(b) == 300 and hs.for_rent(b) == false and hs.mode[hs._find(b)] == Housing.Mode.RENT, "at the same price")
		var was: int = hs._wealth(cit, null, heir)
		hs._settle_rent(cit, null, lodger, 2)
		var got: int = hs._wealth(cit, null, heir) - was
		t.check(got >= hs.rent_of(b), "the next rent day pays the heir (%d of %d)" % [got, hs.rent_of(b)])
		_ledger(t, cit, "after the rent")

func test_newcomers_do_not_get_a_dead_tenants_house(t) -> void:
	var w: Array = ss._town(400)
	var host = w[0]
	var cit = w[1]
	var ids: PackedInt32Array = cit.household_ids().duplicate()
	var dead: int = ids[1]
	var b := _spot(host, "shelter", 0)
	cit._index(b)
	cit._set_owner(b, ids[0])
	cit.hh.home[dead] = 0
	var hs = cit.hh.hs()
	hs._add(b, ids[0], 2, 100, 0, Housing.Mode.RENT, 1)
	hs.tenant[0] = dead
	hs.missed[0] = 1
	hs.plan_started(dead, b, false)
	cit._dissolve(dead, -1)
	t.check(cit.hh.create(0) == dead, "the newcomers get the number")
	t.check(hs.has_house(b) and hs.owner_of(b) == ids[0], "the landlord keeps the house")
	t.check(hs.tenant_of(b) == 0 and hs.missed[0] == 0, "and it is empty (tenant %d)" % hs.tenant_of(b))
	t.check(hs._pfind(dead) < 0, "the dead family's home plan is forgotten")

func test_newcomers_do_not_get_a_dead_familys_storage(t) -> void:
	var w: Array = ss._town(400)
	var host = w[0]
	var cit = w[1]
	var ids: PackedInt32Array = cit.household_ids().duplicate()
	var dead: int = ids[1]
	cit.hh.home[dead] = 0
	var own := _spot(host, "storage", dead)
	var other := _spot(host, "storage", ids[0])
	t.check(own > 0 and other > 0, "two stores (%d, %d)" % [own, other])
	cit._index(own)
	cit._index(other)
	cit.hh.stores = Storage.new()
	var st = cit.hh.stores
	st._add(cit, own, dead, "storage")
	st._add(cit, other, ids[0], "storage")
	st._ladd(own, ids[2], 1)
	st._ladd(other, dead, 1)
	st._ladd(other, ids[2], 1)
	cit._dissolve(dead, -1)
	t.check(cit.hh.create(0) == dead, "the newcomers get the number")
	t.check(st._lfind(other, dead) < 0, "they rent nothing")
	t.check(not st.has_store(own) and st._lfind(own, ids[2]) < 0, "the dead family's store and the lease in it are off the list")
	t.check(st.has_store(other) and st._lfind(other, ids[2]) >= 0, "the other store and its lease stay")

# === 3: a carrier dies with a family's materials =================================================================

func test_a_dead_carriers_load_is_not_lost(t) -> void:
	for full in [false, true]:
		var s = sf._world()
		var c = s.colony
		var cit = c.cit
		var two: PackedInt32Array = sf._families(s, 2)
		var h: int = two[0]
		var id: int = sf._place(s, h, ["forager", "woodcutter"])
		t.check(id > 0, "full %s: the family's site (%d)" % [full, id])
		if id <= 0:
			return
		var b = c.building(id)
		cit.hh.plan_site[h] = id
		sf._holds(s, h, LOGS, 10)
		var a = c.agent(int(cit.hh.members[two[1]][0]))      # another family's member carries it: this one lives on
		c._release(a)
		c.orders.by_agent[int(a.id)] = {"k": "build", "b": id, "spot": -1}
		a.task = {"k": "haul", "s": "src", "from": 0, "to": id, "r": LOGS, "n": 4}
		var inc: int = int(b.incoming[LOGS])
		b.incoming[LOGS] += 4
		c.stock_reserved[LOGS] += 4
		c._pickup(a)
		t.check(int(a.amt) == 4 and int(a.get("cl", 0)) == 1 and cit.held(h, LOGS) == 6, "full %s: 4 of its 10 logs in hand (%d)" % [full, int(a.amt)])
		if full:
			sf._holds(s, 0, STONE, int(cit.pub[STONE]) + maxi(0, c.storage_free()))
		var stock: int = int(c.stock[LOGS])
		var lying: int = int(c.ground.units)
		c._kill(a, "test")
		var back: int = 0 if full else 4
		t.check(cit.held(h, LOGS) == 6 + back, "full %s: %d come back to the family (%d held)" % [full, back, cit.held(h, LOGS)])
		t.check(int(c.stock[LOGS]) == stock + back, "full %s: and to storage (%d, was %d)" % [full, int(c.stock[LOGS]), stock])
		t.check(int(c.ground.units) == lying + 4 - back, "full %s: %d lie on the ground (%d, was %d)" % [full, 4 - back, int(c.ground.units), lying])
		t.check(int(b.incoming[LOGS]) == inc, "full %s: nothing is on its way any more (%d)" % [full, int(b.incoming[LOGS])])
		_ledger(t, cit, "full %s" % full)

# === 4: an heir and an unfinished building =======================================================================

func test_an_heir_goes_on_with_the_building_plan(t) -> void:
	for busy in [false, true]:
		var w: Array = ss._town(400)
		var host = w[0]
		var cit = w[1]
		var ids: PackedInt32Array = cit.household_ids().duplicate()
		var heir: int = ids[0]
		var gone: int = ids[1]
		var site: int = ss._site(host, cit, gone, "woodcutter")
		cit._index(site)
		var own := 0
		if busy:
			own = ss._site(host, cit, heir, "forager")
			cit._index(own)
		cit._dissolve(gone, heir, true)
		t.check(int(host.cit_building(site).own) == heir, "busy %s: the site is the heir's" % busy)
		if busy:
			t.check(cit.hh.plan_site[heir] == own and cit.hh.plan_kind[heir] == "forager", "an heir that builds keeps its own plan")
		else:
			t.check(cit.hh.plan_site[heir] == site and cit.hh.plan_kind[heir] == "woodcutter" and cit.hh.plan_state[heir] == DC.Plan.SUPPLYING,
				"the heir goes on with it (site %d of %d, state %d)" % [cit.hh.plan_site[heir], site, cit.hh.plan_state[heir]])

func test_an_heir_with_a_home_goes_on_with_a_home(t) -> void:
	for kind in ["shelter", "house"]:
		var w: Array = ss._town(400)
		var host = w[0]
		var cit = w[1]
		var ids: PackedInt32Array = cit.household_ids().duplicate()
		var heir: int = ids[0]
		var gone: int = ids[1]
		var home := _spot(host, "shelter", heir)
		cit._index(home)
		cit.hh.home[heir] = home
		var site: int = ss._site(host, cit, gone, kind)
		t.check(home > 0 and site > 0, "%s: a home and a site (%d, %d)" % [kind, home, site])
		cit._index(site)
		cit.jobs_on = true
		cit._dissolve(gone, heir, true)
		var hs = cit.hh.hs()
		var j: int = hs._pfind(heir)
		t.check(cit.hh.plan_site[heir] == site and j >= 0, "%s: the heir goes on with it" % kind)
		if j >= 0:
			t.check(hs.p_old[j] == home, "%s: its old home is on record" % kind)
			t.check(int(hs.p_spec[j]) == (1 if kind == "shelter" else 0), "%s: no better than its home = to sell or let (%d)" % [kind, int(hs.p_spec[j])])

func test_an_inherited_sites_goods_do_not_pay_the_debt(t) -> void:
	var w: Array = ss._town(400)
	var host = w[0]
	var cit = w[1]
	var ids: PackedInt32Array = cit.household_ids().duplicate()
	var heir: int = ids[0]
	var gone: int = ids[1]
	var a: int = ss._site(host, cit, heir, "forager")
	var b: int = ss._site(host, cit, gone, "woodcutter")
	cit._index(a)
	cit._index(b)
	cit._dissolve(gone, heir, true)
	var need: int = int(host.cit_building(a).need_res[LOGS]) + int(host.cit_building(b).need_res[LOGS])
	t.check(int(host.cit_building(b).need_res[LOGS]) > 5, "the inherited site needs logs (%d)" % int(host.cit_building(b).need_res[LOGS]))
	ss._put(host, cit, heir, LOGS, need - 5)
	cit.hh.debt[heir] = 100000
	cit.deposit(heir, LOGS, 20)
	host.stock[LOGS] += 20
	t.check(cit.held(heir, LOGS) == need, "what both sites need stays (%d held of %d)" % [cit.held(heir, LOGS), need])
	t.check(cit.hh.debt[heir] < 100000, "the rest pays the debt (%d)" % cit.hh.debt[heir])
	_ledger(t, cit, "after the load")

# === 5: a bounty's load ==========================================================================================

func test_a_bounty_load_is_the_heirs(t) -> void:
	for with_heir in [true, false]:
		var s = sf._world()
		var c = s.colony
		var two: PackedInt32Array = sf._families(s, 2)
		var gone: int = two[0]
		var heir: int = two[1] if with_heir else 0
		var a = c.agents[0]
		var b = c.agents[1]
		a["co"] = -(3 * DC.BOUNTY_CO + gone)
		a.task = {"k": "gather", "co": -(4 * DC.BOUNTY_CO + gone)}
		b["co"] = -(3 * DC.BOUNTY_CO + two[1])
		b.task = {"k": "gather", "co": -(3 * DC.BOUNTY_CO + two[1])}
		c.cit_host.cit_heir(gone, heir)
		t.check(int(a.co) == -(3 * DC.BOUNTY_CO + heir), "heir %d: the load in hand is its (%d)" % [heir, int(a.co)])
		t.check(int(a.task.co) == -(4 * DC.BOUNTY_CO + heir), "heir %d: and so is the load to come (%d)" % [heir, int(a.task.co)])
		t.check(int(b.co) == -(3 * DC.BOUNTY_CO + two[1]) and int(b.task.co) == int(b.co), "heir %d: another family's stays as it is" % heir)

# === 6: the store charges a few ticks after the morning ==========================================================

func test_the_store_leaves_a_family_its_food(t) -> void:
	for used in [false, true]:
		var w: Array = ss._town(2000)
		var host = w[0]
		var cit = w[1]
		cit.store_sales = 1
		var ids: PackedInt32Array = cit.household_ids().duplicate()
		var h: int = ids[1]
		var keep: int = cit._eat_half(h) * DC.MEALS_PER_DAY / 2 * DC.RESERVE_FOOD_DAYS
		ss._site(host, cit, ids[0], "shelter")
		ss._put(host, cit, ids[0], STONE, 60)
		ss._site(host, cit, h, "shelter")
		ss._put(host, cit, h, FOOD, keep + 40)
		sf._open_market(t, host, cit)
		var guard := 0
		while guard < 5000 and (cit._mk_state == 2 or int(cit.held(ids[0], LOGS)) == 0):
			cit._market_step(DC.MARKET_FROM_DAY, false)
			guard += 1
		t.check(cit._mk_state == 3 and int(cit.held(h, LOGS)) == 0, "used %s: its turn comes next tick (state %d)" % [used, cit._mk_state])
		t.check(cit.held(h, FOOD) == keep + 40, "used %s: it has its food back (%d)" % [used, cit.held(h, FOOD)])
		if used:
			ss._put(host, cit, h, FOOD, keep + 1)
		sf._end_market(cit)
		t.check(cit.held(h, FOOD) >= keep, "used %s: the food it keeps is not spent (%d of %d)" % [used, cit.held(h, FOOD), keep])
		if not used:
			t.check(cit.held(h, FOOD) < keep + 40 and int(cit.held(h, LOGS)) > 0, "what is over does buy logs (%d food, %d logs)" % [cit.held(h, FOOD), cit.held(h, LOGS)])
		_ledger(t, cit, "used %s" % used)

# === 9: a family that owes the store ends while its goods are in the market ======================================

## A town on market day. Family 2 owes `owes` stone's worth, has 50 stone, and shares its home with family 3. The market
## runs until `stage`, then family 2 ends. [host, cit, dead, heir].
func _ends_owing(t, stage: String, owes: int) -> Array:
	var w: Array = ss._town(400)
	var host = w[0]
	var cit = w[1]
	var ids: PackedInt32Array = cit.household_ids().duplicate()
	var dead: int = ids[1]
	var heir: int = ids[2]
	var home := _spot(host, "shelter", 0)
	cit._index(home)
	cit.hh.home[dead] = home
	cit.hh.home[heir] = home
	for aid in cit.hh.members[heir]:
		host.cit_set_home(aid, home)
	ss._put(host, cit, dead, STONE, 50)
	cit.hh.debt[dead] = owes * int(VP[STONE])
	if stage == "open":
		sf._open_market(t, host, cit)
	else:
		host._day = DC.MARKET_FROM_DAY
		host._day_time = DC.MARKET_TIME
		cit._mk_day = 0
		cit._market_step(DC.MARKET_FROM_DAY, false)
		while stage == "half" and cit._mk_state == 1 and cit._mk_i < 2:
			cit._market_step(DC.MARKET_FROM_DAY, false)
		t.check(cit._mk_state == 1, "%s: the offers are still being made (%d)" % [stage, cit._mk_state])
	t.check(cit.held(dead, STONE) == (50 if stage == "early" else 0), "%s: %d stone at home" % [stage, cit.held(dead, STONE)])
	ss._put(host, cit, dead, FOOD, 0)     # the food it was fed with would pay the store too
	cit._dissolve(dead, -1)
	return [host, cit, dead, heir]

func test_a_dead_familys_market_goods_pay_its_debt_first(t) -> void:
	for stage in ["early", "half", "open"]:
		for owes in [20, 80]:
			for saved in [false, true]:
				var tag := "%s, owes %d, saved %s" % [stage, owes, saved]
				var w := _ends_owing(t, stage, owes)
				var cit = w[1]
				var had: int = int(cit.pub[STONE])
				if stage == "early":
					had -= mini(owes, 50)          # nothing of its lay in the market yet: it paid at once
				if saved:
					var was := str(cit.canonical())
					cit = sf._through_a_save(w[0], cit)
					t.check(str(cit.canonical()) == was, "%s: the save holds what is owed" % tag)
				_ledger(t, cit, tag)
				sf._end_market(cit)
				var paid: int = mini(owes, 50)
				t.check(int(cit.pub[STONE]) - had == paid, "%s: the store gets %d stone (%d)" % [tag, paid, int(cit.pub[STONE]) - had])
				t.check(cit.held(w[3], STONE) == 50 - paid, "%s: the heir gets the other %d (%d)" % [tag, 50 - paid, cit.held(w[3], STONE)])
				t.check(cit.hh.debt[w[3]] == 0 and cit._mk_debt.is_empty(), "%s: and owes nothing" % tag)
				if not saved:
					t.check(int(cit._stats.get("store_repaid", 0)) == paid * int(VP[STONE]), "%s: paid back (%d)" % [tag, int(cit._stats.get("store_repaid", 0))])
					t.check(int(cit._stats.get("store_written_off", 0)) == (owes - paid) * int(VP[STONE]), "%s: written off (%d)" % [tag, int(cit._stats.get("store_written_off", 0))])
				_ledger(t, cit, tag + ", after the market")

func test_the_debt_goes_with_the_goods_to_the_next_heir(t) -> void:
	for wed in [true, false]:
		var w := _ends_owing(t, "open", 20)
		var cit = w[1]
		var next: int = cit.household_ids()[0]
		var had: int = int(cit.pub[STONE])
		if not wed:
			cit.hh.home[w[3]] = 0             # nobody shares its home: the town is next
		cit._dissolve(w[3], next if wed else -1)
		sf._end_market(cit)
		t.check(int(cit.pub[STONE]) - had == (20 if wed else 50), "wedding %s: the town gets %d stone" % [wed, int(cit.pub[STONE]) - had])
		t.check(cit.held(next, STONE) == (30 if wed else 0), "wedding %s: the next heir has %d" % [wed, cit.held(next, STONE)])
		t.check(cit._mk_debt.is_empty() and int(cit._stats.get("store_repaid", 0)) == 20 * int(VP[STONE]), "wedding %s: the debt is paid" % wed)
		_ledger(t, cit, "wedding %s" % wed)

func test_the_charter_lets_that_debt_off(t) -> void:
	var w := _ends_owing(t, "open", 20)
	var cit = w[1]
	t.check(cit._mk_debt.size() == 1, "a debt waits for the goods (%d)" % cit._mk_debt.size())
	cit.handover()
	t.check(cit._mk_debt.is_empty() and int(cit._stats.get("store_let_off", 0)) == 20 * int(VP[STONE]), "the charter lets it off (%d)" % int(cit._stats.get("store_let_off", 0)))
	_ledger(t, cit, "after the charter")

# === 7: the hash while offers are being made ======================================================================

func test_the_hash_sees_half_made_offers(t) -> void:
	var w: Array = ss._town(400)
	var host = w[0]
	var cit = w[1]
	t.check(not str(cit.canonical()).contains("mkp"), "no market: nothing extra in the hash")
	host._day = DC.MARKET_FROM_DAY
	host._day_time = DC.MARKET_TIME
	cit._mk_day = 0
	for i in 3:                        # it opens, then one family a tick
		cit._market_step(DC.MARKET_FROM_DAY, false)
	t.check(cit._mk_state == 1 and cit._mk_i == 2, "two families' offers are made (%d)" % cit._mk_state)
	for a in ["_mk_want", "_mk_value"]:
		var was := str(cit.canonical())
		var v: PackedInt64Array = cit.get(a).duplicate()
		v[RES + STONE] += 1
		cit.set(a, v)
		t.check(str(cit.canonical()) != was, "a different %s gives a different hash" % a)
	sf._end_market(cit)
	t.check(not str(cit.canonical()).contains("mkp"), "the market is over: nothing extra in the hash")
