extends RefCounted
## The AI civilisations' money and companies (lane civs-d1). Stateless: every number it keeps lives in fx.gd (the
## currency's row) and exchange.gd (`foreign`, one row per company), so it is saved and hashed there, and only once
## the exchange is open and a civilisation has been met. econ.gd calls day() + quotes() at day end, quarter() at
## quarter end, inside the acting player's tick (sim.trade = that player's, so each player sees the civs THEY met).
##
## Everything follows civs.macro(id), the civ's real day:
##   currency   price level = its food and goods prices (hunger makes its money buy less); policy rate = up while its
##              output grows, down while it shrinks or its people are restless. fx.gd turns both into the rate.
##   companies  Farms = its harvest, Crafts = its goods (iron age), Trading House = both plus a slice of its wealth
##              (early industry). A day's profit = today's output less the usual costs, so a falling harvest is a loss.
## Trades happen at the day's quotes: the worse, for the player, of today's price and where it is heading (same for
## the rate), less a fee. A price moves at most PX_STEP_BP and a rate 1 % a day, dividends are at most 1 % a quarter,
## and the fees cost FEE_BP twice: buying and selling again cannot make money out of nothing.

const DE = preload("res://sim/econ/defs_econ.gd")
const F = preload("res://sim/econ/fixed.gd")
const BASE := 1 << 30              # = Exchange.FOREIGN_BASE

# --- tunables
const LEVEL_FOOD := 70             # price level = 70 x food price + 10 x goods price (10000 at normal prices)
const LEVEL_GOODS := 10
const LEVEL_DAMP := 3              # only a third of a price swing reaches the money (half the goods never travel)
const LEVEL_K_BP := 800            # the level's daily EMA
const FAST_K_BP := 2500            # output averages: about 4 and 24 days
const SLOW_K_BP := 417
const POL_BASE_BP := 400           # policy rate of a steady civilisation
const POL_MAX_BP := 1000           # growth moves it at most this much either way
const POL_STAB := 20               # bp per point of stability under 50

const COST_FEE_BP := 200           # fee on each buy and each sell
const PX_STEP_BP := 150            # a price moves at most 1.5 % a day
const PX_FLOOR := 100              # their mills: below this one mill would be more than a day's step
const PX_LIST := 2000              # shares are cut so that one costs about 2 coins at the listing
const SHARES_MIN := 800
const SHARES_LOT := 400            # share counts are multiples of this: a quarter of a company is whole hundreds
const HIST_D := 24                 # daily closes kept for the chart
const AVG_K_BP := 417
const MARGIN_BP := 2000            # profit margin with happy people; half of it with none
const RET_BP := 1000               # yearly return investors ask, + RET_STAB per missing point of stability
const RET_STAB := 8
const PAYOUT_BP := 4000            # share of a quarter's profit paid out
const DIV_MAX_BP := 100            # a quarter's dividend, at most, of the price

const NAMES := ["%s Farms", "%s Crafts", "%s Trading House"]
const LETTERS := ["F", "C", "T"]
const KINDS := ["farm", "workshop", "shop"]
const SLOT_TECH := [0, 2, 4]       # tech tier that brings each company

static func key(cid: int) -> String:
	return "civ:%d" % cid

## The AI civs the acting player has met, ascending ([] in test hosts without civs).
static func _met(e) -> Array:
	var out: Array = []
	if e.sim == null:
		return out
	var cv = e.sim.get("civs")
	var tr = e.sim.get("trade")
	if cv == null or tr == null or not (cv is Object) or not cv.has_method("macro"):
		return out
	for id in tr.met_ids():
		if cv.civs.has(id):
			out.append(int(id))
	return out

static func day(e, _d: int) -> void:
	if not e.exchange.is_open:
		return
	for cid in _met(e):
		day_civ(e, cid, e.sim.civs.macro(cid), e.sim.civs.seed, e.sim.civs.civ_ids())

## One met civ's day. `m` = civs.macro(cid); the world seed and all civ ids name its currency.
static func day_civ(e, cid: int, m: Dictionary, world_seed: int, all_ids: Array) -> void:
	if m.is_empty():
		return
	var fx = e.fx
	var i: int = fx.ids.find(key(cid))
	var fresh := i < 0
	if fresh:
		if not m.alive:
			return                             # met only as ruins: no money, no companies
		var nm: Array = e.currency.civ_money(world_seed, all_ids, cid)
		if nm.is_empty() or fx.register(key(cid), nm[0], nm[1], DE.BP, DE.BP, POL_BASE_BP, 0) != "":
			return
		i = fx.ids.find(key(cid))
		fx.owner[i] = String(m.name)
	elif fx.dead[i] == 1:
		return
	if not m.alive:
		_fall(e, cid, i)
		return
	_currency(fx, i, m, fresh)
	_companies(e, cid, m, fresh)

static func _currency(fx, i: int, m: Dictionary, fresh: bool) -> void:
	var out: int = m.food_out + m.goods_out * 3
	fx.fast[i] = out if fresh else F.ema(fx.fast[i], out, FAST_K_BP)
	fx.slow[i] = out if fresh else F.ema(fx.slow[i], out, SLOW_K_BP)
	var lvl: int = DE.BP + (LEVEL_FOOD * m.food_price + LEVEL_GOODS * m.goods_price - DE.BP) / LEVEL_DAMP
	var grow := clampi(F.ratio_bp(fx.fast[i] - fx.slow[i], maxi(1, fx.slow[i])) / 2, -POL_MAX_BP, POL_MAX_BP)
	var pol := POL_BASE_BP + grow - maxi(0, 50 - int(m.stab)) * POL_STAB
	fx.set_macro(fx.ids[i], F.ema(fx.cpi_them[i], lvl, LEVEL_K_BP), pol, 0)

## A company's output today, in their mills.
static func _output(slot: int, m: Dictionary) -> int:
	match slot:
		0:
			return m.food_out
		1:
			return m.goods_out * 3
	return (m.food_out + m.goods_out * 3) / 4 + m.wealth / 25

static func _margin(stab: int) -> int:
	return MARGIN_BP * (100 + stab) / 200

## What the whole company is worth: a year's normal profit over the return investors ask.
static func _worth(avg: int, stab: int) -> int:
	return F.muldiv(F.mulbp(avg, _margin(stab)) * DE.YEAR_DAYS, DE.BP, RET_BP + (100 - stab) * RET_STAB)

static func _companies(e, cid: int, m: Dictionary, fresh: bool) -> void:
	var ex = e.exchange
	var stab := clampi(int(m.stab), 0, 100)
	var added := 0
	var last := -1
	for slot in NAMES.size():
		var fid := BASE + cid * 4 + slot
		var row: Dictionary = ex.foreign_row(fid)
		var out := maxi(0, _output(slot, m))
		if row.is_empty():
			if int(m.tech) < int(SLOT_TECH[slot]) or out <= 0:
				continue
			ex.foreign.append(_list(e, cid, fid, slot, String(m.name), out, stab))
			added += 1
			last = fid
			continue
		row["qp"] = int(row.qp) + out - F.mulbp(int(row.avg), DE.BP - _margin(stab))
		row["avg"] = F.ema(int(row.avg), out, AVG_K_BP)
		row["fair"] = maxi(PX_FLOOR, _worth(int(row.avg), stab) / int(row.shares))
		var old := int(row.price)
		row["price"] = F.step_toward(old, int(row.fair), PX_STEP_BP)
		row["chg_bp"] = F.divr((int(row.price) - old) * DE.BP, old)
	if added > 0:
		e.news.log(DE.NewsKind.LISTING, last, DE.Cause.TRADE, 0, added, 0 if fresh else 1)

static func _list(e, cid: int, fid: int, slot: int, civ: String, out: int, stab: int) -> Dictionary:
	var w := _worth(out, stab)
	var n := maxi(SHARES_MIN, (w / PX_LIST + SHARES_LOT - 1) / SHARES_LOT * SHARES_LOT)
	var p := maxi(PX_FLOOR, w / n)
	return {"civ": key(cid), "cur": key(cid), "sym": _sym(e, civ, slot), "name": NAMES[slot] % civ, "sector": _sector(KINDS[slot]),
		"price": p, "shares": n, "chg_bp": 0, "gov_shares": 0, "fid": fid, "owner": civ, "avg": out, "fair": p,
		"qp": 0, "lq": 0, "dv": 0, "ask": 0, "bid": 0, "hist": []}

static func _sector(kind: String) -> int:
	for i in DE.SECTORS.size():
		if String(DE.SECTORS[i].kind) == kind:
			return i
	return 0

## Ticker symbol: the civ's three letters + F, C or T; a digit more when that is taken.
static func _sym(e, civ: String, slot: int) -> String:
	var s: String = e.currency._symbol(civ) + String(LETTERS[slot])
	var out := s
	var k := 2
	while e.exchange.sym.has(out) or e.exchange.foreign.any(func(r): return r.sym == out):
		out = s + str(k)
		k += 1
	return out

## The civilisation fell: its money stops trading, its companies are gone with every share in them.
static func _fall(e, cid: int, i: int) -> void:
	e.fx.dead[i] = 1
	var n := 0
	var lost := 0
	var first := -1
	for row in e.exchange.foreign:
		if String(row.get("civ", "")) != key(cid):
			continue
		n += 1
		lost += int(row.gov_shares)
		first = int(row.fid) if first < 0 else first
		row["gone"] = 1
		for k in ["price", "fair", "ask", "bid", "gov_shares", "dv"]:
			row[k] = 0
		row["chg_bp"] = -DE.BP
	if n > 0:
		e.news.log(DE.NewsKind.FIRM_BANKRUPT, first, DE.Cause.NONE, 0, n, lost)

## After fx.day: today's quotes in our mills, used unchanged by every trade until tomorrow's.
static func quotes(e) -> void:
	var fx = e.fx
	for row in e.exchange.foreign:
		if not row.has("fid") or int(row.get("gone", 0)) == 1:
			continue
		var i: int = fx.ids.find(String(row.cur))
		if i < 0:
			continue
		var r: int = fx.rate[i]
		var t: int = fx.target_bp(i)
		var hi := maxi(int(row.price), int(row.fair)) * maxi(r, t)
		var lo := mini(int(row.price), int(row.fair)) * mini(r, t)
		var hs: Array = row.hist               # closes in our mills, oldest first
		hs.append(F.muldiv(int(row.price), r, DE.BP))
		if hs.size() > HIST_D:
			hs.pop_front()
		row["ask"] = maxi(1, (hi * (DE.BP + COST_FEE_BP) + DE.BP * DE.BP - 1) / (DE.BP * DE.BP))
		row["bid"] = lo * (DE.BP - COST_FEE_BP) / (DE.BP * DE.BP)
	e.exchange._snap_ok = false

## Quarter end: a profitable quarter pays a dividend on the state's shares, a losing one pays nothing.
static func quarter(e) -> void:
	for row in e.exchange.foreign:
		if not row.has("fid") or int(row.get("gone", 0)) == 1:
			continue
		var q := int(row.qp)
		var dv := 0
		if q > 0:
			dv = mini(F.mulbp(q, PAYOUT_BP) / int(row.shares), int(row.price) * DIV_MAX_BP / DE.BP)
		row["lq"] = q
		row["qp"] = 0
		row["dv"] = dv
		var pay: int = dv * int(row.gov_shares) * e.fx.rate_bp(String(row.cur)) / DE.BP
		if pay > 0:
			e.ledger.transfer(e.fx.account(String(row.cur)), DE.ACC_GOV, pay, DE.Tag.DIVIDEND, DE.Cause.EARNINGS)
	e.exchange._snap_ok = false
