extends RefCounted
## Lane net-fix A1 + A3: what one command or one input may cost the host. A1: a command's numbers never size a loop unchecked. Industry.road_run (road, road_remove, wall,
## wall_remove, trap, trap_remove) built every tile of the run before it cut the list to ROAD_RUN_MAX, so one command
## with a huge y2 held every PC in the game for minutes. A start row off the map
## now gives no run, an end row off it a run to the map's edge.

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const Industry = preload("res://sim/industry.gd")
const Commands = preload("res://sim/commands.gd")

const HUGE := 1000000000

func test_road_run_off_map(t) -> void:
	var t0 := Time.get_ticks_msec()
	var last := Defs.WORLD_H - 1
	for far: int in [HUGE, -HUGE, -1, Defs.WORLD_H, -999999]:
		t.check(Industry.road_run(5, far, 5, 10).is_empty(), "start row %d gives no run" % far)
		var edge := 0 if far < 0 else last
		var from := 10 if far < 0 else last - 10
		var run: Array = Industry.road_run(5, from, 7, far)
		t.check(run.size() == 13 and run.back() == Vector2i(7, edge), "end row %d: the run ends on the edge row: %s" % [far, run])
		for y: int in [0, 10, last / 2, last]:
			t.check(Industry.road_run(5, y, 9, far).size() <= Industry.ROAD_RUN_MAX, "from row %d to %d: not over the cap" % [y, far])
	t.check(Industry.road_run(5, HUGE, 9, HUGE).is_empty(), "both rows off the map: no run")
	t.check(Time.get_ticks_msec() - t0 < 200, "at once, not after building the run")

## A drag past the edge lays the same tiles of the map as before net-fix, cut at the same one.
func test_road_run_past_edge_same_tiles(t) -> void:
	for a: Array in [[5, 10, 9, -7], [5, 100, 40, -30], [5, 150, 30, -400], [Defs.WORLD_W - 3, Defs.WORLD_H - 9, 4, Defs.WORLD_H + 20],
			[5, Defs.WORLD_H - 140, 25, Defs.WORLD_H + 90], [5, Defs.WORLD_H - 160, 5, Defs.WORLD_H + 90], [5, Defs.WORLD_H - 161, 5, Defs.WORLD_H]]:
		var was: Array = _old_run(a[0], a[1], a[2], a[3]).filter(func(p): return p.y >= 0 and p.y < Defs.WORLD_H)
		t.check(Industry.road_run(a[0], a[1], a[2], a[3]) == was, "%s: the same %d tiles" % [a, was.size()])

## road_run as it was (d9cd1f1b0).
static func _old_run(x: int, y: int, x2: int, y2: int) -> Array:
	var out: Array = []
	var dx := Defs.wrap_dx(x2, x)
	for i in absi(dx) + 1:
		out.append(Vector2i(posmod(x + signi(dx) * i, Defs.WORLD_W), y))
	for i in range(1, absi(y2 - y) + 1):
		out.append(Vector2i(posmod(x2, Defs.WORLD_W), y + signi(y2 - y) * i))
	return out.slice(0, Industry.ROAD_RUN_MAX)

## Lane kept-fix: the loops stop at ROAD_RUN_MAX. The same tiles as the cut of the whole run, in every direction, on both
## sides of the most a run may hold and across the seam.
func test_road_run_stops_like_the_cut(t) -> void:
	var n: int = Industry.ROAD_RUN_MAX
	var bad: Array = []
	var seen := 0
	for x: int in [0, 700, Defs.WORLD_W - 2]:
		for dx: int in [0, 1, 7, n - 2, n - 1, n, n + 1, 1000, Defs.WORLD_W / 2]:
			for dy: int in [0, 1, 7, n - 8, n - 7, n - 1, n, n + 1, 1000]:
				for s: Vector2i in [Vector2i(1, 1), Vector2i(-1, 1), Vector2i(1, -1), Vector2i(-1, -1)]:
					var a := [x, 2000, x + dx * s.x, 2000 + dy * s.y]
					var was := _old_run(a[0], a[1], a[2], a[3])
					seen += 1
					if Industry.road_run(a[0], a[1], a[2], a[3]) != was or was.size() != mini(dx + dy + 1, n):
						bad.append(a)
	t.check(seen == 972 and bad.is_empty(), "%d of %d drags differ: %s" % [bad.size(), seen, bad.slice(0, 4)])

## The longest drag there is costs what the longest run that is kept costs.
func test_road_run_builds_only_what_it_keeps(t) -> void:
	var n: int = Industry.ROAD_RUN_MAX
	var us := [0, 0]
	for i in 100:
		for k in 2:
			var a: Array = [[5, 10, 5 + n - 1, 10], [5, 0, 5 + Defs.WORLD_W / 2 - 1, Defs.WORLD_H - 1]][k]
			var t0 := Time.get_ticks_usec()
			var run := Industry.road_run(a[0], a[1], a[2], a[3])
			us[k] += Time.get_ticks_usec() - t0
			if run.size() != n:
				t.check(false, "%s: %d tiles" % [a, run.size()])
	t.check(us[1] < 10 * maxi(us[0], 1), "100 of the longest drags %d us, 100 of %d tiles %d us" % [us[1], n, us[0]])

func test_road_run_on_map_unchanged(t) -> void:
	t.check(Industry.road_run(5, 10, 5, 10) == [Vector2i(5, 10)], "one tile")
	t.check(Industry.road_run(5, 10, 7, 12) == [Vector2i(5, 10), Vector2i(6, 10), Vector2i(7, 10), Vector2i(7, 11),
			Vector2i(7, 12)], "an L: along x, then along y")
	t.check(Industry.road_run(Defs.WORLD_W - 1, 3, 1, 3) == [Vector2i(Defs.WORLD_W - 1, 3), Vector2i(0, 3),
			Vector2i(1, 3)], "wraps east")
	t.check(Industry.road_run(0, 0, 0, Defs.WORLD_H - 1).size() == Industry.ROAD_RUN_MAX, "the first and last rows count, still cut")
	t.check(Industry.road_run(HUGE, 4, HUGE, 4).size() == 1, "x wraps, so a huge x is one tile")

## The six commands that lay or lift a run, as a client could send them: the tick they land on stays short.
func test_run_commands_with_huge_rows(t) -> void:
	var s = Sim.new()
	s.new_game(515)
	var h: Vector2i = s.colony.home
	s.colony.tech.unlock_all(true)   # so every one of them gets as far as its run
	for ty: String in ["road", "road_remove", "wall", "wall_remove", "trap", "trap_remove"]:
		for y2: int in [HUGE, -HUGE]:
			var c := {"type": ty, "tick": s.tick, "x": h.x, "y": h.y, "x2": h.x, "y2": y2}
			if ty == "wall":
				c["kind"] = "palisade"
			s.enqueue(c)
	var t0 := Time.get_ticks_msec()
	s.step()
	s.step()
	var ms := Time.get_ticks_msec() - t0
	t.check(ms < 3000, "12 huge runs in one tick took %d ms" % ms)

# --- A3: what the host takes as a client's input -------------------------------------------------------------------

const Lockstep = preload("res://net/lockstep.gd")
const TestLockstep = preload("res://tests/test_lockstep.gd")

class Refused extends RefCounted:
	var got: Array = []
	func add(slot: int, why: String) -> void:
		got.append([slot, why])

func _pile(n: int) -> Array:
	var out: Array = []
	for i in n:
		out.append(Commands.attack(0, false))
	return out

## Only inputs for turns near the host's own are kept; an ordinary one and a late one still work.
func test_net_input_turn_window(t) -> void:
	var L = TestLockstep.Loop.new(737373)
	var no := Refused.new()
	L.host.input_refused.connect(no.add)
	L.run(20)
	L.join()
	L.run(60)
	t.check(no.got.is_empty(), "a real client's inputs are all taken: %s" % [no.got])
	var ls = L.host
	var had: int = ls._inputs.size()
	var edge: int = ls.turn + maxi(Lockstep.DELAY_MAX, ls.delay) + Lockstep.INPUT_AHEAD
	for u in [-1, -5000, edge + 1, edge + 5000, 1 << 60]:
		ls.host_input(1, u, _pile(1))
	t.check(ls._inputs.size() == had and not ls._late.has(1), "5 far inputs, none kept")
	t.check(no.got.size() == 5, "each is reported: %d" % no.got.size())
	ls.host_input(1, edge, _pile(1))
	t.check(ls._inputs.has(edge), "the last turn of the window is taken")
	ls.host_input(1, ls.turn - 3, _pile(1))
	t.check(ls._late.has(1) and ls._late[1].size() == 1, "a late input is carried as before")
	L.dispose()

## A flood is cut at the burst, late or not; a busy player (4 orders a turn, then 2000 at once after a stall) never is.
func test_net_input_command_cap(t) -> void:
	var L = TestLockstep.Loop.new(737373)
	var no := Refused.new()
	L.host.input_refused.connect(no.add)
	L.run(20)
	L.join()
	L.run(60)
	var ls = L.host
	for i in 100:
		ls.host_input(1, ls.turn + 1, _pile(4))
		L.run(1)
	ls.host_input(1, ls.turn + 1, _pile(2000))
	t.check(no.got.is_empty(), "a busy player is never cut: %s" % [no.got])
	L.run(5)
	var u: int = ls.turn + 10
	for i in 5:
		ls.host_input(1, u, _pile(5000))
	t.check(ls._inputs[u][1].size() <= Lockstep.CMD_BURST, "25000 commands: %d kept" % ls._inputs[u][1].size())
	ls.host_input(1, ls.turn - 1, _pile(5000))
	t.check(ls._late.get(1, []).size() == 0, "none by the late way either: %d" % ls._late.get(1, []).size())
	t.check(no.got.size() == 6, "and it is reported: %d" % no.got.size())
	ls._inputs[u][1] = []
	L.run(12)
	ls.host_input(1, ls.turn, _pile(50))
	t.check(ls._inputs[ls.turn][1].size() >= 50, "12 turns later the player has credit again")
	L.dispose()

## Commands and desync records with the wrong types do not stop the world.
func test_net_input_wrong_types(t) -> void:
	var L = TestLockstep.Loop.new(737373)
	L.run(20)
	L.join()
	L.run(60)
	var ls = L.host
	ls.host_input(1, ls.turn + 2, ["x", 5, [], {}, {"type": 5}, {"type": []}, {"type": "pause", "on": "no"},
		{"type": "pause", "on": []}, {"type": "speed", "value": []}, {"type": "speed", "value": "fast"},
		{"type": "no_such_command"}])
	var at: int = ls.turn
	L.run(20)
	t.check(ls.turn >= at + 20 and ls.stopped == "", "the world runs on: turn %d from %d" % [ls.turn, at])
	var u: int = ls.turn - 1
	var rows: Array = [5, [], ["a", 1, "w:clock", 2, []], [u, 1, 7, 2, []], [u, 1, "w:clock", [], []]]
	for i in Lockstep.HASH_EVERY:
		rows.append([ls.turn - i, 0, "w:clock", 1, ["x", [], {}]])
	ls.host_parts(1, u, rows)
	t.check(L.desyncs.is_empty(), "no desync: %s" % [L.desyncs])
	L.dispose()

## net-fix B7: the size of a player's commands has a credit too, so no bundle outgrows the send buffer. A message over it
## loses its commands, never its turn (the world would wait for that).
func test_net_input_size_cap(t) -> void:
	var L = TestLockstep.Loop.new(737373)
	L.run(20)
	L.join()
	L.run(60)
	var ls = L.host
	var refused: Array = []
	ls.input_refused.connect(func(slot, why): refused.append([slot, why]))
	var cmd := {"type": "move", "ids": [1]}
	var u: int = ls.turn + 10
	for i in 10:
		ls.host_input(1, u, [cmd], 60000)
	t.check(ls._inputs[u][1].size() == Lockstep.BYTES_BURST / 60000, "ten messages of 60 KB: %d go on" % ls._inputs[u][1].size())
	t.check(not refused.is_empty() and refused[0][0] == 1, "and it is said: %s" % [refused])
	ls.host_input(1, u + 1, [cmd], 60000)
	t.check(ls._inputs[u + 1].has(1) and ls._inputs[u + 1][1].is_empty(), "the turn itself still counts as answered")
	ls.turn += 60000 / Lockstep.BYTES_PER_TURN + 1
	ls.host_input(1, ls.turn + 9, [cmd], 60000)
	t.check(ls._inputs[ls.turn + 9][1].size() == 1, "a moment later it is fine again")
	for i in 300:   # a box order for 2000 units (12 KB) twice a second for 10 s, from a full credit
		if i % 15 == 0:
			var n := refused.size()
			ls.host_input(1, ls.turn + 1, [cmd], 12000)
			if refused.size() != n:
				t.check(false, "a player at work was refused at turn %d" % i)
		ls.turn += 1
	t.check(5 * Lockstep.BYTES_BURST * 2 < preload("res://net/session.gd").WS_BUNDLES, "five friends' most fits one message")
	L.dispose()

## Lane kept-fix: a message without a command has a small price too, so a stream of them runs out of credit as any other
## does; its turns still count. A real client sends one message a turn and never comes near it.
func test_net_input_empty_messages(t) -> void:
	var L = TestLockstep.Loop.new(737373)
	var no := Refused.new()
	L.host.input_refused.connect(no.add)
	L.run(20)
	L.join()
	var ls = L.host
	var least: int = Lockstep.BYTES_BURST
	for i in 300:
		L.run(1)
		if ls._cmd_credit.has(1):
			least = mini(least, int(ls._cmd_credit[1][2]))
	t.check(ls._cmd_credit.has(1), "the empty messages of a normal game are counted")
	t.check(no.got.is_empty() and least >= Lockstep.BYTES_BURST - Lockstep.BYTES_BURST / 100,
		"300 turns of a normal game: %d of %d left at the least, refused %s" % [least, Lockstep.BYTES_BURST, no.got])
	for i in 40:
		for k in 200:
			ls.host_input(1, ls.turn + 5, [])
		ls.turn += 1
	t.check(not no.got.is_empty(), "200 empty messages a turn are refused after a while (%d)" % no.got.size())
	var had: int = no.got.size()
	ls.host_input(1, ls.turn + 10, [])
	t.check(ls._inputs[ls.turn + 10].has(1), "the turn itself still counts as answered")
	ls.turn += 2
	had = no.got.size()
	ls.host_input(1, ls.turn + 10, _pile(1))
	t.check(no.got.size() == had and ls._inputs[ls.turn + 10][1].size() == 1, "two turns later an order goes through again")
	L.dispose()

## Lane kept-fix: an empty message for a turn that is already answered is worth nothing: no round trip is measured by it
## and no list is made again. The first one of a turn counts, also when it comes late.
func test_net_input_empty_again_does_nothing(t) -> void:
	var L = TestLockstep.Loop.new(737373)
	L.run(20)
	L.join()
	L.run(Lockstep.RT_SKIP_JOIN + 60)
	var ls = L.host
	ls.adaptive = true
	ls.pace = true
	ls._rt_quiet_until = 0
	ls._resync_at.erase(1)
	for late in [false, true]:
		var what := "late" if late else "in time"
		var u: int = ls.turn - 3 if late else ls.turn + 9
		ls._sent_at[u] = Time.get_ticks_msec()
		ls._rt.erase(1)
		ls.host_input(1, u, [])
		t.check((ls._rt.get(1, []) as Array).size() == 1, "%s: the first one is a round trip (%s)" % [what, ls._rt.get(1)])
		var had = ls._inputs.get(u, {}).get(1)
		t.check((had != null) == not late, "%s: the turn is answered: %s" % [what, had])
		var carried: int = ls.late_carried
		for i in 5:
			ls.host_input(1, u, [])
		t.check((ls._rt.get(1, []) as Array).size() == 1, "%s: five more are none (%d measured)" % [what, (ls._rt.get(1, []) as Array).size()])
		if not late:
			t.check(is_same(had, ls._inputs[u][1]), "in time: the answer is left alone")
			ls.host_input(1, u, _pile(1))
			t.check(ls._inputs[u][1].size() == 1, "a command that comes after an empty one still goes on")
			ls.host_input(1, u, [])
			t.check(ls._inputs[u][1].size() == 1, "and stays")
		else:
			t.check(ls.late_carried == carried, "late: nothing to carry")
			ls.host_input(1, u, _pile(1))
			t.check(ls.late_carried == carried + 1, "a late command is still carried on")
	L.dispose()
