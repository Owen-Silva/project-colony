extends RefCounted
## v0.2.3 transport art (lane v023-art-tr): the port buildings. Where things sit comes from
## game/art/transport_building_art.gd (TBA.layout), so the game hangs flags, glows and lamp lights on the same
## pixels this file draws. Same house style as buildings.gd: chunky parts each outlined in INK (B._stamp), a
## final 1 px INK silhouette, light from the top-left, 3-4 tones per material.
##   dock      wooden plank quay along the water + a finger pier on pilings (away from the berth), a plank shed
##             with a lit window, crates, barrels, iron bollards, a wooden lantern post, a bare flag pole
##   harbour   stone quay with coping over a masonry wall, flagstone yard, crane rails and an iron lattice
##             crane (red cab, stone counterweight, a crate on the hook), a stone + plank warehouse under red
##             tiles, bollards, two iron lamps, a flag pole
##   airport   (clean and bright) light concrete apron with a yellow lead-in line + stop bar where the plane
##             parks, a white terminal with a blue glass band, a white control tower with a glass cab and a red
##             cap + beacon, a red/white windsock, a floodlight, a flag pole; runway pieces (52 x 32) with edge
##             lights, centre dashes, piano keys at the north end and a hold bar at the south end
## Each port: building/<name> (props, y-sorted), .shadow (the ground: deck / paving / apron + prop shadows,
## drawn under everything), .glow (night only: lit panes, lanterns, taxi lights; over the grade, see
## game/night_overlay.gd). All cropped to their used rect.

const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")
const B = preload("res://game/art/recipes/buildings.gd")
const TBA = preload("res://game/art/transport_building_art.gd")

## Clean bright modern ramp (as vessel_art.gd PAX) and window glass.
const PAX := [Color("#6f7893"), Color("#a3acc2"), Color("#d6dde8"), Color("#f4f6f6"), Color("#fff8ea")]
const GLASS := Color("#2b4a6e")
const GLASS_HI := Color("#5c86b0")
const TAXI_BLUE := Color("#7fd0ff")
const BEACON_RED := Color("#ff5a4a")
const GREEN_LIGHT := Color("#8dffa6")

## Window glass inside a prop image (prop px): turned into warm lit panes in the .glow image.
const PANES := {
	"shed": [Rect2i(8, 21, 5, 4), Rect2i(30, 33, 5, 5)],
	"warehouse": [Rect2i(9, 30, 6, 5), Rect2i(51, 30, 5, 5), Rect2i(9, 52, 6, 5), Rect2i(52, 52, 4, 5)],
	"terminal": [Rect2i(5, 14, 26, 10), Rect2i(13, 31, 10, 10), Rect2i(5, 31, 6, 6), Rect2i(25, 31, 6, 6)],
	"tower": [Rect2i(5, 11, 16, 9)],
}
## Ground shadow depth (px above the foot) per prop; thin props get a small foot blot instead.
const SHADOW_DEPTH := {"shed": 11, "warehouse": 16, "crane": 9, "crates": 6, "barrels": 5, "terminal": 11, "tower": 7}

static func build(s, seed: int) -> void:
	var props := _props(seed)
	for kind in ["dock", "harbour"]:
		for sd in 4:
			_port(s, seed, props, kind, sd)
	_port(s, seed, props, "airport", 1)
	var names := ["building/airport.rw_n", "building/airport.rw", "building/airport.rw_s"]
	for i in 3:
		var pr := _runway(i, seed)
		s.add(names[i], pr[0], Vector2i(26, 0))
		s.add(names[i] + ".glow", pr[1], Vector2i(26, 0))

# --- One port variant -------------------------------------------------------------------------------

static func _port(s, seed: int, props: Dictionary, kind: String, sd: int) -> void:
	var lay := TBA.layout(kind, sd)
	var key := TBA.key_for(kind, sd)
	var c: Vector2i = lay.canvas
	var o: Vector2i = lay.origin
	var ground: Image
	match kind:
		"dock":
			ground = _dock_ground(lay, seed, sd)
		"harbour":
			ground = _harbour_ground(lay, seed, sd)
		_:
			ground = _airport_ground(lay)
	var top := Px.img(c.x, c.y)
	var glow := Px.img(c.x, c.y)
	var shl := Px.img(c.x, c.y)
	var order: Array = (lay.props as Array).duplicate()
	order.sort_custom(func(a, b): return (a[1] as Vector2i).y < (b[1] as Vector2i).y)
	var shc := Color(P.SHADOW.r, P.SHADOW.g, P.SHADOW.b, P.SHADOW.a * 0.8)
	for pr: Array in order:
		var name: String = pr[0]
		var pi: Array = props[_prop_key(pr)]
		var im: Image = pi[0]
		var an: Vector2i = pi[1]
		var foot: Vector2i = pr[1]
		var at := foot - an
		Px.paste(top, im, at.x, at.y)
		if SHADOW_DEPTH.has(name):
			var u := im.get_used_rect()
			var dp: int = SHADOW_DEPTH[name]
			B._rrect(shl, at.x + u.position.x + 3, foot.y - dp, u.size.x - 2, dp + 4, 4.0, shc)
		else:
			B._rrect(shl, foot.x - 1, foot.y - 1, 7, 4, 2.0, shc)
		if PANES.has(name):
			for pane: Rect2i in PANES[name]:
				_pane_glow(glow, im, pane, at)
		if TBA.LAMP_HEAD.has(name):
			_lamp_glow(glow, foot + (TBA.LAMP_HEAD[name] as Vector2i), name == "flood")
	B._outline(top, P.INK)
	ground.blend_rect(shl, Rect2i(Vector2i.ZERO, c), Vector2i.ZERO)
	if kind == "airport":
		_apron_lights(glow, lay, top)
		var bc := Px.img(c.x, c.y)
		var tf := TBA.prop_foot(lay, "tower")
		var bp := tf + TBA.BEACON
		Px.ellipse(bc, bp.x, bp.y, 6.0, 5.0, Color(BEACON_RED, 0.16))
		Px.ellipse(bc, bp.x, bp.y, 3.5, 3.0, Color(BEACON_RED, 0.30))
		Px.rect(bc, bp.x - 1, bp.y - 1, 2, 2, BEACON_RED)
		Px.put(bc, bp.x - 1, bp.y - 1, P.WHITE)
		_crop_add(s, key + ".beacon", bc, o)
	_crop_add(s, key, top, o)
	_crop_add(s, key + ".shadow", ground, o)
	_crop_add(s, key + ".glow", glow, o)

static func _prop_key(pr: Array) -> String:
	match String(pr[0]):
		"crane":
			return "crane%d" % int(pr[2])
		"flag":
			return "flag%d" % int(pr[2])
	return pr[0]

## Crop to the used rect; the origin moves with it (its x kept >= 0: ArtSet reads x < 0 as "bottom centre").
static func _crop_add(s, name: String, im: Image, o: Vector2i) -> void:
	var u := im.get_used_rect()
	if u.size.x <= 0 or u.size.y <= 0:
		u = Rect2i(o.x, o.y, 1, 1)
	if o.x < u.position.x:
		u = u.merge(Rect2i(o.x, u.position.y, 1, 1))
	s.add(name, im.get_region(u), o - u.position)

# --- Night glows ------------------------------------------------------------------------------------

## Lit panes: the glass pixels of `pane` (prop px) as warm light, a soft halo around them.
static func _pane_glow(g: Image, im: Image, pane: Rect2i, at: Vector2i) -> void:
	var cx := at.x + pane.position.x + pane.size.x / 2.0
	var cy := at.y + pane.position.y + pane.size.y / 2.0
	Px.ellipse(g, cx, cy, pane.size.x / 2.0 + 3.0, pane.size.y / 2.0 + 2.5, Color(P.GLOW, 0.20))
	for y in range(pane.position.y, pane.end.y):
		for x in range(pane.position.x, pane.end.x):
			var c := im.get_pixel(x, y)
			if c.a < 0.5:
				continue
			var out := Color(0, 0, 0, 0)
			if c.is_equal_approx(P.FIRE[2]) or c.is_equal_approx(GLASS):
				out = P.FIRE[3]
			elif c.is_equal_approx(P.FIRE[3]) or c.is_equal_approx(GLASS_HI):
				out = P.FIRE[4]
			elif c.is_equal_approx(P.FIRE[4]):
				out = P.WHITE
			if out.a > 0.0:
				g.set_pixel(at.x + x, at.y + y, out)

## A lantern (or a floodlight lens) at `c`: bright core and a warm halo.
static func _lamp_glow(g: Image, c: Vector2i, flood: bool) -> void:
	if flood:
		Px.ellipse(g, c.x + 0.5, c.y + 6.0, 9.0, 6.0, Color(1.0, 0.96, 0.82, 0.16))
		Px.ellipse(g, c.x + 0.5, c.y + 3.0, 6.0, 3.0, Color(1.0, 0.96, 0.82, 0.30))
		Px.rect(g, c.x - 4, c.y, 9, 2, P.WHITE)
		return
	# halos stay under half alpha together: only the lantern glass itself reads as lit
	Px.ellipse(g, c.x + 0.5, c.y + 0.5, 7.0, 6.0, Color(P.GLOW, 0.16))
	Px.ellipse(g, c.x + 0.5, c.y + 0.5, 4.0, 3.5, Color(P.GLOW, 0.30))
	Px.rect(g, c.x - 2, c.y - 2, 5, 5, P.FIRE[3])
	Px.rect(g, c.x - 1, c.y - 1, 3, 3, P.FIRE[4])
	Px.put(g, c.x, c.y, P.WHITE)

## Blue taxi lights along both sides of the apron (on their _airport_ground lens; none under a prop).
static func _apron_lights(g: Image, lay: Dictionary, top: Image) -> void:
	for p: Vector2i in _apron_light_pts(lay.frame):
		var x := p.x
		var y := p.y
		if top.get_pixel(x, y).a > 0.0 or top.get_pixel(x, y - 1).a > 0.0:
			continue
		Px.ellipse(g, x + 0.5, y + 0.5, 2.5, 2.0, Color(TAXI_BLUE, 0.35))
		Px.put(g, x, y, TAXI_BLUE)
		Px.put(g, x, y - 1, Color(1, 1, 1, 0.8))

# --- Grounds (the .shadow images) -------------------------------------------------------------------

static func _dock_ground(lay: Dictionary, seed: int, sd: int) -> Image:
	var c: Vector2i = lay.canvas
	var f: Rect2i = lay.frame
	var L: int = lay.L
	var D: int = lay.D
	var ns := sd < 2
	var r := Px.rng(seed, 410 + sd)
	var g := Px.img(c.x, c.y)
	var quay := TBA.lrect(sd, f, 0, -5, L, 19)
	var pier := TBA.lrect(sd, f, 7, -24, 14, 20)
	for d: Rect2i in [quay, pier]:
		B._rrect(g, d.position.x + 3, d.position.y + 3, d.size.x, d.size.y, 2.0, P.SHADOW)
	var yard := TBA.lrect(sd, f, 3, 15, L - 6, D - 19)
	B._dirt_pad(g, yard.position.x, yard.position.y, yard.size.x, yard.size.y, seed + 31 * sd)
	var under := B._lay(g)
	var faces: Array = []
	if sd == 1:
		faces.append(quay)
	if sd != 0:
		faces.append(pier)
	for d: Rect2i in faces:
		_deck_face(under, d)
	B._stamp(g, under)
	var deck := B._lay(g)
	_planks(deck, pier, not ns, r)
	_planks(deck, quay, ns, r)
	_lit_bar(deck, TBA.lrect(sd, f, 0, -5, L, 3), P.WOOD[3], P.WOOD[1], P.WOOD[0])
	B._stamp(g, deck)
	for d: Rect2i in faces:
		for x in range(d.position.x + 2, d.end.x - 2, 9):
			Px.rect(g, x - 1, d.end.y + 7, 5, 1, Color(P.FOAM, 0.9))
	return g

## A bar (beam, coping) lit like everything else whatever way it runs: top row + left column `hi`, bottom row +
## right column `lo`, the rest `mid`.
static func _lit_bar(l: Image, d: Rect2i, hi: Color, mid: Color, lo: Color) -> void:
	Px.rect(l, d.position.x, d.position.y, d.size.x, d.size.y, mid)
	Px.rect(l, d.position.x, d.end.y - 1, d.size.x, 1, lo)
	Px.rect(l, d.end.x - 1, d.position.y, 1, d.size.y, lo)
	Px.rect(l, d.position.x, d.position.y, d.size.x, 1, hi)
	Px.rect(l, d.position.x, d.position.y, 1, d.size.y, hi)

## Deck boards in canvas rect d (vertical seams when `vert`), lit top/left, dark bottom/right edge.
static func _planks(l: Image, d: Rect2i, vert: bool, r: RandomNumberGenerator) -> void:
	if vert:
		B._vboards(l, d.position.x, d.position.y, d.size.x, d.size.y, P.PLANK, 2, 5, r)
	else:
		B._hboards(l, d.position.x, d.position.y, d.size.x, d.size.y, P.PLANK, 2, 5, r)
	Px.rect(l, d.position.x, d.position.y, d.size.x, 1, P.PLANK[3])
	Px.rect(l, d.position.x, d.position.y, 1, d.size.y, P.PLANK[3])
	Px.rect(l, d.position.x, d.end.y - 1, d.size.x, 1, P.PLANK[0])
	Px.rect(l, d.end.x - 1, d.position.y, 1, d.size.y, P.PLANK[0])

## Front face of a deck seen over the water: a 3 px beam under its bottom edge and pilings into the water.
static func _deck_face(l: Image, d: Rect2i) -> void:
	Px.rect(l, d.position.x, d.end.y, d.size.x, 3, P.WOOD[1])
	Px.rect(l, d.position.x, d.end.y, d.size.x, 1, P.WOOD[2])
	for x in range(d.position.x + 2, d.end.x - 2, 9):
		Px.rect(l, x, d.end.y + 3, 3, 4, P.WOOD[1])
		Px.rect(l, x, d.end.y + 3, 1, 4, P.WOOD[2])

static func _harbour_ground(lay: Dictionary, seed: int, sd: int) -> Image:
	var c: Vector2i = lay.canvas
	var f: Rect2i = lay.frame
	var L: int = lay.L
	var D: int = lay.D
	var r := Px.rng(seed, 420 + sd)
	var g := Px.img(c.x, c.y)
	var quay := TBA.lrect(sd, f, 0, -4, L, 20)
	B._rrect(g, quay.position.x + 3, quay.position.y + 3, quay.size.x, quay.size.y, 2.0, P.SHADOW)
	# quay wall face where the water is in front (south); west / east show their edge by the drop shadow
	if sd == 1:
		var face := B._lay(g)
		var dark := [P.INK_SOFT, P.STONE[0], P.STONE[1], P.STONE[2], P.STONE[3]]
		B._masonry(face, quay.position.x, quay.end.y, quay.size.x, 7, r, 4, dark)
		B._stamp(g, face)
	var yard := B._lay(g)
	var pv := TBA.lrect(sd, f, 0, 16, L, D - 16)
	_flags(yard, pv, r)
	B._stamp(g, yard)
	var q := B._lay(g)
	B._masonry(q, quay.position.x, quay.position.y, quay.size.x, quay.size.y, r, 5)
	_lit_bar(q, TBA.lrect(sd, f, 0, -4, L, 4), P.STONE[4], P.STONE[3], P.STONE[1])
	# crane rails along the quay
	for v in [5, 13]:
		var rl := TBA.lrect(sd, f, 52, v, L - 56, 2)
		Px.rect(q, rl.position.x, rl.position.y, rl.size.x, rl.size.y, P.METAL[1])
		var rh := TBA.lrect(sd, f, 52, v, L - 56, 1)
		Px.rect(q, rh.position.x, rh.position.y, rh.size.x, rh.size.y, P.METAL[3])
	B._stamp(g, q)
	if sd == 1:
		Px.rect(g, quay.position.x, quay.end.y + 8, quay.size.x, 1, Color(P.FOAM, 0.75))
		for i in quay.size.x / 7:
			Px.put(g, quay.position.x + 3 + i * 7 + Px.hash3(i, seed, 61) % 4, quay.end.y + 9, Color(P.FOAM, 0.6))
	return g

## Flagstone paving in canvas rect d: staggered courses of big slabs in mortar, each lit on its top row and left
## column, shaded on its bottom row, some slabs a tone darker, a few chips.
static func _flags(l: Image, d: Rect2i, r: RandomNumberGenerator) -> void:
	var F: Array = P.FLAGSTONE
	Px.rect(l, d.position.x, d.position.y, d.size.x, d.size.y, F[1])
	var y := d.position.y
	var row := 0
	while y < d.end.y:
		var h := mini(7 + (row % 2), d.end.y - y)
		var x := d.position.x - (6 if row % 2 else 0)
		while x < d.end.x:
			var w := 10 + r.randi_range(0, 6)
			var x0 := maxi(x, d.position.x)
			var x1 := mini(x + w - 1, d.end.x)
			if x1 - x0 >= 2 and h >= 3:
				var t := 2 if r.randf() < 0.28 else 3
				Px.rect(l, x0, y, x1 - x0, h - 1, F[t])
				Px.rect(l, x0, y, x1 - x0, 1, F[t + 1])
				Px.rect(l, x0, y, 1, h - 1, F[t + 1])
				Px.rect(l, x0 + 1, y + h - 2, x1 - x0 - 1, 1, F[t - 1])
				if r.randf() < 0.35:
					Px.put(l, x0 + 2 + r.randi_range(0, maxi(x1 - x0 - 5, 0)), y + 2 + r.randi_range(0, maxi(h - 5, 0)), F[t - 1])
			x += w
		y += h
		row += 1

static func _apron_light_pts(f: Rect2i) -> Array:
	var ap := _apron_rect(f)
	var out: Array = []
	for y in range(ap.position.y + 8, ap.end.y - 4, 20):
		for x in [ap.position.x + 2, ap.end.x - 3]:
			out.append(Vector2i(x, y))
	return out

static func _apron_rect(f: Rect2i) -> Rect2i:
	return Rect2i(f.position.x + 1, f.position.y + TBA.RUNWAY_ROWS * 32, f.size.x - 2, 3 * 32 - 1)

static func _airport_ground(lay: Dictionary) -> Image:
	var c: Vector2i = lay.canvas
	var f: Rect2i = lay.frame
	var o: Vector2i = lay.origin
	var g := Px.img(c.x, c.y)
	var ap := _apron_rect(f)
	var l := B._lay(g)
	Px.rect(l, ap.position.x, ap.position.y, ap.size.x, ap.size.y, P.GRAVEL[3])
	for x in range(ap.position.x + 15, ap.end.x - 1, 16):
		Px.rect(l, x, ap.position.y, 1, ap.size.y, P.GRAVEL[2])
	for y in range(ap.position.y + 15, ap.end.y - 1, 16):
		Px.rect(l, ap.position.x, y, ap.size.x, 1, P.GRAVEL[2])
	Px.rect(l, ap.position.x, ap.position.y, ap.size.x, 1, PAX[3])
	Px.rect(l, ap.position.x, ap.position.y, 1, ap.size.y, PAX[3])
	# taxi strip from the runway end down to the stand, yellow lead-in line, stop bar
	Px.rect(l, o.x - 12, ap.position.y, 24, 58, P.GRAVEL[1])
	Px.rect(l, o.x - 10, ap.position.y, 1, 58, PAX[2])
	Px.rect(l, o.x + 9, ap.position.y, 1, 58, PAX[2])
	Px.rect(l, o.x - 1, ap.position.y, 2, 82, P.BRASS[3])
	Px.rect(l, o.x - 11, ap.position.y + 84, 22, 2, P.BRASS[3])
	Px.rect(l, o.x - 11, ap.position.y + 86, 22, 1, P.BRASS[1])
	for p: Vector2i in _apron_light_pts(f):
		Px.rect(l, p.x - 1, p.y - 2, 3, 4, P.METAL[1])
		Px.put(l, p.x, p.y - 1, GLASS_HI)
		Px.put(l, p.x, p.y, GLASS)
	Px.rect(l, ap.position.x, ap.end.y - 1, ap.size.x, 1, P.GRAVEL[1])
	Px.rect(l, ap.end.x - 1, ap.position.y, 1, ap.size.y, P.GRAVEL[1])
	# stand box: yellow corner marks round the parking stand at the end of the lead-in line
	var sb := Rect2i(o.x - 16, ap.position.y + 60, 32, 31)
	for cx in [sb.position.x, sb.end.x - 5]:
		for cy in [sb.position.y, sb.end.y - 1]:
			Px.rect(l, cx, cy, 5, 1, P.BRASS[3])
	for cx in [sb.position.x, sb.end.x - 1]:
		for cy in [sb.position.y, sb.end.y - 5]:
			Px.rect(l, cx, cy, 1, 5, P.BRASS[3])
	B._stamp(g, l)
	Px.rect(g, ap.position.x, ap.end.y + 1, ap.size.x, 2, P.GRAVEL[0])
	return g

## Runway piece (0 north end, 1 middle, 2 south end): [image 52 x 32, its night glow], origin (26, 0).
static func _runway(kind: int, seed: int) -> Array:
	var im := Px.img(52, 32)
	var g := Px.img(52, 32)
	Px.rect(im, 4, 0, 44, 32, P.GRAVEL[1])
	for i in 26:
		var x := 6 + Px.hash3(i, kind, seed) % 40
		var y := Px.hash3(i, kind, seed + 1) % 32
		Px.put(im, x, y, P.GRAVEL[0] if i % 2 else P.GRAVEL[2])
	Px.rect(im, 6, 0, 1, 32, PAX[3])
	Px.rect(im, 45, 0, 1, 32, PAX[3])
	Px.rect(im, 3, 0, 1, 32, P.INK)
	Px.rect(im, 48, 0, 1, 32, P.INK)
	for y in [7, 23]:
		for x in [1, 49]:
			Px.rect(im, x, y, 2, 2, GLASS)
			Px.put(im, x, y, GLASS_HI)
			Px.rect(im, x, y + 2, 2, 1, P.METAL[1])
			Px.ellipse(g, x + 1.0, y + 1.0, 3.5, 3.0, Color(P.BRASS[4], 0.30))
			Px.rect(g, x, y, 2, 2, P.BRASS[4])
	match kind:
		0:
			Px.rect(im, 3, 0, 46, 1, P.INK)
			for k in 8:
				Px.rect(im, 8 + k * 4 + (5 if k >= 4 else 0), 4, 3, 13, PAX[4])
			Px.rect(im, 7, 20, 38, 2, PAX[4])
			for x in range(7, 46, 5):
				Px.rect(im, x, 1, 2, 2, GLASS)
				Px.put(im, x, 1, GLASS_HI)
				Px.ellipse(g, x + 1.0, 2.0, 2.5, 2.0, Color(GREEN_LIGHT, 0.35))
				Px.rect(g, x, 1, 2, 2, GREEN_LIGHT)
			Px.rect(im, 25, 25, 2, 7, PAX[4])
		1:
			Px.rect(im, 25, 6, 2, 13, PAX[4])
		_:
			Px.rect(im, 25, 2, 2, 10, PAX[4])
			for y in [22, 26]:
				for x in range(8, 44, 4):
					Px.rect(im, x, y, 3 if y == 22 else 2, 2, P.BRASS[3])
	return [im, g]

# --- Props: built once, [image, foot anchor] ----------------------------------------------------------

static func _props(seed: int) -> Dictionary:
	var out := {
		"shed": _shed(seed), "warehouse": _warehouse(seed), "crates": _crates(seed), "barrels": _barrels(),
		"bollard": _bollard(), "lamp_wood": _lamp(false), "lamp_iron": _lamp(true), "flood": _flood(),
		"terminal": _terminal(), "tower": _tower(), "windsock": _windsock(),
	}
	var cr := _crane(seed)
	out["crane1"] = cr
	out["crane-1"] = [Px.flipped(cr[0]), Vector2i((cr[0] as Image).get_width() - 1 - (cr[1] as Vector2i).x, (cr[1] as Vector2i).y)]
	for k in TBA.FLAG_H:
		var h: int = TBA.FLAG_H[k]
		out["flag%d" % h] = _flag_pole(h)
	return out

## Two-storey plank shed: shingle roof over a loft with its door and hoist beam (rope and hook), a floor beam,
## a ground floor with an open doorway (a crate inside) and a lit window, posts at the corners, a stone footing.
static func _shed(seed: int) -> Array:
	var r := Px.rng(seed, 401)
	var im := Px.img(42, 45)
	var roof := B._lay(im)
	B._shingles(roof, B._pv([7, 3, 34, 3, 40, 16, 1, 16]), P.PLANK, 2, 4, 6, seed + 41)
	Px.line(roof, 6, 4, 1, 15, P.PLANK[4])
	Px.line(roof, 35, 4, 40, 15, P.PLANK[0])
	Px.rect(roof, 1, 16, 40, 2, P.WOOD[1])
	Px.rect(roof, 1, 16, 40, 1, P.WOOD[3])
	B._stamp(im, roof)
	var ridge := B._lay(im)
	B._box(ridge, 6, 1, 30, 3, P.WOOD[3], P.WOOD[2], P.WOOD[1])
	B._stamp(im, ridge)
	var wall := B._lay(im)
	B._hboards(wall, 3, 18, 36, 11, P.WOOD, 2, 4, r)
	B._hboards(wall, 3, 31, 36, 10, P.WOOD, 2, 4, r)
	Px.rect(wall, 3, 29, 36, 2, P.WOOD[1])
	Px.rect(wall, 3, 29, 36, 1, P.WOOD[3])
	B._post(wall, 3, 18, 3, 23, P.WOOD)
	B._post(wall, 36, 18, 3, 23, P.WOOD)
	B._stone_course(wall, 3, 41, 36, 3, r)
	# loft door (open, dark) with its frame; the hoist beam juts out over it under the eave
	B._box(wall, 16, 19, 10, 10, P.WOOD[3], P.WOOD[2], P.WOOD[1])
	Px.rect(wall, 17, 20, 8, 9, P.INK_SOFT)
	Px.rect(wall, 17, 20, 8, 2, P.INK)
	B._window(wall, 8, 21, 5, 4)
	# ground floor: open doorway with a crate, a lit window
	B._box(wall, 13, 31, 13, 10, P.WOOD[3], P.WOOD[2], P.WOOD[1])
	Px.rect(wall, 14, 32, 11, 9, P.INK_SOFT)
	Px.rect(wall, 14, 32, 11, 2, P.INK)
	B._crate_box(wall, 15, 35, 8, 6, 2, r)
	B._window(wall, 30, 33, 5, 5)
	B._stamp(im, wall)
	var hb := B._lay(im)
	B._box(hb, 19, 15, 4, 4, P.WOOD[3], P.WOOD[2], P.WOOD[1])
	B._stamp(im, hb)
	Px.rect(im, 21, 19, 1, 6, P.ROPE[1])
	Px.rect(im, 20, 25, 3, 1, P.METAL[2])
	Px.put(im, 22, 26, P.METAL[2])
	return [im, Vector2i(21, 44)]

## Harbour warehouse: red tile roof, a plank upper storey with a loft door under its hoist beam (rope, hook),
## a floor beam, a stone ground floor with a big door (a leaf slid aside on an iron rail, goods inside), posts at
## the corners, four lit windows.
static func _warehouse(seed: int) -> Array:
	var r := Px.rng(seed, 402)
	var im := Px.img(66, 70)
	var roof := B._lay(im)
	B._shingles(roof, B._pv([8, 4, 58, 4, 64, 22, 2, 22]), P.ROOF, 2, 4, 6, seed + 42)
	Px.line(roof, 7, 5, 2, 21, P.ROOF[4])
	Px.line(roof, 59, 5, 64, 21, P.ROOF[0])
	Px.rect(roof, 2, 22, 63, 3, P.WOOD[1])
	Px.rect(roof, 2, 22, 63, 1, P.WOOD[3])
	B._stamp(im, roof)
	var ridge := B._lay(im)
	B._box(ridge, 7, 1, 52, 4, P.ROOF[3], P.ROOF[1], P.ROOF[0])
	B._stamp(im, ridge)
	var wall := B._lay(im)
	B._hboards(wall, 4, 25, 58, 16, P.PLANK, 1, 4, r)
	B._masonry(wall, 4, 43, 58, 26, r)
	Px.rect(wall, 4, 43, 58, 1, P.STONE[3])
	Px.rect(wall, 3, 41, 60, 2, P.WOOD[1])
	Px.rect(wall, 3, 41, 60, 1, P.WOOD[3])
	B._post(wall, 4, 25, 4, 44, P.WOOD)
	B._post(wall, 58, 25, 4, 44, P.WOOD)
	# loft door, open, a crate inside
	B._box(wall, 26, 27, 14, 14, P.WOOD[3], P.WOOD[2], P.WOOD[1])
	Px.rect(wall, 27, 28, 12, 13, P.INK_SOFT)
	Px.rect(wall, 27, 28, 12, 2, P.INK)
	B._crate_box(wall, 29, 34, 8, 7, 2, r)
	# big door: dark bay with goods, the leaf slid right on its rail
	Px.rect(wall, 22, 48, 18, 21, P.INK_SOFT)
	Px.rect(wall, 22, 48, 18, 3, P.INK)
	B._crate_box(wall, 24, 58, 9, 10, 3, r)
	B._barrel(wall, 33, 57, 6, 11)
	B._box(wall, 18, 46, 34, 2, P.METAL[2], P.METAL[1], P.METAL[0])
	B._vboards(wall, 40, 48, 10, 21, P.WOOD, 2, 5, r)
	Px.rect(wall, 40, 48, 10, 1, P.WOOD[3])
	B._window(wall, 9, 30, 6, 5)
	B._window(wall, 51, 30, 5, 5)
	B._window(wall, 9, 52, 6, 5)
	B._window(wall, 52, 52, 4, 5)
	B._stamp(im, wall)
	var hb := B._lay(im)
	B._box(hb, 30, 21, 6, 4, P.WOOD[3], P.WOOD[2], P.WOOD[1])
	B._stamp(im, hb)
	Px.rect(im, 33, 25, 1, 6, P.ROPE[1])
	Px.rect(im, 32, 31, 3, 1, P.METAL[2])
	Px.put(im, 34, 32, P.METAL[2])
	return [im, Vector2i(33, 69)]

## Iron lattice quay crane, jib to the right (flipped for the left): stone plinth, two lattice legs, a red cab
## with a glass front, an A-frame with tie ropes, counter-jib and stone counterweight, a crate on the hook.
static func _crane(seed: int) -> Array:
	var r := Px.rng(seed, 403)
	var im := Px.img(72, 80)
	var pl := B._lay(im)
	B._masonry(pl, 26, 66, 19, 13, r, 4)
	Px.rect(pl, 26, 66, 19, 1, P.STONE[4])
	B._stamp(im, pl)
	var mast := B._lay(im)
	Px.rect(mast, 30, 28, 3, 38, P.METAL[3])
	Px.rect(mast, 32, 28, 1, 38, P.METAL[2])
	Px.rect(mast, 38, 28, 3, 38, P.METAL[2])
	Px.rect(mast, 40, 28, 1, 38, P.METAL[1])
	for k in 6:
		var y := 30 + k * 6
		Px.rect(mast, 33, y, 5, 1, P.METAL[2])
		Px.line(mast, 33, y + 1, 37, y + 5, P.METAL[1])
	B._stamp(im, mast)
	var jib := B._lay(im)
	B._beam(jib, 43, 21, 69, 24, P.METAL)
	Px.rect(jib, 13, 20, 15, 3, P.METAL[2])
	Px.rect(jib, 13, 20, 15, 1, P.METAL[3])
	Px.rect(jib, 13, 22, 15, 1, P.METAL[1])
	B._stamp(im, jib)
	var cw := B._lay(im)
	B._box(cw, 12, 23, 10, 9, P.STONE[3], P.STONE[2], P.STONE[1])
	Px.rect(cw, 13, 27, 8, 1, P.STONE[1])
	B._stamp(im, cw)
	var cab := B._lay(im)
	B._box(cab, 27, 15, 17, 14, P.ROOF[3], P.ROOF[2], P.ROOF[1])
	Px.rect(cab, 26, 12, 19, 3, P.ROOF[0])
	Px.rect(cab, 26, 12, 19, 1, P.ROOF[2])
	Px.rect(cab, 35, 18, 7, 6, GLASS)
	Px.line(cab, 36, 22, 38, 18, GLASS_HI)
	Px.rect(cab, 29, 19, 4, 8, P.ROOF[1])
	Px.rect(cab, 29, 19, 1, 8, P.ROOF[0])
	B._stamp(im, cab)
	var af := B._lay(im)
	Px.line(af, 31, 12, 34, 4, P.METAL[2], 2)
	Px.line(af, 40, 12, 37, 4, P.METAL[1], 2)
	B._stamp(im, af)
	Px.line(im, 36, 4, 68, 20, P.ROPE[0])
	Px.line(im, 35, 4, 14, 19, P.ROPE[0])
	Px.rect(im, 64, 26, 1, 18, P.INK_SOFT)
	var hk := B._lay(im)
	Px.rect(hk, 63, 44, 3, 2, P.METAL[2])
	B._crate_box(hk, 59, 47, 11, 10, 3, r)
	B._stamp(im, hk)
	return [im, Vector2i(35, 79)]

## Crate stack: two big crates on the ground, a third on top (lit lids, plank fronts, corner irons).
static func _crates(seed: int) -> Array:
	var r := Px.rng(seed, 404)
	var im := Px.img(30, 32)
	for c in [[1, 16, 14, 14, 4], [14, 17, 14, 13, 4], [7, 5, 13, 12, 3]]:
		var l := B._lay(im)
		B._crate_box(l, c[0], c[1], c[2], c[3], c[4], r)
		B._stamp(im, l)
	return [im, Vector2i(15, 31)]

static func _barrels() -> Array:
	var im := Px.img(22, 21)
	for b in [[1, 3, 9, 13], [10, 6, 9, 13]]:
		var l := B._lay(im)
		B._barrel(l, b[0], b[1], b[2], b[3])
		B._stamp(im, l)
	return [im, Vector2i(10, 19)]

static func _bollard() -> Array:
	var im := Px.img(9, 10)
	var l := B._lay(im)
	Px.rect(l, 2, 4, 5, 5, P.METAL[1])
	Px.rect(l, 2, 4, 2, 5, P.METAL[2])
	Px.ellipse(l, 4.5, 3.5, 3.0, 1.8, P.METAL[2])
	Px.put(l, 3, 3, P.METAL[3])
	B._stamp(im, l)
	return [im, Vector2i(4, 8)]

## Lantern post: wood (dock) or iron (harbour). Lantern centre = foot + TBA.LAMP_HEAD.
static func _lamp(iron: bool) -> Array:
	var h := 30 if iron else 26
	var im := Px.img(11, h)
	var l := B._lay(im)
	if iron:
		Px.rect(l, 4, 10, 3, h - 13, P.METAL[1])
		Px.rect(l, 4, 10, 1, h - 13, P.METAL[2])
		Px.rect(l, 2, h - 4, 7, 3, P.METAL[1])
		Px.rect(l, 2, h - 4, 7, 1, P.METAL[2])
	else:
		B._post(l, 4, 10, 3, h - 12, P.WOOD)
		Px.rect(l, 3, h - 3, 5, 2, P.WOOD[1])
	B._box(l, 2, 3, 7, 7, P.METAL[2], P.METAL[1], P.METAL[0])
	Px.rect(l, 3, 4, 5, 5, P.FIRE[3])
	Px.rect(l, 6, 4, 2, 5, P.FIRE[2])
	Px.put(l, 4, 5, P.FIRE[4])
	Px.rect(l, 1, 1, 9, 2, P.METAL[1])
	Px.put(l, 5, 0, P.METAL[2])
	B._stamp(im, l)
	return [im, Vector2i(5, h - 1)]

## Apron floodlight: tall pole, a lamp box with a white lens underneath.
static func _flood() -> Array:
	var im := Px.img(13, 38)
	var l := B._lay(im)
	Px.rect(l, 5, 9, 2, 27, P.METAL[2])
	Px.rect(l, 6, 9, 1, 27, P.METAL[1])
	Px.rect(l, 3, 35, 7, 2, PAX[1])
	B._box(l, 1, 2, 11, 6, P.METAL[3], P.METAL[2], P.METAL[1])
	Px.rect(l, 2, 6, 9, 1, GLASS_HI)
	Px.rect(l, 2, 7, 9, 1, GLASS)
	Px.rect(l, 5, 8, 2, 1, P.METAL[1])
	B._stamp(im, l)
	return [im, Vector2i(6, 37)]

## Bare wooden flag pole (civic_jobs.gd convention): pole top = foot + (0, -h), brass cap above it.
static func _flag_pole(h: int) -> Array:
	var im := Px.img(5, h + 5)
	var l := B._lay(im)
	var t := Vector2i(2, 3)
	Px.rect(l, t.x - 1, t.y, 1, h + 1, P.WOOD[3])
	Px.rect(l, t.x, t.y, 1, h + 1, P.WOOD[1])
	Px.rect(l, t.x - 1, t.y - 2, 2, 2, P.BRASS[3])
	Px.put(l, t.x, t.y - 1, P.BRASS[1])
	B._stamp(im, l)
	return [im, Vector2i(t.x, t.y + h)]

## Clean bright two-storey terminal: a flat roof with a blue fascia and a sign, an upper floor of blue glass
## curtain wall with white mullions, a floor band, a ground floor with glass doors under a canopy and two glass
## side windows, on a concrete plinth.
static func _terminal() -> Array:
	var im := Px.img(36, 46)
	var base := B._lay(im)
	B._box(base, 1, 41, 34, 4, P.GRAVEL[3], P.GRAVEL[2], P.GRAVEL[1])
	B._stamp(im, base)
	var wall := B._lay(im)
	B._box(wall, 3, 12, 30, 29, PAX[4], PAX[3], PAX[1])
	Px.rect(wall, 5, 14, 26, 10, GLASS)
	for x in range(8, 31, 4):
		Px.rect(wall, x, 14, 1, 10, PAX[2])
	Px.rect(wall, 5, 19, 26, 1, PAX[2])
	Px.line(wall, 5, 22, 10, 15, GLASS_HI)
	Px.line(wall, 17, 22, 22, 15, GLASS_HI)
	Px.rect(wall, 5, 24, 26, 1, PAX[1])
	Px.rect(wall, 3, 26, 30, 2, PAX[2])
	Px.rect(wall, 3, 26, 30, 1, PAX[4])
	for wx in [5, 25]:
		Px.rect(wall, wx, 31, 6, 6, GLASS)
		Px.rect(wall, wx + 3, 31, 1, 6, PAX[2])
		Px.put(wall, wx + 1, 32, GLASS_HI)
		Px.put(wall, wx + 1, 33, GLASS_HI)
		Px.rect(wall, wx, 37, 6, 1, PAX[1])
	Px.rect(wall, 13, 31, 10, 10, GLASS)
	Px.rect(wall, 17, 31, 2, 10, PAX[2])
	Px.put(wall, 14, 32, GLASS_HI)
	Px.put(wall, 14, 33, GLASS_HI)
	Px.put(wall, 20, 32, GLASS_HI)
	B._stamp(im, wall)
	var roof := B._lay(im)
	B._box(roof, 1, 8, 34, 5, PAX[4], PAX[2], PAX[1])
	Px.rect(roof, 1, 11, 34, 1, P.WATER[2])
	B._stamp(im, roof)
	var sign := B._lay(im)
	B._box(sign, 11, 2, 14, 6, P.WATER[3], P.WATER[2], P.WATER[1])
	Px.rect(sign, 13, 4, 10, 2, PAX[4])
	B._stamp(im, sign)
	var can := B._lay(im)
	B._box(can, 11, 28, 14, 2, PAX[4], PAX[3], PAX[1])
	B._stamp(im, can)
	return [im, Vector2i(18, 45)]

## Control tower: white shaft with slit windows, a balcony, a glass cab, a red cap with a white band and a
## red beacon lens on the mast (TBA.BEACON from the foot).
static func _tower() -> Array:
	var im := Px.img(26, 78)
	var base := B._lay(im)
	B._box(base, 6, 69, 14, 8, PAX[4], PAX[3], PAX[1])
	Px.rect(base, 11, 72, 4, 5, GLASS)
	Px.put(base, 11, 72, GLASS_HI)
	B._stamp(im, base)
	var shaft := B._lay(im)
	Px.rect(shaft, 9, 22, 8, 47, PAX[3])
	Px.rect(shaft, 9, 22, 2, 47, PAX[4])
	Px.rect(shaft, 15, 22, 2, 47, PAX[1])
	for y in range(28, 66, 9):
		Px.rect(shaft, 12, y, 2, 3, GLASS)
	B._stamp(im, shaft)
	var bal := B._lay(im)
	B._box(bal, 4, 20, 18, 3, PAX[4], PAX[2], PAX[0])
	B._stamp(im, bal)
	var cab := B._lay(im)
	Px.rect(cab, 5, 11, 16, 9, GLASS)
	for x in [9, 13, 17]:
		Px.rect(cab, x, 11, 1, 9, PAX[2])
	Px.line(cab, 6, 18, 8, 12, GLASS_HI)
	B._stamp(im, cab)
	var roof := B._lay(im)
	B._box(roof, 4, 7, 18, 4, P.CLOTH_RED[3], P.CLOTH_RED[2], P.CLOTH_RED[1])
	Px.rect(roof, 4, 9, 18, 1, PAX[4])
	B._stamp(im, roof)
	var ant := B._lay(im)
	Px.rect(ant, 12, 3, 2, 4, P.METAL[2])
	Px.rect(ant, 12, 1, 2, 2, BEACON_RED)
	B._stamp(im, ant)
	return [im, Vector2i(13, 77)]

## Windsock: a thin mast and a red / white striped sock blowing right.
static func _windsock() -> Array:
	var im := Px.img(19, 25)
	var l := B._lay(im)
	Px.rect(l, 1, 2, 2, 22, P.METAL[2])
	Px.rect(l, 2, 2, 1, 22, P.METAL[1])
	B._stamp(im, l)
	var sock := B._lay(im)
	for x in range(3, 17):
		var t := (x - 3) / 13.0
		var y0 := roundi(3.0 + 2.5 * t)
		var y1 := roundi(11.0 - 2.0 * t)
		var col: Color = P.CLOTH_RED[2] if ((x - 3) / 3) % 2 == 0 else PAX[4]
		Px.rect(sock, x, y0, 1, y1 - y0, col)
		Px.put(sock, x, y1 - 1, P.CLOTH_RED[1] if ((x - 3) / 3) % 2 == 0 else PAX[2])
	B._stamp(im, sock)
	return [im, Vector2i(2, 23)]
