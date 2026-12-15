extends RefCounted
## v0.2.4 LV-A: building levels (research/building-levels.md sections 1-3, 8). Static and pure: integers only, no RNG,
## no clock (tests/test_levels.gd scans this file). NOT live yet: nothing in the sim calls Levels until lane LV-B, so the
## game plays exactly as before. Costs are RES_COUNT_LV (27) long; the five level goods (22-26) join RES_COUNT in LV-B.
##
## A building's level is b.get("lv", base_level(kind)): saves written before levels have no "lv" and load at their
## kind's base level (shelter 0, house 1, stone house 2, ...), so an old save is unchanged.

const Defs = preload("res://sim/defs.gd")
const R = Defs.Res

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
			return "research %s first" % g
		if not tech.unlocked(g):
			var st: int = tech.node_stage(g)
			if not tech.stage_open(st):
				return "needs stage %d" % st
			return "research %s first" % tech.name_of(g)
	return ""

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
	return int(Defs.row_lv(kind).get("power_use", 0)) + int(EXTRA_POWER[level])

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
		d["speed"] = int(SPEED[level])
		d["batch"] = int(BATCH[level])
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
		d["fuel_ps"] = int(FUEL_PS[level])
		if level >= 6:
			d.erase("craft")
	_def_c[key] = d
	return d

## The row of a placed building at its current level.
static func eff(b: Dictionary) -> Dictionary:
	return def_at(String(b.get("kind", "")), lv(b))

## What the next level up offers ({} at the top or for kinds without levels). "cost" is the step, not C(L).
static func next_level(kind: String, level: int) -> Dictionary:
	var to := level + 1
	if not valid_level(kind, level) or not valid_level(kind, to):
		return {}
	return {"lv": to, "name": level_name(kind, to), "cost": step_cost(kind, to), "work": step_work(kind, to),
		"tech": gate_tech(kind, to), "size": size(kind, to), "beds": beds(kind, to), "store": store(kind, to),
		"out_mult": out_mult(kind, to), "power": power_use(kind, to) - power_gen(kind, to)}

## Upgrades go live in lane LV-B (sim/colony.gd sites, "up" tasks, the sim.gd dispatch).
static func apply_upgrade(_colony, _b: Dictionary, _to: int) -> String:
	return "not live yet"
