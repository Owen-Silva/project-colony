extends SceneTree
## Lane econ-pay: do firms pay wages and post profits after the charter? Builds a world, then runs `days` econ days
## and prints, per day, 8 firms (workers, labour wage offered, payroll due, revenue, costs, profit this quarter so far,
## profit of the last closed quarter, cash, status) plus the economy's wage flows and the biggest public-job rows.
##   godot --headless --path . -s tools/econ_pay_probe.gd -- --case=dev|town [--days=30] [--seed=7] [--families=N]
## dev = the Developed city start (sim/dev_city.gd, econ already run to the exchange; days run with Econ.hour as
## dev_city does); town = a 20-family citizens town (tests/test_citizens_charter.gd _town) signs at its Town Hall
## (the econ_charter command) and runs on with Sim.step (real ticks).
## Also prints what the Economy > Businesses table would read from the snapshot ("EPP UI ...").
const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Sandbox = preload("res://sim/sandbox.gd")
const DevCity = preload("res://sim/dev_city.gd")
const Charter = preload("res://sim/charter.gd")
const Commands = preload("res://sim/commands.gd")
const CE = preload("res://sim/econ/commands_econ.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const CitT = preload("res://tests/test_citizens_charter.gd")

var kase := "dev"
var days := 30
var wseed := 7
var families := -1
var pre_days := 0      # town: days of play before signing (0 = half a day)

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--case="):
			kase = a.substr(7)
		elif a.begins_with("--days="):
			days = a.substr(7).to_int()
		elif a.begins_with("--seed="):
			wseed = a.substr(7).to_int()
		elif a.begins_with("--families="):
			families = a.substr(11).to_int()
		elif a.begins_with("--pre="):
			pre_days = a.substr(6).to_int()
	var t0 := Time.get_ticks_msec()
	var s = _dev() if kase == "dev" else _town()
	if s == null:
		print("EPP FAIL no world")
		quit(1)
		return
	var e = s.colony.econ
	print("EPP BUILT case=%s ms=%d econ_day=%d chartered=%s" % [kase, Time.get_ticks_msec() - t0, e.h / DE.HOURS_PER_DAY, str(e.chartered())])
	var pick := _pick(e)
	_pub(e, "start")
	_ui(e, "start")
	_line(e, pick, 0)
	for d in range(1, days + 1):
		if kase == "dev":
			for _h in DE.HOURS_PER_DAY:
				e.hour(s)
		else:
			for _t in Defs.DAY_TICKS:
				s.step()
		_line(e, pick, d)
	_pub(e, "end")
	_ui(e, "end")
	_totals(e)
	print("EPP DONE case=%s days=%d ms=%d" % [kase, days, Time.get_ticks_msec() - t0])
	quit(0)

func _dev():
	Sim.citizens_new_worlds = true
	var s = Sim.new(); s.new_game(wseed)
	Sim.citizens_new_worlds = false
	s.enqueue(Commands.set_difficulty(0, Defs.Difficulty.CHILL))
	var r: Dictionary = DevCity.setup_new(s, DevCity.FAMILIES if families < 0 else families)
	print("EPP DEV charter='%s' open_day=%d econ_days=%d people=%d crew=%d" % [String(r.get("charter", "")),
		int(r.get("open_day", -1)), int(r.get("econ_days", 0)), int(r.get("people", 0)), int(r.get("crew", 0))])
	return s

func _town():
	var s = CitT._town(wseed)
	var c = s.colony
	if not Charter.hall_done(c):
		c.tech.unlock("civics")
		var hp: Vector2i = Sandbox._spot(s, Charter.KIND, c.home)
		var hid: int = c.place_checked(Charter.KIND, hp.x, hp.y)
		if hid != 0:
			c.debug_complete(hid)
	var pre: int = Defs.DAY_TICKS / 2 if pre_days <= 0 else pre_days * Defs.DAY_TICKS
	while s.tick < pre or s.tick % 750 != 5:
		s.step()
	var at_work := 0
	var spare := 0
	for a in c.agents:
		if int(a.b) != 0:
			at_work += 1
		else:
			spare += 1
	var fam_w := 0
	var fam_b := 0
	for b in c.buildings:
		if int(b.get("own", 0)) > 0 and bool(b.done) and DE.sector(String(b.kind)) >= 0:
			fam_b += 1
			fam_w += int(b.workers)
	print("EPP SIGN tick=%d agents_at_work=%d no_building=%d family_workplaces=%d their_workers=%d" % [s.tick, at_work, spare, fam_b, fam_w])
	CitT._send(s, CE.charter(s.tick))
	if not Charter.chartered(c):
		print("EPP TOWN charter refused: %s (falling back to Sandbox.charter)" % CitT._last_event(s))
		Sandbox.charter(s)
	print("EPP TOWN agents=%d chartered=%s" % [c.agents.size(), str(c.econ != null and c.econ.chartered())])
	if c.econ != null and c.econ.chartered():
		var e = c.econ
		var hh = e.households
		print("EPP HAND rows=%d lf=%s emp=%s gov_work=%s gov_want=%s" % [(e.cit_hand.get("rows", []) as Array).size(),
			str(hh.lf_c), str(hh.emp_c), str([e.labor.workers_at(DE.ACC_GOV, 0), e.labor.workers_at(DE.ACC_GOV, 1), e.labor.workers_at(DE.ACC_GOV, 2)]),
			str([e.labor.wanted_at(DE.ACC_GOV, 0), e.labor.wanted_at(DE.ACC_GOV, 1), e.labor.wanted_at(DE.ACC_GOV, 2)])])
	return s if c.econ != null and c.econ.chartered() else null

## Up to 8 firms: the biggest by staff first, then one of each status seen.
func _pick(e) -> Array:
	var fm = e.firms
	var ids: Array = []
	for fid in fm.active_ids():
		ids.append(int(fid))
	ids.sort_custom(func(a, b) -> bool: return _wk(fm, a) > _wk(fm, b) or (_wk(fm, a) == _wk(fm, b) and a < b))
	var out: Array = []
	var seen := {}
	for fid in ids:
		var st: int = fm.status[fid]
		if not seen.has(st):
			seen[st] = true
			out.append(fid)
	for fid in ids:
		if out.size() >= 8:
			break
		if not out.has(fid):
			out.append(fid)
	print("EPP FIRMS active=%d picked=%s" % [ids.size(), str(out)])
	for fid in out:
		print("EPP PICK fid=%d name='%s' sector=%s lvl=%d" % [fid, fm.name_of(fid), String(DE.SECTORS[fm.kind[fid]].kind), fm.level[fid]])
	return out

static func _wk(fm, fid: int) -> int:
	var w := 0
	for c in DE.WORK_CLS:
		w += fm.workers_c[fid * DE.CLS_COUNT + c]
	return w

func _line(e, pick: Array, d: int) -> void:
	var fm = e.firms
	var day: int = e.h / DE.HOURS_PER_DAY
	var flows := ""
	for tg in ["wage", "wage_public"]:
		var k: int = DE.TAG_IDS.find(tg)
		flows += " %s=%d" % [tg, e.ledger.flow(k, DE.PER_PREV_DAY) / DE.MILLS if k >= 0 else -1]
	print("EPP DAY d=%d econ_day=%d q_closed=%d%s" % [d, day, fm.q_closed, flows])
	for fid in pick:
		var st: int = fm.status[fid]
		print("EPP F d=%d fid=%d st=%s wk=%d want=%d wage_lab=%d pay_d=%d rev_d=%d cost_d=%d prof_qa=%d prof_q0=%d cash=%d debt=%d" % [
			d, fid, DE.FS_IDS[st] if st >= 0 and st < DE.FS_IDS.size() else str(st), _wk(fm, fid),
			fm.want_c[fid * DE.CLS_COUNT] + fm.want_c[fid * DE.CLS_COUNT + 1] + fm.want_c[fid * DE.CLS_COUNT + 2],
			fm.wage_c[fid * DE.CLS_COUNT] / DE.MILLS, fm.pay_d[fid] / DE.MILLS, fm.rev_d[fid] / DE.MILLS,
			fm.cost_d[fid] / DE.MILLS, fm.prof_qa[fid] / DE.MILLS, fm.profit_q(fid, 0) / DE.MILLS,
			e.ledger.bal(DE.ACC_FIRM + fid) / DE.MILLS, e.ledger.loan(DE.ACC_FIRM + fid) / DE.MILLS])

func _pub(e, tag: String) -> void:
	var rows: Array = (e.gov.pub_jobs as Array).duplicate(true)
	var tot := 0
	for r in rows:
		tot += int(r[2]) + int(r[3]) + int(r[4])
	rows.sort_custom(func(a, b) -> bool: return int(a[2]) + int(a[3]) + int(a[4]) > int(b[2]) + int(b[3]) + int(b[4]))
	print("EPP PUB %s rows=%d jobs=%d workers_gov=%d" % [tag, rows.size(), tot,
		e.labor.workers_at(DE.ACC_GOV, 0) + e.labor.workers_at(DE.ACC_GOV, 1) + e.labor.workers_at(DE.ACC_GOV, 2)])
	for i in mini(5, rows.size()):
		var r: Array = rows[i]
		print("EPP PUBROW %s bldg=%d sector=%d jobs=%d (%d/%d/%d)" % [tag, int(r[0]), int(r[1]), int(r[2]) + int(r[3]) + int(r[4]), int(r[2]), int(r[3]), int(r[4])])

## What page_business.gd reads: snap.firms[col][i] for the columns it uses (missing key = 0 on screen).
func _ui(e, tag: String) -> void:
	e._snap_dirty = true
	var f: Dictionary = e.snapshot().get("firms", {})
	var miss: Array = []
	for col in ["fid", "kind", "status", "level", "workers", "wage", "profit_q", "cash", "debt", "state", "gov_bp", "listed", "bldg"]:
		if not f.has(col):
			miss.append(col)
	var nz := {}
	for col in ["wage", "profit_q", "workers", "cash"]:
		var n := 0
		for v in f.get(col, []):
			if int(v) != 0:
				n += 1
		nz[col] = n
	print("EPP UI %s rows=%d missing_cols=%s nonzero=%s" % [tag, f.get("fid", []).size(), str(miss), str(nz)])

func _totals(e) -> void:
	var fm = e.firms
	var by := {}
	var pos := 0
	var neg := 0
	var zero := 0
	for fid in fm.active_ids():
		var st: String = DE.FS_IDS[fm.status[fid]]
		by[st] = int(by.get(st, 0)) + 1
		var p: int = fm.profit_q(fid, 0)
		if p > 0:
			pos += 1
		elif p < 0:
			neg += 1
		else:
			zero += 1
	print("EPP TOTAL status=%s last_q_profit: pos=%d neg=%d zero=%d" % [str(by), pos, neg, zero])
