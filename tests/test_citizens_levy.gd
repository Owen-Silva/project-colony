extends RefCounted
## Citizens (lane cit1b): the family levy is paid exactly once. New goods pay it when they reach storage; goods that
## left storage out of a family's own claim and come back unused (a delivery released, or re-hauled to storage) are
## credited back in full. Before cit1b the return paid the levy again (a small leak to the public), and a released
## delivery went wholly public. Real Sim, citizens on, the colony's own code paths: deposit -> withdraw -> redeposit.

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")

func _world(keep: Array):
	Sim.citizens_new_worlds = true
	var s = Sim.new()
	keep.append(s)
	s.new_game(3)
	Sim.citizens_new_worlds = false
	s.step()                       # the landing party arrives on the first step
	return s

func _total(c, r: int) -> int:
	var n: int = c.stock[r]
	for a in c.agents:
		if int(a.carry) == r:
			n += int(a.amt)
	return n

func test_citizens_levy_paid_once_round_trip(t) -> void:
	var keep: Array = []
	var s = _world(keep)
	var c = s.colony
	var cit = c.cit
	var r: int = Defs.Res.STONE
	var hid: int = cit.household_ids()[0]
	var a: Dictionary = {}
	for x in c.agents:
		if int(x.get("hh", 0)) == hid:
			a = x
			break
	t.check(not a.is_empty(), "a member of household %d" % hid)
	a.task = {}
	a.carry = -1
	a.amt = 0
	t.check(cit.gov.levy_bp() > 0, "the levy is on: %d bp" % cit.gov.levy_bp())
	t.check(c.room_for(r) >= 40, "room in storage: %d" % c.room_for(r))
	# 1. New goods in (the family's quarry load): the levy goes public once.
	var claim0: int = cit.held(hid, r)
	var pub0: int = cit.held(0, r)
	a.carry = r
	a.amt = 20
	a.co = hid
	a.cl = 0
	var put: int = c.deposit(r, 20, a)
	a.carry = -1
	a.amt = 0
	t.check(put == 20, "deposited %d" % put)
	var claim1: int = cit.held(hid, r)
	var pub1: int = cit.held(0, r)
	t.check(pub1 > pub0 and claim1 - claim0 + pub1 - pub0 == 20, "levy once: claim %d -> %d, public %d -> %d" % [claim0, claim1, pub0, pub1])
	t.check(cit.check_ledger() == "", "ledger after deposit: %s" % cit.check_ledger())
	var total1 := _total(c, r)
	# The family's own building (a public one lent for the test) wants the goods.
	var dst = null
	for b in c.buildings:
		if b.done and int(b.get("own", 0)) == 0:
			dst = b
			break
	t.check(dst != null, "a building to deliver to")
	dst["own"] = hid
	for k in 2:
		# 2. Withdraw: the colony's pickup from stock (the destination's owner pays from its claim).
		c.stock_reserved[r] += 10
		a.task = {"k": "haul", "s": "src", "from": 0, "to": int(dst.id), "r": r, "n": 10}
		c._pickup(a)
		t.check(int(a.carry) == r and int(a.amt) == 10, "round %d: picked up %d" % [k, int(a.amt)])
		t.check(cit.held(hid, r) == claim1 - 10 and cit.held(0, r) == pub1, "round %d: withdraw from the claim only" % k)
		t.check(_total(c, r) == total1, "round %d: goods conserved in hand: %d vs %d" % [k, _total(c, r), total1])
		t.check(cit.check_ledger() == "", "round %d: ledger after withdraw: %s" % [k, cit.check_ledger()])
		# 3. Back into storage unused: round 0 = the delivery released (its site went), round 1 = re-hauled to storage.
		if k == 0:
			var back: int = c.deposit(a.carry, a.amt, a)
			a.amt -= back
			if a.amt <= 0:
				a.carry = -1
				a.amt = 0
		else:
			a.task = {}
			c._think_carrying(a)
			t.check(not a.task.is_empty() and int(a.task.to) == 0, "round 1: hauling back to storage")
			c._deliver(a)
		t.check(int(a.carry) == -1, "round %d: load back in storage" % k)
		t.check(cit.held(hid, r) == claim1, "round %d: claim back in full (no second levy): %d vs %d" % [k, cit.held(hid, r), claim1])
		t.check(cit.held(0, r) == pub1, "round %d: public unchanged: %d vs %d" % [k, cit.held(0, r), pub1])
		t.check(_total(c, r) == total1, "round %d: total stone conserved: %d vs %d" % [k, _total(c, r), total1])
		t.check(cit.check_ledger() == "", "round %d: ledger after redeposit: %s" % [k, cit.check_ledger()])
	dst["own"] = 0
	# New goods again: the levy still applies to them.
	a.carry = r
	a.amt = 20
	a.co = hid
	a.cl = 0
	c.deposit(r, 20, a)
	t.check(cit.held(0, r) > pub1, "new goods still pay the levy: public %d -> %d" % [pub1, cit.held(0, r)])
	t.check(cit.check_ledger() == "", "ledger at the end: %s" % cit.check_ledger())
