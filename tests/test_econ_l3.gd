extends RefCounted
## Economy L3 (firms, bank, entry, zoning, construction): tests written against the L3 design (l3-design.md) and the
## econrest IFACE (firm lifecycle, bankruptcy money flows, I2, bootstrap growth from a bare charter, bank interest and
## Taylor rule, credit crunch, zoning sites, save/load mid-project, determinism, CPU at 200 firms / 50k pop).
## Integer economy, no RNG: every run here is deterministic. Auto-discovered by run_tests.gd.

const DE = preload("res://sim/econ/defs_econ.gd")
const F = preload("res://sim/econ/fixed.gd")
const Econ = preload("res://sim/econ/econ.gd")
const Host = preload("res://sim/econ/host_stub.gd")
const Defs = preload("res://sim/defs.gd")

const H := DE.HOURS_PER_DAY
const OWN := DE.ACC_HH + DE.Cls.OWN

var _gov_live := -1                  # 1 = government.gd pays public wages itself (L4 landed), 0 = the stand-in does

# --- Helpers ---------------------------------------------------------------------------------------------------------

func _new_econ(seed: int = 7, pop: int = 2000, checks: bool = true) -> Array:
	var host = Host.new(seed, pop)
	var e = Econ.new()
	e.debug_checks = checks
	var why: String = e.charter(host.colony.econ_charter_input(), 0)
	return [e, host, why]

func _reload(e):
	var e2 = Econ.new()
	e2.from_dict(JSON.parse_string(JSON.stringify(e.to_dict())))
	return e2

func _st(e, fid: int) -> String:
	var s: int = e.firms.status_of(fid)
	return DE.FS_IDS[s] if s >= 0 and s < DE.FS_IDS.size() else str(s)

## True when the government module pays public wages by itself (probed once on a throwaway town).
func _gov_pays() -> bool:
	if _gov_live < 0:
		var r := _new_econ(3, 400, false)
		for i in H:
			r[0].hour(r[1])
		_gov_live = 1 if int(r[0].ledger.flow(DE.Tag.WAGE_PUBLIC, DE.PER_YEAR)) > 0 else 0
	return _gov_live == 1

## Test-only stand-in for L4's day_payroll_tax while government.gd is a stub (tools/econ_sim.gd Synth._payday, its
## government part): public wages and benefits from the treasury, income tax on public + private wages. Skipped once
## the real government pays (so a merged branch never pays twice). Run after an hour that closed a day.
func _gov_day(e) -> void:
	if _gov_pays():
		return
	var gv = e.gov
	for c in DE.WORK_CLS:
		var pw: int = int(e.labor.workers_at(DE.ACC_GOV, c)) * int(gv.pub_wage[c])
		if pw > 0:
			gv.pay(DE.ACC_HH + c, pw, DE.Tag.WAGE_PUBLIC, DE.Cause.NONE)
		var un: int = e.households.unemp(c)
		if un > 0 and int(gv.benefit) > 0:
			gv.pay(DE.ACC_HH + c, un * int(gv.benefit), DE.Tag.BENEFIT, DE.Cause.NONE)
		var taxable: int = pw + int(e.firms.wages_paid_day(c))
		if taxable > 0:
			gv.collect(DE.ACC_HH + c, F.mulbp(taxable, int(gv.tax_cls[c])), DE.Tag.TAX_INCOME, DE.Cause.TAX)

## One econ hour plus the government stand-in at day ends.
func _step(e, host) -> void:
	e.hour(host)
	if int(e.h) % H == 0:
		_gov_day(e)

## Payroll per day of a sector at level lvl at today's labour wage (the harness's equity yardstick).
func _payroll_day(e, si: int, lvl: int) -> int:
	return DE.sector_wage(si, e.labor.wage(0)) * e.firms.jobs_at(si, lvl)

## A built, running firm: create (BUILDING) -> owners' equity (days of payroll, HH+OWN -> firm) -> activate(lvl).
func _active_firm(e, kind: String, lvl: int = 1, days: int = 20) -> int:
	var fid: int = e.firms.create(kind, -1, OWN)
	if fid < 0:
		return -1
	e.ledger.pay_upto(OWN, DE.ACC_FIRM + fid, _payroll_day(e, DE.sector(kind), lvl) * days, DE.Tag.EQUITY_IN, DE.Cause.CHARTER)
	e.firms.activate(fid, lvl)
	return fid

## An active firm that borrowed to its credit limit and then lost its cash (the owners took it out): negative equity,
## no credit left, no sales when its inputs have no producer (atelier needs parts + cloth). Returns fid.
func _sinking_firm(e, kind: String = "atelier") -> int:
	var fid := _active_firm(e, kind, 1, 2)
	if fid < 0:
		return -1
	var acct := DE.ACC_FIRM + fid
	for i in 60:
		if int(e.bank.lend_to(acct, 5000000, DE.Cause.NONE)) <= 0:
			break
	var cash: int = e.ledger.bal(acct)
	if cash > 0:
		e.ledger.transfer(acct, OWN, cash, DE.Tag.MISC, DE.Cause.NONE)
	return fid

func _wanted(e, acct: int) -> int:
	var w := 0
	for c in DE.WORK_CLS:
		w += int(e.labor.wanted_at(acct, c))
	return w

func _workers(e, acct: int) -> int:
	var w := 0
	for c in DE.WORK_CLS:
		w += int(e.labor.workers_at(acct, c))
	return w

## News records logged since box[0]; advances box[0]. The ring holds 512 records: call at least daily.
func _new_news(e, box: Array) -> Array:
	var out: Array = e.news.since(int(box[0]))
	box[0] = int(e.news.seq())
	return out

func _of(recs: Array, kind: int, subject: int = -999999) -> Array:
	var out: Array = []
	for n in recs:
		if int(n.kind) == kind and (subject == -999999 or int(n.subject) == subject):
			out.append(n)
	return out

# --- 1. Lifecycle: create -> BUILDING (inert) -> activate -> ACTIVE; serials and names ------------------------------

func test_econ_l3_lifecycle_create_activate_serial(t) -> void:
	var r := _new_econ(11, 2000)
	var e = r[0]
	var host = r[1]
	var box := [int(e.news.seq())]
	var si := DE.sector("forager")
	var fid: int = e.firms.create("forager", -1, OWN)
	var acct := DE.ACC_FIRM + fid
	t.check(fid >= 0 and e.firms.status_of(fid) == DE.FS_BUILDING, "create() -> building (got fid %d %s)" % [fid, _st(e, fid)])
	t.check(_of(_new_news(e, box), DE.NewsKind.FIRM_OPEN).is_empty(), "create() logs no FIRM_OPEN (entry does)")
	e.ledger.pay_upto(OWN, acct, _payroll_day(e, si, 1) * 20, DE.Tag.EQUITY_IN, DE.Cause.CHARTER)
	var cash0: int = e.ledger.bal(acct)
	var name0: String = e.firms.name_of(fid)
	var job_h := 0
	for i in H * 2:
		_step(e, host)
		job_h += _wanted(e, acct) + _workers(e, acct)
	var g := DE.good("food")
	t.check(e.firms.status_of(fid) == DE.FS_BUILDING, "a firm with no project stays building for 2 days (%s)" % _st(e, fid))
	t.check(job_h == 0, "inert: no jobs posted while building (%d job-hours)" % job_h)
	t.check(e.ledger.bal(acct) == cash0 and e.ledger.loan(acct) == 0,
		"inert: cash untouched (%d -> %d), no loan (%d)" % [cash0, e.ledger.bal(acct), e.ledger.loan(acct)])
	t.check(int(e.market.offered(acct, g)) == 0 and int(e.firms.inv_out[fid]) == 0, "inert: nothing produced or offered")

	e.firms.activate(fid, 1)
	t.check(e.firms.status_of(fid) == DE.FS_ACTIVE, "activate -> active (%s)" % _st(e, fid))
	var posted := _wanted(e, acct)
	var hh := 0
	while posted == 0 and hh < H:
		_step(e, host)
		hh += 1
		posted = _wanted(e, acct)
	t.check(posted > 0, "an active firm posts jobs within a day (wanted %d after %d h)" % [posted, hh])

	t.check(name0 != "", "name_of non-empty")
	t.check(e.firms.name_of(fid) == name0, "name stable across activate (%s vs %s)" % [name0, e.firms.name_of(fid)])
	var e_re = _reload(e)
	t.check(e_re.firms.name_of(fid) == name0, "name stable across save/load (%s vs %s)" % [name0, e_re.firms.name_of(fid)])

	# Serials: unique, and never reused when a fid is freed and handed out again.
	var s_a: int = e.firms.serial_of(fid)
	var fb: int = e.firms.create("shop", -1, OWN)
	var s_b: int = e.firms.serial_of(fb)
	t.check(s_a >= 0 and s_b >= 0 and s_a != s_b, "serials set and unique (%d, %d)" % [s_a, s_b])
	t.check(e.firms.name_of(fb) != "", "second firm named")
	# Free fb: its founding project is cancelled -> on_project_failed -> bankrupt -> liquidating -> free.
	var pid: int = e.construction.post(DE.ACC_FIRM + fb, "shop", -1, e.construction.work_hours_for("shop", 1),
		e.construction.materials_for("shop", 1))
	e.firms.start_project(fb, pid, 1, DE.Cause.SHORTAGE, e.construction.cost_estimate("shop", 1))
	e.construction.cancel(pid, DE.Cause.PLAYER)
	var st_after_cancel: int = e.firms.status_of(fb)
	t.check(st_after_cancel == DE.FS_LIQUIDATING or st_after_cancel == DE.FS_FREE,
		"a building firm whose founding project is cancelled goes bankrupt (%s)" % _st(e, fb))
	for i in H * 2:
		_step(e, host)
	t.check(e.firms.status_of(fb) == DE.FS_FREE, "liquidation finishes within 2 days (%s)" % _st(e, fb))
	var fc: int = e.firms.create("tavern", -1, OWN)
	var s_c: int = e.firms.serial_of(fc)
	t.check(fc == fb, "the freed fid is reused (fb %d, new %d)" % [fb, fc])
	t.check(s_c > s_a and s_c > s_b, "a reused fid gets a new serial (%d after %d, %d)" % [s_c, s_a, s_b])
	t.check(e.inv_fail == 0, "invariants held every hour (%s)" % e.inv_first)

# --- 2. Bankruptcy: distress -> liquidating -> free; loan written off; money conserved --------------------------------

func test_econ_l3_bankruptcy_conserves_money(t) -> void:
	var r := _new_econ(12, 2000)
	var e = r[0]
	var host = r[1]
	e.bank.set_rate(2000)
	var box := [int(e.news.seq())]
	var fid := _sinking_firm(e)
	var acct := DE.ACC_FIRM + fid
	var loan0: int = e.ledger.loan(acct)
	var wo0: int = e.ledger.written_off_total
	t.check(fid >= 0 and loan0 > 0, "the firm holds a bank loan (%d)" % loan0)
	var seen_distress := false
	var seen_liq := false
	var free_h := -1
	var distress_news: Array = []
	var bankrupt_news: Array = []
	for hh in H * 20:
		_step(e, host)
		var news := _new_news(e, box)
		distress_news.append_array(_of(news, DE.NewsKind.FIRM_DISTRESS, fid))
		bankrupt_news.append_array(_of(news, DE.NewsKind.FIRM_BANKRUPT, fid))
		var st: int = e.firms.status_of(fid)
		seen_distress = seen_distress or st == DE.FS_DISTRESS
		seen_liq = seen_liq or st == DE.FS_LIQUIDATING
		if st == DE.FS_FREE:
			free_h = e.h
			break
	t.check(seen_distress or not distress_news.is_empty(), "the firm went into distress (status seen %s, news %d)" % [seen_distress, distress_news.size()])
	t.check(not distress_news.is_empty() and int(distress_news[0].b) > 0,
		"FIRM_DISTRESS logged with b = loan (%s)" % str(distress_news))
	t.check(seen_liq or not bankrupt_news.is_empty(), "liquidating seen (or bankruptcy logged)")
	t.check(free_h >= 0, "liquidation finished (free) within 20 days (status %s)" % _st(e, fid))
	t.check(bankrupt_news.size() == 1, "one FIRM_BANKRUPT for the firm (%d)" % bankrupt_news.size())
	if not bankrupt_news.is_empty():
		var bn: Dictionary = bankrupt_news[0]
		t.check(int(bn.cause) != DE.Cause.NONE, "bankruptcy cause from diagnose is not NONE (%s)" % DE.CAUSE_IDS[int(bn.cause)])
		t.check(int(bn.a) == DE.sector("atelier"), "FIRM_BANKRUPT a = sector index (%d)" % int(bn.a))
	t.check(e.ledger.written_off_total > wo0, "the unpaid loan was written off (%d -> %d)" % [wo0, e.ledger.written_off_total])
	if free_h >= 0:
		t.check(e.ledger.loan(acct) == 0 and e.ledger.bal(acct) == 0 and not e.ledger.is_open(acct),
			"freed firm's account closed with no balance (bal %d loan %d)" % [e.ledger.bal(acct), e.ledger.loan(acct)])
	t.check(e.ledger.check().is_empty(), "I1 money conserved: %s" % str(e.ledger.check()))
	t.check(e.inv_fail == 0, "invariants held every hour (%s)" % e.inv_first)

# --- 3. I2: firm cash < 0 only in distress, checked every hour --------------------------------------------------------

func test_econ_l3_i2_negative_cash_only_in_distress(t) -> void:
	var r := _new_econ(13, 2000)
	var e = r[0]
	var host = r[1]
	e.bank.set_rate(1500)
	for si in DE.SECTORS.size():
		_active_firm(e, String(DE.SECTORS[si].kind), 1, 20)
	_sinking_firm(e)
	_sinking_firm(e)
	var box := [int(e.news.seq())]
	var bad := 0
	var bad_first := ""
	var neg_h := 0
	var distress_n := 0
	for hh in H * 6:
		_step(e, host)
		distress_n += _of(_new_news(e, box), DE.NewsKind.FIRM_DISTRESS).size()
		for fid in int(e.firms.n):
			var st: int = e.firms.status_of(fid)
			if st == DE.FS_FREE:
				continue
			var cash: int = e.ledger.bal(DE.ACC_FIRM + fid)
			if cash < 0:
				neg_h += 1
				if st != DE.FS_DISTRESS:
					bad += 1
					if bad_first == "":
						bad_first = "h=%d fid %d cash %d status %s" % [e.h, fid, cash, _st(e, fid)]
	t.check(bad == 0, "I2: %d firm-hours with cash < 0 outside distress (first %s; %d negative firm-hours in all)" % [bad, bad_first, neg_h])
	t.check(int(e.ledger.flow(DE.Tag.WAGE, DE.PER_YEAR)) > 0, "firms paid private wages (the run was live)")
	t.check(distress_n > 0, "the stripped firms went into distress (FIRM_DISTRESS x%d)" % distress_n)
	t.check(e.inv_fail == 0, "invariants held every hour (%s)" % e.inv_first)

## I2 regression (harness hostile_3 seed 3, h 462): the market used to cap each queued bid at the buyer's whole cash,
## bid by bid, so a firm with two bids for one good in one clear (its expansion's planks, bid by construction, and its
## own planks inputs) was sold up to twice its cash. market.clear_b2b_hour now makes those bids share the cash: the
## firm ends the clear at cash >= 0, still ACTIVE, and gets less than both bids asked for.
func test_econ_l3_i2_two_bids_one_good_one_clear(t) -> void:
	var r := _new_econ(21, 2000)
	var e = r[0]
	var host = r[1]
	var g := DE.good("planks")
	var saw := _active_firm(e, "sawmill", 1, 20)
	_active_firm(e, "forager", 1, 20)        # keeps the workshop's slice hour off the clear hour below
	var ws := _active_firm(e, "workshop", 1, 2)
	var acct := DE.ACC_FIRM + ws
	e.market.supply_add(DE.ACC_FIRM + saw, g, 1000000)
	var need: int = maxi(1, int(e.ledger.bal(acct)) / maxi(1, int(e.market.prices[g])))
	var pid: int = e.construction.post(acct, "workshop", -1, e.construction.expansion_hours("workshop", 1, 2), [[g, need]])
	e.construction.approve(pid, true)
	e.firms.start_project(ws, pid, 2, DE.Cause.DEMAND_UP, 1)
	var bid_h := -1
	for hh in H:
		_step(e, host)
		var mats: Array = e.construction.status(pid).get("mats", [])
		if not mats.is_empty() and int(mats[0][3]) > 0:
			bid_h = int(e.h) - 1
			break
	t.check(bid_h >= 0, "construction bid the expansion's planks within a day")
	if bid_h < 0:
		return
	t.check(int(e.h) % H != ws % H, "setup: the clear hour %d is not the workshop's own slice hour" % e.h)
	var cash0: int = e.ledger.bal(acct)
	e.market.bid(acct, g, need, DE.CAT_INPUT)    # its own planks inputs, queued for the same clear
	_step(e, host)
	var cash: int = e.ledger.bal(acct)
	t.check(cash >= 0, "two bids for one good in one clear share the workshop's cash (cash %d, was %d)" % [cash, cash0])
	t.check(_st(e, ws) != "distress", "the workshop was not overdrawn into distress (status %s)" % _st(e, ws))
	t.check(e.inv_fail == 0, "invariants held every hour (%s)" % e.inv_first)

# --- 4. Bare charter: zero firms -> entry + bootstrap construction grow a private economy -----------------------------

func test_econ_l3_bare_charter_grows_firms(t) -> void:
	var host = Host.new(21, 2000)
	var e = Econ.new()
	e.debug_checks = true
	var why: String = e.charter(host.colony.econ_charter_input(), 0)
	t.check(why == "" and int(e.firms.count()) == 0, "chartered with zero firms (%s)" % why)
	var b_si := DE.sector("builder")
	var box := [int(e.news.seq())]
	var opened := 0
	var bankrupt := 0
	var opened_doors := 0
	var active_seen := false
	var builder_seen := false
	var first_open_h := -1
	for hh in DE.HOURS_PER_YEAR * 3:
		_step(e, host)
		if int(e.h) % H != 0:
			continue
		var news := _new_news(e, box)
		var op := _of(news, DE.NewsKind.FIRM_OPEN).size()
		if op > 0 and first_open_h < 0:
			first_open_h = e.h
		opened += op
		bankrupt += _of(news, DE.NewsKind.FIRM_BANKRUPT).size()
		for n in _of(news, DE.NewsKind.FIRM_EXPAND):
			if int(n.a) == 0:
				opened_doors += 1
		for fid in int(e.firms.n):
			var st: int = e.firms.status_of(fid)
			if st == DE.FS_FREE:
				continue
			builder_seen = builder_seen or int(e.firms.kind[fid]) == b_si
			active_seen = active_seen or st == DE.FS_ACTIVE
	var alive: int = e.firms.count()
	var active := 0
	for fid in int(e.firms.n):
		if e.firms.status_of(fid) == DE.FS_ACTIVE:
			active += 1
	print("L3 bare charter (seed 21, pop 2000, 3 years): firms alive=%d active=%d opened=%d (first h=%d) doors=%d bankrupt=%d u_bp=%d loans_firm=%d"
		% [alive, active, opened, first_open_h, opened_doors, bankrupt, e.indicator(DE.Ind.U_BP), e.bank.loans_firm()])
	t.check(opened > 0 and alive > 0, "entry created firms (FIRM_OPEN x%d, alive %d)" % [opened, alive])
	t.check(opened_doors > 0 or active_seen, "a founding project completed (FIRM_EXPAND a=0 x%d, active seen %s)" % [opened_doors, active_seen])
	t.check(builder_seen, "a builder-sector firm appeared")
	t.check(e.inv_fail == 0, "invariants held every hour (%s)" % e.inv_first)

# --- 5. Bank interest: flows, equity identity, conservation ----------------------------------------------------------

func test_econ_l3_bank_interest_conserves(t) -> void:
	var r := _new_econ(14, 2000)
	var e = r[0]
	var host = r[1]
	e.bank.set_rate(800)
	var accts: Array = []
	var lent := 0
	for kind in ["forager", "farm", "woodcutter", "shop", "tavern", "housing"]:
		var fid := _active_firm(e, kind, 1, 20)
		var acct := DE.ACC_FIRM + fid
		accts.append(acct)
		lent += int(e.bank.lend_to(acct, _payroll_day(e, DE.sector(kind), 1) * 5, DE.Cause.NONE))
	t.check(lent > 0, "healthy firms can borrow (%d lent)" % lent)
	var a0: int = accts[0]
	t.check(int(e.bank.loan_rate_bp(a0)) >= e.bank.rate_bp() + 300, "firm loan rate carries the spread (%d vs policy %d)"
		% [e.bank.loan_rate_bp(a0), e.bank.rate_bp()])
	t.check(int(e.bank.credit_limit(accts[1])) > 0, "a healthy firm has credit room (%d)" % e.bank.credit_limit(accts[1]))
	t.check(int(e.bank.credit_limit(DE.ACC_HH + DE.Cls.LAB)) == 0, "households get no credit")
	# A small loss so the equity identity is not trivially bal(BANK).
	e.ledger.write_off(a0, 1000, DE.Cause.BANKRUPTCY)
	for hh in H * 3:
		_step(e, host)
	var li: int = e.ledger.flow(DE.Tag.INTEREST_LOAN, DE.PER_YEAR)
	var di: int = e.ledger.flow(DE.Tag.INTEREST_DEP, DE.PER_YEAR)
	t.check(li > 0, "loan interest paid (%d)" % li)
	t.check(di > 0, "deposit interest paid at rate 800 > 200 (%d)" % di)
	var eq: int = e.bank.equity()
	var want: int = e.ledger.bal(DE.ACC_BANK) - e.ledger.written_off_total
	t.check(eq == want, "bank equity = bal(BANK) - written_off_total (%d vs %d)" % [eq, want])
	t.check(e.ledger.check().is_empty(), "I1 money conserved: %s" % str(e.ledger.check()))
	t.check(e.inv_fail == 0, "invariants held every hour (%s)" % e.inv_first)

# --- 6. Taylor rule direction -----------------------------------------------------------------------------------------

func _set_macro(e, infl_bp: int, gap_bp: int) -> void:
	e.stats.ind[DE.Ind.INFL_BP] = infl_bp
	e.stats.ind[DE.Ind.OUTPUT_GAP_BP] = gap_bp

func test_econ_l3_taylor_rule_direction(t) -> void:
	var r := _new_econ(15, 2000)
	var e = r[0]
	e.bank.set_rate_auto(true)
	var box := [int(e.news.seq())]
	var r0: int = e.bank.rate_bp()
	_set_macro(e, 1500, 0)
	t.check(int(e.stats.indicator(DE.Ind.INFL_BP)) == 1500, "stats.indicator reads the written inflation")
	e.bank.quarter_meeting(0)
	var r1: int = e.bank.rate_bp()
	t.check(r1 > r0, "high inflation raises the rate (%d -> %d)" % [r0, r1])
	t.check(r1 - r0 <= 100 and r1 % 25 == 0, "a meeting moves at most 100 bp, in 25 bp steps (%d -> %d)" % [r0, r1])
	var up := _of(_new_news(e, box), DE.NewsKind.RATE_CHANGE)
	t.check(up.size() == 1 and int(up[0].cause) == DE.Cause.DEMAND_UP and int(up[0].a) == r0 and int(up[0].b) == r1,
		"RATE_CHANGE (a old, b new) caused by DEMAND_UP: %s" % str(up))
	t.check(not e.bank.why_rate().is_empty(), "why_rate explains the auto rate")

	_set_macro(e, 0, -1500)
	e.bank.quarter_meeting(1)
	var r2: int = e.bank.rate_bp()
	t.check(r2 < r1, "low inflation and a negative output gap cut the rate (%d -> %d)" % [r1, r2])
	var dn := _of(_new_news(e, box), DE.NewsKind.RATE_CHANGE)
	t.check(dn.size() == 1 and int(dn[0].cause) == DE.Cause.DEMAND_DOWN, "RATE_CHANGE caused by DEMAND_DOWN: %s" % str(dn))

	e.bank.set_rate_auto(false)
	_set_macro(e, 3000, 0)
	e.bank.quarter_meeting(2)
	t.check(e.bank.rate_bp() == r2, "manual mode: the meeting leaves the rate alone (%d vs %d)" % [e.bank.rate_bp(), r2])
	t.check(e.check_invariants().is_empty(), "invariants OK: %s" % str(e.check_invariants()))

# --- 7. Credit crunch after big write-offs ---------------------------------------------------------------------------

func test_econ_l3_credit_crunch_after_writeoffs(t) -> void:
	var r := _new_econ(16, 2000)
	var e = r[0]
	var healthy := _active_firm(e, "forager", 1, 20)
	var ha := DE.ACC_FIRM + healthy
	e.bank.lend_to(ha, _payroll_day(e, DE.sector("forager"), 1) * 2, DE.Cause.NONE)
	var other := _active_firm(e, "farm", 1, 20)
	e.bank.lend_to(DE.ACC_FIRM + other, _payroll_day(e, DE.sector("farm"), 1) * 3, DE.Cause.NONE)
	var cond0: int = e.bank.credit_cond_bp()
	var lim0: int = e.bank.credit_limit(ha)
	t.check(lim0 > 0, "the healthy firm has credit room before the losses (%d)" % lim0)
	t.check(int(e.ledger.loan(ha)) > 0, "the healthy firm keeps a loan (so the bank has loans outstanding)")
	# Three borrowers default: 50 000 coins each lent, then written off.
	var wo := 0
	for kind in ["shop", "tavern", "woodcutter"]:
		var v := _active_firm(e, kind, 1, 2)
		var va := DE.ACC_FIRM + v
		e.ledger.lend(va, 50000000, DE.Cause.NONE)
		wo += int(e.ledger.write_off(va, 50000000, DE.Cause.BANKRUPTCY))
	t.check(wo == 150000000 and e.bank.equity() < 0, "the bank took the losses (written off %d, equity %d)" % [wo, e.bank.equity()])
	for d in 6:
		e.bank.day_close(d)
	var cond1: int = e.bank.credit_cond_bp()
	var lim1: int = e.bank.credit_limit(ha)
	t.check(cond1 < cond0 and cond1 >= 3000, "credit conditions tightened (%d -> %d)" % [cond0, cond1])
	t.check(lim1 < lim0, "the healthy firm's credit limit fell (%d -> %d)" % [lim0, lim1])
	t.check(not e.bank.why_rate().is_empty(), "why_rate explains the conditions")
	t.check(e.check_invariants().is_empty(), "invariants OK: %s" % str(e.check_invariants()))

# --- 8. Zoning: order-independent paint, deterministic sites, claims, save/load ---------------------------------------

# v0.2.4 LV-C: sites are 3x3 lots on the home grid (ZERO here). IND holds four lots plus a strip too narrow for one.
const ZRECTS := [[3, 3, 8, 8, DE.Z_IND], [21, 21, 23, 23, DE.Z_COM], [39, 0, 41, 2, DE.Z_RES], [60, 60, 61, 61, DE.Z_FARM],
	[9, 3, 10, 8, DE.Z_IND]]

func _paint_all(z, order: Array) -> void:
	for i in order:
		var q: Array = ZRECTS[i]
		z.paint(int(q[0]), int(q[1]), int(q[2]), int(q[3]), int(q[4]))

func _rect_min(i: int) -> int:
	var q: Array = ZRECTS[i]
	var best := -1
	for y in range(int(q[1]), int(q[3]) + 1):
		for x in range(int(q[0]), int(q[2]) + 1):
			var k := Defs.tkey(x, y)
			if best < 0 or k < best:
				best = k
	return best

func test_econ_l3_zoning_sites_deterministic(t) -> void:
	var a = _new_econ(17, 200, false)[0]
	var b = _new_econ(17, 200, false)[0]
	var si_farm := DE.sector("forager")
	t.check(int(a.zoning.pick_site(si_farm)) == -1, "no zone painted -> -1 (abstract site)")
	_paint_all(a.zoning, [0, 1, 2, 3, 4])
	_paint_all(b.zoning, [3, 4, 1, 0, 2])
	t.check(JSON.stringify(a.zoning.to_dict()) == JSON.stringify(b.zoning.to_dict()), "paint order does not change the save")
	a.zoning.paint(60, 60, 61, 61, DE.Z_NONE)
	b.zoning.paint(61, 61, 60, 60, DE.Z_NONE)
	t.check(int(a.zoning.pick_site(si_farm)) == -1, "farm zone cleared -> -1 again (%d)" % a.zoning.pick_site(si_farm))
	var si_ind := DE.sector("sawmill")
	var si_res := DE.sector("housing")
	var lo := _rect_min(0)
	t.check(int(a.zoning.pick_site(si_ind)) == lo, "lowest industrial lot first (%d vs %d)" % [a.zoning.pick_site(si_ind), lo])
	t.check(int(a.zoning.pick_site(si_res)) == _rect_min(2), "residential site (%d vs %d)" % [a.zoning.pick_site(si_res), _rect_min(2)])
	var zc: PackedInt64Array = a.zoning.zone_counts()
	t.check(zc.size() == DE.Z_COUNT and zc[DE.Z_IND] == 48 and zc[DE.Z_COM] == 9 and zc[DE.Z_RES] == 9 and zc[DE.Z_FARM] == 0,
		"zone_counts %s" % str(zc))
	# Claim every industrial lot one by one: each pick is the lowest free lot's NW tile, never a claimed one.
	var got: Array = []
	for i in 4:
		var c: int = a.zoning.pick_site(si_ind)
		t.check(c >= 0 and not got.has(c), "pick %d returns a fresh free lot (%d)" % [i, c])
		if c < 0:
			break
		got.append(c)
		a.zoning.claim(c)
	var sorted_got := got.duplicate()
	sorted_got.sort()
	t.check(got == sorted_got, "sites come in ascending cell order %s" % str(got))
	t.check(got == [Defs.tkey(3, 3), Defs.tkey(6, 3), Defs.tkey(3, 6), Defs.tkey(6, 6)], "lots on the 3x3 grid %s" % str(got))
	t.check(int(a.zoning.pick_site(si_ind)) == -2, "all industrial lots claimed, the strip holds none -> -2 (%d)" % a.zoning.pick_site(si_ind))
	if got.size() == 4:
		a.zoning.release(int(got[2]))
		t.check(int(a.zoning.pick_site(si_ind)) == int(got[2]), "a released lot is picked again (%d)" % a.zoning.pick_site(si_ind))
		# A claim on any tile of a lot (an old save's single-tile site) blocks the whole lot.
		a.zoning.claim(Defs.tkey(4, 7))
		t.check(int(a.zoning.pick_site(si_ind)) == -2, "a claim inside the lot blocks it (%d)" % a.zoning.pick_site(si_ind))
		a.zoning.release(Defs.tkey(4, 7))
		# Same claims in another order on b -> same save.
		for i in [3, 0, 1]:
			b.zoning.claim(int(got[i]))
		t.check(JSON.stringify(a.zoning.to_dict()) == JSON.stringify(b.zoning.to_dict()), "claim order does not change the save")
	# Save/load idempotent; the reloaded zoning picks the same sites.
	var d1 := JSON.stringify(a.zoning.to_dict())
	var a2 = _reload(a)
	t.check(JSON.stringify(a2.zoning.to_dict()) == d1, "zoning save/load idempotent")
	t.check(a2.canonical() == a.canonical(), "econ canonical identical after load")
	t.check(int(a2.zoning.pick_site(si_ind)) == int(a.zoning.pick_site(si_ind)) and int(a2.zoning.pick_site(si_res)) == _rect_min(2),
		"reloaded zoning picks the same sites")

# --- 9. Save/load mid-project and mid-distress ------------------------------------------------------------------------

func _setup9(seed: int) -> Array:
	var r := _new_econ(seed, 2000)
	var e = r[0]
	e.bank.set_rate(1200)
	for kind in ["forager", "farm", "woodcutter", "shop", "tavern"]:
		_active_firm(e, kind, 1, 20)
	_sinking_firm(e)
	_sinking_firm(e)
	# A founding build with no builder firm in town: the owner's in-house crew works it (bootstrap).
	var fp: int = e.firms.create("housing", -1, OWN)
	var est: int = e.construction.cost_estimate("housing", 1)
	e.ledger.pay_upto(OWN, DE.ACC_FIRM + fp, est + _payroll_day(e, DE.sector("housing"), 1) * 10, DE.Tag.EQUITY_IN, DE.Cause.SHORTAGE)
	var pid: int = e.construction.post(DE.ACC_FIRM + fp, "housing", -1, e.construction.work_hours_for("housing", 1),
		e.construction.materials_for("housing", 1))
	e.firms.start_project(fp, pid, 1, DE.Cause.SHORTAGE, est)
	return [e, r[1], fp, pid]

func _mid(e, pid: int) -> bool:
	var st: Dictionary = e.construction.status(pid)
	if st.is_empty() or String(st.get("state", "")) in ["done", "cancelled"] or int(st.get("done_mh", 0)) <= 0:
		return false
	for fid in int(e.firms.n):
		if e.firms.status_of(fid) == DE.FS_DISTRESS:
			return true
	return false

func test_econ_l3_save_load_mid_project_and_distress(t) -> void:
	var probe = Econ.new()
	t.check(probe.firms.has_method("start_project"), "firms.start_project exists (L3 helper)")
	if not probe.firms.has_method("start_project"):
		return
	var a := _setup9(31)
	var b := _setup9(31)
	var ea = a[0]
	var eb = b[0]
	var pid: int = a[3]
	var hs := -1
	for hh in H * 10:
		_step(ea, a[1])
		_step(eb, b[1])
		if _mid(ea, pid):
			hs = ea.h
			break
	t.check(hs >= 0, "reached a state with the project in progress and a firm in distress (project %s)" % str(ea.construction.status(pid)))
	if hs < 0:
		return
	var eb2 = _reload(eb)
	t.check(eb2.canonical() == eb.canonical(), "load -> identical canonical save mid-project / mid-distress (h=%d)" % hs)
	t.check(JSON.stringify(eb2.construction.status(pid)) == JSON.stringify(eb.construction.status(pid)), "project status survives the load")
	var prog0: int = int(ea.construction.status(pid).get("done_mh", 0))
	for hh in H * 2:
		_step(ea, a[1])
		_step(eb2, b[1])
	t.check(eb2.state_hash() == ea.state_hash(), "reloaded run matches the unbroken run 2 days later")
	t.check(int(ea.construction.status(pid).get("done_mh", 0)) > prog0 or String(ea.construction.status(pid).get("state", "")) == "done",
		"the project kept progressing after the save point")
	t.check(ea.inv_fail == 0 and eb2.inv_fail == 0, "invariants held every hour (%s / %s)" % [ea.inv_first, eb2.inv_first])

# --- 10. Same seed -> same state ---------------------------------------------------------------------------------------

func _det_run(seed: int, marks: Array) -> Array:
	var r := _new_econ(seed, 2000)
	var e = r[0]
	var host = r[1]
	for kind in ["forager", "farm", "shop", "tavern", "builder", "woodcutter"]:
		_active_firm(e, kind, 1, 20)
	_sinking_firm(e)
	var hashes: Array = []
	var last: int = marks[marks.size() - 1]
	for hh in last:
		_step(e, host)
		if marks.has(int(e.h)):
			hashes.append(e.state_hash())
	return [hashes, int(e.ledger.flow(DE.Tag.WAGE, DE.PER_YEAR)), int(e.firms.count()), e.inv_fail, e.inv_first]

func test_econ_l3_same_seed_determinism(t) -> void:
	var marks := [50, 150, 230]   # 230 is past the third quarter end (entry ran three times)
	var a := _det_run(41, marks)
	var b := _det_run(41, marks)
	t.check(a[0] == b[0] and (a[0] as Array).size() == marks.size(), "same seed -> same hash at h %s (%s vs %s)" % [str(marks), str(a[0]), str(b[0])])
	t.check(int(a[1]) > 0, "the run was live: firms paid wages (%d)" % int(a[1]))
	var c := _det_run(42, [230])
	t.check((c[0] as Array).size() == 1 and (a[0] as Array).size() == 3 and c[0][0] != a[0][2], "a different seed differs")
	t.check(int(a[3]) == 0, "invariants held every hour (%s)" % a[4])

# --- 11. CPU at 200 firms / 50k pop -------------------------------------------------------------------------------------

const Prof = preload("res://tools/econ_prof_rest.gd")   # calib_mix_us / scaled_budget: wall-clock budgets scale with the runner

func test_econ_l3_cpu_200_firms_50k(t) -> void:
	var r := _new_econ(51, 50000, false)
	var e = r[0]
	var host = r[1]
	var made := 0
	for i in 200:
		var si: int = i % DE.SECTORS.size()
		if _active_firm(e, String(DE.SECTORS[si].kind), 1 + i % 2, 20) >= 0:
			made += 1
	for hh in H * 2:
		_step(e, host)
	var w0: int = e.ledger.flow(DE.Tag.WAGE, DE.PER_YEAR)
	var slot_sum := F.zeros(DE.SLOTS)
	var slot_max := F.zeros(DE.SLOTS)
	var hours := H * 2
	var cal0: int = Prof.calib_mix_us()
	for hh in hours:
		for k in DE.SLOTS:
			var t0 := Time.get_ticks_usec()
			var s: int = e.run_next_slot(host)
			var dt := Time.get_ticks_usec() - t0
			if s >= 0 and s < DE.SLOTS:
				slot_sum[s] += dt
				slot_max[s] = maxi(slot_max[s], dt)
		if int(e.h) % H == 0:
			_gov_day(e)
	var avg := F.sum(slot_sum) / hours
	var mx := 0
	var mx_s := 0
	for s in DE.SLOTS:
		if slot_max[s] > mx:
			mx = slot_max[s]
			mx_s = s
	var per := ""
	for s in [0, 1, 4, 5, 7]:
		if s < DE.SLOTS:
			per += " slot%d=%d" % [s, slot_sum[s] / hours]
	print("PROFILE L3 avg_us=%d%s max_slot_us=%d (slot %d) (n=%d hours, %d firms, pop %d)"
		% [avg, per, mx, mx_s, hours, made, e.households.pop_total()])
	t.check(made == 200, "200 firms created and activated (%d)" % made)
	t.check(int(e.ledger.flow(DE.Tag.WAGE, DE.PER_YEAR)) > w0, "firms paid wages during the profile")
	t.check(e.check_invariants().is_empty(), "invariants after the profile run: %s" % str(e.check_invariants()))
	var cal: int = mini(cal0, Prof.calib_mix_us())
	var b: int = Prof.scaled_budget(1500, cal)
	t.check(avg < b, "econ hour avg %d us >= %d us (1500 x runner calibration %d / %d; max slot %d us at slot %d)"
		% [avg, b, cal, Prof.CALIB_MIX_REF_US, mx, mx_s])
