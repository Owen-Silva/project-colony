extends RefCounted
## Fake colony for the citizens module (CITIZENS_CONTRACT.md section 3): implements the whole host interface plus the
## stub-only API, and runs the "Stub production model" (eating, work, building sites, night) calling the facade's
## ledger hooks and events exactly where the real colony will in phase 1. It is the reference for CIT-HOOK:
##   goods enter stock  -> stock[r] += n, then cit.deposit(owner, r, n)
##   goods leave stock  -> got = cit.take(owner, r, n), then stock[r] -= got (only what the ledger allowed)
##   a meal             -> r = cit.take_meal(aid); r >= 0: stock[r] -= 1
##   a site finishes    -> builders freed (job NONE), then cit.on_building_done(bid)
## Integer only, deterministic (rolls via DefsCit.hash3), no allocation per tick on the hot path.
## The map is a (2*half+1)^2 tile grid round CENTER; outside it everything reads as water.
## Landing supplies are credited to the public by attach() (cit.deposit(0, r, n)); form_landing does not.

const Defs = preload("res://sim/defs.gd")
const DefsCit = preload("res://sim/citizens/defs_cit.gd")
const Families = preload("res://sim/families.gd")
const Levels = preload("res://sim/levels.gd")       # v0.2.4 LV-CIT: cit_upgrade reads the level

const CENTER := Vector2i(1000, 500)
const SALT_CELL := 0x5c11
const SALT_TILE := 0x5711
const SALT_STREAM := 0x5a7e
const SALT_EAT := 0x5ea7
const UNIT := DefsCit.DAY_WORK_TICKS * 100      # accumulator units per produced good (units_day x work_pct per tick)
const FAR := 1 << 60
const BUSH_FOOD_DAY := 8                        # a forager yields at most 8 food per bush in its radius per game day
const DELIVER_EVERY := 30                       # a site short of materials retries its delivery once a second
const WALK_MAX := 96                            # tiles fed to cit.walked per daily walk (cheap trail feed)
const GATHER_WORDS := {"woodcutter": "trees", "quarry": "rock", "forager": "berry bushes"}

# --- Public state (contract: tick, stock, seed, difficulty) --------------------------------------------------
var tick := 0
var stock: Array = []
var seed := 1
var difficulty := 1
var stage := 1                  # cit_stage(); settable by tests
var full_checks := 0            # cit_placement_error calls (tests read it)
var map_ver := 0                # bumped by every road or building written (lane cit-perf: _ok_at below)
var _ok_at := []                # the last full check that passed [kind, x, y, tick, map_ver] (derived, never saved)
var _gtab := {}                 # kind -> terrain table for _gather_count (derived)
var news: Array = []            # cit_news lines, newest last (view only)
var meals := 0
var room := 1 << 20              # cit_room (lane cit-idle r2); tests set 0 for a full town
var missed := 0
var rations := 0
var cit = null                  # the facade (attach)

# --- Map --------------------------------------------------------------------------------------------------
var half := 48
var side := 97
var x0 := 0
var y0 := 0
var terr := PackedByteArray()
var road := PackedByteArray()
var block := PackedInt32Array()

# --- People (index i = position in agents; ids ascending, never removed in the stub) ----------------------
var agents: Array = []          # Dictionaries {id, hh, gov, ls, born, b, sh, job, jt, x, y, hunger}
var _aidx := {}                 # aid -> index
var _aids := PackedInt32Array()
var _ls := PackedInt32Array()
var _job := PackedInt32Array()
var _jt := PackedInt32Array()
var _hunger := PackedInt32Array()
var _eph := PackedInt32Array()       # eat phase (tick % EAT_INTERVAL)
var _eatn := PackedInt32Array()      # eat moments seen (children skip every second one)
var _wph := PackedInt32Array()       # day_time of the daily walk
var _acc := PackedInt64Array()       # production accumulator
var _rate := PackedInt32Array()      # units a day of the current BUILDING / COMMONS job (0 = none)
var _ready := PackedInt64Array()     # tick from which the BUILDING job produces (FAR = not yet)
var _warm := PackedByteArray()       # job tile within WARM_RADIUS of a finished campfire
var _next_aid := 1
var _groups: Array = []

# --- Buildings (ids ascending, sites included) ------------------------------------------------------------
var _b := {}                    # bid -> Dictionary
var _bids := PackedInt32Array()
var _depots := PackedInt32Array()
var _fires := PackedInt32Array()    # finished campfire ids
var _next_bid := 1
var _capacity := 0
var _pub_site := 0              # lowest unfinished public site (crew target), 0 = none
var _commons_rate := PackedInt32Array()

# --- Clock ------------------------------------------------------------------------------------------------
var _day_time := 0
var _day := 1
var _law_pct := 100
var _fires_law := false
var _stepped := false

func _init(p_seed: int = 1, p_difficulty: int = 1, opts: Dictionary = {}) -> void:
	seed = p_seed
	difficulty = p_difficulty
	half = int(opts.get("half", 48))
	stage = int(opts.get("stage", 1))
	side = 2 * half + 1
	x0 = CENTER.x - half
	y0 = CENTER.y - half
	_commons_rate.resize(Defs.RES_COUNT)
	_commons_rate.fill(0)
	for c in DefsCit.COMMONS:
		var u: Array = DefsCit.UNITS_DAY[String(c[1])]
		_commons_rate[int(c[0])] = int(u[1]) * DefsCit.COMMONS_PCT / 100
	_gen_map()
	var party: Dictionary = DefsCit.party(difficulty)
	var fams: Array = opts.get("families", party["families"])
	var heads := 0
	for f in fams:
		heads += int(f[0]) + int(f[1]) + int(f[2])
	stock.resize(Defs.RES_COUNT)
	stock.fill(0)
	stock[Defs.Res.LOGS] = int(DefsCit.SUPPLY_PER_HEAD[0]) * heads
	stock[Defs.Res.STONE] = int(DefsCit.SUPPLY_PER_HEAD[1]) * heads
	stock[Defs.Res.FOOD] = int(DefsCit.SUPPLY_PER_HEAD[2]) * heads
	var crate := _new_building("crate", CENTER.x, CENTER.y, 0)
	crate["store"] = DefsCit.CRATE_BASE + DefsCit.CRATE_PER_HEAD * heads
	_complete(crate, false)
	if bool(opts.get("campfire", party["campfire"])):
		_complete(_new_building("campfire", CENTER.x, CENTER.y + 3, 0), false)
	if bool(opts.get("path", false)):
		add_path(CENTER.x + 1, CENTER.y, CENTER.x + 20, CENTER.y)
		add_path(CENTER.x + 20, CENTER.y, CENTER.x + 20, CENTER.y + 14)
	for f in fams:
		var ids: Array = []
		for ls in 3:
			for k in int(f[ls]):
				ids.append(_new_agent(ls, 0))
		_groups.append(ids)

# === Stub-only API ==========================================================================================

## The facade whose hooks the stub calls. Credits the landing supplies to the public (form_landing does not).
func attach(p_cit) -> void:
	cit = p_cit
	for r in Defs.RES_COUNT:
		var n: int = stock[r]
		if n > 0:
			cit.deposit(0, r, n)

func landing_groups() -> Array:
	return _groups.duplicate(true)

## One colony tick (call before cit.step(tick)).
func step(t: int) -> void:
	tick = t
	var tt := Defs.START_DAY_TIME + t
	_day_time = tt % Defs.DAY_TICKS
	_day = tt / Defs.DAY_TICKS + 1
	var night := _day_time >= Defs.NIGHT_START
	if cit != null:
		var wd: int = DefsCit.WORK_DAYS.find(cit.law("work_day"))
		_law_pct = int(DefsCit.WORK_DAY_PCT[wd]) if wd >= 0 else 100
		_fires_law = str(cit.law("night_work")) == "fires"
	if not _stepped or _day_time == 0 or _day_time == Defs.NIGHT_START:
		_stepped = true
		for i in _aids.size():
			_warm[i] = 1 if _warm_at(_job_tile(i)) else 0
			_reposition(i)
	var n := _aids.size()
	# eating
	var em := t % Defs.EAT_INTERVAL
	for i in n:
		if _eph[i] == em:
			_eat(i)
	# stock total vs depot capacity (output pauses when full)
	var total := 0
	for r in Defs.RES_COUNT:
		total += int(stock[r])
	var full := total >= _capacity
	# work
	var hstep: int = Defs.HUNGER_STEP[clampi(difficulty, 0, 2)]
	var hfloor: int = Defs.HUNGER_FLOOR[clampi(difficulty, 0, 2)]
	for i in n:
		var job := _job[i]
		if job == DefsCit.Job.NONE:
			continue
		if _day_time == _wph[i]:
			_walk_line(i)
		if night and not (_fires_law and _warm[i] == 1):
			continue
		var pct: int = (DefsCit.ELDER_WORK_PCT if _ls[i] == 2 else 100) * _law_pct / 100
		var h := _hunger[i]
		if h > 0:
			pct = pct * maxi(hfloor, 100 - h * hstep) / 100
		if job == DefsCit.Job.BUILDING or job == DefsCit.Job.HIRED:   # v0.2.1: a hire works the employer's building
			if t < _ready[i] or full or _rate[i] <= 0:
				continue
			var acc := _acc[i] + _rate[i] * pct
			if acc >= UNIT:
				acc = UNIT if not _produce_at(_jt[i]) else acc - UNIT
			_acc[i] = acc
		elif job == DefsCit.Job.COMMONS:
			if full or _rate[i] <= 0:
				continue
			var acc2 := _acc[i] + _rate[i] * pct
			if acc2 >= UNIT:
				acc2 -= UNIT
				var hh: int = agents[i]["hh"]
				_add_stock(hh, _jt[i], 1)
			_acc[i] = acc2
		elif job == DefsCit.Job.SITE:
			var sid := _jt[i]
			if _b.has(sid):
				var s: Dictionary = _b[sid]
				if not bool(s["done"]):
					_build(s, pct)
		elif job == DefsCit.Job.CREW:
			if _pub_site > 0:
				_build(_b[_pub_site], pct)
			elif not full:
				var acc3 := _acc[i] + int(_commons_rate[Defs.Res.LOGS]) * pct
				if acc3 >= UNIT:
					acc3 -= UNIT
					_add_stock(0, Defs.Res.LOGS, 1)
				_acc[i] = acc3
		elif job == DefsCit.Job.BOUNTY:     # lane gov-laws: by hand for Owen's bounty; the load is the bounty's
			var br: int = cit.gov.bounty_res(_jt[i]) if cit != null else -1
			if full or _rate[i] <= 0 or br < 0:
				continue
			var acc4 := _acc[i] + _rate[i] * pct
			if acc4 >= UNIT:
				acc4 -= UNIT
				_acc[i] = acc4
				_add_stock(-(_jt[i] * DefsCit.BOUNTY_CO + int(agents[i]["hh"])), br, 1)
			else:
				_acc[i] = acc4

## Owen's public work: a public site (the crew builds it).
func place_public(kind: String, x: int, y: int) -> int:
	return cit_place(kind, x, y, 0)

## A finished building at once (fixtures): no cost taken; calls cit.on_building_done.
func place_done(kind: String, x: int, y: int, owner: int) -> int:
	if _placement_error(kind, x, y) != "":
		return 0
	var b := _new_building(kind, x, y, owner)
	_complete(b, true)
	return int(b["id"])

## A straight path (fixtures), Bresenham, both ends included.
func add_path(ax: int, ay: int, bx: int, by: int) -> void:
	var dx := absi(bx - ax)
	var dy := -absi(by - ay)
	var sx := 1 if ax < bx else -1
	var sy := 1 if ay < by else -1
	var err := dx + dy
	var x := ax
	var y := ay
	for k in dx - dy + 1:
		var g := _gi(x, y)
		if g >= 0:
			road[g] = 1
			map_ver += 1
		if x == bx and y == by:
			break
		var e2 := 2 * err
		if e2 >= dy:
			err += dy
			x += sx
		if e2 <= dx:
			err += dx
			y += sy

## A birth (parent > 0, joins at the parent's tile) or an arrival (parent 0); calls cit.on_agent_added.
func add_agent(ls: int, parent_aid: int) -> int:
	var aid := _new_agent(ls, parent_aid)
	var i: int = _aidx[aid]
	_warm[i] = 0
	_reposition(i)
	if cit != null:
		cit.on_agent_added(aid, parent_aid)
	return aid

## Nearest placeable spot by rings (fixtures; slow, never in cit.step). Keeps a 1-tile gap to other buildings.
## Vector2i(-1, -1) = none.
func free_spot(kind: String, near: Vector2i) -> Vector2i:
	if not Defs.has_kind(kind):
		return Vector2i(-1, -1)
	var bd: Dictionary = Defs.bdef(kind)
	var sz: Vector2i = bd["size"]
	if bd.has("gather"):
		near = _nearest_terrain(bd["gather"], near)    # search round the nearest patch, not the centre
	for d in half * 2 + 1:
		var cnt := 8 * d
		if d == 0:
			cnt = 1
		for k in cnt:
			var p := _ring_point(d, k)
			var x := near.x + p.x
			var y := near.y + p.y
			if not _gap_free(x, y, sz):
				continue
			if _placement_error(kind, x, y) == "":
				return Vector2i(x, y)
	return Vector2i(-1, -1)

## Map rows round (cx, cy), joined with "\n" (legend in the contract).
func ascii(cx: int, cy: int, h: int) -> String:
	var rows := PackedStringArray()
	for y in range(cy - h, cy + h + 1):
		var row := ""
		for x in range(cx - h, cx + h + 1):
			row += _tile_char(x, y)
		rows.append(row)
	return "\n".join(rows)

func report() -> Dictionary:
	var hungry := 0
	var homeless := 0
	for i in _aids.size():
		if _hunger[i] > 0:
			hungry += 1
		if int(agents[i]["sh"]) == 0:
			homeless += 1
	var homes := 0
	var sites := 0
	var built := {}
	for bid in _bids:
		var b: Dictionary = _b[bid]
		var kind: String = b["kind"]
		if not bool(b["done"]):
			sites += 1
			continue
		built[kind] = int(built.get(kind, 0)) + 1
		if DefsCit.HOME_KINDS.has(kind):
			homes += 1
	var total := 0
	for r in Defs.RES_COUNT:
		total += int(stock[r])
	return {"meals": meals, "missed": missed, "rations": rations, "hungry_now": hungry, "homeless_now": homeless,
		"housed": _aids.size() - homeless, "homes": homes, "sites": sites, "pop": _aids.size(), "built": built,
		"stock_total": total, "capacity": _capacity}

# === Host interface (CITIZENS_CONTRACT section 3) ===========================================================

func cit_day_time() -> int:
	return _day_time

func cit_day() -> int:
	return _day

## Lane cit-idle4: the stub has no public food to bank (citizens.crew_places = the places set).
func bank_places() -> int:
	return 0

## Lane v021-crewwage: the stub has no public buildings, no economy and no idle-adult pool of its own.
func pub_staff_jobs() -> int:
	return 0

## Lane crew-fix: nothing is remembered here.
func recount_places() -> void:
	pass

func pub_staff_rows() -> Array:
	return []

func crew_posts_sync() -> void:
	pass

## Lane econ-food: the stub has no economy, so nobody to send gathering after the charter.
func hungry_hands() -> void:
	pass

func cit_idle_adults() -> PackedInt32Array:
	return PackedInt32Array()

func cit_jobless_adults() -> PackedInt32Array:
	return PackedInt32Array()

## Lane v021-crewsim: no public buildings, so no qualified posts to fill first.
func crew_qual_gaps() -> Array:
	return []

func crew_qual_idle(_kind: String) -> PackedInt32Array:
	return PackedInt32Array()

func cit_post_ok(_aid: int, _kind: String) -> bool:
	return true

func cit_stage() -> int:
	return stage

## Lane cit-idle r2: free storage for good r (the stub has no depots: `room`, settable by tests).
func cit_room(_r: int) -> int:
	return room

func cit_center() -> Vector2i:
	return CENTER

func cit_radius() -> int:
	return Defs.COLONY_RADIUS

func cit_stock(r: int) -> int:
	return int(stock[r]) if r >= 0 and r < stock.size() else 0

## host_colony.gd cit_public_need: what the open public sites still need of good r.
func cit_public_need(r: int) -> int:
	var n := 0
	for bid in _bids:
		var b: Dictionary = _b[bid]
		if not bool(b.get("done", false)) and int(b.get("own", 0)) == 0:
			n += int(b["need_res"][r])
	return n

func cit_public_need_now(r: int) -> int:
	return cit_public_need(r)

## host_colony.gd cit_incoming: the stub delivers at once, nothing is ever on the way.
func cit_incoming(_bid: int, _r: int) -> int:
	return 0

func cit_agent_ids() -> PackedInt32Array:
	return _aids

func cit_agent(aid: int) -> Dictionary:
	if not _aidx.has(aid):
		return {}
	return agents[int(_aidx[aid])]

## Lane births (weddings.gd), as host_colony: the daily walk's cheap reads.
func cit_ls(aid: int) -> int:
	return int(agents[int(_aidx[aid])]["ls"]) if _aidx.has(aid) else -1

func cit_next_able(mem: Array, list: PackedInt32Array, i: int) -> int:
	while i < list.size() and cit_ls(mem[list[i]][0]) != 0:
		i += 1
	return i

func cit_next_grown(mem: Array, list: PackedInt32Array, i: int) -> int:
	while i < list.size():
		var grown := 0
		for aid in mem[list[i]]:
			grown += 1 if cit_ls(aid) != 1 else 0
		if grown >= 3:
			break
		i += 1
	return i

func cit_born(aid: int) -> int:
	return int(agents[int(_aidx[aid])]["born"]) if _aidx.has(aid) else 0

func cit_par(aid: int) -> int:
	return int(agents[int(_aidx[aid])].get("par", 0)) if _aidx.has(aid) else 0

func cit_set_par(aid: int, n: int) -> void:
	if _aidx.has(aid):
		agents[int(_aidx[aid])]["par"] = n

func cit_home_beds(bid: int) -> int:
	return int(_b[bid]["beds"]) if _b.has(bid) and bool(_b[bid]["done"]) else 0

func cit_public_homes() -> Array:
	var beds := 0
	var out: Array = []
	for bid in _bids:
		var b: Dictionary = _b[bid]
		if int(b["own"]) == 0 and bool(b["done"]) and DefsCit.is_home(str(b["kind"])):
			out.append([bid, int(b["beds"])])
			beds += int(b["beds"])
	return [beds, out]

func cit_bed_balance() -> int:
	var free: int = cit_public_homes()[0]
	for hid in cit.hh.ids():
		var home: int = cit.hh.home[hid]
		var own_beds := cit_home_beds(home) if home > 0 and int(_b[home]["own"]) == hid else 0
		free -= maxi(0, int(cit.hh.size_of(hid)) - own_beds)
	return free

func cit_building_ids() -> PackedInt32Array:
	return _bids

func cit_building(bid: int) -> Dictionary:
	if not _b.has(bid):
		return {}
	return _b[bid]

## host_colony.gd cit_desirability (v0.2.4 LV-CIT): the stub has no levels; a test sets a record's "desir"
## ({score, need, block, parts}) to drive the upgrade trigger. {} = none (never upgrades).
func cit_desirability(bid: int) -> Dictionary:
	if not _b.has(bid):
		return {}
	return _b[bid].get("desir", {})

## host_colony.gd cit_upgrade: the stub only marks the record ("up", "up_by"); the step's work and goods are the
## colony's (Levels), not modelled here. Refused like Levels.can_upgrade's owner / state checks.
func cit_upgrade(bid: int, hid: int, _tick: int) -> String:
	if not _b.has(bid):
		return "no such building"
	var b: Dictionary = _b[bid]
	if not bool(b.get("done", false)):
		return "still being built"
	if int(b.get("up", 0)) > 0:
		return "already upgrading"
	if int(b.get("own", 0)) != hid:
		return "a family owns it"
	b["up"] = Levels.lv(b) + 1
	b["up_by"] = hid
	return ""

func cit_upgrades_running() -> int:
	var n := 0
	for bid in _bids:
		if int(_b[bid].get("up_by", 0)) > 0 and int(_b[bid].get("up", 0)) > 0:
			n += 1
	return n

## Lane births (home_growth.gd): host_colony.gd's answers, from what a test sets.
var at_cap := false             # cit_at_cap: nobody else fits in the town
var savings := [0, 0]           # cit_savings: [money to spend, colonists it belongs to]
var growth_steps := {}          # cit_growth_offer: {level now: [price, [[good, n] ...]]}
var growth_spare := {}          # and {good: n}
var grow_paid: Array = []       # [bid, hid, price] of every home that was made bigger
var grow_no := {}               # bid -> why its lot can't grow
var grow_asked := 0

func cit_pass(_on: bool) -> void:
	pass

func cit_at_cap() -> bool:
	return at_cap

func cit_full_home(bid: int, h: int, n: int) -> int:
	if not _b.has(bid):
		return -1
	var b: Dictionary = _b[bid]
	if not bool(b["done"]) or int(b["own"]) != h or int(b.get("up", 0)) > 0 or n < int(b["beds"]):
		return -1
	return Levels.lv(b)

func cit_savings() -> Array:
	return savings.duplicate()

func cit_growth_offer() -> Array:
	return [growth_steps.duplicate(true), growth_spare.duplicate()]

func cit_grow_home(bid: int, hid: int, price: int, t: int) -> String:
	grow_asked += 1
	var why: String = String(grow_no.get(bid, ""))
	if why == "":
		why = cit_upgrade(bid, hid, t)
	if why == "":
		savings[0] = int(savings[0]) - price
		grow_paid.append([bid, hid, price])
	return why

## host_colony.gd cit_building_pos: kind, x, y, done (here the whole record: the callers read only those).
func cit_building_pos(bid: int) -> Dictionary:
	return cit_building(bid)

## host_colony.gd cit_store_room: the stub has no levels, a test sets the record's own "store".
func cit_store_room(bid: int) -> int:
	return int(_b[bid].store) if _b.has(bid) else 0

func cit_terrain(x: int, y: int) -> int:
	var g := _gi(x, y)
	return Defs.Terrain.WATER if g < 0 else int(terr[g])

## host_colony.gd cit_dig_area (lane v021-qol2): the stub has no work areas.
func cit_dig_area(_x: int, _y: int, _x2: int, _y2: int) -> int:
	return 0

func cit_road(x: int, y: int) -> int:
	var g := _gi(x, y)
	return 0 if g < 0 else int(road[g])

## The best of cit_road over a land value cell's middle row and column (host_colony.gd cit_road_cross).
func cit_road_cross(x0: int, y0: int, half: int) -> int:
	var best := 0
	for i in DefsCit.VALUE_CELL:
		best = maxi(best, maxi(cit_road(x0 + i, y0 + half - 1), cit_road(x0 + half - 1, y0 + i)))
		if best >= 2:
			break
	return best

func cit_blocked(x: int, y: int) -> int:
	var g := _gi(x, y)
	return 0 if g < 0 else block[g]

## cit_terrain * 4096 + 2 * cit_road + (1 if cit_blocked != 0 else 0) (host_colony.gd cit_tile3).
func cit_tile3(x: int, y: int) -> int:
	return cit_terrain(x, y) * 4096 + 2 * cit_road(x, y) + (1 if cit_blocked(x, y) != 0 else 0)

func cit_placement_error(kind: String, x: int, y: int) -> String:
	full_checks += 1
	var e := _placement_error(kind, x, y)
	_ok_at = [kind, x, y, tick, map_ver] if e == "" else []
	return e

## Lane cit-perf: the stub keeps no placement memos, so the planner's warm parts have nothing to do here (its
## CONFIRM schedule is the phase 0 one: the full check as soon as the gap and the econ slot allow).
func cit_warm(_kind: String, _x: int, _y: int, _part: int) -> bool:
	return false

func cit_depots() -> PackedInt32Array:
	return _depots

## Children are refused. BUILDING (target bid) / COMMONS (target Res) / SITE (target site bid) / CREW (target 0).
## The stub does not enforce a building's worker cap (the facade's job).
## Lane gov-laws: the colony host copies the work-day / night-work laws to its hot paths; the stub has none.
func cit_laws_changed() -> void:
	pass

## Lane v021-hooks (J3a hook 7): choices._next_work asks the host whether the public food is short (idle_mode bit 2);
## the stub's public store never runs short.
func pub_food_short() -> bool:
	return false

func cit_set_job(aid: int, job: int, target: int) -> void:
	if not _aidx.has(aid):
		return
	var i: int = _aidx[aid]
	if _ls[i] == 1:
		return
	if job == DefsCit.Job.NONE or job == DefsCit.Job.CREW:
		target = 0
	if _job[i] == job and _jt[i] == target:
		return
	_count_worker(i, -1)
	_job[i] = job
	_jt[i] = target
	_acc[i] = 0
	var a: Dictionary = agents[i]
	a["job"] = job
	a["jt"] = target
	_rate[i] = 0
	_ready[i] = FAR
	if (job == DefsCit.Job.BUILDING or job == DefsCit.Job.HIRED) and _b.has(target):   # v0.2.1: a hire works there too
		_set_rate(i, _b[target])
	elif job == DefsCit.Job.COMMONS and target >= 0 and target < Defs.RES_COUNT:
		_rate[i] = _commons_rate[target]
		_ready[i] = 0
	elif job == DefsCit.Job.BOUNTY and cit != null and cit.gov.bounty_res(target) >= 0:   # lane gov-laws
		_rate[i] = _commons_rate[cit.gov.bounty_res(target)]
		_ready[i] = 0
	_count_worker(i, 1)
	_warm[i] = 1 if _warm_at(_job_tile(i)) else 0
	_reposition(i)

func cit_set_gov(aid: int, on: bool) -> void:
	if _aidx.has(aid):
		agents[int(_aidx[aid])]["gov"] = 1 if on else 0

func cit_set_home(aid: int, bid: int) -> void:
	if _aidx.has(aid):
		var i: int = _aidx[aid]
		agents[i]["sh"] = bid
		_reposition(i)

## The facade owns household membership; the host never sets hh itself.
func cit_set_hh(aid: int, hid: int) -> void:
	if _aidx.has(aid):
		agents[int(_aidx[aid])]["hh"] = hid

func cit_place(kind: String, x: int, y: int, owner: int) -> int:
	# Lane cit-perf (as host_colony): the site whose full check just passed, same tick, nothing written since: placed
	# without checking it again (same answer).
	var same: bool = _ok_at.size() == 5 and _ok_at[0] == kind and int(_ok_at[1]) == x and int(_ok_at[2]) == y \
		and int(_ok_at[3]) == tick and int(_ok_at[4]) == map_ver
	_ok_at = []
	if not same and cit_placement_error(kind, x, y) != "":
		return 0
	_ok_at = []
	var b := _new_building(kind, x, y, owner)
	if owner == 0:
		_refresh_pub_site()
	return int(b["id"])

func cit_set_owner(bid: int, owner: int) -> void:
	if _b.has(bid):
		var b: Dictionary = _b[bid]
		b["own"] = owner
		_refresh_pub_site()

## host_colony.gd cit_heir: the stub's people carry nothing.
func cit_heir(_hid: int, _heir: int) -> void:
	pass

## Lane cit-crew2: the stub has no + / - staffing of public buildings (the colony's set_workers); refused with why.
func cit_set_staff(_bid: int, _n: int) -> String:
	return "The stub host does not staff public buildings"

## Lane crew-work: the stub has no public jobs to post crew to (the colony's cit_post); refused with why.
func cit_set_post(_aid: int, _bid: int, _any_fit := false, _dry := false) -> String:
	return "The stub host has no public jobs to post crew to"

func cit_news(text: String) -> void:
	news.append(text)
	if news.size() > 64:
		news.remove_at(0)

# === Internals ==============================================================================================

func _gi(x: int, y: int) -> int:
	var gx := Defs.wrap_x(x) - x0
	var gy := y - y0
	if gx < 0 or gy < 0 or gx >= side or gy >= side:
		return -1
	return gy * side + gx

func _gen_map() -> void:
	var nt := side * side
	terr.resize(nt)
	road.resize(nt)
	block.resize(nt)
	road.fill(0)
	block.fill(0)
	for gy in side:
		for gx in side:
			var cell := DefsCit.hash3(seed ^ SALT_CELL, (x0 + gx) >> 3, (y0 + gy) >> 3) % 100
			var roll := DefsCit.hash3(seed ^ SALT_TILE, x0 + gx, y0 + gy) % 100
			var t: int = Defs.Terrain.GRASS
			if cell < 14:
				t = Defs.Terrain.FOREST if roll < 75 else Defs.Terrain.GRASS
			elif cell < 24:
				t = Defs.Terrain.DIRT if roll < 80 else Defs.Terrain.GRASS
			elif cell < 31:
				t = Defs.Terrain.BUSH if roll < 45 else Defs.Terrain.GRASS
			elif cell < 34:
				t = Defs.Terrain.ROCK if roll < 70 else (Defs.Terrain.BOULDER if roll < 80 else Defs.Terrain.GRASS)
			terr[gy * side + gx] = t
	# a short stream: 24 tiles wandering south from a hashed start
	var sx := DefsCit.hash3(seed ^ SALT_STREAM, 0, 0) % side
	var sy := DefsCit.hash3(seed ^ SALT_STREAM, 1, 0) % maxi(1, side - 24)
	for k in 24:
		if sx >= 0 and sx < side and sy + k < side:
			terr[(sy + k) * side + sx] = Defs.Terrain.WATER
		sx += DefsCit.hash3(seed ^ SALT_STREAM, 2, k) % 3 - 1
	# the landing spot stays clear grass
	for dy in range(-4, 5):
		for dx in range(-4, 5):
			terr[_gi(CENTER.x + dx, CENTER.y + dy)] = Defs.Terrain.GRASS
	# every seed: forest within 15, bushes within 15, rock within 25 (force a patch if the hashes gave none)
	if _count_near(Defs.Terrain.FOREST, -1, 15) < 16:
		_paint(CENTER.x + 7, CENTER.y - 12, 6, Defs.Terrain.FOREST, 85)
	if _count_near(Defs.Terrain.BUSH, -1, 15) < 10:
		_paint(CENTER.x - 13, CENTER.y + 6, 5, Defs.Terrain.BUSH, 70)
	if _count_near(Defs.Terrain.ROCK, Defs.Terrain.BOULDER, 25) < 10:
		_paint(CENTER.x + 15, CENTER.y + 16, 5, Defs.Terrain.ROCK, 80)

func _count_near(t1: int, t2: int, r: int) -> int:
	var n := 0
	for dy in range(-r, r + 1):
		for dx in range(-r, r + 1):
			var g := _gi(CENTER.x + dx, CENTER.y + dy)
			if g >= 0 and (int(terr[g]) == t1 or int(terr[g]) == t2):
				n += 1
	return n

func _paint(px: int, py: int, size: int, t: int, pct: int) -> void:
	for dy in size:
		for dx in size:
			var g := _gi(px + dx, py + dy)
			if g >= 0 and DefsCit.hash3(seed ^ SALT_TILE, px + dx, py + dy + 7) % 100 < pct:
				terr[g] = t

func _new_agent(ls: int, parent_aid: int) -> int:
	var aid := _next_aid
	_next_aid += 1
	var born := tick
	if parent_aid == 0:
		if ls == 0:
			born = int(Families.arrival_fields(tick, aid)["born"])
		else:
			born = DefsCit.arrival_born(tick, ls, aid, seed)
	var p := Vector2i(CENTER.x - 3 + aid % 7, CENTER.y + 1 + (aid / 7) % 2)
	if parent_aid > 0 and _aidx.has(parent_aid):
		var pa: Dictionary = agents[int(_aidx[parent_aid])]
		p = Vector2i(int(pa["x"]), int(pa["y"]))
	var a := {"id": aid, "hh": 0, "gov": 0, "ls": ls, "born": born, "b": 0, "sh": 0, "job": 0, "jt": 0,
		"x": Defs.wrap_x(p.x), "y": p.y, "hunger": 0}
	_aidx[aid] = agents.size()
	agents.append(a)
	_aids.append(aid)
	_ls.append(ls)
	_job.append(0)
	_jt.append(0)
	_hunger.append(0)
	var ph := DefsCit.hash3(seed ^ SALT_EAT, aid, 0) % Defs.EAT_INTERVAL
	_eph.append(ph)
	_eatn.append(0)
	_wph.append(Defs.START_DAY_TIME + ph % 600)
	_acc.append(0)
	_rate.append(0)
	_ready.append(FAR)
	_warm.append(0)
	return aid

func _new_building(kind: String, x: int, y: int, owner: int) -> Dictionary:
	var d: Dictionary = Defs.bdef(kind)
	var sz: Vector2i = d["size"]
	var cost: Array = d["cost"]
	var need := 0
	for r in mini(cost.size(), Defs.RES_COUNT):
		need += int(cost[r])
	var deliv: Array = []
	deliv.resize(Defs.RES_COUNT)
	deliv.fill(0)
	var need_res: Array = []
	need_res.resize(Defs.RES_COUNT)
	need_res.fill(0)
	for r in mini(cost.size(), Defs.RES_COUNT):
		need_res[r] = int(cost[r])
	var bid := _next_bid
	_next_bid += 1
	var ud: Array = DefsCit.UNITS_DAY.get(kind, [-1, 0, -1, 0])
	var b := {"id": bid, "kind": kind, "x": Defs.wrap_x(x), "y": y, "own": owner, "done": false, "need": need,
		"need_res": need_res,
		"left": int(d.get("build", 0)), "beds": int(d.get("beds", 0)), "workers": 0, "cap": int(d.get("cap", 0)),
		"delivered": deliv, "progress": 0, "work": int(d.get("build", 0)) * 100, "store": int(d.get("store", 0)),
		"done_tick": -1, "try": 0, "out_r": int(ud[0]), "rate": int(ud[1]), "in_r": int(ud[2]), "in_u": int(ud[3]),
		"icar": 0, "day_cap": -1, "out_day": 0, "out_n": 0}
	_b[bid] = b
	_bids.append(bid)
	for dy in sz.y:
		for dx in sz.x:
			var g := _gi(x + dx, y + dy)
			if g >= 0:
				block[g] = bid
	map_ver += 1
	return b

## Marks a building finished: depots, campfires, farm growth, forager cap; frees its builders; tells the facade.
func _complete(b: Dictionary, notify: bool) -> void:
	var bid: int = b["id"]
	var kind: String = b["kind"]
	b["done"] = true
	b["need"] = 0
	b["left"] = 0
	b["progress"] = int(b["work"])
	b["done_tick"] = tick
	var d: Dictionary = Defs.bdef(kind)
	var cost: Array = d["cost"]
	var deliv: Array = b["delivered"]
	var need_res: Array = b["need_res"]
	for r in mini(cost.size(), Defs.RES_COUNT):
		deliv[r] = int(cost[r])
		need_res[r] = 0
	if DefsCit.DEPOT_KINDS.has(kind):
		_depots.append(bid)
		_capacity += int(b["store"])
	# Plan 1.2: a finished home adds pantry room (shelter +10, house +20; DefsCit.PANTRY), so families' goods have
	# somewhere to go. Added in cit0: the stub modelled depots only, while phase 1's colony is meant to do this.
	_capacity += int(DefsCit.PANTRY.get(kind, 0))
	if kind == "campfire":
		_fires.append(bid)
	if kind == "forager":
		b["day_cap"] = _gather_count(kind, int(b["x"]), int(b["y"])) * BUSH_FOOD_DAY
	for i in _aids.size():
		if _job[i] == DefsCit.Job.SITE and _jt[i] == bid:
			_count_worker(i, -1)
			_job[i] = DefsCit.Job.NONE
			_jt[i] = 0
			agents[i]["job"] = DefsCit.Job.NONE
			agents[i]["jt"] = 0
		elif (_job[i] == DefsCit.Job.BUILDING or _job[i] == DefsCit.Job.HIRED) and _jt[i] == bid:
			_set_rate(i, b)
	b["workers"] = _workers_on(bid)
	if kind == "campfire":
		for i in _aids.size():
			_warm[i] = 1 if _warm_at(_job_tile(i)) else 0
	_refresh_pub_site()
	if notify and cit != null:
		cit.on_building_done(bid)

func _set_rate(i: int, b: Dictionary) -> void:
	_rate[i] = int(b["rate"])
	if not bool(b["done"]):
		_ready[i] = FAR
	elif String(b["kind"]) == "farm":
		_ready[i] = int(b["done_tick"]) + Defs.CROP_GROW_TICKS
	else:
		_ready[i] = 0

func _workers_on(bid: int) -> int:
	var n := 0
	for i in _aids.size():
		if _jt[i] == bid and (_job[i] == DefsCit.Job.BUILDING or _job[i] == DefsCit.Job.SITE or _job[i] == DefsCit.Job.HIRED):
			n += 1
	return n

func _count_worker(i: int, delta: int) -> void:
	var j := _job[i]
	if j != DefsCit.Job.BUILDING and j != DefsCit.Job.SITE and j != DefsCit.Job.HIRED:   # v0.2.1: hires count
		return
	var bid := _jt[i]
	if _b.has(bid):
		var b: Dictionary = _b[bid]
		b["workers"] = maxi(0, int(b["workers"]) + delta)

func _refresh_pub_site() -> void:
	_pub_site = 0
	for bid in _bids:
		var b: Dictionary = _b[bid]
		if int(b["own"]) == 0 and not bool(b["done"]):
			_pub_site = bid
			return

## One produced unit at building bid; false = blocked (no input, forager cap): the worker waits.
func _produce_at(bid: int) -> bool:
	if not _b.has(bid):
		return false
	var b: Dictionary = _b[bid]
	var cap: int = b["day_cap"]
	if cap >= 0:
		if int(b["out_day"]) != _day:
			b["out_day"] = _day
			b["out_n"] = 0
		if int(b["out_n"]) >= cap:
			return false
	var own: int = b["own"]
	var in_r: int = b["in_r"]
	if in_r >= 0:
		var in_u: int = b["in_u"]
		var out_u: int = b["rate"]
		var icar: int = b["icar"]
		if icar < in_u:
			var k := (in_u - icar + out_u - 1) / out_u
			var got: int = cit.take(own, in_r, k)
			if got > 0:
				stock[in_r] = int(stock[in_r]) - got
				icar += got * out_u
			if icar < in_u:
				b["icar"] = icar
				return false
		b["icar"] = icar - in_u
	_add_stock(own, int(b["out_r"]), 1)
	b["out_n"] = int(b["out_n"]) + 1
	return true

func _add_stock(owner: int, r: int, n: int) -> void:
	stock[r] = int(stock[r]) + n
	cit.deposit(owner, r, n)

## One builder tick on site s: deliver its cost from the owner's claims first, then add work.
func _build(s: Dictionary, pct: int) -> void:
	if int(s["need"]) > 0:
		if tick >= int(s["try"]):
			s["try"] = tick + DELIVER_EVERY
			_deliver(s)
		if int(s["need"]) > 0:
			return
	var prog: int = int(s["progress"]) + pct
	var work: int = s["work"]
	s["progress"] = prog
	s["left"] = maxi(0, (work - prog + 99) / 100)
	if prog >= work:
		_complete(s, true)

func _deliver(s: Dictionary) -> void:
	var cost: Array = Defs.bdef(String(s["kind"]))["cost"]
	var deliv: Array = s["delivered"]
	var need_res: Array = s["need_res"]
	var own: int = s["own"]
	var need: int = s["need"]
	for r in mini(cost.size(), Defs.RES_COUNT):
		var rem: int = int(cost[r]) - int(deliv[r])
		if rem <= 0:
			continue
		var got: int = cit.take(own, r, rem)
		if got > 0:
			stock[r] = int(stock[r]) - got
			deliv[r] = int(deliv[r]) + got
			need_res[r] = rem - got
			need -= got
	s["need"] = need

func _eat(i: int) -> void:
	var n := _eatn[i]
	_eatn[i] = n + 1
	if _ls[i] == 1 and n % 2 == 1:
		return
	var a: Dictionary = agents[i]
	var hh: int = a["hh"]
	var own := false
	if hh > 0:
		for fr in Defs.FOOD_EAT_ORDER:
			var held: int = cit.held(hh, int(fr))
			if held > 0:
				own = true
				break
	var r: int = cit.take_meal(_aids[i])
	var h := _hunger[i]
	if r >= 0:
		stock[r] = int(stock[r]) - 1
		meals += 1
		if not own:
			rations += 1
		h = 0
	else:
		missed += 1
		h += 1
	_hunger[i] = h
	a["hunger"] = h

## Where the job is done (building top-left; commons near home; crew at the public site).
func _job_tile(i: int) -> Vector2i:
	var j := _job[i]
	if j == DefsCit.Job.BUILDING or j == DefsCit.Job.SITE or j == DefsCit.Job.HIRED:
		if _b.has(_jt[i]):
			var b: Dictionary = _b[_jt[i]]
			return Vector2i(int(b["x"]), int(b["y"]))
	elif j == DefsCit.Job.CREW and _pub_site > 0:
		var s: Dictionary = _b[_pub_site]
		return Vector2i(int(s["x"]), int(s["y"]))
	var h := _home_tile(i)
	return Vector2i(Defs.wrap_x(h.x + 2), h.y + 1) if j != DefsCit.Job.NONE else h

## Home (a.sh), else by the nearest finished campfire, else rough by the crate.
func _home_tile(i: int) -> Vector2i:
	var a: Dictionary = agents[i]
	var sh: int = a["sh"]
	if sh > 0 and _b.has(sh):
		var b: Dictionary = _b[sh]
		return Vector2i(int(b["x"]), int(b["y"]))
	var ax: int = a["x"]
	var ay: int = a["y"]
	var best := -1
	var bd := 0
	for fid in _fires:
		var f: Dictionary = _b[fid]
		var dd := maxi(absi(int(f["x"]) - ax), absi(int(f["y"]) - ay))
		if best < 0 or dd < bd:
			best = fid
			bd = dd
	if best > 0:
		var f2: Dictionary = _b[best]
		return Vector2i(Defs.wrap_x(int(f2["x"]) + 1), int(f2["y"]))
	return Vector2i(CENTER.x, CENTER.y + 1)

func _warm_at(p: Vector2i) -> bool:
	for fid in _fires:
		var f: Dictionary = _b[fid]
		if maxi(absi(int(f["x"]) - p.x), absi(int(f["y"]) - p.y)) <= Defs.WARM_RADIUS:
			return true
	return false

## x, y = job tile by day (and at night for fire-lit night work), home / sleep spot by night.
func _reposition(i: int) -> void:
	var night := _day_time >= Defs.NIGHT_START
	var p: Vector2i
	if _job[i] != DefsCit.Job.NONE and (not night or (_fires_law and _warm[i] == 1)):
		p = _job_tile(i)
	else:
		p = _home_tile(i)
	var a: Dictionary = agents[i]
	a["x"] = Defs.wrap_x(p.x)
	a["y"] = p.y

## The daily walk home -> job, fed to the trails (straight line, at most WALK_MAX tiles).
func _walk_line(i: int) -> void:
	if cit == null:
		return
	var a0 := _home_tile(i)
	var a1 := _job_tile(i)
	var dx := absi(a1.x - a0.x)
	var dy := -absi(a1.y - a0.y)
	var sx := 1 if a0.x < a1.x else -1
	var sy := 1 if a0.y < a1.y else -1
	var err := dx + dy
	var x := a0.x
	var y := a0.y
	for k in WALK_MAX:
		cit.walked(Defs.wrap_x(x), y)
		if x == a1.x and y == a1.y:
			break
		var e2 := 2 * err
		if e2 >= dy:
			err += dy
			x += sx
		if e2 <= dx:
			err += dx
			y += sy

func _placement_error(kind: String, x: int, y: int) -> String:
	if not Defs.has_kind(kind):
		return "unknown building"
	var d: Dictionary = Defs.bdef(kind)
	if not bool(d.get("buildable", true)):
		return "unknown building"
	var sz: Vector2i = d["size"]
	var rad := Defs.COLONY_RADIUS
	for dy in sz.y:
		for dx in sz.x:
			var tx := x + dx
			var ty := y + dy
			if maxi(absi(Defs.wrap_x(tx) - CENTER.x), absi(ty - CENTER.y)) > rad:
				return "too far from the colony"
			var g := _gi(tx, ty)
			if g < 0:
				return "too far from the colony"
			if not bool(Defs.PASSABLE[int(terr[g])]):
				return "blocked by terrain"
			if block[g] != 0:
				return "overlaps a building"
			if road[g] != 0:
				return "on a path"
	if d.has("gather"):
		var n := _gather_count(kind, x, y)
		if n < Defs.GATHER_MIN_TILES:
			var what: String = GATHER_WORDS.get(kind, "resources")
			if n == 0:
				return "no %s in range" % what
			return "only %d %s in range (needs %d)" % [n, what, Defs.GATHER_MIN_TILES]
	if kind == "farm":
		var r := int(d.get("radius", 3))
		var cx := x + sz.x / 2
		var cy := y + sz.y / 2
		var soil := 0
		for dy2 in range(-r, r + 1):
			for dx2 in range(-r, r + 1):
				var g2 := _gi(cx + dx2, cy + dy2)
				if g2 < 0 or block[g2] != 0 or road[g2] != 0:
					continue
				var t2 := int(terr[g2])
				if t2 == Defs.Terrain.GRASS or t2 == Defs.Terrain.DIRT or t2 == Defs.Terrain.FARMLAND:
					soil += 1
		if soil < 4:
			return "no soil for fields here"
	return ""

## Gatherable tiles in the kind's square radius round its footprint centre (as Colony.gather_count).
func _gather_count(kind: String, x: int, y: int) -> int:
	var d: Dictionary = Defs.bdef(kind)
	if not d.has("gather"):
		return 0
	var tab: PackedByteArray = _gtab.get(kind, PackedByteArray())
	if tab.is_empty():                  # lane cit-perf: terrain id -> 1 if gathered (was Array.has per tile)
		tab.resize(256)
		for t in d["gather"]:
			tab[int(t)] = 1
		_gtab[kind] = tab
	var sz: Vector2i = d["size"]
	var cx := x + sz.x / 2
	var cy := y + sz.y / 2
	var r := int(d.get("radius", 0))
	var n := 0
	for dy in range(-r, r + 1):
		for dx in range(-r, r + 1):
			var g := _gi(cx + dx, cy + dy)
			if g >= 0:
				n += tab[terr[g]]
	return n

## Nearest tile (rings) whose terrain is one of `types`; `from` when none.
func _nearest_terrain(types: Array, from: Vector2i) -> Vector2i:
	for d in half * 2 + 1:
		var cnt := 8 * d
		if d == 0:
			cnt = 1
		for k in cnt:
			var p := from + _ring_point(d, k)
			var g := _gi(p.x, p.y)
			if g >= 0 and types.has(int(terr[g])):
				return p
	return from

## k-th tile of the square ring at Chebyshev distance d (k in 0..8d-1; d == 0 -> the centre).
func _ring_point(d: int, k: int) -> Vector2i:
	if d == 0:
		return Vector2i.ZERO
	var side_len := 2 * d
	var s := k / side_len
	var o := k % side_len
	if s == 0:
		return Vector2i(-d + o, -d)
	if s == 1:
		return Vector2i(d, -d + o)
	if s == 2:
		return Vector2i(d - o, d)
	return Vector2i(-d, d - o)

## Footprint plus a 1-tile margin free of buildings and inside the grid (fixtures only).
func _gap_free(x: int, y: int, sz: Vector2i) -> bool:
	for dy in range(-1, sz.y + 1):
		for dx in range(-1, sz.x + 1):
			var g := _gi(x + dx, y + dy)
			if g < 0 or block[g] != 0:
				return false
	return true

func _tile_char(x: int, y: int) -> String:
	var g := _gi(x, y)
	if g < 0:
		return "~"
	var bid := block[g]
	if bid > 0 and _b.has(bid):
		var b: Dictionary = _b[bid]
		var kind: String = b["kind"]
		var c := "S"
		if kind == "crate":
			c = "C"
		elif kind == "campfire":
			c = "*"
		elif DefsCit.DEPOT_KINDS.has(kind):
			c = "D"
		elif DefsCit.HOME_KINDS.has(kind):
			c = "H"
		elif kind == "farm":
			c = "F"
		elif kind == "forager":
			c = "G"
		elif kind == "woodcutter":
			c = "W"
		elif kind == "quarry":
			c = "Q"
		elif int(b["own"]) == 0:
			c = "P"
		return c if bool(b["done"]) else c.to_lower()
	var rd := int(road[g])
	if rd == 1:
		return "="
	if rd == 2:
		return "#"
	var t := int(terr[g])
	if t == Defs.Terrain.FOREST:
		return "T"
	if t == Defs.Terrain.ROCK or t == Defs.Terrain.BOULDER:
		return "^"
	if t == Defs.Terrain.BUSH or t == Defs.Terrain.BUSH_PICKED:
		return "o"
	if t == Defs.Terrain.WATER:
		return "~"
	if t == Defs.Terrain.DIRT or t == Defs.Terrain.FARMLAND or t == Defs.Terrain.CROP or t == Defs.Terrain.RIPE:
		return ","
	return "."
