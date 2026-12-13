extends RefCounted
## Lane letters-sim (sim/letters.gd sim side): the "letter" / "letter_read" PLAYER commands, couriers (departure,
## travel, arrival with the gift, the walk home, storage full, PvP Hard / Chill / off, restarts), KEEP trimming,
## save / load mid-trip, the citizens ledger, and the rule that a game with no letters saves and hashes as before.
## The route always rides in the command (Commands.letter route = CourierRoute.encode(keys), home to home); the sim
## only checks and decodes it. Most tests send a synthetic route (_walk: LEAD straight steps east, then diagonal /
## straight to the recipient's home) and drive letters.step with the sim gate's own rule; one test plans the real
## CourierRoute down a carved 280-tile corridor, one runs two real colonies on seed 424242 both ways (letter, reply,
## storage full), and the save / load and perf tests run real Sim.step().

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const Letters = preload("res://sim/letters.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const AD = preload("res://sim/army/army_defs.gd")
const Rel = preload("res://sim/army/relations.gd")
const CourierRoute = preload("res://sim/courier_route.gd")
const Explore = preload("res://sim/explore.gd")

const TILES := 280   # the carved corridor: 280 straight steps east = 4480 ticks per leg
const LEAD := 60     # synthetic routes start with LEAD straight steps east (the PvP soldier stands 40 tiles out)

## A 2-player world: player 0 "Owen" from new_game, player 1 "Sam". early: sim.letters made up front.
static func _duo(t, seed: int, early := true):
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
	_dry(s)
	if early:
		s.letters = Letters.new()
	return s

## Grass over every water tile on both synthetic routes (0 -> 1 and 1 -> 0), so the v0.21 open-water gate in
## apply_letter (CourierRoute.wet_of / SWIM_RUN) sees the all-land road these tests were written for. Swim tests
## paint their own water afterwards.
static func _dry(s) -> void:
	var w = s.world
	var ww: int = Defs.WORLD_W
	if s.players.size() < 2 or s.players[0].colony == null or s.players[1].colony == null:
		return
	for pr in [[0, 1], [1, 0]]:
		var ha: Vector2i = s.players[pr[0]].colony.home
		var hb: Vector2i = s.players[pr[1]].colony.home
		var keys := _walk(ha, hb)
		var wet := CourierRoute.wet_of(w, keys)
		for i in keys.size():
			if wet[i] == 1:
				var x: int = keys[i] % ww
				var y: int = keys[i] / ww
				w.tile(x, y)            # load the chunk first: set_tile only edits cached chunks
				w.set_tile(x, y, Defs.Terrain.GRASS)

## Synthetic route keys in walking order (keys[0] = from): `lead` straight steps east, then diagonal while both
## axes differ, then straight, ending exactly on `to` (x wraps). Geometry only, like everything the sim checks.
static func _walk(from: Vector2i, to: Vector2i, lead := LEAD) -> PackedInt32Array:
	var out := PackedInt32Array()
	var x: int = from.x
	var y: int = from.y
	out.append(Defs.tkey(x, y))
	for i in lead:
		x += 1
		out.append(Defs.tkey(x, y))
	for i in CourierRoute.MAX_STEPS:
		var ddx: int = Defs.wrap_dx(to.x, posmod(x, Defs.WORLD_W))
		var ddy: int = to.y - y
		if ddx == 0 and ddy == 0:
			break
		x += signi(ddx)
		y += signi(ddy)
		out.append(Defs.tkey(x, y))
	return out

## The encoded synthetic route from by's home to to's home; "" when either has no colony or by == to.
static func _route_for(s, by: int, to: int) -> String:
	if by == to or by < 0 or to < 0 or by >= s.players.size() or to >= s.players.size():
		return ""
	var ca = s.players[by].colony
	var cb = s.players[to].colony
	if ca == null or cb == null:
		return ""
	var ha: Vector2i = ca.home
	var hb: Vector2i = cb.home
	return CourierRoute.encode(_walk(ha, hb))

## route "*" = the synthetic route (_route_for); anything else is sent as given.
static func _send(s, by: int, to: int, text: String, res := "", n := 0, route := "*") -> void:
	var rt: String = _route_for(s, by, to) if route == "*" else route
	var c := Commands.letter(s.tick, to, text, res, n, rt)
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

## Ticks the courier's current leg takes.
static func _leg_ticks(s, c: Dictionary) -> int:
	return int(s.letters.leg_end(c)) - int(c.t0)

## Clears the event ring (it keeps only the newest 20, so a size() mark stops working once full); returns 0.
static func _ev0(s) -> int:
	s.events.clear()
	s.event_to.clear()
	return 0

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
	var lc := Commands.letter(5, 1, "hi", "logs", 3, "0011")
	t.check(String(lc.get("route", "?")) == "0011" and String(Commands.letter(5, 1, "hi").get("route", "?")) == "",
		"letter carries route (default \"\")")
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
	var c1 = s.players[1].colony
	c0.deposit_goods(L, 30)
	var cases := [
		[0, "hello", "", 0, "yourself"],
		[5, "hello", "", 0, "no such player"],
		[1, "  [b][/b]  ", "", 0, "empty"],
		[1, "", "", 0, "empty"],
		[1, "   ", "logs", 0, "empty"],             # a GIFTABLE name with n 0 is no gift
		[1, "", "planks", 5, "can't be sent"],
		[1, "hello", "planks", 5, "can't be sent"],
		[1, "hello", "logs", Letters.GIFT_CAP + 1, "at most"],
		[1, "hello", "logs", -1, "at most"],
		[1, "hello", "logs", 20, "Not enough"],    # reserved below so exactly 15 logs are free
		[1, "", "logs", 16, "Not enough"],
	]
	var res0: int = int(c0.stock_reserved[L])
	c0.stock_reserved[L] = int(c0.stock[L]) - 15   # START_STOCK logs + 30: free = 15 whatever the start stock is
	for cs in cases:
		var h0: int = s.state_hash()
		var e0: int = _ev0(s)
		_send(s, 0, int(cs[0]), String(cs[1]), String(cs[2]), int(cs[3]))
		var ev := _events_for(s, 0, e0)
		t.check(s.state_hash() == h0, "refusal %s: state unchanged" % cs[4])
		t.check(ev.size() == 1 and String(ev[0]).to_lower().contains(String(cs[4]).to_lower()),
			"refusal %s: one event to the sender (%s)" % [cs[4], ev])
		t.check(s.letters.letters.is_empty() and s.letters.couriers.is_empty(), "refusal %s: no letter" % cs[4])
	c0.stock_reserved[L] = res0
	# Defeated recipient.
	s.players[1].defeated = true
	var e1: int = _ev0(s)
	var h1: int = s.state_hash()
	_send(s, 0, 1, "hello")
	t.check(s.state_hash() == h1 and _events_for(s, 0, e1).size() == 1 and String(_events_for(s, 0, e1)[0]).contains("fallen"),
		"refusal fallen: one event, nothing changed")
	s.players[1].defeated = false
	# No colonist eligible (all carrying something).
	for a in c0.agents:
		a.carry = L
	e1 = _ev0(s)
	h1 = s.state_hash()
	_send(s, 0, 1, "hello")
	t.check(s.state_hash() == h1 and String(_events_for(s, 0, e1)[0]).contains("No colonist"), "refusal no colonist free")
	for a in c0.agents:
		a.carry = -1
	# No route: empty, ending far from Sam's home, a bad char, off the map, walking the wrong way.
	var h0t: Vector2i = c0.home
	var h1t: Vector2i = c1.home
	var good := _route_for(s, 0, 1)
	t.check(good != "" and CourierRoute.check(h0t, good, h1t), "setup: the synthetic route passes check()")
	var far := CourierRoute.encode(_walk(h0t, Vector2i(posmod(h1t.x + 9, Defs.WORLD_W), h1t.y)))
	var badc := good.substr(0, 3) + "9" + good.substr(4)
	var badx := good.substr(0, 3) + "x" + good.substr(4)
	var offm := "6".repeat(h0t.y + 1)
	var wrong := CourierRoute.encode(_walk(h1t, h0t))   # Sam's route to Owen, sent by Owen
	var bad_routes := [["empty", ""], ["far", far], ["bad char 9", badc], ["bad char x", badx], ["off map", offm],
		["wrong start", wrong]]
	for br in bad_routes:
		e1 = _ev0(s)
		h1 = s.state_hash()
		_send(s, 0, 1, "hello", "", 0, String(br[1]))
		var ev2 := _events_for(s, 0, e1)
		t.check(s.state_hash() == h1 and ev2.size() == 1 and String(ev2[0]).begins_with("No land route to Sam's colony.")
			and s.letters.letters.is_empty() and s.letters.couriers.is_empty(),
			"refusal no route (%s): %s" % [String(br[0]), ev2])
	# MAX_OUT, then one colonist left.
	var n_ag: int = c0.agents.size()
	t.check(n_ag >= Letters.MAX_OUT + 1, "setup: %d colonists" % n_ag)
	for i in Letters.MAX_OUT:
		_send(s, 0, 1, "note %d" % i)
	t.check(s.letters.out_count(0) == Letters.MAX_OUT, "three couriers out (%d)" % s.letters.out_count(0))
	e1 = _ev0(s)
	h1 = s.state_hash()
	_send(s, 0, 1, "one more")
	t.check(s.state_hash() == h1 and String(_events_for(s, 0, e1)[0]).contains("already on the road"), "refusal MAX_OUT")
	# Player 1 with a single colonist.
	var stash: Array = c1.agents.slice(1)
	c1.agents.resize(1)
	e1 = _ev0(s)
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
	var want := _walk(c0.home, s.players[1].colony.home)
	t.check(int(c.leg) == 0 and int(c.t0) == s.tick and (c.path as PackedInt32Array) == want and int(c.n) == 10,
		"courier leg 0 at tick %d on the sent route's keys in walking order" % s.tick)
	t.check(CourierRoute.decode(c0.home, CourierRoute.encode(want)) == want, "decode(encode(keys)) == keys")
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
	# A grass corridor 280 steps long with water all round, the recipient's home on its last tile (route2 plans to the
	# home tile itself, which it forces open; a home 2 tiles past the corridor end would be an island of one tile).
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
	s.players[1].colony.home = Vector2i(posmod(x0 + TILES, Defs.WORLD_W), y0)
	var planned: PackedInt32Array = CourierRoute.plan(w, s.players[0].colony.home, s.players[1].colony.home)
	_send(s, 0, 1, "down the corridor", "", 0, CourierRoute.encode(planned))
	t.check(s.letters != null and s.letters.couriers.size() == 1, "the real route found the corridor (%s)" %
		[_events_for(s, 0, 0)])
	if s.letters == null or s.letters.couriers.is_empty():
		return
	var c: Dictionary = s.letters.couriers[0]
	var keys: PackedInt32Array = c.path
	t.check(keys == planned, "the courier walks exactly the planned keys")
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
	var leg: int = _leg_ticks(s, c)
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
	s.players[1].present = true   # Sam comes back online (an absent player's commands are ignored)
	_read(s, 0, [int(l.id)])
	t.check(not bool(l.read), "the sender cannot mark it read")
	_read(s, 1, [int(l.id)])
	t.check(bool(l.read) and s.letters.unread(1) == 0, "Sam read it")
	# Reply while Owen's courier walks home.
	c1.deposit_goods(Defs.Res.FOOD, 30)
	_send(s, 1, 0, "Thanks! Some food back.", "food", 5)
	t.check(s.letters.couriers.size() == 2 and s.letters.out_count(1) == 1 and s.letters.letters.size() == 2,
		"Sam's courier is out (%s)" % [_events_for(s, 1, 0)])
	if s.letters.couriers.size() != 2 or s.letters.letters.size() != 2:
		return
	var rc: Dictionary = s.letters.couriers[1]
	var r0: int = _stock(s, 0, Defs.Res.FOOD)   # Owen's courier walks home empty: only the reply adds food
	var r_at: int = int(s.letters.leg_end(rc))
	var r_home: int = r_at + _leg_ticks(s, rc)  # the walk home is the same keys reversed: same ticks
	_advance(s, t0 + 2 * leg + 1)
	t.check(s.letters.out_count(0) == 0 and _has_agent(c0, aid) and c0.agents.size() == ag0 and int(c0.couriers) == 0,
		"Owen's courier is home and back in agents")
	var homes0 := 0
	for e in _news(s, "home"):
		if int(e.from) == 0:
			homes0 += 1
	t.check(homes0 == 1, "news home (Owen's courier)")
	_advance(s, maxi(s.tick, r_at + 1))
	var reply: Dictionary = s.letters.letters[1]
	t.check(String(reply.state) == "delivered" and int(reply.got) == 5 and _stock(s, 0, Defs.Res.FOOD) == r0 + 5,
		"the reply landed with 5 food")
	t.check(s.letters.inbox(0).size() == 1 and s.letters.sent(1).size() == 1 and s.letters.visible_to(0).size() == 2,
		"Owen's inbox, Sam's sent list")
	_advance(s, maxi(s.tick, r_home + 1))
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
	var leg: int = _leg_ticks(s, c)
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
	var c: Dictionary = r[1]
	_advance(s, int(s.letters.leg_end(c)) + 1)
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
	t.check(s.letters.couriers.size() == 2, "both couriers out")
	if s.letters.couriers.size() != 2:
		return
	var sc: Dictionary = s.letters.couriers[1]
	var t0: int = s.tick
	_advance(s, t0 + 100)
	s.letters.on_restart(s, 0)
	t.check(String(s.letters.letters[0].state) == "lost" and s.letters.out_count(0) == 0, "Owen's letter lost, courier dropped")
	t.check(s.letters.out_count(1) == 1, "Sam's courier carries on to Owen's (new) colony")
	_advance(s, int(s.letters.leg_end(sc)) + 1)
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
	# Citizens: the landing party and its supplies arrive on the first step (host_colony), so step until they have.
	for i in 30:
		if c0.agents.size() > 1 and s.players[1].colony.agents.size() > 1:
			break
		s.step()
	t.check(c0.agents.size() > 1, "setup: the landing party is in (%d colonists)" % c0.agents.size())
	c0.deposit_goods(Defs.Res.FOOD, 40)
	var pop0: int = c0.population()
	_send(s, 0, 1, "Citizens' food", "food", 8)
	t.check(s.letters.couriers.size() == 1, "sent (%s)" % [_events_for(s, 0, 0)])
	if s.letters.couriers.is_empty():
		return
	var lc: Dictionary = s.letters.couriers[0]
	var lleg: int = _leg_ticks(s, lc)
	var lt0: int = int(lc.t0)
	t.check(_ledger(s, 0) == "" and c0.population() == pop0, "after departure: ledger %s, pop %d" % [_ledger(s, 0), c0.population()])
	for i in 60:
		s.step()
	t.check(_ledger(s, 0) == "" and _ledger(s, 1) == "", "while away: ledgers hold")
	_advance(s, lt0 + 2 * lleg + 30)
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

# --- gift-only letters, real two-player round trip --------------------------------------------------------

## A gift may travel without words (text "" all the way to the inbox); no words and no gift is refused.
func test_letters_gift_only_and_empty(t) -> void:
	var s = _duo(t, 528)
	if s == null:
		return
	var L := Defs.Res.LOGS
	var c0 = s.players[0].colony
	c0.deposit_goods(L, 20)
	var b1 := _stock(s, 1, L)
	var e0: int = _ev0(s)
	var h0: int = s.state_hash()
	_send(s, 0, 1, "", "", 0)
	var ev := _events_for(s, 0, e0)
	t.check(s.state_hash() == h0 and ev.size() == 1 and String(ev[0]) == "The letter is empty."
		and s.letters.letters.is_empty(), "no words, no gift: refused (%s)" % [ev])
	_send(s, 0, 1, " [b][/b] ", "logs", 5)
	t.check(s.letters.couriers.size() == 1 and s.letters.letters.size() == 1, "gift-only letter sent (%s)" %
		[_events_for(s, 0, 0)])
	if s.letters.couriers.is_empty():
		return
	var c: Dictionary = s.letters.couriers[0]
	var l: Dictionary = s.letters.letters[0]
	var want := CourierRoute.decode(c0.home, _route_for(s, 0, 1))
	t.check((c.path as PackedInt32Array) == want and want.size() >= 2, "the courier walks the decoded route")
	t.check(String(l.text) == "" and int(l.n) == 5, "gift-only: text \"\", 5 logs")
	_advance(s, int(s.letters.leg_end(c)) + 1)
	t.check(String(l.state) == "delivered" and String(l.text) == "" and int(l.got) == 5 and _stock(s, 1, L) == b1 + 5,
		"delivered with text \"\" and 5 logs (got %d)" % int(l.got))
	t.check(s.letters.inbox(1).size() == 1, "in Sam's inbox")

## Two real colonies on seed 424242 (~280 tiles apart, as tests/test_courier_route.gd real_colonies): routes
## planned with CourierRoute.plan + encode both ways, a letter with a gift, the reply, then a gift into full storage.
func test_letters_real_two_players(t) -> void:
	var s = Sim.new()
	s.new_game(424242)
	s.step()
	s.players[0].name = "Owen"
	var h0: Vector2i = s.players[0].colony.home
	var p = s.add_player("Sam", "Free Folk", 1, s.find_landing(Defs.wrap_x(h0.x + 280), h0.y))
	t.check(p != null and p.colony != null, "second colony founded")
	if p == null or p.colony == null:
		return
	var h1: Vector2i = p.colony.home
	var fwd: PackedInt32Array = CourierRoute.plan(s.world, h0, h1)
	var back: PackedInt32Array = CourierRoute.plan(s.world, h1, h0)
	var rf: String = CourierRoute.encode(fwd)
	var rb: String = CourierRoute.encode(back)
	t.check(rf != "" and rb != "" and CourierRoute.check(h0, rf, h1) and CourierRoute.check(h1, rb, h0),
		"real routes both ways (%d, %d steps)" % [rf.length(), rb.length()])
	t.check(CourierRoute.land_ok(s.world, h0, rf) == "" and CourierRoute.land_ok(s.world, h1, rb) == "",
		"host gate passes both")
	if rf == "" or rb == "":
		return
	var L := Defs.Res.LOGS
	var F := Defs.Res.FOOD
	var c0 = s.players[0].colony
	var c1 = s.players[1].colony
	c0.deposit_goods(L, 30)
	var b1 := _stock(s, 1, L)
	var e0: int = _ev0(s)
	_send(s, 0, 1, "Hello from the real road", "logs", 10, rf)
	t.check(s.letters != null and s.letters.couriers.size() == 1, "sent on the real route (%s)" %
		[_events_for(s, 0, e0)])
	if s.letters == null or s.letters.couriers.is_empty():
		return
	var c: Dictionary = s.letters.couriers[0]
	t.check((c.path as PackedInt32Array) == fwd, "the courier walks exactly the planned keys")
	var travel: int = _leg_ticks(s, c)
	_advance(s, int(s.letters.leg_end(c)) + 1)
	var l: Dictionary = s.letters.letters[0]
	var arrived := 1 if String(l.state) == "delivered" else 0
	var gift_got: int = int(l.got)
	t.check(arrived == 1 and gift_got == 10 and _stock(s, 1, L) == b1 + 10,
		"delivered with 10 logs (got %d)" % gift_got)
	# Reply on the planned route back.
	c1.deposit_goods(F, 20)
	var f0 := _stock(s, 0, F)
	e0 = _ev0(s)
	_send(s, 1, 0, "Thanks, food for the road home", "food", 5, rb)
	t.check(s.letters.out_count(1) == 1 and s.letters.letters.size() == 2, "the reply is out (%s)" %
		[_events_for(s, 1, e0)])
	if s.letters.letters.size() != 2:
		return
	var rc: Dictionary = s.letters.couriers[s.letters.couriers.size() - 1]
	t.check((rc.path as PackedInt32Array) == back, "the reply walks the planned keys back")
	_advance(s, int(s.letters.leg_end(rc)) + 1)
	var rl: Dictionary = s.letters.letters[1]
	var reply := 1 if String(rl.state) == "delivered" and int(rl.got) == 5 else 0
	t.check(reply == 1 and _stock(s, 0, F) == f0 + 5, "the reply landed with 5 food")
	# Everyone home, then a gift into Sam's full storage: room for 4, the other 6 ride home.
	_advance(s, maxi(int(s.letters.leg_end(c)), int(s.letters.leg_end(rc))) + 1)
	t.check(s.letters.couriers.is_empty(), "both couriers home")
	c1.deposit_goods(Defs.Res.STONE, maxi(0, c1.room_for(Defs.Res.STONE) - 4))
	var room: int = c1.room_for(L)
	t.check(room == 4, "setup: room for 4 logs (%d)" % room)
	_send(s, 0, 1, "", "logs", 10, rf)
	t.check(s.letters.couriers.size() == 1 and s.letters.letters.size() == 3, "gift into full storage sent")
	if s.letters.couriers.is_empty():
		return
	var gc: Dictionary = s.letters.couriers[0]
	_advance(s, int(s.letters.leg_end(gc)) + 1)
	var gl: Dictionary = s.letters.letters[2]
	var leftover: int = int(gc.n)
	t.check(String(gl.state) == "delivered" and int(gl.got) == room and leftover == 10 - room,
		"storage full: Sam kept %d, %d ride home" % [int(gl.got), leftover])
	var a0 := _stock(s, 0, L)
	_advance(s, int(s.letters.leg_end(gc)) + 1)
	t.check(s.letters.couriers.is_empty() and _stock(s, 0, L) == a0 + leftover, "the leftover is back home")
	print("LETTERS real2p len=%d travel_ticks=%d sec=%.1f arrived=%d reply=%d gift_got=%d storage_full_leftover=%d" %
		[rf.length(), travel, float(travel) / float(Defs.TICK_RATE), arrived, reply, gift_got, leftover])
	t.check(travel >= rf.length() * Letters.STEP_T and travel <= rf.length() * Letters.STEP_TD,
		"travel ticks between all-straight and all-diagonal (%d)" % travel)

## v0.21 swim: three water tiles on the road are swum (wet flags, STEP_W ticks each, reversed for the way home,
## kept through save / load); nine in a row are refused; the courier reveals the sender's map along the road and
## never another player's; its source goes when it is home.
func test_letters_swim_travel_and_reveal(t) -> void:
	var s = _duo(t, 518)
	if s == null:
		return
	var w = s.world
	var h0: Vector2i = s.players[0].colony.home
	var h1: Vector2i = s.players[1].colony.home
	var keys := _walk(h0, h1)
	# natural water on the synthetic road becomes grass (only the painted swims count), then three water tiles
	for i in range(1, keys.size() - 1):
		var p := Defs.key_tile(keys[i])
		var wanted: int = Defs.Terrain.WATER if i >= 20 and i <= 22 else -1
		if wanted < 0 and w.terrain_peek(p.x, p.y) == Defs.Terrain.WATER:
			wanted = Defs.Terrain.GRASS
		if wanted >= 0:
			w.set_tile(p.x, p.y, wanted)
	var land := 0
	for i in range(1, keys.size()):
		var a := Defs.key_tile(keys[i - 1])
		var b := Defs.key_tile(keys[i])
		land += Letters.STEP_TD if (Defs.wrap_dx(b.x, a.x) != 0 and b.y != a.y) else Letters.STEP_T
	var p1 = s.players[1].explore
	var p0 = s.players[0].explore
	_send(s, 0, 1, "across the river", "", 0, CourierRoute.encode(keys))
	t.check(s.letters.couriers.size() == 1, "a 3-tile swim is allowed: %s" % [_events_for(s, 0, 0)])
	if s.letters.couriers.is_empty():
		return
	var c: Dictionary = s.letters.couriers[0]
	var wet: PackedByteArray = c.get("wet", PackedByteArray())
	var ones := []
	for i in wet.size():
		if wet[i] == 1:
			ones.append(i)
	t.check(ones == [20, 21, 22], "wet flags on the three water tiles: %s" % [ones])
	var t0: int = int(c.t0)
	var leg: int = s.letters.leg_end(c) - t0
	t.check(leg == land + 3 * (Letters.STEP_W - Letters.STEP_T), "swim steps are slower: %d = %d + 3 x %d" % [leg, land,
		Letters.STEP_W - Letters.STEP_T])
	# mid-swim save / load keeps the flags and the hash
	_advance(s, t0 + int(s.letters.cum_of(c)[21]))
	var q = _copy(s)
	t.check(q != null and q.letters != null and (q.letters.couriers[0].get("wet", PackedByteArray()) as PackedByteArray) == wet,
		"save / load mid-swim keeps the wet flags")
	if q != null:
		t.check(q.state_hash() == s.state_hash(), "save / load mid-swim: same hash")
	# reveal: a tile half way, far from both homes
	var mid_i: int = keys.size() / 2
	var mt := Defs.key_tile(keys[mid_i])
	var st0_before: int = p0.tile_state(mt.x, mt.y)
	var st1_before: int = p1.tile_state(mt.x, mt.y)
	_advance(s, t0 + int(s.letters.cum_of(c)[mid_i]))
	t.check(s.letters.tile_at(c, s.tick) == mt, "the courier stands half way (%s vs %s)" % [s.letters.tile_at(c, s.tick), mt])
	s._enter_player(s.players[0])
	p0.reveal_now(s)
	s._enter_player(s.players[1])
	p1.reveal_now(s)
	t.check(p0.tile_state(mt.x, mt.y) == 2, "the sender sees the strip live (was %d, now %d)" % [st0_before,
		p0.tile_state(mt.x, mt.y)])
	t.check(p0.tile_state(mt.x, mt.y + Explore.CELL) == 2, "the strip has width (the next cell across)")
	t.check(p1.tile_state(mt.x, mt.y) == st1_before, "another player's map is untouched (%d -> %d)" % [st1_before,
		p1.tile_state(mt.x, mt.y)])
	t.check(p0.src_k.size() == 1 and p1.src_k.is_empty(), "one courier source, on the sender's map only")
	# home again: the source goes, the strip stays explored
	_advance(s, t0 + 2 * leg + 2)
	t.check(s.letters.couriers.is_empty(), "the courier is home")
	s._enter_player(s.players[0])
	p0.reveal_now(s)
	t.check(p0.src_k.is_empty() and p0.tile_state(mt.x, mt.y) >= 1, "home: no source, the strip stays explored (%d)" %
		p0.tile_state(mt.x, mt.y))
	# nine water tiles in a row: refused, nothing leaves
	for i in range(30, 39):
		var p := Defs.key_tile(keys[i])
		w.set_tile(p.x, p.y, Defs.Terrain.WATER)
	var e0 := _ev0(s)
	var nl: int = s.letters.letters.size()
	_send(s, 0, 1, "across the strait", "", 0, CourierRoute.encode(keys))
	var ev := _events_for(s, 0, e0)
	t.check(s.letters.couriers.is_empty() and s.letters.letters.size() == nl, "a 9-tile swim: no courier, no letter")
	t.check(ev.size() >= 1 and String(ev[ev.size() - 1]).begins_with("Too much open water between you and Sam"),
		"the refusal says why: %s" % [ev])
