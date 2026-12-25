extends RefCounted
## Lane bid-order: whose cash is looked at when last hour's goods are taken in follows only from what a save keeps. Every case
## runs twice from the start, once running on and once saved and loaded between the clearing and the work hour.

const Defs = preload("res://sim/defs.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const Con = preload("res://sim/econ/construction.gd")
const L3 = preload("res://tests/test_econ_l3.gd")
const SQ = preload("res://tests/test_site_queue.gd")
const WORK := 4                      # construction.work_hour's slot; the market clears in slot 2

var q = SQ.new()
var l3 = L3.new()

## A new town at the clearing of an hour: `make(e, g)` makes the sites and their bids and returns the firms to watch.
## Then they are overdrawn. Returns [e, host, firms].
func _at_work_hour(make: Callable, then: Callable = Callable()) -> Array:
	var r: Array = l3._new_econ(7, 2000, false)
	var e = r[0]
	for s in 2:
		e.run_next_slot(r[1])
	e.market.bq = PackedInt64Array()
	var fids: Array = make.call(e, DE.good_of_res(Defs.Res.PLANKS))
	for fid in fids:
		e.firms.activate(fid, 1)     # (a firm at work that builds more; one that only builds is never in distress)
	for s in 2:
		e.run_next_slot(r[1])
	if then.is_valid():
		then.call(e)
	for fid in fids:
		_overdraw(e, fid)
	return [e, r[1], fids]

func _overdraw(e, fid: int) -> void:
	var bal: int = e.ledger.bal(DE.ACC_FIRM + fid)
	if bal >= 0:
		e.ledger.transfer(DE.ACC_FIRM + fid, DE.ACC_GOV, bal + 1000, DE.Tag.EQUITY_IN, DE.Cause.POLICY)

## Site pid bids for its goods, as in its own hour.
func _ask(e, pid: int) -> void:
	var c = e.construction
	var p: Dictionary = c._by_pid[pid]
	if c._materials(e, p, c._payer(p), e.h):
		c._bidders.append(pid * Con.PY_SPAN + int(c._payer(p)))

func _fid(e, pid: int) -> int:
	return int(e.construction._by_pid[pid].owner) - DE.ACC_FIRM

func _status(e, fids: Array) -> Array:
	return fids.map(func(f): return int(e.firms.status_of(f)))

## Both ways through 24 hours. `marked`: which of the firms are in distress right after the work hour.
func _both(t, name: String, make: Callable, marked: Array, then: Callable = Callable()) -> void:
	var seen: Array = []
	for cut: bool in [false, true]:
		var r := _at_work_hour(make, then)
		var e = r[0]
		t.check(int(e.phase_next) == WORK, "%s, setup: the work hour is next (%d)" % [name, int(e.phase_next)])
		t.check(_status(e, r[2]).all(func(s): return s == DE.FS_ACTIVE) and r[2].all(func(f): return int(e.ledger.bal(DE.ACC_FIRM + f)) < 0),
			"%s, setup: firms at work and below zero: %s" % [name, str(_status(e, r[2]))])
		if cut:
			e = l3._reload(e)
		e.run_next_slot(r[1])
		var now: Array = _status(e, r[2]).map(func(s): return s == DE.FS_DISTRESS)
		t.check(now == marked, "%s, %s: in distress after the work hour %s, wanted %s" % [name, "loaded" if cut else "ran on", str(now), str(marked)])
		while int(e.phase_next) != 0:
			e.run_next_slot(r[1])
		var out := {}
		var left: Array = r[2].duplicate()   # (not marked yet)
		for i in range(1, 25):
			if i > 1:
				e.hour(r[1])
			left = left.filter(func(f): return int(e.firms.status_of(f)) == DE.FS_ACTIVE)
			if i in [1, 2, 24]:
				out[i] = [e.state_hash(), e.canonical()]
		t.check(left.is_empty(), "%s, %s: a day later nobody below zero was missed: %s" % [name, "loaded" if cut else "ran on", str(left)])
		seen.append(out)
	for i in [1, 2, 24]:
		t.check(seen[0][i] == seen[1][i], "%s: saved and loaded, the same town after %d hours (%s and %s)" % [name, i, str(seen[0][i][0]), str(seen[1][i][0])])

## The shop asked, the sawmill (an older site) did not, and the line gives to both.
func test_bidorder_one_added_by_the_line(t) -> void:
	var make := func(e, g: int) -> Array:
		var mill: int = q._site(e, "sawmill", g, 4)
		var shop: int = q._site(e, "shop", g, 10)
		_ask(e, shop)
		q._offer(e, g, 6)
		return [_fid(e, mill), _fid(e, shop)]
	var then := func(e) -> void:
		var pids: Array = Array(e.construction._bidders).map(func(k): return k / Con.PY_SPAN)
		var up := pids.duplicate()
		up.sort()
		t.check(pids != up, "added, setup: the line put a site behind a younger one: %s" % str(pids))
	_both(t, "added", make, [true, true], then)

## The shop asked and the line gave all to the sawmill: the shop's firm is short for another reason (its daily inputs).
func test_bidorder_one_left_with_nothing(t) -> void:
	var shop := [0]
	var make := func(e, g: int) -> Array:
		q._site(e, "sawmill", g, 100)
		shop[0] = q._site(e, "shop", g, 10)
		_ask(e, shop[0])
		q._offer(e, g, 6)
		return [_fid(e, shop[0])]
	var then := func(e) -> void:
		var asked: bool = Array(e.construction._bidders).any(func(k): return k / Con.PY_SPAN == shop[0])
		t.check(asked and int(q._row(e, shop[0])[3]) == 0, "nothing, setup: it asked and nothing is on the way: %s" % str(q._row(e, shop[0])))
	_both(t, "nothing", make, [false], then)

## The site is given up between the clearing and the work hour; a contractor paid for its goods.
func test_bidorder_a_site_given_up(t) -> void:
	for hours: bool in [false, true]:
		var pid := [0]
		var make := func(e, g: int) -> Array:
			var c = e.construction
			var fid: int = q._firm(e, "shop", g, 1000)
			pid[0] = c.post(DE.ACC_GOV, "shop", -1, 5000, [[g, 10]])
			c.approve(pid[0], true)
			c._by_pid[pid[0]].contractor = fid
			if hours:
				c._by_pid[pid[0]].bid_c = 5
				c._cb_pid.append(pid[0])
				c._cb_py.append(DE.ACC_FIRM + fid)
				c._cb_q.append(5)
			else:
				_ask(e, pid[0])
			q._offer(e, g, 6)
			return [fid]
		var then := func(e) -> void:
			e.construction.cancel(pid[0], DE.Cause.POLICY)
		_both(t, "given up, builder hours" if hours else "given up, goods", make, [false], then)

## A town with ten sites waiting for four planks an hour, some of their firms overdrawn now and then: saved and loaded in every
## slot of the hour, twelve hours long, it stays the town that ran on.
func test_bidorder_every_slot_of_the_hour(t) -> void:
	var plan := {}                   # hour -> firms overdrawn, as the first run chose them
	var want: Array = []
	var odd := [0, 0]                # chosen ones with nothing on the way; hours in which the line was not in order
	for cut in range(-1, DE.SLOTS):
		var r: Array = l3._new_econ(7, 2000, false)
		var e = r[0]
		var g: int = DE.good_of_res(Defs.Res.PLANKS)
		for k in ["shop", "sawmill", "tavern", "shop", "woodcutter", "shop", "tavern", "shop", "tavern", "shop"]:
			e.firms.activate(_fid(e, q._site(e, k, g, 30 + int(e.construction.projects.size()) * 3, 2000)), 1)
		var sel: int = DE.ACC_FIRM + int(e.firms.create("tavern", -1, SQ.OWN))
		var got: Array = []
		for i in 12:
			q._offer(e, g, 4, sel)
			for s in DE.SLOTS:
				if s == WORK:
					if cut < 0:
						plan[i] = _choose(e, odd) if i % 2 == 1 else []
					for fid in plan[i]:
						_overdraw(e, fid)
				if s == cut:
					e = l3._reload(e)
				e.run_next_slot(r[1])
			got.append(e.state_hash())
		if cut < 0:
			want = got
			t.check(int(odd[0]) > 0 and int(odd[1]) > 0, "setup: overdrawn with nothing on the way %d, hours out of order %d" % odd)
			continue
		var at := 0
		while at < 12 and got[at] == want[at]:
			at += 1
		t.check(at == 12, "saved and loaded before slot %d of every hour: %s" % [cut, "the same" if at == 12 else "another town after hour %d" % (at + 1)])

## Up to two firms of last hour's sites, those with nothing on the way first.
func _choose(e, odd: Array) -> Array:
	var c = e.construction
	var out: Array = []
	var pids: Array = []
	for want_out: bool in [false, true]:
		for key in c._bidders:
			var pid: int = key / Con.PY_SPAN
			var fid: int = key % Con.PY_SPAN - DE.ACC_FIRM
			if out.size() < 2 and fid >= 0 and not fid in out and (int(q._row(e, pid)[3]) > 0) == want_out and int(e.firms.status_of(fid)) == DE.FS_ACTIVE:
				out.append(fid)
				odd[0] += 0 if want_out else 1
	for key in c._bidders:
		pids.append(key)
	var up := pids.duplicate()
	up.sort()
	odd[1] += 1 if pids != up else 0
	return out
