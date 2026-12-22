extends RefCounted
## Growth rules on a real power grid (lane towers-grow): a growth step waits unless the spare power of its grid covers
## the load it adds, the steps already under way counted first; the question changes nothing and has the same answer on
## a machine that has just loaded the game; the player's Upgrade button only warns. Auto-discovered by run_tests.gd.

const Defs = preload("res://sim/defs.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const Levels = preload("res://sim/levels.gd")
const LG = preload("res://sim/levels_growth.gd")
const LevelsPanel = preload("res://ui/levels_panel.gd")
const LV = preload("res://tests/test_levels_sim.gd")
const Power = preload("res://sim/power.gd")
const Tech = preload("res://sim/tech.gd")
const TEL = preload("res://tests/test_econ_levels.gd")

class GridColony:
	var tech
	var buildings: Array = []
	var power
	var tick := 0
	var storm_now := false
	var wx_on := false   # as in sim/colony.gd: power.gd asks it for the wind (sun-l3); off = the old planet-wide storm
	var _bld_epoch := 0
	func is_road(_x: int, _y: int) -> bool:
		return true

## The economy's host seen through one answer: the lot is good, the block is what the test says.
class PowerColony:
	var tick := 0
	var block := ""
	func econ_level_max(_kind: String) -> int:
		return 5
	func econ_desirability(_cell: int, _kind: String = "house", _lv: int = 1) -> Dictionary:
		var d := {"score": 90, "need": 10, "block": block, "parts": []}
		if block == "low_power":
			d["add"] = 5
		return d

class PowerHost:
	var tick := 0
	var colony := PowerColony.new()

func _colony() -> GridColony:
	var c := GridColony.new()
	c.tech = Tech.new()
	c.tech.levels_switch_on()
	c.tech.unlock_all(true)
	for n in Tech.LEVELS_NODES:
		c.tech.done[n.id] = true
	c.power = Power.new()
	return c

func _add(c: GridColony, kind: String, x: int, y: int, more := {}) -> Dictionary:
	var lv := int(more.get("lv", 1))
	var s: Vector2i = Levels.size(kind, lv) if Levels.valid_level(kind, lv) else Defs.row_lv(kind).size
	var b := {"id": c.buildings.size() + 1, "kind": kind, "x": x, "y": y, "w": s.x, "h": s.y, "done": true, "workers": 0}
	b.merge(more, true)
	c.buildings.append(b)
	c._bld_epoch += 1
	return b

## A coal plant making 10, a pole, a well, and one L4 home that draws 5: 5 power to spare, all in reach of the pole.
func _grid() -> Array:
	var c := _colony()
	_add(c, "well", 20, 26)
	var gen := _add(c, "coal_generator", 21, 18, {"fuel": 50})
	_add(c, "power_pole", 20, 20)
	_add(c, "stone_house", 16, 20, {"lv": 4})
	var a := _add(c, "stone_house", 22, 21, {"lv": 3, "own": 3})
	var b := _add(c, "stone_house", 16, 24, {"lv": 3, "own": 4})
	return [c, a, b, gen]

func test_towers_grow_step_waits_for_spare_power(t) -> void:
	var r := _grid()
	var c: GridColony = r[0]
	var a: Dictionary = r[1]
	var b: Dictionary = r[2]
	var gen: Dictionary = r[3]
	c.power.tick_second(c, {})
	t.check(Levels.power_use("stone_house", 4) == 5, "an L4 home draws 5")
	t.check(LG.power_look(c, a, 4) == {"add": 5, "grid": true, "spare": 5, "ok": true}, "5 spare covers 5: %s" % str(LG.power_look(c, a, 4)))
	t.check(LG.desirability(c, a).block == "" and LG.desirability(c, b).block == "", "either home may grow: %s" % str(LG.desirability(c, a)))
	# The step under way has promised the last 5: the next home waits, and says why. Both kinds of step count.
	for key in ["up", "eup"]:
		a[key] = 4
		t.check(LG.power_look(c, b, 4).spare == 0, "%s: its load is promised" % key)
		var d := LG.desirability(c, b)
		t.check(d.block == "low_power" and int(d.add) == 5, "%s: the second home waits: %s" % [key, str(d)])
		var st := LevelsPanel.state(c, b)
		t.check(st.lines.has("Held back: it needs 5 more power, its grid has 0 to spare"), "panel: %s" % str(st.lines))
		a.erase(key)
	# A worn plant leaves less than the step needs, though the grid still runs at 100%.
	gen.wear = 60
	var out: int = Power.gen_output(c, gen, 100)
	c.power.tick_second(c, {})
	t.check(out > 5 and out < 10 and int(c.buildings[3].pw) == 100, "worn plant: %d power, the L4 home at %d%%" % [out, int(c.buildings[3].pw)])
	t.check(LG.desirability(c, a).block == "low_power" and LG.power_look(c, a, 4).spare == out - 5, "the old check passed here: %s" % str(LG.power_look(c, a, 4)))
	gen.erase("wear")
	# L4 -> L5 adds only the difference.
	t.check(LG.power_look(c, c.buildings[3], 5).add == 5, "L4 -> L5 adds 5")
	# Steps that add no power never ask; no pole in reach = no grid.
	b.lv = 1
	t.check(LG.power_look(c, b, 2) == {"add": 0, "grid": true, "spare": 0, "ok": true}, "L2 asks nothing")
	b.lv = 3
	b.x = 60
	_add(c, "well", 60, 28)
	t.check(LG.desirability(c, b).block == "no_power", "no pole: %s" % str(LG.desirability(c, b)))
	t.check(LevelsPanel.state(c, b).lines.has("Held back: no power pole reaches it"), "panel names the pole: %s" % str(LevelsPanel.state(c, b).lines))

func test_towers_grow_power_look_is_pure(t) -> void:
	var r := _grid()
	var c: GridColony = r[0]
	var a: Dictionary = r[1]
	c.power.tick_second(c, {})
	var nets := str(c.power.networks)
	var blds := str(c.buildings)
	var live: Dictionary = c.power.spare_for(c, a)
	t.check(str(c.power.networks) == nets and str(c.buildings) == blds, "asking changes neither the grid nor a building")
	# Between two seconds something changed (a plant went out): the live sums are old, the answer is not, and a machine
	# that has only just loaded (a new grid) says the same.
	c.buildings[1].fuel = 0
	var joined = Power.new()
	t.check(live == {"grid": true, "spare": 5}, "before: %s" % str(live))
	t.check(c.power.spare_for(c, a) == {"grid": true, "spare": -5} and joined.spare_for(c, a) == c.power.spare_for(c, a),
		"after: %s, joined %s" % [str(c.power.spare_for(c, a)), str(joined.spare_for(c, a))])
	t.check(str(c.power.networks) == nets, "the live sums still wait for their second")

## A home between two grids would tie them together: both grids' spare power counts, in any building order.
func test_towers_grow_power_two_grids(t) -> void:
	var c := _colony()
	c.tech.done.erase("long_wires")   # poles link up to 8 tiles: these two stand 10 apart
	_add(c, "coal_generator", 9, 18, {"fuel": 50})
	_add(c, "power_pole", 10, 20)
	_add(c, "coal_generator", 21, 18, {"fuel": 50})
	_add(c, "power_pole", 20, 20)
	var a := _add(c, "stone_house", 14, 20, {"lv": 3})
	c.power.tick_second(c, {})
	t.check(c.power.networks.size() == 2, "two grids")
	t.check(c.power.spare_for(c, a) == {"grid": true, "spare": 20}, "both: %s" % str(c.power.spare_for(c, a)))
	var o := _add(c, "stone_house", 22, 22, {"lv": 3, "eup": 4})
	t.check(c.power.spare_for(c, a).spare == 15, "a step promised on one of them counts: %s" % str(c.power.spare_for(c, a)))
	o.x = 60
	t.check(c.power.spare_for(c, a).spare == 20, "one off the grid does not")
	c.buildings.reverse()
	t.check(c.power.spare_for(c, a).spare == 20, "building order does not matter")

## The player's button: a warning with the numbers, still pressable; gone once the grid covers the step.
func test_towers_grow_upgrade_button_warns(t) -> void:
	var r: Array = LV._arena(7373)
	var s = r[0]
	var c = r[1]
	var h: Vector2i = r[2]
	var a = LV._built(c, h, "house", 12, 12)
	t.check(a != null, "a house placed")
	if a == null:
		return
	a.kind = "stone_house"
	a.lv = 3
	for l in [3, 4]:
		for g in Levels.gate_techs("stone_house", l):
			c.tech.done[g] = true
	c.tech.done["power"] = true
	t.check(Levels.can_upgrade(c, a, 4) == "", "the sim lets it grow: '%s'" % Levels.can_upgrade(c, a, 4))
	var sent: Array = []
	var p = LevelsPanel.new()
	p.command.connect(func(cmd: Dictionary): sent.append(cmd))
	p.show_building(s, int(a.id))
	t.check(p.warn.visible and p.warn.text == "Power: level 4 needs 5 more, and no power pole reaches it.", "no pole: '%s'" % p.warn.text)
	t.check(p.up_btn.visible and not p.up_btn.disabled and not p.why.visible, "the button stays on")
	var pole = LV._built(c, h, "power_pole", 16, 12)
	var gen = LV._built(c, h, "coal_generator", 17, 13)
	t.check(pole != null and gen != null, "a pole and a plant")
	if pole != null and gen != null:
		gen.fuel = 0
		p.refresh(s)
		t.check(p.warn.visible and p.warn.text == "Power: level 4 needs 5 more, the grid has 0 to spare. Everything on it would slow down.", "a cold plant: '%s'" % p.warn.text)
		gen.fuel = 50
		p.refresh(s)
		t.check(not p.warn.visible and p.warn.text == "", "the plant runs: no warning ('%s')" % p.warn.text)
		gen.fuel = 0
		p.refresh(s)
	p.up_btn.pressed.emit()
	t.check(sent.size() == 1, "pressing with the warning up sends the upgrade: %s" % str(sent))
	for cmd in sent:
		s.enqueue(cmd)
	s.step()
	t.check(int(a.get("up", 0)) == 4, "and the sim starts it")
	p.free()

## The economy: too little spare power holds a firm back with a cause, the news gives the number, and a candidate that
## was fine at the scan is asked again when its turn comes.
func test_towers_grow_firms_wait_for_power(t) -> void:
	var tel = TEL.new()
	var r: Array = tel._new_econ(8, 2000)
	var e = r[0]
	var hs := DE.sector("housing")
	var a: int = tel._house(e, r[1], 20, 3)
	var host := PowerHost.new()
	e.sim = host
	t.check(is_same(e.host(), host.colony), "the economy asks this host")
	host.colony.block = "low_power"
	t.check(e.entry._grow_gate(e, a, hs, 3) == DE.Cause.NO_POWER, "held back for power")
	var s0: int = e.news.seq()
	t.check(e.entry._power_gone(e, a, hs, 3), "asked again at its turn: it waits")
	var got: Array = e.news.since(s0)
	t.check(got.size() == 1 and String(got[0].text).ends_with(" cannot grow past level 3: its grid cannot spare the 5 more power it needs."), "news: %s" % str(got))
	host.colony.block = ""
	t.check(not e.entry._power_gone(e, a, hs, 3) and e.news.since(s0).size() == 1, "enough power: it goes ahead")
	host.colony.block = "no_road"
	t.check(not e.entry._power_gone(e, a, hs, 3), "only power is asked again")

# --- Beds do not outrun people ---------------------------------------------------------------------------------------

class People:
	var n := 0
	func pop_total() -> int:
		return n

class PeopleEcon:
	var households := People.new()

class TownColony extends GridColony:
	var econ = null
	var folk := 0
	func population() -> int:
		return folk

func test_towers_grow_beds_sums(t) -> void:
	t.check(LG.BED_SCALE == DE.BED_SCALE and LG.BED_SCALE == load("res://sim/colony.gd").ECON_SCALE, "one people scale")
	var c := TownColony.new()
	var adds: Array = []
	for lv in range(1, 7):
		var b := {"id": 1, "kind": "house" if lv == 1 else "stone_house", "lv": lv}
		adds.append(int(LG.beds_look(c, b, lv + 1).add))
	t.check(adds == [30, 60, 120, 260, 1000, 3000], "people a step adds, L1 to L7: %s" % str(adds))
	t.check(LG.BEDS_FLOOR == adds.slice(0, 4).max(), "the floor is the largest step up to L5")
	# Up to L5 never held back, in a town of nobody too; L6 waits for 20,000 people, L7 for 60,000, to the person.
	c.econ = PeopleEcon.new()
	for lv in range(1, 5):
		t.check(LG.beds_look(c, {"id": 1, "kind": "stone_house" if lv > 1 else "house", "lv": lv}, lv + 1).ok, "L%d -> L%d with nobody" % [lv, lv + 1])
	for q in [[5, 20000], [6, 60000]]:
		var b := {"id": 1, "kind": "stone_house", "lv": int(q[0])}
		c.econ.households.n = int(q[1]) - 1
		t.check(not LG.beds_look(c, b, int(q[0]) + 1).ok, "L%d -> L%d waits below %d" % [q[0], int(q[0]) + 1, q[1]])
		c.econ.households.n = int(q[1])
		t.check(LG.beds_look(c, b, int(q[0]) + 1).ok, "and goes at %d" % q[1])
	# Before the charter: colonists at the same scale. Other buildings and unknown towns are never held.
	c.econ = null
	c.folk = 3999
	t.check(int(LG.beds_look(c, {"id": 1, "kind": "stone_house", "lv": 5}, 6).people) == 19995, "colonists x 5")
	t.check(LG.beds_look(c, {"id": 1, "kind": "storage", "lv": 5}, 6).ok, "a store adds no beds")
	t.check(LG.beds_look(_colony(), {"id": 1, "kind": "stone_house", "lv": 5}, 6).ok, "no people count, no hold")
	var held := LevelsPanel.held_text(c, {"id": 1, "kind": "stone_house", "lv": 5}, {"block": "beds_ahead"})
	t.check(held == "level 6 adds beds for 1,000 people; a city of 19,995 takes 999 at a time", "panel: %s" % held)

## The economy skips a step held back for beds quietly, like a level that is not researched.
func test_towers_grow_beds_gate_is_quiet(t) -> void:
	var tel = TEL.new()
	var r: Array = tel._new_econ(8, 2000)
	var e = r[0]
	var a: int = tel._house(e, r[1], 20, 3)
	var host := PowerHost.new()
	e.sim = host
	host.colony.block = "beds_ahead"
	t.check(e.entry._grow_gate(e, a, DE.sector("housing"), 3) == -1, "waits without a news item")
	t.check(not e.entry._power_gone(e, a, DE.sector("housing"), 3), "and is no power story")
