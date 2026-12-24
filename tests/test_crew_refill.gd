extends RefCounted
## After the charter with wage jobs off (the game's default) the works crew is paid in meals and no family weighs its
## work again, so nobody took the place of a crew member who died: in a 100 day town the crew went from 50 to 7 with 58
## people idle. Once a day, after the pay, idle grown-ups take the open places (citizens._crew_refill).

const Defs = preload("res://sim/defs.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")
const PayT = preload("res://tests/test_econ_pay.gd")
const CitT = preload("res://tests/test_citizens_charter.gd")

const PAY := 3

func test_crew_refill_each_day(t) -> void:
	var s = PayT._town_signed()
	var cit = s.colony.cit
	var n0: int = cit.crew_ids().size()
	t.check(not cit.jobs_on and cit.chartered and _idle(s) >= 2, "a signed town with wage jobs off and %d idle" % _idle(s))
	_places(cit, n0 + 2, PAY)
	s.step()
	t.check(cit.crew_ids().size() == n0, "nobody is hired in the middle of a day (crew %d, was %d)" % [cit.crew_ids().size(), n0])
	_food(s, 0)
	_sunrise(s)
	t.check(cit.crew_ids().size() == n0, "no public food: nobody new is hired (crew %d, was %d)" % [cit.crew_ids().size(), n0])
	_food(s, _need(n0, n0 + 1))
	_sunrise(s)
	t.check(cit.crew_ids().size() == n0 + 1, "food for one more: one is hired (crew %d, was %d)" % [cit.crew_ids().size(), n0])
	_food(s, _need(n0 + 1, n0 + 2))
	_sunrise(s)
	t.check(cit.crew_ids().size() == n0 + 2, "food for two: the last open place is taken (crew %d, was %d)" % [cit.crew_ids().size(), n0])
	_food(s, _need(n0 + 2, n0 + 3))
	_sunrise(s)
	t.check(cit.crew_ids().size() == n0 + 2, "every place taken: nobody more (crew %d of %d)" % [cit.crew_ids().size(), n0 + 2])

## The player set the works crew to 0 places: nobody is hired, with food and idle people there.
func test_crew_refill_no_places(t) -> void:
	var s = PayT._town_signed()
	var cit = s.colony.cit
	var why: String = CitT._send_why(s, {"type": "cit_crew", "slots": 0, "pay": PAY})
	_empty(cit)
	_food(s, 5000)
	for i in 3:
		_sunrise(s)
	t.check(why == "" and int(cit.gov.crew_slots) == 0 and _idle(s) > 0, "0 places set, %d idle ('%s')" % [_idle(s), why])
	t.check(cit.crew_ids().is_empty(), "0 places: nobody is hired (crew %d)" % cit.crew_ids().size())

## Crew pay 0: nobody is hired into the open places.
func test_crew_refill_no_pay(t) -> void:
	var s = PayT._town_signed()
	var cit = s.colony.cit
	_empty(cit)
	_places(cit, 5, 0)
	_food(s, 5000)
	for i in 3:
		_sunrise(s)
	t.check(_idle(s) > 0, "no pay, 5 places, %d idle" % _idle(s))
	t.check(cit.crew_ids().is_empty(), "no pay: nobody is hired (crew %d)" % cit.crew_ids().size())

## Fire staff (cit_staff 0) at a public building: the crew grows by one at the next sunrise, and nobody goes back there.
func test_crew_refill_keeps_fired_building_empty(t) -> void:
	var s = PayT._town_signed()
	var c = s.colony
	var cit = c.cit
	_places(cit, cit.crew_ids().size() + 1, PAY)
	_food(s, _need(cit.crew_ids().size(), int(cit.gov.crew_slots)))
	_sunrise(s)
	var b = null
	for i in 600:
		s.step()
		for x in c.buildings:
			if x.done and int(x.get("own", 0)) == 0 and not x.has("eo") and int(x.workers) > 0:
				b = x
				break
		if b != null:
			break
	t.check(b != null, "a public building has crew at work")
	if b == null:
		return
	var why: String = CitT._send_why(s, {"type": "cit_staff", "id": int(b.id), "n": 0})
	t.check(why == "" and int(b.workers) == 0, "Fire staff empties the %s (%d left, '%s')" % [b.kind, int(b.workers), why])
	var n1: int = cit.crew_ids().size()
	_places(cit, n1 + 1, PAY)
	_food(s, _need(n1, n1 + 1))
	_sunrise(s)
	t.check(cit.crew_ids().size() == n1 + 1, "the open place is taken at sunrise (crew %d, was %d)" % [cit.crew_ids().size(), n1])
	var most := 0
	for i in 600:                  # four staffing passes
		s.step()
		most = maxi(most, int(b.workers))
	t.check(most == 0, "nobody goes back to the %s (%d at most)" % [b.kind, most])

static func _idle(s) -> int:
	return s.colony.cit_host.cit_idle_adults().size()

static func _places(cit, slots: int, pay: int) -> void:
	cit.gov.crew_set = true
	cit.gov.crew_slots = slots
	cit.gov.crew_pay = pay

static func _empty(cit) -> void:
	for aid in Array(cit.crew_ids()):
		cit.set_job(int(aid), DC.Job.NONE, 0)

## Public food for one day's pay of `now` people and then two days of pay for `want`, and 3 meals over.
static func _need(now: int, want: int) -> int:
	return now * PAY + want * PAY * 2 + 3

## The public store holds n meals of the first good people eat, and no other food.
static func _food(s, n: int) -> void:
	for r in Defs.FOOD_EAT_ORDER:
		s.colony.cit.pub[int(r)] = 0
	s.colony.cit.pub[int(Defs.FOOD_EAT_ORDER[0])] = n

## The next step is the first of a day for the crew: pay, then hiring.
static func _sunrise(s) -> void:
	s.colony.cit.gov.pay_day -= 1
	s.step()
