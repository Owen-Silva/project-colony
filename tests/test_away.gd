extends RefCounted
## v0.3.1 "a fair world for the friend who is away": the shield of who left last, offers that wait, tribute that rests,
## towns with nobody left, "while you were away".

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Commands = preload("res://sim/commands.gd")
const Rel = preload("res://sim/army/relations.gd")
const WB = preload("res://tests/test_army_wire_b.gd")
const TL = preload("res://tests/test_letters.gd")
const TCD = preload("res://tests/test_civ_diplo.gd")
const Diplo = preload("res://sim/civs/diplo.gd")
const DAY := Defs.DAY_TICKS

static func _host(s, cmds: Array) -> void:
	for c in cmds:
		c["by"] = -1
	WB._apply_now(s, cmds)

static func _steps(s, n: int) -> void:
	for i in n:
		s.step()

## The shield of who is away, asked in both places that keep it (raids and creatures; fights between players).
static func _safe(s, pid: int) -> Array:
	return [s.raids.colony_offline_reduced(pid, s.tick), s.relations.shielded(pid, s.tick)]

static func _same_after_load(t, s, n: int, what: String) -> void:
	var copy = WB._roundtrip(t, s, what)
	for pid in s.players.size():
		t.check(_safe(copy, pid) == _safe(s, pid), "%s: a loaded world gives pid %d another shield" % [what, pid])
	_steps(s, n)
	_steps(copy, n)
	t.check(copy.state_hash() == s.state_hash(), "%s: diverged %d ticks after a load" % [what, n])

# --- 1. The last one to leave is safe when the next one logs in ---------------------------------------------------

func test_away_last_to_leave_is_safe(t) -> void:
	var r: Array = WB._duo(t, 7311)
	if r.is_empty():
		return
	var s = r[0]
	_steps(s, 20)
	_host(s, [Commands.player_offline(0, 0)])
	_steps(s, 5)
	_host(s, [Commands.player_offline(0, 1)])
	_steps(s, 3)
	t.check(_safe(s, 1) == [false, false], "the grace after leaving is gone altogether")
	_host(s, [Commands.player_online(0, 0)])
	t.check(_safe(s, 1) == [true, true], "nobody was on, pid 0 came in: pid 1 has no shield, got %s" % [_safe(s, 1)])
	t.check(_safe(s, 0) == [false, false], "pid 0 got a shield for leaving and coming back, got %s" % [_safe(s, 0)])
	_same_after_load(t, s, 40, "one is back")
	t.check(_safe(s, 1) == [true, true], "the shield of pid 1 went away by itself")
	_host(s, [Commands.player_online(0, 1)])
	t.check(s.relations.shield_state(1, s.tick) == 3, "pid 1 is back from behind a shield: the return window")
	_steps(s, 5)
	_host(s, [Commands.player_offline(0, 1)])
	_steps(s, Rel.RETURN_WINDOW_TICKS / 100)
	t.check(not s.raids.cols.is_empty() and s.relations.shield_state(1, s.tick) == 1,
		"pid 1 dropped while pid 0 plays: five minutes of grace as ever, got state %d" % s.relations.shield_state(1, s.tick))

func test_away_drop_and_return_alone(t) -> void:
	var r: Array = WB._duo(t, 7311)
	if r.is_empty():
		return
	var s = r[0]
	_steps(s, 10)
	_host(s, [Commands.player_offline(0, 1)])
	_steps(s, 10)
	# pid 0 stays on: somebody else's command and a second "online" for who is on change nothing
	_host(s, [Commands.player_online(0, 0)])
	t.check(_safe(s, 1) == [false, false], "pid 1 dropped while pid 0 plays: no shield before the five minutes")
	# the last one drops and is back at once: his friend counts as away, he himself gets nothing for it
	_host(s, [Commands.player_offline(0, 0)])
	_steps(s, 2)
	_host(s, [Commands.player_online(0, 0)])
	t.check(_safe(s, 0) == [false, false] and _safe(s, 1) == [true, true], "0 and 1: %s %s" % [_safe(s, 0), _safe(s, 1)])

func test_away_new_player_on_an_empty_server(t) -> void:
	var r: Array = WB._duo(t, 7311)
	if r.is_empty():
		return
	var s = r[0]
	_steps(s, 10)
	_host(s, [Commands.player_offline(0, 0), Commands.player_offline(0, 1)])
	_steps(s, 2)
	_host(s, [Commands.player_join(0, 2, "Mia", "Free Folk", 2)])
	t.check(_safe(s, 0) == [true, true] and _safe(s, 1) == [true, true],
		"a new player came to an empty server: %s %s" % [_safe(s, 0), _safe(s, 1)])

# --- 3. Tribute rests while you are away --------------------------------------------------------------------------

## Two players who know the first civilization, pid 1 with `food` food; [sim, civ id], or [] when there is no such world.
static func _paying(t, food: int) -> Array:
	var s = TL._duo(t, 77, false)
	if s == null:
		return []
	var cid: int = s.civs.civ_ids()[0]
	for p in s.players:
		p.trade.meet(s, cid, "test")
	var c = s.players[1].colony
	c.withdraw(Defs.Res.FOOD, int(c.stock[Defs.Res.FOOD]))
	if food > 0:
		c.deposit_goods(Defs.Res.FOOD, food)
	return [s, cid]

func test_away_tribute_rests(t) -> void:
	for side in 2:                            # 0 = he pays them, 1 = they pay him
		var r := _paying(t, 60)
		if r.is_empty():
			return
		var s = r[0]
		var cid: int = r[1]
		var c = s.players[1].colony
		var d := TCD._signed(s, cid, [{"k": "tribute", "s": side, "n": 5, "res": "food"}, {"k": "peace"}], 20, 0, 1)
		t.check(String(d.state) == "signed", "side %d: signed" % side)
		var have := int(c.stock[Defs.Res.FOOD])
		TCD._run(s, s.tick + DAY)
		var moved := int(c.stock[Defs.Res.FOOD]) - have
		t.check(moved == (-5 if side == 0 else 5), "side %d: a day with him here moves 5 food, got %d" % [side, moved])
		have = int(c.stock[Defs.Res.FOOD])
		var until := int(d.until)
		_host(s, [Commands.player_offline(0, 1)])
		TCD._run(s, s.tick + 3 * DAY)
		t.check(int(c.stock[Defs.Res.FOOD]) == have, "side %d: food moved while he was away: %d, had %d" % [side, c.stock[Defs.Res.FOOD], have])
		t.check(int(d.until) == until + 3 * DAY, "side %d: the term ran on: %d days more" % [side, (int(d.until) - until) / DAY])
		t.check(TCD._news(s, "rests while you are away", 1) == 1, "side %d: said %d times" % [side, TCD._news(s, "rests while you are away", 1)])
		var copy = WB._roundtrip(t, s, "tribute rests")
		_host(s, [Commands.player_online(0, 1)])
		_host(copy, [Commands.player_online(0, 1)])
		TCD._run(s, s.tick + DAY)
		TCD._run(copy, copy.tick + DAY)
		t.check(absi(int(c.stock[Defs.Res.FOOD]) - have) == 5 and int(d.until) == until + 3 * DAY, "side %d: it goes on when he is back" % side)
		t.check(copy.state_hash() == s.state_hash(), "side %d: diverged after a load" % side)

func test_away_no_missed_day(t) -> void:
	var r := _paying(t, 0)
	if r.is_empty():
		return
	var s = r[0]
	var cid: int = r[1]
	var d := TCD._signed(s, cid, [{"k": "tribute", "s": 0, "n": 20, "res": "food"}, {"k": "peace"}], 20, 0, 1)
	_host(s, [Commands.player_offline(0, 1)])
	TCD._run(s, s.tick + 6 * DAY)
	t.check(String(d.state) == "signed" and s.diplo.at_peace(cid, 1), "the peace broke while he was away: " + String(d.state))
	t.check(TCD._news(s, "could not pay", 1) == 0, "a missed day was counted")
	_host(s, [Commands.player_online(0, 1)])
	TCD._run(s, s.tick + 2 * DAY)
	t.check(String(d.state) == "broken" and String(d.why) == "unpaid", "with him here two short days break it as ever: " + String(d.state))
	# the warning that follows: his day to sign waits for him
	var w: Array = s.diplo.rows[cid * 8 + 1]
	w[Diplo.GRUDGE] = 100
	w[Diplo.ST] = -90
	w[Diplo.WARN] = s.tick
	_host(s, [Commands.player_offline(0, 1)])
	for i in 4:
		TCD._run(s, s.tick + DAY)
		w[Diplo.GRUDGE] = 100
	t.check(int(w[Diplo.WAR]) == 0 and int(w[Diplo.WARN]) > 0, "war on a colony whose player is away: %s" % [w])
	_host(s, [Commands.player_online(0, 1)])
	for i in 3:
		TCD._run(s, s.tick + DAY)
		w[Diplo.GRUDGE] = 100
	t.check(int(w[Diplo.WAR]) == 1, "he is back and does nothing about it: war as ever, %s" % [w])
