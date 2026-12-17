extends SceneTree
## navy-n3 step 6: the air force tick bench. The world of tests/test_air.gd air_arena (the claim-docks colony with a
## finished home airport). Three phases on a fresh world each, alternated REPS times (same runner, same process):
##   none:   no planes (the army has no rows: Sim skips army.tick, so this reads 0; the floor)
##   parked: 30 planes recruited at the home airport (10 squads x 3: fighters, bombers, scout planes), no orders
##   fly:    the same 30, every squad sent out (go / strike / scout in turn, points 30-60 tiles out) before the
##           warm-up and sent again whenever it is back on the ground (refuelled on the supply cadence), so the
##           planes are flying, holding, turning home and landing all through the measured window
## Each phase runs WARM ticks of Sim.step, then MEASURE more; army.profile times army.tick alone (wall clock, never
## read by the rules), so ms/tick is the army's cost including Air.tick, not the colony's. Orders are given between
## ticks, outside army.tick (they are commands in a game: Sim._run, not the tick).
##   godot --headless --path . -s tools/qa/air_bench.gd -- [--reps=5] [--measure=600]
## Prints "AIRBENCH rep=.." lines and ONE verdict line:
##   AIRBENCH none=<ms> parked=<ms> fly=<ms> delta_ms_tick=<ms> worst_fly=<ms> cap=0.10 planes=30 aloft_avg=<n>
##     sorties=<n> crashed=<n> VERDICT ok|OVER|BAD
## BAD = fewer than 30 planes recruited, any plane lost (no enemy is near: a loss is a bug), or the planes never flew.

const TA = preload("res://tests/test_air.gd")
const AD = preload("res://sim/army/army_defs.gd")
const Air = preload("res://sim/army/air.gd")
const ArmsScr = preload("res://sim/army/arms.gd")
const Defs = preload("res://sim/defs.gd")

const WARM := 30
const CAP := 0.10           # ms per tick for 30 flying planes over the parked 30 (army.tick)
const SQUADS := 10
const PER := 3
const CLS := ["fighter", "bomber", "scout_plane"]
const OPS := ["go", "strike", "scout"]
## mission points, tiles from the home colony centre (a ring 30-60 tiles out, every direction)
const PTS := [Vector2i(40, 0), Vector2i(28, 28), Vector2i(0, 45), Vector2i(-35, 35), Vector2i(-55, 0),
	Vector2i(-30, -30), Vector2i(0, -50), Vector2i(42, -42), Vector2i(60, 10), Vector2i(-20, 55)]

func _world() -> Array:
	var d := TA.air_arena()
	var s = d[0]
	var c = d[1]
	c.add_colonists(80)
	for item in ArmsScr.ARMS_COUNT:
		c.arms.add(item, 0, 60)
	c.stock[Defs.Res.FUEL] += 20000
	s.transport.ports[int(d[3])].berths = 40   # navy-n10: a grown airport (30 planes based; 3 berths by default)
	return d

func _send(s, sq: int, i: int, h: Vector2i) -> String:
	var p: Vector2i = h + PTS[i]
	s.army.sim = s
	var e: String = Air.order(s.army, sq, OPS[i % 3], posmod(p.x, Defs.WORLD_W), clampi(p.y, 0, Defs.WORLD_H - 1))
	s.army.sim = null
	return e

func _phase(planes: bool, fly: bool, measure: int) -> Dictionary:
	var d := _world()
	var s = d[0]
	var h: Vector2i = d[2]
	var a = s.army
	var sqs: Array = []
	var bad: PackedStringArray = []
	if planes:
		for i in SQUADS:
			var e := TA.rec(s, int(d[5]), CLS[i % 3], PER)
			if e != "":
				bad.append("recruit %d: %s" % [i, e])
		for u in a.n:
			if a.state[u] != AD.St.FREE and not sqs.has(int(a.squad[u])):
				sqs.append(int(a.squad[u]))
		sqs.sort()
	var count := 0
	for u in a.n:
		if a.state[u] != AD.St.FREE:
			count += 1
	var sorties := 0
	var refused := 0
	var aloft := 0
	var worst := 0
	for k in WARM + measure:
		if fly:
			for i in sqs.size():
				var sq: int = sqs[i]
				var down := true
				for u in a.squads.members[sq]:
					if (a.flags[u] & AD.F_AIRBORNE) != 0:
						down = false
						break
				if down:
					if _send(s, sq, i, h) == "":
						sorties += 1
					else:
						refused += 1     # not refuelled yet (the supply cadence): tried again next tick
		if k == WARM:
			a.profile = true
			a.prof_ticks = 0
			a.prof_sum_us = 0
			a.prof_worst_us = 0
		s.step()
		if k >= WARM:
			for u in a.n:
				if a.state[u] != AD.St.FREE and (a.flags[u] & AD.F_AIRBORNE) != 0:
					aloft += 1
	var left := 0
	for u in a.n:
		if a.state[u] != AD.St.FREE and a.mover[u] == AD.Mover.FLY:
			left += 1
	var pt: int = maxi(1, a.prof_ticks)
	return {"ms": a.prof_sum_us / 1000.0 / measure, "worst": a.prof_worst_us / 1000.0, "ticks": a.prof_ticks,
		"n": count, "planes": left, "sorties": sorties, "refused": refused, "aloft": float(aloft) / measure,
		"bad": bad, "pt": pt}

func _median(v: Array) -> float:
	var s := v.duplicate()
	s.sort()
	return s[s.size() / 2]

func _initialize() -> void:
	var args := {}
	for a: String in OS.get_cmdline_user_args():
		var kv: PackedStringArray = a.trim_prefix("--").split("=", true, 1)
		args[kv[0]] = kv[1] if kv.size() > 1 else "1"
	var reps := int(args.get("reps", "5"))
	var measure := int(args.get("measure", "600"))
	var none: Array = []
	var park: Array = []
	var flys: Array = []
	var deltas: Array = []
	var worst := 0.0
	var aloft := 0.0
	var sorties := 0
	var lost := 0
	var short := 0
	var why: PackedStringArray = []
	_phase(true, true, 60)    # warm the process (script caches, allocator) before any timed phase
	for r in reps:
		var z := _phase(false, false, measure)
		var p := _phase(true, false, measure)
		var f := _phase(true, true, measure)
		none.append(z["ms"])
		park.append(p["ms"])
		flys.append(f["ms"])
		deltas.append(float(f["ms"]) - float(p["ms"]))
		worst = maxf(worst, f["worst"])
		aloft = f["aloft"]
		sorties += int(f["sorties"])
		lost += (SQUADS * PER - int(f["planes"])) + (SQUADS * PER - int(p["planes"]))
		short += maxi(0, SQUADS * PER - int(f["n"]))
		why.append_array(f["bad"])
		print("AIRBENCH rep=%d none=%.4f parked=%.4f fly=%.4f delta=%.4f worst_fly=%.3f ticks=%d units=%d planes_left=%d aloft_avg=%.1f sorties=%d refused=%d"
			% [r, z["ms"], p["ms"], f["ms"], deltas[r], f["worst"], f["ticks"], f["n"], f["planes"], f["aloft"],
			f["sorties"], f["refused"]])
	for w in why:
		print("AIRBENCH problem: %s" % w)
	var dl := _median(deltas)
	var verdict := "ok"
	if short > 0 or lost > 0 or sorties == 0 or aloft < 1.0:
		verdict = "BAD"
	elif dl > CAP:
		verdict = "OVER"
	print("AIRBENCH none=%.4f parked=%.4f fly=%.4f delta_ms_tick=%.4f worst_fly=%.3f cap=%.2f planes=%d aloft_avg=%.1f sorties=%d crashed=%d VERDICT %s"
		% [_median(none), _median(park), _median(flys), dl, worst, CAP, SQUADS * PER, aloft, sorties, lost, verdict])
	quit()
