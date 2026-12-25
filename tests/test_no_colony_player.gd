extends RefCounted
## Lane space1: a Sim with players who have no colony there (their colony is on another planet).
## 1. player 0 has none, player 1 plays a town; 2. the other way round; 3. three players, only the middle one;
## 4. nobody has landed; 5. every command type sent by the player without a colony; 6. a third player lands;
## 7. sun, weather, citizens, a storm and a raid. Every world is saved, loaded and run on beside its copy.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Commands = preload("res://sim/commands.gd")
const CA = preload("res://sim/army/commands_army.gd")
const CE = preload("res://sim/econ/commands_econ.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const Lockstep = preload("res://net/lockstep.gd")
const Player = preload("res://sim/player.gd")
const Core = preload("res://tests/test_mp_core.gd")
const Universe = preload("res://sim/space/universe.gd")
const Flights = preload("res://sim/space/flights.gd")
const Manifest = preload("res://sim/space/manifest.gd")
const Ships = preload("res://sim/space/ship.gd")
const Orbit = preload("res://sim/space/orbit.gd")
const Rest = preload("res://sim/space/rest.gd")
const F = preload("res://tests/test_space_flights.gd")
const TripCheck = preload("res://tests/test_space_tripcheck.gd")

const SEED := 424242
const HOURS_2 := Defs.DAY_TICKS / 12   # two in-game hours

# --- Helpers -------------------------------------------------------------------------------------------------------

## A world where player 0 never landed and player 1 did. null on failure.
static func _away(t):
	var s = Sim.new()
	s.new_world(SEED)
	t.check(s.players.size() == 1 and s.players[0].colony == null, "new_world: player 0 has a colony")
	var p = s.add_player("Sam", "Free Folk", 1)
	t.check(p != null and p.colony != null and int(p.pid) == 1, "the first friend could not land")
	return s if p != null and p.colony != null else null

## Free land about `dx` tiles east of (x, y).
static func _land(s, at: Vector2i, dx: int) -> Vector2i:
	return s.find_landing(posmod(at.x + dx, Defs.WORLD_W), at.y)

## Every hash slice by name.
static func _slices(s) -> Dictionary:
	var d := {}
	for nm in Lockstep.slice_names(s):
		d[nm] = Lockstep.slice_hash(s, nm)
	return d

## The names whose hash differs (or that only one side has), without those starting with something in `skip`.
static func _diff(a: Dictionary, b: Dictionary, skip: Array = []) -> Array:
	var out: Array = []
	for nm in a:
		if not b.has(nm) or int(a[nm]) != int(b[nm]):
			out.append(nm)
	for nm in b:
		if not a.has(nm):
			out.append(nm)
	return out.filter(func(nm): return not skip.any(func(k): return String(nm).begins_with(String(k))))

## [people, finished buildings, people at work, goods in stock]
static func _town(c) -> Array:
	var work := 0
	for b in c.buildings:
		work += int(b.get("workers", 0))
	var goods := 0
	for n in c.stock:
		goods += int(n)
	return [c.population(), Core._done_count(c), work, goods]

## Runs `ticks`: `bots` (Core.Bot) play their towns, and each pid in `walk` keeps changing direction.
static func _play(s, ticks: int, bots: Array, walk: Array) -> void:
	for i in ticks:
		for b in bots:
			Core._send([s], b.act(s))
		if i % 45 == 0:
			for pid in walk:
				var d: Array = [[1, 0], [0, 1], [1, 1], [0, 0], [1, -1], [-1, 0]][(i / 45 + int(pid)) % 6]
				s.enqueue(Core._by(Commands.move(s.tick, d[0], d[1], "sprint" if i % 90 == 0 else "walk"), pid))
		s.step()

## Save to text, load: the same hash straight away and after 60 more ticks, with every hero still walking.
static func _round_trip(t, s, what: String) -> void:
	var q = Sim.new()
	var err := String(SaveSystem.from_json(SaveSystem.to_json(s, 1), q))
	t.check(err == "", "%s: load failed: %s" % [what, err])
	if err != "":
		return
	t.check(q.players.size() == s.players.size(), "%s: %d players loaded" % [what, q.players.size()])
	for i in mini(q.players.size(), s.players.size()):
		t.check((q.players[i].colony == null) == (s.players[i].colony == null), "%s: player %d's colony after a load" % [what, i])
	t.check(Core._save_text(q) == Core._save_text(s), "%s: a loaded world saves differently" % what)
	for step in 2:
		var when := "straight after the load" if step == 0 else "60 ticks after the load"
		t.check(q.state_hash() == s.state_hash(), "%s: state hash differs %s" % [what, when])
		t.check(Lockstep.state_hash(q) == Lockstep.state_hash(s), "%s: lockstep hash differs %s" % [what, when])
		t.check(Lockstep.pulse(q) == Lockstep.pulse(s), "%s: pulse differs %s" % [what, when])
		var bad := _diff(_slices(s), _slices(q))
		t.check(bad.is_empty(), "%s: slices differ %s: %s" % [what, when, bad])
		if step == 0:
			for x in [s, q]:
				_play(x, 60, [], range(x.players.size()))

## The walk really happened: the hero moved, and his own map (nobody else's) opened round him.
static func _check_walk(t, s, pid: int, from: Vector2i, what: String) -> void:
	var p = s.players[pid]
	var at := _hero(s, pid)
	t.check(at != from, "%s: player %d did not move" % [what, pid])
	t.check(p.colony == null and p.families == null and p.trade == null, "%s: player %d got a colony from nowhere" % [what, pid])
	t.check(p.explore.is_explored(at.x, at.y), "%s: player %d's map is dark where he stands" % [what, pid])

static func _hero(s, pid: int) -> Vector2i:
	s._flush_hero()
	return Vector2i(s.players[pid].hero.x / Defs.SUB, s.players[pid].hero.y / Defs.SUB)

static func _check_grew(t, was: Array, now: Array, what: String) -> void:
	print("  no colony, %s: people %d -> %d, buildings %d -> %d, at work %d -> %d, goods %d -> %d" % [what, was[0], now[0],
		was[1], now[1], was[2], now[2], was[3], now[3]])
	t.check(now[0] >= was[0] and now[0] > 0, "%s: people %d -> %d" % [what, was[0], now[0]])
	t.check(now[1] > was[1], "%s: nothing was built" % what)
	t.check(now[3] != was[3], "%s: the stock never changed" % what)

# --- Worlds --------------------------------------------------------------------------------------------------------

func test_player_0_has_no_colony(t) -> void:
	var s = _away(t)
	if s == null:
		return
	var was := _town(s.players[1].colony)
	var from := _hero(s, 0)
	_round_trip(t, s, "fresh world, player 0 away")
	var bots := [Core.Bot.new(1)]
	_play(s, HOURS_2 * 2, bots, [0])
	_check_walk(t, s, 0, from, "player 0 away")
	_check_grew(t, was, _town(s.players[1].colony), "player 0 away")
	t.check(s.acting == 0, "acting %d" % s.acting)
	_round_trip(t, s, "player 0 away")

func test_player_1_has_no_colony(t) -> void:
	var s = Sim.new()
	s.new_game(SEED)
	var home: Vector2i = s.colony.home
	var p = s.add_visitor("Sam", "Free Folk", 1, _land(s, home, 60))
	t.check(p != null and int(p.pid) == 1 and p.colony == null, "add_visitor")
	if p == null:
		return
	var was := _town(s.players[0].colony)
	var from := _hero(s, 1)
	_play(s, HOURS_2 * 2, [Core.Bot.new(0)], [1])
	_check_walk(t, s, 1, from, "player 1 away")
	_check_grew(t, was, _town(s.players[0].colony), "player 1 away")
	_round_trip(t, s, "player 1 away")

func test_only_the_middle_player_has_a_colony(t) -> void:
	var s = _away(t)
	if s == null:
		return
	var home: Vector2i = s.players[1].colony.home
	var p = s.add_visitor("Ada", "Hill Folk", 2, _land(s, home, 40))
	t.check(p != null and int(p.pid) == 2 and p.colony == null, "add_visitor as player 2")
	if p == null:
		return
	var was := _town(s.players[1].colony)
	var from0 := _hero(s, 0)
	var from2 := _hero(s, 2)
	_play(s, HOURS_2 * 2, [Core.Bot.new(1)], [0, 2])
	_check_walk(t, s, 0, from0, "middle one only")
	_check_walk(t, s, 2, from2, "middle one only")
	_check_grew(t, was, _town(s.players[1].colony), "middle one only")
	_round_trip(t, s, "middle one only")

func test_nobody_has_landed(t) -> void:
	var s = Sim.new()
	s.new_world(SEED)
	var from := _hero(s, 0)
	_play(s, 600, [], [0])
	_check_walk(t, s, 0, from, "nobody landed")
	_round_trip(t, s, "nobody landed")

# --- Commands ------------------------------------------------------------------------------------------------------

## Every command type a player can send, aimed at player 1's town where it takes a tile or a building.
static func _player_cmds(s) -> Array:
	var c = s.players[1].colony
	var h: Vector2i = c.home
	var id := 0
	for b in c.buildings:
		if bool(b.get("done", false)):
			id = int(b.id)
	var out: Array = [
		Commands.place(0, "campfire", h.x + 4, h.y + 4), Commands.upgrade(0, id, 2), Commands.upgrade_cancel(0, id),
		Commands.cancel(0, id), Commands.set_workers(0, id, 0), Commands.gather(0, h.x + 2, h.y), Commands.attack(0, true),
		Commands.attack(0, false), Commands.deconstruct(0, id), Commands.pack_deposit(0, id), Commands.pack_withdraw(0, id, "logs", 5),
		Commands.research_set(0, "tools"), Commands.goal_op(0, "skip"), Commands.goal_pick(0, "first_fire"),
		Commands.research_queue(0, "tools"), Commands.set_target(0, id, 5), Commands.set_restock(0, id, 5),
		Commands.set_priority(0, id, 1), Commands.auto_assign(0, false), Commands.road(0, h.x + 3, h.y, h.x + 8, h.y),
		Commands.road_remove(0, h.x + 3, h.y, h.x + 8, h.y), Commands.bridge(0, h.x + 5, h.y + 5, h.x + 9, h.y + 5, "wood"),
		Commands.bridge_upgrade(0, id), Commands.line(0, id, id, 0), Commands.line_del(0, 1), Commands.vessel(0, 1),
		Commands.vessel_del(0, 1), Commands.board(0, id, id), Commands.waypoint_add(0, h.x, h.y, "Sam's town", 2), Commands.waypoint_edit(0, 1, "Town", 1),
		Commands.waypoint_ko_auto(0, true), Commands.waypoint_hide(0, 1, true), Commands.waypoint_delete(0, 1),
		Commands.order(0, "clear", [], h.x + 2, h.y + 2, h.x + 6, h.y + 6), Commands.order(0, "clear", [h.x + 2, h.y + 2]),
		{"type": "trade", "tick": 0, "civ": 0, "op": "send", "give": {"logs": 5}, "want": {"stone": 1}},
		{"type": "trade", "tick": 0}, {"type": "set_immigration_policy", "tick": 0, "value": 0, "policy": 0},
		Commands.letter(0, 1, "Hello", "logs", 3), Commands.letter(0, 0, "Me"), Commands.letter_read(0, [1, 2]),
		Commands.deal_offer(0, 1, "logs", 5, "stone", 5, 1, 1, ""), Commands.deal_counter(0, 1, "logs", 5, "stone", 5, 0, 0, ""),
		Commands.deal_accept(0, 1), Commands.deal_decline(0, 1), Commands.deal_withdraw(0, 1),
		Commands.diplo_offer(0, 0, [{"k": "peace", "s": 0, "n": 0}], 5), Commands.diplo_counter(0, 1, []),
		Commands.diplo_accept(0, 1), Commands.diplo_decline(0, 1), Commands.diplo_break(0, 1),
		Commands.pact(0, 1, "offer", "peace"), Commands.pact(0, 1, "accept", "peace"), Commands.pact(0, 0, "offer", "ally"),
		CA.army_order(0, [0, 1], "attack", h.x, h.y), Commands.army_order(0, [0], "move", h.x, h.y), CA.army_focus(0, [[h.x, h.y]]),
		CA.squad_set(0, 0, "stance", 1), Commands.wall(0, h.x + 4, h.y - 4, h.x + 8, h.y - 4, "wood"),
		Commands.wall_remove(0, h.x + 4, h.y - 4, h.x + 8, h.y - 4), Commands.gate_lock(0, h.x, h.y, true),
		Commands.trap(0, h.x + 5, h.y), Commands.trap_remove(0, h.x + 5, h.y), Commands.garrison(0, h.x, h.y, [1]),
		Commands.ungarrison(0, [1]), Commands.arms_order(0, "add", {"item": 1, "n": 1}), Commands.arms_offer(0, 1, "accept"),
		Commands.arms_request(0, "add", {"to": 1, "item": 1, "n": 1}), Commands.arms_deal(0, 1), Commands.retrain(0, [1], "rifle"),
		Commands.wall_upgrade(0, h.x, h.y, 1), Commands.wall_upgrade_cancel(0, h.x, h.y), Commands.mine(0, h.x + 6, h.y),
		Commands.ship_order(0, 0, [[h.x, h.y]]), Commands.unload_at(0, 0, h.x, h.y), Commands.ship_board(0, 0),
		Commands.return_to_base(0, 0), CA.air_order(0, 0, "strike", h.x, h.y), Commands.recruit(0, id, "militia", 2),
		Commands.discharge(0, [1]), Commands.space_rocket(0, id, true), Commands.space_rocket(0, id, false),
		Commands.held_town(0, "tax", 1, 10), Commands.held_town(0, "back", 1), Commands.held_town(0, "keep", 1),
		Commands.space_route(0, 0, id, {"a": id, "b": 0, "out": [[0, 5, 0]], "back": [], "days": 0, "on": 1}), Commands.space_route(0, 1, 0, {}),
		Commands.space_load(0, id, {"goods": [[0, 5]]}), Commands.space_unload(0, id), Commands.space_launch(0, id, 1),
		Commands.space_land(0, 1, h.x, h.y), Commands.space_name(0, 1, "Swift"),
	]
	for ty in ["cit_bounty", "cit_crew", "cit_law", "cit_petition", "cit_post", "cit_staff", "cit_store", "cit_zone"] + CE.TYPES:
		out.append({"type": ty, "tick": 0, "id": id, "bldg": id, "fid": 1, "cid": 1, "n": 1, "name": "ration", "value": 1,
			"x": h.x, "y": h.y, "x2": h.x + 3, "y2": h.y + 3, "role": 1, "kind": 1, "pct": 5, "on": true})
	for o in _space_orders(id, [], 1):   # what he is told is in test_space_orders_without_a_colony
		out.append(o[0])
	return out

## Every ship order a player with no town can send, good ones and odd ones: [command, what he must be told]. `pad` = a
## building of somebody else's town, `ships` = other players' ships, `to` = the other planet.
static func _space_orders(pad: int, ships: Array, to: int) -> Array:
	var good := {"goods": [[Defs.Res.BREAD, 1]]}
	var out: Array = [
		[Commands.space_load(0, pad, good), Flights.E_NOBODY], [Commands.space_load(0, pad, {"hero": true}), Flights.E_NOBODY],
		[Commands.space_load(0, pad, {"hero": true, "people": [1, 2], "squads": [1]}), Flights.E_NOBODY],
		[Commands.space_load(0, pad, {}), Flights.E_NOBODY], [Commands.space_load(0, 99999, good), Flights.E_NOBODY],
		[Commands.space_unload(0, pad), Flights.E_NOTHING], [Commands.space_unload(0, 99999), Flights.E_NOTHING],
		[Commands.space_launch(0, pad, to), Flights.E_NOBODY], [Commands.space_launch(0, pad, to, 5, 5), Flights.E_NOBODY],
		[Commands.space_launch(0, pad, to, -7, 99999), Flights.E_NOBODY], [Commands.space_launch(0, pad, 0), Flights.E_NOBODY],
		[Commands.space_launch(0, pad, -1), Flights.E_NOBODY], [Commands.space_launch(0, pad, 999), Flights.E_NOBODY],
		[{"type": "space_load"}, Manifest.E_BAD], [{"type": "space_unload"}, Flights.E_NOTHING], [{"type": "space_launch"}, Flights.E_BAD],
		[{"type": "space_land"}, Flights.E_BAD], [{"type": "space_name"}, Flights.E_BAD],
	]
	for id in ships + [99999]:           # not his, or not there
		for cmd in [Commands.orbit_go(0, id, to), Commands.orbit_task(0, [id], 1, 1), Commands.orbit_drop(0, id, 5, 5),
				Commands.orbit_fire(0, id, 5, 5), Commands.orbit_lift(0, id, 0, 0)]:
			out.append([cmd, Orbit.E_NOT_YOURS if id in ships else Ships.E_NO_SHIP])
	out.append([Commands.orbit_up(0, pad, to), Flights.E_NOBODY])
	for ty in ["orbit_go", "orbit_task", "orbit_drop", "orbit_fire", "orbit_lift"]:
		out.append([{"type": ty}, Flights.E_BAD])
	for want in [null, [], "x", 5, {"hero": 1}, {"goods": [[0, -5]]}, {"goods": [[0]]}, {"goods": 3}, {"people": [1.5]}, {"people": "1"}, {"gold": 1}]:
		out.append([{"type": "space_load", "pad": pad, "want": want}, Manifest.E_BAD])
	for body in [77, -3, "x", null]:     # a planet nobody is on
		out.append([{"type": "space_load", "pad": pad, "want": good, "body": body}, Flights.E_BAD])
		out.append([{"type": "space_unload", "pad": pad, "body": body}, Flights.E_NOTHING])
		out.append([{"type": "space_launch", "pad": pad, "to": to, "body": body}, Flights.E_BAD])
	for id in ships + [99999]:           # a ship in the open is "pad" -id
		out.append([Commands.space_load(0, -int(id), good), Flights.E_NOT_HERE])
		out.append([Commands.space_unload(0, -int(id)), Flights.E_NOTHING])
		out.append([Commands.space_launch(0, -int(id), to), Flights.E_NOT_HERE])
	for id in ships + [0, -1, 99999]:
		var why: String = Manifest.E_NOT_YOURS if id in ships else Ships.E_NO_SHIP
		for at in [[5, 5], [-1, -1], [-7, 99999]]:
			out.append([Commands.space_land(0, id, at[0], at[1]), why])
		for nm in ["Mine", "", "\n\t", "long ".repeat(400)]:
			out.append([Commands.space_name(0, id, nm), why])
	var ship: int = ships[0] if not ships.is_empty() else 1
	for odd in ["7", "", 1.5, null, [1], Vector2i(1, 2), {"a": 1}, true]:
		out.append([{"type": "space_load", "pad": odd, "want": good}, Flights.E_BAD])
		out.append([{"type": "space_unload", "pad": odd}, Flights.E_NOTHING])
		out.append([{"type": "space_launch", "pad": odd, "to": to}, Flights.E_BAD])
		out.append([{"type": "space_launch", "pad": pad, "to": odd}, Flights.E_BAD])
		out.append([{"type": "space_launch", "pad": pad, "to": to, "x": odd, "y": 5}, Flights.E_BAD])
		out.append([{"type": "space_land", "ship": odd, "x": 5, "y": 5}, Flights.E_BAD])
		out.append([{"type": "space_land", "ship": ship, "x": 5, "y": odd}, Flights.E_BAD])
		out.append([{"type": "space_name", "ship": odd, "name": "Mine"}, Flights.E_BAD])
		if not odd is String:
			out.append([{"type": "space_name", "ship": ship, "name": odd}, Flights.E_BAD])
	return out

## [command, whether the town must stay exactly as it was]: the host's list, on a world whose player 0 has no colony.
static func _host_cmds(s) -> Array:
	var h: Vector2i = s.players[1].colony.home
	var out: Array = [[Commands.set_paused(0, true), true], [Commands.set_paused(0, false), true], [Commands.set_speed(0, 2), true],
		[Commands.set_speed(0, 1), true], [Commands.set_difficulty(0, 2), false], [Commands.pvp(0, false), true],
		[Commands.pvp(0, true), true], [CA.army_spawn(0, "militia", 1, h.x + 30, h.y, 2), true],
		[Commands.player_names(0, 0, "Owen", "Hill Folk", 3), true], [Commands.player_offline(0, 0), true],
		[Commands.player_online(0, 0), true], [Commands.towns_home(0, 0), true],
		[Commands.player_banned(0, 0), true], [Commands.world_opened(0, 0), true], [Commands.player_names(0, 1, "Samuel", "Free Folk", 1), true]]
	for a in [["give", ["logs", 5]], ["unlock_tech", ["all"]], ["research", [50]], ["start_fire", []], ["wear", [1, 50]],
			["sandbox", ["on"]], ["instant", ["on"]], ["unlockall", []], ["unlock_all", []], ["charter", []], ["gift", [100]],
			["law", ["ration", 1]], ["time", ["noon"]], ["time_set", ["day"]], ["sun", ["on"]], ["weather", ["storm", 20]],
			["weather", ["clear"]], ["weather", ["on"]], ["weather", ["rain", 20]], ["citizens", []], ["speed", [1]],
			["spawn", ["grazer", 2]], ["spawn", ["stalker", 1]], ["tp", [h.x + 50, h.y]], ["difficulty", ["chill"]], ["nonsense", []]]:
		out.append([Commands.cheat(0, a[0], a[1], 0), a[0] != "difficulty"])
	return out

func test_every_command_without_a_colony(t) -> void:
	var s = _away(t)
	if s == null:
		return
	_play(s, 900, [Core.Bot.new(1)], [0])
	var ctl = Sim.new()
	t.check(SaveSystem.from_json(SaveSystem.to_json(s, 1), ctl) == "", "the copy did not load")
	var sent := {}
	var works := ["gather", "attack", "waypoint", "letter_read"]
	var was := _slices(s)
	for by in [0, null]:   # from a multiplayer client, and the plain single player way
		for cmd in _player_cmds(s):
			var ty := String(cmd.type)
			sent[ty] = true
			t.check(Commands.scope_of(ty) == Commands.PLAYER, "%s is not a player command" % ty)
			Core._apply_now(s, [Core._by(cmd, by)])
			var now := _slices(s)
			var bad := _diff(was, now, ["p0"] if ty in works else [])
			t.check(bad.is_empty(), "%s from a player with no colony changed %s" % [cmd, bad])
			was = now
	# The town goes on as if none of them had been sent.
	t.check(_diff(_slices(ctl), was, ["p0"]).is_empty(), "the copy differs before the run: %s" % [_diff(_slices(ctl), was, ["p0"])])
	for i in 120:
		s.step()
		ctl.step()
	t.check(_diff(_slices(ctl), _slices(s), ["p0"]).is_empty(), "120 ticks later: %s" % [_diff(_slices(ctl), _slices(s), ["p0"])])
	was = _slices(s)
	for pair in _host_cmds(s):
		var cmd: Dictionary = pair[0]
		sent[String(cmd.type)] = true
		Core._apply_now(s, [Core._by(cmd, -1)])
		var now := _slices(s)
		var bad := _diff(was, now, ["w:", "p"])
		t.check(not pair[1] or bad.is_empty(), "%s from the host changed %s" % [cmd, bad])
		was = now
	sent["move"] = true         # (every other test walks)
	sent["player_join"] = true  # (test_a_third_player_lands)
	for ty in Commands.SCOPE:
		t.check(sent.has(ty), "command type %s was never sent" % ty)
	_play(s, 600, [Core.Bot.new(1)], [0])
	_round_trip(t, s, "after every command")

## Everything the machines compare, by name: who is away, the ships, orders that wait, who sleeps, every awake planet.
static func _all(u) -> Dictionary:
	var c: Array = u.canonical()
	var d := {"ships' save": hash(JSON.stringify(u.fleet.to_dict()))}
	for i in c.size():
		d["space %d" % i] = hash(c[i])
	for id: int in u.ids:
		var part := _slices(u.bodies[id])
		for nm in part:
			d["planet %d %s" % [id, nm]] = part[nm]
	return d

## Player `pid` has no town and gives every ship order, for home and (there) for planet `to` too. He is told one plain
## sentence each time, nobody else is told anything, and nothing changes on any planet or ship.
static func _refused(t, u, pid: int, by, orders: Array, to: int, there: bool, what: String) -> void:
	var was := _all(u)
	for body in ([0, to] if there else [0]):
		for o in orders:
			var cmd: Dictionary = o[0].duplicate(true)
			var want: String = o[1]
			if body != 0:
				if cmd.has("body"):
					continue
				cmd["body"] = body
				if u.asleep(body) and u._needs(cmd) == body:
					want = Rest.E_NO_TOWN % u.body_name(body)
			for id: int in u.ids:
				u.bodies[id].events.clear()
				u.bodies[id].event_to.clear()
			u.enqueue_net(Core._by(cmd, by))
			u.apply_due()
			var said: Array = []
			for id: int in u.ids:
				for i in u.bodies[id].events.size():
					said.append([int(u.bodies[id].event_to[i]), String(u.bodies[id].events[i])])
			t.check(said == [[pid, want]], "%s: %s: told %s, not '%s'" % [what, str(cmd).left(200), said, want])
			var now := _all(u)
			var bad := _diff(was, now)
			t.check(bad.is_empty(), "%s: %s changed %s" % [what, str(cmd).left(200), bad])
			was = now

## Both worlds run on: the one that got the orders stays the one that never did.
static func _same_later(t, u, ctl, what: String) -> void:
	for i in 120:
		u.step()
		ctl.step()
	t.check(_diff(_all(ctl), _all(u)).is_empty(), "%s: 120 ticks later: %s" % [what, _diff(_all(ctl), _all(u))])

func test_space_orders_without_a_colony(t) -> void:
	var s = _away(t)
	if s == null:
		return
	_play(s, 300, [Core.Bot.new(1)], [0])
	var pad := 0
	for b in s.players[1].colony.buildings:
		if bool(b.get("done", false)):
			pad = int(b.id)
	t.check(pad > 0, "Sam has no building")
	var world = Universe.around(s)
	var u = F._copy(world)
	var ctl = F._copy(world)
	for by in [0, null]:
		_refused(t, u, 0, by, _space_orders(pad, [], u.target()), 0, false, "player 0, nobody flies")
	_same_later(t, u, ctl, "player 0, nobody flies")

## The same from a fourth player, while player 0 has a town on two planets, a loaded ship on his pad and one on its way.
func test_space_orders_without_a_colony_beside_ships(t) -> void:
	var g := TripCheck._asleep()
	var world = g[0]
	var to: int = g[1]
	var home: Vector2i = world.home.players[0].colony.home
	var p = world.home.add_visitor("Ada", "Hill Folk", 3, _land(world.home, home, 40))
	t.check(p != null and int(p.pid) == 3 and p.colony == null and world.online(3), "add_visitor as player 3")
	if p == null:
		return
	var pad := 0
	for i in 2:
		pad = F._rocket(world)
		F._do(world, Commands.space_load(0, pad, {"goods": [[Defs.Res.BREAD, 10]]}))
		if i == 0:
			F._do(world, Commands.space_launch(0, pad, to))
	var ships: Array = world.fleet.rows.filter(func(r): return int(r.pid) == 0).map(func(r): return int(r.id))
	var ph: Array = world.fleet.rows.map(func(r): return int(r.ph))
	t.check(Ships.Ph.WAY in ph and Ships.Ph.LOADING in ph, "one ship flies and one is loaded: %s" % [world.fleet.rows])
	t.check(world.asleep(to), "the other planet sleeps")
	for awake in [false, true]:
		if awake:
			t.check(Rest.wake(world, to) == "" and world.awake(to), "the other planet is awake")
			world.step()
		var what := "a visitor, the other planet %s" % ("awake" if awake else "asleep")
		var u = F._copy(world)
		var ctl = F._copy(world)
		_refused(t, u, 3, 3, _space_orders(pad, ships, to), to, true, what)
		_same_later(t, u, ctl, what)

## A hero with no colony goes down and comes round again (nothing to wake up beside).
func test_hero_without_a_colony_goes_down(t) -> void:
	var s = _away(t)
	if s == null:
		return
	s.hurt_hero(100000, "a test", 0)
	s._flush_hero()
	t.check(int(s.players[0].hero.down) > 0, "the hero is not down")
	_play(s, 90, [], [])
	_round_trip(t, s, "hero down")
	_play(s, Defs.HERO_RESPAWN_TICKS, [], [])
	s._flush_hero()
	t.check(int(s.players[0].hero.down) == 0 and int(s.players[0].hero.hp) > 0, "the hero never came round")
	_play(s, 300, [], [0])
	_round_trip(t, s, "hero back")

# --- Landing beside them -------------------------------------------------------------------------------------------

func test_a_third_player_lands(t) -> void:
	var s = _away(t)
	if s == null:
		return
	_play(s, 300, [Core.Bot.new(1)], [0])
	var j = Sim.new()
	t.check(SaveSystem.from_json(SaveSystem.to_json(s, 1), j) == "", "the copy did not load")
	var p = s.add_player("Ada", "Hill Folk", 2)
	t.check(p != null and int(p.pid) == 2 and p.colony != null, "add_player: the third player did not land")
	if p == null:
		return
	# The same friend by the host's own command (the search runs over many ticks).
	j.enqueue(Core._by(Commands.player_join(j.tick, 2, "Ada", "Hill Folk", 2, true), -1))
	var n := 0
	while j.players.size() < 3 and n < 1800:
		j.step()
		n += 1
	t.check(j.players.size() == 3 and j.players[2].colony != null, "player_join: the third player did not land")
	for x in [s, j]:
		if x.players.size() < 3:
			continue
		var what := "third player, %s" % ("add_player" if x == s else "player_join")
		var c = x.players[2].colony
		t.check(x.players[0].colony == null, "%s: player 0 got a colony" % what)
		t.check(Core._wrap_dist(c.home, x.players[1].colony.home) > 2 * Defs.COLONY_RADIUS, "%s: landed on top of player 1" % what)
		var was := _town(c)
		_play(x, HOURS_2 * 2, [Core.Bot.new(1), Core.Bot.new(2)], [0])
		_check_grew(t, was, _town(c), what)
		_round_trip(t, x, what)

# --- Sun, weather, storm, raid -------------------------------------------------------------------------------------

func test_sun_weather_storm_and_raid(t) -> void:
	var flags := [Sim.sun_new_worlds, Sim.weather_new_worlds, Sim.citizens_new_worlds]
	Sim.sun_new_worlds = true
	Sim.weather_new_worlds = true
	Sim.citizens_new_worlds = true
	var s = _away(t)
	Sim.sun_new_worlds = flags[0]
	Sim.weather_new_worlds = flags[1]
	Sim.citizens_new_worlds = flags[2]
	if s == null:
		return
	t.check(s.sun_on and s.weather_on and s.players[1].colony.cit != null, "the world's rules did not reach the first town")
	var h: Vector2i = s.players[1].colony.home
	_play(s, 900, [Core.Bot.new(1)], [0])
	# A storm over the town: player 0's hero is sent there first (the cheat works where he stands).
	Core._apply_now(s, [Core._by(Commands.cheat(0, "tp", [h.x + 12, h.y], 0), -1), Core._by(Commands.cheat(0, "weather", ["storm", 40], 0), -1)])
	t.check(not s.wx_force.is_empty(), "no storm was forced")
	_play(s, 300, [Core.Bot.new(1)], [0])
	_round_trip(t, s, "sun, weather and a storm")
	# A raid from a camp 70 tiles away, with the first days' protection of player 1 lifted (a raid on a protected
	# town is called off when it arrives).
	var cols: PackedInt64Array = s.raids.cols
	cols[Sim.Raids.K_N + Sim.Raids.K_PROT_FROM] = s.tick - Sim.Raids.PROTECTION_TICKS - 10
	s.raids.cols = cols
	Core._apply_now(s, [Core._by(Commands.set_difficulty(0, 2), -1)])
	var camp: int = s.raids.add_camp(posmod(h.x + 70, Defs.WORLD_W), h.y, 1, s.tick)
	t.check(camp >= 0, "no camp")
	s.raids._launch(camp, 1, 4, s.tick, 0, 0, 0, 0, 0, 10000)
	s.raids._recompute_next()
	var n := 0
	while s.raids.party_raids().is_empty() and n < 1500:
		_play(s, 1, [], [])
		n += 1
	t.check(not s.raids.party_raids().is_empty(), "the raid never arrived")
	_play(s, 600, [Core.Bot.new(1)], [0])
	t.check(s.players[0].colony == null and s.acting == 0, "player 0 after the raid")
	_round_trip(t, s, "after a raid")

# --- A full world --------------------------------------------------------------------------------------------------

func test_add_visitor_stops_at_a_full_world(t) -> void:
	var s = Sim.new()
	s.new_world(SEED)
	var at := _hero(s, 0)
	for i in range(1, Player.MAX):
		t.check(s.add_visitor("P%d" % i, "Free Folk", i, at) != null, "visitor %d" % i)
	t.check(s.add_visitor("One more", "Free Folk", 1, at) == null and s.players.size() == Player.MAX, "a full world took one more")
	_play(s, 120, [], range(Player.MAX))
	_round_trip(t, s, "a world of visitors")
