extends RefCounted
## v0.2.4 wire: placing a level directly (research/building-levels.md 3.9). Commands.place's "lv" goes through
## Levels.place_as (homes L2 -> stone_house, storage L2 -> warehouse with no "lv"; above that the family's 3x3 kind with
## "lv"; other kinds keep their kind), the level's gates are checked like an upgrade's, the lot is 3x3 from L2 and the
## site costs C(L) and work(L). A place with no "lv" (older saves, replays) is L1 exactly as before.

const Defs = preload("res://sim/defs.gd")
const Levels = preload("res://sim/levels.gd")
const Commands = preload("res://sim/commands.gd")
const LS = preload("res://tests/test_levels_sim.gd")

## The building whose top-left is home + (ox, oy), or null.
static func _at(c, h: Vector2i, ox: int, oy: int):
	var id := int(c.world.blocked.get(Defs.tkey(h.x + ox, h.y + oy), 0))
	var b = c.building(id) if id > 0 else null
	if b != null and int(b.x) == posmod(h.x + ox, Defs.WORLD_W) and int(b.y) == h.y + oy:
		return b
	return null

static func _place(s, kind: String, x: int, y: int, lv: int = -1) -> void:
	s.enqueue(Commands.place(s.tick, kind, x, y, lv))
	s.step()

func test_lvplace_place_as(t) -> void:
	t.check(Levels.place_as("house", -1) == ["house", -1], "no lv: the kind as is")
	t.check(Levels.place_as("house", 1) == ["house", -1], "house L1: a house")
	t.check(Levels.place_as("house", 2) == ["stone_house", -1], "house L2: a stone house, no lv (%s)" % str(Levels.place_as("house", 2)))
	t.check(Levels.place_as("house", 4) == ["stone_house", 4], "house L4: stone house lv 4 (%s)" % str(Levels.place_as("house", 4)))
	t.check(Levels.place_as("shelter", 1) == ["house", -1], "shelter L1: a house")
	t.check(Levels.place_as("storage", 2) == ["warehouse", -1], "storage L2: a warehouse")
	t.check(Levels.place_as("storage", 3) == ["warehouse", 3], "storage L3: warehouse lv 3")
	t.check(Levels.place_as("sawmill", 1) == ["sawmill", -1] and Levels.place_as("sawmill", 3) == ["sawmill", 3], "works keep their kind")
	t.check(Levels.place_as("woodcutter", 5).is_empty() and Levels.place_as("storage", 0).is_empty(), "no such level: []")
	t.check(Levels.place_as("road", 2).is_empty(), "a kind with no levels: []")

func test_lvplace_command_places_level(t) -> void:
	var r: Array = LS._arena(7373)
	var s = r[0]
	var c = r[1]
	var h: Vector2i = r[2]
	c.instant_build = false
	# locked: house L3 needs brickmaking
	var why: String = s.placement_error("stone_house", h.x + 12, h.y + 12, 3)
	t.check(why.contains("first") or why.contains("stage"), "L3 locked before brickmaking: '%s'" % why)
	var n0: int = c.buildings.size()
	_place(s, "house", h.x + 12, h.y + 12, 3)
	t.check(c.buildings.size() == n0, "locked level: nothing placed")
	c.tech.unlock_all(true)
	# L1 with no lv: as before (2x2, no lv / cost / bt keys)
	_place(s, "house", h.x + 12, h.y - 14)
	var b1 = _at(c, h, 12, -14)
	t.check(b1 != null and String(b1.kind) == "house" and int(b1.w) == 2 and not b1.has("lv") and not b1.has("cost")
		and not b1.has("bt"), "no lv: a plain 2x2 house (%s)" % (str(b1) if b1 == null else "%s %dx%d" % [b1.kind, int(b1.w), int(b1.h)]))
	# house L2 -> stone house (its own kind, no lv)
	_place(s, "house", h.x + 17, h.y - 2, 2)
	var b2 = _at(c, h, 17, -2)
	t.check(b2 != null and String(b2.kind) == "stone_house" and int(b2.w) == 3 and int(b2.h) == 3 and not b2.has("lv"),
		"house L2 = a 3x3 stone house, no lv")
	# house L3 -> stone_house lv 3, 3x3, C(3) and work(3)
	_place(s, "house", h.x + 12, h.y + 12, 3)
	var b3 = _at(c, h, 12, 12)
	t.check(b3 != null and String(b3.kind) == "stone_house" and int(b3.get("lv", 0)) == 3 and int(b3.w) == 3 and int(b3.h) == 3,
		"house L3 = stone_house lv 3 on 3x3 (%s)" % ("null" if b3 == null else "%s lv %s" % [b3.kind, str(b3.get("lv"))]))
	if b3 != null:
		t.check(Defs.cost_of(b3) == Levels.cost("stone_house", 3), "costs C(3): %s" % str(Defs.cost_of(b3)))
		t.check(Defs.build_of(b3) == Levels.work("stone_house", 3), "build work(3): %d" % Defs.build_of(b3))
		t.check(not b3.done, "a site, not a finished building")
		c.debug_complete(int(b3.id))
		t.check(Levels.lv(b3) == 3 and int(Levels.row(b3).get("beds", 0)) == Levels.beds("stone_house", 3),
			"finished: level 3 with L3 beds (%d)" % int(Levels.row(b3).get("beds", 0)))
		for oy in 3:
			for ox in 3:
				t.check(int(c.world.blocked.get(Defs.tkey(int(b3.x) + ox, int(b3.y) + oy), 0)) == int(b3.id), "3x3 tile %d,%d is its own" % [ox, oy])
	# a level the kind doesn't have: nothing
	var n1: int = c.buildings.size()
	_place(s, "woodcutter", h.x + 16, h.y + 4, 5)
	t.check(c.buildings.size() == n1, "woodcutter L5 (max 4): nothing placed")
	# L4 needs stage 4 (charter / sandbox)
	why = s.placement_error("stone_house", h.x + 16, h.y + 4, 4)
	t.check(why.contains("stage") or why.contains("first"), "L4 waits for its stage: '%s'" % why)

func test_lvplace_overlap_uses_level_size(t) -> void:
	var r: Array = LS._arena(7474)
	var s = r[0]
	var c = r[1]
	var h: Vector2i = r[2]
	c.instant_build = false
	c.tech.unlock_all(true)
	var plain = LS._built(c, h, "house", 14, 12)
	t.check(plain != null, "a house at +14,+12")
	# a 2x2 at +12,+12 clears +14; the 3x3 at L3 overlaps it
	t.check(s.placement_error("house", h.x + 12, h.y + 12) == "", "2x2 house fits beside it")
	t.check(s.placement_error("stone_house", h.x + 12, h.y + 12, 3) == "overlaps a building",
		"3x3 L3 overlaps it: '%s'" % s.placement_error("stone_house", h.x + 12, h.y + 12, 3))

## The hand holds a level (the Build dock's strip sends it): set_hand normalises it through Levels.place_as, the
## ghost's lot is the level's, a dock pick is remembered per kind, and try_place sends "lv" only above the base.
func scene_test_lvplace_main_hand_level(t) -> void:
	var BM = load("res://tests/test_build_mode.gd").new()
	var m = BM._new_main(t)
	m.sim.colony.tech.unlock_all(true)
	m.set_hand("house", true, 4)
	t.check(m.build_kind == "stone_house" and m.build_lv == 4, "house L4 in hand = stone house lv 4 (%s %d)" % [m.build_kind, m.build_lv])
	t.check(m.hand_size() == Vector2i(3, 3), "L4 ghost lot 3x3 (%s)" % str(m.hand_size()))
	m.set_hand("house", true, 2)
	t.check(m.build_kind == "stone_house" and m.build_lv == -1, "house L2 = stone house, no lv (%s %d)" % [m.build_kind, m.build_lv])
	m.set_hand("woodcutter", true, 3)
	m.set_hand("")
	m.set_hand("woodcutter")
	t.check(m.build_kind == "woodcutter" and m.build_lv == 3, "the dock's level stays for the kind (%d)" % m.build_lv)
	t.check(m.hand_size() == Vector2i(3, 3), "woodcutter L3 lot 3x3")
	var h := Vector2i(m.sim.hero_x, m.sim.hero_y)
	var spot := Vector2i(-1, -1)
	for r in range(2, 7):
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if spot.x < 0 and m.my_placement_error("woodcutter", h.x + dx, h.y + dy, 3) == "":
					spot = Vector2i(posmod(h.x + dx, Defs.WORLD_W), h.y + dy)
	t.check(spot.x >= 0, "a free 3x3 spot near the hero")
	if spot.x >= 0:
		m.ghost_tile = spot
		var n0: int = m.sim.pending_count()
		t.check(m.try_place(), "try_place at L3")
		var cmd: Dictionary = m.sim._queue.back() if m.sim.pending_count() > n0 else {}
		t.check(String(cmd.get("kind", "")) == "woodcutter" and int(cmd.get("lv", -1)) == 3, "the place command carries lv 3: %s" % str(cmd))
	m.set_hand("woodcutter", true, -1)
	t.check(m.build_lv == -1 and m.hand_size() == Defs.bdef("woodcutter").size, "back to the base level: its own lot")
	m.queue_free()
