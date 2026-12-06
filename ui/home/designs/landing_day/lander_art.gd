extends RefCounted
## Landing Day art, drawn in code with the game's palette and Px toolkit (same rules as game/art:
## 1 px INK silhouettes, top-left light, 3-4 tone cel ramps, SHADOW for ground shadows, fx un-inked).
## Everything goes into one ArtSet (own atlas, no mipmaps), looked up by name:
##   lander            the landing craft, 3/4 view, hatch closed; origin = foot point (between the feet)
##   lander.shadow     its ground shadow (one flat SHADOW tone), same origin
##   hatch/0..9        the door-ramp opening (door panel folds down into a telescoping plank ramp)
##   flame/<L>/<f>     thruster jet L px long (L = FLAME_STEP..FLAME_MAX), flicker frame f; origin top centre
##   puff/<r>          dust puff radius r (2..7); origin centre
##   crate, barrel, sack (+ .shadow)   supply drops; origin = foot point
##   blade/<h>/<lean>/<v>  grass blade h px tall, lean -3..3 (3 = flat), colour variant v
##   flat              the flattened-grass ring left by the thrusters; origin centre
##   glow              warm thruster light pool on the ground; origin centre
##   cloud/<n>         drifting cloud shadow; origin centre
##   stretch/<who>/<i> colonist / hero stretching (arms overhead), built with the game's own person recipe

const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")
const ArtSet = preload("res://game/art/art_set.gd")
const Characters = preload("res://game/art/recipes/characters.gd")

const LANDER_W := 132
const LANDER_H := 112
const LANDER_ORIGIN := Vector2i(66, 90)
const POD_DX := 44                  # engine pods at origin.x +- POD_DX
const NOZZLE_Y := -16               # nozzle exit, relative to the foot point
const POD_GROUND_Y := -6            # where a pod's jet meets the ground when landed (3/4 depth)
const ANTENNA := Vector2i(29, -87)  # blinking tip, relative to the foot point
const HATCH_FRAMES := 10
const FLAME_STEP := 3
const FLAME_MAX := 42
const FLAME_FLICKER := 3
const STRETCH_FRAMES := 4

static var _cached = null

static func get_set():
	if _cached == null:
		_cached = build()
	return _cached

static func build():
	var s = ArtSet.new()
	var t0 := Time.get_ticks_usec()
	s.add("lander", _lander(), LANDER_ORIGIN)
	s.ms["lander"] = (Time.get_ticks_usec() - t0) / 1000.0
	s.add("lander.shadow", _lander_shadow(), LANDER_ORIGIN)
	s.ms["shadow"] = (Time.get_ticks_usec() - t0) / 1000.0
	for i in HATCH_FRAMES:
		s.add("hatch/%d" % i, _hatch(i / float(HATCH_FRAMES - 1)), Vector2i(14, 38))
	for L in range(FLAME_STEP, FLAME_MAX + 1, FLAME_STEP):
		for f in FLAME_FLICKER:
			s.add("flame/%d/%d" % [L, f], _flame(L, f), Vector2i(6, 0))
	for r in range(2, 10):
		var w := r * 2 + 4
		s.add("puff/%d" % r, _puff(r), Vector2i(w / 2, w / 2))
	s.ms["fx"] = (Time.get_ticks_usec() - t0) / 1000.0
	s.add("crate", _crate(), Vector2i(8, 15))
	s.add("barrel", _barrel(), Vector2i(7, 17))
	s.add("sack", _sack(), Vector2i(7, 12))
	for h in [4, 5, 6]:
		for lean in range(-3, 4):
			for v in 2:
				s.add("blade/%d/%d/%d" % [h, lean, v], _blade(h, lean, v), Vector2i(7, 9))
	s.ms["blades"] = (Time.get_ticks_usec() - t0) / 1000.0
	s.add("flat", _flat(), Vector2i(72, 30))
	s.add("glow", _glow(), Vector2i(60, 22))
	for n in 3:
		var c := _cloud(n)
		s.add("cloud/%d" % n, c, Vector2i(c.get_width() / 2, c.get_height() / 2))
	s.ms["clouds"] = (Time.get_ticks_usec() - t0) / 1000.0
	_stretch(s, "colonist")
	_stretch(s, "hero")
	s.ms["stretch"] = (Time.get_ticks_usec() - t0) / 1000.0
	s.pack(false)
	s.ms["total"] = (Time.get_ticks_usec() - t0) / 1000.0
	return s

# --- The landing craft --------------------------------------------------------------------------

## Px.outline on just the used part of a full-size layer (a whole-layer pass costs ~6x more).
static func _ink(L: Image) -> void:
	var r := L.get_used_rect().grow(1).intersection(Rect2i(Vector2i.ZERO, L.get_size()))
	if r.size.x <= 0:
		return
	var sub := L.get_region(r)
	Px.outline(sub, P.INK)
	L.blit_rect(sub, Rect2i(Vector2i.ZERO, r.size), r.position)


static func _lander() -> Image:
	var im := Px.img(LANDER_W, LANDER_H)
	var cx := 66
	# Back legs (behind everything): short struts under the hull to small pads.
	var L := Px.img(LANDER_W, LANDER_H)
	for sx: int in [-1, 1]:
		Px.line(L, cx + sx * 24, 66, cx + sx * 28, 79, P.METAL[1], 2)
		Px.ellipse(L, cx + sx * 28 + 0.5, 79.5, 4.0, 1.6, P.METAL[2])
	_ink(L)
	Characters._layer_on(im, L)
	# Hull: top deck (chamfered) + front face.
	L = Px.img(LANDER_W, LANDER_H)
	Px.poly(L, PackedVector2Array([Vector2(cx - 27, 14), Vector2(cx + 27, 14), Vector2(cx + 36, 23),
		Vector2(cx + 36, 72), Vector2(cx - 36, 72), Vector2(cx - 36, 23)]), P.METAL[3])
	# face (below the deck rim) darker, its bottom rows darker still
	Px.rect(L, cx - 36, 48, 72, 24, P.METAL[2])
	Px.rect(L, cx - 36, 67, 72, 5, P.METAL[1])
	for x in range(cx - 36, cx + 36):          # chamfer the face's bottom corners
		for y in range(66, 72):
			var dx := mini(x - (cx - 36), cx + 35 - x)
			if dx < y - 66:
				L.set_pixel(x, y, Color(0, 0, 0, 0))
	Px.rect(L, cx - 35, 47, 70, 1, P.METAL[4])  # deck rim catching the light
	Px.rect(L, cx - 35, 48, 70, 1, P.METAL[1])  # crease under the rim
	# colony stripe across the face
	Px.rect(L, cx - 36, 52, 72, 1, P.CLOTH_TEAL[3])
	Px.rect(L, cx - 36, 53, 72, 2, P.CLOTH_TEAL[2])
	Px.rect(L, cx - 36, 55, 72, 1, P.CLOTH_TEAL[1])
	# portholes either side of the hatch
	for sx: int in [-1, 1]:
		for k: int in 2:
			var px := cx + sx * (18 + k * 9)
			Px.ellipse(L, px + 0.5, 61.5, 3.0, 2.5, P.METAL[0])
			Px.ellipse(L, px + 0.5, 61.5, 2.0, 1.6, P.WATER[2])
			L.set_pixel(px - 1, 60, P.WATER[4])
	# deck panel seams + rivets
	Px.rect(L, cx - 20, 16, 1, 30, P.METAL[2])
	Px.rect(L, cx + 19, 16, 1, 30, P.METAL[2])
	Px.rect(L, cx - 35, 31, 15, 1, P.METAL[2])
	Px.rect(L, cx + 20, 31, 15, 1, P.METAL[2])
	for p in [Vector2i(cx - 31, 25), Vector2i(cx - 31, 42), Vector2i(cx + 30, 25), Vector2i(cx + 30, 42),
			Vector2i(cx - 24, 18), Vector2i(cx + 23, 18)]:
		L.set_pixel(p.x, p.y, P.METAL[4]); L.set_pixel(p.x + 1, p.y + 1, P.METAL[1])
	Px.edge_light(L, P.METAL[4], Color(0, 0, 0, 0))
	_ink(L)
	Characters._layer_on(im, L)
	# Hatch frame on the face (the door itself is drawn by hatch/N, closed = frame 0).
	Px.rect(im, cx - 11, 53, 22, 19, P.INK)
	Px.rect(im, cx - 10, 54, 20, 18, P.METAL[1])
	# Cockpit canopy, front-centre of the deck.
	Px.ellipse(im, cx + 0.5, 37.5, 16.0, 9.5, P.INK)
	Px.ellipse(im, cx + 0.5, 37.5, 15.0, 8.5, P.METAL[1])
	Px.shaded_ellipse(im, cx + 0.5, 37.0, 13.0, 7.0, P.WATER, 1, 4, false, 0.5)
	Px.rect(im, cx - 7, 33, 4, 1, P.WHITE)
	Px.rect(im, cx - 8, 34, 1, 2, P.WHITE)
	Px.rect(im, cx + 7, 40, 2, 1, P.WATER[4])
	# Lashed cargo on the back of the deck: two plank crates and a canvas bundle with rope.
	for c in [Vector2i(cx - 30, 15), Vector2i(cx - 19, 18)]:
		var cr := _deck_crate()
		Px.paste(im, cr, c.x, c.y)
	var tarp := Px.img(24, 16)
	Px.shaded_ellipse(tarp, 12.0, 8.0, 10.0, 6.0, P.CANVAS, 0, 3, false, 0.6)
	Px.rect(tarp, 7, 2, 1, 12, P.ROPE[0]); Px.rect(tarp, 15, 2, 1, 12, P.ROPE[0])
	Px.rect(tarp, 8, 3, 1, 10, P.ROPE[2]); Px.rect(tarp, 16, 3, 1, 10, P.ROPE[2])
	Px.outline(tarp, P.INK)
	Px.paste(im, tarp, cx + 9, 14)
	# Antenna mast at the back right (tip light is drawn live, blinking).
	var ax := cx + ANTENNA.x
	Px.rect(im, ax, 5, 1, 13, P.METAL[2])
	Px.rect(im, ax - 2, 9, 5, 1, P.METAL[3])
	Px.rect(im, ax - 1, 3, 3, 2, P.METAL[0])
	# Engine pods (in front of the hull's sides) with nozzles.
	for sx: int in [-1, 1]:
		var pod := _pod(cx + sx * POD_DX)
		Characters._layer_on(im, pod)
	# Front legs: strut + piston down to a broad foot pad.
	for sx: int in [-1, 1]:
		L = Px.img(LANDER_W, LANDER_H)
		var top := Vector2i(cx + sx * 52, 56)
		var foot := Vector2i(cx + sx * 58, 86)
		Px.line(L, top.x, top.y, foot.x, foot.y - 1, P.METAL[2], 2)
		Px.line(L, top.x - sx * 3, top.y + 8, foot.x - sx * 2, foot.y - 7, P.METAL[1], 1)
		Px.rect(L, foot.x - 2, foot.y - 9, 3, 3, P.BRASS[2])           # knee joint
		L.set_pixel(foot.x - 2, foot.y - 9, P.BRASS[4])
		Px.ellipse(L, foot.x + 0.5, foot.y + 0.5, 5.0, 2.0, P.METAL[2])
		Px.rect(L, foot.x - 3, foot.y - 1, 6, 1, P.METAL[3])
		_ink(L)
		Characters._layer_on(im, L)
	return im

## One engine pod centred at x: cylinder lit from the left, brass and teal bands, a dark nozzle bell.
static func _pod(px: int) -> Image:
	var L := Px.img(LANDER_W, LANDER_H)
	var r := 10.5
	for x in range(px - 11, px + 11):
		var dx := (x + 0.5 - px) / r
		if absf(dx) > 1.0:
			continue
		var arc := sqrt(1.0 - dx * dx)
		var tone := 3 if dx < -0.35 else (2 if dx < 0.45 else 1)
		var y_top := int(30.0 - 5.0 * arc)
		var y_bot := int(63.0 + 4.0 * arc)
		Px.rect(L, x, y_top, 1, y_bot - y_top, P.METAL[tone])
		var by := int(41.0 + 3.0 * arc)
		L.set_pixel(x, by, P.BRASS[3 if dx < 0.3 else 2])
		L.set_pixel(x, by + 1, P.BRASS[2 if dx < 0.3 else 1])
		var ty := int(50.0 + 3.0 * arc)
		L.set_pixel(x, ty, P.CLOTH_TEAL[3 if dx < -0.35 else 2])
		L.set_pixel(x, ty + 1, P.CLOTH_TEAL[1])
	# top cap with an intake ring
	Px.ellipse(L, px + 0.5, 30.0, r, 5.0, P.METAL[3])
	Px.ellipse(L, px - 1.5, 29.0, 6.0, 2.5, P.METAL[4])
	Px.ellipse(L, px + 0.5, 30.5, 5.0, 2.4, P.METAL[1])
	Px.ellipse(L, px + 0.5, 31.0, 3.5, 1.5, P.INK_SOFT)
	# nozzle bell
	for y in range(66, 75):
		var hw := 5.0 + (y - 66) * 0.45
		Px.rect(L, int(px - hw), y, int(hw * 2.0) + 1, 1, P.METAL[0])
		L.set_pixel(int(px - hw), y, P.METAL[1])
	Px.ellipse(L, px + 0.5, 74.5, 8.0, 2.2, P.INK_SOFT)
	_ink(L)
	return L

static func _deck_crate() -> Image:
	var im := Px.img(13, 12)
	Px.rect(im, 1, 1, 11, 4, P.PLANK[3])
	Px.rect(im, 1, 5, 11, 6, P.PLANK[2])
	Px.rect(im, 1, 8, 11, 1, P.PLANK[1])
	Px.rect(im, 6, 1, 1, 4, P.PLANK[2])
	Px.rect(im, 1, 5, 1, 6, P.METAL[2]); Px.rect(im, 11, 5, 1, 6, P.METAL[1])
	Px.outline(im, P.INK)
	return im

static func _lander_shadow() -> Image:
	var m := Px.img(LANDER_W, LANDER_H)
	var cx := 66.0
	Px.ellipse(m, cx, 80.0, 43.0, 11.0, Color.WHITE)
	for sx: float in [-1.0, 1.0]:
		Px.ellipse(m, cx + sx * POD_DX, 81.0, 12.0, 5.0, Color.WHITE)
		Px.ellipse(m, cx + sx * 58.0, 87.0, 5.5, 2.2, Color.WHITE)
		Px.line(m, int(cx + sx * 50.0), 83, int(cx + sx * 57.0), 87, Color.WHITE, 2)
	var out := Px.img(LANDER_W, LANDER_H)
	for y in LANDER_H:
		for x in LANDER_W:
			if m.get_pixel(x, y).a > 0.5:
				out.set_pixel(x, y, P.SHADOW)
	return out

## Door-ramp at opening progress p (0 closed .. 1 down on the grass). Image covers the hatch area:
## local (0, 0) = lander px (52, 52); origin (14, 38) = the lander foot point.
static func _hatch(p: float) -> Image:
	var im := Px.img(28, 60)
	var ox := 52
	var oy := 52
	var cx := 66 - ox
	var hinge := 72 - oy                     # door bottom edge = ramp hinge
	var door_h := 18
	var fold := clampf(p / 0.45, 0.0, 1.0)   # door panel folding down
	var ext := clampf((p - 0.4) / 0.6, 0.0, 1.0)  # ramp telescoping to the grass
	# interior (warm light) wherever the door has left the frame
	var shown := int(round(door_h * (1.0 - fold)))
	for y in range(hinge - door_h, hinge):
		var k := float(y - (hinge - door_h)) / door_h
		var c: Color = P.INK_SOFT if k < 0.25 else (P.WOOD[1] if k < 0.5 else (P.BRASS[1] if k < 0.8 else P.BRASS[2]))
		Px.rect(im, cx - 9, y, 18, 1, c)
	if fold > 0.05:
		Px.rect(im, cx - 9, hinge - door_h, 18, 1, P.INK)      # lintel shadow
		Px.rect(im, cx - 3, hinge - door_h + 3, 6, 2, P.BRASS[3])   # a lamp inside
		Px.rect(im, cx - 2, hinge - door_h + 3, 4, 1, P.WHITE)
	# the door panel still standing (shrinks towards the hinge as it folds)
	if shown > 0:
		var top := hinge - shown
		Px.rect(im, cx - 9, top, 18, shown, P.METAL[2])
		Px.rect(im, cx - 9, top, 18, 1, P.METAL[3])
		Px.rect(im, cx - 9, top, 1, shown, P.METAL[3])
		if shown > 6:
			Px.rect(im, cx - 4, top + 2, 8, 2, P.WATER[1])       # window slit
			Px.rect(im, cx - 4, top + 2, 3, 1, P.WATER[3])
		for y in range(maxi(top, hinge - 4), hinge):           # hazard chevrons at the foot
			for x in range(cx - 9, cx + 9):
				if posmod(x + y, 4) < 2:
					im.set_pixel(x, y, P.BRASS[2])
				else:
					im.set_pixel(x, y, P.INK_SOFT)
	# the ramp: plank deck with metal rails, widening towards the viewer
	var length := int(round(fold * 4.0 + ext * 31.0))
	if length > 0:
		var R := Px.img(28, 60)
		for i in length:
			var y := hinge + i
			var hw := 9.0 + 3.0 * float(i) / 35.0
			var x0 := int(round(cx - hw))
			var x1 := int(round(cx + hw))
			var band := posmod(i, 4)
			var c: Color = P.PLANK[3] if band == 0 else (P.PLANK[2] if band < 3 else P.PLANK[1])
			if i < 6:
				c = c.lerp(P.BRASS[3], 0.35 * (1.0 - i / 6.0))        # lamplight spilling out
			Px.rect(R, x0 + 1, y, x1 - x0 - 1, 1, c)
			R.set_pixel(x0, y, P.METAL[3])
			R.set_pixel(x1, y, P.METAL[1])
		Px.outline(R, P.INK)
		Characters._layer_on(im, R)
	return im

# --- Effects ----------------------------------------------------------------------------------------

## Thruster jet, L px long, un-inked (fx): white-yellow core, orange body, red tip, ragged edges.
static func _flame(L: int, f: int) -> Image:
	var im := Px.img(13, L + 1)
	for y in L:
		var v := float(y) / L
		var hw := 4.6 * (1.0 - pow(v, 1.4)) + 0.6
		hw += (Px.rand01(y, f, 91) - 0.5) * 1.4 * v
		for x in 13:
			var dx := absf(x + 0.5 - 6.5)
			if dx > hw:
				continue
			var c: Color = P.FIRE[2]
			if dx < hw * 0.4 and v < 0.7:
				c = P.FIRE[4]
			elif dx < hw * 0.75 and v < 0.85:
				c = P.FIRE[3]
			elif v > 0.8:
				c = P.FIRE[1]
			im.set_pixel(x, y, c)
	return im

static func _puff(r: int) -> Image:
	var w := r * 2 + 4
	var im := Px.img(w, w)
	Px.shaded_ellipse(im, w / 2.0, w / 2.0, r, r * 0.85, P.CLOTH_CREAM, 1, 3, false, 0.6)
	Px.outline(im, Color(P.CLOTH_CREAM[0], 0.9))
	return im

## Ground shadow for a dropped item (origin = centre).
static func _item_shadow(rx: float, ry: float) -> Image:
	var w := int(rx * 2.0) + 2
	var h := int(ry * 2.0) + 2
	var im := Px.img(w, h)
	Px.ellipse(im, w / 2.0, h / 2.0, rx, ry, P.SHADOW)
	return im

static func _crate() -> Image:
	var im := Px.img(17, 17)
	Px.rect(im, 1, 2, 15, 5, P.PLANK[3])
	Px.rect(im, 8, 2, 1, 5, P.PLANK[2])
	Px.rect(im, 1, 7, 15, 8, P.PLANK[2])
	Px.rect(im, 1, 7, 15, 1, P.PLANK[1])
	Px.rect(im, 1, 10, 15, 1, P.PLANK[1])
	Px.rect(im, 1, 13, 15, 1, P.PLANK[1])
	Px.rect(im, 1, 7, 2, 8, P.METAL[3]); Px.rect(im, 14, 7, 2, 8, P.METAL[1])
	Px.rect(im, 1, 2, 2, 5, P.METAL[4]); Px.rect(im, 14, 2, 2, 5, P.METAL[2])
	im.set_pixel(2, 9, P.METAL[4]); im.set_pixel(14, 9, P.METAL[3])
	Px.rect(im, 7, 11, 3, 2, P.CLOTH_TEAL[2]); im.set_pixel(7, 11, P.CLOTH_TEAL[3])
	Px.outline(im, P.INK)
	return im

static func _barrel() -> Image:
	var im := Px.img(15, 19)
	var cx := 7.5
	for x in range(2, 13):
		var dx := (x + 0.5 - cx) / 5.5
		if absf(dx) > 1.0:
			continue
		var arc := sqrt(1.0 - dx * dx)
		var tone := 3 if dx < -0.3 else (2 if dx < 0.5 else 1)
		Px.rect(im, x, int(4.0 - 2.0 * arc), 1, int(13.0 + 3.0 * arc) - int(4.0 - 2.0 * arc), P.METAL[tone])
		im.set_pixel(x, int(9.0 + 2.0 * arc), P.CLOTH_TEAL[2 if dx < 0.4 else 1])
		im.set_pixel(x, int(10.0 + 2.0 * arc), P.CLOTH_TEAL[1])
	Px.ellipse(im, cx, 3.5, 5.5, 2.2, P.METAL[4])
	Px.ellipse(im, cx, 3.5, 3.0, 1.1, P.METAL[2])
	Px.rect(im, 6, 2, 3, 1, P.BRASS[3])
	Px.outline(im, P.INK)
	return im

static func _sack() -> Image:
	var im := Px.img(15, 14)
	Px.shaded_ellipse(im, 7.5, 8.0, 6.0, 5.0, P.CANVAS, 0, 3, false, 0.5)
	Px.ellipse(im, 7.5, 3.0, 2.5, 2.0, P.CANVAS[2])
	Px.rect(im, 5, 4, 5, 1, P.ROPE[1])
	im.set_pixel(5, 4, P.ROPE[2])
	Px.outline(im, P.INK)
	return im

## A grass blade, h px tall, leaning `lean` steps (-3..3; |3| = pressed flat by the thrust).
## Flattened blades show their paler underside. No ink (it's ground texture, not an object).
static func _blade(h: int, lean: int, v: int) -> Image:
	var im := Px.img(15, 10)
	var bx := 7.0
	var by := 9.0
	var a_max := deg_to_rad(28.0 * lean)
	var pos := Vector2(bx, by)
	var cols: Array = [P.GRASS[1], P.GRASS[2], P.GRASS[3] if v == 0 else P.GRASS[2], P.GRASS[4] if v == 0 else P.GRASS[3]]
	if absi(lean) == 3:
		cols = [P.GRASS[2], P.GRASS[3], P.GRASS[4], P.GRASS[4]]
	for j in h:
		var u := float(j) / maxf(h - 1, 1)
		var a := a_max * pow(u, 0.7)
		var c: Color = cols[mini(int(u * 3.99), 3)]
		Px.put(im, int(pos.x), int(pos.y), c)
		if j < h / 2:
			Px.put(im, int(pos.x) + 1, int(pos.y), P.GRASS[1] if v == 0 else P.GRASS[0])
		pos += Vector2(sin(a), -cos(a))
	return im

## The ring of grass the thrusters pressed flat: pale streaks radiating from the centre.
static func _flat() -> Image:
	var w := 144
	var h := 60
	var cx := 72.0
	var cy := 30.0
	var im := Px.img(w, h)
	for y in h:
		for x in w:
			var dx := (x + 0.5 - cx) / 66.0
			var dy := (y + 0.5 - cy) / 26.0
			var d := sqrt(dx * dx + dy * dy)
			var ang := atan2(dy, dx)
			var edge := 0.86 + 0.14 * Px.noise(ang * 9.0, 0.0, 77, 1.0)
			if d > edge or d < 0.18:
				continue
			var spoke := Px.hash3(int(floor((ang + PI) * 26.0)), 3, 9) % 100
			var fade := 1.0 - smoothstep(edge - 0.25, edge, d)
			var c: Color
			if spoke < 30:
				c = Color(P.GRASS[4], 0.55 * fade)
			elif spoke < 70:
				c = Color(P.GRASS[3], 0.4 * fade)
			else:
				c = Color(P.GRASS[3], 0.18 * fade)
			if c.a > 0.04:
				im.set_pixel(x, y, c)
	return im

## Banded (pixel-art) warm light pool: three stepped rings, no smooth gradient.
static func _glow() -> Image:
	var w := 120
	var h := 44
	var im := Px.img(w, h)
	for k in 3:
		var s := 1.0 - k * 0.3
		Px.ellipse(im, w / 2.0, h / 2.0, 58.0 * s, 21.0 * s, Color(P.GLOW, 0.22 + k * 0.16))
	return im

static func _cloud(n: int) -> Image:
	var r := Px.rng(4411, n)
	var w := 170
	var h := 70
	var m := Px.img(w, h)
	for i in 7:
		var x := r.randf_range(30.0, w - 30.0)
		var y := r.randf_range(24.0, h - 24.0)
		Px.ellipse(m, x, y, r.randf_range(16.0, 30.0), r.randf_range(9.0, 16.0), Color.WHITE)
	var out := Px.img(w, h)
	var c := Color(P.SHADOW, P.SHADOW.a * 0.55)
	for y in h:
		for x in w:
			if m.get_pixel(x, y).a > 0.5:
				out.set_pixel(x, y, c)
	return out

## Stretch frames with the game's own person recipe (same head, cloth, ink rules as the in-game
## colonists): 0 arms rising, 1 hands at the head, 2 arms overhead on tiptoe (eyes shut), 3 a lean.
static func _stretch(s, who: String) -> void:
	var heads := {"open": Characters._head_hero(false) if who == "hero" else Characters._head_colonist(false),
		"blink": Characters._head_hero(true) if who == "hero" else Characters._head_colonist(true)}
	var poses := [
		{"fh": Vector2(6, -5), "bh": Vector2(-7, -5)},
		{"fh": Vector2(5, -13), "fe": Vector2(8, -6), "bh": Vector2(-6, -13), "be": Vector2(-9, -6), "hb": -1},
		{"fh": Vector2(3, -20), "fe": Vector2(6, -11), "bh": Vector2(-4, -20), "be": Vector2(-7, -11),
			"by": -1, "hb": -2, "fl": [0, 1], "bl": [0, 1], "blink": true},
		{"fh": Vector2(5, -19), "fe": Vector2(7, -10), "bh": Vector2(-2, -20), "be": Vector2(-6, -11),
			"by": -1, "hb": -2, "lean": 1, "fl": [0, 1], "bl": [0, 1], "blink": true},
	]
	for i in poses.size():
		s.add("stretch/%s/%d" % [who, i], Characters._person(who, heads, poses[i]), Characters.ORIGIN)
