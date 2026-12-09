extends SceneTree
## Lane cit-view frame-cost bench (cloud: tools/cloud_cit_view_ab.sh). Runs on main too (copied into a clone), so it
## preloads nothing from the lane: the view is reached through main.selection.get("cit_view") when it exists.
##   windowed:  godot --path . --resolution 1280x720 -s tools/cit_view_bench.gd --no-title -- --case=off|on|many [--secs=20] [--tag=A]
##   headless:  godot --headless --path . -s tools/cit_view_bench.gd --no-title -- --case=on|many --cpu
## World: seed 4242 (--wseed), Chill, stepped PRE_TICKS headless (citizens: the landing party; "many": open migration
## households until 100+ citizens, then stepped on so they settle). Windowed: the camera on the colony home at 2x, a
## slow pan east for secs/2, then command mode (0.5x) panning back west for secs/2. Frame ms = wall time between
## SceneTree _process calls (vsync off, max_fps 0); "view us" = the cit_view's own _process, which the bench calls
## itself (the engine's call is switched off with set_process(false)) timed with Time.get_ticks_usec.
## Prints "CVB RESULT tag=.. case=.. frames=N avg_ms=.. p99_ms=.. view_us=.. citizens=N".
## --cpu: avg usec of cit_view.sync_now() and of cit_view._process(0.016) over CPU_N calls each ("CVB CPU ...").

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")

const PRE_TICKS := 2 * 60 * Defs.TICK_RATE     # 2 game minutes: the party has landed and spread
const SETTLE_TICKS := 30 * Defs.TICK_RATE      # after migrants arrive
const PAN_TPS := 1.5                           # pan speed, tiles per second (2x) / x4 in command mode
const CPU_N := 400

var main
var s
var kase := "off"
var tag := "x"
var wseed := 4242
var secs := 20.0
var cpu := false
var _t := 0.0
var _boot := true
var _phase := 0          # 0 warm-up, 1 pan 2x, 2 command pan 0.5x
var _last := 0
var _frames: PackedFloat64Array = []
var _view_us := 0
var _view_n := 0
var _cv = null
var _x0 := 0.0
var _y0 := 0.0

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--case="):
			kase = a.substr(7)
		elif a.begins_with("--tag="):
			tag = a.substr(6)
		elif a.begins_with("--wseed="):
			wseed = a.substr(8).to_int()
		elif a.begins_with("--secs="):
			secs = a.substr(7).to_float()
		elif a == "--cpu":
			cpu = true
	Engine.max_fps = 0
	if not cpu:
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)

func _citizens() -> int:
	var n := 0
	for a in s.colony.agents:
		if int(a.get("hh", 0)) != 0:
			n += 1
	return n

func _build() -> void:
	var t0 := Time.get_ticks_msec()
	var on := kase != "off"
	if on:
		Sim.citizens_new_worlds = true
	s = Sim.new()
	s.new_game(wseed)
	Sim.citizens_new_worlds = false
	s.enqueue({"type": "difficulty", "tick": 0, "value": Defs.Difficulty.CHILL})
	for i in PRE_TICKS:
		s.step()
	if kase == "many":
		# beds first (migrants need room: housing capacity + 3): government shelters near the home, finished at once
		var Sandbox = load("res://sim/sandbox.gd")
		var c = s.colony
		var placed := 0
		while c.housing_capacity() < 120 and placed < 40:
			var p: Vector2i = Sandbox._spot(s, "shelter", c.home)
			if p.x < 0:
				break
			var id: int = c.place_checked("shelter", p.x, p.y)
			if id == 0:
				break
			c.debug_complete(id)
			placed += 1
		print("CVB shelters placed %d, beds %d" % [placed, c.housing_capacity()])
		s.families.policy = "open"
		var guard := 0
		while _citizens() < 110 and guard < 80:
			s.families.accept_migrants({"adults": 2, "children": 1, "elders": 0})
			guard += 1
			for i in 10:
				s.step()
		for i in SETTLE_TICKS:
			s.step()
	main._attach(s)
	main.set_hand("")
	main.mouse_override = Vector2(-4000, -4000)
	_cv = main.selection.get("cit_view") if main.selection != null else null
	print("CVB world tag=%s case=%s seed %d tick %d agents %d citizens %d view %s, %d ms" % [tag, kase, wseed, s.tick,
		s.colony.agents.size(), _citizens(), _cv != null, Time.get_ticks_msec() - t0])

func _goto_home() -> void:
	var h: Vector2i = s.colony.home
	s.hero_x = posmod(h.x, Defs.WORLD_W) * Defs.SUB + Defs.SUB / 2
	s.hero_y = (h.y + 2) * Defs.SUB + Defs.SUB / 2
	s.prev_x = s.hero_x
	s.prev_y = s.hero_y
	main._set_zoom(2.0)
	main._reset_view()
	_x0 = s.hero_x
	_y0 = s.hero_y

func _process(d: float) -> bool:
	_t += d
	if _boot:
		if _t < 3.0:
			return false
		_boot = false
		_build()
		if cpu:
			_goto_home()
			_t = 0.0
			_phase = -1
			return false
		if _cv != null:
			_cv.set_process(false)
		_goto_home()
		_t = 0.0
		_phase = 0
		return false
	if _phase == -1:                                   # cpu: a second of frames so the sprites exist, then time
		if _t > 1.5:
			_cpu()
			return true
		return false
	s.storm_t = 0
	s.storm_next = s.tick + 30 * 3600
	s.day_time = Defs.DAY_TICKS * 3 / 10                 # the same light in every case
	if _cv != null:
		var u0 := Time.get_ticks_usec()
		_cv._process(d)
		if _phase > 0:
			_view_us += Time.get_ticks_usec() - u0
			_view_n += 1
	var now := Time.get_ticks_usec()
	if _phase > 0 and _last > 0:
		_frames.append((now - _last) / 1000.0)
	_last = now
	if _phase == 0:
		if _t > 2.0:                                     # warm-up: chunks streamed, first sync done
			_phase = 1
			_t = 0.0
		return false
	var half := secs * 0.5
	if _phase == 1:
		var dx := _t * PAN_TPS * Defs.SUB
		s.hero_x = int(_x0 + dx)
		s.prev_x = s.hero_x
		if _t >= half:
			_phase = 2
			_t = 0.0
			main.command.enter()
		return false
	# command mode (0.5x): pan the command camera back west
	main.command._cx -= PAN_TPS * 4.0 * Defs.TILE_PX * d
	if _t >= half:
		_report()
		return true
	return false

func _report() -> void:
	var f := _frames.duplicate()
	f.sort()
	var sum := 0.0
	for v in f:
		sum += v
	var n := f.size()
	var avg := sum / maxf(1.0, n)
	var p99 := f[mini(n - 1, int(n * 0.99))] if n > 0 else 0.0
	print("CVB RESULT tag=%s case=%s frames=%d avg_ms=%.2f p99_ms=%.2f view_us=%.1f citizens=%d" % [tag, kase, n, avg, p99,
		float(_view_us) / maxf(1.0, _view_n) if _cv != null else -1.0, _citizens()])

func _cpu() -> void:
	if _cv == null:
		print("CVB CPU tag=%s case=%s no view" % [tag, kase])
		return
	_cv.set_process(false)
	_cv.sync_now()                                       # first sync builds the nodes (not timed)
	var u0 := Time.get_ticks_usec()
	for i in CPU_N:
		_cv.sync_now()
	var sync_us := float(Time.get_ticks_usec() - u0) / CPU_N
	u0 = Time.get_ticks_usec()
	for i in CPU_N:
		_cv._process(0.016)
	var proc_us := float(Time.get_ticks_usec() - u0) / CPU_N
	print("CVB CPU tag=%s case=%s citizens=%d sync_now_us=%.1f process_us=%.1f (N=%d, %d people tracked)" % [tag, kase,
		_citizens(), sync_us, proc_us, CPU_N, _cv._people.size()])
