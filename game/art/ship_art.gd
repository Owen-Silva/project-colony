extends RefCounted
## Lane navy-art (N7a): the navy's warships as era toys (Owen's pick for boats and planes), code-drawn as tiny solid
## models with vessel_art's model kit and baked once at 8 facings. Same light, INK outline per part, back-to-front
## painting, family-colour layer and water wake as the cargo ship and the barge, so the navy sits in the same world.
##   patrol_boat    a quick grey launch the size of a river barge: one shielded gun forward, a cabin with a family
##                  roof and lit windows, a short mast with a lamp and the family pennant. About 32 x 11.
##   destroyer      a long, low grey warship: turrets fore and aft, a bridge with a family roof, a raked funnel with a
##                  family band and a black top, a tripod mast, boats amidships. About 75 x 13 (the 54-long cargo
##                  ship sits clearly smaller beside it).
##   landing_craft  a flat, boxy grey barge: a hinged bow ramp, an open well deck full of troops in family-colour
##                  helmets, a stern engine block with a small bridge and mast. About 38 x 14.
## Model space, facings and projection are vessel_art's (u = forward, v = starboard, z = up; 1 unit = 1 art px;
## facing i points along i * 45 degrees on the map: 0 E, 1 SE, 2 S, 3 SW, 4 W, 5 NW, 6 N, 7 NE).
##
## A facing look is vessel_art's {"img", "flag", "org", "shadow", "sh_org", "hit", "stack"} plus the night set:
##   glow    same size as img: the lit bridge windows and the mast-head lamp cores in fire tones with a soft warm
##           halo (drawn over the night grade like the port glows; transparent elsewhere)
##   lights  [[offset from the anchor (px), radius (tiles), strength], ...]: the grade's warm light pools, the same
##           shape and scale as transport_building_art.lamps (bridge ~ lamp_wood, mast heads smaller)
## Everything is baked once per process into static caches; nothing here runs per frame.

const VA = preload("res://game/art/vessel_art.gd")
const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")

const KINDS := ["patrol_boat", "destroyer", "landing_craft"]
const FALLBACK := "patrol_boat"
const ERA := 2                       # the navy's era (naval_yards / shipbuilding_heavy); the only one baked
const FACINGS := VA.FACINGS

# A clean, bright toy warship grey: lighter and bluer than the merchant hulls (vessel_art.HULL), so a navy reads
# apart from trade at a glance and stays bright under the night grade.
const GREY := [Color("#363c58"), Color("#5b6581"), Color("#8792ac"), Color("#adb7cb"), Color("#d3dae5")]
# Steel deck plate: a notch darker than the sides so the grey superstructure and the family-colour roofs stand
# out on it (the merchants keep their tan plank decks).
const DECK := [Color("#3e4560"), Color("#5a6380"), Color("#76809b"), Color("#8f99b1")]
const GUN := [Color("#262338"), Color("#3a3952"), Color("#54566f"), Color("#6e728b"), Color("#8e93a8")]
const KHAKI := [Color("#3d3a2a"), Color("#615c3b"), Color("#8a8452"), Color("#b4ac6a")]
const BARREL := Color("#3a3952")
const MAST := Color("#5b6581")
const GLASS := VA.GLASS              # window panes: dark by day, lit at night (the glow finds them by colour)

# Night light pools [radius tiles, strength]: smaller and softer than a dock's lamp_wood [2.2, 0.70], since two
# or three sit close together on one hull and add up; mast heads smallest.
const LIT_BRIDGE := [1.6, 0.55]
const LIT_SMALL := [1.3, 0.50]
const LIT_MAST := [1.0, 0.45]

static var _looks := {}
static var _tex := {}
static var build_ms := {}            # kind -> ms to model and bake its 8 facings (night set included, textures not)
static var tex_ms := {}              # kind -> ms to upload its 8 facings as textures

# --- API ----------------------------------------------------------------------------------------------------

static func kinds() -> Array:
	return KINDS.duplicate()

static func has_kind(kind: String) -> bool:
	return KINDS.has(kind)

## The 8 baked looks of a kind (index = facing), built once per process. Unknown kinds get the FALLBACK's.
static func facings(kind: String) -> Array:
	var k := kind if KINDS.has(kind) else FALLBACK
	if not _looks.has(k):
		var t0 := Time.get_ticks_usec()
		var m := _model(k)
		var arr := []
		for i in FACINGS:
			var lk: Dictionary = VA._render(m, i)
			_night(lk, m, i)
			arr.append(lk)
		_looks[k] = arr
		build_ms[k] = float(Time.get_ticks_usec() - t0) / 1000.0
	return _looks[k]

## The 8 facings as textures {"body", "flag", "glow", "shadow", "org", "sh_org"} (shared by every layer).
static func textures(kind: String) -> Array:
	var k := kind if KINDS.has(kind) else FALLBACK
	if not _tex.has(k):
		var fs := facings(k)
		var t0 := Time.get_ticks_usec()
		var arr := []
		for lk: Dictionary in fs:
			arr.append({"body": ImageTexture.create_from_image(lk.img), "flag": ImageTexture.create_from_image(lk.flag),
				"glow": ImageTexture.create_from_image(lk.glow), "shadow": ImageTexture.create_from_image(lk.shadow),
				"org": Vector2(lk.org), "sh_org": Vector2(lk.sh_org)})
		_tex[k] = arr
		tex_ms[k] = float(Time.get_ticks_usec() - t0) / 1000.0
	return _tex[k]

static func look(kind: String, fi: int) -> Dictionary:
	return facings(kind)[posmod(fi, FACINGS)]

static func lights(kind: String, fi: int) -> Array:
	return look(kind, fi).lights

static func hit_of(kind: String, fi: int = 0) -> Rect2:
	return look(kind, fi).hit

static func stack_of(kind: String, fi: int) -> Vector2:
	return look(kind, fi).stack

## Bake every kind (images and textures) and report {"ms": total, "per": {kind: ms}, "bytes": texture bytes}.
static func bake_all() -> Dictionary:
	var per := {}
	var tot := 0.0
	for k: String in KINDS:
		textures(k)
		per[k] = float(build_ms.get(k, 0.0)) + float(tex_ms.get(k, 0.0))
		tot += float(per[k])
	return {"ms": tot, "per": per, "bytes": tex_bytes()}

## Bytes held by the baked looks (RGBA8: body + flag + glow + shadow, 8 facings per kind baked so far).
static func tex_bytes(kind: String = "") -> int:
	var n := 0
	for k: String in _looks:
		if kind != "" and k != kind:
			continue
		for lk: Dictionary in _looks[k]:
			for key: String in ["img", "flag", "glow", "shadow"]:
				var im: Image = lk[key]
				n += im.get_width() * im.get_height() * 4
	return n

# --- Models -------------------------------------------------------------------------------------------------

static func _model(kind: String) -> Dictionary:
	match kind:
		"destroyer":
			return _destroyer()
		"landing_craft":
			return _landing_craft()
	return _patrol_boat()

## The hull every warship shares: a plan ring lofted from the waterline (red boot-top) to the deck (grey sides,
## steel deck, a light sheer line just under the deck edge).
static func _hull(pl: Array, deck: float, sheer: float) -> Dictionary:
	var hull := VA._part(VA._loft([VA._plan(pl, 0.0, 0.94, 0.74), VA._plan(pl, 1.5, 0.97, 0.88),
		VA._plan(pl, 2.8, 0.99, 0.96), VA._plan(pl, deck)], [P.ROOF, GREY, GREY], GREY), DECK, -40.0)
	hull.marks.append_array(VA._plan_marks(pl, sheer, GREY[4]))
	return hull

## A plan ring (flat [u, v, ...] round its own origin) moved to station u0 and scaled by k; dir -1 turns it aft.
static func _at(pl: Array, u0: float, k: float, dir: float) -> Array:
	var out := []
	for i in range(0, pl.size(), 2):
		out.append(u0 + float(pl[i]) * k * dir)
		out.append(float(pl[i + 1]) * k)
	return out

## A gun turret at station u on a deck at height z, its nose towards dir (+1 forward, -1 aft): a chamfered grey
## house with a gun-metal base ring and one chunky barrel.
static func _turret(u: float, z: float, dir: float, size: float = 1.0) -> Array:
	var pl := [-2.8, -2.6, 1.2, -2.6, 3.2, -1.3, 3.2, 1.3, 1.2, 2.6, -2.8, 2.6]
	var base := VA._part(VA._loft([VA._ring_z(u, 0.0, 2.4 * size, 2.4 * size, z),
		VA._ring_z(u, 0.0, 2.4 * size, 2.4 * size, z + 0.9)], [GUN], GUN), [], 0.2)
	var house := VA._part(VA._loft([VA._plan(_at(pl, u, size, dir), z + 0.9),
		VA._plan(_at(pl, u, size * 0.82, dir), z + 0.9 + 2.6 * size)], [GREY], GREY), [], 0.4)
	var bz := z + 0.9 + 1.4 * size
	var barrel := VA._rods([[Vector3(u + 2.8 * size * dir, 0.0, bz), Vector3(u + (3.2 + 6.5 * size) * dir, 0.0, bz)]],
		BARREL, 1, true, 0.6)
	return [base, house, barrel]

## Patrol boat: a quick grey launch the size of a river barge. About 32 x 11.
static func _patrol_boat() -> Dictionary:
	var pl := [-15.0, -4.4, -14.0, -5.5, 4.0, -5.5, 11.0, -3.6, 17.0, 0.0, 11.0, 3.6, 4.0, 5.5, -14.0, 5.5,
		-15.0, 4.4]
	var hull := _hull(pl, 5.0, 4.3)
	var cabin := VA._box(-7.5, 2.5, -3.6, 3.6, 5.0, 9.0, GREY, GREY)
	cabin.marks.append_array(VA._mrect(Vector3(2.5, -2.6, 6.9), Vector3(0, 5.2, 0), Vector3(0, 0, 1.0),
		Vector3(1, 0, 0), GLASS))
	for s: float in [-1.0, 1.0]:
		for uu: float in [-5.8, -2.6]:
			cabin.marks.append_array(VA._mrect(Vector3(uu, 3.6 * s, 6.9), Vector3(1.8, 0, 0), Vector3(0, 0, 1.0),
				Vector3(0, s, 0), GLASS))
	var roof := VA._box(-8.1, 3.1, -4.1, 4.1, 9.0, 10.2, VA.FLAG)
	var gun := _turret(10.0, 5.0, 1.0, 0.7)
	var mast := VA._rods([[Vector3(-3.0, 0, 10.2), Vector3(-3.0, 0, 18.0)], [Vector3(-3.0, -2.6, 15.6),
		Vector3(-3.0, 2.6, 15.6)]], MAST, 1, true, 0.0)
	var rail := VA._rods([[Vector3(-14.0, -4.6, 5.0), Vector3(-14.0, -4.6, 6.6)], [Vector3(-14.0, 4.6, 5.0),
		Vector3(-14.0, 4.6, 6.6)], [Vector3(-14.0, -4.6, 6.6), Vector3(-14.0, 4.6, 6.6)]], MAST, 1, true, 0.0)
	return {"parts": [hull, cabin, roof, mast, rail] + gun, "hull": hull, "pen": Vector3(-3.0, 0, 18.0),
		"air": false, "bow": Vector3(17.5, 0, 0), "stern": Vector3(-15.5, 0, 0),
		"lamps": [Vector3(-3.0, 0, 15.6)],
		"lights": [[Vector3(-2.0, 0, 8.0), LIT_SMALL], [Vector3(-3.0, 0, 15.6), LIT_MAST]]}

## Destroyer: a long, low grey warship. About 75 x 13.
static func _destroyer() -> Dictionary:
	var pl := [-36.0, -5.0, -34.0, -6.5, 12.0, -6.5, 26.0, -4.6, 38.5, 0.0, 26.0, 4.6, 12.0, 6.5, -34.0, 6.5,
		-36.0, 5.0]
	var hull := _hull(pl, 7.0, 5.9)
	var fpl := [0.0, -6.5, 12.0, -6.5, 26.0, -4.6, 38.5, 0.0, 26.0, 4.6, 12.0, 6.5, 0.0, 6.5]
	var fcs := VA._part(VA._loft([VA._plan(fpl, 6.9), VA._plan(fpl, 9.4)], [GREY], GREY), DECK, -30.0)
	fcs.marks.append_array(VA._plan_marks(fpl, 8.7, GREY[4]))
	var bridge := VA._box(1.0, 10.5, -4.6, 4.6, 9.4, 13.6, GREY, GREY)
	for s: float in [-1.0, 1.0]:
		for uu: float in [3.0, 5.5, 8.0]:
			bridge.marks.append(VA._mk(Vector3(uu, 4.6 * s, 11.6), Vector3(uu + 0.6, 4.6 * s, 11.6), Vector3(0, s, 0),
				P.INK_SOFT))
	var wheel := VA._box(3.0, 9.4, -3.6, 3.6, 13.6, 16.8, GREY, GREY)
	wheel.marks.append_array(VA._mrect(Vector3(9.4, -2.8, 14.8), Vector3(0, 5.6, 0), Vector3(0, 0, 1.0),
		Vector3(1, 0, 0), GLASS))
	for s: float in [-1.0, 1.0]:
		wheel.marks.append_array(VA._mrect(Vector3(4.4, 3.6 * s, 14.8), Vector3(3.8, 0, 0), Vector3(0, 0, 1.0),
			Vector3(0, s, 0), GLASS))
	var roof := VA._box(2.4, 10.0, -4.1, 4.1, 16.8, 17.8, VA.FLAG)
	var mast := VA._rods([[Vector3(5.0, 0, 17.8), Vector3(5.0, 0, 30.0)], [Vector3(5.0, -4.8, 26.0),
		Vector3(5.0, 4.8, 26.0)], [Vector3(2.6, 0, 17.8), Vector3(5.0, 0, 24.0)]], MAST, 1, true, 0.5)
	var funnel := VA._part(VA._loft([VA._ring_z(-7.0, 0.0, 3.4, 2.6, 7.0), VA._ring_z(-7.8, 0.0, 3.4, 2.6, 14.6),
		VA._ring_z(-8.4, 0.0, 3.4, 2.6, 18.4), VA._ring_z(-8.8, 0.0, 3.4, 2.6, 20.6)], [GREY, VA.FLAG, VA.SOOT],
		VA.SOOT))
	var house := VA._box(-22.0, -12.0, -4.4, 4.4, 7.0, 10.0, GREY, GREY)
	for s: float in [-1.0, 1.0]:
		for uu: float in [-20.0, -17.0, -14.0]:
			house.marks.append(VA._mk(Vector3(uu, 4.4 * s, 8.6), Vector3(uu + 0.6, 4.4 * s, 8.6), Vector3(0, s, 0),
				P.INK_SOFT))
	var boat_p := VA._box(-17.5, -12.6, -4.2, -2.2, 10.0, 11.6, P.CANVAS, P.ROOF)
	var boat_s := VA._box(-17.5, -12.6, 2.2, 4.2, 10.0, 11.6, P.CANVAS, P.ROOF)
	var mainm := VA._rods([[Vector3(-19.0, 0, 11.6), Vector3(-19.0, 0, 20.0)], [Vector3(-19.0, -2.4, 17.6),
		Vector3(-19.0, 2.4, 17.6)]], MAST, 1, true, 0.5)
	var parts := [hull, fcs, bridge, wheel, roof, mast, funnel, house, boat_p, boat_s, mainm]
	parts.append_array(_turret(19.5, 9.4, 1.0))
	parts.append_array(_turret(-28.0, 7.0, -1.0))
	return {"parts": parts, "hull": hull, "pen": Vector3(5.0, 0, 30.0), "stack": Vector3(-8.8, 0, 20.6),
		"air": false, "bow": Vector3(39.0, 0, 0), "stern": Vector3(-36.5, 0, 0),
		"lamps": [Vector3(5.0, 0, 26.0), Vector3(-19.0, 0, 20.0)],
		"lights": [[Vector3(6.0, 0, 15.0), LIT_BRIDGE], [Vector3(5.0, 0, 26.0), LIT_MAST],
			[Vector3(-19.0, 0, 20.0), LIT_MAST]]}

## Landing craft: a flat, boxy grey barge with a bow ramp and a well full of troops. About 38 x 14.
static func _landing_craft() -> Dictionary:
	var pl := [-19.0, -6.0, -18.0, -7.0, 16.0, -7.0, 16.0, 7.0, -18.0, 7.0, -19.0, 6.0]
	var hull := VA._part(VA._loft([VA._plan(pl, 0.0, 0.96, 0.86), VA._plan(pl, 1.2, 0.99, 0.96), VA._plan(pl, 2.6)],
		[P.ROOF, GREY], GREY), DECK, -40.0)
	var parts := [hull]
	for s: float in [-1.0, 1.0]:
		var v0 := 5.6 if s > 0.0 else -7.0
		var v1 := 7.0 if s > 0.0 else -5.6
		var wall := VA._box(-11.0, 16.0, v0, v1, 2.6, 6.4, GREY, GREY)
		wall.marks.append(VA._mk(Vector3(-11.0, 7.0 * s, 5.6), Vector3(16.0, 7.0 * s, 5.6), Vector3(0, s, 0), GREY[4]))
		wall.marks.append(VA._mk(Vector3(-11.0, 7.0 * s, 3.4), Vector3(16.0, 7.0 * s, 3.4), Vector3(0, s, 0), GREY[1]))
		parts.append(wall)
	var spl := [-19.0, -6.0, -18.0, -7.0, -11.0, -7.0, -11.0, 7.0, -18.0, 7.0, -19.0, 6.0]
	var block := VA._part(VA._loft([VA._plan(spl, 2.6), VA._plan(spl, 7.2)], [GREY], GREY), DECK)
	block.marks.append_array(VA._plan_marks(spl, 6.4, GREY[4]))
	var bridge := VA._box(-17.6, -12.6, -4.0, 4.0, 7.2, 10.8, GREY, GREY)
	bridge.marks.append_array(VA._mrect(Vector3(-12.6, -3.0, 8.9), Vector3(0, 6.0, 0), Vector3(0, 0, 1.0),
		Vector3(1, 0, 0), GLASS))
	for s: float in [-1.0, 1.0]:
		bridge.marks.append_array(VA._mrect(Vector3(-16.4, 4.0 * s, 8.9), Vector3(2.6, 0, 0), Vector3(0, 0, 1.0),
			Vector3(0, s, 0), GLASS))
	var roof := VA._box(-18.1, -12.1, -4.5, 4.5, 10.8, 11.8, VA.FLAG)
	var mast := VA._rods([[Vector3(-15.0, 0, 11.8), Vector3(-15.0, 0, 18.4)], [Vector3(-15.0, -2.4, 16.2),
		Vector3(-15.0, 2.4, 16.2)]], MAST, 1, true, 0.5)
	# The bow ramp: a slab hinged at the floor, closed and leaning out over the bow, with ribs across it.
	var rz := []
	for v: float in [-7.0, 7.0]:
		rz.append(PackedVector3Array([Vector3(16.0, v, 1.0), Vector3(17.2, v, 0.4), Vector3(18.8, v, 6.8),
			Vector3(17.6, v, 7.2)]))
	var ramp := VA._part(VA._loft(rz, [GREY], GREY))
	var rn := Vector3(6.4, 0.0, -1.6).normalized()
	for t: float in [0.3, 0.55, 0.8]:
		var a := Vector3(17.25 + 1.6 * t, -6.2, 0.4 + 6.4 * t)
		ramp.marks.append(VA._mk(a, a + Vector3(0, 12.4, 0), rn, GREY[1]))
	ramp.marks.append(VA._mk(Vector3(18.4, -6.2, 6.6), Vector3(18.4, 6.2, 6.6), rn, VA.FLAG[2], true))
	# Troops: a 4 x 3 block of soldiers (khaki bodies, family-colour helmets), one part each so every one is
	# outlined on its own and they read as a crowd of helmets over the well walls.
	for iu in 4:
		for iv in 3:
			var cu := -7.0 + 5.0 * float(iu)
			var cv := -3.4 + 3.4 * float(iv)
			var body := VA._loft([VA._ring_z(cu, cv, 0.95, 0.95, 2.6), VA._ring_z(cu, cv, 0.95, 0.95, 5.4)], [KHAKI],
				KHAKI)
			var helm := VA._loft([VA._ring_z(cu, cv, 1.25, 1.25, 5.4), VA._ring_z(cu, cv, 0.75, 0.75, 6.9)],
				[VA.FLAG], VA.FLAG)
			parts.append(VA._part(body + helm))
	parts.append_array([block, bridge, roof, mast, ramp])
	return {"parts": parts, "hull": hull, "pen": Vector3(-15.0, 0, 18.4), "air": false,
		"bow": Vector3(19.0, 0, 0), "stern": Vector3(-19.5, 0, 0),
		"lamps": [Vector3(-15.0, 0, 16.2)],
		"lights": [[Vector3(-14.5, 0, 9.0), LIT_SMALL], [Vector3(-15.0, 0, 16.2), LIT_MAST]]}

# --- Night --------------------------------------------------------------------------------------------------

## Adds the night set to a baked facing look: "glow" (lit panes + lamp cores, the port lamps' style) and "lights"
## (the grade's pools, offsets from the anchor).
static func _night(lk: Dictionary, m: Dictionary, fi: int) -> void:
	var ang := float(fi) * PI / 4.0
	var ca := cos(ang)
	var sa := sin(ang)
	var body: Image = lk.img
	var org := Vector2(lk.org)
	var g := Px.img(body.get_width(), body.get_height())
	var panes: Array[Vector2i] = []
	var u := body.get_used_rect()
	for y in range(u.position.y, u.end.y):
		for x in range(u.position.x, u.end.x):
			var c := body.get_pixel(x, y)
			if c.a > 0.99 and absf(c.r - GLASS.r) < 0.01 and absf(c.g - GLASS.g) < 0.01 and absf(c.b - GLASS.b) < 0.01:
				panes.append(Vector2i(x, y))
	if not panes.is_empty():
		var lo := Vector2(panes[0])
		var hi := lo
		for q: Vector2i in panes:
			lo = lo.min(Vector2(q))
			hi = hi.max(Vector2(q))
		var mid := (lo + hi) * 0.5 + Vector2(0.5, 0.5)
		Px.ellipse(g, mid.x, mid.y, (hi.x - lo.x) * 0.5 + 4.0, (hi.y - lo.y) * 0.5 + 3.0, Color(P.GLOW, 0.12))
		for q: Vector2i in panes:
			g.set_pixel(q.x, q.y, P.FIRE[4] if (q.x + q.y) % 3 == 0 else P.FIRE[3])
	for p: Vector3 in m.get("lamps", []):
		var s := VA._scr(p, ca, sa) + org
		var ci := Vector2i(roundi(s.x), roundi(s.y))
		Px.ellipse(g, ci.x + 0.5, ci.y + 0.5, 4.5, 4.0, Color(P.GLOW, 0.16))
		Px.ellipse(g, ci.x + 0.5, ci.y + 0.5, 2.5, 2.2, Color(P.GLOW, 0.35))
		Px.rect(g, ci.x - 1, ci.y - 1, 3, 3, P.FIRE[3])
		Px.put(g, ci.x, ci.y, P.WHITE)
	var lights := []
	for e: Array in m.get("lights", []):
		var lit: Array = e[1]
		lights.append([VA._scr(e[0], ca, sa), float(lit[0]), float(lit[1])])
	lk["glow"] = g
	lk["lights"] = lights
