extends RefCounted
## Lane own-levers: Command mode's zone tool: when its button shows, what a drag sends, what it leaves out and what it
## says. The buttons are pressed and the ground is dragged by the real input path; the helpers are test_command_mode.gd's.
## Red before: game/zone_tool.gd and the Zones button did not exist, so econ_zone_paint had no control at all.

const Defs = preload("res://sim/defs.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const Sim = preload("res://sim/sim.gd")
const Sandbox = preload("res://sim/sandbox.gd")
const CM = preload("res://tests/test_command_mode.gd")
const Wire = preload("res://tests/test_army_wire.gd")
const AreaStyle = preload("res://game/area_style.gd")
const ZoneTool = preload("res://game/zone_tool.gd")
const CMD := "econ_zone_paint"
const DT := 1.0 / 60.0
const A := Vector2(8, 10)
const B := Vector2(56, 50)

var h := CM.new()

func _open_main(t):
	var m = h._new_main(t)
	var why := Sandbox.charter(m.sim)
	t.check(why == "", "chartered (%s)" % why)
	h._enter(m)
	h._frames(m, 40)
	return m

func _drag(m, a: Vector2, b: Vector2) -> void:
	h._press(m, MOUSE_BUTTON_LEFT, a)
	m.mouse_override = b
	h._frames(m, 1)
	h._release(m, MOUSE_BUTTON_LEFT, b)

func _apply(m) -> void:
	m.sim.step()
	m.sim.step()

func _pick(m, kind: String) -> void:
	m.command.zone_buttons[kind].pressed.emit()

## The tiles under the dragged box, tile key -> 1.
func _box(m, a: Vector2, b: Vector2) -> Dictionary:
	var ta: Vector2i = m.screen_to_tile(a)
	var tb: Vector2i = m.screen_to_tile(b)
	var out := {}
	for y in range(ta.y, tb.y + 1):
		for x in Defs.wrap_dx(tb.x, ta.x) + 1:
			out[Defs.tkey(ta.x + x, y)] = 1
	return out

func test_zone_kinds_and_words(t) -> void:
	t.check(AreaStyle.ZONE_KINDS.map(func(k): return ZoneTool.z_of(k)) == [DE.Z_RES, DE.Z_COM, DE.Z_IND, DE.Z_FARM, DE.Z_NONE], "homes, shops, workshops, farms, clear")
	for kind: String in AreaStyle.ZONE_KINDS:
		t.check(not AreaStyle.name_of(kind).is_empty() and AreaStyle.icon(kind) != null, kind + " has a name and a picture")
		if kind != AreaStyle.ZONE_CLEAR:
			t.check(ZoneTool.tip(kind).contains("free 3x3 lots") and ZoneTool.drag_words(kind).contains("free 3x3 lots"), kind + ": the 3x3 rule is said: " + ZoneTool.tip(kind))
			t.check(AreaStyle.color(kind) != AreaStyle.DISTRICT_COLOR and AreaStyle.color(kind) != AreaStyle.ERASE_COLOR, kind + " has its own colour")
	t.check(ZoneTool.TIP.contains("free 3x3 lots"), "the Zones button says it too")
	t.check(not ZoneTool.open_for(null), "no colony: no tool")

## The rule the words tell: a painted kind holds new companies of that kind to its free 3x3 lots.
func test_zone_words_match_the_sim(t) -> void:
	var s = Sim.new()
	s.new_game(4242)
	t.check(Sandbox.charter(s) == "", "chartered")
	var z = s.colony.econ.zoning
	var si := -1
	for i in DE.SECTORS.size():
		if String(DE.SECTORS[i].kind) == "bakery":
			si = i
	t.check(z.pick_site(si) == -1, "no shops painted: anywhere")
	var at: Vector2i = s.colony.home
	z.paint(at.x, at.y, at.x + 1, at.y + 1, DE.Z_COM)
	t.check(z.pick_site(si) == -2, "painted, but no whole 3x3 lot: none starts")
	z.paint(at.x, at.y, at.x + 8, at.y + 8, DE.Z_COM)
	t.check(z.pick_site(si) >= 0, "painted with room: a lot inside")
	z.paint(at.x, at.y, at.x + 8, at.y + 8, DE.Z_NONE)
	t.check(z.pick_site(si) == -1, "cleared: anywhere again")

func scene_test_zone_button_needs_a_charter(t) -> void:
	var m = h._new_main(t)
	h._enter(m)
	h._frames(m, 40)
	var b: Button = m.command.buttons[AreaStyle.ZONES]
	t.check(not b.visible and not m.command.zone_card.visible, "a new town: no button")
	var why := Sandbox.charter(m.sim)
	t.check(why == "", "chartered (%s)" % why)
	h._frames(m, 40)
	t.check(b.visible and not m.command.zone_card.visible, "with a charter the button shows, the kinds wait")
	b.pressed.emit()
	t.check(m.command.tool == "zone_homes" and b.button_pressed and m.command.zone_card.visible, "Zones holds Homes and shows the kinds (%s)" % m.command.tool)
	for kind: String in AreaStyle.ZONE_KINDS:
		if kind != "zone_homes":
			_pick(m, kind)
		t.check(m.command.tool == kind and m.command.zone_buttons[kind].button_pressed, kind + " is held")
		t.check(m.command.card.tooltip_text.contains("3x3") == (kind != AreaStyle.ZONE_CLEAR), kind + ": the card says the lot rule: " + m.command.card.tooltip_text)
	t.check(m.command.zone_layers.size() == 4 and m.command.zone_layers.all(func(l): return l.is_processing()), "four tints are up")
	_pick(m, "zone_farms")
	b.pressed.emit()
	t.check(m.command.tool == "" and not m.command.zone_card.visible, "Zones again puts it away")
	t.check(m.command.zone_layers.all(func(l): return not l.is_processing() and not l.visible), "and the tints with it")
	b.pressed.emit()
	t.check(m.command.tool == "zone_farms", "the next press holds the kind used last")
	t.check(m.command.tools_rect().encloses(m.command.zone_card.get_global_rect()), "the card's space counts the kinds")
	m.hud._clock_hud = null
	m.hud._clock_card_rect()
	t.check(m.hud._clock_hud == m.hud_survival, "the HUD still finds the clock card, not Command mode")
	m.sim.colony.econ._chartered = false
	h._frames(m, 40)
	t.check(m.command.tool == "" and not b.visible, "no charter any more: put away and gone")
	m.queue_free()

func scene_test_zone_paint_clear_and_load(t) -> void:
	var m = _open_main(t)
	m.command.buttons[AreaStyle.ZONES].pressed.emit()
	_pick(m, "zone_shops")
	var want := _box(m, A, B)
	_drag(m, B, A)                                         # backwards: the same box
	var q := h._queued(m, CMD)
	t.check(q.size() == 1 and int(q[0].z) == DE.Z_COM, "one drag, one command (%s)" % [q])
	_apply(m)
	var got := ZoneTool.painted(m.sim.colony)
	t.check(got.size() == want.size() and want.keys().all(func(k): return int(got.get(k, 0)) == DE.Z_COM), "just the box is shops (%d of %d)" % [got.size(), want.size()])
	t.check(m.command.zone_tiles(m.sim.colony, DE.Z_COM).size() == want.size() and m.command.zone_tiles(m.sim.colony, DE.Z_RES).is_empty(), "the shops tint has them, the homes tint none")
	_drag(m, A, B)
	t.check(h._queued(m, CMD).is_empty(), "the same again: nothing is sent")
	t.check(String(m.hud.toast_text()).contains("already painted for shops"), "and it says so: %s" % m.hud.toast_text())
	var copy = Sim.new()
	copy.from_dict(m.sim.to_dict())
	t.check(ZoneTool.painted(copy.colony) == got and copy.state_hash() == m.sim.state_hash(), "a saved world keeps the zones")
	_pick(m, AreaStyle.ZONE_CLEAR)
	_drag(m, A, B)
	q = h._queued(m, CMD)
	t.check(q.size() == 1 and int(q[0].z) == DE.Z_NONE, "Clear sends one command")
	_apply(m)
	t.check(ZoneTool.painted(m.sim.colony).is_empty(), "cleared (%d left)" % ZoneTool.painted(m.sim.colony).size())
	_drag(m, A, B)
	t.check(h._queued(m, CMD).is_empty(), "nothing painted there: nothing is sent")
	t.check(String(m.hud.toast_text()).contains("Nothing is painted there"), "and it says so: %s" % m.hud.toast_text())
	m.queue_free()

func test_zone_plan_over_the_seam(t) -> void:
	var s = Sim.new()
	s.new_game(4242)
	t.check(Sandbox.charter(s) == "", "chartered")
	var c = s.colony
	var pl := ZoneTool.plan(s, 0, c, [Defs.WORLD_W - 3, 50, 7, 4], DE.Z_FARM)
	t.check(pl.boxes == [Rect2i(Defs.WORLD_W - 3, 50, 7, 4)] and int(pl.change) == 28, "one box, past the seam (%s)" % [pl])
	c.econ.zoning.paint(Defs.WORLD_W - 3, 50, Defs.WORLD_W + 3, 53, DE.Z_FARM)
	t.check(ZoneTool.painted(c).size() == 28, "the sim paints it whole")
	pl = ZoneTool.plan(s, 0, c, [-3, 50, 7, 4], DE.Z_FARM)
	t.check(int(pl.change) == 0 and pl.boxes.is_empty(), "the same tiles by their other numbers are painted already")
	t.check(ZoneTool.tag(s, pl, "zone_farms") == "Farms: already painted", ZoneTool.tag(s, pl, "zone_farms"))
	pl = ZoneTool.plan(s, 0, c, [4, 50, 1, 1], DE.Z_FARM)
	t.check(ZoneTool.tag(s, pl, "zone_farms") == "Farms: 1 tile" and ZoneTool.after(s, pl, "zone_farms") == "", ZoneTool.tag(s, pl, "zone_farms"))
	pl = ZoneTool.plan(s, 0, c, [4, Defs.WORLD_H - 2, 3, 9], DE.Z_FARM)
	t.check(int(pl.change) == 6, "rows past the edge of the world do not count (%d)" % pl.change)

## Friends: land that is another player's is left out, and it says whose it is. The sim itself has no such rule.
func test_zone_plan_leaves_out_a_friends_land(t) -> void:
	var duo: Array = Wire._duo(t, 4242)
	if duo.is_empty():
		return
	var s = duo[0]
	t.check(Sandbox.charter(s) == "", "chartered")
	var c = s.players[0].colony
	var o: Vector2i = s.players[1].colony.home
	var edge := o.x - Defs.COLONY_RADIUS                 # the friend's westmost column
	var pl := ZoneTool.plan(s, 0, c, [edge - 5, o.y, 10, 3], DE.Z_RES)
	t.check(pl.refused.size() == 15 and int(pl.allowed) == 15 and int(pl.change) == 15 and int(pl.who) == 1, "half is Sam's (%s)" % [pl])
	t.check(pl.boxes.size() == 1 and pl.boxes[0].size == Vector2i(5, 3) and posmod(pl.boxes[0].position.x, Defs.WORLD_W) == posmod(edge - 5, Defs.WORLD_W), "only the free half is sent (%s)" % [pl.boxes])
	t.check(ZoneTool.tag(s, pl, "zone_homes") == "Homes: 15 tiles, not on Sam's land", ZoneTool.tag(s, pl, "zone_homes"))
	t.check(ZoneTool.after(s, pl, "zone_homes").begins_with("Sam's land was left out"), ZoneTool.after(s, pl, "zone_homes"))
	t.check(ZoneTool.plan(s, 1, s.players[1].colony, [edge - 5, o.y, 10, 3], DE.Z_RES).refused.is_empty(), "Sam may paint his own")
	for w in [1, 2, 63, 64]:                             # the quick look never misses a box that touches his land
		for x in [edge - w + 1, o.x + Defs.COLONY_RADIUS]:
			t.check(ZoneTool.others_near(s, 0, [x, o.y - 1, w, 2]), "a box %d wide at %d touches" % [w, x])
	t.check(not ZoneTool.others_near(s, 0, [edge - 80, o.y, 10, 3]), "well clear of him: no slow look")

func scene_test_zone_drag_on_a_friends_land(t) -> void:
	var duo: Array = Wire._duo(t, 4242)
	if duo.is_empty():
		return
	var s = duo[0]
	t.check(Sandbox.charter(s) == "", "chartered")
	var m = h._new_main(t)
	m._attach(s)
	var o: Vector2i = s.players[1].colony.home
	m.command.centre_on(Vector2(o) * Defs.TILE_PX)
	h._frames(m, 40)
	t.check(m.command.active and Defs.tile_dist(m.screen_to_tile(A), o) < 40, "looking at Sam's town (%s, %s)" % [m.screen_to_tile(A), o])
	m.command.buttons[AreaStyle.ZONES].pressed.emit()
	_drag(m, A, B)
	t.check(h._queued(m, CMD).is_empty(), "nothing is sent")
	t.check(m.hud.toast_text() == "That is Sam's land. You can't zone there.", "it says why: %s" % m.hud.toast_text())
	m.queue_free()
