extends RefCounted
## Lane civs (view): game/civ_layer.gd draws other civilizations' settlements where they stand.
## Scene tests (tree up): a layer is built by hand (sim + a y-sort parent) for seed 77 and driven like
## main drives it (update_view with the camera in unwrapped world px), plus one check of main's hook.

const Defs = preload("res://sim/defs.gd")
const CD = preload("res://sim/civs/civ_defs.gd")
const Sim = preload("res://sim/sim.gd")
const CivLayer = preload("res://game/civ_layer.gd")

const VP := Vector2(960, 540)            # view in world px (1920x1080 at 2x)
const HOURS := 30 * 60 * 60              # sim ticks per game hour at 1x

## [layer, ysort, holder] under t.root; the caller frees the holder.
func _make(t, s) -> Array:
	var holder := Node2D.new()
	t.root.add_child(holder)
	var layer = CivLayer.new()
	holder.add_child(layer)
	var ys := Node2D.new()
	ys.y_sort_enabled = true
	holder.add_child(ys)
	layer.sim = s
	layer.ysort = ys
	layer.zoom = 2.0
	return [layer, ys, holder]

## Camera px (unwrapped x) at a tile's centre; floating origin snapped like main does.
func _go(layer, ux_tile: int, ty: int, frames: int = 1, dt: float = 1.0 / 60.0) -> Vector2:
	var cam := Vector2((ux_tile + 0.5) * Defs.TILE_PX, (ty + 0.5) * Defs.TILE_PX)
	var cpx := float(Defs.CHUNK_SIZE * Defs.TILE_PX)
	layer.set_origin(snappedf(cam.x, cpx), snappedf(cam.y, cpx))
	for i in frames:
		layer.update_view(cam.x, cam.y, VP, dt)
	return cam

func _first_sid(s) -> int:
	var ks: Array = s.civs.sets.keys()
	ks.sort()
	return ks[0]

func _town(layer, sid: int):
	return layer._towns.get(sid)

func scene_test_civs_layer_builds_first_settlement(t) -> void:
	var s = Sim.new()
	s.new_game(77)
	s.tick = 3 * HOURS
	var sid := _first_sid(s)
	var st: Dictionary = s.civs.sets[sid]
	var m := _make(t, s)
	var layer = m[0]
	var ys: Node2D = m[1]
	_go(layer, int(st.x), int(st.y))
	t.check(layer._towns.has(sid), "the settlement under the camera is in range")
	layer.flush()
	var lay: Dictionary = s.civs.layout(sid)
	var tw = _town(layer, sid)
	t.check(tw != null and tw.state == CivLayer.S_LIVE, "settlement built")
	t.check(layer.settlements_drawn >= 1 and layer.items_drawn > 0, "drawn: %d settlements, %d items" % [layer.settlements_drawn, layer.items_drawn])
	if tw == null or tw.rows == null:
		m[2].free()
		return
	var standing := 0
	for c in tw.rows.get_children():
		if c is CivLayer.Batch:
			standing += (c as CivLayer.Batch).items.size()
	t.check(standing >= lay.buildings.size() + lay.props.size(), "standing draws %d >= buildings %d + props %d" % [standing, lay.buildings.size(), lay.props.size()])
	var drawn_roads: int = lay.roads.size() if lay.get("roads_drawn", true) else 0   # camps only wear their paths
	t.check(tw.ground.items.size() >= drawn_roads, "ground draws %d >= drawn roads %d" % [tw.ground.items.size(), drawn_roads])
	t.check(tw.rows.get_parent() == ys and tw.rows.y_sort_enabled, "rows live in the y-sort parent")
	t.check(tw.ground.get_parent() == layer, "ground drawn in the layer itself (under the y-sort)")
	t.check(tw.on, "on screen at the camera")
	# a row's items sit at its foot line: a building's foot row holds it
	var b0: Array = lay.buildings[0]
	var sz: Vector2i = CD.ROLE_SIZE[b0[0]]
	var foot_row := int(b0[2]) + sz.y - 1 - int(st.y)
	var found := false
	for c in tw.rows.get_children():
		if c is CivLayer.Batch and is_equal_approx(c.position.y, float(foot_row * Defs.TILE_PX + CivLayer.ROW_FOOT)):
			found = true
	t.check(found, "first building recorded in its foot row %d" % foot_row)
	# re-asking the same stage rebuilds nothing; growth (a later tick) rebuilds and swaps in
	var key0: int = tw.key
	var rb0: int = layer.rebuilds
	layer.update_view(float(st.x) * 32.0, float(st.y) * 32.0, VP, CivLayer.LAYOUT_S + 0.01)
	t.check(layer.rebuilds == rb0 and layer.pending() == 0 and tw.key == key0, "same layout key: no rebuild")
	s.civs.life.rain_override = 100                 # lane civs2: growth is the civs' macro life now
	s.civs.advance_to(3 * HOURS + 4 * 216000)       # four good years
	var lay2: Dictionary = s.civs.layout(sid)
	t.check(int(lay2.key) != key0, "the settlement grew over four good years (key %d)" % key0)
	var n0: int = tw.count
	layer.update_view(float(st.x) * 32.0, float(st.y) * 32.0, VP, CivLayer.LAYOUT_S + 0.01)
	t.check(layer.rebuilds == rb0 + 1, "grown layout queued one rebuild")
	layer.flush()
	t.check(tw.key == int(lay2.key) and tw.job == null and tw.count != n0, "rebuild installed (%d -> %d draws)" % [n0, tw.count])
	m[2].free()

func scene_test_civs_layer_people_pooled_under_cap(t) -> void:
	var s = Sim.new()
	s.new_game(77)
	s.tick = 3 * HOURS
	# the biggest settlement (most buildings) wants more walkers than the cap
	var best := -1
	var nb := -1
	for sid in s.civs.sets:
		var n: int = s.civs.layout(sid).buildings.size()
		if n > nb:
			nb = n
			best = sid
	var m := _make(t, s)
	var layer = m[0]
	var ys: Node2D = m[1]
	var st: Dictionary = s.civs.sets[best]
	_go(layer, int(st.x), int(st.y))
	layer.flush()
	var seen_max := 0
	for i in 240:
		layer.update_view((float(st.x) + 0.5) * 32.0, (float(st.y) + 0.5) * 32.0, VP, 1.0 / 30.0)
		seen_max = maxi(seen_max, layer.people_active)
	t.check(seen_max > 0, "some walkers are out (%d)" % seen_max)
	t.check(seen_max <= CD.PEOPLE_MAX_VIEW, "walkers %d <= cap %d" % [seen_max, CD.PEOPLE_MAX_VIEW])
	var sprites := 0
	for c in ys.get_children():
		if c is Sprite2D:
			sprites += 1
	t.check(sprites <= CD.PEOPLE_MAX_VIEW, "walker sprites pooled: %d" % sprites)
	# a walker stays near its settlement (inside the site + a margin)
	var tw = _town(layer, best)
	var a: Vector2 = layer._anchor(tw)
	for w in tw.walkers:
		if w.spr.visible:
			t.check(w.spr.position.distance_to(a) < (tw.r + 4) * 32.0, "walker inside its site")
	# under 0.5x zoom nobody walks
	layer.zoom = 0.25
	layer.update_view((float(st.x) + 0.5) * 32.0, (float(st.y) + 0.5) * 32.0, VP * 8.0, 1.0 / 30.0)
	t.check(layer.people_active == 0, "no walkers below 0.5x (%d)" % layer.people_active)
	# walk away: everything returns to the pools, nothing new is created on the way back
	_go(layer, int(st.x) + 3000, int(st.y), 2)
	t.check(layer._towns.is_empty() and layer.settlements_drawn == 0, "released when far")
	t.check(layer._free_walkers.size() == CD.PEOPLE_MAX_VIEW, "walkers back in the pool")
	layer.zoom = 2.0
	_go(layer, int(st.x), int(st.y))
	layer.flush()
	var sprites2 := 0
	for c in ys.get_children():
		if c is Sprite2D:
			sprites2 += 1
	t.check(sprites2 == sprites, "no new walker sprites (%d vs %d)" % [sprites2, sprites])
	m[2].free()

func scene_test_civs_layer_far_from_civs_does_nothing(t) -> void:
	var s = Sim.new()
	s.new_game(77)
	var home: Vector2i = s.colony.home
	var w0: int = s.civs.work_count
	var m := _make(t, s)
	var layer = m[0]
	var ys: Node2D = m[1]
	_go(layer, home.x, home.y, 30, 0.1)
	layer.flush()
	t.check(layer._towns.is_empty(), "no settlement in range of the landing")
	t.check(s.civs.work_count == w0, "no growth evaluated (work_count %d -> %d)" % [w0, s.civs.work_count])
	t.check(layer.settlements_drawn == 0 and layer.items_drawn == 0 and ys.get_child_count() == 0, "nothing built")
	m[2].free()

## A settlement whose site crosses the E-W seam draws whole on the camera's side, from either side.
func scene_test_civs_layer_seam_settlement_on_camera_side(t) -> void:
	var s = Sim.new()
	s.new_game(77)
	var sid := _first_sid(s)
	var st: Dictionary = s.civs.sets[sid]
	st.x = 4                                          # move it onto the seam (site spans x < 0 and x > 0)
	var W := Defs.WORLD_W
	for cam_x in [W - 6, 9, W * 3 - 6]:               # west of the seam, east of it, three laps on
		var m := _make(t, s)
		var layer = m[0]
		var cam := _go(layer, cam_x, int(st.y))
		layer.flush()
		var tw = _town(layer, sid)
		t.check(tw != null and tw.count > 0, "seam settlement drawn (camera x %d)" % cam_x)
		if tw != null and tw.ground != null:
			var lo := INF
			var hi := -INF
			for it in tw.ground.items:
				var r: Rect2 = it[1]
				lo = minf(lo, tw.ground.position.x + r.position.x + layer.origin_x)
				hi = maxf(hi, tw.ground.position.x + r.end.x + layer.origin_x)
			var reach: float = (tw.r + 2) * 32.0
			t.check(lo > cam.x - reach - 400.0 and hi < cam.x + reach + 400.0,
				"drawn next to the camera (camera x %d: %.0f..%.0f px vs camera %.0f)" % [cam_x, lo, hi, cam.x])
			t.check(hi - lo < (tw.r * 2 + 4) * 32.0, "one piece, not split across the world (%.0f px wide)" % (hi - lo))
		m[2].free()

## main.gd's hook: the layer sits right after the object layer and is driven by main's frame.
func scene_test_civs_layer_main_hook(t) -> void:
	var m = load("res://game/main.gd").new()
	m.show_title = false
	m.save_dir = t.tmp_dir + "test_saves/"
	t.root.add_child(m)
	t.check(m.civ_layer != null, "main has a civ layer")
	if m.civ_layer != null:
		var wr: Node = m.civ_layer.get_parent()
		t.check(wr == m.objects.get_parent() and m.civ_layer.get_index() == m.objects.get_index() + 1, "added right after the object layer")
		t.check(m.civ_layer.get_index() < m.ysort.get_index(), "ground under the y-sorted world")
		m._process(0.05)
		m._process(0.05)
		t.check(m.civ_layer.sim == m.sim and m.civ_layer.ysort == m.ysort, "layer pulls sim + y-sort from main")
		m._reset_view()
		t.check(m.civ_layer._towns.is_empty(), "reset clears the layer")
	m.free()
