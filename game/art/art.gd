extends RefCounted
## Entry point of the code-drawn art. `Art.get_set()` builds everything once (cached for the
## process) and returns the ArtSet: atlas + named sprites/animations + ground layers.
## Each recipe file has `static func build(s, seed: int) -> void` and only calls s.add / s.add_anim /
## s.add_ground. Budget: the whole build < 2000 ms on Owen's laptop (tests/test_art.gd checks it).

const ArtSet = preload("res://game/art/art_set.gd")
const Defs = preload("res://sim/defs.gd")

const ART_SEED := 20261205
const TILE := 32               # native art pixels per world tile (see NOTES: "Art native size")
const RECIPES := [
	"res://game/art/recipes/terrain.gd",
	"res://game/art/recipes/plants.gd",
	"res://game/art/recipes/buildings.gd",
	"res://game/art/recipes/characters.gd",
	"res://game/art/recipes/icons.gd",
	"res://game/art/recipes/fx.gd",
	# stage 3 (lane s3view): industry buildings; industry icons, fx and ore deposit decals
	"res://game/art/recipes/industry.gd",
	"res://game/art/recipes/industry_fx.gd",
	"res://game/art/recipes/civic.gd",   # lane charter: town_hall building + icon
	"res://game/art/haul_art.gd",
	# lane breakfx: chips, dust, leaves, logs, rubble, cracks + axe notches (needs plants.gd first)
	"res://game/art/break_art.gd",
	"res://game/art/family_art.gd",   # lane families: child/* + elder/* looks (colony_view dresses colonists by a.ls)
	"res://game/art/caravan_art.gd",   # lane trade: caravans (traders, pack animals, carts)
	"res://game/art/recipes/modern_icons.gd",   # v0.2.1 L3: modern resource icons + saltpeter/oil deposit decals
	"res://game/art/recipes/civic_jobs.gd",   # v0.2.1 J3b: school, university, clinic (+ .shadow) + icons
	"res://game/art/recipes/transport.gd",   # v0.2.3 transport: dock, harbour, airport (+ .shadow, .glow) + runway
	"res://game/art/recipes/modern_civ.gd",   # v0.2.3 art-civ: modern ".m" looks of homes + school/university/clinic
	"res://game/art/recipes/outpost.gd",   # v0.2.3 outart: the outpost (trading post + its modern ".m" depot)
	"res://game/art/recipes/levels_icons.gd",   # v0.2.4 LV-B: bricks, concrete, glass, electronics, space alloy icons
	"res://game/art/recipes/space_icons.gd",   # SPACE: launch pad and rocket icons
]

## v0.2.3 (lane v023-art-civ): kinds whose finished sprite ages with the town. Once the owner colony is modern
## (Tech.era_of >= 2) colony_view draws building/<kind> + MODERN_SUFFIX instead (modern_civ.gd; same canvas and
## origin as the base sprite). Picked at sprite-build time only, from tech the save already holds.
const AGED := {"shelter": true, "house": true, "stone_house": true, "school": true, "university": true, "clinic": true}
## Look-lk1: an AGED kind has three era stages. Stage = clamp(Tech.era_of(colony), 0, 2):
##   stage 0 (era 0, muscle)    building/<kind>                 thatch / timber / rubble stone (buildings.gd, civic_jobs.gd)
##   stage 1 (era 1, gunpowder) building/<kind> + TOWN_SUFFIX   clay tile or slate roofs, plaster or dressed stone, glazed
##                                                              sash windows (buildings.gd homes, civic_jobs.gd services)
##   stage 2 (era 2, modern)    building/<kind> + MODERN_SUFFIX (modern_civ.gd)
## Every stage keeps the base sprite's canvas, origin and footprint. A missing stage-1 look falls back to stage 0.
const TOWN_SUFFIX := ".t"
const MODERN_SUFFIX := ".m"
const STAGE_SUFFIX := ["", TOWN_SUFFIX, MODERN_SUFFIX]
## Look-lk1: homes come in VARIANTS[kind] baked looks per stage (roof tone family, wall finish, small details).
## Variant 0 is the plain stage name; variant v > 0 adds VARIANT_SEP + v ("building/house.t~2", each with its own
## ".shadow" and night window band). Picked by a stable hash of the building's tile (variant_of), never randf, so
## every peer and every reload draws the same house the same way.
const VARIANT_SEP := "~"
const VARIANTS := {"shelter": 3, "house": 3, "stone_house": 3}
## v0.2.3 (lane v023-outart): aged kinds drawn outside modern_civ.gd (recipes/outpost.gd draws both looks). Kept
## apart from AGED, which lists exactly modern_civ.KINDS (tests/test_modern_civ.gd).
const AGED_MORE := {"outpost": true}

## Does `kind` have a modern ".m" look (AGED or AGED_MORE)?
static func is_aged(kind: String) -> bool:
	return AGED.has(kind) or AGED_MORE.has(kind)

## Look-lk1: era (Tech.era_of) -> look stage 0..2.
static func stage_of_era(era: int) -> int:
	return clampi(era, 0, 2)

## Look-lk1: which baked variant a `kind` at tile (x, y) draws (0 when the kind has one look).
static func variant_of(kind: String, x: int, y: int) -> int:
	var n: int = VARIANTS.get(kind, 1)
	if n <= 1:
		return 0
	var h := ((x * 73856093) ^ (y * 19349663) ^ 0x5bd1e995) & 0x7fffffff
	h = ((h ^ (h >> 13)) * 0x2c1b3c6d) & 0x7fffffff
	h ^= h >> 15
	return posmod(h, n)

## Look-lk1: the sprite name of a finished aged `kind` (base = building/<kind>) at `stage` for tile (x, y) that
## `art` has: stage + variant, else the stage's variant 0, else (stage 1 only) the stage-0 look, else base.
static func aged_key(art, base: String, kind: String, stage: int, x: int, y: int) -> String:
	var v := variant_of(kind, x, y)
	for s in ([stage, 0] if stage == 1 else [stage]):
		var name: String = base + STAGE_SUFFIX[s]
		if v > 0 and art.has(name + VARIANT_SEP + str(v)):
			return name + VARIANT_SEP + str(v)
		if art.has(name):
			return name
	return base

## Recipe file that draws the v0.2.1 arms workshops (build_workshops, not part of its build()).
const WORKSHOPS_PATH := "res://game/art/recipes/industry.gd"

## Kinds merged without art yet (empty since phase 2 drew stage 2). tests/test_art.gd fails for any
## kind that is neither drawn nor listed here, and for a listed kind that now has art.
const PENDING_BUILDINGS := []
const PENDING_ICONS := []

static var _cached = null

static func get_set():
	if _cached == null:
		_cached = build()
	return _cached

## Fresh build (tests call this twice to prove determinism). `pack` = false skips the GPU upload.
static func build(seed: int = ART_SEED, pack: bool = true):
	var s = ArtSet.new()
	var t0 := Time.get_ticks_usec()
	for path: String in RECIPES:
		if not ResourceLoader.exists(path):
			continue
		var t := Time.get_ticks_usec()
		load(path).build(s, seed)
		s.ms[path.get_file().get_basename()] = (Time.get_ticks_usec() - t) / 1000.0
	# v0.2.1 arms workshops (lane L15): appended after every recipe, so the sprites drawn before stay identical.
	if ResourceLoader.exists(WORKSHOPS_PATH):
		var tw := Time.get_ticks_usec()
		load(WORKSHOPS_PATH).build_workshops(s, seed)
		s.ms["workshops"] = (Time.get_ticks_usec() - tw) / 1000.0
	if pack:
		s.pack()
	s.ms["total"] = (Time.get_ticks_usec() - t0) / 1000.0
	return s

## Sprite name for a terrain id. Ground terrains map to their swatch; object terrains
## (trees, bushes, boulders, stumps, crops) to the object drawn on top.
static func terrain_sprite(t: int) -> String:
	match t:
		Defs.Terrain.FOREST: return "tree/0"
		Defs.Terrain.BUSH: return "bush/berries"
		Defs.Terrain.BUSH_PICKED: return "bush/picked"
		Defs.Terrain.BOULDER: return "boulder/0"
		Defs.Terrain.STUMP: return "stump/0"
		Defs.Terrain.CROP: return "crop/young"
		Defs.Terrain.RIPE: return "crop/ripe"
	return "ground/" + ground_name(t)

## Ground material under a terrain id (the shader layer name).
static func ground_name(t: int) -> String:
	match t:
		Defs.Terrain.GRASS, Defs.Terrain.BUSH, Defs.Terrain.BUSH_PICKED, Defs.Terrain.BOULDER: return "grass"
		Defs.Terrain.STUMP: return "forest"    # a stump keeps its tree's floor: the clearing comes when it is dug out
		Defs.Terrain.FOREST: return "forest"
		Defs.Terrain.ROCK: return "rock"
		Defs.Terrain.SAND: return "sand"
		Defs.Terrain.WATER: return "water"
		Defs.Terrain.MOUNTAIN: return "mountain"
		Defs.Terrain.ICE: return "ice"
		Defs.Terrain.DIRT: return "dirt"
		Defs.Terrain.GRAVEL: return "gravel"
		Defs.Terrain.FARMLAND, Defs.Terrain.CROP, Defs.Terrain.RIPE: return "farmland"
	return "grass"

static func building_sprite(kind: String) -> String:
	return "building/" + kind
