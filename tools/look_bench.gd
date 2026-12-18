extends SceneTree
## Lane look-lk8: the ONE look-pass bench every look lane runs (A/B: tools/cloud_look_bench.sh). Needs a real renderer
## (cloud: xvfb + opengl3; software GL, so compare base and lane on the same runner, never absolute numbers).
##   <godot> --path . --resolution 1280x720 --rendering-driver opengl3 -s tools/look_bench.gd -- --scenario=<s> <args>
## Scenarios (seed 77 always; <args> are what tools/cloud_look_bench.sh passes):
##   town     game/bench.gd as written: --seed=77 --bench=<s>. NOTE: that bench starts at DUSK (night overlay, lights,
##            storm, a hero walk and a map phase), so "town" is the evening town, not noon.
##   s3       game/bench.gd --seed=77 --bench=<s> --bench-s3: the powered stage 3 industry block at noon, 2x zoom.
##   bigtown  many sprites, at noon: tools/bigtown_bench.gd's town recipe (copied below: that file is a headless
##            SceneTree that runs its whole bench on load, so it cannot be called) grown to LB_POP colonists (150) in my
##            colony, --no-title --seed=77, sim at 3x, camera parked on the town: first half 1x zoom, second half 0.5x.
##   map      the world map, as tools/worldview_map_bench.gd sets it up (hero tripped to the nearest settlement and back
##            so the map has a discovered civ), --no-title --seed=77, then the map open for <s> seconds stepping through
##            every map zoom and panning east (by elapsed time, so both trees show the same ground).
## For town / s3 the frame numbers are game/bench.gd's own (its "BENCH result" line, read through a Logger: same
## definitions as every bench before); bigtown / map record frames here with the same definitions:
##   fps_avg = frames / total frame time; low1_fps = k / (sum of the k slowest frames), k = max(1, frames / 100);
##   worst_ms = slowest frame. The first WARM seconds are not recorded.
## Lines:
##   LOOKBENCH <scenario> fps_avg=<f> low1_fps=<f> worst_ms=<f> frames=<n>
##   LOOKBENCH art build_ms=<f> atlas_bytes=<n> atlas=<w>x<h> sprites=<n>   (the art set this process built; bytes =
##            the CPU atlas image incl. mipmaps = the VRAM the atlas takes)
##   LOOKBENCH END <scenario> errors=<n>   (engine + script errors while it ran; a missing END = it crashed / hung)

const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")

const WARM := 3.0                # seconds before bigtown / map start recording (chunks stream in, art settles)

class Cap extends Logger:
	var mu := Mutex.new()
	var lines: Array = []        # "BENCH result:" / "BENCH art2:" lines (game/bench.gd)
	var errors := 0
	var first_err := ""
	func _log_message(msg: String, _error: bool) -> void:
		if msg.begins_with("BENCH result:") or msg.begins_with("BENCH art2:"):
			mu.lock()
			lines.append(msg.strip_edges())
			mu.unlock()
	func _log_error(_f: String, file: String, line: int, code: String, why: String, _e: bool, kind: int,
			_bt: Array[ScriptBacktrace]) -> void:
		if kind == ERROR_TYPE_ERROR or kind == ERROR_TYPE_SCRIPT:
			mu.lock()
			errors += 1
			if first_err == "":
				first_err = "%s:%d: %s" % [file, line, why if why != "" else code]
			mu.unlock()

var cap := Cap.new()
var scenario := "town"
var seconds := 30.0
var pop := 150
var main
var _t := 0.0
var _last := 0
var _rec := PackedFloat32Array()   # frame ms (bigtown / map)
var _phase := 0
var _sid := -1
var _done := false

func _initialize() -> void:
	OS.add_logger(cap)
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--scenario="):
			scenario = a.trim_prefix("--scenario=")
		elif a.begins_with("--seconds="):
			seconds = maxf(5.0, a.trim_prefix("--seconds=").to_float())
		elif a.begins_with("--bench="):
			seconds = maxf(10.0, a.trim_prefix("--bench=").to_float())
	if OS.get_environment("LB_POP") != "":
		pop = maxi(10, OS.get_environment("LB_POP").to_int())
	if not scenario in ["town", "s3", "bigtown", "map"]:
		print("LOOKBENCH bad scenario %s (town s3 bigtown map)" % scenario)
		quit(2)
		return
	var bench_args := false
	for a in OS.get_cmdline_user_args():
		bench_args = bench_args or a.begins_with("--bench")
	if (scenario in ["town", "s3"]) != bench_args:
		print("LOOKBENCH %s needs %s" % [scenario, "--bench=<s>" if scenario in ["town", "s3"] else "--no-title, not --bench"])
		quit(2)
		return
	Engine.max_fps = 0
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)              # town / s3: main reads --bench and runs game/bench.gd, which quits the tree

func _process(_d: float) -> bool:
	if scenario == "town" or scenario == "s3" or _done:
		return false
	var now := Time.get_ticks_usec()
	var dt := float(now - _last) / 1000.0 if _last > 0 else 0.0
	_last = now
	_t += _d
	var s = main.sim if main != null else null
	if s == null:
		return false
	if _phase == 0:
		if _t < 0.5:
			return false
		if scenario == "bigtown":
			_bigtown_setup(s)
		else:
			_map_setup(s)
		_phase = 1
		_t = 0.0
		return false
	if _t < WARM:
		return false
	var f := (_t - WARM) / seconds
	if f >= 1.0:
		_done = true
		quit()
		return false
	_rec.append(dt)
	if scenario == "bigtown":
		var z := 1.0 if f < 0.5 else 0.5
		if main.zoom != z:
			main._set_zoom(z)
	else:
		_map_step(s, f)
	return false

func _finalize() -> void:
	var r := _result()
	if r.is_empty():
		print("LOOKBENCH %s missing (no frame numbers)" % scenario)
	else:
		print("LOOKBENCH %s fps_avg=%.2f low1_fps=%.2f worst_ms=%.2f frames=%d" % [scenario, r.fps_avg, r.low1_fps, r.worst_ms, r.frames])
	var Art = load("res://game/art/art.gd")
	var art = Art._cached
	if art != null and art.atlas_image != null:
		var im: Image = art.atlas_image
		print("LOOKBENCH art build_ms=%.0f atlas_bytes=%d atlas=%dx%d sprites=%d" % [float(art.ms.get("total", 0.0)),
			im.get_data_size(), im.get_width(), im.get_height(), art.regions.size()])
	else:
		print("LOOKBENCH art missing")
	print("LOOKBENCH END %s errors=%d%s" % [scenario, cap.errors, (" first: " + cap.first_err) if cap.first_err != "" else ""])

## {fps_avg, low1_fps, worst_ms, frames} or {} (town / s3: parsed from game/bench.gd's BENCH result line).
func _result() -> Dictionary:
	if scenario == "town" or scenario == "s3":
		cap.mu.lock()
		var ls: Array = cap.lines.duplicate()
		cap.mu.unlock()
		for l: String in ls:
			if l.begins_with("BENCH result:"):
				var kv := _kv(l)
				if kv.has("avg_fps") and kv.has("low1_fps") and kv.has("worst_frame_ms"):
					return {"fps_avg": kv.avg_fps.to_float(), "low1_fps": kv.low1_fps.to_float(),
						"worst_ms": kv.worst_frame_ms.to_float(), "frames": kv.get("frames", "0").to_int()}
		return {}
	return frame_stats(_rec)

## The bench definitions (game/bench.gd _finish): avg = n / total, 1%-low = k / sum of the k slowest, worst = max.
static func frame_stats(ms: PackedFloat32Array) -> Dictionary:
	var n := ms.size()
	if n == 0:
		return {}
	var total := 0.0
	for d in ms:
		total += d
	var sorted := ms.duplicate()
	sorted.sort()
	var k := maxi(1, n / 100)
	var worst_sum := 0.0
	for i in range(n - k, n):
		worst_sum += sorted[i]
	return {"fps_avg": 1000.0 * n / maxf(0.001, total), "low1_fps": 1000.0 * k / maxf(0.001, worst_sum),
		"worst_ms": sorted[n - 1], "frames": n}

## "key=value" pairs of a bench line.
static func _kv(l: String) -> Dictionary:
	var out := {}
	for w in l.split(" ", false):
		var i := w.find("=")
		if i > 0:
			out[w.substr(0, i)] = w.substr(i + 1)
	return out

# --- bigtown -------------------------------------------------------------------------------------------------------

func _bigtown_setup(s) -> void:
	var c = s.colony
	var n := _build_town(c, pop)
	s.day_time = Defs.NIGHT_START / 2              # noon
	s.enqueue(Commands.set_speed(s.tick, 3))
	main._set_zoom(1.0)
	print("LOOKBENCH bigtown setup pop=%d buildings_placed=%d buildings=%d day_time=%d" % [c.population(), n, c.buildings.size(), s.day_time])

## tools/bigtown_bench.gd _build_town / _place, copied as they are (that tool cannot be loaded without running it).
func _build_town(c, want: int) -> int:
	var plan: Array = []
	var houses := (want + 5) / 6 + 1
	var farms := maxi(2, want / 14)
	for k in ["storage", "storage", "campfire", "campfire"]:
		plan.append(k)
	for i in farms:
		plan.append("farm")
	for i in maxi(1, want / 40):
		plan.append_array(["forager", "woodcutter", "storage"])
	plan.append_array(["quarry", "sawmill", "woodcutter"])
	for i in houses:
		plan.append("house")
	var n := 0
	for k in plan:
		if _place(c, k) > 0:
			n += 1
	for b in c.buildings:
		if b.done and int(Defs.bdef(b.kind).get("cap", 0)) > 0:
			c.set_workers(b.id, int(Defs.bdef(b.kind).cap))
	c.stock[Defs.Res.FOOD] += want * 40
	c.stock[Defs.Res.LOGS] += 400
	c.stock[Defs.Res.STONE] += 200
	var short: int = want - int(c.population())
	if short > 0:
		c.add_colonists(short)
	short = want - int(c.population())
	if short > 0:
		for off: Vector2i in c._rings(30):
			if short <= 0:
				break
			var p := Vector2i(posmod(c.home.x + off.x, Defs.WORLD_W), c.home.y + off.y)
			if off == Vector2i.ZERO or not c.world.passable(p.x, p.y) or not c.crate_reach(p, 40):
				continue
			short -= c._add_colonist_at(p)
	return n

func _place(c, kind: String) -> int:
	for off: Vector2i in c._rings(34):
		if maxi(absi(off.x), absi(off.y)) < 3 or posmod(off.x, 3) != 0 or posmod(off.y, 3) != 0:
			continue
		var x: int = posmod(c.home.x + off.x, Defs.WORLD_W)
		var y: int = c.home.y + off.y
		if c.placement_error(kind, x, y) == "":
			var id: int = c.place(kind, x, y)
			if id > 0:
				c.debug_complete(id)
				return id
	return 0

# --- map -----------------------------------------------------------------------------------------------------------

var _map_home := Vector2.ZERO
var _map_zi := -1

func _map_setup(s) -> void:
	_sid = _near_sid(s)
	var h: Vector2i = s.colony.home
	if _sid >= 0:
		var st: Dictionary = s.civs.sets[_sid]
		_trip(s, h, Vector2i(int(st.x), int(st.y)))
		_trip(s, Vector2i(int(st.x), int(st.y)), h)
	_hero_to(s, h + Vector2i(2, 2))
	main.set_hand("")
	s.day_time = Defs.NIGHT_START / 2
	main.open_map()
	_map_home = Vector2(h.x, h.y)
	print("LOOKBENCH map setup site=%d zooms=%d" % [_sid, main.map_view.ZOOMS.size()])

## Every map zoom in turn (equal time each), the centre panning east 1.5 screens over the run.
func _map_step(_s, f: float) -> void:
	var mv = main.map_view
	if not mv.visible:
		main.open_map()
	var nz: int = mv.ZOOMS.size()
	var zi := clampi(int(f * nz), 0, nz - 1)
	if zi != _map_zi:
		_map_zi = zi
		mv.set_zoom_index(zi)
	var vs: Vector2 = mv.get_viewport_rect().size
	var span := 1.5 * vs.x / float(mv.ZOOMS[zi])
	mv.center_on(_map_home.x - span * 0.5 + span * f, _map_home.y)

static func _near_sid(s) -> int:
	var h: Vector2i = s.colony.home
	var best := -1
	var bd := 1 << 40
	for sid in s.civs.sets:
		var st: Dictionary = s.civs.sets[sid]
		var dx := Defs.wrap_dx(int(st.x), h.x)
		var dy := int(st.y) - h.y
		if dx * dx + dy * dy < bd:
			bd = dx * dx + dy * dy
			best = sid
	return best

func _trip(s, a: Vector2i, b: Vector2i) -> void:
	var dx := Defs.wrap_dx(b.x, a.x)
	var dy := b.y - a.y
	var n := maxi(1, int(ceil(sqrt(float(dx * dx + dy * dy)) / 24.0)))
	for i in range(1, n + 1):
		_hero_to(s, Vector2i(a.x + dx * i / n, a.y + dy * i / n))
		s.step()
		if main.minimap != null:
			main.minimap._process(0.0)

func _hero_to(s, t: Vector2i) -> void:
	s.hero_x = posmod(t.x, Defs.WORLD_W) * Defs.SUB + Defs.SUB / 2
	s.hero_y = t.y * Defs.SUB + Defs.SUB / 2
	s.prev_x = s.hero_x
	s.prev_y = s.hero_y
