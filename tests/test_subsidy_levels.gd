extends RefCounted
## Lane join-5: a subsidy on what a building makes counts for its growth at every level, not only for steps to 6 and 7.
## Lane nits-1224: so does the land tax, for every building.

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
	t.check(m.parts.has(["subsidy", 15]), "the mill has its subsidy: %s" % m)

## The growth choice must differ between no land tax and the highest one, for a building and for an empty lot.
func test_land_tax_counts_for_growth(t) -> void:
	var td = District.new()
	var c = td._town()
	c.cit.land.place = 20   # low enough that no score is cut at 0 or 100
	var land := DE.TAX_WHICH.find("land")
	var cap := int(DE.TAX_CAP_BP[land])
	for kind in ["mill", "farm", "house"]:
		for lv in range(1, 7):
			var b: Dictionary = td._building(kind, lv)
			c.econ.gov.tax[land] = 0
			var none := LG.desirability(c, b)
			var lot0 := LG.lot_desirability(c, 10, 10, kind, lv + 1)
			c.econ.gov.tax[land] = cap
			var top := LG.desirability(c, b)
			var lot := LG.lot_desirability(c, 10, 10, kind, lv + 1)
			t.check(int(top.score) == maxi(0, int(none.score) - 15) and top.parts.has(["land_tax", -15]), "%s to %d: %s then %s" % [kind, lv + 1, none, top])
			t.check(int(lot.score) == maxi(0, int(lot0.score) - 15), "%s lot at %d: %s then %s" % [kind, lv + 1, lot0, lot])
			t.check(top.need == none.need and top.block == none.block, "%s to %d: only the score moves" % [kind, lv + 1])
			t.check(not str(none.parts).contains("land_tax"), "no tax, no part: %s" % none)
			c.econ.gov.tax[land] = int(DE.TAX_START_BP[land])
			t.check(LG.desirability(c, b).parts.has(["land_tax", -1]), "a new city's land tax takes 1 point")

## Before the charter there is no land tax to count.
func test_land_tax_only_after_the_charter(t) -> void:
	var td = District.new()
	var c = td._town()
	c.econ.gov.tax[3] = int(DE.TAX_CAP_BP[3])
	c.cit.chartered = false
	t.check(not str(LG.desirability(c, td._building("mill", 2)).parts).contains("land_tax"), "not before the charter")
