extends SceneTree
## Biome style sample: renders the 8 panels of game/art/recipes/biomes_sample.gd as one 1920x1080 sheet
## (4 x 2 panels, 470 x 528 each, 8 px INK gutters) through the REAL terrain shader, sprites, sway and the
## warm grade, each panel in its own SubViewport. Cloud: tools/cloud_biomes_sample.sh.
##   godot --path . --resolution 1920x1080 -s tools/biomes_sample_shots.gd --no-title -- --out=shots
## Shots: biomes_2x.png (default zoom), biomes_half.png (0.5x strategy zoom), biome_<id>_sprites.png (3x).
## Prints "BIOMES SAMPLE shots: N, errors: E" at the end (errors = script/engine errors + contract warnings).

const Hub = preload("res://game/art/recipes/biomes_sample.gd")
const Art = preload("res://game/art/art.gd")
const TM = preload("res://game/art/terrain_material.gd")
const Grade = preload("res://game/art/grade.gd")
const GameTheme = preload("res://ui/theme/game_theme.gd")
const P = preload("res://game/art/palette.gd")

const COLS := 4
const GUT := 8
const PW := 470
const PH := 528

class Errs extends Logger:
	var count := 0
	func _log_error(_f: String, file: String, line: int, code: String, why: String, _e: bool, kind: int,
			_bt: Array[ScriptBacktrace]) -> void:
		if kind == ERROR_TYPE_ERROR or kind == ERROR_TYPE_SCRIPT:
			count += 1
			print("BIOMES SAMPLE error: %s:%d: %s" % [file, line, why if why != "" else code])

var out := "shots"
var B
var main
var views: Array = []
var _errs := Errs.new()
var _warns := 0
var _shots := 0
var _t := 0.0
var _frames := 0
var _step := 0
var _sway: ShaderMaterial

func _initialize() -> void:
	OS.add_logger(_errs)
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
	DirAccess.make_dir_recursive_absolute(out)
	var t0 := Time.get_ticks_usec()
	B = Hub.build_set()
	main = Art.get_set()
	print("BIOMES SAMPLE build ms: %s, total %.0f" % [JSON.stringify(B.ms), (Time.get_ticks_usec() - t0) / 1000.0])
	_sway = ShaderMaterial.new()
	_sway.shader = load("res://game/art/sway.gdshader")
	_sway.set_shader_parameter("amp", 1.2)
	_sway.set_shader_parameter("height", 60.0)
	var ui := Control.new()
	ui.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	ui.theme = GameTheme.get_theme(2)
	root.add_child(ui)
	var bg := ColorRect.new()
	bg.color = P.INK
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	ui.add_child(bg)
	var ps := Hub.panels()
	print("BIOMES SAMPLE panels: %d (%s)" % [ps.size(), ", ".join(ps.map(func(p): return p["id"]))])
	for i in ps.size():
		var w := Hub.check(ps[i], B, main)
		_warns += w.size()
		for s in w:
			print("BIOMES SAMPLE warn: ", s)
		_panel(ui, ps[i], i)

func _panel(ui: Control, p: Dictionary, i: int) -> void:
	var pos := Vector2(GUT + (i % COLS) * (PW + GUT), GUT + (i / COLS) * (PH + GUT))
	var c := SubViewportContainer.new()
	c.stretch = true
	c.position = pos
	c.size = Vector2(PW, PH)
	ui.add_child(c)
	var vp := SubViewport.new()
	vp.size = Vector2i(PW, PH)
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	vp.snap_2d_transforms_to_pixel = true
	vp.canvas_item_default_texture_filter = Viewport.DEFAULT_CANVAS_ITEM_TEXTURE_FILTER_NEAREST
	c.add_child(vp)
	var world := Node2D.new()
	vp.add_child(world)
	var ids := {}
	for ch in p["grounds"]:
		ids[ch] = ids.size()
	var idrows: Array = []
	for r: String in p["map"]:
		var row: Array = []
		for k in Hub.MAP_W:
			row.append(ids.get(r[k] if k < r.length() else "", 0))
		idrows.append(row)
	var terrain := Sprite2D.new()
	terrain.texture = TM.id_texture(idrows)
	terrain.centered = false
	terrain.scale = Vector2(Hub.TILE, Hub.TILE)
	var tmat := _material(p, ids)
	terrain.material = tmat
	world.add_child(terrain)
	var shadows := Node2D.new()
	world.add_child(shadows)
	var objects := Node2D.new()
	objects.y_sort_enabled = true
	world.add_child(objects)
	var over := Node2D.new()
	world.add_child(over)
	for e: Array in p.get("objects", []):
		_place(e, shadows, objects, 1.0)
	for e: Array in p.get("over", []):
		_place([e[0], e[1], e[2], false, false], null, over, e[3] if e.size() > 3 else 1.0)
	var cam := Camera2D.new()
	cam.anchor_mode = Camera2D.ANCHOR_MODE_FIXED_TOP_LEFT
	vp.add_child(cam)
	var grade = Grade.new()
	vp.add_child(grade)
	grade.set_day_time(p.get("day", 0.45))
	# label plaque in the game's UI look (parchment note, dark pixel text)
	var plq := PanelContainer.new()
	plq.theme_type_variation = &"GameTooltip"
	plq.position = pos + Vector2(6, 6)
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override(&"separation", 0)
	plq.add_child(vb)
	var t1 := Label.new()
	t1.text = p.get("title", p["id"])
	vb.add_child(t1)
	var t2 := Label.new()
	t2.text = p.get("tag", "")
	var later: bool = String(p.get("tag", "")).begins_with("later")
	t2.add_theme_color_override(&"font_color", P.STALKER[2] if later else P.STAMINA[1].darkened(0.25))
	vb.add_child(t2)
	ui.add_child(plq)
	views.append({"p": p, "cam": cam, "tmat": tmat, "world": world, "grade": grade, "vp": vp})
	_zoom(views[-1], 2.0)

func _zoom(v: Dictionary, z: float) -> void:
	var cam: Camera2D = v["cam"]
	cam.zoom = Vector2(z, z)
	var half := Vector2(PW, PH) / (2.0 * z)
	cam.position = (Hub.FOCUS - half).round()
	(v["tmat"] as ShaderMaterial).set_shader_parameter("zoom", z)
	(v["world"] as Node2D).texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST if z >= 1.0 else CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS

## Terrain material for one panel: its own ground array (panel-local layers) + per-char look table.
func _material(p: Dictionary, ids: Dictionary) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = load("res://game/art/terrain.gdshader")
	var layers: Array = []
	var layer_of := PackedInt32Array()
	var prio := PackedFloat32Array()
	var spread := PackedFloat32Array()
	var wobble := PackedFloat32Array()
	var edge := PackedVector4Array()
	var g: Dictionary = p["grounds"]
	for ch in g:
		var e: Array = g[ch]
		if not layers.has(e[0]):
			layers.append(e[0])
		layer_of.append(layers.find(e[0]))
		prio.append(e[1]); spread.append(e[2]); wobble.append(e[3])
		var col: Color = e[4]
		edge.append(Vector4(col.r, col.g, col.b, 1.0))
	while layer_of.size() < 16:
		layer_of.append(0); prio.append(0.0); spread.append(0.0); wobble.append(0.0); edge.append(Vector4(0, 0, 0, 1))
	var cliff: String = p.get("cliff", "cliff")
	if not layers.has(cliff):
		layers.append(cliff)
	var imgs: Array[Image] = []
	var mirror := 0
	var nomirror: Array = p.get("nomirror", ["cliff", "farmland"])
	for li in layers.size():
		var gi: int = B.ground_layer(layers[li])
		var im: Image = (B.ground_images[maxi(gi, 0)] as Image).duplicate()
		im.generate_mipmaps()
		imgs.append(im)
		if not nomirror.has(layers[li]):
			mirror |= 1 << li
	var arr := Texture2DArray.new()
	arr.create_from_images(imgs)
	m.set_shader_parameter("ground", arr)
	m.set_shader_parameter("layer_of", layer_of)
	m.set_shader_parameter("prio", prio)
	m.set_shader_parameter("spread", spread)
	m.set_shader_parameter("wobble", wobble)
	m.set_shader_parameter("edge_col", edge)
	var kind_of := PackedInt32Array()   # the shader's kind per id (terrain_material: K_WATER 4, K_HIGH 5, else 0)
	kind_of.resize(64)
	if ids.has(p.get("water", "")):
		kind_of[ids[p["water"]]] = 4
	if ids.has(p.get("mountain", "")):
		kind_of[ids[p["mountain"]]] = 5
	TM.set_kinds(m, kind_of)
	m.set_shader_parameter("cliff_layer", layers.find(cliff))
	m.set_shader_parameter("mirror_mask", mirror)
	m.set_shader_parameter("zoom", 2.0)
	m.set_shader_parameter("foam_col", p.get("foam", P.FOAM))
	m.set_shader_parameter("shallow_col", p.get("shallow", P.WATER[3]))
	m.set_shader_parameter("shadow_col", P.SHADOW)
	m.set_shader_parameter("cliff_top_col", p.get("cliff_top", P.MOUNTAIN[4]))
	m.set_shader_parameter("ink", P.INK)
	return m

func _place(e: Array, shadows: Node2D, objects: Node2D, alpha: float) -> void:
	var name: String = e[0]
	var s = Hub.find(name, [B, main])
	if s == null:
		return
	var flip: bool = e.size() > 3 and e[3]
	var n: Node2D
	if s.anims.has(name):
		var a := AnimatedSprite2D.new()
		a.sprite_frames = s.sprite_frames({"a": name})
		a.centered = false
		a.offset = -Vector2(s.origin(name))
		a.play("a")
		a.frame = (int(e[1]) * 7 + int(e[2])) % maxi(a.sprite_frames.get_frame_count("a"), 1)
		n = a
	else:
		n = s.make_sprite(name)
	if flip:
		n.set("flip_h", true)
		n.set("offset", Vector2(-(s.size(name).x - s.origin(name).x), -s.origin(name).y))
	n.position = Vector2(e[1], e[2])
	if e.size() > 4 and e[4]:
		n.material = _sway
	if alpha < 0.999:
		n.modulate.a = alpha
	var on_shadow := name.begins_with("shadow/") or name.ends_with(".shadow")
	(shadows if on_shadow and shadows != null else objects).add_child(n)
	if not on_shadow and shadows != null and s.has(name + ".shadow"):
		_place([name + ".shadow", e[1], e[2], flip, false], shadows, objects, 1.0)

func _shot(file: String) -> void:
	var img: Image = root.get_texture().get_image()
	var path := out.path_join(file)
	img.save_png(path)
	_shots += 1
	print("BIOMES SAMPLE shot %s %s" % [path, img.get_size()])

func _process(d: float) -> bool:
	_t += d
	_frames += 1
	if _step == 0 and _t > 0.2:
		for v in views:
			var r: float = v["p"].get("rain", 0.0)
			if r > 0.0:
				v["grade"].mat.set_shader_parameter("rain", r)
		_step = 1; _t = 0.0; _frames = 0
	elif _step == 1 and _t > 2.0 and _frames > 30:
		_shot("biomes_2x.png")
		for v in views:
			_zoom(v, 0.5)
		_step = 2; _t = 0.0; _frames = 0
	elif _step == 2 and _t > 1.5 and _frames > 20:
		_shot("biomes_half.png")
		for v in views:
			var p: Dictionary = v["p"]
			if p["id"] != "temperate":
				var first: String = (p["grounds"] as Dictionary).values()[0][0]
				var sh: Image = Hub.sprite_sheet(B, p["id"], 3, first)
				sh.save_png(out.path_join("biome_%s_sprites.png" % p["id"]))
				_shots += 1
		print("BIOMES SAMPLE shots: %d, errors: %d" % [_shots, _errs.count + _warns])
		return true
	return false
