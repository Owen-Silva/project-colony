extends SceneTree
## v0.3.1 proof: two colonies in one world, one player away from day 5 to day 288. Nobody plays his town meanwhile.
## godot --headless --path . -s tools/away_days.gd   (env AWAY_SEED=7311, AWAY_FROM=5, AWAY_TO=288, AWAY_EVERY=12 days a row,
## AWAY_MAX_MIN=300: stop with what there is). Cloud, both systems: tools/cloud_away_days.sh.
## "AWAY row" every AWAY_EVERY days (its hash is what the two systems compare), "AWAY log" = his town log as it is written,
## "AWAY DAYS ok|FAIL|stopped" last. FAIL: a war with him while he is shielded, people gone and hunger stuck for a day,
## or a save that loads with another hash.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Commands = preload("res://sim/commands.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const WB = preload("res://tests/test_army_wire_b.gd")
const TCD = preload("res://tests/test_civ_diplo.gd")
const DAY := Defs.DAY_TICKS
const LOOK := 30                          # ticks between two looks at war and hunger

var s
var why: PackedStringArray = []
var war_looks := 0
var hungry := 0                           # looks in a row with hunger
var hungry_max := 0
var stuck := 0                            # looks in a row with hunger and nobody left
var stuck_max := 0
var empty_looks := 0
var low := 1 << 30
var high := 0
var seen := ""                            # the newest town log line printed
var digest := PackedStringArray()

## (stands in for the test runner where a test helper wants one)
func check(ok: bool, what: String) -> void:
	if not ok:
		why.append(what.replace(" ", "_"))

func _env(k: String, d: int) -> int:
	var v := OS.get_environment(k)
	return int(v) if v != "" else d

func _init() -> void:
	var t0 := Time.get_ticks_msec()
	var from := _env("AWAY_FROM", 5)
	var to := _env("AWAY_TO", 288)
	var every := _env("AWAY_EVERY", 12)
	var cap := _env("AWAY_MAX_MIN", 300) * 60000
	var was := [Sim.citizens_new_worlds, Sim.gen_new_worlds]
	Sim.citizens_new_worlds = true         # the world the game makes: citizens on, the game's land
	Sim.gen_new_worlds = Sim.GEN_GAME
	var r: Array = WB._duo(self, _env("AWAY_SEED", 7311))
	Sim.citizens_new_worlds = was[0]
	Sim.gen_new_worlds = was[1]
	if r.is_empty():
		print("AWAY DAYS FAIL no world ", " ".join(why))
		quit(1)
		return
	s = r[0]
	if s.players[1].colony.cit == null:
		why.append("no_citizens")
	for p in s.players:                    # five days of a player who built a small town
		for k in ["storage", "farm", "farm", "forager", "house", "house"]:
			_place(p.colony, k)
		_staff(p.colony)
	var cid := -1
	var deal := {}
	var day := 0
	var stopped := false
	while day < to:
		if day == from - 1 and not s.civs.civ_ids().is_empty():
			cid = s.civs.civ_ids()[0]      # he pays a civilization tribute: it must rest, not turn into a war
			s.players[1].trade.meet(s, cid, "proof")
			deal = TCD._signed(s, cid, [{"k": "tribute", "s": 0, "n": 5, "res": "food"}, {"k": "peace"}], 20, 0, 1)
			print("AWAY tribute state=%s until_day=%d" % [deal.state, int(deal.until) / DAY])
		if day == from:
			_host(Commands.player_offline(0, 1))
			_row(day, "leaves")
		if day == (from + to) / 2:
			_reload(day)
		_a_day()
		day += 1
		if day % every == 0 and day != to:
			_row(day, "away" if day > from else "here")
		if Time.get_ticks_msec() - t0 > cap:
			stopped = day < to
			break
	_row(day, "before_he_is_back")
	_host(Commands.player_online(0, 1))
	for i in 60:
		s.step()
	_row(day, "back")
	print("AWAY card %s" % JSON.stringify(s.players[1].away, "", true))
	if not deal.is_empty():
		print("AWAY tribute state=%s left_days=%d" % [deal.state, (int(deal.until) - s.tick) / DAY])
	print("AWAY his town log, the last lines:")
	for l in s.players[1].colony.cit_host.cit._log if s.players[1].colony.cit != null else []:
		print("AWAY last ", l)
	if war_looks > 0:
		why.append("war_looks=%d" % war_looks)
	if stuck_max * LOOK > DAY:
		why.append("hunger_stuck")
	print("AWAY DAYS %s day=%d digest=%d people=%d low=%d high=%d empty_ticks=%d war_looks=%d hungry_max_ticks=%d stuck_max_ticks=%d ms=%d %s" % [
		"FAIL" if not why.is_empty() else ("stopped" if stopped else "ok"), day, hash("|".join(digest)),
		s.players[1].colony.population(), low, high, empty_looks * LOOK, war_looks, hungry_max * LOOK, stuck_max * LOOK,
		Time.get_ticks_msec() - t0, " ".join(why)])
	quit(0 if why.is_empty() and not stopped else 1)

func _host(cmd: Dictionary) -> void:
	cmd["by"] = -1
	WB._apply_now(s, [cmd])

func _a_day() -> void:
	var c = s.players[1].colony
	_staff(s.players[0].colony)            # player 0 is on and keeps his jobs filled; nobody does that for player 1
	for i in DAY:
		s.step()
		if s.tick % LOOK != 0:
			continue
		c = s.players[1].colony            # (a lost colony lands again as a new one)
		if c == null:
			continue
		var n: int = c.population()
		low = mini(low, n)
		high = maxi(high, n)
		if n == 0:
			empty_looks += 1
		hungry = hungry + 1 if c.hunger != 0 else 0
		hungry_max = maxi(hungry_max, hungry)
		stuck = stuck + 1 if c.hunger != 0 and n == 0 else 0
		stuck_max = maxi(stuck_max, stuck)
		if s.relations.shielded(1, s.tick) and (s.relations.pair_war(0, 1, s.tick)
				or (s.diplo != null and (s._wars_on() & s.diplo.wars_of(1)) != 0)):
			war_looks += 1
	if c != null and c.cit != null:
		var log: PackedStringArray = c.cit_host.cit._log
		for i in range(log.rfind(seen) + 1 if seen != "" else 0, log.size()):
			print("AWAY log ", log[i])
		if not log.is_empty():
			seen = log[log.size() - 1]
	s.events.clear()
	s.event_to.clear()

func _row(day: int, what: String) -> void:
	var c = s.players[1].colony
	var h: int = s.state_hash()
	digest.append(str(h))
	print("AWAY row day=%d %s people=%d meals=%d hunger=%d beds=%d buildings=%d raids_sent=%d other=%d hash=%d" % [day, what,
		c.population(), c.food_meals(), c.hunger, c.housing_capacity(), c.buildings.size(), s.raids.launched,
		s.players[0].colony.population(), h])

func _reload(day: int) -> void:
	var copy = Sim.new()
	var err: String = SaveSystem.from_json(SaveSystem.to_json(s, 1), copy)
	if err != "" or copy.state_hash() != s.state_hash():
		why.append("reload_day_%d_%s" % [day, err.replace(" ", "_")])
	print("AWAY reload day=%d same=%s" % [day, copy.state_hash() == s.state_hash()])

func _staff(c) -> void:
	for kind in ["farm", "forager"]:
		for b in c.buildings:
			if b.kind == kind and b.done and int(b.workers) < int(Defs.bdef(kind).cap):
				c.set_workers(b.id, int(Defs.bdef(kind).cap))

## A finished building of `kind` on the nearest free spot (families_soak.gd's way).
func _place(c, kind: String) -> void:
	for off: Vector2i in c._rings(20):
		if maxi(absi(off.x), absi(off.y)) < 3 or posmod(off.x, 3) != 0 or posmod(off.y, 3) != 0:
			continue
		var at: Vector2i = c.home + off
		if c.placement_error(kind, at.x, at.y) == "":
			var id: int = c.place(kind, at.x, at.y)
			if id > 0:
				c.debug_complete(id)
				return
