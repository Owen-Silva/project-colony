extends RefCounted
## Lane tower2: the player's side of the tower district: when the tool and the panel button show, what a drag and the
## eraser send, and the tint's shape. The input helpers are test_command_mode.gd's own.

const Defs = preload("res://sim/defs.gd")
const CM = preload("res://tests/test_command_mode.gd")
const Wire = preload("res://tests/test_army_wire.gd")
const Town = preload("res://tests/test_tower_district.gd")
const DistrictLayer = preload("res://game/district_layer.gd")
const AreaStyle = preload("res://game/area_style.gd")
const LevelsPanel = preload("res://ui/levels_panel.gd")
const Levels = preload("res://sim/levels.gd")
const MeView = preload("res://game/me_view.gd")
const Sandbox = preload("res://sim/sandbox.gd")
const Sim = preload("res://sim/sim.gd")
const DT := 1.0 / 60.0

var h := CM.new()

func _paint(c, r: Rect2i, on := true) -> String:
	return c.econ.zoning.paint_district(r.position.x, r.position.y, r.end.x - 1, r.end.y - 1, on)

## Every technology with every stage open, as in a sandbox world: level 6 and 7 belong to stages 6 and 8, which a normal
## world does not open yet (Tech.STAGE_OPEN_MAX).
func _all_tech(c) -> void:
	c.tech.sandbox = true
	c.tech.unlock_all(true)

# --- Show / hide ------------------------------------------------------------------------------------------

func test_district_tool_open_rule(t) -> void:
	var c = Town.new()._town()
	t.check(DistrictLayer.open_for(c), "charter + level 6: the tool is there")
	c.tech.done.erase("skyscrapers")
	t.check(not DistrictLayer.open_for(c), "level 6 not researched: no tool")
	c.tech.done["skyscrapers"] = true
	c.econ._chartered = false
	t.check(not DistrictLayer.open_for(c), "no charter: no tool")
	c.econ = null
	t.check(not DistrictLayer.open_for(c), "no economy at all: no tool")
	t.check(not DistrictLayer.open_for(null), "no colony: no tool")
	t.check(DistrictLayer.tiles_of(c).is_empty() and DistrictLayer.tiles_of(null).is_empty(), "and nothing painted")

func _mill(c) -> Dictionary:
	return {"id": 99999, "kind": "mill", "lv": 6, "x": c.home.x, "y": c.home.y, "w": 3, "h": 3, "done": true}

func test_district_panel_button_rule(t) -> void:
	var s = Sim.new()                 # a real colony: a company building's panel also reads the stock and the ground
	s.new_game(4242)
	var c = s.colony
	_all_tech(c)
	var why := Sandbox.charter(s)
	t.check(why == "", "chartered (%s)" % why)
	for own: String in ["own", "eo"]:
		var b := _mill(c)
		b[own] = 1
		var st := LevelsPanel.state(c, b)
		var all := "\n".join(st.lines) + "\n" + String(st.why)
		t.check(st.paint and all.contains(("Held back: " if own == "own" else "Can't upgrade: ") + Levels.NO_DISTRICT)
			and all.count(Levels.NO_DISTRICT) == 1, "%s: held back by the district, said once, so the button is there (%s)" % [own, st])
		c.tech.done.erase("arcologies")
		t.check(not LevelsPanel.state(c, b).paint, "%s: level 7 not researched is another reason: no button" % own)
		c.tech.done["arcologies"] = true
		c.econ._chartered = false
		t.check(not LevelsPanel.state(c, b).paint, "%s: no charter: no button" % own)
		c.econ._chartered = true
		_paint(c, Rect2i(c.home + Vector2i(1, 1), Vector2i(1, 1)))
		t.check(not LevelsPanel.state(c, b).paint, "%s: inside a district: no button" % own)
		_paint(c, Rect2i(c.home + Vector2i(1, 1), Vector2i(1, 1)), false)
		b.lv = 5
		t.check(not LevelsPanel.state(c, b).paint, "%s: level 5 is not held back by it" % own)
	var pub: Dictionary = LevelsPanel.state(c, _mill(c))         # the town's own factory: the same rule, the same button
	t.check(pub.paint and String(pub.why) == "Can't upgrade: " + Levels.NO_DISTRICT, "a public mill is refused with a way out (%s)" % pub)
	var said := "\n".join(pub.lines)
	t.check(not said.contains("tower district") and not said.contains("all ready"), "said once, in red, and never all ready: %s" % str(pub.lines))
	var plant := _mill(c)
	plant.kind = "coal_generator"
	pub = LevelsPanel.state(c, plant)
	t.check(not pub.paint and String(pub.why) == "", "a public power plant needs no district (%s)" % pub)

## No "all ready" above a button that warns about power.
func test_power_warning_is_not_all_ready(t) -> void:
	var s = Sim.new()
	s.new_game(4243)
	var c = s.colony
	_all_tech(c)
	Sandbox.charter(s)
	var b := _mill(c)
	_paint(c, Rect2i(c.home + Vector2i(1, 1), Vector2i(1, 1)))
	var cost: Array = Levels.step_cost("mill", 7)
	for q in cost.size():
		c.stock[q] = maxi(int(c.stock[q]), int(cost[q]))
	var add: int = Levels.power_use("mill", 7) - Levels.power_use("mill", 6)
	var st: Dictionary = LevelsPanel.state(c, b)
	var needs := "\n".join(st.lines.filter(func(l) -> bool: return String(l).begins_with("What it needs:")))
	t.check(String(st.why) == "" and String(st.warn).begins_with("Power: "), "allowed, with a power warning (%s)" % st)
	t.check(needs.contains("%s Power (%d more)" % [LevelsPanel.CROSS, add]) and not needs.contains("all ready"), "the list says so too: %s" % needs)
	t.check(needs.contains(LevelsPanel.TICK + " Inside a tower district"), "inside the district: %s" % needs)

# --- The tint's shape -------------------------------------------------------------------------------------

func _cells(sh: Dictionary) -> Dictionary:
	var out := {}
	for r: Rect2 in sh.rects:
		for y in range(int(r.position.y), int(r.end.y)):
			for x in range(int(r.position.x), int(r.end.x)):
				var k := Defs.tkey(int(sh.at.x) + x, int(sh.at.y) + y)
				out[k] = int(out.get(k, 0)) + 1
	return out

func _edge_len(sh: Dictionary) -> int:
	var n := 0.0
	for i in range(0, sh.edges.size(), 2):
		n += sh.edges[i].distance_to(sh.edges[i + 1])
	return roundi(n)

func test_district_shape_covers_the_tiles_once(t) -> void:
	t.check(DistrictLayer.shape({}).is_empty(), "nothing painted: no shape")
	var rng := RandomNumberGenerator.new()
	rng.seed = 5
	var cases: Array = [{}, {}, {}]
	for y in 6:                                            # a box across the seam
		for x in 9:
			cases[0][Defs.tkey(Defs.WORLD_W - 4 + x, 50 + y)] = 1
	for i in 260:                                          # scattered tiles
		cases[1][Defs.tkey(300 + rng.randi_range(0, 23), 80 + rng.randi_range(0, 17))] = 1
	for y in 10:                                           # a ring with a hole, and one tile far off
		for x in 10:
			if x < 3 or x > 6 or y < 3 or y > 6:
				cases[2][Defs.tkey(x + 40, y + 40)] = 1
	cases[2][Defs.tkey(70, 90)] = 1
	for i in cases.size():
		var d: Dictionary = cases[i]
		var sh := DistrictLayer.shape(d)
		var got := _cells(sh)
		var once: bool = got.values().all(func(n): return n == 1)
		t.check(got.size() == d.size() and d.keys().all(func(k): return got.has(k)) and once, "case %d: every tile once (%d of %d)" % [i, got.size(), d.size()])
		var edge := 0
		for k in d:
			var p := Defs.key_tile(int(k))
			for s: Vector2i in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
				edge += 0 if d.has(Defs.tkey(p.x + s.x, p.y + s.y)) else 1
		t.check(_edge_len(sh) == edge, "case %d: the line is as long as the border (%d, %d)" % [i, _edge_len(sh), edge])
	t.check(DistrictLayer.shape(cases[0]).rects.size() == 1, "a box is one rectangle, also over the seam")
	t.check(DistrictLayer.count_in(cases[0], Defs.WORLD_W - 4, 50, 9, 6) == 54, "counted over the seam")

# --- In the game ------------------------------------------------------------------------------------------

## A real main whose colony has the charter and every technology.
func _open_main(t):
	var m = h._new_main(t)
	_all_tech(m.sim.colony)
	var why := Sandbox.charter(m.sim)
	t.check(why == "", "chartered (%s)" % why)
	return m

## Frames for main and the tint (the tree does not run between a scene test's lines).
func _tint_frames(m, n: int) -> void:
	h._frames(m, n)
	for i in n:
		if m.command.district.is_processing():
			m.command.district._process(DT)

func _drag(m, a: Vector2, b: Vector2) -> void:
	h._press(m, MOUSE_BUTTON_LEFT, a)
	m.mouse_override = b
	h._frames(m, 1)
	h._release(m, MOUSE_BUTTON_LEFT, b)

func scene_test_district_tool_shows_only_when_open(t) -> void:
	var m = h._new_main(t)
	h._enter(m)
	var b: Button = m.command.buttons[AreaStyle.DISTRICT]
	t.check(not b.visible and not m.command._district_bar.visible, "a new town: no button")
	t.check(not m.command.district._on, "no tint layer is on")
	h._tap(m, KEY_J)
	t.check(m.command.tool == "", "and J does nothing")
	_all_tech(m.sim.colony)
	h._frames(m, 40)
	t.check(not b.visible, "level 6 without a charter: still no button")
	var why := Sandbox.charter(m.sim)
	t.check(why == "", "chartered (%s)" % why)
	h._frames(m, 40)
	t.check(b.visible and m.command._district_bar.visible, "charter + level 6: the button shows while the mode is on")
	t.check(not m.command.district.is_processing(), "the tint does nothing until the tool is held")
	h._tap(m, KEY_J)
	t.check(m.command.tool == AreaStyle.DISTRICT and b.button_pressed, "J picks the tool")
	t.check(m.command.district.is_processing() and m.command.district.rebuilds == 0, "the tint is up; nothing painted, nothing built")
	h._tap(m, KEY_J)
	t.check(m.command.tool == "" and not m.command.district.is_processing(), "J again puts it away")
	b.pressed.emit()
	t.check(m.command.tool == AreaStyle.DISTRICT, "the button picks it too")
	m.sim.colony.tech.done.erase("skyscrapers")
	h._frames(m, 40)
	t.check(m.command.tool == "" and not b.visible, "locked again: the tool is put away and the button is gone")
	h._frames(m, 2)
	t.check(m.army_overlay == null or m.army_overlay.district == null, "a town that never painted has no map layer")
	m.queue_free()

func scene_test_district_paint_and_erase(t) -> void:
	var m = _open_main(t)
	h._enter(m)
	h._tap(m, KEY_J)
	var d: Dictionary = DistrictLayer.tiles_of(m.sim.colony)
	var a: Vector2i = m.screen_to_tile(Vector2(8, 10))
	var b: Vector2i = m.screen_to_tile(Vector2(56, 50))
	var w: int = b.x - a.x + 1
	var n_y: int = b.y - a.y + 1
	t.check(m.command.district_tag([a.x, a.y, w, n_y]) == "%d of 4,096 tiles" % (w * n_y), m.command.district_tag([a.x, a.y, w, n_y]))
	t.check(m.command.district_tag([a.x, a.y, 64, 64]) == "4,096 of 4,096 tiles", "the cap itself fits")
	_drag(m, Vector2(56, 50), Vector2(8, 10))                 # backwards: the same box
	var q := h._queued(m, "econ_district_paint")
	t.check(q.size() == 1 and bool(q[0].on), "one paint command (%s)" % [q])
	m.sim.step()
	m.sim.step()
	t.check(d.size() == w * n_y and d.has(Defs.tkey(a.x, a.y)) and d.has(Defs.tkey(b.x, b.y)), "the dragged box is painted (%d of %d)" % [d.size(), w * n_y])
	t.check(m.command.district_tag([a.x, a.y, w, n_y]) == "%d of 4,096 tiles" % (w * n_y), "painted tiles do not count twice")
	t.check(m.command.district_tag([a.x + w, a.y, 64, 64]).ends_with(": too many"), "over the cap is said before the drag ends")
	_tint_frames(m, 12)
	var built: int = m.command.district.rebuilds
	t.check(built == 1, "the tint was built once (%d)" % built)
	_tint_frames(m, 60)
	t.check(m.command.district.rebuilds == built, "and not again while nothing changes")
	h._tap(m, KEY_C)
	t.check(m.command.district.is_processing(), "the eraser shows the tint as well")
	_drag(m, Vector2(24, 26), Vector2(24, 26))                # a click: one tile
	m.sim.step()
	m.sim.step()
	var one: Vector2i = m.screen_to_tile(Vector2(24, 26))
	t.check(d.size() == w * n_y - 1 and not d.has(Defs.tkey(one.x, one.y)), "a click erases the tile under the cursor (%d)" % d.size())
	_drag(m, Vector2(2, 2), Vector2(60, 60))
	m.sim.step()
	m.sim.step()
	t.check(d.is_empty(), "a drag erases every tile in the box (%d left)" % d.size())
	var n: int = h._queued(m, "econ_district_paint").size()
	_drag(m, Vector2(2, 2), Vector2(60, 60))
	t.check(h._queued(m, "econ_district_paint").size() == n, "nothing painted in the box: nothing is sent")
	m.queue_free()

func scene_test_district_panel_button_picks_the_tool(t) -> void:
	var m = _open_main(t)
	m.hud_colony.levels.paint_btn.pressed.emit()
	t.check(m.command.active and m.command.tool == AreaStyle.DISTRICT, "from the world: Command mode with the tool (%s)" % m.command.tool)
	m.hud_colony.levels.paint_btn.pressed.emit()
	t.check(m.command.active and m.command.tool == AreaStyle.DISTRICT, "pressed again inside it: the tool stays")
	m.queue_free()

func scene_test_district_map_tint(t) -> void:
	var m = _open_main(t)
	var ov = m.army_overlay
	m.toggle_map()
	ov._process(DT)
	t.check(m.map_view.visible and ov.district == null, "nothing painted: no layer on the map")
	_paint(m.sim.colony, Rect2i(m.sim.colony.home, Vector2i(6, 4)))
	ov._process(DT)
	t.check(ov.district != null and ov.district.visible, "painted: the tint is on the map")
	var at: Vector2 = m.map_view.tile_pos_to_screen(m.sim.colony.home.x, m.sim.colony.home.y)
	t.check(ov.district.position.distance_to(at) < 0.01 and is_equal_approx(ov.district.scale.x, m.map_view.ppt), "over the painted tiles (%s, %s)" % [ov.district.position, at])
	_paint(m.sim.colony, Rect2i(m.sim.colony.home, Vector2i(6, 4)), false)
	ov._process(DT)
	t.check(not ov.district.visible and not ov.district.is_processing(), "erased: off again")
	m.queue_free()

## Friends: each player sees only their own colony's district.
func scene_test_district_is_my_own(t) -> void:
	var duo: Array = Wire._duo(t, 4242)
	if duo.is_empty():
		return
	var m = h._new_main(t)
	var s = duo[0]
	m._attach(s)
	for c in [s.players[0].colony, s.players[1].colony]:
		_all_tech(c)
	Sandbox.charter(s)
	t.check(DistrictLayer.open_for(s.players[0].colony), "my charter opens my tool")
	_paint(s.players[0].colony, Rect2i(100, 100, 3, 3))
	m.command.me = 1
	t.check(DistrictLayer.tiles_of(m.command.district.colony_of.call()).is_empty(), "the friend's tint does not show my tiles")
	t.check(not DistrictLayer.open_for(m.command.my_colony()), "and the friend's own charter decides the friend's tool")
	m.command.me = 0
	t.check(DistrictLayer.tiles_of(m.command.district.colony_of.call()).size() == 9, "mine shows mine")
	t.check(MeView.colony(s, 1) != MeView.colony(s, 0), "two colonies")
	m.queue_free()
