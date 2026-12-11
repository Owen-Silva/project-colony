extends RefCounted
## Lane econ-balance (Owen, 0.2.0: "none of the businesses make or pay any money"). In a citizens town after the
## charter: (1) the state keeps only the camp-crew posts its people fill, so its open posts no longer pull the family
## firms' staff away (ECON_CONTRACT 3.1a step 4); (2) the state trading office does not dump the public stockpile into
## markets the families' firms sell in, so farms, the mill and the other raw / intermediate firms sell (ECON_CONTRACT
## 3.5a). Checked on the 20-family town of tests/test_econ_pay.gd over RUN_DAYS econ days.

const DE = preload("res://sim/econ/defs_econ.gd")
const F = preload("res://sim/econ/fixed.gd")
const Sim = preload("res://sim/sim.gd")
const PayT = preload("res://tests/test_econ_pay.gd")
const Gov = preload("res://sim/econ/government.gd")
const UNDERCUT_SLACK := 10

const RUN_DAYS := 15               # five closed quarters (DE.QUARTER_DAYS = 3)
const STAFF_DAY := 3               # staff counted from the end of the new-firm period (firms.NEW_FIRM_DAYS)

static func _firm_staff(fm) -> int:
	var w := 0
	for fid in fm.active_ids():
		w += PayT._workers(fm, fid)
	return w

static func _gov(e, c: int) -> Array:
	var gi: int = DE.ACC_GOV * DE.WORK_CLS + c
	return [int(e.labor.em_want[gi]), int(e.labor.em_work[gi]), int(e.gov._pub_auth(c))]

static func _sector(fm, fid: int) -> String:
	return String(DE.SECTORS[int(fm.kind[fid])].kind)

## Called after each econ hour k: the office ran slice k (resource k) in the hour's last slot, so a good a family firm
## makes must not be on sale from the office beyond the demand the firms leave unmet (gov.cit_unmet), read at the moment
## the office decided. Units the colony store has no room for go back on sale (`gov._store`: physical spill, not a
## choice), so the check skips a slice taken with the store full (`colony.storage_free()` <= UNDERCUT_SLACK) and
## counts it in spill[0]; a small slack (UNDERCUT_SLACK units) is allowed otherwise. The pre-fix office put thousands
## of units on sale with room to spare.
static func _undercut(e, k: int, bad: Array, spill: Array) -> void:
	var m = e.market
	if k >= DE.Defs.RES_COUNT:
		return
	var g: int = DE.good_of_res(k)
	if g >= 0 and e.gov._cit_private(e, g):
		var cap: int = int(e.gov.cit_unmet(e, g))
		var off: int = int(m.offered(DE.ACC_GOV, g))
		if off > cap + UNDERCUT_SLACK:
			var hst = e.host()
			var free: int = int(hst.storage_free()) if hst != null and hst.has_method("storage_free") else 1 << 30
			if free <= UNDERCUT_SLACK:
				spill[0] += 1
				return
			bad.append("d%d %s %d>%d free %d" % [int(e.h) / DE.HOURS_PER_DAY, DE.GOOD_IDS[g], off, cap, free])

func test_econ_balance_charter_town(t) -> void:
	var s = PayT._town_signed()
	var e = s.colony.econ
	t.check(e != null and e.chartered() and not e.cit_hand.is_empty(), "the citizens town signs its charter")
	if e == null or not e.chartered():
		return
	var fm = e.firms
	# 1. The handover leaves no open camp-crew post: wanted = employed = authorised, class by class.
	for c in DE.WORK_CLS:
		var g: Array = _gov(e, c)
		t.check(g[0] == g[1] and g[2] == g[0], "class %d: state posts after the handover = its workers (want %d, work %d, auth %d)" % [c, g[0], g[1], g[2]])
	var staff0 := -1
	var bad: Array = []
	var spill: Array = [0]
	var rev := {}
	var gov_paid := 0
	var gov_days := 0
	for d in RUN_DAYS:
		for _h in DE.HOURS_PER_DAY:
			var k: int = int(e.h) % DE.HOURS_PER_DAY
			e.hour(s)
			_undercut(e, k, bad, spill)
		if d + 1 == STAFF_DAY:
			staff0 = _firm_staff(fm)
		for fid in fm.active_ids():
			var k := _sector(fm, fid)
			rev[k] = int(rev.get(k, 0)) + int(fm.rev_d[fid])
		var gp: int = int(e.ledger.flow(DE.Tag.WAGE_PUBLIC, DE.PER_PREV_DAY))
		gov_paid += gp
		if gp > 0:
			gov_days += 1
	var staff1 := _firm_staff(fm)
	var wages := 0
	for c in DE.WORK_CLS:
		wages += int(fm.wages_paid_day(c))
	# Closed-quarter result of the producing firms: at or near break-even = a loss of at most a tenth of the quarter's
	# payroll.
	var live := 0
	var even := 0
	for fid in fm.active_ids():
		if PayT._workers(fm, fid) <= 0:
			continue
		live += 1
		var pay_q: int = int(fm.pay_d[fid]) * DE.QUARTER_DAYS
		if fm.profit_q(fid, 0) * 10 >= -pay_q:
			even += 1
		else:
			print("econ_balance loss: fid %d %s wk %d profit_q %d pay_q %d rev_d %d" % [fid, _sector(fm, fid),
				PayT._workers(fm, fid), int(fm.profit_q(fid, 0)), pay_q, int(fm.rev_d[fid])])
	var gw := 0
	for c in DE.WORK_CLS:
		gw += int(e.labor.workers_at(DE.ACC_GOV, c))
	print("econ_balance town: staff d%d %d -> d%d %d, firms at/near break-even %d of %d, wages %d, gov workers %d, gov paid %d mills on %d of %d days, revenue by sector %s"
		% [STAFF_DAY, staff0, RUN_DAYS, staff1, even, live, wages, gw, gov_paid, gov_days, RUN_DAYS, str(rev)])
	t.check(staff0 > 0 and staff1 * 10 >= staff0 * 7, "family firms keep their staff (%d on day %d, %d on day %d)" % [staff0, STAFF_DAY, staff1, RUN_DAYS])
	t.check(int(rev.get("farm", 0)) > 0, "farms sell their grain (%d mills over %d days)" % [int(rev.get("farm", 0)), RUN_DAYS])
	t.check(int(rev.get("mill", 0)) > 0, "the mill sells flour (%d mills)" % int(rev.get("mill", 0)))
	t.check(live > 0 and even * 2 >= live, "most staffed firms at or near break-even over the last quarter (%d of %d)" % [even, live])
	t.check(wages > 0, "household wages flow (%d mills on the last day)" % wages)
	t.check(gw > 0 and gov_days * 10 >= RUN_DAYS * 9, "the state pays its workers (%d workers, paid on %d of %d days)" % [gw, gov_days, RUN_DAYS])
	# 3.1a step 5: the state gave way to the firms' open posts, never below half its posts, and the skilled class reaches
	# the half-skilled mill and bakery.
	for c in DE.WORK_CLS:
		var g2: Array = _gov(e, c)
		t.check(g2[1] >= g2[2] * Gov.PUB_KEEP_BP / DE.BP, "class %d: the state keeps at least half its posts (%d of %d)" % [c, g2[1], g2[2]])
	var skl := 0
	for fid in fm.active_ids():
		skl += int(fm.workers_c[fid * DE.CLS_COUNT + 1])
	print("econ_balance town: skilled workers at family firms %d, state %s" % [skl, str(_gov(e, 1))])
	t.check(skl > 0, "family firms employ skilled workers (%d)" % skl)
	print("econ_balance town: office slices over the cap with the store full (spill) %d" % int(spill[0]))
	t.check(bad.is_empty(), "the office offers no more than the unmet demand in goods families make (%s)" % str(bad.slice(0, 8)))
	# 3. No new state: a save mid-run reloads to the same hash and runs on in step.
	var d: Dictionary = JSON.parse_string(JSON.stringify(s.to_dict()))
	var s2 = Sim.new()
	s2.from_dict(d)
	t.check(s2.state_hash() == s.state_hash(), "hash after load (%d vs %d)" % [s2.state_hash(), s.state_hash()])
	var e2 = s2.colony.econ
	t.check(e2 != null and not e2.cit_hand.is_empty() and _gov(e2, 0) == _gov(e, 0), "the trimmed public posts load back")
	for _i in 1500:
		s.step()
		s2.step()
	t.check(s2.state_hash() == s.state_hash(), "hash 1500 ticks on (%d vs %d)" % [s2.state_hash(), s.state_hash()])
	# 4. The office rule is gated on the citizens handover: with no cit_hand (camp towns, PvP / skirmish worlds, old
	# saves from before a charter) no good takes it, so those towns keep the model 3.5 office.
	var e3 = s2.colony.econ
	e3.cit_hand = {}
	var n := 0
	for g in DE.G:
		if e3.gov._cit_private(e3, g):
			n += 1
	t.check(n == 0, "no good takes the citizens office rule without a citizens handover (%d)" % n)
