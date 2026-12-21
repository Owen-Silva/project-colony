extends RefCounted
## Lane net-fix B2: a player that is connected but does not play. The world waits for every player's input, so one that
## only pings would hold everyone up for good. Real WebSockets on 127.0.0.1 (tests/net_rig.gd).

const Rig = preload("res://tests/net_rig.gd")
const Session = preload("res://net/session.gd")

const SAM := "alive-sam-key-0123456789abcdef"
const BOB := "alive-bob-key-0123456789abcdef"

func test_net_alive_rule(t) -> void:
	var over: int = Session.NO_INPUT_MS + 1
	var p := {"state": "active", "seen": 500000, "held": over}
	t.check(Session.input_late(p, 500000), "held up past the limit: out, though heard from just now")
	p["held"] = Session.NO_INPUT_MS
	t.check(not Session.input_late(p, 500000), "at the limit: in")
	p = {"state": "active", "seen": 500000, "held": over, "load_ms": 500000 - Session.LOAD_MS}
	t.check(not Session.input_late(p, 500000), "loading a big world: LOAD_MS from the load's start")
	t.check(Session.input_late(p, 500001), "still loading after LOAD_MS: out, though it pings")
	for line in [Session.T_NO_INPUT_GUEST % 120]:
		t.check(line.length() <= 120 and Session.close_why(4001, line, true, false) == line, "the guest reads: %s" % line)

## A bare connection joins as a player would, then pings and never plays. The friend already in the world plays on.
func test_net_alive_pings_only(t) -> void:
	var r = Rig.new(t, "na_pings")
	if r.h == null:
		return
	r.h.no_input_ms = 1500
	var c = r.join(SAM, "Sam")
	t.check(r.inside(c) and r.turns(30), "Sam is in and the world runs: '%s'" % r.ended(c))
	var x = r.raw()
	r.pump(func(): return x.open(), 3000)
	x.say({"t": "hello", "proto": Session.PROTO, "ver": Session.game_version(), "key": BOB, "code": r.h.code})
	r.pump(func(): return x.got.size() > 0, 3000)
	x.say({"t": "names", "name": "Bob", "civ": "Bobland"})
	t.check(r.pump(func(): return String(r.row("Bob").get("state", "")) == "active", 5000), "Bob is sent the world: '%s'" % x.why())
	var ping := func(ms: int):
		var end := Time.get_ticks_msec() + ms
		while Time.get_ticks_msec() < end and not x.closed():
			x.say({"t": "ping", "ms": 1})
			r.wait(100)
	ping.call(3000)
	t.check(r.row("Bob").get("state", "") == "active", "Bob may be loading the world: kept past the limit")
	var at: int = r.h.ls.turn
	t.check(int(r.row("Bob").get("held", 0)) > 1500, "the world waits for him: %d ms" % int(r.row("Bob").get("held", 0)))
	r.row("Bob")["load_ms"] = Time.get_ticks_msec() - Session.LOAD_MS - 1   # as if LOAD_MS had passed
	ping.call(2000)
	t.check(x.why().begins_with("Timed out: the world waited"), "Bob is told why: '%s'" % x.why())
	t.check(r.turns(30) and r.h.ls.turn > at, "the world runs again")
	t.check(r.inside(c), "Sam is still in: '%s'" % r.ended(c))
	r.stop()

## A player who answers late, but does answer, is never taken out: each turn starts the count again.
func test_net_alive_slow_player_stays(t) -> void:
	var r = Rig.new(t, "na_slow")
	if r.h == null:
		return
	r.h.no_input_ms = 600
	var c = r.join(SAM, "Sam")
	t.check(r.inside(c) and r.turns(30), "Sam is in")
	r.pump(func(): return int(r.row("Sam").get("load_ms", 1)) == 0, 20000)
	t.check(int(r.row("Sam").get("load_ms", 1)) == 0, "his load is over")
	r.clients.erase(c)          # Sam's game now runs only when the test lets it: 300 ms apart
	for i in 12:
		r.wait(300)
		c.tick(0.0)
	t.check(r.row("Sam").get("state", "") == "active", "3.6 s of a slow game with a 0.6 s limit: still in")
	r.clients.append(c)
	t.check(r.turns(30) and r.inside(c), "and he plays on: '%s'" % r.ended(c))
	r.stop()
