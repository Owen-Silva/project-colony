extends SceneTree
## The first landing on a planet, step by step at the pace of play (lane space-wire), for the first SL_PLANETS planets of the
## home system: once made in the landing turn, once by a worker on the way (Rest.ahead).
##   godot --headless --path . -s tools/space_land_bench.gd     env: SL_HOME (100 people at home) SL_PLANETS (4)
## Lines:  SPL parts planet= world= p0= find= civs= rest= join= (ms, on the main thread; rest = the turn's part of new_planet)
##         SPL landing planet= ahead= turn_ms= next_ms= (worst of the 60 steps after) flight_ms= (worst before) hash_ms= dry=
##         SPL OK|BAD worst turn with a worker, against 100 ms

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Commands = preload("res://sim/commands.gd")
const Universe = preload("res://sim/space/universe.gd")
const Rest = preload("res://sim/space/rest.gd")
const Landing = preload("res://sim/space/landing.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const Town = preload("res://tools/bigtown_bench.gd")
const F = preload("res://tests/test_space_flights.gd")

func _init() -> void:
	var ok = _main()
	quit(0 if ok is bool and ok else 1)

func _main() -> bool:
	var g := F._game()
	var u = g[0]
	Town._build_town(u.home.player(0).colony, _env("SL_HOME", 100))
	var worst := 0.0
	var n := 0
	for id: int in _planets(u, _env("SL_PLANETS", 4)):
		_parts(u, id)
		var spots: Array = u.good_spots(id, 0)
		if spots.is_empty():
			print("SPL planet=%d has no place to land" % id)
			continue
		var text := SaveSystem.to_json(u, 1)
		for ahead in [false, true]:
			var w = Universe.new()
			if SaveSystem.from_json(text, w) != "":
				print("SPL BAD load")
				return false
			_pieces(text, id, spots[0], ahead)
			var ms := _land(w, g[1], id, spots[0], ahead)
			if ms < 0.0:
				return false
			if ahead:
				worst = maxf(worst, ms)
				n += 1
	print("SPL %s worst landing turn with a worker %.1f ms, %d planets" % ["OK" if n > 0 and worst < 100.0 else "BAD", worst, n])
	return n > 0 and worst < 100.0

func _planets(u, n: int) -> Array:
	var out: Array = [u.target()]
	for id in range(1, 40):
		if out.size() < n and id != out[0] and u.gal().has_body(id) and u.can_make(id):
			out.append(id)
	return out.slice(0, n)

func _parts(u, id: int) -> void:
	var b: Dictionary = u.gal().body(id)
	var ms: Array = [Time.get_ticks_usec()]
	var w = Sim.World.new(int(b.seed), 2, PackedByteArray(), b.params)
	ms.append(Time.get_ticks_usec())
	Sim.Player._ocean_cache.clear()
	var p: Vector2i = Sim.Player.land_point(int(b.seed), 0, w.gen)
	ms.append(Time.get_ticks_usec())
	var spot: Vector2i = Landing.find(w, p.x, p.y).spot
	ms.append(Time.get_ticks_usec())
	if spot.x >= 0:
		Sim.Civs.new().setup_new(int(b.seed), w, spot)
	ms.append(Time.get_ticks_usec())
	var made: Dictionary = Sim.planet_ground(int(b.seed), (b.params as Dictionary).duplicate(true))
	ms.append(Time.get_ticks_usec())
	u.make_body(id, made)
	ms.append(Time.get_ticks_usec())
	var d := range(6).map(func(i): return (ms[i + 1] - ms[i]) / 1000.0)
	print("SPL parts planet=%d world=%.1f p0=%.1f find=%.1f civs=%.1f rest=%.1f all_of_it=%.1f" % [id, d[0], d[1], d[2], d[3], d[5], d[4]])

## The landing turn cut in pieces, on a planet made before; near = the land around the place is made too.
func _pieces(text: String, id: int, at: Vector2i, near: bool) -> void:
	var u = Universe.new()
	SaveSystem.from_json(text, u)
	var b: Dictionary = u.gal().body(id)
	var made: Dictionary = Sim.planet_ground(int(b.seed), (b.params as Dictionary).duplicate(true))
	if near:
		Sim.ground_near(made, at)
	var ms: Array = [Time.get_ticks_usec()]
	var n: Array = [made.world.cached_count()]
	var s = u.make_body(id, made)
	var act := func(): ms.append(Time.get_ticks_usec()); n.append(s.world.cached_count())
	act.call()
	u.add_body(id, s)
	u.join_in(id)
	act.call()
	var rep: Dictionary = Landing.report(s, at.x, at.y, null)
	act.call()
	F.Manifest._found(s, s.player(0), at)
	act.call()
	s.step()
	act.call()
	s.step()
	act.call()
	var d := range(6).map(func(i): return "%.1f/%d" % [(ms[i + 1] - ms[i]) / 1000.0, n[i + 1] - n[i]])
	print("SPL pieces planet=%d near=%s ok=%s (ms/chunks) make=%s join=%s report=%s found=%s step1=%s step2=%s" % ([id, near, rep.ok] + d))

func _land(u, pad: int, id: int, at: Vector2i, ahead: bool) -> float:
	Rest.ahead = ahead
	Landing._water_known.clear()                 # as on the friend's machine, which never looked at the landing map
	Sim.Player._ocean_cache.clear()
	F._do(u, Commands.space_load(0, pad, {"hero": true, "people": F._people(u, 2), "goods": [[Defs.Res.BREAD, 60]]}))
	F._do(u, Commands.space_launch(0, pad, id, at.x, at.y))
	if u.fleet.rows.is_empty():
		print("SPL BAD planet=%d: nothing loaded: '%s'" % [id, u.why_launch(0, pad, id)])
		return -1.0
	var r: Dictionary = u.fleet.rows[0]
	if int(r.to) != id:                          # too far for this rocket: the bench sends it all the same
		print("SPL planet=%d: '%s', sent anyway" % [id, u.why_launch(0, pad, id)])
		u.fleet.launch(int(r.id), id, u.tick, 150)
		r = u.fleet.ship(int(r.id))
		r.at = [at.x, at.y]
	r.t1 = u.tick + 150
	var worst := [0, 0, 0]                       # the flight, the landing turn, after
	for i in 260:
		var had: bool = u.bodies.has(id)
		var t := Time.get_ticks_usec()
		u.step()
		t = Time.get_ticks_usec() - t
		var k := 2 if had else 1 if u.bodies.has(id) else 0
		worst[k] = maxi(worst[k], t)
		OS.delay_usec(maxi(0, 33333 - t))
	if not u.bodies.has(id) or u.population(0, id) != 2:
		print("SPL BAD planet=%d ahead=%s: not landed (%d), there=%s at=%s ships=%s last=%s" % [id, ahead, u.population(0, id),
			u.bodies.has(id), at, u.fleet.rows, u.home.events.slice(-4)])
		return -1.0
	var h := Time.get_ticks_usec()
	u.bodies[id].state_hash()
	h = Time.get_ticks_usec() - h
	print("SPL landing planet=%d ahead=%s turn_ms=%.1f next_ms=%.1f flight_ms=%.1f hash_ms=%.1f dry=%s" % [id, ahead,
		worst[1] / 1000.0, worst[2] / 1000.0, worst[0] / 1000.0, h / 1000.0, not Landing.has_water(u.bodies[id].world.gen)])
	return worst[1] / 1000.0

func _env(k: String, d: int) -> int:
	var v := OS.get_environment(k)
	return int(v) if v != "" else d
