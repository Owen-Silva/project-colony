extends "res://tools/works_town_shots.gd"
## draw-night: the night picture with tiles against an older grade.gdshader, the SAME frozen frame through both, pixel by pixel
## (needs a real renderer; tools/cloud_night_same.sh). A tool, not a test: the game never loads it.
##   <godot> --path . --rendering-driver opengl3 --resolution 1280x720 --fixed-fps 30 -s tools/night_same.gd -- \
##      --ref=<old grade.gdshader> --out=<dir> [--fuzz=40] --town=young --no-title --seed=77
## Every case prints NIGHTSAME <name> diff=<pixels that differ> null=<old against old: is the frame really frozen?>.
const REACH := 4.0
var ref_mat := ShaderMaterial.new()
var new_mat := ShaderMaterial.new()
var cases := 0
var bad := 0
var not_frozen := 0

func _run() -> void:
	var ref := ""
	var fuzz := 40
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--ref="):
			ref = a.trim_prefix("--ref=")
		elif a.begins_with("--fuzz="):
			fuzz = a.trim_prefix("--fuzz=").to_int()
	ref_mat.shader = _still(FileAccess.get_file_as_string(ref))
	new_mat.shader = _still(FileAccess.get_file_as_string("res://game/art/grade.gdshader"))
	await _frames(2)
	if main.chunks != null:
		main.chunks.async_gen = false
	await _frames(BOOT)
	var s = main.sim
	Bench.build_colony(s, 12, 0)
	s.step()
	var home: Vector2i = s.colony.home
	var a1 := _town(s, home + Vector2i(-14, 2))
	var a2 := _town(s, home + Vector2i(18, 2))
	print("NIGHTSAME towns at %s and %s" % [a1, a2])
	root.size = sizes[0]
	DisplayServer.window_set_size(sizes[0])
	main.set_hand("")
	main.hud_hidden = true
	s.paused = true
	var times := {"dusk": Defs.NIGHT_START - 30 * 12, "midnight": Defs.NIGHT_START + (Defs.DAY_TICKS - Defs.NIGHT_START) / 2,
		"noon": Defs.NIGHT_START / 2}
	for zf: float in [0.5, 1.0, 2.0, 0.25]:
		main._set_zoom(zf)
		_hero_to(s, (a1 + a2) / 2 if zf < 1.0 else a1)      # far out: both towns in view
		await _frames(4)
		main.colony_view.levels_view.flush()
		for t: String in times:
			s.day_time = times[t]
			for wx: String in (["", "rain", "snow", "fog", "edge"] if t == "midnight" else [""]):
				await _shot_pair("z%s_%s%s" % [zf, t, "_" + wx if wx != "" else ""], wx)
	# made up lights and boxes over the real midnight town: every count, on and off screen, tiny to wider than the screen
	s.day_time = times["midnight"]
	var rng := RandomNumberGenerator.new()
	rng.seed = 1222
	for zf: float in [0.5, 1.0]:
		main._set_zoom(zf)
		_hero_to(s, a1)
		await _frames(SETTLE)
		main.colony_view.levels_view.flush()
		await _freeze(true)
		var vs: Vector2 = root.get_visible_rect().size
		for i in fuzz:
			_copy()
			var lights := []
			var wins := []
			for k in [0, 1, 32, 32, rng.randi_range(2, 31)][i % 5]:
				lights.append(Vector4(rng.randf_range(-0.2, 1.2) * vs.x, rng.randf_range(-0.2, 1.2) * vs.y,
					[rng.randf_range(1.0, 8.0), rng.randf_range(20.0, 200.0), rng.randf_range(20.0, 200.0), vs.x * 1.3][rng.randi() % 4], rng.randf()))
			for k in [24, 24, 1, 0, rng.randi_range(2, 23)][i % 5]:
				var p := Vector2(rng.randf_range(-0.1, 1.05) * vs.x, rng.randf_range(-0.1, 1.05) * vs.y)
				wins.append(Vector4(p.x, p.y, p.x + rng.randf_range(2.0, 200.0), p.y + rng.randf_range(2.0, 120.0)))
			if i % 5 == 4:                          # the screen's edges are hours apart (sun on)
				for m: ShaderMaterial in [ref_mat, new_mat]:
					m.set_shader_parameter("sun_edge", 1.0)
					m.set_shader_parameter("darkness_lr", Vector2(0.0, 0.65))
			_put(lights, wins, REACH * zf, vs)
			await _compare("fuzz_z%s_%d_L%d_W%d" % [zf, i, lights.size(), wins.size()])
		if zf == 0.5:                               # teeth: with the masks emptied the picture must change
			_copy()
			var none := PackedInt32Array()
			none.resize(NightOverlay.TILES_X * NightOverlay.TILES_Y * 2)
			new_mat.set_shader_parameter("tile_mask", none)
			var d := _diff(await _grab(ref_mat), await _grab(new_mat))
			print("NIGHTSAME teeth: empty masks change %d px" % d)
			if d == 0:
				bad += 1
		await _freeze(false)
	print("NIGHTSAME END cases=%d differ=%d not_frozen=%d errors=%d %s" % [cases, bad, not_frozen, cap.errors, cap.first_err])
	quit(0)

const NightOverlay = preload("res://game/night_overlay.gd")
const WeatherView = preload("res://game/weather_view.gd")

## The shader with its clock stopped, so two frames of it can be compared.
func _still(code: String) -> Shader:
	var re := RegEx.create_from_string("\\bTIME\\b")
	var sh := Shader.new()
	sh.code = re.sub(code, "7.3", true)
	return sh

func _shot_pair(label: String, wx: String) -> void:
	WeatherView.force = wx
	await _frames(SETTLE if wx == "" else 120)      # weather fades in over ~2 s
	await _freeze(true)
	_copy()
	var n = main.night
	var on := 0
	var bits := 0
	var tm = n.mat.get_shader_parameter("tile_mask")
	for i in NightOverlay.TILES_X * NightOverlay.TILES_Y:
		on += 1 if tm[i * 2 + 1] != 0 else 0
		for b in 32:
			bits += 1 if tm[i * 2] & (1 << b) != 0 else 0
	print("NIGHTSAME %s lights=%d boxes=%d lit_buildings=%d dark=%.2f rain=%.2f tiles_with_a_box=%d lights_a_tile=%.1f" % [label, n.light_count,
		n.window_count, main.colony_view.lit_windows().size(), n.darkness, n.rain, on, bits / float(NightOverlay.TILES_X * NightOverlay.TILES_Y)])
	await _compare(label, true)
	new_mat.set_shader_parameter("tiles_on", 0)     # the art sample's way: every light, every box
	await _compare(label + "_notiles")
	await _freeze(false)
	WeatherView.force = ""

## Both materials = what the game sent this frame; the old shader also gets the one rectangle it wants.
func _copy() -> void:
	for m: ShaderMaterial in [ref_mat, new_mat]:
		for u: Dictionary in m.shader.get_shader_uniform_list():
			m.set_shader_parameter(u.name, main.night.mat.get_shader_parameter(u.name))
	_bounds(ref_mat.get_shader_parameter("windows"), ref_mat.get_shader_parameter("window_count"), REACH * main.zoom)

func _bounds(wins, n: int, reach: float) -> void:
	var wb := Vector4(INF, INF, -INF, -INF)
	for i in n:
		var w: Vector4 = wins[i]
		wb = Vector4(minf(wb.x, w.x - reach), minf(wb.y, w.y - reach), maxf(wb.z, w.z + reach), maxf(wb.w, w.w + reach))
	ref_mat.set_shader_parameter("win_bounds", wb if n > 0 else Vector4.ZERO)

func _put(lights: Array, wins: Array, reach: float, vs: Vector2) -> void:
	var la := PackedVector4Array(lights)
	la.resize(32)
	var wa := PackedVector4Array(wins)
	wa.resize(24)
	for m: ShaderMaterial in [ref_mat, new_mat]:
		m.set_shader_parameter("lights", la)
		m.set_shader_parameter("light_count", lights.size())
		m.set_shader_parameter("windows", wa)
		m.set_shader_parameter("window_count", wins.size())
	_bounds(wa, wins.size(), reach)
	new_mat.set_shader_parameter("tiles_on", 1)
	new_mat.set_shader_parameter("tile_mask", NightOverlay.tile_masks(NightOverlay.tile_spans(lights, wins, reach, vs)))

## Nothing moves: no scripts and no shader clock.
func _freeze(on: bool) -> void:
	main.process_mode = Node.PROCESS_MODE_DISABLED if on else Node.PROCESS_MODE_INHERIT
	Engine.time_scale = 0.0 if on else 1.0
	if not on:
		main.night.rect.material = main.night.mat
	await _frames(2)

func _grab(m: ShaderMaterial) -> Image:
	main.night.rect.material = m
	await process_frame
	await RenderingServer.frame_post_draw
	return root.get_texture().get_image()

func _compare(label: String, save := false) -> void:
	var a: Image = await _grab(ref_mat)
	var b: Image = await _grab(new_mat)
	var c: Image = await _grab(ref_mat)
	var d := _diff(a, b)
	var z := _diff(a, c)
	cases += 1
	bad += 1 if d > 0 else 0
	not_frozen += 1 if z > 0 else 0
	print("NIGHTSAME %s %dx%d diff=%d null=%d" % [label, a.get_width(), a.get_height(), d, z])
	if d > 0 or save:
		a.save_png("%s/%s_old.png" % [out, label])
		b.save_png("%s/%s_new.png" % [out, label])

func _diff(a: Image, b: Image) -> int:
	var x := a.get_data()
	var y := b.get_data()
	if x == y:
		return 0
	var n := 0
	var bpp := x.size() / (a.get_width() * a.get_height())
	for i in range(0, x.size(), bpp):
		for k in bpp:
			if x[i + k] != y[i + k]:
				n += 1
				break
	return n
