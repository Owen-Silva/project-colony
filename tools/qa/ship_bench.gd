extends SceneTree
## Navy N2 worst-case ship tick bench: 40 ships (10 squads x 4: patrol, destroyer, patrol, landing craft) on the
## sea world of tools/qa/ship_sea.gd, every squad following its own octagon ring (8 legs, 4 of them diagonal).
## Two phases on a fresh world each, alternated REPS times (same runner, same process):
##   hold: the 40 ships spawned, no orders (what the army costs with idle ships)
##   sail: the same 40 ships, each squad given its ring (Army.sail) before the warm-up
## Each phase warms WARM ticks, then times MEASURE ticks of Army.tick. The sail - hold delta is the cost of following
## the polylines (cap CAP ms/tick). Path searches are counted through Vehicles._gen (bumped once per A* search):
## a route ship never searches, so the sail phase must show 0 searches, an empty search queue and no cached paths.
##   godot --headless --path . -s tools/qa/ship_bench.gd -- [--reps=5] [--measure=600] [--cap=0.05] [--tag=lane1]
## navy-n6: the absolute cap failed the cloud runner for base too, so the gate is now relative (tools/cloud_ship_bench.sh
## runs this tree and BASE in ABBA order and wants the lane's delta within 3% of base's); --cap=0 turns the absolute
## cap off (VERDICT ok unless SEARCH); --tag prefixes the verdict line ("SHIPBENCH <tag> hold=..").
## Prints "SHIPBENCH rep=.." lines and ONE verdict line:
##   SHIPBENCH hold=<ms> sail=<ms> delta_ms_tick=<ms> worst_sail=<ms> cap=0.05 searches=0 queue_max=0 paths=0
##     moved=<tiles> VERDICT ok|OVER|SEARCH

const Sea = preload("res://tools/qa/ship_sea.gd")

const WARM := 30
const CAP := 0.05

func _phase(sail: bool, measure: int) -> Dictionary:
	var w = Sea.world()
	_pregen(w)
	var a = Sea.army(w)
	var fl: Array = []
	for s in 10:
		fl.append(Sea.fleet(a, s))
	var g0: int = a.veh._gen
	var refused := 0
	if sail:
		for s in 10:
			if String(a.sail(fl[s], Sea.ring(s), Vector2i(-1, -1))) != "":
				refused += 1
	for i in WARM:
		a.tick(null)
	var x0 := PackedInt32Array()
	var y0 := PackedInt32Array()
	for u in a.n:
		x0.append(a.x[u])
		y0.append(a.y[u])
	var qmax := 0
	var worst := 0
	var at := -1
	var slow := 0
	var t0 := Time.get_ticks_usec()
	for i in measure:
		var t1 := Time.get_ticks_usec()
		a.tick(null)
		var dt := Time.get_ticks_usec() - t1
		if dt > worst:
			worst = dt
			at = i
		if dt > 1000:
			slow += 1
		if a.veh.queue.size() > qmax:
			qmax = a.veh.queue.size()
	var tot := Time.get_ticks_usec() - t0
	var moved := 0
	for u in a.n:
		moved += (absi(a.x[u] - x0[u]) + absi(a.y[u] - y0[u])) >> 8
	return {"ms": tot / 1000.0 / measure, "worst": worst / 1000.0, "at": at, "slow": slow, "now": int(a.now),
		"trim": (tot - worst) / 1000.0 / maxi(1, measure - 1), "searches": int(a.veh._gen) - g0, "qmax": qmax,
		"paths": a.veh.paths.size(), "routes": a.ships.route.size(), "moved": moved, "refused": refused, "n": a.n}

## Generate every chunk under the painted sea and its shore (one chunk ring past it) before the clock starts. The
## world generates a chunk on its first read (World.get_chunk, ~5 ms): in the sail phase the ships' tile reads crossed
## into the next chunk row inside the timed window (two ticks of ~5 ms, worth ~0.008 ms/tick of a 600-tick mean). In
## a game the chunks round a fleet were drawn (so generated) long before; this bench times the ships, not the world.
func _pregen(w) -> void:
	for cy in range(((Sea.BY - 50) >> 5) - 1, ((Sea.BY + 50) >> 5) + 2):
		for cx in range(((Sea.BX - 100) >> 5) - 1, ((Sea.BX + 100) >> 5) + 2):
			w.get_chunk(cx, cy)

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
	var cap := float(args.get("cap", str(CAP)))
	var tag: String = (str(args["tag"]) + " ") if args.has("tag") else ""
	var hold: Array = []
	var sail: Array = []
	var deltas: Array = []
	var worst := 0.0
	var searches := 0
	var qmax := 0
	var paths := 0
	var moved := 0
	var refused := 0
	_phase(true, 60)    # warm the process (script caches, allocator) before any timed phase
	for r in reps:
		var h := _phase(false, measure)
		var s := _phase(true, measure)
		hold.append(h["ms"])
		sail.append(s["ms"])
		deltas.append(float(s["ms"]) - float(h["ms"]))
		worst = maxf(worst, s["worst"])
		searches += int(s["searches"])
		qmax = maxi(qmax, int(s["qmax"]))
		paths = maxi(paths, int(s["paths"]))
		moved = int(s["moved"])
		refused += int(s["refused"])
		print("SHIPBENCH rep=%d units=%d hold=%.4f sail=%.4f delta=%.4f worst_sail=%.3f routes=%d searches=%d queue_max=%d paths=%d moved=%d"
			% [r, s["n"], h["ms"], s["ms"], deltas[r], s["worst"], s["routes"], s["searches"], s["qmax"], s["paths"], s["moved"]])
		# where the slowest tick fell (measured tick index; now = the army tick after the phase) and how many ticks
		# took over 1 ms, both phases; trim = the mean without that one slowest tick
		print("SHIPBENCH spikes rep=%d hold_worst=%.3f@%d slow=%d trim=%.4f sail_worst=%.3f@%d slow=%d trim=%.4f now=%d trim_delta=%.4f"
			% [r, h["worst"], h["at"], h["slow"], h["trim"], s["worst"], s["at"], s["slow"], s["trim"], s["now"],
			float(s["trim"]) - float(h["trim"])])
	var d := _median(deltas)
	var verdict := "ok"
	if searches > 0 or qmax > 0 or paths > 0 or refused > 0:
		verdict = "SEARCH"
	elif cap > 0.0 and d > cap:
		verdict = "OVER"
	print("SHIPBENCH %shold=%.4f sail=%.4f delta_ms_tick=%.4f worst_sail=%.3f cap=%.2f searches=%d queue_max=%d paths=%d refused=%d moved=%d VERDICT %s"
		% [tag, _median(hold), _median(sail), d, worst, cap, searches, qmax, paths, refused, moved, verdict])
	quit()
