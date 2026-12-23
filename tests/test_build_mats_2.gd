extends RefCounted
## Lane build-mats-2: a town short of building materials gets out of it. A full raw material maker counts the shortage when
## it judges an upgrade, as a founder does. Auto-discovered by run_tests.gd.

const DE = preload("res://sim/econ/defs_econ.gd")
const F = preload("res://sim/econ/fixed.gd")
const EL = preload("res://tests/test_econ_levels.gd")
const FG = preload("res://tests/test_firm_grow.gd")

const H := DE.HOURS_PER_DAY
const OWN := DE.ACC_HH + DE.Cls.OWN

## A full, earning level 1 company of this kind with the money for its next level, its good selling at its unit cost.
static func _full(e, kind: String) -> int:
	var fm = e.firms
	var f: int = fm.create(kind, -1, OWN)
	fm.activate(f, 1)
	e.ledger.transfer(OWN, DE.ACC_FIRM + f, e.construction.expansion_cost(kind, 1, 2) * 2 + fm.reserve(f), DE.Tag.EQUITY_IN, DE.Cause.NONE)
	fm.age_d[f] = 30
	fm.util_ema[f] = DE.BP
	fm.profit_ema[f] = 1000
	fm.vc_unit[f] = e.market.prices[fm.s_g[fm.kind[f]]]
	return f

## What the scan does with company f while its good is this short, and the reason the panel gives: [starts, reason].
static func _judged(e, f: int, short: int, left: int) -> Array:
	var en = e.entry
	e.market.short_bp[e.firms.s_g[e.firms.kind[f]]] = short
	en.hurdle = 800
	en._tax = 0
	var starts: bool = FG._scanned(e, f)     # it fills _left with 1000
	en._left.fill(left)
	if left != 1000:
		en._pool = 0
		en._exp_scan(e)
		starts = false
		for i in range(0, en._cand.size(), 2):
			starts = starts or int(en._cand[i]) == f
	en._st = 4
	return [starts, en.why_not(e, f)]

func test_build_mats_2_full_quarry_counts_the_shortage(t) -> void:
	var r: Array = EL.new()._new_econ(31, 2000)
	var e = r[0]
	for kind: String in ["quarry", "woodcutter"]:
		var f := _full(e, kind)
		var got := _judged(e, f, 6000, 1000)
		t.check(got == [true, ""], "%s full, 60%% short: it grows (%s)" % [kind, str(got)])
		got = _judged(e, f, 2000, 1000)
		t.check(got == [false, "low_return"], "%s full, 20%% short: as before (%s)" % [kind, str(got)])
		got = _judged(e, f, 6000, 0)
		t.check(got == [false, "low_return"], "%s full, no gap left: as before (%s)" % [kind, str(got)])
	var s := _full(e, "sawmill")
	var g2 := _judged(e, s, 6000, 1000)
	t.check(g2 == [false, "low_return"], "a sawmill buys its logs: as before (%s)" % str(g2))
