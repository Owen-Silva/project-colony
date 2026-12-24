extends SceneTree
## Lane farm-levels: food a farm grows per day at each level, on open ground with a full crew and real power.
##   godot --headless --path . -s tools/qa/farm_levels.gd -- --lv=3 [--seed=1] [--days=5] [--wheat]
## The farm is raised step by step through Levels.apply_upgrade, as a player's is (sandbox: done at once).
## Prints one line FARM L=.. and one COMPANY line (what the economy counts for a company's farm of that level).

const Defs = preload("res://sim/defs.gd")
const Levels = preload("res://sim/levels.gd")
const Commands = preload("res://sim/commands.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const TB = preload("res://tests/test_bridges.gd")
const R = Defs.Res
const T = Defs.Terrain

func _arg(k: String, d: String) -> String:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--" + k + "="):
			return a.get_slice("=", 1)
	return d

func _put(c, kind: String, x: int, y: int):
	c.sandbox = true
	var id: int = c.place(kind, x, y)
	c.sandbox = false
	if id <= 0:
		print("NOTE %s refused at %d,%d" % [kind, x, y])
		return null
	c.debug_complete(id)
	return c.building(id)

func _init() -> void:
	var lv := int(_arg("lv", "1"))
	var sd := int(_arg("seed", "1"))
	var days := int(_arg("days", "5"))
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
	if _arg("wheat", "") != "" or OS.get_cmdline_user_args().has("--wheat"):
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
	var sum := 0
	for i in range(1, out.size()):
		sum += int(out[i])
	print("FARM L=%d seed=%d lv=%d size=%dx%d crew=%d/%d people=%d fields=%d pw=%d per_day=%s avg_after_day1=%d basket_full=%d/%d wheat=%d cit=%s" % [
		lv, sd, Levels.lv(b), int(b.w), int(b.h), int(b.workers), Levels.crew_max(b), c.agents.size(), b.field.size(), int(b.get("pw", 0)),
		str(out), sum / maxi(1, out.size() - 1), stuck, days * Defs.DAY_TICKS / 300, int(c.produced[R.WHEAT]), str(c.cit_host != null)])
	var si := -1
	for i in DE.SECTORS.size():
		if String(DE.SECTORS[i].get("kind", DE.SECTORS[i].get("name", ""))).to_lower() == "farm":
			si = i
	if si >= 0:
		print("COMPANY L=%d upd=%d jobs=%d mult_bp=%d" % [lv, int(DE.SECTORS[si].get("upd", 0)), int(DE.SECTORS[si].jobs), DE.level_mult_bp(si, lv)])
	quit()
