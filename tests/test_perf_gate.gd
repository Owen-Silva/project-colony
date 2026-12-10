extends RefCounted
## Perf gate, headless part (perf lane, 2026-12-05; the lead runs the suite before every merge).
## Wall-clock budgets flake under load, so every cost is timed back to back with calibrate() (pure
## GDScript int/float/Dictionary/Array work, the same kind the sim and the chunk builders do) and gated
## on the RATIO, best of ROUNDS rounds (ratio cancels sustained load; best-of drops a round a spike hit).
## Budgets = about 2x the ratios measured on the laptop (idle and with 4 busy Godot processes, see NOTES):
## a change that makes the sim tick or a chunk build ~2x slower fails here before anyone plays it.
## Measured ratios print on every run (`PERF ratio ...`) so drift is visible long before a failure.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const WorldGen = preload("res://sim/world_gen.gd")
const Bench = preload("res://game/bench.gd")
const ChunkRenderer = preload("res://game/chunk_renderer.gd")

const ROUNDS := 3
const TICKS := 240                 # 8 game s at 30 ticks/s, stage 2 colony fully staffed (the bench colony)
# ratio budgets: cost / calibrate()
# measured 12-05 (full suite, Owen's game running alongside): tick 0.011, gen 0.114, build 0.027 (calibration ~39 ms)
const TICK_BUDGET := 0.025         # one sim tick (stage 2 bench colony, 12 colonists)
const GEN_BUDGET := 0.25           # one terrain chunk generation (WorldGen.generate_chunk)
const BUILD_BUDGET := 0.06         # one chunk's id map + texture + material (ChunkRenderer._fill)
const CIT_WARM := 600              # citizens-on world: young colony, as tools/perf/cit_tick_bench.gd "early"
const CIT_TICKS := 600             # 20 game s a round (dawn bursts and the economy's 30-tick passes inside every round)
const CIT_TICK_BUDGET := 0.032     # one citizens-on sim tick, young seed-77 Chill colony; measured 12-10 on cloud 0.016 (3/3 runs)

## ~20-40 ms of mixed GDScript work (loops, int hash, float maths, Dictionary + Array traffic).
static func calibrate() -> float:
	var t0 := Time.get_ticks_usec()
	var d := {}
	var a: Array = []
	var acc := 0.0
	for i in 20000:
		var h := (i * 1597334677) ^ (i >> 3)
		h = (h ^ (h >> 13)) & 0xffff
		d[h & 1023] = h
		a.append(float(h) * 0.5)
		acc += sqrt(float(h)) * 0.01 + sin(float(i) * 0.001)
	for i in a.size():
		acc += a[i] * 0.0001 + float(d.get(i & 1023, 0))
	if acc < -1.0:
		print(acc)
	return (Time.get_ticks_usec() - t0) / 1000.0

func _best_ratio(work: Callable) -> Array:
	var best := INF
	var best_ms := 0.0
	var best_c := 0.0
	for r in ROUNDS:
		var c := calibrate()
		var ms: float = work.call()
		if ms / c < best:
			best = ms / c
			best_ms = ms
			best_c = c
	return [best, best_ms, best_c]

func test_perf_gate_sim_tick(t) -> void:
	var s = Sim.new()
	s.new_game(77)
	Bench.build_colony(s, 12)
	for i in 60:                                   # settle: jobs assigned, paths cached
		s.step()
	var res := _best_ratio(func() -> float:
		var t0 := Time.get_ticks_usec()
		for i in TICKS:
			s.step()
		return (Time.get_ticks_usec() - t0) / 1000.0 / TICKS)
	print("PERF ratio sim tick: %.3f (%.3f ms per tick, calibration %.1f ms; budget %.2f)" % [res[0], res[1], res[2], TICK_BUDGET])
	t.check(res[0] <= TICK_BUDGET, "sim tick %.3f ms = %.3f x calibration > budget %.2f" % [res[1], res[0], TICK_BUDGET])

## Citizens on (lane cit-perf-0110, 12-10): new worlds in the real game start with citizens on, the bench colony above
## does not. A fresh seed-77 Chill world with citizens on (the works crew, the economy), warmed CIT_WARM ticks, then
## CIT_TICKS ticks a round. Measures only: the flag is restored before the first step, so no later test sees it.
func test_perf_gate_sim_tick_citizens(t) -> void:
	Sim.citizens_new_worlds = true
	var s = Sim.new()
	s.new_game(77)
	Sim.citizens_new_worlds = false
	s.enqueue({"type": "difficulty", "tick": 0, "value": Defs.Difficulty.CHILL})
	for i in CIT_WARM:
		s.step()
	t.check(s.colony.cit != null, "citizens-on perf world has no citizens")
	var res := _best_ratio(func() -> float:
		var t0 := Time.get_ticks_usec()
		for i in CIT_TICKS:
			s.step()
		return (Time.get_ticks_usec() - t0) / 1000.0 / CIT_TICKS)
	print("PERF ratio sim tick cit: %.4f (%.4f ms per tick, calibration %.1f ms; budget %.3f)" % [res[0], res[1], res[2], CIT_TICK_BUDGET])
	t.check(res[0] <= CIT_TICK_BUDGET, "citizens-on sim tick %.4f ms = %.4f x calibration > budget %.3f" % [res[1], res[0], CIT_TICK_BUDGET])

func test_perf_gate_chunk_generation(t) -> void:
	var g = WorldGen.new(77)
	var k := [0]
	var res := _best_ratio(func() -> float:
		var t0 := Time.get_ticks_usec()
		for i in 4:
			k[0] += 1
			g.generate_chunk(100 + k[0], 4 + k[0] % 3)
		return (Time.get_ticks_usec() - t0) / 1000.0 / 4.0)
	print("PERF ratio chunk gen: %.3f (%.2f ms per chunk; budget %.2f)" % [res[0], res[1], GEN_BUDGET])
	t.check(res[0] <= GEN_BUDGET, "chunk generation %.2f ms = %.3f x calibration > budget %.2f" % [res[1], res[0], GEN_BUDGET])

func scene_test_perf_gate_chunk_build(t) -> void:
	var s = Sim.new()
	s.new_game(77)
	var r = ChunkRenderer.new()
	r.async_gen = false
	t.root.add_child(r)
	r.setup(s.world)
	var k := [0]
	for i in 3 * 8:                                # generate first: this times the build only
		s.world.get_chunk(200 + i / 3, 3 + i % 3)
	var res := _best_ratio(func() -> float:
		var t0 := Time.get_ticks_usec()
		for i in 2:
			k[0] += 1
			var spr := Sprite2D.new()
			spr.material = r._base.duplicate()
			r._fill(Vector2i(200 + k[0], 4), spr)
			spr.free()
		return (Time.get_ticks_usec() - t0) / 1000.0 / 2.0)
	print("PERF ratio chunk build: %.3f (%.2f ms per chunk; budget %.2f)" % [res[0], res[1], BUILD_BUDGET])
	t.check(res[0] <= BUILD_BUDGET, "chunk build %.2f ms = %.3f x calibration > budget %.2f" % [res[1], res[0], BUILD_BUDGET])
	r.queue_free()
