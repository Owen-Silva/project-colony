extends RefCounted
## v0.2.2 transport (lane v022-tr-core, plan lane C): lines (standing routes port A to port B), reason codes and the
## player-facing reason texts, and the fallback water validator used until sim/transport/water_route.gd (lane
## v022-tr-water) merges. The sim never plans a water route: the client plans it (WaterRoute), the command carries
## the waypoints and the sim only validates them here, at creation, at every departure and every RECHECK ticks.

const Defs = preload("res://sim/defs.gd")
const DT = preload("res://sim/transport/defs_transport.gd")
const Vessel = preload("res://sim/transport/vessel.gd")
const AirRoute = preload("res://sim/transport/air_route.gd")
const WaterRoute = preload("res://sim/transport/water_route.gd")

# --- Reason codes (1-5 are WaterRoute's own numbers, passed through) -----------------------------------------------
const R_OK := 0
const R_NO_WATER := 1
const R_FAR := 2
const R_BLOCKED := 3
const R_NODRAFT := 4
const R_TAMPERED := 5
const R_NO_PORT := 10
const R_SAME := 11
const R_KIND := 12
const R_NO_FUEL := 13
const R_PORT_FULL := 14
const R_DEST_FULL := 15
const R_NOT_YOURS := 16
const R_AIR_FAR := 17
const R_LINES := 18
const R_BERTHS := 19
const R_COST := 20
const R_NO_VESSEL := 21
const R_HERO_FAR := 22
const R_NO_LINE := 23
const R_GIFT := 24
const R_THEIR_PORT := 25
const R_LIGHT := 26
const R_ABOARD := 27
const R_MODE := 28
const R_STORE_FULL := 29        # a stock-side port: the colony storage is full ("waiting to unload")
# v023-freight3: a linked vessel's trip could not be booked with the freight economy (sim/econ/freight.gd book_line).
const R_FREIGHT_CAP := 30       # the freight price cap is under this carrier's costs (WHY_CAP)
const R_FREIGHT_COST := 31      # the freight price is under this carrier's costs (WHY_COST)
const R_FREIGHT_COVER := 32     # a town line under the cap, and the town does not cover the loss (WHY_COVER)
const R_FREIGHT_UNPAID := 33    # the town cannot pay the carrier for this load
const R_LAST := 35              # reach-3: taking one vessel off a line that has only this one
const R_NO_CREW := 34           # v023-freight4: a citizens town has not hired this vessel's whole crew yet

## v023-freight4: the honest wait line of a vessel short of crew ("Waiting for crew: 1 of 3").
static func crew_text(have: int, need: int) -> String:
	return "Waiting for crew: %d of %d" % [have, need]

const ST_OK := 0
const ST_BLOCKED := 1

## Player-facing text for a reason code (courier-route style: what is wrong, then what to do). `vkind` = DT.V_* of
## the line or letter (for the limits), 0 = generic.
static func reason_text(code: int, vkind: int = 0) -> String:
	var vd := DT.vdef(vkind)
	var vname := String(vd.get("name", "boat")).to_lower()
	var lim := int(vd.get("range", 400))
	match code:
		R_OK:
			return ""
		R_NO_WATER:
			return "No water between these docks"
		R_FAR:
			if vkind == DT.V_SHIP:
				return "Water route too long for a cargo ship (limit %d): try a closer harbour or a land route" % lim
			return "Water route too long for a barge (limit %d): try a harbour or a land route" % lim
		R_BLOCKED:
			return "Route blocked (a bridge crosses the river here)"
		R_NODRAFT:
			return "Water too shallow for a cargo ship here: use a barge or another route" if vkind == DT.V_SHIP \
				else "Open sea needs a cargo ship: build a harbour"
		R_TAMPERED:
			return "That route is broken: plan it again"
		R_NO_PORT:
			return "That dock is gone"
		R_SAME:
			return "Pick two different docks"
		R_KIND:
			if vkind == DT.V_SHIP:
				return "A cargo ship needs a harbour at both ends"
			if vkind == DT.V_CARGO_PLANE or vkind == DT.V_PASSENGER_PLANE:
				return "A plane needs an airport at both ends"
			return "A barge needs a dock or harbour at both ends"
		R_NO_FUEL:
			return "No fuel in the town store: a refinery makes it"
		R_FREIGHT_CAP:
			return "The freight price cap is below this carrier's costs: raise the cap"
		R_FREIGHT_COST:
			return "Freight pays less than this trip costs: the carrier will not sail"
		R_FREIGHT_COVER:
			return "The freight cap is below this town line's costs and the town does not cover the loss"
		R_FREIGHT_UNPAID:
			return "The town cannot pay the carrier for this load"
		R_NO_CREW:
			return "Waiting for crew: the town has nobody free to hire"
		R_PORT_FULL:
			return "Dock full"
		R_DEST_FULL:
			return "Destination dock full"
		R_STORE_FULL:
			return "Waiting to unload: storage is full"
		R_NOT_YOURS:
			return "That dock belongs to another player"
		R_AIR_FAR:
			return "Too far for a %s (limit %d tiles): build a closer airport or send it by sea" % [vname, lim]
		R_LINES:
			return "Too many lines (limit %d): remove one first" % DT.MAX_LINES
		R_BERTHS:   # navy-n13: the word for the home port's kind (a plane's is an airport, a cargo ship's a harbour)
			return "No free berth at this %s" % ("airport" if bool(vd.get("air", false)) else "harbour" if vkind == DT.V_SHIP else "dock")
		R_COST:
			return "Not enough materials to build the %s" % vname
		R_NO_VESSEL:
			return "No boat at this dock is going there"
		R_HERO_FAR:
			return "Walk to the dock first"
		R_NO_LINE:
			return "That line is gone"
		R_LAST:
			return "The last %s: delete the line instead" % ("plane" if bool(vd.get("air", false)) else "boat")
		R_GIFT:
			return "Gift too big for a %s (limit %d)" % [vname, int(DT.GIFT_CAP.get(_mode_of(vkind), 0))]
		R_THEIR_PORT:
			return "They have no port for that: it goes on foot"
		R_LIGHT:
			return "Planes carry light goods only (bread, wool, cloth, parts)"
		R_ABOARD:
			return "Already aboard"
		R_MODE:
			return "You have no port for that"
	return "Can't do that"

static func _mode_of(vkind: int) -> int:
	for m in DT.MODE_VESSEL:
		if int(DT.MODE_VESSEL[m]) == vkind:
			return int(m)
	return 0

## A line record. pts: Array of Vector2i (water: the validated waypoints a.berth .. b.berth; air: [a, b]).
static func make(id: int, pid: int, a: int, b: int, vkind: int, res: Array, dir: int, pts: Array, op: int) -> Dictionary:
	return {"id": id, "pid": pid, "a": a, "b": b, "v": vkind, "res": res, "dir": dir, "pts": pts,
		"len": Vessel.route_len(pts), "state": ST_OK, "reason": R_OK, "op": op, "rate": 0, "chk": 0}

## Waypoints from a command: [[x, y], ...] -> Array of Vector2i ([] when malformed; x wrapped, y in the map).
static func pts_from_cmd(raw) -> Array:
	var out: Array = []
	if typeof(raw) != TYPE_ARRAY or raw.size() < 2 or raw.size() > 4096:
		return []
	for p in raw:
		if typeof(p) != TYPE_ARRAY or p.size() != 2:
			return []
		if typeof(p[0]) != TYPE_INT and typeof(p[0]) != TYPE_FLOAT:
			return []
		if typeof(p[1]) != TYPE_INT and typeof(p[1]) != TYPE_FLOAT:
			return []
		var y := int(p[1])
		if y < 0 or y >= Defs.WORLD_H:
			return []
		out.append(Vector2i(posmod(int(p[0]), Defs.WORLD_W), y))
	return out

## Does this line carry resource r? (empty filter = everything the vessel may carry)
static func carries(l: Dictionary, r: int) -> bool:
	var vd := DT.vdef(int(l.v))
	if bool(vd.get("light_only", false)) and not DT.is_light(r):
		return false
	var f: Array = l.res
	return f.is_empty() or f.has(r)

## Validate a route for a vessel kind: water through the seam (`water`: validate + length_of), air by range.
static func check_route(world, water, vkind: int, pts: Array) -> int:
	var vd := DT.vdef(vkind)
	if vd.is_empty():
		return R_KIND
	if pts.size() < 2:
		return R_TAMPERED
	if bool(vd.get("air", false)):
		return AirRoute.check(pts[0], pts[pts.size() - 1], vkind)
	if water == null:
		return R_NO_WATER
	return int(water.validate(world, pts, bool(vd.get("deep", false)), int(vd.get("range", 0))))

## The water a remembered answer belongs to: this world, every edit that turns a tile to or from water, every load.
## [] = a world that does not count them (a test's own): nothing may be remembered.
static func water_of(world) -> Array:
	if world.get("water_ver") == null:
		return []
	return [world.get_instance_id(), int(world.water_ver), int(world.load_ver)]

## check_route, remembered for a ship (following a long voyage tile by tile takes some 25 ms, and the same routes are
## asked again and again: Trade._check_water, Transport.line_check). A ship's answer hangs on the points and on which
## tiles are water only, so a remembered answer is always the fresh one. `ok` = points -> answer, `seen` = the water_of
## it was made for; the caller owns both and never saves or hashes them. At most `keep` routes, then it starts afresh.
## `legs` (WaterRoute.LegMemo, or null): the caller's legs, so that after an edit only those near it are followed again.
static func check_kept(world, water, vkind: int, pts: Array, seen: Array, ok: Dictionary, keep: int, legs = null) -> int:
	if vkind != DT.V_SHIP or water != WaterRoute:         # a plane costs nothing; a test's own water is always asked
		return check_route(world, water, vkind, pts)
	var ver := water_of(world)
	if ver.is_empty():
		return check_route(world, water, vkind, pts)
	if ver != seen or ok.size() >= keep:
		seen.assign(ver)
		ok.clear()
	if not ok.has(pts):
		ok[pts.duplicate()] = check_legs(world, water, vkind, pts, legs)
	return int(ok[pts])

## check_route with a ship's legs remembered in `legs`: the same code (last_bad and last_deck are not set).
static func check_legs(world, water, vkind: int, pts: Array, legs) -> int:
	if legs == null or vkind != DT.V_SHIP or water != WaterRoute or water_of(world).is_empty():
		return check_route(world, water, vkind, pts)
	return legs.ask(world, pts, int(DT.vdef(vkind).get("range", 0)))

## Fallback water validator (no water_route.gd yet): every tile along every leg must be WATER (terrain_peek only, so
## a bridge deck, GRAVEL, blocks it); length over max_len = R_FAR. Deep water is never refused (no draught model).
class LegWater:
	extends RefCounted

	func validate(world, pts: Array, _deep_ok: bool, max_len: int) -> int:
		if pts.size() < 2:
			return 5
		for p in pts:
			if typeof(p) != TYPE_VECTOR2I:
				return 5
		if Vessel.route_len(pts) > max_len:
			return 2
		for i in range(1, pts.size()):
			var a: Vector2i = pts[i - 1]
			var b: Vector2i = pts[i]
			var dx := Defs.wrap_dx(b.x, a.x)
			var dy := b.y - a.y
			var n := maxi(absi(dx), absi(dy))
			for k in n + 1:
				var x := a.x + (dx * k / n if n > 0 else 0)
				var y := a.y + (dy * k / n if n > 0 else 0)
				if world.terrain_peek(x, y) != Defs.Terrain.WATER:
					return 3 if k > 0 and k < n else 1
		return 0

	func length_of(_world, pts: Array) -> int:
		return Vessel.route_len(pts)
