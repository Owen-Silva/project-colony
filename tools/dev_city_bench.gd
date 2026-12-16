extends SceneTree
## Lane exchange-start: feasibility + frame bench for the Developed city start (sim/dev_city.gd) against the sandbox
## Developed town (sim/sandbox.gd, 36 colonists). Cloud: tools/cloud_dev_city_bench.sh.
##   headless:  godot --headless --path . -s tools/dev_city_bench.gd -- --case=town|city|big [--families=N] [--seed=7]
##   windowed:  godot --path . --resolution 1280x720 -s tools/dev_city_bench.gd -- --case=.. --fps [--secs=20]
##              [--night] [--modern]   (v023-art-civ: hold the hour at night instead of mid-morning; unlock the modern
##              tree after the build so the town draws its modern looks and the modern industry lights)
## Headless prints the build times ("DCB BUILD"), the exchange's open progress every econ quarter ("DCB Q"), then the
## cost of Sim.step over TICK_N ticks after TICK_WARM ("DCB TICK ... avg_us p99_us max_us"). Windowed: the world on
## main (the real game loop steps it), camera on the city at 2x, a slow pan for secs/2, command mode for secs/2;
## "DCB FPS ... avg_ms p99_ms" (vsync off, max_fps 0). Cases: town = sandbox Developed town (not chartered),
## city = DevCity.FAMILIES families, big = BIG_FAMILIES (~1,500 colonists; its econ is run too).
const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Sandbox = preload("res://sim/sandbox.gd")
const DevCity = preload("res://sim/dev_city.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const BIG_FAMILIES := 430
const TICK_WARM := 300
const TICK_N := 1800
const PAN_TPS := 1.5

var main
var s
var kase := "city"
var families := -1
var wseed := 7
var fps := false
var secs := 20.0
var days := DevCity.OPEN_MAX_DAYS
var build_only := false
var _elig_max := 0
var _pop_min := 1 << 40
var _t := 0.0
var _boot := true
var _phase := 0
var _last := 0
var _frames: PackedFloat64Array = []
var _x0 := 0.0
var night := false
var modern := false
var hide: PackedStringArray = []   # fs-perf-3 (measuring only): --hide=a,b main members to hide + stop (or "sim": paused)
var _proc: PackedFloat64Array = []   # ... per frame: Performance TIME_PROCESS (ms), viewport render CPU / GPU (ms), ticks
var _rcpu: PackedFloat64Array = []
var _prof0 := {}
var _rgpu: PackedFloat64Array = []
var _tk: PackedInt64Array = []
var ys_hide: PackedStringArray = []   # fs-draw (measuring only): --ys=obj,colonist,... hide y-sort items of those kinds
var _census_done := 0
var shots_dir := ""                  # fs-draw: --shots=DIR = paused-world screenshots (day/night x zoom 2/0.5), then quit
const SHOT_VIEWS := [["day_z2", 2.0, false], ["day_z05", 0.5, false], ["night_z2", 2.0, true], ["night_z05", 0.5, true],
	["day_z1", 1.0, false]]
var _vi := 0
var _vt := 0.0
var _vf := -1

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--case="):
			kase = a.substr(7)
		elif a.begins_with("--families="):
			families = a.substr(11).to_int()
		elif a.begins_with("--seed="):
			wseed = a.substr(7).to_int()
		elif a.begins_with("--secs="):
			secs = a.substr(7).to_float()
		elif a.begins_with("--days="):
			days = a.substr(7).to_int()
		elif a == "--build-only":
			build_only = true
		elif a == "--fps":
			fps = true
		elif a == "--night":
			night = true
		elif a == "--modern":
			modern = true
		elif a.begins_with("--hide="):
			hide = a.substr(7).split(",", false)
		elif a.begins_with("--shots="):
			shots_dir = a.substr(8)
			fps = true
		elif a.begins_with("--ys="):
			ys_hide = a.substr(5).split(",", false)
	if families < 0:
		families = BIG_FAMILIES if kase == "big" else DevCity.FAMILIES
	if not fps:
		_build()
		if not build_only:
			_ticks()
		quit(0)
		return
	Engine.max_fps = 0
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)

func _q(e, day: int) -> void:
	_pop_min = mini(_pop_min, e.households.pop_total())
	_elig_max = maxi(_elig_max, int(e.exchange.n_elig))
	if day % DE.QUARTER_DAYS != 0 and not e.exchange.is_open:
		return
	var sp: Dictionary = e.exchange.snapshot_part()
	var pr: Dictionary = sp.get("progress", {})
	print("DCB Q case=%s day=%d open=%s listed=%d pop=%d firms=%d elig=%d loans=%d gdp=%d gdp_need=%d" % [kase, day,
		e.exchange.is_open, int(sp.get("listed", 0)), int(pr.get("pop", e.households.pop_total())),
		int(pr.get("firms", -1)), int(pr.get("eligible", -1)), int(pr.get("loans", e.bank.loans_firm())),
		int(pr.get("gdp", 0)), int(pr.get("gdp_need", 0))])

func _build() -> void:
	var t0 := Time.get_ticks_msec()
	Sim.citizens_new_worlds = true
	s = Sim.new()
	s.new_game(wseed)
	Sim.citizens_new_worlds = false
	s.enqueue({"type": "difficulty", "tick": 0, "value": Defs.Difficulty.CHILL})
	var t_new := Time.get_ticks_msec() - t0
	if kase == "town":
		var t1 := Time.get_ticks_msec()
		Sandbox.setup_new(s, Sandbox.START_TOWN)
		print("DCB BUILD case=town new_game_ms=%d build_ms=%d agents=%d buildings=%d" % [t_new,
			Time.get_ticks_msec() - t1, s.colony.agents.size(), s.colony.buildings.size()])
		return
	var r: Dictionary = DevCity.setup_new(s, families, false)
	var t2 := Time.get_ticks_msec()
	var o: Dictionary = DevCity.run_to_open(s, _q, days) if String(r.get("charter", "x")) == "" else {"open_day": -1, "days": 0}
	if r.has("want"):
		DevCity._restock(s, r.want)      # as setup_new does after its own econ run
	var econ_ms := Time.get_ticks_msec() - t2
	var c = s.colony
	print("DCB BUILD case=%s families=%d new_game_ms=%d place_ms=%d people_ms=%d charter_ms=%d econ_ms=%d total_ms=%d"
		% [kase, families, t_new, int(r.ms.get("place", -1)), int(r.ms.get("people", -1)), int(r.ms.get("charter", -1)),
		econ_ms, Time.get_ticks_msec() - t0])
	print("DCB CITY case=%s agents=%d buildings=%d placed=%d missed=%s beds=%d crew=%d charter='%s' open_day=%d econ_days=%d pop=%d"
		% [kase, c.agents.size(), c.buildings.size(), int(r.get("placed", 0)), str(r.get("missed", [])),
		c.housing_capacity(), int(r.get("crew", 0)), String(r.get("charter", "")), int(o.open_day), int(o.days),
		c.econ.households.pop_total() if c.econ != null else -1])
	print("DCB SWEEP seed=%d families=%d agents=%d open_day=%d econ_days=%d pop_end=%d pop_min=%d elig_max=%d total_ms=%d"
		% [wseed, families, c.agents.size(), int(o.open_day), int(o.days),
		c.econ.households.pop_total() if c.econ != null else -1, _pop_min, _elig_max, Time.get_ticks_msec() - t0])
	var kinds := {}
	for b in c.buildings:
		kinds[String(b.kind)] = int(kinds.get(String(b.kind), 0)) + 1
	var all: Array = Defs.BUILD_ORDER + Defs.BUILD_ORDER_S3 + ["barracks"]
	var none: Array = []
	for k in all:
		if not kinds.has(k):
			none.append(k)
	print("DCB KINDS case=%s distinct=%d absent=%s walls=%d stock_food=%d logs=%d stone=%d planks=%d total=%d cap=%d" % [kase,
		kinds.size(), str(none), c.walls.size(), int(c.stock[Defs.Res.FOOD]), int(c.stock[Defs.Res.LOGS]),
		int(c.stock[Defs.Res.STONE]), int(c.stock[Defs.Res.PLANKS]), c.stock_total(), c.capacity()])

func _ticks() -> void:
	for i in TICK_WARM:
		s.step()
	var us: PackedInt64Array = []
	us.resize(TICK_N)
	for i in TICK_N:
		var u0 := Time.get_ticks_usec()
		s.step()
		us[i] = Time.get_ticks_usec() - u0
	var sum := 0
	for v in us:
		sum += v
	var sorted := us.duplicate()
	sorted.sort()
	print("DCB TICK case=%s agents=%d ticks=%d avg_us=%d p99_us=%d max_us=%d hash=%d food_after=%d logs_after=%d" % [kase,
		s.colony.agents.size(), TICK_N, sum / TICK_N, sorted[int(TICK_N * 0.99)], sorted[TICK_N - 1], s.state_hash(),
		int(s.colony.stock[Defs.Res.FOOD]), int(s.colony.stock[Defs.Res.LOGS])])

func _goto_home() -> void:
	var h: Vector2i = s.colony.home
	s.hero_x = posmod(h.x, Defs.WORLD_W) * Defs.SUB + Defs.SUB / 2
	s.hero_y = (h.y + 2) * Defs.SUB + Defs.SUB / 2
	s.prev_x = s.hero_x
	s.prev_y = s.hero_y
	main._set_zoom(2.0)
	main._reset_view()
	_x0 = s.hero_x

func _process(d: float) -> bool:
	if not fps:
		return true
	_t += d
	if _boot:
		if _t < 3.0:
			return false
		_boot = false
		_build()
		if shots_dir != "":
			s.paused = true       # fs-draw shots: freeze on the built tick before the view attaches (same tick both trees)
		if modern:
			s.colony.tech.unlock_all(true)
		main._attach(s)
		main.set_hand("")
		main.mouse_override = Vector2(-4000, -4000)
		_goto_home()
		RenderingServer.viewport_set_measure_render_time(get_root().get_viewport_rid(), true)
		for h in hide:
			if h == "sim":
				s.paused = true
				continue
			var n = main.colony_view.shadows if h == "shadows" else main.get(h)   # shadows: colony_view's layer
			if n is CanvasItem or n is CanvasLayer:
				n.visible = false
			if n is Node:
				n.process_mode = Node.PROCESS_MODE_DISABLED
			else:
				print("DCB HIDE missing=%s" % h)
		if not ys_hide.is_empty():
			RenderingServer.frame_pre_draw.connect(_ys_apply)
		if shots_dir != "":
			RenderingServer.frame_pre_draw.connect(_shot_freeze)
			# Shader TIME (water, wind sway, lamp flicker, rain) frozen near 0: the renderer reads this setting
			# every frame (TIME = fmod(total, rollover)), so head and base shots see the same instant.
			ProjectSettings.set_setting("rendering/limits/time/time_rollover_secs", 0.0001)
		_t = 0.0
		return false
	if shots_dir != "":
		return _shot_step(d)
	s.storm_t = 0
	s.storm_next = s.tick + 30 * 3600
	s.day_time = Defs.NIGHT_START + 30 * 45 if night else Defs.DAY_TICKS * 3 / 10
	var now := Time.get_ticks_usec()
	if _phase > 0 and _last > 0:
		_frames.append((now - _last) / 1000.0)
		_proc.append(Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0)
		var vr := get_root().get_viewport_rid()
		_rcpu.append(RenderingServer.viewport_get_measured_render_time_cpu(vr))
		_rgpu.append(RenderingServer.viewport_get_measured_render_time_gpu(vr))
		_tk.append(s.tick)
	_last = now
	if _phase == 0:
		if _t > 2.0:
			_phase = 1
			_t = 0.0
			_prof0 = _prof_now()
		return false
	if _phase == 1 and _census_done == 0 and _t >= secs * 0.25:
		_census_done = 1
		_census("pan")
	if _phase == 1:
		s.hero_x = int(_x0 + _t * PAN_TPS * Defs.SUB)
		s.prev_x = s.hero_x
		if _t >= secs * 0.5:
			_phase = 2
			_t = 0.0
			main.command.enter()
		return false
	main.command._cx -= PAN_TPS * 4.0 * Defs.TILE_PX * d
	if _census_done == 1 and _t >= secs * 0.25:
		_census_done = 2
		_census("cmd")
	if _t >= secs * 0.5:
		var f := _frames.duplicate()
		f.sort()
		var sum := 0.0
		for v in f:
			sum += v
		var n := f.size()
		print("DCB FPS case=%s agents=%d frames=%d avg_ms=%.2f p99_ms=%.2f tick=%d night=%d modern=%d" % [kase,
			s.colony.agents.size(), n, sum / maxf(1.0, n), f[mini(n - 1, int(n * 0.99))] if n > 0 else 0.0, s.tick,
			int(night), int(modern)])
		var ticks := float(_tk[_tk.size() - 1] - _tk[0]) / maxf(1.0, _tk.size() - 1) if _tk.size() > 1 else 0.0
		print("DCB FRAME case=%s hide=%s frames=%d frame_ms=%.2f proc_ms=%.2f proc_p99_ms=%.2f rcpu_ms=%.2f rgpu_ms=%.2f ticks_per_frame=%.2f frame_med_ms=%.2f proc_med_ms=%.2f rcpu_med_ms=%.2f" % [
			kase, (",".join(hide) if not hide.is_empty() else "none") + ("" if ys_hide.is_empty() else ",ys:" + "+".join(ys_hide)), n, sum / maxf(1.0, n), _avg(_proc),
			_p99(_proc), _avg(_rcpu), _avg(_rgpu), ticks, _pct(_frames, 0.5), _pct(_proc, 0.5), _pct(_rcpu, 0.5)])
		var p1 := _prof_now()
		var pt: Array = []
		for k in p1:
			pt.append("%s=%.2f" % [k, (p1[k] - _prof0.get(k, 0)) / 1000.0 / maxf(1.0, n)])
		print("DCB PROF case=%s ms_per_frame %s" % [kase, " ".join(pt)])
		return true
	return false

# ---- fs-draw: identical-picture shots. The sim is paused, every animation is stopped on its first frame and the
# wind sway is off before each capture (same on both trees), so head and base frames compare pixel for pixel.
func _shot_step(d: float) -> bool:
	if _vi >= SHOT_VIEWS.size():
		return true
	var v: Array = SHOT_VIEWS[_vi]
	s.paused = true
	if main.clock != null:
		main.clock.accumulator = 0.0   # render alpha 0 every frame: colonists drawn at their exact tick positions
	s.storm_t = 0
	s.storm_next = s.tick + 30 * 3600
	s.day_time = Defs.NIGHT_START + 30 * 45 if v[2] else Defs.DAY_TICKS * 3 / 10
	if _vt == 0.0 and _vf < 0:
		main._set_zoom(v[1])
		main._reset_view()
	_vt += d
	if _vt < 5.0:
		return false
	if _vf < 0:
		_vf = 0
		_stop_anims(main.world_root)
		# Light flicker (night_overlay _t: fires, lamps, the window glow wobble) runs on frame delta: stop the clock
		# and put it at 0 on both trees, so a radial light's 8-bit bands land on the same pixels.
		Engine.time_scale = 0.0
		if main.night != null and "_t" in main.night:
			main.night._t = 0.0
	main.objects.mat.set_shader_parameter("sway_on", 0.0)
	_vf += 1
	if _vf < 4:
		return false
	if _vf != 4 and _vf != 8 and _vf < 44:
		return false
	# Two captures 40 frames apart on the same tree: what differs between them is time-driven (water, fire flicker),
	# the noise floor the head-vs-base diff is read against. Frame 8 ("legacy"): the same frozen scene with the
	# objects drawn the old way (one canvas item per row / per chunk's decor), when object_layer splits them.
	var dir := shots_dir if _vf == 4 else (shots_dir + "/legacy" if _vf == 8 else shots_dir + "/again")
	DirAccess.make_dir_recursive_absolute(dir)
	var f := "%s/%s_%s.png" % [dir, kase, v[0]]
	get_root().get_texture().get_image().save_png(f)
	print("DCB SHOT %s" % f)
	if _vf == 4 or _vf == 8:
		_obj_whole(_vf == 4)
	if _vf < 44:
		return false
	_vi += 1
	_vt = 0.0
	_vf = -1
	Engine.time_scale = 1.0
	return false

## Right before each draw (after every node's _process): wind sway off (main re-applies the zoom's sway each frame)
## and the HUD hidden (its numbers count up in real time); the world picture is what the shots compare.
func _shot_freeze() -> void:
	main.objects.mat.set_shader_parameter("sway_on", 0.0)
	for k in ["hud", "hud_colony", "hud_survival"]:
		var h = main.get(k)
		if h is CanvasItem or h is CanvasLayer:
			h.visible = false

## fs-draw shots: every live object row and decor list drawn as one piece (whole = true, the old path) or split.
func _obj_whole(whole: bool) -> void:
	for k in main.objects._live:
		var e: Dictionary = main.objects._live[k]
		var all: Array = [e.decor]
		all.append_array(e.rows.get_children())
		for it in all:
			if "span" in it:
				it.span = INF if whole else 256.0
				it.items = it.items

## main.prof (usec per section, summed) + the shadow batch's _draw time, for DCB PROF.
func _prof_now() -> Dictionary:
	var d: Dictionary = (main.prof as Dictionary).duplicate() if "prof" in main and main.prof is Dictionary else {}
	if main.colony_view != null and main.colony_view.get("sub_prof") is Dictionary:
		for k in main.colony_view.sub_prof:
			d["cv_" + k] = main.colony_view.sub_prof[k]
	return d

func _stop_anims(n: Node) -> void:
	for c in n.get_children():
		if c is AnimatedSprite2D:
			(c as AnimatedSprite2D).pause()
			(c as AnimatedSprite2D).frame = 0
		_stop_anims(c)

# ---- fs-draw (measuring only): what the shared y-sort holds -------------------------------------------------------
## Holder Node2D (y-sorted, flattened by the renderer) -> layer tag.
func _holders() -> Dictionary:
	var h := {}
	if main.objects != null:
		for k in main.objects._live:
			h[main.objects._live[k].rows] = "obj"
	if main.civ_layer != null:
		for sid in main.civ_layer._towns:
			var tw = main.civ_layer._towns[sid]
			if tw.rows != null:
				h[tw.rows] = "civ"
	if main.ground_items != null:
		for k in main.ground_items._live:
			h[main.ground_items._live[k].rows] = "pile"
	return h

func _leaf_key(n: Node, tag: String) -> String:
	if tag != "":
		return tag
	if n.has_meta("kind"):
		return String(n.get_meta("kind"))
	var sc = n.get_script()
	if sc != null and sc.resource_path != "":
		return sc.resource_path.get_file().get_basename()
	if n is Sprite2D:
		var t = (n as Sprite2D).texture
		return "spr" if t is AtlasTexture else "spr_tex"
	return n.get_class()

## Flattened y-sort leaves: [node, key] for every visible item the renderer sorts.
func _ys_leaves(node: Node, tag: String, h: Dictionary, out: Array) -> void:
	for c in node.get_children():
		if not (c is CanvasItem) or not (c as CanvasItem).visible:
			continue
		var t: String = h.get(c, tag)
		if c is Node2D and (c as Node2D).y_sort_enabled:
			_ys_leaves(c, t, h, out)
		else:
			out.append([c, _leaf_key(c, t)])

## What the canvas batcher sees for a leaf: material, the texture actually drawn (an AtlasTexture's atlas), filter.
func _batch_key(n: CanvasItem) -> String:
	var tx = null
	if n is Sprite2D:
		tx = (n as Sprite2D).texture
	elif n is AnimatedSprite2D:
		var a := n as AnimatedSprite2D
		if a.sprite_frames != null and a.sprite_frames.has_animation(a.animation):
			tx = a.sprite_frames.get_frame_texture(a.animation, a.frame)
	var tid := "custom"
	if tx is AtlasTexture:
		tid = "A%d" % (tx as AtlasTexture).atlas.get_rid().get_id()
	elif tx != null:
		tid = "T%d" % (tx as Texture2D).get_rid().get_id()
	var mt: Material = n.material
	if n.use_parent_material and n.get_parent() is CanvasItem:
		mt = (n.get_parent() as CanvasItem).material
	var mid := "m%d" % mt.get_instance_id() if mt != null else "-"
	return "%s/%s/f%d/r%d" % [mid, tid, n.texture_filter, n.texture_repeat]

func _ys_apply() -> void:
	var out := []
	_ys_leaves(main.ysort, "", _holders(), out)
	for e in out:
		for k in ys_hide:
			if String(e[1]).contains(k):
				(e[0] as CanvasItem).visible = false

func _census(tag: String) -> void:
	var out := []
	_ys_leaves(main.ysort, "", _holders(), out)
	var vp := Rect2(Vector2.ZERO, get_root().get_visible_rect().size).grow(160)
	var cnt := {}
	var on := {}
	var cmds := {}
	var ys := []
	for e in out:
		var n: CanvasItem = e[0]
		var k: String = e[1]
		cnt[k] = int(cnt.get(k, 0)) + 1
		var gp: Vector2 = n.get_global_transform_with_canvas().origin
		if vp.has_point(gp):
			on[k] = int(on.get(k, 0)) + 1
			var m := "mat" if n.material != null else ("pmat" if n.use_parent_material else "none")
			ys.append([gp.y, k + "|" + m, _batch_key(n), k])
		if "items" in n and n.get("items") is Array:
			cmds[k] = int(cmds.get(k, 0)) + (n.get("items") as Array).size()
	ys.sort_custom(func(a, b): return a[0] < b[0])
	var sw := 0
	for i in range(1, ys.size()):
		if String(ys[i][1]).get_slice("|", 1) != String(ys[i - 1][1]).get_slice("|", 1):
			sw += 1
	# batch-state changes along the sort order (material, texture, filter): what breaks the canvas batches, by kind pair
	var bsw := 0
	var pairs := {}
	var texs := {}
	for i in ys.size():
		texs[String(ys[i][2])] = int(texs.get(String(ys[i][2]), 0)) + 1
		if i > 0 and ys[i][2] != ys[i - 1][2]:
			bsw += 1
			var pk: String = String(ys[i - 1][3]) + ">" + String(ys[i][3])
			pairs[pk] = int(pairs.get(pk, 0)) + 1
	var pl := []
	for pk in pairs:
		pl.append([pairs[pk], pk])
	pl.sort_custom(func(a, b): return a[0] > b[0])
	var ptxt := []
	for i in mini(10, pl.size()):
		ptxt.append("%s=%d" % [pl[i][1], pl[i][0]])
	var tl := []
	for tk in texs:
		tl.append("%s=%d" % [tk, texs[tk]])
	print("DCB YSB case=%s at=%s batch_switches=%d | %s | keys: %s" % [kase, tag, bsw, " ".join(ptxt), " ".join(tl)])
	var parts := []
	var ks := cnt.keys()
	ks.sort()
	for k in ks:
		parts.append("%s=%d/%d/%d" % [k, cnt[k], int(on.get(k, 0)), int(cmds.get(k, 0))])
	print("DCB YS case=%s at=%s leaves=%d onscreen=%d mat_switches=%d dc=%d objs=%d prims=%d | %s" % [kase, tag, out.size(),
		ys.size(), sw, RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME),
		RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_OBJECTS_IN_FRAME),
		RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME), " ".join(parts)])
	_census_shadows(tag)

## fs-draw (measuring only): colony_view's shadow layer in draw (child) order: how many draw, what breaks their batches.
func _census_shadows(tag: String) -> void:
	var lay = main.colony_view.shadows if main.colony_view != null else null
	if lay == null:
		return
	var vp := Rect2(Vector2.ZERO, get_root().get_visible_rect().size).grow(160)
	var n := 0
	var vis := 0
	var on := 0
	var sw := 0
	var prev := ""
	var hist := {}
	var cls := {}
	var zs := {}
	var kids := 0
	for c in (lay as Node).get_children():
		n += 1
		cls[c.get_class()] = int(cls.get(c.get_class(), 0)) + 1
		if not (c is CanvasItem) or not (c as CanvasItem).is_visible_in_tree():
			continue
		var ci := c as CanvasItem
		vis += 1
		kids += ci.get_child_count()
		zs["z%d%s" % [ci.z_index, "r" if ci.z_as_relative else "a"]] = int(zs.get("z%d%s" % [ci.z_index, "r" if ci.z_as_relative else "a"], 0)) + 1
		if not vp.has_point(ci.get_global_transform_with_canvas().origin):
			continue
		on += 1
		var k := _batch_key(ci) + "/" + ci.get_class() + ("/flip" if ci is Sprite2D and ((ci as Sprite2D).flip_h or (ci as Sprite2D).flip_v) else "")
		hist[k] = int(hist.get(k, 0)) + 1
		if prev != "" and k != prev:
			sw += 1
		prev = k
	var hl := []
	for k in hist:
		hl.append("%s=%d" % [k, hist[k]])
	print("DCB SHAD case=%s at=%s children=%d visible=%d onscreen=%d key_switches=%d grandkids=%d light_mask=%d z=%s cls=%s | %s" % [
		kase, tag, n, vis, on, sw, kids, (lay as CanvasItem).light_mask, str(zs), str(cls), " ".join(hl)])

func _avg(a: PackedFloat64Array) -> float:
	var t := 0.0
	for v in a:
		t += v
	return t / maxf(1.0, a.size())

func _p99(a: PackedFloat64Array) -> float:
	return _pct(a, 0.99)

func _pct(a: PackedFloat64Array, q: float) -> float:
	if a.is_empty():
		return 0.0
	var f := a.duplicate()
	f.sort()
	return f[mini(f.size() - 1, int(f.size() * q))]
