extends SceneTree
## Other civilizations in the real game (lane civs): screenshots + a perf pass of game/civ_layer.gd.
##   <godot> --path . --resolution 1920x1080 -s tools/civ_shots.gd -- --no-title --seed=77 --out=DIR
##     runs main.tscn, puts the hero next to seed 77's civ 0 (stone-age camp), civ 2 (the town beyond the
##     start) and civ 1 (aliens) a few game hours in, and saves DIR/civ<N>_<day|night>.png at 2x plus
##     DIR/civ2_overview_<day|night>.png at 1x. Then quits.
##   <godot> --headless --path . -s tools/civ_shots.gd -- --perf
##     no main: a layer on its own (seed 77, 3 game hours in): first-sight build per settlement (budgeted
##     frames: warm + layout + nodes), worst frame, items / nodes, memory, then the steady state at the
##     biggest settlement (update ms per frame, walkers). Prints CIVPERF lines.
## Tools only: not part of the game or the test suite (cloud: tools/cloud_civ_shots.sh).

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const NightOverlay = preload("res://game/night_overlay.gd")
const CivLayer = preload("res://game/civ_layer.gd")

const TICK := 3 * 30 * 3600            # 3 game hours at 1x: the camp has a few huts, the town is a city
const SIZE := Vector2i(1920, 1080)
const SETTLE_S := 7.0                  # seconds per shot for chunk streaming + the civ layer's budgeted build
## [file name, civ id, zoom, night, hero offset from the capital's centre (tiles)]
const SHOTS := [
	["civ0_day", 0, 2.0, false, Vector2i(3, 4)], ["civ0_night", 0, 2.0, true, Vector2i(3, 4)],
	["civ2_day", 2, 2.0, false, Vector2i(3, 4)], ["civ2_night", 2, 2.0, true, Vector2i(3, 4)],
	["civ1_day", 1, 2.0, false, Vector2i(3, 4)], ["civ1_night", 1, 2.0, true, Vector2i(3, 4)],
	["civ2_overview_day", 2, 1.0, false, Vector2i(0, 2)], ["civ2_overview_night", 2, 1.0, true, Vector2i(0, 2)],
]

var out := "shots"
var perf := false
var main
var _t := 0.0
var _i := -1

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
		if a == "--perf":
			perf = true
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
	main.sim.day_time = _day_time(SHOTS[_i][3])       # hold the hour while the shot settles
	main.sim.storm_t = 0                              # clear weather (the 3 h jump skipped the first storm's date)
	main.sim.storm_next = main.sim.tick + 30 * 3600
	if _t > SETTLE_S and main.civ_layer.pending() == 0:
		var img: Image = root.get_texture().get_image()
		var p := out.path_join(String(SHOTS[_i][0]) + ".png")
		img.save_png(p)
		var cl = main.civ_layer
		print("CIV SHOT %s %s settlements %d items %d people %d darkness %.2f" % [p, img.get_size(), cl.settlements_drawn, cl.items_drawn, cl.people_active, main.night.darkness])
		_i += 1
		if _i >= SHOTS.size():
			return true
		_start(_i)
	return false

static func _day_time(night: bool) -> int:
	return Defs.NIGHT_START + 30 * 45 if night else Defs.DAY_TICKS * 35 / 100

func _start(i: int) -> void:
	var sh: Array = SHOTS[i]
	var s = main.sim
	var c: Dictionary = s.civs.civ(int(sh[1]))
	var st: Dictionary = s.civs.sets[int(c.capital)]
	var off: Vector2i = sh[4]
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

## An empty hotbar slot in hand (no placement ghost), as tools/game_shots.gd does.
func _empty_hand() -> void:
	var i: int = main.hotbar.find("")
	if i < 0:
		i = 8
		main.set_slot_item(i, "")
	main.select_slot(i)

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
				print("CIVPERF memory delta %.1f MB (static, after every settlement was built once)" % ((OS.get_static_memory_usage() - _mem0) / 1048576.0))
				_perf_goto(_big)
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
			print("CIVPERF steady at sid %d: update %.3f ms avg, %.3f ms max over 600 frames; %d settlements, %d draws, %d walkers" % [
				_big, _acc / 600000.0, _max / 1000.0, _layer.settlements_drawn, _layer.items_drawn, _layer.people_active])
			var tb := Time.get_ticks_usec()
			for k in 1000:
				_layer._vt += 1.0 / 60.0
				_layer._update_walkers()
			print("CIVPERF walkers: %.1f us per frame for %d walkers" % [(Time.get_ticks_usec() - tb) / 1000.0, _layer.people_active])
			return true
	return false
