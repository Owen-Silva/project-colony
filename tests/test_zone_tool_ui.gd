extends RefCounted
## Lane own-levers: Command mode's zone tool: when its button shows, what a drag sends, what it leaves out and what it
## says. The buttons are pressed and the ground is dragged by the real input path; the helpers are test_command_mode.gd's.
## Red before: game/zone_tool.gd and the Zones button did not exist, so econ_zone_paint had no control at all.

const Defs = preload("res://sim/defs.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const CE = preload("res://sim/econ/commands_econ.gd")
const Zoning = preload("res://sim/econ/zoning.gd")
const Sim = preload("res://sim/sim.gd")
const Sandbox = preload("res://sim/sandbox.gd")
const CM = preload("res://tests/test_command_mode.gd")
const Wire = preload("res://tests/test_army_wire.gd")
const AreaStyle = preload("res://game/area_style.gd")
const ZoneTool = preload("res://game/zone_tool.gd")
const CommandMode = preload("res://game/command_mode.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const PixelFont = preload("res://ui/theme/pixel_font.gd")
const Rig = preload("res://tests/clicks_rig.gd")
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

## Lane left-ui: open sea is no land to zone. A shore box: [x, y, w, h] with sea and land in it, found from the plan.
static func shore(s) -> Array:
	var h: Vector2i = s.colony.home
	for d in range(8, 900, 4):
		for q in [Vector2i(d, 0), Vector2i(-d, 0), Vector2i(0, d), Vector2i(0, -d), Vector2i(d, d), Vector2i(-d, -d)]:
			var p: Vector2i = h + q
			if p.y < 200 or p.y > Defs.WORLD_H - 220 or not s.world.gen.is_ocean(p.x, p.y):
				continue
			var n := 0
			for i in 160:
				n += int(s.world.gen.is_ocean(p.x - 5 + i % 16, p.y - 4 + i / 16))
			if n > 30 and n < 130:
				return [p.x - 5, p.y - 4, 16, 10]
	return []

func test_zone_leaves_out_the_sea(t) -> void:
	var s = Sim.new()
	s.new_game(4242, -1, -1, Sim.GEN_GAME)      # the plain new_game has no oceans
	t.check(Sandbox.charter(s) == "", "chartered")
	var c = s.colony
	var r := shore(s)
	t.check(not r.is_empty(), "a shore was found")
	if r.is_empty():
		return
	var sea := {}
	for i in 160:
		var p := Vector2i(int(r[0]) + i % 16, int(r[1]) + i / 16)
		if s.world.gen.is_ocean(p.x, p.y):
			sea[Defs.tkey(p.x, p.y)] = 1
	var pl := ZoneTool.plan(s, 0, c, r, DE.Z_FARM)
	t.check(int(pl.change) == 160 - sea.size() and int(pl.allowed) == int(pl.change), "the box counts the land only (%d of 160, %d sea)" % [pl.change, sea.size()])
	t.check(ZoneTool.tag(s, pl, "zone_farms").ends_with(", not on the sea"), ZoneTool.tag(s, pl, "zone_farms"))
	var why: String = c.econ.apply_command(CE.zone_paint(s.tick, r[0], r[1], int(r[0]) + 15, int(r[1]) + 9, DE.Z_FARM), c)
	var got := ZoneTool.painted(c)
	t.check(why == "" and got.size() == int(pl.change) and not got.keys().any(func(k): return sea.has(k)), "and just that is painted (%d, '%s')" % [got.size(), why])
	var k: int = sea.keys()[0]
	var at := Vector2i(k % Defs.WORLD_W, k / Defs.WORLD_W)
	pl = ZoneTool.plan(s, 0, c, [at.x, at.y, 1, 1], DE.Z_FARM)
	t.check(pl.boxes.is_empty() and ZoneTool.tag(s, pl, "zone_farms") == "Open sea: you can't zone here", ZoneTool.tag(s, pl, "zone_farms"))
	t.check(ZoneTool.after(s, pl, "zone_farms") == "That is open sea. You can't zone there.", ZoneTool.after(s, pl, "zone_farms"))
	why = c.econ.apply_command(CE.zone_paint(s.tick, at.x, at.y, at.x, at.y, DE.Z_FARM), c)
	t.check(why == "That is open sea. You can't zone there." and ZoneTool.painted(c).size() == got.size(), "the sim says the same: '%s'" % why)
	c.econ.zoning._zone[k] = DE.Z_FARM                    # paint of an older save
	pl = ZoneTool.plan(s, 0, c, [at.x, at.y, 1, 1], DE.Z_NONE)
	why = c.econ.apply_command(CE.zone_paint(s.tick, at.x, at.y, at.x, at.y, DE.Z_NONE), c)
	t.check(int(pl.change) == 1 and why == "" and not ZoneTool.painted(c).has(k), "old paint on the sea can be cleared")

## The quick look at a box gives just the tiles WorldGen.is_ocean gives, over the seam and in every part of the world.
func test_zone_sea_is_the_worlds_sea(t) -> void:
	var s = Sim.new()
	s.new_game(4242, -1, -1, Sim.GEN_GAME)
	var seen := [0, 0]
	var worst := 0
	for n in 60:
		var x := n * 347 % Defs.WORLD_W - (20 if n % 7 == 0 else 0)
		if n % 10 == 0:
			x = Defs.WORLD_W - 9
		var y := 170 + n * 991 % (Defs.WORLD_H - 400)
		var t0 := Time.get_ticks_usec()
		var got: Dictionary = Zoning.sea_in(s.world, x, y, 21, 19)
		worst = maxi(worst, Time.get_ticks_usec() - t0)
		var wrong := 0
		for i in 21 * 19:
			var p := Vector2i(x + i % 21, y + i / 21)
			var is_sea: bool = s.world.gen.is_ocean(p.x, p.y)
			seen[int(is_sea)] += 1
			wrong += int(is_sea != got.has(Defs.tkey(p.x, p.y)))
		t.check(wrong == 0, "box %d at %d, %d: %d wrong" % [n, x, y, wrong])
	t.check(seen[0] > 1000 and seen[1] > 1000, "sea and land were both looked at (%s)" % [seen])
	var ms := 0
	for n in 40:                                          # the biggest box there is, all over the world
		var t0 := Time.get_ticks_usec()
		Zoning.sea_in(s.world, n * 511, 200 + n * 230, 64, 64)
		ms = maxi(ms, Time.get_ticks_usec() - t0)
	print("ZONE SEA a 64 x 64 box took %d us at most" % ms)
	t.check(ms < 60000, "the biggest box is quick (%d us)" % ms)

# --- The count label beside a drag ---

func test_tag_spot(t) -> void:
	var sz := Vector2(100, 20)
	var room := Rect2(0, 50, 400, 300)
	var spot := func(want: Vector2, blocks: Array) -> Vector2: return CommandMode.tag_spot(want, sz, room, blocks, 4.0)
	t.check(spot.call(Vector2(150, 200), []) == Vector2(150, 200), "nothing in the way: it stays")
	t.check(spot.call(Vector2(-30, 10), []) == Vector2(0, 50), "kept inside the room, top left")
	t.check(spot.call(Vector2(390, 345), []) == Vector2(300, 330), "and bottom right")
	t.check(spot.call(Vector2(150, 200), [Rect2(140, 190, 200, 24)]) == Vector2(150, 218), "a low card: just under it")
	t.check(spot.call(Vector2(150, 200), [Rect2(140, 50, 60, 300)]) == Vector2(204, 200), "a tall card: beside it")
	var two := [Rect2(100, 150, 200, 60), Rect2(100, 212, 200, 60)]
	var at: Vector2 = spot.call(Vector2(150, 190), two)
	t.check(not Rect2(at, sz).intersects(two[0]) and not Rect2(at, sz).intersects(two[1]) and room.encloses(Rect2(at, sz)), "two cards: clear of both (%s)" % at)
	t.check(spot.call(Vector2(150, 200), [Rect2(0, 0, 400, 400)]) == Vector2(150, 200), "no room at all: where it wanted to be")

class FirstCards extends "res://ui/goal_cards.gd":
	func _first_rows(_c) -> Array:
		return [["Set a tax rate: Government (G), Taxes & levers", false], ["Hire a works crew: Government (G), Works crew", false]]

## Red without _tag_blocks: at 1280x720 the "Set a tax rate" card lay over the count.
func scene_test_zone_count_is_never_under_a_card(t) -> void:
	var was := GameTheme.ui_scale
	for vp: Vector2i in [Vector2i(1280, 720), Vector2i(1024, 768), Vector2i(393, 852), Vector2i(1920, 1080)]:
		var s = Sim.new()
		s.new_game(4242)
		t.check(Sandbox.charter(s) == "", "chartered")
		var m = Rig.main_at(t, "zonetag%d" % vp.x, vp, s)
		m.hud_survival.close_help()
		var old = m.get_node_or_null("GoalCards")
		if old != null:
			old.name = "GoalCardsOld"
		var g := FirstCards.new()
		g.main = m
		g.auto_refresh = false
		m.add_child(g)
		m.sim.day = 5                                    # the goals are folded, the first steps show alone
		h._enter(m)
		m.command.buttons[AreaStyle.ZONES].pressed.emit()
		h._frames(m, 5)
		for i in 2:
			Rig.settle(m)
			g.refresh()
			Rig._sort(g.root)
		g.refresh()
		t.check(m.command.active and g.shown == "first" and g.placed.has_area(), "%s: the first steps card shows (%s, %s)" % [vp, g.shown, g.placed])
		var blocks: Array = m.command._tag_blocks()
		t.check(g.placed in blocks and m.command.tools_rect() in blocks, "%s: the label knows the card and the tools" % vp)
		var text := "Homes: 120 tiles"
		var tk := maxf(1.0, GameTheme.ui_scale / m.zoom)
		var ink: float = ceilf(tk) * m.zoom
		var view := Rect2(Vector2.ZERO, Vector2(vp))
		var met := 0                                     # corners whose label would lie under the first steps card
		var stayed := 0
		var bad: Array = []
		for y in range(0, vp.y, 24):
			for x in range(0, vp.x, 24):
				var corner := Vector2(x, y)
				var r: Rect2 = m.command._tag_screen(Rect2(m.command._to_world(corner), Vector2(64, 64)), text, tk)
				var want := Rect2(corner - Vector2(ink, r.size.y + ink), r.size)
				if want.intersects(g.placed):
					met += 1
				if r.position.distance_to(want.position) < 0.1:
					stayed += 1
				if not view.encloses(r) or blocks.any(func(b: Rect2): return b.intersects(r)):
					bad.append([corner, r])
		t.check(met > 0 and stayed > 0, "%s: %d corners by the card, %d labels left at their corner" % [vp, met, stayed])
		t.check(bad.is_empty(), "%s: the count can always be read (%d cannot: %s)" % [vp, bad.size(), bad.slice(0, 4)])
		Rig.done(m)
	GameTheme.ui_scale = was
