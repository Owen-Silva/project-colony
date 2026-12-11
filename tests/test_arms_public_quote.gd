extends RefCounted
## v0.2.1 lane arms2: the public workshops quote for real (sim/colony_army.gd ArmsHost.am_public_ready). A real Sim
## and real buildings: the government's own smithy, its workers, its stock and its arms queue. No stand-in host.

const Defs = preload("res://sim/defs.gd")
const ColonyArmy = preload("res://sim/colony_army.gd")
const MarketScr = preload("res://sim/army/arms_market.gd")
const AS = preload("res://tests/test_army_screen.gd")
const UI = preload("res://tests/test_arms_market_ui.gd")

const SEED := 7272

## [sim, public smithy id, item it makes]; the smithy is built and done, nobody works there yet.
static func _world() -> Array:
	var r := AS._with_barracks(SEED)
	var s = r[0]
	var c = s.colony
	if c.get("arms_market") == null:
		ColonyArmy.arms_init(c)
	if c.tech != null:
		c.tech.unlock_all(true)
	var p := UI._spot(c, "smithy")
	var id: int = c.place("smithy", p.x, p.y) if p.x >= 0 else 0
	if id > 0:
		c.complete(c.building(id))
	var item := int(Defs.bdef("smithy").crafts[0].out)
	return [s, id, item]

func test_arms_public_quote_real_state(t) -> void:
	var w := _world()
	var s = w[0]
	var c = s.colony
	var sid: int = w[1]
	var item: int = w[2]
	t.check(sid > 0, "placed a public smithy")
	if sid <= 0:
		return
	var h = c.arms_host
	var mk = c.arms_market
	t.check(h.get_script() == ColonyArmy.ArmsHost, "the colony's own host (not a test stand-in)")
	t.check(int(h.am_public_ready(item, 5)) == -1, "no one works at the public smithy: no quote")
	c.set_workers(sid, 1)
	t.check(int(c.building(sid).workers) == 1, "one worker at the smithy")
	var now := int(h.am_now())
	var one := int(h.am_public_ready(item, 5))
	var unit := int(mk._unit_ticks(sid, mk._row_for("smithy", item)))
	t.check(absi(one - (now + 5 * unit)) <= 1 + 5 * unit / 1000, "1 worker: 5 units at its pace (%d vs %d + 5 * %d)" % [one, now, unit])
	t.check(int(h.am_public_ready(item, 5)) == one, "the same answer twice (integers, no state)")
	t.check(int(h.am_public_ready(item, 0)) == -1 and int(h.am_public_ready(-1, 5)) == -1, "no count / no item: no quote")
	c.set_workers(sid, 2)
	var two := int(h.am_public_ready(item, 5))
	t.check(two > now and two < one, "2 workers: sooner (%d < %d)" % [two, one])
	# Its queue comes first.
	c.arms.queue_add(item, 10, 0)
	var queued := int(h.am_public_ready(item, 5))
	t.check(queued > two, "a backlog in the public queue: later (%d > %d)" % [queued, two])
	var sh := [[sid, "smithy", 2]]
	t.check(queued - now == int(h._pub_ticks(mk, sh, item, 10)) + int(h._pub_ticks(mk, sh, item, 5)), "backlog, then the order, at its rate (%d)" % (queued - now))
	# Short of inputs: a day later.
	var keep: PackedInt32Array = c.stock.duplicate()
	c.stock[Defs.Res.IRON] = 0
	var short := int(h.am_public_ready(item, 5))
	t.check(short == queued + int(Defs.DAY_TICKS), "no iron: one day later (%d vs %d)" % [short, queued])
	for i in keep.size():
		c.stock[i] = keep[i]
	# A family's smithy is not the government's.
	c.set_workers(sid, 0)
	var fam := UI.family_shops(c)
	for f in fam:
		c.building(int(f)).workers = 2
	t.check(fam.size() > 0 and int(h.am_public_ready(item, 5)) == -1, "family smithies never count as public")

func test_arms_public_quote_market_rows(t) -> void:
	var w := _world()
	var s = w[0]
	var c = s.colony
	var sid: int = w[1]
	var item: int = w[2]
	if sid <= 0:
		t.check(false, "placed a public smithy")
		return
	var mk = c.arms_market
	var now := int(c.arms_host.am_now())
	var day := MarketScr.DAY
	# request: [id, item, count, due, max, auto, posted, state, miss]
	mk.rq.append_array(PackedInt32Array([7, item, 4, MarketScr.end_of_day(now + 4 * day), 0, 0, now, 0, 0]))
	mk.next_id = maxi(int(mk.next_id), 8)
	var v: Array = mk.requests_view()
	t.check(v.size() == 1 and (v[0].public as Dictionary).is_empty(), "nobody at the public smithy: no public row")
	t.check(not mk.can_pick(7, -1), "and it can't be picked")
	c.set_workers(sid, 1)
	v = mk.requests_view()
	var pub: Dictionary = v[0].public if v.size() == 1 else {}
	t.check(not pub.is_empty() and int(pub.ready_tick) == int(c.arms_host.am_public_ready(item, 4))
		and int(pub.cost_each) == int(mk.material_cost(item)), "a real public row: %s" % [pub])
	t.check(mk.can_pick(7, -1), "the public workshops can be picked")
	var qn0 := int(c.arms.qn)
	t.check(mk.pick(7, -1) and int(c.arms.qn) == qn0 + 1, "picking it queues the order in the public queue")
