extends SceneTree
## Lane orbit-join: a long war over four planets. Six players in the game (a host and five friends, each with a whole game of
## his own, as over the network), their ships and soldiers over and on four planets, orders all the time, friends who leave and
## come back. Every machine must have the same game all the time, and a saved and loaded one must go on the same.
##   godot --headless --path . -s tools/qa/orbit_soak.gd -- [--ticks=60000] [--seed=5] [--wall=5400 seconds]
## The ships and the soldiers aboard are given by hand, the same on every machine; everything they do is an order. The orders
## come out of one generator here, so a seed is always the same war.
## Lines: SOAK t=.. every 3000 ticks; last "SOAK END ..." and "SOAK GATE OK|BAD <why>".

const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const Ships = preload("res://sim/space/ship.gd")
const Orbit = preload("res://sim/space/orbit.gd")
const Drops = preload("res://sim/space/drops.gd")
const AD = preload("res://sim/army/army_defs.gd")
const Walls = preload("res://sim/army/walls.gd")
const F = preload("res://tests/test_space_flights.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const Play = preload("res://tests/test_orbit_play.gd")
const Frame = preload("res://tests/test_orbit_frame.gd")
const Away = preload("res://tests/test_orbit_away.gd")
const Joined = preload("res://tests/test_orbit_joined.gd")
const TF = preload("res://tests/test_town_fight.gd")
const NetTest = preload("res://tests/test_space_net.gd")

const FRIENDS := 5
const LEAST := {"go": 40, "attack": 20, "block": 5, "stand": 5, "run": 5, "drop": 8, "fire": 5, "lift": 2}      # that much must have happened
const MUST := {"fights": 30, "hits": 10000, "falls": 1, "marks": 1, "landed": 1, "joins": 3, "loads": 10}       # and that must have been seen

var rng := RandomNumberGenerator.new()
var n                              # NetTest.Net
var to := -1                       # the planet with a town of player 0, a launcher and guards
var places: Array = []             # the four planets
var wrong: Array = []
var did := {}                      # order -> how often it was allowed
var nos := {}                      # "order: why not" -> how often
var chances := {}                  # what -> how often it could have been done (see _every)
const EACH := 3                    # so many new fights in every quarter of the war: it must not die down
var quarters := [0, 0, 0, 0]       # new fights in each
var given := 0                     # ships given
var lost := 0
var seen := {"warnings": 0, "fights": 0, "falls": 0, "marks": 0, "landed": 0, "asleep": 0, "joins": 0, "loads": 0, "hits": 0}

func _init() -> void:
	var ok = _main()
	quit(0 if ok is bool and ok else 1)

## What the helpers of the tests ask for.
func check(ok: bool, what: String) -> void:
	if not ok:
		_bad(what)

func _bad(what: String) -> void:
	if wrong.size() < 12:
		wrong.append(what)
		print("SOAK WRONG at tick %d: %s" % [n.host.uni.tick if n != null else 0, what])

func _arg(name: String, def: int) -> int:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--%s=" % name):
			return int(a.get_slice("=", 1))
	return def

func _main() -> bool:
	var ticks := _arg("ticks", 60000)
	var wall := _arg("wall", 5400)
	rng.seed = _arg("seed", 5)
	var t0 := Time.get_ticks_msec()
	var g := Joined._war()
	var u = g[0]
	to = g[1]
	for i in range(2, FRIENDS + 1):
		u.home.add_player("P%d" % i, "", i)
	places = [u.HOME, to]
	for id: int in u.gal().body_ids(u.Galaxy.system_of(u.HOME)):
		if places.size() < 4 and not places.has(id) and u.can_make(id):
			places.append(id)
	for k in range(1, 40):                                       # not enough of them at home: in other systems
		if places.size() >= 4:
			break
		for id: int in u.gal().body_ids(k):
			if places.size() < 4 and not places.has(id) and u.can_make(id):
				places.append(id)
	for id: int in places.slice(2):
		if u.open_body(id) == null:
			_bad("planet %d can't be made" % id)
			return _end(t0)
	for s in u.bodies.values():
		s.difficulty = Defs.Difficulty.CHILL
		s._set_difficulty(Defs.Difficulty.CHILL)
		Away._open(s)
	var s0 = u.bodies[to]                                        # what defends the town over there
	var at: Vector2i = Joined.NC._land(s0, s0.player(0).colony.home, 12)
	Joined._piece(self, s0, 0, Walls.RADAR, at)
	Joined._piece(self, s0, 0, Walls.SKY_LAUNCHER, at + Vector2i(1, 0))
	n = NetTest.Net.new(u)
	n.run(1)
	for i in range(1, FRIENDS + 1):
		n.join(i, "P%d" % i, i)
		n.run(6)
	n.poke(_open)
	n.order(0, 0, Commands.set_speed(0, 3))
	if n.same() != "" or not wrong.is_empty():
		_bad("the start: %s" % n.same())
		return _end(t0)
	print("SOAK planets %s, %d players, %d worlds" % [places, n.host.uni.home.players.size(), n.all().size()])
	var gone := -1                                               # the friend who is away
	var round_ := 0
	var from: int = n.host.uni.tick
	while n.host.uni.tick < ticks and wrong.is_empty():
		round_ += 1
		if round_ % 6 == 1:
			n.poke(_give)
		_orders(gone)
		n.run(6)
		var had: int = seen.fights
		_look()
		quarters[clampi((n.host.uni.tick - from) * 4 / maxi(1, ticks - from), 0, 3)] += int(seen.fights) - had
		if round_ % 40 == 0:
			var no: String = n.same()
			if no != "":
				_bad(no)
				break
		if round_ % 150 == 0:                                    # one goes, or comes back
			if gone < 0:
				gone = 1 + rng.randi() % FRIENDS
				n.leave(gone)
			else:
				n.join(gone, "P%d" % gone, gone)
				gone = -1
				seen.joins += 1
				n.run(6)
				n.poke(_open)                                    # his shelter: the war goes on at once here
		if round_ % 250 == 0:
			_reload()
		if round_ % 170 == 0:
			var w = n.host.uni
			print("SOAK t=%d ships=%d fights=%s asleep=%s hash=%s sec=%d" % [w.tick, w.fleet.rows.size(), w.orbit.rows.size(), w.naps.keys(),
				F._hash(w).md5_text().left(16), (Time.get_ticks_msec() - t0) / 1000])
			if (Time.get_ticks_msec() - t0) / 1000 > wall:
				_bad("the time is up at tick %d" % w.tick)
	if wrong.is_empty() and n.same() != "":
		_bad(n.same())
	for k in LEAST:
		if ticks >= 60000 and int(did.get(k, 0)) < LEAST[k]:
			_bad("too little of '%s' happened: %d" % [k, int(did.get(k, 0))])
	for k in MUST:
		if ticks >= 60000 and int(seen[k]) < MUST[k]:
			_bad("too few %s: %d" % [k, int(seen[k])])
	if ticks >= 60000 and quarters.min() < EACH:
		_bad("the war dies down, new fights in each quarter: %s" % [quarters])
	if ticks >= 60000 and lost < 3:
		_bad("only %d ships were lost" % lost)
	return _end(t0)

func _end(t0: int) -> bool:
	var w = n.host.uni if n != null else null
	if w != null:
		if n.host.resyncs != 0:
			_bad("%d resyncs" % n.host.resyncs)
		print("SOAK END ticks=%d players=%d planets=%d did=%s seen=%s quarters=%s given=%d lost=%d hash=%s sec=%d" % [w.tick, w.home.players.size(), places.size(),
			did, seen, quarters, given, lost, F._hash(w).md5_text().left(16), (Time.get_ticks_msec() - t0) / 1000])
		n.dispose()
	for k in nos:
		print("SOAK NO %d x %s" % [nos[k], k])
	print("SOAK GATE %s" % ("OK" if wrong.is_empty() else "BAD %s" % "; ".join(wrong)))
	return wrong.is_empty()

static func _open(u) -> void:
	for s in u.bodies.values():
		Away._open(s)

## Everybody has five ships again, the transports with soldiers aboard. The same on every machine: only their equal games decide.
func _give(u) -> void:
	for pid in FRIENDS + 1:
		var mine: Array = u.fleet.rows.filter(func(r): return int(r.pid) == pid)
		for k in range(mine.size(), 5):
			var kind: int = [Ships.Kind.FIGHTER, Ships.Kind.TRANSPORT, Ships.Kind.FIGHTER, Ships.Kind.TRANSPORT, Ships.Kind.FIGHTER][k]
			var r := Frame._up(u, pid, places[(pid + int(u.fleet.next_id)) % 4], kind)
			r["stay"] = u.tick
			mine.append(r)
			if u == n.host.uni:
				given += 1
		for r: Dictionary in mine:
			if int(r.kind) == Ships.Kind.TRANSPORT and int(r.ph) == Ships.Ph.ORBIT and r.load.get("squads", []).is_empty() \
					and not _down(u, int(r.to), pid):            # (whose men are down there keeps room to take them up again)
				Away._laden(r)

func _orders(gone: int) -> void:
	var u = n.host.uni
	for pid in FRIENDS + 1:
		if pid == gone or not u.online(pid) or rng.randi() % 3 == 0:
			continue
		var caught: Array = u.fleet.rows.filter(func(r): return int(r.pid) == pid and Orbit.blocked(u, r))
		if not caught.is_empty() and _every("run", 2):           # a ship that waits before a blockade is still on its way
			var out := Commands.orbit_task(0, [int(caught[rng.randi() % caught.size()].id)], Orbit.Task.RUN)
			if u.orbit_why(pid, out.duplicate(true)) == "":
				did["run"] = int(did.get("run", 0)) + 1
			(n.host if pid == 0 else n.cls[pid]).uni.send(0, out)
		var mine: Array = u.fleet.rows.filter(func(r): return int(r.pid) == pid and int(r.ph) == Ships.Ph.ORBIT)
		if mine.is_empty():
			continue
		var r: Dictionary = mine[rng.randi() % mine.size()]
		var here: Array = mine.filter(func(q): return int(q.to) == int(r.to)).map(func(q): return int(q.id))
		var foe: int = (pid + 1 + rng.randi() % FRIENDS) % (FRIENDS + 1)
		var body := 0
		var cmd := {}
		var what := ""
		var spot := _spot(u, int(r.to), pid)
		var dice := rng.randi() % 100
		if _held(u, pid, int(r.to)) and dice < 66 and rng.randi() % 400 > 0:
			dice = 66 + rng.randi() % 34                         # his attack is announced, or his blockade stands: he sees it through
		# His soldiers are down there: help them from above. (Not only while _held: soldiers are down only once the warning is over.)
		if mine.any(func(q): return int(q.kind) == Ships.Kind.FIGHTER and _fights_now(u, q) and _down(u, int(q.to), pid)) and _every("fire", 3):
			dice = 78
		var against := _to_a_blockade(u, pid, mine)
		if not against.is_empty() and _every("against", 2):      # somebody keeps him from a planet: there he wants to go
			dice = 0
		if dice < 22:
			what = "go"
			# mostly to where all his ships are going just now: a fleet of fighters and transports, not one ship on each planet
			cmd = Commands.orbit_go(0, int(r.id), places[(pid + u.tick / 7000) % 4 if rng.randi() % 4 > 0 else rng.randi() % 4])
			if not against.is_empty():
				cmd = against
		elif dice < 52:
			what = "attack"
			if rng.randi() % 5 > 0:                              # with a fighter, for without one it is refused
				r = _pick(mine, r, func(q): return int(q.kind) == Ships.Kind.FIGHTER and not _held(u, pid, int(q.to)))
				here = mine.filter(func(q): return int(q.to) == int(r.to)).map(func(q): return int(q.id))
			cmd = Commands.orbit_task(0, here, Orbit.Task.ATTACK, foe, rng.randi() % 3)
		elif dice < 58:
			what = "block"
			cmd = Commands.orbit_task(0, here, Orbit.Task.BLOCK, foe)
		elif dice < 63:
			what = "stand"
			cmd = Commands.orbit_task(0, here, Orbit.Task.STAND)
		elif dice < 66:
			what = "run"
			cmd = Commands.orbit_task(0, here, Orbit.Task.RUN)
		elif dice < 78:
			what = "drop"
			r = _pick(mine, r, func(q): return int(q.kind) == Ships.Kind.TRANSPORT and _fights_now(u, q) and not q.load.get("squads", []).is_empty())
			spot = _spot(u, int(r.to), pid)
			cmd = Commands.orbit_drop(0, int(r.id), spot.x, spot.y)
		elif dice < 90:
			what = "fire"
			r = _pick(mine, r, func(q): return int(q.kind) == Ships.Kind.FIGHTER and _fights_now(u, q) and _down(u, int(q.to), pid))
			body = int(r.to)
			spot = _by_men(u, body, pid, spot)
			cmd = Commands.orbit_fire(0, int(r.id), spot.x, spot.y)
		else:
			what = "lift"
			r = _pick(mine, r, func(q): return int(q.kind) == Ships.Kind.TRANSPORT and _down(u, int(q.to), pid))
			var from := _row(u, int(r.to), pid)
			cmd = Commands.orbit_lift(0, int(r.id), from.x, from.y)
		var no: String = u.orbit_why(pid, cmd.duplicate(true))
		if no != "":
			nos["%s: %s" % [what, no]] = int(nos.get("%s: %s" % [what, no], 0)) + 1
		if no == "":
			did[what] = int(did.get(what, 0)) + 1
		elif rng.randi() % 4 > 0:
			continue                                             # and some that are refused, for they too go everywhere
		(n.host if pid == 0 else n.cls[pid]).uni.send(body, cmd)

## True the first time and then every `n`th time that `what` could be done: a fixed share of the chances, not luck.
func _every(what: String, n_: int) -> bool:
	chances[what] = int(chances.get(what, 0)) + 1
	return (chances[what] - 1) % n_ == 0

## The order that sends a free ship of his to a planet he is kept from ({} = no such planet, or no ship that may go).
func _to_a_blockade(u, pid: int, mine: Array) -> Dictionary:
	for q: Dictionary in u.orbit.rows:
		if int(q.foe) == pid and int(q.end) == 0 and Orbit._live(q):
			for r: Dictionary in mine:
				var cmd := Commands.orbit_go(0, int(r.id), int(q.body))
				if not _held(u, pid, int(r.to)) and u.orbit_why(pid, cmd.duplicate(true)) == "":
					return cmd
	return {}

## Has he told somebody over planet `id` that he will attack, or does his blockade stand there?
func _held(u, pid: int, id: int) -> bool:
	return u.orbit.rows.any(func(q): return int(q.by) == pid and int(q.body) == id and (int(q.warn) > 0 or (int(q.end) == 0 and Orbit._live(q))))

## One of his ships that `fits`, else `r` itself (its order is then refused: that is to be tried too).
func _pick(mine: Array, r: Dictionary, fits: Callable) -> Dictionary:
	var some: Array = mine.filter(fits)
	return r if some.is_empty() else some[rng.randi() % some.size()]

## Is the ship in an attack whose warning is over?
func _fights_now(u, r: Dictionary) -> bool:
	return not Orbit._attack_of(u, r).is_empty()

## Has he soldiers down on planet `id` who came from orbit?
func _down(u, id: int, pid: int) -> bool:
	var s = u.bodies.get(id)
	return s != null and s.drops != null and s.drops.rows.any(func(w): return int(w.pid) == pid)

## A place a few tiles from a soldier of his on planet `id`: from there he can point out what to shoot at.
func _by_men(u, id: int, pid: int, other: Vector2i) -> Vector2i:
	var s = u.bodies.get(id)
	if s == null or s.army == null:
		return other
	var A = s.army
	var f := AD.player_faction(pid)
	for i in A.n:
		if A.faction[i] == f and A.state[i] != AD.St.FREE and A.state[i] != AD.St.DOWNED:
			return Vector2i(posmod(A.x[i] / Defs.SUB + rng.randi() % 13 - 6, Defs.WORLD_W), A.y[i] / Defs.SUB + rng.randi() % 9 - 4)
	return other

## Somewhere soldiers can come down on planet `id`.
func _spot(u, id: int, pid: int) -> Vector2i:
	var s = u.bodies.get(id)
	if s == null:
		return Vector2i(rng.randi() % Defs.WORLD_W, Defs.WORLD_H / 2)
	for i in 6:
		var at := Vector2i(rng.randi() % Defs.WORLD_W, Defs.WORLD_H / 4 + rng.randi() % (Defs.WORLD_H / 2))
		if s.players.size() > 0 and s.player(0).colony != null and i < 3:
			at = Joined.NC._land(s, s.player(0).colony.home, 45 + 10 * i + rng.randi() % 30)
		if at.x >= 0 and Drops.error(s, pid, at.x, at.y) == "":
			return at
	return Vector2i(5, 5)

## His soldiers on planet `id`: where they came down.
func _row(u, id: int, pid: int) -> Vector2i:
	var s = u.bodies.get(id)
	if s != null and s.drops != null:
		for i in s.drops.rows.size():
			if int(s.drops.rows[i].pid) == pid:
				return Vector2i(int(s.drops.rows[i].x), int(s.drops.rows[i].y))
	return Vector2i.ZERO

var _ids := {}
var _fights := {}

func _look() -> void:
	var u = n.host.uni
	var ids := {}
	for r: Dictionary in u.fleet.rows:
		ids[int(r.id)] = true
		if r.has("hp"):
			seen.hits += 1
		var hp := Orbit.health(r)
		if hp <= 0 or hp > Ships.HP_MAX[int(r.kind)]:
			_bad("ship %d has %d health" % [int(r.id), hp])
	for id in _ids:
		if not ids.has(id):
			lost += 1
	_ids = ids
	var now := {}
	for q: Dictionary in u.orbit.rows:
		var k := "%d %d %d" % [int(q.body), int(q.by), int(q.foe)]
		if now.has(k):
			_bad("the attack %s is there twice" % k)
		now[k] = int(q.warn) <= u.tick
		if not _fights.has(k):
			seen.warnings += 1
		if now[k] and not _fights.get(k, false):
			seen.fights += 1
	_fights = now
	seen.falls = maxi(seen.falls, u.orbit.falls.size())
	seen.marks = maxi(seen.marks, u.orbit.marks.size())
	seen.asleep = maxi(seen.asleep, u.naps.size())
	for s in u.bodies.values():
		if s.drops != null:
			seen.landed = maxi(seen.landed, s.drops.rows.size())
	if u.fleet.rows.size() > (FRIENDS + 1) * 6 or u.orbit.rows.size() > 120 or u.orbit.falls.size() > 40 or u.orbit.marks.size() > 200:
		_bad("it piles up: %d ships, %d attacks, %d falls, %d shots" % [u.fleet.rows.size(), u.orbit.rows.size(), u.orbit.falls.size(), u.orbit.marks.size()])

## Saved and loaded: the same, and the same 60 turns later.
func _reload() -> void:
	n.run(n.host.delay + 2)          # orders still on their way are in no save
	var u = n.host.uni
	var h := F._hash(u)
	var v = F._copy(u)
	seen.loads += 1
	if F._hash(v) != h:
		_bad("saved and loaded: another hash")
		return
	for i in 60:
		n.run(1)
		while v.tick < u.tick:
			v.step()
		if F._hash(v) != F._hash(u):
			var said: Array = []
			Play._diff(JSON.parse_string(SaveSystem.to_json(u, 1)), JSON.parse_string(SaveSystem.to_json(v, 1)), "", said)
			_bad("a loaded game goes on differently: tick %d, %d turns after the load, the game / the loaded one: %s" % [u.tick, i + 1, "; ".join(said)])
			return
