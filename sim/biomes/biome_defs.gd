extends RefCounted
## Biome data for gen 2 (contract: sim/biomes/BIOMES_CONTRACT.md). Integer only: map colours are 0xRRGGBB,
## rates are per mille or percent. Ids are stable: never renumber, append new biomes at 27+.
## Usage: const Biomes = preload("res://sim/biomes/biome_defs.gd"); Biomes.B.SAVANNA, Biomes.map_rgb(b).

const Defs = preload("res://sim/defs.gd")
const T = Defs.Terrain

const ONE := 65536

enum B {
	TEMPERATE, SAVANNA, DESERT, JUNGLE, SWAMP, TAIGA, TUNDRA, HIGHLANDS, VOLCANIC, BADLANDS, STEPPE, AUTUMN,
	BAMBOO, BLOSSOM,
	FUNGAL, CRYSTAL, GLOAM, RUST, SALT, BONE, FLOATSTONE, CAUSTIC, CORAL, TITAN, GEYSER, AMBER,
	BARREN,
}
const COUNT := 27

## The locked 14-biome start pool (ids 0-13). Changing it = gen 3.
const EARTH_POOL := [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13]
const ALIEN := [14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25]
const COLD_PICK := [B.TAIGA, B.TUNDRA, B.STEPPE]
const WARM_PICK := [B.SAVANNA, B.DESERT, B.JUNGLE, B.BADLANDS, B.BAMBOO]
## BIO-WIDE landing (Owen 2026-12-10): a home planet landing may sit in any rolled biome except these harsh ones; the
## landing-box share rule counts the rest ("mild"). land_mild_table(): 256 flags by biome id (1 = mild), for the
## summed-area table loops (built once; integer only).
const LAND_HARSH := [B.DESERT, B.TUNDRA, B.VOLCANIC, B.BADLANDS]
static var _mild_t := PackedByteArray()

static func land_mild(b: int) -> bool:
	return not LAND_HARSH.has(b)

static func land_mild_table() -> PackedByteArray:
	if _mild_t.is_empty():
		_mild_t.resize(256)
		for b in 256:
			_mild_t[b] = 0 if LAND_HARSH.has(b) else 1
	return _mild_t

const MAX_SET := 7   # 16 shared ids + 6 slots x 8 kinds = 64 material ids

## Lower-case key: art layer prefix ("<key>_<ground>") and sprite path ("bio/<key>/...").
const KEYS := [
	"temperate", "savanna", "desert", "jungle", "swamp", "taiga", "tundra", "highlands", "volcanic", "badlands",
	"steppe", "autumn", "bamboo", "blossom",
	"fungal", "crystal", "gloam", "rust", "salt", "bone", "floatstone", "caustic", "coral", "titan", "geyser",
	"amber", "barren",
]
const NAMES := [
	"Temperate", "Savanna", "Desert", "Jungle", "Swamp", "Taiga", "Tundra", "Highlands", "Volcanic", "Badlands",
	"Steppe", "Autumn woods", "Bamboo grove", "Blossom highland",
	"Fungal", "Crystal", "Gloam forest", "Rust flats", "Salt flats", "Bone plains", "Floatstone", "Caustic fen",
	"Coral reach", "Titan meadow", "Geyser fields", "Amber forest", "Barren",
]
## Map / minimap colour per biome, 0xRRGGBB.
const MAP_RGB := [
	0x5e9c44, 0xc8a64a, 0xe2c58a, 0x2e7a3a, 0x55664a, 0x3a5e4c, 0xa8b4a6, 0x86687a, 0x4a3434, 0xb6603e,
	0xa8a464, 0xc4703a, 0x7aa848, 0xe0a2b8,
	0x8c5ca6, 0x96cfe0, 0x2c3c5e, 0x9c4a2a, 0xeae6dc, 0xd6caae, 0x8a92aa, 0x9cb83a, 0xe08a7a, 0x5a8c6a,
	0x7aa2aa, 0xd29c3a, 0x7a7470,
]

## Climate centre [t, m] in 16.16 (t cold -> hot, m dry -> wet); [-1, -1] = override-only biome (never a
## remap target: placed by high ground, shore or hotspot rules).
const CENTRE := [
	[38000, 34000],   # temperate
	[52000, 20000],   # savanna
	[56000, 6000],    # desert
	[58000, 56000],   # jungle
	[28000, 60000],   # swamp
	[20000, 38000],   # taiga
	[6000, 24000],    # tundra
	[-1, -1],         # highlands (cool high ground)
	[-1, -1],         # volcanic (hotspot)
	[48000, 8000],    # badlands: hot, dry (+ hot high ground)
	[22000, 8000],    # steppe
	[30000, 46000],   # autumn woods
	[40000, 60000],   # bamboo grove
	[-1, -1],         # blossom highland (mild high ground)
	[36000, 56000],   # fungal: mild, wet
	[18000, 10000],   # crystal: cool, dry
	[50000, 62000],   # gloam: warm, wet
	[50000, 12000],   # rust flats: warm, dry
	[60000, 4000],    # salt flats: hot, dry (+ shore override)
	[26000, 16000],   # bone plains: cool, dry
	[-1, -1],         # floatstone (high ground)
	[48000, 50000],   # caustic fen: warm, wet
	[56000, 40000],   # coral reach: warm coast (+ shore override)
	[40000, 42000],   # titan meadow: mild, moist
	[-1, -1],         # geyser fields (cold hotspot)
	[54000, 34000],   # amber forest: warm, moist
	[32768, 0],       # barren: driest
]

## WHITTAKER[tb * 4 + mb]: temperature band 0-5 (cold -> hot) x moisture band 0-3 (dry -> wet).
const WHITTAKER := [
	B.TUNDRA, B.TUNDRA, B.TUNDRA, B.TUNDRA,
	B.STEPPE, B.TAIGA, B.TAIGA, B.TAIGA,
	B.STEPPE, B.TEMPERATE, B.AUTUMN, B.SWAMP,
	B.SAVANNA, B.TEMPERATE, B.TEMPERATE, B.BAMBOO,
	B.BADLANDS, B.SAVANNA, B.TEMPERATE, B.JUNGLE,
	B.DESERT, B.DESERT, B.JUNGLE, B.JUNGLE,
]
## High-ground override by lapsed band lt = max(tb - 1, 0) (high ground is one band colder; -1 = keep the
## climate biome of the lapsed cell). Tuned on the seeds 1-50 sweep (every start-set biome >= 4.2%, desert 2.5%).
const HIGH_BY_TB := [B.HIGHLANDS, B.HIGHLANDS, B.BLOSSOM, B.BLOSSOM, B.BADLANDS, B.BADLANDS]

## Material kinds a biome restyles (material id = 16 + 8 * (slot - 1) + kind; slot 0 = terrain id).
enum Kind { OPEN, FOREST, ROCK, SHORE, WATER, HIGH, ICE, SPARE }
const KIND_OF_TERRAIN := [
	Kind.OPEN, Kind.FOREST, Kind.ROCK, Kind.SHORE, Kind.WATER, Kind.HIGH, Kind.ICE,   # GRASS..ICE
	Kind.OPEN, Kind.OPEN, Kind.OPEN,                                                    # BUSH BOULDER STUMP
	-1, -1, -1, -1, -1,                                                                 # edit kinds (shared look)
	Kind.OPEN,                                                                          # BUSH_PICKED
]

# ---- per-biome rule tables (section 9: free to tune; owners in the contract) ----

## Crop growth percent: [[crop, %], ...] (first = the local staple; BIO-FARM).
const CROP := [
	[["wheat", 100]],
	[["sorghum", 110], ["wheat", 85]],
	[["dates", 100], ["wheat", 40]],
	[["banana", 130], ["wheat", 70]],
	[["rice", 120], ["wheat", 50]],
	[["potato", 100], ["wheat", 70]],
	[["potato", 60], ["wheat", 30]],
	[["potato", 110], ["wheat", 80]],
	[["wheat", 120]],
	[["beans", 100], ["wheat", 60]],
	[["barley", 110], ["wheat", 90]],
	[["pumpkin", 110], ["wheat", 90]],
	[["rice", 110], ["wheat", 60]],
	[["wheat", 80]],
]
const TERRACE_BONUS := {B.BLOSSOM: 20}   # % on slopes next to ROCK

## Cold-night grace per mille (1000 = today) and cold damage per mille (BIO-CLIMATE).
const COLD_GRACE := {B.DESERT: 800, B.TAIGA: 700, B.TUNDRA: 500, B.HIGHLANDS: 800, B.STEPPE: 800, B.BLOSSOM: 900}
const COLD_DMG := {B.TUNDRA: 1500}

## Deposit split per mille [iron, coal, copper] (BIO-GEN). Missing = temperate. Row 0 = gen 1's 55 % coal exactly.
const DEPOSIT := [
	[450, 550, 0], [650, 350, 0], [700, 300, 0], [350, 650, 0], [300, 700, 0], [450, 550, 0], [600, 400, 0],
	[700, 300, 0], [550, 450, 0], [350, 250, 400], [600, 400, 0], [450, 550, 0], [500, 500, 0], [600, 400, 0],
]

## Forest-threshold offset (x 1/1000 of today's moisture threshold; + = fewer trees) and river width per mille.
const FOREST_DT := {B.SAVANNA: 80, B.DESERT: 200, B.TUNDRA: 120, B.STEPPE: 100, B.BADLANDS: 150, B.JUNGLE: -60, B.BAMBOO: -40}
const RIVER_PM := {B.DESERT: 500, B.SAVANNA: 800, B.SWAMP: 1400, B.JUNGLE: 1200}

## Storm kind (BIO-CLIMATE) and creature species keys (BIO-LIFE); "" = today's.
const STORM := [
	"rain", "grass_fire", "sandstorm", "downpour", "fog", "snow", "blizzard", "wind", "ashfall", "dust", "wind",
	"leaf_storm", "downpour", "petal_storm",
]
const GRAZER := [
	"sheep", "antelope", "camel", "tapir", "capybara", "elk", "caribou", "goat", "", "goat", "horse", "deer",
	"panda", "ibex",
]
const PREDATOR := [
	"stalker", "hyena", "scorpion", "jaguar", "croc", "wolf", "wolf", "stalker", "salamander", "coyote", "wolf",
	"lynx", "tiger", "stalker",
]

# ---- hooks: PlanetParams v2, modifiers, system families ----

const PARAMS_FIELDS := ["biomes", "pal", "sky", "flora", "warmth", "moist", "water", "mods"]
enum Mod { DAY, SUNS, MOONS, GRAVITY, AIR, WEATHER, DEPOSITS, TIDAL }
const MOD_SHIFT := [0, 2, 4, 6, 8, 10, 12, 14]
const MOD_MASK := [3, 3, 3, 3, 3, 3, 3, 1]
const FAMILY_COUNT := 4   # red dwarf, yellow, white, binary
## Native-life candidates per star family (weighted x4 when SPACE-CORE rolls a system's 1-2 natives).
const NATIVE_LIFE := [
	[B.GLOAM, B.FUNGAL, B.AMBER, B.RUST],
	[B.TITAN, B.CORAL, B.FUNGAL, B.BONE],
	[B.CRYSTAL, B.SALT, B.FLOATSTONE, B.GEYSER],
	[B.CAUSTIC, B.RUST, B.CRYSTAL, B.AMBER],
]

static func key(b: int) -> String:
	return KEYS[b]

static func name_of(b: int) -> String:
	return NAMES[b]

static func map_rgb(b: int) -> int:
	return MAP_RGB[b]

static func is_override_only(b: int) -> bool:
	return CENTRE[b][0] < 0

## Biome kind for a terrain id (-1 = edit kinds, which share one look per planet).
static func kind_of(terrain: int) -> int:
	return KIND_OF_TERRAIN[terrain]

## View-only material id for (slot in the planet's set, terrain id). Never saved, never hashed.
static func mat_id(slot: int, terrain: int) -> int:
	var k := kind_of(terrain)
	if slot <= 0 or k < 0:
		return terrain
	return Defs.TERRAIN_COUNT + 8 * (slot - 1) + k

static func mod_get(mods: int, field: int) -> int:
	return (mods >> MOD_SHIFT[field]) & MOD_MASK[field]

static func mod_set(mods: int, field: int, v: int) -> int:
	return (mods & ~(MOD_MASK[field] << MOD_SHIFT[field])) | ((v & MOD_MASK[field]) << MOD_SHIFT[field])

## Neutral params (the home planet: palette variant 0, no modifiers) for a biome set.
static func neutral_params(biomes: PackedByteArray) -> Dictionary:
	var pal := PackedByteArray()
	pal.resize(biomes.size())
	return {"biomes": biomes, "pal": pal, "sky": 0, "flora": 0, "warmth": 0, "moist": 0, "water": 0, "mods": 0}
