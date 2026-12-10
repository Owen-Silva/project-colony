extends Control
## Home screen design "storm_ridge" (Storm Over the Ridge).
## A small walled settlement holds a ridge top in a driving storm: slanting rain in three layers,
## pines bending in the gusts, lightning that bleaches the whole scene white-blue for an instant,
## warm windows, a watchtower lantern swinging on its arm, a flag snapping, chimney smoke torn
## downwind. Over the 72 s loop the storm eases to a drizzle and builds again; every motion is a
## function of the loop phase with whole-number frequencies, so the loop has no seam.
## The scene renders at ART resolution (640x360-ish, like the HUD) in a SubViewport scaled up by the
## integer ui_scale; the logo, slate panel and buttons are crisp UI on top.
## Contract: signals singleplayer_pressed / options_pressed / quit_pressed, vars planet_name and
## version_text. Standalone: Quit closes the window, the others print.

signal singleplayer_pressed
signal options_pressed
signal quit_pressed
signal multiplayer_pressed            # only when show_multiplayer (the title sets it before add_child)

const GameVersion = preload("res://ui/home/game_version.gd")   # the shown version line: "v" + application/config/version
const ThemeArt = preload("res://ui/theme/game_theme.gd")
const UiArt = preload("res://ui/theme/ui_art.gd")
const PixelFont = preload("res://ui/theme/pixel_font.gd")
const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")
const Art = preload("res://ui/home/designs/storm_ridge/storm_art.gd")
const SKY_SHADER = preload("res://ui/home/designs/storm_ridge/sky.gdshader")
const RAIN_SHADER = preload("res://ui/home/designs/storm_ridge/rain.gdshader")
const POST_SHADER = preload("res://ui/home/designs/storm_ridge/post.gdshader")
const SCENERY_SHADER = preload("res://ui/home/designs/storm_ridge/scenery.gdshader")

const LOOP_SECONDS := 72.0
## Strikes: [loop phase, x from the canvas's right edge (art px), bolt index (-1 = sheet lightning
## inside the clouds only), strength]. Heavy weather sits around phase 0; the lull is at 0.5.
const STRIKES := [
	[0.020, -300.0, 0, 1.0],
	[0.095, -120.0, -1, 0.55],
	[0.160, -70.0, 1, 0.85],
	[0.232, -420.0, -1, 0.35],
	[0.440, -210.0, -1, 0.2],
	[0.690, -300.0, -1, 0.42],
	[0.775, -235.0, 2, 0.7],
	[0.862, -352.0, 3, 1.0],
	[0.935, -150.0, -1, 0.55],
]
const BOLT_LEN := [150, 128, 158, 170]
const SPLASHES := ["Hold the walls!", "Shutters down!", "Mind the bolts!", "Warm inside!",
	"Lanterns lit!", "Rain all night!", "Stay dry!"]

var planet_name := "Veyra":
	set(v):
		planet_name = v
		if _planet_label:
			_planet_label.text = "PLANET  %s" % v.to_upper()
var version_text := GameVersion.text():
	set(v):
		version_text = v
		if _version_label:
			_version_label.text = v

var show_multiplayer := false         # true: a Multiplayer button second (read once, when the buttons are built)
var buttons: Array = []               # Singleplayer, [Multiplayer,] Options, Quit
var build_ms := 0.0                   # startup cost of _ready (art bake + nodes)
var freeze := false                   # tools: hold the loop phase still
var _t := 0.0
var _scale := 0
var _canvas := Vector2i(640, 360)

var _vpc: SubViewportContainer
var _vp: SubViewport
var _sky: ColorRect
var _rain: ColorRect
var _bolt_node: Node2D
var _fx: Node2D
var _glow_node: Node2D
var _far: Sprite2D
var _mid: Sprite2D
var _ridge: Sprite2D
var _town_back: Sprite2D
var _town_front: Sprite2D
var _emit: Sprite2D
var _trees_in: Array = []             # [sprite, strip x, strip y in town coords]
var _trees_slope: Array = []          # [sprite, strip x, foot y in ridge coords]
var _trees_fg: Array = []             # [sprite, x from right, y from bottom]
var _mats: Array = []                 # every scenery ShaderMaterial (loop params set each frame)
var _tree_mats: Array = []

var _bolt_tex: Array = []
var _lantern_tex: Texture2D
var _glow_small: Texture2D
var _glow_big: Texture2D
var _town: Dictionary
var _splash_pts: Array = []           # [Vector2 (town strip coords), phase, threshold]
var _logo_imgs: Dictionary
var _slate_piece: Dictionary

var _column: Control
var _logo: TextureRect
var _logo_lit: TextureRect
var _splash: Label
var _panel: PanelContainer
var _planet_label: Label
var _version_label: Label

# Values of the current frame (read by the draw callbacks).
var _u := 0.0
var _storm := 1.0
var _flash := 0.0
var _bolt_vis: Array = []             # [bolt index, x canvas, alpha]

func _ready() -> void:
	var t0 := Time.get_ticks_usec()
	set_anchors_preset(Control.PRESET_FULL_RECT)
	clip_contents = true
	_bake()
	_build_scene()
	_build_ui()
	resized.connect(_layout)
	_layout()
	_tick(0.0)
	if _standalone():
		buttons[0].grab_focus.call_deferred()
	build_ms = (Time.get_ticks_usec() - t0) / 1000.0

func _standalone() -> bool:
	return is_inside_tree() and get_tree().current_scene == self

## Keyboard focus on Singleplayer (the title menu calls this when the home page shows).
func focus_first() -> void:
	if not buttons.is_empty():
		buttons[0].grab_focus()

## Tools/tests: jump to a loop phase (0..1).
func set_phase(u: float) -> void:
	_t = fposmod(u, 1.0) * LOOP_SECONDS
	_tick(0.0)

# --- Weather model (pure functions of the loop phase; periodic by construction) ------------------

## Storm strength 0.12 (drizzle, phase 0.5) .. 1.0 (full storm, phase 0).
static func storm_at(u: float) -> float:
	var s := 0.5 + 0.5 * cos(TAU * u)
	return 0.12 + 0.88 * s * s * (3.0 - 2.0 * s)

## Flash envelope of one strike, `dt` seconds after it: a hard first flash, a re-strike and a tail.
static func _env(dt: float, bolt: bool) -> float:
	if dt < 0.0 or dt > 1.4:
		return 0.0
	if bolt:
		var a := exp(-dt / 0.05)
		var b := 0.8 * exp(-(dt - 0.14) / 0.07) if dt >= 0.14 else 0.0
		var c := 0.45 * exp(-(dt - 0.33) / 0.12) if dt >= 0.33 else 0.0
		return maxf(a, maxf(b, c))
	var d := 0.7 * exp(-dt / 0.18)
	var e := 0.5 * exp(-(dt - 0.22) / 0.12) if dt >= 0.22 else 0.0
	return maxf(d, e)

## {flash (whole scene), sheet, sheet_x_rel, flash_x_rel, bolts: [[index, x_rel, alpha]]} at phase u.
static func lightning_at(u: float) -> Dictionary:
	var out := {"flash": 0.0, "sheet": 0.0, "sheet_x": -300.0, "flash_x": -300.0, "bolts": []}
	var best_sheet := 0.0
	var best_flash := 0.0
	for s in STRIKES:
		var dt := fposmod(u - float(s[0]), 1.0) * LOOP_SECONDS
		var is_bolt: bool = int(s[2]) >= 0
		var e := _env(dt, is_bolt) * float(s[3])
		if e <= 0.001:
			continue
		if is_bolt:
			out["flash"] = minf(1.0, float(out["flash"]) + e)
			if e > best_flash:
				best_flash = e
				out["flash_x"] = float(s[1])
			if dt < 0.5 and e > 0.1:
				out["bolts"].append([int(s[2]), float(s[1]), clampf(e * 1.6, 0.0, 1.0)])
			out["sheet"] = maxf(float(out["sheet"]), e * 0.6)
		else:
			if e > best_sheet:
				best_sheet = e
				out["sheet"] = maxf(float(out["sheet"]), e)
				out["sheet_x"] = float(s[1])
	return out

# --- Build ----------------------------------------------------------------------------------------

func _bake() -> void:
	_town = Art.town()
	_logo_imgs = Art.logo()
	_slate_piece = Art.slate_panel()
	_lantern_tex = ImageTexture.create_from_image(Art.lantern())
	_glow_small = ImageTexture.create_from_image(Art.glow(14))
	_glow_big = ImageTexture.create_from_image(Art.glow(44))
	for i in BOLT_LEN.size():
		_bolt_tex.append(ImageTexture.create_from_image(Art.bolt(i, BOLT_LEN[i])))
	# Rain splash points: the top edge of roofs, merlons and the plateau.
	var back: Image = _town["back"]
	var front: Image = _town["front"]
	var r := Px.rng(Art.SEED, 77)
	for i in 150:
		var x := r.randi_range(Art.CLIFF_X - 4, Art.WB - 2)
		var y := -1
		for yy in Art.TOWN_H:
			if back.get_pixel(x, yy).a > 0.5 or front.get_pixel(x, yy).a > 0.5:
				y = yy
				break
		if y < 0:
			y = Art.TOWN_H - 1
		_splash_pts.append([Vector2(x, y), r.randf(), r.randf()])
	for i in 40:
		var x := r.randi_range(Art.CLIFF_X - 260, Art.CLIFF_X - 10)
		var y := Art.ridge_top(x) - float(Art.PLATEAU_Y) + Art.TOWN_H - 1
		_splash_pts.append([Vector2(x, y), r.randf(), r.randf()])

func _scenery_mat(fog: float, tint := Vector3(0.46, 0.53, 0.74)) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = SCENERY_SHADER
	m.set_shader_parameter("fog", fog)
	m.set_shader_parameter("tint", tint)
	_mats.append(m)
	return m

func _sprite(img: Image, mat: Material, parent: Node) -> Sprite2D:
	var s := Sprite2D.new()
	s.texture = ImageTexture.create_from_image(img)
	s.centered = false
	s.material = mat
	parent.add_child(s)
	return s

## A tree sprite with extra clear columns each side (room to bend), offset so its foot is at 0,0.
func _tree(t: Dictionary, mat: Material, parent: Node) -> Sprite2D:
	var src: Image = t["img"]
	var pad := 10
	var im := Px.img(src.get_width() + pad * 2, src.get_height())
	im.blit_rect(src, Rect2i(Vector2i.ZERO, src.get_size()), Vector2i(pad, 0))
	var s := _sprite(im, mat, parent)
	var o: Vector2i = t["origin"]
	s.offset = -Vector2(o.x + pad, o.y)
	return s

var _pine_cache := {}

## Three pine designs from the game's recipe, shared by the slope and foreground trees (startup cost).
func _pine(i: int) -> Dictionary:
	var v := i % 3
	if not _pine_cache.has(v):
		_pine_cache[v] = Art.pine(v)
	return _pine_cache[v]

func _build_scene() -> void:
	_vpc = SubViewportContainer.new()
	_vpc.name = "Scene"
	_vpc.stretch = true
	_vpc.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_vpc.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	var post := ShaderMaterial.new()
	post.shader = POST_SHADER
	_vpc.material = post
	add_child(_vpc)
	_vp = SubViewport.new()
	_vp.disable_3d = true
	_vp.gui_disable_input = true
	_vp.snap_2d_transforms_to_pixel = true
	_vp.canvas_item_default_texture_filter = Viewport.DEFAULT_CANVAS_ITEM_TEXTURE_FILTER_NEAREST
	_vpc.add_child(_vp)
	_sky = ColorRect.new()
	var sm := ShaderMaterial.new()
	sm.shader = SKY_SHADER
	_sky.material = sm
	_vp.add_child(_sky)
	_bolt_node = Node2D.new()
	_bolt_node.draw.connect(_draw_bolts)
	_vp.add_child(_bolt_node)
	_far = _sprite(Art.far_mountains(), _scenery_mat(0.5), _vp)
	_mid = _sprite(Art.mid_hills(), _scenery_mat(0.3), _vp)
	_ridge = _sprite(Art.ridge(), _scenery_mat(0.06), _vp)
	var tree_mat := _scenery_mat(0.08)
	_tree_mats.append(tree_mat)
	for i in 4:      # pines down the slope below the tower
		var xs: int = [Art.CLIFF_X - 46, Art.CLIFF_X - 92, Art.CLIFF_X - 150, Art.CLIFF_X - 205][i]
		var tr := _tree(_pine(i), tree_mat, _vp)
		_trees_slope.append([tr, float(xs), Art.ridge_top(xs) + 3.0])
	_town_back = _sprite(_town["back"], _scenery_mat(0.04), _vp)
	var in_mat := _scenery_mat(0.06)
	_tree_mats.append(in_mat)
	for spec in [[Art.CLIFF_X + 236, 1], [Art.CLIFF_X + 96, 0]]:
		var tr := _tree(Art.broadleaf(int(spec[1])), in_mat, _vp)
		_trees_in.append([tr, float(spec[0]), float(Art.TOWN_H - 14)])
	_town_front = _sprite(_town["front"], _scenery_mat(0.02), _vp)
	_emit = Sprite2D.new()
	_emit.texture = ImageTexture.create_from_image(_town["emit"])
	_emit.centered = false
	_vp.add_child(_emit)
	_fx = Node2D.new()
	_fx.draw.connect(_draw_fx)
	_vp.add_child(_fx)
	_glow_node = Node2D.new()
	var add := CanvasItemMaterial.new()
	add.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
	_glow_node.material = add
	_glow_node.draw.connect(_draw_glow)
	_vp.add_child(_glow_node)
	var fg_mat := _scenery_mat(0.0, Vector3(0.3, 0.34, 0.5))
	_tree_mats.append(fg_mat)
	for spec in [[-18.0, 10.0, 4], [-64.0, 16.0, 5]]:
		var tr := _tree(_pine(int(spec[2])), fg_mat, _vp)
		_trees_fg.append([tr, float(spec[0]), float(spec[1])])
	_rain = ColorRect.new()
	var rm := ShaderMaterial.new()
	rm.shader = RAIN_SHADER
	_rain.material = rm
	_vp.add_child(_rain)

func _build_ui() -> void:
	_column = Control.new()
	_column.name = "Column"
	_column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_column)
	_logo = TextureRect.new()
	_logo.name = "Logo"
	_logo.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_logo.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_column.add_child(_logo)
	_logo_lit = TextureRect.new()
	_logo_lit.name = "LogoLit"
	_logo_lit.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_logo_lit.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_logo.add_child(_logo_lit)
	_splash = Label.new()
	_splash.name = "Splash"
	_splash.theme_type_variation = &"HudLabel"
	_splash.text = SPLASHES[randi() % SPLASHES.size()]
	_splash.modulate = P.BRASS[3]
	_splash.rotation = -0.3
	_column.add_child(_splash)
	_panel = PanelContainer.new()
	_panel.name = "Panel"
	_column.add_child(_panel)
	var v := VBoxContainer.new()
	v.name = "Buttons"
	_panel.add_child(v)
	_planet_label = Label.new()
	_planet_label.name = "Planet"
	_planet_label.theme_type_variation = &"HudLabel"
	_planet_label.text = "PLANET  %s" % planet_name.to_upper()
	_planet_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_planet_label.modulate = Color(P.ICE[2], 0.85)
	v.add_child(_planet_label)
	var specs := [["Singleplayer", singleplayer_pressed]]
	if show_multiplayer:
		specs.append(["Multiplayer", multiplayer_pressed])
	specs.append_array([["Options", options_pressed], ["Quit", quit_pressed]])
	for spec in specs:
		var b := Button.new()
		b.name = spec[0]
		b.text = spec[0]
		b.theme_type_variation = &"GameButton"
		var sig: Signal = spec[1]
		var label: String = spec[0]
		b.pressed.connect(func(): _pressed(label, sig))
		v.add_child(b)
		buttons.append(b)
	for i in buttons.size():          # arrows wrap top <-> bottom; Tab follows the same order
		var b: Button = buttons[i]
		var up: Button = buttons[(i + buttons.size() - 1) % buttons.size()]
		var down: Button = buttons[(i + 1) % buttons.size()]
		b.focus_neighbor_top = b.get_path_to(up)
		b.focus_neighbor_bottom = b.get_path_to(down)
		b.focus_neighbor_left = b.get_path_to(b)
		b.focus_neighbor_right = b.get_path_to(b)
		b.focus_next = b.get_path_to(down)
		b.focus_previous = b.get_path_to(up)
	_version_label = Label.new()
	_version_label.name = "Version"
	_version_label.theme_type_variation = &"HudLabel"
	_version_label.text = version_text
	_version_label.modulate = Color(1, 1, 1, 0.75)
	add_child(_version_label)

func _pressed(label: String, sig: Signal) -> void:
	sig.emit()
	if _standalone():
		if label == "Quit":
			get_tree().quit()
		else:
			print("storm_ridge: %s pressed (the real menu opens its page here)" % label)

# --- Layout ---------------------------------------------------------------------------------------

func _layout() -> void:
	if size.x < 1.0 or size.y < 1.0:
		return
	var k := ThemeArt.scale_for(size)
	if k != _scale:
		_scale = k
		theme = ThemeArt.get_theme(k)
		_logo.texture = ImageTexture.create_from_image(Px.scaled(_logo_imgs["base"], k))
		_logo_lit.texture = ImageTexture.create_from_image(Px.scaled(_logo_imgs["lit"], k))
		_panel.add_theme_stylebox_override(&"panel", UiArt.box(_slate_piece, k))
		var fs := PixelFont.size_for(k, 1)
		for b: Button in buttons:
			b.add_theme_font_size_override(&"font_size", fs)
			b.custom_minimum_size = Vector2(0, 22 * k)
		_planet_label.add_theme_font_size_override(&"font_size", fs)
		_version_label.add_theme_font_size_override(&"font_size", fs)
		_splash.add_theme_font_size_override(&"font_size", fs)
		(_panel.get_child(0) as VBoxContainer).add_theme_constant_override(&"separation", 4 * k)
	# Scene canvas: whole art pixels covering the window (overflow is clipped by this Control).
	_canvas = Vector2i(ceili(size.x / k), ceili(size.y / k))
	_vpc.stretch_shrink = k
	_vpc.position = Vector2.ZERO
	_vpc.size = Vector2(_canvas * k)
	_place_scene()
	# Left column (art px -> screen px): logo, then the slate panel under it.
	var lw: int = _logo_imgs["base"].get_width()
	var lh: int = _logo_imgs["base"].get_height()
	var panel_w := lw - 36
	_panel.size = Vector2.ZERO
	_panel.custom_minimum_size = Vector2(panel_w * k, 0)
	_panel.reset_size()
	var ph := _panel.get_combined_minimum_size().y / k
	var total := lh + 10 + ph
	var cx := maxi(18, int(_canvas.x * 0.07))
	var cy := maxi(8, int((_canvas.y - total) * 0.5) - 6)
	_column.position = Vector2(cx, cy) * k
	_column.size = Vector2(lw, total) * k
	_logo.position = Vector2.ZERO
	_logo.size = Vector2(lw, lh) * k
	_logo_lit.size = _logo.size
	_panel.position = Vector2((lw - panel_w) / 2, lh + 10) * k
	_splash.reset_size()
	_splash.pivot_offset = _splash.size * 0.5
	_splash.position = Vector2(lw + 30, lh * 0.62) * k - _splash.size * 0.5
	_version_label.reset_size()
	_version_label.position = Vector2(6 * k, size.y - _version_label.size.y - 4 * k)

func _place_scene() -> void:
	var W := _canvas.x
	var H := _canvas.y
	var sx := W - Art.WB
	_sky.position = Vector2.ZERO
	_sky.size = Vector2(W, H)
	_rain.position = Vector2.ZERO
	_rain.size = Vector2(W, H)
	(_sky.material as ShaderMaterial).set_shader_parameter("size", Vector2(W, H))
	(_rain.material as ShaderMaterial).set_shader_parameter("size", Vector2(W, H))
	_far.position = Vector2(sx, H - 262)
	_mid.position = Vector2(sx, H - 196)
	var ridge_y := H - Art.RIDGE_H
	_ridge.position = Vector2(sx, ridge_y)
	var town_y := ridge_y + Art.PLATEAU_Y - Art.TOWN_H + 2
	_town_back.position = Vector2(sx, town_y)
	_town_front.position = Vector2(sx, town_y)
	_emit.position = Vector2(sx, town_y)
	for t in _trees_slope:
		t[0].position = Vector2(sx + float(t[1]), ridge_y + float(t[2]))
	for t in _trees_in:
		t[0].position = Vector2(sx + float(t[1]), town_y + float(t[2]))
	for t in _trees_fg:
		t[0].position = Vector2(W + float(t[1]), H + float(t[2]))

func _town_origin() -> Vector2:
	return Vector2(_canvas.x - Art.WB, _canvas.y - Art.RIDGE_H + Art.PLATEAU_Y - Art.TOWN_H + 2)

# --- Per frame ------------------------------------------------------------------------------------

func _process(delta: float) -> void:
	_tick(0.0 if freeze else delta)

func _tick(delta: float) -> void:
	_t = fmod(_t + delta, LOOP_SECONDS)
	_u = _t / LOOP_SECONDS
	_storm = storm_at(_u)
	var L := lightning_at(_u)
	_flash = float(L["flash"])
	var W := float(_canvas.x)
	var lull := 1.0 - _storm
	var bright := 0.92 + 0.16 * lull
	var sm := _sky.material as ShaderMaterial
	sm.set_shader_parameter("loop_u", _u)
	sm.set_shader_parameter("storm", _storm)
	sm.set_shader_parameter("flash", _flash)
	sm.set_shader_parameter("flash_x", W + float(L["flash_x"]))
	sm.set_shader_parameter("sheet", float(L["sheet"]))
	sm.set_shader_parameter("sheet_x", W + float(L["sheet_x"]))
	sm.set_shader_parameter("bright", bright)
	var rm := _rain.material as ShaderMaterial
	rm.set_shader_parameter("loop_u", _u)
	rm.set_shader_parameter("storm", _storm)
	rm.set_shader_parameter("flash", _flash)
	for m: ShaderMaterial in _mats:
		m.set_shader_parameter("loop_u", _u)
		m.set_shader_parameter("bright", bright)
	for i in _tree_mats.size():
		var m: ShaderMaterial = _tree_mats[i]
		var k: float = [1.0, 0.6, 1.4][i]
		m.set_shader_parameter("lean", (1.2 + 3.2 * _storm) * k)
		m.set_shader_parameter("gust", (0.5 + 1.6 * _storm) * k)
	var post := _vpc.material as ShaderMaterial
	post.set_shader_parameter("flash", _flash)
	post.set_shader_parameter("lift", float(L["sheet"]) * 0.18)
	_bolt_vis = []
	for b in L["bolts"]:
		_bolt_vis.append([int(b[0]), W + float(b[1]), float(b[2])])
	_emit.modulate = Color(1, 1, 1, 0.82 + 0.1 * sin(TAU * 52.0 * _u) * sin(TAU * 17.0 * _u))
	if _logo_lit:
		_logo_lit.modulate = Color(1, 1, 1, clampf(_flash * 1.1, 0.0, 1.0))
		_splash.scale = Vector2.ONE * (1.0 + 0.06 * absf(sin(TAU * 40.0 * _u)))
	_bolt_node.queue_redraw()
	_fx.queue_redraw()
	_glow_node.queue_redraw()

func _draw_bolts() -> void:
	# Bolts drop from the cloud deck and vanish behind the far range (drawn before it).
	for b in _bolt_vis:
		var tex: Texture2D = _bolt_tex[b[0]]
		var y := maxf(6.0, _canvas.y - 188.0 - BOLT_LEN[b[0]])
		_bolt_node.draw_texture(tex, Vector2(roundf(float(b[1]) - 60.0), y), Color(1, 1, 1, float(b[2])))

## Lantern, flag, chimney smoke and rain splashes (normal blend).
func _draw_fx() -> void:
	var o := _town_origin()
	var u := _u
	var s := _storm
	# Lantern swinging on the tower arm (pendulum; the wind pushes it downwind = right).
	var piv: Vector2 = o + _town["lantern_pivot"]
	var ang := _lantern_angle(u, s)
	_fx.draw_set_transform(piv.round(), ang)
	_fx.draw_rect(Rect2(-0.5, 0, 1, 5), P.INK)
	_fx.draw_texture(_lantern_tex, Vector2(-5, 4))
	_fx.draw_set_transform(Vector2.ZERO)
	# Flag on the tower spire, streaming downwind.
	var pole: Vector2 = o + _town["flag_pole"]
	var flen := 17
	for c in flen:
		var f := float(c) / flen
		var wave := sin(TAU * (90.0 * u) - c * 0.55) * (0.6 + 2.2 * f) * (0.4 + 0.6 * s)
		var droop := (1.0 - s) * f * 3.0
		var hgt := 7.0 - f * 3.0
		var y := roundf(pole.y + 1 + wave + droop)
		var x := pole.x + c
		_fx.draw_rect(Rect2(x, y - 1, 1, hgt + 2), P.INK)
		_fx.draw_rect(Rect2(x, y, 1, hgt), P.CLOTH_RED[2] if c % 6 < 4 else P.CLOTH_RED[1])
		_fx.draw_rect(Rect2(x, y, 1, 1), P.CLOTH_RED[3])
	# Chimney smoke torn downwind; it rises more in the lull.
	for ci in _town["chimneys"].size():
		var ch: Vector2 = o + _town["chimneys"][ci]
		for i in 7:
			var age := fposmod(u * 40.0 + i / 7.0 + ci * 0.31, 1.0)
			var p := ch + Vector2(age * (18.0 + 30.0 * s), -age * (16.0 - 10.0 * s) + sin(age * 9.0 + i) * 1.5)
			var rad := 1.5 + age * 3.5
			var col := Color(0.29, 0.31, 0.4, (1.0 - age) * 0.6)
			_fx.draw_circle(p.round(), rad, col)
	# Rain splashes: little crowns on roofs, merlons and the slope.
	var sc := Color(P.ICE[3], 0.75)
	for sp in _splash_pts:
		if float(sp[2]) > s * 1.05:
			continue
		var age := fposmod(u * 48.0 + float(sp[1]), 1.0)
		if age > 0.2:
			continue
		var p: Vector2 = o + sp[0]
		if age < 0.07:
			_fx.draw_rect(Rect2(p.x, p.y - 1, 1, 1), sc)
		elif age < 0.14:
			_fx.draw_rect(Rect2(p.x - 1, p.y - 2, 1, 1), sc)
			_fx.draw_rect(Rect2(p.x + 1, p.y - 2, 1, 1), sc)
		else:
			_fx.draw_rect(Rect2(p.x - 2, p.y - 1, 1, 1), Color(sc, 0.4))
			_fx.draw_rect(Rect2(p.x + 2, p.y - 1, 1, 1), Color(sc, 0.4))

static func _lantern_angle(u: float, s: float) -> float:
	return -(0.1 + 0.28 * s) + (0.1 + 0.26 * s) * sin(TAU * 40.0 * u) + 0.06 * s * sin(TAU * 93.0 * u + 1.3)

## Warm light (additive): window halos, the gate lamp, the swinging lantern's pool of light.
func _draw_glow() -> void:
	var o := _town_origin()
	var u := _u
	var warm := Color(P.GLOW.r, P.GLOW.g * 0.85, P.GLOW.b * 0.6)
	var i := 0
	for w: Vector2 in _town["windows"]:
		var f := 0.20 + 0.05 * sin(TAU * (23.0 + i % 5) * u + i) + 0.03 * sin(TAU * 61.0 * u + i * 2.0)
		_glow_node.draw_texture_rect(_glow_small, Rect2((o + w - Vector2(14, 14)).round(), Vector2(28, 28)), false, Color(warm, f * (1.0 - _flash)))
		i += 1
	var gl: Vector2 = o + _town["gate_light"]
	_glow_node.draw_texture_rect(_glow_small, Rect2((gl - Vector2(20, 20)).round(), Vector2(40, 40)), false, Color(warm, 0.4 * (1.0 - _flash)))
	var piv: Vector2 = o + _town["lantern_pivot"]
	var ang := _lantern_angle(u, _storm)
	var lp := piv + Vector2(0, 11).rotated(ang)
	var fl := 0.5 + 0.06 * sin(TAU * 71.0 * u) + 0.04 * sin(TAU * 151.0 * u)
	_glow_node.draw_texture_rect(_glow_big, Rect2((lp - Vector2(44, 44)).round(), Vector2(88, 88)), false, Color(warm, fl * 0.55 * (1.0 - _flash)))
	_glow_node.draw_texture_rect(_glow_small, Rect2((lp - Vector2(9, 9)).round(), Vector2(18, 18)), false, Color(1, 0.9, 0.6, 0.7 * (1.0 - _flash)))
