extends Control
## Home design "timelapse" (Time-lapse): a fixed top-down view of one spot in the valley where a colony
## grows in fast-forward behind the menu. A camp and a crate, buildings rising out of scaffolding one by
## one, paths wearing into the grass, fields going green then gold, days and nights flashing by with warm
## night lights; after ~48 s it rewinds to the empty clearing and starts again (54 s loop, no seam).
## Compact logo top-centre (its emblem is a little sky window that follows the same clock), the three
## buttons on a narrow translucent column at the right, a camera-style time stamp bottom-left.
##
## Contract (ui/home/home_loader.gd): signals singleplayer_pressed / options_pressed / quit_pressed,
## `planet_name`, `version_text`, `focus_first()`. Standalone (the scene is the current scene): Quit
## closes the window, the others print what they'd do. Standalone-only user args (after `--`):
##   --t=SECONDS start time   --speed=K time scale   --size=WxH window size
##   --shots=DIR  save shot_<w>x<h>_<name>.png for fixed loop times, then quit
##   --bench=SECONDS  print "TIMELAPSE bench: ..." (avg FPS, 1% low, worst frame) then quit

signal singleplayer_pressed
signal options_pressed
signal quit_pressed
signal multiplayer_pressed            # only when show_multiplayer (the title sets it before add_child)

const GameVersion = preload("res://ui/home/game_version.gd")   # the shown version line: "v" + application/config/version
const GameTheme = preload("res://ui/theme/game_theme.gd")
const Art = preload("res://game/art/art.gd")
const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")
const Grade = preload("res://game/art/grade.gd")
const TL = preload("res://ui/home/designs/timelapse/timeline.gd")
const XA = preload("res://ui/home/designs/timelapse/extra_art.gd")
const World = preload("res://ui/home/designs/timelapse/timelapse_world.gd")

const WORLD_ZOOM := 2           # screen px per art px, like the game's default zoom
const COLUMN_W := 124           # art px
const CLOUD_TRAVEL := Vector2(-2304.0, -1152.0)   # art px per loop: whole cloud-noise periods

var planet_name := "Veyra":
	set(v):
		planet_name = v
		_stamp_key = ""
var version_text := GameVersion.text():
	set(v):
		version_text = v
		if _version:
			_version.text = v
var time_scale := 1.0
var startup_ms := 0.0           # _ready build time (art set + world + UI)

var _t := 0.0
var _art
var _vp: SubViewport
var _world
var _view: TextureRect
var _gvp: SubViewport
var _graded: TextureRect
var _gmat: ShaderMaterial
var _logo: TextureRect
var _dial: TextureRect
var _dial_key := ""
var _column: PanelContainer
var show_multiplayer := false         # true: a Multiplayer button second (read once, when the buttons are built)
var _buttons: Array[Button] = []      # Singleplayer, [Multiplayer,] Options, Quit
var _version: Label
var _stamp: Label
var _stamp_key := ""
var _ui_scale := 0
var _logo_img: Image
var _standalone := false
var _bench := {}
var _bench_dts := PackedFloat32Array()

func _ready() -> void:
	var t0 := Time.get_ticks_usec()
	_standalone = get_tree().current_scene == self
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_art = Art.get_set()
	var t_art := Time.get_ticks_usec()
	_vp = SubViewport.new()
	_vp.name = "Valley"
	_vp.disable_3d = true
	_vp.transparent_bg = false
	_vp.snap_2d_transforms_to_pixel = true
	_vp.snap_2d_vertices_to_pixel = true
	_vp.canvas_item_default_texture_filter = Viewport.DEFAULT_CANVAS_ITEM_TEXTURE_FILTER_NEAREST
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_vp.size = Vector2i(640, 360)
	add_child(_vp)
	_world = World.new()
	_world.name = "World"
	_vp.add_child(_world)
	_world.build(_art)
	var t_world := Time.get_ticks_usec()
	_view = TextureRect.new()
	_view.name = "View"
	_view.texture = _vp.get_texture()
	_view.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_view.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_view.stretch_mode = TextureRect.STRETCH_SCALE
	_view.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_gmat = ShaderMaterial.new()
	_gmat.shader = load("res://ui/home/designs/timelapse/grade_tl.gdshader")
	_gmat.set_shader_parameter("light_col", P.GLOW)
	# the grade runs at art resolution in a second viewport (its maths is per art px anyway),
	# then the screen shows that at WORLD_ZOOM with nearest filtering: same image, ~1/4 the shading
	_gvp = SubViewport.new()
	_gvp.name = "Graded"
	_gvp.disable_3d = true
	_gvp.transparent_bg = false
	_gvp.canvas_item_default_texture_filter = Viewport.DEFAULT_CANVAS_ITEM_TEXTURE_FILTER_NEAREST
	_gvp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_gvp.size = _vp.size
	add_child(_gvp)
	_graded = TextureRect.new()
	_graded.texture = _vp.get_texture()
	_graded.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_graded.stretch_mode = TextureRect.STRETCH_SCALE
	_graded.material = _gmat
	_gvp.add_child(_graded)
	_view.texture = _gvp.get_texture()
	add_child(_view)
	_build_ui()
	_logo_img = XA.logo_text()
	resized.connect(_layout)
	get_viewport().size_changed.connect(_layout)
	_layout()
	if _standalone:
		_read_args()
	_apply(_t)
	startup_ms = (Time.get_ticks_usec() - t0) / 1000.0
	if _standalone:
		print("TIMELAPSE ready: build %.0f ms (art set %.0f, world %.0f, ui %.0f), since launch %d ms" % [startup_ms,
			(t_art - t0) / 1000.0, (t_world - t_art) / 1000.0, (Time.get_ticks_usec() - t_world) / 1000.0, Time.get_ticks_msec()])
		print("TIMELAPSE world ms: ", _world.ms)
		focus_first.call_deferred()

# --- UI ------------------------------------------------------------------------------------------------

func _build_ui() -> void:
	_logo = TextureRect.new()
	_logo.name = "Logo"
	_logo.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_logo.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_logo)
	_dial = TextureRect.new()
	_dial.name = "Dial"
	_dial.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_dial.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_dial)
	_column = PanelContainer.new()
	_column.name = "Column"
	_column.theme_type_variation = &"ConsoleBox"
	add_child(_column)
	var v := VBoxContainer.new()
	v.name = "Items"
	_column.add_child(v)
	var top := Control.new()
	top.size_flags_vertical = Control.SIZE_EXPAND_FILL
	top.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_child(top)
	var specs: Array = [["Singleplayer", _on_singleplayer]]
	if show_multiplayer:
		specs.append(["Multiplayer", _on_multiplayer])
	specs.append_array([["Options", _on_options], ["Quit", _on_quit]])
	for spec: Array in specs:
		var b := Button.new()
		b.name = String(spec[0])
		b.text = String(spec[0])
		b.theme_type_variation = &"GameButton"
		b.focus_mode = Control.FOCUS_ALL
		b.pressed.connect(spec[1])
		v.add_child(b)
		_buttons.append(b)
	for i in _buttons.size():
		var b := _buttons[i]
		b.focus_neighbor_top = b.get_path_to(_buttons[(i + _buttons.size() - 1) % _buttons.size()])
		b.focus_neighbor_bottom = b.get_path_to(_buttons[(i + 1) % _buttons.size()])
		b.focus_neighbor_left = b.get_path_to(b)
		b.focus_neighbor_right = b.get_path_to(b)
		b.focus_previous = b.focus_neighbor_top
		b.focus_next = b.focus_neighbor_bottom
	var bottom := Control.new()
	bottom.size_flags_vertical = Control.SIZE_EXPAND_FILL
	bottom.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_child(bottom)
	_version = Label.new()
	_version.name = "Version"
	_version.theme_type_variation = &"HudLabel"
	_version.text = version_text
	_version.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_version.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(_version)
	_stamp = Label.new()
	_stamp.name = "Stamp"
	_stamp.theme_type_variation = &"HudLabel"
	_stamp.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_stamp)

func focus_first() -> void:
	if not _buttons.is_empty() and is_inside_tree():
		_buttons[0].grab_focus()

func _layout() -> void:
	if _view == null:
		return
	var sz := size
	if sz.x < 2.0 or sz.y < 2.0:
		sz = get_viewport_rect().size
	var s := GameTheme.scale_for(sz)
	if s != _ui_scale:
		_ui_scale = s
		theme = GameTheme.get_theme(s)
		_logo.texture = ImageTexture.create_from_image(Px.scaled(_logo_img, s))
		_dial_key = ""
	# world: integer zoom, the colony framed in the space left of the column and under the logo
	var vs := Vector2i(ceili(sz.x / WORLD_ZOOM), ceili(sz.y / WORLD_ZOOM))
	_vp.size = vs
	_gvp.size = vs
	_graded.position = Vector2.ZERO
	_graded.size = Vector2(vs)
	_view.position = Vector2.ZERO
	_view.size = Vector2(vs * WORLD_ZOOM)
	var margin := 8.0 * s
	var col_w := COLUMN_W * s
	var logo_h := (_logo_img.get_height() + 8) * s
	var usable_w := sz.x - col_w - margin
	var focus_screen := Vector2(usable_w * 0.5, (logo_h + sz.y) * 0.5)
	_world.position = (focus_screen / WORLD_ZOOM - World.FOCUS).round()
	_gmat.set_shader_parameter("art_size", Vector2(vs))
	# logo + dial, centred at the top
	var dial_w := XA.DIAL * s
	var gap := 3 * s
	var logo_w := _logo_img.get_width() * s
	var total := dial_w + gap + logo_w
	var lx := roundf((sz.x - total) * 0.5)
	var ly := 5.0 * s
	_dial.position = Vector2(lx, ly + roundf((_logo_img.get_height() * s - dial_w) * 0.5))
	_dial.size = Vector2(dial_w, dial_w)
	_logo.position = Vector2(lx + dial_w + gap, ly)
	_logo.size = Vector2(logo_w, _logo_img.get_height() * s)
	# the column
	_column.position = Vector2(sz.x - col_w - margin, margin)
	_column.size = Vector2(col_w, sz.y - 2.0 * margin)
	(_column.get_node("Items") as VBoxContainer).add_theme_constant_override(&"separation", 5 * s)
	for b in _buttons:
		b.custom_minimum_size = Vector2(col_w - 20 * s, 0)
	_stamp.anchor_left = 0.0
	_stamp.anchor_right = 0.0
	_stamp.anchor_top = 1.0
	_stamp.anchor_bottom = 1.0
	_stamp.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_stamp.offset_left = margin + 2 * s
	_stamp.offset_bottom = -margin
	_stamp.offset_top = -margin

# --- Buttons -----------------------------------------------------------------------------------------

func _on_singleplayer() -> void:
	singleplayer_pressed.emit()
	if _standalone:
		print("[timelapse] Singleplayer: would open the world list")

func _on_multiplayer() -> void:
	multiplayer_pressed.emit()
	if _standalone:
		print("[timelapse] Multiplayer: would open the multiplayer page")

func _on_options() -> void:
	options_pressed.emit()
	if _standalone:
		print("[timelapse] Options: would open the options panel")

func _on_quit() -> void:
	quit_pressed.emit()
	if _standalone:
		get_tree().quit()

# --- Time --------------------------------------------------------------------------------------------

func _process(delta: float) -> void:
	_t = TL.wrapt(_t + delta * time_scale)
	_apply(_t)
	if not _bench.is_empty():
		_bench_frame(delta)

## Jump to loop time t (tests, screenshots).
func seek(t: float) -> void:
	_t = TL.wrapt(t)
	_apply(_t)

func loop_time() -> float:
	return _t

func _apply(t: float) -> void:
	_world.set_time(t)
	var dt := TL.day_time(t)
	var c: Array = Grade.curve(dt)
	var tint: Color = c[0]
	var dark: float = c[1]
	_gmat.set_shader_parameter("tint", tint.lerp(Color.WHITE, 0.55 if dark < 0.3 else 0.0))
	_gmat.set_shader_parameter("darkness", dark)
	_gmat.set_shader_parameter("clouds", 0.7 * _world.daylight)
	_gmat.set_shader_parameter("cloud_off", CLOUD_TRAVEL * (t / TL.LOOP))
	var rw := 0.0
	if TL.rewinding(t):
		var k := (t - TL.R0) / (TL.R1 - TL.R0)
		rw = sin(PI * k)
	_gmat.set_shader_parameter("rewind", rw)
	var arr := PackedVector4Array()
	var wp: Vector2 = _world.position
	for L: Array in _world.lights:
		if arr.size() >= 24:
			break
		var p: Vector2 = (L[0] as Vector2) + wp
		arr.append(Vector4(p.x, p.y, L[1], clampf(L[2], 0.0, 1.0)))
	var n := arr.size()
	while arr.size() < 24:
		arr.append(Vector4.ZERO)
	_gmat.set_shader_parameter("lights", arr)
	_gmat.set_shader_parameter("light_count", n)
	_update_dial(t, dt, dark)
	_update_stamp(t, dt)

func _update_dial(t: float, dt: float, dark: float) -> void:
	var sun := TL.sun(t)
	var u := fposmod(t, TL.DAY) / TL.DAY
	var night_u := (u - TL.DAYLIGHT) / (1.0 - TL.DAYLIGHT) if sun < 0.0 else 0.0
	var sky: Color
	var sky_i: int
	if dark > 0.45:
		sky = P.STALKER[2]; sky_i = 0
	elif dark > 0.06:
		if dt < 0.5:
			sky = P.ROOF[4]; sky_i = 1
		else:
			sky = P.FIRE[2]; sky_i = 2
	else:
		sky = P.WATER[3]; sky_i = 3
	var g := TL.g(t) * (1.0 if TL.fade(t) > 0.5 else 0.0)
	var built := 0 if g < 5.2 else (1 if g < 18.2 else (2 if g < 35.8 else 3))
	var step := int((sun if sun >= 0.0 else night_u) * 20.0)
	var key := "%d|%d|%d|%d" % [step, sky_i, built, 1 if sun < 0.0 else 0]
	if key == _dial_key:
		return
	_dial_key = key
	var im := XA.dial(float(step) / 20.0 if sun >= 0.0 else -1.0, float(step) / 20.0, sky, built)
	_dial.texture = ImageTexture.create_from_image(Px.scaled(im, maxi(_ui_scale, 1)))

func _update_stamp(t: float, dt: float) -> void:
	var mins := int(dt * 24.0 * 60.0) / 10 * 10
	var txt := "%s   DAY %d   %02d:%02d   %s" % [planet_name.to_upper(), TL.day_number(t), mins / 60, mins % 60,
		"<< REWIND" if TL.rewinding(t) else ">>"]
	if txt != _stamp_key:
		_stamp_key = txt
		_stamp.text = txt

# --- Standalone tools (args after `--`) -----------------------------------------------------------------

func _read_args() -> void:
	var args := {}
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--"):
			var kv := a.substr(2).split("=", true, 1)
			args[kv[0]] = kv[1] if kv.size() > 1 else ""
	if args.has("size"):
		var p: PackedStringArray = String(args["size"]).split("x")
		get_window().size = Vector2i(int(p[0]), int(p[1]))
	if args.has("t"):
		_t = TL.wrapt(float(args["t"]))
	if args.has("speed"):
		time_scale = float(args["speed"])
	if args.has("shots"):
		_shots.call_deferred(String(args["shots"]))
	elif args.has("bench"):
		_bench = {"secs": float(args["bench"]), "warm": 2.0, "time": 0.0}
		_bench_dts.clear()

func _shots(dir: String) -> void:
	time_scale = 0.0
	DirAccess.make_dir_recursive_absolute(dir)
	for f in 4:
		await RenderingServer.frame_post_draw
	_layout()
	var vs := get_viewport_rect().size
	var tag := "%dx%d" % [int(vs.x), int(vs.y)]
	for shot: Array in [["01_camp", 1.6], ["02_rising", 8.6], ["03_dusk", 22.4], ["04_night", 29.4],
			["05_fields", 31.2], ["06_full", 44.4], ["07_fullnight", 46.8], ["08_rewind", 50.0], ["09_empty", 53.0]]:
		seek(shot[1])
		for f in 3:
			await RenderingServer.frame_post_draw
		var path := dir.path_join("shot_%s_%s.png" % [tag, shot[0]])
		get_viewport().get_texture().get_image().save_png(path)
		print("TIMELAPSE shot ", path)
	get_tree().quit()

func _bench_frame(delta: float) -> void:
	if _bench["warm"] > 0.0:
		_bench["warm"] -= delta
		return
	_bench_dts.append(delta)
	_bench["time"] += delta
	if _bench["time"] < _bench["secs"]:
		return
	var sorted := _bench_dts.duplicate()
	sorted.sort()
	var n := sorted.size()
	if n == 0:
		_bench = {}
		get_tree().quit()
		return
	var worst1 := 0.0
	var cnt := maxi(1, n / 100)
	for i in cnt:
		worst1 += sorted[n - 1 - i]
	worst1 /= cnt
	print("TIMELAPSE bench: %d frames in %.1f s, avg %.0f FPS, 1%%-low %.0f FPS, worst frame %.2f ms, window %s" % [
		n, _bench["time"], n / float(_bench["time"]), 1.0 / worst1, sorted[n - 1] * 1000.0, str(get_viewport_rect().size)])
	_bench = {}
	get_tree().quit()
