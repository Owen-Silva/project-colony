extends RefCounted
## Lane navy-n7b: the air force's planes as era toys (Owen's pick "Era toys, 8 facings"): chunky propeller planes,
## code-drawn as tiny solid models with vessel_art's model kit and baked once at 8 facings. Same light, INK outline
## per part, back-to-front painting, family-colour layer and soft ground shadow as the civil cargo and passenger
## planes, so the air force sits in the same world.
##   scout_plane    small and light: a slim boxy body, a high straight wing on struts, one prop. About 17 x 24.
##   fighter        single seat, short and punchy: a fat dark cowling, a bubble canopy, a low wing with a gun
##                  in each wing, one prop. About 20 x 22.
##   bomber         the biggest warplane: a glazed nose, twin engines on a long wing, a dorsal turret, bomb-bay
##                  doors on the lower flanks, a twin-fin tail. About 33 x 44 (the 75-long destroyer dwarfs it).
##   air_transport  a fat boxy cargo body with a row of windows and a big side door, a high wing with two engines
##                  under it, one tall fin. About 31 x 40.
## Family colour (vessel_art.FLAG greys, tinted by the owner's colour): the wingtip bands and the fin(s), plus a
## band round the rear fuselage on the fighter and the bomber.
## Props are a baked blurred disc (a soft light rim round a darker hub, both translucent, no outline), never a
## blade cross. Model space, facings and projection are vessel_art's (u = forward, v = starboard, z = up;
## 1 unit = 1 art px; facing i points along i * 45 degrees on the map: 0 E, 1 SE, 2 S, 3 SW, 4 W, 5 NW, 6 N, 7 NE).
##
## A facing look is vessel_art's {"img", "flag", "org", "shadow", "sh_org", "hit", "stack"} (shadow = the plane's
## soft flat silhouette, its org at the plane's ground point) plus the night set, the warships' pattern:
##   glow    same size as img: the nav lights (red on the left wingtip, green on the right, white on the tail) as
##           small cores with soft halos, and the transport's lit windows; transparent elsewhere
##   lights  [[offset from the anchor (px), radius (tiles), strength], ...]: one small warm pool per plane
## Everything is baked once per process into static caches; nothing here runs per frame. A crash look (wreck())
## burns a facing with the army vehicles' wreck tones (army_vehicles.WRECK) and is baked on first use.

const VA = preload("res://game/art/vessel_art.gd")
const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")
const AV = preload("res://game/art/recipes/army_vehicles.gd")

const KINDS := ["scout_plane", "fighter", "bomber", "air_transport"]
const FALLBACK := "fighter"
const FACINGS := VA.FACINGS

# A clean, bright toy khaki (the landing craft troops' KHAKI carried up to a light top): apart from the civil
# planes' silver (P.METAL) and white (vessel_art.PAX), from the warships' blue grey, and from grass and water.
const BODY := [Color("#3d3a2a"), Color("#615c3b"), Color("#8a8452"), Color("#b4ac6a"), Color("#dcd497")]
# Engine cowlings and nacelle fronts: gun metal (= ship_art.GUN).
const COWL := [Color("#262338"), Color("#3a3952"), Color("#54566f"), Color("#6e728b"), Color("#8e93a8")]
# Canopies and the bomber's glazed nose: deep blue glass with a bright sky glint on top.
const CANOPY := [Color("#1d2c44"), Color("#2b4a6e"), Color("#3f6a92"), Color("#6f9cc0"), Color("#b4dcef")]
const GLASS := VA.GLASS              # transport windows: dark by day, lit at night (the glow finds them by colour)
const BARREL := Color("#3a3952")
const STRUT := Color("#615c3b")
const PROP_RIM := Color(0.86, 0.89, 0.93, 0.34)     # the blurred prop disc: a soft light rim ...
const PROP_HUB := Color(0.23, 0.17, 0.27, 0.22)     # ... round a darker hub
const PROP_TILT := 0.22              # the disc leans back a touch so a side view still shows a thin blur
const NAV_PORT := Color("#ff4d4d")
const NAV_STBD := Color("#4dff7a")
const NAV_TAIL := Color("#fff8ea")

# Night light pools [radius tiles, strength]: small and soft (a plane carries no flood lamp).
const LIT_SMALL := [0.7, 0.24]
const LIT_BIG := [0.9, 0.28]

static var _looks := {}
static var _tex := {}
static var _wrecks := {}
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

## A crashed plane at a facing: {"tex", "org"}, the facing burnt to the army vehicles' wreck tones (family colour
## burnt too, prop discs gone, a few embers). Baked on first use (one image), shared after.
static func wreck(kind: String, fi: int) -> Dictionary:
	var k := kind if KINDS.has(kind) else FALLBACK
	var f := posmod(fi, FACINGS)
	var key := k + ":" + str(f)
	if not _wrecks.has(key):
		var lk := look(k, f)
		var im := (lk.img as Image).duplicate() as Image
		im.blend_rect(lk.flag, Rect2i(Vector2i.ZERO, im.get_size()), Vector2i.ZERO)
		_char(im, f)
		_wrecks[key] = {"tex": ImageTexture.create_from_image(im), "org": Vector2(lk.org)}
	return _wrecks[key]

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
		"scout_plane":
			return _scout()
		"bomber":
			return _bomber()
		"air_transport":
			return _transport()
	return _fighter()

## A fuselage lofted through stations [[u, half-width, half-height, centre height], ...]; ramps[k] paints segment k.
static func _fuse(st: Array, sq: bool, ramps: Array, cap: Array) -> Dictionary:
	var rings := []
	for s: Array in st:
		rings.append(VA._ring_u(s[0], s[1], s[2], s[3], sq))
	return VA._part(VA._loft(rings, ramps, cap))

## A glass bubble (canopy, turret) from u0 (front) back to u1, sitting on height z: painted after the body.
static func _bubble(u0: float, u1: float, rv: float, rz: float, z: float) -> Dictionary:
	var um := lerpf(u0, u1, 0.35)
	var rs := [VA._ring_u(u0, rv * 0.45, rz * 0.35, z + rz * 0.15, false), VA._ring_u(um, rv, rz, z, false),
		VA._ring_u(u1, rv * 0.7, rz * 0.45, z - rz * 0.2, false)]
	return VA._part(VA._loft(rs, [CANOPY], CANOPY), [], 9.0)

## An engine: a gun-metal cowling ring at the nose, a body-coloured nacelle tapering back.
static func _engine(v: float, nose: float, zc: float, r: float, ln: float, dz: float) -> Dictionary:
	var rs := [VA._ring_u(nose, r * 0.55, r * 0.55, zc, false, v), VA._ring_u(nose - 0.8, r, r, zc, false, v),
		VA._ring_u(nose - 2.2, r, r, zc, false, v), VA._ring_u(nose - ln * 0.7, r * 0.85, r * 0.8, zc + 0.2, false, v),
		VA._ring_u(nose - ln, r * 0.35, r * 0.3, zc + 0.5, false, v)]
	return VA._part(VA._loft(rs, [COWL, COWL, BODY, BODY], COWL), [], dz)

## A spinning prop at `at` (the hub), radius r: a blurred disc, a soft light rim round a darker hub, translucent
## and unoutlined, leaning back by PROP_TILT so it still shows as a thin blur side-on.
static func _prop(at: Vector3, r: float) -> Array:
	return [_disc(at, r, PROP_RIM, 2.0), _disc(at, r * 0.55, PROP_HUB, 2.1)]

static func _disc(at: Vector3, r: float, c: Color, dz: float) -> Dictionary:
	var pts := PackedVector3Array()
	for j in 14:
		var t := (float(j) + 0.5) * TAU / 14.0
		var zz := r * sin(t)
		pts.append(at + Vector3(-PROP_TILT * zz, r * cos(t), zz))
	var n := Vector3(1.0, 0.0, PROP_TILT).normalized()
	var ramp := [c, c, c, c, c]
	return {"faces": [{"p": pts, "n": n, "r": ramp, "fl": false, "c": at},
		{"p": pts, "n": -n, "r": ramp, "fl": false, "c": at}], "rods": [], "marks": [], "ink": false, "dz": dz,
		"cen": at}

## A spinner cone at the prop hub.
static func _spinner(u: float, v: float, zc: float, r: float) -> Dictionary:
	return VA._part(VA._loft([VA._ring_u(u - 0.6, r, r, zc, false, v), VA._ring_u(u + 0.9, r * 0.25, r * 0.25, zc,
		false, v)], [P.METAL], P.METAL), [], 1.0)

## Fighter: single seat, short and punchy. About 20 x 22.
static func _fighter() -> Dictionary:
	var st := [[9.6, 1.5, 1.5, 5.0], [8.8, 2.4, 2.4, 5.0], [6.6, 2.5, 2.5, 5.1], [2.0, 2.3, 2.5, 5.3],
		[-2.6, 1.7, 2.0, 5.6], [-3.8, 1.5, 1.8, 5.7], [-9.2, 0.5, 0.7, 6.4]]
	var body := _fuse(st, false, [COWL, COWL, BODY, BODY, VA.FLAG, BODY], BODY)
	for s: float in [-1.0, 1.0]:
		var n := Vector3(0, s, 0)
		body.marks.append(VA._mk(Vector3(6.4, 2.5 * s, 4.0), Vector3(6.4, 2.5 * s, 6.2), n, P.INK_SOFT))
		body.marks.append(VA._mk(Vector3(7.6, 2.5 * s, 4.4), Vector3(7.0, 2.5 * s, 4.4), n, COWL[0]))
	var parts := [body, _bubble(3.6, -1.6, 1.3, 1.4, 8.0)]
	parts.append_array(VA._wing_set(4.2, 5.0, 11.0, 2.6, 3.0, 3.4, 1.0, 2.2, BODY))
	parts.append_array(VA._wing_set(-6.0, 2.6, 4.4, -6.8, 1.8, 6.0, 0.7, 0.0, BODY))
	parts.append(VA._fin(-5.8, -9.2, -8.0, -9.7, 6.4, 10.2))
	parts.append(VA._rods([[Vector3(3.0, -6.0, 4.0), Vector3(6.6, -6.0, 4.0)], [Vector3(3.0, 6.0, 4.0),
		Vector3(6.6, 6.0, 4.0)]], BARREL, 1, false, 0.5))
	parts.append_array(VA._gear([Vector3(4.2, -3.2, 0.0), Vector3(4.2, 3.2, 0.0)], 3.4))
	parts.append(VA._box(-8.4, -7.4, -0.4, 0.4, 3.8, 5.8, VA.SOOT))
	parts.append(_spinner(9.8, 0.0, 5.0, 1.4))
	parts.append_array(_prop(Vector3(10.2, 0.0, 5.0), 3.6))
	return {"parts": parts, "air": true,
		"nav": [[Vector3(1.2, -11.0, 4.2), NAV_PORT], [Vector3(1.2, 11.0, 4.2), NAV_STBD],
			[Vector3(-9.6, 0.0, 6.6), NAV_TAIL]],
		"lights": [[Vector3(1.0, 0.0, 5.0), LIT_SMALL]]}

## Scout plane: small and light, a high straight wing on struts. About 17 x 24.
static func _scout() -> Dictionary:
	var st := [[8.4, 1.2, 1.3, 4.8], [7.6, 1.8, 1.9, 4.9], [3.0, 1.9, 2.3, 5.0], [-1.6, 1.6, 2.0, 5.2],
		[-8.6, 0.5, 0.6, 6.2]]
	var body := _fuse(st, true, [COWL, BODY, BODY, BODY], BODY)
	for s: float in [-1.0, 1.0]:
		var n := Vector3(0, s, 0)
		body.marks.append_array(VA._mrect(Vector3(0.6, 1.9 * s, 5.6), Vector3(3.4, 0, 0), Vector3(0, 0, 1.2), n, GLASS))
		body.marks.append(VA._mk(Vector3(-1.0, 1.75 * s, 5.0), Vector3(-7.0, 0.8 * s, 5.6), n, VA.FLAG[2], true))
	body.marks.append_array(VA._mrect(Vector3(4.4, -1.4, 6.2), Vector3(0, 2.8, 0), Vector3(-0.5, 0, 0.8),
		Vector3(0.6, 0, 0.8), GLASS))
	var parts := [body]
	parts.append_array(VA._wing_set(4.2, 4.4, 12.0, 3.8, 3.8, 7.2, 0.9, 1.8, BODY))
	parts.append(VA._rods([[Vector3(2.0, -1.8, 3.2), Vector3(2.4, -6.6, 7.2)], [Vector3(2.0, 1.8, 3.2),
		Vector3(2.4, 6.6, 7.2)]], STRUT, 1, true, -1.0))
	parts.append_array(VA._wing_set(-5.6, 2.4, 4.4, -6.2, 1.8, 5.8, 0.6, 0.0, BODY))
	parts.append(VA._fin(-5.4, -8.6, -7.4, -9.0, 6.2, 9.6))
	parts.append_array(VA._gear([Vector3(3.6, -2.8, 0.0), Vector3(3.6, 2.8, 0.0)], 3.0))
	parts.append(VA._box(-7.8, -7.0, -0.35, 0.35, 3.8, 5.4, VA.SOOT))
	parts.append(_spinner(8.6, 0.0, 4.8, 1.0))
	parts.append_array(_prop(Vector3(9.0, 0.0, 4.8), 3.3))
	return {"parts": parts, "air": true,
		"nav": [[Vector3(1.8, -12.0, 8.0), NAV_PORT], [Vector3(1.8, 12.0, 8.0), NAV_STBD],
			[Vector3(-9.0, 0.0, 6.4), NAV_TAIL]],
		"lights": [[Vector3(1.0, 0.0, 5.0), LIT_SMALL]]}

## Bomber: the biggest warplane. Glazed nose, twin engines, a dorsal turret, bomb-bay doors, twin fins. About 33 x 44.
static func _bomber() -> Dictionary:
	var st := [[16.6, 0.9, 1.0, 6.4], [15.4, 2.3, 2.5, 6.4], [12.8, 3.1, 3.3, 6.5], [4.0, 3.3, 3.6, 6.6],
		[-6.0, 2.9, 3.3, 6.8], [-8.0, 2.6, 3.0, 7.0], [-9.6, 2.3, 2.7, 7.2], [-16.2, 0.7, 0.9, 8.2]]
	var body := _fuse(st, false, [CANOPY, CANOPY, BODY, BODY, BODY, VA.FLAG, BODY], BODY)
	for s: float in [-1.0, 1.0]:
		var n := Vector3(0, s, 0)
		# glazed nose frames
		body.marks.append(VA._mk(Vector3(15.2, 2.3 * s, 6.4), Vector3(12.8, 3.2 * s, 6.5), n, P.INK_SOFT))
		body.marks.append(VA._mk(Vector3(14.2, 2.7 * s, 4.6), Vector3(14.2, 2.7 * s, 8.4), n, P.INK_SOFT))
		# bomb-bay doors on the lower flank: a dark panel with a seam
		for e: Array in [[Vector3(5.0, 3.1 * s, 4.0), Vector3(-4.0, 3.0 * s, 4.0)],
				[Vector3(5.0, 3.1 * s, 5.2), Vector3(-4.0, 3.0 * s, 5.2)],
				[Vector3(5.0, 3.1 * s, 4.0), Vector3(5.0, 3.1 * s, 5.2)],
				[Vector3(-4.0, 3.0 * s, 4.0), Vector3(-4.0, 3.0 * s, 5.2)],
				[Vector3(0.5, 3.05 * s, 4.0), Vector3(0.5, 3.05 * s, 5.2)]]:
			body.marks.append(VA._mk(e[0], e[1], n, P.INK_SOFT))
		body.marks.append(VA._mk(Vector3(4.6, 3.2 * s, 4.6), Vector3(-3.6, 3.1 * s, 4.6), n, BODY[1]))
		# waist window
		body.marks.append(VA._mk(Vector3(-5.0, 2.9 * s, 8.0), Vector3(-6.4, 2.8 * s, 8.0), n, GLASS))
	var parts := [body, _bubble(11.6, 7.6, 1.9, 1.5, 10.0), _bubble(2.0, -1.0, 1.4, 1.4, 10.6)]
	parts.append_array(VA._wing_set(6.0, 8.0, 22.0, 3.2, 4.2, 5.0, 1.3, 3.2, BODY))
	for vv: float in [-8.4, 8.4]:
		parts.append(_engine(vv, 11.6, 6.0, 2.2, 13.0, 0.5))
		parts.append(_spinner(11.8, vv, 6.0, 1.1))
		parts.append_array(_prop(Vector3(12.2, vv, 6.0), 4.0))
	parts.append_array(VA._wing_set(-12.0, 3.6, 8.6, -12.8, 2.8, 8.0, 0.8, 0.0, BODY))
	for vv: float in [-8.6, 8.6]:
		var rs := [VA._plan([-11.4, vv - 0.6, -15.4, vv - 0.6, -15.4, vv + 0.6, -11.4, vv + 0.6], 6.8),
			VA._plan([-13.0, vv - 0.45, -15.6, vv - 0.45, -15.6, vv + 0.45, -13.0, vv + 0.45], 13.0)]
		parts.append(VA._part(VA._loft(rs, [VA.FLAG], VA.FLAG), [], 1.0))
	parts.append(VA._rods([[Vector3(0.6, 0.0, 11.6), Vector3(4.6, 0.0, 11.6)]], BARREL, 1, false, 9.5))
	parts.append_array(VA._gear([Vector3(8.6, -8.4, 0.0), Vector3(8.6, 8.4, 0.0)], 4.0))
	parts.append(VA._box(-14.0, -13.0, -0.4, 0.4, 4.6, 5.8, VA.SOOT))
	return {"parts": parts, "air": true,
		"nav": [[Vector3(1.4, -22.0, 6.0), NAV_PORT], [Vector3(1.4, 22.0, 6.0), NAV_STBD],
			[Vector3(-16.6, 0.0, 8.4), NAV_TAIL]],
		"lights": [[Vector3(3.0, 0.0, 6.0), LIT_BIG]]}

## Air transport: a fat cargo body with windows and a big side door, a high wing, twin engines. About 31 x 40.
static func _transport() -> Dictionary:
	var st := [[15.4, 1.4, 1.5, 6.8], [14.0, 3.2, 3.3, 6.9], [10.6, 4.0, 4.3, 7.1], [-4.0, 4.0, 4.3, 7.2],
		[-9.0, 3.0, 3.4, 7.8], [-15.4, 0.9, 1.1, 9.6]]
	var body := _fuse(st, true, [BODY], BODY)
	for s: float in [-1.0, 1.0]:
		var n := Vector3(0, s, 0)
		for k in 5:
			var uu := 7.6 - 2.6 * float(k)
			if uu < -2.0 and uu > -6.5:
				continue
			body.marks.append_array(VA._mrect(Vector3(uu, 4.0 * s, 8.4), Vector3(1.2, 0, 0), Vector3(0, 0, 1.2), n,
				GLASS))
		# the big side door: a dark frame, a darker fill, a family stripe at its sill
		for zz: float in [4.2, 5.2, 6.2, 7.2, 8.2]:
			body.marks.append(VA._mk(Vector3(-2.4, 4.0 * s, zz), Vector3(-6.4, 4.0 * s, zz), n, BODY[1]))
		for e: Array in [[Vector3(-2.2, 4.0 * s, 3.4), Vector3(-2.2, 4.0 * s, 9.4)],
				[Vector3(-6.6, 4.0 * s, 3.4), Vector3(-6.6, 4.0 * s, 9.4)],
				[Vector3(-2.2, 4.0 * s, 9.4), Vector3(-6.6, 4.0 * s, 9.4)]]:
			body.marks.append(VA._mk(e[0], e[1], n, P.INK_SOFT))
		body.marks.append(VA._mk(Vector3(-2.2, 4.0 * s, 3.4), Vector3(-6.6, 4.0 * s, 3.4), n, VA.FLAG[2], true))
		body.marks.append(VA._mk(Vector3(13.0, 3.6 * s, 9.2), Vector3(11.6, 3.9 * s, 9.6), n, GLASS))
	body.marks.append_array(VA._mrect(Vector3(14.2, -2.4, 8.8), Vector3(0, 4.8, 0), Vector3(-0.8, 0, 0.9),
		Vector3(0.6, 0, 0.8), GLASS))
	var parts := [body]
	parts.append_array(VA._wing_set(5.6, 7.0, 20.0, 4.0, 4.2, 11.4, 1.2, 3.4, BODY))
	for vv: float in [-8.2, 8.2]:
		parts.append(_engine(vv, 10.6, 9.8, 2.0, 11.0, 2.0))
		parts.append(_spinner(10.8, vv, 9.8, 1.0))
		parts.append_array(_prop(Vector3(11.2, vv, 9.8), 3.8))
	parts.append_array(VA._wing_set(-11.4, 4.0, 8.0, -12.8, 2.8, 9.4, 0.8, 0.0, BODY))
	parts.append(VA._fin(-10.4, -15.2, -13.6, -15.8, 10.0, 18.0))
	parts.append_array(VA._gear([Vector3(1.0, -4.2, 0.0), Vector3(1.0, 4.2, 0.0), Vector3(12.4, 0.0, 0.0)], 3.6))
	return {"parts": parts, "air": true,
		"nav": [[Vector3(2.0, -20.0, 12.4), NAV_PORT], [Vector3(2.0, 20.0, 12.4), NAV_STBD],
			[Vector3(-15.8, 0.0, 10.0), NAV_TAIL]],
		"lights": [[Vector3(3.0, 0.0, 8.0), LIT_BIG]]}

# --- Night --------------------------------------------------------------------------------------------------

## Adds the night set to a baked facing look: "glow" (nav lights and lit windows, the port lamps' style) and
## "lights" (the grade's pools, offsets from the anchor).
static func _night(lk: Dictionary, m: Dictionary, fi: int) -> void:
	var ang := float(fi) * PI / 4.0
	var ca := cos(ang)
	var sa := sin(ang)
	var body: Image = lk.img
	var org := Vector2(lk.org)
	var g := Px.img(body.get_width(), body.get_height())
	var u := body.get_used_rect()
	for y in range(u.position.y, u.end.y):
		for x in range(u.position.x, u.end.x):
			var c := body.get_pixel(x, y)
			if c.a > 0.99 and absf(c.r - GLASS.r) < 0.01 and absf(c.g - GLASS.g) < 0.01 and absf(c.b - GLASS.b) < 0.01:
				g.set_pixel(x, y, P.FIRE[4] if (x + y) % 3 == 0 else P.FIRE[3])
	for e: Array in m.get("nav", []):
		var s := VA._scr(e[0], ca, sa) + org
		var col: Color = e[1]
		var ci := Vector2i(floori(s.x), floori(s.y))
		Px.ellipse(g, ci.x + 0.5, ci.y + 0.5, 4.0, 3.5, Color(col, 0.16))
		Px.ellipse(g, ci.x + 0.5, ci.y + 0.5, 2.2, 2.0, Color(col, 0.38))
		for d: Vector2i in [Vector2i(-1, 0), Vector2i(1, 0), Vector2i(0, -1), Vector2i(0, 1)]:
			Px.put(g, ci.x + d.x, ci.y + d.y, Color(col, 0.85))
		Px.put(g, ci.x, ci.y, col.lerp(Color.WHITE, 0.55))
	var lights := []
	for e: Array in m.get("lights", []):
		var lit: Array = e[1]
		lights.append([VA._scr(e[0], ca, sa), float(lit[0]), float(lit[1])])
	lk["glow"] = g
	lk["lights"] = lights

# --- Crash --------------------------------------------------------------------------------------------------

## Burn a facing (army_vehicles._char's rule): opaque pixels to AV.WRECK tones by brightness with a little grain,
## translucent ones (the prop discs) dropped, then a few embers in the wreck.
static func _char(im: Image, f: int) -> void:
	var w := im.get_width()
	var h := im.get_height()
	for y in h:
		for x in w:
			var c := im.get_pixel(x, y)
			if c.a < 0.5:
				if c.a > 0.0:
					im.set_pixel(x, y, Color(0, 0, 0, 0))
				continue
			var l := c.r * 0.3 + c.g * 0.59 + c.b * 0.11
			var j := clampi(int(l * 6.0) + (1 if Px.hash3(x, y, 17) % 11 == 0 else 0), 0, 4)
			im.set_pixel(x, y, AV.WRECK[j])
	for k in 9:
		var x := roundi(Px.rand01(k, f, 73) * float(w - 1))
		var y := roundi(Px.rand01(k, f, 79) * float(h - 1))
		if Px.get_a(im, x, y) > 0.5 and Px.get_a(im, x, y - 1) > 0.5 and im.get_pixel(x, y) != P.INK:
			Px.put(im, x, y, P.FIRE[3] if k % 2 == 0 else P.EMBER)
			Px.put(im, x, y - 1, P.FIRE[4] if k % 3 == 0 else P.FIRE[2])
