extends RefCounted
## Lane MP-VIEW B (map views): the map, minimap, waypoint marks and night lights read MY explore / colony / hero
## (`me`, set by main) in multiplayer, draw every colony and every present hero in owner colour, and keep the
## single-player path (players.size() == 1) on the compat fields.

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const MapView = preload("res://game/map_view.gd")
const Explore = preload("res://sim/explore.gd")
const NightOverlay = preload("res://game/night_overlay.gd")
const WaypointMarkers = preload("res://game/waypoint_markers.gd")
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

## Stand-in for main in night_overlay._collect: every tile lands on one on-screen point.
class FakeMain extends RefCounted:
	var zoom := 1.0
	func tile_to_screen(_t: Vector2i) -> Vector2:
		return Vector2(50, 50)
	func screen_center() -> Vector2:
		return Vector2(50, 50)

static func _solo():
	var s = Sim.new()
	s.new_game(SEED)
	return s

static func _duo(t):
	var s = _solo()
	var p = s.add_player("Sam", "Free Folk", 1)
	if p == null:
		var h: Vector2i = s.players[0].colony.home
		p = s.add_player("Sam", "Free Folk", 1, s.find_landing(posmod(h.x + 400, Defs.WORLD_W), h.y))
	t.check(p != null and s.players.size() == 2, "second player landed")
	return s if p != null else null

## Test poke: tile (tx, ty) explored and live in explore `ex`.
static func _see(ex, tx: int, ty: int) -> void:
	var cx := posmod(tx, Defs.WORLD_W) / Explore.CELL
	var cy := ty / Explore.CELL
	var ck := Explore.chunk_of_cell(cx, cy)
	ex.masks[ck] = Explore._mask(ex.masks.get(ck, 0)) | Explore.cell_bit(cx, cy)
	ex.counts[Explore.cell_key(cx, cy)] = 1

func test_mp_view_b_solo_reads_compat_fields(t) -> void:
	var s = _solo()
	t.check(not MapView.is_mp(s), "one player is not MP")
	t.check(MapView.sim_explore(s, 0) == s.explore, "N=1: sim.explore")
	t.check(MapView.sim_explore(s, 3) == s.explore, "N=1: me is ignored")
	var wm = WaypointMarkers.new()
	wm.me = 1
	t.check(wm._ex(s) == s.explore, "waypoint marks: N=1 reads sim.explore")
	wm.free()

func test_mp_view_b_my_explore(t) -> void:
	var s = _duo(t)
	if s == null:
		return
	t.check(MapView.is_mp(s), "two players are MP")
	t.check(MapView.sim_explore(s, 1) == s.players[1].explore, "me=1: player 1's explore")
	t.check(MapView.sim_explore(s, 1) != MapView.sim_explore(s, 0), "each player has their own explore")
	var wm = WaypointMarkers.new()
	wm.me = 1
	t.check(wm._ex(s) == s.players[1].explore, "waypoint marks: my explore")
	wm.free()

func test_mp_view_b_marks_every_colony_and_hero(t) -> void:
	var s = _duo(t)
	if s == null:
		return
	var v := FakeView.new()
	v.me = 1
	# PvP fog (lane fogm): player 0's buildings show to me (1) only where I have explored, its hero only in my live
	# vision; let me see them here (the fog itself is tested in test_mp_view_fogm).
	var ex1 = s.players[1].explore
	for b in s.players[0].colony.buildings:
		_see(ex1, int(b.x) + int(b.w) / 2, int(b.y) + int(b.h) / 2)
	_see(ex1, s.hero_x / Defs.SUB, s.hero_y / Defs.SUB)
	var o := Recorder.new()
	MapView.draw_marks(o, v, s, 0)
	for pid in 2:
		var c = s.players[pid].colony
		var miss := 0
		for b in c.buildings:
			if not o.rects.has(MapView.building_rect(v, b)):
				miss += 1
		t.check(miss == 0, "player %d's buildings drawn (%d of %d missing)" % [pid, miss, c.buildings.size()])
	var oh := Recorder.new()
	MapView.draw_hero(oh, v, s)
	var p0 := v.tile_pos_to_screen(s.hero_x / float(Defs.SUB), s.hero_y / float(Defs.SUB))
	var h1 = s.players[1].hero
	var p1 := v.tile_pos_to_screen(h1.x / float(Defs.SUB), h1.y / float(Defs.SUB))
	t.check(oh.xforms.has(p0) and oh.xforms.has(p1), "both heroes drawn")
	t.check(oh.polys == 3, "mine with a halo + the other: 3 diamonds (got %d)" % oh.polys)
	var os := Recorder.new()
	MapView.draw_hero(os, v, _solo())
	t.check(os.polys == 2, "N=1: one hero, halo + body (got %d)" % os.polys)

func test_mp_view_b_night_lights_every_colony(t) -> void:
	var s = _duo(t)
	if s == null:
		return
	var n = NightOverlay.new()
	var m := FakeMain.new()
	n.darkness = 1.0
	n.me = 0
	var before: int = n._collect(s, m, Vector2(100, 100)).size()
	var c1 = s.players[1].colony
	t.check(c1.buildings.size() > 0, "player 1 has a building to burn")
	if c1.buildings.is_empty():
		n.free()
		return
	c1.buildings[0]["fire"] = 5
	var b0 = c1.buildings[0]                    # PvP fog (lane mp-view-fogw): a rival fire lights only explored land
	preload("res://tests/test_mp_view_fogw.gd").reveal(s.players[0].explore, b0.x, b0.y, 16, false)
	var after: int = n._collect(s, m, Vector2(100, 100)).size()
	t.check(after == before + 1, "another colony's fire lights the night (%d -> %d)" % [before, after])
	c1.buildings[0]["fire"] = 0
	n.free()
