extends SceneTree
## Economy harness, L3-L7 view (lane econrest). Same synthetic town as tools/econ_sim.gd (host_stub, no --synth, zero
## private firms at the charter) with every module live; prints one yearly row per seed of what L3-L7 did (firms born /
## bankrupt / mothballed, contracts, loans, bank equity, exchange) next to the headline indicators, and per seed a
## summary: bankruptcy causes, crash episodes (RECESSION / FIN_CRISIS news with the year and cause), the stock index
## path (min / max / final / worst one-year fall), invariant failures (checked every hour).
##   <console exe> --headless --path . -s tools/econ_rest_sim.gd -- --seeds=1..4 --years=100 --policy=hands_off
## Policies as tools/econ_sim.gd: hands_off taylor stimulus austerity hostile_0..hostile_5, plus works (hands_off with
## the works layer). --works=1: the works layer on top of any policy (see WORKS_*). --quiet: summary only.
## Long runs go through cloudtest (tools/cloud_econrest.sh), not Owen's laptop.

const DE = preload("res://sim/econ/defs_econ.gd")
const CE = preload("res://sim/econ/commands_econ.gd")
const Econ = preload("res://sim/econ/econ.gd")
const Host = preload("res://sim/econ/host_stub.gd")
const Defs = preload("res://sim/defs.gd")

## Works layer (--works=1, on by default in tools/cloud_econrest.sh; policy "works" = hands_off + works): the stub town
## has no stage 1-3 sim, so nothing uses colony stock and the state office never runs short (no tender is ever posted).
## The layer adds what the real town does: its builders use building materials every day (pop / 100 units of each),
## the state keeps reserves of them (WORKS_RESERVE: the office buys small gaps on the market and tenders a big one), and
## the player posts a public-works build contract once a game year (budget = twice the estimate, auto-award best value).
## Contracts posted / awarded / done / failed land in the yearly rows; per seed a "works" line counts them by state.
const WORKS_MATS := ["planks", "stone", "cut_stone"]
const WORKS_RESERVE := 150
const WORKS_BUILD := "storage"
const WORKS_EVERY_D := DE.YEAR_DAYS
var works_refused := {}
var works_nb := {}

var opt := {"seeds": [1], "years": 5, "policy": "hands_off", "pop": 2000, "quiet": false, "out": "", "diag": 0, "works": 0}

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
			"years", "pop", "diag", "works":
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
	if _works():
		cmds.append(CE.auto_award(0, true, "best_value"))
		for id in WORKS_MATS:
			cmds.append(CE.set_reserve(0, id, WORKS_RESERVE))
	for c in cmds:
		var why: String = e.apply_command(c, host)
		if why != "":
			print("policy %s: command %s refused: %s" % [p, c.type, why])

func _works() -> bool:
	return int(opt.works) != 0 or opt.policy == "works"

func _works_day(e, host, d: int) -> void:
	for id in WORKS_MATS:
		host.colony.econ_remove(Defs.RES_IDS.find(id), maxi(1, int(opt.pop) / 100))
	if d % WORKS_EVERY_D == 0:
		var spec := {"kind": "build", "budget": int(e.construction.cost_estimate(WORKS_BUILD, 1)) * 2, "bkind": WORKS_BUILD,
			"cell": -1, "days": 20}
		e.contracts.post(spec)          # (a player may order sectors only)
		var why: String = e.contracts.last_error()
		if why != "":
			works_refused[why] = int(works_refused.get(why, 0)) + 1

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
	var header := "seed,year,firms,born,bankrupt,mothball,expand,u_pct,cpi,infl_pct,rate_pct,treasury,gov_debt,loans_firm,bank_eq,index,listed,c_posted,c_awarded,c_done,c_failed,arrears,inv_fail,pop,gdp"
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
	var d_open := {}      # --diag: fid -> 1 founded (building) / 2 built
	var d_death := {}     # --diag: "built|building/sector/cause" -> deaths since the last dump
	var works := _works()
	for y in int(opt.years):
		var yt := {}
		for hr in DE.HOURS_PER_YEAR:
			e.hour(host)
			if hr % DE.HOURS_PER_DAY == 0 and host.has_method("public_day"):
				host.public_day(e)                # F8a: the stub's public buildings make their output
			if works and hr % DE.HOURS_PER_DAY == 0:
				_works_day(e, host, (y * DE.HOURS_PER_YEAR + hr) / DE.HOURS_PER_DAY)
			for rec in e.news.since(seq):
				var k: int = int(rec.kind)
				seq = maxi(seq, int(rec.seq) + 1)     # since(s) returns seq >= s: never re-read the last record
				if k in tally_kinds:
					var key := k
					if k == K.POLICY_CHANGE:
						if int(rec.subject) != 11:      # news.POL_ARREARS
							continue
					yt[key] = int(yt.get(key, 0)) + 1
					tot[key] = int(tot.get(key, 0)) + 1
				if k == K.CONTRACT_FAILED and works:
					var nk: String = ("nobid%d:" % int(rec.b) if int(rec.a) < 0 else ("late:" if int(rec.mag_bp) > 0 else "failed:")) + DE.CAUSE_IDS[int(rec.cause)]
					works_nb[nk] = int(works_nb.get(nk, 0)) + 1
				if k == K.FIRM_OPEN:
					d_open[int(rec.subject)] = 1
				elif k == K.FIRM_EXPAND and int(rec.a) == 0:
					d_open[int(rec.subject)] = 2
				if k == K.FIRM_BANKRUPT:
					var stage: String = "built" if int(d_open.get(int(rec.subject), 2)) == 2 else "building"
					var dk := "%s/%s/%s" % [stage, DE.SECTORS[int(rec.a)].kind if int(rec.a) >= 0 else "?",
						DE.CAUSE_IDS[int(rec.cause)] if int(rec.cause) < DE.CAUSE_COUNT else str(rec.cause)]
					d_death[dk] = int(d_death.get(dk, 0)) + 1
					d_open.erase(int(rec.subject))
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
		var row := "%d,%d,%d,%d,%d,%d,%d,%s,%d,%s,%s,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d" % [seed, y + 1, e.firms.count(),
			int(yt.get(K.FIRM_OPEN, 0)), int(yt.get(K.FIRM_BANKRUPT, 0)), int(yt.get(K.FIRM_MOTHBALL, 0)),
			int(yt.get(K.FIRM_EXPAND, 0)), _pct(e.indicator(DE.Ind.U_BP)), cpi, _pct(infl),
			_pct(e.indicator(DE.Ind.RATE_BP)), e.indicator(DE.Ind.TREASURY), e.indicator(DE.Ind.GOV_DEBT),
			e.bank.loans_firm(), e.bank.equity(), idx, listed, int(yt.get(K.CONTRACT_POSTED, 0)),
			int(yt.get(K.CONTRACT_AWARDED, 0)), int(yt.get(K.CONTRACT_DONE, 0)), int(yt.get(K.CONTRACT_FAILED, 0)),
			int(yt.get(K.POLICY_CHANGE, 0)), e.inv_fail, e.indicator(DE.Ind.POP), e.indicator(DE.Ind.GDP_Y)]
		lines.append(row)
		if int(opt.diag) > 0 and ((y + 1) % int(opt.diag) == 0 or y < 3):
			_diag(e, y + 1, d_death)
			d_death.clear()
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
	if works:
		var ct = e.contracts
		var st := {}
		for it in ct.items:
			var k := "%s_%s" % [ct.KINDS[int(it.kind)], String(it.state)]
			st[k] = int(st.get(k, 0)) + 1
		var pen := 0
		var pay := 0
		for it in ct.items:
			pen += int(it.penalty)
			pay += int(it.paid)
		print("seed=%d works items_kept=%s refused=%s pay_kept=%d penalty_kept=%d owed=%d committed=%d next_cid=%d" % [seed, st,
			works_refused, pay, pen, ct.owed_total(), ct.committed(), ct.next_cid])
		works_refused = {}
		print("seed=%d works failed_by_reason=%s" % [seed, works_nb])
		works_nb = {}
	if String(opt.out) != "":
		DirAccess.make_dir_recursive_absolute(String(opt.out))
		var f := FileAccess.open(String(opt.out).path_join("rest_seed_%d_%s.csv" % [seed, opt.policy]), FileAccess.WRITE)
		if f != null:
			f.store_string("\n".join(lines) + "\n")
	return fails

## --diag=N: a compact dump of the economy's state every N years (and years 1..3): labour per class, firms per sector
## and status, deaths since the last dump (stage / sector / cause), goods (price, shortage, flows, demand by category),
## money by holder, satisfaction, construction.
func _diag(e, y: int, deaths: Dictionary) -> void:
	var hh = e.households
	var lb = e.labor
	var lg = e.ledger
	var m = e.market
	var fm = e.firms
	var s := "D y=%d L" % y
	for c in DE.WORK_CLS:
		s += " c%d pop=%d lf=%d emp=%d part=%d pub=%d vac=%d w=%d pw=%d" % [c, hh.pop(c), hh.lf(c), hh.emp(c), int(hh.part_bp[c]),
			lb.workers_at(DE.ACC_GOV, c), int(lb.vac_c[c]), lb.wage(c), int(e.gov.pub_wage[c])]
	s += " own_pop=%d" % hh.pop(DE.Cls.OWN)
	print(s)
	var sat := "D y=%d SAT" % y
	for c in DE.CLS_COUNT:
		sat += " c%d=" % c
		for t in DE.TIERS:
			sat += "%d%s" % [int(hh.sat[c * DE.TIERS + t]), "/" if t < DE.TIERS - 1 else ""]
	print(sat)
	var per := {}
	for fid in fm.n:
		var st: int = fm.status[fid]
		if st == DE.FS_FREE:
			continue
		var k: String = DE.SECTORS[int(fm.kind[fid])].kind
		if not per.has(k):
			per[k] = [0, 0, 0, 0, 0, 0, 0, 0]
		var r: Array = per[k]
		r[st] += 1
		for c in DE.WORK_CLS:
			r[6] += int(fm.workers_c[fid * DE.CLS_COUNT + c])
			r[7] += int(fm.want_c[fid * DE.CLS_COUNT + c])
	var fs := "D y=%d FIRMS(bld/act/mth/dis/liq wk/want)" % y
	var ks: Array = per.keys()
	ks.sort()
	for k in ks:
		var r: Array = per[k]
		fs += " %s=%d/%d/%d/%d/%d %d/%d" % [k, r[1], r[2], r[3], r[4], r[5], r[6], r[7]]
	print(fs)
	var ds := "D y=%d DEATHS" % y
	var dk: Array = deaths.keys()
	dk.sort()
	for k in dk:
		ds += " %s=%d" % [k, deaths[k]]
	print(ds)
	var gs := "D y=%d GOODS(p short sold/d sup/d offer dem:hh/in/con/gov)" % y
	for g in DE.G:
		var dsum := 0
		for k in DE.CAT_COUNT:
			dsum += int(m.dem_cat[g * DE.CAT_COUNT + k])
		if dsum == 0 and int(m.supply_ema[g]) == 0 and m.supply(g) == 0:
			continue
		gs += " %s=%d %d %d %d %d %d/%d/%d/%d" % [DE.GOOD_IDS[g], int(m.prices[g]), int(m.short_bp[g]), int(m.sales_ema[g]),
			int(m.supply_ema[g]), m.supply(g), int(m.dem_cat[g * DE.CAT_COUNT]), int(m.dem_cat[g * DE.CAT_COUNT + 1]),
			int(m.dem_cat[g * DE.CAT_COUNT + 2]), int(m.dem_cat[g * DE.CAT_COUNT + 3])]
	print(gs)
	var px := "D y=%d PX(p ref short t_short/glut/cost/comp move)" % y
	for gid in ["food", "shelter", "cloth", "wool", "constr", "leisure"]:
		var g := DE.good(gid)
		px += " %s=%d %d %d %d/%d/%d/%d %d" % [gid, int(m.prices[g]), int(m.ref_cost[g]), int(m.short_bp[g]), int(m.terms[g * 4]),
			int(m.terms[g * 4 + 1]), int(m.terms[g * 4 + 2]), int(m.terms[g * 4 + 3]), int(m.move_bp[g])]
	print(px)
	var fb := 0
	var fl := 0
	for fid in fm.n:
		if fm.status[fid] != DE.FS_FREE:
			fb += lg.bal(DE.ACC_FIRM + fid)
			fl += lg.loan(DE.ACC_FIRM + fid)
	var ms := "D y=%d MONEY hh=" % y
	for c in DE.CLS_COUNT:
		ms += "%d%s" % [lg.bal(DE.ACC_HH + c), "/" if c < DE.CLS_COUNT - 1 else ""]
	ms += " firms=%d firm_loans=%d gov=%d gov_loan=%d bank=%d foreign=%d retail_bp=%d" % [fb, fl, lg.bal(DE.ACC_GOV),
		lg.loan(DE.ACC_GOV), lg.bal(DE.ACC_BANK), lg.bal(DE.ACC_FOREIGN), int(m.retail_bp)]
	print(ms)
	var fls := "D y=%d FLOWS(last year)" % y
	for t in DE.TAG_COUNT:
		var x: int = lg.flow(t, DE.PER_PREV_YEAR)
		if x != 0:
			fls += " %s=%d" % [DE.TAG_IDS[t], x]
	print(fls)
	var live := 0
	var crew := 0
	var pj := "D y=%d PROJ(kind work_h done_h mat_bp crew idle_h)" % y
	for p in e.construction.projects:
		if String(p.state) != "done" and String(p.state) != "cancelled":
			live += 1
			crew += int(p.crew)
			if live <= 12:
				pj += " %s %d %d %d %d %d" % [String(p.kind), int(p.work_h), int(p.done_mh) / 1000, e.construction._mat_frac(p),
					int(p.crew), e.h - int(p.last_h)]
	print(pj)
	var en := "D y=%d ENTRY(gap roi blocked wtp in_units)" % y
	var wtp: PackedInt64Array = e.entry._wtp
	var inu: PackedInt64Array = e.entry._in_units
	for si in DE.SECTORS.size():
		if int(e.entry.gap[si]) != 0 or int(e.entry.roi[si]) != 0:
			var go: int = DE.good(String(DE.SECTORS[si].out))
			en += " %s=%d/%d/%d/%d/%d" % [DE.SECTORS[si].kind, int(e.entry.gap[si]), int(e.entry.roi[si]), int(e.entry.blocked[si]),
				wtp[go] if go >= 0 and go < wtp.size() else 0, mini(inu[si], 999999) if si < inu.size() else -1]
	print(en)
	print("D y=%d BUILD live=%d crew=%d crew_h_last=%d entry_born=%d bought=%d expanded=%d no_site=%d booked=%d queue_h=%d hurdle=%d" % [y, live,
		crew, int(e.construction.crew_h_last), int(e.entry.born), int(e.entry.bought), int(e.entry.expanded),
		int(e.entry.no_site), int(e.entry.booked), int(e.construction.queue_h()), int(e.entry.hurdle)])
