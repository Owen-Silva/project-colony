extends "res://tools/trailer/shot_base.gd"
## Lane trailer: a shot that plays in the grown town (tools/trailer/town.gd), the same town for the same --seed / --plan.

const Town = preload("res://tools/trailer/town.gd")
const AD = preload("res://sim/army/army_defs.gd")
var town
var home: Vector2i
var era := 1
var fires := 6               # camp fires at the street corners
var crew := 7                # homes the idle people build while the camera looks
var focus := Vector2(0, 0)   # tiles from home: where the camera will look

## Ground the town may not use (Rect2i, world tiles); asked after landing.
func keep_free() -> Array:
	return []

func grow(people := 0, spread_ticks := 2400) -> void:
	main.prefs.citizens = false
	land(int(arg("seed", 4242)), {"world_type": "sandbox", "sandbox_start": "empty", "instant_build": true})
	home = col.home
	town = Town.new(sim, home, int(arg("plan", 7)))
	note("harbour at %s" % town.port("harbour", home, 40))
	if arg("airport") != "":
		airport(home + Vector2i(int(arg("ax", -34)), int(arg("ay", -20))))
	var e := int(arg("era", era))
	var thin := float(arg("thin", 0.3))            # people clear the wood they live in; clumps stay
	if thin < 1.0:
		field(Rect2i(home - Vector2i(30, 18), Vector2i(60, 36)), thin)
	town.fires = int(arg("fires", fires))
	town.plan(int(arg("streets", 99)), keep_free(), e > 1)
	town.hold(int(arg("crew", crew)), Vector2(home) + focus)
	town.build(int(arg("people", people)))
	set_era(e)
	note("town sites=%d missed=%d streets=%d people=%d" % [town.sites.size(), town.missed, town.runs.size(), col.agents.size()])
	reveal(home, 90)
	hero_to(Vector2(home) + Vector2(0, 60))
	sim.day_time = int(Defs.DAY_TICKS * 0.1)
	for k in ceili(spread_ticks / 400.0):          # let the town spread out and get to work
		run(400)
		town.staff()
	col.instant_build = false
	town.open_later()
	for q in [[-29, -16, -11, 16], [12, -16, 26, 16]]:      # idle hands go to the woods, not round the crate
		work_area("chop", home + Vector2i(q[0], q[1]), home + Vector2i(q[2], q[3]))
	run(int(arg("head", 500)))                   # the crews are on their way with the first loads
	calm()

## An airport near `near`: a field is cleared for the runway when the wood leaves no room. Building id, 0 = none.
func airport(near: Vector2i) -> int:
	var at: Vector2i = town.port("airport", near, 14)
	if at.x < 0:
		for k in 300:
			var p := near + Vector2i((Vector2.from_angle(k * 0.7) * sqrt(float(k)) * 1.6).round())
			var ok := true
			for y in range(-1, 13):
				for x in range(-1, 4):
					var q := p + Vector2i(x, y)
					ok = ok and (terrain(q.x, q.y) == T.GRASS or terrain(q.x, q.y) in GROWN) and not town.occ.has(q) and not town.road.has(q)
			if ok:
				field(Rect2i(p - Vector2i(1, 1), Vector2i(5, 14)), 0.0)
				at = town.port("airport", p + Vector2i(1, 6), 4)
				if at.x >= 0:
					break
	note("airport at %s" % at)
	return int(town.port_ids.get("airport", 0)) if at.x >= 0 else 0

## Dry tiles along the main street on side `s` (1 east, -1 west) of home.
func land_on(s: int) -> int:
	var n := 0
	for x in range(0, 60):
		var p := w(home + Vector2i(s * x, 2))
		n += 1 if Defs.is_passable(terrain(p.x, p.y)) else 0
	return n

## No storm during a shot (weather is not what the shot is about).
func calm() -> void:
	sim.storm_t = 0
	sim.storm_next = sim.tick + 30 * 3600

func at_day(d: float) -> void:
	sim.day_time = int(Defs.DAY_TICKS * d)

func w(p: Vector2i) -> Vector2i:
	return Vector2i(posmod(p.x, Defs.WORLD_W), clampi(p.y, 0, Defs.WORLD_H - 1))

func wet(p: Vector2i) -> bool:
	return terrain(p.x, p.y) == T.WATER

## The longest straight all-water line out of `from` (8 directions x offsets), at most `most` tiles. The far end.
func sea_lane(from: Vector2i, most := 60) -> Vector2i:
	var best := from
	var bl := 0
	for k in 48:
		var d := Vector2.from_angle(TAU * k / 48.0)
		var n := 0
		while n < most:
			var p := from + Vector2i((d * float(n + 1)).round())
			if not wet(p):
				break
			n += 1
		if n > bl:
			bl = n
			best = from + Vector2i((d * float(n)).round())
	return best

# --- army: dev spawns through the game's own command (army_spawn), orders through army_order ------------------------
func squad(kind: String, n: int, at: Vector2i, cols: int, gap := 1, fac: int = AD.Faction.PLAYER, face := 0) -> int:
	var a = sim.army
	var sq: int = a.squads.create(fac)
	for i in n:
		var p := w(at + Vector2i((i % cols) * gap, (i / cols) * gap))
		if not Defs.is_passable(terrain(p.x, p.y)):
			continue
		var u: int = a.spawn(kind, fac, p.x * AD.SUB + AD.SUB / 2, p.y * AD.SUB + AD.SUB / 2, sq)
		if u >= 0:
			a.face[u] = face
	return sq

## The same, but men walking or fighting in the open: spread at random over a w x h box round `c`, `gap` tiles apart at least.
func spread(kind: String, n: int, c: Vector2, box: Vector2, gap: float, fac: int = AD.Faction.PLAYER, form: int = AD.Form.LOOSE) -> int:
	var a = sim.army
	var sq: int = a.squads.create(fac)
	var rng := RandomNumberGenerator.new()
	rng.seed = hash([kind, n, c - Vector2(home)])
	var at: Array = []
	for t in n * 40:
		if at.size() >= n:
			break
		var p := c + Vector2(rng.randf_range(-0.5, 0.5) * box.x, rng.randf_range(-0.5, 0.5) * box.y)
		var q := w(Vector2i(p.floor()))
		if not Defs.is_passable(terrain(q.x, q.y)) or at.any(func(o): return o.distance_to(p) < gap):
			continue
		at.append(p)
		a.spawn(kind, fac, posmod(int(p.x * AD.SUB), Defs.WORLD_W * AD.SUB), int(p.y * AD.SUB), sq)
	a.squads.form[sq] = form
	return sq

func ships(kind: String, at: Array, fac: int = AD.Faction.PLAYER) -> int:
	var a = sim.army
	var sq: int = a.squads.create(fac)
	for p in at:
		var u: int = a.spawn_ship(kind, fac, w(p).x, p.y, sq)
		if u < 0:
			note("no water for %s at %s" % [kind, p])
	return sq

const WaterWay = preload("res://sim/transport/water_route.gd")

## A sea route the game accepts, [] = none.
func sea_way(a: Vector2i, b: Vector2i, deep := true) -> Array:
	var p = WaterWay.plan(sim.world, w(a), w(b), deep, 400)
	return p.result if p.done and p.result.size() >= 2 else []

## The water tile nearest to `p` with water all round it (room for a ship). (-1, -1) = none within `r`.
func open_water(p: Vector2i, r := 24) -> Vector2i:
	var best := Vector2i(-1, -1)
	var bd := INF
	for y in range(p.y - r, p.y + r + 1):
		for x in range(p.x - r, p.x + r + 1):
			var d := Vector2(x - p.x, y - p.y).length()
			if d < bd and wet(Vector2i(x, y)) and wet(Vector2i(x - 2, y)) and wet(Vector2i(x + 2, y)) and wet(Vector2i(x, y - 2)) \
					and wet(Vector2i(x, y + 2)):
				bd = d
				best = Vector2i(x, y)
	return best

func order(sqs: Array, op: String, to: Vector2i) -> void:
	sim.enqueue(Commands.army_order(sim.tick, sqs, op, w(to).x, to.y))
