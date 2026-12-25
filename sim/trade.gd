extends RefCounted
## Trade with other civilizations (lane trade, 2026-12-05). Owned by the Sim (sim.trade). DESIGN "Trade" (Owen
## 12-05: civs barter with you automatically from day 1 once you have met; with money automatically from stage 4),
## "Economy feel" (causes, never dice), "Everything exists from day 1".
##
## CONTACT. A civ is met when (1) your explored land (sim/explore.gd) reaches one of its settlement sites (checked
## every CONTACT_TICKS on aligned ticks, only when explore.version moved), (2) its caravan reaches your storage, or
## (3) a migrant group of its people reaches your colony (a group due within the next CONTACT_TICKS). A toast
## (sim.event, to this player only) and a trade news line; saved.
## SCHEDULE. Each civ in reach has one check a day at its own phase (phase_of(id)): a met civ within CARAVAN_RANGE,
## or an unmet one within FIND_RANGE after FIND_AFTER_TICKS ("they found you": its scouting traders). The check
## plans a deal (plan()); if it is worth MIN_DEAL_CENTS and no caravan of that civ is on the road, a caravan leaves:
## the civ loads the goods you lack from its surplus (taken from its stock), walks the straight road to the approach
## point APPROACH_R tiles out, then a real tile path (Pathfind) to your nearest storage, swaps, rests DWELL_TICKS, and
## walks the same way home, where the civ stocks what it got plus what you did not take.
## PRICING. Colony goods map onto the civ macro sim's two commodities (COM: food / goods) at CENTS (coin cents per
## unit at base prices). The deal price of a unit = CENTS x (civ price % + colony price %) / 200: the civ's % comes from
## civs.prices(id) (its stock vs target), the colony's from your stock vs your "keep at least" level (same curve as
## the civs: 40 %..400 %). Barter: what you get is matched in value by what you give (you never give more than one
## unit's value over). Money (stage 4, when the econ adapter is ready and the civ uses coin): both sides in coin.
## RESERVES. Per resource: keep[r] ("keep at least N", -1 = auto: AUTO_KEEP / food by population), sell[r] (default
## on for everything but food: default_sell), buy[r] (default on).
## You buy r only below its keep level and only if buy[r]; you give r only above it (and never units promised to
## haulers: colony.withdraw takes unreserved stock only) and only if sell[r]. What arrives must fit (room_for).
## A civ offers kinds of a commodity it has a surplus of (TIER[r] <= its tech) and takes kinds it has room for
## (TIER[r] <= tech + 1). Caravans carry CAP_PACK per pack animal or CAP_CART per cart (carts from tech 2, humans).
##
## Cost: sim.gd compares `tick >= next_due` (one int compare per tick); work runs only on a check, contact or
## caravan leg change, plus (lane tradeperf) one chunk readied for the approach search every WARM_GAP ticks in the
## WARM_LEAD ticks before a caravan's approach (`_warm`; time only). Read API for the view/UI: met, caravans, deals, news, keep_of(), summary_of(), pos_of(),
## members(), offers(), wants(), dist_of(), in_reach(). Commands: {"type": "trade", "op": "policy", "res": r,
## ["keep": n,] ["sell": bool,] ["buy": bool]} and {"type": "trade", "op": "reset"} (cmd_policy / cmd_reset).
##
## Civ side: _civ_add / _civ_coin change a civ's macro stocks only through civs.player_trade(id, food_pm,
## goods_pm, coin_mills, tick) (sim/civs/civs.gd); trade reads civs.life (stocks, needs, groups) but never writes it.
##
## SEA AND AIR LEGS (v0.2.3 lane E, transport plan 2.2 / 2.4 / 2.8). Command {"type": "trade", "op": "route", "civ": id,
## "mode": DT.M_SHIP | DT.M_PLANE | DT.M_FOOT (0 = land again), "port": your harbour / airport id, "pts": [[x, y], ...],
## ["force": true]} (cmd_route): a client-planned water route (WaterRoute, like courier letters: the sim never plans,
## it validates with Lines.check_route / the transport water seam). First point = a water tile on their shore within
## COAST_R road tiles of their capital (coastal civs only), last point = your port's berth. A plane flies straight
## from their capital to your airport (pts ignored). Refusals toast a reason (route_reason_text) and set last_reason.
## The route is kept per civ (`routes`, saved only when one exists). At each daily check the mode is picked (mode_for):
## forced = always the route, else plan 2.4's default "cheapest ETA": the route when its ETA (eta_of) is under
## SEA_PICK_PCT % of the land ETA, or land is out of reach. The route is re-validated at every check; when blocked the
## caravan walks (news once per change). A sea caravan: walks capital -> shore ("out"), sails the route ("sail", ship
## tpt per tile), lands at the port's land tile and takes the usual approach path ("in", "trade", "back"), sails home
## ("sailb") and walks to the capital ("home"). Capacity = the vessel's (ship 400 / plane 40 light goods only) instead
## of packs and carts. Your port gone when the ship arrives or leaves = ship and goods lost (news + toast). Caravans
## without a route carry no new fields: old saves, hashes and fixtures are unchanged.

const Defs = preload("res://sim/defs.gd")
const CD = preload("res://sim/civs/civ_defs.gd")
const LC = preload("res://sim/civs/life_constants.gd")
const Pathfind = preload("res://sim/pathfind.gd")
const Explore = preload("res://sim/explore.gd")
const Player = preload("res://sim/player.gd")
const DT = preload("res://sim/transport/defs_transport.gd")
const Lines = preload("res://sim/transport/lines.gd")
const Vessel = preload("res://sim/transport/vessel.gd")
const WaterRoute = preload("res://sim/transport/water_route.gd")
const WATER_KEEP := 64       # ship routes whose check is remembered (_check_water)

# --- Tunables ------------------------------------------------------------------------------------
const CONTACT_TICKS := 60            # contact checks on ticks that are multiples of this (2 s)
const CARAVAN_RANGE := 3000          # tiles (octile, capital -> your crate): met civs farther away never send caravans
const FIND_RANGE := 1000             # unmet civs this close send scouting traders ("they found you")
const FIND_AFTER_TICKS := LC.DAY_TICKS   # ... from day 2 (word of the newcomers has to travel)
const FAR_TICKS_PER_TILE := 30       # the long road: 600 tiles a day (as migrants walk)
const NEAR_TICKS_PER_TILE := 24      # the last stretch on real tiles, 1.25 tiles/s
const APPROACH_R := 48               # tiles from your crate where the road becomes a real path
const PATH_EXPAND := 4000            # A* budget for the approach (no path: they walk straight)
const WARM_LEAD := 900               # lane tradeperf: ticks before an approach its search area starts being readied
const WARM_GAP := 15                 # ... one chunk (terrain or labels) on each tick that is a multiple of this
const DWELL_TICKS := 30 * 20         # rest at your storage after the swap
const MIN_DEAL_CENTS := 100          # a caravan only leaves for at least this much trade (1 coin)
const CAP_PACK := 25                 # units per pack animal
const CAP_CART := 60                 # units per cart
const DEALS_KEEP := 30
const NEWS_KEEP := 40
const MEMBER_GAP_TICKS := 28         # walkers in a column: this many ticks apart on the road
const COAST_R := 48                  # a sea route starts on a shore this close (road tiles) to their capital
const SEA_PICK_PCT := 60             # default pick (plan 2.4): the route when its ETA is under 60 % of the land ETA
const R_NOT_MET := 40                # route reasons of our own (Lines.R_* below 40)
const R_CIV_GONE := 41
const R_NOT_COASTAL := 42
const FOOD := 0
const GOODS := 1
## Per resource (Defs.Res order: logs, stone, food, planks, wheat, flour, bread, wool, cloth, meat, cut stone, coal,
## iron ore, iron, parts; v0.2.1: saltpeter, steel, oil, fuel, gunpowder, explosive, engine): the civ commodity it counts as, coin cents per unit at base prices (a civ food unit = 5
## meals = 100 cents; a civ goods unit = 300 cents), the tech tier that makes it, the auto "keep at least".
## v0.2.4 LV-B: bricks concrete glass electronics space alloy (cents from their recipes: 2 stone + 1 coal = 2 bricks
## and so on, plus the work). No civ makes or wants them yet (TIER = NOT_TRADED): lane LV-C opens them to caravans.
const NOT_TRADED := 99
const COM := [1, 1, 0, 1, 0, 0, 0, 1, 1, 0, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1]
const CENTS := [20, 20, 20, 50, 15, 30, 60, 40, 100, 40, 60, 40, 50, 150, 300, 40, 120, 60, 90, 80, 160, 600, 45, 55, 110, 500, 700]   # == DefsCit.BASE_VP
const TIER := [0, 0, 0, 1, 1, 2, 2, 0, 1, 0, 1, 2, 2, 3, 4, 2, 3, 3, 4, 2, 4, 4, NOT_TRADED, NOT_TRADED, NOT_TRADED,
	NOT_TRADED, NOT_TRADED]
const AUTO_KEEP := [40, 30, 30, 20, 20, 10, 10, 10, 10, 10, 20, 20, 20, 10, 10, 10, 10, 10, 10, 10, 10, 0, 20, 20, 10, 10, 0]
const FOOD_KEEP_PER_PERSON := 10     # auto food reserve = 2 days of meals per colonist (at least AUTO_KEEP)

# --- State (saved) ------------------------------------------------------------------------------
var met := {}                # civ id -> [tick, how ("explored" | "caravan" | "migrants")]
var keep: Array = []         # per resource: -1 = auto, else the "keep at least" level
var sell: Array = []         # per resource: bool
var buy: Array = []          # per resource: bool
var caravans: Array = []     # see _new_caravan; id order
var deals: Array = []        # [{tick, civ, got {r: n}, gave {r: n}, coin_in, coin_out, how}], newest last
var news: Array = []         # [{tick, civ, text}], newest last
var next_id := 1
var trades := 0              # swaps done (stats)

# --- Derived (not saved) ------------------------------------------------------------------------
var next_due := 0            # sim.gd: step(self) when tick >= next_due
var econ_stub = null         # tests: an object with the money adapter API (see _econ)
var far_ticks := FAR_TICKS_PER_TILE   # tests may shorten the long road (both sims alike); never saved
var work := 0                # checks + swaps + contact scans run (tests, bench)
var _sim: WeakRef
var pid := 0                 # MP-WORLD: the player this trade belongs to (sim.acting at setup; never saved)
var _dist := {}              # civ id -> road tiles capital -> crate
var _water_ok := {}          # derived, never saved or hashed: a ship route's points -> its check (_check_water)
var _water_seen: Array = []  # ... and the water it was made for
var _check_at := {}          # civ id -> tick of its next daily check (in reach only)
var _next_contact := 0
var _ver := -1               # explore.version at the last exploration scan
var _sites := {}             # civ id -> [[chunk key, cell bits], ...] over all its settlement sites
var version := 0             # bumped on any change the view/UI shows
var ap_log: Array = []       # debug/bench (lane tradeperf): one entry per approach search (timings, never logic)
var routes := {}             # lane E: civ id -> {mode, port, pts (Array of Vector2i), force, bad (last check's reason)}
var last_reason := 0         # lane E: reason of the last route command (0 = ok; never saved)
var route_seq := 0           # reach-3: route commands answered so far (a view: neither saved nor hashed)
const AP_LOG_KEEP := 200
static var warm_looks := 0    # debug/bench: _warm looks at an approach area / looks that readied a chunk
static var warm_work := 0
static var warm_on := true    # tests/tools: false = no readying ahead (time only: the game must be the same)
static var ap_diag := false   # debug (soak --tdiag=1): after a failed approach search, ask why (costly; never logic)

# --- Setup --------------------------------------------------------------------------------------

func _init() -> void:
	keep = []
	sell = []
	buy = []
	for r in Defs.RES_COUNT:
		keep.append(-1)
		sell.append(default_sell(r))
		buy.append(true)

## Defaults: buy anything you lack, sell any non-food surplus. Food is never sold unless you allow it
## (selling bread starved growth: it is what settlers come for).
static func default_sell(r: int) -> bool:
	return int(COM[r]) != FOOD

## New game or load (d = the saved "trade" dict, null/absent = nothing met yet).
func setup(sim, d = null):
	_sim = weakref(sim)
	var a = sim.get("acting")
	pid = int(a) if a != null else 0
	if typeof(d) == TYPE_DICTIONARY:
		_load(d)
	_derive(sim)
	return self

## MP-WORLD (net/MP_CONTRACT.md 2, 7): this player's colony and fog, whoever is acting, so a view or a shared phase
## may call in for any player. Single player (and inside this player's own phase): the compat names.
func _col(sim):
	var ps = sim.get("players")
	return ps[pid].colony if ps != null and ps.size() > 1 and pid < ps.size() else sim.colony

func _ex(sim):
	var ps = sim.get("players")
	return ps[pid].explore if ps != null and ps.size() > 1 and pid < ps.size() else sim.explore

## A message toasted to this player only.
func _say(sim, msg: String) -> void:
	sim.event(msg, pid)

func _derive(sim) -> void:
	_dist.clear()
	_check_at.clear()
	_sites.clear()
	_ver = -1
	var t: int = sim.tick
	_next_contact = _ceil_to(t, CONTACT_TICKS)
	var civs = sim.civs
	if civs != null:
		var home: Vector2i = _col(sim).home
		for cid in civs.civ_ids():
			var cap: Dictionary = civs.sets[int(civs.civs[cid].capital)]
			_dist[cid] = road_tiles(Vector2i(int(cap.x), int(cap.y)), home)
			if in_reach(cid):
				_check_at[cid] = next_phase_tick(cid, t)
	_update_due()

static func _ceil_to(t: int, step: int) -> int:
	return (t + step - 1) / step * step

## The tick (>= t) of civ id's daily check: its phase spreads civs round the day.
static func next_phase_tick(cid: int, t: int) -> int:
	var ph := phase_of(cid)
	var nt := t - posmod(t, LC.DAY_TICKS) + ph
	if nt < t:
		nt += LC.DAY_TICKS
	return nt

static func phase_of(cid: int) -> int:
	return posmod((cid + 1) * 7919 + 1733, LC.DAY_TICKS)

## Walking distance in tiles (octile, wraps east-west).
static func road_tiles(a: Vector2i, b: Vector2i) -> int:
	var dx := absi(Defs.wrap_dx(a.x, b.x))
	var dy := absi(a.y - b.y)
	return maxi(dx, dy) + mini(dx, dy) * 41 / 100

## Can this civ ever send a caravan from where it is (met: CARAVAN_RANGE; unmet: FIND_RANGE)?
func in_reach(cid: int) -> bool:
	var d := int(_dist.get(cid, 1 << 30))
	return d <= (CARAVAN_RANGE if met.has(cid) else FIND_RANGE) or (met.has(cid) and routes.has(cid))

func dist_of(cid: int) -> int:
	return int(_dist.get(cid, -1))

# --- Tick ---------------------------------------------------------------------------------------

func step(sim) -> void:
	var t: int = sim.tick
	if t >= _next_contact:
		_contact_scan(sim, t)
		_next_contact = (t / CONTACT_TICKS + 1) * CONTACT_TICKS
	var due: Array = []
	for cid in _check_at:
		if int(_check_at[cid]) <= t:
			due.append(cid)
	if not due.is_empty():
		due.sort()
		for cid in due:
			_check_at[cid] = next_phase_tick(cid, t + 1)
			_civ_check(sim, cid, t)
	if warm_on and t % WARM_GAP == 0:
		_warm(sim, t)
	var i := 0
	while i < caravans.size():
		var cv: Dictionary = caravans[i]
		var guard := 0
		while int(cv.t1) <= t and guard < 8 and not bool(cv.get("gone", false)):
			_advance(sim, cv, t)
			guard += 1
		if bool(cv.get("gone", false)):
			caravans.remove_at(i)
			version += 1
		else:
			i += 1
	_update_due()

func _update_due() -> void:
	var due := _next_contact
	for cid in _check_at:
		due = mini(due, int(_check_at[cid]))
	var s = _sim.get_ref() if _sim != null else null
	for cv in caravans:
		var t1 := int(cv.t1)
		due = mini(due, t1)
		if warm_on and s != null and String(cv.leg) == _pre_approach(cv):
			var w := _ceil_to(maxi(t1 - WARM_LEAD, int(s.tick) + 1), WARM_GAP)
			if w < t1:
				due = mini(due, w)
	next_due = due

## lane tradeperf: the approach search (`_approach`) of a caravan out of reach of your storage inside the search area
## ran its whole PATH_EXPAND budget (~16 ms on the cloud runner, every caravan on seed 11): the component check that
## ends such a search early answered "don't know" because the far side of the area had no terrain or labels yet. In
## the WARM_LEAD ticks before an approach, one chunk of its area is readied every WARM_GAP ticks (first caravan with
## work, id order). Time only: the search's answer is the same whatever the caches hold.
## The leg that ends in the approach search: "out" by land, "sail" (lane E) by sea or air.
static func _pre_approach(cv: Dictionary) -> String:
	return "sail" if cv.has("mode") else "out"

func _warm(sim, t: int) -> void:
	for cv in caravans:
		if String(cv.leg) != _pre_approach(cv) or int(cv.t1) <= t or int(cv.t1) - t > WARM_LEAD:
			continue
		var entry := Vector2i(int(cv.entry[0]), int(cv.entry[1]))
		var tg := _target(sim, entry, _col(sim))
		warm_looks += 1
		if Pathfind.warm_area(sim.world, entry, tg[2]):
			warm_work += 1
			return

# --- Contact ------------------------------------------------------------------------------------

func _contact_scan(sim, t: int) -> void:
	var civs = sim.civs
	if civs == null or met.size() >= civs.civs.size():
		return
	var ex = _ex(sim)
	if ex != null and int(ex.version) != _ver:
		_ver = int(ex.version)
		work += 1
		for cid in civs.civ_ids():
			if not met.has(cid) and _site_explored(civs, ex, cid):
				meet(sim, cid, "explored")
	if civs.life != null:
		var dest := -1 - pid                    # civ_life.dest_of(pid)
		for g in civs.life.groups:              # read only: migrant groups heading for your colony
			if int(g.to) == dest and not bool(g.home) and int(g.arrive) <= t + CONTACT_TICKS and not met.has(int(g.from)):
				meet(sim, int(g.from), "migrants")

func _site_explored(civs, ex, cid: int) -> bool:
	if not _sites.has(cid):
		_sites[cid] = _site_masks(civs, cid)
	for e in _sites[cid]:
		var m = ex.masks.get(int(e[0]), 0)
		var bits: int = (-1 if bool(m) else 0) if typeof(m) == TYPE_BOOL else int(m)
		if bits & int(e[1]) != 0:
			return true
	return false

## [[explore chunk key, cell bits]] covering every settlement site of the civ (its cleared land).
static func _site_masks(civs, cid: int) -> Array:
	var acc := {}
	for sid in civs.civs[cid].settlements:
		var s: Dictionary = civs.sets[sid]
		var r := int(s.r)
		var c0x := floori(float(int(s.x) - r) / Explore.CELL)
		var c1x := floori(float(int(s.x) + r) / Explore.CELL)
		var c0y := maxi(0, (int(s.y) - r) / Explore.CELL)
		var c1y := mini(Defs.WORLD_H / Explore.CELL - 1, (int(s.y) + r) / Explore.CELL)
		for cy in range(c0y, c1y + 1):
			for cx in range(c0x, c1x + 1):
				var ck := Explore.chunk_of_cell(cx, cy)
				acc[ck] = int(acc.get(ck, 0)) | Explore.cell_bit(cx, cy)
	var keys := acc.keys()
	keys.sort()
	var out: Array = []
	for k in keys:
		out.append([k, acc[k]])
	return out

## Mark a civ met (idempotent). how: "explored" | "caravan" | "migrants".
func meet(sim, cid: int, how: String) -> void:
	if met.has(cid) or sim.civs == null or not sim.civs.civs.has(cid):
		return
	var t: int = sim.tick
	met[cid] = [t, how]
	version += 1
	var nm := civ_name(sim, cid)
	var why: String = {"explored": "your explorers reached their land", "caravan": "their traders reached your storage",
		"migrants": "their people reached your colony"}.get(how, how)
	_say(sim, "You met %s: %s." % [nm, why])
	_news(t, cid, "Met %s (%s)%s" % [nm, why, "" if in_reach(cid) else ": too far for caravans"])
	if in_reach(cid) and not _check_at.has(cid):
		_check_at[cid] = next_phase_tick(cid, t + 1)
	_update_due()

func is_met(cid: int) -> bool:
	return met.has(cid)

func any_met() -> bool:
	return not met.is_empty()

static func civ_name(sim, cid: int) -> String:
	if sim.civs != null and Player.pid_of_civ(cid) >= 0:
		return String(sim.civs.civ_name(cid))   # MP-WORLD: a player's virtual civ id
	if sim.civs == null or not sim.civs.civs.has(cid):
		return "a civilization"
	return String(sim.civs.civs[cid].name)

# --- Policy -------------------------------------------------------------------------------------

## The "keep at least" level in force for resource r (auto resolved).
func keep_of(colony, r: int) -> int:
	var k := int(keep[r])
	if k >= 0:
		return k
	if r == Defs.Res.FOOD and colony != null:
		return maxi(int(AUTO_KEEP[r]), colony.population() * FOOD_KEEP_PER_PERSON)
	return int(AUTO_KEEP[r])

## What the government has of r: the whole depot without citizens; with citizens only the public share
## (owner 0, cit.public_stock). Families' goods never count toward "keep at least", the price or what can be sold.
static func _have(colony, r: int) -> int:
	if colony.cit == null:
		return int(colony.stock[r])
	return int(colony.cit.public_stock(r))

func lack(colony, r: int) -> int:
	return maxi(0, keep_of(colony, r) - _have(colony, r))

## Spare = what could leave (unreserved, and with citizens only the public share: colony.withdraw takes
## min(stock - reserved, public)) above the keep level.
func spare(colony, r: int) -> int:
	var free := int(colony.stock[r]) - int(colony.stock_reserved[r])
	if colony.cit != null:
		free = mini(free, int(colony.cit.public_stock(r)))
	return maxi(0, free - keep_of(colony, r))

## Colony price % for r: 100 at the keep level, up to 400 % with none, down to 40 % at 2.5x.
func colony_pct(colony, r: int) -> int:
	var tgt := maxi(1, keep_of(colony, r))
	var st := maxi(_have(colony, r), tgt * 100 / CD.PRICE_MAX_PCT)
	return clampi(100 * tgt / maxi(1, st), CD.PRICE_MIN_PCT, CD.PRICE_MAX_PCT)

static func cmd_policy(r: int, p_keep = null, p_sell = null, p_buy = null) -> Dictionary:
	var c := {"type": "trade", "op": "policy", "res": r}
	if p_keep != null: c["keep"] = int(p_keep)
	if p_sell != null: c["sell"] = bool(p_sell)
	if p_buy != null: c["buy"] = bool(p_buy)
	return c

static func cmd_reset() -> Dictionary:
	return {"type": "trade", "op": "reset"}

## lane E: trade with civ `cid` by sea (DT.M_SHIP, `pts` = the client-planned water route, their shore first, your
## harbour's berth last) or by air (DT.M_PLANE, pts unused); DT.M_FOOT = back to land. force = always this mode
## (else the default pick: cheapest ETA). pts: Vector2i or [x, y] items.
static func cmd_route(cid: int, mode: int, port_id := 0, pts: Array = [], force := false) -> Dictionary:
	var c := {"type": "trade", "op": "route", "civ": cid, "mode": mode}
	if mode != DT.M_FOOT:
		var raw: Array = []
		for p in pts:
			if typeof(p) == TYPE_VECTOR2I:
				raw.append([p.x, p.y])
			else:
				raw.append([int(p[0]), int(p[1])])
		c["port"] = port_id
		c["pts"] = raw
		if force:
			c["force"] = true
	return c

func apply_cmd(sim, cmd: Dictionary) -> void:
	match String(cmd.get("op", "")):
		"route":
			_apply_route(sim, cmd)
		"policy":
			var r := int(cmd.get("res", -1))
			if r < 0 or r >= Defs.RES_COUNT:
				return
			if cmd.has("keep"):
				keep[r] = clampi(int(cmd.keep), -1, 100000)
			if cmd.has("sell"):
				sell[r] = bool(cmd.sell)
			if cmd.has("buy"):
				buy[r] = bool(cmd.buy)
			version += 1
		"reset":
			_init()
			version += 1

# --- Sea and air routes (lane E) ----------------------------------------------------------------

func _apply_route(sim, cmd: Dictionary) -> void:
	var cid := int(cmd.get("civ", -1))
	var mode := int(cmd.get("mode", DT.M_FOOT))
	route_seq += 1
	if mode == DT.M_FOOT:
		last_reason = 0
		if routes.erase(cid):
			version += 1
		return
	var r := {"mode": mode, "port": int(cmd.get("port", 0)), "pts": Lines.pts_from_cmd(cmd.get("pts", [])),
		"force": bool(cmd.get("force", false)), "bad": 0}
	if mode == DT.M_PLANE:
		r.pts = _air_pts(sim, cid, int(r.port))
	var rc := route_check(sim, cid, r)
	last_reason = rc
	if rc != 0:
		var who := civ_name(sim, cid) if met.has(cid) else "them"
		_say(sim, "Trade route to %s refused: %s." % [who, route_reason_text(rc, mode)])
		return
	routes[cid] = r
	if in_reach(cid) and not _check_at.has(cid):
		_check_at[cid] = next_phase_tick(cid, int(sim.tick))
	version += 1
	_update_due()

## A plane's route: straight from their capital to your airport's runway ([] if either is missing).
func _air_pts(sim, cid: int, port_id: int) -> Array:
	var tr = sim.get("transport")
	if tr == null or sim.civs == null or not sim.civs.civs.has(cid):
		return []
	var p: Dictionary = tr.port(port_id)
	if p.is_empty():
		return []
	return [_capital(sim, cid), p.berth]

func _capital(sim, cid: int) -> Vector2i:
	var cap: Dictionary = sim.civs.sets[int(sim.civs.civs[cid].capital)]
	return Vector2i(int(cap.x), int(cap.y))

## Is route r (a routes[] record) usable now for civ cid? 0 = yes, else a reason (route_reason_text). Pure.
func route_check(sim, cid: int, r: Dictionary) -> int:
	if not met.has(cid) or sim.civs == null or not sim.civs.civs.has(cid):
		return R_NOT_MET
	var c = _cs(sim, cid)
	if c == null or not bool(c.alive):
		return R_CIV_GONE
	var mode := int(r.get("mode", 0))
	if mode != DT.M_SHIP and mode != DT.M_PLANE:
		return Lines.R_MODE
	var tr = sim.get("transport")
	if tr == null:
		return Lines.R_NO_PORT
	var p: Dictionary = tr.port(int(r.get("port", 0)))
	if p.is_empty():
		return Lines.R_NO_PORT
	if int(p.pid) != pid:
		return Lines.R_NOT_YOURS
	if not DT.mode_ports(mode).has(int(p.kind)):
		return Lines.R_KIND
	var pts: Array = r.get("pts", [])
	if pts.size() < 2 or pts[pts.size() - 1] != p.berth:
		return Lines.R_TAMPERED
	if road_tiles(_capital(sim, cid), pts[0]) > COAST_R:
		return R_NOT_COASTAL
	return _check_water(sim.world, tr.water, int(DT.MODE_VESSEL[mode]), pts)

## Lines.check_route, remembered for a ship: mode_for, eta_of and the Trade screen ask again and again (Lines.check_kept).
func _check_water(world, water, vkind: int, pts: Array) -> int:
	return Lines.check_kept(world, water, vkind, pts, _water_seen, _water_ok, WATER_KEEP)

## Player-facing text of a route reason (mode = DT.M_SHIP / M_PLANE).
static func route_reason_text(code: int, mode: int) -> String:
	var air := mode == DT.M_PLANE
	if code == R_NOT_MET:
		return "you have not met them yet"
	if code == R_CIV_GONE:
		return "they are gone"
	if code == R_NOT_COASTAL:
		return "no shore a ship can reach within %d tiles of their capital" % COAST_R
	if code == Lines.R_MODE:
		return "caravans travel by land, cargo ship or cargo plane"
	if code == Lines.R_NO_PORT:
		return "trade by air needs an airport" if air else "trade by sea needs a harbour"
	if code == Lines.R_KIND:
		return "trade by air needs an airport" if air else "trade by sea needs a harbour (a dock is too small for cargo ships)"
	if code == Lines.R_NOT_YOURS:
		return "that port belongs to another player"
	return Lines.reason_text(code, int(DT.MODE_VESSEL.get(mode, 0))).to_lower()

## One-way ticks from their capital to your storage by `mode` (DT.M_FOOT = land; the approach estimated straight),
## 1 << 30 when that mode cannot be used. For the deal dialog and the default pick.
func eta_of(sim, cid: int, mode: int) -> int:
	if sim.civs == null or not sim.civs.civs.has(cid):
		return 1 << 30
	var home: Vector2i = _col(sim).home
	var cap_t := _capital(sim, cid)
	if mode == DT.M_FOOT:
		var d := road_tiles(cap_t, home)
		var near := mini(APPROACH_R, d)
		return (d - near) * far_ticks + near * NEAR_TICKS_PER_TILE
	var r: Dictionary = routes.get(cid, {})
	if r.is_empty() or int(r.mode) != mode or route_check(sim, cid, r) != 0:
		return 1 << 30
	return route_eta(sim, cid, r)

## One-way ticks along route r (a routes[] record route_check accepts, set or not yet): their road to the shore, the
## voyage, your road from the port. Pure (the Trade screen shows it before you choose).
func route_eta(sim, cid: int, r: Dictionary) -> int:
	var p: Dictionary = sim.transport.port(int(r.port))
	return road_tiles(_capital(sim, cid), r.pts[0]) * far_ticks + _voyage_ticks(r.pts, int(r.mode)) \
		+ road_tiles(p.land, _col(sim).home) * NEAR_TICKS_PER_TILE

## Why nobody walks here from civ cid (land_ok false).
func far_text(cid: int) -> String:
	return "too far for caravans (%d tiles)" % dist_of(cid)

## Is civ cid near enough to walk here?
func land_ok(cid: int) -> bool:
	return int(_dist.get(cid, 1 << 30)) <= (CARAVAN_RANGE if met.has(cid) else FIND_RANGE)

static func _voyage_ticks(pts: Array, mode: int) -> int:
	return maxi(1, Vessel.route_len(pts) * int(DT.vdef(int(DT.MODE_VESSEL.get(mode, 0))).get("tpt", 9)))

## The mode a caravan of civ cid takes now: DT.M_FOOT, M_SHIP, M_PLANE, or -1 = none (land out of reach and the route
## blocked). Pure (the daily check and the dialog call it).
func mode_for(sim, cid: int) -> int:
	var by_land := land_ok(cid)
	if not routes.has(cid):
		return DT.M_FOOT if by_land else -1
	var r: Dictionary = routes[cid]
	if route_check(sim, cid, r) != 0:
		return DT.M_FOOT if by_land else -1
	var m := int(r.mode)
	if bool(r.force) or not by_land:
		return m
	return m if eta_of(sim, cid, m) * 100 < eta_of(sim, cid, DT.M_FOOT) * SEA_PICK_PCT else DT.M_FOOT

## Re-validate civ cid's route at its daily check; a news line when it turns blocked or clear (bad is saved).
func _route_news(sim, cid: int, t: int) -> void:
	var r: Dictionary = routes[cid]
	var rc := route_check(sim, cid, r)
	if rc == int(r.bad):
		return
	r.bad = rc
	var how := "air" if int(r.mode) == DT.M_PLANE else "sea"
	if rc != 0:
		_news(t, cid, "The %s route to %s is blocked (%s): %s" % [how, civ_name(sim, cid), route_reason_text(rc, int(r.mode)),
			"caravans walk" if land_ok(cid) else "no traders can come"])
	else:
		_news(t, cid, "The %s route to %s is open again" % [how, civ_name(sim, cid)])

## Units a caravan carries: its vessel's hold on a sea / air trip, else packs and carts.
static func cap_of(cv: Dictionary) -> int:
	if cv.has("mode"):
		return int(DT.vdef(int(DT.MODE_VESSEL.get(int(cv.mode), 0))).get("cap", 0))
	return capacity_of(cv.crew)

## Can this caravan carry resource r (a plane: light goods only)?
static func carries(cv: Dictionary, r: int) -> bool:
	return not (cv.has("mode") and int(cv.mode) == DT.M_PLANE and not DT.is_light(r))

## Is the caravan's port still there (yours, same berth)? A ship arriving at or leaving a gone port is lost.
func _port_ok(sim, cv: Dictionary) -> bool:
	var tr = sim.get("transport")
	if tr == null:
		return false
	var p: Dictionary = tr.port(int(cv.sp))
	var pts: Array = cv.sea
	return not p.is_empty() and int(p.pid) == pid and p.berth == pts[pts.size() - 1]

## The ship (or plane) and everything aboard are lost (plan 2.8: its port was destroyed).
func _lost(sim, cv: Dictionary, t: int) -> void:
	var cid := int(cv.civ)
	var what := "plane" if int(cv.mode) == DT.M_PLANE else "ship"
	var aboard: Dictionary = (cv.load as Dictionary).duplicate()
	for r in cv.back:
		aboard[r] = int(aboard.get(r, 0)) + int(cv.back[r])
	var goods := _list_text(_int_keys(aboard))
	var txt := "A trading %s from %s was lost: your %s is gone%s" % [what, civ_name(sim, cid),
		"airport" if what == "plane" else "harbour", (" (with " + goods + ")") if goods != "" else ""]
	_news(t, cid, txt)
	if met.has(cid):
		_say(sim, txt + ".")
	cv["gone"] = true

# --- Civ side -----------------------------------------------------------------------------------

func _cs(sim, cid: int):
	var civs = sim.civs
	if civs == null or civs.life == null or not civs.life.civ.has(cid):
		return null
	return civs.life.civ[cid]

## pm of the civ commodity that n units of colony resource r are worth at base prices.
static func pm_of(r: int, n: int) -> int:
	return n * int(CENTS[r]) * 1000 / int(CD.BASE_PRICE[int(COM[r])])

## Colony units of r that pm of its civ commodity make (floor).
static func units_of(r: int, pm: int) -> int:
	return pm * int(CD.BASE_PRICE[int(COM[r])]) / (int(CENTS[r]) * 1000)

func _civ_add(sim, cid: int, com: int, pm: int) -> void:
	if pm == 0 or sim.civs == null:
		return
	sim.civs.player_trade(cid, pm if com == FOOD else 0, pm if com == GOODS else 0, 0, sim.tick)

func _civ_coin(sim, cid: int, mills: int) -> void:
	if mills == 0 or sim.civs == null:
		return
	sim.civs.player_trade(cid, 0, 0, mills, sim.tick)

## [surplus pm, room pm] per commodity for a civ now ([[f_sur, g_sur], [f_room, g_room]]).
func _civ_stock(sim, c, t: int) -> Array:
	var season := LC.season_of(t)
	var tf := int(c.need) * int(CD.FOOD_TARGET_DAYS[season])
	var tg := int(c.gneed) * CD.GOODS_TARGET_DAYS
	var capf := int(c.need) * int(CD.STORE_DAYS[clampi(int(c.tech), 0, CD.STORE_DAYS.size() - 1)])
	var capg := int(c.gneed) * CD.GOODS_STORE_DAYS
	return [[maxi(0, int(c.food) - tf), maxi(0, int(c.goods) - tg)],
		[maxi(0, capf - int(c.food)), maxi(0, capg - int(c.goods))]]

## The civ's price % per commodity (civs.prices: coins per 100 units vs base).
func _civ_pct(sim, cid: int) -> Array:
	var p: Dictionary = sim.civs.prices(cid)
	if p.is_empty():
		return [100, 100]
	return [int(p.get("food", CD.BASE_PRICE[0])) * 100 / int(CD.BASE_PRICE[0]),
		int(p.get("goods", CD.BASE_PRICE[1])) * 100 / int(CD.BASE_PRICE[1])]

func _civ_money(sim, cid: int) -> bool:
	var p: Dictionary = sim.civs.prices(cid)
	return bool(p.get("money", false))

## Kinds a civ of this tech offers / takes (resource indices, Res order).
static func offer_kinds(tech: int, com: int) -> Array:
	var out: Array = []
	for r in Defs.RES_COUNT:
		if int(COM[r]) == com and int(TIER[r]) <= tech:
			out.append(r)
	return out

static func take_kinds(tech: int) -> Array:
	var out: Array = []
	for r in Defs.RES_COUNT:
		if int(TIER[r]) <= tech + 1:
			out.append(r)
	return out

## Caravan make-up for a civ: [traders, pack animals, carts].
func _crew(sim, cid: int) -> Array:
	var c = _cs(sim, cid)
	var tech := int(c.tech) if c != null else 0
	var human := String(sim.civs.civs[cid].species) == "human"
	var beasts := 2 + tech / 2
	if human and tech >= 2:
		return [2 + int(tech >= 3), 0, beasts]
	return [2 + int(tech >= 3), beasts, 0]

static func capacity_of(crew: Array) -> int:
	return int(crew[1]) * CAP_PACK + int(crew[2]) * CAP_CART

## Deal price in cents of one unit of r between this civ (its % per commodity) and the colony.
func unit_price(colony, r: int, civ_pct: Array) -> int:
	return maxi(1, int(CENTS[r]) * (int(civ_pct[int(COM[r])]) + colony_pct(colony, r)) / 200)

# --- Money adapter (stage 4; econ-int lane) -----------------------------------------------------
## Returns the econ facade when its trade API exists and reports ready, else null (barter only). API used:
##   econ.trade_ready() -> bool; econ.trade_cash() -> int (our mills spendable on imports);
##   econ.trade_settle(civ_key: String, import_mills: int, export_mills: int, memo: String) -> void;
##   econ.fx.convert(mills: int, civ_key: String) -> int (their mills -> ours); civ_key = "civ:<id>".
## The facade lives at colony.econ (ECON_CONTRACT 3 + 10 item 1; null until the charter). Until the econ lane
## writes trade_ready / trade_cash / trade_settle (and fx.convert) every call here is behind has_method: barter.
func _econ(sim):
	if econ_stub != null:
		return econ_stub if econ_stub.trade_ready() else null
	var col = _col(sim) if sim != null else null
	var e = col.get("econ") if col != null else null
	if e == null or not (e is Object) or not e.has_method("trade_ready") or not e.has_method("trade_settle") \
			or not e.has_method("trade_cash"):
		return null
	return e if e.trade_ready() else null

static func civ_key(cid: int) -> String:
	return "civ:%d" % cid

## Our mills for `their` mills of a civ's coin.
func _to_ours(e, cid: int, their: int) -> int:
	var fx = e.get("fx")
	if fx is Object and fx.has_method("convert"):
		return int(fx.convert(their, civ_key(cid)))
	return their

func _to_theirs(e, cid: int, ours: int) -> int:
	var one := _to_ours(e, cid, 1000000)
	return ours * 1000000 / maxi(1, one)

## Is this civ's trade settled in coin now?
func uses_coin(sim, cid: int) -> bool:
	return _econ(sim) != null and _civ_money(sim, cid)

# --- Planning -----------------------------------------------------------------------------------

## What a caravan from this civ would do now: {load {r: n}, buy_cents, give_cents, coin, ok}.
## The civ brings what you lack from its surplus (capacity, its stock); barter needs your spare goods it takes.
func plan(sim, cid: int, t: int) -> Dictionary:
	var out := {"load": {}, "buy_cents": 0, "give_cents": 0, "coin": false, "ok": false}
	var c = _cs(sim, cid)
	if c == null or not bool(c.alive):
		return out
	var dip = sim.get("diplo")                            # civs-c1: war or an embargo = no caravans; agreed prices and duties
	if dip != null and dip.barred(cid, pid):
		return out
	var adj: Array = dip.price_pct(cid, pid) if dip != null else NO_ADJ
	var colony = _col(sim)
	var tech := int(c.tech)
	var st := _civ_stock(sim, c, t)
	var sur: Array = (st[0] as Array).duplicate()
	var room: Array = (st[1] as Array).duplicate()
	var pct := _civ_pct(sim, cid)
	var cap := capacity_of(_crew(sim, cid))
	var mode := DT.M_FOOT
	if not routes.is_empty():                             # lane E: a sea / air route (no route: exactly as before)
		mode = mode_for(sim, cid)
		if mode < 0:
			return out
		if mode != DT.M_FOOT:
			out["mode"] = mode
			cap = cap_of({"mode": mode})
	var probe := {"mode": mode} if mode != DT.M_FOOT else {}
	var coin := uses_coin(sim, cid)
	out.coin = coin
	# what you could give (value), within its room and the caravan's capacity home
	var give_c := 0
	var give_left := cap
	for r in take_kinds(tech):
		if give_left <= 0:
			break
		if not bool(sell[r]) or not carries(probe, r):
			continue
		var n := mini(spare(colony, r), units_of(r, int(room[int(COM[r])])))
		n = mini(n, give_left)
		if n <= 0:
			continue
		give_left -= n
		give_c += n * _adj(unit_price(colony, r, pct), adj[1])
	var freed := cap - give_left                          # what you hand over frees that much storage first
	if coin:
		var e = _econ(sim)
		give_c = mini(give_c, int(c.wealth) / 10)            # civ mills -> cents it can pay
		var cash := _to_theirs(e, cid, maxi(0, int(e.trade_cash()))) / 10
		out["cash_cents"] = cash
	# what it brings: kinds you lack, its surplus, capacity; barter: worth what you can give (+25 % slack)
	var budget := give_c * 125 / 100 if not coin else int(out.get("cash_cents", 0))
	var load := {}
	var left := cap
	var buy_c := 0
	for com in [FOOD, GOODS]:
		for r in offer_kinds(tech, com):
			if left <= 0 or budget <= 0:
				break
			if not bool(buy[r]) or not carries(probe, r):
				continue
			var p := _adj(unit_price(colony, r, pct), adj[0])
			var n := mini(lack(colony, r), mini(units_of(r, int(sur[com])), left))
			n = mini(n, mini(budget / p, colony.room_for(r) + freed - (cap - left)))
			if n <= 0:
				continue
			load[r] = n
			sur[com] = int(sur[com]) - pm_of(r, n)
			left -= n
			budget -= n * p
			buy_c += n * p
	out.load = load
	out.buy_cents = buy_c
	out.give_cents = give_c
	if coin:
		out.ok = buy_c + give_c >= MIN_DEAL_CENTS
	else:
		out.ok = mini(buy_c, give_c) >= MIN_DEAL_CENTS
	return out

const NO_ADJ := [100, 100]            # civs-c1: diplo.price_pct with no agreement and no duty

static func _adj(cents: int, pct: int) -> int:
	return cents if pct == 100 else maxi(1, cents * pct / 100)

func _civ_check(sim, cid: int, t: int) -> void:
	work += 1
	if not in_reach(cid):
		_check_at.erase(cid)
		return
	if not met.has(cid) and t < FIND_AFTER_TICKS:
		return
	for cv in caravans:
		if int(cv.civ) == cid:
			return
	if routes.has(cid):
		_route_news(sim, cid, t)
	var p := plan(sim, cid, t)
	if not bool(p.ok):
		return
	_dispatch(sim, cid, p, t)

# --- Caravans -----------------------------------------------------------------------------------

func _dispatch(sim, cid: int, p: Dictionary, t: int) -> void:
	var cap: Dictionary = sim.civs.sets[int(sim.civs.civs[cid].capital)]
	var from := Vector2i(int(cap.x), int(cap.y))
	var mode := int(p.get("mode", DT.M_FOOT))
	var r_: Dictionary = routes.get(cid, {}) if mode != DT.M_FOOT else {}
	var entry: Vector2i
	var walk: int
	if r_.is_empty():
		entry = _entry_tile(sim, from)
		walk = road_tiles(from, entry) * far_ticks
	else:                                                 # lane E: land at your port, walk from there
		entry = sim.transport.port(int(r_.port)).land
		walk = maxi(1, road_tiles(from, r_.pts[0]) * far_ticks)
	var load: Dictionary = p.load
	for r in load:
		_civ_add(sim, cid, int(COM[r]), -pm_of(int(r), int(load[r])))
	var crew := _crew(sim, cid)
	var cv := {"id": next_id, "civ": cid, "leg": "out", "t0": t, "t1": t + walk,
		"from": [from.x, from.y], "entry": [entry.x, entry.y], "store": -1, "door": [entry.x, entry.y],
		"path": [], "load": _int_keys(load), "back": {}, "coin": int(bool(p.coin)), "scout": int(not met.has(cid)),
		"crew": crew}
	if not r_.is_empty():
		cv["mode"] = mode
		cv["sp"] = int(r_.port)
		cv["sea"] = (r_.pts as Array).duplicate()
	next_id += 1
	caravans.append(cv)
	version += 1
	if met.has(cid):                       # scouts (not met yet) arrive unannounced
		var what := _list_text(load)
		_news(t, cid, "A %s left %s for your colony%s" % [trip_word(cv), civ_name(sim, cid), (" with " + what) if what != "" else ""])

## reach-3: what a trip is called: "caravan", "trading ship" or "trading plane".
static func trip_word(cv: Dictionary) -> String:
	if not cv.has("mode"):
		return "caravan"
	return "trading plane" if int(cv.mode) == DT.M_PLANE else "trading ship"

## The same for the trip of civ cid that is on now (the toast of a deal: its traders stand at your storage).
func trip_word_of(cid: int) -> String:
	for cv in caravans:
		if int(cv.civ) == cid:
			return trip_word(cv)
	return "caravan"

## A passable tile APPROACH_R tiles from your crate toward `from` (nearest passable in a small spiral).
func _entry_tile(sim, from: Vector2i) -> Vector2i:
	var home: Vector2i = _col(sim).home
	var dx := Defs.wrap_dx(from.x, home.x)
	var dy := from.y - home.y
	var len := maxi(1, maxi(absi(dx), absi(dy)))
	var r := mini(APPROACH_R, len)
	var c := Vector2i(home.x + dx * r / len, clampi(home.y + dy * r / len, 1, Defs.WORLD_H - 2))
	for rad in range(0, 7):
		for oy in range(-rad, rad + 1):
			for ox in range(-rad, rad + 1):
				if maxi(absi(ox), absi(oy)) != rad:
					continue
				if sim.world.passable(c.x + ox, c.y + oy):
					return Vector2i(posmod(c.x + ox, Defs.WORLD_W), c.y + oy)
	return Vector2i(posmod(c.x, Defs.WORLD_W), c.y)

## One leg ends at cv.t1: start the next.
func _advance(sim, cv: Dictionary, t: int) -> void:
	var end := int(cv.t1)
	match String(cv.leg):
		"out":
			if _way_shut(sim, cv):                        # built over while they walked to the shore: they turn round
				_way_shut_home(sim, cv, end)
			elif cv.has("mode"):                          # lane E: board at their shore
				cv.leg = "sail"
				cv.t0 = end
				cv.t1 = end + _voyage_ticks(cv.sea, int(cv.mode))
			else:
				_approach(sim, cv)
				cv.leg = "in"
				cv.t0 = end
				cv.t1 = end + maxi(1, _path_steps(cv)) * NEAR_TICKS_PER_TILE
		"sail":
			if not _port_ok(sim, cv):
				_lost(sim, cv, end)
			elif _way_shut(sim, cv):                      # closed while they sailed: home with what they brought
				_way_shut_home(sim, cv, end)
				cv.t1 += _voyage_ticks(cv.sea, int(cv.mode))   # (the way back by sea)
			else:
				_approach(sim, cv)
				cv.leg = "in"
				cv.t0 = end
				cv.t1 = end + maxi(1, _path_steps(cv)) * NEAR_TICKS_PER_TILE
		"in":
			if not met.has(int(cv.civ)):
				meet(sim, int(cv.civ), "caravan")
			_swap(sim, cv, end)
			cv.leg = "trade"
			cv.t0 = end
			cv.t1 = end + DWELL_TICKS
		"trade":
			cv.leg = "back"
			cv.t0 = end
			cv.t1 = end + maxi(1, _path_steps(cv)) * NEAR_TICKS_PER_TILE
		"back":
			if cv.has("mode"):                            # lane E: sail home (lost if your port is gone)
				if not _port_ok(sim, cv):
					_lost(sim, cv, end)
				elif _way_shut(sim, cv):                  # closed while they traded: home round about, not over the bridge
					_way_shut_home(sim, cv, end)
					cv.t1 += _voyage_ticks(cv.sea, int(cv.mode))   # ... and no sooner than by sea
				else:
					cv.leg = "sailb"
					cv.t0 = end
					cv.t1 = end + _voyage_ticks(cv.sea, int(cv.mode))
			else:
				var a := Vector2i(int(cv.entry[0]), int(cv.entry[1]))
				var b := Vector2i(int(cv.from[0]), int(cv.from[1]))
				cv.leg = "home"
				cv.t0 = end
				cv.t1 = end + road_tiles(a, b) * far_ticks
		"sailb":
			_walk_home(cv, end)
		"home":
			_home(sim, cv, end)
			cv["gone"] = true
	version += 1

## Is the sea way of a trip that is about to sail closed (a bridge or new land since it was planned)? Never for a plane.
func _way_shut(sim, cv: Dictionary) -> bool:
	var tr = sim.get("transport")
	if tr == null or int(cv.get("mode", 0)) != DT.M_SHIP:
		return false
	return _check_water(sim.world, tr.water, int(DT.MODE_VESSEL[DT.M_SHIP]), cv.sea) != Lines.R_OK

## Their sea way is closed: they go home with all they carry, and you are told.
func _way_shut_home(sim, cv: Dictionary, end: int) -> void:
	_walk_home(cv, end)
	var txt := "The sea way is closed: a trading ship from %s went home" % civ_name(sim, int(cv.civ))
	_news(end, int(cv.civ), txt)
	if met.has(int(cv.civ)):
		_say(sim, txt + ".")

## The last leg of a sea or air trip: from their own shore to their capital.
func _walk_home(cv: Dictionary, end: int) -> void:
	cv.leg = "home"
	cv.t0 = end
	cv.t1 = end + maxi(1, road_tiles(cv.sea[0], Vector2i(int(cv.from[0]), int(cv.from[1]))) * far_ticks)

## Pick your nearest storage to the approach point and find a real path to it (once per caravan).
func _approach(sim, cv: Dictionary) -> void:
	var u0 := Time.get_ticks_usec()
	var entry := Vector2i(int(cv.entry[0]), int(cv.entry[1]))
	var tg := _target(sim, entry, _col(sim))
	var best = tg[0]
	var door: Vector2i = tg[1]
	var goals: Dictionary = tg[2]
	if best != null:
		cv.store = int(best.id)
	var u1 := Time.get_ticks_usec()
	var d0 := [Pathfind.border_calls, Pathfind.relabels, int(sim.world.gen_count), Pathfind.proved, Pathfind.oracle_usec,
		Pathfind.reach_calls, Array(Pathfind.orc_res)]
	var path = Pathfind.find(sim.world, entry, goals, door, PATH_EXPAND, true)
	var u2 := Time.get_ticks_usec()
	var keys: Array = []
	if path != null:
		for i in range((path as Array).size() - 1, -1, -1):
			keys.append(int(path[i]))
	if not keys.is_empty():
		var last := Defs.key_tile(int(keys[keys.size() - 1]))
		door = last
	cv.door = [door.x, door.y]
	cv.path = keys
	if ap_log.size() < AP_LOG_KEEP:
		ap_log.append({"tick": int(sim.tick), "civ": int(cv.civ), "entry": [entry.x, entry.y], "door": [door.x, door.y],
			"goals": goals.size(), "us": Time.get_ticks_usec() - u0, "pf_us": u2 - u1, "exp": Pathfind.last_expanded,
			"len": keys.size() if path != null else -1, "border": Pathfind.border_calls - int(d0[0]),
			"relabels": Pathfind.relabels - int(d0[1]), "gen": int(sim.world.gen_count) - int(d0[2]),
			"proved": Pathfind.proved - int(d0[3]), "orc_us": Pathfind.oracle_usec - int(d0[4]),
			"reach": Pathfind.reach_calls - int(d0[5]), "orc": _arr_sub(Array(Pathfind.orc_res), d0[6]),
			"warm_looks": warm_looks, "warm_work": warm_work})
		if ap_diag and path == null:
			var e: Dictionary = ap_log.back()
			e["full"] = Pathfind.connected(sim.world, entry, goals, true)
			e["region"] = str(Pathfind._region(entry, goals))
			e["start_area"] = Pathfind._flood_size(sim.world, [Defs.tkey(entry.x, entry.y)], 20001)
			e["goal_area"] = Pathfind._flood_size(sim.world, goals.keys(), 20001)
			e["big"] = Pathfind.find(sim.world, entry, goals, door, 60000) != null
			e["big_exp"] = Pathfind.last_expanded

static func _arr_sub(a: Array, b: Array) -> Array:
	var out: Array = []
	for i in a.size():
		out.append(int(a[i]) - int(b[i]))
	return out

## [storage building or null, its door (centre; your crate when none), the search's goal tiles]: your finished
## storage nearest the approach point and the ring of tiles round it. `colony` = whose storage (MP-WORLD: this
## trade's player, _col(sim)); null = sim.colony (static callers, tests).
static func _target(sim, entry: Vector2i, colony = null) -> Array:
	if colony == null:
		colony = sim.colony
	var best = null
	var bd := 1 << 30
	for b in colony.buildings:
		if b.done and colony.def(b.kind).has("store"):
			var d := Defs.tile_dist(entry, colony.center(b))
			if d < bd:
				bd = d
				best = b
	var door: Vector2i = colony.home
	var goals := {}
	if best != null:
		door = colony.center(best)
		goals = colony._ring_goals(best)
	if goals.is_empty():
		goals = {Defs.tkey(door.x, door.y): true}
	return [best, door, goals]

static func _path_steps(cv: Dictionary) -> int:
	var n := (cv.path as Array).size()
	if n > 0:
		return n
	return road_tiles(Vector2i(int(cv.entry[0]), int(cv.entry[1])), Vector2i(int(cv.door[0]), int(cv.door[1])))

## The swap at your storage: you take what you still lack from the load and pay with spare goods it takes
## (barter, matched in value) or in coin (stage 4).
func _swap(sim, cv: Dictionary, t: int) -> void:
	work += 1
	var cid := int(cv.civ)
	var colony = _col(sim)
	var c = _cs(sim, cid)
	var load: Dictionary = cv.load
	if c == null or not bool(c.alive):   # fallen while they were on the road: nobody to trade for, they leave with what they brought
		return
	var tech := int(c.tech)
	var pct := _civ_pct(sim, cid)
	var room: Array = _civ_stock(sim, c, t)[1]
	var cap := cap_of(cv)
	var e = _econ(sim)
	var coin: bool = e != null and _civ_money(sim, cid)
	# 1. what you would take (in load order: ascending resource index)
	var want := {}
	var keys := load.keys()
	keys.sort()
	for r in keys:
		if not bool(buy[r]):
			continue
		var n := mini(int(load[r]), lack(colony, r))
		if n > 0:
			want[r] = n
	# 2. what you can give: kinds it takes, its room, capacity home; most wanted (its price %) first
	var cand: Array = []
	for r in take_kinds(tech):
		if not bool(sell[r]) or not carries(cv, r):
			continue
		var n := mini(spare(colony, r), units_of(r, int(room[int(COM[r])])))
		if n > 0:
			cand.append([-int(pct[int(COM[r])]), r, n])
	cand.sort()
	var pr := {}                                          # unit prices fixed when the caravan arrives
	for r in Defs.RES_COUNT:
		pr[r] = unit_price(colony, r, pct)
	var bp := pr                                          # ... of what you take, pr = of what you give (civs-c1)
	var dip = sim.get("diplo")
	if dip != null:
		var adj: Array = dip.price_pct(cid, pid)
		if adj != NO_ADJ:
			bp = {}
			for r in Defs.RES_COUNT:
				bp[r] = _adj(pr[r], adj[0])
				pr[r] = _adj(pr[r], adj[1])
	var got := {}
	var gave := {}
	var coin_in := 0
	var coin_out := 0
	if coin:
		# you sell first (frees room), then buy; each side limited by the other's coin
		var wealth := int(c.wealth)
		var sold := 0
		var left := cap
		for e2 in cand:
			var r: int = e2[1]
			var p: int = pr[r]
			var n := mini(int(e2[2]), mini(left, (wealth - sold) / maxi(1, p * 10)))
			n = colony.hand_out(r, n) if n > 0 else 0
			if n <= 0:
				continue
			gave[r] = n
			left -= n
			sold += n * p * 10
		var cash := _to_theirs(e, cid, maxi(0, int(e.trade_cash()))) + sold     # their mills we can spend
		var paid := 0
		for r in want:
			var p: int = bp[r]
			var n := mini(int(want[r]), (cash - paid) / maxi(1, p * 10))
			n = colony.deposit_goods(r, n) if n > 0 else 0
			if n <= 0:
				continue
			got[r] = n
			paid += n * p * 10
		coin_out = _to_ours(e, cid, paid)
		coin_in = _to_ours(e, cid, sold)
		_civ_coin(sim, cid, paid - sold)
		if paid > 0 or sold > 0:
			e.trade_settle(civ_key(cid), coin_out, coin_in, "Trade with %s" % civ_name(sim, cid))
	else:
		# barter: plan what you take (worth no more than what you can give), hand over its value (the last unit
		# may round up), then take it into the room that frees; anything that did not fit is paid back
		var give_max := 0
		var left := cap
		for e2 in cand:
			var n := mini(int(e2[2]), left)
			left -= n
			give_max += n * int(pr[int(e2[1])])
		var take := {}
		var owed := 0
		for r in want:
			var n := mini(int(want[r]), (give_max - owed) / int(bp[r]))
			if n > 0:
				take[r] = n
				owed += n * int(bp[r])
		left = cap
		var paid := 0
		for e2 in cand:
			if paid >= owed or left <= 0:
				break
			var r: int = e2[1]
			var p: int = pr[r]
			var n := mini(mini(int(e2[2]), left), (owed - paid + p - 1) / p)
			n = colony.hand_out(r, n) if n > 0 else 0
			if n <= 0:
				continue
			gave[r] = n
			left -= n
			paid += n * p
		var took := 0
		for r in take:
			var n := mini(int(take[r]), (paid - took) / int(bp[r]))
			n = colony.deposit_goods(r, n) if n > 0 else 0
			if n <= 0:
				continue
			got[r] = n
			took += n * int(bp[r])
		# pay back what was over (it did not fit, or the value rounded): most expensive units first
		var back_keys := gave.keys()
		back_keys.sort_custom(func(x, y): return int(pr[x]) > int(pr[y]) or (int(pr[x]) == int(pr[y]) and int(x) < int(y)))
		for r in back_keys:
			var p: int = pr[r]
			var n := mini(int(gave[r]), (paid - took) / p)
			if n <= 0:
				continue
			n = colony.deposit_goods(r, n)
			gave[r] = int(gave[r]) - n
			paid -= n * p
			if int(gave[r]) <= 0:
				gave.erase(r)
	# the caravan carries home what you gave plus what you did not take
	for r in got:
		load[r] = int(load[r]) - int(got[r])
		if int(load[r]) <= 0:
			load.erase(r)
	cv.back = gave
	if got.is_empty() and gave.is_empty():
		_news(t, cid, "Traders from %s found nothing to swap" % civ_name(sim, cid))
		return
	trades += 1
	var used := {}
	for r in got:
		used[r] = int(bp[r])
	for r in gave:
		used[r] = int(pr[r])
	var d := {"tick": t, "civ": cid, "got": got, "gave": gave, "coin_in": coin_in, "coin_out": coin_out,
		"how": "coin" if coin else "barter", "prices": used}
	deals.append(d)
	if deals.size() > DEALS_KEEP:
		deals.pop_front()
	var txt := deal_text(d)
	_say(sim, "%s from %s: %s." % [_first_up(trip_word(cv)), civ_name(sim, cid), txt])
	_news(t, cid, "Traded with %s: %s" % [civ_name(sim, cid), txt])

## "got 12 food, 5 planks for 40 logs" (barter) / "bought 12 food for 2.40, sold 40 logs for 8.00" (coin, mills).
static func deal_text(d: Dictionary) -> String:
	var g := _list_text(d.got)
	var v := _list_text(d.gave)
	if String(d.get("how", "barter")) == "coin":
		var parts: Array = []
		if g != "":
			parts.append("bought %s for %s" % [g, _coins(int(d.coin_out))])
		if v != "":
			parts.append("sold %s for %s" % [v, _coins(int(d.coin_in))])
		return ", ".join(parts)
	if g == "":
		return "gave %s" % v
	if v == "":
		return "got %s" % g
	return "got %s for %s" % [g, v]

static func _first_up(w: String) -> String:
	return w[0].to_upper() + w.substr(1)

static func _coins(mills: int) -> String:
	return "%d.%02d" % [mills / 1000, absi(mills % 1000) / 10]

static func _list_text(m: Dictionary) -> String:
	var keys := m.keys()
	keys.sort()
	var parts: Array = []
	for r in keys:
		if int(m[r]) > 0:
			parts.append("%d %s" % [int(m[r]), Defs.RES_NAMES[int(r)]])
	return ", ".join(parts)

## Home: the civ stocks what it got and what you did not take (a fallen civ's caravan scatters).
func _home(sim, cv: Dictionary, t: int) -> void:
	var cid := int(cv.civ)
	var c = _cs(sim, cid)
	if c == null or not bool(c.alive):
		_news(t, cid, "A %s came home to fallen %s and scattered" % [trip_word(cv), civ_name(sim, cid)])
		if met.has(cid):      # lane worldview2: toast it too (view-only event, as the News tab: met civs only)
			_say(sim, "A %s came home to fallen %s and scattered." % [trip_word(cv), civ_name(sim, cid)])
		return
	var add := [0, 0]
	for r in cv.load:
		add[int(COM[r])] += pm_of(int(r), int(cv.load[r]))
	for r in cv.back:
		add[int(COM[r])] += pm_of(int(r), int(cv.back[r]))
	_civ_add(sim, cid, FOOD, add[0])
	_civ_add(sim, cid, GOODS, add[1])

func _news(t: int, cid: int, text: String) -> void:
	news.append({"tick": t, "civ": cid, "text": text})
	if news.size() > NEWS_KEEP:
		news.pop_front()
	version += 1

static func _int_keys(m: Dictionary) -> Dictionary:
	var out := {}
	var keys := m.keys()
	keys.sort()
	for k in keys:
		out[int(k)] = int(m[k])
	return out

# --- View API (positions: tiles, float; x wraps) ---------------------------------------------------

## Where the caravan's head is at time tf (sim ticks, fractional) and which way it faces (+1 right / -1 left).
func pos_of(cv: Dictionary, tf: float) -> Array:
	var t0 := float(cv.t0)
	var t1 := float(cv.t1)
	var f := clampf((tf - t0) / maxf(1.0, t1 - t0), 0.0, 1.0)
	match String(cv.leg):
		"out":
			return _lerp_road(Vector2i(int(cv.from[0]), int(cv.from[1])), _road_end(cv), f)
		"home":
			return _lerp_road(_road_end(cv), Vector2i(int(cv.from[0]), int(cv.from[1])), f)
		"sail":
			return along_route(cv.sea, f, false)
		"sailb":
			return along_route(cv.sea, f, true)
		"in":
			return _along(cv, f, false)
		"back":
			return _along(cv, f, true)
	var d := Vector2(float(cv.door[0]) + 0.5, float(cv.door[1]) + 0.5)
	return [d, 1]

## Where the long road ends: the approach entry by land, their shore (the route's first point) by sea / air.
static func _road_end(cv: Dictionary) -> Vector2i:
	if cv.has("mode"):
		return cv.sea[0]
	return Vector2i(int(cv.entry[0]), int(cv.entry[1]))

## Is the caravan on a vessel now? DT.M_SHIP / M_PLANE on a "sail" / "sailb" leg, else 0 (views draw a ship or plane).
static func vessel_mode(cv: Dictionary) -> int:
	var leg := String(cv.leg)
	return int(cv.mode) if cv.has("mode") and (leg == "sail" or leg == "sailb") else 0

## [pos (tiles, float, x wrapped), face] a fraction f along a waypoint route (Chebyshev leg lengths, as vessels move:
## Vessel.leg_len), reversed when rev. Analytic: the same after a load.
static func along_route(pts: Array, f: float, rev: bool) -> Array:
	var n := pts.size()
	if n == 0:
		return [Vector2.ZERO, 1]
	if n == 1:
		return [Vector2(float(pts[0].x) + 0.5, float(pts[0].y) + 0.5), 1]
	var total := Vessel.route_len(pts)
	var d := clampf(f, 0.0, 1.0) * float(total)
	if rev:
		d = float(total) - d
	var i := 1
	var acc := 0.0
	while i < n - 1 and acc + float(Vessel.leg_len(pts[i - 1], pts[i])) < d:
		acc += float(Vessel.leg_len(pts[i - 1], pts[i]))
		i += 1
	var a: Vector2i = pts[i - 1]
	var b: Vector2i = pts[i]
	var ln := float(maxi(1, Vessel.leg_len(a, b)))
	var fr := clampf((d - acc) / ln, 0.0, 1.0)
	var dx := float(Defs.wrap_dx(b.x, a.x))
	var p := Vector2(float(a.x) + dx * fr + 0.5, lerpf(float(a.y), float(b.y), fr) + 0.5)
	p.x = fposmod(p.x, float(Defs.WORLD_W))
	var face := 1 if dx >= 0.0 else -1
	if rev:
		face = -face
	return [p, face]

static func _lerp_road(a: Vector2i, b: Vector2i, f: float) -> Array:
	var dx := float(Defs.wrap_dx(b.x, a.x))
	var p := Vector2(float(a.x) + dx * f + 0.5, lerpf(float(a.y), float(b.y), f) + 0.5)
	p.x = fposmod(p.x, float(Defs.WORLD_W))
	return [p, 1 if dx >= 0.0 else -1]

func _along(cv: Dictionary, f: float, rev: bool) -> Array:
	var keys: Array = cv.path
	var n := keys.size() + 1 if not keys.is_empty() else 2        # points: the entry, then each path tile (or the door)
	var s := f * float(n - 1)
	var i := mini(int(s), n - 2)
	var fr := s - float(i)
	var ia := i
	var ib := i + 1
	if rev:
		ia = n - 1 - i
		ib = n - 2 - i
	var a := _pt(cv, ia)
	var b := _pt(cv, ib)
	var dx := float(Defs.wrap_dx(b.x, a.x))
	var p := Vector2(float(a.x) + dx * fr + 0.5, lerpf(float(a.y), float(b.y), fr) + 0.5)
	p.x = fposmod(p.x, float(Defs.WORLD_W))
	var face := 1
	if dx < 0.0:
		face = -1
	elif dx == 0.0:
		var whole := Defs.wrap_dx(_pt(cv, n - 1).x, _pt(cv, 0).x)
		face = (1 if whole >= 0 else -1) * (-1 if rev else 1)
	return [p, face]

## Point i of the approach (0 = the entry tile, then the path tiles; no path = the door).
static func _pt(cv: Dictionary, i: int) -> Vector2i:
	if i <= 0:
		return Vector2i(int(cv.entry[0]), int(cv.entry[1]))
	var keys: Array = cv.path
	if keys.is_empty():
		return Vector2i(int(cv.door[0]), int(cv.door[1]))
	return Defs.key_tile(int(keys[mini(i - 1, keys.size() - 1)]))

## Every walker of the caravan at time tf: [[kind ("trader" | "pack" | "cart"), index, pos (tiles), face]], head first.
## Walkers follow the head down the current leg MEMBER_GAP_TICKS apart; at your storage they stand round the door.
func members(cv: Dictionary, tf: float) -> Array:
	var crew: Array = cv.crew
	var kinds: Array = []
	for i in int(crew[0]):
		kinds.append(["trader", i])
	for i in int(crew[1]):
		kinds.append(["pack", i])
	for i in int(crew[2]):
		kinds.append(["cart", i])
	if int(crew[0]) > 1:                 # the last trader walks at the back
		var tail = kinds[int(crew[0]) - 1]
		kinds.remove_at(int(crew[0]) - 1)
		kinds.append(tail)
	var out: Array = []
	if vessel_mode(cv) != 0:                 # lane E: everyone is aboard
		var pf0: Array = pos_of(cv, tf)
		for i in kinds.size():
			out.append([kinds[i][0], kinds[i][1], pf0[0], pf0[1]])
		return out
	if String(cv.leg) == "trade":
		var d := Vector2(float(cv.door[0]) + 0.5, float(cv.door[1]) + 0.5)
		for i in kinds.size():
			var off := Vector2(float((i % 3) - 1) * 1.1, float(i / 3) * 0.9 + 0.3)
			out.append([kinds[i][0], kinds[i][1], d + off, 1 if i % 2 == 0 else -1])
		return out
	for i in kinds.size():
		var pf: Array = pos_of(cv, maxf(float(cv.t0), tf - float(i * MEMBER_GAP_TICKS)))
		out.append([kinds[i][0], kinds[i][1], pf[0], pf[1]])
	return out

## What a civ offers / takes now (resource indices) for the Trade screen.
func offers(sim, cid: int) -> Array:
	var c = _cs(sim, cid)
	if c == null or not bool(c.alive):
		return []
	var sur: Array = _civ_stock(sim, c, sim.tick)[0]
	var out: Array = []
	for com in [FOOD, GOODS]:
		if int(sur[com]) > 0:
			out += offer_kinds(int(c.tech), com)
	return out

func wants(sim, cid: int) -> Array:
	var c = _cs(sim, cid)
	if c == null or not bool(c.alive):
		return []
	var s: Dictionary = sim.civs.summary(cid)
	var short: Array = s.get("shortage", [])
	var out: Array = []
	for r in take_kinds(int(c.tech)):
		if short.has(["food", "goods"][int(COM[r])]):
			out.append(r)
	return out

## One met civ for the Trade screen: name, mood/cause line, distance, offers/wants, caravan state, last deals.
## now = mode_for when the caller knows it already (it can follow a whole sea way), -2 = ask here.
func summary_of(sim, cid: int, now := -2) -> Dictionary:
	var s: Dictionary = sim.civs.summary(cid) if sim.civs != null else {}
	var cv = null
	for c in caravans:
		if int(c.civ) == cid:
			cv = c
	var state := ""
	if not met.has(cid):
		state = "not met"
	elif not in_reach(cid):
		state = far_text(cid)
	elif cv == null:
		state = "no caravan on the road"
		if routes.has(cid):
			var m := mode_for(sim, cid) if now == -2 else now
			state = {DT.M_SHIP: "no trading ship on the way", DT.M_PLANE: "no trading plane on the way", -1: "nobody can come now"}.get(m, state)
	elif cv.has("mode"):
		state = _trip_state(sim, cv)
	else:
		var left := maxi(0, int(cv.t1) - int(sim.tick)) / 30
		match String(cv.leg):
			"out":
				state = "caravan on the road (here in ~%s)" % _dur(left + APPROACH_R * NEAR_TICKS_PER_TILE / 30)
			"in":
				state = "caravan arriving (%s)" % _dur(left)
			"trade":
				state = "caravan at your storage"
			"back":
				state = "caravan leaving"
			_:
				state = "caravan going home (%s)" % _dur(left)
	var recent: Array = []
	for d in deals:
		if int(d.civ) == cid:
			recent.append(d)
	return {"id": cid, "name": civ_name(sim, cid), "mood": String(s.get("mood", "")), "cause": String(s.get("cause", "")),
		"pop": int(s.get("pop", 0)), "tech": int(s.get("tech", 0)), "alive": bool(s.get("alive", true)),
		"dist": dist_of(cid), "state": state, "offers": offers(sim, cid), "wants": wants(sim, cid),
		"coin": uses_coin(sim, cid), "deals": recent, "met": met.get(cid, [])}

## reach-3: where a trip by ship or plane is, for summary_of.
func _trip_state(sim, cv: Dictionary) -> String:
	var air := int(cv.mode) == DT.M_PLANE
	var what := "plane" if air else "ship"
	var left := maxi(0, int(cv.t1) - int(sim.tick)) / 30
	match String(cv.leg):
		"out":
			var rest := _voyage_ticks(cv.sea, int(cv.mode)) + Defs.tile_dist(Vector2i(int(cv.entry[0]), int(cv.entry[1])), _col(sim).home) * NEAR_TICKS_PER_TILE
			return "goods on the way to the trading %s (here in ~%s)" % [what, _dur(left + rest / 30)]
		"sail":
			return "trading %s (landing in %s)" % ["plane in the air" if air else "ship at sea", _dur(left)]
		"in":
			return "traders from the %s arriving (%s)" % [what, _dur(left)]
		"trade":
			return "traders from the %s at your storage" % what
		"back":
			return "traders going back to the %s" % what
		"sailb":
			return "trading %s home (%s)" % ["plane flying" if air else "ship sailing", _dur(left)]
	return "traders going home from the %s (%s)" % [what, _dur(left)]

static func _dur(sec: int) -> String:
	if sec >= 3600:
		return "%dh %02dm" % [sec / 3600, (sec % 3600) / 60]
	if sec >= 60:
		return "%dm" % (sec / 60)
	return "%ds" % sec

func met_ids() -> Array:
	var ids := met.keys()
	ids.sort()
	return ids

# --- Save / hash --------------------------------------------------------------------------------

func has_state() -> bool:
	if not met.is_empty() or not caravans.is_empty() or not deals.is_empty() or not news.is_empty() or not routes.is_empty():
		return true
	for r in Defs.RES_COUNT:
		if int(keep[r]) != -1 or bool(sell[r]) != default_sell(r) or not bool(buy[r]):
			return true
	return false

func to_save() -> Dictionary:
	var m: Array = []
	for cid in met_ids():
		m.append([cid, int(met[cid][0]), String(met[cid][1])])
	var cvs: Array = []
	for cv in caravans:
		cvs.append(_cv_out(cv))
	var ds: Array = []
	for d in deals:
		ds.append([int(d.tick), int(d.civ), _pairs(d.got), _pairs(d.gave), int(d.coin_in), int(d.coin_out), String(d.how), _pairs(d.get("prices", {}))])
	var ns: Array = []
	for n in news:
		ns.append([int(n.tick), int(n.civ), String(n.text)])
	var out := {"met": m, "keep": keep.duplicate(), "sell": sell.duplicate(), "buy": buy.duplicate(), "caravans": cvs,
		"deals": ds, "news": ns, "next_id": next_id, "trades": trades}
	if not routes.is_empty():                # lane E: optional key (absent = no sea / air route: older saves unchanged)
		var rs: Array = []
		var ids := routes.keys()
		ids.sort()
		for cid in ids:
			var r: Dictionary = routes[cid]
			rs.append([int(cid), int(r.mode), int(r.port), int(bool(r.force)), int(r.bad), _flat(r.pts)])
		out["routes"] = rs
	return out

func canonical() -> Array:
	var s := to_save()
	var a := [s.met, s.keep, s.sell, s.buy, s.caravans, s.deals, s.news, s.next_id, s.trades]
	if s.has("routes"):
		a.append(s.routes)
	return a

static func _flat(pts: Array) -> Array:
	var out: Array = []
	for p in pts:
		out.append(int(p.x))
		out.append(int(p.y))
	return out

static func _unflat(a) -> Array:
	var out: Array = []
	if typeof(a) != TYPE_ARRAY:
		return out
	for i in range(0, (a as Array).size() - 1, 2):
		out.append(Vector2i(int(a[i]), int(a[i + 1])))
	return out

static func _pairs(m: Dictionary) -> Array:
	var keys := m.keys()
	keys.sort()
	var out: Array = []
	for k in keys:
		out.append([int(k), int(m[k])])
	return out

static func _unpairs(a) -> Dictionary:
	var out := {}
	if typeof(a) != TYPE_ARRAY:
		return out
	for p in a:
		out[int(p[0])] = int(p[1])
	return out

static func _cv_out(cv: Dictionary) -> Array:
	var a := [int(cv.id), int(cv.civ), String(cv.leg), int(cv.t0), int(cv.t1), [int(cv.from[0]), int(cv.from[1])],
		[int(cv.entry[0]), int(cv.entry[1])], int(cv.store), [int(cv.door[0]), int(cv.door[1])],
		(cv.path as Array).duplicate(), _pairs(cv.load), _pairs(cv.back), int(cv.coin), int(cv.scout),
		[int(cv.crew[0]), int(cv.crew[1]), int(cv.crew[2])]]
	if cv.has("mode"):                       # lane E: only a sea / air caravan has these (older ones hash as before)
		a.append_array([int(cv.mode), int(cv.sp), _flat(cv.sea)])
	return a

static func _cv_in_base(a: Array) -> Dictionary:
	var path: Array = []
	for k in a[9]:
		path.append(int(k))
	return {"id": int(a[0]), "civ": int(a[1]), "leg": String(a[2]), "t0": int(a[3]), "t1": int(a[4]),
		"from": [int(a[5][0]), int(a[5][1])], "entry": [int(a[6][0]), int(a[6][1])], "store": int(a[7]),
		"door": [int(a[8][0]), int(a[8][1])], "path": path, "load": _unpairs(a[10]), "back": _unpairs(a[11]),
		"coin": int(a[12]), "scout": int(a[13]), "crew": [int(a[14][0]), int(a[14][1]), int(a[14][2])]}

static func _cv_in(a: Array) -> Dictionary:
	var cv := _cv_in_base(a)
	if a.size() > 17:                        # lane E: a sea / air caravan
		cv["mode"] = int(a[15])
		cv["sp"] = int(a[16])
		cv["sea"] = _unflat(a[17])
	return cv

func _load(d: Dictionary) -> void:
	met = {}
	for e in d.get("met", []):
		met[int(e[0])] = [int(e[1]), String(e[2])]
	for key in ["keep", "sell", "buy"]:
		var a = d.get(key, [])
		if typeof(a) == TYPE_ARRAY:
			for r in mini((a as Array).size(), Defs.RES_COUNT):
				if key == "keep":
					keep[r] = int(a[r])
				elif key == "sell":
					sell[r] = bool(a[r])
				else:
					buy[r] = bool(a[r])
	caravans = []
	for a in d.get("caravans", []):
		caravans.append(_cv_in(a))
	deals = []
	for a in d.get("deals", []):
		deals.append({"tick": int(a[0]), "civ": int(a[1]), "got": _unpairs(a[2]), "gave": _unpairs(a[3]),
			"coin_in": int(a[4]), "coin_out": int(a[5]), "how": String(a[6]),
			"prices": _unpairs(a[7]) if (a as Array).size() > 7 else {}})
	news = []
	for a in d.get("news", []):
		news.append({"tick": int(a[0]), "civ": int(a[1]), "text": String(a[2])})
	next_id = int(d.get("next_id", 1))
	trades = int(d.get("trades", 0))
	routes = {}
	for a in d.get("routes", []):            # lane E (absent in older saves)
		routes[int(a[0])] = {"mode": int(a[1]), "port": int(a[2]), "force": int(a[3]) != 0, "bad": int(a[4]),
			"pts": _unflat(a[5])}
