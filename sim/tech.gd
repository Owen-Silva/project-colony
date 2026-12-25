extends RefCounted
## Stage 3 research tree (the colony holds one as `colony.tech`). Contract: sim/STAGE3_CONTRACT.md "Tech".
## Pure data + rules: no nodes, no RNG, no wall-clock. Saved through to_dict / from_dict (JSON-safe).

const Defs = preload("res://sim/defs.gd")
const Hauling = preload("res://sim/hauling.gd")

## Ordered so every node's prereqs come earlier. col = depth in the tree screen, row = lane.
const NODES := [
	{"id": "mining", "name": "Mining", "cost": 20, "req": [], "kinds": ["mine"], "rule": "", "effect": "",
		"desc": "Dig iron ore and coal from deposits with mines.", "col": 0, "row": 0},
	{"id": "fire_safety", "name": "Fire safety", "cost": 25, "req": [], "kinds": ["well"], "rule": "", "effect": "",
		"desc": "Firebreaks and lightning rods: a fire rarely spreads past the building it started in, and lightning strikes less often. Wells help colonists put out fires nearby.", "col": 0, "row": 5},
	{"id": "surveying", "name": "Surveying", "cost": 15, "req": [], "kinds": [], "rule": "", "effect": "",
		"desc": "Shows tile coordinates (yours and the cursor's) on the HUD and map; type X / Y into waypoints.", "col": 0, "row": 1},
	{"id": "work_orders", "name": "Work orders", "cost": 30, "req": [], "kinds": [], "rule": "work_orders", "effect": "",
		"desc": "Set production targets and priorities for buildings.", "col": 0, "row": 3},
	{"id": "carts", "name": "Hand carts", "cost": 20, "req": [], "kinds": [], "rule": "", "effect": "carts",
		"desc": "Haulers push hand carts and carry three times as much from the ground.", "col": 0, "row": 4},
	{"id": "smelting", "name": "Smelting", "cost": 40, "req": ["mining"], "kinds": ["smelter"], "rule": "", "effect": "",
		"desc": "Smelt iron ore with coal into iron.", "col": 1, "row": 0},
	{"id": "better_tools", "name": "Better tools", "cost": 40, "req": ["mining"], "kinds": [], "rule": "", "effect": "tools",
		"desc": "Gathering is 25% faster.", "col": 1, "row": 1},
	{"id": "roads", "name": "Roads", "cost": 40, "req": ["mining"], "kinds": [], "rule": "roads", "effect": "",
		"desc": "Build roads that everyone walks faster on.", "col": 1, "row": 2},
	{"id": "power", "name": "Power", "cost": 60, "req": ["smelting"], "kinds": ["coal_generator", "power_pole"], "rule": "", "effect": "",
		"desc": "Burn coal for power and carry it with poles.", "col": 2, "row": 0},
	{"id": "logistics", "name": "Logistics", "cost": 50, "req": ["work_orders"], "kinds": [], "rule": "logistics", "effect": "",
		"desc": "Haulers restock buildings. Unlocks a switch that gives free workers a job.", "col": 1, "row": 3},
	{"id": "civics", "name": "Civics", "cost": 100, "req": ["logistics"], "kinds": ["town_hall"], "rule": "", "effect": "",
		"desc": "Plan a Town Hall, where the camp can sign its town charter: money, taxes, wages and businesses.", "col": 2, "row": 4},
	{"id": "machining", "name": "Machining", "cost": 80, "req": ["power"], "kinds": ["machine_shop"], "rule": "", "effect": "",
		"desc": "Machine shops turn iron into parts.", "col": 3, "row": 0},
	{"id": "wind_power", "name": "Wind power", "cost": 70, "req": ["power"], "kinds": ["wind_turbine"], "rule": "", "effect": "",
		"desc": "Wind turbines make power without fuel. It follows the wind.", "col": 3, "row": 1},
	{"id": "deep_mining", "name": "Deep mining", "cost": 60, "req": ["better_tools", "smelting"], "kinds": [], "rule": "", "effect": "deep_mining",
		"desc": "Mines dig 25% faster.", "col": 2, "row": 1},
	{"id": "blast_furnace", "name": "Blast furnace", "cost": 70, "req": ["smelting"], "kinds": [], "rule": "", "effect": "blast_furnace",
		"desc": "Smelters work 25% faster.", "col": 2, "row": 2},
	{"id": "long_wires", "name": "Long wires", "cost": 50, "req": ["power"], "kinds": [], "rule": "", "effect": "long_wires",
		"desc": "Power poles reach 50% farther.", "col": 3, "row": 2},
	{"id": "maintenance", "name": "Maintenance", "cost": 60, "req": ["machining"], "kinds": [], "rule": "", "effect": "maintenance",
		"desc": "Machines wear out half as fast.", "col": 4, "row": 0},
	{"id": "big_storage", "name": "Big storage", "cost": 60, "req": ["logistics"], "kinds": [], "rule": "", "effect": "big_storage",
		"desc": "Warehouses hold 50% more.", "col": 2, "row": 3},
	# --- v0.2.1 modern military (army-modern plan 7.5), appended; never renumber or edit the rows above. Cols are
	# the plan's, pushed right where a prereq sits in the same column (the tree screen and test_stage3_tech want every
	# prereq strictly to the left). Kinds are the plan's building names; a kind no defs table has yet is still gated
	# here, so families and the government read the same kind_unlocked() answer once L3 adds the row.
	{"id": "armoury", "name": "Armoury", "cost": 40, "req": ["smelting"], "kinds": ["smithy"], "rule": "", "effect": "",
		"desc": "A smithy makes spears, swords, axes, shields and bows for the armoury. Axemen can be trained.", "col": 5, "row": 0},
	{"id": "crossbows", "name": "Crossbows", "cost": 50, "req": ["armoury"], "kinds": [], "rule": "", "effect": "",
		"desc": "The smithy makes crossbows, and crossbowmen can be trained.", "col": 6, "row": 0},
	{"id": "saltpeter", "name": "Saltpeter", "cost": 50, "req": ["mining"], "kinds": ["saltpeter_works", "nitre_bed"], "rule": "", "effect": "",
		"desc": "Dig saltpeter from deposits with saltpeter works, or grow it slowly in a nitre bed.", "col": 5, "row": 1},
	{"id": "gunpowder", "name": "Gunpowder", "cost": 80, "req": ["saltpeter", "smelting"], "kinds": ["powder_mill"], "rule": "", "effect": "",
		"desc": "A powder mill grinds saltpeter and coal into gunpowder.", "col": 6, "row": 1},
	{"id": "firearms", "name": "Firearms", "cost": 100, "req": ["gunpowder", "machining"], "kinds": ["arsenal"], "rule": "", "effect": "",
		"desc": "An arsenal makes muskets, pistols and grenades. Riflemen, dragoons and grenadiers can be trained. The gunpowder era begins.", "col": 7, "row": 1},
	{"id": "rifling", "name": "Rifling", "cost": 160, "req": ["firearms"], "kinds": [], "rule": "", "effect": "",
		"desc": "The arsenal makes rifles, and riflers can be trained.", "col": 8, "row": 1},
	{"id": "cannon", "name": "Cannon", "cost": 160, "req": ["firearms", "blast_furnace"], "kinds": [], "rule": "", "effect": "",
		"desc": "The arsenal casts cannon and mortars.", "col": 8, "row": 2},
	{"id": "steelmaking", "name": "Steelmaking", "cost": 200, "req": ["blast_furnace", "power"], "kinds": ["steel_mill"], "rule": "", "effect": "",
		"desc": "A steel mill turns iron and coal into steel.", "col": 7, "row": 3},
	{"id": "oil", "name": "Oil", "cost": 160, "req": ["deep_mining"], "kinds": ["oil_pump", "refinery"], "rule": "", "effect": "",
		"desc": "Pump oil from deposits and refine it into fuel.", "col": 7, "row": 4},
	{"id": "combustion", "name": "Combustion", "cost": 240, "req": ["oil", "machining"], "kinds": ["engine_works"], "rule": "", "effect": "",
		"desc": "Engine works build engines from steel and parts.", "col": 8, "row": 4},
	{"id": "fortification", "name": "Fortification", "cost": 180, "req": ["steelmaking"], "kinds": ["concrete_wall", "bunker", "mg_nest", "at_gun"], "rule": "", "effect": "",
		"desc": "Concrete walls, bunkers, machine-gun nests and anti-tank guns. Stone walls can be upgraded to concrete.", "col": 8, "row": 3},
	{"id": "automatic_weapons", "name": "Automatic weapons", "cost": 260, "req": ["rifling", "steelmaking"], "kinds": ["arms_factory"], "rule": "", "effect": "",
		"desc": "An arms factory makes assault rifles, machine guns and sniper rifles. Troopers, machine gunners and snipers can be trained. The modern era begins.", "col": 9, "row": 1},
	{"id": "explosives", "name": "Explosives", "cost": 210, "req": ["cannon", "steelmaking"], "kinds": ["landmine"], "rule": "", "effect": "",
		"desc": "Explosives for arms factory weapons and landmines.", "col": 9, "row": 2},
	{"id": "motor_vehicles", "name": "Motor vehicles", "cost": 290, "req": ["combustion", "steelmaking"], "kinds": ["vehicle_factory", "vehicle_depot"], "rule": "", "effect": "",
		"desc": "A vehicle factory builds armored cars and APCs, and a vehicle depot crews, fuels and repairs them. The modern era begins.", "col": 9, "row": 4},
	{"id": "armour", "name": "Armour", "cost": 260, "req": ["motor_vehicles", "explosives"], "kinds": [], "rule": "", "effect": "",
		"desc": "The vehicle factory builds light tanks and self-propelled artillery.", "col": 10, "row": 2},
	{"id": "heavy_armour", "name": "Heavy armour", "cost": 300, "req": ["armour"], "kinds": [], "rule": "", "effect": "",
		"desc": "The vehicle factory builds heavy tanks.", "col": 11, "row": 2},
]

## v0.2.1 jobs (lane v021-J3a, jobs-plan 7 + 4.2): schools, university, clinic. A SEPARATE appended block, not rows
## of NODES: NODES (its 34 rows, ids, costs, order) stays exactly as it was. These exist only while the jobs system is
## on (jobs_switch_on(), called by citizens.jobs_switch_on / its load): with jobs off they are unknown to every rule
## (refused, never available, never listed, never saved), so jobs-off hashes and fixtures stay byte-identical.
## Writing is cheap with no prereq so a fresh colony can always reach a school (plan 4.2: the landing brings
## schooled adults, Writing -> School -> research huts' schooled staff).
const JOBS_NODES := [
	{"id": "writing", "name": "Writing", "cost": 25, "req": [], "kinds": ["school"], "rule": "", "effect": "",
		"desc": "Schools: teachers give children and adults a school certificate, which skilled jobs ask for.", "col": 0, "row": 6},
	{"id": "medicine", "name": "Medicine", "cost": 40, "req": ["writing"], "kinds": ["clinic"], "rule": "", "effect": "",
		"desc": "Clinics: nurses heal the hurt faster and save some from dying; a doctor doubles it.", "col": 1, "row": 6},
	{"id": "higher_learning", "name": "Higher learning", "cost": 70, "req": ["writing", "logistics"], "kinds": ["university"], "rule": "", "effect": "",
		"desc": "Universities: lecturers teach Medicine, Science and Engineering degrees.", "col": 2, "row": 6},
]

## v0.2.3 transport (sim/transport/API.md 8, DT.TECH_TRANSPORT; tests/test_transport_hooks.gd checks they match): docks,
## harbours, airports. A SEPARATE appended block like JOBS_NODES: NODES stays exactly as it was, and these ids are saved
## only once researched, so every older (non-sandbox) save and hash is unchanged. Always known (no switch).
## unlock_all(true) opens them too (navy-n14 and v0.2.4 LV-CIT both made this change: the sandbox, dev city, bench and
## /unlock_tech all get docks, harbours, airports; sandbox-town fixtures moved then); unlock_all() (the v0.2.0 tree)
## still leaves them shut. Grid: row 5.
const TRANSPORT_NODES := [
	{"id": "boatbuilding", "name": "Boatbuilding", "cost": 60, "req": ["carts", "logistics"], "kinds": ["dock"], "rule": "", "effect": "",
		"desc": "Docks on any shore and river barges: carry goods and people dock to dock, and use the far bank.", "col": 2, "row": 5},
	{"id": "seafaring", "name": "Seafaring", "cost": 140, "req": ["boatbuilding", "smelting"], "kinds": ["harbour"], "rule": "", "effect": "",
		"desc": "Harbours and cargo ships: big loads over the open sea, trade by sea, colonists arriving by ship.", "col": 3, "row": 5},
	{"id": "aviation", "name": "Aviation", "cost": 300, "req": ["combustion", "machining"], "kinds": ["airport"], "rule": "", "effect": "",
		"desc": "Planes fly bread, wool, cloth and parts between your airports. They burn fuel.", "col": 9, "row": 5},
]

## Navy/air N1 (navy-air-plan-1216 s3): warships and warplanes. Another SEPARATE appended block, like TRANSPORT_NODES:
## NODES stays exactly as it was and these ids are saved only once researched; unlock_all(true) opens them too since
## navy-n14 (the sandbox and /unlock_tech all reach warships and warplanes). Always known. `aviation` (TRANSPORT_NODES) is reused for planes, not
## re-added. Gates follow the transport rows ships and planes are recruited at (N5): Naval yards needs Boatbuilding
## (docks), Heavy shipbuilding needs Seafaring (harbours), Radar and AA needs Aviation (airports). Kinds (N4): the
## coastal gun on Naval yards, the AA gun and radar post on Radar and AA (BUILDINGS_ARMY rows, Walls pieces 10-12). Rules read by N4/N5: "naval_yards" (patrol boat, landing craft), "destroyer",
## "air_combat" (fighter, bomber, AA). Grid: row 5 after aviation, row 6 under it.
const NAVY_NODES := [
	{"id": "naval_yards", "name": "Naval yards", "cost": 240, "req": ["boatbuilding", "steelmaking", "combustion"], "kinds": ["coastal_gun"],
		"rule": "naval_yards", "effect": "",
		"desc": "Warships: patrol boats and landing craft, built and refuelled at your docks. Also the coastal gun.", "col": 10, "row": 5},
	{"id": "shipbuilding_heavy", "name": "Heavy shipbuilding", "cost": 300, "req": ["naval_yards", "seafaring", "explosives"], "kinds": [],
		"rule": "destroyer", "effect": "",
		"desc": "Destroyers: big guns that shell the shore and shoot down planes. Built at harbours.", "col": 11, "row": 5},
	{"id": "radar_aa", "name": "Radar and AA", "cost": 280, "req": ["aviation", "power"], "kinds": ["aa_gun", "radar_post"],
		"rule": "air_combat", "effect": "",
		"desc": "Warplanes: scouts, fighters, bombers and air transports, flown from your airports. Also AA guns and radar.", "col": 10, "row": 6},
]
## v0.2.4 LV-A (building-levels 2.9): the building-level research. A SEPARATE appended block like JOBS_NODES: NODES
## stays exactly as it was. Live only while `levels_on` (lane LV-B switches it on with the Upgrade flow); while off
## these ids are unknown to every rule (refused, never available, never listed, never in unlock_all, never saved), so
## every hash, save and fixture is unchanged. Steelmaking (v0.2.1, NODES) is reused, so nine are new. "level" = the
## building level the node opens (0 = none), "stage" = the game stage it belongs to (3 if absent; stage_open()).
const LEVELS_NODES := [
	{"id": "brickmaking", "name": "Brickmaking", "cost": 60, "req": ["mining"], "kinds": ["kiln"], "rule": "", "effect": "",
		"level": 3, "stage": 3, "desc": "Kilns fire bricks; level 3 buildings: brick townhouses, depots, powered workshops.", "col": 1, "row": 4},
	{"id": "cement", "name": "Cement", "cost": 150, "req": ["brickmaking"], "kinds": ["cement_works"], "rule": "", "effect": "",
		"level": 0, "stage": 4, "desc": "Cement works burn stone and coal into concrete. Building one takes bricks (a kiln makes them).", "col": 3, "row": 4},
	{"id": "glassmaking", "name": "Glassmaking", "cost": 150, "req": ["brickmaking"], "kinds": ["glassworks"], "rule": "", "effect": "",
		"level": 0, "stage": 4, "desc": "Glassworks melt stone and coal into glass. Building one takes bricks (a kiln makes them).", "col": 4, "row": 5},
	{"id": "electronics", "name": "Electronics", "cost": 600, "req": ["machining", "glassmaking"], "kinds": ["electronics_plant"], "rule": "", "effect": "",
		"level": 0, "stage": 6, "desc": "Your town builds Electronics plants itself. They make electronics from parts and glass, and need power. Building one takes concrete (a cement works makes it) and glass (a glassworks does).", "col": 5, "row": 4},
	{"id": "reinforced_concrete", "name": "Reinforced concrete", "cost": 250, "req": ["steelmaking", "cement"], "kinds": [], "rule": "", "effect": "",
		"level": 4, "stage": 4, "desc": "Level 4 buildings: apartment blocks, distribution centres, factories, greenhouses.", "col": 8, "row": 5},
	{"id": "high_rise", "name": "High-rise construction", "cost": 400, "req": ["reinforced_concrete", "glassmaking"], "kinds": [], "rule": "", "effect": "",
		"level": 5, "stage": 4, "desc": "Level 5 buildings: high-rises, automated warehouses, large factories.", "col": 9, "row": 3},
	{"id": "skyscrapers", "name": "Skyscrapers", "cost": 1000, "req": ["high_rise", "electronics"], "kinds": [], "rule": "", "effect": "",
		"level": 6, "stage": 6, "desc": "Level 6 buildings: glass skyscrapers, logistics hubs, automated plants, solar towers.", "col": 10, "row": 3},
	{"id": "space_alloys", "name": "Space alloys", "cost": 2000, "req": ["steelmaking", "electronics"], "kinds": ["alloy_foundry"], "rule": "", "effect": "",
		"level": 0, "stage": 8, "desc": "Your town builds Alloy foundries itself. They make space alloy from steel and parts, and need a lot of power. Building one takes concrete (a cement works makes it) and electronics (an electronics plant does).", "col": 10, "row": 4},
	{"id": "arcologies", "name": "Arcologies", "cost": 3000, "req": ["skyscrapers", "space_alloys"], "kinds": [], "rule": "", "effect": "",
		"level": 7, "stage": 8, "desc": "Level 7 buildings: megatowers, megahubs, fusion reactors.", "col": 11, "row": 3},
]
## SPACE pad: rockets. Another SEPARATE appended block, last, so every older index stays. Known with the levels research,
## saved only once researched or started. unlock_all never writes them (a sandbox town's save keeps its `done` list as it
## was): in a sandbox they count as researched as soon as Space alloys is (_space_free).
const SPACE_NODES := [
	{"id": "rocketry", "name": "Rocketry", "cost": 1500, "req": ["aviation", "electronics"], "kinds": ["launch_pad", "sky_launcher"], "rule": "", "effect": "",
		"level": 0, "stage": 8, "desc": "Launch pads: a big concrete pad with a tower, where a crew can put a rocket together. The rocket needs Space flight too. And sky launchers, which shoot at ships in orbit.", "col": 10, "row": 7},
	{"id": "space_flight", "name": "Space flight", "cost": 2500, "req": ["rocketry", "space_alloys"], "kinds": [], "rule": "", "effect": "",
		"level": 0, "stage": 8, "desc": "Rockets: a crew builds one on a launch pad from alloy, steel, electronics and engines, then fuels it.", "col": 11, "row": 4},
]
## The highest stage whose nodes may be researched outside a sandbox (stage 4 also needs the charter). Each stage
## integration bumps it (building-levels 2.9).
const STAGE_OPEN_MAX := 4
## Space open (Owen 12-23): the way to the first rocket. These cards sit on the pages of stages 6 and 8 but open with the
## charter, like stage 4 (open_stage). This list is the ONE place that says so. Their stages stay shut, so Skyscrapers
## (level 6 buildings) and Arcologies (level 7) still wait.
const LATE_OPEN := ["electronics", "space_alloys", "rocketry", "space_flight"]

## v0.2.1: the first BASE_NODE_COUNT rows are the v0.2.0 tree (ids, costs, reqs frozen). unlock_all() unlocks only
## these unless asked for the modern tree too (the sandbox, /unlock_tech all and bench ask: all 34).
const BASE_NODE_COUNT := 18
## Era (army-modern plan 3.1): derived from researched nodes on every call, never saved or cached. Both lockstep
## peers read the same `done`, so they agree.
const ERA_1_NODES := ["firearms"]
const ERA_2_NODES := ["automatic_weapons", "motor_vehicles", "naval_yards", "shipbuilding_heavy"]   # N1 appends the navy pair

const EFFECT_PCT := {
	"tools": Defs.TOOLS_PCT, "deep_mining": Defs.DEEP_MINING_PCT, "blast_furnace": Defs.BLAST_FURNACE_PCT,
	"long_wires": Defs.LONG_WIRES_PCT, "big_storage": Defs.BIG_STORAGE_PCT,
	"maintenance": 200,   # wear builds at 100/200 = half speed
	"carts": Hauling.CART_PCT,   # lane hauling: carry per trip off the ground (sim/hauling.gd carry_cap)
}

var done: Dictionary = {}       # id -> true (researched); read it through unlocked(id)
var current: String = ""        # "" = no project
var points: Dictionary = {}     # id -> int banked, kept when you switch away
var queue: Array = []           # ids, researched in order once their prereqs are met

var _idx: Dictionary = {}       # id -> index in NODES (not saved); JOBS_NODES follow at NODES.size() + j, then TRANSPORT_NODES, then NAVY_NODES, then LEVELS_NODES
var jobs_on := false            # v0.2.1 J3a: JOBS_NODES live (derived from citizens.jobs_on; never saved here)
var levels_on := false          # v0.2.4 LV-A: LEVELS_NODES live (set by lane LV-B's host; never saved here)
var chartered := false          # v0.2.4 LV-A: stage 4 open (the host mirrors the charter; never saved here)
var _lv0 := NODES.size() + JOBS_NODES.size() + TRANSPORT_NODES.size() + NAVY_NODES.size()   # _idx of the first LEVELS_NODES row (after navy: merge lv-port)
var sandbox := false            # v0.2.4 LV-A: every stage open (the host mirrors the sandbox; never saved here)

func _init() -> void:
	for i in NODES.size():
		_idx[NODES[i].id] = i
	for j in JOBS_NODES.size():
		_idx[JOBS_NODES[j].id] = NODES.size() + j
	for k in TRANSPORT_NODES.size():
		_idx[TRANSPORT_NODES[k].id] = NODES.size() + JOBS_NODES.size() + k
	for k in NAVY_NODES.size():
		_idx[NAVY_NODES[k].id] = NODES.size() + JOBS_NODES.size() + TRANSPORT_NODES.size() + k
	# merge lv-port: main's NAVY_NODES keep their shipped index; levels' LEVELS_NODES follow them (_lv0 counts navy)
	for m in LEVELS_NODES.size():
		_idx[LEVELS_NODES[m].id] = _lv0 + m
	for q in SPACE_NODES.size():
		_idx[SPACE_NODES[q].id] = _lv0 + LEVELS_NODES.size() + q


func node(id: String) -> Dictionary:
	if not _idx.has(id):
		return {}
	var i: int = _idx[id]
	if i < NODES.size():
		return NODES[i]
	if i < NODES.size() + JOBS_NODES.size():
		return JOBS_NODES[i - NODES.size()]
	if i < NODES.size() + JOBS_NODES.size() + TRANSPORT_NODES.size():
		return TRANSPORT_NODES[i - NODES.size() - JOBS_NODES.size()]
	if i < _lv0:   # merge lv-port: main's NAVY_NODES sit between TRANSPORT_NODES and levels' LEVELS_NODES
		return NAVY_NODES[i - NODES.size() - JOBS_NODES.size() - TRANSPORT_NODES.size()]
	if i >= _lv0 + LEVELS_NODES.size():
		return SPACE_NODES[i - _lv0 - LEVELS_NODES.size()]
	return LEVELS_NODES[i - _lv0]

## v0.2.4 LV-A: LEVELS_NODES live for good (lane LV-B). Idempotent.
func levels_switch_on() -> void:
	levels_on = true

## v0.2.1 J3a: the jobs system is on for good (citizens.jobs_switch_on and its load call this). Idempotent.
func jobs_switch_on() -> void:
	jobs_on = true

## Every node the tree screen should list: NODES, plus JOBS_NODES while the jobs system is on, plus the v0.2.3
## TRANSPORT_NODES, then the navy/air N1 NAVY_NODES. Allocates (UI only).
func nodes() -> Array:
	# merge lv-port: main's NAVY_NODES after TRANSPORT_NODES, then levels' LEVELS_NODES while levels_on
	var out: Array = NODES + TRANSPORT_NODES + NAVY_NODES if not jobs_on else NODES + JOBS_NODES + TRANSPORT_NODES + NAVY_NODES
	if levels_on:
		out += LEVELS_NODES
		out += SPACE_NODES
	return out

## Known to the rules: a NODES, TRANSPORT_NODES or NAVY_NODES id, or a JOBS_NODES id while the jobs system is on.
func _known(id: String) -> bool:
	if not _idx.has(id):
		return false
	var i: int = _idx[id]
	if i >= _lv0:
		return levels_on
	return i < NODES.size() or i >= NODES.size() + JOBS_NODES.size() or jobs_on

func cost(id: String) -> int:
	return int(node(id).get("cost", 0))

func name_of(id: String) -> String:
	return String(node(id).get("name", id))

## The name on a tech's card, whichever list the card is in, without a colony's research (its id when no list has it).
static func title_of(id: String) -> String:
	for l: Array in [NODES, JOBS_NODES, TRANSPORT_NODES, NAVY_NODES, LEVELS_NODES, SPACE_NODES]:
		for d in l:
			if String(d.id) == id:
				return String(d.name)
	return id

func unlocked(id: String) -> bool:
	return done.has(id) or _space_free(id)

## SPACE pad: a rocket node is open without research in a sandbox where Space alloys is (derived, never saved).
func _space_free(id: String) -> bool:
	return sandbox and levels_on and int(_idx.get(id, 0)) >= _lv0 + LEVELS_NODES.size() and done.has("space_alloys")

## v0.2.1: the name recipe gates read (a `crafts` row's "tech", e.g. RIFLE needs "rifling"); same as unlocked(id).
func has(id: String) -> bool:
	return unlocked(id)

## 0 = muscle (base tree), 1 = gunpowder (firearms), 2 = modern (automatic_weapons or motor_vehicles).
func era() -> int:
	for id in ERA_2_NODES:
		if done.has(id):
			return 2
	for id in ERA_1_NODES:
		if done.has(id):
			return 1
	return 0

## era() of a colony (reads colony.tech); 0 for a null colony or one without a tree.
static func era_of(colony) -> int:
	if colony == null:
		return 0
	var t = colony.get("tech")
	return 0 if t == null else int(t.era())

func available(id: String) -> bool:
	return _known(id) and not unlocked(id) and _missing_req(id) == "" and _stage_ok(id)

## v0.2.4 LV-A (building-levels 2.9): the building level a node opens (0 = none) and its stage (3 if absent).
func node_level(id: String) -> int:
	return int(node(id).get("level", 0))

func node_stage(id: String) -> int:
	return int(node(id).get("stage", 3))

## The stage a node opens with: its own, or the charter's for the LATE_OPEN cards. Every gate asks this; node_stage only
## says which page a card is on.
func open_stage(id: String) -> int:
	return 4 if LATE_OPEN.has(id) else node_stage(id)

## May this node be researched as far as stages go (its own needs are a separate matter)?
func node_open(id: String) -> bool:
	return stage_open(open_stage(id))

## Stage 3 always; 4 once chartered; 5..8 only up to STAGE_OPEN_MAX; everything in a sandbox.
func stage_open(stage: int) -> bool:
	if stage <= 3 or sandbox:
		return true
	if stage > STAGE_OPEN_MAX:
		return false
	return stage != 4 or chartered

## Why a stage that is not open is shut, for the player (rel-fix: stage 4 is the town charter).
static func stage_need(stage: int) -> String:
	return "needs the town charter (Town Hall)" if stage == 4 else "not in the game yet"

## L0-L2 always; L3+ once the LEVELS_NODES node with that level is researched (needs levels_on).
func level_unlocked(lv: int) -> bool:
	if lv <= 2:
		return true
	for n in LEVELS_NODES:
		if int(n.level) == lv:
			return levels_on and done.has(String(n.id))
	return false

## Only LEVELS_NODES carry a stage today; every other node is stage 3 (open), checked without a lookup.
func _stage_ok(id: String) -> bool:
	var i: int = int(_idx.get(id, 0))
	return i < _lv0 or node_open(id)

func progress(id: String) -> int:
	return int(points.get(id, 0))

func kind_unlocked(kind: String) -> bool:
	if not Defs.BUILDINGS_S3.has(kind):
		return _kind_unlocked_v021(kind)
	var tech_id: String = Defs.BUILDINGS_S3[kind].get("tech", "")
	if tech_id == "":
		return true
	for n in NODES:
		if n.kinds.has(kind):
			return done.has(n.id)
	return done.has(tech_id)

## v0.2.1, one gate for public and family builders (non-stage-3 kinds; stage 3 rows keep the v0.2.0 path above):
## a node's "kinds" wins, then a BUILDINGS_ARMY row's "tech"; anything else (stage 1-2 kinds) stays open. The plan's
## new kinds (smithy, arsenal, ...) are listed by string name on their node, so they are gated even before defs has them.
func _kind_unlocked_v021(kind: String) -> bool:
	if Defs.BUILDINGS_BRIDGE.has(kind):   # v0.2.2 bridges: wood always, stone with Roads, steel with Steelmaking
		var bt: String = String(Defs.BUILDINGS_BRIDGE[kind].get("tech", ""))
		return bt == "" or done.has(bt)
	if Defs.BUILDINGS_JOBS.has(kind):   # J3a: school / university / clinic, only with the jobs system on
		return jobs_on and done.has(String(Defs.BUILDINGS_JOBS[kind].tech))
	if Defs.BUILDINGS_OUTPOST.has(kind):   # v0.2.3 outposts: its row's tech (Logistics, Owen 12-16); no node lists it
		var ot: String = String(Defs.BUILDINGS_OUTPOST[kind].get("tech", ""))
		return ot == "" or done.has(ot)
	if Defs.is_level_kind(kind):        # v0.2.4 LV-A: kiln .. alloy_foundry, only with the levels research live
		for n in LEVELS_NODES:
			if n.kinds.has(kind):
				return levels_on and done.has(n.id)
		return false
	if Defs.BUILDINGS_SPACE.has(kind):   # SPACE pad
		return unlocked(String(Defs.BUILDINGS_SPACE[kind].tech))
	if Defs.is_transport_kind(kind):    # v0.2.3 transport: dock / harbour / airport
		for n in TRANSPORT_NODES:
			if n.kinds.has(kind):
				return done.has(n.id)
		return false
	for n in NODES:
		if n.kinds.has(kind):
			return done.has(n.id)
	if Defs.BUILDINGS_ARMY.has(kind):
		var at: String = String(Defs.BUILDINGS_ARMY[kind].get("tech", ""))
		return at == "" or unlocked(at)
	return true

func rule_unlocked(rule: String) -> bool:
	for n in NODES:
		if n.rule == rule:
			return done.has(n.id)
	for n in NAVY_NODES:   # N1: rules no NODES row uses ("naval_yards", "destroyer", "air_combat"), so NODES wins as before
		if n.rule == rule:
			return done.has(n.id)
	return false

func bonus_pct(effect: String) -> int:
	for n in NODES:
		if n.effect == effect and effect != "":
			return int(EFFECT_PCT.get(effect, 100)) if done.has(n.id) else 100
	return 100

## "" = ok, else the reason. id "" stops research (banked points stay).
func set_current(id: String) -> String:
	if id == "":
		current = ""
		return ""
	var why := _refuse(id)
	if why != "":
		return why
	var missing := _missing_req(id)
	if missing != "":
		return "needs %s" % name_of(missing)
	current = id
	queue.erase(id)
	return ""

## Queues id after any missing prereqs (deepest first). Starts research if nothing is current.
func queue_add(id: String) -> String:
	var why := _refuse(id)
	if why != "":
		return why
	_queue_with_prereqs(id)
	if current == "":
		current = _pop_queue()
	return ""

func queue_remove(id: String) -> void:
	queue.erase(id)

func queue_clear() -> void:
	queue.clear()

## Adds research points to the current project. Returns the ids finished (in order; can be several).
## Points with no current project, or overflow with nothing left to research, are lost.
func add_points(n: int) -> Array:
	var finished: Array = []
	if current == "" or n <= 0:
		return finished
	points[current] = progress(current) + n
	while current != "" and progress(current) >= cost(current):
		var over := progress(current) - cost(current)
		var id := current
		points.erase(id)
		done[id] = true
		finished.append(id)
		current = _pop_queue()
		if current != "" and over > 0:
			points[current] = progress(current) + over
	return finished

## Cheat: researched at once; the next queued project takes over if it was current.
func unlock(id: String) -> void:
	if not _known(id):
		return
	done[id] = true
	points.erase(id)
	queue.erase(id)
	if current == id:
		current = _pop_queue()

## modern false (the default) = the v0.2.0 tree only. true = the modern nodes as well: the sandbox, /unlock_tech all
## and bench pass true since v0.2.1 (sandbox hashes changed then; the xplat TOWN fixture was re-recorded).
## navy-n14: true also opens TRANSPORT_NODES (docks, harbours, airports) and NAVY_NODES (warships, warplanes); before,
## "/sandbox on" and "/unlock_tech all" left the dock "locked: research Boatbuilding first".
func unlock_all(modern: bool = false) -> void:
	for i in (NODES.size() if modern else BASE_NODE_COUNT):
		var n: Dictionary = NODES[i]
		done[n.id] = true
	if modern and jobs_on:   # J3a: the jobs nodes join "all" only while the jobs system is on
		for n in JOBS_NODES:
			done[n.id] = true
	if modern:   # navy-n14 + v0.2.4 LV-CIT (merge lv-port: both sides): transport and navy nodes join "all"
		for n in TRANSPORT_NODES:
			done[n.id] = true
		for n in NAVY_NODES:
			done[n.id] = true
	if modern and levels_on:   # v0.2.4 LV-A: open stages only, every stage in a sandbox (/unlockall, section 9 G)
		for n in LEVELS_NODES:
			if stage_open(int(n.stage)):   # by its own stage: /unlock_tech all gives what it always gave, LATE_OPEN is earned
				done[n.id] = true
	current = ""
	points.clear()
	queue.clear()

## How many of the v0.2.0 tree's BASE_NODE_COUNT nodes are researched (QA "complete": the modern nodes are optional).
func base_done() -> int:
	var n := 0
	for i in BASE_NODE_COUNT:
		n += int(done.has(String(NODES[i].id)))
	return n

func to_dict() -> Dictionary:
	var d_done: Array = []
	var d_points: Array = []
	for n in NODES:
		if done.has(n.id):
			d_done.append(n.id)
		if progress(n.id) > 0:
			d_points.append([n.id, progress(n.id)])
	for n in JOBS_NODES:   # J3a: never present with jobs off (nothing can research them), so off saves are unchanged
		if done.has(n.id):
			d_done.append(n.id)
		if progress(n.id) > 0:
			d_points.append([n.id, progress(n.id)])
	for n in TRANSPORT_NODES:   # v0.2.3: present only once researched / started, so older saves are unchanged
		if done.has(n.id):
			d_done.append(n.id)
		if progress(n.id) > 0:
			d_points.append([n.id, progress(n.id)])
	for n in NAVY_NODES:   # N1: same rule, present only once researched / started
		if done.has(n.id):
			d_done.append(n.id)
		if progress(n.id) > 0:
			d_points.append([n.id, progress(n.id)])
	for n in LEVELS_NODES:   # v0.2.4 LV-A: never present with levels off (nothing can research them)
		if done.has(n.id):
			d_done.append(n.id)
		if progress(n.id) > 0:
			d_points.append([n.id, progress(n.id)])
	for n in SPACE_NODES:   # SPACE pad: same rule, present only once researched / started
		if done.has(n.id):
			d_done.append(n.id)
		if progress(n.id) > 0:
			d_points.append([n.id, progress(n.id)])
	return {"done": d_done, "current": current, "points": d_points, "queue": queue.duplicate()}

## Tolerates {} or missing keys (fresh tree) and drops unknown ids.
func from_dict(d: Dictionary) -> void:
	done = {}
	points = {}
	queue = []
	current = ""
	for id in d.get("done", []):
		if _idx.has(String(id)):
			done[String(id)] = true
	for pair in d.get("points", []):
		if pair is Array and pair.size() == 2 and _idx.has(String(pair[0])) and int(pair[1]) > 0:
			points[String(pair[0])] = int(pair[1])
	var cur: String = String(d.get("current", ""))
	if _idx.has(cur) and not done.has(cur):
		current = cur
	for id in d.get("queue", []):
		var s := String(id)
		if _idx.has(s) and not done.has(s) and s != current and not queue.has(s):
			queue.append(s)

# --- internals -------------------------------------------------------------------------------

func _refuse(id: String) -> String:
	if not _known(id):
		return "unknown"
	if unlocked(id):
		return "already researched"
	if not _stage_ok(id):
		return stage_need(open_stage(id))
	return ""

## First prereq of id that isn't researched ("" = none).
func _missing_req(id: String) -> String:
	for r in node(id).get("req", []):
		if not unlocked(r):
			return r
	return ""

func _queue_with_prereqs(id: String) -> void:
	if unlocked(id) or id == current or queue.has(id):
		return
	for r in node(id).req:
		_queue_with_prereqs(r)
	queue.append(id)

## Removes and returns the first queued id whose prereqs are met; blocked entries stay queued.
func _pop_queue() -> String:
	for i in queue.size():
		var id: String = queue[i]
		if available(id):
			queue.remove_at(i)
			return id
	return ""
