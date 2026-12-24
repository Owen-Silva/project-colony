extends RefCounted
## Lane net-fix B3 and B8: when one player's connection holds the world up, everyone reads whose it is and the admin can
## remove them; nobody is taken out for being slow. And a server without its admin logs refused requests now and then.

const Rig = preload("res://tests/net_rig.gd")
const Session = preload("res://net/session.gd")
const Commands = preload("res://sim/commands.gd")

const SAM := "waiting-sam-key-0123456789abcdef"
const BOB := "waiting-bob-key-0123456789abcdef"

## B3, on a server: Bob's PC goes quiet. Sam and the admin both read it, late_pids names him for the player list, he is
## still a player seconds later, and the admin's Kick starts the world again.
func test_net_waiting_says_who(t) -> void:
	var r = Rig.new(t, "nw_who", true)
	if r.h == null:
		return
	var owen = r.join(Rig.HOST_KEY, "Owen")
	var sam = r.join(SAM, "Sam")
	var bob = r.join(BOB, "Bob")
	t.check(r.inside(owen) and r.inside(sam) and r.inside(bob), "the admin, Sam and Bob are in")
	var lines := {}
	for c in [owen, sam]:
		lines[c] = Label.new()
		c._label = lines[c]
	t.check(r.turns(60) and lines[sam].text == "" and sam.late_pids().is_empty(), "all is well: '%s'" % lines[sam].text)
	r.clients.erase(bob)
	r.pump(func(): return lines[owen].text != "" and lines[sam].text != "", 5000)
	for c in [owen, sam]:
		t.check(lines[c].text == "Waiting for Bob...", "%s reads: '%s'" % [c.my_name, lines[c].text])
		t.check(c.late_pids() == [bob.my_pid], "and the player list can mark Bob: %s" % [c.late_pids()])
	r.wait(3000)
	t.check(r.row("Bob").get("state", "") == "active", "nobody took Bob out")
	var at: int = r.h.ls.turn
	r.wait(300)
	t.check(r.h.ls.turn == at, "the world still waits for him")
	owen.kick(bob.my_pid)
	t.check(r.turns(60), "the admin's Kick starts the world again")
	r.pump(func(): return sam.late_pids().is_empty() and not lines[sam].text.begins_with("Waiting"), 3000)
	t.check(sam.late_pids().is_empty() and not lines[sam].text.begins_with("Waiting"), "the line is gone: '%s'" % lines[sam].text)
	r.clients.append(bob)
	r.pump(func(): return r.ended(bob) != "", 5000)
	t.check(r.ended(bob) != "", "Bob is told when his PC is back: '%s'" % r.ended(bob))
	r.stop()
	for l in lines.values():
		l.free()

## join-wait: the host's own line shows a notice for some seconds. The others still read at once who is waited for, and
## that nobody is any more.
func test_net_waiting_goes_out_under_a_notice(t) -> void:
	var r = Rig.new(t, "nw_note")
	if r.h == null:
		return
	var sam = r.join(SAM, "Sam")
	var bob = r.join(BOB, "Bob")
	t.check(r.inside(sam) and r.inside(bob) and r.turns(60), "Sam and Bob are in")
	r.h._note = "A notice"
	r.h._note_until = Time.get_ticks_msec() + 600000
	r.clients.erase(bob)
	r.pump(func(): return sam.line_now == "Waiting for Bob...", 5000)
	t.check(r.h.line_now == "A notice", "the host reads its notice: '%s'" % r.h.line_now)
	t.check(sam.line_now == "Waiting for Bob..." and sam.late_pids() == [bob.my_pid], "Sam reads who is waited for: '%s'" % sam.line_now)
	r.clients.append(bob)
	r.pump(func(): return sam.late_pids().is_empty(), 5000)
	t.check(r.h.line_now == "A notice" and sam.late_pids().is_empty() and not sam.line_now.begins_with("Waiting for Bob"),
		"and that he is back: '%s'" % sam.line_now)
	r.stop()

## B8: many requests of a player while no admin is online are one line in the log, not one each.
func test_net_waiting_requests_log_once(t) -> void:
	var r = Rig.new(t, "nw_asks", true)
	if r.h == null:
		return
	var sam = r.join(SAM, "Sam")
	t.check(r.inside(sam) and r.turns(20), "Sam is in, no admin")
	var d0: int = r.h.ls.sim.difficulty
	for i in 20:
		sam.ls.local_command(Commands.set_difficulty(sam.ls.sim.tick, 2 if d0 != 2 else 1))
		r.turns(2)
	r.turns(30)
	var n: int = r.logged("no admin online")
	t.check(n >= 1 and n <= 3, "20 requests, %d lines" % n)
	t.check(int(r.h.ls.sim.difficulty) == d0 and r.inside(sam), "and none of them ran")
	r.stop()
