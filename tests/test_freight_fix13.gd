extends RefCounted
## Lane fix13-freight: the pre-release review findings on freight (rc-review-freight #3-#8, rc-review-sail #5-#6).
## Each test names its finding. All but the _bk_find one fail on the base (486b0add); that one checks the indexed
## lookup finds exactly what the old scan found (a pure speed change cannot fail on the base). Auto-discovered by
## run_tests.gd. The tests only call functions the base also has, so the base proof runs this same file.

const Defs = preload("res://sim/defs.gd")
const DT = preload("res://sim/transport/defs_transport.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const CE = preload("res://sim/econ/commands_econ.gd")
const FR = preload("res://sim/econ/freight.gd")
const Vessel = preload("res://sim/transport/vessel.gd")
const TT = preload("res://tests/test_transport.gd")
const FM = preload("res://tests/test_freight_money.gd")
const FC = preload("res://tests/test_freight_crew.gd")
const FF = preload("res://tests/test_freight_founding.gd")

const TOP := DE.ACC_HH + DE.CLS_COUNT - 1
const BARGE := 0

func _ok(t, e, what: String) -> void:
	var bad: Array = e.check_invariants()
	t.check(bad.is_empty(), "%s: econ invariants hold: %s" % [what, bad])
	var fb: Array = e.freight.check()
	t.check(fb.is_empty(), "%s: freight checks hold: %s" % [what, fb])

## [e, host, fleet]: test_freight_money's company barge line + town plane line, today's slots on offer.
func _fleet_world() -> Array:
	var fm = FM.new()
	var r: Array = fm._new_econ()
	var e = r[0]
	var host = r[1]
	var x: Dictionary = fm._fleet(e, host)
	return [e, host, x]

func _fund(e, acct: int, amt: int) -> void:
	e.ledger.transfer(DE.ACC_FOREIGN, acct, amt, DE.Tag.MISC, DE.Cause.NONE)

# ------------------------------------------------------------------------------------- freight #3: dissolve mid-day

## A company dissolved mid-day (here: nationalised): its lines become town lines and today's unsold slots move to the
## town's offer, so they can still be booked today. Base: the offer stayed under the gone company's account, which
## nobody books from, and the ex-company line sold nothing more that day.
func test_fix13_dissolve_rehomes_todays_offer(t) -> void:
	var r := _fleet_world()
	var e = r[0]
	var host = r[1]
	var x: Dictionary = r[2]
	var fr = e.freight
	var c: int = x.co
	var lc: int = x.l_co
	var lt: int = x.l_town
	if c < 0 or lc < 0 or lt < 0:
		t.check(false, "fleet founded (%d %d %d)" % [c, lc, lt])
		return
	var ca: int = fr.co_acct[c]
	var co0: int = e.market.offered(ca, DE.FREIGHT)
	var gov0: int = e.market.offered(DE.ACC_GOV, DE.FREIGHT)
	var sup0: int = e.market.supply(DE.FREIGHT)
	var add0: int = e.market.added_d[DE.FREIGHT]
	t.check(co0 == fr._slots_day(lc) and co0 > 0, "the company offered its day of slots (%d)" % co0)
	t.check(e.apply_command(CE.freight_nationalize(0, c), host) == "", "the town nationalises the company mid-day")
	t.check(e.market.offered(ca, DE.FREIGHT) == 0, "nothing left on offer under the gone company")
	t.check(e.market.offered(DE.ACC_GOV, DE.FREIGHT) == gov0 + co0, "the town offers those slots now")
	t.check(e.market.supply(DE.FREIGHT) == sup0 and e.market.added_d[DE.FREIGHT] == add0,
		"same supply, no new supply counted (%d %d)" % [e.market.supply(DE.FREIGHT), e.market.added_d[DE.FREIGHT]])
	var all: int = fr._slots_day(lc) + fr._slots_day(lt)
	_fund(e, TOP, all * fr.ceiling() + 1)
	var got: int = fr.book(TOP, all, DE.CAT_INPUT)
	t.check(got == all, "both lines sell their whole day after the dissolve: %d of %d" % [got, all])
	t.check(fr.ln_sold[lc] == fr._slots_day(lc), "the ex-company line sold its slots (%d)" % fr.ln_sold[lc])
	_ok(t, e, "dissolved mid-day")

# ------------------------------------------------------------------------------- freight #4: refunds free capacity

func _last_bk(fr) -> int:
	return int(fr.bk[fr.bk.size() - FR.BK]) if fr.bk.size() > 0 else -1

## cancel() and refund() of a booking made today give its slots back to the line: ln_sold drops, the slots are on
## offer again, today's sold count (and households' share) is reversed, and they can be booked again. Base: the
## line stayed sold out for the rest of the day.
func test_fix13_cancel_and_refund_give_slots_back(t) -> void:
	var r := _fleet_world()
	var e = r[0]
	var fr = e.freight
	var x: Dictionary = r[2]
	var lc: int = x.l_co
	var lt: int = x.l_town
	if lc < 0 or lt < 0:
		t.check(false, "fleet founded")
		return
	var all: int = fr._slots_day(lc) + fr._slots_day(lt)
	_fund(e, TOP, 3 * all * fr.ceiling() + 1)
	var sup0: int = e.market.supply(DE.FREIGHT)
	var sold0: int = e.market.sold_d[DE.FREIGHT]
	var hh0: int = e.market.hh_d[DE.FREIGHT]
	var ids: Array = []
	var left := all
	while left > 0:
		var nb0: int = fr.next_bk
		var n: int = fr.book(TOP, mini(3, left), DE.CAT_HOUSEHOLD)
		if n <= 0:
			break
		for id in range(nb0, fr.next_bk):
			ids.append(id)             # one call can book on both lines (two bookings)
		left -= n
	t.check(left == 0 and fr.ln_sold[lc] + fr.ln_sold[lt] == all, "booked out: %d left" % left)
	t.check(e.market.supply(DE.FREIGHT) == sup0 - all and e.market.sold_d[DE.FREIGHT] == sold0 + all, "the market sold them")
	var b0: int = e.ledger.bal(TOP)
	var half: int = ids.size() / 2
	for k in ids.size():
		var ok: bool = fr.cancel(int(ids[k])) if k < half else fr.refund(int(ids[k]))
		t.check(ok, "booking %d undone" % int(ids[k]))
	t.check(e.ledger.bal(TOP) > b0, "the buyer got its money back")
	t.check(fr.ln_sold[lc] == 0 and fr.ln_sold[lt] == 0, "both lines have their slots again (%d %d)"
		% [fr.ln_sold[lc], fr.ln_sold[lt]])
	t.check(e.market.supply(DE.FREIGHT) == sup0, "back on offer: %d vs %d" % [e.market.supply(DE.FREIGHT), sup0])
	t.check(e.market.sold_d[DE.FREIGHT] == sold0 and e.market.hh_d[DE.FREIGHT] == hh0, "today's sales reversed")
	t.check(not fr.cancel(int(ids[0])) and fr.ln_sold[lc] + fr.ln_sold[lt] == 0, "a second cancel frees nothing")
	var again: int = fr.book(TOP, all, DE.CAT_INPUT)
	t.check(again == all, "and they sell again today: %d of %d" % [again, all])
	_ok(t, e, "refunded and rebooked")

## A retired line's refunds do not put its slots back on offer (the line is gone).
func test_fix13_retire_does_not_reoffer(t) -> void:
	var r := _fleet_world()
	var e = r[0]
	var fr = e.freight
	var lt: int = r[2].l_town
	_fund(e, TOP, fr._slots_day(lt) * fr.ceiling() * 4 + 1)
	var sup0: int = e.market.supply(DE.FREIGHT)
	var got: int = fr.book(TOP, fr._slots_day(lt) + fr._slots_day(int(r[2].l_co)), DE.CAT_INPUT)
	t.check(got > 0, "booked %d" % got)
	var sup1: int = e.market.supply(DE.FREIGHT)
	fr.retire_line(lt)
	t.check(e.market.supply(DE.FREIGHT) == sup1 and sup1 < sup0, "nothing re-offered for a retired line")
	_ok(t, e, "retired")

# ------------------------------------------------------------------------- freight #5: wages first, company-wide

## A company with two lines and cash for its crews only: day close pays both crews in full and owes the town the
## fuel and port dues. Base: line 0's fuel was paid before line 1's crew, so wages went unpaid.
func test_fix13_day_close_pays_all_wages_before_the_town(t) -> void:
	var fm = FM.new()
	var r: Array = fm._new_econ()
	var e = r[0]
	var fr = e.freight
	var c: int = fr.found(BARGE)
	t.check(c >= 0, "company founded")
	if c < 0:
		return
	_fund(e, fr.co_acct[c], 2 * int(DE.FV_VALUE[BARGE]))
	var l0: int = fr.add_line(c, BARGE, 4, 60, true)
	var l1: int = fr.add_line(c, BARGE, 4, 60, true)
	t.check(l0 >= 0 and l1 >= 0, "two lines")
	if l0 < 0 or l1 < 0:
		return
	var ls: PackedInt64Array = fr.ln_sold
	ls[l0] = 1                     # both sailed today: fuel and port dues are due
	ls[l1] = 1
	fr.ln_sold = ls
	var w0: int = e.labor.wage(0)
	var crew: int = (int(DE.FV_CREW[BARGE]) + int(DE.FV_CREW[BARGE])) * w0
	var gov: int = 2 * (4 * fr._leg_fuel(l0) * fr.fuel_price() + 4 * DE.FREIGHT_PORT_DUE)
	t.check(crew > 0 and gov > 0, "wages %d and the town's bill %d" % [crew, gov])
	fm._set_bal(e, fr.co_acct[c], crew, DE.ACC_FOREIGN)
	var hh0: int = e.ledger.bal(DE.ACC_HH)
	fr.day_close(0)
	t.check(fr.co_owe_w[c] == 0, "every crew paid in full (owed %d)" % fr.co_owe_w[c])
	t.check(fr.co_owe_g[c] == gov, "the town's bill waits (owed %d of %d)" % [fr.co_owe_g[c], gov])
	t.check(e.ledger.bal(DE.ACC_HH) - hh0 == crew, "households got both crews' wages")
	t.check(e.ledger.bal(fr.co_acct[c]) == 0, "the company spent exactly its cash")

# ------------------------------------------------------------------------------------ freight #6: indexed _bk_find

## The binary search finds every booking the old scan found, after refunds and a compaction (ids still ascend), and
## misses what the scan missed. Cannot fail on the base: this is the same answer, faster.
func test_fix13_bk_find_matches_scan(t) -> void:
	var r := _fleet_world()
	var e = r[0]
	var fr = e.freight
	var all: int = fr._slots_day(int(r[2].l_co)) + fr._slots_day(int(r[2].l_town))
	_fund(e, TOP, all * fr.ceiling() + 1)
	var ids: Array = []
	for _i in all:
		if fr.book(TOP, 1, DE.CAT_INPUT) == 1:
			ids.append(_last_bk(fr))
	t.check(ids.size() >= 8, "%d bookings" % ids.size())
	for k in range(0, ids.size(), 3):
		fr.refund(int(ids[k]))
	fr._compact()
	var bad := 0
	for id in range(int(ids[0]) - 2, int(ids[ids.size() - 1]) + 3):
		var want := -1
		for i in range(0, fr.bk.size(), FR.BK):
			if fr.bk[i] == id:
				want = i
				break
		if fr._bk_find(id) != want:
			bad += 1
	t.check(bad == 0, "every id found where the scan finds it (%d wrong)" % bad)
	_ok(t, e, "after compaction")

# ------------------------------------------------------------------------------ freight #7: found() all-or-nothing

## The contrived blocker makes Ledger.open_firm push_error once per refused founding (the real signal the path gives).
## Take exactly those back out of the runner's error count, after checking there are `k` and each says `needle`, so
## any other error in the window still fails the test.
func _expect_errors(t, from: int, k: int, needle: String) -> void:
	var msgs: Array[String] = t._errs.messages
	var got: int = t._errs.count - from
	var bad := 0
	for i in range(maxi(msgs.size() - got, 0), msgs.size()):
		if msgs[i].find(needle) < 0:
			bad += 1
	t.check(got == k and bad == 0, "exactly %d expected '%s' error(s) (got %d, %d other)" % [k, needle, got, bad])
	if got == k and bad == 0:
		t._errs.count -= k
		msgs.resize(msgs.size() - k)

## The company's account cannot open (here: something already holds it): found() and found_at() leave no family
## behind (no records, its account closed, the firm id handed back). Base: an orphan family stayed.
func test_fix13_found_leaves_no_orphan_family(t) -> void:
	var fm = FM.new()
	var r: Array = fm._new_econ()
	var e = r[0]
	var fr = e.freight
	_fund(e, TOP, 1000000000)
	var n0: int = e.firms.n
	var fams0: int = fr.fam_acct.size()
	var cos0: int = fr.co_acct.size()
	t.check(e.ledger.open_firm(n0 + 1) >= 0, "the company's account is taken")
	var top0: int = e.ledger.bal(TOP)
	var er0: int = t._errs.count
	t.check(fr.found(BARGE) == -1, "found() fails")
	t.check(fr.fam_acct.size() == fams0 and fr.fam_ser.size() == fams0 and fr.fam_div.size() == fams0,
		"no family left behind (%d -> %d)" % [fams0, fr.fam_acct.size()])
	t.check(e.firms.n == n0 and not e.ledger.is_open(e.ledger.firm_acct(n0)), "its account closed, firm id back")
	t.check(fr.co_acct.size() == cos0 and e.ledger.bal(TOP) == top0, "no company, no money moved")
	t.check(fr.found_at(7, 0, BARGE, 1000) == -1, "found_at() fails too")
	t.check(fr.fam_acct.size() == fams0 and e.firms.n == n0, "and leaves no family either")
	_expect_errors(t, er0, 2, "already open")
	t.check(e.ledger.close_firm(n0 + 1), "free the account again")
	_ok(t, e, "refused founding")
	var c: int = fr.found(BARGE)
	t.check(c >= 0 and fr.fam_acct.size() == fams0 + 1 and int(fr.co_fam[c]) == fams0, "then it founds normally")
	t.check(int(fr.fam_acct[fams0]) == e.ledger.firm_acct(n0), "reusing the handed-back firm id")
	_ok(t, e, "founded after")

# ------------------------------------------------------------------- freight #8: _fr_found opens the line first

## A route the freight economy cannot take a line for (here: a bad length): transport founds nothing, pays nothing
## and spawns nothing. Base: the company was founded, paid for a vessel, and the vessel sailed with no line.
func test_fix13_fr_found_checks_the_line_first(t) -> void:
	var ff = FF.new()
	var r: Array = ff._setup(true, 2)
	var tr = r[1]
	var e = r[3]
	var v: Dictionary = r[4]
	for d in 3:
		ff._close(r, d, 2)
	t.check(e.freight.unmet_run(r[2]) == 3, "the port would found today")
	var l: Dictionary = tr.lines[int(v.line)]
	l["len"] = -1
	var top0: int = e.ledger.bal(TOP)
	ff._into(r, 3)
	t.check(e.freight.co_acct.size() == 0 and e.freight.fam_acct.size() == 0, "no company or family founded")
	t.check(tr.vessels_of(0).size() == 1, "no vessel spawned (%d)" % tr.vessels_of(0).size())
	t.check(e.ledger.bal(TOP) == top0, "nobody paid")
	for w in tr.vessels_of(0):
		t.check(w.has("fl"), "every vessel has its freight line")

# ------------------------------------------------------------------------- sail #5: 3-wide manifests on load

## A saved 3-wide manifest ([payer, res, crates], before the booking id) loads as 4-wide with booking -1 instead of
## being dropped; a 4-wide one loads unchanged. Base: the 3-wide one was dropped (its goods' record lost).
func test_fix13_three_wide_manifest_upgrades(t) -> void:
	var fc = FC.new()
	var w: Array = fc._world(false, false)
	var tr = w[1]
	var v: Dictionary = fc._line(w)
	var vid := int(v.id)
	var d: Dictionary = JSON.parse_string(TT._js(tr))
	for k in [[3, [5, Defs.Res.LOGS, 10]], [9, [5, Defs.Res.LOGS, 10, 6, Defs.Res.LOGS, 20, 7, Defs.Res.LOGS, 30]],
			[4, [5, Defs.Res.LOGS, 10, 3]]]:
		for vd in d.vessels:
			if int(vd.id) == vid:
				vd["mf"] = k[1]
		var t2 = TT._tr()
		t2.from_dict(null, JSON.parse_string(JSON.stringify(d)))
		var mf: Array = t2.vessels[vid].get("mf", [])
		var src: Array = k[1]
		if int(k[0]) == 4:
			t.check(mf == src, "a 4-wide manifest loads as is: %s" % [mf])
			continue
		var ok := mf.size() == src.size() / 3 * 4
		for i in src.size() / 3:
			ok = ok and int(mf[i * 4]) == int(src[i * 3]) and int(mf[i * 4 + 1]) == int(src[i * 3 + 1]) \
				and int(mf[i * 4 + 2]) == int(src[i * 3 + 2]) and int(mf[i * 4 + 3]) == -1
		t.check(ok, "a 3-wide manifest of %d values loads 4-wide with booking -1: %s" % [src.size(), mf])
		t.check(Vessel.manifest_bookings(t2.vessels[vid]).is_empty(), "no booking ids made up")
	var bad: Dictionary = JSON.parse_string(TT._js(tr))
	for vd in bad.vessels:
		if int(vd.id) == vid:
			vd["mf"] = [1, 2, 3, 4, 5]
	var t3 = TT._tr()
	t3.from_dict(null, bad)
	t.check(not t3.vessels[vid].has("mf"), "a manifest of neither width still loads empty")

# ---------------------------------------------------------------------------- sail #6: crew released by vessel id

## Every removal path lets the vessel's hired crew go (here: lost at sea). Passes on the base too: in normal play the
## vessel always still has its line when it goes.
func test_fix13_lost_vessel_releases_crew(t) -> void:
	var fc = FC.new()
	var w: Array = fc._world(true, true, 1)
	var s = w[0]
	var tr = w[1]
	var crew = w[6]
	var v: Dictionary = fc._line(w)
	TT._run_to(s, tr, 361)
	t.check(int(v.st) == Vessel.ST_SAILING and crew.fr_crew_count(int(v.id)) == 1, "hired and sailing")
	tr._lose(s, v, int(s.tick))
	t.check(crew.fr_crew_count(int(v.id)) == 0 and crew.free == 1, "lost: its crew go home")

## The one path where the vessel had lost its line link while crew were still hired (_fr_line drops a stale link and
## the new line is refused): removing it still lets them go. Base: they stayed hired to a vessel that no longer exists.
func test_fix13_crew_released_without_line_link(t) -> void:
	var fc = FC.new()
	var w: Array = fc._world(true, true, 1)
	var s = w[0]
	var tr = w[1]
	var crew = w[6]
	var v: Dictionary = fc._line(w)
	TT._run_to(s, tr, 361)
	t.check(crew.fr_crew_count(int(v.id)) == 1, "hired")
	v.erase("fl")
	tr._lose(s, v, int(s.tick))
	t.check(crew.fr_crew_count(int(v.id)) == 0 and crew.free == 1, "its crew go home all the same")
