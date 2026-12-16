extends RefCounted
## Lane v021-statefirm (Owen 12-11: "yes"): the player sets a fully state-owned company's jobs and pay
## (econ_set_state_firm). Covers the order's effect on posts and wages over a few days, Auto handing back, the refusal
## of a company the state does not fully own (with its reason), determinism (same orders, same state_hash), a JSON save
## round trip, an old save (no "ovr") loading as Auto, and Privatise clearing the orders.

const DE = preload("res://sim/econ/defs_econ.gd")
const F = preload("res://sim/econ/fixed.gd")
const CE = preload("res://sim/econ/commands_econ.gd")
const Econ = preload("res://sim/econ/econ.gd")
const Host = preload("res://sim/econ/host_stub.gd")

func _new(seed: int = 7, pop: int = 2000) -> Array:
	var host = Host.new(seed, pop)
	var e = Econ.new()
	e.debug_checks = true
	e.charter(host.colony.econ_charter_input(), 0)
	# The stub starts with only public jobs. Give the first building a private firm before hiring.
	e.gov.privatize(int(e.gov.pub_jobs[0][0]))
	return [e, host]

func _days(e, host, n: int) -> void:
	for i in n * DE.HOURS_PER_DAY:
		e.hour(host)

## The first running private company with staff (after a few days so the town has hired).
func _pick(e) -> int:
	for fid in e.firms.active_ids():
		if e.firms.status_of(fid) == DE.FS_ACTIVE and int(e.firms.gov_stake(fid)) == 0 and _workers(e, fid) > 0:
			return fid
	return -1

func _workers(e, fid: int) -> int:
	var w := 0
	for c in DE.WORK_CLS:
		w += int(e.firms.workers_c[fid * DE.CLS_COUNT + c])
	return w

func _posts(e, fid: int) -> int:
	var w := 0
	for c in DE.WORK_CLS:
		w += int(e.firms.want_c[fid * DE.CLS_COUNT + c])
	return w

## Set up a town, nationalise a company, return [e, host, fid].
func _state_firm(t, seed: int = 7) -> Array:
	var p := _new(seed)
	var e = p[0]
	_days(e, p[1], 4)
	var fid := _pick(e)
	t.check(fid >= 0, "a running private company with staff")
	if fid >= 0:
		t.check(e.apply_command(CE.nationalize(int(e.h), fid), null) == "", "nationalise %d" % fid)
	return [e, p[1], fid]

func test_statefirm_orders_set_posts_and_wages(t) -> void:
	var p := _state_firm(t)
	var e = p[0]
	var host = p[1]
	var fid: int = p[2]
	if fid < 0:
		return
	var fi = e.firms
	var si: int = fi.kind[fid]
	var jmax: int = fi.jobs_at(si, fi.level[fid])
	var order := mini(jmax, _workers(e, fid) + 6)
	var wm0: int = fi.wage_mult[fid]
	t.check(e.apply_command(CE.set_state_firm(int(e.h), fid, "jobs", order), null) == "", "jobs order accepted")
	t.check(e.apply_command(CE.set_state_firm(int(e.h), fid, "pay", 15000), null) == "", "pay order accepted")
	t.check(fi.state_jobs(fid) == order and fi.state_pay(fid) == 15000, "orders kept: %d / %d" % [fi.state_jobs(fid), fi.state_pay(fid)])
	t.check(_posts(e, fid) == order, "posts open at once: %d (want %d)" % [_posts(e, fid), order])
	for d in 3:
		_days(e, host, 1)
		if fi.status_of(fid) != DE.FS_ACTIVE and fi.status_of(fid) != DE.FS_DISTRESS:
			t.check(false, "the company kept running (status %d)" % fi.status_of(fid))
			return
		t.check(_posts(e, fid) == order, "day %d: posts still %d (have %d)" % [d + 1, order, _posts(e, fid)])
		var mn: int = e.gov.min_wage_now()
		for c in DE.WORK_CLS:
			var want: int = maxi(int(e.labor.wage(c)) * 15000 / DE.BP, mn)
			var got: int = fi.wage_c[fid * DE.CLS_COUNT + c]
			t.check(got * 100 >= want * 97 and got * 100 <= want * 103,
				"day %d class %d: offers %d, 150%% of market is %d" % [d + 1, c, got, want])
	t.check(fi.wage_mult[fid] == wm0, "the board's own wage level is left for Auto (%d -> %d)" % [wm0, fi.wage_mult[fid]])
	var snap: Dictionary = e.snapshot().get("firms", {})
	var i: int = Array(snap.fid).find(fid)
	t.check(i >= 0 and int(snap.ov_jobs[i]) == order and int(snap.ov_pay[i]) == 15000 and int(snap.jmax[i]) == jmax
		and int(snap.want[i]) == order, "snapshot shows the orders and the posts")
	t.check(i >= 0 and int(snap.wage_mkt[i]) > 0 and int(snap.wage[i]) * 100 >= int(snap.wage_mkt[i]) * 145,
		"card pay vs market reads about 150%%: %s / %s" % [snap.wage[i] if i >= 0 else -1, snap.wage_mkt[i] if i >= 0 else -1])
	# Back to Auto: the orders go, the company plans for itself again.
	t.check(e.apply_command(CE.set_state_firm(int(e.h), fid, "jobs", -1), null) == "", "jobs back to Auto")
	t.check(fi.state_jobs(fid) == -1 and fi.state_pay(fid) == 15000, "only jobs went back")
	t.check(e.apply_command(CE.set_state_firm(int(e.h), fid, "pay", 0), null) == "", "pay back to Auto")
	t.check(fi.ovr.is_empty() and not fi.to_dict().has("ovr"), "no orders left, nothing extra saved")
	t.check(e.check_invariants().is_empty(), "invariants hold: %s" % [e.check_invariants()])

func test_statefirm_refuses_partial_and_private(t) -> void:
	var p := _new()
	var e = p[0]
	_days(e, p[1], 4)
	var fid := _pick(e)
	t.check(fid >= 0, "a private company")
	if fid < 0:
		return
	var why: String = e.apply_command(CE.set_state_firm(int(e.h), fid, "jobs", 3), null)
	t.check(why.contains("Nationalise it first") and why.contains("0 %"), "private refused with a reason: %s" % why)
	e.firms.set_gov_stake(fid, 5000, DE.Cause.CONTROL)
	why = e.apply_command(CE.set_state_firm(int(e.h), fid, "pay", 12000), null)
	t.check(why.contains("50 %") and why.contains("only a fully state-owned company"), "half-owned refused: %s" % why)
	t.check(e.firms.ovr.is_empty(), "nothing stored")
	t.check(e.apply_command(CE.set_state_firm(int(e.h), 99999, "jobs", 3), null) != "", "no such company refused")
	# Shape checks
	t.check(CE.validate(CE.set_state_firm(1, fid, "jobs", -1)) == "" and CE.validate(CE.set_state_firm(1, fid, "jobs", 0)) == "", "jobs Auto / 0 valid")
	t.check(CE.validate(CE.set_state_firm(1, fid, "jobs", -2)) != "", "jobs -2 refused")
	t.check(CE.validate(CE.set_state_firm(1, fid, "pay", 0)) == "" and CE.validate(CE.set_state_firm(1, fid, "pay", 9000)) == ""
		and CE.validate(CE.set_state_firm(1, fid, "pay", 20000)) == "", "pay Auto / 90% / 200% valid")
	t.check(CE.validate(CE.set_state_firm(1, fid, "pay", 9100)) != "" and CE.validate(CE.set_state_firm(1, fid, "pay", 8500)) != ""
		and CE.validate(CE.set_state_firm(1, fid, "pay", 20500)) != "", "pay off the 5% steps or range refused")
	t.check(CE.validate(CE.set_state_firm(1, fid, "wages", 1)) != "", "unknown order refused")
	t.check(CE.TYPES.find("econ_set_state_firm") == 28, "the type keeps its appended index 28 (older indices kept)")

func test_statefirm_privatise_clears_orders(t) -> void:
	var p := _state_firm(t)
	var e = p[0]
	var fid: int = p[2]
	if fid < 0:
		return
	t.check(e.apply_command(CE.set_state_firm(int(e.h), fid, "jobs", 2), null) == "", "jobs order")
	t.check(e.apply_command(CE.set_state_firm(int(e.h), fid, "pay", 11000), null) == "", "pay order")
	var why: String = e.apply_command(CE.privatize_firm(int(e.h), fid), null)
	t.check(why == "", "privatise: %s" % why)
	t.check(e.firms.state_jobs(fid) == -1 and e.firms.state_pay(fid) == 0 and e.firms.ovr.is_empty(), "both orders back to Auto")
	t.check(e.apply_command(CE.set_state_firm(int(e.h), fid, "jobs", 2), null) != "", "a private company again: refused")
	t.check(e.apply_command(CE.nationalize(int(e.h), fid), null) == "", "nationalise again")
	t.check(e.firms.state_jobs(fid) == -1 and e.firms.state_pay(fid) == 0, "still Auto after buying it back")

## Same orders at the same hours -> same state_hash; a different pay order -> a different hash.
func test_statefirm_deterministic(t) -> void:
	var hs: Array = []
	for run in 3:
		var p := _state_firm(t, 11)
		var e = p[0]
		var fid: int = p[2]
		if fid < 0:
			return
		var pay := 13000 if run < 2 else 13500
		e.apply_command(CE.set_state_firm(int(e.h), fid, "pay", pay), null)
		_days(e, p[1], 1)
		e.apply_command(CE.set_state_firm(int(e.h), fid, "jobs", _workers(e, fid) + 3), null)
		_days(e, p[1], 2)
		hs.append(e.state_hash())
	t.check(hs.size() == 3 and hs[0] == hs[1], "same orders, same hash: %s" % [hs])
	t.check(hs.size() == 3 and hs[0] != hs[2], "a different pay order changes the hash")

func test_statefirm_save_round_trip(t) -> void:
	var p := _state_firm(t)
	var e = p[0]
	var host = p[1]
	var fid: int = p[2]
	if fid < 0:
		return
	# v0.2.4 LV-C: level-table multipliers leave less headroom, so the order stays within the firm's posts (jmax).
	var jmax: int = e.firms.jobs_at(int(e.firms.kind[fid]), int(e.firms.level[fid]))
	e.apply_command(CE.set_state_firm(int(e.h), fid, "jobs", mini(_workers(e, fid) + 2, jmax)), null)
	e.apply_command(CE.set_state_firm(int(e.h), fid, "pay", 12500), null)
	_days(e, host, 1)
	var e2 = Econ.new()
	e2.from_dict(JSON.parse_string(JSON.stringify(e.to_dict())))
	t.check(e2.state_hash() == e.state_hash(), "a JSON round trip keeps the hash")
	t.check(e2.firms.state_jobs(fid) == e.firms.state_jobs(fid) and e2.firms.state_pay(fid) == 12500, "orders kept")
	var host2 = Host.new(7, 2000)
	# Both run on from the same state: still in step (the host stub is rebuilt the same way for both).
	var e3 = Econ.new()
	e3.from_dict(JSON.parse_string(JSON.stringify(e.to_dict())))
	var host3 = Host.new(7, 2000)
	_days(e2, host2, 2)
	_days(e3, host3, 2)
	t.check(e2.state_hash() == e3.state_hash(), "two loads of the save stay in step")
	t.check(e2.firms.state_pay(fid) == 12500 and _posts(e2, fid) == e2.firms.state_jobs(fid) or e2.firms.status_of(fid) == DE.FS_LIQUIDATING,
		"the loaded company still follows the orders")

## A save written before this lane has no "ovr": every company loads as Auto, and a game that never sets an order
## saves without the key (its hash is what it was before the lane).
func test_statefirm_old_save_loads_as_auto(t) -> void:
	var p := _state_firm(t)
	var e = p[0]
	var fid: int = p[2]
	if fid < 0:
		return
	t.check(not (e.to_dict().get("firms", {}) as Dictionary).has("ovr"), "no orders: no ovr key in the save")
	e.apply_command(CE.set_state_firm(int(e.h), fid, "jobs", 4), null)
	var d: Dictionary = JSON.parse_string(JSON.stringify(e.to_dict()))
	t.check((d.get("firms", {}) as Dictionary).has("ovr"), "an order is saved")
	(d.firms as Dictionary).erase("ovr")
	var e2 = Econ.new()
	e2.from_dict(d)
	t.check(e2.firms.state_jobs(fid) == -1 and e2.firms.state_pay(fid) == 0 and e2.firms.ovr.is_empty(), "old save: Auto")
	var s: Dictionary = e2.snapshot().get("firms", {})
	var i: int = Array(s.fid).find(fid)
	t.check(i >= 0 and int(s.ov_jobs[i]) == -1 and int(s.ov_pay[i]) == 0, "the card reads Auto")
