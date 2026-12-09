extends RefCounted
## Economy lane L4, government contracts against the real L3 modules (firms, construction): posting and its refusals,
## deterministic bids (margin falls with idle capacity, delivery-capacity check), award by Owen / cheapest / best value
## (reputation), delivery with pro-rata pay, late fees, failure and re-tender, build contracts paid on the progress of
## a real construction project (the builder's crew hands over its "constr" output, the materials are bought on the
## market), backlog, and the state office's hands-off tender (posted, bid, awarded, delivered into colony storage).
## Firms are real (firms.create + activate); a firm's stock is its inv_out (what firms.deliver hands over). A firm with
## no workers produces nothing, so stock set by a test is all it can deliver until it hires.

const DE = preload("res://sim/econ/defs_econ.gd")
const F = preload("res://sim/econ/fixed.gd")
const CE = preload("res://sim/econ/commands_econ.gd")
const Econ = preload("res://sim/econ/econ.gd")
const Host = preload("res://sim/econ/host_stub.gd")
const Defs = preload("res://sim/defs.gd")

func _new(seed: int = 7, pop: int = 2000) -> Array:
	var host = Host.new(seed, pop)
	var e = Econ.new()
	e.debug_checks = true
	e.charter(host.colony.econ_charter_input(), 0)
	return [e, host]

## Fails cleanly (instead of a script error the runner would count as a pass) on the L1 stubs.
func _api(t, e) -> void:
	t.check(e.contracts.has_method("rep_of") and e.contracts.has_method("owed_total"), "L4 API present (the stub lacks it)")

## A real firm of `kind`, ACTIVE at level lvl, holding `stock` units of its output.
func _firm(e, kind: String, lvl: int, stock: int) -> int:
	var fid: int = e.firms.create(kind, 0, DE.ACC_HH + DE.Cls.OWN)
	e.firms.activate(fid, lvl)
	e.firms.inv_out[fid] = stock
	return fid

func _logged(e, s: int, kind: int) -> Array:
	var out: Array = []
	for r in e.news.since(s):
		if int(r.kind) == kind:
			out.append(r)
	return out

func _supply(qty: int, days: int, budget: int) -> Dictionary:
	return {"kind": "supply", "budget": budget, "good": "planks", "qty": qty, "days": days}

func test_l4c_post_validates_and_logs(t) -> void:
	var p := _new()
	var e = p[0]
	_api(t, e)
	var ct = e.contracts
	# The budget limit is the treasury plus what the bank would still lend the state (gov.debt_room), less what is
	# already promised.
	var room: int = e.ledger.bal(DE.ACC_GOV) + int(e.gov.debt_room())
	var bad := [{"kind": "road", "budget": 5000}, _supply(10, 3, 0), {"kind": "supply", "budget": 5000, "good": "gold", "qty": 5},
		{"kind": "supply", "budget": 5000, "good": "retail", "qty": 5}, _supply(0, 3, 5000),
		{"kind": "build", "budget": 5000, "bkind": "castle_of_dreams"}, _supply(10, 3, room + 1)]
	var refused := 0
	var why: Array = []
	for s in bad:
		if ct.post(s) == -1 and ct.last_error() != "":
			refused += 1
		else:
			why.append(s)
	t.check(refused == bad.size() and ct.items.is_empty(), "every bad spec is refused with a reason (%d/%d), accepted: %s" % [refused, bad.size(), why])
	var s0: int = e.news.seq()
	var cid: int = ct.post(_supply(10, 3, 50000))
	t.check(cid == 0 and ct.last_error() == "" and ct.items.size() == 1 and ct.committed() == 50000, "a valid contract is posted and committed")
	var r := _logged(e, s0, DE.NewsKind.CONTRACT_POSTED)
	t.check(r.size() == 1 and int(r[0].subject) == cid and int(r[0].a) == 50000 and int(r[0].b) == 0 and int(r[0].cause) == DE.Cause.PLAYER,
		"CONTRACT_POSTED: subject cid, a = budget, b = kind index, cause PLAYER")
	t.check(ct.post(_supply(10, 3, room - 50000)) == 1, "a budget above the treasury but within the bank's room is accepted: %s" % ct.last_error())
	t.check(ct.post(_supply(10, 3, 1)) == -1 and ct.last_error() != "", "nothing left once the room is committed")

func test_l4c_supply_bids_award_cheapest_deliver_pay(t) -> void:
	var p := _new()
	var e = p[0]
	_api(t, e)
	var ff = e.firms
	var busy := _firm(e, "sawmill", 2, 0)      # can make the order in time from its capacity: little idle capacity
	var idle := _firm(e, "sawmill", 1, 0)      # will hold the whole order in stock: all capacity idle
	var small := _firm(e, "sawmill", 1, 0)     # cannot make the order in time: no bid
	var qty: int = ff.capacity_day(small) * 3 + 1
	ff.inv_out[idle] = qty
	t.check(ff.capacity_day(busy) * 3 >= qty, "a level-2 mill can make %d units in 3 days (capacity %d/day)" % [qty, ff.capacity_day(busy)])
	var ct = e.contracts
	var cid: int = ct.post(_supply(qty, 3, 1000000000))
	var bs: Array = ct.bids(cid)
	var fids: Array = []
	for b in bs:
		fids.append(int(b.fid))
	t.check(fids == [busy, idle], "eligible producers bid, in fid order; the too-small mill does not: %s" % [bs])
	t.check(bs.size() == 2 and int(bs[1].price) < int(bs[0].price) and int(bs[1].days) == 1, "the idle firm bids cheaper and faster: %s" % [bs])
	var unit: int = ff.unit_cost(idle)
	t.check(bs.size() == 2 and int(bs[1].price) >= qty * unit and int(bs[1].price) <= qty * unit * (DE.BP + ct.MARGIN_MIN_BP + ct.MARGIN_SPREAD_BP) / DE.BP,
		"price = cost x (1 + a small margin when idle)")
	t.check(ct.award(cid, small) != "" and ct.award(99, idle) != "", "awarding a non-bidder or unknown contract is refused")
	ct.set_auto_award(true, "cheapest")
	var s0: int = e.news.seq()
	var g0: int = e.ledger.bal(DE.ACC_GOV)
	e.h = 23
	ct.day(0)
	var aw := _logged(e, s0, DE.NewsKind.CONTRACT_AWARDED)
	t.check(aw.size() == 1 and int(aw[0].a) == idle and int(aw[0].cause) == DE.Cause.POLICY, "auto-award to the cheapest bid: %s" % [aw])
	var price := int(ct.items[0].price)
	t.check(ct.backlog(idle) == qty, "backlog = units owed")
	e.h = 47
	ct.day(1)
	t.check(String(ct.items[0].state) == "done", "delivered in full the next day")
	t.check(e.ledger.flow(DE.Tag.CONTRACT_PAY, DE.PER_DAY) == price and g0 - e.ledger.bal(DE.ACC_GOV) == price, "paid the price (CONTRACT_PAY)")
	t.check(ff.inv_out[idle] == 0 and ct.backlog(idle) == 0, "the goods left the firm")
	var dn := _logged(e, s0, DE.NewsKind.CONTRACT_DONE)
	t.check(dn.size() == 1 and int(dn[0].b) == price and ct.rep_of(idle) == ct.REP_START + ct.REP_ON_TIME, "CONTRACT_DONE logged, reputation up")
	t.check(e.check_invariants().is_empty(), "invariants: %s" % [e.check_invariants()])

func test_l4c_best_value_prefers_reputation(t) -> void:
	var p := _new()
	var e = p[0]
	_api(t, e)
	var a := _firm(e, "sawmill", 1, 40)
	var b := _firm(e, "sawmill", 1, 40)
	var ct = e.contracts
	# Reputation is kept per founding serial (it follows the firm, not the reused fid slot).
	ct.rep[ct._rep_key(a, e.firms.serial_of(a))] = 1000
	ct.rep[ct._rep_key(b, e.firms.serial_of(b))] = 9000
	var cid: int = ct.post(_supply(40, 3, 10000000))
	var bs: Array = ct.bids(cid)
	t.check(bs.size() == 2 and int(bs[0].rep) == 1000 and int(bs[1].rep) == 9000, "bids carry reputation: %s" % [bs])
	ct.set_auto_award(true, "best_value")
	e.h = 23
	ct.day(0)
	t.check(int(ct.items[0].fid) == b, "best value picks the reliable firm (prices %d vs %d)" % [int(bs[0].price), int(bs[1].price)])

func test_l4c_late_fee_failure_and_retender(t) -> void:
	var p := _new()
	var e = p[0]
	_api(t, e)
	var fid := _firm(e, "sawmill", 1, 10)      # promises 10 + capacity x 2 >= 40, but has no workers: never makes more
	var other := _firm(e, "sawmill", 1, 0)
	e.ledger.transfer(DE.ACC_HH + DE.Cls.OWN, DE.ACC_FIRM + fid, 5000000, DE.Tag.EQUITY_IN, DE.Cause.NONE)
	var ct = e.contracts
	var cid: int = ct.post(_supply(40, 2, 10000000))
	var s0: int = e.news.seq()
	e.h = 23
	t.check(ct.award(cid, fid) == "", "Owen awards it by hand")
	var price := int(ct.items[0].price)
	for d in range(1, 8):
		e.h = d * 24 + 23
		ct.day(d)
	var it: Dictionary = ct.items[0]
	t.check(String(it.state) == "failed" and int(it.delivered) == 10, "late, then failed (10 of 40 delivered)")
	t.check(int(it.penalty) == 3 * F.mulbp(price, ct.LATE_FEE_BP) or int(it.penalty) == 4 * F.mulbp(price, ct.LATE_FEE_BP),
		"late fee %d a day for the late days: %d" % [F.mulbp(price, ct.LATE_FEE_BP), int(it.penalty)])
	t.check(e.ledger.flow(DE.Tag.CONTRACT_PENALTY, DE.PER_DAY) > 0 or int(it.penalty) > 0, "fees moved firm -> GOV")
	t.check(int(it.paid) == F.muldiv(price, 10, 40), "the delivered quarter was paid")
	var fl := _logged(e, s0, DE.NewsKind.CONTRACT_FAILED)
	t.check(fl.size() == 2 and int(fl[0].mag_bp) > 0 and int(fl[1].mag_bp) == 0 and int(fl[1].b) == int(it.penalty),
		"'running late' then 'failed' (b = fees): %s" % [fl])
	t.check(ct.rep_of(fid) == ct.REP_START - ct.REP_LATE - ct.REP_FAIL, "reputation fell")
	var re: Dictionary = ct.items[1] if ct.items.size() > 1 else {}
	t.check(not re.is_empty() and int(re.spec.qty) == 30 and int(re.spec.budget) == 10000000 - int(it.paid) and int(re.excl) == fid,
		"the rest is re-tendered with the unspent budget, failed firm excluded")
	var bidders: Array = []
	for b in ct.bids(int(re.get("cid", -1))):
		bidders.append(int(b.fid))
	t.check(not bidders.has(fid) and bidders.has(other), "the failed firm cannot bid again, the other mill does: %s" % [bidders])
	t.check(e.check_invariants().is_empty(), "invariants (firm never overdrawn by fees): %s" % [e.check_invariants()])

## Nobody bid: the news says why (b = NB_*) with a cause: nobody makes it / no capacity in time (SHORTAGE), or every
## offer was over the budget (what drives the cheapest offer's cost: wages or inputs).
func test_l4c_no_bids_say_why(t) -> void:
	var p := _new()
	var e = p[0]
	_api(t, e)
	var fid := _firm(e, "sawmill", 1, 0)
	var ct = e.contracts
	ct.set_auto_award(true, "cheapest")
	var none: int = ct.post({"kind": "supply", "budget": 10000000, "good": "iron", "qty": 10, "days": 3})
	var slow: int = ct.post(_supply(e.firms.capacity_day(fid) * 3 + 1, 3, 1000000000))
	var dear: int = ct.post(_supply(10, 3, 10 * int(e.firms.unit_cost(fid)) - 1))
	var s0: int = e.news.seq()
	e.h = 23
	ct.day(0)
	var why := {}
	for r in _logged(e, s0, DE.NewsKind.CONTRACT_FAILED):
		if int(r.a) == -1:
			why[int(r.subject)] = [int(r.b), int(r.cause), String(r.text)]
	var vc_cause: int = DE.Cause.WAGE_COST if int(e.firms.vc_lab[fid]) * 2 > int(e.firms.vc_mat[fid]) else DE.Cause.INPUT_COST
	t.check(why.size() == 3 and why[none][0] == ct.NB_NO_MAKER and why[none][1] == DE.Cause.SHORTAGE, "nobody makes iron: %s" % [why.get(none)])
	t.check(why.size() == 3 and why[slow][0] == ct.NB_NO_CAPACITY and why[slow][1] == DE.Cause.SHORTAGE, "the mill cannot make it in time: %s" % [why.get(slow)])
	t.check(why.size() == 3 and why[dear][0] == ct.NB_OVER_BUDGET and why[dear][1] == vc_cause, "the only offer is over the budget: %s" % [why.get(dear)])
	for c in [none, slow, dear]:
		t.check(String(ct.items[c].state) == "no_bids", "contract %d closed with no bids" % c)

## One hour of a contract build outside the facade: construction works (fills taken, the contractor's crew hands over
## constr, progress), then the market clears the materials bids.
func _build_hour(e, h: int) -> void:
	e.h = h
	e.construction.work_hour(h)
	e.market.clear_b2b_hour(h)

func test_l4c_build_contract_paid_on_progress(t) -> void:
	var p := _new()
	var e = p[0]
	_api(t, e)
	var fid := _firm(e, "builder", 1, 0)
	var ct = e.contracts
	var wh: int = e.construction.work_hours_for("sawmill", 1)
	var mats: Array = e.construction.materials_for("sawmill", 1)
	var mat_cost := 0
	for mt in mats:
		mat_cost += e.market.price(int(mt[0])) * int(mt[1])
	var cid: int = ct.post({"kind": "build", "budget": 100000000, "bkind": "sawmill", "cell": 5, "days": 6})
	var bs: Array = ct.bids(cid)
	t.check(bs.size() == 1 and int(bs[0].fid) == fid, "the builder bids (%d builder-hours, %d a day): %s" % [wh, e.firms.capacity_day(fid), bs])
	var cost: int = wh * int(e.firms.unit_cost(fid)) + mat_cost
	t.check(bs.size() == 1 and int(bs[0].price) >= cost and int(bs[0].price) <= cost * (DE.BP + ct.MARGIN_MAX_BP + ct.MARGIN_SPREAD_BP) / DE.BP,
		"bid = (builder-hours x unit cost + materials at market) x (1 + margin): %d vs cost %d" % [int(bs[0].price) if bs.size() > 0 else 0, cost])
	e.h = 23
	t.check(ct.award(cid, fid) == "", "awarded")
	var it: Dictionary = ct.items[0]
	var ps: Dictionary = e.construction.status(int(it.pid))
	t.check(int(ps.get("owner", -1)) == DE.ACC_GOV and String(ps.get("kind", "")) == "sawmill" and int(ps.get("cell", -1)) == 5
		and int(ps.get("contractor", -1)) == fid, "construction.post by the state for the right building, the builder assigned: %s" % [ps])
	t.check(ct.backlog(fid) == wh, "the builder owes the project's builder-hours (backlog %d of %d)" % [ct.backlog(fid), wh])
	var price := int(it.price)
	var adv := F.mulbp(price, ct.ADVANCE_BP)
	ct.day(0)
	t.check(int(it.paid) == adv, "advance paid at the first day end")
	# The builder's crew made its constr output (it keeps it back for the project); a merchant sells the materials.
	# (+1: construction.work_hour loses the fraction of a builder-hour it takes at the 10 % materials head-start cap.)
	e.firms.inv_out[fid] = wh + 1
	e.ledger.transfer(DE.ACC_HH + DE.Cls.OWN, DE.ACC_FIRM + fid, 5000000, DE.Tag.EQUITY_IN, DE.Cause.NONE)
	var seller: int = DE.ACC_FIRM + e.firms.create("shop", 0, DE.ACC_HH + DE.Cls.OWN)
	for mt in mats:
		e.market.supply_add(seller, int(mt[0]), int(mt[1]))
	for h in range(24, 24 + 16):
		_build_hour(e, h)
	e.h = 47
	ct.day(1)
	var part := int(it.delivered)
	t.check(part > 0 and part < wh and int(it.paid) == adv + F.muldiv(price - adv, part, wh),
		"paid pro rata to work done (%d of %d builder-hours, paid %d)" % [part, wh, int(it.paid)])
	var h := 48
	while h < 24 * 6 and String(e.construction.status(int(it.pid)).get("state", "")) != "done":
		_build_hour(e, h)
		h += 1
	e.h = (h / 24) * 24 + 23
	ct.day(h / 24)
	t.check(String(it.state) == "done" and int(it.paid) == price, "finished and paid in full (state %s, day %d, paid %d of %d)" % [String(it.state), h / 24, int(it.paid), price])
	t.check(ct.backlog(fid) == 0 and ct.rep_of(fid) == ct.REP_START + ct.REP_ON_TIME, "nothing owed, on time: reputation up")
	t.check(e.check_invariants().is_empty(), "invariants: %s" % [e.check_invariants()])

func test_l4c_state_tender_hands_off(t) -> void:
	var p := _new()
	var e = p[0]
	_api(t, e)
	var host = p[1]
	var a := _firm(e, "sawmill", 1, 500)
	var b := _firm(e, "sawmill", 1, 0)
	var r := Defs.RES_IDS.find("planks")
	var g := DE.good("planks")
	for i in 24:
		e.hour(host)
	var s0: int = e.news.seq()
	e.market.withdraw(DE.ACC_GOV, g, 1000000)
	host.colony.stock[r] = 10
	e.apply_command(CE.set_reserve(0, "planks", 100), host)
	# Posted at the next day end, awarded the day after, due TENDER_DAYS later; real mills make the units with the
	# workers they hire. A producing mill consigns its output to the market (keeping back only its contract backlog),
	# so the contractor must be able to hand over units it has on offer: firms.deliver draws on the firm's own market
	# offer when inv_out is short (L3).
	for i in 6 * 24:
		e.hour(host)
	var po := _logged(e, s0, DE.NewsKind.CONTRACT_POSTED)
	var aw := _logged(e, s0, DE.NewsKind.CONTRACT_AWARDED)
	var dn := _logged(e, s0, DE.NewsKind.CONTRACT_DONE)
	t.check(po.size() == 1 and int(po[0].cause) == DE.Cause.SHORTAGE and int(po[0].a) > 0, "the state office posted one tender: %s" % [po])
	var it: Dictionary = e.contracts.items[0] if not e.contracts.items.is_empty() else {}
	var cheapest := -1
	var low := 1 << 60
	for bd in it.get("bids", []):
		if int(bd.price) < low:
			low = int(bd.price)
			cheapest = int(bd.fid)
	t.check(aw.size() == 1 and int(aw[0].a) == cheapest and cheapest in [a, b] and int(aw[0].cause) == DE.Cause.POLICY,
		"auto-awarded to the cheapest bid: %s, bids %s" % [aw, it.get("bids", [])])
	t.check(dn.size() == 1 and String(it.get("state", "")) == "done" and not bool(it.get("late", true)) and host.colony.econ_stock(r) >= 100,
		"delivered on time into colony storage: stock %d, %s" % [host.colony.econ_stock(r), dn])
	t.check(int(it.get("paid", 0)) == int(it.get("price", -1)) and int(it.get("price", 0)) <= int(po[0].a if po.size() > 0 else 0),
		"paid the price, within the tender budget")
	t.check(e.contracts.state_pending(g) == 0 and e.check_invariants().is_empty(), "nothing pending; invariants: %s" % [e.check_invariants()])

func test_l4c_real_firms_supply_needs_l3(t) -> void:
	var p := _new()
	var e = p[0]
	_api(t, e)
	var fid := _firm(e, "sawmill", 1, 100)
	var ct = e.contracts
	ct.set_auto_award(true, "cheapest")
	var cid: int = ct.post(_supply(20, 3, 10000000))
	t.check(ct.bids(cid).size() == 1, "a real firm with stock bids")
	e.h = 23
	ct.day(0)
	e.h = 47
	ct.day(1)
	t.check(String(ct.items[0].state) == "done" and e.firms.inv_out[fid] == 80, "firms.deliver hands over the units: delivered and done, state %s" % String(ct.items[0].state))
