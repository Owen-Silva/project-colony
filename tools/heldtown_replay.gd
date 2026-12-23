extends SceneTree
## Lane war-l6: 60 days with one held town, scripted: the same digest on every OS. The town falls, is kept, pays every
## kind of tax, loses its soldiers from day 35 on, rises, is put down, and is given back at the very end. Beside the
## world runs a second machine, saved and loaded in the middle of the choice, of the unrest and of the rising (the newest
## copy goes on); it looks at everything a screen reads, all the time.
## Prints "HELD day=.. hash=..", then:
##   HELD REPLAY ok|FAIL digest=<n> end=<n> days=<n> same=<hashes compared> ms=.. <reasons>
##   HELD COST day=.. us  pass=.. us  towns=10      (this machine's clock, not part of the digest)
## Usage: <godot> --headless --path . -s tools/heldtown_replay.gd     Cloud: tools/cloud_heldtown_xplat.sh

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const AD = preload("res://sim/army/army_defs.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const Diplo = preload("res://sim/civs/diplo.gd")
const Held = preload("res://sim/civs/held_towns.gd")
const TF = preload("res://tests/test_town_fight.gd")
const TH = preload("res://tests/test_held_towns.gd")
const DAY := Defs.DAY_TICKS
const DAYS := 60
const EVERY := 600
const GONE_DAY := 35

class Checks:
	var why: PackedStringArray = []
	func check(ok: bool, what := "") -> void:
		if not ok:
			why.append(what.replace(" ", "_"))

var k := Checks.new()
var cid := -1
var sid := -1
var mid: Array = []
var t0 := 0

func _send(s, c: Dictionary) -> void:
	c["by"] = 0
	s.enqueue_net(c)

static func _ours(s) -> Array:
	var out: Array = []
	var S = s.army.squads
	for sq in S.n:
		if S.is_live(sq) and S.size(sq) > 0 and S.faction[sq] == AD.player_faction(0):
			out.append(sq)
	return out

## What the script does at this tick, worked out from the sim alone (a loaded copy does the same).
func _drive(s) -> void:
	var t: int = s.tick
	var r = s.held_towns.rows.get(sid)
	if t == t0 + 300:
		_send(s, Commands.held_town(t, "keep", sid))
		return
	if r == null or t % 30 != 5:
		return
	var day := (t - t0) / DAY
	if (t - t0) % DAY < 30:
		for i in Defs.RES_COUNT:   # a colony that lives: nothing runs out, and there is room for the tax
			s.colony.stock[i] = mini(int(s.colony.stock[i]), 400) if i % 2 == 0 else maxi(int(s.colony.stock[i]), 200)
		s.colony.stock[Defs.Res.FOOD] = maxi(int(s.colony.stock[Defs.Res.FOOD]), 600)
		if day in [3, 12, 20]:
			_send(s, Commands.held_town(t, "tax", sid, [2, 0, 1][[3, 12, 20].find(day)]))
		if day == 1 and s.diplo.wars != 0:   # peace: this run is about the town
			s.diplo._row(s, cid, 0)[Diplo.WAR] = 0
			s.diplo._after(s, t)
	var ours := _ours(s)
	for sq in ours:
		for u in s.army.squads.members[sq]:
			s.army.hp[u] = s.army.hpmax[u]
			s.army.morale[u] = AD.MORALE_MAX
	if day >= GONE_DAY and int(r.warn) == 0 and int(r.rise) == 0 and (int(r.unrest) > Held.UNREST_WON or day == GONE_DAY) and not ours.is_empty():
		TF._gone(s, ours)
	elif ours.is_empty() and (day < GONE_DAY or (int(r.warn) != 0 and int(r.clock) > DAY - 3000 and int(r.rise) == 0)):
		TF._troops(s, 24 if day < GONE_DAY else 3, mid[0], mid[1])
	if int(r.rise) != 0 and s.town_fight.rows.has(sid) and t % 900 == 5 and int(r.unrest) >= 0:
		TF._defenders_gone(s, sid)   # (the fight itself is town_fight.gd's, with its own replay)

func _look(s) -> void:
	for i in s.held_towns.rows:
		s.held_towns.info(s, i)
		s.held_towns.keep_refusal(s, 0, i)
		s.civs.layout(i)
	for i in s.held_towns.asks:
		s.held_towns.preview(i)

func _load(s, what: String):
	var q = Sim.new()
	var err: String = SaveSystem.from_json(SaveSystem.to_json(s, 1), q)
	k.check(err == "" and q.state_hash() == s.state_hash(), "loaded in %s is not the same %s" % [what, err])
	print("HELD day=%.2f saved and loaded: %s" % [float(s.tick - t0) / DAY, what])
	return q

func _initialize() -> void:
	var ms := Time.get_ticks_msec()
	var w: Array = TH._fallen(k, 1)
	var s = w[0]
	if s == null:
		print("HELD REPLAY FAIL no_world %s" % " ".join(k.why))
		quit(1)
		return
	cid = w[1]
	sid = w[2]
	mid = w[4]
	TF._level(s, Defs.Difficulty.PEACEFUL)
	s._raids_rebuild()
	t0 = s.tick
	print("HELD start civ=%d town=%d people=%d os=%s arch=%s" % [cid, sid, s.held_towns.preview(sid).people, OS.get_name(), Engine.get_architecture_name()])
	var q = _load(s, "the choice")
	var marks := {"choice": true}
	var digest: Array = []
	var same := 0
	var parted := false
	var seen := {}
	var paid := 0
	var last_day := -1
	while s.tick < t0 + DAYS * DAY:
		for x in [s, q]:
			_drive(x)
			x.step()
			x.events.clear()
			x.event_to.clear()
		if s.tick % 30 == 7:
			_look(q)
		var r = s.held_towns.rows.get(sid)
		var mark := ""
		if r == null:
			k.check(s.tick - t0 < 400 or marks.has("lost"), "the town was lost on day %d" % ((s.tick - t0) / DAY))
			if s.tick - t0 >= 400:
				marks["lost"] = true
				break
		else:
			seen[int(r.tax)] = true
			if not marks.has("unrest") and s.tick - t0 > 2 * DAY + 4321:
				mark = "unrest"
			elif not marks.has("warning") and int(r.warn) != 0:
				mark = "warning"
			elif not marks.has("rising") and int(r.rise) != 0:
				mark = "rising"
			elif not marks.has("won") and marks.has("rising") and int(r.rise) == 0:
				marks["won"] = true
				k.check(int(r.unrest) == Held.UNREST_WON, "unrest after it %d" % r.unrest)
		if mark != "":
			marks[mark] = true
			q = _load(s, "the " + mark)
		if s.tick % EVERY == 0:
			var hv: int = s.state_hash()
			digest.append(hv)
			if q.state_hash() == hv:
				same += 1
			elif not parted:
				parted = true
				k.check(false, "the copy differs at day %.2f: %s" % [float(s.tick - t0) / DAY, TF._unlike(s, q)])
		var day: int = (s.tick - t0) / DAY
		if day != last_day and r != null:
			last_day = day
			paid += r.last.size()
			print("HELD day=%d hash=%d people=%d food=%d unrest=%d tax=%d last=%s due=%s men=%d" % [day, s.state_hash(), s.held_towns.people(r),
				int(r.food) / 1000, r.unrest, r.tax, r.last, r.due, s.held_towns.guards(s)[sid]])
	for m in ["unrest", "warning", "rising", "won"]:
		k.check(marks.has(m), "never " + m)
	k.check(seen.size() == 3 and paid > 0, "every tax %s, paid %d" % [seen.keys(), paid])
	if s.held_towns.rows.has(sid) and int(s.held_towns.rows[sid].rise) == 0:
		s.held_towns.apply(s, 0, Commands.held_town(s.tick, "back", sid))
		k.check(not s.held_towns.has_state() and s.civs.civs[cid].settlements.has(sid), "given back at the end")
	digest.append(s.state_hash())
	print("HELD REPLAY %s digest=%d end=%d days=%d same=%d ms=%d %s" % ["ok" if k.why.is_empty() else "FAIL", hash(digest), s.state_hash(),
		(s.tick - t0) / DAY, same, Time.get_ticks_msec() - ms, " ".join(k.why)])
	_cost(q)
	quit(0 if k.why.is_empty() else 1)

## Ten held towns: their day all at once, and the second in which nothing is due.
func _cost(s) -> void:
	for i in s.civs.sets.keys():
		var c := int(s.civs.sets[i].civ)
		if s.held_towns.rows.size() < 10 and not s.held_towns.rows.has(i) and s.civs.life.alive(c) and s.civs.civs[c].settlements.has(i):
			s.held_towns._take(s, i, 0, s.tick, 0)
	var n: int = s.held_towns.rows.size()
	var worst := 0
	var sum := 0
	for d in 20:
		for i in s.held_towns.rows:
			s.held_towns.rows[i].clock = DAY - 30
			s.held_towns.rows[i].unrest = 300
			s.held_towns.rows[i].warn = 0
		var us := Time.get_ticks_usec()
		s.held_towns.step(s)
		us = Time.get_ticks_usec() - us
		worst = maxi(worst, us)
		sum += us
	var idle := Time.get_ticks_usec()
	for d in 100:
		s.held_towns.step(s)
	print("HELD COST towns=%d day=%d us (worst %d) a second with nothing due=%d us" % [n, sum / 20, worst, (Time.get_ticks_usec() - idle) / 100])
