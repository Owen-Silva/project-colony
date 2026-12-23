extends RefCounted
## What a planet's gravity, air and weather DO: the one place that turns its settings (Biomes.Mod) into numbers.
## Every Sim, colony and army asks once, when it gets its world, and keeps the few plain ints it needs in its own
## fields: nothing here is static state, so two planets that are awake together can not mix. Integers only.
## The home planet, every old world and every neutral planet answer the plain values (100, 100, 0, 100).
## The card's words (planet_params.gd) say what these numbers do; tests/test_planet_rules.gd holds them together.
## Day length and "one side always lit" are not here: they change nothing, so the card does not name them.

const Biomes = preload("res://sim/biomes/biome_defs.gd")
const Defs = preload("res://sim/defs.gd")

enum { PLAIN, LOW, HIGH }              # Mod.GRAVITY
enum { GOOD, THIN, TOXIC }             # Mod.AIR
enum { MIXED, CALM, STORMY }           # Mod.WEATHER

const WALK_PCT := [100, 115, 85]       # by gravity: the hero, colonists and foot soldiers. Never wheels, ships or planes
const WORK_PCT := [100, 92, 85]        # by air: work under the open sky
const STORM_PCT := [100, 33, 200]      # by weather: how many weather systems are born (their size and life stay the same)

## A colonist's step in SUB a tick, by gravity: straight on even tiles, straight on odd tiles, slanted. A step ends on
## the tile's centre, so the time for a tile is a whole number of ticks (plain: 11 and 16). 27 and 29 take 10 and 9.
const STEP := [
	[Defs.COLONIST_SPEED, Defs.COLONIST_SPEED, Defs.COLONIST_SPEED_DIAG],
	[27, 29, 19],
	[20, 20, 14],
]

## Colony tasks done under the open sky (Colony._work).
const OUTDOOR := {"gather": true, "farm": true, "build": true, "tend": true, "douse": true, "wupg": true}

## Toxic air uses up the hero's breath (hero_air, the bar he also swims with), TOXIC_AIR every TOXIC_EVERY ticks: a full
## breath lasts 4 minutes. AIR_SAFE_R tiles round his own finished buildings, the houses of a town he holds and his own
## standing ship the air is good.
const TOXIC_EVERY := 8
const TOXIC_AIR := 10
const TOXIC_REFILL := 800                   # near them it is all back in about 3 s
const TOXIC_WARN := 30 * Defs.TICK_RATE     # ticks left when he is told
const TOXIC_HURT_EVERY := 64                # with no breath left: TOXIC_HURT hp about every 2 s (whole TOXIC_EVERYs)
const TOXIC_HURT := 2
const TOXIC_MSG := "The air here is toxic! You have 30 seconds left. Go back to your buildings, your ship or a town you hold. Your people have masks."
const AIR_SAFE_R := 6

var gravity := PLAIN
var air := GOOD
var weather := MIXED
var walk_pct := 100
var work_pct := 100
var storm_pct := 100
var step: Array = STEP[PLAIN]

static func of_mods(mods: int):
	var r = new()
	r.gravity = Biomes.mod_get(mods, Biomes.Mod.GRAVITY)
	r.air = Biomes.mod_get(mods, Biomes.Mod.AIR)
	r.weather = Biomes.mod_get(mods, Biomes.Mod.WEATHER)
	r.walk_pct = WALK_PCT[r.gravity]
	r.work_pct = WORK_PCT[r.air]
	r.storm_pct = STORM_PCT[r.weather]
	r.step = STEP[r.gravity]
	return r

## The rules of a world (a test's stand-in world has none: plain).
static func of(world):
	return of_mods(world.planet_mods() if world != null and world.has_method("planet_mods") else 0)

## v at pct percent, rounded to the nearest: the hero's and the soldiers' speed.
static func part(v: int, pct: int) -> int:
	return (v * pct + 50) / 100
