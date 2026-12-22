extends RefCounted
## Weather balance (lane sun-l3): the ONE file for every weather number. Integers only (test_weather scans it).
## Rows written [P, C, H] are by Defs.Difficulty (Peaceful, Chill, Hard); rows written [0, 1, 2, 3] are by level.
## Owen's table (12-20, "All 6 defaults"): Peaceful = looks + slow only; Chill = rain/snow slow + lightning fires
## (lvl-3 RAIN only, x2 in a drought) + drought crop -20 %; Hard = everything below. Flood is phase 2 (not built).

const Defs = preload("res://sim/defs.gd")

## New worlds start with the real weather on. OFF until the friends server is ready (like Defs.SUN_NEW_WORLDS).
const WEATHER_NEW_WORLDS := false

# --- kinds (the env byte: kind | level << 3 | wind dir << 5) ---
const CLEAR := 0
const RAIN := 1
const SNOW := 2
const FOG := 3
const GALE := 4
const HEAT := 5
const SAND := 6     # a GALE that also cuts sight (Biomes "sandstorm"); every gale effect applies to it too
const KIND_NAMES := ["clear", "rain", "snow", "fog", "gale", "heat", "sand"]

## Biomes.STORM name -> kind (plan 3a fold). Alien biomes (no STORM entry) and gen-1 worlds use DEFAULT_KIND.
const STORM_CLASS := {
	"rain": RAIN, "downpour": RAIN, "leaf_storm": RAIN, "petal_storm": RAIN, "ashfall": RAIN,
	"snow": SNOW, "blizzard": SNOW,
	"fog": FOG,
	"wind": GALE, "dust": GALE, "sandstorm": SAND,
	"grass_fire": HEAT,
}
const DEFAULT_KIND := RAIN

# --- systems (plan 3a: seeded, stateless) ---
const GEN_CELL := 1024                          # spawn cells, tiles
const GEN_COLS := Defs.WORLD_W / GEN_CELL       # 20
const GEN_ROWS := Defs.WORLD_H / GEN_CELL       # 10
const EPOCH := 7200                             # ticks (4 min); the system list is rebuilt when the epoch changes
const SALT := 0x5EA7E7                          # mixed into the world seed
## Spawn chance per (epoch, cell), per mille. Plan said "about 8 %" AND "about 110 alive"; with a 10 min mean life
## (2.5 epochs) 110 alive needs ~22 % (8 % gives ~40). Tuned for ~110: 200 cells x 22 % x 2.5 = 110.
const P_SPAWN_PERMIL := 220
const SUMMER_SPAWN_PCT := 125                   # summer: storm frequency +25 % (season at the spawn cell)
## A storm hurts whoever is caught outside on Hard, so how long one stands over a home is what kills a colony. Measured
## (lane sun-l7, tools/wx_balance.gd, Hard, 20 days, 30 landings): radius 120-260 at 1..6 t/s wiped 2 colonies that live
## without weather; 120-180 at 4..7 t/s wiped none.
const RADIUS := [120, 180]                      # tiles
const LIFE := [30 * 360, 30 * 840]              # 6..14 min
const LEVELS := 3                               # level 1 (light) .. 3 (heavy)
const LOOKBACK := 3                             # epochs back a storm can still be alive (14 min < 3.5 epochs)
## Drought (HEAT) systems: a storm whose spawn biome folds to HEAT. Kept as a drought DROUGHT_KEEP_PERMIL of the time
## (summer x2), else it becomes a dry GALE. Long, wide, slow.
const DROUGHT_KEEP_PERMIL := 500
const DROUGHT_SUMMER_PCT := 200
const HEAT_RADIUS := [300, 500]
const HEAT_LIFE := [Defs.DAY_TICKS * 2, Defs.DAY_TICKS * 3]   # 2..3 planet days
const HEAT_SPEED := 9                           # SUB per tick = 1 tile/s
const HEAT_LOOKBACK := 8                        # epochs (3 days = 7.5 epochs)
## Cold climate (Climate temperature band 0..5): at or below this band a RAIN system spawned in winter is SNOW.
const WINTER_SNOW_TB := 1
## Autumn: a RAIN system turns to FOG this often (per mille): fog share about +50 %.
const AUTUMN_FOG_PERMIL := 150

# --- wind belts (plan 3a), SUB per tick (1 tile/s = 256 / 30 = 8.5 SUB per tick) ---
const TROPIC_BAND := Defs.WORLD_H / 6           # |y - H/2| < this: tropics (westward)
const POLAR_BAND := Defs.WORLD_H / 3            # |y - H/2| >= this: polar third (slower eastward)
const TROPIC_VX := [-60, -43]                   # westward 5..7 t/s
const MID_VX := [43, 60]                        # eastward 5..7 t/s ...
const MID_VY := [-9, 9]                         # ... plus a slow north/south part (up to 1 t/s)
const POLAR_VX := [34, 51]                      # slower eastward 4..6 t/s

# --- env table (plan 3a) ---
const TAB_CELL_SHIFT := 8                       # 256 x 256 tiles per cell
const TAB_W := Defs.WORLD_W >> TAB_CELL_SHIFT   # 80
const TAB_H := Defs.WORLD_H >> TAB_CELL_SHIFT   # 40
const REFRESH := 30                             # ticks between env table rebuilds (aligned: tick - tick % REFRESH)
const WARN := 30 * 90                           # eta looks this far ahead (HUD chip window, 90 s)
const ETA_STEP := 30                            # eta resolution (ticks)
const FORCE_MAX := 4                            # /weather <kind> with the flag on: at most this many forced systems
const FORCE_RADIUS := 260                       # forced systems sit on the caller's spot, still
const FORCE_LEVEL := 3

# --- seasons (plan 3b) ---
const SPRING := 0
const SUMMER := 1
const AUTUMN := 2
const WINTER := 3
const SEASON_NAMES := ["spring", "summer", "autumn", "winter"]
const SEASON_DAYS := 3                          # year = 12 planet days

# --- effects (plan 3c; Owen's difficulty rows) ---
## Movement percent by level for RAIN and SNOW, every difficulty (Peaceful too: "looks + slow").
const SLOW_PCT := [100, 92, 85, 70]
## A "storm" (colony.storm_now; Hard: shelter call + Defs.STORM_DMG) = RAIN / SNOW / GALE / SAND at this level or more.
const STORM_LEVEL := 3
const SHELTER := [false, false, true]           # [P, C, H] storms send colonists in (and the hero is hurt: STORM_DMG)
## Lightning: only under a level-3 RAIN at home, odds Defs.FIRE_STRIKE_PERMIL[d], x2 inside a drought. [P, C, H].
const BOLT := [false, true, true]
const BOLT_LEVEL := 3
const BOLT_DROUGHT_PCT := 200
## Army sight percent / ranged hit cut (bp), Hard only, by level. Fog and sand any level. Level 3 rain = today's storm.
const SIGHT := [false, false, true]             # [P, C, H]
const RAIN_SIGHT_PCT := [100, 90, 80, 70]
const RAIN_HIT_BP := [0, 0, 0, 1500]
const FOG_SIGHT_PCT := 60
const FOG_HIT_BP := 500
const SAND_SIGHT_PCT := 70
## Snow (Hard): cold by day inside a SNOW system; winter or snow: colonist cold grace x85 %.
const SNOW_COLD := [false, false, true]
const GRACE_PCT := [100, 100, 85]               # [P, C, H] in winter or in snow
## Gale (Hard): wind power, fire spread to the downwind neighbour.
const GALE_ON := [false, false, true]
const GALE_WIND_PCT := [100, 150, 150, 200]     # by level
const GALE_SPREAD_PCT := 150                    # +50 % downwind
## Drought: per-colony drought_days (+1 at each planet-day boundary its home is under HEAT, else reset to 0).
## Plan said "after 2 days"; a 1 t/s system of radius 300-500 sits over a spot for 1..1.7 days, so the onset is 1.
const DROUGHT_ONSET_DAYS := 1
const DROUGHT_CROP_PCT := [0, -20, -40]         # [P, C, H] crop growth while in drought
## Seasons (Hard only): crop growth deltas, and spring rain (rain_s > 0) bonus.
const SEASON_ON := [false, false, true]
const SEASON_CROP_PCT := [0, 10, 0, -30]        # spring, summer, autumn, winter
const SPRING_RAIN_CROP_PCT := 15
const RAIN_WET_S := 300                         # rain_s: seconds the ground stays wet after rain at home (half a day)
const CROP_PCT_MIN := 30
## Firewood x150 % in winter (plan 3b): there is no campfire fuel code (a campfire costs wood once); not built.
const WINTER_FIREWOOD_PCT := 150
