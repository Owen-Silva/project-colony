extends RefCounted
## [lane:army-wire-d] defences H5b (combat.gd strike_wall -> Defences.pvp_building_milli -> relations.building_damage)
## and walls W6b (a breach notes a raid on the owner's families). Every PvP structure hit is gated at damage time:
## a protected colony, an offline-shielded colony and a Chill colony at its building floor take zero damage.

const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const Rel = preload("res://sim/army/relations.gd")
const WB = preload("res://tests/test_army_wire_b.gd")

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
