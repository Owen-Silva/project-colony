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
## offset(x) is written out inline: this is the hot lookup (per tick and per stalker), and a static call costs more
## than the sum (test_sun checks it equals posmod(planet_t + offset(x), DAY_TICKS) at every column).
static func local_time(planet_t: int, x: int) -> int:
	return posmod(planet_t + (posmod(x, Defs.WORLD_W) * Defs.DAY_TICKS) / Defs.WORLD_W, Defs.DAY_TICKS)

## The columns in local night at planet time planet_t, as one wrapping arc: Vector2i(first column, length). Column x
## is night iff posmod(x - arc.x, WORLD_W) < arc.y, the same answer as is_night(local_time(planet_t, x)) (exact: x is
## night iff offset(x) is in [a, a + night) mod DAY_TICKS, offset is floor(x * DAY / W), so the arc runs from
## ceil(a * W / DAY) to ceil((a + night) * W / DAY)). Built once a step; then each test is integer compares only.
static func night_arc(planet_t: int) -> Vector2i:
	var a := posmod(Defs.NIGHT_START - planet_t, Defs.DAY_TICKS)
	var b := a + Defs.DAY_TICKS - Defs.NIGHT_START
	var n0 := (a * Defs.WORLD_W + Defs.DAY_TICKS - 1) / Defs.DAY_TICKS
	return Vector2i(posmod(n0, Defs.WORLD_W), (b * Defs.WORLD_W + Defs.DAY_TICKS - 1) / Defs.DAY_TICKS - n0)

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
