extends RefCounted
## v0.2.4 LV-B2: what a building's level does in the running sim (sim/levels.gd row / trip / out_cap / solar_now,
## research/building-levels.md 2.1-2.7). Pre-level buildings (no "lv" key) read their Defs row unchanged. A works
## level runs SPEED faster and takes / gives BATCH x per cycle; a cycle dropped after the level changed gives back
## what it took. Storage L2+ gets Big storage on its own row. Trips and the output cap scale by LOAD. Beds follow
## the level. Plants: stokers = workers, fuel lasts FUEL_PS / GEN, solar day / night / storm, fusion flat; homes
## and stores at a power level draw power with nobody working there.

const Defs = preload("res://sim/defs.gd")
const Levels = preload("res://sim/levels.gd")
const Industry = preload("res://sim/industry.gd")
const PowerScr = preload("res://sim/power.gd")
const TB = preload("res://tests/test_bridges.gd")
const R = Defs.Res

# --- Helpers -------------------------------------------------------------------------------------------------------

## Place and finish `kind` near home (first free spot on a small spiral); null if nowhere fits.
static func _built(c, h: Vector2i, kind: String):
	for oy in range(10, 34, 4):
		for ox in range(10, 22, 4):
			var id: int = c.place(kind, h.x + ox, h.y + oy)
			if id > 0:
				c.debug_complete(id)
				return c.building(id)
	return null

## A worker on `k` at b: a copy of the first colonist (every field the sim reads), not in c.agents.
static func _agent(c, k: String, b) -> Dictionary:
	var a: Dictionary = c.agents[0].duplicate(true)
	a.task = {"k": k, "s": "go", "b": int(b.id)}
	a.work = 0
	a.path = []
	a.wait = 0
	return a

## True when b runs on a "recipe" (sawmill, mill, bakery, weaver: colony.gd's "mill" task), false for "craft".
static func _recipe(b) -> bool:
	return Defs.bdef(String(b.kind)).has("recipe")

static func _arrive(c, a: Dictionary, b) -> void:
	if _recipe(b):
		c._arrive(a)
	else:
		Industry.arrive_craft(c, a)

## Finish the cycle now (a "mill" cycle ends when its work runs out; a craft cycle by its finish call).
static func _finish(c, a: Dictionary, b) -> void:
	if _recipe(b):
		a.work = 0
		c._work(a)
	else:
		Industry.finish_craft(c, a)

static func _release(c, a: Dictionary, b) -> void:
	if _recipe(b):
		c._release(a)
	else:
		Industry.release_craft(c, a)

## One cycle by hand: arrive (takes the inputs, sets the work), then finish. Returns [work, taken, made].
static func _cycle(c, b, r_in: int, r_out: int) -> Array:
	var a := _agent(c, "mill" if _recipe(b) else "craft", b)
	var in0 := int(b.inp[r_in])
	var out0 := int(b.out[r_out])
	_arrive(c, a, b)
	var work := int(a.work)
	var taken := in0 - int(b.inp[r_in])
	_finish(c, a, b)
	return [work, taken, int(b.out[r_out]) - out0]

static func _set_lv(c, b, level: int) -> void:
	c.set_lv(b, level if level > 0 else -1)

# --- Rows: no lv = the Defs row ------------------------------------------------------------------------------------

func test_lvb2_rows_fast_path_and_scaling(t) -> void:
	for kind in ["sawmill", "house", "warehouse", "coal_generator", "mine", "farm"]:
		var b := {"kind": kind}
		t.check(Levels.row(b) == Defs.bdef(kind), "%s without lv reads its Defs row" % kind)
		t.check(Levels.trip(b) == Defs.CARRY_MAX and Levels.out_cap(b) == Defs.OUTPUT_CAP, "%s trip and out cap unchanged" % kind)
	var s3 := {"kind": "sawmill", "lv": 3}
	t.check(Levels.speed_of(Levels.row(s3)) == 200 and Levels.batch_of(Levels.row(s3)) == 1, "sawmill L3 speed 200 batch 1")
	t.check(Levels.trip(s3) == Defs.CARRY_MAX * 2 and Levels.out_cap(s3) == Defs.OUTPUT_CAP * 2, "sawmill L3 LOAD 2: trip %d" % Levels.trip(s3))
	var s7 := {"kind": "sawmill", "lv": 7}
	t.check(Levels.batch_of(Levels.row(s7)) == 8 and Levels.trip(s7) == Defs.CARRY_MAX * 32, "sawmill L7 batch 8, LOAD 32")
	t.check(Levels.speed_of(Defs.bdef("sawmill")) == 100 and Levels.batch_of(Defs.bdef("sawmill")) == 1, "a Defs row is speed 100 batch 1")
	var g3 := Levels.row({"kind": "coal_generator", "lv": 3})
	t.check(not g3.has("speed") and not g3.has("batch") and int(g3.cap) == 2, "plant L3: no speed / batch, 2 stokers (%s)" % str(g3.get("cap")))
	t.check(int(g3.craft.out_n) == 800 / 60, "plant L3 fuel per coal = FUEL_PS / GEN = %d s" % int(g3.craft.out_n))
	t.check(int(Defs.bdef("coal_generator").craft.out_n) == 450 / 10, "L1 fuel per coal is today's 45 s")

# --- Works: speed and batch ----------------------------------------------------------------------------------------

func test_lvb2_craft_speed_and_batch(t) -> void:
	var r: Array = TB.arena(5150)
	var c = r[1]
	var b = _built(c, r[2], "sawmill")
	t.check(b != null, "sawmill placed")
	if b == null:
		return
	b.inp[R.LOGS] = 100
	var l1 := _cycle(c, b, R.LOGS, R.PLANKS)
	t.check(l1[1] == 1 and l1[2] == Defs.SAWMILL_PLANKS_PER_LOG and l1[0] == Defs.SAWMILL_TICKS * 100, "L1: 1 log -> %d planks, work %d" % [l1[2], l1[0]])
	_set_lv(c, b, 3)
	var l3 := _cycle(c, b, R.LOGS, R.PLANKS)
	t.check(l3[1] == 1 and l3[2] == l1[2] and l3[0] * 2 == l1[0], "L3: same batch, half the work (%d vs %d)" % [l3[0], l1[0]])
	_set_lv(c, b, 5)
	var l5 := _cycle(c, b, R.LOGS, R.PLANKS)
	t.check(l5[1] == 2 and l5[2] == 2 * l1[2] and l5[0] * 2 == l1[0], "L5: 2 logs -> %d planks in half the work (%d)" % [l5[2], l5[0]])
	_set_lv(c, b, 6)
	var l6 := _cycle(c, b, R.LOGS, R.PLANKS)
	t.check(l6[1] == 4 and l6[2] == 4 * l1[2] and l6[0] * 4 == l1[0], "L6: 4 logs -> %d planks in a quarter of the work (%d)" % [l6[2], l6[0]])
	_set_lv(c, b, 7)
	var l7 := _cycle(c, b, R.LOGS, R.PLANKS)
	t.check(l7[1] == 8 and l7[2] == 8 * l1[2], "L7: batch 8 (took %d, made %d)" % [l7[1], l7[2]])
	# Per worker-tick (made / work, cross-multiplied): speed x batch = L3 2x L1, L5 4x, L6 16x (cap x speed x batch is
	# the level's whole lift).
	t.check(int(l3[2]) * int(l1[0]) == 2 * int(l1[2]) * int(l3[0]) and int(l5[2]) * int(l1[0]) == 4 * int(l1[2]) * int(l5[0])
		and int(l6[2]) * int(l1[0]) == 16 * int(l1[2]) * int(l6[0]), "rate per worker x2 (L3), x4 (L5), x16 (L6)")
	# Fully staffed L3 = out_mult (4) x a full L1 (doc: cap 4 / 2 x speed 2).
	var cap1 := int(Defs.bdef("sawmill").cap)
	var d3 := Levels.def_at("sawmill", 3)
	t.check(int(d3.cap) * int(l3[2]) * int(l1[0]) == int(d3.out_mult) * cap1 * int(l1[2]) * int(l3[0]),
		"a fully staffed L3 (%d workers) makes %dx a full L1 (%d)" % [int(d3.cap), int(d3.out_mult), cap1])
	# Not enough for a batch: the cycle does not start and nothing is taken.
	_set_lv(c, b, 5)
	b.inp[R.LOGS] = 1
	var a := _agent(c, "mill", b)
	_arrive(c, a, b)
	t.check(int(b.inp[R.LOGS]) == 1 and a.task.is_empty(), "L5 with 1 log: no cycle, the log stays")
	b.out[R.PLANKS] = 0   # (an output at its cap sends the worker hauling instead)
	b.inp[R.LOGS] = 1
	b.inp_inc[R.LOGS] = 1
	var w := _agent(c, "mill", b)
	w.task = {}
	c._think_worker(w, b)
	t.check(w.task.is_empty() and int(w.wait) == 30, "L5 thinks: 1 of 2 logs, one on the way -> waits (wait %d, task %s)" % [int(w.wait), str(w.task)])
	b.inp_inc[R.LOGS] = 0
	b.inp[R.LOGS] = 2
	w.wait = 0
	c._think_worker(w, b)
	t.check(String(w.task.get("k", "")) == "mill", "L5 thinks: 2 logs -> goes to work (%s)" % str(w.task))

## The craft path (Industry: smelter, machine shop...) scales the same way as the recipe path above.
func test_lvb2_craft_path_smelter(t) -> void:
	var r: Array = TB.arena(5152)
	var c = r[1]
	var h: Vector2i = r[2]
	var id: int = c.place_checked("smelter", h.x + 14, h.y + 30)   # (no tech gate: the row is what is tested)
	t.check(id > 0, "smelter placed")
	if id <= 0:
		return
	c.debug_complete(id)
	var b = c.building(id)
	b.inp[R.IRON_ORE] = 50
	b.inp[R.COAL] = 50
	var l1 := _cycle(c, b, R.IRON_ORE, R.IRON)
	t.check(l1[1] == 1 and l1[2] == 1 and l1[0] == Defs.SMELT_TICKS * 100, "L1: 1 ore -> %d iron, work %d" % [l1[2], l1[0]])
	_set_lv(c, b, 5)
	var coal0 := int(b.inp[R.COAL])
	var l5 := _cycle(c, b, R.IRON_ORE, R.IRON)
	t.check(l5[1] == 2 and coal0 - int(b.inp[R.COAL]) == 2 and l5[2] == 2 and l5[0] * 2 == l1[0],
		"L5: 2 ore + 2 coal -> %d iron in half the work (%d)" % [l5[2], l5[0]])
	var a := _agent(c, "craft", b)
	Industry.arrive_craft(c, a)
	_set_lv(c, b, 6)
	var ore0 := int(b.inp[R.IRON_ORE])
	Industry.release_craft(c, a)
	t.check(int(b.inp[R.IRON_ORE]) - ore0 == 2, "a craft dropped after an upgrade gives back the 2 ore it took")

func test_lvb2_release_gives_back_the_batch_taken(t) -> void:
	var r: Array = TB.arena(5151)
	var c = r[1]
	var b = _built(c, r[2], "sawmill")
	if b == null:
		t.check(false, "sawmill placed")
		return
	_set_lv(c, b, 5)
	b.inp[R.LOGS] = 10
	var a := _agent(c, "mill", b)
	_arrive(c, a, b)
	t.check(int(b.inp[R.LOGS]) == 8 and int(a.task.get("bt", 1)) == 2, "L5 took 2 logs (bt %d)" % int(a.task.get("bt", 1)))
	_set_lv(c, b, 6)   # the level changed mid-cycle
	_release(c, a, b)
	t.check(int(b.inp[R.LOGS]) == 10, "dropped mid-cycle after an upgrade: exactly the 2 logs back (%d)" % int(b.inp[R.LOGS]))
	_set_lv(c, b, 5)
	var f := _agent(c, "mill", b)
	_arrive(c, f, b)
	_set_lv(c, b, 6)
	var o0 := int(b.out[R.PLANKS])
	_finish(c, f, b)
	t.check(int(b.out[R.PLANKS]) - o0 == 2 * Defs.SAWMILL_PLANKS_PER_LOG, "finished after an upgrade: the 2-log batch's planks, not 4 logs' worth")
	# Pre-level cycle: no bt key, same as before levels.
	b.erase("lv")
	var p := _agent(c, "mill", b)
	_arrive(c, p, b)
	t.check(not p.task.has("bt"), "a batch-1 cycle stores no bt (saves and hashes unchanged)")

# --- Storage -------------------------------------------------------------------------------------------------------

func test_lvb2_store_bonus_by_level(t) -> void:
	var r: Array = TB.arena(5152)
	var c = r[1]
	var st = _built(c, r[2], "storage")
	var wh = _built(c, r[2], "warehouse")
	t.check(st != null and wh != null, "storage and warehouse placed")
	if st == null or wh == null:
		return
	t.check(Industry.store_bonus(c, st) == 0 and Industry.store_bonus(c, wh) == 0, "no tech: no bonus")
	c.tech.unlock("big_storage")
	var pct: int = c.tech.bonus_pct("big_storage") - 100
	t.check(pct > 0, "Big storage gives +%d%%" % pct)
	t.check(Industry.store_bonus(c, st) == 0, "storage L1 gets no bonus")
	var wb := int(Defs.bdef("warehouse").store) * pct / 100
	t.check(Industry.store_bonus(c, wh) == wb, "warehouse (L2) bonus unchanged: %d" % wb)
	var cap2: int = c.capacity()
	_set_lv(c, wh, 3)
	var s3 := int(Levels.def_at("warehouse", 3).store)
	t.check(Industry.store_bonus(c, wh) == s3 * pct / 100, "L3 bonus on its own %d" % s3)
	var cap3: int = c.capacity()
	t.check(cap3 - cap2 == (s3 - int(Defs.bdef("warehouse").store)) + (s3 * pct / 100 - wb), "capacity rises by the L3 row and bonus (%d -> %d)" % [cap2, cap3])

# --- Hauling -------------------------------------------------------------------------------------------------------

func test_lvb2_trips_and_output_cap_scale(t) -> void:
	var r: Array = TB.arena(5153)
	var c = r[1]
	var b = _built(c, r[2], "sawmill")
	if b == null:
		t.check(false, "sawmill placed")
		return
	t.check(Levels.out_cap(b) == Defs.OUTPUT_CAP, "L1 output cap %d" % Defs.OUTPUT_CAP)
	for lv in [3, 5, 7]:
		_set_lv(c, b, lv)
		var m := int(Levels.LOAD[lv])
		t.check(Levels.trip(b) == Defs.CARRY_MAX * m and Levels.out_cap(b) == Defs.OUTPUT_CAP * m, "L%d: trip %d, out cap %d (LOAD %d)" % [lv, Levels.trip(b), Levels.out_cap(b), m])

# --- Housing -------------------------------------------------------------------------------------------------------

func test_lvb2_beds_follow_the_level(t) -> void:
	var r: Array = TB.arena(5154)
	var c = r[1]
	var b = _built(c, r[2], "stone_house")
	if b == null:
		t.check(false, "stone house placed")
		return
	var cap0: int = c.housing_capacity()
	_set_lv(c, b, 3)
	var cap3: int = c.housing_capacity()
	t.check(cap3 - cap0 == int(Levels.BEDS[3]) - int(Defs.bdef("stone_house").beds), "L3 beds: %d -> %d" % [cap0, cap3])
	_set_lv(c, b, 5)
	t.check(c.housing_capacity() - cap0 == int(Levels.BEDS[5]) - int(Defs.bdef("stone_house").beds), "L5 beds: %d" % c.housing_capacity())

# --- Power ---------------------------------------------------------------------------------------------------------

func test_lvb2_power_rows(t) -> void:
	var r: Array = TB.arena(5155)
	var c = r[1]
	var g := {"kind": "coal_generator", "id": -1, "fuel": 10, "workers": 1}
	t.check(PowerScr.gen_output(c, g, 50) == int(Defs.bdef("coal_generator").power_gen), "L1 plant gen unchanged")
	g["lv"] = 3
	t.check(PowerScr.gen_output(c, g, 50) == int(Levels.GEN[3]), "L3 plant gen %d" % int(Levels.GEN[3]))
	g["fuel"] = 0
	t.check(PowerScr.gen_output(c, g, 50) == 0, "L3 plant without fuel: 0")
	g["lv"] = 6
	c.storm_now = false
	c.cold_now = false
	var day := PowerScr.gen_output(c, g, 50)
	c.cold_now = true
	var night := PowerScr.gen_output(c, g, 50)
	c.storm_now = true
	var storm := PowerScr.gen_output(c, g, 50)
	t.check(day == 1000 and night == 300 and storm == 500, "solar tower day %d night %d storm %d (no fuel needed)" % [day, night, storm])
	g["lv"] = 7
	t.check(PowerScr.gen_output(c, g, 0) == 4000, "fusion flat 4000 in the storm, no fuel")
	c.storm_now = false
	c.cold_now = false
	t.check(PowerScr.gen_output(c, {"kind": "wind_turbine", "id": -2}, 50) == int(Defs.bdef("wind_turbine").power_gen) * 50 / 100, "wind unchanged")
	# Demand: a home at a power level draws power with nobody working there; a pre-level home never does.
	var hm := {"kind": "stone_house", "workers": 0}
	t.check(not PowerScr.is_consumer(hm), "a stone house draws nothing")
	hm["lv"] = 4
	t.check(PowerScr.is_consumer(hm) and PowerScr.wants_power(c, hm) and int(Levels.row(hm).power_use) == int(Levels.HOME_POWER[4]), "home L4 draws %d" % int(Levels.HOME_POWER[4]))
	hm["fire"] = 3
	t.check(not PowerScr.wants_power(c, hm), "a burning home draws nothing")
	var sw := {"kind": "sawmill", "workers": 0, "lv": 3}
	t.check(PowerScr.is_consumer(sw) and not PowerScr.wants_power(c, sw), "an unstaffed L3 sawmill does not draw")

## lv-port-2: row() keeps its rows by kind and level; it must be exactly def_at's row (and the Defs row without "lv").
func test_lvb2_row_is_def_at(t) -> void:
	for kind in Levels.FAMILY:
		if Defs.has_kind(kind):
			t.check(is_same(Levels.row({"kind": kind}), Defs.bdef(kind)), "%s without a level: its own row" % kind)
		for l in range(-1, Levels.MAX_LV + 2):
			for again in 2:
				t.check(is_same(Levels.row({"kind": kind, "lv": l}), Levels.def_at(kind, l)) \
					or Levels.def_at(kind, l).is_empty(), "%s L%d: row is not def_at's" % [kind, l])

## Lane site-queue: a solar tower and a fusion reactor burn nothing, so their rows have no "craft". Their operators were
## sent to think about one all the same: a script error at every thought.
func test_lvb2_plant_without_fuel_keeps_its_workers(t) -> void:
	var r: Array = TB.arena(5156)
	var c = r[1]
	var h: Vector2i = r[2]
	var id: int = c.place_checked("coal_generator", h.x + 14, h.y + 30)
	t.check(id > 0, "plant placed (%d)" % id)
	if id <= 0:
		return
	c.debug_complete(id)
	var b = c.building(id)
	c.storm_now = false
	c.cold_now = false
	for lv: int in [6, 7]:
		_set_lv(c, b, lv)
		b.fuel = 0
		var w := _agent(c, "craft", b)
		w.task = {}
		w.wait = 0
		c._think_worker(w, b)
		t.check(w.task.is_empty() and int(w.wait) == 60, "L%d: the operator stays at his place (wait %d, task %s)" % [lv, int(w.wait), str(w.task)])
		b.workers = 1
		t.check(PowerScr.gen_output(c, b, 50) == int(Levels.GEN[lv]), "L%d gives its power without coal: %d" % [lv, PowerScr.gen_output(c, b, 50)])
		# Raised while a stoker was on his way, at work, or called off in mid-cycle: no error, no coal lost.
		_set_lv(c, b, 5)
		b.inp[R.COAL] = 10
		var go := _agent(c, "craft", b)
		var at := _agent(c, "craft", b)
		Industry.arrive_craft(c, at)
		var off: Dictionary = at.duplicate(true)
		var took := 10 - int(b.inp[R.COAL])
		_set_lv(c, b, lv)
		Industry.arrive_craft(c, go)
		Industry.finish_craft(c, at)
		t.check(go.task.is_empty() and at.task.is_empty() and int(b.inp[R.COAL]) == 10 - took and int(b.fuel) > 0, "L%d: both are free again, and the coal of the finished cycle is fuel" % lv)
		Industry.release_craft(c, off)
		t.check(took > 0 and int(b.inp[R.COAL]) == 10, "L%d: the coal of a called off cycle is back (%d taken)" % [lv, took])

## No other kind counts as a craft building at a level that has no recipe.
func test_lvb2_every_craft_level_has_a_recipe(t) -> void:
	var bare: Array = []
	var seen := 0
	for kind: String in Levels.FAMILY:
		var base := Defs.row_lv(kind)
		if not base.has("craft") and not Industry.uses_crafts(base):
			continue
		for lv in range(Levels.min_level(kind), Levels.max_level(kind) + 1):
			var d := Levels.def_at(kind, lv)
			seen += 1
			if not d.has("craft") and not Industry.uses_crafts(d):
				bare.append("%s %d" % [kind, lv])
	t.check(seen > 20 and bare == ["coal_generator 6", "coal_generator 7"], "%d craft levels, without a recipe: %s" % [seen, str(bare)])
