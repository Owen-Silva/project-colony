extends RefCounted
## Lane MP-VIEW fogm (PvP fog on the map and minimap): in a shared world another player's buildings and campfires
## draw only on tiles I have explored, their hero and colonists only inside my live vision; mine always draw. The
## minimap's dots hash follows what I can see. PowerOverlay and the waypoint dialog read MY colony / explore.
## Single player (N = 1) takes the old path: every building, the hero, no fog test.

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const Explore = preload("res://sim/explore.gd")
const MapView = preload("res://game/map_view.gd")
const Minimap = preload("res://game/minimap.gd")
const PowerOverlay = preload("res://ui/power_overlay.gd")
const WaypointDialog = preload("res://ui/waypoint_dialog.gd")
const SEED := 4242

class Recorder extends RefCounted:
	var circles: Array = []
	var rects: Array = []
	var polys := 0
	var xforms: Array = []
	func draw_circle(p: Vector2, _r: float, _c: Color, _f := true, _w := -1.0, _aa := false) -> void:
		circles.append(p)
	func draw_rect(rect: Rect2, _c: Color, _f := true, _w := -1.0, _aa := false) -> void:
		rects.append(rect)
	func draw_colored_polygon(_pts, _c: Color, _uvs = null, _tex = null) -> void:
		polys += 1
	func draw_polyline(_pts, _c: Color, _w := -1.0, _aa := false) -> void:
		pass
	func draw_set_transform(p: Vector2, _rot := 0.0, _s := Vector2.ONE) -> void:
		xforms.append(p)
	func draw_texture_rect_region(_tex, _rect: Rect2, _src: Rect2, _m := Color.WHITE, _tr := false, _clip := true) -> void:
		pass
	func draw_string(_font, _pos: Vector2, _text: String, _a = 0, _w := -1.0, _fs := 16, _m := Color.WHITE, _j = 3, _d = 0, _o = 0) -> void:
		pass
	func draw_string_outline(_font, _pos: Vector2, _text: String, _a = 0, _w := -1.0, _fs := 16, _sz := 1, _m := Color.WHITE, _j = 3, _d = 0, _o = 0) -> void:
		pass

class FakeView extends RefCounted:
	var ppt := 2.0
	var regions = null
	var me := 0
	func tile_pos_to_screen(tx: float, ty: float) -> Vector2:
		return Vector2(tx * ppt, ty * ppt)

static func _solo():
	var s = Sim.new()
	s.new_game(SEED)
	return s

## Two players, player 1 landed far (~400 tiles) from player 0, so neither has seen the other.
static func _duo(t):
	var s = _solo()
	var h: Vector2i = s.players[0].colony.home
	var p = s.add_player("Sam", "", 1, s.find_landing(posmod(h.x + 400, Defs.WORLD_W), h.y))
	t.check(p != null and s.players.size() == 2, "second player landed far away")
	return s if p != null else null

## Test poke: mark tile (tx, ty) explored (and live when `live`) in explore `ex`, the way the sim's vision would.
static func _see(ex, tx: int, ty: int, live: bool) -> void:
	var cx := posmod(tx, Defs.WORLD_W) / Explore.CELL
	var cy := ty / Explore.CELL
	var ck := Explore.chunk_of_cell(cx, cy)
	ex.masks[ck] = Explore._mask(ex.masks.get(ck, 0)) | Explore.cell_bit(cx, cy)
	if live:
		ex.counts[Explore.cell_key(cx, cy)] = 1
	ex.version += 1

static func _unsee_live(ex, tx: int, ty: int) -> void:
	ex.counts.erase(Explore.cell_key(posmod(tx, Defs.WORLD_W) / Explore.CELL, ty / Explore.CELL))
	ex.version += 1

static func _centre(b) -> Vector2i:
	return Vector2i(int(b.x) + int(b.w) / 2, int(b.y) + int(b.h) / 2)

static func _drawn(o, v, c) -> int:
	var n := 0
	for b in c.buildings:
		if o.rects.has(MapView.building_rect(v, b)):
			n += 1
	return n

func test_mp_view_fogm_rival_buildings_need_explored(t) -> void:
	var s = _duo(t)
	if s == null:
		return
	var v := FakeView.new()
	v.me = 0
	var mine = s.players[0].colony
	var rival = s.players[1].colony
	t.check(rival.buildings.size() > 0, "player 1 has buildings")
	if rival.buildings.is_empty():
		return
	var ex = MapView.sim_explore(s, 0)
	var b0 = rival.buildings[0]
	var ct := _centre(b0)
	t.check(not ex.is_explored(ct.x, ct.y), "the rival hall starts outside my explore")
	var o := Recorder.new()
	MapView.draw_marks(o, v, s, 0)
	t.check(_drawn(o, v, rival) == 0, "no rival building drawn through my fog (%d drawn)" % _drawn(o, v, rival))
	t.check(_drawn(o, v, mine) == mine.buildings.size(), "all my buildings drawn")
	_see(ex, ct.x, ct.y, false)
	var o2 := Recorder.new()
	MapView.draw_marks(o2, v, s, 0)
	t.check(o2.rects.has(MapView.building_rect(v, b0)), "the rival hall draws once its tile is explored")
	# The rival sees my buildings the same way (me = 1): mine (player 0's) are hidden from them.
	var v1 := FakeView.new()
	v1.me = 1
	var o3 := Recorder.new()
	MapView.draw_marks(o3, v1, s, 0)
	t.check(_drawn(o3, v1, mine) == 0, "me=1: player 0's buildings hidden by my fog")
	t.check(_drawn(o3, v1, rival) == rival.buildings.size(), "me=1: all my own buildings drawn")

func test_mp_view_fogm_rival_hero_needs_live(t) -> void:
	var s = _duo(t)
	if s == null:
		return
	var v := FakeView.new()
	v.me = 0
	var ex = MapView.sim_explore(s, 0)
	var h1 = s.players[1].hero
	var ht := Vector2i(h1.x / Defs.SUB, h1.y / Defs.SUB)
	var p1 := v.tile_pos_to_screen(h1.x / float(Defs.SUB), h1.y / float(Defs.SUB))
	t.check(not ex.is_live(ht.x, ht.y), "the rival hero starts outside my live vision")
	var o := Recorder.new()
	MapView.draw_hero(o, v, s)
	t.check(o.polys == 2 and not o.xforms.has(p1), "hidden rival hero: only mine (halo + body), got %d" % o.polys)
	_see(ex, ht.x, ht.y, true)
	var o2 := Recorder.new()
	MapView.draw_hero(o2, v, s)
	t.check(o2.polys == 3 and o2.xforms.has(p1), "rival hero in my live vision draws (got %d)" % o2.polys)
	_unsee_live(ex, ht.x, ht.y)
	var o3 := Recorder.new()
	MapView.draw_hero(o3, v, s)
	t.check(o3.polys == 2, "explored but not live: the rival hero hides again (got %d)" % o3.polys)
	# draw_marks with hero = true takes the same path.
	var o4 := Recorder.new()
	MapView.draw_marks(o4, v, s, 0)
	t.check(not o4.xforms.has(p1), "draw_marks: no hidden rival hero")

func test_mp_view_fogm_minimap_hash_follows_vision(t) -> void:
	var s = _duo(t)
	if s == null:
		return
	var mm = Minimap.new()
	mm.sim = s
	mm.me = 0
	var ex = MapView.sim_explore(s, 0)
	var b0 = s.players[1].colony.buildings[0] if not s.players[1].colony.buildings.is_empty() else null
	t.check(b0 != null, "player 1 has a building")
	if b0 != null:
		var ct := _centre(b0)
		t.check(not ex.is_explored(ct.x, ct.y), "the rival building starts outside my explore")
		var hb: int = mm._dots_hash(ex)
		_see(ex, ct.x, ct.y, false)
		t.check(mm._dots_hash(ex) != hb, "a rival building coming into my explore changes the hash")
	var h0: int = mm._dots_hash(ex)
	t.check(mm._dots_hash(ex) == h0, "same state, same hash")
	# A hidden rival hero moving changes nothing I can see: same hash.
	var h1 = s.players[1].hero
	var hx: int = h1.x
	h1.x += Defs.SUB * 3
	ex.version += 1                                 # (a new frame key; the content must still match)
	var h0b: int = mm._dots_hash(ex)
	t.check(h0b == h0, "a hidden rival hero moving does not change the hash")
	var ht := Vector2i(h1.x / Defs.SUB, h1.y / Defs.SUB)
	_see(ex, ht.x, ht.y, true)
	var h2: int = mm._dots_hash(ex)
	t.check(h2 != h0b, "the rival hero coming into sight changes the hash")
	h1.x = hx
	mm.free()

func test_mp_view_fogm_power_and_waypoints_use_me(t) -> void:
	var s = _duo(t)
	if s == null:
		return
	t.check(PowerOverlay._colony(s, 1) == s.players[1].colony, "power overlay: me=1 reads my colony")
	t.check(PowerOverlay._colony(s, 0) == s.players[0].colony, "power overlay: me=0 reads player 0's colony")
	var sm := PowerOverlay.summary(s, 1)
	t.check(sm.begins_with("POWER"), "summary for me=1: %s" % sm)
	var solo = _solo()
	t.check(PowerOverlay._colony(solo, 1) == solo.colony, "power overlay N=1: sim.colony")
	var d = WaypointDialog.new()
	d.me = 1
	t.check(d._ex(s) == s.players[1].explore, "waypoint dialog: me=1 reads my explore")
	t.check(d._ex(solo) == solo.explore, "waypoint dialog N=1: sim.explore")
	var ex1 = s.players[1].explore
	ex1.waypoints.append({"id": 4321, "name": "Mine", "color": 0, "x": 5, "y": 5, "hidden": false, "auto": ""})
	d.open_edit(s, 4321)
	t.check(d.wp_id == 4321, "me=1 opens a waypoint from my explore")
	var d0 = WaypointDialog.new()
	d0.me = 0
	d0.open_edit(s, 4321)
	t.check(d0.wp_id == 0, "me=0 does not see player 1's waypoint")
	ex1.waypoints.pop_back()
	d.free()
	d0.free()

func test_mp_view_fogm_solo_unchanged(t) -> void:
	var s = _solo()
	var v := FakeView.new()
	v.me = 0
	var c = s.colony
	# N=1 never fog-tests my own things: even with nothing explored every building and the hero draw.
	var saved = s.explore.masks.duplicate()
	s.explore.masks.clear()
	var o := Recorder.new()
	MapView.draw_marks(o, v, s, 0)
	t.check(_drawn(o, v, c) == c.buildings.size(), "N=1: every building drawn (%d of %d)" % [_drawn(o, v, c), c.buildings.size()])
	t.check(o.polys == 2, "N=1: one hero, halo + body (got %d)" % o.polys)
	var fires := 0
	for b in c.buildings:
		if b.done and b.kind == "campfire":
			fires += 1
	t.check(o.circles.size() >= fires, "N=1: every campfire light drawn")
	for k in saved:
		s.explore.masks[k] = saved[k]
	var mm = Minimap.new()
	mm.sim = s
	var h0: int = mm._dots_hash(s.explore)
	t.check(mm._dots_hash(s.explore) == h0, "N=1 minimap hash stable")
	mm.free()
