extends RefCounted
## v0.2.1 housing, lane v021-H1 (housing-plan.md §2, §4): families build houses for themselves, to sell and to let.
## Pure tests on the host stub with jobs on: in a 20-family colony with spare houses on the market (two landlords: one
## letting, one selling) and families of different means, renters and buyers appear within 10 days; the invariants
## (one owner, one tenant per house; no family holds more than 3 spares; registry agrees with the host) hold every
## day; a sale and a let move claims only (stock unchanged, ledger balanced); two runs hash equal and a save round
## trip keeps the hash; jobs off: no housing object, save key or canonical row. Auto-discovered.

const Defs = preload("res://sim/defs.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")
const Citizens = preload("res://sim/citizens/citizens.gd")
const HostStub = preload("res://sim/citizens/host_stub.gd")
const Housing = preload("res://sim/citizens/housing.gd")

const LOGS := Defs.Res.LOGS
const STONE := Defs.Res.STONE
const FAMILIES := 20

func _colony(seed: int, jobs: bool) -> Array:
	var fams: Array = []
	for i in FAMILIES:
		fams.append([2, 1 if i % 2 == 0 else 0, 1 if i % 5 == 0 else 0])
	var host = HostStub.new(seed, 1, {"families": fams})
	var cit = Citizens.new()
	cit.setup(host, seed, 1)
	host.attach(cit)
	if jobs:
		cit.jobs_switch_on(false)
	cit.form_landing(host.landing_groups())
	return [host, cit]

func _hash(cit) -> String:
	return JSON.stringify(cit.canonical()).sha256_text()

## A finished public home of `kind`, then owned by family h as a spare listed `mode`. Returns its bid (0 = refused).
func _spare(host, cit, h: int, kind: String, mode: int) -> int:
	var p: Vector2i = host.free_spot(kind, host.cit_center())
	var b: int = host.place_done(kind, p.x, p.y, 0)
	if b == 0:
		return 0
	cit._set_owner(b, h)
	return b if cit.hh.hs().claim_spare(cit, h, b, mode) else 0

## Goods enter stock and the family's claim (stock first, then the ledger; no levy).
func _give(host, cit, h: int, r: int, n: int) -> void:
	host.stock[r] += n
	cit.redeposit(h, r, n)                 # (credited in full: deposit() would charge the levy)

## The fixture market: family 1 lets a house and a shelter, family 2 sells a house; family 6 (rich in stone, no logs)
## can buy, family 7 holds a few days' rent. Returns the household ids.
func _market(host, cit) -> PackedInt32Array:
	var ids: PackedInt32Array = cit.hh.ids()
	var hs = cit.hh.hs()
	_spare(host, cit, ids[0], "house", Housing.Mode.RENT)
	_spare(host, cit, ids[0], "shelter", Housing.Mode.RENT)
	_spare(host, cit, ids[1], "house", Housing.Mode.SALE)
	var buyer: int = ids[5]
	cit.transfer(buyer, 0, LOGS, cit.held(buyer, LOGS))       # holds no logs: it cannot build its own home first
	_give(host, cit, buyer, STONE, Housing.price_for(cit, "house") / int(DC.BASE_VP[STONE]) + 20)
	_give(host, cit, ids[6], STONE, hs.rent_of(hs.houses()[0]) * 5 / int(DC.BASE_VP[STONE]) + 1)
	return ids

func _run_days(host, cit, from_tick: int, days: int, t = null, label := "") -> int:
	var tick := from_tick
	for d in days:
		for k in Defs.DAY_TICKS:
			host.step(tick)
			cit.step(tick)
			tick += 1
		if t != null and cit.hh.housing != null:
			var err: String = cit.hh.housing.check(cit)
			t.check(err == "", "%s day %d: housing invariant: %s" % [label, d + 1, err])
			var worst := 0
			for h in cit.hh.ids():
				worst = maxi(worst, cit.hh.housing.spares_of(h))
			t.check(worst <= Housing.MAX_SPARE, "%s day %d: a family holds %d spares" % [label, d + 1, worst])
			t.check(cit.check_ledger() == "", "%s day %d: ledger: %s" % [label, d + 1, cit.check_ledger()])
	return tick

func test_housing_renters_and_buyers_by_day_10(t) -> void:
	var col := _colony(31, true)
	var host = col[0]
	var cit = col[1]
	_market(host, cit)
	var hs = cit.hh.housing
	t.check(hs != null and hs.houses().size() == 3, "three spare houses on the market")
	t.check(hs.check(cit) == "", "fixture invariant: %s" % hs.check(cit))
	var t0 := Time.get_ticks_usec()
	_run_days(host, cit, 0, 10, t, "colony")
	var us: int = Time.get_ticks_usec() - t0
	var renters := 0
	for b in hs.houses():
		if hs.tenant_of(b) != 0:
			renters += 1
	print("CITHOUSE 10 days, %d families: sold %d, let %d (now %d tenants), evicted %d, housebuilder houses %d, spares %d; %d us/tick (citizens step, stub host incl.)"
		% [cit.hh.count(), hs.n_sold, hs.n_let, renters, hs.n_evicted, hs.n_spec, hs.houses().size(),
		us / (10 * Defs.DAY_TICKS)])
	t.check(hs.n_let >= 1, "a family rented a house by day 10 (let %d)" % hs.n_let)
	t.check(hs.n_sold >= 1, "a family bought a house by day 10 (sold %d)" % hs.n_sold)

func test_housing_sale_and_rent_move_claims_only(t) -> void:
	var col := _colony(32, true)
	var host = col[0]
	var cit = col[1]
	var ids := _market(host, cit)
	var hs = cit.hh.housing
	var stock0: Array = host.stock.duplicate()
	var day: int = int(host.cit_day())
	# sale: family 6 buys family 2's house
	var sb := -1
	for b in hs.houses():
		if hs.for_sale(b):
			sb = b
	var seller: int = hs.owner_of(sb)
	var pr: int = hs.price_of(sb)
	var w0: int = hs._wealth(cit, null, seller)
	t.check(hs._buy(cit, null, ids[5], hs._find(sb), day) == 1, "the buyer bought the house")
	t.check(int(host.cit_building(sb).get("own", 0)) == ids[5] and cit.hh.home[ids[5]] == sb, "it owns it and lives there")
	t.check(not hs.has_house(sb), "a sold house leaves the registry (it is the buyer's home now)")
	var w1: int = hs._wealth(cit, null, seller)
	var top := 0
	for v in DC.BASE_VP:
		top = maxi(top, int(v))
	t.check(w1 - w0 >= pr and w1 - w0 < pr + top, "the seller got the price (%d -> %d, price %d)" % [w0, w1, pr])
	# let: family 7 rents the cheapest let house, then pays a second day
	var rb := -1
	for b in hs.houses():
		if hs.for_rent(b) and (rb < 0 or hs.rent_of(b) < hs.rent_of(rb)):
			rb = b
	var landlord: int = hs.owner_of(rb)
	var l0: int = hs._wealth(cit, null, landlord)
	t.check(hs._let(cit, null, ids[6], hs._find(rb), day) == 1, "the renter moved in")
	t.check(hs.tenant_of(rb) == ids[6] and cit.hh.home[ids[6]] == rb and hs.rented_by(ids[6]) == rb, "tenant recorded")
	hs._settle_rent(cit, null, ids[6], day + 1)
	var l1: int = hs._wealth(cit, null, landlord)
	t.check(l1 - l0 >= 2 * hs.rent_of(rb), "two days' rent paid (%d -> %d, rent %d)" % [l0, l1, hs.rent_of(rb)])
	t.check(host.stock == stock0, "stock is unchanged by the sale and the rent")
	t.check(cit.check_ledger() == "", "ledger balanced: %s" % cit.check_ledger())
	t.check(hs.check(cit) == "", "invariant after sale and let: %s" % hs.check(cit))
	# a paying tenant cannot be unlisted; the tenant may buy the house it rents once it is for sale
	t.check(not hs.set_listing(cit, rb, Housing.Mode.NONE), "a let house cannot be taken off the market")
	t.check(hs.set_listing(cit, rb, Housing.Mode.SALE), "the landlord lists the let house for sale")
	_give(host, cit, ids[6], STONE, hs.price_of(rb) / int(DC.BASE_VP[STONE]) + 1)
	t.check(hs._buy(cit, null, ids[6], hs._find(rb), day + 1) == 1, "the tenant buys the house it rents")
	t.check(int(host.cit_building(rb).get("own", 0)) == ids[6] and cit.hh.home[ids[6]] == rb, "the tenant owns its home")
	t.check(hs.check(cit) == "", "invariant after the tenant bought: %s" % hs.check(cit))
	# no family holds more than MAX_SPARE spares
	var lim := 0
	for i in 5:
		if _spare(host, cit, ids[3], "shelter", Housing.Mode.RENT) != 0:
			lim += 1
	t.check(lim == Housing.MAX_SPARE and hs.spares_of(ids[3]) == Housing.MAX_SPARE, "spares capped at %d (got %d)" % [Housing.MAX_SPARE, lim])

func test_housing_eviction_after_missed_rent(t) -> void:
	var col := _colony(33, true)
	var host = col[0]
	var cit = col[1]
	var ids := _market(host, cit)
	var hs = cit.hh.housing
	var rb: int = hs.houses()[0]
	var day: int = int(host.cit_day())
	var poor: int = ids[9]
	for r in DC.RES:                                  # holds nothing at all
		cit.transfer(poor, 0, r, cit.held(poor, r))
	hs._let(cit, null, poor, hs._find(rb), day)       # moves in, misses the first day
	hs._settle_rent(cit, null, poor, day + 1)          # 2 missed: a day's notice
	t.check(hs.tenant_of(rb) == poor and hs.notice[hs._find(rb)] == day + 1, "notice after %d missed days" % Housing.MISS_NOTICE)
	hs._settle_rent(cit, null, poor, day + 2)
	t.check(hs.tenant_of(rb) == 0 and cit.hh.home[poor] == 0 and hs.n_evicted == 1, "the tenant left after the notice day")
	t.check(hs.check(cit) == "", "invariant after the eviction: %s" % hs.check(cit))

## Hook 2 helper: a housebuilder's finished house goes on the registry and the family keeps its home.
func test_housing_spec_hook_keeps_home(t) -> void:
	var col := _colony(36, true)
	var host = col[0]
	var cit = col[1]
	var h: int = cit.hh.ids()[3]
	if cit.hh.home[h] <= 0:                           # (no homes right after landing: it finishes a shelter first)
		var q: Vector2i = host.free_spot("shelter", host.cit_center())
		host.place_done("shelter", q.x, q.y, h)
	var home: int = cit.hh.home[h]
	t.check(home > 0, "family has a home")
	if home <= 0:
		return
	var hs = cit.hh.hs()
	var p: Vector2i = host.free_spot("house", host.cit_center())
	var b: int = host.place_done("house", p.x, p.y, 0)
	t.check(b > 0, "house placed")
	cit._set_owner(b, h)
	t.check(not hs.on_home_done(cit, h, b), "no spec plan: the hook declines")
	hs.plan_started(h, home, true)
	t.check(hs.on_home_done(cit, h, b), "spec plan: the hook takes the house")
	t.check(hs.has_house(b) and hs.owner_of(b) == h and cit.hh.home[h] == home and hs.n_spec == 1,
		"the house is a spare of the builder, which keeps its home")
	t.check(hs._pfind(h) < 0 and not hs.on_home_done(cit, h, b), "the plan is used once")
	t.check(hs.check(cit) == "", "invariant after the hook: %s" % hs.check(cit))

func test_housing_two_runs_equal_and_save_round_trip(t) -> void:
	var hashes: Array = []
	var last = null
	for run in 2:
		var col := _colony(34, true)
		_market(col[0], col[1])
		_run_days(col[0], col[1], 0, 2)
		hashes.append(_hash(col[1]))
		last = col
	t.check(hashes[0] == hashes[1], "two jobs-on runs hash equal")
	var host = last[0]
	var cit = last[1]
	var d: Dictionary = JSON.parse_string(JSON.stringify(cit.to_save()))
	t.check(JSON.stringify(d).contains("\"housing\""), "a jobs-on save with houses on the market has the housing key")
	t.check(JSON.stringify(cit.canonical()).contains("\"housing\""), "and the canonical housing row")
	var cit2 = Citizens.new()
	cit2.setup(host, 34, 1, d)
	t.check(_hash(cit2) == hashes[1], "the save round trip keeps the hash")
	t.check(cit2.hh.housing != null and cit2.hh.housing.check(cit2) == "", "the loaded registry holds its invariants")

func test_housing_jobs_off_untouched(t) -> void:
	var col := _colony(35, false)
	var host = col[0]
	var cit = col[1]
	_run_days(host, cit, 0, 1)
	t.check(cit.hh.housing == null, "jobs off: no housing object")
	var d: Dictionary = JSON.parse_string(JSON.stringify(cit.to_save()))
	t.check(not JSON.stringify(d).contains("\"housing\""), "jobs off: no housing save key")
	t.check(not JSON.stringify(cit.canonical()).contains("\"housing\""), "jobs off: no housing hash row")
	var cit2 = Citizens.new()
	cit2.setup(host, 35, 1, d)
	t.check(_hash(cit2) == _hash(cit), "jobs off: the save round trip keeps the hash")
