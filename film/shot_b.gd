extends Node
## Shot B (scene 1): "A big village at night, warm windows. The camera drifts to its edge: an old ship's hull, half
## sunk in the ground, trees growing out of it. A white-haired old man sits on it. A small child climbs up next to him."
##
## The real game draws the world: it boots game/main.gd into a sandbox town (terrain, forest, the village with its
## lit windows, the night grade). The film fills the village out with more real houses (placed through the colony
## sim, so they are the game's own buildings with the game's own window glow), and adds props drawn in code in the
## same style (film/props_b.gd): the wreck of the family ship with a tree grown up through it, the old hero, the
## child, a lantern between them, lamp posts along the street, a villager walking home with a light, chimney smoke,
## fireflies, and a moonlight pass over the game's night grade (film/b_moon.gdshader).
##
## Two shots: a wide at zoom 3 that pans from the village to the wreck while the child runs in and climbs up, then a
## hard cut to a two-shot at zoom 6 for the lines. The boot and the warm-up to full night run first, under black; the
## shot prints SHOT_SKIP=<frames> so the render script drops those frames.

const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")
const PF = preload("res://ui/theme/pixel_font.gd")
const Defs = preload("res://sim/defs.gd")
const Art = preload("res://game/art/art.gd")
const Props = preload("res://film/props_b.gd")
const Prewarm = preload("res://game/prewarm.gd")
const MoonShader = preload("res://film/b_moon.gdshader")
const SkyB = preload("res://film/sky_b.gd")
const SkyShader = preload("res://film/b_sky.gdshader")
const Ground = preload("res://film/ground_b.gd")
const DecorShader = preload("res://film/b_decor.gdshader")
const ObjShaderB = preload("res://film/b_objects.gdshader")

const SEED := 20261227
const ZOOM_WIDE := 2.0               # the game's own default zoom: finer pixels than the old 3 / 6 cut
const ZOOM_CLOSE := 3.0
const SUB := 8                       # sim sub-units per world px
const PAN := 220.0                   # world px the wide shot pans right, village -> wreck
const CAM_WIDE := Vector2(43.0, -50.0)     # camera centre vs the wreck foot at the end of the pan (wreck right of centre)
const CAM_CLOSE := Vector2(164.0, -64.0)   # the two-shot: centred on the lantern between them, image row 36
const LINE_CHILD := "Grandpa... where did we come from?"
const LINE_OLD := "Up there. Past the brightest one."
const CPS := 32.0                    # typewriter speed, chars per second
const K := 4                         # bubble pixel scale (the game's bubble art at 4x)

# timeline, seconds after the skip
const T_FADE := 0.7
const T_PAN := 4.8
const T_KID_SIT := 5.7
const T_CUT := 6.2
const T_CHILD := [6.6, 10.4]
const T_POINT := 10.5
const T_OLD := [10.9, 14.0]
const T_UP := [14.7, 18.6]           # he holds the point, then the camera drifts up his arm, past the treetops
const T_SKY := [15.8, 17.6]          # the night sky sweeps in over the world, a soft clean sweep top-down
const T_END := 20.4                  # ~2.8 s on the sky and the brightest star
const DRIFT := Vector2(36.0, -177.0) # world px the camera rises over T_UP (along his arm: up, a little right)
const SLIDE := 32.0                  # sky px the sky settles by as the camera rises (slow parallax; 96 screen px)
const SKY_BAND := 0.36               # the sky's sweep front: a smooth alpha ramp this tall, as a fraction of the frame

# lamp posts along the street (foot, vs the wreck foot), and one at the stern by the engines
const LAMPS := [Vector2(-2, 30), Vector2(-34, 10), Vector2(-112, 10), Vector2(-190, 10), Vector2(-268, 10), Vector2(-346, 10)]
const VILLAGER := [Vector2(-300, 24), Vector2(-122, 24)]   # walk from, to (feet, vs the wreck foot) over 0 .. T_CUT
# B_1's upper-right third: a small stand of the game's trees and a couple of rocks above the two-shot's frame (feet vs
# the wreck foot; all above y -154, so none shows in the two-shot, only in the wide and as the camera rises)
const SCENERY := [["boulder/1", Vector2(160, -166)], ["tree/1", Vector2(184, -188)], ["tree/0", Vector2(214, -204)],
	["tree/4", Vector2(242, -180)], ["stump/0", Vector2(268, -164)], ["boulder/2", Vector2(322, -160)]]

# chimney tops in each building image (art px), for the smoke
const CHIMNEYS := {
	"building/house": [Vector2(51, 0)],
	"building/stone_house": [Vector2(32, 0), Vector2(75, 0)],
	"building/shelter": [Vector2(50, 8)],
	"building/bakery": [Vector2(54, 2)],
}
const SIZES := {"house": Vector2i(2, 2), "stone_house": Vector2i(3, 3), "shelter": Vector2i(2, 2), "farm": Vector2i(2, 2),
	"well": Vector2i(1, 1)}
# B_1's open ground right of and below the wreck: [kind, tile offsets from the spot to try in order]. A farm plot and
# a well in front of the hull, houses at the frame's bottom and right edges (lit roofs at the far edges). None stands
# in the two-shot's frame, on the path or in the child's run in from the right.
const EDGES := [
	["farm", [Vector2i(4, 2), Vector2i(4, 3)]],
	["farm", [Vector2i(7, 2), Vector2i(7, 3)]],
	["well", [Vector2i(2, 2), Vector2i(1, 2)]],
	["house", [Vector2i(10, 3), Vector2i(10, 4), Vector2i(11, 2)]],
	["house", [Vector2i(0, 4), Vector2i(-1, 4), Vector2i(1, 4)]],
	["house", [Vector2i(9, -7), Vector2i(10, -7), Vector2i(8, -7)]],   # B_1's top-right corner, above the two-shot
]

class Late extends Node:
	var shot
	func _init(s) -> void:
		shot = s
		process_priority = 1000
	func _process(_d: float) -> void:
		shot.late()

class Speech extends Node2D:
	var items: Array = []           # {text, n, anchor, pop, bias}
	var font: Font
	func _draw() -> void:
		var fs := 9 * 4
		for it in items:
			var text: String = it.text
			var anchor: Vector2 = it.anchor
			var k := 4.0
			var tw := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
			var bw := ceilf(tw / k) * k + 8.0 * k
			var bh := 12.0 * k
			var bx := clampf(anchor.x - bw * float(it.bias), 32.0, 1920.0 - 32.0 - bw)
			var box := Rect2(bx - anchor.x, -14.0 * k, bw, bh)
			var s: float = it.pop
			draw_set_transform(anchor, 0.0, Vector2(s, s))
			draw_rect(box.grow(k), P.INK)
			draw_rect(box, P.PARCHMENT[3])
			# a band of shade along the bottom (the game's bubble is a small parchment card)
			draw_rect(Rect2(box.position.x, box.end.y - k, box.size.x, k), P.PARCHMENT[2])
			var tail := PackedVector2Array([Vector2(-3 * k, -2 * k - 1), Vector2(3 * k, -2 * k - 1), Vector2(0, k)])
			var tail_ink := PackedVector2Array([Vector2(-4 * k, -2 * k), Vector2(4 * k, -2 * k), Vector2(0, 2 * k)])
			draw_colored_polygon(tail_ink, P.INK)
			draw_colored_polygon(tail, P.PARCHMENT[3])
			var shown: String = text.substr(0, it.n)
			var asc := font.get_ascent(fs)
			var desc := font.get_descent(fs)
			var base_y := box.position.y + (bh + asc - desc) * 0.5
			draw_string(font, Vector2(box.position.x + 4.0 * k, roundf(base_y)), shown, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, P.UI_TEXT)
		draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)

## Chimney smoke, in the world (graded by the night like everything else): clean round puffs rising and drifting.
class Smoke extends Node2D:
	var puffs: Array = []           # ImageTexture by radius (index 0 unused)
	var items: Array = []           # [pos, r, alpha]
	func _draw() -> void:
		for it in items:
			var r: int = it[1]
			var pos: Vector2 = it[0]
			draw_texture(puffs[r], pos - Vector2(r, r), Color(1, 1, 1, float(it[2])))

## Fireflies, in screen space above the night (drawn additively): a 1-art-px core and a faint halo.
class Flies extends Node2D:
	var pts: Array = []             # [screen pos, art px size, brightness]
	func _draw() -> void:
		var c := Color(0.86, 1.0, 0.52)
		for p in pts:
			var s: float = p[1]
			var b: float = p[2]
			var at: Vector2 = p[0]
			draw_rect(Rect2(at - Vector2(s, s), Vector2(3.0 * s, 3.0 * s)), Color(c.r, c.g, c.b, 0.16 * b))
			draw_rect(Rect2(at - Vector2(s, 0), Vector2(3.0 * s, s)), Color(c.r, c.g, c.b, 0.18 * b))
			draw_rect(Rect2(at, Vector2(s, s)), Color(c.r, c.g, c.b, 0.95 * b))

var m
var stage := 0
var f := 0                 # frames since start (Movie Maker writes one per frame)
var skip := -1             # frame the shot clock starts
var cut := false
var spot := Vector2i.ZERO
var wx := 0.0
var wy := 0.0
var cam := Vector2.ZERO
var cam0 := Vector2.ZERO
var props: Node2D
var old_spr: Sprite2D
var kid_spr: Sprite2D
var lantern_local := Vector2.ZERO
var glow: Sprite2D
var glow_layer: CanvasLayer
var lamp_glows: Array = []
var vil_glow: Sprite2D
var speech: Speech
var black: ColorRect
var moon: ColorRect
var flies: Flies
var smoke: Smoke
var lamps: Array = []      # [Sprite2D, local foot]
var scenery: Array = []    # [Sprite2D, local foot]: SCENERY's sprites and their ground shadows
var villager: Node2D
var vil_body: Sprite2D
var vil_lamp: Sprite2D
var frames := {}           # cache of ImageTextures by key
var wreck: Dictionary
var fly_seed: Array = []
var aset
var sky_layer: CanvasLayer
var sky_spr: Sprite2D
var star_spr: Sprite2D
var star_frames: Array = []
var ground_spr: Sprite2D       # the furrow, the path and the wreck's shadow (film/ground_b.gd)
var ground_ok := {}            # tile -> open grass ground (the decal's mask)
var decor_mat: ShaderMaterial  # the game's grass decor, darkened (film/b_decor.gdshader)

func _ready() -> void:
	process_priority = -100
	Prewarm.done = true
	add_child(Late.new(self))
	var bl := CanvasLayer.new()
	bl.layer = 128
	add_child(bl)
	black = ColorRect.new()
	black.color = Color.BLACK
	black.size = Vector2(1920, 1080)
	bl.add_child(black)
	# moonlight over the game's night grade (layer 1): a fresh copy of the screen, then the pass
	var ml := CanvasLayer.new()
	ml.layer = 2
	add_child(ml)
	var bb := BackBufferCopy.new()
	bb.copy_mode = BackBufferCopy.COPY_MODE_VIEWPORT
	ml.add_child(bb)
	moon = ColorRect.new()
	moon.size = Vector2(1920, 1080)
	moon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var mm := ShaderMaterial.new()
	mm.shader = MoonShader
	moon.material = mm
	moon.visible = false
	ml.add_child(moon)
	# light glows and fireflies, additive, above the night
	glow_layer = CanvasLayer.new()
	glow_layer.layer = 3
	add_child(glow_layer)
	glow = _add_glow(Props.glow(40))
	for i in LAMPS.size():
		lamp_glows.append(_add_glow(Props.glow(20)))
	vil_glow = _add_glow(Props.glow(16))
	flies = Flies.new()
	var fm := CanvasItemMaterial.new()
	fm.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
	flies.material = fm
	glow_layer.add_child(flies)
	var sl := CanvasLayer.new()
	sl.layer = 4
	add_child(sl)
	speech = Speech.new()
	speech.font = PF.get_font()
	speech.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	sl.add_child(speech)
	# the last beat: the night sky and the brightest star, over everything but the black
	sky_layer = CanvasLayer.new()
	sky_layer.layer = 5
	sky_layer.visible = false
	add_child(sky_layer)
	sky_spr = Sprite2D.new()
	sky_spr.centered = false
	sky_spr.texture = ImageTexture.create_from_image(SkyB.sky())
	sky_spr.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	sky_spr.scale = Vector2(SkyB.S, SkyB.S)
	var skm := ShaderMaterial.new()
	skm.shader = SkyShader
	skm.set_shader_parameter("top", float(SkyB.ORG.y))
	skm.set_shader_parameter("rows", float(SkyB.FH))
	skm.set_shader_parameter("band", SKY_BAND)
	sky_spr.material = skm
	sky_layer.add_child(sky_spr)
	for arm in [9, 12, 6]:
		star_frames.append(ImageTexture.create_from_image(SkyB.star(arm)))
	star_spr = Sprite2D.new()
	star_spr.centered = false
	star_spr.texture = star_frames[0]
	star_spr.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	star_spr.scale = Vector2(SkyB.S, SkyB.S)
	star_spr.visible = false
	sky_layer.add_child(star_spr)
	# fireflies: spread over the grass round the wreck and the village edge (local px vs the wreck foot)
	for i in 18:
		var bx := lerpf(-70.0, 320.0, Px.rand01(i, 1, 913))
		var by := lerpf(-96.0, 26.0, Px.rand01(i, 2, 913))
		if i < 6:
			by = lerpf(-6.0, 22.0, Px.rand01(i, 3, 913))      # a few low over the grass at the hull's foot
		fly_seed.append([Vector2(bx, by), 6.0 + 10.0 * Px.rand01(i, 4, 913), 0.25 + 0.45 * Px.rand01(i, 5, 913),
			Px.rand01(i, 6, 913) * TAU, 2.4 + 2.2 * Px.rand01(i, 7, 913), Px.rand01(i, 8, 913)])

func _add_glow(im: Image) -> Sprite2D:
	var g := Sprite2D.new()
	g.texture = ImageTexture.create_from_image(im)
	g.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	var mat := CanvasItemMaterial.new()
	mat.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
	g.material = mat
	g.visible = false
	glow_layer.add_child(g)
	return g

func _process(_d: float) -> void:
	f += 1
	match stage:
		0:
			m = load("res://game/main.gd").new()
			m.show_title = false
			m.save_dir = "user://film_saves/"
			m.worlds_dir = "user://film_worlds/"
			get_tree().root.add_child(m)
			stage = 1
		1:
			_land()
			stage = 2
		2:
			_pin()
			for i in 100:
				m.sim.step()
				_pin()
				if m.sim.day_time >= Defs.NIGHT_START + 2700:
					break
			if m.sim.day_time >= Defs.NIGHT_START + 2700:
				skip = f
				print("SHOT_SKIP=%d" % f)
				stage = 3
		3:
			var t := (f - skip) / 30.0
			if t < T_CUT:
				cam = cam0 + Vector2(PAN * smoothstep(0.0, T_PAN, t), 0.0)
			else:
				if not cut:
					cut = true
					m._set_zoom(ZOOM_CLOSE)
				cam = Vector2(wx, wy) + CAM_CLOSE + DRIFT * smoothstep(T_UP[0], T_UP[1], t)
			_pin()
			if t >= T_END:
				print("SHOT_B: done")
				get_tree().quit()
				stage = 4

func _land() -> void:
	m.quick_path = m.save_dir + "quick.json"
	var meta: Dictionary = m.world_store.create_world("Film village", SEED, Defs.Difficulty.CHILL, "")
	meta["world_type"] = "sandbox"
	meta["sandbox_start"] = "town"
	meta["instant_build"] = true
	m.world_store.save_meta(meta)
	m._on_new_world(String(meta.id))
	m._set_zoom(ZOOM_WIDE)
	m.hud_hidden = true
	m.mouse_override = Vector2(-4000, -4000)
	_find_spot()
	wx = spot.x * Defs.TILE_PX
	wy = spot.y * Defs.TILE_PX + 24
	_densify()
	_edges()
	cam0 = Vector2(wx, wy) + CAM_WIDE - Vector2(PAN, 0)
	cam = cam0
	_pin()
	m._reset_view()
	_build_props()
	m.sim.day_time = Defs.NIGHT_START - 600

## Pick the wreck's spot at the village's EAST edge: the village fills the frame to the left, forest stands behind
## the hull, open grass under it and to its right (the child runs in from the right), nothing tall in front.
func _find_spot() -> void:
	var sim = m.sim
	var home: Vector2i = sim.colony.home
	var bt := {}
	for b in sim.colony.buildings:
		for k in sim.colony.footprint(b):
			bt[k] = true
	var R := Vector2i(46, 34)
	var gw := R.x * 2 + 1
	var grid := PackedInt32Array()
	grid.resize(gw * (R.y * 2 + 1))
	for y in range(-R.y, R.y + 1):
		for x in range(-R.x, R.x + 1):
			var tx := home.x + x
			var ty := home.y + y
			var v: int = sim.world.tile(tx, ty)
			if bt.has(Defs.tkey(tx, ty)):
				v = 100
			grid[(y + R.y) * gw + (x + R.x)] = v
	var GR: int = Defs.Terrain.GRASS
	var FO: int = Defs.Terrain.FOREST
	var best := -1e9
	var best_info := ""
	for cy in range(-22, 23):
		for cx in range(-30, 31):
			var ok := true
			# under the hull and the child's way in: open grass
			for y in range(cy - 1, cy + 1):
				for x in range(cx - 1, cx + 11):
					if grid[(y + R.y) * gw + (x + R.x)] != GR:
						ok = false
			if not ok:
				continue
			# behind the hull top: no buildings, no water or rock (forest is good)
			for x in range(cx, cx + 9):
				var v := grid[(cy - 2 + R.y) * gw + (x + R.x)]
				if v == 100 or v == Defs.Terrain.WATER or v == Defs.Terrain.MOUNTAIN or v == Defs.Terrain.ROCK:
					ok = false
			# in front: nothing tall (it would cover the people)
			for y in range(cy + 1, cy + 4):
				for x in range(cx - 1, cx + 12):
					var v := grid[(y + R.y) * gw + (x + R.x)]
					if v == 100 or v == FO:
						ok = false
			if not ok:
				continue
			var nb := 0
			var nfree := 0
			for y in range(cy - 7, cy + 4):
				for x in range(cx - 14, cx - 1):
					var v := grid[(y + R.y) * gw + (x + R.x)]
					if v == 100:
						nb += 1
					elif v == GR:
						nfree += 1
			var nf := 0
			for y in range(cy - 8, cy - 2):
				for x in range(cx - 2, cx + 13):
					if grid[(y + R.y) * gw + (x + R.x)] == FO:
						nf += 1
			var nr := 0
			for y in range(cy - 6, cy + 4):
				for x in range(cx + 11, cx + 16):
					if grid[(y + R.y) * gw + (x + R.x)] == 100:
						nr += 1
			var score := mini(nb, 44) * 1.5 + mini(nfree, 60) * 0.3 + mini(nf, 40) * 0.6 - nr * 1.0
			if nb < 8:
				score -= 60.0
			score -= 0.25 * Vector2(cx, cy).length()
			if score > best:
				best = score
				spot = home + Vector2i(cx, cy)
				best_info = "B=%d free=%d Fo=%d right=%d score=%.1f" % [nb, nfree, nf, nr, score]
	if best < -1e8:
		spot = home + Vector2i(8, 6)
		best_info = "fallback"
	print("SHOT_B spot=%s home=%s %s" % [spot, home, best_info])

## Fill the village out: real houses placed through the colony sim on the free grass west of the wreck, in two rows
## either side of a street (row spot.y + 1 stays free: the lamp posts and the villager use it).
func _densify() -> void:
	var col = m.sim.colony
	var world = m.sim.world
	var bt := {}
	for b in col.buildings:
		for k in col.footprint(b):
			bt[k] = true
	var cands: Array = []
	for y in range(spot.y - 8, spot.y + 4):
		for x in range(spot.x - 15, spot.x - 2):
			cands.append(Vector2i(x, y))
	var aim := Vector2(spot.x - 5, spot.y - 1)
	cands.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		return absf(a.x - aim.x) + 0.7 * absf(a.y - aim.y) < absf(b.x - aim.x) + 0.7 * absf(b.y - aim.y))
	var kinds := ["house", "stone_house", "house", "shelter", "house", "house", "stone_house", "house", "shelter", "house"]
	var placed := 0
	var ki := 0
	for c: Vector2i in cands:
		if placed >= 10:
			break
		for kind: String in [kinds[ki % kinds.size()], "house"]:
			var s: Vector2i = SIZES[kind]
			# north block ends on row spot.y; south block starts on spot.y + 2; both stay left of the wreck
			var north: bool = c.y + s.y - 1 <= spot.y
			var south: bool = c.y >= spot.y + 2 and c.y + s.y - 1 <= spot.y + 4
			if not (north or south) or c.x + s.x - 1 > spot.x - 2:
				continue
			var free := true
			for yy in range(c.y - 1, c.y + s.y + 1):
				for xx in range(c.x - 1, c.x + s.x + 1):
					if bt.has(Defs.tkey(xx, yy)):
						free = false
			for yy in range(c.y, c.y + s.y):
				for xx in range(c.x, c.x + s.x):
					if world.tile(xx, yy) != Defs.Terrain.GRASS:
						free = false
			if not free:
				continue
			var id: int = col.place(kind, c.x, c.y)
			if id <= 0:
				continue
			var bd = col.building(id)
			if bd != null and not bool(bd.get("done", false)):
				col.debug_complete(id)
			for yy in range(c.y, c.y + s.y):
				for xx in range(c.x, c.x + s.x):
					bt[Defs.tkey(xx, yy)] = true
			placed += 1
			ki += 1
			break
	print("SHOT_B densify: placed %d houses" % placed)

func _edges() -> void:
	var col = m.sim.colony
	var world = m.sim.world
	var bt := {}
	for b in col.buildings:
		for k in col.footprint(b):
			bt[k] = true
	var got: Array = []
	for e: Array in EDGES:
		var kind: String = e[0]
		var s: Vector2i = SIZES[kind]
		var why := "no free grass"
		for off: Vector2i in e[1]:
			var c: Vector2i = spot + off
			var free := true
			for yy in range(c.y - 1, c.y + s.y + 1):
				for xx in range(c.x - 1, c.x + s.x + 1):
					if bt.has(Defs.tkey(xx, yy)):
						free = false
			for yy in range(c.y, c.y + s.y):
				for xx in range(c.x, c.x + s.x):
					if world.tile(xx, yy) != Defs.Terrain.GRASS:
						free = false
			if not free:
				continue
			var err: String = col.placement_error(kind, c.x, c.y)
			var id: int = col.place(kind, c.x, c.y) if err == "" else 0
			if id <= 0:
				why = err
				continue
			var bd = col.building(id)
			if bd != null and not bool(bd.get("done", false)):
				col.debug_complete(id)
			for yy in range(c.y, c.y + s.y):
				for xx in range(c.x, c.x + s.x):
					bt[Defs.tkey(xx, yy)] = true
			why = "ok %s" % off
			break
		got.append("%s:%s" % [kind, why])
	print("SHOT_B edges: %s" % ", ".join(got))

## The ground decal's mask: open grass (bushes and boulders stand on grass too); never water, rock or forest floor.
func _ground_ok(lx: int, ly: int) -> bool:
	var k := Vector2i(floori((wx + lx) / Defs.TILE_PX), floori((wy + ly) / Defs.TILE_PX))
	if not ground_ok.has(k):
		var v: int = m.sim.world.tile(k.x, k.y)
		ground_ok[k] = v == Defs.Terrain.GRASS or v == Defs.Terrain.BUSH or v == Defs.Terrain.BUSH_PICKED \
			or v == Defs.Terrain.BOULDER
	return ground_ok[k]

func _pin() -> void:
	var s = m.sim
	s.hero_x = int(cam.x * SUB)
	s.prev_x = s.hero_x
	s.hero_y = int(cam.y * SUB)
	s.prev_y = s.hero_y
	s.hero_hp = Defs.HERO_HP
	s.storm_t = 0
	# no night stalkers in this shot (they hunt the hidden hero at the camera centre); the sheep stay
	if s.creatures != null:
		var keep: Array = []
		for c in s.creatures.list:
			if int(c.k) == Defs.Creature.GRAZER:
				keep.append(c)
		if keep.size() != s.creatures.list.size():
			s.creatures.list = keep
	m.hud_hidden = true
	m.mouse_override = Vector2(-4000, -4000)

func _tex(key: String, im: Image) -> ImageTexture:
	if not frames.has(key):
		frames[key] = ImageTexture.create_from_image(im)
	return frames[key]

func _sprite(tex: Texture2D, pos: Vector2, off: Vector2, parent: Node = null) -> Sprite2D:
	var s := Sprite2D.new()
	s.texture = tex
	s.centered = false
	s.offset = off
	s.position = pos
	(props if parent == null else parent).add_child(s)
	return s

func _tile_free(local: Vector2) -> bool:
	var tx := floori((wx + local.x) / Defs.TILE_PX)
	var ty := floori((wy + local.y) / Defs.TILE_PX)
	for b in m.sim.colony.buildings:
		for k in m.sim.colony.footprint(b):
			if k == Defs.tkey(tx, ty):
				return false
	var v: int = m.sim.world.tile(tx, ty)
	return v == Defs.Terrain.GRASS

func _build_props() -> void:
	aset = Art.get_set()
	wreck = Props.wreck()
	props = Node2D.new()
	props.name = "FilmWreck"
	m.ysort.add_child(props)
	var g := float(Props.GROUND)
	_sprite(ImageTexture.create_from_image(wreck.img), Vector2.ZERO, Vector2(0, -g))
	# the ground decal (furrow, path, moon shadow): on the terrain, under the trees, the decor and the y-sort
	var t0 := Time.get_ticks_msec()
	ground_ok.clear()
	ground_spr = Sprite2D.new()
	ground_spr.name = "FilmGround"
	ground_spr.centered = false
	ground_spr.texture = ImageTexture.create_from_image(Ground.decal(_ground_ok))
	_ground_slot()
	print("SHOT_B ground decal %d ms" % (Time.get_ticks_msec() - t0))
	decor_mat = ShaderMaterial.new()
	decor_mat.shader = DecorShader
	# real game trees grow up through the breach (the game's own tree art, called, not copied)
	var by := Props.breach_y()
	for tr in [["tree/3", Props.BX - 7.0, by + 2.0], ["tree/1", Props.BX + 9.0, by + 3.0]]:
		var o: Vector2i = aset.origin(tr[0])
		_sprite(aset.tex(tr[0]), Vector2(tr[1], tr[2] - g), -Vector2(o))
	_sprite(ImageTexture.create_from_image(wreck.lip), Vector2.ZERO, Vector2(0, -g))
	# grass tufts and flowers along the foot of the hull (the game's own tuft and flower art)
	var names := ["tuft/0", "tuft/1", "tuft/2", "tuft/3", "flower/0", "tuft/1", "flower/2", "tuft/2"]
	var xs := [34, 62, 88, 118, 150, 178, 222, 258]
	for i in xs.size():
		var nm: String = names[i % names.size()]
		var o: Vector2i = aset.origin(nm)
		var x: float = xs[i]
		var tf := _sprite(aset.tex(nm), Vector2(x, 3.0 + (i % 3)), -Vector2(o))
		tf.modulate = Color(0.70, 0.70, 0.75)    # sit down in the night grass, not glow over it
	# the lantern, the old man and the child on the hull
	var lx := Props.LANTERN_X
	var ly := Props.top_y(lx) + 1.0 - g
	_sprite(_tex("lantern", Props.lantern()), Vector2(lx, ly), -Props.LANTERN_FOOT)
	lantern_local = Vector2(lx, ly - 7.0)
	var ox := Props.SEAT_OLD
	old_spr = _sprite(_old({}), Vector2(ox, Props.top_y(ox) + 1.5 - g), -Props.OLD_SEAT)
	kid_spr = _sprite(_kid({}), Vector2.ZERO, -Props.KID_SEAT)
	kid_spr.visible = false
	# lamp posts (in the world's y-sort, so houses and people pass in front and behind)
	var lamp_tex := _tex("lamp", Props.lamp_post())
	lamps.clear()
	for i in LAMPS.size():
		var lp: Vector2 = LAMPS[i]
		var s := _sprite(lamp_tex, Vector2.ZERO, -Props.LAMP_FOOT, m.ysort)
		s.visible = _tile_free(lp)
		lamps.append([s, lp])
	# B_1's top-right: trees and rocks in the world's y-sort (each shadow sorts just before its own sprite)
	scenery.clear()
	for sc: Array in SCENERY:
		var nm: String = sc[0]
		var lp: Vector2 = sc[1]
		if not aset.has(nm) or not _tile_free(lp):
			continue
		if aset.has(nm + ".shadow"):
			var sh := _sprite(aset.tex(nm + ".shadow"), Vector2.ZERO, -Vector2(aset.origin(nm + ".shadow")), m.ysort)
			scenery.append([sh, lp - Vector2(0, 0.5)])
		scenery.append([_sprite(aset.tex(nm), Vector2.ZERO, -Vector2(aset.origin(nm)), m.ysort), lp])
	print("SHOT_B scenery: %d sprites" % scenery.size())
	# the villager with a hand lantern
	villager = Node2D.new()
	m.ysort.add_child(villager)
	vil_body = _sprite(_vil(0), Vector2.ZERO, -Props.MAN_FOOT, villager)
	vil_lamp = _sprite(_tex("hand_lantern", Props.hand_lantern()), Vector2(7, -12), -Props.HAND_LANTERN_TOP, villager)
	# chimney smoke above the roofs
	smoke = Smoke.new()
	smoke.z_index = 30
	for r in 5:
		smoke.puffs.append(ImageTexture.create_from_image(Props.puff(maxi(r, 1))))
	m.ysort.add_child(smoke)

func _old(q: Dictionary) -> Texture2D:
	var key := "old_%d_%s_%s_%s" % [q.get("by", 0), q.get("blink", false), q.get("pose", "idle"), q.get("look", false)]
	if not frames.has(key):
		frames[key] = ImageTexture.create_from_image(Props.old_man(q))
	return frames[key]

func _kid(q: Dictionary) -> Texture2D:
	var key := "kid_%d_%s_%d_%s" % [q.get("by", 0), q.get("blink", false), q.get("sw", 0), q.get("look", false)]
	if not frames.has(key):
		frames[key] = ImageTexture.create_from_image(Props.child(q))
	return frames[key]

func _kid_move(mode: String, i: int) -> Texture2D:
	var key := "kid_%s_%d" % [mode, i]
	if not frames.has(key):
		frames[key] = ImageTexture.create_from_image(Props.child_walk(i) if mode == "walk" else Props.child_climb(i))
	return frames[key]

func _vil(i: int) -> Texture2D:
	var key := "vil_%d" % i
	if not frames.has(key):
		frames[key] = ImageTexture.create_from_image(Props.villager_walk(i))
	return frames[key]

## Where the child is (image coords: x, foot row) and what it is doing, at shot time t.
func _kid_path(t: float) -> Array:
	if t >= T_KID_SIT:
		return [Props.SEAT_KID, Props.top_y(Props.SEAT_KID) + 1.5, "sit"]
	if t < 3.0:        # running in over the grass to the foot of the earth heap
		var x := lerpf(384.0, 272.0, clampf((t - 0.7) / 2.3, 0.0, 1.0))     # from off the wide's right edge
		return [x, float(Props.GROUND), "walk"]
	if t < 3.9:        # up the heap
		var x := lerpf(272.0, 237.0, (t - 3.0) / 0.9)
		return [x, Props.heap_y(x) + 1.0, "walk"]
	if t < 4.7:        # scrambling up the torn edge
		var k := (t - 3.9) / 0.8
		var x := lerpf(237.0, 229.0, k)
		var y := lerpf(Props.heap_y(237.0) + 1.0, Props.top_y(229.0) + 1.0, smoothstep(0.0, 1.0, k))
		return [x, y, "climb"]
	var x := lerpf(229.0, Props.SEAT_KID + 2.0, (t - 4.7) / (T_KID_SIT - 4.7))
	return [x, Props.top_y(x) + 1.0, "walk"]

## The ground decal sits right over the terrain: after the chunks AND after the chunk renderer's TerrainView sprite
## (the off-screen terrain viewport, inserted just after the chunks), under the objects, the decor and the y-sort.
func _ground_slot() -> void:
	var wr: Node = m.world_root
	if ground_spr.get_parent() != wr:
		if ground_spr.get_parent() != null:
			ground_spr.get_parent().remove_child(ground_spr)
		wr.add_child(ground_spr)
	var after: Node = m.chunks
	var tv = m.chunks.get("_tview")
	if tv is Node and is_instance_valid(tv) and tv.get_parent() == wr and tv.get_index() > after.get_index():
		after = tv
	var gi := ground_spr.get_index()
	var ai := after.get_index()
	if gi == ai + 1:
		return
	wr.move_child(ground_spr, ai if gi < ai else ai + 1)

## After main has drawn its frame state: place the props, hide the HUD and the hero, lights, smoke, speech.
func late() -> void:
	if m == null or stage < 2:
		return
	if props == null or not is_instance_valid(props):
		_build_props()
	for n: Node in [props, villager, smoke]:
		if n.get_parent() != m.ysort:
			n.get_parent().remove_child(n)
			m.ysort.add_child(n)
	var origin := Vector2(wx - m.chunks.origin_x, wy - m.chunks.origin_y)
	props.position = origin
	smoke.position = Vector2.ZERO
	if ground_spr != null and is_instance_valid(ground_spr):
		_ground_slot()
		ground_spr.position = origin + Vector2(Ground.L0, Ground.T0)
	# the game's grass tufts (y-sorted object rows): the film copy of the objects shader darkens them, so the pale
	# tufts sit in the grass instead of floating on it; the flat decor (flowers, ground shadows) gets decor_mat
	if m.objects != null and "mat" in m.objects:
		var om = m.objects.mat
		if om is ShaderMaterial and om.shader != ObjShaderB:
			om.shader = ObjShaderB
	if decor_mat != null and m.objects != null and "_live" in m.objects:
		for e in m.objects._live.values():
			var dc = e.get("decor") if e is Dictionary else null
			if dc is CanvasItem and dc.material != decor_mat:
				dc.use_parent_material = false
				dc.material = decor_mat
	for l in lamps + scenery:
		var s: Sprite2D = l[0]
		if s.get_parent() != m.ysort:
			s.get_parent().remove_child(s)
			m.ysort.add_child(s)
		s.position = origin + l[1]
	if m.hero_sprite != null:
		m.hero_sprite.visible = false
	if m.world_fog != null and "visible" in m.world_fog:
		m.world_fog.visible = false
	# the hidden hero still casts its shadow (and wet ripple) at the camera centre: hide those too
	if m.colony_view != null:
		for nm in ["_hero_shadow", "_hero_wet"]:
			var nd = m.colony_view.get(nm)
			if nd is CanvasItem:
				nd.visible = false
	for c in m.get_children():
		if c is CanvasLayer and c.layer >= 2:
			c.visible = false
	var t := 0.0 if skip < 0 else (f - skip) / 30.0
	_animate(t)
	var xf: Transform2D = props.get_global_transform_with_canvas()
	var z: float = m.zoom
	var tile := float(Defs.TILE_PX)
	var night = m.night
	var dk: float = night.darkness if night != null else 1.0
	var vs := Vector2(1920, 1080)
	# --- lights: the lantern takes the hero lamp's slot; the lamp posts and the villager's lantern are added
	var fl := 1.0 + 0.06 * sin(t * 11.0) + 0.04 * sin(t * 17.3 + 1.0)
	var lan: Vector2 = xf * lantern_local
	var mine: Array = [Vector4(lan.x, lan.y, 3.0 * tile * z * fl, clampf(0.85 * dk * fl, 0.0, 1.0))]
	for i in lamps.size():
		var s: Sprite2D = lamps[i][0]
		var g: Sprite2D = lamp_glows[i]
		g.visible = false
		if not s.visible:
			continue
		var lp: Vector2 = xf * (lamps[i][1] + Props.LAMP_LIGHT - Props.LAMP_FOOT)
		var lf := 1.0 + 0.04 * sin(t * 9.0 + i * 2.1) + 0.03 * sin(t * 15.7 + i)
		var r := 2.3 * tile * z * lf
		if Rect2(Vector2(-r, -r), vs + Vector2(2.0 * r, 2.0 * r)).has_point(lp):
			mine.append(Vector4(lp.x, lp.y, r, clampf(0.72 * dk * lf, 0.0, 1.0)))
			g.visible = true
			g.position = lp
			g.scale = Vector2(z, z)
			g.modulate = Color(1, 1, 1, clampf(0.6 * dk * lf, 0.0, 1.0))
	vil_glow.visible = false
	if villager.visible:
		var vp: Vector2 = villager.get_global_transform_with_canvas() * (vil_lamp.position + Vector2(0, 3.5))
		var r := 2.0 * tile * z * fl
		if Rect2(Vector2(-r, -r), vs + Vector2(2.0 * r, 2.0 * r)).has_point(vp):
			mine.append(Vector4(vp.x, vp.y, r, clampf(0.65 * dk * fl, 0.0, 1.0)))
			vil_glow.visible = true
			vil_glow.position = vp
			vil_glow.scale = Vector2(z, z)
			vil_glow.modulate = Color(1, 1, 1, clampf(0.6 * dk * fl, 0.0, 1.0))
	if night != null and night.mat != null:
		var arr = night.mat.get_shader_parameter("lights")
		if arr is PackedVector4Array:
			var n: int = night.light_count
			var keep := n - (1 if n > 0 and m.sim.hero_down == 0 else 0)
			keep = clampi(keep, 0, 32 - mine.size())
			var out := PackedVector4Array()
			out.resize(32)
			for i in keep:
				out[i] = arr[i]
			for j in mine.size():
				out[keep + j] = mine[j]
			night.mat.set_shader_parameter("lights", out)
			night.mat.set_shader_parameter("light_count", keep + mine.size())
	glow.visible = true
	glow.position = lan
	glow.scale = Vector2(z, z)
	glow.modulate = Color(1, 1, 1, clampf(0.75 * fl * dk, 0.0, 1.0))
	# --- moonlight over the grade
	moon.visible = true
	(moon.material as ShaderMaterial).set_shader_parameter("amount", clampf(dk * 1.1, 0.0, 1.0))
	(moon.material as ShaderMaterial).set_shader_parameter("px", z)
	# --- chimney smoke
	_smoke(t)
	# --- fireflies
	flies.pts.clear()
	for i in fly_seed.size():
		var fs: Array = fly_seed[i]
		var base: Vector2 = fs[0]
		var amp: float = fs[1]
		var fr: float = fs[2]
		var ph: float = fs[3]
		var per: float = fs[4]
		var off: float = fs[5]
		var p := base + Vector2(sin(t * fr + ph) * amp, sin(t * fr * 1.7 + ph * 2.0) * amp * 0.5)
		var c := fmod(t / per + off, 1.0)
		var b := smoothstep(0.0, 0.18, c) * (1.0 - smoothstep(0.32, 0.55, c))
		if b <= 0.02:
			continue
		var sp: Vector2 = xf * p.round()
		if sp.x < -20 or sp.y < -20 or sp.x > 1940 or sp.y > 1100:
			continue
		flies.pts.append([sp, z, b * clampf(dk * 1.2, 0.0, 1.0)])
	flies.queue_redraw()
	# --- speech: the child's box runs right (away from grandpa's face), grandpa's runs right of the tree
	speech.items.clear()
	var kid_head: Vector2 = xf * (kid_spr.position + Vector2(-1, -Props.KID_SEAT.y + 6.0))
	var old_top := 11.0 - Props.OLD_SEAT.y
	if t >= T_POINT:
		old_top = minf(old_top, 7.0 - Props.OLD_SEAT.y)
	var old_head: Vector2 = xf * (old_spr.position + Vector2(0, old_top - 2.0))
	_say(LINE_CHILD, t, T_CHILD, kid_head, 0.15)
	_say(LINE_OLD, t, T_OLD, old_head, 0.08)
	speech.queue_redraw()
	_sky(t)
	# fade from black
	black.color.a = 1.0 if skip < 0 else clampf(1.0 - (t - 0.1) / (T_FADE - 0.1), 0.0, 1.0)

## The last beat: the sky sweeps in from the top behind a soft, clean alpha front while the camera rises, settling by a few sky px
## along his arm's line as it does; the brightest star sits on that line and twinkles.
func _sky(t: float) -> void:
	var k := 0.0 if skip < 0 else smoothstep(T_SKY[0], T_SKY[1], t)
	sky_layer.visible = k > 0.0
	if k <= 0.0:
		return
	var e := smoothstep(T_SKY[0] - 0.2, T_END - 1.0, t)
	var off := (DRIFT.normalized() * SLIDE * SkyB.S * (1.0 - e)).round()
	sky_spr.position = -Vector2(SkyB.ORG) * SkyB.S + off
	# the front's centre runs from just above the frame to just below it, so it lands mid-frame at k = 0.5 (B_5)
	var front := lerpf(-SKY_BAND * 0.5 - 0.01, 1.0 + SKY_BAND * 0.5 + 0.01, k)
	var skm := sky_spr.material as ShaderMaterial
	skm.set_shader_parameter("front", front)
	skm.set_shader_parameter("top", -sky_spr.position.y / SkyB.S)
	skm.set_shader_parameter("t", t)
	star_spr.texture = star_frames[[0, 1, 0, 2][int(t / 0.35) % 4]]
	star_spr.position = Vector2(SkyB.STAR - Vector2i(SkyB.STAR_C, SkyB.STAR_C)) * SkyB.S + off
	# the star fades in with the sky at its own row (the same ramp as the shader), a touch behind it
	var star_mid := (star_spr.position.y + (SkyB.STAR_C + 0.5) * SkyB.S) / float(SkyB.FH * SkyB.S)
	var sa := 1.0 - smoothstep(0.0, 1.0, (star_mid - front) / SKY_BAND + 0.5)
	star_spr.visible = sa > 0.0
	star_spr.modulate = Color(1, 1, 1, sa * sa)

func _smoke(t: float) -> void:
	smoke.items.clear()
	if m.colony_view == null or t <= 0.0:
		smoke.queue_redraw()
		return
	var bld: Dictionary = m.colony_view._bld
	var camg: Vector2 = props.global_position + (cam - Vector2(wx, wy))
	var j := 0
	for id in bld:
		var e: Dictionary = bld[id]
		var key: String = String(e.get("key", ""))
		if not CHIMNEYS.has(key):
			continue
		var s = e.get("s")
		if not (s is Sprite2D) or not s.visible:
			continue
		var spr: Sprite2D = s
		if spr.global_position.distance_to(camg) > 700.0:
			continue
		var o: Vector2 = Vector2(aset.origin(key))
		var w: float = spr.texture.get_width() if spr.texture != null else 0.0
		for cp: Vector2 in CHIMNEYS[key]:
			var px := cp.x if not spr.flip_h else w - 1.0 - cp.x
			var top: Vector2 = smoke.to_local(spr.global_position + Vector2(px, cp.y) - o) + Vector2(0, -2)
			var ph := Px.rand01(int(id), j, 77)
			j += 1
			for k in 7:
				var age := fmod(t * 0.28 + k / 7.0 + ph, 1.0)
				var rise := age * 46.0
				var dx := age * age * 20.0 + sin(t * 0.9 + k * 1.7 + ph * 6.0) * 2.0 * age
				var r := clampi(1 + int(age * 3.4), 1, 4)
				var a := (1.0 - age) * 0.62 * smoothstep(0.0, 0.08, age)
				smoke.items.append([(top + Vector2(dx, -rise)).round(), r, a])
	smoke.queue_redraw()

func _say(text: String, t: float, span: Array, anchor: Vector2, bias: float) -> void:
	var a: float = span[0]
	var b: float = span[1]
	if t < a or t >= b:
		return
	var n := clampi(int((t - a) * CPS) + 1, 1, text.length())
	var pop := clampf((t - a) / 0.15, 0.0, 1.0)
	var s := 0.7 + 0.3 * (1.0 - pow(1.0 - pop, 3.0))
	speech.items.append({"text": text, "n": n, "anchor": anchor.round(), "pop": s, "bias": bias})

func _animate(t: float) -> void:
	var g := float(Props.GROUND)
	var br := int(fmod(t, 1.4) >= 0.7)                       # slow old breath
	var kb := int(fmod(t + 0.3, 1.0) >= 0.5)                 # quicker child breath
	var blink_o := fmod(t + 0.4, 3.3) < 0.12
	var blink_k := fmod(t + 1.9, 2.7) < 0.12
	var pose := "idle"
	if t >= T_POINT + 0.2:
		pose = "point"
	elif t >= T_POINT:
		pose = "mid"
	old_spr.texture = _old({"by": br, "blink": blink_o, "pose": pose, "look": t >= T_POINT + 0.2})
	# the child: runs in, climbs, walks along the hull, sits; looks up at grandpa when asking, then at the sky
	var kp := _kid_path(t)
	var mode: String = kp[2]
	kid_spr.visible = t >= 0.7 or skip < 0
	kid_spr.position = Vector2(kp[0], float(kp[1]) - g).round()
	if mode == "sit":
		var sw := 0
		if t < T_POINT + 0.4:
			var ph := fmod(t, 1.0)
			sw = 1 if ph < 0.25 else (0 if ph < 0.5 else (-1 if ph < 0.75 else 0))
		kid_spr.texture = _kid({"by": kb, "blink": blink_k, "sw": sw, "look": t >= T_CHILD[0]})
		kid_spr.offset = -Props.KID_SEAT
	elif mode == "climb":
		kid_spr.texture = _kid_move("climb", int((t - 3.9) * 10.0) % 6)
		kid_spr.offset = -Props.KID_FOOT
	else:
		kid_spr.texture = _kid_move("walk", int(t * 12.0) % 6)
		kid_spr.offset = -Props.KID_FOOT
	# the villager walks the street with a lantern, until the cut
	var vk := clampf(t / T_CUT, 0.0, 1.0)
	var vfoot: Vector2 = VILLAGER[0].lerp(VILLAGER[1], vk)
	villager.visible = t < T_CUT and skip >= 0
	villager.position = (props.position + vfoot).round()
	var vi := int(t * 10.0) % 6
	vil_body.texture = _vil(vi)
	vil_lamp.position = Vector2(7 + (1 if vi < 3 else 0), -12)
