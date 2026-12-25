extends "res://sim/econ/econ_module.gd"
## L4 (state) owns this file. Government contracts (model 8): post with a budget, firms bid, award (Owen or the
## auto rule), delivery, pro-rata pay, late fees, failure and re-tender. Deterministic: bids are computed from each
## firm's unit cost, its idle capacity and a fixed per-firm trait (hash of world seed + founding serial).
##
## Lifecycle: post() validates (budget vs treasury + the bank's room, no posting while the state is in arrears) and
## takes bids at once; bids are refreshed at every day end while the contract is open. At the first day end after
## posting, contracts with auto-award (Owen's setting, or always for the state office's tenders, which use the
## procurement rule "cheapest") go to the chosen bid; Owen's other contracts wait for award(cid, fid).
## Supply: each day end the contractor hands over what it has (firms.deliver), the goods go to colony storage
## (gov.receive) and the state pays the delivered share of the price (GOV -> firm CONTRACT_PAY; unpaid = arrears,
## owed until paid). Build: construction.post(ACC_GOV, ...) + construction.assign(pid, fid): the firm's crew works
## the project (L3 must not also bill the owner for builder-hours of an assigned project; the contractor buys the
## materials, they are in its price); pay = ADVANCE_BP at award, the rest pro rata to construction.status(pid).done_mh
## (the last builder-hour is paid when the building stands). The builder-hours owed count in backlog(fid), so the
## builder keeps its "constr" output back for the project.
## Late: LATE_FEE_BP of the price per day (firm -> GOV CONTRACT_PENALTY, up to LATE_CAP_BP); FAIL_AFTER_DAYS late
## (or the contractor closes) = failed: the unfinished part is re-tendered with the unspent budget, the failed firm
## excluded. Reputation per founding serial: +REP_ON_TIME on time, -REP_LATE when late, -REP_FAIL on failure.

const Defs = preload("res://sim/defs.gd")
const News = preload("res://sim/econ/news.gd")

# --- tunables (move to defs_econ)
const DEFAULT_DAYS := 6              # deadline when the spec has none
const MARGIN_MIN_BP := 500           # bid margin over cost for a firm with all its capacity idle ...
const MARGIN_MAX_BP := 3000          # ... and for one with none to spare
const MARGIN_SPREAD_BP := 400        # fixed per-firm spread (trait hash), so equal firms do not tie
const ADVANCE_BP := 2500             # build contracts: 25 % paid at award
const LATE_FEE_BP := 100             # per late day, of the price
const LATE_CAP_BP := 2000            # fees stop at 20 % of the price
const FAIL_AFTER_DAYS := 3           # days late before the contract is terminated
const REP_START := 5000
const REP_ON_TIME := 200
const REP_LATE := 500
const REP_FAIL := 1500
const REP_WEIGHT_BP := 2000          # best value: price x (1 +- 20 %) by reputation, + 1 % per day of delivery
const DAY_WEIGHT_BP := 100
const KEEP_FINISHED := 16            # finished contracts kept for the UI after the quarter prune
const NOBID_COOLDOWN_D := 3          # the state office does not re-tender a good for 3 days after no bids
const NS_BID := 211                  # hash namespace of the per-firm bid spread
const ACTIVE_MAX := 64               # open or signed contracts one colony may have (orders-hard N6); older saves keep more
const FULL := "You have %d contracts running. Wait for one to finish or cancel one first."
const WORK_SPREAD_H := 23            # an awarded contract does its day's work in hour cid % 23 (0..22), not at day end

## Why nobody bid (CONTRACT_FAILED with a = -1 carries it in b): nobody in the colony makes it, no maker can deliver
## in time (stock + capacity x days - backlog, or builder-days), every offer was over the budget.
const NB_NO_MAKER := 0
const NB_NO_CAPACITY := 1
const NB_OVER_BUDGET := 2

var items: Array = []                # Dictionaries in cid order (see _new_item)
var next_cid := 0
var auto_on := false
var auto_mode := "cheapest"
var rep := {}                        # String(founding serial) -> reputation bp
var nobid_d := PackedInt64Array()    # per good: day of the state office's last tender that got no bids (-99 = none)

var _err := ""
var _bl := PackedInt64Array()        # derived: units owed per fid on awarded supply contracts
var _bl_dirty := true
var _nb_why := 0                     # why the last _bids() call found no bid: NB_* (derived, not saved)
var _nb_fid := -1                    # NB_OVER_BUDGET: the firm with the cheapest offer over the budget

func reset() -> void:
	items = []
	next_cid = 0
	auto_on = false
	auto_mode = "cheapest"
	rep = {}
	nobid_d = F.zeros(DE.G)
	for g in DE.G:
		nobid_d[g] = -99
	_err = ""
	_bl_dirty = true

# --- Posting ---------------------------------------------------------------------------------------------------------

## Post a contract (spec keys in KINDS' comment below). Returns cid, or -1 with the reason in last_error().
func post(spec: Dictionary, cause: int = DE.Cause.PLAYER) -> int:
	return _refuse(FULL % active_count()) if active_count() >= ACTIVE_MAX else _post(spec, cause, false, -1)

## Open and signed contracts. A failed one's rest is tendered again whatever the count is (_fail: it takes its place).
func active_count() -> int:
	return count_active(items)

static func count_active(list: Array) -> int:
	var n := 0
	for it in list:
		if String(it.state) == "open" or String(it.state) == "awarded":
			n += 1
	return n

## The state office's supply tender for a reserve shortfall (procurement rule: auto-award to the cheapest).
func post_state(g: int, qty: int, days: int, budget: int) -> int:
	if g < 0 or g >= DE.G:
		return _refuse("Unknown good.")
	if _today() - nobid_d[g] < NOBID_COOLDOWN_D:
		return _refuse("No firm bid on the last tender for %s." % DE.GOOD_NAMES[g])
	if active_count() >= ACTIVE_MAX:
		return _refuse(FULL % active_count())
	return _post({"kind": "supply", "budget": budget, "good": DE.GOOD_IDS[g], "qty": qty, "days": days},
		DE.Cause.SHORTAGE, true, -1)

func _post(spec: Dictionary, cause: int, by_state: bool, excl: int) -> int:
	_err = ""
	var e = econ()
	var s := {"kind": String(spec.get("kind", "")), "budget": int(spec.get("budget", 0)), "days": int(spec.get("days", 0))}
	var k := KINDS.find(s.kind)
	if k < 0:
		return _refuse("A contract is either \"supply\" or \"build\".")
	if s.budget <= 0:
		return _refuse("A contract needs a budget.")
	if s.days <= 0:
		s.days = DEFAULT_DAYS
	if k == 0:
		s["good"] = String(spec.get("good", ""))
		s["qty"] = int(spec.get("qty", 0))
		var g := DE.good(s.good)
		if g < 0:
			return _refuse("Unknown good \"%s\"." % s.good)
		if DE.GOOD_SERVICE[g]:
			return _refuse("%s is a service: it cannot be delivered." % DE.GOOD_NAMES[g])
		if s.qty <= 0:
			return _refuse("A supply contract needs a quantity.")
	else:
		s["bkind"] = String(spec.get("bkind", ""))
		s["cell"] = int(spec.get("cell", -1))
		if DE.sector(s.bkind) < 0 and not Defs.BUILDINGS.has(s.bkind):
			return _refuse("Unknown building \"%s\"." % s.bkind)
	if e.gov.in_arrears():
		return _refuse("The treasury is in arrears: no new contracts until the state pays what it owes.")
	var room: int = e.ledger.bal(DE.ACC_GOV) + int(e.gov.debt_room()) - committed()
	if s.budget > room:
		return _refuse("The treasury cannot cover %s (%s free after the contracts already signed)." % [_fmt(s.budget), _fmt(maxi(0, room))])
	var it := _new_item(next_cid, k, s, by_state, excl)
	next_cid += 1
	it.bids = _bids(it)
	items.append(it)
	e.news.log(DE.NewsKind.CONTRACT_POSTED, int(it.cid), cause, 0, s.budget, k)
	return int(it.cid)

func _new_item(cid: int, k: int, s: Dictionary, by_state: bool, excl: int) -> Dictionary:
	return {"cid": cid, "kind": k, "spec": s, "state": "open", "bids": [], "fid": -1, "serial": -1, "price": 0,
		"posted_d": _today(), "due_d": -1, "end_d": -1, "delivered": 0, "paid": 0, "penalty": 0, "pid": -1,
		"by_state": by_state, "excl": excl, "late": false, "nb": false}

func _refuse(why: String) -> int:
	_err = why
	return -1

## Money promised: budgets of open contracts + unpaid prices of signed ones (mills).
func committed() -> int:
	var s := 0
	for it in items:
		if it.state == "open":
			s += int(it.spec.budget)
		elif it.state == "awarded":
			s += int(it.price) - int(it.paid)
	return s

# --- Bids and award ------------------------------------------------------------------------------------------------

## Bids on cid: [{fid, price, days, rep}] in fid order (refreshed each day end while open).
func bids(cid: int) -> Array:
	var it := _find(cid)
	return it.bids.duplicate(true) if not it.is_empty() else []

## Owen (or an official) awards cid to the bidder fid.
func award(cid: int, fid: int, cause: int = DE.Cause.PLAYER) -> String:
	var it := _find(cid)
	if it.is_empty():
		return "There is no contract %d." % cid
	if it.state != "open":
		return "Contract %d is not open for bids." % cid
	return _award(it, fid, cause)

func _award(it: Dictionary, fid: int, cause: int) -> String:
	var e = econ()
	var bid := {}
	for b in it.bids:
		if int(b.fid) == fid:
			bid = b
	if bid.is_empty():
		return "%s did not bid on contract %d." % [e.firms.name_of(fid), int(it.cid)]
	var st: int = e.firms.status_of(fid)
	if st != DE.FS_ACTIVE:
		return "%s cannot take work now." % e.firms.name_of(fid)
	it.state = "awarded"
	it.fid = fid
	it.serial = int(e.firms.serial_of(fid))
	it.price = int(bid.price)
	it.due_d = _today() + int(it.spec.days)
	if int(it.kind) == 1:
		var s: Dictionary = it.spec
		var wh := int(e.construction.work_hours_for(s.bkind, 1))
		it.pid = int(e.construction.post(DE.ACC_GOV, s.bkind, int(s.cell), wh, e.construction.materials_for(s.bkind, 1)))
		it["work_h"] = maxi(1, wh)
		e.construction.assign(int(it.pid), fid)
	_bl_dirty = true
	e.news.log(DE.NewsKind.CONTRACT_AWARDED, int(it.cid), cause, 0, fid, int(it.price))
	return ""

func cancel(cid: int) -> void:
	var it := _find(cid)
	if not it.is_empty() and it.state == "open":
		it.state = "cancelled"
		it.end_d = _today()
		_drop_old_cancelled()

## Of the cancelled contracts only the last KEEP_FINISHED stay, the oldest going first. quarter() alone would let one
## player who posts and cancels all day fill the save and every machine's hash. Nobody took them, so nothing is owed.
func _drop_old_cancelled() -> void:
	var drop := -KEEP_FINISHED
	for it in items:
		if it.state == "cancelled":
			drop += 1
	if drop <= 0:
		return
	var keep: Array = []
	for it in items:
		if drop > 0 and it.state == "cancelled":
			drop -= 1
			continue
		keep.append(it)
	items = keep

func set_auto_award(on: bool, mode: String, cause: int = DE.Cause.PLAYER) -> void:
	var m := mode if mode in ["cheapest", "best_value"] else auto_mode
	if on != auto_on or m != auto_mode:
		auto_on = on
		auto_mode = m
		econ().news.log(DE.NewsKind.POLICY_CHANGE, News.POL_AUTO_AWARD, cause, 0, 1 if on else 0, 1 if m == "best_value" else 0)

## Deterministic bids from every eligible firm. Supply: active producers of the good that can deliver the quantity
## in time (stock + capacity x days - backlog). Build: active builder firms whose free builder-days fit the work.
## Price = cost x (1 + margin), cost = units x unit cost (build: builder-hours x unit cost + materials at market);
## margin falls from MARGIN_MAX_BP (no spare capacity) to MARGIN_MIN_BP (all idle).
func _bids(it: Dictionary) -> Array:
	var e = econ()
	var fi = e.firms
	var s: Dictionary = it.spec
	var days := int(s.days)
	var out: Array = []
	var g := DE.good(String(s.get("good", ""))) if int(it.kind) == 0 else DE.good("constr")
	var wh := 0
	var cost := 0
	if int(it.kind) == 1:
		wh = int(e.construction.work_hours_for(s.bkind, 1))
		for pair in e.construction.materials_for(s.bkind, 1):
			cost += e.market.price(int(pair[0])) * int(pair[1])
	var makers := 0
	var over := -1
	var over_p := 0
	var excl := int(it.excl)
	# Only the sectors that make g (firms' per-sector ACTIVE + DISTRESS lists), in fid order as a scan over every fid
	# would visit them; a build tender's busy builder-hours per firm are summed once, not once per bidder.
	var st: PackedInt64Array = fi.status
	var sg: PackedInt64Array = fi.s_g
	var cand := PackedInt32Array()
	var nsec := 0
	for si in sg.size():
		if sg[si] == g:
			cand.append_array(fi.sector_ids(si))
			nsec += 1
	if nsec > 1:
		cand.sort()
	var busy_h := {}
	if int(it.kind) == 1:
		busy_h = _build_hours_all()
	for fid in cand:
		if st[fid] != DE.FS_ACTIVE or fid == excl:
			continue
		makers += 1
		var cap: int = maxi(0, int(fi.capacity_day(fid)))
		var unit: int = maxi(1, int(fi.unit_cost(fid)))
		var price := 0
		var dd := 1
		var idle := DE.BP
		if int(it.kind) == 0:
			var qty := int(s.qty)
			var stock: int = fi.inv_out[fid]
			var free: int = stock + cap * days - backlog(fid)
			if free < qty:
				continue
			if stock < qty:
				dd = (qty - stock + backlog(fid) + cap - 1) / maxi(1, cap)
			if cap > 0:
				idle = clampi(F.ratio_bp(free - qty, cap * days), 0, DE.BP)
			price = _times(unit, qty)
		else:
			var busy: int = busy_h.get(fid, 0)
			if cap <= 0 or (busy + wh + cap - 1) / cap > days:
				continue
			dd = maxi(1, (busy + wh + cap - 1) / cap)
			idle = clampi(F.ratio_bp(cap * days - busy - wh, cap * days), 0, DE.BP)
			price = _times(unit, wh) + cost
		var margin: int = MARGIN_MAX_BP - (MARGIN_MAX_BP - MARGIN_MIN_BP) * idle / DE.BP \
			+ F.hash_range(int(e.world_seed), _serial(fid), NS_BID, 0, MARGIN_SPREAD_BP)
		price = _scaled(price, DE.BP + margin)
		if price <= 0:
			continue                             # nobody works for nothing
		if price > int(s.budget):
			if over < 0 or price < over_p:
				over = fid
				over_p = price
			continue
		out.append({"fid": fid, "price": price, "days": maxi(1, dd), "rep": rep_of(fid)})
	_nb_why = NB_NO_MAKER if makers == 0 else (NB_OVER_BUDGET if over >= 0 else NB_NO_CAPACITY)
	_nb_fid = over
	return out

## Cause of a tender nobody bid on: SHORTAGE (nobody makes it, or no spare capacity), else what drives the cheapest
## offer over the budget (wages or inputs, the market's own split).
func _nb_cause(e) -> int:
	if _nb_why != NB_OVER_BUDGET or _nb_fid < 0:
		return DE.Cause.SHORTAGE
	return DE.Cause.WAGE_COST if int(e.firms.vc_lab[_nb_fid]) * 2 > int(e.firms.vc_mat[_nb_fid]) else DE.Cause.INPUT_COST

## Index into bids of the winner: "cheapest" = lowest price, then fewer days, then lower fid; "best_value" = price
## weighted by reputation and delivery days.
func _pick(bs: Array, mode: String) -> int:
	var best := -1
	var best_s := 0
	var best_d := 0
	for i in bs.size():
		var b: Dictionary = bs[i]
		var sc := int(b.price)
		if mode == "best_value":
			sc = _scaled(sc, DE.BP + (REP_START - int(b.rep)) * REP_WEIGHT_BP / REP_START)
			sc = _scaled(sc, DE.BP + int(b.days) * DAY_WEIGHT_BP)
		if best < 0 or sc < best_s or (sc == best_s and int(b.days) < best_d):
			best = i
			best_s = sc
			best_d = int(b.days)
	return best

# --- Day / quarter ---------------------------------------------------------------------------------------------------

## Slot 6 at day end: deliveries, progress, late fees, failures, payments (one borrow request for the total), then
## bids refreshed and auto-awards for open contracts.
func day(_d: int) -> void:
	var e = econ()
	var today := _today()
	var n0 := items.size()
	for i in n0:
		var it: Dictionary = items[i]
		if it.state == "awarded" and int(it.get("wd", -1)) != today:     # not worked in its hour (hour())
			_work(e, it, today)
	var due := 0
	for it in items:
		due += maxi(0, _earned(it) - int(it.paid))
	if due > 0:
		e.gov.ensure_cash(due, DE.Cause.CONTRACT)
		for it in items:
			var x := _earned(it) - int(it.paid)
			if x > 0:
				it.paid = int(it.paid) + int(e.gov.pay_bill(_payee(e, it), x, DE.Tag.CONTRACT_PAY, DE.Cause.CONTRACT))
	for it in items:
		if it.state == "awarded" and _complete(it) and int(it.paid) >= int(it.price):
			_close(e, it, today)
	for i in items.size():
		var it: Dictionary = items[i]
		if it.state != "open":
			continue
		# A re-tender posted just now already has fresh bids; so has a tender re-bid in its hour today (hour()).
		if (i < n0 and int(it.get("bd", -1)) != today) or it.bids.is_empty():
			it.bids = _bids(it)
		var auto := bool(it.by_state) or auto_on
		if it.bids.is_empty():
			if auto:
				it.state = "no_bids"
				it.end_d = today
				if bool(it.by_state):
					nobid_d[DE.good(String(it.spec.good))] = today
			if auto or not bool(it.nb):
				it.nb = true
				e.news.log(DE.NewsKind.CONTRACT_FAILED, int(it.cid), _nb_cause(e), 0, -1, _nb_why)
			continue
		if auto:
			var k := _pick(it.bids, "cheapest" if bool(it.by_state) else auto_mode)
			_award(it, int(it.bids[k].fid), DE.Cause.POLICY)
	_bl_dirty = true

## Every hour (INTERIM: news.scan_hour calls it until the facade does, frozen line F10): the contracts whose turn it
## is (cid % WORK_SPREAD_H == h % 24) do the day's work (awarded) or get today's bids (open), so the day end carries
## neither. A contract worked ("wd") or bid on ("bd") today is not done again at day end (both saved); day() does the
## rest (all of them when nothing calls hour(), as before). The day end still awards from the bids.
func hour(h: int) -> void:
	var k := h % DE.HOURS_PER_DAY
	if k >= WORK_SPREAD_H or items.is_empty():
		return
	var e = econ()
	var today := h / DE.HOURS_PER_DAY
	var n0 := items.size()
	for i in n0:
		var it: Dictionary = items[i]
		if int(it.cid) % WORK_SPREAD_H != k:
			continue
		if it.state == "awarded" and int(it.get("wd", -1)) != today:
			_work(e, it, today)
		elif it.state == "open" and int(it.get("bd", -1)) != today:
			it.bids = _bids(it)
			it["bd"] = today

## One awarded contract's day: delivery or progress, then lateness and failure.
func _work(e, it: Dictionary, today: int) -> void:
	it["wd"] = today
	var fid := int(it.fid)
	var st: int = e.firms.status_of(fid)
	if st == DE.FS_FREE or st == DE.FS_LIQUIDATING or (it.serial != -1 and int(e.firms.serial_of(fid)) != int(it.serial)):
		_fail(e, it, today, DE.Cause.BANKRUPTCY)
		return
	if int(it.kind) == 0:
		var rem := int(it.spec.qty) - int(it.delivered)
		if rem > 0:
			var got: int = clampi(int(e.firms.deliver(fid, rem)), 0, rem)
			if got > 0:
				it.delivered = int(it.delivered) + got
				e.gov.receive(DE.good(String(it.spec.good)), got)
				_bl_dirty = true
	else:
		if not _look(e, it):
			_fail(e, it, today, DE.Cause.CONTRACT)
			return
	if _complete(it) or today <= int(it.due_d):
		return
	if not bool(it.late):
		it.late = true
		_rep_add(it, -REP_LATE)
		e.news.log(DE.NewsKind.CONTRACT_FAILED, int(it.cid), _why_firm(e, fid), LATE_FEE_BP, fid, 0)
	var fee := mini(F.mulbp(int(it.price), LATE_FEE_BP), _bp(int(it.price), LATE_CAP_BP) - int(it.penalty))
	if fee > 0:
		it.penalty = int(it.penalty) + int(e.ledger.pay_upto(DE.ACC_FIRM + fid, DE.ACC_GOV, fee, DE.Tag.CONTRACT_PENALTY, DE.Cause.CONTRACT))
	if today - int(it.due_d) >= FAIL_AFTER_DAYS:
		_fail(e, it, today, _why_firm(e, fid))

## What is built of build contract it, read from its site. False: that site is given up.
func _look(e, it: Dictionary) -> bool:
	var ps: Dictionary = e.construction.status(int(it.pid))
	if ps.is_empty() or String(ps.get("state", "")) in ["cancelled", "failed"]:
		return false
	var wh := maxi(1, int(ps.get("work_h", 1)))
	it["work_h"] = wh
	if String(ps.get("state", "")) == "done":
		it.delivered = wh
	else:
		it.delivered = mini(int(ps.get("done_mh", 0)) / 1000, wh - 1)
	return true

## Contract it is fulfilled.
func _close(e, it: Dictionary, today: int) -> void:
	it.state = "done"
	it.end_d = today
	if not bool(it.late):
		_rep_add(it, REP_ON_TIME)
	e.news.log(DE.NewsKind.CONTRACT_DONE, int(it.cid), DE.Cause.CONTRACT, 0, int(it.fid), int(it.paid))

## Company fid went bankrupt (firms._bankrupt): what it had signed fails now, not at the contract's next hour of the day,
## and what the state still owes it is paid while the account is its own. Its offers end too: an offer names a number,
## and the next company with that number never made it. Its sites are looked at first: work done since the contract's last
## hour counts, and one that is finished is fulfilled, not failed.
func firm_gone(fid: int) -> void:
	var e = econ()
	var sr := int(e.firms.serial_of(fid))
	for i in items.size():                       # (the tenders _fail posts for the rest come after these)
		var it: Dictionary = items[i]
		if it.state == "open":
			it.bids = it.bids.filter(func(b): return int(b.fid) != fid)
		elif it.state == "awarded" and int(it.fid) == fid and (int(it.serial) == -1 or int(it.serial) == sr):
			if int(it.kind) == 1:
				_look(e, it)
			var full := _complete(it)
			if not full:
				_fail(e, it, _today(), DE.Cause.BANKRUPTCY)
			var x := _earned(it) - int(it.paid)
			if x > 0:
				e.gov.ensure_cash(x, DE.Cause.CONTRACT)
				it.paid = int(it.paid) + int(e.gov.pay_bill(DE.ACC_FIRM + fid, x, DE.Tag.CONTRACT_PAY, DE.Cause.CONTRACT))
			if full:                             # (what the treasury could not pay stays owed: _payee)
				_close(e, it, _today())

## Whom the state pays for contract it: its company, or the owners' purse once that one's number is free or another's.
func _payee(e, it: Dictionary) -> int:
	if int(it.serial) != -1 and int(e.firms.serial_of(int(it.fid))) != int(it.serial):
		return DE.ACC_HH + DE.Cls.OWN
	return DE.ACC_FIRM + int(it.fid)

## Terminate: what was delivered stays paid for, the rest is re-tendered with the unspent budget (failed firm out).
func _fail(e, it: Dictionary, today: int, cause: int) -> void:
	it.state = "failed"
	it.end_d = today
	_rep_add(it, -REP_FAIL)
	_bl_dirty = true
	if int(it.kind) == 1 and int(it.pid) >= 0:
		e.construction.cancel(int(it.pid), cause)
	e.news.log(DE.NewsKind.CONTRACT_FAILED, int(it.cid), cause, 0, int(it.fid), int(it.penalty))
	var s: Dictionary = it.spec.duplicate(true)
	s.budget = int(s.budget) - _earned_final(it)
	if int(it.kind) == 0:
		s.qty = int(s.qty) - int(it.delivered)
		if int(s.qty) <= 0:
			return
	if int(s.budget) > 0:
		_post(s, DE.Cause.CONTRACT, bool(it.by_state), int(it.fid))

func _why_firm(e, fid: int) -> int:
	var c := int(e.firms.diagnose(fid))
	return c if c != DE.Cause.NONE else DE.Cause.CONTRACT

## Slot 6 at quarter end: prune finished contracts with nothing owed, keeping the last KEEP_FINISHED for the UI.
func quarter(_q: int) -> void:
	var fin := 0
	for it in items:
		if it.state not in ["open", "awarded"]:
			fin += 1
	var drop := fin - KEEP_FINISHED
	if drop <= 0:
		return
	var keep: Array = []
	for it in items:
		if drop > 0 and it.state not in ["open", "awarded"] and _earned(it) <= int(it.paid):
			drop -= 1
			continue
		keep.append(it)
	items = keep

# --- Money owed ----------------------------------------------------------------------------------------------------

## Value of the work delivered so far (what the state owes in total), mills.
func _earned(it: Dictionary) -> int:
	if int(it.fid) < 0 or it.state not in ["awarded", "done", "failed"]:
		return 0
	return _earned_final(it)

func _earned_final(it: Dictionary) -> int:
	var price := int(it.price)
	if int(it.kind) == 0:
		return _share(price, mini(int(it.delivered), int(it.spec.qty)), maxi(1, int(it.spec.qty)))
	var adv := _bp(price, ADVANCE_BP)
	var wh := maxi(1, int(it.get("work_h", 1)))
	return adv + _share(price - adv, mini(int(it.delivered), wh), wh)

# Money x a number without running past 64 bits (orders-hard N4). For a >= 0 each gives exactly what the plain formula
# in its comment gives wherever that one fits.

## a * n, at most DE.MONEY_LIMIT (more than any budget).
static func _times(a: int, n: int) -> int:
	return a * n if n <= 0 or a <= DE.MONEY_LIMIT / n else DE.MONEY_LIMIT

## a * bp / DE.BP, rounded down.
static func _scaled(a: int, bp: int) -> int:
	return a / DE.BP * bp + a % DE.BP * bp / DE.BP

## F.mulbp(a, bp).
static func _bp(a: int, bp: int) -> int:
	return a / DE.BP * bp + F.mulbp(a % DE.BP, bp)

## F.muldiv(a, part, whole) (part <= whole).
static func _share(a: int, part: int, whole: int) -> int:
	return a / whole * part + F.muldiv(a % whole, part, whole)

func _complete(it: Dictionary) -> bool:
	if int(it.kind) == 0:
		return int(it.delivered) >= int(it.spec.qty)
	return it.has("work_h") and int(it.delivered) >= int(it.work_h)

## Contract payments due and not paid (arrears), mills.
func owed_total() -> int:
	var s := 0
	for it in items:
		s += maxi(0, _earned(it) - int(it.paid))
	return s

## Units still to come for good g from the state office's tenders (open or signed).
func state_pending(g: int) -> int:
	var s := 0
	for it in items:
		if bool(it.by_state) and int(it.kind) == 0 and it.state in ["open", "awarded"] and DE.good(String(it.spec.good)) == g:
			s += int(it.spec.qty) - int(it.delivered)
	return s

# --- Reputation ----------------------------------------------------------------------------------------------------

func _serial(fid: int) -> int:
	var s := int(econ().firms.serial_of(fid))
	return s if s >= 0 else fid

func _rep_key(fid: int, serial: int) -> String:
	return str(serial) if serial >= 0 else "f%d" % fid

func rep_of(fid: int) -> int:
	return int(rep.get(_rep_key(fid, int(econ().firms.serial_of(fid))), REP_START))

func _rep_add(it: Dictionary, dv: int) -> void:
	var k := _rep_key(int(it.fid), int(it.serial))
	rep[k] = clampi(int(rep.get(k, REP_START)) + dv, 0, DE.BP)

# --- Helpers -------------------------------------------------------------------------------------------------------

func _find(cid: int) -> Dictionary:
	for it in items:
		if int(it.cid) == cid:
			return it
	return {}

func _today() -> int:
	var e = econ()
	return int(e.h) / DE.HOURS_PER_DAY if e != null else 0

func _fmt(mills: int) -> String:
	return econ().currency.format(mills)

## _build_hours for every firm at once: {fid: hours} (firms with no awarded build absent).
func _build_hours_all() -> Dictionary:
	var out := {}
	for it in items:
		if it.state == "awarded" and int(it.kind) == 1:
			var fid := int(it.fid)
			out[fid] = int(out.get(fid, 0)) + maxi(0, int(it.get("work_h", econ().construction.work_hours_for(String(it.spec.bkind), 1))) - int(it.delivered))
	return out

## Builder-hours firm fid still has to work on its signed build contracts.
func _build_hours(fid: int) -> int:
	var s := 0
	for it in items:
		if it.state == "awarded" and int(it.kind) == 1 and int(it.fid) == fid:
			s += maxi(0, int(it.get("work_h", econ().construction.work_hours_for(String(it.spec.bkind), 1))) - int(it.delivered))
	return s

func _rebuild_backlog() -> void:
	var n := int(econ().firms.n)
	_bl = F.zeros(maxi(1, n))
	for it in items:
		if it.state == "awarded" and int(it.fid) >= 0 and int(it.fid) < n:
			var owe := int(it.spec.qty) if int(it.kind) == 0 else int(it.get("work_h", 0))
			_bl[int(it.fid)] += maxi(0, owe - int(it.delivered))
	_bl_dirty = false

# --- Save / snapshot -----------------------------------------------------------------------------------------------

func to_dict() -> Dictionary:
	return {"items": items.duplicate(true), "next_cid": next_cid, "auto_on": auto_on, "auto_mode": auto_mode,
		"rep": rep.duplicate(), "nobid_d": F.unpack(nobid_d)}

func from_dict(d: Dictionary) -> void:
	reset()
	items = []
	for src in d.get("items", []):
		items.append(_int_item(src))
	next_cid = int(d.get("next_cid", 0))
	auto_on = bool(d.get("auto_on", false))
	auto_mode = String(d.get("auto_mode", "cheapest"))
	var rs: Dictionary = d.get("rep", {})
	for k in rs:
		rep[String(k)] = int(rs[k])
	var nb: Array = d.get("nobid_d", [])
	for g in mini(nb.size(), DE.G):
		nobid_d[g] = int(nb[g])

## JSON gives floats back: recast every number of a saved contract (strings and bools stay).
static func _int_item(src) -> Variant:
	match typeof(src):
		TYPE_FLOAT:
			return int(src)
		TYPE_DICTIONARY:
			var o := {}
			for k in src:
				o[String(k)] = _int_item(src[k])
			return o
		TYPE_ARRAY:
			var a: Array = []
			for v in src:
				a.append(_int_item(v))
			return a
	return src

func snapshot_part() -> Dictionary:
	return {"items": items.duplicate(true), "auto_on": auto_on, "auto_mode": auto_mode, "committed": committed(),
		"owed": owed_total()}

# --- Cross-lane interface (econrest IFACE, raised to the lead as a contract addition). L4 bodies.
## spec keys (econ_post_contract): {"kind": "supply"|"build", "budget": mills, "good": DE good id String (supply),
## "qty": units (supply), "days": deadline in days, "bkind": building kind String (build), "cell": int (build; -1 = an abstract
## site, as for private firms: the works are built and paid for but nothing is placed on the map, construction._finish
## calls host.econ_place only for a real cell)}.
const KINDS := ["supply", "build"]

## Units firm fid still owes on its awarded contracts (firms add it to planned output and keep it back from the
## market): supply units, or builder-hours ("constr" units) of build contracts.
func backlog(fid: int) -> int:
	if _bl_dirty:
		_rebuild_backlog()
	return _bl[fid] if fid >= 0 and fid < _bl.size() else 0

## Why the last post() returned -1 ("" when it did not).
func last_error() -> String:
	return _err
