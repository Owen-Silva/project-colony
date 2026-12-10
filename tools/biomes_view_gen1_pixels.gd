extends SceneTree
## BIO-VIEW gen 1 pixel identity: renders gen 1 worlds through the real ChunkRenderer + ObjectLayer (terrain
## shader, objects shader) and prints an md5 of the screen per seed / spot / zoom, plus the md5 of the id maps of
## every live chunk. Everything is load()ed (no preload, no class_name), so this same file runs on this branch and on
## a main checkout; tools/cloud_biomes_view_gen1.sh runs it on both trees and diffs the PIX lines.
##   godot --path . --resolution 960x540 --rendering-driver opengl3 -s tools/biomes_view_gen1_pixels.gd --no-title
## Shader TIME (water waves, sway) is replaced by 0.0 in copies of the shaders on BOTH trees, so a frame is a pure
## function of the world. Each spot is captured twice, a few frames apart: "PIXSTABLE: YES" = every pair matched
## (the capture is deterministic, so a branch/main difference is a real difference).

const SEEDS := [1, 77, 424242, 20261205]
const ZOOMS := [2.0, 0.5]
const SPOTS := ["mid", "seam", "pole"]

var Defs
var World
var CR
var OL
var _shots: Array = []      # [seed, spot, zoom]
var _i := -1
var _phase := 0
var _wait := 0
var _first := ""
var _stable := true
var _lines := 0
var _patched := {}          # original shader instance id -> TIME-free copy
var world_root: Node2D
var cam: Camera2D
var r
var objects
var _seed := -1

func _initialize() -> void:
	Defs = load("res://sim/defs.gd")
	World = load("res://sim/world.gd")
	CR = load("res://game/chunk_renderer.gd")
	OL = load("res://game/object_layer.gd")
	for s in SEEDS:
		for sp in SPOTS:
			for z in ZOOMS:
				_shots.append([s, sp, z])
	cam = Camera2D.new()
	root.add_child(cam)
	cam.make_current()

func _spot_px(sp: String) -> Vector2:
	var cpx: int = CR.CHUNK_PX
	match sp:
		"mid":
			return Vector2(Defs.WORLD_W / 2 * Defs.TILE_PX + 0.37 * cpx, Defs.WORLD_H / 2 * Defs.TILE_PX + 0.21 * cpx)
		"seam":
			return Vector2(0.0, Defs.WORLD_H / 3 * Defs.TILE_PX + 0.5 * cpx)
		_:
			return Vector2(Defs.WORLD_W / 5 * Defs.TILE_PX + 0.5 * cpx, 2.5 * cpx)

func _patch(sh: Shader) -> Shader:
	if sh == null or not sh.code.contains("TIME"):
		return sh
	var id := sh.get_instance_id()
	if not _patched.has(id):
		var c := Shader.new()
		c.code = sh.code.replace("TIME", "0.0")
		_patched[id] = c
	return _patched[id]

func _patch_mat(m) -> void:
	if m is ShaderMaterial:
		var sm: ShaderMaterial = m
		sm.shader = _patch(sm.shader)

func _patch_tree(n: Node) -> void:
	if n is CanvasItem:
		_patch_mat((n as CanvasItem).material)
	for c in n.get_children():
		_patch_tree(c)

func _new_world(s: int) -> void:
	if world_root != null:
		r.drain_async()
		world_root.queue_free()
	_seed = s
	world_root = Node2D.new()
	root.add_child(world_root)
	r = CR.new()
	r.async_gen = false
	r.budget_usec = 1000000000
	world_root.add_child(r)
	objects = OL.new()
	world_root.add_child(objects)
	var ys := Node2D.new()
	ys.y_sort_enabled = true
	world_root.add_child(ys)
	objects.ysort = ys
	r.objects = objects
	r.setup(World.new(s))
	_patch_mat(r._base)
	_patch_mat(objects.mat)

func _view() -> Vector2:
	return Vector2(root.get_visible_rect().size) / cam.zoom.x

func _drive(n: int) -> void:
	var c: Vector2 = cam.get_meta("px")
	var last := -1
	var same := 0
	for i in n:
		r.update_view(c.x, c.y, _view())
		var lc: int = r.loaded_count()
		same = same + 1 if lc == last else 0
		last = lc
		if same >= 12:
			break
	_patch_tree(world_root)
	_patch_mat(objects.mat)

func _hash_img() -> String:
	var img: Image = root.get_texture().get_image()
	var h := HashingContext.new()
	h.start(HashingContext.HASH_MD5)
	h.update(img.get_data())
	var cols := {}
	for y in range(0, img.get_height(), 37):
		for x in range(0, img.get_width(), 41):
			cols[img.get_pixel(x, y).to_html(false)] = true
	return "%s %dx%d cols %d" % [h.finish().hex_encode(), img.get_width(), img.get_height(), cols.size()]

func _hash_ids() -> String:
	var keys: Array = r._live.keys()
	keys.sort_custom(func(a, b): return a.y < b.y or (a.y == b.y and a.x < b.x))
	var h := HashingContext.new()
	h.start(HashingContext.HASH_MD5)
	for k in keys:
		h.update(r.id_map(k))
	return "%s (%d chunks)" % [h.finish().hex_encode(), keys.size()]

func _process(_d: float) -> bool:
	if _phase == 0:
		_i += 1
		if _i >= _shots.size():
			print("PIX DONE %d lines" % _lines)
			print("PIXSTABLE: %s" % ("YES" if _stable else "NO"))
			quit()
			return true
		var sh: Array = _shots[_i]
		if sh[0] != _seed:
			_new_world(sh[0])
		var z: float = sh[2]
		var px: Vector2 = _spot_px(sh[1])
		cam.zoom = Vector2(z, z)
		world_root.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST if z >= 1.0 else CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
		r.set_zoom(z)
		r.set_origin(snappedf(px.x, CR.CHUNK_PX), snappedf(px.y, CR.CHUNK_PX))
		cam.position = Vector2(px.x - r.origin_x, px.y - r.origin_y)
		cam.set_meta("px", px)
		_drive(400)
		_phase = 1
		_wait = 4
		return false
	_drive(3)
	_wait -= 1
	if _wait > 0:
		return false
	if _phase == 1:
		_first = _hash_img()
		_phase = 2
		_wait = 3
		return false
	var second := _hash_img()
	var sh: Array = _shots[_i]
	if second != _first:
		_stable = false
		print("PIXUNSTABLE seed %d %s zoom %s: %s vs %s" % [sh[0], sh[1], sh[2], _first, second])
	print("PIX seed %d %s zoom %s img %s ids %s" % [sh[0], sh[1], sh[2], second, _hash_ids()])
	_lines += 1
	_phase = 0
	return false
