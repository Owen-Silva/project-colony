extends RefCounted
## Lane join-hitch: the machine that gets the host's world (a joiner, or one out of step) loads it over several frames
## (Session._coming_*): the same world as in one frame, nothing lost that came meanwhile, and no thread left behind.

const Rig = preload("res://tests/net_rig.gd")
const Session = preload("res://net/session.gd")
const Sim = preload("res://sim/sim.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const Lockstep = preload("res://net/lockstep.gd")

## Until c is loading a world. false = it never was.
func _loading(r, c, ms := 8000) -> bool:
	return r.pump(func(): return c._coming != null, ms)

## c plays what the host has sent, then both must be the same.
func _same(t, r, c, what: String) -> void:
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 4000 and (c.ls.turn < r.h.ls.turn or c.ls.loading() or r.h.ls.loading()):
		if r.h.ls.loading():
			r.h.tick(0.0)
		c.tick(0.0)
		OS.delay_usec(500)
	t.check(c.ls.turn == r.h.ls.turn, "%s: the same turn (%d, host %d)" % [what, c.ls.turn, r.h.ls.turn])
	t.check(Lockstep.state_hash(c.ls.sim) == Lockstep.state_hash(r.h.ls.sim), what + ": the same world")

func test_net_join_load_join_then_resync(t) -> void:
	var r := Rig.new(t, "join_load")
	if r.h == null:
		return
	var c = r.client("jl-a", "Ann")
	var said: Array = []
	c.log_tap = func(line): said.append(String(line))
	t.check(_loading(r, c), "it loads the world over frames")
	t.check(c.ls.sim == null and c._coming != null, "no world yet")
	t.check(r.pump(func(): return r.inside(c), 8000), "Ann is in: '%s'" % r.ended(c))
	if not r.inside(c):
		r.stop()
		return
	var line := ""
	for l in said:
		if l.contains("loaded the host's world"):
			line = l
	t.check(line.contains(" frames)") and not line.contains(" 1 frames)"), "in several frames: '%s'" % line)
	t.check(r.turns(40), "the game goes on")
	_same(t, r, c, "after the join")
	t.check(r.h.ls.host_resync(c.ls.me), "the host heals Ann")
	t.check(_loading(r, c), "the healing world is loaded over frames too")
	t.check(c.ls.sim != null, "her old world is still there meanwhile")
	t.check(r.pump(func(): return c.ls.resyncs == 1, 8000), "healed: '%s'" % r.ended(c))
	t.check(r.turns(40), "the game goes on after it")
	_same(t, r, c, "after the healing")
	t.check(r.ended(c) == "" and c.ls.stopped == "", "nothing stopped: '%s'" % c.ls.stopped)
	r.stop()

## r.pump by the clock, as in the game (r.pump gives no time to pass: a paced host would run no turn). seen: session ->
## its frames with the world being loaded again.
func _paced(r, done: Callable, seen: Dictionary, ms := 20000) -> bool:
	var t0 := Time.get_ticks_msec()
	var last := Time.get_ticks_usec()
	while Time.get_ticks_msec() - t0 < ms:
		if done.call():
			return true
		var now := Time.get_ticks_usec()
		var dt := (now - last) / 1000000.0
		last = now
		for e in [r.h] + r.clients:
			e.tick(dt)
			if e.ls.loading():
				seen[e] = int(seen.get(e, 0)) + 1
		OS.delay_usec(500)
	return done.call()

## step_ms 0 = one part a frame, whatever the machine's speed (a world this small fits into one frame's 12 ms): the
## frame that copies it, then at least four parts (Sim.load_step) = FRAMES or more.
const FRAMES := 5

## The rig switches the pace off, and without it a join is one long frame. Here host and clients run by the clock, so
## the ones already in load their world again over frames, through real sessions: a first join, a second, a healing.
func test_net_join_load_paced_host_spreads_it(t) -> void:
	var r := Rig.new(t, "join_load_paced")
	if r.h == null:
		return
	r.h.ls.pace = true
	r.h.ls.step_ms = 0
	var seen := {}
	var a = r.client("jl-e", "Ann")
	a.ls.pace = true
	a.ls.step_ms = 0
	t.check(_paced(r, func(): return r.inside(a), seen), "Ann is in: '%s'" % r.ended(a))
	t.check(int(seen.get(r.h, 0)) >= FRAMES, "the host loaded over frames: %d" % int(seen.get(r.h, 0)))
	var goal: int = r.h.ls.turn + 15
	t.check(_paced(r, func(): return r.h.ls.turn >= goal, seen), "the game goes on")
	seen.clear()
	var b = r.client("jl-f", "Bob")
	b.ls.pace = true
	b.ls.step_ms = 0
	t.check(_paced(r, func(): return r.inside(b), seen), "Bob is in: '%s'" % r.ended(b))
	goal = r.h.ls.turn + 15
	t.check(_paced(r, func(): return r.h.ls.turn >= goal, seen), "the game goes on with both")
	t.check(int(seen.get(r.h, 0)) >= FRAMES and int(seen.get(a, 0)) >= FRAMES, "host and Ann loaded over frames: %d, %d" % [int(seen.get(r.h, 0)), int(seen.get(a, 0))])
	seen.clear()
	t.check(r.h.ls.host_resync(b.ls.me), "the host heals Bob")
	t.check(_paced(r, func(): return b.ls.resyncs == 1, seen), "healed: '%s'" % r.ended(b))
	goal = r.h.ls.turn + 15
	t.check(_paced(r, func(): return r.h.ls.turn >= goal, seen), "the game goes on after it")
	t.check(int(seen.get(r.h, 0)) >= FRAMES and int(seen.get(a, 0)) >= FRAMES, "again over frames: %d, %d" % [int(seen.get(r.h, 0)), int(seen.get(a, 0))])
	for c in [a, b]:
		c.ls.pace = false          # (_same gives no time to pass)
	_same(t, r, a, "Ann")
	_same(t, r, b, "Bob")
	t.check(a.ls.resyncs == 0 and b.ls.resyncs == 1, "nobody else fell out of step (%d, %d)" % [a.ls.resyncs, b.ls.resyncs])
	for e in [r.h, a, b]:
		t.check(e.ls.stopped == "", "nothing stopped: '%s'" % e.ls.stopped)
	r.stop()

func test_net_join_load_left_and_freed_in_the_middle(t) -> void:
	var r := Rig.new(t, "join_load_left")
	if r.h == null:
		return
	var a = r.client("jl-b", "Ann")
	t.check(_loading(r, a), "Ann loads")
	a.close()
	t.check(a._coming == null and a.ls.sim == null, "closed: nothing is loading any more")
	r.clients.erase(a)
	a.free()
	var b = r.client("jl-c", "Bob")
	t.check(_loading(r, b), "Bob loads")
	r.clients.erase(b)
	b.free()                       # without close(), as when the game quits
	t.check(r.turns(20), "the host plays on")
	var c = r.join("jl-d", "Cat")
	t.check(r.inside(c), "Cat gets in: '%s'" % r.ended(c))
	t.check(r.turns(20), "with Cat")
	_same(t, r, c, "Cat")
	r.stop()

## No network: the chunks are handed to it.
func _session(text: String):
	var c = Session.new()
	c.log_lines = false
	c.role = "client"
	c.set_meta("ended", "")
	c.ended.connect(func(w): c.set_meta("ended", w))
	var raw := text.to_utf8_buffer()
	var z := raw.compress(FileAccess.COMPRESSION_ZSTD)
	c._snap = {"t": "snap", "z": z.size(), "raw": raw.size(), "u": 7, "me": 0, "roster": {"0": {"name": "Owen", "from": 0, "pid": 0}}}
	c._snap_chunk(z.slice(0, 1000))
	c._snap_chunk(z.slice(1000))
	return c

## A save's text without the wall clock second it was made in: two saves of one world may be made in two seconds.
static func _undated(text: String) -> String:
	return RegEx.create_from_string("\"saved_at\":\\d+").sub(text, "\"saved_at\":0")

## Where two texts part, "" = nowhere.
static func _parts_at(a: String, b: String) -> String:
	if a == b:
		return ""
	var i := 0
	while i < mini(a.length(), b.length()) and a[i] == b[i]:
		i += 1
	return "from %d: %s | %s" % [i, a.substr(maxi(i - 40, 0), 80), b.substr(maxi(i - 40, 0), 80)]

func _run(c) -> int:
	for i in 20000:
		if c._coming == null:
			return i
		c._coming_run()
		OS.delay_usec(300)
	return -1

func test_net_join_load_same_as_one_frame(t) -> void:
	var s = Sim.new()
	s.new_game(99)
	for i in 300:
		s.step()
	var text := SaveSystem.to_json(s, 1)
	var whole = Sim.new()
	t.check(SaveSystem.from_json(text, whole) == "", "loads")
	var want := _undated(SaveSystem.to_json(whole, 1))
	for how in ["parts", "hurried"]:
		var c = _session(text)
		t.check(c._coming != null and c.ls.sim == null, how + ": it is loading")
		if how == "hurried":
			c._coming_run(true)
			t.check(c._coming == null, "all of it now")
		else:
			t.check(_run(c) > 2, "over frames")
		t.check(c.ls.sim != null and c.ls.turn == 7, how + ": it is in, at the host's turn")
		if c.ls.sim != null:
			t.check(Lockstep.state_hash(c.ls.sim) == Lockstep.state_hash(whole), how + ": the same world")
			var diff := _parts_at(want, _undated(SaveSystem.to_json(c.ls.sim, 1)))
			t.check(diff == "", "%s: the same text %s" % [how, diff])
		c.close()
		c.free()

func test_net_join_load_a_broken_world(t) -> void:
	for text in ["not a world " + "x".repeat(3000), "{\"format\": \"other\", \"pad\": \"%s\"}" % "x".repeat(3000)]:
		var c = _session(text)
		_run(c)
		t.check(c._coming == null and c.ls.sim == null, "nothing was loaded")
		t.check(String(c.get_meta("ended")).begins_with("The world did not load: "), "and it says so: '%s'" % c.get_meta("ended"))
		c.free()

## A real world that lost its end on the way (whole as a package, so only the text is broken): nothing of it is used.
func test_net_join_load_half_a_world(t) -> void:
	var s = Sim.new()
	s.new_game(99)
	var text := SaveSystem.to_json(s, 1)
	for how in ["parts", "hurried"]:
		var c = _session(text.left(text.length() / 2))
		if how == "hurried":
			c._coming_run(true)
		else:
			_run(c)
		t.check(c._coming == null and c.ls.sim == null, how + ": nothing was loaded")
		t.check(String(c.get_meta("ended")) == "The world did not load: not a JSON object", "%s: and it says so: '%s'" % [how, c.get_meta("ended")])
		c.free()
