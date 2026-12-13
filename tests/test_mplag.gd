extends RefCounted
## Lane v021-mp-lag: the adaptive input delay (net/lockstep.gd "Input delay") and the own-hero prediction
## (game/hero_predict.gd). Loopback like test_lockstep: a host and a client Lockstep in memory, every message through
## JSON. The delay changes are forced with host_set_delay (pace is off here, so the adaptive pick stays out of the way);
## the pick itself is tested on its own with made-up round trips.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Commands = preload("res://sim/commands.gd")
const Lockstep = preload("res://net/lockstep.gd")
const Bot = preload("res://tests/lockstep_bot.gd")
const HeroPredict = preload("res://game/hero_predict.gd")
const MeView = preload("res://game/me_view.gd")
const TestLockstep = preload("res://tests/test_lockstep.gd")

## Brings the client to the host's turn (no new inputs).
static func _catch_up(L) -> void:
	var guard := 0
	while L.cl.turn < L.host.turn and guard < 80:
		L.pump()
		if L.cl.ready():
			L.cl.run_next()
		L.pump()
		guard += 1

## Counts the PLAYER commands a machine sends (they all must run, on every machine) by wrapping its sim's net_out.
class Counter extends RefCounted:
	var n := 0
	var ls
	func _init(p_ls) -> void:
		ls = p_ls
		ls.sim.net_out = _out
	func _out(cmd: Dictionary) -> void:
		if Commands.scope_of(String(cmd.get("type", ""))) == Commands.PLAYER:
			n += 1
		ls.local_command(cmd)

## Every "dl" the host's bundles state, in order.
class DlLog extends RefCounted:
	var dls: Array = []
	func on_bundle(text: String) -> void:
		var b = JSON.parse_string(text)
		if b is Dictionary and b.has("dl"):
			dls.append(int(b.dl))

static func _has_wp(s, pid: int, name: String) -> bool:
	for w in s.players[pid].explore.waypoints:
		if String(w.get("name", "")) == name:
			return true
	return false

func test_mplag_delay_changes_up_and_down_stay_equal(t) -> void:
	var L = TestLockstep.Loop.new(515151)
	var hb := Bot.new(0)
	var cb := Bot.new(1)
	var dlog := DlLog.new()
	L.host.bundle_out.connect(dlog.on_bundle)
	var dls: Array = dlog.dls
	L.run(40, hb)
	L.join()
	L.run(200, hb, cb)
	L.run(30)                                    # quiet: nothing sent is still waiting to run
	_catch_up(L)
	t.check(L.cl.sim != null and L.cl.turn == L.host.turn, "client joined and caught up: %d / %d" % [L.cl.turn, L.host.turn])
	var hc := Counter.new(L.host)
	var cc := Counter.new(L.cl)
	var h0 := int(L.host.ran_cmds.get(0, 0))
	var c0 := int(L.host.ran_cmds.get(1, 0))
	var c0_cl := int(L.cl.ran_cmds.get(1, 0))
	var h0_cl := int(L.cl.ran_cmds.get(0, 0))
	var seen: Array = []
	for d in [2, 12, 3, 1, 9, 4, 12, 2, 6]:      # up and down, steps of one and big jumps, the floor and the ceiling
		L.host.host_set_delay(d)
		L.run(110, hb, cb)
		seen.append([L.host.delay, L.cl.delay])
	L.run(40)                                    # quiet again: every input sent runs before the count
	_catch_up(L)
	for i in seen.size():
		t.check(int(seen[i][0]) == int(seen[i][1]), "both machines on the same delay after change %d: %s" % [i, seen[i]])
	t.check(dls.has(2) and dls.has(12) and dls.has(1) and dls.has(9), "the changes went out as dl: %s" % [dls])
	t.check(L.desyncs.is_empty(), "no desync across the delay changes: %s" % [L.desyncs])
	t.check(L.cl.turn == L.host.turn, "same turn: %d vs %d" % [L.cl.turn, L.host.turn])
	t.check(Lockstep.state_hash(L.cl.sim) == Lockstep.state_hash(L.host.sim), "same state hash at turn %d" % L.host.turn)
	t.check(L.host.late_carried == 0, "no late input (the send-through rule keeps every input in time): %d" % L.host.late_carried)
	# No input dropped: every PLAYER command each machine sent ran, on both machines.
	var h_ran := int(L.host.ran_cmds.get(0, 0)) - h0
	var c_ran := int(L.host.ran_cmds.get(1, 0)) - c0
	t.check(hc.n > 20 and cc.n > 20, "both bots sent commands: %d / %d" % [hc.n, cc.n])
	t.check(h_ran == hc.n, "host: all %d commands ran on the host (ran %d)" % [hc.n, h_ran])
	t.check(c_ran == cc.n, "guest: all %d commands ran on the host (ran %d)" % [cc.n, c_ran])
	t.check(int(L.cl.ran_cmds.get(1, 0)) - c0_cl == c_ran and int(L.cl.ran_cmds.get(0, 0)) - h0_cl == h_ran,
		"the client ran the same commands: %s vs %s" % [L.cl.ran_cmds, L.host.ran_cmds])
	L.dispose()

func test_mplag_join_while_the_delay_changes(t) -> void:
	var L = TestLockstep.Loop.new(626262)
	var hb := Bot.new(0)
	var cb := Bot.new(1)
	L.host.host_set_delay(2)
	L.run(60, hb)
	L.host.host_set_delay(9)                     # a change in the same bundle as the join
	L.join()
	L.run(5, hb, cb)
	L.host.host_set_delay(3)                     # and another while the joiner loads
	L.run(150, hb, cb)
	t.check(L.cl.sim != null, "the guest joined")
	t.check(L.cl.delay == L.host.delay and L.host.delay == 3, "the joiner took the stated delay: %d / %d" % [L.cl.delay, L.host.delay])
	L.host.host_set_delay(1)
	L.run(120, hb, cb)
	L.host.host_set_delay(7)
	L.run(120, hb, cb)
	L.run(30)
	_catch_up(L)
	t.check(L.desyncs.is_empty(), "no desync: %s" % [L.desyncs])
	t.check(L.cl.turn == L.host.turn and L.cl.turn > 400, "same turn: %d vs %d" % [L.cl.turn, L.host.turn])
	t.check(Lockstep.state_hash(L.cl.sim) == Lockstep.state_hash(L.host.sim), "same state hash at turn %d" % L.host.turn)
	t.check(L.host.late_carried == 0, "no late input: %d" % L.host.late_carried)
	L.dispose()

func test_mplag_late_input_runs_next_turn_on_both(t) -> void:
	var L = TestLockstep.Loop.new(737373)
	L.run(20)
	L.join()
	L.run(120)
	_catch_up(L)
	var u: int = L.host.turn
	var home: Vector2i = L.host.sim.players[1].colony.home
	# An input for a turn the host already ran (impossible under the send-through rule, but never dropped): it goes
	# into the next bundle, so both machines run it at the same turn.
	L.host.host_input(1, u - 3, [Commands.waypoint_add(0, home.x + 2, home.y + 2, "late mark", 1)])
	t.check(L.host.late_carried == 1, "counted as carried: %d" % L.host.late_carried)
	L.run(20)
	_catch_up(L)
	t.check(_has_wp(L.host.sim, 1, "late mark"), "the late command ran on the host")
	t.check(_has_wp(L.cl.sim, 1, "late mark"), "the late command ran on the client")
	t.check(not _has_wp(L.host.sim, 0, "late mark"), "on the guest's colony only")
	t.check(L.desyncs.is_empty(), "no desync: %s" % [L.desyncs])
	t.check(Lockstep.state_hash(L.cl.sim) == Lockstep.state_hash(L.host.sim), "same state hash at turn %d" % L.host.turn)
	# Two inputs for one future turn: the second is added, never replaces the first (nor the client's own input).
	var f: int = L.host.turn + 30
	L.host.host_input(1, f, [Commands.waypoint_add(0, home.x + 3, home.y, "first", 1)])
	L.host.host_input(1, f, [Commands.waypoint_add(0, home.x + 4, home.y, "second", 1)])
	L.run(50)
	_catch_up(L)
	for s in [L.host.sim, L.cl.sim]:
		t.check(_has_wp(s, 1, "first") and _has_wp(s, 1, "second"), "both inputs for turn %d ran" % f)
	t.check(Lockstep.state_hash(L.cl.sim) == Lockstep.state_hash(L.host.sim), "same state hash after the double input")
	t.check(L.desyncs.is_empty(), "no desync: %s" % [L.desyncs])
	L.dispose()

func test_mplag_my_pending_and_horizon(t) -> void:
	var s = Sim.new()
	s.new_game(848484)
	var ls = Lockstep.new()
	ls.pace = false
	ls.start_host(s, "Host")
	ls.host_set_delay(5)
	for i in 10:
		ls.run_next()
	t.check(ls.delay == 5 and ls.horizon() == 5, "horizon = delay after a turn: %d / %d" % [ls.horizon(), ls.delay])
	t.check(ls.my_pending().is_empty(), "nothing pending")
	s.enqueue(Commands.move(s.tick, 1, 0))
	var p: Array = ls.my_pending()
	t.check(p.size() == 1 and int(p[0][0]) == ls.next_in and (p[0][1] as Array).size() == 1, "the unsent move at next_in: %s" % [p])
	var due: int = ls.next_in
	ls.run_next()
	p = ls.my_pending()
	t.check(p.size() == 1 and int(p[0][0]) == due, "sent for turn %d: %s" % [due, p])
	while ls.turn <= due:
		ls.run_next()
	t.check(ls.my_pending().is_empty(), "gone once its turn ran (turn %d)" % ls.turn)
	t.check(s.move_dx == 1, "and the sim ran it")
	ls.host_set_delay(2)
	ls.run_next()
	ls.run_next()
	t.check(ls.horizon() >= 2, "after a drop the horizon is never below the delay: %d" % ls.horizon())
	for i in 12:
		ls.run_next()
	t.check(ls.horizon() == 2, "then settles at the new delay: %d" % ls.horizon())
	ls.stop()
	t.check(Lockstep.current() == null, "no engine after stop (single player predicts nothing)")

## The prediction's step is the sim's: forecast the window with a move pending, run those turns, same position.
func test_mplag_prediction_lands_where_the_sim_does(t) -> void:
	var L = TestLockstep.Loop.new(959595)
	L.run(20)
	L.join()
	L.run(100)
	L.host.sim.enqueue(Commands.set_speed(L.host.sim.tick, 2))
	L.run(20)
	_catch_up(L)
	t.check(L.host.sim.speed == 2 and L.cl.sim.speed == 2, "speed 2 on both: %d / %d" % [L.host.sim.speed, L.cl.sim.speed])
	var moves := [[1, 0, "walk"], [0, 1, "sprint"], [-1, -1, "walk"], [1, 1, "sprint"], [0, -1, "sneak"], [0, 0, "walk"]]
	for i in moves.size():
		var m: Array = moves[i]
		for side in 2:
			var ls = L.host if side == 0 else L.cl
			var pid: int = 0 if side == 0 else 1
			var s = ls.sim
			s.enqueue(Commands.move(s.tick, int(m[0]), int(m[1]), String(m[2])))
			var pr = HeroPredict.new()
			var win: int = ls.horizon()
			var end_turn: int = ls.turn + win
			var st: Array = pr._forecast(s, ls, pid, MeView.hero_x(s, pid), MeView.hero_y(s, pid), win)
			var guard := 0
			while ls.turn <= end_turn and guard < 60:
				L.run(1)
				guard += 1
			t.check(ls.turn == end_turn + 1, "ran the window: turn %d, want %d" % [ls.turn, end_turn + 1])
			var got := Vector2i(MeView.hero_x(s, pid), MeView.hero_y(s, pid))
			t.check(got == Vector2i(int(st[0]), int(st[1])),
				"move %s side %d: forecast %d,%d = sim %d,%d (window %d)" % [m, side, int(st[0]), int(st[1]), got.x, got.y, win])
			_catch_up(L)
	t.check(L.desyncs.is_empty(), "no desync: %s" % [L.desyncs])
	L.dispose()

## The adaptive pick (pace on): round trip + margin in turns, raise at once, drop one turn after a hold, floor, ceiling,
## join floor; a player with too few samples never lets it drop.
func test_mplag_adaptive_pick(t) -> void:
	var s = Sim.new()
	s.new_game(171717)
	var ls = Lockstep.new()
	ls.pace = true
	ls.start_host(s, "Host")
	ls.roster[1] = {"name": "G", "from": 0, "pid": 1}
	t.check(ls.delay == Lockstep.INPUT_DELAY, "starts at %d" % Lockstep.INPUT_DELAY)
	# 60 ms round trips: ceil((60 + 12) * 30 / 1000) = 3 turns.
	for u in range(200, 212):
		ls._sent_at[u] = Time.get_ticks_msec() - 60
		ls._rt_sample(1, u)
	t.check(int(ls._rt_need.get(1, 0)) == 3, "60 ms needs 3 turns: %s" % [ls._rt_need])
	var steps := 0
	while ls.delay > 3 and steps < 1000:
		ls._pick_delay()
		steps += 1
	t.check(ls.delay == 3, "drops to 3: %d" % ls.delay)
	t.check(steps >= Lockstep.DELAY_DROP_HOLD * 3, "slowly, one turn per hold: %d picks for 6 -> 3" % steps)
	for i in 300:
		ls._pick_delay()
	t.check(ls.delay == 3, "stays at the need: %d" % ls.delay)
	ls._rt_need[1] = 8
	ls._pick_delay()
	t.check(ls.delay == 8, "raises at once: %d" % ls.delay)
	ls._rt_need[1] = 40
	ls._pick_delay()
	t.check(ls.delay == Lockstep.DELAY_MAX, "clamped to the ceiling: %d" % ls.delay)
	ls._rt_need[1] = 0
	for i in 5000:
		ls._pick_delay()
	t.check(ls.delay == Lockstep.DELAY_MIN, "never below the floor: %d" % ls.delay)
	ls._joins.append({"slot": 2, "name": "J", "pid": 2, "new": true})
	ls._pick_delay()
	t.check(ls.delay >= Lockstep.DELAY_JOIN, "a join bundle runs at least %d: %d" % [Lockstep.DELAY_JOIN, ls.delay])
	ls._joins.clear()
	ls._rt[1] = [50, 50]                         # too few samples: the delay holds
	ls._rt_need[1] = 2
	var d0: int = ls.delay
	for i in 400:
		ls._pick_delay()
	t.check(ls.delay == d0, "no drop on too few samples: %d -> %d" % [d0, ls.delay])
	ls.stop()
