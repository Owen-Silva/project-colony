extends RefCounted
## Multiplayer stage 2 (lane MP-CORE, net/MP_CONTRACT.md section 1): one player's seat in the shared world.
## `sim.players[pid]`, index == pid, never reordered or reused. Shared world state (terrain, clock, weather,
## creatures, army, civs, RNG, the queue) stays on Sim. In single player there is exactly one Player (pid 0).
const Hero = preload("res://sim/hero.gd")
const Orders = preload("res://sim/orders.gd")

const MAX := 6               # players per world
## Player colours (index = Player.color). The sim never reads them; views and the names page do.
const COLORS := [Color(0.90, 0.70, 0.25), Color(0.30, 0.55, 0.95), Color(0.90, 0.30, 0.25),
	Color(0.35, 0.75, 0.35), Color(0.65, 0.40, 0.85), Color(0.25, 0.80, 0.80)]
const FACTION_BASE := 16     # army faction of pid >= 1 = FACTION_BASE + pid - 1 (pid 0 keeps Faction.PLAYER = 0)
const CIV_BASE := 1000       # a player's virtual civ id = CIV_BASE + pid (plan 1.4)

var pid: int = 0
var name := ""               # username ("" in single player)
var civ := ""                # civilization name
var color: int = 0           # index into COLORS
var joined: int = 0          # tick the player landed (0 = the founder)
var present := true          # online: the hero is in the world
var defeated := false        # Hard: the colony is lost (was sim.game_over)
var hero = Hero.new()
var colony = null            # sim/colony.gd (colony.pid == pid)
var explore = null           # sim/explore.gd
var orders = Orders.new()    # sim/orders.gd (== colony.orders)
var trade = null             # sim/trade.gd or null
var families = null          # sim/families.gd or null (== colony.families)

func _init(p_pid: int = 0) -> void:
	pid = p_pid
	color = posmod(p_pid, COLORS.size())

func home() -> Vector2i:
	return colony.home if colony != null else Vector2i.ZERO

## Army faction of a player (ArmyDefs.Faction.PLAYER = 0 for pid 0).
static func faction_of(p: int) -> int:
	return 0 if p == 0 else FACTION_BASE + p - 1

static func civ_id_of(p: int) -> int:
	return CIV_BASE + p

## The pid behind a virtual civ id, or -1 (an AI civ).
static func pid_of_civ(id: int) -> int:
	return id - CIV_BASE if id >= CIV_BASE and id < CIV_BASE + MAX else -1

## A fair landing tile for a new player (plan section 4). Deterministic: its own RNG from (seed, pid), never sim.rng.
## (-1, -1) = no site found. STUB: lane MP-CORE-L implements it.
static func pick_landing(_sim, _p: int) -> Vector2i:
	return Vector2i(-1, -1)
