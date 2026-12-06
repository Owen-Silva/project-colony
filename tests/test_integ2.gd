extends RefCounted
## Integration lane integ2 (2026-12-05): civs + break FX on top of perf / orders / simfix2-3.
## (1) civ land refuses a building before the gather / 8-tile / reach checks run;
## (2) the renderer's background WorldGen clears settlement land exactly like the sim's (byte-identical),
##     and a chunk cut with stale sites is never adopted;
## (3) a lifted object is drawn once (hidden in the static layer while break FX owns it), in main;
## (4) main's layer order: civ layer under the y-sort, break FX above it, under the colony view.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const World = preload("res://sim/world.gd")
const ChunkRenderer = preload("res://game/chunk_renderer.gd")
const T = Defs.Terrain

func _site_chunk(s: Dictionary) -> Vector2i:
	return Vector2i(posmod(int(s.x), Defs.WORLD_W) / Defs.CHUNK_SIZE, int(s.y) / Defs.CHUNK_SIZE)

func test_integ2_civ_land_refusal_comes_first(t) -> void:
	var a = Sim.new()
	a.new_game(77)
	var sid: int = a.civs.sets.keys()[0]
	var s: Dictionary = a.civs.sets[sid]
	var r: int = s.r
	a.colony.home = Vector2i(posmod(int(s.x) + r + 20, Defs.WORLD_W), int(s.y))   # test only: next to the site
	var want: String = "belongs to %s" % a.civs.civ_name(int(s.civ))
	# A woodcutter on cleared settlement land would also fail "no trees" / "only N trees": civ land wins.
	var e: String = a.colony.placement_error("woodcutter", int(s.x) + 2, int(s.y) + 2)
	t.check(e == want, "woodcutter on civ land: '%s'" % e)
	e = a.colony.placement_error("storage", int(s.x), int(s.y))
	t.check(e == want, "storage on civ land: '%s'" % e)

func scene_test_integ2_async_chunk_clears_civ_sites(t) -> void:
	var a = Sim.new()
	a.new_game(77)
	var raw = World.new(77)                        # the same world without civs
	var w = a.world
	var k := Vector2i(-1, -1)
	for sid in a.civs.sets:
		var c := _site_chunk(a.civs.sets[sid])
		if w.gen.generate_chunk(c.x, c.y) != raw.get_chunk(c.x, c.y):
			k = c
			break
	t.check(k.x >= 0, "a settlement chunk that clearing changes")
	if k.x < 0:
		return
	var want: PackedByteArray = w.gen.generate_chunk(k.x, k.y)
	w._cache.erase(w.chunk_key(k.x, k.y))
	var r = ChunkRenderer.new()
	t.root.add_child(r)
	r.world = w
	var at := (Vector2(k) + Vector2(0.5, 0.5)) * ChunkRenderer.CHUNK_PX
	r._pump_async(at.x, at.y, Vector2(100, 60))
	t.check(r._task >= 0 and r._task_key == k, "background task on the site chunk: %s" % r._task_key)
	r.drain_async()
	t.check(w.has_chunk(k.x, k.y), "site chunk adopted")
	t.check(w.get_chunk(k.x, k.y) == want, "background bytes equal the sim's WorldGen (settlement cleared)")
	t.check(w.get_chunk(k.x, k.y) != raw.get_chunk(k.x, k.y), "and differ from the raw terrain")
	# Sites replaced while a task runs (old-save placement): its bytes are dropped, not adopted.
	w._cache.erase(w.chunk_key(k.x, k.y))
	r._pump_async(at.x, at.y, Vector2(100, 60))
	t.check(r._task >= 0, "second task started")
	w.gen.civ_sites = w.gen.civ_sites.duplicate(true)
	r.drain_async()
	t.check(not w.has_chunk(k.x, k.y), "a chunk cut with stale sites is not adopted")
	r.queue_free()

func scene_test_integ2_main_layers_and_lift(t) -> void:
	var m = load("res://game/main.gd").new()
	m.show_title = false
	m.save_dir = t.tmp_dir + "test_saves/"
	t.root.add_child(m)
	t.check(m.civ_layer != null and m.break_fx != null and m.selection != null, "main has civ layer, break FX and selection")
	if m.civ_layer == null or m.break_fx == null:
		m.free()
		return
	var ci: int = m.civ_layer.get_index()
	var yi: int = m.ysort.get_index()
	var bi: int = m.break_fx.get_index()
	var vi: int = m.colony_view.get_index()
	t.check(m.civ_layer.get_parent() == m.break_fx.get_parent(), "same world root")
	t.check(ci == m.objects.get_index() + 1 and ci < yi, "civ layer right after objects, under the y-sort (%d, %d)" % [ci, yi])
	t.check(bi > yi and bi == vi - 1, "break FX above the y-sort, just under the colony view (%d, %d, %d)" % [bi, yi, vi])
	t.check(m.break_fx.ysort == m.ysort and m.break_fx.objects == m.objects, "break FX shares main's y-sort and object layer")
	m._process(0.05)
	m._process(0.05)
	# A lifted object is hidden in the static layer exactly once and comes back once.
	var ol = m.objects
	var before: int = ol.objects_drawn
	var tile := Vector2i(-1, -1)
	for k: Vector2i in ol._live:
		if not ol._live[k].get("ready", false):
			continue
		for ly in Defs.CHUNK_SIZE:
			for lx in Defs.CHUNK_SIZE:
				var wx: int = posmod(k.x * Defs.CHUNK_SIZE + lx, Defs.WORLD_W)
				var wy: int = k.y * Defs.CHUNK_SIZE + ly
				if m.sim.world.tile(wx, wy) == T.FOREST:
					tile = Vector2i(wx, wy)
					break
			if tile.x >= 0:
				break
		if tile.x >= 0:
			break
	if tile.x < 0:
		t.check(true, "no forest in the live chunks (nothing to lift)")
	else:
		var copies := 0
		for k: Vector2i in ol._live:
			if k.y == tile.y / Defs.CHUNK_SIZE and posmod(k.x, Defs.WORLD_WIDTH_CHUNKS) == tile.x / Defs.CHUNK_SIZE and ol._live[k].get("ready", false):
				copies += 1
		ol.set_hidden(tile.x, tile.y, true)
		t.check(ol.objects_drawn == before - copies, "lifted: %d -> %d (%d live copies)" % [before, ol.objects_drawn, copies])
		ol.set_hidden(tile.x, tile.y, true)
		t.check(ol.objects_drawn == before - copies, "lifting twice hides nothing more")
		ol.set_hidden(tile.x, tile.y, false)
		t.check(ol.objects_drawn == before, "handed back: count restored (%d)" % ol.objects_drawn)
	m.free()
