extends SceneTree
## Strange biomes (fungal, crystal, rust, salt, barren: game/art/recipes/biomes_alien_a.gd and _b.gd) proof sheets,
## rendered through the REAL terrain shader, sprites, sway and grade. Same pages as tools/biomes_variants_cold.gd,
## with the five biomes split over two region pages. Cloud: tools/cloud_biomes_variants_alien.sh.
##   godot --path . --resolution 1920x1080 -s tools/biomes_variants_alien.gd --no-title -- --out=shots [--only=salt]
## Shots (into --out): alien_regions0/1.png (temperate + up to three panels, 2x over 1x), alien_<b>_variants.png and
## _variants_2x.png, alien_<b>_panel.png, alien_<b>_grounds.png, alien_<b>_sprites.png, alien_<b>_variant_sprites.png.
## Prints "ALIEN VARIANTS shots: N, errors: E" at the end (errors = script/engine errors + panel contract warnings).

const Hub = preload("res://game/art/recipes/biomes_sample.gd")
const Kit = preload("res://game/art/recipes/strange_kit.gd")
const Terrain = preload("res://game/art/recipes/terrain.gd")
const CHANNELS := ["foliage", "ground", "water"]
const Art = preload("res://game/art/art.gd")
const ArtSet = preload("res://game/art/art_set.gd")
const TM = preload("res://game/art/terrain_material.gd")
const Grade = preload("res://game/art/grade.gd")
const GameTheme = preload("res://ui/theme/game_theme.gd")
const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")

const FILES := ["res://game/art/recipes/biomes_alien_a.gd", "res://game/art/recipes/biomes_alien_b.gd",
	"res://game/art/recipes/biomes_alien_c.gd", "res://game/art/recipes/biomes_alien_d.gd",
	"res://game/art/recipes/biomes_alien_e.gd", "res://game/art/recipes/biomes_alien_f.gd"]
const GUT := 8
const PAGE_W := 1920
const LABEL_H := 16

class Errs extends Logger:
	var count := 0
	func _log_error(_f: String, file: String, line: int, code: String, why: String, _e: bool, kind: int,
			_bt: Array[ScriptBacktrace]) -> void:
		if kind == ERROR_TYPE_ERROR or kind == ERROR_TYPE_SCRIPT:
			count += 1
			print("ALIEN VARIANTS error: %s:%d: %s" % [file, line, why if why != "" else code])

var out := "shots"
var only: Array = []          # biome ids; empty = all of W.BIOMES
var B                         # base cold set (temperate grounds + every cold biome), packed
var main                      # the game's own art set (temperate sprites)
var ui: Control
var pages: Array = []         # [{"kind": "window"|"vp", "file": String, "make": Callable}]
var cur := {}
var views: Array = []
var _errs := Errs.new()
var _warns := 0
var _shots := 0
var _t := 0.0
var _frames := 0
var _sway: ShaderMaterial
var recs := {}                # biome id -> its recipe script

func _build_set():
	var s = ArtSet.new()
	Terrain.build(s, Art.ART_SEED)
	for f: String in FILES:
		if ResourceLoader.exists(f):
			var t := Time.get_ticks_usec()
			load(f).build(s, Art.ART_SEED + 4242)
			s.ms[f.get_file().get_basename()] = (Time.get_ticks_usec() - t) / 1000.0
	s.pack()
	return s

func _panels() -> Array:
	var r: Array = []
	for f: String in FILES:
		if ResourceLoader.exists(f):
			r.append_array(load(f).panels())
	return r

func _initialize() -> void:
	for f: String in FILES:
		if ResourceLoader.exists(f):
			for k: String in load(f).BIOMES:
				recs[k] = load(f)
	OS.add_logger(_errs)
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
		elif a.begins_with("--only="):
			only = Array(a.substr(7).split(",", false))
	if only.is_empty():
		only = recs.keys()
	DirAccess.make_dir_recursive_absolute(out)
	var t0 := Time.get_ticks_usec()
	B = _build_set()
	main = Art.get_set()
	print("ALIEN VARIANTS build ms: %s, total %.0f" % [JSON.stringify(B.ms), (Time.get_ticks_usec() - t0) / 1000.0])
	_sway = ShaderMaterial.new()
	_sway.shader = load("res://game/art/sway.gdshader")
	_sway.set_shader_parameter("amp", 1.2)
	_sway.set_shader_parameter("height", 60.0)
	ui = Control.new()
	ui.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	ui.theme = GameTheme.get_theme(2)
	root.add_child(ui)
	var ps: Dictionary = {}
	for p: Dictionary in _panels():
		ps[p["id"]] = p
		var w := Hub.check(p, B, main)
		_warns += w.size()
		for s in w:
			print("ALIEN VARIANTS warn: ", s)
	for b: String in only:
		if not ps.has(b):
			_warns += 1
			print("ALIEN VARIANTS warn: no panel for biome '%s'" % b)
	print("ALIEN VARIANTS biomes: %s, panels: %s" % [", ".join(only), ", ".join(ps.keys())])
	var reg: Array = [Hub.temperate()]
	for b: String in only:
		if ps.has(b):
			reg.append(ps[b])
	for i in range(1, reg.size(), 3):
		pages.append({"kind": "window", "file": "alien_regions%d.png" % ((i - 1) / 3), "make": _regions_page.bind([reg[0]] + reg.slice(i, i + 3))})
	for b: String in only:
		if not ps.has(b):
			continue
		var combos := _combos(b)
		print("ALIEN VARIANTS %s combos: %s" % [b, JSON.stringify(combos)])
		var sets := {}
		for c: Dictionary in combos:
			sets[_key(c)] = _variant_set(b, c)
		pages.append({"kind": "window", "file": "alien_%s_variants.png" % b, "make": _variants_page.bind(b, ps[b], combos, sets, 1.0)})
		pages.append({"kind": "window", "file": "alien_%s_variants_2x.png" % b, "make": _variants_page.bind(b, ps[b], combos, sets, 2.0)})
		pages.append({"kind": "panel", "file": "alien_%s_panel.png" % b, "make": _whole_page.bind(ps[b])})
		pages.append({"kind": "vp", "file": "alien_%s_grounds.png" % b, "make": _grounds_page.bind(b)})
		pages.append({"kind": "vp", "file": "alien_%s_sprites.png" % b, "make": _sprites_page.bind(b)})
		pages.append({"kind": "vp", "file": "alien_%s_variant_sprites.png" % b, "make": _variant_sprites_page.bind(b, combos)})

# --- Variants ----------------------------------------------------------------------------------------

## v0, then each channel's variants alone, then mixes (same index in every channel) up to 10 panels.
func _combos(b: String) -> Array:
	var out_c: Array = [{"foliage": 0, "ground": 0, "water": 0}]
	for ch: String in CHANNELS:
		for v in range(1, recs[b].variant_count(b, ch)):
			var c := {"foliage": 0, "ground": 0, "water": 0}
			c[ch] = v
			out_c.append(c)
	var m := 1
	while out_c.size() < 10 and m < 4:
		var c := {}
		var any := false
		for ch: String in CHANNELS:
			var n: int = recs[b].variant_count(b, ch)
			c[ch] = m % maxi(n, 1)
			any = any or c[ch] != 0
		if any and not out_c.has(c):
			out_c.append(c)
		m += 1
	return out_c.slice(0, 10)

func _key(c: Dictionary) -> String:
	return "%d%d%d" % [c["foliage"], c["ground"], c["water"]]

func _combo_title(b: String, c: Dictionary) -> String:
	var parts: Array = []
	for ch: String in CHANNELS:
		parts.append("%s%d %s" % [ch.substr(0, 1), c[ch], recs[b].variant_name(b, ch, c[ch])])
	return " / ".join(parts)

## A copy of B with every image / ground owned by biome `b` recoloured through the curated variant map.
func _variant_set(b: String, c: Dictionary):
	var map: Dictionary = recs[b].variant_map(b, c)
	if _key(c) == "000":
		return B
	var v = ArtSet.new()
	for n: String in B.images:
		v.images[n] = Kit.recolour(B.images[n], map) if recs[b].owns(b, n) else B.images[n]
	v.origins = B.origins.duplicate()
	v.anims = B.anims.duplicate(true)
	v.windows = B.windows.duplicate(true)
	v.ground_names = B.ground_names.duplicate()
	for i in B.ground_images.size():
		var gn: String = B.ground_names[i]
		v.ground_images.append(Kit.recolour(B.ground_images[i], map) if recs[b].owns(b, "ground/" + gn) else B.ground_images[i])
	v.pack()
	v.set_meta("map", map)
	return v

func _remap(col: Color, map: Dictionary) -> Color:
	var k: int = Kit.rgb24(col)
	if map.has(k):
		var r: Color = map[k]
		return Color(r.r, r.g, r.b, col.a)
	return col

## The panel with its edge / shallow / foam / cliff-top colours remapped like the art.
func _panel_for(p: Dictionary, map: Dictionary) -> Dictionary:
	if map.is_empty():
		return p
	var q: Dictionary = p.duplicate(true)
	var g: Dictionary = q["grounds"]
	for ch in g:
		var e: Array = g[ch]
		e[4] = _remap(e[4], map)
	for k in ["shallow", "foam", "cliff_top"]:
		if q.has(k):
			q[k] = _remap(q[k], map)
	return q

# --- Window pages (real shader panels) --------------------------------------------------------------------

func _bg() -> void:
	var bg := ColorRect.new()
	bg.color = P.INK
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	ui.add_child(bg)

func _regions_page(reg: Array) -> void:
	_bg()
	var pw := 470
	var ph := 528
	for i in reg.size():
		for row in 2:
			var pos := Vector2(GUT + i * (pw + GUT), GUT + row * (ph + GUT))
			var p: Dictionary = reg[i]
			_panel(p, B, pos, Vector2i(pw, ph), 2.0 if row == 0 else 1.0,
				p.get("title", p["id"]), ("2x  " if row == 0 else "1x  ") + String(p.get("tag", "")))

func _variants_page(b: String, p: Dictionary, combos: Array, sets: Dictionary, z: float) -> void:
	_bg()
	var pw := 372
	var ph := 528
	for i in combos.size():
		var c: Dictionary = combos[i]
		var s = sets[_key(c)]
		var map: Dictionary = s.get_meta("map", {}) if s != B else {}
		var pos := Vector2(GUT + (i % 5) * (pw + GUT), GUT + (i / 5) * (ph + GUT))
		_panel(_panel_for(p, map), s, pos, Vector2i(pw, ph), z, "%s  %dx" % [p.get("title", b), int(z)], _combo_title(b, c))

func _panel(p: Dictionary, s, pos: Vector2, sz: Vector2i, z: float, t1s: String, t2s: String,
		focus: Vector2 = Hub.FOCUS) -> SubViewport:
	var c := SubViewportContainer.new()
	c.stretch = true
	c.position = pos
	c.size = Vector2(sz)
	ui.add_child(c)
	var vp := SubViewport.new()
	vp.size = sz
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
	var tmat := _material(p, ids, s)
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
		_place(e, s, shadows, objects, 1.0)
	for e: Array in p.get("over", []):
		_place([e[0], e[1], e[2], false, false], s, null, over, e[3] if e.size() > 3 else 1.0)
	var cam := Camera2D.new()
	cam.anchor_mode = Camera2D.ANCHOR_MODE_FIXED_TOP_LEFT
	vp.add_child(cam)
	var grade = Grade.new()
	vp.add_child(grade)
	grade.set_day_time(p.get("day", 0.45))
	var plq := PanelContainer.new()
	plq.theme_type_variation = &"GameTooltip"
	plq.position = pos + Vector2(6, 6)
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override(&"separation", 0)
	plq.add_child(vb)
	var t1 := Label.new()
	t1.text = t1s
	vb.add_child(t1)
	var t2 := Label.new()
	t2.text = t2s
	t2.add_theme_color_override(&"font_color", P.STAMINA[1].darkened(0.25))
	vb.add_child(t2)
	ui.add_child(plq)
	var v := {"p": p, "cam": cam, "tmat": tmat, "world": world, "grade": grade, "size": sz}
	views.append(v)
	cam.zoom = Vector2(z, z)
	var half := Vector2(sz) / (2.0 * z)
	cam.position = (focus - half).round()
	tmat.set_shader_parameter("zoom", z)
	world.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	return vp

## The whole MAP_W x MAP_H panel at 1x (1024 x 1152), so nothing placed outside the framed views goes unseen.
func _whole_page(p: Dictionary) -> SubViewport:
	var sz := Vector2i(Hub.MAP_W * Hub.TILE, Hub.MAP_H * Hub.TILE)
	return _panel(p, B, Vector2.ZERO, sz, 1.0, String(p.get("title", p["id"])), "whole panel  1x", Vector2(sz) / 2.0)

## Terrain material for one panel (copy of tools/biomes_sample_shots.gd _material, set passed in).
func _material(p: Dictionary, ids: Dictionary, s) -> ShaderMaterial:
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
		var gi: int = s.ground_layer(layers[li])
		if gi < 0 and layers[li] != cliff:
			_warns += 1
			print("ALIEN VARIANTS warn: panel %s ground '%s' missing" % [p["id"], layers[li]])
		var im: Image = (s.ground_images[maxi(gi, 0)] as Image).duplicate()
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
	TM.set_kinds(m, kind_of)                # the water / high-ground bit masks
	m.set_shader_parameter("cliff_layer", layers.find(cliff))
	m.set_shader_parameter("cliff_cells", p.get("cliff_cells", 0))   # cliff sheet pieces (0 = classic cliff)
	m.set_shader_parameter("mirror_mask", mirror)
	m.set_shader_parameter("zoom", 2.0)
	m.set_shader_parameter("foam_col", p.get("foam", P.FOAM))
	m.set_shader_parameter("shallow_col", p.get("shallow", P.WATER[3]))
	m.set_shader_parameter("shadow_col", P.SHADOW)
	m.set_shader_parameter("cliff_top_col", p.get("cliff_top", P.MOUNTAIN[4]))
	m.set_shader_parameter("ink", P.INK)
	return m

func _place(e: Array, s, shadows: Node2D, objects: Node2D, alpha: float) -> void:
	var name: String = e[0]
	var src = Hub.find(name, [s, main])
	if src == null:
		return
	var flip: bool = e.size() > 3 and e[3]
	var n: Node2D
	if src.anims.has(name):
		var a := AnimatedSprite2D.new()
		a.sprite_frames = src.sprite_frames({"a": name})
		a.centered = false
		a.offset = -Vector2(src.origin(name))
		a.play("a")
		a.frame = (int(e[1]) * 7 + int(e[2])) % maxi(a.sprite_frames.get_frame_count("a"), 1)
		n = a
	else:
		n = src.make_sprite(name)
	if flip:
		n.set("flip_h", true)
		n.set("offset", Vector2(-(src.size(name).x - src.origin(name).x), -src.origin(name).y))
	n.position = Vector2(e[1], e[2])
	if e.size() > 4 and e[4]:
		n.material = _sway
	if alpha < 0.999:
		n.modulate.a = alpha
	var on_shadow := name.begins_with("shadow/") or name.ends_with(".shadow")
	(shadows if on_shadow and shadows != null else objects).add_child(n)
	if not on_shadow and shadows != null and src.has(name + ".shadow"):
		_place([name + ".shadow", e[1], e[2], flip, false], s, shadows, objects, 1.0)

# --- Labelled grid pages (own SubViewport, any height) ---------------------------------------------------

## Shelf-flows [label, Image] cells into a PAGE_W-wide SubViewport with a label above each cell.
func _grid(items: Array, bg: Color = P.INK) -> SubViewport:
	var x := GUT
	var y := GUT
	var row_h := 0
	var cells: Array = []
	for it: Array in items:
		var im: Image = it[1]
		var w := maxi(im.get_width(), 72)
		if x + w + GUT > PAGE_W and x > GUT:
			x = GUT; y += row_h + GUT; row_h = 0
		cells.append([it[0], im, Vector2(x, y)])
		x += w + GUT
		row_h = maxi(row_h, im.get_height() + LABEL_H)
	var vp := SubViewport.new()
	vp.size = Vector2i(PAGE_W, mini(y + row_h + GUT, 16000))
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	vp.transparent_bg = false
	vp.canvas_item_default_texture_filter = Viewport.DEFAULT_CANVAS_ITEM_TEXTURE_FILTER_NEAREST
	var c := Control.new()
	c.size = Vector2(vp.size)
	vp.add_child(c)
	var r := ColorRect.new()
	r.color = bg
	r.size = Vector2(vp.size)
	c.add_child(r)
	for cell: Array in cells:
		var l := Label.new()
		l.text = cell[0]
		l.position = cell[2]
		l.add_theme_font_size_override(&"font_size", 11)
		l.add_theme_color_override(&"font_color", P.WHITE)
		c.add_child(l)
		var tr := TextureRect.new()
		tr.texture = ImageTexture.create_from_image(cell[1])
		tr.position = cell[2] + Vector2(0, LABEL_H)
		tr.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		c.add_child(tr)
	root.add_child(vp)
	return vp

func _tiled(g: Image, k: int, n: int = 2) -> Image:
	var tile := Px.scaled(g, k) if k > 1 else g
	var im := Px.img(tile.get_width() * n, tile.get_height() * n)
	for j in n:
		for i in n:
			im.blit_rect(tile, Rect2i(Vector2i.ZERO, tile.get_size()), Vector2i(i, j) * tile.get_size())
	return im

func _ground_cell(g: Image) -> Image:
	var a := _tiled(g, 1)
	var b2 := _tiled(g, 2)
	var im := Px.img(a.get_width() + GUT + b2.get_width(), b2.get_height())
	im.fill(P.INK)
	im.blit_rect(a, Rect2i(Vector2i.ZERO, a.get_size()), Vector2i.ZERO)
	im.blit_rect(b2, Rect2i(Vector2i.ZERO, b2.get_size()), Vector2i(a.get_width() + GUT, 0))
	return im

func _grounds_page(b: String) -> SubViewport:
	var items: Array = []
	for gn: String in ["grass", "dirt", "sand", "forest"]:
		var li: int = B.ground_layer(gn)
		if li >= 0:
			items.append(["temperate " + gn + "  (1x | 2x)", _ground_cell(B.ground_images[li])])
	for i in B.ground_names.size():
		var gn: String = B.ground_names[i]
		if recs[b].owns(b, "ground/" + gn):
			items.append([gn + "  (1x | 2x)", _ground_cell(B.ground_images[i])])
	return _grid(items)

func _owned(b: String, frames_too: bool) -> Array:
	var names: Array = []
	for n: String in B.images:
		if n.begins_with("bio/%s/" % b) and not n.ends_with(".shadow") and (frames_too or not n.contains("#")):
			names.append(n)
	names.sort()
	return names

func _first_ground(b: String) -> Image:
	for i in B.ground_names.size():
		if recs[b].owns(b, "ground/" + B.ground_names[i]):
			return B.ground_images[i]
	return null

func _on_ground(im: Image, g: Image, k: int) -> Image:
	var s := Px.scaled(im, k) if k > 1 else im
	var out_i := Px.img(s.get_width() + 2 * k, s.get_height() + 2 * k)
	for y in out_i.get_height():
		for x in out_i.get_width():
			out_i.set_pixel(x, y, g.get_pixel((x / k) % 64, (y / k) % 64) if g != null else Color("#6c6478"))
	Px.paste(out_i, s, k, k)
	return out_i

func _sprites_page(b: String) -> SubViewport:
	var g := _first_ground(b)
	var items: Array = []
	for n: String in _owned(b, true):
		items.append([n.trim_prefix("bio/%s/" % b), _on_ground(B.images[n], g, 2)])
	return _grid(items)

func _variant_sprites_page(b: String, combos: Array) -> SubViewport:
	var items: Array = []
	var names := _owned(b, false)
	for c: Dictionary in combos:
		var map: Dictionary = recs[b].variant_map(b, c)
		var frames: Array = []
		for i in B.ground_names.size():
			if recs[b].owns(b, "ground/" + B.ground_names[i]):
				frames.append(Kit.recolour(B.ground_images[i], map))
		for n: String in names:
			frames.append(Kit.recolour(B.images[n], map))
		items.append([_combo_title(b, c), _flow(frames, PAGE_W - 2 * GUT, P.INK_SOFT)])
	return _grid(items)

## Shelf-flows frames (1x, 2 px apart, bottoms aligned per shelf) into one image `width` wide.
func _flow(frames: Array, width: int, bg: Color) -> Image:
	var shelves: Array = [[]]
	var x := 2
	for f: Image in frames:
		if x + f.get_width() + 2 > width and x > 2:
			shelves.append([]); x = 2
		shelves[-1].append(f)
		x += f.get_width() + 2
	var h := 2
	var hs: Array = []
	for sh: Array in shelves:
		var m := 0
		for f: Image in sh:
			m = maxi(m, f.get_height())
		hs.append(m)
		h += m + 2
	var im := Px.img(width, h)
	im.fill(bg)
	var y := 2
	for si in shelves.size():
		x = 2
		for f: Image in shelves[si]:
			Px.paste(im, f, x, y + hs[si] - f.get_height())
			x += f.get_width() + 2
		y += hs[si] + 2
	return im

# --- Driver -----------------------------------------------------------------------------------------------

func _save(img: Image, file: String) -> void:
	var path := out.path_join(file)
	img.save_png(path)
	_shots += 1
	print("ALIEN VARIANTS shot %s %s" % [path, img.get_size()])

func _clear() -> void:
	for ch in ui.get_children():
		ch.queue_free()
	views.clear()
	if cur.has("vp"):
		(cur["vp"] as Node).queue_free()
	cur = {}

func _process(d: float) -> bool:
	_t += d
	_frames += 1
	if cur.is_empty():
		if pages.is_empty():
			print("ALIEN VARIANTS shots: %d, errors: %d" % [_shots, _errs.count + _warns])
			return true
		cur = pages.pop_front()
		var made = (cur["make"] as Callable).call()
		if made is SubViewport:
			cur["vp"] = made
		cur["rained"] = false
		_t = 0.0; _frames = 0
		return false
	if not cur["rained"] and _frames > 3:
		for v in views:
			var r: float = v["p"].get("rain", 0.0)
			if r > 0.0:
				v["grade"].mat.set_shader_parameter("rain", r)
		cur["rained"] = true
	var wait := 0.3 if cur["kind"] == "vp" else 1.6
	if _t > wait and _frames > 12:
		if cur["kind"] == "window":
			_save(root.get_texture().get_image(), cur["file"])
		else:
			_save((cur["vp"] as SubViewport).get_texture().get_image(), cur["file"])
		_clear()
	return false
