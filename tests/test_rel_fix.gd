extends RefCounted
## Lane rel-fix (the sim half): faults the last readings before the release found. 1: a grown lot and the power
## network. 3: the economy only touches its own buildings. 4: a company whose building is gone. 5: a "Keep" rule below
## one batch.

const Defs = preload("res://sim/defs.gd")
const Levels = preload("res://sim/levels.gd")
const Automation = preload("res://sim/automation.gd")
const AutoPanel = preload("res://ui/automation_panel.gd")
const LevelNums = preload("res://tests/test_level_nums.gd")
const Stage3 = preload("res://tests/test_stage3_sim.gd")
const Power = preload("res://sim/power.gd")
const Sim = preload("res://sim/sim.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const LevelsSim = preload("res://tests/test_levels_sim.gd")
const Fix1222 = preload("res://tests/test_fix_1222.gd")
const R = Defs.Res

const FIRM := 48 + 1            # a company's account (DE.ACC_FIRM + its number)

# --- 1: a power building's lot grows ----------------------------------------------------------------------------------

## The networks as text: ids, members, poles.
func _nets(c) -> String:
	var out := []
	for n in c.power.networks:
		out.append([int(n.id), n.members, n.poles])
	return str(out)

## `s` saved and loaded: what somebody who joins now runs.
func _joined(t, s):
	var z = Sim.new()
	var err: String = SaveSystem.from_json(SaveSystem.to_json(s, 1), z)
	t.check(err == "", "the save loads: '%s'" % err)
	return z

## Both run on for `n` ticks; they must agree on the networks and on the hash.
func _same(t, s, what: String, n := 60) -> void:
	var z = _joined(t, s)
	for i in n:
		s.step()
		z.step()
	t.check(_nets(s.colony) == _nets(z.colony), "%s: networks %s, for a joiner %s" % [what, _nets(s.colony), _nets(z.colony)])
	t.check(s.state_hash() == z.state_hash(), "%s: same hash as a joiner at tick %d" % [what, int(s.tick)])

## A pole one tile out of reach of a coal generator, in reach once the generator's lot has grown to 3x3.
func test_rel_fix_power_follows_a_grown_lot(t) -> void:
	var r: Array = LevelsSim._arena(1212)
	var s = r[0]
	var c = r[1]
	var h: Vector2i = r[2]
	c.tech.unlock_all(true)
	var g = LevelsSim._built(c, h, "coal_generator", 11, 12)
	if g == null:
		t.check(false, "setup: no generator")
		return
	var to: Vector2i = Levels.grow_anchor(c, g, 2)
	t.check(to == Vector2i(int(g.x), int(g.y)), "it grows to the south-east: %s from (%d, %d)" % [to, int(g.x), int(g.y)])
	var reach: int = Power.reach_range(c)
	var pole = LevelsSim._built(c, h, "power_pole", 11 + 2 + reach, 12)
	if pole == null:
		t.check(false, "setup: no pole")
		return
	t.check(Power.dist_to_foot(Vector2i(int(pole.x), int(pole.y)), g) == reach + 1, "the pole is one tile too far")
	g.fuel = 500
	for i in 40:
		s.step()
	t.check(c.power.net_of(int(g.id)) == 0, "not connected yet")
	LevelsSim._fill(c, g, 2)
	var e: String = Levels.apply_upgrade(c, {"id": int(g.id), "to": 2})
	t.check(e == "" and int(g.w) == 3, "the lot grows at once: '%s', %d wide" % [e, int(g.w)])
	_same(t, s, "grown")
	t.check(c.power.net_of(int(g.id)) != 0, "the grown lot is connected")
	if not g.has("up"):
		t.check(false, "still being raised")
		return
	Levels.cancel_upgrade(c, g)
	t.check(int(g.w) == 2, "cancelled: the old lot")
	_same(t, s, "cancelled")
	t.check(c.power.net_of(int(g.id)) == 0, "the old lot is out of reach again")

# --- 3: only the economy's own buildings ------------------------------------------------------------------------------

## A public building on the cell a company thinks is its own: closing the company or its growing leaves it alone.
func test_rel_fix_economy_leaves_a_public_building_alone(t) -> void:
	var fx = Fix1222.new()
	var s = fx._sim()
	var c = s.colony
	var id: int = fx._econ(s, "farm", FIRM)
	if id == 0:
		t.check(false, "setup: no farm")
		return
	var b = c.building(id)
	b.erase("eo")                    # the same lot, but a public farm
	var cell: int = fx._cell(b)
	c.econ_abandon(cell, 0)
	t.check(not b.has("ab") and not b.has("abandoned"), "a public farm does not go dark")
	c.econ_upgrade_begin(cell, FIRM, 2)
	t.check(not b.has("eup") and not b.has("eo"), "no company scaffolding on it, and it stays public")
	b.own = 7                        # a family's farm, run by a charter company: it grows, and stays the family's
	c.econ_upgrade_begin(cell, FIRM, 2)
	t.check(int(b.get("eup", 0)) == 2 and not b.has("eo"), "a family's farm still grows")
	b.erase("own")
	b.erase("eup")
	b.eo = FIRM
	c.econ_upgrade_begin(cell, FIRM, 2)
	t.check(int(b.get("eup", 0)) == 2, "the company's own farm still grows")
	c.econ_abandon(cell, 0)
	t.check(b.has("ab") and not b.has("eup"), "the company's own farm still goes dark")

# --- 5: a Keep rule below one batch -----------------------------------------------------------------------------------

## Keep 1 on a machine shop (two iron a part): the haulers bring a batch, also when the iron comes one at a time.
func test_rel_fix_keep_rule_never_below_a_batch(t) -> void:
	var f = Stage3.new()
	var s = f._sim(0, ["logistics", "machining"])
	var c = s.colony
	var id: int = f._build(t, s, "machine_shop")
	var b = c.building(id)
	if b == null:
		t.check(false, "setup: no machine shop")
		return
	t.check(Automation.batch_need(b) == 2, "a part takes two iron (%d)" % Automation.batch_need(b))
	t.check(Automation.set_rule(c, id, "restock", 1) == "", "the rule is set")
	t.check(Automation.in_cap(b) == 2, "one batch is kept, not %d" % Automation.in_cap(b))
	b.erase("restock")
	t.check(Automation.in_cap(b) == Automation.auto_cap(b), "without a rule nothing changes")
	b.restock = 7
	t.check(Automation.in_cap(b) == 7, "a rule above a batch is kept as it is")
	b.restock = 1
	b.inp[R.IRON] = 1
	b.inp_inc[R.IRON] = 0
	c.stock[R.IRON] = maxi(int(c.stock[R.IRON]), 5)
	c.stock_reserved[R.IRON] = 0
	var a = c.agents[0]
	c._release(a)
	t.check(c._haul_in(a, b, R.IRON) and int(b.inp_inc[R.IRON]) == 1, "the second iron is fetched")
	t.check(not c._haul_in(a, b, R.IRON), "and then no more")

## The real buttons on a level 6 sawmill: minus never shows less than one batch, then auto; what it shows is kept.
func scene_test_rel_fix_keep_buttons(t) -> void:
	var s = LevelNums.new()._town()[0]
	var c = s.colony
	c.tech.unlock_all()
	var b = LevelNums.new()._grown(s, "sawmill", 6)
	if b == null:
		t.check(false, "setup: no level 6 sawmill")
		return
	var least: int = Automation.batch_need(b)
	t.check(least > AutoPanel.RESTOCK_STEP, "a batch is more than one press (%d)" % least)
	var ap = AutoPanel.new()
	t.root.add_child(ap)
	ap.show_building(s, int(b.id))
	var value: Label = ap.values.restock
	b.restock = 1                    # an older rule
	ap.refresh(s)
	t.check(value.text == str(Automation.in_cap(b)) and value.text == str(least), "an older rule of 1 reads %s" % value.text)
	ap.minus.restock.pressed.emit()
	t.check(value.text.begins_with("auto"), "minus from there is auto: %s" % value.text)
	var low := 1 << 30
	for i in 300:
		ap.minus.restock.pressed.emit()
		if value.text.begins_with("auto"):
			break
		t.check(Automation.set_rule(c, int(b.id), "restock", int(value.text)) == "" and str(Automation.in_cap(b)) == value.text,
			"shown %s, kept %d" % [value.text, Automation.in_cap(b)])
		low = mini(low, int(value.text))
	t.check(low == least, "the lowest it shows is one batch: %d of %d" % [low, least])
	ap.queue_free()
