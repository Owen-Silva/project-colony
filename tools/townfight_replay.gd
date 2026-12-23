extends SceneTree
## A town stormed in a two-player game, scripted (lane war-l4): the same digest on every OS. Player 0 declares war,
## sends 72 soldiers a day later against a house, then to the plaza; the town falls; they are gone, it is repaired.
## Every order goes the way a player's order goes (Sim.enqueue_net). The soldiers are put there and kept healthy by the
## script, the same on every machine. Beside the world runs a second machine, loaded at the start, that looks at every
## town all the time, and one copy each saved and loaded half way through the house, the hold and the loot.
## Prints "TOWN tick=.. hash=..", then one line:
##   TOWN REPLAY ok|FAIL digest=<n> end=<n> same=<hashes compared> ms=.. <reasons>
## Usage: <godot> --headless --path . -s tools/townfight_replay.gd     Cloud: tools/cloud_townfight_xplat.sh

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const AD = preload("res://sim/army/army_defs.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const TownFight = preload("res://sim/civs/town_fight.gd")
const TownSolid = preload("res://sim/civs/town_solid.gd")
const TW = preload("res://tests/test_civ_war.gd")
const TT = preload("res://tests/test_town_fight.gd")

const EVERY := 100
const MEN := 72

class Checks:
	var why: PackedStringArray = []
	func check(ok: bool, what := "") -> void:
		if not ok:
			why.append(what.replace(" ", "_"))

var k := Checks.new()
var cid := -1
var sid := -1
var t0 := 0                  # war is declared here
var t1 := 0                  # the soldiers stand before the town
var gone_at := 0             # and are gone again
var house: Array = []

func _send(s, c: Dictionary) -> void:
	c["by"] = 0
	s.enqueue_net(c)

static func _ours(s) -> Array:
	var out: Array = []
	for sq in s.army.squads.n:
		if s.army.squads.is_live(sq) and s.army.squads.size(sq) > 0 and s.army.squads.faction[sq] == AD.player_faction(0):
			out.append(sq)
	return out

## Everything the script does at this tick, worked out from the sim alone (a loaded copy does the same).
func _drive(s) -> void:
	var t: int = s.tick
	if t == t0:
		_send(s, Commands.diplo_war(t, cid))
	if t < t1 or (gone_at > 0 and t > gone_at):
		return
	var c: Dictionary = s.civs.sets[sid]
	if t == t1:
		TT._troops(s, MEN, posmod(int(c.x) + int(c.r) + 12, Defs.WORLD_W), int(c.y))
	if t == gone_at:
		TT._gone(s, _ours(s))
		return
	if t % 30 != 5 or not s.town_fight.fighting(sid):
		return
	var S = s.army.squads
	var lay: Dictionary = s.civs.layout(sid)
	var mid: Array = TownFight._plaza_mid(lay)
	var to := Vector2i(mid[0], mid[1])
	if not s.town_fight.solid.fell(sid, Defs.tkey(house[1], house[2])):
		to = Vector2i(house[1], house[2])
	var ids: Array = []
	for sq in _ours(s):
		for u in S.members[sq]:
			s.army.hp[u] = s.army.hpmax[u]
		if TownSolid._goal(S, sq) != to:
			ids.append(sq)
	if not ids.is_empty() and int(s.town_fight.rows[sid].won) == 0 and t % 90 == 5:
		_send(s, Commands.army_order(t, ids, "engage", to.x, to.y))

## What somebody's screen asks of the towns; it must never change anything.
func _look_at_all(s) -> void:
	for i in s.civs.sets.keys():
		s.civs.layout(i)
	s.civ_war.strength_of(cid)
	s.town_fight.seconds_left(sid)

## Where everybody is, for whoever reads the log.
func _say(s, r: Dictionary) -> void:
	var S = s.army.squads
	var at: Array = []
	for sq in _ours(s):
		var u: int = S.members[sq][0]
		at.append([S.size(sq), S.op[sq], TownSolid._goal(S, sq), s.army.x[u] / AD.SUB, s.army.y[u] / AD.SUB, s.army.state[u], s.army.brk[u]])
	print("TOWN tick=%d fight=%s defenders=%s hold=%s ours=%s" % [s.tick, not r.is_empty(), r.get("men", 0), r.get("hold", 0), at])

func _load(s, what: String):
	var q = Sim.new()
	var err: String = SaveSystem.from_json(SaveSystem.to_json(s, 1), q)
	k.check(err == "", "load %s: %s" % [what, err])
	k.check(q.state_hash() == s.state_hash(), "loaded at %s is not the same" % what)
	print("TOWN tick=%d saved and loaded: %s" % [s.tick, what])
	return q

func _initialize() -> void:
	var ms := Time.get_ticks_msec()
	var w: Array = TW._world(k)
	var s = w[0]
	if s == null:
		print("TOWN REPLAY FAIL no_world")
		quit(1)
		return
	cid = w[1]
	sid = s.civs.civs[cid].settlements[0]
	var life = s.civs.life.civ[cid]
	life.tech = maxi(int(life.tech), 2)
	life.peak = maxi(int(life.peak), 1500000)
	var h: Vector2i = s.players[0].colony.home
	if s.add_player("P1", "", 1) == null:
		s.add_player("P1", "", 1, s.find_landing(posmod(h.x + 300, Defs.WORLD_W), h.y))
	s.difficulty = Defs.Difficulty.HARD
	s._set_difficulty(Defs.Difficulty.HARD)
	s._raids_rebuild()   # (the test world silences the bandits; a loaded copy works out their camps from the first day)
	t0 = s.tick + 10
	t1 = t0 + Defs.DAY_TICKS + 120
	print("TOWN start players=%d civ=%d town=%d os=%s arch=%s" % [s.players.size(), cid, sid, OS.get_name(), Engine.get_architecture_name()])
	var names := ["looker"]
	var copies: Array = [_load(s, "start")]
	var digest: Array = []
	var same := 0
	var marks := {}
	var parted := {}
	var end := t1 + 30000
	while s.tick < end:
		if s.tick == t1:
			var lay: Dictionary = s.civs.layout(sid)
			var x := posmod(int(s.civs.sets[sid].x) + int(s.civs.sets[sid].r) + 12, Defs.WORLD_W)
			for b in lay.buildings:
				if b[0] == "house" and (house.is_empty() or TownFight._house_dist(b, x, int(s.civs.sets[sid].y)) < TownFight._house_dist(house, x, int(s.civs.sets[sid].y))):
					house = b
			print("TOWN tick=%d the house %s, wars %d" % [s.tick, house, s.diplo.wars if s.diplo != null else 0])
		for q in [s] + copies:
			_drive(q)
			q.step()
			q.events.clear()
			q.event_to.clear()
		if s.tick % 30 == 7:
			_look_at_all(copies[0])
		var r: Dictionary = s.town_fight.rows.get(sid, {})
		var mark := ""
		if not house.is_empty() and not marks.has("house") and s.town_fight.solid.dmg.get(sid, {}).has(Defs.tkey(house[1], house[2])):
			mark = "house"
		elif not marks.has("hold") and int(r.get("hold", 0)) >= 900:
			mark = "hold"
		elif not marks.has("loot") and not s.town_fight.bags.is_empty():
			mark = "loot"
			gone_at = s.tick + 600
			end = gone_at + TownFight.LEAVE_TICKS + 6000
		if mark != "":
			marks[mark] = s.tick
			names.append(mark)
			copies.append(_load(s, mark))
			print("TOWN tick=%d men=%s bags=%s" % [s.tick, r.get("men", -1), s.town_fight.bags.size()])
		if s.tick > t1 and s.tick % 1500 == 0:
			_say(s, r)
		if s.tick % EVERY == 0:
			var hv: int = s.state_hash()
			digest.append(hv)
			if s.tick % 1000 == 0 or s.town_fight.fighting(sid):
				print("TOWN tick=%d hash=%d" % [s.tick, hv])
			for i in copies.size():
				if copies[i].state_hash() == hv:
					same += 1
				elif not parted.has(i):
					parted[i] = true
					k.check(false, "copy %s differs at %d: %s" % [names[i], s.tick, TT._unlike(s, copies[i])])
					print("TOWN raids here  ", Array(s.raids.canonical()))
					print("TOWN raids there ", Array(copies[i].raids.canonical()))
	for m in ["house", "hold", "loot"]:
		k.check(marks.has(m), "never " + m)
	k.check(not s.town_fight.fighting(sid), "never over")
	k.check(s.town_fight.solid.tiles.is_empty(), "the town is still solid")
	print("TOWN REPLAY %s digest=%d end=%d same=%d ms=%d %s" % ["ok" if k.why.is_empty() else "FAIL", hash(digest), s.state_hash(),
		same, Time.get_ticks_msec() - ms, " ".join(k.why)])
	quit(0 if k.why.is_empty() else 1)
