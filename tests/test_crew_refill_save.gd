extends RefCounted
## The works crew's daily refill (citizens._crew_refill) after a save and a load: the loaded world hires the same people
## on the same day and keeps the same hash.

const Sim = preload("res://sim/sim.gd")
const PayT = preload("res://tests/test_econ_pay.gd")
const RefillT = preload("res://tests/test_crew_refill.gd")

func test_crew_refill_save_load(t) -> void:
	var a = PayT._town_signed()
	var n0: int = a.colony.cit.crew_ids().size()
	RefillT._places(a.colony.cit, n0 + 2, RefillT.PAY)
	RefillT._food(a, RefillT._need(n0 + 1))   # food for one more: a place is still open after the load
	RefillT._sunrise(a)
	t.check(a.colony.cit.crew_ids().size() == n0 + 1, "one is hired before the save (crew %d, was %d)" % [a.colony.cit.crew_ids().size(), n0])
	var b = Sim.new()
	b.from_dict(JSON.parse_string(JSON.stringify(a.to_dict())))
	t.check(b.state_hash() == a.state_hash(), "hash after the load (%d vs %d)" % [b.state_hash(), a.state_hash()])
	for s in [a, b]:
		RefillT._food(s, 5000)
		RefillT._sunrise(s)
	t.check(b.colony.cit.crew_ids().size() == n0 + 2, "the loaded world hires for the last place (crew %d of %d)" % [b.colony.cit.crew_ids().size(), n0 + 2])
	t.check(Array(b.colony.cit.crew_ids()) == Array(a.colony.cit.crew_ids()), "the same people")
	t.check(b.state_hash() == a.state_hash(), "hash after the hiring (%d vs %d)" % [b.state_hash(), a.state_hash()])
	for i in 2000:
		a.step()
		b.step()
	t.check(b.state_hash() == a.state_hash(), "hash 2000 ticks on (%d vs %d)" % [b.state_hash(), a.state_hash()])
