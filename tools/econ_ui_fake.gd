extends RefCounted
## Fake economy snapshots for the economy screens (lane econui): the ECON_CONTRACT section 8 shape, filled with
## believable numbers for five scenarios, so every screen can be built, tested and screenshotted before the sim
## lands. Deterministic (integer hash, no RNG). Module parts follow the shapes the L2-L7 lanes already emit
## (market/hh/labor from L2, firms/bank from L3, gov/contracts/news from L4, officials from L7).
##   EconUiFake.make("boom") -> Dictionary      EconUiFake.SCENARIOS = ["early", "boom", "recession", "crash", "big"]
##
## EXTENSION keys the screens use that section 8 does not list yet (reported to the lead; screens degrade
## gracefully without them):
##   stats.hist {ind_id: [daily values, oldest first, <= 60]}      charts on the overview
##   stats.why  {ind_id: [{cause, pct_bp, evidence}]}               fake stand-in for econ.why(ind) (live: facade call)
##   firms.name[] firms.workers[] firms.profit_q[] firms.wage[] firms.payroll[] firms.state[] (1 = state-owned) firms.gov_bp[]
##     (treasury stake, bp) firms.listed[] firms.bldg[] (building id, -1 = none)      parallel to firms.fid[]
##   exch.stocks[] of {fid, sym, name, price, prev, chg_bp, shares, gov_shares, cap, eps, div_bp, hist[]}
##   exch.index_hist[] (daily), exch.ready {firms, firms_need, pop, pop_need, years, years_need} (while closed)
##   officials.candidates[].honesty ("clean" / "rumours" / "doubts": a hint, never the truth)
##   officials.roles[].official.honesty, .portrait (int seed)      news.items[].text filled (L4 templates)

const DE = preload("res://sim/econ/defs_econ.gd")

const SCENARIOS := ["early", "boom", "recession", "crash", "big"]
const DAYS := 60
const M := 1000   # mills per coin

const FIRM_A := ["Cedar", "Harrow", "Orchard", "Brightwater", "Stonegate", "Fenwick", "Ashby", "Marrow", "Kestrel",
	"Oakhollow", "Redfern", "Willow", "Tamsin", "Corvel", "Ironside", "Larkspur", "Holloway", "Quill", "Barrow", "Ember"]
const FIRM_B := {
	"woodcutter": "Timber", "quarry": "Quarries", "forager": "Foragers", "farm": "Farms", "ranch": "Ranch",
	"butcher": "Meats", "sawmill": "Mill", "mill": "Flour", "bakery": "Bakeries", "weaver": "Weavers",
	"mason": "Masonry", "mine": "Mining", "coal_mine": "Colliery", "smelter": "Ironworks", "machine_shop": "Machine Co.",
	"workshop": "Workshop", "atelier": "Atelier", "housing": "Homes", "builder": "Builders", "shop": "Stores",
	"tavern": "Tavern",
}
const FIRST := ["Mara", "Tobin", "Ilse", "Corwin", "Edda", "Falk", "Nell", "Oren", "Petra", "Silas", "Vera", "Wynn",
	"Aldo", "Bryn", "Cass", "Dorian", "Hale", "Juno", "Lise", "Rook"]
const LAST := ["Quill", "Ashdown", "Harrow", "Pell", "Vance", "Merrit", "Coldwell", "Thorne", "Brask", "Linden",
	"Oakes", "Rusk", "Selby", "Tarrow", "Wexley", "Yarrow"]
const STYLES := {"governor": ["Cautious", "Balanced", "Hawkish"], "finance": ["Thrifty", "Balanced", "Big spender"],
	"works": ["Careful", "Steady", "Builder"], "labour": ["Pro-business", "Balanced", "Pro-worker"]}

## A scenario's full snapshot.
static func make(name: String) -> Dictionary:
	var c: Dictionary = _cfg(name)
	var s := {"chartered": true, "h": int(c.day) * 24 + 14, "day": int(c.day), "quarter": int(c.day) / 3,
		"year": int(c.day) / DE.YEAR_DAYS, "hour_of_day": 14,
		"currency": {"name": "Veloran", "symbol": "VEL"}}
	s.cur = s.currency.duplicate()
	var firms := _firms(c)
	s.firms = firms
	s.ind = _ind(c, firms)
	s.stats = _stats(c, s)
	s.ledger = _ledger(c)
	s.market = _market(c)
	s.hh = _hh(c)
	s.labor = _labor(c)
	s.bank = {"rate_bp": int(c.rate), "auto": bool(c.rate_auto), "credit_cond": int(c.credit)}
	s.construction = {"projects": []}
	s.gov = _gov(c)
	s.contracts = _contracts(c, firms)
	s.officials = _officials(c)
	s.exch = _exch(c, firms)
	s.freight = _freight(String(name), int(s.market.price[DE.FREIGHT]))
	s.news = {"items": _news(c, s)}
	s["scenario"] = name
	return s

## An unchartered snapshot (the camp before the Town Hall).
static func unchartered() -> Dictionary:
	return {"chartered": false, "h": 0, "day": 0, "quarter": 0, "year": 0, "hour_of_day": 0,
		"currency": {"name": "", "symbol": ""}}

static func _cfg(name: String) -> Dictionary:
	match name:
		"early":
			return {"seed": 11, "day": 2, "pop": 180, "nfirms": 6, "u": 600, "infl": 150, "growth": 0, "rate": 400,
				"rate_auto": true, "treasury": 42000, "debt": 0, "credit": 0, "gdp": 310000, "trend": 0, "exch": false,
				"nlisted": 0, "idx_from": 10000, "idx_to": 10000, "officials": [], "ncontracts": 1, "wage": 12000,
				"distress": 0, "bankrupt": 0, "shape": "flat"}
		"boom":
			return {"seed": 23, "day": 74, "pop": 1450, "nfirms": 28, "u": 340, "infl": 640, "growth": 920, "rate": 650,
				"rate_auto": false, "treasury": 384000, "debt": 50000, "credit": 400, "gdp": 4200000, "trend": 1, "exch": true,
				"nlisted": 12, "idx_from": 10200, "idx_to": 14800, "officials": ["governor", "finance"], "ncontracts": 6,
				"wage": 17500, "distress": 0, "bankrupt": 1, "shape": "up"}
		"recession":
			return {"seed": 37, "day": 130, "pop": 1320, "nfirms": 24, "u": 1220, "infl": -80, "growth": -450, "rate": 300,
				"rate_auto": true, "treasury": 91000, "debt": 160000, "credit": -300, "gdp": 3300000, "trend": -1,
				"exch": true, "nlisted": 10, "idx_from": 13400, "idx_to": 11100, "officials": ["labour"], "ncontracts": 4,
				"wage": 14000, "distress": 3, "bankrupt": 4, "shape": "down"}
		"crash":
			return {"seed": 41, "day": 210, "pop": 2650, "nfirms": 40, "u": 1540, "infl": 310, "growth": -910, "rate": 900,
				"rate_auto": false, "treasury": 58000, "debt": 420000, "credit": -800, "gdp": 6100000, "trend": -1,
				"exch": true, "nlisted": 20, "idx_from": 16200, "idx_to": 9800, "officials": ["governor", "finance", "works", "labour"],
				"ncontracts": 5, "wage": 16000, "distress": 6, "bankrupt": 7, "shape": "crash"}
		_:   # "big"
			return {"seed": 53, "day": 400, "pop": 9200, "nfirms": 64, "u": 480, "infl": 230, "growth": 310, "rate": 450,
				"rate_auto": true, "treasury": 2400000, "debt": 600000, "credit": 150, "gdp": 31000000, "trend": 1,
				"exch": true, "nlisted": 40, "idx_from": 21000, "idx_to": 23800,
				"officials": ["governor", "finance", "works", "labour", "planning", "industry", "food", "transport", "fund", "anticorruption", "statistics"],
				"ncontracts": 9, "wage": 21000, "distress": 1, "bankrupt": 1, "shape": "up"}

## Integer hash in 0..m-1.
static func _r(seed: int, a: int, b: int, m: int) -> int:
	var x: int = (seed * 2654435761 + a * 40503 + b * 9973 + 12345) & 0x7fffffff
	x = ((x >> 13) ^ x) * 1103515245 & 0x7fffffff
	return (x >> 7) % maxi(1, m)

## A daily series of DAYS values from `from` to `to` with a scenario shape and small hashed wiggle.
static func _series(seed: int, key: int, from: int, to: int, shape: String, wiggle: int) -> Array:
	var out: Array = []
	for i in DAYS:
		var v: int
		match shape:
			"crash":
				# climbs for 2/3 of the window, then falls hard
				var peak := from + (from - to) / 4
				v = from + (peak - from) * i / 40 if i < 40 else peak - (peak - to) * (i - 40) / (DAYS - 41)
			"down":
				v = from + (to - from) * i * i / ((DAYS - 1) * (DAYS - 1))
			_:
				v = from + (to - from) * i / (DAYS - 1)
		v += (_r(seed, key, i, 2 * wiggle + 1) - wiggle) if wiggle > 0 else 0
		out.append(v)
	out[DAYS - 1] = to
	return out

static func _firms(c: Dictionary) -> Dictionary:
	var n := int(c.nfirms)
	var f := {"fid": [], "kind": [], "status": [], "level": [], "cash": [], "debt": [], "name": [], "workers": [],
		"profit_q": [], "wage": [], "payroll": [], "state": [], "gov_bp": [], "listed": [], "bldg": [],
		"want": [], "ov_jobs": [], "ov_pay": [], "jmax": [], "wage_mkt": []}
	var used := {}
	for i in n:
		var si := _r(int(c.seed), i, 1, DE.SECTORS.size())
		if i < 6:
			si = [6, 3, 2, 8, 18, 19][i]      # sawmill, farm, forager, bakery, builder, shop first
		var kind: String = DE.SECTORS[si].kind
		var nm := "%s %s" % [FIRM_A[_r(int(c.seed), i, 2, FIRM_A.size())], FIRM_B.get(kind, "Co.")]
		if used.has(nm):
			nm = "%s & %s %s" % [FIRM_A[_r(int(c.seed), i, 3, FIRM_A.size())], FIRM_A[_r(int(c.seed), i, 4, FIRM_A.size())],
				FIRM_B.get(kind, "Co.")]
		used[nm] = true
		var lvl := 1 + _r(int(c.seed), i, 5, 2 + int(c.nfirms) / 20)
		var st := DE.FS_ACTIVE
		if i >= n - int(c.distress):
			st = DE.FS_DISTRESS
		elif i == 7 and int(c.trend) < 0:
			st = DE.FS_MOTHBALL
		elif i == n - int(c.distress) - 1 and int(c.trend) > 0:
			st = DE.FS_BUILDING
		var wk: int = int(DE.SECTORS[si].jobs) * DE.level_mult_bp(si, lvl) / DE.BP * (2 + _r(int(c.seed), i, 6, 4))
		if st == DE.FS_MOTHBALL or st == DE.FS_BUILDING:
			wk = 0
		var profit: int = (wk * int(c.wage) * (3 + _r(int(c.seed), i, 7, 6)) / 10) * (1 if int(c.trend) >= 0 else -1)
		if int(c.trend) < 0 and _r(int(c.seed), i, 8, 3) == 0:
			profit = -profit / 2
		if st == DE.FS_DISTRESS:
			profit = -absi(profit) - 4000 * M
		f.fid.append(i * 2 + 1)
		f.kind.append(si)
		f.status.append(st)
		f.level.append(lvl)
		f.cash.append(maxi(-9000 * M, profit * 3 + (20000 + _r(int(c.seed), i, 9, 90000)) * M / 10) if st != DE.FS_DISTRESS else -_r(int(c.seed), i, 9, 6000) * M)
		f.debt.append(_r(int(c.seed), i, 10, 60) * 1000 * M / 10)
		f.name.append(nm)
		f.workers.append(wk)
		f.profit_q.append(profit)
		f.wage.append(int(c.wage) * int(DE.sector_wage(si, 10000)) / 10000)
		f.payroll.append(wk * int(f.wage[f.wage.size() - 1]))
		var state := 1 if i % 9 == 4 else 0
		f.state.append(state)
		f.gov_bp.append(10000 if state == 1 else (5200 if i == 2 and int(c.nlisted) > 0 else (1500 if i == 5 and int(c.nlisted) > 0 else 0)))
		f.listed.append(int(c.nlisted) > 0 and state == 0 and i <= int(c.nlisted))
		f.bldg.append(100 + i if state == 1 else -1)
		f.want.append(wk)    # v021-statefirm: posts wanted, the player's orders (Auto), most posts, the market's wage
		f.ov_jobs.append(-1)
		f.ov_pay.append(0)
		f.jmax.append(wk + int(DE.SECTORS[si].jobs) * DE.level_mult_bp(si, lvl) / DE.BP)
		f.wage_mkt.append(int(f.wage[f.wage.size() - 1]))
	return f

static func _ind(c: Dictionary, firms: Dictionary) -> Dictionary:
	var gdp := int(c.gdp) * M
	return {"gdp_y": gdp, "gdp_growth_bp": int(c.growth), "cpi": 10000 + int(c.day) * int(c.infl) / 120, "infl_bp": int(c.infl),
		"u_bp": int(c.u), "rate_bp": int(c.rate), "treasury": int(c.treasury) * M, "gov_debt": int(c.debt) * M,
		"money": gdp * 6 / 10, "firms": (firms.fid as Array).size(), "bankrupt_y": int(c.bankrupt),
		"debt_gdp_bp": int(c.debt) * 10000 / maxi(1, int(c.gdp)), "stock_index": int(c.idx_to) if bool(c.exch) else DE.INDEX_BASE,
		"wage_index": 10000 + int(c.day) * 8, "pop": int(c.pop),
		# DE.IND_IDS extras (main 12-05): vacancies, velocity, confidence, rent, housing vacancy, credit, output gap
		"vac_bp": maxi(100, 900 - int(c.u) / 2), "velocity_x100": 180 + int(c.growth) / 20,
		"confidence": clampi(55 + int(c.growth) / 40 - int(c.u) / 200, 5, 95), "rent": 40 + int(c.day) / 8,
		"housing_vac_bp": clampi(int(c.u) / 2, 150, 1500), "credit_growth_bp": int(c.growth) / 2,
		"output_gap_bp": int(c.growth) / 3 - int(c.u) / 10}

static func _stats(c: Dictionary, s: Dictionary) -> Dictionary:
	var ind: Dictionary = s.ind
	var sd := int(c.seed)
	var sh := String(c.shape)
	var g_from: int = int(ind.gdp_y) * (100 - int(c.growth) / 100) / 100
	var hist := {
		"gdp_y": _series(sd, 1, g_from, int(ind.gdp_y), sh, int(ind.gdp_y) / 80),
		"u_bp": _series(sd, 2, int(c.u) - int(c.trend) * 500 if sh != "flat" else int(c.u), int(c.u), "down" if sh == "crash" else sh, 40),
		"infl_bp": _series(sd, 3, int(c.infl) - int(c.trend) * 250, int(c.infl), sh, 30),
		"rate_bp": _series(sd, 4, int(c.rate) - 150 * int(c.trend) if sh != "crash" else 450, int(c.rate), "up", 0),
		"treasury": _series(sd, 5, int(ind.treasury) * 7 / 10 if int(c.trend) >= 0 else int(ind.treasury) * 3, int(ind.treasury), sh, int(ind.treasury) / 40),
		"wage_index": _series(sd, 6, 10000, int(ind.wage_index), "up", 10),
		"pop": _series(sd, 7, int(c.pop) * 85 / 100, int(c.pop), "up" if int(c.trend) >= 0 else "flat", 3),
		"stock_index": _series(sd, 8, int(c.idx_from), int(c.idx_to), sh, 120) if bool(c.exch) else [],
	}
	if sh == "flat":
		for k in hist:
			var a: Array = hist[k]
			hist[k] = a.slice(DAYS - 3)
	var why := {}
	var sawmill := 1   # fid of firm row 0 (sawmill)
	match String(c.shape):
		"crash":
			why["u_bp"] = [
				{"cause": DE.Cause.BANKRUPTCY, "pct_bp": 4600, "evidence": {"text": "7 companies went bankrupt this year, 310 jobs lost"}},
				{"cause": DE.Cause.RATE, "pct_bp": 3100, "evidence": {"text": "the rate rose to 9%: builders and workshops laid off 180"}},
				{"cause": DE.Cause.DEMAND_DOWN, "pct_bp": 2300, "evidence": {"text": "households cut spending 14% after the share crash"}}]
			why["gdp_growth_bp"] = [
				{"cause": DE.Cause.CREDIT_TIGHT, "pct_bp": 5200, "evidence": {"text": "new loans down 61%: the bank wrote off 38,000 VEL"}},
				{"cause": DE.Cause.DEMAND_DOWN, "pct_bp": 4800, "evidence": {"text": "construction orders fell 45%"}}]
			why["stock_index"] = [
				{"cause": DE.Cause.RATE, "pct_bp": 5500, "evidence": {"text": "rate hikes cut fair values about 22%"}},
				{"cause": DE.Cause.EARNINGS, "pct_bp": 4500, "evidence": {"text": "listed earnings fell 31% this quarter"}}]
			why["infl_bp"] = [{"cause": DE.Cause.SHORTAGE, "pct_bp": 6000, "evidence": {"good": "planks", "text": "planks up 40%: two sawmills closed"}}]
		"down":
			why["u_bp"] = [
				{"cause": DE.Cause.DEMAND_DOWN, "pct_bp": 5800, "evidence": {"fid": sawmill, "jobs": 40, "text": "the sawmill closed: 40 jobs lost"}},
				{"cause": DE.Cause.BANKRUPTCY, "pct_bp": 2700, "evidence": {"text": "4 bankruptcies this year"}},
				{"cause": DE.Cause.GOV_CUT, "pct_bp": 1500, "evidence": {"text": "public jobs cut by 24"}}]
			why["gdp_growth_bp"] = [{"cause": DE.Cause.DEMAND_DOWN, "pct_bp": 7000, "evidence": {"text": "household spending down 9%"}}]
			why["infl_bp"] = [{"cause": DE.Cause.GLUT, "pct_bp": 6400, "evidence": {"good": "wheat", "text": "wheat down 18%: unsold harvest"}}]
		"up":
			why["u_bp"] = [{"cause": DE.Cause.DEMAND_UP, "pct_bp": 6200, "evidence": {"text": "12 new businesses hired 230 people"}},
				{"cause": DE.Cause.GOV_SPEND, "pct_bp": 3800, "evidence": {"text": "3 public contracts are hiring builders"}}]
			why["infl_bp"] = [{"cause": DE.Cause.DEMAND_UP, "pct_bp": 5100, "evidence": {"good": "planks", "text": "planks up 30%: construction boom"}},
				{"cause": DE.Cause.WAGE_COST, "pct_bp": 4900, "evidence": {"text": "wages up 8% with few people looking for work"}}]
			why["gdp_growth_bp"] = [{"cause": DE.Cause.CREDIT_EASY, "pct_bp": 5500, "evidence": {"text": "loans up 40% at a 6.5% rate"}}]
			why["stock_index"] = [{"cause": DE.Cause.EARNINGS, "pct_bp": 7000, "evidence": {"text": "listed earnings up 26%"}}]
		_:
			why["u_bp"] = [{"cause": DE.Cause.CHARTER, "pct_bp": 10000, "evidence": {"text": "the charter turned camp work into public jobs; 11 people still looking"}}]
	why["treasury"] = [{"cause": DE.Cause.TAX, "pct_bp": 6000, "evidence": {"text": "income tax brought in the most"}},
		{"cause": DE.Cause.GOV_SPEND, "pct_bp": 4000, "evidence": {"text": "public wages are the biggest cost"}}]
	why["rate_bp"] = [{"cause": DE.Cause.POLICY if not bool(c.rate_auto) else DE.Cause.RATE, "pct_bp": 10000,
		"evidence": {"text": ("set by the central bank governor" if "governor" in c.officials else ("set by you" if not bool(c.rate_auto) else "auto: the Taylor rule follows inflation"))}}]
	return {"years": int(c.day) / DE.YEAR_DAYS, "days": int(c.day), "ext": {"vac_bp": maxi(80, 600 - int(c.u) / 3),
		"confidence": clampi(55 + int(c.growth) / 30, 5, 95)}, "hist": hist, "why": why}

static func _ledger(c: Dictionary) -> Dictionary:
	var pop := int(c.pop)
	var w := int(c.wage)
	var flows := {"tax_income": pop * w * 55 / 100 * 15 / 100, "tax_profit": pop * 900, "tax_sales": pop * w / 20,
		"tax_land": pop * 120, "wage_public": pop * w * 22 / 100, "benefit": pop * int(c.u) * w * 4 / 10 / 10000,
		"contract_pay": int(c.ncontracts) * 900 * M, "subsidy": 0, "official_salary": (c.officials as Array).size() * 60 * M,
		"interest_loan": int(c.debt) * int(c.rate) / 10000 * M / DE.YEAR_DAYS}
	return {"gov": int(c.treasury) * M, "bank": int(c.gdp) * M / 9, "hh_dep": [pop * w * 2, pop * w, pop * w / 2, pop * w * 6],
		"loans_firm": int(c.gdp) * M / 7, "loans_gov": int(c.debt) * M, "flows_prev_day": flows}

static func _market(c: Dictionary) -> Dictionary:
	var price: Array = []
	var short: Array = []
	var move: Array = []
	var cause: Array = []
	var cover: Array = []
	var supply: Array = []
	for g in DE.G:
		var mv := (_r(int(c.seed), g, 11, 1200) - 600) + int(c.infl) / 2
		if g == 3 and String(c.shape) in ["up", "crash"]:
			mv = 3000 if String(c.shape) == "up" else 4000
		price.append(int(DE.GOOD_BASE[g]) * (10000 + mv) / 10000)
		move.append(mv)
		short.append(maxi(0, mv / 3))
		cause.append(DE.Cause.DEMAND_UP if mv > 0 else DE.Cause.GLUT)
		cover.append(300 + _r(int(c.seed), g, 12, 900))
		supply.append(int(c.pop) * (1 + _r(int(c.seed), g, 13, 5)))
	return {"ids": DE.GOOD_IDS, "names": DE.GOOD_NAMES, "price": price, "short_bp": short, "supply": supply,
		"sales_ema": supply.duplicate(), "cover_x100": cover, "cause": cause, "move_bp": move, "retail_bp": 1800,
		"sales_tax_bp": 500}

static func _hh(c: Dictionary) -> Dictionary:
	var pop := int(c.pop)
	var own := pop * 2 / 100
	var rest := pop - own
	var p := [rest * 60 / 100, rest * 28 / 100, rest - rest * 60 / 100 - rest * 28 / 100, own]
	var lf: Array = []
	var emp: Array = []
	for i in 3:
		var l: int = p[i] * 55 / 100
		lf.append(l)
		emp.append(l - l * int(c.u) / 10000)
	lf.append(0)
	emp.append(0)
	var w := int(c.wage)
	return {"pop": p, "lf": lf, "emp": emp, "dep": [p[0] * w * 2, p[1] * w * 3, p[2] * w * 5, own * w * 80],
		"sat": [clampi(6500 - int(c.u), 1000, 9500), 7000, 7600, 9000], "part_bp": [5500, 5600, 5800, 0],
		"income": [w, w * 18 / 10, w * 3, w * 9], "budget": [w * 8 / 10, w * 15 / 10, w * 24 / 10, w * 5], "beds": pop + 40}

static func _labor(c: Dictionary) -> Dictionary:
	var w := int(c.wage)
	var v := maxi(2, int(c.pop) * maxi(50, 700 - int(c.u) / 2) / 100000)
	return {"wage": [w, w * 18 / 10, w * 3, 0], "vac": [v, v / 2, v / 4], "public": [int(c.pop) * 12 / 100, int(c.pop) * 4 / 100, int(c.pop) / 100],
		"hire_w": [v * 3, v, v / 2], "quit_w": [v, v / 3, 1]}

static func _gov(c: Dictionary) -> Dictionary:
	var w := int(c.wage)
	var led := _ledger(c)
	var fl: Dictionary = led.flows_prev_day
	var rev := {}
	var spend := {}
	for k in ["tax_income", "tax_profit", "tax_sales", "tax_land"]:
		rev[k] = int(fl[k]) * DE.YEAR_DAYS
	rev["state_sale"] = int(c.pop) * 200 * DE.YEAR_DAYS
	for k in ["wage_public", "benefit", "contract_pay", "subsidy", "official_salary"]:
		spend[k] = int(fl[k]) * DE.YEAR_DAYS
	spend["sale_gov"] = int(c.pop) * 150 * DE.YEAR_DAYS
	var rp := {}
	var sp := {}
	for k in rev:
		rp[k] = int(rev[k]) * (100 - int(c.growth) / 100) / 100
	for k in spend:
		sp[k] = int(spend[k]) * 95 / 100
	var pub_jobs: Array = [[101, 18, 6, 2, 0], [102, 2, 4, 0, 0], [103, 0, 3, 0, 0]]
	if int(c.nfirms) > 20:
		pub_jobs.append([104, 6, 3, 3, 0])
		pub_jobs.append([105, 19, 4, 2, 0])
	var reserve: Array = []
	reserve.resize(20)
	reserve.fill(0)
	reserve[2] = 40
	reserve[3] = 20
	var subsidy: Array = []
	subsidy.resize(DE.G)
	subsidy.fill(0)
	if int(c.trend) < 0:
		subsidy[6] = 1000
	var debt := int(c.debt) * M
	return {"tax": {"income": 1500, "profit": 2000 if int(c.trend) >= 0 else 1800, "sales": 500, "land": 50,
			"income_cls": [1000, 1500, 2500, 3000] if String(c.shape) != "crash" else [1200, 1800, 2800, 3500]},
		"benefit": w * 4 / 10, "min_wage": 0 if int(c.trend) >= 0 else w * 7 / 10, "pub_wage": [w, w * 18 / 10, w * 3, 0],
		"cash": int(c.treasury) * M, "debt": debt, "payroll_day": int(fl.wage_public),
		"budget": {"rev": rev, "spend": spend, "rev_prev": rp, "spend_prev": sp, "balance": int(c.treasury) * M, "debt": debt,
			"interest": debt * int(c.rate) / 10000, "borrowed": debt / 3, "repaid": 0, "other": 0, "arrears": 0,
			"in_arrears": String(c.shape) == "crash"},
		"why": [], "reserve": reserve, "reserve_own": [3], "subsidy": subsidy, "pub_jobs": pub_jobs}

static func _contracts(c: Dictionary, firms: Dictionary) -> Dictionary:
	var items: Array = []
	var specs := [
		{"kind": "build", "budget": 18000 * M, "bkind": "housing", "cell": -1, "days": 6},
		{"kind": "supply", "budget": 6400 * M, "good": "planks", "qty": 40, "days": 4},
		{"kind": "build", "budget": 42000 * M, "bkind": "smelter", "cell": -1, "days": 10},
		{"kind": "supply", "budget": 3000 * M, "good": "bread", "qty": 60, "days": 3},
		{"kind": "build", "budget": 9000 * M, "bkind": "shop", "cell": -1, "days": 5},
		{"kind": "supply", "budget": 12000 * M, "good": "cut_stone", "qty": 80, "days": 6},
		{"kind": "build", "budget": 25000 * M, "bkind": "mill", "cell": -1, "days": 8},
		{"kind": "supply", "budget": 2500 * M, "good": "food", "qty": 100, "days": 2},
		{"kind": "build", "budget": 60000 * M, "bkind": "builder", "cell": -1, "days": 12},
	]
	var states := ["open", "awarded", "done", "awarded", "open", "failed", "no_bids", "done", "cancelled"]
	var fids: Array = firms.fid
	var day := int(c.day)
	var total := 0
	var committed := 0
	for i in int(c.ncontracts):
		var sp: Dictionary = specs[i % specs.size()]
		var st: String = states[i] if i > 0 else "open"
		var bids: Array = []
		var nb := 0 if st == "no_bids" else 2 + _r(int(c.seed), i, 20, 3)
		for b in mini(nb, fids.size()):
			var fid: int = fids[(_r(int(c.seed), i, 21 + b, fids.size()) + b) % fids.size()]
			bids.append({"fid": fid, "price": int(sp.budget) * (70 + _r(int(c.seed), i, 30 + b, 35)) / 100,
				"days": maxi(1, int(sp.days) - 1 + _r(int(c.seed), i, 40 + b, 4)), "rep": 4000 + _r(int(c.seed), i, 50 + b, 6000)})
		var it := {"cid": 10 + i, "kind": 0 if sp.kind == "supply" else 1, "spec": sp, "state": st, "bids": bids, "fid": -1,
			"serial": -1, "price": 0, "posted_d": day - 3 - i, "due_d": -1, "end_d": -1, "delivered": 0, "paid": 0, "penalty": 0,
			"pid": -1, "by_state": false, "excl": -1, "late": false, "nb": st == "no_bids"}
		if st in ["awarded", "done", "failed"] and not bids.is_empty():
			var win: Dictionary = bids[0]
			it.fid = win.fid
			it.price = win.price
			it.due_d = day + (2 if st == "awarded" else -2) + i % 3
			var q := int(sp.get("qty", 10))
			if String(sp.kind) == "build":
				it["work_h"] = q      # build progress = delivered / work_h (builder hours), as contracts.gd sets it
			it.delivered = q if st == "done" else (q * (30 + 15 * i) / 100 if st == "awarded" else q / 4)
			it.paid = int(win.price) if st == "done" else int(win.price) * it.delivered / maxi(1, q)
			it.late = st == "failed" or (st == "awarded" and i == 3 and int(c.trend) < 0)
			it.penalty = int(win.price) / 10 if st == "failed" else 0
			if st != "awarded":
				it.end_d = day - 1
		items.append(it)
		if st == "open":
			committed += int(sp.budget)
		elif st == "awarded":
			committed += int(it.price) - int(it.paid)
		total += 1
	return {"items": items, "auto_on": String(c.shape) == "flat", "auto_mode": "cheapest", "committed": committed, "owed": 0}

static func _person(seed: int, r: int, k: int) -> String:
	return "%s %s" % [FIRST[_r(seed, r * 7 + k, 60, FIRST.size())], LAST[_r(seed, r * 11 + k, 61, LAST.size())]]

static func _style(r: int, i: int) -> String:
	var lst: Array = STYLES.get(DE.ROLE_IDS[r], ["Careful", "Balanced", "Bold"])
	return String(lst[i % 3])

static func _officials(c: Dictionary) -> Dictionary:
	var roles: Array = []
	var cands: Array = []
	var seed := int(c.seed)
	var day := int(c.day)
	var hon := ["clean", "clean", "rumours", "clean", "doubts"]
	for r in DE.ROLE_COUNT:
		var rid: String = DE.ROLE_IDS[r]
		var filled: bool = rid in c.officials
		var off := {}
		if filled:
			var sk := 35 + _r(seed, r, 62, 60)
			var rec: Array = []
			var why: Array = []
			match rid:
				"governor":
					why = ["Day %d: raised the rate to %s (+50 bp): inflation %s, unemployment %s" % [day - 2, _p(int(c.rate)), _p(int(c.infl)), _p(int(c.u))],
						"Day %d: raised the rate to %s (+100 bp): inflation above target" % [day - 9, _p(int(c.rate) - 50)],
						"Day %d: held the rate: waiting for the quarter's numbers" % [day - 15]]
				"finance":
					why = ["Day %d: income tax for Skilled to 18%%: deficit %s a day" % [day - 4, "1,200 VEL"],
						"Day %d: sales tax to 5%%: revenue short of spending" % [day - 20]]
				"works":
					why = ["Day %d: posted a housing contract (18,000 VEL): 40 families without beds" % [day - 3],
						"Day %d: awarded the plank supply to the cheapest bid" % [day - 6]]
				"labour":
					why = ["Day %d: minimum wage to 9.80 VEL/day: real wages fell 6%%" % [day - 5]]
				_:
					why = ["Day %d: took office" % [day - 20 - r]]
			off = {"name": _person(seed, r, 0), "skill": sk, "style": _style(r, r + seed), "salary": (60 + sk) * M,
				"hired_day": maxi(0, day - 20 - r), "record": rec, "why": why, "unpaid_days": 0,
				"investigated_day": -1, "honesty": hon[(r + seed) % hon.size()], "portrait": seed * 100 + r}
		roles.append({"role": r, "id": rid, "name": DE.ROLES[r].name, "filled": filled, "official": off})
		if int(DE.ROLES[r].get("stage", 4)) <= 4:
			for k in DE.CANDIDATES_PER_ROLE:
				var cand := 3 + k
				var sk2 := 25 + _r(seed, r * 10 + k, 63, 70)
				cands.append({"role": r, "cand": cand, "name": _person(seed, r, cand), "skill": sk2, "style": _style(r, k),
					"salary": (40 + sk2 * 2) * M, "honesty": hon[(r * 3 + k + seed) % hon.size()], "portrait": seed * 1000 + r * 10 + cand})
	return {"roles": roles, "candidates": cands}

static func _p(bp: int) -> String:
	return "%d.%d%%" % [bp / 100, (absi(bp) % 100) / 10]

static func _sym(name: String) -> String:
	var parts := name.split(" ")
	var s := String(parts[0]).substr(0, 3).to_upper()
	if parts.size() > 1:
		s = String(parts[0]).substr(0, 2).to_upper() + String(parts[1]).substr(0, 1).to_upper()
	return s

static func _exch(c: Dictionary, firms: Dictionary) -> Dictionary:
	if not bool(c.exch):
		return {"open": false, "stocks": [], "index_hist": [],
			"ready": {"firms": int(c.nfirms), "firms_need": 15, "pop": int(c.pop), "pop_need": 2000,
				"years": int(c.day) / DE.YEAR_DAYS, "years_need": 2}}
	var stocks: Array = []
	var fids: Array = firms.fid
	var used := {}
	for i in fids.size():
		if not bool(firms.listed[i]):
			continue
		var nm: String = firms.name[i]
		var sy := _sym(nm)
		var tries := 0
		while used.has(sy):
			tries += 1
			sy = sy.substr(0, 2) + char(65 + (_r(int(c.seed), i, 70 + tries, 26) + tries) % 26)
		used[sy] = true
		var p_to := (800 + _r(int(c.seed), i, 71, 9000)) * 10
		var drift := int(c.idx_to) * 10000 / maxi(1, int(c.idx_from))
		var p_from := p_to * 10000 / maxi(1, drift + (_r(int(c.seed), i, 72, 3000) - 1500))
		var hist := _series(int(c.seed), 100 + i, p_from, p_to, String(c.shape), p_to / 40)
		var prev: int = hist[DAYS - 2]
		var shares := 10000
		var gov := int(firms.gov_bp[i]) * shares / 10000
		stocks.append({"fid": int(fids[i]), "sym": sy, "name": nm, "price": p_to, "prev": prev,
			"chg_bp": (p_to - prev) * 10000 / maxi(1, prev), "shares": shares, "gov_shares": gov, "cap": p_to * shares,
			"eps": int(firms.profit_q[i]) * 4 / shares, "div_bp": 300 + _r(int(c.seed), i, 73, 400), "hist": hist})
		if stocks.size() >= int(c.nlisted):
			break
	return {"open": true, "stocks": stocks, "index_hist": _series(int(c.seed), 9, int(c.idx_from), int(c.idx_to), String(c.shape), 150)}

## v023-freightui: snap.freight as sim/econ/freight.gd snapshot_part gives it. early = pristine (no carriers, no lines:
## the honest empty page). boom: cap 2.00 not binding, carrier 0 active, carrier 1 closed (its barge is a town line
## now), town lines 2 and 3 (the plane costs more than the price: paused). crash: cap 1.00 binding, no cover.
## big: no cap, cover on, four carriers (the Transport minister runs the cap). Quotes follow freight.quote().
static func _freight(name: String, nat: int) -> Dictionary:
	# per scenario: cap, cover, fleet cost, fuel, open bookings, companies [name, family, gen, active, cash, pl_day],
	# lines [co, kind, on, unit, sold, slots]
	var cfg := {}
	match name:
		"early":
			return {"shown": DE.FREIGHT_SHOWN}
		"boom":
			cfg = {"cap": 2000, "cover": false, "fleet": 1180, "fuel": 640, "open": 7,
				"co": [["Hale Shipping", "The Hale family", 0, true, 61 * M, 2150], ["Farrow Barges", "The Farrow family", 1, false, 0, 0]],
				"ln": [[0, "ship", true, 880, 14, 20], [0, "barge", true, 1160, 6, 6], [-1, "barge", true, 1240, 3, 6], [-1, "plane", true, 2600, 0, 2]]}
		"recession":
			cfg = {"cap": 0, "cover": false, "fleet": 1320, "fuel": 700, "open": 2,
				"co": [["Ingram Barges", "The Ingram family", 0, true, 9 * M, -340]],
				"ln": [[0, "barge", true, 1380, 2, 6], [-1, "barge", true, 1290, 1, 6]]}
		"crash":
			cfg = {"cap": 1000, "cover": false, "fleet": 1450, "fuel": 1050, "open": 4,
				"co": [["Carver Shipping", "The Carver family", 2, true, 22 * M, -910], ["Jory Barges", "The Jory family", 0, true, 4 * M, 120]],
				"ln": [[0, "ship", true, 1210, 0, 20], [1, "barge", true, 760, 6, 6], [-1, "barge", true, 1340, 0, 6], [-1, "ship", false, 1100, 0, 20]]}
		_:
			cfg = {"cap": 0, "cover": true, "fleet": 990, "fuel": 600, "open": 31,
				"co": [["Brandt Shipping", "The Brandt family", 1, true, 340 * M, 8800], ["Dunmore Air", "The Dunmore family", 0, true, 120 * M, 2100],
					["Ellery Barges", "The Ellery family", 3, true, 48 * M, 640], ["Abbot Shipping", "The Abbot family", 0, false, 0, 0]],
				"ln": [[0, "ship", true, 760, 20, 20], [0, "ship", true, 790, 18, 20], [0, "barge", true, 1010, 6, 6], [1, "plane", true, 1420, 2, 2],
					[2, "barge", true, 980, 5, 6], [2, "barge", true, 1020, 6, 6], [-1, "ship", true, 840, 11, 20], [-1, "barge", true, 1100, 4, 6]]}
	var cap: int = cfg.cap
	var ceil_: int = mini(nat, cap) if cap > 0 else nat
	var comps: Array = []
	for i in cfg.co.size():
		var r: Array = cfg.co[i]
		comps.append({"id": i, "name": r[0], "family": r[1], "gen": r[2], "active": r[3], "cash": r[4],
			"rev": 400 * M * (i + 1), "cost": 260 * M * (i + 1), "wear": 40 * M * (i + 1), "tax": 18 * M * (i + 1),
			"div": 30 * M * (i + 1), "pl_day": r[5],
			"buyout": (r[4] + 900 * M * (i + 1)) * 12 / 10 if r[3] else 0})
	var lines: Array = []
	var binding := false
	for i in cfg.ln.size():
		var r: Array = cfg.ln[i]
		var co: int = r[0]
		var unit: int = r[3]
		var own := maxi(DE.PRICE_MIN, unit * (DE.BP + (DE.FREIGHT_MARGIN_BP if co >= 0 else 0)) / DE.BP)
		var why := 0
		if not bool(r[2]):
			why = 4
		elif ceil_ < unit:
			var capped := cap > 0 and cap < unit and nat >= cap
			if co < 0:
				why = 0 if bool(cfg.cover) else (3 if capped else 2)
			else:
				why = 1 if capped else 2
		binding = binding or why == 1 or why == 3
		lines.append({"id": i, "co": co, "kind": r[1], "on": r[2], "unit": unit, "quote": mini(ceil_, own), "why": why,
			"sold": r[4], "slots": r[5]})
	return {"shown": DE.FREIGHT_SHOWN, "cap": cap, "cover": cfg.cover, "binding": binding, "fleet_cost": cfg.fleet,
		"fuel_price": cfg.fuel, "companies": comps, "lines": lines, "open_bookings": cfg.open}

static func _news(c: Dictionary, s: Dictionary) -> Array:
	var h := int(s.h)
	var out: Array = []
	var lines: Array = []
	var K: Dictionary = DE.NewsKind
	var C: Dictionary = DE.Cause
	# [kind, cause, mag_bp, text, (subject), (a)]; empty text = the UI's fallback words (EUI.news_text)
	match String(c.shape):
		"crash":
			lines = [[K.FIN_CRISIS, C.CREDIT_TIGHT, -3500, "Market crash: the index fell 35% in 20 days after the rate hit 9%"],
				[K.FIRM_BANKRUPT, C.RATE, 0, "Kestrel Builders went bankrupt: loan costs doubled, 64 jobs lost"],
				[K.RECESSION, C.DEMAND_DOWN, -910, "Recession: output down 9.1% this year as spending dries up"],
				[K.LAYOFF, C.DEMAND_DOWN, 0, "Ironside Ironworks lays off 48: construction orders down 45%", 0, 48],
				[K.RATE_CHANGE, C.RATE, 50, "Governor raises the rate to 9%: inflation 3.1%"],
				[K.PRICE_MOVE, C.SHORTAGE, 4000, "Planks up 40%: two sawmills closed (-35% capacity)"],
				[K.STOCK_MOVE, C.EARNINGS, -900, "Harrow Mill shares -9%: earnings -22%, discount rate up after the hike"],
				[K.TAX_CHANGE, C.OFFICIAL, 0, "Finance minister raises Skilled income tax to 18%: deficit 1,200 VEL a day"],
				[K.FIRM_DISTRESS, C.CREDIT_TIGHT, 0, "Fenwick Workshop in distress: the bank called in its loan"],
				[K.WAGE_MOVE, C.DEMAND_DOWN, -600, "Labour wages down 6%: 214 people chasing 30 jobs", 0],
				[K.CONTRACT_FAILED, C.BANKRUPTCY, 0, "Road contract failed: Kestrel Builders went under mid-job"],
				[K.MIGRATION, C.POP_DECLINE, -160, "42 people left for other towns: no work here"],
				[K.PRICE_MOVE, C.SHORTAGE, 1200, "", 6]]
		"down":
			lines = [[K.RECESSION, C.DEMAND_DOWN, -450, "Recession: output down 4.5%, the third quarter in a row"],
				[K.FIRM_MOTHBALL, C.DEMAND_DOWN, 0, "Cedar Mill closed: 40 jobs lost as orders dried up"],
				[K.LAYOFF, C.GOV_CUT, 0, "24 public jobs cut to save 1,100 VEL a day", 0, 24],
				[K.PRICE_MOVE, C.GLUT, -1800, "Wheat down 18%: unsold harvest piles up"],
				[K.OFFICIAL_DECISION, C.OFFICIAL, 0, "Labour minister raises the minimum wage to 9.80 VEL"],
				[K.LAYOFF, C.DEMAND_DOWN, 0, "Harrow Mill lays off 31: orders down 22%", 0, 31],
				[K.RATE_CHANGE, C.RATE, -50, "The bank cuts the rate to 3%: unemployment 12.2%"],
				[K.DEFLATION, C.GLUT, -80, "Prices falling 0.8% a year: shops cut prices to sell"],
				[K.CONTRACT_POSTED, C.CONTRACT, 0, "Housing contract posted: 12,000 VEL for 20 homes"],
				[K.PRICE_MOVE, C.GLUT, -900, "", 3]]
		"up":
			lines = [[K.PRICE_MOVE, C.DEMAND_UP, 3000, "Planks up 30%: construction boom (+40% orders)"],
				[K.FIRM_OPEN, C.DEMAND_UP, 0, "Larkspur Bakeries opens: bread short for 6 days"],
				[K.LISTING, C.EARNINGS, 0, "Orchard Farms lists on the exchange at 41.20 VEL"],
				[K.WAGE_MOVE, C.SHORTAGE, 800, "Skilled wages up 8%: workshops can't fill 14 jobs", 1],
				[K.RATE_CHANGE, C.POLICY, 50, "Governor raises the rate to 6.5%: inflation 6.4%"],
				[K.CONTRACT_AWARDED, C.CONTRACT, 0, "Housing contract to Stonegate Builders for 15,300 VEL"],
				[K.HIRE, C.DEMAND_UP, 0, "Cedar Mill hires 40: plank orders up 40%", 0, 40],
				[K.FIRM_EXPAND, C.DEMAND_UP, 0, "Harrow Mill expands to level 3"],
				[K.INFLATION, C.DEMAND_UP, 640, "Inflation 6.4%: the fastest rise since the charter"],
				[K.TAX_CHANGE, C.OFFICIAL, -50, "Finance minister trims sales tax to 5%"],
				[K.OFFICIAL_HIRED, C.PLAYER, 0, "A new central bank governor takes office"],
				[K.PRICE_MOVE, C.DEMAND_UP, 1100, "", 9]]
		_:
			lines = [[K.CHARTER, C.CHARTER, 0, "Town charter signed: the Veloran (VEL) is born"],
				[K.FIRM_OPEN, C.CHARTER, 0, "Cedar Mill opens with the town's first loan"],
				[K.HIRE, C.CHARTER, 0, "The Town Hall hires 12 clerks", 0, 12],
				[K.PRICE_MOVE, C.SHORTAGE, 800, "", 6]]
	for i in lines.size():
		var l: Array = lines[i]
		var a := int(l[5]) if l.size() > 5 else (64 if int(l[0]) == K.LAYOFF else 0)
		out.append({"seq": 500 - i, "h": h - i * 5, "kind": int(l[0]), "subject": int(l[4]) if l.size() > 4 else 0,
			"cause": int(l[1]), "mag_bp": int(l[2]), "a": a, "b": 0, "text": String(l[3])})
	return out
