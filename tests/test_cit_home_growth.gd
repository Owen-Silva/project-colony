extends RefCounted
## Lane births: family homes that grow after the charter (sim/citizens/home_growth.gd). Before it a household's review
## enlarges a full home; after it nobody reviews, so every couple in a full home stopped having children. Checked on the
## host stub: who may grow, the price, the goods, the limit, that a blocked lot stops nobody else, and once a day after
## the charter only. In the real colony: the money goes from the families to the treasury and nowhere else, the goods
## come out of the town's store, the home gets finished, and a save in the middle of it loads the same. Lane home-keep:
## the same in a town that signs with a full store, and one building's worth of each good stays in it. Auto-discovered.

const Defs = preload("res://sim/defs.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const Citizens = preload("res://sim/citizens/citizens.gd")
const HostStub = preload("res://sim/citizens/host_stub.gd")
const HomeGrowth = preload("res://sim/citizens/home_growth.gd")
const Weddings = preload("res://sim/citizens/weddings.gd")
const Levels = preload("res://sim/levels.gd")
const Sim = preload("res://sim/sim.gd")
const Sandbox = preload("res://sim/sandbox.gd")
const TownTest = preload("res://tests/test_citizens_charter.gd")

const LOGS := 0

## A chartered town of these families, each in a finished shelter of its own (4 beds), plenty of money and goods.
func _town(fams: Array) -> Array:
	var host = HostStub.new(3, 1, {"families": fams})
	var cit = Citizens.new()
	cit.setup(host, 3, 1)
	host.attach(cit)
	cit.form_landing(host.landing_groups())
	cit.chartered = true
	for h in cit.hh.ids().duplicate():
		_home(host, cit, h)
	host.savings = [1000000, 100]
	host.growth_steps = {0: [500, [[LOGS, 10]]]}
	host.growth_spare = {LOGS: 100000}
	return [host, cit]

func _home(host, cit, h: int) -> int:
	var p: Vector2i = host.free_spot("shelter", host.cit_center())
	var b: int = host.place_done("shelter", p.x, p.y, 0)
	if b > 0:
		cit._set_owner(b, h)
		cit.hh.home[h] = b
		for aid in cit.hh.members[h]:
			host.cit_set_home(aid, b)
	return b

func _day(cit) -> void:
	HomeGrowth.day(cit, Weddings.day(cit))

func test_grow_who(t) -> void:
	for row in [[[2, 2, 0], 1, "a couple with two children in a full shelter"], [[2, 3, 0], 1, "a couple in an overfull one"],
			[[2, 1, 0], 0, "a couple with a bed to spare"], [[1, 3, 0], 0, "one grown-up with three children"],
			[[1, 1, 2], 0, "one grown-up and two old people"]]:
		var p := _town([row[0]])
		var h: int = p[1].hh.ids()[0]
		_day(p[1])
		var want: Array = [[p[1].hh.home[h], h, 500]] if row[1] == 1 else []
		t.check(p[0].grow_paid == want, "%s: %s" % [row[2], p[0].grow_paid])
	var q := _town([[2, 2, 0]])
	q[1]._set_owner(q[1].hh.home[q[1].hh.ids()[0]], 0)
	_day(q[1])
	t.check(q[0].grow_paid.is_empty(), "a home that is not theirs does not grow")
	var r := _town([[2, 2, 0]])
	r[0].growth_steps = {}
	_day(r[1])
	t.check(r[0].grow_paid.is_empty(), "no bigger home unlocked: none grows")

func test_grow_price_and_goods(t) -> void:
	for row in [[[12500, 100], 10, 1, "a share of exactly the price"], [[12499, 100], 10, 0, "a share one mill short"],
			[[1000000, 100], 9, 0, "one log short"], [[0, 100], 10, 0, "nothing saved"], [[0, 0], 10, 0, "nobody"]]:
		var p := _town([[2, 2, 0]])
		p[0].savings = row[0]
		p[0].growth_spare = {LOGS: row[1]}
		_day(p[1])
		t.check(p[0].grow_paid.size() == row[2], "%s: %d homes" % [row[3], p[0].grow_paid.size()])
	# goods for one home only: the second waits
	var fams: Array = []
	for i in 12:
		fams.append([2, 2, 0])
	var q := _town(fams)
	q[0].growth_spare = {LOGS: 19}
	_day(q[1])
	t.check(q[0].grow_paid.size() == 1, "19 logs are enough for one home of 10 (%d)" % q[0].grow_paid.size())

func test_grow_limit(t) -> void:
	var fams: Array = []
	for i in 12:
		fams.append([2, 2, 0])
	var p := _town(fams)
	_day(p[1])
	t.check(p[0].grow_paid.size() == 2, "48 people: two homes at a time (%d)" % p[0].grow_paid.size())
	_day(p[1])
	t.check(p[0].grow_paid.size() == 2, "nobody else while those two are growing (%d)" % p[0].grow_paid.size())
	t.check(int(p[1].stats().get("homes_grown", 0)) == 2, "the count: %s" % p[1].stats().get("homes_grown", 0))
	t.check(p[1].check_ledger() == "", "ledger: %s" % p[1].check_ledger())

func test_grow_blocked_lots(t) -> void:
	var fams: Array = []
	for i in 30:
		fams.append([2, 2, 0])
	var p := _town(fams)
	var ids: PackedInt32Array = p[1].hh.ids()
	for h in ids:
		p[0].grow_no[p[1].hh.home[h]] = "no room to grow"
	var last: int = ids[29]
	p[0].grow_no.erase(p[1].hh.home[last])
	for d in 30:
		var was: int = p[0].grow_asked
		p[0].step(d * Defs.DAY_TICKS)
		_day(p[1])
		t.check(p[0].grow_asked - was <= HomeGrowth.TRIES, "day %d: %d lots asked" % [d, p[0].grow_asked - was])
	t.check(p[0].grow_paid.size() == 1 and int(p[0].grow_paid[0][1]) == last, "the one home with room had its turn (%s)" % [p[0].grow_paid])

func test_grow_once_a_day_after_the_charter(t) -> void:
	for signed in [false, true]:
		var p := _town([[2, 2, 0], [2, 2, 0]])
		p[1].chartered = signed
		p[0].grow_no = {p[1].hh.home[p[1].hh.ids()[0]]: "no", p[1].hh.home[p[1].hh.ids()[1]]: "no"}
		for k in Defs.DAY_TICKS + 10:
			p[0].step(k)
			p[1].step(k)
			if k == Defs.DAY_TICKS / 2:
				t.check(p[0].grow_asked == (2 if signed else 0), "charter %s, noon: %d homes asked" % [signed, p[0].grow_asked])
		t.check(p[0].grow_asked == (4 if signed else 0), "charter %s, after the next sunrise: %d" % [signed, p[0].grow_asked])

# --- The real colony ----------------------------------------------------------------------------------------------

## A chartered town with one family of four in a shelter of its own, `more` of each good a home grows with put into the
## store right before the town signs: [sim, household, home id].
func _real(more := 0) -> Array:
	var s = TownTest._town(31)
	var c = s.colony
	for g in Levels.gate_techs("shelter", 1):
		c.tech.unlock(g)
	var fam := 0
	for h in c.cit.hh.ids():
		if c.cit.hh.size_of(h) == 2 and int(c.agent(c.cit.hh.members[h][0]).get("ls", 0)) == 0 and int(c.agent(c.cit.hh.members[h][1]).get("ls", 0)) == 0:
			fam = h
			break
	for k in 2:
		var a: Dictionary = c._new_agent(c.home)
		c.agents.append(a)
		c.cit_host.added(a, int(c.cit.hh.members[fam][0]), true)
		a["ls"] = 1
		a["born"] = s.tick
	var bid := 0
	for off: Vector2i in c._rings(20):
		var x: int = posmod(c.home.x + off.x, Defs.WORLD_W)
		if maxi(absi(off.x), absi(off.y)) < 5:
			continue
		bid = c.place("shelter", x, c.home.y + off.y)
		if bid > 0:
			c.debug_complete(bid)
			if Levels.grow_anchor(c, c.building(bid), 1).x >= 0:
				break
	if c.cit.hh.home[fam] > 0:
		c.cit._set_owner(c.cit.hh.home[fam], 0)
	c.cit._set_owner(bid, fam)
	c.cit.hh.home[fam] = bid
	for aid in c.cit.hh.members[fam]:
		c.cit_host.cit_set_home(aid, bid)
	while s.tick % 750 != 5:
		s.step()
	if more > 0:
		_give_all(c, more)
	Sandbox.charter(s)
	return [s, fam, bid]

func _give(c, r: int, n: int) -> void:
	c.stock[r] += n
	c.cit.pub[r] += n

func _give_all(c, n: int) -> void:
	var step: Array = Levels.step_cost("shelter", 1)
	for r in step.size():
		if int(step[r]) > 0:
			_give(c, r, n)

## The goods come after the town signed, on top of its reserve.
func test_grow_real_town(t) -> void:
	_grows(t, 0)

## Lane home-keep: they were in the store on that day, so they are in the reserve. By the whole reserve no home ever grew.
func test_grow_real_town_signed_full(t) -> void:
	_grows(t, 400)

func _grows(t, before: int) -> void:
	var p := _real(before)
	var s = p[0]
	var c = s.colony
	var h: int = p[1]
	var bid: int = p[2]
	var e = c.econ
	t.check(e != null and e.chartered() and bid > 0 and c.cit.hh.size_of(h) == 4, "a chartered town and a family of four (%d) in home %d" % [c.cit.hh.size_of(h), bid])
	var step: Array = Levels.step_cost("shelter", 1)
	var none: Array = c.cit_host.cit_growth_offer()
	if before == 0:
		_give_all(c, 400)
	s.step()                                      # (what the sites still need is counted once a tick)
	var offer: Array = c.cit_host.cit_growth_offer()
	print("GROWREAL before the goods %s, after %s, savings %s" % [none, offer, c.cit_host.cit_savings()])
	for r in step.size():
		if before > 0 and int(step[r]) > 0:
			var rsv: int = e.gov.reserve[r]
			var past: int = int(offer[1][r]) - maxi(0, rsv - (c.cit_host.build_want(r) - c.cit_host._site_need(0, r)))
			t.check(rsv >= before and past < int(step[r]), "%s: past the whole reserve of %d there is no step's worth (%d of %d)" % [Defs.RES_IDS[r], rsv, past, int(step[r])])
	t.check((offer[0] as Dictionary).has(0), "with goods to spare a shelter can become a house: %s" % [offer])
	if not (offer[0] as Dictionary).has(0):
		return
	var price: int = offer[0][0][0]
	t.check(price > 0, "it has a price: %d" % price)
	for k in DE.WORK_CLS:                         # families with savings, whatever this young town pays them
		e.ledger.transfer(DE.ACC_GOV, DE.ACC_HH + k, mini(int(e.ledger.bal(DE.ACC_GOV)) / 4, price * 50), DE.Tag.BENEFIT, DE.Cause.POP_GROWTH)
	var gov0: int = e.ledger.bal(DE.ACC_GOV)
	var hh0: int = TownTest._hh_money(e)
	var all0: int = e.ledger.money_supply()
	HomeGrowth.day(c.cit, [c.agents.size(), PackedInt32Array([h])])
	var b: Dictionary = c.building(bid)
	t.check(b.has("up") and int(b.up_by) == h, "the step has started: %s" % [b.get("up", "no")])
	t.check(int(e.ledger.bal(DE.ACC_GOV)) == gov0 + price and TownTest._hh_money(e) == hh0 - price, "the families paid %d into the treasury (%d, %d)" % [price, int(e.ledger.bal(DE.ACC_GOV)) - gov0, hh0 - TownTest._hh_money(e)])
	t.check(e.ledger.money_supply() == all0 and (e.ledger.check() as Array).is_empty(), "no money made or lost: %s" % [e.ledger.check()])
	t.check(c.cit_host.cit_full_home(bid, h, 4) == -1, "a growing home is not asked again")
	var text: String = JSON.stringify(s.to_dict())
	var s2 = Sim.new()
	s2.from_dict(JSON.parse_string(text))
	t.check(s2.state_hash() == s.state_hash(), "a save in the middle of it loads to the same hash")
	var t0: int = s.tick
	while s.tick < t0 + 3 * Defs.DAY_TICKS and c.building(bid).has("up"):
		s.step()
		if s.tick <= t0 + 2000:
			s2.step()
			if s.tick == t0 + 2000:
				t.check(s2.state_hash() == s.state_hash(), "and is the same 2000 ticks on")
	b = c.building(bid)
	print("GROWREAL %s with %s beds after %d ticks" % [b.kind, Levels.row(b).get("beds"), s.tick - t0])
	t.check(String(b.kind) == "house" and int(b.own) == h, "the crew finished it: a %s, still the family's" % b.kind)
	t.check(c.cit.check_ledger() == "", "goods: %s" % c.cit.check_ledger())
	t.check((e.ledger.check() as Array).is_empty(), "money: %s" % [e.ledger.check()])
	t.check(s.tick < t0 + 3 * Defs.DAY_TICKS, "in less than three days (%d ticks)" % (s.tick - t0))

func test_grow_real_goods_kept(t) -> void:
	var p := _real()
	var s = p[0]
	var c = s.colony
	var step: Array = Levels.step_cost("shelter", 1)
	for r in step.size():
		if int(step[r]) > 0:
			_give(c, r, 400)
	s.step()
	var free: Dictionary = c.cit_host.cit_growth_offer()[1]
	var r0: int = free.keys()[0] if not free.is_empty() else -1
	t.check(r0 >= 0 and int(free[r0]) > 0 and int(free[r0]) <= int(c.cit.held(0, r0)), "something to spare: %s of %d" % [free, c.cit.held(0, r0)])
	# a public home that waits for the same goods takes its share off
	var sid := 0
	for off: Vector2i in c._rings(20):
		sid = c.place("house", posmod(c.home.x + off.x, Defs.WORLD_W), c.home.y + off.y)
		if sid > 0:
			break
	s.step()
	var less: Dictionary = c.cit_host.cit_growth_offer()[1]
	var need: Array = Defs.cost_of(c.building(sid))
	print("GROWREAL to spare %s, with a public house waiting %s (it needs %s)" % [free, less, need])
	t.check(int(less.get(r0, 0)) <= int(free[r0]) - int(need[r0]) + 20, "a waiting public house keeps its %d" % int(need[r0]))

## Lane home-keep: one building's worth of each good stays in the store, or the reserve where that is less. Lane
## reserve-cap: a reserve the player set himself stays whole.
func test_grow_real_floor(t) -> void:
	var p := _real(400)
	var s = p[0]
	var c = s.colony
	var h = c.cit_host
	var e = c.econ
	s.step()
	for k in DE.WORK_CLS:
		e.ledger.transfer(DE.ACC_GOV, DE.ACC_HH + k, int(e.ledger.bal(DE.ACC_GOV)) / 4, DE.Tag.BENEFIT, DE.Cause.POP_GROWTH)
	var step: Array = Levels.step_cost("shelter", 1)
	var goods: Array = []
	for r in step.size():
		if int(step[r]) > 0:
			goods.append(r)
	# [the reserve (-1 = one unit under one building's worth), what the store holds past what must stay, does the home grow,
	#  the player set it]
	for row in [[5000, "none", false], [5000, "one short", false], [-1, "one short", false], [0, "one short", false],
			[-1, "enough", true], [0, "enough", true], [5000, "enough", true], [700, "one short", false, true], [700, "enough", true, true]]:
		var note: Array = []
		for r in goods:
			var one: int = h.build_want(r) - h._site_need(0, r)      # the most any building it can build now costs
			t.check(one > 0, "%s: a building costs up to %d" % [Defs.RES_IDS[r], one])
			var rsv: int = one - 1 if int(row[0]) < 0 else int(row[0])
			var own: bool = row.size() > 3
			if own:
				e.gov.set_reserve(r, rsv)
			else:
				e.gov.reserve[r] = rsv
			var waits := {r: 0}                                        # company sites and the town's own workshops
			h._less_company_sites(e, waits)
			h._less_own_use(waits)
			var stays: int = (rsv if own else mini(rsv, one)) + h._site_need(0, r) - int(waits[r])
			var past: int = {"none": 0, "one short": int(step[r]) - 1, "enough": int(step[r])}[row[1]]
			_give(c, r, stays + past - int(c.cit.held(0, r)))
			note.append("%s %d of %d" % [Defs.RES_IDS[r], stays, int(c.cit.held(0, r))])
		var offer: Array = h.cit_growth_offer()
		HomeGrowth.day(c.cit, [c.agents.size(), PackedInt32Array([p[1]])])
		var up: bool = c.building(p[2]).has("up")
		print("GROWFLOOR reserve %s%s, %s: stays %s, to spare %s, grows %s" % [row[0], " set by the player" if row.size() > 3 else "", row[1], note, offer[1], up])
		t.check(up == bool(row[2]) and (offer[0] as Dictionary).has(0) == bool(row[2]), "reserve %s, %s past it (%s): the home %s" % [
			row[0], row[1], note, "grows" if up else "stays"])
		if up:
			Levels.cancel_upgrade(c, c.building(p[2]))
			h._need_tick = -1
