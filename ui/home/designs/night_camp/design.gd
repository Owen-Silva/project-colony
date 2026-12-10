extends Control
## Home screen design "night_camp" (Night Camp): a cozy close-up at night. A campfire in a forest
## clearing, four people sitting round it (one roasting a treat, one dozing, the hero in red), a sheep
## asleep with z's drifting up, sparks and smoke rising, fireflies, stars and a crescent moon through
## a gap in the canopy, and now and then a pair of eyes glinting in the dark woods, then gone.
## The menu is a hand-built signpost on the left: the logo painted on the top board, the three
## buttons are arrow planks nailed to the post, a lantern hangs off it, a parchment note gives the
## planet and the version.
##
## Rendering: two pixel canvases (SubViewports) drawn at art resolution and scaled up with nearest
## filtering: the world at 2 x ui_scale screen px per art px (close-up), the signpost at ui_scale
## (the HUD scale, GameTheme.scale_for). Lit sprites share camp_light.gdshader (banded, dithered
## firelight + warm rim light on edges that face the fire or the lantern). The real Buttons sit over
## the planks: flat and transparent, the planks are drawn in the signpost canvas from their state.
## Every motion is a function of one clock `_t` that wraps at LOOP seconds, and every frequency is a
## whole number of cycles per LOOP, so the loop point is invisible.
## Standalone extras (after `--`): --nc-shots=DIR (screenshots, then quit), --nc-bench=SECONDS.

signal singleplayer_pressed
signal options_pressed
signal quit_pressed
signal multiplayer_pressed            # only when show_multiplayer (the title sets it before add_child)

const GameVersion = preload("res://ui/home/game_version.gd")   # the shown version line: "v" + application/config/version
const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")
const Art = preload("res://game/art/art.gd")
const ArtSet = preload("res://game/art/art_set.gd")
const Plants = preload("res://game/art/recipes/plants.gd")
const Terrain = preload("res://game/art/recipes/terrain.gd")
const Buildings = preload("res://game/art/recipes/buildings.gd")
const UiTheme = preload("res://ui/theme/game_theme.gd")
const UiArt = preload("res://ui/theme/ui_art.gd")
const CampArt = preload("res://ui/home/designs/night_camp/camp_art.gd")
const Layer = preload("res://ui/home/designs/night_camp/camp_layer.gd")
const LIGHT_SHADER = preload("res://ui/home/designs/night_camp/camp_light.gdshader")

const LOOP := 96.0                       # seconds; every motion repeats exactly
const STEP := 0.25                       # people/sheep animation step (s)
const FIRE_FPS := 12.0
# Eye glints in the woods: [start s, duration s, x from the fire, y above the ground line, drift px]
const EYES := [[7.0, 3.4, -50.0, 6.0, 0.0], [30.0, 2.6, 64.0, 4.0, 2.0], [55.0, 3.8, -22.0, 1.0, -3.0],
	[79.0, 2.8, 94.0, 8.0, 0.0]]
const SHOOTING_STAR := [43.0, 1.1]       # start, duration
const PLANKS := [["Singleplayer", 1, 172], ["Options", -1, 138], ["Quit", 1, 112]]   # label, dir, width
# With show_multiplayer: a fourth plank second; the arrows keep alternating and the boards keep narrowing.
# A left-pointing plank starts at post_x + 22 - width (= 156 - width art px), so Multiplayer stays <= 148 wide to
# keep an 8 px margin from the screen edge.
const PLANKS_MP := [["Singleplayer", 1, 172], ["Multiplayer", -1, 148], ["Options", 1, 138], ["Quit", -1, 112]]
const PLANK_H := 24
const PLANK_GAP := 6

var planet_name := "Veyra":
	set(v):
		planet_name = v
		_refresh_note()
var version_text := GameVersion.text():
	set(v):
		version_text = v
		_refresh_note()

var show_multiplayer := false            # true: a Multiplayer plank second (read once, in _ready)
var buttons: Array = []                  # Singleplayer, [Multiplayer,] Options, Quit (real Buttons over the planks)
var _plank_specs: Array = PLANKS         # PLANKS or PLANKS_MP, picked in _ready
var ui_scale := 2
var build_ms := 0.0

var _t := 0.0
var _art                                 # ArtSet (shared, cached by Art.get_set())
var _tex := {}                           # name -> Array[Texture2D] (our frames) or Texture2D
var _world_vp: SubViewport
var _sign_vp: SubViewport
var _world_rect: TextureRect
var _sign_rect: TextureRect
var _ui: Control
var _mat_world: ShaderMaterial
var _mat_sign: ShaderMaterial
var _wsize := Vector2i(320, 180)         # world canvas (art px)
var _asize := Vector2i(640, 360)         # signpost canvas (art px)
var _fire := Vector2.ZERO                # pit centre, world px
var _gy := 96.0                          # ground line (back of the clearing), world px
var _lamp := Vector2.ZERO                # lantern glass, sign px
var _actors: Array = []                  # {node, frames, seq, step, off}
var _shadow_casters: Array = []          # [foot pos, half width]
var _stars: Array = []
var _flies: Array = []
var _planks: Array = []                  # {sprite, nails, i, x, y, w, dir, key}
var _note: Sprite2D
var _note_pos := Vector2.ZERO
var _sheep_pos := Vector2.ZERO
var _built_size := Vector2.ZERO
var _layers: Array = []                  # Layer nodes redrawn every frame
var _tree_x: Array = []                  # back tree line x positions (eyes glint between them)
var _eye_spots: Array = []               # Vector2 per EYES entry
var _ms_parts := ""
var frozen := false                      # screenshots: the clock stands still
var _shot_dir := ""
var _bench_s := 0.0

func _ready() -> void:
	var t0 := Time.get_ticks_usec()
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_art = _art_set()
	var t1 := Time.get_ticks_usec()
	_build_frames()
	var t2 := Time.get_ticks_usec()
	_ms_parts = "art set %.0f ms, own frames %.0f ms" % [(t1 - t0) / 1000.0, (t2 - t1) / 1000.0]
	_mat_world = _light_material()
	_mat_sign = _light_material()
	_world_vp = _make_vp(false)
	_sign_vp = _make_vp(true)
	_world_rect = _make_rect(_world_vp)
	_sign_rect = _make_rect(_sign_vp)
	_ui = Control.new()
	_ui.name = "Menu"
	_ui.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_ui)
	_ui.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_plank_specs = PLANKS_MP if show_multiplayer else PLANKS
	var sigs := {"Singleplayer": singleplayer_pressed, "Multiplayer": multiplayer_pressed,
		"Options": options_pressed, "Quit": quit_pressed}
	for i in _plank_specs.size():
		var spec: Array = _plank_specs[i]
		var b := Button.new()
		b.name = spec[0]
		b.text = spec[0]
		b.theme_type_variation = &"GameButton"
		b.focus_mode = Control.FOCUS_ALL
		for st in [&"normal", &"hover", &"pressed", &"hover_pressed", &"disabled", &"focus"]:
			b.add_theme_stylebox_override(st, StyleBoxEmpty.new())
		for cn in [&"font_color", &"font_hover_color", &"font_pressed_color", &"font_focus_color",
				&"font_hover_pressed_color", &"font_outline_color"]:
			b.add_theme_color_override(cn, Color(0, 0, 0, 0))
		b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		var sig: Signal = sigs[spec[0]]
		var label: String = spec[0]
		b.pressed.connect(func(): _pressed(label, sig))
		_ui.add_child(b)
		buttons.append(b)
	for i in buttons.size():              # arrows wrap top <-> bottom
		var b: Button = buttons[i]
		b.focus_neighbor_top = b.get_path_to(buttons[(i + buttons.size() - 1) % buttons.size()])
		b.focus_neighbor_bottom = b.get_path_to(buttons[(i + 1) % buttons.size()])
		b.focus_neighbor_left = b.get_path()
		b.focus_neighbor_right = b.get_path()
	resized.connect(_on_resized)
	_rebuild()
	build_ms = (Time.get_ticks_usec() - t0) / 1000.0
	if _standalone():
		buttons[0].grab_focus.call_deferred()
		_parse_args()
		_report_startup.call_deferred()

func _standalone() -> bool:
	return is_inside_tree() and get_tree().current_scene == self

func _pressed(label: String, sig: Signal) -> void:
	sig.emit()
	if _standalone():
		if label == "Quit":
			get_tree().quit()
		else:
			print("night_camp: %s pressed (the real menu opens its page here)" % label)

## Keyboard focus on Singleplayer (the title menu calls this when the home page shows).
func focus_first() -> void:
	if not buttons.is_empty():
		buttons[0].grab_focus()

# --- Build ----------------------------------------------------------------------------------------

## The shared art set if the game already built it; else only the recipes this scene uses (plants,
## the campfire, two ground materials), same seed, so the sprites are identical and startup stays short.
func _art_set():
	if Art._cached != null:
		return Art._cached
	var s = ArtSet.new()
	var seed := Art.ART_SEED
	Plants.build(s, seed)
	s.add("building/campfire", Buildings._campfire(seed), Vector2i(20, 21))
	s.add_ground("forest", Terrain._forest(seed + 1))
	s.add_ground("dirt", Terrain._dirt(seed + 7))
	s.pack(false)
	return s

func _light_material() -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = LIGHT_SHADER
	m.set_shader_parameter("warm", P.GLOW)
	m.set_shader_parameter("rim_col", P.FIRE[3])
	m.set_shader_parameter("ink_rim", P.FIRE[0])
	m.set_shader_parameter("ambient", P.TINT_NIGHT * 0.72)
	return m

func _make_vp(transparent: bool) -> SubViewport:
	var vp := SubViewport.new()
	vp.transparent_bg = transparent
	vp.disable_3d = true
	vp.snap_2d_transforms_to_pixel = true
	vp.snap_2d_vertices_to_pixel = true
	vp.canvas_item_default_texture_filter = Viewport.DEFAULT_CANVAS_ITEM_TEXTURE_FILTER_NEAREST
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(vp)
	return vp

func _make_rect(vp: SubViewport) -> TextureRect:
	var r := TextureRect.new()
	r.texture = vp.get_texture()
	r.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	r.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	r.stretch_mode = TextureRect.STRETCH_SCALE
	r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(r)
	return r

func _itex(im: Image) -> ImageTexture:
	return ImageTexture.create_from_image(im)

## Our own sprite frames (size-independent; built once).
func _build_frames() -> void:
	var fl: Array = []
	for im in CampArt.flame_frames(Art.ART_SEED):
		fl.append(_itex(im))
	_tex["flame"] = fl
	var cloth_b := P.CLOTH_CREAM
	var skin_b := [P.SKIN[0], P.SKIN[0], P.SKIN[1], P.SKIN[2]]
	var people := {
		"roaster": ["colonist", {"stick": true}],
		"cream": ["colonist", {"cloth": cloth_b, "hair": CampArt.HAIR_BLOND, "skin": skin_b, "bh": Vector2(6, 1), "fh": Vector2(7, 0)}],
		"hero": ["hero", {"cape": 0}],
		"dozer": ["colonist", {"hair": CampArt.HAIR_RED, "fh": Vector2(5, 3), "bh": Vector2(4, 4), "lean": 0, "blink": true}],
	}
	for key: String in people:
		var who: String = people[key][0]
		var base: Dictionary = people[key][1]
		var poses: Array = []
		if key == "dozer":
			for d in 3:                                    # head sinks, then jerks back up
				var q := base.duplicate(); q["doze"] = d; q["by"] = 1 if d == 2 else 0
				poses.append(q)
		else:
			var q0 := base.duplicate()
			var q1 := base.duplicate(); q1["by"] = 1; q1["tip"] = 1; q1["cape"] = 1
			var q2 := base.duplicate(); q2["blink"] = true
			poses = [q0, q1, q2]
		var fr: Array = []
		for q: Dictionary in poses:
			fr.append(_itex(CampArt.seated(who, q)))
		_tex[key] = fr
	var sh: Array = []
	for b in [0.0, 0.25, 0.45]:
		sh.append(_itex(CampArt.sleeping_sheep(b)))
	_tex["sheep"] = sh
	_tex["seat0"] = _itex(CampArt.seat_log(3))
	_tex["seat1"] = _itex(CampArt.seat_log(8))
	_tex["moon"] = _itex(CampArt.moon())
	_tex["woodpile"] = _itex(CampArt.woodpile())
	_tex["zed"] = _itex(CampArt.zed())
	var dirt: Image = _art.ground_images[maxi(_art.ground_layer("dirt"), 0)]
	_tex["dirt"] = _itex(CampArt.dirt_patch(dirt, 46, 15, 5))
	var gl: int = _art.ground_layer("forest")
	_tex["ground"] = _itex(_art.ground_images[maxi(gl, 0)])
	_tex["logo"] = UiArt.logo_image("PROJECT\nCOLONY")
	_tex["board"] = _itex(CampArt.board(_tex["logo"]))
	_tex["lantern"] = _itex(CampArt.lantern())
	_tex["bracket"] = _itex(CampArt.bracket())
	_tex["nails"] = _itex(CampArt.nails(PLANK_H))

func _on_resized() -> void:
	if size.x > 0 and size.y > 0 and size != _built_size:
		_rebuild.call_deferred()

## Size-dependent part: canvases, layout, every node in both canvases.
func _rebuild() -> void:
	var s := size if size.x > 0 else get_viewport_rect().size
	if s == _built_size:
		return
	_built_size = s
	ui_scale = UiTheme.scale_for(s)
	theme = UiTheme.get_theme(ui_scale)
	var k := ui_scale
	_asize = Vector2i(ceili(s.x / k), ceili(s.y / k))
	_wsize = Vector2i(ceili(s.x / (2 * k)), ceili(s.y / (2 * k)))
	_world_vp.size = _wsize
	_sign_vp.size = _asize
	_world_rect.position = Vector2.ZERO
	_world_rect.size = Vector2(_wsize * 2 * k)
	_sign_rect.position = Vector2.ZERO
	_sign_rect.size = Vector2(_asize * k)
	for vp in [_world_vp, _sign_vp]:
		for c in vp.get_children():
			vp.remove_child(c)
			c.queue_free()
	_actors.clear()
	_shadow_casters.clear()
	_layers.clear()
	_planks.clear()
	_build_world()
	_build_sign()
	_update(true)

func _sprite(tex: Texture2D, pos: Vector2, origin: Vector2, lit: bool = true, flip: bool = false) -> Sprite2D:
	var sp := Sprite2D.new()
	sp.texture = tex
	sp.centered = false
	sp.offset = -origin
	sp.position = pos.round()
	if flip:
		sp.scale = Vector2(-1, 1)
	if lit:
		sp.material = _mat_world
	return sp

func _art_sprite(name: String, pos: Vector2, lit: bool = true, flip: bool = false) -> Sprite2D:
	return _sprite(_art.tex(name), pos, Vector2(_art.origin(name)), lit, flip)

func _layer(kind: String, parent: Node) -> Node2D:
	var l := Layer.new()
	l.host = self
	l.kind = kind
	parent.add_child(l)
	_layers.append(l)
	return l

func _actor(parent: Node, key: String, pos: Vector2, origin: Vector2, seq: Array, step: float, off: float,
		lit: bool = true, flip: bool = false) -> Sprite2D:
	var fr: Array = _tex[key]
	var sp := _sprite(fr[0], pos, origin, lit, flip)
	parent.add_child(sp)
	_actors.append({"node": sp, "frames": fr, "seq": seq, "step": step, "off": off})
	return sp

func _build_world() -> void:
	var W := float(_wsize.x)
	var H := float(_wsize.y)
	_fire = Vector2(roundf(W - 112.0), roundf(H - 46.0))
	_gy = roundf(H - 84.0)
	var r := Px.rng(4242, 1)
	# sky, stars, moon, far tree line (unlit)
	_stars.clear()
	for i in 70:
		_stars.append([r.randf() * W, r.randf() * (_gy - 8.0), r.randi() % 5, r.randf() * TAU, 2 + r.randi() % 9])
	_layer("sky", _world_vp)
	# ground (lit): the forest floor material, tiled
	var g := Sprite2D.new()
	g.texture = _tex["ground"]
	g.centered = false
	g.region_enabled = true
	g.region_rect = Rect2(0, 0, W, H - _gy + 2.0)
	g.texture_repeat = CanvasItem.TEXTURE_REPEAT_ENABLED
	g.position = Vector2(0, _gy - 2.0)
	g.material = _mat_world
	_world_vp.add_child(g)
	_world_vp.add_child(_sprite(_tex["dirt"], _fire + Vector2(0, 3), Vector2(_tex["dirt"].get_size()) * 0.5))
	# back tree line, leaving a window over the camp for the sky
	var trees := Node2D.new()
	trees.y_sort_enabled = true
	_world_vp.add_child(trees)
	var x := -10.0
	var n := 0
	_tree_x.clear()
	while x < W + 14.0:
		if x < _fire.x - 46.0 or x > _fire.x + 40.0:
			var name := "tree/%d" % ((n * 5 + 1) % 6)
			trees.add_child(_art_sprite(name, Vector2(x, _gy + 4.0 + float(r.randi() % 6))))
			_tree_x.append(x)
			n += 1
		x += 20.0 + r.randf() * 12.0
	_eye_spots.clear()
	for e: Array in EYES:                                    # each glint sits between two trunks
		var want: float = maxf(_fire.x + e[2], 152.0)      # never under the signpost's planks
		var best := want
		for i in range(_tree_x.size() - 1):
			var mid: float = (_tree_x[i] + _tree_x[i + 1]) * 0.5
			if absf(mid - want) < 12.0 and absf(mid - want) < absf(best - want) + 0.01:
				best = mid
		_eye_spots.append(Vector2(roundf(best), roundf(_gy - e[3])))
	_layer("eyes", _world_vp)
	# the camp: y-sorted objects
	var camp := Node2D.new()
	camp.y_sort_enabled = true
	_world_vp.add_child(camp)
	_layer("shadows", _world_vp).z_index = 0
	_world_vp.move_child(_layers[-1], camp.get_index())
	camp.add_child(_sprite(_art.tex("building/campfire"), _fire, Vector2(20, 21)))
	var fl := _actor(camp, "flame", _fire + Vector2(0, 3), Vector2(CampArt.FLAME_ORIGIN), range(CampArt.FLAME_FRAMES),
		1.0 / FIRE_FPS, 0.0, false)
	fl.z_index = 1
	var people := [
		["roaster", Vector2(-33, 7), false, 0.0, "seat0"],
		["cream", Vector2(-24, -13), false, 1.75, "seat1"],
		["hero", Vector2(33, 6), true, 0.5, "seat1"],
		["dozer", Vector2(25, -14), true, 0.0, "seat0"],
	]
	var breathe := [0, 0, 0, 0, 1, 1, 1, 1, 0, 0, 0, 0, 1, 1, 2, 1]                # 4 s
	var doze := [0, 0, 0, 0, 1, 1, 1, 1, 1, 1, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 0, 0, 0, 0]  # 6 s
	for p: Array in people:
		var foot: Vector2 = _fire + p[1]
		var face := -1.0 if p[2] else 1.0
		var seat := _sprite(_tex[p[4]], foot + Vector2(-3.0 * face, -1.0), Vector2(10, 10))
		camp.add_child(seat)
		var seq: Array = doze if p[0] == "dozer" else breathe
		_actor(camp, p[0], foot, Vector2(CampArt.ORIGIN), seq, STEP, p[3], true, p[2])
		_shadow_casters.append([foot, 7.0])
	_sheep_pos = _fire + Vector2(52, 18)
	_actor(camp, "sheep", _sheep_pos, Vector2(16, 27), [0, 0, 1, 1, 2, 2, 2, 1, 1, 0, 0, 0], STEP, 0.0, true, true)
	_shadow_casters.append([_sheep_pos, 7.0])
	var wp: Vector2 = _fire + Vector2(-64, -8)
	camp.add_child(_sprite(_tex["woodpile"], wp, Vector2(15, 21)))
	camp.add_child(_art_sprite("stump/1", _fire + Vector2(-50, 26)))
	# ground clutter
	var clutter := [["tuft/0", -70, 22], ["tuft/1", 70, 30], ["tuft/2", -44, -22], ["flower/0", 84, 18],
		["tuft/3", 40, 36], ["flower/1", -88, 34], ["tuft/1", 100, -6], ["boulder/1", 76, -4], ["tuft/0", -10, 38],
		["flower/2", -60, 44], ["bush/berries", 104, 38]]
	for c: Array in clutter:
		var pos: Vector2 = _fire + Vector2(c[1], c[2])
		if pos.x < W + 10:
			camp.add_child(_art_sprite(c[0], pos))
	_layer("fx", _world_vp)
	# the canopy overhang, over everything
	var gap := Vector2(_fire.x - 52.0, _fire.x + 46.0)
	var can := _sprite(_itex(CampArt.canopy(int(W), 46, gap, 77)), Vector2.ZERO, Vector2.ZERO)
	_world_vp.add_child(can)
	_tex["far"] = _itex(CampArt.far_trees(int(W), 30, P.STALKER[0].lerp(P.PINE[0], 0.5), 12))
	# fireflies (Lissajous loops with whole cycles per LOOP)
	_flies.clear()
	var fr := Px.rng(99, 2)
	for i in 16:
		var bx := 20.0 + fr.randf() * (W - 30.0)
		var by := _gy - 26.0 + fr.randf() * (H - _gy + 18.0)
		if absf(bx - _fire.x) < 40.0 and absf(by - _fire.y) < 26.0:
			by -= 40.0
		_flies.append([bx, by, 3 + fr.randi() % 5, 5 + fr.randi() % 6, 2 + fr.randi() % 4,
			fr.randf() * TAU, fr.randf() * TAU, 16 + fr.randi() % 22, fr.randf() * TAU, 6.0 + fr.randf() * 8.0])

func _build_sign() -> void:
	var A := Vector2(_asize)
	var post_x := 134.0
	var board: Texture2D = _tex["board"]
	var bs := Vector2(board.get_size())
	var board_y := 14.0
	var plank_y := board_y + bs.y + 34.0
	var note_y := plank_y + _plank_specs.size() * (PLANK_H + PLANK_GAP) + 6.0
	var ground := A.y - 22.0
	var root := Node2D.new()
	_sign_vp.add_child(root)
	var post := _sprite(_itex(CampArt.post(int(ground - board_y - 10.0))), Vector2(post_x - 7.0, board_y + 10.0), Vector2.ZERO)
	post.material = _mat_sign
	root.add_child(post)
	var foot := _sprite(_itex(CampArt.post_foot(40)), Vector2(post_x - 20.0, ground - 9.0), Vector2.ZERO)
	foot.material = _mat_sign
	root.add_child(foot)
	var bd := _sprite(board, Vector2(roundf(post_x - bs.x * 0.5), board_y), Vector2.ZERO)
	bd.material = _mat_sign
	root.add_child(bd)
	# the lantern hangs off a bracket on the left of the post (the fire lights the right side)
	var br := _sprite(_tex["bracket"], Vector2(post_x - 24.0, board_y + bs.y + 4.0), Vector2.ZERO, false, false)
	br.material = _mat_sign
	root.add_child(br)
	var ln := _sprite(_tex["lantern"], Vector2(post_x - 16.0, board_y + bs.y + 7.0), Vector2(6, 0))
	ln.material = _mat_sign
	root.add_child(ln)
	_lamp = Vector2(post_x - 16.0, board_y + bs.y + 17.0)
	for i in _plank_specs.size():
		var spec: Array = _plank_specs[i]
		var w: int = spec[2]
		var dir: int = spec[1]
		var px0 := post_x - 22.0 if dir > 0 else post_x + 22.0 - w
		var y := plank_y + i * (PLANK_H + PLANK_GAP)
		var sp := Sprite2D.new()
		sp.centered = false
		sp.material = _mat_sign
		root.add_child(sp)
		var nl := _sprite(_tex["nails"], Vector2(post_x - 2.0, y), Vector2.ZERO)
		nl.material = _mat_sign
		root.add_child(nl)
		_planks.append({"sprite": sp, "nails": nl, "i": i, "x": px0, "y": y, "w": w, "dir": dir, "key": ""})
		var b: Button = buttons[i]
		b.position = Vector2(px0, y) * ui_scale
		b.size = Vector2(w, PLANK_H) * ui_scale
	_note = Sprite2D.new()
	_note.centered = false
	_note.material = _mat_sign
	root.add_child(_note)
	_note_pos = Vector2(post_x, note_y)
	_refresh_note()

func _refresh_note() -> void:
	if _note == null:
		return
	var im := CampArt.note(["Planet %s" % planet_name, version_text])
	_note.texture = _itex(im)
	_note.position = Vector2(roundf(_note_pos.x - im.get_width() * 0.5), _note_pos.y)

## Plank texture for (index, state, focus), cached.
func _plank_tex(i: int, state: String, focus: bool) -> Texture2D:
	var key := "plank%d_%s_%s" % [i, state, focus]
	if not _tex.has(key):
		var spec: Array = _plank_specs[i]
		_tex[key] = _itex(CampArt.plank(spec[2], PLANK_H, spec[1], spec[0], state, focus, 17 + i * 5))
	return _tex[key]

# --- Animate --------------------------------------------------------------------------------------

func _process(delta: float) -> void:
	if not frozen:
		_t = fmod(_t + delta, LOOP)
	_update(false)
	if _bench_s > 0.0:
		_bench_tick(delta)

## Sets every frame, light and plank from `_t`.
func _update(force: bool) -> void:
	for a: Dictionary in _actors:
		var seq: Array = a["seq"]
		var idx: int = seq[int(floor((_t + a["off"]) / a["step"])) % seq.size()]
		var fr: Array = a["frames"]
		var sp: Sprite2D = a["node"]
		var tex: Texture2D = fr[idx % fr.size()]
		if sp.texture != tex:
			sp.texture = tex
	var fk := fire_strength(_t)
	_mat_world.set_shader_parameter("fire_pos", _fire + Vector2(0, -8))
	_mat_world.set_shader_parameter("fire_r", 100.0 * (0.97 + 0.03 * fk))
	_mat_world.set_shader_parameter("fire_k", fk)
	_mat_world.set_shader_parameter("lamp_pos", _lamp * 0.5)
	_mat_world.set_shader_parameter("lamp_r", 30.0)
	_mat_world.set_shader_parameter("lamp_k", 0.55)
	_mat_world.set_shader_parameter("px", 1.0)
	_mat_sign.set_shader_parameter("fire_pos", (_fire + Vector2(0, -8)) * 2.0)
	_mat_sign.set_shader_parameter("fire_r", 200.0 * (0.97 + 0.03 * fk))
	_mat_sign.set_shader_parameter("fire_k", fk * 0.9)
	_mat_sign.set_shader_parameter("lamp_pos", _lamp)
	_mat_sign.set_shader_parameter("lamp_r", 150.0)
	_mat_sign.set_shader_parameter("lamp_k", 1.05 + 0.04 * sin(TAU * 37.0 * _t / LOOP))
	_mat_sign.set_shader_parameter("floor_light", 0.76)
	_mat_sign.set_shader_parameter("max_light", 1.0)
	_mat_sign.set_shader_parameter("px", 1.0)
	for pl: Dictionary in _planks:
		var b: Button = buttons[pl["i"]]
		var state := "normal"
		match b.get_draw_mode():
			BaseButton.DRAW_PRESSED, BaseButton.DRAW_HOVER_PRESSED: state = "pressed"
			BaseButton.DRAW_HOVER: state = "hover"
		var focus := b.has_focus()
		var key := "%s_%s" % [state, focus]
		if force or key != pl["key"]:
			pl["key"] = key
			var sp: Sprite2D = pl["sprite"]
			sp.texture = _plank_tex(pl["i"], state, focus)
			var nudge: float = 3.0 * pl["dir"] if (state == "hover" or focus) and state != "pressed" else 0.0
			sp.position = Vector2(pl["x"] - 2.0 + nudge, pl["y"] - 2.0)
	for l: Node2D in _layers:
		l.queue_redraw()

## Fire brightness ~0.85..1.15: whole cycles per LOOP, stepped at the flame's frame rate.
static func fire_strength(t: float) -> float:
	var tq := floorf(t * FIRE_FPS) / FIRE_FPS
	var w := TAU / LOOP
	return (1.0 + 0.06 * sin(w * 9.0 * tq) + 0.05 * sin(w * 124.0 * tq + 0.7)
		+ 0.04 * sin(w * 278.0 * tq + 1.9) + 0.025 * sin(w * 589.0 * tq + 0.4))

# --- Drawn layers ---------------------------------------------------------------------------------

func _draw_sky(l: Node2D) -> void:
	var W := float(_wsize.x)
	var bands := [P.STALKER[0], P.INK.lerp(P.WATER[0], 0.3), P.STALKER[1].lerp(P.WATER[0], 0.35),
		P.STALKER[1].lerp(P.WATER[0], 0.6), P.WATER[0].lerp(P.STALKER[2], 0.4)]
	var y := 0.0
	var bh := _gy / bands.size()
	for i in bands.size():
		l.draw_rect(Rect2(0, roundf(y), W, ceilf(bh) + 1.0), bands[i])
		y += bh
	var w := TAU / LOOP
	for s: Array in _stars:
		var tw: float = 0.5 + 0.5 * sin(w * s[4] * _t + s[3])
		var col: Color = [P.WHITE, P.ICE[3], P.FLOWER[0], P.ICE[2], P.WHITE][s[2]]
		col.a = 0.35 + 0.65 * tw
		var p := Vector2(floorf(s[0]), floorf(s[1]))
		l.draw_rect(Rect2(p, Vector2.ONE), col)
		if s[2] == 0 and tw > 0.55:                          # bright ones twinkle into a cross
			var c2 := col; c2.a *= 0.45
			for d: Vector2 in [Vector2(1, 0), Vector2(-1, 0), Vector2(0, 1), Vector2(0, -1)]:
				l.draw_rect(Rect2(p + d, Vector2.ONE), c2)
	l.draw_texture(_tex["moon"], Vector2(roundf(_fire.x + 6.0), 18.0))
	# shooting star
	var st: float = (_t - SHOOTING_STAR[0]) / SHOOTING_STAR[1]
	if st >= 0.0 and st <= 1.0:
		var a := Vector2(_fire.x - 40.0, 10.0)
		var b := Vector2(_fire.x + 30.0, 34.0)
		var head := a.lerp(b, st)
		for i in 10:
			var q := head - (b - a).normalized() * i * 1.6
			var c := P.WHITE if i < 2 else P.ICE[2]
			c.a = (1.0 - i / 10.0) * (1.0 - maxf(st - 0.75, 0.0) * 4.0)
			l.draw_rect(Rect2(q.floor(), Vector2(2.0 if i == 0 else 1.0, 1.0)), c)
	l.draw_texture(_tex["far"], Vector2(0, _gy - 28.0))

func _draw_eyes(l: Node2D) -> void:
	for ei in EYES.size():
		var e: Array = EYES[ei]
		var u: float = _t - e[0]
		if u < 0.0 or u > e[1]:
			continue
		var a := clampf(u / 0.3, 0.0, 1.0) * clampf((e[1] - u) / 0.4, 0.0, 1.0)
		var mid: float = e[1] * 0.55
		if absf(u - mid) < 0.08:                              # one slow blink
			continue
		var drift: float = e[4] * clampf((u - e[1] * 0.6) / 0.6, 0.0, 1.0)
		var p: Vector2 = _eye_spots[ei] + Vector2(roundf(drift), 0)
		var c := P.EYE_GLOW; c.a = a
		var h := P.EYE_GLOW; h.a = a * 0.22
		for dx in [0.0, 4.0]:
			l.draw_rect(Rect2(p + Vector2(dx - 1, 0), Vector2(4, 1)), h)
			l.draw_rect(Rect2(p + Vector2(dx, -1), Vector2(2, 3)), h)
			l.draw_rect(Rect2(p + Vector2(dx, 0), Vector2(2, 1)), c)

func _draw_shadows(l: Node2D) -> void:
	var fk := fire_strength(_t)
	for s: Array in _shadow_casters:
		var foot: Vector2 = s[0]
		var away := (foot - _fire)
		var dist := away.length()
		if dist < 1.0:
			continue
		away /= dist
		var ln := (6.0 + dist * 0.22) * (1.25 - 0.35 * fk)
		var side: Vector2 = Vector2(-away.y, away.x) * s[1] * 0.55
		var tip := foot + away * ln
		var pts := PackedVector2Array([(foot + side).round(), (foot - side).round(), (tip - side * 1.4).round(), (tip + side * 1.4).round()])
		l.draw_colored_polygon(pts, Color(P.INK, 0.42))

func _draw_fx(l: Node2D) -> void:
	var w := TAU / LOOP
	# smoke: soft plum puffs, 3 s each
	for i in 6:
		var u := fmod(_t / (LOOP / 32.0) + i / 6.0, 1.0)
		var p := _fire + Vector2(sin(u * 5.0 + i) * 2.0 + u * 12.0, -22.0 - u * 58.0)
		var c := P.INK_SOFT; c.a = 0.32 * (1.0 - u) * minf(u * 6.0, 1.0)
		l.draw_circle(p.round(), 2.0 + u * 6.0, c)
	# sparks: each one's lifetime divides LOOP exactly
	for i in 22:
		var period := LOOP / float(36 + i * 3)
		var u := fmod(_t / period + i * 0.37, 1.0)
		var rise := 30.0 + float(i % 5) * 9.0
		var p := _fire + Vector2(float(i % 7) - 3.0 + sin(u * TAU + i) * 3.0 + u * float(i % 3 - 1) * 7.0, -8.0 - u * rise)
		var c: Color = P.FIRE[4] if u < 0.25 else (P.FIRE[3] if u < 0.55 else (P.FIRE[2] if u < 0.8 else P.FIRE[1]))
		c.a = 1.0 - maxf(u - 0.7, 0.0) / 0.3
		var sz := 2.0 if u < 0.2 and i % 3 == 0 else 1.0
		l.draw_rect(Rect2(p.floor(), Vector2(sz, sz)), c)
	# fireflies
	for f: Array in _flies:
		var x: float = f[0] + f[9] * sin(w * f[2] * _t + f[5]) + 3.0 * sin(w * f[3] * _t + f[6])
		var y: float = f[1] + 5.0 * sin(w * f[4] * _t + f[6])
		var g := clampf((0.5 + 0.5 * sin(w * f[7] * _t + f[8])) * 1.8 - 0.6, 0.0, 1.0)
		if g <= 0.02:
			continue
		var p := Vector2(floorf(x), floorf(y))
		var halo := P.LEAF[4]; halo.a = 0.28 * g
		l.draw_rect(Rect2(p + Vector2(-1, 0), Vector2(3, 1)), halo)
		l.draw_rect(Rect2(p + Vector2(0, -1), Vector2(1, 3)), halo)
		var core := P.FLOWER[0].lerp(P.LEAF[4], 0.3); core.a = g
		l.draw_rect(Rect2(p, Vector2.ONE), core)
	# z's from the sleeping sheep: 4 s each, two staggered
	for i in 2:
		var u := fmod(_t / (LOOP / 24.0) + i * 0.5, 1.0)
		var p := _sheep_pos + Vector2(-4.0 - u * 6.0 + sin(u * TAU) * 1.5, -20.0 - u * 14.0)
		var a := minf(u * 4.0, 1.0) * (1.0 - u)
		l.draw_texture(_tex["zed"], p.round(), Color(1, 1, 1, a))

# --- Standalone: screenshots + bench ----------------------------------------------------------------

func _parse_args() -> void:
	for a: String in OS.get_cmdline_user_args():
		if a.begins_with("--nc-shots="):
			_shot_dir = a.get_slice("=", 1)
		elif a.begins_with("--nc-bench="):
			_bench_s = float(a.get_slice("=", 1))

var _bench_t := 0.0
var _bench_frames := 0
var _bench_worst := 0.0

func _report_startup() -> void:
	await RenderingServer.frame_post_draw
	print("NIGHT_CAMP startup: first frame at %d ms since engine start; design _ready %.0f ms (%s); size %s; ui_scale %d" % [
		Time.get_ticks_msec(), build_ms, _ms_parts, str(size), ui_scale])
	if _shot_dir != "":
		_take_shots()

func _bench_tick(delta: float) -> void:
	_bench_t += delta
	if _bench_t < 2.0:
		return                                           # warm-up
	_bench_frames += 1
	_bench_worst = maxf(_bench_worst, delta)
	if _bench_t >= 2.0 + _bench_s:
		print("NIGHT_CAMP bench: %.0f fps avg over %.1f s, worst frame %.2f ms, size %s" % [
			_bench_frames / _bench_s, _bench_s, _bench_worst * 1000.0, str(size)])
		get_tree().quit()

func _take_shots() -> void:
	DirAccess.make_dir_recursive_absolute(_shot_dir)
	var tag := "%dx%d" % [int(size.x), int(size.y)]
	# a/b/c spread across the loop (an eye glint, the shooting star); loop0 and loopend are t = 0 and
	# t = LOOP unwrapped: identical images prove every motion is periodic (no seam at the wrap).
	var times := [["a", 8.5], ["b", 43.6], ["c", 72.0], ["loop0", 0.0], ["loopend", LOOP]]
	frozen = true
	for sh: Array in times:
		_t = sh[1]
		_update(true)
		await RenderingServer.frame_post_draw
		await RenderingServer.frame_post_draw
		var img := get_viewport().get_texture().get_image()
		img.save_png("%s/night_camp_%s_%s.png" % [_shot_dir, tag, sh[0]])
	# focus + hover look on the second plank
	buttons[1].grab_focus()
	_update(true)
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png("%s/night_camp_%s_focus.png" % [_shot_dir, tag])
	print("NIGHT_CAMP shots saved to ", _shot_dir)
	get_tree().quit()
