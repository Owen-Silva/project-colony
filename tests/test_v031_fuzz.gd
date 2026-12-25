extends RefCounted
## Lane orders-hard S1 (v0.3.1): every order type once, with each of its fields replaced by a value that does not belong
## there. A joined client writes its own JSON, so this is what a broken or a bad one can send. No handler may stop half
## way (the runner counts script errors) and two machines must hold the same world afterwards.
## A new order type needs a row in CmdCheck.FIELDS and a good one in _good() below: the first test says which is missing.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Commands = preload("res://sim/commands.gd")
const CmdCheck = preload("res://sim/cmd_check.gd")
const CE = preload("res://sim/econ/commands_econ.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const Sandbox = preload("res://sim/sandbox.gd")
const CA = preload("res://sim/colony_army.gd")
const Lockstep = preload("res://net/lockstep.gd")
const TestLockstep = preload("res://tests/test_lockstep.gd")
const FirstTurn = preload("res://tests/test_first_turn.gd")

const GONE := "(the field is missing)"
const CIT_FILES := ["res://sim/citizens/citizens.gd", "res://sim/citizens/gov.gd"]

static func _bad_values() -> Array:
	return ["", [], {}, -1, 1 << 62, 1e308, null, 1.5, [[]], "x".repeat(9000), GONE]

## Every order type a player or the host's menu can send.
static func _types() -> Array:
	var out: Array = []
	for ty: String in Commands.SCOPE:
		if Commands.SCOPE[ty] != Commands.SYS:
			out.append(ty)
	out.append_array(CE.TYPES)
	var re := RegEx.create_from_string("t == \"(cit_[a-z_]+)\"")   # the citizens' orders have no list: read where they are taken
	for f in CIT_FILES:
		for m in re.search_all(FileAccess.get_file_as_string(f)):
			if not out.has(m.get_string(1)):
				out.append(m.get_string(1))
	return out

## Good orders of every type at tile (x, y): together they hold every field the type reads.
## `at`: ids that are real in this world {bid, aid, sq, unit, bar}.
static func _good(x: int, y: int, at: Dictionary) -> Array:
	var bid: int = at.get("bid", 1)
	var aid: int = at.get("aid", 1)
	var sq: int = at.get("sq", 0)
	var unit: int = at.get("unit", 0)
	var box := {"x": x + 11, "y": y + 6, "x2": x + 14, "y2": y + 6}
	var pts := [[x, y], [x + 4, y + 1]]
	var c: Array = [
		{"type": "move", "dx": 1, "dy": 0, "gait": "run"}, {"type": "pause", "on": false}, {"type": "speed", "value": 1},
		{"type": "difficulty", "value": 1}, {"type": "pvp", "on": true},
		{"type": "army_spawn", "kind": "militia", "faction": 1, "x": x + 6, "y": y, "n": 2, "squad": -2},
		{"type": "cheat", "name": "give", "args": ["logs", 50], "pid": 0},
		{"type": "place", "kind": "shelter", "x": x + 8, "y": y + 8, "lv": 0},
		{"type": "upgrade", "id": bid, "to": 1}, {"type": "upgrade_cancel", "id": bid}, {"type": "cancel", "id": bid},
		{"type": "workers", "id": bid, "n": 1}, {"type": "set_target", "id": bid, "n": 40},
		{"type": "set_restock", "id": bid, "n": 5}, {"type": "set_priority", "id": bid, "value": 2},
		{"type": "auto_assign", "on": true}, {"type": "gather", "x": x + 1, "y": y + 1, "dig": 1},
		{"type": "attack", "on": true, "id": 1},
		{"type": "pack_deposit", "storage_id": bid, "res": "logs", "n": 1},
		{"type": "pack_withdraw", "storage_id": bid, "res": "logs", "n": 1},
		{"type": "research_set", "node": "masonry"}, {"type": "research_queue", "node": "masonry", "op": "add"},
		{"type": "goal", "op": "pick", "goal": "g1"}, {"type": "goal", "op": "clear", "goal": ""},
		{"type": "gate_lock", "x": x + 11, "y": y + 9, "on": true},
		{"type": "bridge", "x": x + 20, "y": y, "x2": x + 27, "y2": y, "kind": "bridge_wood"},
		{"type": "bridge_upgrade", "id": bid, "to": "bridge_stone"},
		{"type": "line", "a": 1, "b": 2, "v": 2, "res": [0, 1], "dir": 2, "pts": pts, "n": 1, "op": 0},
		{"type": "line_del", "line": 1}, {"type": "vessel", "line": 1}, {"type": "vessel_del", "line": 1}, {"type": "board", "port": 1, "to": 2},
		{"type": "waypoint", "op": "add", "x": x + 4, "y": y + 4, "name": "here", "color": 1, "hidden": false},
		{"type": "waypoint", "op": "edit", "id": 1, "x": x + 5, "y": y + 4, "name": "there", "color": 2},
		{"type": "waypoint", "op": "hide", "id": 1, "on": true}, {"type": "waypoint", "op": "ko_auto", "on": true},
		{"type": "waypoint", "op": "delete", "id": 1},
		{"type": "order", "op": "target", "ids": [aid], "x": x + 5, "y": y + 5, "x2": x + 5, "y2": y + 5},
		{"type": "order", "op": "area", "ids": [aid], "x": x - 6, "y": y - 6, "x2": x + 6, "y2": y + 6, "kind": "chop", "open": 1, "prio": 1},
		{"type": "order", "op": "prio", "ids": [], "area": 1, "v": 2}, {"type": "order", "op": "stop", "ids": [aid]},
		{"type": "letter", "to": 1, "text": "hello", "res": "logs", "n": 1, "route": "0123", "mode": 1, "pts": pts},
		{"type": "letter_read", "ids": [1]},
		{"type": "deal", "op": "offer", "to": 1, "give": "logs", "gn": 1, "want": "stone", "wn": 1, "gmap": 0, "wmap": 0, "route": "0123"},
		{"type": "deal", "op": "accept", "id": 1, "route": "0123", "mode": 1, "pts": pts}, {"type": "deal", "op": "decline", "id": 1},
		{"type": "diplo", "op": "offer", "civ": 0, "terms": [{"k": "peace", "s": 0, "n": 0}], "days": 3, "renew": 0},
		{"type": "diplo", "op": "accept", "id": 1}, {"type": "diplo", "op": "break", "id": 1, "term": 0},
		{"type": "pact", "to": 1, "op": "offer", "kind": "peace"},
		{"type": "trade", "op": "policy", "res": 1, "keep": 10, "sell": true, "buy": false},
		{"type": "trade", "op": "route", "civ": 0, "mode": 1, "port": 1, "pts": pts, "force": false}, {"type": "trade", "op": "reset"},
		{"type": "trade", "op": "send", "civ": 0, "force": true}, {"type": "set_immigration_policy", "policy": "limited"},
		{"type": "garrison", "x": x + 3, "y": y + 3, "ids": [unit]}, {"type": "ungarrison", "ids": [unit]},
		{"type": "arms_order", "op": "make", "item": 1, "n": 1}, {"type": "arms_order", "op": "stock", "item": 1, "keep": 2},
		{"type": "arms_order", "op": "move", "row": 0, "to": 1}, {"type": "arms_order", "op": "cancel", "row": 0},
		{"type": "arms_request", "op": "post", "item": 1, "count": 2, "due_day": 9, "max_price": 0, "auto": true},
		{"type": "arms_request", "op": "pick", "id": 1, "row": 0}, {"type": "arms_request", "op": "auto", "id": 1, "on": true},
		{"type": "arms_request", "op": "cancel", "id": 1},
		{"type": "arms_offer", "id": 77, "op": "decline"}, {"type": "arms_deal", "op": "cancel", "id": 1},
		{"type": "recruit", "barracks": at.get("bar", 1), "cls": "militia", "n": 1},
		{"type": "retrain", "ids": [unit], "cls": "archer"},
		{"type": "army_order", "squads": [sq], "op": "move", "x": x + 9, "y": y, "x2": -1, "y2": -1, "target": -1, "q": false, "arg": 0},
		{"type": "army_order", "squads": [sq], "op": "patrol", "x": x + 9, "y": y + 3, "q": true},
		{"type": "army_order", "squads": [sq], "op": "attack", "target": unit}, {"type": "army_focus", "points": [[x, y]]},
		{"type": "squad_set", "sq": sq, "key": "formation", "value": 1}, {"type": "squad_set", "sq": sq, "key": "stance", "value": 1},
		{"type": "squad_set", "sq": sq, "key": "rally", "value": [x, y]}, {"type": "squad_set", "sq": sq, "key": "loadout", "value": ["militia"]},
		{"type": "ship_order", "sq": sq, "pts": pts}, {"type": "unload_at", "sq": sq, "x": x, "y": y, "pts": pts},
		{"type": "ship_board", "sq": sq}, {"type": "return_to_base", "sq": sq, "pts": pts},
		{"type": "air_order", "sq": sq, "op": "go", "x": x, "y": y},
		{"type": "wall_upgrade", "x": x + 11, "y": y + 9, "to": 1}, {"type": "wall_upgrade_cancel", "x": x + 11, "y": y + 9},
		{"type": "mine", "x": x + 13, "y": y + 13},
		{"type": "cit_law", "name": "levy", "value": 700}, {"type": "cit_law", "name": "shelter_grant", "value": 1},
		{"type": "cit_law", "name": "rations", "value": 1}, {"type": "cit_law", "name": "night_work", "value": true},
		{"type": "cit_crew", "slots": 3, "pay": 3}, {"type": "cit_zone", "zone": "homes", "x0": x, "y0": y, "x1": x + 3, "y1": y + 3},
		{"type": "cit_petition", "hid": 1, "answer": "grant"},
		{"type": "cit_bounty", "op": "post", "res": "logs", "units": 10, "reward": 5}, {"type": "cit_bounty", "op": "cancel", "id": 1},
		{"type": "cit_staff", "id": bid, "n": 1}, {"type": "cit_post", "aid": aid, "bid": bid, "any": false},
		{"type": "cit_post", "aid": aid, "bid": 0, "any": true}, {"type": "cit_store", "id": bid, "on": true},
		CE.charter(0), CE.set_tax(0, String(DE.TAX_WHICH[0]), -1, 100), CE.set_rate(0, 500), CE.set_rate_auto(0, true),
		CE.set_benefit(0, 10), CE.set_min_wage(0, 10), CE.set_pub_wage(0, 1, 10), CE.set_jobs(0, bid, 1),
		CE.zone_paint(0, x, y, x + 3, y + 3, 1), CE.approve_project(0, 1, true),
		{"type": "econ_district_paint", "x": x, "y": y, "x2": x + 3, "y2": y + 3, "on": true},
		CE.post_contract(0, {"kind": "supply", "budget": 50000, "good": "planks", "qty": 10, "days": 3}),
		CE.post_contract(0, {"kind": "build", "budget": 50000, "bkind": String(DE.SECTORS[0].kind), "cell": -1, "days": 30}),
		CE.award(0, 1, 1), CE.auto_award(0, true, "lowest"), CE.cancel_contract(0, 1),
		{"type": "econ_privatize", "bldg": bid, "fid": 1}, {"type": "econ_nationalize", "fid": 1},
		CE.set_state_firm(0, 1, "pay", 10000), CE.buy_shares(0, 1, 10), CE.sell_shares(0, 1, 10),
		CE.set_directive(0, 1, {"kind": "jobs", "arg": 5}), CE.set_reserve(0, "food", 100), CE.set_subsidy(0, "planks", 100),
		CE.hire_official(0, "trade", 0), CE.fire_official(0, "trade"), CE.investigate(0, "trade"),
		CE.set_school(0, "study_grant", 1), CE.hand_back(0, "trade", "rate"), CE.gov_borrow(0, 1000), CE.gov_repay(0, 1000),
		{"type": "econ_set_freight_cap", "n": 100}, {"type": "econ_freight_cover", "on": true},
		{"type": "econ_freight_nationalize", "co": 1}, {"type": "econ_freight_privatize", "line": 1},
		{"type": "discharge", "ids": [unit], "squad": -1}, {"type": "deconstruct", "id": bid},
		{"type": "held_town", "op": "tax", "sid": 5, "v": 1}, {"type": "space_rocket", "pad": bid, "on": true, "kind": 1},
		{"type": "space_load", "pad": bid, "want": {"hero": true, "people": [aid], "squads": [sq], "goods": [[1, 5]]}},
		{"type": "space_unload", "pad": bid}, {"type": "space_unload", "pad": bid, "want": {"goods": [[1, 5]]}}, {"type": "space_launch", "pad": bid, "to": 3, "x": x, "y": y},
		{"type": "space_land", "ship": 1, "x": x, "y": y}, {"type": "space_name", "ship": 1, "name": "Star of the East"},
		{"type": "orbit_go", "ship": 1, "to": 0}, {"type": "orbit_go", "pad": bid, "to": 0},
		{"type": "orbit_task", "ships": [1, 2], "task": 1, "foe": 1, "aim": 0}, {"type": "orbit_drop", "ship": 1, "x": x, "y": y},
		{"type": "orbit_fire", "ship": 1, "x": x, "y": y}, {"type": "orbit_lift", "ship": 1, "x": x, "y": y},
		{"type": "space_route", "ship": 0, "pad": bid, "route": {"a": bid, "b": 0, "out": [[1, 40, 10]], "back": [[2, 5, 0]], "days": 0, "on": 1}}]
	for ty in ["road", "road_remove", "trap", "trap_remove", "wall", "wall_remove"]:
		var d := box.duplicate()
		d["type"] = ty
		if ty == "wall":
			d["kind"] = 0
		c.append(d)
	return c

## Every bad copy of `cmd`: one field at a time, also inside a contract, a directive or a list of terms.
static func _broken(cmd: Dictionary, more: Array = []) -> Array:
	var out: Array = []
	for f in cmd.keys() + more:
		if f == "type" or (f == "tick" and not more.has("tick")):
			continue
		for v in _bad_values():
			var d := cmd.duplicate(true)
			_put(d, f, v)
			out.append(d)
		var deep = cmd.get(f)
		if deep is Array and not (deep as Array).is_empty() and deep[0] is Dictionary:
			deep = deep[0]
		if deep is Dictionary:
			for g in deep:
				for v in _bad_values():
					var d := cmd.duplicate(true)
					_put(d[f] if d[f] is Dictionary else d[f][0], g, v)
					out.append(d)
	return out

static func _put(d: Dictionary, f, v) -> void:
	if v is String and v == GONE:
		d.erase(f)
	else:
		d[f] = v

func test_fuzz_every_order_has_its_fields(t) -> void:
	var have := {}
	for c in _good(100, 100, {}):
		var h: Dictionary = have.get_or_add(String(c.type), {})
		for f in c:
			h[f] = true
	var types := _types()
	t.check(types.size() > 100 and types.has("cit_store") and types.has("move"), "the order types were found: %d" % types.size())
	for ty in types:
		t.check(CmdCheck.FIELDS.has(ty), "CmdCheck.FIELDS has a row for \"%s\"" % ty)
		t.check(have.has(ty), "_good() has an order of type \"%s\"" % ty)
		for f in CmdCheck.fields(ty):
			t.check(have.get(ty, {}).has(f), "_good() has a \"%s\" with the field \"%s\"" % [ty, f])
	for ty in CmdCheck.FIELDS:
		t.check(types.has(ty), "\"%s\" in CmdCheck.FIELDS is an order type" % ty)
		for f in CmdCheck.fields(ty):
			t.check(String(CmdCheck.fields(ty)[f]) in ["N", "I", "X", "F", "W", "T", "A", "L", "P", "D"], "%s.%s has a known kind" % [ty, f])

## Good orders pass as the screen makes them and as JSON brings them; a list, a dictionary, a null or a huge number where
## it does not belong never does.
func test_fuzz_wrong_kinds_are_refused(t) -> void:
	for c in _good(100, 100, {}):
		t.check(CmdCheck.refusal(c) == "", "a good %s passes: %s (%s)" % [c.type, CmdCheck.refusal(c), str(c).left(120)])
		t.check(CmdCheck.refusal(JSON.parse_string(JSON.stringify(c))) == "", "and as JSON: %s" % c.type)
		var row := CmdCheck.fields(c.type)
		for f in row:
			var k: String = row[f]
			var bad: Array = [null, 1e308, 1 << 62, NAN, INF]
			if k != "D":
				bad.append_array([{}, [{}], [null]])
			if k not in ["L", "P", "D"]:
				bad.append([])
			if k not in ["W", "T", "A"]:
				bad.append("x")
			if k in ["W", "T"]:
				bad.append_array([5, true])
			if k in ["W", "T", "A"]:
				bad.append("x".repeat(9000))
			for v in bad:
				var d: Dictionary = c.duplicate(true)
				d[f] = v
				t.check(CmdCheck.refusal(d) != "", "%s with %s = %s is refused" % [c.type, f, str(v).left(20)])
	t.check(CmdCheck.refusal({"type": "move", "tick": []}) != "", "a list for a tick is refused")
	t.check(CmdCheck.refusal({"type": "squad_set", "sq": 0, "key": "rally", "value": [1, []]}) != "", "half a rally point is refused")
	t.check(CmdCheck.refusal({"type": "squad_set", "sq": 0, "key": "rally", "value": [-1, -1]}) == "", "clearing the rally point is not")

## Lane reach-fix: 1.5 for the number of a thing (a line, a building, a squad...) quietly meant thing 1. Every such field
## of every order says the order is broken; the double JSON makes of a whole number still passes.
func test_fuzz_half_a_thing_is_refused(t) -> void:
	var n := 0
	var took: Array = []
	for c in _good(100, 100, {}):
		var row := CmdCheck.fields(c.type)
		for f in row:
			if row[f] not in ["I", "L"]:
				continue
			n += 1
			var d: Dictionary = c.duplicate(true)
			if c.type == "orbit_go" and f != "to":
				d.erase("pad" if f == "ship" else "ship")   # (a ship that is up or a pad, never both: _orbit_ok)
			d[f] = 1.5 if row[f] == "I" else [1, 1.5]
			if CmdCheck.refusal(d) != CmdCheck.T_BROKEN:
				took.append("%s.%s" % [c.type, f])
			d[f] = 1.0 if row[f] == "I" else [1.0, 2.0]
			t.check(CmdCheck.refusal(d) == "", "%s with %s = %s passes" % [c.type, f, d[f]])
	t.check(took.is_empty(), "1.5 is refused as the number of a thing, but not by: %s" % ", ".join(took))
	t.check(n > 60, "every order was asked (%d fields)" % n)
	for ty in ["line_del", "vessel", "vessel_del"]:
		t.check(CmdCheck.refusal({"type": ty, "line": 1.5}) == CmdCheck.T_BROKEN, "%s of line 1.5 is refused" % ty)

## Both sims take the same broken orders, type after type, with a step after each good one.
func _fuzz_world(t, what: String, text: String) -> void:
	var a = FirstTurn._load(text)
	var b = FirstTurn._load(text)
	t.check(a != null and b != null, "%s: the town loads" % what)
	if a == null or b == null:
		return
	var c = a.colony
	var men: Array = CA.soldiers(c) if c.mil != null else []
	var at := {"aid": int(c.agents[0].id) if not c.agents.is_empty() else 1}
	for x in c.buildings:
		if x.done and not at.has("bid") and String(x.kind) != "home":
			at["bid"] = int(x.id)
		if String(x.kind) == "barracks":
			at["bar"] = int(x.id)
	if not men.is_empty():
		at["unit"] = int(men[0])
		at["sq"] = int(a.army.squad[men[0]])
	var n := 0
	var parted := ""
	var spared := 0
	var t0 := Time.get_ticks_msec()
	for good in _good(c.home.x, c.home.y, at):
		for cmd in _broken(good) + [good]:
			# (the sim turns a cheat's `pid` into a number before CmdCheck sees it. The host writes that field itself for
			# a guest's cheat, so only the host's own menu could break it: judged here, not sent.)
			if good.type == "cheat" and not CmdCheck.num(cmd.get("pid", 0)):
				t.check(CmdCheck.refusal(cmd) != "", "a cheat for the player %s is refused" % str(cmd.pid).left(20))
				spared += 1
				continue
			n += 1
			for s in [a, b]:
				var d: Dictionary = cmd.duplicate(true)
				d["tick"] = s.tick
				s.enqueue(d)
				s.apply_due()
		for s in [a, b]:
			if s.paused:
				s.enqueue(Commands.set_paused(s.tick, false))
			s.step()
		if Lockstep.state_hash(a) != Lockstep.state_hash(b):
			parted = String(good.type)
			break
	t.check(spared > 0 and spared < 10, "%s: %d cheats were only judged" % [what, spared])
	t.check(parted == "", "%s: both worlds are the same after the broken orders (parted at \"%s\")" % [what, parted])
	t.check(a.tick == b.tick and a.tick > 0, "%s: both went on" % what)
	for i in 60:
		a.step()
		b.step()
	t.check(Lockstep.state_hash(a) == Lockstep.state_hash(b), "%s: and 60 steps later" % what)
	print("  [fuzz] %s: %d orders on two worlds in %d ms, unit %s" % [what, n, Time.get_ticks_msec() - t0, str(at)])

func test_fuzz_orders_in_an_army_town(t) -> void:
	_fuzz_world(t, "army town", FirstTurn.new()._small(t))

func test_fuzz_orders_in_a_charter_town(t) -> void:
	_fuzz_world(t, "charter town", FirstTurn._families(Sandbox.START_TOWN))

## A guest writes them on the wire itself (raw JSON, any tick), 8 a turn, as many as the host takes from one player.
func test_fuzz_orders_from_a_guest(t) -> void:
	var L = TestLockstep.Loop.new(4242)
	L.run(20)
	L.join()
	L.run(40)
	var dropped := [0]
	L.host.letter_dropped.connect(func(_p, _w): dropped[0] += 1)
	var h: Vector2i = L.host.sim.players[1].colony.home
	var all: Array = [{}, {"type": null}, {"type": []}, {"type": 5}, {"type": "no such order"}, {"type": "cit_no"}, {"type": "econ_no"},
		{"type": "player_join", "pid": []}, 7, null, "move", []]
	for good in _good(h.x, h.y, {}):
		all.append_array(_broken(good, ["tick", "by"]))
		all.append(good)
	var i := 0
	while i < all.size() and L.desyncs.is_empty():
		L.to_host.append(JSON.stringify({"t": "in", "u": L.host.turn + 3, "c": all.slice(i, i + 8)}))
		i += 8
		L.run(1)
	L.run(40)
	t.check(L.desyncs.is_empty() and L.reloads == 0, "no desync: %s" % str(L.desyncs).left(300))
	t.check(dropped[0] > all.size() / 3, "the host refused the broken ones: %d of %d" % [dropped[0], all.size()])
	var guard := 0
	while L.cl.turn < L.host.turn and guard < 50:
		L.pump()
		if L.cl.ready():
			L.cl.run_next()
		guard += 1
	t.check(L.cl.turn == L.host.turn and Lockstep.state_hash(L.cl.sim) == Lockstep.state_hash(L.host.sim),
		"the same world on turn %d / %d" % [L.cl.turn, L.host.turn])
	print("  [fuzz] a guest sent %d orders, %d refused by the host" % [all.size(), dropped[0]])
	L.dispose()
