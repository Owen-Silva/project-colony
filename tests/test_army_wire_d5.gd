extends RefCounted
## Army wave 1, wire-d5: relations.gd H6b building hit points (Sim._rel_siege, every 30 ticks while relations.war and
## army.live). A player squad with PvP intent whose leader stands within reach of another player's building, with no
## standing defender near, deals (standing men x BLD_DMG_PER_MAN) through relations.building_damage; at the building's
## HP it falls (relations.building_lost decides: Chill floor -> defeat + re-protection, raids H11; Hard -> elimination,
## killer credited). The starting crate (buildings[0]) never falls. Protected or offline-shielded victims take nothing.
## The damage map hashes and saves only when non-empty (optional "bdmg" key).

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Raids = preload("res://sim/army/raids.gd")
const Rel = preload("res://sim/army/relations.gd")
const AD = preload("res://sim/army/army_defs.gd")
const CA = preload("res://sim/army/commands_army.gd")
const SaveSystem = preload("res://sim/save_system.gd")

const SEED := 7303
const MEN := 4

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

static func _set_stock(c, vals: Dictionary) -> void:
	for i in c.stock.size():
		c.stock[i] = int(vals.get(i, 0))

static func _strip(c, keep: Array) -> void:
	for b in c.buildings.duplicate():
		if int(b.id) != int(c.buildings[0].id) and not keep.has(int(b.id)):
			c._release_all_for(int(b.id))
			c._remove_building(b)

## [sim, placed ids, leader tile]: pid 1 joined at difficulty `diff`, every pid 1 building but the crate removed,
## n finished campfires placed 2..4 tiles from the guard tile of pid 0's squad of MEN militia; pid 1's opening
## protection ended (after the setup step) when `open`. [] on a setup failure (already reported).
static func _siege_world(t, diff: int, open: bool, n: int) -> Array:
	var s = Sim.new()
	s.new_game(SEED)
	var p = s.add_player("Sam", "Free Folk", 1)
	if p == null:
		var h: Vector2i = s.players[0].colony.home
		p = s.add_player("Sam", "Free Folk", 1, s.find_landing(posmod(h.x + 400, Defs.WORLD_W), h.y))
	t.check(p != null and s.players.size() == 2, "add_player failed")
	if p == null:
		return []
	s.difficulty = diff
	s._set_difficulty(diff)
	var c1 = s.players[1].colony
	_strip(c1, [])
	var cr: Dictionary = c1.buildings[0]
	t.check(String(cr.kind) == "crate", "pid 1's first building is the crate (%s)" % cr.kind)
	var at: Vector2i = s._raid_spawn_tile(int(cr.x), int(cr.y) + 3)
	_apply_now(s, [CA.army_spawn(0, "militia", AD.Faction.PLAYER, at.x, at.y, MEN)])
	var sq := _squad_of(s, AD.Faction.PLAYER)
	t.check(sq >= 0, "setup: pid 0 squad")
	if sq < 0:
		return []
	_apply_now(s, [CA.army_order(0, [sq], "guard", at.x, at.y)])
	var ids: Array = []
	for r in range(2, 5):
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if ids.size() >= n or maxi(absi(dx), absi(dy)) != r:
					continue
				var x := posmod(at.x + dx, Defs.WORLD_W)
				if c1.placement_error("campfire", x, at.y + dy) != "":
					continue
				var id: int = c1.place("campfire", x, at.y + dy)
				if id > 0:
					c1.debug_complete(id)
					ids.append(id)
	t.check(ids.size() == n, "setup: %d campfires placed (%d)" % [n, ids.size()])
	if ids.size() != n:
		return []
	s.step()   # (protection still on: the 30-tick pass cannot touch the setup)
	_strip(c1, ids)   # (anything the households started in that step)
	if open:
		s.relations.cols[1 * Rel.K_N + Rel.K_PROT_UNTIL] = s.tick
	var ld: int = s.army.squads.leader[sq]
	if ld < 0:
		ld = s.army.squads.members[sq][0]
	var lt := Vector2i(int(s.army.x[ld]) / AD.SUB, int(s.army.y[ld]) / AD.SUB)
	for id in ids:
		var b = c1.building(id)
		t.check(b != null and b.done and c1.dist_to_building(lt, b) <= Raids.LOOT_REACH_TILES,
			"setup: campfire %d finished and in reach of the squad" % id)
	t.check(c1.buildings.size() == n + 1, "setup: crate + %d campfires (%d)" % [n, c1.buildings.size()])
	return [s, ids, lt]

static func _dmg_sum(s) -> int:
	var tot := 0
	for k in s.relations.bdmg.keys():
		tot += int(s.relations.bdmg[k])
	return tot

func test_wd5_protected_and_shielded_take_nothing(t) -> void:
	var w := _siege_world(t, Defs.Difficulty.HARD, false, 2)
	if w.is_empty():
		return
	var s = w[0]
	var c1 = s.players[1].colony
	t.check(s.relations.protected(1, s.tick), "pid 1 still under its opening protection")
	for i in 40:
		s._rel_siege()
	t.check(s.relations.bdmg.is_empty() and c1.buildings.size() == 3 and not s.relations.pvp_seen,
		"protected: no building damage, nothing removed, hash gate closed (%d dmg, %d bldgs)" % [_dmg_sum(s), c1.buildings.size()])
	# offline shield (protection over, pid 1 offline past the grace)
	s.relations.cols[1 * Rel.K_N + Rel.K_PROT_UNTIL] = s.tick
	s.relations.cols[1 * Rel.K_N + Rel.K_ONLINE] = 0
	s.relations.cols[1 * Rel.K_N + Rel.K_OFF_SINCE] = s.tick - Rel.OFFLINE_GRACE_TICKS
	t.check(s.relations.shielded(1, s.tick) and not s.relations.protected(1, s.tick), "pid 1 offline-shielded, not protected")
	for i in 40:
		s._rel_siege()
	t.check(s.relations.bdmg.is_empty() and c1.buildings.size() == 3 and not s.relations.pvp_seen,
		"shielded: no building damage, nothing removed, hash gate closed")
	# units: combat._pvp_lands is relations.pvp_hit at damage time; a shielded victim's units take no hit
	t.check(not s.relations.pvp_hit(0, 1, s.tick), "shielded: a unit hit on pid 1 does not land")
	s.relations.cols[1 * Rel.K_N + Rel.K_ONLINE] = 1
	s.relations.cols[1 * Rel.K_N + Rel.K_PROT_UNTIL] = s.tick + 100
	t.check(not s.relations.pvp_hit(0, 1, s.tick), "protected: a unit hit on pid 1 does not land")

func test_wd5_chill_floor_defeat_once(t) -> void:
	var w := _siege_world(t, Defs.Difficulty.CHILL, true, 4)
	if w.is_empty():
		return
	var s = w[0]
	var c1 = s.players[1].colony
	var crate_id: int = int(c1.buildings[0].id)
	var hp: int = Rel.building_hp("campfire")
	t.check(hp == maxi(Rel.BLD_HP_MIN, 18 * Rel.BLD_HP_PER_COST), "campfire HP from its cost (%d)" % hp)
	s._rel_siege()
	t.check(s.relations.bdmg.size() == 1 and _dmg_sum(s) == MEN * Rel.BLD_DMG_PER_MAN and s.relations.pvp_seen,
		"one pass: one building takes men x %d (%d)" % [Rel.BLD_DMG_PER_MAN, _dmg_sum(s)])
	var calls := 1
	while c1.buildings.size() > 4 and calls < 200:
		s._rel_siege()
		calls += 1
	t.check(c1.buildings.size() == 4 and s.relations.defeats(1) == 0 and not s.relations.protected(1, s.tick),
		"first fall above the floor: no defeat (%d bldgs, %d calls)" % [c1.buildings.size(), calls])
	t.check(calls == (hp + MEN * Rel.BLD_DMG_PER_MAN - 1) / (MEN * Rel.BLD_DMG_PER_MAN), "falls at its HP (%d calls)" % calls)
	while c1.buildings.size() > 3 and calls < 400:
		s._rel_siege()
		calls += 1
	t.check(c1.buildings.size() == 3 and s.relations.defeats(1) == 1 and s.relations.protected(1, s.tick),
		"reaching the floor: defeated once, re-protected (%d bldgs, %d defeats)" % [c1.buildings.size(), s.relations.defeats(1)])
	t.check(int(s.raids.cols[1 * Raids.K_N + Raids.K_PROT_FROM]) == s.tick and s.raids.colony_protected(1, s.tick),
		"raids H11: the defeat renews raid protection from now")
	var d0 := _dmg_sum(s)
	for i in 40:
		s._rel_siege()
	t.check(c1.buildings.size() == 3 and _dmg_sum(s) == d0, "re-protected: nothing more")
	s.relations.cols[1 * Rel.K_N + Rel.K_PROT_UNTIL] = s.tick
	for i in 40:
		s._rel_siege()
	t.check(c1.buildings.size() == 3 and _dmg_sum(s) == d0 and s.relations.defeats(1) == 1,
		"the Chill floor: the last %d buildings take no damage (%d dmg)" % [Rel.CHILL_KEEP, _dmg_sum(s) - d0])
	t.check(int(c1.buildings[0].id) == crate_id and String(c1.buildings[0].kind) == "crate", "the crate still stands first")

func test_wd5_hard_elimination_credits_killer(t) -> void:
	var w := _siege_world(t, Defs.Difficulty.HARD, true, 1)
	if w.is_empty():
		return
	var s = w[0]
	var c1 = s.players[1].colony
	var c0 = s.players[0].colony
	var bid: int = int(w[1][0])
	_set_stock(c1, {0: 200})
	_set_stock(c0, {})
	var hp: int = Rel.building_hp("campfire")
	t.check(s.relations.add_bld_damage(1, bid, hp - 1) == hp - 1 and s.relations.bld_damage(1, bid) == hp - 1, "damage map add/read")
	s._rel_siege()
	t.check(c1.building(bid) == null and c1.buildings.size() == 1 and String(c1.buildings[0].kind) == "crate",
		"the last campfire fell, the crate stands (%d bldgs)" % c1.buildings.size())
	t.check(s.relations.eliminated(1) and s.relations.killer(1) == 0 and s.relations.defeats(1) == 1,
		"Hard: eliminated, killer = pid 0 (killer %d, defeats %d)" % [s.relations.killer(1), s.relations.defeats(1)])
	t.check(s.relations.bdmg.is_empty() and not s.relations.to_dict().has("bdmg"), "the fallen building's damage entry is gone")
	t.check(Sim._rel_siege_target(c1, Vector2i(int(c1.buildings[0].x), int(c1.buildings[0].y)), Raids.LOOT_REACH_TILES) == null,
		"the crate is never a siege target")
	var before: int = c0.stock_total()
	s._rel_restarts()
	t.check(s.relations.restart_count() == 0 and s.relations.defeats(1) == 1, "the restart was served once")
	t.check(c0.stock_total() - before == Rel.elim_loot(200),
		"the killer is credited the elimination loot (%d of %d)" % [c0.stock_total() - before, Rel.elim_loot(200)])
	t.check(s.players[1].colony != null and not s.relations.eliminated(1), "pid 1 has a fresh colony")

func test_wd5_crate_never_falls(t) -> void:
	var w := _siege_world(t, Defs.Difficulty.CHILL, true, 1)
	if w.is_empty():
		return
	var s = w[0]
	var c1 = s.players[1].colony
	# Chill with 2 buildings is under the floor: nothing; Hard world below takes the campfire, never the crate
	for i in 60:
		s._rel_siege()
	t.check(c1.buildings.size() == 2 and s.relations.bdmg.is_empty(), "Chill, crate + 1: under the floor, nothing")
	var w2 := _siege_world(t, Defs.Difficulty.HARD, true, 1)
	if w2.is_empty():
		return
	var s2 = w2[0]
	var c2 = s2.players[1].colony
	var crate_id: int = int(c2.buildings[0].id)
	for i in 200:
		s2._rel_siege()
	t.check(c2.buildings.size() == 1 and int(c2.buildings[0].id) == crate_id, "Hard: the campfire fell, the crate never does")
	t.check(not s2.relations.bdmg.has((1 << Rel.BLD_SHIFT) | crate_id), "the crate takes no damage")

func test_wd5_prune_and_save_keys(t) -> void:
	var s1 = Sim.new()
	s1.new_game(SEED)
	t.check(not s1.to_dict().has("relations") and not s1.relations.to_dict().has("bdmg"), "N=1: no relations key, no bdmg key")
	var w := _siege_world(t, Defs.Difficulty.HARD, true, 2)
	if w.is_empty():
		return
	var s = w[0]
	var c1 = s.players[1].colony
	t.check(not s.relations.to_dict().has("bdmg"), "empty damage map: no bdmg key")
	s.relations.add_bld_damage(1, int(w[1][0]), 10)
	var d: Dictionary = s.to_dict()
	t.check(d.has("relations") and d["relations"].has("bdmg"), "a damaged building: the bdmg key is saved")
	c1._remove_building(c1.building(int(w[1][0])))   # gone by another path (demolish, fire)
	s.relations.cols[1 * Rel.K_N + Rel.K_PROT_UNTIL] = s.tick + 1000
	s._rel_siege()
	t.check(s.relations.bdmg.is_empty() and not s.relations.to_dict().has("bdmg"), "a gone building's entry is pruned")

func test_wd5_twins_and_save_load_mid_siege(t) -> void:
	var wa := _siege_world(t, Defs.Difficulty.HARD, true, 2)
	var wb := _siege_world(t, Defs.Difficulty.HARD, true, 2)
	if wa.is_empty() or wb.is_empty():
		return
	var a = wa[0]
	var b = wb[0]
	t.check(a.state_hash() == b.state_hash(), "twins start equal")
	var q = null
	var seen := false
	var diverged := -1
	var ca = a.players[1].colony
	var fell := false
	for i in 600:
		var nb: int = ca.buildings.size()
		a.step()
		if ca.buildings.size() < nb:
			fell = true
		b.step()
		if a.tick % 30 == 0 and a.state_hash() != b.state_hash() and diverged < 0:
			diverged = a.tick
		if q == null and not a.relations.bdmg.is_empty():
			seen = true
			q = _copy(a)
			t.check(q != null, "save/load mid-siege")
			if q == null:
				return
			t.check(q.relations._bld_flat() == a.relations._bld_flat() and q.state_hash() == a.state_hash(),
				"the damage map survives save/load (%s)" % str(q.relations._bld_flat()))
		elif q != null:
			q.step()
	t.check(seen, "the siege damaged a building")
	t.check(diverged < 0, "twin sims hash equal through the siege (diverged at %d)" % diverged)
	t.check(q != null and q.state_hash() == a.state_hash() and q.players[1].colony.buildings.size() == a.players[1].colony.buildings.size(),
		"the loaded copy runs on with an equal hash")
	t.check(fell, "the siege destroyed a building (%d bldgs, %d defeats)" % [ca.buildings.size(), a.relations.defeats(1)])
