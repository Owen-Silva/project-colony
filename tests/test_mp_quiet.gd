extends RefCounted
## Lane srv-fin (net/MP_CONTRACT.md "Silence and time-outs"): a client in a world tells its player when the host has gone
## quiet, and gives the connection up after Session.QUIET_END_MS. Real Sessions over 127.0.0.1; the client's clock is
## ms_override (steps of STEP ms), the host is "frozen" by not ticking it.

const Session = preload("res://net/session.gd")
const Commands = preload("res://sim/commands.gd")
const Rig = preload("res://tests/net_rig.gd")
const STEP := 200
const WAITING := "Waiting for the server..."
const LOST := "Lost connection to the server. It may have closed, or the network dropped."

## Nothing the host sent is still on its way to c.
func _drain(r, c) -> void:
	for i in 60:
		c.tick(0.0)
		OS.delay_usec(1000)

## c plays on for `ms` of its own clock with a host that does nothing. Stops when c's session ends.
func _silent(r, c, ms: int) -> void:
	var left := ms
	while left > 0 and r.ended(c) == "":
		c.ms_override += STEP
		left -= STEP
		c.tick(0.0)

func _world(t, name: String, server := true) -> Array:
	var r = Rig.new(t, name, server)
	if r.h == null:
		return []
	var c = r.join("quiet-sam-key-0123456789", "Sam")
	t.check(r.inside(c), "%s: Sam is in the world: '%s'" % [name, r.ended(c)])
	c.ms_override = 1000000
	r.turns(5)
	_drain(r, c)
	return [r, c]

func test_mp_quiet_line_then_the_end(t) -> void:
	var w := _world(t, "quiet_end")
	if w.is_empty():
		return
	var r = w[0]
	var c = w[1]
	c._host_wait = ["Eve"]   # the last the host said before the line died
	_silent(r, c, Session.QUIET_NOTE_MS - 2 * STEP)
	t.check(c.line_now != WAITING, "before 4 s no word about the server: '%s'" % c.line_now)
	_silent(r, c, 4 * STEP)
	t.check(c.line_now == WAITING, "after 4 s the line says who we wait for: '%s'" % c.line_now)
	_silent(r, c, 10000)
	t.check(r.ended(c) == "" and c.line_now == WAITING, "after 15 s still waiting: '%s' '%s'" % [r.ended(c), c.line_now])
	_silent(r, c, 4000)
	t.check(r.ended(c) == "", "not over before 20 s: '%s'" % r.ended(c))
	_silent(r, c, 2000)
	t.check(r.ended(c) == LOST, "over at 20 s, in the usual words: '%s'" % r.ended(c))
	r.stop()

func test_mp_quiet_back_at_15_s(t) -> void:
	var w := _world(t, "quiet_back")
	if w.is_empty():
		return
	var r = w[0]
	var c = w[1]
	for freeze in [12000, 15000]:   # a host frozen while it saves; twice: the count starts over
		_silent(r, c, freeze)
		t.check(c.line_now == WAITING, "%d ms: the line is there: '%s'" % [freeze, c.line_now])
		t.check(r.turns(5), "%d ms: the host is back, the world runs" % freeze)
		r.pump(func(): return c.ls.turn >= r.h.ls.turn - 2 and c.line_now == "", 3000)
		t.check(c.line_now == "", "%d ms: the line went away by itself: '%s'" % [freeze, c.line_now])
		t.check(r.ended(c) == "" and String(r.row("Sam").get("state", "")) == "active", "%d ms: nobody was lost" % freeze)
		_drain(r, c)
	r.stop()

func test_mp_quiet_paused_world_is_not_quiet(t) -> void:
	var w := _world(t, "quiet_paused")
	if w.is_empty():
		return
	var r = w[0]
	var c = w[1]
	r.h.ls.host_sys(Commands.set_paused(r.h.ls.sim.tick, true))
	r.pump(func(): return c.ls.sim.paused, 5000)
	t.check(c.ls.sim.paused, "the world is paused")
	var most := 0
	for i in 300:   # 60 s of Sam's clock, the host sending what a paused world sends
		c.ms_override += STEP
		r.turns(1)
		c.tick(0.0)
		most = maxi(most, c._quiet)
	t.check(r.ended(c) == "" and c.line_now == "", "a minute of pause: no line, no end: '%s' '%s'" % [c.line_now, r.ended(c)])
	t.check(most < Session.QUIET_NOTE_MS, "a paused host is never quiet for 4 s: %d ms" % most)
	r.stop()

func test_mp_quiet_not_while_joining_or_naming(t) -> void:
	var r = Rig.new(t, "quiet_names", true)
	if r.h == null:
		return
	var c = r.client("quiet-new-key-0123456789", "Sam")
	var asked := [false]
	c.need_names.connect(func(): asked[0] = true)
	c.ms_override = 1000000
	r.pump(func(): return asked[0] or r.ended(c) != "", 8000)
	t.check(asked[0], "the host asks for names")
	_drain(r, c)
	_silent(r, c, 60000)
	t.check(r.ended(c) == "" and c._quiet == 0, "a minute of picking names is no silence: '%s'" % r.ended(c))
	c.send_names("Sam", "Samland")
	_silent(r, c, 60000)   # welcome and world still to come
	t.check(r.ended(c) == "" and c._quiet == 0, "nor is waiting for the world: '%s'" % r.ended(c))
	r.pump(func(): return r.inside(c), 8000)
	t.check(r.inside(c), "and Sam gets in")
	r.stop()

func test_mp_quiet_while_worlds_load(t) -> void:
	var w := _world(t, "quiet_load")
	if w.is_empty():
		return
	var r = w[0]
	var c = w[1]
	c.ls._await_snap = true   # out of step: waiting for the host's world
	_silent(r, c, 60000)
	t.check(r.ended(c) == "" and c._quiet == 0, "waiting for the host's world is no silence: '%s'" % r.ended(c))
	c.ls._await_snap = false
	c._reloaded(c.ls.sim)     # a friend joins: every machine re-loads its world, a slow host a while longer than me
	_silent(r, c, 60000)
	t.check(r.ended(c) == "", "a host loading its world for a minute is waited for: '%s'" % r.ended(c))
	t.check(c.line_now == WAITING, "and the line says so: '%s'" % c.line_now)
	r.turns(3)
	_drain(r, c)
	t.check(not c._host_loads, "its next word ends the long wait")
	_silent(r, c, Session.QUIET_END_MS + 2 * STEP)
	t.check(r.ended(c) == LOST, "then 20 s are 20 s again: '%s'" % r.ended(c))
	r.stop()

func test_mp_quiet_my_own_freeze_and_a_friends_game(t) -> void:
	var w := _world(t, "quiet_mine", false)
	if w.is_empty():
		return
	var r = w[0]
	var c = w[1]
	c.ms_override += 180000   # my laptop slept: one long frame, the host's words not read yet
	c.tick(0.0)
	t.check(r.ended(c) == "" and c._quiet <= Session.HELD_STEP_MS, "my own long frame is not the host's silence: %d" % c._quiet)
	_silent(r, c, 5000)
	t.check(c.line_now == "Waiting for the host...", "in a friend's game it is the host: '%s'" % c.line_now)
	r.stop()
