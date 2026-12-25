extends "res://tools/qa/frame_ab.gd"
## Lane small-4: what the first opening of a menu is made of with empty shader caches. PROBE in the environment:
##   trace   every frame after the first press on Build, with its zoom and its parts
##   again   the shipped prewarm once more when the land's own art is in, then the same
##   ladder  everything hidden at the press; when the glide has ended the canvas items come back one draw class at a
##           time, two frames each: first frame minus second = what that class costs the first time it is drawn
##   key:N   the longest frame of the first and the second press on number key N (letters work too: key:Y)
##   crew    the same for the Works crew page (Government on key 6 first, then a click on its tab)
##   film    a small picture whenever the screen has changed, from the world's first frame to two seconds after the
##           loading covers went (film_*.png, FILM lines): does anything flash up?
## Always: the prewarm's stages, and when each loading cover went (ms since the world was made).

const PrewarmS := preload("res://game/prewarm.gd")
var mode := OS.get_environment("PROBE")
var cur := [0.0, 0.0, 0.0, 0.0]
var pw_stage := -2
var pw_cover := false
var land_cover := false
var was_bake := false
var t_make := 0
var hid := {}                    # CanvasItem -> true: kept hidden in the renderer
var lad := false                 # ... and so is every top item
var log_n := 0
var log_all := false

func _initialize() -> void:
	super()
	RenderingServer.frame_pre_draw.connect(_hide_now)

var film_n := 0
var film_end := 0
var film_last: Image = null

func _film() -> void:
	if mode != "film" or t_make == 0 or film_end < 0:
		return
	var up: bool = pw_cover or land_cover
	if up:
		film_end = 0
	elif film_end == 0:
		film_end = Time.get_ticks_msec() + 2000
	elif Time.get_ticks_msec() > film_end:
		film_end = -1
		return
	var img: Image = root.get_texture().get_image()
	if img == null or img.is_empty():
		return
	img.resize(480, 270, Image.INTERPOLATE_BILINEAR)
	img.convert(Image.FORMAT_RGB8)
	var most := 0
	if film_last != null:
		var a := img.get_data()
		var b := film_last.get_data()
		for i in range(0, a.size(), 97):
			most += int(absi(a[i] - b[i]) > 12)
	if film_last == null or most > 25:
		film_last = img
		film_n += 1
		img.save_png(qa.out.path_join("film_%03d.png" % film_n))
		print("FILM %03d t=%d prewarm=%s landing=%s stage=%d changed=%d" % [film_n, Time.get_ticks_msec() - t_make, pw_cover, land_cover, pw_stage, most])

func _ab_frame() -> void:
	var now := Time.get_ticks_usec()
	var from := ab_from
	cur = [(now - from) / 1000.0, 0.0, 0.0, 0.0]
	if ab_pre >= from and ab_post >= ab_pre:
		cur = [cur[0], (ab_pre - from) / 1000.0, (ab_post - ab_pre) / 1000.0, (now - ab_post) / 1000.0]
	super()
	if qa == null or main == null or main.sim == null or not main.playing:
		return
	if t_make == 0:
		t_make = Time.get_ticks_msec()
	var pw = null
	for c in main.get_children():
		if c.get_script() == PrewarmS and not c.is_queued_for_deletion():
			pw = c
	var st: int = pw.stage if pw != null else -1
	if st != pw_stage:
		print("PW t=%d stage %d -> %d last_frame=%s own_build=%s zoom=%.2f bake_pending=%s gen1_art=%s" % [Time.get_ticks_msec() - t_make,
			pw_stage, st, _p(cur), pw._own_build if pw != null else "-", main.zoom, main.chunks.bake_pending(), main.chunks.planet == null or main.chunks.planet.gen1])
		pw_stage = st
	var lc: bool = main.chunks.cover != null
	if lc != land_cover or (pw != null) != pw_cover or main.chunks.bake_pending() != was_bake:
		land_cover = lc
		pw_cover = pw != null
		was_bake = main.chunks.bake_pending()
		print("COVER t=%d prewarm=%s landing=%s bake_pending=%s" % [Time.get_ticks_msec() - t_make, pw_cover, land_cover, was_bake])
	_film()
	if log_n > 0:
		log_n -= 1
		if log_all or cur[0] > 200.0:
			print("TRACE %s zoom=%.3f far=%s far_renders=%d offscreen=%s" % [_p(cur), main.zoom, main.chunks.far, main.chunks.far_renders, main.chunks.offscreen])

func _p(a: Array) -> String:
	return "%d(%d|%d|%d)" % [a[0], a[1], a[2], a[3]]

func _tops() -> Array:
	var out := []
	for c in main.world_root.get_children():
		if c is CanvasItem:
			out.append(c)
	var todo: Array = [root]
	while not todo.is_empty():
		var n: Node = todo.pop_back()
		for c in n.get_children():
			if n is CanvasLayer and c is CanvasItem:
				out.append(c)
			todo.append(c)
	return out

func _hide_now() -> void:
	if lad:
		for c in _tops():
			RenderingServer.canvas_item_set_visible(c.get_canvas_item(), false)
	for c in hid:
		if is_instance_valid(c):
			RenderingServer.canvas_item_set_visible(c.get_canvas_item(), false)

func _class_of(n: CanvasItem) -> String:
	var m = n.material
	var mk := "-"
	if m is ShaderMaterial and m.shader != null:
		mk = m.shader.resource_path.get_file() if m.shader.resource_path != "" else "inline%d" % (hash(m.shader.code) % 100000)
	elif m is CanvasItemMaterial:
		mk = "cim_b%d_l%d" % [m.blend_mode, m.light_mode]
	var t = null
	for k in ["texture", "tex"]:
		if t == null and k in n and n.get(k) is Texture2D:
			t = n.get(k)
	var tk := "-"
	if t != null:
		tk = "%s %dx%d" % [t.get_class(), t.get_width(), t.get_height()]
	var sc = n.get_script()
	return "%s %s mat=%s tex=%s filter=%d" % [n.get_class(), sc.resource_path.get_file() if sc != null else "", mk, tk, n.texture_filter]

func _collect(n: Node, depth: int, top: String, groups: Dictionary) -> void:
	for c in n.get_children():
		if c is CanvasLayer or c is Viewport:
			continue
		if c is CanvasItem and c.visible:
			var k := "%s d%d %s" % [top, depth, _class_of(c)]
			if not groups.has(k):
				groups[k] = []
			groups[k].append(c)
			_collect(c, depth + 1, top, groups)
		elif not c is CanvasItem:
			_collect(c, depth + 1, top, groups)

func _ladder() -> void:
	var steps := []                      # [name, [items]]
	for t: CanvasItem in _tops():
		if not t.is_visible_in_tree():
			continue
		var nm := "%s/%s" % [t.get_parent().name, t.name]
		steps.append([nm + " itself " + _class_of(t), [t]])
		var g := {}
		_collect(t, 1, nm, g)
		var ks := g.keys()
		ks.sort_custom(func(a, b): return int(a.get_slice(" d", 1)) < int(b.get_slice(" d", 1)))
		for k in ks:
			steps.append([k + " x%d" % g[k].size(), g[k]])
	for t in _tops():
		hid[t] = true
	for s in steps:
		for c in s[1]:
			hid[c] = true
	lad = false
	var sum := 0.0
	print("LADDER steps=%d zoom=%.2f" % [steps.size(), main.zoom])
	for s in steps:
		for c in s[1]:
			if is_instance_valid(c):
				hid.erase(c)
				RenderingServer.canvas_item_set_visible(c.get_canvas_item(), c.visible)
		if String(s[0]).begins_with(String(main.world_root.name)) and s[0].contains(String(main.chunks.name)):
			main.chunks._far_drop()
		await process_frame
		await process_frame
		var a: Array = cur
		await process_frame
		var b: Array = cur
		var first: float = a[2] - b[2]
		sum += maxf(first, 0.0)
		if first >= 12.0:
			print("LADDER %4d ms first (%d then %d) %s" % [first, a[2], b[2], s[0]])
	print("LADDER SUM %d ms" % sum)

func _tour() -> void:
	if mode == "":
		await super()
		return
	var reg = main.menus
	ab_phase = "clear"
	await qa.release_all_keys()
	held_dir = Vector2i.ZERO
	await qa.esc_clear()
	await qa.wait(1.0)
	if mode == "again":
		PrewarmS.done = false
		log_n = 60
		main.prewarm()
		await qa.wait(4.0)
	var key: int = KEY_1
	if mode.begins_with("key:"):
		key = OS.find_keycode_from_string(mode.substr(4))
	if mode == "crew":
		key = KEY_6
		await qa.tap(key)
		await qa.wait(2.0)
	log_all = true
	log_n = 40 if mode in ["trace", "again"] else 0
	if mode == "ladder":
		lad = true
		await qa.wait(1.0)
	var opened := []
	for ph: String in ["open1", "close1", "open2"]:
		ab_phase = ph
		print("PRESS %s" % ph)
		if mode == "crew":
			var g = main.cit_ui.gov
			var id := "laws" if ph == "close1" else "crew"
			await qa.click(g.tab_buttons[id])
			print("CREW page %s visible=%s" % [id, g.pages[id].is_visible_in_tree()])
		else:
			await qa.tap(key)
		await qa.wait(2.5 if ph == "open1" else 1.5)
		opened.append(reg.open_slot())
		if ph == "open1":
			ab_phase = "end"
			if mode == "ladder":
				await _ladder()
			await qa.shot("probe_open")
	var row := ""
	for ph in ["make", "play", "clear", "open1", "close1", "open2"]:
		row += " %s=%s" % [ph, _p(ab_longest.get(ph, [-1.0, 0.0, 0.0, 0.0]))]
	print("PROBE RESULT mode=%s slot=%s%s" % [mode, opened, row])
	quit(0)
	await create_timer(30.0).timeout
