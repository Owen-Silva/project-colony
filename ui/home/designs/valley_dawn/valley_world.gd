extends Node2D
## Valley Dawn's world: a real frontier valley from the game's own generator (sim/world_gen.gd, fixed
## seed + window, found with find_valley.gd), drawn with the shared art system exactly like the game
## (terrain shader, tree/bush/boulder sprites, colonists, buildings, ambient life), plus this design's
## own layers: morning mist pooled in the low ground (from the generator's elevation), a sun sheen on
## the river and campfire smoke.
## Local coords: region tile (x, y) covers px [x*32, x*32+32). Everything that moves is a function of
## the loop phase u in [0, 1) (set_phase), so phase 0 and phase 1 render the same frame.

const WorldGen = preload("res://sim/world_gen.gd")
const Defs = preload("res://sim/defs.gd")
const Art = preload("res://game/art/art.gd")
const Px = preload("res://game/art/px.gd")
const P = preload("res://game/art/palette.gd")
const TM = preload("res://game/art/terrain_material.gd")
const Ambient = preload("res://game/art/ambient.gd")
const VArt = preload("res://ui/home/designs/valley_dawn/valley_art.gd")
const T = Defs.Terrain
const DIR := "res://ui/home/designs/valley_dawn/"

const SEED := 6                              # world seed (planet terrain is real: WorldGen.new(SEED))
const ORIGIN := Vector2i(3692, 2611)         # region top-left in world tiles
const RW := 68                               # region size in tiles (covers the whole drift path at
const RH := 38                               #   any 16:9..21:9 view, see design.gd)
const TILE := 32
## Camera drift: a figure-eight (1:2 Lissajous) round PATH_C, in tiles. Speeds ease to zero at the
## ends, and phase 1 is exactly phase 0, so the loop has no seam.
const PATH_C := Vector2(37.5, 17.0)
const PATH_A := Vector2(9.0, -4.0)            # negative y: heading east the view rises to the meadow, not the rocks
## The camp (region tiles). Footprints become dirt like a real placement does.
const CAMP := [["shelter", 47, 15], ["crate", 46, 18], ["campfire", 49, 18], ["site", 51, 16]]
const FIRE := Vector2(49.5, 18.75)           # campfire foot point (tiles)
const SMOKE_PUFFS := 10
const SMOKE_CYCLES := 25                     # smoke rise cycles per loop (whole number: seamless)

var art
var map: Array = []                         # rows of terrain ids (region)
var elev: Array = []                        # rows of elevation floats (mist)
var gen_ms := 0.0
var prof := {}                              # build step -> ms (startup report)
var objects: Node2D
var ambient
var fire_node: Node2D
var shelter_node: Node2D
var _mist_mat: ShaderMaterial
var _sheen_mat: ShaderMaterial
var _smoke: Node2D
var _actors: Array = []                     # {"n", "sh", "kind", "mode", ...}
var _puffs: Array[Texture2D] = []
var _u := 0.0

func build() -> void:
	art = Art.get_set()
	var t0 := Time.get_ticks_usec()
	_gen()
	gen_ms = (Time.get_ticks_usec() - t0) / 1000.0
	var t1 := Time.get_ticks_usec()
	var terrain := Sprite2D.new()
	terrain.name = "Terrain"
	terrain.texture = TM.id_texture(map)
	terrain.centered = false
	terrain.scale = Vector2(TILE, TILE)
	var tmat := TM.make(art, 1.0)
	tmat.set_shader_parameter("origin_tiles", Vector2(ORIGIN))
	terrain.material = tmat
	add_child(terrain)
	_add_sheen()
	var shadows := Node2D.new(); shadows.name = "Shadows"; add_child(shadows)
	objects = Node2D.new(); objects.name = "Objects"; objects.y_sort_enabled = true; add_child(objects)
	ambient = Ambient.new(); ambient.name = "Ambient"; add_child(ambient); ambient.setup(art, 61)
	prof["terrain"] = (Time.get_ticks_usec() - t1) / 1000.0
	t1 = Time.get_ticks_usec()
	_place_objects(shadows)
	_place_camp(shadows)
	_place_actors(shadows)
	prof["objects"] = (Time.get_ticks_usec() - t1) / 1000.0
	t1 = Time.get_ticks_usec()
	_smoke = Node2D.new(); _smoke.name = "Smoke"; add_child(_smoke)
	_smoke.draw.connect(_draw_smoke)
	_puffs = VArt.get_art()["puffs"]
	_add_mist()
	prof["mist+own art"] = (Time.get_ticks_usec() - t1) / 1000.0

# --- Terrain from the real generator ---------------------------------------------------------------

func _gen() -> void:
	var g = WorldGen.new(SEED)
	map.clear(); elev.clear()
	for y in RH:
		var row: Array = []
		var erow: Array = []
		for x in RW:
			row.append(g.terrain_at(ORIGIN.x + x, ORIGIN.y + y))
			erow.append(g.elevation_at(ORIGIN.x + x, ORIGIN.y + y))
		map.append(row); elev.append(erow)
	# The camp: footprints become dirt, the ground round the fire is cleared, two stumps where the
	# first logs came from (a real colony would have done the same).
	for c in CAMP:
		var sz: Vector2i = Vector2i(2, 2) if c[0] == "site" else Defs.BUILDINGS[c[0]]["size"]
		for dy in sz.y:
			for dx in sz.x:
				map[c[2] + dy][c[1] + dx] = T.DIRT
	for y in range(13, 22):
		for x in range(44, 55):
			if map[y][x] == T.BUSH or map[y][x] == T.BOULDER:
				map[y][x] = T.GRASS
	map[20][45] = T.STUMP
	map[14][44] = T.STUMP
	map[19][50] = T.GRAVEL

func tile_px(x: float, y: float) -> Vector2:
	return Vector2(x * TILE, y * TILE)

## View centre (local px) at loop phase u.
static func cam_center(u: float) -> Vector2:
	var a := TAU * u
	return (PATH_C + Vector2(PATH_A.x * sin(a), PATH_A.y * sin(2.0 * a))) * TILE

# --- Objects (same placement rules as the art sample / phase 2 object layer) -----------------------

func _names(prefix: String) -> Array:
	var out: Array = []
	for n: String in art.images:
		if n.begins_with(prefix) and not n.contains(".") and not n.contains("#"):
			out.append(n)
	out.sort()
	return out

func _sprite(parent: Node2D, shadows: Node2D, name: String, pos: Vector2, flip: bool = false, mat: Material = null) -> Sprite2D:
	if not art.has(name):
		return null
	var s: Sprite2D = art.make_sprite(name)
	s.position = pos
	if flip:
		s.flip_h = true
		s.offset.x = -(art.size(name).x - art.origin(name).x)
	if mat:
		s.material = mat
	parent.add_child(s)
	if art.has(name + ".shadow"):
		var sh: Sprite2D = art.make_sprite(name + ".shadow")
		sh.position = pos
		shadows.add_child(sh)
	return s

func _shadow(shadows: Node2D, size: String, pos: Vector2) -> Sprite2D:
	var sh: Sprite2D = art.make_sprite("shadow/" + size)
	sh.position = pos
	shadows.add_child(sh)
	return sh

func _place_objects(shadows: Node2D) -> void:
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
	var leaf_n := 0
	for y in RH:
		for x in RW:
			var t: int = map[y][x]
			var h := Px.hash3(ORIGIN.x + x, ORIGIN.y + y, 99)
			var foot := Vector2(x * TILE + 16, y * TILE + 26)
			var j := Vector2((h % 7) - 3, ((h >> 4) % 5) - 2)
			match t:
				T.FOREST:
					if trees.is_empty():
						continue
					var nm: String = trees[h % trees.size()]
					var s := _sprite(objects, shadows, nm, foot + j, (h >> 8) % 2 == 0, sway)
					if s and not art.has(nm + ".shadow"):
						_shadow(shadows, "xl", foot + j)
					# leaves drift from the forest edge (a tree with open ground east of it)
					if s and x + 1 < RW and map[y][x + 1] != T.FOREST and h % 3 == 0 and leaf_n < 40:
						ambient.add_leaf_source(foot + Vector2(0, -56), 18.0)
						leaf_n += 1
				T.BUSH, T.BUSH_PICKED:
					if _sprite(objects, shadows, Art.terrain_sprite(t), foot + Vector2(0, 2), h % 2 == 0, sway):
						_shadow(shadows, "l", foot + Vector2(0, 2))
				T.BOULDER:
					if not boulders.is_empty() and _sprite(objects, shadows, boulders[h % boulders.size()], foot + Vector2(0, 2), h % 2 == 0):
						_shadow(shadows, "l", foot + Vector2(0, 2))
				T.STUMP:
					if not stumps.is_empty() and _sprite(objects, shadows, stumps[h % stumps.size()], foot):
						_shadow(shadows, "m", foot)
				T.GRASS:
					var r := Px.rand01(ORIGIN.x + x, ORIGIN.y + y, 7)
					if r < 0.22 and not tufts.is_empty():
						_sprite(objects, shadows, tufts[h % tufts.size()], Vector2(x * TILE + 4 + h % 24, y * TILE + 8 + (h >> 5) % 22), false, tuft_sway)
					elif r < 0.28 and not flowers.is_empty():
						_sprite(objects, shadows, flowers[h % flowers.size()], Vector2(x * TILE + 6 + h % 20, y * TILE + 10 + (h >> 5) % 18))

func _place_camp(shadows: Node2D) -> void:
	for c in CAMP:
		var kind: String = c[0]
		var sz: Vector2i = Vector2i(2, 2) if kind == "site" else Defs.BUILDINGS[kind]["size"]
		var foot := Vector2((c[1] + sz.x / 2.0) * TILE, (c[2] + sz.y) * TILE - 1)
		var nm := "site/2x2" if kind == "site" else Art.building_sprite(kind)
		var s := _sprite(objects, shadows, nm, foot)
		if s and not art.has(nm + ".shadow"):
			_shadow(shadows, "xxl" if sz.x > 1 else "l", foot + Vector2(4, -4))
		if kind == "campfire" and s:
			if art.has("fx/flame"):
				var f := AnimatedSprite2D.new()
				f.sprite_frames = art.sprite_frames({"burn": "fx/flame"})
				f.centered = false
				f.offset = -Vector2(art.origin("fx/flame"))
				f.position = Vector2(0, -15)
				f.play("burn")
				s.add_child(f)
			ambient.add_embers(foot + Vector2(0, -14))
			fire_node = Node2D.new(); fire_node.position = foot + Vector2(0, -6); add_child(fire_node)
		elif kind == "shelter":
			shelter_node = Node2D.new(); shelter_node.position = foot + Vector2(0, -8); add_child(shelter_node)
	ambient.add_butterflies(tile_px(52.0, 11.0), 2)
	ambient.add_butterflies(tile_px(41.5, 22.0), 2)
	ambient.add_butterflies(tile_px(30.0, 9.0), 1)

# --- Characters: every pose and position is a function of the loop phase ---------------------------

func _actor(kind: String, start: String, pos: Vector2, flip: bool, mode: Dictionary, shadows: Node2D) -> void:
	if not art.has(kind + "/" + start):
		return
	var n: AnimatedSprite2D = art.make_anim(kind, start)
	n.position = pos
	objects.add_child(n)
	var sh := _shadow(shadows, "m", pos)
	var d := {"n": n, "sh": sh, "kind": kind, "a": pos, "flip": flip}
	d.merge(mode)
	_actors.append(d)
	_face(d, flip)

func _place_actors(shadows: Node2D) -> void:
	# fetching water: camp -> river bank -> camp, 8 trips per loop
	_actor("colonist", "walk", tile_px(46.6, 19.7), true,
		{"mode": "trip", "b": tile_px(40.1, 19.7), "cycles": 8, "go": "walk", "back": "carry", "wait": "idle"}, shadows)
	# warming up by the fire
	_actor("colonist", "idle", tile_px(48.2, 18.9), false, {"mode": "still", "anim": "idle"}, shadows)
	# breaking a boulder at the edge of the rocks
	_actor("colonist", "chop", tile_px(53.35, 16.85), false, {"mode": "still", "anim": "chop"}, shadows)
	# the hero, looking out over the river at first light
	_actor("hero", "idle", tile_px(44.6, 14.9), true, {"mode": "still", "anim": "idle"}, shadows)
	# a few wild grazers on the meadow
	_actor("sheep", "graze", tile_px(50.4, 9.6), false, {"mode": "graze", "cycles": 10, "off": 0.0}, shadows)
	_actor("sheep", "idle", tile_px(52.6, 10.4), true, {"mode": "graze", "cycles": 7, "off": 0.4}, shadows)
	_actor("sheep", "walk", tile_px(48.0, 11.6), false,
		{"mode": "trip", "b": tile_px(51.0, 12.4), "cycles": 5, "go": "walk", "back": "walk", "wait": "graze"}, shadows)

func _play(n: AnimatedSprite2D, a: String) -> void:
	if n.animation != a and n.sprite_frames.has_animation(a):
		n.play(a)

func _face(d: Dictionary, left: bool) -> void:
	var n: AnimatedSprite2D = d["n"]
	var name := "%s/%s" % [d["kind"], n.animation]
	n.flip_h = left
	n.offset.x = -(art.size(name).x - art.origin(name).x) if left else -float(art.origin(name).x)

func _update_actors(u: float) -> void:
	for d in _actors:
		var n: AnimatedSprite2D = d["n"]
		match d["mode"]:
			"still":
				_play(n, d["anim"])
			"graze":
				var g := fposmod(u * float(d["cycles"]) + float(d["off"]), 1.0)
				_play(n, "graze" if g < 0.62 else "idle")
			"trip":
				# 0-0.4 walk out, 0.4-0.5 wait, 0.5-0.9 walk back, 0.9-1 wait (smooth starts/stops)
				var c := fposmod(u * float(d["cycles"]), 1.0)
				var a: Vector2 = d["a"]
				var b: Vector2 = d["b"]
				var out_left := b.x < a.x
				if c < 0.4:
					n.position = a.lerp(b, smoothstep(0.0, 1.0, c / 0.4)).round()
					_play(n, d["go"]); _face(d, out_left)
				elif c < 0.5:
					n.position = b
					_play(n, d["wait"]); _face(d, out_left)
				elif c < 0.9:
					n.position = b.lerp(a, smoothstep(0.0, 1.0, (c - 0.5) / 0.4)).round()
					_play(n, d["back"]); _face(d, not out_left)
				else:
					n.position = a
					_play(n, d["wait"]); _face(d, not out_left)
		(d["sh"] as Sprite2D).position = n.position

# --- Mist, river sheen, smoke ------------------------------------------------------------------------

## Mist density per tile: low ground (generator elevation) and the river corridor, softened.
func _mist_image() -> Image:
	var dist := []
	for y in RH:
		var row := []
		for x in RW:
			row.append(0.0 if map[y][x] == T.WATER else 99.0)
		dist.append(row)
	# two-pass chamfer distance to water (tiles)
	for y in RH:
		for x in RW:
			var v: float = dist[y][x]
			if x > 0: v = minf(v, dist[y][x - 1] + 1.0)
			if y > 0: v = minf(v, dist[y - 1][x] + 1.0)
			if x > 0 and y > 0: v = minf(v, dist[y - 1][x - 1] + 1.414)
			if x + 1 < RW and y > 0: v = minf(v, dist[y - 1][x + 1] + 1.414)
			dist[y][x] = v
	for y in range(RH - 1, -1, -1):
		for x in range(RW - 1, -1, -1):
			var v: float = dist[y][x]
			if x + 1 < RW: v = minf(v, dist[y][x + 1] + 1.0)
			if y + 1 < RH: v = minf(v, dist[y + 1][x] + 1.0)
			if x + 1 < RW and y + 1 < RH: v = minf(v, dist[y + 1][x + 1] + 1.414)
			if x > 0 and y + 1 < RH: v = minf(v, dist[y + 1][x - 1] + 1.414)
			dist[y][x] = v
	var raw := []
	for y in RH:
		var row := []
		for x in RW:
			var e: float = elev[y][x]
			var low := clampf((0.12 - e) / 0.4, 0.0, 1.0)            # lower ground holds more mist
			var river := clampf(1.0 - float(dist[y][x]) / 10.0, 0.0, 1.0)
			var high := clampf((e - 0.22) / 0.15, 0.0, 1.0)            # rock slopes stay clear
			row.append(clampf(low * 0.6 + river * 0.85 - high, 0.0, 1.0))
		raw.append(row)
	var im := Image.create_empty(RW, RH, false, Image.FORMAT_R8)
	for y in RH:
		for x in RW:
			var s := 0.0
			var n := 0.0
			for dy in range(-1, 2):
				for dx in range(-1, 2):
					var xx := clampi(x + dx, 0, RW - 1)
					var yy := clampi(y + dy, 0, RH - 1)
					s += raw[yy][xx]; n += 1.0
			im.set_pixel(x, y, Color(s / n, 0, 0))
	return im

func _add_mist() -> void:
	var s := Sprite2D.new()
	s.name = "Mist"
	s.texture = ImageTexture.create_from_image(_mist_image())
	s.centered = false
	s.scale = Vector2(TILE, TILE)
	s.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	_mist_mat = ShaderMaterial.new()
	_mist_mat.shader = load(DIR + "mist.gdshader")
	_mist_mat.set_shader_parameter("noise", VArt.get_art()["noise"])
	_mist_mat.set_shader_parameter("lit_col", P.CLOTH_CREAM[3])
	_mist_mat.set_shader_parameter("shade_col", P.WOOL[1])
	s.material = _mist_mat
	add_child(s)

func _add_sheen() -> void:
	var im := Image.create_empty(RW, RH, false, Image.FORMAT_R8)
	for y in RH:
		for x in RW:
			im.set_pixel(x, y, Color(1.0 if map[y][x] == T.WATER else 0.0, 0, 0))
	var s := Sprite2D.new()
	s.name = "Sheen"
	s.texture = ImageTexture.create_from_image(im)
	s.centered = false
	s.scale = Vector2(TILE, TILE)
	_sheen_mat = ShaderMaterial.new()
	_sheen_mat.shader = load(DIR + "sheen.gdshader")
	_sheen_mat.set_shader_parameter("noise", VArt.get_art()["noise"])
	_sheen_mat.set_shader_parameter("sun_col", P.BRASS[4])
	_sheen_mat.set_shader_parameter("spark_col", P.WHITE)
	s.material = _sheen_mat
	add_child(s)

func _draw_smoke() -> void:
	if _puffs.is_empty():
		return
	var base := tile_px(FIRE.x, FIRE.y) + Vector2(0, -22)
	for i in SMOKE_PUFFS:
		var a := fposmod(_u * SMOKE_CYCLES + float(i) / SMOKE_PUFFS, 1.0)
		# rises, leans with the morning breeze (east), wobbles, grows, fades
		var p := base + Vector2(a * a * 34.0 + sin(a * 7.0 + i * 1.3) * 2.5, -a * 70.0)
		var k := clampi(int(a * _puffs.size()), 0, _puffs.size() - 1)
		var tex := _puffs[k]
		var alpha := smoothstep(0.0, 0.08, a) * pow(1.0 - a, 1.3) * 0.8
		_smoke.draw_texture(tex, (p - tex.get_size() / 2.0).round(), Color(1, 1, 1, alpha))

## Everything that depends on the loop: u = phase 0..1, w = morning warmth 0..1 (0 at u = 0).
func set_phase(u: float, w: float) -> void:
	_u = u
	_update_actors(u)
	var a := TAU * u
	# mist: thick in the blue hour, mostly burnt off in the golden light; banks drift on a closed
	# circle (period = the loop) so the pattern meets itself at the loop point
	_mist_mat.set_shader_parameter("amount", lerpf(1.0, 0.28, w))
	_mist_mat.set_shader_parameter("drift1", Vector2(cos(a), sin(a)) * 90.0)
	_mist_mat.set_shader_parameter("drift2", Vector2(-sin(2.0 * a), cos(2.0 * a)) * 60.0)
	_mist_mat.set_shader_parameter("warm", w)
	_sheen_mat.set_shader_parameter("strength", lerpf(0.35, 1.0, w))
	_smoke.queue_redraw()
