extends Node
## Lane v021-biomeview: proof shots that the map and the minimap show biomes, plus the map build costs.
##   <godot> --path . --seed=S --worldgen=2 --biome-shots=DIR --resolution 1280x720
## main.gd adds this node. Waits for the planet's looks to bake, finds the spot within ~900 tiles of the hero with
## the most biomes around it, teleports there, reveals a disc around it, then saves DIR/<seed>_<name>.png:
## world_1x (the minimap sits top right) and world_025x, minimap (the minimap crop, x3 nearest), map_3 and
## map_05 (the M map at 3 and 0.5 px per tile). Then prints BIOMESHOT cost lines and quits:
##   build: a fresh Regions builds every explored chunk around the spot; per-chunk usec (avg / max) and the
##   biome stamp's share; the worst single update() call at the minimap (1000 us) and map (3000 us) budgets.
##   palette: the worst refresh_palette() call while the palette re-measures the planet's looks.

const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const MapView = preload("res://game/map_view.gd")
const Biomes = preload("res://sim/biomes/biome_defs.gd")
const BiomeBake = preload("res://game/art/biome_bake.gd")

var main
var out_dir := ""
var _tag := ""

func _ready() -> void:
	DirAccess.make_dir_recursive_absolute(out_dir)
	get_viewport().gui_disable_input = true
	_run.call_deferred()

func _run() -> void:
	var sim = main.sim
	_tag = str(sim.seed)
	main.mouse_override = Vector2(-4000, -4000)
	await _wait(2.0)
	for i in 60:                                   # the landing bake (worker threads) swaps in when done
		var p = BiomeBake.current()
		if p != null and (p.gen1 or sim.world.gen_ver < 2 or p.baked.size() > 0) and main.chunks.get("_bake") == null:
			break
		await _wait(0.5)
	var spot := _spot(sim)
	var set: PackedByteArray = sim.world.biome_set() if sim.world.has_method("biome_set") else PackedByteArray()
	var names := []
	for b in set:
		names.append(Biomes.name_of(b))
	print("BIOMESHOT %s: gen %d, set %s, spot %s, biomes there %s" % [_tag, sim.world.gen_ver, names, spot,
		_names(_around(sim, spot.x, spot.y))])
	sim.enqueue(Commands.cheat(sim.tick, "tp", [spot.x, spot.y]))
	await _wait(1.0)
	var h: Vector2i = sim.hero_tile()
	sim.explore.reveal_disc(sim.world, h.x, h.y, 700)
	if main.minimap != null and main.minimap.regions != null:
		main.minimap.regions.reset(sim)
	await _wait(5.0)
	await _shot("world_1x", 1.0)
	if main.minimap != null:
		var r: Rect2 = main.minimap.get_global_rect()
		var img: Image = get_viewport().get_texture().get_image()
		var c := img.get_region(Rect2i(r))
		c.resize(c.get_width() * 3, c.get_height() * 3, Image.INTERPOLATE_NEAREST)
		_save(c, "minimap")
	await _shot("world_025x", 0.25)
	main.open_map()
	main.map_view.set_zoom_index(3)
	main.map_view.center_on(float(h.x), float(h.y))
	await _wait(4.0)
	await _shot("map_3", -1.0)
	main.map_view.set_zoom_index(0)
	main.map_view.center_on(float(h.x), float(h.y))
	await _wait(6.0)
	await _shot("map_05", -1.0)
	main.close_map()
	_bench(sim, h)
	print("BIOMESHOT done: " + out_dir)
	get_tree().quit()

## The land tile within ~900 tiles of the hero with the most distinct biomes in a 7x7 sample (96-tile spacing).
func _spot(sim) -> Vector2i:
	var h: Vector2i = sim.hero_tile()
	var best := h
	var most := -1
	for dy in range(-896, 897, 128):
		for dx in range(-896, 897, 128):
			var x := posmod(h.x + dx, Defs.WORLD_W)
			var y := clampi(h.y + dy, Defs.POLAR_BAND + 400, Defs.WORLD_H - 1 - Defs.POLAR_BAND - 400)
			var k: int = _around(sim, x, y).size()
			if k > most:
				most = k
				best = Vector2i(x, y)
	return best

func _around(sim, x: int, y: int) -> Dictionary:
	var seen := {}
	for j in range(-3, 4):
		for i in range(-3, 4):
			var tx := posmod(x + i * 96, Defs.WORLD_W)
			var ty := clampi(y + j * 96, 0, Defs.WORLD_H - 1)
			if sim.world.tile(tx, ty) != Defs.Terrain.WATER:
				seen[sim.world.biome(tx, ty)] = true
	return seen

func _names(d: Dictionary) -> Array:
	var out := []
	for b in d:
		out.append(Biomes.name_of(b))
	return out

func _bench(sim, h: Vector2i) -> void:
	var r = MapView.Regions.new()
	r.reset(sim)
	var t0 := Time.get_ticks_usec()
	var calls := 0
	while calls < 2000:
		r.update(h.x, h.y, 1000000)
		calls += 1
		if r.pending.is_empty():
			break
	var total := Time.get_ticks_usec() - t0
	var chunks: int = r.chunks_built
	var n := Defs.CHUNK_SIZE
	var wc := Defs.WORLD_WIDTH_CHUNKS
	var st_sum := 0
	var st_max := 0
	var mixed := 0
	for ck in r.built:
		var cx: int = ck % wc
		var cy: int = ck / wc
		var reg = r.regions.get(Vector2i(cx * n / MapView.REGION, cy * n / MapView.REGION))
		if reg == null:
			continue
		var bio: PackedByteArray = sim.world.biome_chunk(cx, cy)
		if bio.count(bio[0]) != bio.size():
			mixed += 1
		var s0 := Time.get_ticks_usec()
		r._stamp_biomes(reg[0], cx, cy, (cx * n) % MapView.REGION, (cy * n) % MapView.REGION, n)
		var d := Time.get_ticks_usec() - s0
		st_sum += d
		st_max = maxi(st_max, d)
	print("BIOMESHOT %s build: %d chunks in %d us (avg %.1f us/chunk incl. texture uploads), biome stamp avg %.1f us max %d us, mixed-biome chunks %d" % [
		_tag, chunks, total, float(total) / maxf(1.0, chunks), float(st_sum) / maxf(1.0, r.built.size()), st_max, mixed])
	for budget in [1000, 3000]:
		var r2 = MapView.Regions.new()
		r2.reset(sim)
		var worst := 0
		var over := 0
		var k := 0
		var times := []
		while k < 4000:
			var a := Time.get_ticks_usec()
			r2.update(h.x, h.y, budget)
			var d := Time.get_ticks_usec() - a
			times.append(d)
			worst = maxi(worst, d)
			if d > budget:
				over += 1
			k += 1
			if r2.pending.is_empty():
				break
		times.sort()
		print("BIOMESHOT %s budget %d: %d update calls, p50 %d us, p90 %d us, worst %d us, over budget %d" % [
			_tag, budget, k, times[times.size() / 2], times[times.size() * 9 / 10], worst, over])
	MapView._pal_planet = null
	MapView._pal_avg.clear()
	MapView._pal_known.clear()
	var pw := 0
	var pc := 0
	var ptot := 0
	while pc < 2000:
		var a := Time.get_ticks_usec()
		MapView.refresh_palette()
		var d := Time.get_ticks_usec() - a
		pw = maxi(pw, d)
		ptot += d
		pc += 1
		if MapView._pal_todo.is_empty() and MapView._pal_work.is_empty():
			break
	print("BIOMESHOT %s palette: %d calls, total %d us, worst call %d us" % [_tag, pc, ptot, pw])
	var img: Image = MapView.palette_texture().get_image()
	for b in sim.world.biome_set():
		var p = BiomeBake.current()
		var row: int = p.row_of[b] if p != null else 0
		print("BIOMESHOT %s row %s (row %d baked %s): open %s forest %s rock %s sand %s water %s" % [_tag, Biomes.name_of(b), row,
			p.baked[row] if p != null and row < p.baked.size() else false,
			img.get_pixel(Defs.Terrain.GRASS, b).to_html(false), img.get_pixel(Defs.Terrain.FOREST, b).to_html(false),
			img.get_pixel(Defs.Terrain.ROCK, b).to_html(false), img.get_pixel(Defs.Terrain.SAND, b).to_html(false),
			img.get_pixel(Defs.Terrain.WATER, b).to_html(false)])

func _wait(s: float) -> void:
	await get_tree().create_timer(s).timeout

func _shot(name: String, zoom: float) -> void:
	if zoom > 0.0 and main.zoom != zoom:
		main._set_zoom(zoom)
		await _wait(2.5)
	await RenderingServer.frame_post_draw
	_save(get_viewport().get_texture().get_image(), name)

func _save(img: Image, name: String) -> void:
	var p := out_dir.path_join("%s_%s.png" % [_tag, name])
	img.save_png(p)
	print("BIOMESHOT shot " + p)
