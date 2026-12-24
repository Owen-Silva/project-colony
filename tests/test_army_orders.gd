extends RefCounted
## Squad order queues (sim/army/orders_army.gd): determinism, queue limit, stances / leash, ownership, save/load.
## The orders object is driven directly (army.gd is not wired yet): a.tick(null) then o.tick(a, a.now).

const Core = preload("res://tests/test_army_core.gd")
const AD = preload("res://sim/army/army_defs.gd")
const Defs = preload("res://sim/defs.gd")
const OA = preload("res://sim/army/orders_army.gd")

const BX := Core.BX
const BY := Core.BY

static func _run(a, o, ticks: int) -> void:
	for i in ticks:
		a.tick(null)
		o.tick(a, a.now)

## Militia 6 (player 0) and thugs 4 (bandits) with a move + two queued patrol points and a guard order.
static func _setup(a, o) -> Array:
	var m: int = Core._squad_of(a, 0, "militia", 6, BX - 10, BY, 3)
	var b: int = Core._squad_of(a, 1, "bandit_thug", 4, BX + 10, BY + 4, 2)
	var r := []
	r.append(o.apply_order(a, OA.order(0, [m], "move", BX - 4, BY), 0))
	r.append(o.apply_order(a, OA.order(0, [m], "patrol", BX - 4, BY - 6, true), 0))
	r.append(o.apply_order(a, OA.order(0, [m], "patrol", BX - 8, BY - 6, true), 0))
	r.append(o.apply_order(a, OA.order(0, [b], "guard", BX + 8, BY + 4, false, 6), -1))
	return [m, b, r]

static func _all_int(v) -> bool:
	match typeof(v):
		TYPE_INT, TYPE_BOOL, TYPE_STRING:
			return true
		TYPE_ARRAY:
			for e in v:
				if not _all_int(e):
					return false
			return true
		TYPE_DICTIONARY:
			for k in v:
				if not _all_int(v[k]):
					return false
			return true
	return false

func test_orders_same_orders_same_hash(t) -> void:
	var a = Core._arena()
	var oa = OA.new()
	var b = Core._arena()
	var ob = OA.new()
	var sa: Array = _setup(a, oa)
	var sb: Array = _setup(b, ob)
	t.check(sa[2] == ["", "", "", ""], "setup orders refused: %s" % str(sa[2]))
	var m: int = sa[0]
	t.check(oa.queue_len(m) == 3, "move + 2 patrol points should queue 3 (got %d)" % oa.queue_len(m))
	for step in [150, 300, 600, 600]:
		_run(a, oa, step)
		_run(b, ob, step)
		t.check(a.canonical() == b.canonical(), "army hash differs at tick %d" % a.clock)
		t.check(oa.canonical() == ob.canonical(), "orders hash differs at tick %d" % a.clock)
	t.check(oa.queue_len(m) == 2 and oa.head_kind(m) == OA.Kind.PATROL,
		"patrol should loop on 2 waypoints (len %d head %d)" % [oa.queue_len(m), oa.head_kind(m)])
	t.check(oa.queue_len(sa[1]) == 1 and oa.head_kind(sa[1]) == OA.Kind.GUARD, "guard should stay the bandits' order")
	# formation slots: every member of the squad gets its own goal
	var seen := {}
	for u in a.squads.members[m]:
		var g: Vector2i = oa.slot_goal(a, m, u)
		seen[g] = true
	t.check(seen.size() == a.squads.members[m].size(), "slot goals collide: %d distinct for %d members" % [seen.size(), a.squads.members[m].size()])

func test_orders_queue_limit(t) -> void:
	var a = Core._arena()
	var o = OA.new()
	var m: int = Core._squad_of(a, 0, "militia", 4, BX, BY)
	t.check(o.apply_order(a, OA.order(0, [m], "move", BX + 2, BY), 0) == "", "first order refused")
	var res := []
	for i in 9:
		res.append(o.apply_order(a, OA.order(0, [m], "move", BX + 3 + i, BY, true), 0))
	var ok := 0
	for r in res:
		ok += 1 if r == "" else 0
	t.check(ok == OA.QMAX - 1, "queued orders accepted %d, want %d: %s" % [ok, OA.QMAX - 1, str(res)])
	t.check(res[8] == "order queue full", "the 9th queued order should hit the limit (got '%s')" % res[8])
	t.check(o.queue_len(m) == OA.QMAX, "queue length %d, want %d" % [o.queue_len(m), OA.QMAX])
	t.check(o.apply_order(a, OA.order(0, [m], "engage", BX + 1, BY), 0) == "" and o.queue_len(m) == 1,
		"a plain order should replace the queue (len %d)" % o.queue_len(m))
	t.check(o.apply_order(a, OA.order(0, [m], "stop"), 0) == "" and o.queue_len(m) == 0, "stop should clear the queue")
	t.check(a.squads.post_x[m] == -1, "stop should drop the post")
	t.check(o.apply_order(a, OA.order(0, [m], "retreat"), 0) == "no retreat point", "retreat with no rally/post/point should refuse")
	t.check(o.apply_order(a, OA.order(0, [m], "patrol", BX + 6, BY, true), 0) == "" and o.queue_len(m) == 2,
		"a lone patrol point should patrol back to where the squad stands (len %d)" % o.queue_len(m))
	t.check(OA.validate(OA.order(0, [m], "guard", BX, BY, false, OA.GUARD_R_MAX + 1)) != "", "oversized guard radius accepted")
	t.check(OA.validate(OA.order(0, [m], "fly", BX, BY)) != "", "unknown op accepted")

static func _stance_arena(stance: int) -> Array:
	var a = Core._arena()
	var o = OA.new()
	var g: int = Core._squad_of(a, 0, "guard", 4, BX, BY, 2)
	var b: int = Core._squad_of(a, 1, "bandit_thug", 1, BX + 10, BY)
	a.set_order(b, AD.Op.HOLD, BX + 10, BY)
	a.squads.stance[g] = stance
	var r: String = o.apply_order(a, OA.order(0, [g], "guard", BX + 1, BY, false, 8), 0)
	return [a, o, g, r]

func test_orders_stances(t) -> void:
	# DEFENSIVE: a guard post 9 tiles from a holding bandit; nobody goes looking for a fight
	var d: Array = _stance_arena(AD.Stance.DEFENSIVE)
	var a = d[0]
	var g: int = d[2]
	t.check(d[3] == "", "guard order refused: %s" % d[3])
	var hp0: int = Core._hp_sum(a, 0)
	var hp1: int = Core._hp_sum(a, 1)
	var px: int = (BX + 1) * AD.SUB + AD.SUB / 2
	var py: int = BY * AD.SUB + AD.SUB / 2
	t.check(d[1].leash_ok(a, g, px + 9 * AD.SUB, py), "defensive leash should reach 9 tiles (8 radius + 2)")
	t.check(not d[1].leash_ok(a, g, px + 11 * AD.SUB, py), "defensive leash should stop short of 11 tiles")
	_run(a, d[1], 300)
	t.check(Core._hp_sum(a, 0) == hp0 and Core._hp_sum(a, 1) == hp1, "defensive guards started a fight 9 tiles out")
	# HOLD_FIRE: never picks a target
	var h: Array = _stance_arena(AD.Stance.HOLD_FIRE)
	var any_t := false
	for i in 300:
		_run(h[0], h[1], 1)
		for u in h[0].squads.members[h[2]]:
			if int(h[0].target[u]) >= 0:
				any_t = true
	t.check(not any_t, "hold-fire squad picked a target")
	t.check(Core._hp_sum(h[0], 1) == hp1, "hold-fire squad hurt the bandit")
	# AGGRESSIVE: sight reaches the bandit and the leash lets them go
	var g2: Array = _stance_arena(AD.Stance.AGGRESSIVE)
	t.check(g2[1].leash_ok(g2[0], g2[2], px + 27 * AD.SUB, py), "aggressive leash should reach 27 tiles (8 + 20)")
	t.check(not g2[1].leash_ok(g2[0], g2[2], px + 29 * AD.SUB, py), "aggressive leash should stop short of 29 tiles")
	var hit := false
	for i in 20:
		_run(g2[0], g2[1], 30)
		if Core._hp_sum(g2[0], 1) < hp1:
			hit = true
			break
	t.check(hit, "aggressive guards never attacked the bandit 9 tiles off")

func test_orders_ownership(t) -> void:
	var a = Core._arena()
	var o = OA.new()
	var m0: int = Core._squad_of(a, 0, "militia", 2, BX, BY)
	var m2: int = Core._squad_of(a, AD.player_faction(2), "militia", 2, BX, BY + 4)
	var bb: int = Core._squad_of(a, 1, "bandit_thug", 2, BX, BY + 8)
	t.check(AD.faction_pid(AD.player_faction(2)) == 2, "player 2 faction does not map back to pid 2")
	t.check(o.apply_order(a, OA.order(0, [m2], "move", BX + 3, BY), 0) == "not your squad", "player 0 moved player 2's squad")
	t.check(o.queue_len(m2) == 0, "a refused order still queued")
	t.check(o.apply_order(a, OA.order(0, [m2], "move", BX + 3, BY + 4), 2) == "", "player 2 could not order its own squad")
	t.check(o.queue_len(m2) == 1 and not o.pvp_intent(m2), "a move should queue and carry no PvP intent")
	t.check(o.apply_order(a, OA.order(0, [m0, m2], "engage", BX + 5, BY), 0) == "not your squad", "a mixed selection was accepted")
	t.check(o.queue_len(m0) == 0 and o.head_kind(m2) == OA.Kind.MOVE, "a refused mixed order changed a queue")
	t.check(o.apply_order(a, OA.order(0, [bb], "move", BX, BY), 0) == "not your squad", "a player ordered the bandits")
	t.check(o.apply_order(a, OA.order(0, [m0, m2, bb], "move", BX + 6, BY + 2), -1) == "", "the world (by -1) was refused")
	t.check(o.apply_order(a, OA.order(0, [m2], "engage", BX + 3, BY + 4), 2) == "" and o.pvp_intent(m2), "engage should carry PvP intent")
	t.check(o.apply_order(a, OA.order(0, [99], "move", BX, BY), 0) == "no such squad", "a dead squad id was accepted")

func test_orders_save_load_roundtrip(t) -> void:
	var a = Core._arena()
	var o = OA.new()
	var s: Array = _setup(a, o)
	_run(a, o, 60)
	var od: Dictionary = o.to_dict()
	t.check(not od.is_empty() and _all_int(od), "orders save is empty or holds non-integers")
	var b = Core._arena()
	b.from_dict(Core._json_roundtrip(a.to_dict()))
	var ob = OA.new()
	ob.from_dict(Core._json_roundtrip(od))
	t.check(b.canonical() == a.canonical(), "army differs right after load")
	t.check(ob.canonical() == o.canonical(), "orders differ right after load")
	_run(a, o, 200)
	_run(b, ob, 200)
	t.check(b.canonical() == a.canonical() and ob.canonical() == o.canonical(), "resumed game differs from the uninterrupted one")
	t.check(o.queue_len(s[0]) > 0, "the militia ran out of orders")

## A squad that is through with its orders, saved right then: once its men look for their places again, the loaded game
## and the one played on are the same. (Its hash was another one, so everybody who joined just then got the game twice.)
func test_orders_save_after_the_last_one(t) -> void:
	var a = Core._arena()
	var o = OA.new()
	var m: int = Core._squad_of(a, 0, "militia", 6, BX - 10, BY, 3)
	t.check(o.apply_order(a, OA.order(0, [m], "move", BX - 4, BY), 0) == "", "the order")
	for i in 3000:
		if o.queue_len(m) == 0:
			break
		_run(a, o, 1)
	t.check(o.queue_len(m) == 0 and o.canonical().is_empty(), "it is through with it: %d left" % o.queue_len(m))
	var ob = OA.new()
	ob.from_dict(Core._json_roundtrip(o.to_dict()))
	t.check(ob.canonical() == o.canonical(), "right after the load")
	var u: int = a.squads.members[m][0]
	t.check(ob.slot_goal(a, m, u) == o.slot_goal(a, m, u), "the same place for a man")
	t.check(not o.canonical().is_empty() and ob.canonical() == o.canonical(), "and then: %s / %s" % [o.canonical().slice(0, 9), ob.canonical().slice(0, 9)])

func test_orders_empty_costs_nothing(t) -> void:
	var a = Core._arena()
	var o = OA.new()
	Core._squad_of(a, 0, "militia", 2, BX, BY)
	_run(a, o, 10)
	t.check(o.canonical().is_empty() and o.to_dict().is_empty(), "no orders should hash and save as nothing")
	var o2 = OA.new()
	o2.from_dict({})
	t.check(o2.canonical().is_empty(), "loading nothing should give nothing")
