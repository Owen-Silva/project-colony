extends RefCounted
## Economy lane L5 (exchange, currency, FX): generated currency name + formatting, the FX registry (PPP and the
## real-rate differential), the exchange opening only in a big enough economy, IPO money (I1) and firm cash, prices
## that follow earnings and the rate, a bubble that bursts on a logged earnings miss (no randomness), government
## share trades and the stake, control gating directives, delisting on bankruptcy / fid reuse, save/load idempotence,
## determinism and the CPU cost per econ hour. Firms (L3) are a test double that overrides only the accessors the
## exchange reads, so these tests run against the L1 stub and against the real firms.gd. Auto-discovered.

const DE = preload("res://sim/econ/defs_econ.gd")
const F = preload("res://sim/econ/fixed.gd")
const Econ = preload("res://sim/econ/econ.gd")
const Host = preload("res://sim/econ/host_stub.gd")
const Exch = preload("res://sim/econ/exchange.gd")
const CE = preload("res://sim/econ/commands_econ.gd")

const KINDS := ["bakery", "sawmill", "farm", "weaver", "mill", "mason", "workshop", "butcher"]
const NAMES := ["Amber Mills", "Borealis Foods", "Cedar Works", "Dunmore Cloth", "Elmstead Grain", "Fenwick Stone",
	"Garrow Goods", "Hollin Meats", "Iverly Bread", "Juniper Planks", "Kestrel Wool", "Larkspur Flour",
	"Marrow Masonry", "Northwind Farms", "Oakhurst Crafts", "Pellam Ranch"]

## Firms double: the accessors the exchange reads, driven by the test (quarter profits/revenues, book equity,
## serials, an optional status override for bankruptcy, the government stake and directives).
class FirmsD extends "res://sim/econ/firms.gd":
	var pq := {}        # fid -> Array of closed-quarter profits, oldest first
	var rq := {}        # fid -> Array of closed-quarter revenues, oldest first
	var eq := {}        # fid -> book equity, mills
	var ser := {}       # fid -> founding serial
	var dead := {}      # fid -> status override (DE.FS_*)
	var stake := {}     # fid -> government stake bp
	var dirs := {}      # fid -> {"kind", "arg"}
	var next_ser := 1
	var nm: Array = []
	var hold := false   # true: the real per-firm day work (payroll, the quarter review with tax and dividends,
	                    # distress) is skipped, so the doubled profits never leak into the real lifecycle

	func daily_slice(slot: int) -> void:
		if not hold:
			super(slot)

	func create(p_kind: String, p_cell: int, p_owner_pool: int) -> int:
		var fid: int = super(p_kind, p_cell, p_owner_pool)
		if fid >= 0:
			ser[fid] = next_ser
			next_ser += 1
			dead.erase(fid)
		return fid

	func status_of(fid: int) -> int:
		if dead.has(fid):
			return int(dead[fid])
		return super(fid)

	func serial_of(fid: int) -> int:
		return int(ser.get(fid, -1))

	func name_of(fid: int) -> String:
		return String(nm[fid % nm.size()]) if nm.size() > 0 else "Firm %d" % fid

	func profit_q(fid: int, back: int) -> int:
		var a: Array = pq.get(fid, [])
		var i: int = a.size() - 1 - back
		return int(a[i]) if i >= 0 else 0

	func rev_q(fid: int, back: int) -> int:
		var a: Array = rq.get(fid, [])
		var i: int = a.size() - 1 - back
		return int(a[i]) if i >= 0 else 0

	func equity(fid: int) -> int:
		return int(eq.get(fid, 0)) + econ().ledger.bal(DE.ACC_FIRM + fid)

	func capital(_fid: int) -> int:
		return 0

	func gov_stake(fid: int) -> int:
		return int(stake.get(fid, 0))

	func set_gov_stake(fid: int, bp: int, _cause: int) -> void:
		stake[fid] = bp

	func directive(fid: int) -> Dictionary:
		return dirs.get(fid, {"kind": DIR_NONE, "arg": 0})

	func set_directive(fid: int, p_kind: int, p_arg: int) -> void:
		dirs[fid] = {"kind": p_kind, "arg": p_arg}

## Stats double: indicators the test forces (GDP, CPI, inflation ...), the rest from L2's stats.
class StatsD extends "res://sim/econ/stats.gd":
	var force := {}
	func indicator(id: int) -> int:
		if force.has(id):
			return int(force[id])
		return super(id)

# --- helpers ---------------------------------------------------------------------------------------------------

## Installs module m as e.<key> (and in the facade's module list) before the charter.
func _swap(e, key: String, m) -> void:
	var old = e.get(key)
	var i: int = e._mods.find(old)
	e._mods[i] = m
	e.set(key, m)
	m.bind(e)

## A chartered facade with the firms and stats doubles installed.
func _econ(seed: int = 5, pop: int = 3000) -> Array:
	var host = Host.new(seed, pop)
	var e = Econ.new()
	e.debug_checks = true
	var fd = FirmsD.new()
	fd.nm = NAMES
	_swap(e, "firms", fd)
	_swap(e, "stats", StatsD.new())
	var why: String = e.charter(host.colony.econ_charter_input(), 0)
	return [e, host, why]

## A profitable ACTIVE firm: profit p per quarter for 4 closed quarters, revenue 4p, book equity eq (+ its cash).
func _firm(e, kind: String, p: int, eq: int) -> int:
	var fid: int = e.firms.create(kind, 0, DE.ACC_HH + DE.Cls.OWN)
	e.firms.activate(fid, 1)
	e.firms.pq[fid] = [p, p, p, p]
	e.firms.rq[fid] = [4 * p, 4 * p, 4 * p, 4 * p]
	e.firms.eq[fid] = eq
	return fid

## Runs the exchange's day hooks for days d0..d1-1 the way the facade does (day, then at quarter end the firms'
## quarter close = on_q(q), then exchange.quarter(q)).
func _days(e, d0: int, d1: int, on_q: Callable = Callable()) -> void:
	for d in range(d0, d1):
		e.exchange.day(d)
		e.fx.day(d)
		if (d + 1) % DE.QUARTER_DAYS == 0:
			var q: int = d / DE.QUARTER_DAYS
			if on_q.is_valid():
				on_q.call(q)
			e.exchange.quarter(q)

## 16 profitable private firms, a firm loan, GDP forced well past the bar; run to day 27 (opens at the quarter that
## ends on day 26, the first after two years). Returns [e, ids].
func _open_econ(seed: int = 5) -> Array:
	var r: Array = _econ(seed, 3000)
	var e = r[0]
	var ids: Array = []
	for i in 16:
		ids.append(_firm(e, KINDS[i % KINDS.size()], 3000000 + 100000 * i, 50000000 + 1000000 * i))
	e.ledger.lend(DE.ACC_FIRM + int(ids[0]), 1000000, DE.Cause.NONE)
	e.stats.force[DE.Ind.GDP_Y] = 1000000000000000
	_days(e, 0, 27)
	return [e, ids]

func _news(e, kind: int, subject: int = -999, from_seq: int = 0) -> Array:
	var out: Array = []
	for it in e.news.since(from_seq):
		if int(it.kind) == kind and (subject == -999 or int(it.subject) == subject):
			out.append(it)
	return out

func _listed_ids(e) -> Array:
	var out: Array = []
	for fid in e.firms.n:
		if e.exchange.listed(fid):
			out.append(fid)
	return out

## Fails the test (instead of crashing on the stub) when the exchange did not open.
func _need_open(t, e) -> bool:
	t.check(e.exchange.open(), "exchange open")
	t.check(_listed_ids(e).size() > 0, "firms listed")
	return e.exchange.open() and _listed_ids(e).size() > 0

# --- currency --------------------------------------------------------------------------------------------------

func test_l5_currency_name_symbol_format(t) -> void:
	var r: Array = _econ(11, 500)
	var c = r[0].currency
	var names := {}
	var letters := RegEx.new()
	letters.compile("^[A-Z][a-z]{3,11}$")
	var sym_re := RegEx.new()
	sym_re.compile("^[A-Z]{3}$")
	for s in 24:
		c.generate(1000 + s * 7919)
		var n1: String = c.name()
		var s1: String = c.symbol()
		c.generate(1000 + s * 7919)
		t.check(c.name() == n1 and c.symbol() == s1, "same seed, same currency (%s)" % n1)
		t.check(letters.search(n1) != null, "pronounceable one-word name: '%s'" % n1)
		t.check(sym_re.search(s1) != null and s1[0] == n1[0], "symbol %s from %s" % [s1, n1])
		names[n1] = true
	t.check(names.size() >= 16, "seeds give varied names (%d of 24)" % names.size())
	c.generate(42)
	var sy: String = c.symbol()
	t.check(c.format(0) == "0.00 " + sy, "format 0: %s" % c.format(0))
	t.check(c.format(1234567) == "1,234.56 " + sy, "format thousands: %s" % c.format(1234567))
	t.check(c.format(-1500) == "-1.50 " + sy, "format negative: %s" % c.format(-1500))
	t.check(c.format(1000000000999) == "1,000,000,000.99 " + sy, "format billions: %s" % c.format(1000000000999))
	t.check(c.format(999) == "0.99 " + sy and c.format(-9) == "0.00 " + sy, "format small: %s / %s" % [c.format(999), c.format(-9)])
	var d: Dictionary = JSON.parse_string(JSON.stringify(c.to_dict()))
	var c2 = load("res://sim/econ/currency.gd").new()
	c2.from_dict(F.ints(d))
	t.check(c2.name() == c.name() and c2.symbol() == sy and JSON.stringify(c2.to_dict()) == JSON.stringify(c.to_dict()), "currency save idempotent")

# --- FX --------------------------------------------------------------------------------------------------------

func test_l5_fx_registry_ppp_and_real_rates(t) -> void:
	var r: Array = _econ(12, 500)
	var e = r[0]
	var fx = e.fx
	t.check(fx.rate_bp("terra") == DE.BP, "unknown currency trades at par")
	t.check(fx.has_method("register") and fx.has_method("set_macro"), "fx registry API")
	if not fx.has_method("register"):
		return
	e.stats.force[DE.Ind.CPI] = 10000
	e.stats.force[DE.Ind.INFL_BP] = 0
	t.check(fx.register("terra", "Terran Mark", "TRM", 20000, 10000, 400, 0) == "", "register terra")
	t.check(fx.register("terra", "Terran Mark", "TRM", 20000, 10000, 400, 0) != "", "duplicate refused")
	t.check(fx.rate_bp("terra") == 20000 and fx.rate_bp("vesta") == DE.BP, "registered rate / unknown par")
	e.bank.set_rate(400)
	_days(e, 0, 3)
	t.check(fx.rate_bp("terra") == 20000, "same prices, same real rates: rate stays (%d)" % fx.rate_bp("terra"))
	# Their prices fall 20 %: one of theirs buys more, so it costs more of ours (PPP: 20000 / 0.8 = 25000).
	fx.set_macro("terra", 8000, 400, 0)
	_days(e, 3, 4)
	var r1: int = fx.rate_bp("terra")
	t.check(r1 > 20000 and r1 <= 20200, "moves at most 1 %%/day toward PPP (%d)" % r1)
	_days(e, 4, 40)
	t.check(absi(fx.rate_bp("terra") - 25000) <= 50, "reaches PPP 25000 (%d)" % fx.rate_bp("terra"))
	t.check(fx.convert(1000, "terra") == 2500, "convert 1 of theirs = 2.5 of ours (%d)" % fx.convert(1000, "terra"))
	# Their real rate 20 points above ours: capital flows there, our currency weakens (more of ours per theirs).
	fx.set_macro("terra", 8000, 2400, 0)
	_days(e, 40, 80)
	var hi: int = fx.rate_bp("terra")
	t.check(hi > 25500, "their higher real rate weakens ours (%d)" % hi)
	# Our inflation (real rate falls) weakens ours too; the step stays bounded.
	var d0: Dictionary = fx.to_dict()
	var fx2 = load("res://sim/econ/fx.gd").new()
	fx2.bind(e)
	fx2.from_dict(F.ints(JSON.parse_string(JSON.stringify(d0))))
	t.check(JSON.stringify(fx2.to_dict()) == JSON.stringify(d0) and fx2.rate_bp("terra") == hi, "fx save idempotent")
	t.check(fx.snapshot_part().has("rates") and (fx.snapshot_part().rates as Array).size() == 1, "fx snapshot")

# --- exchange ------------------------------------------------------------------------------------------------

func test_l5_exchange_opens_only_when_big_enough(t) -> void:
	# A small town: 16 profitable firms but 500 citizens -> stays closed for 4 years.
	var a: Array = _econ(5, 500)
	var es = a[0]
	for i in 16:
		_firm(es, KINDS[i % KINDS.size()], 3000000, 50000000)
	es.ledger.lend(DE.ACC_FIRM + 0, 1000000, DE.Cause.NONE)
	es.stats.force[DE.Ind.GDP_Y] = 1000000000000000
	_days(es, 0, 48)
	t.check(not es.exchange.open(), "500 citizens: no exchange")
	# Big enough town but the economy's output is small -> closed.
	var b: Array = _econ(5, 3000)
	var eb = b[0]
	for i in 16:
		_firm(eb, KINDS[i % KINDS.size()], 3000000, 50000000)
	eb.ledger.lend(DE.ACC_FIRM + 0, 1000000, DE.Cause.NONE)
	eb.stats.force[DE.Ind.GDP_Y] = 1000
	_days(eb, 0, 48)
	t.check(not eb.exchange.open(), "tiny GDP: no exchange")
	# Too few firms -> closed.
	var c: Array = _econ(5, 3000)
	var ec = c[0]
	for i in 6:
		_firm(ec, KINDS[i % KINDS.size()], 3000000, 50000000)
	ec.ledger.lend(DE.ACC_FIRM + 0, 1000000, DE.Cause.NONE)
	ec.stats.force[DE.Ind.GDP_Y] = 1000000000000000
	_days(ec, 0, 48)
	t.check(not ec.exchange.open(), "6 firms: no exchange")
	# Everything past the bar: opens at the first quarter after two years, logs EXCHANGE_OPEN, lists firms.
	var o: Array = _open_econ(5)
	var e = o[0]
	t.check(e.exchange.open(), "big economy: exchange open by day 27")
	var op: Array = _news(e, DE.NewsKind.EXCHANGE_OPEN)
	t.check(op.size() == 1, "one EXCHANGE_OPEN record (%d)" % op.size())
	if op.size() == 1:
		t.check(int(op[0].a) == _listed_ids(e).size() and int(op[0].a) > 0 and int(op[0].b) == DE.INDEX_BASE, "open record: listed %d, index %d" % [op[0].a, op[0].b])
	var o2: Array = _econ(5, 3000)
	var e2 = o2[0]
	for i in 16:
		_firm(e2, KINDS[i % KINDS.size()], 3000000, 50000000)
	e2.ledger.lend(DE.ACC_FIRM + 0, 1000000, DE.Cause.NONE)
	e2.stats.force[DE.Ind.GDP_Y] = 1000000000000000
	_days(e2, 0, 24)
	t.check(not e2.exchange.open(), "not before two years")
	t.check(e.exchange.index() == DE.INDEX_BASE and e.snapshot().exch.open == true, "index at base on the open day; snapshot")

func test_l5_ipo_conserves_money_and_raises_firm_cash(t) -> void:
	var r: Array = _econ(5, 3000)
	var e = r[0]
	var ids: Array = []
	for i in 16:
		ids.append(_firm(e, KINDS[i % KINDS.size()], 3000000 + 100000 * i, 50000000 + 1000000 * i))
	e.ledger.lend(DE.ACC_FIRM + int(ids[0]), 1000000, DE.Cause.NONE)
	e.stats.force[DE.Ind.GDP_Y] = 1000000000000000
	_days(e, 0, 26)
	var own0: int = e.ledger.bal(DE.ACC_HH + DE.Cls.OWN)
	var cash0 := {}
	for fid in ids:
		cash0[fid] = e.ledger.bal(DE.ACC_FIRM + fid)
	var m0: int = e.ledger.money_supply()
	var s0: int = e.news.seq()
	_days(e, 26, 27)
	if not _need_open(t, e):
		return
	t.check(e.ledger.check().is_empty(), "I1 holds after the IPOs: %s" % [e.ledger.check()])
	t.check(e.ledger.money_supply() == m0, "IPOs create no money")
	var raised := 0
	for fid in _listed_ids(e):
		var got: int = e.ledger.bal(DE.ACC_FIRM + fid) - int(cash0[fid])
		raised += got
		t.check(got > 0, "firm %d raised cash (%d)" % [fid, got])
		var st: Dictionary = e.exchange.stock(fid)
		t.check(int(st.shares) > 0 and int(st.price) > 0, "stock %d: %d shares at %d" % [fid, st.shares, st.price])
		var ln: Array = _news(e, DE.NewsKind.LISTING, fid, s0)
		t.check(ln.size() == 1 and int(ln[0].a) == int(st.shares) and int(ln[0].b) == int(st.price), "LISTING record for %d" % fid)
	t.check(raised > 0 and own0 - e.ledger.bal(DE.ACC_HH + DE.Cls.OWN) == raised, "owners paid exactly what firms raised (%d)" % raised)
	t.check(e.ledger.flow(DE.Tag.EQUITY_IN, DE.PER_DAY) == raised, "EQUITY_IN flow = raised")
	# Largest book equity lists first.
	t.check(e.exchange.listed(int(ids[15])) and not e.exchange.listed(int(ids[0])), "biggest firms list first")
	t.check(e.inv_fail == 0, "no invariant failures")

func test_l5_price_follows_earnings_and_rate(t) -> void:
	var a: Array = _open_econ(7)
	var b: Array = _open_econ(7)
	var c: Array = _open_econ(7)
	var ea = a[0]
	var eb = b[0]
	var ec = c[0]
	if not _need_open(t, ea):
		return
	var fid: int = int(a[1][15])
	# Let the IPO discount close first (the price starts IPO_DISC under value and climbs ~2-3 %/day for a week):
	# a shock on the day after the IPO would net against that climb and test the discount, not the shock.
	for x in [ea, eb, ec]:
		_days(x, 27, 33)
	var p0: int = ea.exchange.share_price(fid)
	t.check(eb.exchange.share_price(fid) == p0 and ec.exchange.share_price(fid) == p0, "three identical starts")
	# B: this firm's earnings jump 40 % from the next quarter on. C: the policy rate goes up 4 points.
	var up := func(q: int) -> void:
		var p: int = int(eb.firms.pq[fid][-1])
		eb.firms.pq[fid].append(p * 140 / 100 if q == 11 else p)
		eb.firms.rq[fid].append(int(eb.firms.rq[fid][-1]))
	ec.bank.set_rate(ec.bank.rate_bp() + 400)
	var s0: int = ec.news.seq()
	_days(ec, 33, 34)
	var why: Array = ec.exchange.explain_move(fid)
	t.check(why.size() > 0 and int(why[0].cause) == DE.Cause.RATE, "day after the hike: the rate is the top cause %s" % [why])
	t.check(ec.exchange.share_price(fid) < p0, "rate up: price down the next day (%d < %d)" % [ec.exchange.share_price(fid), p0])
	var why_i: Array = ec.exchange.why_index()
	t.check(why_i.size() > 0 and int(why_i[0].cause) == DE.Cause.RATE, "index fell for the rate %s" % [why_i])
	var moves: Array = _news(ec, DE.NewsKind.STOCK_MOVE, -999, s0)
	t.check(moves.size() > 0 and int(moves[0].cause) == DE.Cause.RATE and int(moves[0].mag_bp) < 0, "STOCK_MOVE blames the rate %s" % [moves.slice(0, 1)])
	_days(ea, 33, 51)
	_days(eb, 33, 51, up)
	_days(ec, 34, 51)
	var pa: int = ea.exchange.share_price(fid)
	var pb: int = eb.exchange.share_price(fid)
	var pc: int = ec.exchange.share_price(fid)
	t.check(pb > pa * 120 / 100, "earnings +40 %%: price higher (%d vs %d)" % [pb, pa])
	t.check(pc < pa * 85 / 100, "rate +4 pts: price lower (%d vs %d)" % [pc, pa])
	t.check(ec.exchange.index() < ea.exchange.index() and eb.exchange.index() > ea.exchange.index(), "index follows (%d / %d / %d)" % [ea.exchange.index(), eb.exchange.index(), ec.exchange.index()])

## The run-up: earnings +15 %/quarter for 6 quarters; then a quarter 40 % lower (a miss against what the price implied).
func _bubble_run(seed: int) -> Dictionary:
	var o: Array = _open_econ(seed)
	var e = o[0]
	var out := {"ok": e.exchange.open(), "px": [], "fair": [], "e": e}
	if not out.ok:
		return out
	var fid: int = int(o[1][15])
	out["fid"] = fid
	var on_q := func(q: int) -> void:
		var p: int = int(e.firms.pq[fid][-1])
		var rv: int = int(e.firms.rq[fid][-1])
		if q >= 9 and q <= 14:
			p = p * 115 / 100
			rv = rv * 115 / 100
		elif q == 15:
			p = p * 60 / 100
			rv = rv * 85 / 100
		e.firms.pq[fid].append(p)
		e.firms.rq[fid].append(rv)
	for d in range(27, 66):
		if d == 48:
			out["seq_miss"] = e.news.seq()
		_days(e, d, d + 1, on_q)
		out.px.append(e.exchange.share_price(fid))
		out.fair.append(int(e.exchange.stock(fid).fair))
	return out

func test_l5_bubble_bursts_on_earnings_miss(t) -> void:
	var r: Dictionary = _bubble_run(9)
	t.check(r.ok, "exchange open")
	if not r.ok:
		return
	var e = r.e
	var fid: int = r.fid
	var px: Array = r.px
	var fair: Array = r.fair
	var miss_i := 48 - 27              # px[miss_i] = close of day 48: the first price after the quarter-15 report (the
	                                   # miss, filed at day 47's end; reports reach the prices the next day)
	var peak := 0
	var peak_i := 0
	var over := 0
	for i in miss_i:
		if int(px[i]) > peak:
			peak = int(px[i])
			peak_i = i
		over = maxi(over, F.ratio_bp(int(px[i]) - int(fair[i]), int(fair[i])))
	t.check(peak > int(px[0]) * 150 / 100, "run-up: price %d -> peak %d" % [px[0], peak])
	t.check(over >= 1000, "bubble: price ran >= 10 %% above fundamental value (max %d bp)" % over)
	var low := peak
	for i in range(miss_i, mini(miss_i + 10, px.size())):
		low = mini(low, int(px[i]))
	t.check(low <= peak * 70 / 100, "burst: -30 %% or more within 10 days of the miss (peak %d, low %d)" % [peak, low])
	var falls: Array = []
	for it in _news(e, DE.NewsKind.STOCK_MOVE, fid, int(r.seq_miss)):
		if int(it.mag_bp) < 0:
			falls.append(it)
	t.check(falls.size() > 0 and int(falls[0].cause) == DE.Cause.EARNINGS, "first fall after the miss is blamed on earnings %s" % [falls.slice(0, 1)])
	t.check(peak_i < miss_i, "peak before the miss")
	# Same script, same path: no randomness anywhere.
	var r2: Dictionary = _bubble_run(9)
	t.check(r2.px == px and r2.fair == fair, "deterministic price path")
	t.check(e.inv_fail == 0 and e.ledger.check().is_empty(), "invariants hold")

## v0.2.0 QA bug 2: a Buy / Sell through apply_command (the UI's path) refreshes econ.snapshot() at once, not at the
## next econ hour (the share levers return early from _dispatch, past its _snap_dirty line).
func test_l5_snapshot_refreshes_after_share_command(t) -> void:
	var o: Array = _open_econ(5)
	var e = o[0]
	if not _need_open(t, e):
		return
	var fid: int = int(o[1][15])
	t.check(_snap_gov_pct(e, fid) == 0, "snapshot: no stake before the buy")
	var n: int = int(e.exchange.stock(fid).shares) / 5
	var res: String = e.apply_command(CE.buy_shares(0, fid, n), null)
	t.check(res == "", "buy through apply_command: " + res)
	var st: int = int(e.exchange.stock(fid).gov_pct)
	t.check(st > 0 and _snap_gov_pct(e, fid) == st, "snapshot shows the new stake now: %d bp (exchange %d)" % [_snap_gov_pct(e, fid), st])
	res = e.apply_command(CE.sell_shares(0, fid, n), null)
	t.check(res == "" and _snap_gov_pct(e, fid) == int(e.exchange.stock(fid).gov_pct), "and after the sell: " + res)
	t.check(e.apply_command(CE.buy_shares(0, int(o[1][0]), 10), null) != "", "a refused command still refuses")

static func _snap_gov_pct(e, fid: int) -> int:
	for row in e.snapshot().get("exch", {}).get("stocks", []):
		if int(row.fid) == fid:
			return int(row.gov_pct)
	return -1

func test_l5_gov_buy_sell_conserve_and_move_stake(t) -> void:
	var o: Array = _open_econ(5)
	var e = o[0]
	if not _need_open(t, e):
		return
	var fid: int = int(o[1][15])
	var ex = e.exchange
	t.check(ex.buy_shares(int(o[1][0]), 10) != "", "refused: not listed")
	var st: Dictionary = ex.stock(fid)
	var sh: int = st.shares
	var p0: int = st.price
	var g0: int = e.ledger.bal(DE.ACC_GOV)
	var w0: int = e.ledger.bal(DE.ACC_HH + DE.Cls.OWN)
	var m0: int = e.ledger.money_supply()
	var n: int = sh / 5
	var s0: int = e.news.seq()
	var res: String = ex.buy_shares(fid, n)
	t.check(res == "", "buy 20 %: " + res)
	var paid: int = g0 - e.ledger.bal(DE.ACC_GOV)
	t.check(paid > n * p0, "paid above the pre-trade price (impact): %d > %d" % [paid, n * p0])
	t.check(e.ledger.bal(DE.ACC_HH + DE.Cls.OWN) - w0 == paid and e.ledger.money_supply() == m0, "GOV -> owners, conserved")
	t.check(e.ledger.flow(DE.Tag.SHARE_TRADE, DE.PER_DAY) == paid, "SHARE_TRADE flow")
	var stake: int = e.firms.gov_stake(fid)
	t.check(stake == n * DE.BP / sh and int(ex.stock(fid).gov_pct) == stake, "stake %d bp" % stake)
	var cs: Array = _news(e, DE.NewsKind.CONTROL_STAKE, fid, s0)
	t.check(cs.size() == 1 and int(cs[0].a) == stake and int(cs[0].b) == paid and int(cs[0].cause) == DE.Cause.PLAYER, "CONTROL_STAKE logged %s" % [cs])
	t.check(ex.share_price(fid) > p0, "buying lifted the price")
	_days(e, 27, 30)
	var g1: int = e.ledger.bal(DE.ACC_GOV)
	var w1: int = e.ledger.bal(DE.ACC_HH + DE.Cls.OWN)
	var p1: int = ex.share_price(fid)
	t.check(ex.sell_shares(fid, n / 2) == "", "sell half")
	var got: int = e.ledger.bal(DE.ACC_GOV) - g1
	t.check(got > 0 and got < (n / 2) * p1 and w1 - e.ledger.bal(DE.ACC_HH + DE.Cls.OWN) == got, "sold below the price (impact), conserved")
	t.check(e.firms.gov_stake(fid) == (n - n / 2) * DE.BP / sh, "stake down")
	t.check(ex.sell_shares(fid, sh) == "" and e.firms.gov_stake(fid) == 0, "sell the rest (capped at holdings)")
	t.check(ex.sell_shares(fid, 1) != "", "refused: holds none")
	# No cash: the treasury cannot pay.
	var keep: int = e.ledger.bal(DE.ACC_GOV)
	e.ledger.transfer(DE.ACC_GOV, DE.ACC_HH + DE.Cls.LAB, keep, DE.Tag.MISC, DE.Cause.NONE)
	t.check(ex.buy_shares(fid, 10) != "", "refused: no cash")
	e.ledger.transfer(DE.ACC_HH + DE.Cls.LAB, DE.ACC_GOV, keep, DE.Tag.MISC, DE.Cause.NONE)
	# No float: the state already owns every share.
	t.check(ex.buy_shares(fid, sh * 2) == "" and e.firms.gov_stake(fid) == DE.BP, "buy all (capped at the float)")
	t.check(ex.buy_shares(fid, 1) != "", "refused: no float")
	t.check(e.ledger.check().is_empty() and e.inv_fail == 0, "I1 after trades")
	var closed: Array = _econ(5, 3000)
	t.check(closed[0].exchange.buy_shares(0, 1) != "" and closed[0].exchange.sell_shares(0, 1) != "", "refused: closed")

func test_l5_control_gates_directives(t) -> void:
	var o: Array = _open_econ(5)
	var e = o[0]
	if not _need_open(t, e):
		return
	var ex = e.exchange
	var fid: int = int(o[1][14])
	var dj := {"kind": "jobs", "arg": 40}
	t.check(ex.set_directive(fid, dj) != "", "refused without control")
	var sh: int = ex.stock(fid).shares
	t.check(ex.buy_shares(fid, sh * 4 / 10) == "", "buy 40 %")
	t.check(ex.set_directive(fid, dj) != "", "40 % is not control")
	var s0: int = e.news.seq()
	t.check(ex.buy_shares(fid, sh / 10 + 1) == "", "buy past 50 %")
	t.check(e.firms.gov_stake(fid) >= 5000, "control stake %d" % e.firms.gov_stake(fid))
	var cs: Array = _news(e, DE.NewsKind.CONTROL_STAKE, fid, s0)
	t.check(cs.size() == 1 and int(cs[0].a) >= 5000, "CONTROL_STAKE at the control line")
	t.check(ex.set_directive(fid, {"kind": "warp", "arg": 0}) != "", "unknown directive refused")
	t.check(ex.set_directive(fid, {"kind": "payout", "arg": 20000}) != "", "payout over 100 % refused")
	t.check(ex.set_directive(fid, dj) == "", "directive accepted under control")
	var dv: Dictionary = e.firms.directive(fid)
	t.check(int(dv.kind) == e.firms.DIR_JOBS and int(dv.arg) == 40, "firms.set_directive called %s" % [dv])
	t.check(_news(e, DE.NewsKind.POLICY_CHANGE, e.news.POL_DIRECTIVE, s0).size() == 1, "directive logged")
	t.check(ex.sell_shares(fid, sh / 5) == "" and e.firms.gov_stake(fid) < 5000, "sell below control")
	t.check(int(e.firms.directive(fid).kind) == e.firms.DIR_NONE, "losing control clears the directive")
	t.check(ex.set_directive(fid, dj) != "", "refused again")

func test_l5_delist_on_bankruptcy_and_fid_reuse(t) -> void:
	var o: Array = _open_econ(5)
	var e = o[0]
	if not _need_open(t, e):
		return
	var ex = e.exchange
	var a: int = int(o[1][15])
	var b: int = int(o[1][14])
	t.check(ex.buy_shares(a, 100) == "", "state holds some shares")
	_days(e, 27, 28)
	var m0: int = e.ledger.money_supply()
	var g0: int = e.ledger.bal(DE.ACC_GOV)
	var w0: int = e.ledger.bal(DE.ACC_HH + DE.Cls.OWN)
	var i0: int = ex.index()
	var s0: int = e.news.seq()
	e.firms.dead[a] = DE.FS_LIQUIDATING
	e.firms.status[a] = DE.FS_LIQUIDATING
	_days(e, 28, 29)
	t.check(not ex.listed(a) and ex.stock(a).is_empty() and ex.share_price(a) == 0, "bankrupt firm delisted")
	t.check(e.ledger.money_supply() == m0 and e.ledger.bal(DE.ACC_GOV) == g0 and e.ledger.bal(DE.ACC_HH + DE.Cls.OWN) == w0, "value vanished, no money moved")
	var mv: Array = _news(e, DE.NewsKind.STOCK_MOVE, a, s0)
	t.check(mv.size() == 1 and int(mv[0].b) == 0 and int(mv[0].mag_bp) == -DE.BP and int(mv[0].cause) == DE.Cause.BANKRUPTCY, "delisting logged %s" % [mv])
	t.check(absi(ex.index() - i0) * 10 < i0, "index re-based, not wiped (%d -> %d)" % [i0, ex.index()])
	t.check(ex.buy_shares(a, 1) != "", "cannot buy a delisted firm")
	# Fid reuse: a new firm got b's slot (new serial) -> the old listing is gone.
	e.firms.ser[b] = 9999
	_days(e, 29, 30)
	t.check(not ex.listed(b), "reused fid delisted")
	t.check(e.ledger.check().is_empty(), "I1")

func test_l5_save_load_idempotent_and_deterministic(t) -> void:
	var o: Array = _open_econ(13)
	var e = o[0]
	if not _need_open(t, e):
		return
	var fid: int = int(o[1][15])
	t.check(e.exchange.buy_shares(fid, 500) == "", "a trade before saving")
	_days(e, 27, 33)
	var txt := JSON.stringify(e.to_dict())
	var o2: Array = _econ(13, 3000)
	var e2 = o2[0]
	for k in ["pq", "rq", "eq", "ser", "dead", "stake", "dirs"]:
		e2.firms.set(k, e.firms.get(k).duplicate(true))
	e2.stats.force = e.stats.force.duplicate()
	e2.from_dict(JSON.parse_string(txt))
	t.check(JSON.stringify(e2.exchange.to_dict()) == JSON.stringify(e.exchange.to_dict()), "I13: exchange load -> same save")
	t.check(e2.canonical() == e.canonical(), "I13: whole econ identical")
	var s2: Dictionary = e2.snapshot().exch
	t.check(s2.open and (s2.stocks as Array).size() == _listed_ids(e).size() and s2.has("index") and s2.has("ticker"), "snapshot rebuilt after load")
	var grow := func(q: int, ee) -> void:
		for f in [fid]:
			ee.firms.pq[f].append(int(ee.firms.pq[f][-1]) * 110 / 100)
			ee.firms.rq[f].append(int(ee.firms.rq[f][-1]) * 110 / 100)
	_days(e, 33, 50, grow.bind(e))
	_days(e2, 33, 50, grow.bind(e2))
	t.check(JSON.stringify(e2.exchange.to_dict()) == JSON.stringify(e.exchange.to_dict()) and e2.exchange.index() == e.exchange.index(), "same future after load (index %d / %d)" % [e.exchange.index(), e2.exchange.index()])

## Lane exchange-cols: the snapshot carries what the Exchange page reads (eps, prev, hist[], div_bp once a review
## is noted, gov_shares, directive under control); hist has shape after some days; dvq/dvn save and load, and an
## older save (rows without the two new fields) loads with no dividend record ("-" on the page).
func test_l5_snapshot_carries_page_columns(t) -> void:
	var o: Array = _open_econ(13)
	var e = o[0]
	if not _need_open(t, e):
		return
	var ids: Array = _listed_ids(e)
	var fid: int = int(ids[0])
	var grow := func(q: int, ee) -> void:
		for f in ids:
			ee.firms.pq[f].append(int(ee.firms.pq[f][-1]) * (100 + 3 * (q % 5)) / 100)
			ee.firms.rq[f].append(int(ee.firms.rq[f][-1]) * 105 / 100)
	_days(e, 27, 40, grow.bind(e))
	var st: Dictionary = {}
	for s0 in e.snapshot().exch.stocks:
		if int(s0.fid) == fid:
			st = s0
	t.check(not st.is_empty(), "stock in the snapshot")
	if st.is_empty():
		return
	var ex = e.exchange
	t.check(st.has("eps") and int(st.eps) == int(ex.e_ttm[fid]) / maxi(1, int(ex.sh[fid])) and int(st.eps) > 0, "eps = ttm earnings / shares (%s)" % str(st.get("eps")))
	t.check(st.has("prev") and int(st.prev) == int(ex.pxc[fid]) and int(st.prev) > 0, "prev = last close (%s)" % str(st.get("prev")))
	t.check(int(st.get("gov_shares", -1)) == int(ex.gsh[fid]), "gov_shares sent")
	var h: Array = st.get("hist", [])
	var seen := {}
	for v in h:
		seen[int(v)] = true
	t.check(h.size() >= 10 and seen.size() > 1, "hist has shape: %d points, %d distinct" % [h.size(), seen.size()])
	t.check(int(h[h.size() - 1]) == int(ex.hist[fid * Exch.HIST_D + int(ex.last_d) % Exch.HIST_D]), "hist ends at the last close")
	t.check(not st.has("div_bp"), "no dividend record yet: div_bp absent (page shows -)")
	# A quarter review paid 1 % of the market value: yield 4 %/yr.
	var cap: int = int(ex.px[fid]) * int(ex.sh[fid])
	ex.note_dividend(fid, cap / 100)
	ex.note_dividend(int(ids[1]), 0)
	var stocks: Array = ex.snapshot_part().stocks
	var by := {}
	for s1 in stocks:
		by[int(s1.fid)] = s1
	t.check(int(by[fid].get("div_bp", -1)) == 400, "dividend yield 4%% (%s)" % str(by[fid].get("div_bp")))
	t.check(int(by[int(ids[1])].get("div_bp", -1)) == 0, "a review without a dividend: 0%, known")
	ex.note_dividend(-1, 5)
	ex.note_dividend(e.firms.n + 50, 5)
	# Save / load keeps it; an older save (rows without dvq / dvn) loads with no dividend record.
	var d: Dictionary = JSON.parse_string(JSON.stringify(e.to_dict()))
	var o2: Array = _econ(13, 3000)
	var e2 = o2[0]
	for k in ["pq", "rq", "eq", "ser", "dead", "stake", "dirs"]:
		e2.firms.set(k, e.firms.get(k).duplicate(true))
	e2.stats.force = e.stats.force.duplicate()
	e2.from_dict(d)
	t.check(JSON.stringify(e2.exchange.to_dict()) == JSON.stringify(ex.to_dict()) and e2.exchange.div_bp(fid) == 400, "dividend saved and loaded")
	var old: Dictionary = JSON.parse_string(JSON.stringify(e.to_dict()))
	var xs: Dictionary = old.get("exch", old.get("exchange", {}))
	t.check(xs.has("stocks"), "found the exchange part in the save")
	var rows: Array = xs.get("stocks", [])
	var ndrop: int = Exch._STOCK.find("dvq")
	for r in rows:
		(r as Array).remove_at(1 + ndrop)
		(r as Array).remove_at(1 + ndrop)
	var o3: Array = _econ(13, 3000)
	var e3 = o3[0]
	for k in ["pq", "rq", "eq", "ser", "dead", "stake", "dirs"]:
		e3.firms.set(k, e.firms.get(k).duplicate(true))
	e3.stats.force = e.stats.force.duplicate()
	e3.from_dict(old)
	var x3 = e3.exchange
	t.check(x3.div_bp(fid) == -1 and x3.px[fid] == ex.px[fid] and x3.qh[fid * Exch.QH] == ex.qh[fid * Exch.QH] and x3.rqs[fid] == ex.rqs[fid], "old save: no dividend record, the rest intact")
	var st3: Dictionary = {}
	for s3 in e3.exchange.snapshot_part().stocks:
		if int(s3.fid) == fid:
			st3 = s3
	t.check(not st3.has("div_bp") and (st3.get("hist", []) as Array).size() == h.size(), "old save snapshot: div_bp absent, hist intact")

## Runs days d0..d1-1 with exchange.hour() every hour the way the facade orders it (hours 0..22, then the day end:
## day, quarter close, quarter; hour 23 after it, a no-op). Returns the most stocks priced in one hour.
func _days_hourly(e, d0: int, d1: int, on_q: Callable = Callable(), stop_h: int = -1) -> int:
	var most := 0
	for d in range(d0, d1):
		for k in DE.HOURS_PER_DAY - 1:
			if stop_h >= 0 and d * DE.HOURS_PER_DAY + k >= stop_h:
				return most
			var n0: int = e.exchange.pn if e.exchange.cur_d == d else 0
			e.exchange.hour(d * DE.HOURS_PER_DAY + k)
			most = maxi(most, int(e.exchange.pn) - n0)
		_days(e, d, d + 1, on_q)
		e.exchange.hour(d * DE.HOURS_PER_DAY + DE.HOURS_PER_DAY - 1)
	return most

func test_l5_hourly_spread_same_results(t) -> void:
	# The hours take the per-stock work off the day end; with the inputs fixed during the day (no other module runs
	# here) the result is identical to the day end doing it all, each stock priced exactly once a day.
	var a: Array = _open_econ(11)
	var b: Array = _open_econ(11)
	var ea = a[0]
	var eb = b[0]
	if not _need_open(t, ea):
		return
	var grow := func(q: int, ee) -> void:
		for f in [int(a[1][15]), int(a[1][3])]:
			ee.firms.pq[f].append(int(ee.firms.pq[f][-1]) * (112 if q % 2 == 0 else 95) / 100)
			ee.firms.rq[f].append(int(ee.firms.rq[f][-1]) * 105 / 100)
	ea.bank.set_rate(ea.bank.rate_bp() + 200)
	eb.bank.set_rate(eb.bank.rate_bp() + 200)
	_days(ea, 27, 45, grow.bind(ea))
	var most: int = _days_hourly(eb, 27, 45, grow.bind(eb))
	var nl: int = _listed_ids(ea).size()
	t.check(JSON.stringify(eb.exchange.to_dict().stocks) == JSON.stringify(ea.exchange.to_dict().stocks), "same stocks hourly or at the day end")
	t.check(eb.exchange.index() == ea.exchange.index() and eb.exchange.why_index() == ea.exchange.why_index(), "same index (%d / %d)" % [ea.exchange.index(), eb.exchange.index()])
	t.check(most <= (nl + 22) / 23 and most > 0, "at most ceil(%d / 23) stocks in one hour (%d)" % [nl, most])
	var once := true
	for fid in _listed_ids(eb):
		once = once and int(eb.exchange.pday[fid]) == 44
	t.check(once, "every listed stock priced on the last day")
	# A save between two hours resumes the same day: identical to the uninterrupted run.
	var c: Array = _open_econ(11)
	var ec = c[0]
	ec.bank.set_rate(ec.bank.rate_bp() + 200)
	_days_hourly(ec, 27, 45, grow.bind(ec), 40 * DE.HOURS_PER_DAY + 9)
	t.check(int(ec.exchange.pn) > 0 and int(ec.exchange.pn) < nl, "saved mid-day (%d of %d priced)" % [ec.exchange.pn, nl])
	var sv: Dictionary = JSON.parse_string(JSON.stringify(ec.exchange.to_dict()))
	ec.exchange.from_dict(sv)
	for k in range(9, DE.HOURS_PER_DAY - 1):
		ec.exchange.hour(40 * DE.HOURS_PER_DAY + k)
	_days(ec, 40, 41, grow.bind(ec))
	_days_hourly(ec, 41, 45, grow.bind(ec))
	t.check(JSON.stringify(ec.exchange.to_dict()) == JSON.stringify(eb.exchange.to_dict()), "mid-day save/load: same future")

func test_l5_hours_through_the_facade(t) -> void:
	# The real schedule (econ.hour): stub/L3 firms with no data never open an exchange and break nothing.
	var host = Host.new(3, 3000)
	var plain = Econ.new()
	plain.debug_checks = true
	plain.charter(host.colony.econ_charter_input(), 0)
	for i in 24 * 6:
		plain.hour(host)
	var sp: Dictionary = plain.snapshot().exch
	t.check(sp.open == false and (sp.stocks as Array).is_empty() and plain.exchange.index() == DE.INDEX_BASE, "no firms, no exchange")
	t.check(plain.inv_fail == 0, "invariants (%s)" % plain.inv_first)
	# With the doubles and forced GDP the exchange opens through the facade schedule and the snapshot carries it.
	var r: Array = _econ(5, 3000)
	var e = r[0]
	var h2 = r[1]
	# The real firms.gd under the double would run its quarter review on the doubled profits (tax and dividends
	# paid from cash these firms never had) and bankrupt them within days: hold the per-firm day work.
	e.firms.hold = true
	for i in 16:
		_firm(e, KINDS[i % KINDS.size()], 3000000 + 100000 * i, 50000000 + 1000000 * i)
	e.ledger.lend(DE.ACC_FIRM + 0, 1000000, DE.Cause.NONE)
	e.stats.force[DE.Ind.GDP_Y] = 1000000000000000
	for i in 24 * 28:
		e.hour(h2)
	var s: Dictionary = e.snapshot()
	t.check(e.exchange.open() and s.exch.open, "opened through econ.hour")
	t.check((s.exch.stocks as Array).size() > 0 and s.exch.has("index") and s.exch.has("ticker"), "snapshot exch keys")
	t.check(s.ind.stock_index == e.exchange.index(), "stats reads the index (%d)" % s.ind.stock_index)
	t.check(e.inv_fail == 0, "invariants (%s)" % e.inv_first)

const Prof = preload("res://tools/econ_prof_rest.gd")   # calib_mix_us / scaled_budget: wall-clock budgets scale with the runner

func test_l5_cpu_per_econ_hour_200_firms(t) -> void:
	var r: Array = _econ(5, 3000)
	var e = r[0]
	var ids: Array = []
	for i in 200:
		ids.append(_firm(e, KINDS[i % KINDS.size()], 2000000 + 10000 * i, 30000000 + 100000 * i))
	e.ledger.lend(DE.ACC_FIRM + 0, 1000000, DE.Cause.NONE)
	e.stats.force[DE.Ind.GDP_Y] = 1000000000000000
	var on_q := func(q: int) -> void:
		for fid in ids:
			var p: int = int(e.firms.pq[fid][-1])
			e.firms.pq[fid].append(p + (p / 50 if (q + fid) % 7 < 4 else -p / 40))
			e.firms.rq[fid].append(int(e.firms.rq[fid][-1]) + 1000 * ((q + fid) % 5))
	_days(e, 0, 60, on_q)
	var nl: int = _listed_ids(e).size()
	t.check(nl >= 30, "listed %d" % nl)
	# Time only the exchange and FX hooks (on_q stands in for L3's quarter close, which is L3's cost), on the facade's
	# hourly schedule: hours 0..22 carry the per-stock work, the day end the close.
	var us := 0
	var mx := 0
	var cals := PackedInt64Array([Prof.calib_mix_us()])
	var q_mx := PackedInt64Array()        # per quarter (3 days, its quarter end included): its biggest call; the check takes
	# the median: a slower call recurs every quarter, one preemption spike hits one quarter
	for d in range(60, 84):
		if d == 72:
			cals.append(Prof.calib_mix_us())
		var mx0 := mx
		mx = 0
		for k in DE.HOURS_PER_DAY - 1:
			var th := Time.get_ticks_usec()
			e.exchange.hour(d * DE.HOURS_PER_DAY + k)
			var dh := Time.get_ticks_usec() - th
			us += dh
			mx = maxi(mx, dh)
		var t0 := Time.get_ticks_usec()
		e.exchange.day(d)
		e.fx.day(d)
		var dt := Time.get_ticks_usec() - t0
		if (d + 1) % DE.QUARTER_DAYS == 0:
			on_q.call(d / DE.QUARTER_DAYS)
			var t1 := Time.get_ticks_usec()
			e.exchange.quarter(d / DE.QUARTER_DAYS)
			dt += Time.get_ticks_usec() - t1
		us += dt
		mx = maxi(mx, dt)
		e.exchange.hour(d * DE.HOURS_PER_DAY + DE.HOURS_PER_DAY - 1)
		if (d - 60) % DE.QUARTER_DAYS == 0:
			q_mx.append(0)
		q_mx[q_mx.size() - 1] = maxi(q_mx[q_mx.size() - 1], mx)
		mx = maxi(mx, mx0)
	var per_h: int = us / (24 * DE.HOURS_PER_DAY)
	cals.append(Prof.calib_mix_us())
	cals.sort()
	var cal: int = cals[1]
	var b_avg: int = Prof.scaled_budget(60, cal)
	var b_max: int = Prof.scaled_budget(300, cal)
	var dm := q_mx.duplicate()
	dm.sort()
	var mx_med: int = dm[dm.size() / 2]
	print("  L5 cpu: %d listed of 200 firms, %d us per econ hour, %d us max per call (median of the quarters' max %d; exchange hour/day/quarter + fx); calib_mix_us=%d budgets %d / %d" % [
		nl, per_h, mx, mx_med, cal, b_avg, b_max])
	t.check(per_h <= b_avg, "exchange <= %d us per econ hour (60 x runner calibration %d / %d): %d" % [b_avg, cal, Prof.CALIB_MIX_REF_US, per_h])
	t.check(mx_med <= b_max, "no exchange call over %d us (300 x runner calibration %d / %d; median of the quarters' biggest call %s): %d"
		% [b_max, cal, Prof.CALIB_MIX_REF_US, q_mx, mx_med])
	t.check(mx <= 2 * b_max, "no exchange call over %d us at all (2x the budget): %d" % [2 * b_max, mx])
