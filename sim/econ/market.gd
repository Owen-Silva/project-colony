extends "res://sim/econ/econ_module.gd"
## L2 (markets and people). One national market per planet: every good has ONE integer price (model 3.5, 4.2).
## Sellers consign units with supply_add (they stay on offer, the seller's property, until sold or withdrawn).
## Buyers clear against the book: proportional rationing by largest remainder (ties to the lower account), sellers
## drawn pro rata to their offers, payments netted buyer -> seller in account order (fewest ledger transfers).
## Households pay the retail margin (as RETAIL service units) and sales tax at checkout. The daily price update moves
## each price by shortage, glut, cost push and competition, every term traced to a DE.Cause. No floats, no RNG.

# --- L2 tunables. PROPOSED for defs_econ.gd (L1 owns DE); kept here until L1 moves them (exact lines in the L2 report).
const RECIPE_UPD_SCALE_BP := 2500     # recipe-derived units per worker-day x this (stage recipes give ~200 planks/day)
const COVER_TARGET_D := 3             # days of sales the market wants on offer
const K_SHORT_BP := 400               # move_bp per 100 % unmet demand (model 0.04)
const K_GLUT_BP := 200                # move_bp per 100 % glut (model 0.02)
const K_COST_BP := 2500               # share of the cost gap closed per day (model 0.25)
const K_COMP_BP := 500                # competition: share of the excess margin given back per day
const MIN_MARGIN_BP := 1000           # cost push aims at ref_cost x 1.10
const COMP_MARGIN_BP := 5000          # competition bites above ref_cost x 1.50 when there is no shortage
const COMP_SHORT_MAX_BP := 500
const MAX_STEP_BP := [150, 200, 200, 100]   # per day by DE.GOOD_CHAIN (raw, intermediate, final, service)
const GUARD_LO_BP := 5000             # price stays in [ref_cost x 0.5, ref_cost x 5] (loose guardrail)
const GUARD_HI_BP := 50000
const REF_COST_EMA_BP := 1500         # ref_cost follows the unit cost anchor (daily EMA)
const SALES_EMA_BP := 3333
const SHORT_EMA_BP := 5000
const PRICE_LOG_BP := 200             # PRICE_MOVE news once a good's unlogged drift reaches 2 %
const RETAIL_MIN_BP := 800
const RETAIL_MAX_BP := 3500
const RETAIL_STEP_BP := 25
const IDLE_OK_BP := 2000              # services: up to 20 % of the day's capacity unsold is normal (no glut)
const PH_DAYS := 32                   # daily close price ring (charts, 7-day moves, CPI attribution)

## CAT_CONSTRUCTION buys are capital formation (CAPEX, counted in GDP as investment). A builder that bills its client
## under CONSTRUCTION should buy its materials as CAT_INPUT so nothing is counted twice.
const _CAT_TAG := [DE.Tag.SALE_CONSUMER, DE.Tag.SALE_B2B, DE.Tag.CAPEX, DE.Tag.SALE_GOV, DE.Tag.SALE_EXPORT]
const _CAT_CAUSE := [DE.Cause.DEMAND_UP, DE.Cause.DEMAND_UP, DE.Cause.DEMAND_UP, DE.Cause.GOV_SPEND, DE.Cause.TRADE]

# --- Saved state -----------------------------------------------------------------------------------------------
var prices := PackedInt64Array()      # mills per unit, by good index (DE.GOOD_IDS)
var ref_cost := PackedInt64Array()    # EMA of the unit variable cost anchor (labour + materials)
var short_bp := PackedInt64Array()    # unfilled demand share, daily EMA
var sales_ema := PackedInt64Array()   # units sold per day, EMA
var supply_ema := PackedInt64Array()  # units consigned per day, EMA
var dem_cat := PackedInt64Array()     # units wanted per day by category, EMA (flat g * CAT_COUNT + cat)
var sold_d := PackedInt64Array()      # today: units sold
var ordered_d := PackedInt64Array()   # today: units wanted
var added_d := PackedInt64Array()     # today: units consigned
var hh_d := PackedInt64Array()        # today: units sold to households
var dcat_d := PackedInt64Array()      # today: units wanted by category
var sold_pd := PackedInt64Array()     # previous day copies (stats reads them in slot 7 after the slot-6 roll)
var hh_pd := PackedInt64Array()
var val_pd := PackedInt64Array()      # previous day: household spend by class on goods (mills)
var val_d := PackedInt64Array()
var drift_bp := PackedInt64Array()    # price move not yet reported in the news
var cause := PackedInt64Array()       # DE.Cause of each good's last price move
var move_bp := PackedInt64Array()     # each good's last daily move
var retail_bp := DE.RETAIL_MARGIN_BP  # households pay price x (1 + retail_bp) as RETAIL service units
var ph := PackedInt64Array()          # PH_DAYS x G ring of daily closing prices
var ph_head := 0
var ph_n := 0
var sel: Array = []                   # per good: PackedInt64Array of seller accounts, ascending
var selq: Array = []                  # per good: PackedInt64Array of units on offer, parallel to sel[g]
var sup_tot := PackedInt64Array()     # per good: units on offer (sum of selq[g])
var bq := PackedInt64Array()          # queued B2B bids, flat [g, buyer, qty, cat] (cleared in slot 2)
var fl := PackedInt64Array()          # filled bids waiting for take_filled, dense buyer * G + g (units)

# --- Derived (rebuilt on load; never saved) ----------------------------------------------------------------------
var idle_bp := PackedInt64Array()     # services: share of today's capacity that went unsold (then expired)
var terms := PackedInt64Array()       # last daily terms per good, flat g * 4: short, glut, cost, comp (bp)
var anchor_lab := PackedInt64Array()  # labour part of the cost anchor per unit
var anchor_mat := PackedInt64Array()  # materials part
var _sec := PackedInt64Array()        # first sector making good g, or -1
var _chain := PackedInt32Array()

func reset() -> void:
	prices = DE.base_prices()
	ref_cost = prices.duplicate()
	short_bp = F.zeros(DE.G)
	sales_ema = F.zeros(DE.G)
	supply_ema = F.zeros(DE.G)
	dem_cat = F.zeros(DE.G * DE.CAT_COUNT)
	sold_d = F.zeros(DE.G)
	ordered_d = F.zeros(DE.G)
	added_d = F.zeros(DE.G)
	hh_d = F.zeros(DE.G)
	dcat_d = F.zeros(DE.G * DE.CAT_COUNT)
	sold_pd = F.zeros(DE.G)
	hh_pd = F.zeros(DE.G)
	val_pd = F.zeros(DE.CLS_COUNT)
	val_d = F.zeros(DE.CLS_COUNT)
	drift_bp = F.zeros(DE.G)
	cause = F.zeros(DE.G)
	move_bp = F.zeros(DE.G)
	retail_bp = DE.RETAIL_MARGIN_BP
	ph = F.zeros(PH_DAYS * DE.G)
	ph_head = 0
	ph_n = 0
	sel = []
	selq = []
	for g in DE.G:
		sel.append(PackedInt64Array())
		selq.append(PackedInt64Array())
	sup_tot = F.zeros(DE.G)
	bq = PackedInt64Array()
	fl = PackedInt64Array()
	_derive()

func _derive() -> void:
	idle_bp = F.zeros(DE.G)
	terms = F.zeros(DE.G * 4)
	anchor_lab = F.zeros(DE.G)
	anchor_mat = F.zeros(DE.G)
	_chain = DE.chain_order()
	_sec = F.filled(DE.G, -1)
	for si in DE.SECTORS.size():
		var g := DE.good(String(DE.SECTORS[si].out))
		if g >= 0 and _sec[g] < 0:
			_sec[g] = si

## Charter prices = valued recipes at the scaled output (DE.base_prices with RECIPE_UPD_SCALE_BP applied).
func charter_init(_inp: Dictionary) -> void:
	prices = base_prices(DE.WAGE_LAB_START)
	ref_cost = F.zeros(DE.G)
	for g in DE.G:
		ref_cost[g] = maxi(DE.PRICE_MIN, prices[g] * DE.BP / (DE.BP + DE.MARKUP_BP))
	_push_ph()

## Units one worker makes per day in sector si (recipe-derived ones scaled by RECIPE_UPD_SCALE_BP).
## When L1 applies the scale inside DE.units_per_worker_day, drop the scaling here.
static func upd(si: int) -> int:
	var u := DE.units_per_worker_day(si)
	var b = DE.Defs.BUILDINGS.get(DE.SECTORS[si].kind)
	if typeof(b) == TYPE_DICTIONARY and typeof(b.get("recipe")) == TYPE_DICTIONARY:
		u = maxi(1, u * RECIPE_UPD_SCALE_BP / DE.BP)
	return u

## Valued recipes (labour + materials) x (1 + MARKUP) at labour wage w_lab, in chain order (model 11.1).
static func base_prices(w_lab: int) -> PackedInt64Array:
	var p := PackedInt64Array()
	p.resize(DE.G)
	for g in DE.G:
		p[g] = int(DE.GOOD_BASE[g])
	for g in DE.chain_order():
		var si := -1
		for i in DE.SECTORS.size():
			if DE.SECTORS[i].out == DE.GOOD_IDS[g]:
				si = i
				break
		if si < 0:
			continue
		var cost := DE.sector_wage(si, w_lab) / upd(si)
		for pair in DE.sector_inputs(si):
			if int(pair[0]) >= 0:
				cost += p[int(pair[0])] * int(pair[1]) / 1000
		p[g] = maxi(DE.PRICE_MIN, cost * (DE.BP + DE.MARKUP_BP) / DE.BP)
	return p

# --- Public API ----------------------------------------------------------------------------------------------------

## Price of good g in mills per unit.
func price(g: int) -> int:
	return prices[g] if g >= 0 and g < prices.size() else 0

## What a household pays per unit of g: price x (1 + retail margin + sales tax).
func consumer_price(g: int) -> int:
	return prices[g] * (DE.BP + retail_bp + sales_tax_bp()) / DE.BP

func sales_tax_bp() -> int:
	var e = econ()
	if e == null:
		return 0
	if e.gov.has_method("tax_bp"):
		return int(e.gov.tax_bp("sales", -1))
	return int(e.gov.tax[2])

## Units of g on offer now (all sellers).
func supply(g: int) -> int:
	return sup_tot[g]

## Units seller has on offer of g.
func offered(seller_acct: int, g: int) -> int:
	var a: PackedInt64Array = sel[g]
	var i := a.bsearch(seller_acct)
	return selq[g][i] if i < a.size() and a[i] == seller_acct else 0

## Consign qty units of g for sale from seller_acct. They stay on offer (carried hour to hour) until sold or withdrawn.
func supply_add(seller_acct: int, g: int, qty: int) -> void:
	if g < 0 or g >= DE.G or qty <= 0:
		return
	var a: PackedInt64Array = sel[g]
	var q: PackedInt64Array = selq[g]
	var i := a.bsearch(seller_acct)
	if i < a.size() and a[i] == seller_acct:
		q[i] += qty
	else:
		a.insert(i, seller_acct)
		q.insert(i, qty)
		sel[g] = a
	selq[g] = q
	sup_tot[g] += qty
	added_d[g] += qty

## Take back up to qty unsold units of g (a seller closing, using its own output). Returns units taken back.
func withdraw(seller_acct: int, g: int, qty: int) -> int:
	var a: PackedInt64Array = sel[g]
	var i := a.bsearch(seller_acct)
	if i >= a.size() or a[i] != seller_acct or qty <= 0:
		return 0
	var q: PackedInt64Array = selq[g]
	var x: int = mini(qty, q[i])
	q[i] -= x
	selq[g] = q
	sup_tot[g] -= x
	return x

## Buy up to qty units of g now for buyer_acct in category cat (DE.CAT_*); the buyer pays the seller(s) through the
## ledger and never goes below zero (the treasury and the foreign account may). Household buys also pay the retail
## margin and sales tax at checkout. Returns units bought.
func order(buyer_acct: int, g: int, qty: int, cat: int) -> int:
	if g < 0 or g >= DE.G or qty <= 0:
		return 0
	var unit := consumer_price(g) if cat == DE.CAT_HOUSEHOLD else prices[g]
	var b := PackedInt64Array([buyer_acct])
	var q := PackedInt64Array([_afford(buyer_acct, qty, unit)])
	var got := clear_batch(g, b, q, cat)
	if cat == DE.CAT_HOUSEHOLD and got[0] > 0:
		checkout(b, PackedInt64Array([got[0] * prices[g]]))
	return got[0]

## Queue a B2B bid (firm inputs, construction, government, export) for the next clear_b2b_hour (slot 2).
func bid(buyer_acct: int, g: int, qty: int, cat: int) -> void:
	if g >= 0 and g < DE.G and qty > 0:
		bq.append_array(PackedInt64Array([g, buyer_acct, qty, cat]))

## Units of g delivered to buyer_acct by cleared bids since the last call; clears the entry.
func take_filled(buyer_acct: int, g: int) -> int:
	var i := buyer_acct * DE.G + g
	if buyer_acct < 0 or g < 0 or g >= DE.G or i >= fl.size():
		return 0
	var x: int = fl[i]
	fl[i] = 0
	return x

## Slot 2: queued bids cleared good by good in DE.chain_order() (raw -> final), all bidders of a good rationed together.
func clear_b2b_hour(_h: int) -> void:
	if bq.is_empty():
		return
	var queue := bq
	bq = PackedInt64Array()
	var by_g: Array = []
	for g in DE.G:
		by_g.append(PackedInt64Array())
	for i in range(0, queue.size(), 4):
		var lst: PackedInt64Array = by_g[queue[i]]
		lst.append(i)
		by_g[queue[i]] = lst
	for g in _chain:
		var buyers := PackedInt64Array()
		var qty := PackedInt64Array()
		var cats := PackedInt64Array()
		for i in by_g[g]:
			# Bidders sorted by account (ties keep queue order): proportional rationing favours the lower id.
			var acct: int = queue[i + 1]
			var k := buyers.size()
			while k > 0 and buyers[k - 1] > acct:
				k -= 1
			buyers.insert(k, acct)
			qty.insert(k, _afford(acct, queue[i + 2], prices[g]))
			cats.insert(k, queue[i + 3])
		if buyers.is_empty():
			continue
		var got := clear_batch(g, buyers, qty, -1, cats)
		for j in buyers.size():
			if got[j] > 0:
				_fill(buyers[j], g, got[j])

func _fill(acct: int, g: int, x: int) -> void:
	var i := acct * DE.G + g
	if fl.size() <= i:
		var old := fl.size()
		fl.resize((acct + 1) * DE.G)
		for k in range(old, fl.size()):
			fl[k] = 0
	fl[i] += x

## Units buyer can pay for at unit mills (GOV and FOREIGN may overdraw; everyone else stops at zero).
func _afford(acct: int, qty: int, unit: int) -> int:
	if acct == DE.ACC_GOV or acct == DE.ACC_FOREIGN or unit <= 0:
		return qty
	var bal: int = econ().ledger.bal(acct)
	return clampi(bal / unit, 0, qty)

## Clear one good for a batch of buyers (ascending accounts) in category cat (or per-buyer cats when cat < 0).
## Rationing: largest remainder pro rata to qty; sellers drawn pro rata to their offers. Pays goods value only
## (checkout adds the household margin and tax). Returns units each buyer got.
func clear_batch(g: int, buyers: PackedInt64Array, qty: PackedInt64Array, cat: int, cats: PackedInt64Array = PackedInt64Array()) -> PackedInt64Array:
	var nb := buyers.size()
	var D := F.sum(qty)
	var S: int = sup_tot[g]
	var sold: int = mini(S, D)
	var got: PackedInt64Array = qty.duplicate() if sold == D else F.alloc_largest_remainder(sold, qty)
	ordered_d[g] += D
	sold_d[g] += sold
	for i in nb:
		var ci: int = cat if cat >= 0 else cats[i]
		dcat_d[g * DE.CAT_COUNT + ci] += qty[i]
		if ci == DE.CAT_HOUSEHOLD:
			hh_d[g] += got[i]
	if sold <= 0:
		return got
	var a: PackedInt64Array = sel[g]
	var q: PackedInt64Array = selq[g]
	var out: PackedInt64Array = q.duplicate() if sold == S else F.alloc_largest_remainder(sold, q)
	for j in q.size():
		q[j] -= out[j]
	selq[g] = q
	sup_tot[g] -= sold
	# Net the payments: walk buyers and sellers in account order, each transfer closes one side's amount.
	var led = econ().ledger
	var p: int = prices[g]
	var i := 0
	var j := 0
	var bi: int = got[0] * p
	var sj: int = out[0] * p
	while i < nb and j < a.size():
		if bi == 0:
			i += 1
			if i < nb:
				bi = got[i] * p
			continue
		if sj == 0:
			j += 1
			if j < a.size():
				sj = out[j] * p
			continue
		var amt: int = mini(bi, sj)
		var ci2: int = cat if cat >= 0 else cats[i]
		led.transfer(buyers[i], a[j], amt, _CAT_TAG[ci2], _CAT_CAUSE[ci2])
		bi -= amt
		sj -= amt
	return got

## Household checkout for a batch of class accounts with the goods value each just bought: the retail margin is
## bought as RETAIL service units (shops get paid; if shops are short the goods still sell direct and the shortage
## shows in short_bp[RETAIL]), then sales tax goes to the treasury.
func checkout(buyers: PackedInt64Array, value: PackedInt64Array) -> void:
	var e = econ()
	var rg := DE.good("retail")
	var pr: int = prices[rg]
	var units := PackedInt64Array()
	units.resize(buyers.size())
	for i in buyers.size():
		units[i] = _afford(buyers[i], F.mulbp(value[i], retail_bp) / pr, pr)
		var c: int = buyers[i] - DE.ACC_HH
		if c >= 0 and c < DE.CLS_COUNT:
			val_d[c] += value[i]
	var got := clear_batch(rg, buyers, units, DE.CAT_HOUSEHOLD)
	var tax := sales_tax_bp()
	if tax <= 0:
		return
	for i in buyers.size():
		var t: int = F.mulbp(value[i] + got[i] * pr, tax)
		if t > 0:
			e.gov.collect(buyers[i], t, DE.Tag.TAX_SALES, DE.Cause.TAX)

# --- Daily price update (slot 6 at day end) -------------------------------------------------------------------

func update_prices_day(_d: int) -> void:
	var e = econ()
	var w_now := class_wages(e)
	var rg := DE.good("retail")
	for g in _chain:
		sales_ema[g] = F.ema(sales_ema[g], sold_d[g], SALES_EMA_BP)
		supply_ema[g] = F.ema(supply_ema[g], added_d[g], SALES_EMA_BP)
		for k in DE.CAT_COUNT:
			dem_cat[g * DE.CAT_COUNT + k] = F.ema(dem_cat[g * DE.CAT_COUNT + k], dcat_d[g * DE.CAT_COUNT + k], SALES_EMA_BP)
		var unmet := F.ratio_bp(ordered_d[g] - sold_d[g], ordered_d[g]) if ordered_d[g] > 0 else 0
		if DE.GOOD_SERVICE[g]:
			_expire(g)
		short_bp[g] = F.ema(short_bp[g], unmet, SHORT_EMA_BP)
		# Cost anchor at today's class wages (the payroll the sector actually meets, not the base class multiples: when
		# the skilled premium widens, skilled-heavy goods cost more) and input prices (earlier in chain order, so updated).
		var lab := 0
		var mat := 0
		var si: int = _sec[g]
		if si >= 0:
			lab = sector_wage_now(si, w_now) / upd(si)
			for pair in DE.sector_inputs(si):
				if int(pair[0]) >= 0:
					mat += prices[int(pair[0])] * int(pair[1]) / 1000
			ref_cost[g] = maxi(1, F.ema(ref_cost[g], lab + mat, REF_COST_EMA_BP))
		anchor_lab[g] = lab
		anchor_mat[g] = mat
		_move_price(e, g)
		sold_pd[g] = sold_d[g]
		hh_pd[g] = hh_d[g]
		sold_d[g] = 0
		ordered_d[g] = 0
		added_d[g] = 0
		hh_d[g] = 0
		for k in DE.CAT_COUNT:
			dcat_d[g * DE.CAT_COUNT + k] = 0
	# Retail margin follows shop capacity (model 4.2): short shops raise it, idle shops lower it.
	var old_r := retail_bp
	if short_bp[rg] > 500:
		retail_bp = mini(RETAIL_MAX_BP, retail_bp + RETAIL_STEP_BP)
	elif idle_bp[rg] > IDLE_OK_BP:
		retail_bp = maxi(RETAIL_MIN_BP, retail_bp - RETAIL_STEP_BP)
	if retail_bp != old_r and (retail_bp % 250 == 0):
		e.news.log(DE.NewsKind.PRICE_MOVE, rg, DE.Cause.SHORTAGE if retail_bp > old_r else DE.Cause.GLUT,
			retail_bp - old_r, old_r, retail_bp)
	for c in DE.CLS_COUNT:
		val_pd[c] = val_d[c]
		val_d[c] = 0
	_compact()
	_push_ph()

## Today's market wage per working class (mills/day).
static func class_wages(e) -> PackedInt64Array:
	var w := F.zeros(DE.WORK_CLS)
	for c in DE.WORK_CLS:
		w[c] = e.labor.wage(c)
	return w

## Daily wage of one worker of sector si at the given class wages, mixed by the sector's cls_bp. DE.sector_wage prices
## every class at its base multiple of the labour wage; this one uses the premiums the labour market actually pays.
static func sector_wage_now(si: int, w: PackedInt64Array) -> int:
	var mix: Array = DE.SECTORS[si].cls_bp
	var out := 0
	for c in DE.WORK_CLS:
		out += int(mix[c]) * w[c] / DE.BP
	return out

## A service cannot be stored: what was not sold today expires (the idle share is its glut signal).
func _expire(g: int) -> void:
	idle_bp[g] = F.ratio_bp(sup_tot[g], added_d[g]) if added_d[g] > 0 else 0
	idle_bp[g] = mini(idle_bp[g], DE.BP)
	var q: PackedInt64Array = selq[g]
	for j in q.size():
		q[j] = 0
	selq[g] = q
	sup_tot[g] = 0

## Days of sales on offer x 100.
func _cover(g: int) -> int:
	return sup_tot[g] * 100 / maxi(1, sales_ema[g])

func _move_price(e, g: int) -> void:
	var p: int = prices[g]
	var cov := _cover(g)
	var tgt := COVER_TARGET_D * 100
	var glut: int = clampi((cov - tgt) * DE.BP / tgt, 0, DE.BP) if sup_tot[g] > 0 else 0
	if DE.GOOD_SERVICE[g]:
		glut = clampi((idle_bp[g] - IDLE_OK_BP) * DE.BP / (DE.BP - IDLE_OK_BP), 0, DE.BP)
	var t_short := F.mulbp(short_bp[g], K_SHORT_BP)
	var t_glut := -F.mulbp(glut, K_GLUT_BP)
	var aim: int = F.mulbp(ref_cost[g], DE.BP + MIN_MARGIN_BP)
	var t_cost := F.mulbp(F.ratio_bp(aim - p, p), K_COST_BP) if aim > p else 0
	var t_comp := 0
	var hi: int = F.mulbp(ref_cost[g], DE.BP + COMP_MARGIN_BP)
	if p > hi and short_bp[g] < COMP_SHORT_MAX_BP:
		t_comp = -F.mulbp(F.ratio_bp(p - hi, p), K_COMP_BP)
	terms[g * 4] = t_short
	terms[g * 4 + 1] = t_glut
	terms[g * 4 + 2] = t_cost
	terms[g * 4 + 3] = t_comp
	var step: int = MAX_STEP_BP[DE.GOOD_CHAIN[g]]
	var mv: int = clampi(t_short + t_glut + t_cost + t_comp, -step, step)
	var np: int = F.mulbp(p, DE.BP + mv)
	np = clampi(np, maxi(DE.PRICE_MIN, F.mulbp(ref_cost[g], GUARD_LO_BP)), maxi(DE.PRICE_MIN, F.mulbp(ref_cost[g], GUARD_HI_BP)))
	mv = F.ratio_bp(np - p, p)
	move_bp[g] = mv
	if np == p:
		return
	prices[g] = np
	cause[g] = _dominant(g)
	drift_bp[g] += mv
	if absi(drift_bp[g]) >= PRICE_LOG_BP:
		var from := F.mulbp(np, DE.BP - drift_bp[g])
		e.news.log(DE.NewsKind.PRICE_MOVE, g, cause[g], drift_bp[g], from, np)
		drift_bp[g] = 0

## The cause of good g's latest move: the largest daily term (see _term_cause).
func _dominant(g: int) -> int:
	var best := 0
	var k := -1
	for i in 4:
		if absi(terms[g * 4 + i]) > best:
			best = absi(terms[g * 4 + i])
			k = i
	return _term_cause(g, k)

## Cause behind price term i of good g: shortage split into demand growth vs short supply, cost push split into
## wages vs input prices.
func _term_cause(g: int, i: int) -> int:
	match i:
		0:
			var dem := 0
			for c in DE.CAT_COUNT:
				dem += dem_cat[g * DE.CAT_COUNT + c]
			return DE.Cause.DEMAND_UP if supply_ema[g] > 0 and dem > supply_ema[g] else DE.Cause.SHORTAGE
		1:
			return DE.Cause.GLUT
		2:
			return DE.Cause.WAGE_COST if anchor_lab[g] * 2 > anchor_mat[g] else DE.Cause.INPUT_COST
		3:
			return DE.Cause.COMPETITION
	return DE.Cause.NONE

## Drop sold-out offers so seller lists stay short.
func _compact() -> void:
	for g in DE.G:
		var a: PackedInt64Array = sel[g]
		var q: PackedInt64Array = selq[g]
		var i := a.size() - 1
		var changed := false
		while i >= 0:
			if q[i] == 0:
				a.remove_at(i)
				q.remove_at(i)
				changed = true
			i -= 1
		if changed:
			sel[g] = a
			selq[g] = q

func _push_ph() -> void:
	for g in DE.G:
		ph[ph_head * DE.G + g] = prices[g]
	ph_head = (ph_head + 1) % PH_DAYS
	ph_n = mini(ph_n + 1, PH_DAYS)

## Closing price of g `days_ago` days back (0 = the latest close); clamps to the oldest kept.
func price_ago(g: int, days_ago: int) -> int:
	if ph_n == 0:
		return prices[g]
	var k: int = mini(days_ago, ph_n - 1)
	return ph[((ph_head - 1 - k + PH_DAYS * 2) % PH_DAYS) * DE.G + g]

## Why good g's price moved: [{cause, pct_bp, evidence}] from its last daily terms (top 3).
func why_price(g: int) -> Array:
	var out: Array = []
	var tot := 0
	for i in 4:
		tot += absi(terms[g * 4 + i])
	if tot == 0:
		return out
	var names := ["shortage", "glut", "cost", "competition"]
	var ord: Array = [0, 1, 2, 3]
	ord.sort_custom(func(x: int, y: int) -> bool:
		var ax := absi(terms[g * 4 + x])
		var ay := absi(terms[g * 4 + y])
		return ax > ay if ax != ay else x < y)
	for i in ord:
		var v: int = terms[g * 4 + i]
		if v == 0 or out.size() >= 3:
			continue
		out.append({"cause": _term_cause(g, i), "pct_bp": F.ratio_bp(absi(v), tot), "evidence": {"good": DE.GOOD_IDS[g],
			"term": names[i], "term_bp": v, "short_bp": short_bp[g], "cover_x100": _cover(g),
			"ref_cost": ref_cost[g], "price": prices[g]}})
	return out

# --- Save / snapshot ---------------------------------------------------------------------------------------------

func to_dict() -> Dictionary:
	var off: Array = []
	for g in DE.G:
		var a: PackedInt64Array = sel[g]
		var q: PackedInt64Array = selq[g]
		for i in a.size():
			if q[i] > 0:
				off.append_array([g, a[i], q[i]])
	var fills: Array = []
	for i in fl.size():
		if fl[i] != 0:
			fills.append_array([i / DE.G, i % DE.G, fl[i]])
	return {"price": F.unpack(prices), "ref_cost": F.unpack(ref_cost), "short_bp": F.unpack(short_bp),
		"sales_ema": F.unpack(sales_ema), "supply_ema": F.unpack(supply_ema), "dem_cat": F.unpack(dem_cat),
		"sold_d": F.unpack(sold_d), "ordered_d": F.unpack(ordered_d), "added_d": F.unpack(added_d),
		"hh_d": F.unpack(hh_d), "dcat_d": F.unpack(dcat_d), "sold_pd": F.unpack(sold_pd), "hh_pd": F.unpack(hh_pd),
		"val_pd": F.unpack(val_pd), "val_d": F.unpack(val_d), "drift": F.unpack(drift_bp), "cause": F.unpack(cause),
		"move": F.unpack(move_bp), "retail_bp": retail_bp, "ph": F.unpack(ph), "ph_head": ph_head, "ph_n": ph_n,
		"off": off, "bq": F.unpack(bq), "fl": fills, "terms": F.unpack(terms), "a_lab": F.unpack(anchor_lab),
		"a_mat": F.unpack(anchor_mat), "idle": F.unpack(idle_bp)}

func from_dict(d: Dictionary) -> void:
	reset()
	prices = F.pack(d.get("price", F.unpack(prices)), DE.G)
	ref_cost = F.pack(d.get("ref_cost", F.unpack(ref_cost)), DE.G)
	short_bp = F.pack(d.get("short_bp", []), DE.G)
	sales_ema = F.pack(d.get("sales_ema", []), DE.G)
	supply_ema = F.pack(d.get("supply_ema", []), DE.G)
	dem_cat = F.pack(d.get("dem_cat", []), DE.G * DE.CAT_COUNT)
	sold_d = F.pack(d.get("sold_d", []), DE.G)
	ordered_d = F.pack(d.get("ordered_d", []), DE.G)
	added_d = F.pack(d.get("added_d", []), DE.G)
	hh_d = F.pack(d.get("hh_d", []), DE.G)
	dcat_d = F.pack(d.get("dcat_d", []), DE.G * DE.CAT_COUNT)
	sold_pd = F.pack(d.get("sold_pd", []), DE.G)
	hh_pd = F.pack(d.get("hh_pd", []), DE.G)
	val_pd = F.pack(d.get("val_pd", []), DE.CLS_COUNT)
	val_d = F.pack(d.get("val_d", []), DE.CLS_COUNT)
	drift_bp = F.pack(d.get("drift", []), DE.G)
	cause = F.pack(d.get("cause", []), DE.G)
	move_bp = F.pack(d.get("move", []), DE.G)
	retail_bp = int(d.get("retail_bp", DE.RETAIL_MARGIN_BP))
	ph = F.pack(d.get("ph", []), PH_DAYS * DE.G)
	ph_head = int(d.get("ph_head", 0))
	ph_n = int(d.get("ph_n", 0))
	var off: Array = d.get("off", [])
	for i in range(0, off.size() - 2, 3):
		supply_add(int(off[i + 1]), int(off[i]), int(off[i + 2]))
	added_d = F.pack(d.get("added_d", []), DE.G)
	bq = F.pack(d.get("bq", []))
	var fills: Array = d.get("fl", [])
	for i in range(0, fills.size() - 2, 3):
		_fill(int(fills[i]), int(fills[i + 1]), int(fills[i + 2]))
	terms = F.pack(d.get("terms", []), DE.G * 4)
	anchor_lab = F.pack(d.get("a_lab", []), DE.G)
	anchor_mat = F.pack(d.get("a_mat", []), DE.G)
	idle_bp = F.pack(d.get("idle", []), DE.G)

func snapshot_part() -> Dictionary:
	var cover := PackedInt64Array()
	cover.resize(DE.G)
	for g in DE.G:
		cover[g] = _cover(g)
	return {"ids": DE.GOOD_IDS, "names": DE.GOOD_NAMES, "price": prices.duplicate(), "short_bp": short_bp.duplicate(),
		"ref_cost": ref_cost.duplicate(), "supply": sup_tot.duplicate(), "sales_ema": sales_ema.duplicate(),
		"cover_x100": cover, "cause": cause.duplicate(), "move_bp": move_bp.duplicate(), "retail_bp": retail_bp,
		"sales_tax_bp": sales_tax_bp()}
