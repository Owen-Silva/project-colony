extends RefCounted
## Lane idle-works: the crew kept free for the public sites (host_colony.staff_keep) is what the open sites can use now,
## half the crew at most. It was always half the crew, however small the site and though it waited for a good nobody had:
## measured on seeds 1-4 after the charter, 22 of 48 crew kept free, under 2 of them at a site.

const Food = preload("res://tests/test_cit_food.gd")
const Defs = preload("res://sim/defs.gd")
const Levels = preload("res://sim/levels.gd")

const CREW := 12
const HALF := 6

## A town with CREW crew, no public site open, and one mill site (logs, stone, planks). [sim, host, site id, helper].
func _town(t) -> Array:
	var w = Food.new()
	var s = w._world(41)
	s.colony.tech.unlock_all()
	s.colony.add_colonists(24)
	var crew: Array = w._crew(s, CREW)
	var site: int = w._build(s, "mill", true)
	t.check(crew.size() == CREW and site > 0, "setup: crew %d, site %d" % [crew.size(), site])
	return [s, w._host(s), site, w] if crew.size() == CREW and site > 0 else []

## Every good of the site delivered but `but` (-1 = all in), and the public holds `have` of that one.
func _only(s, site: int, but: int, have: int) -> void:
	var c = s.colony
	var b: Dictionary = c.building(site)
	var cost: Array = Defs.cost_of(b)
	for r in cost.size():
		b.delivered[r] = 0 if r == but else int(cost[r])
	if but >= 0:
		c.stock[but] = int(c.stock[but]) - int(c.cit.pub[but]) + have
		c.cit.pub[but] = have

func test_site_keep_counts_what_the_site_can_use(t) -> void:
	var x := _town(t)
	if x.is_empty():
		return
	var s = x[0]
	var h = x[1]
	var planks: int = int(Defs.cost_of(s.colony.building(x[2]))[Defs.Res.PLANKS])
	t.check(planks > HALF * Defs.CARRY_MAX - Defs.CARRY_MAX, "the site takes %d planks" % planks)
	_only(s, x[2], Defs.Res.PLANKS, 0)
	t.check(h.staff_keep() == 2, "waits for planks nobody has: 2 kept, not half of %d: %d" % [CREW, h.staff_keep()])
	_only(s, x[2], Defs.Res.PLANKS, 15)
	t.check(h.staff_keep() == 3, "15 planks to carry: a hand a load, 3: %d" % h.staff_keep())
	_only(s, x[2], Defs.Res.PLANKS, 500)
	t.check(h.staff_keep() == HALF, "all its planks to carry: half the crew at most, %d: %d" % [HALF, h.staff_keep()])
	_only(s, x[2], -1, 0)
	t.check(h.staff_keep() == Levels.max_builders(1), "all goods in: its builders, %d: %d" % [Levels.max_builders(1), h.staff_keep()])
	_only(s, x[2], Defs.Res.LOGS, 0)
	t.check(h.staff_keep() == HALF, "45 logs to gather by hand: half the crew, %d: %d" % [HALF, h.staff_keep()])
	s.colony.debug_complete(x[2])
	t.check(h.staff_keep() == 0, "no public site open: nobody kept: %d" % h.staff_keep())

## The rest of the crew take the public jobs instead of standing by.
func test_site_keep_lets_the_others_work(t) -> void:
	var x := _town(t)
	if x.is_empty():
		return
	var s = x[0]
	var w = x[3]
	var jobs: Array = []
	for i in 5:
		jobs.append(w._build(s, "sawmill"))
	_only(s, x[2], Defs.Res.PLANKS, 0)
	w._pub_food(s, 5000)
	w._income(s, 1000)
	w._step(s)
	var at_work := 0
	for id in jobs:
		at_work += w._workers(s, id) if int(id) > 0 else 0
	t.check(at_work == 10, "one site that waits for planks, 12 crew, 10 public places: all filled, 2 free: %d" % at_work)
