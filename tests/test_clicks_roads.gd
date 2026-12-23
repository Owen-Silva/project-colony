extends RefCounted
## Lane v030-clicks item 6: a road can be taken up in Build mode as well, and the tip names the right button. Red before:
##   - game/build_mode.gd handle_input's right press always ran main.set_hand(""): the road stayed, the tool was dropped;
##   - main.road_error on a road said "left click removes it"; no left click does.

const Defs = preload("res://sim/defs.gd")
const Contract = preload("res://ui/contract.gd")
const Industry = preload("res://sim/industry.gd")
const Rig = preload("res://tests/clicks_rig.gd")

const VP := Vector2i(1280, 720)
const ROAD_SEED := 77        # a fixed world with clear ground round the hero (tests/test_s3b_hud.gd uses it too)

func _main(t, tag: String):
	var m = Rig.main_at(t, tag, VP)
	m.start_new_game(ROAD_SEED, Defs.Difficulty.CHILL)
	Rig.unlock(m)
	m.sim.colony.stock[Defs.Res.STONE] = maxi(int(m.sim.colony.stock[Defs.Res.STONE]), 50)
	Rig.settle(m)
	return m

## Clear ground a road can go on (main.road_error's rule), `skip` left out.
func _spot(m, skip := Vector2i(-9, -9)) -> Vector2i:
	return Rig.spot_near(m, func(x: int, y: int): return Vector2i(x, y) != skip and Industry.road_ground(m.sim.world, x, y) \
		and m.road_error(Vector2i(x, y)) == "")

func _tip(m, p: Vector2i) -> String:
	m.mouse_override = m.tile_to_screen(p)
	Rig.frames(m, 2)
	return String(m.hud_colony.tip.text).replace("\n", " ")

func _lay_and_take_up(t, m, where: String) -> void:
	var c = m.my_colony()
	m.set_hand(Contract.ROAD)
	Rig.settle(m)
	var p := _spot(m)
	t.check(p.x >= 0, "%s: clear ground for a road" % where)
	if p.x < 0:
		return
	Rig.click_tile(m, p)
	Rig.steps(m, 3)
	t.check(c.is_road(p.x, p.y), "%s: a left click lays the road" % where)
	t.check(m.road_error(p).contains("right click takes it up"), "%s: '%s'" % [where, m.road_error(p)])
	t.check(_tip(m, p).contains("right click takes it up"), "%s: the tip says it: '%s'" % [where, _tip(m, p)])
	var stone: int = c.stock[Defs.Res.STONE]
	Rig.click_tile(m, p, MOUSE_BUTTON_RIGHT)
	t.check(Rig.queued(m, "road_remove").size() == 1, "%s: a right click on it sends one road_remove" % where)
	t.check(m.build_kind == Contract.ROAD, "%s: the road tool stays in hand" % where)
	Rig.steps(m, 3)
	t.check(not c.is_road(p.x, p.y), "%s: the road is gone" % where)
	t.check(int(c.stock[Defs.Res.STONE]) == stone + Defs.ROAD_COST, "%s: its stone is back (%d, was %d)" % [where, c.stock[Defs.Res.STONE], stone])
	Rig.frames(m, 2)
	Rig.click_tile(m, p, MOUSE_BUTTON_RIGHT)
	t.check(m.build_kind == "", "%s: a right click on bare ground puts the tool away" % where)
	t.check(Rig.queued(m, "road_remove").is_empty(), "%s: and removes nothing" % where)

func scene_test_clicks_road_up_in_build_mode(t) -> void:
	var m = _main(t, "roadbuild")
	Rig.build_mode(t, m)
	_lay_and_take_up(t, m, "Build mode")
	t.check(m.build_mode.is_active(), "still in Build mode")
	Rig.done(m)

func scene_test_clicks_road_up_as_the_hero(t) -> void:
	var m = _main(t, "roadhero")
	_lay_and_take_up(t, m, "as the hero")
	Rig.done(m)

## Another building in hand over a road: right click drops it, the road stays.
func scene_test_clicks_other_tools_leave_roads(t) -> void:
	var m = _main(t, "roadother")
	Rig.build_mode(t, m)
	m.set_hand(Contract.ROAD)
	Rig.settle(m)
	var p := _spot(m)
	t.check(p.x >= 0, "clear ground for a road")
	if p.x >= 0:
		Rig.click_tile(m, p)
		Rig.steps(m, 3)
		m.set_hand("shelter")
		Rig.settle(m)
		Rig.click_tile(m, p, MOUSE_BUTTON_RIGHT)
		t.check(m.build_kind == "" and Rig.queued(m, "road_remove").is_empty(), "right click put the shelter away and nothing else")
		Rig.steps(m, 3)
		t.check(m.my_colony().is_road(p.x, p.y), "the road is still there")
	Rig.done(m)
