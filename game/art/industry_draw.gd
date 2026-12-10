extends RefCounted
## Stage 3 draw helpers (lane s3view) for CanvasItems in the world view: power wires, ore deposit
## decals and badges. Static functions only; call them from a CanvasItem's _draw(). The sprites they
## draw come from game/art/recipes/industry_fx.gd (deposit/<iron|coal>/0..3, fx/wear, icon/*).

const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")
const Defs = preload("res://sim/defs.gd")

const DEPOSIT_VARIANTS := 4
const DEPOSIT_PREFIX := ["", "deposit/iron/", "deposit/coal/", "deposit/saltpeter/", "deposit/oil/"]   # by Defs.Deposit (modern_icons.gd draws the last two)
const SPENT := Color(0.55, 0.55, 0.62, 0.65)                      # used-up deposit modulate

## Points of a sagging wire from `a` to `b` (a parabola, close to a catenary at these spans): the
## middle hangs DOWN (+y) by `sag`; sag < 0 = automatic (6 % of the length, clamped to 2..14).
## Returns segments + 1 points; the first and last are exactly a and b.
static func wire_points(a: Vector2, b: Vector2, sag: float = -1.0, segments: int = 10) -> PackedVector2Array:
	var n := maxi(segments, 1)
	if sag < 0.0:
		sag = clampf(a.distance_to(b) * 0.06, 2.0, 14.0)
	var pts := PackedVector2Array()
	pts.resize(n + 1)
	for i in n + 1:
		var t := float(i) / n
		pts[i] = a.lerp(b, t) + Vector2(0.0, 4.0 * sag * t * (1.0 - t))
	pts[0] = a
	pts[n] = b
	return pts

## Draw one wire from `a` to `b`: an INK line (2 * scale wide) with a 1 * scale dark metal core, so it
## reads as an outlined wire at every zoom. `scale` = screen px per art px; `sag` is in a/b's units
## (< 0 = automatic). Below 1x zoom only the ink line is drawn (1 px), never thinner.
static func draw_wire(ci: CanvasItem, a: Vector2, b: Vector2, scale: float = 1.0, sag: float = -1.0) -> void:
	var segs := clampi(int(a.distance_to(b) / maxf(8.0 * scale, 1.0)), 4, 16)
	var pts := wire_points(a, b, sag, segs)
	ci.draw_polyline(pts, P.INK, maxf(2.0 * scale, 1.0), false)
	if scale >= 1.0:
		ci.draw_polyline(pts, P.METAL[1], maxf(1.0 * scale, 1.0), false)

## Sprite name of the deposit decal on tile (x, y): a deterministic variant per tile (Px.hash3), ""
## for Defs.Deposit.NONE or an unknown kind. Pass the wrapped tile x so the E-W seam matches.
static func deposit_sprite(kind: int, x: int, y: int) -> String:
	if kind <= Defs.Deposit.NONE or kind >= DEPOSIT_PREFIX.size():
		return ""
	return DEPOSIT_PREFIX[kind] + str(Px.hash3(x, y, 7717 + kind) % DEPOSIT_VARIANTS)

## Draw the deposit decal of tile (x, y) centred at `centre` (the tile centre in the CanvasItem's
## space), `scale` = screen px per art px. `art` = the ArtSet (Art.get_set()). `spent` = used up:
## dimmed and cooled (SPENT modulate). Draws nothing for NONE or a missing sprite.
static func draw_deposit(ci: CanvasItem, art, kind: int, x: int, y: int, centre: Vector2, scale: float,
		spent: bool = false) -> void:
	var name := deposit_sprite(kind, x, y)
	if name == "" or not art.has(name):
		return
	_draw_sprite(ci, art, name, centre, scale, SPENT if spent else Color.WHITE)

## Draw any single sprite (fx/wear, an icon/...) with its origin at `centre`, `scale` = screen px per
## art px. Draws nothing if the ArtSet has no such sprite.
static func draw_badge(ci: CanvasItem, art, name: String, centre: Vector2, scale: float) -> void:
	if not art.has(name):
		return
	_draw_sprite(ci, art, name, centre, scale, Color.WHITE)

static func _draw_sprite(ci: CanvasItem, art, name: String, at: Vector2, scale: float, mod: Color) -> void:
	var o := Vector2(art.origin(name)) * scale
	var sz := Vector2(art.size(name)) * scale
	ci.draw_texture_rect(art.tex(name), Rect2(at - o, sz), false, mod)
