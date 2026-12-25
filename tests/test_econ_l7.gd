extends RefCounted
## L7 officials (sim/econ/officials.gd, ECON_CONTRACT 11): shortlists, hire/fire and lever ownership, rule-driven
## decisions with their causes, salaries, bounded corruption that is conserved, traceable and can be caught, saves.

const DE = preload("res://sim/econ/defs_econ.gd")
const F = preload("res://sim/econ/fixed.gd")
const CE = preload("res://sim/econ/commands_econ.gd")
const Econ = preload("res://sim/econ/econ.gd")
const Host = preload("res://sim/econ/host_stub.gd")
const Defs = preload("res://sim/defs.gd")

const GOVERNOR := 0
const FINANCE := 1
const WORKS := 2

func _new_econ(seed: int = 7, pop: int = 2000):
	var host = Host.new(seed, pop)
	var e = Econ.new()
	e.debug_checks = true
	e.charter(host.colony.econ_charter_input(), 0)
	return [e, host]

func _names(list: Array) -> Array:
	var out: Array = []
	for c in list:
		out.append([int(c.cand), String(c.name), int(c.skill), String(c.style), int(c.salary)])
	return out

## Hire then fire the first candidate to bring a fresh shortlist (each hire and each fire refreshes it).
func _advance(e, host, role_id: String) -> void:
	var list: Array = e.officials.candidates(DE.ROLE_IDS.find(role_id))
	e.apply_command(CE.hire_official(0, role_id, int(list[0].cand)), host)
	e.apply_command(CE.fire_official(0, role_id), host)

## Hire the first shortlisted candidate whose hidden propensity passes want (min..max), refreshing up to 60 times.
func _hire_where(e, host, role_id: String, pmin: int, pmax: int) -> int:
	var r := DE.ROLE_IDS.find(role_id)
	for _k in 60:
		for c in e.officials.candidates(r):
			var p: int = int(e.officials.traits(r, int(c.cand)).propensity)
			if p >= pmin and p <= pmax:
				if e.apply_command(CE.hire_official(0, role_id, int(c.cand)), host) == "":
					return int(c.cand)
				return -1
		_advance(e, host, role_id)
	return -1

## Quarter q ends, then review round q + 1: six day ends on which every minister reviews once (one review a day).
func _quarter(e, q: int) -> void:
	e.officials.quarter(q)
	for k in 6:
		_oday(e, (q + 1) * 6 + k)

## One day end of the officials plus its queued lever moves (the facade applies those one an hour, officials.hour in
## slot 4; these tests check a day's decisions at once).
func _oday(e, d: int) -> void:
	e.officials.day(d)
	e.officials.flush()

func _decisions(e, role: int, from_seq: int) -> Array:
	var out: Array = []
	for n in e.news.since(from_seq):
		if int(n.kind) == DE.NewsKind.OFFICIAL_DECISION and int(n.subject) == role and int(n.cause) != DE.Cause.OFFICIAL:
			out.append(n)
	return out

# --- Shortlists ---------------------------------------------------------------------------------------------------

func test_l7_candidates_deterministic_and_refreshed(t) -> void:
	var a = _new_econ(11)[0]
	var b = _new_econ(11)[0]
	var c = _new_econ(12)[0]
	var la: Array = a.officials.candidates(GOVERNOR)
	t.check(la.size() == DE.CANDIDATES_PER_ROLE, "shortlist has %d candidates: %d" % [DE.CANDIDATES_PER_ROLE, la.size()])
	if la.size() != DE.CANDIDATES_PER_ROLE:
		return
	t.check(_names(la) == _names(b.officials.candidates(GOVERNOR)), "same seed, same shortlist")
	t.check(_names(la) != _names(c.officials.candidates(GOVERNOR)), "another seed, another shortlist")
	t.check(_names(la) != _names(a.officials.candidates(FINANCE)), "each role has its own shortlist")
	for x in la:
		t.check(String(x.name).length() > 3 and int(x.skill) > 0 and int(x.salary) > 0 and String(x.style) != "",
			"candidate has name, skill, style, salary: %s" % [x])
	# better ones cost more
	var by_skill := la.duplicate()
	by_skill.sort_custom(func(p, q): return int(p.skill) < int(q.skill))
	t.check(int(by_skill[0].salary) <= int(by_skill[by_skill.size() - 1].salary), "salary rises with skill")
	var host = _new_econ(11)[1]
	var first := _names(la)
	t.check(a.apply_command(CE.hire_official(0, "governor", int(la[1].cand)), host) == "", "hire from the shortlist")
	var after_hire := _names(a.officials.candidates(GOVERNOR))
	t.check(after_hire != first, "fresh shortlist after a hire")
	t.check(a.apply_command(CE.fire_official(0, "governor"), host) == "", "fire")
	t.check(_names(a.officials.candidates(GOVERNOR)) != after_hire, "fresh shortlist after a fire")
	t.check(a.apply_command(CE.hire_official(0, "governor", int(la[0].cand)), host) != "", "an old shortlist candidate is refused")
	t.check(a.apply_command(CE.hire_official(0, "defence", 0), host) != "", "a later-stage role is refused")

# --- Lever ownership ----------------------------------------------------------------------------------------------

func test_l7_hire_refuses_player_fire_returns_control(t) -> void:
	var r: Array = _new_econ(5)
	var e = r[0]
	var host = r[1]
	var cand := int(e.officials.candidates(GOVERNOR)[0].cand) if e.officials.candidates(GOVERNOR).size() > 0 else 0
	var seq0: int = e.news.seq()
	t.check(e.apply_command(CE.hire_official(0, "governor", cand), host) == "", "governor hired")
	t.check(e.officials.filled(GOVERNOR) and e.officials.official_name(GOVERNOR) != "", "role filled with a named official")
	var own: Dictionary = e.lever_owner(CE.set_rate(0, 900))
	t.check(own.get("role_id", "") == "governor" and String(own.get("official", "")) == e.officials.official_name(GOVERNOR)
		and String(own.get("reason", "")) != "", "structured refusal names role and official: %s" % [own])
	t.check(e.apply_command(CE.set_rate(0, 900), host) == "" and e.bank.rate_bp() == 900, "the player overrules the governor")
	t.check(e.officials.filled(GOVERNOR) and e.refusals.is_empty(), "the governor stays on; nothing refused")
	t.check(e.officials.is_held(GOVERNOR, "rate") and bool(e.lever_owner(CE.set_rate(0, 800)).get("held", false)), "the rate is now held by the player")
	var other := CE.set_rate(0, 700)
	other["by"] = GOVERNOR + 1
	t.check(e.apply_command(other, host) != "" and e.refusals.size() == 1 and int(e.refusals[0].role) == GOVERNOR, "another official is still refused")
	t.check(e.lever_owner(CE.set_tax(0, "sales", -1, 100)).is_empty(), "other levers stay with the player")
	t.check(e.apply_command(CE.fire_official(0, "governor"), host) == "", "fired")
	t.check(not e.officials.filled(GOVERNOR) and e.lever_owner(CE.set_rate(0, 900)).is_empty(), "control back at once")
	t.check(e.apply_command(CE.set_rate(0, 950), host) == "" and e.bank.rate_bp() == 950, "player pulls the lever again")
	t.check(not e.officials.is_held(GOVERNOR, "rate"), "a fired official leaves no holds behind")
	var kinds: Array = []
	for n in e.news.since(seq0):
		kinds.append(int(n.kind))
	t.check(kinds.has(DE.NewsKind.OFFICIAL_HIRED) and kinds.has(DE.NewsKind.OFFICIAL_FIRED) and kinds.has(DE.NewsKind.OFFICIAL_OVERRULED), "hire, overrule and fire in the news")
	# goods-narrowed role: the food minister owns food reserves only
	var food := DE.ROLE_IDS.find("food")
	t.check(e.apply_command(CE.hire_official(0, "food", int(e.officials.candidates(food)[0].cand)), host) == "", "food minister hired")
	t.check(not e.lever_owner(CE.set_reserve(0, "wheat", 10)).is_empty(), "food reserve owned by the food minister")
	t.check(e.lever_owner(CE.set_reserve(0, "logs", 10)).is_empty(), "logs reserve stays with the player")
	t.check(e.apply_command(CE.fire_official(0, "governor"), host) != "", "firing a vacant role is refused")

# --- Decisions ----------------------------------------------------------------------------------------------------

func _governor_case(t, infl: int, unemployed_bp: int, want_up: bool, want_cause: int) -> void:
	var r: Array = _new_econ(21)
	var e = r[0]
	var host = r[1]
	e.stats.ind[DE.Ind.INFL_BP] = infl
	for c in DE.WORK_CLS:
		e.households.emp_c[c] = e.households.lf_c[c] - F.mulbp(e.households.lf_c[c], unemployed_bp)
	var cand: int = int(e.officials.candidates(GOVERNOR)[0].cand) if e.officials.candidates(GOVERNOR).size() > 0 else 0
	t.check(e.apply_command(CE.hire_official(0, "governor", cand), host) == "", "governor hired")
	var rate0: int = e.bank.rate_bp()
	var seq0: int = e.news.seq()
	for d in 3:
		_oday(e, d)
	e.officials.quarter(0)
	var rate1: int = e.bank.rate_bp()
	t.check((rate1 > rate0) if want_up else (rate1 < rate0), "infl %d u %d: rate %d -> %d (%s)" % [infl, unemployed_bp, rate0, rate1, "up" if want_up else "down"])
	var dec := _decisions(e, GOVERNOR, seq0)
	var found := false
	for n in dec:
		if int(n.a) == CE.TYPES.find("econ_set_rate") and int(n.cause) == want_cause and int(n.b) == rate1:
			found = true
	t.check(found, "rate decision logged with its cause %s: %s" % [DE.CAUSE_IDS[want_cause], dec])
	var snap: Dictionary = e.snapshot().officials
	var o: Dictionary = snap.roles[GOVERNOR].official
	t.check(o.get("record", []).size() > 0 and o.get("why", []).size() > 0, "record and why in the snapshot")

func test_l7_governor_rate_follows_inflation_and_unemployment(t) -> void:
	_governor_case(t, 1200, 400, true, DE.Cause.DEMAND_UP)
	_governor_case(t, 0, 2500, false, DE.Cause.DEMAND_DOWN)

func test_l7_finance_minister_moves_taxes(t) -> void:
	for deficit in [true, false]:
		var r: Array = _new_econ(31)
		var e = r[0]
		var host = r[1]
		var cand: int = int(e.officials.candidates(FINANCE)[0].cand) if e.officials.candidates(FINANCE).size() > 0 else 0
		t.check(e.apply_command(CE.hire_official(0, "finance", cand), host) == "", "finance minister hired")
		var amt: int = maxi(1000000, e.ledger.bal(DE.ACC_GOV) / 4)
		if deficit:
			e.ledger.transfer(DE.ACC_GOV, DE.ACC_HH + DE.Cls.LAB, amt, DE.Tag.WAGE_PUBLIC, DE.Cause.NONE)
		else:
			e.ledger.transfer(DE.ACC_HH + DE.Cls.OWN, DE.ACC_GOV, amt, DE.Tag.TAX_INCOME, DE.Cause.TAX)
		var s0: int = e.gov.tax_bp("sales", -1)
		var seq0: int = e.news.seq()
		_quarter(e, 0)
		var s1: int = e.gov.tax_bp("sales", -1)
		t.check((s1 > s0) if deficit else (s1 < s0), "%s: sales tax %d -> %d" % ["deficit" if deficit else "surplus", s0, s1])
		var want := DE.Cause.GOV_SPEND if deficit else DE.Cause.TAX
		var ok := false
		for n in _decisions(e, FINANCE, seq0):
			ok = ok or int(n.cause) == want
		t.check(ok, "tax decision logged with cause %s" % DE.CAUSE_IDS[want])

# --- Money ----------------------------------------------------------------------------------------------------------

func test_l7_salaries_conserve_and_unpaid_is_said(t) -> void:
	var r: Array = _new_econ(41)
	var e = r[0]
	var host = r[1]
	var c0: Dictionary = e.officials.candidates(GOVERNOR)[0] if e.officials.candidates(GOVERNOR).size() > 0 else {"cand": 0, "salary": 0}
	t.check(e.apply_command(CE.hire_official(0, "governor", int(c0.cand)), host) == "", "hired")
	var acct := DE.ACC_OFFICIAL + GOVERNOR
	var g0: int = e.ledger.bal(DE.ACC_GOV)
	var o0: int = e.ledger.bal(acct)
	var m0: int = e.ledger.money_supply()
	_oday(e, 0)
	t.check(int(c0.salary) > 0 and e.ledger.bal(acct) - o0 == int(c0.salary) and g0 - e.ledger.bal(DE.ACC_GOV) == int(c0.salary),
		"salary %d moved GOV -> official" % int(c0.salary))
	t.check(e.ledger.money_supply() == m0 and e.check_invariants().is_empty(), "money conserved: %s" % [e.check_invariants()])
	# run the real schedule for a few days: invariants hold every hour
	for _h in 24 * 4:
		e.hour(host)
	t.check(e.inv_fail == 0, "no invariant failure over 4 days: %s" % e.inv_first)
	# treasury empty: the salary is not paid and the official says so
	e.ledger.transfer(DE.ACC_GOV, DE.ACC_HH + DE.Cls.LAB, maxi(0, e.ledger.bal(DE.ACC_GOV)), DE.Tag.MISC, DE.Cause.NONE)
	var o1: int = e.ledger.bal(acct)
	_oday(e, 10)
	var o: Dictionary = e.officials.snapshot_part().roles[GOVERNOR].official
	t.check(e.ledger.bal(acct) <= o1 and int(o.get("unpaid_days", 0)) >= 1, "unpaid salary counted: %s" % [o.get("unpaid_days", -1)])
	var said := false
	for w in o.get("why", []):
		said = said or String(w).to_lower().contains("unpaid")
	t.check(said, "why says the salary is unpaid: %s" % [o.get("why", [])])

## A real sawmill (L3 firms): active, planks in stock, cash from its owners. It bids on planks tenders (L4 contracts).
func _mill(e, cell: int, stock: int) -> int:
	var fid: int = e.firms.create("sawmill", cell, DE.ACC_HH + DE.Cls.OWN)
	e.firms.activate(fid, 1)
	e.firms.inv_out[fid] = stock
	e.ledger.transfer(DE.ACC_HH + DE.Cls.OWN, e.ledger.firm_acct(fid), 5000000, DE.Tag.EQUITY_IN, DE.Cause.NONE)
	return fid

func _item(e, cid: int) -> Dictionary:
	for it in e.contracts.items:
		if int(it.cid) == cid:
			return it
	return {}

## Hire the first shortlisted candidate for which ok(traits) holds, refreshing the shortlist up to 60 times.
func _hire_if(e, host, role_id: String, ok: Callable) -> int:
	var r := DE.ROLE_IDS.find(role_id)
	for _k in 60:
		for c in e.officials.candidates(r):
			if ok.call(e.officials.traits(r, int(c.cand))):
				return int(c.cand) if e.apply_command(CE.hire_official(0, role_id, int(c.cand)), host) == "" else -1
		_advance(e, host, role_id)
	return -1

func _works_case(t, corrupt: bool) -> void:
	var r: Array = _new_econ(51)
	var e = r[0]
	var host = r[1]
	var f1 := _mill(e, 1, 4000)
	var f2 := _mill(e, 2, 4000)
	var budget: int = e.ledger.bal(DE.ACC_GOV) / 10
	var cids: Array = []
	for _k in 3:   # a pattern: three tenders the same week, posted by the player on the real contracts module
		var c: int = e.contracts.post({"kind": "supply", "budget": budget, "good": "planks", "qty": 1000, "days": 6})
		t.check(c >= 0, "tender posted: %s" % e.contracts.last_error())
		if c < 0:
			return
		cids.append(c)
	var bids0: Array = e.contracts.bids(int(cids[0]))
	t.check(bids0.size() == 2, "both real sawmills bid: %s" % [bids0])
	if bids0.size() != 2:
		return
	var cheapest: Dictionary = bids0[0]
	for b in bids0:
		if int(b.price) < int(cheapest.price) or (int(b.price) == int(cheapest.price) and int(b.fid) < int(cheapest.fid)):
			cheapest = b
	var cand := _hire_where(e, host, "works", 60, 100) if corrupt else _hire_where(e, host, "works", 0, 0)
	t.check(cand >= 0, "found a %s works minister" % ("corrupt" if corrupt else "honest"))
	if cand < 0:
		return
	var m0: int = e.ledger.money_supply()
	var acct := DE.ACC_OFFICIAL + WORKS
	var firms0: int = e.ledger.bal(e.ledger.firm_acct(f1)) + e.ledger.bal(e.ledger.firm_acct(f2))
	var seq0: int = e.news.seq()
	for d in 4:
		_oday(e, d)
	var item := _item(e, int(cids[0]))
	t.check(String(item.state) == "awarded", "contract awarded by the minister: %s" % [item.state])
	var awards := 0
	for n in _decisions(e, WORKS, seq0):
		if int(n.a) == CE.TYPES.find("econ_award") and int(n.cause) == DE.Cause.CONTRACT:
			awards += 1
	t.check(awards == 3, "three awards logged with cause CONTRACT: %d" % awards)
	var skims: Array = e.officials.skims(WORKS)
	var skim := 0
	for s in skims:
		skim += int(s[2])
	var firms1: int = e.ledger.bal(e.ledger.firm_acct(f1)) + e.ledger.bal(e.ledger.firm_acct(f2))
	t.check(e.ledger.money_supply() == m0 and e.check_invariants().is_empty(), "money conserved")
	if corrupt:
		t.check(skim > 0 and firms0 - firms1 == skim, "kickback %d taken from the winning firms (firms down %d)" % [skim, firms0 - firms1])
		t.check(skims.size() > 0 and int(skims[0][1]) == e.ledger.firm_acct(int(item.fid)), "traceable: skim from the awarded firm's account")
		t.check(e.ledger.flow(DE.Tag.CORRUPTION, DE.PER_DAY) == skim, "ledger CORRUPTION flow == skim")
		# investigation: found, seized, fired
		var held: int = e.ledger.bal(acct)
		var g1: int = e.ledger.bal(DE.ACC_GOV)
		var seq1: int = e.news.seq()
		t.check(e.apply_command(CE.investigate(0, "works"), host) == "", "investigation runs")
		var caught := {}
		var inv := {}
		for n in e.news.since(seq1):
			if int(n.kind) == DE.NewsKind.OFFICIAL_CAUGHT:
				caught = n
			if int(n.kind) == DE.NewsKind.INVESTIGATION:
				inv = n
		t.check(not inv.is_empty() and int(inv.b) == 1, "evidence found: %s" % [inv])
		t.check(not caught.is_empty() and int(caught.a) == mini(skim, held) and int(caught.b) == skim, "caught: seized %s of %d" % [caught, skim])
		t.check(e.ledger.flow(DE.Tag.SEIZURE, DE.PER_DAY) == mini(skim, held) and e.ledger.bal(DE.ACC_GOV) >= g1 + mini(skim, held), "SEIZURE back to GOV")
		t.check(not e.officials.filled(WORKS), "caught minister is fired")
		t.check(e.ledger.money_supply() == m0 and e.check_invariants().is_empty(), "money conserved after seizure")
	else:
		t.check(skim == 0 and e.ledger.flow(DE.Tag.CORRUPTION, DE.PER_DAY) == 0 and firms1 == firms0, "an honest minister never skims")
		t.check(int(item.fid) == int(cheapest.fid), "honest award to the cheapest bid (fid %d)" % int(cheapest.fid))
		var seq1: int = e.news.seq()
		t.check(e.apply_command(CE.investigate(0, "works"), host) == "", "investigation runs")
		var cleared := false
		for n in e.news.since(seq1):
			cleared = cleared or (int(n.kind) == DE.NewsKind.INVESTIGATION and int(n.b) == 0)
		t.check(cleared and e.officials.filled(WORKS), "honest minister cleared and kept")

func test_l7_corrupt_works_minister_skims_and_is_caught(t) -> void:
	_works_case(t, true)

func test_l7_honest_works_minister_never_skims(t) -> void:
	_works_case(t, false)

## CPU guard: at most DEC_PER_DAY lever moves a day end; the rest are decided the next day, none lost.
func test_l7_day_end_moves_capped(t) -> void:
	var r: Array = _new_econ(57)
	var e = r[0]
	var host = r[1]
	_mill(e, 1, 9000)
	_mill(e, 2, 9000)
	var cids: Array = []
	for _k in 4:
		cids.append(e.contracts.post({"kind": "supply", "budget": e.ledger.bal(DE.ACC_GOV) / 10, "good": "planks", "qty": 500, "days": 6}))
	t.check(_hire_where(e, host, "works", 0, 0) >= 0, "honest works minister hired")
	var cap: int = e.officials.DEC_PER_DAY
	var per_day: Array = []
	for d in 3:
		var seq0: int = e.news.seq()
		_oday(e, d)
		per_day.append(_decisions(e, WORKS, seq0).size())
	t.check(per_day == [0, cap, mini(cap, 4 - cap)], "awards per day %s (cap %d)" % [per_day, cap])
	var all_awarded := true
	for c in cids:
		all_awarded = all_awarded and String(_item(e, int(c)).state) == "awarded"
	t.check(all_awarded, "every tender awarded in the end")

## A day end's moves queue and go through one an hour (officials.hour, slot 4: no tick carries a day's moves): each
## keeps its decision day, the queue survives a save, and a fired minister's queued moves are dropped.
func test_l7_moves_queue_one_an_hour(t) -> void:
	var r: Array = _new_econ(57)
	var e = r[0]
	var host = r[1]
	_mill(e, 1, 9000)
	_mill(e, 2, 9000)
	var cids: Array = []
	for _k in 4:
		cids.append(e.contracts.post({"kind": "supply", "budget": e.ledger.bal(DE.ACC_GOV) / 10, "good": "planks", "qty": 500, "days": 6}))
	t.check(_hire_where(e, host, "works", 0, 0) >= 0, "honest works minister hired")
	var cap: int = e.officials.DEC_PER_DAY
	_oday(e, 0)
	var seq0: int = e.news.seq()
	e.h = DE.HOURS_PER_DAY + 23            # decided at day 1's end (the econ clock; this test calls the hooks itself)
	e.officials.day(1)
	t.check(e.officials.pending.size() == cap and _decisions(e, WORKS, seq0).is_empty(),
		"day 1: %d awards queued, none applied yet (%d decisions logged)" % [e.officials.pending.size(), _decisions(e, WORKS, seq0).size()])
	var d1: Dictionary = e.officials.to_dict()
	var o2 = load("res://sim/econ/officials.gd").new()
	o2.bind(e)
	o2.from_dict(JSON.parse_string(JSON.stringify(d1)))
	t.check(JSON.stringify(o2.to_dict(), "", true) == JSON.stringify(d1, "", true) and o2.pending.size() == cap,
		"the queue survives a save (to_dict identical, %d queued)" % o2.pending.size())
	var awarded := func() -> int:
		var n := 0
		for c in cids:
			n += 1 if String(_item(e, int(c)).state) == "awarded" else 0
		return n
	e.h = 2 * DE.HOURS_PER_DAY             # applied in day 2's first hours
	e.officials.hour(e.h)
	t.check(e.officials.pending.size() == cap - 1 and _decisions(e, WORKS, seq0).size() == 1 and awarded.call() == 1,
		"one move an hour: %d left, %d logged, %d awarded" % [e.officials.pending.size(), _decisions(e, WORKS, seq0).size(), awarded.call()])
	e.officials.hour(e.h + 1)
	t.check(e.officials.pending.is_empty() and awarded.call() == cap, "the second hour applies the second (%d awarded)" % awarded.call())
	var rec: Array = e.officials.record[WORKS]
	t.check(not rec.is_empty() and int(rec[rec.size() - 1][0]) == 1 and int(rec[rec.size() - 1][7]) == 1,
		"recorded with the decision day 1 and ok: %s" % [rec.back() if not rec.is_empty() else []])
	e.officials.day(2)
	t.check(e.officials.pending.size() == mini(cap, 4 - cap), "day 2: the rest queued (%d)" % e.officials.pending.size())
	t.check(e.apply_command(CE.fire_official(0, "works"), host) == "", "works minister fired")
	t.check(e.officials.pending.is_empty(), "a fired minister's queued moves are dropped (%d left)" % e.officials.pending.size())
	e.officials.hour(e.h + 2)
	t.check(awarded.call() == cap, "nothing awarded after the firing (%d)" % awarded.call())

## The minister takes the tender lever from the auto-award rule and cancels a tender nobody can bid on.
func test_l7_works_takes_auto_award_and_cancels_unbid(t) -> void:
	var r: Array = _new_econ(53)
	var e = r[0]
	var host = r[1]
	e.contracts.set_auto_award(true, "best_value")
	var cid: int = e.contracts.post({"kind": "supply", "budget": 100000, "good": "iron", "qty": 1000000, "days": 3})
	t.check(cid >= 0 and e.contracts.bids(cid).is_empty(), "a tender no firm can fill: %s" % e.contracts.last_error())
	t.check(_hire_where(e, host, "works", 0, 100) >= 0, "works minister hired")
	var seq0: int = e.news.seq()
	_oday(e, 0)
	t.check(not e.contracts.auto_on, "auto-award handed to the minister")
	for d in range(1, 5):
		_oday(e, d)
	t.check(String(_item(e, cid).state) == "cancelled", "unbid tender cancelled: %s" % [_item(e, cid).get("state")])
	var why := false
	for n in _decisions(e, WORKS, seq0):
		why = why or (int(n.a) == CE.TYPES.find("econ_cancel_contract") and int(n.cause) == DE.Cause.CONTRACT)
	t.check(why, "cancel logged with cause CONTRACT")

## High unemployment: the works minister posts a public-works build tender; a real builder bids and wins it.
func test_l7_works_public_works_in_a_slump(t) -> void:
	var r: Array = _new_econ(55)
	var e = r[0]
	var host = r[1]
	for c in DE.WORK_CLS:
		e.households.emp_c[c] = e.households.lf_c[c] - F.mulbp(e.households.lf_c[c], 2500)
	var b: int = e.firms.create("builder", 3, DE.ACC_HH + DE.Cls.OWN)
	e.firms.activate(b, 1)
	t.check(_hire_where(e, host, "works", 0, 0) >= 0, "honest works minister hired")
	var n0: int = e.contracts.items.size()
	var seq0: int = e.news.seq()
	_quarter(e, 0)
	t.check(e.contracts.items.size() == n0 + 1, "a tender posted: %d -> %d" % [n0, e.contracts.items.size()])
	if e.contracts.items.size() != n0 + 1:
		return
	var it: Dictionary = e.contracts.items[n0]
	t.check(String(it.spec.kind) == "build", "public works = a build tender: %s" % [it.spec])
	var why := false
	for n in _decisions(e, WORKS, seq0):
		why = why or (int(n.a) == CE.TYPES.find("econ_post_contract") and int(n.cause) == DE.Cause.DEMAND_DOWN)
	t.check(why, "posted with cause DEMAND_DOWN (unemployment)")
	t.check(e.contracts.bids(int(it.cid)).size() > 0, "the builder bids: %s" % [e.contracts.bids(int(it.cid))])
	t.check(String(it.state) == "awarded" and int(it.fid) == b and int(it.pid) >= 0, "awarded to the builder, project %d" % int(it.pid))
	t.check(e.check_invariants().is_empty(), "invariants: %s" % [e.check_invariants()])

# --- Every other role acts on the real modules, for a cause -------------------------------------------------------

func _logged(e, role: int, seq0: int, ty: String, cause: int) -> bool:
	for n in _decisions(e, role, seq0):
		if int(n.a) == CE.TYPES.find(ty) and int(n.cause) == cause:
			return true
	return false

## Labour: the benefit follows the labour wage (government.benefit, set through gov.set_benefit).
func test_l7_labour_minister_sets_benefit(t) -> void:
	var r: Array = _new_econ(91)
	var e = r[0]
	var host = r[1]
	t.check(e.labor.wage(0) > 0, "a labour wage: %d" % e.labor.wage(0))
	e.gov.set_benefit(0)
	t.check(_hire_where(e, host, "labour", 0, 100) >= 0, "labour minister hired")
	var seq0: int = e.news.seq()
	_quarter(e, 0)
	t.check(e.gov.benefit > 0, "benefit raised from 0 toward a share of the wage: %d" % e.gov.benefit)
	t.check(_logged(e, 3, seq0, "econ_set_benefit", DE.Cause.WAGE_COST) or _logged(e, 3, seq0, "econ_set_benefit", DE.Cause.DEMAND_DOWN),
		"benefit decision logged with its cause")

## Planning: a project its owner can fund is approved; one nobody can pay for is refused (cancelled before work).
func test_l7_planning_minister_reviews_projects(t) -> void:
	var r: Array = _new_econ(93)
	var e = r[0]
	var host = r[1]
	var cs = e.construction
	var old: int = cs.post(DE.ACC_HH + DE.Cls.OWN, "house", 7, 10, [])
	t.check(_hire_where(e, host, "planning", 0, 0) >= 0, "honest planning minister hired")
	var rich: int = e.firms.create("sawmill", 4, DE.ACC_HH + DE.Cls.OWN)
	var poor: int = e.firms.create("sawmill", 5, DE.ACC_HH + DE.Cls.OWN)
	var cost: int = cs.cost_estimate("sawmill", 1)
	e.ledger.transfer(DE.ACC_HH + DE.Cls.OWN, e.ledger.firm_acct(rich), cost * 2, DE.Tag.EQUITY_IN, DE.Cause.NONE)
	var pids: Array = []
	for f in [rich, poor]:
		var pid: int = cs.post(e.ledger.firm_acct(f), "sawmill", 4 + pids.size(), cs.work_hours_for("sawmill", 1), cs.materials_for("sawmill", 1))
		e.firms.start_project(f, pid, 1, DE.Cause.DEMAND_UP, cost)
		pids.append(pid)
	t.check(e.bank.credit_limit(e.ledger.firm_acct(poor)) < cost, "the poor firm has no credit for it")
	# With a minister in office a private project waits for its permit: no crew hired, no work, no stall clock.
	t.check(not bool(cs.status(int(pids[0])).approved) and not bool(cs.status(int(pids[1])).approved), "private projects wait for the permit")
	var gpid: int = cs.post(DE.ACC_GOV, "storage", -1, 10, [])
	t.check(bool(cs.status(gpid).approved), "the state's own build needs no permit")
	t.check(int(e.firms.crew_n[rich]) == 0, "no in-house crew hired before the permit (%d)" % int(e.firms.crew_n[rich]))
	for _h in 12:   # same day: the minister reviews at day end
		e.hour(host)
	t.check(int(cs.status(int(pids[0])).done_mh) == 0 and String(cs.status(int(pids[0])).state) == "queued", "no work before the permit")
	var seq0: int = e.news.seq()
	_oday(e, 0)
	var pr: Dictionary = cs.status(int(pids[0]))
	var pp: Dictionary = cs.status(int(pids[1]))
	t.check(String(pr.state) == "queued" and bool(pr.approved), "funded project approved: %s" % [pr.state])
	t.check(int(pr.crew) == 0 or int(e.firms.crew_n[rich]) == int(pr.crew), "the permit hires the founding crew (%d of %d)" % [int(e.firms.crew_n[rich]), int(pr.crew)])
	t.check(int(pr.last_h) == e.h, "the permit restarts the stall clock")
	t.check(String(pp.state) == "cancelled", "unfunded project refused: %s" % [pp.state])
	t.check(_logged(e, 5, seq0, "econ_approve_project", DE.Cause.DEMAND_UP), "approval logged with cause DEMAND_UP")
	t.check(_logged(e, 5, seq0, "econ_approve_project", DE.Cause.CREDIT_TIGHT), "refusal logged with cause CREDIT_TIGHT")
	var n1: int = e.news.seq()
	_oday(e, 1)
	t.check(_decisions(e, 5, n1).is_empty(), "each project reviewed once")
	t.check(String(cs.status(old).state) == "queued", "a project posted before the minister arrived is not his to review")
	t.check(e.check_invariants().is_empty(), "invariants: %s" % [e.check_invariants()])

## Industry: a subsidy toward a good in shortage (market.short_bp -> gov.subsidy).
func test_l7_industry_minister_subsidises_shortage(t) -> void:
	var r: Array = _new_econ(95)
	var e = r[0]
	var host = r[1]
	var g := DE.good("planks")
	t.check(_hire_where(e, host, "industry", 0, 0) >= 0, "honest industry minister hired")
	e.market.short_bp[g] = 4000
	var s0: int = e.gov.subsidy[g]
	var seq0: int = e.news.seq()
	_quarter(e, 0)
	t.check(e.gov.subsidy[g] > s0, "planks subsidy %d -> %d" % [s0, e.gov.subsidy[g]])
	t.check(_logged(e, 7, seq0, "econ_set_subsidy", DE.Cause.SHORTAGE), "subsidy logged with cause SHORTAGE")

## Food: a reserve of a food good in shortage is released (gov.reserve, Defs resource index).
func test_l7_food_minister_releases_reserve(t) -> void:
	var r: Array = _new_econ(97)
	var e = r[0]
	var host = r[1]
	var ri := Defs.RES_IDS.find("wheat")
	t.check(e.apply_command(CE.set_reserve(0, "wheat", 200), host) == "" and e.gov.reserve[ri] == 200, "player keeps a wheat reserve")
	t.check(_hire_where(e, host, "food", 0, 100) >= 0, "food minister hired")
	e.market.short_bp[DE.good("wheat")] = 4000
	var seq0: int = e.news.seq()
	_quarter(e, 0)
	t.check(e.gov.reserve[ri] < 200, "wheat reserve released: %d" % e.gov.reserve[ri])
	t.check(_logged(e, 8, seq0, "econ_set_reserve", DE.Cause.SHORTAGE), "release logged with cause SHORTAGE")

## small-5: a food reserve the player holds from the minister goes back to them with "Auto": nobody is overruled by it.
func test_l7_reserve_auto_hands_back(t) -> void:
	var r: Array = _new_econ(98)
	var e = r[0]
	var host = r[1]
	var ri := Defs.RES_IDS.find("wheat")
	t.check(_hire_where(e, host, "food", 0, 100) >= 0, "food minister hired")
	var role: int = DE.ROLE_IDS.find("food")
	t.check(e.apply_command(CE.set_reserve(0, "wheat", 200), host) == "" and e.officials.is_held(role, "reserve:wheat"), "setup: the player holds the wheat reserve")
	var cross: int = (e.officials.ovr[role] as Array).size()
	t.check(e.apply_command(CE.set_reserve(0, "wheat", -1), host) == "", "automatic is taken")
	t.check(not e.officials.is_held(role, "reserve:wheat") and not e.gov.reserve_own.has(ri), "the minister has it back")
	t.check((e.officials.ovr[role] as Array).size() < cross, "and is not overruled once more")
	t.check(e.apply_command(CE.set_reserve(0, "wheat", -1), host) == "" and not e.officials.is_held(role, "reserve:wheat"), "a second press takes nothing")

## Fund: after a 50 % fall over the quarter a skilled manager buys the stock (real exchange: open, IPO, buy_shares).
func test_l7_fund_manager_buys_the_dip(t) -> void:
	var r: Array = _new_econ(99)
	var e = r[0]
	var host = r[1]
	var x = e.exchange
	var fid: int = e.firms.create("sawmill", 6, DE.ACC_HH + DE.Cls.OWN)
	e.firms.activate(fid, 1)
	e.ledger.transfer(DE.ACC_HH + DE.Cls.OWN, e.ledger.firm_acct(fid), 50000000, DE.Tag.EQUITY_IN, DE.Cause.NONE)
	x._open(e, 0)
	t.check(x.request_listing(fid) == "", "listing requested")
	x._list_batch(e, 0)
	t.check(x.listed(fid), "listed")
	if not x.listed(fid):
		return
	t.check(_hire_if(e, host, "fund", func(tr): return int(tr.skill) >= 40) >= 0, "skilled fund manager hired")
	var p: int = maxi(100, x.px[fid])
	x.px[fid] = p * 2   # fixture: 2p at the first review, p at the next
	var g0: int = int(x.stock(fid).gov_pct)
	var seq0: int = e.news.seq()
	_quarter(e, 0)
	t.check(int(x.stock(fid).gov_pct) == g0 and _decisions(e, 10, seq0).is_empty(), "first review only notes the price")
	x.px[fid] = p
	_quarter(e, 1)
	t.check(int(x.stock(fid).gov_pct) > g0, "state stake %d -> %d bp" % [g0, int(x.stock(fid).gov_pct)])
	t.check(_logged(e, 10, seq0, "econ_buy_shares", DE.Cause.EARNINGS), "buy logged with cause EARNINGS")
	t.check(e.check_invariants().is_empty(), "invariants: %s" % [e.check_invariants()])

## Anti-corruption chief: at quarter end investigates the role with visible oddities (a steered award) on its own.
func test_l7_anticorruption_chief_investigates_anomalies(t) -> void:
	var r: Array = _new_econ(101)
	var e = r[0]
	var host = r[1]
	t.check(_hire_if(e, host, "anticorruption", func(tr): return int(tr.propensity) == 0) >= 0, "honest chief hired")
	t.check(_hire_where(e, host, "planning", 0, 100) >= 0, "planning minister hired")
	e.officials.anomaly_n[5] = 2
	var seq0: int = e.news.seq()
	_oday(e, DE.QUARTER_DAYS - 1)
	var inv := false
	for n in e.news.since(seq0):
		inv = inv or (int(n.kind) == DE.NewsKind.INVESTIGATION and int(n.subject) == 5)
	t.check(inv, "the chief opened an inquiry into the planning minister")

## Statistics chief: officials read today's numbers faster (governor's perceived inflation moves further in a day).
func test_l7_statistics_chief_sharpens_readings(t) -> void:
	var moved: Array = []
	for with_stat in [false, true]:
		var r: Array = _new_econ(103)
		var e = r[0]
		var host = r[1]
		t.check(_hire_if(e, host, "governor", func(tr): return int(tr.skill) < 50) >= 0, "a slow governor hired")
		if with_stat:
			t.check(_hire_where(e, host, "statistics", 0, 100) >= 0, "statistics chief hired")
		var p0: int = e.officials.p_infl[GOVERNOR]
		e.stats.ind[DE.Ind.INFL_BP] = p0 + 2000
		_oday(e, 0)
		moved.append(e.officials.p_infl[GOVERNOR] - p0)
	t.check(moved[1] > moved[0] and moved[0] > 0, "reading moved %d without, %d with the chief" % [moved[0], moved[1]])

# --- Save and determinism -----------------------------------------------------------------------------------------

func _busy(seed: int):
	var r: Array = _new_econ(seed)
	var e = r[0]
	var host = r[1]
	for rid in ["governor", "finance", "works", "labour", "industry", "food"]:
		var list: Array = e.officials.candidates(DE.ROLE_IDS.find(rid))
		if list.size() > 0:
			e.apply_command(CE.hire_official(0, rid, int(list[list.size() - 1].cand)), host)
	for _h in 24 * 4:
		e.hour(host)
	return r

func test_l7_save_load_idempotent(t) -> void:
	var e = _busy(61)[0]
	var d1: Dictionary = e.officials.to_dict()
	t.check(d1.has("holder") and F.sum(F.pack(d1.holder)) > 0, "officials saved with holders")
	var o2 = load("res://sim/econ/officials.gd").new()
	o2.bind(e)
	o2.from_dict(JSON.parse_string(JSON.stringify(d1)))
	t.check(JSON.stringify(o2.to_dict(), "", true) == JSON.stringify(d1, "", true), "officials load -> to_dict identical")
	var e2 = Econ.new()
	e2.from_dict(JSON.parse_string(JSON.stringify(e.to_dict())))
	t.check(JSON.stringify(e2.officials.to_dict(), "", true) == JSON.stringify(d1, "", true), "econ load keeps officials")
	t.check(e2.officials.official_name(GOVERNOR) == e.officials.official_name(GOVERNOR) and e2.officials.official_name(GOVERNOR) != "", "names survive load")
	t.check(JSON.stringify(e2.officials.snapshot_part()) == JSON.stringify(e.officials.snapshot_part()), "snapshot part identical after load")

func test_l7_determinism(t) -> void:
	var a = _busy(71)
	var b = _busy(71)
	t.check(a[0].state_hash() == b[0].state_hash(), "same seed and orders -> same state hash")
	var sa: Dictionary = a[0].officials.to_dict()
	t.check(JSON.stringify(sa, "", true) == JSON.stringify(b[0].officials.to_dict(), "", true), "officials state identical")
	var made := 0
	for n in a[0].news.since(0):
		if int(n.kind) == DE.NewsKind.OFFICIAL_DECISION and int(n.cause) != DE.Cause.OFFICIAL:
			made += 1
	t.check(made > 0, "officials made decisions over 4 days: %d" % made)

# --- CPU (judge on cloudtest; the laptop is often busy) -----------------------------------------------------------

const Prof = preload("res://tools/econ_prof_rest.gd")   # calib_mix_us / scaled_budget: wall-clock budgets scale with the runner

## Every role that can be filled is filled; officials.day/quarter cost per econ hour stays under L7's 30 us budget.
func test_l7_cpu_all_roles_filled(t) -> void:
	var r: Array = _new_econ(81, 50000)
	var e = r[0]
	var host = r[1]
	for i in 200:
		e.firms.create(DE.SECTORS[i % DE.SECTORS.size()].kind, i, DE.ACC_HH + DE.Cls.OWN)
	var hired := 0
	for rid in DE.ROLE_IDS:
		var list: Array = e.officials.candidates(DE.ROLE_IDS.find(rid))
		if list.size() > 0 and e.apply_command(CE.hire_official(0, rid, int(list[0].cand)), host) == "":
			hired += 1
	var days := 120
	var cal0: int = Prof.calib_mix_us()
	var t0 := Time.get_ticks_usec()
	for d in days:
		e.officials.day(d)
		if (d + 1) % DE.QUARTER_DAYS == 0:
			e.officials.quarter(d / DE.QUARTER_DAYS)
	e.officials.flush()        # the last day end's queued moves (the next day() flushed the others)
	var us: int = Time.get_ticks_usec() - t0
	var per_h: int = us / (days * DE.HOURS_PER_DAY)
	var cal: int = mini(cal0, Prof.calib_mix_us())
	var b: int = Prof.scaled_budget(30, cal)
	print("PROFILE L7 officials avg_us_per_econ_hour=%d (%d roles filled, %d days, %d us total; calib_mix_us=%d budget %d)" % [
		per_h, hired, days, us, cal, b])
	t.check(hired >= 10, "most roles hireable: %d" % hired)
	t.check(per_h <= b, "officials <= %d us per econ hour (30 x runner calibration %d / %d): %d" % [b, cal, Prof.CALIB_MIX_REF_US, per_h])
	t.check(e.check_invariants().is_empty(), "invariants hold: %s" % [e.check_invariants()])
