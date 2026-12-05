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
enum Terrain { GRASS, FOREST, ROCK, SAND, WATER, MOUNTAIN, ICE }
const TERRAIN_COUNT := 7
const TERRAIN_NAMES := ["grass", "forest", "rock", "sand", "water", "mountain", "ice"]
const PASSABLE := [true, true, true, true, false, false, false]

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
