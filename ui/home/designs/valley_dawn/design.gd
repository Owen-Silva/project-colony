extends Control
## Home screen design "valley_dawn" (Valley Dawn): a slow figure-eight camera drift over a real frontier
## valley from the game's own world generator (seed 6) at sunrise: golden light warming, mist pooled in
## the low ground burning off, a camp with a smoking campfire, gulls crossing, trees swaying, the river
## catching the sun. Large logo top-centre with a soft glow; Singleplayer / Options / Quit below.
##
## The world renders into a SubViewport at ART resolution (screen / ui_scale), shown scaled by the
## integer ui_scale with a sub-pixel offset, so it looks exactly like the game at its default 2x zoom
## while the drift stays smooth (and the full-screen passes stay cheap on the laptop).
## Loop: everything is a function of the phase u = t / LOOP_SECONDS; u = 1 renders the same as u = 0.
##
## Standalone: <godot> --path . res://ui/home/designs/valley_dawn/design.tscn
##   -- --shots=DIR      save 3 loop frames + the loop-point pair as PNGs, then quit (use --resolution WxH)
##   -- --bench=SECONDS  uncapped FPS run, prints VALLEY bench (avg / 1% low / worst), then quits

signal singleplayer_pressed
signal options_pressed
signal quit_pressed
signal multiplayer_pressed            # only when show_multiplayer (the title sets it before add_child)

const GameVersion = preload("res://ui/home/game_version.gd")   # the shown version line: "v" + application/config/version
const GameTheme = preload("res://ui/theme/game_theme.gd")
const UiArt = preload("res://ui/theme/ui_art.gd")
const PixelFont = preload("res://ui/theme/pixel_font.gd")
const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")
const VArt = preload("res://ui/home/designs/valley_dawn/valley_art.gd")
const ValleyWorld = preload("res://ui/home/designs/valley_dawn/valley_world.gd")
const ValleyGrade = preload("res://ui/home/designs/valley_dawn/valley_grade.gd")
const ValleySky = preload("res://ui/home/designs/valley_dawn/valley_sky.gd")
const DIR := "res://ui/home/designs/valley_dawn/"

const LOOP_SECONDS := 150.0               # valley_sky.gd LOOP_SECONDS must match
const LOGO_TEXT := "PROJECT\nCOLONY"

var planet_name := "Veyra":
	set(v):
		planet_name = v
		if _chip_label:
			_chip_label.text = _chip_text()
var version_text := GameVersion.text():
	set(v):
		version_text = v
		if _version_label:
			_version_label.text = v

var show_multiplayer := false         # true: a Multiplayer button second (read once, when the buttons are built)
var buttons: Array = []                  # Singleplayer, [Multiplayer,] Options, Quit
var startup_ms := 0.0                    # _ready build time (art + world + UI)
var ui_scale := 2

var _t := 0.0
var _vp: SubViewport
var _view: TextureRect
var _world
var _sky
var _sun_mat: ShaderMaterial
var _sun_rect: ColorRect
var _grade
var _ui: Control
var _glow: TextureRect
var _logo: TextureRect
var _chip: PanelContainer
var _chip_label: Label
var _column: VBoxContainer
var _version_label: Label
var _logo_img: Image
var _glow_img: Image
var _logo_scale := -1
var _fade := 0.0
var _args := {}
var _bench: Array = []
static var _logo_cache: Array = []
var _bench_start := 0
var _bench_script_max := 0
var _bench_script_sum := 0
var _bench_last := 0

func _ready() -> void:
	var t0 := Time.get_ticks_usec()
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	clip_contents = true
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_args = _parse_args()
	if _standalone() and _args.has("size"):     # exact window size for shots (a borderless window is
		var p: PackedStringArray = str(_args["size"]).split("x")   # not shrunk by the taskbar)
		get_window().borderless = true
		get_window().position = Vector2i.ZERO
		get_window().size = Vector2i(int(p[0]), int(p[1]))
	var tp := Time.get_ticks_usec()
	_build_world()
	var prof: Dictionary = _world.prof.duplicate()
	prof["world total"] = (Time.get_ticks_usec() - tp) / 1000.0
	tp = Time.get_ticks_usec()
	_build_ui()
	prof["ui"] = (Time.get_ticks_usec() - tp) / 1000.0
	tp = Time.get_ticks_usec()
	resized.connect(_layout)
	_layout()
	prof["layout+theme"] = (Time.get_ticks_usec() - tp) / 1000.0
	_apply()
	startup_ms = (Time.get_ticks_usec() - t0) / 1000.0
	if _standalone():
		print("VALLEY startup: design _ready %.0f ms (art %.0f ms, terrain gen %.0f ms), engine start -> ready %d ms"
			% [startup_ms, float(_world.art.ms.get("total", 0.0)), _world.gen_ms, Time.get_ticks_msec()])
		print("VALLEY startup parts (ms): ", JSON.stringify(prof))
		if _args.has("shots"):
			_shots.call_deferred(_args["shots"])
		elif _args.has("bench"):
			_fade = 1.0
		_first_frame.call_deferred()

func _first_frame() -> void:
	await RenderingServer.frame_post_draw
	print("VALLEY first frame drawn at %d ms since engine start" % Time.get_ticks_msec())

func _parse_args() -> Dictionary:
	var d := {}
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--"):
			var kv := a.substr(2).split("=", true, 1)
			d[kv[0]] = kv[1] if kv.size() > 1 else "1"
	return d

func _standalone() -> bool:
	return is_inside_tree() and get_tree().current_scene == self

# --- World viewport ----------------------------------------------------------------------------------

func _build_world() -> void:
	_vp = SubViewport.new()
	_vp.name = "WorldViewport"
	_vp.disable_3d = true
	_vp.transparent_bg = false
	_vp.gui_disable_input = true
	_vp.snap_2d_transforms_to_pixel = true
	_vp.canvas_item_default_texture_filter = Viewport.DEFAULT_CANVAS_ITEM_TEXTURE_FILTER_NEAREST
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_vp.size = Vector2i(642, 362)
	add_child(_vp)
	_world = ValleyWorld.new()
	_world.name = "Valley"
	_vp.add_child(_world)
	_world.build()
	var sky_layer := CanvasLayer.new(); sky_layer.layer = 3; _vp.add_child(sky_layer)
	_sky = ValleySky.new(); _sky.name = "Sky"; sky_layer.add_child(_sky)
	var sun_layer := CanvasLayer.new(); sun_layer.layer = 4; _vp.add_child(sun_layer)
	_sun_rect = ColorRect.new()
	_sun_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_sun_mat = ShaderMaterial.new()
	_sun_mat.shader = load(DIR + "sunlight.gdshader")
	_sun_mat.set_shader_parameter("col", P.GLOW)
	_sun_rect.material = _sun_mat
	sun_layer.add_child(_sun_rect)
	_grade = ValleyGrade.new()
	_vp.add_child(_grade)
	if _world.fire_node:
		_grade.add_light(_world.fire_node, 150.0, 1.0, 0.1)
	if _world.shelter_node:
		_grade.add_light(_world.shelter_node, 46.0, 0.45, 0.03)
	_view = TextureRect.new()
	_view.name = "WorldView"
	_view.texture = _vp.get_texture()
	_view.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_view.stretch_mode = TextureRect.STRETCH_SCALE
	_view.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_view.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_view)

# --- UI --------------------------------------------------------------------------------------------

func _chip_text() -> String:
	return "Planet %s  -  first light" % planet_name

func _build_ui() -> void:
	_ui = Control.new()
	_ui.name = "UI"
	_ui.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_ui)
	_ui.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	if _logo_cache.is_empty():          # built once per process: the Options picker re-instances designs
		var li := UiArt.logo_image(LOGO_TEXT)
		_logo_cache = [li, Px.scaled(VArt.glow_image((li.get_width() + 96) / 2, (li.get_height() + 56) / 2), 2)]
	_logo_img = _logo_cache[0]
	_glow_img = _logo_cache[1]
	_glow = TextureRect.new(); _glow.name = "LogoGlow"
	_glow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_glow.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_ui.add_child(_glow)
	_logo = TextureRect.new(); _logo.name = "Logo"
	_logo.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_logo.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_ui.add_child(_logo)
	_chip = PanelContainer.new(); _chip.name = "Planet"
	_chip.theme_type_variation = &"ResourceBar"
	_chip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_chip_label = Label.new()
	_chip_label.text = _chip_text()
	_chip_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_chip.add_child(_chip_label)
	_ui.add_child(_chip)
	_column = VBoxContainer.new(); _column.name = "Buttons"
	_column.alignment = BoxContainer.ALIGNMENT_CENTER
	_ui.add_child(_column)
	var specs := [["Singleplayer", singleplayer_pressed]]
	if show_multiplayer:
		specs.append(["Multiplayer", multiplayer_pressed])
	specs.append_array([["Options", options_pressed], ["Quit", quit_pressed]])
	for spec in specs:
		var b := Button.new()
		b.name = spec[0]
		b.text = spec[0]
		b.theme_type_variation = &"GameButton"
		b.focus_mode = Control.FOCUS_ALL
		var sig: Signal = spec[1]
		var label: String = spec[0]
		b.pressed.connect(func(): _pressed(label, sig))
		_column.add_child(b)
		buttons.append(b)
	for i in buttons.size():          # arrows wrap top <-> bottom
		var b: Button = buttons[i]
		b.focus_neighbor_top = b.get_path_to(buttons[(i + buttons.size() - 1) % buttons.size()])
		b.focus_neighbor_bottom = b.get_path_to(buttons[(i + 1) % buttons.size()])
		b.focus_neighbor_left = b.get_path_to(b)
		b.focus_neighbor_right = b.get_path_to(b)
		b.focus_next = b.get_path_to(buttons[(i + 1) % buttons.size()])
		b.focus_previous = b.get_path_to(buttons[(i + buttons.size() - 1) % buttons.size()])
	_version_label = Label.new(); _version_label.name = "Version"
	_version_label.theme_type_variation = &"HudLabel"
	_version_label.text = version_text
	_version_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_ui.add_child(_version_label)
	if _standalone():
		buttons[0].grab_focus.call_deferred()

func _pressed(label: String, sig: Signal) -> void:
	sig.emit()
	if _standalone():
		if label == "Quit":
			get_tree().quit()
		else:
			print("valley_dawn: %s pressed (the real menu opens its page here)" % label)

## Keyboard focus on Singleplayer (the title menu calls this when the home page shows).
func focus_first() -> void:
	if not buttons.is_empty():
		buttons[0].grab_focus()

## Lay everything out for the current size: integer ui_scale (360-art-px-tall canvas, like the HUD),
## world viewport at art resolution, the biggest logo that fits, buttons centred below it.
func _layout() -> void:
	var s := size
	if s.x < 8.0 or s.y < 8.0:
		return
	ui_scale = GameTheme.scale_for(s)
	var k := ui_scale
	theme = GameTheme.get_theme(k)
	# world viewport: art px + a 1 px apron each side for the sub-pixel offset
	var art_size := Vector2i(ceili(s.x / k) + 2, ceili(s.y / k) + 2)
	if _vp.size != art_size:
		_vp.size = art_size
	_view.size = Vector2(art_size) * k
	_sun_rect.position = Vector2.ZERO
	_sun_rect.size = Vector2(art_size)
	_sun_mat.set_shader_parameter("view_size", Vector2(art_size))
	# logo: ui_scale + 1 (one step bigger than the UI art), shrunk if it would pass 64% of the width or
	# 36% of the height
	var lw := _logo_img.get_width()
	var lh := _logo_img.get_height()
	var ls := 1
	for c in range(1, k + 2):
		if lw * c <= s.x * 0.64 and lh * c <= s.y * 0.36:
			ls = c
	if ls != _logo_scale:
		_logo_scale = ls
		_logo.texture = ImageTexture.create_from_image(Px.scaled(_logo_img, ls))
		_glow.texture = ImageTexture.create_from_image(Px.scaled(_glow_img, ls))
	var logo_size := Vector2(lw, lh) * ls
	var top := roundf(s.y * 0.06)
	_logo.size = logo_size
	_logo.position = Vector2(roundf((s.x - logo_size.x) / 2.0), top)
	var gsz := Vector2(_glow_img.get_size()) * ls
	_glow.size = gsz
	_glow.position = (_logo.position + logo_size / 2.0 - gsz / 2.0).round()
	# planet chip under the logo
	_chip_label.add_theme_font_size_override("font_size", PixelFont.size_for(k))
	_chip.reset_size()
	var chip_sz := _chip.get_combined_minimum_size()
	_chip.size = chip_sz
	_chip.position = Vector2(roundf((s.x - chip_sz.x) / 2.0), _logo.position.y + logo_size.y + 2 * k)
	# buttons
	_column.add_theme_constant_override("separation", 6 * k)
	for b: Button in buttons:
		b.custom_minimum_size = Vector2(148 * k, 24 * k)
		b.add_theme_font_size_override("font_size", PixelFont.size_for(k))
	_column.reset_size()
	var col_sz := _column.get_combined_minimum_size()
	var col_top := _chip.position.y + chip_sz.y + 12 * k
	var room := s.y - 18 * k - col_top
	col_top += maxf(0.0, (room - col_sz.y) * 0.3)
	_column.size = col_sz
	_column.position = Vector2(roundf((s.x - col_sz.x) / 2.0), roundf(col_top))
	# version line bottom-left
	_version_label.add_theme_font_size_override("font_size", PixelFont.size_for(k))
	_version_label.reset_size()
	var vsz := _version_label.get_combined_minimum_size()
	_version_label.position = Vector2(6 * k, s.y - vsz.y - 5 * k)

# --- Loop ----------------------------------------------------------------------------------------

func _process(delta: float) -> void:
	_t = fposmod(_t + delta, LOOP_SECONDS)
	if _fade < 1.0:
		_fade = minf(_fade + delta / 0.6, 1.0)
	var t0 := Time.get_ticks_usec()
	_apply()
	if _args.has("bench") and _standalone():
		var us := Time.get_ticks_usec() - t0
		_bench_script_max = maxi(_bench_script_max, us)
		_bench_script_sum += us
		_bench_tick(delta)

## Seek the loop (tests / screenshots). u in [0, 1].
func seek(u: float) -> void:
	_t = clampf(u, 0.0, 1.0) * LOOP_SECONDS
	_fade = 1.0
	_apply()

## Morning warmth at phase u: 0 at the loop point, 1 half way, eased (cosine), so it is periodic.
static func morning_at(u: float) -> float:
	return 0.5 - 0.5 * cos(TAU * u)

## Everything the loop drives, at phase u (tests compare u = 0 with u = 1).
func state_at(u: float) -> Dictionary:
	var w := morning_at(u)
	return {"cam": ValleyWorld.cam_center(u), "morning": w, "tint": ValleyGrade.tint_at(w),
		"dark": ValleyGrade.dark_at(w), "birds": _sky.birds_at(u) if _sky else []}

func _apply() -> void:
	if _vp == null:
		return
	var u := _t / LOOP_SECONDS
	var w := morning_at(u)
	var k := float(ui_scale)
	# camera: integer art-px canvas offset in the viewport, the remainder as a screen-px offset
	var half := size / k / 2.0
	var tl: Vector2 = ValleyWorld.cam_center(u) - half - Vector2.ONE
	var itl := tl.floor()
	_vp.canvas_transform = Transform2D(0.0, -itl)
	_view.position = (-(tl - itl) * k).round()
	_world.set_phase(u, w)
	_sky.u = u
	_sky.view = Vector2(_vp.size)
	_grade.morning = w
	_sun_mat.set_shader_parameter("strength", lerpf(0.45, 1.0, w))
	_sun_mat.set_shader_parameter("shift", TAU * u * 2.0)
	_glow.modulate = Color(1, 1, 1, (0.55 + 0.45 * w) * _fade)
	_ui.modulate = Color(1, 1, 1, _fade)
	_view.modulate = Color(_fade, _fade, _fade, 1.0)      # fade in from black on first show

# --- Standalone tools: screenshots + bench ------------------------------------------------------------

func _shots(dir: String) -> void:
	DirAccess.make_dir_recursive_absolute(dir)
	var tag := "%dx%d" % [int(size.x), int(size.y)]
	for p in [[0.0, "u000"], [0.15, "u015"], [0.4, "u040"], [0.7, "u070"], [1.0, "u100"]]:
		seek(p[0])
		for i in 6:
			await RenderingServer.frame_post_draw
			seek(p[0])
		var im := get_viewport().get_texture().get_image()
		var path := "%s/valley_dawn_%s_%s.png" % [dir, tag, p[1]]
		im.save_png(path)
		print("VALLEY shot ", path)
	get_tree().quit()

func _bench_tick(delta: float) -> void:
	var secs := float(_args["bench"])
	var now := Time.get_ticks_usec()
	if _bench_start == 0:
		_bench_start = now
	if now - _bench_start < 3000000:        # skip the first 3 s (shader compiles, first leaf/ember spawns)
		_bench_last = now
		return
	_bench.append((now - _bench_last) / 1000000.0)
	_bench_last = now
	var total := 0.0
	for d in _bench:
		total += d
	if total >= secs:
		var sorted := _bench.duplicate()
		sorted.sort()
		var n := sorted.size()
		var worst: float = sorted[n - 1]
		var low_n := maxi(1, n / 100)
		var low_sum := 0.0
		for i in low_n:
			low_sum += sorted[n - 1 - i]
		print("VALLEY bench: %d frames in %.1f s, avg %.0f FPS, 1%% low %.0f FPS, worst frame %.2f ms, size %dx%d, ui_scale %d, design script avg %.3f ms max %.2f ms"
			% [n, total, n / total, low_n / low_sum, worst * 1000.0, int(size.x), int(size.y), ui_scale,
			_bench_script_sum / 1000.0 / maxf(Engine.get_process_frames(), 1.0), _bench_script_max / 1000.0])
		_args.erase("bench")
		get_tree().quit()
