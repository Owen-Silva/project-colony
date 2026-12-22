extends "res://tools/trailer/shot_base.gd"
## Lane trailer: a shot that plays in the grown town (tools/trailer/town.gd), the same town for the same --seed / --plan.

const Town = preload("res://tools/trailer/town.gd")
const AD = preload("res://sim/army/army_defs.gd")
var town
var home: Vector2i

func grow(people := 110, spread_ticks := 2400) -> void:
	main.prefs.citizens = false
	land(int(arg("seed", 4242)), {"world_type": "sandbox", "sandbox_start": "empty", "instant_build": true})
	home = col.home
	town = Town.new(sim, home, int(arg("plan", 7)))
	note("harbour at %s" % town.port("harbour", home, 40))
	if arg("airport") != "":
		note("airport at %s" % town.port("airport", home + Vector2i(int(arg("ax", 0)), int(arg("ay", -24))), 34))
	town.plan(int(arg("streets", 99)))
	town.build(int(arg("people", people)))
	note("town sites=%d missed=%d streets=%d people=%d" % [town.sites.size(), town.missed, town.runs.size(), col.agents.size()])
	reveal(home, 90)
	hero_to(Vector2(home) + Vector2(0, 60))
	sim.day_time = int(Defs.DAY_TICKS * 0.1)
	for k in ceili(spread_ticks / 400.0):          # let the town spread out and get to work
		run(400)
		town.staff()
	calm()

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

func ships(kind: String, at: Array, fac: int = AD.Faction.PLAYER) -> int:
	var a = sim.army
	var sq: int = a.squads.create(fac)
	for p in at:
		var u: int = a.spawn_ship(kind, fac, w(p).x, p.y, sq)
		if u < 0:
			note("no water for %s at %s" % [kind, p])
	return sq

func order(sqs: Array, op: String, to: Vector2i) -> void:
	sim.enqueue(Commands.army_order(sim.tick, sqs, op, w(to).x, to.y))
