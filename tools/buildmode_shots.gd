extends SceneTree
## Lane buildmode (12-06): Build mode screenshots in the real game (--no-title), at the window's resolution.
##   bm_open_<tag>.png    key 1: Build mode on, the docked picker, empty hand
##   bm_red_<tag>.png     Campfire in hand over the crate at 1x (wheel up): red ghost + reason
##   bm_mine_<tag>.png    Mine in hand over a deposit at 0.5x: green ghost, the deposit tiles lit (tech unlocked: direct)
##   bm_placed_<tag>.png  a Storage blueprint placed at 1x by a click beyond the hero's reach, hand dropped (Esc)
## Input is real where it is cheap (keys 1 / Esc and the dock row clicks through root.push_input, the world click
## through push_input too); the camera is put on each spot directly (build_mode._cx/_cy) and the cursor is also set in
## main.mouse_override (the headless-free xvfb cursor may not follow pushed motion). Each step prints a BUILDMODE line.
## Usage: <godot> --path . --rendering-driver opengl3 --resolution 1280x720 -s tools/buildmode_shots.gd -- --no-title
##        --seed=7 --out=DIR --tag=720       Cloud: tools/cloud_buildmode.sh.

const Defs = preload("res://sim/defs.gd")

var main
var out := "shots"
var tag := "x"
var seed_n := 7
var _t := 0.0
var _step := 0
var _errs := 0
var _mine := Vector2i(-1, -1)
var _far := Vector2i(-1, -1)

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
		elif a.begins_with("--tag="):
			tag = a.substr(6)
		elif a.begins_with("--seed="):
			seed_n = int(a.substr(7))
	DirAccess.make_dir_recursive_absolute(out)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)

func _process(d: float) -> bool:
	_t += d
	match _step:
		0:
			if _t > 3.0:
				var s = main.sim
				s.colony.tech.unlock_all(true)      # direct: the Mine needs Mining researched
				_find_spots(s)
				print("BUILDMODE seed %d hero %s home %s mine %s far %s" % [seed_n, s.hero_tile(), s.colony.home, _mine, _far])
				_key(KEY_1)
				_next()
		1:
			if _t > 1.2:
				print("BUILDMODE active %s zoom %.2f dock %s view %s" % [main.build_mode.is_active(), main.zoom,
					main.build_mode.dock.get_global_rect(), root.get_visible_rect().size])
				_shot("bm_open_" + tag)
				_click_row("campfire")
				_look(main.sim.colony.home)
				_wheel(true)                    # 0.5x -> 1x
				_next()
		2:
			if _t > 0.8:
				_cursor(main.tile_to_screen(main.sim.colony.home))
				_next()
		3:
			if _t > 0.4:
				print("BUILDMODE red ghost ok=%s tip=%s" % [main.ghost_ok, main.hud_colony.tip.text.replace("\n", " | ")])
				_shot("bm_red_" + tag)
				if _mine.x >= 0:
					_click_row("mine")
					_look(_mine)
				_wheel(false)                   # back to 0.5x: more deposits in view
				_next()
		4:
			if _t > 0.8:
				if _mine.x >= 0:
					_cursor(main.tile_to_screen(_mine))
				_next()
		5:
			if _t > 0.5:
				print("BUILDMODE mine ghost ok=%s lit=%d tip=%s" % [main.ghost_ok, main.build_mode.highlight_tiles,
					main.hud_colony.tip.text.replace("\n", " | ")])
				_shot("bm_mine_" + tag)
				_click_row("storage")
				if _far.x >= 0:
					_look(_far)
				_wheel(true)
				_next()
		6:
			if _t > 0.8:
				var sp: Vector2 = main.tile_to_screen(_far)
				_cursor(sp)
				_mouse(MOUSE_BUTTON_LEFT, true, sp)
				_mouse(MOUSE_BUTTON_LEFT, false, sp)
				_next()
		7:
			if _t > 0.3:
				var bid: int = main.building_at(_far)
				print("BUILDMODE placed site %d at %s, %d tiles from the hero (reach %d)" % [bid, _far,
					Defs.tile_dist(main.sim.hero_tile(), _far), main.PLACE_REACH])
				_key(KEY_ESCAPE)                # drops the hand (Build mode stays)
				_cursor(main.tile_to_screen(_far) + Vector2(160, 140))
				_next()
		8:
			if _t > 1.0:
				print("BUILDMODE after Esc: active %s hand '%s'" % [main.build_mode.is_active(), main.build_kind])
				_shot("bm_placed_" + tag)
				print("BUILDMODE done (%s)" % tag)
				return true
	return false

## A mine spot (deposit with ore inside the zone, placement ok) and a campfire spot 10..20 tiles from the hero.
func _find_spots(s) -> void:
	var c = s.colony
	var R := Defs.COLONY_RADIUS
	var ms: Vector2i = Defs.bdef("mine").size
	for d in s.world.deposits_in_rect(c.home.x - R, c.home.y - R, 2 * R + 1, 2 * R + 1):
		if _mine.x >= 0:
			break
		for p in d.tiles:
			var tl := Vector2i(posmod(floori(p.x + 0.5 - (ms.x - 1) * 0.5), Defs.WORLD_W), floori(p.y + 0.5 - (ms.y - 1) * 0.5))
			if s.placement_error("mine", tl.x, tl.y) == "":
				_mine = Vector2i(posmod(int(p.x), Defs.WORLD_W), int(p.y))
				break
	var h: Vector2i = s.hero_tile()
	for r in range(12, 21):
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				var p := Vector2i(posmod(h.x + dx, Defs.WORLD_W), h.y + dy)
				if _far.x < 0 and maxi(absi(dx), absi(dy)) == r and main.building_at(p) == 0 \
						and s.placement_error("storage", p.x - 1, p.y - 1) == "" and s.placement_error("storage", p.x, p.y) == "":
					_far = p

## Direct: the Build camera centred on a tile.
func _look(t: Vector2i) -> void:
	var bm = main.build_mode
	var wpx := float(Defs.WORLD_W * Defs.TILE_PX)
	var tx := (t.x + 0.5) * Defs.TILE_PX
	bm._cx = bm._cx + (fposmod(tx - bm._cx + wpx * 0.5, wpx) - wpx * 0.5)
	bm._cy = (t.y + 0.5) * Defs.TILE_PX

func _cursor(sp: Vector2) -> void:
	main.mouse_override = sp
	var ev := InputEventMouseMotion.new()
	ev.position = sp
	ev.global_position = sp
	root.push_input(ev)

func _click_row(id: String) -> void:
	var r: Control = main.build_mode.dock.rows.get(id)
	if r == null:
		print("BUILDMODE MISSING row %s" % id)
		return
	var sc: Control = main.build_mode.dock.scroll
	if not sc.get_global_rect().encloses(r.get_global_rect()):
		main.build_mode.dock.pick(id)       # direct: the row is below the fold (the scroll needs a frame)
		main.build_mode.dock.show_row(id)
		print("BUILDMODE row %s picked (direct, below the fold) -> hand '%s'" % [id, main.build_kind])
		return
	var c := r.get_global_rect().get_center()
	_mouse(MOUSE_BUTTON_LEFT, true, c)
	_mouse(MOUSE_BUTTON_LEFT, false, c)
	print("BUILDMODE row %s clicked at %s -> hand '%s'" % [id, c, main.build_kind])

func _mouse(b: MouseButton, pressed: bool, at: Vector2) -> void:
	var e := InputEventMouseButton.new()
	e.button_index = b
	e.pressed = pressed
	e.position = at
	e.global_position = at
	root.push_input(e)

func _wheel(up: bool) -> void:
	var c: Vector2 = main.screen_center()
	_mouse(MOUSE_BUTTON_WHEEL_UP if up else MOUSE_BUTTON_WHEEL_DOWN, true, c)
	_mouse(MOUSE_BUTTON_WHEEL_UP if up else MOUSE_BUTTON_WHEEL_DOWN, false, c)

func _key(k: Key) -> void:
	for p in [true, false]:
		var e := InputEventKey.new()
		e.physical_keycode = k
		e.keycode = k
		e.pressed = p
		root.push_input(e)

func _next() -> void:
	_step += 1
	_t = 0.0

func _shot(name: String) -> void:
	var img: Image = root.get_texture().get_image()
	var p := out.path_join(name + ".png")
	img.save_png(p)
	print("BUILDMODE SHOT %s %s" % [p, img.get_size()])
