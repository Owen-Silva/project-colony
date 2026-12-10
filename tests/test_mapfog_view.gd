extends RefCounted
## Lane mapfog (view side): the map's region cache (MapView.Regions) and marks layer (MapView.draw_marks)
## follow the exploration memory in sim/explore.gd. Pure tests (no tree): Regions images are read back
## with fog_texel / terrain_texel, draw_marks draws onto a recorder.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const MapView = preload("res://game/map_view.gd")
const Minimap = preload("res://game/minimap.gd")
const T = Defs.Terrain
const SEED := 4242
const BIG_BUDGET := 100000000     # usec: drain the whole queue in one call

func _sim(seed: int = SEED):
	var s = Sim.new()
	s.new_game(seed)
	return s

## Put the hero on tile (x, y) and run `ticks` ticks (vision follows incrementally).
func _hero_to(s, x: int, y: int, ticks: int = 1) -> void:
	s.hero_x = posmod(x, Defs.WORLD_W) * Defs.SUB + Defs.SUB / 2
	s.hero_y = y * Defs.SUB + Defs.SUB / 2
	s.prev_x = s.hero_x
	s.prev_y = s.hero_y
	for i in ticks:
		s.step()

## Walk the hero east from x0 to x1 on row y, one tile a tick; the view updates every `every` tiles
## (as the map would per frame).
func _walk_east(s, r, x0: int, x1: int, y: int, every: int = 4) -> void:
	for x in range(x0, x1 + 1):
		_hero_to(s, x, y)
		if r != null and (x - x0) % every == 0:
			r.update(float(x), float(y), BIG_BUDGET)

## Run update until nothing is pending (and the fog queue is drained).
func _drain(r, cx: float, cy: float) -> void:
	r.update(cx, cy, BIG_BUDGET)
	var guard := 0
	while not r.pending.is_empty() and guard < 1000:
		r.update(cx, cy, BIG_BUDGET)
		guard += 1

func _regions(s):
	var r = MapView.Regions.new()
	r.reset(s)
	return r

## A tile of terrain `want` near (x, y), searching outward; Vector2i(-1, -1) if none.
func _find(s, x: int, y: int, want: int, rad: int = 40) -> Vector2i:
	for rr in rad:
		for oy in range(-rr, rr + 1):
			for ox in range(-rr, rr + 1):
				if maxi(absi(ox), absi(oy)) == rr and s.world.tile(x + ox, y + oy) == want:
					return Vector2i(posmod(x + ox, Defs.WORLD_W), y + oy)
	return Vector2i(-1, -1)

## Every vision cell of every built region: the fog texel equals explore.tile_state. Returns
## [mismatches, count of state 0, 1, 2, first mismatch text].
func _fog_vs_sim(s, r) -> Array:
	var cell: int = s.explore.CELL
	var bad := 0
	var n := [0, 0, 0]
	var first := ""
	for rk: Vector2i in r.regions:
		for cy in MapView.REGION / cell:
			for cx in MapView.REGION / cell:
				var x: int = rk.x * MapView.REGION + cx * cell
				var y: int = rk.y * MapView.REGION + cy * cell
				var want: int = s.explore.tile_state(x, y)
				var got: int = r.fog_texel(x, y)
				if got != want:
					bad += 1
					if first == "":
						first = "(%d, %d) texel %d, sim %d" % [x, y, got, want]
				else:
					n[want] += 1
	return [bad, n[0], n[1], n[2], first]

# --- a) region fog texels ------------------------------------------------------------------

func test_mapfog_view_fog_texels_follow_explore(t) -> void:
	var s = _sim()
	var r = _regions(s)
	var h: Vector2i = s.hero_tile()
	_drain(r, h.x, h.y)
	t.check(r.regions.size() > 0, "regions built round the landing (%d)" % r.regions.size())
	_walk_east(s, r, h.x, h.x + 200, h.y)
	_drain(r, h.x + 200, h.y)
	var e = s.explore
	var hx: int = h.x + 200
	var mid: int = h.x + 100
	t.check(e.tile_state(hx, h.y) == 2 and r.fog_texel(hx, h.y) == 2, "hero tile live on the map (texel %d)" % r.fog_texel(hx, h.y))
	t.check(e.tile_state(mid, h.y) == 1 and r.fog_texel(mid, h.y) == 1, "middle of the walk remembered (sim %d, texel %d)" % [e.tile_state(mid, h.y), r.fog_texel(mid, h.y)])
	# a tile 200 north / south of the walk is in fog; read it where its region is built, else any fog cell
	var fog_pt := Vector2i(-1, -1)
	for p in [Vector2i(mid, h.y - 200), Vector2i(mid, h.y + 200)]:
		if p.y >= 0 and p.y < Defs.WORLD_H and r.fog_texel(p.x, p.y) != -1:
			fog_pt = p
			break
	if fog_pt.x >= 0:
		t.check(e.tile_state(fog_pt.x, fog_pt.y) == 0 and r.fog_texel(fog_pt.x, fog_pt.y) == 0, "200 tiles off the walk: unexplored (texel %d)" % r.fog_texel(fog_pt.x, fog_pt.y))
	var cmp := _fog_vs_sim(s, r)
	t.check(cmp[0] == 0, "every built region's fog texel == explore.tile_state (%d mismatches, first %s)" % [cmp[0], cmp[4]])
	t.check(cmp[1] > 0 and cmp[2] > 0 and cmp[3] > 0, "built regions hold unexplored, remembered and live cells (%d / %d / %d)" % [cmp[1], cmp[2], cmp[3]])
	# Walk on: the texels change through fog_dirty only (same region images, no reset).
	var imgs := {}
	for rk in r.regions:
		imgs[rk] = r.regions[rk][4]
	var ups0: int = r.fog_updates
	_walk_east(s, null, hx + 1, hx + 120, h.y)
	t.check(not e.fog_dirty.is_empty(), "walking on marks fog_dirty chunks (%d)" % e.fog_dirty.size())
	var stale: int = r.fog_texel(hx, h.y)
	_drain(r, hx + 120, h.y)
	t.check(stale == 2 and r.fog_texel(hx, h.y) == 1, "old hero tile: live before update, remembered after (%d -> %d)" % [stale, r.fog_texel(hx, h.y)])
	t.check(r.fog_texel(hx + 120, h.y) == 2, "new hero tile live (texel %d)" % r.fog_texel(hx + 120, h.y))
	t.check(e.fog_dirty.is_empty(), "update drained fog_dirty")
	t.check(r.fog_updates > ups0, "fog textures re-uploaded (%d -> %d)" % [ups0, r.fog_updates])
	var same := true
	for rk in imgs:
		if not r.regions.has(rk) or r.regions[rk][4] != imgs[rk]:
			same = false
	t.check(same, "existing regions keep their fog images (incremental, not rebuilt)")
	cmp = _fog_vs_sim(s, r)
	t.check(cmp[0] == 0, "after walking on: fog texels == explore.tile_state (%d mismatches, first %s)" % [cmp[0], cmp[4]])

# --- b) last-seen terrain -------------------------------------------------------------------

func test_mapfog_view_chopped_out_of_sight_shows_forest_until_seen(t) -> void:
	var s = _sim()
	var r = _regions(s)
	var h: Vector2i = s.hero_tile()
	var f := _find(s, posmod(h.x + 160, Defs.WORLD_W), h.y, T.FOREST, 60)
	t.check(f.x >= 0, "a forest tile ~160 tiles from the hero")
	if f.x < 0:
		return
	_hero_to(s, f.x, f.y, 2)
	_drain(r, f.x, f.y)
	t.check(r.terrain_texel(f.x, f.y) == T.FOREST, "seen: the map draws forest (%d)" % r.terrain_texel(f.x, f.y))
	_hero_to(s, f.x + 200, f.y, 2)
	_drain(r, f.x + 200, f.y)
	t.check(s.explore.tile_state(f.x, f.y) == 1, "forest tile remembered once the hero left")
	s.world.set_tile(f.x, f.y, T.STUMP)      # chopped out of sight
	s.step()
	t.check(s.world.map_dirty.size() > 0, "the edit marked the chunk map-dirty")
	var built0: int = r.chunks_built
	_drain(r, f.x + 200, f.y)
	t.check(r.chunks_built > built0, "the edited chunk was re-blitted (%d -> %d)" % [built0, r.chunks_built])
	t.check(r.terrain_texel(f.x, f.y) == T.FOREST, "chopped out of sight: the map still draws forest (%d)" % r.terrain_texel(f.x, f.y))
	_hero_to(s, f.x + 2, f.y, 2)             # look again
	_drain(r, f.x + 2, f.y)
	t.check(r.terrain_texel(f.x, f.y) == T.STUMP, "seen again: the map draws the stump (%d)" % r.terrain_texel(f.x, f.y))

# --- c) unexplored chunks are never blitted or generated ------------------------------------

func test_mapfog_view_unexplored_chunk_not_blitted(t) -> void:
	var s = _sim()
	var r = _regions(s)
	var h: Vector2i = s.hero_tile()
	_drain(r, h.x, h.y)
	var x: int = posmod(h.x + Defs.WORLD_W / 2, Defs.WORLD_W)
	var y: int = h.y
	var n := Defs.CHUNK_SIZE
	var ck: int = s.world.chunk_key(x / n, y / n)
	t.check(not s.explored.has(ck), "far chunk unexplored")
	t.check(not s.world.has_chunk(x / n, y / n), "far chunk not generated yet")
	var gen0: int = s.world.gen_count
	s.world.set_tile(x, y, T.STUMP)            # an edit far in the fog
	t.check(s.world.map_dirty.has(ck), "the edit marks it map-dirty")
	_drain(r, h.x, h.y)
	t.check(s.world.map_dirty.is_empty(), "update drained map_dirty")
	var rk := Vector2i(x / MapView.REGION, y / MapView.REGION)
	t.check(not r.regions.has(rk) or r.terrain_texel(x, y) == 255, "no terrain drawn there (texel %d)" % r.terrain_texel(x, y))
	t.check(not r.built.has(ck), "chunk not in built")
	t.check(not s.world.has_chunk(x / n, y / n), "World did not generate the chunk")
	t.check(s.world.gen_count == gen0, "no chunk generated by the update (%d -> %d)" % [gen0, s.world.gen_count])

class PaperRecorder extends RefCounted:
	var rects: Array = []        # [texture, Rect2] of draw_texture_rect calls
	func draw_texture_rect(tex, rect: Rect2, _tile: bool, _m := Color.WHITE, _tr := false) -> void:
		rects.append([tex, rect])
	func draw_texture_rect_region(_tex, _rect: Rect2, _src: Rect2, _m := Color.WHITE, _tr := false, _clip := true) -> void:
		pass

## The minimap's black strip (lead, 12-05): an explored chunk still waiting to be blitted is transparent
## terrain; under a live / remembered run nothing else drew there, so the void showed. While chunks are
## pending, the underlay must put paper under it.
func test_mapfog_view_pending_chunk_has_paper_under(t) -> void:
	var s = _sim()
	var r = _regions(s)
	var h: Vector2i = s.hero_tile()
	var n := Defs.CHUNK_SIZE
	# A wide explored band (three passes): chunks that are uniformly remembered or live.
	for dy in [-48, 0, 48]:
		_walk_east(s, r, h.x, h.x + 400, h.y + dy, 8)
	_drain(r, h.x + 400, h.y)
	var rk := Vector2i(-1, -1)
	var reg = null
	var cc := Vector2i(-1, -1)
	for k in r.regions:
		var g = r.regions[k]
		if g[6] == null:
			continue
		if g[7] == null:
			g[7] = MapView.Regions.fog_runs(g[6])
		var runs: PackedInt32Array = g[7]
		for i in range(0, runs.size(), 5):
			if runs[i] == MapView.FOG_LIVE or runs[i] == MapView.FOG_REM:
				cc = Vector2i(runs[i + 1], runs[i + 3])
				rk = k
				reg = g
				break
		if reg != null:
			break
	t.check(cc.x >= 0, "a live or remembered run somewhere")
	if cc.x < 0:
		return
	var tx: int = rk.x * MapView.REGION + cc.x * n
	var ty: int = rk.y * MapView.REGION + cc.y * n
	var ck: int = s.world.chunk_key(tx / n, ty / n)
	t.check(r.built.has(ck), "that chunk was blitted")
	# Steady state: no paper under a live / remembered chunk (one parchment pass per pixel).
	var view := Vector2(4 * n, 4 * n) * 2.0
	var mx := tx + n * 0.5
	var my := ty + n * 0.5
	var chunk_r := Rect2(view * 0.5 - Vector2(n, n), Vector2(2 * n, 2 * n))
	var paper = MapView.Regions.fog_flat(MapView.FOG_DEEP)
	var rec := PaperRecorder.new()
	r.draw_fog(rec, view, mx, my, 2.0, true)
	var covered := false
	for e in rec.rects:
		if e[0] == paper and (e[1] as Rect2).grow(0.01).encloses(chunk_r):
			covered = true
	t.check(not covered, "steady state: paper drawn under a live/remembered chunk")
	# The chunk waits to be (re)blitted: transparent terrain, so the underlay must cover it.
	r.built.erase(ck)
	(reg[0] as Image).fill_rect(Rect2i(cc.x * n, cc.y * n, n, n), Color(1, 0, 0))
	r.queued[ck] = true
	r.pending.push_back(ck)
	rec = PaperRecorder.new()
	r.draw_fog(rec, view, mx, my, 2.0, true)
	covered = false
	for e in rec.rects:
		if e[0] == paper and (e[1] as Rect2).grow(0.01).encloses(chunk_r):
			covered = true
	t.check(covered, "pending chunk %d (kind run at %s) has no paper under it: %d rects" % [ck, cc, rec.rects.size()])

# --- d) foreign marks only inside live vision -----------------------------------------------

class Recorder extends RefCounted:
	var circles: Array = []      # Vector2 centres
	var rects: Array = []        # Rect2
	var polys := 0
	var xforms: Array = []       # Vector2 origins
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
	func tile_pos_to_screen(tx: float, ty: float) -> Vector2:
		return Vector2(tx * ppt, ty * ppt)

func _has_point(pts: Array, p: Vector2) -> bool:
	for q: Vector2 in pts:
		if q.distance_to(p) < 0.01:
			return true
	return false

func test_mapfog_view_creature_marks_only_where_live(t) -> void:
	var s = _sim()
	var e = s.explore
	var h: Vector2i = s.hero_tile()
	for x in range(h.x, h.x + 201, 2):
		_hero_to(s, x, h.y)
	var hx: int = h.x + 200
	var live_t := Vector2i(posmod(hx + 3, Defs.WORLD_W), h.y + 2)
	var mem_t := Vector2i(posmod(h.x + 100, Defs.WORLD_W), h.y)
	var fog_t := Vector2i(posmod(h.x + Defs.WORLD_W / 2, Defs.WORLD_W), h.y)
	t.check(e.tile_state(live_t.x, live_t.y) == 2, "live spot is live")
	t.check(e.tile_state(mem_t.x, mem_t.y) == 1, "remembered spot is explored, not live")
	t.check(e.tile_state(fog_t.x, fog_t.y) == 0, "fog spot unexplored")
	for p in [live_t, mem_t, fog_t]:
		s.creatures.spawn(Defs.Creature.GRAZER, p)
	var v := FakeView.new()
	var o := Recorder.new()
	MapView.draw_marks(o, v, s, 0)
	var sp := func(p: Vector2i) -> Vector2:
		return v.tile_pos_to_screen((p.x * Defs.SUB + Defs.SUB / 2) / float(Defs.SUB), (p.y * Defs.SUB + Defs.SUB / 2) / float(Defs.SUB))
	t.check(_has_point(o.circles, sp.call(live_t)), "creature in live vision drawn")
	t.check(not _has_point(o.circles, sp.call(mem_t)), "creature on remembered land hidden")
	t.check(not _has_point(o.circles, sp.call(fog_t)), "creature in fog hidden")
	# own things still drawn: every building, every colonist outside, the hero
	var c = s.colony
	var miss_b := 0
	for b in c.buildings:
		if not o.rects.has(MapView.building_rect(v, b)):
			miss_b += 1
	t.check(c.buildings.size() > 0 and miss_b == 0, "buildings drawn (%d of %d missing)" % [miss_b, c.buildings.size()])
	var dot := maxf(2.0, v.ppt * 0.8)
	var miss_a := 0
	var out := 0
	for a in c.agents:
		if a.inside:
			continue
		out += 1
		var p: Vector2 = v.tile_pos_to_screen(a.x / float(Defs.SUB), a.y / float(Defs.SUB))
		if not o.rects.has(Rect2(p - Vector2(dot, dot) * 0.5, Vector2(dot, dot))):
			miss_a += 1
	t.check(out > 0 and miss_a == 0, "colonists drawn (%d of %d missing)" % [miss_a, out])
	var hp: Vector2 = v.tile_pos_to_screen(s.hero_x / float(Defs.SUB), s.hero_y / float(Defs.SUB))
	t.check(o.polys == 2 and _has_point(o.xforms, hp), "hero diamond drawn at the hero")   # integ4: light rim + diamond

# --- e) waypoints on the map view (scene tests: waypoint_at reads the viewport, the list needs _ready) ----

const Commands = preload("res://sim/commands.gd")

## Add a waypoint on tile (x, y) through the command queue; returns its id.
func _wp_add(s, x: int, y: int, nm: String) -> int:
	s.enqueue(Commands.waypoint_add(s.tick, x, y, nm, 0))
	s.step()
	return int(s.explore.waypoints[-1].id)

## A MapView under the tree, opened on the hero, one frame run.
func _map_view(t, s):
	var mv = MapView.new()
	t.root.add_child(mv)
	var h: Vector2i = s.hero_tile()
	mv.open(s, h.x, h.y)
	mv.update_frame(0.016)
	return mv

## Screen point in the middle of waypoint id's pin (where a click lands on it).
func _pin_pt(mv, s, id: int) -> Vector2:
	var w: Dictionary = s.explore.waypoint(id)
	return MapView.pin_rect(mv.tile_pos_to_screen(float(w.x) + 0.5, float(w.y) + 0.5), float(mv._wp_px())).get_center()

func scene_test_mapfog_view_waypoint_at_picks_visible_ignores_hidden(t) -> void:
	var s = _sim()
	var h: Vector2i = s.hero_tile()
	var a := _wp_add(s, h.x + 8, h.y, "Alpha")
	var b := _wp_add(s, h.x - 10, h.y, "Bravo")
	var c := _wp_add(s, h.x, h.y + 12, "Charlie")
	s.enqueue(Commands.waypoint_hide(s.tick, b, true))
	s.step()
	t.check(s.explore.waypoint(b).get("hidden", false), "Bravo hidden by the command")
	var mv = _map_view(t, s)
	t.check(mv.waypoint_at(_pin_pt(mv, s, a)) == a, "pin of Alpha -> its id %d (got %d)" % [a, mv.waypoint_at(_pin_pt(mv, s, a))])
	t.check(mv.waypoint_at(_pin_pt(mv, s, c)) == c, "pin of Charlie -> its id %d (got %d)" % [c, mv.waypoint_at(_pin_pt(mv, s, c))])
	t.check(mv.waypoint_at(_pin_pt(mv, s, b)) == 0, "hidden Bravo's pin -> 0 (got %d)" % mv.waypoint_at(_pin_pt(mv, s, b)))
	var far: Vector2 = mv.tile_pos_to_screen(float(h.x) + 40.5, float(h.y) - 30.5)
	t.check(mv.waypoint_at(far) == 0, "far from every pin -> 0 (got %d)" % mv.waypoint_at(far))
	s.enqueue(Commands.waypoint_hide(s.tick, b, false))
	s.step()
	t.check(mv.waypoint_at(_pin_pt(mv, s, b)) == b, "Bravo shown again -> its id %d (got %d)" % [b, mv.waypoint_at(_pin_pt(mv, s, b))])
	mv.queue_free()

## Lane late-clarity (QA F10): with a building in hand a right click just beside a pin, or on its clear corner,
## places (only the pin's drawn pixels count); the pin itself still opens the editor, and with nothing in hand the
## grown margin still helps.
func scene_test_mapfog_view_waypoint_hit_while_placing(t) -> void:
	var s = _sim()
	var h: Vector2i = s.hero_tile()
	var a := _wp_add(s, h.x + 8, h.y, "Pin")
	var mv = _map_view(t, s)
	var px := float(mv._wp_px())
	var r: Rect2 = MapView.pin_rect(mv.tile_pos_to_screen(float(h.x + 8) + 0.5, float(h.y) + 0.5), px)
	var beside := Vector2(r.position.x - 2.0, r.get_center().y)     # 2 px left of the pin: in the grown margin only
	var corner := r.position + Vector2(0.5, 0.5) * px               # WP_PIN row 0 col 0 is clear ('.')
	var body := r.position + Vector2(4.5, 6.5) * px                 # WP_PIN row 6 col 4 is fill ('o')
	t.check(mv.ghost.is_empty() and mv.waypoint_at(beside) == a and mv.waypoint_at(corner) == a,
		"nothing in hand: beside the pin and its corner -> edit (%d, %d)" % [mv.waypoint_at(beside), mv.waypoint_at(corner)])
	mv.ghost = ["campfire", Vector2i(h.x + 6, h.y - 2), true]
	t.check(mv.waypoint_at(beside) == 0, "building in hand: beside the pin -> 0, so main places (got %d)" % mv.waypoint_at(beside))
	t.check(mv.waypoint_at(corner) == 0, "building in hand: the pin's clear corner -> 0 (got %d)" % mv.waypoint_at(corner))
	t.check(mv.waypoint_at(body) == a, "building in hand: on the pin itself -> edit (got %d)" % mv.waypoint_at(body))
	# The QA case (1280x720: 1 screen px per pin pixel, map at 3 px a tile): a click 2 tiles left and 2 up of the
	# waypoint's tile is off the pin.
	var qa_pt: Vector2 = mv.tile_pos_to_screen(float(h.x + 6) + 0.5, float(h.y - 2) + 0.5)
	if px == 1.0 and is_equal_approx(mv.ppt, 3.0):
		t.check(mv.waypoint_at(qa_pt) == 0, "QA F10 click 2 tiles from the pin, building in hand -> places (got %d)" % mv.waypoint_at(qa_pt))
	else:
		print("waypoint_hit_while_placing: QA-case check needs 1 px pins at 3 px a tile (px %s, ppt %s)" % [px, mv.ppt])
	mv.ghost = []
	mv.queue_free()

func scene_test_mapfog_view_list_one_row_per_waypoint(t) -> void:
	var s = _sim()
	var h: Vector2i = s.hero_tile()
	_wp_add(s, h.x + 8, h.y, "Alpha")
	var b := _wp_add(s, h.x - 10, h.y, "Bravo")
	s.enqueue(Commands.waypoint_hide(s.tick, b, true))
	s.step()
	s.explore.knocked_out(h.x + 3, h.y + 4)
	var wps: Array = s.explore.waypoints
	var autos := wps.filter(func(w): return w.auto == "ko").size()
	t.check(wps.size() == 4 and autos == 1, "2 placed + the auto 'Last knocked out' + Home (%d, %d auto)" % [wps.size(), autos])
	var mv = _map_view(t, s)
	t.check(mv.waypoint_rows() == wps.size(), "one row per waypoint, hidden + auto included (%d rows, %d waypoints)" % [mv.waypoint_rows(), wps.size()])
	_wp_add(s, h.x, h.y + 12, "Charlie")
	mv.update_frame(0.016)
	t.check(mv.waypoint_rows() == 5 and mv.waypoint_rows() == s.explore.waypoints.size(), "a new waypoint adds a row (%d rows)" % mv.waypoint_rows())
	mv.queue_free()

## The minimap's "anything changed?" check caches the dots hash per (tick, applied commands, view, counts):
## the cached value must always equal a fresh scan, and a command applied while paused (same tick) must
## still change it.
func scene_test_mapfog_view_minimap_signature_cache_never_stale(t) -> void:
	var s = _sim()
	s.colony.add_colonists(20)
	var mm = Minimap.new()
	t.root.add_child(mm)
	mm.setup(s, null)
	mm._process(0.016)
	var stale := 0
	var changes := 0
	var last: int = mm._signature()
	for i in 400:
		s.step()
		mm._process(0.016)
		var a: int = mm._signature()
		var b: int = mm._signature()        # cached
		mm._dots_sim = null                 # force a fresh scan
		var f: int = mm._signature()
		if a != f or b != f:
			stale += 1
		if f != last:
			changes += 1
		last = f
	t.check(stale == 0, "cached signature differed from a fresh scan on %d of 400 ticks" % stale)
	t.check(changes > 0, "the signature never changed while colonists walked")
	# Paused: a building placed by a command, same tick.
	s.paused = true
	var h: Vector2i = s.hero_tile()
	var tick0: int = s.tick
	var n0: int = s.colony.buildings.size()
	var before: int = mm._signature()
	s.enqueue(Commands.waypoint_add(s.tick, h.x + 2, h.y + 2, "Paused", 1))
	s.apply_due()
	t.check(s.tick == tick0, "tick moved while paused")
	t.check(mm._signature() != before, "a command applied while paused did not change the signature")
	var rev: int = s.view_rev
	before = mm._signature()
	t.check(mm._signature() == before and s.view_rev == rev and s.colony.buildings.size() == n0, "signature unstable with nothing new")
	mm.queue_free()
