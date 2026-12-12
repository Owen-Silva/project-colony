extends RefCounted
## Lane v021-oldpay. Owen's world is on the old dev build e75c1407 (before crewwage f4d1a8c9): chartered, jobs on,
## day 121, 136 people; the Works crew tab says Places 0 / Hired 10 (after Fire all), yet the Spending tooltip says
## "Public wages 98,518 a year" and no townsperson works for the state. His save holds the camp's big public row
## from the handover ([1,-1,288,319,0]) and the state's labour account at ~146 labour + ~169 skilled employed: ~315
## invisible econ workers on the public payroll. This test puts a chartered, jobs-on Chill citizens town (the
## crewwage fixture) into that old state through the save path (to_dict, edit, from_dict, as an old save arrives),
## then steps sunrises and asserts:
##   the first sunrise sets the rows from the crew (posts = crew x ECON_SCALE);
##   the state's headcount is at or below its posts within N days (N printed; want 1) and the posts are staffed
##   (the state posts what its rows hold: heads = posts after the match, so the crew draws its public wage);
##   the day's WAGE_PUBLIC = the crew's public bill (crew_wage_day);
##   once the crew is gone (every building's staff fired) WAGE_PUBLIC is 0 and the budget's yearly rate falls;
##   the people let go are unemployed in the econ (not lost), and the ledger still sums (ledger.check()).
## Numbers only from the brief (handoffs/v021-oldpay.md); Owen's save is never read.

const DE = preload("res://sim/econ/defs_econ.gd")
const HostColony = preload("res://sim/citizens/host_colony.gd")
const CW = preload("res://tests/test_crew_wage.gd")

const SEED := 43
const OLD_CAMP := [288, 319, 0]                                          # econ.gov.pub_jobs camp row [1,-1,288,319,0]
const OLD_ROWS := [[125, -1, 0, 3, 0], [190, 11, 9, 1, 0], [192, 13, 3, 7, 0], [193, 14, 0, 8, 2], [194, -1, 0, 1, 0]]
const OLD_PUB_WAGE := [26623, 44749, 85812, 0]                           # econ.gov.pub_wage
const OLD_GOV := [[150, 26623, 146], [169, 44749, 169], [2, 85812, 0]]   # econ.labor.rows, acct 0: [want, wage, work]

var _w: Dictionary = {}

static func _heads(e) -> Array:
	var out: Array = []
	for c in DE.WORK_CLS:
		out.append(int(e.labor.workers_at(DE.ACC_GOV, c)))
	return out

static func _wanted(e) -> Array:
	var out: Array = []
	for c in DE.WORK_CLS:
		out.append(int(e.labor.wanted_at(DE.ACC_GOV, c)))
	return out

static func _sum(a: Array) -> int:
	var n := 0
	for x in a:
		n += int(x)
	return n

static func _unemp(e) -> int:
	var n := 0
	for c in DE.WORK_CLS:
		n += int(e.households.unemp(c))
	return n

## One reading of the state's public payroll (all integer).
static func _read(s) -> Dictionary:
	var c = s.colony
	var e = c.econ
	var wd: Dictionary = e.gov.crew_wage_day()
	var b: Dictionary = e.gov.budget()
	return {"day": int(c.cit_host.cit_day()), "crew": c.cit.crew_ids().size(), "places": int(c.cit.crew_places()),
		"posts": CW._posts(e), "wanted": _wanted(e), "heads": _heads(e), "bill": int(wd.bill),
		"wp_prev_day": int(e.ledger.flow(DE.Tag.WAGE_PUBLIC, DE.PER_PREV_DAY)),
		"wp_rate_y": int(b.spend_rate.get("wage_public", -1)), "unemp": _unemp(e), "ledger": e.ledger.check().size()}

## The old state, through the save path: the camp row and Owen's building rows mapped onto this world's public
## buildings, his public wages, the state's labour account at his headcount (the extra heads added to the econ's
## pop / lf / emp so nobody else's job or unemployment moves).
static func _old_save(s) -> Dictionary:
	var o := _old_dict(s)
	var s2 = CW.Sim.new()
	s2.from_dict(o.d)
	o["s"] = s2
	return o

## The edited save dict (s.to_dict() with the old public rows / wages / labour account), plus the camp id and the
## mapping of Owen's building ids onto this world's. Also used by tools/qa/govborrow_qa.gd, which writes it as a save
## file and loads it through the game's own Load.
static func _old_dict(s) -> Dictionary:
	var c = s.colony
	var d: Dictionary = JSON.parse_string(JSON.stringify(s.to_dict()))
	var ed: Dictionary = d.colony.econ
	var camp := 0
	for b in c.buildings:
		if b.kind == "crate" and int(b.get("own", 0)) == 0 and (camp == 0 or int(b.id) < camp):
			camp = int(b.id)
	var ids: Array = []
	for row in c.econ.gov.pub_jobs:
		if int(row[0]) != camp and not ids.has(int(row[0])):
			ids.append(int(row[0]))
	for row in c.cit_host.pub_staff_rows():
		if not ids.has(int(row.id)) and int(row.id) != camp:
			ids.append(int(row.id))
	var rows: Array = [[camp, -1, OLD_CAMP[0], OLD_CAMP[1], OLD_CAMP[2]]]
	var mapped: Array = []
	for k in OLD_ROWS.size():
		if k >= ids.size():
			break
		var o: Array = OLD_ROWS[k]
		rows.append([int(ids[k]), int(o[1]), int(o[2]), int(o[3]), int(o[4])])
		mapped.append([int(o[0]), int(ids[k])])
	ed.gov.pub_jobs = rows
	ed.gov.pub_wage = OLD_PUB_WAGE.duplicate()
	var lr: Array = ed.labor.rows
	var keep: Array = []
	var was := [0, 0, 0]
	for k in range(0, lr.size() - 3, 4):
		var i := int(lr[k])
		if i >= DE.ACC_GOV * DE.WORK_CLS and i < (DE.ACC_GOV + 1) * DE.WORK_CLS:
			was[i - DE.ACC_GOV * DE.WORK_CLS] = int(lr[k + 3])
			continue
		keep.append_array([lr[k], lr[k + 1], lr[k + 2], lr[k + 3]])
	for cl in DE.WORK_CLS:
		var g: Array = OLD_GOV[cl]
		keep.append_array([DE.ACC_GOV * DE.WORK_CLS + cl, int(g[0]), int(g[1]), int(g[2])])
	ed.labor.rows = keep
	for cl in DE.WORK_CLS:
		var add: int = int(OLD_GOV[cl][2]) - int(was[cl])
		ed.hh.pop[cl] = int(ed.hh.pop[cl]) + add
		ed.hh.lf[cl] = int(ed.hh.lf[cl]) + add
		ed.hh.emp[cl] = int(ed.hh.emp[cl]) + add
	return {"d": d, "camp": camp, "mapped": mapped, "was": was}

static func _run() -> Dictionary:
	var s = CW._town(SEED, true)
	var c = s.colony
	var e = c.econ
	var r := {"chartered": e != null and e.chartered() and c.cit.crew_money()}
	if not bool(r.chartered):
		return r
	CW._sunrise(s)
	# Ten on the crew, then Fire all (places 0 set; the building staff's places stay in this build).
	CW._send(s, {"type": "cit_crew", "slots": 10, "pay": int(c.cit.gov.crew_pay)})
	CW._sunrise(s)
	CW._send(s, {"type": "cit_crew", "slots": 0, "pay": int(c.cit.gov.crew_pay)})
	r["fresh"] = _read(s)
	var o := _old_save(s)
	var s2 = o.s
	r["camp"] = o.camp
	r["mapped"] = o.mapped
	r["loaded"] = _read(s2)
	r["loaded_rows"] = s2.colony.econ.gov.pub_jobs.duplicate(true)
	# Sunrises after the load: the rows follow the crew; the state's account falls to its posts.
	var days: Array = []
	var n_ok := -1
	for k in 4:
		CW._sunrise(s2)
		var x := _read(s2)
		x["at"] = {}
		for row in s2.colony.econ.gov.pub_jobs:
			x.at[int(row[0])] = int(s2.colony.econ.gov._row_jobs(row))
		days.append(x)
		if n_ok < 0 and _sum(x.heads) <= int(x.posts):
			n_ok = k + 1
	r["days"] = days
	r["n_ok"] = n_ok
	r["crew_at"] = {}
	for aid in s2.colony.cit.crew_ids():
		var bid: int = int(s2.colony.cit_host.cit_agent(int(aid)).get("b", 0))
		r.crew_at[bid] = int(r.crew_at.get(bid, 0)) + 1
	# The crew goes: every building's staff fired; the next sunrise ends with nobody on it.
	var u0 := _unemp(s2.colony.econ)
	for row in s2.colony.cit_host.pub_staff_rows():
		if int(row.want) > 0:
			CW._send(s2, {"type": "cit_staff", "id": int(row.id), "n": 0})
	var after: Array = []
	for k in 4:
		CW._sunrise(s2)
		after.append(_read(s2))
	r["after"] = after
	r["u0"] = u0
	r["hash"] = s2.state_hash()
	return r

func _world() -> Dictionary:
	if _w.is_empty():
		_w = _run()
		print("OLDPAY fresh=%s" % [_w.get("fresh")])
		print("OLDPAY camp=%s mapped=%s loaded=%s" % [_w.get("camp"), _w.get("mapped"), _w.get("loaded")])
		print("OLDPAY loaded_rows=%s" % [_w.get("loaded_rows")])
		for x in _w.get("days", []):
			print("OLDPAY day=%s" % [x])
		print("OLDPAY n_ok=%s crew_at=%s" % [_w.get("n_ok"), _w.get("crew_at")])
		for x in _w.get("after", []):
			print("OLDPAY after=%s" % [x])
	return _w

func test_oldsave_pubpay_loads_old_state(t) -> void:
	var r := _world()
	t.check(bool(r.chartered), "the fixture town is chartered with jobs on")
	if not r.has("loaded"):
		return
	var l: Dictionary = r.loaded
	t.check(_sum(l.heads) == 146 + 169, "the old save loads with ~315 public heads (%s)" % [l.heads])
	var want_posts: int = OLD_CAMP[0] + OLD_CAMP[1] + OLD_CAMP[2]
	for k in (r.mapped as Array).size():
		want_posts += int(OLD_ROWS[k][2]) + int(OLD_ROWS[k][3]) + int(OLD_ROWS[k][4])
	t.check(int(l.posts) == want_posts, "the old rows load as saved: camp + %d building rows (%d posts, want %d)" % [
		(r.mapped as Array).size(), int(l.posts), want_posts])
	t.check(int(l.ledger) == 0, "the ledger sums after the load (%d problems)" % int(l.ledger))

func test_oldsave_pubpay_first_sunrise_rows_follow_crew(t) -> void:
	var r := _world()
	if not r.has("days"):
		t.check(false, "the run reached the sunrises")
		return
	for x: Dictionary in r.days:
		t.check(int(x.posts) == int(x.crew) * HostColony.ECON_SCALE, "day %d: posts = crew x %d (%d posts, crew %d)" % [
			int(x.day), HostColony.ECON_SCALE, int(x.posts), int(x.crew)])
	var last: Dictionary = r.days[-1]
	var bad := 0
	for bid in last.at:
		if int(bid) != int(r.camp) and int(last.at[bid]) != int(r.crew_at.get(int(bid), 0)) * HostColony.ECON_SCALE:
			bad += 1
	t.check(bad == 0, "each building row = its crew x %d (rows %s, crew at %s)" % [HostColony.ECON_SCALE, last.at, r.crew_at])
	t.check(int(last.at.get(int(r.camp), 0)) < OLD_CAMP[0] + OLD_CAMP[1], "the camp row is no longer the handover's 607 posts")

func test_oldsave_pubpay_headcount_to_posts(t) -> void:
	var r := _world()
	if not r.has("days"):
		t.check(false, "the run reached the sunrises")
		return
	t.check(int(r.n_ok) == 1, "the state's headcount is at or below its posts after 1 sunrise (N = %d)" % int(r.n_ok))
	var last: Dictionary = r.days[-1]
	t.check(_sum(last.wanted) == int(last.posts), "the state posts what its rows hold (wanted %s = %d posts)" % [last.wanted, int(last.posts)])
	t.check(_sum(last.heads) == int(last.posts), "the crew's posts are staffed: heads = posts (%s vs %d)" % [last.heads, int(last.posts)])
	for x: Dictionary in r.days:
		t.check(absi(int(x.wp_prev_day) - int(x.bill)) <= int(x.bill) / 10 or int(x.day) == int(r.days[0].day),
			"day %d: WAGE_PUBLIC paid ~ the crew's public bill (%d vs %d)" % [int(x.day), int(x.wp_prev_day), int(x.bill)])
		t.check(int(x.ledger) == 0, "day %d: the ledger sums" % int(x.day))
	t.check(int(last.bill) > 0, "the crew draws its public wage (bill %d a day)" % int(last.bill))

func test_oldsave_pubpay_crew_gone_pay_zero(t) -> void:
	var r := _world()
	if not r.has("after"):
		t.check(false, "the run reached the crew leaving")
		return
	var a: Array = r.after
	var end: Dictionary = a[-1]
	t.check(int(end.crew) == 0 and int(end.posts) == 0, "the crew left: 0 crew, 0 posts (%d, %d)" % [int(end.crew), int(end.posts)])
	t.check(_sum(end.heads) == 0 and int(end.bill) == 0, "no public heads, no bill (%s, %d)" % [end.heads, int(end.bill)])
	t.check(int(end.wp_prev_day) == 0, "the day's WAGE_PUBLIC is 0 (%d)" % int(end.wp_prev_day))
	var mono := true
	for k in range(1, a.size()):
		if int(a[k].wp_rate_y) > int(a[k - 1].wp_rate_y):
			mono = false
	t.check(mono, "the budget's yearly Public wages rate only falls once the crew is gone (%s)" % [a.map(func(x): return int(x.wp_rate_y))])
	t.check(int(end.wp_rate_y) < int(r.days[0].wp_rate_y) or int(r.days[0].wp_rate_y) == 0,
		"the yearly rate is below the first post-load day's (%d < %d)" % [int(end.wp_rate_y), int(r.days[0].wp_rate_y)])
	t.check(int(end.ledger) == 0, "the ledger sums at the end")

func test_oldsave_pubpay_let_go_unemployed(t) -> void:
	var r := _world()
	if not r.has("days"):
		t.check(false, "the run reached the sunrises")
		return
	var l: Dictionary = r.loaded
	var d1: Dictionary = r.days[0]
	var gone: int = _sum(l.heads) - _sum(d1.heads)
	t.check(gone > 0, "the first sunrise lets the invisible staff go (%d)" % gone)
	t.check(int(d1.unemp) > int(l.unemp), "they are unemployed in the econ (unemp %d -> %d, %d let go)" % [
		int(l.unemp), int(d1.unemp), gone])
