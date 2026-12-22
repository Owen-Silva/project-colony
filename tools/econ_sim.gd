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
##          --cit (a citizens town's charter: family workplaces become firms, family goods paid in money; 3.1a)
##          --period=year|quarter|day (one CSV row per period; the "year" column then counts periods and infl_pct
##          is the econ's own yearly inflation indicator, not row-on-row); the summary adds u_mean (hourly average)
## Long runs (100 years x many seeds) go through cloudtest, not Owen's laptop.

const DE = preload("res://sim/econ/defs_econ.gd")
const CE = preload("res://sim/econ/commands_econ.gd")
const Econ = preload("res://sim/econ/econ.gd")
const Host = preload("res://sim/econ/host_stub.gd")
const Defs = preload("res://sim/defs.gd")

var opt := {"seeds": [1], "years": 5, "policy": "hands_off", "pop": 2000, "firms": 0, "out": "", "profile": false,
	"checks": true, "quiet": false, "synth": 0, "diag": false, "cit": false, "period": "year"}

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
			"policy", "out", "period":
				opt[k] = v
			"profile":
				opt.profile = true
			"no-checks":
				opt.checks = false
			"quiet":
				opt.quiet = true
			"diag":
				opt.diag = true
			"cit":
				opt.cit = true
			"synth":
				opt.synth = int(v) if v != "" else 2

## --cit (lane charter-handover): a citizens town's charter input. Every other building is a family workplace
## (own = household id) and the colony's stock is split: a third public, the rest held as family claims (households
## of 2 colonists = 2 x ECON_SCALE citizens), as Colony._cit_charter_input sends it.
static func _cit_input(inp: Dictionary, pop: int) -> void:
	var nh := maxi(1, pop / 10)
	var stock: Array = inp.get("stock", [])
	var pub: Array = []
	var hhs: Array = []
	for h in nh:
		var cl: Array = []
		cl.resize(Defs.RES_COUNT)
		cl.fill(0)
		hhs.append({"hid": h + 1, "members": 2, "claims": cl})
	for r in Defs.RES_COUNT:
		var n: int = int(stock[r]) if r < stock.size() else 0
		var held: int = n * 2 / 3
		pub.append(n - held)
		for h in nh:
			hhs[h].claims[r] = held / nh + (1 if h < held % nh else 0)
	var i := 0
	for b in inp.get("buildings", []):
		b["own"] = (i / 2) % nh + 1 if i % 2 == 0 else 0
		i += 1
	inp["households"] = hhs
	inp["public_stock"] = pub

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
	var inp: Dictionary = host.colony.econ_charter_input()
	if bool(opt.cit):
		_cit_input(inp, int(opt.pop))
	var why: String = e.charter(inp, 0)
	if why != "":
		print("seed=%d charter refused: %s" % [seed, why])
		return 1
	if bool(opt.cit) and seed == int(opt.seeds[0]):
		print("CIT handover seed=%d firms=%d claims_value=%d capital=%d" % [seed, e.handover_firms().size(),
			int(e.cit_hand.get("claims_value", 0)), int(e.cit_hand.get("capital", 0))])
	for i in int(opt.firms):
		e.firms.create(DE.SECTORS[i % DE.SECTORS.size()].kind, i, DE.ACC_HH + DE.Cls.OWN)
	_policy(e, host)
	var syn: Synth = Synth.new(e, int(opt.synth)) if int(opt.synth) > 0 else null
	var ext := L2Ext.new()
	var header := "seed,year,gdp,u_pct,cpi,infl_pct,rate_pct,treasury,money,firms,bankrupt_y,debt_gdp_pct,stock_index,pop," + L2Ext.HEADER + (("," + L2Ext.DIAG_HEADER) if opt.diag else "")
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
	var per_h: int = DE.HOURS_PER_DAY if opt.period == "day" else (DE.HOURS_PER_QUARTER if opt.period == "quarter" else DE.HOURS_PER_YEAR)
	var u_sum := 0
	for y in int(opt.years) * DE.HOURS_PER_YEAR / per_h:
		for hr in per_h:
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
				u_sum += e.indicator(DE.Ind.U_BP)
			if hr % DE.HOURS_PER_DAY == 0 and host.has_method("public_day"):
				host.public_day(e)                # F8a: the stub's public buildings make their output
		var gdp: int = e.indicator(DE.Ind.GDP_Y)
		var u: int = e.indicator(DE.Ind.U_BP)
		var cpi: int = e.indicator(DE.Ind.CPI)
		var infl: int = (cpi - cpi_prev) * 10000 / cpi_prev if cpi_prev > 0 else 0
		if per_h != DE.HOURS_PER_YEAR:
			infl = e.indicator(DE.Ind.INFL_BP)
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
			e.indicator(DE.Ind.POP)] + "," + ext.row(e) + (("," + ext.diag_row(e, syn)) if opt.diag else "")
		lines.append(row)
		if opt.diag and ((y + 1) % 12 == 0 or (y + 1 >= 24 and y + 1 <= 36)):
			_diag_goods(e, syn, seed, y + 1)
		if not opt.quiet:
			print(row)
	# A final full check even when hourly checks were off (profiling).
	var final_fail: Array = e.check_invariants()
	var fails: int = e.inv_fail + (1 if not final_fail.is_empty() else 0)
	print("seed=%d years=%d Umin=%s Umax=%s pi_min=%s pi_max=%s gdp_cycle_amp=%s bankruptcies=%d invariant_fail=%d hash=%d%s" % [
		seed, int(opt.years), _pct(u_min), _pct(u_max), _pct(pi_min), _pct(pi_max), _pct(gdp_amp_bp), bankrupt, fails,
		e.state_hash(), (" first=" + e.inv_first) if e.inv_first != "" else (" final=" + str(final_fail[0]) if not final_fail.is_empty() else "")])
	print("seed=%d L2 %s" % [seed, ext.summary()])
	print(_levels_line(e, host, seed))
	print("seed=%d u_mean=%s" % [seed, _pct(u_sum / maxi(1, int(opt.years) * DE.HOURS_PER_YEAR))])
	if String(opt.out) != "":
		DirAccess.make_dir_recursive_absolute(String(opt.out))
		var f := FileAccess.open(String(opt.out).path_join("seed_%d_%s.csv" % [seed, opt.policy]), FileAccess.WRITE)
		if f != null:
			f.store_string("\n".join(lines) + "\n")
	return fails

## v0.2.4 LV-C: what the levels did. Active firms per level (1..LEVEL_TOP), the highest, how many sit on a map lot,
## the stub's placed / abandoned / demolished buildings, vacant assets, and the money totals the ledger conserves.
func _levels_line(e, host, seed: int) -> String:
	var hist := PackedInt64Array()
	hist.resize(DE.LEVEL_TOP + 1)
	var top := 0
	var on_lot := 0
	var over_max := 0
	var fm = e.firms
	for f in int(fm.n):
		if int(fm.status[f]) != DE.FS_ACTIVE and int(fm.status[f]) != DE.FS_MOTHBALL:
			continue
		var lv: int = clampi(int(fm.level[f]), 0, DE.LEVEL_TOP)
		hist[lv] += 1
		top = maxi(top, lv)
		if int(fm.cell[f]) >= 0:
			on_lot += 1
		if lv > e.entry._host_lv_max(e, int(fm.kind[f])):
			over_max += 1
	var c = host.colony
	var lots_ab := 0
	for k in c.lots:
		if c.lots[k].has("ab"):
			lots_ab += 1
	return "seed=%d LEVELS firms_by_level=%s top=%d over_max=%d on_lot=%d placed=%d abandoned=%d demolished=%d empty_now=%d vacant=%d vacated=%d relet=%d razed=%d beds_x=%d money=%d treasury=%d" % [
		seed, str(Array(hist).slice(1)), top, over_max, on_lot, int(c.placed), int(c.abandoned), int(c.demolished), lots_ab,
		fm.vacant.size(), int(fm.vacated), int(e.entry.bought), int(fm.razed), int(e.households.beds_x), e.indicator(DE.Ind.MONEY), e.indicator(DE.Ind.TREASURY)]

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
## --diag: per-good and per-class state at this year's end (stdout, lines start with "G " / "C ").
func _diag_goods(e, syn, seed: int, yr: int) -> void:
	var m = e.market
	for g in DE.G:
		var w := 0
		var wn := 0
		var cash := 0
		if syn != null:
			for i in syn.acct.size():
				if syn.good[i] == g:
					for c in DE.WORK_CLS:
						w += e.labor.workers_at(syn.acct[i], c)
						wn += e.labor.wanted_at(syn.acct[i], c)
					cash += e.ledger.bal(syn.acct[i])
		var dem := 0
		for k in DE.CAT_COUNT:
			dem += m.dem_cat[g * DE.CAT_COUNT + k]
		print("G s=%d y=%d %s p=%d ref=%d sales=%d dem=%d hh=%d sup=%d short=%d idle=%d work=%d want=%d cashK=%d" % [seed, yr,
			DE.GOOD_IDS[g], m.prices[g], m.ref_cost[g], m.sales_ema[g], dem, m.hh_pd[g], m.sup_tot[g], m.short_bp[g],
			m.idle_bp[g], w, wn, cash / 1000])
	var hh = e.households
	for c in DE.CLS_COUNT:
		print("C s=%d y=%d c=%d pop=%d lf=%d emp=%d inc=%d bud=%d spentpd=%d dep=%d sat=%d,%d,%d,%d wage=%d" % [seed, yr, c,
			hh.pop(c), hh.lf(c), hh.emp(c), hh.inc_ema[c], hh.budget_d[c], m.val_pd[c], e.ledger.bal(DE.ACC_HH + c),
			hh.sat[c * DE.TIERS], hh.sat[c * DE.TIERS + 1], hh.sat[c * DE.TIERS + 2], hh.sat[c * DE.TIERS + 3],
			e.labor.wage(c) if c < DE.WORK_CLS else 0])

class L2Ext extends RefCounted:
	const DE = preload("res://sim/econ/defs_econ.gd")
	const HEADER := "wage_lab,wage_index,p_food,p_bread,p_planks,p_cloth,p_shelter,sat1_lab,sat2_lab,vac_pct,confidence,retail_pct,emp_private,emp_public,dep_lab,dep_own"
	const KEYS := ["cpi", "wage_index", "u_bp", "p_food", "p_bread", "gdp_y", "infl_bp", "growth_bp", "conf", "money"]
	var lo := {}
	var hi := {}

	func _put(k: String, v: int) -> void:
		lo[k] = mini(int(lo.get(k, v)), v)
		hi[k] = maxi(int(hi.get(k, v)), v)

	var tsum := PackedInt64Array([0, 0, 0, 0, 0, 0, 0, 0, 0])
	var cpi_up := 0
	var cpi_dn := 0
	var cpi_last := 0

	## Hourly: ranges after the first year (the charter's opening adjustment is excluded).
	func sample(e) -> void:
		if e.h % DE.HOURS_PER_DAY == 0:
			for k in 9:
				tsum[k] += e.labor.wterm_w[k]
			var cp: int = e.indicator(DE.Ind.CPI)
			if cpi_last > 0:
				var d: int = (cp - cpi_last) * 10000 / cpi_last
				if d > 0:
					cpi_up += d
				else:
					cpi_dn += d
			cpi_last = cp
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

	## --diag: per-class people and deposits, the stand-in's firm cash and job plans, and last year's flows (mills).
	const DIAG_HEADER := "pop_lab,pop_skl,pop_pro,pop_own,u_lab,u_skl,u_pro,part_lab,dep_skl,dep_pro,firm_cash,firm_want,firm_work,gov_want,f_wage,f_wpub,f_ben,f_tax,f_div,f_sale_c,f_capex,f_b2b,f_eq,f_tax_sales,f_lend,f_repay,f_int_loan,f_int_dep,gov_debt,firm_debt,bank_bal,paid_bp,inc_lab,bud_lab,inc_own,bud_own,inv_buf,wt_lab,wi_lab,wm_lab,wt_skl,wi_skl,wm_skl,wt_pro,wi_pro,wm_pro,cpi_up,cpi_dn"
	func diag_row(e, syn) -> String:
		var hh = e.households
		var led = e.ledger
		var cols: Array = []
		for c in DE.CLS_COUNT:
			cols.append(hh.pop(c))
		for c in DE.WORK_CLS:
			cols.append(hh.unemp(c) * 10000 / maxi(1, hh.lf(c)))
		cols.append(hh.part_bp[0])
		cols.append(led.bal(DE.ACC_HH + DE.Cls.SKL))
		cols.append(led.bal(DE.ACC_HH + DE.Cls.PRO))
		var cash := 0
		var want := 0
		var work := 0
		if syn != null:
			for i in syn.acct.size():
				cash += led.bal(syn.acct[i])
				for c in DE.WORK_CLS:
					want += e.labor.wanted_at(syn.acct[i], c)
					work += e.labor.workers_at(syn.acct[i], c)
		cols.append(cash)
		cols.append(want)
		cols.append(work)
		var gw := 0
		for c in DE.WORK_CLS:
			gw += e.labor.wanted_at(DE.ACC_GOV, c)
		cols.append(gw)
		for t in [DE.Tag.WAGE, DE.Tag.WAGE_PUBLIC, DE.Tag.BENEFIT, DE.Tag.TAX_INCOME, DE.Tag.DIVIDEND, DE.Tag.SALE_CONSUMER, DE.Tag.CAPEX, DE.Tag.SALE_B2B, DE.Tag.EQUITY_IN,
				DE.Tag.TAX_SALES, DE.Tag.LEND, DE.Tag.REPAY, DE.Tag.INTEREST_LOAN, DE.Tag.INTEREST_DEP]:
			cols.append(led.flow(t, DE.PER_PREV_YEAR))
		cols.append(led.loan(DE.ACC_GOV))
		cols.append(led.loans_total - led.loan(DE.ACC_GOV))
		cols.append(led.bal(DE.ACC_BANK))
		cols.append(syn.paid_bp if syn != null else 0)
		cols.append(hh.inc_ema[0])
		cols.append(hh.budget_d[0])
		cols.append(hh.inc_ema[3])
		cols.append(hh.budget_d[3])
		cols.append(DE.needs_cost(e.market.prices, 4) * hh.pop_total() * 30)
		for k in 9:
			cols.append(tsum[k] / 7)
			tsum[k] = 0
		cols.append(cpi_up)
		cols.append(cpi_dn)
		cpi_up = 0
		cpi_dn = 0
		return ",".join(cols.map(func(x): return str(x)))

	func summary() -> String:
		var parts: Array = []
		for k in KEYS:
			parts.append("%s=%d..%d" % [k, int(lo.get(k, 0)), int(hi.get(k, 0))])
		return " ".join(parts)

## Stand-in for L3 firms and L4 government so L2's markets have supply, payroll and a circular flow. Producers are
## real firm accounts (firms.create); they post jobs to the labour board, produce from their workers (and inputs
## bought with market.bid), consign output, pay wages and dividends. The stand-in government keeps the levers' public
## jobs and benefits, collects income tax, finances deficits with bank bonds up to the model's 150 % debt/GDP cap and
## repays them from surpluses; the stand-in bank pays its interest income on as deposit interest and, in auto mode,
## sets the rate by the Taylor rule. Owners invest deposits
## above a buffer into the producers with the worst shortages each quarter. Every decision reads market data only.
class Synth extends RefCounted:
	## F6: the real government (L4) runs in every hour and pays public wages, benefits and its bonds' interest itself
	## (government.day_payroll_tax), so the L2 stand-in (_gov_day) would pay them twice. Kept for the L2 A/B only.
	const REAL_GOV := true
	const DE = preload("res://sim/econ/defs_econ.gd")
	const F = preload("res://sim/econ/fixed.gd")
	const Market = preload("res://sim/econ/market.gd")
	const SKIP: Array = []
	const INV_GOODS := ["constr", "planks", "cut_stone", "iron"]   # what owners' investment buys
	const INV_SHARE_BP := [4000, 2000, 2000, 2000]
	const DEBT_CAP_BP := 15000        # model 5.2: above 150 % of GDP the bank buys no new bonds; payroll prorates
	const PREMIUM_FROM_BP := 6000     # model 3.4: gov_premium = max(0, (debt/GDP - 60 %) / 20), capped at 15 %
	const PREMIUM_CAP_BP := 1500
	const BANK_CAPITAL_BP := 800      # the bank keeps equity for 8 % of its loans; the rest of its income is deposit interest
	const RECAP_SHORT_BP := 2000      # re-entry needs at least 20 % of the good's demand unmet ...
	const RECAP_MARGIN_BP := 1000     # ... and its price at least 10 % over unit cost
	const RECAP_DAYS := 20            # equity for 20 days of the payroll its demand calls for (= start-up equity)
	var acct := PackedInt64Array()
	var sec := PackedInt64Array()
	var good := PackedInt64Array()
	var upd := PackedInt64Array()
	var eff := PackedInt64Array()
	var carry := PackedInt64Array()
	var mark := PackedInt64Array()        # cash after the last payday's dividends (+ equity in since): profit base
	var inv_in := PackedInt64Array()      # flat i * MAX_INPUTS + k
	var nprod := PackedInt64Array()       # producers per good
	var inputs: Array = []
	var inv_budget := 0                   # owners' investment budget for the day (mills), ordered hour by hour
	var frozen := false                   # stand-in government: treasury frozen last quarter (no new bonds, payroll prorated)
	var q_bonds := 0                      # bonds issued minus repaid this quarter (mills)
	var bond_dir := 0                     # +1 deficits financed by bonds, -1 surpluses repay them, 0 neither (news edge)
	var paid_bp := DE.BP                  # share of public payroll and benefits the treasury paid today
	var q_short := false                  # some day this quarter was paid short (FIN_CRISIS news edge)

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
				mark.append(0)
				inputs.append(DE.sector_inputs(si))
				for q in DE.MAX_INPUTS:
					inv_in.append(0)
				# Owners' start-up equity: 20 days of a level-1 payroll.
				e.ledger.transfer(DE.ACC_HH + DE.Cls.OWN, DE.ACC_FIRM + fid,
					DE.sector_wage(si, e.labor.wage(0)) * int(DE.SECTORS[si].jobs) * 20, DE.Tag.EQUITY_IN, DE.Cause.CHARTER)
				mark[i] = e.ledger.bal(DE.ACC_FIRM + fid)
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
		_invest_hour(e, hr)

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
		var sw: int = Market.sector_wage_now(si, Market.class_wages(e))
		var unit_cost: int = sw / maxi(1, upd[i])
		for pair in inputs[i]:
			unit_cost += m.prices[int(pair[0])] * int(pair[1]) / 1000
		var w_now := _workers(e, i)
		var want: int = (target * DE.BP / maxi(1, eff[i]) + upd[i] - 1) / maxi(1, upd[i])
		if m.prices[g] * 100 < unit_cost * 95:
			want = w_now * 9 / 10
			why = DE.Cause.WAGE_COST
		want = clampi(want, w_now - maxi(1, w_now / 10), w_now + maxi(2, w_now / 5))
		var payroll: int = maxi(1, sw * maxi(1, want))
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
			# Profit tax (model 4.6, on profit_d > 0): the day's cash gain = sales - inputs - wages.
			var prof: int = led.bal(acct[i]) - mark[i]
			if prof > 0:
				gv.collect(acct[i], F.mulbp(prof, int(gv.tax[1])), DE.Tag.TAX_PROFIT, DE.Cause.TAX)
			# Dividends: cash above 10 days of payroll, half of it, to the owners.
			var extra: int = led.bal(acct[i]) - pay_tot * 10 - 1000000
			if extra > 0:
				led.transfer(acct[i], DE.ACC_HH + DE.Cls.OWN, extra / 2, DE.Tag.DIVIDEND, DE.Cause.EARNINGS)
			mark[i] = led.bal(acct[i])
		_invest(e)
		if not REAL_GOV:
			_gov_day(e, wage_in)
		_bank_day(e)

	## Stand-in for L4's gov.day_payroll_tax + gov.day_close (model 4.6, loop L8, damper "Treasury insolvency"): public
	## payroll at the levers' wages for the lever's jobs, benefits, bond interest to the bank at the policy rate plus the
	## debt premium (model 3.4); a shortfall is borrowed from the bank (ledger.lend = new money, so a deficit raises the
	## money stock and spending), at most up to DEBT_CAP_BP of GDP; above it the bank buys no new bonds and payroll and
	## benefits prorate (FIN_CRISIS news). Income tax on the day's wages; a surplus over one day's outlays repays bonds
	## (ledger.repay burns money, so a surplus lowers the money stock).
	func _gov_day(e, wage_in: PackedInt64Array) -> void:
		var led = e.ledger
		var gv = e.gov
		var pw := F.zeros(DE.CLS_COUNT)
		var bn := F.zeros(DE.CLS_COUNT)
		var spend := 0
		for c in DE.WORK_CLS:
			pw[c] = e.labor.workers_at(DE.ACC_GOV, c) * int(gv.pub_wage[c])
			bn[c] = e.households.unemp(c) * int(gv.benefit)
			spend += pw[c] + bn[c]
		var debt: int = led.loan(DE.ACC_GOV)
		var gdp: int = e.indicator(DE.Ind.GDP_Y)
		var dg: int = F.ratio_bp(debt, gdp)
		var prem: int = clampi((dg - PREMIUM_FROM_BP) / 20, 0, PREMIUM_CAP_BP)
		var intr: int = debt * (e.bank.rate_bp() + prem) / DE.BP / DE.YEAR_DAYS
		var short: int = spend + intr - led.bal(DE.ACC_GOV)
		if short > 0:
			var b: int = led.lend(DE.ACC_GOV, mini(short, maxi(0, F.mulbp(gdp, DEBT_CAP_BP) - debt)), DE.Cause.GOV_SPEND)
			q_bonds += b
		if intr > 0:
			led.pay_upto(DE.ACC_GOV, DE.ACC_BANK, intr, DE.Tag.INTEREST_LOAN, DE.Cause.RATE)
		var avail: int = maxi(0, led.bal(DE.ACC_GOV))
		var pb: int = DE.BP if avail >= spend else F.ratio_bp(avail, spend)
		var why: int = DE.Cause.NONE if pb == DE.BP else DE.Cause.CREDIT_TIGHT
		if pb != paid_bp:
			# The labour board sees the pay public jobs really bring: unpaid staff quit for paying jobs.
			paid_bp = pb
			for c in DE.WORK_CLS:
				e.labor.post(DE.ACC_GOV, c, e.labor.wanted_at(DE.ACC_GOV, c), maxi(1, F.mulbp(int(gv.pub_wage[c]), pb)), why)
		q_short = q_short or pb < DE.BP
		for c in DE.WORK_CLS:
			var p: int = mini(F.mulbp(pw[c], paid_bp), maxi(0, led.bal(DE.ACC_GOV)))
			if p > 0:
				gv.pay(DE.ACC_HH + c, p, DE.Tag.WAGE_PUBLIC, why)
			wage_in[c] += p
			var bb: int = mini(F.mulbp(bn[c], paid_bp), maxi(0, led.bal(DE.ACC_GOV)))
			if bb > 0:
				gv.pay(DE.ACC_HH + c, bb, DE.Tag.BENEFIT, why)
			gv.collect(DE.ACC_HH + c, F.mulbp(wage_in[c], _income_tax_bp(gv, c)), DE.Tag.TAX_INCOME, DE.Cause.TAX)
		var spare: int = led.bal(DE.ACC_GOV) - spend - intr
		if spare > 0 and led.loan(DE.ACC_GOV) > 0:
			q_bonds -= led.repay(DE.ACC_GOV, spare, DE.Cause.TAX)

	## Income tax on class c's wages: the class schedule scaled by the headline rate (set_tax income -1) against its
	## charter value, capped. (Stand-in reading of the two levers; L4 owns the real rule.)
	func _income_tax_bp(gv, c: int) -> int:
		return clampi(int(gv.tax_cls[c]) * int(gv.tax[0]) / maxi(1, int(DE.TAX_START_BP[0])), 0, int(DE.TAX_CAP_BP[0]))

	## Stand-in for L3's bank.day_close (model 4.6 "bank profit -> bank.equity; deposit interest bank -> HH"): the bank
	## keeps equity for BANK_CAPITAL_BP of its loans and pays the rest of its interest income out as deposit interest,
	## split over the households' deposits. (Kept, the interest would leave the circular flow for good.)
	func _bank_day(e) -> void:
		var led = e.ledger
		var spare: int = led.bal(DE.ACC_BANK) - F.mulbp(led.loans_total, BANK_CAPITAL_BP)
		if spare <= 0:
			return
		var dep := F.zeros(DE.CLS_COUNT)
		var tot := 0
		for c in DE.CLS_COUNT:
			dep[c] = maxi(0, led.bal(DE.ACC_HH + c))
			tot += dep[c]
		if tot <= 0:
			return
		# Shares in bp: raw deposits x the payout would overflow int64 inside the allocation.
		for c in DE.CLS_COUNT:
			dep[c] = F.ratio_bp(dep[c], tot)
		var split := F.alloc_largest_remainder(spare, dep)
		for c in DE.CLS_COUNT:
			if split[c] > 0:
				led.transfer(DE.ACC_BANK, DE.ACC_HH + c, split[c], DE.Tag.INTEREST_DEP, DE.Cause.RATE)

	## Quarterly: public jobs follow the lever (gov.pub_jobs rows; hands_off = the charter's), as L4's payroll would;
	## whether the treasury can pay them is the bond market's question (_gov_day), not a budget rule's. News when the
	## budget turns from bond-financed deficits to surpluses that repay bonds or back. The Taylor meeting in auto mode.
	## Then owners re-enter short producers (_recap).
	func _quarter(e) -> void:
		var gv = e.gov
		var lev := F.zeros(DE.CLS_COUNT)
		for row in gv.pub_jobs:
			for c in DE.WORK_CLS:
				lev[c] += int(row[2 + c])
		for c in DE.WORK_CLS:
			var w: int = e.labor.wanted_at(DE.ACC_GOV, c)
			if w != lev[c]:
				e.labor.post(DE.ACC_GOV, c, lev[c], maxi(1, F.mulbp(int(gv.pub_wage[c]), paid_bp)), DE.Cause.GOV_SPEND if lev[c] > w else DE.Cause.GOV_CUT)
		var gdp: int = e.indicator(DE.Ind.GDP_Y)
		var dir := 0
		if q_bonds * 100 > gdp:
			dir = 1
		elif -q_bonds * 100 > gdp:
			dir = -1
		if dir != 0 and dir != bond_dir:
			# POLICY_CHANGE subject 0: a = debt, b = the quarter's net bonds; GOV_SPEND = deficit, TAX = surplus repays.
			e.news.log(DE.NewsKind.POLICY_CHANGE, 0, DE.Cause.GOV_SPEND if dir > 0 else DE.Cause.TAX,
				F.ratio_bp(q_bonds, gdp), e.ledger.loan(DE.ACC_GOV), q_bonds)
			bond_dir = dir
		q_bonds = 0
		if q_short != frozen:
			# FIN_CRISIS subject 0: CREDIT_TIGHT = the bank refuses new bonds (debt over DEBT_CAP_BP of GDP) and payroll
			# and benefits prorate; CREDIT_EASY = paid in full again. mag = debt/GDP bp, a = debt, b = today's paid share.
			frozen = q_short
			e.news.log(DE.NewsKind.FIN_CRISIS, 0, DE.Cause.CREDIT_TIGHT if frozen else DE.Cause.CREDIT_EASY,
				F.ratio_bp(e.ledger.loan(DE.ACC_GOV), gdp), e.ledger.loan(DE.ACC_GOV), paid_bp)
		q_short = false
		_taylor(e)
		_recap(e)

	## Stand-in for L3's bank.quarter_meeting in auto mode (model 4.7, Taylor 1993): target = infl + 2 % + (infl - 2 %)/2
	## + gap/2, smoothed 80/20, rounded to 25 bp, at most 1 point a meeting, 0..20 %. gap = stats' output gap (employment
	## gap at the natural rate).
	func _taylor(e) -> void:
		if not e.bank.auto:
			return
		var infl: int = e.indicator(DE.Ind.INFL_BP)
		var gap: int = e.stats.indicator(e.stats.X_GAP_BP)
		var r: int = e.bank.rate_bp()
		var tgt: int = infl + 200 + (infl - 200) / 2 + gap / 2
		var nw: int = (8 * r + 2 * tgt) / 10
		nw = F.divr(nw, 25) * 25
		e.bank.set_rate(clampi(clampi(nw, r - 100, r + 100), 0, 2000))

	## Quarterly re-entry (stand-in for L3 entry and credit): a producer too short of cash to meet the payroll its demand
	## calls for, whose good is short and sells above its unit cost by RECAP_MARGIN_BP, gets owners' equity for
	## RECAP_DAYS of that payroll, out of owners' deposits above their buffer (the same pool as _invest). Without it a
	## producer whose cash reaches zero can never hire again, and its good is gone for good however high its price.
	func _recap(e) -> void:
		var m = e.market
		var led = e.ledger
		var own: int = led.bal(DE.ACC_HH + DE.Cls.OWN)
		var buf: int = DE.needs_cost(m.prices, 4) * e.households.pop_total() * 30
		var pool: int = own - buf
		if pool <= 0:
			return
		var w_now: PackedInt64Array = Market.class_wages(e)
		for i in acct.size():
			var g: int = good[i]
			if m.short_bp[g] < RECAP_SHORT_BP:
				continue
			var si: int = sec[i]
			var sw: int = Market.sector_wage_now(si, w_now)
			var unit_cost: int = sw / maxi(1, upd[i])
			for pair in inputs[i]:
				unit_cost += m.prices[int(pair[0])] * int(pair[1]) / 1000
			if m.prices[g] < F.mulbp(unit_cost, DE.BP + RECAP_MARGIN_BP):
				continue
			var dem := 0
			for k in DE.CAT_COUNT:
				dem += m.dem_cat[g * DE.CAT_COUNT + k]
			var want: int = maxi(int(DE.SECTORS[si].jobs), (dem / maxi(1, nprod[g]) * DE.BP / maxi(1, eff[i]) + upd[i] - 1) / maxi(1, upd[i]))
			var need: int = sw * want * RECAP_DAYS - led.bal(acct[i])
			var amt: int = mini(need, pool / 4)
			if amt <= 0 or led.bal(acct[i]) >= sw * want * 2:
				continue
			led.transfer(DE.ACC_HH + DE.Cls.OWN, acct[i], amt, DE.Tag.EQUITY_IN, DE.Cause.SHORTAGE)
			mark[i] += amt
			pool -= amt

	## Daily owners' investment (stand-in for L3 entry/expansion): a share of deposits above a buffer buys construction
	## and capital goods (CAT_CONSTRUCTION = CAPEX). Accelerator: more when consumer goods are short; the policy rate
	## scales it (neutral 4 %).
	func _invest(e) -> void:
		var m = e.market
		var own: int = e.ledger.bal(DE.ACC_HH + DE.Cls.OWN)
		var buf: int = DE.needs_cost(m.prices, 4) * e.households.pop_total() * 30
		inv_budget = 0
		if own <= buf:
			return
		var sh := 0
		for id in ["food", "bread", "cloth", "household", "luxury", "shelter", "leisure"]:
			sh += m.short_bp[DE.good(id)]
		inv_budget = F.mulbp(own - buf, 100) * (DE.BP + sh * 2 / 7) / DE.BP * 400 / maxi(100, e.bank.rate_bp())

	## Hourly: a 24th of the day's investment budget is ordered each hour, after the hour's output is on offer.
	## (Ordered once at day start, construction - a service that expires unsold at day end - was never there to buy:
	## builders worked all day for nothing and 40 % of owners' investment never happened.)
	func _invest_hour(e, hr: int) -> void:
		if inv_budget <= 0:
			return
		var m = e.market
		for k in INV_GOODS.size():
			var g := DE.good(INV_GOODS[k])
			var day: int = F.mulbp(inv_budget, int(INV_SHARE_BP[k]))
			var units: int = (day * (hr + 1) / 24 - day * hr / 24) / maxi(1, m.prices[g])
			if units > 0:
				m.order(DE.ACC_HH + DE.Cls.OWN, g, units, DE.CAT_CONSTRUCTION)
