extends RefCounted
## Army wave 1, wire-b5: relations.gd H7 theft (Sim._rel_rob, every 30 ticks while relations.active() and war). A
## player squad set on fighting at another player's finished store building, with no standing defender in reach,
## carries off up to 10 % of the victim's stock per assault (relations.rob); the attacker gains exactly what the
## victim lost; more inside the assault gap takes nothing; a protected victim loses nothing; PvP off or a single
## colony = no change; a save/load mid-assault runs on with equal hashes.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Raids = preload("res://sim/army/raids.gd")
const Rel = preload("res://sim/army/relations.gd")
const AD = preload("res://sim/army/army_defs.gd")
const CA = preload("res://sim/army/commands_army.gd")
const SaveSystem = preload("res://sim/save_system.gd")

const SEED := 7303
const MEN := 2

static func _apply_now(s, cmds: Array) -> void:
	for c in cmds:
		c["tick"] = s.tick
		s.enqueue(c)
	s.apply_due()

static func _copy(s):
	var q = Sim.new()
	var err: String = SaveSystem.from_json(SaveSystem.to_json(s, 1), q)
	return q if err == "" else null

static func _squad_of(s, f: int) -> int:
	var best := -1
	for i in s.army.squads.n:
		if s.army.squads.is_live(i) and int(s.army.squads.faction[i]) == f:
			best = i
	return best

static func _taken(s) -> int:
	return int(s.relations.pairs[(0 * Rel.PLAYERS + 1) * Rel.P_N + Rel.P_AS_TAKEN])

static func _set_stock(c, vals: Dictionary) -> void:
	for i in c.stock.size():
		c.stock[i] = int(vals.get(i, 0))

## [sim, store building] : pid 1 joined, pid 0's squad of MEN militia guarding a tile next to pid 1's first finished
## store building; pid 1's protection opened (after the setup step) when `open`. [] on a setup failure (already reported).
static func _theft_world(t, open: bool) -> Array:
	var s = Sim.new()
	s.new_game(SEED)
	var p = s.add_player("Sam", "Free Folk", 1)
	if p == null:
		var h: Vector2i = s.players[0].colony.home
		p = s.add_player("Sam", "Free Folk", 1, s.find_landing(posmod(h.x + 400, Defs.WORLD_W), h.y))
	t.check(p != null and s.players.size() == 2, "add_player failed")
	if p == null:
		return []
	var c1 = s.players[1].colony
	var st = null
	for b in c1.buildings:
		if b.done and c1.def(b.kind).has("store"):
			st = b
			break
	t.check(st != null, "pid 1 has a finished store building")
	if st == null:
		return []
	var at: Vector2i = s._raid_spawn_tile(int(st.x), int(st.y) + 3)
	_apply_now(s, [CA.army_spawn(0, "militia", AD.Faction.PLAYER, at.x, at.y, MEN)])
	var sq := _squad_of(s, AD.Faction.PLAYER)
	t.check(sq >= 0, "setup: pid 0 squad")
	if sq < 0:
		return []
	_apply_now(s, [CA.army_order(0, [sq], "guard", at.x, at.y)])
	t.check(s.army.orders == null or s.army.orders.pvp_intent(sq), "a guard order is PvP intent")
	s.step()   # (protection still on: the 30-tick pass cannot start the assault on the setup's own stock)
	if open:
		s.relations.cols[1 * Rel.K_N + Rel.K_PROT_UNTIL] = s.tick
	var ld: int = s.army.squads.leader[sq]
	if ld < 0:
		ld = s.army.squads.members[sq][0]
	var lt := Vector2i(int(s.army.x[ld]) / AD.SUB, int(s.army.y[ld]) / AD.SUB)
	t.check(c1.dist_to_building(lt, st) <= Raids.LOOT_REACH_TILES, "the squad stands at the store (d %d)" % c1.dist_to_building(lt, st))
	return [s, st]

func test_wt_theft_capped_and_exact(t) -> void:
	var w := _theft_world(t, true)
	if w.is_empty():
		return
	var s = w[0]
	var c0 = s.players[0].colony
	var c1 = s.players[1].colony
	t.check(s.relations.active() and s.relations.war(s.tick) and s.relations.can_rob(0, 1, s.tick), "pid 0 may rob pid 1")
	_set_stock(c1, {0: 300, 1: 200})
	_set_stock(c0, {})
	var v0: int = c1.stock_total()
	var lost := 0
	var gain := 0
	for i in 8:   # one assault (same tick: inside the gap): MEN * CARRY a pass, capped at 10 % of the start stock
		var vb: int = c1.stock_total()
		var ab: int = c0.stock_total()
		s._rel_rob()
		var l: int = vb - c1.stock_total()
		var g: int = c0.stock_total() - ab
		t.check(g == l, "pass %d: attacker gained %d, victim lost %d" % [i, g, l])
		if i == 0:
			t.check(l == MEN * Raids.CARRY_PER_UNIT, "first pass takes what the men carry, got %d" % l)
		lost += l
		gain += g
	t.check(lost == v0 * 10 / 100, "one assault takes exactly 10 %% of %d, took %d" % [v0, lost])
	t.check(gain == lost and _taken(s) == lost, "attacker gain %d == victim loss %d == assault taken %d" % [gain, lost, _taken(s)])
	t.check(s.relations.pvp_seen, "theft records a PvP event (hash gate)")
	# save/load mid-assault: equal hashes after, and the assault cap survives (nothing more inside the gap)
	var q = _copy(s)
	t.check(q != null, "save/load")
	if q == null:
		return
	t.check(q.state_hash() == s.state_hash(), "loaded hash == live hash")
	for k in 90:
		s.step()
		q.step()
		if k % 30 == 0 and s.state_hash() != q.state_hash():
			t.check(false, "mid-assault hash diverged at tick %d" % s.tick)
			return
	t.check(s.state_hash() == q.state_hash(), "mid-assault runs equal after 90 ticks")
	t.check(_taken(s) == lost and _taken(q) == lost, "a second assault inside the gap takes nothing (taken %d, %d)" % [_taken(s), _taken(q)])
	var vb2: int = c1.stock_total()
	s._rel_rob()
	t.check(c1.stock_total() == vb2, "inside the gap: no more goods leave")

func test_wt_wired_in_step(t) -> void:
	var w := _theft_world(t, true)
	if w.is_empty():
		return
	var s = w[0]
	var c1 = s.players[1].colony
	_set_stock(c1, {0: 300, 1: 200})
	for i in 31:
		s.step()
		if _taken(s) > 0:
			break
	t.check(_taken(s) > 0 and _taken(s) <= 50, "the 30-tick pass robbed (taken %d)" % _taken(s))

func test_wt_protected_loses_nothing(t) -> void:
	var w := _theft_world(t, false)
	if w.is_empty():
		return
	var s = w[0]
	var c1 = s.players[1].colony
	t.check(s.relations.protected(1, s.tick) and not s.relations.can_rob(0, 1, s.tick), "pid 1 is protected")
	_set_stock(c1, {0: 300, 1: 200})
	var vb: int = c1.stock_total()
	s._rel_rob()
	t.check(c1.stock_total() == vb, "a protected victim loses nothing")
	for i in 31:
		s.step()
	t.check(_taken(s) == 0 and not s.relations.pvp_seen, "no theft, no PvP event while protected")

func test_wt_pvp_off_and_single(t) -> void:
	var w := _theft_world(t, true)
	if w.is_empty():
		return
	var s = w[0]
	var c1 = s.players[1].colony
	var why: String = s.relations.set_pvp(false, -1, s.tick)
	t.check(why == "" and not s.relations.war(s.tick) and not s.relations.can_rob(0, 1, s.tick), "PvP off: no war (%s)" % why)
	_set_stock(c1, {0: 300, 1: 200})
	var vb: int = c1.stock_total()
	s._rel_rob()
	t.check(c1.stock_total() == vb, "PvP off: nothing taken")
	for i in 31:
		s.step()
	t.check(_taken(s) == 0 and not s.relations.pvp_seen, "PvP off: no theft, hash gate closed")
	# single colony: relations stay inactive, nothing recorded
	var one = Sim.new()
	one.new_game(SEED)
	for i in 61:
		one.step()
	t.check(not one.relations.active() and one.relations.is_empty(), "N=1: relations inactive and empty")
