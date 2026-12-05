extends Node
## Stage 1B: the run is at NIGHT (starts at dusk) on Hard with 3 shelters + 3 campfires lit,
## grazer herds, natural night stalkers, a storm from 35% to ~68%, and the map view open from
## 55% to 70% (panning, zooming). --shot saves night/storm/creature/map/title screenshots.
## --bench[=seconds]: a scripted colony on the east-west seam (storage, woodcutter, quarry,
## forager, sawmill, all staffed, 12 colonists) running at 3x. The hero watches it for the
## first half, then walks the old streaming route (east, zoomed out) while the colony keeps
## running. Prints one BENCH line (FPS, 1%-low, worst frame, worst/avg sim tick, production)
## and quits. --shot also saves a screenshot of the colony and one zoomed out (causes a hitch:
## don't use --shot for the numbers). Setup goes through commands like a player; only the
## construction is finished instantly (debug_complete) so the chain runs from the start.

const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const T = Defs.Terrain

var main
var seconds := 40.0
var shot := false
var _proc_ms := 0.0
var _draws := 0.0
var _rcpu := 0.0                # ms: render CPU (viewport + frame setup), summed
var _rgpu := 0.0                # ms: render GPU, summed
var _canvas := 0.0
var off := PackedStringArray()   # --bench-off=night,chunks,ysort,...: hide these main members (find the frame cost)
var ab := ""                     # --bench-ab=<node>: hide it every other second; prints avg frame ms shown vs hidden
var _ab_ms := [0.0, 0.0]
var _ab_n := [0, 0]
var fixed_zoom := 0.0          # --bench-zoom=Z: whole run at one zoom, no map phase (per-zoom FPS)
var _t := 0.0
var _deltas := PackedFloat32Array()
var _start_laps := 0
var _crossed := false
var _ids := {}
var hudcheck := ""               # --bench-hudcheck=DIR: compare the cached colony HUD with live drawing (pixels + PNGs)
var _hc_step := 0
var _hc_wait := 0
var _hc_img: Image
# Spike hunt: one record per measured frame (the delta that ended it + main._process parts of the frame before).
var _rec: Array = []
var _prev_prof := {}
var _prev_built := 0
var _prev_obj := 0
var _prev_static := 0.0

const WARMUP := 2.0
const COLONISTS := 12

## (fraction of the run, move dir, zoom)
const ROUTE := [
	[0.00, Vector2i(0, 0), 3],
	[0.25, Vector2i(0, 0), 2],      # colony in view, zoomed out a step
	[0.70, Vector2i(1, 0), 2],      # (after the map view) walk east at 3x, colony keeps running
	[0.80, Vector2i(1, -1), 1],     # zoomed all the way out: most chunks on screen
	[0.90, Vector2i(-1, 1), 1],
	[1.00, Vector2i(0, 0), 1],
]
const MAP_FROM := 0.55
const MAP_TO := 0.70
const STORM_AT := 0.35
const SHOTS := [[0.30, "bench_night"], [0.45, "bench_storm"], [0.53, "bench_creature"], [0.66, "bench_map"], [0.985, "bench_title"]]
var _shots_done := {}
var _storm_done := false
var _stalker_done := false
var _max_creatures := 0
var _max_stalkers := 0
var _max_lights := 0
var _map_frames := 0
var _storm_frames := 0

func _ready() -> void:
	_start_laps = main.laps
	RenderingServer.viewport_set_measure_render_time(get_viewport().get_viewport_rid(), true)
	for n in off:
		var node = main.get(n)
		if n == "hud_hidden":
			main.hud_hidden = true
		if n.ends_with(".root") and main.get(n.trim_suffix(".root")) != null:
			main.get(n.trim_suffix(".root")).root.visible = false
		if n.contains(":"):
			var parts := n.split(":")
			main.get(parts[0]).get(parts[1]).visible = false
		if n == "minimap_off":
			main.prefs.minimap = false
		if node is CanvasItem or node is CanvasLayer:
			node.visible = false
			print("BENCH off: " + n)
	var sim = main.sim
	var c = sim.colony
	var h: Vector2i = c.home
	sim.enqueue(Commands.set_difficulty(sim.tick, Defs.Difficulty.HARD))
	_ids = build_colony(sim, COLONISTS)
	sim.enqueue(Commands.set_speed(sim.tick, 3))
	sim.day_time = Defs.NIGHT_START - 30 * 12          # dusk: the whole run is night
	var gp := _nearest(sim, [T.GRASS], h + Vector2i(10, -8))
	for i in 3:                                      # two herds close by (on top of natural ones)
		sim.creatures.spawn(Defs.Creature.GRAZER, gp + Vector2i(i, 0))
		sim.creatures.spawn(Defs.Creature.GRAZER, gp + Vector2i(-12 + i, 14))
	print("BENCH start: %.0f s, renderer %s, colony %s at home %s" % [seconds, main.renderer_name(), _ids.keys(), h])

## Nearest tile of any of these terrains within 40 tiles (else `from`).
## The stage 2 bench colony (also used by tools/game_shots.gd): every building kind, finished,
## staffed (2 workers where it takes any), stocked for every production chain, a herd in the ranch.
## Returns kind -> building id for the staffed ones.
static func build_colony(sim, colonists: int) -> Dictionary:
	var c = sim.colony
	var h: Vector2i = c.home
	var ids := {}
	var plan := [
		["storage", h], ["warehouse", h],
		["shelter", h], ["shelter", h], ["house", h], ["house", h], ["stone_house", h],
		["campfire", h], ["campfire", h + Vector2i(8, 4)], ["campfire", h + Vector2i(-6, -6)],
		["sawmill", h], ["mill", h], ["bakery", h], ["weaver", h], ["mason", h],
		["farm", h + Vector2i(-8, 6)], ["ranch", h + Vector2i(10, -6)],
		["woodcutter", _nearest(sim, [T.FOREST], h)],
		["quarry", _nearest(sim, [T.ROCK, T.BOULDER], h)],
		["forager", _nearest(sim, [T.BUSH], h)],
	]
	for e in plan:
		var p := _spot(sim, e[0], e[1])
		if p.x < 0:
			print("BENCH warning: no spot for ", e[0])
			continue
		var id: int = c.next_id
		sim.enqueue(Commands.place(sim.tick, e[0], p.x, p.y))
		sim.step()
		var b = c.building(id)
		if b != null:
			c.debug_complete(id)
			if Defs.BUILDINGS[e[0]].cap > 0 and not ids.has(e[0]):
				ids[e[0]] = id
			if e[0] == "ranch":
				b.herd = 7                             # a flock in the pen from the start (view + wool)
	c.add_colonists(colonists - c.population())
	for k in ids:
		sim.enqueue(Commands.set_workers(sim.tick, ids[k], 2))
	for g in [["wheat", 30], ["wool", 20], ["flour", 10], ["planks", 40], ["stone", 40], ["logs", 40], ["food", 40]]:
		sim.enqueue(Commands.cheat(sim.tick, "give", g))
	return ids

static func _nearest(sim, types: Array, from: Vector2i) -> Vector2i:
	for r in 40:
		for oy in range(-r, r + 1):
			for ox in range(-r, r + 1):
				if maxi(absi(ox), absi(oy)) == r and types.has(sim.world.tile(from.x + ox, from.y + oy)):
					return Vector2i(posmod(from.x + ox, Defs.WORLD_W), from.y + oy)
	return from

## A valid spot near `near` with a free walkway ring around the footprint.
static func _spot(sim, kind: String, near: Vector2i) -> Vector2i:
	var sz: Vector2i = Defs.BUILDINGS[kind].size
	for r in range(2, 30):
		for oy in range(-r, r + 1):
			for ox in range(-r, r + 1):
				if maxi(absi(ox), absi(oy)) != r:
					continue
				var x := posmod(near.x + ox, Defs.WORLD_W)
				var y := near.y + oy
				if sim.placement_error(kind, x, y) != "":
					continue
				var ok := true
				for ry in range(-1, sz.y + 1):
					for rx in range(-1, sz.x + 1):
						if sim.world.blocked.has(Defs.tkey(x + rx, y + ry)) or not sim.world.passable(x + rx, y + ry):
							ok = false
				if ok:
					return Vector2i(x, y)
	return Vector2i(-1, -1)

func _ab_node():
	if ab.contains(":"):
		var parts := ab.split(":")
		return main.get(parts[0]).get(parts[1])
	if ab.ends_with(".root"):
		return main.get(ab.trim_suffix(".root")).root
	return main.get(ab)

func _t_meas() -> float:
	var t := 0.0
	for d in _deltas:
		t += d
	return t

func _process(delta: float) -> void:
	_t += delta
	if _t > WARMUP:
		_deltas.append(delta)
		if ab != "":
			var node = _ab_node()
			if node != null:
				var bin := 0 if node.visible else 1          # the state the frame just timed was drawn in
				_ab_ms[bin] += delta * 1000.0
				_ab_n[bin] += 1
				node.visible = int(_t * 2.0) % 2 == 0          # flip every half second
		_proc_ms += Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0
		_draws += Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)
		var vp := get_viewport().get_viewport_rid()
		_rcpu += RenderingServer.viewport_get_measured_render_time_cpu(vp) + RenderingServer.get_frame_setup_time_cpu()
		_rgpu += RenderingServer.viewport_get_measured_render_time_gpu(vp)
		_canvas += Performance.get_monitor(Performance.RENDER_TOTAL_OBJECTS_IN_FRAME)
		_record(delta)
	var f := _t / seconds
	for step in ROUTE:
		if f >= step[0]:
			main.move_override = _unstick(step[1], delta)
			var z: float = fixed_zoom if fixed_zoom > 0.0 else float(step[2])
			if main.zoom != z:
				main._set_zoom(z)
	var sim = main.sim
	if not _storm_done and f >= STORM_AT:
		_storm_done = true
		sim.debug_storm(30 * 40)                       # 40 game s = ~13 s at 3x
	if not _stalker_done and f >= 0.5:
		_stalker_done = true                           # one guaranteed on screen for the shot
		var ht: Vector2i = sim.hero_tile()
		sim.creatures.spawn(Defs.Creature.STALKER, _nearest(sim, [T.GRASS, T.FOREST], ht + Vector2i(9, -3)))
	if fixed_zoom <= 0.0 and f >= MAP_FROM and f < MAP_TO and not main.map_view.visible:
		main.open_map()
	if f >= MAP_TO and main.map_view.visible:
		main.close_map()
	if main.map_view.visible:
		_map_frames += 1
		main.map_view.drag(Vector2(-40.0 * delta, 12.0 * delta))
		if f >= 0.62 and main.map_view.ppt > 2.0:
			main.map_view.zoom_at(main.map_view.size * 0.5, -1)
	if sim.storm_t > 0:
		_storm_frames += 1
	_max_creatures = maxi(_max_creatures, sim.creatures.list.size())
	_max_stalkers = maxi(_max_stalkers, sim.creatures.count(Defs.Creature.STALKER))
	_max_lights = maxi(_max_lights, main.night.light_count)
	if shot:
		for e in SHOTS:
			if f >= e[0] and not _shots_done.has(e[1]):
				_shots_done[e[1]] = true
				if e[1] == "bench_title":
					main.title.open()
					main.playing = false
					continue
				_save_shot(e[1])
		if _shots_done.has("bench_title") and not _shots_done.has("bench_title_saved") and f >= 0.995:
			_shots_done["bench_title_saved"] = true
			_save_shot("bench_title")
	if hudcheck != "" and f >= 0.3:
		_hud_check()
	if main.laps != _start_laps:
		_crossed = true
	if _t >= seconds:
		_finish()

## Cached vs live colony HUD, same frame content: world + grade hidden and the sim paused (so nothing
## behind or inside the HUD moves), 4 frames each way, then the two images are compared pixel by pixel.
func _hud_check() -> void:
	var hc = main.hud_colony
	if _hc_wait > 0:
		_hc_wait -= 1
		return
	match _hc_step:
		0:
			var full := get_viewport().get_texture().get_image()
			full.save_png(hudcheck.path_join("hud_ingame_cached.png"))
			main.sim.paused = true
			main.world_root.modulate.a = 0.0
			main.night.visible = false
			hc.set_cache(true)
			_hc_wait = 4
		1:
			_hc_img = get_viewport().get_texture().get_image()
			hc.set_cache(false)
			_hc_wait = 4
		2:
			var live := get_viewport().get_texture().get_image()
			var diff := 0
			var maxd := 0.0
			for y in live.get_height():
				for x in live.get_width():
					var a := _hc_img.get_pixel(x, y)
					var b := live.get_pixel(x, y)
					var d := maxf(maxf(absf(a.r - b.r), absf(a.g - b.g)), absf(a.b - b.b)) * 255.0
					if d > 0.5:
						diff += 1
						maxd = maxf(maxd, d)
			_hc_img.save_png(hudcheck.path_join("hud_cached.png"))
			live.save_png(hudcheck.path_join("hud_live.png"))
			print("BENCH hudcheck: size=%dx%d differing_px=%d max_channel_diff=%.0f/255 cache_renders=%d" % [
				live.get_width(), live.get_height(), diff, maxd, hc.cache_renders])
			hc.set_cache(true)
			main.sim.paused = false
			main.world_root.modulate.a = 1.0
			main.night.visible = true
			hudcheck = ""
	_hc_step += 1

func _save_shot(name: String) -> void:
	var p := "user://%s.png" % name
	get_viewport().get_texture().get_image().save_png(p)
	print("BENCH screenshot: " + ProjectSettings.globalize_path(p))

## If the hero is stuck against a building/water/mountain, turn (8 headings) so the walk
## keeps streaming new chunks instead of standing still.
var _turn := 0
var _stuck_t := 0.0
var _last_px := Vector2.ZERO
func _unstick(dir: Vector2i, delta: float) -> Vector2i:
	if dir == Vector2i.ZERO:
		return dir
	var dirs := [Vector2i(1, 0), Vector2i(1, 1), Vector2i(0, 1), Vector2i(-1, 1), Vector2i(-1, 0), Vector2i(-1, -1), Vector2i(0, -1), Vector2i(1, -1)]
	if main.render_px.distance_to(_last_px) < 0.5:
		_stuck_t += delta
		if _stuck_t > 0.3:
			_stuck_t = 0.0
			_turn += 1
	else:
		_stuck_t = 0.0
	_last_px = main.render_px
	return dirs[(dirs.find(dir) + _turn) % 8]

static func _kinds(c) -> Dictionary:
	var out := {}
	for b in c.buildings:
		out[b.kind] = int(out.get(b.kind, 0)) + 1
	return out

## Per frame: which parts of main._process ran long (usec since the last frame), chunk / object builds, process + render ms.
func _record(delta: float) -> void:
	var parts := {}
	for k in main.prof:
		var v: int = int(main.prof[k]) - int(_prev_prof.get(k, 0))
		if v > 500:
			parts[k] = v
	_prev_prof = main.prof.duplicate()
	var built: int = main.chunks.built_total
	var obj: int = int(main.objects.get("rebuilds")) if main.objects.get("rebuilds") != null else 0
	var mem := Performance.get_monitor(Performance.MEMORY_STATIC)
	_rec.append([delta * 1000.0, Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0,
		RenderingServer.viewport_get_measured_render_time_gpu(get_viewport().get_viewport_rid()),
		built - _prev_built, obj - _prev_obj, parts, (mem - _prev_static) / 1024.0])
	_prev_built = built
	_prev_obj = obj
	_prev_static = mem

## Frame-time distribution (percentiles + buckets) and the 12 worst frames with what ran in the frame before them.
func _print_spikes() -> void:
	var ms := PackedFloat32Array()
	for r in _rec:
		ms.append(r[0])
	var s := ms.duplicate()
	s.sort()
	var n := s.size()
	if n == 0:
		return
	var pc := func(p: float) -> float: return s[clampi(int(p * n), 0, n - 1)]
	print("BENCH dist ms: p50=%.2f p90=%.2f p99=%.2f p99.9=%.2f max=%.2f" % [pc.call(0.5), pc.call(0.9), pc.call(0.99), pc.call(0.999), s[n - 1]])
	var edges := [4.0, 5.0, 6.0, 8.0, 10.0, 12.0, 16.0, 20.0, 33.0, 1e9]
	var cnt := []
	cnt.resize(edges.size())
	cnt.fill(0)
	for v in s:
		for i in edges.size():
			if v < edges[i]:
				cnt[i] += 1
				break
	var parts := PackedStringArray()
	var lo := 0.0
	for i in edges.size():
		parts.append("%s-%s:%d" % [str(lo), "inf" if edges[i] > 1e8 else str(edges[i]), cnt[i]])
		lo = edges[i]
	print("BENCH hist ms: " + " ".join(parts))
	var idx := range(n)
	idx.sort_custom(func(a, b): return ms[a] > ms[b])
	for j in mini(12, n):
		var i: int = idx[j]
		var r: Array = _rec[i]
		var before: Array = _rec[i - 1] if i > 0 else r
		print("BENCH spike #%d frame=%d dt=%.2f ms | prev: proc=%.2f gpu=%.2f chunks+%d obj+%d parts_us=%s | this: proc=%.2f gpu=%.2f chunks+%d obj+%d parts_us=%s mem_kb=%+.0f" % [
			j + 1, i, r[0], before[1], before[2], before[3], before[4], JSON.stringify(before[5]),
			r[1], r[2], r[3], r[4], JSON.stringify(r[5]), r[6]])

func _finish() -> void:
	_print_spikes()
	set_process(false)
	var n := _deltas.size()
	var total := 0.0
	for d in _deltas:
		total += d
	var sorted := _deltas.duplicate()
	sorted.sort()
	var k := maxi(1, n / 100)
	var worst_sum := 0.0
	for i in range(n - k, n):
		worst_sum += sorted[i]
	var t: Vector2i = main.sim.hero_tile()
	var c = main.sim.colony
	var clk = main.clock
	print("BENCH result: renderer=%s avg_fps=%.1f low1_fps=%.1f worst_frame_ms=%.2f worst_tick_ms=%.2f avg_tick_ms=%.3f ticks=%d worst_chunk_gen_ms=%.2f worst_chunk_build_ms=%.2f chunks_built=%d frames=%d seam_crossed=%s hero_tile=%d,%d" % [
		main.renderer_name(), n / total, k / worst_sum, sorted[n - 1] * 1000.0,
		clk.worst_step_usec / 1000.0, clk.step_usec_total / 1000.0 / maxi(1, clk.steps_total), clk.steps_total,
		main.chunks.worst_gen_ms, main.chunks.worst_build_ms, main.chunks.built_total, n,
		str(_crossed), t.x, t.y])
	print("BENCH colony: colonists=%d buildings=%d produced logs=%d stone=%d food=%d planks=%d stock=%s hunger=%d diffs=%d" % [
		c.population(), c.buildings.size(), c.produced[0], c.produced[1], c.produced[2], c.produced[3],
		str(c.stock), c.hunger, main.sim.world.diff_count()])
	var art = load("res://game/art/art.gd").get_set()
	var ch = main.chunks
	var nf := maxf(1.0, _deltas.size())
	var pr := {}
	for pk in main.prof:
		pr[pk] = snappedf(main.prof[pk] / 1000.0 / nf, 0.001)
	pr["render_cpu"] = snappedf(_rcpu / nf, 0.001)
	pr["render_gpu"] = snappedf(_rgpu / nf, 0.001)
	pr["frame"] = snappedf(1000.0 * _t_meas() / nf, 0.001)
	print("BENCH prof (ms per frame): " + JSON.stringify(pr))
	if ab != "":
		print("BENCH ab %s: shown %.3f ms (%d frames), hidden %.3f ms (%d frames)" % [ab, _ab_ms[0] / maxf(1, _ab_n[0]), _ab_n[0],
			_ab_ms[1] / maxf(1, _ab_n[1]), _ab_n[1]])
	print("BENCH art2: zoom=%s art_build_ms=%.0f objects_drawn=%d worst_object_chunk_ms=%.2f avg_terrain_chunk_ms=%.2f avg_process_ms=%.2f avg_draw_calls=%.0f buildings=%s" % [
		str(main.zoom), float(art.ms.get("total", 0.0)), main.objects.objects_drawn, main.objects.worst_build_ms,
		ch.build_ms_total / maxf(1.0, ch.built_total), _proc_ms / nf, _draws / nf, JSON.stringify(_kinds(c))])
	print("BENCH 1B: lights_mode=%s max_lights=%d max_creatures=%d max_stalkers=%d storm_frames=%d map_frames=%d map_chunks=%d night=%s colonists=%d sheltered=%d downed=%d hero_hp=%d" % [
		main.night.mode, _max_lights, _max_creatures, _max_stalkers, _storm_frames, _map_frames, main.map_view.chunks_built,
		str(main.sim.is_night()), c.population(), c.sheltered_count(), c.downed_count(), main.sim.hero_hp])
	get_tree().quit()
