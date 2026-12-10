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
## Couriers: A Jake->Sam with a gift (leg 0), B Sam->Ana (mine), C Ana->Jake (third party), D Ana's courier on leg 1
## (walking home). Each is re-placed mid-path just before every shot (t0 = tick - cum[k]): nothing steps them.
## Prints "COURIER SHOT <path> <size>", "COURIER HOVER <name> <text>" and "COURIER FAIL ..." lines.
## Usage: <godot> --path . --resolution 1280x720 -s tools/courier_shots.gd -- --no-title --mp-players=3 --seed=11 --out=DIR
## Cloud: tools/cloud_courier_shots.sh.

const Defs = preload("res://sim/defs.gd")
const Letters = preload("res://sim/letters.gd")
const CourierLayer = preload("res://game/courier_layer.gd")
const T = Defs.Terrain

const FAR_CURSOR := Vector2(-4000, -4000)
const PATH_LEN := 40
const MID := 20                       # the tile index each courier stands on at a shot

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
				_place_near(s)
				_next()
		1:
			if _t > 2.0:
				_place_near(s)
				_next()
		2:
			if _t > 0.4:
				_shot("close_1x_1280x720")
				_crop("close_crop_a", _screen_of(int(_c.A.id)), Vector2i(150, 100), 4)
				_next()
		3:
			if _t > 0.2:
				_crop("close_crop_b", _screen_of(int(_c.A.id)), Vector2i(150, 100), 4)
				root.get_window().size = Vector2i(1366, 768)
				_next()
		4:
			if _t > 1.0:
				_place_near(s)
				_next()
		5:
			if _t > 0.4:
				_shot("close_1x_1366x768")
				root.get_window().size = Vector2i(2560, 1440)
				_next()
		6:
			if _t > 1.0:
				_place_near(s)
				_next()
		7:
			if _t > 0.4:
				_shot("close_1x_2560x1440")
				root.get_window().size = Vector2i(1280, 720)
				_next()
		8:
			if _t > 1.0:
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
	for k in ["A", "B", "C", "D"]:
		var c: Dictionary = _c[k]
		_lt.couriers.append(c)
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
