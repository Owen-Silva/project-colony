extends RefCounted
## Economy lane L4, government contracts: posting and its refusals, deterministic bids (margin falls with idle
## capacity, delivery-capacity check), award by Owen / cheapest / best value (reputation), delivery with pro-rata pay,
## late fees, failure and re-tender, build contracts paid on construction progress, backlog, and the state office's
## hands-off tender (posted, bid, awarded, delivered into colony storage). FakeFirms stands in for L3's capacity_day /
## deliver (deliver takes from inv_out, as the IFACE says); test_l4c_real_firms_* uses the real firms module (needs L3).

const DE = preload("res://sim/econ/defs_econ.gd")
const F = preload("res://sim/econ/fixed.gd")
const CE = preload("res://sim/econ/commands_econ.gd")
const Econ = preload("res://sim/econ/econ.gd")
const Host = preload("res://sim/econ/host_stub.gd")
const Defs = preload("res://sim/defs.gd")

class FakeFirms extends "res://sim/econ/firms.gd":
	var cap := PackedInt64Array()
	func set_cap(fid: int, c: int) -> void:
		while cap.size() <= fid:
			cap.append(0)
		cap[fid] = c
	func capacity_day(fid: int) -> int:
		return cap[fid] if fid >= 0 and fid < cap.size() else 0
	func deliver(fid: int, qty: int) -> int:
		var x: int = mini(qty, inv_out[fid])
		inv_out[fid] -= x
		return x

func _new(seed: int = 7, pop: int = 2000) -> Array:
	var host = Host.new(seed, pop)
	var e = Econ.new()
	e.debug_checks = true
	e.charter(host.colony.econ_charter_input(), 0)
	return [e, host]

## Fails cleanly (instead of a script error the runner would count as a pass) on the L1 stubs.
func _api(t, e) -> void:
	t.check(e.contracts.has_method("rep_of") and e.contracts.has_method("owed_total"), "L4 API present (the stub lacks it)")

func _fake(e) -> FakeFirms:
	var f := FakeFirms.new()
	var old = e.firms
	f.bind(e)
	f.reset()
	var i: int = e._mods.find(old)
	if i >= 0:
		e._mods[i] = f
	e.firms = f
	return f

func _mill(e, ff, stock: int, c: int) -> int:
	var fid: int = ff.create("sawmill", 0, DE.ACC_HH + DE.Cls.OWN)
	ff.activate(fid, 1)
	ff.inv_out[fid] = stock
	ff.set_cap(fid, c)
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
	var bad := [{"kind": "road", "budget": 5000}, _supply(10, 3, 0), {"kind": "supply", "budget": 5000, "good": "gold", "qty": 5},
		{"kind": "supply", "budget": 5000, "good": "retail", "qty": 5}, _supply(0, 3, 5000),
		{"kind": "build", "budget": 5000, "bkind": "castle_of_dreams"}, _supply(10, 3, e.ledger.bal(DE.ACC_GOV) + 1)]
	var refused := 0
	for s in bad:
		if ct.post(s) == -1 and ct.last_error() != "":
			refused += 1
	t.check(refused == bad.size() and ct.items.is_empty(), "every bad spec is refused with a reason (%d/%d)" % [refused, bad.size()])
	var s0: int = e.news.seq()
	var cid: int = ct.post(_supply(10, 3, 50000))
	t.check(cid == 0 and ct.last_error() == "" and ct.items.size() == 1 and ct.committed() == 50000, "a valid contract is posted and committed")
	var r := _logged(e, s0, DE.NewsKind.CONTRACT_POSTED)
	t.check(r.size() == 1 and int(r[0].subject) == cid and int(r[0].a) == 50000 and int(r[0].b) == 0 and int(r[0].cause) == DE.Cause.PLAYER,
		"CONTRACT_POSTED: subject cid, a = budget, b = kind index, cause PLAYER")

func test_l4c_supply_bids_award_cheapest_deliver_pay(t) -> void:
	var p := _new()
	var e = p[0]
	_api(t, e)
	var ff := _fake(e)
	var busy := _mill(e, ff, 0, 20)       # can make 60 in 3 days but has no stock: little idle capacity
	var idle := _mill(e, ff, 40, 20)      # holds the whole order in stock: all capacity idle
	var small := _mill(e, ff, 0, 5)       # cannot deliver 40 in 3 days: no bid
	var ct = e.contracts
	var cid: int = ct.post(_supply(40, 3, 10000000))
	var bs: Array = ct.bids(cid)
	var fids: Array = []
	for b in bs:
		fids.append(int(b.fid))
	t.check(fids == [busy, idle], "eligible producers bid, in fid order; the too-small mill does not: %s" % [bs])
	t.check(bs.size() == 2 and int(bs[1].price) < int(bs[0].price) and int(bs[1].days) == 1, "the idle firm bids cheaper and faster: %s" % [bs])
	var unit: int = ff.unit_cost(idle)
	t.check(bs.size() == 2 and int(bs[1].price) >= 40 * unit and int(bs[1].price) <= 40 * unit * (DE.BP + ct.MARGIN_MIN_BP + ct.MARGIN_SPREAD_BP) / DE.BP,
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
	t.check(ct.backlog(idle) == 40, "backlog = units owed")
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
	var ff := _fake(e)
	var a := _mill(e, ff, 40, 20)
	var b := _mill(e, ff, 40, 20)
	var ct = e.contracts
	ct.rep[ct._rep_key(a, -1)] = 1000
	ct.rep[ct._rep_key(b, -1)] = 9000
	var cid: int = ct.post(_supply(40, 3, 10000000))
	var bs: Array = ct.bids(cid)
	t.check(bs.size() == 2 and int(bs[0].rep) == 1000 and int(bs[1].rep) == 9000, "bids carry reputation")
	ct.set_auto_award(true, "best_value")
	e.h = 23
	ct.day(0)
	t.check(int(ct.items[0].fid) == b, "best value picks the reliable firm (prices %d vs %d)" % [int(bs[0].price), int(bs[1].price)])

func test_l4c_late_fee_failure_and_retender(t) -> void:
	var p := _new()
	var e = p[0]
	_api(t, e)
	var ff := _fake(e)
	var fid := _mill(e, ff, 10, 15)       # promises 10 + 15 x 3 = 55 >= 40, but this stand-in never produces more
	var other := _mill(e, ff, 0, 30)
	e.ledger.transfer(DE.ACC_HH + DE.Cls.OWN, DE.ACC_FIRM + fid, 5000000, DE.Tag.EQUITY_IN, DE.Cause.NONE)
	var ct = e.contracts
	var cid: int = ct.post(_supply(40, 2, 10000000))
	var s0: int = e.news.seq()
	e.h = 23
	t.check(ct.award(cid, fid) == "", "Owen awards it by hand")
	var price := int(ct.items[0].price)
	var fees := 0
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
	t.check(not bidders.has(fid), "the failed firm cannot bid again: %s" % [bidders])
	t.check(e.check_invariants().is_empty(), "invariants (firm never overdrawn by fees): %s" % [e.check_invariants()])

func test_l4c_build_contract_paid_on_progress(t) -> void:
	var p := _new()
	var e = p[0]
	_api(t, e)
	var ff := _fake(e)
	var fid: int = ff.create("builder", 0, DE.ACC_HH + DE.Cls.OWN)
	ff.activate(fid, 1)
	ff.set_cap(fid, 20)
	var ct = e.contracts
	var cid: int = ct.post({"kind": "build", "budget": 100000000, "bkind": "sawmill", "cell": 5, "days": 6})
	var bs: Array = ct.bids(cid)
	t.check(bs.size() == 1 and int(bs[0].fid) == fid, "the builder bids: %s" % [bs])
	e.h = 23
	t.check(ct.award(cid, fid) == "", "awarded")
	var it: Dictionary = ct.items[0]
	var ps: Dictionary = e.construction.status(int(it.pid))
	t.check(int(ps.get("owner", -1)) == DE.ACC_GOV and String(ps.get("kind", "")) == "sawmill" and int(ps.get("cell", -1)) == 5,
		"construction.post by the state for the right building: %s" % [ps])
	var price := int(it.price)
	ct.day(0)
	t.check(int(it.paid) == F.mulbp(price, ct.ADVANCE_BP), "advance paid at the first day end")
	var wh := int(ps.work_h)
	e.construction.projects[0].done_h = wh / 2           # progress (L3's construction.work_hour drives this for real)
	e.h = 47
	ct.day(1)
	var adv := F.mulbp(price, ct.ADVANCE_BP)
	t.check(int(it.paid) == adv + F.muldiv(price - adv, wh / 2, wh), "paid pro rata to work done")
	e.construction.projects[0].done_h = wh
	e.h = 71
	ct.day(2)
	t.check(String(it.state) == "done" and int(it.paid) == price, "finished and paid in full")

func test_l4c_state_tender_hands_off(t) -> void:
	var p := _new()
	var e = p[0]
	_api(t, e)
	var host = p[1]
	var ff := _fake(e)
	var a := _mill(e, ff, 500, 50)
	var b := _mill(e, ff, 0, 50)
	var r := Defs.RES_IDS.find("planks")
	var g := DE.good("planks")
	var s0: int = e.news.seq()
	for i in 24:
		e.hour(host)
	e.market.withdraw(DE.ACC_GOV, g, 1000000)
	host.colony.stock[r] = 10
	e.apply_command(CE.set_reserve(0, "planks", 100), host)
	for i in 3 * 24:
		e.hour(host)
	var po := _logged(e, s0, DE.NewsKind.CONTRACT_POSTED)
	var aw := _logged(e, s0, DE.NewsKind.CONTRACT_AWARDED)
	var dn := _logged(e, s0, DE.NewsKind.CONTRACT_DONE)
	t.check(po.size() == 1 and int(po[0].cause) == DE.Cause.SHORTAGE, "the state office posted one tender: %s" % [po])
	t.check(aw.size() == 1 and int(aw[0].a) == a and int(aw[0].cause) == DE.Cause.POLICY, "auto-awarded to the cheapest (the mill with stock): %s" % [aw])
	t.check(dn.size() == 1 and host.colony.econ_stock(r) >= 100, "delivered into colony storage: stock %d" % host.colony.econ_stock(r))
	t.check(e.contracts.state_pending(g) == 0 and e.check_invariants().is_empty(), "nothing pending; invariants: %s" % [e.check_invariants()])

func test_l4c_real_firms_supply_needs_l3(t) -> void:
	var p := _new()
	var e = p[0]
	_api(t, e)
	var fid: int = e.firms.create("sawmill", 0, DE.ACC_HH + DE.Cls.OWN)
	e.firms.activate(fid, 1)
	e.firms.inv_out[fid] = 100
	var ct = e.contracts
	ct.set_auto_award(true, "cheapest")
	var cid: int = ct.post(_supply(20, 3, 10000000))
	t.check(ct.bids(cid).size() == 1, "a real firm with stock bids")
	e.h = 23
	ct.day(0)
	e.h = 47
	ct.day(1)
	t.check(String(ct.items[0].state) == "done", "needs L3 (firms.deliver): delivered and done, state %s" % String(ct.items[0].state))
