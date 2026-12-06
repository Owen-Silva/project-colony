extends RefCounted
## Civilizations: every tunable constant (lane civs, 2026-12-05). Kept here, not in sim/defs.gd.
## DESIGN rows "Everything exists from day 1" + "Civilizations": civs are placed from the seed when the
## world is created and grow all game as a pure function of (seed, civ id, sim tick). Until stage 6
## everyone keeps to themselves (no attacks, no trade, no diplomacy): nothing here acts on the player.
## Shared by the sim (sim/civs/*) and the view (game/civ_layer.gd, game/art/civ_art.gd).

# --- Placement (sim/civs/civ_gen.gd) ----------------------------------------------------------
const COUNT_MIN := 6                 # civilizations on the home planet (inclusive range, from the seed)
const COUNT_MAX := 10
const LANDING_CLEAR := 250           # tiles: no settlement site (or its territory) within this of the landing
const OLD_SAVE_EXPLORED_R := 150     # old saves: tiles round the colony and the hero that count as explored
## Distance bands from the landing (Chebyshev tiles, wrapped), by placement order: the first civs are
## near enough to find on foot, the rest spread over the planet. [first civ index, min, max].
const BANDS := [[0, 0, 800], [2, 800, 2600], [5, 2600, 9000]]
const LAT_MARGIN := 700              # tiles kept clear of the poles (ice band + margin)
const PLACE_TRIES := 120             # candidate spots per civ before it is skipped
const LAND_MIN_PCT := 80             # share of the site's sample points that must be open land
const SITE_GAP := 24                 # extra tiles between two territories

# --- Species and looks ------------------------------------------------------------------------
## Art styles (game/art/civ_art.gd draws one sprite set per style). Humans: building materials;
## aliens: clearly different shapes and materials. map = the civ's colour on the map (0xRRGGBB).
const STYLES := [
	{"id": "timber",  "species": "human", "map": 0xc0803a, "name": "timber and thatch"},
	{"id": "stone",   "species": "human", "map": 0x7f93b4, "name": "fieldstone and slate"},
	{"id": "brick",   "species": "human", "map": 0xb5523f, "name": "brick and tile"},
	{"id": "adobe",   "species": "human", "map": 0xd9b46a, "name": "adobe and dome"},
	{"id": "hive",    "species": "alien", "map": 0x8a5bc4, "name": "chitin hive"},
	{"id": "crystal", "species": "alien", "map": 0x4fd1d9, "name": "grown crystal"},
	{"id": "spore",   "species": "alien", "map": 0xe0a030, "name": "fungal spore"},
]
const HUMAN_STYLES := [0, 1, 2, 3]
const ALIEN_STYLES := [4, 5, 6]
const ALIEN_SHARE_PCT := 35          # chance a civ is alien

# --- Tech and size ----------------------------------------------------------------------------
## Tech tiers 0..TECH_MAX (the art has one look per tier). The player starts at about tier 0-1;
## tiers 3-4 are "towns beyond the player's start".
const TECH_NAMES := ["stone age", "early farming", "iron age", "kingdom", "early industry"]
const TECH_MAX := 4
## Starting tech tier, weighted (index = tier).
const TECH_WEIGHTS := [3, 3, 3, 2, 1]
## Ticks until the next tech tier: TECH_STEP_TICKS * (100 + hash % 100) / 100, per step.
const TECH_STEP_TICKS := 30 * 60 * 120   # ~2-4 real hours at 1x per tier
## Population curve: pop(t) = pop0 + (cap - pop0) * t / (t + half), integer. Per starting tech tier:
## [pop0 min, pop0 max, cap min, cap max]. half in ticks: HALF_MIN..HALF_MAX.
const POP := [[8, 18, 30, 60], [20, 45, 80, 160], [60, 140, 200, 380], [150, 280, 420, 760], [280, 460, 700, 1100]]
const HALF_MIN := 30 * 60 * 45       # 45 min at 1x
const HALF_MAX := 30 * 60 * 240      # 4 h at 1x
## Settlement size tier from population: camp / village / town / city.
const SIZE_NAMES := ["camp", "village", "town", "city"]
const SIZE_POP := [0, 30, 120, 400]  # first population of each size tier
const PEOPLE_PER_HOME := 6

# --- Layout (sim/civs/civ_gen.gd) -------------------------------------------------------------
## Building roles and their footprint in tiles (fixed for every tech tier and style, so a slot never
## moves as the settlement modernises). The art draws "<role>/<tech>" for each.
const ROLE_SIZE := {
	"hut": Vector2i(2, 2),       # dwelling (tent, hut, cottage, house; pod, dome)
	"house": Vector2i(3, 2),     # big dwelling (2 homes)
	"hall": Vector2i(4, 3),      # the capital's centre: chief's hut, longhouse, town hall, palace
	"store": Vector2i(2, 2),     # granary / storehouse
	"work": Vector2i(3, 2),      # workshop: kiln, smithy, mill; smokes from tech 1
	"temple": Vector2i(3, 3),    # shrine, temple, church
	"tower": Vector2i(2, 2),     # watchtower on the wall ring (walled settlements)
}
const ROLES := ["hut", "house", "hall", "store", "work", "temple", "tower"]
## Props are 1x1 and never block anything (well, fire pit, totem/statue, banner, crates, hay).
const PROPS := ["well", "fire", "totem", "banner", "crates", "hay"]
## Wall kind by (size tier, tech tier): 0 none, 1 fence, 2 palisade, 3 stone wall, 4 great wall.
static func wall_kind(size_tier: int, tech: int) -> int:
	if size_tier <= 0 or tech <= 0:
		return 0
	if size_tier == 1:
		return 1
	if tech <= 2:
		return 2
	return 3 if size_tier == 2 else 4
const WALL_KINDS := 4
const SLOT_GAP := 1                  # free tiles round each building (streets)
const MAX_BUILDINGS := 260           # layout cap (a city of ~1100 people)
const FIELD_SIZE := Vector2i(4, 3)   # one field (tiles)
const PEOPLE_PER_FIELD := 12
const SITE_BASE_R := 8               # site radius = SITE_BASE_R + sqrt(cap buildings * SITE_AREA / pi)
const SITE_AREA := 14                # tiles of site per building (streets, plazas, fields)
const TERRITORY_MUL := 3             # territory radius = site radius * this, clamped
const TERRITORY_MIN := 40
const TERRITORY_MAX := 140

# --- View (game/civ_layer.gd) -----------------------------------------------------------------
const PEOPLE_MAX_VIEW := 28          # cosmetic walkers alive at once (pooled), nearest settlements first
const PEOPLE_PER_BUILDING_PCT := 25  # walkers per visible building (percent), before the cap
