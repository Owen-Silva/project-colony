extends SceneTree
## Lane farm-levels: food a farm grows per day at each level, on open ground with a full crew and real power.
##   godot --headless --path . -s tools/qa/farm_levels.gd -- --lv=3 [--seed=1] [--days=5] [--wheat]
## The farm is raised step by step through Levels.apply_upgrade, as a player's is (sandbox: done at once).
## Prints one line FARM L=.. and one COMPANY line (what the economy counts for a company's farm of that level).

const Defs = preload("res://sim/defs.gd")
const Levels = preload("res://sim/levels.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const Measure = preload("res://tools/qa/farm_measure.gd")
const R = Defs.Res

func _arg(k: String, d: String) -> String:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--" + k + "="):
			return a.get_slice("=", 1)
	return d

func _init() -> void:
	var lv := int(_arg("lv", "1"))
	var sd := int(_arg("seed", "1"))
	var days := int(_arg("days", "5"))
	var got := Measure.grow(lv, sd, days, _arg("wheat", "") != "" or OS.get_cmdline_user_args().has("--wheat"))
	var out: Array = got.out
	var stuck: int = got.stuck
	var b = got.b
	var c = got.c
	print("FARM L=%d seed=%d lv=%d size=%dx%d crew=%d/%d people=%d fields=%d pw=%d per_day=%s avg_after_day1=%d basket_full=%d/%d wheat=%d cit=%s" % [
		lv, sd, Levels.lv(b), int(b.w), int(b.h), int(b.workers), Levels.crew_max(b), c.agents.size(), b.field.size(), int(b.get("pw", 0)),
		str(out), Measure.mean(out), stuck, days * Defs.DAY_TICKS / 300, int(c.produced[R.WHEAT]), str(c.cit_host != null)])
	var si := -1
	for i in DE.SECTORS.size():
		if String(DE.SECTORS[i].get("kind", DE.SECTORS[i].get("name", ""))).to_lower() == "farm":
			si = i
	if si >= 0:
		print("COMPANY L=%d upd=%d jobs=%d mult_bp=%d" % [lv, int(DE.SECTORS[si].get("upd", 0)), int(DE.SECTORS[si].jobs), DE.level_mult_bp(si, lv)])
	quit()
