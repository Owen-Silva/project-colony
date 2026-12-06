extends SceneTree
## Headless economy-only harness (model 13.2). No world, no agents: a synthetic colony (sim/econ/host_stub.gd) is
## chartered and the economy runs hour by hour through Econ.hour(). Prints yearly CSV rows per seed and one summary
## line per seed, then "OK N seeds" / "FAIL k of N seeds" (FAIL = an invariant broke at least once).
##   godot --headless --path . -s tools/econ_sim.gd -- --seeds=1..20 --years=100 --policy=hands_off --pop=2000
## Options: --seeds=A..B | A,B,C   --years=N   --policy=hands_off|taylor|stimulus|austerity|hostile_0..hostile_5
##          --pop=N   --firms=N (stub firms created at the charter)   --out=DIR (CSV per seed; default: stdout only)
##          --profile (time every slot; debug checks off while timing)   --no-checks   --quiet (no CSV on stdout)
## Long runs (100 years x many seeds) go through cloudtest, not Owen's laptop.

const DE = preload("res://sim/econ/defs_econ.gd")
const CE = preload("res://sim/econ/commands_econ.gd")
const Econ = preload("res://sim/econ/econ.gd")
const Host = preload("res://sim/econ/host_stub.gd")

var opt := {"seeds": [1], "years": 5, "policy": "hands_off", "pop": 2000, "firms": 0, "out": "", "profile": false,
	"checks": true, "quiet": false}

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
	var host = Host.new(seed, int(opt.pop))
	var e = Econ.new()
	e.debug_checks = bool(opt.checks) and not bool(opt.profile)
	var why: String = e.charter(host.colony.econ_charter_input(), 0)
	if why != "":
		print("seed=%d charter refused: %s" % [seed, why])
		return 1
	for i in int(opt.firms):
		e.firms.create(DE.SECTORS[i % DE.SECTORS.size()].kind, i, DE.ACC_HH + DE.Cls.OWN)
	_policy(e, host)
	var header := "seed,year,gdp,u_pct,cpi,infl_pct,rate_pct,treasury,money,firms,bankrupt_y,debt_gdp_pct,stock_index,pop"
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
				e.hour(host)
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
			e.indicator(DE.Ind.POP)]
		lines.append(row)
		if not opt.quiet:
			print(row)
	# A final full check even when hourly checks were off (profiling).
	var final_fail: Array = e.check_invariants()
	var fails: int = e.inv_fail + (1 if not final_fail.is_empty() else 0)
	print("seed=%d years=%d Umin=%s Umax=%s pi_min=%s pi_max=%s gdp_cycle_amp=%s bankruptcies=%d invariant_fail=%d hash=%d%s" % [
		seed, int(opt.years), _pct(u_min), _pct(u_max), _pct(pi_min), _pct(pi_max), _pct(gdp_amp_bp), bankrupt, fails,
		e.state_hash(), (" first=" + e.inv_first) if e.inv_first != "" else (" final=" + str(final_fail[0]) if not final_fail.is_empty() else "")])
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
