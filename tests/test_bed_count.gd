extends RefCounted
## Lane kept-fix: the bed count of one tick (sim/colony.gd _slots_used, _refuge_bed). Somebody who was given the last
## free bed and then finds no way to it does not keep it: whoever asks next in the same tick gets it.

const Defs = preload("res://sim/defs.gd")
const Levels = preload("res://sim/levels.gd")
const Sim = preload("res://sim/sim.gd")
const TB = preload("res://tests/test_bridges.gd")

var _keep: Array = []

static func put(a: Dictionary, x: int, y: int) -> void:
	a.x = posmod(x, Defs.WORLD_W) * Defs.SUB + Defs.SUB / 2
	a.y = y * Defs.SUB + Defs.SUB / 2
	a.px = a.x
	a.py = a.y

static func to_bed(a: Dictionary) -> void:
	a.path = []
	a.wait = 0
	a.task = {"k": "shelter", "s": "go"}

## A finished shelter at home + (ox, oy) with one bed left and nobody else asking; three colonists stand beside it.
## Returns {b, who} or {} (said why).
static func one_bed_left(t, c, h: Vector2i, ox: int, oy: int) -> Dictionary:
	t.check(c.cit_host == null, "a colony without families: any bed is for anyone")
	var id: int = c.place("shelter", h.x + ox, h.y + oy)
	t.check(id > 0, "a shelter site: '%s'" % c.placement_error("shelter", h.x + ox, h.y + oy))
	if id <= 0:
		return {}
	c.debug_complete(id)
	var b: Dictionary = c.building(id)
	var beds := int(Levels.row(b).get("beds", 0))
	c.add_colonists(beds + 3)
	t.check(beds > 0 and c.agents.size() >= beds + 2, "%d beds, %d colonists" % [beds, c.agents.size()])
	if beds <= 0 or c.agents.size() < beds + 2:
		return {}
	for a in c.agents:
		a.sh = 0
		a.task = {}
	var who: Array = c.agents.slice(0, 3)
	for a in who:
		put(a, int(b.x) - 1, int(b.y))
		to_bed(a)
	for i in beds - 1:
		c.agents[3 + i].sh = id
	c._beds_tick = -1
	c._paths_left = 4
	t.check(c._slots_used(id) == beds - 1, "one bed left (%d of %d taken)" % [c._slots_used(id), beds])
	return {"b": b, "who": who, "beds": beds}

## The kept count is what a walk over everybody gives.
static func count_right(t, c, id: int, what: String) -> void:
	var n := 0
	for a in c.agents:
		if a.sh == id:
			n += 1
	t.check(c._slots_used(id) == n, "%s: %d beds counted, %d people have one" % [what, c._slots_used(id), n])

func _arena() -> Array:
	var a := TB.arena()
	_keep.append(a[0])
	a[1].tech.unlock_all()
	return a

func test_bed_free_again_after_no_way(t) -> void:
	var r := _arena()
	var c = r[1]
	var h: Vector2i = r[2]
	var d := one_bed_left(t, c, h, 12, 12)
	if d.is_empty():
		return
	var id := int(d.b.id)
	put(d.who[0], h.x + 23, h.y + 3)      # the islet: water all round
	c._go(d.who[0])
	t.check(int(d.who[0].sh) == 0 and bool(d.who[0].task.get("w", false)), "no way there: stays put without a bed (%s)" % [d.who[0].task])
	count_right(t, c, id, "after the failed trip")
	c._go(d.who[1])
	t.check(int(d.who[1].sh) == id, "the next one gets the free bed (bed in %d)" % int(d.who[1].sh))
	count_right(t, c, id, "after the next one")
	c._go(d.who[2])
	t.check(int(d.who[2].sh) == 0, "and then the shelter is full (bed in %d)" % int(d.who[2].sh))
	count_right(t, c, id, "when full")

## Somebody was already told "full" when the bed comes free: the mark goes too.
func test_bed_full_mark_goes(t) -> void:
	var r := _arena()
	var c = r[1]
	var h: Vector2i = r[2]
	var d := one_bed_left(t, c, h, 12, 12)
	if d.is_empty():
		return
	var id := int(d.b.id)
	put(d.who[0], h.x + 23, h.y + 3)
	d.who[0].sh = id                      # has the last bed from before
	c._beds_tick = -1
	c._go(d.who[2])
	t.check(int(d.who[2].sh) == 0, "full: no bed (bed in %d)" % int(d.who[2].sh))
	c._paths_left = 4
	c._go(d.who[0])
	t.check(int(d.who[0].sh) == 0, "no way to the bed: given up")
	c._go(d.who[1])
	t.check(int(d.who[1].sh) == id, "the next one gets it (bed in %d)" % int(d.who[1].sh))
	count_right(t, c, id, "at the end")

## A trip that fails before anybody counted this tick takes nothing off the next count.
func test_bed_drop_without_a_count(t) -> void:
	var r := _arena()
	var c = r[1]
	var h: Vector2i = r[2]
	var d := one_bed_left(t, c, h, 12, 12)
	if d.is_empty():
		return
	var id := int(d.b.id)
	put(d.who[0], h.x + 23, h.y + 3)
	d.who[0].sh = id
	c._beds_tick = -1
	c._go(d.who[0])
	t.check(int(d.who[0].sh) == 0, "no way to the bed: given up")
	count_right(t, c, id, "first count of the tick")

## Somebody on the way to bed is called off (fired up, drafted, dead): the bed is free in the same tick.
func test_bed_free_again_when_called_off(t) -> void:
	var r := _arena()
	var c = r[1]
	var d := one_bed_left(t, c, r[2], 12, 12)
	if d.is_empty():
		return
	var id := int(d.b.id)
	c._go(d.who[0])
	t.check(int(d.who[0].sh) == id, "the first one gets the last bed (bed in %d)" % int(d.who[0].sh))
	c._go(d.who[1])
	t.check(int(d.who[1].sh) == 0, "full for the second (bed in %d)" % int(d.who[1].sh))
	c._paths_left = 4
	c._release(d.who[0])
	t.check(int(d.who[0].sh) == 0, "called off: no bed")
	count_right(t, c, id, "after the call")
	to_bed(d.who[1])
	c._go(d.who[1])
	t.check(int(d.who[1].sh) == id, "the second one gets it now (bed in %d)" % int(d.who[1].sh))
	count_right(t, c, id, "at the end")

## Families give their people a home, another one or none; a baby gets a bed. The count of the tick follows.
func test_bed_count_follows_a_family_moving(t) -> void:
	var was: bool = Sim.citizens_new_worlds
	Sim.citizens_new_worlds = true
	var s = Sim.new()
	s.new_game(4242)
	Sim.citizens_new_worlds = was
	_keep.append(s)
	var c = s.players[0].colony
	for i in 20:                          # the landing party comes with the first steps
		if c.agents.size() < 2:
			s.step()
	t.check(c.cit_host != null and c.agents.size() > 1, "a colony with families")
	if c.cit_host == null or c.agents.size() < 2:
		return
	var a: Dictionary = c.agents[0]
	var other: Dictionary = c.agents[1]
	a.sh = 0
	other.sh = 7001
	c._beds_tick = -1
	t.check(c._slots_used(7001) == 1, "one bed taken in the first house")
	var gen: int = c._beds_gen
	c.cit_host.cit_set_home(int(a.id), 7001)
	count_right(t, c, 7001, "a home")
	t.check(c._beds_gen == gen, "no bed came free: houses marked full stay marked")
	c.cit_host.cit_set_home(int(a.id), 7002)
	count_right(t, c, 7001, "the house they left")
	count_right(t, c, 7002, "the house they moved to")
	t.check(c._beds_gen > gen, "a bed came free: houses marked full are looked at again")
	c.cit_host.cit_set_home(int(a.id), 0)
	count_right(t, c, 7002, "the house they lost")

## A house going to somebody who had a bed elsewhere frees that one.
func test_bed_old_one_free_when_a_new_one_is_taken(t) -> void:
	var r := _arena()
	var c = r[1]
	var d := one_bed_left(t, c, r[2], 12, 12)
	if d.is_empty():
		return
	var id := int(d.b.id)
	d.who[0].sh = 7001                    # a bed in a house that takes nobody any more
	c._beds_tick = -1
	c._slots_used(id)
	c._go(d.who[0])
	t.check(int(d.who[0].sh) == id, "moves to the free bed (bed in %d)" % int(d.who[0].sh))
	count_right(t, c, id, "the new house")
	count_right(t, c, 7001, "the old house")
