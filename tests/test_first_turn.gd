extends RefCounted
## Lane first-turn: the first turn after a load. Orders run BEFORE the colonies step, and a colony's clock
## (Colony.tick), the army's (Army.now) and the per-tick memos are not saved, so an order on the very first turn could
## read one thing on a machine that went on playing and another on one that had just loaded the world (a join, a
## resync). Every case here: the host plays on from a saved town, a second machine loads the host's save, both get
## the same orders on the next turn; the whole world and the lockstep hash must be equal right after the orders,
## one step later and 40 steps later.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Colony = preload("res://sim/colony.gd")
const Commands = preload("res://sim/commands.gd")
const Orders = preload("res://sim/orders.gd")
const Sandbox = preload("res://sim/sandbox.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")
const CA = preload("res://sim/colony_army.gd")
const B = preload("res://sim/army/barracks.gd")
const Market = preload("res://sim/army/arms_market.gd")
const Arms = preload("res://sim/army/arms.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const CourierRoute = preload("res://sim/courier_route.gd")
const Lockstep = preload("res://net/lockstep.gd")
const TestLockstep = preload("res://tests/test_lockstep.gd")
const TB = preload("res://tests/test_bridges.gd")
const T = Defs.Terrain

const PLAYED := 7            # ticks the host plays before the save
const LATER := 40

# --- comparing two worlds -----------------------------------------------------------------------------------

static func _load(text: String):
	var s = Sim.new()
	var err: String = SaveSystem.from_json(text, s)
	return s if err == "" else null

## The first place two parsed saves differ ("" = nowhere).
static func _diff(a, b, at: String = "") -> String:
	if typeof(a) != typeof(b):
		return "%s: %s / %s" % [at, str(a).left(60), str(b).left(60)]
	if a is Dictionary:
		for k in a:
			if not b.has(k):
				return "%s.%s: only on the host" % [at, k]
			var d := _diff(a[k], b[k], "%s.%s" % [at, k])
			if d != "":
				return d
		for k in b:
			if not a.has(k):
				return "%s.%s: only on the loaded one" % [at, k]
		return ""
	if a is Array:
		if a.size() != b.size():
			return "%s: %d / %d entries" % [at, a.size(), b.size()]
		for i in a.size():
			var d := _diff(a[i], b[i], "%s[%d]" % [at, i])
			if d != "":
				return d
		return ""
	return "" if a == b else "%s: host %s, loaded %s" % [at, str(a).left(60), str(b).left(60)]

static func _plain(s):
	return JSON.parse_string(JSON.stringify(s.to_dict(), "", true))

static func _apart(h, l) -> String:
	var d := _diff(_plain(h), _plain(l))
	if d == "" and Lockstep.state_hash(h) != Lockstep.state_hash(l):
		d = "the hash differs, the saves do not"
	return d

## Host = `base` played `played` ticks on; loaded = the host's save; the same orders on both. `orders`: func(sim) ->
## Array of commands (asked of the host only). "" = equal all the way, else where they first parted.
## `must`: the orders have to change the host's world (a refused order proves nothing).
func _case(t, what: String, base: String, orders: Callable, played := PLAYED, must := true) -> bool:
	var h = _load(base)
	t.check(h != null, "%s: the town loads" % what)
	if h == null:
		return false
	for i in played:
		h.step()
	var l = _load(SaveSystem.to_json(h, 1))
	t.check(l != null and _apart(h, l) == "", "%s: equal before the orders: %s" % [what, _apart(h, l)])
	var was = _plain(h)
	var ev0: int = h.events.size()
	var cmds: Array = orders.call(h)
	t.check(not cmds.is_empty(), "%s: there is an order to give" % what)
	for s in [h, l]:
		for c in cmds:
			var cc: Dictionary = c.duplicate(true)
			cc["tick"] = s.tick
			s.enqueue(cc)
		s.apply_due()
	if must:
		t.check(_diff(was, _plain(h)) != "", "%s: the order does something (%s)" % [what, str(h.events.slice(ev0)).left(200)])
	var parted := _apart(h, l)
	if parted != "":
		parted = "right after the orders " + parted
	else:
		for i in LATER:
			h.step()
			l.step()
			if i == 0 or i == LATER - 1:
				parted = _apart(h, l)
				if parted != "":
					parted = "%d steps later %s" % [i + 1, parted]
					break
	t.check(parted == "", "FIRST TURN %s: %s" % [what, parted])
	return parted == ""

# --- the towns ----------------------------------------------------------------------------------------------

static func _rich(c) -> void:
	for i in Defs.RES_COUNT:
		c.stock[i] = 5000

static func _spot(c, kind: String, from := 0) -> Vector2i:
	for off: Vector2i in Colony._rings(20):
		if maxi(absi(off.x), absi(off.y)) < from:
			continue
		if c.placement_error(kind, c.home.x + off.x, c.home.y + off.y) == "":
			return Vector2i(posmod(c.home.x + off.x, Defs.WORLD_W), c.home.y + off.y)
	return Vector2i(-1, -1)

static func _built(c, kind: String) -> int:
	var p := _spot(c, kind, 3)
	if p.x < 0:
		return 0
	var id: int = c.place(kind, p.x, p.y)
	if id > 0:
		c.debug_complete(id)
	return id

static var _town := ""
static var _bar := 0            # its barracks
static var _hut := 0            # its woodcutter
static var _home := Vector2i.ZERO

## Owen's rules of old (no families): the bridge tests' painted ground, 12 more people, a barracks, a woodcutter, five
## soldiers, an arms offer. West: a pond with two islets nobody can walk to. East: a very long river.
func _small(t) -> String:
	if _town != "":
		return _town
	var a: Array = TB.arena()
	var s = a[0]
	var c = a[1]
	_home = a[2]
	var h := _home
	var w = s.world
	for x0: int in [h.x - 38, h.x - 33]:
		TB.paint(w, x0, h.y - 1, x0 + 1, h.y + 1, T.GRASS)
	TB.paint(w, h.x + 22, maxi(2, h.y - 110), h.x + 24, mini(Defs.WORLD_H - 3, h.y + 110), T.WATER)
	c.tech.unlock_all(true)
	_rich(c)
	c.add_colonists(12)
	_bar = _built(c, B.KIND)
	_hut = _built(c, "woodcutter")
	t.check(_bar > 0 and _hut > 0, "the small town has a barracks and a woodcutter")
	_rich(c)
	s.enqueue(Commands.recruit(s.tick, _bar, "militia", 5))
	s.enqueue(Commands.arms_request(s.tick, "post", {"item": Arms.Arms.SPEAR, "count": 2, "due_day": 9, "max_price": 0, "auto": true}))
	for i in 40:
		s.step()
	t.check(c.mil != null and c.mil.count() >= 3, "and soldiers (%s)" % str(s.events.slice(-4)))
	t.check(c.arms_market != null, "and an arms market")
	if c.arms_market != null:
		var mk := PackedInt32Array(Market.M_DEF)
		mk[Market.M_BID] = _hut
		c.arms_market.mk = mk
		var of := PackedInt32Array(Market.O_DEF)
		of[Market.O_ID] = 77
		of[Market.O_BID] = _hut
		of[Market.O_ITEM] = Arms.Arms.SPEAR
		of[Market.O_COUNT] = 1
		of[Market.O_PRICE] = 20
		of[Market.O_READY] = 90000
		of[Market.O_EXPIRES] = 90000
		c.arms_market.of = of
	_town = SaveSystem.to_json(s, 1)
	return _town

static func _squad(s) -> int:
	return int(s.army.squad[CA.soldiers(s.colony)[0]])

# --- one player's orders ------------------------------------------------------------------------------------

func test_first_turn_town_orders(t) -> void:
	var b := _small(t)
	var h := _home
	_case(t, "no order", b, func(_s): return [Commands.move(0, 0, 0)], PLAYED, false)
	_case(t, "place", b, func(s):
		var p := _spot(s.colony, "shelter", 4)
		return [Commands.place(0, "shelter", p.x, p.y)])
	_case(t, "bridge nobody can reach", b, func(_s): return [Commands.bridge(0, h.x - 37, h.y, h.x - 33, h.y, "bridge_wood")])
	_case(t, "bridge", b, func(_s): return [Commands.bridge(0, h.x + 20, h.y, h.x + 27, h.y, "bridge_wood")])
	_case(t, "workers", b, func(s): return [Commands.set_workers(0, _hut, 0 if int(s.colony.building(_hut).workers) > 0 else 1)])
	_case(t, "take down", b, func(_s): return [Commands.deconstruct(0, _hut)])
	_case(t, "road", b, func(_s): return [Commands.road(0, h.x + 11, h.y + 6, h.x + 18, h.y + 6)])
	_case(t, "priority and target", b, func(_s): return [Commands.set_priority(0, _hut, 2), Commands.set_target(0, _hut, 40)])
	_case(t, "hands off jobs", b, func(s): return [Commands.auto_assign(0, not bool(s.colony.auto_assign))])
	_case(t, "waypoint", b, func(_s): return [Commands.waypoint_add(0, h.x + 4, h.y + 4, "here", 1)])

func test_first_turn_people_orders(t) -> void:
	var b := _small(t)
	var h := _home
	var ids := func(s) -> Array:
		var out: Array = []
		for a in s.colony.agents:
			out.append(int(a.id))
		return out
	_case(t, "walk there", b, func(s): return [Commands.order(0, "target", ids.call(s), h.x + 12, h.y + 5)])
	_case(t, "work area", b, func(s): return [Commands.order(0, "area", ids.call(s), h.x - 12, h.y - 12, h.x + 12, h.y + 12)])
	# three big areas the turn before: the listing goes on for some turns, then one more
	var big := func(s) -> Array:
		var out: Array = []
		for i in 3:
			out.append(Orders.cmd_area(0, "clear", h.x - 60 + i * 20, h.y - 60, h.x + i * 20, h.y + 3, ids.call(s).slice(0, 3)))
		return out
	_case(t, "big work areas", b, big)
	var s0 = _load(b)
	for c in big.call(s0):
		c["tick"] = s0.tick
		s0.enqueue(c)
	var b2 := SaveSystem.to_json(s0, 1)
	for n in [1, 2, 3, 8]:
		_case(t, "a work area while others are listed, turn %d" % n, b2, func(s):
			return [Orders.cmd_area(0, "clear", h.x - 50, h.y - 20, h.x + 10, h.y + 40, ids.call(s).slice(3, 6))], n)

func test_first_turn_army_orders(t) -> void:
	var b := _small(t)
	var h := _home
	_case(t, "recruit", b, func(_s): return [Commands.recruit(0, _bar, "militia", 1)])
	_case(t, "discharge one", b, func(s): return [Commands.discharge(0, [int(CA.soldiers(s.colony)[-1])])])
	_case(t, "discharge the squad leader", b, func(s): return [Commands.discharge(0, [int(s.army.squads.leader[_squad(s)])])])
	_case(t, "discharge all", b, func(s): return [Commands.discharge(0, [], _squad(s))])
	for op in ["move", "hold", "patrol", "retreat"]:
		_case(t, "squad %s" % op, b, func(s): return [Commands.army_order(0, [_squad(s)], op, h.x + 12, h.y - 6)], PLAYED, false)
	_case(t, "squad queue", b, func(s): return [Commands.army_order(0, [_squad(s)], "move", h.x + 12, h.y - 6),
		Commands.army_order(0, [_squad(s)], "move", h.x + 14, h.y + 6, true)], PLAYED, false)
	_case(t, "wall", b, func(_s): return [Commands.wall(0, h.x + 11, h.y + 9, h.x + 16, h.y + 9, 0)], PLAYED, false)
	_case(t, "trap", b, func(_s): return [Commands.trap(0, h.x + 11, h.y + 11, h.x + 13, h.y + 11)], PLAYED, false)
	_case(t, "mine", b, func(_s): return [Commands.mine(0, h.x + 13, h.y + 13)], PLAYED, false)

func test_first_turn_arms_market_orders(t) -> void:
	var b := _small(t)
	_case(t, "ask for arms", b, func(_s):
		return [Commands.arms_request(0, "post", {"item": Arms.Arms.SPEAR, "count": 3, "due_day": 12, "max_price": 0, "auto": true})])
	# 2 ticks played: the market's slow tick (colony tick 45) takes back the offers of a public workshop
	_case(t, "turn an arms offer down", b, func(_s): return [Commands.arms_offer(0, 77, "decline")], 2)
	_case(t, "take an arms offer", b, func(_s): return [Commands.arms_offer(0, 77, "accept")], 2)

func test_first_turn_console(t) -> void:
	var b := _small(t)
	for c: Array in [["give", ["logs", 40]], ["time", ["night"]], ["storm", []], ["start_fire", []], ["sandbox", ["on"]],
			["unlockall", []], ["charter", []], ["spawn", ["deer", 2]]]:
		_case(t, "/%s" % c[0], b, func(_s): return [Commands.cheat(0, c[0], c[1])], PLAYED, false)

# --- a town of families -------------------------------------------------------------------------------------

static func _families(start: String) -> String:
	Sim.citizens_new_worlds = true
	var s = Sim.new()
	s.new_game(4242)
	Sim.citizens_new_worlds = false
	if start != "":
		Sandbox.setup_new(s, start, false)
	for i in 30:
		s.step()
	var c = s.colony
	c.tech.unlock_all(true)
	if start == "":
		for r in [Defs.Res.FOOD, Defs.Res.LOGS, Defs.Res.STONE]:
			c.deposit_goods(r, 400)
		for k in ["forager", "woodcutter"]:
			_built(c, k)
		s.enqueue({"type": "cit_crew", "tick": s.tick, "slots": 2, "pay": DC.CREW_PAY_DEFAULT})
	for i in 200:
		s.step()
	return SaveSystem.to_json(s, 1)

## The crew's places are remembered for a tick (host_colony bank_places / pub_staff_jobs): the same orders on 12 turns
## in a row, so one of them follows a step that asked.
func test_first_turn_crew_orders(t) -> void:
	var b := _families("")
	var warm := 0
	for n in range(1, 13):
		var h = _load(b)
		for i in n:
			h.step()
		var ho = h.colony.cit_host
		warm += 1 if int(ho._bank_tick) == int(h.colony.tick) else 0
		var ok := _case(t, "crew places after a new site, turn %d" % n, b, func(s):
			var p := _spot(s.colony, "storage", 4)
			return [Commands.place(0, "storage", p.x, p.y),
				{"type": "cit_crew", "tick": 0, "slots": 3, "pay": DC.CREW_PAY_DEFAULT}], n)
		if not ok:
			break
	print("  [first-turn] crew places were remembered from the last step on %d of 12 turns" % warm)
	_case(t, "crew pay", b, func(_s): return [{"type": "cit_crew", "tick": 0, "slots": 4, "pay": DC.CREW_PAY_DEFAULT + 1}])
	_case(t, "the levy", b, func(_s): return [{"type": "cit_law", "tick": 0, "name": "levy", "value": 700}])
	_case(t, "crew hire", b, func(s):
		for x in s.colony.buildings:
			if String(x.kind) == "forager":
				return [{"type": "cit_staff", "tick": 0, "id": int(x.id), "n": 1}]
		return [])

func test_first_turn_charter_town(t) -> void:
	var b := _families(Sandbox.START_TOWN)
	for n in [1, 2, 3, 4, 5]:
		_case(t, "a public building goes and the crew grows, turn %d" % n, b, func(s):
			for x in s.colony.buildings:
				if int(x.get("own", 0)) == 0 and x.done and int(Defs.bdef(x.kind).get("cap", 0)) > 0:
					return [Commands.deconstruct(0, int(x.id)), {"type": "cit_crew", "tick": 0, "slots": 12, "pay": DC.CREW_PAY_DEFAULT}]
			return [], n)
	_case(t, "/gift", b, func(_s): return [Commands.cheat(0, "gift", ["food", 30])], PLAYED, false)

# --- two players -------------------------------------------------------------------------------------------

static func _by(cmd: Dictionary, pid: int) -> Dictionary:
	cmd["by"] = pid
	return cmd

static func _join(s, pid: int) -> void:
	s.enqueue(_by(Commands.player_join(s.tick, pid, "P%d" % pid, "", pid), -1))

static func _ask(pid: int, n: int) -> Dictionary:
	return _by(Commands.arms_request(0, "post", {"item": Arms.Arms.SPEAR, "count": n, "due_day": 12, "max_price": 0, "auto": true}), pid)

func test_first_turn_two_players(t) -> void:
	var s = _load(_small(t))
	_join(s, 1)
	for i in 20:
		s.step()
	t.check(s.players.size() == 2, "two colonies")
	if s.players.size() != 2:
		return
	s.players[1].colony.tech.unlock_all(true)
	var b := SaveSystem.to_json(s, 1)
	_case(t, "the second player asks for arms", b, func(_s): return [_ask(1, 4)])
	_case(t, "both ask", b, func(_s): return [_ask(0, 2), _ask(1, 4)])
	_case(t, "a letter", b, func(x):
		var way := CourierRoute.encode(CourierRoute.plan(x.world, x.players[0].colony.home, x.players[1].colony.home))
		return [_by(Commands.letter(0, 1, "hello", "", 0, way), 0)])
	_case(t, "a pact", b, func(_s): return [_by(Commands.pact(0, 1, "offer", "peace"), 0)], PLAYED, false)
	_case(t, "a third player joins", b, func(_s):
		return [_by(Commands.player_join(0, 2, "P2", "", 2), -1)])
	# a colony founded while the game is paused has not stepped yet when the next friend loads the world
	var p = _load(b)
	p.enqueue(_by(Commands.set_paused(p.tick, true), -1))
	p.apply_due()
	_join(p, 2)
	p.apply_due()
	t.check(p.players.size() == 3 and p.paused, "a third colony founded while paused")
	if p.players.size() != 3:
		return
	p.players[2].colony.tech.unlock_all(true)
	var l = _load(SaveSystem.to_json(p, 1))
	for x in [p, l]:
		x.enqueue(_by(Commands.set_paused(x.tick, false), -1))
		var q := _ask(2, 5)
		q["tick"] = x.tick
		x.enqueue(q)
		x.apply_due()
	t.check(p.players[2].colony.arms_market != null and p.players[2].colony.arms_market.requests_n() == 1, "its first order ran")
	t.check(_apart(p, l) == "", "FIRST TURN of a colony founded while paused: %s" % _apart(p, l))

# --- the real join: Lockstep's host, its snapshot, a client ------------------------------------------------

## The host's player asks for arms once a turn, 7 turns long. An order runs 6 turns after it is given, so they start 8
## turns before the friend joins: one of them then runs on its very first turn.
class Asker extends RefCounted:
	var on := false
	var n := 0
	func act(s, _turn: int) -> void:
		if on and n < 7:
			n += 1
			s.enqueue(Commands.arms_request(s.tick, "post", {"item": Arms.Arms.SPEAR, "count": n, "due_day": 12, "max_price": 0, "auto": true}))

class Watcher extends RefCounted:
	var first := -1
	func act(s, _turn: int) -> void:
		if first < 0:
			first = s.tick

func test_first_turn_join_with_orders(t) -> void:
	var L = TestLockstep.Loop.new(1, _load(_small(t)))
	var hb := Asker.new()
	var cb := Watcher.new()
	L.run(20, hb, cb)
	hb.on = true
	L.run(8, hb, cb)
	L.join()
	L.run(60, hb, cb)
	var m = L.host.sim.players[0].colony.arms_market
	var posted: Array = []
	for i in m.requests_n():
		posted.append(int(m.rq[i * Market.RC + Market.R_POSTED]))
	t.check(L.cl.sim != null and cb.first > 0, "the friend is in, first turn at tick %d" % cb.first)
	t.check(posted.has(cb.first - 1), "an order ran on that very turn: posted %s, first tick %d" % [posted, cb.first])
	t.check(L.desyncs.is_empty() and L.reloads == 0, "FIRST TURN join: out of step %s, %d reloads" % [str(L.desyncs).left(200), L.reloads])
	L.dispose()
