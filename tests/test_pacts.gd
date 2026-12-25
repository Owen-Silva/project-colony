extends RefCounted
## Pacts (lane pacts, PROTO 9): peace and alliances between two players (sim/army/relations.gd H16, net/MP_CONTRACT.md).
## 1 every op and every refusal; 2 offers crossing; 3 break, notice, a new offer inside the notice; 4 offers run out;
## 5 save and load in each state, an old save, no hash word without a pact; 6 soldiers, buildings under siege, theft,
## turret, trap, ship, plane: each harms before, not from the accept on, not during the notice, and again after it;
## 7 gates; 8 refused attack orders (and the standing one is called off); 9 a new colony in the slot; 10 a sender can
## only speak for itself; 11 two peers in lockstep.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Commands = preload("res://sim/commands.gd")
const CA = preload("res://sim/army/commands_army.gd")
const AD = preload("res://sim/army/army_defs.gd")
const Walls = preload("res://sim/army/walls.gd")
const Rel = preload("res://sim/army/relations.gd")
const Air = preload("res://sim/army/air.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const WB = preload("res://tests/test_army_wire_b.gd")
const WT = preload("res://tests/test_army_wire_theft.gd")
const WD5 = preload("res://tests/test_army_wire_d5.gd")

const DAY := Defs.DAY_TICKS

# --- helpers ------------------------------------------------------------------------------------------------------

## A bare relations object with `n` colonies, their opening protection over at tick T0.
const T0 := Rel.PROTECTION_TICKS + 10

static func _rel(n: int):
	var r = Rel.new()
	for i in n:
		r.colony_founded(i, 0)
	return r

static func _open(s) -> void:
	for p in s.players:
		s.relations.cols[p.pid * Rel.K_N + Rel.K_PROT_UNTIL] = s.tick
	s._rel_sync()

static func _pact(s, by: int, to: int, op: String, kind: String) -> void:
	WB._apply_now(s, [WB._by(Commands.pact(0, to, op, kind), by)])

## Offer and accept, then the sync that ends every tick.
static func _make(s, kind: String) -> void:
	_pact(s, 0, 1, "offer", kind)
	_pact(s, 1, 0, "accept", kind)
	s._rel_sync()

## Moves the clock past the notice and runs the two calls Sim._step_multi makes for it.
static func _serve_notice(s) -> void:
	s.tick += Rel.PACT_NOTICE_TICKS
	s.relations.pact_step(s)
	s._rel_sync()

## Texts of the events since index `from` that player `pid` hears.
static func _heard(s, from: int, pid: int) -> Array:
	var out: Array = []
	for i in range(from, s.events.size()):
		if int(s.event_to[i]) == -1 or int(s.event_to[i]) == pid:
			out.append(String(s.events[i]))
	return out

## The faction of player `pid`'s soldiers. Never write it as a number: player 0 is 0, player 1 is 16, and 1 is the bandits.
static func _fac(pid: int) -> int:
	return AD.player_faction(pid)

static func _hpq(a, v: int) -> int:
	return int(a.hp[v]) * 1000000 + int(a.hpf[v])

## Hit points of all of player `pid`'s living soldiers.
static func _hp_of(s, pid: int) -> int:
	var f := _fac(pid)
	var tot := 0
	for u in s.army.n:
		if s.army.is_live(u) and int(s.army.faction[u]) == f:
			tot += _hpq(s.army, u)
	return tot

## One blow of u on v at the current tick: did it hurt?
static func _blow(s, u: int, v: int, tiles: int = 1) -> bool:
	var a = s.army
	a.sim = s
	a.now = s.tick
	a.ready[u] = 0
	a.hp[v] = a.hpmax[v]
	a.hpf[v] = 0
	var h0 := _hpq(a, v)
	a.strike(u, v, tiles * AD.SUB * tiles * AD.SUB, false)
	a.sim = null
	return _hpq(a, v) < h0

## harm.call() must be true at war, false from the accept on, false through the notice, true after it.
static func _all_phases(t, s, what: String, kind: String, harm: Callable) -> void:
	t.check(harm.call(), "%s / %s: harms at war (else this test proves nothing)" % [what, kind])
	_make(s, kind)
	t.check(s.relations.pact_of(0, 1) == Rel.PACT_KINDS.find(kind), "%s: the pact stands" % what)
	t.check(not harm.call(), "%s / %s: still harms after the accept" % [what, kind])
	_pact(s, 1, 0, "break", kind)
	s._rel_sync()
	t.check(not harm.call(), "%s / %s: harms during the notice" % [what, kind])
	_serve_notice(s)
	t.check(s.relations.pact_of(0, 1) == 0, "%s: the notice did not end the pact" % what)
	t.check(harm.call(), "%s / %s: does not harm again after the notice" % [what, kind])

# --- 1..4 the rules, on the relations object alone ----------------------------------------------------------------

func test_pacts_ops(t) -> void:
	var r = _rel(3)
	var n := T0
	t.check(r.pair_war(0, 1, n) and r.pacts.is_empty(), "two open colonies are at war, no pact state")
	var k0: int = r.matrix_key(n)
	for bad in [[0, 0, "offer", 1], [0, 5, "offer", 1], [0, -1, "offer", 1], [0, 1, "offer", 0], [0, 1, "offer", -1],
			[0, 1, "offer", 3], [0, 1, "accept", 1], [0, 1, "decline", 2], [0, 1, "break", 1], [0, 1, "withdraw", 1], [0, 1, "hug", 1]]:
		var e: Dictionary = r.pact(bad[0], bad[1], bad[2], bad[3], n)
		t.check(e.has("err") and r.pacts.is_empty() and r.matrix_key(n) == k0, "refused, nothing changed: %s -> %s" % [bad, e])
	# offer, decline
	t.check(r.pact(0, 1, "offer", 1, n).get("did") == "offer", "offer")
	t.check(r.offer_of(0, 1) == 1 and r.offer_of(1, 0) == 0 and r.offer_left(0, 1, n) == Rel.PACT_OFFER_TICKS, "the offer stands one way")
	t.check(r.pair_war(0, 1, n) and r.matrix_key(n) == k0, "an offer alone changes nothing")
	t.check(r.pact(0, 1, "offer", 1, n).has("err"), "the same offer twice")
	t.check(r.pact(0, 1, "accept", 1, n).has("err"), "nobody accepts their own offer")
	t.check(r.pact(1, 0, "accept", 2, n).has("err"), "accepting a kind that was not offered")
	t.check(r.pact(2, 0, "accept", 1, n).has("err") and r.pact(2, 1, "accept", 1, n).has("err"), "a third player accepts nothing")
	t.check(r.pact(1, 0, "decline", 1, n).get("did") == "decline" and r.pacts.is_empty(), "declined: no state left")
	# one open offer per direction: the other kind replaces it
	r.pact(0, 1, "offer", 1, n)
	r.pact(0, 1, "offer", 2, n)
	t.check(r.offer_of(0, 1) == 2, "a second offer replaces the first")
	# withdraw
	t.check(r.pact(0, 1, "break", 2, n).has("err") and r.offer_of(0, 1) == 2, "break needs a pact: the offer stands")
	t.check(r.pact(1, 0, "withdraw", 2, n).has("err") and r.pact(0, 1, "withdraw", 1, n).has("err") and r.offer_of(0, 1) == 2,
		"nobody takes back another player's offer, or a kind that was not offered")
	t.check(r.pact(0, 1, "withdraw", 2, n).get("did") == "withdraw" and r.pacts.is_empty(), "taken back before the accept: no state left")
	# accept
	r.pact(0, 1, "offer", 1, n)
	t.check(r.pact(1, 0, "accept", 1, n).get("did") == "accept" and r.pact_of(0, 1) == 1 and r.pact_of(1, 0) == 1, "peace, both ways")
	t.check(not r.pair_war(0, 1, n) and not r.hostile(_fac(1), _fac(0), n) and not r.hostile(_fac(0), _fac(1), n), "no war")
	t.check(not r.can_damage(0, 1, n) and not r.can_damage(1, 0, n) and not r.can_rob(0, 1, n) and not r.can_rob(1, 0, n), "no harm, no robbery")
	t.check(r.pair_war(0, 2, n) and r.pair_war(1, 2, n), "the third player is still at war with both")
	t.check(r.matrix_key(n) != k0 and r.matrix_key(n) != 0, "matrix_key moves on the accept")
	t.check(r.pact(0, 1, "offer", 1, n).has("err"), "already at peace")
	# peace up to alliance
	r.pact(1, 0, "offer", 2, n)
	var k1: int = r.matrix_key(n)
	t.check(r.pact_of(0, 1) == 1, "peace holds while an alliance is on offer")
	r.pact(0, 1, "accept", 2, n)
	t.check(r.pact_of(0, 1) == 2 and r.matrix_key(n) != k1, "peace became an alliance and the key moved")
	# every pair has its own bits in the key
	var seen := {}
	for a in 3:
		for b in range(a + 1, 3):
			for k in [1, 2]:
				var q = _rel(3)
				q.pact(a, b, "offer", k, n)
				q.pact(b, a, "accept", k, n)
				seen[q.matrix_key(n)] = true
	t.check(seen.size() == 6, "six different pacts, %d keys" % seen.size())

func test_pacts_crossing_offers(t) -> void:
	for k in [1, 2]:
		var r = _rel(2)
		r.pact(0, 1, "offer", k, T0)
		t.check(r.pact(1, 0, "offer", k, T0).get("did") == "accept" and r.pact_of(0, 1) == k, "both offered kind %d: a pact" % k)
		t.check(r.offer_of(0, 1) == 0 and r.offer_of(1, 0) == 0, "no offer left over")
	var q = _rel(2)
	q.pact(0, 1, "offer", 1, T0)
	q.pact(1, 0, "offer", 2, T0)
	t.check(q.pact_of(0, 1) == 0 and q.offer_of(0, 1) == 1 and q.offer_of(1, 0) == 2, "different kinds: both offers stand")
	q.pact(0, 1, "accept", 2, T0)
	t.check(q.pact_of(0, 1) == 2 and q.offer_of(0, 1) == 0, "an accept clears both offers")

## "Take back" pressed while the other side accepts: whichever runs first, no brand-new pact goes on notice.
func test_pacts_withdraw_race(t) -> void:
	for kind in ["peace", "ally"]:
		for first in ["accept", "withdraw"]:
			var w := WB._duo(t, WB.SEED_B)
			if w.is_empty():
				return
			var s = w[0]
			s.step()
			_open(s)
			var acc := WB._by(Commands.pact(0, 0, "accept", kind), 1)
			var back := WB._by(Commands.pact(0, 1, "withdraw", kind), 0)
			var from: int = s.events.size()
			WB._apply_now(s, [WB._by(Commands.pact(0, 1, "offer", kind), 0)] + ([acc, back] if first == "accept" else [back, acc]))
			s._rel_sync()
			var k: int = s.relations.pact_of(0, 1)
			var mine := _heard(s, from, 0)
			var theirs := _heard(s, from, 1)
			var what := "%s, %s first" % [kind, first]
			t.check(k == (Rel.PACT_KINDS.find(kind) if first == "accept" else 0), "%s: pact %d" % [what, k])
			t.check(s.relations.pact_left(0, 1, s.tick) == 0 and s.relations.pact_breaker(0, 1) == -1, "%s: nothing on notice" % what)
			t.check(s.relations.offer_of(0, 1) == 0 and s.relations.offer_of(1, 0) == 0, "%s: no offer left" % what)
			t.check(not str(mine + theirs).contains("broke"), "%s: nobody is told of a break: %s" % [what, mine + theirs])
			if first == "accept":
				var no := "Can't do that: there is no open offer to take back."
				t.check(mine.has(no) and not theirs.has(no), "%s: only the sender hears the refusal: %s" % [what, mine])

func test_pacts_break_and_notice(t) -> void:
	for by in [0, 1]:
		var o: int = 1 - by
		var r = _rel(2)
		r.pact(0, 1, "offer", 1, T0)
		r.pact(1, 0, "accept", 1, T0)
		var k1: int = r.matrix_key(T0)
		t.check(r.pact(by, o, "break", 1, T0 + 5).get("did") == "break", "%d breaks" % by)
		t.check(r.pact_breaker(0, 1) == by and r.pact_left(0, 1, T0 + 5) == Rel.PACT_NOTICE_TICKS, "one day of notice")
		t.check(r.pact(by, o, "break", 1, T0 + 6).has("err") and r.pact(o, by, "break", 1, T0 + 6).has("err"), "breaking twice moves nothing")
		t.check(r.pact(by, o, "accept", 1, T0 + 6).has("err") and r.pact(o, by, "decline", 1, T0 + 6).has("err")
			and r.pact_left(0, 1, T0 + 6) == Rel.PACT_NOTICE_TICKS - 1, "nobody calls the notice off alone")
		var last: int = T0 + 5 + Rel.PACT_NOTICE_TICKS - 1
		t.check(r.pact_tick(last).is_empty() and not r.pair_war(0, 1, last) and r.matrix_key(last) == k1, "in force to the last tick")
		var ev: PackedInt32Array = r.pact_tick(last + 1)
		t.check(ev == PackedInt32Array([2, 0, 1, 1]) and r.pair_war(0, 1, last + 1), "then war again (%s)" % ev)
		t.check(r.matrix_key(last + 1) != k1 and r.pacts.is_empty(), "the key moved and no state is left")
	# a new accepted offer inside the notice ends the notice, and it takes both
	var q = _rel(2)
	q.pact(0, 1, "offer", 2, T0)
	q.pact(1, 0, "accept", 2, T0)
	q.pact(0, 1, "break", 2, T0)
	q.pact(0, 1, "offer", 2, T0 + 100)
	t.check(q.pact_left(0, 1, T0 + 100) > 0, "an offer alone does not stop the notice")
	q.pact(1, 0, "accept", 2, T0 + 200)
	t.check(q.pact_of(0, 1) == 2 and q.pact_left(0, 1, T0 + 200) == 0, "accepted: the alliance stands with no end")
	t.check(q.pact_tick(T0 + 3 * DAY).is_empty() and q.pact_of(0, 1) == 2, "and holds")

func test_pacts_offer_runs_out(t) -> void:
	var r = _rel(3)
	r.pact(0, 1, "offer", 1, T0)
	r.pact(2, 1, "offer", 2, T0 + 50)
	t.check(r.pact_tick(T0 + Rel.PACT_OFFER_TICKS - 1).is_empty(), "stands to its last tick")
	t.check(r.pact_tick(T0 + Rel.PACT_OFFER_TICKS) == PackedInt32Array([1, 0, 1, 1]), "runs out after a day")
	t.check(r.pact(1, 0, "accept", 1, T0 + Rel.PACT_OFFER_TICKS).has("err"), "too late to accept")
	t.check(r.offer_of(2, 1) == 2, "the later offer still stands")
	t.check(r.pact_tick(T0 + 50 + Rel.PACT_OFFER_TICKS) == PackedInt32Array([1, 2, 1, 2]) and r.pacts.is_empty(), "then it goes too")

# --- 5 save and load ----------------------------------------------------------------------------------------------

func test_pacts_save_load(t) -> void:
	var w := WB._duo(t, WB.SEED_B)
	if w.is_empty():
		return
	var s = w[0]
	for i in 5:
		s.step()
	_open(s)
	var h0: int = s.state_hash()
	var c0: PackedInt32Array = s.relations.canonical()
	t.check(not s.to_dict().get("relations", {}).has("pacts"), "no pact: no key in the save")
	for st in ["offer", "peace", "ally offer on peace", "ally", "notice"]:
		match st:
			"offer": _pact(s, 0, 1, "offer", "peace")
			"peace": _pact(s, 1, 0, "accept", "peace")
			"ally offer on peace": _pact(s, 1, 0, "offer", "ally")
			"ally": _pact(s, 0, 1, "accept", "ally")
			"notice": _pact(s, 1, 0, "break", "ally")
		s._rel_sync()
		t.check(s.state_hash() != h0, "%s: hashed" % st)
		var q = WB._roundtrip(t, s, st)
		t.check(q.relations.pacts == s.relations.pacts, "%s: the same after a load" % st)
		t.check(q.relations.pact_left(0, 1, q.tick) == s.relations.pact_left(0, 1, s.tick), "%s: the same time left" % st)
		q._rel_sync()
		t.check(q._rel_key == s._rel_key and q.army.HOS == s.army.HOS, "%s: the same war table" % st)
		for i in 2:
			t.check(q.players[i].colony.walls.friend_mask == s.players[i].colony.walls.friend_mask
				and q.players[i].colony.walls.shut_mask == s.players[i].colony.walls.shut_mask, "%s: the same gates" % st)
		for i in 5:
			s.step()
			q.step()
		t.check(q.state_hash() == s.state_hash(), "%s: the loaded game runs on the same" % st)
	# all of it gone: the relations words are those of a world that never had one
	s.relations.clear_pacts(1)
	t.check(s.relations.canonical() == c0 and not s.to_dict().get("relations", {}).has("pacts"), "cleared: nothing hashed or saved")

## Two players agree, a third has no town here and leaves the game. His clock columns are hashed as soon as anybody has fought:
## a machine that joins now must have them as the one that goes on running, not wiped by the load.
func test_pacts_a_load_keeps_the_clocks(t) -> void:
	var r = _rel(2)
	r.pvp_seen = true
	r.pact(0, 1, "offer", Rel.PACT_PEACE, T0)
	r.pact(1, 0, "accept", Rel.PACT_PEACE, T0)
	r.set_presence(2, false, T0 + 50)
	t.check(r.pact_of(0, 1) == Rel.PACT_PEACE and r.hashed() and r.cols[2 * Rel.K_N + Rel.K_ONLINE] == 0, "setup: a peace, hashed, the third is away")
	var q = Rel.new()
	q.from_dict(r.to_dict())
	t.check(q.canonical() == r.canonical(), "the same after a load")
	for x in [r, q]:
		x.clear_pacts(0)
	t.check(q.canonical() == r.canonical() and r.pact_of(0, 1) == 0, "and when the peace is over")

func test_pacts_old_save_and_single_player(t) -> void:
	var s = Sim.new()
	s.new_game(WB.SEED_B)
	var h0: int = s.state_hash()
	_pact(s, 0, 0, "offer", "peace")
	_pact(s, 0, 1, "offer", "peace")
	t.check(s.state_hash() == h0 and s.relations.pacts.is_empty(), "single player: refused, the hash does not move")
	var w := WB._duo(t, WB.SEED_B)
	if w.is_empty():
		return
	var d = w[0]
	d.step()
	_open(d)
	_make(d, "peace")
	var js: Dictionary = JSON.parse_string(JSON.stringify(d.relations.to_dict()))
	js.erase("pacts")   # what a build before pacts wrote
	var r = Rel.new()
	r.from_dict(js)
	t.check(r.pacts.is_empty() and r.pact_of(0, 1) == 0 and r.pair_war(0, 1, d.tick + Rel.PROTECTION_TICKS), "a save from before pacts loads as war")

# --- 6 nothing harms a partner ------------------------------------------------------------------------------------

func test_pacts_stop_soldiers_ships_planes(t) -> void:
	for kind in ["peace", "ally"]:
		var w := WB._duo(t, WB.SEED_B)
		if w.is_empty():
			return
		var s = w[0]
		s.step()
		_open(s)
		var h: Vector2i = s.players[0].colony.home
		var rows := {}
		for unit in ["militia", "patrol_boat", "fighter", "bomber"]:
			rows[unit] = s.army.spawn(unit, AD.player_faction(0), h.x * AD.SUB, (h.y + 6) * AD.SUB)
		var foe: int = s.army.spawn("militia", AD.player_faction(1), (h.x + 1) * AD.SUB, (h.y + 6) * AD.SUB)
		var sea: int = s.army.spawn("patrol_boat", AD.player_faction(1), (h.x + 1) * AD.SUB, (h.y + 6) * AD.SUB)
		for u in [rows["fighter"], rows["bomber"]]:
			s.army.gx[u] = s.army.x[foe]     # ordered to strike right where the soldier stands
			s.army.gy[u] = s.army.y[foe]
		var war := func() -> Array:
			return [_blow(s, rows["militia"], foe), _blow(s, rows["patrol_boat"], sea, 2), _blow(s, rows["patrol_boat"], foe, 2),
				Air._victim_ok(s.army, rows["fighter"], foe, Air.OP_STRIKE), Air._victim_ok(s.army, rows["bomber"], foe, Air.OP_STRIKE),
				WB._hos(s, _fac(0), _fac(1)) == 1 and WB._hos(s, _fac(1), _fac(0)) == 1 and WB._hosm_bit(s, _fac(0), _fac(1)) == 1]
		t.check(not war.call().has(false), "%s: every one harms at war: %s" % [kind, war.call()])
		_make(s, kind)
		t.check(not war.call().has(true), "%s: none harms from the accept on: %s" % [kind, war.call()])
		_pact(s, 0, 1, "break", kind)
		s._rel_sync()
		t.check(not war.call().has(true), "%s: none during the notice: %s" % [kind, war.call()])
		_serve_notice(s)
		t.check(not war.call().has(false), "%s: all again after it: %s" % [kind, war.call()])

## A bomb or shell already in the air when the pact is made does nothing where it lands. The soldier is held on the
## spot aimed at: left alone at war it runs at the mortar and is out of the blast before the shells come down.
func test_pacts_shell_in_flight(t) -> void:
	for pact_on in [false, true]:
		var w := WB._duo(t, WB.SEED_B)
		if w.is_empty():
			return
		var s = w[0]
		s.step()
		_open(s)
		var h: Vector2i = s.players[0].colony.home
		var g: int = s.army.spawn("mortar", AD.player_faction(0), h.x * AD.SUB, (h.y + 6) * AD.SUB)
		var foe: int = s.army.spawn("militia", AD.player_faction(1), (h.x + 7) * AD.SUB, (h.y + 6) * AD.SUB)
		t.check(g >= 0 and foe >= 0, "setup")
		var a = s.army
		a.sim = s
		a.now = s.tick
		var d2 := 49 * AD.SUB * AD.SUB
		for i in 12:
			a.ready[g] = 0
			a._fire_shell(g, foe, d2)
		a.sim = null
		if pact_on:
			_make(s, "peace")
		var h0 := _hpq(a, foe)
		var low := h0
		var px: int = a.x[foe]
		var py: int = a.y[foe]
		t.check(a.shells_n == 12, "all 12 are in the air: %d" % a.shells_n)
		for i in 90:
			s.step()
			if not a.is_live(foe):
				low = 0
				break
			low = mini(low, _hpq(a, foe))
			if a.shells_n == 0:
				break
			a.x[foe] = px
			a.y[foe] = py
		t.check(a.shells_n == 0 or low == 0, "they came down")
		t.check((low < h0) != pact_on, "12 shells in the air, pact %s: from %d to %d" % [pact_on, h0, low])

## Two squads of soldiers beside each other. They stand on guard: a player's squad starts a fight with another player
## only on an attack, engage, guard or blockade order (orders_army.gd pvp_intent), so two squads without an order stand
## side by side for ever, also at war. The guard order outlives the pact, so the same two squads fight again after it.
func test_pacts_live_fight_stops(t) -> void:
	var w := WB._duo(t, WB.SEED_B)
	if w.is_empty():
		return
	var s = w[0]
	s.step()
	_open(s)
	var h: Vector2i = s.players[0].colony.home
	var at: Vector2i = s._raid_spawn_tile(h.x, h.y + 10)
	WB._apply_now(s, [CA.army_spawn(0, "militia", AD.player_faction(0), at.x, at.y, 8), CA.army_spawn(0, "militia", AD.player_faction(1), at.x + 3, at.y, 8)])
	for pid in 2:
		WB._apply_now(s, [WB._by(CA.army_order(0, [WT._squad_of(s, _fac(pid))], "guard", at.x + 3 * pid, at.y), pid)])
	var h0 := _hp_of(s, 1)
	var ticks := 0
	while _hp_of(s, 1) >= h0 and ticks < 400:
		s.step()
		ticks += 1
	t.check(ticks < 400, "two squads on guard fight at war (%d ticks)" % ticks)
	_pact(s, 1, 0, "offer", "peace")
	_pact(s, 0, 1, "accept", "peace")
	var a0 := _hp_of(s, 0)
	var b0 := _hp_of(s, 1)
	var worst := 0
	for i in 200:
		s.step()
		worst = mini(worst, mini(_hp_of(s, 0) - a0, _hp_of(s, 1) - b0))
	t.check(worst == 0, "no one lost a hit point in 200 ticks after the accept (%d)" % worst)
	_pact(s, 1, 0, "break", "peace")
	s.tick += Rel.PACT_NOTICE_TICKS - 20     # (jump over most of the notice)
	var seen: int = s.events.size()
	a0 = _hp_of(s, 0)
	b0 = _hp_of(s, 1)
	for i in 18:
		s.step()
	t.check(s.relations.pact_of(0, 1) == 1 and _hp_of(s, 0) >= a0 and _hp_of(s, 1) >= b0, "quiet to the end of the notice")
	for i in 400:
		s.step()
	t.check(s.relations.pact_of(0, 1) == 0 and (_hp_of(s, 1) < b0 or _hp_of(s, 0) < a0), "and they fight again after it")
	t.check(_heard(s, seen, 0).any(func(m): return String(m).ends_with("is over.")), "everyone hears that it is over")

func test_pacts_stop_theft(t) -> void:
	for kind in ["peace", "ally"]:
		var w := WT._theft_world(t, true)
		if w.is_empty():
			return
		var s = w[0]
		s._rel_sync()
		# read from the stock itself: the counter in the pair's row starts again at 0 with every new assault
		_all_phases(t, s, "theft", kind, func() -> bool:
			WT._set_stock(s.players[1].colony, {0: 2000, 1: 2000})
			var b: int = s.players[1].colony.stock_total()
			s._rel_rob()
			return s.players[1].colony.stock_total() < b)

func test_pacts_stop_siege(t) -> void:
	for kind in ["peace", "ally"]:
		var w := WD5._siege_world(t, Defs.Difficulty.HARD, true, 2)
		if w.is_empty():
			return
		var s = w[0]
		s._rel_sync()
		_all_phases(t, s, "siege", kind, func() -> bool:
			var b := WD5._dmg_sum(s)
			s._rel_siege()
			return WD5._dmg_sum(s) > b)

## Player 1's turret and spike trap, a soldier of player 0 in reach. The turret test drives the table through
## matrix_key alone (_rel_sync does nothing when the key did not move), so a pact edge missing from the key fails here.
func test_pacts_stop_turret_and_trap(t) -> void:
	for kind in ["peace", "ally"]:
		var w := WB._duo(t, WB.SEED_B)
		if w.is_empty():
			return
		var s = w[0]
		var c1 = s.players[1].colony
		s.step()
		_open(s)
		var at := WB._free_run(s, c1, 6)
		t.check(at.x >= 0, "a free run")
		if at.x < 0:
			return
		t.check(c1.walls.place(at.x, at.y, Walls.TURRET, AD.player_faction(1), 1) == "", "turret piece")
		s._walls_view()
		var d = s.defences
		t.check(d.add_turret(at.x, at.y, 1, s.tick, true) == "", "turret gun")
		var v: int = s.army.spawn("militia", AD.player_faction(0), (at.x + 3) * AD.SUB + AD.SUB / 2, at.y * AD.SUB + AD.SUB / 2)
		var fire := func() -> bool:
			var rounds: int = d.turret_ammo(at.x, at.y)     # (they live in the supply table: count what it fires)
			var tot := 0
			for i in 60:
				s.army.hp[v] = s.army.hpmax[v]
				s.army.hpf[v] = 0
				s.army.sim = s
				s.army.now = s.tick + i
				d.tick(s.tick + i)
				s.army.sim = null
				tot += s.army.hpmax[v] * 1000000 - _hpq(s.army, v)
			s.tick += 60
			s.relations.pact_step(s)
			s._rel_sync()
			var fired: bool = d.turret_ammo(at.x, at.y) < rounds
			t.check(rounds > 0 and fired == (tot > 0), "%d rounds before, %d after, damage %d" % [rounds, d.turret_ammo(at.x, at.y), tot])
			return tot > 0
		_all_phases(t, s, "turret", kind, fire)
		s.army.kill(v)
		var tx: int = at.x + 5
		t.check(d.add_trap(tx, at.y, 1, s.tick) == "", "trap")
		var u: int = s.army.spawn("militia", AD.player_faction(0), tx * AD.SUB + AD.SUB / 2, at.y * AD.SUB + AD.SUB / 2)
		var i_t: int = d.r_key.find(d.tkey(tx, at.y))
		var trap := func() -> bool:
			d.r_armed[i_t] = 1
			d.r_hp[i_t] = 1000000
			d.r_next[i_t] = s.tick
			s.army.hp[u] = s.army.hpmax[u]
			s.army.hpf[u] = 0
			for i in 60:
				s.army.sim = s
				s.army.now = s.tick + i
				d.tick(s.tick + i)
				s.army.sim = null
			s.tick += 60
			s.relations.pact_step(s)
			s._rel_sync()
			var hurt: bool = _hpq(s.army, u) < s.army.hpmax[u] * 1000000
			t.check(hurt == (d.r_armed[i_t] == 0), "a trap that did not spring stays armed")
			return hurt
		_all_phases(t, s, "trap", kind, trap)

## A wall piece of a partner takes nothing. Played on Hard: on Chill a colony with three buildings or fewer takes no
## building damage from another player at all, war or not (relations.gd building_damage).
func test_pacts_stop_wall_damage(t) -> void:
	for kind in ["peace", "ally"]:
		var w := WB._duo(t, WB.SEED_B)
		if w.is_empty():
			return
		var s = w[0]
		var c1 = s.players[1].colony
		s.step()
		_open(s)
		var at := WB._free_run(s, c1, 2)
		s._set_difficulty(Defs.Difficulty.HARD)
		t.check(c1.walls.place(at.x, at.y, Walls.GATE, AD.player_faction(1), 1) == "", "gate piece")
		s._walls_view()
		var u: int = s.army.spawn("militia", AD.player_faction(0), at.x * AD.SUB + AD.SUB / 2, (at.y + 1) * AD.SUB + AD.SUB / 2)
		_all_phases(t, s, "wall", kind, func() -> bool:
			var a = s.army
			var b: int = c1.walls.hp_at(at.x, at.y)
			a.sim = s
			a.now = s.tick
			for i in 3:
				a.ready[u] = 0
				a.strike_wall(u, at.x, at.y)
			a.sim = null
			return c1.walls.hp_at(at.x, at.y) < b)

# --- 7 gates ------------------------------------------------------------------------------------------------------

func test_pacts_gates(t) -> void:
	var w := WB._duo(t, WB.SEED_B)
	if w.is_empty():
		return
	var s = w[0]
	var c1 = s.players[1].colony
	s.step()
	_open(s)
	var at := WB._free_run(s, c1, 2)
	t.check(c1.walls.place(at.x, at.y, Walls.GATE, AD.player_faction(1), 1) == "", "gate piece")
	s._walls_view()
	var f0 := AD.player_faction(0)
	var f1 := AD.player_faction(1)
	var ways := func(f: int) -> Array:
		return [c1.walls.blocks_move(at.x, at.y, f), not c1.walls.passable(at.x, at.y, f, s.army.HOS),
			s.army.los.walls.blocks_move(at.x, at.y, f), s.army.los.enter_info(at.x, at.y, at.x, at.y + 1, f) < 0]
	t.check(ways.call(f1) == [false, false, false, false], "the owner walks through: %s" % [ways.call(f1)])
	t.check(ways.call(f0) == [true, true, true, true], "war: shut: %s" % [ways.call(f0)])
	_make(s, "peace")
	t.check(ways.call(f0) == [true, true, true, true], "peace: still shut: %s" % [ways.call(f0)])
	_make(s, "ally")
	t.check(ways.call(f0) == [false, false, false, false], "ally: open: %s" % [ways.call(f0)])
	c1.walls.set_locked(at.x, at.y, true)
	t.check(ways.call(f0) == [true, true, true, true], "a locked gate is shut to an ally too: %s" % [ways.call(f0)])
	c1.walls.set_locked(at.x, at.y, false)
	_pact(s, 1, 0, "break", "ally")
	s._rel_sync()
	t.check(ways.call(f0) == [false, false, false, false], "open during the notice")
	_serve_notice(s)
	t.check(ways.call(f0) == [true, true, true, true], "shut again after it: %s" % [ways.call(f0)])

## Painted open ground beside Sam's town with an 11 tile wall of his and his gate in its middle, Alex's tank below it
## (off the gate, so it needs a searched path) ordered above it, allied, its path through the gate found, and the
## alliance called off: it ends in `left` ticks. {} when the set-up failed (checked).
static func _tank_at_gate(t, left: int) -> Dictionary:
	var w := WB._duo(t, WB.SEED_B)
	if w.is_empty():
		return {}
	var s = w[0]
	s.step()
	_open(s)
	var c1 = s.players[1].colony
	var g := Vector2i(posmod(c1.home.x + 60, Defs.WORLD_W), c1.home.y)
	for dy in range(-9, 10):
		for dx in range(-9, 10):
			s.world.set_tile(posmod(g.x + dx, Defs.WORLD_W), g.y + dy, Defs.Terrain.GRASS)
	for dx in range(-5, 6):
		var why: String = c1.walls.place(posmod(g.x + dx, Defs.WORLD_W), g.y, Walls.STONE_GATE if dx == 0 else "stone_wall", AD.player_faction(1), 1)
		t.check(why == "", "wall piece %d: %s" % [dx, why])
	s._walls_view()
	_make(s, "ally")
	var f0 := AD.player_faction(0)
	var sq: int = s.army.squads.create(f0)
	var u: int = s.army.spawn("light_tank", f0, posmod(g.x - 2, Defs.WORLD_W) * AD.SUB + AD.SUB / 2, (g.y + 4) * AD.SUB + AD.SUB / 2, sq)
	s.army.set_order(sq, AD.Op.MOVE, posmod(g.x - 2, Defs.WORLD_W), g.y - 4)
	_pact(s, 1, 0, "break", "ally")
	var gk := Defs.tkey(g.x, g.y)
	for i in 300:
		s.step()
		if _path_has(s, gk):
			break
	t.check(_path_has(s, gk) and s.army.y[u] >> 8 > g.y, "the tank below the wall has a path through the ally's gate")
	s.relations.pacts[Rel._sr(0, 1) + Rel.S_END] = s.tick + left
	s.relations._pact_derive()
	return {"s": s, "u": u, "g": g, "gk": gk}

static func _path_has(s, tk: int) -> bool:
	for o in s.army.veh.paths:
		var p: PackedInt32Array = s.army.veh.paths[o]
		if p.slice(5, 5 + p[4]).has(tk):
			return true
	return false

## The alliance ends while a tank is on its way through the ally's gate: it looks for another way instead of pushing
## at the shut gate for ever.
func test_pacts_tank_path_gate_shuts(t) -> void:
	var d := _tank_at_gate(t, 2)
	if d.is_empty():
		return
	var s = d.s
	var over := -1
	for i in 1500:
		s.step()
		if s.army.y[d.u] >> 8 <= d.g.y - 3:
			over = i
			break
	t.check(s.relations.pact_of(0, 1) == 0, "the alliance is over")
	t.check(not _path_has(s, d.gk), "no stored path crosses the shut gate")
	t.check(over >= 0, "the tank went round the wall (at %d, %d from the gate after 1500 ticks)" % [(s.army.x[d.u] >> 8) - d.g.x, (s.army.y[d.u] >> 8) - d.g.y])

## A player who joins (loads the host's world) just before the alliance ends, in the very tick, and just after: every
## machine drops and searches the same paths. Then the same with the pacts gone late in a tick (a colony lost its
## slot after the tick's _rel_sync), where a joiner's first sync sees the new table before the host's does.
func test_pacts_tank_path_joiners(t) -> void:
	for late in [false, true]:
		var d := _tank_at_gate(t, 100000 if late else 4)
		if d.is_empty():
			return
		var s = d.s
		var peers: Array = []
		var bad := ""
		for i in 400:
			if i in [0, 3, 4, 5, 30]:
				peers.append([i, WB._roundtrip(t, s, "joins at step %d" % i)])
			s.step()
			for p in peers:
				p[1].step()
			if late and i == 3:
				s.relations.clear_pacts(1)
				for p in peers:
					p[1].relations.clear_pacts(1)
			if i < 40 or i % 20 == 0:
				var h: int = s.state_hash()
				for p in peers:
					if p[1].state_hash() != h and bad == "":
						bad = "joined at step %d, differs after step %d" % [p[0], i]
			if bad != "":
				break
		t.check(bad == "" and peers.size() == 5, "late=%s: every joiner keeps the host's hash (%s)" % [late, bad])
		t.check(s.relations.pact_of(0, 1) == 0 and not _path_has(s, d.gk), "late=%s: the alliance is over and no path crosses the gate" % late)

# --- 8 orders -----------------------------------------------------------------------------------------------------

func test_pacts_refuse_attack_orders(t) -> void:
	var w := WB._duo(t, WB.SEED_B)
	if w.is_empty():
		return
	var s = w[0]
	s.players[0].name = "Alex"
	s.step()
	_open(s)
	var h: Vector2i = s.players[0].colony.home
	var at: Vector2i = s._raid_spawn_tile(h.x, h.y + 10)
	WB._apply_now(s, [CA.army_spawn(0, "militia", _fac(0), at.x, at.y, 4), CA.army_spawn(0, "militia", _fac(1), at.x + 12, at.y, 4)])
	var sq := WT._squad_of(s, _fac(0))
	var foe: int = s.army.squads.members[WT._squad_of(s, _fac(1))][0]
	WB._apply_now(s, [WB._by(CA.army_order(0, [sq], "attack", -1, -1, -1, -1, foe), 0)])
	t.check(int(s.army.squads.op[sq]) == AD.Op.ATTACK, "at war the attack order is taken")
	_make(s, "peace")
	t.check(int(s.army.squads.op[sq]) != AD.Op.ATTACK, "the accept calls the attack off")
	var hut = s.players[1].colony.buildings[0]
	var tries := [CA.army_order(0, [sq], "attack", -1, -1, -1, -1, foe), CA.army_order(0, [sq], "engage", int(hut.x), int(hut.y)),
		CA.army_order(0, [sq], "fire_area", int(hut.x), int(hut.y)), CA.air_order(0, sq, "strike", int(hut.x), int(hut.y))]
	for st in [["You have a peace with Sam. Break it first.", ""], ["You are allied with Sam. Break it first.", "ally"],
			["Your alliance with Sam has not ended yet.", "break"]]:
		if st[1] == "ally":
			_make(s, "ally")
		elif st[1] == "break":
			_pact(s, 0, 1, "break", "ally")
		for c in tries:
			var from: int = s.events.size()
			var op0: int = s.army.squads.op[sq]
			WB._apply_now(s, [WB._by(c.duplicate(true), 0)])
			t.check(_heard(s, from, 0) == [st[0]] and _heard(s, from, 1).is_empty(), "%s %s: %s" % [c.type, c.op, _heard(s, from, 0)])
			t.check(int(s.army.squads.op[sq]) == op0, "the squad keeps its order")
	# orders that harm no one still pass
	t.check(s.relations.pact_refusal(s, 0, CA.army_order(0, [sq], "move", int(hut.x), int(hut.y))) == "", "a move to a partner's town is fine")
	t.check(s.relations.pact_refusal(s, 0, CA.army_order(0, [sq], "engage", at.x, at.y)) == "", "open ground is fine")
	_serve_notice(s)
	WB._apply_now(s, [WB._by(tries[0].duplicate(true), 0)])
	t.check(int(s.army.squads.op[sq]) == AD.Op.ATTACK, "after the notice the attack order is taken again")

## A barrage is never queued: asked for with "queue" it starts at once and drops the orders before it, so no pact can find
## one waiting. On a partner's town it is called off; on open ground it goes on, and what stands there is not hurt.
func test_pacts_area_fire(t) -> void:
	for kind in ["peace", "ally"]:
		var w := WB._duo(t, WB.SEED_B)
		if w.is_empty():
			return
		var s = w[0]
		s.step()
		_open(s)
		var a = s.army
		var h: Vector2i = s.players[0].colony.home
		var at: Vector2i = s._raid_spawn_tile(h.x, h.y + 10)
		WB._apply_now(s, [CA.army_spawn(0, "mortar", _fac(0), at.x, at.y, 2)])
		var sq := WT._squad_of(s, _fac(0))
		t.check(sq >= 0, "a mortar squad")
		if sq < 0:
			return
		var hut = s.players[1].colony.buildings[0]
		var town := CA.army_order(0, [sq], "fire_area", int(hut.x), int(hut.y))
		town["q"] = true
		WB._apply_now(s, [WB._by(CA.army_order(0, [sq], "move", at.x + 2, at.y), 0), WB._by(town, 0)])
		t.check(int(a.squads.op[sq]) == AD.Op.FIRE_AREA and a.orders.queue_len(sq) == 0,
			"a queued barrage starts at once: op %d, %d waiting" % [a.squads.op[sq], a.orders.queue_len(sq)])
		_make(s, kind)
		t.check(int(a.squads.op[sq]) != AD.Op.FIRE_AREA and a.fire_area_tx(sq) < 0, "%s: the barrage on the partner's town is called off" % kind)
		_pact(s, 0, 1, "break", kind)
		_serve_notice(s)
		# a soldier of player 1 on open ground, seven tiles off, under a barrage
		var tx := posmod(at.x + 7, Defs.WORLD_W)
		var foe: int = a.spawn("militia", _fac(1), tx * AD.SUB + AD.SUB / 2, at.y * AD.SUB + AD.SUB / 2)
		var barrage := func() -> Array:
			WB._apply_now(s, [WB._by(CA.army_order(0, [sq], "fire_area", tx, at.y), 0)])
			var landed := 0
			var hurt := false
			for i in 500:
				a.hp[foe] = a.hpmax[foe]
				a.hpf[foe] = 0
				var n0: int = a.shells_n
				s.step()
				landed += maxi(0, n0 - a.shells_n)
				hurt = hurt or not a.is_live(foe) or a.hp[foe] < a.hpmax[foe]
				if landed > 0 or not a.is_live(foe):
					break
				a.x[foe] = tx * AD.SUB + AD.SUB / 2
				a.y[foe] = at.y * AD.SUB + AD.SUB / 2
			return [landed > 0, hurt, int(a.squads.op[sq]) == AD.Op.FIRE_AREA]
		var got: Array = barrage.call()
		t.check(got == [true, true, true], "at war the barrage lands and hurts [landed, hurt, still ordered]: %s" % [got])
		if not a.is_live(foe) or a.state[foe] == AD.St.DOWNED:
			a.kill(foe)
			foe = a.spawn("militia", _fac(1), tx * AD.SUB + AD.SUB / 2, at.y * AD.SUB + AD.SUB / 2)
		_make(s, kind)
		got = barrage.call()
		t.check(got == [true, false, true], "%s: it lands and hurts no one [landed, hurt, still ordered]: %s" % [kind, got])

# --- messages, 9 slots, 10 senders --------------------------------------------------------------------------------

func test_pacts_messages(t) -> void:
	var w := WB._duo(t, WB.SEED_B)
	if w.is_empty():
		return
	var s = w[0]
	s.players[0].name = "Alex"
	s.step()
	_open(s)
	for row in [
			[0, "offer", "peace", "You offered Sam peace.", "Alex offers you peace. Answer within a day (L)."],
			[0, "withdraw", "peace", "You took back your offer of peace to Sam.", "Alex took back the offer of peace."],
			[0, "offer", "ally", "You offered Sam an alliance.", "Alex offers you an alliance. Answer within a day (L)."],
			[1, "decline", "ally", "Sam turned down your offer of an alliance.", "You turned down an alliance with Alex."],
			[1, "offer", "ally", "Sam offers you an alliance. Answer within a day (L).", "You offered Alex an alliance."],
			[0, "accept", "ally", "Alex and Sam are now allies.", "Alex and Sam are now allies."],
			[1, "break", "ally", "Sam broke the alliance with Alex. It ends in 1 day.", "Sam broke the alliance with Alex. It ends in 1 day."],
			[0, "accept", "peace", "Can't do that: there is no such offer.", ""]]:
		var from: int = s.events.size()
		_pact(s, row[0], 1 - int(row[0]), row[1], row[2])
		t.check(_heard(s, from, 0) == [row[3]], "%s: player 0 hears %s" % [row, _heard(s, from, 0)])
		t.check(_heard(s, from, 1) == ([row[4]] if row[4] != "" else []), "%s: player 1 hears %s" % [row, _heard(s, from, 1)])
	var from2: int = s.events.size()
	_serve_notice(s)
	t.check(_heard(s, from2, 1) == ["The alliance between Alex and Sam is over."], "over: %s" % [_heard(s, from2, 1)])

func test_pacts_new_colony_inherits_nothing(t) -> void:
	var r = _rel(3)
	for how in ["founded", "removed", "eliminated"]:
		for p in [[0, 1, 1], [1, 2, 2]]:
			r.pact(p[0], p[1], "offer", p[2], T0)
			r.pact(p[1], p[0], "accept", p[2], T0)
		r.pact(0, 2, "offer", 1, T0)
		r.pact(2, 0, "offer", 2, T0)
		t.check(r.pact_of(0, 1) == 1 and r.pact_of(1, 2) == 2, "%s: setup" % how)
		match how:
			"founded": r.colony_founded(1, T0)
			"removed": r.remove_colony(1)
			"eliminated": r.clear_pacts(1)
		t.check(r.pact_of(0, 1) == 0 and r.pact_of(1, 2) == 0, "%s: no pact with the old colony is left" % how)
		t.check(r.offer_of(0, 2) == 1 and r.offer_of(2, 0) == 2, "%s: the other two keep their offers" % how)
		r.colony_founded(1, 0)
		r.clear_pacts(0)
		t.check(r.pacts.is_empty(), "%s: clean" % how)
	# in the sim: a colony that starts afresh in the same slot
	var w := WB._duo(t, WB.SEED_B)
	if w.is_empty():
		return
	var s = w[0]
	s.step()
	_open(s)
	_make(s, "ally")
	_pact(s, 0, 1, "break", "ally")
	s._rel_restart(s.players[1])
	s._rel_key = -1
	s._rel_sync()
	t.check(s.relations.pacts.is_empty() and s.players[1].colony.walls.friend_mask == 0 and s.players[0].colony.walls.friend_mask == 0,
		"a fresh start in slot 1: no pact, gates shut")

func test_pacts_sender(t) -> void:
	t.check(Commands.scope_of("pact") == Commands.PLAYER, "a player command: the session stamps the sender")
	var w := WB._duo(t, WB.SEED_B)
	if w.is_empty():
		return
	var s = w[0]
	s.step()
	_open(s)
	# player 1 dresses a command up as player 0's: only the stamp ("by") counts
	_pact(s, 1, 0, "offer", "peace")
	var c := Commands.pact(0, 0, "accept", "peace")
	c["from"] = 0
	c["pid"] = 0
	c["who"] = 0
	WB._apply_now(s, [WB._by(c, 1)])
	t.check(s.relations.pact_of(0, 1) == 0 and s.relations.offer_of(1, 0) == 1, "player 1 cannot accept its own offer as player 0")
	_pact(s, 1, 0, "break", "peace")
	_pact(s, 1, 0, "accept", "peace")
	_pact(s, 1, 0, "accept", "ally")
	t.check(s.relations.pact_of(0, 1) == 0 and s.relations.offer_of(1, 0) == 1 and s.relations.offer_of(0, 1) == 0,
		"an offer never made cannot be accepted, and none of it touches the one that stands")
	_pact(s, 1, 0, "withdraw", "peace")
	t.check(s.relations.pacts.is_empty(), "taken back: nothing left")
	for junk in [{"type": "pact"}, {"type": "pact", "to": 0}, {"type": "pact", "to": 99, "op": "offer", "kind": "peace"},
			{"type": "pact", "to": 0, "op": 7, "kind": 1}, {"type": "pact", "to": 0, "op": "offer", "kind": ""}]:
		WB._apply_now(s, [WB._by(junk, 1)])
	t.check(s.relations.pacts.is_empty(), "junk changes nothing")
	# PvP off: no pacts
	WB._apply_now(s, [WB._by(Commands.pvp(0, false), -1)])
	_pact(s, 1, 0, "offer", "peace")
	t.check(s.relations.pacts.is_empty() and String(s.events.back()).contains("PvP is off"), "PvP off: refused (%s)" % s.events.back())

# --- 11 lockstep --------------------------------------------------------------------------------------------------

func test_pacts_two_peers(t) -> void:
	var ra := WB._duo(t, WB.SEED_B)
	var rb := WB._duo(t, WB.SEED_B)
	if ra.is_empty() or rb.is_empty():
		return
	var s = ra[0]
	var q = rb[0]
	for x in [s, q]:
		x.step()
		_open(x)
	var script := {
		3: [WB._by(Commands.pact(0, 1, "offer", "peace"), 0)],
		6: [WB._by(Commands.pact(0, 0, "offer", "peace"), 1)],
		12: [WB._by(Commands.pact(0, 0, "offer", "ally"), 1)],
		15: [WB._by(Commands.pact(0, 1, "accept", "ally"), 0)],
		20: [WB._by(Commands.pact(0, 0, "break", "ally"), 1)],
	}
	var kinds: Array = []
	for i in 60:
		for c in script.get(i, []):
			for x in [s, q]:
				var cc: Dictionary = c.duplicate(true)
				cc["tick"] = x.tick
				x.enqueue(cc)
		if i == 30:
			s.tick += Rel.PACT_NOTICE_TICKS - 20
			q.tick += Rel.PACT_NOTICE_TICKS - 20
		s.step()
		q.step()
		if kinds.is_empty() or kinds.back() != s.relations.pact_of(0, 1):
			kinds.append(s.relations.pact_of(0, 1))
		if s.state_hash() != q.state_hash() or s._rel_key != q._rel_key:
			t.check(false, "peers differ at step %d" % i)
			return
	t.check(kinds == [0, 1, 2, 0], "war, peace, ally, war: %s" % [kinds])

# --- 12 somebody joins on the very tick it changes ------------------------------------------------------------------

## Alex's hero in a yard with one open side (west) and Sam's gate (east). Closing the west side is refused exactly while
## Sam's gate is shut to Alex, so what the war tables say at the start of a tick decides whether a wall stands.
## Returns the open side, (-1, -1) = no room (checked).
static func _yard(t, s) -> Vector2i:
	var h: Vector2i = s.players[0].colony.home
	for dy in range(6, 40):
		for dx in range(-30, 30):
			var m := Vector2i(posmod(h.x + dx, Defs.WORLD_W), h.y + dy)
			var ok := true
			for oy in range(-2, 3):
				for ox in range(-3, 4):
					var x := posmod(m.x + ox, Defs.WORLD_W)
					ok = ok and s.world.passable(x, m.y + oy) and s.players[0].colony.walls.piece_at(x, m.y + oy) < 0
			if not ok:
				continue
			s.hero_x = m.x * Defs.SUB + Defs.SUB / 2
			s.hero_y = m.y * Defs.SUB + Defs.SUB / 2
			s._flush_hero()
			for oy in range(-1, 2):
				for ox in range(-1, 2):
					if oy != 0:
						t.check(s.players[0].colony.walls.place(posmod(m.x + ox, Defs.WORLD_W), m.y + oy, "stone_wall", AD.player_faction(0), 0) == "", "wall")
			t.check(s.players[1].colony.walls.place(posmod(m.x + 1, Defs.WORLD_W), m.y, Walls.GATE, AD.player_faction(1), 1) == "", "gate")
			s._walls_view()
			WB._rich(s.players[0].colony)
			return Vector2i(posmod(m.x - 1, Defs.WORLD_W), m.y)
	t.check(false, "no room for the yard")
	return Vector2i(-1, -1)

## A joiner loads s as it is now. The same tables, and after a wall order for this tick 40 ticks with the same hash.
static func _join_here(t, s, at: Vector2i, what: String) -> bool:
	var q = WB._roundtrip(t, s, what)
	var why := "%s, tick %d" % [what, s.tick]
	t.check(q.army.HOS == s.army.HOS and q.army.HOSM == s.army.HOSM and q.army.ally_mask == s.army.ally_mask, "%s: the same tables" % why)
	for i in 2:
		for k in ["shield_mask", "friend_mask", "shut_mask"]:
			t.check(q.players[i].colony.walls.get(k) == s.players[i].colony.walls.get(k), "%s: the same %s" % [why, k])
	var h = Sim.new()   # (the order must not reach s: it goes on to the next tick)
	t.check(SaveSystem.from_json(SaveSystem.to_json(s, 1), h) == "", "loads")
	h._rel_key = s._rel_key          # the host as it stands: a copy with the host's tables
	h._dip_key = s._dip_key
	h.army.set_hostility(s.army.HOS, s.army.HOSM)
	h.army.ally_mask = s.army.ally_mask
	h.defences.set_hostility(s.defences.hos)
	for i in 2:
		for k in ["shield_mask", "friend_mask", "shut_mask"]:
			h.players[i].colony.walls.set(k, s.players[i].colony.walls.get(k))
	for w in [h, q]:
		w.paused = false
		w.enqueue(WB._by(Commands.wall(w.tick, at.x, at.y, at.x, at.y, "stone_wall"), 0))
	var same := true
	for i in 40:
		h.step()
		q.step()
		same = same and h.state_hash() == q.state_hash()
	t.check(same, "%s: 40 ticks with the same hash" % why)
	return h.players[0].colony.walls.piece_at(at.x, at.y) >= 0

func test_pacts_join_on_the_tick_it_changes(t) -> void:
	for what in ["shield ends", "alliance ends", "alliance made in the pause"]:
		var w := WB._duo(t, WB.SEED_B)
		if w.is_empty():
			return
		var s = w[0]
		s.step()
		_open(s)
		var at := _yard(t, s)
		if at.x < 0:
			return
		var stood: Array = []
		match what:
			"shield ends":
				s.relations.cols[Rel.K_N + Rel.K_BACK_UNTIL] = s.tick + 3
				s._rel_sync()
			"alliance ends":
				_make(s, "ally")
				_pact(s, 1, 0, "break", "ally")
				s.relations.pacts[Rel._sr(0, 1) + Rel.S_END] = s.tick + 3
				s.relations._pact_derive()
				s._rel_sync()
			_:
				s.step()
				s.paused = true
				_pact(s, 0, 1, "offer", "ally")
				stood.append(_join_here(t, s, at, what + ", offered"))
				_pact(s, 1, 0, "accept", "ally")
				stood.append(_join_here(t, s, at, what))
				t.check(stood == [false, true], "%s: the gate opens at once: %s" % [what, stood])
				continue
		for i in 5:
			stood.append(_join_here(t, s, at, what))
			s.step()
		t.check(stood[0] and not stood[4], "%s: a way out, then none: %s" % [what, stood])
