extends RefCounted
## Colony side of the army (stage 5, army wave 1 lane army-barracks / A4): who of this colony is a soldier.
## A recruit is a colonist taken OUT of the labour pool: its agent dict leaves `colony.agents` (so no job, haul,
## economy or labour loop ever sees it) and is kept here untouched until discharge puts it back; `pop` still
## counts it (`count()`). NO army cap (Owen): the only limit is the pop floor (Barracks.work_floor), so the
## colony always keeps able workers. Training is tick-stamped (graduation tick); ranks live in the army rows
## (xp / rank) and follow Barracks.rank_of.
## One object per colony, `colony.mil`, created by the first recruit and dropped (null) when the last soldier
## leaves, so an unused colony pays nothing and saves / hashes exactly as before.
## Every call site the sim needs (commands, tick, death hook, colony.gd one-liners, save / hash): the HOOKS FOR
## WAVE 1 header in sim/army/barracks.gd (B1-B7). Static entry points below take the colony object.
##   cmd_recruit(colony, army, cmd, pid, now) -> String     recruit(colony, army, pid, barracks_id, cls, n, now)
##   cmd_discharge(colony, army, cmd, pid) -> String        discharge(colony, army, ids)
##   tick(colony, army, now)                                on_unit_dead(colony, u, cause) ; rekey(colony, a, b)
##   count(colony) ; population(colony) ; labour(colony) ; soldiers(colony) -> PackedInt32Array (ascending)
##   load_from(d) -> ColonyArmy or null ; to_dict() ; is_empty() ; canonical() -> PackedInt32Array
## Determinism: integers only; soldiers keyed by army unit id, always walked in ascending id order.
##
## v0.2.1 lane L5 (army-modern 3.5, 3.6, 6.1, 9.1): arms.
##   arms_init(colony) / arms_load(colony, d_arms, d_market) / arms_tick(colony, now)   colony.arms (the armoury,
##     sim/army/arms.gd), colony.arms_market (sim/army/arms_market.gd) and colony.arms_host (ArmsHost below; the
##     market holds it by WeakRef, so the colony keeps it). Saved / hashed under "arms" / "arms_market" only when
##     non-empty (old saves load with an empty armoury and market; existing hashes stay byte-identical).
##   Kit: a recruit takes its class kit (AD "kit" column) from colony.arms at enlistment, best grade first; the main
##     weapon's grade goes to army.qual[u]. No kit in stock = E_ARMS ("needs 1 musket (0 in the armoury)"); militia,
##     medic and engineer carry none. Discharge returns the kit at the grades taken; death loses it.
##   retrain(colony, army, ids, cls, now): old kit back, new kit taken, 1 day, rank and xp kept (same arm or a
##     later era). Guns and vehicles ("crew" classes) draft AD crew citizens per piece (vehicles at the vehicle
##     depot, 2 days); a crewed vehicle that dies leaves its crew in bail_wait until bail_out() turns them into
##     30 % hp troopers at the wreck (army.veh bail-out records); crew without a record die with the vehicle.
##   set_loadout(colony, squad, classes) / loadout_view / kit_gaps: squad loadouts (up to 12 class slots); a new
##     recruit fills the lowest squad with an empty slot of its class before its auto squad.

const B = preload("res://sim/army/barracks.gd")
const AD = preload("res://sim/army/army_defs.gd")
const CommandsArmy = preload("res://sim/army/commands_army.gd")   # retrain in a tower: the new row climbs back in
const Families = preload("res://sim/families.gd")
const ArmsScr = preload("res://sim/army/arms.gd")
const MarketScr = preload("res://sim/army/arms_market.gd")
const Charter = preload("res://sim/charter.gd")
const Defs = preload("res://sim/defs.gd")
const Outposts = preload("res://sim/outposts.gd")      # navy-n5: an outpost port's store feeds its ships
const Ships = preload("res://sim/army/ship.gd")         # navy-n5: Ships.find_water (the launch tile)
const Supply = preload("res://sim/army/supply.gd")      # navy-n5: FUEL_PER_GOOD
const Air = preload("res://sim/army/air.gd")            # navy-n3: park a new plane on its airport

const SELF_PATH := "res://sim/colony_army.gd"   # load(), not preload: a script cannot preload itself

## Record fields (one Array per soldier, keyed by army unit id).
const R_CLS := 0         # Barracks.CLASSES index
const R_BAR := 1         # barracks building id it was recruited at
const R_T0 := 2          # tick recruited
const R_GRAD := 3        # graduation tick; -1 = trained
const R_AGENT := 4       # the colonist dict, kept as it left colony.agents
const R_KIT := 5         # L5: flat [item, grade, item, grade, ...] arms this soldier holds; [] none
const R_CREW := 6        # L5: the other crew colonists of a gun / vehicle (R_AGENT is the first); [] none

var sol := {}                                    # unit id -> record
var sq: Array = [-1, -1, -1]                     # auto squad per class group (melee, ranged, medic), -1 none
var next_grad := -1                              # derived: lowest pending graduation tick, -1 none (never saved)
var lo := {}                                     # L5: squad id -> Array of CLASSES indices (loadout slots)
var bail_wait := {}                              # L5: dead vehicle row -> its crew colonists (same tick; not saved)
var xheads := 0                                  # L5 derived (_refresh_grad, never saved): colonists beyond one per record

func count() -> int:
	return sol.size()

## Colonists held as soldiers: one per record plus gun / vehicle crews and crews waiting to bail out (L5).
func heads() -> int:
	return sol.size() + xheads

func is_empty() -> bool:
	return sol.is_empty() and lo.is_empty() and bail_wait.is_empty()

func ids() -> PackedInt32Array:
	var out := PackedInt32Array()
	for k in sol:
		out.append(int(k))
	out.sort()
	return out

# --- Colony queries ----------------------------------------------------------------------------------------

static func count_of(c) -> int:
	return 0 if c.mil == null else c.mil.count()

## Pop including soldiers (what colony.population() returns once hook B5 is in).
static func population(c) -> int:
	return c.agents.size() + (0 if c.mil == null else c.mil.heads())

## Able workers in the labour pool: adults and elders who are not down (soldiers are not in agents).
static func labour(c) -> int:
	var n := 0
	for a in c.agents:
		if Families.can_work(a) and not bool(a.get("down", false)):
			n += 1
	return n

## Soldier unit ids of this colony, ascending.
static func soldiers(c) -> PackedInt32Array:
	return PackedInt32Array() if c.mil == null else c.mil.ids()

# --- Recruit -----------------------------------------------------------------------------------------------

static func cmd_recruit(c, army, cmd: Dictionary, pid: int, now: int) -> String:
	var e := B.validate(cmd)
	if e != "":
		return e
	return recruit(c, army, pid, int(cmd.barracks), String(cmd.cls), int(cmd.n), now)

## Draft n colonists at barracks `bid` as class `cls`. All or nothing; "" or the refusal reason.
## Picks idle able adults first (ascending agent id), then employed ones (ascending id); never children, the
## downed, or anyone carrying goods.
static func recruit(c, army, pid: int, bid: int, cls: String, n: int, now: int) -> String:
	var ci := B.cls_index(cls)
	if ci < 0:
		return B.E_CLASS
	if B.is_air_cls(ci) and not B.AIR_RECRUIT:
		return B.E_AIR                 # navy-n5: the one air switch (N3 flips B.AIR_RECRUIT)
	if n < 1 or n > B.RECRUIT_MAX_PER_CMD:
		return B.E_COUNT
	var bar = c.building(bid)
	if B.is_depot_cls(ci):
		var ed := B.depot_refusal(ci, bar)
		if ed != "":
			return ed
	elif not B.is_barracks(bar):
		return B.E_BARRACKS
	var tech: String = _tech_of(ci)
	if tech != "" and not c.tech.unlocked(tech):
		return B.E_TECH % c.tech.name_of(tech)
	var crew := B.crew_of_cls(ci)
	var heads := n * crew
	var floor_ := B.work_floor(population(c))
	if labour(c) - heads < floor_:
		return B.E_FLOOR % floor_
	var arms = arms_of(c)
	var kit := B.kit_of_cls(ci)
	var ek := kit_refusal(arms, kit, n, {})
	if ek != "":
		return ek
	var port := {}                     # navy-n5: {"ob": outpost bid or 0, "at": launch water tile, "fuel": goods}
	if B.is_port_cls(ci):
		port = _port_site(c, army, bar, B.is_air_cls(ci))
		if B.is_air_cls(ci) and int(port.pid) == 0:
			return B.E_PORT_OPEN % "airport"   # navy-n10: no port id (army.sim unbound, or not registered): never unbased
		if (port.at as Vector2i).x < 0:
			return B.E_PORT_WATER
		if B.is_air_cls(ci):
			var ef := Air.berth_refusal(army, army.sim.transport.ports[int(port.pid)], n)   # navy-n10: DT.PORT_BERTHS
			if ef != "":
				return ef
		port.fuel = n * B.fuel_goods_of_cls(ci, Supply.FUEL_PER_GOOD)
		var have := _port_fuel(c, int(port.ob))
		if have < int(port.fuel):
			return B.E_FUEL % [int(port.fuel), have]
	var picks: Array = []
	for pass_ in 2:
		for a in c.agents:
			if picks.size() >= heads:
				break
			if (int(a.b) == 0) != (pass_ == 0):
				continue
			if not Families.can_work(a) or bool(a.get("down", false)) or int(a.get("carry", -1)) >= 0:
				continue
			picks.append(a)
	if picks.size() < heads:
		return B.E_NO_WORKER
	if not port.is_empty() and int(port.fuel) > 0 and _port_take_fuel(c, int(port.ob), int(port.fuel)) < int(port.fuel):
		return B.E_FUEL % [int(port.fuel), _port_fuel(c, int(port.ob))]   # (never: _port_fuel said enough)
	if c.mil == null:
		c.mil = load(SELF_PATH).new()
	var m = c.mil
	var fac := AD.player_faction(pid)
	var g := B.group_of(ci)
	while m.sq.size() <= g:
		m.sq.append(-1)
	var unit: String = B.CLASSES[ci].unit
	var grad := now + B.CREW_TICKS if B.is_crewed(ci) else B.train_end(now)
	for i in n:
		var a: Dictionary = picks[i * crew]
		var rest: Array = []
		for j in range(1, crew):
			rest.append(picks[i * crew + j])
		_draft(c, a)
		for b in rest:
			_draft(c, b)
		var s := _loadout_squad(m, army, ci)
		if s < 0 and army != null and B.is_air_cls(ci):
			s = _air_squad(army, fac, int(port.pid))   # navy-n10: an auto squad per airport, not one for every plane
		if s < 0:
			s = int(m.sq[g])
			if army != null and (s < 0 or not army.squads.is_live(s) or army.squads.size(s) >= B.SQUAD_SIZE):
				s = army.squads.create(fac)
				m.sq[g] = s
		var u: int
		if army == null:
			u = _free_key(m)
		elif not port.is_empty():      # navy-n5: launched on the port's water (crews walk aboard; no land spawn)
			var at: Vector2i = port.at
			u = army.spawn(unit, fac, at.x * AD.SUB + AD.SUB / 2, at.y * AD.SUB + AD.SUB / 2, s)
			if B.is_air_cls(ci):
				Air.park(army, u, int(port.pid))   # navy-n3: its home airport (air.gd lands, refuels and returns here)
		else:
			u = army.spawn(unit, fac, int(a.x), int(a.y), s)
		var kr := take_kit(arms, kit)
		_set_qual(army, u, kr)
		m.sol[u] = [ci, bid, now, grad, a, kr, rest]
	m._refresh_grad()
	return ""

## navy-n10 (the ship rule: an auto squad, a new one once it holds SQUAD_SIZE; most realistic: a wing is one airfield's
## planes): the lowest live squad of faction fac whose rows are all planes based at port pid, with room; else a new one.
## An AIR_ORDER then moves one airport's planes, never every plane the colony has.
static func _air_squad(army, fac: int, pid: int) -> int:
	var cnt := {}
	var other := {}
	for u in army.n:
		if army.state[u] == AD.St.FREE:
			continue
		var q: int = army.squad[u]
		if q < 0:
			continue
		if army.mover[u] == AD.Mover.FLY and army.base[u] == pid and army.faction[u] == fac:
			cnt[q] = int(cnt.get(q, 0)) + 1
		else:
			other[q] = true
	var best := -1
	for q: int in cnt:
		if not other.has(q) and int(cnt[q]) < B.SQUAD_SIZE and army.squads.is_live(q) and (best < 0 or q < best):
			best = q
	return best if best >= 0 else army.squads.create(fac)

## navy-n5: where class rows trained at port building `b` start. ob = the bid of the own outpost whose store feeds the
## port (the transport registry's "ob", exactly as freight; 0 = a home port, fed from the colony stores); at = the open
## water tile ships launch on (the port's berth, else the nearest water within 8 tiles; (-1, -1) = none).
## navy-n3: planes (air) park on the airport's berth itself, the runway's far end (a dry tile), no water search.
static func _port_site(c, army, b: Dictionary, air: bool = false) -> Dictionary:
	var ob := 0
	var berth := Vector2i(-1, -1)
	var sim = army.sim if army != null and "sim" in army else null
	var tr = sim.transport if sim != null and "transport" in sim else null
	var pid: int = tr.port_of_building(int(b.id)) if tr != null else 0
	if pid != 0:
		ob = int(tr.ports[pid].get("ob", 0))
		berth = tr.ports[pid].berth
	elif c.has_method("transport_site"):
		berth = c.transport_site(String(b.kind), int(b.x), int(b.y)).berth
		ob = _claim_ob(c, b)
	var at := Vector2i(-1, -1)
	if air:
		at = berth
	elif army != null and army.los != null and army.los.world != null and berth.x >= 0:
		at = Ships.find_water(army.los, berth.x, berth.y, 8)
	elif army == null:
		at = berth
	return {"ob": ob, "at": at, "fuel": 0, "pid": pid}

## navy-n5 (no transport registry yet: tests, a port not registered): transport._claim_of's rule. Any footprint tile
## in the home square = a home port (0); else the first footprint tile (row order) inside an own claim names it.
static func _claim_ob(c, b: Dictionary) -> int:
	if not ("home" in c):
		return 0
	var ob := 0
	for oy in int(b.h):
		for ox in int(b.w):
			var t := Vector2i(posmod(int(b.x) + ox, Defs.WORLD_W), int(b.y) + oy)
			if Defs.tile_dist(t, c.home) <= Defs.COLONY_RADIUS:
				return 0
			if ob == 0:
				ob = maxi(0, Outposts.outpost_at(c, t))
	return ob

## navy-n5: FUEL goods the port can hand out now: its outpost's store, or the colony's free (unreserved, public) stock.
static func _port_fuel(c, ob: int) -> int:
	var r := int(Defs.Res.FUEL)
	if ob > 0:
		return int(Outposts.store_of(c, ob).get(r, 0))
	if not ("stock" in c) or r >= (c.stock as Array).size():
		return 0
	var have: int = maxi(0, int(c.stock[r]) - int(c.stock_reserved[r]))
	var ct = c.get("cit")
	return mini(have, int(ct.held(0, r))) if ct != null else have

static func _port_take_fuel(c, ob: int, n: int) -> int:
	var r := int(Defs.Res.FUEL)
	return Outposts.store_take(c, ob, r, n) if ob > 0 else int(c.withdraw(r, n))

## Take colonist a out of the labour pool (its job, task, path and building slot freed).
static func _draft(c, a: Dictionary) -> void:
	var busy: bool = int(a.b) != 0 or not (a.get("task", {}) as Dictionary).is_empty()
	if busy:
		if c.has_method("_release"):
			c._release(a)             # same as colony._kill: frees reservations of the current task
		if int(a.b) != 0:
			var wb = c.building(int(a.b))
			if wb != null:
				wb.workers -= 1
			a.b = 0
		a.task = {}
	if not (a.get("path", []) as Array).is_empty():
		a.path = []
	c.agents.erase(a)

# --- Arms: kit, armoury, market (L5) -------------------------------------------------------------------------

## The colony's armoury, or null (a colony object without one: test fakes).
static func arms_of(c):
	return c.get("arms") if c != null else null

## E_ARMS text for the first kit item the armoury is short of for n soldiers, or "". `back` = item -> units that
## a retrain returns first (counted as in stock).
static func kit_refusal(arms, kit: Array, n: int, back: Dictionary) -> String:
	if kit.is_empty():
		return ""
	var need := {}
	for v in kit:
		need[int(v)] = int(need.get(int(v), 0)) + n
	for v in kit:
		var item := int(v)
		var have: int = (arms.total(item) if arms != null else 0) + int(back.get(item, 0))
		if have < int(need[item]):
			return B.E_ARMS % [int(need[item]), B.arms_word(item, int(need[item])), have]
	return ""

## Take one of each kit item, best grade first: flat [item, grade, ...] (what was really taken).
static func take_kit(arms, kit: Array) -> Array:
	var out: Array = []
	if arms == null:
		return out
	for v in kit:
		var got: Array = arms.take_best(int(v), 1)
		if not got.is_empty():
			out.append(int(v)); out.append(int(got[0][0]))
	return out

## Put a soldier's kit back at the grades it was taken.
static func return_kit(arms, kr: Array) -> void:
	if arms == null:
		return
	for i in range(0, kr.size() - 1, 2):
		arms.add(int(kr[i]), int(kr[i + 1]), 1)

## army.qual[u] = the main weapon's grade (army-modern 3.4).
static func _set_qual(army, u: int, kr: Array) -> void:
	if army == null or kr.size() < 2:
		return
	var q = army.get("qual")
	if q != null and u >= 0 and u < q.size():
		army.qual[u] = int(kr[1])

## Create the empty armoury, market and market host (a new colony, or before a load).
static func arms_init(c) -> void:
	c.arms = ArmsScr.new()
	c.arms_host = ArmsHost.new(c)
	c.arms_market = MarketScr.new(c.arms_host)

## Load "arms" / "arms_market" (absent or {} = empty: old saves).
static func arms_load(c, da, dm) -> void:
	arms_init(c)
	if da is Dictionary and not (da as Dictionary).is_empty():
		c.arms.from_save(da)
	if dm is Dictionary and not (dm as Dictionary).is_empty():
		c.arms_market.from_save(dm)
		c.arms_market.attach(c.arms_host)

## Every sim tick (the market works only on its slow ticks and returns after one check when empty).
static func arms_tick(c, now: int, army = null) -> void:
	var mk = c.get("arms_market")
	if mk != null:
		var h = c.get("arms_host")
		if h != null:
			h.army = weakref(army) if army != null else null
		mk.slow_tick(now)

## The colony side of the arms market's host interface (arms_market.gd header). Ints only; systems a colony does
## not reach from here answer a safe default (marked DEFAULT): the lanes that own them replace these.
class ArmsHost extends RefCounted:
	const AS = preload("res://sim/army/arms.gd")
	const CH = preload("res://sim/charter.gd")
	const DF = preload("res://sim/defs.gd")
	const DC = preload("res://sim/citizens/defs_cit.gd")
	var _c: WeakRef
	var army = null                                           # WeakRef to the Army, set by arms_tick (loadout gaps)
	func _init(c) -> void:
		_c = weakref(c)
	func col():
		return _c.get_ref()
	func _b(bid: int):
		var c = col()
		return null if c == null else c.building(bid)
	func am_now() -> int:
		var c = col()
		return 0 if c == null else int(c.tick)
	func am_owner(bid: int) -> int:
		var b = _b(bid)
		if b == null:
			return -1
		var o := int(b.get("own", 0))
		return o if o != 0 else -1
	## v021-perf: true when am_owner would answer < 0 for some maker bid in rows (rows[off], rows[off + st], ...): its
	## building is gone or public (own <= 0). The market's slow tick asks this once instead of am_owner per maker and
	## runs its per-maker backstop only on true, so removals happen on the same tick in the same order.
	func am_any_lost(rows: PackedInt32Array, st: int, off: int) -> bool:
		var c = _c.get_ref()
		if c == null:
			return true
		var i := off
		var n := rows.size()
		# v021-ladder: Colony.building(id) is _by_id.get(id); read the map directly (one property read here instead
		# of a script call per maker). Same answer; a colony without the map takes the loop below.
		var by = c.get("_by_id")
		if by is Dictionary:
			var m: Dictionary = by
			while i < n:
				var b = m.get(rows[i])
				if b == null or int(b.get("own", 0)) <= 0:
					return true
				i += st
			return false
		while i < n:
			var b = c.building(rows[i])
			if b == null or int(b.get("own", 0)) <= 0:
				return true
			i += st
		return false
	func am_kind(bid: int) -> String:
		var b = _b(bid)
		return "" if b == null else String(b.get("kind", ""))
	func am_staffed(bid: int) -> int:
		var b = _b(bid)
		return 0 if b == null else int(b.get("workers", 0))
	func am_speed_bp(_bid: int) -> int:
		return 10000                                          # DEFAULT: full speed
	func am_grade(bid: int) -> int:
		return AS.grade_for(col(), bid)
	func am_has_tech(node: String) -> bool:
		var c = col()
		return c != null and c.tech.unlocked(node)
	func am_has_inputs(_bid: int, _item: int) -> bool:
		return true                                           # DEFAULT: no +1 day
	func am_dist(bid: int) -> int:
		var c = col()
		var b = _b(bid)
		if c == null or b == null:
			return -1
		var best := -1
		for o in c.buildings:
			var k := String(o.get("kind", ""))
			if (k == "barracks" or k == "vehicle_depot") and bool(o.get("done", false)):
				var d := maxi(absi(int(o.x) - int(b.x)), absi(int(o.y) - int(b.y)))
				if best < 0 or d < best:
					best = d
		return best
	func am_money() -> bool:
		return CH.chartered(col())
	func am_price(r: int) -> int:
		return int(DC.BASE_VP[r]) if r >= 0 and r < DC.BASE_VP.size() else 1   # DEFAULT: base value points
	func am_wage_day() -> int:
		return int(DC.BASE_VP[DF.Res.FOOD]) * 3                                # DEFAULT: 3 meals
	func am_vp_to_money(v: int) -> int:
		return v                                              # DEFAULT: 1 vp = 1 money
	func am_kit_gaps() -> PackedInt32Array:
		return load("res://sim/colony_army.gd").kit_gaps(col(), army.get_ref() if army != null else null)
	func am_burn(_item: int) -> int:
		return 0                                              # DEFAULT: no burn signal
	## v0.2.1 arms2: the tick the government's own workshops would finish `count` of item if Owen picked the public
	## row now, from real state. Counted shops: done, public (own 0), staffed, powered when the kind needs power, with
	## an unlocked recipe for item. Each worker runs one cycle at a time (industry.think_crafts), so a shop's rate is
	## workers / unit ticks (the market's _unit_ticks, recipe ticks over the working day). pick() appends to the public
	## queue, so the rows already in it that the same shops can make go first (count + keep shortfall, each at the
	## counted shops' combined rate for that item), then this batch, plus one day when the first counted shop can't
	## get one cycle's inputs now (industry._short: the public stockpile's share, the armoury for arms inputs).
	## Public output lands in the armoury on the spot: no cart. Integer only, buildings and queue in list order.
	## -1 = no counted shop (the Public row says the public workshops can't make it).
	func am_public_ready(item: int, count: int) -> int:
		var c = col()
		if c == null or count <= 0 or not AS.valid_item(item):
			return -1
		var mk = c.get("arms_market")
		var arms = c.get("arms")
		if mk == null or arms == null:
			return -1
		var shops: Array = []                                   # [bid, kind, workers] of the counted shops
		for b in c.buildings:
			if int(b.get("own", 0)) != 0 or not bool(b.get("done", false)) or int(b.get("workers", 0)) <= 0:
				continue
			var k := String(b.get("kind", ""))
			if not mk._is_arms_kind(k) or mk._row_for(k, item).is_empty():
				continue
			if int(DF.bdef(k).get("power_use", 0)) > 0 and int(b.get("pw", 0)) <= 0:
				continue
			shops.append([int(b.id), k, int(b.workers)])
		if shops.is_empty():
			return -1
		var t := 0
		for i in int(arms.qn):
			var qr: PackedInt32Array = arms.queue_row(i)
			var qi := int(qr[AS.QC_ITEM])
			var units := int(qr[AS.QC_COUNT]) + maxi(0, int(qr[AS.QC_KEEP]) - int(arms.total(qi)))
			if units > 0:
				t += _pub_ticks(mk, shops, qi, units)
		t += _pub_ticks(mk, shops, item, count)
		var b0 = _b(int(shops[0][0]))
		var row0: Dictionary = mk._row_for(String(shops[0][1]), item)
		if b0 != null and int(load("res://sim/industry.gd")._short(c, b0, row0)) != -2:
			t += int(DF.DAY_TICKS)               # the market's DAY
		return am_now() + t
	## Wall ticks for the counted shops to make n of item together (0 when none of them has its recipe).
	const PUB_RATE := 1000000                                # rate unit: items per PUB_RATE ticks
	func _pub_ticks(mk, shops: Array, item: int, n: int) -> int:
		var rate := 0
		for s in shops:
			var row: Dictionary = mk._row_for(String(s[1]), item)
			if not row.is_empty():
				rate += int(s[2]) * PUB_RATE / maxi(1, int(mk._unit_ticks(int(s[0]), row)))
		if rate <= 0:
			return 0
		return (n * PUB_RATE + rate - 1) / rate
	func am_arms():
		var c = col()
		return null if c == null else c.arms
	func am_wants(_hid: int) -> Array:
		return []                                             # DEFAULT: no wants (citizens lane)
	func am_spendable(r: int) -> int:
		var c = col()
		if c == null or r < 0 or r >= c.stock.size():
			return 0
		return maxi(0, int(c.stock[r]) - int(c.stock_reserved[r]))
	func am_transfer(_hid: int, r: int, n: int) -> void:
		var c = col()
		if c == null or n <= 0 or r < 0 or r >= c.stock.size():
			return
		c.stock[r] = maxi(0, int(c.stock[r]) - n)            # DEFAULT: leaves the public stockpile (no claims yet)
	func am_treasury() -> int:
		return 0                                              # DEFAULT: no treasury reach
	func am_pay_money(_bid: int, _hid: int, _amt: int) -> void:
		pass                                                  # DEFAULT
	func am_news(_text: String) -> void:
		pass                                                  # DEFAULT: no news feed here

static func _tech_of(ci: int) -> String:
	return String(B.CLASSES[ci].tech)

static func _free_key(m) -> int:
	var k := 0
	while m.sol.has(k):
		k += 1
	return k

# --- Discharge ---------------------------------------------------------------------------------------------

static func cmd_discharge(c, army, cmd: Dictionary, _pid: int) -> String:
	var e := B.validate(cmd)
	if e != "":
		return e
	var ids_: Array = []
	for v in cmd.get("ids", []):
		ids_.append(int(v))
	var s := int(cmd.get("squad", -1))
	if s >= 0 and c.mil != null and army != null:
		for u in c.mil.ids():
			if army.is_live(u) and army.squad[u] == s and not ids_.has(u):
				ids_.append(u)
	return discharge(c, army, ids_)

## Return soldiers to the labour pool. All or nothing; "" or the refusal reason. The colonist comes back
## where its soldier stands (SUB), idle, at its id-ordered place in colony.agents; xp and rank are lost.
static func discharge(c, army, ids_: Array) -> String:
	if ids_.is_empty():
		return B.E_NONE
	var m = c.mil
	var want := PackedInt32Array()
	for v in ids_:
		var u := int(v)
		if m == null or not m.sol.has(u):
			return B.E_NOT_SOLDIER
		if not want.has(u):
			want.append(u)
	want.sort()
	if army != null:
		for u in want:
			var why: String = army.discharge_block(u)     # navy-n6: nobody discharged aboard / a loaded craft at sea
			if why != "":
				return why
	var arms = arms_of(c)
	for u in want:
		var r: Array = m.sol[u]
		var a: Dictionary = r[R_AGENT]
		m.sol.erase(u)                 # before army.kill: the death hook then finds no record
		return_kit(arms, _kit_of(r))     # L5: the kit goes back at the grades it was taken
		var all: Array = [a]
		all.append_array(_crew_of(r))
		if army != null and army.is_live(u):
			var x: int = army.x[u]
			var y: int = army.y[u]
			for b in all:
				if x != int(b.x) or y != int(b.y):
					b.x = x; b.y = y; b.px = x; b.py = y
			army.kill(u)
		for b in all:
			_insert_agent(c, b)
	m._refresh_grad()
	if m.is_empty():
		c.mil = null
	return ""

## Put a colonist back in colony.agents keeping id order.
static func _insert_agent(c, a: Dictionary) -> void:
	var id := int(a.id)
	var lo := 0
	var hi: int = c.agents.size()
	while lo < hi:
		var mid := (lo + hi) >> 1
		if int(c.agents[mid].id) < id:
			lo = mid + 1
		else:
			hi = mid
	c.agents.insert(lo, a)
	var ch = c.get("cit_host")
	if ch != null:
		ch.back(a)

# --- Tick and army events ----------------------------------------------------------------------------------

## Once per tick per colony with c.mil != null (hook B3). Returns at once until the next graduation tick.
static func tick(c, army, now: int) -> void:
	var m = c.mil
	if m == null or m.next_grad < 0 or now < m.next_grad:
		return
	for u in m.ids():
		var r: Array = m.sol[u]
		if r[R_GRAD] >= 0 and r[R_GRAD] <= now:
			r[R_GRAD] = -1
			if army != null and army.is_live(u):
				army.xp[u] = maxi(army.xp[u], B.TRAIN_XP)
				army.rank[u] = maxi(army.rank[u], B.rank_of(army.xp[u]))
	m._refresh_grad()

## A soldier's row died in battle (hook B4): the citizen is gone, so pop drops. Returns the colonist dict or {}.
static func on_unit_dead(c, u: int, cause: String = "battle") -> Dictionary:
	var m = c.mil
	if m == null or not m.sol.has(u):
		return {}
	var r: Array = m.sol[u]
	var a: Dictionary = r[R_AGENT]
	m.sol.erase(u)
	m._refresh_grad()
	if B.is_crewed(int(r[R_CLS])):
		var crew: Array = [a]
		crew.append_array(_crew_of(r))
		m.bail_wait[u] = crew          # L5: bail_out() decides who got out (the kit is lost either way)
		m._refresh_grad()              # the waiting crew still counts in pop until bail_out
		return a
	if m.is_empty():
		c.mil = null
	_gone(c, a, cause)
	return a

## A colonist died as a soldier (household and family counts as colony._kill).
static func _gone(c, a: Dictionary, cause: String) -> void:
	if c.has_method("note_death"):
		c.note_death(a, cause)
	var ch = c.get("cit_host")
	if ch != null:
		ch.removed(a)                  # citizens: the household loses a member (as colony._kill)
	var fam = c.get("families")
	if fam != null:
		fam.on_death(c, a, cause)      # lane families: yearly counts (as colony._kill)

## L5 (army-modern 6.1): crews of this colony's dead vehicles (m.bail_wait) leave through the army's bail-out records
## (flat Vehicles.BAIL_W ints: tick, faction, squad, kind, x, y, crew, row): up to `crew` of them come out as
## trooper rows at 30 % hp where the vehicle died (no kit, trained, xp kept from nobody); the rest die with it.
## Records of other factions or rows are ignored. Ascending row order.
static func bail_out(c, army, recs: PackedInt32Array, pid: int, now: int) -> void:
	var m = c.mil
	if m == null or m.bail_wait.is_empty():
		return
	var fac := AD.player_faction(pid)
	var ti := B.cls_index("trooper")
	var rows: Array = m.bail_wait.keys()
	rows.sort()
	for row in rows:
		var crew: Array = m.bail_wait[row]
		m.bail_wait.erase(row)
		var out := 0
		var x := 0
		var y := 0
		var sq := -1
		for i in range(0, recs.size() - 7, 8):
			if recs[i + 7] == int(row) and recs[i + 1] == fac:
				out = recs[i + 6]; sq = recs[i + 2]; x = recs[i + 4]; y = recs[i + 5]
				break
		for k in crew.size():
			var a: Dictionary = crew[k]
			if k >= out or army == null or ti < 0:
				_gone(c, a, "battle")
				continue
			a.x = x; a.y = y; a.px = x; a.py = y
			var s: int = sq if sq >= 0 and army.squads.is_live(sq) else army.squads.create(fac)
			var u: int = army.spawn("trooper", fac, x, y, s)
			if u < 0:
				_gone(c, a, "battle")
				continue
			army.hp[u] = maxi(1, int(army.hpmax[u]) * B.BAIL_HP_PCT / 100)
			army.xp[u] = maxi(army.xp[u], B.TRAIN_XP)
			army.rank[u] = maxi(army.rank[u], B.rank_of(army.xp[u]))
			m.sol[u] = [ti, -1, now, -1, a, [], []]
	m._refresh_grad()
	if m.is_empty():
		c.mil = null

# --- Retrain and loadouts (L5) -----------------------------------------------------------------------------------

## Retrain soldiers to class cls (army-modern 3.5): old kit returned, new kit taken (best grade first), training
## 1 day, rank and xp kept. Allowed within the same arm (melee / ranged / medic) or to a later era; never for guns
## and vehicles. All or nothing; "" or the refusal reason. The soldier gets a new army row (same place, squad,
## xp, rank); its record moves to the new id. In a tower he keeps his place there (retrain_block: not into a kind that
## cannot climb).
static func retrain(c, army, ids_: Array, cls: String, now: int) -> String:
	var ci := B.cls_index(cls)
	if ci < 0:
		return B.E_CLASS
	if ids_.is_empty():
		return B.E_NONE
	var tech: String = _tech_of(ci)
	if tech != "" and not c.tech.unlocked(tech):
		return B.E_TECH % c.tech.name_of(tech)
	var m = c.mil
	var want := PackedInt32Array()
	for v in ids_:
		var u := int(v)
		if m == null or not m.sol.has(u):
			return B.E_NOT_SOLDIER
		if not want.has(u):
			want.append(u)
	want.sort()
	var back := {}
	for u in want:
		var oc := int(m.sol[u][R_CLS])
		if B.is_crewed(ci) or B.is_crewed(oc) or oc == ci:
			return B.E_RETRAIN
		if B.group_of(oc) != B.group_of(ci) and B.era_of_cls(ci) <= B.era_of_cls(oc):
			return B.E_RETRAIN
		var why := retrain_block(army, u, ci)
		if why != "":
			return why
		var kr: Array = _kit_of(m.sol[u])
		for i in range(0, kr.size() - 1, 2):
			back[int(kr[i])] = int(back.get(int(kr[i]), 0)) + 1
	var arms = arms_of(c)
	var kit := B.kit_of_cls(ci)
	var ek := kit_refusal(arms, kit, want.size(), back)
	if ek != "":
		return ek
	var unit: String = B.CLASSES[ci].unit
	for u in want:
		var r: Array = m.sol[u]
		return_kit(arms, _kit_of(r))
		var kr := take_kit(arms, kit)
		var nu := u
		if army != null and army.is_live(u):
			nu = army.spawn(unit, army.faction[u], army.x[u], army.y[u], army.squad[u])
			if nu < 0:
				nu = u
			else:
				army.xp[nu] = army.xp[u]
				army.rank[nu] = army.rank[u]
				m.sol.erase(u)         # before army.kill: the death hook finds no record
				var tw: int = army.defences.garrison_tower(u) if army.defences != null else -1
				if tw >= 0:
					army.defences.garrison_remove(u)   # frees his place for the new row
				army.kill(u)
				if tw >= 0 and CommandsArmy.garrison_in(army, army.defences, nu, tw % Defs.WORLD_W, tw / Defs.WORLD_W, int(army.faction[nu])) != "":
					CommandsArmy.garrison_out(army, nu, 0)   # the tower is no longer his: he steps off its tile
		r[R_CLS] = ci
		r[R_T0] = now
		r[R_GRAD] = now + B.RETRAIN_TICKS
		_pad_rec(r)
		r[R_KIT] = kr
		m.sol[nu] = r
		_set_qual(army, nu, kr)
	m._refresh_grad()
	return ""

## "" when soldier u can be retrained into class ci where he is, else why not (the sim and the Retrain button ask this):
## aboard a ship his new row would stand on the water; in a tower only a kind that may stand there.
static func retrain_block(army, u: int, ci: int) -> String:
	if army == null:
		return ""
	var why: String = army.discharge_block(u)
	if why == "" and army.defences != null and army.defences.garrison_tower(u) >= 0 \
			and not (int(AD.UNITS[AD.kind_index(String(B.CLASSES[ci].unit))].cls) in AD.CLIMBERS):
		why = "that soldier is in a tower: call him down first"
	return why

## Set squad s's loadout (army-modern 3.5 squad_set "loadout"): up to LOADOUT_MAX foot class ids, slot order; [] clears.
static func set_loadout(c, s: int, classes: Array) -> String:
	if s < 0 or classes.size() > B.LOADOUT_MAX:
		return B.E_LOADOUT
	var out: Array = []
	for v in classes:
		var ci := B.cls_index(String(v)) if typeof(v) == TYPE_STRING else -1
		if ci < 0 or B.is_crewed(ci):
			return B.E_LOADOUT
		out.append(ci)
	if out.is_empty():
		if c.mil != null:
			c.mil.lo.erase(s)
			if c.mil.is_empty():
				c.mil = null
		return ""
	if c.mil == null:
		c.mil = load(SELF_PATH).new()
	c.mil.lo[s] = out
	return ""

## Soldiers of squad s by class index (ascending unit id), for slot filling.
static func _members_by_cls(m, army, s: int) -> Dictionary:
	var out := {}
	if army == null:
		return out
	for u in m.ids():
		if army.is_live(u) and army.squad[u] == s:
			var ci := int(m.sol[u][R_CLS])
			if not out.has(ci):
				out[ci] = []
			out[ci].append(u)
	return out

## The lowest live squad whose loadout has an empty slot of class ci, -1 none.
static func _loadout_squad(m, army, ci: int) -> int:
	if m.lo.is_empty() or army == null:
		return -1
	var ss: Array = m.lo.keys()
	ss.sort()
	for s in ss:
		if not army.squads.is_live(int(s)) or not (m.lo[s] as Array).has(ci):
			continue
		var have: Array = _members_by_cls(m, army, int(s)).get(ci, [])
		if (m.lo[s] as Array).count(ci) > have.size():
			return int(s)
	return -1

## Squad s's loadout slots: [[class id, unit id or -1, "" or "needs machine gun"], ...] in slot order.
static func loadout_view(c, army, s: int) -> Array:
	var out: Array = []
	if c.mil == null or not c.mil.lo.has(s):
		return out
	var mem := _members_by_cls(c.mil, army, s)
	var used := {}
	var arms = arms_of(c)
	for ci in c.mil.lo[s]:
		var have: Array = mem.get(ci, [])
		var k := int(used.get(ci, 0))
		used[ci] = k + 1
		if k < have.size():
			out.append([B.CLASSES[ci].id, int(have[k]), ""])
			continue
		var need := ""
		for item in B.kit_of_cls(ci):
			if arms == null or arms.total(int(item)) <= 0:
				need = "needs " + B.arms_word(int(item))
				break
		out.append([B.CLASSES[ci].id, -1, need])
	return out

## Arms still missing from squad loadouts (ARMS_COUNT ints; the market host's am_kit_gaps).
static func kit_gaps(c, army) -> PackedInt32Array:
	var out := PackedInt32Array()
	out.resize(ArmsScr.ARMS_COUNT)
	if c == null or c.mil == null or c.mil.lo.is_empty():
		return out
	var m = c.mil
	var ss: Array = m.lo.keys()
	ss.sort()
	for s in ss:
		var mem := _members_by_cls(m, army, int(s))
		var per := {}
		for ci in m.lo[s]:
			per[ci] = int(per.get(ci, 0)) + 1
		var cis: Array = per.keys()
		cis.sort()
		for ci in cis:
			var empty := maxi(0, int(per[ci]) - (mem.get(ci, []) as Array).size())
			for item in B.kit_of_cls(int(ci)):
				out[int(item)] += empty
	return out

## A lane that replaces a soldier's row (garrison hand-off) moves the record to the new id.
static func rekey(c, u_old: int, u_new: int) -> void:
	var m = c.mil
	if m == null or not m.sol.has(u_old) or u_old == u_new:
		return
	m.sol[u_new] = m.sol[u_old]
	m.sol.erase(u_old)

## A record's kit / crew ([] for records built before L5 with only R_AGENT: other lanes' fixtures).
static func _kit_of(r: Array) -> Array:
	return r[R_KIT] if r.size() > R_KIT else []

static func _crew_of(r: Array) -> Array:
	return r[R_CREW] if r.size() > R_CREW else []

## Every colonist under arms: soldiers and the crews of guns, vehicles and ships (families.gd: they rest too).
func people() -> Array:
	var out: Array = []
	for u in sol:
		out.append(sol[u][R_AGENT])
		out.append_array(_crew_of(sol[u]))
	return out

static func _pad_rec(r: Array) -> void:
	while r.size() <= R_CREW:
		r.append([])

func _refresh_grad() -> void:
	next_grad = -1
	var xh := 0
	for k in sol:
		var gt: int = sol[k][R_GRAD]
		if gt >= 0 and (next_grad < 0 or gt < next_grad):
			next_grad = gt
		xh += _crew_of(sol[k]).size()
	for k in bail_wait:
		xh += (bail_wait[k] as Array).size()
	xheads = xh

## Training progress of soldier u in per mille (view: "training 40 %").
static func train_permille(c, u: int, now: int) -> int:
	if c.mil == null or not c.mil.sol.has(u):
		return 0
	var r: Array = c.mil.sol[u]
	return B.train_permille(r[R_T0], r[R_GRAD], now)

# --- Save and hash -----------------------------------------------------------------------------------------

## {"s": [[u, cls, barracks, t0, grad, agent], ...] ascending u, "sq": [melee, ranged, medic]}; {} when empty.
## L5 (optional, so older hashes stay): an entry gains kit [item, grade, ...] and crew [agent, ...] only when either
## is non-empty; "sq" a 4th (vehicle) entry once used; "lo" [[squad, cls, ...], ...] ascending squad when set.
func to_dict() -> Dictionary:
	if sol.is_empty() and lo.is_empty():
		return {}
	var s: Array = []
	for u in ids():
		var r: Array = sol[u]
		var e: Array = [u, r[R_CLS], r[R_BAR], r[R_T0], r[R_GRAD], (r[R_AGENT] as Dictionary).duplicate(true)]
		if not _kit_of(r).is_empty() or not _crew_of(r).is_empty():
			e.append(_kit_of(r).duplicate())
			var cr: Array = []
			for a in _crew_of(r):
				cr.append((a as Dictionary).duplicate(true))
			e.append(cr)
		s.append(e)
	var out := {"s": s, "sq": [sq[0], sq[1], sq[2]]}
	var last := -1                     # navy-n5: up to the last used vehicle / ship / plane slot (-1 gaps kept)
	for i in range(B.G_VEH, sq.size()):
		if int(sq[i]) >= 0:
			last = i
	for i in range(B.G_VEH, last + 1):
		out["sq"].append(sq[i])
	if not lo.is_empty():
		var ks: Array = lo.keys()
		ks.sort()
		var l: Array = []
		for k in ks:
			var row: Array = [int(k)]
			row.append_array(lo[k])
			l.append(row)
		out["lo"] = l
	return out

func from_dict(d: Dictionary) -> void:
	sol = {}
	sq = [-1, -1, -1]
	var q = d.get("sq", [])
	var qn: int = (q as Array).size() if q is Array else 0
	for i in mini(B.G_COUNT, qn):
		if i >= sq.size():
			sq.append(-1)
		sq[i] = int(q[i])
	for e in d.get("s", []):
		var kit: Array = []
		var crew: Array = []
		if e.size() > 6:
			for v in e[6]:
				kit.append(int(v))
		if e.size() > 7:
			for a in e[7]:
				crew.append(_ints(a))
		sol[int(e[0])] = [int(e[1]), int(e[2]), int(e[3]), int(e[4]), _ints(e[5]), kit, crew]
	lo = {}
	for row in d.get("lo", []):
		if row is Array and row.size() > 1:
			var cl: Array = []
			for i in range(1, row.size()):
				cl.append(int(row[i]))
			lo[int(row[0])] = cl
	_refresh_grad()

## The colony's mil from a save dict: null when absent or empty (old saves, unused colonies).
static func load_from(d) -> Variant:
	if not d is Dictionary or (d as Dictionary).is_empty():
		return null
	var m = load(SELF_PATH).new()
	m.from_dict(d)
	return null if m.is_empty() else m

## Packed hash words: empty when unused; else n, sq x3, then per soldier (ascending u) u, cls, barracks, t0,
## grad, agent id, agent x, agent y.
func canonical() -> PackedInt32Array:
	var out := PackedInt32Array()
	if sol.is_empty() and lo.is_empty():
		return out
	out.append(sol.size())
	for v in sq:
		out.append(int(v))
	for u in ids():
		var r: Array = sol[u]
		var a: Dictionary = r[R_AGENT]
		for v in [u, r[R_CLS], r[R_BAR], r[R_T0], r[R_GRAD], int(a.id), int(a.x), int(a.y)]:
			out.append(int(v))
		if not _kit_of(r).is_empty() or not _crew_of(r).is_empty():   # L5 (optional words)
			out.append(-1)
			for v in _kit_of(r):
				out.append(int(v))
			for b in _crew_of(r):
				out.append(int(b.id))
	if not lo.is_empty():
		var ks: Array = lo.keys()
		ks.sort()
		for k in ks:
			out.append(-2); out.append(int(k))
			for v in lo[k]:
				out.append(int(v))
	return out

static func _ints(v):
	match typeof(v):
		TYPE_FLOAT:
			return int(v)
		TYPE_ARRAY:
			var out: Array = []
			for e in v:
				out.append(_ints(e))
			return out
		TYPE_DICTIONARY:
			var out := {}
			for k in v:
				out[k] = _ints(v[k])
			return out
	return v
