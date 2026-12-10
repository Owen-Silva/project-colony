extends "res://tools/qa/soak.gd"
## Frame-spike tracer (lane day2-hitch). The QA soak (tools/qa/soak.gd, game mode) with one cheap per-frame split, so
## a long frame says WHERE it went. Run it exactly like soak.gd (same args) plus --spike=<ms> (default 250):
##   godot --path . -s tools/perf/spike_soak.gd -- --mode=game --seed=7 --days=4 ...   (tools/perf/cloud_spike.sh)
## Per frame (frame start = SceneTree.process_frame, which fires before any node _process):
##   soak  = the soak's own code after its await (its tpf sim steps, the tour's menu press, the daily save)
##   nodes = every node's _process (marker nodes at process_priority -1e6 / +1e6), with main.prof diffs
##           (sim / chunks / sprites / night / hud) and "main_other" = nodes minus those
##   flush = after the last _process until RenderingServer.frame_pre_draw (deferred calls, Control layout,
##           CanvasItem _draw callbacks, transform notifications)
##   draw  = frame_pre_draw -> frame_post_draw (GL submit; first-use shader compiles land here)
##   rest  = frame_post_draw -> next frame start (physics, input, swap)
## Logs "SPIKE ..." for every frame over --spike, "TOUR ..." per tour step for the first 3 days (that step's own ms
## and the worst frame of its window), "FRAMES ..." per game day (top 3 frames), and "SPIKE END" with the top 8.
## Deltas per frame: chunk cache (sim.world._cache), nodes, objects, texture / video memory, draw calls.

var spike_ms := 250.0
var _first: Node
var _last: Node
var _fs := 0                  # this frame's start (process_frame), usec
var _t_first := 0
var _t_last := 0
var _t_pre := 0
var _t_post := 0
var _prof0 := {}
var _prof_d := {}
var _own := 0                 # soak sim-step usec this frame
var _tour := []               # [step, usec] run this frame
var _frame_no := 0
var _snap := {}
var _top: Array = []          # the 8 worst frames (dicts)
var _day_top: Array = []
var _tour_win := {}           # current tour step window: step, step_ms, worst frame dict
var _last_day := -1
var _load: Array = []        # lane prewarm: wall ms of the first LOAD_N frames with the world up (load + prewarm frames)
const LOAD_N := 8
var _cover_walls: Array = []  # lane prewarm7: each covered frame's wall ms (stage 0, 1 = the swatch's frame, map ...)
var _cover_ms := 0.0         # lane prewarm2: wall ms of the frames drawn while the prewarm cover was up (the real load)
var _cover_n := 0
var _cover_done := false
# lane prewarm3 (steady-state A/B): plain frames (no tour step window, no cover, not the first STEADY_SKIP world frames)
# before the first daily tour ("pre": after the load) and after it ("post": after the first Build / map opens).
# "STEADY <world> seg=pre|post n= med= p95= draw_med= draw_p95=" at the end.
const STEADY_SKIP := 30
var _in_tour := false
var _tours_done := 0
var _steady := {"pre": [], "post": [], "pre_draw": [], "post_draw": []}
# lane prewarm bisect (SPIKE_PROBE=1): after load, before the day-1 tour, one cold first-use at a time, each its own
# window ("PROBE <world> <name> worst=..."): the world zoomed out (what Build's enter tween shows), the Build dock at
# full alpha (vs the prewarm's 1%), a real Build enter/leave, a real map open/close. Off by default (it warms the tour).
const PROBES := [[24, "zoom_mid"], [30, "zoom_out"], [40, "zoom_back"], [50, "build_ui_full"], [56, "build_ui_hide"],
	[62, "build_enter"], [80, "build_leave"], [95, "map_open"], [110, "map_close"], [125, ""]]
var _probe_on := false
var _pf := 0                  # frames recorded so far (world up)
var _pi := 0                  # next PROBES entry
var _pw := {}                 # open probe window: name, worst frame
var _z0 := 1.0
# lane prewarm4 (SPIKE_PROBE=2, SPIKE_VAR=<variant>; tools/perf/build_probe.sh runs one cold process per variant):
# the first Build open after the prewarm cover, with one change, then the same open again (warm). Keyed by frames
# since the cover went ("_post"): "pre" / "pre_undo" = an extra warm-up before the open (variants z112, bhold112),
# "press1" = the cold open (variants hold2 / instant change its glide; no* hide one part of the screen on its first
# frames, put back at "restore"), "press2" = the warm open. perf: a system-wide perf record around each open.
# "PROBE <world> <var>:<window> worst=..." per window, "TRACE <world> <var>:<press> i=0.. wall= draw= zoom=" for the
# first frames after each open (i=0 = the press frame; zoom = the zoom that frame drew), then quit.
const PROBES2 := [[15, "pre"], [18, "pre_mid"], [21, "pre_undo"], [25, "perf1"], [31, "press1"], [41, "restore"], [51, "leave1"],
	[61, "perf2"], [67, "press2"], [81, "leave2"], [91, "quit"]]
const TRACE_N := 5
var _probe2 := false
var _var := ""
var _b := ""                  # SPIKE_VAR before any "+flag" (+perf: perf windows, +late: the opens LATE frames later)
var _perf := false
var _late := 0
const LATE := 270
var _zq := 1.12               # SPIKE_Z: the zoom of the glide's first frame (2.0 -> 0.5 over 0.3 s, ~0.1 s frames)
var _post := 0                # frames recorded since the prewarm cover went
var _trace := {}
var _hidden: Array = []
var _hide_at := "press1"      # +p2: the nowc*/nonight hide is done at press2 (press1 = hold2), else at press1
var _skip1 := false           # c67*: no press1/leave1 (the first open is press2, post 67)
var _churn := false           # +churn: post 40, one frame of ~190 fresh GL draw states (llvmpipe variant LRU eviction test)
var _churn_n = null
var _night_off := false
var _rw := false              # +rw: post 60, one frame at 0.5 (a late "prewarm" with the content of post 60); +svw: the
var _svw_on := false          # same post-60 content drawn once into a tiny SubViewport (shared World2D, default filter
var _svw = null               # mipmapped) while the main view stays at the hero zoom (invisible warm test)
var _rwz := -1.0
var _rwt := 0

## +rw / +svw (see the vars): set at post 60, measured + undone at 61, the next frame measured at 62.
func _rw_tick() -> void:
	var now := Time.get_ticks_usec()
	if _post == 60 + _late and _rwt == 0:
		_rwz = main.zoom
		_rwt = now
		if _svw_on:
			_svw_make()
		else:
			main._set_zoom(0.5)
		print("RW %s %s set post=%d zoom=%.2f dc=%d" % [world, _var, _post, _rwz, int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME))])
	elif _post == 61 + _late and _rwt > 0:
		print("RW %s %s frame_ms=%.1f" % [world, _var, (now - _rwt) / 1000.0])
		_rwt = now
		if _svw != null:
			_svw.queue_free()
			_svw = null
			main._set_zoom(main.zoom)
		else:
			main._set_zoom(_rwz)
	elif _post == 62 + _late and _rwt > 0:
		print("RW %s %s next_ms=%.1f" % [world, _var, (now - _rwt) / 1000.0])
		_rwt = -1

## The view the glide's 0.5x frame shows, squeezed into 64x36 px; the world inherits the SubViewport's default filter
## (mipmapped linear) there while the main view resolves the same inherited filter to the project default (nearest).
func _svw_make() -> void:
	var sv := SubViewport.new()
	sv.size = Vector2i(64, 36)
	sv.world_2d = main.get_viewport().world_2d
	sv.canvas_item_default_texture_filter = Viewport.DEFAULT_CANVAS_ITEM_TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	sv.render_target_update_mode = SubViewport.UPDATE_ONCE
	var vr: Vector2 = main.get_viewport().get_visible_rect().size
	var s := 64.0 / (vr.x / 0.5)
	var c: Vector2 = main.camera.get_screen_center_position()
	sv.canvas_transform = Transform2D(0.0, Vector2(s, s), 0.0, Vector2(32, 18) - c * s)
	main.world_root.texture_filter = CanvasItem.TEXTURE_FILTER_PARENT_NODE
	root.add_child(sv)
	_svw = sv

## Draw-state inventory (llvmpipe's fragment variant key: shader x texture static state (format, POT, mips) x
## sampler (filter, repeat)): every visible canvas item under world_root (tag = child index) and the citizen labels
## layer (tag L). Lane prewarm7: keys are normalized to that key (texture CLASS p<pow2 w><pow2 h>_m<mips>_f<format>,
## not its id or size; also the "tex" property row Items draw) and each item also counts toward a DRAW CLASS =
## effective material (use_parent_material resolved) | texture class | effective filter (PARENT resolved, a mipmap
## filter on a texture without mips = its plain filter, as GLES3's gl_set_filter) | effective repeat.
## "load" = the first probe frame (just after the prewarm; INVC = its draw classes); later calls print only the kinds
## (NEWKIND) and draw classes (NEWCLASS, with where they occur) that were not there at load.
var _inv0 := {}
var _cls0 := {}
var _tex_info := {}

func _inv(what: String) -> void:
	var st := {}
	var cl := {}
	var i := 0
	for c in main.world_root.get_children():
		_inv_walk(c, str(i), st, cl, int(main.world_root.texture_filter) if main.world_root.texture_filter != 0 else 1, 1, "-")
		i += 1
	var lab = main.get_node_or_null("CitizenLabels")
	if lab != null:
		for c in lab.get_children():
			_inv_walk(c, "L", st, cl, 1, 1, "-")
	if what == "load":
		_inv0 = st
		_cls0 = cl
		print("INV %s %s:load post=%d kinds=%d classes=%d" % [world, _var, _post, st.size(), cl.size()])
		for k in st:
			print("INVK %s %s:load %s x%d" % [world, _var, k, st[k]])
		for k in cl:
			print("INVC %s %s:load %s x%d at %s" % [world, _var, k, cl[k]["n"], ",".join(cl[k]["at"].keys())])
		return
	var n := 0
	for k in st:
		if not _inv0.has(k):
			n += 1
			print("NEWKIND %s %s:%s post=%d %s x%d" % [world, _var, what, _post, k, st[k]])
	var nc := 0
	for k in cl:
		if not _cls0.has(k):
			nc += 1
			print("NEWCLASS %s %s:%s post=%d %s x%d at %s eg %s" % [world, _var, what, _post, k, cl[k]["n"], ",".join(cl[k]["at"].keys()), cl[k]["eg"]])
	print("INV %s %s:%s post=%d kinds=%d new=%d classes=%d newclasses=%d" % [world, _var, what, _post, st.size(), n, cl.size(), nc])

## [texture class, example "Class:name WxH", has mipmaps] for a texture (AtlasTexture: its base).
func _inv_tex(t) -> Array:
	if t == null or not t is Texture2D:
		return ["-", "-", false]
	var b: Texture2D = t
	while b is AtlasTexture and b.atlas != null:
		b = b.atlas
	var id := b.get_instance_id()
	if not _tex_info.has(id):
		var w := b.get_width()
		var h := b.get_height()
		var im: Image = b.get_image()
		var mips: bool = im != null and im.has_mipmaps()
		_tex_info[id] = ["p%d%d_m%d_f%d" % [int(w & (w - 1) == 0), int(h & (h - 1) == 0), int(mips) if im != null else -1, im.get_format() if im != null else -1],
			"%s:%s_%dx%d" % [b.get_class().left(6), b.resource_path.get_file() if b.resource_path != "" else str(id % 100000), w, h], mips]
	return _tex_info[id]

func _inv_walk(n: Node, tag: String, st: Dictionary, cl: Dictionary, pf: int, pr: int, pm: String) -> void:
	var f := pf
	var r := pr
	var me := pm
	if n is CanvasItem:
		if not n.visible:
			return
		var m = n.material
		var mk := "-"
		if m is ShaderMaterial and m.shader != null:
			mk = m.shader.resource_path.get_file() if m.shader.resource_path != "" else "inl%d" % (hash(m.shader.code) % 100000)
		elif m is CanvasItemMaterial:
			mk = "cim_b%d_l%d" % [m.blend_mode, m.light_mode]
		me = pm if n.use_parent_material else mk
		if n.use_parent_material:
			mk += "+upm"
		if n.texture_filter != 0:
			f = n.texture_filter
		if n.texture_repeat != 0:
			r = n.texture_repeat
		var t = null
		if n is AnimatedSprite2D and n.sprite_frames != null:
			t = n.sprite_frames.get_frame_texture(n.animation, n.frame)
		elif "texture" in n:
			t = n.get("texture")
		elif "tex" in n:
			t = n.get("tex")
		var ti: Array = _inv_tex(t)
		var scr = n.get_script()
		var k := "%s|%s|%s|%s|%s|tf%d|tr%d" % [tag, n.get_class(), scr.resource_path.get_file() if scr != null else "", mk, ti[0], n.texture_filter, n.texture_repeat]
		st[k] = int(st.get(k, 0)) + 1
		var ef := f
		if not ti[2] and ef >= 3 and ef <= 4:
			ef -= 2   # (NEAREST/LINEAR_WITH_MIPMAPS on a texture without mips samples as NEAREST/LINEAR)
		var ck := "%s|%s|f%d|r%d" % [me, ti[0], ef, r]
		if not cl.has(ck):
			cl[ck] = {"n": 0, "at": {}, "eg": "%s/%s/%s" % [tag, n.get_class(), ti[1]]}
		cl[ck]["n"] += 1
		cl[ck]["at"][tag] = true
	for c in n.get_children():
		_inv_walk(c, tag, st, cl, f, r, me)

## Per world_root child: visible canvas items under it, and their distinct materials / explicit filters.
func _kidstat(what: String) -> void:
	_inv(what)
	var out := []
	var i := 0
	for c in main.world_root.get_children():
		var st := {"n": 0, "m": {}}
		_kid_walk(c, st)
		out.append("%d:%s n=%d %s" % [i, c.name, st.n, ",".join(st.m.keys())])
		i += 1
	print("KIDSTAT %s %s:%s post=%d dc=%d | %s" % [world, _var, what, _post, int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)), " | ".join(out)])

func _kid_walk(n: Node, st: Dictionary) -> void:
	if n is CanvasItem:
		if not n.visible:
			return
		st.n += 1
		var m = n.material
		if m is ShaderMaterial and m.shader != null:
			st.m[m.shader.resource_path.get_file() if m.shader.resource_path != "" else "sh%d" % (m.shader.get_instance_id() % 10000)] = 1
		elif m is CanvasItemMaterial:
			st.m["cim_b%d_l%d" % [m.blend_mode, m.light_mode]] = 1
		if n.texture_filter != CanvasItem.TEXTURE_FILTER_PARENT_NODE:
			st.m["tf%d" % n.texture_filter] = 1
		if n is Sprite2D and n.texture != null:
			st.m["spr%dx%d" % [n.texture.get_width(), n.texture.get_height()]] = 1
	for k in n.get_children():
		_kid_walk(k, st)

## +churn: draw ~190 tiny rects, each a new sampler/texture/blend state for llvmpipe (formats x POT-ness x mips x
## blend), so its fragment variant cache must make room (LRU) if it is near its instruction cap.
func _do_churn() -> void:
	var layer := CanvasLayer.new()
	layer.layer = 99
	var fmts := [Image.FORMAT_L8, Image.FORMAT_LA8, Image.FORMAT_R8, Image.FORMAT_RG8, Image.FORMAT_RGB8, Image.FORMAT_RGBA8,
		Image.FORMAT_RGBA4444, Image.FORMAT_RGB565, Image.FORMAT_RF, Image.FORMAT_RGBAF, Image.FORMAT_RH, Image.FORMAT_RGBAH]
	var n := 0
	for f in fmts:
		for sz in [Vector2i(16, 16), Vector2i(17, 16), Vector2i(16, 17), Vector2i(17, 17)]:
			for mip in [false, true]:
				for add in [false, true]:
					var img := Image.create(sz.x, sz.y, mip, f)
					img.fill(Color(0.5, 0.5, 0.5, 1.0))
					var tr := TextureRect.new()
					tr.texture = ImageTexture.create_from_image(img)
					tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
					tr.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS if mip else CanvasItem.TEXTURE_FILTER_LINEAR
					if add:
						var m := CanvasItemMaterial.new()
						m.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
						tr.material = m
					tr.size = Vector2(2, 2)
					layer.add_child(tr)
					n += 1
	main.add_child(layer)
	_churn_n = layer
	print("CHURN %s %s post=%d items=%d" % [world, _var, _post, n])

class Marker extends Node:
	var cb: Callable
	func _process(_d: float) -> void:
		cb.call()

func _initialize() -> void:
	_probe_on = OS.get_environment("SPIKE_PROBE") == "1"
	_probe2 = OS.get_environment("SPIKE_PROBE") == "2"
	_var = OS.get_environment("SPIKE_VAR")
	_b = _var.get_slice("+", 0)
	_perf = _var == "perf" or _var.contains("+perf")
	_late = LATE if _var.contains("+late") else 0
	if _var.contains("+nosw"):
		OS.set_environment("COLONY_PREWARM_SWATCH", "0")   # lane prewarm7: the prewarm without its swatch (A/B)
	for p in _var.split("+"):   # +sw<letters>: only those swatch parts (prewarm.SWATCH_PARTS; attribution)
		if p.begins_with("sw") and p.length() > 2:
			OS.set_environment("COLONY_PREWARM_SWATCH", p.substr(2))
	if _probe2:
		OS.set_environment("COLONY_PREWARM_LOG", "1")   # prewarm prints its SWATCH line (parts, build ms)
	_hide_at = "press2" if _var.contains("+p2") else "press1"
	_skip1 = _b.begins_with("c67")
	_churn = _var.contains("+churn")
	_svw_on = _var.contains("+svw")
	_rw = _svw_on or _var.contains("+rw")
	if OS.get_environment("SPIKE_Z") != "":
		_zq = float(OS.get_environment("SPIKE_Z"))
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--spike="):
			spike_ms = float(a.substr(8))
	_first = Marker.new()
	_first.name = "SpikeFirst"
	_first.process_priority = -1000000
	_first.cb = func(): _on_first()
	_last = Marker.new()
	_last.name = "SpikeLast"
	_last.process_priority = 1000000
	_last.cb = func(): _on_last()
	root.add_child(_first)
	root.add_child(_last)
	process_frame.connect(_on_frame_start)          # connected before the soak's first await: fires first
	RenderingServer.frame_pre_draw.connect(func(): _t_pre = Time.get_ticks_usec())
	RenderingServer.frame_post_draw.connect(func(): _t_post = Time.get_ticks_usec())
	super._initialize()
	print("SPIKE tracer on: threshold %.0f ms" % spike_ms)

func _step_once(s) -> Array:
	var r: Array = super._step_once(s)
	_own += int(r[0]) + int(r[1])
	return r

func _tour_step(st: int) -> void:
	var t0 := Time.get_ticks_usec()
	super._tour_step(st)
	_tour = [st, Time.get_ticks_usec() - t0]

func _on_first() -> void:
	_t_first = Time.get_ticks_usec()
	_prof0 = main.prof.duplicate() if main != null and "prof" in main else {}

func _on_last() -> void:
	_t_last = Time.get_ticks_usec()
	_prof_d = {}
	if main != null and "prof" in main:
		for k in main.prof:
			var d: int = int(main.prof[k]) - int(_prof0.get(k, 0))
			if d > 0:
				_prof_d[k] = d

func _snapshot() -> Dictionary:
	var o := {"nodes": int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT)),
		"objects": int(Performance.get_monitor(Performance.OBJECT_COUNT)),
		"tex_mb": Performance.get_monitor(Performance.RENDER_TEXTURE_MEM_USED) / 1048576.0,
		"vid_mb": Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / 1048576.0,
		"draws": int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)),
		"chunks": -1, "tick": -1, "map": false, "menu": -1}
	if main != null and main.sim != null:
		o.tick = int(main.sim.tick)
		if main.sim.world != null:
			o.chunks = main.sim.world._cache.size()
		if "map_view" in main and main.map_view != null:
			o.map = main.map_view.visible
	return o

func _on_frame_start() -> void:
	var now := Time.get_ticks_usec()
	var playing: bool = main != null and "playing" in main and main.playing
	if _fs > 0 and playing and _t_first >= _fs:
		var sn := _snapshot()
		var ms := func(a: int, b: int) -> float: return snappedf(maxf(0.0, (b - a) / 1000.0), 0.01)
		var f := {"frame": _frame_no, "tick": sn.tick, "day": (int(sn.tick) - start_tick) / DAY if sn.tick >= 0 else -1,
			"wall": ms.call(_fs, now), "fs": _fs, "soak": ms.call(_fs, _t_first), "own_steps": snappedf(_own / 1000.0, 0.01),
			"nodes": ms.call(_t_first, _t_last), "flush": ms.call(_t_last, _t_pre) if _t_pre >= _t_last else -1.0,
			"draw": ms.call(_t_pre, _t_post) if _t_post >= _t_pre and _t_pre >= _t_last else -1.0,
			"rest": ms.call(_t_post, now) if _t_post >= _t_last else -1.0, "tour": _tour.duplicate(), "main": {},
			"d_chunks": int(sn.chunks) - int(_snap.get("chunks", sn.chunks)),
			"d_nodes": int(sn.nodes) - int(_snap.get("nodes", sn.nodes)),
			"d_objects": int(sn.objects) - int(_snap.get("objects", sn.objects)),
			"d_tex_mb": snappedf(float(sn.tex_mb) - float(_snap.get("tex_mb", sn.tex_mb)), 0.01),
			"d_vid_mb": snappedf(float(sn.vid_mb) - float(_snap.get("vid_mb", sn.vid_mb)), 0.01),
			"draws": sn.draws, "map": sn.map, "zoom": snappedf(float(main.get("zoom")) if main.get("zoom") != null else 0.0, 0.001)}
		if not _tour.is_empty():
			f.tour[1] = snappedf(int(_tour[1]) / 1000.0, 0.01)
		var mp := 0
		for k in _prof_d:
			f.main[k] = snappedf(int(_prof_d[k]) / 1000.0, 0.01)
			mp += int(_prof_d[k])
		f["main_named"] = snappedf(mp / 1000.0, 0.01)
		_record(f)
		_snap = sn
	elif playing:
		_snap = _snapshot()
	_fs = now
	_own = 0
	_tour = []
	_frame_no += 1
	if _probe_on and playing:
		_probe_tick()
	if _probe2 and playing:
		_probe2_tick()

func _probe2_tick() -> void:
	if _pi >= PROBES2.size():
		return
	var at := int(PROBES2[_pi][0])
	if at > 21:
		at += _late
	if _inv0.is_empty():
		_inv("load")
	if _rw and _rwt >= 0:
		_rw_tick()
	if _churn and _post == 40 + _late:
		_do_churn()
	elif _churn_n != null and _post >= 43 + _late:
		_churn_n.queue_free()
		_churn_n = null
	if _post < at:
		return
	var what: String = PROBES2[_pi][1]
	_pi += 1
	_close_probe()
	var bm = main.build_mode
	match what:
		"pre":
			_z0 = main.zoom
			if _b == "z112":
				main._set_zoom(_zq)
			elif _b == "bhold112":
				bm.enter()
				bm._z_t = 1.0                 # held, as the prewarm's stage 0, then the glide's first-frame zoom
				main._set_zoom(_zq)
			elif _b == "bglide":
				main.press_menu(0)            # a real (unheld) open + leave before the measured one
			elif _b == "zmid":
				main._set_zoom(0.7)           # zoom only (no Build): the glide's in-between zooms below 1
			else:
				return
		"pre_mid":
			if _b == "zmid":
				main._set_zoom(0.85)
			else:
				return
		"pre_undo":
			if _b == "z112":
				main._set_zoom(_z0)
			elif _b == "bhold112":
				bm.leave(true)
				main._set_zoom(_z0)
			elif _b == "bglide":
				main.press_menu(0)
			elif _b == "zmid":
				main._set_zoom(_z0)
			else:
				return
		"perf1", "perf2":
			_kidstat(what)
			if not _perf:
				return
			var tag := "cold" if what == "perf1" else "warm"
			var pid := OS.create_process("bash", ["-c", "sudo -n perf record -a -F 999 -k CLOCK_MONOTONIC -o qa_out/probe/perf_%s.data -- sleep 1.5 >qa_out/probe/perf_%s.log 2>&1" % [tag, tag]])
			print("PERFSTART %s %s pid=%d post=%d t=%d up=%s" % [world, tag, pid, _post, Time.get_ticks_msec(), _uptime()])
			return
		"press1", "press2":
			if _skip1 and what == "press1":
				print("SKIP %s %s:press1 post=%d (first open is press2)" % [world, _var, _post])
				return
			print("PRESS %s %s:%s post=%d t=%d up=%s gpid=%d dt=%d dark=%.2f live=%d dc=%d" % [world, _var, what, _post, Time.get_ticks_msec(), _uptime(), OS.get_process_id(),
				int(main.sim.day_time), preload("res://game/night_overlay.gd").darkness_at(int(main.sim.day_time)), main.chunks._live.size(),
				int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME))])
			if what == "press2":
				_inv("press2")
			main.press_menu(0)
			if what == "press1":
				var names := []
				for c in main.world_root.get_children():
					names.append(c.name)
				print("WORLDKIDS %s" % [names])
			if _b.begins_with("nowc") and what == _hide_at:
				for k in _b.substr(4).split("_", false):
					if int(k) >= main.world_root.get_child_count():
						continue
					var c = main.world_root.get_child(int(k))
					print("HIDE %s %s:%s child=%s %s" % [world, _var, what, k, c.name])
					_hide(c)
			if _b.begins_with("only") and what == _hide_at:
				var keep := _b.substr(4).split("_", false)
				for k in main.world_root.get_child_count():
					if not keep.has(str(k)):
						_hide(main.world_root.get_child(k))
				print("HIDE %s %s:%s only=%s of %d" % [world, _var, what, keep, main.world_root.get_child_count()])
			if _b.begins_with("nonight") and what == _hide_at:
				main.night.visible = false
				_night_off = true
			if what == "press1" and _hide_at == "press2":
				bm._z_t = 1.0                     # +p2: press1 = hold2 (Build at the hero zoom); the cold glide is press2
			if what == "press1":
				match _b:
					"hold2":
						bm._z_t = 1.0             # no glide: Build at the hero zoom (what the prewarm drew)
					"instant":
						bm._z_t = 1.0
						main._set_zoom(0.5)       # no glide: straight to Build's zoom
					"nopreview":
						_hide(bm.get("preview"))
					"noui":
						bm.ui.visible = false
					"noterr":
						_hide(main.chunks)
					"noobj":
						_hide(main.objects)
					"nocol":
						_hide(main.colony_view)
					"noworld":
						_hide(main.world_root)
			_trace = {"name": _var + ":" + what, "i": 0, "t0": Time.get_ticks_usec()}
		"restore":
			for n in _hidden:
				if is_instance_valid(n):
					RenderingServer.canvas_item_set_visible(n.get_canvas_item(), n.visible)
			_hidden.clear()
			if _night_off:
				main.night.visible = true
				_night_off = false
			if _b == "noui" and bm.is_active():
				bm.ui.visible = true
		"leave1", "leave2":
			if _skip1 and what == "leave1":
				return
			main.press_menu(0)
		"quit":
			print("PROBE2 END %s %s" % [world, _var])
			quit(0)
			return
	_pw = {"name": _var + ":" + what, "zoom": main.zoom, "worst": {}}

## Seconds since boot (/proc/uptime; = CLOCK_MONOTONIC on the runner, no suspend): lines PRESS up with perf -k mono.
func _uptime() -> String:
	var f := FileAccess.open("/proc/uptime", FileAccess.READ)   # (get_file_as_string reads 0 bytes: /proc size is 0)
	return f.get_line().get_slice(" ", 0) if f != null else ""

## Hide a canvas item at the server only (the node's own visible stays, so code that sets it each frame can't undo it).
func _hide(n) -> void:
	if n is CanvasItem:
		RenderingServer.canvas_item_set_visible(n.get_canvas_item(), false)
		_hidden.append(n)

func _probe_tick() -> void:
	if _pw.has("name") and String(_pw.name) == "zoom_out":
		main._set_zoom(0.5)               # held (nothing else may move it back meanwhile)
	if _pi >= PROBES.size() or _pf < int(PROBES[_pi][0]):
		return
	var what: String = PROBES[_pi][1]
	_pi += 1
	_close_probe()
	var bm = main.build_mode
	match what:
		"zoom_mid":
			_z0 = main.zoom
			main._set_zoom(1.25)            # lane prewarm2: the 1..1.5x band (terrain straight to the screen, nearest)
		"zoom_out":
			main._set_zoom(0.5)
		"zoom_back":
			main._set_zoom(_z0)
		"build_ui_full":
			bm.ui.get_child(0).modulate.a = 1.0
			bm.ui.visible = true
			bm._layout()
		"build_ui_hide":
			bm.ui.visible = false
		"build_enter", "build_leave":
			main.press_menu(0)
		"map_open", "map_close":
			main.press_menu(2)
	if what != "":
		_pw = {"name": what, "zoom": main.zoom, "worst": {}}

func _close_probe() -> void:
	if _pw.is_empty():
		return
	var w: Dictionary = _pw.worst
	if not w.is_empty():
		print("PROBE %s %s worst=%.1f draw=%.1f flush=%.1f nodes=%.1f draws=%d d_nodes=%d d_chunks=%d zoom=%.2f frame=%d" % [
			world, String(_pw.name), float(w.wall), float(w.draw), float(w.flush), float(w.nodes), int(w.draws),
			int(w.d_nodes), int(w.d_chunks), float(_pw.zoom), int(w.frame)])
	_pw = {}

func _record(f: Dictionary) -> void:
	_pf += 1
	if not _trace.is_empty():
		print("TRACE %s %s i=%d at=%.0f wall=%.1f draw=%.1f flush=%.1f nodes=%.1f zoom=%.3f draws=%d d_nodes=%d d_objects=%d d_chunks=%d d_tex_mb=%.2f" % [
			world, String(_trace.name), int(_trace.i), (int(f.fs) - int(_trace.t0)) / 1000.0, float(f.wall), float(f.draw), float(f.flush), float(f.nodes),
			float(f.zoom), int(f.draws), int(f.d_nodes), int(f.d_objects), int(f.d_chunks), float(f.d_tex_mb)])
		_trace.i = int(_trace.i) + 1
		if int(_trace.i) >= TRACE_N:
			_trace = {}
	if not _pw.is_empty() and (_pw.worst.is_empty() or float(f.wall) > float(_pw.worst.wall)):
		_pw.worst = f
	if not _cover_done:
		if main.get_node_or_null("Prewarm") != null:
			_cover_ms += float(f.wall)
			_cover_n += 1
			_cover_walls.append("%.0f" % float(f.wall))
		elif _cover_n > 0 or _pf > 2:
			_cover_done = true
			print("PREWARM %s cover_frames=%d cover_ms=%.1f (load + warm-up until the first frame the player sees) walls=%s" % [world, _cover_n, _cover_ms, ",".join(_cover_walls)])
	else:
		_post += 1
	_steady_add(f)
	if _load.size() < LOAD_N:
		_load.append(float(f.wall))
		if _load.size() == LOAD_N:
			var sum := 0.0
			for w in _load:
				sum += float(w)
			print("LOAD %s first%d_ms=%.1f frames=%s" % [world, LOAD_N, sum, JSON.stringify(_load)])
	var d: int = int(f.day)
	if d != _last_day:
		if _last_day >= 0:
			_print_day()
		_last_day = d
	if float(f.wall) > spike_ms:
		print("SPIKE %s %s" % [world, JSON.stringify(f)])
	_push_top(_top, f, 8)
	_push_top(_day_top, f, 3)
	# tour windows: the step that ran this frame opens a window; report the worst frame inside it at the next step
	if not (f.tour as Array).is_empty():
		_close_tour()
		_tour_win = {"step": f.tour[0], "step_ms": f.tour[1], "day": d, "worst": f}
	elif not _tour_win.is_empty() and float(f.wall) > float(_tour_win.worst.wall):
		_tour_win.worst = f

func _steady_add(f: Dictionary) -> void:
	var tr: Array = f.tour
	if not tr.is_empty():
		_in_tour = int(tr[0]) < 20
		if int(tr[0]) == 20:
			_tours_done += 1
		return                                   # the frame a step ran in: not plain
	if _in_tour or _pf <= STEADY_SKIP or main.get_node_or_null("Prewarm") != null:
		return
	var seg := "pre" if _tours_done == 0 else "post"
	(_steady[seg] as Array).append(float(f.wall))
	(_steady[seg + "_draw"] as Array).append(maxf(0.0, float(f.draw)))

static func _qpct(a: Array, q: float) -> float:
	if a.is_empty():
		return -1.0
	var b := a.duplicate()
	b.sort()
	return float(b[clampi(int(round(q * (b.size() - 1))), 0, b.size() - 1)])

func _print_steady() -> void:
	for seg in ["pre", "post"]:
		var a: Array = _steady[seg]
		var d: Array = _steady[seg + "_draw"]
		print("STEADY %s seg=%s n=%d med=%.1f p95=%.1f mean=%.1f draw_med=%.1f draw_p95=%.1f prewarm_env=%s" % [world, seg,
			a.size(), _qpct(a, 0.5), _qpct(a, 0.95), _mean(a), _qpct(d, 0.5), _qpct(d, 0.95),
			OS.get_environment("COLONY_PREWARM") + "/" + OS.get_environment("COLONY_PREWARM_PRESS")])

static func _mean(a: Array) -> float:
	if a.is_empty():
		return -1.0
	var t := 0.0
	for v in a:
		t += float(v)
	return t / a.size()

func _close_tour() -> void:
	if _tour_win.is_empty():
		return
	if int(_tour_win.day) <= 3:
		var w: Dictionary = _tour_win.worst
		print("TOUR %s day=%d step=%d step_ms=%.1f worst_frame=%.1f (frame %d: soak=%.1f nodes=%.1f flush=%.1f draw=%.1f rest=%.1f main=%s d_nodes=%d d_chunks=%d)" % [
			world, int(_tour_win.day), int(_tour_win.step), float(_tour_win.step_ms), float(w.wall), int(w.frame),
			float(w.soak), float(w.nodes), float(w.flush), float(w.draw), float(w.rest), JSON.stringify(w.main),
			int(w.d_nodes), int(w.d_chunks)])
	_tour_win = {}

func _print_day() -> void:
	_close_tour()
	for f in _day_top:
		print("FRAMES %s day=%d %s" % [world, _last_day, JSON.stringify(f)])
	_day_top = []

func _push_top(arr: Array, f: Dictionary, n: int) -> void:
	arr.append(f)
	arr.sort_custom(func(a, b): return float(a.wall) > float(b.wall))
	if arr.size() > n:
		arr.resize(n)

func _finish() -> void:
	_print_day()
	_print_steady()
	for f in _top:
		print("SPIKE END %s %s" % [world, JSON.stringify(f)])
	super._finish()
