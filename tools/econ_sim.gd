extends SceneTree
## Headless economy-only harness (model 13.2). No world, no agents: a synthetic colony (sim/econ/host_stub.gd) is
## chartered and the economy runs hour by hour through Econ.hour(). Prints yearly CSV rows per seed and one summary
## line per seed, then "OK N seeds" / "FAIL k of N seeds" (FAIL = an invariant broke at least once).
##   godot --headless --path . -s tools/econ_sim.gd -- --seeds=1..20 --years=100 --policy=hands_off --pop=2000
## Options: --seeds=A..B | A,B,C   --years=N   --policy=hands_off|taylor|stimulus|austerity|hostile_0..hostile_5
##          --pop=N   --firms=N (stub firms created at the charter)   --out=DIR (CSV per seed; default: stdout only)
##          --profile (time every slot; debug checks off while timing)   --no-checks   --quiet (no CSV on stdout)
##          --synth[=K] (L2: K synthetic producers per sector + a stand-in payroll/tax/benefit government and owner
##          investment, so markets, households and labour have a circular flow before L3/L4 land; harness only)
## Long runs (100 years x many seeds) go through cloudtest, not Owen's laptop.

const DE = preload("res://sim/econ/defs_econ.gd")
const CE = preload("res://sim/econ/commands_econ.gd")
const Econ = preload("res://sim/econ/econ.gd")
const Host = preload("res://sim/econ/host_stub.gd")

var opt := {"seeds": [1], "years": 5, "policy": "hands_off", "pop": 2000, "firms": 0, "out": "", "profile": false,
	"checks": true, "quiet": false, "synth": 0}

func _init() -> void:
	_parse(OS.get_cmdline_user_args())
	var fails := 0
	var prof_hours := PackedInt64Array()
	var prof_slot_max := PackedInt64Array()
	prof_slot_max.resize(DE.SLOTS)
	prof_slot_max.fill(0)
	for seed in opt.seeds:
		if _run_seed(int(seed), prof_hours, prof_slot_max) > 0:
			fails += 1
	if opt.profile:
		_report_profile(prof_hours, prof_slot_max)
	var n: int = opt.seeds.size()
	print("OK %d seeds" % n if fails == 0 else "FAIL %d of %d seeds" % [fails, n])
	quit(0 if fails == 0 else 1)

func _parse(args: PackedStringArray) -> void:
	for a in args:
		var kv := a.trim_prefix("--").split("=", true, 1)
		var k := kv[0]
		var v := kv[1] if kv.size() > 1 else ""
		match k:
			"seeds":
				var s: Array = []
				if v.contains(".."):
					var ab := v.split("..")
					for i in range(int(ab[0]), int(ab[1]) + 1):
						s.append(i)
				else:
					for x in v.split(","):
						s.append(int(x))
				opt.seeds = s
			"years", "pop", "firms":
				opt[k] = int(v)
			"policy", "out":
				opt[k] = v
			"profile":
				opt.profile = true
			"no-checks":
				opt.checks = false
			"quiet":
				opt.quiet = true
			"synth":
				opt.synth = int(v) if v != "" else 2

func _policy(e, host) -> void:
	var p: String = opt.policy
	var cmds: Array = []
	match p:
		"taylor":
			cmds = [CE.set_rate_auto(0, true)]
		"stimulus":
			cmds = [CE.set_tax(0, "income", -1, 500), CE.set_rate(0, 100), CE.set_benefit(0, DE.WAGE_LAB_START * 6 / 10)]
		"austerity":
			cmds = [CE.set_tax(0, "income", -1, 3000), CE.set_rate(0, 800), CE.set_benefit(0, 0)]
		"hostile_0":
			for w in DE.TAX_WHICH:
				cmds.append(CE.set_tax(0, w, -1, 0))
			for c in DE.CLS_COUNT:
				cmds.append(CE.set_tax(0, "income", c, 0))
		"hostile_1":
			cmds = [CE.set_tax(0, "income", -1, 6000), CE.set_tax(0, "profit", -1, 5000), CE.set_tax(0, "sales", -1, 3000)]
			for c in DE.CLS_COUNT:
				cmds.append(CE.set_tax(0, "income", c, 6000))
		"hostile_2":
			cmds = [CE.set_rate(0, 0)]
		"hostile_3":
			cmds = [CE.set_rate(0, 2500)]
		"hostile_4":
			cmds = [CE.set_benefit(0, 0)]
		"hostile_5":
			cmds = [CE.set_benefit(0, DE.WAGE_LAB_START * 5)]
	for c in cmds:
		var why: String = e.apply_command(c, host)
		if why != "":
			print("policy %s: command %s refused: %s" % [p, c.type, why])

func _pct(bp: int) -> String:
	return "%.2f" % (bp / 100.0)

## Runs one seed; returns its invariant failure count.
func _run_seed(seed: int, prof_hours: PackedInt64Array, prof_slot_max: PackedInt64Array) -> int:
	# With --synth the colony starts with 20 % of pop in public jobs so private producers have people to hire.
	var host = Host.new(seed, int(opt.pop), 12, 2000) if int(opt.synth) > 0 else Host.new(seed, int(opt.pop))
	var e = Econ.new()
	e.debug_checks = bool(opt.checks) and not bool(opt.profile)
	var why: String = e.charter(host.colony.econ_charter_input(), 0)
	if why != "":
		print("seed=%d charter refused: %s" % [seed, why])
		return 1
	for i in int(opt.firms):
		e.firms.create(DE.SECTORS[i % DE.SECTORS.size()].kind, i, DE.ACC_HH + DE.Cls.OWN)
	_policy(e, host)
	var syn: Synth = Synth.new(e, int(opt.synth)) if int(opt.synth) > 0 else null
	var ext := L2Ext.new()
	var header := "seed,year,gdp,u_pct,cpi,infl_pct,rate_pct,treasury,money,firms,bankrupt_y,debt_gdp_pct,stock_index,pop," + L2Ext.HEADER
	var lines: Array = [header]
	if not opt.quiet:
		print(header)
	var u_min := 1 << 40
	var u_max := -1
	var pi_min := 1 << 40
	var pi_max := -(1 << 40)
	var gdp_peak := 0
	var gdp_amp_bp := 0
	var bankrupt := 0
	var cpi_prev: int = e.indicator(DE.Ind.CPI)
	for y in int(opt.years):
		for hr in DE.HOURS_PER_YEAR:
			if opt.profile:
				var tot := 0
				for s in DE.SLOTS:
					var t0 := Time.get_ticks_usec()
					e.run_next_slot(host)
					var dt := Time.get_ticks_usec() - t0
					tot += dt
					prof_slot_max[s] = maxi(prof_slot_max[s], dt)
				prof_hours.append(tot)
			else:
				if syn != null:
					syn.before_hour(e)
				e.hour(host)
				if syn != null:
					syn.after_hour(e)
				ext.sample(e)
		var gdp: int = e.indicator(DE.Ind.GDP_Y)
		var u: int = e.indicator(DE.Ind.U_BP)
		var cpi: int = e.indicator(DE.Ind.CPI)
		var infl: int = (cpi - cpi_prev) * 10000 / cpi_prev if cpi_prev > 0 else 0
		cpi_prev = cpi
		var debt_gdp: int = e.indicator(DE.Ind.GOV_DEBT) * 10000 / gdp if gdp > 0 else 0
		bankrupt += e.indicator(DE.Ind.BANKRUPT_Y)
		u_min = mini(u_min, u)
		u_max = maxi(u_max, u)
		pi_min = mini(pi_min, infl)
		pi_max = maxi(pi_max, infl)
		gdp_peak = maxi(gdp_peak, gdp)
		if gdp_peak > 0:
			gdp_amp_bp = maxi(gdp_amp_bp, (gdp_peak - gdp) * 10000 / gdp_peak)
		var row := "%d,%d,%d,%s,%d,%s,%s,%d,%d,%d,%d,%s,%d,%d" % [seed, y + 1, gdp, _pct(u), cpi, _pct(infl),
			_pct(e.indicator(DE.Ind.RATE_BP)), e.indicator(DE.Ind.TREASURY), e.indicator(DE.Ind.MONEY),
			e.indicator(DE.Ind.FIRMS), e.indicator(DE.Ind.BANKRUPT_Y), _pct(debt_gdp), e.indicator(DE.Ind.STOCK_INDEX),
			e.indicator(DE.Ind.POP)] + "," + ext.row(e)
		lines.append(row)
		if not opt.quiet:
			print(row)
	# A final full check even when hourly checks were off (profiling).
	var final_fail: Array = e.check_invariants()
	var fails: int = e.inv_fail + (1 if not final_fail.is_empty() else 0)
	print("seed=%d years=%d Umin=%s Umax=%s pi_min=%s pi_max=%s gdp_cycle_amp=%s bankruptcies=%d invariant_fail=%d hash=%d%s" % [
		seed, int(opt.years), _pct(u_min), _pct(u_max), _pct(pi_min), _pct(pi_max), _pct(gdp_amp_bp), bankrupt, fails,
		e.state_hash(), (" first=" + e.inv_first) if e.inv_first != "" else (" final=" + str(final_fail[0]) if not final_fail.is_empty() else "")])
	print("seed=%d L2 %s" % [seed, ext.summary()])
	if String(opt.out) != "":
		DirAccess.make_dir_recursive_absolute(String(opt.out))
		var f := FileAccess.open(String(opt.out).path_join("seed_%d_%s.csv" % [seed, opt.policy]), FileAccess.WRITE)
		if f != null:
			f.store_string("\n".join(lines) + "\n")
	return fails

func _report_profile(hours: PackedInt64Array, slot_max: PackedInt64Array) -> void:
	if hours.is_empty():
		return
	var sorted := hours.duplicate()
	sorted.sort()
	var total := 0
	for v in hours:
		total += v
	var p99: int = sorted[mini(sorted.size() - 1, sorted.size() * 99 / 100)]
	print("PROFILE hours=%d pop=%d firms=%d avg_us_per_hour=%.1f p99_us=%d max_us=%d slot_max_us=%s" % [hours.size(),
		int(opt.pop), int(opt.firms), float(total) / hours.size(), p99, sorted[sorted.size() - 1], str(Array(slot_max))])
	# Micro costs on the same econ shape.
	var host = Host.new(1, int(opt.pop))
	var e = Econ.new()
	e.charter(host.colony.econ_charter_input(), 0)
	for i in int(opt.firms):
		e.firms.create(DE.SECTORS[i % DE.SECTORS.size()].kind, i, DE.ACC_HH + DE.Cls.OWN)
	var nf: int = maxi(1, int(opt.firms))
	var t0 := Time.get_ticks_usec()
	for i in 20000:
		e.ledger.transfer(DE.ACC_HH + DE.Cls.OWN, DE.ACC_FIRM + (i % nf) if int(opt.firms) > 0 else DE.ACC_GOV, 7, DE.Tag.SALE_CONSUMER, DE.Cause.NONE)
	var t_tr := Time.get_ticks_usec() - t0
	t0 = Time.get_ticks_usec()
	for i in 20:
		e.check_invariants()
	var t_chk := (Time.get_ticks_usec() - t0) / 20
	t0 = Time.get_ticks_usec()
	for i in 20:
		e._snap_dirty = true
		e.snapshot()
	var t_snap := (Time.get_ticks_usec() - t0) / 20
	t0 = Time.get_ticks_usec()
	var hsh: int = e.state_hash()
	var t_hash := Time.get_ticks_usec() - t0
	print("PROFILE micro: ledger_transfer_us=%.3f check_invariants_us=%d snapshot_build_us=%d save_and_hash_us=%d (hash %d, json %d bytes)" % [
		t_tr / 20000.0, t_chk, t_snap, t_hash, hsh, e.canonical().length()])

# --- L2 additions: indicator columns and the synthetic economy shim (harness only, never shipped) -----------------

## L2 indicators per year (CSV columns) and their ranges over the run (summary line).
class L2Ext extends RefCounted:
	const DE = preload("res://sim/econ/defs_econ.gd")
	const HEADER := "wage_lab,wage_index,p_food,p_bread,p_planks,p_cloth,p_shelter,sat1_lab,sat2_lab,vac_pct,confidence,retail_pct,emp_private,emp_public,dep_lab,dep_own"
	const KEYS := ["cpi", "wage_index", "u_bp", "p_food", "p_bread", "gdp_y", "infl_bp", "growth_bp", "conf", "money"]
	var lo := {}
	var hi := {}

	func _put(k: String, v: int) -> void:
		lo[k] = mini(int(lo.get(k, v)), v)
		hi[k] = maxi(int(hi.get(k, v)), v)

	## Hourly: ranges after the first year (the charter's opening adjustment is excluded).
	func sample(e) -> void:
		if e.h < DE.HOURS_PER_YEAR or e.h % DE.HOURS_PER_DAY != 0:
			return
		_put("cpi", e.indicator(DE.Ind.CPI))
		_put("wage_index", e.indicator(DE.Ind.WAGE_INDEX))
		_put("u_bp", e.indicator(DE.Ind.U_BP))
		_put("p_food", e.market.price(DE.good("food")))
		_put("p_bread", e.market.price(DE.good("bread")))
		_put("gdp_y", e.indicator(DE.Ind.GDP_Y))
		_put("infl_bp", e.indicator(DE.Ind.INFL_BP))
		_put("growth_bp", e.indicator(DE.Ind.GDP_GROWTH_BP))
		_put("conf", e.stats.indicator(e.stats.X_CONF))
		_put("money", e.indicator(DE.Ind.MONEY))

	func row(e) -> String:
		var pub := 0
		var emp := 0
		for c in DE.WORK_CLS:
			pub += e.labor.workers_at(DE.ACC_GOV, c)
			emp += e.households.emp(c)
		return "%d,%d,%d,%d,%d,%d,%d,%d,%d,%.2f,%d,%.2f,%d,%d,%d,%d" % [e.labor.wage(DE.Cls.LAB),
			e.indicator(DE.Ind.WAGE_INDEX), e.market.price(DE.good("food")), e.market.price(DE.good("bread")),
			e.market.price(DE.good("planks")), e.market.price(DE.good("cloth")), e.market.price(DE.good("shelter")),
			e.households.sat[0], e.households.sat[1], e.stats.indicator(e.stats.X_VAC_BP) / 100.0,
			e.stats.indicator(e.stats.X_CONF), e.market.retail_bp / 100.0, emp - pub, pub,
			e.ledger.bal(DE.ACC_HH + DE.Cls.LAB), e.ledger.bal(DE.ACC_HH + DE.Cls.OWN)]

	func summary() -> String:
		var parts: Array = []
		for k in KEYS:
			parts.append("%s=%d..%d" % [k, int(lo.get(k, 0)), int(hi.get(k, 0))])
		return " ".join(parts)

## Stand-in for L3 firms and L4 government so L2's markets have supply, payroll and a circular flow. Producers are
## real firm accounts (firms.create); they post jobs to the labour board, produce from their workers (and inputs
## bought with market.bid), consign output, pay wages and dividends. The stand-in government pays public wages and
## benefits, collects income tax, and resizes public jobs from the treasury each quarter. Owners invest deposits
## above a buffer into the producers with the worst shortages each quarter. Every decision reads market data only.
class Synth extends RefCounted:
	const DE = preload("res://sim/econ/defs_econ.gd")
	const F = preload("res://sim/econ/fixed.gd")
	const Market = preload("res://sim/econ/market.gd")
	const SKIP: Array = []
	const INV_GOODS := ["constr", "planks", "cut_stone", "iron"]   # what owners' investment buys
	const INV_SHARE_BP := [4000, 2000, 2000, 2000]
	var acct := PackedInt64Array()
	var sec := PackedInt64Array()
	var good := PackedInt64Array()
	var upd := PackedInt64Array()
	var eff := PackedInt64Array()
	var carry := PackedInt64Array()
	var inv_in := PackedInt64Array()      # flat i * MAX_INPUTS + k
	var nprod := PackedInt64Array()       # producers per good
	var inputs: Array = []

	func _init(e, k: int) -> void:
		nprod = F.zeros(DE.G)
		var i := 0
		for si in DE.SECTORS.size():
			if String(DE.SECTORS[si].kind) in SKIP:
				continue
			for r in k:
				var fid: int = e.firms.create(DE.SECTORS[si].kind, 1000 + i, DE.ACC_HH + DE.Cls.OWN)
				if fid < 0:
					continue
				acct.append(DE.ACC_FIRM + fid)
				sec.append(si)
				var g := DE.good(String(DE.SECTORS[si].out))
				good.append(g)
				nprod[g] += 1
				upd.append(Market.upd(si))
				eff.append(e.firms.trait_eff[fid])
				carry.append(0)
				inputs.append(DE.sector_inputs(si))
				for q in DE.MAX_INPUTS:
					inv_in.append(0)
				# Owners' start-up equity: 20 days of a level-1 payroll.
				e.ledger.transfer(DE.ACC_HH + DE.Cls.OWN, DE.ACC_FIRM + fid,
					DE.sector_wage(si, e.labor.wage(0)) * int(DE.SECTORS[si].jobs) * 20, DE.Tag.EQUITY_IN, DE.Cause.CHARTER)
				i += 1

	func _workers(e, i: int) -> int:
		var w := 0
		for c in DE.WORK_CLS:
			w += e.labor.workers_at(acct[i], c)
		return w

	func before_hour(e) -> void:
		var m = e.market
		var hr: int = e.h % DE.HOURS_PER_DAY
		if hr == 0:
			for i in acct.size():
				_plan_day(e, i)
		if hr == 0 and e.h % DE.HOURS_PER_QUARTER == 0 and e.h > 0:
			_quarter(e)
		for i in acct.size():
			var ins: Array = inputs[i]
			# Production this hour: workers x units/day x trait / 24, limited by the inputs on hand.
			carry[i] += _workers(e, i) * upd[i] * eff[i] / DE.BP * 1000 / 24
			var units: int = carry[i] / 1000
			for k in ins.size():
				var per: int = int(ins[k][1])
				if per > 0:
					units = mini(units, inv_in[i * DE.MAX_INPUTS + k] * 1000 / per)
			carry[i] -= units * 1000
			carry[i] = mini(carry[i], 24000)
			for k in ins.size():
				var use: int = (units * int(ins[k][1]) + 999) / 1000
				inv_in[i * DE.MAX_INPUTS + k] = maxi(0, inv_in[i * DE.MAX_INPUTS + k] - use)
			if units > 0:
				m.supply_add(acct[i], good[i], units)
			# Inputs: keep about 6 hours of production on hand.
			var rate_h: int = _workers(e, i) * upd[i] / 24 + 1
			for k in ins.size():
				var want: int = rate_h * 6 * int(ins[k][1]) / 1000 - inv_in[i * DE.MAX_INPUTS + k]
				if want > 0:
					m.bid(acct[i], int(ins[k][0]), want, DE.CAT_INPUT)

	func after_hour(e) -> void:
		var m = e.market
		for i in acct.size():
			var ins: Array = inputs[i]
			for k in ins.size():
				inv_in[i * DE.MAX_INPUTS + k] += m.take_filled(acct[i], int(ins[k][0]))
		if (e.h) % DE.HOURS_PER_DAY == 0:
			_payday(e)

	## Daily hiring plan: aim output at this producer's share of demand, cut when the good piles up, when the price is
	## under unit cost, or when cash cannot cover the payroll.
	func _plan_day(e, i: int) -> void:
		var m = e.market
		var g: int = good[i]
		var dem := 0
		for k in DE.CAT_COUNT:
			dem += m.dem_cat[g * DE.CAT_COUNT + k]
		var target: int = dem / maxi(1, nprod[g])
		var cover: int = m.supply(g) * 100 / maxi(1, m.sales_ema[g])
		var why := DE.Cause.DEMAND_UP
		if cover > 300:
			target = target * maxi(5000, DE.BP - (cover - 300) * 10) / DE.BP
			why = DE.Cause.GLUT
		var si: int = sec[i]
		var unit_cost: int = DE.sector_wage(si, e.labor.wage(0)) / maxi(1, upd[i])
		for pair in inputs[i]:
			unit_cost += m.prices[int(pair[0])] * int(pair[1]) / 1000
		var w_now := _workers(e, i)
		var want: int = (target * DE.BP / maxi(1, eff[i]) + upd[i] - 1) / maxi(1, upd[i])
		if m.prices[g] * 100 < unit_cost * 95:
			want = w_now * 9 / 10
			why = DE.Cause.WAGE_COST
		want = clampi(want, w_now - maxi(1, w_now / 10), w_now + maxi(2, w_now / 5))
		var payroll: int = maxi(1, DE.sector_wage(si, e.labor.wage(0)) * maxi(1, want))
		var cash: int = e.ledger.bal(acct[i])
		if cash < payroll * 2:
			want = mini(want, maxi(0, cash / 2) * maxi(1, want) / payroll)
			why = DE.Cause.DEMAND_DOWN
		want = clampi(want, 0, int(DE.SECTORS[si].jobs) * 60)
		var split := F.alloc_largest_remainder(want, F.pack(DE.SECTORS[si].cls_bp))
		for c in DE.WORK_CLS:
			e.labor.post(acct[i], c, split[c], e.labor.wage(c), why)

	## Day-start payday for the day just closed (stand-in for firms.pay_day and gov.day_payroll_tax).
	func _payday(e) -> void:
		var led = e.ledger
		var gv = e.gov
		var wage_in := F.zeros(DE.CLS_COUNT)
		for i in acct.size():
			var pay_tot := 0
			for c in DE.WORK_CLS:
				var x: int = led.pay_upto(acct[i], DE.ACC_HH + c, e.labor.workers_at(acct[i], c) * e.labor.offered_wage(acct[i], c), DE.Tag.WAGE, DE.Cause.NONE)
				wage_in[c] += x
				pay_tot += x
			# Dividends: cash above 10 days of payroll, half of it, to the owners.
			var extra: int = led.bal(acct[i]) - pay_tot * 10 - 1000000
			if extra > 0:
				led.transfer(acct[i], DE.ACC_HH + DE.Cls.OWN, extra / 2, DE.Tag.DIVIDEND, DE.Cause.EARNINGS)
		_invest(e)
		for c in DE.WORK_CLS:
			var pw: int = e.labor.workers_at(DE.ACC_GOV, c) * int(gv.pub_wage[c])
			gv.pay(DE.ACC_HH + c, pw, DE.Tag.WAGE_PUBLIC, DE.Cause.NONE)
			wage_in[c] += pw
			var un: int = e.households.unemp(c)
			if un > 0 and int(gv.benefit) > 0:
				gv.pay(DE.ACC_HH + c, un * int(gv.benefit), DE.Tag.BENEFIT, DE.Cause.NONE)
			gv.collect(DE.ACC_HH + c, F.mulbp(wage_in[c], int(gv.tax_cls[c])), DE.Tag.TAX_INCOME, DE.Cause.TAX)

	## Quarterly: the government resizes public jobs to its treasury; owners invest deposits above a buffer into the
	## producers of the most short goods (equity), which lets them hire.
	func _quarter(e) -> void:
		var gv = e.gov
		var tre: int = e.ledger.bal(DE.ACC_GOV)
		var payroll := 1
		for c in DE.WORK_CLS:
			payroll += e.labor.wanted_at(DE.ACC_GOV, c) * int(gv.pub_wage[c])
		var bp := 0
		var why := DE.Cause.NONE
		if tre < payroll * 10:
			bp = -500
			why = DE.Cause.GOV_CUT
		elif tre > payroll * 90:
			bp = 500
			why = DE.Cause.GOV_SPEND
		if bp != 0:
			for c in DE.WORK_CLS:
				var w: int = e.labor.wanted_at(DE.ACC_GOV, c)
				var cap: int = e.households.lf(c) / 2
				e.labor.post(DE.ACC_GOV, c, clampi(w + F.mulbp(w, bp), 0, maxi(w if bp < 0 else 0, cap)), int(gv.pub_wage[c]), why)
		return

	## Daily owners' investment (stand-in for L3 entry/expansion): a share of deposits above a buffer buys construction
	## and capital goods (CAT_CONSTRUCTION = CAPEX). Accelerator: more when consumer goods are short; the policy rate
	## scales it (neutral 4 %).
	func _invest(e) -> void:
		var m = e.market
		var own: int = e.ledger.bal(DE.ACC_HH + DE.Cls.OWN)
		var buf: int = DE.needs_cost(m.prices, 4) * e.households.pop_total() * 30
		if own <= buf:
			return
		var sh := 0
		for id in ["food", "bread", "cloth", "household", "luxury", "shelter", "leisure"]:
			sh += m.short_bp[DE.good(id)]
		var budget: int = F.mulbp(own - buf, 100) * (DE.BP + sh * 2 / 7) / DE.BP * 400 / maxi(100, e.bank.rate_bp())
		for k in INV_GOODS.size():
			var g := DE.good(INV_GOODS[k])
			var units: int = F.mulbp(budget, int(INV_SHARE_BP[k])) / maxi(1, m.prices[g])
			if units > 0:
				m.order(DE.ACC_HH + DE.Cls.OWN, g, units, DE.CAT_CONSTRUCTION)

	func _unused_equity(e) -> void:
		var own: int = e.ledger.bal(DE.ACC_HH + DE.Cls.OWN)
		var buf: int = DE.needs_cost(e.market.prices, 4) * e.households.pop_total() * 30
		var inv: int = (own - buf) / 10
		if inv <= 0:
			return
		var best := -1
		var best_s := 0
		for i in acct.size():
			var s: int = e.market.short_bp[good[i]]
			if s > best_s:
				best_s = s
				best = i
		if best >= 0:
			e.ledger.transfer(DE.ACC_HH + DE.Cls.OWN, acct[best], inv, DE.Tag.EQUITY_IN, DE.Cause.SHORTAGE)
