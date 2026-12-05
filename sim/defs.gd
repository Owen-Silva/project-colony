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
