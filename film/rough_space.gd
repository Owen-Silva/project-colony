extends "res://film/shot_a.gd"
## Rough cut ("The Last Ship"), the space segments, at BLOCKING quality (the right things in the right places at the
## right times; stand-ins are marked STAND-IN and listed in handoffs/film-rough.md). One script, four segments, picked
## by "-- seg=<id>" (timing from res://film/rough_cut.txt):
##   s2   scene 2: the home world, its cities going dark, shapes crossing it, ships rising
##   s3   scene 3 opening: the fleet far and wide, then a young man at a porthole (Shot A follows)
##   s4a  scene 4: the battle after Shot A's flash (Shot A's clock carries on: t = 9.0 + local time)
##   s4b  scene 4 after the wreck cut: ours is hit and falls toward the green planet; "Ours was the last ship."
## The enemy is never shown: only its weapon light (fire bolts), a shadow over our hulls, faces lit at the windows.

const RC = preload("res://film/rough_common.gd")
const BATTLE_T0 := 9.0                       # battle time tb = t - 9 (Shot A ends at t = 9.0)
const HOME_POS := Vector3(0, -20, -420)      # s2: the home world (never named)
const HOME_R := 100.0
const NEW_POS := Vector3(-451, -359, -2521)  # s4b: the green planet, ~2600 ahead-left of the battle camera
const NEW_R := 700.0
const OURS_HIT := 27.0                        # tb: the bolt that takes ours

class Paint extends Control:
	var fn: Callable
	func _draw() -> void:
		fn.call(self)

var mode := ""
var nfr := 0
var started := false
var ship_nodes: Array = []      # [kind, node, top_level]
var victims: Array = []         # [node, tk, bolt, pop, pop_mat, base_xf, axis, src, lights]
var flag: Node3D
var flag_xf: Transform3D
var aft: Node3D
var flag_lights: Array = []
var break_fire: MeshInstance3D
var break_mat: ShaderMaterial
var ours: Node3D
var ours_lights: Array = []
var ours_fire: MeshInstance3D
var ours_bolt: MeshInstance3D
var bolt_mat: StandardMaterial3D
var cities: Array = []          # [quad, t_out]
var risers: Array = []          # [quad, start, dir, t_start]
var paints: Array = []
var red: ColorRect
var black: ColorRect

func _ready() -> void:
	mode = RC.seg_id("s4a")
	nfr = RC.frames(mode)
	dur = float(nfr - 1) / float(FPS) + 0.0001
	if mode == "s4a" or mode == "s4b":
		t0 = BATTLE_T0 + float(RC.row(mode)["start"]) - float(RC.row("s4a")["start"])
	else:
		t0 = 0.0
	print("ROUGH: seg=%s frames=%d t0=%.2f" % [mode, nfr, t0])
	super._ready()
	started = true
	_place_camera(t)
	_update_layers()

func _battle() -> bool:
	return mode == "s4a" or mode == "s4b"

# --- building --------------------------------------------------------------------------------------------------------

func _add_ship(kind: String, pos: Vector3, s: float, yaw: float, roll: float, detail: bool, variant := 0,
		parent: Node3D = null, flick := 0.0) -> Node3D:
	var n := super._add_ship(kind, pos, s, yaw, roll, detail, variant, parent, flick)
	ship_nodes.append([kind, n, parent == null])
	return n

func _lights_of(n: Node) -> Array:
	var out: Array = []
	for c in n.get_children():
		if c is MeshInstance3D:
			if (c as MeshInstance3D).layers == 2:
				out.append(c)
		elif c is Node3D:
			out.append_array(_lights_of(c))
	return out

func _fire_mat(r: float) -> ShaderMaterial:
	var m: ShaderMaterial = _glow_mat(1.0, 0.3).duplicate()
	m.set_shader_parameter("core", P.FIRE[4])
	m.set_shader_parameter("mid", P.FIRE[3])
	m.set_shader_parameter("rim", P.FIRE[1])
	m.set_shader_parameter("radius", r)
	return m

func _bolt() -> MeshInstance3D:
	var b := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3.ONE
	b.mesh = bm
	b.material_override = bolt_mat
	b.layers = 2
	b.visible = false
	b.extra_cull_margin = 200.0
	world.add_child(b)
	return b

## A toon sphere (cel-shaded like the hulls) with raised patches (STAND-IN for real land/sea art), plus a holdout so
## lights behind it are hidden.
func _planet(c: Vector3, r: float, base: Array, patch: Array, patches: Array) -> void:
	var m := _toon(base, 0.0, 0.0)
	m.set_shader_parameter("haze_d", 100000.0)
	var pm := _toon(patch, 0.0, 0.0)
	pm.set_shader_parameter("haze_d", 100000.0)
	var sm := SphereMesh.new()
	sm.radius = r
	sm.height = r * 2.0
	sm.radial_segments = 96
	sm.rings = 48
	var mi := MeshInstance3D.new()
	mi.mesh = sm
	mi.material_override = m
	mi.position = c
	world.add_child(mi)
	var ho := MeshInstance3D.new()
	ho.mesh = sm
	ho.material_override = holdout_mat
	ho.layers = 4
	mi.add_child(ho)
	for p in patches:   # [normal, patch radius / r]
		var n: Vector3 = (p[0] as Vector3).normalized()
		var pr: float = float(p[1]) * r
		var ps := SphereMesh.new()
		ps.radius = pr
		ps.height = pr * 2.0
		ps.radial_segments = 48
		ps.rings = 24
		var pmi := MeshInstance3D.new()
		pmi.mesh = ps
		pmi.material_override = pm
		pmi.position = c + n * (r - pr + r * 0.025)
		world.add_child(pmi)

func _build_fleet() -> void:
	bolt_mat = StandardMaterial3D.new()
	bolt_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	bolt_mat.albedo_color = P.FIRE[3]
	if mode == "s2":
		_build_home()
		return
	super._build_fleet()
	for e in ship_nodes:
		if e[0] == "flag_fore" and flag == null:
			flag = e[1]
			flag_xf = flag.transform
		elif e[0] == "flag_aft" and aft == null:
			aft = e[1]
		elif e[0] == "ours":
			ours = e[1]
	if not _battle():
		return
	flag_lights = _lights_of(flag)
	ours_lights = _lights_of(ours)
	break_mat = _fire_mat(6.0)
	break_fire = _quad(flag.global_transform.origin, break_mat)
	world.add_child(break_fire)
	ours_fire = _quad(Vector3(0, 0.6, 1.5), _fire_mat(1.2))
	ours.add_child(ours_fire)
	ours_bolt = _bolt()
	_planet(NEW_POS, NEW_R, [P.LEAF[1], P.GRASS[1], P.GRASS[2], P.GRASS[3]],
		[P.WATER[0], P.WATER[1], P.WATER[2], P.WATER[3]],
		[[Vector3(0.3, 0.5, 0.6), 0.45], [Vector3(-0.4, 0.2, 0.8), 0.35], [Vector3(0.6, -0.2, 0.7), 0.3],
		[Vector3(-0.1, 0.8, 0.5), 0.3], [Vector3(0.0, -0.5, 0.85), 0.4]])
	# the victims: every other top-level ship, shuffled; most go dark in s4a, the rest after ours is hit
	var list: Array = []
	for e in ship_nodes:
		if e[2] and e[0] != "flag_fore" and e[0] != "ours":
			list.append(e)
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	for i in range(list.size() - 1, 0, -1):
		var j := rng.randi_range(0, i)
		var tmp = list[i]
		list[i] = list[j]
		list[j] = tmp
	var n_a := int(list.size() * 0.75)
	var near_arkb: Node3D = null
	for e in ship_nodes:
		if e[0] == "ark_b":
			near_arkb = e[1]
			break
	for i in list.size():
		var kind: String = list[i][0]
		var node: Node3D = list[i][1]
		var tk := 6.0 + 15.0 * float(i) / float(n_a) if i < n_a else 29.0 + 8.0 * float(i - n_a) / float(maxi(1, list.size() - n_a))
		tk += rng.randf_range(-0.2, 0.2)
		if kind == "ark_a":
			tk = 10.5
		elif kind == "ark_b":
			tk = 17.0 if node == near_arkb else 8.0
		var tgt := node.global_transform.origin
		var dist := tgt.distance_to(C1)
		var bas := Basis(Vector3.UP, deg_to_rad(YAW1))   # camera frame at C1 (roughly)
		var dir := (bas * Vector3(1.0, 0.18, 0.35)).normalized()
		var src := tgt + dir * dist * 0.6
		var pm := _fire_mat(maxf(2.0, dist * 0.012) * (3.0 if kind in CAPITAL else 1.0))
		var pop := _quad(tgt, pm)
		pop.visible = false
		world.add_child(pop)
		victims.append([node, tk, _bolt(), pop, pm, node.transform, Vector3(rng.randf_range(-1, 1), 0.3, rng.randf_range(-1, 1)).normalized(),
			src, _lights_of(node), float(pm.get_shader_parameter("radius"))])

func _build_home() -> void:
	_planet(HOME_POS, HOME_R, [P.WATER[0], P.WATER[1], P.WATER[2], P.WATER[3]],
		[P.GRASS[0], P.GRASS[1], P.GRASS[2], P.GRASS[3]],
		[[Vector3(0.35, -0.2, 0.9), 0.42], [Vector3(-0.5, 0.3, 0.8), 0.38], [Vector3(0.2, 0.55, 0.8), 0.3],
		[Vector3(0.7, 0.3, 0.6), 0.28], [Vector3(-0.2, -0.6, 0.75), 0.33], [Vector3(0.0, 1.0, 0.1), 0.25]])
	# city lights: warm clusters on the night side facing us; they go out in patches from 8 s to 17 s
	var rng := RandomNumberGenerator.new()
	rng.seed = 2
	var key := KEY.normalized()
	var made := 0
	var tries := 0
	while made < 14 and tries < 400:
		tries += 1
		var n := Vector3(rng.randf_range(-1, 1), rng.randf_range(-1, 1), rng.randf_range(0.2, 1)).normalized()
		if n.dot(key) > -0.08 or n.z < 0.35:
			continue
		var t_out := 8.0 + 9.0 * float(made) / 14.0 + rng.randf_range(-0.3, 0.3)
		for k in 9:
			var m := (n + Vector3(rng.randf_range(-1, 1), rng.randf_range(-1, 1), rng.randf_range(-1, 1)) * 0.07).normalized()
			var q := _quad(HOME_POS + m * HOME_R * 1.03, _fire_mat(rng.randf_range(0.5, 1.1)))
			world.add_child(q)
			cities.append([q, t_out + rng.randf_range(0.0, 0.5)])
		made += 1
	# ships rising off the surface from 12.5 s (engine lights only)
	for k in 18:
		var n := Vector3(rng.randf_range(-0.9, 0.9), rng.randf_range(-0.8, 0.8), rng.randf_range(0.4, 1)).normalized()
		var q := _quad(HOME_POS + n * HOME_R * 1.03, _glow_mat(0.9, 0.1))
		q.visible = false
		world.add_child(q)
		var dir := (n * 0.7 + Vector3(0.1, 0.35, 0.6)).normalized()
		risers.append([q, HOME_POS + n * HOME_R * 1.03, dir, 12.5 + rng.randf_range(0.0, 3.5)])

func _paint(fn: Callable) -> Paint:
	var p := Paint.new()
	p.fn = fn
	_full_rect(p)
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(p)
	paints.append(p)
	return p

func _build_captions() -> void:
	# overlays first (drawn under the captions, over the 3D)
	match mode:
		"s2":
			_paint(_paint_shapes)
			_caption("We had a home once.", 1.0, 4.5)
			_caption("Then they came.", 6.5, 9.5)
			_caption("Everyone who could reach a ship, ran.", 13.0, 17.5)
		"s3":
			_paint(_paint_porthole)
		"s4a":
			_paint(_paint_shadow)
			_paint(_paint_windows)
			_caption("They had followed us the whole way.", BATTLE_T0 + 3.5, BATTLE_T0 + 7.5)
		"s4b":
			red = ColorRect.new()
			_full_rect(red)
			red.color = Color(P.CLOTH_RED[2], 0.0)
			red.mouse_filter = Control.MOUSE_FILTER_IGNORE
			add_child(red)
			_caption("Ours was the last ship.", BATTLE_T0 + 33.5, BATTLE_T0 + 38.0)
	black = ColorRect.new()
	_full_rect(black)
	black.color = Color(0, 0, 0, 0)
	black.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(black)

# --- camera ----------------------------------------------------------------------------------------------------------

func _look(pos: Vector3, dir: Vector3) -> void:
	cam.global_transform = Transform3D(Basis.looking_at(dir.normalized(), Vector3.UP), pos)
	if fxcam != null:
		fxcam.global_transform = cam.global_transform

func _ours_pos(tb: float) -> Vector3:
	var dt := maxf(0.0, tb - OURS_HIT)
	var d := (NEW_POS - OURS_POS).normalized()
	return OURS_POS + d * (4.0 * dt + 4.5 * dt * dt) + Vector3(0, -1.0, 0) * dt

func _shake(tb: float) -> float:
	var a := 0.03 + 0.3 * exp(-maxf(tb, 0.0) * 1.2)
	if tb > OURS_HIT:
		a += 0.8 * exp(-(tb - OURS_HIT) * 0.7)
	return a

func _place_camera(tt: float) -> void:
	if not started:
		super._place_camera(tt)
		return
	match mode:
		"s2":
			var k := smoothstep(0.0, 19.6, tt)
			var pos := Vector3(0, 12, 0).lerp(Vector3(-6, 2, -120), k)
			_look(pos, HOME_POS + Vector3(-45, 35, 0) - pos)
		"s3":
			var pos := Vector3(-261, 152, 335) + Vector3(18, -4, -20) * tt
			_look(pos, Vector3(315, -31, -358) - pos)
		_:
			var tb := tt - BATTLE_T0
			super._place_camera(tt)
			var tr := cam.global_transform
			var pos := tr.origin
			var fwd := -tr.basis.z
			if tb > OURS_HIT:
				var k := smoothstep(OURS_HIT, OURS_HIT + 4.0, tb)
				var to := (_ours_pos(tb) - pos).normalized()
				fwd = fwd.slerp(to, k)
				pos += Vector3(0, 1.5, 6) * k
			var a := _shake(tb)
			var sx := sin(tt * 37.1) + 0.5 * sin(tt * 23.3 + 1.7)
			var sy := sin(tt * 29.7 + 0.4) + 0.5 * sin(tt * 17.9 + 2.3)
			pos += (tr.basis.x * sx + tr.basis.y * sy) * a
			fwd = (fwd + (tr.basis.x * sy + tr.basis.y * sx) * a * 0.004).normalized()
			_look(pos, fwd)

func _flash_state(tt: float) -> Vector4:
	if mode == "s2" or mode == "s3":
		return Vector4.ZERO
	if tt <= BATTLE_T0:
		return super._flash_state(tt)
	# after Shot A the flash dies away over a few seconds
	var f := super._flash_state(BATTLE_T0)
	var k := exp(-(tt - BATTLE_T0) / 2.2)
	return Vector4(f.x * k, f.y * (1.0 + (tt - BATTLE_T0) * 0.1), f.z * k, f.w * maxf(k, 0.0))

# --- per frame -------------------------------------------------------------------------------------------------------

func _update_layers() -> void:
	super._update_layers()
	if not started:
		return
	var local := t - t0
	match mode:
		"s2":
			_update_home()
		"s3":
			black.color.a = clampf((local - 5.5) / 0.5, 0.0, 1.0)
		_:
			_update_battle(t - BATTLE_T0)
	for p in paints:
		p.queue_redraw()

func _update_home() -> void:
	for c in cities:
		var q: MeshInstance3D = c[0]
		var to: float = c[1]
		var flick := sin(t * 31.0 + to * 7.0) > 0.2
		q.visible = t < to - 0.6 or (t < to and flick)
	for r in risers:
		var q: MeshInstance3D = r[0]
		var dt := t - float(r[3])
		q.visible = dt > 0.0
		if dt > 0.0:
			q.position = (r[1] as Vector3) + (r[2] as Vector3) * 9.0 * pow(dt, 1.6)

func _update_battle(tb: float) -> void:
	# the flagship breaks in two (Shot A's flash was the first hit)
	var b := clampf(tb / 4.0, 0.0, 1.0)
	var eb := 1.0 - pow(1.0 - b, 2.0)
	var ft := flag_xf
	ft.basis = Basis(Vector3(0, 0, 1), -0.05 * maxf(tb, 0.0)) * ft.basis
	ft.origin += Vector3(0, 3.0, 0) * eb
	flag.transform = ft
	aft.position = Vector3(0, -1.2, 5.0) * maxf(tb, 0.0) + Vector3(0, -2, 8) * eb
	aft.rotation = Vector3(0.035 * tb, 0.0, 0.06 * tb)
	for l in flag_lights:
		(l as Node3D).visible = tb < 0.6 or (tb < 1.2 and sin(tb * 40.0) > 0.0)
	break_fire.position = flag.global_transform.origin
	break_mat.set_shader_parameter("radius", 6.0 * (0.6 + 0.5 * sin(t * 9.0) * 0.3) * clampf(1.6 - tb * 0.05, 0.4, 1.6))
	break_mat.set_shader_parameter("t", t)
	# bolts in, ships go dark one by one
	for v in victims:
		var node: Node3D = v[0]
		var dt := tb - float(v[1])
		var bolt: MeshInstance3D = v[2]
		var src: Vector3 = v[7]
		var tgt: Vector3 = (v[5] as Transform3D).origin
		bolt.visible = dt >= -0.45 and dt < 0.0
		if bolt.visible:
			var k := (dt + 0.45) / 0.45
			var p := src.lerp(tgt, k)
			var d := tgt - src
			var w := maxf(0.25, p.distance_to(cam.global_transform.origin) * 0.0025)
			bolt.transform = Transform3D(Basis.looking_at(d.normalized(), Vector3.UP) * Basis.from_scale(Vector3(w, w, d.length() * 0.22)), p)
		for l in v[8]:
			(l as Node3D).visible = dt < 0.0
		var pop: MeshInstance3D = v[3]
		pop.visible = dt >= 0.0 and dt < 1.4
		if pop.visible:
			var pm: ShaderMaterial = v[4]
			pm.set_shader_parameter("radius", float(v[9]) * (0.3 + 1.6 * dt) * (1.0 - dt / 1.4))
			pm.set_shader_parameter("t", t)
		var xf: Transform3D = v[5]
		if dt > 0.0:
			xf.basis = Basis(v[6] as Vector3, dt * 0.08) * xf.basis
		node.transform = xf
	# ours: the bolt, the fire, the fall toward the planet
	var od := tb - OURS_HIT
	ours_bolt.visible = od >= -0.45 and od < 0.0
	if ours_bolt.visible:
		var bas := Basis(Vector3.UP, deg_to_rad(YAW1))
		var src := OURS_POS + (bas * Vector3(1.0, 0.25, 0.2)).normalized() * 60.0
		var p := src.lerp(OURS_POS, (od + 0.45) / 0.45)
		var d := OURS_POS - src
		ours_bolt.transform = Transform3D(Basis.looking_at(d.normalized(), Vector3.UP) * Basis.from_scale(Vector3(0.3, 0.3, d.length() * 0.3)), p)
	ours_fire.visible = od >= 0.0
	for l in ours_lights:
		if l != ours_fire:
			(l as Node3D).visible = od < 0.2 or (od < 1.5 and sin(tb * 33.0) > 0.3)
	var oxf := Transform3D(Basis(), _ours_pos(tb))
	if od > 0.0:
		oxf.basis = Basis(Vector3(0.3, 0.2, 1.0).normalized(), od * 0.55) * Basis(Vector3.UP, od * 0.12)
	ours.transform = oxf
	if red != null:
		red.color.a = 0.28 * clampf(1.0 - od / 4.0, 0.0, 1.0) * (0.5 + 0.5 * sin(od * TAU * 1.6)) if od >= 0.0 else 0.0
	if mode == "s4b":
		black.color.a = clampf((tb - 38.5) / 1.3, 0.0, 1.0)

# --- 2D overlays (STAND-INs) -----------------------------------------------------------------------------------------

func _soft_ellipse(c: Control, at: Vector2, rx: float, ry: float, col: Color, layers := 6) -> void:
	for i in layers:
		var k := 1.0 - float(i) / float(layers)
		c.draw_set_transform(at, 0.0, Vector2(rx * (0.55 + 0.45 * k), ry * (0.55 + 0.45 * k)))
		c.draw_circle(Vector2.ZERO, 1.0, Color(col, col.a / float(layers) * 1.6))
	c.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)

## s2: dark, out-of-focus shapes drift across the world (never the enemy itself: soft shadows only).
func _paint_shapes(c: Control) -> void:
	for s in [[3.0, 2300.0, 470.0, 620.0, 170.0, 95.0], [5.0, 2500.0, 640.0, 820.0, 230.0, 80.0], [8.0, 2300.0, 330.0, 520.0, 140.0, 110.0]]:
		var dt := t - float(s[0])
		if dt < 0.0:
			continue
		var x := float(s[1]) - dt * float(s[5])
		_soft_ellipse(c, Vector2(x, float(s[2])), float(s[3]), float(s[4]), Color(P.INK, 0.92))

## s3: a young man at a porthole, lit warm from inside, looking out at the fleet (from 3.2 s).
func _paint_porthole(c: Control) -> void:
	if t < 3.2:
		return
	c.draw_rect(Rect2(0, 0, 1920, 1080), P.METAL[0])
	for y in [140.0, 930.0]:
		c.draw_line(Vector2(0, y), Vector2(1920, y), P.INK_SOFT, 6.0)
	for x in [260.0, 1660.0]:
		c.draw_line(Vector2(x, 0), Vector2(x, 1080), P.INK_SOFT, 6.0)
	var ctr := Vector2(960, 540)
	c.draw_circle(ctr, 330, P.INK)
	c.draw_circle(ctr, 318, P.METAL[2])
	c.draw_circle(ctr, 290, P.INK)
	c.draw_circle(ctr, 282, P.FIRE[1].darkened(0.35))
	c.draw_circle(ctr + Vector2(60, -40), 200, P.FIRE[2].darkened(0.2))
	c.draw_circle(ctr + Vector2(80, -60), 110, P.FIRE[3].darkened(0.1))
	# his silhouette, back-lit, turned to the glass (head and shoulders)
	var dx := (t - 3.2) * 4.0
	var sil := P.INK_SOFT.darkened(0.3)
	_soft_ellipse(c, ctr + Vector2(-60 + dx, 230), 230, 120, Color(sil, 1.0), 1)
	c.draw_circle(ctr + Vector2(-70 + dx, 40), 92, sil)
	c.draw_rect(Rect2(ctr + Vector2(-110 + dx, 100), Vector2(80, 90)), sil)
	# a warm rim along his face
	c.draw_arc(ctr + Vector2(-70 + dx, 40), 92, -0.9, 0.9, 16, P.FIRE[3], 5.0)
	c.draw_arc(ctr, 250, -2.5, -1.8, 10, Color(P.WHITE, 0.25), 8.0)

## s4a: a shadow sweeping over the fleet (tb 9-12).
func _paint_shadow(c: Control) -> void:
	var tb := t - BATTLE_T0
	if tb < 9.0 or tb > 12.2:
		return
	var x := lerpf(-1400.0, 2600.0, (tb - 9.0) / 3.2)
	for i in 5:
		var w := 900.0 - 120.0 * float(i)
		var pts := PackedVector2Array([Vector2(x - w, -100), Vector2(x + w * 0.3, -100), Vector2(x + w * 0.3 - 500, 1180), Vector2(x - w - 500, 1180)])
		c.draw_colored_polygon(pts, Color(P.INK, 0.13))

## s4a: faces at three portholes, lit by flickering weapon light from outside (tb 12.5-16.5).
func _paint_windows(c: Control) -> void:
	var tb := t - BATTLE_T0
	if tb < 12.5 or tb >= 16.5:
		return
	var fl := clampf(0.45 + 0.4 * abs(sin(t * 13.0) * sin(t * 7.3 + 1.0)) + (0.5 if fmod(tb, 1.3) < 0.12 else 0.0), 0.0, 1.0)
	c.draw_rect(Rect2(0, 0, 1920, 1080), P.METAL[1].lerp(P.FIRE[1], 0.25 * fl))
	for y in [130.0, 900.0]:
		c.draw_line(Vector2(0, y), Vector2(1920, y), P.INK_SOFT, 6.0)
	for x in [160.0, 720.0, 1200.0, 1760.0]:
		c.draw_line(Vector2(x, 0), Vector2(x, 1080), P.INK_SOFT, 4.0)
	var wins := [[Vector2(440, 520), [Vector2(0, 0)]], [Vector2(960, 520), [Vector2(-60, 10), Vector2(70, 50)]], [Vector2(1480, 520), [Vector2(10, 0)]]]
	for w in wins:
		var ctr: Vector2 = w[0]
		c.draw_circle(ctr, 200, P.INK)
		c.draw_circle(ctr, 190, P.METAL[3].lerp(P.FIRE[3], 0.3 * fl))
		c.draw_circle(ctr, 168, P.INK)
		c.draw_circle(ctr, 160, P.INK_SOFT.darkened(0.4))
		var small := (w[1] as Array).size() > 1
		for i in (w[1] as Array).size():
			var off: Vector2 = w[1][i]
			var r := 52.0 if (small and i == 1) else 68.0
			_face(c, ctr + off, r, fl)
		c.draw_arc(ctr, 140, -2.6, -1.9, 10, Color(P.WHITE, 0.3), 6.0)

func _face(c: Control, at: Vector2, r: float, fl: float) -> void:
	var dark := P.SKIN[0].darkened(0.3)
	var lit := P.SKIN[2].lerp(P.FIRE[3], 0.45 * fl)
	_soft_ellipse(c, at + Vector2(0, r * 1.9), r * 1.7, r * 0.9, Color(P.CLOTH_TEAL[0], 1.0), 1)
	c.draw_circle(at, r, lit)
	c.draw_circle(at + Vector2(-r * 0.38, 0), r * 0.92, dark)
	c.draw_circle(at + Vector2(-r * 0.1, -r * 0.62), r * 0.7, P.HAIR[0])
	c.draw_circle(at + Vector2(r * 0.45, -r * 0.05), r * 0.09, P.INK)   # an eye on the lit side, wide
