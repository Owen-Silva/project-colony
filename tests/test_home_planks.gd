extends RefCounted
## Lane home-planks: a family's home grows with what the public store can spare. Everything company sites still waited for
## was held back from it (1,300 to 4,500 planks beside a store of 250), though companies only buy on the market and the
## state office sells nothing under its own number (Government.office_above). Now their claim ends at what it could sell.

const Defs = preload("res://sim/defs.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const Levels = preload("res://sim/levels.gd")
const HomeGrowth = preload("res://sim/citizens/home_growth.gd")
const BrickT = preload("res://tests/test_bricks.gd")
const FirstT = preload("res://tests/test_brick_first.gd")
const CapT = preload("res://tests/test_reserve_cap.gd")
const GrowT = preload("res://tests/test_cit_home_growth.gd")
const R = Defs.Res
const WAITS := 3000

## A new company with money that builds a shop and still waits for these goods, [[good, units] ...]: the project's number.
static func _company_site(e, goods: Array) -> int:
	var fid: int = e.firms.create("shop", -1, DE.ACC_HH + DE.Cls.OWN)
	var acct: int = DE.ACC_FIRM + fid
	e.ledger.transfer(DE.ACC_GOV, acct, int(e.ledger.bal(DE.ACC_GOV)) / 2, DE.Tag.EQUITY_IN, DE.Cause.POLICY)
	var pid: int = e.construction.post(acct, "shop", -1, 5000, goods)
	e.firms.start_project(fid, pid, 1, DE.Cause.POLICY, 0)
	e.construction.approve(pid, true)
	return pid

## The number the state office sells down to, written out here once more on purpose.
static func _sells_to(c, r: int) -> int:
	c.cit_host._need_tick = -1
	return maxi(int(c.econ.gov.reserve[r]), int(c.cit_host.build_want(r)))

static func _step_goods() -> Array:
	var out: Array = []
	var step: Array = Levels.step_cost("shelter", 1)
	for r in step.size():
		if int(step[r]) > 0:
			out.append(r)
	return out

## [units the office had on sale at most, units that reached the site] in two days beside a store of `more` past the number.
func _two_days(t, more: int) -> Array:
	var s = BrickT._asking()
	var c = s.colony
	var e = c.econ
	var r: int = R.PLANKS
	var g: int = DE.good_of_res(r)
	CapT._room(c)
	CapT._signed_with(c, r, 400)
	e.gov.arrears_on = 0
	e.market.withdraw(DE.ACC_GOV, g, 1000000)
	e.market.prices[g] = maxi(int(e.market.prices[g]), int(e.market.ref_cost[g]) * 2)
	var pid := _company_site(e, [[g, WAITS]])
	FirstT._hold(c, r, _sells_to(c, r) + more)
	var most := 0
	for i in 2 * Defs.DAY_TICKS:
		if more <= 0 and int(c.cit.pub[r]) > _sells_to(c, r) + more:
			FirstT._hold(c, r, _sells_to(c, r) + more)       # (the town's own sawmill adds to it)
		s.step()
		most = maxi(most, int(e.market.offered(DE.ACC_GOV, g)))
	var p: Dictionary = e.construction.status(pid)
	t.check(not p.is_empty() and (p.state == "queued" or p.state == "active"), "setup: the site is still open (%s)" % p.get("state", "gone"))
	t.check(int(e.market.dem_cat[g * DE.CAT_COUNT + DE.CAT_CONSTRUCTION]) + int(e.market.dcat_d[g * DE.CAT_COUNT + DE.CAT_CONSTRUCTION]) > 0,
		"setup: it asks the market for planks")
	print("HOMEPLANKS store %+d past %d: on sale at most %d, site %s, store now %d, price %d ref %d" % [more, _sells_to(c, r), most, p.get("mats"),
		c.cit.pub[r], e.market.prices[g], e.market.ref_cost[g]])
	return [most, int(p.mats[0][2]) if not p.is_empty() else -1]

## The reading the rule rests on.
func test_homepl_office_sells_nothing_under_its_number(t) -> void:
	for more: int in [0, -100]:
		var got := _two_days(t, more)
		t.check(int(got[0]) == 0, "%+d past the number: the state offers a waiting company nothing (%d)" % [more, got[0]])

func test_homepl_office_sells_above_it(t) -> void:
	var got := _two_days(t, 600)
	t.check(int(got[0]) > 0 and int(got[1]) > 0, "600 past the number: the state offers (%d) and the site gets planks (%d)" % got)

## What stays for company sites, good by good: nothing waits, less waits than the office could sell, more waits than that.
## (Lane firm-goods: up to a tenth past its number the office sells nothing, so nothing stays. This test had 1 and 250
## units stay there, for companies that never got them.)
func test_homepl_claim(t) -> void:
	var p: Array = GrowT.new()._real(400)
	var c = p[0].colony
	var e = c.econ
	var h = c.cit_host
	var r: int = R.PLANKS
	CapT._room(c)
	var had := {r: 0}
	FirstT._hold(c, r, 100000)
	h._less_company_sites(e, had)
	var first: int = -int(had[r])                    # what the town's own companies wait for already
	_company_site(e, [[DE.good_of_res(r), WAITS]])
	for rsv: int in [0, 700]:
		for own: bool in [false, true]:
			CapT._signed_with(c, r, rsv)
			if own:
				CapT._player(t, c, r, rsv)
			var to := _sells_to(c, r)
			for row in [[-to, 0], [-1, 0], [0, 0], [1, 0], [to / 10, 0], [to / 10 + 1, to / 10 + 1], [first + WAITS, first + WAITS], [first + WAITS + 500, first + WAITS]]:
				FirstT._hold(c, r, to + int(row[0]))
				var spare := {r: 0}
				h._less_company_sites(e, spare)
				t.check(-int(spare[r]) == int(row[1]), "reserve %d%s, store %+d past %d: %d stay for companies, wanted %d" % [rsv,
					" (the player's)" if own else "", row[0], to, -int(spare[r]), row[1]])

## 330 in store, a number of 300: the office sells none of the 30, so the homes leave none of them.
func test_homepl_band(t) -> void:
	var s = BrickT._asking()
	var c = s.colony
	var e = c.econ
	var r: int = R.PLANKS
	var g: int = DE.good_of_res(r)
	CapT._room(c)
	e.gov.arrears_on = 0
	e.market.withdraw(DE.ACC_GOV, g, 1000000)
	e.market.prices[g] = maxi(int(e.market.prices[g]), int(e.market.ref_cost[g]) * 2)
	_company_site(e, [[g, WAITS]])
	CapT._player(t, c, r, 300)
	t.check(_sells_to(c, r) == 300, "setup: its number is %d" % _sells_to(c, r))
	for row in [[330, 0], [331, 31]]:
		FirstT._hold(c, r, row[0])
		t.check(int(e.gov.office_above(e, c, r)) == int(row[1]), "%d in store: companies can be sold %d of it, wanted %d" % [row[0], e.gov.office_above(e, c, r), row[1]])
		e.gov._state_office(e, c, r)
		if int(row[1]) == 0:
			t.check(int(e.market.offered(DE.ACC_GOV, g)) == 0, "and the office offers none: %d" % e.market.offered(DE.ACC_GOV, g))

## The home itself, with a company site that waits for far more than there is.
func test_homepl_home_grows(t) -> void:
	var p: Array = GrowT.new()._real(400)
	var s = p[0]
	var c = s.colony
	var h = c.cit_host
	var e = c.econ
	s.step()
	for k in DE.WORK_CLS:
		e.ledger.transfer(DE.ACC_GOV, DE.ACC_HH + k, int(e.ledger.bal(DE.ACC_GOV)) / 4, DE.Tag.BENEFIT, DE.Cause.POP_GROWTH)
	var goods := _step_goods()
	var step: Array = Levels.step_cost("shelter", 1)
	var wants: Array = []
	for r in goods:
		wants.append([DE.good_of_res(r), WAITS])
	_company_site(e, wants)
	# [reserve, set by the player, units past what must stay (-1 = one short of the step), does the home grow]
	# (The player's 700: the town's own workshops keep 112 more, so with the step's 30 the store is past 770 and the office
	# sells: the home waits. His 5000: the same 142 lie inside the office's tenth, it sells none, the home grows.)
	for row in [[5000, false, -1, false], [5000, false, 0, true], [700, true, 0, false], [5000, true, -1, false], [5000, true, 0, true],
			[5000, true, 500, false], [700, true, WAITS * 2, true]]:
		var note: Array = []
		for r in goods:
			if bool(row[1]):
				CapT._player(t, c, r, int(row[0]))
			else:
				CapT._signed_with(c, r, int(row[0]))
			h._need_tick = -1
			var use := {r: 0}
			h._less_own_use(use)
			var stays: int = int(h._state_keep(r)) + int(h._site_need(0, r)) - int(use[r])
			FirstT._hold(c, r, stays + int(step[r]) + int(row[2]))
			note.append("%s %d stay, %d there" % [Defs.RES_IDS[r], stays, c.cit.pub[r]])
		var offer: Array = h.cit_growth_offer()
		HomeGrowth.day(c.cit, [c.agents.size(), PackedInt32Array([p[1]])])
		var up: bool = c.building(p[2]).has("up")
		print("HOMEPLANKS home, reserve %s: %s, to spare %s, grows %s" % [row, note, offer[1], up])
		t.check(up == bool(row[3]), "reserve %d%s, %+d: the home %s" % [row[0], " (the player's)" if row[1] else "", row[2], "grows" if up else "stays"])
		if up:
			Levels.cancel_upgrade(c, c.building(p[2]))
			h._need_tick = -1

## No reserve: while companies wait for less than the office could sell, every unit they wait for stays, as before.
func test_homepl_no_reserve(t) -> void:
	var p: Array = GrowT.new()._real(400)
	var c = p[0].colony
	var h = c.cit_host
	var e = c.econ
	p[0].step()
	var goods := _step_goods()
	var wants: Array = []
	for r in goods:
		wants.append([DE.good_of_res(r), 200])
	_company_site(e, wants)
	for r in goods:
		CapT._signed_with(c, r, 0)
		FirstT._hold(c, r, 20000)
	var offer: Dictionary = h.cit_growth_offer()[1]
	for r in goods:
		var waits := 0
		for q in e.construction.projects:
			if q.state == "queued" or q.state == "active":
				for m in q.mats:
					waits += maxi(0, int(m[1]) - int(m[2])) if int(m[0]) == DE.good_of_res(r) else 0
		var use := {r: 0}
		h._less_own_use(use)
		var before: int = 20000 - int(h._site_need(0, r)) - waits + int(use[r])
		t.check(waits >= 200 and int(offer.get(r, -1)) == before, "%s: %d wait, %d to spare, as before %d" % [Defs.RES_IDS[r], waits, offer.get(r, -1), before])
