extends RefCounted
## A whole attack from orbit, played by orders alone through the real net code: two ships built and fuelled, up, across, the
## warning, the attack, the launcher that hits back, soldiers dropped, the fight on the ground, the pickup, the way home.
## In every phase the game is saved and loaded (the same hash, and the same game a while later), and a friend leaves and comes
## back into a fresh copy of the world, in which the orders of the next phase are then played.
## Every phase prints a line "ORBITPLAY <phase> tick=.. hash=..": the same on Linux and on Windows.

const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const Ships = preload("res://sim/space/ship.gd")
const Flights = preload("res://sim/space/flights.gd")
const Orbit = preload("res://sim/space/orbit.gd")
const Drops = preload("res://sim/space/drops.gd")
const Pad = preload("res://sim/space/pad.gd")
const Universe = preload("res://sim/space/universe.gd")
const Walls = preload("res://sim/army/walls.gd")
const F = preload("res://tests/test_space_flights.gd")
const Rig = preload("res://tests/test_space_pad.gd")
const SS = preload("res://tests/test_space_ship.gd")
const Away = preload("res://tests/test_orbit_away.gd")
const Joined = preload("res://tests/test_orbit_joined.gd")
const TF = preload("res://tests/test_town_fight.gd")
const NetTest = preload("res://tests/test_space_net.gd")

const FIGHTER := Ships.Kind.FIGHTER
const TRANSPORT := Ships.Kind.TRANSPORT
const MEN := 8
const GUARDS := 3
const ROUNDS := 3                    # in the launcher: 1,890 health at the most, the fighter has 2,400
const KIM := 2

var t
var n                               # NetTest.Net: the host is player 0, who attacks; slot 1 is Sam, slot 2 Kim, who only watches
var phases := 0
var out: Array = []                 # the lines printed

# --- The world before anybody plays ------------------------------------------------------------------------------------

## A launch pad with its own power and `crew` workers in player `pid`'s town at home. -> its id
static func _site(s, pid: int, crew: int) -> int:
	var c = s.player(pid).colony
	var p := _clear(s, c, 9, 9)
	var ids: Array = []
	for w in [["launch_pad", 0, 0], ["power_pole", 5, 1], ["coal_generator", 6, 0], ["coal_generator", 8, 0],
			["coal_generator", 6, 2], ["coal_generator", 8, 2]]:
		var b: Dictionary = c._new_building(w[0], posmod(p.x + int(w[1]), Defs.WORLD_W), p.y + int(w[2]))
		c._add_building(b)
		c.debug_complete(int(b.id))
		ids.append(int(b.id))
		if w[0] == "coal_generator":
			c.building(int(b.id))["fuel"] = 1000000
	c.set_workers(ids[0], crew)
	return ids[0]

static func _clear(s, c, w: int, h: int) -> Vector2i:
	for r in range(6, 60):
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if maxi(absi(dx), absi(dy)) != r:
					continue
				var ok := true
				for oy in range(-1, h + 1):
					for ox in range(-1, w + 1):
						ok = ok and s.world.passable(posmod(c.home.x + dx + ox, Defs.WORLD_W), c.home.y + dy + oy)
				if ok:
					return Vector2i(posmod(c.home.x + dx, Defs.WORLD_W), c.home.y + dy)
	return Vector2i(-1, -1)

static func _folk(c, want: int) -> Array:
	var ids: Array = []
	for a in c.agents:
		if ids.size() < want and Flights.Manifest._people_error(c, [int(a.id)], {}) == "" and Flights.Manifest.Families.can_work(a):
			ids.append(int(a.id))
	return ids

## Everything the ships of these kinds are made of, and `more` of each on top, into the town's store.
static func _parts(c, kinds: Array, more: int) -> void:
	for k in kinds:
		for step in Pad.KINDS[k]:
			for e in step["in"]:
				c.stock[int(e[0])] += int(e[1]) * int(step.n)
	for r in Defs.RES_COUNT:
		if int(c.stock[r]) > 0:
			c.stock[r] += more

## -> [universe, the fighter's pad, the transport's pad, planet, the squad]
func _world() -> Array:
	var g := F._game()
	var u = g[0]
	var to: int = g[2]
	var home = u.home
	var c = home.player(0).colony
	Rig._pad(home).erase("rk")
	SS._grow(home, 0, 30)
	var second := _site(home, 0, 0)
	for i in 6:                                  # room for all that is put into the store by hand below
		var p := _clear(home, c, 3, 3)
		var store: Dictionary = c._new_building("warehouse", p.x, p.y)
		c._add_building(store)
		c.debug_complete(int(store.id))
	_parts(c, [FIGHTER, TRANSPORT], 20)
	c.stock[Defs.Res.BREAD] = 2000
	var sq := SS._squad(home, 0, 1, MEN, -1, [0, 1])
	t.check(sq >= 0, "a squad of %d stands in the town" % MEN)
	for id: int in [int(g[1]), second]:          # only now: the squad is made of the first people of the town
		c.set_workers(id, 6)
		t.check(int(c.building(id).workers) == 6, "six work at pad %d: %d" % [id, int(c.building(id).workers)])
	# Sam founds a town on the other planet, by the orders too.
	var sam = home.player(1).colony
	SS._grow(home, 1, 6)
	sam.stock[Defs.Res.BREAD] = 1000
	var pad := _site(home, 1, 0)
	sam.building(pad)["rk"] = {"s": Pad.STEPS.size(), "n": 0}
	F._do(u, Commands.space_load(0, pad, {"hero": true, "people": _folk(sam, 4), "goods": [[Defs.Res.BREAD, 200]]}), 1)
	var at: Vector2i = u.good_spots(to, 1)[0]
	F._do(u, Commands.space_launch(0, pad, to, at.x, at.y), 1)
	t.check(u.fleet.rows.size() == 1, "Sam's ship is off")
	F._arrive(u, 1)
	t.check(u.bodies.has(to) and u.where(1) == to and u.population(1, to) == 4, "Sam has a town there: %d" % u.where(1))
	for s in u.bodies.values():
		s.difficulty = Defs.Difficulty.CHILL
		s._set_difficulty(Defs.Difficulty.CHILL)
		Away._open(s)
	return [u, int(g[1]), second, to, sq]

# --- Playing it --------------------------------------------------------------------------------------------------------

func _u():
	return n.host.uni

func _ship(kind: int) -> Dictionary:
	for r in _u().fleet.rows:
		if int(r.pid) == 0 and int(r.kind) == kind:
			return r
	return {}

## An order of player 0's. What the screen would say against it is checked first.
func _order(body: int, cmd: Dictionary, what: String) -> void:
	if String(cmd.type).begins_with("orbit_"):
		var no: String = _u().orbit_why(0, cmd.duplicate(true))
		t.check(no == "", "%s: allowed: '%s'" % [what, no])
	n.order(0, body, cmd)

func _wait(what: String, ticks: int, until: Callable, say := _pads_say) -> bool:
	var from: int = _u().tick
	var ok: bool = n.run(ticks, func(w): return until.call(w) or w.tick >= from + ticks) and until.call(_u())
	t.check(ok, "%s: after %d ticks%s" % [what, _u().tick - from, "" if ok else say.call()])
	return ok

## The health of ship `id`, 0 = it is lost.
static func _hp(w, id: int) -> int:
	var r: Dictionary = w.fleet.ship(id)
	return 0 if r.is_empty() else Orbit.health(r)

## Sam's guards on planet `id` who still stand.
static func _standing(w, id: int) -> Array:
	var s = w.bodies[id]
	return Joined._men(s, 1).filter(func(i): return s.army.state[i] != Joined.AD.St.DOWNED)

## What the pads of player 0 wait for, for the words of a failed check.
func _pads_say() -> String:
	var c = _u().home.player(0).colony
	var said := ""
	for b in c.buildings:
		if b.kind == Pad.KIND:
			said += "; pad %d: %s, %d workers, '%s'" % [int(b.id), b.get("rk"), int(b.workers), Pad.why_in(c, b)]
	return said

## Where two saves differ, at most 14 places.
static func _diff(a, b, path: String, said: Array) -> void:
	if said.size() >= 14 or (typeof(a) == typeof(b) and a == b):
		return
	if a is Dictionary and b is Dictionary:
		for k in a:
			_diff(a[k], b.get(k), path + "." + str(k), said)
		for k in b:
			if not a.has(k):
				_diff(null, b[k], path + "." + str(k), said)
	elif a is Array and b is Array and a.size() == b.size():
		for i in a.size():
			_diff(a[i], b[i], "%s[%d]" % [path, i], said)
	else:
		said.append("%s: %s / %s" % [path, str(a).left(90), str(b).left(90)])

## Who stands where on planet `id`, for the words of a failed check.
func _field_say(id: int) -> String:
	var s = _u().bodies[id]
	var A = s.army
	var said: Array = []
	for pid in 2:
		for i in Joined._men(s, pid):
			said.append("%d of %d: state %d hp %d squad %d at %d,%d" % [i, pid, A.state[i], A.hp[i], A.squad[i], A.x[i] / Joined.AD.SUB, A.y[i] / Joined.AD.SUB])
	return "; %s; attacks %s; hostile %s; landed %s" % ["; ".join(said), _u().orbit.rows,
		s.relations.hostile(Joined.AD.player_faction(0), Joined.AD.player_faction(1), s.tick),
		s.drops.rows.map(func(r): return [int(r.pid), int(r.foe), int(r.x), int(r.y), r.men.keys()])]

## Save and load, and a friend who joins, now.
func _phase(what: String, turns := 40) -> void:
	phases += 1
	var u = _u()
	t.check(n.same() == "", "%s: everybody has the same game: %s" % [what, n.same()])
	var h := F._hash(u)
	var line := "ORBITPLAY %s tick=%d hash=%s" % [what.replace(" ", "_"), u.tick, h.md5_text().left(16)]
	print(line)
	out.append(line)
	var v = F._copy(u)
	t.check(F._hash(v) == h, "%s: saved and loaded, the same hash" % what)
	var parts := ""                 # the first moment they part, and in what
	for i in turns:
		n.run(1)
		while v.tick < u.tick:
			v.step()
		if parts == "" and F._hash(v) != F._hash(u):
			var a = JSON.parse_string(SaveSystem.to_json(u, 1))
			var b = JSON.parse_string(SaveSystem.to_json(v, 1))
			var said: Array = []
			_diff(a, b, "", said)
			parts = "from tick %d on (%d after the load), the game / the loaded one: %s" % [u.tick, i + 1, "; ".join(said)]
	t.check(v.tick == u.tick and parts == "", "%s: and the same %d turns later: %s" % [what, turns, parts])
	t.check(n.same() == "", "%s: so has everybody who was there: %s" % [what, n.same()])
	n.leave(KIM)
	n.run(2)
	n.join(KIM, "Kim", KIM)
	n.run(6)
	t.check(n.same() == "" and n.host.resyncs == 0, "%s: who joins now has the same game: %s, %d resyncs" % [what, n.same(), n.host.resyncs])

func test_orbit_play_whole(tt) -> void:
	t = tt
	var g := _world()
	var to: int = g[3]
	var sq: int = g[4]
	n = NetTest.Net.new(g[0])
	n.run(1)
	n.join(1, "Sam", 1)
	n.run(6)
	n.join(KIM, "Kim")
	n.run(20, func(w): return w.home.players.size() == 3 and w.home.players[KIM].present)
	n.run(6)
	n.poke(func(w):                 # who came back a moment ago is sheltered for a while: not what this is about
		for s in w.bodies.values():
			Away._open(s))
	n.order(0, 0, Commands.set_speed(0, 3))
	t.check(_u().online(1) and _u().home.players.size() == 3 and n.same() == "", "three are in: %s" % n.same())
	_phase("start")

	# Built and fuelled.
	n.order(0, 0, Commands.space_rocket(0, g[1], true, 0, FIGHTER))
	n.order(0, 0, Commands.space_rocket(0, g[2], true, 0, TRANSPORT))
	var pads := func(w) -> Array: return [w.home.player(0).colony.building(g[1]), w.home.player(0).colony.building(g[2])]
	t.check(pads.call(_u()).map(func(b): return Pad.kind_of(b)) == [FIGHTER, TRANSPORT], "both are begun")
	if not _wait("some of it is built", 20000, func(w): return pads.call(w).all(func(b): return int(b.rk.s) >= 1)):
		return
	_phase("building")
	if not _wait("one takes fuel", 60000, func(w): return pads.call(w).any(func(b): return Pad.state(b) == Pad.FILLING)):
		return
	_phase("fuelling")
	if not _wait("both are ready", 60000, func(w): return pads.call(w).all(func(b): return Pad.state(b) == Pad.READY)):
		return

	# Up, and across.
	var census := F._count(_u())
	n.order(0, 0, Commands.space_load(0, g[2], {"squads": [sq], "goods": [[Defs.Res.BREAD, 40]]}))
	t.check(not _ship(TRANSPORT).is_empty() and Flights.Manifest.soldiers_in(_ship(TRANSPORT).load) == MEN, "the soldiers are aboard: %s" % [_ship(TRANSPORT).get("ph")])
	_phase("loaded")
	_order(0, Commands.orbit_up(0, g[1], 0), "the fighter goes up")
	_order(0, Commands.orbit_up(0, g[2], 0), "the transport goes up")
	_phase("way up")
	if not _wait("both are up", 2000, func(w): return w.fleet.rows.filter(func(r): return int(r.pid) == 0 and int(r.ph) == Ships.Ph.ORBIT).size() == 2):
		return
	var fid := int(_ship(FIGHTER).id)
	var tid := int(_ship(TRANSPORT).id)
	_phase("over home")
	_order(0, Commands.orbit_go(0, fid, to), "the fighter leaves")
	_order(0, Commands.orbit_go(0, tid, to), "the transport leaves")
	_phase("trip")
	if not _wait("both are over the other planet", 12000, func(w): return [fid, tid].all(func(id): return int(w.fleet.ship(id).ph) == Ships.Ph.ORBIT and int(w.fleet.ship(id).to) == to)):
		return
	_phase("over the planet")

	# Sam's launcher and his guards, as they would stand there by now.
	var spot := Joined._open_ground(_u().bodies[to], 1)
	t.check(spot.x >= 0, "there is a place to come down: %s" % spot)
	var post := Vector2i(posmod(spot.x + 9, Defs.WORLD_W), spot.y)
	var gun := Vector2i(-1, -1)
	for w in n.all():
		var s = w.bodies[to]
		var at: Vector2i = Joined.NC._land(s, s.player(1).colony.home, 12)
		Joined._piece(t, s, 1, Walls.RADAR, at)
		gun = Joined._piece(t, s, 1, Walls.SKY_LAUNCHER, at + Vector2i(1, 0))
		s.defences.set_turret_ammo(gun.x, gun.y, ROUNDS)      # with all it holds it shoots both ships down before the pickup
		TF._troops(s, GUARDS, post.x, post.y, 1)
	t.check(n.same() == "" and Joined._men(_u().bodies[to], 1).size() == GUARDS, "his guards stand: %s" % n.same())

	# The warning, then the attack and the launcher's answer.
	_order(0, Commands.orbit_task(0, [fid, tid], Orbit.Task.ATTACK, 1), "attack")
	t.check(_u().orbit.rows.size() == 1, "the warning runs: %s" % [_u().orbit.rows])
	_phase("warning")
	var no: String = _u().orbit_why(0, Commands.orbit_drop(0, tid, spot.x, spot.y))
	t.check(no == Orbit.E_NO_ATTACK, "nobody comes down before it ends: '%s'" % no)
	var full: int = _u().bodies[to].defences.turret_ammo(gun.x, gun.y)
	t.check(full == ROUNDS, "the launcher holds %d rounds" % full)
	if not _wait("the attack begins", Orbit.WARN + 60, func(w): return not w.orbit.rows.is_empty() and int(w.orbit.rows[0].warn) <= w.tick):
		return
	n.order(0, 0, Commands.set_speed(0, 1))
	var hurt := func(w) -> bool: return _hp(w, fid) < Ships.HP_MAX[FIGHTER] or _hp(w, tid) < Ships.HP_MAX[TRANSPORT]
	if not _wait("the launcher hits back", 700, hurt):
		return
	t.check(_u().bodies[to].defences.turret_ammo(gun.x, gun.y) < full, "with a round of its own: %d of %d" % [_u().bodies[to].defences.turret_ammo(gun.x, gun.y), full])
	_phase("attack", 20)

	# Down.
	_order(0, Commands.orbit_drop(0, tid, spot.x, spot.y), "drop")
	t.check(_u().orbit.falls.size() == 1, "they fall: %s" % [_u().orbit.falls])
	_phase("falling", 20)
	if not _wait("they are down", Orbit.FALL + 60, func(w): return w.orbit.falls.is_empty()):
		return
	var s0 = _u().bodies[to]
	var men: Array = Joined._men(s0, 0)
	t.check(men.size() == MEN and Flights.Manifest.soldiers_in(_u().fleet.ship(tid).load) == 0, "all %d stand there: %d" % [MEN, men.size()])
	if men.is_empty():
		return
	var down := int(s0.army.squad[men[0]])

	# The fight on the ground, with a shot from above.
	_order(to, Commands.orbit_fire(0, fid, post.x, post.y), "fire")
	n.order(0, to, Commands.army_order(0, [down], "engage", post.x, post.y))
	t.check(_u().orbit.marks.size() == 1, "the shot is on its way: %s" % [_u().orbit.marks])
	_phase("ground fight", 10)
	for k in 12:                    # an order to attack a place is done when nobody is near it any more: on to the next guard
		var from: int = _u().tick
		if n.run(500, func(w): return _standing(w, to).is_empty() or w.tick >= from + 500) and _standing(_u(), to).is_empty():
			break
		var A = _u().bodies[to].army
		var g0: int = _standing(_u(), to)[0]
		n.order(0, to, Commands.army_order(0, [down], "engage", A.x[g0] / Joined.AD.SUB, A.y[g0] / Joined.AD.SUB))
	t.check(_standing(_u(), to).is_empty(), "the guards are beaten%s" % ("" if _standing(_u(), to).is_empty() else _field_say(to)))
	var left: int = Joined._men(_u().bodies[to], 0).size()
	t.check(left > 0, "%d of %d are left" % [left, MEN])
	print("ORBITPLAY ships after the fight: %s; soldiers %d; rounds in the launcher %d" % [[_hp(_u(), fid), _hp(_u(), tid)], left,
		_u().bodies[to].defences.turret_ammo(gun.x, gun.y)])
	t.check(_hp(_u(), fid) > 0 and _hp(_u(), tid) > 0, "both ships are still up there")
	if _hp(_u(), tid) == 0:
		return
	_phase("after the fight", 20)

	# Up again, and home.
	n.order(0, to, Commands.army_order(0, [down], "move", spot.x, spot.y))
	var lift := Commands.orbit_lift(0, tid, 0)
	var near := func(w) -> Array:                      # whom the ship can take
		var r: Dictionary = w.bodies[to].drops.rows[0]
		return Drops.pick(w.bodies[to], 0, int(r.x), int(r.y), 99)
	var back := func(w) -> bool:                       # all who can walk are there (the knocked out lie where they fell)
		var s = w.bodies[to]
		return w.orbit_why(0, lift.duplicate(true)) == "" and Joined._men(s, 0).all(func(i): return s.army.state[i] == Joined.AD.St.DOWNED or near.call(w).has(i))
	if not _wait("they are back at the place", 3000, back, _field_say.bind(to)):
		t.check(false, "pickup: '%s'" % _u().orbit_why(0, lift.duplicate(true)))
		return
	left = near.call(_u()).size()
	var lie: int = Joined._men(_u().bodies[to], 0).size() - left
	_order(0, lift, "pickup")
	t.check(Flights.Manifest.soldiers_in(_u().fleet.ship(tid).load) == left and Joined._men(_u().bodies[to], 0).size() <= lie, "all %d are aboard: %d; %d of %d stay" % [left,
		Flights.Manifest.soldiers_in(_u().fleet.ship(tid).load), Joined._men(_u().bodies[to], 0).size(), lie])
	_phase("picked up", 20)
	n.order(0, 0, Commands.set_speed(0, 3))
	_order(0, Commands.orbit_go(0, tid, 0), "the transport goes home")
	_order(0, Commands.orbit_go(0, fid, 0), "the fighter goes home")
	_phase("way home")
	if not _wait("both are over home", 12000, func(w): return [fid, tid].all(func(id): return int(w.fleet.ship(id).ph) == Ships.Ph.ORBIT and int(w.fleet.ship(id).to) == 0)):
		return
	for k in 2:
		var mid: Vector2i = Flights.Manifest.middle(pads.call(_u())[k])
		n.order(0, 0, Commands.space_land(0, [fid, tid][k], mid.x, mid.y))
	_phase("down")
	_wait("both stand on their pads", 2000, func(w): return pads.call(w).all(func(b): return b.has("rk")) and int(w.fleet.ship(tid).get("ph", Ships.Ph.LOADING)) == Ships.Ph.LOADING)     # empty at once when the store has room: then its row is gone
	if not _ship(TRANSPORT).is_empty():
		t.check(_u().home.player(0).colony.storage_free() > 100, "there is room in the store: %d" % _u().home.player(0).colony.storage_free())
		n.order(0, 0, Commands.space_unload(0, g[2]))
	t.check(_u().fleet.rows.filter(func(r): return int(r.pid) == 0).is_empty(), "nothing is left in the ships: %s" % [_u().fleet.rows])
	t.check(Joined._men(_u().home, 0).size() == left, "%d soldiers are home: %d" % [left, Joined._men(_u().home, 0).size()])
	print("ORBITPLAY goods: %s" % [F.Census.diff(census, F._count(_u()))])
	_phase("home")
	t.check(n.bad.is_empty() and n.host.resyncs == 0, "no desync in the whole game: %s" % [n.bad])
	t.check(phases == 17, "%d phases" % phases)
	print("ORBITPLAY all=%s" % "\n".join(out).md5_text().left(16))
	n.dispose()
