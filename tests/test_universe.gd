extends RefCounted
## Lane space-w1: a Universe (sim/space/universe.gd) holds the game's planets. With home alone nothing may differ from
## the lone Sim it was: the same save text, slices, pulses and hashes. With a second planet beside it home still plays
## exactly as it did alone, a command reaches only the planet it names, saves and joins carry both, and nothing leaks.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const World = preload("res://sim/world.gd")
const Player = preload("res://sim/player.gd")
const Commands = preload("res://sim/commands.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const Universe = preload("res://sim/space/universe.gd")
const Landing = preload("res://sim/space/landing.gd")
const Params = preload("res://sim/space/planet_params.gd")
const Lockstep = preload("res://net/lockstep.gd")
const Biomes = preload("res://sim/biomes/biome_defs.gd")
const Det = preload("res://tests/test_lockstep_det.gd")
const TwoWorlds = preload("res://tests/test_two_worlds.gd")
const App = preload("res://tests/test_server_app.gd")
const WorldStore = preload("res://game/world_store.gd")
const Backup = preload("res://game/server_backup.gd")
const Session = preload("res://net/session.gd")

const AWAY := 1                    # the second planet's id here

# --- Helpers ---------------------------------------------------------------------------------------------------------

## A cold dry planet as W3 will find one: player 0 visits it, Sam (player 1) landed where landing.gd says. The first
## planet of its kind in the game, so it is put together from a save: a world with nobody in it, given its settings.
static func _planet(sd := 102):
	var e = Sim.new()
	e.new_world(sd, -1, -1, 2)
	var d: Dictionary = JSON.parse_string(SaveSystem.to_json(e, 1))
	var p := Params.neutral(PackedByteArray([Biomes.B.TUNDRA, Biomes.B.TAIGA]))
	p.warmth = -2
	var g = World.new(sd, 2, PackedByteArray(), p).gen
	d["sim"]["biomes"] = PackedByteArray(p.biomes).hex_encode()
	d["sim"]["params"] = g.params_to_save()
	var s = Sim.new()
	if SaveSystem.from_json(JSON.stringify(d, "", true, true), s) != "":
		return null
	var from: Vector2i = Player.land_point(sd, 0, g)
	return s if s.add_player("Sam", "", 1, Landing.find(s.world, from.x, from.y).spot) != null else null

static func _both(sd := 4242):
	var u = Universe.around(Det._town(sd))
	u.add_body(AWAY, _planet())
	return u

static func _marks(s, pid: int) -> int:
	return s.players[pid].explore.waypoints.size()

## The save text without the second it was written in.
static func _text(w) -> String:
	return _no_time(SaveSystem.to_json(w, 7))

static func _no_time(text: String) -> String:
	return RegEx.create_from_string("\"saved_at\":\\d+").sub(text, "\"saved_at\":0")

## How a load would find it: through the save text.
static func _reload(w) -> Array:
	var u = Universe.new()
	return [SaveSystem.from_json(SaveSystem.to_json(w, 1), u), u]

# --- Home alone ------------------------------------------------------------------------------------------------------

func test_universe_home_alone_is_the_sim(t) -> void:
	var lone = Det._town(4242)
	var u = Universe.around(Det._town(4242))
	t.check(Universe.around(u) == u and Universe.around(null) == null and Universe.home_of(u) == u.home
		and Universe.home_of(lone) == lone, "around / home_of take either")
	t.check(not u.has_away() and u.id_of(u.home) == 0 and u.id_of(lone) == -1, "one planet: home")
	var bad: Array = []
	for i in 900:
		lone.step()
		u.step()
		if i % 3 == 0:
			var nm: String = Lockstep.slice_pick(lone, i / 3)
			if Lockstep.uni_pick(u, i / 3) != nm or Lockstep.uni_hash(u, nm) != Lockstep.slice_hash(lone, nm) \
					or Lockstep.uni_pulse(u) != Lockstep.pulse(lone):
				bad.append([i, nm])
	t.check(bad.is_empty(), "every slice, its hash and the pulse are the lone Sim's: %s" % [bad.slice(0, 4)])
	t.check(u.home.state_hash() == lone.state_hash(), "same state hash")
	t.check(u.tick == lone.tick and u.day == lone.day and u.day_time == lone.day_time and u.speed == lone.speed
		and u.paused == lone.paused, "its clock is home's")
	var text := _text(lone)
	t.check(_text(u) == text and not text.contains("\"space\""), "the save text is the lone Sim's, byte for byte")
	t.check(Lockstep.slice_count(lone) == Lockstep.slice_names(lone).size(), "slice_count counts slice_names")
	# ... and that text loads into a Universe as it does into a Sim
	var a = Sim.new()
	t.check(SaveSystem.from_json(text, a) == "", "the Sim loads")
	var r := _reload(u)
	t.check(r[0] == "" and not r[1].has_away(), "the Universe loads")
	t.check(r[1].home.state_hash() == a.state_hash() and _text(r[1]) == _text(a),
		"both loads are the same game")

## Two machines, home alone: a lone Sim's host and a Universe's host send the same bundles, snapshot and hashes.
func test_universe_home_alone_on_the_wire(t) -> void:
	var a := Rig.new(Det._town(91))
	var b := Rig.new(Universe.around(Det._town(91)))
	for r: Rig in [a, b]:
		r.run(30)
		r.join("Ann")
		r.run(240)
	t.check(a.why == "" and b.why == "", "no desync (%s%s)" % [a.why, b.why])
	t.check(a.sent == b.sent and a.sent.size() > 200, "same bundles (%d)" % a.sent.size())
	t.check(a.snaps == b.snaps and a.snaps.size() == 1, "same snapshot text")
	t.check(a.sums == b.sums and a.sums.size() >= 2, "same checkpoint hashes %s %s" % [a.sums, b.sums])
	a.dispose()
	b.dispose()

# --- A second planet -------------------------------------------------------------------------------------------------

func test_universe_second_planet_leaves_home_alone(t) -> void:
	var away = _planet()
	t.check(away != null and Landing.is_away(away.world.gen) and away.players[0].colony == null
		and away.players[1].colony != null, "a second planet where only Sam landed")
	var alone: Array = TwoWorlds._run([Det._town(4242)], 1200)[0]
	var away_alone: Array = TwoWorlds._run([_planet()], 1200)[0]
	var u = Universe.around(Det._town(4242))
	u.add_body(AWAY, away)
	var got := [[], []]
	for i in 1200:
		u.step()
		if (i + 1) % TwoWorlds.EVERY == 0:
			got[0].append(u.home.state_hash())
			got[1].append(away.state_hash())
	got[0].append(Det._full(u.home))
	got[1].append(Det._full(away))
	t.check(got[0] == alone, "home plays as it does alone")
	t.check(got[1] == away_alone, "so does the other planet")
	t.check(u.day == away.day and u.day_time == away.day_time, "one calendar")

func test_universe_calendar_and_speed(t) -> void:
	var u = Universe.new()
	u.home.new_world(5)
	for i in 700:
		u.step()
	u.speed = 3
	var s = Sim.new()
	s.new_world(6)
	u.add_body(AWAY, s)
	t.check(s.day == u.home.day and s.day_time == u.home.day_time and s.speed == 3 and s.tick == 0,
		"a planet made later joins the calendar and the speed, and counts its own ticks")
	u.paused = true
	t.check(s.paused and u.home.paused, "pause is everyone's")
	u.send(AWAY, Commands.set_paused(s.tick, false))
	u.apply_due()
	t.check(not s.paused and not u.home.paused, "pause asked from the other planet's screen reaches home's clock")
	u.step()
	t.check(s.tick == 1 and u.tick == 701 and s.day_time == u.day_time, "one step everywhere")

func test_universe_command_reaches_its_planet(t) -> void:
	var u = _both()
	var away = u.bodies[AWAY]
	for i in 5:
		u.step()
	var was := [_marks(u.home, 0), _marks(away, 0), _marks(away, 1)]   # (a colony has its Home marker already)
	var h := Vector2i(away.players[1].colony.home)
	var c := Commands.waypoint_add(away.tick, h.x, h.y, "there", 1)    # a screen stamps the tick of the world it shows
	u.send(AWAY, c)
	t.check(int(c.get("body", 0)) == AWAY, "the command names its planet")
	u.step()
	t.check(_marks(u.home, 0) == was[0] and _marks(away, 0) == was[1] + 1, "body 1 reaches only body 1")
	c = Commands.waypoint_add(u.tick, h.x, h.y, "here", 1)
	u.send(0, c)
	t.check(not c.has("body"), "home is not named")
	u.step()
	t.check(_marks(u.home, 0) == was[0] + 1 and _marks(away, 0) == was[1] + 1, "without it, only home")
	# from the wire: the tick is the turn's (home's), numbers come back from JSON as floats
	var bare := Commands.waypoint_add(u.tick, h.x, h.y, "wire", 1)
	bare["by"] = 1
	for b in [1.0, 7, -1, "x", null, [], 0.5]:
		var m := bare.duplicate()
		m["body"] = b
		u.enqueue_net(m)
	u.apply_due()
	t.check(_marks(away, 1) == was[2] + 1 and _marks(u.home, 0) == was[0] + 1, "a planet that is not there takes nothing")
	bare["by"] = 0   # (here on both planets)
	for b in [7, -1, "x", null, [], 0.5, 1.5, 1e300]:
		var m := bare.duplicate()
		m["body"] = b
		t.check(u.body_of(m) == -1, "no planet %s" % [b])
		u.enqueue_net(m)
	u.apply_due()
	t.check(_marks(u.home, 0) == was[0] + 1 and _marks(away, 0) == was[1] + 1, "nor does home or the other planet take it")
	t.check(not u.home._queue.any(func(q): return q.has("body")) and not away._queue.any(func(q): return q.has("body")),
		"no Sim is ever handed the key")

func test_universe_save_and_load_two_planets(t) -> void:
	var u = _both()
	for i in 300:
		u.step()
	var home_text := _text(u.home)
	var d: Dictionary = JSON.parse_string(_text(u))
	t.check(int(d.version) == SaveSystem.SPACE_SAVE_VERSION and d.sim.has("space"), "two planets: a version older games refuse")
	d.sim.erase("space")
	d.version = JSON.parse_string(home_text).version
	t.check(JSON.stringify(d, "", true, true) == JSON.stringify(JSON.parse_string(home_text), "", true, true),
		"beside the planets it is home's own save")
	var r := _reload(u)
	t.check(r[0] == "" and r[1].ids == [0, AWAY], "it loads (%s)" % r[0])
	var twin = r[1]
	for id in [0, AWAY]:
		t.check(twin.bodies[id].state_hash() == u.bodies[id].state_hash(), "planet %d has its hash back" % id)
	t.check(Landing.is_away(twin.bodies[AWAY].world.gen), "and its settings")
	# what a load forgets on purpose (caches, targets) is the same for both after one round trip: they play on alike
	var r2 := _reload(twin)
	t.check(r2[0] == "" and _text(r2[1]) == _text(twin), "a second round trip gives the same text")
	for i in 300:
		twin.step()
		r2[1].step()
	for id in [0, AWAY]:
		t.check(twin.bodies[id].state_hash() == r2[1].bodies[id].state_hash(), "planet %d plays on alike" % id)

func test_universe_bad_saves_are_refused(t) -> void:
	var u = Universe.new()
	u.home.new_world(5)
	var s = Sim.new()
	s.new_world(6)
	u.add_body(AWAY, s)
	var text := SaveSystem.to_json(u, 1)
	t.check(SaveSystem.from_json(text, Sim.new()) != "", "a lone Sim refuses a save with other planets")
	t.check(SaveSystem.from_json(text, Universe.new()) == "", "a Universe takes it")
	var planet: Dictionary = JSON.parse_string(text).sim.space.bodies[0][1]
	var odd: Dictionary = planet.duplicate(true)
	odd["params"] = 7
	for bad in [7, {}, {"bodies": 3}, {"bodies": [7]}, {"bodies": [[1]]}, {"bodies": [[0, planet]]}, {"bodies": [[1.5, planet]]},
			{"bodies": [["1", planet]]}, {"bodies": [[1, 5]]}, {"bodies": [[2, planet], [1, planet]]},
			{"bodies": [[1, planet], [1, planet]]}, {"bodies": [[1000000, planet]]}, {"bodies": [[1, odd]]}]:
		var d: Dictionary = JSON.parse_string(text)
		d.sim.space = bad
		var fresh = Universe.new()
		t.check(SaveSystem.from_json(JSON.stringify(d, "", true, true), fresh) != "" and not fresh.has_away(),
			"refused: %s" % JSON.stringify(bad).left(40))
	var d2: Dictionary = JSON.parse_string(text)
	d2.sim.erase("space")
	t.check(SaveSystem.from_json(JSON.stringify(d2, "", true, true), Universe.new()) != "", "so is that version without planets")

# --- Two machines, two planets ---------------------------------------------------------------------------------------

func test_universe_two_planets_in_lockstep(t) -> void:
	var r := Rig.new(_both(91))
	r.run(20)
	r.join("Sam")
	r.run(60)
	for i in 40:                    # until his home colony has found its place to land
		if r.host.sim.players.size() < 2:
			r.run(30)
	var cl = r.cl
	t.check(cl != null and cl.sim != null and cl.uni.has_away() and r.why == "", "Sam is in with both planets (%s)" % r.why)
	var names := {}
	for i in Lockstep.slice_count(r.host.sim) + Lockstep.slice_count(r.host.uni.bodies[AWAY]):
		names[Lockstep.uni_pick(r.host.uni, i)] = true
	var want := {}
	for nm in Lockstep.slice_names(r.host.sim):
		want[nm] = true
	for nm in Lockstep.slice_names(r.host.uni.bodies[AWAY]):
		want["b1/" + nm] = true
	t.check(names == want, "every slice of both planets gets its turn, the other planet's as b1/...")
	# Sam's screen shows planet 1, the host's shows home
	var h := Vector2i(cl.uni.bodies[AWAY].players[1].colony.home)
	cl.uni.send(AWAY, Commands.waypoint_add(cl.sim.tick, h.x, h.y, "ore", 1))
	cl.uni.bodies[AWAY].enqueue(Commands.waypoint_add(cl.uni.bodies[AWAY].tick, h.x + 1, h.y, "ice", 1))
	r.host.sim.enqueue(Commands.waypoint_add(r.host.sim.tick, h.x, h.y, "home", 1))
	var was := [_marks(r.host.sim, 0), _marks(r.host.sim, 1), _marks(r.host.uni.bodies[AWAY], 0),
		_marks(r.host.uni.bodies[AWAY], 1)]
	r.run(200)
	for ls in [r.host, cl]:
		t.check(_marks(ls.uni.bodies[AWAY], 1) == was[3] + 2 and _marks(ls.sim, 1) == was[1] and _marks(ls.sim, 0) == was[0] + 1
			and _marks(ls.uni.bodies[AWAY], 0) == was[2], "each command landed on its planet, on both machines")
	t.check(r.why == "" and r.sums.size() >= 2, "still in step after %d checkpoints (%s)" % [r.sums.size(), r.why])
	for id in [0, AWAY]:
		r.settle()
		t.check(r.host.uni.bodies[id].state_hash() == cl.uni.bodies[id].state_hash(), "planet %d: same hash on both" % id)
	# a planet that went wrong on one machine is noticed and named
	cl.uni.bodies[AWAY].players[1].colony.stock[Defs.Res.LOGS] += 1
	r.run(200)
	t.check(r.why != "" and r.part.contains(" on planet 1 at tick"), "the desync names the planet: %s / %s" % [r.why, r.part])
	r.dispose()

# --- Nothing leaks ---------------------------------------------------------------------------------------------------

## One hosted game with two planets, played for a turn and left.
static func _round() -> Array:
	var u = Universe.new()
	u.home.new_world(5)
	var s = Sim.new()
	s.new_world(6)
	u.add_body(AWAY, s)
	var ls = Lockstep.new()
	ls.start_host(u, "Host")
	ls.pace = false
	ls.run_next()
	var refs: Array = []
	for o in [u, u.home, s, u.home.world, s.world, ls]:
		refs.append(weakref(o))
	ls.stop()
	return refs

func test_universe_leaving_frees_everything(t) -> void:
	var mem: Array = []
	var left := 0
	for i in 200:
		left += _round().filter(func(w): return w.get_ref() != null).size()
		if i % 50 == 49:
			mem.append([OS.get_static_memory_usage() / 1024, int(Performance.get_monitor(Performance.OBJECT_COUNT))])
	print("test_universe: 200 rounds, [KB, objects] every 50: %s" % [mem])
	t.check(left == 0, "%d objects outlived their game" % left)
	t.check(mem[3][1] <= mem[0][1] and mem[3][0] <= mem[0][0] + 1024, "memory is flat: %s" % [mem])

# --- A host and one client, everything through JSON --------------------------------------------------------------------

class Rig extends RefCounted:
	var host = Lockstep.new()
	var cl = null
	var why := ""                  # the first desync
	var part := ""                 # the part it was found in
	var sent: Array = []
	var snaps: Array = []
	var sums: Array = []           # the host's checkpoint hashes
	var _q: Array = []             # to the client
	var _up: Array = []            # to the host

	func _init(w) -> void:
		host.pace = false
		host.start_host(w, "Host")
		host.bundle_out.connect(_bundle)
		host.snapshot_out.connect(_snap)
		host.desynced.connect(_desync)
		host.desync_part.connect(_part)
		host.want_parts.connect(_want)
		host.checkpoint.connect(_sum)
	func _bundle(text: String) -> void:
		sent.append(text)
		if cl != null:
			_q.append(["b", text])
	func _snap(_slots: Array, u: int, text: String) -> void:
		snaps.append(RegEx.create_from_string("\"saved_at\":\\d+").sub(text, ""))
		_q.append(["snap", u, text, JSON.stringify(host.roster)])
	func _desync(info: Dictionary) -> void:
		if why == "":
			why = String(info.get("why", "?"))
	func _part(text: String, _info: Dictionary) -> void:
		if part == "":
			part = text
	func _want(slot: int, u: int) -> void:
		host.host_parts(slot, u, JSON.parse_string(JSON.stringify(cl.window_recs(u))))
	func _sum(_u: int, _tick: int, h: int) -> void:
		sums.append(h)
	func _to_host(m: Dictionary) -> void:
		_up.append(JSON.stringify(m))

	func join(name: String) -> void:
		cl = Lockstep.new()
		cl.pace = false
		cl.to_host.connect(_to_host)
		host.host_add_player(1, name, -1)

	func _pump() -> void:
		var q := _q
		_q = []
		for m in q:
			if m[0] == "b":
				if cl.sim != null:
					cl.client_bundle(JSON.parse_string(m[1]))
				continue
			var w = Universe.new()
			if SaveSystem.from_json(m[2], w) != "":
				why = "the snapshot does not load"
			elif cl.sim != null:
				cl.client_snap(w, m[1], JSON.parse_string(m[3]))
			else:
				cl.start_client(w, 1, m[1], JSON.parse_string(m[3]))
		var up := _up
		_up = []
		for text in up:
			var m = JSON.parse_string(text)
			if m.t == "in":
				host.host_input(1, int(m.u), m.c)
			elif m.t == "hash":
				host.host_hash(1, int(m.u), int(m.h), int(m.tick))

	func run(n: int) -> void:
		for i in n:
			if host.ready():
				host.run_next()
			_pump()
			if cl != null and cl.sim != null and cl.ready():
				cl.run_next()
			_pump()

	func settle() -> void:
		for i in 60:
			_pump()
			if cl.turn < host.turn and cl.ready():
				cl.run_next()

	func dispose() -> void:
		for ls in [host, cl]:
			if ls == null:
				continue
			ls.stop()
			for sg in ls.get_signal_list():
				for c in ls.get_signal_connection_list(sg.name):
					ls.disconnect(sg.name, c.callable)

# --- The server and the game hold every planet -------------------------------------------------------------------------

static func _sums(u) -> Array:
	return u.ids.map(func(id): return u.bodies[id].state_hash())

func scene_test_universe_server_and_game_keep_both(t) -> void:
	var dir: String = App._tmp(t) + "universe_app/"
	var store = WorldStore.new(dir + "worlds/")
	var id := String(store.create_world("Two Planets", 4242, Defs.Difficulty.CHILL, "").get("id", ""))
	var wd: String = store.world_dir(id)
	var u = _both()
	t.check(store.save_sim(id, u, 1) == "", "saved")
	var away: int = u.bodies[AWAY].state_hash()
	# a dedicated server
	var m = App._server(t, dir, ["--server", id, "--port=%d" % App.free_port(), "--name=Admin"])
	var s = m.server
	t.check(s != null and s.state == "ready", "the server is up (%s)" % ["" if s == null else s.why])
	if s == null or s.state != "ready":
		App._drop_server(t, m)
		store.delete_world(id)
		return
	s.net.log_lines = false
	t.check(s.live_uni().ids == [0, AWAY] and s.live_uni().bodies[AWAY].state_hash() == away, "it runs both planets")
	t.check(m.uni == s.live_uni() and m.sim == s.live_uni().home and s.live_sim() == m.sim, "main and server hold the same worlds")
	App._drop_server(t, m)   # (saves)
	var back = Universe.new()
	t.check(store.load_sim(id, back) == "" and back.ids == [0, AWAY] and back.bodies[AWAY].state_hash() == away, "its save has both")
	# a dated copy put back
	var made: Dictionary = Backup.make(wd, 1000000)
	var put: Dictionary = Backup.restore(wd, String(made.get("name", "")), 1000100)
	t.check(String(put.get("error", "?")) == "", "a copy with two planets can be put back (%s)" % [put])
	# the game itself
	m = App._game(t, dir)
	t.check(m.play_world(id) and m.uni.ids == [0, AWAY] and m.sim == m.uni.home, "the game opens both, on home")
	var a = m.uni.bodies[AWAY]
	var was := [_marks(m.uni.home, 0), _marks(a, 0)]
	m.sim = a   # looking at the other planet
	t.check(m.uni.ids == [0, AWAY], "the game goes on when the view moves")
	var h := Vector2i(a.players[1].colony.home)
	m._enq(Commands.waypoint_add(a.tick, h.x, h.y, "there", 1))
	m.uni.apply_due()
	t.check([_marks(m.uni.home, 0), _marks(a, 0)] == [was[0], was[1] + 1], "a command goes to the planet I see")
	m.sim = m.uni.home
	var sums := _sums(m.uni)
	t.check(m.save_world() == "", "saved from the game")
	back = Universe.new()
	t.check(store.load_sim(id, back) == "" and _sums(back) == sums, "and both hashes come back")
	App._end(m, Session.mp_ui)
