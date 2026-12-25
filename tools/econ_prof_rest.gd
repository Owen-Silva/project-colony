extends SceneTree
## Economy CPU profile per MODULE and per SLOT (lane econrest): charters a host_stub town, hires every official
## (--officials=1), opens N active firms (create + activate, seeded with owners' equity), warms up, then times every
## scheduled hook of every module (thin timing subclasses installed in the facade before the charter) and every
## sim-tick slot. Nested calls count to the caller's hook.
##   <console exe> --headless --path . -s tools/econ_prof_rest.gd -- --pop=50000 --firms=200 --warm=288 --hours=576
## --list=N (48): after the warm-up the exchange is opened and lists up to N firms (every 2nd active one; 0 = closed).
## --works=1: contracts flowing (the colony uses building materials so the state office tenders; Owen posts a supply
##   contract a day and a public-works build every 5 days; auto-award on).
## --detail=1: sub-timers inside our modules (firms._firm_day, contracts._bids, gov._state_office ...; they add a call
##   layer to hot functions, so read module averages from a --detail=0 run).
## --reload_at=H (-1): after H timed hours plus --reload_slot=S slots, save (to_dict), load into a fresh plain Econ,
##   check the reload is idempotent (same canonical JSON) and go on with the reloaded economy (timings after it are
##   not split per module). Its "PROF hash" lines must equal a run without the reload.
## exchange.hour(h) is timed when something calls it (the facade, or the interim call in news.scan_hour).
## Prints "PROF <module> avg_us_per_hour=.. max_us_per_call=..", "PROF slot <s> ..." (all / L2 / ours: ours = the
## L3-L7 modules' scheduled hooks, L2 = the rest of the slot: market, households, labor, stats, ledger roll, facade),
## "PROF calib_us=.." (a fixed integer loop: divide by it to compare runs on runners of different speed),
## "PROF hash <part> <md5>" (the saved state at the end: equal hashes = identical results) and "PROF total ..".
## CPU-heavy: run through cloudtest (tools/cloud_econrest.sh), not on Owen's laptop.

const DE = preload("res://sim/econ/defs_econ.gd")
const Defs = preload("res://sim/defs.gd")
const CE = preload("res://sim/econ/commands_econ.gd")
const Econ = preload("res://sim/econ/econ.gd")
const Host = preload("res://sim/econ/host_stub.gd")

## Our modules (L3-L7): their scheduled hooks' time counts as "ours" in the per-slot split.
const OURS := {"firms": 1, "entry": 1, "bank": 1, "construction": 1, "gov": 1, "contracts": 1, "news": 1,
	"exchange": 1, "fx": 1, "officials": 1}

class P:
	static var tot := {}
	static var mx := {}
	static var cnt := {}
	static var ours := 0
	static var cur := {}             # this slot's time per key (who made a slot's maximum)
	static var now_h := 0            # econ hour of the slot being timed
	static var mx_at := {}           # key -> econ hour of its maximum call
	static func add(k: String, dt: int) -> void:
		tot[k] = int(tot.get(k, 0)) + dt
		if dt > int(mx.get(k, -1)):
			mx[k] = dt
			mx_at[k] = now_h
		cnt[k] = int(cnt.get(k, 0)) + 1
		cur[k] = int(cur.get(k, 0)) + dt
		if OURS.has(k):
			ours += dt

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
	func match_class(d: int, c: int) -> void:
		var t := Time.get_ticks_usec(); super(d, c); P.add("labor", Time.get_ticks_usec() - t)
class TStats extends "res://sim/econ/stats.gd":
	func hour_close(h: int) -> void:
		var t := Time.get_ticks_usec(); super(h); P.add("stats", Time.get_ticks_usec() - t)
	func year_close(y: int) -> void:
		var t := Time.get_ticks_usec(); super(y); P.add("stats", Time.get_ticks_usec() - t)
class TFirms extends "res://sim/econ/firms.gd":
	func apply_shock(k: int, s: int, m: int, d: int, c: int) -> void:
		var t := Time.get_ticks_usec(); super(k, s, m, d, c); P.add("firms", Time.get_ticks_usec() - t)
	func refresh_capacity(h: int) -> void:
		var x0 := int(P.tot.get("nested_hour", 0))
		var t := Time.get_ticks_usec(); super(h)
		P.add("firms", Time.get_ticks_usec() - t - (int(P.tot.get("nested_hour", 0)) - x0))   # less entry.hour (interim)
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
	func hour(h: int) -> void:
		var t := Time.get_ticks_usec(); super(h)
		var dt := Time.get_ticks_usec() - t
		P.add("entry", dt); P.add("nested_hour", dt)
class TConstruction extends "res://sim/econ/construction.gd":
	func work_hour(h: int) -> void:
		var x0 := int(P.tot.get("nested_hour", 0))
		var t := Time.get_ticks_usec(); super(h)
		P.add("construction", Time.get_ticks_usec() - t - (int(P.tot.get("nested_hour", 0)) - x0))   # less officials.hour
class TGov extends "res://sim/econ/government.gd":
	func hour(h: int) -> void:
		var t := Time.get_ticks_usec(); super(h)
		var dt := Time.get_ticks_usec() - t
		P.add("gov", dt); P.add("nested_hour", dt)
	func day_payroll_tax(d: int) -> void:
		var t := Time.get_ticks_usec(); super(d); P.add("gov", Time.get_ticks_usec() - t)
	func day_close(d: int) -> void:
		var t := Time.get_ticks_usec(); super(d); P.add("gov", Time.get_ticks_usec() - t)
class TContracts extends "res://sim/econ/contracts.gd":
	func hour(h: int) -> void:
		var t := Time.get_ticks_usec(); super(h)
		var dt := Time.get_ticks_usec() - t
		P.add("contracts", dt); P.add("nested_hour", dt)
	func day(d: int) -> void:
		var t := Time.get_ticks_usec(); super(d); P.add("contracts", Time.get_ticks_usec() - t)
	func quarter(q: int) -> void:
		var t := Time.get_ticks_usec(); super(q); P.add("contracts", Time.get_ticks_usec() - t)
class TNews extends "res://sim/econ/news.gd":
	func scan_hour(h: int) -> void:
		var x0 := int(P.tot.get("nested_hour", 0))
		var t := Time.get_ticks_usec(); super(h)
		P.add("news", Time.get_ticks_usec() - t - (int(P.tot.get("nested_hour", 0)) - x0))   # less nested hourly hooks
class TExchange extends "res://sim/econ/exchange.gd":
	func hour(h: int) -> void:
		var t := Time.get_ticks_usec(); super(h)
		var dt := Time.get_ticks_usec() - t
		P.add("exchange", dt); P.add("exchange_hour", dt); P.add("nested_hour", dt)
	func day(d: int) -> void:
		var t := Time.get_ticks_usec(); super(d); P.add("exchange", Time.get_ticks_usec() - t)
	func quarter(q: int) -> void:
		var t := Time.get_ticks_usec(); super(q); P.add("exchange", Time.get_ticks_usec() - t)
class TFx extends "res://sim/econ/fx.gd":
	func day(d: int) -> void:
		var t := Time.get_ticks_usec(); super(d); P.add("fx", Time.get_ticks_usec() - t)
class TOfficials extends "res://sim/econ/officials.gd":
	func hour(h: int) -> void:
		var t := Time.get_ticks_usec(); super(h)
		var dt := Time.get_ticks_usec() - t
		P.add("officials", dt); P.add("nested_hour", dt)
	func day(d: int) -> void:
		var t := Time.get_ticks_usec(); super(d); P.add("officials", Time.get_ticks_usec() - t)
	func quarter(q: int) -> void:
		var t := Time.get_ticks_usec(); super(q); P.add("officials", Time.get_ticks_usec() - t)

# --- --detail=1 sub-timers (keys "<module>.<function>"; nested in their module's hook, never counted twice) ---------
class TFirmsD extends TFirms:
	func _firm_day(e, fid: int, slot: int, ctx: PackedInt64Array) -> void:
		var t := Time.get_ticks_usec(); super(e, fid, slot, ctx); P.add("f._firm_day", Time.get_ticks_usec() - t)
	func _plan(e, fid: int, si: int, g: int, ctx: PackedInt64Array, rule: bool = true) -> void:
		var t := Time.get_ticks_usec(); super(e, fid, si, g, ctx, rule); P.add("f._plan", Time.get_ticks_usec() - t)
	func _review(e, fid: int, si: int, g: int, acct: int) -> void:
		var t := Time.get_ticks_usec(); super(e, fid, si, g, acct); P.add("f._review", Time.get_ticks_usec() - t)
	func _crew_day(e, fid: int) -> void:
		var t := Time.get_ticks_usec(); super(e, fid); P.add("f._crew_day", Time.get_ticks_usec() - t)
	func _bankrupt(e, fid: int, cause: int, gone := false) -> void:
		var t := Time.get_ticks_usec(); super(e, fid, cause, gone); P.add("f._bankrupt", Time.get_ticks_usec() - t)
class TEntryD extends TEntry:
	func _scan(e) -> void:
		var t := Time.get_ticks_usec(); super(e); P.add("n._scan", Time.get_ticks_usec() - t)
	func _round(e) -> void:
		var t := Time.get_ticks_usec(); super(e); P.add("n._round", Time.get_ticks_usec() - t)
	func _exp_scan(e) -> void:
		var t := Time.get_ticks_usec(); super(e); P.add("n._exp_scan", Time.get_ticks_usec() - t)
	func _exp_run(e) -> void:
		var t := Time.get_ticks_usec(); super(e); P.add("n._exp_run", Time.get_ticks_usec() - t)
	func _enter(e, si: int, ev: PackedInt64Array, cellk: int, pool: int) -> int:
		var t := Time.get_ticks_usec(); var r := super(e, si, ev, cellk, pool); P.add("n._enter", Time.get_ticks_usec() - t); return r
class TConstructionD extends TConstruction:
	func _take_fills(e, h: int) -> void:
		var t := Time.get_ticks_usec(); super(e, h); P.add("k._take_fills", Time.get_ticks_usec() - t)
	func _take_constr(e, h: int) -> void:
		var t := Time.get_ticks_usec(); super(e, h); P.add("k._take_constr", Time.get_ticks_usec() - t)
	func _stall_scan(e, h: int, pc: int) -> void:
		var t := Time.get_ticks_usec(); super(e, h, pc); P.add("k._stall_scan", Time.get_ticks_usec() - t)
	func _finish(e, p: Dictionary, h: int) -> void:
		var t := Time.get_ticks_usec(); super(e, p, h); P.add("k._finish", Time.get_ticks_usec() - t)
	func _materials(e, p: Dictionary, py: int, h: int, made := {}) -> bool:
		var t := Time.get_ticks_usec(); var r := super(e, p, py, h, made); P.add("k._materials", Time.get_ticks_usec() - t); return r
	func _reindex() -> void:
		var t := Time.get_ticks_usec(); super(); P.add("k._reindex", Time.get_ticks_usec() - t)
class TGovD extends TGov:
	func _land_tax(e, d: int, sk: int) -> void:
		var t := Time.get_ticks_usec(); super(e, d, sk); P.add("g.land", Time.get_ticks_usec() - t)
	func _subsidies(e) -> void:
		var t := Time.get_ticks_usec(); super(e); P.add("g.subsidy", Time.get_ticks_usec() - t)
	func _state_office(e, hst, r: int) -> void:
		var t := Time.get_ticks_usec(); super(e, hst, r); P.add("g.office", Time.get_ticks_usec() - t)
	func _treasury(e) -> void:
		var t := Time.get_ticks_usec(); super(e); P.add("g.treasury", Time.get_ticks_usec() - t)
	func why_treasury() -> Array:
		var t := Time.get_ticks_usec(); var r := super(); P.add("g.why", Time.get_ticks_usec() - t); return r
class TContractsD extends TContracts:
	func _bids(it: Dictionary) -> Array:
		var t := Time.get_ticks_usec(); var r := super(it); P.add("c.bids", Time.get_ticks_usec() - t); return r
	func _work(e, it: Dictionary, today: int) -> void:
		var t := Time.get_ticks_usec(); super(e, it, today); P.add("c.work", Time.get_ticks_usec() - t)
	func _award(it: Dictionary, fid: int, cause: int) -> String:
		var t := Time.get_ticks_usec(); var r := super(it, fid, cause); P.add("c.award", Time.get_ticks_usec() - t); return r
class TOfficialsD extends TOfficials:
	func _apply(dd: int, r: int, cmd: Dictionary, cause: int, value: int, change: int, b1: int, b2: int, post: Array) -> String:
		var t := Time.get_ticks_usec(); var x := super(dd, r, cmd, cause, value, change, b1, b2, post)
		P.add("o._apply", Time.get_ticks_usec() - t); return x
	func _review(e, r: int) -> void:
		var t := Time.get_ticks_usec(); super(e, r); P.add("o._review", Time.get_ticks_usec() - t)
	func _works_day(e, d: int) -> void:
		var t := Time.get_ticks_usec(); super(e, d); P.add("o._works_day", Time.get_ticks_usec() - t)
	func _planning_day(e, d: int) -> void:
		var t := Time.get_ticks_usec(); super(e, d); P.add("o._planning_day", Time.get_ticks_usec() - t)
	func _governor(e) -> void:
		var t := Time.get_ticks_usec(); super(e); P.add("o._governor", Time.get_ticks_usec() - t)

const WORKS_MATS := ["planks", "stone", "cut_stone"]
const ORDER := ["firms", "entry", "bank", "zoning", "construction", "gov", "contracts", "news", "exchange", "fx",
	"officials", "market", "households", "labor", "stats"]
const L3_L7 := ["firms", "entry", "bank", "construction", "gov", "contracts", "news", "exchange", "fx", "officials"]
## Normalised numbers ("n=") are us x CAL_REF / calib_us: the time on a runner whose fixed loop takes CAL_REF us (about
## the round-1 baseline runner of lane/econrest bce953a, judged by market + households).
const CAL_REF := 4000
## Saved keys a CPU lane added for intra-day work queues (left out of the hash, so a run before and after the change
## can be compared): "<module key>": [keys].
const HASH_SKIP := {}

func _install(e, detail: bool) -> void:
	# Same order as Econ._init's _mods: currency, market, labor, households, gov, bank, firms, entry, zoning,
	# construction, contracts, news, stats, exchange, fx, officials, freight, notables (all of them, or to_dict fails).
	e.market = TMarket.new(); e.labor = TLabor.new(); e.households = THouseholds.new(); e.bank = TBank.new()
	e.stats = TStats.new(); e.exchange = TExchange.new(); e.fx = TFx.new(); e.news = TNews.new()
	if detail:
		e.gov = TGovD.new(); e.firms = TFirmsD.new(); e.entry = TEntryD.new(); e.construction = TConstructionD.new()
		e.contracts = TContractsD.new(); e.officials = TOfficialsD.new()
	else:
		e.gov = TGov.new(); e.firms = TFirms.new(); e.entry = TEntry.new(); e.construction = TConstruction.new()
		e.contracts = TContracts.new(); e.officials = TOfficials.new()
	e._mods = [e.currency, e.market, e.labor, e.households, e.gov, e.bank, e.firms, e.entry, e.zoning, e.construction,
		e.contracts, e.news, e.stats, e.exchange, e.fx, e.officials, e.freight, e.notables]
	for m in e._mods:
		m.bind(e)
		m.reset()

## A fixed integer loop (best of 7), the runner's speed: compare runs by us / calib_us.
func _calib() -> int:
	var best := 1 << 40
	for rep in 7:
		var t := Time.get_ticks_usec()
		var x := 0
		for i in 200000:
			x = (x * 31 + i) & 0xFFFFFF
		best = mini(best, Time.get_ticks_usec() - t + (x & 0))
	return best

## A fixed workload of the economy's own kind (packed-array reads and writes, dictionary lookups, small calls), best of
## 5, us: the runner's speed for GDScript like ours (the integer loop above tracks it poorly across CPU types). The
## economy's CPU tests scale their wall-clock budgets by it (never below the budget). CALIB_MIX_REF_US = an idle Linux
## cloud runner (2026-12-06, four profile runs: medians 4232..4343 us).
const CALIB_MIX_REF_US := 4300
static func calib_mix_us() -> int:
	var a := PackedInt64Array()
	a.resize(1024)
	var dd := {}
	for i in 256:
		dd[i] = i * 3
	var best := 1 << 40
	for rep in 5:
		var t := Time.get_ticks_usec()
		var x := 0
		for i in 20000:
			var k: int = (i * 7) & 1023
			a[k] = a[(k + 1) & 1023] + (i & 255)
			x += int(dd.get(i & 255, 0)) + _calib_step(x, k)
		best = mini(best, Time.get_ticks_usec() - t + (x & 0))
	return best

static func _calib_step(x: int, k: int) -> int:
	return (x ^ k) & 7

## A wall-clock budget scaled to this runner: budget x max(1, calib / CALIB_MIX_REF_US).
static func scaled_budget(budget_us: int, calib_us: int) -> int:
	return budget_us * maxi(CALIB_MIX_REF_US, calib_us) / CALIB_MIX_REF_US

func _n(us: int, cal: int) -> int:
	return us * CAL_REF / maxi(1, cal)

## The biggest parts of one slot's time: "key:us,key:us" (top 4).
func _who(cur: Dictionary) -> String:
	var ks: Array = cur.keys().filter(func(k): return not String(k).ends_with("_hour"))
	ks.sort_custom(func(a, b): return int(cur[a]) > int(cur[b]))
	var out := PackedStringArray()
	for i in mini(4, ks.size()):
		out.append("%s:%d" % [ks[i], int(cur[ks[i]])])
	return ",".join(out)

func _hashes(e) -> void:
	var dd: Dictionary = e.to_dict()
	for k in HASH_SKIP:
		if dd.has(k) and typeof(dd[k]) == TYPE_DICTIONARY:
			for sk in HASH_SKIP[k]:
				dd[k].erase(sk)
	var ks: Array = dd.keys()
	ks.sort()
	for k in ks:
		print("PROF hash %-12s %s" % [k, JSON.stringify(dd[k], "", true).md5_text().substr(0, 16)])
	print("PROF hash %-12s %s" % ["all", JSON.stringify(dd, "", true).md5_text().substr(0, 16)])

func _init() -> void:
	var opt := {"pop": 50000, "firms": 200, "warm": 288, "hours": 576, "seed": 1, "list": 48, "works": 0,
		"officials": 1, "detail": 0, "reload_at": -1, "reload_slot": 0}
	for a in OS.get_cmdline_user_args():
		var kv := a.trim_prefix("--").split("=")
		if kv.size() == 2 and opt.has(kv[0]):
			opt[kv[0]] = int(kv[1])
	var cals := PackedInt64Array([_calib()])
	var mix := PackedInt64Array([calib_mix_us()])
	var host = Host.new(int(opt.seed), int(opt.pop))
	var e = Econ.new()
	_install(e, int(opt.detail) > 0)
	e.debug_checks = false
	var why: String = e.charter(host.colony.econ_charter_input(), 0)
	if why != "":
		print("PROF charter refused: " + why)
		quit(1)
		return
	if int(opt.officials) > 0:
		var hired := 0
		for rid in DE.ROLE_IDS:
			var cs: Array = e.officials.candidates(DE.ROLE_IDS.find(rid))
			if cs.size() > 0 and e.apply_command(CE.hire_official(0, rid, int(cs[0].cand)), host) == "":
				hired += 1
		print("PROF officials hired=%d of %d" % [hired, DE.ROLE_IDS.size()])
	var own := DE.ACC_HH + DE.Cls.OWN
	var seed_cash: int = e.ledger.bal(own) / maxi(1, int(opt.firms) * 4)
	for i in int(opt.firms):
		var fid: int = e.firms.create(DE.SECTORS[i % DE.SECTORS.size()].kind, i, own)
		if fid < 0:
			continue
		e.ledger.transfer(own, DE.ACC_FIRM + fid, seed_cash, DE.Tag.EQUITY_IN, DE.Cause.CHARTER)
		if e.firms.has_method("activate"):
			e.firms.activate(fid, 1)
	if int(opt.works) > 0:
		e.apply_command(CE.auto_award(0, true, "best_value"), host)
		for id in WORKS_MATS:
			host.colony.stock[Defs.RES_IDS.find(id)] = 1000
			e.apply_command(CE.set_reserve(0, id, 600), host)
	for hr in int(opt.warm):
		if int(opt.works) > 0 and hr % 24 == 0:
			_works_day(e, host, hr / 24, int(opt.pop))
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
	P.cnt = {}
	P.mx_at = {}
	var slot_max := 0
	var hour_max := 0
	var all := 0
	var NS := DE.SLOTS
	var s_sum := PackedInt64Array(); s_sum.resize(NS)
	var s_max := PackedInt64Array(); s_max.resize(NS)
	var s_at := PackedInt64Array(); s_at.resize(NS)
	var o_sum := PackedInt64Array(); o_sum.resize(NS)
	var o_max := PackedInt64Array(); o_max.resize(NS)
	var o_at := PackedInt64Array(); o_at.resize(NS)
	var l_sum := PackedInt64Array(); l_sum.resize(NS)
	var l_max := PackedInt64Array(); l_max.resize(NS)
	var s_max2 := PackedInt64Array(); s_max2.resize(NS)
	var s_over := PackedInt64Array(); s_over.resize(NS)
	var s_who: Array = []
	s_who.resize(NS)
	s_who.fill("")
	var reloaded := false
	var cal := cals[0]
	for hr in int(opt.hours):
		if int(opt.works) > 0 and hr % 24 == 0:
			_works_day(e, host, (int(opt.warm) + hr) / 24, int(opt.pop))
		if hr % 48 == 47:
			cals.append(_calib())
			mix.append(calib_mix_us())
		var tot := 0
		for s in NS:
			if hr == int(opt.reload_at) and s == int(opt.reload_slot) and not reloaded:
				reloaded = true
				e = _reload(e)
				x = e.exchange
			P.ours = 0
			P.cur = {}
			P.now_h = e.h
			var t0 := Time.get_ticks_usec()
			e.run_next_slot(host)
			var dt := Time.get_ticks_usec() - t0
			var ours: int = mini(P.ours, dt)
			tot += dt
			slot_max = maxi(slot_max, dt)
			s_sum[s] += dt
			o_sum[s] += ours
			l_sum[s] += dt - ours
			if dt * CAL_REF > 500 * cal:
				s_over[s] += 1
			if dt > s_max[s]:
				s_max2[s] = s_max[s]
				s_max[s] = dt
				s_at[s] = e.h - 1 if s == NS - 1 else e.h
				s_who[s] = _who(P.cur)
			elif dt > s_max2[s]:
				s_max2[s] = dt
			if ours > o_max[s]:
				o_max[s] = ours
				o_at[s] = e.h - 1 if s == NS - 1 else e.h
			l_max[s] = maxi(l_max[s], dt - ours)
		hour_max = maxi(hour_max, tot)
		all += tot
		listed_min = mini(listed_min, x.listed_ids().size())
	cals.append(_calib())
	mix.append(calib_mix_us())
	mix.sort()
	var cs := cals.duplicate()
	cs.sort()
	cal = cs[cs.size() / 2]
	var hrs := maxi(1, int(opt.hours))
	var l37 := 0
	for k in ORDER:
		var v: int = int(P.tot.get(k, 0))
		if k in L3_L7:
			l37 += v
		print("PROF %-12s avg_us_per_hour=%d max_us_per_call=%d | n= %d %d at h%%72=%d" % [k, v / hrs, int(P.mx.get(k, 0)),
			_n(v / hrs, cal), _n(int(P.mx.get(k, 0)), cal), int(P.mx_at.get(k, 0)) % DE.HOURS_PER_QUARTER])
	print("PROF L3-L7 avg_us_per_hour=%d | n= %d" % [l37 / hrs, _n(l37 / hrs, cal)])
	var subs: Array = P.tot.keys()
	subs.sort()
	for k in subs:
		if String(k).contains("."):
			print("PROF %-16s avg_us_per_hour=%d max_us_per_call=%d calls=%d | n= %d %d at h%%72=%d" % [k, int(P.tot[k]) / hrs,
				int(P.mx.get(k, 0)), int(P.cnt.get(k, 0)), _n(int(P.tot[k]) / hrs, cal), _n(int(P.mx.get(k, 0)), cal),
				int(P.mx_at.get(k, 0)) % DE.HOURS_PER_QUARTER])
	for s in NS:
		print("PROF slot %2d n= avg %d max %d 2nd %d over500 %d | L2 avg %d max %d | ours avg %d max %d (h%%72=%d) | raw max %d at h%%72=%d %s" % [s,
			_n(s_sum[s] / hrs, cal), _n(s_max[s], cal), _n(s_max2[s], cal), s_over[s], _n(l_sum[s] / hrs, cal),
			_n(l_max[s], cal), _n(o_sum[s] / hrs, cal), _n(o_max[s], cal), o_at[s] % DE.HOURS_PER_QUARTER, s_max[s],
			s_at[s] % DE.HOURS_PER_QUARTER, s_who[s]])
	print("PROF exchange_listed start=%d min=%d end=%d open=%s hour_calls_us=%d" % [listed0, listed_min,
		x.listed_ids().size(), x.open(), int(P.tot.get("exchange_hour", 0))])
	print("PROF calib_us=%d (median of %d samples %d..%d; 200k-step integer loop, best of 7; n= x %d / calib)" % [cal,
		cs.size(), cs[0], cs[cs.size() - 1], CAL_REF])
	print("PROF calib_mix_us=%d (median of %d samples %d..%d; the CPU tests' scale, ref %d)" % [mix[mix.size() / 2], mix.size(),
		mix[0], mix[mix.size() - 1], CALIB_MIX_REF_US])
	print("PROF total avg_us_per_hour=%d max_hour_us=%d slot_max_us=%d hours=%d firms_alive=%d pop=%d | n= %d %d %d" % [
		all / hrs, hour_max, slot_max, hrs, e.firms.count(), e.households.pop_total(), _n(all / hrs, cal),
		_n(hour_max, cal), _n(slot_max, cal)])
	if int(opt.works) > 0:
		var st := {}
		for it in e.contracts.items:
			var k := "%s_%s" % [e.contracts.KINDS[int(it.kind)], String(it.state)]
			st[k] = int(st.get(k, 0)) + 1
		print("PROF works contracts next_cid=%d items=%s" % [e.contracts.next_cid, st])
	_hashes(e)
	quit(0)

## --reload_at: save, load into a fresh (untimed) Econ, check the round trip is idempotent, go on with the copy.
func _reload(e):
	var d: Dictionary = e.to_dict()
	var c1: String = JSON.stringify(d, "", true)
	var e2 = Econ.new()
	e2.debug_checks = false
	e2.from_dict(d.duplicate(true))
	var c2: String = JSON.stringify(e2.to_dict(), "", true)
	print("PROF reload h=%d slot=%d idempotent=%s" % [e.h, e.phase_next, c1 == c2])
	if c1 != c2:
		var a: Dictionary = JSON.parse_string(c1)
		var b: Dictionary = JSON.parse_string(c2)
		for k in a:
			if JSON.stringify(a[k], "", true) != JSON.stringify(b.get(k), "", true):
				print("PROF reload differs in %s" % k)
	return e2

## --works=1: the colony's builders use building materials (pop / 100 a day each; reserves 600 from a stock of 1000, so
## the state office tenders), Owen posts a planks supply contract every day and a public-works build every 5 days.
func _works_day(e, host, d: int, pop: int) -> void:
	for id in WORKS_MATS:
		host.colony.econ_remove(Defs.RES_IDS.find(id), maxi(1, pop / 100))
	var g := DE.good("planks")
	e.apply_command(CE.post_contract(0, {"kind": "supply", "budget": 200 * e.market.price(g) * 3 / 2, "good": "planks",
		"qty": 200, "days": 3}), host)
	if d % 5 == 0:
		e.contracts.post({"kind": "build", "budget": int(e.construction.cost_estimate("storage", 1)) * 2,   # (a player may
			"bkind": "storage", "cell": -1, "days": 20})                                                # order sectors only)
