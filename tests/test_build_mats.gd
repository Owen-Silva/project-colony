extends RefCounted
## Lane build-mats: a town short of planks and cut stone gets out of it. A big town may open more than four quarries, a
## site asks only for what its people use soon, a maker of a short building material starts at level 1, and a founding
## crew is hired when there is something to build with. Auto-discovered by run_tests.gd.

const DE = preload("res://sim/econ/defs_econ.gd")
const Con = preload("res://sim/econ/construction.gd")
const Ent = preload("res://sim/econ/entry.gd")
const F = preload("res://sim/econ/fixed.gd")
const EL = preload("res://tests/test_econ_levels.gd")

const H := DE.HOURS_PER_DAY
const OWN := DE.ACC_HH + DE.Cls.OWN

## A stub town with no builder company at work: [econ, host].
static func _new(seed: int, pop: int = 2000) -> Array:
	var r: Array = EL.new()._new_econ(seed, pop)
	var fm = r[0].firms
	for f in fm.n:
		if fm.kind[f] == DE.sector("builder") and fm.status[f] == DE.FS_ACTIVE:
			fm.status[f] = DE.FS_BUILDING
	fm._dirty = true
	return r

## A founded company with money and a site of its own that needs `planks` planks and `work` builder-hours: [fid, project].
static func _founder(e, cell: int, planks: int, work: int) -> Array:
	var f: int = e.firms.create("sawmill", cell, OWN)
	e.ledger.transfer(OWN, DE.ACC_FIRM + f, e.construction.cost_estimate("sawmill", 1) * 4, DE.Tag.EQUITY_IN, DE.Cause.NONE)
	var pid: int = e.construction.post(DE.ACC_FIRM + f, "sawmill", cell, work, [[DE.good("planks"), planks]])
	e.firms.start_project(f, pid, 1, DE.Cause.DEMAND_UP, e.construction.cost_estimate("sawmill", 1))
	return [f, e.construction._find(pid)]

## One founding step in which only sector si may enter, its good short and `makers` companies already making it.
static func _one_round(e, si: int, makers: int) -> int:
	var en = e.entry
	var ns := DE.SECTORS.size()
	var fm = e.firms
	en.blocked = F.zeros(ns)
	en.blocked.fill(1)
	en.blocked[si] = 0
	for a: String in ["_left", "_chosen", "_prod_n", "_build_n", "_pipe", "_idle", "_drv", "roi", "_unstaffed"]:
		en.set(a, F.zeros(ns))
	en._left[si] = 1000
	en._drv[si] = 1
	en._prod_n[si] = makers
	en._wtp = F.zeros(DE.G)
	en._in_units = PackedInt64Array()
	en._crew_px = 0
	en._wmx = F.zeros(ns)
	for s in ns:
		en._wmx[s] = en._wage_mix(e, s)
	en._pool = e.ledger.bal(OWN)
	en._tax = 0
	en._bk = 0
	en._bsi = DE.sector("builder")
	en._ent = 0
	en._others = 0
	en._rnd = 0
	en._guard = 0
	e.market.short_bp[fm.s_g[si]] = 8000
	var before := _count(fm, si)
	en._round(e)
	return _count(fm, si) - before

static func _count(fm, si: int) -> int:
	var k := 0
	for f in fm.n:
		if fm.kind[f] == si and fm.status[f] != DE.FS_FREE:
			k += 1
	return k

## bp of every material of project p is on site.
static func _supply(e, p: Dictionary, bp: int) -> void:
	for mt in p.mats:
		mt[2] = int(mt[1]) * bp / DE.BP
	p.materials_bp = e.construction._mat_calc(p)

## Posts company f offers now.
static func _posts(fm, f: int) -> int:
	var k := 0
	for c in DE.WORK_CLS:
		k += fm.want_c[f * DE.CLS_COUNT + c]
	return k

func test_build_mats_fifth_quarry(t) -> void:
	var si := DE.sector("quarry")
	var big: Array = _new(21, 2000)
	t.check(_one_round(big[0], si, 3) == 1, "a town of 2000: the fourth quarry opens")
	big = _new(21, 2000)
	t.check(_one_round(big[0], si, 4) == 1, "a town of 2000 short of stone: the fifth quarry opens")
	var top: int = big[0].households.pop_total() / Ent.DEPOSIT_PEOPLE
	t.check(int(big[0].entry._site(big[0], si, top)) == -2, "but no more than one per %d people (%d)" % [Ent.DEPOSIT_PEOPLE, top])
	var small: Array = _new(21, 300)
	t.check(int(small[0].entry._site(small[0], si, 3)) != -2, "a small town: four, as before")
	t.check(int(small[0].entry._site(small[0], si, 4)) == -2, "and no fifth")

func test_build_mats_site_asks_for_what_it_uses_soon(t) -> void:
	var r := _new(22)
	var e = r[0]
	var big: Dictionary = _founder(e, 40, 200, 900)[1]
	var near: Dictionary = _founder(e, 44, 205, 900)[1]
	near.mats[0][2] = 200
	near.materials_bp = e.construction._mat_calc(near)
	for p: Dictionary in [big, near]:
		e.construction._materials(e, p, int(p.owner), e.h)
	var ask: int = big.mats[0][3]
	t.check(int(near.mats[0][3]) == 5, "5 missing: it asks for all 5 (%d)" % int(near.mats[0][3]))
	var use: int = 200 * int(big.crew) * Con.CREW_H_PER_DAY * Con.MAT_AHEAD_D / 900
	t.check(ask >= use and ask <= use + 1 and ask < 200, "200 missing: it asks for %d days of its crew of %d (%d, uses %d)" % [
		Con.MAT_AHEAD_D, int(big.crew), ask, use])
	big.mats[0][2] = ask
	big.mats[0][3] = 0
	e.construction._materials(e, big, int(big.owner), e.h)
	t.check(int(big.mats[0][3]) == 0, "those on site and nothing built yet: it asks for no more")
	big.done_mh = 450 * 1000
	e.construction._materials(e, big, int(big.owner), e.h)
	t.check(int(big.mats[0][3]) > 0, "half built: it asks again (%d)" % int(big.mats[0][3]))
	big.mats[0][2] = 200 - Con.MAT_SMALL
	big.mats[0][3] = 0
	big.done_mh = 0
	e.construction._materials(e, big, int(big.owner), e.h)
	t.check(int(big.mats[0][3]) == Con.MAT_SMALL, "the last few: all of them (%d)" % int(big.mats[0][3]))

func test_build_mats_nearly_done_site_first(t) -> void:
	var r := _new(23)
	var e = r[0]
	var big: Dictionary = _founder(e, 40, 200, 900)[1]
	var near: Dictionary = _founder(e, 44, 205, 900)[1]
	near.mats[0][2] = 200
	near.materials_bp = e.construction._mat_calc(near)
	near.done_mh = 850 * 1000
	for i in 60 * H:
		e.hour(r[1])
		if String(near.state) == "done" and String(big.state) == "done":
			break
	print("  build-mats: 5 missing: %s at hour %d, 200 missing: %s at hour %d" % [near.state, int(near.end_h), big.state, int(big.end_h)])
	t.check(String(near.state) == "done", "the site with 5 planks missing is finished (%s)" % near.state)
	t.check(String(big.state) != "done" or int(near.end_h) < int(big.end_h), "before the one with 200 missing")
	t.check(e.check_invariants().is_empty(), "invariants: %s" % str(e.check_invariants()))

func test_build_mats_short_material_starts_small(t) -> void:
	var r := _new(24)
	var e = r[0]
	var en = e.entry
	var g := DE.good("planks")
	var si := DE.sector("sawmill")
	_one_round(e, si, 0)
	en._in_units = PackedInt64Array()   # logs enough: the round left what this town without a lumber camp can spare
	var rich: int = 1 << 50
	e.market.prices[g] = e.market.prices[g] * 20
	e.market.short_bp[g] = 0
	var calm: PackedInt64Array = en._eval(e, si, 1 << 30, 1, rich, 0, true, en._wage_mix(e, si))
	t.check(not calm.is_empty() and int(calm[1]) > 1, "no shortage: a big sawmill is worth it (%s)" % str(calm))
	e.market.short_bp[g] = Ent.SHORT_SEEN_BP
	var short: PackedInt64Array = en._eval(e, si, 1 << 30, 1, rich, 0, true, en._wage_mix(e, si))
	t.check(not short.is_empty() and int(short[1]) == 1, "planks short: a new sawmill starts at level 1 (%s)" % str(short))

func test_build_mats_crew_waits_for_materials(t) -> void:
	var r := _new(25)
	var e = r[0]
	var fm = e.firms
	var a := _founder(e, 40, 200, 900)
	var f: int = a[0]
	var p: Dictionary = a[1]
	t.check(int(p.crew) > 0 and int(fm.crew_n[f]) == int(p.crew), "no builder in the town: a founding crew of %d" % int(p.crew))
	t.check(_posts(fm, f) == 0, "nothing on site: nobody is hired yet (%d)" % _posts(fm, f))
	for d in 3:
		fm._crew_day(e, f)
		e.labor.match_day(d)
	t.check(int(fm.pay_d[f]) == 0 and _posts(fm, f) == 0, "and nobody is paid (%d)" % int(fm.pay_d[f]))
	_supply(e, p, 5000)
	fm._crew_day(e, f)
	var some: int = _posts(fm, f)
	t.check(some > 0 and some <= int(p.crew), "half the planks: %d hired" % some)
	p.done_mh = 450 * 1000
	fm._crew_day(e, f)
	t.check(_posts(fm, f) == 0, "those used up: it waits again (%d)" % _posts(fm, f))
	_supply(e, p, DE.BP)
	fm._crew_day(e, f)
	t.check(_posts(fm, f) > 0, "the rest came: back to work (%d)" % _posts(fm, f))
