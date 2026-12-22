extends RefCounted
## Lane join-3: what no single lane could test. Signed logins (net-key) with deals, pacts, letters and civ papers; and a
## civ's host at a town (war-l1) under the real sun and live weather, on a host and on a player who joins mid-fight.

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const Diplo = preload("res://sim/civs/diplo.gd")
const Weather = preload("res://sim/weather.gd")
const Sun = preload("res://sim/sun.gd")
const WD = preload("res://sim/weather_defs.gd")
const AD = preload("res://sim/army/army_defs.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const PlayerId = preload("res://net/player_id.gd")
const Rig = preload("res://tests/net_rig.gd")
const TL = preload("res://tests/test_letters.gd")
const TD = preload("res://tests/test_deals.gd")
const TCD = preload("res://tests/test_civ_diplo.gd")
const TW = preload("res://tests/test_civ_war.gd")
const TestLockstep = preload("res://tests/test_lockstep.gd")

const SAM := "join3-sam"
const BOB := "join3-bob"
const EVE := "join3-eve"

## What colony 1 has with others, as sim `s` tells it: [the deal's state, the pact, the letter's text, the civ paper's state].
static func _has(s, deal: int, paper: int) -> Array:
	var texts: Array = []
	for l in s.letters.letters:
		if int(l.to) == 1:
			texts.append(String(l.text))
	return [String(s.deals.deal(deal).get("state", "gone")), s.relations.pact_of(0, 1), texts.has("Meet me at the ford"),
		String(s.diplo.paper(paper).get("state", "gone")), int(s.diplo.paper(paper).get("pid", -1))]

## Sam (colony 1) has an offer waiting, peace with Owen, a letter and a signed civ paper. He leaves and comes back with
## his key: all four are his, he can act on them, and Bob's PC, there all along, agrees on every hash.
func test_join3_login_keeps_deals_pacts_letters_papers(t) -> void:
	var s = TD._stocked(t, 701)
	if s == null:
		return
	var cid := int(s.civs.civ_ids()[0])
	s.players[1].trade.meet(s, cid, "test")
	TD._do(s, 0, Commands.pact(s.tick, 1, "offer", "peace"))
	TD._do(s, 1, Commands.pact(s.tick, 0, "accept", "peace"))
	TL._send(s, 0, 1, "Meet me at the ford")
	TD._walk_all(s)
	TD._home_all(s)
	var deal := TD._offer(s)
	TD._walk_all(s)
	var d: Dictionary = TCD._signed(s, cid, [{"k": "trade", "s": 1, "n": 10}], 20, 0, 1)
	var paper := int(d.id)
	var want := ["waiting", 1, true, "signed", 1]
	t.check(_has(s, deal, paper) == want, "the world has all four: %s" % [_has(s, deal, paper)])
	var r = Rig.new(t, "join3_login", false, s)
	if r.h == null:
		return
	var id: String = PlayerId.labelled(SAM).id
	r.h.wm.lock(id, 1)
	var bad: Array = []
	r.h.ls.desynced.connect(func(i): bad.append(i))
	var bob = r.join(BOB, "Bob")
	t.check(r.inside(bob) and bob.my_pid == 2, "Bob is new, colony %d '%s'" % [bob.my_pid, r.ended(bob)])
	var sam = r.join(SAM, "Sam")
	t.check(r.inside(sam) and sam.my_pid == 1 and _has(sam.ls.sim, deal, paper) == want, "Sam's PC has them: %s" % [_has(sam.ls.sim, deal, paper)])
	t.check(r.turns(100), "the world runs")
	r.leave(sam)
	t.check(r.turns(100), "and on without him")
	sam = r.join(SAM, "Sam")
	t.check(r.inside(sam) and sam.my_pid == 1, "the same key is the same colony: %d '%s'" % [sam.my_pid, r.ended(sam)])
	for x in [r.h, sam, bob]:
		t.check(_has(x.ls.sim, deal, paper) == want, "still his: %s" % [_has(x.ls.sim, deal, paper)])
	var fake = r.join(EVE, "Sam")
	t.check(not r.inside(fake) and r.ended(fake).contains("name is taken"), "his name with another key gets nobody in: '%s'" % r.ended(fake))
	r.leave(fake)
	var eve = r.join(EVE, "Eve")
	t.check(r.inside(eve) and eve.my_pid == 3, "Eve is a colony of her own: %d '%s'" % [eve.my_pid, r.ended(eve)])
	if not r.inside(eve):
		r.stop()
		return
	eve.ls.local_command(Commands.deal_decline(0, deal))
	eve.ls.local_command(Commands.diplo_break(0, paper))
	t.check(r.turns(60) and _has(r.h.ls.sim, deal, paper) == want, "and can end nothing of his: %s" % [_has(r.h.ls.sim, deal, paper)])
	sam.ls.local_command(Commands.deal_decline(0, deal))
	sam.ls.local_command(Commands.diplo_break(0, paper))
	sam.ls.local_command(Commands.pact(0, 0, "break", "peace"))
	t.check(r.turns(60), "his answers go out")
	var now := _has(r.h.ls.sim, deal, paper)
	t.check(now[0] == "declined" and now[3] == "broken", "he can: %s" % [now])
	t.check(r.h.ls.sim.relations.pact_left(0, 1, r.h.ls.sim.tick) > 0, "his notice on the peace runs")
	t.check(r.turns(200), "two more hash checks")
	r.wait(200)
	for x in [sam, bob, eve]:
		t.check(r.inside(x) and x.ls.sim.state_hash() != 0 and _has(x.ls.sim, deal, paper) == now, "every PC agrees: %s '%s'" % [_has(x.ls.sim, deal, paper), r.ended(x)])
	t.check(bad.is_empty(), "no PC fell out of step: %s" % [bad])
	r.stop()

## A civ's host is at the town, with defenders, in a storm and a real night; a guest joins mid-fight. The two PCs and a
## world loaded from the host's save stay equal to the end of the run.
func test_join3_war_in_sun_and_weather(t) -> void:
	var w: Array = TW._here(t)
	var s = w[0]
	if s == null or TW._state(s, w[1]) != TW.St.HERE:
		return
	var cid: int = w[1]
	s.sun_on = true
	s.sun_since = s.tick - 2 * Defs.DAY_TICKS
	for p in s.players:
		p.joined = s.sun_since
	var h: Vector2i = s.colony.home
	s.day_time = posmod(Defs.DAY_TICKS - 1500 - Sun.offset(h.x), Defs.DAY_TICKS)   # home: the last of the night
	s._wx_start(false)
	Weather.force(s, WD.RAIN, h.x, h.y, 30 * 600, 3)
	var us: PackedInt32Array = s.civ_war._units(s, s.civ_war.rows[cid])
	for i in 5:   # defenders beside the host, so blood flows from the first turns
		s.army.spawn("swordsman", 0, s.army.x[us[i]] + 2 * Defs.SUB, s.army.y[us[i]])
	var n0 := int(s.army.live)
	var L = TestLockstep.Loop.new(0, s)
	L.run(200)
	t.check(L.host.sim.colony.storm_now and L.host.sim.weather_on and L.host.sim.sun_on, "a storm over the town, the real sun on")
	L.join()
	L.run(120)
	t.check(L.cl.sim != null and TW._state(L.cl.sim, cid) == TW.St.HERE, "the guest came while the host is at the town")
	var copy = Sim.new()
	t.check(SaveSystem.from_json(SaveSystem.to_json(L.host.sim, 1), copy) == "" and copy.state_hash() == L.host.sim.state_hash(), "save and load, same hash")
	var night := 0
	for i in 20:
		L.run(90)
		if L.host.sim.is_night():
			night += 1
		while L.cl.turn < L.host.turn and L.cl.ready():
			L.cl.run_next()
		if L.cl.turn == L.host.turn and L.cl.sim.state_hash() != L.host.sim.state_hash():
			t.check(false, "hashes differ at turn %d" % L.host.turn)
			break
	t.check(L.cl.turn == L.host.turn and L.cl.sim.state_hash() == L.host.sim.state_hash(), "host and guest equal at turn %d (%d of 20 looks at night)" % [L.host.turn, night])
	t.check(night > 0 and night < 20, "part of it in the dark, part by day: %d of 20" % night)
	t.check(L.desyncs.is_empty() and L.reloads == 0, "no desync (%s), %d reloads" % [L.desyncs, L.reloads])
	t.check(int(L.host.sim.army.live) < n0 or int(L.host.sim.civ_war.rows[cid].lost) > 0, "they fought: %d of %d live, %d lost" % [
		L.host.sim.army.live, n0, L.host.sim.civ_war.rows[cid].lost])
	t.check(Weather.table(L.cl.sim) == Weather.table(L.host.sim), "the same weather table")
	L.dispose()
