extends Control
## Home screen design "landing_day" (Landing Day): the moment of arrival, top-down 3/4 view.
## A landing craft glides in over the forest, hovers and settles onto a grassy clearing: its shadow
## grows and darkens, the jets glow, dust rolls out in a ring, the grass is pressed flat. Engines
## spool down and vent steam, the door folds into a plank ramp, supply crates drop out, and the
## colonists step onto the grass and stretch. Then the scene crossfades back to the craft on approach.
## Logo bold and centred high; the buttons sit lower right on a riveted metal-and-plank panel.
##
## Contract (ui/home/home_loader.gd): signals singleplayer_pressed / options_pressed / quit_pressed,
## vars planet_name + version_text, focus_first(). Standalone: Quit closes, the others print.
## Everything is drawn in code with the game's art system (game/art) and UI theme (ui/theme); the
## craft, crates, dust, jets and the stretch pose are drawn here (lander_art.gd) with the same palette.

signal singleplayer_pressed
signal options_pressed
signal quit_pressed
signal multiplayer_pressed            # only when show_multiplayer (the title sets it before add_child)

const GameVersion = preload("res://ui/home/game_version.gd")   # the shown version line: "v" + application/config/version
const Art = preload("res://game/art/art.gd")
const P = preload("res://game/art/palette.gd")
const GameTheme = preload("res://ui/theme/game_theme.gd")
const UiArt = preload("res://ui/theme/ui_art.gd")
const PixelFont = preload("res://ui/theme/pixel_font.gd")
const TL = preload("res://ui/home/designs/landing_day/timeline.gd")
const LA = preload("res://ui/home/designs/landing_day/lander_art.gd")
const UP = preload("res://ui/home/designs/landing_day/ui_pieces.gd")
const D = preload("res://ui/home/designs/landing_day/draw_util.gd")
const StateLayer = preload("res://ui/home/designs/landing_day/state_layer.gd")
const GrassField = preload("res://ui/home/designs/landing_day/grass_field.gd")
const Ambient = preload("res://ui/home/designs/landing_day/ambient_layer.gd")
const GROUND_SHADER = preload("res://ui/home/designs/landing_day/ground.gdshader")
const VIGNETTE_SHADER = preload("res://ui/home/designs/landing_day/vignette.gdshader")
const SHEEN_SHADER = preload("res://ui/home/designs/landing_day/sheen.gdshader")
const SWAY_SHADER = preload("res://game/art/sway.gdshader")

const LOGO_TEXT := "PROJECT\nCOLONY"
const SPLASHES := ["Fresh air at last!", "Mind the thrusters!", "Unpack the crates!", "Smells like grass!",
	"Day one, all over again!", "Touchdown!", "Legs out, engines off!"]
const MASTER_LOOP := TL.LOOP * Ambient.CLOUD_LOOPS
const TREE_STEP := Vector2(30, 23)

var planet_name := "Veyra":
	set(v):
		planet_name = v
		if _planet_label:
			_planet_label.text = "Planet %s" % v
var version_text := GameVersion.text():
	set(v):
		version_text = v
		if _version_label:
			_version_label.text = v

var show_multiplayer := false         # true: a Multiplayer button second (read once, when the buttons are built)
var buttons: Array = []           # Singleplayer, [Multiplayer,] Options, Quit
var ui_scale := 0
var ready_ms := 0.0               # time spent in _ready (art build included when not cached)
var paused_anim := false          # capture tool / tests drive the time themselves

var _time := 0.0                  # master time 0..MASTER_LOOP (landing loop x cloud loop)
var _art
var _mine
var _canvas := Vector2(640, 360)
var _pad := Vector2(256, 236)
var _world: Node2D
var _ground: ColorRect
var _shadows: Node2D
var _props: Node2D
var _grass
var _group_a: CanvasGroup
var _group_b: CanvasGroup
var _layer_a
var _layer_b
var _ambient
var _vignette: ColorRect
var _sway: ShaderMaterial
var _logo: TextureRect
var _logo_art := Vector2i.ONE
var _splash: Label
var _panel: PanelContainer
var _header: PanelContainer
var _panel_top: Control   # G7: invisible Continue-dodge strip over the panel's top band (see _build_ui)
var _planet_label: Label
var _version_label: Label
var _populated_for := Vector2.ZERO

func _ready() -> void:
	var t0 := Time.get_ticks_usec()
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	clip_contents = true
	_art = Art.get_set()
	_mine = LA.get_set()
	_build_world()
	_build_ui()
	resized.connect(_layout)
	_layout()
	_show(_time)
	ready_ms = (Time.get_ticks_usec() - t0) / 1000.0
	if _standalone():
		buttons[0].grab_focus.call_deferred()

func _standalone() -> bool:
	return is_inside_tree() and get_tree().current_scene == self

## Keyboard focus on Singleplayer (the title menu calls this when the home page shows).
func focus_first() -> void:
	if not buttons.is_empty():
		buttons[0].grab_focus()

func _pressed(label: String, sig: Signal) -> void:
	sig.emit()
	if _standalone():
		if label == "Quit":
			get_tree().quit()
		else:
			print("landing_day: %s pressed (the real menu opens its page here)" % label)

# --- Time ----------------------------------------------------------------------------------------

func _process(delta: float) -> void:
	if paused_anim:
		return
	_time = fposmod(_time + delta, MASTER_LOOP)
	_show(_time)

## Jump to a master time (0..MASTER_LOOP); the landing cycle is master mod TL.LOOP.
func set_time(master: float) -> void:
	_time = fposmod(master, MASTER_LOOP)
	_show(_time)

func cycle_time() -> float:
	return fposmod(_time, TL.LOOP)

func _show(master: float) -> void:
	if _layer_a == null:
		return
	var cyc := fposmod(master, TL.LOOP)
	var w := TL.fade_w(cyc)
	_layer_a.show_at(cyc)
	_group_a.self_modulate = Color(1, 1, 1, 1.0 - w)
	_group_a.visible = w < 0.999
	_group_b.visible = w > 0.001
	if _group_b.visible:
		_layer_b.show_at(cyc - TL.LOOP)
		_group_b.self_modulate = Color(1, 1, 1, w)
	_grass.show_at(cyc)
	_ambient.show_at(master)
	_world.position = TL.shake(cyc) * ui_scale
	if _logo and _logo.material:
		var sw := (cyc - TL.T_TOUCH - 0.15) / 0.9
		(_logo.material as ShaderMaterial).set_shader_parameter("sheen", sw if sw >= 0.0 and sw <= 1.0 else -1.0)
	if _splash:
		var bob := roundf(sin(cyc * TAU / TL.LOOP * 9.0)) * ui_scale
		_splash.position.y = _splash.get_meta("y0", _splash.position.y) + bob

# --- World ---------------------------------------------------------------------------------------

func _build_world() -> void:
	_world = Node2D.new()
	_world.name = "World"
	_world.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	add_child(_world)
	_ground = ColorRect.new()
	_ground.name = "Ground"
	_ground.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var gm := ShaderMaterial.new()
	gm.shader = GROUND_SHADER
	gm.set_shader_parameter("grass_tex", _ground_tex("grass"))
	gm.set_shader_parameter("forest_tex", _ground_tex("forest"))
	gm.set_shader_parameter("seam_col", P.FOREST_FLOOR[0])
	gm.set_shader_parameter("shade_col", P.SHADOW)
	_ground.material = gm
	_world.add_child(_ground)
	_shadows = Node2D.new()
	_shadows.name = "Shadows"
	_world.add_child(_shadows)
	_grass = GrassField.new()
	_grass.name = "Grass"
	_world.add_child(_grass)
	_props = Node2D.new()
	_props.name = "Props"
	_props.y_sort_enabled = true
	_world.add_child(_props)
	_sway = ShaderMaterial.new()
	_sway.shader = SWAY_SHADER
	for i in 2:
		var g := CanvasGroup.new()
		g.name = "State%s" % ["Now", "Approach"][i]
		g.fit_margin = 0.0
		g.clear_margin = 2.0
		var l = StateLayer.new()
		l.art = _art
		l.mine = _mine
		g.add_child(l)
		_world.add_child(g)
		if i == 0:
			_group_a = g; _layer_a = l
		else:
			_group_b = g; _layer_b = l
	_ambient = Ambient.new()
	_ambient.name = "Ambient"
	_ambient.art = _art
	_ambient.mine = _mine
	_world.add_child(_ambient)
	_vignette = ColorRect.new()
	_vignette.name = "Vignette"
	_vignette.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var vm := ShaderMaterial.new()
	vm.shader = VIGNETTE_SHADER
	vm.set_shader_parameter("edge_col", P.INK_SOFT)
	vm.set_shader_parameter("sun_col", P.TINT_DAWN)
	_vignette.material = vm
	_world.add_child(_vignette)

func _ground_tex(name: String) -> Texture2D:
	var i: int = _art.ground_layer(name)
	if i < 0:
		var im := Image.create(2, 2, false, Image.FORMAT_RGBA8)
		im.fill(P.GRASS[2])
		return ImageTexture.create_from_image(im)
	return ImageTexture.create_from_image(_art.ground_images[i])

## Clearing ellipse (art px): trees stand outside it, the ground shader paints forest floor round it.
func _clearing() -> Array:
	return [Vector2(_canvas.x * 0.45, _canvas.y * 0.55), Vector2(_canvas.x * 0.41, _canvas.y * 0.37)]

func _populate() -> void:
	if _populated_for == _canvas:
		return
	_populated_for = _canvas
	for n in _shadows.get_children():
		n.queue_free()
	for n in _props.get_children():
		n.queue_free()
	var cl := _clearing()
	var cc: Vector2 = cl[0]
	var cr: Vector2 = cl[1]
	var gx_n := int(_canvas.x / TREE_STEP.x) + 3
	var gy_n := int(_canvas.y / TREE_STEP.y) + 4
	for gy in range(-1, gy_n):
		for gx in range(-2, gx_n):
			var j := gy * 1009 + gx
			var p := Vector2((gx + 0.5 * (gy % 2) + (D.rnd(j, 1) - 0.5) * 0.8) * TREE_STEP.x,
				(gy + (D.rnd(j, 2) - 0.5) * 0.6) * TREE_STEP.y)
			var d := ((p - cc) / cr).length()
			if d < 1.2 + D.rnd(j, 3) * 0.12:
				continue
			_add_prop("tree/%d" % int(D.rnd(j, 4) * 5.999), p.round(), true)
	# Clearing dressing: tufts, flowers, a berry bush and boulders, kept off the landing zone.
	var kinds := ["tuft/0", "tuft/1", "tuft/2", "tuft/3", "flower/0", "flower/1", "flower/2", "tuft/1",
		"flower/0", "bush/berries", "boulder/0", "boulder/1", "boulder/2", "tuft/2"]
	var placed := 0
	var i := 0
	while placed < 46 and i < 400:
		i += 1
		var a := D.rnd(i, 51) * TAU
		var r := sqrt(D.rnd(i, 52)) * 0.92
		var p := cc + Vector2(cos(a) * cr.x * r, sin(a) * cr.y * r)
		if ((p - _pad) / Vector2(150, 76)).length() < 1.0:
			continue
		if p.y < _canvas.y * 0.34 and absf(p.x - _canvas.x * 0.5) < 150.0:
			continue      # nothing hides under the logo
		var kind: String = kinds[placed % kinds.size()]
		if kind.begins_with("boulder") or kind.begins_with("bush"):
			if ((p - _pad) / Vector2(200, 100)).length() < 1.0:
				continue
		_add_prop(kind, p.round(), kind.begins_with("tuft") or kind.begins_with("flower"))
		placed += 1

func _add_prop(name: String, foot: Vector2, sway: bool) -> void:
	if not _art.has(name):
		return
	if _art.has(name + ".shadow"):
		var s: Sprite2D = _art.make_sprite(name + ".shadow")
		s.position = foot
		_shadows.add_child(s)
	var sp: Sprite2D = _art.make_sprite(name)
	sp.position = foot
	if sway:
		sp.material = _sway
	_props.add_child(sp)

# --- UI ------------------------------------------------------------------------------------------

func _build_ui() -> void:
	_logo = TextureRect.new()
	_logo.name = "Logo"
	_logo.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_logo.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	var sm := ShaderMaterial.new()
	sm.shader = SHEEN_SHADER
	_logo.material = sm
	add_child(_logo)
	_splash = Label.new()
	_splash.name = "Splash"
	_splash.theme_type_variation = &"HudLabel"
	_splash.text = SPLASHES[randi() % SPLASHES.size()]
	_splash.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_splash)
	_panel = PanelContainer.new()
	_panel.name = "Panel"
	add_child(_panel)
	var v := VBoxContainer.new()
	v.name = "Column"
	_panel.add_child(v)
	_header = PanelContainer.new()
	_header.name = "Header"
	v.add_child(_header)
	_planet_label = Label.new()
	_planet_label.name = "Planet"
	_planet_label.theme_type_variation = &"HudLabel"
	_planet_label.text = "Planet %s" % planet_name
	_planet_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_header.add_child(_planet_label)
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
	for i in buttons.size():          # arrows wrap top <-> bottom
		var b: Button = buttons[i]
		b.focus_neighbor_top = b.get_path_to(buttons[(i + buttons.size() - 1) % buttons.size()])
		b.focus_neighbor_bottom = b.get_path_to(buttons[(i + 1) % buttons.size()])
		b.focus_neighbor_left = b.get_path()
		b.focus_neighbor_right = b.get_path()
	_version_label = Label.new()
	_version_label.name = "Version"
	_version_label.theme_type_variation = &"HudLabel"
	_version_label.text = version_text
	_version_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_version_label.modulate = Color(1, 1, 1, 0.85)
	add_child(_version_label)
	_panel.minimum_size_changed.connect(_place_ui)
	# v0.2.1 (G7): the title menu's Continue button steps up above every design button and every short Control
	# named "*Bar*" (TitleMenu._continue_obstacles). Over this panel it used to stop above Singleplayer, on top of
	# the "Planet" nameplate. This invisible strip over the panel's top band (padding + nameplate) is one more
	# obstacle, so Continue now sits clear above the whole panel. It draws nothing and takes no input.
	_panel_top = Control.new()
	_panel_top.name = "PanelTopBar"
	_panel_top.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_panel_top.focus_mode = Control.FOCUS_NONE
	add_child(_panel_top)

func _apply_scale(k: int) -> void:
	theme = GameTheme.get_theme(k)
	var logo_im := UiArt.logo_image(LOGO_TEXT)
	_logo_art = logo_im.get_size()
	_logo.texture = UiArt.logo_texture(LOGO_TEXT, k)
	(_logo.material as ShaderMaterial).set_shader_parameter("art_size", Vector2(_logo_art))
	_logo.size = Vector2(_logo_art * k)
	var fs := PixelFont.size_for(k)
	_splash.add_theme_font_size_override("font_size", fs)
	_splash.add_theme_color_override("font_color", P.BRASS[3])
	_panel.add_theme_stylebox_override("panel", UP.box(UP.panel(), k))
	_header.add_theme_stylebox_override("panel", UP.box(UP.nameplate(), k))
	_planet_label.add_theme_font_size_override("font_size", fs)
	_planet_label.add_theme_color_override("font_color", P.CANVAS[3])
	(_panel.get_child(0) as VBoxContainer).add_theme_constant_override("separation", 4 * k)
	for b: Button in buttons:
		b.custom_minimum_size = Vector2(124, 22) * k
		b.add_theme_font_size_override("font_size", fs)
	_version_label.add_theme_font_size_override("font_size", fs)

func _layout() -> void:
	var s := size
	if s.x < 2.0 or s.y < 2.0:
		return
	var k := GameTheme.scale_for(s)
	if k != ui_scale:
		ui_scale = k
		_apply_scale(k)
	_canvas = (s / k).ceil()
	_world.scale = Vector2(k, k)
	_pad = Vector2(roundf(_canvas.x * 0.40), roundf(_canvas.y * 0.655))
	_ground.size = _canvas + Vector2(4, 4)
	_ground.position = Vector2(-2, -2)
	var cl := _clearing()
	var gm := _ground.material as ShaderMaterial
	gm.set_shader_parameter("c_center", cl[0])
	gm.set_shader_parameter("c_radii", cl[1])
	_vignette.size = _canvas + Vector2(4, 4)
	_vignette.position = Vector2(-2, -2)
	_layer_a.pad = _pad
	_layer_b.pad = _pad
	_grass.setup(_mine, _pad)
	_ambient.canvas = _canvas
	_populate()
	_place_ui()
	_show(_time)

func _place_ui() -> void:
	var k := maxi(ui_scale, 1)
	var s := size
	_logo.position = Vector2(roundf((s.x - _logo.size.x) * 0.5), 10 * k)
	var ss := _splash.get_combined_minimum_size()
	_splash.size = ss
	var y0 := _logo.position.y + _logo.size.y - 6 * k
	_splash.position = Vector2(_logo.position.x + _logo.size.x - ss.x * 0.55, y0)
	_splash.set_meta("y0", y0)
	var ps := _panel.get_combined_minimum_size()
	_panel.size = ps
	var m := 14 * k
	_panel.position = (s - ps - Vector2(m, m)).round()
	_panel_top.position = _panel.position
	_panel_top.size = Vector2(ps.x, 12 * k + _header.get_combined_minimum_size().y + 4 * k)
	var vs := _version_label.get_combined_minimum_size()
	_version_label.size = vs
	_version_label.position = Vector2(6 * k, s.y - vs.y - 5 * k)
