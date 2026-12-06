extends SceneTree
## Economy CPU profile per MODULE (lane econrest): charters a host_stub town, opens N active firms (create + activate,
## seeded with owners' equity), warms up, then times every scheduled hook of every module (thin timing subclasses
## installed in the facade before the charter) and every sim-tick slot. Nested calls count to the caller's hook.
##   <console exe> --headless --path . -s tools/econ_prof_rest.gd -- --pop=50000 --firms=200 --warm=288 --hours=576
## --list=N (48): after the warm-up the exchange is opened and lists up to N firms (every 2nd active one; 0 = closed).
## exchange.hour(h) is timed when something calls it (the facade, or the interim call in news.scan_hour).
## Prints "PROF <module> avg_us_per_hour=.. max_us_per_call=.." per module, "PROF total ..." and "PROF slot_max_us=..".
## CPU-heavy: run through cloudtest (tools/cloud_econrest.sh), not on Owen's laptop.

const DE = preload("res://sim/econ/defs_econ.gd")
const Econ = preload("res://sim/econ/econ.gd")
const Host = preload("res://sim/econ/host_stub.gd")

class P:
	static var tot := {}
	static var mx := {}
	static func add(k: String, dt: int) -> void:
		tot[k] = int(tot.get(k, 0)) + dt
		mx[k] = maxi(int(mx.get(k, 0)), dt)

class TMarket extends "res://sim/econ/market.gd":
	func clear_b2b_hour(h: int) -> void:
		var t := Time.get_ticks_usec(); super(h); P.add("market", Time.get_ticks_usec() - t)
	func update_prices_day(d: int) -> void:
		var t := Time.get_ticks_usec(); super(d); P.add("market", Time.get_ticks_usec() - t)
class THouseholds extends "res://sim/econ/households.gd":
	func consume_hour(h: int) -> void:
		var t := Time.get_ticks_usec(); super(h); P.add("households", Time.get_ticks_usec() - t)
	func day_close(d: int) -> void:
		var t := Time.get_ticks_usec(); super(d); P.add("households", Time.get_ticks_usec() - t)
class TLabor extends "res://sim/econ/labor.gd":
	func match_day(d: int) -> void:
		var t := Time.get_ticks_usec(); super(d); P.add("labor", Time.get_ticks_usec() - t)
class TStats extends "res://sim/econ/stats.gd":
	func hour_close(h: int) -> void:
		var t := Time.get_ticks_usec(); super(h); P.add("stats", Time.get_ticks_usec() - t)
	func year_close(y: int) -> void:
		var t := Time.get_ticks_usec(); super(y); P.add("stats", Time.get_ticks_usec() - t)
class TFirms extends "res://sim/econ/firms.gd":
	func apply_shock(k: int, s: int, m: int, d: int, c: int) -> void:
		var t := Time.get_ticks_usec(); super(k, s, m, d, c); P.add("firms", Time.get_ticks_usec() - t)
	func refresh_capacity(h: int) -> void:
		var t := Time.get_ticks_usec(); super(h); P.add("firms", Time.get_ticks_usec() - t)
	func produce_hour(h: int) -> void:
		var t := Time.get_ticks_usec(); super(h); P.add("firms", Time.get_ticks_usec() - t)
	func daily_slice(s: int) -> void:
		var t := Time.get_ticks_usec(); super(s); P.add("firms", Time.get_ticks_usec() - t)
	func pay_day(d: int) -> void:
		var t := Time.get_ticks_usec(); super(d); P.add("firms", Time.get_ticks_usec() - t)
	func quarter_close(q: int) -> void:
		var t := Time.get_ticks_usec(); super(q); P.add("firms", Time.get_ticks_usec() - t)
class TBank extends "res://sim/econ/bank.gd":
	func quarter_meeting(q: int) -> void:
		var t := Time.get_ticks_usec(); super(q); P.add("bank", Time.get_ticks_usec() - t)
	func day_close(d: int) -> void:
		var t := Time.get_ticks_usec(); super(d); P.add("bank", Time.get_ticks_usec() - t)
class TEntry extends "res://sim/econ/entry.gd":
	func quarter(q: int) -> void:
		var t := Time.get_ticks_usec(); super(q); P.add("entry", Time.get_ticks_usec() - t)
class TConstruction extends "res://sim/econ/construction.gd":
	func work_hour(h: int) -> void:
		var t := Time.get_ticks_usec(); super(h); P.add("construction", Time.get_ticks_usec() - t)
class TGov extends "res://sim/econ/government.gd":
	func day_payroll_tax(d: int) -> void:
		var t := Time.get_ticks_usec(); super(d); P.add("gov", Time.get_ticks_usec() - t)
	func day_close(d: int) -> void:
		var t := Time.get_ticks_usec(); super(d); P.add("gov", Time.get_ticks_usec() - t)
class TContracts extends "res://sim/econ/contracts.gd":
	func day(d: int) -> void:
		var t := Time.get_ticks_usec(); super(d); P.add("contracts", Time.get_ticks_usec() - t)
	func quarter(q: int) -> void:
		var t := Time.get_ticks_usec(); super(q); P.add("contracts", Time.get_ticks_usec() - t)
class TNews extends "res://sim/econ/news.gd":
	func scan_hour(h: int) -> void:
		var x0 := int(P.tot.get("exchange_hour", 0))
		var t := Time.get_ticks_usec(); super(h)
		P.add("news", Time.get_ticks_usec() - t - (int(P.tot.get("exchange_hour", 0)) - x0))   # less a nested exchange.hour
class TExchange extends "res://sim/econ/exchange.gd":
	func hour(h: int) -> void:
		var t := Time.get_ticks_usec(); super(h)
		var dt := Time.get_ticks_usec() - t
		P.add("exchange", dt); P.add("exchange_hour", dt)
	func day(d: int) -> void:
		var t := Time.get_ticks_usec(); super(d); P.add("exchange", Time.get_ticks_usec() - t)
	func quarter(q: int) -> void:
		var t := Time.get_ticks_usec(); super(q); P.add("exchange", Time.get_ticks_usec() - t)
class TFx extends "res://sim/econ/fx.gd":
	func day(d: int) -> void:
		var t := Time.get_ticks_usec(); super(d); P.add("fx", Time.get_ticks_usec() - t)
class TOfficials extends "res://sim/econ/officials.gd":
	func day(d: int) -> void:
		var t := Time.get_ticks_usec(); super(d); P.add("officials", Time.get_ticks_usec() - t)
	func quarter(q: int) -> void:
		var t := Time.get_ticks_usec(); super(q); P.add("officials", Time.get_ticks_usec() - t)

const ORDER := ["firms", "entry", "bank", "zoning", "construction", "gov", "contracts", "news", "exchange", "fx",
	"officials", "market", "households", "labor", "stats"]
const L3_L7 := ["firms", "entry", "bank", "construction", "gov", "contracts", "news", "exchange", "fx", "officials"]

func _install(e) -> void:
	# Same order as Econ._init's _mods: currency, market, labor, households, gov, bank, firms, entry, zoning,
	# construction, contracts, news, stats, exchange, fx, officials.
	e.market = TMarket.new(); e.labor = TLabor.new(); e.households = THouseholds.new(); e.gov = TGov.new()
	e.bank = TBank.new(); e.firms = TFirms.new(); e.entry = TEntry.new(); e.construction = TConstruction.new()
	e.contracts = TContracts.new(); e.news = TNews.new(); e.stats = TStats.new(); e.exchange = TExchange.new()
	e.fx = TFx.new(); e.officials = TOfficials.new()
	e._mods = [e.currency, e.market, e.labor, e.households, e.gov, e.bank, e.firms, e.entry, e.zoning, e.construction,
		e.contracts, e.news, e.stats, e.exchange, e.fx, e.officials]
	for m in e._mods:
		m.bind(e)
		m.reset()

func _init() -> void:
	var opt := {"pop": 50000, "firms": 200, "warm": 288, "hours": 576, "seed": 1, "list": 48}
	for a in OS.get_cmdline_user_args():
		var kv := a.trim_prefix("--").split("=")
		if kv.size() == 2 and opt.has(kv[0]):
			opt[kv[0]] = int(kv[1])
	var host = Host.new(int(opt.seed), int(opt.pop))
	var e = Econ.new()
	_install(e)
	e.debug_checks = false
	var why: String = e.charter(host.colony.econ_charter_input(), 0)
	if why != "":
		print("PROF charter refused: " + why)
		quit(1)
		return
	var own := DE.ACC_HH + DE.Cls.OWN
	var seed_cash: int = e.ledger.bal(own) / maxi(1, int(opt.firms) * 4)
	for i in int(opt.firms):
		var fid: int = e.firms.create(DE.SECTORS[i % DE.SECTORS.size()].kind, i, own)
		if fid < 0:
			continue
		e.ledger.transfer(own, DE.ACC_FIRM + fid, seed_cash, DE.Tag.EQUITY_IN, DE.Cause.CHARTER)
		if e.firms.has_method("activate"):
			e.firms.activate(fid, 1)
	for hr in int(opt.warm):
		e.hour(host)
	# The exchange never opens in a 1-year warm-up (its gate wants 2 years, a listing record of 4 profitable quarters):
	# open it now and list every 2nd ACTIVE firm with positive book equity (fid % 2 == 0, at most MAX_LISTED = the
	# exchange's CPU guard, its worst case), deterministically, through the exchange's own open + IPO path.
	var x = e.exchange
	var d0: int = e.h / DE.HOURS_PER_DAY - 1
	if int(opt.list) > 0:
		x._open(e, d0)
		for fid in e.firms.n:
			if x.listed_ids().size() >= mini(int(opt.list), x.MAX_LISTED):
				break
			if fid % 2 == 0 and e.firms.status_of(fid) == DE.FS_ACTIVE and e.firms.equity(fid) > 0:
				x._ipo(e, fid, d0)
	var listed0: int = x.listed_ids().size()
	var listed_min := listed0
	P.tot = {}
	P.mx = {}
	var slot_max := 0
	var hour_max := 0
	var all := 0
	for hr in int(opt.hours):
		var tot := 0
		for s in DE.SLOTS:
			var t0 := Time.get_ticks_usec()
			e.run_next_slot(host)
			var dt := Time.get_ticks_usec() - t0
			tot += dt
			slot_max = maxi(slot_max, dt)
		hour_max = maxi(hour_max, tot)
		all += tot
		listed_min = mini(listed_min, x.listed_ids().size())
	var hrs := maxi(1, int(opt.hours))
	var l37 := 0
	for k in ORDER:
		var v: int = int(P.tot.get(k, 0))
		if k in L3_L7:
			l37 += v
		print("PROF %-12s avg_us_per_hour=%d max_us_per_call=%d" % [k, v / hrs, int(P.mx.get(k, 0))])
	print("PROF L3-L7 avg_us_per_hour=%d" % (l37 / hrs))
	print("PROF exchange_listed start=%d min=%d end=%d open=%s hour_calls_us=%d" % [listed0, listed_min,
		x.listed_ids().size(), x.open(), int(P.tot.get("exchange_hour", 0))])
	print("PROF total avg_us_per_hour=%d max_hour_us=%d slot_max_us=%d hours=%d firms_alive=%d pop=%d" % [all / hrs,
		hour_max, slot_max, hrs, e.firms.count(), e.households.pop_total()])
	quit(0)
