extends RefCounted
## Lane space-open: half the crew stood free for ever while a public site was open. The space town's electronics plant
## site waited for glass nobody made, its public quarries stood empty ("Free crew build a public site first."), and with
## no stone no works could make the glass. The hold (host_colony.staff_keep) counts only sites hands can do something for
## now: goods all there or on their way, in the public store, or gathered by hand. Pure tests on the real Sim.

const Defs = preload("res://sim/defs.gd")
const CF = preload("res://tests/test_cit_food.gd")

const SEED := 41
const G := Defs.Res.GLASS

## {s, c, h, w (test_cit_food's helpers), q: a finished public quarry with rock round it, site: an open plant site that
## has everything but glass}; three crew, all free, food fine. {} = the setup failed (checked).
func _town(t) -> Dictionary:
	var w = CF.new()
	var s = w._world(SEED)
	var c = s.colony
	var crew: Array = w._crew(s, 3)
	c.cit.gov.crew_pay = 5
	w._pub_food(s, 1000)
	w._income(s, 1000)
	var q := 0
	var h: Vector2i = c.home
	for r in range(4, 40):
		for dy in range(-r, r + 1):
			for dx in [-r, r]:
				var p := Vector2i(posmod(h.x + dx, Defs.WORLD_W), h.y + dy)
				if q == 0 and c.placement_error("quarry", p.x, p.y) == "" and c.gather_tiles("quarry", p.x, p.y) > 0:
					q = c.place("quarry", p.x, p.y)
	if q > 0:
		c.debug_complete(q)
	var site: int = w._build(s, "quarry", true)
	if crew.size() < 3 or q <= 0 or site <= 0:
		t.check(false, "setup: crew %d, quarry %d, site %d" % [crew.size(), q, site])
		return {}
	var b = c.building(site)
	b.kind = "electronics_plant"
	var cost: Array = Defs.cost_of(b)
	for r in cost.size():
		b.delivered[r] = int(cost[r]) if r != G else 0
	c.stock[G] = 0
	c.cit.pub[G] = 0
	t.check(int(cost[G]) > 0, "the plant needs glass (%d)" % int(cost[G]))
	return {"s": s, "c": c, "h": c.cit_host, "w": w, "q": q, "site": site}

func _fill(d: Dictionary) -> int:
	for i in 4:
		d.w._step(d.s)
	return int(d.c.building(d.q).workers)

func test_crew_works_while_a_site_waits_for_glass(t) -> void:
	var d := _town(t)
	if d.is_empty():
		return
	var n := _fill(d)
	t.check(n == 2, "nobody can do a thing for the site: the public quarry is full, %d of 2" % n)
	t.check(int(d.h.staff_keep()) == 0, "nobody is held free (%d)" % int(d.h.staff_keep()))
	t.check(d.h._public_site_open(), "the site is still open")
	d.c.stock[G] = 10
	d.c.cit.pub[G] = 10
	t.check(int(d.h.staff_keep()) == 2, "glass in the store: half the crew is held for the site again (%d)" % int(d.h.staff_keep()))
	d.w._step(d.s)
	t.check(int(d.c.building(d.q).workers) == 1, "and the quarry gives one back (%d)" % int(d.c.building(d.q).workers))

func test_a_site_hands_can_serve_still_holds_half(t) -> void:
	var d := _town(t)
	if d.is_empty():
		return
	var b = d.c.building(d.site)
	b.incoming[G] = 5
	t.check(int(d.h.staff_keep()) == 2, "glass on its way: held (%d)" % int(d.h.staff_keep()))
	b.incoming[G] = 0
	b.delivered[G] = int(Defs.cost_of(b)[G])
	t.check(int(d.h.staff_keep()) == 2, "all there, to be built: held (%d)" % int(d.h.staff_keep()))
	b.kind = "quarry"                      # logs: gathered by hand
	for r in Defs.RES_COUNT:
		b.delivered[r] = 0
	d.c.stock[Defs.Res.LOGS] = 0
	d.c.cit.pub[Defs.Res.LOGS] = 0
	t.check(int(d.h.staff_keep()) == 2, "logs, by hand: held (%d)" % int(d.h.staff_keep()))
	t.check(_fill(d) == 1, "one at the quarry, two free")

func test_the_players_count_wins(t) -> void:
	var d := _town(t)
	if d.is_empty():
		return
	d.h.held[int(d.q)] = 0
	var n := _fill(d)
	t.check(n == 0, "the player closed the quarry: it stays empty with everybody free (%d)" % n)
