extends RefCounted
## Lane click-1222: play_v02x's charter_store_kept judges the town's whole holding over the ticks between the click on
## "Sign it" and the charter. Here a running town with an upgrade and staffed sawmills is judged over every such window:
## goods at an upgrade step, inside a running cycle, or in a finished upgrade are not a loss; three planks gone are.

const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const PV = preload("res://tools/qa/play_v02x.gd")
const TL = preload("res://tests/test_levels_sim.gd")
const R = Defs.Res

const WINDOW := 36      # ticks between charter_pre and charter_post in the recorded runs

## The good's drop beyond what finished cycles and upgrades explain (charter_store_kept fails above 2).
static func _lost(c, was: Dictionary, r: int, ticks: int) -> int:
	return int(was.held[r]) - int(PV.held(c)[r]) - int(PV.cycles_may_finish(c, was.cycles, ticks)[r]) \
		- int(PV.upgrades_done(c, was.ups)[r])

static func _rec(c) -> Dictionary:
	return {"held": PV.held(c), "cycles": PV.in_cycles(c), "ups": PV.upgrades(c)}

func test_play_store_counts_upgrades_and_cycles(t) -> void:
	var a: Array = TL._arena(7373)
	var s = a[0]
	var c = a[1]
	var h: Vector2i = a[2]
	var house = TL._built(c, h, "house", 12, 12)
	var mill = TL._built(c, h, "sawmill", 12, 20)
	t.check(house != null and mill != null, "house and sawmill placed")
	if house == null or mill == null:
		return
	c.stock[R.LOGS] = int(c.stock[R.LOGS]) + 60
	TL._fill(c, house, 2)
	s.enqueue(Commands.set_workers(s.tick, int(mill.id), 1))
	s.enqueue(Commands.upgrade(s.tick, int(house.id), 2))
	s.step()
	t.check(house.has("up"), "the upgrade started")
	var worst := {R.PLANKS: 0, R.LOGS: 0, R.CUT_STONE: 0, R.CLOTH: 0}
	var at_step := 0
	var cycles := 0
	var done_in := false
	for w in 170:
		var was := _rec(c)
		var had: bool = house.has("up")
		for i in WINDOW:
			s.step()
			if house.has("up"):
				at_step = maxi(at_step, int(house.up_dl[R.PLANKS]))
		cycles += int(PV.in_cycles(c)[R.LOGS])
		done_in = done_in or (had and not house.has("up"))
		for r in worst:
			worst[r] = maxi(int(worst[r]), _lost(c, was, r, WINDOW))
	t.check(at_step > 2, "planks lay at the upgrade step (%d)" % at_step)
	t.check(done_in, "the upgrade finished inside a window")
	t.check(cycles > 0, "the sawmill was in a cycle at %d window ends" % cycles)
	for r in worst:
		t.check(int(worst[r]) <= 2, "%s: worst window loses %d (2 allowed)" % [Defs.RES_NAMES[r], int(worst[r])])
	var before := _rec(c)
	c.stock[R.PLANKS] = int(c.stock[R.PLANKS]) - 3
	t.check(_lost(c, before, R.PLANKS, 0) == 3, "three planks gone from the store are a loss (%d)" % _lost(c, before, R.PLANKS, 0))

## Every workshop kind names its goods: what a cycle takes is what in_cycles counts.
func test_play_store_reads_every_workshop(t) -> void:
	var bad := []
	var n := 0
	for kind in Defs.BUILDINGS.keys() + Defs.BUILDINGS_S3.keys() + Defs.BUILDINGS_ARMY.keys() + Defs.BUILDINGS_MODERN.keys():
		var d: Dictionary = Defs.bdef(kind)
		if d.has("recipe") or not Defs.crafts_of(kind).is_empty():
			n += 1
			var want: Array = [[int(d.recipe["in"]), int(d.recipe.in_n)]] if d.has("recipe") else Defs.crafts_of(kind)[0]["in"]
			if PV._cycle_ins(kind, 0 if d.has("crafts") else -1, false) != want:
				bad.append(kind)
	t.check(n > 10 and bad.is_empty(), "%d workshops, wrong: %s" % [n, bad])
