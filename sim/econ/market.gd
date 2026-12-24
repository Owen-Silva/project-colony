extends "res://sim/econ/econ_module.gd"
## L2 (markets and people). One national market per planet: every good has ONE integer price (model 3.5, 4.2).
## Sellers consign units with supply_add (they stay on offer, the seller's property, until sold or withdrawn).
## Buyers clear against the book: proportional rationing by largest remainder (ties to the lower account), sellers
## drawn pro rata to their offers, payments netted buyer -> seller in account order (fewest ledger transfers).
## Households pay the retail margin (as RETAIL service units) and sales tax at checkout. The daily price update moves
## each price by shortage, glut, cost push and competition, every term traced to a DE.Cause. No floats, no RNG.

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
var sold_pd := PackedInt64Array()     # previous day copies (stats reads them in slot 12 after the slot-9 roll)
var hh_pd := PackedInt64Array()
var val_pd := PackedInt64Array()      # previous day: household spend by class on goods (mills)
var val_d := PackedInt64Array()
var drift_bp := PackedInt64Array()    # price move not yet reported in the news
var cause := PackedInt64Array()       # DE.Cause of each good's last price move
var move_bp := PackedInt64Array()     # each good's last daily move
var retail_bp := DE.RETAIL_MARGIN_BP  # households pay price x (1 + retail_bp) as RETAIL service units
var ph := PackedInt64Array()          # DE.PH_DAYS x G ring of daily closing prices
var ph_head := 0
var ph_n := 0
var sel: Array = []                   # per good: PackedInt64Array of seller accounts, ascending
var selq: Array = []                  # per good: PackedInt64Array of units on offer, parallel to sel[g]
var sup_tot := PackedInt64Array()     # per good: units on offer (sum of selq[g])
var bq := PackedInt64Array()          # queued B2B bids, flat [g, buyer, qty, cat] (cleared in slot 2)
var fl := PackedInt64Array()          # filled bids waiting for take_filled, dense buyer * G + g (units)
var freight_cost := 0                 # mills per slot set by the freight lane (round 2: real fleet cost); 0 = DE formula

# --- Derived (rebuilt on load; never saved) ----------------------------------------------------------------------
var idle_bp := PackedInt64Array()     # services: share of today's capacity that went unsold (then expired)
var terms := PackedInt64Array()       # last daily terms per good, flat g * 4: short, glut, cost, comp (bp)
var anchor_lab := PackedInt64Array()  # labour part of the cost anchor per unit
var anchor_mat := PackedInt64Array()  # materials part
var _sec := PackedInt64Array()        # first sector making good g, or -1
var _chain := PackedInt32Array()
# Per good g with _sec[g] >= 0, cached from DE (pure functions of the tables) for the daily price update:
var _upd := PackedInt64Array()        # DE.units_per_worker_day(_sec[g])
var _mix := PackedInt64Array()        # flat g * WORK_CLS + c: the sector's cls_bp
var _in_off := PackedInt64Array()     # inputs of g are _in_g/_in_q[_in_off[g] .. _in_off[g + 1]) (DE.sector_inputs, g >= 0)
var _in_g := PackedInt64Array()
var _in_q := PackedInt64Array()       # mu of input per unit out
var _retail_g := -1                   # DE.good("retail")

var load_goods := 0       # goods in the save this market was loaded from (0 = not loaded); never saved

func reset() -> void:
	load_goods = 0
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
	ph = F.zeros(DE.PH_DAYS * DE.G)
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
	freight_cost = 0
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
	_upd = F.zeros(DE.G)
	_mix = F.zeros(DE.G * DE.WORK_CLS)
	_in_off = F.zeros(DE.G + 1)
	_in_g = PackedInt64Array()
	_in_q = PackedInt64Array()
	for g in DE.G:
		var si: int = _sec[g]
		if si >= 0:
			_upd[g] = DE.units_per_worker_day(si)
			var mix: Array = DE.SECTORS[si].cls_bp
			for c in DE.WORK_CLS:
				_mix[g * DE.WORK_CLS + c] = int(mix[c])
			for pair in DE.sector_inputs(si):
				if int(pair[0]) >= 0:
					_in_g.append(int(pair[0]))
					_in_q.append(int(pair[1]))
		_in_off[g + 1] = _in_g.size()
	_retail_g = DE.good("retail")

## Charter prices = valued recipes at the scaled output (DE.base_prices; the recipe scale lives in
## DE.units_per_worker_day).
func charter_init(_inp: Dictionary) -> void:
	prices = base_prices(DE.WAGE_LAB_START)
	ref_cost = F.zeros(DE.G)
	for g in DE.G:
		ref_cost[g] = maxi(DE.PRICE_MIN, prices[g] * DE.BP / (DE.BP + DE.MARKUP_BP))
	_push_ph()

## Units one worker makes per day in sector si (= DE.units_per_worker_day; kept for callers of the L2 name).
static func upd(si: int) -> int:
	return DE.units_per_worker_day(si)

## Valued recipes (labour + materials) x (1 + MARKUP) at labour wage w_lab, in chain order (model 11.1).
static func base_prices(w_lab: int) -> PackedInt64Array:
	return DE.base_prices(w_lab)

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
	if g == DE.FREIGHT:
		return  # freight is sold as line slots (freight_offer), never consigned as stock
	_consign(seller_acct, g, qty)

func _consign(seller_acct: int, g: int, qty: int) -> void:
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
	if g < 0 or g >= DE.G or qty <= 0 or g == DE.FREIGHT:
		return 0
	var unit := consumer_price(g) if cat == DE.CAT_HOUSEHOLD else prices[g]
	var b := PackedInt64Array([buyer_acct])
	var q := PackedInt64Array([_afford(buyer_acct, qty, unit)])
	var got := clear_batch(g, b, q, cat)
	if cat == DE.CAT_HOUSEHOLD and got[0] > 0:
		checkout(b, PackedInt64Array([got[0] * prices[g]]))
	return got[0]

## Queue a B2B bid (firm inputs, construction, government, export) for the next clear_b2b_hour (slot 2). build-mats-2:
## first = served before the bids that are not (its queued category carries BID_FIRST; a save keeps plain categories and
## lists those bids in "bqf", so a build from before this rule reads the queue as it always did).
## build-mats-3: again = asks once more, outside its usual hour, for units already asked for today: what it does not get
## is no new demand (day totals, so prices and the shortage). Carried as BID_AGAIN, saved in "bqa" like "bqf".
const BID_FIRST := 8
const BID_AGAIN := 16
func bid(buyer_acct: int, g: int, qty: int, cat: int, first: bool = false, again: bool = false) -> void:
	if g >= 0 and g < DE.G and qty > 0 and g != DE.FREIGHT:
		bq.append_array(PackedInt64Array([g, buyer_acct, qty, cat + (BID_FIRST if first else 0) + (BID_AGAIN if again else 0)]))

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
	var led = econ().ledger
	var nq := queue.size() / 4
	# Bids grouped by good, queue order kept within a good (counting sort: no per-good array copies).
	var start := F.zeros(DE.G + 1)
	for k in nq:
		start[queue[k * 4] + 1] += 1
	for g in DE.G:
		start[g + 1] += start[g]
	var pos := start.duplicate()
	var ord := PackedInt64Array()
	ord.resize(nq)
	for k in nq:
		var g: int = queue[k * 4]
		ord[pos[g]] = k * 4
		pos[g] += 1
	for g in _chain:
		var lo: int = start[g]
		var hi: int = start[g + 1]
		if hi <= lo:
			continue
		var p: int = prices[g]
		var buyers := PackedInt64Array()
		var qty := PackedInt64Array()
		var cats := PackedInt64Array()
		var rush := false                    # some of these bids go first
		var held := {}                       # I2: cash already promised by this buyer's earlier bids for g
		for k in range(lo, hi):
			var i: int = ord[k]
			# Bidders sorted by account (ties keep queue order): proportional rationing favours the lower id.
			var acct: int = queue[i + 1]
			var want: int = queue[i + 2]
			rush = rush or queue[i + 3] >= BID_FIRST
			if acct != DE.ACC_GOV and acct != DE.ACC_FOREIGN and p > 0:      # _afford with the ledger cached
				# Two bids of one buyer for one good (inputs + an expansion's materials) share its cash: each was
				# capped at the whole balance, so one clear could sell it twice what it had (I2, hostile_3 s3 h462).
				var h0: int = int(held.get(acct, 0)) if hi - lo > 1 else 0
				want = clampi((led.bal(acct) - h0) / p, 0, want)
				if hi - lo > 1:
					held[acct] = h0 + want * p
			var n := buyers.size()
			var at := n
			while at > 0 and buyers[at - 1] > acct:
				at -= 1
			if at == n:
				buyers.append(acct)
				qty.append(want)
				cats.append(queue[i + 3])
			else:
				buyers.insert(at, acct)
				qty.insert(at, want)
				cats.insert(at, queue[i + 3])
		var fq := PackedInt64Array()         # what each buyer's bid asks for ahead of the others
		var again := PackedInt64Array()      # the bids (index) that ask once more
		if rush:
			fq = F.zeros(buyers.size())
			for j in buyers.size():
				if cats[j] & BID_FIRST:
					fq[j] = qty[j]
				if cats[j] & BID_AGAIN:
					again.append(j)
				cats[j] %= BID_FIRST
		var got := clear_batch(g, buyers, qty, -1, cats, fq)
		for j in again:
			ordered_d[g] -= qty[j] - got[j]
			dcat_d[g * DE.CAT_COUNT + cats[j]] -= qty[j] - got[j]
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

## `sold` units shared out: the first bids fq pro rata, what they leave to the rest pro rata.
static func _ration(sold: int, qty: PackedInt64Array, fq: PackedInt64Array) -> PackedInt64Array:
	var f: int = F.sum(fq)
	if sold <= f:
		return F.alloc_largest_remainder(sold, fq)
	var rest := qty.duplicate()
	for i in rest.size():
		rest[i] -= fq[i]
	var got := F.alloc_largest_remainder(sold - f, rest)
	for i in got.size():
		got[i] += fq[i]
	return got

## Clear one good for a batch of buyers (ascending accounts) in category cat (or per-buyer cats when cat < 0).
## Rationing: largest remainder pro rata to qty; sellers drawn pro rata to their offers. Pays goods value only
## (checkout adds the household margin and tax). Returns units each buyer got.
func clear_batch(g: int, buyers: PackedInt64Array, qty: PackedInt64Array, cat: int, cats: PackedInt64Array = PackedInt64Array(),
		fq: PackedInt64Array = PackedInt64Array()) -> PackedInt64Array:
	var nb := buyers.size()
	var D := F.sum(qty)
	var S: int = sup_tot[g]
	var sold: int = mini(S, D)
	var got: PackedInt64Array = qty.duplicate() if sold == D else (F.alloc_largest_remainder(sold, qty) if fq.is_empty() else _ration(sold, qty, fq))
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
	var p: int = prices[g]
	var ns := q.size()
	var recv := PackedInt64Array()
	recv.resize(ns)
	for j in ns:
		q[j] -= out[j]
		recv[j] = out[j] * p
	selq[g] = q
	sup_tot[g] -= sold
	var pay := PackedInt64Array()
	pay.resize(nb)
	for i in nb:
		pay[i] = got[i] * p
	# Net the payments: buyers and sellers in account order, each posting closes one side's amount (ledger.settle).
	if cat >= 0:
		econ().ledger.settle(buyers, pay, a, recv, _CAT_TAG[cat], _CAT_CAUSE[cat])
	else:
		var tags := PackedInt64Array()
		var causes := PackedInt64Array()
		tags.resize(nb)
		causes.resize(nb)
		for i in nb:
			tags[i] = _CAT_TAG[cats[i]]
			causes[i] = _CAT_CAUSE[cats[i]]
		econ().ledger.settle(buyers, pay, a, recv, -1, -1, tags, causes)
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

# --- Daily price update (slot 9 at day end) -------------------------------------------------------------------

func update_prices_day(_d: int) -> void:
	var e = econ()
	var w_now := class_wages(e)
	var rg := _retail_g
	for g in _chain:
		sales_ema[g] = F.ema(sales_ema[g], sold_d[g], DE.SALES_EMA_BP)
		supply_ema[g] = F.ema(supply_ema[g], added_d[g], DE.SALES_EMA_BP)
		for k in DE.CAT_COUNT:
			dem_cat[g * DE.CAT_COUNT + k] = F.ema(dem_cat[g * DE.CAT_COUNT + k], dcat_d[g * DE.CAT_COUNT + k], DE.SALES_EMA_BP)
		var unmet := F.ratio_bp(ordered_d[g] - sold_d[g], ordered_d[g]) if ordered_d[g] > 0 else 0
		if DE.GOOD_SERVICE[g]:
			_expire(g)
		short_bp[g] = F.ema(short_bp[g], unmet, DE.SHORT_EMA_BP)
		# Cost anchor at today's class wages (the payroll the sector actually meets, not the base class multiples: when
		# the skilled premium widens, skilled-heavy goods cost more) and input prices (earlier in chain order, so updated).
		var lab := 0
		var mat := 0
		var si: int = _sec[g]
		if si >= 0:
			# = DE.sector_wage_at(si, w_now) / DE.units_per_worker_day(si), from the cached tables.
			var sw := 0
			for c in DE.WORK_CLS:
				sw += _mix[g * DE.WORK_CLS + c] * w_now[c] / DE.BP
			lab = sw / _upd[g]
			for j in range(_in_off[g], _in_off[g + 1]):
				mat += prices[_in_g[j]] * _in_q[j] / 1000
			ref_cost[g] = maxi(1, F.ema(ref_cost[g], lab + mat, DE.REF_COST_EMA_BP))
		elif g == DE.FREIGHT:
			lab = freight_crew_slot(w_now[0])
			mat = DE.FREIGHT_FUEL_WEAR_SLOT
			if freight_cost > 0:
				lab = mini(lab, freight_cost)
				mat = freight_cost - lab
			ref_cost[g] = maxi(DE.PRICE_MIN, F.ema(ref_cost[g], lab + mat, DE.REF_COST_EMA_BP))
		anchor_lab[g] = lab
		anchor_mat[g] = mat
		if g == DE.FREIGHT and _freight_idle():
			# No line has offered or wanted a slot yet: no trades, no quote moves. It only keeps up with its cost floor.
			prices[g] = maxi(prices[g], ref_cost[g])
			move_bp[g] = 0
		else:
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
		retail_bp = mini(DE.RETAIL_MAX_BP, retail_bp + DE.RETAIL_STEP_BP)
	elif idle_bp[rg] > DE.IDLE_OK_BP:
		retail_bp = maxi(DE.RETAIL_MIN_BP, retail_bp - DE.RETAIL_STEP_BP)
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

## Daily wage of one worker of sector si at the given class wages (= DE.sector_wage_at; kept for callers of the L2 name).
static func sector_wage_now(si: int, w: PackedInt64Array) -> int:
	return DE.sector_wage_at(si, w)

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
	var tgt := DE.COVER_TARGET_D * 100
	var glut: int = clampi((cov - tgt) * DE.BP / tgt, 0, DE.BP) if sup_tot[g] > 0 else 0
	if DE.GOOD_SERVICE[g]:
		glut = clampi((idle_bp[g] - DE.IDLE_OK_BP) * DE.BP / (DE.BP - DE.IDLE_OK_BP), 0, DE.BP)
	var t_short := F.mulbp(short_bp[g], DE.K_SHORT_BP)
	var t_glut := -F.mulbp(glut, DE.K_GLUT_BP)
	var aim: int = F.mulbp(ref_cost[g], DE.BP + DE.MIN_MARGIN_BP)
	var t_cost := F.mulbp(F.ratio_bp(aim - p, p), DE.K_COST_BP) if aim > p else 0
	var t_comp := 0
	var hi: int = F.mulbp(ref_cost[g], DE.BP + DE.COMP_MARGIN_BP)
	if p > hi and short_bp[g] < DE.COMP_SHORT_MAX_BP:
		t_comp = -F.mulbp(F.ratio_bp(p - hi, p), DE.K_COMP_BP)
	terms[g * 4] = t_short
	terms[g * 4 + 1] = t_glut
	terms[g * 4 + 2] = t_cost
	terms[g * 4 + 3] = t_comp
	var step: int = DE.MAX_STEP_BP[DE.GOOD_CHAIN[g]]
	var mv: int = clampi(t_short + t_glut + t_cost + t_comp, -step, step)
	var np: int = F.mulbp(p, DE.BP + mv)
	var lo: int = ref_cost[g] if g == DE.FREIGHT else F.mulbp(ref_cost[g], DE.GUARD_LO_BP)  # freight: a hard cost floor
	np = clampi(np, maxi(DE.PRICE_MIN, lo), maxi(DE.PRICE_MIN, F.mulbp(ref_cost[g], DE.GUARD_HI_BP)))
	mv = F.ratio_bp(np - p, p)
	move_bp[g] = mv
	if np == p:
		return
	prices[g] = np
	cause[g] = _dominant(g)
	drift_bp[g] += mv
	if absi(drift_bp[g]) >= DE.PRICE_LOG_BP:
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
	ph_head = (ph_head + 1) % DE.PH_DAYS
	ph_n = mini(ph_n + 1, DE.PH_DAYS)

## Closing price of g `days_ago` days back (0 = the latest close); clamps to the oldest kept.
func price_ago(g: int, days_ago: int) -> int:
	if ph_n == 0:
		return prices[g]
	var k: int = mini(days_ago, ph_n - 1)
	return ph[((ph_head - 1 - k + DE.PH_DAYS * 2) % DE.PH_DAYS) * DE.G + g]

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

# --- Freight (good DE.FREIGHT: line slots; round 1 = the market side only, no money moves here) ---------------------

## National freight price: mills per slot of DE.FREIGHT_SLOT crates.
func freight_price() -> int:
	return prices[DE.FREIGHT]

## Slots needed to move qty crates (41 crates = 3 slots).
static func freight_slots(qty: int) -> int:
	return (maxi(0, qty) + DE.FREIGHT_SLOT - 1) / DE.FREIGHT_SLOT

## Crew part of the cost floor per slot at labour wage w_lab (mills/day).
static func freight_crew_slot(w_lab: int) -> int:
	return w_lab * DE.FREIGHT_CREW_BP_SLOT / DE.BP

## The freight lane sets the fleet's full cost per slot (crew + fuel + wear, mills); 0 = the DE first guess.
func freight_cost_set(mills: int) -> void:
	freight_cost = clampi(mills, 0, DE.MONEY_LIMIT / 1000000)

## A line's price per slot: its own cost plus margin, never above the national price (lines may sell cheaper).
## Town lines pass margin 0. The cap (round 2) clamps the national price before this.
func freight_line_quote(unit_cost: int, margin_bp: int) -> int:
	var own: int = maxi(DE.PRICE_MIN, F.mulbp(maxi(0, unit_cost), DE.BP + maxi(0, margin_bp)))
	return mini(prices[DE.FREIGHT], own)

## A line offers today's free slots for sale (they expire at the day close like any service).
func freight_offer(seller_acct: int, slots: int) -> void:
	_consign(seller_acct, DE.FREIGHT, slots)

## A real order wanted slots (booked or not): this is the demand side; what goes unbooked is unmet demand.
func freight_want(slots: int, cat: int) -> void:
	if slots <= 0 or cat < 0 or cat >= DE.CAT_COUNT:
		return
	ordered_d[DE.FREIGHT] += slots
	dcat_d[DE.FREIGHT * DE.CAT_COUNT + cat] += slots

## Book up to slots from seller_acct's offer today. Returns slots booked (the caller moves the money).
func freight_book(seller_acct: int, slots: int, cat: int) -> int:
	var x := withdraw(seller_acct, DE.FREIGHT, slots)
	sold_d[DE.FREIGHT] += x
	if cat == DE.CAT_HOUSEHOLD:
		hh_d[DE.FREIGHT] += x
	return x

## True while freight has never been offered or wanted (and nothing today): its quote holds.
func _freight_idle() -> bool:
	var g := DE.FREIGHT
	if added_d[g] > 0 or ordered_d[g] > 0 or sales_ema[g] > 0 or supply_ema[g] > 0 or short_bp[g] > 0:
		return false
	for k in DE.CAT_COUNT:
		if dem_cat[g * DE.CAT_COUNT + k] > 0:
			return false
	return true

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
	var bids: Array = F.unpack(bq)
	var firsts: Array = []
	var agains: Array = []
	for i in range(3, bids.size(), 4):
		if int(bids[i]) & BID_FIRST:
			firsts.append(i / 4)
		if int(bids[i]) & BID_AGAIN:
			agains.append(i / 4)
		bids[i] = int(bids[i]) % BID_FIRST
	var d := {"price": F.unpack(prices), "ref_cost": F.unpack(ref_cost), "short_bp": F.unpack(short_bp),
		"sales_ema": F.unpack(sales_ema), "supply_ema": F.unpack(supply_ema), "dem_cat": F.unpack(dem_cat),
		"sold_d": F.unpack(sold_d), "ordered_d": F.unpack(ordered_d), "added_d": F.unpack(added_d),
		"hh_d": F.unpack(hh_d), "dcat_d": F.unpack(dcat_d), "sold_pd": F.unpack(sold_pd), "hh_pd": F.unpack(hh_pd),
		"val_pd": F.unpack(val_pd), "val_d": F.unpack(val_d), "drift": F.unpack(drift_bp), "cause": F.unpack(cause),
		"move": F.unpack(move_bp), "retail_bp": retail_bp, "ph": F.unpack(ph), "ph_head": ph_head, "ph_n": ph_n,
		"off": off, "bq": bids, "fl": fills, "terms": F.unpack(terms), "a_lab": F.unpack(anchor_lab),
		"a_mat": F.unpack(anchor_mat), "idle": F.unpack(idle_bp), "fc": freight_cost}
	if not firsts.is_empty():
		d["bqf"] = firsts
	if not agains.is_empty():
		d["bqa"] = agains
	return d

func from_dict(d: Dictionary) -> void:
	reset()
	# A chartered save from before freight has DE.G_V1 goods, one from before building levels DE.G_V2. Goods are
	# appended, so old ids keep their slots; only the price-history ring (rows of width G) and the new goods' own
	# entries need work. Old trips are never billed.
	var pa = d.get("price", [])
	var ow: int = (pa as Array).size() if pa is Array and (pa as Array).size() < DE.G else DE.G
	var v1: bool = ow == DE.G_V1
	load_goods = ow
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
	ph = _ph_rewidth(d.get("ph", []), ow) if ow < DE.G and ow > 0 else F.pack(d.get("ph", []), DE.PH_DAYS * DE.G)
	ph_head = int(d.get("ph_head", 0))
	ph_n = int(d.get("ph_n", 0))
	var off: Array = d.get("off", [])
	for i in range(0, off.size() - 2, 3):
		_consign(int(off[i + 1]), int(off[i]), int(off[i + 2]))
	added_d = F.pack(d.get("added_d", []), DE.G)
	bq = F.pack(d.get("bq", []))
	for k in d.get("bqf", []):
		if int(k) >= 0 and int(k) * 4 + 3 < bq.size():
			bq[int(k) * 4 + 3] += BID_FIRST
	for k in d.get("bqa", []):
		if int(k) >= 0 and int(k) * 4 + 3 < bq.size():
			bq[int(k) * 4 + 3] += BID_AGAIN
	var fills: Array = d.get("fl", [])
	for i in range(0, fills.size() - 2, 3):
		_fill(int(fills[i]), int(fills[i + 1]), int(fills[i + 2]))
	terms = F.pack(d.get("terms", []), DE.G * 4)
	anchor_lab = F.pack(d.get("a_lab", []), DE.G)
	anchor_mat = F.pack(d.get("a_mat", []), DE.G)
	idle_bp = F.pack(d.get("idle", []), DE.G)
	freight_cost = int(d.get("fc", 0))
	if v1:
		_upgrade_v1()
	if ow > 0 and ow < DE.G:
		_open_new_goods(maxi(ow, DE.G_V2))

## v0.2.4 LV-C: goods from `from` on (the building-level goods) open at their base quote with a cost anchor and empty
## counters, and every past daily close gets that quote (same as freight in _upgrade_v1).
func _open_new_goods(from: int) -> void:
	var base: PackedInt64Array = DE.base_prices()
	for g in range(from, DE.G):
		prices[g] = base[g]
		ref_cost[g] = maxi(DE.PRICE_MIN, base[g] * DE.BP / (DE.BP + DE.MARKUP_BP))
		for slot in ph_n:
			ph[((ph_head - 1 - slot + DE.PH_DAYS * 2) % DE.PH_DAYS) * DE.G + g] = base[g]

## Forward-only upgrade of a pre-freight chartered market: freight opens at its opening quote with a cost anchor and
## empty counters; every past daily close gets that quote so 7-day averages and CPI attribution stay sane.
func _upgrade_v1() -> void:
	var g := DE.FREIGHT
	var open: int = DE.base_prices()[g]
	prices[g] = open
	ref_cost[g] = maxi(DE.PRICE_MIN, open * DE.BP / (DE.BP + DE.MARKUP_BP))
	for slot in ph_n:
		ph[((ph_head - 1 - slot + DE.PH_DAYS * 2) % DE.PH_DAYS) * DE.G + g] = open

## The price ring saved with rows of width ow, rebuilt with rows of width DE.G (same head, same slots).
static func _ph_rewidth(a, ow: int) -> PackedInt64Array:
	var src := F.pack(a, DE.PH_DAYS * ow)
	var out := F.zeros(DE.PH_DAYS * DE.G)
	for slot in DE.PH_DAYS:
		for g in mini(ow, DE.G):
			out[slot * DE.G + g] = src[slot * ow + g]
	return out

func snapshot_part() -> Dictionary:
	var cover := PackedInt64Array()
	cover.resize(DE.G)
	for g in DE.G:
		cover[g] = _cover(g)
	return {"ids": DE.GOOD_IDS, "names": DE.GOOD_NAMES, "price": prices.duplicate(), "short_bp": short_bp.duplicate(),
		"ref_cost": ref_cost.duplicate(), "supply": sup_tot.duplicate(), "sales_ema": sales_ema.duplicate(),
		"cover_x100": cover, "cause": cause.duplicate(), "move_bp": move_bp.duplicate(), "retail_bp": retail_bp,
		"sales_tax_bp": sales_tax_bp()}
