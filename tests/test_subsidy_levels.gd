extends RefCounted
## Lane join-5: a subsidy on what a building makes counts for its growth at every level, not only for steps to 6 and 7.

const DE = preload("res://sim/econ/defs_econ.gd")
const LG = preload("res://sim/levels_growth.gd")
const District = preload("res://tests/test_tower_district.gd")

func test_subsidy_counts_at_every_level(t) -> void:
	var td = District.new()
	var c = td._town()
	c.cit.land.place = 20   # low enough that no score is cut at 100
	for kind in ["mill", "farm"]:
		var g := DE.good_of_res(LG._out_res(kind))
		for lv in range(1, 7):
			var b: Dictionary = td._building(kind, lv)
			c.econ.gov.subsidy[g] = 0
			var none := LG.desirability(c, b)
			var lot0 := LG.lot_desirability(c, 10, 10, kind, lv + 1)
			c.econ.gov.subsidy[g] = DE.SUBSIDY_MAX_BP
			var full := LG.desirability(c, b)
			var lot := LG.lot_desirability(c, 10, 10, kind, lv + 1)
			t.check(full.score == none.score + 15 and full.parts.has(["subsidy", 15]), "%s to %d: %s then %s" % [kind, lv + 1, none, full])
			t.check(lot.score == lot0.score + 15 and lot.parts.has(["subsidy", 15]), "%s lot at %d: %s then %s" % [kind, lv + 1, lot0, lot])
			t.check(full.need == none.need and full.block == none.block, "%s to %d: only the score moves" % [kind, lv + 1])
			c.econ.gov.subsidy[g] = 1000
			t.check(LG.desirability(c, b).score == none.score + 3, "%s to %d: a 10%% subsidy gives 3" % [kind, lv + 1])
			c.econ.gov.subsidy[g] = 0

func test_subsidy_only_for_its_own_good(t) -> void:
	var td = District.new()
	var c = td._town()
	var mill0 := LG.desirability(c, td._building("mill", 2))
	var home0 := LG.desirability(c, td._building("house", 2))
	c.econ.gov.subsidy[DE.good("wool")] = DE.SUBSIDY_MAX_BP
	t.check(LG.desirability(c, td._building("mill", 2)) == mill0, "a wool subsidy does nothing for a mill")
	c.econ.gov.subsidy.fill(DE.SUBSIDY_MAX_BP)
	t.check(LG.desirability(c, td._building("house", 2)) == home0, "no subsidy for homes")
	var m := LG.desirability(c, td._building("mill", 2))
	t.check(m.parts.has(["subsidy", 15]) and not str(m.parts).contains("land_tax"), "the land tax is still not counted: %s" % m)
