extends RefCounted
## v0.2.2 transport data (lane v022-tr-core): building rows, vessel table, tech node rows, light goods. Data only.
## Lane D wires these in: Defs.bdef falls back to BUILDINGS_TRANSPORT, sim/tech.gd appends TECH_TRANSPORT, placement
## uses "shore" / "open_water" / "runway". All numbers are plan 2.1 / 2.2 first guesses (research/transport-plan.md).

const Defs = preload("res://sim/defs.gd")
const R = Defs.Res

# --- Ports --------------------------------------------------------------------------------------------------------
const P_DOCK := 1
const P_HARBOUR := 2
const P_AIRPORT := 3
const PORT_NAMES := {P_DOCK: "Dock", P_HARBOUR: "Harbour", P_AIRPORT: "Airport"}
const PORT_OF_BUILDING := {"dock": P_DOCK, "harbour": P_HARBOUR, "airport": P_AIRPORT}
const PORT_BUF := {P_DOCK: 400, P_HARBOUR: 1500, P_AIRPORT: 300}    # outpost buffer cap (units)
const PORT_BERTHS := {P_DOCK: 2, P_HARBOUR: 4, P_AIRPORT: 3}        # vessels based at a port

## Rows in the BUILDINGS_S3 shape (name, size, cost RES_COUNT long, cap = workers, build ticks, tech, wood, cat, desc)
## plus "port" (P_*) and "place" (placement rule lane D adds to Colony.placement_error).
const BUILDINGS_TRANSPORT := {
	"dock":    {"name": "Dock", "size": Vector2i(2, 3),
		"cost": [0, 20, 0, 60, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 5, 0, 0, 0, 0, 0, 0, 0], "cap": 1, "build": 600,
		"tech": "boatbuilding", "wood": true, "port": P_DOCK, "place": "shore",
		"cat": "Transport", "desc": "A landing on a river, lake or sea shore. Barges carry goods and people to other docks. Holds 400 goods waiting to sail."},
	"harbour": {"name": "Harbour", "size": Vector2i(4, 4),
		"cost": [0, 40, 0, 150, 0, 0, 0, 0, 0, 0, 60, 0, 0, 30, 0, 0, 0, 0, 0, 0, 0, 0], "cap": 2, "build": 1200,
		"tech": "seafaring", "wood": false, "port": P_HARBOUR, "place": "open_water",
		"cat": "Transport", "desc": "A deep-water port. Cargo ships carry big loads over the open sea. Also works as a dock for barges."},
	"airport": {"name": "Airport", "size": Vector2i(3, 12),
		"cost": [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 120, 0, 0, 0, 20, 0, 80, 0, 0, 0, 0, 0], "cap": 3, "build": 1800,
		"tech": "aviation", "wood": false, "port": P_AIRPORT, "place": "runway",
		"cat": "Transport", "desc": "A flat runway and a tower. Cargo planes fly light goods fast between your airports. Planes burn fuel."},
}

# --- Vessels ------------------------------------------------------------------------------------------------------
const V_BARGE := 1
const V_SHIP := 2
const V_CARGO_PLANE := 3
const V_PASSENGER_PLANE := 4

## tpt = ticks per tile; cap = goods; people = passenger seats; range = longest route in tiles; deep = may use deep
## water; air = flies straight; light_only = carries LIGHT goods only; ports = port kinds it may use at BOTH ends;
## cost = [[res, n], ...] paid from stock when built.
## Freight data (v0.2.3 lane v023-freight1; DATA ONLY this round, round 2 bills it): crew = crew jobs per vessel;
## fuel_tiles = 1 fuel per this many tiles of a trip (rounded up, trip_fuel). Planes burn fuel at every takeoff
## (FUEL_TILES); Owen 12-14 "Both burn fuel": from round 3 barges and ships of a chartered town burn trip_fuel too. Per slot a ship is the cheapest
## to fuel, then the barge, then the plane (1/600, 1/360, 1/80 fuel per slot-tile at full load).
const VESSELS := {
	V_BARGE:           {"name": "River barge", "tpt": 14, "cap": 120, "people": 12, "range": 400, "deep": false,
		"air": false, "light_only": false, "ports": [P_DOCK, P_HARBOUR], "cost": [[R.PLANKS, 40], [R.PARTS, 5]],
		"crew": 1, "fuel_tiles": 60},
	V_SHIP:            {"name": "Cargo ship", "tpt": 9, "cap": 400, "people": 40, "range": 3000, "deep": true,
		"air": false, "light_only": false, "ports": [P_HARBOUR], "cost": [[R.PLANKS, 120], [R.IRON, 40], [R.CLOTH, 20]],
		"crew": 3, "fuel_tiles": 30},
	V_CARGO_PLANE:     {"name": "Cargo plane", "tpt": 3, "cap": 40, "people": 2, "range": 1500, "deep": false,
		"air": true, "light_only": true, "ports": [P_AIRPORT], "cost": [[R.STEEL, 40], [R.PARTS, 15], [R.ENGINE, 2]],
		"crew": 2, "fuel_tiles": 40},
	V_PASSENGER_PLANE: {"name": "Passenger plane", "tpt": 3, "cap": 0, "people": 12, "range": 1500, "deep": false,
		"air": true, "light_only": true, "ports": [P_AIRPORT], "cost": [[R.STEEL, 40], [R.PARTS, 15], [R.ENGINE, 2], [R.CLOTH, 10]],
		"crew": 2, "fuel_tiles": 40},
}

const FUEL_TILES := 40          # a plane burns 1 fuel per 40 tiles (rounded up), taken from stock at takeoff
const LOAD_TICKS := 60          # load or unload: 60 ticks per 20 units (rounded up to whole 20s)
const LOAD_UNIT := 20
const DEPART_PCT := 50          # a vessel departs at this load percent ...
const DEPART_WAIT := 1800       # ... or after waiting this long with something aboard
const RETRY := 300              # ticks between retries (no fuel, waiting to unload, a stock-side port with nothing yet)
const SLEEP_POLL := 900         # a vessel asleep at a stock-side port looks at the stock again this often
const RECHECK := 600            # lines with a vessel at sea (or blocked) are re-validated this often (bridges)
const ARRIVE_TICKS := 600       # a migrant ship's last stretch into the harbour
const HAUL_R := 64              # haul_target: outpost ports within this many tiles of a pile
## v0.2.3 outposts (lane v023-outport): a port inside an own outpost claim (port record key "ob") has its buffer fed
## straight from that outpost's store: every OUTPOST_FEED_T ticks (tick multiples), up to OUTPOST_FEED_N units of each
## good a live line loads there, good id order, while the buffer has room. Never hauled to by colonists.
const OUTPOST_FEED_T := 120
const OUTPOST_FEED_N := 20
const MAX_LINES := 32           # per player
const BOARD_R := 4              # the hero boards within this many tiles of the port
const PORT_FEE := 2             # coin per 20 units at each private end (charter, firm lane bills it)

## Light goods (plane cargo): bread, wool, cloth, parts (tools). Not logs, stone, ore, coal, metal or engines.
const LIGHT := [R.BREAD, R.WOOL, R.CLOTH, R.PARTS]

# --- Letters by vessel (lane F reads these) ----------------------------------------------------------------------
const M_FOOT := 0
const M_BARGE := 1
const M_SHIP := 2
const M_PLANE := 3
const GIFT_CAP := {M_BARGE: 40, M_SHIP: 80, M_PLANE: 40}
const LETTER_TPT := {M_BARGE: 8, M_SHIP: 6, M_PLANE: 2}
const MODE_VESSEL := {M_BARGE: V_BARGE, M_SHIP: V_SHIP, M_PLANE: V_CARGO_PLANE}

# --- Tech node rows (sim/tech.gd NODES shape; lane D appends them and may move col / row) -------------------------
const TECH_TRANSPORT := [
	{"id": "boatbuilding", "name": "Boatbuilding", "cost": 60, "req": ["carts", "logistics"], "kinds": ["dock"], "rule": "", "effect": "",
		"desc": "Docks on any shore and river barges: carry goods and people dock to dock, and use the far bank.", "col": 2, "row": 4},
	{"id": "seafaring", "name": "Seafaring", "cost": 140, "req": ["boatbuilding", "smelting"], "kinds": ["harbour"], "rule": "", "effect": "",
		"desc": "Harbours and cargo ships: big loads over the open sea, trade by sea, colonists arriving by ship.", "col": 3, "row": 4},
	{"id": "aviation", "name": "Aviation", "cost": 300, "req": ["combustion", "machining"], "kinds": ["airport"], "rule": "", "effect": "",
		"desc": "Airports and cargo planes: light goods fly fast between your airports. Planes burn fuel.", "col": 9, "row": 4},
]

static func vdef(kind: int) -> Dictionary:
	return VESSELS.get(kind, {})

## Freight slots a vessel kind holds: whole LOAD_UNIT (20-crate) slots of its cargo cap (barge 6, ship 20, plane 2).
static func slot_cap(kind: int) -> int:
	return int(vdef(kind).get("cap", 0)) / LOAD_UNIT

## Crew jobs one vessel of this kind needs (data for round 2's costs).
static func crew_of(kind: int) -> int:
	return int(vdef(kind).get("crew", 0))

# v023-freight4: a freight vessel's crew are real jobs in a chartered citizens town (host_colony.fr_crew). The vessel
# sails only with all of them hired. Same numbers as VESSELS "crew" and DE.FV_CREW (barge, ship, plane).
const CREW_BARGE := 1
const CREW_SHIP := 3
const CREW_PLANE := 2

## Crew a freight vessel of this kind needs before it sails (0 = not a freight vessel: no crew jobs).
static func freight_crew(kind: int) -> int:
	match kind:
		V_BARGE:
			return CREW_BARGE
		V_SHIP:
			return CREW_SHIP
		V_CARGO_PLANE:
			return CREW_PLANE
	return 0

## Fuel one trip of `tiles` burns for this kind: 1 per fuel_tiles, rounded up (0 for a 0-tile trip).
static func trip_fuel(kind: int, tiles: int) -> int:
	var per := int(vdef(kind).get("fuel_tiles", 0))
	if per <= 0 or tiles <= 0:
		return 0
	return (tiles + per - 1) / per

static func is_light(r: int) -> bool:
	return LIGHT.has(r)

## Ports a mode's letter needs at both ends.
static func mode_ports(mode: int) -> Array:
	return vdef(int(MODE_VESSEL.get(mode, 0))).get("ports", [])
