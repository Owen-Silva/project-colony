extends "res://sim/econ/econ_module.gd"
## L2 (markets and people). Indicators (model 6.1) and why(): every indicator returns its top 3 causes with numbers,
## [{cause, pct_bp, evidence}], built from data recorded at the moment things happened (price terms, layoffs by
## cause, hires by employer, wage terms, ledger flows by tag, migration, firm events in the news log).
## GDP (expenditure, from ledger flows): C = consumer sales + rent, G = public wages + government purchases +
## contracts + officials, I = capex + construction, X = exports - imports. CPI: Laspeyres on the households'
## basket at consumer prices (retail margin and sales tax included), chain-linked and reweighted every year.
## The facade answers U, rate, treasury, gov debt, money, firms and pop itself; this file explains them too.

const HIST_YEARS := 128              # yearly ring of every indicator (charts)
const R := 25                        # daily ring: two years + 1
const INFL_ON_BP := 800              # INFLATION news above 8 %/yr, cleared under 5 %
const INFL_OFF_BP := 500
const DEFL_ON_BP := -200             # DEFLATION news under -2 %/yr, cleared above 0
const MIN_DAYS_NEWS := 6
## Indicators kept day by day (last R days) for the Overview charts, change arrows and trend advice (lane
## late-clarity). Recorded at each day close from `ind`; view data only: nothing in the sim reads it back.
const DAY_KEYS := [DE.Ind.TREASURY, DE.Ind.GDP_Y, DE.Ind.U_BP, DE.Ind.INFL_BP, DE.Ind.RATE_BP, DE.Ind.WAGE_INDEX,
	DE.Ind.POP, DE.Ind.GOV_DEBT]
const CONF_EMA_BP := 2500

## Model 6.1 extras: now DE.Ind entries (values live in `ind`); these aliases keep the old stats names readable.
const X_VAC_BP := DE.Ind.VAC_BP
const X_VELOCITY := DE.Ind.VELOCITY
const X_CONF := DE.Ind.CONFIDENCE
const X_RENT := DE.Ind.RENT
const X_HOUSING_VAC_BP := DE.Ind.HOUSING_VAC_BP
const X_CREDIT_BP := DE.Ind.CREDIT_GROWTH_BP
const X_GAP_BP := DE.Ind.OUTPUT_GAP_BP
const X_FIRST := DE.Ind.VAC_BP              # extras are DE.Ind ids X_FIRST .. IND_COUNT - 1

const _REV_TAGS := [DE.Tag.TAX_INCOME, DE.Tag.TAX_PROFIT, DE.Tag.TAX_SALES, DE.Tag.TAX_LAND, DE.Tag.STATE_SALE, DE.Tag.SEIZURE]
const _SPEND_TAGS := [DE.Tag.WAGE_PUBLIC, DE.Tag.BENEFIT, DE.Tag.SALE_GOV, DE.Tag.CONTRACT_PAY, DE.Tag.SUBSIDY,
	DE.Tag.OFFICIAL_SALARY, DE.Tag.STATE_BUY]
const _COMP_N := 4                   # C, G, I, X

# --- Saved state -----------------------------------------------------------------------------------------------
var ind := PackedInt64Array()        # current values by DE.Ind (extras included)
var hist := PackedInt64Array()       # HIST_YEARS * IND_COUNT ring, row = closed year
var hist_head := 0
var hist_n := 0
var dn := 0                          # days recorded since the charter
var gdp_r := PackedInt64Array()      # daily nominal GDP ring
var real_r := PackedInt64Array()     # daily real GDP ring (base-year prices)
var cpi_r := PackedInt64Array()      # CPI at each day close
var comp_r := PackedInt64Array()     # daily GDP components, flat slot * 4
var bk_r := PackedInt64Array()       # bankruptcies per day
var loans_r := PackedInt64Array()    # loans outstanding at each day close
var basket := PackedInt64Array()     # CPI basket: household units per day by good
var bp0 := PackedInt64Array()        # consumer prices when the basket was set
var cpx := PackedInt64Array()        # lane fs-econ-3: each basket good's last price seen in a household sale (_cpi)
var cpx_r := PackedInt64Array()      # R x G daily ring of cpx at each day close (_why_prices explains the CPI with it)
const CPI_PROD_MAX := 1 << 62           # _cpi keeps cpi_base x now under this
const CPI_MIN_THEN := 1 << 20           # _cpi scales its sums down no further than this
var cpi_base := DE.INDEX_BASE        # CPI when the basket was set (chain link)
var basket_acc := PackedInt64Array() # household units bought this year (next year's basket)
var wage0 := PackedInt64Array()      # charter wages and class weights for the wage index
var wgt0 := PackedInt64Array()
var news_seq := 0                    # news already scanned for firm events
var fev_w := PackedInt64Array()      # decaying weekly firm events: flat (0 open, 1 bankrupt, 2 mothball) * CAUSE_COUNT
var flags := 0                       # 1 recession, 2 inflation, 4 deflation
var u_prev := 0
var day_r := PackedInt64Array()      # DAY_KEYS values at each day close, flat slot * DAY_KEYS.size() (slot = _slot)
var day_n := 0                       # days in day_r (0 after loading a save made before it existed)

func reset() -> void:
	ind = F.zeros(DE.IND_COUNT)
	ind[DE.Ind.CPI] = DE.INDEX_BASE
	ind[DE.Ind.WAGE_INDEX] = DE.INDEX_BASE
	ind[DE.Ind.STOCK_INDEX] = DE.INDEX_BASE
	ind[DE.Ind.CONFIDENCE] = 50
	hist = F.zeros(HIST_YEARS * DE.IND_COUNT)
	hist_head = 0
	hist_n = 0
	dn = 0
	gdp_r = F.zeros(R)
	real_r = F.zeros(R)
	cpi_r = F.filled(R, DE.INDEX_BASE)
	comp_r = F.zeros(R * _COMP_N)
	bk_r = F.zeros(R)
	loans_r = F.zeros(R)
	basket = F.zeros(DE.G)
	bp0 = F.zeros(DE.G)
	cpx = F.zeros(DE.G)
	cpx_r = F.zeros(R * DE.G)
	cpi_base = DE.INDEX_BASE
	basket_acc = F.zeros(DE.G)
	wage0 = F.zeros(DE.WORK_CLS)
	wgt0 = F.zeros(DE.WORK_CLS)
	news_seq = 0
	fev_w = F.zeros(3 * DE.CAUSE_COUNT)
	flags = 0
	u_prev = 0
	day_r = F.zeros(R * DAY_KEYS.size())
	day_n = 0

## Charter: the starting basket is the needs table (cheapest meal good for meals), the wage index base the charter
## wages weighted by charter employment.
func charter_init(_inp: Dictionary) -> void:
	var e = econ()
	var m = e.market
	for n in DE.NEEDS:
		var g := DE.good(n.goods[0])
		if bool(n.meals):
			var best := -1
			for id in n.goods:
				var gi := DE.good(id)
				if best < 0 or m.prices[gi] < m.prices[best]:
					best = gi
			g = best
		basket[g] += maxi(1, int(n.per_cap_mu))
	_rebase(m)
	for c in DE.WORK_CLS:
		wage0[c] = e.labor.wage(c)
		wgt0[c] = maxi(1, e.households.emp(c))
	news_seq = e.news.seq()

func _rebase(m) -> void:
	_observe(m)
	for g in DE.G:
		bp0[g] = cpx[g]

## Lane fs-econ-3 (qa-1216 #6; fs_econ s23, day 10: inflation 19.1% with wool, meat, household, luxury, shelter,
## retail and leisure never sold once, their posted quotes still rising ~1.5-2%/day on unmet demand alone): the CPI
## prices a basket good at its last price seen in a household sale (yesterday's or today's), and carries that price
## forward while nobody buys it, as a statistics office does for an item with no transactions. A good not yet seen
## (a new basket, an older save) starts at its quote. The market's quotes themselves are unchanged.
func _observe(m) -> void:
	for g in DE.G:
		if cpx[g] <= 0 or m.hh_d[g] > 0 or m.hh_pd[g] > 0:
			cpx[g] = m.consumer_price(g)

## Current value of indicator id (DE.Ind).
func indicator(id: int) -> int:
	return ind[id] if id >= 0 and id < ind.size() else 0

## Yearly series of indicator id, oldest first.
func series(id: int) -> Array:
	var out: Array = []
	for i in hist_n:
		var row := (hist_head - hist_n + i + HIST_YEARS) % HIST_YEARS
		out.append(hist[row * DE.IND_COUNT + id])
	return out

# --- Hourly / daily / yearly -----------------------------------------------------------------------------------

## Slot 12 every hour: CPI and the wage index live; at day end the daily series, GDP, inflation and the news.
func hour_close(h: int) -> void:
	var e = econ()
	ind[DE.Ind.CPI] = _cpi(e.market)
	var wi := 0
	var w0 := 0
	for c in DE.WORK_CLS:
		wi += wgt0[c] * e.labor.wage(c)
		w0 += wgt0[c] * wage0[c]
	ind[DE.Ind.WAGE_INDEX] = F.muldiv(wi, DE.INDEX_BASE, maxi(1, w0)) if w0 > 0 else DE.INDEX_BASE
	if e.exchange.has_method("index"):
		ind[DE.Ind.STOCK_INDEX] = int(e.exchange.index())
	if (h + 1) % DE.HOURS_PER_DAY == 0:
		_day(e)

func _cpi(m) -> int:
	var now := 0
	var then := 0
	_observe(m)
	for g in DE.G:
		if basket[g] > 0:
			now += basket[g] * cpx[g]
			then += basket[g] * bp0[g]
	if then <= 0:
		return cpi_base
	# cpi_base x now passes int64 at extreme price levels (a long inflation on a chain-linked base): halve both sums
	# together until the product fits; then keeps 20+ bits, far more than the index shows. Normal levels: unchanged.
	while now > 0 and cpi_base > CPI_PROD_MAX / now and then > CPI_MIN_THEN:
		now >>= 1
		then >>= 1
	if now > 0 and cpi_base > CPI_PROD_MAX / now:
		var q: int = now / then
		return CPI_PROD_MAX if q > CPI_PROD_MAX / maxi(1, cpi_base) else cpi_base * q
	return F.muldiv(cpi_base, now, then)

func _slot(days_ago: int) -> int:
	return (dn - 1 - days_ago + R * 4) % R

func _sum(ring: PackedInt64Array, k: int, skip: int = 0) -> int:
	var s := 0
	for j in k:
		s += ring[_slot(j + skip)]
	return s

func _day(e) -> void:
	var led = e.ledger
	var P := DE.PER_DAY
	var comp := [led.flow(DE.Tag.SALE_CONSUMER, P) + led.flow(DE.Tag.RENT, P),
		led.flow(DE.Tag.WAGE_PUBLIC, P) + led.flow(DE.Tag.SALE_GOV, P) + led.flow(DE.Tag.CONTRACT_PAY, P) + led.flow(DE.Tag.OFFICIAL_SALARY, P),
		led.flow(DE.Tag.CAPEX, P) + led.flow(DE.Tag.CONSTRUCTION, P),
		led.flow(DE.Tag.SALE_EXPORT, P) - led.flow(DE.Tag.IMPORT, P)]
	var gdp: int = comp[0] + comp[1] + comp[2] + comp[3]
	var cpi: int = ind[DE.Ind.CPI]
	dn += 1
	var s := _slot(0)
	gdp_r[s] = gdp
	real_r[s] = F.muldiv(gdp, DE.INDEX_BASE, maxi(1, cpi))
	cpi_r[s] = cpi
	for g in DE.G:
		cpx_r[s * DE.G + g] = cpx[g]
	for k in _COMP_N:
		comp_r[s * _COMP_N + k] = comp[k]
	loans_r[s] = led.loans_total
	bk_r[s] = _scan_news(e)
	for g in DE.G:
		basket_acc[g] += e.market.hh_pd[g]
	var k := mini(dn, DE.YEAR_DAYS)
	ind[DE.Ind.GDP_Y] = _sum(gdp_r, k) * DE.YEAR_DAYS / k
	ind[DE.Ind.GDP_GROWTH_BP] = _growth(real_r)
	var c_then: int = cpi_r[_slot(DE.YEAR_DAYS)] if dn > DE.YEAR_DAYS else DE.INDEX_BASE
	ind[DE.Ind.INFL_BP] = F.ratio_bp(cpi - c_then, c_then)
	ind[DE.Ind.BANKRUPT_Y] = _sum(bk_r, k)
	ind[DE.Ind.DEBT_GDP_BP] = F.ratio_bp(led.loan(DE.ACC_GOV), ind[DE.Ind.GDP_Y]) if ind[DE.Ind.GDP_Y] > 0 else 0
	_extras(e, k)
	_headlines(e)
	_record_day(e, s)

## Day close: keep the charted indicators for the Overview (view data; the sim never reads day_r). Through
## e.indicator: pop, treasury, debt, rate and unemployment are read live there and never stored in ind.
func _record_day(e, s: int) -> void:
	var w := DAY_KEYS.size()
	for j in w:
		day_r[s * w + j] = e.indicator(int(DAY_KEYS[j]))
	day_n = mini(day_n + 1, R)

## Daily history for the UI: {ind id string: [oldest .. newest]} over the last day_n day closes.
func day_hist() -> Dictionary:
	var out := {}
	var w := DAY_KEYS.size()
	for j in w:
		var a: Array = []
		for i in day_n:
			a.append(day_r[_slot(day_n - 1 - i) * w + j])
		out[DE.IND_IDS[int(DAY_KEYS[j])]] = a
	return out

## Real growth: the last year vs the year before (or the two halves of what exists so far).
func _growth(ring: PackedInt64Array) -> int:
	var k := DE.YEAR_DAYS if dn >= 2 * DE.YEAR_DAYS else dn / 2
	if k <= 0:
		return 0
	var a := _sum(ring, k)
	var b := _sum(ring, k, k)
	return F.ratio_bp(a - b, b) if b > 0 else 0

## New firm events in the news since the last scan; returns today's bankruptcies.
func _scan_news(e) -> int:
	var bk := 0
	for i in fev_w.size():
		fev_w[i] = fev_w[i] * 8571 / DE.BP
	for it in e.news.since(news_seq):
		var kd: int = int(it.kind)
		var slot := -1
		match kd:
			DE.NewsKind.FIRM_OPEN:
				slot = 0
			DE.NewsKind.FIRM_BANKRUPT:
				slot = 1
				bk += 1
			DE.NewsKind.FIRM_MOTHBALL:
				slot = 2
		if slot >= 0:
			fev_w[slot * DE.CAUSE_COUNT + clampi(int(it.cause), 0, DE.CAUSE_COUNT - 1)] += 1
	news_seq = e.news.seq()
	return bk

func _extras(e, k: int) -> void:
	var vac := 0
	var emp := 0
	var lf := 0
	for c in DE.WORK_CLS:
		vac += e.labor.vacancies(c)
		emp += e.households.emp(c)
		lf += e.households.lf(c)
	ind[DE.Ind.VAC_BP] = F.ratio_bp(vac, emp + vac)
	ind[DE.Ind.VELOCITY] = F.muldiv(ind[DE.Ind.GDP_Y], 100, maxi(1, e.ledger.money_supply()))
	ind[DE.Ind.RENT] = e.market.price(DE.good("shelter"))
	var beds: int = e.households.beds
	ind[DE.Ind.HOUSING_VAC_BP] = F.ratio_bp(beds - e.households.pop_total(), beds) if beds > 0 else 0
	var l_then: int = loans_r[_slot(k)] if dn > k else 0
	ind[DE.Ind.CREDIT_GROWTH_BP] = F.ratio_bp(e.ledger.loans_total - l_then, l_then) if l_then > 0 else 0
	var full: int = lf * (DE.BP - DE.U_NAT_BP) / DE.BP
	ind[DE.Ind.OUTPUT_GAP_BP] = F.ratio_bp(emp - full, full) if full > 0 else 0
	# Confidence: income growth, unemployment trend and tier 1-2 satisfaction, 0..100.
	var u: int = F.ratio_bp(lf - emp, lf) if lf > 0 else 0
	var s12 := 0
	for c in DE.WORK_CLS:
		s12 += (e.households.sat[c * DE.TIERS] + e.households.sat[c * DE.TIERS + 1]) / 2
	s12 /= DE.WORK_CLS
	var raw: int = clampi(50 + ind[DE.Ind.GDP_GROWTH_BP] / 100 - (u - u_prev) / 20 - (u - DE.U_NAT_BP) / 100 + (s12 - 9000) / 200, 0, 100)
	ind[DE.Ind.CONFIDENCE] = F.ema(ind[DE.Ind.CONFIDENCE], raw, CONF_EMA_BP)
	u_prev = u

## Recession / recovery / inflation / deflation news, edge-triggered, with the top cause from why().
func _headlines(e) -> void:
	if dn < MIN_DAYS_NEWS:
		return
	var g: int = ind[DE.Ind.GDP_GROWTH_BP]
	var pi: int = ind[DE.Ind.INFL_BP]
	if g < 0 and flags & 1 == 0:
		flags |= 1
		e.news.log(DE.NewsKind.RECESSION, 0, _top_cause(DE.Ind.GDP_GROWTH_BP), g, ind[DE.Ind.GDP_Y], 0)
	elif g > 0 and flags & 1 != 0:
		flags &= ~1
		e.news.log(DE.NewsKind.RECOVERY, 0, _top_cause(DE.Ind.GDP_GROWTH_BP), g, ind[DE.Ind.GDP_Y], 0)
	if pi > INFL_ON_BP and flags & 2 == 0:
		flags |= 2
		e.news.log(DE.NewsKind.INFLATION, 0, _top_cause(DE.Ind.INFL_BP), pi, ind[DE.Ind.CPI], 0)
	elif pi < INFL_OFF_BP:
		flags &= ~2
	if pi < DEFL_ON_BP and flags & 4 == 0:
		flags |= 4
		e.news.log(DE.NewsKind.DEFLATION, 0, _top_cause(DE.Ind.INFL_BP), pi, ind[DE.Ind.CPI], 0)
	elif pi > 0:
		flags &= ~4

func _top_cause(id: int) -> int:
	var w := why(id)
	return int(w[0].cause) if not w.is_empty() else DE.Cause.NONE

## Slot 11 at year end: store the closing values of every indicator (the facade's view, exact ones included), then
## reweight the CPI basket on the year's household purchases (chain-linked: the index does not jump).
func year_close(_y: int) -> void:
	var e = econ()
	var row := hist_head * DE.IND_COUNT
	for i in DE.IND_COUNT:
		hist[row + i] = e.indicator(i) if e != null else ind[i]
	hist_head = (hist_head + 1) % HIST_YEARS
	hist_n = mini(hist_n + 1, HIST_YEARS)
	if e != null and F.sum(basket_acc) > 0:
		cpi_base = _cpi(e.market)
		basket = basket_acc.duplicate()
		_rebase(e.market)
	basket_acc = F.zeros(DE.G)

# --- why() --------------------------------------------------------------------------------------------------------

## Top 3 causes [{cause, pct_bp, evidence}] behind an indicator's latest move (DE.Ind or X_*).
func why(id: int) -> Array:
	var e = econ()
	if e == null:
		return []
	var items: Array = []
	match id:
		DE.Ind.CPI, DE.Ind.INFL_BP:
			items = _why_prices(e, 7 if id == DE.Ind.CPI else DE.YEAR_DAYS)
		DE.Ind.U_BP:
			items = _why_unemployment(e)
		DE.Ind.WAGE_INDEX:
			for c in DE.WORK_CLS:
				for t in e.labor.wage_terms(c):
					items.append([int(t[0]), int(t[1]) * wgt0[c] / maxi(1, F.sum(wgt0)), {"class": DE.CLS_IDS[c], "wage": e.labor.wage(c)}])
		DE.Ind.GDP_Y, DE.Ind.GDP_GROWTH_BP:
			items = _why_gdp()
		DE.Ind.RATE_BP:
			var r: int = e.bank.rate_bp()
			items = [[DE.Cause.RATE, r - 400, {"rate_bp": r, "neutral_bp": 400}],
				[DE.Cause.DEMAND_UP if ind[DE.Ind.INFL_BP] > 200 else DE.Cause.DEMAND_DOWN, ind[DE.Ind.INFL_BP] - 200, {"infl_bp": ind[DE.Ind.INFL_BP]}],
				[DE.Cause.DEMAND_DOWN, e.indicator(DE.Ind.U_BP) - DE.U_NAT_BP, {"u_bp": e.indicator(DE.Ind.U_BP)}]]
		DE.Ind.TREASURY, DE.Ind.GOV_DEBT, DE.Ind.DEBT_GDP_BP:
			items = _why_budget(e)
			if id == DE.Ind.DEBT_GDP_BP:
				var gg: Array = _why_gdp()
				for it in gg:
					it[1] = -int(it[1])
				items.append_array(gg)
		DE.Ind.MONEY, DE.Ind.CREDIT_GROWTH_BP:
			var P := DE.PER_QUARTER
			items = [[DE.Cause.CREDIT_EASY, e.ledger.flow(DE.Tag.LEND, P), {"tag": "lend"}],
				[DE.Cause.CREDIT_TIGHT, -e.ledger.flow(DE.Tag.REPAY, P), {"tag": "repay"}],
				[DE.Cause.BANKRUPTCY, -e.ledger.flow(DE.Tag.WRITE_OFF, P), {"tag": "write_off"}]]
		DE.Ind.FIRMS, DE.Ind.BANKRUPT_Y:
			for slot in 3:
				if id == DE.Ind.BANKRUPT_Y and slot != 1:
					continue
				for k in DE.CAUSE_COUNT:
					var v: int = fev_w[slot * DE.CAUSE_COUNT + k]
					if v != 0:
						items.append([k, v if slot == 0 else -v, {"event": ["open", "bankrupt", "mothball"][slot]}])
		DE.Ind.POP:
			for t in e.households.migration_terms():
				items.append([int(t[0]), int(t[1]), {"net_week": int(t[1])}])
		DE.Ind.STOCK_INDEX:
			if e.exchange.has_method("why_index"):
				return e.exchange.why_index()
		DE.Ind.VAC_BP:
			for c in DE.WORK_CLS:
				items.append([DE.Cause.SHORTAGE, e.labor.vacancies(c), {"class": DE.CLS_IDS[c]}])
		DE.Ind.VELOCITY:
			items = _why_gdp()
			items.append([DE.Cause.CREDIT_EASY, -e.ledger.flow(DE.Tag.LEND, DE.PER_QUARTER), {"tag": "lend"}])
		DE.Ind.CONFIDENCE:
			items = [[DE.Cause.EARNINGS, ind[DE.Ind.GDP_GROWTH_BP] / 100, {"growth_bp": ind[DE.Ind.GDP_GROWTH_BP]}],
				[DE.Cause.DEMAND_DOWN, -(e.indicator(DE.Ind.U_BP) - DE.U_NAT_BP) / 100, {"u_bp": e.indicator(DE.Ind.U_BP)}]]
			items.append_array(_why_unemployment(e))
		DE.Ind.RENT:
			return e.market.why_price(DE.good("shelter"))
		DE.Ind.HOUSING_VAC_BP:
			for t in e.households.migration_terms():
				items.append([int(t[0]), -int(t[1]), {"net_week": int(t[1]), "beds": e.households.beds}])
		DE.Ind.OUTPUT_GAP_BP:
			items = _why_unemployment(e)
			for it in items:
				it[1] = -int(it[1])
	return rank(items)

## Sort [[cause, value, evidence], ...] by |value| (ties: lower cause id), keep the top 3 non-zero, pct_bp of the total.
static func rank(items: Array) -> Array:
	var tot := 0
	var keep: Array = []
	for it in items:
		if int(it[1]) != 0:
			keep.append(it)
			tot += absi(int(it[1]))
	keep.sort_custom(func(a, b) -> bool:
		var x := absi(int(a[1]))
		var y := absi(int(b[1]))
		return x > y if x != y else int(a[0]) < int(b[0]))
	var out: Array = []
	for it in keep:
		if out.size() >= 3:
			break
		var ev: Dictionary = (it[2] as Dictionary).duplicate()
		ev["value"] = int(it[1])
		out.append({"cause": int(it[0]), "pct_bp": F.ratio_bp(absi(int(it[1])), tot), "evidence": ev})
	return out

## CPI over `days`: each basket good's weighted price change (with the cause of its last move); what the goods do
## not explain is the retail margin and sales tax.
func _why_prices(e, days: int) -> Array:
	var m = e.market
	var k: int = mini(days, dn - 1)
	var items: Array = []
	if k <= 0:
		return items
	# Lane fs-econ-3: explain the CPI with the prices it is built from (cpx: last price seen in a household sale,
	# carried forward), not the posted quotes, so a good nobody bought adds nothing here as it adds nothing there.
	var base := 0
	var p0s := F.zeros(DE.G)
	for g in DE.G:
		var p0: int = cpx_r[_slot(k) * DE.G + g]
		p0s[g] = p0 if p0 > 0 else cpx[g]
		base += basket[g] * p0s[g]
	if base <= 0:
		return items
	var expl := 0
	for g in DE.G:
		if basket[g] <= 0:
			continue
		var c_bp: int = F.muldiv(basket[g] * (cpx[g] - p0s[g]), DE.BP, base)
		expl += c_bp
		items.append([int(m.cause[g]), c_bp, {"good": DE.GOOD_IDS[g], "move_bp": F.ratio_bp(cpx[g] - p0s[g], p0s[g])}])
	var c_then: int = cpi_r[_slot(k)]
	var total_bp := F.ratio_bp(ind[DE.Ind.CPI] - c_then, c_then)
	items.append([DE.Cause.TAX, total_bp - expl, {"what": "retail margin and sales tax", "sales_tax_bp": m.sales_tax_bp(),
		"retail_bp": m.retail_bp}])
	return items

## Unemployment this week: layoffs by cause push it up; private and public hires and arrivals in the labour force.
func _why_unemployment(e) -> Array:
	var lab = e.labor
	var items: Array = []
	for k in DE.CAUSE_COUNT:
		var v := 0
		for c in DE.WORK_CLS:
			v += lab.lay_w[c * DE.CAUSE_COUNT + k]
		if v > 0:
			items.append([k, v, {"layoffs_week": v}])
	var hp := 0
	var hg := 0
	var q := 0
	for c in DE.WORK_CLS:
		hp += lab.hire_w[c * 2]
		hg += lab.hire_w[c * 2 + 1]
		q += lab.quit_w[c]
	items.append([DE.Cause.DEMAND_UP, -hp, {"private_hires_week": hp}])
	items.append([DE.Cause.GOV_SPEND, -hg, {"public_hires_week": hg}])
	items.append([DE.Cause.WAGE_COST, q, {"quits_week": q}])
	for t in e.households.migration_terms():
		items.append([int(t[0]), int(t[1]) / 2, {"migration_week": int(t[1])}])
	return items

## GDP: each component's change over the last window vs the one before.
func _why_gdp() -> Array:
	var k := DE.YEAR_DAYS if dn >= 2 * DE.YEAR_DAYS else dn / 2
	var items: Array = []
	if k <= 0:
		return items
	var causes := [[DE.Cause.DEMAND_UP, DE.Cause.DEMAND_DOWN], [DE.Cause.GOV_SPEND, DE.Cause.GOV_CUT],
		[DE.Cause.CREDIT_EASY, DE.Cause.CREDIT_TIGHT], [DE.Cause.TRADE, DE.Cause.TRADE]]
	var names := ["consumption", "government", "investment", "net_exports"]
	for n in _COMP_N:
		var a := 0
		var b := 0
		for j in k:
			a += comp_r[_slot(j) * _COMP_N + n]
			b += comp_r[_slot(j + k) * _COMP_N + n]
		items.append([causes[n][0] if a >= b else causes[n][1], a - b, {"part": names[n], "now": a, "before": b}])
	return items

## Treasury lines this quarter: revenue by tax (TAX) and spending by line (GOV_SPEND).
func _why_budget(e) -> Array:
	var items: Array = []
	for t in _REV_TAGS:
		var v: int = e.ledger.flow(t, DE.PER_QUARTER)
		if v != 0:
			items.append([DE.Cause.TAX, v, {"tag": DE.TAG_IDS[t], "quarter": v}])
	for t in _SPEND_TAGS:
		var v: int = e.ledger.flow(t, DE.PER_QUARTER)
		if v != 0:
			items.append([DE.Cause.GOV_SPEND, -v, {"tag": DE.TAG_IDS[t], "quarter": v}])
	return items

# --- Save / snapshot ---------------------------------------------------------------------------------------------

func to_dict() -> Dictionary:
	return {"ind": F.unpack(ind), "hist": F.unpack(hist), "hist_head": hist_head,
		"hist_n": hist_n, "dn": dn, "gdp_r": F.unpack(gdp_r), "real_r": F.unpack(real_r), "cpi_r": F.unpack(cpi_r),
		"comp_r": F.unpack(comp_r), "bk_r": F.unpack(bk_r), "loans_r": F.unpack(loans_r), "basket": F.unpack(basket),
		"bp0": F.unpack(bp0), "cpx": F.unpack(cpx), "cpx_r": F.unpack(cpx_r), "cpi_base": cpi_base, "basket_acc": F.unpack(basket_acc), "wage0": F.unpack(wage0),
		"wgt0": F.unpack(wgt0), "news_seq": news_seq, "fev_w": _save_cause_tallies(fev_w, 3), "flags": flags, "u_prev": u_prev,
		"day_r": F.unpack(day_r), "day_n": day_n}

func from_dict(d: Dictionary) -> void:
	reset()
	ind = F.pack(d.get("ind", F.unpack(ind)), DE.IND_COUNT)
	hist = F.pack(d.get("hist", []), HIST_YEARS * DE.IND_COUNT)
	if d.has("xind"):
		# Old layout (DE.IND_COUNT_V1 indicators): the extras sat in "xind" and history rows were 15 wide.
		var x := F.pack(d.get("xind", []), DE.IND_COUNT - X_FIRST)
		for i in x.size():
			ind[X_FIRST + i] = x[i]
		var old := F.pack(d.get("hist", []), HIST_YEARS * DE.IND_COUNT_V1)
		hist = F.zeros(HIST_YEARS * DE.IND_COUNT)
		for row in HIST_YEARS:
			for i in DE.IND_COUNT_V1:
				hist[row * DE.IND_COUNT + i] = old[row * DE.IND_COUNT_V1 + i]
	hist_head = int(d.get("hist_head", 0))
	hist_n = int(d.get("hist_n", 0))
	dn = int(d.get("dn", 0))
	gdp_r = F.pack(d.get("gdp_r", []), R)
	real_r = F.pack(d.get("real_r", []), R)
	cpi_r = F.pack(d.get("cpi_r", F.unpack(cpi_r)), R)
	comp_r = F.pack(d.get("comp_r", []), R * _COMP_N)
	bk_r = F.pack(d.get("bk_r", []), R)
	loans_r = F.pack(d.get("loans_r", []), R)
	basket = F.pack(d.get("basket", []), DE.G)
	bp0 = F.pack(d.get("bp0", []), DE.G)
	cpx = F.pack(d.get("cpx", []), DE.G)
	cpx_r = _days_rewidth(d.get("cpx_r", []))
	cpi_base = int(d.get("cpi_base", DE.INDEX_BASE))
	basket_acc = F.pack(d.get("basket_acc", []), DE.G)
	wage0 = F.pack(d.get("wage0", []), DE.WORK_CLS)
	wgt0 = F.pack(d.get("wgt0", []), DE.WORK_CLS)
	news_seq = int(d.get("news_seq", 0))
	fev_w = _load_cause_tallies(d.get("fev_w", []), 3)
	flags = int(d.get("flags", 0))
	u_prev = int(d.get("u_prev", 0))
	day_r = F.pack(d.get("day_r", []), R * DAY_KEYS.size())
	day_n = clampi(int(d.get("day_n", 0)), 0, R)

## The ring of daily prices, R rows of one price per good: a save from before the newer goods has narrower rows, so each
## goes to its own day (a good it did not know: 0, "no price seen yet").
static func _days_rewidth(a) -> PackedInt64Array:
	var src := F.pack(a)
	var ow: int = src.size() / R
	if src.size() != ow * R or ow >= DE.G:
		return F.pack(src, R * DE.G)
	var out := F.zeros(R * DE.G)
	for day in R:
		for g in ow:
			out[day * DE.G + g] = src[day * ow + g]
	return out

func snapshot_part() -> Dictionary:
	var ext := {}
	for i in range(X_FIRST, DE.IND_COUNT):
		ext[DE.IND_IDS[i]] = ind[i]
	return {"years": hist_n, "days": dn, "ext": ext, "hist": day_hist()}
