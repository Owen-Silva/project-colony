extends RefCounted
## Power stations of level 6 and 7 burn no coal: their level row has no "craft", the kind's own row does. Their two
## operators stand at their post. A script error does not fail a test by itself, so every check also looks at what the
## call should have left behind; the gate (tools/qa/cloud_space_tests.sh) counts the errors in the log.

const Defs = preload("res://sim/defs.gd")
const Levels = preload("res://sim/levels.gd")
const Industry = preload("res://sim/industry.gd")
const Automation = preload("res://sim/automation.gd")
const PowerScr = preload("res://sim/power.gd")
const Census = preload("res://sim/space/census.gd")
const ColonyHud = preload("res://ui/colony_hud.gd")
const AutoPanel = preload("res://ui/automation_panel.gd")
const LB = preload("res://tests/test_levels_b2.gd")
const TB = preload("res://tests/test_bridges.gd")
const R = Defs.Res

## [sim, colony, a finished station at level lv, a worker without a task]
static func _station(seed_v: int, lv: int) -> Array:
	var r: Array = TB.arena(seed_v)
	var c = r[1]
	c.tech.unlock("power")
	var b = LB._built(c, r[2], "coal_generator")
	if b == null:
		print("test_power_station_crew: no station: ", c.placement_error("coal_generator", r[2].x + 10, r[2].y + 10))
		return []
	c.set_lv(b, lv)
	c.cold_now = false
	c.storm_now = false
	var a: Dictionary = LB._agent(c, "craft", b)
	a.task = {}
	return [r[0], c, b, a]

func test_psc_think(t) -> void:
	for lv in [5, 6, 7]:
		for crew in [0, 2]:
			var x := _station(5155, lv)
			t.check(not x.is_empty(), "no room for a station")
			if x.is_empty():
				return
			var c = x[1]
			var b = x[2]
			var a: Dictionary = x[3]
			var at := "L%d with %d workers" % [lv, crew]
			b.workers = crew
			b.fuel = 100 if lv == 5 else 0
			for i in crew:
				a.task = {}
				a.wait = 0
				c._think_worker(a, b)
				if lv >= 6:
					t.check(a.task.is_empty() and int(a.wait) > 0, "%s: an operator stands at his post, has task %s wait %d" % [at, a.task, int(a.wait)])
				else:
					t.check(not a.task.is_empty() or int(a.wait) > 0, "%s: a stoker works or waits" % at)
			var want: int = [int(Levels.GEN[5]), 1000, int(Levels.GEN[7])][lv - 5]
			t.check(PowerScr.gen_output(c, b, 50) == want, "%s: output %d, the table says %d" % [at, PowerScr.gen_output(c, b, 50), want])
			if lv == 6:
				c.cold_now = true
				t.check(PowerScr.gen_output(c, b, 50) == 300, "%s at night: %d" % [at, PowerScr.gen_output(c, b, 50)])
				c.storm_now = true
				t.check(PowerScr.gen_output(c, b, 50) == 500, "%s in a storm: %d" % [at, PowerScr.gen_output(c, b, 50)])

## The station steps from 5 to 6 while a stoker walks to it, is in his cycle, or drops his cycle.
func test_psc_step_mid_cycle(t) -> void:
	for how in ["arrive", "finish", "release"]:
		var x := _station(5155, 5)
		t.check(not x.is_empty(), "no room for a station")
		if x.is_empty():
			return
		var c = x[1]
		var b = x[2]
		var a: Dictionary = x[3]
		b.workers = 1
		b.fuel = 0
		b.inp[R.COAL] = 9
		a.task = {"k": "craft", "s": "go", "b": int(b.id)}
		if how != "arrive":
			Industry.arrive_craft(c, a)
			t.check(a.task.get("w", false) and int(b.inp[R.COAL]) < 9, "%s: the cycle took coal" % how)
		var was := {}
		Census._in_task(was, c, a)
		c.set_lv(b, 6)
		var now := {}
		Census._in_task(now, c, a)
		t.check(was == now, "%s: the count of goods in hand moved with the level: %s, now %s" % [how, was, now])
		match how:
			"arrive":
				Industry.arrive_craft(c, a)
				t.check(a.task.is_empty() and int(b.inp[R.COAL]) == 9, "arrive: task %s, coal %d" % [a.task, int(b.inp[R.COAL])])
			"finish":
				Industry.finish_craft(c, a)
				t.check(a.task.is_empty(), "finish: task %s" % [a.task])
			"release":
				Industry.release_craft(c, a)
				t.check(int(b.inp[R.COAL]) == 9, "release: coal back %d of 9" % int(b.inp[R.COAL]))

## No coal is carried to it, no coal rule, no coal, fuel or wind words in its panel.
func test_psc_words(t) -> void:
	for lv in [1, 5, 6, 7]:
		var x := _station(5155, lv)
		t.check(not x.is_empty(), "no room for a station")
		if x.is_empty():
			return
		var c = x[1]
		var b = x[2]
		b.workers = 1
		var burns: bool = lv < 6
		t.check(c._takes_input(b, R.COAL) == burns, "L%d takes coal: %s" % [lv, not burns])
		t.check(Automation.inputs(b).is_empty() != burns, "L%d inputs %s" % [lv, Automation.inputs(b)])
		var words := " | ".join(ColonyHud.s3_lines(x[0], b, Levels.row(b)))
		t.check(words.contains("Output "), "L%d: no output line in %s" % [lv, words])
		t.check(not words.contains("Wind"), "L%d: a station that is no turbine speaks of wind: %s" % [lv, words])
		t.check(words.contains("Fuel ") == burns, "L%d: fuel words: %s" % [lv, words])
		t.check((AutoPanel.keep_word(b) == String(Defs.RES_NAMES[R.COAL])) == burns, "L%d: Keep row says %s" % [lv, AutoPanel.keep_word(b)])
	var y := _station(5155, 5)
	var tb := {"kind": "wind_turbine"}
	t.check(not Levels.family("wind_turbine") == "power" and Automation.inputs(tb).is_empty() and not y.is_empty(), "a turbine is no station")
