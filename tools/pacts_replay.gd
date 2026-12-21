extends SceneTree
## Pacts in a six-player war, scripted (lane pacts): the same digest on every OS. Pairs 0-1, 2-3 and 4-5 have squads
## face to face; the script makes peace, crosses offers, lets one run out, breaks, renews inside the notice, and fights
## again after it. Every 500 ticks the state hash goes into the digest; at SAVE_AT (inside a notice, with an offer
## open) a copy goes through save and load and must keep the same hashes to the end.
## Prints "PACTS tick=.. hash=..", then one line:
##   PACTS REPLAY ok|FAIL digest=<n> end=<n> fought_before=.. fought_after=.. reloaded=.. <reasons>
## Usage: <godot> --headless --path . -s tools/pacts_replay.gd     Cloud: tools/cloud_pacts_xplat.sh

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const CA = preload("res://sim/army/commands_army.gd")
const AD = preload("res://sim/army/army_defs.gd")
const Rel = preload("res://sim/army/relations.gd")
const SaveSystem = preload("res://sim/save_system.gd")

const SEED := 6161
const TICKS := 20400
const EVERY := 500
const SAVE_AT := 5500

## [tick, sender, to, op, kind]
const PACTS := [
	[300, 0, 1, "offer", "peace"], [310, 2, 3, "offer", "ally"], [310, 3, 2, "offer", "ally"], [320, 4, 5, "offer", "ally"],
	[330, 1, 0, "accept", "peace"], [340, 1, 0, "accept", "peace"], [350, 5, 4, "accept", "peace"],
	[700, 1, 0, "break", "peace"], [710, 1, 0, "break", "peace"], [720, 0, 1, "break", "peace"],
	[4000, 2, 3, "break", "ally"], [5400, 3, 2, "offer", "peace"], [6000, 2, 3, "accept", "peace"],
	[6100, 0, 2, "offer", "ally"], [6200, 0, 2, "withdraw", "ally"], [6210, 0, 2, "withdraw", "ally"], [6220, 2, 3, "withdraw", "peace"], [6300, 0, 4, "offer", "peace"], [6400, 4, 0, "decline", "peace"],
]
## [tick, a, b, kind]: what must stand at that tick.
const STANDS := [
	[299, 0, 1, 0], [335, 0, 1, 1], [335, 2, 3, 2], [400, 4, 5, 0], [18650, 0, 1, 1], [18750, 0, 1, 0], [5900, 2, 3, 2],
	[6050, 2, 3, 1], [20300, 2, 3, 1], [20300, 0, 2, 0], [20300, 0, 4, 0],
]

var why: PackedStringArray = []

static func _hp(s, pid: int) -> int:
	var f := AD.player_faction(pid)
	var tot := 0
	for u in s.army.n:
		if s.army.is_live(u) and int(s.army.faction[u]) == f:
			tot += int(s.army.hp[u])
	return tot

static func _squads(s, pid: int) -> Array:
	var out: Array = []
	for i in s.army.squads.n:
		if s.army.squads.is_live(i) and int(s.army.squads.faction[i]) == AD.player_faction(pid):
			out.append(i)
	return out

static func _send(s, c: Dictionary, by: int) -> void:
	c["tick"] = s.tick
	if by >= 0:
		c["by"] = by
	s.enqueue_net(c)

## Every order this tick calls for, worked out from the sim alone (so a loaded copy sends the same).
static func _drive(s, at: Array) -> void:
	var t: int = s.tick
	for p in PACTS:
		if int(p[0]) == t:
			_send(s, Commands.pact(t, p[2], p[3], p[4]), p[1])
	if t == 60 or t == 18500:
		for i in 3:
			for k in 2:
				_send(s, CA.army_spawn(t, "militia", AD.player_faction(i * 2 + k), at[i].x + 3 * k, at[i].y, 8), -1)
	if t == 70 or t == 200 or t == 340 or t == 18800:
		for pid in 6:
			var foes := _squads(s, pid ^ 1)
			var mine := _squads(s, pid)
			if not foes.is_empty() and not mine.is_empty() and not s.army.squads.members[foes.back()].is_empty():
				_send(s, CA.army_order(t, [mine.back()], "attack", -1, -1, -1, -1, int(s.army.squads.members[foes.back()][0])), pid)

func _initialize() -> void:
	var t0 := Time.get_ticks_msec()
	var s = Sim.new()
	s.new_game(SEED)
	var h: Vector2i = s.players[0].colony.home
	for i in range(1, 6):
		if s.add_player("P%d" % i, "", i) == null:
			s.add_player("P%d" % i, "", i, s.find_landing(posmod(h.x + 300 * i, Defs.WORLD_W), h.y))
	print("PACTS start players=%d os=%s arch=%s" % [s.players.size(), OS.get_name(), Engine.get_architecture_name()])
	if s.players.size() != 6:
		print("PACTS REPLAY FAIL players")
		quit(1)
		return
	for i in 6:
		s.relations.cols[i * Rel.K_N + Rel.K_PROT_UNTIL] = 0
	var at: Array = []
	for i in 3:
		var hh: Vector2i = s.players[i * 2].colony.home
		at.append(s._raid_spawn_tile(hh.x, hh.y + 10))
	var q = null
	var digest: Array = []
	var before := 0
	var after := 0
	var hp := [0, 0]
	var same := 0
	while s.tick < TICKS:
		_drive(s, at)
		if q != null:
			_drive(q, at)
			q.step()
		for k in 2:
			hp[k] = _hp(s, k)
		s.step()
		var lost: bool = _hp(s, 0) < hp[0] or _hp(s, 1) < hp[1]
		if lost and s.tick < 331:
			before += 1
		if lost and s.tick > 18701:
			after += 1
		for x in STANDS:
			if int(x[0]) == s.tick and s.relations.pact_of(x[1], x[2]) != int(x[3]):
				why.append("tick%d:%d-%d=%d" % [s.tick, x[1], x[2], s.relations.pact_of(x[1], x[2])])
		if s.tick == SAVE_AT:
			q = Sim.new()
			var err: String = SaveSystem.from_json(SaveSystem.to_json(s, 1), q)
			if err != "":
				why.append("load:" + err)
		if s.tick % EVERY == 0:
			var hv: int = s.state_hash()
			digest.append(hv)
			print("PACTS tick=%d hash=%d" % [s.tick, hv])
			if q != null:
				if q.state_hash() == hv:
					same += 1
				else:
					why.append("reload_differs@%d" % s.tick)
			s.events.clear()
			s.event_to.clear()
			if q != null:
				q.events.clear()
				q.event_to.clear()
	if before == 0:
		why.append("no_fight_before")
	if after == 0:
		why.append("no_fight_after")
	print("PACTS REPLAY %s digest=%d end=%d fought_before=%d fought_after=%d reloaded=%d ms=%d %s" % ["ok" if why.is_empty() else "FAIL",
		hash(digest), s.state_hash(), before, after, same, Time.get_ticks_msec() - t0, " ".join(why)])
	quit(0 if why.is_empty() else 1)
