extends RefCounted
## Army defences (stage 5, lane A3b): gates (gate pieces live in walls.gd; this file adds the hostility-aware
## passability), watchtower garrisons, gun turrets, spike traps, the colonist restock job (turret ammo, trap iron)
## and the colonist enclosure check (colonists are never walled in).
##
## Determinism: all state is ints, tick-stamped; no RNG, no wall clock, no floats. Every array is kept sorted by
## its id (tile key or unit id) and every scan walks it in that order; ties always go to the lower id. Hostility is
## the army's per-faction table (injected), PvP shots and PvP building damage go through relations hooks at DAMAGE
## time (injected Callables). Zero cost when unused: is_empty() is true until a turret, trap or garrison exists;
## the sim skips tick(), the hash and the save then.
##
## Turret model: the emplacement is a walls piece of kind Walls.TURRET (hp, armour, blocking, enemy targeting,
## repair, breach and save all come from walls.gd); its gun (ammo, cooldown, cached target) lives here, keyed by the
## same tile key. Stats come from the AD.UNITS "gun_turret" row (dmg 10, cd 8, rng 11 tiles, pen 20, hit 7000,
## ammo 300). Watchtowers are walls pieces of kind Walls.TOWER; their garrison (2 slots) lives here. Spike traps
## are not walls pieces (they never block movement): hp, armed flag and owner live here.
##
## ---------------------------------------------------------------------------------------------------------------
## HOOKS FOR WAVE 1 (the wire-b / wire-c lanes apply these; this lane owns none of the files named below)
##
## H1  sim/sim.gd  Sim._init (next to the walls/army setup): `var defences = Defences.new()` with
##     `const Defences = preload("res://sim/army/defences.gd")`, then after the army and walls exist:
##       defences.set_walls(walls); defences.set_army(army)
##       defences.pvp_hit_fn = relations.pvp_hit               # (a_pid, b_pid, t) -> bool
##       defences.building_damage_fn = relations.building_damage # (a, b, is_hq, others_left, dmg, t) -> int
##     and, when the supply lane is merged, `defences.set_supply(supply)` (see H8).
## H2  sim/sim.gd  wherever the army's hostility table is rebuilt from relations.hostile (relations H3, when
##     relations.matrix_key(t) changes): `defences.set_hostility(<the same PackedByteArray the army reads>)`.
##     Packed arrays are values: re-inject after EVERY rebuild. Until injected, the table is HOS0 = AD.hostile,
##     under which player factions are never hostile to each other (no PvP fire).
## H3  sim/sim.gd  Sim.tick, right after the army tick:   `if not defences.is_empty(): defences.tick(tick)`
##     (zero cost with no defences). After it: `for u in defences.evicted: army.<un-garrison u>`; then
##     `defences.evicted.clear()` (garrison members whose tower fell or who died).
## H4  sim/commands.gd (+ orders_army.gd) placement, after the walls piece is placed and paid:
##       wall kind Walls.TURRET:  walls.place_paid(stock, tx, ty, Walls.TURRET, fac, pid) == "" then
##                                defences.add_turret(tx, ty, pid, now, true)       # "" = ok
##       spike trap (Defs.BUILDINGS_ARMY.spike_trap cost): defences.can_add_trap(tx, ty) == "" -> pay ->
##                                defences.add_trap(tx, ty, pid, now)
##       removal: defences.remove_turret(tx, ty) before walls.remove(tx, ty); defences.remove_trap(tx, ty)
##       a blocking piece (any walls kind but a gate) is refused when
##         Defences.closes_off(walls, tx, ty, fac, anchors, army_hos) >= 0
##       with anchors = the owner's building entrance tiles + crate tile + hero tile (tile keys,
##       Defences.tkey(tx, ty)); message "This closes off the <building>: add a gate." Gates never close off.
##       gate_lock: before walls.set_locked(tx, ty, true) run the same check with the gate counted as a wall
##         (`Defences.closes_off(walls, tx, ty, fac, anchors, hos)` treats (tx, ty) as blocked).
##       garrison command: `defences.garrison_add(tx, ty, u, army.faction[u])` then army sets St.GARRISON,
##         moves u onto the tower tile and adds `Defences.GARRISON_RANGE` to army.rng[u] (subtract on leave);
##         ungarrison: `defences.garrison_remove(u)`.
## H5  sim/army/combat.gd  strike_wall (a unit hits a walls piece, turrets included) for player vs player:
##       `milli = Defences.pvp_building_milli(building_damage_fn, attacker_fac, walls.pid_at(tx, ty), false,
##        others_left, milli, now)` before walls.damage_by(...); on a broken Walls.TURRET piece call
##       `defences.remove_turret(tx, ty)` (tick also drops it lazily). Traps: `defences.damage_trap(...)`.
## H6  turret shots: done here (tick -> _shoot). PvP shots call pvp_hit_fn(owner_pid, target_pid, now) at damage
##     time, after the round is spent; no extra call site. Damage = Combat.damage_q with the gun_turret row,
##     applied with army.damage(v, milli, -1).
## H7  sim/army/army.gd  movement step (unit speed):  when `defences.has_slows()`:
##       `spd_now = spd[u] * defences.speed_pct(u, now) / 100`   (spike trap slow, 50% for 3 s)
##     sim/army pathing for bandits (not creatures): treat `defences.avoids(tx, ty, fac)` tiles as blocked.
## H8  supply ammo hook (sim/army/supply.gd, lane army-supply): `defences.set_supply(supply)` once both exist.
##     Bound: add_turret -> supply.add_turret(key, now, {"ammo": T_CAP}, full); remove_turret ->
##     supply.remove_turret(key); a shot -> supply.fire(key, now) (no round, no shot); empty check ->
##     supply.can_fire(key); turret_ammo -> supply.turret_amount(key, "ammo"). Turret restock jobs then come from
##     supply.find_request (supply H5) and job_find below returns traps only. Unbound: own ammo, own jobs.
## H9  sim/colony.gd  colonist job picker (haul/restock, next to the supply H5 hauler job): for an idle hauler of
##     player pid:  `var k := defences.job_find(pid)`; if k >= 0: `var want := defences.job_want(k)`
##     (["ammo" | "iron", n]); `defences.job_claim(k, colonist_id, now)`; carry from stock; on arrival
##     `defences.job_deliver(k, n, colonist_id, now)` (returns what fitted; return the rest to stock);
##     on colonist death / job drop: `defences.job_unclaim_by(colonist_id)`. Walk target = Defences.key_tile(k).
## H10 sim/world.gd  World.blocked(tx, ty) / colonist pathing: a walls tile is walkable for a colonist of player
##     pid when `walls.passable(tx, ty, AD.player_faction(pid), army_hos)` (gates pass the owner and factions
##     not hostile to it; locked gates and walls never). Enemy units use walls.passable(tx, ty, their_fac, hos).
## H11 save: sim/sim.gd to_dict: `var dd := defences.to_dict(); if not dd.is_empty(): out["defences"] = dd`;
##     load: `defences.load_dict(d.get("defences", {}))` (optional key: old saves load, empty state).
## H12 hash: sim/sim.gd _army_state() (or next to walls.canonical()): append `defences.canonical()` ONLY when
##     `not defences.is_empty()` (existing hashes unchanged).
## H13 enclosure report (UI / command feedback): `Defences.gateless(walls, fac, anchors, hos)` lists the anchors
##     (ascending tile keys) that the owner's colonists cannot leave; show "No way out: add a gate".
## H14 sim/defs.gd: Defs.bdef / has_kind / the build catalog do not yet read Defs.BUILDINGS_ARMY (the army-view
##     lane adds them with the art); BUILD_ORDER_ARMY is the menu order.
## ---------------------------------------------------------------------------------------------------------------

const Defs = preload("res://sim/defs.gd")
const AD = preload("res://sim/army/army_defs.gd")
const Combat = preload("res://sim/army/combat.gd")
const Walls = preload("res://sim/army/walls.gd")

const W := Defs.WORLD_W
const FM := AD.FACTION_MAX

const GARRISON_SLOTS := 2                    # army-model: a watchtower holds 2 soldiers
const GARRISON_RANGE := 3 * AD.SUB           # +3 tiles of reach while garrisoned
const GARRISON_CHECK_TICKS := 15             # garrison validity sweep (tower gone, unit dead)
const RETARGET_TICKS := 15                   # turret target cache: rescan at most this often
const REQ_PCT := 50                          # restock request at or below this % of the cap (matches supply)
const ROUNDS_PER_AMMO := 10                  # one carried ammo crate = 10 rounds (30 crates = 300 rounds)
const TRAP_HP := 80
const TRAP_DMG := 25                         # hp, armour applies
const TRAP_SLOW_PCT := 50                    # speed while slowed (% of normal)
const TRAP_SLOW_TICKS := 3 * AD.TPS
const TRAP_SCAN_TICKS := 4                   # an armed trap checks its tile this often (a unit needs > 4 ticks to cross)
const TRAP_REARM_IRON := 1
const ENCLOSE_RADIUS := 32                   # flood-fill box half-size (tiles); leaving the box = not enclosed

# gun stats, flattened from the AD.UNITS "gun_turret" row once
static var T_DMG := 0          # milli
static var T_CD := 1
static var T_RNG := 0          # SUB
static var T_PEN := 0
static var T_HIT := 0
static var T_CAP := 0          # rounds
static var HOS0 := PackedByteArray()   # default table: AD.hostile (never hostile between player factions)

static func _static_init() -> void:
	for row in AD.UNITS:
		if String(row.id) == "gun_turret":
			T_DMG = int(row.dmg) * AD.MILLI
			T_CD = maxi(1, int(row.cd))
			T_RNG = int(row.rng) * AD.SUB / 10
			T_PEN = int(row.pen)
			T_HIT = int(row.hit)
			T_CAP = int(row.ammo)
	HOS0.resize(FM * FM)
	for a in FM:
		for b in FM:
			HOS0[a * FM + b] = 1 if AD.hostile(a, b) else 0

# --- bindings (not saved; the sim re-binds after load) ----------------------------------------------------------
var walls = null               # sim/army/walls.gd
var army = null                # sim/army/army.gd (targets, damage, spatial)
var supply = null              # sim/army/supply.gd, optional (H8)
var hos := PackedByteArray()   # hos[a * FM + b] == 1: a and b hostile (the army's table)
var _hosm := PackedInt32Array()   # [f] bit g: hos[f][g] (spatial.fpres filter)
var pvp_hit_fn := Callable()          # relations.pvp_hit(a_pid, b_pid, t) -> bool
var building_damage_fn := Callable()  # relations.building_damage(a, b, is_hq, others_left, dmg, t) -> int

# --- state (saved, hashed); every block sorted by its first column ---------------------------------------------
# turrets, by tile key
var t_key := PackedInt32Array()
var t_pid := PackedInt32Array()
var t_ammo := PackedInt32Array()     # rounds (own mode; unused while supply is bound)
var t_ready := PackedInt32Array()    # tick the next shot is allowed
var t_tgt := PackedInt32Array()      # cached target unit id, -1 none
var t_scan := PackedInt32Array()     # earliest tick of the next target scan
var t_claim := PackedInt32Array()    # colonist id restocking it, -1 none
# spike traps, by tile key
var r_key := PackedInt32Array()
var r_pid := PackedInt32Array()
var r_hp := PackedInt32Array()       # milli
var r_armed := PackedInt32Array()    # 1 armed, 0 sprung (needs TRAP_REARM_IRON)
var r_next := PackedInt32Array()     # next tile check tick
var r_claim := PackedInt32Array()
# garrison, by unit id
var g_u := PackedInt32Array()
var g_key := PackedInt32Array()      # tower tile key
# trap slows, by unit id
var s_u := PackedInt32Array()
## Perf gate (lane army-perf-n1): gate[0] != 0 once any insert into t_key / r_key / g_u / s_u ran (load included).
## Never cleared, so gate[0] == 0 implies is_empty(); the Sim and every colony hold this same Array (by reference)
## and test gate[0] (a typed member read) before calling is_empty(). Not saved, not hashed, no sim effect.
var gate: Array = [0]
var s_until := PackedInt32Array()

var evicted := PackedInt32Array()    # derived: garrison members dropped by the last tick (wire reads + clears)
var _buf := PackedInt32Array()

func _init() -> void:
	set_hostility(HOS0)

# --- bindings --------------------------------------------------------------------------------------------------

func set_walls(w) -> void:
	walls = w

func set_army(a) -> void:
	army = a

func set_supply(s) -> void:
	supply = s

## The army's hostility table (relations H3). Re-inject after every rebuild (H2).
func set_hostility(tbl: PackedByteArray) -> void:
	hos = tbl if tbl.size() >= FM * FM else HOS0
	_hosm.resize(FM)
	for a in FM:
		var m := 0
		for b in FM:
			if hos[a * FM + b] != 0:
				m |= 1 << b
		_hosm[a] = m

func is_hostile(a: int, b: int) -> bool:
	return a >= 0 and b >= 0 and a < FM and b < FM and hos[a * FM + b] != 0

# --- keys ------------------------------------------------------------------------------------------------------

static func tkey(tx: int, ty: int) -> int:
	return ty * W + posmod(tx, W)

static func key_tile(k: int) -> Vector2i:
	return Vector2i(k % W, k / W)

static func _find(arr: PackedInt32Array, v: int) -> int:
	var i := arr.bsearch(v)
	return i if i < arr.size() and arr[i] == v else -1

func is_empty() -> bool:
	return t_key.is_empty() and r_key.is_empty() and g_u.is_empty() and s_u.is_empty()

# --- gates -----------------------------------------------------------------------------------------------------

## True when a walker of faction `fac` may step onto (tx, ty): gates pass the owner and every faction the table
## says is not hostile to it; locked gates and walls block. No walls bound = open.
func gate_passes(tx: int, ty: int, fac: int) -> bool:
	return walls == null or walls.passable(tx, ty, fac, hos)

# --- turrets ---------------------------------------------------------------------------------------------------

## Registers the gun of the Walls.TURRET piece at (tx, ty) owned by pid. "" = ok.
func add_turret(tx: int, ty: int, pid: int, now: int, full: bool = true) -> String:
	if walls == null or walls.kind_at(tx, ty) != Walls.TURRET:
		return "no turret emplacement here"
	if walls.owner_at(tx, ty) != AD.player_faction(pid):
		return "not your emplacement"
	var k := tkey(tx, ty)
	var i := t_key.bsearch(k)
	if i < t_key.size() and t_key[i] == k:
		return "there is a turret here already"
	t_key.insert(i, k); gate[0] = 1
	t_pid.insert(i, pid)
	t_ammo.insert(i, T_CAP if full else 0)
	t_ready.insert(i, now)
	t_tgt.insert(i, -1)
	t_scan.insert(i, now)
	t_claim.insert(i, -1)
	if supply != null:
		supply.add_turret(k, now, {"ammo": T_CAP}, full)
	return ""

func remove_turret(tx: int, ty: int) -> bool:
	var i := _find(t_key, tkey(tx, ty))
	if i < 0:
		return false
	_drop_turret(i)
	return true

func _drop_turret(i: int) -> void:
	if supply != null:
		supply.remove_turret(t_key[i])
	t_key.remove_at(i); t_pid.remove_at(i); t_ammo.remove_at(i); t_ready.remove_at(i)
	t_tgt.remove_at(i); t_scan.remove_at(i); t_claim.remove_at(i)

func has_turret(tx: int, ty: int) -> bool:
	return _find(t_key, tkey(tx, ty)) >= 0

## Rounds left, -1 no turret.
func turret_ammo(tx: int, ty: int) -> int:
	var i := _find(t_key, tkey(tx, ty))
	if i < 0:
		return -1
	return int(supply.turret_amount(t_key[i], "ammo")) if supply != null else t_ammo[i]

## Own-mode ammo (tests, scenarios, cheats); clamped to [0, T_CAP].
func set_turret_ammo(tx: int, ty: int, rounds: int) -> void:
	var i := _find(t_key, tkey(tx, ty))
	if i >= 0:
		t_ammo[i] = clampi(rounds, 0, T_CAP)

## Cached target of the turret at (tx, ty), -1 none.
func turret_target(tx: int, ty: int) -> int:
	var i := _find(t_key, tkey(tx, ty))
	return -1 if i < 0 else t_tgt[i]

func _loaded(i: int) -> bool:
	return bool(supply.can_fire(t_key[i])) if supply != null else t_ammo[i] > 0

func _spend(i: int, now: int) -> bool:
	if supply != null:
		return bool(supply.fire(t_key[i], now))
	if t_ammo[i] <= 0:
		return false
	t_ammo[i] -= 1
	return true

func _piece_ok(i: int) -> bool:
	if walls == null:
		return true
	var k := t_key[i]
	return walls.kind_at(k % W, k / W) == Walls.TURRET and walls.owner_at(k % W, k / W) == AD.player_faction(t_pid[i])

func _valid_target(i: int, v: int) -> bool:
	if v < 0 or not army.is_live(v) or army.state[v] == AD.St.DOWNED:
		return false
	if hos[AD.player_faction(t_pid[i]) * FM + army.faction[v]] == 0:
		return false
	var k := t_key[i]
	var dx: int = Defs.wrap_delta_sub(army.x[v], (k % W) * AD.SUB + AD.SUB / 2)
	var dy: int = army.y[v] - ((k / W) * AD.SUB + AD.SUB / 2)
	return dx * dx + dy * dy <= T_RNG * T_RNG

## Nearest hostile live unit in reach; equal distance -> the lower unit id. -1 none.
func _scan(i: int) -> int:
	var fac := AD.player_faction(t_pid[i])
	var sp = army.spatial
	if (sp.fpres & _hosm[fac]) == 0:
		return -1
	var k := t_key[i]
	var px := (k % W) * AD.SUB + AD.SUB / 2
	var py := (k / W) * AD.SUB + AD.SUB / 2
	var cells: int = (T_RNG >> sp.shift) + 1
	var cnt: int = sp.query(px, py, cells, _buf)
	var best := -1
	var bd := T_RNG * T_RNG + 1
	var row := fac * FM
	for j in cnt:
		var v := _buf[j]
		var st: int = army.state[v]
		if st == AD.St.FREE or st == AD.St.DOWNED or hos[row + army.faction[v]] == 0:
			continue
		var dx: int = Defs.wrap_delta_sub(army.x[v], px)
		var dy: int = army.y[v] - py
		var d2 := dx * dx + dy * dy
		if d2 < bd or (d2 == bd and v < best):
			bd = d2
			best = v
	return best

func _tick_turrets(now: int) -> void:
	var i := 0
	while i < t_key.size():
		if now < t_ready[i]:
			i += 1
			continue
		var v := t_tgt[i]
		if not _valid_target(i, v):
			t_tgt[i] = -1
			if now < t_scan[i]:
				i += 1
				continue
			t_scan[i] = now + RETARGET_TICKS
			if not _piece_ok(i):
				_drop_turret(i)
				continue
			if not _loaded(i):          # an empty gun does not look for targets
				i += 1
				continue
			v = _scan(i)
			t_tgt[i] = v
			if v < 0:
				i += 1
				continue
		elif not _piece_ok(i):
			_drop_turret(i)
			continue
		if _spend(i, now):              # no round, no shot (stops at 0)
			t_ready[i] = now + T_CD
			_shoot(i, v, now)
		else:
			t_tgt[i] = -1               # out of ammo: drop the target, no rescans until reloaded
		i += 1

## One round landed on unit v: PvP gate at damage time, then the gun_turret row's damage.
func _shoot(i: int, v: int, now: int) -> void:
	var vf: int = army.faction[v]
	if AD.is_player(vf) and pvp_hit_fn.is_valid() and not bool(pvp_hit_fn.call(t_pid[i], AD.faction_pid(vf), now)):
		return
	var q := Combat.damage_q(T_DMG, T_HIT, AD.counter(AD.Cls.FIXED, army.cls[v]), maxi(0, army.arm[v] - T_PEN),
		1000, army.hpmax[v])
	var milli := q >> AD.FRAC_BITS
	if milli > 0:
		army.damage(v, milli, -1)

# --- watchtower garrison ---------------------------------------------------------------------------------------

## Puts unit u (faction fac) into the Walls.TOWER piece at (tx, ty) owned by fac. False: no tower, not yours,
## full (GARRISON_SLOTS) or u already garrisoned.
func garrison_add(tx: int, ty: int, u: int, fac: int) -> bool:
	if walls == null or walls.kind_at(tx, ty) != Walls.TOWER or walls.owner_at(tx, ty) != fac:
		return false
	if _find(g_u, u) >= 0 or garrison_count(tx, ty) >= GARRISON_SLOTS:
		return false
	var i := g_u.bsearch(u)
	g_u.insert(i, u); gate[0] = 1
	g_key.insert(i, tkey(tx, ty))
	return true

func garrison_remove(u: int) -> bool:
	var i := _find(g_u, u)
	if i < 0:
		return false
	g_u.remove_at(i)
	g_key.remove_at(i)
	return true

func garrison_count(tx: int, ty: int) -> int:
	var k := tkey(tx, ty)
	return g_key.count(k)

## Units in the tower at (tx, ty), ascending id.
func garrison_units(tx: int, ty: int) -> PackedInt32Array:
	var k := tkey(tx, ty)
	var out := PackedInt32Array()
	for i in g_u.size():
		if g_key[i] == k:
			out.append(g_u[i])
	return out

## Tower tile key unit u sits in, -1 none.
func garrison_tower(u: int) -> int:
	var i := _find(g_u, u)
	return -1 if i < 0 else g_key[i]

func _tick_garrison(now: int) -> void:
	if now % GARRISON_CHECK_TICKS != 0:
		return
	for i in range(g_u.size() - 1, -1, -1):
		var k := g_key[i]
		var u := g_u[i]
		var gone: bool = walls == null or walls.kind_at(k % W, k / W) != Walls.TOWER
		if not gone and army != null:
			gone = not army.is_live(u) or army.faction[u] != walls.owner_at(k % W, k / W)
		if gone:
			g_u.remove_at(i)
			g_key.remove_at(i)
			evicted.append(u)
	evicted.sort()

# --- spike traps -----------------------------------------------------------------------------------------------

## "" when a trap may go on (tx, ty): no walls piece and no trap there (terrain is the caller's check).
func can_add_trap(tx: int, ty: int) -> String:
	if walls != null and walls.kind_at(tx, ty) >= 0:
		return "there is a wall here"
	if _find(r_key, tkey(tx, ty)) >= 0:
		return "there is a trap here already"
	return ""

func add_trap(tx: int, ty: int, pid: int, now: int) -> String:
	var why := can_add_trap(tx, ty)
	if why != "":
		return why
	var k := tkey(tx, ty)
	var i := r_key.bsearch(k)
	r_key.insert(i, k); gate[0] = 1
	r_pid.insert(i, pid)
	r_hp.insert(i, TRAP_HP * AD.MILLI)
	r_armed.insert(i, 1)
	r_next.insert(i, now)
	r_claim.insert(i, -1)
	return ""

func remove_trap(tx: int, ty: int) -> bool:
	var i := _find(r_key, tkey(tx, ty))
	if i < 0:
		return false
	_drop_trap(i)
	return true

func _drop_trap(i: int) -> void:
	r_key.remove_at(i); r_pid.remove_at(i); r_hp.remove_at(i); r_armed.remove_at(i)
	r_next.remove_at(i); r_claim.remove_at(i)

func has_trap(tx: int, ty: int) -> bool:
	return _find(r_key, tkey(tx, ty)) >= 0

## Owner pid of the trap at (tx, ty), -1 none (wire-b8: "trap_remove" is owner-only).
func trap_pid(tx: int, ty: int) -> int:
	var i := _find(r_key, tkey(tx, ty))
	return -1 if i < 0 else r_pid[i]

## Build cost of one spike trap (Defs.BUILDINGS_ARMY.spike_trap, RES_COUNT ints; wire-b8 "trap" pays it).
static func trap_cost() -> Array:
	return Defs.BUILDINGS_ARMY["spike_trap"]["cost"]

## Removal refund of the trap at (tx, ty), the walls rule (walls.gd refund_of): cost x Walls.REFUND_PCT% x hp / hpmax
## per resource, floored (a sprung trap refunds by its hp too). Empty Array = no trap.
func trap_refund(tx: int, ty: int) -> Array:
	var i := _find(r_key, tkey(tx, ty))
	if i < 0:
		return []
	var c := trap_cost()
	var out: Array = []
	out.resize(Defs.RES_COUNT)
	for r in Defs.RES_COUNT:
		out[r] = int(c[r]) * Walls.REFUND_PCT * r_hp[i] / (100 * TRAP_HP * AD.MILLI)
	return out

func trap_armed(tx: int, ty: int) -> bool:
	var i := _find(r_key, tkey(tx, ty))
	return i >= 0 and r_armed[i] != 0

## Bandit pathing (H7): true when an armed trap hostile to `fac` sits on (tx, ty) and fac can see it (creatures
## cannot).
func avoids(tx: int, ty: int, fac: int) -> bool:
	if r_key.is_empty() or fac == AD.Faction.BEAST:
		return false
	var i := _find(r_key, tkey(tx, ty))
	return i >= 0 and r_armed[i] != 0 and is_hostile(AD.player_faction(r_pid[i]), fac)

## Damage to the trap at (tx, ty) by attacker faction a_fac; PvP goes through relations.building_damage
## (others_left = the owner's standing non-HQ buildings, this one included). True when the trap broke.
func damage_trap(tx: int, ty: int, milli: int, a_fac: int, others_left: int, now: int) -> bool:
	var i := _find(r_key, tkey(tx, ty))
	if i < 0 or not _trap_hit(i, milli, a_fac, others_left, now):
		return false
	_drop_trap(i)
	return true

## damage_trap on row i without the drop (the PvP gate, then the hp): true when the trap is broken (hp <= 0).
func _trap_hit(i: int, milli: int, a_fac: int, others_left: int, now: int) -> bool:
	milli = pvp_building_milli(building_damage_fn, a_fac, r_pid[i], false, others_left, milli, now)
	if milli <= 0:
		return false
	r_hp[i] -= milli
	return r_hp[i] <= 0

## Building damage after the PvP rule: a player attacker on a player-owned structure goes through
## relations.building_damage (bound as `fn`); everything else is unchanged.
static func pvp_building_milli(fn: Callable, a_fac: int, b_pid: int, is_hq: bool, others_left: int, milli: int,
		now: int) -> int:
	if b_pid < 0 or not AD.is_player(a_fac) or not fn.is_valid():
		return milli
	return int(fn.call(AD.faction_pid(a_fac), b_pid, is_hq, others_left, milli, now))

## Instance form of pvp_building_milli through the bound relations.building_damage (combat.gd strike_wall, H5).
func building_milli(a_fac: int, b_pid: int, is_hq: bool, others_left: int, milli: int, now: int) -> int:
	return pvp_building_milli(building_damage_fn, a_fac, b_pid, is_hq, others_left, milli, now)

func _tick_traps(now: int) -> void:
	var sp = army.spatial
	var broke := false
	for i in r_key.size():
		if r_armed[i] == 0 or now < r_next[i]:
			continue
		r_next[i] = now + TRAP_SCAN_TICKS
		var fac := AD.player_faction(r_pid[i])
		if (sp.fpres & _hosm[fac]) == 0:
			continue
		var k := r_key[i]
		var tx := k % W
		var ty := k / W
		var cnt: int = sp.query(tx * AD.SUB + AD.SUB / 2, ty * AD.SUB + AD.SUB / 2, 0, _buf)
		var best := -1
		var row := fac * FM
		for j in cnt:
			var v := _buf[j]
			var st: int = army.state[v]
			if st == AD.St.FREE or st == AD.St.DOWNED or hos[row + army.faction[v]] == 0:
				continue
			if army.dom[v] != AD.Domain.LAND or posmod(army.x[v], Defs.WORLD_W_SUB) / AD.SUB != tx or army.y[v] / AD.SUB != ty:
				continue
			if best < 0 or v < best:
				best = v
		if best >= 0 and _spring(i, best, now):
			broke = true
	if broke:   # (rows leave after the scan, so the loop's indices stay valid; only a broken trap has hp <= 0)
		for i in range(r_key.size() - 1, -1, -1):
			if r_hp[i] <= 0:
				_drop_trap(i)

## Trap i fires on unit v. Returns true when v's blow back broke the trap (the caller drops it after its scan).
func _spring(i: int, v: int, now: int) -> bool:
	var vf: int = army.faction[v]
	if AD.is_player(vf) and pvp_hit_fn.is_valid() and not bool(pvp_hit_fn.call(r_pid[i], AD.faction_pid(vf), now)):
		return false
	r_armed[i] = 0
	var q := Combat.damage_q(TRAP_DMG * AD.MILLI, 10000, 100, maxi(0, army.arm[v]), 1000, army.hpmax[v])
	var milli := q >> AD.FRAC_BITS
	if milli > 0:
		army.damage(v, milli, -1)
	var j := s_u.bsearch(v)
	if j < s_u.size() and s_u[j] == v:
		s_until[j] = now + TRAP_SLOW_TICKS
	else:
		s_u.insert(j, v); gate[0] = 1
		s_until.insert(j, now + TRAP_SLOW_TICKS)
	# H5c (wire-d3): a victim still standing strikes back at the trap with one blow (combat.gd strike_wall's
	# maths, no armour) through _trap_hit's PvP gate (relations.building_damage at damage time: protection,
	# offline shield, the Chill floor with others_left = the owner's buildings). Event-only cost.
	var st: int = army.state[v]
	if st == AD.St.FREE or st == AD.St.DOWNED:
		return false
	var blow := Combat.damage_q(army.dmg[v] * AD.MILLI * army.strc[v] / 1000, AD.HIT_MAX, 100, 0, 1000,
			TRAP_HP * AD.MILLI) >> AD.FRAC_BITS
	return _trap_hit(i, blow, vf, _buildings_left(r_pid[i]) if AD.is_player(vf) else 0, now)

## Player pid's standing buildings (the Chill floor's others_left), through the army's Sim back-reference (bound
## for the whole Sim tick, defences.tick included); 0 without a Sim (arena).
func _buildings_left(pid: int) -> int:
	var sm = army.sim
	if sm == null:
		return 0
	var pl = sm.player(pid)
	return pl.colony.buildings.size() if pl != null and pl.colony != null else 0

func has_slows() -> bool:
	return not s_u.is_empty()

## Movement speed percent for unit u at tick now (100 = normal).
func speed_pct(u: int, now: int) -> int:
	if s_u.is_empty():
		return 100
	var j := _find(s_u, u)
	return TRAP_SLOW_PCT if j >= 0 and now < s_until[j] else 100

func _tick_slows(now: int) -> void:
	for j in range(s_u.size() - 1, -1, -1):
		if now >= s_until[j] or (army != null and not army.is_live(s_u[j])):
			s_u.remove_at(j)
			s_until.remove_at(j)

# --- restock job (H9) ------------------------------------------------------------------------------------------

## The neediest unclaimed restock job for player pid: lowest fill % first, ties to the lower tile key. Sprung
## traps count as 0 %. Turrets only in own mode (supply unbound) and only at or below REQ_PCT. -1 none.
func job_find(pid: int) -> int:
	var best := -1
	var bp := 101
	if supply == null:
		for i in t_key.size():
			if t_pid[i] != pid or t_claim[i] >= 0 or t_ammo[i] * 100 > T_CAP * REQ_PCT:
				continue
			var p := t_ammo[i] * 100 / maxi(1, T_CAP)
			if p < bp or (p == bp and t_key[i] < best):
				bp = p
				best = t_key[i]
	for i in r_key.size():
		if r_pid[i] != pid or r_armed[i] != 0 or r_claim[i] >= 0:
			continue
		if 0 < bp or r_key[i] < best:
			bp = 0
			best = r_key[i]
	return best

## What job k needs: ["ammo", crates] for a turret, ["iron", 1] for a sprung trap, [] none.
func job_want(k: int) -> Array:
	var i := _find(t_key, k)
	if i >= 0 and supply == null:
		var gap := T_CAP - t_ammo[i]
		return ["ammo", (gap + ROUNDS_PER_AMMO - 1) / ROUNDS_PER_AMMO] if gap > 0 else []
	i = _find(r_key, k)
	if i >= 0 and r_armed[i] == 0:
		return ["iron", TRAP_REARM_IRON]
	return []

## Colonist `by` takes job k. Returns the amount to carry (0: no such job or someone else has it).
func job_claim(k: int, by: int, _now: int) -> int:
	var want := job_want(k)
	if want.is_empty():
		return 0
	var i := _find(t_key, k)
	if i >= 0:
		if t_claim[i] >= 0 and t_claim[i] != by:
			return 0
		t_claim[i] = by
		return int(want[1])
	i = _find(r_key, k)
	if r_claim[i] >= 0 and r_claim[i] != by:
		return 0
	r_claim[i] = by
	return int(want[1])

## Colonist `by` arrives at job k with n units. Returns how many were used (the rest goes back to stock).
func job_deliver(k: int, n: int, by: int, now: int) -> int:
	if n <= 0:
		return 0
	var i := _find(t_key, k)
	if i >= 0 and supply == null:
		if t_claim[i] == by:
			t_claim[i] = -1
		var used := mini(n, (T_CAP - t_ammo[i] + ROUNDS_PER_AMMO - 1) / ROUNDS_PER_AMMO)
		t_ammo[i] = mini(T_CAP, t_ammo[i] + used * ROUNDS_PER_AMMO)
		return used
	i = _find(r_key, k)
	if i < 0:
		return 0
	if r_claim[i] == by:
		r_claim[i] = -1
	if r_armed[i] != 0 or n < TRAP_REARM_IRON:
		return 0
	r_armed[i] = 1
	r_next[i] = now
	return TRAP_REARM_IRON

func job_unclaim_by(by: int) -> void:
	for i in t_claim.size():
		if t_claim[i] == by:
			t_claim[i] = -1
	for i in r_claim.size():
		if r_claim[i] == by:
			r_claim[i] = -1

# --- tick ------------------------------------------------------------------------------------------------------

## Per sim tick (H3). Skipped entirely by the sim while is_empty().
func tick(now: int) -> void:
	if not g_u.is_empty():
		_tick_garrison(now)
	if army == null:
		return
	if not t_key.is_empty():
		_tick_turrets(now)
	if not r_key.is_empty():
		_tick_traps(now)
	if not s_u.is_empty():
		_tick_slows(now)

# --- colonist enclosure ----------------------------------------------------------------------------------------

const _DX := [1, -1, 0, 0]
const _DY := [0, 0, 1, -1]

## True when a faction-`fac` walker at (tx, ty) cannot reach the edge of the (2 * radius + 1)^2 box around it
## (4-connected; walls via walls.passable with `hos`, so owner gates are open; `blocked(tx, ty) -> bool` adds
## terrain; `extra_key` is one more blocked tile, for "what if a wall goes here"). Bounded; placement-time only.
static func enclosed(w, tx: int, ty: int, fac: int, hos_tbl: PackedByteArray = PackedByteArray(),
		radius: int = ENCLOSE_RADIUS, blocked: Callable = Callable(), extra_key: int = -1) -> bool:
	var side := radius * 2 + 1
	var seen := PackedByteArray()
	seen.resize(side * side)
	var q := PackedInt32Array()
	var start := radius * side + radius
	q.append(start)
	seen[start] = 1
	var head := 0
	while head < q.size():
		var li := q[head]
		head += 1
		var lx := li % side
		var ly := li / side
		if lx == 0 or ly == 0 or lx == side - 1 or ly == side - 1:
			return false
		for d in 4:
			var nx: int = lx + _DX[d]
			var ny: int = ly + _DY[d]
			var ni := ny * side + nx
			if seen[ni] != 0:
				continue
			seen[ni] = 1
			var wx := posmod(tx + nx - radius, W)
			var wy := ty + ny - radius
			if wy < 0 or wy >= Defs.WORLD_H:
				continue
			if extra_key >= 0 and wy * W + wx == extra_key:
				continue
			if w != null and not w.passable(wx, wy, fac, hos_tbl):
				continue
			if blocked.is_valid() and bool(blocked.call(wx, wy)):
				continue
			q.append(ni)
	return true

## Ring order round a tile: E, SE, S, SW, W, NW, N, NE (even = 4-neighbours; neighbours in the list are 4-adjacent).
const _RX := [1, 1, 0, -1, -1, -1, 0, 1]
const _RY := [0, 1, 1, 1, 0, -1, -1, -1]

## Walkable for the enclosure checks: on the map, walls.passable for fac (owner gates open) and not `blocked`.
static func _open(w, wx: int, wy: int, fac: int, hos_tbl: PackedByteArray, blocked: Callable) -> bool:
	if wy < 0 or wy >= Defs.WORLD_H:
		return false
	if w != null and not w.passable(wx, wy, fac, hos_tbl):
		return false
	return not (blocked.is_valid() and bool(blocked.call(wx, wy)))

## Exact local test (wire-b8): false when blocking (tx, ty) cannot change who reaches what, i.e. its walkable
## 4-neighbours all join up through its 8-neighbour ring (one run of walkable ring tiles holds them all). A straight
## wall, a wall along a forest or a river, a piece on open ground: all false. Eight tile reads.
static func cuts(w, tx: int, ty: int, fac: int, hos_tbl: PackedByteArray = PackedByteArray(),
		blocked: Callable = Callable()) -> bool:
	var op := PackedByteArray()
	op.resize(8)
	var first_shut := -1
	for i in 8:
		if _open(w, posmod(tx + _RX[i], W), ty + _RY[i], fac, hos_tbl, blocked):
			op[i] = 1
		elif first_shut < 0:
			first_shut = i
	if first_shut < 0:
		return false            # nothing blocked round it: the ring itself goes round
	var runs := 0
	var in_run := false
	var has4 := false
	for j in range(1, 9):       # start just after a blocked ring tile, so no run wraps
		var i := (first_shut + j) % 8
		if op[i] == 1:
			if not in_run:
				in_run = true
				has4 = false
			if (i & 1) == 0:
				has4 = true
		else:
			if in_run and has4:
				runs += 1
			in_run = false
	return runs >= 2

## Placement check (H4): the first anchor tile key (ascending) that a blocking piece at (tx, ty) would newly wall
## in for faction fac, or -1. Anchors must be walkable tiles (building door tiles, the hero's tile); an anchor on
## (tx, ty) itself is skipped. wire-b8: cuts() first (exact, eight reads); only a piece that splits its ring floods,
## from each walkable 4-neighbour inside the box of half-size `radius` round the piece with the piece blocked. A
## flood that reaches the box edge (or a tile an earlier flood reached it from) is the outside; one that runs out is
## a pocket the piece closes. Nothing reaches the edge = it was all walled in already (not "newly"). The anchors
## inside a pocket are the ones closed off. Bounded; placement-time only.
static func closes_off(w, tx: int, ty: int, fac: int, anchors: PackedInt32Array,
		hos_tbl: PackedByteArray = PackedByteArray(), radius: int = ENCLOSE_RADIUS, blocked: Callable = Callable()) -> int:
	if anchors.is_empty() or not cuts(w, tx, ty, fac, hos_tbl, blocked):
		return -1
	var side := radius * 2 + 1
	var mark := PackedByteArray()     # 0 unseen, 1 outside, 2 pocket, 3 shut, 4 this flood
	mark.resize(side * side)
	var centre := radius * side + radius
	mark[centre] = 3
	var any_out := false
	var any_pocket := false
	var q := PackedInt32Array()
	for d in 4:
		var s0: int = (radius + _DY[d]) * side + radius + _DX[d]
		if mark[s0] != 0:
			continue
		if not _open(w, posmod(tx + _DX[d], W), ty + _DY[d], fac, hos_tbl, blocked):
			mark[s0] = 3
			continue
		q.clear()
		q.append(s0)
		mark[s0] = 4
		var head := 0
		var out := false
		while head < q.size() and not out:
			var li := q[head]
			head += 1
			var lx := li % side
			var ly := li / side
			if lx == 0 or ly == 0 or lx == side - 1 or ly == side - 1:
				out = true
				break
			for e in 4:
				var ni: int = (ly + _DY[e]) * side + lx + _DX[e]
				var m := mark[ni]
				if m == 1:
					out = true
					break
				if m != 0:
					continue
				if _open(w, posmod(tx + lx + _DX[e] - radius, W), ty + ly + _DY[e] - radius, fac, hos_tbl, blocked):
					mark[ni] = 4
					q.append(ni)
				else:
					mark[ni] = 3
		var to := 1 if out else 2
		for li in q:
			mark[li] = to
		if out:
			any_out = true
		else:
			any_pocket = true
	if not (any_out and any_pocket):
		return -1
	var nk := tkey(tx, ty)
	var sorted := anchors.duplicate()
	sorted.sort()
	for a in sorted:
		if a == nk:
			continue
		var dx: int = posmod(a % W - tx + W / 2, W) - W / 2
		var dy: int = a / W - ty
		if absi(dx) > radius or absi(dy) > radius:
			continue
		if mark[(dy + radius) * side + dx + radius] == 2:
			return a
	return -1

## The anchors (ascending tile keys) faction fac's walkers cannot leave right now: a fully walled area with no
## gate (or only locked / foreign gates) (H13).
static func gateless(w, fac: int, anchors: PackedInt32Array, hos_tbl: PackedByteArray = PackedByteArray(),
		radius: int = ENCLOSE_RADIUS, blocked: Callable = Callable()) -> PackedInt32Array:
	var out := PackedInt32Array()
	var sorted := anchors.duplicate()
	sorted.sort()
	for a in sorted:
		if enclosed(w, a % W, a / W, fac, hos_tbl, radius, blocked):
			out.append(a)
	return out

# --- save / hash -----------------------------------------------------------------------------------------------

## Ints only; {} when unused (the sim then writes no "defences" key).
func to_dict() -> Dictionary:
	if is_empty():
		return {}
	var t := []
	for i in t_key.size():
		t.append_array([t_key[i], t_pid[i], t_ammo[i], t_ready[i], t_tgt[i], t_scan[i], t_claim[i]])
	var r := []
	for i in r_key.size():
		r.append_array([r_key[i], r_pid[i], r_hp[i], r_armed[i], r_next[i], r_claim[i]])
	var g := []
	for i in g_u.size():
		g.append_array([g_u[i], g_key[i]])
	var s := []
	for i in s_u.size():
		s.append_array([s_u[i], s_until[i]])
	return {"v": 1, "t": t, "r": r, "g": g, "s": s}

## Drops every turret, trap, garrison and slow (packed arrays are values: reset each member).
func clear() -> void:
	t_key = PackedInt32Array(); t_pid = PackedInt32Array(); t_ammo = PackedInt32Array()
	t_ready = PackedInt32Array(); t_tgt = PackedInt32Array(); t_scan = PackedInt32Array()
	t_claim = PackedInt32Array()
	r_key = PackedInt32Array(); r_pid = PackedInt32Array(); r_hp = PackedInt32Array()
	r_armed = PackedInt32Array(); r_next = PackedInt32Array(); r_claim = PackedInt32Array()
	g_u = PackedInt32Array(); g_key = PackedInt32Array()
	s_u = PackedInt32Array(); s_until = PackedInt32Array()
	evicted = PackedInt32Array()

## Accepts {} / missing keys (old saves) and JSON floats.
func load_dict(d: Dictionary) -> void:
	clear()
	var t: Array = d.get("t", [])
	var i := 0
	while i + 6 < t.size():
		var k := int(t[i])
		var j := t_key.bsearch(k)
		if j >= t_key.size() or t_key[j] != k:
			t_key.insert(j, k); t_pid.insert(j, int(t[i + 1])); t_ammo.insert(j, int(t[i + 2])); gate[0] = 1
			t_ready.insert(j, int(t[i + 3])); t_tgt.insert(j, int(t[i + 4])); t_scan.insert(j, int(t[i + 5]))
			t_claim.insert(j, int(t[i + 6]))
		i += 7
	var r: Array = d.get("r", [])
	i = 0
	while i + 5 < r.size():
		var k := int(r[i])
		var j := r_key.bsearch(k)
		if j >= r_key.size() or r_key[j] != k:
			r_key.insert(j, k); r_pid.insert(j, int(r[i + 1])); r_hp.insert(j, int(r[i + 2])); gate[0] = 1
			r_armed.insert(j, int(r[i + 3])); r_next.insert(j, int(r[i + 4])); r_claim.insert(j, int(r[i + 5]))
		i += 6
	var g: Array = d.get("g", [])
	i = 0
	while i + 1 < g.size():
		var u := int(g[i])
		var j := g_u.bsearch(u)
		if j >= g_u.size() or g_u[j] != u:
			g_u.insert(j, u); g_key.insert(j, int(g[i + 1])); gate[0] = 1
		i += 2
	var s: Array = d.get("s", [])
	i = 0
	while i + 1 < s.size():
		var u := int(s[i])
		var j := s_u.bsearch(u)
		if j >= s_u.size() or s_u[j] != u:
			s_u.insert(j, u); s_until.insert(j, int(s[i + 1])); gate[0] = 1
		i += 2

static func from_dict(d: Dictionary):
	var x = load("res://sim/army/defences.gd").new()
	x.load_dict(d)
	return x

## The hash input; empty when unused (H12: the sim appends it only when non-empty).
func canonical() -> PackedInt32Array:
	var out := PackedInt32Array()
	if is_empty():
		return out
	out.append(t_key.size())
	for i in t_key.size():
		out.append_array([t_key[i], t_pid[i], t_ammo[i], t_ready[i], t_tgt[i], t_scan[i], t_claim[i]])
	out.append(r_key.size())
	for i in r_key.size():
		out.append_array([r_key[i], r_pid[i], r_hp[i], r_armed[i], r_next[i], r_claim[i]])
	out.append(g_u.size())
	for i in g_u.size():
		out.append_array([g_u[i], g_key[i]])
	out.append(s_u.size())
	for i in s_u.size():
		out.append_array([s_u[i], s_until[i]])
	return out
