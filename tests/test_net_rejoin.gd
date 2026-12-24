extends RefCounted
## Lane net-fix B4 and C4: a player who keeps coming back, and a player whose world keeps falling out of step. Everyone
## waits at each join and each reload, so both have a limit; a friend with a bad line must never meet it by accident.

const Rig = preload("res://tests/net_rig.gd")
const Session = preload("res://net/session.gd")

const SAM := "rejoin-sam-key-0123456789abcdef"
const BOB := "rejoin-bob-key-0123456789abcdef"

## B4: JOINS_MAX joins in a row are fine; the next is told how long to wait, and gets in once that time has passed.
func test_net_rejoin_limit(t) -> void:
	t.check(Session.JOINS_MAX >= 4, "a friend whose line drops a few times in 5 minutes is let in: %d" % Session.JOINS_MAX)
	t.check((Session.T_JOIN_WAIT % (Session.JOINS_SPAN_MS / 1000)).length() <= 120, "the reason fits the close frame")
	var r = Rig.new(t, "nr_limit")
	if r.h == null:
		return
	for i in Session.JOINS_MAX:
		var c = r.join(SAM, "Sam")
		t.check(r.inside(c) and c.my_pid == 1, "join %d: colony %d '%s'" % [i + 1, c.my_pid, r.ended(c)])
		r.leave(c)
		r.wait(100)
	var c2 = r.join(SAM, "Sam")
	t.check(not r.inside(c2) and r.ended(c2).contains("Try again in"), "one more has to wait: '%s'" % r.ended(c2))
	r.leave(c2)
	var bob = r.join(BOB, "Bob")
	t.check(r.inside(bob), "nobody else has to: '%s'" % r.ended(bob))
	var kh: String = Session.PlayerId.labelled(SAM).id
	var times: Array = r.h._join_log[kh]
	t.check(times.size() == Session.JOINS_MAX, "a refused try does not make the wait longer: %d" % times.size())
	times[0] = int(times[0]) - Session.JOINS_SPAN_MS   # as if the time had passed
	c2 = r.join(SAM, "Sam")
	t.check(r.inside(c2) and c2.my_pid == 1, "then he is back in his colony: '%s'" % r.ended(c2))
	t.check(r.turns(30) and r.inside(bob), "and the world runs")
	r.stop()

## join-wait: the limit is for a server's admin too: everyone waits at his joins as at anybody's. (It used to let him by.)
func test_net_rejoin_admin_has_the_limit_too(t) -> void:
	var r = Rig.new(t, "nr_admin", true)
	if r.h == null:
		return
	for i in Session.JOINS_MAX:
		var c = r.join(Rig.HOST_KEY, "Owen")
		t.check(r.inside(c) and c.my_pid == 0, "the admin's join %d: '%s'" % [i + 1, r.ended(c)])
		r.leave(c)
		r.wait(100)
	var c2 = r.join(Rig.HOST_KEY, "Owen")
	t.check(not r.inside(c2) and r.ended(c2).contains("Try again in"), "one more has to wait: '%s'" % r.ended(c2))
	r.leave(c2)
	r.stop()

const TestLockstep = preload("res://tests/test_lockstep.gd")
const Lockstep = preload("res://net/lockstep.gd")

## C4: the world reloads for everyone at each resync, so leaving and coming back gives no new ones: RESYNC_MAX within
## RESYNC_SPAN turns is a colony's, not a connection's. Later it has them again.
func test_net_rejoin_keeps_the_resync_count(t) -> void:
	var L = TestLockstep.Loop.new(515151)
	L.run(20)
	L.join()
	L.run(60)
	var h = L.host
	var no: Array = []
	h.resync_refused.connect(func(slot, _why): no.append(slot))
	for i in Lockstep.RESYNC_MAX:
		t.check(h.host_resync(1), "reload %d" % (i + 1))
		L.run(30)
	t.check(L.reloads >= 1 and no.is_empty(), "each one ran: %d" % L.reloads)
	var pid: int = h.pid_of_slot(1)
	t.check(pid >= 1 and (h._resync_log.get(pid, []) as Array).size() == Lockstep.RESYNC_MAX, "counted: %s" % [h._resync_log])
	h.host_remove_player(1)
	h.roster[2] = {"name": "Sam", "pid": pid, "from": h.turn}   # the same colony on its next connection
	t.check(not h.host_resync(2) and no == [2], "back on a new connection: no more of them: %s" % [no])
	h.roster[3] = {"name": "Bob", "pid": pid + 1, "from": h.turn}
	t.check(h.host_resync(3), "another colony has its own count")
	h.turn += Lockstep.RESYNC_SPAN
	t.check(h.host_resync(2), "and five minutes later so has this one")
	L.dispose()

## C4: a colony that found no place to land moves those behind it down one: the counts move along.
func test_net_rejoin_resync_count_moves_with_the_pid(t) -> void:
	var L = TestLockstep.Loop.new(515152)
	L.run(5)
	var h = L.host
	h._resync_log = {1: [1], 2: [2], 3: [3, 4]}
	h._landing_failed(2)
	t.check(h._resync_log == {1: [1], 2: [3, 4]}, "2 is gone, 3 is 2: %s" % [h._resync_log])
	L.dispose()
