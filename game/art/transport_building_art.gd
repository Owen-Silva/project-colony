extends RefCounted
## v0.2.3 transport art (lane v023-art-tr): where everything sits on the port buildings (dock, harbour, airport).
## Pure layout + runtime helpers, no drawing: game/art/recipes/transport.gd draws from layout(), colony_view picks
## the sprite with key_for(water_side(..)) and hangs the flag / night glows / lamp lights from the same numbers,
## so art and game never disagree.
##
## Canvas convention (as buildings.gd): footprint rect F inside a canvas with MARGIN px left/right, above and
## below; origin = bottom-centre of the footprint (F.x + F.w/2, F.end.y - 1). Images are cropped to their used
## rect when added (the origin moves with the crop, so every offset below is relative to the origin).
##
## Dock and harbour face the water: one variant per water side, picked like the sim picks it
## (colony.gd transport_site: the first side 0 N, 1 S, 2 W, 3 E whose outside tiles are all water). The plain
## name ("building/dock") is the south variant (also the fallback with no world), the others add ".n" ".w" ".e".
## Local frame per variant: u runs along the water edge, v inland from it (v < 0 = over the water).
##   building/dock[.n|.w|.e] (+ .shadow, .glow)      wooden plank quay + finger pier, shed, crates, lamp
##   building/harbour[.n|.w|.e] (+ .shadow, .glow)   stone quay, crane rails + iron crane, warehouse, lamps
##   building/airport (+ .shadow, .glow, .beacon)    apron, terminal, control tower, windsock, floodlight
##   building/airport.rw_n / .rw / .rw_s (+ .glow)    runway rows 0 / 1-7 / 8: 52 x 32, origin (26, 0),
##                                                    children of the airport's .shadow sprite (runway_parts)
## Flags: each port carries a bare wooden pole (civic_jobs.gd convention: flag_pole = the pole-top pixel, top
## of the right wood column, relative to the origin; colony_view.flag_spot returns it with height 0).

const Defs = preload("res://sim/defs.gd")

const KINDS := ["dock", "harbour", "airport"]
const SIDES := ["n", "s", "w", "e"]
const SIZE := {"dock": Vector2i(2, 3), "harbour": Vector2i(4, 4), "airport": Vector2i(3, 12)}
## [left/right, above, below] canvas px around the footprint.
const MARGIN := {"dock": [26, 46, 32], "harbour": [34, 66, 28], "airport": [12, 72, 6]}

## Prop anchors shared by the recipe and the game. Lantern centre relative to a lamp's foot.
const LAMP_HEAD := {"lamp_wood": Vector2i(0, -19), "lamp_iron": Vector2i(0, -23), "flood": Vector2i(0, -31)}
## Night light pools (the grade shader's lights): [radius tiles, strength] per lamp prop.
const LAMP_LIGHT := {"lamp_wood": [2.2, 0.70], "lamp_iron": [2.6, 0.75], "flood": [3.4, 0.80]}
## Flag pole height (px from the foot to the pole top) per kind.
const FLAG_H := {"dock": 46, "harbour": 70, "airport": 50}
## Runway: [sprite name, footprint row]; rows 9-11 are the apron inside building/airport.shadow.
const RUNWAY_ROWS := 9
## Tower beacon centre relative to the tower foot (blinks at night, building/airport.beacon).
const BEACON := Vector2i(0, -75)

## Water side of a dock/harbour at (x, y) with footprint s, as sim/colony.gd transport_site picks it:
## 0 N, 1 S, 2 W, 3 E; 1 (south) when none is all water or there is no world.
static func water_side(world, x: int, y: int, s: Vector2i) -> int:
	if world == null:
		return 1
	var wx := posmod(x, Defs.WORLD_W)
	for sd in 4:
		var all_w := true
		for t: Vector2i in _side_tiles(wx, y, s, sd):
			if world.tile(t.x, t.y) != Defs.Terrain.WATER:
				all_w = false
				break
		if all_w:
			return sd
	return 1

static func _side_tiles(x: int, y: int, s: Vector2i, side: int) -> Array:
	var out: Array = []
	if side < 2:
		var ty := y - 1 if side == 0 else y + s.y
		for i in s.x:
			out.append(Vector2i(posmod(x + i, Defs.WORLD_W), ty))
	else:
		var tx := posmod(x - 1 if side == 2 else x + s.x, Defs.WORLD_W)
		for j in s.y:
			out.append(Vector2i(tx, y + j))
	return out

## Sprite name of a finished port for a water side (the airport has one look).
static func key_for(kind: String, sd: int) -> String:
	if kind == "airport" or sd == 1:
		return "building/" + kind
	return "building/%s.%s" % [kind, SIDES[clampi(sd, 0, 3)]]

## Every port sprite name (building art only, no .shadow / .glow).
static func keys() -> Array:
	var out: Array = []
	for k in ["dock", "harbour"]:
		for sd in 4:
			out.append(key_for(k, sd))
	out.append("building/airport")
	return out

## [kind, water side] of a port sprite name.
static func parse(key: String) -> Array:
	var parts := key.trim_prefix("building/").split(".")
	var kind := parts[0]
	var sd := 1
	if parts.size() > 1:
		sd = SIDES.find(parts[1])
	return [kind, sd]

## [[sprite name, footprint row], ...] of the runway pieces (rows 0 .. RUNWAY_ROWS - 1).
static func runway_parts() -> Array:
	var out: Array = []
	for r in RUNWAY_ROWS:
		var n := "building/airport.rw"
		if r == 0:
			n = "building/airport.rw_n"
		elif r == RUNWAY_ROWS - 1:
			n = "building/airport.rw_s"
		out.append([n, r])
	return out

## Where a runway piece sits under the airport's foot (local px of the .shadow sprite).
static func runway_pos(row: int) -> Vector2:
	return Vector2(0, -(SIZE["airport"].y - row) * 32 + 1)

# --- Layout ---------------------------------------------------------------------------------------------

## Local (u along the water, v inland) -> canvas px for water side sd and footprint rect f.
static func lp(sd: int, f: Rect2i, u: int, v: int) -> Vector2i:
	match sd:
		0:
			return Vector2i(f.position.x + u, f.position.y + v)
		1:
			return Vector2i(f.position.x + u, f.end.y - 1 - v)
		2:
			return Vector2i(f.position.x + v, f.position.y + u)
		_:
			return Vector2i(f.end.x - 1 - v, f.position.y + u)

## Local rect (u..u+w-1, v..v+h-1) -> canvas rect.
static func lrect(sd: int, f: Rect2i, u: int, v: int, w: int, h: int) -> Rect2i:
	var a := lp(sd, f, u, v)
	var b := lp(sd, f, u + w - 1, v + h - 1)
	return Rect2i(mini(a.x, b.x), mini(a.y, b.y), absi(b.x - a.x) + 1, absi(b.y - a.y) + 1)

## Canvas layout of a port variant: {"canvas": size, "frame": footprint rect, "origin", "L" (edge length),
## "D" (depth), "props": [[prop, canvas foot, param], ...]}. Props: shed, warehouse, crane (param = jib dir -1/+1),
## crates, barrels, bollard, lamp_wood, lamp_iron, flood, flag (param = pole height), terminal, tower, windsock.
static func layout(kind: String, sd: int) -> Dictionary:
	var sz: Vector2i = SIZE[kind]
	var m: Array = MARGIN[kind]
	var f := Rect2i(m[0], m[1], sz.x * 32, sz.y * 32)
	var canvas := Vector2i(f.size.x + 2 * int(m[0]), int(m[1]) + f.size.y + int(m[2]))
	var o := Vector2i(f.position.x + f.size.x / 2, f.end.y - 1)
	var ns := sd < 2
	var L := f.size.x if ns else f.size.y
	var D := f.size.y if ns else f.size.x
	var p: Array = []
	match kind:
		"dock":
			var shed := lp(sd, f, L / 2, D - 20) if ns else lp(sd, f, 30, D - 22)
			p.append(["shed", shed, 0])
			p.append(["flag", shed + Vector2i(-24 if sd != 3 else 24, 3), FLAG_H.dock])
			p.append(["lamp_wood", lp(sd, f, 4, 3), 0])
			p.append(["bollard", lp(sd, f, 36, 1), 0])
			p.append(["bollard", lp(sd, f, 58, 1), 0])
			if ns:
				p.append(["crates", lp(sd, f, 46, 30), 0])
				p.append(["barrels", lp(sd, f, 14, 34), 0])
			else:
				p.append(["crates", lp(sd, f, 52, 28), 0])
				p.append(["barrels", lp(sd, f, 80, 36), 0])
		"harbour":
			var wh := lp(sd, f, 40, 98) if ns else lp(sd, f, 44, 96)
			p.append(["warehouse", wh, 0])
			p.append(["flag", wh + Vector2i(36 if sd == 3 else -36, 3), FLAG_H.harbour])
			p.append(["crane", lp(sd, f, 88, 14), 1 if sd == 3 else -1])
			p.append(["lamp_iron", lp(sd, f, 6, 4), 0])
			p.append(["lamp_iron", lp(sd, f, L - 7, 4), 0])
			for u in [24, 62, 112]:
				p.append(["bollard", lp(sd, f, u, 1), 0])
			# west/east quays: the crane's tower runs up the picture over u 8..88, so the crate stack sits
			# below its foot (clear of the crane) instead of behind its cab
			p.append(["crates", lp(sd, f, 30, 26) if ns else lp(sd, f, 118, 40), 0])
			p.append(["barrels", lp(sd, f, 66, 34), 0])
		"airport":
			var fx := f.position.x
			var fy := f.position.y
			p.append(["terminal", Vector2i(fx + 17, fy + 338), 0])
			p.append(["tower", Vector2i(fx + 80, fy + 344), 0])
			p.append(["windsock", Vector2i(fx + 6, fy + 300), 0])
			p.append(["flag", Vector2i(fx + 90, fy + 380), FLAG_H.airport])
			p.append(["flood", Vector2i(fx + 4, fy + 381), 0])
	return {"canvas": canvas, "frame": f, "origin": o, "L": L, "D": D, "props": p}

## Pole top of the port's flag, relative to the origin (pixel convention of civic_jobs.gd FLAG_POLE).
static func flag_pole(key: String) -> Vector2i:
	var ks := parse(key)
	var lay := layout(ks[0], ks[1])
	for pr: Array in lay.props:
		if pr[0] == "flag":
			return (pr[1] as Vector2i) + Vector2i(0, -int(pr[2])) - (lay.origin as Vector2i)
	return Vector2i(0, -32)

## Night light pools of a port: [[offset from the origin (Vector2), radius tiles, strength], ...].
static func lamps(key: String) -> Array:
	var ks := parse(key)
	var lay := layout(ks[0], ks[1])
	var out: Array = []
	for pr: Array in lay.props:
		if LAMP_HEAD.has(pr[0]):
			var l: Array = LAMP_LIGHT[pr[0]]
			out.append([Vector2((pr[1] as Vector2i) + (LAMP_HEAD[pr[0]] as Vector2i) - (lay.origin as Vector2i)), l[0], l[1]])
	return out

## Canvas position of a prop's foot (first match) or (-1, -1).
static func prop_foot(lay: Dictionary, prop: String) -> Vector2i:
	for pr: Array in lay.props:
		if pr[0] == prop:
			return pr[1]
	return Vector2i(-1, -1)
