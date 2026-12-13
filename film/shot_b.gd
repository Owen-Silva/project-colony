extends Node
## Shot B (scene 1): night at the edge of the village. The real game draws everything around the wreck: it boots
## game/main.gd into a sandbox town (the real terrain, forest, village, lit windows and night overlay) and the
## film only adds three props drawn in code in the same style (film/props_b.gd): the sunk hull with trees growing
## out of the breach, the white-haired old hero, the child, and a lantern between them. The HUD is hidden, the
## hero's own sprite is hidden and his lamp is moved onto the lantern. Speech boxes are the game's bubble style.
##
## The boot and the warm-up to full night run first, under black; the shot prints SHOT_SKIP=<frames> so the
## render script drops those frames.

const P = preload("res://game/art/palette.gd")
const PF = preload("res://ui/theme/pixel_font.gd")
const Defs = preload("res://sim/defs.gd")
const Art = preload("res://game/art/art.gd")
const Props = preload("res://film/props_b.gd")
const Prewarm = preload("res://game/prewarm.gd")

const SEED := 20261227
const ZOOM := 4.0
const SUB := 8                       # sim sub-units per world px
const CAM_OFF := Vector2(Props.W * 0.5 + 80.0, -50.0)   # camera vs the wreck foot: wreck left of centre, village right
const DRIFT := 22.0                  # world px the camera drifts right over the shot
const LINE_CHILD := "Grandpa... where did we come from?"
const LINE_OLD := "Up there. Past the brightest one."
const CPS := 32.0                    # typewriter speed, chars per second
const K := 4                         # bubble pixel scale (the game's bubble art at 4x)

# timeline, seconds after the skip
const T_FADE := 0.7
const T_CHILD := [0.8, 4.6]
const T_POINT := 4.6
const T_OLD := [4.9, 8.9]
const T_END := 9.4

class Late extends Node:
	var shot
	func _init(s) -> void:
		shot = s
		process_priority = 1000
	func _process(_d: float) -> void:
		shot.late()

class Speech extends Node2D:
	var items: Array = []           # {text, n, anchor, pop}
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
			var bx := clampf(anchor.x - bw * 0.5, 32.0, 1920.0 - 32.0 - bw)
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

var m
var stage := 0
var f := 0                 # frames since start (Movie Maker writes one per frame)
var skip := -1             # frame the shot clock starts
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
var speech: Speech
var black: ColorRect
var frames := {}           # cache of ImageTextures by key
var wreck: Dictionary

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
	var gl := CanvasLayer.new()
	gl.layer = 2
	add_child(gl)
	glow = Sprite2D.new()
	glow.texture = ImageTexture.create_from_image(Props.glow(40))
	glow.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	var mat := CanvasItemMaterial.new()
	mat.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
	glow.material = mat
	glow.visible = false
	gl.add_child(glow)
	var sl := CanvasLayer.new()
	sl.layer = 3
	add_child(sl)
	speech = Speech.new()
	speech.font = PF.get_font()
	speech.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	sl.add_child(speech)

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
			cam = cam0 + Vector2(DRIFT * smoothstep(0.0, T_END, t), 0.0)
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
	m._set_zoom(ZOOM)
	m.hud_hidden = true
	m.mouse_override = Vector2(-4000, -4000)
	_find_spot()
	wx = spot.x * Defs.TILE_PX
	wy = spot.y * Defs.TILE_PX + 24
	cam0 = Vector2(wx, wy) + CAM_OFF - Vector2(DRIFT * 0.5, 0)
	cam = cam0
	_pin()
	m._reset_view()
	_build_props()
	m.sim.day_time = Defs.NIGHT_START - 600

## Pick the wreck's spot: grass at the edge of the village, houses in frame, forest in frame, nothing in front.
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
	var best := -1e9
	var best_info := ""
	for cy in range(-22, 23, 2):
		for cx in range(-30, 31, 2):
			var ok := true
			# under the hull: open ground (grass, or forest only on the far row)
			for y in range(cy - 3, cy + 2):
				for x in range(cx - 1, cx + 8):
					var v := grid[(y + R.y) * gw + (x + R.x)]
					if v == 100 or v == Defs.Terrain.WATER or v == Defs.Terrain.MOUNTAIN or v == Defs.Terrain.ROCK:
						ok = false
					elif v == Defs.Terrain.FOREST and y > cy - 3:
						ok = false
			if not ok or grid[(cy + R.y) * gw + (cx + R.x)] != Defs.Terrain.GRASS:
				continue
			# in front of it: nothing tall (it would cover the people)
			for y in range(cy + 1, cy + 4):
				for x in range(cx - 2, cx + 9):
					var v := grid[(y + R.y) * gw + (x + R.x)]
					if v == 100 or v == Defs.Terrain.FOREST:
						ok = false
			if not ok:
				continue
			var nb := 0
			var nf := 0
			for y in range(cy - 7, cy + 5):
				for x in range(cx - 7, cx + 14):
					var v := grid[(y + R.y) * gw + (x + R.x)]
					if v == 100:
						nb += 1
					elif v == Defs.Terrain.FOREST:
						nf += 1
			var score := mini(nb, 20) * 3.0 + mini(nf, 40) - (50.0 if nb < 4 else 0.0) - (30.0 if nf < 8 else 0.0)
			score -= 0.3 * Vector2(cx, cy).length()
			if score > best:
				best = score
				spot = home + Vector2i(cx, cy)
				best_info = "B=%d Fo=%d score=%.1f" % [nb, nf, score]
	if best < -1e8:
		spot = home + Vector2i(6, 6)
		best_info = "fallback"
	print("SHOT_B spot=%s home=%s %s" % [spot, home, best_info])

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

func _sprite(tex: Texture2D, pos: Vector2, off: Vector2) -> Sprite2D:
	var s := Sprite2D.new()
	s.texture = tex
	s.centered = false
	s.offset = off
	s.position = pos
	props.add_child(s)
	return s

func _build_props() -> void:
	wreck = Props.wreck()
	props = Node2D.new()
	props.name = "FilmWreck"
	m.ysort.add_child(props)
	var g := float(Props.GROUND)
	_sprite(ImageTexture.create_from_image(wreck.img), Vector2.ZERO, Vector2(0, -g))
	# real game trees grow out of the breach (the game's own tree art, called, not copied)
	var aset = Art.get_set()
	var by := Props.breach_y()
	for tr in [["tree/3", Props.BX - 7.0, by + 2.0], ["tree/1", Props.BX + 9.0, by + 3.0]]:
		var o: Vector2i = aset.origin(tr[0])
		_sprite(aset.tex(tr[0]), Vector2(tr[1], tr[2] - g), -Vector2(o))
	_sprite(ImageTexture.create_from_image(wreck.lip), Vector2.ZERO, Vector2(0, -g))
	# lantern, the old man and the child on the hull
	var lx := 110.0
	var ly := Props.top_y(lx) + 1.0 - g
	_sprite(ImageTexture.create_from_image(Props.lantern()), Vector2(lx, ly), -Props.LANTERN_FOOT)
	lantern_local = Vector2(lx, ly - 7.0)
	var ox := 126.0
	old_spr = _sprite(_old({}), Vector2(ox, Props.top_y(ox) + 1.5 - g), -Props.OLD_SEAT)
	var kx := 151.0
	kid_spr = _sprite(_kid({}), Vector2(kx, Props.top_y(kx) + 1.5 - g), -Props.KID_SEAT)
	# grass tufts and flowers along the foot of the hull (the game's own tuft and flower art)
	var names := ["tuft/0", "tuft/1", "tuft/2", "tuft/3", "flower/0", "tuft/1", "flower/2", "tuft/2"]
	var xs := [8, 22, 47, 71, 96, 118, 150, 172, 190]
	for i in xs.size():
		var nm: String = names[i % names.size()]
		var o: Vector2i = aset.origin(nm)
		var x: float = xs[i]
		_sprite(aset.tex(nm), Vector2(x, Props.ground_y(x) + 2.0 + (i % 3) - g), -Vector2(o))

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

## After main has drawn its frame state: place the props, hide the HUD and the hero, light the lantern, speech.
func late() -> void:
	if m == null or stage < 2:
		return
	if props == null or not is_instance_valid(props):
		_build_props()
	elif props.get_parent() != m.ysort:
		props.get_parent().remove_child(props)
		m.ysort.add_child(props)
	props.position = Vector2(wx - m.chunks.origin_x, wy - m.chunks.origin_y)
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
	# the lantern takes the hero lamp's place in the night overlay (the last light while the hero stands)
	var xf: Transform2D = props.get_global_transform_with_canvas()
	var sp: Vector2 = xf * lantern_local
	var fl := 1.0 + 0.06 * sin(t * 11.0) + 0.04 * sin(t * 17.3 + 1.0)
	var night = m.night
	if night != null and night.mat != null and night.light_count > 0 and m.sim.hero_down == 0:
		var arr = night.mat.get_shader_parameter("lights")
		if arr is PackedVector4Array and arr.size() >= night.light_count:
			arr[night.light_count - 1] = Vector4(sp.x, sp.y, 3.0 * Defs.TILE_PX * m.zoom * fl, clampf(0.85 * night.darkness * fl, 0.0, 1.0))
			night.mat.set_shader_parameter("lights", arr)
	glow.visible = true
	glow.position = sp
	glow.scale = Vector2(m.zoom, m.zoom)
	glow.modulate = Color(1, 1, 1, clampf(0.75 * fl * (night.darkness if night != null else 1.0), 0.0, 1.0))
	# speech
	speech.items.clear()
	var head_old: Vector2 = xf * (old_spr.position + Vector2(0, -Props.OLD_SEAT.y + 9.0))
	var head_kid: Vector2 = xf * (kid_spr.position + Vector2(-1, -Props.KID_SEAT.y + 4.0))
	_say(LINE_CHILD, t, T_CHILD, head_kid)
	_say(LINE_OLD, t, T_OLD, head_old)
	speech.queue_redraw()
	# fade from black
	black.color.a = 1.0 if skip < 0 else clampf(1.0 - (t - 0.1) / (T_FADE - 0.1), 0.0, 1.0)

func _say(text: String, t: float, span: Array, anchor: Vector2) -> void:
	var a: float = span[0]
	var b: float = span[1]
	if t < a or t >= b:
		return
	var n := clampi(int((t - a) * CPS) + 1, 1, text.length())
	var pop := clampf((t - a) / 0.15, 0.0, 1.0)
	var s := 0.7 + 0.3 * (1.0 - pow(1.0 - pop, 3.0))
	speech.items.append({"text": text, "n": n, "anchor": anchor.round(), "pop": s})

func _animate(t: float) -> void:
	var br := int(fmod(t, 1.4) >= 0.7)                       # slow old breath
	var kb := int(fmod(t + 0.3, 1.0) >= 0.5)                 # quicker child breath
	var blink_o := fmod(t + 0.4, 3.3) < 0.12
	var blink_k := fmod(t + 1.9, 2.7) < 0.12
	var pose := "idle"
	if t >= T_POINT + 0.2:
		pose = "point"
	elif t >= T_POINT:
		pose = "mid"
	var look := t >= T_POINT + 0.2
	old_spr.texture = _old({"by": br, "blink": blink_o, "pose": pose, "look": look})
	var sw := 0
	if t < T_POINT + 0.4:
		var ph := fmod(t, 1.0)
		sw = 1 if ph < 0.25 else (0 if ph < 0.5 else (-1 if ph < 0.75 else 0))
	kid_spr.texture = _kid({"by": kb, "blink": blink_k, "sw": sw, "look": look})
