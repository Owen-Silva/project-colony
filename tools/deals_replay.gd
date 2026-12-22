extends SceneTree
## Trade deals in a six-player game, scripted (lane civs-b1): the same digest on every OS. 0 offers 1 goods for goods
## and it goes through; 2 offers 3 and 3 counters with a map share, which 2 accepts; 4 and 1 trade and a soldier robs
## 4's courier; later 0's offer is taken back and accepted in the same tick, and 1's is declined. Every 500 ticks the
## state hash goes into the digest. Four copies go through save and load (offers on the road, the first tick an offer
## waits, goods on the road, late) and must keep the same hashes to the end.
## Prints "DEALS tick=.. hash=..", then one line:
##   DEALS REPLAY ok|FAIL digest=<n> end=<n> states=.. reloaded=.. ms=.. <reasons>
## Usage: <godot> --headless --path . -s tools/deals_replay.gd     Cloud: tools/cloud_deals_xplat.sh

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const CA = preload("res://sim/army/commands_army.gd")
const AD = preload("res://sim/army/army_defs.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const CourierRoute = preload("res://sim/courier_route.gd")
const Explore = preload("res://sim/explore.gd")
const Rel = preload("res://sim/army/relations.gd")
const TL = preload("res://tests/test_letters.gd")

const SEED := 6262
const TICKS := 30000
const EVERY := 500
const LATE := 14000
const PAIRS := [[0, 1], [2, 3], [4, 1]]      # who trades (4 and 5 live 1800 tiles apart: a day and a half on foot)

var why: PackedStringArray = []

static func _send(s, c: Dictionary, by: int) -> void:
	if by >= 0:
		c["by"] = by
	s.enqueue_net(c)

static func _way(s, a: int, b: int) -> String:
	return TL._route_for(s, a, b)

## Every order this tick calls for, worked out from the sim alone (so a loaded copy sends the same).
static func _drive(s) -> void:
	var t: int = s.tick
	if t == 300:
		_send(s, Commands.deal_offer(t, 1, "logs", 10, "stone", 8, 0, 0, _way(s, 0, 1)), 0)
		_send(s, Commands.deal_offer(t, 3, "logs", 4, "stone", 20, 0, 0, _way(s, 2, 3)), 2)
		_send(s, Commands.deal_offer(t, 1, "logs", 6, "stone", 5, 0, 1, _way(s, 4, 1)), 4)
	if t == LATE:
		_send(s, Commands.deal_offer(t, 1, "logs", 1, "", 0, 0, 0, _way(s, 0, 1)), 0)
		_send(s, Commands.deal_offer(t, 0, "", 0, "logs", 2, 1, 0, _way(s, 1, 0)), 1)
	if t % 50 != 0 or s.deals == null:
		return
	for d in s.deals.deals:
		if String(d.state) != "waiting":
			continue
		var id := int(d.id)
		var a := int(d.parties[0].pid)
		var b := int(d.parties[1].pid)
		if int(d.made) >= LATE and a == 0:
			_send(s, Commands.deal_withdraw(t, id), a)
			_send(s, Commands.deal_accept(t, id), b)
		elif int(d.made) >= LATE and a == 1:
			_send(s, Commands.deal_decline(t, id), b)
		elif a == 2:
			_send(s, Commands.deal_counter(t, id, "stone", 7, "logs", 9, 1, 1, _way(s, b, a)), b)
		else:
			if a == 4:
				var h: Vector2i = s.players[4].colony.home
				_send(s, CA.army_spawn(t, "militia", AD.player_faction(b), posmod(h.x + 40, Defs.WORLD_W), h.y, 3), -1)
			_send(s, Commands.deal_accept(t, id, _way(s, b, a)), b)

static func _dry(s, a: int, b: int) -> void:
	for pr in [[a, b], [b, a]]:
		var keys := TL._walk(s.players[pr[0]].colony.home, s.players[pr[1]].colony.home)
		var wet := CourierRoute.wet_of(s.world, keys)
		for i in keys.size():
			if wet[i] == 1:
				s.world.tile(keys[i] % Defs.WORLD_W, keys[i] / Defs.WORLD_W)
				s.world.set_tile(keys[i] % Defs.WORLD_W, keys[i] / Defs.WORLD_W, Defs.Terrain.GRASS)

## A finished shelter on the nearest free ground.
static func _shelter(col) -> bool:
	for r in range(4, 24):
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if maxi(absi(dx), absi(dy)) != r:
					continue
				var x := posmod(col.home.x + dx, Defs.WORLD_W)
				if col.placement_error("shelter", x, col.home.y + dy) == "":
					var id: int = col.place("shelter", x, col.home.y + dy)
					if id > 0:
						col.complete(col.building(id))
						return true
	return false

## Chunks where `to` lacks a cell `from` has explored.
static func _short(from, to) -> int:
	var n := 0
	for ck in from.masks:
		if (Explore._mask(from.masks[ck]) & ~Explore._mask(to.masks.get(ck, 0))) != 0:
			n += 1
	return n

func _want(ok: bool, what: String) -> void:
	if not ok:
		why.append(what)

func _initialize() -> void:
	var t0 := Time.get_ticks_msec()
	var s = Sim.new()
	s.new_game(SEED)
	var h: Vector2i = s.players[0].colony.home
	for i in range(1, 6):
		if s.add_player("P%d" % i, "", i) == null:
			s.add_player("P%d" % i, "", i, s.find_landing(posmod(h.x + 300 * i, Defs.WORLD_W), h.y))
	print("DEALS start players=%d os=%s arch=%s" % [s.players.size(), OS.get_name(), Engine.get_architecture_name()])
	if s.players.size() != 6:
		print("DEALS REPLAY FAIL players")
		quit(1)
		return
	TL._war(s, Defs.Difficulty.HARD)
	for i in 6:
		s.players[i].colony.deposit_goods(Defs.Res.LOGS, 40)
		s.players[i].colony.deposit_goods(Defs.Res.STONE, 40)
	for i in 6:                               # _war only opens 0 and 1; and without a roof everyone freezes the first night
		var o: int = i * Rel.K_N
		s.relations.cols[o + Rel.K_PROT_UNTIL] = s.tick
		s.relations.cols[o + Rel.K_BACK_UNTIL] = 0
		for k in 2:
			_want(_shelter(s.players[i].colony), "no_shelter%d" % i)
	for pr in PAIRS:
		_dry(s, pr[0], pr[1])
		var ha: Vector2i = s.players[pr[0]].colony.home
		var hb: Vector2i = s.players[pr[1]].colony.home
		print("DEALS pair %d-%d homes=%s %s tiles=%d" % [pr[0], pr[1], ha, hb, TL._walk(ha, hb).size()])
	var copies: Array = []
	var stages := {}
	var digest: Array = []
	var same := 0
	var said := {}
	while s.tick < TICKS:
		_drive(s)
		s.step()
		for q in copies:
			_drive(q)
			q.step()
		var save := ""
		if s.deals != null:
			for d in s.deals.deals:
				var st := String(d.state)
				if said.get(int(d.id), "") != st:
					said[int(d.id)] = st
					print("DEALS tick=%d deal=%d %s" % [s.tick, int(d.id), st])
					if st == "waiting":           # why an answer would be refused goes in the log
						var acc := Commands.deal_accept(s.tick, int(d.id), _way(s, int(d.parties[1].pid), int(d.parties[0].pid)))
						print("DEALS tick=%d deal=%d accept now: \"%s\"" % [s.tick, int(d.id), s.deals.answer_refusal(s, int(d.parties[1].pid), acc)])
					if st in ["sent", "waiting", "agreed"] and not stages.has(st):
						save = st
					if int(d.prev) == 2 and st == "agreed":
						_want(_short(s.players[2].explore, s.players[3].explore) == 0 and _short(s.players[3].explore, s.players[2].explore) == 0, "map_short")
						stages["map"] = true
		if s.tick == LATE + 200:
			save = "late"
		if save != "":
			stages[save] = true
			var q = Sim.new()
			var err: String = SaveSystem.from_json(SaveSystem.to_json(s, 1), q)
			if err != "":
				why.append("load_%s:%s" % [save, err])
			else:
				copies.append(q)
				_want(q.state_hash() == s.state_hash(), "load_differs_" + save)
				print("DEALS tick=%d saved and loaded: %s" % [s.tick, save])
		if s.tick % Defs.DAY_TICKS == 0:
			var pops := []
			for p in s.players:
				pops.append(p.colony.agents.size() + int(p.colony.couriers))
			print("DEALS tick=%d colonists=%s" % [s.tick, pops])
		if s.tick % EVERY == 0:
			var hv: int = s.state_hash()
			digest.append(hv)
			print("DEALS tick=%d hash=%d" % [s.tick, hv])
			for i in copies.size():
				if copies[i].state_hash() == hv:
					same += 1
				else:
					why.append("reload%d_differs@%d" % [i, s.tick])
			if why.size() > 8:
				break
			for q in [s] + copies:
				q.events.clear()
				q.event_to.clear()
	var got: PackedStringArray = []
	var by := {}
	if s.deals != null:
		for d in s.deals.deals:
			got.append("%d:%s" % [int(d.id), String(d.state)])
			by["%d%s" % [int(d.parties[0].pid), "b" if int(d.made) >= LATE else ""]] = d
	var none := {"state": "missing", "next": 0, "parties": [{"goods": ""}, {"goods": ""}]}
	_want(String(by.get("0", none).state) == "done" and String(by.get("0", none).parties[0].goods) == "here", "deal01")
	_want(String(by.get("2", none).state) == "countered" and int(by.get("2", none).next) > 0, "counter")
	_want(String(by.get("3", none).state) == "done" and stages.has("map"), "countered_deal")
	_want(String(by.get("4", none).state) == "done" and String(by.get("4", none).parties[0].goods) == "lost"
		and String(by.get("4", none).parties[1].goods) == "here", "loss_on_the_road")
	_want(String(by.get("0b", none).state) == "withdrawn", "race")
	_want(String(by.get("1b", none).state) == "declined", "decline")
	_want(copies.size() == 4, "copies%d" % copies.size())
	print("DEALS REPLAY %s digest=%d end=%d states=%s reloaded=%d ms=%d %s" % ["ok" if why.is_empty() else "FAIL",
		hash(digest), s.state_hash(), ",".join(got), same, Time.get_ticks_msec() - t0, " ".join(why)])
	quit(0 if why.is_empty() else 1)
