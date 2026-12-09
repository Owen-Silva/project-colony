extends SceneTree
## Lane worldview: map open/close frame cost with a discovered civilization (A/B vs main: uses only main's APIs, so
## the same file runs on both trees; tools/cloud_worldview.sh copies it into the base tree).
## Real game (--no-title, --seed), the hero teleported to the nearest settlement and back (explores it; the lane's
## memory copies it), then CYCLES x: FRAMES frames closed (minimap) / open the map (zoom showing colony + site) /
## FRAMES frames open / close. Frame = wall time between _process calls (software GL on cloud: compare A/B on the
## same runner only). Prints one line: WVBENCH <res> closed_ms open_frame_ms open_ms close_frame_ms (medians).
## Usage: <godot> --path . --resolution 1280x720 --rendering-driver opengl3 -s tools/worldview_map_bench.gd -- --no-title --seed=11

const Defs = preload("res://sim/defs.gd")
const CYCLES := 5
const FRAMES := 90

var main
var _phase := -1
var _n := 0
var _t := 0.0
var _last := 0
var _cycle := 0
var _sid := -1
var _closed: Array = []
var _open: Array = []
var _open_f: Array = []
var _close_f: Array = []
var _cyc_max: Array = []                 # lane worldview2: per cycle, the worst frame of the open frame + the next 30
var _detail := ""                        # cycles 1 and 2: the first 6 frames after opening, "dt/process ms"
var _prewarm := ""                       # --prewarm=atlas|map (tools/cloud_worldview.sh first-open probe)

func _initialize() -> void:
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	Engine.max_fps = 0
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--prewarm="):
			_prewarm = a.substr(10)

func _process(d: float) -> bool:
	var now := Time.get_ticks_usec()
	var dt := float(now - _last) / 1000.0
	_last = now
	_t += d
	var s = main.sim if main != null else null
	match _phase:
		-1:
			if _t > 3.0:
				_sid = _near_sid(s)
				var st: Dictionary = s.civs.sets[_sid]
				var h: Vector2i = s.colony.home
				_trip(s, h, Vector2i(int(st.x), int(st.y)))
				_trip(s, Vector2i(int(st.x), int(st.y)), h)
				_hero_to(s, h + Vector2i(2, 2))
				main.set_hand("")
				_phase = 0
				_n = -10                          # settle frames
				if _prewarm == "map":             # every one-time cost of a first open, paid in the settle frames
					main.open_map()
					_prewarm = "map_open"
				elif _prewarm == "atlas" and ResourceLoader.exists("res://game/civ_marks.gd"):
					var cmk = load("res://game/civ_marks.gd")
					print("WVPROBE atlas built before prewarm: %s" % [cmk._tex != null])
					var t0 := Time.get_ticks_usec()
					cmk._tex = null
					cmk.atlas()
					print("WVPROBE atlas build %.2f ms (CPU)" % [(Time.get_ticks_usec() - t0) / 1000.0])
		0:                                       # closed
			if _prewarm == "map_open" and _n == -8:
				main.close_map()
				_prewarm = "map_done"
		0:                                       # closed
			_n += 1
			if _n > 0:
				_closed.append(dt)
			if _n >= FRAMES:
				_open_map(s)
				_phase = 1
				_n = 0
		1:                                       # the frame after opening
			_open_f.append(dt)
			_cyc_max.append(dt)
			_note(dt)
			_phase = 2
			_n = 0
		2:
			_n += 1
			_open.append(dt)
			if _n <= 30:
				_cyc_max[_cyc_max.size() - 1] = maxf(float(_cyc_max[_cyc_max.size() - 1]), dt)
			if _n < 6:
				_note(dt)
			if _n >= FRAMES:
				main.close_map()
				_phase = 3
		3:
			_close_f.append(dt)
			_cycle += 1
			if _cycle >= CYCLES:
				var vs: Vector2 = root.get_visible_rect().size
				print("WVBENCH %dx%d closed_ms %.2f open_frame_ms %.2f open_ms %.2f close_frame_ms %.2f (medians, %d cycles x %d frames; worst open %.2f)" % [
					int(vs.x), int(vs.y), _med(_closed), _med(_open_f), _med(_open), _med(_close_f), CYCLES, FRAMES, _max(_open)])
				var later := _cyc_max.slice(1)
				print("WVFIRST %dx%d prewarm %s first_open_worst %.2f later_open_worst_med %.2f cycles %s | %s" % [int(vs.x), int(vs.y),
					_prewarm if _prewarm != "" else "none", float(_cyc_max[0]), _med(later), ", ".join(PackedStringArray(_cyc_max.map(func(x): return "%.1f" % x))), _detail])
				return true
			_phase = 0
			_n = 0
	return false

func _note(dt: float) -> void:
	if _cycle < 2:
		_detail += "%sc%d %.1f/%.1f" % [" " if _detail != "" else "", _cycle + 1, dt, Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0]

func _open_map(s) -> void:
	if _cycle == 0 and ResourceLoader.exists("res://game/civ_marks.gd"):
		print("WVPROBE atlas built before the first open: %s" % [load("res://game/civ_marks.gd")._tex != null])
	main.open_map()
	var mv = main.map_view
	var st: Dictionary = s.civs.sets[_sid]
	var h: Vector2i = s.colony.home
	var dx := Defs.wrap_dx(int(st.x), h.x)
	var dy := int(st.y) - h.y
	var vs: Vector2 = mv.get_viewport_rect().size
	var need := maxf(absf(dx) / (vs.x * 0.7), absf(dy) / (vs.y * 0.6))
	var zi := 0
	for i in mv.ZOOMS.size():
		if 1.0 / float(mv.ZOOMS[i]) >= need:
			zi = i
	mv.set_zoom_index(zi)
	mv.center_on(float(h.x) + dx * 0.5, float(h.y) + dy * 0.5)

static func _med(a: Array) -> float:
	if a.is_empty():
		return -1.0
	var b := a.duplicate()
	b.sort()
	return float(b[b.size() / 2])

static func _max(a: Array) -> float:
	var m := 0.0
	for x in a:
		m = maxf(m, float(x))
	return m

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
			main.minimap._process(0.0)            # the lane copies sites in sight here (base: just a minimap frame)

func _hero_to(s, t: Vector2i) -> void:
	s.hero_x = posmod(t.x, Defs.WORLD_W) * Defs.SUB + Defs.SUB / 2
	s.hero_y = t.y * Defs.SUB + Defs.SUB / 2
	s.prev_x = s.hero_x
	s.prev_y = s.hero_y
