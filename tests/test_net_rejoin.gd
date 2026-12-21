extends RefCounted
## Lane net-fix B4 and C4: a player who keeps coming back, and a player whose world keeps falling out of step. Everyone
## waits at each join and each reload, so both have a limit; a friend with a bad line must never meet it by accident.

const Rig = preload("res://tests/net_rig.gd")
const Session = preload("res://net/session.gd")
const WorldMp = preload("res://net/world_mp.gd")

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
	var kh := WorldMp.key_hash(SAM)
	var times: Array = r.h._join_log[kh]
	t.check(times.size() == Session.JOINS_MAX, "a refused try does not make the wait longer: %d" % times.size())
	times[0] = int(times[0]) - Session.JOINS_SPAN_MS   # as if the time had passed
	c2 = r.join(SAM, "Sam")
	t.check(r.inside(c2) and c2.my_pid == 1, "then he is back in his colony: '%s'" % r.ended(c2))
	t.check(r.turns(30) and r.inside(bob), "and the world runs")
	r.stop()

## B4: a server's admin is never kept out of their own server.
func test_net_rejoin_admin_is_free(t) -> void:
	var r = Rig.new(t, "nr_admin", true)
	if r.h == null:
		return
	for i in Session.JOINS_MAX + 2:
		var c = r.join(Rig.HOST_KEY, "Owen")
		t.check(r.inside(c) and c.my_pid == 0, "the admin's join %d: '%s'" % [i + 1, r.ended(c)])
		r.leave(c)
		r.wait(100)
	r.stop()
