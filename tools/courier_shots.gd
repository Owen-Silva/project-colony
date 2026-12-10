extends SceneTree
## Courier screenshots (lane letters-art): runs the real game (--no-title --mp-players=3, I am Sam = player 0) with a
## real Letters object (sim/letters.gd) handed to the views through CourierLayer.letters_override (the base sim has
## no `letters` yet) and hand-made couriers on straight paths round my hero. Saves to --out=DIR:
##   close_1x_<w>x<h>.png      couriers walking near my hero at 1x zoom (1280x720, 1366x768, 2560x1440)
##   close_crop_a/b.png        a 4x nearest crop round Jake's gift courier, two walk frames apart
##   forest_1x.png / forest_2x.png (+ _crop)  a courier in the densest forest near home
##   hover_third.png (+ _crop) the card over Ana's courier to Jake (I am neither: no "to" line)
##   hover_recipient.png (+ _crop)  the card over Jake's courier to me (the "to" line)
##   hover_sender.png (+ _crop)     the card over my own courier to Ana
##   map.png (+ _crop)         the M map: envelopes for the couriers, the first-letter marks at Jake's and Ana's homes
##   minimap_crop.png          the minimap corner (4x)
##   home_label_<w>x<h>.png (+ _crop)  lane letters-art: a courier whose label would print over the "Home" marker's
##                             name (my hero 4 tiles south), at 1280x720, 1366x768 and 2560x1440: the label is lifted
##                             clear of it (COURIER LABEL line: staged = it did overlap before, overlap = after)
## Perf first (lane letters-art; before any courier exists, at 1280x720 1x): frame windows with 0, 1 and 3 couriers
## (after a warm-up; wall clock per frame = process + render, plus Performance TIME_PROCESS and the layer's own
## update_view time) and the frame a courier first appears (cold: sprite set built) vs a later appearance (warm:
## pooled). Prints "COURIER PERF n=<0|1|3> frames=.. med_us=.. p95_us=.. max_us=.. max_frame=.. proc_med_us=..
## proc_max_us=.. layer_med_us=.. layer_max_us=.." and "COURIER FIRST cold_us=.. warm_us=.. cold_frame_us=..
## warm_frame_us=.." (cold_us / warm_us = update_view on that frame; *_frame_us = the whole frame).
## Couriers: A Jake->Sam with a gift (leg 0), B Sam->Ana (mine), C Ana->Jake (third party), D Ana's courier on leg 1
## (walking home). Each is re-placed mid-path just before every shot (t0 = tick - cum[k]): nothing steps them.
## Prints "COURIER SHOT <path> <size>", "COURIER HOVER <name> <text>", "COURIER LABEL ...", "COURIER PERF ...",
## "COURIER FIRST ..." and "COURIER FAIL ..." lines.
## Usage: <godot> --path . --resolution 1280x720 -s tools/courier_shots.gd -- --no-title --mp-players=3 --seed=11 --out=DIR
## Cloud: tools/cloud_courier_shots.sh.

const Defs = preload("res://sim/defs.gd")
const Letters = preload("res://sim/letters.gd")
const CourierLayer = preload("res://game/courier_layer.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const PixelFont = preload("res://ui/theme/pixel_font.gd")
const T = Defs.Terrain

const FAR_CURSOR := Vector2(-4000, -4000)
const PATH_LEN := 40
const MID := 20                       # the tile index each courier stands on at a shot
const SIZES := [Vector2i(1280, 720), Vector2i(1366, 768), Vector2i(2560, 1440)]
const PERF_WARM := 60                 # frames before each perf window
const PERF_N := 150                   # frames per perf window
const HOME_SOUTH := 4                 # my hero this many tiles south of the Home marker for the home_label shots

var main
var out := "shots"
var _t := 0.0
var _step := 0
var _lt
var _home := Vector2i.ZERO            # my hero's tile at the start
var _forest := Vector2i(-1, -1)
var _c := {}                          # name -> courier dict
var _forest_on := false               # the forest courier F was added
var _fails := 0
var _size_i := 0                      # SIZES index of the close / home_label round
var _home_wp := Vector2i(-1, -1)      # the Home marker's tile
# perf
var _pf := 0                          # perf phase
var _pf_k := 0                        # frames in the phase
var _prev_us := 0
var _wall := PackedInt32Array()       # this window: whole frame (us), process (us), layer update_view (us)
var _proc := PackedInt32Array()
var _lay := PackedInt32Array()
var _lay_wf := 0
var _cold := PackedInt32Array([-1, -1])   # [update_view us, frame us] on the first appearance
var _warm := PackedInt32Array([-1, -1])

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
	DirAccess.make_dir_recursive_absolute(out)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)

func _finalize() -> void:
	CourierLayer.letters_override = null

func _process(d: float) -> bool:
	_t += d
	var now := Time.get_ticks_usec()
	var frame_us := now - _prev_us if _prev_us > 0 else 0
	_prev_us = now
	var s = main.sim if main != null else null
	match _step:
		0:
			if _t > 3.0:
				if s.players.size() < 3:
					_fail("only %d players (run with --mp-players=3)" % s.players.size())
					return true
				root.gui_disable_input = true
				main.mouse_override = FAR_CURSOR
				main.set_hand("")
				var names := ["Sam", "Jake", "Ana"]
				for k in 3:
					s.players[k].name = names[k]
				_home = Vector2i(s.hero_x / Defs.SUB, s.hero_y / Defs.SUB)
				_setup_letters(s)
				if _lt == null or _c.size() < 4:
					_fail("letters setup failed (see the SCRIPT ERROR above)")
					return _done()
				s.events.clear()
				main._set_zoom(1.0)
				print("COURIER SHOT setup: me %d, hero %s, homes %s %s %s, day_time %d, colours %s" % [main.me, _home,
					s.players[0].colony.home, s.players[1].colony.home, s.players[2].colony.home, s.day_time,
					[s.players[0].color, s.players[1].color, s.players[2].color]])
				_next()
		1:
			if _perf(s, frame_us):
				_lt.couriers.clear()
				for k in ["A", "B", "C", "D"]:
					_lt.couriers.append(_c[k])
				_place_near(s)
				_next()
		# per size: the close shot, then the Home-label case
		2:
			if _t > 2.0:
				_place_near(s)
				_next()
		3:
			if _t > 0.4:
				_shot("close_1x_%dx%d" % [SIZES[_size_i].x, SIZES[_size_i].y])
				if _size_i == 0:
					_crop("close_crop_a", _screen_of(int(_c.A.id)), Vector2i(150, 100), 4)
				_next()
		4:
			if _t > 0.2:
				if _size_i == 0:
					_crop("close_crop_b", _screen_of(int(_c.A.id)), Vector2i(150, 100), 4)
				_home_wp = _home_marker(s)
				if _home_wp.x < 0:
					_fail("no Home marker waypoint")
					_step = 7
					_t = 0.0
				else:
					_lt.couriers.clear()
					_hero_to(s, _home_wp + Vector2i(0, HOME_SOUTH))
					_next()
		5:
			if _t > 1.2:
				_stage_home(s)
				_next()
		6:
			_at_mid(s, _c.H)
			if _t > 0.5:
				_home_shot(s)
				_next()
		7:
			_lt.couriers.clear()
			for k in ["A", "B", "C", "D"]:
				_lt.couriers.append(_c[k])
			_hero_to(s, _home)
			_size_i += 1
			if _size_i < SIZES.size():
				root.get_window().size = SIZES[_size_i]
				_step = 2
				_t = 0.0
			else:
				root.get_window().size = SIZES[0]
				_next()
		8:
			if _t > 2.0:
				_next()
		# hover: third party (Ana's courier to Jake), recipient (Jake's to me), sender (mine to Ana); the couriers are
		# held mid-path every frame so the pointer stays on them
		9:
			_place_near(s)
			_hover_on("C")
			if _t > 0.5:
				_hover_shot("hover_third", "C")
				_next()
		10:
			_place_near(s)
			_hover_on("A")
			if _t > 0.5:
				_hover_shot("hover_recipient", "A")
				_next()
		11:
			_place_near(s)
			_hover_on("B")
			if _t > 0.5:
				_hover_shot("hover_sender", "B")
				main.mouse_override = FAR_CURSOR
				_crop("minimap_crop", _minimap_centre(), _minimap_size(), 4)
				_place_near(s)
				main.open_map()
				_next()
		12:
			if _t > 1.2:
				_shot("map")
				var vp: Vector2 = root.get_visible_rect().size
				_crop("map_crop", vp * 0.5, Vector2i(320, 180), 3)
				# then half-way to Ana's colony: her first-letter marker clears the goal cards on the left
				var hm: Vector2i = s.players[2].colony.home
				main.map_view.center_on(float(_home.x + hm.x) * 0.5 + 0.5, float(_home.y + hm.y) * 0.5 + 0.5)
				_next()
		13:
			if _t > 0.6:
				_shot("map_west")
				var vp: Vector2 = root.get_visible_rect().size
				_crop("map_west_crop", vp * 0.5, Vector2i(640, 300), 2)
				main.close_map()
				_forest = _find_forest(s)
				if _forest.x < 0:
					_fail("no forest found near home")
					return _done()
				_hero_to(s, _passable_near(s, _forest + Vector2i(0, 2)))   # close: at 2x the courier must clear the top bar
				_next()
		14:
			if _t > 2.5:
				_place_forest(s)
				_next()
		15:
			if _t > 0.4:
				_shot("forest_1x")
				_crop("forest_1x_crop", _screen_of(int(_c.F.id)), Vector2i(200, 130), 4)
				main._set_zoom(2.0)
				_next()
		16:
			if _t > 1.0:
				_place_forest(s)
				_next()
		17:
			if _t > 0.4:
				_shot("forest_2x")
				_crop("forest_2x_crop", _screen_of(int(_c.F.id)), Vector2i(260, 170), 3)
				return _done()
	return false

# --- perf -------------------------------------------------------------------------------------------------------

## The perf phases, one call per frame (frame_us = the last whole frame). True when done. Couriers are added in this
## script's _process, which runs before the nodes' (main -> courier_layer.update_view) in the same frame, so the frame
## a courier first shows is measured on the next call.
func _perf(s, frame_us: int) -> bool:
	var cl = main.courier_layer
	_pf_k += 1
	match _pf:
		0:   # warm-up, no courier
			if _pf_k >= PERF_WARM:
				_win_start(cl)
				_pf_next()
		1:   # window, 0 couriers
			_win_add(cl, frame_us)
			if _wall.size() >= PERF_N:
				_win_print(0)
				_lt.couriers.append(_c.A)
				_at(s, _c.A, MID - 4)
				_pf_next()
		2:   # the first courier ever showed last frame (cold: its walker + banner pair; the sprite set was built on frame 1)
			_cold[0] = int(cl.last_usec)
			_cold[1] = frame_us
			if cl.couriers_shown < 1:
				_fail("perf: the first courier is not on screen (cold numbers are not a first appearance)")
			_pf_next()
		3:   # warm-up, 1 courier
			if _pf_k >= PERF_WARM:
				_win_start(cl)
				_pf_next()
		4:   # window, 1 courier
			_win_add(cl, frame_us)
			if _wall.size() >= PERF_N:
				_win_print(1)
				_lt.couriers.append(_c.B)
				_lt.couriers.append(_c.C)
				for k in ["A", "B", "C"]:
					_at(s, _c[k], MID - 4)
				_pf_next()
		5:   # warm-up, 3 couriers
			if _pf_k >= PERF_WARM:
				_win_start(cl)
				_pf_next()
		6:   # window, 3 couriers
			_win_add(cl, frame_us)
			if _wall.size() >= PERF_N:
				_win_print(3)
				_lt.couriers.clear()
				_pf_next()
		7:   # no courier for a while (walkers back in the pool), then A again
			if _pf_k >= 30:
				_lt.couriers.append(_c.A)
				_at(s, _c.A, MID - 4)
				_pf_next()
		8:   # A showed again last frame (warm: pooled walker, built textures)
			_warm[0] = int(cl.last_usec)
			_warm[1] = frame_us
			if cl.couriers_shown < 1:
				_fail("perf: the second appearance is not on screen")
			print("COURIER FIRST cold_us=%d warm_us=%d cold_frame_us=%d warm_frame_us=%d worst_usec=%d art_usec=%d" % [_cold[0],
				_warm[0], _cold[1], _warm[1], int(cl.worst_usec), int(cl.art_usec)])
			return true
	return false

func _pf_next() -> void:
	_pf += 1
	_pf_k = 0

func _win_start(cl) -> void:
	_wall.clear()
	_proc.clear()
	_lay.clear()
	_lay_wf = int(cl.work_frames)

## One frame into the window: the whole last frame, its process time and the layer's update_view (0 when the layer
## did no work that frame: no courier).
func _win_add(cl, frame_us: int) -> void:
	_wall.append(frame_us)
	_proc.append(int(Performance.get_monitor(Performance.TIME_PROCESS) * 1000000.0))
	var wf := int(cl.work_frames)
	_lay.append(int(cl.last_usec) if wf != _lay_wf else 0)
	_lay_wf = wf

func _win_print(n: int) -> void:
	var mx := 0
	var at := 0
	for i in _wall.size():
		if _wall[i] > mx:
			mx = _wall[i]
			at = i
	print("COURIER PERF n=%d frames=%d med_us=%d p95_us=%d max_us=%d max_frame=%d proc_med_us=%d proc_max_us=%d layer_med_us=%d layer_max_us=%d shown=%d" % [
		n, _wall.size(), _pct(_wall, 0.5), _pct(_wall, 0.95), mx, at, _pct(_proc, 0.5), _pct(_proc, 1.0),
		_pct(_lay, 0.5), _pct(_lay, 1.0), int(main.courier_layer.couriers_shown)])

## The q quantile of a (nearest rank on a sorted copy).
static func _pct(a: PackedInt32Array, q: float) -> int:
	if a.is_empty():
		return 0
	var b := a.duplicate()
	b.sort()
	var i := clampi(int(ceilf(q * float(b.size()))) - 1, 0, b.size() - 1)
	return b[i]

## Courier c at path index i next tick (it walks on from there).
func _at(s, c: Dictionary, i: int) -> void:
	var cum: PackedInt32Array = _lt.cum_of(c)
	c.t0 = int(s.tick) - int(cum[i]) + 1

# --- the Home label case ----------------------------------------------------------------------------------------

## My Home marker's tile (auto "home" waypoint), or (-1, -1).
func _home_marker(s) -> Vector2i:
	var ex = s.players[int(main.me)].explore
	if ex == null:
		return Vector2i(-1, -1)
	for w in ex.waypoints:
		var wd: Dictionary = w
		if String(wd.get("auto", "")) == "home":
			return Vector2i(int(wd.get("x", 0)), int(wd.get("y", 0)))
	return Vector2i(-1, -1)

## The Home marker's name box on screen: the waypoint label box nearest above its pin. Rect2() when not drawn.
func _home_box(at: Vector2) -> Rect2:
	var wm = main.get("wp_markers")
	var tk = wm.get("_taken") if wm != null else null
	var best := Rect2()
	var bd := INF
	if not (tk is Array):
		return best
	var k := float(GameTheme.ui_scale)
	var want := at - Vector2(0.0, 11.0 * (k + 1.0) + 3.0 * k + 4.5 * k)   # pin height + gap + half a line
	for o in tk:
		var r: Rect2 = o
		if r.size.y > 9.0 * k * 3.0:
			continue   # the minimap rect
		var dd := r.get_center().distance_to(want)
		if dd < bd:
			bd = dd
			best = r
	return best

## Courier H (Jake's, to me) walking east along the row whose label box would sit most on the Home name at this
## size and ui scale; held at the Home marker's column.
func _stage_home(s) -> void:
	var cl = main.courier_layer
	var z := float(main.zoom)
	var k := float(GameTheme.ui_scale)
	var tp := float(Defs.TILE_PX)
	var pin: Vector2 = cl.get_global_transform_with_canvas() * Vector2((float(_home_wp.x) + 0.5) * tp - cl.origin_x, (float(_home_wp.y) + 0.5) * tp - cl.origin_y)
	var hb := _home_box(pin)
	var lw := float(PixelFont.text_width(CourierLayer.label_text(s, 1))) * k
	var best_dy := 0
	var best_a := -1.0
	for dy in range(-4, 3):
		var feet := pin + Vector2(0.0, float(dy) * tp * z)
		var box: Rect2 = CourierLayer.label_box_at(feet - Vector2(0.0, CourierLayer.LABEL_LIFT * z), lw, k)
		var a := box.intersection(hb).get_area()
		if a > best_a:
			best_a = a
			best_dy = dy
	_c.H = _courier(6, 1, 0, _home_wp + Vector2i(0, best_dy), 1)
	_lt.forget(_c.H)
	_lt.couriers.append(_c.H)
	_at_mid(s, _c.H)
	print("COURIER LABEL stage %dx%d: ui_scale %d, home %s, pin %s, home box %s, courier row %+d, natural overlap %.0f px2" % [
		SIZES[_size_i].x, SIZES[_size_i].y, GameTheme.ui_scale, _home_wp, pin.round(), hb, best_dy, best_a])

func _home_shot(s) -> void:
	var cl = main.courier_layer
	var nm := "home_label_%dx%d" % [SIZES[_size_i].x, SIZES[_size_i].y]
	var n = cl.node_of(int(_c.H.id))
	var k := float(GameTheme.ui_scale)
	var z := float(main.zoom)
	var feet: Vector2 = (n as Node2D).get_global_transform_with_canvas().origin if n != null else Vector2.ZERO
	var lw := float(PixelFont.text_width(CourierLayer.label_text(s, 1))) * k
	var natural: Rect2 = CourierLayer.label_box_at((feet - Vector2(0.0, CourierLayer.LABEL_LIFT * z)).round(), lw, k)
	var pin: Vector2 = cl.get_global_transform_with_canvas() * Vector2((float(_home_wp.x) + 0.5) * Defs.TILE_PX - cl.origin_x, (float(_home_wp.y) + 0.5) * Defs.TILE_PX - cl.origin_y)
	var hb := _home_box(pin)
	var staged := hb.size != Vector2.ZERO and natural.intersects(hb)
	var drawn: Rect2 = cl.label_rect(0) if int(cl.label_count()) > 0 else Rect2()
	var over := drawn.size != Vector2.ZERO and drawn.intersects(hb)
	print("COURIER LABEL %s: staged=%s natural %s, home %s, drawn %s, labels %d, nudged %d, skipped %d, overlap=%s" % [nm,
		staged, natural, hb, drawn, int(cl.label_count()), int(cl.labels_nudged), int(cl.labels_skipped), over])
	if n == null:
		_fail("%s: courier H not drawn" % nm)
	elif not staged:
		_fail("%s: staging missed (the courier label would not reach the Home label)" % nm)
	if over:
		_fail("%s: the courier label still overlaps the Home label" % nm)
	_shot(nm)
	_crop(nm + "_crop", pin, Vector2i(int(240.0 * k / 2.0), int(150.0 * k / 2.0)), 3 if k <= 2.0 else 2)

func _done() -> bool:
	var cl = main.courier_layer
	print("COURIER SHOT done: fails %d, pool %d, work_frames %d, worst_usec %d" % [_fails, cl.pool_size(), cl.work_frames, cl.worst_usec])
	return true

func _next() -> void:
	_step += 1
	_t = 0.0

func _fail(msg: String) -> void:
	_fails += 1
	print("COURIER FAIL " + msg)

# --- letters ----------------------------------------------------------------------------------------------------

## A courier on a straight east-west path of PATH_LEN tiles whose MID tile is `mid`, walking `dir`.
func _courier(id: int, pid: int, to: int, mid: Vector2i, dir: int, n: int = 0, leg: int = 0) -> Dictionary:
	var keys := PackedInt32Array()
	for i in PATH_LEN:
		keys.append(Defs.tkey(mid.x + dir * (i - MID), mid.y))
	return {"id": id, "pid": pid, "to": to, "letter": id, "leg": leg, "path": keys, "t0": 0, "res": 0, "n": n, "lost": false}

func _setup_letters(s) -> void:
	_lt = Letters.new()
	var h := _home
	# A, B, D stand on open land (real couriers never walk on water); C stays at the forest edge for the x-ray look
	_c.A = _courier(1, 1, 0, _land(s, h + Vector2i(10, 3), -1), -1, 4)   # Jake -> me, a gift, walking west
	_c.B = _courier(2, 0, 2, _land(s, h + Vector2i(-5, -3), 1), 1)       # mine -> Ana, walking east
	_c.C = _courier(3, 2, 1, h + Vector2i(-3, 5), 1)                     # Ana -> Jake (I am neither)
	_c.D = _courier(4, 2, 0, _land(s, h + Vector2i(2, -4), 1), 1, 0, 1)  # Ana's, delivered to me, walking home
	for k in ["A", "B", "C", "D"]:   # the couriers go on the road in the perf phase (none before: the 0 window)
		var c: Dictionary = _c[k]
		_lt.letters.append({"id": int(c.letter), "from": int(c.pid), "to": int(c.to), "text": "a private letter",
			"res": int(c.res), "n": int(c.n), "got": -1, "sent": int(s.tick), "state": "road", "at": -1, "read": false})
	for k in [1, 2]:   # the first letter from each has reached me: their colony is marked on my map
		var hm: Vector2i = s.players[k].colony.home
		_lt.marks_list.append({"to": 0, "from": k, "x": hm.x, "y": hm.y})
	CourierLayer.letters_override = _lt

## Each near courier MID tiles along its path at the next tick (so it walks a little before the shot).
func _place_near(s) -> void:
	for k in ["A", "B", "C", "D"]:
		_at_mid(s, _c[k])

func _at_mid(s, c: Dictionary) -> void:
	var cum: PackedInt32Array = _lt.cum_of(c)
	c.t0 = int(s.tick) - int(cum[MID]) + 4

func _place_forest(s) -> void:
	if not _forest_on:
		_c.F = _courier(5, 2, 1, _forest, 1)                   # Ana -> Jake through the trees (I am neither)
		_lt.couriers.append(_c.F)
		_forest_on = true
	_at_mid(s, _c.F)

# --- hover ------------------------------------------------------------------------------------------------------

func _hover_on(k: String) -> void:
	main.mouse_override = _screen_of(int(_c[k].id)) + Vector2(0, -12.0 * float(main.zoom))

func _hover_shot(name: String, k: String) -> void:
	var cl = main.courier_layer
	var txt: String = cl.hover_text()
	print("COURIER HOVER %s shown=%s text=%s" % [name, cl.hover_shown(), txt.replace("\n", " | ")])
	if not cl.hover_shown():
		_fail("%s: no hover card over courier %s" % [name, k])
	if txt.contains("private letter"):
		_fail("%s: the letter text shows" % name)
	_shot(name)
	_crop(name + "_crop", _screen_of(int(_c[k].id)) + Vector2(90, -20), Vector2i(340, 150), 3)   # the card sits above-right

# --- forest -----------------------------------------------------------------------------------------------------

## The centre of the 14x5 tile window with the most forest within 70 tiles of my hero (rows of forest flags, then a
## sliding sum).
func _find_forest(s) -> Vector2i:
	var r := 70
	var w := 2 * r + 1
	var f := PackedByteArray()
	f.resize(w * w)
	for y in w:
		for x in w:
			f[y * w + x] = 1 if s.world.tile(_home.x - r + x, _home.y - r + y) == T.FOREST else 0
	var best := -1
	var at := Vector2i(-1, -1)
	for y in range(2, w - 2):
		var col := PackedInt32Array()
		col.resize(w)
		for x in w:
			col[x] = f[(y - 2) * w + x] + f[(y - 1) * w + x] + f[y * w + x] + f[(y + 1) * w + x] + f[(y + 2) * w + x]
		var sum := 0
		for x in 14:
			sum += col[x]
		for x in range(14, w):
			if sum > best and absi(x - 7 - r) + absi(y - r) > 12:   # not on top of my colony
				best = sum
				at = Vector2i(_home.x - r + x - 7, _home.y - r + y)
			sum += col[x] - col[x - 14]
	print("COURIER SHOT forest at %s: %d of 70 tiles forest" % [at, best])
	return at

## The nearest tile to t (rings out to 7) where a courier walking `dir` stands on open land: the tile behind it and
## the next three ahead are passable and not forest.
func _land(s, t: Vector2i, dir: int) -> Vector2i:
	for r in 8:
		for oy in range(-r, r + 1):
			for ox in range(-r, r + 1):
				if maxi(absi(ox), absi(oy)) != r:
					continue
				var ok := true
				for k in range(-1, 4):
					var x := t.x + ox + dir * k
					var y := t.y + oy
					if not s.world.passable(x, y) or s.world.tile(x, y) == T.FOREST:
						ok = false
						break
				if ok:
					return t + Vector2i(ox, oy)
	print("COURIER SHOT no open land near %s" % t)
	return t

func _passable_near(s, t: Vector2i) -> Vector2i:
	for r in 8:
		for oy in range(-r, r + 1):
			for ox in range(-r, r + 1):
				if maxi(absi(ox), absi(oy)) == r and s.world.passable(t.x + ox, t.y + oy):
					return t + Vector2i(ox, oy)
	return t

func _hero_to(s, t: Vector2i) -> void:
	s.hero_x = t.x * Defs.SUB + Defs.SUB / 2
	s.hero_y = t.y * Defs.SUB + Defs.SUB / 2
	s.prev_x = s.hero_x
	s.prev_y = s.hero_y

# --- shots ------------------------------------------------------------------------------------------------------

## A courier's feet on screen (viewport px), or the screen centre when it is not drawn.
func _screen_of(id: int) -> Vector2:
	var n = main.courier_layer.node_of(id)
	if n == null:
		_fail("courier %d not drawn" % id)
		return root.get_visible_rect().size * 0.5
	return (n as Node2D).get_global_transform_with_canvas().origin

func _minimap_centre() -> Vector2:
	var m = main.minimap
	if m == null:
		return Vector2(80, 80)
	return (m as Control).get_global_rect().get_center()

func _minimap_size() -> Vector2i:
	var m = main.minimap
	if m == null:
		return Vector2i(160, 160)
	return Vector2i((m as Control).get_global_rect().size) + Vector2i(16, 16)

func _shot(name: String) -> void:
	var img: Image = root.get_texture().get_image()
	var p := out.path_join(name + ".png")
	img.save_png(p)
	print("COURIER SHOT %s %s" % [p, img.get_size()])

## A region round `centre` (feet: biased up so the banner and label fit) scaled `k`x nearest.
func _crop(name: String, centre: Vector2, size: Vector2i, k: int) -> void:
	var img: Image = root.get_texture().get_image()
	var isz := img.get_size()
	var o := Vector2i(centre) - Vector2i(size.x / 2, size.y * 3 / 5)
	o.x = clampi(o.x, 0, maxi(0, isz.x - size.x))
	o.y = clampi(o.y, 0, maxi(0, isz.y - size.y))
	var sz := Vector2i(mini(size.x, isz.x), mini(size.y, isz.y))
	var r := img.get_region(Rect2i(o, sz))
	r.resize(sz.x * k, sz.y * k, Image.INTERPOLATE_NEAREST)
	var p := out.path_join(name + ".png")
	r.save_png(p)
	print("COURIER SHOT %s %s" % [p, r.get_size()])
