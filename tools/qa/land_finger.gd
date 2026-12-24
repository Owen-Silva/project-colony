extends SceneTree
## guess: the first dusk, not a landing timer. Noon is 6300. Near 11489 both clocks cross
## NightOverlay's 0.01 threshold. The pad at home and ship away both count for LevelsView.lit_any().
## KeyMask.feed then replaces grade's white sampler with L8 without redrawing the ColorRect.
## Manifest.put tells only the owner. The ship hint waits for his ride to end. Neither goes to the friend.
## The ticker already scrolls in both stocked towns, and the friend's minimap stays on its own planet.
## Run cloud_land_finger.sh. Look up LANDP CACHE by path. A shared draw may add no file.

const Cache = preload("res://tools/qa/land_cache.gd")
const Art = preload("res://game/art/art.gd")
const Ambient = preload("res://game/art/ambient.gd")
const Army = preload("res://game/art/army_art.gd")
const Citizens = preload("res://game/art/citizens_art.gd")
const Civ = preload("res://game/civ_layer.gd")
const Colony = preload("res://game/colony_view.gd")
const Hud = preload("res://ui/colony_hud.gd")
const Fog = preload("res://game/world_fog.gd")
const MapView = preload("res://game/map_view.gd")
const MapSun = preload("res://game/map_sun.gd")
const PixelFont = preload("res://ui/theme/pixel_font.gd")
const Selection = preload("res://game/selection_layer.gd")
const Terrain = preload("res://game/art/terrain_material.gd")
const NEAR := CanvasItem.TEXTURE_FILTER_NEAREST
const LINEAR := CanvasItem.TEXTURE_FILTER_LINEAR
const FAR := CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
const QUIET_MS := 160
const LIMIT_MS := 2000

var cache := Cache.new()
var written := 0
var samples := 0
var failed := false
var strip: SubViewport

class Sample extends Node2D:
	var kind: String
	var tex: Texture2D
	var mesh: Mesh

	func _draw() -> void:
		var r := Rect2(0, 0, 24, 24)
		var tri := PackedVector2Array([Vector2.ZERO, Vector2(24, 0), Vector2(12, 24)])
		match kind:
			"rect":
				draw_rect(r, Color.WHITE)
			"polygon":
				draw_colored_polygon(tri, Color.WHITE)
			"polygon-tex":
				draw_colored_polygon(tri, Color.WHITE, tri, tex)
			"line", "thin", "aa":
				draw_line(Vector2.ZERO, r.end, Color.WHITE, -1.0 if kind == "thin" else 2.0, kind == "aa")
			"pixel", "pixel-outline":
				var f := PixelFont.get_font() if kind == "pixel" else PixelFont.get_font_outlined()
				draw_string(f, Vector2(0, 12), "A1", HORIZONTAL_ALIGNMENT_LEFT, -1, PixelFont.SIZE)
			"text":
				draw_string(ThemeDB.fallback_font, Vector2(0, 18), "A1")
			"text-outline":
				draw_string_outline(ThemeDB.fallback_font, Vector2(0, 18), "A1")
			"msdf", "msdf-outline":   # same canvas command as an MSDF glyph
				draw_msdf_texture_rect_region(tex, r, r, Color.WHITE, 2 if kind == "msdf-outline" else 0)
			"ore":
				mesh = MapView.Regions.new()._ore_mesh({0: [Rect2i(0, 0, 16, 16)]}, null)
				draw_mesh(mesh, tex)
			"tile":
				draw_texture_rect(tex, r, true)
			"region":
				draw_texture_rect_region(tex, r, Rect2(1, 1, 12, 12))
			"texture":
				draw_texture_rect(tex, r, false)

func _initialize() -> void:
	Engine.max_fps = 60
	_run.call_deferred()

static func _tex(w: int, h: int, format := Image.FORMAT_RGBA8, mip := false) -> ImageTexture:
	var im := Image.create_empty(w, h, false, format)
	im.fill(Color(0.2, 0.4, 0.6))
	if mip:
		im.generate_mipmaps()
	return ImageTexture.create_from_image(im)

static func _mat(shader: Shader) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = shader
	return m

static func _inline(code: String) -> ShaderMaterial:
	var sh := Shader.new()
	sh.code = code
	return _mat(sh)

static func _viewport() -> SubViewport:
	var vp := SubViewport.new()
	vp.size = Vector2i(96, 96)
	vp.disable_3d = true
	vp.transparent_bg = true
	vp.render_target_update_mode = SubViewport.UPDATE_ONCE
	return vp

## A single picture, followed by empty pictures while the disk writer catches up.
## Start a new quiet period after every change, including the second half of a write.
func _settle(label: String) -> void:
	var start := Time.get_ticks_msec()
	var last := start
	var found := {}
	while true:
		await process_frame
		for e: Array in cache.changes():
			last = Time.get_ticks_msec()
			if not found.has(e[0]):
				found[e[0]] = e
			else:
				found[e[0]][2] = e[2]
		var now := Time.get_ticks_msec()
		if now - last >= QUIET_MS:
			break
		if now - start > LIMIT_MS:
			print("FINGER-ERROR cache still changing ", label)
			failed = true
			break
	if label == "":
		return
	samples += 1
	if found.is_empty():
		print("FINGER-NONE %s no new write (shared or late)" % label)
	for e: Array in found.values():
		if not e[3]:
			print("FINGER-GREW %s %s %d -> %d compare sizes" % [label, e[0], e[1], e[2]])
		print("FINGER %s %s %d" % [label, e[0], e[2]])
		written += 1

static func _item(kind: String, tex: Texture2D) -> CanvasItem:
	match kind:
		"color":
			var c := ColorRect.new()
			c.size = Vector2(24, 24)
			return c
		"nine":
			var nine := NinePatchRect.new()
			nine.texture = tex
			nine.size = Vector2(48, 48)
			for side in [SIDE_LEFT, SIDE_TOP, SIDE_RIGHT, SIDE_BOTTOM]:
				nine.set_patch_margin(side, 3)
			return nine
		"multi", "multi-color":
			var quad := QuadMesh.new()
			quad.size = Vector2(12, 12)
			var mm := MultiMesh.new()
			mm.transform_format = MultiMesh.TRANSFORM_2D
			mm.use_colors = kind == "multi-color"
			mm.mesh = quad
			mm.instance_count = 2
			for i in 2:
				mm.set_instance_transform_2d(i, Transform2D(0, Vector2(8 + 14 * i, 8)))
				if mm.use_colors:
					mm.set_instance_color(i, Color.WHITE)
			var inst := MultiMeshInstance2D.new()
			inst.multimesh = mm
			inst.texture = tex
			return inst
		"particles":
			var p := CPUParticles2D.new()
			p.amount = 8
			p.texture = tex
			p.gravity = Vector2.ZERO
			p.preprocess = 0.5
			p.emitting = true
			return p
		"gpu-particles":
			var gp := GPUParticles2D.new()
			gp.amount = 8
			gp.texture = tex
			gp.process_material = ParticleProcessMaterial.new()
			gp.preprocess = 0.5
			gp.emitting = true
			return gp
	var s := Sample.new()
	s.kind = kind
	s.tex = tex
	return s

func _one(label: String, kind: String, tex: Texture2D = null, mat: Material = null, filter := NEAR, target := "screen", zoom := 1.0) -> void:
	var holder := Node.new()
	var parent: Node = holder
	if target == "vp":
		parent = _viewport()
		holder.add_child(parent)
	var layer: Node2D = CanvasGroup.new() if target == "group" else Node2D.new()
	layer.position = Vector2(16, 16)
	layer.scale = Vector2.ONE * zoom
	parent.add_child(layer)
	if target == "lit":
		var light := PointLight2D.new()
		light.texture = _tex(64, 64)
		light.position = Vector2(12, 12)
		layer.add_child(light)
	var item := _item(kind, tex)
	item.material = mat
	item.texture_filter = filter
	if kind == "tile":
		item.texture_repeat = CanvasItem.TEXTURE_REPEAT_ENABLED
	layer.add_child(item)
	root.add_child(holder)
	await RenderingServer.frame_post_draw
	await process_frame
	holder.free()
	await _settle(label)

func _run() -> void:
	strip = _viewport()
	strip.size = Vector2i(94, 30)
	root.add_child(strip)
	await RenderingServer.frame_post_draw
	await _settle("")                       # window, empty viewport and startup writes
	await _one("plain.rect", "rect")
	var grade: Shader = load("res://game/art/grade.gdshader")
	await _one("grade.day", "color", null, _mat(grade))
	# Match the real mask independently of Prewarm. The first size is 256x160 in the game.
	for sz: Vector2i in [Vector2i(256, 160), Vector2i(480, 288), Vector2i(256, 256), Vector2i(480, 256)]:
		var m := _mat(grade)
		m.set_shader_parameter("key_mask", _tex(sz.x, sz.y, Image.FORMAT_L8))
		m.set_shader_parameter("keyed_on", 1)
		m.set_shader_parameter("darkness", 0.1)
		m.set_shader_parameter("key_inv", Vector2.ONE / Vector2(sz))
		await _one("grade.L8.%dx%d" % [sz.x, sz.y], "color", null, m)
	await _hud()
	await _world()
	await _maps()
	await _plain()
	await _titles()
	print("FINGER-END %d samples %d writes" % [samples, written])
	quit(1 if failed or written == 0 else 0)

func _hud() -> void:
	var ticker := _mat(Hud._tick_fade_shader())
	print("FINGER-CODE ticker #%x tunic #%x" % [ticker.shader.code.hash() & 0xffffff, Citizens.TUNIC_SHADER.hash() & 0xffffff])
	await _one("ticker.strip", "region", strip.get_texture(), ticker)
	ticker.set_shader_parameter("fade", 3.0)
	ticker.set_shader_parameter("width", 24.0)
	await _one("ticker.cut", "region", strip.get_texture(), ticker)
	var pm := CanvasItemMaterial.new()
	pm.blend_mode = CanvasItemMaterial.BLEND_MODE_PREMULT_ALPHA
	await _one("hud.cache", "texture", strip.get_texture(), pm)
	var tile := _tex(24, 24)
	for target in ["screen", "vp"]:
		for kind in ["nine", "pixel", "pixel-outline", "text", "text-outline", "msdf", "msdf-outline", "rect", "polygon", "line", "thin", "region"]:
			await _one("hud.%s.%s" % [target, kind], kind, tile, null, NEAR, target)

func _world() -> void:
	var art = Art.get_set()
	var atlas: Texture2D = art.atlas
	var extra := _tex(32, 48, Image.FORMAT_RGBA8, true)
	var npot := _tex(30, 30, Image.FORMAT_RGBA8, true)
	var tunic := Citizens.tunic_material(1)
	var wet := Colony.wet_material()
	var objects := _mat(load("res://game/art/objects.gdshader"))
	var sway := _mat(load("res://game/art/sway.gdshader"))
	var tall := _mat(load("res://game/art/tall_fade.gdshader"))
	var emis := _inline(Civ.SHADER_EMIS)
	var light := _inline(Civ.SHADER_LIGHT)
	var mark := _inline(Selection.MARK_SHADER)
	mark.set_shader_parameter("mark_tex", _tex(32, 32))
	var ids := _tex(34, 34, Image.FORMAT_R8)
	for filter in [NEAR, LINEAR, FAR]:
		var z := 2.0 if filter == NEAR else 0.5
		var band := "near" if filter == NEAR else ("linear" if filter == LINEAR else "mip")
		objects.set_shader_parameter("sway_on", 1.0 if z >= 1.0 else 0.0)
		for sheet in ["atlas", "extended"]:
			var tex: Texture2D = atlas if sheet == "atlas" else extra
			for pair in [["hero-settler-creature-ambient-break", null], ["tunic", tunic], ["wet", wet], ["objects", objects], ["sway", sway], ["tall", tall]]:
				await _one("%s.%s.%s" % [pair[0], sheet, band], "region", tex, pair[1], filter, "screen", z)
		await _one("rocket.tall." + band, "texture", npot, tall, filter, "screen", z)
		await _one("sash-ship." + band, "texture", npot, null, filter, "screen", z)
		await _one("banner." + band, "texture", Citizens.banner(1), null, filter, "screen", z)
		await _one("ambient.smoke." + band, "region", Ambient.smoke_atlas(), null, filter, "screen", z)
		await _one("ambient.birds." + band, "region", Ambient.bird_atlas(), null, filter, "screen", z)
		await _one("ambient.mist." + band, "region", Ambient.mist_atlas(), null, filter, "screen", z)
		await _one("army.team." + band, "region", _tex(30, 30), Army.material(), filter, "screen", z)
		await _one("civ.emis." + band, "region", extra, emis, filter, "screen", z)
		await _one("civ.emis.npot." + band, "region", npot, emis, filter, "screen", z)
		await _one("civ.light-fire." + band, "texture", _tex(1, 1), light, filter, "screen", z)
		mark.set_shader_parameter("tint", 1.0 if z < 0.75 else 0.0)
		await _one("selection.mask." + band, "texture", ids, mark, NEAR, "screen", z)
		for kind in ["rect", "line", "polygon", "pixel", "pixel-outline"]:
			await _one("labels.%s.%s" % [kind, band], kind, null, null, filter, "screen", z)
	for key in [0, 1, 3]:
		var m := Terrain.make(art)
		m.shader = Terrain.shader_for((key & 1) != 0, (key & 2) != 0)
		for way in [["screen", NEAR, 1.0], ["screen", FAR, 0.5], ["vp", NEAR, 2.0], ["vp", FAR, 0.5]]:
			m.set_shader_parameter("zoom", way[2])
			await _one("terrain.%d.%s.%sx" % [key, way[0], way[2]], "region", ids, m, way[1], way[0], way[2])

func _maps() -> void:
	var terrain := _tex(256, 512, Image.FORMAT_R8)
	var ore := _tex(256, 256, Image.FORMAT_R8)
	var mixed := _tex(MapView.FOG_N, MapView.FOG_N, Image.FORMAT_RG8)
	var flat := MapView.Regions.fog_flat(MapView.FOG_DEEP)
	var base := _mat(load("res://game/map.gdshader"))
	base.set_shader_parameter("palette", MapView.palette_texture())
	var fog := MapView.make_fog_material()
	await _one("world-fog.clear", "rect", null, _inline(Fog.CLEAR_SHADER), NEAR, "vp")
	await _one("world-fog.blit", "region", strip.get_texture(), _inline(Fog.BLIT_SHADER))
	for mode in ["mini", "map", "map-weather"]:
		var target := "vp" if mode == "mini" else "screen"
		for m in [base, fog]:
			if mode != "mini":
				m.set_shader_parameter("sun_lut", MapSun.lut())
				m.set_shader_parameter("env", MapSun.SUN_TEX)
			if mode == "map-weather":
				m.set_shader_parameter("wx_tex", _tex(MapSun.WX_W, MapSun.WX_H))
				m.set_shader_parameter("env", MapSun.SUN_TEX | MapSun.WX_ON)
		await _one(mode + ".terrain", "region", terrain, base, NEAR, target)
		await _one(mode + ".ore", "ore", ore, base, NEAR, target)
		await _one(mode + ".fog-back", "texture", flat, fog, NEAR, target)
		await _one(mode + ".fog-flat", "texture", flat, fog, LINEAR, target)
		await _one(mode + ".fog-mixed", "region", mixed, fog, LINEAR, target)
		if mode == "mini":
			await _one("world-fog.direct", "region", mixed, fog, LINEAR)
			await _one("world-fog.flat", "texture", flat, fog, LINEAR)

func _plain() -> void:
	var tex := _tex(24, 24)
	for kind in ["texture", "region", "tile", "polygon-tex", "aa", "multi", "multi-color", "particles", "gpu-particles"]:
		await _one("plain." + kind, kind, tex)
		await _one("plain.%s.linear" % kind, kind, tex, null, LINEAR, "screen", 0.5)
		if kind in ["multi", "multi-color", "particles", "gpu-particles"]:
			await _one("plain.%s.bare" % kind, kind)
	for target in ["group", "lit"]:
		await _one("plain.rect." + target, "rect", null, null, NEAR, target)
		await _one("plain.texture." + target, "texture", tex, null, NEAR, target)
	for blend in [CanvasItemMaterial.BLEND_MODE_ADD, CanvasItemMaterial.BLEND_MODE_SUB, CanvasItemMaterial.BLEND_MODE_MUL, CanvasItemMaterial.BLEND_MODE_PREMULT_ALPHA]:
		var m := CanvasItemMaterial.new()
		m.blend_mode = blend
		await _one("plain.blend%d" % blend, "texture", tex, m)
	for mode in [CanvasItemMaterial.LIGHT_MODE_UNSHADED, CanvasItemMaterial.LIGHT_MODE_LIGHT_ONLY]:
		var m := CanvasItemMaterial.new()
		m.light_mode = mode
		await _one("plain.light%d" % mode, "texture", tex, m, NEAR, "lit")

## Title designs only. Keep these last so they cannot take a world draw's name.
func _titles() -> void:
	var base := "res://ui/home/designs"
	var tex := _tex(30, 30)
	await _one("title.group.sway", "region", Art.get_set().atlas, _mat(load("res://game/art/sway.gdshader")), NEAR, "group")
	for design in DirAccess.get_directories_at(base):
		var dir := base.path_join(design)
		for file in DirAccess.get_files_at(dir):
			if file.ends_with(".gdshader"):
				var m := _mat(load(dir.path_join(file)))
				var label := "title.%s.%s" % [design, file]
				var target := "vp" if design in ["night_camp", "valley_dawn", "storm_ridge"] or file in ["globe.gdshader", "grade_tl.gdshader"] else "screen"
				if file in ["post.gdshader", "grade_tl.gdshader"]:
					await _one(label, "texture", strip.get_texture(), m, NEAR, "screen" if file == "post.gdshader" else "vp")
				elif file in ["camp_light.gdshader", "scenery.gdshader"] or (design == "landing_day" and file == "sheen.gdshader"):
					await _one(label, "texture", tex, m, NEAR, target)
				else:
					await _one(label, "color", null, m, NEAR, target)
