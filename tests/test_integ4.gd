extends RefCounted
## Lane integ4 (s3b + menubar onto main, plus glue from other lanes): cart pushers walk, heavy loads draw no
## icon, children's small shadow, roads refuse ground with something on it (bush, boulder, tree, stump, crop),
## the building panel's singular counts, the Families card on the People screen, the menu name flash.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Commands = preload("res://sim/commands.gd")
const Industry = preload("res://sim/industry.gd")
const ColonyView = preload("res://game/colony_view.gd")
const GroundItems = preload("res://game/ground_items_layer.gd")
const ColonyHud = preload("res://ui/colony_hud.gd")
const Overview = preload("res://ui/overview.gd")
const MapView = preload("res://game/map_view.gd")
const R = Defs.Res

func test_cart_pushers_walk_carriers_carry(t) -> void:
	var cart := {"carry": R.LOGS, "task": {"k": "haul", "cart": true}}
	var arms := {"carry": R.LOGS, "task": {"k": "haul"}}
	var empty := {"carry": -1, "task": {"k": "haul", "cart": true}}
	t.check(ColonyView.colonist_anim(cart, true) == "walk", "cart pusher: %s" % ColonyView.colonist_anim(cart, true))
	t.check(ColonyView.colonist_anim(arms, true) == "carry", "load in arms: %s" % ColonyView.colonist_anim(arms, true))
	t.check(ColonyView.colonist_anim(empty, true) == "walk", "empty hands walk")

func test_heavy_loads_match_the_pile_layer(t) -> void:
	var a: Array = ColonyView.HEAVY_LOADS.duplicate()
	var b: Array = GroundItems.HEAVY.duplicate()
	a.sort()
	b.sort()
	t.check(a == b, "colony_view HEAVY_LOADS %s != ground_items_layer HEAVY %s" % [a, b])

func test_roads_refuse_covered_ground(t) -> void:
	var s = Sim.new()
	s.new_game(1)
	s.step()
	s.enqueue(Commands.cheat(s.tick, "unlock_tech", ["roads"]))
	s.step()
	var c = s.colony
	c.deposit(R.STONE, 200)
	var found := {}
	for r in range(2, Defs.COLONY_RADIUS - 1):
		for dx in range(-r, r + 1):
			for dy in [-r, r]:
				var x := posmod(c.home.x + dx, Defs.WORLD_W)
				var y: int = c.home.y + dy
				var tt: int = s.world.tile(x, y)
				if Industry.ROAD_COVER.has(tt) and not found.has(tt) and s.world.passable(x, y) \
						and not s.world.blocked.has(Defs.tkey(x, y)):
					found[tt] = Vector2i(x, y)
	t.check(not found.is_empty(), "no bush / boulder / tree near home on seed 1")
	for tt in found:
		var p: Vector2i = found[tt]
		var why := Industry.road(c, p.x, p.y, p.x, p.y)
		t.check(why.begins_with("clear the ") and not c.is_road(p.x, p.y), "terrain %d: road laid (%s)" % [tt, why])
		t.check(not Industry.road_ground(s.world, p.x, p.y), "road_ground on terrain %d" % tt)

func test_panel_counts_singular(t) -> void:
	t.check(ColonyHud._nres(1, R.PARTS) == "1 part", ColonyHud._nres(1, R.PARTS))
	t.check(ColonyHud._nres(3, R.PARTS) == "3 parts", ColonyHud._nres(3, R.PARTS))
	t.check(ColonyHud._nres(1, R.LOGS) == "1 log", ColonyHud._nres(1, R.LOGS))
	t.check(ColonyHud._nres(1, R.STONE) == "1 stone", ColonyHud._nres(1, R.STONE))

func test_people_screen_has_families_card(t) -> void:
	var o = Overview.new()
	t.check(o.find_child("FamiliesPanel", true, false) != null, "no Families card in the overview")
	o.free()

func test_map_hero_mark_floor(t) -> void:
	t.check(MapView.HERO_MIN_PX >= 9.0 and MapView.HERO_HALO_PX > 0.0, "hero mark floor %.1f" % MapView.HERO_MIN_PX)

func scene_test_children_small_shadow_and_menu_name_flash(t) -> void:
	var m = t._new_main()
	# A pressed menu flashes its name over its slot.
	var i: int = m.menus.slot_of("map")
	m.press_menu(i)
	t.check(m.menu_bar.hint_box.visible and "Map" in m.menu_bar.hint_label.text, "menu name flash: '%s'" % m.menu_bar.hint_label.text)
	m.press_menu(i)
	# A child's ground shadow is smaller than an adult's.
	var a: Dictionary = m.sim.colony.agents[0]
	a["ls"] = 1
	m.colony_view._update_agent(a)
	var sh = m.colony_view._ags[a.id].sh
	t.check(sh.scale.x < 0.9, "child shadow scale %.2f" % sh.scale.x)
	a["ls"] = 0
	m.colony_view._update_agent(a)
	t.check(is_equal_approx(sh.scale.x, 1.0), "adult shadow scale %.2f" % sh.scale.x)
	m.queue_free()

func scene_test_menu_slot_2_is_command_mode(t) -> void:
	var m = t._new_main()
	var i: int = m.menus.slot_of("command")
	t.check(i == 1 and m.menus.is_unlocked(i), "slot 2 = command, unlocked (slot %d)" % i)
	m.press_menu(i)
	t.check(m.command.is_active() and m.menus.open_slot() == i, "2 did not enter command mode")
	m.press_menu(i)
	t.check(not m.command.is_active(), "2 again did not leave command mode")
	var v := InputEventKey.new()
	v.physical_keycode = KEY_V
	v.pressed = true
	m._screen_key(v)
	t.check(m.command.is_active() and m.menus.open_slot() == i, "V did not enter command mode (slot 2 lit)")
	m.press_menu(m.menus.slot_of("tech"))
	t.check(not m.command.is_active(), "opening Tech (5) left command mode on")
	m.press_menu(m.menus.slot_of("tech"))
	m.queue_free()

## Water on every tile round b: the red line is only for a building nobody can walk to (lane closed-off).
static func _water(s, b: Dictionary) -> void:
	for y in range(int(b.y) - 1, int(b.y) + int(b.h) + 1):
		for x in range(int(b.x) - 1, int(b.x) + int(b.w) + 1):
			if x < int(b.x) or x >= int(b.x) + int(b.w) or y < int(b.y) or y >= int(b.y) + int(b.h):
				s.world.set_tile(x, y, Defs.Terrain.WATER)

func test_panel_red_line_when_unreachable(t) -> void:
	var s = Sim.new()
	s.new_game(1)
	s.step()
	var c = s.colony
	var q: Dictionary = c._new_building("quarry", c.home.x + 6, c.home.y + 6)
	q.done = true
	t.check(ColonyHud.alert_line(s, q) == "", "reachable quarry has a red line: '%s'" % ColonyHud.alert_line(s, q))
	q["unreach"] = s.tick + 10
	_water(s, q)
	t.check(ColonyHud.alert_line(s, q) == "Workers can't reach anything to gather", "quarry: '%s'" % ColonyHud.alert_line(s, q))
	q.done = false
	t.check(ColonyHud.alert_line(s, q) == "Builders can't reach this site\n" + ColonyHud.UNREACH_STEP, "site: '%s'" % ColonyHud.alert_line(s, q))
	var st: Dictionary = c._new_building("storage", c.home.x + 14, c.home.y + 6)
	st.done = true
	st["unreach"] = s.tick + 10
	t.check(ColonyHud.no_walk_route_line(c, st) == "", "land-joined storage got a no-route line")
	_water(s, st)
	t.check(ColonyHud.alert_line(s, st) == "Workers can't reach this building\n" + ColonyHud.UNREACH_STEP, "storage: '%s'" % ColonyHud.alert_line(s, st))

## polish2 item 5: when the sim's own reach test (Colony._cut_off) says no walk joins the crate to the building,
## the red line says why and what to do; the same building on joined ground says nothing (closed-off: the mark is old).
func test_panel_red_line_says_no_walking_route(t) -> void:
	var s = Sim.new()
	s.new_game(1)
	s.step()
	var c = s.colony
	var st: Dictionary = c._new_building("storage", c.home.x + 9, c.home.y + 6)
	st.done = true
	st["unreach"] = s.tick + 10
	t.check(not c._cut_off(int(st.x), int(st.y), Vector2i(int(st.w), int(st.h))), "storage near home starts cut off")
	t.check(ColonyHud.alert_line(s, st) == "", "joined: '%s'" % ColonyHud.alert_line(s, st))
	# Ring the storage with water (sim terrain): now no walk joins it to the crate.
	for y in range(int(st.y) - 2, int(st.y) + int(st.h) + 2):
		for x in range(int(st.x) - 2, int(st.x) + int(st.w) + 2):
			var inside: bool = x >= int(st.x) and x < int(st.x) + int(st.w) and y >= int(st.y) and y < int(st.y) + int(st.h)
			if not inside:
				s.world.set_tile(x, y, Defs.Terrain.WATER)
	# The pocket of ground left inside the moat must be walkable for the ring test to read it: keep one ring of dirt.
	for y in range(int(st.y) - 1, int(st.y) + int(st.h) + 1):
		for x in range(int(st.x) - 1, int(st.x) + int(st.w) + 1):
			var inside2: bool = x >= int(st.x) and x < int(st.x) + int(st.w) and y >= int(st.y) and y < int(st.y) + int(st.h)
			if not inside2:
				s.world.set_tile(x, y, Defs.Terrain.DIRT)
	c._reach_memo.clear()
	t.check(c._cut_off(int(st.x), int(st.y), Vector2i(int(st.w), int(st.h))), "moated storage is not cut off (sim)")
	# A home-side building: placement refuses a site with no walk, so no why (it kept the 1280 panel short enough to
	# sit under the minimap); fs-final: one short next-step line instead.
	var al := ColonyHud.alert_line(s, st)
	t.check(al == "Workers can't reach this building\nClear a path or build a bridge to it.", "moated home-side: '%s'" % al)
	# The same moated spot as an outpost (a claim: outposts rule 2 accepts coastal ones with no land route): the why.
	st.kind = "outpost"
	al = ColonyHud.alert_line(s, st)
	t.check(al == "Workers can't reach this building\nCrews can't get here: place a dock at home, on water that reaches this coast.", "moated outpost: '%s'" % al)
	st.done = false
	al = ColonyHud.alert_line(s, st)
	t.check(al.begins_with("Builders can't reach this site\nCrews can't get here"), "moated outpost site: '%s'" % al)
	st["unreach"] = 0
	t.check(ColonyHud.alert_line(s, st) == "", "no unreach flag, still a red line: '%s'" % ColonyHud.alert_line(s, st))

func scene_test_panel_shows_the_red_line(t) -> void:
	var m = t._new_main()
	var c = m.sim.colony
	var b: Dictionary = c.buildings[0] if c.buildings is Array else c.buildings.values()[0]
	b["unreach"] = m.sim.tick + 100000
	m.hud_colony.show_building(m.sim, int(b.id))
	var al = m.hud_colony.panel.find_child("UnreachableLine", true, false)
	t.check(al != null and al.visible and "can't reach" in al.text, "panel red line: %s" % (al.text if al != null else "missing"))
	b.erase("unreach")
	m.hud_colony.show_building(m.sim, int(b.id))
	t.check(al != null and not al.visible, "red line stayed after the path came back")
	m.queue_free()
