extends "res://sim/econ/econ_module.gd"
## L3 (firms) owns this file.
## Construction projects (model 7.3): private builds, expansions, contract builds. Work unit: one "constr" good unit =
## one builder-hour. A project needs work_h builder-hours plus materials [[good, units]]; its payer (the owner, or the
## contractor of an assigned contract build) buys both through market.bid(..., CAT_CONSTRUCTION) (tag CAPEX). Every
## hour (slot 4): fills of last hour's bids are taken and shared in pid order, crews work, progress is capped by the
## share of materials on site, finished projects call back their owner (firms.on_project_done) and the host
## (econ_place), then new bids go out first-in first-out against the colony's builder capacity.
##
## BOOTSTRAP (no builder firm yet). The charter town has no private firms at all, so nobody sells "constr". While the
## colony has no ACTIVE builder firm, a founding project (owner = a BUILDING firm) is built by the firm's own in-house
## crew: post() calls firms.set_crew(fid, n) with n = ceil(work_h / (CREW_DAYS x CREW_H_PER_DAY)) capped at CREW_MAX;
## the crew are ordinary hires (labour board, builder class mix) that the firm pays in its daily slice (the wages are
## capex). Each crew worker adds CREW_H_PER_DAY builder-hours a day. The first builder firm builds itself the same way.
## A project that started with a crew keeps it to the end; once a builder firm is ACTIVE, new projects buy constr.
## Expansions and government projects never use crews: their bids stay in the market (a shortage of "constr"), which
## is exactly the signal entry reads to found the first builder.
## Materials the colony cannot supply at all (MAKE_DO_H hours into the project, nothing on offer and no firm producing the
## good) are replaced by their value in extra builder-hours ("make do"), so a town with no sawmill can still build.
## (Not "no sales": the market's integer sales EMA never decays below 1 unit/day once a good has sold, so a town whose
## charter stock of planks ran out would wait for planks forever and every founding project would stall.)
## A firm-owned project with no progress for STALL_D days is cancelled (CREDIT_TIGHT when the payer cannot pay a single
## builder-hour, else SHORTAGE); the owner unwinds it (firms.on_project_failed).

const Market = preload("res://sim/econ/market.gd")
const Levels = preload("res://sim/levels.gd")

# --- tunables (move to defs_econ)
const BUILD_H_MULT := 6              # builder-hours per DE.SECTORS build_h hour
const MAT_VALUE_BP := 6000           # materials value = 60 % of the labour value at base prices
const CREW_DAYS := 6                 # an in-house crew aims to finish in about this many days
const CREW_H_PER_DAY := 6            # builder-hours one crew worker adds per day
const CREW_MAX := 60
const BID_SPREAD_H := 36             # a project bids at most work_h / 36 + 1 builder-hours per hour
const SHORT_BID_DIV := 4             # beyond the colony's capacity a project still bids a quarter of its hourly need
const MAT_EVERY_H := 12              # materials are (re)bid every 12 h, in hour (h0 + pid) % 12
const MAKE_DO_H := 24
const LINE_FEED_BP := 1000           # line_up: an input counts as short from this unfilled share of its demand on
const STALL_D := 8                  # no progress for 8 days while the payer cannot pay: given up (CREDIT_TIGHT)
const QUEUE_D := 60                  # no progress for 60 days while it can (waiting for builders / materials): SHORTAGE
const KEEP_DONE_H := 72              # finished / cancelled projects stay visible for status() this long
const MAT_HEADSTART_BP := 1000       # site work up to 10 % can start before any material arrives
const CREW_WAIT_H := 24              # hours without work for want of goods, then the in-house crew goes home until they come
const WAIT_FIRST_D := 20             # line_up: from this age on the oldest site that still misses goods stands first, one at a time
## Material mix by zone (value shares, bp).
const MAT_SPLIT := [[], [["planks", 6000], ["cut_stone", 4000]], [["planks", 6000], ["cut_stone", 4000]],
	[["planks", 4000], ["cut_stone", 3000], ["iron", 3000]], [["planks", 7000], ["cut_stone", 3000]]]

## Dictionaries in pid order: {pid, owner, kind, cell, work_h, done_mh (milli builder-hours), done_h (= done_mh / 1000,
## read by contracts and officials), mats [[g, need, got, bid]], materials_bp (share of the materials on site, by base
## value, bp), approved, state ("queued" | "active" | "done" | "cancelled"), contractor (-1), spent (mills), h0, crew,
## bid_c, last_h (last progress hour), end_h, made (builder-hours that replaced missing materials)}; only when set: lv (level
## above 1), x (1 = an expansion), fin (1 = the bank paid for its last hours once: finish_cost).
var projects: Array = []
var next_pid := 0
var crew_h_last := 0                 # builder-hours the crews added last hour

var _bp := PackedInt64Array()        # base prices (static, cached)
var _cg := -1                        # "constr" good
var _si_builder := -1
var _mcache := {}                    # (si + 1) * 4096 + from * 64 + to -> materials list (lookup only, static)
var _si_of := {}                     # building kind -> DE.SECTORS index (-1: not a sector), static

## Hot-path indexes (CPU): derived from `projects`, never saved, rebuilt after a structural change (post, finish,
## cancel, assign, prune, load). work_hour touches only projects that can change this hour; the results are the same
## as visiting every project every hour (each skipped visit was a no-op).
const NEVER := 1 << 62
var _by_pid := {}                    # pid -> project (live, and finished / cancelled until pruned)
var _dirty := true                   # the lists below need a rebuild
var _work: Array = []                # live projects worked by a crew or a contractor, pid order
var _buy: Array = []                 # live projects that buy builder-hours (no crew, no contractor), pid order
var _matb: Array = []                # MAT_EVERY_H buckets: live projects by (h0 + pid) % MAT_EVERY_H, pid order
var _bidders := PackedInt64Array()   # materials bids out since the last work_hour: pid * PY_SPAN + the payer that bid
## Builder-hour bids out since the last work_hour, pid order: pid, payer, units. A project's bid_c field is set when
## it bids and zeroed after the next bid pass if it did not bid again (the same values the old per-hour reset gave
## at the end of every work_hour; nothing reads bid_c in between).
var _cb_pid := PackedInt64Array()
var _cb_py := PackedInt64Array()
var _cb_q := PackedInt64Array()
var _cz := PackedInt64Array()        # pids whose builder-hour fills were taken this hour (bid_c to zero unless re-bid)
var _died := {}                      # pid -> true: finished / cancelled since the last fills
var _touch := {}                     # pid -> project whose work / materials changed since its last finish check
## Rows of `_buy` (same order) with what its builder-hour bid reads, kept equal to the project's fields (_row_sync).
var _rb_pid := PackedInt64Array()
var _rb_py := PackedInt64Array()     # payer (= owner: no contractor)
var _rb_ok := PackedInt64Array()     # approved
var _rb_top := PackedInt64Array()    # milli builder-hours the materials on site allow (work_h x max(materials, head start))
var _rb_done := PackedInt64Array()   # done_mh
var _rb_max := PackedInt64Array()    # builder-hours it bids at most per hour (work_h / BID_SPREAD_H + 1)
var _rb_row := {}                    # pid -> row
const PY_SPAN := 1 << 24             # payer accounts stay below this
var _prune_at := NEVER               # first hour a finished / cancelled project is due to leave `projects`
var _stall_at := NEVER               # no firm-owned project can have stalled before this hour

func reset() -> void:
	projects = []
	next_pid = 0
	crew_h_last = 0
	_by_pid = {}
	_bidders = PackedInt64Array()
	_cb_pid = PackedInt64Array()
	_cb_py = PackedInt64Array()
	_cb_q = PackedInt64Array()
	_cz = PackedInt64Array()
	_died = {}
	_touch = {}
	_dirty = true
	if _bp.is_empty():
		_bp = Market.base_prices(DE.WAGE_LAB_START)
		_cg = DE.good("constr")
		_si_builder = DE.sector("builder")

## Queue a project for account owner_acct. materials = [[good, qty], ...]. Returns pid. Approved at once unless a
## planning minister holds office: then a private project waits for the permit (officials._planning_day decides,
## approve(pid, yes, cause)); the state's own builds never wait. The player may refuse any project (approve(pid, false)).
## v0.2.4 LV-C: lvl = the level it builds to (saved as "lv" when above 1); expand = an upgrade of the firm's standing
## building at cell (saved "x": 1): the host puts scaffolding up now (econ_upgrade_begin) and the level on at the end.
func post(owner_acct: int, kind: String, cell: int, work_hours: int, materials: Array, lvl: int = 1, expand: bool = false) -> int:
	var e = econ()
	var pid := next_pid
	next_pid += 1
	var mats: Array = []
	for mt in materials:
		var g := int(mt[0])
		var q := int(mt[1])
		if g >= 0 and g < DE.G and q > 0:
			mats.append([g, q, 0, 0])
	var p := {"pid": pid, "owner": owner_acct, "kind": kind, "cell": cell, "work_h": maxi(0, work_hours),
		"done_mh": 0, "done_h": 0, "mats": mats, "materials_bp": 0, "approved": _no_permit(e, owner_acct), "state": "queued",
		"contractor": -1, "spent": 0, "h0": e.h, "crew": 0, "bid_c": 0, "last_h": e.h, "end_h": -1, "made": 0}
	if lvl > 1:
		p["lv"] = lvl
	if expand:
		p["x"] = 1
	p.materials_bp = _mat_calc(p)
	projects.append(p)
	_by_pid[pid] = p
	_touch[pid] = p
	_dirty = true
	if expand and cell >= 0:
		var ho = e.host()
		if ho != null and ho.has_method("econ_upgrade_begin"):
			ho.econ_upgrade_begin(cell, owner_acct, lvl)
	# Bootstrap: a founding project with no builder firm in the colony gets an in-house crew; so does a new builder
	# firm (its yard is put up by its own hired crew, as builders do: else the builders' capacity could only grow
	# through the builders already there, booked by everyone else's projects).
	if owner_acct >= DE.ACC_FIRM:
		var fid := owner_acct - DE.ACC_FIRM
		var own_b: bool = int(e.firms.kind[fid]) == _si_builder
		if e.firms.status_of(fid) == DE.FS_BUILDING and (e.firms.active_in(_si_builder) == 0 or own_b):
			var n: int = clampi((maxi(1, work_hours) + CREW_DAYS * CREW_H_PER_DAY - 1) / (CREW_DAYS * CREW_H_PER_DAY), 1, CREW_MAX)
			if own_b:
				# A builder's yard is put up by its own future workforce (the jobs of the level it builds), not by a
				# crew sized to finish in CREW_DAYS: else every new builder hired dozens and starved the labour market.
				var bh: int = int(DE.SECTORS[_si_builder].build_h) * BUILD_H_MULT
				n = clampi(work_hours * int(e.firms.s_jobs[_si_builder]) / maxi(1, bh), 1, CREW_MAX)
			p["crew"] = n
			if bool(p.approved):
				e.firms.set_crew(fid, n)   # else hired when the permit comes (approve)
	return pid

## No permit needed: the state's own builds, or no planning minister in office (the town approves everything).
static func _no_permit(e, owner_acct: int) -> bool:
	return owner_acct == DE.ACC_GOV or not e.officials.filled(DE.ROLE_IDS.find("planning"))

## Builder-hours still to do on projects worked by in-house crews (entry reads it as latent demand for builders).
func crew_backlog_h() -> int:
	var t := 0
	var fm = econ().firms
	for p in projects:
		var own := int(p.owner)
		if own >= DE.ACC_FIRM and int(fm.kind[own - DE.ACC_FIRM]) == _si_builder:
			continue   # a builder's own yard is not work another builder could sell
		if _live(p) and int(p.crew) > 0:
			t += maxi(0, int(p.work_h) - int(p.done_mh) / 1000)
	return t

## Builder-hours still to do on approved live projects that buy them (no in-house crew): the builders' order book.
func queue_h() -> int:
	var t := 0
	for p in projects:
		if _live(p) and int(p.crew) == 0 and bool(p.approved):
			t += maxi(0, int(p.work_h) - int(p.done_mh) / 1000)
	return t

## Builder-hours available this hour across the colony: constr on offer + what the crews did last hour.
func capacity_h() -> int:
	return econ().market.supply(_cg) + crew_h_last

func status(pid: int) -> Dictionary:
	var p = _find(pid)
	if p == null:
		return {}
	var d: Dictionary = p.duplicate(true)
	d["progress_bp"] = F.ratio_bp(int(p.done_mh), maxi(1, int(p.work_h) * 1000))
	d["materials_bp"] = _mat_frac(p)
	return d

## Permit decision on project pid (the player's, or the planning minister's with cause OFFICIAL). A project that waited
## for its permit starts now: its stall clock restarts and a founding project's in-house crew is hired.
func approve(pid: int, yes: bool, cause: int = DE.Cause.PLAYER) -> void:
	var p = _find(pid)
	if p == null or (p.state != "queued" and p.state != "active"):
		return
	if yes:
		if not bool(p.approved):
			var e = econ()
			p.approved = true
			p.last_h = e.h
			var own := int(p.owner)
			if int(p.crew) > 0 and own >= DE.ACC_FIRM:
				e.firms.set_crew(own - DE.ACC_FIRM, int(p.crew))
		_dirty = true
	else:
		cancel(pid, cause)

func _find(pid: int):
	return _by_pid.get(pid)

func _payer(p: Dictionary) -> int:
	return DE.ACC_FIRM + int(p.contractor) if int(p.contractor) >= 0 else int(p.owner)

func _live(p: Dictionary) -> bool:
	return p.state == "queued" or p.state == "active"

## Share of the materials (by base value) on site, bp (cached in the project; no materials = BP).
func _mat_frac(p: Dictionary) -> int:
	return int(p.materials_bp)

func _mat_calc(p: Dictionary) -> int:
	var need := 0
	var got := 0
	for mt in p.mats:
		var v: int = _bp[int(mt[0])]
		need += int(mt[1]) * v
		got += mini(int(mt[2]), int(mt[1])) * v
	return DE.BP if need <= 0 else got * DE.BP / need

func _set_done(p: Dictionary, mh: int) -> void:
	p.done_mh = mh
	p.done_h = mh / 1000

## Rebuild the hot-path lists from `projects` (pid order).
func _reindex() -> void:
	_dirty = false
	_work = []
	_buy = []
	_rb_pid = PackedInt64Array()
	_rb_py = PackedInt64Array()
	_rb_ok = PackedInt64Array()
	_rb_top = PackedInt64Array()
	_rb_done = PackedInt64Array()
	_rb_max = PackedInt64Array()
	_rb_row = {}
	_matb = []
	for i in MAT_EVERY_H:
		_matb.append([])
	_prune_at = NEVER
	_stall_at = NEVER
	for p in projects:
		if not _live(p):
			_prune_at = mini(_prune_at, int(p.end_h) + KEEP_DONE_H)
			continue
		if int(p.crew) > 0 or int(p.contractor) >= 0:
			_work.append(p)
		else:
			_rb_row[int(p.pid)] = _buy.size()
			_buy.append(p)
			_rb_pid.append(int(p.pid))
			_rb_py.append(int(p.owner))
			_rb_ok.append(1 if bool(p.approved) else 0)
			_rb_top.append(0)
			_rb_done.append(0)
			_rb_max.append(0)
			_row_sync(p)
		# Staggered by pid: the projects entry posts together at a quarter end bid their materials in different hours
		# (one shared turn made a CPU spike every 12 h).
		(_matb[(int(p.h0) + int(p.pid)) % MAT_EVERY_H] as Array).append(p)
		if int(p.owner) >= DE.ACC_FIRM:
			_stall_at = mini(_stall_at, int(p.last_h) + STALL_D * DE.HOURS_PER_DAY)

## Keep a buying project's row equal to its fields (after done_mh / work_h / materials change).
func _row_sync(p: Dictionary) -> void:
	var i = _rb_row.get(int(p.pid))
	if i == null:
		return
	var wh: int = int(p.work_h)
	_rb_top[i] = wh * 1000 * maxi(int(p.materials_bp), MAT_HEADSTART_BP) / DE.BP
	_rb_done[i] = int(p.done_mh)
	_rb_max[i] = wh / BID_SPREAD_H + 1

## Slot 4 every hour.
func work_hour(h: int) -> void:
	crew_h_last = 0
	if projects.is_empty():
		return
	if _dirty:
		_reindex()
	var e = econ()
	var m = e.market
	var fm = e.firms
	var pc: int = maxi(1, m.prices[_cg])
	# (1) Fills of last hour's bids, per payer once per good, shared in pid order up to each project's bid. A firm payer
	# those bids overdrew enters distress first (I2).
	_overdrawn(e)
	if not _cb_pid.is_empty():
		_take_constr(e, h)
	if not _bidders.is_empty():
		_take_fills(e, h)
	_died = {}
	if h >= _prune_at:
		_prune(h)
	# (2)-(4) Crews and contractors work; progress is capped by materials; finished projects close. Visited: the
	# projects a crew or contractor works, and those whose work or materials changed (nothing else can finish).
	var mat_turn: bool = not (_matb[h % MAT_EVERY_H] as Array).is_empty()
	var todo: Array = _work
	if not _touch.is_empty():
		todo = _merge(_work, _touch)
		_touch = {}
	var lots = e.host()
	if lots != null and not lots.has_method("lot_waits"):
		lots = null
	for p in todo:
		if not _live(p):
			continue
		var before: int = int(p.done_mh)
		var own := int(p.owner)
		if int(p.crew) > 0 and own >= DE.ACC_FIRM and fm.status_of(own - DE.ACC_FIRM) == DE.FS_BUILDING:
			var cap_mh: int = int(p.work_h) * 1000 * maxi(_mat_frac(p), MAT_HEADSTART_BP) / DE.BP
			var w := 0
			for c in DE.WORK_CLS:
				w += e.labor.workers_at(own, c)
			var add: int = w * CREW_H_PER_DAY * 1000 / DE.HOURS_PER_DAY
			_set_done(p, mini(cap_mh, before + add))
			crew_h_last += (int(p.done_mh) - before) / 1000
		elif int(p.contractor) >= 0:
			var cap_mh: int = int(p.work_h) * 1000 * maxi(_mat_frac(p), MAT_HEADSTART_BP) / DE.BP
			if before < cap_mh:
				# Whole builder-hours only while missing materials cap the progress (an hour taken past the cap would
				# be paid for and lost); the last fraction of a fully supplied project rounds up so it can finish.
				var room: int = cap_mh - before
				var whole: bool = cap_mh < int(p.work_h) * 1000
				var want_h: int = mini(room / 1000 if whole else (room + 999) / 1000, int(p.work_h) / BID_SPREAD_H + 1)
				if want_h > 0:
					var got: int = fm.deliver(int(p.contractor), want_h)
					_set_done(p, mini(cap_mh, before + got * 1000))
		if int(p.done_mh) > before:
			p.last_h = h
			p.state = "active"
		if int(p.done_mh) >= int(p.work_h) * 1000 and _mat_frac(p) >= DE.BP:
			if lots != null and lots.lot_waits(int(p.cell)):
				p.last_h = h                 # rel-fix-net 4: all done, a hero stands on the lot: asked again next hour
				_touch[int(p.pid)] = p
				continue
			_finish(e, p, h)
	if _dirty:
		_reindex()
	# (5) New bids, first in first out: up to the colony's builder capacity, then a quarter of the need. Then the
	# materials of the projects whose MAT_EVERY_H turn it is (separate passes: different goods, same queue order).
	var cap: int = m.supply(_cg) + fm.sector_rate_h(_si_builder)
	var committed := {}
	var bids := PackedInt64Array()
	var nb_pid := PackedInt64Array()
	var nb_py := PackedInt64Array()
	var nb_q := PackedInt64Array()
	var lg = e.ledger
	for i in _buy.size():
		if _rb_ok[i] == 0:
			continue
		var need_h: int = (_rb_top[i] - _rb_done[i] + 999) / 1000
		if need_h <= 0:
			continue
		var py: int = _rb_py[i]
		var want: int = mini(need_h, _rb_max[i])
		if py != DE.ACC_GOV:
			var cash: int = lg.bal(py) - int(committed.get(py, 0))
			want = mini(want, maxi(0, cash) / pc)
		var q := 0
		if cap > 0:
			q = mini(want, cap)
			cap -= q
		elif want > 0:
			q = maxi(1, want / SHORT_BID_DIV)
		if q > 0:
			m.bid(py, _cg, q, DE.CAT_CONSTRUCTION)
			_buy[i].bid_c = q
			committed[py] = int(committed.get(py, 0)) + q * pc
			nb_pid.append(_rb_pid[i])
			nb_py.append(py)
			nb_q.append(q)
	if mat_turn:
		var mb: Array = _matb[h % MAT_EVERY_H]
		var made := {}
		for p in mb:
			if not _live(p) or not bool(p.approved):
				continue
			var py := _payer(p)
			if _materials(e, p, py, h, made):
				bids.append(int(p.pid) * PY_SPAN + py)
	_bidders = bids
	_cb_pid = nb_pid
	_cb_py = nb_py
	_cb_q = nb_q
	# Builder-hour bidders of last hour that did not bid again: bid_c = 0 (as after the old per-hour reset).
	for pid in _cz:
		var j := nb_pid.bsearch(pid)
		if j >= nb_pid.size() or nb_pid[j] != pid:
			var p = _by_pid.get(pid)
			if p != null:
				p.bid_c = 0
	_cz = PackedInt64Array()
	# (7) Stalled firm projects are dropped.
	if h >= _stall_at:
		_stall_scan(e, h, pc)

## I2 (cash < 0 only in DISTRESS): the firm payers of last hour's bids (cleared in slot 2) that the fills overdrew enter
## distress at once. The market caps each queued bid at the buyer's whole cash, bid by bid, so a payer with two bids
## for one good in one clear (its project's materials and its own daily inputs, or two contract builds) can be sold
## more than it holds. Lane bid-order: it looks at what from_dict would rebuild and nothing else, in that order: live sites
## with builder hours out, then live sites with goods out, both by number. line_up adds a site at the end of _bidders and
## may leave another with nothing; a computer that loaded this hour knows neither, and the news and the hash must be one.
func _overdrawn(e) -> void:
	for i in _cb_pid.size():
		var p = _by_pid.get(_cb_pid[i])
		if p != null and _live(p):
			_distress_if_short(e, _cb_py[i])
	var ids := _bidders.duplicate()
	ids.sort()
	for key in ids:
		var p = _by_pid.get(key / PY_SPAN)
		if p != null and _live(p) and _goods_out(p):
			_distress_if_short(e, key % PY_SPAN)

## True while goods the site bid for, or won in the line, are not taken in yet.
func _goods_out(p: Dictionary) -> bool:
	for mt in p.mats:
		if int(mt[3]) > 0:
			return true
	return false

func _distress_if_short(e, py: int) -> void:
	if py < DE.ACC_FIRM or e.ledger.bal(py) >= 0:
		return
	var fid := py - DE.ACC_FIRM
	var st: int = e.firms.status_of(fid)
	if st == DE.FS_ACTIVE or st == DE.FS_MOTHBALL:
		e.firms.mark_distress(fid, e.firms.diagnose(fid))

## Two pid-ordered views merged: the worked list plus the touched set (pid -> project), no duplicates.
func _merge(work: Array, touched: Dictionary) -> Array:
	var ks: Array = touched.keys()
	ks.sort()
	var out: Array = []
	var i := 0
	for k in ks:
		var pid := int(k)
		while i < work.size() and int(work[i].pid) < pid:
			out.append(work[i])
			i += 1
		if i < work.size() and int(work[i].pid) == pid:
			i += 1
		out.append(touched[k])
	while i < work.size():
		out.append(work[i])
		i += 1
	return out

func _prune(h: int) -> void:
	var keep: Array = []
	for p in projects:
		if _live(p) or h - int(p.end_h) < KEEP_DONE_H:
			keep.append(p)
		else:
			_by_pid.erase(int(p.pid))
	projects = keep
	_dirty = true
	_reindex()

func _stall_scan(e, h: int, pc: int) -> void:
	var due: Array = []
	var nxt := NEVER
	for p in projects:
		if not _live(p) or int(p.owner) < DE.ACC_FIRM or not bool(p.approved):
			continue   # a project waiting for its permit is not stalled (approve restarts its clock)
		# Looked at when its STALL_D days are over and then once a day, at that same hour: its turn comes from last_h alone,
		# so a scan that comes early (the lists were rebuilt, a world was loaded, a friend joined) decides nothing.
		var late: int = h - int(p.last_h) - STALL_D * DE.HOURS_PER_DAY
		if late >= 0 and late % DE.HOURS_PER_DAY == 0:
			due.append(p)
		nxt = mini(nxt, h - late if late < 0 else h + DE.HOURS_PER_DAY - late % DE.HOURS_PER_DAY)
	_stall_at = nxt
	# Idle STALL_D days with a payer who cannot buy a builder-hour: given up. One who can waits in the builders' queue
	# (or for its materials) up to QUEUE_D days, then gives up for the shortage.
	for p in due:
		if _live(p):
			var py := _payer(p)
			if e.ledger.bal(py) < pc:
				cancel(int(p.pid), DE.Cause.CREDIT_TIGHT)
			elif h >= int(p.last_h) + QUEUE_D * DE.HOURS_PER_DAY:
				cancel(int(p.pid), DE.Cause.SHORTAGE)

## Last hour's builder-hour bids, grouped by payer (pid order within a payer): each payer takes its "constr" fills once
## and shares them in pid order up to each project's bid. Builder-hours that arrive are progress (the stall clock
## restarts). These bids come only from projects with no contractor (payer = owner): all of it is the owner's capex.
func _take_constr(e, h: int) -> void:
	var m = e.market
	var nr := _cb_pid.size()
	var keys := PackedInt64Array()
	keys.resize(nr)
	for i in nr:
		keys[i] = _cb_py[i] * PY_SPAN + i
	keys.sort()
	var pr: int = m.prices[_cg]
	var cz := PackedInt64Array()
	var k := 0
	while k < nr:
		var py: int = keys[k] / PY_SPAN
		var x := 0
		var any := _died.is_empty()
		var k2 := k
		while not any and k2 < nr and keys[k2] / PY_SPAN == py:
			any = not _died.has(_cb_pid[keys[k2] % PY_SPAN])
			k2 += 1
		if any:                      # a payer whose bidders all died leaves its fills in the market (as before)
			x = m.take_filled(py, _cg)
			if x > 0 and py >= DE.ACC_FIRM:
				e.firms.note_capex(py - DE.ACC_FIRM, x * pr)
		while k < nr and keys[k] / PY_SPAN == py:
			var i: int = keys[k] % PY_SPAN
			k += 1
			var pid: int = _cb_pid[i]
			if not _died.is_empty() and _died.has(pid):
				continue
			cz.append(pid)
			var y: int = mini(x, _cb_q[i])
			if y <= 0:
				continue
			x -= y
			var p: Dictionary = _by_pid[pid]
			_set_done(p, int(p.done_mh) + y * 1000)
			p.spent = int(p.spent) + y * pr
			p.last_h = h
			p.state = "active"
			_touch[pid] = p
			_row_sync(p)
	cz.sort()
	_cz = cz
	_cb_pid = PackedInt64Array()
	_cb_py = PackedInt64Array()
	_cb_q = PackedInt64Array()

## Last hour's materials bidders (pid order), grouped by the payer that bid: each payer takes each good it bid for once, shared
## in pid order. Builder-hours that arrive are progress (the stall clock restarts). Only what a firm buys for its own
## project is its capex; a contractor's materials for a contract build are a cost of the contract (in its price).
func _take_fills(e, h: int) -> void:
	var m = e.market
	var order := PackedInt64Array()
	var groups := {}
	var ids := _bidders
	_bidders = PackedInt64Array()
	ids.sort()
	var last := -1
	for key in ids:
		if key == last:
			continue
		last = key
		var p = _by_pid.get(key / PY_SPAN)
		if p == null or not _live(p):
			continue
		var py: int = key % PY_SPAN
		if not groups.has(py):
			groups[py] = [p]
			order.append(py)
		else:
			(groups[py] as Array).append(p)
	for py in order:
		var ps: Array = groups[py]
		var mixed := false
		for p in ps:
			mixed = mixed or int(p.owner) != py
		var goods := PackedInt64Array()
		for p in ps:
			for mt in p.mats:
				if int(mt[3]) > 0 and not goods.has(int(mt[0])):
					goods.append(int(mt[0]))
		for g in goods:
			var x: int = m.take_filled(py, g)
			var pr: int = m.prices[g]
			var capex: int = x * pr
			for p in ps:
				var x0 := x
				var mat_in := false
				for mt in p.mats:
					if int(mt[0]) != g or int(mt[3]) <= 0:
						continue
					var y2: int = mini(x, int(mt[3]))
					mt[3] = 0
					if y2 > 0:
						x -= y2
						mt[2] = int(mt[2]) + y2
						p.spent = int(p.spent) + y2 * pr
						mat_in = true
				if mat_in:
					p.materials_bp = _mat_calc(p)
					_touch[int(p.pid)] = p
					_row_sync(p)
				if mixed and int(p.owner) != py:
					capex -= (x0 - x) * pr
			if x > 0:                           # bought for its work (inputs, the town's store): left there for that
				m._fill(py, g, x)
				capex -= x * pr
			if capex > 0 and py >= DE.ACC_FIRM:
				e.firms.note_capex(py - DE.ACC_FIRM, capex)

## Materials: bid what is missing; a material the colony cannot supply at all is made do with builder-hours.
## Returns true when a bid went out.
## `made`: what _made_rate_h answered in this pass already (lane firm-goods: a walk over all producers, once per good).
func _materials(e, p: Dictionary, py: int, h: int, made := {}) -> bool:
	var m = e.market
	var pc: int = maxi(1, m.prices[_cg])
	var bid := false
	for mt in p.mats:
		var g: int = int(mt[0])
		var miss: int = int(mt[1]) - int(mt[2])
		if miss <= 0:
			continue
		if h - int(p.h0) >= MAKE_DO_H and m.supply(g) == 0 and _made_rate_h(e, g, made) == 0:
			var extra: int = (miss * m.prices[g] + pc - 1) / pc
			mt[1] = int(mt[2])
			p.work_h = int(p.work_h) + extra
			p.made = int(p.made) + extra
			p.materials_bp = _mat_calc(p)
			_touch[int(p.pid)] = p
			_row_sync(p)
			var own := int(p.owner)
			if int(p.crew) > 0 and own >= DE.ACC_FIRM:
				var left_h: int = int(p.work_h) - int(p.done_mh) / 1000
				var n: int = clampi((left_h + CREW_DAYS * CREW_H_PER_DAY - 1) / (CREW_DAYS * CREW_H_PER_DAY), 1, CREW_MAX)
				if n > int(p.crew):
					p.crew = n
					e.firms.set_crew(own - DE.ACC_FIRM, n)
			continue
		m.bid(py, g, miss, DE.CAT_CONSTRUCTION)
		mt[3] = miss
		bid = true
	return bid

## Lane site-queue. Too little of good g for this hour's bids (market.clear_b2b_hour, slot 2). Shared out evenly, twenty
## open sites each got a few planks a day and none got done, not even the sawmills that would have made more of them. So
## the units the company sites won together (`got`, the even shares) are dealt again along one line of ALL open company
## sites that miss g, whether or not this is their hour to bid (every site bids only every MAT_EVERY_H hours):
##   0. the one site _waits_longest names, if any;
##   1. a site whose building will make g, or will make what the makers of g lack themselves (woodcutters for sawmills);
##   2. then the one that misses the least of g; the older one, the lower pid.
## Each takes what it misses and can pay for, and pays for what it takes. The public sites (a contractor's too), homes and
## every other bidder keep their share, and nobody's wants change. An account that also bids for g for something else is
## left out this hour (its fills could not be told apart).
## Returns [buyers, wants, categories, units] by account, or [] when the even shares stand. Kept state: only the bids
## (mats[][3], saved), out of which from_dict rebuilds _bidders.
func line_up(g: int, buyers: PackedInt64Array, qty: PackedInt64Array, cats: PackedInt64Array, got: PackedInt64Array) -> Array:
	if DE.GOOD_SERVICE[g] or projects.is_empty():
		return []
	var other := {}
	for j in buyers.size():
		if cats[j] != DE.CAT_CONSTRUCTION:
			other[buyers[j]] = true
	var sites: Array = []                    # [project, its row of g, payer]
	for p in projects:
		if not _live(p):
			continue
		for mt in p.mats:
			if int(mt[0]) != g:
				continue
			var py := _payer(p)
			if py != int(p.owner) or py < DE.ACC_FIRM:
				if int(mt[3]) > 0:
					other[py] = true
			elif bool(p.approved) and int(mt[1]) > int(mt[2]):
				sites.append([p, mt, py])
	var asks := {}                           # payers of the sites whose bids are in this clear
	var line: Array = []
	var fronts := {}
	var oldest := _waits_longest() if not sites.is_empty() else -1
	for s in sites:
		if other.has(s[2]):
			continue
		var p: Dictionary = s[0]
		var mt: Array = s[1]
		if int(mt[3]) > 0:
			asks[s[2]] = true
		var si := _sec(String(p.kind))
		if not fronts.has(si):
			fronts[si] = 0 if _makes_for(si, g) else 1
		line.append([-1 if int(p.pid) == oldest else int(fronts[si]), int(mt[1]) - int(mt[2]), int(p.h0), int(p.pid), s[2], mt])
	var units := got.duplicate()
	var pool := 0
	for j in buyers.size():
		if asks.has(buyers[j]):
			pool += units[j]
			units[j] = 0
	if pool <= 0:
		return []
	line.sort_custom(_line_before)
	var e = econ()
	var pr: int = e.market.prices[g]
	var left := pool
	var won := {}                            # payer -> units
	var take := PackedInt64Array()
	for s in line:
		var py: int = s[4]
		var x: int = mini(left, s[1])
		var w: int = int(won.get(py, 0))
		if pr > 0:
			x = clampi(int(e.ledger.bal(py)) / pr - w, 0, x)
		take.append(x)
		won[py] = w + x
		left -= x
	if left > 0:
		return []                            # (a bid whose site is gone: the even shares stand)
	var b := buyers.duplicate()
	var q := qty.duplicate()
	var c := cats.duplicate()
	var paid := {}
	for j in b.size():
		if asks.has(b[j]) and not paid.has(b[j]):
			paid[b[j]] = true
			units[j] = int(won[b[j]])
	for i in line.size():
		var py: int = line[i][4]
		line[i][5][3] = take[i]
		if take[i] <= 0:
			continue
		_bidders.append(int(line[i][3]) * PY_SPAN + py)
		if not paid.has(py):                 # not its hour to bid: it wants nothing new, and gets its turn
			paid[py] = true
			var at := b.bsearch(py)
			b.insert(at, py)
			q.insert(at, 0)
			c.insert(at, DE.CAT_CONSTRUCTION)
			units.insert(at, int(won[py]))
	return [b, q, c, units]

static func _line_before(a: Array, b: Array) -> bool:
	for k in 4:
		if a[k] != b[k]:
			return a[k] < b[k]
	return false

## Lane site-finish. Who misses the least goes first, so a big site can stand behind every later one for ever (415 boards
## asked, 19 there after 60 days). The oldest company site (h0, then pid) that still misses goods WAIT_FIRST_D days after
## it was posted and whose company has the cash for all of them, or -1: ONE in the whole town, for each good it misses.
## Oldest first for everybody was tried and finished fewer buildings. Counted from h0, not from the last delivery: a few
## boards now and then must not cost it its turn. Worked out afresh each time, nothing kept.
func _waits_longest() -> int:
	var e = econ()
	var till: int = e.h - WAIT_FIRST_D * DE.HOURS_PER_DAY
	var best := -1
	var best_h := 0
	for p in projects:
		var h0: int = p.h0
		var pid: int = p.pid
		if h0 > till or (best >= 0 and (h0 > best_h or (h0 == best_h and pid > best))):
			continue
		if not _live(p) or not bool(p.approved):
			continue
		var py := _payer(p)
		if py != int(p.owner) or py < DE.ACC_FIRM:
			continue
		var miss := 0
		var cost := 0
		for mt in p.mats:
			var n: int = maxi(0, int(mt[1]) - int(mt[2]))
			miss += n
			cost += n * int(e.market.prices[int(mt[0])])
		if miss > 0 and int(e.ledger.bal(py)) >= cost:
			best = pid
			best_h = h0
	return best

## Does sector si make g, or something the makers of g need and lack themselves?
func _makes_for(si: int, g: int) -> bool:
	if si < 0:
		return false
	var e = econ()
	var fm = e.firms
	var out: int = fm.s_g[si]
	if out == g:
		return true
	if int(e.market.short_bp[out]) < LINE_FEED_BP:
		return false
	for sj in fm.s_g.size():
		if int(fm.s_g[sj]) == g:
			for k in int(fm.s_nin[sj]):
				if int(fm.s_in_g[sj * DE.MAX_INPUTS + k]) == out:
					return true
	return false

## Units per hour the colony's producing firms plan to make of good g (0 = nobody makes it now).
func _made_rate_h(e, g: int, made: Dictionary) -> int:
	if made.has(g):
		return made[g]
	var fm = e.firms
	var t := 0
	for si in fm.s_g.size():
		if int(fm.s_g[si]) == g:
			t += fm.sector_rate_h(si)
	made[g] = t
	return t

func _finish(e, p: Dictionary, h: int) -> void:
	var ho = e.host()
	# firm-grow-2: the building on the map grows first. When it cannot (its ground was built up meanwhile) the job
	# ends as a cancelled one, so the owner is never at a higher level than its building.
	if p.has("x") and ho != null and int(p.cell) >= 0 and ho.has_method("econ_upgrade_end"):
		if not ho.econ_upgrade_end(int(p.cell), true):
			cancel(int(p.pid), DE.Cause.NONE)
			return
	p.state = "done"
	p.end_h = h
	p.bid_c = 0
	_died[int(p.pid)] = true
	_dirty = true
	var own := int(p.owner)
	if own >= DE.ACC_FIRM:
		e.firms.on_project_done(own - DE.ACC_FIRM, int(p.pid))
	# Only a real cell is placed on the map; cell -1 is an abstract site (a firm or public works without a map tile).
	if ho == null or int(p.cell) < 0 or p.has("x"):
		return
	if ho.has_method("econ_place"):
		var si := _sec(String(p.kind))
		ho.econ_place(DE.level_kind(si) if si >= 0 else String(p.kind), int(p.cell), own, int(p.get("lv", 1)))

func to_dict() -> Dictionary:
	return {"projects": projects.duplicate(true), "next_pid": next_pid, "crew_h_last": crew_h_last}

func from_dict(d: Dictionary) -> void:
	reset()
	projects = F.ints(d.get("projects", [])).duplicate(true)
	next_pid = int(d.get("next_pid", 0))
	crew_h_last = int(d.get("crew_h_last", 0))
	var bids := PackedInt64Array()
	_cb_pid = PackedInt64Array()
	_cb_py = PackedInt64Array()
	_cb_q = PackedInt64Array()
	for p in projects:
		p["materials_bp"] = _mat_calc(p)
		if not p.has("done_h"):
			p["done_h"] = int(p.done_mh) / 1000
		_by_pid[int(p.pid)] = p
		if _live(p):
			_touch[int(p.pid)] = p
			if int(p.bid_c) > 0:
				_cb_pid.append(int(p.pid))
				_cb_py.append(_payer(p))
				_cb_q.append(int(p.bid_c))
			if _goods_out(p):
				bids.append(int(p.pid) * PY_SPAN + _payer(p))
	_bidders = bids
	_dirty = true

func snapshot_part() -> Dictionary:
	var out: Array = []
	for p in projects:
		out.append({"pid": p.pid, "owner": p.owner, "kind": p.kind, "cell": p.cell, "state": p.state,
			"approved": p.approved, "work_h": p.work_h, "progress_bp": F.ratio_bp(int(p.done_mh), maxi(1, int(p.work_h) * 1000)),
			"materials_bp": _mat_frac(p), "crew": p.crew, "contractor": p.contractor, "spent": p.spent})
	return {"projects": out, "capacity_h": capacity_h()}

# --- Cross-lane interface (econrest IFACE, raised to the lead as a contract addition). L3b.
## Materials a build of `kind` at level lvl needs: [[good index, units], ...] (value = MAT_VALUE_BP of the labour
## value at base prices). v0.2.4 LV-C: a kind with a level ladder splits that value by its level table (Levels.cost
## of the level kind, each resource weighted at base price); a kind without one by its zone's MAT_SPLIT.
func materials_for(kind: String, lvl: int) -> Array:
	return _mats_ab(kind, 0, lvl).duplicate(true)

## Weight of a build from level a (0 = founding) to b in bp of a level-1 build. A laddered kind reads its level
## table's build work (Levels.work at b, or the sum of the upgrade steps a -> b); others DE.level_mult_bp.
func _span_bp(kind: String, a: int, b: int) -> int:
	var si := _sec(kind)
	if si < 0:
		return DE.BP if a <= 0 else 0
	if b <= a:
		return 0
	var lk := DE.level_kind(si)
	var top := DE.level_max(si)
	var lb := clampi(b, 1, top)
	var la := clampi(a, 0, top)
	if Levels.has_levels(lk) and Levels.work(lk, 1) > 0:
		var w := 0
		if la <= 0:
			w = Levels.work(lk, lb)
		else:
			for l in range(la + 1, lb + 1):
				w += Levels.step_work(lk, l)
		return maxi(0, w * DE.BP / Levels.work(lk, 1))
	return maxi(0, DE.level_mult_bp(si, lb) - (DE.level_mult_bp(si, la) if la > 0 else 0))

func _mats_ab(kind: String, a: int, b: int) -> Array:
	var si := _sec(kind)
	var key := (si + 1) * 4096 + clampi(a, 0, 63) * 64 + clampi(b, 0, 63)
	if _mcache.has(key):
		return _mcache[key]
	var value: int = _hours_ab(kind, a, b) * _bp[_cg] * MAT_VALUE_BP / DE.BP
	var out: Array = []
	if value > 0:
		var tab: Array = []
		if si >= 0 and Levels.has_levels(DE.level_kind(si)):
			var lk := DE.level_kind(si)
			var top := DE.level_max(si)
			tab = Levels.cost(lk, clampi(b, 1, top)) if a <= 0 else Levels.upgrade_cost(lk, clampi(a, 1, top), clampi(b, 1, top))
		var w: Array = []
		var tot := 0
		for r in tab.size():
			var g := DE.good_of_res(r)
			if g >= 0 and g < DE.G and int(tab[r]) > 0:
				var wg: int = int(tab[r]) * maxi(1, _bp[g])
				w.append([g, wg])
				tot += wg
		if tot > 0:
			for gw in w:
				out.append([int(gw[0]), maxi(1, value * int(gw[1]) / tot / maxi(1, _bp[int(gw[0])]))])
		else:
			var z: int = int(DE.SECTORS[si].zone) if si >= 0 else DE.Z_IND
			for pair in MAT_SPLIT[clampi(z, 0, MAT_SPLIT.size() - 1)]:
				var g := DE.good(String(pair[0]))
				out.append([g, maxi(1, value * int(pair[1]) / DE.BP / maxi(1, _bp[g]))])
	_mcache[key] = out
	return out

func _sec(kind: String) -> int:
	var si = _si_of.get(kind)
	if si == null:
		si = DE.sector(kind)
		_si_of[kind] = si
	return int(si)

func _hours_ab(kind: String, a: int, b: int) -> int:
	var si := _sec(kind)
	return (int(DE.SECTORS[si].build_h) if si >= 0 else 24) * BUILD_H_MULT * _span_bp(kind, a, b) / DE.BP

## Builder-hours a build of `kind` at level lvl needs.
func work_hours_for(kind: String, lvl: int) -> int:
	return _hours_ab(kind, 0, lvl)

## Expansion from level a to b: the difference in builder-hours / materials / cost.
func expansion_hours(kind: String, a: int, b: int) -> int:
	return _hours_ab(kind, a, b)

func expansion_materials(kind: String, a: int, b: int) -> Array:
	return _mats_ab(kind, a, b).duplicate(true)

func expansion_cost(kind: String, a: int, b: int) -> int:
	return _cost_ab(kind, a, b)

func _cost_ab(kind: String, a: int, b: int) -> int:
	var hrs := _hours_ab(kind, a, b)
	if hrs <= 0:
		return 0
	var m = econ().market
	var c: int = hrs * m.prices[_cg]
	for mt in _mats_ab(kind, a, b):
		c += int(mt[1]) * m.prices[int(mt[0])]
	return c

## What project pid still needs at today's prices (builder-hours left + materials not yet on site), mills; 0 when
## it is not live. The owner of a firm project without a crew, or with one at home for want of goods, draws its
## construction loan against it (firms._crew_day).
func remaining_cost(pid: int) -> int:
	var p = _find(pid)
	if p == null or not _live(p):
		return 0
	var m = econ().market
	var c: int = maxi(0, int(p.work_h) * 1000 - int(p.done_mh)) * m.prices[_cg] / 1000
	for mt in p.mats:
		c += maxi(0, int(mt[1]) - int(mt[2])) * m.prices[int(mt[0])]
	return c

## Lane site-order. True when nobody has had anything to do on project pid for CREW_WAIT_H hours because goods are missing:
## all the work its goods allow is done. A site that has work left but no hands, or all its goods, does not wait for goods.
func waits_for_goods(pid: int) -> bool:
	var p = _find(pid)
	if p == null or not _live(p) or not bool(p.approved) or _mat_frac(p) >= DE.BP:
		return false
	return int(p.done_mh) >= int(p.work_h) * 1000 * maxi(_mat_frac(p), MAT_HEADSTART_BP) / DE.BP and econ().h - int(p.last_h) >= CREW_WAIT_H

## Lane site-finish. What the last hours of project pid cost, when that is all it wants: every good is on the site, nobody
## has worked for CREW_WAIT_H hours, and the bank has not paid for its end before (finish_paid); else 0.
func finish_cost(pid: int) -> int:
	var p = _find(pid)
	if p == null or not _live(p) or not bool(p.approved) or p.has("fin"):
		return 0
	if _mat_frac(p) < DE.BP or econ().h - int(p.last_h) < CREW_WAIT_H:
		return 0
	return remaining_cost(pid)

## The bank has lent for the last hours of project pid: once per site.
func finish_paid(pid: int) -> void:
	var p = _find(pid)
	if p != null:
		p["fin"] = 1

## The part of that loan its company still needs for the site, mills: not to be repaid before it is used.
func finish_kept(pid: int) -> int:
	var p = _find(pid)
	return remaining_cost(pid) if p != null and p.has("fin") else 0

## Lane site-order. The in-house crew project pid has work for right now (its size), 0 = none: goods missing, all done, no crew.
func crew_wanted(pid: int) -> int:
	var p = _find(pid)
	if p == null or not _live(p) or not bool(p.approved):
		return 0
	return int(p.crew) if int(p.done_mh) < int(p.work_h) * 1000 * maxi(_mat_frac(p), MAT_HEADSTART_BP) / DE.BP else 0

## Expected total cost at today's prices and builder rates, mills (entry's investment test, contract budgets).
func cost_estimate(kind: String, lvl: int) -> int:
	return _cost_ab(kind, 0, lvl)

## A government contract hands project pid to builder firm fid (its crew works it from its constr output; it buys the
## materials; the owner pays the contractor per contract).
func assign(pid: int, fid: int) -> void:
	var p = _find(pid)
	if p == null or not _live(p):
		return
	p.contractor = fid             # bids already out stay the old payer's (each bid carries its payer)
	p.crew = 0
	_dirty = true

## Drop a project (owner gave up, firm went bankrupt). Owner callbacks run (firms.on_project_failed).
func cancel(pid: int, cause: int) -> void:
	var p = _find(pid)
	if p == null or not _live(p):
		return
	var e = econ()
	p.state = "cancelled"
	p.end_h = e.h
	p.bid_c = 0
	_died[pid] = true
	_dirty = true
	if p.has("x") and int(p.cell) >= 0:
		var ho = e.host()
		if ho != null and ho.has_method("econ_upgrade_end"):
			ho.econ_upgrade_end(int(p.cell), false)
	var own := int(p.owner)
	if own >= DE.ACC_FIRM:
		e.firms.on_project_failed(own - DE.ACC_FIRM, pid, cause)
