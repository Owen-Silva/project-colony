extends RefCounted
## The real sun: each tile's local time of day comes from its longitude.
## The planet clock (sim.day_time / sim.day) is the time at longitude 0; the world wraps
## east-west every WORLD_W tiles, so the sun sweeps it once per DAY_TICKS. East is ahead.
## Integers only (a source-scan test enforces it): lockstep multiplayer hashes everything
## built from these numbers, and a float here would desync peers on different CPUs.
## Usage: const Sun = preload("res://sim/sun.gd"); Sun.local_time(sim.day_time, tile_x).

const Defs = preload("res://sim/defs.gd")

## Ticks the local clock at tile column x runs ahead of the planet clock (0 .. DAY_TICKS-1).
## Wrap-aware: x is taken posmod WORLD_W, so the seam at x = 0 / WORLD_W is one step, not a jump
## (offset(WORLD_W - 1) + 1 tick-step reaches DAY_TICKS, which posmods back to offset(0)).
static func offset(x: int) -> int:
	return (posmod(x, Defs.WORLD_W) * Defs.DAY_TICKS) / Defs.WORLD_W

## Local time of day (0 = sunrise) at tile column x when the planet clock reads planet_t.
static func local_time(planet_t: int, x: int) -> int:
	return posmod(planet_t + offset(x), Defs.DAY_TICKS)

## Is local time lt (from local_time) night?
static func is_night(lt: int) -> bool:
	return lt >= Defs.NIGHT_START

## Is local time lt inside the dusk call (colonists head for shelter before nightfall)?
static func dusk_call(lt: int) -> bool:
	return lt >= Defs.NIGHT_START - Defs.DUSK_CALL

## The local day number at tile column x: the planet day, plus one once this column's local
## sunrise has come round ahead of the planet clock's.
static func local_day(day: int, day_time: int, x: int) -> int:
	return day + (day_time + offset(x)) / Defs.DAY_TICKS
