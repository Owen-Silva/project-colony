extends SceneTree
## Agreements with the planet's civilizations in a two-player game, scripted (lane civs-c1): the same digest on every
## OS. Both players write to every civ, answer what comes back (accept, counter, decline in turn), 0 breaks four
## alliances with one civ until it warns and declares war, 1 breaks one agreement late. Every 500 ticks the state hash
## goes into the digest. Three copies go through save and load (offers waiting, agreements signed, at war) and must keep
## the same hashes to the end.
## Prints "DIPLO tick=.. hash=..", then one line:
##   DIPLO REPLAY ok|FAIL digest=<n> end=<n> states=.. reloaded=.. ms=.. <reasons>
## Usage: <godot> --headless --path . -s tools/diplo_replay.gd     Cloud: tools/cloud_diplo_xplat.sh

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const Diplo = preload("res://sim/civs/diplo.gd")
const AD = preload("res://sim/army/army_defs.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const DealsReplay = preload("res://tools/deals_replay.gd")

const SEED := 6262
const EVERY := 500
const TICKS := 60000
const LATE := 50000
const OFFERS := [
	[{"k": "trade", "s": 1, "n": 10}, {"k": "map", "s": 0, "n": 1}],
	[{"k": "peace"}, {"k": "tariff", "s": 1, "n": 0}],
	[{"k": "tribute", "s": 0, "n": 2, "res": "logs"}, {"k": "trade", "s": 1, "n": 15}],
	[{"k": "map", "s": 0, "n": 0}, {"k": "map", "s": 1, "n": 0}],
]

var why: PackedStringArray = []

static func _send(s, c: Dictionary, by: int) -> void:
	c["by"] = by
	s.enqueue_net(c)

## Every order this tick calls for, worked out from the sim alone (so a loaded copy sends the same).
static func _drive(s, foe: int) -> void:
	var t: int = s.tick
	if t % 3000 == 300 and t < LATE:
		for p in s.players:
			for cid in s.civs.civ_ids():
				if cid != foe or int(p.pid) == 1:
					_send(s, Commands.diplo_offer(t, cid, OFFERS[(t / 3000 + cid + int(p.pid)) % OFFERS.size()], 3, 1), int(p.pid))
	if s.diplo == null or t % 100 != 0:
		return
	for d in s.diplo.papers:
		var id := int(d.id)
		var pid := int(d.pid)
		if String(d.state) == "offered":
			if int(d.civ) == foe and pid == 0:
				if t >= 500 + id * 100:
					_send(s, Commands.diplo_accept(t, id), 0)
			elif id % 3 == 0:
				_send(s, Commands.diplo_decline(t, id), pid)
			elif id % 3 == 1 and int(d.round) < 2:
				_send(s, Commands.diplo_counter(t, id, [{"k": "trade", "s": 1, "n": 3}], 2), pid)
			else:
				_send(s, Commands.diplo_accept(t, id), pid)
		elif String(d.state) == "signed" and pid == 0 and int(d.civ) == foe:
			_send(s, Commands.diplo_break(t, id), 0)
		elif String(d.state) == "signed" and pid == 1 and t == LATE and int(d.civ) != foe:
			_send(s, Commands.diplo_break(t, id, 0), 1)

func _want(ok: bool, what: String) -> void:
	if not ok:
		why.append(what)

func _initialize() -> void:
	var t0 := Time.get_ticks_msec()
	var s = Sim.new()
	s.new_game(SEED)
	var h: Vector2i = s.players[0].colony.home
	if s.add_player("P1", "", 1) == null:
		s.add_player("P1", "", 1, s.find_landing(posmod(h.x + 300, Defs.WORLD_W), h.y))
	print("DIPLO start players=%d os=%s arch=%s" % [s.players.size(), OS.get_name(), Engine.get_architecture_name()])
	if s.players.size() != 2:
		print("DIPLO REPLAY FAIL players")
		quit(1)
		return
	var ids: Array = s.civs.civ_ids()
	var foe: int = ids[ids.size() - 1]
	for p in s.players:
		p.colony.deposit_goods(Defs.Res.LOGS, 40)
		p.colony.deposit_goods(Defs.Res.STONE, 40)
		for k in 2:                               # without a roof everyone freezes the first night
			_want(DealsReplay._shelter(p.colony), "no_shelter%d" % int(p.pid))
		for cid in ids:
			p.trade.meet(s, cid, "replay")
	s.diplo = Diplo.new()
	s.diplo.opened = 3
	for i in 4:                                   # four alliances from the civ that 0 will wrong
		s.diplo._write(foe, 0, 1, "offered", 0, 9000, [[Diplo.ALLY, 0, 0, -1]], 0, 0, "", {})
	s.diplo._after(s, 0)
	print("DIPLO civs=%s wronged=%d" % [ids, foe])
	var copies: Array = []
	var stages := {}
	var digest: Array = []
	var same := 0
	var said := {}
	var all := {}
	while s.tick < TICKS and why.size() <= 8:
		_drive(s, foe)
		s.step()
		for q in copies:
			_drive(q, foe)
			q.step()
		var save := ""
		for d in s.diplo.papers:
			var st := String(d.state)
			if said.get(int(d.id), "") != st:
				said[int(d.id)] = st
				all[st] = int(all.get(st, 0)) + 1
				print("DIPLO tick=%d paper=%d civ=%d player=%d %s %s" % [s.tick, int(d.id), int(d.civ), int(d.pid), st, String(d.why)])
		if not stages.has("waiting") and all.has("waiting"):
			save = "waiting"
		elif not stages.has("signed") and s.diplo.papers.any(func(d): return String(d.state) == "signed" and int(d.civ) != foe):
			save = "signed"
		elif not stages.has("war") and s.diplo.wars != 0:
			save = "war"
			print("DIPLO tick=%d war" % s.tick)
		if save != "":
			stages[save] = true
			var q = Sim.new()
			var err: String = SaveSystem.from_json(SaveSystem.to_json(s, 1), q)
			if err != "":
				why.append("load_%s:%s" % [save, err])
			else:
				copies.append(q)
				_want(q.state_hash() == s.state_hash(), "load_differs_" + save)
				print("DIPLO tick=%d saved and loaded: %s" % [s.tick, save])
		if s.tick % EVERY == 0:
			var hv: int = s.state_hash()
			digest.append(hv)
			print("DIPLO tick=%d hash=%d" % [s.tick, hv])
			for i in copies.size():
				if copies[i].state_hash() == hv:
					same += 1
				else:
					why.append("reload%d_differs@%d" % [i, s.tick])
			for q in [s] + copies:
				q.events.clear()
				q.event_to.clear()
	for st in ["signed", "countered", "declined", "broken"]:
		_want(all.has(st), "never_" + st)
	_want(s.diplo.war(0, AD.Faction.CIV_FIRST + foe) and s.diplo.wars == 1 << (foe * 6), "war_pair")
	_want(copies.size() == 3, "copies%d" % copies.size())
	var got: PackedStringArray = []
	var ks := all.keys()
	ks.sort()
	for k in ks:
		got.append("%s:%d" % [k, all[k]])
	for p in s.players:
		var st: PackedStringArray = []
		for cid in ids:
			st.append("%d:%d" % [cid, s.diplo.standing(cid, int(p.pid))])
		print("DIPLO player=%d standing %s" % [int(p.pid), " ".join(st)])
	print("DIPLO REPLAY %s digest=%d end=%d states=%s reloaded=%d ms=%d %s" % ["ok" if why.is_empty() else "FAIL",
		hash(digest), s.state_hash(), ",".join(got), same, Time.get_ticks_msec() - t0, " ".join(why)])
	quit(0 if why.is_empty() else 1)
