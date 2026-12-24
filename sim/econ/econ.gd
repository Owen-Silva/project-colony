extends RefCounted
## Economy facade (ECON_CONTRACT 3-4). One instance per colony (`colony.econ`). Owns the module instances, the hour
## schedule sliced over sim ticks 0..DE.SLOTS-1 of each econ hour, the charter, commands, save/load, the state hash, the UI
## snapshot and the invariant checks. Pure function of (state, commands, tick): no floats, no RNG, no wall clock.

const DE = preload("res://sim/econ/defs_econ.gd")
const F = preload("res://sim/econ/fixed.gd")
const CE = preload("res://sim/econ/commands_econ.gd")
const Defs = preload("res://sim/defs.gd")
const Levels = preload("res://sim/levels.gd")
const Ledger = preload("res://sim/econ/ledger.gd")
const Market = preload("res://sim/econ/market.gd")
const Households = preload("res://sim/econ/households.gd")
const Labor = preload("res://sim/econ/labor.gd")
const Stats = preload("res://sim/econ/stats.gd")
const Firms = preload("res://sim/econ/firms.gd")
const Bank = preload("res://sim/econ/bank.gd")
const Entry = preload("res://sim/econ/entry.gd")
const Zoning = preload("res://sim/econ/zoning.gd")
const Construction = preload("res://sim/econ/construction.gd")
const Government = preload("res://sim/econ/government.gd")
const Contracts = preload("res://sim/econ/contracts.gd")
const News = preload("res://sim/econ/news.gd")
const Exchange = preload("res://sim/econ/exchange.gd")
const Currency = preload("res://sim/econ/currency.gd")
const Fx = preload("res://sim/econ/fx.gd")
const CivMoney = preload("res://sim/econ/civ_money.gd")
const Officials = preload("res://sim/econ/officials.gd")
const Freight = preload("res://sim/econ/freight.gd")
const Notables = preload("res://sim/econ/notables.gd")

const SAVE_V := 1
const TRADE_KEEP_DAYS := 3       # trade_cash leaves the treasury this many days of public payroll
## v0.2.4 merge-cd: econ days after the charter in which a family firm keeps every worker it brought, even beyond its
## level's posts (firms._plan does not shed them). Quarter 0 runs no entry pipeline, so the first expansion scan that
## can grow its building comes at the end of quarter 1 (day 6); one more quarter (3 days) lets that upgrade build.
## A firm whose upgrade is still building at day 9 keeps its staff firms.GRACE_HOLD_D days longer. After that,
## firms.taper sets the daily limit on layoffs from the size of the workforce.
const CHARTER_GRACE_D := 9
## Save/snapshot key of each module, in the fixed order used for reset, charter, save and load.
const MOD_KEYS := ["cur", "market", "labor", "hh", "gov", "bank", "firms", "entry", "zoning", "construction",
	"contracts", "news", "stats", "exch", "fx", "officials", "freight", "notables"]

var ledger = Ledger.new()
var currency = Currency.new()
var market = Market.new()
var labor = Labor.new()
var households = Households.new()
var gov = Government.new()
var bank = Bank.new()
var firms = Firms.new()
var entry = Entry.new()
var zoning = Zoning.new()
var construction = Construction.new()
var contracts = Contracts.new()
var news = News.new()
var stats = Stats.new()
var exchange = Exchange.new()
var fx = Fx.new()
var officials = Officials.new()
var freight = Freight.new()         # v023 freight round 2: carriers, bookings, the freight cap
var notables = Notables.new()       # people who earned a name (lane notable; last module)
var _mods: Array = []

# Saved state.
var _chartered := false
var h := 0                       # econ hours completed since the charter
var phase_next := 0              # next slot (0..DE.SLOTS-1) of the current hour
var world_seed := 0
var difficulty := 1
var charter_tick := 0
var shocks: Array = []           # pending [kind, subject, mag_bp, days, cause], drained at slot 0
var cit_hand := {}               # lane charter-handover: a citizens town's handover record (ECON_CONTRACT 3.1a; saved as
                                 # "cit" only when a citizens world signed): claims_value, capital, goods, rows, tick

# Transient (never saved or hashed).
var sim = null                   # the Sim (or host stub) during tick/apply_command only
var _col: WeakRef = null         # MP-CORE (decision C): the colony this economy belongs to (Colony.econ binds it)
var debug_checks := false        # check invariants every hour (tests/harness)
var inv_fail := 0
var inv_first := ""
var refusals: Array = []         # view-only: role-owned commands refused (UI drains; never read by logic)
var _snap := {}
var _snap_dirty := true

func _init() -> void:
	_mods = [currency, market, labor, households, gov, bank, firms, entry, zoning, construction, contracts, news,
		stats, exchange, fx, officials, freight, notables]
	for m in _mods:
		m.bind(self)
	_reset_all()

func _reset_all() -> void:
	ledger.reset()
	for m in _mods:
		m.reset()
	_chartered = false
	h = 0
	phase_next = 0
	charter_tick = 0
	shocks = []
	cit_hand = {}
	inv_fail = 0
	inv_first = ""
	_snap_dirty = true

func chartered() -> bool:
	return _chartered

## The colony host (has econ_stock/econ_remove/econ_add) during a tick, else null. MP-CORE (decision C): the colony
## this economy is bound to, so a call for another player's economy (a view's, or a phase of another player) reaches
## the right colony; unbound (host stubs, tests): the sim's colony, as before.
func host():
	if sim == null:
		return null
	var c = _col.get_ref() if _col != null else null
	return c if c != null else sim.colony

## MP-CORE: binds this economy to its colony (Colony's `econ` setter calls it). A weak reference: the colony owns the
## economy, never the other way round.
func bind(c) -> void:
	_col = weakref(c) if c != null else null

# --- Charter (ECON_CONTRACT 3.1) ------------------------------------------------------------------------------------

## Switch the economy on from the colony's stage 1-3 state. Returns "" or a refusal reason.
func charter(inp: Dictionary, t: int) -> String:
	if _chartered:
		return "The town already has a charter."
	var x: Dictionary = F.ints(inp.duplicate(true))
	if int(x.get("pop", 0)) <= 0:
		return "A town needs citizens."
	_reset_all()
	world_seed = int(x.get("seed", 0))
	difficulty = int(x.get("difficulty", 1))
	charter_tick = t
	_derive_jobs(x)
	for m in _mods:
		m.charter_init(x)
	_chartered = true
	# Opening money (model 11.1): explicit, logged mints.
	var p: PackedInt64Array = market.prices
	var gov_grant: int = gov.public_payroll_day() * DE.CHARTER_GOV_DAYS
	var own_grant: int = DE.needs_cost(p, 3) * households.pop_total() * DE.CHARTER_OWN_DAYS * DE.CHARTER_OWN_MULT
	var subsist: int = DE.needs_cost(p, 1)
	ledger.now_h = 0
	ledger.charter_grant(DE.ACC_GOV, gov_grant, DE.Cause.CHARTER)
	ledger.charter_grant(DE.ACC_HH + DE.Cls.OWN, own_grant, DE.Cause.CHARTER)
	for c in DE.WORK_CLS:
		ledger.charter_grant(DE.ACC_HH + c, subsist * households.pop(c) * DE.CHARTER_HH_DAYS, DE.Cause.CHARTER)
	if x.has("households"):
		_handover(x, t)
	news.log(DE.NewsKind.CHARTER, 0, DE.Cause.CHARTER, 0, households.pop_total(), gov_grant)
	if x.has("households"):
		gov.balanced_start()          # lane fs-econ-4: starting taxes cover the public payroll (government.gd)
		entry.charter_round(self)     # lane fs-econ-4 #3: the first entry scan on charter day (entry.gd)
	_snap_dirty = true
	return ""

## Adds "pub_jobs" [[bldg, sector, lab, skl, pro]] and "jobs_cls" [lab, skl, pro] to the charter input copy. A
## citizens town (the input has "households", ECON_CONTRACT 3.1a): a family's finished workplace (a row with "own" > 0
## and a sector) is not a public job; it goes to "firm_jobs" [[bldg, sector, lab, skl, pro, owner, level, cell]] (level
## 0 / cell -1: the host gave none; v0.2.4 merge-cd) (rows with no
## workers too: the firm is made either way), and "jobs_all" counts both (the labour force is sized on it). Homes and
## other private rows with no sector are neither.
func _derive_jobs(x: Dictionary) -> void:
	var rows: Array = []
	var frows: Array = []
	var tot := F.zeros(DE.WORK_CLS)
	var all := F.zeros(DE.WORK_CLS)
	var cit: bool = x.has("households")
	var bl: Array = x.get("buildings", [])
	var order: Array = []
	for b in bl:
		var own := int(b.get("own", 0)) if cit else 0
		if own > 0:
			if bool(b.get("done", true)) and DE.sector(String(b.kind)) >= 0:
				order.append(b)
		elif bool(b.get("done", true)) and int(b.get("workers", 0)) > 0:
			order.append(b)
	order.sort_custom(func(a, b2) -> bool: return int(a.id) < int(b2.id))
	for b in order:
		var si := DE.sector(String(b.kind))
		var mix: Array = DE.SECTORS[si].cls_bp if si >= 0 else DE.PUBLIC_DEFAULT_CLS_BP
		var split := F.alloc_largest_remainder(int(b.workers), F.pack(mix))
		var own := int(b.get("own", 0)) if cit else 0
		if own > 0:
			frows.append([int(b.id), si, split[0], split[1], split[2], own, int(b.get("lv", 0)), int(b.get("cell", -1))])
		else:
			rows.append([int(b.id), si, split[0], split[1], split[2]])
			for c in DE.WORK_CLS:
				tot[c] += split[c]
		for c in DE.WORK_CLS:
			all[c] += split[c]
	x["pub_jobs"] = rows
	x["jobs_cls"] = F.unpack(tot)
	if cit:
		x["firm_jobs"] = frows
		x["jobs_all"] = F.unpack(all)

# --- Citizens handover (ECON_CONTRACT 3.1a; lane charter-handover) --------------------------------------------------

## A citizens town signs: each family workplace becomes a firm the owners hold (ACC_HH + OWN) with the people
## already working there (no hiring round, nobody laid off), its working capital minted like every charter grant;
## the goods the families held (their claims, which the citizens layer hands to the public stockpile) are minted
## to the households at market prices, split by class head count. All explicit CHARTER mints, logged.
func _handover(x: Dictionary, t: int) -> void:
	var p: PackedInt64Array = market.prices
	var W := DE.WORK_CLS
	# 1 the families' goods, at market prices
	var goods := F.zeros(Defs.RES_COUNT)
	for hrow in x.get("households", []):
		var cl: Array = hrow.get("claims", [])
		for r in mini(cl.size(), Defs.RES_COUNT):
			goods[r] += maxi(0, int(cl[r]))
	var value := 0
	for r in Defs.RES_COUNT:
		var g := DE.good_of_res(r)
		if g >= 0 and goods[r] > 0:
			value += int(goods[r]) * int(p[g])
	var wts := PackedInt64Array()
	for c in DE.CLS_COUNT:
		wts.append(households.pop(c))
	var share := F.alloc_largest_remainder(value, wts)
	for c in DE.CLS_COUNT:
		ledger.charter_grant(DE.ACC_HH + c, share[c], DE.Cause.CHARTER)
	# 2 the family workplaces become firms with their workers
	var left := PackedInt64Array()
	for c in W:
		var gw: int = labor.workers_at(DE.ACC_GOV, c)
		left.append(gw)
	var hrows: Array = []
	var capital := 0
	for fr in x.get("firm_jobs", []):
		var row := _family_firm(fr, left)
		if row.is_empty():
			continue
		capital += int(row[5])
		hrows.append(row.slice(0, 5))
	for c in W:
		labor.em_work[DE.ACC_GOV * DE.WORK_CLS + c] = left[c]
	_trim_public(left)
	cit_hand = {"claims_value": value, "capital": capital, "goods": F.unpack(goods), "rows": hrows, "tick": t,
		"gh": h + CHARTER_GRACE_D * DE.HOURS_PER_DAY}
	grace_sync()

## One family workplace (a "firm_jobs" row of _derive_jobs) becomes a company: its level, its working capital (minted and
## logged) and the row's workers out of `left`, the state's people. Returns its cit_hand row plus the capital, [] = no account.
func _family_firm(fr: Array, left: PackedInt64Array) -> Array:
	var W := DE.WORK_CLS
	var si := int(fr[1])
	var w := 0
	for c in W:
		w += int(fr[2 + c])
	var lvl := 1
	while lvl < firms.lv_max(si) and firms.jobs_at(si, lvl) < w:
		lvl += 1
	# v0.2.4 merge-cd (lead decision b): never above the family's building on the map, nor above what research has
	# unlocked. The workers it has beyond that level's posts stay (the grace, firms.in_grace) and its building may
	# grow meanwhile (entry's expansion scan, firms.overstaffed).
	var blv: int = int(fr[6]) if fr.size() > 6 else 0
	if blv > 0:
		lvl = mini(lvl, blv)
	lvl = clampi(lvl, 1, entry._host_lv_max(self, si))
	var fid: int = firms.create(String(DE.SECTORS[si].kind), -1, DE.ACC_HH + DE.Cls.OWN)
	if fid < 0:
		return []
	var acct := DE.ACC_FIRM + fid
	var cash: int = DE.sector_wage(si, labor.wage(0)) * maxi(w, int(DE.SECTORS[si].jobs)) * Government.PRIV_WORKING_DAYS
	firms.activate(fid, lvl)
	ledger.charter_grant(acct, cash, DE.Cause.CHARTER)
	firms.note_capital(fid, cash)   # working capital is financing, not first-day profit (as privatize)
	labor._ensure(acct)
	for c in W:
		var k: int = mini(int(fr[2 + c]), left[c])
		left[c] -= k
		var i := acct * DE.WORK_CLS + c
		labor.em_work[i] = k
		labor.em_want[i] = maxi(int(labor.em_want[i]), k)
		if labor.em_wage[i] == 0:
			labor.em_wage[i] = labor.wage(c)
		var j: int = fid * DE.CLS_COUNT + c
		firms.workers_c[j] = k
		firms.want_c[j] = maxi(int(firms.want_c[j]), k)
		if firms.wage_c[j] == 0:
			firms.wage_c[j] = labor.wage(c)
	return [int(fr[0]), fid, int(fr[5]), int(firms.serial_of(fid)), int(fr[7]) if fr.size() > 7 else -1, cash]

## Lane idle-works: a family workplace finished after the signing had no company, so nobody ever worked there (families no
## longer choose work after the charter). Each day end the lowest building id with none gets one, as at the signing but
## with nobody in it: it hires on the labour market. A building whose company closed keeps its row and gets no second one.
func _late_family_firm(x: Dictionary) -> void:
	if cit_hand.is_empty():
		return
	var had := {}
	for row in cit_hand.get("rows", []):
		had[int(row[0])] = true
	var best = null
	for b in x.get("buildings", []):
		if int(b.get("own", 0)) > 0 and bool(b.get("done", true)) and not had.has(int(b.id)) \
				and DE.sector(String(b.kind)) >= 0 and (best == null or int(b.id) < int(best.id)):
			best = b
	if best == null:
		return
	var row := _family_firm([int(best.id), DE.sector(String(best.kind)), 0, 0, 0, int(best.own), int(best.get("lv", 0)),
		int(best.get("cell", -1))], F.zeros(DE.WORK_CLS))
	if row.is_empty():
		return
	cit_hand["capital"] = int(cit_hand.get("capital", 0)) + int(row[5])
	cit_hand["rows"] = cit_hand.get("rows", []) + [row.slice(0, 5)]   # a new array: handover_same sees the change
	grace_sync()

## v0.2.4 merge-cd: the charter firms' grace and building cells (firms.grace, grace_h) from the saved handover record.
## Rows saved before merge-cd have no cell (-1: the firm grows off the map, as before) and the record no "gh" (no grace).
func grace_sync() -> void:
	firms.grace = {}
	firms.grace_h = int(cit_hand.get("gh", -1))
	for row in cit_hand.get("rows", []):
		firms.grace[int(row[1])] = [int(row[3]), int(row[4]) if row.size() > 4 else -1]

## Lane econ-balance: after the handover the state keeps only the public posts its people fill (ECON_CONTRACT 3.1a).
## The camp's public rows (the crate crew at ECON_SCALE) counted more posts than the town had adults once the
## family firms took their workers, so the state sat on permanent vacancies, won every vacancy-weighted match and
## drained the firms' staff. Each class's surplus comes off the rows with no sector first (the camp crew), then the
## other public rows, last row first (id order is fixed, so this is deterministic); em_want follows the rows.
func _trim_public(left: PackedInt64Array) -> void:
	for c in DE.WORK_CLS:
		var gi := DE.ACC_GOV * DE.WORK_CLS + c
		var excess: int = int(labor.em_want[gi]) - int(left[c])
		if excess <= 0:
			continue
		labor.em_want[gi] = left[c]
		for pass_n in 2:
			var i: int = gov.pub_jobs.size() - 1
			while i >= 0 and excess > 0:
				var row: Array = gov.pub_jobs[i]
				if (int(row[1]) < 0) == (pass_n == 0):
					var k: int = mini(excess, int(row[2 + c]))
					row[2 + c] = int(row[2 + c]) - k
					excess -= k
				i -= 1

## Lane charter-handover: the firm a citizens family workplace became at the charter, else -1 (gone, or never one).
func firm_of_building(bid: int) -> int:
	for row in cit_hand.get("rows", []):
		if int(row[0]) == bid:
			var fid := int(row[1])
			if fid >= 0 and fid < firms.n and firms.status[fid] != DE.FS_FREE and int(firms.serial_of(fid)) == int(row[3]):
				return fid
			return -1
	return -1

## Lane charter-handover: the firms of citizens workplaces, [[bldg, fid, owner household]] (live ones only).
## (Lane charter-perf: one pass over the rows; each workplace has one row, so this is firm_of_building per row.)
func handover_firms() -> Array:
	var out: Array = []
	for row in cit_hand.get("rows", []):
		var fid := int(row[1])
		if fid >= 0 and fid < firms.n and firms.status[fid] != DE.FS_FREE and int(firms.serial[fid]) == int(row[3]):
			out.append([int(row[0]), fid, int(row[2])])
	return out

## Lane charter-perf: a copy of everything handover_firms() and labor.workers_at read, for a host that caches what it
## derives from them (the citizens host's firm sync, every tick): handover_same(snap) is true while none of it changed
## (a few packed-array compares, nothing allocated). Never saved; the sim never reads it.
func handover_snap() -> Array:
	return [cit_hand.get("rows"), firms.n, labor.em_work.duplicate(), firms.status.duplicate(),
		firms.serial.duplicate()]

func handover_same(snap: Array) -> bool:
	return snap.size() == 5 and is_same(snap[0], cit_hand.get("rows")) and int(snap[1]) == firms.n \
		and snap[2] == labor.em_work and snap[3] == firms.status and snap[4] == firms.serial

# --- Tick and schedule (ECON_CONTRACT 4) -------------------------------------------------------------------------

## Call every sim tick with the sim tick. Runs slot t % 750 when it is the next due slot (0..DE.SLOTS-1), else returns.
func tick(p_sim, t: int) -> void:
	if not _chartered:
		return
	var s := t % DE.HOUR_TICKS
	if s != phase_next:
		return
	sim = p_sim
	_run_slot(s)
	sim = null

## Run one whole hour (all DE.SLOTS slots) back to back: the harness and tests. Needs slot 0 to be due.
func hour(p_sim) -> void:
	if not _chartered:
		return
	if phase_next != 0:
		push_error("Econ.hour: an hour is half done (slot %d due)" % phase_next)
		return
	sim = p_sim
	for s in DE.SLOTS:
		_run_slot(s)
	sim = null

## Run the next due slot only (profilers time slots one by one). Returns the slot run.
func run_next_slot(p_sim) -> int:
	if not _chartered:
		return -1
	var s := phase_next
	sim = p_sim
	_run_slot(s)
	sim = null
	return s

func _run_slot(s: int) -> void:
	var nh := h + 1
	var day_end := nh % DE.HOURS_PER_DAY == 0
	var q_end := nh % DE.HOURS_PER_QUARTER == 0
	var y_end := nh % DE.HOURS_PER_YEAR == 0
	var d := h / DE.HOURS_PER_DAY
	var q := h / DE.HOURS_PER_QUARTER
	ledger.now_h = h
	# One slot per sim tick (ticks 0..SLOTS-1 of the hour); the day-end work is spread so no tick carries it all.
	# The call order is the model's (4.1): splitting it over ticks changes no result.
	match s:
		0:
			_drain_shocks()
			firms.refresh_capacity(h)
			entry.hour(h)                        # the entry pipeline's stage (after the firms' rebuild)
			freight.hour(h)                      # day start: the carriers offer today's slots
		1:
			firms.produce_hour(h)
		2:
			market.clear_b2b_hour(h)
		3:
			households.consume_hour(h)
		4:
			officials.hour(h)                    # a queued lever move, before construction's work
			construction.work_hour(h)
			if day_end:
				officials.day(d)
			if q_end:
				officials.quarter(q)
				bank.quarter_meeting(q)
		5:
			if day_end:
				firms.pay_day(d)
				gov.day_payroll_tax(d)
			firms.daily_slice(h % DE.HOURS_PER_DAY)
			if q_end:
				entry.quarter(q)
		6, 7, 8:
			if day_end:
				labor.match_class(d, s - 6)      # one working class per slot (0, 1, 2), in class order
		9:
			if day_end:
				freight.day_close(d)             # settle the day's trips + carrier costs before the price moves
				market.update_prices_day(d)
				freight.after_prices(d)          # the Transport minister's cap clamps the new national price
		10:
			if day_end:
				_host_sync()
				firms.levels_day(d)
				households.day_close(d)
				contracts.day(d)
			if q_end:
				contracts.quarter(q)
		11:
			if day_end:
				bank.day_close(d)
				gov.day_close(d)
				CivMoney.day(self, d)            # the met civilisations' numbers: their money and their companies
				exchange.day(d)
				fx.day(d)
				CivMoney.quotes(self)
			if q_end:
				firms.quarter_close(q)
				exchange.quarter(q)
				CivMoney.quarter(self)
			if y_end:
				stats.year_close(h / DE.HOURS_PER_YEAR)
		12:
			stats.hour_close(h)
			news.scan_hour(h)
			exchange.hour(h)
			gov.hour(h)
			contracts.hour(h)
			if day_end:
				notables.day(d)                  # who earned a name today (reads only; its news line)
				ledger.roll(DE.PER_DAY)
			if q_end:
				ledger.roll(DE.PER_QUARTER)
			if y_end:
				ledger.roll(DE.PER_YEAR)
			if debug_checks:
				_check_hour()
			_snap_dirty = true
			h = nh
	phase_next = (s + 1) % DE.SLOTS

## Day end, before the households' close: the host's people and housing now (QA S-3), read through the charter input
## the host already builds (colonists x SCALE, housing x SCALE). Hosts without it leave pop and beds to the economy.
func _host_sync() -> void:
	var ho = host()
	if ho == null or not ho.has_method("econ_charter_input"):
		return
	var x: Dictionary = ho.econ_charter_input()
	households.host_sync(int(x.get("pop", 0)), int(x.get("beds", 0)))
	_late_family_firm(x)

## Trade money adapter (sim/trade.gd calls these behind has_method guards; barter until the charter). The colony's
## stock is the state's (public buildings fill it, the state office sells above reserve), so a caravan's coin side
## settles with the treasury: exports are paid in from the outside world (ACC_FOREIGN, SALE_EXPORT), imports are paid
## out to it (IMPORT); both count in GDP's net exports. The foreign account may go negative (net foreign claims).
func trade_ready() -> bool:
	return _chartered

## Our mills the treasury can spend on imports now: its cash above TRADE_KEEP_DAYS days of public payroll.
func trade_cash() -> int:
	if not _chartered:
		return 0
	return maxi(0, ledger.bal(DE.ACC_GOV) - gov.public_payroll_day() * TRADE_KEEP_DAYS)

## One caravan's coin, in our mills (trade.gd converted it with fx.convert): exports in first, then imports out.
## `civ_key` ("civ:<id>") and `memo` are for the caller's own log; the ledger books the trade cause.
func trade_settle(_civ_key: String, import_mills: int, export_mills: int, _memo: String) -> void:
	if not _chartered:
		return
	ledger.transfer(DE.ACC_FOREIGN, DE.ACC_GOV, maxi(0, export_mills), DE.Tag.SALE_EXPORT, DE.Cause.TRADE)
	ledger.transfer(DE.ACC_GOV, DE.ACC_FOREIGN, maxi(0, import_mills), DE.Tag.IMPORT, DE.Cause.TRADE)
	_snap_dirty = true

## Exogenous shock from the colony (fire, storm, raid, depletion ...), applied at the next slot 0 in arrival order.
func push_shock(kind: int, subject: int, mag_bp: int, days: int, cause: int) -> void:
	if not _chartered:
		return
	shocks.append([kind, subject, mag_bp, days, cause])

func _drain_shocks() -> void:
	for sh in shocks:
		if int(sh[0]) == DE.SHOCK_GONE:
			firms.building_gone(self, int(sh[1]), int(sh[4]))   # rel-fix: the news names the company, not the town
			continue
		firms.apply_shock(int(sh[0]), int(sh[1]), int(sh[2]), int(sh[3]), int(sh[4]))
		news.log(DE.NewsKind.SHOCK, int(sh[1]), int(sh[4]), int(sh[2]), int(sh[0]), int(sh[3]))
	shocks.clear()

# --- Commands (ECON_CONTRACT 6) ----------------------------------------------------------------------------------

## Who holds the lever this command pulls: {} = the player, else {role, role_id, role_name, official, reason}.
func lever_owner(cmd: Dictionary) -> Dictionary:
	var r: int = officials.owner_role(cmd)
	if r < 0:
		return {}
	var who: String = officials.official_name(r)
	return {"role": r, "role_id": DE.ROLE_IDS[r], "role_name": DE.ROLES[r].name, "official": who,
		"held": officials.is_held(r, officials.setting_key(cmd)),
		"reason": "The %s%s runs this. You can still set it yourself: they stay on." % [DE.ROLES[r].name.to_lower(),
			(" (" + who + ")") if who != "" else ""]}

## Validate and apply an econ_* command. Returns "" or a reason the sim shows (sim.event).
func apply_command(cmd: Dictionary, p_sim) -> String:
	var c := CE.normalize(cmd)
	var why := CE.validate(c)
	if why != "":
		return why
	var ty := String(c.type)
	if ty == "econ_charter":
		if _chartered:
			return "The town already has a charter."
		if p_sim == null or p_sim.colony == null or not p_sim.colony.has_method("econ_charter_input"):
			return "There is no colony to charter."
		return charter(p_sim.colony.econ_charter_input(), int(p_sim.tick))
	if not _chartered:
		return "The town has no charter yet."
	# v021-edminister (Owen 12-11): the player's command on a lever an official runs goes through and the official stays
	# on (officials.overruled: the setting is held by the player, the official remembers it). Only another official's
	# command on that lever is refused.
	var over := -1
	if not ty.ends_with("_official") and ty != "econ_investigate" and ty != "econ_hand_back":
		var own := lever_owner(c)
		if not own.is_empty() and c.has("by") and int(c.by) != int(own.role):
			var rf := own.duplicate()
			rf["cmd"] = c
			refusals.append(rf)
			return String(own.reason)
		if not own.is_empty() and not c.has("by"):
			over = int(own.role)
	var prev_sim = sim                  # officials call this mid-tick: keep the tick's host
	if p_sim != null:
		sim = p_sim
	var r := _dispatch(ty, c)
	sim = prev_sim
	if r == "":
		_snap_dirty = true                # v0.2.0 bug 2: early-return levers (shares, award, privatize) refresh the UI too
	if c.has("by") and r == "":
		news.log(DE.NewsKind.OFFICIAL_DECISION, int(c.by), DE.Cause.OFFICIAL, 0, CE.TYPES.find(ty), 0)
	if over >= 0 and r == "":
		officials.overruled(over, c)
	return r

## An official pulls a lever it owns (same validate + dispatch path as the player). Called from officials.day/quarter.
func apply_official(role: int, cmd: Dictionary) -> String:
	var c: Dictionary = cmd.duplicate(true)
	c["by"] = role
	if not c.has("tick"):
		c["tick"] = 0
	return apply_command(c, sim)

func _dispatch(ty: String, c: Dictionary) -> String:
	match ty:
		"econ_set_tax":
			gov.set_tax(String(c.which), int(c.cls), int(c.bp), _by(c))
		"econ_set_rate":
			bank.set_rate(int(c.bp), _by(c))
		"econ_set_rate_auto":
			bank.set_rate_auto(bool(c.on), _by(c))
		"econ_set_benefit":
			gov.set_benefit(int(c.n), _by(c))
		"econ_set_min_wage":
			gov.set_min_wage(int(c.n), _by(c))
		"econ_set_pub_wage":
			gov.set_pub_wage(int(c.cls), int(c.n), _by(c))
		"econ_set_jobs":
			gov.set_jobs(int(c.bldg), int(c.n), _by(c))
		"econ_zone_paint":
			zoning.paint(int(c.x), int(c.y), int(c.x2), int(c.y2), int(c.z))
		"econ_district_paint":
			if bool(c.on) and Levels.level_unlocked(host(), "mill", 6) != "":
				return "Unlock level 6 to paint a tower district."
			return zoning.paint_district(int(c.x), int(c.y), int(c.x2), int(c.y2), bool(c.on))
		"econ_approve_project":
			construction.approve(int(c.pid), bool(c.yes), _by(c))
		"econ_post_contract":
			if contracts.post(c.spec, _by(c)) < 0:
				return contracts.last_error()
		"econ_award":
			return contracts.award(int(c.cid), int(c.fid), _by(c))
		"econ_auto_award":
			contracts.set_auto_award(bool(c.on), String(c.mode), _by(c))
		"econ_cancel_contract":
			contracts.cancel(int(c.cid))
		"econ_privatize":
			if c.has("fid"):   # lane v021-govfix G4: a state company's stake (CE.privatize_firm)
				return gov.privatize_firm(int(c.fid), _by(c))
			return gov.privatize(int(c.bldg), _by(c))
		"econ_nationalize":
			return gov.nationalize(int(c.fid), _by(c))
		"econ_set_state_firm":
			return gov.set_state_firm(int(c.fid), String(c.what), int(c.n))
		"econ_buy_shares":
			return exchange.buy_shares(int(c.fid), int(c.n))
		"econ_sell_shares":
			return exchange.sell_shares(int(c.fid), int(c.n))
		"econ_set_directive":
			return exchange.set_directive(int(c.fid), c.d)
		"econ_set_reserve":
			gov.set_reserve(Defs.RES_IDS.find(String(c.good)), int(c.n), _by(c))
		"econ_set_subsidy":
			gov.set_subsidy(DE.good(String(c.good)), int(c.bp), _by(c))
		"econ_hire_official":
			return officials.hire(DE.ROLE_IDS.find(String(c.role)), int(c.cand))
		"econ_fire_official":
			return officials.fire(DE.ROLE_IDS.find(String(c.role)))
		"econ_investigate":
			return officials.investigate(DE.ROLE_IDS.find(String(c.role)))
		"econ_set_school":          # v021-edminister: the families' school laws, through the families' own path
			var col = host()
			if col == null or not ("cit" in col) or col.cit == null or not bool(col.cit.jobs_on):
				return "Schools need wage jobs on in this world."
			return col.cit.apply_command({"type": "cit_law", "name": String(c.name), "value": int(c.n)})
		"econ_hand_back":
			return officials.hand_back(DE.ROLE_IDS.find(String(c.role)), String(c.key))
		"econ_set_freight_cap":
			return freight.set_cap(int(c.n), _by(c))
		"econ_freight_cover":
			return freight.set_cover(bool(c.on), _by(c))
		"econ_freight_nationalize":
			return freight.nationalize(int(c.co), _by(c))
		"econ_freight_privatize":
			return freight.privatize(int(c.line), _by(c))
		"econ_gov_borrow", "econ_gov_repay":   # v021-govborrow: the player borrows / pays back (toast with the real amount)
			var why: String = gov.borrow_cmd(int(c.n), _by(c)) if ty == "econ_gov_borrow" else gov.repay_cmd(int(c.n), _by(c))
			_snap_dirty = true
			if why == "" and sim != null and sim.has_method("event"):
				sim.event(gov.last_note, int(sim.acting))
			return why
	_snap_dirty = true
	return ""

## Who pulled a lever: an official (apply_official sets "by") or the player. Logged as the cause of the change.
func _by(c: Dictionary) -> int:
	return DE.Cause.OFFICIAL if c.has("by") else DE.Cause.PLAYER

# --- Indicators and UI ---------------------------------------------------------------------------------------------

## Current value of indicator id (DE.Ind). Exact ones are read here; the rest come from stats.
func indicator(id: int) -> int:
	match id:
		DE.Ind.U_BP:
			var lf := 0
			var emp := 0
			for c in DE.WORK_CLS:
				lf += households.lf(c)
				emp += households.emp(c)
			return F.ratio_bp(lf - emp, lf)
		DE.Ind.RATE_BP:
			return bank.rate_bp()
		DE.Ind.TREASURY:
			return ledger.bal(DE.ACC_GOV)
		DE.Ind.GOV_DEBT:
			return ledger.loan(DE.ACC_GOV)
		DE.Ind.MONEY:
			return ledger.money_supply()
		DE.Ind.FIRMS:
			return firms.count()
		DE.Ind.POP:
			return households.pop_total()
	return stats.indicator(id)

func why(id: int) -> Array:
	return stats.why(id)

## Read-only dict for the UI (ECON_CONTRACT 8). Rebuilt at most once per econ hour (lazily, on the first read after
## slot 12, a charter, a command or a load). Never mutate it.
func snapshot() -> Dictionary:
	if _snap_dirty:
		_snap = _build_snapshot()
		_snap_dirty = false
	return _snap

func _build_snapshot() -> Dictionary:
	var s := {"chartered": _chartered, "h": h, "day": h / DE.HOURS_PER_DAY, "quarter": h / DE.HOURS_PER_QUARTER,
		"year": h / DE.HOURS_PER_YEAR, "hour_of_day": h % DE.HOURS_PER_DAY,
		"currency": {"name": currency.name(), "symbol": currency.symbol()}}
	if not _chartered:
		return s
	var ind := {}
	for i in DE.IND_COUNT:
		ind[DE.IND_IDS[i]] = indicator(i)
	s["ind"] = ind
	var dep: Array = []
	for c in DE.CLS_COUNT:
		dep.append(ledger.bal(DE.ACC_HH + c))
	var flows := {}
	for k in DE.TAG_COUNT:
		var v: int = ledger.flow(k, DE.PER_PREV_DAY)
		if v != 0:
			flows[DE.TAG_IDS[k]] = v
	s["ledger"] = {"gov": ledger.bal(DE.ACC_GOV), "bank": ledger.bal(DE.ACC_BANK), "hh_dep": dep,
		"loans_firm": bank.loans_firm(), "loans_gov": bank.loans_gov(), "flows_prev_day": flows}
	for i in MOD_KEYS.size():
		s[MOD_KEYS[i]] = _mods[i].snapshot_part()
	return s

# --- Invariants (ECON_CONTRACT 9) ----------------------------------------------------------------------------------

## I1 (money), I2 (no negative stock; negative cash only in DISTRESS), I3 (0 <= emp <= lf <= pop). [] = OK.
func check_invariants() -> Array:
	var out: Array = ledger.check()
	for fid in firms.n:
		var st: int = firms.status[fid]
		if st == DE.FS_FREE:
			continue
		if firms.inv_out[fid] < 0:
			out.append("I2 firm %d inv_out %d" % [fid, firms.inv_out[fid]])
		for k in DE.MAX_INPUTS:
			if firms.inv_in[fid * DE.MAX_INPUTS + k] < 0:
				out.append("I2 firm %d inv_in[%d] %d" % [fid, k, firms.inv_in[fid * DE.MAX_INPUTS + k]])
		var cash: int = ledger.bal(DE.ACC_FIRM + fid)
		if cash < 0 and st != DE.FS_DISTRESS:
			out.append("I2 firm %d cash %d while not in distress" % [fid, cash])
	var ho = host()
	if ho != null:
		for r in Defs.RES_COUNT:
			if ho.econ_stock(r) < 0:
				out.append("I2 colony stock %s %d" % [Defs.RES_IDS[r], ho.econ_stock(r)])
	for c in DE.CLS_COUNT:
		var p: int = households.pop(c)
		var l: int = households.lf(c)
		var e: int = households.emp(c)
		if e < 0 or e > l or l > p:
			out.append("I3 class %s emp %d lf %d pop %d" % [DE.CLS_IDS[c], e, l, p])
	out.append_array(freight.check())
	return out

func _check_hour() -> void:
	var f := check_invariants()
	if not f.is_empty():
		inv_fail += 1
		if inv_first == "":
			inv_first = "h=%d %s" % [h, f[0]]

# --- Save, load, hash (ECON_CONTRACT 7) ---------------------------------------------------------------------------

func to_dict() -> Dictionary:
	if not _chartered:
		return {"v": SAVE_V, "chartered": false}
	var d := {"v": SAVE_V, "chartered": true, "h": h, "phase_next": phase_next, "seed": world_seed,
		"difficulty": difficulty, "charter_tick": charter_tick, "shocks": shocks.duplicate(true),
		"ledger": ledger.to_dict()}
	for i in MOD_KEYS.size():
		var md: Dictionary = _mods[i].to_dict()
		if md.is_empty() and (MOD_KEYS[i] == "freight" or MOD_KEYS[i] == "notables"):
			continue                             # optional key: absent = no carriers / nobody notable yet (older saves hash the same)
		d[MOD_KEYS[i]] = md
	if not cit_hand.is_empty():
		d["cit"] = cit_hand.duplicate(true)      # lane charter-handover: optional (absent = not a citizens charter)
	return d

func from_dict(d0: Dictionary) -> void:
	var d: Dictionary = F.ints(d0)
	_reset_all()
	if not bool(d.get("chartered", false)):
		return
	_chartered = true
	h = int(d.get("h", 0))
	phase_next = int(d.get("phase_next", 0))
	var st = d.get("stats", {})
	if typeof(st) == TYPE_DICTIONARY and st.has("xind") and phase_next > 6:
		phase_next += 2                # an 11-slot save (labour in one slot 6): later slots moved up by 2
	world_seed = int(d.get("seed", 0))
	difficulty = int(d.get("difficulty", 1))
	charter_tick = int(d.get("charter_tick", 0))
	shocks = []
	for sh in d.get("shocks", []):         # whole numbers again (JSON has only decimals): the same hash as before the save
		shocks.append((sh as Array).map(func(x): return int(x)))
	var ch = d.get("cit", {})
	cit_hand = ch.duplicate(true) if typeof(ch) == TYPE_DICTIONARY else {}
	ledger.from_dict(d.get("ledger", {}))
	for i in MOD_KEYS.size():
		var md = d.get(MOD_KEYS[i], {})
		_mods[i].from_dict(md if typeof(md) == TYPE_DICTIONARY else {})
	grace_sync()
	_snap_dirty = true

## Sorted-key JSON of the saved state (what the hash covers).
func canonical() -> String:
	return JSON.stringify(to_dict(), "", true)

func state_hash() -> int:
	return canonical().hash()
