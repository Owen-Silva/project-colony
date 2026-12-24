extends RefCounted
## v0.3.1 "a fair world for the friend who is away": the shield of who left last, offers that wait, tribute that rests,
## towns with nobody left, "while you were away".

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Commands = preload("res://sim/commands.gd")
const Rel = preload("res://sim/army/relations.gd")
const WB = preload("res://tests/test_army_wire_b.gd")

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
