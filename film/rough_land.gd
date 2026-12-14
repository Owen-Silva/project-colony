extends "res://film/shot_b.gd"
## Rough cut ("The Last Ship"): the landing and the first years, in the real game world (Shot B's world and wreck).
##   s5: THE FALL. A burning streak across the evening sky over forest and water (FILM, painted 2D); impact; the
##       wreck at dusk in the game world, fires and smoke; black. "We came down at dusk."
##   s6: SIX. Morning, the smoking wreck in the clearing. The hatch opens; the young leader walks out, then five more,
##       one at a time. A long wait. "Two hundred of us got on that ship." / "Six of us walked out."
##   s7: MAKING A HOME. The first fire beside the wreck under the stars; then days pass (time-lapse): the village
##       spreads out from the wreck, trees grow up through the hull. "We buried our dead. We built. We had children."
##       / "And every night, I watched the sky."
## Segment id after "--" (seg=s5 | s6 | s7); length from res://film/rough_cut.txt.
## Stand-ins (blocking): the wreck is Shot B's overgrown hull (vines and all) in every scene; the village is the real
## town with its buildings, colonists and lamps hidden, then revealed by distance from the wreck (no construction, no
## fields being cut, no seasons); the survivors are the game's walking villager art; the hatch is a dark rect and a
## sliding plate; the s5 sky shot is a painted 2D card; trees are not flattened (Shot B's furrow decal is the trench).

const RC = preload("res://film/rough_common.gd")

const S5_GAME := 8.5             # cut from the painted sky to the game world (the impact)
const S5_OUT := [14.8, 15.6]     # to black
const S5_CAP := [15.9, 19.6]
const S6_HATCH := 2.0
const S6_OUT := [19.3, 20.0]
const S6_CAPS := [["Two hundred of us got on that ship.", 2.5, 7.0], ["Six of us walked out.", 14.0, 18.5]]
const S6_OUT_T := [3.0, 5.0, 6.3, 7.6, 8.9, 10.2]     # when each of the six steps out (the leader first)
const S6_SLOTS := [Vector2(232, 26), Vector2(214, 32), Vector2(252, 33), Vector2(196, 24), Vector2(270, 27), Vector2(286, 20)]
const S7_LAPSE := [5.5, 22.0]    # five days pass
const S7_DAYS := 5
const S7_OUT := [24.4, 25.0]
const S7_CAPS := [["We buried our dead. We built. We had children.", 1.0, 7.0], ["And every night, I watched the sky.", 18.5, 23.8]]
const S7_FIRE := Vector2(118, 30)
const S7_RING := [Vector2(-31, -4), Vector2(-12, -15), Vector2(12, -15), Vector2(31, -4), Vector2(-24, 12), Vector2(24, 12)]
const CENTRE := Vector2(150, -20)   # the wreck's middle (props local): the village grows out from here
const FIRE_X := [38.0, 96.0, 150.0, 204.0, 248.0]

class Paint extends Control:
	var fn: Callable
	func _draw() -> void:
		fn.call(self)

## Wreck smoke and fires in world px (y-sorted with the world, above the hull): big soft puffs, flickering flames.
class Plume extends Node2D:
	var puffs: Array = []           # ImageTexture by radius
	var items: Array = []           # [pos, r, alpha, tint]
	var flames: Array = []          # [pos, size, colour]
	func _draw() -> void:
		for fl in flames:
			var s: float = fl[1]
			var p: Vector2 = fl[0]
			draw_rect(Rect2(p - Vector2(s * 0.5, s), Vector2(s, s)).abs(), fl[2])
		for it in items:
			var r: int = it[1]
			var pos: Vector2 = it[0]
			var c: Color = it[3]
			draw_texture(puffs[r], pos - Vector2(r, r), Color(c.r, c.g, c.b, float(it[2])))

var seg := "s5"
var nfr := 600
var cap_layer: CanvasLayer
var caps: Array = []
var paint_layer: CanvasLayer
var paint: Paint
var white: ColorRect
var plume: Plume
var figs: Array = []            # Sprite2D, the six
var hatch_hole: Sprite2D
var hatch_door: Sprite2D
var fire_spr: Sprite2D
var breach_trees: Array = []    # [Sprite2D]
var lantern_spr: Sprite2D
var set_up := false
var cur_zoom := 0.0
var now_t := 0.0
var trees_s5: Array = []        # painted forest: [x, h]
var hills_s5: Array = []

func _ready() -> void:
	seg = RC.seg_id("s5")
	nfr = RC.frames(seg)
	print("ROUGH: seg=%s frames=%d" % [seg, nfr])
	super._ready()
	paint_layer = CanvasLayer.new()
	paint_layer.layer = 6
	add_child(paint_layer)
	paint = Paint.new()
	paint.position = Vector2.ZERO
	paint.size = Vector2(1920, 1080)
	paint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	paint.fn = _paint
	paint_layer.add_child(paint)
	white = ColorRect.new()
	white.color = Color(1.0, 0.97, 0.9, 0.0)
	white.size = Vector2(1920, 1080)
	white.mouse_filter = Control.MOUSE_FILTER_IGNORE
	paint_layer.add_child(white)
	cap_layer = CanvasLayer.new()
	cap_layer.layer = 129
	add_child(cap_layer)
	if seg == "s5":
		RC.caption(cap_layer, "We came down at dusk.", S5_CAP[0], S5_CAP[1], caps)
	elif seg == "s6":
		for c in S6_CAPS:
			RC.caption(cap_layer, c[0], c[1], c[2], caps)
	else:
		for c in S7_CAPS:
			RC.caption(cap_layer, c[0], c[1], c[2], caps)
	var rng := RandomNumberGenerator.new()
	rng.seed = 51
	var x := -20.0
	while x < 1960.0:
		trees_s5.append([x, rng.randf_range(34.0, 86.0)])
		x += rng.randf_range(14.0, 30.0)
	for i in 9:
		hills_s5.append([i * 260.0 - 60.0 + rng.randf_range(-40.0, 40.0), rng.randf_range(40.0, 90.0), rng.randf_range(180.0, 300.0)])

func _process(d: float) -> void:
	if stage < 3:
		super._process(d)
		if stage == 3:
			_frame()
		return
	if stage > 3:
		return
	f += 1
	_frame()

func _zoom(z: float) -> void:
	if z != cur_zoom:
		cur_zoom = z
		cut = true
		m._set_zoom(z)

func _frame() -> void:
	var t := (f - skip) / 30.0
	now_t = t
	var base := Vector2(wx, wy)
	if seg == "s5":
		m.sim.day_time = Defs.NIGHT_START - 30 * 10              # dusk
		_zoom(ZOOM_WIDE)
		var shake := 0.0
		if t >= S5_GAME:
			shake = 9.0 * exp(-(t - S5_GAME) / 0.7)
		cam = base + Vector2(140, -40) + Vector2(sin(t * 53.0), cos(t * 41.0)) * shake
	elif seg == "s6":
		m.sim.day_time = 30 * 15 + 600                          # morning
		_zoom(ZOOM_CLOSE)
		cam = base + Vector2(222, -28)
	else:
		var night := Defs.NIGHT_START + 2700
		var k := clampf((t - S7_LAPSE[0]) / (S7_LAPSE[1] - S7_LAPSE[0]), 0.0, 1.0)
		m.sim.day_time = int(night + k * S7_DAYS * Defs.DAY_TICKS) % Defs.DAY_TICKS
		if t < S7_LAPSE[0]:
			_zoom(ZOOM_CLOSE)
			cam = base + Vector2(128, -6)
		else:
			_zoom(ZOOM_WIDE)
			cam = base + Vector2(-60, -50)
	cam = cam.round()
	_pin()
	if f - skip >= nfr + 2:
		print("ROUGH: done seg=%s" % seg)
		get_tree().quit()
		stage = 4

## One-time: find the breach trees and the lantern among the props, add the hatch, the six, the fire, the plume.
func _setup() -> void:
	set_up = true
	var g := float(Props.GROUND)
	var lt: Texture2D = frames.get("lantern")
	var t3: Texture2D = aset.tex("tree/3")
	var t1: Texture2D = aset.tex("tree/1")
	for c in props.get_children():
		if c is Sprite2D:
			var s := c as Sprite2D
			if lt != null and s.texture == lt:
				lantern_spr = s
			elif s.texture == t3 or s.texture == t1:
				breach_trees.append(s)
	# the hatch: a dark opening and a metal plate that slides aside (STAND-IN)
	var hx := float(Props.HATCH_X)
	var y0 := roundi(Props.top_y(hx) + Props.D * 0.27)
	var h := int(g) - y0
	var hole := Image.create(11, h, false, Image.FORMAT_RGBA8)
	hole.fill(P.INK)
	hatch_hole = _sprite(ImageTexture.create_from_image(hole), Vector2(hx, y0 - g), Vector2.ZERO)
	var door := Image.create(11, h, false, Image.FORMAT_RGBA8)
	door.fill(P.METAL[1])
	for yy in h:
		door.set_pixel(0, yy, P.METAL[0])
		door.set_pixel(10, yy, P.METAL[0])
	hatch_door = _sprite(ImageTexture.create_from_image(door), Vector2(hx, y0 - g), Vector2.ZERO)
	hatch_hole.visible = false
	hatch_door.visible = false
	# s7: the first fire (the game's campfire and flame art), with the six around it, back ones first
	if seg == "s7":
		var order: Array = []
		for i in S7_RING.size():
			order.append(i)
		order.sort_custom(func(a, b): return S7_RING[a].y < S7_RING[b].y)
		var fire_done := false
		for i in order:
			var off: Vector2 = S7_RING[i]
			if off.y > 0.0 and not fire_done:
				_add_fire()
				fire_done = true
			var s := _sprite(_vil(0), (S7_FIRE + off).round(), -Props.MAN_FOOT)
			s.flip_h = off.x > 0.0
			figs.append(s)
		if not fire_done:
			_add_fire()
	elif seg == "s6":
		for i in 6:
			var s := _sprite(_vil(0), Vector2(hx + 5.0, 0.0), -Props.MAN_FOOT)
			s.visible = false
			if i > 0:
				s.modulate = Color(0.92 + 0.02 * i, 0.9, 0.88 - 0.02 * i)
			figs.append(s)
	plume = Plume.new()
	plume.z_index = 30
	for r in 11:
		plume.puffs.append(ImageTexture.create_from_image(Props.puff(maxi(r, 1))))
	m.ysort.add_child(plume)

func _add_fire() -> void:
	fire_spr = aset.make_sprite(Art.building_sprite("campfire"))
	fire_spr.position = S7_FIRE
	props.add_child(fire_spr)
	if aset.has("fx/flame"):
		var fl := AnimatedSprite2D.new()
		fl.sprite_frames = aset.sprite_frames({"burn": "fx/flame"})
		fl.centered = false
		fl.offset = -Vector2(aset.origin("fx/flame"))
		fl.position = Vector2(0, -15)
		fl.play("burn")
		fire_spr.add_child(fl)

## How far (world px) the village has come back around the wreck; < 0: nothing yet.
func _reveal(t: float) -> float:
	if seg != "s7" or t < S7_LAPSE[0]:
		return -1.0
	return lerpf(30.0, 1300.0, smoothstep(S7_LAPSE[0] + 0.5, S7_LAPSE[1] - 2.0, t))

func _village(t: float) -> void:
	var rv := _reveal(t)
	var ctr: Vector2 = props.position + CENTRE
	var cv = m.colony_view
	if cv == null:
		return
	for id in cv._bld:
		var e: Dictionary = cv._bld[id]
		var s = e.get("s")
		if not (s is Node2D):
			continue
		var on: bool = rv >= 0.0 and (s as Node2D).position.distance_to(ctr) <= rv
		for key in e:
			var v = e[key]
			if v is CanvasItem:
				(v as CanvasItem).visible = on
			elif v is Array:
				for x in v:
					if x is CanvasItem:
						(x as CanvasItem).visible = on
	var agents_on := rv >= 0.0 and t >= S7_LAPSE[0] + 1.5
	for dict in [cv._ags, cv._crs]:
		for id in dict:
			var e: Dictionary = dict[id]
			var n = e.get("n")
			if not (n is Node2D):
				continue
			var on: bool = agents_on and (n as Node2D).position.distance_to(ctr) <= rv - 40.0
			for key in ["n", "sh", "ico"]:
				var v = e.get(key)
				if v is CanvasItem:
					(v as CanvasItem).visible = on
	for l in lamps:
		var s: Sprite2D = l[0]
		s.visible = rv >= 0.0 and (props.position + l[1]).distance_to(ctr) <= rv

func late() -> void:
	if m == null or stage < 2 or props == null:
		super.late()
		return
	if not set_up:
		super.late()
		_setup()
	var t := 0.0 if skip < 0 else (f - skip) / 30.0
	_village(t)
	var night = m.night
	var arr0 = null
	var n0 := 0
	if night != null and night.mat != null:
		arr0 = night.mat.get_shader_parameter("lights")
		n0 = night.light_count
	super.late()
	if skip < 0:
		return
	_village(t)          # Shot B's late() shows its lamps again: hide them once more before the frame draws
	glow.visible = false
	if lantern_spr != null:
		lantern_spr.visible = false
	var xf: Transform2D = props.get_global_transform_with_canvas()
	var z: float = m.zoom
	var tile := float(Defs.TILE_PX)
	var dk: float = night.darkness if night != null else 1.0
	var fl := 1.0 + 0.07 * sin(t * 11.0) + 0.05 * sin(t * 17.3 + 1.0)
	_plume(t)
	# --- lights: the game's own (only where the village has come back), the revealed lamp posts, our fires
	if night != null and night.mat != null and arr0 is PackedVector4Array:
		var out := PackedVector4Array()
		out.resize(32)
		var n := 0
		var rv := _reveal(t)
		var ctr_s: Vector2 = xf * CENTRE
		var keep := n0 - (1 if n0 > 0 and m.sim.hero_down == 0 else 0)
		for i in clampi(keep, 0, 24):
			var v: Vector4 = arr0[i]
			if rv >= 0.0 and Vector2(v.x, v.y).distance_to(ctr_s) <= rv * z:
				out[n] = v
				n += 1
		for i in lamps.size():
			var gl: Sprite2D = lamp_glows[i]
			if not lamps[i][0].visible:
				gl.visible = false
			if gl.visible and n < 28:
				out[n] = Vector4(gl.position.x, gl.position.y, 2.3 * tile * z, clampf(0.72 * dk, 0.0, 1.0))
				n += 1
		if fire_spr != null and n < 31:
			var fp: Vector2 = xf * (S7_FIRE + Vector2(0, -8))
			out[n] = Vector4(fp.x, fp.y, 3.6 * tile * z * fl, clampf(0.95 * dk * fl, 0.0, 1.0))
			n += 1
		if seg == "s5" and t >= S5_GAME:
			for x in FIRE_X:
				if n >= 32:
					break
				var fp: Vector2 = xf * Vector2(x, Props.top_y(x) - Props.GROUND - 4.0)
				out[n] = Vector4(fp.x, fp.y, 2.6 * tile * z * fl, clampf(0.85 * dk * fl, 0.0, 1.0))
				n += 1
		night.mat.set_shader_parameter("lights", out)
		night.mat.set_shader_parameter("light_count", n)
	# --- fades, flash, captions
	var a := 0.0
	if seg == "s5":
		a = 0.0 if t < S5_GAME else smoothstep(S5_OUT[0], S5_OUT[1], t)
		white.color.a = 0.0
		if t >= 7.8 and t < S5_GAME:
			white.color.a = smoothstep(7.8, S5_GAME, t) * 0.85
		elif t >= S5_GAME:
			white.color.a = clampf(1.0 - (t - S5_GAME) / 0.8, 0.0, 1.0)
	elif seg == "s6":
		a = maxf(clampf(1.0 - t / 0.6, 0.0, 1.0), smoothstep(S6_OUT[0], S6_OUT[1], t))
	else:
		a = maxf(clampf(1.0 - t / 0.6, 0.0, 1.0), smoothstep(S7_OUT[0], S7_OUT[1], t))
	black.color.a = a
	RC.update_caps(caps, t)
	paint.queue_redraw()

func _plume(t: float) -> void:
	plume.items.clear()
	plume.flames.clear()
	var o: Vector2 = props.position
	var srcs: Array = []
	var tint := Color(1, 1, 1)
	var amt := 0.0
	if seg == "s5" and t >= S5_GAME:
		srcs = FIRE_X
		tint = Color(0.42, 0.38, 0.38)
		amt = 1.0
	elif seg == "s6":
		srcs = [96.0, 204.0]
		tint = Color(0.95, 0.95, 0.95)
		amt = 0.55
	elif seg == "s7" and t < S7_LAPSE[0]:
		srcs = [150.0]
		tint = Color(0.6, 0.6, 0.65)
		amt = 0.25
	for si in srcs.size():
		var x: float = srcs[si]
		var top := o + Vector2(x, Props.top_y(x) - Props.GROUND)
		var ph := Px.rand01(si, 3, 91)
		var nk := 12 if amt > 0.9 else 8
		for k in nk:
			var age := fmod(t * 0.22 + float(k) / nk + ph, 1.0)
			var rise := age * (150.0 if amt > 0.9 else 90.0)
			var dx := age * age * 60.0 + sin(t * 0.8 + k * 1.7 + ph * 6.0) * 4.0 * age
			var r := clampi(2 + int(age * (8.0 if amt > 0.9 else 5.0)), 1, 10)
			var al := (1.0 - age) * 0.75 * amt * smoothstep(0.0, 0.06, age)
			plume.items.append([(top + Vector2(dx, -rise - 2.0)).round(), r, al, tint])
		if seg == "s5" and t >= S5_GAME:
			for j in 5:
				var fx := top + Vector2(-4.0 + j * 2.0, 0.0)
				var hh := 3.0 + 3.0 * absf(sin(t * 9.0 + j * 1.3 + si))
				plume.flames.append([fx.round(), hh, P.FIRE[2] if j % 2 == 0 else P.FIRE[3]])
	plume.queue_redraw()

func _animate(t: float) -> void:
	old_spr.visible = false
	kid_spr.visible = false
	villager.visible = false
	villager.position = props.position + VILLAGER[1]
	if not set_up:
		return
	# the breach trees only grow in late in the time-lapse
	var grow := 0.0
	if seg == "s7":
		grow = smoothstep(13.0, 20.0, t)
	for s: Sprite2D in breach_trees:
		s.visible = grow > 0.02
		s.scale = Vector2(grow, grow)
	if seg == "s6":
		hatch_hole.visible = t >= S6_HATCH
		hatch_door.visible = true
		var k := smoothstep(S6_HATCH, S6_HATCH + 0.7, t)
		hatch_door.position.x = float(Props.HATCH_X) - 12.0 * k
		var door_at := Vector2(float(Props.HATCH_X) + 5.0, 0.0)
		for i in figs.size():
			var s: Sprite2D = figs[i]
			var t0: float = S6_OUT_T[i]
			var slot: Vector2 = S6_SLOTS[i]
			if t < t0:
				s.visible = false
				continue
			s.visible = true
			var u := clampf((t - t0) / 1.6, 0.0, 1.0)
			s.position = door_at.lerp(slot, smoothstep(0.0, 1.0, u)).round()
			s.self_modulate.a = clampf((t - t0) / 0.3, 0.0, 1.0)
			if u < 1.0:
				s.texture = _vil(int((t - t0) * 10.0) % 6)
				s.flip_h = slot.x < door_at.x
			else:
				s.texture = _vil(0)
				s.flip_h = slot.x > door_at.x      # then they turn and watch the hatch
	elif seg == "s7":
		for s: Sprite2D in figs:
			s.visible = t < S7_LAPSE[0]
		if fire_spr != null:
			fire_spr.visible = true

func _say(_text: String, _t: float, _span: Array, _anchor: Vector2, _bias: float) -> void:
	pass

func _sky(_t: float) -> void:
	sky_layer.visible = false

# ---------------------------------------------------------------- s5: the painted evening sky (FILM, STAND-IN card)
func _paint(c: Control) -> void:
	if seg != "s5" or now_t >= S5_GAME or skip < 0:
		return
	var t := now_t
	var W := 1920.0
	var hz := 770.0
	var cols := [Color("#1b1f45"), Color("#3a3266"), Color("#93506c"), Color("#e2804a"), Color("#f6c06a")]
	var ys := [0.0, 300.0, 540.0, 700.0, hz]
	for i in 4:
		c.draw_polygon(PackedVector2Array([Vector2(0, ys[i]), Vector2(W, ys[i]), Vector2(W, ys[i + 1]), Vector2(0, ys[i + 1])]),
			PackedColorArray([cols[i], cols[i], cols[i + 1], cols[i + 1]]))
	c.draw_circle(Vector2(1180, hz + 6), 74.0, Color("#ffd98f"))
	# far hills
	for hl in hills_s5:
		_ellipse(c, Vector2(hl[0], hz + 10.0), Vector2(hl[2], hl[1]), Color("#4a3557"))
	c.draw_rect(Rect2(0, hz, W, 40), Color("#4a3557"))
	# the burning streak, falling toward the trees
	_streak(c, t)
	# the forest edge
	c.draw_rect(Rect2(0, 800, W, 60), Color("#151a28"))
	for tr in trees_s5:
		var x: float = tr[0]
		var h: float = tr[1]
		c.draw_colored_polygon(PackedVector2Array([Vector2(x - 15, 806), Vector2(x + 15, 806), Vector2(x, 806 - h)]), Color("#151a28"))
	# the water
	c.draw_rect(Rect2(0, 856, W, 224), Color("#1d2b46"))
	var rng := RandomNumberGenerator.new()
	rng.seed = 9
	for i in 26:
		var y := 868.0 + i * 8.0
		var w := rng.randf_range(60.0, 260.0) * (1.0 - i / 30.0)
		c.draw_rect(Rect2(1180.0 - w * 0.5 + rng.randf_range(-40.0, 40.0), y, w, 3), Color(0.96, 0.7, 0.42, 0.55 - i * 0.018))
	# impact: a dome of light rises behind the trees
	if t >= 7.8:
		var k := clampf((t - 7.8) / 0.7, 0.0, 1.0)
		c.draw_circle(Vector2(1330, 806), 60.0 + 380.0 * k, Color(1.0, 0.85, 0.55, 0.85 * (1.0 - k * 0.4)))

func _streak_at(u: float) -> Vector2:
	var a := Vector2(-160, 110)
	var b := Vector2(1330, 812)
	return a.lerp(b, u) + Vector2(0, -150.0 * sin(PI * u) * (1.0 - u))

func _streak(c: Control, t: float) -> void:
	if t < 0.6 or t >= 7.8:
		return
	var u := pow(clampf((t - 0.6) / 7.2, 0.0, 1.0), 1.25)
	# smoke trail
	for j in range(90, 30, -1):
		var q := _streak_at(u - j * 0.006)
		if u - j * 0.006 < 0.0:
			continue
		var age := j / 90.0
		c.draw_circle(q + Vector2(0, -age * 18.0), 6.0 + age * 22.0, Color(0.22, 0.2, 0.26, 0.5 * (1.0 - age)))
	# fire tail
	for j in range(34, -1, -1):
		var uu := u - j * 0.005
		if uu < 0.0:
			continue
		var q := _streak_at(uu)
		var k := j / 34.0
		var col: Color = (P.FIRE[3] as Color).lerp(P.FIRE[1] as Color, k)
		col.a = 0.9 * (1.0 - k * 0.7)
		c.draw_circle(q, lerpf(15.0, 3.0, k), col)
	var hd := _streak_at(u)
	c.draw_circle(hd, 22.0, Color(1.0, 0.8, 0.45, 0.35))
	c.draw_circle(hd, 12.0, Color(1.0, 0.96, 0.82))
	c.draw_circle(hd + (hd - _streak_at(maxf(u - 0.01, 0.0))).normalized() * -6.0, 6.0, P.INK)

func _ellipse(c: Control, ctr: Vector2, r: Vector2, col: Color) -> void:
	var pts := PackedVector2Array()
	for i in 32:
		var a := TAU * i / 32.0
		pts.append(ctr + Vector2(cos(a) * r.x, sin(a) * r.y))
	c.draw_colored_polygon(pts, col)
