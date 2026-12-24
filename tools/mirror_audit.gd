extends SceneTree
## Lane mirror-audit: plays a rich world on, and at many points asks: does a machine that has JUST loaded this world
## hold what the machine that made the save holds, and do the same orders on the very next turn keep the two equal?
##   --mode=host --world=W --every=E --from=F --ticks=N --out=DIR [--steps=60]
##       W = a fixture name (tools/fixtures/<W>.json, replayed) or one of the built worlds in _build() below.
##       At every checkpoint a second Sim loads the save; the two are walked by reflection (tests/mirror_walk.gd) at
##       load, after 1 step and after `steps`; both get the same orders, one by one, before the first step. Prints
##       MIRROR lines; writes DIR/<W>_<tick>.json for a second process.
##   --mode=join --file=F     loads one such file in a process of its own (its static variables are its own too), gives
##       the same orders and compares every hash with the host's. Prints MIRRORX lines.
## The two clocks lane first-turn-2 repairs (Colony.tick, Army.now) are set on the loaded side first: Walk.seat().
## Cloud: tools/cloud_mirror.sh

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const CA = preload("res://sim/army/commands_army.gd")
const Player = preload("res://sim/player.gd")
const Tech = preload("res://sim/tech.gd")
const Colony = preload("res://sim/colony.gd")
const Orders = preload("res://sim/orders.gd")
const Sandbox = preload("res://sim/sandbox.gd")
const DevCity = preload("res://sim/dev_city.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const Lockstep = preload("res://net/lockstep.gd")
const Replay = preload("res://tools/lockstep_replay.gd")
const Walk = preload("res://tests/mirror_walk.gd")

class Checks:
	var bad: PackedStringArray = []
	func check(ok: bool, what := "") -> void:
		if not ok:
			bad.append(what)

var found := {}          # key -> {stages: {"0": n, "1": n, "60": n}, at, host, load, tick}

func _initialize() -> void:
	var args := {}
	for a in OS.get_cmdline_user_args():
		var kv := a.trim_prefix("--").split("=", true, 1)
		args[kv[0]] = kv[1] if kv.size() > 1 else "1"
	if args.get("mode", "host") == "join":
		_join(String(args["file"]))
	else:
		_host(args)
	quit(0)

static func _hash(s) -> int:
	return Lockstep.state_hash(s)

static func _load(text: String):
	var s = Sim.new()
	var err: String = SaveSystem.from_json(text, s)
	return s if err == "" else null

# --- the host's side ----------------------------------------------------------------------------------------

func _host(args: Dictionary) -> void:
	var name := String(args["world"])
	var every := int(args.get("every", "3000"))
	var steps := int(args.get("steps", "60"))
	var from := int(args.get("from", "0"))
	var ticks := int(args.get("ticks", "30000"))
	var out := String(args.get("out", ""))
	var w: Array = _build(name)
	var s = w[0]
	if s == null:
		print("MIRROR %s FAIL no world" % name)
		return
	var cmds: Array = w[1]
	var t0: int = s.tick
	var ci := 0
	var next := t0 + from
	var checks := 0
	var parted := 0
	var ms := Time.get_ticks_msec()
	while s.tick < t0 + ticks:
		if s.tick >= next and s.joining.is_empty():
			next = s.tick + every + 7        # another phase of every clock each time
			var stream := {}
			var j := ci
			while j < cmds.size() and int(cmds[j][0]) < s.tick + steps:
				var k := str(maxi(0, int(cmds[j][0]) - s.tick))
				if not stream.has(k):
					stream[k] = []
				stream[k].append(cmds[j][1])
				j += 1
			checks += 1
			if not _checkpoint(s, name, stream, steps, out, checks):
				parted += 1
			ci = j
			while ci < cmds.size() and int(cmds[ci][0]) < s.tick:
				ci += 1
			continue
		while ci < cmds.size() and int(cmds[ci][0]) <= s.tick:
			s.enqueue_net(cmds[ci][1])
			ci += 1
		s.step()
		if s.tick % 64 == 0:
			s.events.clear()
			s.event_to.clear()
	var ks := found.keys()
	ks.sort()
	for k in ks:
		var f: Dictionary = found[k]
		print("MIRROR %s VAR %s | load %d, +1 %d, +%d %d | tick %d %s | host %s | loaded %s" % [name, k, f.n["0"], f.n["1"],
			steps, f.n["2"], f.tick, f.at, f.host, f.load])
	print("MIRROR %s END checkpoints=%d parted=%d vars=%d end=%d ms=%d" % [name, checks, parted, ks.size(), s.tick,
		Time.get_ticks_msec() - ms])

func _note(d: Dictionary, stage: String, tick: int) -> void:
	for k in d:
		if not found.has(k):
			found[k] = {"n": {"0": 0, "1": 0, "2": 0}, "at": d[k].at, "host": d[k].host, "load": d[k].load, "tick": tick}
		found[k].n[stage] += 1

## One check: load, walk, orders, step, walk, more steps, walk. True = the two never parted.
func _checkpoint(s, name: String, stream: Dictionary, steps: int, out: String, no: int) -> bool:
	var text := SaveSystem.to_json(s, 1)
	var statics0 := Walk.statics()
	var l = _load(text)
	if l == null:
		print("MIRROR %s tick=%d FAIL does not load" % [name, s.tick])
		return false
	Walk.seat(l)
	var t: int = s.tick
	_note(Walk.diff(s, l), "0", t)
	var good := true
	if _hash(s) != _hash(l):
		print("MIRROR %s PARTED tick=%d at the load, before any order: %s" % [name, t, _first(s, l)])
		good = false
	var turn: Array = JSON.parse_string(JSON.stringify(_battery(s, no)))
	var hashes: Array = []
	for c in turn:
		for q in [s, l]:
			q.enqueue_net(c.duplicate(true))
			q.apply_due()
		var h := _hash(s)
		hashes.append(h)
		if good and h != _hash(l):
			good = false
			print("MIRROR %s PARTED tick=%d by the order %s: %s" % [name, t, JSON.stringify(c).left(300), _first(s, l)])
	for i in steps:
		for c in stream.get(str(i), []):
			s.enqueue_net(c.duplicate(true))
			l.enqueue_net(c.duplicate(true))
		s.step()
		l.step()
		var h := _hash(s)
		hashes.append(h)
		if good and h != _hash(l):
			good = false
			print("MIRROR %s PARTED tick=%d after %d steps: %s" % [name, t, i + 1, _first(s, l)])
		if i == 0:
			_note(Walk.diff(s, l), "1", t)
	_note(Walk.diff(s, l), "2", t)
	if good:
		var d := _first(s, l)
		if d != "":
			good = false
			print("MIRROR %s PARTED tick=%d after %d steps, hash equal: %s" % [name, t, steps, d])
	if out != "":
		var f := FileAccess.open("%s/%s_%d.json" % [out, name, t], FileAccess.WRITE)
		f.store_string(JSON.stringify({"world": name, "tick": t, "save": text, "turn": turn, "stream": stream, "steps": steps,
			"hashes": hashes, "statics0": statics0, "statics1": Walk.statics()}))
		f.close()
	return good

## The first places the two saves differ.
static func _first(h, l) -> String:
	var a = JSON.parse_string(JSON.stringify(h.to_dict(), "", true))
	var b = JSON.parse_string(JSON.stringify(l.to_dict(), "", true))
	var w = Walk.new()
	w._value(a, b, "", "")
	var bits: PackedStringArray = []
	for k in w.rows:
		bits.append("%s %s / %s" % [w.rows[k].at, w.rows[k].host, w.rows[k].load])
		if bits.size() >= 6:
			break
	return "; ".join(bits)

# --- the other process --------------------------------------------------------------------------------------

func _join(file: String) -> void:
	var d: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(file))
	var name := "%s_%d" % [d.world, int(d.tick)]
	var l = _load(String(d.save))
	if l == null:
		print("MIRRORX %s FAIL does not load" % name)
		return
	Walk.seat(l)
	_statics(name, "load", d.statics0)
	var at := 0
	var why := ""
	for c in d.turn:
		l.enqueue_net(c.duplicate(true))
		l.apply_due()
		if why == "" and _hash(l) != int(d.hashes[at]):
			why = "by the order " + JSON.stringify(c).left(300)
		at += 1
	for i in int(d.steps):
		for c in d.stream.get(str(i), []):
			l.enqueue_net(c.duplicate(true))
		l.step()
		if why == "" and _hash(l) != int(d.hashes[at]):
			why = "after %d steps" % (i + 1)
		at += 1
	_statics(name, "end", d.statics1)
	print("MIRRORX %s %s" % [name, "ok" if why == "" else "PARTED " + why])

func _statics(name: String, stage: String, want: Dictionary) -> void:
	var mine := Walk.statics()
	for k in mine:
		if want.has(k) and (int(want[k][0]) != int(mine[k][0]) or String(want[k][1]) != String(mine[k][1])):
			print("MIRRORX STATIC %s %s %s | host %s | loaded %s" % [stage, k, name, want[k][1], mine[k][1]])

# --- worlds -------------------------------------------------------------------------------------------------

## [sim, [[tick, command], ...]]
func _build(name: String) -> Array:
	var path := "res://tools/fixtures/%s.json" % name
	if FileAccess.file_exists(path):
		var fx: Dictionary = Replay.load_fixture(path)
		var start := String(fx.get("start", "survival"))
		var s
		if start == "cit_town":
			s = Replay.cit_town_start(int(fx["seed"]))
		else:
			s = Sim.new()
			s.new_game(int(fx["seed"]))
			if start == "town":
				Sandbox.setup_new(s, "town", true)
		return [s, fx["cmds"]]
	var k := Checks.new()
	var s = null
	match name:
		"dev", "dev_duo":
			s = _families_game(4242)
			DevCity.setup_new(s)
			if name == "dev_duo":
				_friend(s)
		"families", "families_duo":
			s = _families_game(4242)
			s.colony.tech.unlock_all(true)
			for r in [Defs.Res.FOOD, Defs.Res.LOGS, Defs.Res.STONE]:
				s.colony.deposit_goods(r, 400)
			if name == "families_duo":
				_friend(s)
		"charter":
			s = _families_game(4242)
			Sandbox.setup_new(s, Sandbox.START_TOWN, false)
			s.colony.tech.unlock_all(true)
		"small":
			s = _load(load("res://tests/test_first_turn.gd").new()._small(k))
		"live":                       # what a new world is today: families, live weather, the real sun, a friend
			Sim.sun_new_worlds = true
			Sim.weather_new_worlds = true
			s = _families_game(77)
			Sim.sun_new_worlds = false
			Sim.weather_new_worlds = false
			s.colony.tech.unlock_all(true)
			_friend(s)
		"host":                       # a civ's army at the town
			s = load("res://tests/test_civ_war.gd")._here(k)[0]
			s._raids_rebuild()
		"siege":                      # a player's army at a civ's town
			var tt = load("res://tests/test_town_fight.gd")
			var w: Array = tt._siege(k)
			s = w[0]
			tt._troops(s, 48, w[3], w[4])
			s._raids_rebuild()
		"air":
			var ta = load("res://tests/test_air.gd")
			var d: Array = ta.air_arena()
			s = d[0]
			for cls in ["fighter", "bomber"]:
				var p: Array = ta.one_plane(k, d, cls)
				if not p.is_empty():
					ta.fly(s, p[3], "patrol", d[2].x + 40, d[2].y - 20)
			_friend(s)
		"deals":
			var td = load("res://tests/test_deals.gd")
			s = td._stocked(k, 11)
			td._offer(s)
	for b in k.bad:
		print("MIRROR %s note: %s" % [name, b])
	return [s, []]

static func _families_game(sd: int):
	Sim.citizens_new_worlds = true
	var s = Sim.new()
	s.new_game(sd)
	Sim.citizens_new_worlds = false
	return s

static func _friend(s) -> void:
	if s.add_player("Friend", "Folk", 1) == null:
		var h: Vector2i = s.players[0].colony.home
		s.add_player("Friend", "Folk", 1, s.find_landing(posmod(h.x + 300, Defs.WORLD_W), h.y))

# --- orders -------------------------------------------------------------------------------------------------

## A turn full of orders, as somebody who presses everything would give them: every kind of order the game has, with
## things of this world in the fields. Drawn from the world's tick, so the same every run. Many are refused; a
## refusal reads the world too. Every check gives another third of them.
static func _battery(s, no: int) -> Array:
	var g := RandomNumberGenerator.new()
	g.seed = s.tick * 31 + no
	var out: Array = []
	for pid in s.players.size():
		var p = s.players[pid]
		if not p.present or p.colony == null:
			continue
		var all := _orders_of(s, p.colony, pid, g)
		for i in all.size():
			if (i + no) % 3 == 0 or all[i][0] >= 1:
				if all[i][0] == 2 and no % 4 != 0:   # once in a while only: it changes the world for good
					continue
				var c: Dictionary = all[i][1]
				c["tick"] = 0
				if c.type != "cheat":
					c["by"] = pid
				out.append(c)
	return out

static func _pick(g: RandomNumberGenerator, a, none = 0):
	return none if a.is_empty() else a[g.randi() % a.size()]

## [[how often: 0 every third check, 1 every check, 2 seldom, command], ...]
static func _orders_of(s, c, pid: int, g: RandomNumberGenerator) -> Array:
	var h: Vector2i = c.home
	var near := func(r: int) -> Vector2i:
		return Vector2i(posmod(h.x + g.randi_range(-r, r), Defs.WORLD_W), clampi(h.y + g.randi_range(-r, r), 3, Defs.WORLD_H - 4))
	var bids: Array = []
	for b in c.buildings:
		bids.append(int(b.id))
	var aids: Array = []
	for a in c.agents:
		aids.append(int(a.id))
	var some := func(n: int) -> Array:
		var o: Array = []
		for i in n:
			o.append(_pick(g, aids))
		return o
	var sq: Array = []
	var fac := Player.faction_of(pid)
	for q in s.army.squads.n:
		if s.army.squads.is_live(q) and s.army.squads.faction[q] == fac:
			sq.append(q)
	var kinds: Array = Defs.BUILDINGS_S3.keys() + ["shelter", "storage", "woodcutter", "forager", "farm", "house", "barracks", "arms_market"]
	var nodes: Array = []
	for n in Tech.NODES:
		nodes.append(n.id)
	var goods := ["logs", "stone", "food", "planks", "bread", "tools"]
	var other: int = 1 - pid if s.players.size() > 1 else 1
	var o: Array = []
	var a: Vector2i = near.call(12)
	var b: Vector2i = near.call(12)
	o.append([1, Commands.move(0, g.randi_range(-1, 1), g.randi_range(-1, 1), "run")])
	for i in 4:                                # places that hold: asked, as the build menu does
		var kd: String = _pick(g, kinds)
		for off: Vector2i in Colony._rings(14):
			if absi(off.x) + absi(off.y) > 5 and c.placement_error(kd, c.home.x + off.x, c.home.y + off.y) == "":
				o.append([1, Commands.place(0, kd, posmod(c.home.x + off.x, Defs.WORLD_W), c.home.y + off.y)])
				break
	a = near.call(60)
	o.append([0, Commands.place(0, _pick(g, kinds), a.x, a.y)])
	for i in 3:
		o.append([1, Commands.set_workers(0, _pick(g, bids), g.randi_range(0, 3))])
	o.append([0, Commands.upgrade(0, _pick(g, bids), 1)])
	o.append([1, Commands.upgrade(0, _pick(g, bids), 1)])
	o.append([0, Commands.upgrade_cancel(0, _pick(g, bids))])
	o.append([0, Commands.cancel(0, _pick(g, bids))])
	o.append([0, Commands.deconstruct(0, _pick(g, bids))])
	a = near.call(6)
	o.append([0, Commands.gather(0, a.x, a.y)])
	o.append([0, Commands.attack(0, true)])
	o.append([0, Commands.research_set(0, _pick(g, nodes))])
	o.append([0, Commands.research_queue(0, _pick(g, nodes))])
	o.append([0, Commands.set_target(0, _pick(g, bids), 30)])
	o.append([0, Commands.set_restock(0, _pick(g, bids), 10)])
	o.append([0, Commands.set_priority(0, _pick(g, bids), g.randi_range(0, 2))])
	o.append([0, Commands.auto_assign(0, g.randi() % 2 == 0)])
	for i in 2:
		a = near.call(20)
		o.append([1, Commands.road(0, a.x, a.y, a.x + 6, a.y)])
	a = near.call(40)
	o.append([1, Commands.bridge(0, a.x, a.y, a.x + g.randi_range(2, 8), a.y, "bridge_wood")])
	o.append([0, Commands.road_remove(0, h.x - 6, h.y - 6, h.x + 6, h.y - 6)])
	o.append([0, Commands.waypoint_add(0, a.x, a.y, "here", 1)])
	a = near.call(25)
	b = near.call(25)
	o.append([1, Commands.order(0, "target", some.call(3), a.x, a.y)])
	o.append([1, Orders.cmd_area(0, _pick(g, ["clear", "gather", "dig"]), a.x, a.y, b.x, b.y, some.call(3))])
	o.append([0, Orders.cmd_area(0, "clear", h.x - 60, h.y - 60, h.x + 60, h.y + 20, some.call(4))])
	o.append([0, Commands.order(0, "free", some.call(3))])
	# soldiers, planes, ships
	for op in ["move", "hold", "patrol", "guard", "engage", "retreat", "scout", "stop"]:
		if not sq.is_empty():
			a = near.call(40)
			o.append([0, Commands.army_order(0, [_pick(g, sq)], op, a.x, a.y, g.randi() % 3 == 0)])
	if not sq.is_empty():
		var qx: int = _pick(g, sq)
		o.append([1, Commands.army_order(0, [qx], "move", a.x, a.y)])
		o.append([0, CA.squad_set(0, qx, "stance", g.randi_range(0, 2))])
		o.append([0, CA.squad_set(0, qx, "formation", g.randi_range(0, 3))])
		o.append([0, CA.air_order(0, qx, _pick(g, CA.AIR_OPS), a.x, a.y)])
		o.append([0, Commands.return_to_base(0, qx)])
		o.append([0, Commands.ship_board(0, qx)])
		o.append([0, Commands.discharge(0, [], qx)] if no_many(sq) else [0, Commands.discharge(0, [_pick(g, aids)])])
		var mem: Array = Array(s.army.squads.members[qx])
		o.append([0, Commands.garrison(0, a.x, a.y, mem)])
		o.append([0, Commands.ungarrison(0, mem)])
		o.append([0, CA.army_focus(0, [[a.x, a.y]])])
	for i in 2:
		o.append([1, Commands.recruit(0, _pick(g, bids), _pick(g, ["militia", "guard", "archer", "fighter"]), 1)])
	o.append([0, Commands.retrain(0, some.call(2), "guard")])
	a = near.call(18)
	o.append([0, Commands.wall(0, a.x, a.y, a.x + 5, a.y, g.randi_range(0, 2))])
	o.append([0, Commands.wall_remove(0, a.x, a.y, a.x + 2, a.y)])
	o.append([0, Commands.gate_lock(0, a.x, a.y, true)])
	o.append([0, Commands.trap(0, b.x, b.y, b.x + 2, b.y)])
	o.append([0, Commands.trap_remove(0, b.x, b.y)])
	o.append([0, Commands.mine(0, a.x + 1, a.y + 1)])
	o.append([0, Commands.wall_upgrade(0, a.x, a.y, 1)])
	o.append([1, Commands.arms_request(0, "post", {"item": g.randi_range(0, 4), "count": 2, "due_day": s.day + 5, "max_price": 0, "auto": true})])
	o.append([0, Commands.arms_order(0, "add", {"shop": _pick(g, bids), "item": g.randi_range(0, 4), "n": 1})])
	o.append([0, Commands.arms_offer(0, g.randi_range(1, 6), "accept")])
	# neighbours
	var route := ""
	if s.players.size() > 1 and other < s.players.size() and s.players[other].colony != null:
		route = load("res://tests/test_letters.gd")._route_for(s, pid, other)
	for m in 4:
		o.append([0, Commands.letter(0, other, "hello", "logs", 2, route, m)])
	o.append([0, Commands.deal_offer(0, other, "logs", 3, "stone", 2, 0, 0, route)])
	o.append([0, Commands.deal_accept(0, g.randi_range(1, 5), route)])
	o.append([0, Commands.deal_decline(0, g.randi_range(1, 5))])
	o.append([0, Commands.pact(0, other, _pick(g, ["offer", "accept", "break"]), _pick(g, ["peace", "ally"]))])
	if s.civs != null:
		var cv: Array = s.civs.civ_ids()
		o.append([0, Commands.diplo_offer(0, _pick(g, cv), [[0, 0, 0]], 5)])
		o.append([0, Commands.diplo_accept(0, g.randi_range(1, 5))])
		o.append([0, Commands.diplo_break(0, g.randi_range(1, 5))])
		o.append([2, Commands.diplo_war(0, _pick(g, cv))])
	o.append([0, Commands.line(0, g.randi_range(1, 3), g.randi_range(1, 4), g.randi_range(0, 2), [0])])
	o.append([0, Commands.line_del(0, g.randi_range(1, 4))])
	o.append([0, Commands.board(0, g.randi_range(1, 3), g.randi_range(1, 4))])
	o.append([0, Commands.goal_op(0, "drop")])
	# families and the government
	for e: Dictionary in [{"type": "cit_crew", "slots": g.randi_range(0, 6), "pay": 300}, {"type": "cit_law", "name": "levy", "value": 700},
			{"type": "cit_staff", "id": _pick(g, bids), "n": g.randi_range(0, 3)}, {"type": "cit_post", "aid": _pick(g, aids), "bid": _pick(g, bids)},
			{"type": "cit_store", "op": "list", "id": _pick(g, bids), "on": true}, {"type": "cit_petition", "hid": 1, "answer": "grant"},
			{"type": "econ_set_tax", "which": "income", "cls": -1, "bp": 100 * g.randi_range(5, 20)}, {"type": "econ_set_rate", "bp": 425},
			{"type": "econ_set_subsidy", "good": _pick(g, goods), "bp": 250}, {"type": "econ_set_reserve", "good": _pick(g, goods), "n": 30},
			{"type": "econ_set_min_wage", "n": 500}, {"type": "econ_set_pub_wage", "cls": 1, "n": 22100}, {"type": "econ_set_benefit", "n": 5300},
			{"type": "econ_set_jobs", "bldg": _pick(g, bids), "n": 2}, {"type": "econ_privatize", "bldg": _pick(g, bids)},
			{"type": "econ_nationalize", "fid": g.randi_range(1, 12)}, {"type": "econ_buy_shares", "fid": g.randi_range(1, 12), "n": 100},
			{"type": "econ_sell_shares", "fid": g.randi_range(1, 12), "n": 100}, {"type": "econ_hire_official", "role": "works", "cand": 0},
			{"type": "econ_fire_official", "role": "finance"}, {"type": "econ_investigate", "role": "governor"},
			{"type": "econ_gov_borrow", "n": 10000000}, {"type": "econ_gov_repay", "n": 1000000}, {"type": "econ_set_directive",
			"fid": g.randi_range(1, 12), "d": {"kind": "expand", "arg": 0}}, {"type": "econ_auto_award", "on": g.randi() % 2 == 0, "mode": "best_value"},
			{"type": "econ_zone_paint", "x": b.x, "y": b.y, "x2": b.x + 5, "y2": b.y + 5, "z": g.randi_range(0, 3)},
			{"type": "econ_district_paint", "x": b.x, "y": b.y, "x2": b.x + 5, "y2": b.y + 5, "on": true},
			{"type": "econ_award", "cid": g.randi_range(1, 9), "fid": g.randi_range(1, 12)}, {"type": "econ_freight_cover", "on": true}]:
		o.append([0, e])
	o.append([2, {"type": "econ_charter"}])
	if pid == 0:
		for ch: Array in [["give", ["logs", 40]], ["storm", []], ["start_fire", []], ["spawn", ["deer", 2]], ["time", ["night"]]]:
			o.append([2, Commands.cheat(0, ch[0], ch[1])])
	return o

static func no_many(sq: Array) -> bool:
	return sq.size() > 3
