extends Node
## Film only ("The Last Ship", scenes 3-4). Shot A: forty ships, small against the stars; ours near the back
## with a lit window and a figure in it; a flash far ahead lights the hulls. The enemy is never shown.
## Real 3D (procedural meshes from film/fleet.gd) rendered at 640x360 into a SubViewport, cel-banded in
## the game palette, outlined in INK, then shown at 1920x1080 with nearest sampling (3x3 screen px per px).
## Render: godot --path . --write-movie out/f.png --fixed-fps 30 --resolution 1920x1080 res://film/shot_a.tscn

const P = preload("res://game/art/palette.gd")
const PF = preload("res://ui/theme/pixel_font.gd")
const Fleet = preload("res://film/fleet.gd")
const Starfield = preload("res://film/starfield.gd")
const TOON = preload("res://film/shaders/toon.gdshader")
const GLOW = preload("res://film/shaders/glow.gdshader")

const PX := 3
const LW := 640
const LH := 360
const FPS := 30
const DUR := 9.0
const FOV := 40.0
const BAND_N := Vector3(0.45, 1.0, 0.2)
const FLASH_POS := Vector3(0, 45, -900)
const KEY := Vector3(-0.66, 0.75, 0.06)

# camera path (world units; the fleet flies toward -Z)
const C0 := Vector3(-14, 5.5, 82)
const C1 := Vector3(-16, 2.5, 26)
const F0 := Vector3(0.30, -0.07, -0.95)
const F1 := Vector3(0.358, -0.04, -0.934)

var t := 0.0
var frame := 0
var total := int(DUR * FPS)
var tan_half := tan(deg_to_rad(FOV * 0.5))
var vp: SubViewport
var cam: Camera3D
var world: Node3D
var sky: ColorRect
var stars                     # film/starfield.gd (Node2D)
var flash: ColorRect
var ships: TextureRect
var fade: ColorRect
var caps: Array = []          # [Label, t_in, t_out]
var mats := {}                # key -> ShaderMaterial (toon)
var glow_mats := {}
var mesh_cache := {}
var calib: MeshInstance3D
var wall0 := 0

func _ready() -> void:
	wall0 = Time.get_ticks_msec()
	var up = get_node_or_null("/root/Updater")
	if up != null and up.get("ui") != null:
		up.get("ui").visible = false
	get_window().size = Vector2i(LW * PX, LH * PX)
	_build_layers()
	_build_materials()
	_build_fleet()
	_build_captions()
	_place_camera(0.0)
	_update_layers()

# --- layers ----------------------------------------------------------------------------------------------------------

func _full_rect(c: Control) -> void:
	c.position = Vector2.ZERO
	c.size = Vector2(LW * PX, LH * PX)

func _build_layers() -> void:
	sky = ColorRect.new()
	_full_rect(sky)
	var sm := ShaderMaterial.new()
	sm.shader = preload("res://film/shaders/sky.gdshader")
	sm.set_shader_parameter("band_n", BAND_N)
	sm.set_shader_parameter("tan_half", tan_half)
	sky.material = sm
	add_child(sky)

	stars = Starfield.new()
	stars.scale = Vector2(PX, PX)
	stars.tan_half = tan_half
	stars.setup(1977, BAND_N)
	add_child(stars)

	flash = ColorRect.new()
	_full_rect(flash)
	var fm := ShaderMaterial.new()
	fm.shader = preload("res://film/shaders/flash.gdshader")
	flash.material = fm
	add_child(flash)

	vp = SubViewport.new()
	vp.size = Vector2i(LW, LH)
	vp.transparent_bg = true
	vp.own_world_3d = true
	vp.msaa_3d = Viewport.MSAA_DISABLED
	vp.screen_space_aa = Viewport.SCREEN_SPACE_AA_DISABLED
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(vp)
	world = Node3D.new()
	vp.add_child(world)
	cam = Camera3D.new()
	cam.fov = FOV
	cam.near = 0.3
	cam.far = 3000.0
	vp.add_child(cam)
	cam.current = true

	ships = TextureRect.new()
	_full_rect(ships)
	ships.texture = vp.get_texture()
	ships.stretch_mode = TextureRect.STRETCH_SCALE
	ships.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	ships.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	var cm := ShaderMaterial.new()
	cm.shader = preload("res://film/shaders/pixel_comp.gdshader")
	ships.material = cm
	add_child(ships)

	fade = ColorRect.new()
	_full_rect(fade)
	var dm := ShaderMaterial.new()
	dm.shader = preload("res://film/shaders/dissolve.gdshader")
	dm.set_shader_parameter("progress", 0.0)
	fade.material = dm
	add_child(fade)

func _toon(ramp: Array, seam := 0.0) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = TOON
	for i in 4:
		m.set_shader_parameter("c%d" % i, ramp[i])
	m.set_shader_parameter("key_dir", KEY)
	m.set_shader_parameter("seam_step", seam)
	m.set_shader_parameter("flash_pos", FLASH_POS)
	m.set_shader_parameter("f0", P.FIRE[0])
	m.set_shader_parameter("f1", P.FIRE[1])
	m.set_shader_parameter("f2", P.FIRE[2])
	m.set_shader_parameter("f3", P.FIRE[3])
	m.set_shader_parameter("f4", P.FIRE[4])
	return m

func _emis(c: Color) -> ShaderMaterial:
	var m := _toon([c, c, c, c])
	m.set_shader_parameter("emissive", true)
	m.set_shader_parameter("em", c)
	return m

func _build_materials() -> void:
	mats["hull"] = _toon([P.METAL[0], P.METAL[1], P.METAL[2], P.METAL[3]], 1.6)
	mats["dark"] = _toon([P.MOUNTAIN[0], P.METAL[0], P.MOUNTAIN[1], P.METAL[1]])
	mats["red"] = _toon([P.CLOTH_RED[0], P.CLOTH_RED[1], P.CLOTH_RED[2], P.CLOTH_RED[3]])
	mats["cargo"] = _toon([P.ROOF[0], P.ROOF[1], P.ROOF[2], P.ROOF[3]])
	mats["win"] = _emis(P.FIRE[3])
	mats["winhot"] = _emis(P.FIRE[4])
	mats["winoff"] = _emis(P.INK_SOFT)
	mats["ink"] = _emis(P.INK)
	mats["eng"] = _emis(P.ICE[3])

func _glow_mat(r: float) -> ShaderMaterial:
	var k := snappedf(r, 0.05)
	if not glow_mats.has(k):
		var m := ShaderMaterial.new()
		m.shader = GLOW
		m.set_shader_parameter("core", P.WHITE)
		m.set_shader_parameter("mid", P.ICE[3])
		m.set_shader_parameter("rim", P.ICE[1])
		m.set_shader_parameter("radius", k)
		m.set_shader_parameter("tan_half", tan_half)
		m.set_shader_parameter("vp_h", float(LH))
		glow_mats[k] = m
	return glow_mats[k]

# --- fleet -----------------------------------------------------------------------------------------------------------

func _ship_mesh(kind: String, detail: bool, variant: int) -> Array:
	var ck := "%s/%s/%d" % [kind, detail, variant]
	if mesh_cache.has(ck):
		return mesh_cache[ck]
	var f := Fleet.new()
	match kind:
		"ark": f.ark(detail)
		"hauler": f.hauler(detail, variant)
		"shuttle": f.shuttle(detail)
		"ours": f.ours()
	var mesh := f.commit()
	for i in f.keys.size():
		mesh.surface_set_material(i, mats[f.keys[i]])
	var out := [mesh, f.glows]
	mesh_cache[ck] = out
	return out

func _add_ship(kind: String, pos: Vector3, s: float, yaw: float, roll: float, detail: bool, variant := 0) -> void:
	var built := _ship_mesh(kind, detail, variant)
	var node := Node3D.new()
	node.transform = Transform3D(Basis(Vector3.UP, yaw) * Basis(Vector3(0, 0, 1), roll) * Basis().scaled(Vector3.ONE * s), pos)
	world.add_child(node)
	var mi := MeshInstance3D.new()
	mi.mesh = built[0]
	node.add_child(mi)
	for g in built[1]:
		var q := MeshInstance3D.new()
		var qm := QuadMesh.new()
		qm.size = Vector2.ONE
		q.mesh = qm
		q.material_override = _glow_mat(float(g[1]) * s)
		q.position = g[0]
		q.extra_cull_margin = 4.0
		node.add_child(q)

func _build_fleet() -> void:
	# hand-placed near ships: two at the very back (the camera passes them), ours, three ahead
	_add_ship("hauler", Vector3(-5, -2.5, 56), 1.0, 0.03, 0.05, true, 1)
	_add_ship("shuttle", Vector3(5, 5, 44), 1.0, -0.04, -0.08, true)
	_add_ship("ours", Vector3(6, -1, 0), 1.0, 0.0, 0.0, true)
	_add_ship("shuttle", Vector3(-6, 3, -12), 0.9, 0.05, 0.1, true)
	_add_ship("hauler", Vector3(18, 7, -26), 1.1, -0.02, -0.04, true, 2)
	_add_ship("ark", Vector3(-22, -12, -90), 1.0, 0.42, 0.05, true)
	var placed: Array = [Vector3(-5, -2.5, 56), Vector3(5, 5, 44), Vector3(6, -1, 0), Vector3(-6, 3, -12),
		Vector3(18, 7, -26), Vector3(-22, -12, -90)]
	var rng := RandomNumberGenerator.new()
	rng.seed = 40
	var n := placed.size()
	var tries := 0
	while n < 40 and tries < 4000:
		tries += 1
		var z := rng.randf_range(-820.0, -45.0)
		# a loose convoy: the spread widens with distance and leans right so the far ships fill the frame
		# instead of piling up at the vanishing point
		var sx := 18.0 + absf(z) * 0.2
		var p := Vector3(rng.randf_range(-sx, sx) + 4.0 + absf(z) * 0.1, rng.randf_range(-1.0, 1.0) * (6.0 + absf(z) * 0.075), z)
		var ok := true
		for q in placed:
			if p.distance_to(q) < 15.0 + absf(z) * 0.04:
				ok = false
				break
		if not ok:
			continue
		placed.append(p)
		var roll := rng.randf()
		var kind := "hauler"
		if roll < 0.1:
			kind = "ark"
		elif roll < 0.55:
			kind = "shuttle"
		_add_ship(kind, p, rng.randf_range(0.85, 1.25), rng.randf_range(-0.06, 0.06) + (0.35 if kind == "ark" else 0.0), rng.randf_range(-0.12, 0.12),
			z > -160.0, rng.randi_range(0, 2))
		n += 1
	print("SHOT_A: ships=%d" % n)
	# colour calibration patch (frames 0-3 only, under the fade): an emissive METAL[2] square in view centre
	calib = MeshInstance3D.new()
	var qm := QuadMesh.new()
	qm.size = Vector2(0.4, 0.4)
	calib.mesh = qm
	calib.material_override = _emis(P.METAL[2])
	calib.position = Vector3(0, 0, -2)
	cam.add_child(calib)

# --- captions --------------------------------------------------------------------------------------------------------

func _build_captions() -> void:
	_caption("Forty ships.", 0.8, 3.6)
	_caption("For a while, we thought we'd made it.", 4.0, 6.9)

func _caption(text: String, t_in: float, t_out: float) -> void:
	var l := Label.new()
	l.text = text
	l.add_theme_font_override("font", PF.get_font_outlined())
	l.add_theme_font_size_override("font_size", 54)
	l.add_theme_color_override("font_color", P.WHITE)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.position = Vector2(0, 921)
	l.size = Vector2(LW * PX, 72)
	l.modulate.a = 0.0
	add_child(l)
	caps.append([l, t_in, t_out])

# --- per frame -------------------------------------------------------------------------------------------------------

func _place_camera(tt: float) -> void:
	var p := clampf(tt / 8.6, 0.0, 1.0)
	var s := 1.0 - pow(1.0 - p, 2.0)
	var pos := C0.lerp(C1, s)
	var f := F0.normalized().slerp(F1.normalized(), s)
	cam.global_transform = Transform3D(Basis.looking_at(f, Vector3.UP), pos)

func _flash_state(tt: float) -> Vector4:
	# x = amt (sky flare), y = radius (low-res px), z = wash, w = hull light
	if tt < 7.0:
		return Vector4.ZERO
	if tt < 7.13:
		return Vector4(1.0, 0.9, 0.0, 0.25)
	if tt < 7.27:
		return Vector4(0.6, 0.6, 0.0, 0.08)
	var k := clampf((tt - 7.27) / 0.9, 0.0, 1.0)
	var e := 1.0 - pow(1.0 - k, 3.0)
	var rad := lerpf(1.2, 15.0, e) + maxf(0.0, tt - 8.17) * 9.0
	var wash := clampf((tt - 7.6) / 1.3, 0.0, 1.0)
	var hull := clampf((tt - 7.27) / 0.55, 0.0, 1.0)
	return Vector4(1.0, rad, wash, hull)

func _update_layers() -> void:
	var b := cam.global_transform.basis
	var f := -b.z
	var sm: ShaderMaterial = sky.material
	sm.set_shader_parameter("cam_f", f)
	sm.set_shader_parameter("cam_r", b.x)
	sm.set_shader_parameter("cam_u", b.y)
	stars.cam_f = f
	stars.cam_r = b.x
	stars.cam_u = b.y
	stars.t = t
	var fs := _flash_state(t)
	var fp := cam.unproject_position(FLASH_POS)
	var fm: ShaderMaterial = flash.material
	fm.set_shader_parameter("fpos", fp)
	fm.set_shader_parameter("amt", fs.x)
	fm.set_shader_parameter("rad", fs.y)
	fm.set_shader_parameter("wash", fs.z)
	stars.hide_px = fp
	stars.hide_r = fs.y * 2.2 if fs.x > 0.0 else 0.0
	for k in ["hull", "dark", "red", "cargo"]:
		mats[k].set_shader_parameter("flash_amt", fs.w)
	var dm: ShaderMaterial = fade.material
	dm.set_shader_parameter("progress", clampf((t - 0.1) / 0.8, 0.0, 1.0) * 1.01)
	for c in caps:
		var a := clampf((t - float(c[1])) / 0.25, 0.0, 1.0) * clampf((float(c[2]) - t) / 0.25, 0.0, 1.0)
		c[0].modulate.a = a

func _process(delta: float) -> void:
	if frame == 3 and calib != null:
		var img := vp.get_texture().get_image()
		var got := img.get_pixel(LW >> 1, LH >> 1)
		print("SHOT_A: calib expected %s got %s" % [P.METAL[2].to_html(false), got.to_html(false)])
		calib.queue_free()
		calib = null
	_place_camera(t)
	_update_layers()
	frame += 1
	t = float(frame) / float(FPS)
	if frame > total:
		print("SHOT_A: done frames=%d wall_ms=%d" % [frame, Time.get_ticks_msec() - wall0])
		get_tree().quit()
