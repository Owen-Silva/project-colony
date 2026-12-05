extends Node2D
## Art style sample (phase 1): a small hand-laid valley drawn ONLY with the code-made art system.
##   <godot> --path . res://tools/art_sample.tscn [-- --shots=DIR --size=1280x720 --time=0.45 --zoom=2 --cycle]
## Keys: N next time of day · Z next zoom (0.25 .. 3) · H hud / home / off · C toggle day cycle.
## --shots=DIR saves day/night x default/strategy zoom + home screen PNGs to DIR, then quits.

const Art = preload("res://game/art/art.gd")
const Px = preload("res://game/art/px.gd")
const TM = preload("res://game/art/terrain_material.gd")
const Grade = preload("res://game/art/grade.gd")
const Ambient = preload("res://game/art/ambient.gd")
const Defs = preload("res://sim/defs.gd")
const T = Defs.Terrain
const W := 80
const H := 46
const TILE := 32
const ZOOMS := [0.25, 0.5, 1.0, 2.0, 3.0]
const TIMES := [0.45, 0.72, 0.9, 0.27]
const CENTER := Vector2(41.0, 23.5)
## [kind, tile x, tile y] = top-left of the footprint.
const BUILDINGS := [["shelter", 34, 20], ["storage", 37, 20], ["crate", 36, 23], ["campfire", 38, 23],
	["woodcutter", 32, 27], ["sawmill", 35, 26], ["forager", 40, 19], ["quarry", 46, 19], ["farm", 45, 25]]

var art
var map: Array = []
var tmat: ShaderMaterial
var world: Node2D
var shadows: Node2D
var objects: Node2D
var ambient
var grade
var hud: Control
var cam: Camera2D
var zoom_i := 3
var day_t := 0.45
var cycle := false
var hud_mode := "hud"
var actors: Array = []     # {"n": AnimatedSprite2D, "sh": Sprite2D, "kind", "a", "b", "t", "speed"}
var _t := 0.0

func _ready() -> void:
	var t0 := Time.get_ticks_usec()
	art = Art.get_set()
	var art_ms := (Time.get_ticks_usec() - t0) / 1000.0
	var args := _args()
	if args.has("size"):
		var p: PackedStringArray = args["size"].split("x")
		get_window().size = Vector2i(int(p[0]), int(p[1]))
	day_t = float(args.get("time", day_t))
	cycle = args.has("cycle")
	if args.has("zoom"):
		zoom_i = maxi(ZOOMS.find(float(args["zoom"])), 0)
	_build_map()
	world = Node2D.new(); add_child(world)
	var terrain := Sprite2D.new()
	terrain.texture = TM.id_texture(map)
	terrain.centered = false
	terrain.scale = Vector2(TILE, TILE)
	tmat = TM.make(art)
	terrain.material = tmat
	world.add_child(terrain)
	shadows = Node2D.new(); world.add_child(shadows)
	objects = Node2D.new(); objects.y_sort_enabled = true; world.add_child(objects)
	ambient = Ambient.new(); world.add_child(ambient); ambient.setup(art, 11)
	_place_objects()
	_place_actors()
	cam = Camera2D.new(); add_child(cam)
	cam.position = CENTER * TILE
	grade = Grade.new(); add_child(grade)
	for b in BUILDINGS:
		if b[0] == "campfire":
			var m := Node2D.new(); m.position = Vector2(b[1] * TILE + 16, b[2] * TILE + 20); world.add_child(m)
			grade.add_light(m, 150.0, 1.0, 0.1)
		elif b[0] == "shelter":
			var m2 := Node2D.new(); m2.position = Vector2(b[1] * TILE + 32, b[2] * TILE + 44); world.add_child(m2)
			grade.add_light(m2, 46.0, 0.45, 0.03)
	if ResourceLoader.exists("res://tools/art_sample_hud.gd"):
		var layer := CanvasLayer.new(); layer.layer = 10; add_child(layer)
		hud = load("res://tools/art_sample_hud.gd").new()
		layer.add_child(hud)
	_apply()
	print("ART startup ms: art build %.1f (%s), scene %.1f" % [art_ms, JSON.stringify(art.ms), (Time.get_ticks_usec() - t0) / 1000.0 - art_ms])
	if args.has("shots"):
		_shots(args["shots"])

func _args() -> Dictionary:
	var d := {}
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--"):
			var kv := a.substr(2).split("=", true, 1)
			d[kv[0]] = kv[1] if kv.size() > 1 else "1"
	return d

# --- Map -------------------------------------------------------------------------------------------

func _n(x: float, y: float, s: int, cell: float) -> float:
	return Px.noise(x, y, s, cell)

func _build_map() -> void:
	map.clear()
	for y in H:
		var row: Array = []
		for x in W:
			row.append(_tile(x, y))
		map.append(row)
	for b in BUILDINGS:
		var sz: Vector2i = Defs.BUILDINGS[b[0]]["size"]
		for dy in sz.y:
			for dx in sz.x:
				map[b[2] + dy][b[1] + dx] = T.DIRT
	for x in range(41, 45):
		map[26][x] = T.CROP
		map[27][x] = T.RIPE
		map[28][x] = T.FARMLAND
	for p in [[41, 21, T.BUSH], [42, 22, T.BUSH], [40, 22, T.BUSH_PICKED], [44, 21, T.BOULDER], [47, 22, T.BOULDER],
			[31, 22, T.STUMP], [32, 24, T.STUMP], [33, 21, T.GRAVEL], [25, 30, T.BUSH], [26, 31, T.BUSH]]:
		map[p[1]][p[0]] = p[2]

func _tile(x: int, y: int) -> int:
	var n := _n(x, y, 3, 4.0)
	var m := _n(x, y, 8, 3.0)
	# mountains: north band + a spur reaching down to the colony's north-east
	var mtop := 6.0 + n * 4.0
	if y < mtop or (x >= 43 and x <= 53 + int(n * 3) and y <= 17 + int(m * 1.5)):
		return T.MOUNTAIN
	if y < mtop + 2.0 and n > 0.45:
		return T.ROCK
	if x >= 42 and x <= 49 and y >= 18 and y <= 20 and m > 0.3:
		return T.ROCK
	# river from the spur down to a lake in the south-east
	var xr := 50.5 + 1.5 * sin(y * 0.35)
	var lake := Vector2((x - 61.0) / (13.0 + n * 3.0), (y - 37.0) / (8.0 + m * 2.0)).length()
	if (y >= 18 and y <= 36 and absf(x - xr) < 1.3) or lake < 1.0:
		return T.WATER
	if (y >= 18 and y <= 36 and absf(x - xr) < 2.4) or lake < 1.18:
		return T.SAND
	# forests: west block, north-east patch
	if x < 31 + int(n * 3.0) and y >= 9 and y <= 44:
		return T.FOREST
	if x >= 56 and y >= 9 and y <= 25 and m > 0.35:
		return T.FOREST
	if x >= 8 and x <= 13 and y >= 40:
		return T.ROCK
	if Px.rand01(x, y, 41) < 0.02:
		return T.BOULDER
	if Px.rand01(x, y, 42) < 0.02:
		return T.BUSH
	return T.GRASS

# --- Objects ---------------------------------------------------------------------------------------

func _names(prefix: String) -> Array:
	var out: Array = []
	for n: String in art.images:
		if n.begins_with(prefix) and not n.contains(".") and not n.contains("#"):
			out.append(n)
	out.sort()
	return out

func _add_sprite(name: String, pos: Vector2, flip: bool = false, mat: Material = null) -> Sprite2D:
	if not art.has(name):
		return null
	var s: Sprite2D = art.make_sprite(name)
	s.position = pos
	if flip:
		s.flip_h = true
		s.offset.x = -(art.size(name).x - art.origin(name).x)
	if mat:
		s.material = mat
	objects.add_child(s)
	var sh_name := name + ".shadow"
	if art.has(sh_name):
		var sh: Sprite2D = art.make_sprite(sh_name)
		sh.position = pos
		shadows.add_child(sh)
	return s

func _shadow(size: String, pos: Vector2) -> Sprite2D:
	var sh: Sprite2D = art.make_sprite("shadow/" + size)
	sh.position = pos
	shadows.add_child(sh)
	return sh

func _place_objects() -> void:
	var sway := ShaderMaterial.new()
	sway.shader = load("res://game/art/sway.gdshader")
	sway.set_shader_parameter("amp", 1.6); sway.set_shader_parameter("height", 80.0)
	var tuft_sway := ShaderMaterial.new()
	tuft_sway.shader = sway.shader
	tuft_sway.set_shader_parameter("amp", 1.0); tuft_sway.set_shader_parameter("height", 10.0)
	tuft_sway.set_shader_parameter("speed", 2.0)
	var trees := _names("tree/")
	var boulders := _names("boulder/")
	var stumps := _names("stump/")
	var tufts := _names("tuft/")
	var flowers := _names("flower/")
	for y in H:
		for x in W:
			var t: int = map[y][x]
			var h := Px.hash3(x, y, 99)
			var foot := Vector2(x * TILE + 16, y * TILE + 26)
			var j := Vector2((h % 7) - 3, ((h >> 4) % 5) - 2)
			match t:
				T.FOREST:
					if not trees.is_empty():
						var s := _add_sprite(trees[h % trees.size()], foot + j, (h >> 8) % 2 == 0, sway)
						if s and (x == 30 or x == 57) and y % 3 == 0:
							ambient.add_leaf_source(foot + Vector2(0, -56), 18.0)
						if s and not art.has(trees[h % trees.size()] + ".shadow"):
							_shadow("xl", foot + j)
				T.BUSH, T.BUSH_PICKED:
					if _add_sprite(Art.terrain_sprite(t), foot + Vector2(0, 2), h % 2 == 0, sway):
						_shadow("l", foot + Vector2(0, 2))
				T.BOULDER:
					if not boulders.is_empty() and _add_sprite(boulders[h % boulders.size()], foot + Vector2(0, 2), h % 2 == 0):
						_shadow("l", foot + Vector2(0, 2))
				T.STUMP:
					if not stumps.is_empty() and _add_sprite(stumps[h % stumps.size()], foot):
						_shadow("m", foot)
				T.CROP, T.RIPE:
					_add_sprite(Art.terrain_sprite(t), Vector2(x * TILE + 16, y * TILE + 31))
				T.GRASS:
					var r := Px.rand01(x, y, 7)
					if r < 0.22 and not tufts.is_empty():
						_add_sprite(tufts[h % tufts.size()], Vector2(x * TILE + 4 + h % 24, y * TILE + 8 + (h >> 5) % 22), false, tuft_sway)
					elif r < 0.27 and not flowers.is_empty():
						_add_sprite(flowers[h % flowers.size()], Vector2(x * TILE + 6 + h % 20, y * TILE + 10 + (h >> 5) % 18))
	for b in BUILDINGS:
		var sz: Vector2i = Defs.BUILDINGS[b[0]]["size"]
		var foot := Vector2((b[1] + sz.x / 2.0) * TILE, (b[2] + sz.y) * TILE - 1)
		var s := _add_sprite(Art.building_sprite(b[0]), foot)
		if s and not art.has(Art.building_sprite(b[0]) + ".shadow"):
			_shadow("xxl" if sz.x > 1 else "l", foot + Vector2(4, -4))
		if b[0] == "campfire":
			if s and art.has("fx/flame"):
				var f: AnimatedSprite2D = AnimatedSprite2D.new()
				f.sprite_frames = art.sprite_frames({"burn": "fx/flame"})
				f.centered = false
				f.offset = -Vector2(art.origin("fx/flame"))
				f.position = Vector2(0, -15)
				f.play("burn")
				s.add_child(f)
			ambient.add_embers(foot + Vector2(0, -14))
	ambient.add_butterflies(Vector2(42 * TILE, 21 * TILE), 2)
	ambient.add_butterflies(Vector2(39 * TILE, 28 * TILE), 2)

# --- Characters ------------------------------------------------------------------------------------

func _actor(kind: String, anim: String, a: Vector2, b: Vector2, speed: float, shadow: String, flip: bool = false) -> void:
	var start := "idle" if anim == "cycle" else anim
	if not art.has(kind + "/" + start):
		return
	var n: AnimatedSprite2D = art.make_anim(kind, start)
	n.position = a
	n.flip_h = flip
	if flip:
		n.offset.x = -(art.size(kind + "/" + start).x - art.origin(kind + "/" + start).x)
	objects.add_child(n)
	var sh := _shadow(shadow, a)
	actors.append({"n": n, "sh": sh, "kind": kind, "anim": anim, "a": a, "b": b, "speed": speed, "t": randf() * 3.0, "flip0": flip})

func _place_actors() -> void:
	var tp := func(x: float, y: float) -> Vector2: return Vector2(x * TILE, y * TILE)
	_actor("colonist", "chop", tp.call(32.15, 23.85), Vector2.ZERO, 0.0, "m", true)
	_actor("colonist", "carry", tp.call(33.5, 25.6), tp.call(37.5, 22.9), 34.0, "m")
	_actor("colonist", "walk", tp.call(38.0, 29.4), tp.call(44.0, 29.4), 30.0, "m")
	_actor("colonist", "idle", tp.call(39.9, 24.5), Vector2.ZERO, 0.0, "m", true)
	_actor("hero", "cycle", tp.call(41.5, 24.7), tp.call(43.5, 24.7), 40.0, "m")
	_actor("sheep", "graze", tp.call(43.0, 23.6), Vector2.ZERO, 0.0, "m")
	_actor("sheep", "idle", tp.call(44.6, 23.2), Vector2.ZERO, 0.0, "m", true)
	_actor("sheep", "walk", tp.call(37.0, 30.5), tp.call(41.0, 30.5), 14.0, "m")

func _anim_actor(d: Dictionary, delta: float) -> void:
	var n: AnimatedSprite2D = d["n"]
	d["t"] += delta
	var anim: String = d["anim"]
	if d["kind"] == "hero":
		# idle 1.5 s -> walk to b -> attack 1 s -> walk back -> attack
		var ph: float = fmod(d["t"], 7.0)
		var a: Vector2 = d["a"]; var b: Vector2 = d["b"]
		if ph < 1.5: _play(n, "idle"); n.position = a; _face(d, false)
		elif ph < 3.0: _play(n, "walk"); n.position = a.lerp(b, (ph - 1.5) / 1.5).round(); _face(d, false)
		elif ph < 4.0: _play(n, "attack"); n.position = b
		elif ph < 5.5: _play(n, "walk"); n.position = b.lerp(a, (ph - 4.0) / 1.5).round(); _face(d, true)
		else: _play(n, "attack"); n.position = a; _face(d, true)
	elif d["speed"] > 0.0:
		var a2: Vector2 = d["a"]; var b2: Vector2 = d["b"]
		var len := a2.distance_to(b2)
		var dist: float = fmod(d["t"] * d["speed"], len * 2.0)
		var back := dist > len
		n.position = (a2.lerp(b2, (2.0 * len - dist) / len if back else dist / len)).round()
		_face(d, (b2.x < a2.x) != back)
		_play(n, anim)
	elif d["kind"] == "sheep":
		var ph2: float = fmod(d["t"] + n.position.x * 0.01, 6.0)
		_play(n, "graze" if ph2 < 3.5 else "idle")
	(d["sh"] as Sprite2D).position = n.position

func _play(n: AnimatedSprite2D, a: String) -> void:
	if n.animation != a and n.sprite_frames.has_animation(a):
		n.play(a)

func _face(d: Dictionary, left: bool) -> void:
	var n: AnimatedSprite2D = d["n"]
	var name := "%s/%s" % [d["kind"], n.animation]
	n.flip_h = left
	n.offset.x = -(art.size(name).x - art.origin(name).x) if left else -float(art.origin(name).x)

# --- View ------------------------------------------------------------------------------------------

func _apply() -> void:
	var z: float = ZOOMS[zoom_i]
	cam.zoom = Vector2(z, z)
	cam.position = (CENTER * TILE).round()
	tmat.set_shader_parameter("zoom", z)
	world.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST if z >= 1.0 else CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	grade.set_day_time(day_t)
	ambient.night = Grade.curve(day_t)[1] > 0.4
	if hud:
		hud.visible = hud_mode != "off"
		if hud_mode != "off" and hud.has_method("set_mode"):
			hud.set_mode(hud_mode)

func _process(delta: float) -> void:
	_t += delta
	if cycle:
		day_t = fposmod(day_t + delta / 60.0, 1.0)
		grade.set_day_time(day_t)
		ambient.night = Grade.curve(day_t)[1] > 0.4
	for d in actors:
		_anim_actor(d, delta)

func _unhandled_input(e: InputEvent) -> void:
	if e is InputEventKey and e.pressed and not e.echo:
		match e.keycode:
			KEY_N: day_t = TIMES[(TIMES.find(day_t) + 1) % TIMES.size()] if TIMES.has(day_t) else TIMES[0]
			KEY_Z: zoom_i = (zoom_i + 1) % ZOOMS.size()
			KEY_H: hud_mode = {"hud": "home", "home": "off", "off": "hud"}[hud_mode]
			KEY_C: cycle = not cycle
		_apply()

func _shots(dir: String) -> void:
	DirAccess.make_dir_recursive_absolute(dir)
	var plan := [["day_default", 0.45, 3, "hud"], ["night_default", 0.9, 3, "hud"], ["dusk_default", 0.72, 3, "off"],
		["day_strategy", 0.45, 1, "off"], ["night_strategy", 0.9, 1, "off"], ["day_close", 0.45, 4, "off"],
		["home", 0.45, 3, "home"]]
	for p in plan:
		day_t = p[1]; zoom_i = p[2]; hud_mode = p[3]
		_apply()
		for i in 40:
			await get_tree().process_frame
		await RenderingServer.frame_post_draw
		var path: String = dir.path_join(p[0] + ".png")
		get_viewport().get_texture().get_image().save_png(path)
		print("shot ", path)
	get_tree().quit()
