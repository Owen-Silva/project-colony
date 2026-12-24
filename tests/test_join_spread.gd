extends RefCounted
## Lane join-hitch: a join's reload spread over several frames (Lockstep.spread, Sim.load_step) gives the world the
## one-frame reload gives, at the same turn, on every machine. (Late worlds: tools/qa/join_equal.gd.)

const Sim = preload("res://sim/sim.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const Lockstep = preload("res://net/lockstep.gd")
const Bot = preload("res://tests/lockstep_bot.gd")

## A host and clients in memory; every message goes through JSON, in order. Slot -> its engine (null = joining).
class Net extends RefCounted:
	var host = Lockstep.new()
	var cls := {}
	var bots := {0: Bot.new(0)}
	var acted := {}                # slot -> the turn its bot last acted in
	var q: Array = []
	var desyncs: Array = []
	var held := 0                  # frames the host's turns were held by a reload
	var snaps := 0
	func setup(e, spread: bool) -> void:
		e.spread = spread
		e.pace = spread            # (spread is for a paced game only)
		e.adaptive = false
		e.turns_per_advance = 1
		e.desynced.connect(func(i): desyncs.append(i))
	func start(seed: int, spread: bool) -> void:
		var s = Sim.new()
		s.new_game(seed)
		setup(host, spread)
		host.start_host(s, "Host")
		host.bundle_out.connect(func(b): q.append(["b", b]))
		host.snapshot_out.connect(func(slots, u, text): q.append(["snap", slots, u, text, host.roster.duplicate(true)]))
	func join(slot: int, spread: bool) -> void:
		var e = Lockstep.new()
		setup(e, spread)
		e.to_host.connect(func(m): _to_host(slot, JSON.parse_string(JSON.stringify(m))))
		cls[slot] = e
		bots[slot] = Bot.new(slot)
		host.host_add_player(slot, "P%d" % slot)
	func _to_host(slot: int, m) -> void:
		if m.t == "in":
			host.host_input(slot, int(m.u), m.c)
		elif m.t == "hash":
			host.host_hash(slot, int(m.u), int(m.h), int(m.tick))
	func pump() -> void:
		var now := q
		q = []
		for m in now:
			for slot in cls:
				var e = cls[slot]
				if m[0] == "b":
					if e.sim != null:
						e.client_bundle(JSON.parse_string(m[1]))
				elif m[1].has(slot):
					var s = Sim.new()
					SaveSystem.from_json(m[3], s)
					snaps += 1
					e.start_client(s, slot, m[2], JSON.parse_string(JSON.stringify(m[4])))
	func frame() -> void:
		var was: bool = host.loading()
		for slot in [0] + cls.keys():
			var e = host if slot == 0 else cls[slot]
			if e.sim == null:
				continue
			if not e.loading() and bots.has(slot) and acted.get(slot, -1) != e.turn:
				acted[slot] = e.turn
				bots[slot].act(e.sim, e.turn)
			e.advance(Lockstep.TURN_DT)
		if was:
			held += 1
			OS.delay_usec(500)
		pump()
	func run_to(turn: int) -> bool:
		for i in 40000:
			if host.turn >= turn and not host.loading():
				return true
			frame()
		return false
	## Everyone runs what is out, to the host's turn. (No new turn on the host.)
	func settle() -> void:
		for i in 4000:
			pump()
			var all := true
			for e in cls.values():
				if e.loading() or e.turn < host.turn:
					all = false
					e.advance(Lockstep.TURN_DT)
			if all:
				return
			OS.delay_usec(200)
	func dispose() -> void:
		for o in [host] + cls.values():
			o.stop()
			for sg in o.get_signal_list():
				for c in o.get_signal_connection_list(sg.name):
					o.disconnect(sg.name, c.callable)
		cls.clear()

func test_join_spread_every_machine_the_same(t) -> void:
	var N := Net.new()
	N.start(424242, true)
	t.check(N.run_to(60), "the host plays alone")
	N.join(1, true)
	t.check(N.run_to(200), "a first player is in")
	N.join(2, false)
	t.check(N.run_to(400), "a second one, whose machine loads in one frame")
	N.join(3, true)
	t.check(N.run_to(700), "a third one")
	N.settle()
	t.check(N.held > 0, "the host's reload took frames: %d" % N.held)
	t.check(N.snaps == 3, "every joiner got the world once")
	t.check(N.desyncs.is_empty(), "no desync: %s" % [N.desyncs])
	var want: int = Lockstep.state_hash(N.host.sim)
	for slot in N.cls:
		var e = N.cls[slot]
		t.check(e.turn == N.host.turn, "player %d is at the host's turn" % slot)
		t.check(Lockstep.state_hash(e.sim) == want, "player %d has the host's world" % slot)
	N.dispose()

func test_join_spread_same_as_one_frame(t) -> void:
	var got: Array = []
	for spread in [false, true]:
		var N := Net.new()
		N.start(515, spread)
		N.run_to(50)
		N.join(1, spread)
		N.bots.erase(1)            # (when a player's own commands leave depends on the clock, not on the reload)
		N.run_to(301)
		got.append([N.host.turn, N.host.sim.tick, Lockstep.state_hash(N.host.sim)])
		N.dispose()
	t.check(got[1] == got[0], "the turn, the tick and the world")

func test_join_spread_left_in_the_middle(t) -> void:
	var N := Net.new()
	N.start(77, true)
	N.run_to(30)
	N.join(1, true)
	for i in 400:
		if N.host.loading():
			break
		N.frame()
	t.check(N.host.loading(), "the reload is running")
	t.check(not N.host.ready(), "no turn may run meanwhile")
	var u: int = N.host.turn
	N.host.stop()                  # the session closes
	t.check(not N.host.loading() and N.host.turn == u, "stopped: the thread is over, nothing ran")
	N.dispose()

## Dropped without stop(): the thread is waited for and nothing complains (a script error fails the test).
func test_join_spread_freed_in_the_middle(t) -> void:
	var s = Sim.new()
	s.new_game(78)
	var h = Lockstep.new()
	h.spread = true
	h.adaptive = false
	h.start_host(s, "Host")
	h.host_add_player(1, "P1")
	for i in 400:
		h.advance(Lockstep.TURN_DT)
		if h.loading():
			break
	t.check(h.loading() and h._rj.has("th"), "the reload is running, on its thread")
	if not h.loading():
		return
	var th: Thread = h._rj.th
	var w: WeakRef = weakref(h)
	t.check(th.is_started(), "the thread was started")
	h = null
	t.check(w.get_ref() == null, "the engine is gone")
	t.check(not th.is_started(), "its thread was waited for")

func test_join_spread_load_steps_text(t) -> void:
	var a = Sim.new()
	a.new_game(99)
	for i in 200:
		a.step()
	var text := SaveSystem.to_json(a, 1)
	var whole = Sim.new()
	t.check(SaveSystem.from_json(text, whole) == "", "loads")
	var got: Array = SaveSystem.unpack(JSON.parse_string(text))
	var parts = Sim.new()
	var n := 0
	while parts.load_step(got[1], n):
		n += 1
	t.check(n >= 3, "in parts: %d" % n)
	t.check(Lockstep.state_hash(parts) == Lockstep.state_hash(whole), "same world")
	t.check(SaveSystem.to_text(SaveSystem.to_save(parts, 1).sim) == SaveSystem.to_text(SaveSystem.to_save(whole, 1).sim), "same text")
