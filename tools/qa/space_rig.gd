extends RefCounted
## A town of the space age for the screen checks (space_flight_qa.gd, mp_space.gd): a launch pad with a ready rocket, a
## warehouse, houses, 12 more grown colonists and enough of every good (less than the storage holds: a red card would lie over the rocket);
## the hero stands beside the pad.

const Defs = preload("res://sim/defs.gd")
const Rig = preload("res://tests/test_space_pad.gd")
const ShipRig = preload("res://tests/test_space_ship.gd")

## {"pad": the pad's building, "spot": the town's corner}; {} = no room. For player `pid`, with `more` grown colonists.
static func town(s, pid := 0, more := 12) -> Dictionary:
	var was: int = s._acting
	s._enter_player(s.players[pid])
	var out := _build(s, pid, more)
	s._enter_player(s.players[was])
	if not out.is_empty():
		stand(s, pid, out.spot + Vector2i(6, 10))
	return out

static func _build(s, pid: int, more: int) -> Dictionary:
	s.difficulty = Defs.Difficulty.PEACEFUL
	s.colony.difficulty = Defs.Difficulty.PEACEFUL
	s.colony.tech.levels_switch_on()
	s.colony.tech.unlock_all(true)
	for id in ["space_alloys", "rocketry", "space_flight"]:      # a rocket stands on the pad: this town knows how to build one
		s.colony.tech.done[id] = true
	var spot: Vector2i = Rig._spot(s, 14, 12)
	if spot.x < 0:
		return {}
	var pad: Dictionary = Rig._add(s, "launch_pad", spot.x + 4, spot.y + 3)
	Rig._add(s, "warehouse", spot.x + 10, spot.y + 3)
	for i in 3:
		Rig._add(s, "house", spot.x, spot.y + 3 + i * 3)
	ShipRig.new()._grow(s, pid, more)
	for r in Defs.RES_COUNT:
		s.colony.stock[r] = 36
	for r in [Defs.Res.LOGS, Defs.Res.STONE, Defs.Res.PLANKS, Defs.Res.BREAD]:
		s.colony.stock[r] = 130
	pad["rk"] = {"s": 5, "n": 0}
	return {"pad": pad, "spot": spot}

static func stand(s, pid: int, t: Vector2i) -> void:
	var h = s if pid == 0 else s.players[pid].hero
	var x := posmod(t.x, Defs.WORLD_W) * Defs.SUB + Defs.SUB / 2
	var y := t.y * Defs.SUB + Defs.SUB / 2
	if pid == 0:
		h.hero_x = x
		h.hero_y = y
	else:
		h.x = x
		h.y = y
	h.prev_x = x
	h.prev_y = y

static func light(s, night: bool) -> void:
	s.storm_t = 0
	s.storm_next = s.tick + 30 * 3600
	s.day_time = (Defs.NIGHT_START + 30 * 40) if night else (Defs.DAY_TICKS * 3 / 10)
