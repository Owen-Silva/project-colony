extends RefCounted
## Lane kept-fix: the bed count of one tick (sim/colony.gd _slots_used, _refuge_bed). Somebody who was given the last
## free bed and then finds no way to it does not keep it: whoever asks next in the same tick gets it.

const Defs = preload("res://sim/defs.gd")
const Levels = preload("res://sim/levels.gd")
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
