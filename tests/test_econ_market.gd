extends RefCounted
## Economy lane L2 (market, households, labour, stats): money conservation through clearing, no negative stock,
## price direction and daily step bounds, the needs waterfall and cheapest meal first, wage-weighted hiring, quits,
## sticky wages, layoffs, why() attribution, determinism + mid-run save/load (I4/I13), and the CPU budget per econ hour
## at 200 firms / 50k pop. Firms, government and bank are stubs here: the tests consign supply, post jobs and pay a
## synthetic payroll themselves. Auto-discovered by run_tests.gd.

const DE = preload("res://sim/econ/defs_econ.gd")
const F = preload("res://sim/econ/fixed.gd")
const CE = preload("res://sim/econ/commands_econ.gd")
const Econ = preload("res://sim/econ/econ.gd")
const Host = preload("res://sim/econ/host_stub.gd")
const Market = preload("res://sim/econ/market.gd")

const H := 24                                    # hours per day (DE.HOURS_PER_DAY)
const MEAL_V := {"food": 1, "meat": 2, "bread": 3}   # Defs.MEAL_VALUE of the meal goods
const CONSUMER := ["food", "meat", "bread", "shelter", "cloth", "household", "luxury", "leisure"]

func _new_econ(seed: int = 7, pop: int = 2000, checks: bool = true) -> Array:
	var host = Host.new(seed, pop)
	var e = Econ.new()
	e.debug_checks = checks
	var why: String = e.charter(host.colony.econ_charter_input(), 0)
	_passive_state(e, host)
	return [e, host, why]

## These scenarios consign every unit and pay a synthetic payroll themselves: they were written against L2's stub
## state, so the real state (L4) stays passive here: the charter's public posts stay on the labour board at the charter
## wage, no public wages or benefits are paid, no public post is re-offered, and the state office keeps the stub
## colony's stock (L4 is tested in test_econ_l4*.gd). F7 (zero public wages and benefit, reserve = stock) did this
## until the real state re-offered its posts at the zeroed wage (_pub_posts, _pay_review) and labour's "a job paying ~0
## draws nobody" emptied them: the two labour scenarios then saw no quits from the low payer.
class PassiveGov extends "res://sim/econ/government.gd":
	func day_payroll_tax(_d: int) -> void:
		pass
	func day_close(_d: int) -> void:
		pass
	func hour(_h: int) -> void:
		pass

func _passive_state(e, _host = null) -> void:
	var real = e.gov
	var g = PassiveGov.new()
	g.bind(e)
	g.reset()
	g.from_dict(real.to_dict())
	var i: int = e._mods.find(real)
	if i >= 0:
		e._mods[i] = g
	e.gov = g

## Opens a firm of `kind` and returns its ledger account.
func _firm(e, kind: String) -> int:
	var fid: int = e.firms.create(kind, 0, DE.ACC_HH + DE.Cls.OWN)
	return DE.ACC_FIRM + fid

## Out good of a firm kind.
func _out(kind: String) -> int:
	return DE.good(String(DE.SECTORS[DE.sector(kind)].out))

## Keeps `target` units of g on offer from acct (consigns the difference). Returns units added.
func _top_up(e, acct: int, g: int, target: int) -> int:
	var x: int = target - e.market.offered(acct, g)
	if x > 0:
		e.market.supply_add(acct, g, x)
		return x
	return 0

## Units of consumer good id the whole population needs per day (meal goods: all meals from that good).
func _day_need(e, id: String) -> int:
	var pop: int = e.households.pop_total()
	if MEAL_V.has(id):
		return pop * 3 / int(MEAL_V[id]) + 1
	for row in DE.NEEDS:
		if (row.goods as Array).has(id):
			return pop * int(row.per_cap_mu) / 1000 + 1
	return 0

## Retail units households buy per day if every need is met (margin value / retail price).
func _retail_need(e) -> int:
	var v := 0
	for id in ["food", "shelter", "cloth", "household", "luxury", "leisure"]:
		v += _day_need(e, id) * int(e.market.price(DE.good(id)))
	return v * int(e.market.retail_bp) / DE.BP / maxi(1, int(e.market.price(DE.good("retail")))) + 1

## A seller account per consumer good + retail (_steady_hour keeps each topped up to days_x100 / 100 days of need).
func _steady_sellers(e) -> Dictionary:
	var by := {}
	for id in CONSUMER + ["retail"]:
		by[id] = _firm(e, "shop")
	return by

func _steady_hour(e, sellers: Dictionary, days_x100: int, skip: Array = []) -> void:
	for id in sellers:
		if skip.has(id):
			continue
		var need: int = _retail_need(e) if id == "retail" else _day_need(e, id)
		_top_up(e, int(sellers[id]), DE.good(id), need * days_x100 / 100)

## Synthetic payroll (firms/gov are stubs): the treasury pays each working class emp x market wage for the day.
func _payroll(e) -> void:
	for c in DE.WORK_CLS:
		var amt: int = e.households.emp(c) * e.labor.wage(c)
		if amt > 0:
			e.ledger.transfer(DE.ACC_GOV, DE.ACC_HH + c, amt, DE.Tag.WAGE_PUBLIC, DE.Cause.NONE)

func _news(e, kind: int, subject: int, from_seq: int = 0) -> Array:
	var out: Array = []
	for n in e.news.since(from_seq):
		if int(n.kind) == kind and int(n.subject) == subject:
			out.append(n)
	return out

func _run_day(e, host) -> void:
	for i in H:
		e.hour(host)

# --- 1. Money conservation through clearing --------------------------------------------------------------------------

func test_econ_market_money_conserved(t) -> void:
	var r := _new_econ(11, 3000)
	var e = r[0]
	var host = r[1]
	t.check(r[2] == "", "charter: %s" % r[2])
	t.check(e.apply_command(CE.set_tax(0, "sales", -1, 1000), host) == "", "sales tax command accepted")
	t.check(e.market.sales_tax_bp() == 1000, "sales tax now 1000 bp (%d)" % e.market.sales_tax_bp())
	var kinds := ["forager", "butcher", "bakery", "housing", "weaver", "workshop", "atelier", "tavern", "shop",
		"woodcutter", "sawmill", "farm", "mill", "ranch"]
	var accts: Array = []
	for k in kinds:
		accts.append(_firm(e, k))
	var ct: int = e.ledger.charter_total
	var lg = e.ledger
	var bad := 0
	var first_bad := ""
	var over := 0
	for hh in H * 5:
		if hh % H == 0:
			_payroll(e)
		for i in accts.size():
			var si := DE.sector(kinds[i])
			# Varying offers: some hours a good runs short, some hours it piles up.
			e.market.supply_add(accts[i], _out(kinds[i]), 5 + (hh * 7 + i * 13) % 160)
			for pair in DE.sector_inputs(si):
				e.market.bid(accts[i], int(pair[0]), 3 + (hh + i) % 40, DE.CAT_INPUT)
				e.market.take_filled(accts[i], int(pair[0]))
		var asks := [[DE.ACC_HH + DE.Cls.OWN, "luxury", 4], [DE.ACC_HH + DE.Cls.LAB, "bread", 60],
			[DE.ACC_HH + DE.Cls.SKL, "cloth", 9], [accts[10], "logs", 25], [accts[12], "wheat", 30]]
		for a in asks:
			var cat: int = DE.CAT_HOUSEHOLD if int(a[0]) < DE.ACC_HH + DE.CLS_COUNT else DE.CAT_INPUT
			var got: int = e.market.order(int(a[0]), DE.good(String(a[1])), int(a[2]), cat)
			if got < 0 or got > int(a[2]):
				over += 1
		e.market.bid(DE.ACC_GOV, DE.good("planks"), 30, DE.CAT_GOV)
		e.market.bid(DE.ACC_FOREIGN, DE.good("logs"), 15, DE.CAT_EXPORT)
		e.market.bid(DE.ACC_HH + DE.Cls.PRO, DE.good("stone"), 5, DE.CAT_CONSTRUCTION)   # empty class: bal 0
		e.hour(host)
		var why := ""
		var inv: Array = e.check_invariants()
		if not inv.is_empty():
			why = "invariants: %s" % str(inv[0])
		elif lg.money_supply() != ct:
			why = "money %d != charter %d" % [lg.money_supply(), ct]
		else:
			for c in DE.CLS_COUNT:
				if lg.bal(DE.ACC_HH + c) < 0:
					why = "household class %d below zero: %d" % [c, lg.bal(DE.ACC_HH + c)]
			for a in accts:
				if lg.bal(a) < 0:
					why = "firm acct %d below zero: %d" % [a, lg.bal(a)]
		if why != "":
			bad += 1
			if first_bad == "":
				first_bad = "h=%d %s" % [hh, why]
	t.check(bad == 0, "%d bad hours, first: %s" % [bad, first_bad])
	t.check(over == 0, "order() returned more than asked %d times" % over)
	t.check(e.inv_fail == 0, "hourly debug checks failed %d times (%s)" % [e.inv_fail, e.inv_first])
	var firm_cash := 0
	for a in accts:
		firm_cash += lg.bal(a)
	t.check(firm_cash > 0, "firms earned from sales (%d)" % firm_cash)
	t.check(lg.flow(DE.Tag.TAX_SALES, DE.PER_YEAR) > 0, "sales tax was collected (%d)" % lg.flow(DE.Tag.TAX_SALES, DE.PER_YEAR))
	t.check(lg.flow(DE.Tag.SALE_B2B, DE.PER_YEAR) > 0, "B2B bids cleared (%d)" % lg.flow(DE.Tag.SALE_B2B, DE.PER_YEAR))

# --- 2. No negative stock ------------------------------------------------------------------------------------------

func test_econ_market_no_negative_stock(t) -> void:
	var r := _new_econ(5, 1500)
	var e = r[0]
	var host = r[1]
	var m = e.market
	var fa := _firm(e, "forager")
	var fb := _firm(e, "forager")
	var bk := _firm(e, "bakery")
	var sh := _firm(e, "shop")
	var gf := DE.good("food")
	var gb := DE.good("bread")
	var gr := DE.good("retail")
	var cons := F.zeros(DE.G)
	var wd := F.zeros(DE.G)
	var sold := F.zeros(DE.G)
	var neg := ""
	var wbad := 0
	for day in 4:
		_payroll(e)
		for hr in H:
			var hh := day * H + hr
			var qa := 30 + (hh * 11) % 90
			var qb := 10 + (hh * 5) % 40
			m.supply_add(fa, gf, qa)
			m.supply_add(fb, gf, qb)
			m.supply_add(bk, gb, 15)
			m.supply_add(sh, gr, 300)
			cons[gf] += qa + qb
			cons[gb] += 15
			cons[gr] += 300
			# No-ops: zero / negative consignments and withdrawals, a seller withdrawing a good it never offered.
			m.supply_add(fa, gf, 0)
			m.supply_add(fa, gf, -7)
			if m.withdraw(fa, gb, 10) != 0 or m.withdraw(fa, gf, 0) != 0 or m.withdraw(fa, gf, -5) != 0:
				wbad += 1
			if hr % 6 == 5:
				var before: int = m.offered(fb, gf)
				var x: int = m.withdraw(fb, gf, 25)
				if x < 0 or x > before or x > 25 or m.offered(fb, gf) != before - x:
					wbad += 1
				wd[gf] += x
			e.hour(host)
			for g in DE.G:
				if m.supply(g) < 0 and neg == "":
					neg = "h=%d supply(%s) = %d" % [hh, DE.GOOD_IDS[g], m.supply(g)]
			for a in [fa, fb, bk, sh]:
				for g in [gf, gb, gr]:
					if m.offered(a, g) < 0 and neg == "":
						neg = "h=%d offered(%d, %s) = %d" % [hh, a, DE.GOOD_IDS[g], m.offered(a, g)]
			if m.offered(fa, gf) + m.offered(fb, gf) != m.supply(gf) and neg == "":
				neg = "h=%d food offers %d + %d != supply %d" % [hh, m.offered(fa, gf), m.offered(fb, gf), m.supply(gf)]
		for g in DE.G:
			sold[g] += m.sold_pd[g]
		# Services cannot be stored: unsold retail expires at the day end.
		if m.supply(gr) != 0 and neg == "":
			neg = "day %d: %d unsold retail units did not expire" % [day, m.supply(gr)]
	t.check(neg == "", "negative or inconsistent stock: %s" % neg)
	t.check(wbad == 0, "withdraw returned more than offered / no-op misbehaved %d times" % wbad)
	for g in [gf, gb, gr]:
		t.check(sold[g] >= 0 and sold[g] <= cons[g], "%s sold %d <= consigned %d" % [DE.GOOD_IDS[g], sold[g], cons[g]])
	for g in [gf, gb]:
		t.check(cons[g] == m.supply(g) + sold[g] + wd[g], "%s units: consigned %d == on offer %d + sold %d + withdrawn %d"
			% [DE.GOOD_IDS[g], cons[g], m.supply(g), sold[g], wd[g]])
	t.check(sold[gf] > 0 and sold[gr] > 0, "households bought food (%d) and retail (%d)" % [sold[gf], sold[gr]])
	var left: int = m.offered(fb, gf)
	t.check(m.withdraw(fb, gf, 1 << 40) == left and m.offered(fb, gf) == 0, "withdraw all returns exactly the offer (%d)" % left)

# --- 3. Price direction and daily step bounds ----------------------------------------------------------------------

func _step_ok(old: int, now: int, g: int) -> bool:
	var step: int = int(e_step(g))
	return now <= F.mulbp(old, DE.BP + step) and now >= F.mulbp(old, DE.BP - step)

func e_step(g: int) -> int:
	return int([150, 200, 200, 100][DE.GOOD_CHAIN[g]])

func test_econ_market_price_shortage_and_glut(t) -> void:
	# Shortage: nothing on offer, households keep demanding (paid daily).
	var r := _new_econ(3, 2000)
	var e = r[0]
	var host = r[1]
	var watch := ["food", "bread", "shelter", "cloth", "luxury", "leisure"]
	var prev: PackedInt64Array = e.market.prices.duplicate()
	var p0: PackedInt64Array = e.market.prices.duplicate()
	var bad := ""
	for day in 5:
		_payroll(e)
		_run_day(e, host)
		for g in DE.G:
			if not _step_ok(prev[g], e.market.price(g), g) and bad == "":
				bad = "day %d %s %d -> %d exceeds %d bp" % [day, DE.GOOD_IDS[g], prev[g], e.market.price(g), e_step(g)]
		for id in watch:
			var g := DE.good(id)
			if e.market.price(g) <= prev[g] and bad == "":
				bad = "day %d %s did not rise on shortage: %d -> %d" % [day, id, prev[g], e.market.price(g)]
		prev = e.market.prices.duplicate()
	t.check(bad == "", bad)
	var gf := DE.good("food")
	t.check(e.market.price(gf) > p0[gf], "food rose %d -> %d" % [p0[gf], e.market.price(gf)])
	var short_news := 0
	for n in _news(e, DE.NewsKind.PRICE_MOVE, gf):
		if int(n.cause) == DE.Cause.SHORTAGE or int(n.cause) == DE.Cause.DEMAND_UP:
			short_news += 1
	t.check(short_news > 0, "PRICE_MOVE food with SHORTAGE/DEMAND_UP logged (%s)" % str(_news(e, DE.NewsKind.PRICE_MOVE, gf)))
	var wp: Array = e.market.why_price(gf)
	t.check(not wp.is_empty() and int(wp[0].cause) in [DE.Cause.SHORTAGE, DE.Cause.DEMAND_UP], "why_price(food) top = shortage: %s" % str(wp))

	# Glut: a mountain of food on offer, far above COVER_TARGET_D days of sales.
	r = _new_econ(3, 2000)
	e = r[0]
	host = r[1]
	var fa := _firm(e, "forager")
	e.market.supply_add(fa, gf, 2000000)
	e.market.supply_add(_firm(e, "shop"), DE.good("retail"), 100000)
	var pf: int = e.market.price(gf)
	bad = ""
	for day in 4:
		_payroll(e)
		_run_day(e, host)
		var now: int = e.market.price(gf)
		if (now >= pf or not _step_ok(pf, now, gf)) and bad == "":
			bad = "day %d food %d -> %d (want a fall of at most %d bp)" % [day, pf, now, e_step(gf)]
		pf = now
	t.check(bad == "", bad)
	t.check(e.market._cover(gf) > 300, "food cover x100 %d above target" % e.market._cover(gf))
	var glut_news := 0
	for n in _news(e, DE.NewsKind.PRICE_MOVE, gf):
		if int(n.cause) == DE.Cause.GLUT:
			glut_news += 1
	t.check(glut_news > 0, "PRICE_MOVE food with GLUT logged (%s)" % str(_news(e, DE.NewsKind.PRICE_MOVE, gf)))
	wp = e.market.why_price(gf)
	t.check(not wp.is_empty() and int(wp[0].cause) == DE.Cause.GLUT, "why_price(food) top = glut: %s" % str(wp))

# --- 4. Needs waterfall and cheapest meal first ---------------------------------------------------------------------

## Cheapest consumer price per meal right now (mills).
func _meal_unit(e) -> int:
	var best := 1 << 40
	for id in MEAL_V:
		best = mini(best, (int(e.market.consumer_price(DE.good(id))) + int(MEAL_V[id]) - 1) / int(MEAL_V[id]))
	return best

## Full cost of class c's needs per day at consumer prices (cheapest meal).
func _full_need_cost(e, c: int) -> int:
	var pop: int = e.households.pop(c)
	var v: int = pop * 3 * _meal_unit(e)
	for row in DE.NEEDS:
		if bool(row.meals):
			continue
		v += pop * int(row.per_cap_mu) / 1000 * int(e.market.consumer_price(DE.good(String(row.goods[0]))))
	return v

func _sat(e, c: int, tier: int) -> int:
	return e.households.sat[c * DE.TIERS + tier - 1]

func test_econ_market_needs_waterfall(t) -> void:
	var LAB := DE.Cls.LAB
	# Tight: labourers start broke and earn 1.2 x their daily meal bill, paid hourly. Goods are plentiful.
	var r := _new_econ(9, 2000)
	var e = r[0]
	var host = r[1]
	var sellers := _steady_sellers(e)
	var lg = e.ledger
	lg.transfer(DE.ACC_HH + LAB, DE.ACC_GOV, lg.bal(DE.ACC_HH + LAB), DE.Tag.MISC, DE.Cause.NONE)
	t.check(lg.bal(DE.ACC_HH + LAB) == 0, "labourers drained")
	for hh in H * 7:
		_steady_hour(e, sellers, 200)
		var day_inc: int = e.households.pop(LAB) * 3 * _meal_unit(e) * 12 / 10
		lg.transfer(DE.ACC_GOV, DE.ACC_HH + LAB, day_inc / H, DE.Tag.WAGE_PUBLIC, DE.Cause.NONE)
		e.hour(host)
	var s := [0, _sat(e, LAB, 1), _sat(e, LAB, 2), _sat(e, LAB, 3), _sat(e, LAB, 4)]
	var msg := "tight sat t1..t4 = %d %d %d %d" % [s[1], s[2], s[3], s[4]]
	t.check(s[1] >= 9000, msg + ": meals funded first")
	t.check(s[2] < s[1] and s[2] <= 5000, msg + ": tier 2 only partly funded")
	t.check(s[3] <= 2000 and s[4] <= 2000, msg + ": tiers 3-4 go unfunded")
	t.check(s[2] >= s[3] and s[2] >= s[4], msg + ": tier 2 before tiers 3-4")

	# Ample: labourers earn 3 x their full needs bill; every tier is bought.
	r = _new_econ(9, 2000)
	e = r[0]
	host = r[1]
	sellers = _steady_sellers(e)
	lg = e.ledger
	for hh in H * 6:
		_steady_hour(e, sellers, 200)
		if hh % H == 0:
			lg.transfer(DE.ACC_GOV, DE.ACC_HH + LAB, _full_need_cost(e, LAB) * 3, DE.Tag.WAGE_PUBLIC, DE.Cause.NONE)
		e.hour(host)
	msg = "ample sat t1..t4 = %d %d %d %d" % [_sat(e, LAB, 1), _sat(e, LAB, 2), _sat(e, LAB, 3), _sat(e, LAB, 4)]
	for tier in range(1, 5):
		t.check(_sat(e, LAB, tier) >= 9000, msg + ": tier %d bought" % tier)

func test_econ_market_cheapest_meal_first(t) -> void:
	var r := _new_econ(4, 2000)
	var e = r[0]
	var host = r[1]
	var m = e.market
	var gf := DE.good("food")
	var gb := DE.good("bread")
	var gm := DE.good("meat")
	var sf := _firm(e, "forager")
	var sb := _firm(e, "bakery")
	var sm := _firm(e, "butcher")
	m.supply_add(_firm(e, "shop"), DE.good("retail"), 100000)
	# Charter prices per meal: food < bread < meat (else the scenario below means nothing).
	var pf: int = m.price(gf)
	var pb: int = m.price(gb)
	var pm: int = m.price(gm)
	t.check(pf * 3 < pb and pb * 2 < pm * 3, "per meal food %d < bread %d < meat %d" % [pf, pb / 3, pm / 2])
	# One hour: 100 food (short: ~250 meals wanted per hour), plenty of bread and meat.
	m.supply_add(sf, gf, 100)
	m.supply_add(sb, gb, 100000)
	m.supply_add(sm, gm, 100000)
	e.hour(host)
	t.check(m.offered(sf, gf) == 0, "cheapest (food) sold out first: %d left" % m.offered(sf, gf))
	t.check(m.offered(sb, gb) < 100000, "the rest of the meals went to the next cheapest (bread): %d left" % m.offered(sb, gb))
	t.check(m.offered(sm, gm) == 100000, "the dearest meal (meat) untouched: %d left" % m.offered(sm, gm))
	# Make meat the cheapest per meal (direct price poke): it is bought first and nothing else is.
	m.prices[gm] = pf  # 0.5 x food per meal
	m.supply_add(sf, gf, 100)
	var b0: int = m.offered(sb, gb)
	var m0: int = m.offered(sm, gm)
	e.hour(host)
	t.check(m.offered(sm, gm) < m0, "meat now cheapest per meal and bought: %d -> %d" % [m0, m.offered(sm, gm)])
	t.check(m.offered(sf, gf) == 100 and m.offered(sb, gb) == b0, "food (%d) and bread (%d -> %d) untouched"
		% [m.offered(sf, gf), b0, m.offered(sb, gb)])

# --- 5. Labour: wage-weighted hiring, quits, wages, layoffs --------------------------------------------------------

func test_econ_market_labor_hiring_and_wages(t) -> void:
	var LAB := DE.Cls.LAB
	# (a) Two employers want 600 labourers each; the unemployed pool is smaller. The high payer fills first.
	var r := _new_econ(21, 20000)
	var e = r[0]
	var host = r[1]
	var lb = e.labor
	var w0: int = lb.wage(LAB)
	var hi := _firm(e, "forager")
	var lo := _firm(e, "woodcutter")
	t.check(e.households.unemp(LAB) < 1200, "pool %d smaller than the 1200 vacancies" % e.households.unemp(LAB))
	lb.post(hi, LAB, 600, w0 * 3 / 2, DE.Cause.NONE)
	lb.post(lo, LAB, 600, w0 * 7 / 10, DE.Cause.NONE)
	_run_day(e, host)
	var nh: int = lb.workers_at(hi, LAB)
	var nl: int = lb.workers_at(lo, LAB)
	t.check(nh == 600 and nl < 600 and nh > nl, "high payer filled first: hi %d lo %d" % [nh, nl])
	t.check(lb.vacancies(LAB) > 0, "vacancies left (%d)" % lb.vacancies(LAB))
	var w1: int = lb.wage(LAB)
	t.check(w1 > w0 and w1 <= F.mulbp(w0, DE.BP + 100), "tight market raises the wage, <= 1 %%/day: %d -> %d" % [w0, w1])

	# (b) Quits: equal firms, then one pays 1.5 x, the other 0.6 x; the public sector soaks up the pool. The low payer
	# bleeds workers, the high payer keeps its own. Wages keep rising while vacancies exceed the unemployed.
	r = _new_econ(22, 20000)
	e = r[0]
	host = r[1]
	lb = e.labor
	w0 = lb.wage(LAB)
	hi = _firm(e, "forager")
	lo = _firm(e, "woodcutter")
	lb.post(hi, LAB, 300, 0, DE.Cause.NONE)
	lb.post(lo, LAB, 300, 0, DE.Cause.NONE)
	_run_day(e, host)
	t.check(lb.workers_at(hi, LAB) == 300 and lb.workers_at(lo, LAB) == 300, "both filled at the market wage: %d %d"
		% [lb.workers_at(hi, LAB), lb.workers_at(lo, LAB)])
	var w: int = lb.wage(LAB)
	lb.post(hi, LAB, 300, w * 3 / 2, DE.Cause.NONE)
	lb.post(lo, LAB, 300, w * 6 / 10, DE.Cause.NONE)
	lb.post(DE.ACC_GOV, LAB, lb.wanted_at(DE.ACC_GOV, LAB) + 3000, 0, DE.Cause.NONE)
	var bad := ""
	for day in 8:
		var wp: int = lb.wage(LAB)
		_run_day(e, host)
		var wn: int = lb.wage(LAB)
		if (wn <= wp or wn > F.mulbp(wp, DE.BP + 100)) and bad == "":
			bad = "day %d wage %d -> %d (tight: want a rise of at most 100 bp)" % [day, wp, wn]
	t.check(bad == "", bad)
	nh = lb.workers_at(hi, LAB)
	nl = lb.workers_at(lo, LAB)
	t.check(nh >= 299 and nl <= 290 and nl < nh, "low payer loses workers to quits: hi %d lo %d (both started at 300)" % [nh, nl])

	# (c) A big layoff: unemployment jumps, the LAYOFF news carries the cause given to post, and the slack market
	# lowers the wage slowly (sticky: only above 8 % unemployment, at most WAGE_DOWN_MAX_BP = 15 bp a day).
	r = _new_econ(23, 20000)
	e = r[0]
	host = r[1]
	lb = e.labor
	_run_day(e, host)
	var u0: int = e.indicator(DE.Ind.U_BP)
	var n: int = lb.workers_at(DE.ACC_GOV, LAB)
	var emp0: int = e.households.emp(LAB)
	var seq0: int = e.news.seq()
	lb.post(DE.ACC_GOV, LAB, 0, 0, DE.Cause.DEMAND_DOWN)
	t.check(n > 1000 and e.households.emp(LAB) == emp0 - n, "layoff of %d takes effect now (emp %d -> %d)" % [n, emp0, e.households.emp(LAB)])
	var wd0: int = lb.wage(LAB)
	_run_day(e, host)
	var u1: int = e.indicator(DE.Ind.U_BP)
	t.check(u1 > u0 + 3000, "unemployment jumps: %d -> %d bp" % [u0, u1])
	var lay := _news(e, DE.NewsKind.LAYOFF, LAB, seq0)
	t.check(lay.size() == 1 and int(lay[0].cause) == DE.Cause.DEMAND_DOWN and int(lay[0].a) == n,
		"LAYOFF news with cause DEMAND_DOWN and %d laid off: %s" % [n, str(lay)])
	bad = ""
	var wprev: int = lb.wage(LAB)
	t.check(wprev < wd0 and wprev >= F.mulbp(wd0, DE.BP - 15), "slack day 1 wage %d -> %d (fall <= 15 bp)" % [wd0, wprev])
	for day in 5:
		_run_day(e, host)
		var wn: int = lb.wage(LAB)
		if (wn >= wprev or wn < F.mulbp(wprev, DE.BP - 15)) and bad == "":
			bad = "slack day %d wage %d -> %d (want a fall of at most 15 bp)" % [day + 2, wprev, wn]
		wprev = wn
	t.check(bad == "", bad)

## Small employers must also lose workers when they underpay (the game's firms employ 2..~200).
func test_econ_market_small_employer_quits(t) -> void:
	var LAB := DE.Cls.LAB
	var r := _new_econ(24, 20000)
	var e = r[0]
	var host = r[1]
	var lb = e.labor
	var lo := _firm(e, "woodcutter")
	lb.post(lo, LAB, 50, 0, DE.Cause.NONE)
	_run_day(e, host)
	t.check(lb.workers_at(lo, LAB) == 50, "filled 50 (%d)" % lb.workers_at(lo, LAB))
	lb.post(lo, LAB, 50, lb.wage(LAB) / 2, DE.Cause.NONE)
	lb.post(DE.ACC_GOV, LAB, lb.wanted_at(DE.ACC_GOV, LAB) + 3000, 0, DE.Cause.NONE)
	for day in 10:
		_run_day(e, host)
	# Expected turnover 0.8 %/day x (1 + 3 x 0.5) = 2 %/day of 50 = 1 a day; any loss at all passes.
	t.check(lb.workers_at(lo, LAB) < 50, "a 50-worker firm paying half the market wage lost nobody in 10 days (%d)"
		% lb.workers_at(lo, LAB))

# --- 6. why() names the cause ----------------------------------------------------------------------------------------

func test_econ_market_why_names_cause(t) -> void:
	# Food supply cut to zero, then only a trickle (a fifth of the day's need) while demand continues: CPI and the food
	# price point at food, shortage. (Lane fs-econ-3: the CPI prices a good at its last household sale, so the trickle
	# is what lets the dearer food reach the CPI; a good nobody can buy is carried forward, not priced at its quote.)
	# Deposits drained; workers earn 95 % of their meal bill at the cheapest meal price, owners nothing, so no money
	# spills past meals into tiers 2-4 and no other basket good moves. Food is the only meal good on offer until the
	# cut; then bread (dearer per meal, outside the CPI basket) feeds people, so food stays wanted first and the
	# money still goes on meals. Retail is consigned at ~2 x the hour's demand (idle share under 20 %).
	var r := _new_econ(31, 2000)
	var e = r[0]
	var host = r[1]
	var lg = e.ledger
	var gf := DE.good("food")
	var gr := DE.good("retail")
	var sf := _firm(e, "forager")
	var sr := _firm(e, "shop")
	var sb := _firm(e, "bakery")
	for c in DE.CLS_COUNT:
		lg.transfer(DE.ACC_HH + c, DE.ACC_GOV, maxi(0, lg.bal(DE.ACC_HH + c)), DE.Tag.MISC, DE.Cause.NONE)
	var p_cut := 0
	for hh in H * 8:
		if hh == H * 3:
			p_cut = e.market.price(gf)
			e.market.withdraw(sf, gf, 1 << 40)
			t.check(e.market.supply(gf) == 0, "food cut to zero")
		var inc := 0
		for c in DE.WORK_CLS:
			var x: int = e.households.pop(c) * 3 * _meal_unit(e) / H * 95 / 100
			lg.transfer(DE.ACC_GOV, DE.ACC_HH + c, x, DE.Tag.WAGE_PUBLIC, DE.Cause.NONE)
			inc += x
		if hh < H * 3:
			_top_up(e, sf, gf, _day_need(e, "food"))
		else:
			_top_up(e, sb, DE.good("bread"), _day_need(e, "bread"))
			if hh > H * 3:
				e.market.supply_add(sf, gf, maxi(1, _day_need(e, "food") / 5 / H))
		var mult: int = DE.BP + e.market.retail_bp + e.market.sales_tax_bp()
		_top_up(e, sr, gr, 2 * inc * e.market.retail_bp / mult / maxi(1, e.market.price(gr)) + 1)
		e.hour(host)
	t.check(e.market.price(gf) > p_cut, "food rose after the cut: %d -> %d" % [p_cut, e.market.price(gf)])
	var wp: Array = e.market.why_price(gf)
	t.check(not wp.is_empty() and int(wp[0].cause) in [DE.Cause.SHORTAGE, DE.Cause.DEMAND_UP]
		and String(wp[0].evidence.term) == "shortage", "why_price(food): %s" % str(wp))
	var wc: Array = e.why(DE.Ind.CPI)
	t.check(not wc.is_empty() and String(wc[0].evidence.get("good", "")) == "food"
		and int(wc[0].cause) in [DE.Cause.SHORTAGE, DE.Cause.DEMAND_UP], "why(CPI) top = food shortage: %s" % str(wc))
	var resid := 0
	for it in wc:
		if int(it.cause) == DE.Cause.TAX:
			resid = int(it.pct_bp)
	t.check(absi(resid) <= 1000, "why(CPI) explains the CPI with its own prices (unexplained share %d bp): %s" % [resid, str(wc)])

	# A mass layoff by bankruptcy: why(U) names BANKRUPTCY first.
	r = _new_econ(32, 2000)
	e = r[0]
	host = r[1]
	_run_day(e, host)
	var n: int = e.labor.workers_at(DE.ACC_GOV, DE.Cls.LAB)
	e.labor.post(DE.ACC_GOV, DE.Cls.LAB, 0, 0, DE.Cause.BANKRUPTCY)
	_run_day(e, host)
	var wu: Array = e.why(DE.Ind.U_BP)
	t.check(not wu.is_empty() and int(wu[0].cause) == DE.Cause.BANKRUPTCY and int(wu[0].evidence.get("layoffs_week", 0)) == n,
		"why(U) top = bankruptcy layoffs of %d: %s" % [n, str(wu)])

# --- 6b. No dead ends for money (econ2-diag) ------------------------------------------------------------------------

## The cost anchor prices labour at the class wages the market actually pays: when the skilled premium is far above
## its base multiple, a skilled-heavy good's anchor follows it (an anchor at base multiples left the atelier selling
## under its payroll until its cash ran out).
func test_econ_market_cost_anchor_uses_class_wages(t) -> void:
	var r := _new_econ(5, 2000)
	var e = r[0]
	var host = r[1]
	t.check(r[2] == "", "charter: %s" % r[2])
	e.labor.wage_c[DE.Cls.SKL] = e.labor.wage(DE.Cls.LAB) * 4
	e.labor.wage_c[DE.Cls.PRO] = e.labor.wage(DE.Cls.LAB) * 6
	_run_day(e, host)
	var si := DE.sector("atelier")
	var g := _out("atelier")
	var now: int = Market.sector_wage_now(si, Market.class_wages(e)) / Market.upd(si)
	var base: int = DE.sector_wage(si, e.labor.wage(DE.Cls.LAB)) / Market.upd(si)
	t.check(e.market.anchor_lab[g] == now, "luxury labour anchor %d = class-wage cost %d" % [e.market.anchor_lab[g], now])
	t.check(now > base * 3 / 2, "class-wage cost %d well above the base-multiple cost %d" % [now, base])

## Spillover: with luxury sold out, the tier-4 share meant for it is spent on leisure (still on offer) instead of
## sitting in deposits.
func _tier4_run(skip_lux: bool) -> Array:
	var LAB := DE.Cls.LAB
	var r := _new_econ(9, 2000)
	var e = r[0]
	var host = r[1]
	var sellers := _steady_sellers(e)
	var lg = e.ledger
	var gl := DE.good("leisure")
	var gx := DE.good("luxury")
	var added := {gl: 0, gx: 0}
	var skip: Array = ["leisure", "luxury"]
	for hh in H * 4:
		_steady_hour(e, sellers, 200, skip)
		added[gl] += _top_up(e, int(sellers["leisure"]), gl, _day_need(e, "leisure") * 40)
		if not skip_lux:
			added[gx] += _top_up(e, int(sellers["luxury"]), gx, _day_need(e, "luxury") * 40)
		if hh % H == 0:
			lg.transfer(DE.ACC_GOV, DE.ACC_HH + LAB, _full_need_cost(e, LAB) * 3, DE.Tag.WAGE_PUBLIC, DE.Cause.NONE)
		e.hour(host)
	return [added[gl] - e.market.offered(int(sellers["leisure"]), gl), added[gx] - e.market.offered(int(sellers["luxury"]), gx),
		e.market.price(gl), e.market.price(gx)]

func test_econ_market_sold_out_tier4_spills_over(t) -> void:
	var a := _tier4_run(false)
	var b := _tier4_run(true)
	var msg := "leisure/luxury bought: luxury on offer %d/%d, luxury sold out %d/%d" % [a[0], a[1], b[0], b[1]]
	t.check(a[1] > 0, msg + ": luxury sells when on offer")
	t.check(b[1] == 0, msg + ": none when sold out")
	# Without the spillover, B's leisure is only its own first-pass share (no more than A's).
	var extra: int = (b[0] - a[0]) * int(b[2])
	var lux: int = a[1] * int(a[3])
	t.check(extra * 4 >= lux * 3, msg + ": at least 3/4 of the luxury money (%d) went to leisure (%d)" % [lux, extra])

# --- 7. Determinism and save/load (I4, I13) --------------------------------------------------------------------------

const DET_KINDS := ["forager", "forager", "bakery", "sawmill", "woodcutter", "shop", "housing", "weaver", "ranch"]

func _det_setup(seed: int) -> Array:
	var r := _new_econ(seed, 2500)
	var e = r[0]
	var accts: Array = []
	for k in DET_KINDS:
		accts.append(_firm(e, k))
	return [e, r[1], accts]

## Scripted, deterministic activity for econ hour hh (all of it through public module APIs).
func _det_hour(e, host, accts: Array, hh: int) -> void:
	var m = e.market
	if hh % H == 0:
		_payroll(e)
		for i in accts.size():
			e.labor.post(accts[i], i % DE.WORK_CLS, 10 + (hh / H + i) % 25, e.labor.wage(i % DE.WORK_CLS) * (8 + i % 5) / 10, DE.Cause.DEMAND_DOWN)
	for i in accts.size():
		var k: String = DET_KINDS[i]
		# accts[1] consigns a trickle of food that sells out every hour (zero offers live until the day-end compaction).
		var q := 4 if i == 1 else 20 + (hh * 7 + i * 3) % 60
		m.supply_add(accts[i], _out(k), q)
		for pair in DE.sector_inputs(DE.sector(k)):
			m.bid(accts[i], int(pair[0]), 5 + (hh + i) % 9, DE.CAT_INPUT)
			m.take_filled(accts[i], int(pair[0]))
	m.order(DE.ACC_HH + DE.Cls.LAB, DE.good("bread"), 3 + hh % 7, DE.CAT_HOUSEHOLD)
	m.bid(DE.ACC_GOV, DE.good("planks"), 12, DE.CAT_GOV)
	if hh == 50:
		e.apply_command(CE.set_tax(0, "sales", -1, 1500), host)
	if hh == 140:
		e.labor.post(DE.ACC_GOV, DE.Cls.SKL, e.labor.wanted_at(DE.ACC_GOV, DE.Cls.SKL) / 2, 0, DE.Cause.GOV_CUT)
	if hh % H == 13:
		m.withdraw(accts[0], DE.good("food"), 10)
	e.hour(host)

func _reload(e):
	var e2 = Econ.new()
	e2.from_dict(JSON.parse_string(JSON.stringify(e.to_dict())))
	_passive_state(e2)
	return e2

func test_econ_market_determinism_and_reload(t) -> void:
	var a := _det_setup(41)
	var b := _det_setup(41)
	var ha := [0, 0]
	var hb := [0, 0]
	for hh in H * 10:
		_det_hour(a[0], a[1], a[2], hh)
		_det_hour(b[0], b[1], b[2], hh)
		if hh == H * 5 - 1:
			ha[0] = a[0].state_hash()
			hb[0] = b[0].state_hash()
	ha[1] = a[0].state_hash()
	hb[1] = b[0].state_hash()
	t.check(ha[0] == hb[0] and ha[1] == hb[1], "same seed + script -> same hash at days 5 and 10 (%s vs %s)" % [str(ha), str(hb)])
	t.check(a[0].inv_fail == 0, "invariants held every hour (%s)" % a[0].inv_first)
	var other := _det_setup(42)
	for hh in H * 5:
		_det_hour(other[0], other[1], other[2], hh)
	t.check(other[0].state_hash() != ha[0], "a different seed differs")

	# Save/load at a day boundary (day 5), then continue: same hash as the unbroken run (I13).
	var c := _det_setup(41)
	for hh in H * 5:
		_det_hour(c[0], c[1], c[2], hh)
	var food := DE.good("food")
	var why0 := JSON.stringify(c[0].market.why_price(food))
	var c2 = _reload(c[0])
	t.check(c2.state_hash() == ha[0], "day-5 load -> same hash")
	t.check(JSON.stringify(c2.market.why_price(food)) == why0, "why_price(food) survives the load: %s vs %s"
		% [why0, JSON.stringify(c2.market.why_price(food))])
	for hh in range(H * 5, H * 10):
		_det_hour(c2, c[1], c[2], hh)
	t.check(c2.state_hash() == ha[1], "save/load at day 5 then continue -> same day-10 hash")

	# Save/load mid-day (hour 13 of day 5, sold-out offers still listed), then continue.
	var d := _det_setup(41)
	for hh in H * 5 + 13:
		_det_hour(d[0], d[1], d[2], hh)
	var h_mid: int = d[0].state_hash()
	var d2 = _reload(d[0])
	t.check(d2.state_hash() == h_mid, "mid-day load -> same hash (I13)")
	for hh in range(H * 5 + 13, H * 10):
		_det_hour(d2, d[1], d[2], hh)
	t.check(d2.state_hash() == ha[1], "save/load mid-day then continue -> same day-10 hash")

# --- 8. CPU per econ hour at 200 firms / 50k pop ---------------------------------------------------------------------

const Prof = preload("res://tools/econ_prof_rest.gd")

## Robust against a shared runner without hiding a regression: (1) the budgets (500 us worst tick, 1000 us hour average,
## the targets on an idle runner) scale with the runner's speed measured in the same run (Prof.calib_mix_us: a
## workload of the economy's kind, sampled before, every 48 hours and after the timed hours, median; never below the
## target); (2) the worst tick checked is the MEDIAN over the six timed days of each day's worst tick: the schedule
## repeats daily, so a slot that got slower is slow every day, while one preemption spike (519 us once on a full suite)
## hits one day. The 2nd-highest tick per slot over all days (rare ticks: quarter ends) must stay under twice the budget.
## The real state stays passive here as in
## the L2 scenarios (F7: no public wages or benefits; reserve = stock) so the money stock is conserved.
func test_econ_market_cpu_200_firms_50k(t) -> void:
	var r := _new_econ(51, 50000, false)
	var e = r[0]
	var host = r[1]
	for c in DE.CLS_COUNT:
		e.gov.pub_wage[c] = 0
	e.gov.benefit = 0
	for k in host.colony.stock.size():
		e.gov.reserve[k] = int(host.colony.stock[k])
	var m = e.market
	var lb = e.labor
	var accts := PackedInt64Array()
	var outs := PackedInt64Array()
	var ins: Array = []
	var jobs: Array = []
	for i in 200:
		var si: int = i % DE.SECTORS.size()
		accts.append(_firm(e, String(DE.SECTORS[si].kind)))
		outs.append(DE.good(String(DE.SECTORS[si].out)))
		ins.append(DE.sector_inputs(si))
		var mix: Array = DE.SECTORS[si].cls_bp
		var want := []
		for c in DE.WORK_CLS:
			want.append(int(DE.SECTORS[si].jobs) * 4 * int(mix[c]) / DE.BP)
		jobs.append(want)
	# Every slot (= one sim tick) is timed on its own: the hour's cost is their sum, the worst tick is the max.
	var samples := PackedInt64Array()
	var slot_max := F.zeros(DE.SLOTS)
	var slot_2nd := F.zeros(DE.SLOTS)     # second-highest sample: one OS preemption spike is not the slot's cost
	var slot_sum := F.zeros(DE.SLOTS)
	var worst_tick := 0
	var day_worst := PackedInt64Array()   # per timed day: its worst single tick
	var ct: int = e.ledger.charter_total
	const WARM := H * 2
	const HOURS := H * 8
	var cals := PackedInt64Array([Prof.calib_mix_us()])
	for hh in HOURS:
		if hh >= WARM and hh % 48 == 0:
			cals.append(Prof.calib_mix_us())
		if hh % H == 0:
			_payroll(e)
			for i in accts.size():
				for c in DE.WORK_CLS:
					lb.post(accts[i], c, int(jobs[i][c]), 0, DE.Cause.NONE)
					# Synthetic firm payroll out of sales (never below zero).
					e.ledger.pay_upto(accts[i], DE.ACC_HH + c, lb.workers_at(accts[i], c) * lb.wage(c), DE.Tag.WAGE, DE.Cause.NONE)
		for i in accts.size():
			m.supply_add(accts[i], outs[i], 40 + (hh + i) % 30)
			for pair in ins[i]:
				m.take_filled(accts[i], int(pair[0]))
				m.bid(accts[i], int(pair[0]), 20 + i % 15, DE.CAT_INPUT)
		var tot := 0
		for sl in DE.SLOTS:
			var t0 := Time.get_ticks_usec()
			e.run_next_slot(host)
			var dt := Time.get_ticks_usec() - t0
			tot += dt
			if hh >= WARM:
				if dt > slot_max[sl]:
					slot_2nd[sl] = slot_max[sl]
					slot_max[sl] = dt
				elif dt > slot_2nd[sl]:
					slot_2nd[sl] = dt
				slot_sum[sl] += dt
				if (hh - WARM) / H >= day_worst.size():
					day_worst.append(0)
				day_worst[(hh - WARM) / H] = maxi(day_worst[(hh - WARM) / H], dt)
		if hh >= WARM:
			samples.append(tot)
	cals.append(Prof.calib_mix_us())
	cals.sort()
	var cal: int = cals[cals.size() / 2]
	var tick_budget: int = Prof.scaled_budget(500, cal)
	var avg_budget: int = Prof.scaled_budget(1000, cal)
	var dw := day_worst.duplicate()
	dw.sort()
	var worst_med: int = dw[dw.size() / 2] if not dw.is_empty() else 0
	var s := samples.duplicate()
	s.sort()
	var avg := F.sum(s) / maxi(1, s.size())
	var p99: int = s[(s.size() - 1) * 99 / 100]
	var mx: int = s[s.size() - 1]
	var per_slot := ""
	for k in DE.SLOTS:
		worst_tick = maxi(worst_tick, slot_2nd[k])
		per_slot += " %d:%d/%d" % [k, slot_sum[k] / maxi(1, s.size()), slot_max[k]]
	print("PROFILE L2 avg_us=%d p99_us=%d max_us=%d worst_tick_us=%d (2nd-highest per slot; n=%d hours, 200 firms, pop %d) slot avg/max us:%s hash=%d" % [
		avg, p99, mx, worst_tick, s.size(), e.households.pop_total(), per_slot, e.state_hash()])
	print("PROFILE L2 worst tick per day %s median %d | calib_mix_us=%d (%d..%d) budgets: tick %d avg %d" % [day_worst, worst_med,
		cal, cals[0], cals[cals.size() - 1], tick_budget, avg_budget])
	# I1 with the real bank (L3 lends): the money stock = charter + loans + written-off loans (was "== charter", true
	# only while nothing lent).
	var i1: int = ct + int(e.ledger.loans_total) + int(e.ledger.written_off_total)
	t.check(e.check_invariants().is_empty() and e.ledger.money_supply() == i1, "invariants after the profile run: %s; money %d vs charter + loans + written off %d"
		% [str(e.check_invariants()), e.ledger.money_supply(), i1])
	t.check(e.ledger.flow(DE.Tag.SALE_B2B, DE.PER_YEAR) > 0 and e.ledger.flow(DE.Tag.SALE_CONSUMER, DE.PER_YEAR) > 0, "goods traded")
	t.check(avg < avg_budget, "econ hour avg %d us >= %d us budget (1000 us x runner calibration %d / %d; p99 %d, max %d)"
		% [avg, avg_budget, cal, Prof.CALIB_MIX_REF_US, p99, mx])
	t.check(worst_med < tick_budget, "worst single econ tick (median of the days' worst %s) %d us >= %d us budget (500 us x runner calibration %d / %d; slot avg/max:%s)"
		% [day_worst, worst_med, tick_budget, cal, Prof.CALIB_MIX_REF_US, per_slot])
	t.check(worst_tick < 2 * tick_budget, "no econ tick over %d us (2x the budget; 2nd-highest per slot): %d" % [2 * tick_budget, worst_tick])

# --- 9. Harness run with the real government: bond-financed deficits under the debt cap (tools/econ_sim.gd Synth) ------

const EconSim = preload("res://tools/econ_sim.gd")

## The harness drives the private side (Synth) while the real L4 government runs the treasury (Synth.REAL_GOV, frozen
## line F6: the stand-in _gov_day no longer runs). With a benefit far above revenue the charter treasury runs dry, the
## deficit is financed by bank bonds (the money stock rises by exactly the loans, I1), bond interest goes to the bank,
## and no bond takes the debt past the bank's 150 % of GDP stop. The stop binding, arrears and the crisis news are
## the real government's tests: test_econ_l4 debt_stop_and_restructuring, bank_refuses_arrears_with_cause_and_order,
## fin_crisis_once_per_episode.
func test_econ_market_synth_bonds_and_debt_cap(t) -> void:
	var host = Host.new(5, 2000, 12, 2000)
	var e = Econ.new()
	e.debug_checks = true
	t.check(e.charter(host.colony.econ_charter_input(), 0) == "", "charter")
	t.check(e.apply_command(CE.set_benefit(0, DE.WAGE_LAB_START * 20), host) == "", "benefit command accepted")
	t.check(EconSim.Synth.REAL_GOV, "the harness runs the real government (F6)")
	var syn = EconSim.Synth.new(e, 1)
	var lg = e.ledger
	var first_bond_h := -1
	var over := 0
	var over_msg := ""
	var bad_i1 := 0
	var interest := 0
	var max_bp := int(e.bank.GOV_DEBT_MAX_BP)
	for hh in H * 60:
		var d0: int = lg.loan(DE.ACC_GOV)
		var g0: int = e.bank.gdp_base()
		syn.before_hour(e)
		e.hour(host)
		syn.after_hour(e)
		var d1: int = lg.loan(DE.ACC_GOV)
		if d1 > d0:
			if first_bond_h < 0:
				first_bond_h = hh
			# The bank caps a new bond at the GDP it reads when it lends; the day close can lower GDP later in the
			# same hour, so the hour is judged against the higher of the GDP before and after it.
			var g: int = maxi(g0, int(e.bank.gdp_base()))
			if d1 > F.mulbp(g, max_bp):
				over += 1
				over_msg = "hour %d debt %d > %d bp of GDP %d (before %d, after %d)" % [hh, d1, max_bp, g, g0, e.bank.gdp_base()]
		if lg.money_supply() != lg.charter_total + lg.loans_total + lg.written_off_total:
			bad_i1 += 1
		if hh % H == 0:
			interest += lg.flow(DE.Tag.INTEREST_LOAN, DE.PER_PREV_DAY)
	t.check(first_bond_h > 0, "the deficit is financed by bonds (first issue at hour %d)" % first_bond_h)
	t.check(over == 0, "no hour adds bonds past %d bp of GDP (%d times; %s)" % [max_bp, over, over_msg])
	t.check(bad_i1 == 0 and e.inv_fail == 0, "I1 after every hour (%d bad, inv_fail %d %s)" % [bad_i1, e.inv_fail, e.inv_first])
	t.check(interest > 0, "bond interest paid to the bank (%d)" % interest)
