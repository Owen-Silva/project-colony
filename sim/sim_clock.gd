extends RefCounted
## Fixed-timestep driver: turns variable frame deltas into whole sim ticks.
## Returns the interpolation alpha (0..1) the renderer uses to draw between ticks.

const Defs = preload("res://sim/defs.gd")

const MAX_STEPS_PER_FRAME := 12   # spiral-of-death guard (a 400 ms hitch at 3x)

var sim
var accumulator := 0.0
var ticks_last_second := 0        # measured tick rate (debug overlay)
var _tick_counter := 0
var _second := 0.0
var worst_step_usec := 0          # debug/bench: the most expensive sim tick so far
var step_usec_total := 0
var steps_total := 0

func _init(p_sim) -> void:
	sim = p_sim

## Advance by a frame delta (seconds). stop_at_tick >= 0 never steps past that tick (tests).
func advance(delta: float, stop_at_tick: int = -1) -> float:
	_second += delta
	if _second >= 1.0:
		ticks_last_second = _tick_counter
		_tick_counter = 0
		_second = fmod(_second, 1.0)
	if sim.paused:
		sim.apply_due()          # lets an "unpause" command land; the tick doesn't move
		return clampf(accumulator / Defs.TICK_DT, 0.0, 1.0)
	accumulator += delta * sim.speed
	var steps := 0
	while accumulator >= Defs.TICK_DT:
		if stop_at_tick >= 0 and sim.tick >= stop_at_tick:
			accumulator = 0.0
			break
		if steps >= MAX_STEPS_PER_FRAME:
			accumulator = 0.0    # drop time rather than spiral
			break
		var t0 := Time.get_ticks_usec()   # measurement only; never feeds back into the sim
		sim.step()
		var dt := Time.get_ticks_usec() - t0
		worst_step_usec = maxi(worst_step_usec, dt)
		step_usec_total += dt
		steps_total += 1
		accumulator -= Defs.TICK_DT
		steps += 1
		_tick_counter += 1
		if sim.paused:
			accumulator = 0.0
			break
	return clampf(accumulator / Defs.TICK_DT, 0.0, 1.0)

func reset() -> void:
	accumulator = 0.0
