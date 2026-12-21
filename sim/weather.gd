extends RefCounted
## Local weather (wave B). STUB: every query answers "clear, no effect" so callers can be
## wired now and behave exactly like today. Lane sun-l3 owns this file and fills it in.
## Integers only, like sun.gd: the real version feeds hashed lockstep state.
## Usage: const Weather = preload("res://sim/weather.gd"); Weather.move_pct_at(sim, tx, ty).

const CLEAR := 0
const RAIN := 1
const SNOW := 2
const FOG := 3
const GALE := 4
const HEAT := 5

## Rebuild any derived weather caches (never hashed; safe to call cold after a load).
static func refresh(_sim) -> void:
	pass

## Packed cell at a tile: kind | level << 3 | wind_dir << 5. Stub: always clear, calm.
static func cell_at(_sim, _tx: int, _ty: int) -> int:
	return 0

static func kind_at(_sim, _tx: int, _ty: int) -> int:
	return CLEAR

## 0 = none .. 3 = severe.
static func level_at(_sim, _tx: int, _ty: int) -> int:
	return 0

## Movement speed percent at a tile (100 = normal).
static func move_pct_at(_sim, _tx: int, _ty: int) -> int:
	return 100

## Sight percent at a tile (100 = normal).
static func sight_pct_at(_sim, _tx: int, _ty: int) -> int:
	return 100

## Does the weather at this tile chill like the night cold?
static func cold_at(_sim, _tx: int, _ty: int) -> bool:
	return false

## Does the weather at this tile send colonists to shelter?
static func shelter_at(_sim, _tx: int, _ty: int) -> bool:
	return false

## Ticks until weather reaches this tile (-1 = none coming).
static func eta(_sim, _tx: int, _ty: int) -> int:
	return -1

## Wind percent for a colony's wind-driven work (100 = normal).
static func wind_pct(_sim, _c) -> int:
	return 100
