extends RefCounted
## Lane farm-levels: the food a day on a farm's card (Levels.FARM_DAY, the one table) is what a farm of that level really
## grows in the game, within 10 %. Red here = the farm changed: measure again (tools/qa/farm_levels.gd), then the table.

const Levels = preload("res://sim/levels.gd")
const Measure = preload("res://tools/qa/farm_measure.gd")
const LevelsPanel = preload("res://ui/levels_panel.gd")

func test_farm_day_card_is_measured(t) -> void:
	for lv in range(1, 8):
		var got := Measure.grow(lv, 1, 4)
		var n := Measure.mean(got.out)
		var said: int = Levels.farm_day(lv)
		print("FARMDAY L%d grown=%d card=%d days=%s" % [lv, n, said, str(got.out)])
		t.check(Levels.lv(got.b) == lv, "the farm stands at L%d" % lv)
		t.check(absi(n - said) * 10 <= n, "L%d: the card says about %d food a day, the farm grew %d" % [lv, said, n])
		t.check(LevelsPanel.stats("farm", lv).get("Food a day, about", "") == str(said), "L%d: the card reads the table" % lv)
