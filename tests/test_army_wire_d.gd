extends RefCounted
## [lane:army-wire-d] defences H5b (combat.gd strike_wall -> Defences.pvp_building_milli -> relations.building_damage)
## and walls W6b (a breach notes a raid on the owner's families). Every PvP structure hit is gated at damage time:
## a protected colony, an offline-shielded colony and a Chill colony at its building floor take zero damage.

const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const Rel = preload("res://sim/army/relations.gd")
const WB = preload("res://tests/test_army_wire_b.gd")
const AD = preload("res://sim/army/army_defs.gd")
const OA = preload("res://sim/army/orders_army.gd")
const Core = preload("res://tests/test_army_core.gd")

const SEED_D := 7303

func _wall_hp_after_hit(a, u: int, c1, at: Vector2i) -> Array:
	var w0: int = c1.walls.hp_at(at.x, at.y)
	a.ready[u] = 0
	a.strike_wall(u, at.x, at.y)
	return [w0, int(c1.walls.hp_at(at.x, at.y))]

## Move the army clock to t the way a real tick does: sim.gd _rel_sync derives every walls.shield_mask from
## relations.shield_mask(tick) before army.tick, so army.now and the mask always agree. (Jumping a.now alone leaves
## the mask of the old tick: a protected bit that blocks the hit even though protection is over.)
func _clock(s, a, t: int) -> void:
	a.now = t
	var m: int = s.relations.shield_mask(t)
	for p in s.players:
		if p.colony != null and p.colony.walls != null:
			p.colony.walls.shield_mask = m

## The damage-time gate alone (relations.building_damage via combat.gd _pvp_struct_milli), with the derived walls
## mask cleared: a protected / shielded colony's wall still takes zero.
func _hit_without_mask(a, u: int, c1, at: Vector2i) -> Array:
	var keep: int = c1.walls.shield_mask
	c1.walls.shield_mask = 0
	var h: Array = _wall_hp_after_hit(a, u, c1, at)
	c1.walls.shield_mask = keep
	return h

func test_wd2_wall_hits_gated_at_damage_time(t) -> void:
	var r: Array = WB._duo(t, SEED_D)
	if r.is_empty():
		return
	var s = r[0]
	var c1 = s.players[1].colony
	WB._rich(c1)
	var at: Vector2i = WB._free_run(s, c1, 2)
	if at.x < 0:
		t.check(false, "no free run near player 1's home")
		return
	WB._apply_now(s, [WB._by(Commands.wall(0, at.x, at.y, at.x + 1, at.y, "palisade"), 1)])
	t.check(c1.walls != null and c1.walls.n == 2, "player 1's wall not placed")
	s.step()
	var a = s.army
	a.sim = s
	a.now = s.tick
	var uv: Array = WB._pair(s, 0, 1, Vector2i(at.x, at.y + 2))
	var u: int = uv[0]
	# protected (first 2 days): zero, from the damage-time gate alone and with the synced mask
	_clock(s, a, s.tick)
	t.check(s.relations.protected(1, a.now), "pid 1 should be protected at the start")
	var h: Array = _hit_without_mask(a, u, c1, at)
	t.check(h[1] == h[0], "H5b: protected pid 1's wall took damage at damage time (mask cleared)")
	t.check(s.relations.pvp_seen, "H5b: the attempt is recorded through building_damage (hash gate flips)")
	h = _wall_hp_after_hit(a, u, c1, at)
	t.check(h[1] == h[0], "H5b: protected pid 1's wall took damage")
	# protection over, Chill: the floor (others_left = pid 1's buildings) decides
	_clock(s, a, s.tick + Rel.PROTECTION_TICKS)
	t.check(not s.relations.protected(1, a.now), "pid 1's protection should be over")
	s.relations.set_difficulty(Defs.Difficulty.CHILL, a.now)   # the "difficulty" command path (Chill -> Hard keeps PvP on)
	h = _wall_hp_after_hit(a, u, c1, at)
	if c1.buildings.size() <= Rel.CHILL_KEEP:
		t.check(h[1] == h[0], "H5b: Chill floor (%d buildings) let the wall take damage" % c1.buildings.size())
	else:
		t.check(h[1] < h[0], "H5b: Chill above the floor should land")
	# Hard, unprotected, online: lands
	s.relations.set_difficulty(Defs.Difficulty.HARD, a.now)
	h = _wall_hp_after_hit(a, u, c1, at)
	t.check(h[1] < h[0], "H5b: the hit should land once protection is over (Hard)")
	# offline shield: zero
	a.sim = null
	WB._apply_now(s, [WB._by(Commands.player_offline(0, 1), -1)])
	a.sim = s
	_clock(s, a, s.tick + Rel.PROTECTION_TICKS + Rel.OFFLINE_GRACE_TICKS + 1)
	t.check(s.relations.shielded(1, a.now), "pid 1 should be offline-shielded")
	h = _hit_without_mask(a, u, c1, at)
	t.check(h[1] == h[0], "H5b: offline-shielded pid 1's wall took damage at damage time (mask cleared)")
	h = _wall_hp_after_hit(a, u, c1, at)
	t.check(h[1] == h[0], "H5b: offline-shielded pid 1's wall took damage")
	a.sim = null

func test_wd2_breach_notes_raid(t) -> void:
	var r: Array = WB._duo(t, SEED_D)
	if r.is_empty():
		return
	var s = r[0]
	var c1 = s.players[1].colony
	WB._rich(c1)
	var at: Vector2i = WB._free_run(s, c1, 2)
	if at.x < 0:
		t.check(false, "no free run near player 1's home")
		return
	WB._apply_now(s, [WB._by(Commands.wall(0, at.x, at.y, at.x + 1, at.y, "palisade"), 1)])
	s.step()
	var fam = s.players[1].families
	var n0: int = fam._raids.size()
	t.check(c1.walls.damage(at.x, at.y, 1 << 30), "the piece should break")
	s.step()
	t.check(fam._raids.size() == n0 + 1, "W6b: a breach should note one raid on the owner's families")
	t.check(c1.walls.breaches.is_empty(), "W6b: breaches cleared after the pass")
	t.check(s.players[0].families._raids.size() == 0, "W6b: only the owner hears of the breach")

## relations.gd H14b (army.gd _pick): with PvP tables up, a player squad without PvP intent (no order / a move)
## auto-targets no other player's unit; an engage order (intent) lets it pick the same unit.
func test_wd2_pvp_intent_gates_auto_targeting(t) -> void:
	var a = Core._arena()
	var f2: int = AD.player_faction(2)
	var n: int = AD.FACTION_MAX
	var hos := PackedByteArray()
	hos.resize(n * n)
	var hosm := PackedInt32Array()
	hosm.resize(n)
	for i in n:
		for j in n:
			var on: bool = AD.hostile(i, j) or (i == 0 and j == f2) or (i == f2 and j == 0)
			if on and i != j:
				hos[i * n + j] = 1
				hosm[i] |= 1 << j
	a.set_hostility(hos, hosm)
	var s0: int = a.squads.create(0)
	var s2: int = a.squads.create(f2)
	var u: int = Core._put(a, "militia", 0, Core.BX, Core.BY, s0)
	var v: int = Core._put(a, "militia", f2, Core.BX + 1, Core.BY, s2)
	var w: int = Core._put(a, "militia", 0, Core.BX, Core.BY + 1)   # squadless control (a garrison-like unit)
	var hv: int = a.hp[v]
	var hu: int = a.hp[u]
	for i in 40:
		a.tick(null)
	t.check(a.target[u] != v and a.target[v] != u, "H14b: squads without PvP intent picked each other (%d %d)" % [a.target[u], a.target[v]])
	t.check(a.hp[u] == hu, "H14b: no PvP blow on the intent-less squad")
	# the scan itself (army.gd _pick, the one acquisition path): the control proves v is pickable in this setup
	var r: int = a.sight[u]
	t.check(a._pick(w, r, r) == v, "H14b: control: a squadless player unit should pick v (%d)" % a._pick(w, r, r))
	t.check(a._pick(u, r, r) != v, "H14b: a squad without PvP intent picked player 2's unit")
	t.check(a.orders.apply_order(a, OA.order(0, [s0], "engage", Core.BX + 1, Core.BY), 0) == "" and a.orders.pvp_intent(s0),
			"H14b: the engage order was refused or carries no intent")
	t.check(a._pick(u, r, r) == v, "H14b: with intent, player 0's squad should pick player 2's unit (%d)" % a._pick(u, r, r))

## relations.gd H5 may_kill: N-A by equivalence. army.gd _can_finish reads army.difficulty (sim.difficulty every
## tick); sim._set_difficulty hands the same value to relations.set_difficulty, and may_kill(a, b) is
## `difficulty == HARD`. Chill: a PvP finisher only knocks out; Hard: it finishes, both ways agreeing.
func test_wd2_may_kill(t) -> void:
	var r: Array = WB._duo(t, SEED_D)
	if r.is_empty():
		return
	var s = r[0]
	var a = s.army
	var uv: Array = WB._pair(s, 0, 1, s.players[0].colony.home + Vector2i(0, 6))
	var u: int = uv[0]
	a.flags[u] |= AD.F_FINISHER
	for d in [Defs.Difficulty.CHILL, Defs.Difficulty.HARD]:
		s.difficulty = d
		s._set_difficulty(d)   # the "difficulty" command path (sim.gd)
		s.step()               # army.tick refreshes army.difficulty from the sim
		t.check(a.difficulty == d and s.relations.difficulty == d, "H5: army and relations difficulty out of step")
		t.check(a._can_finish(u) == s.relations.may_kill(0, 1), "H5: _can_finish disagrees with relations.may_kill")
		t.check(a._can_finish(u) == (d == Defs.Difficulty.HARD), "H5: a PvP finisher kills only on Hard")
