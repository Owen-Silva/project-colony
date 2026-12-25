extends RefCounted
## Shared constants for the simulation. Pure data, no nodes.

# --- World size -------------------------------------------------------------
## THE size knob. One lap east-west = WORLD_WIDTH_CHUNKS * CHUNK_SIZE tiles.
## 640 chunks * 32 = 20480 tiles; at HERO_SPEED (7.5 tiles/s) a lap takes ~45.5 min.
const WORLD_WIDTH_CHUNKS := 640
const WORLD_HEIGHT_CHUNKS := WORLD_WIDTH_CHUNKS / 2   # pole to pole = half the circumference
const CHUNK_SIZE := 32                                # tiles per chunk side
const TILE_PX := 32                                   # art px per tile (art phase 2 world scale; game/art is drawn at 32)
const WORLD_W := WORLD_WIDTH_CHUNKS * CHUNK_SIZE      # tiles, wraps
const WORLD_H := WORLD_HEIGHT_CHUNKS * CHUNK_SIZE     # tiles, bounded by ice
const POLAR_BAND := 96                                # base ice band depth in tiles (+ noise jitter)

# --- Time -------------------------------------------------------------------
const TICK_RATE := 30                                 # sim ticks per second at 1x
const TICK_DT := 1.0 / TICK_RATE

# --- Fixed-point positions ----------------------------------------------------
## Positions are integers in sub-tile units so the sim is bit-exact on every
## machine (needed for lockstep multiplayer later). 1 tile = SUB units.
const SUB := 256
const WORLD_W_SUB := WORLD_W * SUB
const WORLD_H_SUB := WORLD_H * SUB

# --- Hero -------------------------------------------------------------------
const HERO_SPEED := 64                                # SUB units per tick = 0.25 tile/tick = 7.5 tiles/s
const HERO_GAIT_PCT := {"walk": 100, "sprint": 150, "sneak": 40}   # move command "gait": speed in percent
const HERO_SPEED_DIAG := 45                           # round(64 / sqrt(2))
const HERO_HALF := 80                                 # half the hero hitbox in SUB units (10 px box)

# --- Swimming (v0.2.0: rivers and lakes; v0.2.3 bridges and boats cross them dry) ------------
## Who swims: the hero and army foot/riders/bandits. Citizens, beasts and anything on wheels never do.
const SWIM_SPEED_PCT := 40              # swimmers move at this percent of their land speed
const SWIM_COST_PCT := 300              # water costs ~3x land for a swimmer's route (straight-line steering: see SWIM_RUN_MAX)
const SWIM_RUN_MAX := 8                 # army never plans a continuous water stretch longer than this many tiles
const HERO_BREATH_TICKS := 100          # full breath: ~10 tiles at the hero's swim speed (64 * 40% = 25.6 SUB/tick)
const ARMY_BREATH_TICKS := 300          # full breath: ~10 tiles for a 24 SUB/tick soldier at 40%
const BREATH_REFILL_TICKS := 90         # on land breath refills fully in 3 s
const DROWN_PCT_PER_SEC := 10           # empty breath: lose this percent of max HP per second until land

# --- Terrain ----------------------------------------------------------------
## 0..6 come from generation; BUSH and BOULDER are generated features; the rest only ever
## appear through the world-change layer (player/colony edits stored as diffs).
enum Terrain { GRASS, FOREST, ROCK, SAND, WATER, MOUNTAIN, ICE, BUSH, BOULDER,
	STUMP, DIRT, GRAVEL, FARMLAND, CROP, RIPE, BUSH_PICKED }
const TERRAIN_COUNT := 16
const TERRAIN_NAMES := ["grass", "forest", "rock", "sand", "water", "mountain", "ice", "berry bush", "boulder",
	"stump", "dirt", "gravel", "farmland", "crop", "ripe crop", "picked bush"]
const PASSABLE := [true, true, true, true, false, false, false, true, true,
	true, true, true, true, true, true, true]

# --- Resources --------------------------------------------------------------
## Every per-resource Array in the sim (stock, costs, building buffers) is RES_COUNT long, in
## this order. Stage 2 added WHEAT..CUT_STONE (saves v4 pad older 4-long arrays).
enum Res { LOGS, STONE, FOOD, PLANKS, WHEAT, FLOUR, BREAD, WOOL, CLOTH, MEAT, CUT_STONE, COAL, IRON_ORE, IRON, PARTS,
	SALTPETER, STEEL, OIL, FUEL, GUNPOWDER, EXPLOSIVE, ENGINE,   # v0.2.1 (army-modern 3.3): 15-21 appended, ordinary materials
	BRICKS, CONCRETE, GLASS, ELECTRONICS, ALLOY }   # v0.2.4 LV-A (building-levels 2.8): 22-26, live since LV-B
const RES_COUNT := 27               # v0.2.4 LV-B: the five level goods are live (22 before)
## The goods before building levels (v0.2.3 saves hold RES_COUNT_V023-long arrays; loads pad them). The families' market
## day (citizens barter) clears only these until lane LV-C prices the level goods for them.
const RES_COUNT_V023 := 22
const RES_NAMES := ["logs", "stone", "food", "planks", "wheat", "flour", "bread", "wool", "cloth", "meat", "cut stone", "coal", "iron ore", "iron", "parts",
	"saltpeter", "steel", "oil", "fuel", "gunpowder", "explosive", "engine", "bricks", "concrete", "glass", "electronics", "space alloy"]
## Machine ids (no spaces): the hero pack's keys, the catalog's cost keys, command/cheat "res" args.
## Defs.res_index() also accepts the display name or the index.
const RES_IDS := ["logs", "stone", "food", "planks", "wheat", "flour", "bread", "wool", "cloth", "meat", "cut_stone", "coal", "iron_ore", "iron", "parts",
	"saltpeter", "steel", "oil", "fuel", "gunpowder", "explosive", "engine", "bricks", "concrete", "glass", "electronics", "alloy"]
## Only the goods whose name is a plural have a word for one.
const SINGULAR := {"logs": "log", "planks": "plank", "parts": "part", "bricks": "brick"}

## "12 planks", "1 plank", "1 stone": n of good r (a Res index).
static func amount(n: int, r: int) -> String:
	var nm := String(RES_NAMES[r]) if r >= 0 and r < RES_NAMES.size() else "goods"
	return "%d %s" % [n, SINGULAR.get(nm, nm) if n == 1 else nm]

## The same for a line a player reads: "8 engines". Stage 4 engines are counted things; `amount` keeps "8 engine" because
## the town's own lines (Citizens._goods_words) are saved and hashed with it.
static func counted(n: int, r: int) -> String:
	return amount(n, r) + ("s" if r == Res.ENGINE and n != 1 else "")

static var _one_re: RegEx = null

## The same rule for a finished line: "You pay 1 logs a day" -> "You pay 1 log a day". For lines the world saves and
## hashes (trade news, a deal's letter): those keep their old text, the screen shows this one.
static func one_words(text: String) -> String:
	if not text.contains("1 "):
		return text
	if _one_re == null:
		_one_re = RegEx.create_from_string("(?<![\\w.,/])1 (log|plank|part|brick)s\\b")
	return _one_re.sub(text, "1 $1", true)

## Meals one unit feeds (0 = not food). Colonists eat plain food first, so the better food
## (bread, meat: more meals per unit, i.e. per storage slot) keeps.
const MEAL_VALUE := [0, 0, 1, 0, 0, 0, 3, 0, 0, 2, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
const FOOD_EAT_ORDER := [Res.FOOD, Res.MEAT, Res.BREAD]

## What gathering a tile gives and what it turns into. terrain -> [res, amount, becomes, work ticks]
const GATHER := {
	Terrain.FOREST: [Res.LOGS, 3, Terrain.STUMP, 120],  # BALANCE 12-05: worker 4 s per tree (was 2 s): first planks at 8-12 min, not 2
	Terrain.ROCK: [Res.STONE, 2, Terrain.GRAVEL, 150],  # BALANCE 12-05: worker 5 s (was 2.5 s): stone no longer floods the crate
	Terrain.BOULDER: [Res.STONE, 3, Terrain.GRASS, 150],  # BALANCE 12-05: worker 5 s (was 2.5 s), as rock
	Terrain.BUSH: [Res.FOOD, 2, Terrain.BUSH_PICKED, 90],  # BALANCE 12-05: 2 berries per 3 s (was 3 per 1.5 s): one forager worker no longer feeds a town; growth needs food
}
## Lane v021-qol2: digging a stump out, only on purpose (the hero by hand, a target order or a "stumps" work area, a
## granted stump petition's crew; never a woodcutter). Same shape as GATHER: 1 log (the root), plain grass after (the
## ground draws in the biome's colours), 2 s of work, and the stump's regrowth is cancelled.
const DIG := {
	Terrain.STUMP: [Res.LOGS, 1, Terrain.GRASS, 60],
}
const BUSH_REGROW_TICKS := 30 * 150     # 2.5 min
const STUMP_REGROW_TICKS := 30 * 600    # 10 min: woodcutters slowly get their trees back

# --- Colony -----------------------------------------------------------------
enum Difficulty { PEACEFUL, CHILL, HARD }
const DIFFICULTY_NAMES := ["Peaceful", "Chill", "Hard"]
## No-food penalty and the floor, by difficulty: work speed drops HUNGER_STEP % per missed meal per colonist on
## average (Colony.productivity: 100 - STEP * missed meals / colonists), never below HUNGER_FLOOR %.
const HUNGER_STEP := [8, 15, 25]
const HUNGER_FLOOR := [60, 40, 20]
const EAT_INTERVAL := 30 * 120          # each colonist eats 1 food every 2 min of game time
const START_COLONISTS := 5
const START_STOCK := [45, 10, 30, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]   # in the supply crate (Res order). BALANCE 12-05: 45 logs (was 40) = a first shelter
## v0.2.4 LV-A (building-levels 2.8): the building-level materials. Steel (Res.STEEL, v0.2.1) is reused, so five are new:
## bricks, concrete, glass, electronics and space alloy at Res 22-26. Live since lane LV-B: RES_COUNT == RES_COUNT_LV,
## RES_NAMES / RES_IDS are these lists and every per-good table (costs, MEAL_VALUE, START_STOCK, Trade, DefsCit,
## Hauling.WEIGHT) has 27 entries. Saves written before (22-long arrays) load with the new goods at 0.
const RES_COUNT_LV := 27
const RES_NAMES_LV := RES_NAMES
const RES_IDS_LV := RES_IDS
const COLONY_RADIUS := 64               # tiles from the landing crate where you may build
## v0.2.3 outposts (sim/outposts.gd, research/outposts-design.md): the claim is the circle dx*dx+dy*dy <= R*R round
## the outpost's centre (Owen 12-14: a third of the home square, ~5,525 tiles). OUTPOST_MAX at unlock (Logistics),
## +1 per later era (Tech.era()). OUTPOST_STORE: the store buffer, units of all goods together.
const OUTPOST_R := 42
const OUTPOST_MAX := 3
const OUTPOST_STORE := 200
const CARRY_MAX := 5
const COLONIST_SPEED := 24              # SUB/tick = 2.8 tiles/s
const COLONIST_SPEED_DIAG := 17
const HERO_REACH := 5                   # tiles (Chebyshev) the hero can gather at
const HERO_WORK_TICKS := 75                       # BALANCE 12-05: 2.5 s per tile by hand (was 1.2 s): the hero was 2/3 of early income

## Production recipes (stage 2 generalised the stage 1A sawmill): a worker takes `in_n` of `in`
## from the building's input buffer, works `ticks` (x productivity), and adds `out_n` of `out`
## to its output buffer. Input buffers hold up to `cap`; idle colonists keep them topped up.
const OUTPUT_CAP := 12                  # goods a building holds before its workers stop
const SAWMILL_INPUT_CAP := 8            # default input buffer for every recipe building
const SAWMILL_TICKS := 180                        # BALANCE 12-05: one log -> two planks per 6 s per worker (was 3 s): planks stop piling up
const SAWMILL_PLANKS_PER_LOG := 2
const MILL_TICKS := 60                  # one wheat -> one flour per 2 s
const BAKERY_TICKS := 90                # one flour -> one bread per 3 s
const WEAVER_TICKS := 120               # two wool -> one cloth per 4 s
const MASON_TICKS := 120                # two stone -> one cut stone per 4 s
const FARM_PLANT_TICKS := 30
const FARM_HARVEST_TICKS := 30
const CROP_GROW_TICKS := 30 * 240                 # BALANCE 12-05: 4 min from planting to ripe (was 3): a farm feeds ~6, not ~24
const CROP_YIELD := 2                             # BALANCE 12-05: food per harvest (was 3): food needs a little attention
const WHEAT_YIELD := 3                  # wheat per harvest (when the farm grows wheat)
## Farms grow wheat instead of food while the colony has a staffed mill (Colony.grows_wheat; QA-2 dropped the
## bakery check) and holds less than this much wheat, so a stalled chain never takes more than this from food.
const WHEAT_TARGET := 30

## BALANCE 12-05 (lane colony-balance; DESIGN pillar 1 "chill but rewarding", tests/test_balance.gd checks it):
## costs and build work are about 3x stage 1A's so a sensible, unhurried player (hand-gathering into the pack,
## one site at a time) builds shelters before the first night and gets the first sawmill planks at ~10 min (was 2).
## Stage 2 costs lean on planks, cut stone and cloth so each chain is a goal of its own (first bread/cloth ~30-40 min).
## The crate holds 250 (was 150) and storage costs 40 logs: the crate must hold a building's cost next to the food and
## stone, or the colony deadlocks before it can afford a storage. The landing's 45 logs cover a first shelter (45).
## The sawmill (90 logs) is the day-1 goal: a sensible player finishes it after the first night, planks at ~10-11 min.
## Building kinds. size = footprint (tiles); cost = Array in Res order (see COST_ORDER);
## cap = max workers; build = work ticks (one builder); store = storage capacity it adds;
## radius = work area (tiles); beds = colonists it houses (counts as shelter at night and as
## housing for growth); recipe = see above; pen = max sheep (ranch); cat/desc = catalog text.
## COST_ORDER: [logs, stone, food, planks, wheat, flour, bread, wool, cloth, meat, cut_stone]
static var BUILDINGS := {   # static var (stage 3): _static_init pads every cost array to RES_COUNT
	"crate":       {"name": "Supply crate", "size": Vector2i(1, 1), "cost": [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0], "cap": 0, "build": 0, "store": 250, "buildable": false,
		"cat": "Storage", "desc": "Your landing supplies. Holds 250 goods; can't be moved or removed."},
	"shelter":     {"name": "Shelter", "size": Vector2i(2, 2), "cost": [45, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0], "cap": 0, "build": 600, "beds": 4,
		"cat": "Housing", "desc": "Sleeps 4 colonists through cold nights and storms."},
	"house":       {"name": "House", "size": Vector2i(2, 2), "cost": [45, 0, 0, 30, 0, 0, 0, 0, 0, 0, 0], "cap": 0, "build": 900, "beds": 6,
		"cat": "Housing", "desc": "Homes 6. Free beds and no hunger bring new settlers."},
	"stone_house": {"name": "Stone house", "size": Vector2i(3, 3), "cost": [0, 0, 0, 40, 0, 0, 0, 0, 15, 0, 60], "cap": 0, "build": 1500, "beds": 12,
		"cat": "Housing", "desc": "Homes 12 colonists. Needs cut stone and cloth."},
	"storage":     {"name": "Storage", "size": Vector2i(2, 2), "cost": [40, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0], "cap": 0, "build": 600, "store": 300,
		"cat": "Storage", "desc": "Holds 300 more goods. Colonists and the hero drop goods off here."},
	"warehouse":   {"name": "Warehouse", "size": Vector2i(3, 3), "cost": [40, 0, 0, 80, 0, 0, 0, 0, 0, 0, 40], "cap": 0, "build": 1500, "store": 800,
		"cat": "Storage", "desc": "Holds 800 more goods. Needs cut stone."},
	"campfire":    {"name": "Campfire", "size": Vector2i(1, 1), "cost": [10, 8, 0, 0, 0, 0, 0, 0, 0, 0, 0], "cap": 0, "build": 300,
		"cat": "Survival", "desc": "Warmth and light at night. Night creatures stay out of its light."},
	"woodcutter":  {"name": "Woodcutter", "size": Vector2i(2, 2), "cost": [30, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0], "cap": 2, "build": 600, "radius": 10, "gather": [Terrain.FOREST],
		"cat": "Gathering", "desc": "Workers chop nearby trees into logs."},
	"quarry":      {"name": "Quarry", "size": Vector2i(2, 2), "cost": [40, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0], "cap": 2, "build": 750, "radius": 12, "gather": [Terrain.ROCK, Terrain.BOULDER],
		"cat": "Gathering", "desc": "Workers mine nearby rock and boulders for stone."},
	"forager":     {"name": "Forager", "size": Vector2i(2, 2), "cost": [25, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0], "cap": 2, "build": 500, "radius": 12, "gather": [Terrain.BUSH],
		"cat": "Food", "desc": "Workers pick berries from nearby bushes."},
	"farm":        {"name": "Farm", "size": Vector2i(2, 2), "cost": [35, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0], "cap": 2, "build": 600, "radius": 3,
		"cat": "Food", "desc": "Workers till, plant and harvest 12 fields. Grows wheat while a mill is staffed and the colony is short of wheat."},
	"ranch":       {"name": "Ranch", "size": Vector2i(3, 3), "cost": [60, 0, 0, 20, 0, 0, 0, 0, 0, 0, 0], "cap": 2, "build": 750, "radius": 40, "pen": 12,
		"cat": "Food", "desc": "A sheep pen. Workers bring in wild grazers, shear wool and butcher spare sheep for meat. Sheep breed slowly."},
	"sawmill":     {"name": "Sawmill", "size": Vector2i(2, 2), "cost": [90, 30, 0, 0, 0, 0, 0, 0, 0, 0, 0], "cap": 2, "build": 900,
		"recipe": {"in": Res.LOGS, "in_n": 1, "out": Res.PLANKS, "out_n": SAWMILL_PLANKS_PER_LOG, "ticks": SAWMILL_TICKS},
		"cat": "Industry", "desc": "Saws logs into planks (1 log = 2 planks)."},
	"mill":        {"name": "Mill", "size": Vector2i(2, 2), "cost": [45, 20, 0, 30, 0, 0, 0, 0, 0, 0, 0], "cap": 2, "build": 900,
		"recipe": {"in": Res.WHEAT, "in_n": 1, "out": Res.FLOUR, "out_n": 1, "ticks": MILL_TICKS},
		"cat": "Food", "desc": "Grinds wheat into flour."},
	"bakery":      {"name": "Bakery", "size": Vector2i(2, 2), "cost": [0, 20, 0, 40, 0, 0, 0, 0, 0, 0, 6], "cap": 2, "build": 900,
		"recipe": {"in": Res.FLOUR, "in_n": 1, "out": Res.BREAD, "out_n": 1, "ticks": BAKERY_TICKS},
		"cat": "Food", "desc": "Bakes flour into bread: 3 meals a loaf. Needs cut stone."},
	"weaver":      {"name": "Weaver", "size": Vector2i(2, 2), "cost": [40, 0, 0, 35, 0, 0, 0, 0, 0, 0, 0], "cap": 2, "build": 750,
		"recipe": {"in": Res.WOOL, "in_n": 2, "out": Res.CLOTH, "out_n": 1, "ticks": WEAVER_TICKS},
		"cat": "Industry", "desc": "Weaves wool into cloth (2 wool = 1 cloth)."},
	"mason":       {"name": "Mason", "size": Vector2i(2, 2), "cost": [40, 30, 0, 20, 0, 0, 0, 0, 0, 0, 0], "cap": 2, "build": 750,
		"recipe": {"in": Res.STONE, "in_n": 2, "out": Res.CUT_STONE, "out_n": 1, "ticks": MASON_TICKS},
		"cat": "Industry", "desc": "Cuts stone into building blocks (2 stone = 1 cut stone)."},
}
## Build menu / catalog order (every buildable kind).
const BUILD_ORDER := ["shelter", "house", "stone_house", "storage", "warehouse", "campfire", "woodcutter", "quarry",
	"forager", "farm", "ranch", "sawmill", "mill", "bakery", "weaver", "mason"]

# --- Stage 2: housing and population growth -----------------------------------------------
## A new settler arrives after this many seconds of free beds + a food surplus, by difficulty.
const GROWTH_SECONDS := [600, 750, 900]           # BALANCE 12-05 (simfix2 HYBRID): [P, C, H] s per settler WITH a food surplus (was 480/600/720, surplus only): Chill first settler 15-25 min on every seed
const GROWTH_RATE_SURPLUS := 8                    # growth points per second with a food surplus (GROWTH_SECONDS x this = one settler) ...
const GROWTH_RATE_FED := 5                        # ... and for a fed colony without one: the fallback timer, 1.6x slower (Chill 20 min)
const GROWTH_MEALS_PER_COLONIST := 10             # BALANCE 12-05: stored meals per colonist to grow (was 4): growth follows food investment
const POP_MAX := 200                    # hard ceiling (perf guard)

# --- Stage 2: ranching ------------------------------------------------------------------------
const RANCH_CAPTURE_UNTIL := 4          # workers bring in wild grazers while the pen holds fewer
const RANCH_CAPTURE_REACH := 2          # tiles: how close a worker must get to lead a grazer away
const BREED_SECONDS := 240              # per breeding pair: 2 sheep = a lamb every 4 min, 8 = every 1 min
const WOOL_GROW_SECONDS := 120          # each sheep grows a fleece every 2 min
const FLEECE_CAP := 12                  # unshorn fleeces a pen holds
const SHEAR_TICKS := 60
const WOOL_PER_SHEAR := 2
const RANCH_BUTCHER_AT := 8             # butcher one sheep (keeping 7) when the pen holds this many
const BUTCHER_TICKS := 90
const MEAT_PER_SHEEP := 4               # 4 meat = 8 meals
const GRAZER_MEAT := 2                            # BALANCE 12-05: a hunted grazer: 2 meat = 4 meals (was 4): a full-time hunter feeds ~2x the landing colony, not 16x

# --- Stage 2: hero pack, deconstruct ---------------------------------------------------------
const HERO_PACK_LIMIT := 40             # total items the hero can carry (DESIGN "Hero carrying")
const HERO_USE_REACH := 8               # tiles from the hero to a storage building to deposit/withdraw
const DECONSTRUCT_REFUND_PCT := 100     # of the build cost, back into storage (what fits)

# --- Day / night (stage 1B) ------------------------------------------------------
const DAY_TICKS := 30 * 600             # one full day = 10 game min (10 real min at 1x)
const NIGHT_START := DAY_TICKS * 7 / 10 # 7 min of day, then 3 min of night; day_time 0 = sunrise
const START_DAY_TIME := 30 * 60         # new games land 60 s after sunrise. BALANCE 12-05 (simfix2; was 20 s): the first night (5.7-8.7 min) now splits no sawmill: first planks 8-12 min
const DUSK_CALL := 30 * 15              # colonists head for shelter this long before nightfall
# The real sun (sim.sun_on, sim/sun.gd): local time of day follows longitude. Running worlds
# switch with the host's one-way "/sun on" cheat (applies at the next planet day boundary).
const SUN_NEW_WORLDS := false           # flip to true to start NEW worlds with the real sun on
const SUN_GRACE_COLD_MULT := 2          # Q1: a joiner's first local night gets this x the cold grace

# --- Storms -------------------------------------------------------------------------
const STORM_FIRST := DAY_TICKS + DAY_TICKS / 4   # the first storm never comes before 12.5 min
const STORM_GAP := [30 * 600, 30 * 1500]  # 10..25 min from the end of one storm to the next
const STORM_LEN := [30 * 45, 30 * 90]     # a storm lasts 45..90 s
const STORM_WARN := 30 * 30               # HUD warning this long before it hits
const STORM_CALL := 30 * 10               # colonists head for shelter this long before it hits
const STORM_SPEED_PCT := 70               # everyone moves at 70% in a storm
const STORM_DMG := [0, 0, 2]              # hp/s in a storm, by difficulty (Hard only). Only housing protects (colonists inside, the hero within SHELTER_WARM_RADIUS); a campfire does not

# --- Cold, shelter, warmth ---------------------------------------------------------
const WARM_RADIUS := 5                  # tiles (Chebyshev) a campfire keeps warm
const LIGHT_RADIUS := 6                 # tiles a campfire lights: night creatures never step inside
const SHELTER_WARM_RADIUS := 2          # the hero is warm this close to a shelter (he can't go inside)
const COLONIST_HP := 100
const COLD_GRACE := [20, 20, 90]                  # BALANCE 12-05: seconds in the night cold before it hurts [P, C, H] (Hard was 45): ~2 min before real danger
const COLD_DMG := [0, 2, 3]             # colonist hp/s once cold; Peaceful: cold only slows
const COLD_SLOW_PCT := 70               # a cold colonist moves at 70%
const DOWN_UP_HP := 60                  # a downed colonist (Chill) gets up again at this hp
const DOWN_SPEED_PCT := 40              # downed colonists crawl to shelter at 40%
const HEAL_SHELTER := 3                 # hp/s inside a shelter
const HEAL_WARM := 1                    # hp/s when warm elsewhere (day, or by a campfire)

# --- Hero health and combat ------------------------------------------------------------
const HERO_HP := 100
const HERO_COLD_GRACE := 10            # seconds out in the cold before it nibbles at the hero
const HERO_COLD_DMG := [0, 1, 1]        # hero hp lost per HERO_COLD_EVERY s out in the cold
const HERO_COLD_EVERY := [1, 2, 1]
const HERO_COLD_FLOOR := [100, 25, 0]   # cold alone never takes the hero below this (mild)
const HERO_COLD_SLOW_PCT := 85
const HERO_REGEN_DELAY := 30 * 5        # no damage for 5 s (and not cold) -> regenerate
const HERO_REGEN_EVERY := 15            # +1 hp every 0.5 s
const HERO_RESPAWN_TICKS := 30 * 5      # knocked out for 5 s, then back at a shelter / the crate
const HERO_ATTACK_TICKS := 12           # one swing per 0.4 s
const HERO_ATTACK_REACH := 384          # SUB (1.5 tiles), hero centre to creature centre
const HERO_DMG := 10

# --- Creatures -------------------------------------------------------------------------
enum Creature { GRAZER, STALKER }
const CREATURE_NAMES := ["grazer", "night stalker"]
const GRAZER_HP := 20
const GRAZER_SPEED := 10                # SUB/tick (1.2 tiles/s) grazing
const GRAZER_FLEE_SPEED := 40           # 4.7 tiles/s: slower than the hero, so a hunt is a chase
const GRAZER_FLEE_TICKS := 30 * 4
const GRAZER_HOME_MIN := 2                        # BALANCE 12-05: herds respawn near the colony only below this (was 4): hunting is no bottomless tap
const GRAZER_HERO_MIN := 3              # ... and near the hero when he is away from it
const GRAZER_MAX := 16
const STALKER_HP := 40
const STALKER_SPEED := 30               # 3.5 tiles/s (hero 7.5)
const STALKER_PER_ZONE := [0, 2, 4]     # night creatures around the hero / the colony, by difficulty
const STALKER_DMG := [0, 8, 12]         # per bite, by difficulty (QA-1: Hard 15 -> 12)
const STALKER_BITE_TICKS := 45
const STALKER_BITE_REACH := 288         # SUB
const STALKER_AGGRO := 18               # tiles: hunts the nearest hero/colonist this close
const SAFE_RADIUS := 16                 # tiles round the crate where night creatures never spawn
const STALKER_FIRST_SPAWN := [30 * 10, 30 * 10, 30 * 100]  # BALANCE 12-05: first night creature after nightfall [P, C, H] (Hard was 75 s): first Hard death ~115 s, not 78
const DAWN_LEAVE_TICKS := 30 * 6        # at dawn they run off and are gone within 6 s
const CREATURE_SPAWN_EVERY := 90        # spawn check every 3 s
const CREATURE_ZONE := 48               # tiles: spawn area around the hero / the colony
const CREATURE_DESPAWN := 72            # tiles from both hero and colony: removed (local sim only)

# --- QA-1 fixes: storage, unreachable jobs, respawn, landing, night warnings --------------
const FOOD_ROOM_MIN := 20               # storage slots colonists never fill with non-food goods ...
const FOOD_ROOM_PER_COLONIST := 10                # ... or this many per colonist if more (= GROWTH_MEALS_PER_COLONIST; at most half the capacity)
const UNREACH_RETRY_TICKS := 30 * 60    # a building colonists can't walk to is skipped this long, then retried
const REACH_FLOOD_TILES := 400          # placement: ground round a site closing off within this many tiles = unreachable
const HERO_RESPAWN_GUARD := 30 * 6      # after a respawn: no damage at all for 6 s ...
const HERO_RESPAWN_CALM := 30 * 30      # ... and night stalkers walk away and leave him alone for 30 s, unless he hits one (hero_guard counts this down)
const HERO_CALM_TILES := 24             # stalkers this close to him walk away meanwhile (over STALKER_AGGRO)
const HERO_CALM_EDGE := 4               # ... and wait this many tiles further out, so they do not turn back and forth
const HERO_TRAP_TILES := 48             # a pocket smaller than this, closed off by buildings, traps the hero
const HERO_UNSTICK_TICKS := 45          # pushing in such a pocket this long: moved to the nearest free tile outside
const LANDING_MIN_AREA := 500           # a landing needs this many reachable tiles ...
const LANDING_FLOOD_MAX := 3000         # ... including a forest tile, within this many
const CHEAT_ARG_MAX := 1000000000      # QA-2: console cheat numbers are clamped to +-this
const CHEAT_STORM_MAX_S := 600          # QA-2: /weather storm <s> is at most 10 min
const CHEAT_TP_SEARCH := 20             # QA-2: /tp looks this many rings out (ring cache max) for free ground, else refuses
const GRAZER_REACH_EXPAND := 1000       # QA-2: A* budget of the "can colonists walk to this herd spot" check
const GRAZER_WALL_TICKS := 30 * 300     # QA-2: a grazer no colonist could reach is left alone this long (5 min)
const GATHER_MIN_TILES := 8             # QA-2: a woodcutter/quarry/forager needs this many tiles in its radius to be placed
const LANDING_FOREST_RADIUS := 15       # QA-2: forest tiles counted in this square radius round the landing ...
const LANDING_FOREST_MIN := 12          # ... at least this many (a grove a woodcutter beside the crate can use)
const LANDING_CRATE_SLACK := 6          # the crate lands up to 6 tiles from the landing tile: forest is counted that much closer
const LANDING_SEARCH_STAGES := [48, 160, 400]  # find_landing ring radii per forest-table stage (cheap first)
const LANDING_TEMPERATE_PCT := 60       # BIO-LAND (gen 2): >= this % of the LANDING_TEMPERATE_RADIUS box round the landing is TEMPERATE
const LANDING_WIDE_STAGES := [600, 800, 1000, 1200]  # BIO-LAND-3 (gen 2): no tile within the last search stage passes -> find_landing
                                        # keeps going outward (same order) band by band to these radii, before its fallback
const LANDING_TEMPERATE_RADIUS := 64    # BIO-LAND (gen 2): the temperate share is counted in this square radius (129 x 129 = 16641 tiles)
const NIGHT_WARN := 30 * 60             # "night in a minute" warning when colonists lack shelter or a campfire

# --- Exploration (map view) ---------------------------------------------------------

static func is_passable(t: int) -> bool:
	return PASSABLE[t]

static func wrap_x(x: int) -> int:
	return posmod(x, WORLD_W)

## Shortest signed difference a-b on the wrapped x axis, in SUB units.
static func wrap_delta_sub(a: int, b: int) -> int:
	var d := posmod(a - b, WORLD_W_SUB)
	if d > WORLD_W_SUB / 2:
		d -= WORLD_W_SUB
	return d

## Shortest signed difference a-b on the wrapped x axis, in tiles.
static func wrap_dx(a: int, b: int) -> int:
	var d := posmod(a - b, WORLD_W)
	if d > WORLD_W / 2:
		d -= WORLD_W
	return d

## No damage and no soldier's target: riding a vessel, or just back from a knock-out (hero_guard counts down from
## HERO_RESPAWN_CALM; what is left after HERO_RESPAWN_GUARD ticks only keeps the night stalkers off).
static func hero_safe(guard: int) -> bool:
	return guard > HERO_RESPAWN_CALM - HERO_RESPAWN_GUARD

## Chebyshev tile distance with east-west wrap.
static func tile_dist(a: Vector2i, b: Vector2i) -> int:
	return maxi(absi(wrap_dx(a.x, b.x)), absi(a.y - b.y))

## Integer tile key (wrapped x). Used for diffs, occupancy and reservations.
static func tkey(x: int, y: int) -> int:
	return y * WORLD_W + posmod(x, WORLD_W)

static func key_tile(k: int) -> Vector2i:
	return Vector2i(k % WORLD_W, k / WORLD_W)

# --- Stage 2 helpers ---------------------------------------------------------------------

## A fresh per-resource Array (RES_COUNT zeros).
static func zeros() -> Array:
	var a: Array = []
	a.resize(RES_COUNT)
	a.fill(0)
	return a

## Resource index from an id ("cut_stone"), a display name ("cut stone"), any case, or an
## int/numeric string index. -1 if unknown.
static func res_index(v) -> int:
	if typeof(v) == TYPE_INT or typeof(v) == TYPE_FLOAT:
		var i := int(v)
		return i if i >= 0 and i < RES_COUNT else -1
	var s := str(v).strip_edges().to_lower().replace(" ", "_").replace("-", "_")
	if s.is_valid_int():
		return res_index(s.to_int())
	var j := RES_IDS.find(s)
	if j < 0 and s.ends_with("s"):
		j = RES_IDS.find(s.trim_suffix("s"))   # "breads", "cut_stones"
	return j

## Data-driven building catalog (hotbar + inventory UI): every buildable kind in BUILD_ORDER.
## Each entry: {id, name, category, cost: {res_id: n} (non-zero only), size: Vector2i, desc}.
static func catalog() -> Array:
	var out: Array = []
	for kind in BUILD_ORDER:
		var d: Dictionary = BUILDINGS[kind]
		var cost := {}
		for r in RES_COUNT:
			if int(d.cost[r]) > 0:
				cost[RES_IDS[r]] = int(d.cost[r])
		out.append({"id": kind, "name": d.name, "category": d.cat, "cost": cost, "size": d.size, "desc": d.desc})
	return out

# --- Stage 3: industry and automation (lane s3sim; contract in NOTES "Stage 3 contract") -----
## Resources COAL, IRON_ORE, IRON, PARTS were appended to Res (RES_COUNT 15); v0.2.1 appended SALTPETER..ENGINE
## (RES_COUNT 22). Older saves' shorter per-Res arrays are padded with 0 on load (Colony._pad). Stage 1-2 cost
## arrays stay 11 long in the source; _static_init pads them, so every reader sees RES_COUNT.

## Ore deposits are their own layer over the terrain (World.deposit_at), never terrain ids.
## One possible deposit per DEPOSIT_CELL x DEPOSIT_CELL cell (WORLD_W % 16 == 0, so cells wrap).
## v0.2.1: SALTPETER and OIL appended. They are placed by a separate post-pass (WorldGen.deposit_cell, own hash
## streams) only on cells the iron/coal pass left empty, so every older deposit stays bit-identical.
enum Deposit { NONE, IRON, COAL, SALTPETER, OIL }
const DEPOSIT_NAMES := ["", "iron ore", "coal", "saltpeter", "oil"]
const DEPOSIT_RES := [-1, Res.IRON_ORE, Res.COAL, Res.SALTPETER, Res.OIL]       # what a mine on it produces
const DEPOSIT_CELL := 16
const DEPOSIT_AMOUNT := [0, 900, 1100, 700, 1000]                   # base units in a deposit (finite but large) ...
const DEPOSIT_AMOUNT_VAR := [0, 300, 400, 300, 400]                # ... plus up to this much (seeded)

## Stage 3 building kinds. Kept out of BUILDINGS so stage 1-2 readers (art tests, catalog())
## don't see them before the view lane draws them: read every kind through bdef(kind).
## Extra fields: tech (node id that unlocks it), craft (ins [[res, n], ...], out = res index or
## "deposit" (mine: the deposit's ore) / "research" (points) / "fuel" (generator seconds), out_n,
## ticks), power_use / power_gen (units), pole, well, deposit (must sit on a deposit), wood (burns),
## wears (machine wear). Cost arrays are RES_COUNT long:
## [logs, stone, food, planks, wheat, flour, bread, wool, cloth, meat, cut_stone, coal, iron_ore, iron, parts,
##  saltpeter, steel, oil, fuel, gunpowder, explosive, engine]
const RESEARCH_TICKS := 900             # research hut: 2 planks (+ 1 cloth, optional) -> RESEARCH_PER_CYCLE(_PLANKS) points per 30 s
const RESEARCH_PER_CYCLE := 5               # ... with the optional cloth (the normal rate)
const RESEARCH_PER_CYCLE_PLANKS := 3        # simfix2 (lead decision): planks alone research at this lower rate (seed 2 has no cloth)
const MINE_TICKS := 180                 # one ore or coal per 6 s per miner
const SMELT_TICKS := 150                # 1 iron ore + 1 coal -> 1 iron per 5 s
const MACHINE_TICKS := 240              # 2 iron -> 1 part per 8 s (powered)
const STOKE_TICKS := 60                 # a stoker feeds 1 coal = GEN_FUEL_PER_COAL s of burning
const GEN_FUEL_PER_COAL := 45
const GEN_FUEL_MAX := 180               # stokers stop at this many seconds of fuel
const BUILDINGS_S3 := {
	"research_hut":   {"name": "Research hut", "size": Vector2i(2, 2), "cost": [10, 6, 0, 15, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0], "cap": 2, "build": 300,
		"tech": "", "wood": true,
		"craft": {"ins": [[Res.PLANKS, 2]], "opt": [[Res.CLOTH, 1]], "out": "research", "out_n": RESEARCH_PER_CYCLE, "out_n_plain": RESEARCH_PER_CYCLE_PLANKS, "ticks": RESEARCH_TICKS},
		"cat": "Industry", "desc": "Workers turn planks into research points. Cloth makes it faster."},
	"mine":           {"name": "Mine", "size": Vector2i(2, 2), "cost": [12, 0, 0, 8, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0], "cap": 3, "build": 360,
		"tech": "mining", "wood": true, "deposit": true,
		"craft": {"ins": [], "out": "deposit", "out_n": 1, "ticks": MINE_TICKS},
		"cat": "Industry", "desc": "Place on an iron or coal deposit. Workers dig ore or coal until the deposit runs out."},
	"smelter":        {"name": "Smelter", "size": Vector2i(2, 2), "cost": [6, 20, 0, 0, 0, 0, 0, 0, 0, 0, 6, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0], "cap": 2, "build": 420,
		"tech": "smelting", "wood": false,
		"craft": {"ins": [[Res.IRON_ORE, 1], [Res.COAL, 1]], "out": Res.IRON, "out_n": 1, "ticks": SMELT_TICKS},
		"cat": "Industry", "desc": "Smelts iron ore with coal into iron."},
	"machine_shop":   {"name": "Machine shop", "size": Vector2i(3, 3), "cost": [0, 0, 0, 20, 0, 0, 0, 0, 0, 0, 10, 0, 0, 10, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0], "cap": 2, "build": 600,
		"tech": "machining", "wood": false, "power_use": 6, "wears": true,
		"craft": {"ins": [[Res.IRON, 2]], "out": Res.PARTS, "out_n": 1, "ticks": MACHINE_TICKS},
		"cat": "Industry", "desc": "Makes parts from iron. Needs power."},
	"coal_generator": {"name": "Coal generator", "size": Vector2i(2, 2), "cost": [0, 15, 0, 6, 0, 0, 0, 0, 0, 0, 0, 0, 0, 8, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0], "cap": 1, "build": 420,
		"tech": "power", "wood": false, "power_gen": 10, "wears": true,
		"craft": {"ins": [[Res.COAL, 1]], "out": "fuel", "out_n": GEN_FUEL_PER_COAL, "ticks": STOKE_TICKS},
		"cat": "Power", "desc": "A stoker burns coal for 10 power. Connect it with power poles."},
	"wind_turbine":   {"name": "Wind turbine", "size": Vector2i(1, 1), "cost": [0, 0, 0, 12, 0, 0, 0, 0, 0, 0, 0, 0, 0, 6, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0], "cap": 0, "build": 300,
		"tech": "wind_power", "wood": false, "power_gen": 4, "wears": true,
		"cat": "Power", "desc": "No fuel needed. Power follows the wind, doubled in storms."},
	"power_pole":     {"name": "Power pole", "size": Vector2i(1, 1), "cost": [2, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0], "cap": 0, "build": 60,
		"tech": "power", "wood": true, "pole": true,
		"cat": "Power", "desc": "Carries power between poles in range and to nearby generators and machines."},
	"well":           {"name": "Well", "size": Vector2i(1, 1), "cost": [2, 8, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0], "cap": 0, "build": 150,
		"tech": "fire_safety", "wood": false, "well": true, "svc": 12, "radius": 12,
		"cat": "Survival", "desc": "Colonists fighting a fire nearby put it out much faster."},
	# lane charter (stage 4 gate, DESIGN "Stage 4 scope: Economy" L1b): public works, one per colony (`unique`). Its panel
	# signs the town charter (econ_charter); the sim refuses that command without a finished Town Hall (Sandbox.econ_command).
	"town_hall":      {"name": "Town Hall", "size": Vector2i(3, 3), "cost": [40, 0, 0, 100, 0, 0, 0, 0, 20, 0, 80, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0], "cap": 0, "build": 1800,
		"tech": "civics", "wood": false, "unique": true, "svc": 24,
		"cat": "Housing", "desc": "The seat of the town. One per colony. Sign the town charter here to start money, taxes and businesses."},
}
const BUILD_ORDER_S3 := ["research_hut", "mine", "smelter", "machine_shop", "coal_generator", "wind_turbine", "power_pole", "well",
	"town_hall"]
## Stage 1-2 kinds that never burn (everything else of stage 1-2 is wooden); stage 3: `wood`.
const FIREPROOF_KINDS := ["crate", "campfire", "stone_house", "warehouse", "bakery"]

# Power (units are abstract; a coal generator makes 10, a machine shop uses 6).
const POLE_LINK := 8                    # tiles (Chebyshev) between two poles that connect
const POLE_REACH := 5                   # tiles from a pole to a building's footprint that connects
const WIND_SWING_TICKS := 30 * 240      # wind rises and falls over 4 min (deterministic, no RNG) ...
const WIND_PCT := [50, 150]             # ... between these percents of power_gen
const WIND_STORM_PCT := 200             # and doubles in a storm
# Machine wear (powered buildings: consumers and generators), OFF on Peaceful.
const WEAR_SECONDS := [0, 18, 9]        # running seconds per 1% wear, by difficulty (0 = off)
const WEAR_SLOW_MAX := 50               # at 100% wear it runs at 50%; it never breaks
const WEAR_REPAIR_AT := 40              # haulers bring 1 part from this wear; the part resets it to 0
# Fire, OFF on Peaceful. Lightning only strikes in storms, only wooden finished buildings.
const FIRE_STRIKE_PERMIL := [0, 5, 10]  # chance per storm second that lightning sets one alight
const FIRE_SPREAD_SECONDS := 30         # every this many seconds a fire may jump ...
const FIRE_SPREAD_PCT := [0, 35, 60]    # ... with this chance to ONE wooden neighbour ...
const FIRE_SPREAD_GAP := 1              # ... whose footprint is at most this many tiles away
const FIRE_BURNOUT := [0, 240, 0]       # Chill: a fire nobody puts out dies after this (buffers lost)
const FIRE_DESTROY := [0, 0, 180]       # Hard: ... or the building burns down after this
const DOUSE_TICKS := 90                 # one bucket
const DOUSE_PCT := [0, 35, 30]          # chance a bucket puts it out ...
const WELL_BONUS_PCT := 40              # ... plus this with a finished well within its radius
const FIREFIGHTERS := 4                 # colonists per fire
# Roads (tech "roads"): a layer of tiles, not buildings.
const ROAD_SPEED_PCT := 150             # anyone walking on a road
const ROAD_COST := 1                    # stone per tile (cut stone if there is no stone); refunded on removal
# Automation rules.
const TARGET_MAX := 9999
const RESTOCK_MAX := 60
const AUTO_ASSIGN_TICKS := 150          # auto-assign runs every 5 s ...
const AUTO_IDLE_PER := 8                # ... and keeps 1 idle colonist per this many (at least 1) for hauling
# Tech effects (percent).
const TOOLS_PCT := 125                  # better_tools: gathering (hero and workers)
const DEEP_MINING_PCT := 125
const BLAST_FURNACE_PCT := 125
const LONG_WIRES_PCT := 150             # pole link and reach
const BIG_STORAGE_PCT := 150            # warehouse capacity

## Definition of any building kind (stage 1-2 or 3). Cost arrays are RES_COUNT long.
## Army wave 1 (defences H14): falls back to BUILDINGS_ARMY (the defence pieces and the barracks).
## perf-city: one lookup per call (the colony asks this thousands of times per idle think). The cache holds the same
## row dictionaries as the tables (looked up in the same order the first time), and the tables never change rows.
static var _bdef_c := {}

static func bdef(kind: String) -> Dictionary:
	var d = _bdef_c.get(kind)
	if d != null:
		return d
	if BUILDINGS.has(kind):
		d = BUILDINGS[kind]
	elif BUILDINGS_S3.has(kind):
		d = BUILDINGS_S3[kind]
	elif BUILDINGS_MODERN.has(kind):
		d = BUILDINGS_MODERN[kind]
	elif BUILDINGS_JOBS.has(kind):
		d = BUILDINGS_JOBS[kind]
	elif BUILDINGS_BRIDGE.has(kind):
		d = BUILDINGS_BRIDGE[kind]
	elif TOWN_PLANTS.has(kind):
		d = BUILDINGS_LEVELS[kind]
	elif BUILDINGS_ARMY.has(kind):
		d = BUILDINGS_ARMY[kind]
	elif BUILDINGS_OUTPOST.has(kind):
		d = BUILDINGS_OUTPOST[kind]
	elif BUILDINGS_SPACE.has(kind):
		d = BUILDINGS_SPACE[kind]
	else:
		d = transport_rows()[kind]   # v0.2.3 transport: dock / harbour / airport (sim/transport/defs_transport.gd)
	_bdef_c[kind] = d
	return d

static func has_kind(kind: String) -> bool:
	return BUILDINGS.has(kind) or BUILDINGS_S3.has(kind) or BUILDINGS_ARMY.has(kind) or BUILDINGS_MODERN.has(kind) \
		or BUILDINGS_JOBS.has(kind) or BUILDINGS_BRIDGE.has(kind) or transport_rows().has(kind) or BUILDINGS_OUTPOST.has(kind) \
		or BUILDINGS_SPACE.has(kind) or TOWN_PLANTS.has(kind)

## v0.2.3 transport (sim/transport/API.md 8): DT.BUILDINGS_TRANSPORT, loaded on first use (defs_transport.gd preloads
## this file, so a const preload here would be a cycle). The rows never change, like the other tables.
static var _tr_rows = null

static func transport_rows() -> Dictionary:
	if _tr_rows == null:
		# v0.2.4 LV-B: defs_transport.gd keeps its RES_COUNT_V023-long cost rows; the copy is padded to RES_COUNT
		# like BUILDINGS (_static_init) so every bdef(kind).cost has one entry per good.
		var rows: Dictionary = load("res://sim/transport/defs_transport.gd").BUILDINGS_TRANSPORT.duplicate(true)
		for kind in rows:
			var c: Array = rows[kind].cost
			while c.size() < RES_COUNT:
				c.append(0)
		_tr_rows = rows
	return _tr_rows

static func is_transport_kind(kind: String) -> bool:
	return transport_rows().has(kind)

## Army wave 1: a BUILDINGS_ARMY row placed through the walls / defences commands (it has a "piece" key: walls.gd
## kind, or "" = spike trap), never as a colony building. The barracks has no "piece": it is a colony building.
static func is_army_piece(kind: String) -> bool:
	return BUILDINGS_ARMY.has(kind) and BUILDINGS_ARMY[kind].has("piece")

static func is_s3_kind(kind: String) -> bool:
	return BUILDINGS_S3.has(kind)

## True if the building kind is wooden (fire can start in it and spread to it).
static func burns(kind: String) -> bool:
	if BUILDINGS_S3.has(kind):
		return bool(BUILDINGS_S3[kind].get("wood", false))
	if BUILDINGS_ARMY.has(kind):
		return bool(BUILDINGS_ARMY[kind].get("wood", false))
	if BUILDINGS_MODERN.has(kind):
		return bool(BUILDINGS_MODERN[kind].get("wood", false))
	if BUILDINGS_JOBS.has(kind):
		return bool(BUILDINGS_JOBS[kind].get("wood", false))
	return BUILDINGS.has(kind) and not FIREPROOF_KINDS.has(kind)

## Stage 3 catalog entries (BUILD_ORDER_S3), same shape as catalog() plus "tech" (unlocking node
## id, "" = always). Locked kinds are listed too: filter with colony.tech.kind_unlocked(id).
static func catalog_s3() -> Array:
	var out: Array = []
	for kind in BUILD_ORDER_S3:
		var d: Dictionary = BUILDINGS_S3[kind]
		var cost := {}
		for r in RES_COUNT:
			if int(d.cost[r]) > 0:
				cost[RES_IDS[r]] = int(d.cost[r])
		out.append({"id": kind, "name": d.name, "category": d.cat, "cost": cost, "size": d.size, "desc": d.desc, "tech": d.tech})
	return out

static func _static_init() -> void:
	for kind in BUILDINGS:
		var c: Array = BUILDINGS[kind].cost
		while c.size() < RES_COUNT:
			c.append(0)

# --- Army defences (lane army-defences, appended) ------------------------------------------------------------
# Build-menu rows for the defence pieces. Kept apart from BUILDINGS / BUILDINGS_S3 (those drive art, the tech
# tree and colony buildings; bdef / has_kind fall back to it and catalog_army() lists it (defences H14); the
# army-view lane wires the menu with the art). "piece" = the sim/army/walls.gd kind placed (cost must equal Walls.COSTS for it); "" = not a walls piece
# (the spike trap lives in sim/army/defences.gd). "build" ticks are provisional (no construction site yet).
# cost order: LOGS, STONE, FOOD, PLANKS, WHEAT, FLOUR, BREAD, WOOL, CLOTH, MEAT, CUT_STONE, COAL, IRON_ORE, IRON, PARTS
const BUILDINGS_ARMY := {
	"palisade":   {"name": "Palisade", "piece": "palisade", "size": Vector2i(1, 1), "cost": [2, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
		"build": 90, "tech": "", "wood": true, "cat": "Defence", "desc": "A sharpened log wall. Cheap, quick, burns."},
	"stone_wall": {"name": "Stone wall", "piece": "stone_wall", "size": Vector2i(1, 1), "cost": [0, 2, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
		"build": 150, "tech": "", "wood": false, "cat": "Defence", "desc": "A thick stone wall that blocks shots and does not burn."},
	"gate":       {"name": "Gate", "piece": "gate", "size": Vector2i(1, 1), "cost": [4, 0, 0, 2, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
		"build": 120, "tech": "", "wood": true, "cat": "Defence", "desc": "Opens for your people and allies, shuts for enemies. Lock it to keep everyone out."},
	"stone_gate": {"name": "Stone gate", "piece": "stone_gate", "size": Vector2i(1, 1), "cost": [0, 0, 0, 2, 0, 0, 0, 0, 0, 0, 4, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
		"build": 180, "tech": "", "wood": false, "cat": "Defence", "desc": "A gate in stone: tougher than wood and fireproof."},
	"tower":      {"name": "Watchtower", "piece": "tower", "size": Vector2i(1, 1), "cost": [0, 15, 0, 10, 0, 0, 0, 0, 0, 0, 6, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
		"build": 600, "tech": "", "wood": false, "garrison": 2, "cat": "Defence", "desc": "Holds two soldiers, who shoot further from up high."},
	"gun_turret": {"name": "Gun turret", "piece": "gun_turret", "size": Vector2i(1, 1), "cost": [0, 0, 0, 8, 0, 0, 0, 0, 0, 0, 0, 0, 0, 12, 4, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
		"build": 450, "tech": "machining", "wood": false, "ammo": 300, "cat": "Defence", "desc": "Fires at enemies in range while it has ammo. Colonists bring more."},
	"spike_trap": {"name": "Spike trap", "piece": "", "size": Vector2i(1, 1), "cost": [0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 2, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
		"build": 90, "tech": "smelting", "wood": false, "hp": 80, "cat": "Defence", "desc": "Hurts and slows the first enemy to step on it. Re-arming takes 1 iron."},
	# v0.2.1 L11 (L10 item 4; army-modern s6): the modern pieces (tech "fortification"; cost == Walls.cost, so they pay
	# STEEL) and the landmine (tech "explosives"; "piece" "" = a defences trap laid with the "mine" command; it costs
	# 1 LANDMINE from the armoury, so no stock cost here). Not in BUILD_ORDER_ARMY / CATALOG_ORDER_ARMY: the army
	# menu (lane L16) decides where they show. Upgrades in place: the wall_upgrade command (Walls.UPGRADE).
	"concrete_wall": {"name": "Concrete wall", "piece": "concrete_wall", "size": Vector2i(1, 1), "cost": [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 4, 0, 0, 0, 0, 0, 2, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
		"build": 240, "tech": "fortification", "wood": false, "cat": "Defence", "desc": "Reinforced concrete. Shrugs off small arms and fire."},
	"bunker":     {"name": "Bunker", "piece": "bunker", "size": Vector2i(1, 1), "cost": [0, 15, 0, 10, 0, 0, 0, 0, 0, 0, 14, 0, 0, 0, 0, 0, 8, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
		"build": 900, "tech": "fortification", "wood": false, "garrison": 4, "cat": "Defence", "desc": "Holds four soldiers behind thick concrete; they shoot further."},
	"mg_nest":    {"name": "MG nest", "piece": "mg_nest", "size": Vector2i(1, 1), "cost": [0, 0, 0, 8, 0, 0, 0, 0, 0, 0, 0, 0, 0, 12, 6, 0, 6, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
		"build": 600, "tech": "fortification", "wood": false, "cat": "Defence", "desc": "A machine gun that sweeps infantry. Colonists bring cartridges."},
	"at_gun":     {"name": "AT gun", "piece": "at_gun", "size": Vector2i(1, 1), "cost": [0, 0, 0, 4, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 8, 0, 10, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
		"build": 600, "tech": "fortification", "wood": false, "cat": "Defence", "desc": "Slow, heavy shots that punch through armour. Colonists bring shells."},
	# navy-n4 (navy-air plan): the coast and air defences. Era 2 (tech on the navy nodes; cost == Walls.cost, so
	# they pay STEEL). The plan's radar "power" cost is PARTS (there is no power resource).
	# lv-port: cost rows carry RES_COUNT (27) entries, the level goods 22-26 at 0, like every other const row.
	"aa_gun":     {"name": "AA gun", "piece": "aa_gun", "size": Vector2i(1, 1), "cost": [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 40, 0, 0, 15, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
		"build": 600, "tech": "radar_aa", "wood": false, "cat": "Defence", "desc": "A quick-firing gun that shoots only at planes. Colonists bring cartridges."},
	"coastal_gun": {"name": "Coastal gun", "piece": "coastal_gun", "size": Vector2i(1, 1), "cost": [0, 90, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 50, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
		"build": 1200, "tech": "naval_yards", "wood": false, "cat": "Defence", "desc": "A heavy gun that shoots only at ships out on the water. Colonists bring shells."},
	"radar_post": {"name": "Radar post", "piece": "radar_post", "size": Vector2i(1, 1), "cost": [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 60, 10, 0, 25, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
		"build": 600, "tech": "radar_aa", "wood": false, "cat": "Defence", "desc": "AA and coastal guns within 14 tiles shoot at full range."},
	"sky_launcher": {"name": "Sky launcher", "piece": "sky_launcher", "size": Vector2i(1, 1), "cost": [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 30, 0, 40, 0, 0, 0, 0, 0, 0, 0, 0, 10, 0],
		"build": 1200, "tech": "rocketry", "wood": false, "cat": "Defence", "desc": "Shoots only at enemy ships in orbit. Needs a radar post close by. Colonists bring shells."},
	"landmine":   {"name": "Landmine", "piece": "", "size": Vector2i(1, 1), "cost": [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
		"build": 60, "tech": "explosives", "wood": false, "cat": "Defence", "desc": "Buried; blows up under the first enemy. Uses one landmine from the armoury."},
	# Barracks (sim/army/barracks.gd B7): a colony building (no "piece"), recruits train here; its 12 beds count in
	# housing_capacity(). tech "" until a "drill" tech exists in sim/tech.gd (then set it here).
	"barracks":   {"name": "Barracks", "size": Vector2i(3, 3), "cost": [20, 20, 0, 10, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
		"cap": 0, "build": 1200, "hp": 500, "beds": 12, "tech": "", "wood": false, "cat": "Military",
		"desc": "Trains colonists into soldiers. Sleeps 12."},
}
## Army wave 1 (defences H9): the stock good a colonist carries for each restock job kind of sim/army/defences.gd
## (job_want(k)[0]). One "ammo" crate = 1 iron = Defences.ROUNDS_PER_AMMO rounds (provisional: no ammo good yet).
const ARMY_JOB_RES := {"ammo": Res.IRON, "iron": Res.IRON}
## Army wave 1 (supply H5): rounds in one carried "ammo" crate when the Supply holds turret ammo (= Defences
## ROUNDS_PER_AMMO; tests/test_army_colony_supply.gd asserts they match).
const ARMY_ROUNDS_PER_CRATE := 10
const BUILD_ORDER_ARMY := ["palisade", "stone_wall", "gate", "stone_gate", "tower", "gun_turret", "spike_trap"]
## Army build menu: BUILD_ORDER_ARMY, then the army's colony buildings (barracks). Kept apart so BUILD_ORDER_ARMY
## stays "wall/defence pieces only" (tests read row.piece for each).
const CATALOG_ORDER_ARMY := ["palisade", "stone_wall", "gate", "stone_gate", "tower", "gun_turret", "spike_trap", "barracks"]

## Army wave 1 (defences H14): the army build catalog, same shape as catalog_s3() plus "piece" (the walls.gd kind
## or "" = spike trap; absent = a colony building such as the barracks, placed with the normal build command).
## Not merged into catalog(): stage 1-2 menus and their tests keep their kinds. Filter locked rows with
## colony.tech.unlocked(tech) when tech != "".
static func catalog_army() -> Array:
	var out: Array = []
	for kind in CATALOG_ORDER_ARMY:
		var d: Dictionary = BUILDINGS_ARMY[kind]
		var cost := {}
		for r in mini(RES_COUNT, d.cost.size()):
			if int(d.cost[r]) > 0:
				cost[RES_IDS[r]] = int(d.cost[r])
		var e := {"id": kind, "name": d.name, "category": d.cat, "cost": cost, "size": d.size, "desc": d.desc,
			"tech": d.get("tech", "")}
		if d.has("piece"):
			e["piece"] = d.piece
		out.append(e)
	return out

# --- v0.2.1 modern army: workshops (lane v021-L3, army-modern plan 3.3 / 7.1 / 10.3) ------------------------------
## Material works and arms workshops. Kept apart from BUILDINGS / BUILDINGS_S3 / BUILDINGS_ARMY (those drive the
## stage 1-3 art tests, the stage 3 tech tree and the defences menu); bdef / has_kind / burns fall back to it.
## Kind names follow sim/tech.gd NODES "kinds" (tech.kind_unlocked gates them by node). Cost arrays are RES_COUNT
## (22) long. Fields as BUILDINGS_S3 (name, size, cost, cap = workers, build, tech, wood, power_use, cat, desc,
## deposit), plus:
##   owner      "dual" = a family or the government may build and own it (a family one draws inputs from the owner's
##              claims and works only to order); "public" = government only (the vehicle depot, which trains crews).
##   flag       true = the building carries a flag pole (10.3): public ones fly the brass standard, family ones the
##              owner's swallow-tail banner. Every arms workshop, the depot and the four material workshops with
##              the industry look (powder mill, steel mill, refinery, engine works); not the pits/beds/pumps.
##   arms_shop  true = an arms workshop (its arms output goes to the armoury or to a deal, never to Res stock).
##   dep_kind   Deposit id it must sit on (with deposit: true): saltpeter works -> SALTPETER, oil pump -> OIL.
##   craft      legacy single recipe (stage 3 shape, {ins, out, out_n, ticks}); only on material works, equal to
##              crafts[0]. Readers prefer crafts and fall back to craft.
##   crafts     FROZEN FORMAT (plan 7.1). Array of recipes, in menu order:
##              {"out": id, "arms": bool, "n": out_count, "in": [[res, n], ...], "ticks": t, "tech": "node or ''"}
##              arms true: out is an Arms id (sim/army/arms.gd, 0..ARMS_COUNT-1); false: out is a Res id.
##              in: Res inputs ([] on a deposit recipe: the works digs its deposit). tech: extra node the recipe
##              needs beyond the building's own ("" = none). Optional "arms_in": [[arms_id, n], ...] = armoury
##              inputs (only SP_ARTILLERY: 1 artillery gun), absent on every other recipe.
## Arms ids used below (sim/army/arms.gd Arms): SPEAR 0, SWORD 1, AXE 2, SHIELD 3, BOW 4, CROSSBOW 5, MUSKET 6,
## RIFLE 7, PISTOL 8, GRENADE 9, CANNON 10, MORTAR 11, ASSAULT_RIFLE 12, MACHINE_GUN 13, SNIPER_RIFLE 14,
## ROCKET_LAUNCHER 15, ARTILLERY_GUN 16, LANDMINE 17, ARROWS 18, SHOT 19, SHELLS 20, CARTRIDGES 21, ROCKETS 22,
## ARMORED_CAR 23, APC 24, LIGHT_TANK 25, HEAVY_TANK 26, SP_ARTILLERY 27, HULL_LIGHT 28, HULL_HEAVY 29, NAVAL_GUN 30,
## ENGINE_MARINE 31, AIRFRAME 32, AERO_ENGINE 33, BOMB_RACK 34 (navy-n14: prefab ship/plane parts; the recruit at
## the dock, harbour or airport assembles them, so ships and planes stay government-only).
## Cost order: [logs, stone, food, planks, wheat, flour, bread, wool, cloth, meat, cut_stone, coal, iron_ore, iron,
##  parts, saltpeter, steel, oil, fuel, gunpowder, explosive, engine]
const BUILDINGS_MODERN := {
	"smithy":          {"name": "Smithy", "size": Vector2i(2, 2), "cost": [20, 15, 0, 10, 0, 0, 0, 0, 0, 0, 0, 0, 0, 5, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0], "cap": 2, "build": 600,
		"tech": "armoury", "wood": false, "power_use": 0, "owner": "dual", "flag": true, "arms_shop": true,
		"crafts": [
			{"out": 0, "arms": true, "n": 1, "in": [[Res.IRON, 1], [Res.PLANKS, 1]], "ticks": 240, "tech": ""},
			{"out": 1, "arms": true, "n": 1, "in": [[Res.IRON, 2]], "ticks": 300, "tech": ""},
			{"out": 2, "arms": true, "n": 1, "in": [[Res.IRON, 1], [Res.PLANKS, 1]], "ticks": 240, "tech": ""},
			{"out": 3, "arms": true, "n": 1, "in": [[Res.PLANKS, 2], [Res.IRON, 1]], "ticks": 240, "tech": ""},
			{"out": 4, "arms": true, "n": 1, "in": [[Res.PLANKS, 2], [Res.WOOL, 1]], "ticks": 240, "tech": ""},
			{"out": 5, "arms": true, "n": 1, "in": [[Res.PLANKS, 2], [Res.IRON, 1], [Res.PARTS, 1]], "ticks": 360, "tech": "crossbows"},
			{"out": 18, "arms": true, "n": 20, "in": [[Res.PLANKS, 1], [Res.IRON, 1]], "ticks": 120, "tech": ""},
		],
		"cat": "Military", "desc": "Forges spears, swords, axes, shields, bows, crossbows and arrows."},
	"saltpeter_works": {"name": "Saltpeter works", "size": Vector2i(2, 2), "cost": [10, 10, 0, 10, 0, 0, 0, 0, 0, 0, 0, 0, 0, 4, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0], "cap": 2, "build": 450,
		"tech": "saltpeter", "wood": false, "power_use": 0, "owner": "dual", "flag": false, "arms_shop": false,
		"deposit": true, "dep_kind": Deposit.SALTPETER,
		"craft": {"ins": [], "out": "deposit", "out_n": 1, "ticks": 240},
		"crafts": [
			{"out": Res.SALTPETER, "arms": false, "n": 1, "in": [], "ticks": 240, "tech": ""},
		],
		"cat": "Industry", "desc": "Place on a saltpeter deposit. Workers dig saltpeter until it runs out."},
	"nitre_bed":       {"name": "Nitre bed", "size": Vector2i(2, 2), "cost": [15, 5, 0, 5, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0], "cap": 2, "build": 300,
		"tech": "saltpeter", "wood": true, "power_use": 0, "owner": "dual", "flag": false, "arms_shop": false,
		"craft": {"ins": [[Res.FOOD, 2], [Res.LOGS, 1]], "out": Res.SALTPETER, "out_n": 1, "ticks": 600},
		"crafts": [
			{"out": Res.SALTPETER, "arms": false, "n": 1, "in": [[Res.FOOD, 2], [Res.LOGS, 1]], "ticks": 600, "tech": ""},
		],
		"cat": "Industry", "desc": "Slowly rots food and wood into saltpeter. Works anywhere, no deposit needed."},
	"powder_mill":     {"name": "Powder mill", "size": Vector2i(2, 2), "cost": [0, 20, 0, 10, 0, 0, 0, 0, 0, 0, 10, 0, 0, 6, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0], "cap": 2, "build": 600,
		"tech": "gunpowder", "wood": false, "power_use": 0, "owner": "dual", "flag": true, "arms_shop": false,
		"craft": {"ins": [[Res.SALTPETER, 1], [Res.COAL, 1]], "out": Res.GUNPOWDER, "out_n": 2, "ticks": 300},
		"crafts": [
			{"out": Res.GUNPOWDER, "arms": false, "n": 2, "in": [[Res.SALTPETER, 1], [Res.COAL, 1]], "ticks": 300, "tech": ""},
			{"out": Res.EXPLOSIVE, "arms": false, "n": 2, "in": [[Res.GUNPOWDER, 2], [Res.FUEL, 1]], "ticks": 300, "tech": "explosives"},
		],
		"cat": "Industry", "desc": "Grinds saltpeter and coal into gunpowder; later mixes explosive."},
	"arsenal":         {"name": "Arsenal", "size": Vector2i(3, 3), "cost": [0, 0, 0, 20, 0, 0, 0, 0, 0, 0, 20, 0, 0, 15, 6, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0], "cap": 3, "build": 1200,
		"tech": "firearms", "wood": false, "power_use": 4, "owner": "dual", "flag": true, "arms_shop": true,
		"crafts": [
			{"out": 6, "arms": true, "n": 1, "in": [[Res.IRON, 2], [Res.PLANKS, 1], [Res.PARTS, 1]], "ticks": 450, "tech": ""},
			{"out": 8, "arms": true, "n": 1, "in": [[Res.IRON, 1], [Res.PARTS, 1]], "ticks": 300, "tech": ""},
			{"out": 7, "arms": true, "n": 1, "in": [[Res.IRON, 2], [Res.PARTS, 2], [Res.PLANKS, 1]], "ticks": 600, "tech": "rifling"},
			{"out": 9, "arms": true, "n": 4, "in": [[Res.IRON, 1], [Res.GUNPOWDER, 1]], "ticks": 150, "tech": ""},
			{"out": 10, "arms": true, "n": 1, "in": [[Res.IRON, 12], [Res.PLANKS, 4], [Res.PARTS, 2]], "ticks": 1800, "tech": "cannon"},
			{"out": 11, "arms": true, "n": 1, "in": [[Res.IRON, 6], [Res.PARTS, 2]], "ticks": 1200, "tech": "cannon"},
			{"out": 19, "arms": true, "n": 20, "in": [[Res.IRON, 1], [Res.GUNPOWDER, 1]], "ticks": 120, "tech": ""},
			{"out": 20, "arms": true, "n": 5, "in": [[Res.IRON, 2], [Res.GUNPOWDER, 2]], "ticks": 300, "tech": ""},
		],
		"cat": "Military", "desc": "Makes muskets, pistols, rifles, grenades, cannon, mortars, shot and shells."},
	"steel_mill":      {"name": "Steel mill", "size": Vector2i(3, 3), "cost": [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 30, 0, 0, 20, 8, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0], "cap": 3, "build": 1500,
		"tech": "steelmaking", "wood": false, "power_use": 10, "nuisance": true, "owner": "dual", "flag": true, "arms_shop": false,
		"craft": {"ins": [[Res.IRON, 2], [Res.COAL, 1]], "out": Res.STEEL, "out_n": 1, "ticks": 300},
		"crafts": [
			{"out": Res.STEEL, "arms": false, "n": 1, "in": [[Res.IRON, 2], [Res.COAL, 1]], "ticks": 300, "tech": ""},
		],
		"cat": "Industry", "desc": "Turns iron and coal into steel (powered)."},
	"oil_pump":        {"name": "Oil pump", "size": Vector2i(2, 2), "cost": [0, 0, 0, 5, 0, 0, 0, 0, 0, 0, 0, 0, 0, 10, 4, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0], "cap": 1, "build": 600,
		"tech": "oil", "wood": false, "power_use": 4, "owner": "dual", "flag": false, "arms_shop": false,
		"deposit": true, "dep_kind": Deposit.OIL,
		"craft": {"ins": [], "out": "deposit", "out_n": 1, "ticks": 240},
		"crafts": [
			{"out": Res.OIL, "arms": false, "n": 1, "in": [], "ticks": 240, "tech": ""},
		],
		"cat": "Industry", "desc": "Place on an oil deposit. Pumps oil until it runs out (powered)."},
	"refinery":        {"name": "Refinery", "size": Vector2i(3, 3), "cost": [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 20, 0, 0, 20, 10, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0], "cap": 2, "build": 1200,
		"tech": "oil", "wood": false, "power_use": 8, "owner": "dual", "flag": true, "arms_shop": false,
		"craft": {"ins": [[Res.OIL, 2]], "out": Res.FUEL, "out_n": 2, "ticks": 300},
		"crafts": [
			{"out": Res.FUEL, "arms": false, "n": 2, "in": [[Res.OIL, 2]], "ticks": 300, "tech": ""},
			{"out": Res.FUEL, "arms": false, "n": 1, "in": [[Res.COAL, 3]], "ticks": 600, "tech": ""},
		],
		"cat": "Industry", "desc": "Refines oil into fuel; burns coal into fuel when there is no oil (powered)."},
	"engine_works":    {"name": "Engine works", "size": Vector2i(3, 3), "cost": [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 20, 0, 0, 20, 12, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0], "cap": 3, "build": 1500,
		"tech": "combustion", "wood": false, "power_use": 10, "owner": "dual", "flag": true, "arms_shop": false,
		"craft": {"ins": [[Res.STEEL, 4], [Res.PARTS, 3]], "out": Res.ENGINE, "out_n": 1, "ticks": 1800},
		"crafts": [
			{"out": Res.ENGINE, "arms": false, "n": 1, "in": [[Res.STEEL, 4], [Res.PARTS, 3]], "ticks": 1800, "tech": ""},
		],
		"cat": "Industry", "desc": "Builds engines from steel and parts (powered)."},
	"arms_factory":    {"name": "Arms factory", "size": Vector2i(4, 3), "cost": [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 30, 0, 0, 0, 12, 0, 30, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0], "cap": 4, "build": 1800,
		"tech": "automatic_weapons", "wood": false, "power_use": 12, "owner": "dual", "flag": true, "arms_shop": true,
		"crafts": [
			{"out": 12, "arms": true, "n": 1, "in": [[Res.STEEL, 2], [Res.PARTS, 2]], "ticks": 450, "tech": ""},
			{"out": 13, "arms": true, "n": 1, "in": [[Res.STEEL, 4], [Res.PARTS, 3]], "ticks": 900, "tech": ""},
			{"out": 14, "arms": true, "n": 1, "in": [[Res.STEEL, 2], [Res.PARTS, 3]], "ticks": 900, "tech": ""},
			{"out": 15, "arms": true, "n": 1, "in": [[Res.STEEL, 2], [Res.PARTS, 2], [Res.EXPLOSIVE, 1]], "ticks": 900, "tech": "explosives"},
			{"out": 16, "arms": true, "n": 1, "in": [[Res.STEEL, 15], [Res.PARTS, 6]], "ticks": 2700, "tech": "explosives"},
			{"out": 17, "arms": true, "n": 2, "in": [[Res.STEEL, 1], [Res.EXPLOSIVE, 1]], "ticks": 300, "tech": ""},
			{"out": 21, "arms": true, "n": 40, "in": [[Res.STEEL, 1], [Res.GUNPOWDER, 1]], "ticks": 150, "tech": ""},
			{"out": 22, "arms": true, "n": 2, "in": [[Res.STEEL, 1], [Res.EXPLOSIVE, 1]], "ticks": 300, "tech": ""},
			{"out": 20, "arms": true, "n": 8, "in": [[Res.STEEL, 2], [Res.EXPLOSIVE, 2]], "ticks": 300, "tech": ""},
			# navy-n14, appended: the destroyer's gun and the bomber's bomb rack.
			{"out": 30, "arms": true, "n": 1, "in": [[Res.STEEL, 15], [Res.PARTS, 6]], "ticks": 2700, "tech": "shipbuilding_heavy"},
			{"out": 34, "arms": true, "n": 1, "in": [[Res.STEEL, 4], [Res.PARTS, 2], [Res.EXPLOSIVE, 2]], "ticks": 900, "tech": "radar_aa"},
		],
		"cat": "Military", "desc": "Mass-produces automatic weapons, launchers, artillery guns, mines, ammunition, naval guns and bomb racks (powered)."},
	"vehicle_factory": {"name": "Vehicle factory", "size": Vector2i(4, 4), "cost": [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 40, 0, 0, 0, 20, 0, 50, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0], "cap": 4, "build": 2400,
		"tech": "motor_vehicles", "wood": false, "power_use": 20, "owner": "dual", "flag": true, "arms_shop": true,
		"crafts": [
			{"out": 23, "arms": true, "n": 1, "in": [[Res.STEEL, 12], [Res.ENGINE, 1], [Res.PARTS, 4]], "ticks": 3600, "tech": ""},
			{"out": 24, "arms": true, "n": 1, "in": [[Res.STEEL, 16], [Res.ENGINE, 1], [Res.PARTS, 4]], "ticks": 4500, "tech": ""},
			{"out": 25, "arms": true, "n": 1, "in": [[Res.STEEL, 24], [Res.ENGINE, 1], [Res.PARTS, 8]], "ticks": 5400, "tech": "armour"},
			{"out": 26, "arms": true, "n": 1, "in": [[Res.STEEL, 45], [Res.ENGINE, 2], [Res.PARTS, 12]], "ticks": 9000, "tech": "heavy_armour"},
			{"out": 27, "arms": true, "n": 1, "in": [[Res.STEEL, 20], [Res.ENGINE, 1], [Res.PARTS, 6]], "arms_in": [[16, 1]], "ticks": 7200, "tech": "armour"},
			# navy-n14, appended: prefab hull sections and engines (patrol boat kit = an armored car, fighter kit = a
			# light tank, destroyer kit well above a heavy tank).
			{"out": 28, "arms": true, "n": 1, "in": [[Res.STEEL, 10], [Res.PARTS, 2]], "ticks": 2400, "tech": "naval_yards"},
			{"out": 29, "arms": true, "n": 1, "in": [[Res.STEEL, 60], [Res.ENGINE, 1], [Res.PARTS, 12]], "ticks": 9000, "tech": "shipbuilding_heavy"},
			{"out": 31, "arms": true, "n": 1, "in": [[Res.STEEL, 2], [Res.ENGINE, 1], [Res.PARTS, 2]], "ticks": 1200, "tech": "naval_yards"},
			{"out": 32, "arms": true, "n": 1, "in": [[Res.STEEL, 18], [Res.PARTS, 4]], "ticks": 3000, "tech": "aviation"},
			{"out": 33, "arms": true, "n": 1, "in": [[Res.STEEL, 6], [Res.ENGINE, 1], [Res.PARTS, 4]], "ticks": 2400, "tech": "aviation"},
		],
		"cat": "Military", "desc": "Builds armored cars, APCs, tanks, self-propelled guns, and hull sections, marine engines, airframes and aero engines (powered)."},
	"vehicle_depot":   {"name": "Vehicle depot", "size": Vector2i(3, 4), "cost": [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 20, 0, 0, 0, 8, 0, 20, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0], "cap": 2, "build": 1200,
		"tech": "motor_vehicles", "wood": false, "power_use": 6, "owner": "public", "flag": true, "arms_shop": false,
		"crafts": [],
		"cat": "Military", "desc": "Trains vehicle crews, refuels vehicles from public fuel and repairs them. Government only."},
}
const BUILD_ORDER_MODERN := ["smithy", "saltpeter_works", "nitre_bed", "powder_mill", "arsenal", "steel_mill", "oil_pump",
	"refinery", "engine_works", "arms_factory", "vehicle_factory", "vehicle_depot"]

## v0.2.4 LV-A (building-levels 2.5): the five new recipe kinds that make the level materials (steel_mill, v0.2.1,
## makes steel). The five TOWN_PLANTS are live (bdef, has_kind, the build menu) but kept out of every BUILD_ORDER, so
## nothing builds one by itself. Cost arrays are RES_COUNT_LV long. sim/levels.gd reads the rows (Levels.def_at). Rows
## use the stage 3 `craft` format. "nuisance" =
## industry the land value marks down next door (citizens land.gd); "svc" (well 12, school and clinic 16, town hall 24) = the radius a service covers.
const BUILDINGS_LEVELS := {
	"kiln":              {"name": "Kiln", "size": Vector2i(2, 2), "cost": [10, 30, 0, 0, 0, 0, 0, 0, 0, 0, 10, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0], "cap": 2, "build": 450,
		"tech": "brickmaking", "wood": false, "nuisance": true, "fireproof": true,
		"craft": {"ins": [[Res.STONE, 2], [Res.COAL, 1]], "out": Res.BRICKS, "out_n": 2, "ticks": 120},
		"cat": "Industry", "desc": "Fires stone with coal into bricks (2 stone + 1 coal = 2 bricks)."},
	"cement_works":      {"name": "Cement works", "size": Vector2i(2, 2), "cost": [0, 0, 0, 20, 0, 0, 0, 0, 0, 0, 0, 0, 0, 5, 0, 0, 0, 0, 0, 0, 0, 0, 20, 0, 0, 0, 0], "cap": 2, "build": 600,
		"tech": "cement", "wood": false, "power_use": 6, "nuisance": true,
		"craft": {"ins": [[Res.STONE, 3], [Res.COAL, 1]], "out": Res.CONCRETE, "out_n": 2, "ticks": 150},
		"cat": "Industry", "desc": "Burns stone with coal into concrete (3 stone + 1 coal = 2 concrete). Needs power. Building it takes bricks (a kiln makes them)."},
	"glassworks":        {"name": "Glassworks", "size": Vector2i(2, 2), "cost": [0, 0, 0, 20, 0, 0, 0, 0, 0, 0, 0, 0, 0, 5, 0, 0, 0, 0, 0, 0, 0, 0, 20, 0, 0, 0, 0], "cap": 2, "build": 600,
		"tech": "glassmaking", "wood": false, "power_use": 6,
		"craft": {"ins": [[Res.STONE, 2], [Res.COAL, 1]], "out": Res.GLASS, "out_n": 1, "ticks": 150},
		"cat": "Industry", "desc": "Melts sand from stone into glass (2 stone + 1 coal = 1 glass). Needs power. Building it takes bricks (a kiln makes them)."},
	"electronics_plant": {"name": "Electronics plant", "size": Vector2i(2, 2), "cost": [0, 0, 0, 10, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 5, 0, 0, 0, 0, 0, 0, 10, 5, 0, 0], "cap": 2, "build": 600,
		"tech": "electronics", "wood": false, "power_use": 20, "wears": true,
		"craft": {"ins": [[Res.PARTS, 1], [Res.GLASS, 1]], "out": Res.ELECTRONICS, "out_n": 1, "ticks": 300},
		"cat": "Industry", "desc": "Makes electronics from parts and glass. Needs power. Building it takes concrete (a cement works makes it) and glass (a glassworks does)."},
	"alloy_foundry":     {"name": "Alloy foundry", "size": Vector2i(2, 2), "cost": [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 5, 0, 0, 0, 0, 0, 0, 10, 0, 5, 0], "cap": 2, "build": 600,
		"tech": "space_alloys", "wood": false, "power_use": 40, "wears": true, "nuisance": true,
		"craft": {"ins": [[Res.STEEL, 2], [Res.PARTS, 1]], "out": Res.ALLOY, "out_n": 1, "ticks": 360},
		"cat": "Industry", "desc": "Forges space alloy from steel and parts. Needs a lot of power. Building it takes concrete (a cement works makes it) and electronics (an electronics plant does)."},
}

## BUILDINGS_LEVELS kinds the town itself may place, once their own research is done (Tech.kind_unlocked).
const TOWN_PLANTS := ["kiln", "cement_works", "glassworks", "electronics_plant", "alloy_foundry"]
## Of these (v0.3.1) each makes one of the three goods that levels 3-5 are built from. They are a company's business
## first; Colony.works_refused says when the town may.
const TOWN_MAKERS := ["glassworks", "cement_works", "kiln"]
## And these (space-plants) only the town builds and runs, like the steel mill, once it has its charter. Companies may not
## found one (Colony.econ_may_found) and computer towns never do.
const SPACE_PLANTS := ["electronics_plant", "alloy_foundry"]

static func is_town_plant(kind: String) -> bool:
	return TOWN_PLANTS.has(kind)

## Build menu entries of the town plants, same shape as catalog_s3().
static func catalog_town_plants() -> Array:
	var out: Array = []
	for kind in TOWN_PLANTS:
		var d: Dictionary = BUILDINGS_LEVELS[kind]
		var cost := {}
		for r in RES_COUNT:
			if int(d.cost[r]) > 0:
				cost[RES_IDS[r]] = int(d.cost[r])
		out.append({"id": kind, "name": d.name, "category": d.cat, "cost": cost, "size": d.size, "desc": d.desc, "tech": d.tech})
	return out

static func is_level_kind(kind: String) -> bool:
	return BUILDINGS_LEVELS.has(kind)

## The row of any kind, live or a not-yet-live BUILDINGS_LEVELS kind ({} = unknown). For sim/levels*.gd.
static func row_lv(kind: String) -> Dictionary:
	if BUILDINGS_LEVELS.has(kind):
		return BUILDINGS_LEVELS[kind]
	return bdef(kind) if has_kind(kind) else {}

## v0.2.4 LV-A flags read by the land value (building-levels 2.5, 4.1): industry next door / a service in range.
static func is_nuisance(kind: String) -> bool:
	return bool(row_lv(kind).get("nuisance", false))

static func is_svc(kind: String) -> bool:
	return svc_radius(kind) > 0

## Tiles a service kind covers (0 = not a service).
static func svc_radius(kind: String) -> int:
	return int(row_lv(kind).get("svc", 0))

static func is_modern_kind(kind: String) -> bool:
	return BUILDINGS_MODERN.has(kind)

## The recipe list of any building row: "crafts" when present, else its legacy "craft" as one frozen-format row
## (out "deposit"/"research"/"fuel" kept as is), else []. Allocates; for menus and tests, not per tick.
static func crafts_of(kind: String) -> Array:
	if not has_kind(kind):
		return []
	var d: Dictionary = bdef(kind)
	if d.has("crafts"):
		return d.crafts
	if d.has("craft"):
		var c: Dictionary = d.craft
		return [{"out": c.out, "arms": false, "n": int(c.get("out_n", 1)), "in": c.get("ins", []), "ticks": int(c.ticks), "tech": ""}]
	return []

## v0.2.1 catalog entries (BUILD_ORDER_MODERN), catalog_s3() shape plus owner / flag. Locked kinds are listed too.
static func catalog_modern() -> Array:
	var out: Array = []
	for kind in BUILD_ORDER_MODERN:
		var d: Dictionary = BUILDINGS_MODERN[kind]
		var cost := {}
		for r in RES_COUNT:
			if int(d.cost[r]) > 0:
				cost[RES_IDS[r]] = int(d.cost[r])
		out.append({"id": kind, "name": d.name, "category": d.cat, "cost": cost, "size": d.size, "desc": d.desc,
			"tech": d.tech, "owner": d.owner, "flag": d.flag})
	return out

# --- v0.2.1 J3a: civic job buildings (school, university, clinic) ----------------------------------------------------
## Kept apart from every other table: listed only while the jobs system is on (citizens.jobs_on; the UI filters with
## catalog_jobs() + colony.tech.kind_unlocked). A new table changes no existing row, so jobs-off hashes and fixtures
## stay byte-identical. Public only in v1 (plan section 7). Art: game/art/recipes/civic_jobs.gd.
# --- v0.2.2 bridges (lane v022-bridges; sim/bridges.gd) -----------------------------------------------------
## Three kinds, upgraded in place wood -> stone -> steel. One building spans the water tiles strictly between two
## banks in a straight row or column ("w" x "h" = the span). The row's "cost" and "build" are PER DECK TILE (a
## bridge's own cost / build time = per tile x span, stored on the building: Colony.cost_of / build_of), "hp" per
## tile too (Relations.building_hp_of). "level": 1 footbridge (people, the hero, foot soldiers, hand carts), 2 stone
## (+ wagons, guns and anything else on wheels), 3 steel (+ motor vehicles). "span" = most deck tiles. "tech" =
## the tech node that allows it ("" = always; Tech.kind_unlocked). Placed with the bridge tool (Commands
## .bridge), never with "place" (buildable false). BALANCE 12-13: first numbers, untuned.
const BUILDINGS_BRIDGE := {
	"bridge_wood":  {"name": "Wooden footbridge", "size": Vector2i(1, 1), "level": 1, "span": 10, "hp": 40,
		"cost": [3, 0, 0, 2, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0], "cap": 0, "build": 90,
		"tech": "", "buildable": false, "wood": false, "cat": "Transport",
		"desc": "Planks on posts. People, your hero, foot soldiers and hand carts cross; wagons and vehicles can't."},
	"bridge_stone": {"name": "Stone bridge", "size": Vector2i(1, 1), "level": 2, "span": 18, "hp": 150,
		"cost": [0, 4, 0, 0, 0, 0, 0, 0, 0, 0, 2, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0], "cap": 0, "build": 180,
		"tech": "roads", "buildable": false, "wood": false, "cat": "Transport",
		"desc": "Arched stone. Carries carts, wagons and guns as well as people."},
	"bridge_steel": {"name": "Steel road bridge", "size": Vector2i(1, 1), "level": 3, "span": 30, "hp": 300,
		"cost": [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 2, 0, 0, 0, 0, 0, 2, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0], "cap": 0, "build": 240,
		"tech": "steelmaking", "buildable": false, "wood": false, "cat": "Transport",
		"desc": "A steel truss road deck. Everything crosses, trucks and armour too."},
}
const BRIDGE_KINDS := ["bridge_wood", "bridge_stone", "bridge_steel"]

## v0.2.3 outposts: the outpost row (its own table, so Tech._kind_unlocked_v021 reads its "tech" before any node's kinds).
## Owen 12-16 (lane owen-recs): the lock is Logistics (cost 50, a req of Boatbuilding), not Boatbuilding: outposts
## come mid-game, before boats (docks stay on Boatbuilding); porters carrying goods home is Logistics' own idea. Placement rules live in sim/outposts.gd; "cap" = porter
## slots. Not wooden for fire (a far camp never burns: hazards would remove it past the removal guard).
const BUILDINGS_OUTPOST := {
	"outpost": {"name": "Outpost", "size": Vector2i(2, 2), "cost": [40, 20, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
		"cap": 4, "build": 600, "tech": "logistics", "wood": false, "cat": "Transport",
		"desc": "A camp that claims the land round it. Gatherers and ports there fill its store; porters carry it home."},
}

## SPACE pad: the launch pad (its own table, so no company, planner, family or computer civilization ever finds it in
## the lists they build from). Public, player-built, no level steps. The rocket's own rules are in sim/space/pad.gd.
const BUILDINGS_SPACE := {
	"launch_pad": {"name": "Launch pad", "size": Vector2i(5, 5), "cost": [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 60, 0, 0, 0, 0, 0, 0, 120, 0, 30, 0],
		"cap": 6, "build": 3600, "tech": "rocketry", "wood": false, "power_use": 40, "owner": "public", "flag": true, "arms_shop": false,
		"crafts": [], "cat": "Transport",
		"desc": "A crew builds one rocket at a time here, then fuels it. Needs power, workers and a lot of goods."},
}

static func is_bridge(kind: String) -> bool:
	return BUILDINGS_BRIDGE.has(kind)

## A building's construction cost / build time: a bridge carries its own (per tile x span, sim/bridges.gd), every
## other building reads its def row.
static func cost_of(b: Dictionary) -> Array:
	var c = b.get("cost")
	return c if c != null else bdef(String(b.kind)).cost

static func build_of(b: Dictionary) -> int:
	var t = b.get("bt")
	return int(t) if t != null else int(bdef(String(b.kind)).build)

const BUILDINGS_JOBS := {
	"school":     {"name": "School", "size": Vector2i(2, 2), "cost": [20, 10, 0, 20, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0], "cap": 2, "build": 900,
		"tech": "writing", "wood": true, "svc": 16, "power_use": 0, "owner": "public", "flag": true, "arms_shop": false,
		"crafts": [],
		"cat": "Civic", "desc": "Teachers (Learning 40+, schooled) teach 8 children or 4 adults each. Graduates earn a school certificate."},
	"university": {"name": "University", "size": Vector2i(3, 3), "cost": [0, 30, 0, 30, 0, 0, 0, 0, 0, 0, 20, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0], "cap": 3, "build": 1800,
		"tech": "higher_learning", "wood": false, "power_use": 0, "owner": "public", "flag": true, "arms_shop": false,
		"crafts": [],
		"cat": "Civic", "desc": "Lecturers (Learning 60+, a degree) teach 4 students each: Medicine, Science or Engineering degrees."},
	"clinic":     {"name": "Clinic", "size": Vector2i(2, 2), "cost": [10, 10, 0, 20, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0], "cap": 2, "build": 900,
		"tech": "medicine", "wood": true, "svc": 16, "power_use": 0, "owner": "public", "flag": true, "arms_shop": false,
		"crafts": [],
		"cat": "Civic", "desc": "Nurses (Healing 25+, schooled) heal the hurt faster and save some from dying. A doctor doubles it."},
}
const BUILD_ORDER_JOBS := ["school", "university", "clinic"]

static func is_jobs_kind(kind: String) -> bool:
	return BUILDINGS_JOBS.has(kind)

## J3a catalog entries (BUILD_ORDER_JOBS), catalog_modern() shape. List them only while the jobs system is on.
static func catalog_jobs() -> Array:
	var out: Array = []
	for kind in BUILD_ORDER_JOBS:
		var d: Dictionary = BUILDINGS_JOBS[kind]
		var cost := {}
		for r in RES_COUNT:
			if int(d.cost[r]) > 0:
				cost[RES_IDS[r]] = int(d.cost[r])
		out.append({"id": kind, "name": d.name, "category": d.cat, "cost": cost, "size": d.size, "desc": d.desc,
			"tech": d.tech, "owner": d.owner, "flag": d.flag})
	return out
