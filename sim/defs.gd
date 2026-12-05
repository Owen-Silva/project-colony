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
enum Res { LOGS, STONE, FOOD, PLANKS, WHEAT, FLOUR, BREAD, WOOL, CLOTH, MEAT, CUT_STONE }
const RES_COUNT := 11
const RES_NAMES := ["logs", "stone", "food", "planks", "wheat", "flour", "bread", "wool", "cloth", "meat", "cut stone"]
## Machine ids (no spaces): the hero pack's keys, the catalog's cost keys, command/cheat "res" args.
## Defs.res_index() also accepts the display name or the index.
const RES_IDS := ["logs", "stone", "food", "planks", "wheat", "flour", "bread", "wool", "cloth", "meat", "cut_stone"]
## Meals one unit feeds (0 = not food). Colonists eat plain food first, so the better food
## (bread, meat: more meals per unit, i.e. per storage slot) keeps.
const MEAL_VALUE := [0, 0, 1, 0, 0, 0, 3, 0, 0, 2, 0]
const FOOD_EAT_ORDER := [Res.FOOD, Res.MEAT, Res.BREAD]

## What gathering a tile gives and what it turns into. terrain -> [res, amount, becomes, work ticks]
const GATHER := {
	Terrain.FOREST: [Res.LOGS, 3, Terrain.STUMP, 120],  # BALANCE 12-05: worker 4 s per tree (was 2 s): first planks at 8-12 min, not 2
	Terrain.ROCK: [Res.STONE, 2, Terrain.GRAVEL, 150],  # BALANCE 12-05: worker 5 s (was 2.5 s): stone no longer floods the crate
	Terrain.BOULDER: [Res.STONE, 3, Terrain.GRASS, 150],  # BALANCE 12-05: worker 5 s (was 2.5 s), as rock
	Terrain.BUSH: [Res.FOOD, 2, Terrain.BUSH_PICKED, 90],  # BALANCE 12-05: 2 berries per 3 s (was 3 per 1.5 s): one forager worker no longer feeds a town; growth needs food
}
const BUSH_REGROW_TICKS := 30 * 150     # 2.5 min
const STUMP_REGROW_TICKS := 30 * 600    # 10 min: woodcutters slowly get their trees back

# --- Colony -----------------------------------------------------------------
enum Difficulty { PEACEFUL, CHILL, HARD }
const DIFFICULTY_NAMES := ["Peaceful", "Chill", "Hard"]
## No-food penalty per missed meal (productivity %) and the floor, by difficulty.
const HUNGER_STEP := [8, 15, 25]
const HUNGER_FLOOR := [60, 40, 20]
const EAT_INTERVAL := 30 * 120          # each colonist eats 1 food every 2 min of game time
const START_COLONISTS := 5
const START_STOCK := [45, 10, 30, 0, 0, 0, 0, 0, 0, 0, 0]   # in the supply crate (Res order). BALANCE 12-05: 45 logs (was 40) = a first shelter
const COLONY_RADIUS := 64               # tiles from the landing crate where you may build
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
## Farms grow wheat instead of food while the colony has a staffed mill AND a staffed bakery
## and holds less than this much wheat (so a half-built chain never starves anyone).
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
const BUILDINGS := {
	"crate":       {"name": "Supply crate", "size": Vector2i(1, 1), "cost": [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0], "cap": 0, "build": 0, "store": 250, "buildable": false,
		"cat": "Storage", "desc": "Your landing supplies. Holds 250 goods; can't be moved or removed."},
	"shelter":     {"name": "Shelter", "size": Vector2i(2, 2), "cost": [45, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0], "cap": 0, "build": 600, "beds": 4,
		"cat": "Housing", "desc": "Sleeps 4 colonists through cold nights and storms."},
	"house":       {"name": "House", "size": Vector2i(2, 2), "cost": [45, 0, 0, 30, 0, 0, 0, 0, 0, 0, 0], "cap": 0, "build": 900, "beds": 6,
		"cat": "Housing", "desc": "Homes 6 colonists. Free beds plus spare food bring new settlers."},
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
		"cat": "Food", "desc": "Workers till, plant and harvest 12 fields. Grows wheat once a mill and a bakery are staffed."},
	"ranch":       {"name": "Ranch", "size": Vector2i(3, 3), "cost": [60, 0, 0, 20, 0, 0, 0, 0, 0, 0, 0], "cap": 2, "build": 750, "radius": 40, "pen": 12,
		"cat": "Food", "desc": "A sheep pen. Workers bring in wild grazers, shear wool and butcher spare sheep for meat. Sheep breed slowly."},
	"sawmill":     {"name": "Sawmill", "size": Vector2i(2, 2), "cost": [90, 30, 0, 0, 0, 0, 0, 0, 0, 0, 0], "cap": 2, "build": 900,
		"recipe": {"in": Res.LOGS, "in_n": 1, "out": Res.PLANKS, "out_n": SAWMILL_PLANKS_PER_LOG, "ticks": SAWMILL_TICKS},
		"cat": "Industry", "desc": "Saws logs into planks (1 log = 2 planks)."},
	"mill":        {"name": "Mill", "size": Vector2i(2, 2), "cost": [45, 20, 0, 30, 0, 0, 0, 0, 0, 0, 0], "cap": 2, "build": 900,
		"recipe": {"in": Res.WHEAT, "in_n": 1, "out": Res.FLOUR, "out_n": 1, "ticks": MILL_TICKS},
		"cat": "Food", "desc": "Grinds wheat into flour."},
	"bakery":      {"name": "Bakery", "size": Vector2i(2, 2), "cost": [0, 20, 0, 40, 0, 0, 0, 0, 0, 0, 15], "cap": 2, "build": 900,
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
const GROWTH_SECONDS := [480, 600, 720]           # BALANCE 12-05: [P, C, H] (was 60/90/150 s): first settler at ~15-25 min, food-rich maps no sooner than ~13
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
const START_DAY_TIME := 30 * 20         # new games land 20 s after sunrise
const DUSK_CALL := 30 * 15              # colonists head for shelter this long before nightfall

# --- Storms -------------------------------------------------------------------------
const STORM_FIRST := DAY_TICKS + DAY_TICKS / 4   # the first storm never comes before 12.5 min
const STORM_GAP := [30 * 600, 30 * 1500]  # 10..25 min from the end of one storm to the next
const STORM_LEN := [30 * 45, 30 * 90]     # a storm lasts 45..90 s
const STORM_WARN := 30 * 30               # HUD warning this long before it hits
const STORM_CALL := 30 * 10               # colonists head for shelter this long before it hits
const STORM_SPEED_PCT := 70               # everyone moves at 70% in a storm
const STORM_DMG := [0, 0, 2]              # hp/s to anyone outside a shelter, by difficulty (Hard only)

# --- Cold, shelter, warmth ---------------------------------------------------------
const SHELTER_CAP := 4                  # colonists per finished shelter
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
const GRAZER_FOOD := 8                  # food a hunted grazer gives (straight into the stockpile)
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
const HERO_RESPAWN_GUARD := 30 * 6      # after a respawn: no damage and no stalker targets the hero for 6 s
const HERO_TRAP_TILES := 48             # a pocket smaller than this, closed off by buildings, traps the hero
const HERO_UNSTICK_TICKS := 45          # pushing in such a pocket this long: moved to the nearest free tile outside
const LANDING_MIN_AREA := 500           # a landing needs this many reachable tiles ...
const LANDING_FLOOD_MAX := 3000         # ... including a forest tile, within this many
const NIGHT_WARN := 30 * 60             # "night in a minute" warning when colonists lack shelter or a campfire

# --- Exploration (map view) ---------------------------------------------------------
const REVEAL_CHUNKS := 2                # chunks around the hero marked explored (5x5)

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
