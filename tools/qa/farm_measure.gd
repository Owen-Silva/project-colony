extends RefCounted
## Lane farm-levels: how much food one farm grows in a day: open ground, a full crew, real power. Shared by the measure
## (tools/qa/farm_levels.gd) and by tests/test_farm_day.gd, which holds the card's table (Levels.FARM_DAY) to it.

const Defs = preload("res://sim/defs.gd")
const Levels = preload("res://sim/levels.gd")
const Commands = preload("res://sim/commands.gd")
const TB = preload("res://tests/test_bridges.gd")
const R = Defs.Res
const T = Defs.Terrain

static func _put(c, kind: String, x: int, y: int):
	c.sandbox = true
	var id: int = c.place(kind, x, y)
	c.sandbox = false
	if id <= 0:
		print("NOTE %s refused at %d,%d" % [kind, x, y])
		return null
	c.debug_complete(id)
	return c.building(id)

## {out: food (and wheat) of each day, stuck: samples with a full basket, b: the farm, c: the colony}. The farm is raised
## step by step through Levels.apply_upgrade, as a player's is (sandbox: done at once).
static func grow(lv: int, sd: int, days: int, wheat := false) -> Dictionary:
	var arena: Array = TB.arena(sd)
	var s = arena[0]
	var c = arena[1]
	var h: Vector2i = arena[2]
	s.enqueue(Commands.set_difficulty(0, Defs.Difficulty.PEACEFUL))
	s.step()
	TB.paint(s.world, h.x + 8, h.y - 20, h.x + 40, h.y + 20, T.GRASS)
	c.tech.unlock("power")
	var b = _put(c, "farm", h.x + 20, h.y)
	_put(c, "storage", h.x + 15, h.y + 8)
	_put(c, "storage", h.x + 20, h.y + 8)
	for i in 4:
		_put(c, "shelter", h.x + 10, h.y - 10 + i * 4)
	_put(c, "power_pole", h.x + 20, h.y - 2)
	var plant = _put(c, "coal_generator", h.x + 22, h.y - 9)
	_put(c, "power_pole", h.x + 20, h.y - 8)
	if plant != null:
		c.set_lv(plant, 7)     # fusion: flat power, no fuel
		c._bld_epoch += 1
	if wheat:
		var m = _put(c, "mill", h.x + 26, h.y + 8)
		if m != null:
			c.set_meta("mill", int(m.id))
	c.sandbox = true
	c.instant_build = true
	for to in range(2, lv + 1):
		var e: String = Levels.apply_upgrade(c, {"id": int(b.id), "to": to, "by": 0})
		if e != "":
			print("NOTE step to L%d refused: %s (forced)" % [to, e])
			var z: Vector2i = Levels.size("farm", to)
			if z.x != int(b.w) or z.y != int(b.h):
				Levels._grow(c, b, Vector2i(int(b.x), int(b.y)), z)
			b.up = to
			b.up_by = 0
			Levels.finish_upgrade(c, b)
	c.sandbox = false
	c.instant_build = false
	c.add_colonists(14)
	var out: Array = []
	var last := 0
	var stuck := 0
	for d in days:
		for i in Defs.DAY_TICKS:
			if i % 300 == 0:
				c.stock[R.FOOD] = 150
				c.stock[R.WHEAT] = 0
				c.set_workers(int(b.id), Levels.crew_max(b))
				if c.has_meta("mill"):
					c.set_workers(int(c.get_meta("mill")), 1)
				if c._avail_out_total(b) >= Levels.out_cap(b):
					stuck += 1
			s.step()
		var now := int(c.produced[R.FOOD]) + int(c.produced[R.WHEAT])
		out.append(now - last)
		last = now
	return {"out": out, "stuck": stuck, "b": b, "c": c}

static func mean(out: Array) -> int:   # without the first day, when the farm starts
	var sum := 0
	for i in range(1, out.size()):
		sum += int(out[i])
	return sum / maxi(1, out.size() - 1)
