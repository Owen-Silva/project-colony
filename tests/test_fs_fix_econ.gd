extends RefCounted
## Lane fs-fix-econ (play-1216b bugs) on the 20-family citizens town of tests/test_econ_pay.gd, signed:
##  1. R7: a public build short of stone while stone is on offer at market: the state office buys it at market price
##     from the treasury, the stone lands in the public store, and the site gets built.

const Defs = preload("res://sim/defs.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const PayT = preload("res://tests/test_econ_pay.gd")
const Sandbox = preload("res://sim/sandbox.gd")
const Automation = preload("res://sim/automation.gd")
const CitT = preload("res://tests/test_citizens_charter.gd")
const BldgCrew = preload("res://ui/bldg_crew.gd")

const KIND := "barracks"     # 20 logs, 20 stone, 10 planks (run1b s7: "barracks not placed: short: stone 0/20")

func test_fsfix_public_build_buys_stone_on_offer(t) -> void:
	var s = PayT._town_signed()
	var c = s.colony
	var e = c.econ
	if e == null or not e.chartered() or e.cit_hand.is_empty():
		t.check(false, "the citizens town signs its charter")
		return
	var cost: Array = Defs.bdef(KIND).cost
	var stone := Defs.res_index("stone")
	var g: int = DE.good_of_res(stone)
	# R7's state: the public store holds no stone and the office's signing reserve names none
	c.stock_take(stone, int(c.cit.public_stock(stone)))
	e.gov.reserve[stone] = 0
	t.check(int(c.cit.public_stock(stone)) == 0, "the public store starts with no stone (%d)" % int(c.cit.public_stock(stone)))
	t.check(int(c.econ_build_want(stone)) >= int(cost[stone]),
		"the public works want at least one %s's stone on hand (want %d, cost %d)" % [KIND, int(c.econ_build_want(stone)), int(cost[stone])])
	# stone (and the barracks' other materials) on offer at market, from an outside seller
	var m = e.market
	for r in mini(cost.size(), Defs.RES_COUNT):
		var gr: int = DE.good_of_res(r)
		if int(cost[r]) > 0 and gr >= 0:
			m.supply_add(DE.ACC_FOREIGN, gr, int(cost[r]) * 3)
	# A full store first (this town's storage is full, as seed 7's was at 1213/1230): the office buys nothing it
	# cannot store, so no stone goes back on sale as the state's own offer to be bought again.
	print("FSFIX R7 storage free %d of %d" % [int(c.storage_free()), int(c.capacity())])
	if int(c.storage_free()) <= 0:
		var sup_full: int = int(m.supply(g))
		for _h in DE.HOURS_PER_DAY + 1:
			e.hour(s)
		t.check(int(m.supply(g)) == sup_full and int(m.offered(DE.ACC_GOV, g)) == 0,
			"a full store buys no stone (supply %d -> %d, state offer %d)" % [sup_full, int(m.supply(g)), int(m.offered(DE.ACC_GOV, g))])
	# room for it: the sandbox start town is stocked far past its storage, so goods leave until there is room for a
	# few barracks' worth: first what the barracks does not use (not food), then its materials above 3 barracks' worth
	# (never stone), then food
	var over: int = int(c.stock_total()) - int(c.capacity()) + int(cost[stone]) * 4
	for pass_k in 3:
		for r in Defs.RES_COUNT:
			if over <= 0 or r == stone:
				continue
			var mat: bool = r < cost.size() and int(cost[r]) > 0
			var can: int = int(c.stock[r])
			if pass_k == 0 and (mat or c.is_food(r)):
				continue
			if pass_k == 1:
				if not mat:
					continue
				can -= int(cost[r]) * 3
			if pass_k == 2 and (mat or not c.is_food(r)):
				continue
			if can > 0:
				over -= int(c.stock_take(r, mini(over, can)))
	print("FSFIX R7 room made: free %d, stock %s" % [int(c.storage_free()), str(c.stock)])
	t.check(int(c.storage_free()) >= int(cost[stone]), "a new storage makes room (%d free)" % int(c.storage_free()))
	var cash0: int = int(e.ledger.bal(DE.ACC_GOV))
	var offer0: int = int(m.supply(g))
	var ct = e.contracts
	print("FSFIX R7 before: want %d reserve %d econ_stock %d pending %d arrears %s gov_offered %d price %d h %d office_next %d chartered %s host %s" % [
		int(c.econ_build_want(stone)), int(e.gov.reserve[stone]), int(c.econ_stock(stone)),
		int(ct.state_pending(g)) if ct.has_method("state_pending") else -1, e.gov.in_arrears(),
		int(m.offered(DE.ACC_GOV, g)), int(m.price(g)), int(e.h), int(e.gov.office_next), c.cit.chartered,
		e.host() != null])
	print("FSFIX R7 probe: build_want %d bres %s g %d phase %d host_is_c %s" % [int(e.gov._build_want(e, c, stone)),
		str(e.gov._build_res()), g, int(e.phase_next), str(e._col.get_ref() == c) if e._col != null else "nobind"])
	for _h in DE.HOURS_PER_DAY + 1:
		e.hour(s)
		if _h < 4:
			print("FSFIX R7 hour %d: supply %d stock %d pending %d bq %d office_next %d phase %d" % [int(e.h), int(m.supply(g)),
				int(c.econ_stock(stone)), int(ct.state_pending(g)) if ct.has_method("state_pending") else -1,
				m.bq.size() / 4, int(e.gov.office_next), int(e.phase_next)])
	var pub: int = int(c.cit.public_stock(stone))
	var bought: int = offer0 - int(m.supply(g))
	t.check(pub >= int(cost[stone]), "a day later the state bought the stone on offer into the public store (%d of %d)" % [pub, int(cost[stone])])
	t.check(bought > 0 and bought <= offer0, "the stone came off the market (%d of %d sold)" % [bought, offer0])
	t.check(int(e.ledger.bal(DE.ACC_GOV)) < cash0, "the treasury paid for it (%d -> %d)" % [cash0, int(e.ledger.bal(DE.ACC_GOV))])
	var short := []
	for r in mini(cost.size(), Defs.RES_COUNT):
		if int(cost[r]) > int(c.cit.public_stock(r)):
			short.append("%s %d/%d" % [Defs.RES_IDS[r], int(c.cit.public_stock(r)), int(cost[r])])
	t.check(short.is_empty(), "the %s is no longer short of anything: %s" % [KIND, short])
	print("FSFIX R7 stone public %d bought %d of %d on offer, treasury %d -> %d, short %s" % [pub, bought, offer0, cash0,
		int(e.ledger.bal(DE.ACC_GOV)), short])
	# the public site gets its stone and is built
	var hp: Vector2i = Sandbox._spot(s, KIND, c.home)
	var bid: int = c.place_checked(KIND, hp.x, hp.y)
	t.check(bid != 0, "a public %s site is placed" % KIND)
	if bid == 0:
		return
	var b = c.building(bid)
	var steps := 0
	while steps < 12000 and not b.done:
		s.step()
		steps += 1
	t.check(int(b.get("own", 0)) == 0, "the %s is public" % KIND)
	t.check(b.done, "the public %s gets built (%d steps, stone delivered %d/%d)" % [KIND, steps,
		int(b.delivered[stone]) if not b.done else int(cost[stone]), int(cost[stone])])
	print("FSFIX R7 %s built=%s after %d steps" % [KIND, b.done, steps])

## #4 + #5: a firm's building in the signed town reads its firm's state (not "target reached"), and auto-assign leaves
## its head count to the firm sync.
func test_fsfix_firm_building_status_and_autoassign(t) -> void:
	var s = PayT._town_signed()
	var c = s.colony
	var e = c.econ
	var hst = c.cit_host
	var fb = null
	for row in e.handover_firms():
		var b = c.building(int(row[0]))
		if b != null and b.done and hst.firm_rests(b):
			fb = b
			break
	if fb == null:
		t.check(false, "the signed town has a resting firm building (handover rows %d)" % e.handover_firms().size())
		return
	var st: String = c.building_status(fb)
	t.check(st.begins_with("firm "), "the firm's %s reads its firm's state ('%s')" % [fb.kind, st])
	t.check(st != "target reached", "not 'target reached'")
	var w0 := int(fb.workers)
	c.auto_assign = true
	Automation.tick(c)
	t.check(int(fb.workers) == w0, "auto-assign leaves the firm's %s at %d (now %d)" % [fb.kind, w0, int(fb.workers)])
	print("FSFIX #4/#5 %s #%d status '%s' workers %d -> %d" % [fb.kind, int(fb.id), st, w0, int(fb.workers)])

## #2: Add crew on a public building (the panel's press: add_pick, then cit_post with "any") before the charter: the
## building's crew count goes up in the step the command applies and stays up.
func test_fsfix_add_crew_same_tick(t) -> void:
	var s = CitT._town(23)
	for _i in 300:
		s.step()
	var c = s.colony
	# Owen's own public buildings (finished, empty), as he places them: a research hut and a woodcutter
	for kind in ["research_hut", "woodcutter"]:
		var sp: Vector2i = Sandbox._spot(s, kind, c.home)
		var nid: int = c.place_checked(kind, sp.x, sp.y)
		if nid != 0:
			c.debug_complete(nid)
	s.step()
	var tried := 0
	for b in c.buildings:
		if tried >= 4 or not b.done or int(b.get("own", 0)) != 0:
			continue
		var cap := int(Defs.bdef(b.kind).get("cap", 0))
		if cap <= 0 or int(b.workers) >= cap:
			continue
		var p: Dictionary = BldgCrew.add_pick(s, int(b.id))
		var w0 := int(b.workers)
		var cmd := {"type": "cit_post", "aid": int(p.get("aid", 0)), "bid": int(b.id)}
		if bool(p.get("any", false)):
			cmd["any"] = true
		if int(p.get("aid", 0)) == 0:
			var h: Dictionary = BldgCrew.hire_pick(s)
			print("FSFIX #2 %s #%d no pick ('%s'), hire %s" % [b.kind, int(b.id), String(p.get("why", "")), h])
			continue
		tried += 1
		var why: String = CitT._send_why(s, cmd)
		var w1 := int(b.workers)
		var trace := [w1]
		for k in 600:
			s.step()
			if k in [0, 9, 59, 199, 599]:
				trace.append(int(b.workers))
		var a = c.agent(int(p.aid))
		print("FSFIX #2 %s #%d aid %d any %s why '%s' workers %d -> %d, then %s; a.b %d" % [b.kind, int(b.id), int(p.aid),
			bool(p.get("any", false)), why, w0, w1, trace, int(a.b) if a != null else -1])
		t.check(w1 == w0 + 1, "Add crew on %s: the crew goes %d -> %d in the step it applies (got %d, '%s')" % [b.kind, w0, w0 + 1, w1, why])
		t.check(int(trace[trace.size() - 1]) >= w0 + 1, "and stays (%s)" % [trace])
	t.check(tried > 0, "a public building took an Add crew")

## #2 after the charter: with no free crew member, Add crew takes one more works crew place (hire_pick -> cit_crew);
## the state hires an idle grown-up that tick (before: at the next sunrise) and the crew count goes up at once.
func test_fsfix_add_crew_after_charter(t) -> void:
	var s = PayT._town_signed()
	var c = s.colony
	# Every new game lands with jobs on (host_colony._land); this old fixture town predates them. Jobs off: the next test.
	c.cit_host.jobs_switch_on(true)
	var ids: Array = []
	for kind in ["woodcutter", "research_hut"]:
		var sp: Vector2i = Sandbox._spot(s, kind, c.home)
		var nid: int = c.place_checked(kind, sp.x, sp.y)
		if nid != 0:
			c.debug_complete(nid)
			ids.append(nid)
	s.step()
	var tried := 0
	for bid in ids:
		var b = c.building(int(bid))
		var p: Dictionary = BldgCrew.add_pick(s, int(bid))
		var cmd: Dictionary = {}
		if int(p.get("aid", 0)) != 0:
			cmd = {"type": "cit_post", "aid": int(p.aid), "bid": int(bid)}
			if bool(p.get("any", false)):
				cmd["any"] = true
		else:
			cmd = BldgCrew.hire_pick(s)
		var w0 := int(b.workers)
		var crew0: int = c.cit.crew_ids().size()
		if cmd.is_empty():
			print("FSFIX #2c %s no pick ('%s'), no hire (idle %d, crew %d)" % [b.kind, String(p.get("why", "")),
				c.cit_host.cit_idle_adults().size(), crew0])
			continue
		tried += 1
		var why: String = CitT._send_why(s, cmd)
		var w1 := int(b.workers)
		print("FSFIX #2c %s %s why '%s' workers %d -> %d crew %d -> %d places %d" % [b.kind, String(cmd.type), why, w0, w1,
			crew0, c.cit.crew_ids().size(), int(c.cit.crew_places())])
		t.check(w1 == w0 + 1, "Add crew on %s after the charter: the crew goes %d -> %d that step (got %d, %s '%s')" % [
			b.kind, w0, w0 + 1, w1, String(cmd.type), why])
	t.check(tried > 0, "a public building took an Add crew after the charter")
	# The no-free-crew branch itself: the panel's hire_pick (one more place) hires an idle grown-up that step.
	var h: Dictionary = BldgCrew.hire_pick(s)
	if h.is_empty():
		print("FSFIX #2h hire_pick empty (idle %d, money %s)" % [c.cit_host.cit_idle_adults().size(), str(c.cit.crew_money())])
	else:
		var n0: int = c.cit.crew_ids().size()
		var hw: String = CitT._send_why(s, h)
		var n1: int = c.cit.crew_ids().size()
		print("FSFIX #2h hire_pick slots %d why '%s' crew %d -> %d places %d" % [int(h.slots), hw, n0, n1, int(c.cit.crew_places())])
		# The state fills every open place that step (the crew may already have been under its places till sunrise).
		t.check(n1 > n0 and n1 == mini(int(c.cit.crew_places()), n0 + c.cit_host.cit_idle_adults().size() + n1 - n0),
			"one more works crew place after the charter is filled that step (crew %d -> %d of %d places, '%s')" % [
			n0, n1, int(c.cit.crew_places()), hw])

## Lane econ-food: the same with wage jobs off. No family weighs its work again after the charter, so the review call
## (_crew_call) hired nobody: the Works crew places control did nothing. The state hires idle grown-ups that step.
func test_fsfix_crew_places_after_charter_jobs_off(t) -> void:
	var s = PayT._town_signed()
	var c = s.colony
	var idle: int = c.cit_host.cit_idle_adults().size()
	var n0: int = c.cit.crew_ids().size()
	t.check(not c.cit.jobs_on and c.cit.chartered and idle > 0, "a signed town with wage jobs off and %d idle" % idle)
	var why: String = CitT._send_why(s, {"type": "cit_crew", "slots": int(c.cit.gov.crew_slots) + 2, "pay": int(c.cit.gov.crew_pay)})
	var n1: int = c.cit.crew_ids().size()
	var want: int = mini(int(c.cit.crew_places()), n0 + idle)
	print("FSFIX crew jobs off: idle %d crew %d -> %d places %d why '%s'" % [idle, n0, n1, int(c.cit.crew_places()), why])
	t.check(why == "" and n1 > n0 and n1 == want, "two more places are filled that step (crew %d -> %d, want %d, '%s')" % [n0, n1, want, why])

## Lane space-crew: the same town, and nobody presses anything. Crew members die of old age, and after the charter with
## wage jobs off nobody took their places: in a 100 day town the crew went from 50 to 7 with 58 people idle. Each day,
## after the pay, idle grown-ups take the open places; only as many as the public food can pay for two days.
func test_fsfix_crew_places_refill_each_day_jobs_off(t) -> void:
	var s = PayT._town_signed()
	var c = s.colony
	var cit = c.cit
	var idle: int = c.cit_host.cit_idle_adults().size()
	var n0: int = cit.crew_ids().size()
	t.check(not cit.jobs_on and cit.chartered and idle >= 2, "a signed town with wage jobs off and %d idle" % idle)
	cit.gov.crew_set = true
	cit.gov.crew_slots = n0 + 2
	cit.gov.crew_pay = 3
	s.step()
	t.check(cit.crew_ids().size() == n0, "nobody is hired in the middle of a day (crew %d, was %d)" % [cit.crew_ids().size(), n0])
	_crew_food(c, 0)
	_crew_sunrise(s)
	t.check(cit.crew_ids().size() == n0, "no public food: nobody new is hired (crew %d, was %d)" % [cit.crew_ids().size(), n0])
	_crew_food(c, n0 * 3 + (n0 + 1) * 3 * 2)       # that day's pay, then two days of pay for one more
	_crew_sunrise(s)
	t.check(cit.crew_ids().size() == n0 + 1, "food for one more: one is hired (crew %d, was %d)" % [cit.crew_ids().size(), n0])
	_crew_food(c, 5000)
	_crew_sunrise(s)
	var want: int = mini(int(cit.crew_places()), n0 + idle)
	t.check(cit.crew_ids().size() == want and want >= n0 + 2, "food enough: every open place is taken (crew %d, want %d)" % [cit.crew_ids().size(), want])
	cit.gov.crew_pay = 0
	cit.gov.crew_slots = want + 1
	_crew_sunrise(s)
	t.check(cit.crew_ids().size() == want, "no pay: nobody new is hired (crew %d, was %d)" % [cit.crew_ids().size(), want])

## The public store holds n meals of the first good people eat, and no other food.
static func _crew_food(c, n: int) -> void:
	for r in Defs.FOOD_EAT_ORDER:
		c.cit.pub[int(r)] = 0
	c.cit.pub[int(Defs.FOOD_EAT_ORDER[0])] = n

## The next step is the first of a day for the crew: pay, then hiring.
static func _crew_sunrise(s) -> void:
	s.colony.cit.gov.pay_day -= 1
	s.step()

## 3. A household meal purchase that moves money moves food: in the signed town every meal good the households buy in
## the market lands in storage as the families' own food (lane econ-owed; before, in the public store),
## div market units per host unit, the rest carried.
## The food firms' buildings rest (the firm is the one source of their goods).
func test_fsfix_meal_purchase_lands(t) -> void:
	var s = PayT._town_signed()
	var c = s.colony
	var e = c.econ
	if e == null or not e.chartered() or e.cit_hand.is_empty():
		t.check(false, "the citizens town signs its charter")
		return
	var hh = e.households
	e.sim = s                      # econ.host() is the colony only during a tick (hour binds sim); this test acts as one
	var div: int = hh._meal_div(e)
	e.sim = null
	t.check(div == 3, "3 market meal units are one colonist's unit (div %d)" % div)
	# Room for the meals: the sandbox start town is stocked past its storage (a full store buys no meals, as R7's
	# office buys no stone), so goods the town does not eat leave until there is room for a few days of meals.
	var over: int = int(c.stock_total()) - int(c.capacity()) + 400
	for r in Defs.RES_COUNT:
		if over > 0 and not c.is_food(r) and int(c.stock[r]) > 0:
			over -= int(c.stock_take(r, mini(over, int(c.stock[r]))))
	var sup := []
	for g in hh._meal_g:
		sup.append("%s %d" % [DE.GOOD_IDS[int(g)], int(e.market.supply(int(g)))])
	print("FSFIX #3 room %d, meal supply %s" % [int(c.storage_free()), sup])
	var bought := 0
	var landed := 0
	var paid := 0
	var bad := []
	for i in 48:
		for _j in 30:
			s.step()
		e.sim = s
		# The town's own hourly shopping (inside step) empties the young food firms' shelves, so this hour's test
		# purchase gets a few meals on offer from a firm (sold at market price; the seller is paid like any sale).
		if int(e.market.supply(int(hh._meal_g[0]))) < 20:
			e.market.supply_add(DE.ACC_FIRM + 0, int(hh._meal_g[0]), 20)
		var b0 := {}
		var k0: PackedInt64Array = hh.meal_carry.duplicate()
		var m0 := 0
		for cl in DE.CLS_COUNT:
			m0 += int(e.ledger.bal(DE.ACC_HH + cl))
		for k in hh._meal_g.size():
			var g: int = hh._meal_g[k]
			var r: int = DE.res_of(g)
			b0[k] = [int(e.market.hh_d[g]), int(c.stock[r]), int(c.cit.pub[r])]
		hh.consume_hour(i % DE.HOURS_PER_DAY)
		e.sim = null
		var m1 := 0
		for cl in DE.CLS_COUNT:
			m1 += int(e.ledger.bal(DE.ACC_HH + cl))
		var hour_units := 0
		for k in hh._meal_g.size():
			var g: int = hh._meal_g[k]
			var r: int = DE.res_of(g)
			var u: int = int(e.market.hh_d[g]) - int(b0[k][0])
			var ds: int = int(c.stock[r]) - int(b0[k][1])
			var dp: int = int(c.cit.pub[r]) - int(b0[k][2])
			bought += u
			landed += ds
			hour_units += u
			if ds * div + int(hh.meal_carry[k]) - int(k0[k]) != u or dp != 0:     # lane econ-owed: the families' own
				bad.append("h%d %s bought %d landed %d pub +%d carry %d->%d" % [i, Defs.RES_NAMES[r], u, ds, dp, k0[k], hh.meal_carry[k]])
		if hour_units > 0:
			paid += m0 - m1
	print("FSFIX #3 meals bought %d market units, landed %d host units, households paid %d, carry %s" % [bought, landed, paid, hh.meal_carry])
	t.check(bad.is_empty(), "every meal unit bought lands (div x landed + carry change = bought): %s" % [bad.slice(0, 4)])
	t.check(bought > 0 and landed > 0 and paid > 0, "the households bought meals, paid for them and the food landed (%d units, %d landed, %d paid)" % [bought, landed, paid])
	var food_firm := 0
	for row in e.handover_firms():
		var b = c.building(int(row[0]))
		if b != null and b.done and String(b.kind) in ["farm", "forager", "ranch", "mill", "bakery"]:
			food_firm += 1
			t.check(c.cit_host.firm_rests(b), "a %s firm building rests (its firm is the one source)" % b.kind)
	print("FSFIX #3 food firm buildings %d" % food_firm)
