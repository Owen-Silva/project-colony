extends RefCounted
## Map view (M) + minimap tests. The stage 1B map view rendered blank (the Control was 0x0, so
## nothing it owned was drawn) while the picking tests passed: these check it actually draws.
## - scene_test_map_view_fills_screen / _regions_hold_terrain / _minimap_*: headless, every run.
## - scene_test_map_renders_pixels: needs a real renderer (windowed run, or xvfb in cloudtest);
##   prints a SKIP line in headless. It runs tests/map_probe.gd as a child Godot (frames have to
##   pass for anything to be drawn) and checks the captured frame: luma variance, terrain palette
##   colours and the hero mark, in the map view and in the minimap.

const Defs = preload("res://sim/defs.gd")
const MapView = preload("res://game/map_view.gd")
const Minimap = preload("res://game/minimap.gd")

func scene_test_map_view_fills_screen(t) -> void:
	var m = t._new_main()
	m.open_map()
	var mv = m.map_view
	var vs: Vector2 = mv.get_viewport_rect().size
	t.check(vs.x > 0 and vs.y > 0, "viewport has no size (%s)" % vs)
	t.check(mv.get_global_rect() == Rect2(Vector2.ZERO, vs), "map view rect %s, screen %s" % [mv.get_global_rect(), vs])
	for ch in mv.get_children():
		if ch is Control and not ch is Label:
			t.check((ch as Control).size == vs, "map view child %s is %s, screen %s" % [ch.get_class(), ch.size, vs])
		elif ch is Label:
			var r: Rect2 = (ch as Label).get_global_rect()          # bottom right, grows left and up (integ4)
			t.check(absf(r.end.x - (vs.x - 8.0)) < 1.0 and absf(r.end.y - (vs.y - 8.0)) < 1.0, "map hint not at the bottom right: %s in %s" % [r, vs])
	m.queue_free()

## The region images hold the World's terrain ids at the right texels (one texel per tile), checked
## on live tiles only (in vision now, so the map shows the world as it is): within 32 tiles of the
## hero, well inside its 40-tile vision disc, so every seed has plenty of them. Unexplored tiles
## are not blitted and remembered ones show last-seen terrain, so neither is compared.
func scene_test_map_regions_hold_terrain(t) -> void:
	var m = t._new_main()
	var s = m.sim
	m.open_map()
	var mv = m.map_view
	for i in 40:
		mv.update_frame(0.016)
		if mv.regions.pending.is_empty():
			break
	t.check(mv.chunks_built >= s.explored.size(), "built %d of %d explored chunks" % [mv.chunks_built, s.explored.size()])
	var ht: Vector2i = s.hero_tile()
	var bad := 0
	var n := 0
	var first_bad := ""
	for dy in range(-32, 33, 3):
		for dx in range(-32, 33, 3):
			if dx * dx + dy * dy > 32 * 32:
				continue
			var x := posmod(ht.x + dx, Defs.WORLD_W)
			var y := ht.y + dy
			if y < 0 or y >= Defs.WORLD_H or s.explore.tile_state(x, y) != 2:
				continue
			n += 1
			var texel: int = mv.regions.terrain_texel(x, y)
			if texel != int(s.world.tile(x, y)):
				bad += 1
				if first_bad == "":
					first_bad = " (first: tile %d,%d texel %d, world %d)" % [x, y, texel, int(s.world.tile(x, y))]
	t.check(n >= 60 and bad == 0, "%d of %d live tiles within 32 of the hero differ from the world%s" % [bad, n, first_bad])
	m.queue_free()

## The minimap sits top right inside the screen and shares the map view's region cache, which it
## fills while the map is closed.
func scene_test_minimap_setup(t) -> void:
	var m = t._new_main()
	var layer := CanvasLayer.new()
	m.add_child(layer)
	var mini = Minimap.new()
	layer.add_child(mini)
	mini.setup(m.sim, m.map_view)
	var vs: Vector2 = mini.get_viewport_rect().size
	var r: Rect2 = mini.get_global_rect()
	t.check(r.size == Minimap.SIZE, "minimap is %s" % r.size)
	t.check(absf(r.end.x - (vs.x - Minimap.MARGIN)) < 1.0 and absf(r.position.y - Minimap.TOP_OFFSET) < 1.0,
		"minimap not top right: %s in %s" % [r, vs])
	t.check(mini.regions == m.map_view.regions, "minimap did not share the map view's regions")
	mini._process(0.016)
	t.check(mini.regions.chunks_built > 0, "minimap built no terrain while the map is closed")
	var hp: Vector2 = mini.tile_pos_to_screen(m.sim.hero_x / float(Defs.SUB), m.sim.hero_y / float(Defs.SUB))
	t.check(hp.distance_to(r.size * 0.5) < 1.0, "hero not at the minimap centre: %s" % hp)
	# Own cache when there is no map view.
	var solo = Minimap.new()
	layer.add_child(solo)
	solo.setup(m.sim, null)
	t.check(solo.regions != m.map_view.regions and solo.regions.sim == m.sim, "map-less minimap has no own cache")
	m.queue_free()

## Pixel check of the real rendered frame (fails on a blank map). Real renderer only.
func scene_test_map_renders_pixels(t) -> void:
	if DisplayServer.get_name() == "headless":
		print("SKIP test_map.gd:scene_test_map_renders_pixels (headless has no renderer; run the runner windowed or through cloudtest)")
		return
	var out: Array = []
	var shot := ProjectSettings.globalize_path("user://map_probe.png")
	var code := OS.execute(OS.get_executable_path(), ["--path", ProjectSettings.globalize_path("res://"),
		"-s", "res://tests/map_probe.gd", "--resolution", "1280x720", "--", "--out=" + shot], out, true)
	var text := "\n".join(PackedStringArray(out))
	var lines := {}
	for line in text.split("\n"):
		if line.contains("SCRIPT ERROR") or line.begins_with("ERROR"):
			print("  probe: " + line)
		if line.begins_with("MAPPROBE "):
			print("  " + line)
			lines[line.get_slice(" ", 1)] = _fields(line)
	t.check(code == 0, "map probe exited %d" % code)
	for which in ["map", "minimap"]:
		var f: Dictionary = lines.get(which, {})
		t.check(f.get("ok", "0") == "1", "%s probe: no frame (%s)" % [which, f])
		if f.get("ok", "0") != "1":
			continue
		var big: bool = which == "map"
		t.check(float(f["var"]) > (150.0 if big else 80.0), "%s looks blank: luma variance %s" % [which, f["var"]])
		t.check(int(f.colors) >= 2, "%s shows %s terrain colours" % [which, f.colors])
		t.check(int(f.terrain_px) > (5000 if big else 500), "%s terrain pixels %s" % [which, f.terrain_px])
		t.check(int(f.hero) > 0, "%s: no hero mark" % which)
	print("  map probe shots: %s (+ _minimap)" % shot)

static func _fields(line: String) -> Dictionary:
	var d := {}
	for part in line.split(" "):
		var i := part.find("=")
		if i > 0:
			d[part.substr(0, i)] = part.substr(i + 1)
	return d
