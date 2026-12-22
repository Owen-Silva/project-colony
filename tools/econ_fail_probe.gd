extends SceneTree
## Why firms fail (lane econ-levels). The econ gate's own town (tools/econ_sim.gd --cit --policy=hands_off, no --synth) run
## hour by hour; reads only, so the end hash equals the gate's. Per seed it prints
##   FAIL  one line per bankruptcy: day, kind, age, level, workers / posts, days since it last grew, money of its last
##         FLOW_D days (sales, wages and interest), prices against its last good quarter, the
##         sim's own diagnosis (why_firm) and the days of distress the player saw before it closed
##   GROW  how many firms grew a level and what became of them
##   MKT   the town's indicators (unemployment lowest / mean / highest, posts open, wages, inflation, treasury, firms)
##   KINDS bankruptcies and openings per kind
##   <godot> --headless --path . -s tools/econ_fail_probe.gd -- --seeds=1..4 --years=3 [--pop=2000] [--quarters]
## Runs on trees from before the building levels too (tools/cloud_econ_fail.sh copies it into them).

const DE = preload("res://sim/econ/defs_econ.gd")
const Econ = preload("res://sim/econ/econ.gd")
const Host = preload("res://sim/econ/host_stub.gd")
const Sim = preload("res://tools/econ_sim.gd")
const FLOW_D := 20

var opt = {"seeds": [1], "years": 3, "pop": 2000, "quarters": false}

func _init() -> void:
	for a in OS.get_cmdline_user_args():
		var kv = a.trim_prefix("--").split("=", true, 1)
		match kv[0]:
			"seeds":
				var out: Array = []
				for part in kv[1].split(","):
					var ab = part.split("..")
					for x in range(int(ab[0]), int(ab[ab.size() - 1]) + 1):
						out.append(x)
				opt.seeds = out
			"years", "pop":
				opt[kv[0]] = int(kv[1])
			"quarters":
				opt.quarters = true
	for s in opt.seeds:
		_run(int(s))
	print("PROBE END %d seeds" % opt.seeds.size())
	quit(0)

static func _pc(a: int, b: int) -> int:
	return a * 100 / b if b != 0 else 0

## What a firm holds: each input (in stock, unmet demand of its market in %), its own goods, sales a day, plan.
static func _stock_line(e, fid: int) -> String:
	var fm = e.firms
	var si: int = fm.kind[fid]
	var s := ""
	for k in int(fm.s_nin[si]):
		var g: int = fm.s_in_g[si * DE.MAX_INPUTS + k]
		s += "in%d=%d(short%d%%) " % [k, int(fm.inv_in[fid * DE.MAX_INPUTS + k]), int(e.market.short_bp[g]) / 100]
	var o: int = fm.s_g[si]
	return s + "out=%d S=%d plan=%d short%d%% lq=%d" % [int(fm.last_off[fid]) + int(fm.inv_out[fid]), int(fm.sales_ema[fid]),
		int(fm.rate_mu[fid]) * DE.HOURS_PER_DAY / 1000, int(e.market.short_bp[o]) / 100, int(fm.loss_q[fid])]

## Does fid stand still for want of an input: none in store and at least half of what that market is asked for is missing?
static func _starved(e, fid: int) -> bool:
	var fm = e.firms
	var si: int = fm.kind[fid]
	for k in int(fm.s_nin[si]):
		if int(fm.inv_in[fid * DE.MAX_INPUTS + k]) == 0 and int(e.market.short_bp[fm.s_in_g[si * DE.MAX_INPUTS + k]]) >= 5000 and int(fm.last_off[fid]) + int(fm.inv_out[fid]) == 0:
			return true
	return false

static func _staff_of(e, fid: int) -> int:
	var w = 0
	for c in DE.WORK_CLS:
		w += e.labor.workers_at(DE.ACC_FIRM + fid, c)
	return w

static func _charter_keys(e) -> Dictionary:
	var keys := {}
	for row in e.handover_firms():
		var fid := int(row[1])
		keys["%d:%d" % [fid, e.firms.serial_of(fid)]] = true
	return keys

func _run(seed: int) -> void:
	var host = Host.new(seed, int(opt.pop))
	var e = Econ.new()
	e.debug_checks = false
	var inp: Dictionary = host.colony.econ_charter_input()
	Sim._cit_input(inp, int(opt.pop))
	var why: String = e.charter(inp, 0)
	if why != "":
		print("FAILSUM seed=%d charter refused: %s" % [seed, why])
		return
	var fm = e.firms
	var charter := _charter_keys(e)
	var hist = {}        # "fid:serial" -> Array of day rows [rev, pay, int, cash, loan, staff, price, tax]
	var born = {}        # key -> [day, kind, charter]
	var grew = {}        # key -> [[day, old, new], ...]
	var lvl = {}         # key -> level seen last
	var pay_peak = {}
	var dist_day = {}    # key -> first day of the current distress
	var dead = {}
	var n_open = {}
	var n_dead = {}
	var n_why = {}
	var u_sum = 0
	var u_min = 1 << 40
	var u_max = 0
	var v_sum = 0
	var days = int(opt.years) * DE.YEAR_DAYS
	var infl_max = -(1 << 40)
	var infl_sum = 0
	var hours = 0
	for d in days:
		for hr in DE.HOURS_PER_DAY:
			e.hour(host)
			if hr == 0 and host.has_method("public_day"):
				host.public_day(e)
			var u: int = e.indicator(DE.Ind.U_BP)
			u_sum += u
			hours += 1
			if d > 0:
				u_min = mini(u_min, u)
				u_max = maxi(u_max, u)
			for fid in fm.n:
				var st: int = fm.status[fid]
				if st == DE.FS_FREE or (hr != DE.HOURS_PER_DAY - 1 and st != DE.FS_LIQUIDATING):
					continue
				var key = "%d:%d" % [fid, fm.serial_of(fid)]
				if dead.has(key):
					continue
				var kd = String(DE.SECTORS[fm.kind[fid]].kind)
				if not born.has(key):
					born[key] = [d, kd, charter.has(key)]
					hist[key] = []
					grew[key] = []
					lvl[key] = int(fm.level[fid])
					if not charter.has(key):
						n_open[kd] = int(n_open.get(kd, 0)) + 1
				if st != DE.FS_BUILDING and int(fm.level[fid]) > int(lvl[key]) and not hist[key].is_empty():
					grew[key].append([d, int(lvl[key]), int(fm.level[fid])])
				lvl[key] = int(fm.level[fid])
				if st == DE.FS_BUILDING:
					continue
				pay_peak[key] = maxi(int(pay_peak.get(key, 0)), int(fm.pay_d[fid]))
				if st != DE.FS_LIQUIDATING:
					if st == DE.FS_DISTRESS:
						if not dist_day.has(key):
							dist_day[key] = d
					else:
						dist_day.erase(key)
					var acct = DE.ACC_FIRM + fid
					hist[key].append([int(fm.rev_d[fid]), int(fm.pay_d[fid]), int(fm.int_d[fid]), int(e.ledger.bal(acct)), int(e.ledger.loan(acct)),
						_staff_of(e, fid), int(e.market.prices[fm.s_g[fm.kind[fid]]]), int(fm.sales_ema[fid])])
					if hist[key].size() > FLOW_D + 1:
						hist[key].pop_front()
					continue
				dead[key] = d
				n_dead[kd] = int(n_dead.get(kd, 0)) + 1
				var w = _fail_line(e, seed, d, fid, hist[key], born[key], grew[key], int(dist_day.get(key, d)), int(pay_peak[key]))
				n_why[w] = int(n_why.get(w, 0)) + 1
		v_sum += e.indicator(DE.Ind.VAC_BP)
		var inf: int = e.indicator(DE.Ind.INFL_BP)
		if d >= DE.QUARTER_DAYS:
			infl_max = maxi(infl_max, inf)
			infl_sum += inf
		if opt.quarters and (d + 1) % DE.QUARTER_DAYS == 0:
			print("Q seed=%d day=%d u=%.2f vac=%.2f wage=%d cpi=%d infl=%.2f treasury=%dk firms=%d dead=%d" % [seed, d + 1, e.indicator(DE.Ind.U_BP) / 100.0,
				e.indicator(DE.Ind.VAC_BP) / 100.0, e.indicator(DE.Ind.WAGE_INDEX), e.indicator(DE.Ind.CPI), inf / 100.0,
				e.indicator(DE.Ind.TREASURY) / 1000, e.indicator(DE.Ind.FIRMS), dead.size()])
			var ch: Array = []
			for key in born:
				if born[key][2] and not dead.has(key):
					var cf = int(String(key).get_slice(":", 0))
					ch.append("%s L%d %d/%d cash=%dk loan=%dk %s" % [born[key][1], int(fm.level[cf]), _staff_of(e, cf), fm.jobs_at(fm.kind[cf], int(fm.level[cf])),
						e.ledger.bal(DE.ACC_FIRM + cf) / 1000, e.ledger.loan(DE.ACC_FIRM + cf) / 1000, _stock_line(e, cf)])
			print("CH seed=%d day=%d %s" % [seed, d + 1, " | ".join(ch)])
			# What the last entry scan saw of the raw goods' sectors: gap (units a day), return against the hurdle, what
			# blocked it (1 = an input nobody makes, 3 = its producers cannot fill their places), input to be had.
			var en: Array = []
			var ey = e.entry
			for kd in ["farm", "mill", "bakery", "quarry", "mason", "shop"]:
				var sx: int = DE.sector(kd)
				if sx < 0 or sx >= ey.gap.size():
					continue
				en.append("%s gap=%d roi=%d blk=%d in=%d makers=%d" % [kd, int(ey.gap[sx]), int(ey.roi[sx]), int(ey.blocked[sx]) if sx < ey.blocked.size() else -1,
					mini(99999, int(ey._in_units[sx])) if sx < ey._in_units.size() else -1, int(ey._prod_n[sx]) if sx < ey._prod_n.size() else -1])
			print("ENT seed=%d day=%d hurdle=%d pool=%dk %s" % [seed, d + 1, int(ey.hurdle), int(ey._pool) / 1000, " | ".join(en)])
	var g_n = 0
	var g_dead = 0
	var g_steps = 0
	for key in grew:
		if grew[key].is_empty():
			continue
		g_n += 1
		g_steps += grew[key].size()
		if dead.has(key):
			g_dead += 1
	var all_b = born.size()
	print("GROW seed=%d firms=%d grew=%d steps=%d grew_then_failed=%d never_grew=%d never_grew_failed=%d" % [seed, all_b, g_n, g_steps, g_dead,
		all_b - g_n, dead.size() - g_dead])
	print("MKT seed=%d Umin=%.2f Umean=%.2f Umax=%.2f vac_mean=%.2f wage_end=%d cpi_end=%d infl_mean=%.2f infl_max=%.2f treasury=%dk firms_end=%d pop=%d" % [seed,
		u_min / 100.0, u_sum / maxi(1, hours) / 100.0, u_max / 100.0, v_sum / maxi(1, days) / 100.0, e.indicator(DE.Ind.WAGE_INDEX),
		e.indicator(DE.Ind.CPI), infl_sum / maxi(1, days - DE.QUARTER_DAYS) / 100.0, infl_max / 100.0, e.indicator(DE.Ind.TREASURY) / 1000,
		e.indicator(DE.Ind.FIRMS), e.indicator(DE.Ind.POP)])
	print("KINDS seed=%d dead=%s opened=%s" % [seed, str(n_dead).replace(" ", ""), str(n_open).replace(" ", "")])
	print("FAILSUM seed=%d years=%d bankrupt=%d by=%s hash=%d" % [seed, int(opt.years), dead.size(), str(n_why).replace(" ", ""), e.state_hash()])

## The final daily books survive liquidation. Cash and staff have already been cleared.
static func _flows(h: Array, fm, fid: int) -> Array:
	var sums := [int(fm.rev_d[fid]), int(fm.pay_d[fid]), int(fm.int_d[fid])]
	for i in range(maxi(0, h.size() - FLOW_D + 1), h.size()):
		for j in 3:
			sums[j] += h[i][j]
	return sums

## One bankruptcy; returns the line of its books that broke it.
func _fail_line(e, seed: int, d: int, fid: int, h: Array, b: Array, g: Array, dd: int, peak: int) -> String:
	var fm = e.firms
	var si: int = fm.kind[fid]
	var sums := _flows(h, fm, fid)
	var rev := int(sums[0])
	var pay := int(sums[1])
	var itr := int(sums[2])
	var mat: int = _pc(int(fm.vc_mat[fid]), int(fm.vc_unit[fid])) if fm.vc_unit[fid] > 0 else 0
	var price: int = e.market.prices[fm.s_g[si]]
	var last: Array = h[h.size() - 1] if h.size() > 0 else [0, 0, 0, 0, 0, 0, price, 0]
	var old: Array = h[0] if h.size() > 0 else last
	var ws: Array = []
	for x in fm.why_firm(fid):
		ws.append("%s%d" % [DE.CAUSE_IDS[x.cause], int(x.pct_bp) / 100])
	# The line that broke it: what the money of the last days went to, against what came in.
	var line = "no_buyers"
	if h.is_empty():
		line = "never_opened"
	elif "occ" in fm and si == fm._house_si() and last[3] >= 0 and dd == d:
		line = "no_tenants"
	elif _starved(e, fid):
		line = "no_inputs"
	elif rev >= pay + itr and itr * 4 > rev:
		line = "debt"
	elif int(fm.ref_sales[fid]) > 0 and int(fm.sales_ema[fid]) * 2 < int(fm.ref_sales[fid]):
		line = "no_buyers"
	elif rev * 2 < pay:
		line = "no_buyers"
	elif price < int(fm.vc_unit[fid]):
		line = "inputs" if int(fm.vc_mat[fid]) - int(fm.ref_mat[fid]) > int(fm.vc_lab[fid]) - int(fm.ref_lab[fid]) else "wages"
	elif itr * 4 > rev:
		line = "debt"
	else:
		line = "wages" if pay > rev else "other"
	var last_g = "-" if g.is_empty() else "L%d>L%d %dd ago" % [g[g.size() - 1][1], g[g.size() - 1][2], d - int(g[g.size() - 1][0])]
	print("FAIL seed=%d day=%d %s%s age=%d L%d staff=%d/%d grew=%s line=%s | %dd: sales=%dk wages=%dk interest=%dk | cash=%dk loan=%dk(%dk) | price=%d ref=%d cost=%d(lab %d ref %d, mat %d ref %d; mat%%=%d) sold/d=%d ref=%d | grew steps=%d distress=%dd peak_pay=%dk | why=%s" % [
		seed, d, b[1], "(charter)" if b[2] else "", d - int(b[0]), int(fm.level[fid]), last[5], fm.jobs_at(si, int(fm.level[fid])), last_g, line,
		mini(FLOW_D, h.size() + 1), rev / 1000, pay / 1000, itr / 1000, last[3] / 1000, last[4] / 1000, old[4] / 1000, price, int(fm.ref_price[fid]), int(fm.vc_unit[fid]),
		int(fm.vc_lab[fid]), int(fm.ref_lab[fid]), int(fm.vc_mat[fid]), int(fm.ref_mat[fid]), mat, int(fm.sales_ema[fid]), int(fm.ref_sales[fid]), g.size(), d - dd, peak / 1000, " ".join(ws)])
	return line
