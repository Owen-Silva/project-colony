extends RefCounted
## v0.2.4 LV-A: building levels core (sim/levels.gd, sim/levels_growth.gd, research/building-levels.md 1-3, 8).
## Pinned cost tables, step and value guards, footprints, gates, the LEVELS_NODES tech block (off by default), the
## command shapes, the desirability signal, an old save loading unchanged, and the integer-only source scan.

const Defs = preload("res://sim/defs.gd")
const Levels = preload("res://sim/levels.gd")
const LG = preload("res://sim/levels_growth.gd")
const LevelsPanel = preload("res://ui/levels_panel.gd")
const Tech = preload("res://sim/tech.gd")
const Commands = preload("res://sim/commands.gd")
const Sim = preload("res://sim/sim.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const R = Defs.Res

const OLD_SAVE := "res://tests/fixtures/charter_pre_save_3fd5885.json"   # v5, seed 4242, written by main 3fd5885

class FakePower:
	func ratio_of(_b: Dictionary) -> int:
		return 100

class FakeColony:
	var tech
	var buildings: Array = []
	var roads := {}
	var power = null
	func is_road(x: int, y: int) -> bool:
		return roads.has("%d,%d" % [x, y])

static func _c(pairs: Array) -> Array:
	var out := []
	out.resize(Defs.RES_COUNT_LV)
	out.fill(0)
	for p in pairs:
		out[int(p[0])] = int(p[1])
	return out

static func _row(kind: String) -> Array:
	var out := _c([])
	var src: Array = Defs.row_lv(kind).cost
	for i in src.size():
		out[i] = int(src[i])
	return out

# --- Tables --------------------------------------------------------------------------------------------------------

func test_levels_tables_pinned(t) -> void:
	var want := {
		"house:0": _row("shelter"), "house:1": _row("house"), "house:2": _row("stone_house"),
		"house:3": _c([[R.BRICKS, 140], [R.IRON, 20], [R.PLANKS, 70], [R.CLOTH, 10], [R.CUT_STONE, 20]]),
		"house:4": _c([[R.CONCRETE, 290], [R.STEEL, 35], [R.BRICKS, 115]]),
		"house:5": _c([[R.CONCRETE, 505], [R.STEEL, 105], [R.GLASS, 215]]),
		"house:6": _c([[R.GLASS, 760], [R.STEEL, 270], [R.ELECTRONICS, 110], [R.CONCRETE, 650]]),
		"house:7": _c([[R.ALLOY, 245], [R.ELECTRONICS, 490], [R.GLASS, 1625], [R.CONCRETE, 1950]]),
		"storage:1": _row("storage"), "storage:2": _row("warehouse"),
		"storage:3": _c([[R.BRICKS, 120], [R.IRON, 20], [R.PLANKS, 95], [R.CUT_STONE, 15]]),
		"storage:4": _c([[R.CONCRETE, 250], [R.STEEL, 30], [R.BRICKS, 100]]),
		"storage:5": _c([[R.CONCRETE, 440], [R.STEEL, 90], [R.GLASS, 190]]),
		"storage:6": _c([[R.GLASS, 660], [R.STEEL, 235], [R.ELECTRONICS, 95], [R.CONCRETE, 565]]),
		"storage:7": _c([[R.ALLOY, 215], [R.ELECTRONICS, 425], [R.GLASS, 1420], [R.CONCRETE, 1700]]),
		"farm:1": _row("farm"),
		"farm:2": _c([[R.LOGS, 15], [R.PLANKS, 70], [R.CUT_STONE, 25]]),
		"farm:3": _c([[R.BRICKS, 80], [R.IRON, 10], [R.PLANKS, 60], [R.CUT_STONE, 10]]),
		"farm:4": _c([[R.CONCRETE, 100], [R.GLASS, 65], [R.STEEL, 15], [R.BRICKS, 35]]),
		"farm:5": _c([[R.CONCRETE, 285], [R.STEEL, 60], [R.GLASS, 125]]),
		"farm:6": _c([[R.GLASS, 430], [R.STEEL, 155], [R.ELECTRONICS, 60], [R.CONCRETE, 370]]),
		"farm:7": _c([[R.ALLOY, 140], [R.ELECTRONICS, 275], [R.GLASS, 925], [R.CONCRETE, 1110]]),
		"sawmill:1": _row("sawmill"),
		"sawmill:2": _c([[R.LOGS, 25], [R.PLANKS, 120], [R.CUT_STONE, 40]]),
		"sawmill:3": _c([[R.BRICKS, 130], [R.IRON, 20], [R.PLANKS, 100], [R.CUT_STONE, 20]]),
		"sawmill:4": _c([[R.CONCRETE, 270], [R.STEEL, 35], [R.BRICKS, 110]]),
		"sawmill:5": _c([[R.CONCRETE, 475], [R.STEEL, 100], [R.GLASS, 205]]),
		"sawmill:6": _c([[R.GLASS, 710], [R.STEEL, 255], [R.ELECTRONICS, 100], [R.CONCRETE, 610]]),
		# Doc 2.5 says 460 electronics; the integer rounding gives 455 (the test pins the code, the doc follows).
		"sawmill:7": _c([[R.ALLOY, 230], [R.ELECTRONICS, 455], [R.GLASS, 1525], [R.CONCRETE, 1830]]),
		"kiln:1": _c([[R.LOGS, 10], [R.STONE, 30], [R.CUT_STONE, 10]]),
		"steel_mill:2": _c([[R.LOGS, 25], [R.PLANKS, 120], [R.CUT_STONE, 40], [R.IRON, 20], [R.PARTS, 8]]),
		"wind_turbine:2": _c([[R.STEEL, 15], [R.CONCRETE, 20], [R.PARTS, 10]]),
		"wind_turbine:3": _c([[R.STEEL, 30], [R.ELECTRONICS, 20], [R.GLASS, 40], [R.CONCRETE, 40]]),
	}
	for key in want:
		var kl: PackedStringArray = String(key).split(":")
		var got := Levels.cost(kl[0], int(kl[1]))
		t.check(got == want[key], "C(%s) pinned: %s" % [key, str(got)])
	# Every home and storage level is the same whichever family kind asks.
	for l in range(0, 8):
		t.check(Levels.cost("shelter", l) == Levels.cost("house", l) and Levels.cost("stone_house", l) == Levels.cost("house", l), "homes L%d one table" % l)
	for l in range(1, 8):
		t.check(Levels.cost("warehouse", l) == Levels.cost("storage", l), "storage L%d one table" % l)
		t.check(Levels.cost("mill", l).size() == Defs.RES_COUNT_LV, "costs are RES_COUNT_LV long")
	t.check(Levels.cost("house", 8).is_empty() and Levels.cost("storage", 0).is_empty() and Levels.cost("crate", 1).is_empty(), "no cost off the ladder")
	t.check(Levels.cost("quarry", 4).size() == Defs.RES_COUNT_LV and Levels.cost("quarry", 5).is_empty() and Levels.cost("forager", 4).is_empty(), "gathering tops out (quarry L4, forager L3)")

func test_levels_steps_and_values(t) -> void:
	var bad := []
	for kind in Levels.FAMILY:
		var lo := Levels.min_level(kind)
		var hi := Levels.max_level(kind)
		var sum := Levels.cost(kind, lo).duplicate()
		var prev_v := Levels.value(Levels.cost(kind, lo))
		for l in range(lo + 1, hi + 1):
			var step := Levels.step_cost(kind, l)
			var c := Levels.cost(kind, l)
			for i in step.size():
				if int(step[i]) < 0:
					bad.append("%s L%d step res %d < 0" % [kind, l, i])
				sum[i] += int(step[i])
				if int(sum[i]) < int(c[i]):
					bad.append("%s L%d steps sum res %d < C" % [kind, l, i])
			var v := Levels.value(c)
			if v <= prev_v:
				bad.append("%s L%d value %d not above L%d %d" % [kind, l, v, l - 1, prev_v])
			prev_v = v
			if Levels.step_work(kind, l) <= 0:
				bad.append("%s L%d step work 0" % [kind, l])
			if l == hi and Levels.upgrade_cost(kind, lo, hi) != _sub(sum, Levels.cost(kind, lo)):
				bad.append("%s upgrade_cost %d..%d is the sum of the steps" % [kind, lo, hi])
		# Guard: a kind's own L1 is worth at most its shell's L2 (steel_mill, a reused kind, takes the union at L2).
		if Levels.family(kind) != "homes" and Levels.family(kind) != "storage" and Levels.family(kind) != "wind":
			var own := Levels.value(Levels.cost(kind, 1))
			var shell := Levels.value(Levels.shell_cost(Levels.family(kind), 2))
			if own > shell and not Levels.UNION_L2.has(kind):
				bad.append("%s L1 value %d > shell L2 %d" % [kind, own, shell])
	t.check(bad.is_empty(), "steps >= 0, steps sum >= C(L), C(L) value rises, L1 <= shell L2: %s" % str(bad))
	t.check(Levels.UNION_L2 == ["steel_mill"], "only the reused steel mill is over the shell")
	t.check(Levels.work("house", 2) == 1500 and Levels.work("mill", 3) == 3000 and Levels.work("mill", 7) == 48000 and Levels.work("sawmill", 1) == 900, "build work 1500 x 2^(L-2)")
	t.check(Levels.step_work("mill", 3) == 1500 and Levels.step_work("mill", 2) == 600, "step work max(diff, L/3): %d %d" % [Levels.step_work("mill", 3), Levels.step_work("mill", 2)])
	t.check(Levels.max_builders(3) == 3 and Levels.max_builders(4) == 6, "builders 3 up to L3, 6 from L4")

static func _sub(a: Array, b: Array) -> Array:
	var out := a.duplicate()
	for i in out.size():
		out[i] = int(out[i]) - int(b[i])
	return out

func test_levels_footprint(t) -> void:
	for kind in Levels.FAMILY:
		for l in range(Levels.min_level(kind), Levels.max_level(kind) + 1):
			var sz := Levels.size(kind, l)
			var want: Vector2i
			if kind == "wind_turbine":
				want = Vector2i(1, 1)
			elif l >= 2:
				want = Vector2i(3, 3)
			elif Levels.family(kind) == "homes":
				want = Defs.bdef("shelter" if l == 0 else "house").size
			else:
				want = Defs.row_lv("storage" if Levels.family(kind) == "storage" else kind).size   # one storage table: L1 is the storage row
			t.check(sz == want, "%s L%d footprint %s (want %s)" % [kind, l, str(sz), str(want)])

# --- Gates and tech ------------------------------------------------------------------------------------------------

func test_levels_gates_are_real_nodes(t) -> void:
	var tech = Tech.new()
	var gates := {}
	for kind in Levels.FAMILY:
		for l in range(Levels.min_level(kind), Levels.max_level(kind) + 1):
			for g in Levels.gate_techs(kind, l):
				gates[g] = true
	t.check(gates.size() >= 7, "gates: %s" % str(gates.keys()))
	for g in gates:
		t.check(not tech.node(g).is_empty() and String(tech.node(g).id) == g, "gate %s is a real node" % g)
	t.check(Levels.gate_techs("farm", 4) == ["reinforced_concrete", "glassmaking"], "farm L4 also needs glass")
	t.check(Levels.gate_tech("house", 2) == "" and Levels.gate_tech("house", 3) == "brickmaking" and Levels.gate_tech("house", 7) == "arcologies", "level gates")
	# Each level 3..7 has exactly one LEVELS node, and it is the gate.
	for l in range(3, 8):
		var owners := []
		for n in Tech.LEVELS_NODES:
			if int(n.get("level", 0)) == l:
				owners.append(n.id)
		t.check(owners == [Levels.GATE[l]], "L%d opened by %s: %s" % [l, Levels.GATE[l], str(owners)])
	# Every level kind is opened by its own LEVELS node.
	for kind in Defs.BUILDINGS_LEVELS:
		var want: String = Defs.BUILDINGS_LEVELS[kind].tech
		var owners := []
		for n in Tech.LEVELS_NODES:
			if n.kinds.has(kind):
				owners.append(n.id)
		t.check(owners == [want], "%s opened by %s: %s" % [kind, want, str(owners)])

func test_levels_nodes_prereqs_earlier(t) -> void:
	var tech = Tech.new()
	var seen := {}
	var cells := {}
	for n in Tech.NODES + Tech.JOBS_NODES + Tech.TRANSPORT_NODES:
		seen[n.id] = true
		cells["%d,%d" % [int(n.col), int(n.row)]] = n.id
	for n in Tech.LEVELS_NODES:
		t.check(not seen.has(n.id), "unique id %s" % n.id)
		for r in n.req:
			t.check(seen.has(r), "%s needs %s, which is known and earlier" % [n.id, r])
			t.check(int(tech.node(r).col) < int(n.col), "%s prereq %s sits to the left" % [n.id, r])
			t.check(tech.node_stage(r) <= int(n.stage), "%s prereq %s is no later a stage" % [n.id, r])
		seen[n.id] = true
		var cell := "%d,%d" % [int(n.col), int(n.row)]
		t.check(not cells.has(cell), "%s cell %s free (%s)" % [n.id, cell, str(cells.get(cell, ""))])
		cells[cell] = n.id
		t.check(int(n.cost) > 0 and String(n.name) != "" and String(n.desc) != "", "%s has cost, name, desc" % n.id)
		t.check(int(n.stage) >= 3 and int(n.stage) <= 8, "%s stage %d" % [n.id, int(n.stage)])
	t.check(Tech.NODES.size() == 34, "the main tree is unchanged (34)")

func test_levels_tech_off_by_default(t) -> void:
	var tech = Tech.new()
	var ids := []
	for n in tech.nodes():
		ids.append(n.id)
	t.check(not ids.has("brickmaking") and not ids.has("arcologies"), "levels nodes hidden while levels are off")
	tech.unlock("mining")
	t.check(not tech.available("brickmaking") and tech.set_current("brickmaking") == "unknown", "brickmaking not researchable while off")
	t.check(not tech.kind_unlocked("kiln") and not tech.level_unlocked(3) and tech.level_unlocked(2), "no kiln, no L3 while off")
	tech.unlock_all(true)
	t.check(not tech.unlocked("brickmaking"), "unlock_all leaves the levels nodes alone while off")
	var d: Dictionary = tech.to_dict()
	t.check(not str(d).contains("brickmaking"), "a save with levels off never names them")
	# On: stage 3 open, stage 4 after the charter, 5+ closed, everything in a sandbox.
	var on = Tech.new()
	on.levels_switch_on()
	on.unlock("mining")
	t.check(on.available("brickmaking") and on.set_current("brickmaking") == "", "brickmaking researchable once on")
	on.unlock("brickmaking")
	t.check(on.kind_unlocked("kiln") and on.level_unlocked(3) and not on.level_unlocked(4), "kiln and L3 open")
	t.check(not on.available("cement") and on.set_current("cement") == "needs the town charter (Town Hall)", "cement waits for the charter: %s" % on.set_current("cement"))
	on.chartered = true
	t.check(on.available("cement"), "cement open once chartered")
	t.check(on.stage_open(4) and not on.stage_open(5) and not on.stage_open(6) and not on.stage_open(8), "stages 5-8 closed")
	t.check(on.set_current("skyscrapers") == "not in the game yet", "their level cards say so: %s" % on.set_current("skyscrapers"))
	on.unlock_all(true)
	t.check(on.unlocked("high_rise") and not on.unlocked("skyscrapers") and not on.unlocked("arcologies"), "unlock_all opens open stages only")
	var sb = Tech.new()
	sb.levels_switch_on()
	sb.sandbox = true
	sb.unlock_all(true)
	var all_done := true
	for n in Tech.LEVELS_NODES:
		all_done = all_done and sb.unlocked(n.id)
	t.check(all_done and sb.level_unlocked(7), "sandbox /unlockall opens every stage")

func test_levels_level_unlocked_reason(t) -> void:
	var c := FakeColony.new()
	c.tech = Tech.new()
	t.check(Levels.level_unlocked(c, "house", 2) == "", "L2 needs no tech")
	t.check(Levels.level_unlocked(c, "house", 3) == "research Brickmaking first", "L3 reason: %s" % Levels.level_unlocked(c, "house", 3))
	t.check(Levels.level_unlocked(c, "house", 6) == "not in the game yet", "L6 reason: %s" % Levels.level_unlocked(c, "house", 6))
	t.check(Levels.level_unlocked(c, "crate", 1) == "no such level" and Levels.level_unlocked(c, "forager", 4) == "no such level", "off the ladder")
	c.tech.levels_switch_on()   # LEVELS_NODES are unknown to unlock() until the levels research is live
	c.tech.unlock("brickmaking")
	t.check(Levels.level_unlocked(c, "house", 3) == "", "L3 open with brickmaking")
	t.check(Levels.level_unlocked(c, "wind_turbine", 2) != "", "wind L2 needs steelmaking")

# --- Stats and shapes ----------------------------------------------------------------------------------------------

func test_levels_def_at_base_is_the_row(t) -> void:
	for kind in Levels.FAMILY:
		if not Defs.has_kind(kind):
			continue
		var b := {"kind": kind}
		t.check(Levels.lv(b) == Levels.base_level(kind), "%s without lv loads at its base level" % kind)
		t.check(Levels.eff(b) == Defs.bdef(kind), "%s at its base level is its own Defs row" % kind)
		t.check(Levels.load_mult(b) == 1, "%s LOAD 1 at the base" % kind)
	t.check(Levels.lv({"kind": "shelter"}) == 0 and Levels.lv({"kind": "stone_house"}) == 2 and Levels.lv({"kind": "crate"}) == -1, "base levels")
	t.check(Levels.lv({"kind": "house", "lv": 4.0}) == 4, "lv from JSON (float) reads as int")
	var h5 := Levels.def_at("house", 5)
	t.check(h5.beds == 100 and h5.size == Vector2i(3, 3) and h5.power_use == 10 and h5.name == "High-rise" and not h5.wood, "house L5: %s" % str(h5))
	var s3 := Levels.def_at("sawmill", 3)
	t.check(s3.cap == 4 and s3.speed == 200 and s3.out_mult == 4 and s3.load == 2 and s3.power_use == 5 and s3.name == "Powered sawmill", "sawmill L3: %s" % str(s3))
	t.check(Levels.def_at("mine", 4).cap == 9 and Levels.def_at("farm", 7).cap == 4, "mine and farm worker rows")
	var p7 := Levels.def_at("coal_generator", 7)
	t.check(p7.power_gen == 4000 and p7.fuel_ps == 0 and not p7.has("craft") and p7.name == "Fusion reactor", "fusion needs no fuel")
	t.check(Levels.def_at("coal_generator", 6).power_gen == 1000 and Levels.SOLAR.night == 300, "solar tower")
	t.check(Levels.def_at("storage", 7).store == 80000 and Levels.def_at("warehouse", 3).name == "Brick depot", "storage rows")
	t.check(Levels.level_name("mill", 4) == "Flour factory" and Levels.level_name("mill", 2) == "Stone mill" and Levels.level_name("kiln", 7) == "Brick fabricator", "works names")
	t.check(Levels.econ_mult_bp("house", 1) == 10000 and Levels.econ_mult_bp("house", 5) == 166666 and Levels.econ_mult_bp("mill", 4) == 80000, "econ weight")
	t.check(Levels.burns({"kind": "house"}) and not Levels.burns({"kind": "house", "lv": 2}) and not Levels.burns({"kind": "kiln"}), "L1 wood burns, L2 never, kiln fireproof")
	t.check(Levels.look({"kind": "house", "lv": 5}) == "homes_5" and Levels.look({"kind": "sawmill", "lv": 4}) == "works_4:sawmill" and Levels.look({"kind": "crate"}) == "crate", "look keys")
	t.check(Levels.apply_upgrade(null, {"id": -1, "to": 2}) == "no such building", "no colony, no upgrade (the live flow: tests/test_levels_sim.gd)")

func test_levels_next_level_shape(t) -> void:
	var keys := ["lv", "name", "cost", "work", "tech", "size", "beds", "store", "out_mult", "power"]
	var n := Levels.next_level("house", 1)
	t.check(n.keys() == keys, "next_level keys: %s" % str(n.keys()))
	var step := _sub(_row("stone_house"), _row("house"))
	for i in step.size():
		step[i] = maxi(0, int(step[i]))
	t.check(n.lv == 2 and n.name == "Stone house" and n.cost == step and n.size == Vector2i(3, 3) and n.beds == 12 and n.tech == "", "house -> stone house: %s" % str(n))
	var k := Levels.next_level("sawmill", 2)
	t.check(k.lv == 3 and k.tech == "brickmaking" and k.out_mult == 4 and k.power == 5, "sawmill -> L3: %s" % str(k))
	t.check(Levels.next_level("coal_generator", 5).power < 0, "a power plant's next level is a net gain")
	t.check(Levels.next_level("house", 7).is_empty() and Levels.next_level("crate", 1).is_empty() and Levels.next_level("wind_turbine", 3).is_empty() and Levels.next_level("forager", 3).is_empty(), "{} at the top")

# --- Growth --------------------------------------------------------------------------------------------------------

func test_levels_growth_signal(t) -> void:
	var c := FakeColony.new()
	c.tech = Tech.new()
	var h := {"kind": "house", "x": 10, "y": 10, "w": 2, "h": 2, "done": true}
	var d := LG.desirability(c, h)
	t.check(d.score == 50 and d.need == 30 and d.block == "" and d.parts == [["land", 50]], "house: flat land 50, need 30: %s" % str(d))
	var m := LG.desirability(c, {"kind": "mill", "x": 0, "y": 0, "w": 2, "h": 2, "done": true})
	t.check(m.score == 30 and m.need == 30, "industry land capped at 30: %s" % str(m))
	t.check(LG.desirability(c, {"kind": "house", "done": false}).block == "locked", "unfinished: locked")
	t.check(LG.desirability(c, {"kind": "house", "done": true, "up": 2}).block == "locked", "upgrading: locked")
	t.check(LG.desirability(c, {"kind": "house", "done": true, "fire": 3}).block == "burning", "burning")
	t.check(LG.desirability(c, {"kind": "house", "lv": 7, "done": true}).block == "locked", "top level")
	var s := {"kind": "house", "lv": 2, "x": 10, "y": 10, "w": 3, "h": 3, "done": true}
	t.check(LG.desirability(c, s).block == "locked", "L3 locked without brickmaking")
	c.tech.levels_switch_on()
	c.tech.unlock("brickmaking")
	t.check(LG.desirability(c, s).block == "no_road", "L3 needs a road on the ring")
	c.roads["13,11"] = true
	t.check(LG.desirability(c, s).block == "" and LG.desirability(c, s).need == 40, "road on the ring: wanted at 40")
	t.check(LG.services_covering(c, s) == [], "no services")
	c.buildings = [{"kind": "well", "x": 14, "y": 14, "w": 1, "h": 1, "done": true}, {"kind": "well", "x": 90, "y": 90, "w": 1, "h": 1, "done": true}]
	t.check(LG.services_covering(c, s) == ["well"], "one well in range")
	var lot := LG.lot_desirability(c, 30, 30, "house", 3)
	t.check(lot.need == 40 and lot.block == "no_road" and lot.score == 50, "lot: %s" % str(lot))
	t.check(LG.CAUSES.has(d.parts[0][0]), "part causes are known ids")

## A colony with every level tech known and a road on the ring of the 3x3 lot at (10, 10).
func _grown_colony() -> FakeColony:
	var c := FakeColony.new()
	c.tech = Tech.new()
	c.tech.levels_switch_on()
	c.tech.unlock_all(true)
	for n in Tech.LEVELS_NODES:
		c.tech.done[n.id] = true
	c.roads["13,11"] = true
	return c

func _svc(kind: String, x: int, y: int, done: bool = true) -> Dictionary:
	var s := Defs.row_lv(kind).size as Vector2i
	return {"kind": kind, "x": x, "y": y, "w": s.x, "h": s.y, "done": done}

## Rule: services count different kinds. Three wells and a hall are two services, in any building order; an
## unfinished or far school is none; each home level names the kind it misses.
func test_levels_services_count_kinds(t) -> void:
	var c := _grown_colony()
	var wells := [_svc("well", 14, 14), _svc("well", 8, 14), _svc("well", 14, 8)]
	c.buildings = wells + [_svc("town_hall", 20, 10)]
	var h := {"id": 9, "kind": "house", "lv": 5, "x": 10, "y": 10, "w": 3, "h": 3, "done": true, "own": 3}
	t.check(LG.services_covering(c, h) == ["well", "town_hall"], "3 wells and a hall = 2 kinds: %s" % str(LG.services_covering(c, h)))
	var back: Array = c.buildings.duplicate()
	back.reverse()
	c.buildings = back
	t.check(LG.services_covering(c, h) == ["well", "town_hall"], "building order does not matter")
	c.buildings = wells + [_svc("town_hall", 20, 10), _svc("school", 16, 10, false), _svc("clinic", 40, 10)]
	t.check(LG.services_missing(c, h) == ["school", "clinic"], "a site and a clinic 29 tiles off do not count")
	for lv in range(3, 7):
		var need: int = LG.SVC_NEED[lv + 1]
		for n in LG.SVC_KINDS.size() + 1:
			c.buildings = []
			for i in n:
				c.buildings.append(_svc(LG.SVC_KINDS[i], 14, 14))
			t.check((LG.services_covering(c, h).size() < need) == (LG.services_text(LG.services_missing(c, h), lv + 1) != ""),
				"L%d with %d kinds: the text shows exactly when the rule blocks" % [lv + 1, n])
	t.check(LG.services_text(["clinic"], 7) == "needs a clinic nearby", LG.services_text(["clinic"], 7))
	t.check(LG.services_text(["school", "clinic"], 7) == "needs a school and a clinic nearby", LG.services_text(["school", "clinic"], 7))
	t.check(LG.services_text(["school", "clinic"], 6) == "needs 1 more service nearby: a school or a clinic", LG.services_text(["school", "clinic"], 6))
	t.check(LG.services_text(LG.SVC_KINDS, 5) == "needs 2 more services nearby: a well, a town hall, a school or a clinic", LG.services_text(LG.SVC_KINDS, 5))
	t.check(LG.services_of(LG.services_mask(["town_hall", "clinic"])) == ["town_hall", "clinic"] and LG.services_of(0) == [], "mask round trip")
	# The panel says what the rule says.
	c.buildings = wells
	h.lv = 4
	c.power = FakePower.new()
	var d := LG.desirability(c, h)
	t.check(d.block == "few_services" and int(d.miss) == LG.services_mask(["town_hall", "school", "clinic"]), "L5 with 3 wells: held back: %s" % str(d))
	var st := LevelsPanel.state(c, h)
	t.check(st.lines.has("Held back: it needs 1 more service nearby: a town hall, a school or a clinic"), "panel: %s" % str(st.lines))
	c.buildings.append(_svc("clinic", 16, 10))
	t.check(LG.desirability(c, h).block == "", "a clinic makes the second kind: %s" % str(LG.desirability(c, h)))

# --- Commands, Defs, saves -----------------------------------------------------------------------------------------

func test_levels_commands_and_defs(t) -> void:
	t.check(Commands.upgrade(5, 3, 2) == {"type": "upgrade", "tick": 5, "id": 3, "to": 2, "by": 0}, "upgrade shape: %s" % str(Commands.upgrade(5, 3, 2)))
	t.check(Commands.upgrade_cancel(5, 3, 1) == {"type": "upgrade_cancel", "tick": 5, "id": 3, "by": 1}, "upgrade_cancel shape")
	t.check(not Commands.place(1, "house", 2, 3).has("lv") and int(Commands.place(1, "house", 2, 3, 2).lv) == 2, "place lv only when given")
	t.check(Commands.scope_of("upgrade") == Commands.PLAYER and Commands.scope_of("upgrade_cancel") == Commands.PLAYER, "upgrade commands are PLAYER scope (dispatch lands with LV-B)")
	t.check(Defs.RES_COUNT == 27 and Defs.RES_COUNT_LV == 27 and Defs.RES_NAMES.size() == 27, "level goods live since LV-B")
	t.check(Defs.RES_IDS_LV.size() == 27 and Defs.RES_NAMES_LV.size() == 27 and Defs.RES_IDS_LV == Defs.RES_IDS, "LV names are the live ones")
	t.check(Defs.RES_IDS_LV[R.BRICKS] == "bricks" and Defs.RES_IDS_LV[R.ALLOY] == "alloy" and R.ALLOY == 26, "level goods 22-26")
	for kind in Defs.BUILDINGS_LEVELS:
		var row: Dictionary = Defs.BUILDINGS_LEVELS[kind]
		t.check(Defs.has_kind(kind) == Defs.TOWN_PLANTS.has(kind) and not Defs.BUILD_ORDER.has(kind) and not Defs.BUILD_ORDER_S3.has(kind) and not Defs.BUILD_ORDER_MODERN.has(kind), "%s: only what the town may build can be placed" % kind)
		t.check(row.cost.size() == Defs.RES_COUNT_LV and row.size == Vector2i(2, 2) and int(row.cap) == 2 and row.has("craft"), "%s row shape" % kind)
		t.check(Levels.family(kind) == "works", "%s is a works kind" % kind)
	t.check(Defs.is_nuisance("steel_mill") and Defs.is_nuisance("kiln") and not Defs.is_nuisance("glassworks"), "nuisance flags")
	t.check(Defs.svc_radius("well") == 12 and Defs.is_svc("town_hall") and Defs.svc_radius("school") == 16 and Defs.svc_radius("clinic") == 16 and not Defs.is_svc("house"), "service radii")

func test_levels_old_save_loads(t) -> void:
	var text := FileAccess.get_file_as_string(OLD_SAVE)
	t.check(text.length() > 1000, "fixture readable (%d chars)" % text.length())
	var s = Sim.new()
	var err: String = SaveSystem.from_json(text, s)
	t.check(err == "", "old save loads: '%s'" % err)
	if err != "":
		return
	var c = s.colony
	for b in c.buildings:
		t.check(not b.has("lv") and Levels.lv(b) == Levels.base_level(b.kind), "%s keeps its base level" % b.kind)
		if Levels.has_levels(b.kind):
			t.check(Levels.eff(b) == Defs.bdef(b.kind), "%s reads its own row" % b.kind)
	t.check(c.tech.levels_on and not str(c.tech.to_dict()).contains("brickmaking"), "levels on after load (LV-B), nothing researched")
	for i in 30:
		s.step()
	var again: String = SaveSystem.to_json(s, 1)
	t.check(not again.contains("\"lv\"") and not again.contains("brickmaking") and not again.contains("bricks"), "the re-save has no level keys")

# --- Source scan ---------------------------------------------------------------------------------------------------

## No floats, RNG or wall clock in sim/levels*.gd (doc 4: the sim/econ rule). Strings and comments are stripped first.
func test_levels_no_float_rng_clock(t) -> void:
	var banned := RegEx.new()
	banned.compile("\\b(float|randf|randi|randf_range|randi_range|randomize|RandomNumberGenerator|Time|OS|sqrt|pow|exp|sin|cos|tan|lerp|lerpf|INF|NAN|PI|TAU|Vector2|Vector3|snapped|floor|ceil|round|fmod|fposmod)\\b")
	var flit := RegEx.new()
	flit.compile("(?<![\\w.])(\\d+\\.\\d*|\\.\\d+)(e[+-]?\\d+)?(?![\\w.])|\\b\\d+e[+-]?\\d+\\b")
	var strs := RegEx.new()
	strs.compile("\"(\\\\.|[^\"\\\\])*\"")
	var hits: Array = []
	for path in ["res://sim/levels.gd", "res://sim/levels_growth.gd"]:
		var src := FileAccess.get_file_as_string(path)
		t.check(src.length() > 500, "%s readable" % path)
		var ln := 0
		for line in src.split("\n"):
			ln += 1
			var code := strs.sub(line, "\"\"", true)
			var hashp := code.find("#")
			if hashp >= 0:
				code = code.substr(0, hashp)
			var m := banned.search(code)
			if m != null:
				hits.append("%s:%d %s" % [path.get_file(), ln, m.get_string()])
			var f := flit.search(code)
			if f != null:
				hits.append("%s:%d float literal %s" % [path.get_file(), ln, f.get_string()])
	t.check(hits.is_empty(), "integer-only levels code: %s" % str(hits))
