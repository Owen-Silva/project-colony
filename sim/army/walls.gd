extends RefCounted
## The colony walls layer (stage 5, army lane A3a): `colony.walls`. Thousands of 1x1 wall pieces held cheaply as
## a tile-key -> slot map plus packed parallel arrays (kind[], hp[], own[], pid[], flags[]); walls are NOT building
## dicts, so the stage 1-3 loops over colony.buildings stay fast. Implements the ARMY_CONTRACT section 6 walls hook
## (`army.set_walls(walls)`), a drop-in for tools/army_scenarios.gd ArenaWalls (same answers, same breaks; a test
## runs the arena scenarios on both and compares).
##
## Interface (tile coords; x wraps like Defs.tkey; hp in milli-hp like the army):
##   KINDS + KINDS_V021 / kind_id(name) -> int (-1 unknown) / kind_name(i) / kind_count() / is_gun(i)
##   cost(k) -> Array (RES_COUNT, a copy); upgrade in place: see "Upgrade in place" below (v0.2.1)
##   can_place(tx, ty, k) -> String       "" ok, else why not (unknown piece, a wall already there, off the map)
##   place(tx, ty, k, fac, owner_pid = -1) -> String   k = id or name; fac = owner army faction (gates pass it);
##                                        owner_pid = the player who built it (-1: none, e.g. a bandit camp).
##                                        Pays nothing: the caller pays (or use place_paid). Bumps nav_version.
##   place_paid(stock, tx, ty, k, fac, owner_pid = -1) -> String   checks + takes cost(k) from `stock`, then places
##   remove(tx, ty) -> Array              the refund (RES_COUNT; empty Array = no piece). Bumps nav_version.
##   remove_refund(stock, tx, ty) -> bool remove and add the refund to `stock`
##   refund_of(tx, ty) -> Array           cost x hp / hpmax per resource (integer floor): intact = full, broken = 0
##   damage(tx, ty, milli) -> bool        true when the piece broke: removed, broken += 1, key appended to
##                                        `breaches`, nav_version bumped. No refund for a broken piece.
##   repair(tx, ty, milli) -> int         hp actually restored (capped at hpmax); does NOT bump nav_version
##   set_locked(tx, ty, on) -> bool       lock a gate shut (blocks its owner too); bumps nav_version on a change
##   remove_by(stock, tx, ty, by_pid) -> String   owner-only take-down with refund into `stock` ("" = removed)
##   damage_by(tx, ty, milli, attacker_fac) -> bool   damage() behind the PvP rules: a player faction hitting
##                                        another player's piece does nothing while PVP_WALL_DAMAGE is off or the
##                                        owner's bit is set in `shield_mask` (protection window / offline shield)
##   breach_cost_at(tx, ty) -> int        enemy flow-field cost of the tile (0 = no piece; army-model 6.4)
##   repair_need_at(tx, ty) -> int        milli-hp to restore when below REPAIR_BELOW_PCT, else 0
##   repair_res(k) / repair_units(milli)  resource + count a colonist repair uses (1 per REPAIR_HP_PER_RES hp)
##   burns_at(tx, ty) -> bool             wooden piece (palisade, wood gate): the stage 3 fire hazard applies
##   hook (ARMY_CONTRACT s6): piece_at (tile key, -1 none), blocks_move(tx, ty, fac), blocks_los, cover_at,
##        elev_at, armour_at, hpmax_at, hp_at, damage; plus kind_at, owner_at, pid_at, is_locked, has_key
##   size() / is_empty() / sorted_keys() -> PackedInt32Array (key order, cached per nav_version: the ONLY
##        order logic may iterate pieces in; slot order depends on edit history and is never saved)
##   to_dict() / load_dict(d) / static from_dict(d) / canonical() -> PackedInt32Array (key order)
##   nav_version: bumps on every topology edit (place, remove, break, lock change). Path / flow-field / overlay
##        caches key on it. hp changes (hits, repair) do NOT bump it: breach-cost fields read hp on their own
##        sliced schedule, so a fight never thrashes every cache each hit.
##
## Cost: O(1) per query (one Dictionary lookup + packed reads); no allocation in any query or in damage().
## Determinism: ints only, no RNG, no Dictionary iteration in logic (sorted_keys for any walk).
##
## HOOKS for wave 1 (this file owns none of these call sites):
##   army-wire-sim (sim/sim.gd, sim/colony.gd, sim/commands.gd):
##     - colony.walls = Walls.new() (absent in old saves = empty); Colony.to_dict writes walls.to_dict() only
##       when not is_empty(); from_dict: walls.load_dict(Colony._ints(d.walls)) when present (no version bump
##       needed: absent = no walls).
##     - after every colony load / army attach: army.set_walls(colony.walls) (one layer per colony; with N
##       player colonies the army needs one walls view over all of them: a thin multi-colony adapter or one
##       shared world layer keyed by owner pid; decide there).
##     - Sim.state_array: append walls.canonical() only when not is_empty() (old hashes unchanged), next to
##       army.canonical().
##     - Commands.wall(t, x, y, x2, y2, kind) on Industry.road_run tiles: per tile can_place + Sim checks
##       (colony radius, not over buildings / crate / hero, world.passable, enclosure check from army-model
##       6.3) then place_paid(colony.stock, ..., Player.faction_of(pid), pid). wall_remove -> remove_refund.
##       A wall over a road tile becomes a gate (army-model 6.2). Ownership: only the owner pid removes.
##     - world.blocked: add the key on place, erase on remove AND on break (read `breaches` each tick, then
##       clear_breaches()); gates stay out of world.blocked for colonists (owner passes).
##     - alerts / families.note_raid on a breach (breaches list), defence minister reads sizes.
##     - combat.strike_wall: call w.damage_by(tx, ty, q >> FRAC_BITS, faction[u]) instead of w.damage(...) so the
##       PvP protection check happens at damage application time (army-plan s4 rule 4). Arena stays on damage().
##     - save version: Colony (or the world save) gains an optional "walls" key; no SAVE_VERSION bump needed.
##   army-pvp (sim/army/relations.gd, new): set walls.shield_mask (bit p = pid p shielded: new-colony protection
##       or offline shield) on every tick the shield state changes AND right after load, BEFORE army.tick, so
##       every peer gates wall damage on the same tick. shield_mask is derived (relations owns the hashed
##       timers), so it is not saved or hashed here.
##   army-defences (new files + AD.STRUCTS rows):
##     - new piece kinds: append to KINDS and AD.STRUCTS (append-only: saves store kind ids), add COSTS rows.
##     - construction sites (pieces built by colonists): start at hp = 1 via place() then repair() toward
##       hpmax, or a SITE flag bit in flags[] (F_SITE reserved below); repair at < 70 % hp uses repair().
##     - burning palisades (fire hazard -> damage()), towers / turrets as unit rows with F_FIXED standing on or
##       next to pieces, traps, alarm wire, kill-zone overlay and flow fields keyed on nav_version, breach cost
##       10 + hp / BREACH_DPS_EST read from hp_at().

const AD = preload("res://sim/army/army_defs.gd")
const Defs = preload("res://sim/defs.gd")

const W := Defs.WORLD_W
const V := 1                       # save format version of this layer

# --- Tunables (Owen has not answered the army-plan open questions: these are the plan's recommended defaults) ---
## Q4 (war model): PvP damages soldiers AND buildings/walls. false = player factions can never hurt each
## other's walls (bandits and creatures still can).
const PVP_WALL_DAMAGE := true
## Q2 + Q5 (offline shield, new-colony protection): a shielded owner's walls take no PvP damage; bandit and
## creature raids still hit them. The timers live in relations.gd; it sets `shield_mask`.
const SHIELD_BLOCKS_PVP := true
## Removal refund (army-model 6.2 "refunded on removal"): percent of the build cost an intact piece returns,
## scaled down by its damage (hp / hpmax). A broken piece returns nothing.
const REFUND_PCT := 100
## Colonists repair a piece once it falls below this share of hpmax (army-model 6.3).
const REPAIR_BELOW_PCT := 70
## One log (wooden kinds) or cut stone (stone kinds) restores this many whole hp (army-model 6.3).
const REPAIR_HP_PER_RES := 100
## Enemy breach pathing (army-model 6.4): wall tile cost = BREACH_BASE + whole hp / BREACH_DPS_EST; a gate
## counts GATE_BREACH_PCT of its hp; walkers detour while open_cost <= breach_cost x DETOUR_RATIO_PCT / 100.
const BREACH_BASE := 10
const BREACH_DPS_EST := 20
const GATE_BREACH_PCT := 70
const DETOUR_RATIO_PCT := 150
## Placement (consumed by army-wire-sim): a wall drawn over a road tile becomes a gate; the tool warns when a
## run adds more than PATH_WARN_TILES to the shortest path between two colony buildings.
const ROAD_BECOMES_GATE := true
const PATH_WARN_TILES := 40

## Piece kinds. APPEND-ONLY (saves store the index). Each must be a row of AD.STRUCTS (a test checks).
const KINDS := ["palisade", "stone_wall", "gate", "tower", "stone_gate", "gun_turret"]
const GATE := 2
const TOWER := 3
const STONE_GATE := 4               # army-defences (A3b): a gate like GATE, in stone
const TURRET := 5                   # army-defences (A3b): the gun turret's emplacement (blocks; its gun is in defences.gd)
const GATES := ["gate", "stone_gate"]   # kinds that pass their owner (and, via passable(), non-hostile factions)
## Build cost per kind (army-model 6.1), as [resource, count] pairs; expanded to RES_COUNT arrays at load.
const COSTS := [
	[[Defs.Res.LOGS, 2]],                                                       # palisade
	[[Defs.Res.STONE, 2], [Defs.Res.CUT_STONE, 1]],                             # stone_wall
	[[Defs.Res.LOGS, 4], [Defs.Res.PLANKS, 2]],                                 # gate (wood)
	[[Defs.Res.STONE, 15], [Defs.Res.PLANKS, 10], [Defs.Res.CUT_STONE, 6]],     # tower
	[[Defs.Res.CUT_STONE, 4], [Defs.Res.PLANKS, 2]],                            # stone_gate
	[[Defs.Res.PLANKS, 8], [Defs.Res.IRON, 12], [Defs.Res.PARTS, 4]],           # gun_turret
]

## v0.2.1 (army-modern s6, lane L10): the modern pieces, APPEND-ONLY after KINDS (ids continue at KINDS.size()).
## Kept out of KINDS so every KINDS name stays a row of AD.STRUCTS (tests/test_army_walls.gd checks that); their
## stats come from AD.STRUCTS when a row exists there, else from STRUCTS_V021. Use kind_name(i) / kind_count()
## for any lookup by kind id (never KINDS[i] for an id read off a piece).
## navy-n4 appends the coast and air defences (ids 10-12; era 2, tech on the navy nodes): aa_gun and coastal_gun
## are guns (defences.gd GUN_AA / GUN_COASTAL), radar_post is not (it lets those two fire at full range).
## Orbit O4 appends the sky launcher (id 13): a gun that only ever shoots at ships overhead (defences.gd sky_shots).
const KINDS_V021 := ["concrete_wall", "bunker", "mg_nest", "at_gun", "aa_gun", "coastal_gun", "radar_post",
	"sky_launcher"]
const CONCRETE := 6
const BUNKER := 7                   # a tower-like garrison piece (defences.gd: 4 slots, +4 tiles reach)
const MG_NEST := 8                  # gun emplacement (its gun is in defences.gd, like TURRET)
const AT_GUN := 9                   # gun emplacement (its gun is in defences.gd, like TURRET)
const AA_GUN := 10                  # navy-n4: anti-air gun (shoots PLANE class only)
const COASTAL_GUN := 11             # navy-n4: coastal gun (shoots SHIP class only)
const RADAR := 12                   # navy-n4: radar post (no gun; widens AA / coastal reach, defences.gd)
const SKY_LAUNCHER := 13            # orbit: shoots at ships overhead, needs a radar post (its gun is in defences.gd)
const STRUCTS_V021 := {
	"concrete_wall": {"hp": 2000, "arm": 150, "cover": 8500, "los": true, "elev": 0},
	"bunker": {"hp": 2500, "arm": 180, "cover": 9000, "los": true, "elev": 0},
	"mg_nest": {"hp": 800, "arm": 120, "cover": 6000, "los": false, "elev": 0},
	"at_gun": {"hp": 600, "arm": 100, "cover": 5000, "los": false, "elev": 0},
	"aa_gun": {"hp": 700, "arm": 100, "cover": 5000, "los": false, "elev": 0},
	"coastal_gun": {"hp": 1800, "arm": 160, "cover": 7000, "los": false, "elev": 0},
	"radar_post": {"hp": 500, "arm": 60, "cover": 3000, "los": false, "elev": 0},
	"sky_launcher": {"hp": 900, "arm": 100, "cover": 5000, "los": false, "elev": 0},
}
const COSTS_V021 := [
	[[Defs.Res.CUT_STONE, 4], [Defs.Res.STEEL, 2]],                                           # concrete_wall (plan)
	[[Defs.Res.STONE, 15], [Defs.Res.PLANKS, 10], [Defs.Res.CUT_STONE, 14], [Defs.Res.STEEL, 8]], # bunker
	[[Defs.Res.PLANKS, 8], [Defs.Res.IRON, 12], [Defs.Res.PARTS, 6], [Defs.Res.STEEL, 6]],     # mg_nest
	[[Defs.Res.PLANKS, 4], [Defs.Res.PARTS, 8], [Defs.Res.STEEL, 10]],                         # at_gun
	[[Defs.Res.IRON, 40], [Defs.Res.STEEL, 15]],                                              # aa_gun (navy plan)
	[[Defs.Res.STONE, 90], [Defs.Res.STEEL, 50]],                                             # coastal_gun (navy plan)
	[[Defs.Res.IRON, 60], [Defs.Res.PARTS, 10], [Defs.Res.STEEL, 25]],                        # radar_post (plan power -> parts)
	[[Defs.Res.PARTS, 30], [Defs.Res.STEEL, 40], [Defs.Res.ELECTRONICS, 10]],                 # sky_launcher (orbit plan)
]
## Upgrade in place (army-modern 6.2): from kind -> to kind. Cost = per-resource max(0, cost(to) - cost(from)).
const UPGRADE := {0: 1, 1: CONCRETE, GATE: STONE_GATE, TOWER: BUNKER, TURRET: MG_NEST}

const F_LOCKED := 1                # gate locked shut: blocks its owner too
const F_SITE := 2                  # reserved for army-defences (construction site)
## flags bits 4..7: a paid upgrade waiting for the crew = target kind + 1 (0 = none). Lives in the saved, hashed
## flags byte, so no new save key and no hash change while no upgrade exists.
const UPG_SHIFT := 4
const UPG_MASK := 0xF0

# per-kind stats from AD.STRUCTS, flattened once (no Dictionary reads on the hot path)
static var K_HP := PackedInt32Array()       # milli
static var K_ARM := PackedInt32Array()
static var K_COVER := PackedInt32Array()
static var K_LOS := PackedByteArray()
static var K_ELEV := PackedInt32Array()
static var K_GATE := PackedByteArray()
static var K_COST: Array = []               # [k] -> Array RES_COUNT
static var K_WOOD := PackedByteArray()      # 1: wooden (burns, repaired with logs)
const WOODEN := ["palisade", "gate"]        # wood gate (army-model 6.1); a stone gate would be a new kind

static func _static_init() -> void:
	var nk := kind_count()
	for i in nk:
		var nm := kind_name(i)
		var s: Dictionary = AD.STRUCTS[nm] if AD.STRUCTS.has(nm) else STRUCTS_V021[nm]
		K_HP.append(int(s.hp) * AD.MILLI)
		K_ARM.append(int(s.arm))
		K_COVER.append(int(s.cover))
		K_LOS.append(1 if bool(s.los) else 0)
		K_ELEV.append(int(s.elev))
		K_GATE.append(1 if GATES.has(nm) else 0)
		K_WOOD.append(1 if WOODEN.has(nm) else 0)
		var c: Array = []
		c.resize(Defs.RES_COUNT)
		c.fill(0)
		for p in (COSTS[i] if i < KINDS.size() else COSTS_V021[i - KINDS.size()]):
			c[int(p[0])] += int(p[1])
		K_COST.append(c)

# --- State ---------------------------------------------------------------------------------------------------
var _slot := {}                    # tile key -> slot index (0..n-1)
var key := PackedInt32Array()      # [slot] tile key
var kind := PackedByteArray()      # [slot] index into KINDS
var hp := PackedInt32Array()       # [slot] milli-hp, > 0
var own := PackedInt32Array()      # [slot] owner army faction
var pid := PackedInt32Array()      # [slot] owner player id, -1 none
var flags := PackedByteArray()     # [slot] F_* bits
var n := 0
var nav_version := 0
var broken := 0                    # pieces broken by damage, ever (ArenaWalls / army_hash compatible)
var breaches := PackedInt32Array() # tile keys broken since the last clear_breaches() (wave 1 reads + clears)
var friend_mask := 0               # bit f: an ally's faction, open gates pass it (relations.gd pacts; derived, unsaved)
var shut_mask := 0                 # bit f: a peace partner's faction, gates stay shut to it (the same; derived)
var shield_mask := 0               # bit p: pid p's walls take no PvP damage (set by relations.gd; derived, unsaved)
var _sorted := PackedInt32Array()
var _sorted_ver := -1

# --- Kinds and costs -----------------------------------------------------------------------------------------

static func kind_id(name: String) -> int:
	var i := KINDS.find(name)
	if i >= 0:
		return i
	i = KINDS_V021.find(name)
	return -1 if i < 0 else KINDS.size() + i

## Every piece kind: KINDS then KINDS_V021 (ids 0..kind_count()-1).
static func kind_count() -> int:
	return KINDS.size() + KINDS_V021.size()

## Name of kind id i ("" unknown). Use this, not KINDS[i], for an id read off a piece.
static func kind_name(i: int) -> String:
	if i >= 0 and i < KINDS.size():
		return KINDS[i]
	if i >= KINDS.size() and i < kind_count():
		return KINDS_V021[i - KINDS.size()]
	return ""

## True for the gun emplacements (gun_turret, mg_nest, at_gun, aa_gun, coastal_gun, sky_launcher): their gun lives in
## defences.gd.
static func is_gun(i: int) -> bool:
	return i == TURRET or i == MG_NEST or i == AT_GUN or i == AA_GUN or i == COASTAL_GUN \
		or i == SKY_LAUNCHER

static func _kid(k) -> int:
	if typeof(k) == TYPE_INT:
		return k if k >= 0 and k < kind_count() else -1
	if typeof(k) == TYPE_STRING or typeof(k) == TYPE_STRING_NAME:
		return kind_id(String(k))
	return -1

## Build cost of kind k (id or name) as a RES_COUNT Array (a copy); empty for an unknown kind.
static func cost(k) -> Array:
	var i := _kid(k)
	return [] if i < 0 else (K_COST[i] as Array).duplicate()

static func _key(tx: int, ty: int) -> int:
	return ty * W + posmod(tx, W)

# --- Edits -----------------------------------------------------------------------------------------------------

func can_place(tx: int, ty: int, k) -> String:
	if _kid(k) < 0:
		return "unknown wall piece"
	if ty < 0 or ty >= Defs.WORLD_H:
		return "off the map"
	if _slot.has(_key(tx, ty)):
		return "there is a wall here already"
	return ""

func place(tx: int, ty: int, k, fac: int, owner_pid: int = -1) -> String:
	var why := can_place(tx, ty, k)
	if why != "":
		return why
	var i := _kid(k)
	var kk := _key(tx, ty)
	_slot[kk] = n
	key.append(kk)
	kind.append(i)
	hp.append(K_HP[i])
	own.append(fac)
	pid.append(owner_pid)
	flags.append(0)
	n += 1
	nav_version += 1
	return ""

## Checks, pays cost(k) out of `stock` (a RES_COUNT Array, changed in place) and places. "" = placed.
func place_paid(stock: Array, tx: int, ty: int, k, fac: int, owner_pid: int = -1) -> String:
	var why := can_place(tx, ty, k)
	if why != "":
		return why
	var c: Array = K_COST[_kid(k)]
	for r in Defs.RES_COUNT:
		if int(stock[r]) < int(c[r]):
			return "not enough %s" % Defs.RES_NAMES[r]
	for r in Defs.RES_COUNT:
		stock[r] = int(stock[r]) - int(c[r])
	return place(tx, ty, k, fac, owner_pid)

## Refund for the piece at (tx, ty): cost x REFUND_PCT% x hp / hpmax per resource, floored. Empty = no piece.
func refund_of(tx: int, ty: int) -> Array:
	var s: int = _slot.get(_key(tx, ty), -1)
	if s < 0:
		return []
	var i: int = kind[s]
	var c: Array = K_COST[i]
	var out: Array = []
	out.resize(Defs.RES_COUNT)
	for r in Defs.RES_COUNT:
		out[r] = int(c[r]) * REFUND_PCT * hp[s] / (100 * K_HP[i])
	var up := (int(flags[s]) >> UPG_SHIFT) - 1
	if up >= 0:                          # a paid upgrade the crew never built: its cost back too, scaled alike
		var uc := upgrade_cost_kinds(i, up)
		for r in Defs.RES_COUNT:
			out[r] += int(uc[r]) * REFUND_PCT * hp[s] / (100 * K_HP[i])
	return out

## Remove the piece at (tx, ty) (the owner takes it down). Returns its refund (empty Array = no piece).
func remove(tx: int, ty: int) -> Array:
	var out := refund_of(tx, ty)
	if out.is_empty():
		return out
	_drop(_slot[_key(tx, ty)])
	return out

func remove_refund(stock: Array, tx: int, ty: int) -> bool:
	var r := remove(tx, ty)
	if r.is_empty():
		return false
	for i in Defs.RES_COUNT:
		stock[i] = int(stock[i]) + int(r[i])
	return true

## Owner-only take-down (the wall_remove command): "" = removed and refunded into `stock`.
func remove_by(stock: Array, tx: int, ty: int, by_pid: int) -> String:
	var s: int = _slot.get(_key(tx, ty), -1)
	if s < 0:
		return "no wall here"
	if pid[s] != by_pid:
		return "not your wall"
	remove_refund(stock, tx, ty)
	return ""

## Swap-remove slot s (O(1)); bumps nav_version.
func _drop(s: int) -> void:
	var last := n - 1
	_slot.erase(key[s])
	if s != last:
		var lk := key[last]
		key[s] = lk
		kind[s] = kind[last]
		hp[s] = hp[last]
		own[s] = own[last]
		pid[s] = pid[last]
		flags[s] = flags[last]
		_slot[lk] = s
	key.resize(last)
	kind.resize(last)
	hp.resize(last)
	own.resize(last)
	pid.resize(last)
	flags.resize(last)
	n = last
	nav_version += 1

## Hit the piece at (tx, ty) for `milli` milli-hp. True when it broke (removed; breach recorded).
func damage(tx: int, ty: int, milli: int) -> bool:
	if milli <= 0:
		return false
	var kk := _key(tx, ty)
	var s: int = _slot.get(kk, -1)
	if s < 0:
		return false
	var h := hp[s] - milli
	if h > 0:
		hp[s] = h
		return false
	_drop(s)
	broken += 1
	breaches.append(kk)
	return true

## Restore up to `milli` hp (capped at hpmax). Returns the hp actually restored.
func repair(tx: int, ty: int, milli: int) -> int:
	var s: int = _slot.get(_key(tx, ty), -1)
	if s < 0 or milli <= 0:
		return 0
	var add := mini(milli, K_HP[kind[s]] - hp[s])
	hp[s] += add
	return add

# --- Upgrade in place (army-modern 6.2, lane L10) --------------------------------------------------------------
## Two steps, both deterministic and both inside the saved + hashed flags byte:
##   upgrade_order(stock, tx, ty, to, by_pid) -> String   owner-only; checks UPGRADE[from] == to, pays the cost
##        difference out of `stock` and marks the piece "waiting for the crew" (flags bits 4..7). "" = ordered.
##   upgrade_finish(tx, ty) -> bool       the crew's job is done (called by the colonist task, like a repair):
##        the piece becomes the target kind on the same tile and slot, keeps its hp% (hp x newmax / oldmax, at
##        least 1 milli), owner, pid and lock; bumps nav_version (blocking / LOS / gate may change).
##   upgrade(tx, ty, to) -> bool          instant upgrade without payment or crew (tests, scripted bases).
##   upgrade_pending_at(tx, ty) -> int    target kind waiting for the crew, -1 none.
##   upgrade_cancel(stock, tx, ty, by_pid) -> String   owner-only; refunds the paid difference in full.
## A piece that breaks while waiting loses the paid difference (as any broken piece loses its cost).

## Target kind of an upgrade from kind `from`, -1 none.
static func upgrade_to(from: int) -> int:
	return int(UPGRADE.get(from, -1))

## Per-resource max(0, cost(to) - cost(from)) as a RES_COUNT Array.
static func upgrade_cost_kinds(from: int, to: int) -> Array:
	var out: Array = []
	out.resize(Defs.RES_COUNT)
	out.fill(0)
	if _kid(from) < 0 or _kid(to) < 0:
		return out
	var a: Array = K_COST[from]
	var b: Array = K_COST[to]
	for r in Defs.RES_COUNT:
		out[r] = maxi(0, int(b[r]) - int(a[r]))
	return out

## Cost of upgrading the piece at (tx, ty) to its UPGRADE target; empty Array = no piece or no upgrade.
func upgrade_cost(tx: int, ty: int) -> Array:
	var s: int = _slot.get(_key(tx, ty), -1)
	if s < 0:
		return []
	var to := upgrade_to(int(kind[s]))
	return [] if to < 0 else upgrade_cost_kinds(int(kind[s]), to)

func upgrade_pending_at(tx: int, ty: int) -> int:
	var s: int = _slot.get(ty * W + posmod(tx, W), -1)
	return -1 if s < 0 else (int(flags[s]) >> UPG_SHIFT) - 1

## "" when the owner by_pid may order the piece at (tx, ty) upgraded to kind `to` (id or name), else why not.
func can_upgrade(tx: int, ty: int, to, by_pid: int) -> String:
	var s: int = _slot.get(_key(tx, ty), -1)
	if s < 0:
		return "no wall here"
	if pid[s] != by_pid:
		return "not your wall"
	var t := _kid(to)
	if t < 0 or upgrade_to(int(kind[s])) != t:
		return "cannot upgrade this piece to that"
	if (int(flags[s]) & UPG_MASK) != 0:
		return "already being upgraded"
	return ""

func upgrade_order(stock: Array, tx: int, ty: int, to, by_pid: int) -> String:
	var why := can_upgrade(tx, ty, to, by_pid)
	if why != "":
		return why
	var s: int = _slot[_key(tx, ty)]
	var t := _kid(to)
	var c := upgrade_cost_kinds(int(kind[s]), t)
	for r in Defs.RES_COUNT:
		if int(stock[r]) < int(c[r]):
			return "not enough %s" % Defs.RES_NAMES[r]
	for r in Defs.RES_COUNT:
		stock[r] = int(stock[r]) - int(c[r])
	flags[s] = (int(flags[s]) & ~UPG_MASK) | ((t + 1) << UPG_SHIFT)
	return ""

func upgrade_cancel(stock: Array, tx: int, ty: int, by_pid: int) -> String:
	var s: int = _slot.get(_key(tx, ty), -1)
	if s < 0:
		return "no wall here"
	if pid[s] != by_pid:
		return "not your wall"
	var t := (int(flags[s]) >> UPG_SHIFT) - 1
	if t < 0:
		return "no upgrade ordered"
	var c := upgrade_cost_kinds(int(kind[s]), t)
	for r in Defs.RES_COUNT:
		stock[r] = int(stock[r]) + int(c[r])
	flags[s] = int(flags[s]) & ~UPG_MASK
	return ""

func upgrade_finish(tx: int, ty: int) -> bool:
	var s: int = _slot.get(_key(tx, ty), -1)
	if s < 0:
		return false
	var t := (int(flags[s]) >> UPG_SHIFT) - 1
	if t < 0:
		return false
	flags[s] = int(flags[s]) & ~UPG_MASK
	_become(s, t)
	return true

func upgrade(tx: int, ty: int, to) -> bool:
	var s: int = _slot.get(_key(tx, ty), -1)
	var t := _kid(to)
	if s < 0 or t < 0 or upgrade_to(int(kind[s])) != t:
		return false
	flags[s] = int(flags[s]) & ~UPG_MASK
	_become(s, t)
	return true

## Slot s turns into kind t keeping its hp% (64-bit product, floor, at least 1 milli); a lock survives only on a
## gate. Bumps nav_version (blocks / LOS / gate can change with the kind).
func _become(s: int, t: int) -> void:
	var f := int(kind[s])
	hp[s] = maxi(1, int(hp[s]) * K_HP[t] / K_HP[f])
	kind[s] = t
	if K_GATE[t] == 0:
		flags[s] = int(flags[s]) & ~F_LOCKED
	nav_version += 1

## Player pid of an army faction (Player.faction_of inverse), -1 for bandits, beasts and civs.
static func fac_pid(f: int) -> int:
	if f == AD.Faction.PLAYER:
		return 0
	if f >= AD.PLAYER_FAC_BASE and f < AD.PLAYER_FAC_BASE + AD.PLAYERS_MAX - 1:
		return f - AD.PLAYER_FAC_BASE + 1
	return -1

## damage() behind the PvP rules (checked at damage time, army-plan s4 rule 4). False = no break (or refused).
func damage_by(tx: int, ty: int, milli: int, attacker_fac: int) -> bool:
	var ap := fac_pid(attacker_fac)
	if ap >= 0:
		var s: int = _slot.get(_key(tx, ty), -1)
		if s < 0:
			return false
		var op: int = pid[s]
		if op >= 0 and op != ap:
			if not PVP_WALL_DAMAGE:
				return false
			if SHIELD_BLOCKS_PVP and op < 31 and ((shield_mask >> op) & 1) != 0:
				return false
	return damage(tx, ty, milli)

## Enemy flow-field cost of the tile: 0 = no piece, else BREACH_BASE + whole hp / BREACH_DPS_EST (gates at
## GATE_BREACH_PCT of their hp). Read on the field's own sliced schedule (hp changes do not bump nav_version).
func breach_cost_at(tx: int, ty: int) -> int:
	var s: int = _slot.get(ty * W + posmod(tx, W), -1)
	if s < 0:
		return 0
	var whole := hp[s] / AD.MILLI
	if K_GATE[kind[s]] != 0:
		whole = whole * GATE_BREACH_PCT / 100
	return BREACH_BASE + whole / BREACH_DPS_EST

## Milli-hp a colonist should restore at (tx, ty): hpmax - hp once below REPAIR_BELOW_PCT, else 0.
func repair_need_at(tx: int, ty: int) -> int:
	var s: int = _slot.get(ty * W + posmod(tx, W), -1)
	if s < 0:
		return 0
	var mx := K_HP[kind[s]]
	return mx - hp[s] if hp[s] * 100 < mx * REPAIR_BELOW_PCT else 0

## Resource a repair of kind k uses (logs for wooden kinds, cut stone otherwise); -1 unknown kind.
static func repair_res(k) -> int:
	var i := _kid(k)
	if i < 0:
		return -1
	return Defs.Res.LOGS if K_WOOD[i] != 0 else Defs.Res.CUT_STONE

## Units of repair_res a repair of `milli` hp costs (rounded up: any started REPAIR_HP_PER_RES costs one).
static func repair_units(milli: int) -> int:
	var per := REPAIR_HP_PER_RES * AD.MILLI
	return 0 if milli <= 0 else (milli + per - 1) / per

func burns_at(tx: int, ty: int) -> bool:
	var s: int = _slot.get(ty * W + posmod(tx, W), -1)
	return s >= 0 and K_WOOD[kind[s]] != 0

func clear_breaches() -> void:
	breaches.clear()

## Lock (on) or unlock a gate. False when there is no gate there. Bumps nav_version only on a change.
func set_locked(tx: int, ty: int, on: bool) -> bool:
	var s: int = _slot.get(_key(tx, ty), -1)
	if s < 0 or K_GATE[kind[s]] == 0:
		return false
	var f: int = flags[s]
	var nf: int = (f | F_LOCKED) if on else (f & ~F_LOCKED)
	if nf != f:
		flags[s] = nf
		nav_version += 1
	return true

# --- Queries (the walls hook) ------------------------------------------------------------------------------

## Tile key of the piece at (tx, ty), -1 none.
func piece_at(tx: int, ty: int) -> int:
	var kk := ty * W + posmod(tx, W)
	return kk if _slot.has(kk) else -1

func has_key(kk: int) -> bool:
	return _slot.has(kk)

## True when a unit of faction `fac` cannot walk onto (tx, ty). Gates pass their owner and its allies unless locked.
func blocks_move(tx: int, ty: int, fac: int) -> bool:
	var s: int = _slot.get(ty * W + posmod(tx, W), -1)
	if s < 0:
		return false
	return K_GATE[kind[s]] == 0 or (flags[s] & F_LOCKED) != 0 \
		or (own[s] != fac and (friend_mask == 0 or fac < 0 or (friend_mask >> fac) & 1 == 0))

## army-defences (A3b) gate query: true when a walker of faction `fac` may step onto (tx, ty). Empty tiles pass;
## non-gate pieces block; a locked gate blocks everyone; an open gate passes its owner and, when `hos` (the army's
## per-faction hostility table, hos[a * AD.FACTION_MAX + b] == 1 when a and b are hostile, rebuilt from
## relations.hostile when matrix_key changes) is given, every faction not hostile to the owner. Without `hos` this
## is exactly `not blocks_move(tx, ty, fac)`. O(1); reads no Dictionary order.
func passable(tx: int, ty: int, fac: int, hos: PackedByteArray = PackedByteArray()) -> bool:
	var s: int = _slot.get(ty * W + posmod(tx, W), -1)
	if s < 0:
		return true
	if K_GATE[kind[s]] == 0 or (flags[s] & F_LOCKED) != 0:
		return false
	var o: int = own[s]
	if o == fac:
		return true
	if (friend_mask | shut_mask) != 0 and fac >= 0:   # pacts: an ally passes, a peace partner does not
		if (friend_mask >> fac) & 1 != 0:
			return true
		if (shut_mask >> fac) & 1 != 0:
			return false
	if hos.is_empty() or o < 0 or fac < 0 or o >= AD.FACTION_MAX or fac >= AD.FACTION_MAX:
		return false
	return hos[o * AD.FACTION_MAX + fac] == 0

## True when (tx, ty) holds a gate (any gate kind).
func is_gate(tx: int, ty: int) -> bool:
	var s: int = _slot.get(ty * W + posmod(tx, W), -1)
	return s >= 0 and K_GATE[kind[s]] != 0

func blocks_los(tx: int, ty: int) -> bool:
	var s: int = _slot.get(ty * W + posmod(tx, W), -1)
	return s >= 0 and K_LOS[kind[s]] != 0

func cover_at(tx: int, ty: int) -> int:
	var s: int = _slot.get(ty * W + posmod(tx, W), -1)
	return 0 if s < 0 else K_COVER[kind[s]]

func elev_at(tx: int, ty: int) -> int:
	var s: int = _slot.get(ty * W + posmod(tx, W), -1)
	return 0 if s < 0 else K_ELEV[kind[s]]

func armour_at(tx: int, ty: int) -> int:
	var s: int = _slot.get(ty * W + posmod(tx, W), -1)
	return 0 if s < 0 else K_ARM[kind[s]]

func hpmax_at(tx: int, ty: int) -> int:
	var s: int = _slot.get(ty * W + posmod(tx, W), -1)
	return 0 if s < 0 else K_HP[kind[s]]

func hp_at(tx: int, ty: int) -> int:
	var s: int = _slot.get(ty * W + posmod(tx, W), -1)
	return 0 if s < 0 else hp[s]

## Kind id at (tx, ty), -1 none.
func kind_at(tx: int, ty: int) -> int:
	var s: int = _slot.get(ty * W + posmod(tx, W), -1)
	return -1 if s < 0 else int(kind[s])

## Owner faction at (tx, ty), -1 none.
func owner_at(tx: int, ty: int) -> int:
	var s: int = _slot.get(ty * W + posmod(tx, W), -1)
	return -1 if s < 0 else int(own[s])

## Owner player id at (tx, ty), -1 none (or no player owner).
func pid_at(tx: int, ty: int) -> int:
	var s: int = _slot.get(ty * W + posmod(tx, W), -1)
	return -1 if s < 0 else pid[s]

func is_locked(tx: int, ty: int) -> bool:
	var s: int = _slot.get(ty * W + posmod(tx, W), -1)
	return s >= 0 and (flags[s] & F_LOCKED) != 0

func size() -> int:
	return n

func is_empty() -> bool:
	return n == 0

## Piece keys ascending (cached until the next topology edit). Do not modify the returned array.
func sorted_keys() -> PackedInt32Array:
	if _sorted_ver != nav_version:
		_sorted = key.duplicate()
		_sorted.sort()
		_sorted_ver = nav_version
	return _sorted

# --- Save / hash -------------------------------------------------------------------------------------------

## {v, key[], kind[], hp[], own[], pid[], flags[], nav_version, broken}: parallel int arrays, pieces in key order.
func to_dict() -> Dictionary:
	var ks := sorted_keys()
	var a_key: Array = []
	var a_kind: Array = []
	var a_hp: Array = []
	var a_own: Array = []
	var a_pid: Array = []
	var a_fl: Array = []
	for kk in ks:
		var s: int = _slot[kk]
		a_key.append(kk)
		a_kind.append(int(kind[s]))
		a_hp.append(hp[s])
		a_own.append(int(own[s]))
		a_pid.append(pid[s])
		a_fl.append(int(flags[s]))
	return {"v": V, "key": a_key, "kind": a_kind, "hp": a_hp, "own": a_own, "pid": a_pid, "flags": a_fl,
		"nav_version": nav_version, "broken": broken}

static func from_dict(d: Dictionary):
	var w = load("res://sim/army/walls.gd").new()
	w.load_dict(d)
	return w

## Replace this layer's state with a saved one (JSON floats are cast back to int). Unknown kinds, duplicate
## keys and non-positive hp are skipped. Pieces keep their saved hp, owner, pid and flags.
func load_dict(d: Dictionary) -> void:
	_slot.clear()
	key.resize(0)
	kind.resize(0)
	hp.resize(0)
	own.resize(0)
	pid.resize(0)
	flags.resize(0)
	n = 0
	breaches.clear()
	_sorted_ver = -1
	var ks: Array = d.get("key", [])
	var kd: Array = d.get("kind", [])
	var hs: Array = d.get("hp", [])
	var os: Array = d.get("own", [])
	var ps: Array = d.get("pid", [])
	var fs: Array = d.get("flags", [])
	for j in ks.size():
		var kk := int(ks[j])
		var i := int(kd[j]) if j < kd.size() else -1
		if i < 0 or i >= kind_count() or _slot.has(kk) or kk < 0:
			continue
		var h := mini(int(hs[j]) if j < hs.size() else K_HP[i], K_HP[i])
		if h <= 0:
			continue
		_slot[kk] = n
		key.append(kk)
		kind.append(i)
		hp.append(h)
		own.append(int(os[j]) if j < os.size() else 0)
		pid.append(int(ps[j]) if j < ps.size() else -1)
		flags.append(int(fs[j]) if j < fs.size() else 0)
		n += 1
	nav_version = int(d.get("nav_version", 0))
	broken = int(d.get("broken", 0))

## Hash input: per piece in key order [key, kind, hp, own, pid, flags], then n, nav_version, broken.
func canonical() -> PackedInt32Array:
	var out := PackedInt32Array()
	for kk in sorted_keys():
		var s: int = _slot[kk]
		out.append(kk)
		out.append(kind[s])
		out.append(hp[s])
		out.append(own[s])
		out.append(pid[s])
		out.append(flags[s])
	out.append(n)
	out.append(nav_version)
	out.append(broken)
	return out
