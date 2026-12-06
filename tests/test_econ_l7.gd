extends RefCounted
## L7 officials (sim/econ/officials.gd, ECON_CONTRACT 11): shortlists, hire/fire and lever ownership, rule-driven
## decisions with their causes, salaries, bounded corruption that is conserved, traceable and can be caught, saves.

const DE = preload("res://sim/econ/defs_econ.gd")
const F = preload("res://sim/econ/fixed.gd")
const CE = preload("res://sim/econ/commands_econ.gd")
const Econ = preload("res://sim/econ/econ.gd")
const Host = preload("res://sim/econ/host_stub.gd")

const GOVERNOR := 0
const FINANCE := 1
const WORKS := 2

## Test double for L4's contracts: one open supply contract with fixed bids (L4's real bidding is not needed here).
class FakeContracts extends "res://sim/econ/contracts.gd":
	var bid_list: Array = []
	func bids(cid: int) -> Array:
		for c in items:
			if int(c.cid) == cid:
				return c.bids.duplicate(true)
		return []
	func award(cid: int, fid: int) -> String:
		for c in items:
			if int(c.cid) == cid and c.state == "open":
				c.state = "awarded"
				c.fid = fid
				return ""
		return "No such open contract."
	func add_open(spec: Dictionary, p_bids: Array) -> int:
		var cid := next_cid
		next_cid += 1
		items.append({"cid": cid, "spec": spec.duplicate(true), "state": "open", "bids": p_bids.duplicate(true), "fid": -1})
		return cid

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

func _decisions(e, role: int, from_seq: int) -> Array:
	var out: Array = []
	for n in e.news.since(from_seq):
		if int(n.kind) == DE.NewsKind.OFFICIAL_DECISION and int(n.subject) == role and int(n.cause) != DE.Cause.OFFICIAL:
			out.append(n)
	return out

func _has(e, m: String) -> bool:
	return e.officials.has_method(m)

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
	var rate0: int = e.bank.rate_bp()
	t.check(e.apply_command(CE.set_rate(0, 900), host) != "" and e.bank.rate_bp() == rate0, "player refused while the governor holds the rate")
	t.check(e.refusals.size() == 1 and int(e.refusals[0].role) == GOVERNOR, "refusal queued for the UI")
	t.check(e.lever_owner(CE.set_tax(0, "sales", -1, 100)).is_empty(), "other levers stay with the player")
	t.check(e.apply_command(CE.fire_official(0, "governor"), host) == "", "fired")
	t.check(not e.officials.filled(GOVERNOR) and e.lever_owner(CE.set_rate(0, 900)).is_empty(), "control back at once")
	t.check(e.apply_command(CE.set_rate(0, 900), host) == "" and e.bank.rate_bp() == 900, "player pulls the lever again")
	var kinds: Array = []
	for n in e.news.since(seq0):
		kinds.append(int(n.kind))
	t.check(kinds.has(DE.NewsKind.OFFICIAL_HIRED) and kinds.has(DE.NewsKind.OFFICIAL_FIRED), "hire and fire in the news")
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
		e.officials.day(d)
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
		e.officials.quarter(0)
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
	e.officials.day(0)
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
	e.officials.day(10)
	var o: Dictionary = e.officials.snapshot_part().roles[GOVERNOR].official
	t.check(e.ledger.bal(acct) <= o1 and int(o.get("unpaid_days", 0)) >= 1, "unpaid salary counted: %s" % [o.get("unpaid_days", -1)])
	var said := false
	for w in o.get("why", []):
		said = said or String(w).to_lower().contains("unpaid")
	t.check(said, "why says the salary is unpaid: %s" % [o.get("why", [])])

func _works_case(t, corrupt: bool) -> void:
	var r: Array = _new_econ(51)
	var e = r[0]
	var host = r[1]
	var fc := FakeContracts.new()
	fc.bind(e)
	fc.reset()
	e.contracts = fc
	var f1: int = e.firms.create(DE.SECTORS[0].kind, 1, DE.ACC_HH + DE.Cls.OWN)
	var f2: int = e.firms.create(DE.SECTORS[0].kind, 2, DE.ACC_HH + DE.Cls.OWN)
	for f in [f1, f2]:
		e.ledger.transfer(DE.ACC_HH + DE.Cls.OWN, e.ledger.firm_acct(f), 5000000, DE.Tag.EQUITY_IN, DE.Cause.NONE)
	var cid := -1
	for _k in 3:   # a pattern: three tenders the same week
		var c: int = fc.add_open({"kind": "supply", "budget": 2000000, "good": "planks", "qty": 1000, "days": 6},
			[{"fid": f1, "price": 1500000, "days": 4}, {"fid": f2, "price": 1600000, "days": 4}])
		cid = c if cid < 0 else cid
	var cand := _hire_where(e, host, "works", 60, 100) if corrupt else _hire_where(e, host, "works", 0, 0)
	t.check(cand >= 0, "found a %s works minister" % ("corrupt" if corrupt else "honest"))
	if cand < 0:
		return
	var m0: int = e.ledger.money_supply()
	var acct := DE.ACC_OFFICIAL + WORKS
	var gov0: int = e.ledger.bal(DE.ACC_GOV)
	var firms0: int = e.ledger.bal(e.ledger.firm_acct(f1)) + e.ledger.bal(e.ledger.firm_acct(f2))
	var off0: int = e.ledger.bal(acct)
	for d in 4:
		e.officials.day(d)
	var item: Dictionary = fc.items[cid]
	t.check(item.state == "awarded", "contract awarded by the minister: %s" % [item.state])
	var skims: Array = e.officials.skims(WORKS)
	var skim := 0
	for s in skims:
		skim += int(s[2])
	var firms1: int = e.ledger.bal(e.ledger.firm_acct(f1)) + e.ledger.bal(e.ledger.firm_acct(f2))
	t.check(e.ledger.money_supply() == m0 and e.check_invariants().is_empty(), "money conserved")
	if corrupt:
		t.check(skim > 0 and firms0 - firms1 == skim, "kickback %d taken from the winning firm (firms down %d)" % [skim, firms0 - firms1])
		t.check(skims.size() > 0 and int(skims[0][1]) == e.ledger.firm_acct(int(item.fid)), "traceable: skim from the awarded firm's account")
		t.check(e.ledger.flow(DE.Tag.CORRUPTION, DE.PER_DAY) == skim, "ledger CORRUPTION flow == skim")
		# investigation: found, seized, fired
		var held: int = e.ledger.bal(acct)
		var g1: int = e.ledger.bal(DE.ACC_GOV)
		var seq0: int = e.news.seq()
		t.check(e.apply_command(CE.investigate(0, "works"), host) == "", "investigation runs")
		var caught := {}
		var inv := {}
		for n in e.news.since(seq0):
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
		t.check(int(item.fid) == f1, "honest award to the cheapest bid")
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
	var t0 := Time.get_ticks_usec()
	for d in days:
		e.officials.day(d)
		if (d + 1) % DE.QUARTER_DAYS == 0:
			e.officials.quarter(d / DE.QUARTER_DAYS)
	var us: int = Time.get_ticks_usec() - t0
	var per_h: int = us / (days * DE.HOURS_PER_DAY)
	print("PROFILE L7 officials avg_us_per_econ_hour=%d (%d roles filled, %d days, %d us total)" % [per_h, hired, days, us])
	t.check(hired >= 10, "most roles hireable: %d" % hired)
	t.check(per_h <= 30, "officials <= 30 us per econ hour: %d" % per_h)
	t.check(e.check_invariants().is_empty(), "invariants hold: %s" % [e.check_invariants()])
