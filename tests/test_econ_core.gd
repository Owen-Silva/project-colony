extends RefCounted
## Economy core (lane L1a): fixed-point math, ledger conservation, charter, invariants I1-I4 + I13, commands,
## tick slicing, and the "no float / no RNG / no clock in sim/econ" source scan. Auto-discovered by run_tests.gd.

const DE = preload("res://sim/econ/defs_econ.gd")
const F = preload("res://sim/econ/fixed.gd")
const CE = preload("res://sim/econ/commands_econ.gd")
const Econ = preload("res://sim/econ/econ.gd")
const Ledger = preload("res://sim/econ/ledger.gd")
const Host = preload("res://sim/econ/host_stub.gd")
const Officials = preload("res://sim/econ/officials.gd")

## Test double: the governor is "in office" and owns the rate (exercises the refusal path the real L7 will use).
class FakeGovernor extends "res://sim/econ/officials.gd":
	func owner_role(cmd: Dictionary) -> int:
		var ty := String(cmd.get("type", ""))
		return 0 if (ty == "econ_set_rate" or ty == "econ_set_rate_auto") else -1
	func official_name(_role: int) -> String:
		return "Ada Venn"

func _new_econ(seed: int = 7, pop: int = 2000, nfirms: int = 0):
	var host = Host.new(seed, pop)
	var e = Econ.new()
	e.debug_checks = true
	var why: String = e.charter(host.colony.econ_charter_input(), 0)
	for i in nfirms:
		e.firms.create(DE.SECTORS[i % DE.SECTORS.size()].kind, i, DE.ACC_HH + DE.Cls.OWN)
	return [e, host, why]

## Scripted, deterministic activity on top of the stubs: commands, firm creation, shocks, ledger moves.
func _script_hour(e, host, hour: int) -> void:
	if hour % 50 == 7:
		e.apply_command(CE.set_rate(0, 100 + (hour * 37) % 900), host)
	if hour % 90 == 11:
		e.apply_command(CE.set_tax(0, "sales", -1, (hour * 13) % 3000), host)
	if hour % 120 == 5:
		e.firms.create(DE.SECTORS[hour % DE.SECTORS.size()].kind, hour, DE.ACC_HH + DE.Cls.OWN)
	if hour % 200 == 3:
		e.push_shock(DE.SHOCK_STORM, -1, -2000, 2, DE.Cause.STORM)
	if hour % 24 == 12:
		var lg = e.ledger
		lg.pay_upto(DE.ACC_HH + DE.Cls.OWN, DE.ACC_GOV, 1000 + hour, DE.Tag.TAX_INCOME, DE.Cause.TAX)
		lg.lend(DE.ACC_GOV, 500 + hour % 300, DE.Cause.GOV_SPEND)
		lg.transfer(DE.ACC_GOV, DE.ACC_HH + DE.Cls.LAB, 700, DE.Tag.WAGE_PUBLIC, DE.Cause.NONE)
		lg.repay(DE.ACC_GOV, 200, DE.Cause.NONE)

func _run_hours(e, host, from_h: int, to_h: int) -> void:
	for hh in range(from_h, to_h):
		_script_hour(e, host, hh)
		e.hour(host)

# --- Fixed-point helpers ---------------------------------------------------------------------------------------------

func test_econ_fixed_rounding(t) -> void:
	t.check(F.mulbp(1, 5000) == 1, "mulbp 0.5 rounds up: %d" % F.mulbp(1, 5000))
	t.check(F.mulbp(-1, 5000) == -1, "mulbp -0.5 rounds away from zero: %d" % F.mulbp(-1, 5000))
	t.check(F.mulbp(3, 3333) == 1 and F.mulbp(-3, 3333) == -1, "mulbp small values")
	t.check(F.mulbp(12345, 10000) == 12345 and F.mulbp(-12345, 10000) == -12345, "mulbp identity")
	t.check(F.divr(7, 2) == 4 and F.divr(-7, 2) == -4 and F.divr(7, -2) == -4 and F.divr(-7, -2) == 4, "divr half away")
	t.check(F.divr(5, 3) == 2 and F.divr(4, 3) == 1 and F.divr(-4, 3) == -1, "divr rounding")
	t.check(F.divr(5, 0) == 0, "divr by zero is 0")
	t.check(F.divf(-7, 2) == -4 and F.divf(7, 2) == 3 and F.divf(-6, 2) == -3, "divf floors")
	t.check(F.ratio_bp(1, 3) == 3333 and F.ratio_bp(2, 3) == 6667 and F.ratio_bp(1, 0) == 0, "ratio_bp")
	t.check(F.ema(1000, 2000, 5000) == 1500 and F.ema(1000, 0, 2500) == 750, "ema")
	t.check(F.step_toward(1000, 2000, 500) == 1050 and F.step_toward(1000, 1010, 500) == 1010, "step_toward up, no overshoot")
	t.check(F.step_toward(1000, 0, 500) == 950 and F.step_toward(3, 0, 1) == 2, "step_toward down, min step 1")
	var sq_ok := true
	for n in [0, 1, 2, 3, 4, 15, 16, 17, 99, 100, 101, 1000000, 999999999999, 1 << 52]:
		var r := F.isqrt(n)
		if r * r > n or (r + 1) * (r + 1) <= n:
			sq_ok = false
	t.check(sq_ok, "isqrt floor")
	t.check(F.hash3(7, 3, DE.NS_FIRM_TRAIT) == F.hash3(7, 3, DE.NS_FIRM_TRAIT), "hash3 stable")
	t.check(F.hash3(7, 3, DE.NS_FIRM_TRAIT) != F.hash3(7, 3, DE.NS_NAME), "hash3 namespaces differ")
	var in_range := true
	for i in 200:
		var v := F.hash_range(99, i, DE.NS_FIRM_TRAIT, DE.TRAIT_EFF_MIN, DE.TRAIT_EFF_MAX)
		if v < DE.TRAIT_EFF_MIN or v > DE.TRAIT_EFF_MAX:
			in_range = false
	t.check(in_range, "hash_range bounds")

func test_econ_fixed_largest_remainder(t) -> void:
	var a := F.alloc_largest_remainder(10, PackedInt64Array([1, 1, 1]))
	t.check(a[0] == 4 and a[1] == 3 and a[2] == 3, "ties go to the lower index: %s" % [a])
	var b := F.alloc_largest_remainder(7, PackedInt64Array([5000, 3000, 2000]))
	t.check(F.sum(b) == 7 and b[0] == 4 and b[1] == 2 and b[2] == 1, "largest remainder 7 over 50/30/20: %s" % [b])
	var c := F.alloc_largest_remainder(5, PackedInt64Array([0, 0]))
	t.check(F.sum(c) == 0, "zero weights give nothing")
	var d := F.alloc_largest_remainder(1000003, PackedInt64Array([3, 0, 7, 11, 1]))
	t.check(F.sum(d) == 1000003 and d[1] == 0, "sum preserved, zero weight gets 0")

## The fast largest remainder (native sort + cut-off) == the plain rule (sort by remainder desc, ties to the lower
## index, one unit each) on 3000 hash-generated cases incl. zero/negative weights, ties and huge totals.
func test_econ_fixed_largest_remainder_matches_reference(t) -> void:
	var bad := 0
	var first := ""
	for k in 3000:
		var n: int = 1 + F.hash3(k, 1, 77) % 40
		var w := PackedInt64Array()
		for i in n:
			var x: int = F.hash3(k, i, 78) % (7 if k % 3 == 0 else 100000)
			w.append(x - 1 if k % 5 == 0 else x)
		var total: int = F.hash3(k, 0, 79) % (50 if k % 2 == 0 else 1000000007)
		var got := F.alloc_largest_remainder(total, w)
		var want := _ref_alloc(total, w)
		if got != want:
			bad += 1
			if first == "":
				first = "total %d w %s: %s vs %s" % [total, w, got, want]
	t.check(bad == 0, "fast largest remainder == reference in 3000 cases (%d differ; %s)" % [bad, first])

static func _ref_alloc(total: int, weights: PackedInt64Array) -> PackedInt64Array:
	var n := weights.size()
	var out := F.zeros(n)
	var wsum := 0
	for x in weights:
		wsum += maxi(0, x)
	if wsum <= 0 or total <= 0:
		return out
	var rem: Array = []
	var given := 0
	for i in n:
		var p: int = total * maxi(0, weights[i])
		out[i] = p / wsum
		given += out[i]
		if weights[i] > 0:
			rem.append([p % wsum, i])
	rem.sort_custom(func(a, b) -> bool: return a[0] > b[0] or (a[0] == b[0] and a[1] < b[1]))
	for k in total - given:
		out[rem[k][1]] += 1
	return out

## ledger.settle (one call per cleared good) == the pairwise transfer walk it replaces: same balances and flows on
## 500 hash-generated batches, incl. an account on both sides (fallback walk) and per-buyer tags.
func test_econ_ledger_settle_matches_transfers(t) -> void:
	var bad := 0
	var first := ""
	for k in 500:
		var a = Ledger.new()
		var b = Ledger.new()
		for acct in range(2, 16):
			a.charter_grant(acct, 1000000, DE.Cause.CHARTER)
			b.charter_grant(acct, 1000000, DE.Cause.CHARTER)
		var buyers := PackedInt64Array()
		var sellers := PackedInt64Array()
		for acct in range(2, 16):
			if F.hash3(k, acct, 90) % 3 == 0:
				buyers.append(acct)
			if F.hash3(k, acct, 91) % (2 if k % 4 == 0 else 3) == 0 and (k % 4 == 0 or not buyers.has(acct)):
				sellers.append(acct)
		if buyers.is_empty() or sellers.is_empty():
			continue
		var units := 1 + F.hash3(k, 0, 92) % 200
		var bw := PackedInt64Array()
		for i in buyers.size():
			bw.append(F.hash3(k, i, 93) % 50)
		var sw := PackedInt64Array()
		for j in sellers.size():
			sw.append(F.hash3(k, j, 94) % 50)
		var got := F.alloc_largest_remainder(units, bw)
		var out := F.alloc_largest_remainder(units, sw)
		if F.sum(got) != units or F.sum(out) != units:
			continue
		var p := 100 + k
		var pay := PackedInt64Array()
		var tags := PackedInt64Array()
		var causes := PackedInt64Array()
		for i in buyers.size():
			pay.append(got[i] * p)
			tags.append(DE.Tag.SALE_B2B if i % 2 == 0 else DE.Tag.CAPEX)
			causes.append(DE.Cause.DEMAND_UP)
		var recv := PackedInt64Array()
		for j in sellers.size():
			recv.append(out[j] * p)
		var per_buyer := k % 2 == 1
		if per_buyer:
			a.settle(buyers, pay, sellers, recv, -1, -1, tags, causes)
		else:
			a.settle(buyers, pay, sellers, recv, DE.Tag.SALE_CONSUMER, DE.Cause.DEMAND_UP)
		var i := 0
		var j := 0
		var bi: int = pay[0]
		var sj: int = recv[0]
		while i < buyers.size() and j < sellers.size():
			if bi == 0:
				i += 1
				if i < buyers.size():
					bi = pay[i]
				continue
			if sj == 0:
				j += 1
				if j < sellers.size():
					sj = recv[j]
				continue
			var amt: int = mini(bi, sj)
			b.transfer(buyers[i], sellers[j], amt, tags[i] if per_buyer else DE.Tag.SALE_CONSUMER, DE.Cause.DEMAND_UP)
			bi -= amt
			sj -= amt
		var same := true
		for acct in range(0, 16):
			same = same and a.bal(acct) == b.bal(acct)
		for tg in DE.TAG_COUNT:
			same = same and a.flow(tg, DE.PER_DAY) == b.flow(tg, DE.PER_DAY) and a.flow(tg, DE.PER_YEAR) == b.flow(tg, DE.PER_YEAR)
		if not same:
			bad += 1
			if first == "":
				first = "case %d buyers %s sellers %s" % [k, buyers, sellers]
	t.check(bad == 0, "settle == pairwise transfers in every case (%d differ; %s)" % [bad, first])

func test_econ_defs_tables(t) -> void:
	t.check(DE.GOOD_IDS.size() == DE.G and DE.GOOD_NAMES.size() == DE.G and DE.GOOD_CHAIN.size() == DE.G
		and DE.GOOD_SERVICE.size() == DE.G and DE.GOOD_BASE.size() == DE.G, "goods tables are G long")
	t.check(DE.TAG_IDS.size() == DE.TAG_COUNT and DE.CAUSE_IDS.size() == DE.CAUSE_COUNT
		and DE.IND_IDS.size() == DE.IND_COUNT and DE.NEWS_IDS.size() == DE.NewsKind.size(), "id tables match enums")
	t.check(DE.Cause.size() == DE.CAUSE_COUNT and DE.CAUSE_COUNT == 43 and DE.Cause.SENTIMENT == 34
		and DE.Cause.DEFICIT == 35 and DE.CAUSE_IDS[DE.Cause.DEFICIT] == "deficit", "DEFICIT follows the 35 saved causes")
	t.check(DE.ROLES.size() == DE.ROLE_COUNT and DE.ROLE_IDS.size() == DE.ROLE_COUNT, "roles tables")
	for i in DE.ROLE_COUNT:
		t.check(DE.ROLES[i].id == DE.ROLE_IDS[i], "role %d id order" % i)
		for ty in DE.ROLES[i].cmds:
			t.check(CE.TYPES.has(ty), "role %s owns a real command %s" % [DE.ROLE_IDS[i], ty])
	t.check(DE.ACC_FIXED == DE.ACC_OFFICIAL + DE.OFFICIAL_SLOTS and DE.ROLE_COUNT <= DE.OFFICIAL_SLOTS, "account layout")
	for s in DE.SECTORS:
		t.check(DE.good(s.out) >= 0, "sector %s makes a known good" % s.kind)
		for p in s["in"]:
			t.check(DE.good(p[0]) >= 0, "sector %s input %s known" % [s.kind, p[0]])
	var p1 := DE.base_prices()
	var p2 := DE.base_prices()
	var ok := p1 == p2
	for g in DE.G:
		if p1[g] < DE.PRICE_MIN:
			ok = false
	t.check(ok, "base prices deterministic and >= PRICE_MIN: %s" % [p1])
	t.check(DE.needs_cost(p1, 1) > 0 and DE.needs_cost(p1, 3) > DE.needs_cost(p1, 1), "needs cost grows with tiers")

# --- Ledger ------------------------------------------------------------------------------------------------------------

## 10k seeded random operations of every kind; I1 checked after each one, zero tolerance.
func test_econ_ledger_conservation_10k(t) -> void:
	var lg = Ledger.new()
	var rng := RandomNumberGenerator.new()
	rng.seed = 424242
	lg.charter_grant(DE.ACC_GOV, 5_000_000, DE.Cause.CHARTER)
	for c in DE.CLS_COUNT:
		lg.charter_grant(DE.ACC_HH + c, 1_000_000, DE.Cause.CHARTER)
	var firms_open: Array = []
	var next_fid := 0
	var first_fail := ""
	var ops := 0
	for i in 10000:
		var accts: Array = [DE.ACC_GOV, DE.ACC_BANK, DE.ACC_HH, DE.ACC_HH + 1, DE.ACC_HH + 2, DE.ACC_HH + 3,
			DE.ACC_FOREIGN, DE.ACC_OFFICIAL + 2]
		for f in firms_open:
			accts.append(DE.ACC_FIRM + f)
		var a: int = accts[rng.randi() % accts.size()]
		var b: int = accts[rng.randi() % accts.size()]
		var amt := rng.randi_range(0, 200_000)
		var op := rng.randi() % 9
		match op:
			0, 1:
				lg.transfer(a, b, amt, rng.randi() % DE.TAG_COUNT, rng.randi() % DE.CAUSE_COUNT)
			2:
				lg.pay_upto(a, b, amt, DE.Tag.SALE_CONSUMER, DE.Cause.DEMAND_UP)
			3:
				lg.lend(a, amt, DE.Cause.CREDIT_EASY)
			4:
				lg.repay(a, amt, DE.Cause.NONE)
			5:
				lg.write_off(a, amt / 2, DE.Cause.BANKRUPTCY)
			6:
				var fid: int = next_fid
				if firms_open.size() < 40:
					next_fid += 1
					if lg.open_firm(fid) >= 0:
						firms_open.append(fid)
						lg.transfer(DE.ACC_HH + DE.Cls.OWN, DE.ACC_FIRM + fid, amt, DE.Tag.EQUITY_IN, DE.Cause.DEMAND_UP)
			7:
				if not firms_open.is_empty():
					var f2: int = firms_open[rng.randi() % firms_open.size()]
					var ac: int = DE.ACC_FIRM + f2
					lg.repay(ac, lg.loan(ac), DE.Cause.NONE)
					lg.write_off(ac, lg.loan(ac), DE.Cause.BANKRUPTCY)
					var cash: int = lg.bal(ac)
					if cash > 0:
						lg.transfer(ac, DE.ACC_HH + DE.Cls.OWN, cash, DE.Tag.LIQUIDATION, DE.Cause.BANKRUPTCY)
					elif cash < 0:
						lg.transfer(DE.ACC_HH + DE.Cls.OWN, ac, -cash, DE.Tag.LIQUIDATION, DE.Cause.BANKRUPTCY)
					if lg.close_firm(f2):
						firms_open.erase(f2)
			8:
				lg.roll([DE.PER_DAY, DE.PER_QUARTER, DE.PER_YEAR][rng.randi() % 3])
		ops += 1
		# The money identity after every op (zero tolerance); the full check (limits, loans, closed accounts) every 25.
		if lg.money_supply() != lg.charter_total + lg.loans_total + lg.written_off_total and first_fail == "":
			first_fail = "op %d (%d): money %d != %d" % [i, op, lg.money_supply(), lg.charter_total + lg.loans_total + lg.written_off_total]
		if i % 25 == 24 or i == 9999:
			var f: Array = lg.check()
			if not f.is_empty() and first_fail == "":
				first_fail = "op %d (%d): %s" % [i, op, f[0]]
	t.check(first_fail == "", "I1 held over %d ops: %s" % [ops, first_fail])
	t.check(lg.money_supply() == lg.charter_total + lg.loans_total + lg.written_off_total, "final identity")
	t.check(lg.written_off_total > 0 and lg.loans_total > 0, "every op kind ran (write-offs %d, loans %d)" % [lg.written_off_total, lg.loans_total])
	# The check must catch a direct (unledgered) write.
	var d: Dictionary = lg.to_dict()
	d.bal[DE.ACC_GOV] = int(d.bal[DE.ACC_GOV]) + 1
	var lg2 = Ledger.new()
	lg2.from_dict(d)
	t.check(not lg2.check().is_empty(), "a minted mill outside the ledger API is caught")
	# Save round trip through JSON keeps every number.
	var lg3 = Ledger.new()
	lg3.from_dict(JSON.parse_string(JSON.stringify(lg.to_dict())))
	t.check(JSON.stringify(lg3.to_dict(), "", true) == JSON.stringify(lg.to_dict(), "", true) and lg3.check().is_empty(),
		"ledger JSON round trip")

func test_econ_ledger_rules(t) -> void:
	var lg = Ledger.new()
	lg.charter_grant(DE.ACC_GOV, 1000, DE.Cause.CHARTER)
	t.check(lg.pay_upto(DE.ACC_GOV, DE.ACC_BANK, 5000, DE.Tag.MISC, DE.Cause.NONE) == 1000, "pay_upto stops at the balance")
	t.check(lg.pay_upto(DE.ACC_GOV, DE.ACC_BANK, 5000, DE.Tag.MISC, DE.Cause.NONE) == 0, "nothing left to pay")
	t.check(lg.repay(DE.ACC_BANK, 50, DE.Cause.NONE) == 0, "repay without a loan does nothing")
	lg.lend(DE.ACC_GOV, 300, DE.Cause.NONE)
	t.check(lg.loan(DE.ACC_GOV) == 300 and lg.bal(DE.ACC_GOV) == 300, "lend mints into the borrower")
	t.check(lg.flow(DE.Tag.LEND, DE.PER_DAY) == 300, "flows by tag")
	lg.roll(DE.PER_DAY)
	t.check(lg.flow(DE.Tag.LEND, DE.PER_DAY) == 0 and lg.flow(DE.Tag.LEND, DE.PER_PREV_DAY) == 300, "roll day")
	t.check(lg.open_firm(3) == DE.ACC_FIRM + 3 and lg.is_open(DE.ACC_FIRM + 3), "open firm account")
	lg.transfer(DE.ACC_BANK, DE.ACC_FIRM + 3, 10, DE.Tag.MISC, DE.Cause.NONE)
	t.check(not lg.close_firm(3), "a firm with cash cannot close")
	lg.transfer(DE.ACC_FIRM + 3, DE.ACC_BANK, 10, DE.Tag.MISC, DE.Cause.NONE)
	t.check(lg.close_firm(3) and not lg.is_open(DE.ACC_FIRM + 3), "empty firm closes")
	t.check(lg.check().is_empty(), "rules kept I1: %s" % [lg.check()])
	t.check(lg.journal_tail(3).size() == 3 and lg.journal_tail(1)[0].tag == "misc", "journal tail newest first")

# --- Facade: charter, invariants, save, determinism ---------------------------------------------------------------

func test_econ_charter_seeds_state(t) -> void:
	var r: Array = _new_econ(7, 2000)
	var e = r[0]
	t.check(r[2] == "" and e.chartered(), "charter ok: %s" % r[2])
	t.check(e.households.pop_total() == 2000, "pop kept: %d" % e.households.pop_total())
	t.check(e.households.pop(DE.Cls.OWN) == 40, "owners = 2 %%: %d" % e.households.pop(DE.Cls.OWN))
	var jobs := 0
	for c in DE.WORK_CLS:
		jobs += e.households.emp(c)
	t.check(jobs == 1000, "public jobs become employment: %d" % jobs)
	t.check(e.ledger.bal(DE.ACC_GOV) == e.gov.public_payroll_day() * DE.CHARTER_GOV_DAYS and e.ledger.bal(DE.ACC_GOV) > 0,
		"treasury = 60 days of payroll")
	t.check(e.ledger.bal(DE.ACC_HH + DE.Cls.OWN) > e.ledger.bal(DE.ACC_HH + DE.Cls.LAB), "owners hold the most")
	t.check(e.ledger.loans_total == 0 and e.ledger.charter_total == e.ledger.money_supply(), "only charter money exists")
	t.check(e.check_invariants().is_empty(), "I1-I3 at charter: %s" % [e.check_invariants()])
	t.check(e.currency.name() != "" and e.currency.symbol().length() == 3, "currency %s (%s)" % [e.currency.name(), e.currency.symbol()])
	t.check(e.news.seq() == 1 and e.news.headlines(1)[0].kind == DE.NewsKind.CHARTER, "charter logged")
	t.check(e.charter({"pop": 10}, 0) != "", "second charter refused")
	var e2 = Econ.new()
	t.check(e2.charter({"pop": 0}, 0) != "" and not e2.chartered(), "empty town refused")

func test_econ_invariants_hold_and_detect(t) -> void:
	var r: Array = _new_econ(11, 5000, 30)
	var e = r[0]
	var host = r[1]
	_run_hours(e, host, 0, 24 * 40)
	t.check(e.inv_fail == 0, "I1-I3 every hour for 40 days: %s" % e.inv_first)
	t.check(e.h == 24 * 40 and e.firms.count() >= 30, "hours %d firms %d" % [e.h, e.firms.count()])
	# Each check must fire when its rule is broken.
	e.firms.inv_out[0] = -1
	t.check(str(e.check_invariants()).contains("I2"), "I2 catches negative inventory")
	e.firms.inv_out[0] = 0
	e.ledger.transfer(DE.ACC_FIRM + 0, DE.ACC_GOV, e.ledger.bal(DE.ACC_FIRM + 0) + 5, DE.Tag.MISC, DE.Cause.NONE)
	t.check(str(e.check_invariants()).contains("not in distress"), "I2 catches negative cash outside distress")
	e.firms.status[0] = DE.FS_DISTRESS
	t.check(not str(e.check_invariants()).contains("I2"), "negative cash is fine in distress")
	e.households.emp_c[0] = e.households.lf_c[0] + 1
	t.check(str(e.check_invariants()).contains("I3"), "I3 catches emp > lf")

func test_econ_save_roundtrip_idempotent(t) -> void:
	var r: Array = _new_econ(3, 3000, 12)
	var e = r[0]
	var host = r[1]
	_run_hours(e, host, 0, 24 * 15 + 5)
	for i in 3:
		e.run_next_slot(host)            # stop mid-hour: phase_next and shocks must survive too
	e.push_shock(DE.SHOCK_FIRE, 2, -5000, 5, DE.Cause.FIRE)
	var before: int = e.state_hash()
	var text := JSON.stringify(e.to_dict())
	var e2 = Econ.new()
	e2.from_dict(JSON.parse_string(text))
	t.check(e2.state_hash() == before, "I13 load -> same hash")
	t.check(e2.canonical() == e.canonical(), "I13 canonical text identical")
	t.check(e2.phase_next == 3 and e2.shocks.size() == 1, "mid-hour state kept")
	var s: Dictionary = e2.to_dict()
	t.check(not s.has("snapshot") and not s.has("inv_fail") and not s.has("refusals"), "no derived/view field saved")
	var u = Econ.new()
	var e3 = Econ.new()
	e3.from_dict(JSON.parse_string(JSON.stringify(u.to_dict())))
	t.check(not e3.chartered() and JSON.stringify(e3.to_dict()) == JSON.stringify({"v": 1, "chartered": false}), "unchartered round trip")
	var pop_now: int = e.indicator(DE.Ind.POP)       # migration moves pop, so compare with the saved state, not 3000
	t.check(e2.snapshot().chartered and pop_now > 0 and e2.snapshot().ind.pop == pop_now, "snapshot rebuilt after load (%d vs %d)" % [e2.snapshot().ind.pop, pop_now])

## Before DEFICIT each row was 35 wide. Give every cell a different count so a shift between rows shows up.
func test_econ_save_old_cause_tallies(t) -> void:
	var p: Array = _new_econ()
	var old: Dictionary = p[0].to_dict()
	old.labor.lay_d = range(1, 1 + DE.WORK_CLS * 35)
	old.labor.lay_w = range(201, 201 + DE.WORK_CLS * 35)
	old.stats.fev_w = range(401, 401 + 3 * 35)
	old.hh.migr_w = range(-35, 0)
	var e = Econ.new()
	e.from_dict(JSON.parse_string(JSON.stringify(old)))
	var saved: Dictionary = e.to_dict()
	for pair in [["labor", "lay_d"], ["labor", "lay_w"], ["stats", "fev_w"], ["hh", "migr_w"]]:
		var before: Array = old[pair[0]][pair[1]]
		var after: Array = saved[pair[0]][pair[1]]
		var want: Array = []
		for i in range(0, before.size(), 35):
			want.append_array(before.slice(i, i + 35))
			for _z in DE.CAUSE_COUNT - 35:
				want.append(0)
		t.check(after == want, "%s: all 35 counts kept and a zero for each newer cause in each row" % pair[1])
	var e2 = Econ.new()
	e2.from_dict(JSON.parse_string(JSON.stringify(saved)))
	t.check(e2.state_hash() == e.state_hash(), "I13 padded cause tallies survive save and load")

## I4: same seed and script, one run saved/loaded at day 30, identical hashes at days 30, 60, 120.
func test_econ_determinism_with_reload(t) -> void:
	var a: Array = _new_econ(21, 4000, 10)
	var b: Array = _new_econ(21, 4000, 10)
	var ea = a[0]
	var eb = b[0]
	var marks := [30, 60, 120]
	var prev := 0
	var ok := true
	var msg := ""
	for m in marks:
		_run_hours(ea, a[1], prev * 24, m * 24)
		_run_hours(eb, b[1], prev * 24, m * 24)
		if m == 30:
			var e3 = Econ.new()
			e3.debug_checks = true
			e3.from_dict(JSON.parse_string(JSON.stringify(eb.to_dict())))
			eb = e3
		if ea.state_hash() != eb.state_hash():
			ok = false
			msg += " day %d differs;" % m
		prev = m
	t.check(ok, "I4 identical hashes at days 30/60/120:%s" % msg)
	t.check(ea.inv_fail == 0 and eb.inv_fail == 0, "invariants held in both runs")
	var c: Array = _new_econ(22, 4000, 10)
	_run_hours(c[0], c[1], 0, 24 * 30)
	t.check(c[0].state_hash() != ea.state_hash(), "a different seed gives a different state")

## Ticking every sim tick (slots spread over ticks 0..7 of each hour) == hour() == run_next_slot(), incl. a load mid-hour.
func test_econ_tick_slicing_matches_hour(t) -> void:
	var a: Array = _new_econ(5, 1500, 5)
	var b: Array = _new_econ(5, 1500, 5)
	var ea = a[0]
	var eb = b[0]
	ea.apply_command(CE.set_rate(0, 777), a[1])
	eb.apply_command(CE.set_rate(0, 777), b[1])
	for i in 75:
		ea.hour(a[1])
	var calls := 0
	for tk in range(0, 75 * DE.HOUR_TICKS):
		if tk == 40 * DE.HOUR_TICKS + 4:                # load in the middle of an hour (slots 0-3 done)
			var e3 = Econ.new()
			e3.from_dict(JSON.parse_string(JSON.stringify(eb.to_dict())))
			eb = e3
		eb.tick(b[1], tk)
		calls += 1
	t.check(eb.h == 75 and eb.phase_next == 0, "75 hours by ticking %d sim ticks (h=%d)" % [calls, eb.h])
	t.check(ea.state_hash() == eb.state_hash(), "tick slicing == hour()")
	var c: Array = _new_econ(5, 1500, 5)
	var ec = c[0]
	ec.charter_tick = 0
	ec.tick(c[1], 3)
	t.check(ec.phase_next == 0, "a chartered econ waits for slot 0 of the next hour")

# --- Commands -----------------------------------------------------------------------------------------------------------

func test_econ_commands(t) -> void:
	var host = Host.new(9, 800)
	var e = Econ.new()
	t.check(e.apply_command(CE.set_rate(0, 500), host) != "", "levers refused before the charter")
	t.check(e.apply_command(CE.charter(0), host) == "" and e.chartered(), "charter by command through the host")
	t.check(e.apply_command(CE.charter(0), host) != "", "charter twice refused")
	t.check(e.apply_command(CE.set_rate(0, 650), host) == "" and e.bank.rate_bp() == 650, "set_rate")
	t.check(e.news.headlines(1)[0].kind == DE.NewsKind.RATE_CHANGE and e.news.headlines(1)[0].a == DE.RATE_START_BP,
		"rate change logged with its cause and old value")
	t.check(e.apply_command(CE.set_rate(0, 9000), host) != "" and e.bank.rate_bp() == 650, "rate above max refused")
	t.check(e.apply_command(CE.set_tax(0, "sales", -1, 3001), host) != "", "tax over cap refused")
	t.check(e.apply_command(CE.set_tax(0, "income", 2, 3300), host) == "" and e.gov.tax_cls[2] == 3300, "class income tax")
	t.check(e.apply_command(CE.zone_paint(0, 0, 0, 9, 9, DE.Z_RES), host) == "" and e.zoning.zone_at(5, 5) == DE.Z_RES, "zoning")
	t.check(e.apply_command(CE.zone_paint(0, 0, 0, 500, 500, DE.Z_RES), host) != "", "zone area cap")
	t.check(e.apply_command(CE.set_reserve(0, "planks", 80), host) == "", "reserve by Defs res id")
	t.check(e.apply_command(CE.set_reserve(0, "unobtainium", 80), host) != "", "unknown good refused")
	t.check(e.apply_command(CE.post_contract(0, {"kind": "supply", "budget": 50000, "good": "planks", "qty": 10, "days": 6}), host) == "" and e.contracts.items.size() == 1, "post contract")
	t.check(e.apply_command(CE.post_contract(0, {"kind": "road"}), host) != "", "contract without budget refused")
	t.check(e.apply_command(CE.hire_official(0, "governor", 99), host) != "", "a candidate not on the shortlist is refused")
	t.check(e.apply_command(CE.hire_official(0, "emperor", 0), host) != "", "unknown role refused")
	t.check(e.apply_command({"type": "econ_teleport", "tick": 0}, host) != "", "unknown type refused")
	# JSON-shaped command (ints as floats) still validates.
	var j: Dictionary = JSON.parse_string(JSON.stringify(CE.set_benefit(5, 4321)))
	t.check(e.apply_command(j, host) == "" and e.gov.benefit == 4321, "JSON command recast")
	var all_ok := true
	for ty in CE.TYPES:
		if not CE.validate({"type": ty}).length() > 0:
			all_ok = false
	t.check(all_ok, "every type refuses a command with no fields")

## Lever ownership (v0.2.1 overrule): the player's command goes through over an owned lever; only another
## official's command (a different "by") is refused, with a structured, role-carrying refusal.
func test_econ_official_lever_refusal(t) -> void:
	var r: Array = _new_econ(4, 1000)
	var e = r[0]
	var host = r[1]
	e.officials = FakeGovernor.new()
	e.officials.bind(e)
	e.officials.reset()
	var cmd := CE.set_rate(0, 900)
	var own: Dictionary = e.lever_owner(cmd)
	t.check(own.get("role_id", "") == "governor" and own.get("official", "") == "Ada Venn" and String(own.get("reason", "")) != "",
		"lever_owner names the role and official: %s" % [own])
	var other := CE.set_rate(0, 700)
	other["by"] = 1
	var why: String = e.apply_command(other, host)
	t.check(why != "" and e.bank.rate_bp() == DE.RATE_START_BP, "another official is refused on the governor's lever")
	t.check(e.refusals.size() == 1 and e.refusals[0].role == 0 and e.refusals[0].cmd.type == "econ_set_rate", "refusal queued for the UI")
	t.check(e.apply_command(cmd, host) == "" and e.bank.rate_bp() == 900, "the player overrules: the command goes through")
	t.check(e.refusals.size() == 1, "an overrule is not a refusal")
	t.check(e.lever_owner(CE.set_tax(0, "sales", -1, 100)).is_empty(), "other levers stay with the player")
	t.check(e.apply_official(0, cmd) == "" and e.bank.rate_bp() == 900, "the official pulls the same lever")
	t.check(e.news.headlines(1)[0].kind == DE.NewsKind.OFFICIAL_DECISION, "official decision logged")

# --- Source scan ---------------------------------------------------------------------------------------------------------

## No floats, RNG or wall clock in sim/econ (model 11.3 rule 1). Strings and comments are stripped first.
func test_econ_no_float_rng_clock_in_sim_econ(t) -> void:
	var dir := DirAccess.open("res://sim/econ")
	t.check(dir != null, "sim/econ exists")
	if dir == null:
		return
	var banned := RegEx.new()
	banned.compile("\\b(float|randf|randi|randf_range|randi_range|randomize|RandomNumberGenerator|Time|OS|sqrt|pow|exp|sin|cos|tan|lerp|lerpf|INF|NAN|PI|TAU|Vector2|Vector3|snapped|floor|ceil|round|fmod|fposmod)\\b")
	var flit := RegEx.new()
	flit.compile("(?<![\\w.])(\\d+\\.\\d*|\\.\\d+)(e[+-]?\\d+)?(?![\\w.])|\\b\\d+e[+-]?\\d+\\b")
	var strs := RegEx.new()
	strs.compile("\"(\\\\.|[^\"\\\\])*\"")
	var files := 0
	var hits: Array = []
	for f in dir.get_files():
		if not f.ends_with(".gd"):
			continue
		files += 1
		var src := FileAccess.get_file_as_string("res://sim/econ/" + f)
		var ln := 0
		for line in src.split("\n"):
			ln += 1
			var code := strs.sub(line, "\"\"", true)
			var hashp := code.find("#")
			if hashp >= 0:
				code = code.substr(0, hashp)
			var m := banned.search(code)
			if m != null:
				hits.append("%s:%d %s" % [f, ln, m.get_string()])
			var m2 := flit.search(code)
			if m2 != null:
				hits.append("%s:%d float literal %s" % [f, ln, m2.get_string()])
	t.check(files >= 20, "scanned %d files" % files)
	t.check(hits.is_empty(), "no float/RNG/clock in sim/econ: %s" % [hits])
	# The scanner itself must catch what it claims to.
	t.check(banned.search("var x: float = 1") != null and flit.search("var y := 0.5") != null
		and banned.search("var r = randi()") != null and flit.search("a.b.c(3)") == null, "scanner self-check")
