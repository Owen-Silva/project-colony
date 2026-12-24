extends RefCounted
## Lane idle-works: a family workplace finished AFTER the charter. At the signing every finished one becomes a company
## (econ._handover); one finished later had none, and families no longer choose work by then, so nobody ever worked
## there (0 of 10 in 40 day towns). Now the lowest building id without one gets its company each day end, as at the
## signing, and hires on the labour market.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Sandbox = preload("res://sim/sandbox.gd")
const Charter = preload("res://sim/charter.gd")
const CE = preload("res://sim/econ/commands_econ.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const CitT = preload("res://tests/test_citizens_charter.gd")

const SEED := 31
const DAY := 18000

static func _rows(e) -> Array:
	return e.cit_hand.get("rows", [])

static func _row(e, bid: int) -> Array:
	for row in _rows(e):
		if int(row[0]) == bid:
			return row
	return []

static func _build(s, kind: String, own: int, done := true) -> int:
	var c = s.colony
	var p: Vector2i = Sandbox._spot(s, kind, c.home)
	var id: int = c.place_checked(kind, p.x, p.y)
	if id > 0:
		c.building(id)["own"] = own
		if done:
			c.debug_complete(id)
	return id

## The 20 family town signs at half a day.
static func _signed() -> Dictionary:
	var s = CitT._town(SEED)
	var c = s.colony
	if not Charter.hall_done(c):
		c.tech.unlock("civics")
		_build(s, Charter.KIND, 0)
	while s.tick < DAY / 2 or s.tick % 750 != 5:
		s.step()
	CitT._send(s, CE.charter(s.tick))
	return {"s": s, "c": c, "e": c.econ}

## Over the economy's next day end (its hours count from the signing, not from midnight).
static func _day_end(s, e) -> void:
	var h0 := int(e.h)
	while int(e.h) == h0 or int(e.h) % DE.HOURS_PER_DAY != 0 or int(e.phase_next) != 0:
		s.step()

func test_late_family_workplace_gets_its_company(t) -> void:
	var w := _signed()
	var s = w.s
	var c = w.c
	var e = w.e
	t.check(e != null and e.chartered() and not e.cit_hand.is_empty(), "the citizens town signs its charter")
	if e == null or not e.chartered():
		return
	var n0 := _rows(e).size()
	var hids: Array = c.cit.household_ids()
	var a := _build(s, "farm", int(hids[0]))
	var b := _build(s, "sawmill", int(hids[1]))
	var pub := _build(s, "sawmill", 0)
	var site := _build(s, "farm", int(hids[2]), false)
	t.check(a > 0 and b > a and pub > b and site > pub, "four new buildings (%d %d %d %d)" % [a, b, pub, site])
	_day_end(s, e)
	var ra := _row(e, a)
	t.check(not ra.is_empty(), "the first family workplace has its company at the day end")
	t.check(_row(e, b).is_empty() and _rows(e).size() == n0 + 1, "one company a day (%d rows, %d at the signing)" % [_rows(e).size(), n0])
	if ra.is_empty():
		return
	var fid := int(ra[1])
	t.check(int(ra[2]) == int(hids[0]) and int(ra[3]) == int(e.firms.serial_of(fid))
		and int(ra[4]) == Defs.tkey(int(c.building(a).x), int(c.building(a).y)), "its row: owner, serial, cell (%s)" % [ra])
	t.check(int(e.firm_of_building(a)) == fid and int(e.firms.status[fid]) == DE.FS_ACTIVE
		and int(e.firms.site(fid)) == int(ra[4]) and int(e.firms.owner_pool[fid]) == DE.ACC_HH + DE.Cls.OWN,
		"an open company on that building, held by the owners")
	t.check(CitT._firm_workers(e, fid) == 0, "nobody was moved into it")
	t.check(e.ledger.bal(DE.ACC_FIRM + fid) > 0, "it has its working capital")
	# saved and loaded on this day: the same world
	var s2 = Sim.new()
	s2.from_dict(JSON.parse_string(JSON.stringify(s.to_dict())))
	t.check(s2.state_hash() == s.state_hash(), "hash after load")
	_day_end(s, e)
	_day_end(s2, s2.colony.econ)
	t.check(s2.state_hash() == s.state_hash(), "the loaded town goes the same way")
	t.check(not _row(e, b).is_empty(), "the second one the day after")
	t.check(_row(e, pub).is_empty() and _row(e, site).is_empty(), "no company for a public building or an open site")
	_day_end(s, e)
	for i in 750:
		s.step()
	var fb := int(e.firm_of_building(b))
	print("LATEFIRM farm people=%d sawmill people=%d heads=%d/%d" % [CitT._firm_workers(e, fid),
		CitT._firm_workers(e, fb) if fb >= 0 else -1, int(c.building(a).workers), int(c.building(b).workers)])
	t.check(CitT._firm_workers(e, fid) > 0 and int(c.building(a).workers) > 0, "it hired, and people stand in the building")

## A company that closed is not founded a second time, and an economy without the handover record founds none.
func test_late_firm_not_twice(t) -> void:
	var w := _signed()
	var c = w.c
	var e = w.e
	if e == null or not e.chartered():
		t.check(false, "the citizens town signs its charter")
		return
	t.check(e.has_method("_late_family_firm"), "the day end founds late companies")
	if not e.has_method("_late_family_firm"):
		return
	var hids: Array = c.cit.household_ids()
	var a := _build(w.s, "farm", int(hids[0]))
	var granted: int = e.ledger.charter_total
	var cap: int = int(e.cit_hand.capital)
	e._late_family_firm(c.econ_charter_input())
	var fid := int(e.firm_of_building(a))
	t.check(fid >= 0, "founded")
	t.check(int(e.ledger.charter_total) - granted == int(e.cit_hand.capital) - cap and int(e.cit_hand.capital) > cap,
		"its capital is a logged charter grant")
	e.firms._bankrupt(e, fid, DE.Cause.BANKRUPTCY)
	var n := _rows(e).size()
	_day_end(w.s, e)
	e._late_family_firm(c.econ_charter_input())
	var again := 0
	for row in _rows(e):
		again += 1 if int(row[0]) == a else 0
	t.check(again == 1 and int(_row(e, a)[1]) == fid, "no second company for it (%d rows, %d before)" % [_rows(e).size(), n])
	var keep: Dictionary = e.cit_hand
	e.cit_hand = {}
	var fn: int = e.firms.next_serial
	e._late_family_firm(c.econ_charter_input())
	t.check(e.cit_hand.is_empty() and int(e.firms.next_serial) == fn, "none without the handover record")
	e.cit_hand = keep
