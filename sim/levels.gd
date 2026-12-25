extends RefCounted
## v0.2.4 LV-A: building levels (research/building-levels.md sections 1-3, 8). Integers only, no RNG, no clock
## (tests/test_levels.gd scans this file). Costs are RES_COUNT_LV (27) long; RES_COUNT is 27 since LV-B.
## LV-B (doc 3.3-3.6): the upgrade flow at the bottom (can_upgrade .. think_upgrade) is live; the colony, the sim.gd
## dispatch and the save carry it. Until a level is researched nothing can be upgraded, so the game plays as before.
##
## A building's level is b.get("lv", base_level(kind)): saves written before levels have no "lv" and load at their
## kind's base level (shelter 0, house 1, stone house 2, ...), so an old save is unchanged.

const Defs = preload("res://sim/defs.gd")
const R = Defs.Res
const Outp = preload("res://sim/outposts.gd")       # LV-B: claim tiles and reach rules for a growing lot

const MAX_LV := 7

## Families (doc 1.2). "" = the kind has no levels (crates, campfires, wells, poles, roads, civic and army kinds).
const FAMILY := {
	"shelter": "homes", "house": "homes", "stone_house": "homes",
	"storage": "storage", "warehouse": "storage",
	"farm": "farm",
	"sawmill": "works", "mill": "works", "bakery": "works", "weaver": "works", "mason": "works", "smelter": "works",
	"machine_shop": "works", "kiln": "works", "cement_works": "works", "glassworks": "works", "steel_mill": "works",
	"electronics_plant": "works", "alloy_foundry": "works",
	"woodcutter": "gather", "quarry": "gather", "forager": "gather",
	"ranch": "ranch",
	"mine": "mine",
	"research_hut": "research",
	"coal_generator": "power",
	"wind_turbine": "wind",
}

## The families that reach level 7 only inside a tower district, whoever owns the building or pays for the step: every
## factory kind, farms and ranches. Homes, storage, mines, research and power do not need one for an upgrade.
const DISTRICT_FAMILIES := ["works", "farm", "ranch"]
const COMPANY_OWNS := "a company owns it"   # rel-fix-net 3: colony.gd's COMPANY_KEEPS_REASON is this text
const NO_DISTRICT := "it needs a tower district to reach level 7"

## The cost shell each family scales from L2 (doc 2.1). Commerce has no kinds yet; it uses the works shell.
const SHELL := {
	"homes": "homes", "storage": "storage", "works": "works", "research": "works", "power": "works",
	"commerce": "works", "farm": "small", "gather": "small", "ranch": "small", "mine": "small",
}

## The kind that IS a level for the two families whose low levels are today's separate kinds.
const FAMILY_KIND := {"homes": ["shelter", "house", "stone_house"], "storage": ["", "storage", "warehouse"]}

const BASE_LV := {"shelter": 0, "stone_house": 2, "warehouse": 2}
const KIND_MAX := {"woodcutter": 4, "quarry": 4, "forager": 3, "wind_turbine": 3}

## L2 shell costs (sparse [res, n] lists; homes and storage are today's stone house and warehouse).
const SHELL_L2 := {
	"homes": [[R.PLANKS, 40], [R.CLOTH, 15], [R.CUT_STONE, 60]],
	"storage": [[R.LOGS, 40], [R.PLANKS, 80], [R.CUT_STONE, 40]],
	"works": [[R.LOGS, 25], [R.PLANKS, 120], [R.CUT_STONE, 40]],
	"small": [[R.LOGS, 15], [R.PLANKS, 70], [R.CUT_STONE, 25]],
}

## Value of one unit in tenths of a log (doc 2.1, 2.8).
const VALUE := {R.LOGS: 10, R.STONE: 10, R.PLANKS: 8, R.CLOTH: 30, R.CUT_STONE: 30, R.COAL: 13, R.IRON: 40, R.PARTS: 100,
	R.BRICKS: 25, R.CONCRETE: 25, R.GLASS: 50, R.STEEL: 120, R.ELECTRONICS: 200, R.ALLOY: 400}

## v(L) = v(L-1) x GROW[L] / 100 (index = level; L0-L2 unused).
const GROW := [0, 0, 0, 225, 250, 250, 300, 300]

## The material mix of each level, as [res, share of value in %] (index = level).
const MIX := [[], [], [],
	[[R.BRICKS, 60], [R.IRON, 15], [R.PLANKS, 15], [R.CUT_STONE, 10]],
	[[R.CONCRETE, 50], [R.STEEL, 30], [R.BRICKS, 20]],
	[[R.CONCRETE, 35], [R.STEEL, 35], [R.GLASS, 30]],
	[[R.GLASS, 35], [R.STEEL, 30], [R.ELECTRONICS, 20], [R.CONCRETE, 15]],
	[[R.ALLOY, 30], [R.ELECTRONICS, 30], [R.GLASS, 25], [R.CONCRETE, 15]]]
## Per family and level overrides of MIX ("family:L").
const MIX_OVERRIDE := {
	"homes:3": [[R.BRICKS, 60], [R.IRON, 15], [R.PLANKS, 10], [R.CLOTH, 5], [R.CUT_STONE, 10]],
	"farm:4": [[R.CONCRETE, 30], [R.GLASS, 40], [R.STEEL, 20], [R.BRICKS, 10]],
}

## Wind turbines keep their 1x1 lot and have their own three levels (doc 2.7).
const WIND_COST := [[], [],
	[[R.STEEL, 15], [R.CONCRETE, 20], [R.PARTS, 10]],
	[[R.STEEL, 30], [R.ELECTRONICS, 20], [R.GLASS, 40], [R.CONCRETE, 40]]]
const WIND_GEN := [0, 4, 12, 40]
const WIND_TECH := ["", "", "steelmaking", "electronics"]

## A reused kind whose own L1 is worth more than the works shell L2 (steel_mill, an army-modern kind kept as it was):
## its L2 is the per-resource max of the shell L2 and its own L1, so C(2) is still worth more than C(1).
const UNION_L2 := ["steel_mill"]

## Level gates (doc 2.1): the tech that must be researched to build or upgrade to a level ("" = none).
const GATE := ["", "", "", "brickmaking", "reinforced_concrete", "high_rise", "skyscrapers", "arcologies"]

## Production rows (doc 2.1, index = level; L0 unused).
const WORKERS := [0, 2, 3, 4, 6, 8, 4, 4]        # x the kind's L1 cap / 2
const WORKERS_MINE := [0, 3, 4, 6, 9, 12, 6, 6]
const WORKERS_FARM := [0, 2, 3, 4, 4, 4, 4, 4]
const SPEED := [0, 100, 133, 200, 267, 200, 400, 400]   # % of L1 work speed
const BATCH := [0, 1, 1, 1, 1, 2, 4, 8]
const OUT_MULT := [0, 1, 2, 4, 8, 16, 32, 64]
const EXTRA_POWER := [0, 0, 0, 5, 10, 20, 60, 120]
const LOAD := [0, 1, 1, 2, 4, 8, 16, 32]
## Farms (doc 2.4, lane farm-levels): L1-L3 work fields (at most FARM_FIELDS within FARM_RADIUS); from FARM_INDOOR a farm
## grows indoors, on power, with no fields: per worker one
## field's harvest every FARM_GROW_TICKS, at FARM_SPEED x FARM_BATCH. L1 is Colony.FARM_FIELDS and the Defs row's radius.
const FARM_FIELDS := [0, 12, 18, 24, 0, 0, 0, 0]
const FARM_RADIUS := [0, 3, 4, 5, 0, 0, 0, 0]
const FARM_SPEED := [0, 100, 133, 200, 100, 200, 400, 400]
const FARM_BATCH := [0, 1, 1, 1, 1, 1, 1, 2]
const FARM_INDOOR := 4
## Food a day of a farm with a full crew (and full power), measured in the game (tools/qa/farm_levels.gd, days 2-10, two
## seeds) and held to it by tests/test_farm_day.gd: the only table the card, the guide and
## the families read. The crew's nights and walks are in it, so it is below what the fields or beds could give at best.
const FARM_DAY := [0, 48, 72, 96, 150, 295, 570, 1160]
const FARM_GROW_TICKS := 600

const BEDS := [4, 6, 12, 24, 48, 100, 300, 900]
const HOME_POWER := [0, 0, 0, 0, 5, 10, 30, 90]
const STORE := [0, 300, 800, 2000, 5000, 12000, 30000, 80000]
const STORE_POWER := [0, 0, 0, 0, 0, 10, 30, 90]
## Power plant (doc 2.7): L6 solar tower (day / night / storm), L7 fusion; neither burns fuel.
const GEN := [0, 10, 25, 60, 150, 400, 1000, 4000]
const SOLAR := {"day": 1000, "night": 300, "storm": 500}
const STOKERS := [0, 1, 2, 2, 3, 4, 2, 2]
const FUEL_PS := [0, 450, 600, 800, 1000, 1200, 0, 0]   # power-seconds per coal

const BUILD_L2 := 1500

const NAMES := {
	"homes": ["Shelter", "Wood house", "Stone house", "Brick townhouse", "Apartment block", "High-rise", "Glass skyscraper", "Megatower"],
	"storage": ["", "Storage", "Warehouse", "Brick depot", "Distribution centre", "Automated warehouse", "Logistics hub", "Megahub"],
	"farm": ["", "Farm", "Farmstead", "Irrigated farm", "Greenhouse", "Hydroponic farm", "Vertical farm", "Agri-spire"],
	"ranch": ["", "Ranch", "Stone ranch", "Barn", "Livestock barn", "Industrial livestock farm", "Cultured-meat lab", "Protein spire"],
	"mine": ["", "Mine", "Deep mine", "Shaft mine", "Industrial mine", "Automated mine", "Deep-core mine", "Core drill"],
	"research": ["", "Research hut", "Study hall", "Laboratory", "Research institute", "University", "Research campus", "Science spire"],
	"power": ["", "Coal generator", "Steam plant", "Coal power plant", "Power station", "Large power station", "Solar tower", "Fusion reactor"],
	"wind": ["", "Wind turbine", "Steel turbine", "Big turbine"],
	"woodcutter": ["", "Logging camp", "Lumber yard", "Tree plantation", "Tree plantation"],
	"quarry": ["", "Stone yard", "Quarry works", "Open-pit quarry", "Open-pit quarry"],
	"forager": ["", "Berry camp", "Orchard", "Orchard"],
}
## Works names: L4 "<Product> factory" and up (doc 2.5).
const PRODUCT := {"sawmill": "Plank", "mill": "Flour", "bakery": "Bread", "weaver": "Cloth", "mason": "Masonry",
	"smelter": "Iron", "machine_shop": "Parts", "kiln": "Brick", "cement_works": "Cement", "glassworks": "Glass",
	"steel_mill": "Steel", "electronics_plant": "Electronics", "alloy_foundry": "Alloy"}

static var _cost_c := {}
static var _def_c := {}
static var _row_c := {}   # kind -> Array by level: row()'s memo (the same rows def_at gives, without its string key)

# --- Shape ---------------------------------------------------------------------------------------------------------

static func family(kind: String) -> String:
	return String(FAMILY.get(kind, ""))

static func has_levels(kind: String) -> bool:
	return FAMILY.has(kind)

static func base_level(kind: String) -> int:
	if not FAMILY.has(kind):
		return -1
	return int(BASE_LV.get(kind, 1))

static func lv(b: Dictionary) -> int:
	return int(b.get("lv", base_level(String(b.get("kind", "")))))

static func max_level(kind: String) -> int:
	if not FAMILY.has(kind):
		return -1
	return int(KIND_MAX.get(kind, MAX_LV))

## Lowest level a kind can stand at (homes 0, everything else 1).
static func min_level(kind: String) -> int:
	return 0 if family(kind) == "homes" else 1

static func valid_level(kind: String, level: int) -> bool:
	return FAMILY.has(kind) and level >= min_level(kind) and level <= max_level(kind)

## The lot at a level: the kind's own at L1 and below, 3x3 from L2 (wind turbines stay 1x1). Homes and storage use
## their family kinds' sizes (house 2x2, stone house 3x3).
static func size(kind: String, level: int) -> Vector2i:
	var fam := family(kind)
	if fam == "wind":
		return Vector2i(1, 1)
	if level >= 2:
		return Vector2i(3, 3)
	var fk := _family_kind(fam, level)
	var row := Defs.row_lv(fk if fk != "" else kind)
	return row.get("size", Vector2i(2, 2))

static func _family_kind(fam: String, level: int) -> String:
	if FAMILY_KIND.has(fam) and level >= 0 and level < FAMILY_KIND[fam].size():
		return String(FAMILY_KIND[fam][level])
	return ""

# --- Costs ---------------------------------------------------------------------------------------------------------

static func _pad(cost: Array) -> Array:
	var out := []
	out.resize(Defs.RES_COUNT_LV)
	out.fill(0)
	for i in mini(cost.size(), Defs.RES_COUNT_LV):
		out[i] = int(cost[i])
	return out

static func _sparse(pairs: Array) -> Array:
	var out := _pad([])
	for p in pairs:
		out[int(p[0])] += int(p[1])
	return out

## Worth of a cost array in tenths of a log (resources without a VALUE count 0).
static func value(cost: Array) -> int:
	var v := 0
	for i in cost.size():
		v += int(cost[i]) * int(VALUE.get(i, 0))
	return v

## v(L) of a shell (L >= 2).
static func shell_value(shell: String, level: int) -> int:
	var v := value(_sparse(SHELL_L2[shell]))
	for l in range(3, level + 1):
		v = v * int(GROW[l]) / 100
	return v

## Units of one resource: v x share / 100 / VALUE, to the nearest 5, at least 5.
static func _units(v: int, share: int, res: int) -> int:
	var n := v * share
	var d := 100 * int(VALUE[res]) * 5
	return maxi(5, ((2 * n + d) / (2 * d)) * 5)

## C(shell, L) for L >= 2, before per-kind rules.
static func shell_cost(fam: String, level: int) -> Array:
	var shell := String(SHELL.get(fam, "works"))
	if level <= 2:
		return _sparse(SHELL_L2[shell])
	var mix: Array = MIX_OVERRIDE.get("%s:%d" % [fam, level], MIX[level])
	var v := shell_value(shell, level)
	var out := _pad([])
	for p in mix:
		out[int(p[0])] += _units(v, int(p[1]), int(p[0]))
	return out

## C(kind, L): everything a building of this kind at this level costs when placed directly. [] if not a valid level.
static func cost(kind: String, level: int) -> Array:
	var key := "%s:%d" % [kind, level]
	if _cost_c.has(key):
		return _cost_c[key]
	var out := []
	if valid_level(kind, level):
		var fam := family(kind)
		var fk := _family_kind(fam, level)
		if fk != "":
			out = _pad(Defs.row_lv(fk).get("cost", []))
		elif fam == "wind":
			out = _pad(Defs.row_lv(kind).get("cost", [])) if level <= 1 else _sparse(WIND_COST[level])
		elif level <= 1:
			out = _pad(Defs.row_lv(kind).get("cost", []))
		else:
			out = shell_cost(fam, level)
			if level == 2 and UNION_L2.has(kind):
				var own := _pad(Defs.row_lv(kind).get("cost", []))
				for i in out.size():
					out[i] = maxi(int(out[i]), int(own[i]))
	_cost_c[key] = out
	return out

## The goods one upgrade step L-1 -> L takes: per resource max(0, C(L) - C(L-1)).
static func step_cost(kind: String, level: int) -> Array:
	if not valid_level(kind, level) or not valid_level(kind, level - 1):
		return []
	var hi := cost(kind, level)
	var lo := cost(kind, level - 1)
	var out := _pad([])
	for i in out.size():
		out[i] = maxi(0, int(hi[i]) - int(lo[i]))
	return out

## Sum of the steps from level `from` up to `to` ([] if either level is invalid or to <= from).
static func upgrade_cost(kind: String, from: int, to: int) -> Array:
	if to <= from or not valid_level(kind, from) or not valid_level(kind, to):
		return []
	var out := _pad([])
	for l in range(from + 1, to + 1):
		var s := step_cost(kind, l)
		for i in out.size():
			out[i] += int(s[i])
	return out

## Build work (ticks for one builder at 100 %) to place a level directly.
static func work(kind: String, level: int) -> int:
	if not valid_level(kind, level):
		return 0
	var fk := _family_kind(family(kind), level)
	if fk != "":
		return int(Defs.row_lv(fk).get("build", 0))
	if level <= 1:
		return int(Defs.row_lv(kind).get("build", 0))
	return BUILD_L2 << (level - 2)

## Work of one upgrade step to `level`: max(work(L) - work(L-1), work(L) / 3).
static func step_work(kind: String, level: int) -> int:
	if not valid_level(kind, level) or not valid_level(kind, level - 1):
		return 0
	var w := work(kind, level)
	return maxi(w - work(kind, level - 1), w / 3)

## Builders allowed on one site at a level (doc 1.4).
static func max_builders(level: int) -> int:
	return 3 if level <= 3 else 6

# --- Gates ---------------------------------------------------------------------------------------------------------

## The tech that opens a level of a kind ("" = none; the L1 kind's own tech is Defs' business).
static func gate_tech(kind: String, level: int) -> String:
	if not valid_level(kind, level):
		return ""
	var fam := family(kind)
	if fam == "wind":
		return String(WIND_TECH[level])
	return String(GATE[level])

## Every tech a level needs (farm L4 also needs glassmaking).
static func gate_techs(kind: String, level: int) -> Array:
	var out := []
	var g := gate_tech(kind, level)
	if g != "":
		out.append(g)
	if family(kind) == "farm" and level == 4:
		out.append("glassmaking")
	return out

## "" if the colony may build this level, else the reason shown on the button.
static func level_unlocked(colony, kind: String, level: int) -> String:
	if not valid_level(kind, level):
		return "no such level"
	var tech = colony.get("tech") if colony != null else null
	for g in gate_techs(kind, level):
		if tech == null:
			return "research %s first" % load("res://sim/tech.gd").title_of(g)
		if not tech.unlocked(g):
			var st: int = tech.open_stage(g)
			if not tech.stage_open(st):
				return tech.stage_need(st)
			return "research %s first" % tech.name_of(g)
	return ""

## v0.2.4 wire (doc 3.9): what a `place` with "lv" builds: [kind, lv], lv -1 = the kind's own base level (no "lv"
## key). Homes and storage at the levels that are today's kinds become those kinds (house L2 -> stone_house), above
## them the family's top kind with "lv" (house L4 -> stone_house lv 4); every other kind keeps its kind. [] = no such
## level. `level` < 0 = a place with no "lv" (older saves, replays, every caller before v0.2.4): [kind, -1].
static func place_as(kind: String, level: int) -> Array:
	if level < 0:
		return [kind, -1]
	if not valid_level(kind, level):
		return []
	var fam := family(kind)
	var fk := _family_kind(fam, level)
	if fk != "":
		return [fk, -1]
	if FAMILY_KIND.has(fam):
		var top := String(FAMILY_KIND[fam].back())
		return [top, -1 if level == base_level(top) else level]
	return [kind, -1 if level == base_level(kind) else level]

## "" if a building of `kind` (already place_as'd) may be placed at `level` (the upgrade's level gates: valid level,
## research and stage, doc 3.9), else the reason. level < 0 = its base: "" (the L1 kind's own checks are
## Colony.placement_error's).
static func place_level_error(c, kind: String, level: int) -> String:
	if level < 0:
		return ""
	if not has_levels(kind):
		return "this building has no levels"
	var why := level_unlocked(c, kind, level)
	if why == "" and needs_own_good(kind, level):
		return "it takes %s to build. Place level 1 first, then level it up" % String(Defs.RES_NAMES[int(Defs.row_lv(kind).craft.out)]).to_lower()
	return why

## v0.3.1: a kiln, cement works or glassworks at a level that is built from the very good it makes. The town has only
## one of each, so placed like that it would wait for itself for ever.
static func needs_own_good(kind: String, level: int) -> bool:
	return Defs.TOWN_MAKERS.has(kind) and level > base_level(kind) and int(cost(kind, level)[int(Defs.row_lv(kind).craft.out)]) > 0

# --- Stats ---------------------------------------------------------------------------------------------------------

static func level_name(kind: String, level: int) -> String:
	if not valid_level(kind, level):
		return ""
	var fam := family(kind)
	if NAMES.has(kind):
		return String(NAMES[kind][level])
	if fam == "works":
		var nm := String(Defs.row_lv(kind).get("name", kind))
		var pr := String(PRODUCT.get(kind, nm))
		match level:
			1: return nm
			2: return "Stone " + nm.to_lower()
			3: return "Powered " + nm.to_lower()
			4: return pr + " factory"
			5: return "Large " + pr.to_lower() + " factory"
			6: return "Automated " + pr.to_lower() + " plant"
			_: return pr + " fabricator"
	if fam == "gather":
		return String(Defs.row_lv(kind).get("name", kind))
	return String(NAMES[fam][level]) if NAMES.has(fam) else ""

## A level's name in a sentence, with its article: "a stone house", "an apartment block", "a university".
static func a_name(kind: String, l: int) -> String:
	var s := level_name(kind, l).to_lower()
	return ("an " if s.left(1) in ["a", "e", "i", "o", "u"] and not s.begins_with("uni") else "a ") + s

static func workers(kind: String, level: int) -> int:
	if not valid_level(kind, level) or level < 1:
		return 0
	var fam := family(kind)
	if fam == "mine":
		return int(WORKERS_MINE[level])
	if fam == "farm":
		return int(WORKERS_FARM[level])
	var cap1 := int(Defs.row_lv(kind).get("cap", 0))
	return int(WORKERS[level]) * cap1 / 2

## How many can work in a placed building: the one answer for the sim and every panel (panel-1222: about 15 places read
## the kind's level 1 number, so a public building kept its old crew after the player paid for "Workers 3 -> 4").
static func crew_max(b: Dictionary) -> int:
	return int(row(b).get("cap", 0))

static func beds(kind: String, level: int) -> int:
	return int(BEDS[level]) if family(kind) == "homes" and valid_level(kind, level) else 0

static func store(kind: String, level: int) -> int:
	return int(STORE[level]) if family(kind) == "storage" and valid_level(kind, level) else 0

## Power a level draws: homes and storage from their rows; producers their own L1 draw plus EXTRA_POWER.
static func power_use(kind: String, level: int) -> int:
	if not valid_level(kind, level):
		return 0
	var fam := family(kind)
	if fam == "homes":
		return int(HOME_POWER[level])
	if fam == "storage":
		return int(STORE_POWER[level])
	if fam == "power" or fam == "wind":
		return 0
	if fam == "farm" and level < FARM_INDOOR:
		return 0   # doc 2.4: fields need no power
	return int(Defs.row_lv(kind).get("power_use", 0)) + int(EXTRA_POWER[level])

## What a building's row says at a level: a power plant's words follow its level (a Fusion reactor burns no coal), every
## other kind keeps `base`, its own.
static func desc(kind: String, level: int, base: String) -> String:
	if kind != "coal_generator" or level <= base_level(kind) or not valid_level(kind, level):
		return base
	if level == 6:
		return "Makes %d power by day, %d at night and %d in a storm. Needs no coal. Connect it with power poles." % [SOLAR.day, SOLAR.night, SOLAR.storm]
	if level == 7:
		return "Makes %d power. Needs no coal. Connect it with power poles." % GEN[7]
	return "Stokers burn coal for %d power. Connect it with power poles." % GEN[level]

## Power a level makes (the coal plant's L6 solar figure is the daytime one; see SOLAR).
static func power_gen(kind: String, level: int) -> int:
	if not valid_level(kind, level):
		return 0
	var fam := family(kind)
	if fam == "power":
		return int(GEN[level])
	if fam == "wind":
		return int(WIND_GEN[level])
	return 0

static func out_mult(kind: String, level: int) -> int:
	if not valid_level(kind, level) or level < 1:
		return 0
	var fam := family(kind)
	if fam == "homes" or fam == "storage" or fam == "wind" or fam == "power":
		return 1
	return int(OUT_MULT[level])

## What a level makes in % of L1, with a full crew: OUT_MULT, but a farm by its fields and ripening, or its indoor cycle.
static func out_pct(kind: String, level: int) -> int:
	if family(kind) == "farm" and valid_level(kind, level) and level >= 1:
		return farm_day(level) * 100 / farm_day(1)
	return out_mult(kind, level) * 100

## About how much food a farm of a level grows in a day with a full crew (FARM_DAY).
static func farm_day(level: int) -> int:
	return int(FARM_DAY[clampi(level, 1, MAX_LV)])

## Fields and radius of a farm of a level (a farm without "lv", or one asked about before it stands, is L1).
static func farm_fields(level: int) -> int:
	return int(FARM_FIELDS[clampi(level, 1, MAX_LV)])

static func farm_radius(level: int) -> int:
	return int(FARM_RADIUS[clampi(level, 1, MAX_LV)])

## LV-B2 (doc 2.7): what a solar tower (power plant L6) makes right now: storm, else night, else day. `c.cold_now` is
## the Sim's is_night() and `c.storm_now` its storm, both set before the colony steps (deterministic).
static func solar_now(c) -> int:
	if bool(c.storm_now):
		return int(SOLAR.storm)
	return int(SOLAR.night) if bool(c.cold_now) else int(SOLAR.day)

## LV-B2 (doc 2.1 "Hauling at high levels"): one trip to or from a building carries CARRY_MAX x its LOAD (pallets at
## L3-L4, trucks from L5). Carts stay a ground-pile bonus (Hauling.carry_cap), as today.
static func trip(b: Dictionary) -> int:
	return Defs.CARRY_MAX * maxi(1, int(LOAD[int(b.lv)])) if b.has("lv") else Defs.CARRY_MAX

## LV-B2: goods a building holds before its workers stop (OUTPUT_CAP x LOAD, doc 2.1). Hot path: no "lv", no lookup.
static func out_cap(b: Dictionary) -> int:
	return Defs.OUTPUT_CAP * maxi(1, int(LOAD[int(b.lv)])) if b.has("lv") else Defs.OUTPUT_CAP

static func load_mult(b: Dictionary) -> int:
	var l := lv(b)
	return int(LOAD[l]) if l >= 1 and l <= MAX_LV else 1

## Wooden levels burn: L0-L1 of a wooden kind; L2 and up never (doc 1.6).
static func burns(b: Dictionary) -> bool:
	var kind := String(b.get("kind", ""))
	var l := lv(b)
	if FAMILY.has(kind) and l >= 2:
		return false
	var fk := _family_kind(family(kind), l)
	if Defs.is_level_kind(kind):
		return not bool(Defs.row_lv(kind).get("fireproof", false)) and bool(Defs.row_lv(kind).get("wood", false))
	return Defs.burns(fk if fk != "" else kind)

## Everything building `b` cost at its own level (placed there or grown step by step: the same sum); a bridge its own,
## a building without "lv" its kind's.
static func cost_of(b: Dictionary) -> Array:
	return cost(String(b.kind), int(b.lv)) if b.has("lv") else Defs.cost_of(b)

## Building `b`'s name at its own level ("Brick depot"); without "lv" its kind's.
static func name_of(b: Dictionary) -> String:
	return String(row(b).get("name", b.kind))

## The art key for a level: "homes_5", "works_4:sawmill" (the drawer adds the kind's sign / emblem).
static func look(b: Dictionary) -> String:
	var kind := String(b.get("kind", ""))
	var fam := family(kind)
	if fam == "":
		return kind
	var l := lv(b)
	if fam == "homes" or fam == "storage" or fam == "farm" or fam == "wind":
		return "%s_%d" % [fam, l]
	return "%s_%d:%s" % [fam, l, kind]

## Econ weight of one building at a level, in basis points of L1 (homes by beds, producers 2^(L-1)).
static func econ_mult_bp(kind: String, level: int) -> int:
	if not valid_level(kind, level):
		return 0
	if family(kind) == "homes":
		return int(BEDS[level]) * 10000 / int(BEDS[1])
	if level < 1:
		return 0
	return 10000 << (level - 1)

## The row a building of this kind uses at a level: the Defs row itself at the base level (so today's numbers are
## untouched), else a copy with the level's cost, size, work, workers, beds / store, power and output fields.
static func def_at(kind: String, level: int) -> Dictionary:
	if not valid_level(kind, level):
		return Defs.row_lv(kind)
	var fk := _family_kind(family(kind), level)
	if level == base_level(kind) and fk == "":
		return Defs.row_lv(kind)
	if fk == kind:
		return Defs.row_lv(kind)
	var key := "%s:%d" % [kind, level]
	if _def_c.has(key):
		return _def_c[key]
	var d: Dictionary = (Defs.row_lv(fk) if fk != "" else Defs.row_lv(kind)).duplicate(true)
	d["name"] = level_name(kind, level)
	d["size"] = size(kind, level)
	d["cost"] = cost(kind, level)
	d["build"] = work(kind, level)
	d["lv"] = level
	var fam := family(kind)
	if fam == "homes":
		d["beds"] = beds(kind, level)
		if level >= 2:
			d["wood"] = false
	elif fam == "storage":
		d["store"] = store(kind, level)
		if level >= 2:
			d["wood"] = false
	elif level >= 1:
		var c := workers(kind, level)
		if fam != "wind":
			d["cap"] = c
		if fam != "power":   # LV-B2: a plant's stoking runs on STOKERS / FUEL_PS / GEN (doc 2.7), not speed x batch
			d["speed"] = int(SPEED[level])
			d["batch"] = int(BATCH[level])
		if fam == "farm":
			d["speed"] = int(FARM_SPEED[level])
			d["batch"] = int(FARM_BATCH[level])
			d["radius"] = int(FARM_RADIUS[level])
			if level >= FARM_INDOOR:
				d["craft"] = {"ins": [], "out": "crop", "out_n": Defs.CROP_YIELD, "ticks": FARM_GROW_TICKS}
		d["out_mult"] = out_mult(kind, level)
		d["load"] = int(LOAD[level])
		if level >= 2:
			d["wood"] = false
	var pu := power_use(kind, level)
	if pu > 0:
		d["power_use"] = pu
	var pg := power_gen(kind, level)
	if pg > 0:
		d["power_gen"] = pg
	if fam == "power":
		d["stokers"] = int(STOKERS[level])
		d["cap"] = int(STOKERS[level])   # LV-B2: the stokers (L6-L7 operators) are the plant's workers
		d["fuel_ps"] = int(FUEL_PS[level])
		if level >= 6:
			d.erase("craft")
		elif d.has("craft"):   # LV-B2: fuel stays seconds of burning (GEN_FUEL_MAX unchanged); one coal lasts FUEL_PS / GEN s
			d.craft["out_n"] = int(FUEL_PS[level]) / int(GEN[level])
	_def_c[key] = d
	return d

## The row of a placed building at its current level.
static func eff(b: Dictionary) -> Dictionary:
	return def_at(String(b.get("kind", "")), lv(b))

## v0.2.4 LV-B2: the row the sim runs a placed building on. Only an "lv" key moves it off the kind's own Defs row
## (shelter, house, stone house, storage and warehouse change kind instead, D10), so every building without one,
## and so every pre-levels save, reads exactly what it read before.
static func row(b: Dictionary) -> Dictionary:
	if not b.has("lv"):
		return Defs.bdef(b.kind)
	var l := int(b.lv)
	if l < 0 or l > MAX_LV:
		return def_at(String(b.kind), l)
	var a = _row_c.get(b.kind)   # lv-port-2: housing, storage and power walk every building through here
	if a == null:
		a = []
		a.resize(MAX_LV + 1)
		_row_c[b.kind] = a
	if a[l] == null:
		a[l] = def_at(String(b.kind), l)
	return a[l]

## Work speed of a placed building in % of its L1 speed (cycle ticks x 100 / speed) and its batch (inputs and outputs
## per cycle, x), from its row (doc 2.1).
static func speed_of(d: Dictionary) -> int:
	return maxi(1, int(d.get("speed", 100)))

static func batch_of(d: Dictionary) -> int:
	return maxi(1, int(d.get("batch", 1)))

## What the next level up offers ({} at the top or for kinds without levels). "cost" is the step, not C(L).
static func next_level(kind: String, level: int) -> Dictionary:
	var to := level + 1
	if not valid_level(kind, level) or not valid_level(kind, to):
		return {}
	return {"lv": to, "name": level_name(kind, to), "cost": step_cost(kind, to), "work": step_work(kind, to),
		"tech": gate_tech(kind, to), "size": size(kind, to), "beds": beds(kind, to), "store": store(kind, to),
		"out_mult": out_mult(kind, to), "power": power_use(kind, to) - power_gen(kind, to)}

# --- Upgrades (LV-B, doc 3.3-3.6) -------------------------------------------------------------------------------
# A building upgrading carries: up (the level it is going to), up_dl / up_inc (the step's goods delivered / on the way,
# RES_COUNT long), up_prog (step work done, x100), up_by (who pays: 0 = the government, else the owning household) and,
# when its lot grew, up_from ([x, y, w, h] before). It keeps working, housing and storing at its old level until the
# step is done (doc 3.4); the kind / "lv" switch at the finish. Cancelling gives back exactly up_dl and the old lot.
# The colony lists upgrading ids in `_upg` (sorted, derived from the saved "up" keys on load).

## Does `kind` need a tower district for the step to level `to`?
static func needs_district(kind: String, to: int) -> bool:
	return to == 7 and DISTRICT_FAMILIES.has(family(kind))

## Is the middle of a w x h lot at (x, y) inside a painted tower district? No economy: nothing is painted.
static func in_district(c, x: int, y: int, w: int, h: int) -> bool:
	var econ = c.get("econ") if c != null else null
	var zoning = econ.get("zoning") if econ != null else null
	return zoning is Object and zoning.has_method("in_district") and zoning.in_district(x + w / 2, y + h / 2)

## "" if `payer` (0 = the government, else a household) may start b's step up to level `to`, else the reason shown
## (doc 3.3 order). Homes and storage change kind on the way (shelter -> house -> stone house, storage -> warehouse);
## that kind must be unlocked too.
static func can_upgrade(c, b, to: int, payer: int = 0) -> String:
	if c == null or b == null:
		return "no such building"
	var kind := String(b.get("kind", ""))
	if not has_levels(kind):
		return "this building has no levels"
	if not bool(b.get("done", false)):
		return "still being built"
	if b.has("up"):
		return "already upgrading"
	if b.has("eup"):
		return "its company is already making it bigger"
	if int(b.get("fire", 0)) > 0:
		return "it is on fire"
	var own := int(b.get("own", 0))
	if payer != own:
		return "a family owns it" if own > 0 else "only the government upgrades public buildings"
	if payer == 0 and int(b.get("eo", 0)) > 0 and not b.has("ab"):
		return COMPANY_OWNS      # rel-fix-net 3: ColonySim.company_keeps (colony.gd preloads this file); it expands itself
	var at := lv(b)
	if at >= max_level(kind):
		return "already at the top level"
	if to != at + 1:
		return "one level at a time"
	var ge := level_unlocked(c, kind, to)
	if ge != "":
		return ge
	var fk := _family_kind(family(kind), to)
	if fk != "" and fk != kind and c.get("tech") != null and not c.tech.kind_unlocked(fk):
		return "%s is still locked" % String(Defs.bdef(fk).get("name", fk))
	if needs_district(kind, to) and not in_district(c, int(b.x), int(b.y), int(b.w), int(b.h)):
		return NO_DISTRICT
	var s := size(kind, to)
	if (s.x != int(b.w) or s.y != int(b.h)) and grow_anchor(c, b, to).x < 0:
		return "no room to grow to %dx%d: %s" % [s.x, s.y, grow_error(c, b, int(b.x), int(b.y), s)]
	return ""

## "" if b's lot may grow to size s with its top-left at (ax, ay) (x may run past the seam), else why not. The
## building's own tiles are free; every new tile passes placement_error's tile rules, then the reach rule.
## Last the heroes, as a placement (rel-fix-net 4): not onto anyone's hero, nor walling one in (heroes = false: not asked).
static func grow_error(c, b: Dictionary, ax: int, ay: int, s: Vector2i, heroes: bool = true) -> String:
	var kind := String(b.kind)
	var bid := int(b.id)
	var remote := false
	for oy in s.y:
		for ox in s.x:
			var tx := ax + ox
			var ty := ay + oy
			var far: bool = Defs.tile_dist(Vector2i(posmod(tx, Defs.WORLD_W), ty), c.home) > Defs.COLONY_RADIUS
			var k := Defs.tkey(tx, ty)
			if int(c.world.blocked.get(k, 0)) == bid:
				remote = remote or far
				continue
			if far:
				var ce: String = Outp.claim_tile_error(c, kind, tx, ty)
				if ce != "":
					return ce
				remote = true
			if not Defs.is_passable(c.world.tile(tx, ty)):
				return "blocked by terrain"
			if c.world.blocked.has(k):
				return "overlaps a building"
			if not c.world.decks.is_empty() and c.world.decks.has(k):
				return "on a bridge"
			if c.civs != null and c.civs.owner_at(tx, ty) >= 0:
				return "belongs to %s" % c.civs.civ_name(c.civs.owner_at(tx, ty))
	var wx := posmod(ax, Defs.WORLD_W)
	if remote:
		var oe: String = Outp.site_reach_error(c, kind, ax, ay, s)
		if oe != "":
			return oe
	elif c._enclosed(wx, ay, s) or c._cut_off(wx, ay, s):
		return "colonists can't reach it"
	var host = c.get("port_host") if heroes else null
	return "" if host == null or not host.has_method("hero_block") else String(host.hero_block(wx, ay, s))

## Only a hero keeps b's lot from growing to level `to` now: he will move on, so a company's finished expansion waits.
static func hero_in_way(c, b: Dictionary, to: int) -> bool:
	return grow_anchor(c, b, to).x < 0 and grow_anchor(c, b, to, false).x >= 0

## Where b's lot goes at level `to` (doc 3.3): its own top-left when the size stays, else first the corner that keeps
## its road side fixed (v0.2.4 wire: a lot with more road tiles along one edge than the opposite one keeps that edge, so
## it grows away from the road), then SE, SW, NE, NW (growing toward that corner), the first that grow_error passes;
## (-1, -1) when it is boxed in. No road beside it: SE first, as before.
static func grow_anchor(c, b: Dictionary, to: int, heroes: bool = true) -> Vector2i:
	var s := size(String(b.kind), to)
	var bx := int(b.x)
	var by := int(b.y)
	var dx := s.x - int(b.w)
	var dy := s.y - int(b.h)
	if dx == 0 and dy == 0:
		return Vector2i(bx, by)
	var tries: Array = [road_offset(c, b, dx, dy)]
	for o: Vector2i in [Vector2i(0, 0), Vector2i(-dx, 0), Vector2i(0, -dy), Vector2i(-dx, -dy)]:
		if o != tries[0]:
			tries.append(o)
	for o: Vector2i in tries:
		if grow_error(c, b, bx + o.x, by + o.y, s, heroes) == "":
			return Vector2i(posmod(bx + o.x, Defs.WORLD_W), by + o.y)
	return Vector2i(-1, -1)

## v0.2.4 wire: the top-left offset that keeps b's road side fixed while it grows by dx, dy: road along the east edge
## (more than the west) = keep the east edge (-dx), along the south (more than the north) = keep the south (-dy).
## The colony's own roads only (c.is_road). (0, 0) = no road side: SE.
static func road_offset(c, b: Dictionary, dx: int, dy: int) -> Vector2i:
	if c == null or not c.has_method("is_road"):
		return Vector2i.ZERO
	var bx := int(b.x)
	var by := int(b.y)
	var w := int(b.w)
	var h := int(b.h)
	var n := 0
	var so := 0
	var we := 0
	var ea := 0
	for i in w:
		var x := posmod(bx + i, Defs.WORLD_W)
		n += int(c.is_road(x, by - 1))
		so += int(c.is_road(x, by + h))
	for j in h:
		we += int(c.is_road(posmod(bx - 1, Defs.WORLD_W), by + j))
		ea += int(c.is_road(posmod(bx + w, Defs.WORLD_W), by + j))
	return Vector2i(-dx if ea > we else 0, -dy if so > n else 0)

## The upgrade command (Commands.upgrade: id, to, by): "" and the step starts (the lot grows now, goods and builders
## follow), else the reason it was refused (nothing changed). Sandbox with instant build finishes it at once, free.
static func apply_upgrade(c, cmd: Dictionary) -> String:
	var b = c.building(int(cmd.get("id", 0))) if c != null else null
	if b == null:
		return "no such building"
	var kind := String(b.kind)
	var at := lv(b)
	var to := int(cmd.get("to", at + 1))
	var payer := int(cmd.get("by", 0))
	var e := can_upgrade(c, b, to, payer)
	if e != "":
		return e
	var s := size(kind, to)
	if s.x != int(b.w) or s.y != int(b.h):
		_grow(c, b, grow_anchor(c, b, to), s)
	b.up = to
	b.up_dl = Defs.zeros()
	b.up_inc = Defs.zeros()
	b.up_prog = 0
	b.up_by = payer
	var list: Array = c._upg
	var i := 0
	while i < list.size() and int(list[i]) < int(b.id):
		i += 1
	list.insert(i, int(b.id))
	c._event("Upgrading the %s to %s." % [level_name(kind, at).to_lower(), a_name(kind, to)])
	if c.sandbox and c.instant_build:
		finish_upgrade(c, b)
	return ""

## Stop b's upgrade (the upgrade_cancel command, or a deconstruct mid-step): haulers and builders on it stop (what
## they carry goes back to storage), exactly up_dl goes back to the payer (what doesn't fit is lost, said so), the lot
## shrinks back and the up keys go.
static func cancel_upgrade(c, b) -> void:
	if c == null or b == null or not b.has("up"):
		return
	_release_up(c, int(b.id))
	var dl: Array = b.up_dl
	var payer := {"co": int(b.get("up_by", 0)), "cl": 1}   # out of the payer's own claim: no second levy
	var back := 0
	var lost := 0
	for r in dl.size():
		var n := int(dl[r])
		if n > 0:
			var put: int = c.deposit(r, n, payer)
			back += put
			lost += n - put
	if b.has("up_from"):
		_shrink(c, b)
	_clear_up(c, b)
	c._event("Upgrade cancelled: %d goods back in storage%s." % [back, "" if lost == 0 else " (%d lost: storage full)" % lost])

## A builder's work on b's step (prod x100 units). False when the builder should stop: the step finished, the upgrade
## is gone, or the building is burning.
static func work_upgrade(c, b, prod: int) -> bool:
	if b == null or not b.has("up") or int(b.get("fire", 0)) > 0:
		return false
	b.up_prog = int(b.up_prog) + prod
	if int(b.up_prog) >= step_work(String(b.kind), int(b.up)) * 100:
		finish_upgrade(c, b)
		return false
	return true

## The step is done: the building is its new level (family kinds change kind), beds / store / name switch now.
static func finish_upgrade(c, b) -> void:
	if c == null or b == null or not b.has("up"):
		return
	_release_up(c, int(b.id))   # leftovers only (builders start once every good is in)
	var kind := String(b.kind)
	var at := lv(b)
	var to := int(b.up)
	var fk := _family_kind(family(kind), to)
	if fk != "":
		b.kind = fk
		c.set_lv(b, -1)
	else:
		c.set_lv(b, to)
	_clear_up(c, b)
	c.company_level_up(b, to)   # firm-grow: the company in it runs the bigger building from now on, whoever paid (left-fix:
	                            # a family's own step, begun before the charter, too)
	var nk := String(b.kind)
	b.progress = Defs.build_of(b) * 100
	c._beds_tick = -1
	c._bld_epoch += 1   # v024-carry: fs-perf-2's _refuge housing list rebuilds (beds / lot change with the level)
	if nk == "farm":
		c.refield(b)
	if c.port_host != null and c.port_host.transport != null and Defs.bdef(nk).has("store"):
		c.port_host.ports_restock(c)   # v0.2.3 transport: more room changes what ports may hold
	if c.cit != null:
		if nk != kind:
			c.cit.on_building_rekind(int(b.id))
		c.cit.on_building_level(int(b.id))   # level-nums: a rented store's room grows with it
	var bd := beds(nk, to)
	c._event("The %s is now %s%s." % [level_name(kind, at).to_lower(), a_name(nk, to),
		"" if bd <= 0 else " (%d beds)" % bd])

## Idle colonist `a` after the colony's own sites (doc 3.5): supply an upgrade step from storage, else build one whose
## goods are all in (max_builders of its level). True if `a` took a task. `_upg` order (ids) keeps it deterministic.
## The town's crew after the charter does the public steps first, then the homes families have paid for.
static func think_upgrade(c, a: Dictionary, cit_on: bool) -> bool:
	if cit_on and c.cit_host.crew_helps(a):
		return _think_up(c, a, cit_on, 0) or _think_up(c, a, cit_on, 1)
	return _think_up(c, a, cit_on, -1)

## side: 0 = public buildings only, 1 = families' only, -1 = all.
static func _think_up(c, a: Dictionary, cit_on: bool, side: int) -> bool:
	for id in c._upg:
		var b = c.building(int(id))
		if not _upg_open(c, a, b, cit_on, side):
			continue
		var need := step_cost(String(b.kind), int(b.up))
		var dl: Array = b.up_dl
		var inc: Array = b.up_inc
		for r in need.size():
			var rem: int = int(need[r]) - int(dl[r]) - int(inc[r])
			if rem <= 0:
				continue
			var avail: int = int(c.stock[r]) - int(c.stock_reserved[r])
			if cit_on:
				avail = mini(avail, c.cit_host.avail_up(b, r))
			if avail > 0:
				var n := mini(Defs.CARRY_MAX * maxi(1, int(LOAD[clampi(int(b.up), 1, MAX_LV)])), mini(rem, avail))   # LV-B2: x LOAD[to]
				c.stock_reserved[r] += n
				inc[r] += n
				a.task = {"k": "haul", "s": "src", "from": 0, "to": int(b.id), "r": r, "n": n, "up": true}
				return true
	for id in c._upg:
		var b = c.building(int(id))
		if not _upg_open(c, a, b, cit_on, side) or not up_supplied(b):
			continue
		if c._count_tasks("build", int(b.id)) < max_builders(int(b.up)):
			a.task = {"k": "build", "s": "go", "b": int(b.id), "up": true}
			return true
	return false

## True when every good of b's step is delivered.
static func up_supplied(b: Dictionary) -> bool:
	var need := step_cost(String(b.kind), int(b.up))
	var dl: Array = b.up_dl
	for r in need.size():
		if int(dl[r]) < int(need[r]):
			return false
	return true

static func _upg_open(c, a: Dictionary, b, cit_on: bool, side: int) -> bool:
	return b != null and b.has("up") and (side < 0 or (side == 1) == (int(b.get("own", 0)) != 0)) \
		and int(b.get("fire", 0)) <= 0 and not c._skip_unreachable(b) \
		and not (cit_on and not c.cit_host.may_site(a, b) and not c.cit_host.crew_helps(a))

## Stop every haul / build task on b's upgrade; a hauler carrying for it puts the load back in storage (as
## Colony._release_all_for; what doesn't fit stays in hand and is hauled later).
static func _release_up(c, id: int) -> void:
	for a in c.agents:
		var t: Dictionary = a.task
		if t.is_empty() or not t.has("up"):
			continue
		if int(t.get("b", 0)) != id and int(t.get("to", 0)) != id:
			continue
		var carried: bool = t.k == "haul" and t.s == "dst"
		c._release(a)
		a.wait = 0
		if carried and int(a.carry) >= 0:
			var put: int = c.deposit(int(a.carry), int(a.amt), a)
			a.amt -= put
			if a.amt <= 0:
				a.carry = -1
				a.amt = 0

static func _clear_up(c, b: Dictionary) -> void:
	for k in ["up", "up_dl", "up_inc", "up_prog", "up_by", "up_from"]:
		b.erase(k)
	c._upg.erase(int(b.id))

## The lot grows to size s at `at` (grow_anchor passed): new ground is cleared like a placement (dirt, a gatherer's
## tile dropped, roads lifted and refunded, piles moved aside) and blocked.
static func _grow(c, b: Dictionary, at: Vector2i, s: Vector2i) -> void:
	var crate0 = c.buildings[0] if not c.buildings.is_empty() else null
	var bid := int(b.id)
	b.up_from = [int(b.x), int(b.y), int(b.w), int(b.h)]
	var fresh: Array = []
	for oy in s.y:
		for ox in s.x:
			var k := Defs.tkey(at.x + ox, at.y + oy)
			if int(c.world.blocked.get(k, 0)) != bid:
				fresh.append(k)
	b.x = at.x
	b.y = at.y
	b.w = s.x
	b.h = s.y
	for k in fresh:
		var p := Defs.key_tile(k)
		c.world.set_tile(p.x, p.y, Defs.Terrain.DIRT)
		if c.reserved.has(k):
			c._drop_task_on_tile(k)
		c.world.blocked[k] = bid
	for k in fresh:
		var p := Defs.key_tile(k)
		c.unroad(p.x, p.y)   # Industry._unroad through the colony (LV-B2: Industry preloads Levels)
	c.claim_forget(b)   # lane kept-fix: the centre moved
	c._bld_epoch += 1   # rel-fix: the power graph is kept by this; a joiner builds it from the grown lot
	c._bld_changed()    # lane late-fast: the lot moved
	c._note_change(b, true, false, crate0)
	c.ground.displace(c, fresh)
	if String(b.kind) == "farm":
		c.refield(b)

## Cancel: the lot goes back to up_from; the freed ground stays cleared.
static func _shrink(c, b: Dictionary) -> void:
	var crate0 = c.buildings[0] if not c.buildings.is_empty() else null
	var f: Array = b.up_from
	var big := {"x": int(b.x), "y": int(b.y), "w": int(b.w), "h": int(b.h)}
	var keep := {}
	for oy in int(f[3]):
		for ox in int(f[2]):
			keep[Defs.tkey(int(f[0]) + ox, int(f[1]) + oy)] = true
	for k in c.footprint(b):
		if not keep.has(k):
			c.world.blocked.erase(k)
	b.x = int(f[0])
	b.y = int(f[1])
	b.w = int(f[2])
	b.h = int(f[3])
	c.claim_forget(b)   # lane kept-fix: the centre moved
	c._bld_epoch += 1   # rel-fix: the power graph is kept by this; a joiner builds it from the old lot
	c._bld_changed()    # lane late-fast: the lot moved
	c._note_change(big, false, false, crate0)
	if String(b.kind) == "farm":
		c.refield(b)
