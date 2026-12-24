extends RefCounted
## rel-fix-net 2: what a joined client may put in the fields of upgrade, upgrade_cancel, place (with a level), pact,
## econ_district_paint, held_town, deal and diplo. One table of bad values for every field: the host's bundle drops each and tells
## the sender, and the sim refuses each with one line to its sender and the same state hash. The good ones still pass.

const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const CmdCheck = preload("res://sim/cmd_check.gd")
const CE = preload("res://sim/econ/commands_econ.gd")
const Lockstep = preload("res://net/lockstep.gd")
const Session = preload("res://net/session.gd")
const WB = preload("res://tests/test_army_wire_b.gd")
const TL = preload("res://tests/test_letters_net.gd")
const TS = preload("res://tests/test_levels_sim.gd")

const GONE := "(missing)"

## One good command of each kind and the fields to spoil.
static func _good() -> Array:
	return [
		[Commands.upgrade(0, 1, 2), ["id", "to"]],
		[Commands.upgrade_cancel(0, 1), ["id"]],
		[Commands.place(0, "house", 10, 10, 2), ["kind", "x", "y", "lv"]],
		[Commands.place(0, "house", 10, 10), ["kind", "x", "y"]],
		[Commands.pact(0, 1, "offer", "peace"), ["to", "op", "kind"]],
		[CE.district_paint(0, 5, 5, 9, 9, true), ["x", "y", "x2", "y2", "on"]],
		[Commands.held_town(0, "keep", 5), ["sid"]],
		[Commands.deal_offer(0, 1, "logs", 5, "", 0, 0, 0, "00"), ["op", "to"]],
		[{"type": "diplo", "tick": 0, "op": "war", "civ": 0}, ["op", "civ"]],
	]

## Every good command with one field spoiled in every way.
static func _bad() -> Array:
	var out: Array = []
	for g in _good():
		for f in g[1]:
			for v in [GONE, null, "", "2", 1.5, NAN, INF, 1e300, 1 << 62, -(1 << 62), [], [1, 2], {}, {"a": 1}]:
				var gone: bool = v is String and v == GONE
				if gone and f == "lv" or f == "kind" and g[0].type == "place" and v is String and v == "2":
					continue   # (no lv = the base level; a short text is left to the placement rules)
				var c: Dictionary = g[0].duplicate(true)
				if gone:
					c.erase(f)
				else:
					c[f] = v
				out.append(c)
	for v in [-1, 8, 99]:
		for g in [_good()[0], _good()[2]]:
			var c: Dictionary = g[0].duplicate(true)
			c["lv" if c.has("lv") else "to"] = v
			out.append(c)
	for v in [-1, 6, 99]:
		out.append(Commands.pact(0, v, "offer", "peace"))
	out.append(Commands.upgrade(0, 0, 2))
	out.append(Commands.upgrade(0, -5, 2))
	out.append(Commands.upgrade_cancel(0, -5))
	out.append(Commands.place(0, "x".repeat(900), 10, 10))
	out.append(Commands.place(0, "house", 10, -1))
	out.append(Commands.place(0, "house", 10, Defs.WORLD_H))
	return out

func test_net_fields_host_drops(t) -> void:
	for c in _bad():
		var ls = Lockstep.new()
		ls.is_host = true
		ls.me = 0
		ls.turn = 40
		ls.roster = {0: {"name": "Owen", "from": 0, "pid": 0}, 1: {"name": "Sam", "from": 0, "pid": 1}}
		var said: Array = []
		ls.letter_dropped.connect(func(pid, why): said.append([pid, why]))
		ls._inputs = {40: {1: [c]}}
		var b = JSON.parse_string(ls._build_bundle())
		t.check(b is Dictionary and not b.has("c") and said == [[1, "bad"]], "dropped, Sam is told: %s (%s)" % [str(c).left(120), said])
	for g in _good():
		var ls = Lockstep.new()
		ls.is_host = true
		ls.me = 0
		ls.turn = 40
		ls.roster = {0: {"name": "Owen", "from": 0, "pid": 0}, 1: {"name": "Sam", "from": 0, "pid": 1}}
		ls._inputs = {40: {1: [JSON.parse_string(JSON.stringify(g[0]))]}}   # (as the wire brings it: ints are doubles)
		var b = JSON.parse_string(ls._build_bundle())
		t.check(b is Dictionary and b.has("c") and b.c[0][1].size() == 1, "a good one passes: %s" % [g[0]])

func test_net_fields_sim_refuses(t) -> void:
	var r: Array = WB._duo(t, WB.SEED_B)
	if r.is_empty():
		return
	var s = r[0]
	s.step()
	var h: int = s.state_hash()
	for c in _bad():
		s.events.clear()                 # (only the newest 20 lines are kept)
		s.event_to.clear()
		WB._apply_now(s, [WB._by(c, 1)])
		var heard: Array = s.event_to.duplicate()
		t.check(s.state_hash() == h, "nothing changed: %s" % str(c).left(120))
		t.check(heard == [1], "one line, for its sender only: %s (%s)" % [str(c).left(120), s.events])

## The good shapes still do their work, also with the doubles JSON makes of ints.
func test_net_fields_good_still_run(t) -> void:
	var r := TS._arena(5151)
	var s = r[0]
	var c = r[1]
	var h: Vector2i = r[2]
	var b = TS._built(c, h, "house", 12, 12)
	if b == null:
		t.check(false, "no house")
		return
	s.enqueue({"type": "upgrade", "tick": float(s.tick), "id": float(b.id), "to": 2.0, "by": 0.0})
	s.apply_due()
	t.check(int(b.get("up", 0)) == 2, "upgrade runs: %s" % [s.events])
	s.enqueue({"type": "upgrade_cancel", "tick": s.tick, "id": float(b.id)})
	s.apply_due()
	t.check(not b.has("up"), "and stops again: %s" % [s.events])
	var n: int = c.buildings.size()
	s.enqueue({"type": "place", "tick": s.tick, "kind": "storage", "x": float(h.x + 12), "y": float(h.y - 14)})
	s.apply_due()
	t.check(c.buildings.size() == n + 1, "place runs: %s" % [s.events])
	t.check(CmdCheck.refusal({"type": "move", "dx": 1.0}) == "", "a good step passes")
	# (orders-hard S1: every command's fields are judged now; before, a text here went on to the handler)
	t.check(CmdCheck.refusal({"type": "move", "dx": "x"}) != "", "a step that is a text does not")

func test_net_fields_note_reaches_sender(t) -> void:
	var sim = TL.FakeSim.new()
	var s = TL._session(sim, 0)
	s.role = "host"
	s._peers = {1: {"state": "active", "slot": 1, "pid": 1, "q": []}, 3: {"state": "active", "slot": 3, "pid": 2, "q": []}}
	s.ls.letter_dropped.emit(1, "slow")
	s.ls.letter_dropped.emit(1, "bad")
	s.ls.letter_dropped.emit(1, "bad")
	t.check(s._peers[1].q.size() == 2 and JSON.parse_string(String(s._peers[1].q[-1])) == {"t": "letter_no", "why": "bad"},
		"Sam hears it once a second: %s" % [s._peers[1].q])
	t.check(s._peers[3].q.is_empty(), "Jake hears nothing")
	s.ls.letter_dropped.emit(0, "bad")
	t.check(s.sys_lines.size() == 1 and s.sys_lines[-1].text == Session.T_BAD_CMD, "the host's own line: %s" % [s.sys_lines])
	TL._done(s)
