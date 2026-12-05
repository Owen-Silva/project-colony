extends Node2D
## The valley spot behind the menu, built once from the shared art set, then posed for any loop time
## by `set_time(t)` (everything is a function of t: see timeline.gd). Lives in the design's SubViewport
## at 1 art px per viewport px. `lights` (world px) is refreshed by set_time for the grade pass.

const Art = preload("res://game/art/art.gd")
const TM = preload("res://game/art/terrain_material.gd")
const Defs = preload("res://sim/defs.gd")
const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")
const Grade = preload("res://game/art/grade.gd")
const TL = preload("res://ui/home/designs/timelapse/timeline.gd")
const XA = preload("res://ui/home/designs/timelapse/extra_art.gd")
const T = Defs.Terrain

const TILE := 32
const MAP_X0 := -8                 # terrain map covers tiles MAP_X0.. and MAP_Y0.. (room for 1080p+)
const MAP_Y0 := -6
const MAP_W := 44
const MAP_H := 30
const OVER_POS := Vector2i(96, 112)     # worn-ground overlay rect (world px)
const OVER_SIZE := Vector2i(608, 384)
const FOCUS := Vector2(368, 300)        # the colony's middle (world px): the design frames this
const SEED := 4417

var art
var lights: Array = []          # [Vector2 world px, radius px, strength]
var daylight := 1.0             # 0 night .. 1 day (set_time)
var darkness := 0.0

var _ids: Array = []            # terrain rows (local map coords)
var _overlay: Sprite2D
var _omat: ShaderMaterial
var _cb: PackedByteArray        # worn-ground colour, RGBA8
var _wb: PackedByteArray        # worn-ground wear time, R8 = g / G_MAX * 255 (255 = never)
var _bands := {}                # y band -> Batch (static sprites)
var _shadow_batch: Batch
var _shadows: Node2D
var _objects: Node2D
var _blds: Array = []           # Dictionaries, one per TL.BUILDINGS entry
var _trees: Array = []          # [Sprite2D tree, Sprite2D shadow, chop g, Sprite2D stump, Sprite2D stump shadow]
var _tufts: Array = []          # [Sprite2D, wear g]
var _crops: Array = []          # [young, ripe, index]
var _walkers: Array = []        # Dictionaries
var _workers: Array = []        # [AnimatedSprite2D, appear g]
var _sheep: Array = []          # [AnimatedSprite2D, home, appear g, phase]
var _lanterns: Array = []       # [Node2D root, Sprite2D glow, appear g, Vector2 pos]
var _bushes: Array = []         # [berries, picked, index]
var _boulders: Array = []       # [Sprite2D, shadow, mined g]
var _t := 0.0
var ms := {}                    # build timings (cumulative ms)

func build(p_art) -> void:
	art = p_art
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	var t0 := Time.get_ticks_usec()
	_build_terrain()
	ms["terrain"] = (Time.get_ticks_usec() - t0) / 1000.0
	_build_overlay()
	ms["overlay"] = (Time.get_ticks_usec() - t0) / 1000.0
	_shadows = Node2D.new(); _shadows.name = "Shadows"; add_child(_shadows)
	_objects = Node2D.new(); _objects.name = "Objects"; _objects.y_sort_enabled = true; add_child(_objects)
	_build_trees()
	_build_decor()
	_build_buildings()
	_build_fields()
	ms["objects"] = (Time.get_ticks_usec() - t0) / 1000.0
	_build_people()
	set_time(0.0)
	ms["total"] = (Time.get_ticks_usec() - t0) / 1000.0

# --- Terrain -----------------------------------------------------------------------------------------

func _h(x: int, y: int, k: int = 0) -> float:
	return Px.rand01(x + 1000, y + 1000, SEED + k)

## Terrain id of world tile (x, y).
func terrain_at(x: int, y: int) -> int:
	# pond by the fields
	var pd := Vector2((x + 0.5 - 13.0) / 2.6, (y + 0.5 - 14.6) / 1.5)
	if pd.length() < 1.0:
		return T.WATER
	if pd.length() < 1.32:
		return T.SAND
	# stream down the right side (mostly behind the menu column)
	var sx := 21.5 + sin(y * 0.55) * 0.9
	if absf(x + 0.5 - sx) < 1.05:
		return T.WATER
	if absf(x + 0.5 - sx) < 1.9:
		return T.GRASS if absf(x + 0.5 - sx) > 1.5 and _h(x, y, 3) < 0.5 else T.SAND
	# quarry rock
	var rq := Vector2((x + 0.5 - 6.0) / 2.7, (y + 0.5 - 3.4) / 1.9)
	if rq.length() < 0.85 + _h(x, y, 7) * 0.35 and not (x >= 5 and x <= 6 and y >= 4):
		return T.ROCK
	# forest round the clearing
	if x <= 2 or (x == 3 and (y >= 5 and y <= 12 or _h(x, y) < 0.55)):
		return T.FOREST
	if y <= 1 or (y == 2 and _h(x, y, 1) < 0.5):
		return T.FOREST
	if x >= 24 or (x == 23 and _h(x, y, 2) < 0.5):
		return T.FOREST
	if y >= 17 or (y == 16 and (x <= 9 or _h(x, y, 4) < 0.5)) or (y == 15 and x <= 6 and _h(x, y, 6) < 0.6):
		return T.FOREST
	return T.GRASS

func _build_terrain() -> void:
	_ids.clear()
	for my in MAP_H:
		var row: Array = []
		for mx in MAP_W:
			row.append(terrain_at(mx + MAP_X0, my + MAP_Y0))
		_ids.append(row)
	var terrain := Sprite2D.new()
	terrain.name = "Terrain"
	terrain.texture = TM.id_texture(_ids)
	terrain.centered = false
	terrain.position = Vector2(MAP_X0 * TILE, MAP_Y0 * TILE)
	terrain.scale = Vector2(TILE, TILE)
	var m := TM.make(art, 2.0)
	m.set_shader_parameter("origin_tiles", Vector2(MAP_X0, MAP_Y0))
	terrain.material = m
	add_child(terrain)

func _tid(x: int, y: int) -> int:
	var mx := x - MAP_X0
	var my := y - MAP_Y0
	if my < 0 or my >= _ids.size() or mx < 0 or mx >= MAP_W:
		return T.FOREST
	return _ids[my][mx]

# --- Worn ground overlay -----------------------------------------------------------------------------
# Built into byte buffers (no per-pixel Image calls): _cb = RGBA8 colour, _wb = R8 wear time.

func _put(x: int, y: int, th: float, c: Color, replace: bool = false) -> void:
	var lx := x - OVER_POS.x
	var ly := y - OVER_POS.y
	if lx < 0 or ly < 0 or lx >= OVER_SIZE.x or ly >= OVER_SIZE.y:
		return
	var i := ly * OVER_SIZE.x + lx
	var v := clampi(int(th / TL.G_MAX * 255.0 + 0.5), 1, 254)
	if not replace and _wb[i] <= v:
		return
	_wb[i] = v
	var j := i * 4
	_cb[j] = c.r8
	_cb[j + 1] = c.g8
	_cb[j + 2] = c.b8
	_cb[j + 3] = c.a8

static func _hq(x: int, y: int, k: int) -> int:
	var h := ((x * 73856093) ^ (y * 19349663) ^ (k * 83492791)) & 0x7fffffff
	h = ((h ^ (h >> 13)) * 1274126177) & 0x7fffffff
	return (h >> 9) & 1023

func _dirt(x: int, y: int, edge: bool) -> Color:
	if edge:
		return P.DIRT[1]
	var r := _hq(x, y, 21)
	if r < 120:
		return P.DIRT[3]
	if r < 300:
		return P.DIRT[1].lerp(P.DIRT[2], 0.5)
	return P.DIRT[2]

func _build_overlay() -> void:
	_cb = PackedByteArray()
	_cb.resize(OVER_SIZE.x * OVER_SIZE.y * 4)
	_wb = PackedByteArray()
	_wb.resize(OVER_SIZE.x * OVER_SIZE.y)
	_wb.fill(255)
	# building pads (dirt where a footprint was cleared), just before construction starts
	for b: Array in TL.BUILDINGS:
		if b[1] == "tent":
			continue
		var r := Rect2i(b[2] * TILE + 1, b[3] * TILE + 2, b[4] * TILE - 2, b[5] * TILE - 2)
		if b[4] == 1:
			r = r.grow(-3)
		var th0 := maxf(float(b[6]) - 0.5, 0.05)
		for y in range(r.position.y, r.end.y):
			for x in range(r.position.x, r.end.x):
				var edge := x == r.position.x or y == r.position.y or x == r.end.x - 1 or y == r.end.y - 1
				_put(x, y, th0 + _hq(x, y, 13) * 0.0003, _dirt(x, y, edge))
	# plaza: wears from the middle out
	var pc: Vector2 = TL.PLAZA[0]
	var prx: float = TL.PLAZA[1]
	var pry: float = TL.PLAZA[2]
	for y in range(int(pc.y - pry) - 1, int(pc.y + pry) + 2):
		for x in range(int(pc.x - prx) - 1, int(pc.x + prx) + 2):
			var q := Vector2((x + 0.5 - pc.x) / prx, (y + 0.5 - pc.y) / pry)
			var d := q.length() + (_hq(x, y, 9) / 1023.0 - 0.5) * 0.12
			if d > 1.0:
				continue
			_put(x, y, TL.PLAZA[3] + (TL.PLAZA[4] - TL.PLAZA[3]) * pow(d, 1.3), _dirt(x, y, d > 0.9))
	# paths: per pixel the nearest centre-line distance decides colour and wear time
	var dist := PackedFloat32Array()
	dist.resize(OVER_SIZE.x * OVER_SIZE.y)
	dist.fill(1e9)
	var rim := Color(P.GRASS[0], 0.45)
	for path: Array in TL.PATHS:
		var pts := spline(path[0])
		var total := 0.0
		for i in pts.size() - 1:
			total += pts[i].distance_to(pts[i + 1])
		var s: float = path[1]
		var e: float = path[2]
		var hw: float = path[3]
		var w := hw + 2.5
		var along := 0.0
		for i in pts.size() - 1:
			var a: Vector2 = pts[i]
			var ab: Vector2 = pts[i + 1] - a
			var seg := ab.length()
			var l2 := maxf(ab.length_squared(), 0.001)
			var x0 := maxi(int(minf(a.x, a.x + ab.x) - w - 1.0), OVER_POS.x)
			var x1 := mini(int(maxf(a.x, a.x + ab.x) + w + 1.0), OVER_POS.x + OVER_SIZE.x - 1)
			var y0 := maxi(int(minf(a.y, a.y + ab.y) - w - 1.0), OVER_POS.y)
			var y1 := mini(int(maxf(a.y, a.y + ab.y) + w + 1.0), OVER_POS.y + OVER_SIZE.y - 1)
			for y in range(y0, y1 + 1):
				var row := (y - OVER_POS.y) * OVER_SIZE.x - OVER_POS.x
				for x in range(x0, x1 + 1):
					var px := x + 0.5 - a.x
					var py := y + 0.5 - a.y
					var k := clampf((px * ab.x + py * ab.y) / l2, 0.0, 1.0)
					var dx := px - ab.x * k
					var dy := py - ab.y * k
					var d := maxf(sqrt(dx * dx + dy * dy) + (_hq(x, y, 11) / 1023.0 - 0.5) * 1.6, 0.0)
					if d > w:
						continue
					var idx := row + x
					if d >= dist[idx]:
						continue
					dist[idx] = d
					var af := (along + seg * k) / maxf(total, 1.0)
					if d > hw:
						_put(x, y, e + (d - hw) * 0.6, rim, true)
					else:
						var th := s + (e - s) * (0.04 + 0.55 * pow(d / hw, 1.7) + 0.3 * af)
						_put(x, y, th, _dirt(x, y, d > hw - 1.3), true)
			along += seg
	# fields: tilled tile by tile, furrows every 6 px
	var fr: Rect2i = TL.FIELD_RECT
	var fi := 0
	for ty in range(fr.position.y, fr.end.y):
		for tx in range(fr.position.x, fr.end.x):
			var th: float = TL.FIELD_TILL + fi * TL.FIELD_TILL_STEP
			var r := Rect2i(tx * TILE + 1, ty * TILE + 1, TILE - 2, TILE - 2)
			for y in range(r.position.y, r.end.y):
				var furrow := (y - r.position.y) % 6
				for x in range(r.position.x, r.end.x):
					var edge := x == r.position.x or y == r.position.y or x == r.end.x - 1 or y == r.end.y - 1
					var c: Color = P.FARMLAND[0] if edge else (P.FARMLAND[1] if furrow == 0 else (P.FARMLAND[3] if furrow == 1 else P.FARMLAND[2]))
					_put(x, y, th, c, true)
			fi += 1
	_overlay = Sprite2D.new()
	_overlay.name = "Worn"
	_overlay.centered = false
	_overlay.position = Vector2(OVER_POS)
	_overlay.texture = ImageTexture.create_from_image(Image.create_from_data(OVER_SIZE.x, OVER_SIZE.y, false, Image.FORMAT_RGBA8, _cb))
	_omat = ShaderMaterial.new()
	_omat.shader = load("res://ui/home/designs/timelapse/overlay.gdshader")
	_omat.set_shader_parameter("wear", ImageTexture.create_from_image(Image.create_from_data(OVER_SIZE.x, OVER_SIZE.y, false, Image.FORMAT_R8, _wb)))
	_overlay.material = _omat
	add_child(_overlay)

## Growth time at which ground pixel p wears in (INF if never): tufts/flowers vanish then.
func wear_at(p: Vector2) -> float:
	var lx := int(p.x) - OVER_POS.x
	var ly := int(p.y) - OVER_POS.y
	if lx < 0 or ly < 0 or lx >= OVER_SIZE.x or ly >= OVER_SIZE.y:
		return INF
	var v := _wb[ly * OVER_SIZE.x + lx]
	return INF if v >= 255 else v / 255.0 * TL.G_MAX

## Catmull-Rom through the waypoints, ~8 px steps.
static func spline(wp: Array) -> PackedVector2Array:
	var out := PackedVector2Array()
	var n := wp.size()
	for i in n - 1:
		var p0: Vector2 = wp[maxi(i - 1, 0)]
		var p1: Vector2 = wp[i]
		var p2: Vector2 = wp[i + 1]
		var p3: Vector2 = wp[mini(i + 2, n - 1)]
		var steps := maxi(2, int(p1.distance_to(p2) / 8.0))
		for k in steps:
			var t := float(k) / steps
			var t2 := t * t
			var t3 := t2 * t
			out.append(0.5 * ((2.0 * p1) + (-p0 + p2) * t + (2.0 * p0 - 5.0 * p1 + 4.0 * p2 - p3) * t2 + (-p0 + 3.0 * p1 - 3.0 * p2 + p3) * t3))
	out.append(wp[n - 1])
	return out

# --- Trees, rocks, tufts -----------------------------------------------------------------------------
# Things that never change are drawn by Batch nodes (one draw list per 8 px band of foot rows, so they
# still y-sort against buildings and people); only things that change get their own sprite.

class Batch extends Node2D:
	var items: Array = []     # [Texture2D, Rect2 src, Vector2 offset]
	func _draw() -> void:
		for it: Array in items:
			draw_texture_rect_region(it[0], Rect2(it[2], (it[1] as Rect2).size), it[1])

func _band(y: float) -> Batch:
	var k := int(floor(y / 8.0))
	if _bands.has(k):
		return _bands[k]
	var b := Batch.new()
	b.position = Vector2(0, k * 8 + 4)
	_objects.add_child(b)
	_bands[k] = b
	return b

func _static(name: String, foot: Vector2, shadow: bool = true) -> void:
	foot = foot.round()
	var b := _band(foot.y)
	b.items.append([art.atlas, Rect2(art.regions[name]), foot - b.position - Vector2(art.origin(name))])
	if shadow and art.has(name + ".shadow"):
		var sn := name + ".shadow"
		_shadow_batch.items.append([art.atlas, Rect2(art.regions[sn]), foot - Vector2(art.origin(sn))])

func _sprite(name: String, pos: Vector2, parent: Node) -> Sprite2D:
	var s: Sprite2D = art.make_sprite(name)
	s.position = pos.round()
	parent.add_child(s)
	return s

func _add_tree(pos: Vector2, variant: int, chop: float) -> void:
	var tn := "tree/%d" % variant
	if chop == INF:
		_static(tn, pos)
		return
	var tr := _sprite(tn, pos, _objects)
	var sh: Sprite2D = _sprite(tn + ".shadow", pos, _shadows) if art.has(tn + ".shadow") else null
	var sn := "stump/%d" % (variant % 2)
	var st := _sprite(sn, pos, _objects)
	var ss: Sprite2D = _sprite(sn + ".shadow", pos, _shadows) if art.has(sn + ".shadow") else null
	_trees.append([tr, sh, chop, st, ss])

func _build_trees() -> void:
	_shadow_batch = Batch.new()
	_shadows.add_child(_shadow_batch)
	var chop_at := {}
	for c: Array in TL.EDGE_CHOPS:
		chop_at[Vector2i(c[0], c[1])] = c[2]
	for y in range(-4, 22):
		for x in range(-6, 30):
			if _tid(x, y) != T.FOREST:
				continue
			var j := Vector2((_h(x, y, 31) - 0.5) * 12.0, (_h(x, y, 32) - 0.5) * 8.0)
			var v := int(_h(x, y, 33) * 6.0) % 6
			_add_tree(Vector2(x * TILE + 16, y * TILE + 26) + j, v, chop_at.get(Vector2i(x, y), INF))
	for c: Array in TL.CHOPS:
		_add_tree(Vector2(c[0] * TILE + 16, c[1] * TILE + 26), int(_h(c[0], c[1], 34) * 6.0) % 6, c[2])

func _build_decor() -> void:
	# boulders round the quarry, mined over time
	var bl := [[Vector2(148, 104), 0, 26.0], [Vector2(236, 92), 2, 30.5], [Vector2(140, 150), 1, 35.0],
		[Vector2(250, 140), 0, INF], [Vector2(212, 78), 1, 39.0]]
	for b: Array in bl:
		var n := "boulder/%d" % b[1]
		if b[2] == INF:
			_static(n, b[0])
			continue
		var s := _sprite(n, b[0], _objects)
		var sh: Sprite2D = _sprite(n + ".shadow", b[0], _shadows) if art.has(n + ".shadow") else null
		_boulders.append([s, sh, b[2]])
	# berry bushes by the forager (picked and regrowing once it runs)
	var bp := [Vector2(624, 372), Vector2(600, 446), Vector2(632, 420), Vector2(520, 476)]
	for i in bp.size():
		var be := _sprite("bush/berries", bp[i], _objects)
		var pk := _sprite("bush/picked", bp[i], _objects)
		if art.has("bush/berries.shadow"):
			_shadow_batch.items.append([art.atlas, Rect2(art.regions["bush/berries.shadow"]), bp[i] - Vector2(art.origin("bush/berries.shadow"))])
		_bushes.append([be, pk, i])
	# grass tufts and flowers; the ones on worn ground get trampled away
	for y in range(-3, 21):
		for x in range(-5, 29):
			if _tid(x, y) != T.GRASS:
				continue
			for k in 2:
				var r := _h(x, y, 40 + k)
				if r > 0.34:
					continue
				var p := Vector2(x * TILE + 4 + _h(x, y, 50 + k) * 24.0, y * TILE + 6 + _h(x, y, 60 + k) * 24.0).round()
				var name := ("tuft/%d" % (int(r * 40.0) % 4)) if r > 0.08 else ("flower/%d" % (int(r * 100.0) % 3))
				var wt := wear_at(p)
				if wt == INF:
					_static(name, p, false)
				else:
					_tufts.append([_sprite(name, p, _objects), wt])

# --- Buildings -----------------------------------------------------------------------------------------

func _region_sprite(texture: Texture2D, region: Rect2, origin: Vector2) -> Sprite2D:
	var s := Sprite2D.new()
	s.texture = texture
	s.centered = false
	s.region_enabled = true
	s.region_rect = region
	s.offset = -origin
	s.set_meta("full", region)
	s.set_meta("origin", origin)
	return s

## Show the bottom `k` share of a region sprite (buildings rise from the ground up).
static func reveal(s: Sprite2D, k: float) -> void:
	var full: Rect2 = s.get_meta("full")
	var o: Vector2 = s.get_meta("origin")
	var hh := roundf(full.size.y * clampf(k, 0.0, 1.0))
	s.visible = hh >= 1.0
	if hh < 1.0:
		return
	s.region_rect = Rect2(full.position.x, full.end.y - hh, full.size.x, hh)
	s.offset = Vector2(-o.x, -o.y + full.size.y - hh)

func _build_buildings() -> void:
	var tent := XA.tent()
	var tent_tex := ImageTexture.create_from_image(tent["img"])
	for b: Array in TL.BUILDINGS:
		var d := {"b": b, "foot": TL.foot(b)}
		var root := Node2D.new()
		root.name = b[0]
		root.position = d["foot"]
		_objects.add_child(root)
		d["root"] = root
		var kind: String = b[1]
		var sprite: Sprite2D
		var shadow: Sprite2D
		if kind == "tent":
			var tim: Image = tent["img"]
			sprite = _region_sprite(tent_tex, Rect2(Vector2.ZERO, tim.get_size()), Vector2(tent["origin"]))
			shadow = Sprite2D.new()
			shadow.texture = ImageTexture.create_from_image(tent["shadow"])
			shadow.centered = false
			shadow.offset = -Vector2(tent["origin"])
			shadow.position = d["foot"]
			_shadows.add_child(shadow)
		else:
			var n := "building/" + kind
			sprite = _region_sprite(art.atlas, Rect2(art.regions[n]), Vector2(art.origin(n)))
			shadow = _sprite(n + ".shadow", d["foot"], _shadows)
		var staged: bool = b[7] > b[6]
		if staged:
			var sn := "site/%dx%d" % [b[4], b[5]]
			if art.has(sn):
				var site := _sprite(sn, Vector2.ZERO, root)
				d["site"] = site
		root.add_child(sprite)
		d["sprite"] = sprite
		d["shadow"] = shadow
		if staged:
			var sz := Vector2i(sprite.region_rect.size)
			var sc := XA.scaffold(sz, Vector2i(sprite.get_meta("origin")))
			var scs := _region_sprite(ImageTexture.create_from_image(sc), Rect2(Vector2.ZERO, Vector2(sz)), sprite.get_meta("origin"))
			root.add_child(scs)
			d["scaffold"] = scs
		if kind == "campfire":
			var fl := AnimatedSprite2D.new()
			fl.sprite_frames = art.sprite_frames({"flame": "fx/flame"})
			fl.centered = false
			fl.offset = -Vector2(art.origin("fx/flame"))
			fl.position = Vector2(0, -15)
			fl.play("flame")
			root.add_child(fl)
			d["flame"] = fl
		# light: [offset from foot, radius, strength, night only]
		match kind:
			"campfire": d["light"] = [Vector2(0, -14), 84.0, 1.0, false]
			"shelter": d["light"] = [Vector2(0, -20), 58.0, 0.9, true]
			"tent": d["light"] = [Vector2(0, -8), 30.0, 0.5, true]
			"storage", "sawmill": d["light"] = [Vector2(0, -14), 40.0, 0.55, true]
			"crate": pass
			_: d["light"] = [Vector2(0, -12), 34.0, 0.45, true]
		_blds.append(d)
	for L: Array in TL.LANTERNS:
		var lt := XA.lantern()
		var root := Node2D.new()
		root.position = L[0]
		_objects.add_child(root)
		var s := Sprite2D.new()
		s.texture = ImageTexture.create_from_image(lt["img"])
		s.centered = false
		s.offset = -Vector2(lt["origin"])
		root.add_child(s)
		var gl := Sprite2D.new()
		gl.texture = ImageTexture.create_from_image(lt["glow"])
		gl.centered = false
		gl.offset = -Vector2(lt["origin"])
		root.add_child(gl)
		var sh := Sprite2D.new()
		sh.texture = ImageTexture.create_from_image(lt["shadow"])
		sh.centered = false
		sh.offset = -Vector2(lt["origin"])
		sh.position = L[0]
		_shadows.add_child(sh)
		root.set_meta("shadow", sh)
		_lanterns.append([root, gl, L[1], L[0]])

func _build_fields() -> void:
	var fr: Rect2i = TL.FIELD_RECT
	var i := 0
	for y in range(fr.position.y, fr.end.y):
		for x in range(fr.position.x, fr.end.x):
			var foot := Vector2(x * TILE + 16, y * TILE + 30)
			_crops.append([_sprite("crop/young", foot, _objects), _sprite("crop/ripe", foot, _objects), i])
			i += 1

# --- People and animals --------------------------------------------------------------------------------

func _build_people() -> void:
	for w: Array in TL.WALKERS:
		var prefix := "hero" if w[4] == "hero" else "colonist"
		var a: AnimatedSprite2D = art.make_anim(prefix, "walk" if prefix == "hero" else w[4])
		a.speed_scale = 1.7
		_objects.add_child(a)
		var d := {"a": a, "appear": w[1], "speed": w[2], "phase": w[3], "path": w[0]}
		if w[0] >= 0:
			var pts := spline(TL.PATHS[w[0]][0])
			var cum := PackedFloat32Array([0.0])
			for i in pts.size() - 1:
				cum.append(cum[i] + pts[i].distance_to(pts[i + 1]))
			d["pts"] = pts
			d["cum"] = cum
		_walkers.append(d)
	var hero: AnimatedSprite2D = art.make_anim("hero", "walk")
	hero.speed_scale = 1.5
	_objects.add_child(hero)
	_walkers.append({"a": hero, "appear": 0.7, "speed": 34.0, "phase": 0.25, "path": -2})
	for w: Array in TL.WORKERS:
		var a: AnimatedSprite2D = art.make_anim("colonist", w[2])
		a.speed_scale = 1.6
		a.position = w[0]
		if w[3]:
			a.scale.x = -1.0
		_objects.add_child(a)
		_workers.append([a, w[1]])
	for i in TL.SHEEP.size():
		var s: Array = TL.SHEEP[i]
		var a: AnimatedSprite2D = art.make_anim("sheep", "graze")
		a.frame = i * 2
		_objects.add_child(a)
		_sheep.append([a, s[0], s[1], i * 0.37])

# --- Posing ----------------------------------------------------------------------------------------------

static func _sm(x: float) -> float:
	return TL.smooth(x)

func set_time(t: float) -> void:
	_t = TL.wrapt(t)
	var g := TL.g(_t)
	var fade := TL.fade(_t)
	var c: Array = Grade.curve(TL.day_time(_t))
	darkness = c[1]
	daylight = 1.0 - _sm((darkness - 0.12) / 0.4)
	var night := _sm((darkness - 0.25) / 0.35)
	var people := (1.0 - _sm((darkness - 0.3) / 0.25)) * fade
	lights.clear()
	_omat.set_shader_parameter("grow", g / TL.G_MAX)
	_omat.set_shader_parameter("fade", fade)
	# shadows swing with the sun and fade at night
	var sun := TL.sun(_t)
	# (by night they drift back under the moon, so the swing never jumps)
	var sx := lerpf(-5.0, 5.0, sun) if sun >= 0.0 else lerpf(5.0, -5.0, TL.night_u(_t))
	_shadows.position = Vector2(roundf(sx), 0.0)
	_shadows.modulate.a = lerpf(0.3, 1.0, daylight)
	for tr: Array in _trees:
		var chop: float = tr[2]
		if chop == INF:
			continue
		var gone := _sm((g - chop) / 0.25)
		(tr[0] as Sprite2D).modulate.a = 1.0 - gone
		(tr[0] as Sprite2D).visible = gone < 0.999
		if tr[1]:
			(tr[1] as Sprite2D).modulate.a = 1.0 - gone
		var stump := gone * fade
		(tr[3] as Sprite2D).modulate.a = stump
		(tr[3] as Sprite2D).visible = stump > 0.001
		if tr[4]:
			(tr[4] as Sprite2D).modulate.a = stump
	for b: Array in _boulders:
		var mined: float = b[2]
		var a := 1.0 if mined == INF else 1.0 - _sm((g - mined) / 0.4)
		(b[0] as Sprite2D).modulate.a = a
		if b[1]:
			(b[1] as Sprite2D).modulate.a = a
	for tf: Array in _tufts:
		var a := 1.0 - _sm((g - float(tf[1]) - 0.2) / 0.5)
		(tf[0] as Sprite2D).modulate.a = a
		(tf[0] as Sprite2D).visible = a > 0.001
	var forager_on := _sm((g - 27.6) / 0.5) * fade
	for bu: Array in _bushes:
		var u := fposmod(g - 28.0 + bu[2] * 1.3, 5.0)
		var picked := _sm((u - 2.6) / 0.3) * (1.0 - _sm((u - 4.4) / 0.4)) * forager_on
		(bu[1] as Sprite2D).modulate.a = picked
		(bu[0] as Sprite2D).modulate.a = 1.0 - picked
	for d: Dictionary in _blds:
		_pose_building(d, g, fade, night)
	for cr: Array in _crops:
		var st: Array = TL.crop_state(cr[2], g)
		(cr[0] as Sprite2D).modulate.a = st[1] * fade
		(cr[0] as Sprite2D).visible = st[1] * fade > 0.001
		(cr[1] as Sprite2D).modulate.a = st[2] * fade
		(cr[1] as Sprite2D).visible = st[2] * fade > 0.001
	for L: Array in _lanterns:
		var a := _sm((g - float(L[2])) / 0.4) * fade
		var root: Node2D = L[0]
		root.modulate.a = a
		root.visible = a > 0.001
		(root.get_meta("shadow") as Sprite2D).modulate.a = a
		(L[1] as Sprite2D).modulate.a = night
		if a * night > 0.01:
			lights.append([(L[3] as Vector2) + Vector2(0, -24), 44.0, 0.75 * a * night])
	_pose_people(g, people, fade)

func _pose_building(d: Dictionary, g: float, fade: float, night: float) -> void:
	var b: Array = d["b"]
	var root: Node2D = d["root"]
	var s: float = b[6]
	var e: float = b[7]
	var sprite: Sprite2D = d["sprite"]
	var done: float
	var shown: float
	if e <= s:
		shown = _sm((g - s) / 0.35)
		if b[1] == "tent":
			shown *= 1.0 - _sm((g - TL.TENT_GONE) / 0.4)
		done = shown
		reveal(sprite, 1.0)
	else:
		var p := TL.build_progress(b, g)
		var kb := clampf((p - 0.12) / 0.88, 0.0, 1.0)
		reveal(sprite, kb)
		var sc: Sprite2D = d["scaffold"]
		reveal(sc, clampf(p * 1.5, 0.0, 1.0))
		sc.modulate.a = 1.0 - _sm((g - e) / 0.35)
		sc.visible = sc.visible and sc.modulate.a > 0.001
		if d.has("site"):
			var site: Sprite2D = d["site"]
			site.modulate.a = _sm((g - s + 0.25) / 0.3) * (1.0 - _sm((g - e) / 0.4))
			site.visible = site.modulate.a > 0.001
		shown = _sm((g - s + 0.25) / 0.3)
		done = _sm((g - e) / 0.3)
		(d["shadow"] as Sprite2D).modulate.a = kb * kb
	root.modulate.a = shown * fade
	root.visible = shown * fade > 0.001
	var sh: Sprite2D = d["shadow"]
	sh.visible = root.visible
	sh.self_modulate.a = shown * fade
	if d.has("flame"):
		(d["flame"] as AnimatedSprite2D).visible = done > 0.5
	if d.has("light"):
		var L: Array = d["light"]
		var st: float = L[2] * done * fade * (night if L[3] else maxf(night, 0.25))
		if st > 0.01:
			lights.append([(d["foot"] as Vector2) + (L[0] as Vector2), L[1], st])

func _pose_people(g: float, people: float, fade: float) -> void:
	for d: Dictionary in _walkers:
		var a: AnimatedSprite2D = d["a"]
		var vis := _sm((g - float(d["appear"])) / 0.4) * people
		a.visible = vis > 0.001
		if not a.visible:
			continue
		a.modulate.a = vis
		var speed: float = d["speed"]
		var pos: Vector2
		var dir := 1.0
		if d["path"] >= 0:
			var cum: PackedFloat32Array = d["cum"]
			var pts: PackedVector2Array = d["pts"]
			var L := cum[cum.size() - 1]
			var u := fposmod(float(d["phase"]) * 2.0 * L + _t * speed, 2.0 * L)
			if u > L:
				u = 2.0 * L - u
				dir = -1.0
			var i := clampi(cum.bsearch(u) - 1, 0, pts.size() - 2)
			var seg := maxf(cum[i + 1] - cum[i], 0.001)
			pos = pts[i].lerp(pts[i + 1], clampf((u - cum[i]) / seg, 0.0, 1.0))
			var heading := (pts[i + 1] - pts[i]).x * dir
			a.scale.x = -1.0 if heading < 0.0 else 1.0
		else:
			# laps round the plaza: a whole number of laps per loop, so no jump at the seam
			var rx := 46.0 if d["path"] == -1 else 30.0
			var ry := 34.0 if d["path"] == -1 else 22.0
			var laps := maxf(1.0, roundf(speed * TL.LOOP / (TAU * (rx + ry) * 0.5)))
			var th := TAU * (float(d["phase"]) + _t * laps / TL.LOOP)
			var pc: Vector2 = TL.PLAZA[0]
			pos = pc + Vector2(cos(th) * rx, sin(th) * ry + 4.0)
			a.scale.x = -1.0 if sin(th) > 0.0 else 1.0
		a.position = pos.round()
	for w: Array in _workers:
		var a: AnimatedSprite2D = w[0]
		var vis := _sm((g - float(w[1])) / 0.4) * people
		a.visible = vis > 0.001
		a.modulate.a = vis
	for s: Array in _sheep:
		var a: AnimatedSprite2D = s[0]
		var vis := _sm((g - float(s[2])) / 0.5) * fade
		a.visible = vis > 0.001
		a.modulate.a = vis
		var ph := TAU * (_t * 2.0 / TL.LOOP + float(s[3]))
		var home: Vector2 = s[1]
		a.position = (home + Vector2(sin(ph) * 14.0, cos(ph * 2.0) * 4.0)).round()
		a.scale.x = -1.0 if cos(ph) < 0.0 else 1.0
