extends RefCounted
## Shared constants for the simulation. Pure data, no nodes.

# --- World size -------------------------------------------------------------
## THE size knob. One lap east-west = WORLD_WIDTH_CHUNKS * CHUNK_SIZE tiles.
## 640 chunks * 32 = 20480 tiles; at HERO_SPEED (7.5 tiles/s) a lap takes ~45.5 min.
const WORLD_WIDTH_CHUNKS := 640
const WORLD_HEIGHT_CHUNKS := WORLD_WIDTH_CHUNKS / 2   # pole to pole = half the circumference
const CHUNK_SIZE := 32                                # tiles per chunk side
const TILE_PX := 16                                   # pixels per tile (art scale)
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
enum Res { LOGS, STONE, FOOD, PLANKS }
const RES_COUNT := 4
const RES_NAMES := ["logs", "stone", "food", "planks"]

## What gathering a tile gives and what it turns into. terrain -> [res, amount, becomes, work ticks]
const GATHER := {
	Terrain.FOREST: [Res.LOGS, 3, Terrain.STUMP, 60],
	Terrain.ROCK: [Res.STONE, 2, Terrain.GRAVEL, 75],
	Terrain.BOULDER: [Res.STONE, 3, Terrain.GRASS, 75],
	Terrain.BUSH: [Res.FOOD, 3, Terrain.BUSH_PICKED, 45],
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
const START_STOCK := [40, 10, 30, 0]    # logs, stone, food, planks in the supply crate
const COLONY_RADIUS := 64               # tiles from the landing crate where you may build
const CARRY_MAX := 5
const COLONIST_SPEED := 24              # SUB/tick = 2.8 tiles/s
const COLONIST_SPEED_DIAG := 17
const HERO_REACH := 1                   # tiles (Chebyshev) the hero can gather at
const HERO_WORK_TICKS := 36             # hero gathers faster than a worker (1.2 s per tree)

## Building kinds. size = footprint (tiles), cost = [logs, stone, food, planks], cap = max workers,
## build = work ticks (one builder), store = storage capacity it adds, radius = work area (tiles).
const BUILDINGS := {
	"crate":      {"name": "Supply crate", "size": Vector2i(1, 1), "cost": [0, 0, 0, 0], "cap": 0, "build": 0, "store": 150, "buildable": false},
	"shelter":    {"name": "Shelter", "size": Vector2i(2, 2), "cost": [12, 0, 0, 0], "cap": 0, "build": 240},
	"storage":    {"name": "Storage", "size": Vector2i(2, 2), "cost": [15, 0, 0, 0], "cap": 0, "build": 240, "store": 300},
	"campfire":   {"name": "Campfire", "size": Vector2i(1, 1), "cost": [4, 4, 0, 0], "cap": 0, "build": 120},
	"woodcutter": {"name": "Woodcutter", "size": Vector2i(2, 2), "cost": [10, 0, 0, 0], "cap": 2, "build": 240, "radius": 10, "gather": [Terrain.FOREST]},
	"quarry":     {"name": "Quarry", "size": Vector2i(2, 2), "cost": [12, 0, 0, 0], "cap": 2, "build": 300, "radius": 12, "gather": [Terrain.ROCK, Terrain.BOULDER]},
	"forager":    {"name": "Forager", "size": Vector2i(2, 2), "cost": [8, 0, 0, 0], "cap": 2, "build": 200, "radius": 12, "gather": [Terrain.BUSH]},
	"farm":       {"name": "Farm", "size": Vector2i(2, 2), "cost": [10, 0, 0, 0], "cap": 2, "build": 240, "radius": 3},
	"sawmill":    {"name": "Sawmill", "size": Vector2i(2, 2), "cost": [15, 8, 0, 0], "cap": 2, "build": 360},
}
const BUILD_ORDER := ["shelter", "storage", "campfire", "woodcutter", "quarry", "forager", "farm", "sawmill"]
const OUTPUT_CAP := 12                  # goods a building holds before its workers stop
const SAWMILL_INPUT_CAP := 8
const SAWMILL_TICKS := 90               # one log -> two planks per 3 s per worker
const SAWMILL_PLANKS_PER_LOG := 2
const FARM_PLANT_TICKS := 30
const FARM_HARVEST_TICKS := 30
const CROP_GROW_TICKS := 30 * 180       # 3 min from planting to ripe
const CROP_YIELD := 3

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
const COLD_GRACE := 20                  # seconds out in the night cold before it starts to hurt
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
const GRAZER_HOME_MIN := 4              # spawning keeps at least this many near the colony
const GRAZER_HERO_MIN := 3              # ... and near the hero when he is away from it
const GRAZER_MAX := 16
const STALKER_HP := 40
const STALKER_SPEED := 30               # 3.5 tiles/s (hero 7.5)
const STALKER_PER_ZONE := [0, 2, 4]     # night creatures around the hero / the colony, by difficulty
const STALKER_DMG := [0, 8, 15]         # per bite, by difficulty
const STALKER_BITE_TICKS := 45
const STALKER_BITE_REACH := 288         # SUB
const STALKER_AGGRO := 18               # tiles: hunts the nearest hero/colonist this close
const SAFE_RADIUS := 16                 # tiles round the crate where night creatures never spawn
const STALKER_FIRST_SPAWN := 30 * 10    # first night creature 10 s after nightfall
const DAWN_LEAVE_TICKS := 30 * 6        # at dawn they run off and are gone within 6 s
const CREATURE_SPAWN_EVERY := 90        # spawn check every 3 s
const CREATURE_ZONE := 48               # tiles: spawn area around the hero / the colony
const CREATURE_DESPAWN := 72            # tiles from both hero and colony: removed (local sim only)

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
