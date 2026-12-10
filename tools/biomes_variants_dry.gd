extends SceneTree
## DRY BIOME SHEETS (lane bio-art-dry-tools): review sheets for game/art/recipes/biomes_dry.gd (savanna,
## desert, badlands). Cloud: tools/cloud_biomes_variants_dry.sh (its header line is the cloudtest command).
##   godot --path . --resolution 1280x720 --rendering-driver opengl3 -s tools/biomes_variants_dry.gd --no-title
##       -- --out=shots [--biomes=savanna,desert,badlands]      (no --biomes = all three)
## Writes <out>/dry_<biome>_<sheet>.png and prints "DRYSHOTS <file> <w>x<h>" per file, then "DRYSHOTS errors: N"
## (N = every engine / script error + panel contract warnings + failed saves). "DRYNAMES <file> <i> <name>" lines
## map each cell / row to its ArtSet name (sorted order). Sheets:
##   grounds   every ground tiled 2x2 at 1x, with temperate grass / sand / water strips, then the same at 2x
##   sprites   every still sprite on the biome's OPEN ground with its shadow: 1x grid, then a 3x grid
##   anims     every anim, one row each, all frames: 1x rows, then 3x rows
##   variants  one row per channel x variant (row 0 = the approved look): every ground tile + the first sprite
##             of each flora / rock family, recoloured; the whole sheet at 2x
##   panel     the biome's panels() entry through the real terrain shader: the whole map at 1x | a 2x crop
##   side      the biome's grounds at 1x in a patchwork with temperate grounds (the "does it look foreign" check)
## Only the panel needs the GPU; everything else is CPU Image work done in _initialize.

const D = preload("res://game/art/recipes/biomes_dry.gd")
const Hub = preload("res://game/art/recipes/biomes_sample.gd")
const ArtSet = preload("res://game/art/art_set.gd")
const Art = preload("res://game/art/art.gd")
const TM = preload("res://game/art/terrain_material.gd")
const Grade = preload("res://game/art/grade.gd")
const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")

const SEED_OFF := 4242            # Hub.build_set's biome seed = Art.ART_SEED + 4242
const BG := Color("#2b2633")       # sheet background (neutral dark violet, not part of any ramp)
const PAD := 6
const M := 6                       # ground margin around a sprite in its cell
const TEMPERATE := ["grass", "sand", "water"]
const SIDE_TEMPERATE := ["grass", "sand", "water", "forest", "rock"]
const SIDE_W := 24                 # side sheet size in 32 px tiles
const SIDE_H := 14
const FULL := Vector2i(1024, 1152) # the whole panel map at 1x (Hub.MAP_W x Hub.MAP_H tiles)
const CROP := Vector2i(640, 704)   # the 2x crop viewport (320 x 352 world px around Hub.FOCUS)

class Errs extends Logger:
	var count := 0
	func _log_error(_f: String, file: String, line: int, code: String, why: String, _e: bool, kind: int,
			_bt: Array[ScriptBacktrace]) -> void:
		if kind == ERROR_TYPE_ERROR or kind == ERROR_TYPE_SCRIPT:
			count += 1
			print("DRYSHOTS error: %s:%d: %s" % [file, line, why if why != "" else code])

var out := "shots"
var keys: Array = []
var B
var main
var views: Array = []             # [{"key", "full": SubViewport, "crop": SubViewport}]
var _errs := Errs.new()
var _warns := 0
var _t := 0.0
var _frames := 0
var _sway: ShaderMaterial

func _initialize() -> void:
	OS.add_logger(_errs)
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
		elif a.begins_with("--biomes="):
			for k in a.substr(9).split(",", false):
				keys.append(k.strip_edges())
	if keys.is_empty():
		keys = D.BIOMES.duplicate()
	for k in keys:
		if not D.BIOMES.has(k):
			push_error("biomes_variants_dry: unknown biome '%s' (want %s)" % [k, D.BIOMES])
	keys = keys.filter(func(k): return D.BIOMES.has(k))
	DirAccess.make_dir_recursive_absolute(out)
	var t0 := Time.get_ticks_msec()
	B = Hub.build_set([D.PATH], true)
	print("DRYSHOTS build ms: %d, biomes: %s" % [Time.get_ticks_msec() - t0, ", ".join(keys)])
	for key: String in keys:
		_save(key, "grounds", _grounds_sheet(key))
		_save(key, "sprites", _sprites_sheet(key))
		_save(key, "anims", _anims_sheet(key))
		_save(key, "side", _side_sheet(key))
		_save(key, "variants", _variants_sheet(key))
	_panels()

# --- Helpers -----------------------------------------------------------------------------------------

func _save(key: String, sheet: String, im: Image) -> void:
	var path := out.path_join("dry_%s_%s.png" % [key, sheet])
	if im == null:
		print("DRYSHOTS skip %s (nothing to draw yet)" % path)
		return
	var e := im.save_png(path)
	if e != OK:
		_warns += 1
		print("DRYSHOTS error: save %s failed (%d)" % [path, e])
		return
	print("DRYSHOTS %s %dx%d" % [path, im.get_width(), im.get_height()])

func _names(file: String, names: Array) -> void:
	for i in names.size():
		print("DRYNAMES %s %d %s" % [file, i, names[i]])

static func _rgba(im: Image) -> Image:
	if im.get_format() == Image.FORMAT_RGBA8:
		return im
	var c := im.duplicate() as Image
	c.convert(Image.FORMAT_RGBA8)
	return c

static func _blank(w: int, h: int, c: Color = BG) -> Image:
	var im := Image.create(maxi(w, 1), maxi(h, 1), false, Image.FORMAT_RGBA8)
	im.fill(c)
	return im

## A w x h image tiled with ground layer `layer` of set `s` (world-aligned from 0, 0).
static func _tiled(s, layer: String, w: int, h: int) -> Image:
	var im := _blank(w, h)
	var li: int = s.ground_layer(layer)
	if li < 0:
		return im
	var g := _rgba(s.ground_images[li])
	for y in range(0, h, g.get_height()):
		for x in range(0, w, g.get_width()):
			im.blit_rect(g, Rect2i(Vector2i.ZERO, g.get_size()), Vector2i(x, y))
	return im

## Images left to right (top-aligned), PAD apart, on BG.
static func _hstack(ims: Array, pad: int = PAD) -> Image:
	var w := pad
	var h := 0
	for im: Image in ims:
		w += im.get_width() + pad
		h = maxi(h, im.get_height())
	var o := _blank(w, h + 2 * pad)
	var x := pad
	for im: Image in ims:
		o.blit_rect(_rgba(im), Rect2i(Vector2i.ZERO, im.get_size()), Vector2i(x, pad))
		x += im.get_width() + pad
	return o

## Images top to bottom (left-aligned), PAD apart, on BG.
static func _vstack(ims: Array, pad: int = PAD) -> Image:
	var w := 0
	var h := pad
	for im: Image in ims:
		w = maxi(w, im.get_width())
		h += im.get_height() + pad
	var o := _blank(w + 2 * pad, h)
	var y := pad
	for im: Image in ims:
		o.blit_rect(_rgba(im), Rect2i(Vector2i.ZERO, im.get_size()), Vector2i(pad, y))
		y += im.get_height() + pad
	return o

## Ground layers of a biome, sorted.
func _grounds_of(s, key: String) -> Array:
	var out_n: Array = []
	for n: String in s.ground_names:
		if n.begins_with(key + "_"):
			out_n.append(n)
	out_n.sort()
	return out_n

## The biome's OPEN ground (grounds(b)[0]); before migration, the first ground it adds.
func _open(s, key: String) -> String:
	var g := D.grounds(D.id_of(key))
	if g.has(0):
		return g[0][0]
	for n: String in s.ground_names:
		if n.begins_with(key + "_"):
			return n
	return "grass"

## Still sprites of a biome (no anim frames, no shadows), sorted.
func _stills(s, key: String) -> Array:
	var o: Array = []
	for n: String in s.images:
		if n.begins_with("bio/%s/" % key) and not n.contains("#") and not n.ends_with(".shadow"):
			o.append(n)
	o.sort()
	return o

func _anims(s, key: String) -> Array:
	var o: Array = []
	for n: String in s.anims:
		if n.begins_with("bio/%s/" % key):
			o.append(n)
	o.sort()
	return o

## [left, up, right, down] extents around the origin over images `ims` (each [Image, origin]).
static func _extents(ims: Array) -> Array:
	var e := [0, 0, 0, 0]
	for p: Array in ims:
		var im: Image = p[0]
		var o: Vector2i = p[1]
		e[0] = maxi(e[0], o.x); e[1] = maxi(e[1], o.y)
		e[2] = maxi(e[2], im.get_width() - o.x); e[3] = maxi(e[3], im.get_height() - o.y)
	return e

## [Image, origin] of a sprite name (and of its shadow, if any) in set s.
static func _with_shadow(s, name: String, key_img: String) -> Array:
	var o: Array = [[s.images[key_img], s.origins[key_img]]]
	if s.images.has(name + ".shadow"):
		o.append([s.images[name + ".shadow"], s.origins[name + ".shadow"]])
	return o

## One cell: the ground, then the shadow (if any), then the sprite, foot at (M + e[0], M + e[1]).
static func _cell(s, ground: Image, e: Array, name: String, key_img: String) -> Image:
	var c := ground.get_region(Rect2i(0, 0, e[0] + e[2] + 2 * M, e[1] + e[3] + 2 * M))
	var foot := Vector2i(M + e[0], M + e[1])
	if s.images.has(name + ".shadow"):
		var sh := _rgba(s.images[name + ".shadow"])
		Px.paste(c, sh, foot.x - s.origins[name + ".shadow"].x, foot.y - s.origins[name + ".shadow"].y)
	var im := _rgba(s.images[key_img])
	Px.paste(c, im, foot.x - s.origins[key_img].x, foot.y - s.origins[key_img].y)
	return c

## Cells in a grid, `cols` per row (Px.sheet keeps a uniform pitch).
static func _grid(cells: Array, cols: int, pad: int) -> Image:
	return Px.sheet(cells, maxi(cols, 1), pad, BG)

# --- Sheets ------------------------------------------------------------------------------------------

func _grounds_sheet(key: String) -> Image:
	var names := _grounds_of(B, key)
	if names.is_empty():
		return null
	_names("dry_%s_grounds.png" % key, names)
	var rows: Array = []
	for n: String in names:
		var blk := _tiled(B, n, 128 + 64 * TEMPERATE.size(), 128)
		for i in TEMPERATE.size():
			var t := _tiled(B, TEMPERATE[i], 64, 128)
			blk.blit_rect(t, Rect2i(0, 0, 64, 128), Vector2i(128 + 64 * i, 0))
		rows.append(_hstack([blk, Px.scaled(blk, 2)], 12))
	return _vstack(rows, 4)

func _sprites_sheet(key: String) -> Image:
	var names := _stills(B, key)
	if names.is_empty():
		return null
	_names("dry_%s_sprites.png" % key, names)
	var all: Array = []
	for n: String in names:
		all.append_array(_with_shadow(B, n, n))
	var e := _extents(all)
	var ground := _tiled(B, _open(B, key), e[0] + e[2] + 2 * M, e[1] + e[3] + 2 * M)
	var cells: Array = []
	var big: Array = []
	for n: String in names:
		var c := _cell(B, ground, e, n, n)
		cells.append(c)
		big.append(Px.scaled(c, 3))
	var cw: int = (cells[0] as Image).get_width()
	return _vstack([_grid(cells, clampi(1200 / (cw + PAD), 1, 12), PAD),
		_grid(big, clampi(1800 / (cw * 3 + PAD * 3), 1, 8), PAD * 3)], 12)

func _anims_sheet(key: String) -> Image:
	var names := _anims(B, key)
	if names.is_empty():
		return null
	var labels: Array = []
	var small: Array = []
	var large: Array = []
	for n: String in names:
		var fr: PackedStringArray = B.anims[n]["frames"]
		labels.append("%s (%d frames, %s fps)" % [n, fr.size(), B.anims[n]["fps"]])
		var all: Array = []
		for f: String in fr:
			all.append_array(_with_shadow(B, n, f))
		var e := _extents(all)
		var ground := _tiled(B, _open(B, key), e[0] + e[2] + 2 * M, e[1] + e[3] + 2 * M)
		var cells: Array = []
		var big: Array = []
		for f: String in fr:
			var c := _cell(B, ground, e, n, f)
			cells.append(c)
			big.append(Px.scaled(c, 3))
		small.append(_hstack(cells, 2))
		large.append(_hstack(big, 6))
	_names("dry_%s_anims.png" % key, labels)
	return _vstack([_vstack(small, 2), _vstack(large, 6)], 12)

## A patchwork of the biome's grounds and temperate grounds (Voronoi cells over 32 px tiles, hard edges).
func _side_sheet(key: String) -> Image:
	var names := _grounds_of(B, key)
	if names.is_empty():
		return null
	var cells: Array = []
	var n := 22
	for i in n:
		var c := Vector2(Px.rand01(i, 1, 77) * SIDE_W, Px.rand01(i, 2, 77) * SIDE_H)
		var layer: String = names[(i / 2) % names.size()] if i % 2 == 0 else SIDE_TEMPERATE[(i / 2) % SIDE_TEMPERATE.size()]
		cells.append([c, layer])
	var im := _blank(SIDE_W * 32, SIDE_H * 32)
	var used := {}
	for ty in SIDE_H:
		for tx in SIDE_W:
			var p := Vector2(tx + 0.5, ty + 0.5)
			var best := 0
			for i in cells.size():
				if p.distance_squared_to(cells[i][0]) < p.distance_squared_to(cells[best][0]):
					best = i
			var layer: String = cells[best][1]
			used[layer] = true
			var li: int = B.ground_layer(layer)
			if li < 0:
				continue
			var g := _rgba(B.ground_images[li])
			im.blit_rect(g, Rect2i((tx * 32) % g.get_width(), (ty * 32) % g.get_height(), 32, 32), Vector2i(tx * 32, ty * 32))
	var u: Array = used.keys()
	u.sort()
	_names("dry_%s_side.png" % key, u)
	return im

## The "main flora / rock" sprites for the variants sheet: the first still of each family (bio/<k>/<family>/<n>).
func _families(s, key: String) -> Array:
	var seen := {}
	var o: Array = []
	for n: String in _stills(s, key):
		var fam := n
		var last := n.get_slice("/", n.get_slice_count("/") - 1)
		if last.is_valid_int():
			fam = n.substr(0, n.length() - last.length() - 1)
		if not seen.has(fam):
			seen[fam] = true
			o.append(n)
	return o

func _variants_sheet(key: String) -> Image:
	var table: Dictionary = D.variant_table().get(key, {})
	var rows_def: Array = [["base (every channel 0)", {}]]
	var chs: Array = []
	for ch: String in D.CHANNEL_NAMES:
		if table.has(ch):
			chs.append(ch)
	for ch: String in table:
		if not chs.has(ch):
			chs.append(ch)
	for ch: String in chs:
		var vs: Array = table[ch]
		for i in range(1, vs.size()):
			rows_def.append(["%s/%d %s" % [ch, i, (vs[i] as Dictionary).get("_name", "")], {ch: i}])
	var labels: Array = []
	var rows: Array = []
	var e: Array = []
	var fams: Array = []
	for r: Array in rows_def:
		var s = ArtSet.new()
		D._build_key(s, Art.ART_SEED + SEED_OFF, key, D.variant_map(key, {key: r[1]}))
		var gn := _grounds_of(s, key)
		if gn.is_empty() and s.images.is_empty():
			return null
		if fams.is_empty():
			fams = _families(s, key)
			var all: Array = []
			for n: String in fams:
				all.append_array(_with_shadow(s, n, n))
			e = _extents(all)
		labels.append(r[0])
		var parts: Array = []
		for g: String in gn:
			parts.append(_tiled(s, g, 64, 64))
		if not fams.is_empty():
			var ground := _tiled(s, _open(s, key), e[0] + e[2] + 2 * M, e[1] + e[3] + 2 * M)
			for n: String in fams:
				if s.images.has(n):
					parts.append(_cell(s, ground, e, n, n))
		rows.append(_hstack(parts, 2))
	_names("dry_%s_variants.png" % key, labels)
	print("DRYNAMES dry_%s_variants.png columns: grounds %s then sprites %s" % [key, _grounds_of(B, key), fams])
	return Px.scaled(_vstack(rows, 3), 2)

# --- Panel (real terrain shader, copied from tools/biomes_sample_shots.gd) ---------------------------

func _panels() -> void:
	var want: Array = []
	for p: Dictionary in D.panels():
		if keys.has(p.get("id", "")):
			want.append(p)
	for key: String in keys:
		if not want.any(func(p): return p["id"] == key):
			print("DRYSHOTS skip %s (no panel yet)" % out.path_join("dry_%s_panel.png" % key))
	if want.is_empty():
		return
	main = Art.get_set()
	_sway = ShaderMaterial.new()
	_sway.shader = load("res://game/art/sway.gdshader")
	_sway.set_shader_parameter("amp", 1.2)
	_sway.set_shader_parameter("height", 60.0)
	for p: Dictionary in want:
		for w in Hub.check(p, B, main):
			_warns += 1
			print("DRYSHOTS warn: ", w)
		var full := _view(p, FULL, 1.0, Vector2(FULL) / 2.0)
		var crop := _view(p, CROP, 2.0, Hub.FOCUS)
		views.append({"key": p["id"], "full": full, "crop": crop})

func _view(p: Dictionary, size: Vector2i, z: float, centre: Vector2) -> SubViewport:
	var vp := SubViewport.new()
	vp.size = size
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	vp.snap_2d_transforms_to_pixel = true
	vp.canvas_item_default_texture_filter = Viewport.DEFAULT_CANVAS_ITEM_TEXTURE_FILTER_NEAREST
	root.add_child(vp)
	var world := Node2D.new()
	world.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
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
	var tmat := _material(p, ids, z)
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
	cam.zoom = Vector2(z, z)
	cam.position = (centre - Vector2(size) / (2.0 * z)).round()
	vp.add_child(cam)
	var grade = Grade.new()
	vp.add_child(grade)
	grade.set_day_time(p.get("day", 0.45))
	var r: float = p.get("rain", 0.0)
	if r > 0.0:
		grade.mat.set_shader_parameter("rain", r)
	return vp

func _material(p: Dictionary, ids: Dictionary, z: float) -> ShaderMaterial:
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
	TM.set_kinds(m, kind_of)                # kind_of + the water / high-ground bit masks
	m.set_shader_parameter("cliff_cells", p.get("cliff_cells", 0))   # cliff sheet pieces (0 = classic cliff)
	m.set_shader_parameter("cliff_layer", layers.find(cliff))
	m.set_shader_parameter("mirror_mask", mirror)
	m.set_shader_parameter("zoom", z)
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

func _process(d: float) -> bool:
	_t += d
	_frames += 1
	if not views.is_empty() and (_t < 2.0 or _frames < 30):
		return false
	for v: Dictionary in views:
		var a: Image = (v["full"] as SubViewport).get_texture().get_image()
		var b: Image = (v["crop"] as SubViewport).get_texture().get_image()
		_save(v["key"], "panel", _hstack([a, b], 8))
	print("DRYSHOTS errors: %d" % (_errs.count + _warns))
	return true
