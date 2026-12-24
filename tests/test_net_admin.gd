extends RefCounted
## Lane net-fix B5, B6: what a ban stops, and "admin" messages from people who are not the admin. Real WebSockets on
## 127.0.0.1 (tests/net_rig.gd).

const Rig = preload("res://tests/net_rig.gd")
const Session = preload("res://net/session.gd")
const Commands = preload("res://sim/commands.gd")

const SAM := "admin-sam-key-0123456789abcdef"
const SAM2 := "admin-sam-new-key-0123456789ab"
const BOB := "admin-bob-key-0123456789abcdef"
const ANN := "admin-ann-key-0123456789abcdef"

## B5: a ban ends every code the banned player may know; friends with a colony never notice.
func test_net_admin_ban_changes_the_code(t) -> void:
	var r = Rig.new(t, "na_ban")
	if r.h == null:
		return
	var sam = r.join(SAM, "Sam")
	var bob = r.join(BOB, "Bob")
	t.check(r.inside(sam) and r.inside(bob) and r.turns(20), "Sam and Bob are in")
	var pid: int = sam.my_pid
	var bob_pid: int = bob.my_pid
	t.check(r.h.new_claim(pid) == "" and r.h.new_claim(bob_pid) == "", "claim codes for both")
	var claim: String = r.h.claim_info(pid).code
	var old: String = r.h.code
	var x = r.knock(ANN, old)   # someone (Sam's second window, say) is picking names on the old code
	var said: Array = []
	r.h.status.connect(func(line): said.append(String(line)))
	t.check(r.h.ban(pid) == "", "ban Sam")
	t.check(r.h.code != old and r.h.code.length() == old.length(), "the invite code is a new one")
	t.check(r.h.wm.code == r.h.code, "and it is the saved one")
	t.check(said.has("New invite code: %s" % r.h.code), "the host is told the new code")
	t.check(r.h.claim_info(pid).is_empty(), "Sam's claim code is gone")
	t.check(not r.h.claim_info(bob_pid).is_empty(), "Bob's is not")
	r.pump(func(): return r.ended(sam) != "" and x.why() != "", 4000)
	t.check(r.ended(sam) == "You can't join this world", "Sam is out: '%s'" % r.ended(sam))
	t.check(x.why().contains("invite code changed"), "names half picked on the old code: '%s'" % x.why())
	r.leave(sam)
	for y in [r.knock(SAM2, old), r.knock(SAM2, "", {"claim": claim})]:
		t.check(y.why() != "", "a new key with an old code is refused: '%s'" % y.why())
	r.leave(bob)
	r.wait(200)
	bob = r.join(BOB, "Bob", old)
	t.check(r.inside(bob) and bob.my_pid == bob_pid, "Bob comes back, old code and all: '%s'" % r.ended(bob))
	r.stop()

## war-l6: a ban sends the towns he holds home (the sim side: test_held_towns.gd test_a_banned_player); a kick does not.
func test_net_admin_ban_sends_towns_home(t) -> void:
	var r = Rig.new(t, "na_towns")
	if r.h == null:
		return
	var sam = r.join(SAM, "Sam")
	var bob = r.join(BOB, "Bob")
	t.check(r.inside(sam) and r.inside(bob) and r.turns(20), "Sam and Bob are in")
	var home := func(): return r.h.ls._sys.filter(func(c): return String(c.get("type", "")) == "towns_home").map(func(c): return int(c.pid))
	var asked: Array = []
	r.h.ls.request.connect(func(_slot, _pid, c): asked.append(String(c.type)))
	bob.ls.local_command(Commands.towns_home(0, sam.my_pid))
	bob.ls.local_command(Commands.set_paused(0, true))
	t.check(r.turns(30) and asked == ["pause"], "a client that sends it is dropped, not asked about: %s" % [asked])
	t.check(r.h.ban(0) != "" and r.h.ban(9) != "" and home.call().is_empty(), "nobody banned, nothing sent: %s" % [home.call()])
	t.check(r.h.kick(bob.my_pid) == "" and home.call().is_empty(), "a kick sends nothing: %s" % [home.call()])
	t.check(r.h.ban(sam.my_pid) == "" and home.call() == [sam.my_pid], "a ban sends Sam's towns home: %s" % [home.call()])
	r.wait(200)   # Bob is away by now
	t.check(r.h.ban(bob.my_pid) == "" and home.call().has(bob.my_pid), "and Bob's, banned while he is away: %s" % [home.call()])
	r.stop()

## v0.3.1 away: an offer to a banned player would wait for ever: the open one ends, a new one is refused with the
## reason. An offer to a friend who is only away goes on waiting.
func test_net_admin_ban_ends_the_offers(t) -> void:
	var r = Rig.new(t, "na_offers")
	if r.h == null:
		return
	var sam = r.join(SAM, "Sam")
	var bob = r.join(BOB, "Bob")
	var ann = r.join(ANN, "Ann")
	t.check(r.inside(sam) and r.inside(bob) and r.inside(ann) and r.turns(20), "all three are in")
	var pid: int = sam.my_pid
	var ann_pid: int = ann.my_pid
	for p in [pid, ann_pid]:
		bob.ls.local_command(Commands.pact(0, p, "offer", "ally"))
	t.check(r.turns(40), "the offers go out")
	var rel = r.h.ls.sim.relations
	t.check(rel.offer_of(bob.my_pid, pid) != 0 and rel.offer_of(bob.my_pid, ann_pid) != 0, "both offers wait")
	r.leave(ann)
	t.check(r.h.ban(pid) == "", "ban Sam")
	t.check(r.turns(60), "the world runs on")
	t.check(rel.offer_of(bob.my_pid, pid) == 0, "Bob's offer to banned Sam still waits")
	t.check(rel.offer_of(bob.my_pid, ann_pid) != 0, "his offer to Ann, who is only away, is gone")
	bob.ls.local_command(Commands.pact(0, pid, "offer", "ally"))
	t.check(r.turns(40), "a new offer goes out")
	r.wait(200)
	t.check(rel.offer_of(bob.my_pid, pid) == 0, "a new offer to banned Sam waits")
	t.check(bob.sys_lines.any(func(l): return String(l.text) == Session.T_DEAL_BANNED), "Bob hears why: %s" % [bob.sys_lines])
	t.check(bob.ls.sim.relations.offer_of(bob.my_pid, pid) == 0 and r.inside(bob), "Bob's PC agrees")
	r.leave(sam)
	r.stop()

## B5: on a server the admin plays from their own PC: the new code reaches their player list.
func test_net_admin_ban_on_a_server(t) -> void:
	var r = Rig.new(t, "na_server", true)
	if r.h == null:
		return
	var owen = r.join(Rig.HOST_KEY, "Owen")
	var sam = r.join(SAM, "Sam")
	t.check(r.inside(owen) and owen.my_pid == 0 and r.inside(sam), "the admin (colony %d) and Sam are in" % owen.my_pid)
	r.pump(func(): return owen.code == r.h.code, 3000)
	var old: String = r.h.code
	owen.ban(sam.my_pid)
	r.pump(func(): return r.h.code != old and owen.code == r.h.code, 4000)
	t.check(r.h.code != old and owen.code == r.h.code, "the admin's game has the new code")
	r.stop()

## B6: "admin" from a connection that is not a player does nothing; from a player who is not the admin it gets a no.
func test_net_admin_messages_from_others(t) -> void:
	var r = Rig.new(t, "na_others", true)
	if r.h == null:
		return
	var owen = r.join(Rig.HOST_KEY, "Owen")
	var sam = r.join(SAM, "Sam")
	t.check(r.inside(owen) and r.inside(sam), "the admin and Sam are in")
	var x = r.raw()
	r.pump(func(): return x.open(), 3000)
	x.say(r.hello(ANN, r.h.code))
	r.pump(func(): return not x.got.is_empty(), 3000)
	r.wait(300)
	var seen := [0]
	owen.roster_changed.connect(func(): seen[0] += 1)
	x.got.clear()
	for op in ["kick", "ban", "grant", "deny", "stop", "rotate_code"]:
		x.say({"t": "admin", "op": op, "pid": 1})
	r.wait(300)
	t.check(x.got.is_empty(), "someone picking names gets no answer: %s" % [x.got])
	t.check(seen[0] == 0, "and the admin hears nothing of it: %d" % seen[0])
	var notes: Array = []
	sam.admin_note.connect(func(op, why): notes.append([op, why]))
	sam._send_client({"t": "admin", "op": "kick", "pid": 0})
	r.wait(300)
	t.check(notes == [["kick", Session.NOT_ADMIN]], "Sam gets a no: %s" % [notes])
	t.check(seen[0] == 0, "the admin hears nothing of that either: %d" % seen[0])
	t.check(r.inside(owen) and r.inside(sam), "everyone is still in")
	r.stop()
