extends RefCounted
## v0.2.4 wire: placing a level directly (research/building-levels.md 3.9). Commands.place's "lv" goes through
## Levels.place_as (homes L2 -> stone_house, storage L2 -> warehouse with no "lv"; above that the family's 3x3 kind with
## "lv"; other kinds keep their kind), the level's gates are checked like an upgrade's, the lot is 3x3 from L2 and the
## site costs C(L) and work(L). A place with no "lv" (older saves, replays) is L1 exactly as before.

const Defs = preload("res://sim/defs.gd")
const Levels = preload("res://sim/levels.gd")
const Commands = preload("res://sim/commands.gd")
const LS = preload("res://tests/test_levels_sim.gd")
const Sandbox = preload("res://sim/sandbox.gd")
const Contract = preload("res://ui/contract.gd")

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
	# L4 needs stage 4: the town charter (or a sandbox)
	why = s.placement_error("stone_house", h.x + 16, h.y + 4, 4)
	t.check(why.contains("charter"), "L4 waits for the town charter: '%s'" % why)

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

## Placing at level 7 obeys the rule the upgrade obeys: a factory or farm only inside a tower district, a home anywhere.
func test_lvplace_level_7_needs_a_district(t) -> void:
	var r: Array = LS._arena(7575)
	var s = r[0]
	var c = r[1]
	var h: Vector2i = r[2]
	c.instant_build = false
	c.tech.sandbox = true
	c.tech.unlock_all(true)
	t.check(s.placement_error("mill", h.x + 12, h.y + 12, 7) == Levels.NO_DISTRICT, "no economy yet: nothing is painted")
	var why := Sandbox.charter(s)
	t.check(why == "", "chartered (%s)" % why)
	if c.econ == null:
		return
	var at := h + Vector2i(12, 12)
	for kind in ["mill", "steel_mill"]:
		var z: Vector2i = Levels.size(kind, 7)
		c.econ.zoning.reset()
		t.check(s.placement_error(kind, at.x, at.y, 7) == Levels.NO_DISTRICT, "%s L7 outside: '%s'" % [kind, s.placement_error(kind, at.x, at.y, 7)])
		t.check(s.placement_error(kind, at.x, at.y, 6) != Levels.NO_DISTRICT, "%s L6 is not held back by it" % kind)
		var n: int = c.buildings.size()
		_place(s, kind, at.x, at.y, 7)
		t.check(c.buildings.size() == n, "%s L7 outside: nothing placed" % kind)
		c.econ.zoning.paint_district(at.x, at.y, at.x + z.x - 1, at.y + z.y - 1, true)
		t.check(s.placement_error(kind, at.x, at.y, 7) == "", "%s L7 inside: '%s'" % [kind, s.placement_error(kind, at.x, at.y, 7)])
	c.econ.zoning.reset()
	t.check(s.placement_error("stone_house", at.x, at.y, 7) == "", "a home L7 anywhere: '%s'" % s.placement_error("stone_house", at.x, at.y, 7))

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
	# v024-simp 6a: the world map's placement ghost draws the held level's lot too (it drew the L1 2x2)
	m.map_view.ghost = ["woodcutter", Vector2i(10, 10), true]
	t.check(m.map_view.ghost_size() == Vector2i(3, 3), "map ghost at L3: 3x3 (%s)" % str(m.map_view.ghost_size()))
	m.set_hand("house", true, 3)                          # a home at L3 (brickmaking): the stone house with lv 3
	var h: Vector2i = m.sim.hero_tile()                  # tiles (hero_x / hero_y are sub-tile units)
	var spot := Vector2i(-1, -1)
	var why := ""
	for r in range(2, 16):
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if spot.x >= 0:
					continue
				var e: String = m.my_placement_error(m.build_kind, h.x + dx, h.y + dy, m.build_lv)
				if e == "":
					spot = Vector2i(posmod(h.x + dx, Defs.WORLD_W), h.y + dy)
				elif why == "":
					why = e
	t.check(spot.x >= 0, "a free 3x3 spot near the hero (first error: %s)" % why)
	if spot.x >= 0:
		m.ghost_tile = spot
		var n0: int = m.sim.pending_count()
		t.check(m.try_place(), "try_place at L3")
		var cmd: Dictionary = m.sim._queue.back() if m.sim.pending_count() > n0 else {}
		t.check(String(cmd.get("kind", "")) == "stone_house" and int(cmd.get("lv", -1)) == 3, "the place command carries lv 3: %s" % str(cmd))
	m.set_hand("woodcutter", true, -1)
	t.check(m.build_lv == -1 and m.hand_size() == Defs.bdef("woodcutter").size, "back to the base level: its own lot")
	m.map_view.ghost = ["woodcutter", Vector2i(10, 10), true]
	t.check(m.map_view.ghost_size() == Vector2i(Defs.bdef("woodcutter").size), "map ghost at the base level: its own lot")
	m.map_view.ghost = []
	m.queue_free()

## v0.2.4 wire, view hooks: in command mode U and the "Cut-away U" button toggle the tall fade's cut-away (one
## toggle per press: tall_fade no longer has its own key), the button sinks with it, and the selected colonists
## become fade points (fade.extra, canvas px Vector4) every frame.
func scene_test_lvplace_cut_key_and_selection_fade(t) -> void:
	var BM = load("res://tests/test_build_mode.gd").new()
	var m = BM._new_main(t)
	var f = m.colony_view.levels_view.fade
	var k := InputEventKey.new()
	k.pressed = true
	k.keycode = KEY_U
	k.physical_keycode = KEY_U
	t.check(not f.cut_on and not m.command.handle_key(k), "U does nothing outside command mode")
	m.command.enter()
	t.check(m.command.handle_key(k) and f.cut_on, "U in command mode: cut-away on")
	var b: Button = m.command.buttons.get("cut")
	t.check(b != null and b.button_pressed, "the Cut-away button sinks while it is on")
	t.check(String(m.command.HINT_IDLE).find("U: cut-away") >= 0, "the command-mode controls list names U")
	t.check(m.command.handle_key(k) and not f.cut_on and not b.button_pressed, "U again: off, button up")
	if b != null:
		b.pressed.emit()
	t.check(f.cut_on, "the button toggles it too")
	if b != null:
		b.pressed.emit()
	t.check(not f.cut_on, "and back off")
	var col = m.my_colony()
	var a = null
	for x in col.agents:
		if not x.inside:
			a = x
			break
	t.check(a != null, "a colonist outside")
	if a != null:
		m.selection.selected[a.id] = true
		m._process(0.016)
		t.check(f.extra.size() == 1, "one selected colonist = one fade point: %d" % f.extra.size())
		if f.extra.size() == 1:
			var p: Vector2 = m.colony_view.to_global(m.colony_view._lerp_pos(a))
			var v: Vector4 = f.extra[0]
			t.check(absf(v.x - p.x) < 0.01 and absf(v.y - p.y) < 0.01 and v.z > 0.0 and v.w > 0.0, "at the colonist's feet: %s vs %s" % [str(v), str(p)])
		m.selection.selected.clear()
		m._process(0.016)
		t.check(f.extra.is_empty(), "nothing selected: no extra points")
	m.command.leave(true)
	m.queue_free()

## lv-port-2: a building that did not change is one check a frame (colony_view.gd _update_building). Every change that
## matters still shows on the very next frame: a new level, an upgrade starting, ending or cancelled, a moved origin.
func scene_test_lvplace_unchanged_buildings_are_skipped(t) -> void:
	var BM = load("res://tests/test_build_mode.gd").new()
	var m = BM._new_main(t)
	var cv = m.colony_view
	var b = null
	for x in m.my_colony().buildings:
		if x.done and String(x.kind) == "house":
			b = x
	if b == null:
		b = {"id": 990001, "kind": "house", "done": true, "x": m.my_colony().home.x + 4, "y": m.my_colony().home.y + 4, "w": 2, "h": 2}
		m.my_colony().buildings.append(b)
	cv.update_sprites(0.0)
	cv.levels_view.flush()
	cv.update_sprites(0.0)
	cv.update_sprites(0.0)
	var e: Dictionary = cv._bld[b.id]
	t.check(e.s != null and not e.live and e.fg == cv._foot_gen, "a plain house is settled")
	var foot: Vector2 = e.s.position
	e.s.position = foot + Vector2(1, 0)          # only a skipped building keeps this
	cv.update_sprites(0.0)
	t.check(e.s.position == foot + Vector2(1, 0), "unchanged: nothing is worked out again")
	cv.origin += Vector2(320, -64)
	cv.update_sprites(0.0)
	t.check(e.s.position == cv._building_foot(b) and e.s.position != foot, "the origin moved: the house moved with it")
	cv.origin -= Vector2(320, -64)
	cv.cam_ux += 300.0
	var gen: int = cv._foot_gen
	cv.update_sprites(0.0)
	t.check(cv._foot_gen == gen + 1 and e.s.position == cv._building_foot(b), "the camera went a long way: placed again")
	cv.cam_ux -= 300.0
	b["up"] = 2
	cv.update_sprites(0.0)
	t.check(cv._bld[b.id].live, "an upgrade starts: looked at every frame")
	b.erase("up")
	cv.update_sprites(0.0)
	t.check(cv._bld[b.id].sc == null, "it is cancelled: the scaffold goes")
	cv.update_sprites(0.0)
	t.check(not cv._bld[b.id].live, "and the house is settled again")
	b.kind = "stone_house"
	b["lv"] = 4
	cv.update_sprites(0.0)
	cv.levels_view.flush()
	cv.update_sprites(0.0)
	cv.update_sprites(0.0)
	e = cv._bld[b.id]
	t.check(int(e.lk) == 4 and String(e.key).begins_with("lv/") and not e.live, "a new level shows: %s lk %d" % [e.key, int(e.lk)])
	b["lv"] = 5
	cv.update_sprites(0.0)
	t.check(int(cv._bld[b.id].lk) == 5, "and the next one")
	m.queue_free()

## Lane small-8: a building held at a level is named as that level, with its cost, on the bar's line, on the off-hand
## slot and in the tip after placing (all three said "Coal generator" for a Fusion reactor). Level 1 as it always was.
func scene_test_lvplace_the_hands_level_is_named(t) -> void:
	var m = load("res://tests/test_build_mode.gd").new()._new_main(t)
	m.sim.colony.tech.unlock_all(true)
	var said := func() -> String: return m.hud_colony.tip.text.replace("\n", " ")   # (the tip breaks a long line)
	for row: Array in [["coal_generator", 1, "Coal generator"], ["coal_generator", 6, "Solar tower (L6)"],
			["coal_generator", 7, "Fusion reactor (L7)"], ["house", 1, "House"], ["house", 4, "Apartment block (L4)"]]:
		m.set_hand("")
		m._placed_kind = ""                                  # (nothing placed in this round yet)
		m.recent = []
		m.set_hand(row[0], true, row[1])
		var cost: String = Contract.cost_text(Defs.bdef(row[0]).cost if row[1] == 1 else Levels.cost(row[0], row[1]))
		var line := "%s   (%s)" % [row[2], cost]
		if row[1] == 1:
			t.check(row[2] == Contract.entry(row[0]).name, "level 1's name is %s" % Contract.entry(row[0]).name)
		t.check(m.menu_bar.item_name.text == line, "the line says '%s', not '%s'" % [m.menu_bar.item_name.text, line])
		m.map_view.visible = false
		var at := Vector2(640, 300)
		m._update_ghost_at(at)
		t.check(said.call().begins_with("%s: %s" % [row[2], cost]), "before placing: '%s'" % m.hud_colony.tip.text)
		m._placed_kind = m.build_kind                       # just placed here: the spot is taken by it
		m._placed_tile = m.ghost_tile
		var w = m.sim.world
		for dy in 5:
			for dx in 5:
				w.set_tile(posmod(m.ghost_tile.x + dx, Defs.WORLD_W), m.ghost_tile.y + dy, Defs.Terrain.WATER)
		m._update_ghost_at(at)
		t.check(said.call() == "Placed %s. Move to place another." % row[2], "after placing: '%s'" % m.hud_colony.tip.text)
		m.stow_hand()
		t.check(m.menu_bar._recent_slots[0].tooltip_text.begins_with("Off-hand: %s\n%s\n" % [row[2], cost]), "off-hand: '%s'" % m.menu_bar._recent_slots[0].tooltip_text)
	m.set_hand("coal_generator", true, 7)                  # the same kind, another level: the line follows
	m.set_hand("coal_generator", true, -1)
	t.check(m.menu_bar.item_name.text.begins_with("Coal generator   ("), "back to level 1: '%s'" % m.menu_bar.item_name.text)
	m.queue_free()
