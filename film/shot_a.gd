extends Node
## Film only ("The Last Ship", scenes 3-4). Shot A v2: forty ships crossing the dark. Three big capital ships
## mid-distance (the flagship leading, two arks), each with a few escorts; ours closest to camera with rows of lit
## windows and a young man's silhouette at the observation window; far ships as specks; dust drifting past the
## lens. The fleet is running: a flash bursts far BEHIND it (screen right, where the engines point) and lights the
## hulls from that side; the engines burn harder after it. The enemy is never shown.
## Clean look (film-a6): real 3D (procedural meshes from film/fleet.gd) rendered supersampled (ss x 1080p) into a
## SubViewport, smooth cel bands in the game palette with thin panel lines, filtered down to native 1920x1080 and
## outlined in INK by film/shaders/comp.gdshader. Sky, stars, dust and the flash are drawn at 1080p, continuous.
## Render: godot --path . --write-movie out/f.png --fixed-fps 30 --resolution 1920x1080 res://film/shot_a.tscn

const P = preload("res://game/art/palette.gd")
const PF = preload("res://ui/theme/pixel_font.gd")
const Fleet = preload("res://film/fleet.gd")
const Starfield = preload("res://film/starfield.gd")
const Dust = preload("res://film/dust.gd")
const TOON = preload("res://film/shaders/toon.gdshader")
const GLOW = preload("res://film/shaders/glow.gdshader")
const BEACON = preload("res://film/shaders/beacon.gdshader")
const TRAIL = preload("res://film/shaders/trail.gdshader")

const FPS := 30
const FOV := 40.0
const BAND_N := Vector3(0.45, 1.0, 0.2)
# the flash: laid out on screen (960x540 px, distance) from the camera at FLASH_T, behind the fleet's engines
const FLASH_SCREEN := Vector3(820, 150, 1400)
const FLASH_T := 8.0
const KEY := Vector3(-0.67, 0.67, -0.32)   # one key light from the upper left, a little ahead of the fleet
const REF_W := 960.0          # screen-space layout below is in 960x540 px
const REF_H := 540.0

# camera path (world units; the fleet flies toward -Z, the camera drifts in and yaws right)
const C0 := Vector3(-8, 6, 40)
const C1 := Vector3(-4, 2.5, 14)
const YAW0 := 36.0
const YAW1 := 42.0
const PITCH0 := -6.0
const PITCH1 := -3.0

# capital ships: position, yaw (degrees)
const FLAG_POS := Vector3(170, 60, -400)
const FLAG_YAW := 14.0
const FLAG_S := 2.6          # the flagship is the biggest thing in frame
const ARKA_POS := Vector3(50, -7, -140)
const ARKA_YAW := 10.0
const ARKA_S := 1.25
const ARKB_SCREEN := Vector3(735, 214, 340)   # laid out on screen (960x540 px, distance) from the camera at t=4.5
const ARKB_YAW := -4.0
const ARKB_S := 1.5
const OURS_POS := Vector3(16, -3.5, -2)
const OURS_FLASH_FLOOR := 0.6  # pass 4: ours sits far from the flash on screen but must still catch its light
const ARKB_FLASH_FACE := 0.68  # film-a7: ark B's "_B" looks (toon.gdshader flash_face is 0.53)

var lw := 1920               # output frame
var lh := 1080
var ss := 2                   # the 3D layer renders at ss x the output size and is filtered down (anti-aliasing)
var dur := 9.0
var t0 := 0.0                 # start time
var flash_w := Vector3.ZERO   # the flash in world space (from FLASH_SCREEN)

var t := 0.0
var frame := 0
var total := 0
var tan_half := tan(deg_to_rad(FOV * 0.5))
var vp: SubViewport              # hulls (layer 1): colour + coverage for the inked comp
var cam: Camera3D
var fxvp: SubViewport            # light (layer 2: glows, trails, running lights) over black hull holdouts (layer 4)
var fxcam: Camera3D
var fx: TextureRect
var holdout_mat: StandardMaterial3D
var world: Node3D
var sky: ColorRect
var stars                     # film/starfield.gd (Node2D)
var dust                      # film/dust.gd (Node2D)
var flash: ColorRect
var ships: TextureRect
var fade: ColorRect
var caps: Array = []          # [Label, t_in, t_out]
var mats := {}                # key -> ShaderMaterial (toon)
var lit_keys: Array = []      # toon materials the flash lights
var glow_mats := {}
var beacon_mats := {}
var trail_mats := {}
var mesh_cache := {}
var spinners: Array = []      # [Node3D, rad/s]
var calib: MeshInstance3D
var n_ships := 0
var wall0 := 0

func _ready() -> void:
	wall0 = Time.get_ticks_msec()
	# Black clears, so the transparent 3D views hold exactly hull colour / added light (the sky covers the window).
	RenderingServer.set_default_clear_color(Color(0, 0, 0, 1))
	total = int(dur * FPS)
	t = t0
	var up = get_node_or_null("/root/Updater")
	if up != null and up.get("ui") != null:
		up.get("ui").visible = false
	get_window().size = Vector2i(lw, lh)
	_build_layers()
	_place_camera(FLASH_T)
	flash_w = _at_screen(FLASH_SCREEN.x, FLASH_SCREEN.y, FLASH_SCREEN.z)
	_build_materials()
	_build_fleet()
	_build_captions()
	_place_camera(t)
	_update_layers()

# --- layers ----------------------------------------------------------------------------------------------------------

func _full_rect(c: Control) -> void:
	c.position = Vector2.ZERO
	c.size = Vector2(lw, lh)

func _build_layers() -> void:
	var res := Vector2(lw, lh)
	sky = ColorRect.new()
	_full_rect(sky)
	var sm := ShaderMaterial.new()
	sm.shader = preload("res://film/shaders/sky.gdshader")
	sm.set_shader_parameter("band_n", BAND_N)
	sm.set_shader_parameter("tan_half", tan_half)
	sm.set_shader_parameter("res", res)
	sky.material = sm
	add_child(sky)

	stars = Starfield.new()
	stars.lw = float(lw)
	stars.lh = float(lh)
	stars.tan_half = tan_half
	stars.setup(1977, BAND_N)
	add_child(stars)

	flash = ColorRect.new()
	_full_rect(flash)
	var fm := ShaderMaterial.new()
	fm.shader = preload("res://film/shaders/flash.gdshader")
	fm.set_shader_parameter("res", res)
	fm.set_shader_parameter("wash_r", 630.0)   # 960-wide layout units
	flash.material = fm
	add_child(flash)

	# Two supersampled views of one 3D world. vp sees the hulls only (layer 1), so its alpha is pure hull coverage
	# for the comp's ink. fxvp sees the light (layer 2) drawn additively over black copies of the hulls (layer 4),
	# so engines and trails are hidden behind nearer hulls; it is added over the inked hulls and never outlined.
	var w3 := World3D.new()
	vp = SubViewport.new()
	vp.size = Vector2i(lw * ss, lh * ss)
	vp.transparent_bg = true
	vp.own_world_3d = false
	vp.world_3d = w3
	vp.msaa_3d = Viewport.MSAA_DISABLED
	vp.screen_space_aa = Viewport.SCREEN_SPACE_AA_DISABLED
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(vp)
	world = Node3D.new()
	vp.add_child(world)
	cam = Camera3D.new()
	cam.fov = FOV
	cam.near = 1.0
	cam.far = 3000.0
	cam.cull_mask = 1
	vp.add_child(cam)
	cam.current = true

	fxvp = SubViewport.new()
	fxvp.size = vp.size
	fxvp.transparent_bg = true
	fxvp.own_world_3d = false
	fxvp.world_3d = w3
	fxvp.msaa_3d = Viewport.MSAA_DISABLED
	fxvp.screen_space_aa = Viewport.SCREEN_SPACE_AA_DISABLED
	fxvp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(fxvp)
	fxcam = Camera3D.new()
	fxcam.fov = FOV
	fxcam.near = 1.0
	fxcam.far = 3000.0
	fxcam.cull_mask = 2 | 4
	fxvp.add_child(fxcam)
	fxcam.current = true

	holdout_mat = StandardMaterial3D.new()
	holdout_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	holdout_mat.albedo_color = Color.BLACK
	holdout_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	# A black backdrop just inside the far plane: the light view's colour is then exactly the added light, whatever
	# the viewport clears to (the project clear colour is not black).
	var bd := MeshInstance3D.new()
	var bq := QuadMesh.new()
	bq.size = Vector2(16000, 9000)
	bd.mesh = bq
	bd.material_override = holdout_mat
	bd.position = Vector3(0, 0, -2980)
	bd.layers = 4
	fxcam.add_child(bd)

	ships = TextureRect.new()
	_full_rect(ships)
	ships.texture = vp.get_texture()
	ships.stretch_mode = TextureRect.STRETCH_SCALE
	ships.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	ships.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR   # at each output px centre: the 2x2 supersample average
	var cm := ShaderMaterial.new()
	cm.shader = preload("res://film/shaders/comp.gdshader")
	cm.set_shader_parameter("out_px", Vector2(1.0 / float(lw), 1.0 / float(lh)))
	ships.material = cm
	add_child(ships)

	fx = TextureRect.new()
	_full_rect(fx)
	fx.texture = fxvp.get_texture()
	fx.stretch_mode = TextureRect.STRETCH_SCALE
	fx.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	fx.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	var xm := ShaderMaterial.new()
	xm.shader = preload("res://film/shaders/fx_add.gdshader")
	xm.set_shader_parameter("out_px", Vector2(1.0 / float(lw), 1.0 / float(lh)))
	fx.material = xm
	add_child(fx)

	dust = Dust.new()
	dust.lw = float(lw)
	dust.lh = float(lh)
	dust.tan_half = tan_half
	dust.setup(2077, 2400, Vector3(-12, -8, -2), Vector3(16, 14, 46))
	add_child(dust)

	fade = ColorRect.new()
	_full_rect(fade)
	var dm := ShaderMaterial.new()
	dm.shader = preload("res://film/shaders/dissolve.gdshader")
	dm.set_shader_parameter("progress", 0.0)
	fade.material = dm
	add_child(fade)

func _toon(ramp: Array, plate := 0.0, plate_var := 0.0, fire: Array = []) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = TOON
	for i in 4:
		m.set_shader_parameter("c%d" % i, ramp[i])
	m.set_shader_parameter("key_dir", KEY)
	m.set_shader_parameter("plate", plate)
	m.set_shader_parameter("plate_var", plate_var)
	m.set_shader_parameter("flash_pos", flash_w)
	var fr: Array = fire if fire.size() == 5 else P.FIRE
	for i in 5:
		m.set_shader_parameter("f%d" % i, fr[i])
	return m

func _emis(c: Color) -> ShaderMaterial:
	var m := _toon([c, c, c, c])
	m.set_shader_parameter("emissive", true)
	m.set_shader_parameter("em", c)
	return m

func _build_materials() -> void:
	var hull := [P.METAL[0], P.METAL[1], P.METAL[2], P.METAL[3]]
	var dark := [P.MOUNTAIN[0], P.METAL[0], P.MOUNTAIN[1], P.METAL[1]]
	var paint := [P.METAL[1], P.METAL[2], P.METAL[3], P.METAL[4]]
	var cargo := [P.ROOF[0], P.ROOF[1], P.ROOF[2], P.ROOF[3]]
	var solar := [P.INK, P.INK_SOFT, P.METAL[0], P.ICE[0]]
	# flash ramps (pass 4): what a face turns to where the flash lights it (warm = f[band], hot = f[band + 1]).
	# Hue-shifted per material so plating, dark trim, the red stripe and brass stay readable under the light.
	var hull_f := [P.MOUNTAIN[1], P.MOUNTAIN[3], P.MOUNTAIN[4], P.ROOF[4], P.FIRE[4]]
	var dark_f := [P.INK_SOFT, P.ROOF[0], P.MOUNTAIN[2], P.ROOF[2], P.ROOF[3]]
	var paint_f := [P.MOUNTAIN[3], P.MOUNTAIN[4], P.ROOF[4], P.FIRE[4], P.WHITE]
	var cargo_f := [P.ROOF[1], P.ROOF[2], P.ROOF[3], P.ROOF[4], P.FIRE[4]]
	var solar_f := [P.INK, P.INK_SOFT, P.ROOF[0], P.ROOF[2], P.ROOF[3]]
	# "_L" = the same look with plating sized for the capital ships (used automatically for their meshes)
	mats["hull"] = _toon(hull, 1.0, 0.25, hull_f)
	mats["hull_L"] = _toon(hull, 3.5, 0.25, hull_f)
	mats["dark"] = _toon(dark, 1.0, 0.0, dark_f)
	mats["dark_L"] = _toon(dark, 3.5, 0.0, dark_f)
	mats["paint"] = _toon(paint, 1.0, 0.2, paint_f)
	mats["paint_L"] = _toon(paint, 3.5, 0.2, paint_f)
	mats["cargo"] = _toon(cargo, 1.2, 0.2, cargo_f)
	mats["cargo_L"] = _toon(cargo, 3.0, 0.2, cargo_f)
	mats["solar"] = _toon(solar, 0.8, 0.0, solar_f)
	mats["solar_L"] = _toon(solar, 3.0, 0.0, solar_f)
	mats["red"] = _toon([P.CLOTH_RED[0], P.CLOTH_RED[1], P.CLOTH_RED[2], P.CLOTH_RED[3]], 1.0, 0.15,
		[P.CLOTH_RED[0], P.CLOTH_RED[1], P.CLOTH_RED[2], P.CLOTH_RED[3], P.ROOF[3]])
	mats["mark"] = _toon([P.BRASS[0], P.BRASS[1], P.BRASS[2], P.BRASS[3]], 0.0, 0.0,
		[P.BRASS[1], P.BRASS[2], P.BRASS[3], P.BRASS[4], P.FIRE[4]])
	# "_F" = finer plating for the flagship (it is twice the size on screen, so its plates read as small panels)
	mats["hull_F"] = _toon(hull, 2.2, 0.25, hull_f)
	mats["dark_F"] = _toon(dark, 2.2, 0.0, dark_f)
	mats["paint_F"] = _toon(paint, 2.2, 0.2, paint_f)
	mats["solar_F"] = _toon(solar, 2.0, 0.0, solar_f)
	# "_O" = ours: the same looks, kept lit by the flash although it sits far from it on screen (flash_floor)
	for k in ["hull", "dark", "paint", "cargo", "solar", "red", "mark"]:
		var mo: ShaderMaterial = mats[k].duplicate()
		mo.set_shader_parameter("flash_floor", OURS_FLASH_FLOOR)
		mats[k + "_O"] = mo
	# "_B" = ark B (film-a7): its capital-ship looks with a little more flash light on the faces turned to the camera,
	# so its flash-facing side warms a touch, as ours does. Only the near ark B uses them (built as variant 1).
	for k in ["hull", "dark", "paint", "cargo", "solar", "red", "mark"]:
		var mb: ShaderMaterial = (mats[k + "_L"] if mats.has(k + "_L") else mats[k]).duplicate()
		mb.set_shader_parameter("flash_face", ARKB_FLASH_FACE)
		mats[k + "_B"] = mb
	lit_keys = mats.keys()
	mats["win"] = _emis(P.FIRE[3])
	mats["win2"] = _emis(P.FIRE[2])
	mats["winhot"] = _emis(P.FIRE[4])
	mats["winoff"] = _emis(P.INK_SOFT)
	mats["ink"] = _emis(P.INK)
	mats["eng"] = _emis(P.ICE[3])
	mats["eng2"] = _emis(P.ICE[2])   # the flagship nozzles' hot core round the glow (fleet.gd nozzle())

func _glow_mat(r: float, flick: float) -> ShaderMaterial:
	var k := "%.2f/%.2f" % [snappedf(r, 0.05), flick]
	if not glow_mats.has(k):
		var m := ShaderMaterial.new()
		m.shader = GLOW
		m.set_shader_parameter("core", P.WHITE)
		m.set_shader_parameter("mid", P.ICE[3])
		m.set_shader_parameter("rim", P.ICE[1])
		m.set_shader_parameter("radius", snappedf(r, 0.05))
		m.set_shader_parameter("tan_half", tan_half)
		m.set_shader_parameter("vp_h", float(lh))
		m.set_shader_parameter("flick", flick)
		glow_mats[k] = m
	return glow_mats[k]

func _beacon_mat(kind: int, r: float) -> ShaderMaterial:
	var k := "%d/%.2f" % [kind, r]
	if not beacon_mats.has(k):
		var m := ShaderMaterial.new()
		m.shader = BEACON
		var cols := [P.FIRE[1], P.STAMINA[3], P.WHITE]
		m.set_shader_parameter("col", cols[kind])
		m.set_shader_parameter("core", P.FIRE[4] if kind == 0 else P.WHITE)
		m.set_shader_parameter("radius", r)
		m.set_shader_parameter("tan_half", tan_half)
		m.set_shader_parameter("vp_h", float(lh))
		m.set_shader_parameter("rate", 0.7 if kind == 2 else 1.0)
		m.set_shader_parameter("duty", 0.1 if kind == 2 else 0.4)
		beacon_mats[k] = m
	return beacon_mats[k]

func _trail_mat(w: float, l: float) -> ShaderMaterial:
	var k := "%.2f/%.1f" % [w, l]
	if not trail_mats.has(k):
		var m := ShaderMaterial.new()
		m.shader = TRAIL
		m.set_shader_parameter("c_core", P.ICE[3])
		m.set_shader_parameter("c_mid", P.ICE[2])
		m.set_shader_parameter("c_rim", P.ICE[1])
		m.set_shader_parameter("c_tail", P.ICE[0])
		m.set_shader_parameter("len", l)
		m.set_shader_parameter("width", w)
		m.set_shader_parameter("tan_half", tan_half)
		m.set_shader_parameter("vp_h", float(lh))
		trail_mats[k] = m
	return trail_mats[k]

# --- fleet -----------------------------------------------------------------------------------------------------------

const CAPITAL := ["flag_fore", "flag_aft", "ark_a", "ark_ring", "ark_b"]

func _ship_mesh(kind: String, detail: bool, variant: int) -> Array:
	var ck := "%s/%s/%d" % [kind, detail, variant]
	if mesh_cache.has(ck):
		return mesh_cache[ck]
	var f := Fleet.new()
	match kind:
		"hauler": f.hauler(detail, variant)
		"shuttle": f.shuttle(detail)
		"corvette": f.corvette(detail, variant)
		"ours": f.ours()
		"flag_fore": f.flag_fore()
		"flag_aft": f.flag_aft()
		"ark_a": f.ark_a()
		"ark_ring": f.ark_ring(10.0, 12.5, 3.0, 16, variant)
		"ark_b": f.ark_b()
	var mesh := f.commit()
	var big := kind in CAPITAL
	var fine := kind.begins_with("flag")
	var own := kind == "ours"
	var warm := kind == "ark_b" and variant == 1
	for i in f.keys.size():
		var key: String = f.keys[i]
		if own and mats.has(key + "_O"):
			key += "_O"
		elif warm and mats.has(key + "_B"):
			key += "_B"
		elif fine and mats.has(key + "_F"):
			key += "_F"
		elif big and mats.has(key + "_L"):
			key += "_L"
		mesh.surface_set_material(i, mats[key])
	var out := [mesh, f.glows, f.lights, f.trails]
	mesh_cache[ck] = out
	return out

## Adds a ship (mesh, engine glows, and for detailed ships running lights and exhaust trails) under parent.
func _add_ship(kind: String, pos: Vector3, s: float, yaw: float, roll: float, detail: bool, variant := 0,
		parent: Node3D = null, flick := 0.0) -> Node3D:
	var built := _ship_mesh(kind, detail, variant)
	var node := Node3D.new()
	node.transform = Transform3D(Basis(Vector3.UP, yaw) * Basis(Vector3(0, 0, 1), roll) * Basis().scaled(Vector3.ONE * s), pos)
	(parent if parent != null else world).add_child(node)
	if parent != null:
		s *= parent.global_transform.basis.get_scale().x   # glow / light / trail sizes are in world units
	var mi := MeshInstance3D.new()
	mi.mesh = built[0]
	node.add_child(mi)
	var ho := MeshInstance3D.new()   # black stand-in in the light view, so nearer hulls hide engines behind them
	ho.mesh = built[0]
	ho.material_override = holdout_mat
	ho.layers = 4
	mi.add_child(ho)
	for g in built[1]:
		node.add_child(_quad(g[0], _glow_mat(float(g[1]) * s, flick)))
	if detail:
		for l in built[2]:
			node.add_child(_quad(l[0], _beacon_mat(int(l[1]), float(l[2]) * s)))
		for tr in built[3]:
			var q := _quad(tr[0], _trail_mat(float(tr[1]) * s, float(tr[2])))
			q.extra_cull_margin = float(tr[2]) + 8.0
			node.add_child(q)
	if parent == null:
		n_ships += 1
	return node

func _quad(p: Vector3, m: ShaderMaterial) -> MeshInstance3D:
	var q := MeshInstance3D.new()
	var qm := QuadMesh.new()
	qm.size = Vector2.ONE
	q.mesh = qm
	q.material_override = m
	q.position = p
	q.extra_cull_margin = 4.0
	q.layers = 2
	return q

## World point at distance dist along the ray through screen pixel (sx, sy) (960x540) from the camera at t=4.5.
func _at_screen(sx: float, sy: float, dist: float) -> Vector3:
	var x := sx / REF_W * 2.0 - 1.0
	var y := 1.0 - sy / REF_H * 2.0
	var b := cam.global_transform.basis
	var d := (-b.z + b.x * x * tan_half * REF_W / REF_H + b.y * y * tan_half).normalized()
	return cam.global_transform.origin + d * dist

## Escorts flying in tight formation around a capital: [kind, offset (world units, capital's yaw frame), yaw, roll,
## variant, optional scale].
func _escorts(cpos: Vector3, cyaw: float, list: Array) -> void:
	var bas := Basis(Vector3.UP, cyaw)
	for e in list:
		var s := float(e[5]) if e.size() > 5 else 1.0
		_add_ship(e[0], cpos + bas * (e[1] as Vector3), s, cyaw + float(e[2]), float(e[3]), true, int(e[4]), null, 0.1)

func _build_fleet() -> void:
	_place_camera(4.5)   # screen-space placements below are as seen from the camera at t=4.5
	# the flagship leads, high and far, the biggest thing in frame (two meshes on one node, so a later shot can
	# break it in two); four corvettes hug it
	var fy := deg_to_rad(FLAG_YAW)
	var flag := _add_ship("flag_fore", FLAG_POS, FLAG_S, fy, 0.0, true, 0, null, 0.08)
	_add_ship("flag_aft", Vector3.ZERO, 1.0, 0.0, 0.0, true, 0, flag, 0.08)
	_escorts(FLAG_POS, fy, [["corvette", Vector3(-30, 34, -150), 0.03, 0.05, 0, 1.6],
		["corvette", Vector3(-36, -30, -80), -0.02, -0.06, 1, 1.6], ["corvette", Vector3(-40, -34, 40), 0.04, 0.08, 2, 1.6],
		["corvette", Vector3(-30, -30, 170), -0.03, -0.04, 3, 1.6]])
	# Ark A, the Wheel: two habitat rings turning slowly
	var ay := deg_to_rad(ARKA_YAW)
	var arka := _add_ship("ark_a", ARKA_POS, ARKA_S, ay, 0.0, true, 0, null, 0.08)
	for r in [[-14.0, 0.06, 1], [2.0, 0.06, 2]]:
		var sp := Node3D.new()
		sp.position = Vector3(0, 0, float(r[0]))
		arka.add_child(sp)
		_add_ship("ark_ring", Vector3.ZERO, 1.0, 0.0, 0.0, true, int(r[2]), sp)
		spinners.append([sp, float(r[1]), float(r[2])])
	_escorts(ARKA_POS, ay, [["corvette", Vector3(-18, 16, -30), 0.05, 0.1, 0, 1.0], ["shuttle", Vector3(-8, 12, 44), -0.03, -0.05, 1],
		["shuttle", Vector3(-20, -15, -8), -0.03, -0.08, 0], ["corvette", Vector3(-12, -12, 40), 0.02, 0.06, 1, 1.0]])
	# Ark B, the Stack
	var by := deg_to_rad(ARKB_YAW)
	var bpos := _at_screen(ARKB_SCREEN.x, ARKB_SCREEN.y, ARKB_SCREEN.z)
	_add_ship("ark_b", bpos, ARKB_S, by, 0.0, true, 1, null, 0.08)   # variant 1 = the "_B" looks
	# the corvette above it flies ahead of the flash (film-a7: it used to cross the flash core in A_3)
	_escorts(bpos, by, [["shuttle", Vector3(-30, 14, -50), 0.04, 0.08, 0], ["shuttle", Vector3(-24, -22, -14), -0.03, -0.06, 0],
		["corvette", Vector3(-30, -24, 34), 0.02, 0.05, 1, 1.0], ["corvette", Vector3(-10, 24, -20), -0.02, -0.08, 2, 1.0]])
	# ours, closest to camera
	_add_ship("ours", OURS_POS, 1.0, 0.0, 0.0, true, 0, null, 0.15)
	# a third capital far off, fading into the nebula
	_add_ship("ark_b", _at_screen(870, 80, 950), 1.5, deg_to_rad(-2.0), 0.0, true, 0, null, 0.08)
	# one mid-distance pair (a hauler with a shuttle tucked in beside it)
	for m in [[560, 232, 430, 6.0, Vector3(-6, 6, -10)]]:
		var p := _at_screen(float(m[0]), float(m[1]), float(m[2]))
		var yaw := deg_to_rad(float(m[3]))
		_add_ship("hauler", p, 1.0, yaw, 0.04 * sin(float(m[1])), true, 1, null, 0.12)
		_escorts(p, yaw, [["shuttle", m[4], 0.03, -0.06, 0]])
	# far specks along a few lanes, deep in the haze (film-a7: the second lane now runs left of the flash, under
	# the flagship's trails, so no speck sits on the flash core)
	var rng := RandomNumberGenerator.new()
	rng.seed = 40
	var lanes := [[Vector2(420, 190), Vector2(680, 175), 5], [Vector2(580, 120), Vector2(740, 110), 5],
		[Vector2(800, 275), Vector2(950, 290), 3], [Vector2(470, 290), Vector2(640, 310), 4],
		[Vector2(30, 400), Vector2(190, 440), 3],
		[Vector2(300, 20), Vector2(600, 28), 3]]
	for ln in lanes:
		var a: Vector2 = ln[0]
		var b: Vector2 = ln[1]
		var n: int = ln[2]
		for k in n:
			if n_ships >= 40:
				break
			var q := a.lerp(b, (float(k) + rng.randf_range(0.2, 0.8)) / float(n))
			q.y += rng.randf_range(-12.0, 12.0)
			var p := _at_screen(q.x, q.y, rng.randf_range(700.0, 1300.0))
			var kind := "hauler" if rng.randf() < 0.55 else "shuttle"
			var s := 0.5 if kind == "hauler" else 0.9
			_add_ship(kind, p, s, 0.1 + rng.randf_range(-0.05, 0.05), rng.randf_range(-0.1, 0.1), false, rng.randi_range(0, 2))
	# a few bright stars with small glints in the empty corners
	var glints := []
	for g in [Vector2(930, 30), Vector2(640, 20), Vector2(935, 505), Vector2(25, 40)]:
		glints.append(_at_screen(g.x, g.y, 1000.0) - cam.global_transform.origin)
	stars.add_glints(glints)
	print("SHOT_A: ships=%d" % n_ships)
	if t0 == 0.0:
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
	l.size = Vector2(lw, 72)
	l.modulate.a = 0.0
	add_child(l)
	caps.append([l, t_in, t_out])

# --- per frame -------------------------------------------------------------------------------------------------------

func _place_camera(tt: float) -> void:
	var p := clampf(tt / 8.6, 0.0, 1.0)
	var s := 1.0 - pow(1.0 - p, 2.0)
	var pos := C0.lerp(C1, s)
	var yaw := deg_to_rad(lerpf(YAW0, YAW1, s))
	var pitch := deg_to_rad(lerpf(PITCH0, PITCH1, s))
	var f := Vector3(sin(yaw) * cos(pitch), sin(pitch), -cos(yaw) * cos(pitch))
	cam.global_transform = Transform3D(Basis.looking_at(f, Vector3.UP), pos)
	if fxcam != null:
		fxcam.global_transform = cam.global_transform

func _flash_state(tt: float) -> Vector4:
	# x = amt (sky flare), y = radius (px at 640 wide), z = wash, w = hull light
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
	# fs.y is in 640-wide px; the flash shader works in 960-wide units, stars in output (1920) px
	var fp := cam.unproject_position(flash_w) / float(ss)   # the 3D camera renders at ss x: back to output px
	var fm: ShaderMaterial = flash.material
	fm.set_shader_parameter("fpos", fp)
	fm.set_shader_parameter("amt", fs.x)
	fm.set_shader_parameter("rad", fs.y * 1.5)
	fm.set_shader_parameter("wash", fs.z)
	stars.hide_px = fp
	stars.hide_r = fs.y * 3.0 * 2.2 if fs.x > 0.0 else 0.0
	for k in lit_keys:
		mats[k].set_shader_parameter("flash_amt", fs.w)
	var cmat: ShaderMaterial = ships.material
	cmat.set_shader_parameter("fpos", fp)
	cmat.set_shader_parameter("famt", fs.w)
	var burn := clampf((t - 7.4) / 0.8, 0.0, 1.0)   # after the flash the fleet opens its throttles
	for m in glow_mats.values():
		m.set_shader_parameter("t", t)
		m.set_shader_parameter("burn", burn)
	for m in beacon_mats.values():
		m.set_shader_parameter("t", t)
	for m in trail_mats.values():
		m.set_shader_parameter("t", t)
		m.set_shader_parameter("burn", burn)
	for sp in spinners:
		sp[0].rotation.z = t * float(sp[1]) + float(sp[2])
	dust.cam_pos = cam.global_transform.origin
	dust.cam_b = b
	dust.t = t
	dust.lit = fs.w
	var dm: ShaderMaterial = fade.material
	dm.set_shader_parameter("progress", clampf((t - 0.1) / 0.8, 0.0, 1.0) * 1.01)
	for c in caps:
		var a := clampf((t - float(c[1])) / 0.25, 0.0, 1.0) * clampf((float(c[2]) - t) / 0.25, 0.0, 1.0)
		c[0].modulate.a = a

func _process(_delta: float) -> void:
	if frame == 3 and calib != null:
		var img := vp.get_texture().get_image()
		var got := img.get_pixel((lw * ss) >> 1, (lh * ss) >> 1)
		print("SHOT_A: calib expected %s got %s" % [P.METAL[2].to_html(false), got.to_html(false)])
		calib.queue_free()
		calib = null
	_place_camera(t)
	_update_layers()
	frame += 1
	t = t0 + float(frame) / float(FPS)
	if frame > total:
		print("SHOT_A: done frames=%d wall_ms=%d" % [frame, Time.get_ticks_msec() - wall0])
		get_tree().quit()
