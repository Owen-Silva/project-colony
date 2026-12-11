extends RefCounted
## Lane econ-pay (Owen, 0.1.10-dev: "it says none of the business make or pay any money"). Firms in a chartered
## economy pay wages and post a real profit or loss once a quarter closes, and the Economy > Businesses page shows it:
## the firms snapshot carries the columns ui/econ/page_business.gd reads (wage, payroll, profit_q, gov_bp, state,
## listed; they were only in tools/econ_ui_fake.gd, so the live page read 0 for every company). Checked on a fresh
## citizens charter (a 20-family town signs at its Town Hall, then 4 econ days = more than one quarter) and on the
## Developed city start (tests/test_dev_city.gd builds it; its econ already ran to the stock exchange).

const Defs = preload("res://sim/defs.gd")
const Sandbox = preload("res://sim/sandbox.gd")
const Charter = preload("res://sim/charter.gd")
const CE = preload("res://sim/econ/commands_econ.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const CitT = preload("res://tests/test_citizens_charter.gd")
const DevT = preload("res://tests/test_dev_city.gd")
const PageBusiness = preload("res://ui/econ/page_business.gd")
const EconSource = preload("res://ui/econ/econ_source.gd")
const Colony = preload("res://sim/colony.gd")

const SEED := 31
const RUN_DAYS := 4                # > one quarter (DE.QUARTER_DAYS = 3)
const UI_COLS := ["fid", "kind", "status", "level", "workers", "wage", "payroll", "profit_q", "cash", "debt", "state",
	"gov_bp", "listed"]

## A 20-family citizens town signed at its Town Hall (the econ_charter command), then RUN_DAYS econ days.
static func _town_signed():
	var s = CitT._town(SEED)
	var c = s.colony
	if not Charter.hall_done(c):
		c.tech.unlock("civics")
		var hp: Vector2i = Sandbox._spot(s, Charter.KIND, c.home)
		var hid: int = c.place_checked(Charter.KIND, hp.x, hp.y)
		if hid != 0:
			c.debug_complete(hid)
	while s.tick < 600 or s.tick % 750 != 5:
		s.step()
	CitT._send(s, CE.charter(s.tick))
	if not Charter.chartered(c):
		Sandbox.charter(s)
	return s

static func _workers(fm, fid: int) -> int:
	var w := 0
	for c in DE.WORK_CLS:
		w += int(fm.workers_c[fid * DE.CLS_COUNT + c])
	return w

## Pay and profit over `days` econ days: [firms with staff, of them paid a wage, firms with a closed-quarter profit
## != 0, wages paid (mills), quarters closed].
static func _run(s, days: int) -> Array:
	var e = s.colony.econ
	var fm = e.firms
	var q0: int = fm.q_closed
	var wk := 0
	var paid := 0
	var wsum := 0
	for _d in days:
		for _h in DE.HOURS_PER_DAY:
			e.hour(s)
		for c in DE.WORK_CLS:
			wsum += int(fm.wages_paid_day(c))
	var pl := 0
	for fid in fm.active_ids():
		if _workers(fm, fid) > 0:
			wk += 1
			if int(fm.pay_d[fid]) > 0:
				paid += 1
		if fm.profit_q(fid, 0) != 0:
			pl += 1
	return [wk, paid, pl, wsum, int(fm.q_closed) - q0]

## The snapshot columns the Businesses page reads exist, line up with fid, and are not all zero where staff work.
static func _ui_cols(t, e, tag: String) -> void:
	e._snap_dirty = true
	var f: Dictionary = e.snapshot().get("firms", {})
	var n: int = f.get("fid", []).size()
	var miss: Array = []
	for col in UI_COLS:
		if not f.has(col) or f[col].size() != n:
			miss.append(col)
	t.check(miss.is_empty(), "%s: firms snapshot has every Businesses column (missing %s)" % [tag, str(miss)])
	if not miss.is_empty():
		return
	var staffed := 0
	var wage_ok := 0
	var prof := 0
	for i in n:
		if PageBusiness._col(f, "workers", i) > 0:
			staffed += 1
			if PageBusiness._col(f, "wage", i) > 0 and PageBusiness._col(f, "payroll", i) > 0:
				wage_ok += 1
		if PageBusiness._col(f, "profit_q", i) != 0:
			prof += 1
	t.check(staffed > 0 and wage_ok * 10 >= staffed * 9,
		"%s: the page shows a wage and payroll for staffed companies (%d of %d)" % [tag, wage_ok, staffed])
	t.check(prof * 2 >= n, "%s: the page shows a last-quarter profit or loss for most companies (%d of %d)" % [tag, prof, n])

func test_econ_pay_charter_town(t) -> void:
	var s = _town_signed()
	var e = s.colony.econ
	t.check(e != null and e.chartered(), "the town signs its charter")
	if e == null or not e.chartered():
		return
	var r := _run(s, RUN_DAYS)
	print("econ_pay town: staffed %d, paid %d, profit/loss %d, wages %d mills, quarters %d" % r)
	t.check(int(r[4]) >= 1, "a quarter closed in %d days (%d)" % [RUN_DAYS, int(r[4])])
	t.check(int(r[0]) > 0, "firms have staff after the charter (%d)" % int(r[0]))
	t.check(int(r[1]) * 10 >= int(r[0]) * 9, "staffed firms pay their payroll (%d of %d)" % [int(r[1]), int(r[0])])
	t.check(int(r[3]) > 0, "wages flow to households (%d mills)" % int(r[3]))
	t.check(int(r[2]) > 0, "firms post a real profit or loss for the closed quarter (%d)" % int(r[2]))
	_ui_cols(t, e, "town")

func test_econ_pay_dev_city(t) -> void:
	var got: Array = DevT._built()
	var s = got[0]
	var e = s.colony.econ
	t.check(e != null and e.chartered(), "developed city chartered")
	if e == null:
		return
	_ui_cols(t, e, "dev city")
	var r := _run(s, 0)            # the shared city is not run on (other dev city tests read it); its econ ran 30+ days
	var w := 0
	for c in DE.WORK_CLS:
		w += int(e.firms.wages_paid_day(c))
	print("econ_pay dev city: staffed %d, paid %d, profit/loss %d, last day wages %d mills" % [r[0], r[1], r[2], w])
	t.check(int(r[1]) * 10 >= int(r[0]) * 9, "dev city: staffed firms pay their payroll (%d of %d)" % [int(r[1]), int(r[0])])
	t.check(w > 0, "dev city: wages flow to households (%d mills on the last day)" % w)
	t.check(int(r[2]) > 0, "dev city: firms post a real profit or loss (%d)" % int(r[2]))

## Owen's "Building #1: 1045 jobs": the charter books every adult with no workplace of their own (haulers, builders,
## crews) as public jobs at the supply crate (ECON_CONTRACT 10 item 4), so that row is the camp crew, by design. The page
## names it so; no other public row holds more jobs than its building has places.
func test_econ_pay_public_jobs_spread(t) -> void:
	var got: Array = DevT._built()
	var s = got[0]
	var c = s.colony
	var e = c.econ
	if e == null or not e.chartered():
		t.check(false, "developed city chartered")
		return
	var src = EconSource.new()
	src.sim = s
	var page = PageBusiness.new()
	page.screen = {"source": src}
	var crate_rows := 0
	for row in e.gov.pub_jobs:
		var bid := int(row[0])
		var jobs := int(row[2]) + int(row[3]) + int(row[4])
		var kind: String = src.building_kind(bid)
		var nm: String = page._pub_name(bid, int(row[1]))
		if kind == "crate":
			crate_rows += 1
			t.check(nm == PageBusiness.CREW_NAME, "the crate row reads as the camp crew (%s)" % nm)
			continue
		t.check(not nm.begins_with("Building #"), "public row %d (%s) has a real name (%s)" % [bid, kind, nm])
		var b = c.building(bid)
		var cap: int = int(Colony.def(kind).get("cap", 0)) * Colony.ECON_SCALE if b != null else 0
		if cap > 0:
			t.check(jobs <= cap, "public row %d (%s): %d jobs within its %d places" % [bid, kind, jobs, cap])
	t.check(crate_rows <= 1, "at most one camp crew row (%d)" % crate_rows)
	page.free()
