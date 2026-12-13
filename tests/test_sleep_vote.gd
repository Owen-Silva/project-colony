extends RefCounted
## Lane v021-sleepvote: the multiplayer night-skip vote in the sim (sim/sleep_vote.gd, net/MP_CONTRACT.md
## "Sleep vote"). Pure sim: two players on one world, each hero placed by a finished shelter of its own colony.
## Covers press / can_sleep, the count (offline players don't count), all ready -> sleeping + turn_steps, the cancels
## (Wake, hurt, left the shelter, a join, offline), dawn, hash + save round trip, two-machine determinism of a vote
## run turn by turn, and single player untouched (no "sleep" key, no vote state in the hash).

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Commands = preload("res://sim/commands.gd")
const SleepVote = preload("res://sim/sleep_vote.gd")

const SEED := 424242

# --- setup ---------------------------------------------------------------------------------------------------------

func _covers(x: int, y: int, size: Vector2i, p: Vector2i) -> bool:
	return posmod(p.x - x, Defs.WORLD_W) < size.x and p.y >= y and p.y < y + size.y

## The ACTING player's hero next to a finished shelter of the acting colony (tests/test_qol.gd's approach).
func _shelter_here(s) -> bool:
	var size: Vector2i = s.colony.def("shelter").size
	var home: Vector2i = s.colony.home
	for d in range(2, Defs.COLONY_RADIUS - 4):
		for dx in range(-d, d + 1):
			for dy in range(-d, d + 1):
				if maxi(absi(dx), absi(dy)) != d:
					continue
				var x: int = posmod(home.x + dx, Defs.WORLD_W)
				var y: int = home.y + dy
				if s.colony.placement_error("shelter", x, y) != "":
					continue
				var c := Vector2i(x + size.x / 2, y + size.y / 2)
				for oy in range(-2, 3):
					for ox in range(-2, 3):
						var p := Vector2i(posmod(c.x + ox, Defs.WORLD_W), c.y + oy)
						if _covers(x, y, size, p) or Defs.tile_dist(p, c) > Defs.SHELTER_WARM_RADIUS:
							continue
						if not Defs.is_passable(s.colony.world.tile(p.x, p.y)) or s.colony.world.blocked.has(Defs.tkey(p.x, p.y)):
							continue
						var id: int = s.colony.place("shelter", x, y)
						if id == 0:
							break
						s.colony.debug_complete(id)
						s.hero_x = p.x * Defs.SUB + Defs.SUB / 2
						s.hero_y = p.y * Defs.SUB + Defs.SUB / 2
						s.prev_x = s.hero_x
						s.prev_y = s.hero_y
						return s.hero_near_shelter()
	return false

## Two players (Owen pid 0, Sam pid 1), peaceful, night, both heroes by their own shelter. null if setup failed.
func _world(t):
	var s = Sim.new()
	s.new_game(SEED)
	s.difficulty = Defs.Difficulty.PEACEFUL
	var p = s.add_player("Sam", "Free Folk", 1)
	if p == null:
		var h: Vector2i = s.players[0].colony.home
		p = s.add_player("Sam", "Free Folk", 1, s.find_landing(posmod(h.x + 400, Defs.WORLD_W), h.y))
	t.check(p != null, "setup: Sam did not land")
	if p == null:
		return null
	s.players[0].name = "Owen"
	var ok0: bool = _shelter_here(s)
	s._enter_player(s.players[1])
	var ok1: bool = _shelter_here(s)
	s._enter_player(s.players[0])
	t.check(ok0 and ok1, "setup: no shelter by the heroes (%s %s)" % [ok0, ok1])
	if not (ok0 and ok1):
		return null
	s.day_time = Defs.NIGHT_START + 60
	t.check(s.is_night(), "setup: not night")
	return s

func _press(s, pid: int, on: bool) -> void:
	var c: Dictionary = Commands.sleep_ready(s.tick, on)
	c["by"] = pid
	s.enqueue(c)
	s.step()

func _hero(s, pid: int):
	return s.players[pid].hero

# --- tests ---------------------------------------------------------------------------------------------------------

func test_sleepvote_scope_and_command(t) -> void:
	t.check(Commands.scope_of("sleep_ready") == Commands.PLAYER, "sleep_ready is not PLAYER scope")
	var c: Dictionary = Commands.sleep_ready(7, true)
	t.check(c.type == "sleep_ready" and int(c.tick) == 7 and bool(c.on), "bad command %s" % [c])
	t.check(SleepVote.cmd(7, true) == c, "SleepVote.cmd differs from Commands.sleep_ready")

func test_sleepvote_press_count_and_fast_night(t) -> void:
	var s = _world(t)
	if s == null:
		return
	t.check(SleepVote.can_sleep(s, 0) and SleepVote.can_sleep(s, 1), "both heroes by a shelter at night cannot sleep")
	t.check(SleepVote.counts(s) == [0, 2], "count before any press: %s" % [SleepVote.counts(s)])
	t.check(s.turn_steps() == s.speed, "turn_steps awake != speed")
	_press(s, 1, true)
	t.check(s.sleep_ready.has(1) and not s.sleeping, "Sam's press: ready %s sleeping %s" % [s.sleep_ready, s.sleeping])
	t.check(SleepVote.counts(s) == [1, 2], "count after one press: %s" % [SleepVote.counts(s)])
	_press(s, 0, true)
	t.check(s.sleeping and SleepVote.counts(s) == [2, 2], "all pressed but not sleeping: %s" % [SleepVote.counts(s)])
	t.check(s.turn_steps() == SleepVote.TURN_STEPS, "turn_steps asleep %d" % s.turn_steps())
	# By day nobody may press.
	var d = _world(t)
	if d != null:
		d.day_time = 100
		t.check(not SleepVote.can_sleep(d, 0), "can_sleep by day")
		_press(d, 0, true)
		t.check(d.sleep_ready.is_empty(), "a day press was taken")

func test_sleepvote_not_by_shelter_refused(t) -> void:
	var s = _world(t)
	if s == null:
		return
	var h = _hero(s, 1)
	h.x += 40 * Defs.SUB
	h.prev_x = h.x
	t.check(not SleepVote.can_sleep(s, 1), "Sam far from his shelter may sleep")
	_press(s, 1, true)
	t.check(not s.sleep_ready.has(1), "a press away from the shelter was taken")

func test_sleepvote_wake_cancels_and_count_returns(t) -> void:
	var s = _world(t)
	if s == null:
		return
	_press(s, 0, true)
	_press(s, 1, true)
	t.check(s.sleeping, "setup: not sleeping")
	_press(s, 1, false)
	t.check(not s.sleeping and s.sleep_ready.has(0) and not s.sleep_ready.has(1), "Wake: %s %s" % [s.sleeping, s.sleep_ready])
	t.check(s.sleep_note == "Sam got up.", "Wake note: '%s'" % s.sleep_note)
	t.check(SleepVote.counts(s) == [1, 2], "count after Wake: %s" % [SleepVote.counts(s)])
	_press(s, 1, true)
	t.check(s.sleeping, "pressing again does not sleep again")

func test_sleepvote_hurt_cancels(t) -> void:
	var s = _world(t)
	if s == null:
		return
	_press(s, 0, true)
	_press(s, 1, true)
	_hero(s, 1).hp -= 1
	s.step()
	t.check(not s.sleeping and not s.sleep_ready.has(1), "Sam hurt did not cancel")
	t.check(s.sleep_note == "Sam was hurt!", "hurt note: '%s'" % s.sleep_note)
	# player 0 (the compat hero) too
	_press(s, 1, true)
	t.check(s.sleeping, "setup 2: not sleeping")
	s.hero_hp -= 1
	s.step()
	t.check(not s.sleeping and not s.sleep_ready.has(0), "Owen hurt did not cancel: %s" % [s.sleep_ready])
	t.check(s.sleep_note == "Owen was hurt!", "hurt note 0: '%s'" % s.sleep_note)

func test_sleepvote_left_shelter_cancels(t) -> void:
	var s = _world(t)
	if s == null:
		return
	_press(s, 0, true)
	_press(s, 1, true)
	var h = _hero(s, 1)
	h.x += 40 * Defs.SUB
	h.prev_x = h.x
	for i in SleepVote.SHELTER_EVERY + 1:
		s.step()
	t.check(not s.sleeping and not s.sleep_ready.has(1), "left the shelter did not cancel")
	# (40 tiles out at night the cold may bite first: "was hurt!" is the same cancel)
	t.check(s.sleep_note in ["Sam left the shelter.", "Sam was hurt!"], "left note: '%s'" % s.sleep_note)

func test_sleepvote_offline_not_counted_join_cancels(t) -> void:
	var s = _world(t)
	if s == null:
		return
	_press(s, 0, true)
	s.set_present(1, false)
	s.step()
	t.check(SleepVote.counts(s) == [1, 1] and s.sleeping, "offline Sam blocks the vote: %s %s" % [SleepVote.counts(s), s.sleeping])
	t.check(s.turn_steps() == SleepVote.TURN_STEPS, "alone + ready: no fast night")
	# Sam comes back online mid-skip: cancels for all, the count shows again.
	s.set_present(1, true)
	s.step()
	t.check(not s.sleeping and SleepVote.counts(s) == [1, 2], "online mid-skip did not cancel: %s" % [SleepVote.counts(s)])
	t.check(s.sleep_note == "Someone joined.", "join note: '%s'" % s.sleep_note)
	# A new player landing mid-skip cancels it too.
	s.set_present(1, false)
	s.step()
	t.check(s.sleeping, "setup: not sleeping again")
	var p = s.add_player("Ann", "River Folk", 2)
	if p != null:
		s.step()
		t.check(not s.sleeping and SleepVote.counts(s) == [1, 2], "a joiner did not cancel: %s" % [SleepVote.counts(s)])

func test_sleepvote_ready_player_offline_loses_mark(t) -> void:
	var s = _world(t)
	if s == null:
		return
	_press(s, 1, true)
	s.set_present(1, false)
	s.step()
	t.check(not s.sleep_ready.has(1), "an offline player kept the mark")

func test_sleepvote_dawn_clears(t) -> void:
	var s = _world(t)
	if s == null:
		return
	s.day_time = Defs.DAY_TICKS - 40
	_press(s, 0, true)
	_press(s, 1, true)
	t.check(s.sleeping, "setup: not sleeping")
	var n := 0
	while s.is_night() and n < 200:
		s.step()
		n += 1
	s.step()
	t.check(s.sleep_ready.is_empty() and not s.sleeping, "dawn did not clear: %s" % [s.sleep_ready])
	t.check(s.sleep_note == "Good morning.", "dawn note: '%s'" % s.sleep_note)
	t.check(s.turn_steps() == s.speed, "turn_steps after dawn")

func test_sleepvote_hash_and_save_roundtrip(t) -> void:
	var s = _world(t)
	if s == null:
		return
	var h0: int = s.state_hash()
	t.check(not s.to_dict().has("sleep"), "a save with nobody ready has a sleep key")
	_press(s, 1, true)
	var d: Dictionary = s.to_dict()
	t.check(d.has("sleep"), "no sleep key while Sam is ready")
	var b = Sim.new()
	b.from_dict(JSON.parse_string(JSON.stringify(d)))
	t.check(b.sleep_ready.has(1) and not b.sleeping, "loaded vote: %s %s" % [b.sleep_ready, b.sleeping])
	t.check(b.state_hash() == s.state_hash(), "hash differs after the save round trip")
	t.check(s.state_hash() != h0, "the vote is not in the hash")
	_press(s, 0, true)
	var c = Sim.new()
	c.from_dict(JSON.parse_string(JSON.stringify(s.to_dict())))
	t.check(c.sleeping and c.state_hash() == s.state_hash(), "asleep save round trip: %s" % c.sleeping)

## Two machines from one save run the same turns (turn_steps() ticks each, as net/lockstep.gd does) with the same
## commands: the same hash every turn, and the fast night ends at the same tick.
func test_sleepvote_two_machines_lockstep_exact(t) -> void:
	var a = _world(t)
	if a == null:
		return
	a.day_time = Defs.DAY_TICKS - 400
	var b = Sim.new()
	b.from_dict(JSON.parse_string(JSON.stringify(a.to_dict())))
	t.check(a.state_hash() == b.state_hash(), "setup: twins differ")
	var plan := {2: [0, true], 4: [1, true]}   # turn -> [pid, on]
	var fast := 0
	for turn in 40:
		for s in [a, b]:
			if plan.has(turn):
				var c: Dictionary = Commands.sleep_ready(s.tick, bool(plan[turn][1]))
				c["by"] = int(plan[turn][0])
				s.enqueue_net(c)
			var n: int = s.turn_steps()
			for i in n:
				s.step()
		if a.sleeping:
			fast += 1
		if a.state_hash() != b.state_hash() or a.tick != b.tick:
			t.check(false, "turn %d: machines differ (tick %d vs %d)" % [turn, a.tick, b.tick])
			return
	t.check(fast > 0, "the vote never slept")
	t.check(not a.is_night() and not a.sleeping and a.sleep_ready.is_empty(), "no dawn after the fast night")

func test_sleepvote_single_player_untouched(t) -> void:
	var s = Sim.new()
	s.new_game(SEED)
	t.check(s.players.size() == 1 and s.sleep_ready.is_empty() and not s.sleeping, "single player starts with vote state")
	t.check(not s.to_dict().has("sleep"), "single player save has a sleep key")
	for e in s.state_array():
		if typeof(e) == TYPE_ARRAY and e.size() > 0 and typeof(e[0]) == TYPE_STRING and e[0] == "sleep":
			t.check(false, "single player hash has the vote")
	t.check(s.turn_steps() == s.speed, "single player turn_steps != speed")

# --- the view's Sleep / Z in a session (game/sleep.gd) ------------------------------------------------------------

const SleepNode = preload("res://game/sleep.gd")

class FakeHud extends RefCounted:
	var toasts: Array = []
	func toast(msg: String) -> void:
		toasts.append(msg)

class FakeMain extends RefCounted:
	var sim = null
	var net = null
	var me := 0
	var hud = null
	var sent: Array = []
	func _enq(cmd: Dictionary) -> void:
		sent.append(cmd)

func test_sleepvote_view_request_sends_vote(t) -> void:
	var s = _world(t)
	if s == null:
		return
	var m := FakeMain.new()
	m.sim = s
	m.net = {"role": "client"}
	m.me = 1
	m.hud = FakeHud.new()
	var sl = SleepNode.new()
	sl.main = m
	t.check(sl.request() and m.sent.size() == 1, "Z by the shelter did not send: %s" % [m.sent])
	if m.sent.size() == 1:
		t.check(m.sent[0].type == "sleep_ready" and bool(m.sent[0].on), "sent %s" % [m.sent[0]])
	# Once the mark landed, Z again takes it back.
	s.sleep_ready[1] = 10
	m.sent.clear()
	t.check(not sl.request() and m.sent.size() == 1 and not bool(m.sent[0].on), "Z again did not send Wake: %s" % [m.sent])
	# Away from a shelter at night: a hint, nothing sent.
	s.sleep_ready.clear()
	m.sent.clear()
	var h = s.players[1].hero
	h.x += 40 * Defs.SUB
	t.check(not sl.request() and m.sent.is_empty(), "a press away from a shelter was sent")
	t.check(m.hud.toasts.has(SleepNode.MP_HINT), "no hint toast: %s" % [m.hud.toasts])
	# No session (a local --mp-players world): the old refusal stays.
	m.net = null
	m.hud.toasts.clear()
	t.check(not sl.request() and m.hud.toasts.has(SleepNode.MP_BLOCKED), "no session: not the old refusal")
	sl.free()
