extends RefCounted
## lane lv-port (briefs/lv-port.md step 4 a/b): where building levels (v0.2.4) meet main's navy and air game.
## a. Levels output scaling never reaches a ship or plane craft order. The parts (light/heavy hulls, marine engines,
##    airframes, aero engines, naval guns, bomb racks) come from the vehicle factory and arms factory "crafts" menus,
##    which have no level family; arrive_crafts / finish_crafts read the kind's own Defs row, so one public order is
##    one cycle, its row's inputs once and row.n parts once, even if the building carries a stray "lv" key.
## b. Docks, harbours, airports, radar posts, coastal and AA guns (and the factories above) get no level family, and
##    every Levels query on every placeable building kind (the Defs BUILDINGS* tables + the transport rows) at levels
##    -1..8 answers without a script error.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Commands = preload("res://sim/commands.gd")
const Industry = preload("res://sim/industry.gd")
const Levels = preload("res://sim/levels.gd")
const ArmsScr = preload("res://sim/army/arms.gd")
const TIA = preload("res://tests/test_industry_arms.gd")
const R = Defs.Res
const A = ArmsScr.Arms

const NAVY_AIR := ["dock", "harbour", "airport", "radar_post", "coastal_gun", "aa_gun", "vehicle_factory",
	"arms_factory", "vehicle_depot"]

## Every building kind the game knows: Defs.BUILDINGS (a static var), each BUILDINGS* Dictionary constant of Defs
## and the transport rows.
static func _all_kinds() -> Array:
	var seen := {}
	for kind in Defs.BUILDINGS:
		seen[String(kind)] = true
	var consts: Dictionary = (Defs as Script).get_script_constant_map()
	for k in consts:
		if String(k).begins_with("BUILDINGS") and consts[k] is Dictionary:
			for kind in consts[k]:
				if Defs.has_kind(String(kind)):   # BUILDINGS_LEVELS rows are not placeable kinds (no bdef)
					seen[String(kind)] = true
	for kind in Defs.transport_rows():
		seen[String(kind)] = true
	var out := seen.keys()
	out.sort()
	return out

static func _fake(kind: String) -> Dictionary:
	var d := Defs.bdef(kind)
	var sz: Vector2i = d.get("size", Vector2i(1, 1))
	return {"id": 1, "kind": kind, "x": 0, "y": 0, "w": sz.x, "h": sz.y, "done": true, "own": 0}

# --- b. no level family for the navy / air kinds; every kind answers every query ------------------------------------

func test_lvport_navy_air_kinds_have_no_levels(t) -> void:
	for kind in NAVY_AIR:
		t.check(Defs.has_kind(kind), "%s is a building kind on this tree" % kind)
		var b := _fake(kind)
		t.check(not Levels.has_levels(kind) and Levels.family(kind) == "", "%s has no level family" % kind)
		t.check(Levels.max_level(kind) == -1 and Levels.base_level(kind) == -1, "%s has no level range" % kind)
		t.check(Levels.next_level(kind, 1).is_empty() and Levels.next_level(kind, 0).is_empty(), "%s offers no next level" % kind)
		t.check(Levels.look(b) == kind, "%s draws as itself (look '%s')" % [kind, Levels.look(b)])
		t.check(Levels.row(b) == Defs.bdef(kind), "%s runs on its own Defs row" % kind)
		t.check(Levels.trip(b) == Defs.CARRY_MAX and Levels.out_cap(b) == Defs.OUTPUT_CAP, "%s keeps today's trip / output cap" % kind)
		t.check(Levels.can_upgrade(null, b, 2) != "", "%s: no upgrade without a colony" % kind)
		for l in range(-1, 9):
			t.check(not Levels.valid_level(kind, l), "%s L%d is not a level" % [kind, l])
			t.check(Levels.def_at(kind, l) == Defs.row_lv(kind), "%s def_at(L%d) is its own row" % [kind, l])
			t.check(Levels.econ_mult_bp(kind, l) == 0 and Levels.out_mult(kind, l) == 0, "%s L%d has no level weight" % [kind, l])

func test_lvport_every_kind_answers_every_level_query(t) -> void:
	var kinds := _all_kinds()
	t.check(kinds.size() > 60, "walked %d kinds" % kinds.size())
	for kind in NAVY_AIR:
		t.check(kinds.has(kind), "the walk includes %s" % kind)
	var leveled := 0
	for kind in kinds:
		var b := _fake(kind)
		var fam := Levels.family(kind)
		var _l := Levels.lv(b)
		var _r := Levels.row(b)
		var _e := Levels.eff(b)
		var _lk := Levels.look(b)
		var _bu := Levels.burns(b)
		var _lm := Levels.load_mult(b)
		var _tr := Levels.trip(b)
		var _oc := Levels.out_cap(b)
		for l in range(-1, 9):
			var _v := Levels.valid_level(kind, l)
			var _n := Levels.next_level(kind, l)
			var _m := Levels.econ_mult_bp(kind, l)
			var _o := Levels.out_mult(kind, l)
			var _d := Levels.def_at(kind, l)
			if Levels.valid_level(kind, l):
				var _s := Levels.size(kind, l)
				var _nm := Levels.level_name(kind, l)
				var _c := Levels.cost(kind, l)
				var _w := Levels.workers(kind, l)
				var _pu := Levels.power_use(kind, l)
		if fam != "":
			leveled += 1
			t.check(Levels.max_level(kind) >= Levels.min_level(kind), "%s has a level range" % kind)
	t.check(leveled > 20, "%d kinds with levels walked" % leveled)
	for kind in Levels.FAMILY:
		t.check(not Defs.has_kind(kind) or kinds.has(kind), "the walk includes level kind %s" % kind)

func test_lvport_upgrade_command_refuses_navy_kinds(t) -> void:
	var h = TIA.new()
	var s = h._sim(["steelmaking", "combustion", "motor_vehicles", "naval_yards", "aviation"])
	var c = s.colony
	var id: int = h._build(t, s, "vehicle_factory")
	if id <= 0:
		return
	var b = c.building(id)
	t.check(Levels.can_upgrade(c, b, 2) == "this building has no levels", "can_upgrade says '%s'" % Levels.can_upgrade(c, b, 2))
	h._cmd(s, Commands.upgrade(s.tick, id, 2))
	b = c.building(id)
	t.check(b != null and not b.has("lv") and not b.has("up"), "the upgrade command left the vehicle factory as it was")

# --- a. ship / plane craft orders: one order, one cycle, row.n parts ----------------------------------------------

## One crafts cycle of building `id` driven straight through Industry (no worker walk). Returns the row index (-1 =
## pick_row found nothing).
static func _cycle(c, id: int) -> int:
	var b = c.building(id)
	var i := Industry.pick_row(c, b, Levels.row(b))
	if i < 0:
		return -1
	var a := {"task": {"k": "craft", "s": "go", "b": id, "rc": i}, "work": 0}
	Industry.arrive_crafts(c, a, b)
	if not a.task.get("w", false):
		return -2
	Industry.finish_crafts(c, a, b)
	return i

func test_lvport_hull_and_airframe_orders_not_multiplied(t) -> void:
	var h = TIA.new()
	var s = h._sim(["steelmaking", "combustion", "motor_vehicles", "naval_yards", "aviation"])
	var c = s.colony
	var arms = h._armoury(c)
	var id: int = h._build(t, s, "vehicle_factory")
	if id <= 0:
		return
	var b = c.building(id)
	b["lv"] = 5   # a stray level key (never set by the game on this kind) must not scale a craft order either
	t.check(Levels.row(b) == Defs.bdef("vehicle_factory"), "a stray lv still reads the factory's own row")
	for item in [A.HULL_LIGHT, A.ENGINE_MARINE, A.AIRFRAME, A.AERO_ENGINE]:
		var row := {}
		for r in Defs.bdef("vehicle_factory").crafts:
			if bool(r.get("arms", false)) and int(r.out) == int(item):
				row = r
		t.check(not row.is_empty(), "vehicle factory has a row for arms %d" % item)
		if row.is_empty():
			continue
		for e in row["in"]:
			b.inp[int(e[0])] = int(e[1]) * 3   # inputs for three cycles on hand
		var before: Array = b.inp.duplicate()
		var t0: int = arms.total(int(item))
		arms.queue_add(int(item), 1)
		var i := _cycle(c, id)
		t.check(i >= 0, "arms %d: a cycle ran (row %d)" % [item, i])
		t.check(arms.total(int(item)) - t0 == int(row.n), "arms %d: one order made %d (row.n %d)" % [item, arms.total(int(item)) - t0, int(row.n)])
		for e in row["in"]:
			var used: int = int(before[int(e[0])]) - int(b.inp[int(e[0])])
			t.check(used == int(e[1]), "arms %d: used %d of res %d, row says %d" % [item, used, int(e[0]), int(e[1])])
		t.check(arms.queue_size() == 0, "arms %d: the order is filled, %d left" % [item, arms.queue_size()])
		t.check(_cycle(c, id) == -1, "arms %d: no second cycle without an order" % item)
		for e in row["in"]:
			b.inp[int(e[0])] = 0

## lv-port: the merge brought main's navy/air rows in with 22 goods; every placeable kind's cost must hold RES_COUNT
## entries (catalog_modern and the build costs index 0..RES_COUNT-1).
func test_lvport_every_cost_row_holds_every_good(t) -> void:
	var short := []
	for kind in _all_kinds():
		var d: Dictionary = Defs.bdef(kind)
		if d.has("cost") and (d.cost as Array).size() != Defs.RES_COUNT:
			short.append("%s:%d" % [kind, (d.cost as Array).size()])
	t.check(short.is_empty(), "cost rows short of RES_COUNT %d: %s" % [Defs.RES_COUNT, str(short)])
	t.check(Defs.catalog_modern().size() > 0, "catalog_modern builds")
	t.check(Defs.catalog_army().size() > 0, "catalog_army builds")
