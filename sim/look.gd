## Looking at the world must never change it (lane look-pure).
##
## Lockstep: every computer runs the same steps, but each player has other panels open. A panel reads the sim BETWEEN
## two steps, so what a read leaves behind must never be used by a step. The "once per tick" caches broke that: sim.tick
## goes up at the END of a step, so a read between two steps stamped the NEXT step with the state from before that
## step's commands, on that player's computer alone.
##
## The one rule: every such cache keeps TWO answers, [STEP, LOOK], and uses the one at `on`. Sim.step and Sim.apply_due
## set `on` to STEP while they run (from before the first command) and to LOOK when they are done. A new cache in sim/:
##   var _x_tick2 := PackedInt64Array([-1, -1])
##   var _x_tick: int:
##   	get: return _x_tick2[Look.on]
##   	set(v): Look.put(_x_tick2, v)      # (`_x_tick = -1` drops both answers)
## and the same for the value `_x`. The code that uses _x_tick and _x is written as for one plain cache. `on` is derived: never saved, never hashed. The sim runs on one thread, one Sim at a
## time, so one flag serves every Sim in the process (a server beside a client, the tests).
## tests/test_look_pure.gd reads everything the panels read between every two steps and compares the worlds.

const STEP := 0
const LOOK := 1

static var on := LOOK

## Stamps the answer in use for tick v; -1 drops both.
static func put(ticks: PackedInt64Array, v: int) -> void:
	if v < 0:
		ticks.fill(v)
	else:
		ticks[on] = v
