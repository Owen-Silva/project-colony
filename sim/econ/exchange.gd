extends "res://sim/econ/econ_module.gd"
## L5 (finance) owns this file. The stock exchange (model 9, DESIGN "Stock market"): it opens by itself once the
## economy is big enough, lists profitable firms (IPOs raise real capital from the owners), prices every listed
## firm daily from its fundamentals and a cause-built sentiment, lets the government buy and sell shares (control at
## 50 % unlocks directives), delists bankrupt firms, and keeps an index, a ticker and charts for the UI.
## Integers only, no RNG: every price move is a sum of named causes (EARNINGS, RATE, DEMAND, CREDIT, SENTIMENT,
## BANKRUPTCY, PLAYER) and each is traceable (explain_move, why_index, STOCK_MOVE news).
##
## Valuation (per firm, mills; "H-model" two-stage Gordon, Fuller & Hsia 1984):
##   E     = (1 - RUNRATE) x profit of the last 4 quarters + RUNRATE x 4 x the last quarter      (earnings base)
##   g     = EMA of revenue growth (last 2 quarters vs the 2 before, annualised), clamped G_MIN..G_MAX
##   r     = bank.loan_rate_bp(firm) + ERP                                                         (discount rate)
##   V     = max(E x (1 + gT + H x (g - gT)) / max(R_GAP, r - gT), BOOK_FLOOR x book equity) + IPO cash
## Sentiment S (bp of V), each part with its cause:
##   EARNINGS  : earnings surprise vs the PRICE-IMPLIED path (the growth today's price assumes), decays daily
##   SENTIMENT : momentum = MOM x EMA(stock's daily return) + IMOM x EMA(index daily return)
##   DEMAND    : GDP growth vs normal and unemployment vs its slow trend      (market-wide, EMA)
##   CREDIT    : bank credit conditions                                       (market-wide, EMA)
##   RATE      : inflation above INFL_OK (rate hikes ahead), plus the rate inside V
##   BANKRUPTCY: share of firms failing in the last year                      (market-wide, EMA)
##   PLAYER    : the government's own trades (temporary price impact)
## Schedule: every listed stock trades once a day, at its own hour: hour(h) prices the next 1/SPREAD_H of the
## listed firms (and does 1/SPREAD_H of the firm slice) with yesterday's market mood; day(d) prices whatever the
## hours did not (all of them when hour() is never called), then closes the day (index, why, STOCK_MOVE news) and
## sets the mood for tomorrow. Earnings reported at a quarter's end reach the prices the next day.
## Price: target T = V x (1 + S) (S clamped S_MIN..S_MAX); each day the price closes ADJ of the gap to T, at most
## +-DAY_CAP (circuit breaker). Momentum feeding S is the positive loop that overshoots (bubbles); a run-up raises the
## growth the price implies, so the next ordinary quarter is a MISS against it, and the earnings term, then
## momentum, turn negative: the burst (crashes come from misses, rate hikes, credit tightening, recessions and
## bankruptcy waves, all logged). The gap to T is tracked per cause ("buckets": every change of V or S is added to
## its cause's bucket; each day's move is taken from the buckets in proportion), so explain_move and why_index state
## exactly which causes moved a price and by how much.
##
## Ownership: shares of a listed firm are held by the government (gov_sh) and the owners' pool (ACC_HH + OWN, all
## the rest). firms.gov_stake(fid) = gov_sh / shares is kept in sync (L3 splits dividends by it). Money: IPO new
## shares HH+OWN -> firm (EQUITY_IN); government trades GOV <-> HH+OWN (SHARE_TRADE). Delisting moves no money.

const Stats = preload("res://sim/econ/stats.gd")
const Firms = preload("res://sim/econ/firms.gd")
const News = preload("res://sim/econ/news.gd")

# --- tunables (move to defs_econ)
# Opening (model 9.1)
const OPEN_MIN_YEARS := 2           # years since the charter
const OPEN_MIN_POP := 1500          # citizens: 3/4 of the ~2000 reference town (2000 itself was a knife edge:
                                    # a town chartered at 2000 that dips a few dozen never got an exchange)
const OPEN_MIN_FIRMS := 15          # private operating firms (gov stake < control)
const OPEN_MIN_ELIGIBLE := 3        # firms that pass the listing rules
const OPEN_GDP_BP := 5000           # yearly GDP >= this share of a year of tier 1-3 needs for everyone
# Listing (model 9.2)
const LIST_AGE_D := 24              # firm age, days (2 years)
const LIST_PROFIT_Q := 4            # profitable closed quarters in a row
const LIST_MIN_WAGE_DAYS := 300     # book equity >= this many labour-class wage-days
const LIST_MAX_Q := 4               # IPOs per quarter (largest book equity first)
const MAX_LISTED := 48               # CPU guard: the most firms the exchange prices
const PAR := 10000                  # mills of book equity per existing share at the IPO
const IPO_MIN_SHARES := 1000
const IPO_MAX_SHARES := 100000000
const IPO_NEW_BP := 1000            # new shares issued = 10 % of the existing ones (the primary raise)
const IPO_DISC_BP := 1000           # IPO priced 10 % under fundamental value
const IPO_OWN_MAX_BP := 2000        # an IPO takes at most 20 % of the owners' deposits
# Valuation
const ERP_BP := 400                 # equity risk premium over the firm's loan rate
const TERM_G_BP := 200              # long-run growth after the high-growth phase
const H_YEARS := 2                  # half-life of the high-growth phase, years
const R_GAP_BP := 300               # r - gT never below this (caps the multiple)
const G_MIN_BP := -2000
const G_MAX_BP := 3000
const G_EMA_BP := 5000              # growth EMA per quarter
const RUNRATE_BP := 5000            # weight of the latest quarter x 4 in the earnings base
const BOOK_FLOOR_BP := 7000         # value never under 70 % of book equity
const RAISED_KEEP_BP := 9800        # IPO cash counts in value, fading 2 %/day as it turns into capex
# Price dynamics
const ADJ_BP := 2500                # daily share of the gap to the target closed
const DAY_CAP_BP := 800             # circuit breaker, +-8 %/day
const PX_MIN := 10                  # mills/share
const S_MIN_BP := -6000
const S_MAX_BP := 15000
const MOM_K_BP := 2500              # momentum EMA of daily returns (stock and index)
const MOM_MULT := 2                 # sentiment bp per bp/day of the stock's momentum
const IMOM_MULT := 2                # ... of the index's momentum
const NET_BP := 2000                # opposing pressures cancel 20 %/day (keeps the buckets honest)
# Earnings reports
const K_SURP_BP := 7500             # sentiment per unit of earnings surprise
const SURP_CAP_BP := 6000
const S_EARN_MAX := 4000
const EARN_KEEP_BP := 9000          # surprise sentiment fades 10 %/day
# Market-wide macro sentiment (targets; each part EMA'd daily by MACRO_K)
const MACRO_K_BP := 3300
const K_GDP_BP := 15000
const GDP_NORM_BP := 300
const K_U_BP := 20000
const U_REF_K_BP := 500             # unemployment's slow trend (EMA per day)
const K_CRED_BP := 3000
const K_INFL_BP := 10000
const INFL_OK_BP := 400
const K_BK_BP := 10000
const M_MAX_BP := 2500
# Government trades
const DEPTH_BP := 10000             # market depth = 100 % of the firm's market value
const IMPACT_MAX_BP := 5000
const TRADE_KEEP_BP := 7900         # trade impact fades over ~10 days
const CONTROL_BP := 5000
const STAKE_MARKS := [1000, 2500, 5000]
const JOBS_MAX := 100000
# Output
const MOVE_NEWS_BP := 600           # STOCK_MOVE news for daily moves >= 6 %
const MOVE_NEWS_MAX := 3            # ... the largest 3 a day
const HIST_D := 96                  # daily closes kept per stock and for the index (8 years)
const TICKER_N := 48
const WHY_DAYS := 3                 # why_index window (one quarter)
# CPU (contract 4: no slot carries a whole day's work)
const SPREAD_H := 23                # hours 0..22 carry the day's per-firm and per-stock work, (k + 1) / 23 of it done
                                    # by hour k; the day end (slot 11 of hour 23) does the rest
const SPREAD_EVERY := 1             # work every n-th of those hours (bigger batches, fewer cold starts)

const Q_PER_YEAR := DE.YEAR_DAYS / DE.QUARTER_DAYS

# Cause buckets.
const B_EARN := 0
const B_RATE := 1
const B_GROW := 2
const B_CRED := 3
const B_SENT := 4
const B_BANK := 5
const B_GOV := 6
const K := 7
const B_IDS := ["earnings", "rate", "demand", "credit", "sentiment", "bankruptcy", "government"]

# Firm-tracking flags.
const FL_ALIVE := 1
const FL_PRIV := 2
const FL_ELIG := 4

# Ticker record kinds.
const TK_MOVE := 0
const TK_LIST := 1
const TK_BUY := 2
const TK_SELL := 3
const TK_DELIST := 4
const TK_IDS := ["move", "listing", "gov_buy", "gov_sell", "delisted"]
const TF := 6                       # [day, fid, price, chg_bp, cause, kind]
const QH := 8                       # per listed stock: profit of the last 4 closed quarters, then revenue

## Stage-6 plug (data shape only; empty at stage 4): other civilisations' listed companies, quoted in their currency.
## Row: {"civ": String, "cur": String (fx id), "sym": String, "name": String, "sector": int (DE.SECTORS index),
##       "price": int (their mills/share), "shares": int, "chg_bp": int, "gov_shares": int}
## Their prices come from the civilisation's macro-lite (sector growth, their rate) with these same formulas; the UI
## shows them converted with fx.rate_bp(cur); buying settles through ACC_FX + k (stage 6).
## Stage 6 (civ_money.gd) adds: fid (FOREIGN_BASE + civ id * 4 + slot), owner (the civ's name), avg (daily output value),
## fair (their mills/share), qp / lq (profit this quarter so far / last quarter), dv (last dividend, mills/share),
## ask / bid (today's quotes, OUR mills), hist (daily closes, OUR mills), gone (1 = the civilisation fell).
const FOREIGN_BASE := 1 << 30      # fids of companies abroad: far above any firm, inside the commands' range
const FOREIGN_CAP_BP := 2500       # the most of one company abroad a colony may own
var foreign: Array = []

# Saved market state.
var is_open := false
var open_d := -1
var last_d := -1
var idx := DE.INDEX_BASE
var idx_chg := 0                    # bp, last priced day
var cap_base := 0                   # index divisor: idx = cap x INDEX_BASE / cap_base
var imom := 0                       # index momentum, bp/day
var u_ref := 0                      # unemployment's slow trend
var mac := PackedInt64Array()       # K: market-wide sentiment parts (GROW, CRED, RATE, BANK used)
var why_r := PackedInt64Array()     # WHY_DAYS * K index points by cause, slot = day % WHY_DAYS
var ihist := PackedInt64Array()     # HIST_D index closes, slot = day % HIST_D
var ihist_n := 0
var tick := PackedInt64Array()      # TICKER_N * TF ring
var tick_sym: Array = []            # symbol at the time of each ticker record
var t_head := 0
var t_n := 0
var req: Array = []                 # listing requests [fid, serial] (privatised firms)
# Intra-day progress (saved, so a save between two hours resumes the same day).
var cur_d := -1                     # the day the progress below belongs to
var shut_d := -1                    # the last day day() closed
var scur := 0                       # slice cursor: the next fid to visit today (fid % QUARTER_DAYS == day % QUARTER_DAYS)
var pn := 0                         # stocks priced today
var dacc := PackedInt64Array()      # today's priced stocks: K moves by cause, their previous-close cap, the previous-
                                    # close cap of the stocks delisted today (K + 2)
var dmov := PackedInt64Array()      # today's largest movers (MOVE_NEWS_MAX x [abs chg bp, fid, previous close])
var q_rep := -1                     # the last closed quarter (its reports are due)

# Saved per-fid state (index = fid, size nn).
var nn := 0
var fser := PackedInt64Array()      # serial last seen (-2 = never seen)
var fborn := PackedInt64Array()     # day first seen
var fflag := PackedInt64Array()     # FL_* from the last slice visit
var fprof := PackedInt64Array()     # profitable closed quarters in a row (capped at LIST_PROFIT_Q)
var feq := PackedInt64Array()       # book equity at the last visit (eligible firms; ranks the IPO queue)
var lst := PackedInt64Array()       # 1 = listed
var sym: Array = []                 # ticker symbol ("" when not listed)
# Stock fields (listed fids only; zeroed at delisting).
var ser := PackedInt64Array()       # serial at listing
var sh := PackedInt64Array()        # shares outstanding
var gsh := PackedInt64Array()       # government shares
var px := PackedInt64Array()        # price, mills/share
var pxc := PackedInt64Array()       # previous close
var capp := PackedInt64Array()      # market value at the previous close
var vprev := PackedInt64Array()     # V at the last step
var vearn := PackedInt64Array()     # earnings value (H-model, no book share, no IPO cash) at the last step
var bookv := PackedInt64Array()     # BOOK_FLOOR x book equity at the last report
var stot := PackedInt64Array()      # total sentiment S at the last step, bp
var rep := PackedInt64Array()       # 1 = an earnings report since the last step
var rprev := PackedInt64Array()     # r at the last step
var gprev := PackedInt64Array()     # g at the last step
var e_ttm := PackedInt64Array()     # profit, last 4 closed quarters
var e_q := PackedInt64Array()       # profit, last closed quarter
var gema := PackedInt64Array()      # revenue growth EMA, bp/yr
var raised := PackedInt64Array()    # IPO cash still counted in V
var mom := PackedInt64Array()       # momentum, bp/day
var searn := PackedInt64Array()     # earnings-surprise sentiment, bp
var strade := PackedInt64Array()    # government-trade impact, bp
var stk := PackedInt64Array()       # firms.gov_stake as last read (spots outside changes: nationalisation)
var lday := PackedInt64Array()      # listing day
var pend := PackedInt64Array()      # value moved by government trades since the last close (mills)
var chg := PackedInt64Array()       # last daily change, bp
var surp := PackedInt64Array()      # last earnings surprise, bp
var pday := PackedInt64Array()      # the day the stock was last priced
var rqs := PackedInt64Array()       # the last quarter it reported
var dvq := PackedInt64Array()       # dividends paid at the firm's last quarter review (mills; firms.note -> note_dividend)
var dvn := PackedInt64Array()       # quarter reviews seen since listing, capped at 4 (0 = no dividend record yet)
var bk := PackedInt64Array()        # fid * K: gap to the target by cause (mills of market value)
var sp := PackedInt64Array()        # fid * K: sentiment parts at the last step, bp
var lr := PackedInt64Array()        # fid * K: the last day's move by cause (mills of market value)
var hist := PackedInt64Array()      # fid * HIST_D: closes, slot = day % HIST_D
var qh := PackedInt64Array()        # fid * QH: closed quarters, newest first: profit x4 then revenue x4

const _FID_ARR := ["fser", "fborn", "fflag", "fprof", "feq", "lst"]
const _STOCK := ["ser", "sh", "gsh", "px", "pxc", "capp", "vprev", "vearn", "bookv", "stot", "rep", "rprev", "gprev",
	"e_ttm", "e_q", "gema", "raised", "mom", "searn", "strade", "stk", "lday", "pend", "chg", "surp", "pday", "rqs",
	"dvq", "dvn"]                       # new fields go last: older saves' rows lack them (they load as 0)

# Derived (never saved).
var _ids := PackedInt32Array()      # listed fids, ascending
var _pcur := 0                      # pricing cursor into _ids today (a hint: pday decides)
var n_alive := 0
var n_priv := 0
var n_elig := 0
var _s := PackedInt64Array()        # scratch K
var _snap := {}
var _snap_ok := false
var _hcache := {}                   # fid -> _hist(fid) for _hcache_d (the snapshot's per-stock charts)
var _hcache_d := -1

func reset() -> void:
	foreign = []
	is_open = false
	open_d = -1
	last_d = -1
	idx = DE.INDEX_BASE
	idx_chg = 0
	cap_base = 0
	imom = 0
	u_ref = 0
	mac = F.zeros(K)
	why_r = F.zeros(WHY_DAYS * K)
	ihist = F.zeros(HIST_D)
	ihist_n = 0
	tick = F.zeros(TICKER_N * TF)
	tick_sym = []
	tick_sym.resize(TICKER_N)
	tick_sym.fill("")
	t_head = 0
	t_n = 0
	req = []
	cur_d = -1
	shut_d = -1
	scur = 0
	pn = 0
	dacc = F.zeros(K + 2)
	dmov = PackedInt64Array()
	q_rep = -1
	_pcur = 0
	nn = 0
	for f in _FID_ARR + _STOCK:
		set(f, PackedInt64Array())
	bk = PackedInt64Array()
	sp = PackedInt64Array()
	lr = PackedInt64Array()
	hist = PackedInt64Array()
	qh = PackedInt64Array()
	sym = []
	_ids = PackedInt32Array()
	n_alive = 0
	n_priv = 0
	n_elig = 0
	_s = F.zeros(K)
	_snap_ok = false
	_hcache = {}
	_hcache_d = -1

func _grow(need: int) -> void:
	if need <= nn:
		return
	var cap := maxi(need, maxi(DE.FIRMS_CAP_START, nn * 2))
	for f in _FID_ARR + _STOCK:
		var a: PackedInt64Array = get(f)
		a.resize(cap)
		for i in range(nn, cap):
			a[i] = 0
		set(f, a)
	for i in range(nn, cap):
		fser[i] = -2
	for pair in [["bk", K], ["sp", K], ["lr", K], ["hist", HIST_D], ["qh", QH]]:
		var a: PackedInt64Array = get(pair[0])
		a.resize(cap * int(pair[1]))
		for i in range(nn * int(pair[1]), cap * int(pair[1])):
			a[i] = 0
		set(pair[0], a)
	sym.resize(cap)
	for i in range(nn, cap):
		sym[i] = ""
	nn = cap

# --- Public read API -----------------------------------------------------------------------------------------

func open() -> bool:
	return is_open

func listed(fid: int) -> bool:
	return fid >= 0 and fid < nn and lst[fid] == 1

## Share price, mills per share (0 = not listed).
func share_price(fid: int) -> int:
	return px[fid] if listed(fid) else 0

## Listed fids, ascending.
func listed_ids() -> PackedInt32Array:
	return _ids.duplicate()

## Stock index, base DE.INDEX_BASE (L2's stats reads it every hour).
func index() -> int:
	return idx if is_open else DE.INDEX_BASE

## Market-wide sentiment now, bp (macro parts + index momentum).
func sentiment_bp() -> int:
	var s := IMOM_MULT * imom
	for k in K:
		s += mac[k]
	return s

## Government stake in a listed firm, bp (from its shares); other firms: firms.gov_stake.
func stake_bp(fid: int) -> int:
	if listed(fid):
		return gsh[fid] * DE.BP / maxi(1, sh[fid])
	var e = econ()
	return e.firms.gov_stake(fid) if fid >= 0 and fid < e.firms.n else 0

## {fid, sym, name, price, chg_bp, shares, cap, gov_pct (bp), control, fair (V per share), eps (ttm per share),
## pe_x10, prev (last close), div_bp (yearly yield; -1 before the first quarter review), surprise_bp, listed_day,
## hist[] (daily closes, oldest first), why[]} of a listed firm; {} if not listed.
func stock(fid: int) -> Dictionary:
	if not listed(fid):
		return {}
	var e = econ()
	var s := sh[fid]
	var eps := e_ttm[fid] / maxi(1, s)
	return {"fid": fid, "sym": sym[fid], "name": e.firms.name_of(fid), "price": px[fid], "chg_bp": chg[fid],
		"shares": s, "cap": px[fid] * s, "gov_pct": stake_bp(fid), "control": stake_bp(fid) >= CONTROL_BP,
		"fair": vprev[fid] / maxi(1, s), "eps": eps, "pe_x10": px[fid] * 10 / eps if eps > 0 else 0,
		"prev": pxc[fid], "div_bp": div_bp(fid), "surprise_bp": surp[fid], "listed_day": lday[fid], "hist": _hist(fid),
		"why": explain_move(fid)}

## A listed firm's dividend at its quarter review (amt mills, 0 = none paid). Called by firms for every reviewed firm.
func note_dividend(fid: int, amt: int) -> void:
	if not listed(fid):
		return
	dvq[fid] = maxi(0, amt)
	dvn[fid] = mini(4, dvn[fid] + 1)
	_snap_ok = false

## Dividend yield, bp per year: the last quarter's dividend x 4 / market value; -1 before the first review.
func div_bp(fid: int) -> int:
	if not listed(fid) or dvn[fid] <= 0:
		return -1
	return F.muldiv(dvq[fid] * 4, DE.BP, maxi(1, px[fid] * sh[fid]))

func _hist(fid: int) -> Array:
	var out: Array = []
	var pts := mini(HIST_D, last_d - lday[fid] + 1)
	for i in maxi(0, pts):
		out.append(hist[fid * HIST_D + (last_d - pts + 1 + i) % HIST_D])
	return out

## Top causes of the stock's latest daily move: [{cause, pct_bp, evidence{value = bp of the price, numbers}}], top 3.
func explain_move(fid: int) -> Array:
	if not listed(fid):
		return []
	var items: Array = []
	var base := maxi(1, capp[fid])
	for k in K:
		var v := lr[fid * K + k]
		if v != 0:
			_merge(items, _cause(k, v), F.ratio_bp(v, base) if v > 0 else -F.ratio_bp(-v, base), _evidence(k, fid))
	return Stats.rank(items)

## Why the index moved over the last WHY_DAYS days: [{cause, pct_bp, evidence{value = index points}}], top 3.
func why_index() -> Array:
	if not is_open:
		return []
	var items: Array = []
	for k in K:
		var v := 0
		for s in WHY_DAYS:
			v += why_r[s * K + k]
		if v != 0:
			_merge(items, _cause(k, v), v, {"bucket": B_IDS[k], "index": idx, "days": WHY_DAYS})
	return Stats.rank(items)

func _merge(items: Array, cause: int, v: int, ev: Dictionary) -> void:
	for it in items:
		if int(it[0]) == cause:
			it[1] = int(it[1]) + v
			return
	items.append([cause, v, ev])

## Cause of a bucket's move (sign picks the direction for demand and credit).
static func _cause(k: int, v: int) -> int:
	match k:
		B_EARN:
			return DE.Cause.EARNINGS
		B_RATE:
			return DE.Cause.RATE
		B_GROW:
			return DE.Cause.DEMAND_UP if v >= 0 else DE.Cause.DEMAND_DOWN
		B_CRED:
			return DE.Cause.CREDIT_EASY if v >= 0 else DE.Cause.CREDIT_TIGHT
		B_SENT:
			var cs: int = int(DE.Cause.get("SENTIMENT", -1))
			if cs >= 0:
				return cs
			return DE.Cause.DEMAND_UP if v >= 0 else DE.Cause.DEMAND_DOWN
		B_BANK:
			return DE.Cause.BANKRUPTCY
	return DE.Cause.PLAYER

func _evidence(k: int, fid: int) -> Dictionary:
	var e = econ()
	match k:
		B_EARN:
			return {"bucket": "earnings", "profit_q": e_q[fid], "profit_ttm": e_ttm[fid], "surprise_bp": surp[fid]}
		B_RATE:
			return {"bucket": "rate", "discount_bp": rprev[fid], "policy_bp": e.bank.rate_bp(),
				"infl_bp": e.indicator(DE.Ind.INFL_BP)}
		B_GROW:
			return {"bucket": "demand", "growth_bp": gema[fid], "gdp_growth_bp": e.indicator(DE.Ind.GDP_GROWTH_BP),
				"u_bp": e.indicator(DE.Ind.U_BP)}
		B_CRED:
			return {"bucket": "credit", "credit_bp": e.bank.credit_cond_bp()}
		B_SENT:
			return {"bucket": "sentiment", "momentum_bp": mom[fid], "index_momentum_bp": imom}
		B_BANK:
			return {"bucket": "bankruptcy", "bankrupt_y": e.indicator(DE.Ind.BANKRUPT_Y), "firms": n_alive}
	return {"bucket": "government", "gov_bp": stake_bp(fid)}

# --- Day / quarter hooks ---------------------------------------------------------------------------------------

## Slot 12 every hour (interim caller: news.scan_hour): hours 0..SPREAD_H-1 each take the next 1/SPREAD_H of the
## firm slice and of the listed stocks (poll + price). Optional: day(d) does whatever the hours did not.
func hour(h: int) -> void:
	var d := h / DE.HOURS_PER_DAY
	var k := h % DE.HOURS_PER_DAY
	if d <= shut_d or k >= SPREAD_H or k % SPREAD_EVERY != SPREAD_EVERY - 1:
		return
	var e = econ()
	_begin(d)
	_slice_to(e, d, e.firms.n * (k + 1) / SPREAD_H)
	if is_open:
		_price_to(e, d, (_ids.size() * (k + 1) + SPREAD_H - 1) / SPREAD_H)

## Day end (after bank and government): the rest of today's firm slice and prices, the day's close (index, why,
## STOCK_MOVE news), then the market mood for tomorrow. On a quarter's last day the earnings come after (quarter()).
func day(d: int) -> void:
	var e = econ()
	_begin(d)
	_slice_to(e, d, e.firms.n)
	if is_open:
		_price_to(e, d, 1 << 30)
		_close(e, d)
		_macro(e)
	shut_d = d

## Quarter end (after day() and firms.quarter_close): open when ready; new listings. The quarter's earnings
## reports are read stock by stock just before each one's next price (the next day).
func quarter(q: int) -> void:
	var e = econ()
	var d := (q + 1) * DE.QUARTER_DAYS - 1
	q_rep = q
	_counts()
	if not is_open:
		if _ready(e, d):
			_open(e, d)
		return
	_list_batch(e, d)
	_snap_ok = false

## A new day's progress.
func _begin(d: int) -> void:
	if cur_d == d:
		return
	cur_d = d
	scur = d % DE.QUARTER_DAYS
	pn = 0
	_pcur = 0
	dacc = F.zeros(K + 2)
	dmov = PackedInt64Array()

## A third of the firms a day (fid % 3 == day % 3), fids below lim: age (by founding serial), listing eligibility
## and, while the exchange is closed, private status (for the opening rule). Reads the read-only SoA status[]
## (contract 5).
func _slice_to(e, d: int, lim: int) -> void:
	var fm = e.firms
	var n: int = mini(fm.n, lim)
	if scur >= n:
		return
	_grow(fm.n)
	var stv: PackedInt64Array = fm.status
	var min_eq: int = LIST_MIN_WAGE_DAYS * e.labor.wage(DE.Cls.LAB)
	var fid := scur
	while fid < n:
		var st: int = stv[fid]
		if st == DE.FS_FREE:
			fser[fid] = -2
			fflag[fid] = 0
			fid += DE.QUARTER_DAYS
			continue
		var s: int = fm.serial_of(fid)
		if s != fser[fid]:
			fser[fid] = s
			fborn[fid] = d
			var k := 0
			while k < LIST_PROFIT_Q and fm.profit_q(fid, k) > 0:
				k += 1
			fprof[fid] = k
		elif fm.profit_q(fid, 0) > 0:
			fprof[fid] = mini(LIST_PROFIT_Q, fprof[fid] + 1)
		else:
			fprof[fid] = 0
		var fl := FL_ALIVE
		if not is_open and (st == DE.FS_ACTIVE or st == DE.FS_DISTRESS or st == DE.FS_MOTHBALL) \
				and fm.gov_stake(fid) < CONTROL_BP:
			fl |= FL_PRIV
		if st == DE.FS_ACTIVE and lst[fid] == 0 and fprof[fid] >= LIST_PROFIT_Q and d - fborn[fid] >= LIST_AGE_D:
			var eq: int = fm.equity(fid)
			feq[fid] = eq
			if eq >= min_eq:
				fl |= FL_ELIG
		fflag[fid] = fl
		fid += DE.QUARTER_DAYS
	scur = fid

func _counts() -> void:
	n_alive = 0
	n_priv = 0
	n_elig = 0
	for fid in nn:
		var fl := fflag[fid]
		if fl & FL_ALIVE:
			n_alive += 1
		if fl & FL_PRIV:
			n_priv += 1
		if fl & FL_ELIG and lst[fid] == 0:
			n_elig += 1

## Yearly GDP the economy must reach: OPEN_GDP_BP of a year of tier 1-3 needs for the whole population.
func gdp_need(e) -> int:
	var need: int = DE.needs_cost(e.market.prices, 3) * e.households.pop_total() * DE.YEAR_DAYS
	return F.mulbp(need, OPEN_GDP_BP)

func _ready(e, d: int) -> bool:
	return d >= OPEN_MIN_YEARS * DE.YEAR_DAYS and e.households.pop_total() >= OPEN_MIN_POP \
		and n_priv >= OPEN_MIN_FIRMS and n_elig >= OPEN_MIN_ELIGIBLE and e.bank.loans_firm() > 0 \
		and e.indicator(DE.Ind.GDP_Y) >= gdp_need(e)

func _open(e, d: int) -> void:
	is_open = true
	open_d = d
	last_d = d
	idx = DE.INDEX_BASE
	cap_base = 0
	imom = 0
	mac = F.zeros(K)
	u_ref = e.indicator(DE.Ind.U_BP)
	_list_batch(e, d)
	e.news.log(DE.NewsKind.EXCHANGE_OPEN, 0, DE.Cause.DEMAND_UP, 0, _ids.size(), idx)
	_snap_ok = false

# --- Listing / delisting ------------------------------------------------------------------------------------

## A privatised firm asks to list at the next quarter (skips the age and profit-record rules). "" or a refusal.
func request_listing(fid: int) -> String:
	var e = econ()
	if not is_open:
		return "The exchange is not open yet."
	if fid < 0 or fid >= e.firms.n or e.firms.status_of(fid) == DE.FS_FREE:
		return "No such company."
	if listed(fid):
		return "%s is already listed." % e.firms.name_of(fid)
	for r in req:
		if int(r[0]) == fid:
			return ""
	req.append([fid, e.firms.serial_of(fid)])
	return ""

func _list_batch(e, d: int) -> void:
	if _ids.size() >= MAX_LISTED:
		req = []
		return
	var fm = e.firms
	var stv: PackedInt64Array = fm.status
	var done := 0
	# Requests (privatised firms) first, in request order.
	var asked := PackedInt64Array()
	for r in req:
		var fid := int(r[0])
		asked.append(fid)
		if done < LIST_MAX_Q and _ids.size() < MAX_LISTED and fid < fm.n and not listed(fid) 				and stv[fid] == DE.FS_ACTIVE and fm.serial_of(fid) == int(r[1]) and fm.equity(fid) > 0:
			if _ipo(e, fid, d):
				done += 1
	req = []
	# Then eligible firms by the book equity read at their last visit, largest first (ties: lower fid); one pass
	# keeps the best few (no calls into firms, no sort).
	var want := LIST_MAX_Q - done + 2
	var top_eq := PackedInt64Array()
	var top_f := PackedInt64Array()
	for fid in mini(nn, fm.n):
		if fflag[fid] & FL_ELIG == 0 or lst[fid] != 0 or stv[fid] != DE.FS_ACTIVE or asked.has(fid):
			continue
		var eq := feq[fid]
		var at := top_eq.size()
		while at > 0 and eq > top_eq[at - 1]:
			at -= 1
		if at < want:
			top_eq.insert(at, eq)
			top_f.insert(at, fid)
			if top_eq.size() > want:
				top_eq.resize(want)
				top_f.resize(want)
	for i in top_f.size():
		if done >= LIST_MAX_Q or _ids.size() >= MAX_LISTED:
			break
		var fid := top_f[i]
		if fm.serial_of(fid) == fser[fid] and _ipo(e, fid, d):
			done += 1

## IPO: existing shares from book equity at PAR; new shares (IPO_NEW_BP) sold to the owners' pool at the IPO price
## (fundamental value less IPO_DISC), so the firm raises real capital (HH+OWN -> firm, EQUITY_IN).
func _ipo(e, fid: int, d: int) -> bool:
	var fm = e.firms
	_grow(fid + 1)
	var book: int = fm.equity(fid)
	var n_old := clampi(book / PAR, IPO_MIN_SHARES, IPO_MAX_SHARES)
	var r: int = e.bank.loan_rate_bp(DE.ACC_FIRM + fid) + ERP_BP
	var tt := 0
	var qrow := PackedInt64Array()
	for b in 4:
		qrow.append(fm.profit_q(fid, b))
		tt += qrow[b]
	for b in 4:
		qrow.append(fm.rev_q(fid, b))
	var eq0: int = qrow[0]
	var g := _growth_of(qrow[4] + qrow[5], qrow[6] + qrow[7])
	var ve := _vearn(tt, eq0, g, r)
	var bv := maxi(0, book * BOOK_FLOOR_BP / DE.BP)
	var v_pre := maxi(ve, bv)
	var p := maxi(PX_MIN, F.mulbp(v_pre / n_old, DE.BP - IPO_DISC_BP))
	var stake0: int = fm.gov_stake(fid)
	var g_old := n_old * stake0 / DE.BP
	var n_new := n_old * IPO_NEW_BP / DE.BP
	var own: int = e.ledger.bal(DE.ACC_HH + DE.Cls.OWN)
	n_new = mini(n_new, maxi(0, F.mulbp(own, IPO_OWN_MAX_BP)) / p)
	if stake0 >= CONTROL_BP:
		n_new = mini(n_new, maxi(0, g_old * DE.BP / CONTROL_BP - n_old))   # the state keeps control
	var cash := n_new * p
	if cash > 0:
		e.ledger.transfer(DE.ACC_HH + DE.Cls.OWN, DE.ACC_FIRM + fid, cash, DE.Tag.EQUITY_IN, DE.Cause.EARNINGS)
		fm.note_capital(fid, cash)      # financing, not profit (else the raise is reported as next quarter's earnings)
	var cap_old := _cap_total()
	_clear_stock(fid)
	for b in QH:
		qh[fid * QH + b] = qrow[b]
	lst[fid] = 1
	ser[fid] = fm.serial_of(fid)
	sh[fid] = n_old + n_new
	gsh[fid] = g_old
	px[fid] = p
	pxc[fid] = p
	capp[fid] = p * sh[fid]
	raised[fid] = cash
	e_ttm[fid] = tt
	e_q[fid] = eq0
	gema[fid] = g
	gprev[fid] = g
	rprev[fid] = r
	vearn[fid] = ve
	bookv[fid] = bv
	vprev[fid] = v_pre + cash
	lday[fid] = d
	rqs[fid] = q_rep
	sym[fid] = _make_sym(fm.name_of(fid), fm.serial_of(fid))
	# Opening pressures: today's market mood, the rest (the IPO discount) is the firm's own value.
	var base := fid * K
	var tot := 0
	_market_parts(fid)
	for k in K:
		sp[base + k] = _s[k]
		tot += _s[k]
	var t := maxi(PX_MIN * sh[fid], F.mulbp(vprev[fid], DE.BP + tot))
	stot[fid] = tot
	var rest := t - capp[fid]
	for k in K:
		if k != B_EARN:
			bk[base + k] = F.mulbp(vprev[fid], _s[k])
			rest -= bk[base + k]
	bk[base + B_EARN] = rest
	hist[fid * HIST_D + d % HIST_D] = p
	_rebuild_ids()
	_rebase(cap_old)
	last_d = maxi(last_d, d)
	var st_new := stake_bp(fid)
	if st_new != stake0:
		fm.set_gov_stake(fid, st_new, DE.Cause.EARNINGS)
	stk[fid] = fm.gov_stake(fid)
	e.news.log(DE.NewsKind.LISTING, fid, DE.Cause.EARNINGS, 0, sh[fid], p)
	_ticker(d, fid, p, 0, DE.Cause.EARNINGS, TK_LIST)
	if _crossed(stake0, st_new):
		e.news.log(DE.NewsKind.CONTROL_STAKE, fid, DE.Cause.EARNINGS, st_new - stake0, st_new, 0)
	_snap_ok = false
	return true

## 3-letter ticker symbol from the firm name (first letter + next consonants), a 4th letter if taken.
func _make_sym(nm: String, serial: int) -> String:
	var up := nm.to_upper()
	var s := ""
	for i in up.length():
		var ch := up[i]
		if ch < "A" or ch > "Z":
			continue
		if s == "" or not "AEIOU".contains(ch):
			s += ch
		if s.length() >= 3:
			break
	while s.length() < 3:
		s += "X"
	var taken := false
	for f in _ids:
		if sym[f] == s:
			taken = true
	if taken:
		s += char(65 + F.hash3(serial, 1, DE.NS_NAME) % 26)
	return s

func _clear_stock(fid: int) -> void:
	for f in _STOCK:
		var a: PackedInt64Array = get(f)
		a[fid] = 0
		set(f, a)
	for k in K:
		bk[fid * K + k] = 0
		sp[fid * K + k] = 0
		lr[fid * K + k] = 0
	for i in HIST_D:
		hist[fid * HIST_D + i] = 0
	for i in QH:
		qh[fid * QH + i] = 0
	sym[fid] = ""
	_hcache.erase(fid)

func _rebuild_ids() -> void:
	_ids = PackedInt32Array()
	for fid in nn:
		if lst[fid] == 1:
			_ids.append(fid)

func _cap_total() -> int:
	var c := 0
	for fid in _ids:
		c += px[fid] * sh[fid]
	return c

## Keep the index level when the set of listed firms changes (new divisor).
func _rebase(_cap_old: int) -> void:
	var c := _cap_total()
	if c <= 0:
		cap_base = 0
		return
	cap_base = maxi(1, _mdiv(c, DE.INDEX_BASE, maxi(1, idx)))

## Delisting: the shares' value vanishes; no money moves.
func _delist(e, fid: int, d: int, cause: int, log_move: bool) -> void:
	var p := px[fid]
	if log_move:
		e.news.log(DE.NewsKind.STOCK_MOVE, fid, cause, -DE.BP, p, 0)
	_ticker(d, fid, 0, -DE.BP, cause, TK_DELIST)
	if is_open and pday[fid] != cur_d:
		dacc[K + 1] += capp[fid]       # the close rebases the index without it (stocks priced today: dacc[K])
	_clear_stock(fid)
	lst[fid] = 0
	_rebuild_ids()
	_snap_ok = false

## A listed firm, before its daily price: bankrupt (LIQUIDATING / FREE) or a new firm in its fid -> delisted; a
## government stake changed from outside the exchange (nationalisation) -> adopted, 100 % -> taken off the market.
## Returns true when delisted.
func _poll_one(e, fid: int, d: int) -> bool:
	var fm = e.firms
	var stv: PackedInt64Array = fm.status
	var st: int = stv[fid] if fid < stv.size() else DE.FS_FREE
	if st == DE.FS_FREE or st == DE.FS_LIQUIDATING or fm.serial_of(fid) != ser[fid]:
		_delist(e, fid, d, DE.Cause.BANKRUPTCY, true)
		return true
	var gs: int = fm.gov_stake(fid)
	if gs != stk[fid]:
		stk[fid] = gs
		gsh[fid] = F.muldiv(sh[fid], gs, DE.BP) if gs < DE.BP else sh[fid]
		if gs >= DE.BP:
			_delist(e, fid, d, DE.Cause.CONTROL, false)
			return true
	return false

# --- Pricing -----------------------------------------------------------------------------------------------------

## Market-wide mood, once a day: each part EMAs toward its cause-driven target.
func _macro(e) -> void:
	_counts()                # as of today: a load counts anew too, and the last quarter's count is not in the save
	var u: int = e.indicator(DE.Ind.U_BP)
	u_ref = F.ema(u_ref, u, U_REF_K_BP)
	var gdpg: int = e.indicator(DE.Ind.GDP_GROWTH_BP)
	var t_grow := F.mulbp(gdpg - GDP_NORM_BP, K_GDP_BP) + F.mulbp(u_ref - u, K_U_BP)
	var t_cred := F.mulbp(e.bank.credit_cond_bp() - DE.BP, K_CRED_BP)
	var t_rate := -F.mulbp(maxi(0, e.indicator(DE.Ind.INFL_BP) - INFL_OK_BP), K_INFL_BP)
	var t_bank := -F.mulbp(F.ratio_bp(e.indicator(DE.Ind.BANKRUPT_Y), maxi(1, n_alive)), K_BK_BP)
	mac[B_GROW] = F.ema(mac[B_GROW], clampi(t_grow, -M_MAX_BP, M_MAX_BP), MACRO_K_BP)
	mac[B_CRED] = F.ema(mac[B_CRED], clampi(t_cred, -M_MAX_BP, M_MAX_BP), MACRO_K_BP)
	mac[B_RATE] = F.ema(mac[B_RATE], clampi(t_rate, -M_MAX_BP, M_MAX_BP), MACRO_K_BP)
	mac[B_BANK] = F.ema(mac[B_BANK], clampi(t_bank, -M_MAX_BP, M_MAX_BP), MACRO_K_BP)

## Sentiment parts of a stock into _s (bp), clamped in total (the clamp lands on SENTIMENT). Listing only.
func _market_parts(fid: int) -> void:
	_s[B_EARN] = searn[fid]
	_s[B_RATE] = mac[B_RATE]
	_s[B_GROW] = mac[B_GROW]
	_s[B_CRED] = mac[B_CRED]
	_s[B_SENT] = MOM_MULT * mom[fid] + IMOM_MULT * imom
	_s[B_BANK] = mac[B_BANK]
	_s[B_GOV] = strade[fid]
	var tot := 0
	for k in K:
		tot += _s[k]
	var cl := clampi(tot, S_MIN_BP, S_MAX_BP)
	_s[B_SENT] += cl - tot

## A listed firm's earnings report for the last closed quarter (filed at the quarter's end, read just before its
## next price): surprise vs the PRICE-IMPLIED path (the growth today's price assumes, from inverting the
## valuation), then the new fundamentals (earnings, growth, book) for the step.
func _report_one(fm, fid: int) -> void:
	var q := fid * QH
	var p0: int = fm.profit_q(fid, 0)
	var p1 := qh[q]
	var tt: int = p0 + qh[q] + qh[q + 1] + qh[q + 2]
	qh[q + 3] = qh[q + 2]
	qh[q + 2] = qh[q + 1]
	qh[q + 1] = qh[q]
	qh[q] = p0
	qh[q + 7] = qh[q + 6]
	qh[q + 6] = qh[q + 5]
	qh[q + 5] = qh[q + 4]
	qh[q + 4] = fm.rev_q(fid, 0)
	var book: int = fm.equity(fid)
	var g_impl := 0
	var eb := _ebase(e_ttm[fid], e_q[fid])
	if eb > 0:
		var pe_bp := px[fid] * sh[fid] / eb * DE.BP + (px[fid] * sh[fid] % eb) * DE.BP / eb
		var den_r := maxi(R_GAP_BP, rprev[fid] - TERM_G_BP)
		g_impl = clampi(TERM_G_BP + (pe_bp * den_r / DE.BP - DE.BP - TERM_G_BP) / H_YEARS, G_MIN_BP, G_MAX_BP)
	var expect := p1 + absi(p1) * (g_impl / Q_PER_YEAR) / DE.BP
	var den := maxi(absi(expect), maxi(book / 100, 1))
	var s := clampi((p0 - expect) * DE.BP / den, -SURP_CAP_BP, SURP_CAP_BP)
	surp[fid] = s
	searn[fid] = clampi(searn[fid] + s * K_SURP_BP / DE.BP, -S_EARN_MAX, S_EARN_MAX)
	e_ttm[fid] = tt
	e_q[fid] = p0
	bookv[fid] = maxi(0, book * BOOK_FLOOR_BP / DE.BP)
	gema[fid] = clampi(gema[fid] + (_growth_obs(fid) - gema[fid]) * G_EMA_BP / DE.BP, G_MIN_BP, G_MAX_BP)
	rep[fid] = 1

## Revenue growth, last 2 closed quarters vs the 2 before, annualised, bp/yr.
func _growth_obs(fid: int) -> int:
	var q := fid * QH + 4
	return _growth_of(qh[q] + qh[q + 1], qh[q + 2] + qh[q + 3])

## Half-year revenue a vs the half-year before b, annualised, bp/yr.
static func _growth_of(a: int, b: int) -> int:
	if b <= 0:
		return 0
	return clampi((a - b) * DE.BP * (Q_PER_YEAR / 2) / b, G_MIN_BP, G_MAX_BP)

## Earnings base: (1 - RUNRATE) x trailing 4 quarters + RUNRATE x 4 x the last quarter.
static func _ebase(ettm: int, eq0: int) -> int:
	return ettm * (DE.BP - RUNRATE_BP) / DE.BP + eq0 * Q_PER_YEAR * RUNRATE_BP / DE.BP

## Earnings value of the whole firm, mills (H-model; 0 when the earnings base is not positive).
static func _vearn(ettm: int, eq0: int, g: int, r: int) -> int:
	var eb := _ebase(ettm, eq0)
	if eb <= 0:
		return 0
	var mult := maxi(0, DE.BP + TERM_G_BP + H_YEARS * (g - TERM_G_BP))
	return eb * mult / maxi(R_GAP_BP, r - TERM_G_BP)

## Fundamental value: earnings value, never under the book share.
static func _fair(ettm: int, eq0: int, g: int, r: int, book: int) -> int:
	return maxi(_vearn(ettm, eq0, g, r), maxi(0, book * BOOK_FLOOR_BP / DE.BP))

## Polls and prices today's unpriced stocks, in listing order, until t of them are priced today.
func _price_to(e, d: int, t: int) -> void:
	var bank = e.bank
	var fm = e.firms
	var i := mini(_pcur, _ids.size())
	var pn0 := pn
	while pn < t and i < _ids.size():
		var fid: int = _ids[i]
		if pday[fid] == d:
			i += 1
			continue
		if _poll_one(e, fid, d):
			continue                   # delisted: _ids lost entry i, the next one moved in
		if rqs[fid] < q_rep:
			rqs[fid] = q_rep
			_report_one(fm, fid)
		var p_old := pxc[fid]
		var c0 := capp[fid]
		var c := _step(fid, d, bank.loan_rate_bp(DE.ACC_FIRM + fid) + ERP_BP)
		var b := fid * K
		for k in K:
			dacc[k] += lr[b + k]
		dacc[K] += c0
		pday[fid] = d
		pn += 1
		if c >= MOVE_NEWS_BP or c <= -MOVE_NEWS_BP:
			_mover(absi(c), fid, p_old)
		i += 1
	_pcur = i
	if pn != pn0:
		_snap_ok = false

## Keeps today's MOVE_NEWS_MAX largest moves (largest first, ties to the lower fid).
func _mover(a: int, fid: int, p_old: int) -> void:
	var n := dmov.size() / 3
	var at := n
	while at > 0 and (a > dmov[(at - 1) * 3] or (a == dmov[(at - 1) * 3] and fid < dmov[(at - 1) * 3 + 1])):
		at -= 1
	if at >= MOVE_NEWS_MAX:
		return
	dmov.insert(at * 3, p_old)
	dmov.insert(at * 3, fid)
	dmov.insert(at * 3, a)
	if dmov.size() > MOVE_NEWS_MAX * 3:
		dmov.resize(MOVE_NEWS_MAX * 3)

## Day close (every listed stock priced today): the index (divisor method; the stocks delisted today leave it
## unmoved), its why, the big movers' news and the ticker.
func _close(e, d: int) -> void:
	var cap_prev := dacc[K]
	if dacc[K + 1] > 0:
		cap_base = _mdiv(cap_base, cap_prev, cap_prev + dacc[K + 1]) if cap_prev > 0 else 0
	var cap_now := 0
	for fid in _ids:
		cap_now += capp[fid]
	var old := idx
	if cap_base > 0:
		idx = maxi(1, _mdiv(cap_now, DE.INDEX_BASE, cap_base))
	idx_chg = (idx - old) * DE.BP / old if old > 0 else 0
	imom += (idx_chg - imom) * MOM_K_BP / DE.BP
	var slot := (d % WHY_DAYS) * K
	for k in K:
		why_r[slot + k] = (dacc[k] * DE.BP / maxi(1, cap_prev)) * old / DE.BP if cap_prev > 0 else 0
	ihist[d % HIST_D] = idx
	ihist_n = mini(HIST_D, ihist_n + 1)
	for i in dmov.size() / 3:
		var fid: int = dmov[i * 3 + 1]
		if lst[fid] == 0:
			continue
		var cause := _main_cause(fid)
		e.news.log(DE.NewsKind.STOCK_MOVE, fid, cause, chg[fid], dmov[i * 3 + 2], px[fid])
		_ticker(d, fid, px[fid], chg[fid], cause, TK_MOVE)
	dacc = F.zeros(K + 2)
	dmov = PackedInt64Array()
	last_d = d
	_snap_ok = false

## The day's main cause of fid's move: the largest bucket moving the same way as the price.
func _main_cause(fid: int) -> int:
	var best := -1
	var bv := 0
	var sgn := 1 if chg[fid] >= 0 else -1
	for k in K:
		var v := lr[fid * K + k] * sgn
		if v > bv:
			bv = v
			best = k
	if best < 0:
		for k in K:
			if absi(lr[fid * K + k]) > bv:
				bv = absi(lr[fid * K + k])
				best = k
	return _cause(best, lr[fid * K + best]) if best >= 0 else DE.Cause.NONE

## One stock, one day, discount rate r. Returns the day's change in bp. Hot path: no calls into other modules,
## no static helper calls, the seven cause buckets unrolled (k0 EARN, k1 RATE, k2 GROW, k3 CRED, k4 SENT,
## k5 BANK, k6 GOV).
func _step(fid: int, d: int, r: int) -> int:
	var b := fid * K
	var n := sh[fid]
	var bp := DE.BP
	var rz := raised[fid] * RAISED_KEEP_BP / bp
	raised[fid] = rz
	var bv := bookv[fid]
	var m_old := bp + stot[fid]
	var v0 := vprev[fid]
	# Fundamental value; the change is attributed in order: earnings/book, growth, rate.
	var ve := vearn[fid]
	var v1 := maxi(ve, bv) + rz
	if rep[fid] != 0:
		v1 = maxi(_vearn(e_ttm[fid], e_q[fid], gprev[fid], rprev[fid]), bv) + rz
		ve = _vearn(e_ttm[fid], e_q[fid], gema[fid], rprev[fid])
		rep[fid] = 0
	var v2 := maxi(ve, bv) + rz
	var v3 := v2
	if r != rprev[fid]:
		ve = _vearn(e_ttm[fid], e_q[fid], gema[fid], r)
		v3 = maxi(ve, bv) + rz
	vearn[fid] = ve
	# Sentiment parts (bp); the total is clamped and the clamp lands on SENTIMENT.
	var s0 := searn[fid]
	var s1 := mac[B_RATE]
	var s2 := mac[B_GROW]
	var s3 := mac[B_CRED]
	var s4 := MOM_MULT * mom[fid] + IMOM_MULT * imom
	var s5 := mac[B_BANK]
	var s6 := strade[fid]
	var tot := s0 + s1 + s2 + s3 + s4 + s5 + s6
	var cl := clampi(tot, S_MIN_BP, S_MAX_BP)
	s4 += cl - tot
	var t := maxi(PX_MIN * n, v3 * (bp + cl) / bp)
	# Target change by cause, into the buckets. Their sum is held equal to the gap to the target; rounding, the
	# price floor and the clamp residue land on SENTIMENT.
	var b0 := bk[b] + (v1 - v0) * m_old / bp + v3 * (s0 - sp[b]) / bp
	var b1 := bk[b + 1] + (v3 - v2) * m_old / bp + v3 * (s1 - sp[b + 1]) / bp
	var b2 := bk[b + 2] + (v2 - v1) * m_old / bp + v3 * (s2 - sp[b + 2]) / bp
	var b3 := bk[b + 3] + v3 * (s3 - sp[b + 3]) / bp
	var b4 := bk[b + 4] + v3 * (s4 - sp[b + 4]) / bp
	var b5 := bk[b + 5] + v3 * (s5 - sp[b + 5]) / bp
	var b6 := bk[b + 6] + v3 * (s6 - sp[b + 6]) / bp
	sp[b] = s0
	sp[b + 1] = s1
	sp[b + 2] = s2
	sp[b + 3] = s3
	sp[b + 4] = s4
	sp[b + 5] = s5
	sp[b + 6] = s6
	stot[fid] = cl
	var cap := px[fid] * n
	var gap := t - cap
	b4 += gap - (b0 + b1 + b2 + b3 + b4 + b5 + b6)
	# The move: ADJ of the gap, circuit breaker, whole mills per share.
	var lim := cap * DAY_CAP_BP / bp
	var mv := clampi(gap * ADJ_BP / bp, -lim, lim)
	var p_new := maxi(PX_MIN, (cap + mv) / n)
	var m_eff := p_new * n - cap
	# Realised move by cause, in proportion to each bucket's share of the gap.
	var fr := clampi(m_eff * bp / gap, -bp, 2 * bp) if gap != 0 else 0
	var r0 := b0 * fr / bp
	var r1 := b1 * fr / bp
	var r2 := b2 * fr / bp
	var r3 := b3 * fr / bp
	var r5 := b5 * fr / bp
	var r6 := b6 * fr / bp
	var r4 := m_eff - (r0 + r1 + r2 + r3 + r5 + r6)
	b0 -= r0
	b1 -= r1
	b2 -= r2
	b3 -= r3
	b4 -= r4
	b5 -= r5
	b6 -= r6
	lr[b] = r0
	lr[b + 1] = r1
	lr[b + 2] = r2
	lr[b + 3] = r3
	lr[b + 4] = r4
	lr[b + 5] = r5
	lr[b + 6] = r6 + pend[fid]
	pend[fid] = 0
	# Opposing pressures partly cancel (NET_BP a day): each bucket moves toward its share of the remaining gap;
	# a bucket on the gap's side keeps its size, opposing ones shrink. The sum stays the gap.
	var g2 := gap - m_eff
	var ab := absi(b0) + absi(b1) + absi(b2) + absi(b3) + absi(b4) + absi(b5) + absi(b6)
	if ab > absi(g2) and ab > 0:
		var gw := g2 * bp / ab
		var c0 := (b0 - gw * absi(b0) / bp) * NET_BP / bp
		var c1 := (b1 - gw * absi(b1) / bp) * NET_BP / bp
		var c2 := (b2 - gw * absi(b2) / bp) * NET_BP / bp
		var c3 := (b3 - gw * absi(b3) / bp) * NET_BP / bp
		var c5 := (b5 - gw * absi(b5) / bp) * NET_BP / bp
		var c6 := (b6 - gw * absi(b6) / bp) * NET_BP / bp
		b0 -= c0
		b1 -= c1
		b2 -= c2
		b3 -= c3
		b5 -= c5
		b6 -= c6
		b4 = g2 - (b0 + b1 + b2 + b3 + b5 + b6)
	bk[b] = b0
	bk[b + 1] = b1
	bk[b + 2] = b2
	bk[b + 3] = b3
	bk[b + 4] = b4
	bk[b + 5] = b5
	bk[b + 6] = b6
	# Close.
	var pc := pxc[fid]
	var c := (p_new - pc) * bp / pc if pc > 0 else 0
	chg[fid] = c
	mom[fid] += (c - mom[fid]) * MOM_K_BP / bp
	px[fid] = p_new
	pxc[fid] = p_new
	capp[fid] = p_new * n
	hist[fid * HIST_D + d % HIST_D] = p_new
	searn[fid] = searn[fid] * EARN_KEEP_BP / bp
	strade[fid] = strade[fid] * TRADE_KEEP_BP / bp
	vprev[fid] = v3
	rprev[fid] = r
	gprev[fid] = gema[fid]
	return c

## a * b / c (floor) for a >= 0 up to ~2^62 with b, c small enough that (c - 1) * b < 2^63.
static func _mdiv(a: int, b: int, c: int) -> int:
	if c <= 0:
		return 0
	return (a / c) * b + (a % c) * b / c

func _ticker(d: int, fid: int, p: int, c: int, cause: int, kind: int) -> void:
	var j := t_head * TF
	tick[j] = d
	tick[j + 1] = fid
	tick[j + 2] = p
	tick[j + 3] = c
	tick[j + 4] = cause
	tick[j + 5] = kind
	tick_sym[t_head] = sym[fid] if fid >= 0 and fid < nn else String(foreign_row(fid).get("sym", ""))
	t_head = (t_head + 1) % TICKER_N
	t_n = mini(t_n + 1, TICKER_N)

# --- Government trades and control -----------------------------------------------------------------------------

## Price impact of trading n shares, bp: trade value / depth (DEPTH_BP of the market value), capped.
func _impact(fid: int, n: int) -> int:
	var cap := px[fid] * sh[fid]
	return mini(IMPACT_MAX_BP, F.muldiv(n * px[fid], DE.BP, maxi(1, F.mulbp(cap, DEPTH_BP))))

## The row of a company abroad (the live one), {} when there is none.
func foreign_row(fid: int) -> Dictionary:
	if fid >= FOREIGN_BASE:
		for row in foreign:
			if int(row.get("fid", -1)) == fid:
				return row
	return {}

## Shares of a company abroad the treasury may still buy (it can hold FOREIGN_CAP_BP of them at most).
static func foreign_left(row: Dictionary) -> int:
	return maxi(0, F.muldiv(int(row.shares), FOREIGN_CAP_BP, DE.BP) - int(row.gov_shares))

## Buy (n > 0) or sell (n < 0) shares of a company abroad at today's quotes in our mills (row ask / bid, set once a
## day by civ_money.gd), settled through that currency's account.
func _trade_foreign(fid: int, n: int, buy: bool) -> String:
	if not is_open:
		return "The exchange is not open yet."
	var row := foreign_row(fid)
	if row.is_empty():
		return "That company is not listed on the exchange."
	if int(row.get("gone", 0)) == 1:
		return "%s no longer exists." % row.name
	if n <= 0:
		return "Trade at least one share."
	var e = econ()
	var acc: int = e.fx.account(String(row.cur))
	var p := int(row.ask if buy else row.bid)
	if p <= 0:
		return "%s has no price yet. Try again tomorrow." % row.name
	if buy:
		var left := foreign_left(row)
		if left <= 0:
			return "We already own a quarter of %s. No colony may own more of a company abroad." % row.name
		n = mini(n, left)
		var cost := n * p
		var have: int = e.ledger.bal(DE.ACC_GOV)
		if cost > have:
			return "The treasury has %s; %d %s shares cost %s." % [e.currency.format(have), n, row.sym, e.currency.format(cost)]
		e.ledger.transfer(DE.ACC_GOV, acc, cost, DE.Tag.SHARE_TRADE, DE.Cause.PLAYER)
		row["gov_shares"] = int(row.gov_shares) + n
	else:
		if int(row.gov_shares) <= 0:
			return "The state owns no %s shares." % row.sym
		n = mini(n, int(row.gov_shares))
		e.ledger.transfer(acc, DE.ACC_GOV, n * p, DE.Tag.SHARE_TRADE, DE.Cause.PLAYER)
		row["gov_shares"] = int(row.gov_shares) - n
	_ticker(e.h / DE.HOURS_PER_DAY, fid, p, 0, DE.Cause.PLAYER, TK_BUY if buy else TK_SELL)
	_snap_ok = false
	return ""

func _trade_refusal(fid: int, n: int) -> String:
	if not is_open:
		return "The exchange is not open yet."
	if not listed(fid):
		return "That company is not listed on the exchange."
	if n <= 0:
		return "Trade at least one share."
	return ""

## The treasury buys up to n shares from private owners at the market price plus impact (GOV -> HH+OWN).
func buy_shares(fid: int, n: int) -> String:
	if fid >= FOREIGN_BASE:
		return _trade_foreign(fid, n, true)
	var why := _trade_refusal(fid, n)
	if why != "":
		return why
	var e = econ()
	var free := sh[fid] - gsh[fid]
	if free <= 0:
		return "No %s shares are for sale: the state owns them all." % sym[fid]
	n = mini(n, free)
	var imp := _impact(fid, n)
	var avg := maxi(PX_MIN, F.mulbp(px[fid], DE.BP + imp / 2))
	var cost := n * avg
	var have: int = e.ledger.bal(DE.ACC_GOV)
	if cost > have:
		return "The treasury has %s; %d %s shares cost %s." % [e.currency.format(have), n, sym[fid], e.currency.format(cost)]
	e.ledger.transfer(DE.ACC_GOV, DE.ACC_HH + DE.Cls.OWN, cost, DE.Tag.SHARE_TRADE, DE.Cause.PLAYER)
	var old := stake_bp(fid)
	gsh[fid] += n
	_after_trade(e, fid, avg, imp / 2, old, cost, TK_BUY)
	return ""

## The treasury sells up to n of its shares to private owners at the market price less impact (HH+OWN -> GOV).
func sell_shares(fid: int, n: int) -> String:
	if fid >= FOREIGN_BASE:
		return _trade_foreign(fid, n, false)
	var why := _trade_refusal(fid, n)
	if why != "":
		return why
	var e = econ()
	if gsh[fid] <= 0:
		return "The state owns no %s shares." % sym[fid]
	n = mini(n, gsh[fid])
	var imp := _impact(fid, n)
	var avg := maxi(PX_MIN, F.mulbp(px[fid], DE.BP - imp / 2))
	var own: int = maxi(0, e.ledger.bal(DE.ACC_HH + DE.Cls.OWN))
	n = mini(n, own / avg)
	if n <= 0:
		return "Private investors cannot pay for %s shares right now." % sym[fid]
	var paid := n * avg
	e.ledger.transfer(DE.ACC_HH + DE.Cls.OWN, DE.ACC_GOV, paid, DE.Tag.SHARE_TRADE, DE.Cause.PLAYER)
	var old := stake_bp(fid)
	gsh[fid] -= n
	_after_trade(e, fid, avg, -(imp / 2), old, -paid, TK_SELL)
	if old >= CONTROL_BP and stake_bp(fid) < CONTROL_BP:
		e.firms.set_directive(fid, Firms.DIR_NONE, 0)       # control lost: the board's own plan again
	return ""

## A trade moved the price to avg (temporary impact imp_bp, fading); stake synced and logged.
func _after_trade(e, fid: int, avg: int, imp_bp: int, old: int, paid: int, kind: int) -> void:
	var cap0 := px[fid] * sh[fid]
	px[fid] = avg
	var dcap := avg * sh[fid] - cap0
	pend[fid] += dcap
	bk[fid * K + B_GOV] -= dcap
	strade[fid] = clampi(strade[fid] + imp_bp, -IMPACT_MAX_BP, IMPACT_MAX_BP)
	var st := stake_bp(fid)
	e.firms.set_gov_stake(fid, st, DE.Cause.PLAYER)
	stk[fid] = e.firms.gov_stake(fid)
	e.news.log(DE.NewsKind.CONTROL_STAKE, fid, DE.Cause.PLAYER, st - old, st, paid)
	_ticker(e.h / DE.HOURS_PER_DAY, fid, avg, F.ratio_bp(avg - pxc[fid], pxc[fid]), DE.Cause.PLAYER, kind)
	_snap_ok = false

static func _crossed(a: int, b: int) -> bool:
	for m in STAKE_MARKS:
		if (a < m) != (b < m):
			return true
	return false

## Directive d = {"kind": firms.DIR_IDS entry, "arg": int} for a firm the state controls (stake >= 50 %).
func set_directive(fid: int, d: Dictionary) -> String:
	var e = econ()
	if fid < 0 or fid >= e.firms.n or e.firms.status_of(fid) == DE.FS_FREE:
		return "No such company."
	var ks := String(d.get("kind", ""))
	var ki: int = Firms.DIR_IDS.find(ks)
	if ki < 0:
		return "Unknown directive '%s'." % ks
	var st := stake_bp(fid)
	if st < CONTROL_BP:
		return "The state needs a 50 %% stake to direct %s (it holds %d.%02d %%)." % [e.firms.name_of(fid), st / 100, st % 100]
	var arg := int(d.get("arg", 0))
	if ki == Firms.DIR_JOBS:
		if arg < 0 or arg > JOBS_MAX:
			return "Jobs must be 0 to %d." % JOBS_MAX
	elif ki == Firms.DIR_PAYOUT:
		if arg < 0 or arg > DE.BP:
			return "Payout must be 0 to 100 %."
	else:
		arg = 0
	e.firms.set_directive(fid, ki, arg)
	e.news.log(DE.NewsKind.POLICY_CHANGE, News.POL_DIRECTIVE, DE.Cause.PLAYER, 0, fid, ki)
	_snap_ok = false
	return ""

# --- Save / load / snapshot ------------------------------------------------------------------------------------

func to_dict() -> Dictionary:
	var rows: Array = []
	var hrows: Array = []
	var syms: Array = []
	for fid in _ids:
		var row: Array = [fid]
		for f in _STOCK:
			var a: PackedInt64Array = get(f)
			row.append(a[fid])
		for arr in [bk, sp, lr]:
			for k in K:
				row.append(arr[fid * K + k])
		for k in QH:
			row.append(qh[fid * QH + k])
		rows.append(row)
		hrows.append(F.unpack(hist.slice(fid * HIST_D, (fid + 1) * HIST_D)))
		syms.append(sym[fid])
	var d := {"open": is_open, "open_d": open_d, "last_d": last_d, "idx": idx, "idx_chg": idx_chg,
		"cap_base": cap_base, "imom": imom, "u_ref": u_ref, "mac": F.unpack(mac), "why_r": F.unpack(why_r),
		"ihist": F.unpack(ihist), "ihist_n": ihist_n, "tick": F.unpack(tick), "tick_sym": tick_sym.duplicate(),
		"t_head": t_head, "t_n": t_n, "req": req.duplicate(true), "nn": nn, "stocks": rows, "hist": hrows,
		"sym": syms, "foreign": foreign.duplicate(true), "cur_d": cur_d, "shut_d": shut_d, "scur": scur, "pn": pn,
		"dacc": F.unpack(dacc), "dmov": F.unpack(dmov), "q_rep": q_rep}
	for f in _FID_ARR:
		var a: PackedInt64Array = get(f)
		d[f] = F.unpack(a)
	return d

func from_dict(d: Dictionary) -> void:
	reset()
	is_open = bool(d.get("open", false))
	open_d = int(d.get("open_d", -1))
	last_d = int(d.get("last_d", -1))
	idx = int(d.get("idx", DE.INDEX_BASE))
	idx_chg = int(d.get("idx_chg", 0))
	cap_base = int(d.get("cap_base", 0))
	imom = int(d.get("imom", 0))
	u_ref = int(d.get("u_ref", 0))
	mac = F.pack(d.get("mac", []), K)
	why_r = F.pack(d.get("why_r", []), WHY_DAYS * K)
	ihist = F.pack(d.get("ihist", []), HIST_D)
	ihist_n = int(d.get("ihist_n", 0))
	tick = F.pack(d.get("tick", []), TICKER_N * TF)
	var ts: Array = d.get("tick_sym", [])
	for i in mini(ts.size(), TICKER_N):
		tick_sym[i] = String(ts[i])
	t_head = int(d.get("t_head", 0))
	t_n = int(d.get("t_n", 0))
	for r in d.get("req", []):
		req.append([int(r[0]), int(r[1])])
	foreign = (d.get("foreign", []) as Array).duplicate(true)
	for row in foreign:                 # numbers of a JSON save come back as floats
		for k in (row as Dictionary).keys():
			if typeof(row[k]) == TYPE_FLOAT:
				row[k] = int(row[k])
			elif typeof(row[k]) == TYPE_ARRAY:
				row[k] = row[k].map(func(v): return int(v))
	cur_d = int(d.get("cur_d", -1))
	shut_d = int(d.get("shut_d", -1))
	scur = int(d.get("scur", 0))
	pn = int(d.get("pn", 0))
	q_rep = int(d.get("q_rep", -1))
	dacc = F.pack(d.get("dacc", []), K + 2)
	var dm: Array = d.get("dmov", [])
	dmov = F.pack(dm, dm.size())
	_grow(int(d.get("nn", 0)))
	for f in _FID_ARR:
		var src: Array = d.get(f, [])
		var a: PackedInt64Array = get(f)
		for i in mini(nn, src.size()):
			a[i] = int(src[i])
		set(f, a)
	var rows: Array = d.get("stocks", [])
	var hrows: Array = d.get("hist", [])
	var syms: Array = d.get("sym", [])
	for i in rows.size():
		var row: Array = rows[i]
		var fid := int(row[0])
		var j := 1
		var nst := mini(_STOCK.size(), row.size() - 1 - 3 * K - QH)   # older saves lack the newest (last) fields
		for f in _STOCK.slice(0, nst):
			var a: PackedInt64Array = get(f)
			a[fid] = int(row[j])
			set(f, a)
			j += 1
		for nm in ["bk", "sp", "lr"]:
			var a: PackedInt64Array = get(nm)
			for k in K:
				a[fid * K + k] = int(row[j])
				j += 1
			set(nm, a)
		for k in QH:
			qh[fid * QH + k] = int(row[j])
			j += 1
		if i < hrows.size():
			var hr: Array = hrows[i]
			for k in mini(HIST_D, hr.size()):
				hist[fid * HIST_D + k] = int(hr[k])
		sym[fid] = String(syms[i]) if i < syms.size() else ""
	_rebuild_ids()
	_counts()

func snapshot_part() -> Dictionary:
	if _snap_ok:
		return _snap
	var e = econ()
	var stocks: Array = []
	if _hcache_d != last_d:
		_hcache = {}
		_hcache_d = last_d
	for fid in _ids:
		var s := sh[fid]
		var gs := stake_bp(fid)
		if not _hcache.has(fid):
			_hcache[fid] = _hist(fid)       # closes change once a day: rebuilt only when last_d moves
		var row := {"fid": fid, "sym": sym[fid], "name": e.firms.name_of(fid), "price": px[fid], "chg_bp": chg[fid],
			"prev": pxc[fid], "shares": s, "gov_shares": gsh[fid], "cap": px[fid] * s, "gov_pct": gs,
			"control": gs >= CONTROL_BP, "fair": vprev[fid] / maxi(1, s), "eps": e_ttm[fid] / maxi(1, s),
			"surprise_bp": surp[fid], "hist": _hcache[fid]}
		var dv := div_bp(fid)
		if dv >= 0:
			row["div_bp"] = dv
		if gs >= CONTROL_BP:
			var dr: Dictionary = e.firms.directive(fid)
			var dk := int(dr.get("kind", 0))
			row["directive"] = {"kind": Firms.DIR_IDS[dk] if dk >= 0 and dk < Firms.DIR_IDS.size() else "none",
				"arg": int(dr.get("arg", 0))}
		stocks.append(row)
	var ih: Array = []
	for i in ihist_n:
		ih.append(ihist[(last_d - ihist_n + 1 + i + HIST_D * 4) % HIST_D])
	var tk: Array = []
	for i in t_n:
		var slot := (t_head - 1 - i + TICKER_N) % TICKER_N
		var j := slot * TF
		tk.append({"day": tick[j], "fid": tick[j + 1], "sym": tick_sym[slot], "price": tick[j + 2], "chg_bp": tick[j + 3],
			"cause": tick[j + 4], "kind": TK_IDS[tick[j + 5]]})
	var fr: Array = []
	for row in foreign:
		if int(row.get("gone", 0)) == 1:
			continue
		var r2: Dictionary = (row as Dictionary).duplicate(true)
		if r2.has("fid"):
			var k: int = e.fx.ids.find(String(r2.cur))
			r2["left"] = foreign_left(row)
			r2["cur_name"] = String(e.fx.names[k]) if k >= 0 else ""
			r2["cur_sym"] = String(e.fx.syms[k]) if k >= 0 else ""
		r2["price_ours"] = e.fx.convert(int(row.get("price", 0)), String(row.get("cur", "")))
		fr.append(r2)
	_snap = {"open": is_open, "stocks": stocks, "index": index(), "index_chg_bp": idx_chg, "index_hist": ih,
		"ticker": tk, "why_index": why_index(), "sentiment_bp": sentiment_bp(), "open_day": open_d,
		"listed": _ids.size(), "foreign": fr}
	if not is_open:
		_snap["progress"] = {"pop": e.households.pop_total(), "pop_need": OPEN_MIN_POP, "firms": n_priv,
			"firms_need": OPEN_MIN_FIRMS, "eligible": n_elig, "eligible_need": OPEN_MIN_ELIGIBLE,
			"days": e.h / DE.HOURS_PER_DAY, "days_need": OPEN_MIN_YEARS * DE.YEAR_DAYS,
			"gdp": e.indicator(DE.Ind.GDP_Y), "gdp_need": gdp_need(e), "loans": e.bank.loans_firm()}
		_snap_ok = false
		return _snap
	_snap_ok = true
	return _snap
