extends RefCounted
## Lane v023-art-tr: the vessels as era toys (Owen's pick), code-drawn as tiny solid models and baked at 8 facings.
##   river barge      a wooden flatboat: whitewashed cabin, crates, the family tarp, a sweep oar, a pennant
##   cargo ship       a steam freighter: dark hull, red boot-top, cream bridge house, family-coloured funnel
##   cargo plane      a boxy high-wing twin: natural metal, family band, wingtips and fin
##   passenger plane  a long low-wing four-engine airliner: white, a row of windows, family cheatline and fin
## Each model is a few lofted solids in model space (u = forward, v = starboard, z = up; 1 unit = 1 art px), turned
## to each facing and projected with the game's oblique view (screen y = 0.75 * map y - height). Faces are cel-lit
## from the top left with the palette's ramps, every part is outlined in INK on its own (the same internal part
## lines as the buildings) and the parts are painted back to front. Everything is baked once into images and
## textures (static caches): nothing here runs per frame.
##
## A facing look is {"img", "flag", "org", "shadow", "sh_org", "hit", "stack"}:
##   img / flag   same size; "flag" holds the family-colour pixels in greys (the layer tints it with the owner colour)
##   org          the anchor in the image (boats: the waterline under the hull's middle; planes: the ground under them)
##   shadow       planes: the soft ground shadow; boats: dark water and bow foam round the hull (anchored at sh_org)
##   hit          the hover box around the anchor (px)
##   stack        the smokestack top relative to the anchor (ships; Vector2.ZERO otherwise)
## Facing i points along i * 45 degrees on the map: 0 E, 1 SE, 2 S, 3 SW, 4 W, 5 NW, 6 N, 7 NE.

const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")
const B = preload("res://game/art/recipes/buildings.gd")
const IndFx = preload("res://game/art/recipes/industry_fx.gd")
const DT = preload("res://sim/transport/defs_transport.gd")

const FACINGS := 8
const FACE_NAMES := ["e", "se", "s", "sw", "w", "nw", "n", "ne"]
const KY := 0.75                                   # map y -> screen y (the oblique view)
const KZ := 1.0                                    # height -> screen y
const VIEW := Vector3(0.0, 0.8, 0.6)               # towards the viewer (south and up): faces with n.VIEW > 0 show
const LIGHT3 := Vector3(-0.505, 0.303, 0.808)      # top-left light: tops brightest, west faces next, east darkest
const CUTS := [-0.6, 0.0, 0.4, 0.68]               # n.LIGHT3 thresholds -> tone 0..4 of a 5-tone ramp
const PAD := 3
const PEN_L := 7                                   # pennant length (px)
const HYST := 0.38                                 # facing hysteresis (rad past the half-sector) against flicker
const SMOKE_ORG := Vector2i(5, 23)                 # the smoke frames' anchor (stack-top centre)

## Family-colour greys: flag faces are drawn in these and tinted by the owner colour in the layer.
const FLAG := [Color(0.58, 0.58, 0.58), Color(0.74, 0.74, 0.74), Color(0.88, 0.88, 0.88), Color(1.0, 1.0, 1.0)]
const HULL := [Color("#232438"), Color("#3a3f5a"), Color("#4f5673"), Color("#69728f"), Color("#8b94ad")]
const PAX := [Color("#6f7893"), Color("#a3acc2"), Color("#d6dde8"), Color("#f4f6f6"), Color("#fff8ea")]
const SOOT := [Color("#1d1728"), Color("#1d1728"), Color("#2a2236"), Color("#3a2c44"), Color("#4a3a54")]
const GLASS := Color("#2b4a6e")

static var _looks := {}
static var _tex := {}
static var _smoke: SpriteFrames = null

# --- API ----------------------------------------------------------------------------------------------------

## Every kind's facing-0 look {"img", "flag", "org"}, by DT.V_* id (the old single-drawing contract).
static func build() -> Dictionary:
	var out := {}
	for k: int in kinds():
		var lk: Dictionary = facings(k)[0]
		out[k] = {"img": lk.img, "flag": lk.flag, "org": lk.org}
	return out

static func kinds() -> Array:
	return [DT.V_BARGE, DT.V_SHIP, DT.V_CARGO_PLANE, DT.V_PASSENGER_PLANE]

## The 8 baked looks of a kind (index = facing), built once per process.
static func facings(kind: int) -> Array:
	if not _looks.has(kind):
		var m := _model(kind)
		var arr := []
		for i in FACINGS:
			arr.append(_render(m, i))
		_looks[kind] = arr
	return _looks[kind]

## The 8 facings as textures {"body", "flag", "org", "shadow", "sh_org"} (shared by every layer, built once).
static func textures(kind: int) -> Array:
	if not _tex.has(kind):
		var arr := []
		for lk: Dictionary in facings(kind):
			arr.append({"body": ImageTexture.create_from_image(lk.img), "flag": ImageTexture.create_from_image(lk.flag),
				"org": Vector2(lk.org), "shadow": ImageTexture.create_from_image(lk.shadow),
				"sh_org": Vector2(lk.sh_org)})
		_tex[kind] = arr
	return _tex[kind]

static func hit_of(kind: int, fi: int = 0) -> Rect2:
	return (facings(kind)[posmod(fi, FACINGS)] as Dictionary).hit

static func stack_of(kind: int, fi: int) -> Vector2:
	return (facings(kind)[posmod(fi, FACINGS)] as Dictionary).stack

static func is_air(kind: int) -> bool:
	return bool(DT.vdef(kind).get("air", false))

## The facing for a map heading. `cur` (the facing shown now, -1 = none) is kept until the heading leaves its
## sector by HYST, so a vessel on a staircase path does not flicker between two facings.
static func facing_of(head: Vector2, cur: int = -1) -> int:
	if head.length_squared() < 1e-8:
		return maxi(cur, 0)
	var ang := head.angle()
	if cur >= 0 and absf(angle_difference(float(cur) * PI / 4.0, ang)) <= PI / 8.0 + HYST:
		return cur
	return posmod(roundi(ang / (PI / 4.0)), FACINGS)

## A ship's funnel smoke: the generator smoke puffs (industry_fx), animation "a", anchored at SMOKE_ORG.
static func smoke_frames() -> SpriteFrames:
	if _smoke == null:
		var sf := SpriteFrames.new()
		sf.add_animation("a")
		sf.set_animation_speed("a", 8.0)
		sf.set_animation_loop("a", true)
		for im: Image in IndFx._smoke_frames(10, 24, IndFx._smoke_light(), P.INK_SOFT, 1.6, 3.6, 0.95, 4105):
			sf.add_frame("a", ImageTexture.create_from_image(im))
		_smoke = sf
	return _smoke

## A funnel-smoke sprite for a pooled ship node (hidden until pose_smoke turns it on). One per ship craft, pooled
## with it: nothing is made or freed while ships come and go.
static func smoke_sprite(parent: Node2D) -> AnimatedSprite2D:
	var sm := AnimatedSprite2D.new()
	sm.name = "Smoke"
	sm.sprite_frames = smoke_frames()
	sm.centered = false
	sm.visible = false
	parent.add_child(sm)
	return sm

## Smoke from the stack of `kind` at facing `fi` while `on` (a ship under way); else hidden and stopped (a
## stopped AnimatedSprite2D costs nothing). `phase` staggers the puffs of neighbouring ships.
static func pose_smoke(sm: AnimatedSprite2D, kind: int, fi: int, on: bool, phase: int) -> void:
	if not on or kind != DT.V_SHIP:
		if sm.visible:
			sm.visible = false
			sm.stop()
		return
	var off := stack_of(kind, fi) - Vector2(SMOKE_ORG)
	if sm.offset != off:
		sm.offset = off
	if not sm.visible:
		sm.visible = true
		sm.play(&"a")
		sm.frame = posmod(phase, 8)

# --- Models -------------------------------------------------------------------------------------------------

static func _model(kind: int) -> Dictionary:
	match kind:
		DT.V_BARGE:
			return _barge()
		DT.V_SHIP:
			return _ship()
		DT.V_CARGO_PLANE:
			return _cargo_plane()
	return _passenger_plane()

## River flatboat: a raked plank scow, a whitewashed cabin with a red roof at the stern, crates, the cargo under
## the family tarp, a sweep oar off the stern and the family pennant on the cabin's pole. About 34 x 14.
static func _barge() -> Dictionary:
	var pl := [-17.0, -7.0, 17.0, -7.0, 17.0, 7.0, -17.0, 7.0]
	var hull := _part(_loft([_plan(pl, 0.0, 0.82, 0.9), _plan(pl, 1.5, 0.95, 0.98), _plan(pl, 4.0)],
		[P.WOOD, P.WOOD], P.WOOD), P.PLANK, -40.0)
	for s: float in [-1.0, 1.0]:
		hull.marks.append(_mk(Vector3(-16.5, 7.0 * s, 2.6), Vector3(16.5, 7.0 * s, 2.6), Vector3(0, s, 0), P.WOOD[1]))
		hull.marks.append(_mk(Vector3(-16.5, 3.0 * s, 4.0), Vector3(16.5, 3.0 * s, 4.0), Vector3(0, 0, 1), P.PLANK[1]))
	var cabin := _box(-16.0, -8.0, -5.5, 5.5, 4.0, 9.0, P.CANVAS)
	cabin.marks.append_array(_mrect(Vector3(-8.0, -1.2, 4.0), Vector3(0, 2.4, 0), Vector3(0, 0, 3.6), Vector3(1, 0, 0),
		P.WOOD[1]))
	for s: float in [-1.0, 1.0]:
		cabin.marks.append_array(_mrect(Vector3(-13.5, 5.5 * s, 6.2), Vector3(2.0, 0, 0), Vector3(0, 0, 1.6),
			Vector3(0, s, 0), P.INK_SOFT))
	var roof := _part(_loft([_tri_u(-16.8, 6.4, 8.8, 11.8), _tri_u(-7.2, 6.4, 8.8, 11.8)], [P.ROOF], P.CANVAS))
	var crate_a := _box(-5.0, 1.0, -5.5, -0.5, 4.0, 8.5, P.WOOD, P.PLANK)
	var crate_b := _box(-4.0, 0.5, 0.5, 5.0, 4.0, 7.0, P.WOOD, P.PLANK)
	var tarp := _part(_loft([_tarp_ring(2.6, 0.8, 7.2), _tarp_ring(4.2, 1.0, 8.6), _tarp_ring(12.6, 1.0, 8.6),
		_tarp_ring(14.4, 0.8, 7.2)], [FLAG, FLAG, FLAG], FLAG))
	for u: float in [6.0, 10.0]:
		tarp.marks.append(_mk(Vector3(u, -6.0, 4.3), Vector3(u, -4.6, 8.6), Vector3(0, -0.95, 0.3), P.INK_SOFT))
		tarp.marks.append(_mk(Vector3(u, -4.6, 8.6), Vector3(u, 4.6, 8.6), Vector3(0, 0, 1), P.INK_SOFT))
		tarp.marks.append(_mk(Vector3(u, 4.6, 8.6), Vector3(u, 6.0, 4.3), Vector3(0, 0.95, 0.3), P.INK_SOFT))
	var pole := _rods([[Vector3(-12.0, 0, 11.6), Vector3(-12.0, 0, 20.0)]], P.WOOD[1], 1, true, 2.0)
	var oar := _rods([[Vector3(-15.5, 0, 6.0), Vector3(-25.0, 0.8, 0.8)]], P.WOOD[2], 1, true, -1.0)
	return {"parts": [hull, cabin, roof, crate_a, crate_b, tarp, pole, oar], "hull": hull,
		"pen": Vector3(-12.0, 0, 20.0), "air": false, "bow": Vector3(17.5, 0, 0), "stern": Vector3(-17.5, 0, 0)}

## Steam freighter: a dark three-island hull with a red boot-top and white sheer line, plank decks, two hatches,
## a cream bridge house with a wheelhouse and lifeboats, the family-coloured funnel with a black top, and a
## foremast with a yard and the family pennant. About 54 x 16.
static func _ship() -> Dictionary:
	var pl := [-26.0, -6.0, -24.0, -8.0, 14.0, -8.0, 22.0, -5.5, 28.0, 0.0, 22.0, 5.5, 14.0, 8.0, -24.0, 8.0,
		-26.0, 6.0]
	var hull := _part(_loft([_plan(pl, 0.0, 0.93, 0.74), _plan(pl, 1.8, 0.97, 0.88), _plan(pl, 3.4, 0.99, 0.96),
		_plan(pl, 9.0)], [P.ROOF, HULL, HULL], HULL), P.PLANK, -40.0)
	hull.marks.append_array(_plan_marks(pl, 8.1, P.WHITE))
	var fpl := [14.0, -8.0, 22.0, -5.5, 28.0, 0.0, 22.0, 5.5, 14.0, 8.0]
	var fcs := _part(_loft([_plan(fpl, 8.9), _plan(fpl, 12.0)], [HULL], HULL), P.PLANK)
	fcs.marks.append_array(_plan_marks(fpl, 11.3, P.WHITE))
	var ppl := [-26.0, -6.0, -24.0, -8.0, -19.0, -8.0, -19.0, 8.0, -24.0, 8.0, -26.0, 6.0]
	var poop := _part(_loft([_plan(ppl, 8.9), _plan(ppl, 11.4)], [HULL], HULL), P.PLANK)
	poop.marks.append_array(_plan_marks(ppl, 10.7, P.WHITE))
	var hatch_f := _box(4.0, 10.0, -3.5, 3.5, 9.0, 10.6, P.WOOD, P.CANVAS)
	var hatch_a := _box(-17.5, -12.0, -3.5, 3.5, 9.0, 10.6, P.WOOD, P.CANVAS)
	var house := _box(-9.0, 1.0, -5.5, 5.5, 9.0, 14.0, P.CANVAS, P.PLANK)
	for vv: float in [-4.0, -2.0, 0.0, 2.0, 4.0]:
		house.marks.append(_mk(Vector3(1.0, vv, 12.0), Vector3(1.0, vv, 12.0), Vector3(1, 0, 0), P.INK_SOFT))
	for s: float in [-1.0, 1.0]:
		for uu: float in [-7.5, -5.0, -2.5, 0.0]:
			house.marks.append(_mk(Vector3(uu, 5.5 * s, 12.0), Vector3(uu, 5.5 * s, 12.0), Vector3(0, s, 0),
				P.INK_SOFT))
	var wheel := _box(-3.0, 1.0, -3.5, 3.5, 14.0, 17.5, P.CANVAS, P.CANVAS)
	wheel.marks.append_array(_mrect(Vector3(1.0, -2.6, 15.6), Vector3(0, 5.2, 0), Vector3(0, 0, 1.0),
		Vector3(1, 0, 0), GLASS))
	for s: float in [-1.0, 1.0]:
		wheel.marks.append(_mk(Vector3(-2.4, 3.5 * s, 16.2), Vector3(0.4, 3.5 * s, 16.2), Vector3(0, s, 0), GLASS))
	var boat_p := _box(-8.4, -4.0, -5.4, -3.8, 14.0, 15.6, P.CANVAS, P.ROOF)
	var boat_s := _box(-8.4, -4.0, 3.8, 5.4, 14.0, 15.6, P.CANVAS, P.ROOF)
	var funnel := _part(_loft([_ring_z(-6.0, 0.0, 3.0, 2.5, 14.0), _ring_z(-6.0, 0.0, 3.0, 2.5, 21.0),
		_ring_z(-6.0, 0.0, 3.0, 2.5, 24.5)], [FLAG, SOOT], SOOT))
	var mast := _rods([[Vector3(17.0, 0, 12.0), Vector3(17.0, 0, 28.0)], [Vector3(17.0, -4.5, 24.0),
		Vector3(17.0, 4.5, 24.0)]], P.WOOD[1], 1, true, 0.0)
	var mainm := _rods([[Vector3(-15.0, 0, 10.6), Vector3(-15.0, 0, 21.0)], [Vector3(-15.0, 0, 12.0),
		Vector3(-11.0, 0, 17.0)]], P.WOOD[1], 1, true, 0.0)
	return {"parts": [hull, fcs, poop, hatch_f, hatch_a, house, wheel, boat_p, boat_s, funnel, mast, mainm],
		"hull": hull, "pen": Vector3(17.0, 0, 28.0), "stack": Vector3(-6.0, 0, 24.5), "air": false,
		"bow": Vector3(28.5, 0, 0), "stern": Vector3(-26.5, 0, 0)}

## Cargo plane: a boxy corrugated fuselage with a family band, a high wing with family tips, two engines under
## it, a cargo door, fixed gear and a family fin. About 36 long, 44 span.
static func _cargo_plane() -> Dictionary:
	var st := [[18.0, 1.2, 1.4, 7.4], [16.0, 3.0, 3.2, 7.0], [8.0, 3.6, 4.0, 7.0], [-6.0, 3.4, 3.8, 7.2],
		[-9.0, 3.0, 3.4, 7.5], [-18.0, 0.9, 1.1, 9.0]]
	var rings := []
	for s: Array in st:
		rings.append(_ring_u(s[0], s[1], s[2], s[3], true))
	var body := _part(_loft(rings, [P.METAL, P.METAL, P.METAL, FLAG, P.METAL], P.METAL))
	for s: float in [-1.0, 1.0]:
		var n := Vector3(0, s, 0)
		body.marks.append(_mk(Vector3(-5.5, 3.6 * s, 5.4), Vector3(14.0, 3.6 * s, 5.4), n, P.METAL[1]))
		body.marks.append(_mk(Vector3(-5.5, 3.6 * s, 8.8), Vector3(14.0, 3.6 * s, 8.8), n, P.METAL[1]))
		body.marks.append(_mk(Vector3(13.0, 3.3 * s, 9.0), Vector3(15.2, 3.0 * s, 9.0), n, GLASS))
		for e: Array in [[Vector3(-4.5, 3.6 * s, 3.8), Vector3(-4.5, 3.6 * s, 9.6)],
				[Vector3(-1.0, 3.6 * s, 3.8), Vector3(-1.0, 3.6 * s, 9.6)],
				[Vector3(-4.5, 3.6 * s, 9.6), Vector3(-1.0, 3.6 * s, 9.6)]]:
			body.marks.append(_mk(e[0], e[1], n, P.METAL[1]))
	body.marks.append_array(_mrect(Vector3(15.6, -2.0, 9.4), Vector3(0, 4.0, 0), Vector3(-0.8, 0, 0.9),
		Vector3(0.6, 0, 0.8), GLASS))
	var parts := [body]
	parts.append_array(_wing_set(7.5, 8.5, 22.0, 6.0, 5.0, 11.0, 1.2, 3.6, P.METAL))
	for vv: float in [-8.0, 8.0]:
		parts.append(_nacelle(vv, 11.2, 9.0, 1.9, true, -3.0, P.METAL))
		parts.append(_prop(Vector3(11.5, vv, 9.0), 3.6))
	parts.append_array(_wing_set(-13.5, 4.5, 7.5, -15.0, 3.0, 9.0, 0.8, 0.0, P.METAL))
	parts.append(_fin(-12.5, -18.2, -15.6, -18.6, 10.0, 16.5))
	parts.append_array(_gear([Vector3(6.0, -4.4, 0.0), Vector3(6.0, 4.4, 0.0)], 3.6))
	parts.append(_rods([[Vector3(-16.0, 0, 8.0), Vector3(-16.6, 0, 6.6)]], P.INK_SOFT, 1, false, 0.0))
	return {"parts": parts, "air": true}

## Passenger plane: a long, slim white fuselage with a row of windows and a family cheatline, a low swept wing
## with family tips, four engines, tricycle gear and a tall family fin. About 47 long, 52 span.
static func _passenger_plane() -> Dictionary:
	var st := [[23.0, 1.0, 1.2, 6.6], [21.0, 2.6, 2.9, 6.5], [16.0, 3.3, 3.6, 6.5], [-10.0, 3.2, 3.5, 6.7],
		[-18.0, 1.9, 2.1, 7.6], [-23.5, 0.6, 0.7, 8.8]]
	var rings := []
	for s: Array in st:
		rings.append(_ring_u(s[0], s[1], s[2], s[3], false))
	var body := _part(_loft(rings, [PAX], PAX))
	for s: float in [-1.0, 1.0]:
		var n := Vector3(0, s, 0)
		for k in 12:
			var uu := -9.0 + 2.0 * k
			body.marks.append(_mk(Vector3(uu, 3.4 * s, 7.7), Vector3(uu, 3.4 * s, 7.7), n, GLASS))
		for zz: float in [5.5, 6.1]:
			body.marks.append(_mk(Vector3(20.0, 3.0 * s, zz), Vector3(-17.0, 2.1 * s, zz + 0.8), n, FLAG[2], true))
	body.marks.append_array(_mrect(Vector3(20.6, -1.8, 8.0), Vector3(0, 3.6, 0), Vector3(-0.8, 0, 0.6),
		Vector3(0.6, 0, 0.8), GLASS))
	var parts := [body]
	parts.append_array(_wing_set(6.0, 9.5, 26.0, 1.5, 4.5, 3.0, 1.1, 3.4, PAX))
	for vv: float in [-15.5, -8.5, 8.5, 15.5]:
		var back := (absf(vv) - 3.4) / 22.6 * 4.5
		parts.append(_nacelle(vv, 9.2 - back, 4.7, 1.5, false, 6.0, PAX))
		parts.append(_prop(Vector3(9.5 - back, vv, 4.7), 3.0))
	parts.append_array(_wing_set(-17.0, 5.0, 9.5, -19.5, 3.0, 8.6, 0.8, 0.0, PAX))
	parts.append(_fin(-15.5, -23.2, -20.0, -23.6, 9.4, 18.0))
	parts.append_array(_gear([Vector3(17.0, 0.0, 0.0), Vector3(3.5, -7.0, 0.0), Vector3(3.5, 7.0, 0.0)], 3.2))
	return {"parts": parts, "air": true}

# --- Model pieces -------------------------------------------------------------------------------------------

## A wing (or tailplane) as outer halves plus a centre section through the body (so the painter's order puts a
## high wing over the fuselage and a low one under it). Root chord at |v| <= `root`; `tip_le`/`tip_c` at the
## tip. Wings with a `root` get family-coloured tips.
static func _wing_set(le: float, chord: float, span: float, tip_le: float, tip_c: float, z: float, t: float,
		root: float, ramp: Array) -> Array:
	var out := []
	var r0 := maxf(root, 0.01)
	for s: float in [-1.0, 1.0]:
		var rs := [_ring_v(r0 * s, le, chord, z, t)]
		var ramps := [ramp]
		if root > 0.0:
			var kv := span * 0.82
			var f := (kv - r0) / (span - r0)
			rs.append(_ring_v(kv * s, lerpf(le, tip_le, f), lerpf(chord, tip_c, f), z, t))
			ramps.append(FLAG)
		rs.append(_ring_v(span * s, tip_le, tip_c, z, t * 0.8))
		if s < 0.0:
			rs.reverse()
			ramps.reverse()
		out.append(_part(_loft(rs, ramps, ramp)))
	if root > 0.0:
		out.append(_part(_loft([_ring_v(-r0, le, chord, z, t), _ring_v(r0, le, chord, z, t)], [ramp], ramp)))
	return out

## An engine nacelle round the u axis at span `v`, its nose at `nose`, centre height `zc`, radius `r`.
static func _nacelle(v: float, nose: float, zc: float, r: float, sq: bool, dz: float, ramp: Array) -> Dictionary:
	var rs := [_ring_u(nose, r * 0.45, r * 0.45, zc, sq, v), _ring_u(nose - 1.2, r, r, zc, sq, v),
		_ring_u(nose - 8.0, r * 0.9, r * 0.9, zc + 0.2, sq, v), _ring_u(nose - 10.5, r * 0.4, r * 0.4, zc + 0.6, sq, v)]
	return _part(_loft(rs, [ramp], SOOT), [], dz)

## A spinning propeller: a soft dark blade cross over the nacelle nose (no ink outline).
static func _prop(at: Vector3, r: float) -> Dictionary:
	var c := Color(P.INK_SOFT, 0.6)
	return _rods([[at + Vector3(0, -r, 0), at + Vector3(0, r, 0)], [at + Vector3(0, 0, -r * 0.5),
		at + Vector3(0, 0, r * 0.5)]], c, 1, false, 4.0)

## The tail fin, family-coloured: root chord u0..u1 at z0, tip chord t0..t1 at z1.
static func _fin(u0: float, u1: float, t0: float, t1: float, z0: float, z1: float) -> Dictionary:
	var rs := [_plan([u0, -0.7, u1, -0.7, u1, 0.7, u0, 0.7], z0), _plan([t0, -0.5, t1, -0.5, t1, 0.5, t0, 0.5], z1)]
	return _part(_loft(rs, [FLAG], FLAG))

## Fixed gear: a strut up to the body and a little dark wheel at each foot.
static func _gear(feet: Array, top: float) -> Array:
	var out := []
	var struts := []
	for f: Vector3 in feet:
		struts.append([f + Vector3(0, 0, 1.4), f + Vector3(0, -signf(f.y) * 0.8, top)])
		out.append(_box(f.x - 1.1, f.x + 1.1, f.y - 0.6, f.y + 0.6, 0.0, 2.0, SOOT))
	out.append(_rods(struts, P.INK_SOFT, 1, false, -2.0))
	return out

## The barge tarp's cross-section at station u: wide at the deck, a flat rounded top at height `top`.
static func _tarp_ring(u: float, k: float, top: float) -> PackedVector3Array:
	return PackedVector3Array([Vector3(u, -6.0 * k, 4.0), Vector3(u, 6.0 * k, 4.0), Vector3(u, 4.6 * k, top),
		Vector3(u, -4.6 * k, top)])

## A gable roof's cross-section at station u: eaves at +-hw / z0, ridge at z1.
static func _tri_u(u: float, hw: float, z0: float, z1: float) -> PackedVector3Array:
	return PackedVector3Array([Vector3(u, -hw, z0), Vector3(u, hw, z0), Vector3(u, 0.0, z1)])

# --- Solids -------------------------------------------------------------------------------------------------

## A part from polys [[points, ramp], ...]: each face gets its outward normal (Newell, oriented away from the
## part's centre), its centre, and its ramp (`top` replaces it on up-facing faces; FLAG marks family colour).
static func _part(polys: Array, top: Array = [], dz: float = 0.0, ink: bool = true) -> Dictionary:
	var cen := Vector3.ZERO
	var cnt := 0
	for pr: Array in polys:
		for p: Vector3 in pr[0]:
			cen += p
			cnt += 1
	cen /= float(maxi(cnt, 1))
	var faces := []
	for pr: Array in polys:
		var pts: PackedVector3Array = pr[0]
		var n := _newell(pts)
		var fc := Vector3.ZERO
		for p in pts:
			fc += p
		fc /= float(pts.size())
		if n.dot(fc - cen) < 0.0:
			n = -n
		var r: Array = pr[1]
		var fl := r == FLAG
		if not fl and not top.is_empty() and n.z > 0.9:
			r = top
		faces.append({"p": pts, "n": n, "r": r, "fl": fl, "c": fc})
	return {"faces": faces, "rods": [], "marks": [], "ink": ink, "dz": dz, "cen": cen}

## A part made of straight rods [[a, b], ...] (masts, poles, struts, blades), `w` px thick.
static func _rods(segs: Array, c: Color, w: int, ink: bool, dz: float) -> Dictionary:
	var cen := Vector3.ZERO
	var rods := []
	for sg: Array in segs:
		rods.append({"a": sg[0], "b": sg[1], "c": c, "w": w})
		cen += (sg[0] + sg[1]) * 0.5
	cen /= float(maxi(segs.size(), 1))
	return {"faces": [], "rods": rods, "marks": [], "ink": ink, "dz": dz, "cen": cen}

static func _box(u0: float, u1: float, v0: float, v1: float, z0: float, z1: float, ramp: Array,
		top: Array = []) -> Dictionary:
	var pl := [u0, v0, u1, v0, u1, v1, u0, v1]
	return _part(_loft([_plan(pl, z0), _plan(pl, z1)], [ramp], ramp), top)

## Quads between consecutive rings (same point count), plus both end caps. ramps[k] paints segment k (the last
## one repeats); `cap` paints the caps.
static func _loft(rings: Array, ramps: Array, cap: Array) -> Array:
	var polys := []
	var n: int = (rings[0] as PackedVector3Array).size()
	for k in rings.size() - 1:
		var a: PackedVector3Array = rings[k]
		var b: PackedVector3Array = rings[k + 1]
		var r: Array = ramps[mini(k, ramps.size() - 1)]
		for j in n:
			var j2 := (j + 1) % n
			polys.append([PackedVector3Array([a[j], a[j2], b[j2], b[j]]), r])
	polys.append([rings[0], cap])
	polys.append([rings[rings.size() - 1], cap])
	return polys

## A plan ring (flat [u, v, u, v, ...]) at height z, scaled by (ku, kv).
static func _plan(pl: Array, z: float, ku: float = 1.0, kv: float = 1.0) -> PackedVector3Array:
	var out := PackedVector3Array()
	for i in range(0, pl.size(), 2):
		out.append(Vector3(float(pl[i]) * ku, float(pl[i + 1]) * kv, z))
	return out

## An 8-point ring round the u axis at station u: half-width rv, half-height rz, centre (v0, zc). `sq` = a
## chamfered box (boxy fuselages), else an octagon whose flats sit at rv / rz.
static func _ring_u(u: float, rv: float, rz: float, zc: float, sq: bool, v0: float = 0.0) -> PackedVector3Array:
	var out := PackedVector3Array()
	for j in 8:
		var t := (float(j) + 0.5) * TAU / 8.0
		var cv := cos(t)
		var sz := sin(t)
		if sq:
			cv = signf(cv) * (1.0 if absf(cv) > 0.5 else 0.55)
			sz = signf(sz) * (1.0 if absf(sz) > 0.5 else 0.55)
		else:
			cv *= 1.0824
			sz *= 1.0824
		out.append(Vector3(u, v0 + rv * cv, zc + rz * sz))
	return out

## An octagon round a vertical axis at (cu, cv), radii (ru, rv), height z (funnels).
static func _ring_z(cu: float, cv: float, ru: float, rv: float, z: float) -> PackedVector3Array:
	var out := PackedVector3Array()
	for j in 8:
		var t := (float(j) + 0.5) * TAU / 8.0
		out.append(Vector3(cu + ru * 1.0824 * cos(t), cv + rv * 1.0824 * sin(t), z))
	return out

## A wing section at span v: a flat slab from the leading edge `le` back `chord`, from z to z + t.
static func _ring_v(v: float, le: float, chord: float, z: float, t: float) -> PackedVector3Array:
	return PackedVector3Array([Vector3(le, v, z), Vector3(le, v, z + t), Vector3(le - chord, v, z + t),
		Vector3(le - chord, v, z)])

static func _newell(pts: PackedVector3Array) -> Vector3:
	var n := Vector3.ZERO
	for i in pts.size():
		var a := pts[i]
		var b := pts[(i + 1) % pts.size()]
		n.x += (a.y - b.y) * (a.z + b.z)
		n.y += (a.z - b.z) * (a.x + b.x)
		n.z += (a.x - b.x) * (a.y + b.y)
	return n.normalized()

## A mark: a 1 px line on a part's surface, drawn when its normal `n` faces the viewer (ZERO = always).
static func _mk(a: Vector3, b: Vector3, n: Vector3, c: Color, fl: bool = false) -> Dictionary:
	return {"a": a, "b": b, "n": n, "c": c, "fl": fl}

## A filled surface rectangle as marks: lines along e1, stepped along e2.
static func _mrect(a: Vector3, e1: Vector3, e2: Vector3, n: Vector3, c: Color) -> Array:
	var out := []
	var steps := maxi(ceili(e2.length() * 2.0), 1)
	for i in steps + 1:
		var p := a + e2 * (float(i) / float(steps))
		out.append(_mk(p, p + e1, n, c))
	return out

## Marks along every edge of a plan ring at height z (a hull's sheer line), each facing outwards.
static func _plan_marks(pl: Array, z: float, c: Color) -> Array:
	var out := []
	var ring := _plan(pl, z)
	var mid := Vector3.ZERO
	for p in ring:
		mid += p
	mid /= float(ring.size())
	for i in ring.size():
		var a := ring[i]
		var b := ring[(i + 1) % ring.size()]
		var d := b - a
		var n := Vector3(d.y, -d.x, 0.0).normalized()
		if n.dot((a + b) * 0.5 - mid) < 0.0:
			n = -n
		out.append(_mk(a, b, n, c))
	return out

# --- Render -------------------------------------------------------------------------------------------------

static func _rot(p: Vector3, ca: float, sa: float) -> Vector3:
	return Vector3(p.x * ca - p.y * sa, p.x * sa + p.y * ca, p.z)

static func _scr(p: Vector3, ca: float, sa: float) -> Vector2:
	var r := _rot(p, ca, sa)
	return Vector2(r.x, KY * r.y - KZ * r.z)

static func _flat(p: Vector3, ca: float, sa: float) -> Vector2:
	var r := _rot(p, ca, sa)
	return Vector2(r.x, KY * r.y)

static func _tone(ramp: Array, d: float) -> Color:
	var t := 0
	for c: float in CUTS:
		if d > c:
			t += 1
	if ramp.size() >= 5:
		return ramp[t]
	return ramp[clampi(t - 1, 0, ramp.size() - 1)]

static func _render(m: Dictionary, fi: int) -> Dictionary:
	var ang := float(fi) * PI / 4.0
	var ca := cos(ang)
	var sa := sin(ang)
	var lo := Vector2(INF, INF)
	var hi := Vector2(-INF, -INF)
	for pt: Dictionary in m.parts:
		for f: Dictionary in pt.faces:
			for p: Vector3 in f.p:
				var s := _scr(p, ca, sa)
				lo = lo.min(s)
				hi = hi.max(s)
		for r: Dictionary in pt.rods:
			for p: Vector3 in [r.a, r.b]:
				var s := _scr(p, ca, sa)
				lo = lo.min(s)
				hi = hi.max(s)
	var pdir := -1 if ca > 0.3 else 1
	if m.has("pen"):
		var t := _scr(m.pen, ca, sa)
		lo = lo.min(t + Vector2(-PEN_L - 2, -1))
		hi = hi.max(t + Vector2(PEN_L + 2, 6))
	var org := Vector2i(PAD - floori(lo.x), PAD - floori(lo.y))
	var w := ceili(hi.x) + org.x + PAD + 1
	var h := ceili(hi.y) + org.y + PAD + 1
	var off := Vector2(org)
	var body := Px.img(w, h)
	var msk := Px.img(w, h)          # opaque where the body pixel is family colour
	var order := []
	for pt: Dictionary in m.parts:
		order.append([_rot(pt.cen, ca, sa).dot(VIEW) + float(pt.dz), pt])
	order.sort_custom(func(x: Array, y: Array) -> bool: return float(x[0]) < float(y[0]))
	for e: Array in order:
		_paint(body, msk, e[1], ca, sa, off)
	if m.has("pen"):
		_pennant(body, msk, _scr(m.pen, ca, sa) + off, pdir)
	var used := body.get_used_rect()
	var full := Rect2i(0, 0, w, h)
	var flag := Px.img(w, h)
	flag.blit_rect_mask(body, msk, full, Vector2i.ZERO)
	body.blit_rect_mask(Px.img(w, h), msk, full, Vector2i.ZERO)
	var stack := Vector2.ZERO
	if m.has("stack"):
		stack = _scr(m.stack, ca, sa)
	var sh: Dictionary = _air_shadow(m, ca, sa) if bool(m.air) else _wake(m, ca, sa)
	return {"img": body, "flag": flag, "org": org, "shadow": sh.img, "sh_org": sh.org,
		"hit": Rect2(Vector2(used.position - org), Vector2(used.size)), "stack": stack}

## Paint one part on its own layer (faces back to front, then marks and rods), outline it and lay it on the body.
## `msk` tracks which body pixels are family colour: this part's flag faces set it, anything else clears it.
static func _paint(body: Image, msk: Image, pt: Dictionary, ca: float, sa: float, off: Vector2) -> void:
	var w := body.get_width()
	var h := body.get_height()
	var lay := Px.img(w, h)
	var fl: Image = null
	var vis := []
	for f: Dictionary in pt.faces:
		var n := _rot(f.n, ca, sa)
		if n.dot(VIEW) <= 0.02:
			continue
		vis.append([_rot(f.c, ca, sa).dot(VIEW), f, n])
	vis.sort_custom(func(x: Array, y: Array) -> bool: return float(x[0]) < float(y[0]))
	for e: Array in vis:
		var f: Dictionary = e[1]
		var n: Vector3 = e[2]
		var pts := PackedVector2Array()
		for p: Vector3 in f.p:
			pts.append(_scr(p, ca, sa) + off)
		Px.poly(lay, pts, _tone(f.r, n.dot(LIGHT3)))
		if fl == null and bool(f.fl):
			fl = Px.img(w, h)
		if fl != null:
			# Later faces cover earlier ones: a plain face clears the family colour under it.
			_poly_set(fl, pts, Color.WHITE if bool(f.fl) else Color(0, 0, 0, 0))
	for mk: Dictionary in pt.marks:
		var nm: Vector3 = mk.n
		if nm != Vector3.ZERO and _rot(nm, ca, sa).dot(VIEW) <= 0.05:
			continue
		var is_fl := bool(mk.fl)
		if is_fl and fl == null:
			fl = Px.img(w, h)
		for q: Vector2i in _line_pts(_scr(mk.a, ca, sa) + off, _scr(mk.b, ca, sa) + off):
			if not Px.inside(lay, q.x, q.y) or lay.get_pixel(q.x, q.y).a <= 0.0:
				continue
			lay.set_pixel(q.x, q.y, mk.c)
			if is_fl:
				fl.set_pixel(q.x, q.y, Color.WHITE)
			elif fl != null:
				fl.set_pixel(q.x, q.y, Color(0, 0, 0, 0))
	for r: Dictionary in pt.rods:
		var a := _scr(r.a, ca, sa) + off
		var b := _scr(r.b, ca, sa) + off
		Px.line(lay, roundi(a.x), roundi(a.y), roundi(b.x), roundi(b.y), r.c, int(r.w))
	_stamp_part(body, msk, lay, fl, bool(pt.ink))

## Outline a part layer (its used rect + 1 px only) and blend it onto the body; under it the family-colour mask
## becomes the part's own flag coverage.
static func _stamp_part(body: Image, msk: Image, lay: Image, fl: Image, ink: bool) -> void:
	var u := lay.get_used_rect()
	if u.size.x <= 0 or u.size.y <= 0:
		return
	var g := u.grow(1).intersection(Rect2i(Vector2i.ZERO, lay.get_size()))
	var src := Rect2i(Vector2i.ZERO, g.size)
	var sub := lay.get_region(g)
	if ink:
		B._outline(sub, P.INK)
	body.blend_rect(sub, src, g.position)
	msk.blit_rect_mask(Px.img(g.size.x, g.size.y), sub, src, g.position)
	if fl != null:
		var fs := fl.get_region(g)
		msk.blit_rect_mask(fs, fs, src, g.position)

## The family pennant: a swallowtail streaming from the pole top `at`, towards `dir` (+1 right, -1 left).
static func _pennant(body: Image, msk: Image, at: Vector2, dir: int) -> void:
	var lay := Px.img(body.get_width(), body.get_height())
	var x0 := roundi(at.x)
	var y0 := roundi(at.y)
	var src := [Vector2(1, 0), Vector2(PEN_L + 1, 1), Vector2(PEN_L - 1.5, 2.5), Vector2(PEN_L + 1, 4),
		Vector2(1, 5)]
	var pts := PackedVector2Array()
	for p: Vector2 in src:
		pts.append(Vector2(x0 + (p.x if dir > 0 else 1.0 - p.x), y0 + p.y))
	Px.poly(lay, pts, FLAG[2])
	for x in range(x0 - PEN_L - 2, x0 + PEN_L + 3):
		if Px.inside(lay, x, y0) and lay.get_pixel(x, y0).a > 0.0:
			lay.set_pixel(x, y0, FLAG[3])
		if Px.inside(lay, x, y0 + 4) and lay.get_pixel(x, y0 + 4).a > 0.0:
			lay.set_pixel(x, y0 + 4, FLAG[1])
	_stamp_part(body, msk, lay, lay, true)

## Px.poly's exact coverage (pixel-centre scanlines), but SETTING the pixels (so a clear colour erases).
static func _poly_set(im: Image, pts: PackedVector2Array, c: Color) -> void:
	var ymin := INF
	var ymax := -INF
	for p in pts:
		ymin = minf(ymin, p.y)
		ymax = maxf(ymax, p.y)
	var full := Rect2i(0, 0, im.get_width(), im.get_height())
	for y in range(floori(ymin), ceili(ymax) + 1):
		var sy := y + 0.5
		var xs: Array[float] = []
		for i in pts.size():
			var a := pts[i]
			var b := pts[(i + 1) % pts.size()]
			if (a.y <= sy and b.y > sy) or (b.y <= sy and a.y > sy):
				xs.append(a.x + (sy - a.y) / (b.y - a.y) * (b.x - a.x))
		xs.sort()
		for k in range(0, xs.size() - 1, 2):
			var x0 := roundi(xs[k])
			var x1 := roundi(xs[k + 1])
			if x1 > x0:
				var r := Rect2i(x0, y, x1 - x0, 1).intersection(full)
				if r.size.x > 0:
					im.fill_rect(r, c)

static func _line_pts(a: Vector2, b: Vector2) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	var x0 := roundi(a.x)
	var y0 := roundi(a.y)
	var x1 := roundi(b.x)
	var y1 := roundi(b.y)
	var dx := absi(x1 - x0)
	var dy := -absi(y1 - y0)
	var sx := 1 if x0 < x1 else -1
	var sy := 1 if y0 < y1 else -1
	var err := dx + dy
	while true:
		out.append(Vector2i(x0, y0))
		if x0 == x1 and y0 == y1:
			break
		var e2 := 2 * err
		if e2 >= dy:
			err += dy
			x0 += sx
		if e2 <= dx:
			err += dx
			y0 += sy
	return out

## A plane's soft ground shadow: every face flattened onto the ground, in SHADOW with a half-strength rim.
static func _air_shadow(m: Dictionary, ca: float, sa: float) -> Dictionary:
	var lo := Vector2(INF, INF)
	var hi := Vector2(-INF, -INF)
	for pt: Dictionary in m.parts:
		for f: Dictionary in pt.faces:
			for p: Vector3 in f.p:
				var s := _flat(p, ca, sa)
				lo = lo.min(s)
				hi = hi.max(s)
	var org := Vector2i(2 - floori(lo.x), 2 - floori(lo.y))
	var w := ceili(hi.x) + org.x + 3
	var h := ceili(hi.y) + org.y + 3
	var sil := Px.img(w, h)
	for pt: Dictionary in m.parts:
		for f: Dictionary in pt.faces:
			var pts := PackedVector2Array()
			for p: Vector3 in f.p:
				pts.append(_flat(p, ca, sa) + Vector2(org))
			Px.poly(sil, pts, Color.BLACK)
	return {"img": _soft(sil, P.SHADOW, 1), "org": org}

## A boat's water shadow: the hull's waterline footprint grown 2 px in deep water, with foam at the bow.
static func _wake(m: Dictionary, ca: float, sa: float) -> Dictionary:
	var hull: Dictionary = m.hull
	var lo := Vector2(INF, INF)
	var hi := Vector2(-INF, -INF)
	for f: Dictionary in hull.faces:
		for p: Vector3 in f.p:
			var s := _flat(p, ca, sa)
			lo = lo.min(s)
			hi = hi.max(s)
	var org := Vector2i(5 - floori(lo.x), 5 - floori(lo.y))
	var w := ceili(hi.x) + org.x + 6
	var h := ceili(hi.y) + org.y + 6
	var sil := Px.img(w, h)
	for f: Dictionary in hull.faces:
		var pts := PackedVector2Array()
		for p: Vector3 in f.p:
			pts.append(_flat(p, ca, sa) + Vector2(org))
		Px.poly(sil, pts, Color.BLACK)
	B._outline(sil, Color.BLACK)
	var out := _soft(sil, Color(P.WATER[0], 0.45), 1)
	var bow := _flat(m.bow, ca, sa) + Vector2(org)
	var stern := _flat(m.stern, ca, sa) + Vector2(org)
	Px.ellipse(out, bow.x, bow.y, 2.5, 1.5, Color(P.FOAM, 0.6))
	Px.ellipse(out, stern.x, stern.y, 2.0, 1.2, Color(P.FOAM, 0.35))
	return {"img": out, "org": org}

## `sil` (any opaque pixels) as a flat translucent shape in `c`, with a `rim` px fringe at half strength.
static func _soft(sil: Image, c: Color, rim: int) -> Image:
	var w := sil.get_width()
	var h := sil.get_height()
	var full := Rect2i(0, 0, w, h)
	var grown := sil.duplicate() as Image
	for i in rim:
		B._outline(grown, Color.BLACK)
	var soft := Px.img(w, h)
	soft.fill(Color(c, c.a * 0.5))
	var hard := Px.img(w, h)
	hard.fill(c)
	var out := Px.img(w, h)
	out.blit_rect_mask(soft, grown, full, Vector2i.ZERO)
	out.blit_rect_mask(hard, sil, full, Vector2i.ZERO)
	return out
