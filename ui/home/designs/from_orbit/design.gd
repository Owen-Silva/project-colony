extends Control
## Home screen design "from_orbit" (From Orbit): the starting planet seen from space. A pixel-art
## globe built from the game's real world generator (fixed seed) turns slowly under a top-left sun:
## lakes, rivers, forests, mountains and ice caps drift by under two cloud layers, the terminator
## sweeps across, and the colony's landing beacon glows when night falls on it. A small colony ship
## orbits with blinking lights; three star layers and two nebula veils drift in parallax behind.
## Logo top-left, the planet's name in a callout beside the globe, the buttons in a bar along the bottom.
## Every motion completes a whole number of cycles in LOOP_SECONDS, so the loop has no seam.
## Root of res://ui/home/designs/from_orbit/design.tscn; runs standalone (Quit closes, others print).

signal singleplayer_pressed
signal options_pressed
signal quit_pressed
signal multiplayer_pressed            # only when show_multiplayer (the title sets it before add_child)

const GameVersion = preload("res://ui/home/game_version.gd")   # the shown version line: "v" + application/config/version
const P = preload("res://game/art/palette.gd")
const GameTheme = preload("res://ui/theme/game_theme.gd")
const PixelFont = preload("res://ui/theme/pixel_font.gd")
const UiArt = preload("res://ui/theme/ui_art.gd")
const PlanetMap = preload("res://ui/home/designs/from_orbit/planet_map.gd")
const Ship = preload("res://ui/home/designs/from_orbit/ship.gd")
const GLOBE_SHADER = preload("res://ui/home/designs/from_orbit/globe.gdshader")
const SPACE_SHADER = preload("res://ui/home/designs/from_orbit/space.gdshader")

const DESIGN_ID := "from_orbit"
const PLANET_SEED := 77               # the fixed world the globe shows
const LOOP_SECONDS := 240.0           # everything repeats exactly after this long
const SPIN_TURNS := 2                 # globe turns per loop (one every 2 min)
const CLOUD_A_TURNS := 3              # cloud layers (turn at their own rates over the ground)
const CLOUD_B_TURNS := 1
const ORBITS := 2                     # ship orbits per loop
const SUN_SWINGS := 1                 # terminator sweeps back and forth once per loop
const BEACON := Vector2(0.62, -0.18)  # landing site: longitude (turns), latitude (-1 N .. 1 S)
const REVEAL_SECONDS := 0.7
const HALO := 14                      # art px around the globe for outline + atmosphere

var planet_name := "Veyra":
	set(v):
		planet_name = v
		if _name_label:
			_name_label.text = _spaced(v)
			_layout.call_deferred()
var version_text := GameVersion.text():
	set(v):
		version_text = v
		if _version_label:
			_version_label.text = v

var show_multiplayer := false         # true: a Multiplayer button second (read once, when the buttons are built)
var buttons: Array = []               # Singleplayer, [Multiplayer,] Options, Quit
var map_ready := false
var k := 2                            # screen px per art px (= the theme's ui_scale)

var _t := 0.0
var _reveal := 0.0
var _map: PlanetMap
var _task := -1
var _space: ColorRect
var _globe: TextureRect              # shows the globe, rendered at ART resolution in _globe_vp
var _globe_vp: SubViewport
var _globe_px: ColorRect             # the globe shader's canvas inside _globe_vp
var _globe_mat: ShaderMaterial
var _ship: Node2D
var _callout: Control
var _bar: Control
var _logo: TextureRect
var _version_label: Label
var _kicker_label: Label
var _name_label: Label
var _button_row: HBoxContainer
var _globe_c := Vector2.ZERO          # globe centre, screen px
var _globe_r := 128                   # globe radius, art px
var _built_k := -1

func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	_build_scene()
	resized.connect(_layout)
	_layout()
	_apply_state(_t)
	_start_map()                      # last, so the theme/logo build doesn't share the CPU with it
	if _standalone():
		buttons[0].grab_focus.call_deferred()

func _exit_tree() -> void:
	_finish_map_task()

# --- Planet map (real world generator, on worker threads) ----------------------------------------

func _start_map() -> void:
	_map = PlanetMap.new(PLANET_SEED)
	_task = WorkerThreadPool.add_group_task(_map.run_item, _map.task_count(), clampi(OS.get_processor_count() / 2, 1, 4), false, "from_orbit planet map")

func _finish_map_task() -> void:
	if _task >= 0:
		WorkerThreadPool.wait_for_group_task_completion(_task)
		_task = -1

## Block until the planet map is built and on the globe (tests; the first frames never wait).
func build_map_now() -> void:
	_finish_map_task()
	_upload_map()

func _upload_map() -> void:
	if map_ready or _map == null:
		return
	var mat := _globe_mat
	mat.set_shader_parameter(&"surface", ImageTexture.create_from_image(_map.color_image()))
	mat.set_shader_parameter(&"clouds", ImageTexture.create_from_image(_map.cloud_image()))
	map_ready = true

# --- Scene ---------------------------------------------------------------------------------------

func _build_scene() -> void:
	_space = ColorRect.new()
	_space.name = "Space"
	_space.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var sm := ShaderMaterial.new()
	sm.shader = SPACE_SHADER
	sm.set_shader_parameter(&"nebula", _nebula_texture())
	sm.set_shader_parameter(&"sky_top", Color("#120e1f"))
	sm.set_shader_parameter(&"sky_bot", Color("#2a1f45"))
	sm.set_shader_parameter(&"neb_a", P.STALKER[2])
	sm.set_shader_parameter(&"neb_b", P.CLOTH_TEAL[1])
	sm.set_shader_parameter(&"glow", P.GLOW)
	sm.set_shader_parameter(&"star_hi", P.WHITE)
	sm.set_shader_parameter(&"star_warm", P.BRASS[3])
	sm.set_shader_parameter(&"star_cool", P.FLOWER[2])
	_space.material = sm
	add_child(_space)

	_ship = Ship.new()
	_ship.name = "Ship"
	add_child(_ship)

	# The globe is drawn at art resolution (1 shader pixel per art pixel, ~1/9 of the work at 1080p)
	# into a transparent SubViewport, then shown k x bigger with nearest filtering. The viewport
	# holds premultiplied colour (the halo is translucent), so the TextureRect blends PREMULT_ALPHA.
	_globe_vp = SubViewport.new()
	_globe_vp.name = "GlobeViewport"
	_globe_vp.transparent_bg = true
	_globe_vp.disable_3d = true
	_globe_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_globe_vp.canvas_item_default_texture_filter = Viewport.DEFAULT_CANVAS_ITEM_TEXTURE_FILTER_NEAREST
	add_child(_globe_vp)
	_globe_px = ColorRect.new()
	_globe_px.name = "GlobePixels"
	_globe_vp.add_child(_globe_px)
	_globe = TextureRect.new()
	_globe.name = "Globe"
	_globe.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_globe.texture = _globe_vp.get_texture()
	_globe.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_globe.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_globe.stretch_mode = TextureRect.STRETCH_SCALE
	var pm := CanvasItemMaterial.new()
	pm.blend_mode = CanvasItemMaterial.BLEND_MODE_PREMULT_ALPHA
	_globe.material = pm
	var gm := ShaderMaterial.new()
	gm.shader = GLOBE_SHADER
	gm.set_shader_parameter(&"ink", P.INK)
	gm.set_shader_parameter(&"atmo", P.WATER[3])
	gm.set_shader_parameter(&"atmo_hi", P.WATER[4])
	gm.set_shader_parameter(&"day_tint", P.TINT_DAY)
	gm.set_shader_parameter(&"dusk_tint", P.TINT_DUSK)
	gm.set_shader_parameter(&"night_tint", P.TINT_NIGHT)
	gm.set_shader_parameter(&"cloud_hi", P.WHITE)
	gm.set_shader_parameter(&"cloud_lo", P.CLOTH_CREAM[2].lerp(P.ICE[2], 0.5))
	gm.set_shader_parameter(&"shadow_col", Color(P.SHADOW, 1.0))
	gm.set_shader_parameter(&"silhouette", P.MOUNTAIN[0])
	gm.set_shader_parameter(&"ember", P.EMBER)
	gm.set_shader_parameter(&"glint", P.WHITE)
	gm.set_shader_parameter(&"beacon", BEACON)
	var blank := ImageTexture.create_from_image(Image.create(4, 2, false, Image.FORMAT_RGBA8))
	gm.set_shader_parameter(&"surface", blank)
	gm.set_shader_parameter(&"clouds", blank)
	_globe_mat = gm
	_globe_px.material = gm
	add_child(_globe)

	_callout = Control.new()
	_callout.name = "Callout"
	_callout.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_callout.draw.connect(_draw_callout)
	add_child(_callout)
	_kicker_label = _label("Kicker", "HOME WORLD", P.BRASS[3])
	_name_label = _label("PlanetName", _spaced(planet_name), P.UI_TEXT_LIGHT)

	_bar = Control.new()
	_bar.name = "Bar"
	_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_bar.draw.connect(_draw_bar)
	add_child(_bar)

	_logo = TextureRect.new()
	_logo.name = "Logo"
	_logo.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_logo.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_logo)
	_version_label = _label("Version", version_text, P.UI_TEXT_LIGHT)
	_version_label.modulate = Color(1, 1, 1, 0.72)

	_button_row = HBoxContainer.new()
	_button_row.name = "Buttons"
	_button_row.alignment = BoxContainer.ALIGNMENT_CENTER
	add_child(_button_row)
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
		_button_row.add_child(b)
		buttons.append(b)
	for i in buttons.size():          # arrows wrap left <-> right; up/down stay in the row
		var b: Button = buttons[i]
		b.focus_neighbor_left = b.get_path_to(buttons[(i + buttons.size() - 1) % buttons.size()])
		b.focus_neighbor_right = b.get_path_to(buttons[(i + 1) % buttons.size()])
		b.focus_neighbor_top = b.get_path_to(b)
		b.focus_neighbor_bottom = b.get_path_to(b)
		b.focus_previous = b.focus_neighbor_left
		b.focus_next = b.focus_neighbor_right

func _label(n: String, text: String, col: Color) -> Label:
	var l := Label.new()
	l.name = n
	l.text = text
	l.theme_type_variation = &"HudLabel"
	l.add_theme_color_override(&"font_color", col)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(l)
	return l

## Two tileable veils (R, G) from seamless noise, 256x128 texels (one texel = 2 art px).
static func _nebula_texture() -> ImageTexture:
	var out := Image.create(256, 128, false, Image.FORMAT_RGBA8)
	var chans: Array[Image] = []
	for s in [3, 11]:
		var n := FastNoiseLite.new()
		n.seed = s
		n.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
		n.frequency = 0.018
		n.fractal_octaves = 4
		chans.append(n.get_seamless_image(256, 128, false, false, 0.1, true))
	for y in 128:
		# A diagonal band so the veils gather in a river of dust rather than an even fog.
		for x in 256:
			var band := exp(-pow((float(y) / 128.0 - 0.35 - 0.25 * sin(TAU * x / 256.0)) / 0.3, 2.0))
			var a := chans[0].get_pixel(x, y).r * (0.55 + 0.6 * band)
			var b := chans[1].get_pixel(x, y).r * (0.5 + 0.55 * (1.0 - band))
			out.set_pixel(x, y, Color(clampf(a, 0, 1), clampf(b, 0, 1), 0, 1))
	return ImageTexture.create_from_image(out)

# --- Layout (everything on the art-px grid: k screen px per art px) -------------------------------

func _layout() -> void:
	if _space == null:
		return
	var s := size
	if s.x < 8 or s.y < 8:
		s = get_viewport_rect().size
	var nk := GameTheme.scale_for(s)
	if nk != _built_k:
		k = nk
		_built_k = nk
		theme = GameTheme.get_theme(k)
		_logo.texture = UiArt.logo_texture("PROJECT\nCOLONY", k)
		(_ship as Ship).set_scale_k(k)
		_kicker_label.add_theme_font_size_override(&"font_size", PixelFont.size_for(k, 1))
		_name_label.add_theme_font_size_override(&"font_size", PixelFont.size_for(k, 2))
		_version_label.add_theme_font_size_override(&"font_size", PixelFont.size_for(k, 1))
		for b in buttons:
			b.add_theme_font_size_override(&"font_size", PixelFont.size_for(k, 2))
	var kk := float(k)
	var canvas := (s / kk).floor()
	var m := 10.0                       # outer margin, art px
	_space.position = Vector2.ZERO
	_space.size = s
	var sm := _space.material as ShaderMaterial
	sm.set_shader_parameter(&"rect_px", s)
	sm.set_shader_parameter(&"k", kk)
	# Bottom bar + buttons.
	var bar_h := 44.0
	_bar.position = Vector2(0, (canvas.y - bar_h) * kk)
	_bar.size = Vector2(s.x, s.y - _bar.position.y)
	# Three (four with Multiplayer) equal buttons, as wide as the widest label needs (at least 116 art px), centred.
	var bw := 116.0
	for b in buttons:
		b.custom_minimum_size = Vector2(0, 28) * kk
		bw = maxf(bw, ceilf(b.get_combined_minimum_size().x / kk) + 12.0)
	for b in buttons:
		b.custom_minimum_size = Vector2(bw, 28) * kk
	var gap := 10.0
	_button_row.add_theme_constant_override(&"separation", int(gap * kk))
	var n := float(buttons.size())
	var row_w := bw * n + gap * (n - 1.0)
	_button_row.position = Vector2(floorf((canvas.x - row_w) / 2.0) * kk + floorf(fposmod(s.x, kk) / 2.0), (canvas.y - bar_h + 9) * kk)
	_button_row.size = Vector2(row_w, 28) * kk
	# Logo top-left, version under it.
	_logo.position = Vector2(m, m - 2) * kk
	_logo.size = _logo.texture.get_size()
	_version_label.position = Vector2(m + 44, m - 2 + _logo.texture.get_size().y / kk + 1) * kk
	_version_label.size = _version_label.get_minimum_size()
	# Globe: big, right of centre, clear of the bar.
	var top := 10.0
	var bottom := canvas.y - bar_h - 6.0
	_globe_r = int(minf((bottom - top) / 2.0 - HALO * 0.5, canvas.x * 0.27))
	var cy := floorf((top + bottom) / 2.0)
	var cx := floorf(clampf(canvas.x * 0.655, canvas.x * 0.5, canvas.x - _globe_r - HALO - 46.0))
	var side := float(_globe_r + HALO) * 2.0
	_globe.position = Vector2(cx - _globe_r - HALO, cy - _globe_r - HALO) * kk
	_globe.size = Vector2(side, side) * kk
	_globe_vp.size = Vector2i(int(side), int(side))
	_globe_px.position = Vector2.ZERO
	_globe_px.size = Vector2(side, side)
	_globe_c = Vector2(cx, cy) * kk
	var gm := _globe_mat
	gm.set_shader_parameter(&"art_px", side)
	gm.set_shader_parameter(&"radius", float(_globe_r))
	# Planet name callout, left of the globe at its lower left.
	var rim_a := deg_to_rad(158.0)
	var rim := Vector2(cx, cy) + Vector2(cos(rim_a), sin(rim_a)) * (_globe_r + 5)
	var nsz := _name_label.get_minimum_size() / kk
	var ksz := _kicker_label.get_minimum_size() / kk
	var right := rim.x - 34.0
	_name_label.position = (Vector2(right - nsz.x, rim.y - nsz.y + 1) * kk).floor()
	_name_label.size = nsz * kk
	_kicker_label.position = (Vector2(right - ksz.x, rim.y - nsz.y - ksz.y - 1) * kk).floor()
	_kicker_label.size = ksz * kk
	_callout.position = Vector2.ZERO
	_callout.size = s
	_callout.set_meta(&"rim", (rim * kk).floor())
	_callout.set_meta(&"line_x0", floorf(minf(right - nsz.x, right - ksz.x)) * kk)
	_callout.set_meta(&"line_y", floorf(rim.y + 3) * kk)
	_callout.queue_redraw()
	_bar.queue_redraw()

func _draw_callout() -> void:
	var kk := float(k)
	var rim: Vector2 = _callout.get_meta(&"rim", Vector2.ZERO)
	var x0: float = _callout.get_meta(&"line_x0", 0.0)
	var ly: float = _callout.get_meta(&"line_y", 0.0)
	# A brass hairline under the name, bending up to a ring on the globe's rim.
	var knee := Vector2(rim.x - 10 * kk, ly)
	var line_col: Color = P.BRASS[2]
	_callout.draw_rect(Rect2(Vector2(x0, ly), Vector2(knee.x - x0, kk)), Color(P.INK, 0.6))
	_callout.draw_rect(Rect2(Vector2(x0, ly - kk), Vector2(knee.x - x0, kk)), line_col)
	var steps := int(absf(ly - rim.y) / kk)
	for i in steps:                   # 45-degree pixel steps up to the rim
		var p := knee + Vector2(i, -i - 1) * kk
		if p.x > rim.x - 2 * kk:
			break
		_callout.draw_rect(Rect2(p, Vector2(kk, kk)), line_col)
	_callout.draw_rect(Rect2(rim - Vector2(2, 2) * kk, Vector2(5, 5) * kk), P.INK)
	_callout.draw_rect(Rect2(rim - Vector2(1, 1) * kk, Vector2(3, 3) * kk), P.BRASS[3])
	_callout.draw_rect(Rect2(rim, Vector2(kk, kk)), P.BRASS[4])

func _draw_bar() -> void:
	var kk := float(k)
	var r := Rect2(Vector2.ZERO, _bar.size)
	_bar.draw_rect(r, Color(P.INK, 0.72))
	_bar.draw_rect(Rect2(Vector2.ZERO, Vector2(r.size.x, kk)), Color(P.INK_SOFT, 1.0))
	_bar.draw_rect(Rect2(Vector2(0, -kk), Vector2(r.size.x, kk)), Color(P.BRASS[1], 0.55))

static func _spaced(t: String) -> String:
	var u := t.to_upper()
	var out := ""
	for i in u.length():
		out += u[i]
		if i < u.length() - 1:
			out += " "
	return out

# --- Animation (a pure function of time in the loop) ----------------------------------------------

## Every animated value at loop time t (seconds). state_at(0) == state_at(LOOP_SECONDS).
func state_at(t: float) -> Dictionary:
	var f := fposmod(t, LOOP_SECONDS) / LOOP_SECONDS
	var sun_az := deg_to_rad(-80.0) + 0.5 * sin(TAU * f * SUN_SWINGS)
	var sun := Vector3(sin(sun_az), 0.36, cos(sun_az)).normalized()
	var th := TAU * f * ORBITS + 0.6
	return {
		"f": f,
		"spin": fposmod(f * SPIN_TURNS, 1.0),
		"cloud_a": fposmod(f * CLOUD_A_TURNS, 1.0),
		"cloud_b": fposmod(-f * CLOUD_B_TURNS, 1.0),
		"sun": sun,
		"orbit": th,
		"pulse": 0.5 + 0.5 * sin(TAU * f * 60.0),
	}

func _apply_state(t: float) -> void:
	var st := state_at(t)
	var gm := _globe_mat
	gm.set_shader_parameter(&"spin", st.spin)
	gm.set_shader_parameter(&"cloud_a", st.cloud_a)
	gm.set_shader_parameter(&"cloud_b", st.cloud_b)
	gm.set_shader_parameter(&"sun_dir", st.sun)
	gm.set_shader_parameter(&"pulse", st.pulse)
	gm.set_shader_parameter(&"reveal", _reveal)
	(_space.material as ShaderMaterial).set_shader_parameter(&"loop_t", st.f)
	_place_ship(st.orbit, st.sun, st.f)

## Ship on an inclined circular orbit (seen as a tilted ellipse). Front half draws over the globe,
## back half behind it; the swap happens at the ellipse ends, far outside the disc, so it never pops.
## Depth grows with sin(th), so the ship comes toward the viewer where cos(th) > 0.
func _place_ship(th: float, sun: Vector3, f: float) -> void:
	var kk := float(k)
	var a := float(_globe_r) * 1.3
	var inc := 0.27
	var tilt := 0.2
	var off := Vector2(cos(th) * a, sin(th) * a * sin(inc))
	var depth := sin(th) * cos(inc)
	var vel := Vector2(-sin(th), cos(th) * sin(inc))
	off = off.rotated(tilt)
	vel = vel.rotated(tilt)
	var ship := _ship as Ship
	ship.position = (_globe_c + off * kk).round()
	# Side view while it crosses; end-on (nose toward us / tail away) around the turning points.
	if absf(sin(th)) > 0.3:
		ship.view = Ship.View.SIDE
		ship.facing = 1 if vel.x > 0.0 else -1
	else:
		ship.view = Ship.View.NOSE if cos(th) > 0.0 else Ship.View.TAIL
	ship.phase = f
	# In the planet's shadow: behind the globe relative to the sun and within its radius of the sun axis.
	var p3 := Vector3(off.x, -off.y, depth * a)
	var along := p3.dot(sun)
	var perp := (p3 - sun * along).length()
	var sh := 0.0
	if along < 0.0:
		sh = clampf((float(_globe_r) + 6.0 - perp) / 12.0, 0.0, 1.0)
	ship.shade = sh
	var front := depth > 0.0
	var gi := _globe.get_index()
	if front and ship.get_index() < gi:
		move_child(ship, gi)
	elif not front and ship.get_index() > gi:
		move_child(ship, gi)
	ship.queue_redraw()

func _process(delta: float) -> void:
	_t = fmod(_t + delta, LOOP_SECONDS)
	if not map_ready and _task >= 0 and WorkerThreadPool.is_group_task_completed(_task):
		_finish_map_task()
		_upload_map()
	if map_ready and _reveal < 1.0:
		_reveal = minf(1.0, _reveal + delta / REVEAL_SECONDS)
	_apply_state(_t)

# --- Buttons --------------------------------------------------------------------------------------

func _standalone() -> bool:
	return is_inside_tree() and get_tree().current_scene == self

func _pressed(label: String, sig: Signal) -> void:
	sig.emit()
	if _standalone():
		if label == "Quit":
			get_tree().quit()
		else:
			print("%s: %s pressed (the real menu opens its page here)" % [DESIGN_ID, label])

## Keyboard focus on Singleplayer (the title menu calls this when the home page shows).
func focus_first() -> void:
	if not buttons.is_empty():
		buttons[0].grab_focus()
