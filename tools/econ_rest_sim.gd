extends SceneTree
## Economy harness, L3-L7 view (lane econrest). Same synthetic town as tools/econ_sim.gd (host_stub, no --synth, zero
## private firms at the charter) with every module live; prints one yearly row per seed of what L3-L7 did (firms born /
## bankrupt / mothballed, contracts, loans, bank equity, exchange) next to the headline indicators, and per seed a
## summary: bankruptcy causes, crash episodes (RECESSION / FIN_CRISIS news with the year and cause), the stock index
## path (min / max / final / worst one-year fall), invariant failures (checked every hour).
##   <console exe> --headless --path . -s tools/econ_rest_sim.gd -- --seeds=1..4 --years=100 --policy=hands_off
## Policies as tools/econ_sim.gd: hands_off taylor stimulus austerity hostile_0..hostile_5. --quiet: summary only.
## Long runs go through cloudtest (tools/cloud_econrest.sh), not Owen's laptop.

const DE = preload("res://sim/econ/defs_econ.gd")
const CE = preload("res://sim/econ/commands_econ.gd")
const Econ = preload("res://sim/econ/econ.gd")
const Host = preload("res://sim/econ/host_stub.gd")

var opt := {"seeds": [1], "years": 5, "policy": "hands_off", "pop": 2000, "quiet": false, "out": ""}

func _init() -> void:
	for a in OS.get_cmdline_user_args():
		var kv := a.trim_prefix("--").split("=", true, 1)
		match kv[0]:
			"seeds":
				var s: String = kv[1]
				var out: Array = []
				if s.contains(".."):
					var ab := s.split("..")
					for x in range(int(ab[0]), int(ab[1]) + 1):
						out.append(x)
				else:
					for x in s.split(","):
						out.append(int(x))
				opt.seeds = out
			"years", "pop":
				opt[kv[0]] = int(kv[1])
			"policy", "out":
				opt[kv[0]] = kv[1]
			"quiet":
				opt.quiet = true
	var bad := 0
	for seed in opt.seeds:
		bad += 1 if _run(int(seed)) > 0 else 0
	if bad == 0:
		print("REST OK %d seeds policy=%s" % [opt.seeds.size(), opt.policy])
	else:
		print("REST FAIL %d of %d seeds policy=%s" % [bad, opt.seeds.size(), opt.policy])
	quit(0)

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
	return "%s%d.%02d" % ["-" if bp < 0 else "", absi(bp) / 100, absi(bp) % 100]

func _run(seed: int) -> int:
	var host = Host.new(seed, int(opt.pop))
	var e = Econ.new()
	e.debug_checks = true
	var why: String = e.charter(host.colony.econ_charter_input(), 0)
	if why != "":
		print("seed=%d charter refused: %s" % [seed, why])
		return 1
	_policy(e, host)
	var K := DE.NewsKind
	var tally_kinds := [K.FIRM_OPEN, K.FIRM_BANKRUPT, K.FIRM_MOTHBALL, K.FIRM_EXPAND, K.CONTRACT_POSTED,
		K.CONTRACT_AWARDED, K.CONTRACT_DONE, K.CONTRACT_FAILED, K.LISTING, K.RECESSION, K.FIN_CRISIS, K.INFLATION,
		K.DEFLATION, K.RECOVERY, K.EXCHANGE_OPEN, K.NATIONALIZED, K.PRIVATIZED, K.POLICY_CHANGE]
	var bk_cause := {}
	var episodes: Array = []
	var seq: int = e.news.seq()
	var header := "seed,year,firms,born,bankrupt,mothball,expand,u_pct,cpi,infl_pct,rate_pct,treasury,gov_debt,loans_firm,bank_eq,index,listed,c_posted,c_awarded,c_done,c_failed,arrears,inv_fail"
	var lines: Array = [header]
	if not opt.quiet:
		print(header)
	var cpi_prev: int = e.indicator(DE.Ind.CPI)
	var idx_min := 1 << 50
	var idx_max := 0
	var idx_prev: int = e.indicator(DE.Ind.STOCK_INDEX)
	var worst_fall := 0
	var worst_fall_y := 0
	var tot := {}
	var exch_open_y := -1
	for y in int(opt.years):
		var yt := {}
		for hr in DE.HOURS_PER_YEAR:
			e.hour(host)
			for rec in e.news.since(seq):
				var k: int = int(rec.kind)
				seq = maxi(seq, int(rec.seq))
				if k in tally_kinds:
					var key := k
					if k == K.POLICY_CHANGE:
						if int(rec.subject) != 11:      # news.POL_ARREARS
							continue
					yt[key] = int(yt.get(key, 0)) + 1
					tot[key] = int(tot.get(key, 0)) + 1
				if k == K.FIRM_BANKRUPT:
					var cn: String = DE.CAUSE_IDS[int(rec.cause)] if int(rec.cause) < DE.CAUSE_COUNT else str(rec.cause)
					bk_cause[cn] = int(bk_cause.get(cn, 0)) + 1
				if k in [K.RECESSION, K.FIN_CRISIS, K.RECOVERY, K.INFLATION, K.DEFLATION]:
					episodes.append("y%d:%s(%s)" % [y + 1, DE.NEWS_IDS[k], DE.CAUSE_IDS[int(rec.cause)] if int(rec.cause) < DE.CAUSE_COUNT else str(rec.cause)])
				if k == K.EXCHANGE_OPEN and exch_open_y < 0:
					exch_open_y = y + 1
		var cpi: int = e.indicator(DE.Ind.CPI)
		var infl: int = (cpi - cpi_prev) * 10000 / cpi_prev if cpi_prev > 0 else 0
		cpi_prev = cpi
		var idx: int = e.indicator(DE.Ind.STOCK_INDEX)
		idx_min = mini(idx_min, idx)
		idx_max = maxi(idx_max, idx)
		if idx_prev > 0 and (idx - idx_prev) * 10000 / idx_prev < worst_fall:
			worst_fall = (idx - idx_prev) * 10000 / idx_prev
			worst_fall_y = y + 1
		idx_prev = idx
		var listed := 0
		for fid in e.firms.active_ids():
			if e.exchange.listed(fid):
				listed += 1
		var row := "%d,%d,%d,%d,%d,%d,%d,%s,%d,%s,%s,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d" % [seed, y + 1, e.firms.count(),
			int(yt.get(K.FIRM_OPEN, 0)), int(yt.get(K.FIRM_BANKRUPT, 0)), int(yt.get(K.FIRM_MOTHBALL, 0)),
			int(yt.get(K.FIRM_EXPAND, 0)), _pct(e.indicator(DE.Ind.U_BP)), cpi, _pct(infl),
			_pct(e.indicator(DE.Ind.RATE_BP)), e.indicator(DE.Ind.TREASURY), e.indicator(DE.Ind.GOV_DEBT),
			e.bank.loans_firm(), e.bank.equity(), idx, listed, int(yt.get(K.CONTRACT_POSTED, 0)),
			int(yt.get(K.CONTRACT_AWARDED, 0)), int(yt.get(K.CONTRACT_DONE, 0)), int(yt.get(K.CONTRACT_FAILED, 0)),
			int(yt.get(K.POLICY_CHANGE, 0)), e.inv_fail]
		lines.append(row)
		if not opt.quiet:
			print(row)
	var fails: int = e.inv_fail + (0 if e.check_invariants().is_empty() else 1)
	print("seed=%d policy=%s years=%d firms_end=%d born=%d bankrupt=%d mothball=%d expand=%d contracts posted=%d awarded=%d done=%d failed=%d listings=%d exchange_open_year=%d index min=%d max=%d final=%d worst_year_fall=%s%% (y%d) u_end=%s cpi_end=%d gov_debt=%d invariant_fail=%d%s" % [
		seed, opt.policy, int(opt.years), e.firms.count(), int(tot.get(K.FIRM_OPEN, 0)), int(tot.get(K.FIRM_BANKRUPT, 0)),
		int(tot.get(K.FIRM_MOTHBALL, 0)), int(tot.get(K.FIRM_EXPAND, 0)), int(tot.get(K.CONTRACT_POSTED, 0)),
		int(tot.get(K.CONTRACT_AWARDED, 0)), int(tot.get(K.CONTRACT_DONE, 0)), int(tot.get(K.CONTRACT_FAILED, 0)),
		int(tot.get(K.LISTING, 0)), exch_open_y, idx_min, idx_max, idx_prev, _pct(worst_fall), worst_fall_y,
		_pct(e.indicator(DE.Ind.U_BP)), e.indicator(DE.Ind.CPI), e.indicator(DE.Ind.GOV_DEBT), fails,
		(" first=" + e.inv_first) if e.inv_first != "" else ""])
	var bk: Array = []
	for k in bk_cause.keys():
		bk.append("%s=%d" % [k, bk_cause[k]])
	bk.sort()
	print("seed=%d bankrupt_causes %s" % [seed, " ".join(bk)])
	print("seed=%d episodes %s" % [seed, " ".join(episodes.slice(0, 40))])
	if String(opt.out) != "":
		DirAccess.make_dir_recursive_absolute(String(opt.out))
		var f := FileAccess.open(String(opt.out).path_join("rest_seed_%d_%s.csv" % [seed, opt.policy]), FileAccess.WRITE)
		if f != null:
			f.store_string("\n".join(lines) + "\n")
	return fails
