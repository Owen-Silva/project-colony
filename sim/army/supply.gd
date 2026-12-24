extends RefCounted
## Army supply, REDUCED cut (stage 5, lane A6 army-supply; Owen 2026-12-10: v0.2.0 = turret ammo restock + squad
## food days + an out-of-supply state; depots, wagons and outposts are v0.2.1). Model: army-model 8.1-8.3.
## Every holder (a squad or a turret) carries a small resource map id -> int (food in milli-days, ammo in rounds),
## never fixed fields, so `fuel` (navy/air, army-plan s6) is one define_res() call, no code change.
##
## Rules (integers, tick-stamped, no RNG, no Dictionary iteration in rules, ascending keys):
## - A squad AT HOME (inside the colony) holds every resource at its cap; it burns nothing.
## - A squad AWAY burns each resource at `burn` units per game day (Defs.DAY_TICKS), measured from the tick it left
##   (`away_t`), so the amount at any tick is exact whatever the slice timing: floor((t - away_t) * burn / DAY).
## - Back home (set_home(sq, true, now)) it refills to cap at that tick.
## - OUT OF SUPPLY = away and any VITAL resource (food; fuel if defined vital) at 0. Entry tick = the exact first
##   tick the vital resource hits 0 (empty_tick); exit tick = the tick it is home again. Effect: morale target
##   -OUT_MORALE_BP (= AD.HUNGRY_MORALE) through squads.hungry, which morale.gd already reads (no morale.gd edit).
## - A TURRET holds ammo (cap AD gun_turret 300 by default); fire() spends 1 round and returns false at 0 (no
##   shot). At or below REQ_PCT of cap a restock REQUEST opens at once (stamped with the tick); a hauler finds it
##   (find_request), claims it (claim), and delivers (deliver), which closes it once above the threshold.
##
## Cost: tick() returns at once when no squad is away (peace, N=1: zero work). Away squads are synced on slices:
## each one once every SLICE ticks (index % SLICE == now % SLICE). Turrets need no tick at all (requests open in
## fire()). No allocation in tick(), fire(), can_fire(), find_request(), claim(), deliver() or queries;
## open_requests() / to_dict() allocate (UI / save only).
##
## Hash: canonical() is EMPTY when there are no holders, so peace and single-player hashes are unchanged.
## Save: to_dict() is {} when empty (an OPTIONAL key; absent = no supply). Ints only.
##
## HOOKS for wave 1/2 (army-wire-sim and friends; every file below is fenced from this lane):
## - H1 sim/army/army.gd: `var supply = Supply.new()`; in attach(sim) -> `supply.attach_squads(squads)` (supply
##   then writes squads.hungry / squads.food, ARMY_CONTRACT s8). tick(sim), once `now` is set, after orders ->
##   `supply.tick(now)` (the slice; returns at once with no squad away).
## - H2 sim/army/squads.gd create(fac) / destroy(s): the CALLER (army.gd spawn path / recruit.gd for player
##   squads; raid parties stay untracked in v0.2.0) -> `supply.add_squad(sq, now)` after create and
##   `supply.remove_squad(sq)` before destroy (squad ids are reused lowest-first).
## - H3 squad leave / return colony: army.gd once-a-second squad pass (or orders_army.gd tick, CHECK_EVERY slice)
##   -> `supply.set_home(sq, inside, now)` where inside = the leader is within COLONY_R tiles of the colony home
##   (wrap-aware, Defs.tkey world); set_home is a no-op when the state is unchanged, so it may be called every slice.
##   On return also `supply.top_up_units(army, sq, now)` (members' own rounds back to ammomax from the reserve).
## - H4 combat (sim/army/combat.gd strike(u, v, d2, fallback)): for F_FIXED rows (gun_turret) -> `if not
##   supply.fire(u, now): return` before the shot (an untracked turret fires as before), and mirror
##   `ammo[u] = supply.turret_amount(u, "ammo")` for the view. Defences: the wall/turret builder
##   (sim/army/walls.gd place path or colony building placement in sim/colony.gd) -> `supply.add_turret(u, now)`
##   when a turret row is spawned and `supply.remove_turret(u)` on kill/destroy.
## - H5 hauler restock job (sim/colony.gd job finder, the stage 3 `restock` job; or jobs.gd if split out):
##   `var k = supply.find_request("ammo")` (most urgent open request, -1 none) -> `n = supply.claim_request(k,
##   "ammo", colonist_id, now)` -> carry n rounds' worth of the ammo good from storage -> `supply.deliver(k, "ammo", n,
##   colonist_id, now)` (returns what fitted; the rest goes back to storage). A colonist that dies or drops the job
##   -> `supply.unclaim_by(colonist_id)`.
## - H6 morale (sim/army/morale.gd ~173, unchanged): it already applies AD.HUNGRY_MORALE when squads.hungry[sq] != 0;
##   H1's attach_squads makes supply set that flag. A later morale lane may read `supply.morale_bp(sq)` instead.
##   Never both (double count).
## - H7 save / hash (sim/sim.gd to_dict / from_dict / state_array, or army.gd to_dict / canonical): save
##   "army_supply" = supply.to_dict() ONLY when not supply.is_empty(); load with supply.load_dict(d) when the key is
##   present (absent = a fresh Supply); state_array appends supply.canonical() ONLY when non-empty.
## - H8 view / UI (game/map_army_layer.gd overlay, ui/squad_panel.gd): read is_out / out_flag / amount / days_left
##   / open_requests (red = out of supply, "no ammo" badge = not can_fire). Read-only.
## - H9 navy/air (v0.2.1): `supply.define_res("fuel", burn_per_day, vital, req_pct)` at startup and per-holder caps
##   {"fuel": n}; nothing else changes.
##
## v0.2.1 lane L8 (army-modern 3.5 / 8.1): the registry's `src` column, FUEL + the arms ammo rows, the priority order
## and the kit-to-ammo map.
## - REG (code constant, append only) lists every row the game knows: id, src, burn, vital, pct, prio, per.
##   src = where a refill comes from: SRC_NONE (free, the v0.2.0 rule), a colony `Defs.Res` id (0..SRC_ARMS-1), or
##   SRC_ARMS + an armoury arms id (grade 0; ammo is grade 0 only). per = row units per 1 good (fuel: 100 fuel
##   points per FUEL, = the vehicle depot), 0 = never drawn from stock. src / prio / per derive from the id, so they
##   are never saved or hashed.
## - Rows are defined LAZILY: _init still defines only "food" and "ammo" exactly as v0.2.0, and a modern row
##   (fuel, arrows, shot, shells, cartridges, rockets) enters the registry the first time a holder gets a cap for it.
##   So a supply that never sees a modern unit saves and hashes byte for byte as before.
## - Kit-to-ammo: kind_ammo(kind) = the first ammo id (ARROWS..ROCKETS) in the unit row's kit, else the ammo of its
##   first weapon (WEAPON_AMMO), else -1. ammo_row(arms_id) = the registry id of that ammo good.
## - Fitting: a squad LEAVING home is fitted from its live members (through the attached army) when one of them
##   needs a modern row (an era 1+ ammo good, or a vehicle tank): one cap per kit ammo row = the sum of those
##   members' ammomax (one reload each), and "fuel" = the sum of the vehicles' fuelmax (one tank each). Era 0 squads
##   are never fitted and keep the v0.2.0 "ammo" reserve. In a fitted squad every member draws its own kit row;
##   elsewhere (and for kitless rows) the legacy "ammo" row.
## - Priority order (3.4 "when public stores are short"): PRIO_FOOD (soldiers' food) < PRIO_FIELD (squad ammo and
##   fuel) < PRIO_TURRET (turret ammo) < PRIO_ARMS_ORDER (new arms orders, industry's pass). Every refill loop here
##   walks the rows in prio_order (prio, then id), and a squad's food comes before its ammo and fuel.
## - Stock hook: `stock_take: Callable(pid, src, n) -> taken` (n goods). While it is unset every refill is free (the
##   v0.2.0 rule: arena, tests, and the game until a later lane wires it). When set, a squad coming home refills its
##   rows with per > 0 from stock (priority order) and top_up_units draws the members' rounds (kit good) and fuel
##   (FUEL) from stock at home. stock_taker(weakref(sim)) builds that Callable on the colony stores (colony_take).
## - Repair parts: parts_taker(weakref(sim)) builds the Callable for vehicles.gd `parts_take` (sim.gd wires it):
##   PARTS from the faction's colony stock (Colony.withdraw); no sim / colony / player faction = free (returns n).

const Defs = preload("res://sim/defs.gd")
const AD = preload("res://sim/army/army_defs.gd")
const Outposts = preload("res://sim/outposts.gd")

# --- Tunables (recommended answers; Owen has not ruled on them yet) ---
const DAY := Defs.DAY_TICKS
const SLICE := 30                        # each away squad is synced once every SLICE ticks (1 s at 30 TPS)
const SQUAD_FOOD_CAP := 3000             # milli-days: 3 days of food when a squad leaves (army-model 8.1)
const SQUAD_AMMO_CAP := 120              # reserve rounds a squad carries for top_up_units (4 x 30-round soldiers)
const TURRET_AMMO_CAP := 300             # = AD gun_turret "ammo"
const REQ_PCT := 50                      # a turret asks for a restock at or below this % of cap
const OUT_MORALE_BP := AD.HUNGRY_MORALE  # morale target penalty while out of supply (army-model 8.2: -1500 bp)
const SAVE_V := 1

enum Kind { SQUAD, TURRET }

# --- Resource registry (data; append-only at runtime) ---
var res_late := PackedByteArray()       # 1 = a row a holder brought in (_forget_late), 0 = defined at startup
var res_ids := PackedStringArray()
var res_burn := PackedInt32Array()       # units per game day while away (squads only)
var res_vital := PackedInt32Array()      # 1 = reaching 0 while away means out of supply
var res_pct := PackedInt32Array()        # turret restock threshold, % of cap
var _res_idx := {}                       # id -> index
var _res_sorted := PackedInt32Array()    # indices in ascending id order (hash / save order)
var R := 0
# L8 columns (derived from the id through REG; runtime only, never saved or hashed)
var res_src := PackedInt32Array()        # SRC_NONE, a Defs.Res id, or SRC_ARMS + arms id
var res_prio := PackedInt32Array()       # PRIO_* (refill order when stores are short)
var res_per := PackedInt32Array()        # row units per 1 good drawn from stock, 0 = never from stock
var _res_prio := PackedInt32Array()      # indices in (prio, id) order: every refill loop walks this

const SRC_NONE := -1
const SRC_ARMS := 1000                   # src >= SRC_ARMS: armoury arms id (src - SRC_ARMS); below: a Defs.Res id
const PRIO_FOOD := 0                     # soldiers' food (vital)
const PRIO_FIELD := 1                    # then squad ammo and fuel resupply
const PRIO_TURRET := 2                   # then turret ammo
const PRIO_ARMS_ORDER := 3               # then new arms orders (industry's claim pass reads this constant)
const FUEL_PER_GOOD := 100               # fuel points per 1 FUEL good (= the vehicle depot, army-modern 7.1)

## The row registry, append only: [id, src, burn per day, vital, restock pct, prio, per].
## "food": soldiers eat at home from the colony already, so the field ration refills free (per 0) as in v0.2.0.
## "ammo": the v0.2.0 generic reserve (era 0 squads, turrets' rounds); free. Turret goods are walls/defences'.
const REG := [
	["food", Defs.Res.FOOD, 1000, true, REQ_PCT, PRIO_FOOD, 0],
	["ammo", SRC_NONE, 0, false, REQ_PCT, PRIO_FIELD, 0],
	["fuel", Defs.Res.FUEL, 0, false, REQ_PCT, PRIO_FIELD, FUEL_PER_GOOD],
	["arrows", SRC_ARMS + AD.Arm.ARROWS, 0, false, REQ_PCT, PRIO_FIELD, 1],
	["shot", SRC_ARMS + AD.Arm.SHOT, 0, false, REQ_PCT, PRIO_FIELD, 1],
	["shells", SRC_ARMS + AD.Arm.SHELLS, 0, false, REQ_PCT, PRIO_FIELD, 1],
	["cartridges", SRC_ARMS + AD.Arm.CARTRIDGES, 0, false, REQ_PCT, PRIO_FIELD, 1],
	["rockets", SRC_ARMS + AD.Arm.ROCKETS, 0, false, REQ_PCT, PRIO_FIELD, 1],
]
const AMMO_FIRST := AD.Arm.ARROWS
const AMMO_LAST := AD.Arm.ROCKETS
const AMMO_ROWS := ["arrows", "shot", "shells", "cartridges", "rockets"]   # index = arms id - AMMO_FIRST
## Kit-to-ammo fallback for a kit that names a weapon but no ammo good: arms id -> ammo arms id (-1 none).
const WEAPON_AMMO := [
	-1, -1, -1, -1, AD.Arm.ARROWS, AD.Arm.ARROWS,                                  # SPEAR SWORD AXE SHIELD BOW CROSSBOW
	AD.Arm.SHOT, AD.Arm.SHOT, AD.Arm.SHOT, -1, AD.Arm.SHELLS, AD.Arm.SHELLS,                # MUSKET RIFLE PISTOL GRENADE CANNON MORTAR
	AD.Arm.CARTRIDGES, AD.Arm.CARTRIDGES, AD.Arm.CARTRIDGES, AD.Arm.ROCKETS, AD.Arm.SHELLS, -1,   # AR MG SNIPER RL ARTY MINE
	-1, -1, -1, -1, -1,                                                      # the ammo goods themselves
	AD.Arm.CARTRIDGES, AD.Arm.CARTRIDGES, AD.Arm.SHELLS, AD.Arm.SHELLS, AD.Arm.SHELLS,      # ARMORED_CAR APC LIGHT HEAVY SP_ARTY
]
static var _kind_ammo := PackedInt32Array()   # kind -> ammo arms id (-1); built once from AD.UNITS (code data)

var stock_take := Callable()             # (pid, src, n goods) -> taken; unset = every refill is free

# --- Holders: structure of arrays, h = 0..nh-1 (compact, swap-remove; order NEVER used by rules) ---
var nh := 0
var h_kind := PackedInt32Array()
var h_key := PackedInt32Array()
var away_t := PackedInt32Array()         # squads: tick it left home, -1 = home
var stamp := PackedInt32Array()          # squads: tick amt was last settled
var out := PackedInt32Array()            # squads: 1 = out of supply (cached; exact query: is_out)
var out_t := PackedInt32Array()          # squads: exact entry tick of the current out state, -1
# flat per-holder-per-resource arrays, index h * R + r
var amt := PackedInt32Array()
var cap := PackedInt32Array()
var req := PackedInt32Array()            # turrets: open request amount (0 = none)
var claim := PackedInt32Array()          # turrets: claiming hauler id, -1 none
var req_t := PackedInt32Array()          # turrets: tick the request opened, -1

var _sq := {}                            # squad id -> h
var _tu := {}                            # turret key -> h
var _sq_keys := PackedInt32Array()       # ascending
var _tu_keys := PackedInt32Array()       # ascending
var _away := PackedInt32Array()          # ascending squad ids that are away (the slice list)

var squads_ref = null                    # squads.gd object (H1); supply writes hungry / food when set
const ROW_KEY := 1 << 30                 # = combat.gd SUP_ROW: army turret row u's key is ROW_KEY + u (sorts last)
## Perf gate (lane army-perf-n1): gate[0] != 0 once a key >= ROW_KEY (an army turret row) entered _tu_keys (load
## included). Never cleared, so gate[0] == 0 implies not has_rows(); each colony holds this same Array (by
## reference) and tests gate[0] (a typed member read) before calling has_rows(). Not saved, not hashed.
var gate: Array = [0]
var _army_w: WeakRef = null              # wire-d4: the army (weak: army owns this object), runtime only, never saved

func _init() -> void:
	define_res("food", 1000, true, REQ_PCT)
	define_res("ammo", 0, false, REQ_PCT)

# --- Registry -------------------------------------------------------------------------------------------

## Defines (or retunes; do it at startup, a retune re-rates burn since away_t) a resource. burn = units per game day while a squad is away; vital = 0 means out of
## supply; pct = turret restock threshold. Returns its index. A new id widens every holder (amount 0, cap 0).
func define_res(id: String, burn: int, vital: bool, pct: int = REQ_PCT) -> int:
	if _res_idx.has(id):
		var r0: int = _res_idx[id]
		res_burn[r0] = maxi(0, burn); res_vital[r0] = 1 if vital else 0; res_pct[r0] = clampi(pct, 0, 100)
		return r0
	var old := R
	R += 1
	res_ids.append(id); res_burn.append(maxi(0, burn)); res_vital.append(1 if vital else 0)
	res_pct.append(clampi(pct, 0, 100)); res_late.append(0)
	var g := reg_index(id)   # L8 columns from the id (unknown ids: free, field priority)
	res_src.append(int(REG[g][1]) if g >= 0 else SRC_NONE)
	res_prio.append(int(REG[g][5]) if g >= 0 else PRIO_FIELD)
	res_per.append(int(REG[g][6]) if g >= 0 else 0)
	_res_idx[id] = old
	var ids: Array = Array(res_ids)
	ids.sort()
	_res_sorted.resize(R)
	_res_prio.resize(0)
	for i in R:
		_res_sorted[i] = _res_idx[ids[i]]
	for p in PRIO_ARMS_ORDER + 1:   # (prio, id): a stable pass per priority over the id order
		for i in R:
			if res_prio[_res_sorted[i]] == p:
				_res_prio.append(_res_sorted[i])
	if nh > 0:
		_restride(old)
	return old

## L8: index of `id` in REG, -1 = not a known row.
static func reg_index(id: String) -> int:
	for g in REG.size():
		if REG[g][0] == id:
			return g
	return -1

## L8: defines a REG row with its table defaults (no-op when defined). Returns its index, -1 = not in REG.
func ensure_res(id: String) -> int:
	var r := res_index(id)
	if r >= 0:
		return r
	var g := reg_index(id)
	if g < 0:
		return -1
	return _define_late(id, int(REG[g][2]), bool(REG[g][3]), int(REG[g][4]))

## A row a holder brings in while the game runs (or a save does), not one of the startup.
func _define_late(id: String, burn: int, vital: bool, pct: int) -> int:
	var fresh := not _res_idx.has(id)
	var r := define_res(id, burn, vital, pct)
	if fresh:
		res_late[r] = 1
	return r

## Nothing is tracked any more, so nothing is saved: the rows holders brought in go too. Kept, they were in the hash again
## with the next squad, and a friend who joined in between did not have them (orbit-3).
func _forget_late() -> void:
	if not res_late.has(1):
		return
	var keep: Array = []
	for r in R:
		if res_late[r] == 0:
			keep.append([res_ids[r], res_burn[r], res_vital[r] != 0, res_pct[r]])
	R = 0
	res_ids.clear(); res_burn.clear(); res_vital.clear(); res_pct.clear(); res_late.clear()
	res_src.clear(); res_prio.clear(); res_per.clear()
	_res_idx.clear()
	for k in keep:
		define_res(k[0], k[1], k[2], k[3])

## L8: the src of row `id` (SRC_NONE = free / unknown), from REG even before the row is defined.
static func src_of(id: String) -> int:
	var g := reg_index(id)
	return int(REG[g][1]) if g >= 0 else SRC_NONE

static func src_is_arms(src: int) -> bool:
	return src >= SRC_ARMS

## Row indices in refill order (prio, then id). Read only.
func prio_order() -> PackedInt32Array:
	return _res_prio

# --- L8: kit-to-ammo map ------------------------------------------------------------------------------------

## The ammo good a kit draws: its first ammo id (ARROWS..ROCKETS), else its first weapon's ammo, else -1.
static func kit_ammo(kit: Array) -> int:
	for a in kit:
		if int(a) >= AMMO_FIRST and int(a) <= AMMO_LAST:
			return int(a)
	for a in kit:
		var w := int(a)
		if w >= 0 and w < WEAPON_AMMO.size() and int(WEAPON_AMMO[w]) >= 0:
			return int(WEAPON_AMMO[w])
	return -1

## kit_ammo of unit row `kind` (cached once; AD.UNITS is code data). -1 = draws no ammo good.
static func kind_ammo(kind: int) -> int:
	if _kind_ammo.size() != AD.UNITS.size():
		var t := PackedInt32Array()
		t.resize(AD.UNITS.size())
		for k in AD.UNITS.size():
			t[k] = kit_ammo(AD.UNITS[k].get("kit", []))
		_kind_ammo = t
	return _kind_ammo[kind] if kind >= 0 and kind < _kind_ammo.size() else -1

## The registry id of ammo arms id `a` ("" = not an ammo good).
static func ammo_row(a: int) -> String:
	return AMMO_ROWS[a - AMMO_FIRST] if a >= AMMO_FIRST and a <= AMMO_LAST else ""

## The registry id of unit kind's ammo good ("" = none).
static func kind_ammo_row(kind: int) -> String:
	return ammo_row(kind_ammo(kind))

## The row member u of squad holder h draws its rounds from: its kit row when the squad holds a cap of it (a
## fitted squad), else the legacy "ammo" reserve.
func _unit_row(h: int, kind: int) -> int:
	var id := kind_ammo_row(kind)
	if id != "":
		var r := res_index(id)
		if r >= 0 and cap[h * R + r] > 0:
			return r
	return res_index("ammo")

## Squad sq's row for a unit of `kind` ("ammo" when unfitted). UI / combat read this to show the right row.
func unit_row_id(sq: int, kind: int) -> String:
	var h: int = _sq.get(sq, -1)
	if h < 0:
		return "ammo"
	var r := _unit_row(h, kind)
	return res_ids[r] if r >= 0 else "ammo"

func res_index(id: String) -> int:
	return _res_idx.get(id, -1)

func _restride(old: int) -> void:
	var flats := ["amt", "cap", "req", "claim", "req_t"]
	for f in flats:
		var a: PackedInt32Array = get(f)
		var b := PackedInt32Array()
		b.resize(nh * R)
		b.fill(-1 if f == "claim" or f == "req_t" else 0)
		for h in nh:
			for r in old:
				b[h * R + r] = a[h * old + r]
		set(f, b)

# --- Holders --------------------------------------------------------------------------------------------

func _new_holder(kind: int, key: int) -> int:
	var h := nh
	nh += 1
	h_kind.append(kind); h_key.append(key); away_t.append(-1); stamp.append(0); out.append(0); out_t.append(-1)
	for r in R:
		amt.append(0); cap.append(0); req.append(0); claim.append(-1); req_t.append(-1)
	return h

func _drop_holder(h: int) -> void:
	var last := nh - 1
	if h != last:
		h_kind[h] = h_kind[last]; h_key[h] = h_key[last]; away_t[h] = away_t[last]; stamp[h] = stamp[last]
		out[h] = out[last]; out_t[h] = out_t[last]
		for r in R:
			var i := h * R + r
			var j := last * R + r
			amt[i] = amt[j]; cap[i] = cap[j]; req[i] = req[j]; claim[i] = claim[j]; req_t[i] = req_t[j]
		if h_kind[h] == Kind.SQUAD:
			_sq[h_key[h]] = h
		else:
			_tu[h_key[h]] = h
	nh = last
	for f in ["h_kind", "h_key", "away_t", "stamp", "out", "out_t"]:
		var a: PackedInt32Array = get(f)
		a.resize(nh)
		set(f, a)   # wire-c: write back (a packed array read through get() may be a copy)
	for f in ["amt", "cap", "req", "claim", "req_t"]:
		var a: PackedInt32Array = get(f)
		a.resize(nh * R)
		set(f, a)
	if nh == 0:
		_forget_late()

func _set_caps(h: int, caps: Dictionary, full: bool) -> void:
	for id in caps:                      # caps come from the caller; unknown ids are defined (REG defaults, else no burn, not vital)
		var r := res_index(String(id))
		if r < 0 and ensure_res(String(id)) < 0:
			r = _define_late(String(id), 0, false, REQ_PCT)
	for id in caps:
		var i := h * R + res_index(String(id))
		cap[i] = maxi(0, int(caps[id]))
		amt[i] = cap[i] if full else 0

static func _ins(a: PackedInt32Array, v: int) -> void:
	var i := a.bsearch(v)
	if i >= a.size() or a[i] != v:
		a.insert(i, v)

static func _del(a: PackedInt32Array, v: int) -> void:
	var i := a.bsearch(v)
	if i < a.size() and a[i] == v:
		a.remove_at(i)

## Tracks squad `sq` (at home, full). caps: {id: cap}; default food 3 days + SQUAD_AMMO_CAP rounds.
func add_squad(sq: int, now: int, caps: Dictionary = {}) -> void:
	if _sq.has(sq):
		return
	var h := _new_holder(Kind.SQUAD, sq)
	stamp[h] = now
	_sq[sq] = h
	_ins(_sq_keys, sq)
	_set_caps(h, caps if not caps.is_empty() else {"food": SQUAD_FOOD_CAP, "ammo": SQUAD_AMMO_CAP}, true)
	_write_squad(h)

func remove_squad(sq: int) -> void:
	var h: int = _sq.get(sq, -1)
	if h < 0:
		return
	_sq.erase(sq)
	_del(_sq_keys, sq)
	_del(_away, sq)
	_drop_holder(h)

## Tracks turret `key` (any stable int: the F_FIXED unit id). caps default {"ammo": TURRET_AMMO_CAP}.
func add_turret(key: int, now: int, caps: Dictionary = {}, full: bool = true) -> void:
	if _tu.has(key):
		return
	var h := _new_holder(Kind.TURRET, key)
	stamp[h] = now
	_tu[key] = h
	_ins(_tu_keys, key); gate[0] = gate[0] | int(key >= ROW_KEY)
	_set_caps(h, caps if not caps.is_empty() else {"ammo": TURRET_AMMO_CAP}, full)
	for r in R:
		_check_req(h, r, now)

func remove_turret(key: int) -> void:
	var h: int = _tu.get(key, -1)
	if h < 0:
		return
	_tu.erase(key)
	_del(_tu_keys, key)
	_drop_holder(h)

func is_empty() -> bool:
	return nh == 0

func has_squad(sq: int) -> bool:
	return _sq.has(sq)

func has_turret(key: int) -> bool:
	return _tu.has(key)

# --- wire-d4 (Left 7): army turret rows (keys >= ROW_KEY) restocked by colony haulers ----------------------------

## army.gd _init: rows' owner / tile / ammo mirror are read through a weak ref (no RefCounted cycle).
func attach_army(a) -> void:
	_army_w = weakref(a)

## Some army turret row is tracked (O(1): ascending keys, rows sort last). False = the row paths cost nothing.
func has_rows() -> bool:
	var nk := _tu_keys.size()
	return nk > 0 and _tu_keys[nk - 1] >= ROW_KEY

## The pid owning army turret row `key` (its faction's player), -1 = not a live player row / no army.
func row_pid(key: int) -> int:
	if key < ROW_KEY or _army_w == null:
		return -1
	var A = _army_w.get_ref()
	var u := key - ROW_KEY
	if A == null or u >= int(A.n) or not A.is_live(u):
		return -1
	return AD.faction_pid(int(A.faction[u]))

## The tile an army turret row stands on, (-1, -1) when gone (the hauler then drops the job).
func row_tile(key: int) -> Vector2i:
	if row_pid(key) < 0:
		return Vector2i(-1, -1)
	var A = _army_w.get_ref()
	return Defs.key_tile(int(A.tk[key - ROW_KEY]))

## Fill of resource `id` at turret `key` in basis points (find_request's order), 10001 = untracked.
func fill_bp(key: int, id: String) -> int:
	var h: int = _tu.get(key, -1)
	var r := res_index(id)
	if h < 0 or r < 0 or cap[h * R + r] <= 0:
		return 10001
	return amt[h * R + r] * 10000 / cap[h * R + r]

## The most urgent open, unclaimed `id` request among player pid's army turret rows (lowest fill, ties to the lower
## key: find_request's order), -1 none. Scans only the row keys (bsearch to the first ROW_KEY).
func own_row_request(pid: int, id: String = "ammo") -> int:
	var r := res_index(id)
	if r < 0 or pid < 0:
		return -1
	var best := -1
	var best_bp := 10001
	var nk := _tu_keys.size()
	for j in range(_tu_keys.bsearch(ROW_KEY), nk):
		var key: int = _tu_keys[j]
		var i: int = _tu[key] * R + r
		if req[i] > 0 and claim[i] < 0 and cap[i] > 0:
			var bp := amt[i] * 10000 / cap[i]
			if bp < best_bp and row_pid(key) == pid:
				best_bp = bp
				best = key
	return best

## A delivery re-arms the army row: its unit ammo mirrors the supply (combat H4 sets 0 when dry; _act reads ammo).
func _mirror_row(key: int, a: int) -> void:
	if _army_w == null:
		return
	var A = _army_w.get_ref()
	var u := key - ROW_KEY
	if A != null and u < int(A.n) and A.is_live(u):
		A.ammo[u] = a

# --- Squads: burn, home, out of supply --------------------------------------------------------------------

## Burn units of resource r accrued from away_t to tick t (exact, monotone in t).
func _f(h: int, r: int, t: int) -> int:
	return (t - away_t[h]) * res_burn[r] / DAY

func _cur(h: int, r: int, now: int) -> int:
	var i := h * R + r
	if away_t[h] < 0 or res_burn[r] == 0 or now <= stamp[h]:
		return amt[i]
	return maxi(0, amt[i] - (_f(h, r, now) - _f(h, r, stamp[h])))

## First tick resource r of holder h is 0 (exact), -1 = never (home or no burn). amt already 0 -> stamp.
func _empty_tick(h: int, r: int) -> int:
	var b := res_burn[r]
	if away_t[h] < 0 or b == 0:
		return -1
	var a := amt[h * R + r]
	if a <= 0:
		return stamp[h]
	var k := a + _f(h, r, stamp[h])
	return away_t[h] + (k * DAY + b - 1) / b

## Moves the stored amounts to tick `now` (records the exact out-of-supply entry first).
func _settle(h: int, now: int) -> void:
	if away_t[h] < 0 or now <= stamp[h]:
		return
	_mark_out(h, now)
	for r in R:
		amt[h * R + r] = _cur(h, r, now)
	stamp[h] = now

## Earliest vital empty tick that is <= now, -1 none.
func _vital_empty_by(h: int, now: int) -> int:
	var best := -1
	for r in R:
		if res_vital[r] == 0 or cap[h * R + r] == 0:
			continue
		var e := _empty_tick(h, r)
		if e >= 0 and e <= now and (best < 0 or e < best):
			best = e
	return best

func _mark_out(h: int, now: int) -> void:
	if out[h] != 0:
		return
	var e := _vital_empty_by(h, now)
	if e >= 0:
		out[h] = 1
		out_t[h] = e

func _write_squad(h: int) -> void:
	if squads_ref == null:
		return
	var sq := h_key[h]
	if sq < 0 or sq >= squads_ref.n or squads_ref.alive[sq] == 0:
		return
	squads_ref.hungry[sq] = out[h]
	var rf := res_index("food")
	if rf >= 0:
		squads_ref.food[sq] = _cur(h, rf, stamp[h]) / 10      # squads.food is food days x 100

## H1: supply writes squads.hungry / squads.food (ARMY_CONTRACT s8) on every change it makes.
func attach_squads(s) -> void:
	squads_ref = s

## H3: home = inside the colony. Leaving starts the burn clock; returning refills to cap and ends out of supply
## at exactly `now`. Same state = no-op. navy-n6: `ob` > 0 = a ship squad coming home to that outpost's dock /
## harbour: its stock rows (fuel, the ammo goods) refill from that outpost's store, not the colony stock.
func set_home(sq: int, home: bool, now: int, ob: int = 0) -> void:
	var h: int = _sq.get(sq, -1)
	if h < 0 or (away_t[h] < 0) == home:
		return
	if home:
		_settle(h, now)
		away_t[h] = -1
		stamp[h] = now
		out[h] = 0
		out_t[h] = -1
		var pid := _sq_pid(sq)
		for r in _res_prio:   # L8: priority order; rows with a stock source draw from the stores when hooked
			var i := h * R + r
			if amt[i] < cap[i]:
				amt[i] += _port_units(pid, ob, r, cap[i] - amt[i]) if ob > 0 else _stock_units(pid, r, cap[i] - amt[i])
		_del(_away, sq)
	else:
		_fit(h, sq)   # (still at home: away_t is -1 while fitting)
		away_t[h] = now
		stamp[h] = now
		_ins(_away, sq)
	_write_squad(h)

## L8: the pid that owns squad sq (through the attached army), -1 = none / bandits / no army.
func _sq_pid(sq: int) -> int:
	if _army_w == null:
		return -1
	var A = _army_w.get_ref()
	if A == null or sq < 0 or sq >= A.squads.n:
		return -1
	return AD.faction_pid(A.squads.faction[sq])

## L8: up to n units of row r for pid's holder. Free (= n) while stock_take is unset or the row has no stock source;
## else ceil(n / per) goods from the stores, and what they cover (fuel: 100 points per FUEL, the rest is spilt).
func _stock_units(pid: int, r: int, n: int) -> int:
	if n <= 0:
		return 0
	if not stock_take.is_valid() or res_src[r] == SRC_NONE or res_per[r] <= 0:
		return n
	var per := res_per[r]
	var got: int = stock_take.call(pid, res_src[r], (n + per - 1) / per)
	return mini(n, maxi(0, got) * per)

## navy-n6: as _stock_units, but out of the store of pid's outpost `ob` (outpost_take; the src key as given). Rows
## with no stock source stay free. No army / sim = free, as outpost_take.
func _port_units(pid: int, ob: int, r: int, n: int) -> int:
	if n <= 0:
		return 0
	if res_src[r] == SRC_NONE or res_per[r] <= 0:
		return n
	var A = _army_w.get_ref() if _army_w != null else null
	var per := res_per[r]
	var got := outpost_take(A.sim if A != null and "sim" in A else null, pid, ob, res_src[r], (n + per - 1) / per)
	return mini(n, maxi(0, got) * per)

## L8: fits squad holder h (leaving home) from its live members: one reload per kit ammo row and one tank of fuel,
## only when a member needs a modern row (an ammo good past ARROWS, or a vehicle tank). An era 0 squad keeps only the
## v0.2.0 rows. Rows it held before keep what they had (home already refilled them); a grown cap is filled from the
## stores (or free). No army attached (tests, the bare supply) = no fitting.
func _fit(h: int, sq: int) -> void:
	if _army_w == null:
		return
	var A = _army_w.get_ref()
	if A == null or not ("kind" in A) or sq < 0 or sq >= A.squads.members.size():
		return
	var want := fit_caps(A, sq)
	var old := {}   # row id -> amount held (only rows fitted before; read before any restride)
	for g in range(2, REG.size()):
		var r0 := res_index(String(REG[g][0]))
		if r0 >= 0 and cap[h * R + r0] > 0:
			old[String(REG[g][0])] = amt[h * R + r0]
			cap[h * R + r0] = 0
			amt[h * R + r0] = 0
	if want.is_empty():
		return
	var pid := _sq_pid(sq)
	for g in range(2, REG.size()):   # REG order: fuel, then the ammo goods
		var id := String(REG[g][0])
		var c := want[g]
		if c <= 0:
			continue
		var r := ensure_res(id)
		var i := h * R + r
		cap[i] = c
		amt[i] = mini(c, int(old.get(id, 0)))
		amt[i] += _stock_units(pid, r, c - amt[i])

## What squad sq packs when it leaves home, one number per REG row (fuel, then the ammo goods; the first two rows stay 0):
## one reload per gun and one tank of fuel. Empty = nobody in it needs a modern row.
static func fit_caps(A, sq: int) -> PackedInt32Array:
	var want := PackedInt32Array()
	want.resize(REG.size())
	var modern := false
	var has_fuel: bool = "fuelmax" in A
	for u in A.squads.members[sq]:
		var a := kind_ammo(A.kind[u])
		if a >= AMMO_FIRST:
			want[a - AMMO_FIRST + 3] += maxi(0, A.ammomax[u])
			if a > AMMO_FIRST:
				modern = true
		if has_fuel and A.fuelmax[u] > 0:
			want[2] += A.fuelmax[u]
			modern = true
	return want if modern else PackedInt32Array()

func is_away(sq: int) -> bool:
	var h: int = _sq.get(sq, -1)
	return h >= 0 and away_t[h] >= 0

## Exact amount of resource `id` a squad holds at tick `now` (turrets: turret_amount).
func amount(sq: int, id: String, now: int) -> int:
	var h: int = _sq.get(sq, -1)
	var r := res_index(id)
	return 0 if h < 0 or r < 0 else _cur(h, r, now)

func cap_of(sq: int, id: String) -> int:
	var h: int = _sq.get(sq, -1)
	var r := res_index(id)
	return 0 if h < 0 or r < 0 else cap[h * R + r]

## Food left in whole game days x 100 (UI).
func days_left(sq: int, now: int) -> int:
	return amount(sq, "food", now) / 10

## First tick resource `id` runs out while away, -1 = never / home.
func empty_tick(sq: int, id: String) -> int:
	var h: int = _sq.get(sq, -1)
	var r := res_index(id)
	return -1 if h < 0 or r < 0 else _empty_tick(h, r)

## Exact: away and a vital resource is 0 at tick `now`.
func is_out(sq: int, now: int) -> bool:
	var h: int = _sq.get(sq, -1)
	if h < 0 or away_t[h] < 0:
		return false
	if out[h] != 0:
		return true
	return _vital_empty_by(h, now) >= 0

## Cached out flag (as of the squad's last slice / event): what morale and the view read.
func out_flag(sq: int) -> bool:
	var h: int = _sq.get(sq, -1)
	return h >= 0 and out[h] != 0

## Exact entry tick of the current out-of-supply state, -1 = not out (as of the last sync).
func out_since(sq: int) -> int:
	var h: int = _sq.get(sq, -1)
	return -1 if h < 0 else out_t[h]

## H6: morale target penalty (bp, positive = subtract) from the cached flag. Exact variant: morale_bp_at.
func morale_bp(sq: int) -> int:
	return OUT_MORALE_BP if out_flag(sq) else 0

func morale_bp_at(sq: int, now: int) -> int:
	return OUT_MORALE_BP if is_out(sq, now) else 0

## Takes up to n units of resource `id` from a squad (field use: ammo top-ups, fuel). Returns what was taken.
func draw(sq: int, id: String, n: int, now: int) -> int:
	var h: int = _sq.get(sq, -1)
	var r := res_index(id)
	if h < 0 or r < 0 or n <= 0:
		return 0
	_settle(h, now)
	var i := h * R + r
	var take := mini(n, amt[i])
	amt[i] -= take
	if away_t[h] >= 0 and res_vital[r] != 0 and amt[i] == 0 and cap[i] > 0 and out[h] == 0:
		out[h] = 1
		out_t[h] = now
	_write_squad(h)
	return take

## H3: tops up the squad members' own rounds (army.ammo up to ammomax, ascending unit id). Home: free (the colony
## store); away: from the squad's "ammo" reserve. Returns rounds handed out. `army` = the army object (units rows
## + squads.members). navy-n5b: `ob` > 0 = the squad is a ship squad home at that outpost's dock / harbour: its FUEL
## comes out of the outpost's store (outpost_take), as freight and recruits there; 0 = the colony stock (as before).
## navy-n6: its AMMO too (the kit's ammo good, key SRC_ARMS + arms id in that store), never the colony arms stock.
func top_up_units(army, sq: int, now: int, ob: int = 0) -> int:
	var h: int = _sq.get(sq, -1)
	if h < 0:
		return 0
	var home := away_t[h] < 0
	var mem: PackedInt32Array = army.squads.members[sq]
	var given := 0
	var has_kind: bool = "kind" in army          # (test doubles carry only squads / ammo / ammomax)
	var has_fuel: bool = "fuelmax" in army
	var pid: int = AD.faction_pid(army.squads.faction[sq]) if home and stock_take.is_valid() else -1
	var rf := res_index("fuel")
	var opid: int = AD.faction_pid(army.squads.faction[sq]) if home and ob > 0 else -1
	for u in mem:
		var kind: int = army.kind[u] if has_kind else -1
		var want: int = army.ammomax[u] - army.ammo[u]
		if want > 0:
			var got := 0
			if home and ob > 0:   # navy-n6: an outpost port: that outpost's store (kitless rounds stay free)
				var a := kind_ammo(kind)
				got = want if a < 0 else mini(want, maxi(0, outpost_take(army.sim if "sim" in army else null, opid, ob, SRC_ARMS + a, want)))
			elif home:   # L8: the colony store: the kit's ammo good when hooked, else free
				var a := kind_ammo(kind)
				got = want if a < 0 or not stock_take.is_valid() else mini(want, maxi(0, int(stock_take.call(pid, SRC_ARMS + a, want))))
			else:
				var r := _unit_row(h, kind) if has_kind else res_index("ammo")
				got = draw(sq, res_ids[r], want, now)
			if got > 0:
				army.ammo[u] = army.ammo[u] + got
				given += got
		if has_fuel and army.fuelmax[u] > 0:   # L8: vehicles refuel (home: FUEL goods / free; away: the squad's tank)
			var need: int = army.fuelmax[u] - army.fuel[u]
			if need > 0:
				var f := 0
				if home and ob > 0:
					var og := outpost_take(army.sim if "sim" in army else null, opid, ob, Defs.Res.FUEL, (need + FUEL_PER_GOOD - 1) / FUEL_PER_GOOD)
					f = mini(need, maxi(0, og) * FUEL_PER_GOOD)
				elif home:
					f = need if not stock_take.is_valid() else mini(need, maxi(0, int(stock_take.call(pid, Defs.Res.FUEL, (need + FUEL_PER_GOOD - 1) / FUEL_PER_GOOD))) * FUEL_PER_GOOD)
				elif rf >= 0 and cap[h * R + rf] > 0:
					f = draw(sq, "fuel", need, now)
				if f > 0:
					army.fuel[u] = army.fuel[u] + f
	return given

# --- L8: colony stock hooks (sim.gd wires them; static, so the Callables never hold the Sim) -------------------

## n goods of `src` (a Defs.Res id, or SRC_ARMS + arms id at grade 0) out of pid's colony stores. Returns how many
## it took. No sim / player / colony, or a non-player pid (bandits) = free (n): the arena and the bare tests.
static func colony_take(sim, pid: int, src: int, n: int) -> int:
	if n <= 0:
		return 0
	if sim == null or pid < 0 or src == SRC_NONE:
		return n
	var p = sim.player(pid)
	if p == null or p.colony == null:
		return n
	if src >= SRC_ARMS:
		return 0 if p.colony.arms == null else int(p.colony.arms.take(src - SRC_ARMS, 0, n))
	return int(p.colony.withdraw(src, n))

## navy-n5b: n goods of `src` (a Defs.Res id) out of the store of pid's outpost `ob` (Outposts.store_take). Returns
## how many it took. No sim / player / colony = free (n), as colony_take.
static func outpost_take(sim, pid: int, ob: int, src: int, n: int) -> int:
	if n <= 0:
		return 0
	if sim == null or pid < 0:
		return n
	var p = sim.player(pid)
	if p == null or p.colony == null:
		return n
	return int(Outposts.store_take(p.colony, ob, src, n))

## vehicles.gd `parts_take` (fac, n) -> taken: PARTS out of the faction's colony stores (1 PARTS = PARTS_HP hp).
## Holds only a WeakRef to the sim (no Sim <-> Army cycle); a freed sim = free.
static func parts_taker(sim_w: WeakRef) -> Callable:
	return func(fac: int, n: int) -> int:
		return colony_take(sim_w.get_ref() if sim_w != null else null, AD.faction_pid(fac), Defs.Res.PARTS, n)

## `stock_take` (pid, src, n) -> taken on pid's colony stores (a later lane wires it; while unset refills are free).
static func stock_taker(sim_w: WeakRef) -> Callable:
	return func(pid: int, src: int, n: int) -> int:
		return colony_take(sim_w.get_ref() if sim_w != null else null, pid, src, n)

# --- Turrets: ammo, fire, restock requests ----------------------------------------------------------------

func _check_req(h: int, r: int, now: int) -> void:
	var i := h * R + r
	if req[i] == 0 and cap[i] > 0 and amt[i] * 100 <= cap[i] * res_pct[r]:
		req[i] = cap[i] - amt[i]
		req_t[i] = now

func turret_amount(key: int, id: String) -> int:
	var h: int = _tu.get(key, -1)
	var r := res_index(id)
	return 0 if h < 0 or r < 0 else amt[h * R + r]

## H4: a tracked turret fires only with ammo. Untracked keys are not supply's business (true).
func can_fire(key: int) -> bool:
	var h: int = _tu.get(key, -1)
	if h < 0:
		return true
	return amt[h * R + res_index("ammo")] > 0

## H4: spends one round; false = no shot (dry). Opens a restock request when it crosses REQ_PCT.
func fire(key: int, now: int) -> bool:
	var h: int = _tu.get(key, -1)
	if h < 0:
		return true
	var r := res_index("ammo")
	var i := h * R + r
	if amt[i] <= 0:
		return false
	amt[i] -= 1
	_check_req(h, r, now)
	return true

## H5: the most urgent open, unclaimed request for resource `id` (lowest fill %, ties to the lower key); -1 none.
func find_request(id: String = "ammo") -> int:
	var r := res_index(id)
	if r < 0:
		return -1
	var best := -1
	var best_bp := 10001
	for key in _tu_keys:
		var i: int = _tu[key] * R + r
		if req[i] > 0 and claim[i] < 0:
			var bp := amt[i] * 10000 / cap[i]
			if bp < best_bp:
				best_bp = bp
				best = key
	return best

## Open request amount (0 = none) and its claimer (-1 none).
func request_amount(key: int, id: String) -> int:
	var h: int = _tu.get(key, -1)
	var r := res_index(id)
	return 0 if h < 0 or r < 0 else req[h * R + r]

func claimed_by(key: int, id: String) -> int:
	var h: int = _tu.get(key, -1)
	var r := res_index(id)
	return -1 if h < 0 or r < 0 else claim[h * R + r]

## H5: a hauler takes the request; returns the amount to bring (cap - current), 0 = nothing to claim.
func claim_request(key: int, id: String, by: int, now: int) -> int:
	var h: int = _tu.get(key, -1)
	var r := res_index(id)
	if h < 0 or r < 0 or by < 0:
		return 0
	var i := h * R + r
	if req[i] <= 0 or claim[i] >= 0:
		return 0
	req[i] = cap[i] - amt[i]
	claim[i] = by
	req_t[i] = now
	return req[i]

## H5: hauler `by` delivers n units; returns what fitted (the rest stays with the hauler). Clears the claim; the
## request closes when the turret is above its threshold, else stays open (unclaimed) for the remainder.
func deliver(key: int, id: String, n: int, by: int, now: int) -> int:
	var h: int = _tu.get(key, -1)
	var r := res_index(id)
	if h < 0 or r < 0 or n <= 0:
		return 0
	var i := h * R + r
	var put := mini(n, cap[i] - amt[i])
	amt[i] += put
	if claim[i] == by or claim[i] < 0:
		claim[i] = -1
	req[i] = 0
	req_t[i] = -1
	_check_req(h, r, now)
	if key >= ROW_KEY and put > 0 and id == "ammo":
		_mirror_row(key, amt[i])   # wire-d4: a dry army turret row fires again
	return put

func unclaim(key: int, id: String) -> void:
	var h: int = _tu.get(key, -1)
	var r := res_index(id)
	if h >= 0 and r >= 0:
		claim[h * R + r] = -1

## H5: a hauler died or dropped its job: every claim it holds reopens.
func unclaim_by(by: int) -> void:
	for i in claim.size():
		if claim[i] == by:
			claim[i] = -1

## UI / debug only (allocates): [{key, res, amount, by, t}] ascending key then id.
func open_requests() -> Array:
	var outv: Array = []
	for key in _tu_keys:
		var h: int = _tu[key]
		for r in _res_sorted:
			var i := h * R + r
			if req[i] > 0:
				outv.append({"key": key, "res": res_ids[r], "amount": req[i], "by": claim[i], "t": req_t[i]})
	return outv

# --- Slice ------------------------------------------------------------------------------------------------

## H1: once per tick. Zero work with no squad away. Each away squad is synced once every SLICE ticks: the cached
## out flag (with its exact entry tick) and squads.hungry / squads.food.
func tick(now: int) -> void:
	var na := _away.size()
	if na == 0:
		return
	var i := now % SLICE
	while i < na:
		var h: int = _sq[_away[i]]
		_mark_out(h, now)
		if squads_ref != null:
			_write_food_now(h, now)
		i += SLICE

func _write_food_now(h: int, now: int) -> void:
	var sq := h_key[h]
	if sq < 0 or sq >= squads_ref.n or squads_ref.alive[sq] == 0:
		return
	squads_ref.hungry[sq] = out[h]
	var rf := res_index("food")
	if rf >= 0:
		squads_ref.food[sq] = _cur(h, rf, now) / 10

# --- Save / hash ------------------------------------------------------------------------------------------

func _res_map(flat: PackedInt32Array, h: int) -> Dictionary:
	var m := {}
	for r in _res_sorted:
		m[res_ids[r]] = flat[h * R + r]
	return m

## {} when empty. Ints and strings only; holders in ascending key order; maps keyed by resource id.
func to_dict() -> Dictionary:
	if nh == 0:
		return {}
	var res: Array = []
	for r in R:
		res.append([res_ids[r], res_burn[r], res_vital[r], res_pct[r]])
	var sqs: Array = []
	for sq in _sq_keys:
		var h: int = _sq[sq]
		sqs.append([sq, away_t[h], stamp[h], out[h], out_t[h], _res_map(amt, h), _res_map(cap, h)])
	var tus: Array = []
	for key in _tu_keys:
		var h: int = _tu[key]
		tus.append([key, _res_map(amt, h), _res_map(cap, h), _res_map(req, h), _res_map(claim, h), _res_map(req_t, h)])
	return {"v": SAVE_V, "res": res, "sq": sqs, "tu": tus}

func _load_map(flat: PackedInt32Array, h: int, m: Dictionary) -> void:
	for id in m:
		var r := res_index(String(id))
		if r >= 0:
			flat[h * R + r] = int(m[id])

## Replaces the state with a to_dict() result (JSON floats are cast). Resources the code defines but the save
## lacks stay at 0 for every loaded holder.
func load_dict(d: Dictionary) -> void:
	nh = 0
	for f in ["h_kind", "h_key", "away_t", "stamp", "out", "out_t", "amt", "cap", "req", "claim", "req_t", "_sq_keys", "_tu_keys", "_away"]:
		var a: PackedInt32Array = get(f)
		a.resize(0)
		set(f, a)   # wire-c: write back (see _drop_holder)
	_sq.clear()
	_tu.clear()
	_forget_late()
	if d.is_empty():
		return
	for row in d.get("res", []):
		_define_late(String(row[0]), int(row[1]), int(row[2]) != 0, int(row[3]))
	for row in d.get("sq", []):
		var sq := int(row[0])
		var h := _new_holder(Kind.SQUAD, sq)
		_sq[sq] = h
		_ins(_sq_keys, sq)
		away_t[h] = int(row[1]); stamp[h] = int(row[2]); out[h] = int(row[3]); out_t[h] = int(row[4])
		_load_map(amt, h, row[5]); _load_map(cap, h, row[6])
		if away_t[h] >= 0:
			_ins(_away, sq)
	for row in d.get("tu", []):
		var key := int(row[0])
		var h := _new_holder(Kind.TURRET, key)
		_tu[key] = h
		_ins(_tu_keys, key); gate[0] = gate[0] | int(key >= ROW_KEY)
		_load_map(amt, h, row[1]); _load_map(cap, h, row[2]); _load_map(req, h, row[3])
		_load_map(claim, h, row[4]); _load_map(req_t, h, row[5])

static func from_dict(d: Dictionary):
	var s = load("res://sim/army/supply.gd").new()
	s.load_dict(d)
	return s

## Hash input: EMPTY with no holders. Resources in ascending id order (with their rules), squads then turrets
## in ascending key order.
func canonical() -> PackedInt32Array:
	var c := PackedInt32Array()
	if nh == 0:
		return c
	c.append(0x53555031)                 # "SUP1"
	c.append(R)
	for r in _res_sorted:
		c.append(res_ids[r].hash()); c.append(res_burn[r]); c.append(res_vital[r]); c.append(res_pct[r])
	c.append(_sq_keys.size())
	for sq in _sq_keys:
		var h: int = _sq[sq]
		c.append(sq); c.append(away_t[h]); c.append(stamp[h]); c.append(out[h]); c.append(out_t[h])
		for r in _res_sorted:
			c.append(amt[h * R + r]); c.append(cap[h * R + r])
	c.append(_tu_keys.size())
	for key in _tu_keys:
		var h: int = _tu[key]
		c.append(key)
		for r in _res_sorted:
			var i := h * R + r
			c.append(amt[i]); c.append(cap[i]); c.append(req[i]); c.append(claim[i]); c.append(req_t[i])
	return c
