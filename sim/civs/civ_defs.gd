extends RefCounted
## Civilizations: every tunable constant (lane civs, 2026-12-05). Kept here, not in sim/defs.gd.
## DESIGN rows "Everything exists from day 1" + "Civilizations": civs are placed from the seed when the
## world is created; their sites and tech schedule are pure functions of (seed, civ id), their life is the
## daily macro sim (sim/civs/civ_life.gd, lane civs2): they trade with each other and send emigrants to
## each other and to the player's families. Agreements with players: diplo.gd; no attacks yet.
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

# --- Macro life (sim/civs/civ_life.gd, lane civs2) ---------------------------------------------
## Every civ lives by the player's rules on one coarse step per game day (life clock:
## sim/civs/life_constants.gd). Units inside the macro sim: people x1000 ("pm"), food in milli-rations
## (one ration = an adult's food for a day), goods in milli-units, wealth in milli-coins.
const LIFE_PHASE0 := 600             # tick within the day of the first civ's step; the rest spread evenly
## Rations x100 one farmer makes a day (land 100, rain 100): normal years need ~85% of the workforce on
## the fields in the stone age, ~50% in early industry, so droughts bite early tiers hardest.
const TECH_YIELD := [161, 175, 196, 228, 274]
const TECH_POP := [0, 20, 50, 120, 250]          # people a civ needs before its next tier can come
const SEASON_FOOD_PCT := [90, 115, 145, 30]     # spring, summer, autumn (harvest), winter
## % of a rain shortfall that reaches the harvest: foragers have many foods (60), early farmers live
## or die by one crop (90), irrigation dampens it from the iron age on.
const DROUGHT_SENS := [60, 90, 75, 60, 45]
const WET_GAIN_DIV := 4              # rain above 100% adds (rain - 100) / this % to the harvest
const GOODS_YIELD := [70, 90, 110, 135, 160]    # goods x100 one crafter makes a day (materials 100)
const GOODS_NEED := [6, 9, 13, 17, 22]          # goods x100 a person uses a day (tools, cloth, pots)
const FOOD_TARGET_DAYS := [3, 4, 6, 3] # stock a civ keeps by season (fills up for winter): buys below, sells above
const GOODS_TARGET_DAYS := 5
const STORE_DAYS := [7, 8, 10, 12, 14]          # granary size (days of food) by tech; more spoils
const GOODS_STORE_DAYS := 30
const LAND_WORKERS_PCT := 60         # farmers the land feeds at full yield = room x this %
const CROWD_YIELD_PCT := 20          # what a farmer beyond that adds (crowded land)
const ROOM_PER_TECH_PCT := 20        # room (homes + land) gained per tech tier since the start
const FARM_SHARE_MIN := 30           # % of the workforce on food (rest make goods)
const FARM_SHARE_MAX := 90
const FARM_SHARE_STEP := 5           # how far the share moves in a day (crops are planted: slow)
const FAMINE_DEATH_PCT := 8          # adults dying per day at 100% unmet food (elders, children: x2)
const COLLAPSE_POP := 6              # below this many people a civ falls: its settlements become ruins
const RUIN_FADE_DAYS := 72           # abandoned buildings of a shrunk town fade over ~6 years
## Weather: regions of RAIN_CELL tiles share each season's rain (WORLD_W is a multiple of it).
## Per region and season: [roll below, rain min, rain max] (roll = hash % 100); the last row is wet.
const RAIN_CELL := 2048
const RAIN_TABLE := [[8, 25, 45], [22, 50, 72], [82, 80, 120], [100, 121, 150]]
const BAD_HARVEST_RAIN_EFF := 75     # rain effect (%) at or under which a harvest counts as failed
# Trade between civs (caravans): buyer-led on the buyer's day, nearest partners first.
const TRADE_RANGE := 3000            # tiles between capitals
const TRADE_PARTNERS := 6            # nearest partners a civ's caravans visit (bounds the cost)
const TRADE_LOSS_TILES := 150        # 1% of a caravan lost per this many tiles (max 40%)
const MONEY_TECH := 2                # both sides at least this tier: coin; else barter
const BASE_PRICE := [100, 300]       # coins per 100 units: [food, goods]
const PRICE_MIN_PCT := 40            # price range round BASE_PRICE as stock goes full -> empty
const PRICE_MAX_PCT := 400
const WEALTH_SHARE_PCT := 5          # share of home craft output that becomes coin
const WEALTH_UPKEEP_PERMILLE := 10   # coin spent on upkeep a day
const CRASH_DEP_PCT := 15            # imports (value) >= this % of daily food value = trade-dependent
const CRASH_DAYS := 6                # a crash weighs on stability this long (and can't repeat sooner)
# Migration (cause-driven: famine, crash, crowding, unrest, collapse).
const MIGRATION_RANGE := 3000        # tiles a group will walk to another civ
const MIGRATION_DESTS := 8           # nearest civs a group weighs (plus the player)
const PLAYER_MIGRATION_RANGE := 2600 # tiles from the player's colony a civ must be to send it people
const MIGRANT_TILES_PER_DAY := 600
const MIN_GROUP := 3                 # people: emigrants gather until a group this big sets off
const MIN_PULL := 35                 # destination pull (0..100) needed; also must beat home by PULL_MARGIN
const PULL_MARGIN := 10
const MAX_TRIES := 3                 # destinations a refused group tries before it walks home
# Frontier (lane civlife, 12-05): the player's colony is new land. While its pull (families.pull_score) is over
# FRONTIER_MIN_PULL, each civ within PLAYER_MIGRATION_RANGE that has no trouble of its own sends young adults
# ("opportunity"): FRONTIER_PER_10K per 10,000 adults a day at pull 100 next door, scaled down linearly to 0 at
# FRONTIER_MIN_PULL and to 0 at the range's edge. Groups of MIN_GROUP..FRONTIER_GROUP_MAX adults walk to the colony only;
# refused, they walk home. Measured (tools/civlife_migrants.gd): see NOTES "Civ life + trade API (lane civlife)".
const FRONTIER_MIN_PULL := 50
const FRONTIER_PER_10K := 150
const FRONTIER_GROUP_MAX := 8        # people in one frontier group (the rest stay gathered for the next day)
const EMIG_PERMILLE := {"famine": 80, "crash": 15, "unrest": 15}   # of the population a day (people flee famine)
const CROWD_PCT := 90                # population over this % of room: the young look for room elsewhere
const CROWD_LEAVE_PCT := 10          # of the people over that line, a day (only if somewhere is better)
const CIV_EVENTS_KEEP := 6
const NEWS_KEEP := 48
