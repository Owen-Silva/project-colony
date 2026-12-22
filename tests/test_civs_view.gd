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

# --- Lane civs2: shrinking towns, ruins, the hover line ---------------------------------------------------

## The capital of the first human civ at tech >= 2 (windows, chimneys, walls): seed 77's town.
func _town_sid(s) -> int:
	for id in s.civs.civ_ids():
		var c: Dictionary = s.civs.civ(id)
		if String(c.species) == "human" and int(c.tech) >= 2:
			return int(c.capital)
	return _first_sid(s)

## Every standing draw of a town: [src Rect2, dst Rect2 in settlement-local px, from the derelict atlas].
func _standing(tw) -> Array:
	var out := []
	for c in tw.rows.get_children():
		if c is CivLayer.Batch:
			for it in (c as CivLayer.Batch).items:
				var d: Rect2 = it[1]
				out.append([it[0], Rect2(d.position + Vector2(0, c.position.y), d.size), it.size() > 3])
	return out

## Where building `b` of a layout is drawn with sprite `sp` (settlement-local px), and its door foot.
func _bdst(layer, tw, b: Array, sp: Dictionary) -> Array:
	var sz: Vector2i = CD.ROLE_SIZE[b[0]]
	var l: Vector2i = layer._local(tw, int(b[1]), int(b[2]))
	var foot := Vector2((l.x + sz.x * 0.5) * Defs.TILE_PX, (l.y + sz.y) * Defs.TILE_PX)
	var r: Rect2i = sp.rect
	return [Rect2(foot - Vector2(sp.origin), Vector2(r.size)), foot]

func _has_draw(draws: Array, src: Rect2, dst: Rect2, derelict: bool = false) -> bool:
	for d in draws:
		if d[0] == src and (d[1] as Rect2).position.is_equal_approx(dst.position) and bool(d[2]) == derelict:
			return true
	return false

## The town's derelict sprites (lane ruins: a separate atlas, {} when none is in use).
func _dsprites(tw) -> Dictionary:
	return tw.dart.get("sprites", {})

## A town that shrank keeps its outer houses standing EMPTY: each is drawn with its abandoned sprite
## ("<role>/<tech>/a", same size and place as the lived-in one), its windows give no night glow, its
## chimney no smoke, and no walker leaves its door. Lived-in houses keep all of it.
func scene_test_civs_layer_abandoned_houses(t) -> void:
	var s = Sim.new()
	s.new_game(77)
	var sid := _town_sid(s)
	var st: Dictionary = s.civs.sets[sid]
	var id := int(st.civ)
	var c = s.civs.life.civ[id]
	c.peak = maxi(int(c.peak), s.civs.life.pop_of(id) * 1000) * 3    # it was 3x bigger once
	var lay: Dictionary = s.civs.layout(sid)
	var occ := int(lay.get("occupied", lay.buildings.size()))
	t.check(occ > 0 and occ < lay.buildings.size(), "shrunk town: %d of %d buildings lived in" % [occ, lay.buildings.size()])
	var m := _make(t, s)
	var layer = m[0]
	_go(layer, int(st.x), int(st.y))
	layer.flush()
	var tw = _town(layer, sid)
	t.check(tw != null and tw.state == CivLayer.S_LIVE and tw.rows != null, "town built")
	if tw == null or tw.rows == null:
		m[2].free()
		return
	var sprites: Dictionary = tw.art.sprites
	var draws := _standing(tw)
	var tech := int(lay.tech)
	var abandoned_ok := 0
	var base_left := 0
	var want_emis := 0
	var want_smoke := 0
	var doors_abandoned: Array = []
	for i in lay.buildings.size():
		var b: Array = lay.buildings[i]
		var base: Dictionary = sprites.get("%s/%d" % [b[0], tech], {})
		if i < occ:
			want_emis += base.get("windows", []).size() + base.get("lights", []).size()
			want_smoke += base.get("smoke", []).size()
			continue
		var ab: Dictionary = _dsprites(tw).get("%s/%d/a" % [b[0], tech], {})
		var bd := _bdst(layer, tw, b, base)
		doors_abandoned.append(bd[1] + Vector2(0, 3))
		if _has_draw(draws, Rect2(base.rect), bd[0]):
			base_left += 1
		t.check(not ab.is_empty(), "abandoned sprite %s/%d/a in the derelict set" % [b[0], tech])
		if not ab.is_empty():
			t.check(Rect2i(ab.rect).size == Rect2i(base.rect).size and ab.origin == base.origin, "abandoned sprite = same size and origin as %s/%d" % [b[0], tech])
			t.check(ab.windows.is_empty() and ab.smoke.is_empty() and ab.lights.is_empty(), "abandoned sprite has no glass, smoke or fire")
			if _has_draw(draws, Rect2(ab.rect), _bdst(layer, tw, b, ab)[0], true):
				abandoned_ok += 1
	var n_ab: int = lay.buildings.size() - occ
	t.check(abandoned_ok == n_ab, "abandoned buildings drawn abandoned: %d of %d" % [abandoned_ok, n_ab])
	t.check(base_left == 0, "no abandoned building drawn lived-in (%d)" % base_left)
	for p: Array in lay.props:
		var ps: Dictionary = sprites.get("prop/" + String(p[0]), {})
		want_emis += ps.get("windows", []).size() + ps.get("lights", []).size()
		want_smoke += ps.get("smoke", []).size()
	t.check(tw.emis.items.size() <= want_emis, "glass/fire glow only from lived-in buildings and props: %d <= %d" % [tw.emis.items.size(), want_emis])
	t.check(tw.smoke.pts.size() <= mini(want_smoke, CivLayer.SMOKE_MAX), "smoke only from lived-in buildings and props: %d <= %d" % [tw.smoke.pts.size(), want_smoke])
	t.check(tw.emis.items.size() > 0 and tw.smoke.pts.size() > 0, "lived-in houses still glow and smoke (%d, %d)" % [tw.emis.items.size(), tw.smoke.pts.size()])
	var from_abandoned := 0
	for rt in tw.routes:
		var p0: Vector2 = (rt[0] as PackedVector2Array)[0]
		for dp: Vector2 in doors_abandoned:
			if p0.is_equal_approx(dp):
				from_abandoned += 1
	t.check(not tw.routes.is_empty() and from_abandoned == 0, "walkers use lived-in doors only (%d routes, %d from empty houses)" % [tw.routes.size(), from_abandoned])
	m[2].free()

## A fallen civ's town is ruins only: every building drawn as its ruin ("<role>/<tech>/r"), no fields,
## no smoke, no window or fire glow even at night, nobody walking; its walls broken.
func scene_test_civs_layer_ruins_only(t) -> void:
	var s = Sim.new()
	s.new_game(77)
	var sid := _town_sid(s)
	var st: Dictionary = s.civs.sets[sid]
	var id := int(st.civ)
	var c = s.civs.life.civ[id]
	var peak := maxi(int(c.peak), s.civs.life.pop_of(id) * 1000)
	s.civs.life.rain_civ[id] = 0
	c.ch = 1000
	c.ad = 5000
	c.el = 1500
	c.food = 0
	c.peak = peak
	s.civs.advance_to(10 * Defs.DAY_TICKS)
	var lay: Dictionary = s.civs.layout(sid)
	t.check(bool(lay.get("ruins", false)) and lay.buildings.size() > 0 and lay.fields.is_empty(), "fallen: ruins of %d buildings, no fields" % lay.buildings.size())
	var m := _make(t, s)
	var layer = m[0]
	_go(layer, int(st.x), int(st.y))
	layer.flush()
	var tw = _town(layer, sid)
	t.check(tw != null and tw.state == CivLayer.S_LIVE and tw.rows != null, "ruins built")
	if tw == null or tw.rows == null:
		m[2].free()
		return
	var sprites: Dictionary = tw.art.sprites
	var dsp := _dsprites(tw)
	var draws := _standing(tw)
	var tech := int(lay.tech)
	var ruined := 0
	var standing := 0
	for b: Array in lay.buildings:
		var base: Dictionary = sprites.get("%s/%d" % [b[0], tech], {})
		var ab: Dictionary = dsp.get("%s/%d/a" % [b[0], tech], {})
		if _has_draw(draws, Rect2(base.rect), _bdst(layer, tw, b, base)[0]) or (not ab.is_empty() and _has_draw(draws, Rect2(ab.rect), _bdst(layer, tw, b, ab)[0], true)):
			standing += 1
		if _ruin_drawn(layer, tw, draws, b, tech) != "":
			ruined += 1
	t.check(ruined == lay.buildings.size(), "every building drawn as a ruin: %d of %d" % [ruined, lay.buildings.size()])
	t.check(standing == 0, "no building drawn standing (%d)" % standing)
	var wk := int(lay.get("wall_kind", 0))
	if wk > 0 and not lay.walls.is_empty():
		var broken := 0
		for k in ["hr", "vr", "postr", "rubble"]:
			var ws: Dictionary = dsp.get("wall/%d/%s" % [wk, k], {})
			for d in draws:
				if not ws.is_empty() and d[0] == Rect2(ws.rect) and d[2]:
					broken += 1
		t.check(broken > 0, "the walls are broken (%d broken pieces of %d wall tiles)" % [broken, lay.walls.size()])
	for f in 3:
		var fs: Dictionary = sprites.get("ground/field/%d" % f, {})
		var nfd := 0
		for it in tw.ground.items:
			if not fs.is_empty() and it[0] == Rect2(Vector2(Rect2i(fs.rect).position), Vector2(32, 32)):
				nfd += 1
		t.check(nfd == 0, "no field %d drawn (%d)" % [f, nfd])
	layer.darkness = 1.0
	for i in 30:
		layer.update_view((float(st.x) + 0.5) * 32.0, (float(st.y) + 0.5) * 32.0, VP, 1.0 / 30.0)
	t.check(tw.emis.items.is_empty() and tw.lit.items.is_empty() and tw.fire.items.is_empty(), "no glow at night (%d glass, %d pools, %d fires)" % [tw.emis.items.size(), tw.lit.items.size(), tw.fire.items.size()])
	t.check(tw.smoke.pts.is_empty(), "no smoke (%d)" % tw.smoke.pts.size())
	t.check(tw.routes.is_empty() and tw.walkers.is_empty() and layer.people_active == 0, "nobody walks (%d routes, %d walkers)" % [tw.routes.size(), tw.walkers.size()])
	m[2].free()

## The live town falls while in view: the next layout re-ask swaps the ruins in (walkers, smoke, glow go).
func scene_test_civs_layer_fall_swaps_in_ruins(t) -> void:
	var s = Sim.new()
	s.new_game(77)
	var sid := _town_sid(s)
	var st: Dictionary = s.civs.sets[sid]
	var id := int(st.civ)
	var m := _make(t, s)
	var layer = m[0]
	_go(layer, int(st.x), int(st.y))
	layer.flush()
	var tw = _town(layer, sid)
	t.check(tw != null and not tw.routes.is_empty() and tw.smoke.pts.size() > 0, "a living town first")
	if tw == null:
		m[2].free()
		return
	var key0: int = tw.key
	var c = s.civs.life.civ[id]
	c.peak = maxi(int(c.peak), s.civs.life.pop_of(id) * 1000) * 2
	_go(layer, int(st.x), int(st.y), int(CivLayer.LAYOUT_S * 30.0) + 2, 1.0 / 30.0)   # one re-ask
	layer.flush()
	t.check(tw.key != key0 and int(s.civs.layout(sid).occupied) < s.civs.layout(sid).buildings.size(), "shrink rebuilt and swapped in (key %d -> %d)" % [key0, tw.key])
	s.civs.life.rain_civ[id] = 0
	c.ch = 1000
	c.ad = 5000
	c.el = 1500
	c.food = 0
	s.civs.advance_to(s.tick + 10 * Defs.DAY_TICKS)
	_go(layer, int(st.x), int(st.y), int(CivLayer.LAYOUT_S * 30.0) + 2, 1.0 / 30.0)
	layer.flush()
	t.check(bool(s.civs.layout(sid).ruins) and tw.key == int(s.civs.layout(sid).key), "fall rebuilt and swapped in")
	t.check(tw.routes.is_empty() and tw.walkers.is_empty() and tw.smoke.pts.is_empty() and tw.emis.items.is_empty(), "the ruins have no walkers, smoke or glow")
	m[2].free()

## Hovering a settlement site shows ONE line, settlement(sid).line, next to the cursor in the layer's own
## CanvasLayer (above the night grade, under the map and HUD); off the site, or with the map open, nothing.
func scene_test_civs_layer_hover_line(t) -> void:
	var s = Sim.new()
	s.new_game(77)
	var sid := _town_sid(s)
	var st: Dictionary = s.civs.sets[sid]
	var m := _make(t, s)
	var layer = m[0]
	var cam := _go(layer, int(st.x), int(st.y))
	layer.flush()
	var tw = _town(layer, sid)
	var a: Vector2 = layer._anchor(tw)
	layer.mouse_local = a + Vector2(0.5, 0.5) * Defs.TILE_PX + Vector2(Defs.TILE_PX * 2, Defs.TILE_PX)
	_go(layer, int(st.x), int(st.y), 2, CivLayer.REFRESH_S)
	var want: String = s.civs.settlement(sid).line
	var nm: String = s.civs.civ_name(int(st.civ))
	t.check(not s.trade.is_met(int(st.civ)) and layer.hover_text() == want.replace(nm, "a distant nation"), "not met: no name (lane ui-words): '%s'" % layer.hover_text())
	s.trade.meet(s, int(st.civ), "explored")
	_go(layer, int(st.x), int(st.y), 2, CivLayer.REFRESH_S)
	want = s.civs.settlement(sid).line
	t.check(want.contains(nm) and layer.hover_text() == want, "hover line '%s' == settlement line '%s'" % [layer.hover_text(), want])
	t.check(layer.hover_shown(), "hover label shown over the site")
	t.check(layer._hover_layer != null and layer._hover_layer.layer == CivLayer.GLOW_LAYER and not layer._hover_layer.follow_viewport_enabled, "own screen-space CanvasLayer above the grade, under map/HUD")
	# off the site (just past its radius): hidden
	layer.mouse_local = a + Vector2((tw.r + 3) * Defs.TILE_PX, 0)
	_go(layer, int(st.x), int(st.y), 2, CivLayer.REFRESH_S)
	t.check(not layer.hover_shown(), "hidden off the site ('%s')" % layer.hover_text())
	# back on it, then the map opens (main hides the world and stops driving the layer): hidden
	layer.mouse_local = a + Vector2(Defs.TILE_PX, 0)
	_go(layer, int(st.x), int(st.y), 2, CivLayer.REFRESH_S)
	t.check(layer.hover_shown(), "shown again on the site")
	(m[2] as Node2D).visible = false
	layer._process(0.016)
	t.check(not layer.hover_shown(), "hidden while the world is hidden (map view)")
	m[2].free()

# --- Lane ruins: lazy derelict art, ruin variety, worn streets ----------------------------------------------

## The derelict sprite drawn for building `b` ("<role>/<tech>/r<v>" or "/rb<v>"; "" none).
func _ruin_drawn(layer, tw, draws: Array, b: Array, tech: int) -> String:
	var dsp := _dsprites(tw)
	var pre := "%s/%d/r" % [b[0], tech]
	for n: String in dsp:
		if n.begins_with(pre):
			var sp: Dictionary = dsp[n]
			if _has_draw(draws, Rect2(sp.rect), _bdst(layer, tw, b, sp)[0], true):
				return n
	return ""

## Civ `id` falls (a starving year, as tools/civ_shots.gd does), 10 days on.
func _fall(s, id: int) -> void:
	var life = s.civs.life
	var c = life.civ[id]
	c.peak = maxi(int(c.peak), life.pop_of(id) * 1000)
	life.rain_civ[id] = 0
	c.ch = 1000
	c.ad = 5000
	c.el = 1500
	c.food = 0
	s.civs.advance_to(s.tick + 10 * Defs.DAY_TICKS)
	if life.alive(id):
		life._collapse(c, s.tick + 10 * Defs.DAY_TICKS, null)

## seed 77's town fallen and built by a fresh layer: [layer, holder, tw, lay] (tw null when it failed).
func _ruined_town(t) -> Array:
	var s = Sim.new()
	s.new_game(77)
	var sid := _town_sid(s)
	var st: Dictionary = s.civs.sets[sid]
	_fall(s, int(st.civ))
	var m := _make(t, s)
	_go(m[0], int(st.x), int(st.y))
	m[0].flush()
	return [m[0], m[2], _town(m[0], sid), s.civs.layout(sid)]

const DERELICT_NAME := "^(.*/(a|r\\d*|rb\\d+|hr|vr|postr|rubble|[wo]\\d+)|prop/(rubble|debris/.*|weeds/.*))$"

## The live atlas holds no derelict sprite; a living town uses no derelict set; when it falls its (style,
## tech) set is built (worker), cached, and every derelict draw comes from that set's own texture.
func scene_test_civs_layer_derelict_art_lazy(t) -> void:
	var s = Sim.new()
	s.new_game(77)
	var sid := -1                                   # a settlement every building of which is lived in
	var ks: Array = s.civs.sets.keys()
	ks.sort()
	for k in ks:
		var l0: Dictionary = s.civs.layout(k)
		if not l0.is_empty() and l0.buildings.size() >= 4 and not bool(l0.ruins) and int(l0.occupied) >= l0.buildings.size():
			sid = k
			break
	t.check(sid >= 0, "seed 77 has a fully lived-in settlement")
	if sid < 0:
		return
	var st: Dictionary = s.civs.sets[sid]
	var m := _make(t, s)
	var layer = m[0]
	_go(layer, int(st.x), int(st.y))
	layer.flush()
	var tw = _town(layer, sid)
	t.check(tw != null and tw.rows != null, "a living town first")
	if tw == null or tw.rows == null:
		m[2].free()
		return
	var re := RegEx.create_from_string(DERELICT_NAME)
	var bad := []
	for n: String in tw.art.sprites:
		if re.search(n) != null:
			bad.append(n)
	t.check(bad.is_empty(), "the live atlas holds no derelict sprite: %s" % str(bad.slice(0, 5)))
	var dn := 0
	for d in _standing(tw):
		dn += 1 if d[2] else 0
	for it in tw.ground.items:
		dn += 1 if it.size() > 3 else 0
	t.check(tw.dkey == -1 and tw.dart.is_empty() and dn == 0, "a living town uses no derelict set (key %d, %d draws)" % [tw.dkey, dn])
	_fall(s, int(st.civ))
	_go(layer, int(st.x), int(st.y), int(CivLayer.LAYOUT_S * 30.0) + 2, 1.0 / 30.0)
	layer.flush()
	var lay: Dictionary = s.civs.layout(sid)
	var k := int(tw.style) * 8 + clampi(int(lay.tech), 0, CD.TECH_MAX)
	t.check(bool(lay.ruins) and tw.key == int(lay.key), "fell and swapped in")
	t.check(tw.dkey == k and not tw.dart.is_empty() and int(tw.dart.get("tech", -1)) == int(lay.tech) and layer._art_lib()._dcache.get(k) == tw.dart,
		"its (style, tech) derelict set %d is built and cached (in use: %d)" % [k, tw.dkey])
	var wrong := 0
	dn = 0
	for c in tw.rows.get_children():
		if c is CivLayer.Batch:
			for it in (c as CivLayer.Batch).items:
				if it.size() > 3:
					dn += 1
					if (c as CivLayer.Batch).tex2 != tw.dart.tex:
						wrong += 1
	for it in tw.ground.items:
		if it.size() > 3 and tw.ground.tex2 != tw.dart.tex:
			wrong += 1
	t.check(dn > 0 and wrong == 0, "derelict draws use the set's texture (%d draws, %d wrong)" % [dn, wrong])
	m[2].free()

## The same world always ruins the same way (two fresh sims), and its ruins vary: collapse shapes differ
## between buildings of one kind; buildings round a fire spot are burned.
func scene_test_civs_layer_ruins_vary_and_repeat(t) -> void:
	var runs := []
	for r in 2:
		var a := _ruined_town(t)
		var tw = a[2]
		t.check(tw != null and tw.rows != null, "ruins built (run %d)" % r)
		if tw == null or tw.rows == null:
			a[1].free()
			return
		var layer = a[0]
		var lay: Dictionary = a[3]
		var draws := _standing(tw)
		var names := []
		for b: Array in lay.buildings:
			names.append(_ruin_drawn(layer, tw, draws, b, int(lay.tech)))
		var by_role := {}
		var burnt := 0
		for i in names.size():
			var role := String(lay.buildings[i][0])
			if not by_role.has(role):
				by_role[role] = {}
			by_role[role][names[i]] = int(by_role[role].get(names[i], 0)) + 1
			burnt += 1 if String(names[i]).contains("/rb") else 0
		runs.append([names, draws, tw.ground.items.duplicate(), by_role, burnt, layer._burn_spots(tw, lay), layer._count("RUIN_SHAPES")])
		a[1].free()
	t.check(runs[0][0] == runs[1][0] and runs[0][1] == runs[1][1] and runs[0][2] == runs[1][2], "same world, same ruins (buildings, standing draws, streets)")
	var names0: Array = runs[0][0]
	t.check(not names0.has(""), "every building drawn as a ruin (%d of %d)" % [names0.size() - names0.count(""), names0.size()])
	var varied := 0
	var roles := 0
	for role in runs[0][3]:
		var seen: Dictionary = runs[0][3][role]
		var n := 0
		for k in seen:
			n += int(seen[k])
		if n >= 4:
			roles += 1
			varied += 1 if seen.size() >= 2 else 0
	if int(runs[0][6]) > 1:
		t.check(roles > 0 and varied == roles, "collapse shapes vary within each kind of building (%d of %d kinds): %s" % [varied, roles, str(runs[0][3])])
	if not (runs[0][5] as Array).is_empty():
		t.check(int(runs[0][4]) > 0, "buildings round the town's fire spots are burned (%d)" % int(runs[0][4]))

## A ruin's streets are worn, overgrown or gone, with weeds and debris on them; a shrunk town's streets
## wear only near its empty houses (its plaza, among the lived-in ones, stays clean).
func scene_test_civs_layer_ruin_streets_worn(t) -> void:
	var a := _ruined_town(t)
	var tw = a[2]
	t.check(tw != null and tw.rows != null, "ruins built")
	if tw == null or tw.rows == null:
		a[1].free()
		return
	var lay: Dictionary = a[3]
	var live_road := 0
	var worn := 0
	for it in tw.ground.items:
		if it.size() > 3:
			worn += 1
		else:
			live_road += 1
	var tiles: int = lay.roads.size() + int(lay.plaza[2]) * int(lay.plaza[3]) if lay.get("plaza", []).size() >= 4 else lay.roads.size()
	t.check(live_road == 0 and worn > 0 and worn < tiles, "ruined streets: %d worn / overgrown tiles of %d, %d clean, the rest gone" % [worn, tiles, live_road])
	var dsp := _dsprites(tw)
	var props := 0
	for d in _standing(tw):
		if not d[2]:
			continue
		for n: String in dsp:
			if (n.begins_with("prop/weeds/") or n.begins_with("prop/debris/")) and Rect2(dsp[n].rect) == d[0]:
				props += 1
	t.check(props > 0, "weeds and debris on the ruined streets (%d)" % props)
	a[1].free()
	# a shrunk town
	var s = Sim.new()
	s.new_game(77)
	var sid := _town_sid(s)
	var st: Dictionary = s.civs.sets[sid]
	var c = s.civs.life.civ[int(st.civ)]
	c.peak = maxi(int(c.peak), s.civs.life.pop_of(int(st.civ)) * 1000) * 3
	var m := _make(t, s)
	_go(m[0], int(st.x), int(st.y))
	m[0].flush()
	var tw2 = _town(m[0], sid)
	var lay2: Dictionary = s.civs.layout(sid)
	t.check(tw2 != null and tw2.rows != null and int(lay2.occupied) < lay2.buildings.size(), "shrunk town built")
	if tw2 == null or tw2.rows == null:
		m[2].free()
		return
	var plaza_src: Rect2i = tw2.art.sprites["ground/plaza"].rect
	var worn2 := 0
	var plaza_worn := 0
	var plaza_live := 0
	for it in tw2.ground.items:
		if it.size() > 3:
			worn2 += 1
			for v in m[0]._count("WEAR_N"):
				var pw: Dictionary = _dsprites(tw2).get("ground/plaza/w%d" % v, {})
				if not pw.is_empty() and it[0] == Rect2(Vector2(Rect2i(pw.rect).position), Vector2(32, 32)):
					plaza_worn += 1
		elif it[0] == Rect2(Vector2(plaza_src.position), Vector2(32, 32)):
			plaza_live += 1
	t.check(worn2 > 0 and plaza_worn == 0 and plaza_live > 0, "shrunk town: %d worn street tiles near its empty houses, plaza clean (%d clean, %d worn)" % [worn2, plaza_live, plaza_worn])
	m[2].free()
