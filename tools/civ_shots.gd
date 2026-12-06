extends SceneTree
## Other civilizations in the real game (lane civs): screenshots + a perf pass of game/civ_layer.gd.
##   <godot> --path . --resolution 1920x1080 -s tools/civ_shots.gd -- --no-title --seed=77 --out=DIR
##     runs main.tscn, puts the hero next to seed 77's civ 0 (stone-age camp), civ 2 (the town beyond the
##     start) and civ 1 (aliens) a few game hours in, and saves DIR/civ<N>_<day|night>.png at 2x plus
##     DIR/civ2_overview_<day|night>.png at 1x; then (lane civs2) the hover line over the living town, the town
##     shrunk to a third of its peak (outer houses abandoned: overview + its edge by day and night), then every
##     shot civ fallen into ruins (civ 2 day/night/overview + the hover line, the camp, the aliens). Then quits.
##     --only=civ2_ruins_day,... takes just the named shots (lane ruins: short local runs).
##   <godot> --headless --path . -s tools/civ_shots.gd -- --perf
##     no main: a layer on its own (seed 77, 3 game hours in): first-sight build per settlement (budgeted
##     frames: warm + layout + nodes), worst frame, items / nodes, memory, then the steady state at the
##     biggest settlement (update ms per frame, walkers; the mouse held over its site, so the hover line's
##     hit-test and text re-ask are in the number). Lane ruins: then that settlement's civ falls in view
##     (frames until its ruins swap in, the worst frame, the derelict worker build + upload), atlas memory
##     before / after, and every style built once here (style atlas MB and ms; derelict sets per tech).
##     Prints CIVPERF lines.
## Tools only: not part of the game or the test suite (cloud: tools/cloud_civ_shots.sh).

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const NightOverlay = preload("res://game/night_overlay.gd")
const CivLayer = preload("res://game/civ_layer.gd")

const TICK := 3 * 30 * 3600            # 3 game hours at 1x: the camp has a few huts, the town is a city
const SIZE := Vector2i(1920, 1080)
const SETTLE_S := 7.0                  # seconds per shot for chunk streaming + the civ layer's budgeted build
## [file name, civ id, zoom, night, hero offset from the capital's centre (tiles), state]. State (lane civs2,
## applied in order, never undone): "" as it is; "hover" + the mouse on the site; "shrunk" = peak 3x the
## people (outer houses abandoned); "edge" = shrunk, the hero at the first abandoned building; "ruins" =
## the civ has fallen; "ruins_hover" = ruins + the mouse on the site.
const SHOTS := [
	["civ0_day", 0, 2.0, false, Vector2i(3, 4), ""], ["civ0_night", 0, 2.0, true, Vector2i(3, 4), ""],
	["civ2_day", 2, 2.0, false, Vector2i(3, 4), ""], ["civ2_night", 2, 2.0, true, Vector2i(3, 4), ""],
	["civ1_day", 1, 2.0, false, Vector2i(3, 4), ""], ["civ1_night", 1, 2.0, true, Vector2i(3, 4), ""],
	["civ2_overview_day", 2, 1.0, false, Vector2i(0, 2), ""], ["civ2_overview_night", 2, 1.0, true, Vector2i(0, 2), ""],
	["civ2_hover_day", 2, 2.0, false, Vector2i(3, 4), "hover"],
	["civ2_shrunk_overview_day", 2, 1.0, false, Vector2i(0, 2), "shrunk"],
	["civ2_shrunk_edge_day", 2, 2.0, false, Vector2i(0, 0), "edge"], ["civ2_shrunk_edge_night", 2, 2.0, true, Vector2i(0, 0), "edge"],
	["civ2_ruins_day", 2, 2.0, false, Vector2i(3, 4), "ruins"], ["civ2_ruins_night", 2, 2.0, true, Vector2i(3, 4), "ruins"],
	["civ2_ruins_overview_day", 2, 1.0, false, Vector2i(0, 2), "ruins"],
	["civ2_ruins_hover_day", 2, 2.0, false, Vector2i(3, 4), "ruins_hover"],
	["civ0_ruins_day", 0, 2.0, false, Vector2i(3, 4), "ruins"],
	["civ1_ruins_day", 1, 2.0, false, Vector2i(3, 4), "ruins"], ["civ1_ruins_night", 1, 2.0, true, Vector2i(3, 4), "ruins"],
]

var out := "shots"
var perf := false
var _shots: Array = SHOTS        # --only=name,name: just those shots (their states still apply in order)
var main
var _t := 0.0
var _i := -1
var _hover := Vector2.INF        # the hovered tile (shot states "hover" / "ruins_hover")
var _shrunk := {}                # civ id -> true: peak raised once

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
		if a == "--perf":
			perf = true
		if a.begins_with("--only="):
			var want := a.substr(7).split(",")
			_shots = SHOTS.filter(func(sh: Array) -> bool: return want.has(String(sh[0])))
	if perf:
		_perf_init()
		return
	DirAccess.make_dir_recursive_absolute(out)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)

func _process(d: float) -> bool:
	if perf:
		return _perf_step()
	_t += d
	if _i < 0:
		if _t > 3.0:
			root.get_window().size = SIZE
			main.sim.tick = TICK
			_i = 0
			_start(_i)
		return false
	main.sim.day_time = _day_time(_shots[_i][3])       # hold the hour while the shot settles
	main.sim.storm_t = 0                              # clear weather (the 3 h jump skipped the first storm's date)
	main.sim.storm_next = main.sim.tick + 30 * 3600
	var cl0 = main.civ_layer
	if _hover != Vector2.INF:                         # the mouse on the site (layer-local px; the origin floats)
		cl0.mouse_local = Vector2(_hover.x * Defs.TILE_PX - cl0.origin_x, _hover.y * Defs.TILE_PX - cl0.origin_y)
	if _t > SETTLE_S and (main.civ_layer.pending() == 0 or _t > 30.0):   # (30 s: never hang a local queue)
		var img: Image = root.get_texture().get_image()
		var p := out.path_join(String(_shots[_i][0]) + ".png")
		img.save_png(p)
		var cl = main.civ_layer
		print("CIV SHOT %s %s settlements %d items %d people %d darkness %.2f layer worst frame %.2f ms derelict up %s%s" % [p, img.get_size(), cl.settlements_drawn, cl.items_drawn, cl.people_active, main.night.darkness,
			cl.worst_frame_ms, str(cl.get("dart_up_ms")), (" hover '%s'" % cl.hover_text()) if _hover != Vector2.INF else ""])
		_i += 1
		if _i >= _shots.size():
			return true
		_start(_i)
	return false

static func _day_time(night: bool) -> int:
	return Defs.NIGHT_START + 30 * 45 if night else Defs.DAY_TICKS * 35 / 100

func _start(i: int) -> void:
	var sh: Array = _shots[i]
	var s = main.sim
	var state := String(sh[5])
	var id := int(sh[1])
	if state == "shrunk" or state == "edge":
		_shrink(id)
	elif state.begins_with("ruins"):
		_fall(id)
	var c: Dictionary = s.civs.civ(id)
	var st: Dictionary = s.civs.sets[int(c.capital)]
	var off: Vector2i = sh[4]
	if state == "edge":                               # the first abandoned building: lived-in inside, empty out
		var lay: Dictionary = s.civs.layout(int(c.capital))
		var b: Array = lay.buildings[mini(int(lay.occupied), lay.buildings.size() - 1)]
		off = Vector2i(Defs.wrap_dx(int(b[1]), int(st.x)), int(b[2]) - int(st.y)) * 3 / 4
	_hover = Vector2.INF
	main.civ_layer.mouse_local = Vector2.INF
	main.civ_layer.worst_frame_ms = 0.0               # (lane ruins: the layer's worst frame per shot, incl. a fall's swap)
	if state.ends_with("hover"):
		# 6 tiles east, 1 south of the centre, unwrapped on the hero's side (the camera starts on the hero)
		_hover = Vector2(float(posmod(int(st.x) + off.x, Defs.WORLD_W) - off.x) + 6.5, float(st.y) + 1.5)
	var tx := posmod(int(st.x) + off.x, Defs.WORLD_W)
	var ty := int(st.y) + off.y
	s.hero_x = tx * Defs.SUB + Defs.SUB / 2
	s.hero_y = ty * Defs.SUB + Defs.SUB / 2
	s.prev_x = s.hero_x
	s.prev_y = s.hero_y
	s.day_time = _day_time(sh[3])
	main._set_zoom(float(sh[2]))
	main._reset_view()
	_empty_hand()
	main.mouse_override = Vector2(-4000, -4000)      # no ghost / hover outline wherever the OS cursor sits
	print("CIV GOTO %s: civ %d (%s, %s) capital %d at (%d, %d), hero tile (%d, %d)" % [sh[0], c.id, c.name, c.tech_name, c.capital, st.x, st.y, tx, ty])
	_t = 0.0

## Lane civs2 shot states: the civ was 3x bigger once (its outer houses stand empty) ...
func _shrink(id: int) -> void:
	if _shrunk.has(id):
		return
	_shrunk[id] = true
	var lc = main.sim.civs.life.civ[id]
	lc.peak = maxi(int(lc.peak), main.sim.civs.life.pop_of(id) * 1000) * 3

## ... or it has fallen: a starving year (the recipe of tests/test_civ_life.gd's collapse), 10 days on.
func _fall(id: int) -> void:
	var life = main.sim.civs.life
	if not life.alive(id):
		return
	var lc = life.civ[id]
	var peak := maxi(int(lc.peak), life.pop_of(id) * 1000)
	life.rain_civ[id] = 0
	lc.ch = 1000
	lc.ad = 5000
	lc.el = 1500
	lc.food = 0
	lc.peak = peak
	main.sim.civs.advance_to(main.sim.tick + 10 * Defs.DAY_TICKS)
	var starved: bool = not life.alive(id)
	if not starved:                                   # foragers can scrape by (a big civ's land): fell it outright
		life._collapse(lc, main.sim.tick + 10 * Defs.DAY_TICKS, null)
	print("CIV FALL civ %d (%s): %s" % [id, "starved" if starved else "collapsed by the tool", main.sim.civs.settlement(int(main.sim.civs.civs[id].capital)).line])

## An empty hand (no placement ghost), as tools/game_shots.gd does (menu bar: the hotbar is gone).
func _empty_hand() -> void:
	main.set_hand("")

# --- Perf (headless) ---------------------------------------------------------------------------------------

var _s
var _layer
var _holder: Node2D
var _cam := Vector2.ZERO
var _sids: Array = []
var _si := 0
var _stage := 0
var _frames := 0
var _worst := 0.0
var _acc := 0
var _max := 0
var _mem0 := 0
var _big := -1

func _perf_init() -> void:
	_s = Sim.new()
	_s.new_game(77)
	_s.tick = TICK
	var nb := -1
	for sid in _s.civs.sets:
		_sids.append(sid)
		var n: int = _s.civs.layout(sid).buildings.size()   # (fills the sim's plans; the layer's own first
		if n > nb:                                          #  layouts below are timed on a fresh sim)
			nb = n
			_big = sid
	_sids.sort()
	_s = Sim.new()
	_s.new_game(77)
	_s.tick = TICK
	_holder = Node2D.new()
	root.add_child(_holder)
	_layer = CivLayer.new()
	_holder.add_child(_layer)
	var ys := Node2D.new()
	ys.y_sort_enabled = true
	_holder.add_child(ys)
	_layer.sim = _s
	_layer.ysort = ys
	_layer.zoom = 2.0
	_mem0 = OS.get_static_memory_usage()
	_perf_goto(_sids[0])

func _perf_goto(sid: int) -> void:
	var st: Dictionary = _s.civs.sets[sid]
	_cam = Vector2((st.x + 0.5) * Defs.TILE_PX, (st.y + 0.5) * Defs.TILE_PX)
	_layer.set_origin(snappedf(_cam.x, 1024.0), snappedf(_cam.y, 1024.0))
	_frames = 0
	_worst = 0.0

func _perf_step() -> bool:
	_frames += 1
	var t0 := Time.get_ticks_usec()
	_layer.update_view(_cam.x, _cam.y, Vector2(960, 540), 1.0 / 60.0)
	var us := Time.get_ticks_usec() - t0
	if _stage == 0:
		_worst = maxf(_worst, us / 1000.0)
		if _frames > 3 and _layer.pending() == 0:
			var sid: int = _sids[_si]
			var tw = _layer._towns.get(sid)
			if tw != null and tw.rows != null:
				print("CIVPERF build sid %d (style %d, %d buildings): %d frames, first-sight %.1f ms main thread (warm %.1f, layout %.1f, nodes %.1f), worst frame %.2f ms, %d draws in %d row items, %d routes, %d smoke" % [
					sid, tw.style, tw.nb, _frames, tw.ms, tw.warm_ms, tw.layout_ms, tw.nodes_ms, _worst, tw.count, tw.rows.get_child_count() - 1, tw.routes.size(), tw.smoke.pts.size()])
			_si += 1
			if _si >= _sids.size():
				print("CIVPERF art build ms per style (worker): %s" % str(_layer.art_ms))
				var up := {}                                  # the main-thread part: atlas -> texture (upload)
				for st in _layer.art_ms:
					var d: Dictionary = _layer._art_lib()._cache[st]
					var tu := Time.get_ticks_usec()
					var tex := ImageTexture.create_from_image(d.image)
					up[st] = "%.2f ms %s" % [(Time.get_ticks_usec() - tu) / 1000.0, str(tex.get_size())]
				print("CIVPERF atlas upload per style (main thread): %s" % str(up))
				print("CIVPERF memory delta %.1f MB (static, after every settlement was built once)" % ((OS.get_static_memory_usage() - _mem0) / 1048576.0))
				_perf_goto(_big)
				var bst: Dictionary = _s.civs.sets[_big]   # the mouse over its site, off-centre (hover line on)
				_layer.mouse_local = Vector2((float(bst.x) + 4.5) * Defs.TILE_PX - _layer.origin_x, (float(bst.y) + 2.5) * Defs.TILE_PX - _layer.origin_y)
				_stage = 1
			else:
				_perf_goto(_sids[_si])
	elif _stage == 1:
		if _frames < 60 and _layer.pending() > 0:
			_frames = 1
		if _frames > 60:
			_acc += us
			_max = maxi(_max, us)
		if _frames == 660:
			print("CIVPERF steady at sid %d: update %.3f ms avg, %.3f ms max over 600 frames; %d settlements, %d draws, %d walkers; hover '%s'" % [
				_big, _acc / 600000.0, _max / 1000.0, _layer.settlements_drawn, _layer.items_drawn, _layer.people_active, _layer.hover_text()])
			var tb := Time.get_ticks_usec()
			for k in 1000:
				_layer._vt += 1.0 / 60.0
				_layer._update_walkers()
			print("CIVPERF walkers: %.1f us per frame for %d walkers" % [(Time.get_ticks_usec() - tb) / 1000.0, _layer.people_active])
			var th := Time.get_ticks_usec()
			for k in 1000:
				_layer._update_hover(0.0)             # a frame, mouse still: no hit-test, no re-ask
			var tq := Time.get_ticks_usec()
			for k in 1000:
				_layer._hover_t = 1.0                  # a REFRESH_S frame: hit-test + settlement(sid).line re-ask
				_layer._update_hover(0.0)
			print("CIVPERF hover: %.2f us per still frame, %.2f us per refresh (hit-test + line re-ask)" % [(tq - th) / 1000.0, (Time.get_ticks_usec() - tq) / 1000.0])
			print("CIVPERF atlas memory before the fall: %s" % _atlas_mem())
			_perf_fall(int(_s.civs.sets[_big].civ))
			_layer._layout_t = CivLayer.LAYOUT_S     # the next frame re-asks the layout (as the 2 s timer would)
			_layer.worst_frame_ms = 0.0
			_frames = 0
			_worst = 0.0
			_stage = 2
	elif _stage == 2:
		# lane ruins: the biggest settlement falls in view; frames until its ruins are swapped in
		_worst = maxf(_worst, us / 1000.0)
		var tw2 = _layer._towns.get(_big)
		var lay2: Dictionary = _s.civs.layout(_big)
		var done: bool = tw2 != null and tw2.job == null and tw2.key == int(lay2.key) and _frames > 1
		if done or _frames > 900:
			print("CIVPERF first ruin at sid %d: %s after %d frames, worst frame %.2f ms (layer update, headless CPU), derelict worker %s, upload %s" % [
				_big, "swapped in" if done else "NOT swapped in", _frames, _worst, str(_layer.get("dart_ms")), str(_layer.get("dart_up_ms"))])
			print("CIVPERF atlas memory after the fall: %s" % _atlas_mem())
			_all_styles()
			return true
	return false

## The civ falls (the recipe of _fall, on the perf pass's own sim).
func _perf_fall(id: int) -> void:
	var life = _s.civs.life
	var lc = life.civ[id]
	lc.peak = maxi(int(lc.peak), life.pop_of(id) * 1000)
	life.rain_civ[id] = 0
	lc.ch = 1000
	lc.ad = 5000
	lc.el = 1500
	lc.food = 0
	_s.civs.advance_to(_s.tick + 10 * Defs.DAY_TICKS)
	if life.alive(id):
		life._collapse(lc, _s.tick + 10 * Defs.DAY_TICKS, null)
	print("CIVPERF fall civ %d: %s" % [id, _s.civs.settlement(_big).line])

static func _bytes(d: Dictionary) -> int:
	return (d["image"] as Image).get_data().size() if d.has("image") else 0

## Atlas bytes held by civ_art's caches (live atlases; derelict sets when the lazy cache exists).
func _atlas_mem() -> String:
	var lib = _layer._art_lib()
	var lb := 0
	for st in lib._cache:
		lb += _bytes(lib._cache[st])
	var s := "live %.2f MB (%d styles)" % [lb / 1048576.0, lib._cache.size()]
	var dc = lib.get("_dcache")
	if dc != null:
		var db := 0
		for k in dc:
			db += _bytes(dc[k])
		s += ", derelict %.2f MB (%d sets: %s)" % [db / 1048576.0, dc.size(), str(dc.keys())]
	return s

## Every style built on this thread: the live atlas, then (lazy lane) each tech's derelict set.
func _all_styles() -> void:
	var lib = _layer._art_lib()
	var lazy := false
	for m: Dictionary in lib.get_script_method_list():
		if String(m.name) == "build_derelict":
			lazy = true
	var lms := 0.0
	var lmax := 0.0
	var lb := 0
	var dms := 0.0
	var dmax := 0.0
	var db := 0
	var dbmax := 0
	var nd := 0
	for st in 7:
		var d: Dictionary = lib.build_style(st)
		lms += float(d.ms)
		lmax = maxf(lmax, float(d.ms))
		lb += _bytes(d)
		if lazy:
			for t in 5:
				var dd: Dictionary = lib.build_derelict(st, t, d)
				dms += float(dd.ms)
				dmax = maxf(dmax, float(dd.ms))
				db += _bytes(dd)
				dbmax = maxi(dbmax, _bytes(dd))
				nd += 1
	print("CIVPERF all 7 styles: style atlas %.2f MB, build %.1f ms total, %.1f max per style (main thread here)" % [lb / 1048576.0, lms, lmax])
	if lazy:
		print("CIVPERF derelict sets (style x tech, built only when needed): %d sets, %.2f MB if every one were built, %.2f MB max per set; build %.1f ms avg, %.1f ms max" % [
			nd, db / 1048576.0, dbmax / 1048576.0, dms / maxi(nd, 1), dmax])
	else:
		print("CIVPERF derelict sets: none (abandoned / ruin art is built with every style)")
