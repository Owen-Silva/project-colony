extends RefCounted
## Lane space-wire: the game with a second planet, played by friends (net/lockstep.gd). Joining and coming back at every
## moment of a trip, pauses, the host's gates for letters and deals on another planet, and a host who comes back.

const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const Lockstep = preload("res://net/lockstep.gd")
const Session = preload("res://net/session.gd")
const NetPorts = preload("res://tests/net_ports.gd")
const Universe = preload("res://sim/space/universe.gd")
const Ships = preload("res://sim/space/ship.gd")
const Rest = preload("res://sim/space/rest.gd")
const AD = preload("res://sim/army/army_defs.gd")
const CourierRoute = preload("res://sim/courier_route.gd")
const F = preload("res://tests/test_space_flights.gd")
const PadTest = preload("res://tests/test_space_pad.gd")
const R = preload("res://tests/test_space_rest.gd")

## A host and its friends in one process, every message as text. Slot n of `cls` is a client's Lockstep, or null while his
## world has not come yet.
class Net extends RefCounted:
	var host = Lockstep.new()
	var cls := {}                  # slot -> Lockstep
	var said: Array = []           # every bundle's text
	var snaps: Array = []          # what each sent world held: [ships' phases, planets asleep, orders held, paused]
	var bad: Array = []            # every desync, every halt
	var _in := {}                  # slot -> [[kind, payload]]
	var _up: Array = []            # [slot, text]
	func _init(u, pid := 0) -> void:
		host.pace = false
		host.start_host(u, "Host", pid)
		host.bundle_out.connect(_bundle)
		host.snapshot_out.connect(_snapshot)
		host.desynced.connect(func(i): bad.append(i))
		for q in u.home.players.size():
			if q != pid and u.online(q):
				host.host_sys(Commands.player_offline(0, q))
	func _bundle(text: String) -> void:
		said.append(text)
		for s in _in:
			_in[s].append(["b", text])
	func _snapshot(slots: Array, turn: int, text: String) -> void:
		var u = host.uni
		snaps.append([u.fleet.rows.map(func(r): return int(r.ph)), u.naps.keys(),
			u.naps.values().map(func(n): return n.held.size()), u.home.paused])
		for s in slots:
			_in[int(s)].append(["snap", [turn, text, host.roster.duplicate(true)]])
	func join(slot: int, name: String, pid := -1) -> void:
		cls[slot] = null
		_in[slot] = []
		host.host_add_player(slot, name, pid)
	func leave(slot: int) -> void:
		host.host_remove_player(slot)
		_drop(cls[slot])
		cls.erase(slot)
		_in.erase(slot)
	func _drop(ls) -> void:
		if ls == null:
			return
		ls.stop()
		for sg in ls.get_signal_list():
			for c in ls.get_signal_connection_list(sg.name):
				ls.disconnect(sg.name, c.callable)
	func dispose() -> void:
		for ls in cls.values() + [host]:
			_drop(ls)
	func _start(slot: int, m: Array) -> void:
		var u = Universe.new()
		var err := SaveSystem.from_json(m[1], u)
		if err != "":
			bad.append("slot %d can't load: %s" % [slot, err])
		var ls = Lockstep.new()
		ls.pace = false
		ls.to_host.connect(func(x): _up.append([slot, JSON.stringify(x)]))
		ls.desynced.connect(func(i): bad.append(i))
		cls[slot] = ls
		ls.start_client(u, slot, m[0], JSON.parse_string(JSON.stringify(m[2])))
	func _pump() -> void:
		for s in cls.keys():
			var got: Array = _in[s]
			_in[s] = []
			for m in got:
				if m[0] == "snap" and cls[s] == null:
					_start(s, m[1])
				elif m[0] == "b" and cls[s] != null:
					cls[s].client_bundle(JSON.parse_string(m[1]))
				elif m[0] == "snap":
					bad.append("slot %d was sent the world again" % s)
			if cls[s] != null:
				while cls[s].ready():
					cls[s].run_next()
		for m in _up:
			var x = JSON.parse_string(m[1])
			if x.t == "in":
				host.host_input(m[0], int(x.u), x.c)
			elif x.t == "hash":
				host.host_hash(m[0], int(x.u), int(x.h), int(x.tick))
		_up.clear()
	## n turns, or until `until` says so. Everybody has run the same turns afterwards. -> did it say so
	func run(n: int, until = null) -> bool:
		for i in n:
			if until != null and until.call(host.uni):
				return true
			for k in 20:
				if host.ready():
					break
				_pump()
			if not host.ready():
				bad.append("the host waits for %s at turn %d" % [host.missing(), host.turn])
				return false
			host.run_next()
			_pump()
		return until != null and until.call(host.uni)
	func all() -> Array:
		var out: Array = [host.uni]
		for ls in cls.values():
			if ls != null:
				out.append(ls.uni)
		return out
	## The same poke to every machine's world (they all stand at the same turn).
	func poke(f: Callable) -> void:
		for u in all():
			f.call(u)
	## slot's player gives an order on planet `body`; it has run everywhere when this returns.
	func order(slot: int, body: int, cmd: Dictionary) -> void:
		(host if slot == 0 else cls[slot]).uni.send(body, cmd)
		run(host.delay + 2)              # it leaves with the next turn's input, `delay` turns ahead
	func same() -> String:
		if not bad.is_empty():
			return str(bad).left(300)
		var h := F._hash(host.uni)
		for s in cls:
			if cls[s] == null:
				return "slot %d has no world yet" % s
			if cls[s].turn != host.turn:
				return "slot %d is at turn %d, the host at %d" % [s, cls[s].turn, host.turn]
			if F._hash(cls[s].uni) != h:
				return "slot %d differs at turn %d" % [s, host.turn]
		return ""

## Sam goes and comes back; everybody still has the same game.
static func _back(t, n: Net, what: String, slot := 1, pid := 1) -> void:
	var where: int = n.host.uni.where(pid)
	n.leave(slot)
	n.run(2)
	t.check(n.host.uni.where(pid) == where and not n.host.uni.online(pid), "%s: gone, and his place is kept" % what)
	n.join(slot, "Back", pid)
	n.run(5)
	t.check(n.host.uni.online(pid) and n.host.uni.where(pid) == where, "%s: back where he was" % what)
	t.check(n.same() == "", "%s: %s" % [what, n.same()])

# --- Joining ---------------------------------------------------------------------------------------------------------

## Finding 1 to 5's worst case: the world sent to a friend while a ship loads, flies, waits, has landed; while a planet
## sleeps, while an order waits for it, and while a worker reads it.
func test_spacenet_join_at_every_moment(t) -> void:
	var g := F._game()
	var u = g[0]
	var to: int = g[2]
	var n := Net.new(u)
	n.run(1)
	n.join(1, "Sam", 1)
	n.run(6)
	t.check(n.same() == "" and n.host.uni.online(1), "Sam is in: %s" % n.same())
	n.order(0, 0, Commands.space_load(0, g[1], {"hero": true, "people": F._people(n.host.uni, 2), "goods": [[Defs.Res.BREAD, 60]]}))
	t.check(n.host.uni.where(0) == -1, "the host is aboard")
	_back(t, n, "loading")
	n.order(0, 0, Commands.space_launch(0, g[1], to))
	t.check(int(n.host.uni.fleet.rows[0].ph) == Ships.Ph.WAY, "flying")
	_back(t, n, "flying")
	n.join(2, "Kim")
	n.run(20, func(w): return w.home.players.size() == 3 and w.home.players[2].present)
	n.run(6)
	t.check(n.host.uni.home.players.size() == 3 and n.same() == "", "a new friend lands mid flight: %s" % n.same())
	n.poke(func(w): w.fleet.ship(1).t1 = w.tick + 2)
	n.run(8)
	t.check(n.host.uni.where(0) == -1 and n.host.uni.tick > int(n.host.uni.fleet.ship(1).t1), "over the planet, no place picked")
	_back(t, n, "waiting for a place")
	var at: Vector2i = n.host.uni.good_spots(to, 0)[0]
	n.order(0, 0, Commands.space_land(0, 1, at.x, at.y))
	t.check(n.host.uni.where(0) == to and F._here(n.host.uni, 0) == [to], "down, and only there")
	t.check(n.host.uni.bodies[to].players.size() == 3, "that planet knows all three")
	_back(t, n, "landed")
	n.order(0, to, Commands.space_load(0, -1, {"hero": true}))
	n.order(0, to, Commands.space_launch(0, -1, 0))
	n.poke(func(w): w.fleet.rows[0].t1 = w.tick + 1)
	n.run(4)
	t.check(F._here(n.host.uni, 0) == [0], "home again")
	t.check(n.run(200, func(w): return w.asleep(to)), "his town sleeps: %s" % (Rest.why_awake(n.host.uni, to) if n.host.uni.awake(to) else ""))
	_back(t, n, "asleep")
	n.host.uni.send(to, Commands.auto_assign(0, false))
	n.run(20, func(w): return not w.naps[to].held.is_empty())
	_back(t, n, "an order waits")
	t.check(n.run(60, func(w): return w.bodies.has(to)), "the order woke it")
	n.run(4)
	t.check(not n.host.uni.bodies[to].player(0).colony.auto_assign and n.same() == "", "and was done everywhere: %s" % n.same())
	n.poke(func(w): w.awake_rows[to].stay = 0)
	t.check(n.run(200, func(w): return w.asleep(to)), "asleep again")
	n.poke(func(w): F._rocket(w))
	n.order(0, 0, Commands.space_load(0, g[1], {"hero": true, "goods": [[Defs.Res.BREAD, 10]]}))
	n.order(0, 0, Commands.space_launch(0, g[1], to))
	t.check(n.host.uni._readers.has(to), "a worker reads it on every machine")
	_back(t, n, "being read")
	n.poke(func(w): w.fleet.rows[0].t1 = w.tick + 3)
	n.run(8)
	t.check(F._here(n.host.uni, 0) == [to] and n.same() == "", "and he lands on it: %s" % n.same())
	var seen := {}
	for s in n.snaps:
		for ph in s[0]:
			seen["ph%d" % ph] = true
		if not s[1].is_empty():
			seen["held" if s[2][0] > 0 else "asleep"] = true
	t.check(seen.has_all(["ph0", "ph1", "asleep", "held"]), "worlds were sent with ships loading and flying, a planet asleep, an order waiting: %s" % [seen.keys()])
	t.check(n.host.resyncs == 0, "nobody ever fell out of step")
	n.dispose()

## The traveller himself drops out at every moment (his friend hosts).
func test_spacenet_the_traveller_drops_out(t) -> void:
	var g := F._game()
	var to: int = g[2]
	var n := Net.new(g[0], 1)
	n.run(1)
	n.join(1, "Owner", 0)
	n.run(6)
	t.check(n.same() == "" and n.host.uni.online(0), "in: %s" % n.same())
	n.order(1, 0, Commands.space_load(0, g[1], {"hero": true, "people": F._people(n.host.uni, 2), "goods": [[Defs.Res.BREAD, 60]]}))
	_back(t, n, "aboard", 1, 0)
	n.order(1, 0, Commands.space_launch(0, g[1], to))
	_back(t, n, "on the way", 1, 0)
	n.leave(1)
	n.poke(func(w): w.fleet.ship(1).t1 = w.tick + 2)
	n.run(40)
	t.check(n.host.uni.where(0) == -1 and not n.host.uni.bodies.has(to), "over the planet it waits for him")
	n.join(1, "Owner", 0)
	n.run(6)
	var at: Vector2i = n.host.uni.good_spots(to, 0)[0]
	n.order(1, 0, Commands.space_land(0, 1, at.x, at.y))
	t.check(F._here(n.host.uni, 0) == [to] and n.same() == "", "down: %s" % n.same())
	n.leave(1)
	n.run(3)
	t.check(F._here(n.host.uni, 0) == [] and n.host.uni.where(0) == to, "offline he stands nowhere")
	n.poke(func(w): w.fleet.ship(1).t0 = w.tick - Rest.SOON)
	t.check(n.run(200, func(w): return w.asleep(to)), "and his planet sleeps")
	n.join(1, "Owner", 0)
	n.run(8)
	t.check(F._here(n.host.uni, 0) == [to] and n.same() == "", "back, it is awake with him on it: %s" % n.same())
	n.order(1, to, Commands.move(0, 1, 0))
	t.check(n.same() == "", "he walks there: %s" % n.same())
	n.dispose()

## The host bans the traveller in mid flight (Session.ban: his taken towns go home, then he is out). His ship flies on.
## With a place picked it lands there and his people live on, he himself stands nowhere; without one it waits over the
## planet with everybody and everything aboard. The host and a friend go on with the same world.
func test_spacenet_a_ban_in_mid_flight(t) -> void:
	for picked in [true, false]:
		var how := "a place picked" if picked else "no place"
		var g := F._game()
		var to: int = g[2]
		var n := Net.new(g[0], 1)
		n.run(1)
		n.join(1, "Owner", 0)
		n.join(2, "Kim")
		n.run(20, func(w): return w.home.players.size() == 3 and w.home.players[2].present)
		n.run(6)
		t.check(n.same() == "" and n.host.uni.online(0), "%s: all in: %s" % [how, n.same()])
		n.order(1, 0, Commands.space_load(0, g[1], {"hero": true, "people": F._people(n.host.uni, 2), "goods": [[Defs.Res.BREAD, 60]]}))
		n.order(1, 0, Commands.space_launch(0, g[1], to))
		if picked:
			var at: Vector2i = n.host.uni.good_spots(to, 0)[0]
			n.order(1, 0, Commands.space_land(0, 1, at.x, at.y))
		var aboard := JSON.stringify(n.host.uni.fleet.ship(1).load)
		t.check(int(n.host.uni.fleet.ship(1).ph) == Ships.Ph.WAY and n.host.uni.where(0) == -1, "%s: he is in the air" % how)
		n.host.host_sys(Commands.towns_home(0, 0))
		n.leave(1)
		n.run(4)
		t.check(not n.host.uni.online(0) and JSON.stringify(n.host.uni.fleet.ship(1).load) == aboard, "%s: banned, all still aboard" % how)
		n.poke(func(w): w.fleet.ship(1).t1 = w.tick + 2)
		n.run(40)
		var machines := n.all()
		t.check(machines.size() == 2 and n.same() == "", "%s: two machines, one world: %s" % [how, n.same()])
		for w in machines:
			t.check(F._here(w, 0) == [], "%s: he stands nowhere: %s" % [how, F._here(w, 0)])
			if picked:
				t.check(w.where(0) == to and w.population(0, to) == 2, "%s: down at %d, %d people there" % [how, w.where(0), w.population(0, to)])
			else:
				t.check(w.where(0) == -1 and JSON.stringify(w.fleet.ship(1).load) == aboard, "%s: it waits with all of it" % how)
		_back(t, n, how + ", the friend comes again", 2, 2)
		n.dispose()

# --- Pause and speed ---------------------------------------------------------------------------------------------------

func test_spacenet_pause_and_speed_are_for_every_planet(t) -> void:
	var g := R._away(true)
	var u = g[0]
	var to: int = g[1]
	F._rocket(u)
	var n := Net.new(u)
	n.run(1)
	n.join(1, "Sam", 1)
	n.run(6)
	n.poke(func(w):
		var id: int = w.fleet.add(1, 0, 0, w.tick)
		w.fleet.launch(id, to, w.tick, 5000))
	n.order(0, to, Commands.set_paused(0, true))
	var w = n.host.uni
	var was := [w.tick, w.bodies[to].tick, F._hash(w)]
	t.check(w.home.paused and w.bodies[to].paused, "both planets stand still")
	_back(t, n, "paused")
	n.run(20)
	w = n.host.uni
	t.check([w.tick, w.bodies[to].tick] == [was[0], was[1]], "no tick passed on either, so no ship moved")
	n.order(0, to, Commands.set_paused(0, false))
	n.order(0, to, Commands.set_speed(0, 3))
	var a: int = w.tick
	var b: int = w.bodies[to].tick
	n.run(10)
	t.check(w.tick - a == 30 and w.bodies[to].tick - b == 30, "at 3x both run three times as fast: %d %d" % [w.tick - a, w.bodies[to].tick - b])
	t.check(n.same() == "", "everybody alike: %s" % n.same())
	n.dispose()

# --- The host's gates ----------------------------------------------------------------------------------------------------

## The first straight way of `steps` steps from `from` that is open.
static func _way(world, from: Vector2i, steps: int) -> String:
	for d in 8:
		var r := str(d).repeat(steps)
		if CourierRoute.land_ok(world, from, r) == "":
			return r
	return ""

func test_spacenet_the_gates_look_at_the_right_planet(t) -> void:
	var g := R._away()
	var u = g[0]
	var to: int = g[1]
	var ls = Lockstep.new()
	ls.pace = false
	ls.start_host(u, "Host")
	var lost: Array = []
	ls.letter_dropped.connect(func(pid, why): lost.append([pid, why]))
	var s = u.bodies[to]
	var home: Vector2i = s.player(0).colony.home
	var good := _way(s.world, home, 4)
	# Through a warehouse: that is no road on any machine. (Land that is not loaded is trusted, also right after waking.)
	var d := int(good.substr(0, 1)) if good != "" else 0
	PadTest._add(s, "warehouse", home.x + 9 * CourierRoute.DIR_X[d] - 1, home.y + 9 * CourierRoute.DIR_Y[d] - 1)
	var wall := str(d).repeat(14)
	t.check(good != "" and CourierRoute.land_ok(s.world, home, wall) != "", "setup: a way that is open and one that is not")
	if good == "":
		return
	var send := func(type: String, route: String, body) -> Dictionary:
		var c := Commands.letter(0, 1, "hi", "", 0, route) if type == "letter" else Commands.deal_offer(0, 1, "bread", 5, "", 0, 0, 0, route)
		if body != null:
			c["body"] = body
		return ls._gate(type, 0, c, 1000 + lost.size())
	for type in ["letter", "deal"]:
		ls._letter_credit.clear()
		var ok: Dictionary = send.call(type, good, float(to))
		t.check(ok.get("body") is int and ok.get("body") == to and ok.get("route") == good, "%s: through, still for that planet: %s" % [type, ok])
		lost.clear()
		t.check(send.call(type, wall, to).is_empty() and lost == [[0, "route"]], "%s: a way through a house is dropped: %s" % [type, lost])
		for odd in [999, -1, "1", [to], null, 1.5, {}, true]:
			var c := Commands.letter(0, 1, "hi", "", 0, good)
			c["body"] = odd
			t.check(ls._gate(type, 0, c, 1000).is_empty(), "%s: body %s is nowhere" % [type, str(odd)])
	ls._letter_credit.clear()
	Rest.put_to_sleep(u, to)
	var c2: Dictionary = send.call("letter", wall, to)
	t.check(c2.get("body") == to, "a sleeping planet has no map to look at yet")
	for x in [c2, send.call("letter", good, to)]:
		x["by"] = 0
		Rest.hold(u, to, x)
	t.check((u.naps[to].held as Array).size() == 2, "both wait: %d" % (u.naps[to].held as Array).size())
	Rest.wake(u, to)
	t.check(u.bodies[to].pending_count() == 1, "awake, only the letter with an open way goes on: %d" % u.bodies[to].pending_count())
	ls.stop()

## Odd or forbidden things a friend's machine may send do nothing, on every machine.
func test_spacenet_a_friend_cannot_cheat_far_away(t) -> void:
	var g := R._away(true)
	var to: int = g[1]
	var n := Net.new(g[0])
	n.run(1)
	n.join(1, "Sam", 1)
	n.run(6)
	var c = n.host.uni.bodies[to].player(0).colony
	var had: int = c.stock[Defs.Res.LOGS]
	for body in [0, to]:
		n.cls[1].uni.send(body, Commands.cheat(0, "give", ["logs", 500], 0))
		n.cls[1].uni.send(body, Commands.cheat(0, "give", ["logs", 500], 1))
	for odd in ["1", [1], {}, null, 1.5, -7, 1e30, true]:
		for cmd in [Commands.auto_assign(0, false), Commands.letter(0, 0, "hi", "", 0, "0"), Commands.move(0, 1, 0),
				Commands.space_load(0, 1, {"hero": true}), Commands.space_launch(0, 1, to)]:
			cmd["body"] = odd
			n.cls[1].local_command(cmd)
	n.run(12)
	c = n.host.uni.bodies[to].player(0).colony
	t.check(c.stock[Defs.Res.LOGS] < had + 400, "no gift arrived: %d, had %d" % [c.stock[Defs.Res.LOGS], had])
	t.check(n.said.all(func(x): return not x.contains("\"give\"")), "the host never passed one on")
	t.check(n.host.uni.fleet.rows.all(func(r): return int(r.pid) == 0), "and he has no ship")
	t.check(n.same() == "", "still alike: %s" % n.same())
	n.dispose()

# --- The host leaves and returns -----------------------------------------------------------------------------------------

## The host closes the game while Sam is aboard and he himself is far away; the save opens to the same picture, with Sam
## offline until he comes.
func test_spacenet_the_host_returns(t) -> void:
	var g := R._away(true)
	var u = g[0]
	var to: int = g[1]
	var id: int = u.fleet.add(1, 0, 0, u.tick)
	u.fleet.launch(id, to, u.tick, 5000)
	u.home.set_present(1, false)
	u.away[1] = [-id, 1]
	u._sync_afar()
	var got := R._reload(u)
	t.check(got[0] == "" and got[1].online(1) and got[1].where(1) == -id, "saved with Sam aboard: %s" % got[0])
	var h = Session.new()
	h.log_lines = false
	h.key_override = "host-key-0123456789abcdef"
	h.players_path = t.tmp_dir + "space_players.json"
	var err: String = NetPorts.start_host(h, got[1], "Owen")
	t.check(err == "", "hosts again: %s" % err)
	if err == "":
		h.ls.pace = false
		for i in 5:
			h.tick(0.05)
		var v = h.ls.uni
		t.check(v.tick > u.tick, "the game runs")
		t.check(v.online(0) and v.where(0) == to and F._here(v, 0) == [to], "the host is where he was")
		t.check(not v.online(1) and v.where(1) == -id and F._here(v, 1) == [], "Sam is offline, still aboard")
		var text := SaveSystem.to_json(v, 1)
		t.check(int(JSON.parse_string(text).version) == SaveSystem.SPACE_SAVE_VERSION, "a save an older game refuses")
	h.close()
	h.free()

# --- Sleeping through the night (alone) ----------------------------------------------------------------------------------

## Alone with a town on another planet and a ship on its way: a slept night steps all of it, a pause none of it, and a raid
## over there wakes him.
func scene_test_spacenet_the_night_passes_everywhere(t) -> void:
	var Sleeper = load("res://game/sleep.gd")
	var P = load("res://tests/test_space_pad.gd")
	var u = Universe.around(P._town(0))
	var to: int = u.target()
	u.home.colony.stock[Defs.Res.BREAD] = 300
	var pad := F._rocket(u)
	var at: Vector2i = u.good_spots(to, 0)[0]
	F._do(u, Commands.space_load(0, pad, {"people": F._people(u, 2), "goods": [[Defs.Res.BREAD, 60]]}))
	F._do(u, Commands.space_launch(0, pad, to, at.x, at.y))
	F._arrive(u, 1)
	t.check(u.bodies.has(to) and u.population(0, to) == 2, "setup: a town far away")
	Rest._row(u, to).stay = 1 << 40
	var m = t._new_main()
	m._attach(u)
	var s = m.sim
	t.check(m.uni == u and s == u.home, "the game is on")
	var Q = load("res://tests/test_qol.gd").new()
	for id in u.ids:
		u.bodies[id].day_time = Defs.NIGHT_START + 30
	t.check(Q._shelter_by_hero(s), "setup: a shelter by the hero")
	Q._beds_for_all(s)
	s.hero_guard = Defs.DAY_TICKS
	pad = F._rocket(u)
	F._do(u, Commands.space_load(0, pad, {"goods": [[Defs.Res.BREAD, 20]]}))
	at = u.good_spots(to, 0)[0]           # (his first ship stands on the first one)
	var why: String = u.why_launch(0, pad, to)
	F._do(u, Commands.space_launch(0, pad, to, at.x, at.y))
	t.check(u.fleet.rows.any(func(r): return int(r.ph) == Ships.Ph.WAY), "setup: a ship on its way '%s' %s" % [why, u.landing(to, at.x, at.y)])
	u.set_where(0, to)
	s.set_present(0, false)
	t.check(not Sleeper.can_sleep(s), "nobody sleeps on a planet he is not on")
	u.set_where(0, 0)
	s.set_present(0, true)
	t.check(m.sleep.request(), "he sleeps (can_sleep %s)" % Sleeper.can_sleep(s))
	m.sleep._process(Sleeper.FADE_S + 0.1)
	var was := [u.tick, u.bodies[to].tick]
	for i in 6:
		m._process(1.0 / 60.0)
	t.check(m.sleep.sleeping, "still asleep: %s" % m.sleep.woke_reason)
	t.check(u.tick - was[0] > 6 and u.tick - was[0] == u.bodies[to].tick - was[1], "both planets ran %d ticks" % (u.tick - was[0]))
	u.send(0, Commands.set_paused(0, true))
	m._process(1.0 / 60.0)
	was = [u.tick, u.bodies[to].tick]
	for i in 6:
		m._process(1.0 / 60.0)
	t.check([u.tick, u.bodies[to].tick] == was, "a pause stops both")
	u.send(0, Commands.set_paused(0, false))
	m._process(1.0 / 60.0)
	if not m.sleep.sleeping:
		t.check(m.sleep.request(), "asleep once more: %s" % m.sleep.woke_reason)
	var town: Vector2i = u.bodies[to].player(0).colony.home
	u.bodies[to].army.spawn("bandit_thug", AD.Faction.BANDIT, (town.x + 12) * Defs.SUB, town.y * Defs.SUB)
	t.check(Rest.trouble(u, 0, 0) == [to], "trouble over there")
	for i in 20:
		if m.sleep.sleeping:
			m._process(1.0 / 60.0)
	t.check(m.sleep.woke_reason == Sleeper.FAR_TROUBLE % u.body_name(to), "it wakes him: '%s'" % m.sleep.woke_reason)
	m.queue_free()

## The world is loaded again when somebody joins: a player who looks at another planet keeps looking at it, and at home when
## that planet is gone or asleep. A game he opens starts at home.
func scene_test_spacenet_a_reload_keeps_the_planet_shown(t) -> void:
	var g := R._away(true)
	var u = g[0]
	var to: int = g[1]
	var m = t._new_main()
	m._attach(u)
	t.check(m.uni == u and m.sim == u.home, "a game opens at home")
	m.sim = u.bodies[to]
	t.check(m.uni == u, "another planet of the same game")
	var v = R._reload(u)[1]
	m._attach(v, true, true)
	t.check(m.uni == v and m.sim == v.bodies[to], "loaded again: still there")
	var w = R._reload(v)[1]
	Rest.put_to_sleep(w, to)
	m._attach(w, true, true)
	t.check(m.uni == w and m.sim == w.home, "asleep now: home")
	m.sim = w.home
	m._attach(R._reload(v)[1], true, true)
	t.check(m.sim == m.uni.home, "home stays home")
	m.queue_free()
