extends RefCounted
## Lane letters-sim (sim/letters.gd sim side): the "letter" / "letter_read" PLAYER commands, couriers (departure,
## travel, arrival with the gift, the walk home, storage full, PvP Hard / Chill / off, restarts), KEEP trimming,
## save / load mid-trip, the citizens ledger, and the rule that a game with no letters saves and hashes as before.
## Most tests give the courier a synthetic straight route through Letters.plan_fn (the route planner is the route
## lane's, tests/test_courier_route.gd) and drive letters.step with the sim gate's own rule; one test walks the real
## CourierRoute.plan down a carved 280-tile corridor, and the save / load and perf tests run real Sim.step().

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const Letters = preload("res://sim/letters.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const AD = preload("res://sim/army/army_defs.gd")
const Rel = preload("res://sim/army/relations.gd")

const TILES := 280   # synthetic route: home tile + 280 straight steps east = 4480 ticks per leg

## A 2-player world: player 0 "Owen" from new_game, player 1 "Sam". letters made up front with the synthetic route.
static func _duo(t, seed: int, route := true):
	var s = Sim.new()
	s.new_game(seed)
	s.players[0].name = "Owen"
	var p = s.add_player("Sam", "Free Folk", 1)
	if p == null:
		var h: Vector2i = s.players[0].colony.home
		p = s.add_player("Sam", "Free Folk", 1, s.find_landing(posmod(h.x + 400, Defs.WORLD_W), h.y))
	t.check(p != null and s.players.size() == 2, "two players")
	if p == null:
		return null
	if route:
		s.letters = Letters.new()
		s.letters.plan_fn = func(_w, from: Vector2i, _to: Vector2i) -> PackedInt32Array:
			return _line(from, TILES)
	return s

static func _line(from: Vector2i, n: int) -> PackedInt32Array:
	var out := PackedInt32Array()
	for i in n + 1:
		out.append(Defs.tkey(posmod(from.x + i, Defs.WORLD_W), from.y))
	return out

static func _send(s, by: int, to: int, text: String, res := "", n := 0) -> void:
	var c := Commands.letter(s.tick, to, text, res, n)
	c["by"] = by
	s.enqueue_net(c)
	s.apply_due()

static func _read(s, by: int, ids: Array) -> void:
	var c := Commands.letter_read(s.tick, ids)
	c["by"] = by
	s.enqueue_net(c)
	s.apply_due()

## The sim gate without the rest of the sim: tick by tick, letters.step whenever it is due.
static func _advance(s, until: int) -> void:
	while s.tick < until:
		if s.letters != null and s.tick >= s.letters.next_due:
			s.letters.step(s)
		s.tick += 1

static func _stock(s, pid: int, r: int) -> int:
	return int(s.players[pid].colony.stock[r])

static func _ledger(s, pid: int) -> String:
	var col = s.players[pid].colony
	return col.cit.check_ledger() if col.cit != null else ""

static func _events_for(s, pid: int, from: int) -> Array:
	var out: Array = []
	for i in range(from, s.events.size()):
		var to := int(s.event_to[i]) if i < s.event_to.size() else -1
		if to == pid or to == -1:
			out.append(String(s.events[i]))
	return out

static func _news(s, kind: String) -> Array:
	var out: Array = []
	for e in s.letters.news:
		if String(e.kind) == kind:
			out.append(e)
	return out

static func _has_agent(col, id: int) -> bool:
	for a in col.agents:
		if int(a.id) == id:
			return true
	return false

static func _copy(s):
	var q = Sim.new()
	var err: String = SaveSystem.from_json(SaveSystem.to_json(s, 1), q)
	return q if err == "" else null

## War between the two players at Hard or Chill: PvP on, notice over, protection over (founding gives 2 days).
static func _war(s, diff: int) -> void:
	s.difficulty = diff
	s._set_difficulty(diff)
	s.relations.set_pvp(true, -1, s.tick)
	s.relations.armed_at = 0
	for pid in 2:
		var o: int = pid * Rel.K_N
		s.relations.cols[o + Rel.K_PROT_UNTIL] = s.tick
		s.relations.cols[o + Rel.K_BACK_UNTIL] = 0
		s.relations.cols[o + Rel.K_ONLINE] = 1

# --- commands and refusals ------------------------------------------------------------------------------

func test_letters_command_shape_and_clean(t) -> void:
	t.check(Commands.scope_of("letter") == Commands.PLAYER and Commands.scope_of("letter_read") == Commands.PLAYER,
		"letter and letter_read are PLAYER commands")
	t.check(Commands.scope_of("gift") != Commands.PLAYER, "the old gift command is gone")
	t.check(Commands.GIFTABLE.has("logs") and not Commands.GIFTABLE.has("planks"), "GIFTABLE kept")
	t.check(Letters.clean("  hi\tthere\n  [b]friend[/b]  ") == "hi there friend", "clean: controls, tags, spaces")
	t.check(Letters.clean("a [ b ] c") == "a ( b ) c", "clean: stray brackets -> parentheses")
	t.check(Letters.clean("[url=x][/url]   ") == "", "clean: only markup = empty")
	t.check(Letters.clean("x".repeat(400)).length() == Letters.MAX_TEXT, "clean: capped at MAX_TEXT")

func test_letters_refusals_change_nothing(t) -> void:
	var s = _duo(t, 515)
	if s == null:
		return
	var L := Defs.Res.LOGS
	var c0 = s.players[0].colony
	c0.deposit_goods(L, 30)
	var cases := [
		[0, "hello", "", 0, "yourself"],
		[5, "hello", "", 0, "no such player"],
		[1, "  [b][/b]  ", "", 0, "empty"],
		[1, "hello", "planks", 5, "can't be sent"],
		[1, "hello", "logs", Letters.GIFT_CAP + 1, "at most"],
		[1, "hello", "logs", -1, "at most"],
		[1, "hello", "logs", 20, "Not enough"],    # 30 logs minus 15 reserved below = 15 free
	]
	c0.stock_reserved[L] = int(c0.stock_reserved[L]) + 15
	for cs in cases:
		var h0: int = s.state_hash()
		var e0: int = s.events.size()
		_send(s, 0, int(cs[0]), String(cs[1]), String(cs[2]), int(cs[3]))
		var ev := _events_for(s, 0, e0)
		t.check(s.state_hash() == h0, "refusal %s: state unchanged" % cs[4])
		t.check(ev.size() == 1 and String(ev[0]).to_lower().contains(String(cs[4]).to_lower()),
			"refusal %s: one event to the sender (%s)" % [cs[4], ev])
		t.check(s.letters.letters.is_empty() and s.letters.couriers.is_empty(), "refusal %s: no letter" % cs[4])
	c0.stock_reserved[L] = int(c0.stock_reserved[L]) - 15
	# Defeated recipient.
	s.players[1].defeated = true
	var e1: int = s.events.size()
	var h1: int = s.state_hash()
	_send(s, 0, 1, "hello")
	t.check(s.state_hash() == h1 and _events_for(s, 0, e1).size() == 1 and String(_events_for(s, 0, e1)[0]).contains("fallen"),
		"refusal fallen: one event, nothing changed")
	s.players[1].defeated = false
	# No colonist eligible (all carrying something).
	for a in c0.agents:
		a.carry = L
	e1 = s.events.size()
	h1 = s.state_hash()
	_send(s, 0, 1, "hello")
	t.check(s.state_hash() == h1 and String(_events_for(s, 0, e1)[0]).contains("No colonist"), "refusal no colonist free")
	for a in c0.agents:
		a.carry = -1
	# No route.
	var keep: Callable = s.letters.plan_fn
	s.letters.plan_fn = func(_w, _a: Vector2i, _b: Vector2i) -> PackedInt32Array:
		return PackedInt32Array()
	e1 = s.events.size()
	h1 = s.state_hash()
	_send(s, 0, 1, "hello")
	var ev2 := _events_for(s, 0, e1)
	t.check(s.state_hash() == h1 and ev2.size() == 1 and String(ev2[0]).begins_with("No land route to Sam's colony"),
		"refusal no route: %s" % [ev2])
	s.letters.plan_fn = keep
	# MAX_OUT, then one colonist left.
	var n_ag: int = c0.agents.size()
	t.check(n_ag >= Letters.MAX_OUT + 1, "setup: %d colonists" % n_ag)
	for i in Letters.MAX_OUT:
		_send(s, 0, 1, "note %d" % i)
	t.check(s.letters.out_count(0) == Letters.MAX_OUT, "three couriers out (%d)" % s.letters.out_count(0))
	e1 = s.events.size()
	h1 = s.state_hash()
	_send(s, 0, 1, "one more")
	t.check(s.state_hash() == h1 and String(_events_for(s, 0, e1)[0]).contains("already on the road"), "refusal MAX_OUT")
	# Player 1 with a single colonist.
	var c1 = s.players[1].colony
	var stash: Array = c1.agents.slice(1)
	c1.agents.resize(1)
	e1 = s.events.size()
	h1 = s.state_hash()
	_send(s, 1, 0, "hello")
	t.check(s.state_hash() == h1 and String(_events_for(s, 1, e1)[0]).contains("more than one colonist"), "refusal 1 colonist")
	c1.agents.append_array(stash)

# --- departure, travel, arrival, reply ---------------------------------------------------------------------

func test_letters_departure(t) -> void:
	var s = _duo(t, 516)
	if s == null:
		return
	var L := Defs.Res.LOGS
	var c0 = s.players[0].colony
	c0.deposit_goods(L, 40)
	var pop0: int = c0.population()
	var ag0: int = c0.agents.size()
	var logs0 := _stock(s, 0, L)
	var h0: int = s.state_hash()
	_send(s, 0, 1, "Hello Sam! [i]Owen[/i]", "logs", 10)
	t.check(s.letters.letters.size() == 1 and s.letters.couriers.size() == 1, "one letter, one courier")
	var l: Dictionary = s.letters.letters[0]
	var c: Dictionary = s.letters.couriers[0]
	t.check(String(l.text) == "Hello Sam! Owen" and String(l.state) == "road" and int(l.n) == 10 and int(l.got) == -1,
		"letter: %s" % [l])
	t.check(int(c.leg) == 0 and int(c.t0) == s.tick and (c.path as PackedInt32Array).size() == TILES + 1 and int(c.n) == 10,
		"courier leg 0 at tick %d" % s.tick)
	t.check(c0.agents.size() == ag0 - 1 and int(c0.couriers) == 1 and c0.population() == pop0,
		"colonist out of agents, still in population (%d -> %d)" % [pop0, c0.population()])
	t.check(not _has_agent(c0, int(c.agent.id)), "the courier's colonist is not in agents")
	t.check(_stock(s, 0, L) == logs0 - 10, "10 logs left storage")
	t.check(_news(s, "sent").size() == 1 and s.letters.out_count(0) == 1, "news sent, out_count 1")
	t.check(s.state_hash() != h0, "the hash sees the letter")
	t.check(s.letters.next_due > s.tick and s.letters.next_due % Letters.PVP_EVERY == 0, "next_due = next PvP check")

func test_letters_travel_corridor_real_route(t) -> void:
	var s = _duo(t, 517, false)
	if s == null:
		return
	# A grass corridor 280 steps long with water all round, the homes 282 tiles apart (the route ends within 2).
	var h: Vector2i = s.players[0].colony.home
	var x0 := posmod(h.x + 1500, Defs.WORLD_W)
	var y0 := clampi(h.y, 20, Defs.WORLD_H - 20)
	var w = s.world
	for x in range(x0 - 2, x0 + TILES + 4):
		for dy in [-1, 1]:
			w.set_tile(posmod(x, Defs.WORLD_W), y0 + dy, Defs.Terrain.WATER)
	for x in range(x0 - 2, x0 + TILES + 4):
		var tx := posmod(x, Defs.WORLD_W)
		var on := x >= x0 and x <= x0 + TILES
		w.set_tile(tx, y0, Defs.Terrain.GRASS if on else Defs.Terrain.WATER)
		w.blocked.erase(Defs.tkey(tx, y0))
	s.players[0].colony.home = Vector2i(x0, y0)
	s.players[1].colony.home = Vector2i(posmod(x0 + TILES + 2, Defs.WORLD_W), y0)
	_send(s, 0, 1, "down the corridor")
	t.check(s.letters != null and s.letters.couriers.size() == 1, "the real route found the corridor (%s)" %
		[_events_for(s, 0, 0)])
	if s.letters == null or s.letters.couriers.is_empty():
		return
	var c: Dictionary = s.letters.couriers[0]
	var keys: PackedInt32Array = c.path
	var ticks: int = s.letters.leg_end(c) - int(c.t0)
	print("LETTERS travel tiles=%d ticks=%d sec=%.1f" % [keys.size() - 1, ticks, float(ticks) / 30.0])
	t.check(keys.size() - 1 == TILES and ticks == TILES * Letters.STEP_T, "280 straight tiles = 4480 ticks (%d, %d)" %
		[keys.size() - 1, ticks])
	var t0: int = s.tick
	_advance(s, t0 + ticks - 1)
	t.check(String(s.letters.letters[0].state) == "road", "still on the road one tick early")
	_advance(s, t0 + ticks + 1)
	t.check(String(s.letters.letters[0].state) == "delivered" and int(s.letters.letters[0].at) == t0 + ticks,
		"delivered at exactly t0 + 4480")
	_advance(s, t0 + 2 * ticks + 1)
	t.check(s.letters.couriers.is_empty() and int(s.players[0].colony.couriers) == 0, "home after 2 x 4480 ticks")

func test_letters_arrival_gift_reply(t) -> void:
	var s = _duo(t, 518)
	if s == null:
		return
	var L := Defs.Res.LOGS
	var c0 = s.players[0].colony
	var c1 = s.players[1].colony
	c0.deposit_goods(L, 40)
	s.players[1].present = false   # offline recipients still get their letters
	var ag0: int = c0.agents.size()
	var b0 := _stock(s, 1, L)
	_send(s, 0, 1, "Logs for your walls", "logs", 12)
	var c: Dictionary = s.letters.couriers[0]
	var aid := int(c.agent.id)
	var t0: int = s.tick
	var leg: int = TILES * Letters.STEP_T
	t.check(s.letters.inbox(1).is_empty() and s.letters.unread(1) == 0, "nothing in Sam's inbox while on the road")
	_advance(s, t0 + leg + 1)
	var l: Dictionary = s.letters.letters[0]
	t.check(String(l.state) == "delivered" and int(l.got) == 12 and _stock(s, 1, L) == b0 + 12,
		"delivered with 12 logs (got %d, stock %d -> %d)" % [int(l.got), b0, _stock(s, 1, L)])
	t.check(s.letters.inbox(1).size() == 1 and s.letters.unread(1) == 1, "Sam has one unread letter")
	t.check(s.letters.marks(1).size() == 1 and int(s.letters.marks(1)[0].from) == 0
		and int(s.letters.marks(1)[0].x) == int(c0.home.x), "Sam's map marks Owen's home")
	t.check(int(c.leg) == 1 and int(c.t0) == t0 + leg and int(c.n) == 0, "courier turned round empty-handed")
	t.check(_news(s, "arrived").size() == 1 and int(_news(s, "arrived")[0].kept) == 12, "news arrived kept=12")
	_read(s, 0, [int(l.id)])
	t.check(not bool(l.read), "the sender cannot mark it read")
	_read(s, 1, [int(l.id)])
	t.check(bool(l.read) and s.letters.unread(1) == 0, "Sam read it")
	# Reply while Owen's courier walks home.
	c1.deposit_goods(Defs.Res.FOOD, 30)
	_send(s, 1, 0, "Thanks! Some food back.", "food", 5)
	t.check(s.letters.couriers.size() == 2 and s.letters.out_count(1) == 1, "Sam's courier is out")
	_advance(s, t0 + 2 * leg + 1)
	t.check(s.letters.out_count(0) == 0 and _has_agent(c0, aid) and c0.agents.size() == ag0 and int(c0.couriers) == 0,
		"Owen's courier is home and back in agents")
	t.check(_news(s, "home").size() == 1, "news home")
	var r0: int = _stock(s, 0, Defs.Res.FOOD)
	_advance(s, s.tick + leg + 30)
	var reply: Dictionary = s.letters.letters[1]
	t.check(String(reply.state) == "delivered" and int(reply.got) == 5 and _stock(s, 0, Defs.Res.FOOD) == r0 + 5,
		"the reply landed with 5 food")
	t.check(s.letters.inbox(0).size() == 1 and s.letters.sent(1).size() == 1 and s.letters.visible_to(0).size() == 2,
		"Owen's inbox, Sam's sent list")
	_advance(s, s.tick + leg + 30)
	t.check(s.letters.couriers.is_empty() and s.letters.next_due == Letters.FAR, "everyone home; nothing due")

func test_letters_storage_full_leftover_comes_home(t) -> void:
	var s = _duo(t, 519)
	if s == null:
		return
	var L := Defs.Res.LOGS
	var c0 = s.players[0].colony
	var c1 = s.players[1].colony
	c0.deposit_goods(L, 40)
	_send(s, 0, 1, "Too many logs", "logs", 10)
	var c: Dictionary = s.letters.couriers[0]
	# Fill Sam's storage to 4 free slots for non-food goods.
	c1.deposit_goods(Defs.Res.STONE, maxi(0, c1.room_for(Defs.Res.STONE) - 4))
	var room: int = c1.room_for(L)
	t.check(room == 4, "setup: room for 4 logs (%d)" % room)
	var b1 := _stock(s, 1, L)
	var t0: int = s.tick
	var leg: int = TILES * Letters.STEP_T
	_advance(s, t0 + leg + 1)
	var l: Dictionary = s.letters.letters[0]
	t.check(int(l.got) == room and _stock(s, 1, L) == b1 + room and int(c.n) == 10 - room,
		"Sam kept %d, %d ride home (got %d)" % [room, 10 - room, int(l.got)])
	var a0 := _stock(s, 0, L)
	_advance(s, t0 + 2 * leg + 1)
	t.check(s.letters.couriers.is_empty() and _stock(s, 0, L) == a0 + 10 - room, "the leftover is back in Owen's storage")
	t.check(_ledger(s, 0) == "" and _ledger(s, 1) == "", "ledgers hold")

# --- PvP -------------------------------------------------------------------------------------------------

## A courier out with 10 logs, and one of Sam's militia on its path 40 tiles out. Returns [s, courier, soldier tile].
func _pvp_setup(t, seed: int, diff: int, pvp: bool) -> Array:
	var s = _duo(t, seed)
	if s == null:
		return []
	_war(s, diff)
	if not pvp:
		s.relations.set_pvp(false, -1, s.tick)
	var c0 = s.players[0].colony
	c0.deposit_goods(Defs.Res.LOGS, 40)
	_send(s, 0, 1, "Through the war zone", "logs", 10)
	t.check(s.letters.couriers.size() == 1, "setup: courier out")
	if s.letters.couriers.is_empty():
		return []
	var h: Vector2i = c0.home
	var st := Vector2i(posmod(h.x + 40, Defs.WORLD_W), h.y)
	s.army.spawn("militia", AD.player_faction(1), st.x * Defs.SUB + Defs.SUB / 2, st.y * Defs.SUB + Defs.SUB / 2)
	return [s, s.letters.couriers[0], st]

func test_letters_pvp_hard_kills_courier(t) -> void:
	var r := _pvp_setup(t, 520, Defs.Difficulty.HARD, true)
	if r.is_empty():
		return
	var s = r[0]
	var c: Dictionary = r[1]
	var st: Vector2i = r[2]
	var c0 = s.players[0].colony
	var pop0: int = c0.population()
	var aid := int(c.agent.id)
	var t0: int = s.tick
	_advance(s, t0 + 60 * Letters.STEP_T)
	var l: Dictionary = s.letters.letters[0]
	t.check(String(l.state) == "lost" and s.letters.couriers.is_empty(), "Hard: letter lost, courier gone")
	var lost := _news(s, "lost")
	var stop := _news(s, "stopped")
	t.check(lost.size() == 1 and stop.size() == 1 and int(stop[0].by) == 1 and int(lost[0].from) == 0,
		"news lost (to Owen) and stopped (by Sam)")
	var at := int(l.at)
	t.check(at % Letters.PVP_EVERY == 0 and at > t0, "stopped on a PvP check tick (%d)" % at)
	t.check(c0.population() == pop0 - 1 and int(c0.couriers) == 0 and not _has_agent(c0, aid), "the colonist died")
	var walked := (at - t0) / Letters.STEP_T   # tiles out along the straight route when stopped
	var dx := absi(Defs.wrap_dx(st.x, c0.home.x))
	t.check(walked >= dx - 2 and walked <= dx + 1, "stopped within reach of the soldier (%d tiles out, soldier at %d)" %
		[walked, dx])
	t.check(_stock(s, 1, Defs.Res.LOGS) >= 0 and _ledger(s, 0) == "", "ledger holds")

func test_letters_pvp_chill_walks_home_empty(t) -> void:
	var r := _pvp_setup(t, 521, Defs.Difficulty.CHILL, true)
	if r.is_empty():
		return
	var s = r[0]
	var c: Dictionary = r[1]
	var c0 = s.players[0].colony
	var pop0: int = c0.population()
	var aid := int(c.agent.id)
	var logs1 := _stock(s, 1, Defs.Res.LOGS)
	var t0: int = s.tick
	_advance(s, t0 + 60 * Letters.STEP_T)
	var l: Dictionary = s.letters.letters[0]
	t.check(String(l.state) == "lost", "Chill: letter lost")
	t.check(s.letters.couriers.size() == 1 and bool(c.lost) and int(c.leg) == 1 and int(c.n) == 0, "walking home empty")
	var keys: PackedInt32Array = c.path
	t.check(keys.size() >= 38 and keys.size() <= 43 and keys[keys.size() - 1] == Defs.tkey(c0.home.x, c0.home.y),
		"home along the reversed prefix (%d tiles)" % keys.size())
	t.check(c0.population() == pop0, "nobody died")
	_advance(s, s.letters.leg_end(c) + 1)
	t.check(s.letters.couriers.is_empty() and _has_agent(c0, aid) and _stock(s, 1, Defs.Res.LOGS) == logs1,
		"home, no goods went to Sam")
	t.check(_news(s, "lost").size() == 1 and _news(s, "stopped").size() == 1, "news lost + stopped")

func test_letters_pvp_off_unharmed(t) -> void:
	var r := _pvp_setup(t, 522, Defs.Difficulty.HARD, false)
	if r.is_empty():
		return
	var s = r[0]
	var t0: int = s.tick
	_advance(s, t0 + TILES * Letters.STEP_T + 1)
	t.check(String(s.letters.letters[0].state) == "delivered" and int(s.letters.letters[0].got) == 10,
		"PvP off: delivered past the soldier")
	t.check(_news(s, "lost").is_empty(), "no loss")

# --- restarts, KEEP --------------------------------------------------------------------------------------

func test_letters_sender_restart_drops_couriers(t) -> void:
	var s = _duo(t, 523)
	if s == null:
		return
	_send(s, 0, 1, "first")
	_send(s, 1, 0, "second")
	var t0: int = s.tick
	_advance(s, t0 + 100)
	s.letters.on_restart(s, 0)
	t.check(String(s.letters.letters[0].state) == "lost" and s.letters.out_count(0) == 0, "Owen's letter lost, courier dropped")
	t.check(s.letters.out_count(1) == 1, "Sam's courier carries on to Owen's (new) colony")
	_advance(s, t0 + TILES * Letters.STEP_T + 1)
	t.check(String(s.letters.letters[1].state) == "delivered", "Sam's letter delivered")

func test_letters_keep_trims_oldest_never_road(t) -> void:
	var lt = Letters.new()
	lt.letters.append({"id": 1, "from": 0, "to": 1, "text": "old road", "res": -1, "n": 0, "got": -1, "sent": 0,
		"state": "road", "at": -1, "read": false})
	for i in 60:
		lt.letters.append({"id": i + 2, "from": 1 if i % 2 == 0 else 0, "to": 0 if i % 2 == 0 else 1, "text": "n%d" % i,
			"res": -1, "n": 0, "got": 0, "sent": i, "state": "delivered", "at": i + 1, "read": false})
	lt._trim(0)
	t.check(lt.letters.size() == Letters.KEEP, "trimmed to KEEP (%d)" % lt.letters.size())
	t.check(int(lt.letters[0].id) == 1 and String(lt.letters[0].state) == "road", "the letter on the road stays")
	t.check(int(lt.letters[1].id) == 13, "the oldest delivered ones went first (%d)" % int(lt.letters[1].id))

# --- save / load, ledger, hash invariance, perf -----------------------------------------------------------

func test_letters_save_load_mid_trip(t) -> void:
	var s = _duo(t, 524)
	if s == null:
		return
	s.players[0].colony.deposit_goods(Defs.Res.LOGS, 40)
	_send(s, 0, 1, "Saved mid-trip", "logs", 6)
	_send(s, 1, 0, "And one back")
	for i in 200:
		s.step()
	var d: Dictionary = s.to_dict()
	t.check(d.has("letters") and (d["letters"]["couriers"] as Array).size() == 2, "save carries letters + couriers")
	var q = _copy(s)
	t.check(q != null and q.letters != null, "loaded")
	if q == null or q.letters == null:
		return
	t.check(q.state_hash() == s.state_hash(), "hash right after load")
	t.check(int(q.players[0].colony.couriers) == 1 and q.players[0].colony.population() == s.players[0].colony.population(),
		"colony.couriers rebuilt on load")
	var ok := true
	for i in 300:
		s.step()
		q.step()
		if i % 50 == 49 and s.state_hash() != q.state_hash():
			ok = false
			t.check(false, "hash diverged at tick %d" % s.tick)
			break
	t.check(ok and s.state_hash() == q.state_hash(), "save, load, continue = identical hashes")
	var c: Dictionary = q.letters.couriers[0]
	t.check(typeof(c.path) == TYPE_PACKED_INT32_ARRAY and typeof(c.agent.id) == TYPE_INT, "path and agent are ints again")

func test_letters_ledger_with_citizens(t) -> void:
	var was: bool = Sim.citizens_new_worlds
	Sim.citizens_new_worlds = true
	var s = _duo(t, 525)
	Sim.citizens_new_worlds = was
	if s == null:
		return
	var c0 = s.players[0].colony
	t.check(c0.cit != null and s.players[1].colony.cit != null, "citizens on for both")
	c0.deposit_goods(Defs.Res.FOOD, 40)
	var pop0: int = c0.population()
	_send(s, 0, 1, "Citizens' food", "food", 8)
	t.check(s.letters.couriers.size() == 1, "sent (%s)" % [_events_for(s, 0, 0)])
	if s.letters.couriers.is_empty():
		return
	t.check(_ledger(s, 0) == "" and c0.population() == pop0, "after departure: ledger %s, pop %d" % [_ledger(s, 0), c0.population()])
	for i in 60:
		s.step()
	t.check(_ledger(s, 0) == "" and _ledger(s, 1) == "", "while away: ledgers hold")
	_advance(s, s.tick + 2 * TILES * Letters.STEP_T + 30)
	t.check(s.letters.couriers.is_empty() and _ledger(s, 0) == "" and _ledger(s, 1) == "", "after the round trip: ledgers hold")
	t.check(String(s.letters.letters[0].state) == "delivered", "delivered")

func test_letters_no_letters_no_key_same_hash(t) -> void:
	var a = _duo(t, 526, false)
	var b = _duo(t, 526, false)
	if a == null or b == null:
		return
	var arr0: Array = a.state_array()
	t.check(a.letters == null and not a.to_dict().has("letters"), "no letters: null, no save key")
	_send(b, 0, 0, "to myself")   # refused: letters made lazily, still empty
	t.check(b.letters != null and not b.letters.has_state(), "a refused letter leaves letters empty")
	t.check(b.state_array() == arr0 and not b.to_dict().has("letters"), "unchanged state_array, no key")
	for i in 90:
		a.step()
		b.step()
	t.check(a.state_hash() == b.state_hash(), "the twin with an empty letters object hashes the same")

func test_letters_perf(t) -> void:
	var s = _duo(t, 527)
	if s == null:
		return
	var keep = s.letters
	s.letters = null
	for i in 60:
		s.step()
	var t0 := Time.get_ticks_usec()
	for i in 300:
		s.step()
	var none := Time.get_ticks_usec() - t0
	s.letters = keep
	for i in Letters.MAX_OUT:
		_send(s, 0, 1, "perf %d" % i)
	t.check(s.letters.couriers.size() == Letters.MAX_OUT, "3 couriers out")
	t0 = Time.get_ticks_usec()
	for i in 300:
		s.step()
	var three := Time.get_ticks_usec() - t0
	t0 = Time.get_ticks_usec()
	for i in 300:
		s.letters.step(s)   # forced every call (the gate skips most ticks): worst-case cost of one courier pass
	var raw := Time.get_ticks_usec() - t0
	print("LETTERS perf none=%.1fus/step couriers3=%.1fus/step letters.step=%.2fus/call (300 ticks each)" %
		[none / 300.0, three / 300.0, raw / 300.0])
	t.check(raw / 300.0 < 200.0, "letters.step stays cheap (%.2f us)" % (raw / 300.0))
