extends RefCounted
## Army wave 1, wire-b2: raids DORMANT rule (coordinator Decision 1). A Sim-owned (lazy) Raids is not hashed or saved
## until its first army event (a launch, a camp touched, a call-off); a load without the key rebuilds the camps from
## the seed, the players' homes and joined ticks, the difficulty and relations' presence. Pinned = saved, not hashed.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Raids = preload("res://sim/army/raids.gd")
const AD = preload("res://sim/army/army_defs.gd")
const SaveSystem = preload("res://sim/save_system.gd")

static func _lazy() -> Raids:
	var r := Raids.new()
	r.lazy = true
	r.setup(4242, Defs.Difficulty.HARD)
	return r

## Standalone: an unbroken dormant run and rebuild() agree on every camp field and the next event; both then wake on
## the same tick with equal hash words.
func test_wr_rebuild_equals_unbroken(t) -> void:
	var a := _lazy()
	a.set_colony(0, 1000, 300, 0, 1000, 0, false)   # defence 1000: risk blocks every launch (stays dormant)
	a.run_until(5000)
	a.set_colony(1, 1400, 320, 0, 1000, 5001, false)
	a.run_until(Defs.DAY_TICKS * 5)
	t.check(not a.awake and a.camp_count() > 0, "dormant with camps")
	t.check(a.canonical().is_empty() and a.to_dict().is_empty(), "dormant = not hashed, not saved")
	var b := _lazy()
	b.rebuild([[0, 1000, 300, 0], [1, 1400, 320, 5001]], Defs.DAY_TICKS * 5)
	t.check(a.camps == b.camps, "rebuilt camps == unbroken camps")
	t.check(a._next_event == b._next_event and a._next_world == b._next_world, "rebuilt schedule")
	for r in [a, b]:   # defence gone: the next turn launches
		r.set_colony(0, 1000, 300, 500, 0, 0, false)
		r.set_colony(1, 1400, 320, 500, 0, 5001, false)
	var woke := -1
	for k in Defs.DAY_TICKS * 2:
		var tk := Defs.DAY_TICKS * 5 + 1 + k
		a.tick(tk)
		b.tick(tk)
		if a.awake != b.awake or a.canonical() != b.canonical():
			t.check(false, "diverged at %d" % tk)
			return
		if a.awake and woke < 0:
			woke = tk
	t.check(woke > 0 and not a.canonical().is_empty() and not a.to_dict().is_empty(), "woke on a launch, then hashed")

## Sim: save and load a dormant world mid-way; its hashes match the unbroken run after (and through the wake).
func test_wr_sim_dormant_save_load(t) -> void:
	var s = Sim.new()
	s.new_game(9001)
	s.enqueue({"type": "difficulty", "value": 2, "tick": 0})
	for i in Defs.DAY_TICKS + 3000:
		s.step()
	t.check(s.raids.camp_count() > 0 and not s.raids.awake, "camps exist, dormant")
	t.check(not s.to_dict().has("raids"), "dormant raids not saved")
	var q = Sim.new()
	var err: String = SaveSystem.from_json(SaveSystem.to_json(s, 1), q)
	t.check(err == "" and q.state_hash() == s.state_hash(), "loaded hash == live hash")
	t.check(q.raids.camps == s.raids.camps and q.raids._next_event == s.raids._next_event, "camps rebuilt exactly")
	var woke := -1
	for k in Defs.DAY_TICKS * 3:
		s.step()
		q.step()
		if s.raids.awake != q.raids.awake or s.raids.canonical() != q.raids.canonical():
			t.check(false, "raids diverged at tick %d" % s.tick)
			return
		if k % 30 == 0 and s.state_hash() != q.state_hash():
			t.check(false, "hash diverged at tick %d" % s.tick)
			return
		if s.raids.awake and woke < 0:
			woke = s.tick
		if woke > 0 and s.tick > woke + 600:
			break
	t.check(s.state_hash() == q.state_hash(), "equal at the end")
	t.check(woke > 0, "a Hard raid launched within 4 days (woke)")

## Peaceful: no camp ever; a difficulty change after events ran pins (saved, not hashed) and loads exactly.
func test_wr_peaceful_and_pin(t) -> void:
	var s = Sim.new()
	s.new_game(77)
	s.enqueue({"type": "difficulty", "value": 0, "tick": 0})
	for i in 600:
		s.step()
	t.check(s.raids.camp_count() == 0, "Peaceful: no camps")
	s.enqueue({"type": "difficulty", "value": 1, "tick": s.tick})
	for i in Defs.DAY_TICKS + 30:
		s.step()
	t.check(s.raids.pinned and not s.raids.awake and s.raids.canonical().is_empty(), "pinned, not hashed")
	t.check(s.to_dict().has("raids"), "pinned raids saved")
	var q = Sim.new()
	SaveSystem.from_json(SaveSystem.to_json(s, 1), q)
	t.check(q.raids.camps == s.raids.camps and q.raids.pinned, "pinned load exact")

## H2/H6: a Hard raid arrives as BANDIT squads (party rows, ASSAULT, the target's families noted); a mid-party save
## loads to the same hash and stays equal; the party robs, walks out and is resolved (its men gone); a copy whose
## raiders all die is resolved by the wipe hook (_on_army_dead).
func test_wr_party_lifecycle(t) -> void:
	var s = Sim.new()
	s.new_game(9001)
	s.enqueue({"type": "difficulty", "value": 2, "tick": 0})
	var cap: int = Defs.DAY_TICKS * 5
	while s.raids.parties.is_empty() and s.tick < cap:
		s.step()
	if s.raids.parties.is_empty():
		t.check(false, "a party materialized within 5 days")
		return
	var rid: int = s.raids.party_raids()[0]
	var info: Dictionary = s.raids.raid_info(rid)
	t.check(int(info.state) == Raids.RS_ASSAULT, "party is assaulting")
	var men := 0
	for sq in s.raids.party_squads(rid):
		men += s.army.squads.size(sq)
		t.check(s.army.squads.size(sq) <= AD.SQUAD_MAX, "squad within SQUAD_MAX")
	t.check(men == int(info.units) and men > 0, "every raider on the map (%d of %d)" % [men, int(info.units)])
	var fam = s.player(int(info.pid)).families
	t.check(fam == null or not fam._raids.is_empty(), "families noted the raid")
	var q = Sim.new()
	var err: String = SaveSystem.from_json(SaveSystem.to_json(s, 1), q)
	t.check(err == "" and q.state_hash() == s.state_hash(), "mid-party load hash == live hash")
	t.check(q.raids.parties == s.raids.parties, "party rows loaded")
	var w = Sim.new()
	SaveSystem.from_json(SaveSystem.to_json(s, 1), w)
	for k in 900:
		s.step()
		q.step()
		if k % 30 == 0 and s.state_hash() != q.state_hash():
			t.check(false, "mid-party hash diverged at tick %d" % s.tick)
			return
	t.check(s.state_hash() == q.state_hash(), "mid-party runs equal after 900 ticks")
	var loot := 0
	var left := false
	var end: int = s.tick + Defs.DAY_TICKS * 2
	while s.tick < end and not s.raids.raid_info(rid).is_empty():
		loot = maxi(loot, s.raids.raid_loot(rid))
		left = left or s.raids.raid_state(rid) == Raids.RS_LEAVING
		s.step()
	t.check(s.raids.raid_info(rid).is_empty() and s.raids.party_squads(rid).is_empty(), "party resolved")
	t.check(left, "the party turned back (LEAVING)")
	t.check(loot > 0, "the party robbed (loot %d)" % loot)
	var wipe := PackedInt32Array()
	for sq in w.raids.party_squads(rid):
		wipe.append_array(w.army.squads.members[sq])
	for u in wipe:
		w.army.kill(u)
	t.check(w.raids.raid_info(rid).is_empty() and w.raids.party_squads(rid).is_empty(), "wiped party resolved")

## away-fix 2: a shield that goes up while the bandits are already in the field: they turn back with nothing and say so
## once. The same party in a twin world without the shield robs. ("How" the shield came: he left, or a new landing.)
func test_wr_shield_goes_up_during_the_raid(t) -> void:
	var s = Sim.new()
	s.new_game(9001)
	s.enqueue({"type": "difficulty", "value": 2, "tick": 0})
	var cap: int = Defs.DAY_TICKS * 5
	while s.raids.parties.is_empty() and s.tick < cap:
		s.step()
	if s.raids.parties.is_empty():
		t.check(false, "a party materialized within 5 days")
		return
	var rid: int = s.raids.party_raids()[0]
	var text: String = SaveSystem.to_json(s, 1)
	for how: String in ["none", "away", "new"]:
		var w = Sim.new()
		SaveSystem.from_json(text, w)
		if how == "new":
			w.raids.reprotect(0, w.tick)
		elif how == "away":
			w.raids.set_presence(0, false, w.tick)
			w.raids.past_grace(0, w.tick)
		t.check(w.raids.colony_shielded(0, w.tick) == (how != "none"), how + ": the shield")
		t.check(w.raids.raid_state(rid) == Raids.RS_ASSAULT, how + ": they are here")
		var end: int = w.tick + Defs.DAY_TICKS * 2
		while w.tick < end and w.raids.raid_state(rid) == Raids.RS_ASSAULT:
			w.step()
		t.check(w.raids.raid_state(rid) == Raids.RS_LEAVING, how + ": they turned back")
		var back := 0
		var carried := 0
		for e in w.events:
			back += int(String(e).ends_with("turned back. They took nothing."))
			carried += int(String(e).contains("carried off"))
		if how == "none":
			t.check(w.raids.raid_loot(rid) > 0 and carried > 0 and back == 0, "no shield: loot %d, %d and %d lines" % [w.raids.raid_loot(rid), carried, back])
		else:
			t.check(w.raids.raid_loot(rid) == 0, "%s: they carried off %d" % [how, w.raids.raid_loot(rid)])
			t.check(back == 1 and carried == 0, "%s: %d lines say they took nothing, %d that they did" % [how, back, carried])

## away-fix 9: the same shield while they are still on their way: they turn round within a second, and from the first tick
## on nothing of his is hurt by them (soldier, hero, wall, a shell in the air). The twin without the shield is hurt.
func test_wr_shield_spares_what_is_his(t) -> void:
	var s = Sim.new()
	s.new_game(9001)
	s.enqueue({"type": "difficulty", "value": 2, "tick": 0})
	var cap: int = Defs.DAY_TICKS * 5
	while s.raids.parties.is_empty() and s.tick < cap:
		s.step()
	if s.raids.parties.is_empty():
		t.check(false, "a party materialized within 5 days")
		return
	var rid: int = s.raids.party_raids()[0]
	var text: String = SaveSystem.to_json(s, 1)
	for how: String in ["none", "away", "new"]:
		var w = Sim.new()
		SaveSystem.from_json(text, w)
		if how == "new":
			w.raids.reprotect(0, w.tick)
		elif how == "away":
			w.raids.set_presence(0, false, w.tick)
			w.raids.past_grace(0, w.tick)
		var from: int = w.tick
		w.step()
		var hurt := harm(t, w, w.army.squads.members[w.raids.party_squads(rid)[0]][0], AD.Faction.BANDIT)
		t.check(hurt == ([true, true, true, true] if how == "none" else [false, false, false, false]),
			"%s: hurt [soldier, hero, wall, shell] = %s" % [how, hurt])
		while w.tick < from + 31:
			w.step()
		var info: Dictionary = w.raids.raid_info(rid)      # {} = gone from the map already: they turned round at its edge
		if how != "none":
			t.check(info.is_empty() or int(info.state) == Raids.RS_LEAVING, "%s: they come on: %s" % [how, info])
			continue
		var lead: int = w.army.squads.members[w.raids.party_squads(rid)[0]][0]
		t.check(int(info.state) != Raids.RS_LEAVING, "nobody is shielded and they turn round")
		t.check(maxi(absi(Defs.wrap_dx(w.army.x[lead] / AD.SUB, int(info.target[0]))), absi(w.army.y[lead] / AD.SUB - int(info.target[1]))) > Raids.LOOT_REACH_TILES, "still on their way")

## What soldier u of faction fac can do to player 0 on this tick: [his soldier, his hero, his wall, a shell on his soldier].
static func harm(t, w, u: int, fac: int) -> Array:
	var army = w.army
	army.sim = w                     # (as in a tick: Army.tick binds the sim, Sim._walls_sync the walls)
	army.set_walls(w.colony.walls)
	var x: int = army.x[u] / AD.SUB
	var y: int = army.y[u] / AD.SUB
	var out := []
	var v: int = army.spawn("militia", AD.player_faction(0), x * AD.SUB, y * AD.SUB)
	var hp: int = army.hp[v]
	army.strike(u, v, AD.SUB * AD.SUB, false)
	out.append(army.hp[v] < hp)
	w.hero_guard = 0
	w.hero_down = 0
	w.hero_hp = Defs.HERO_HP
	for i in 10:
		army.strike_hero(u, 0)
	out.append(w.hero_hp < Defs.HERO_HP)
	var at := Vector2i(-1, -1)
	for d in range(1, 12):
		if w.colony.walls.place(x + d, y, "stone_wall", AD.player_faction(0), 0) == "":
			at = Vector2i(x + d, y)
			break
	t.check(at.x >= 0, "room for a wall")
	hp = w.colony.walls.hp_at(at.x, at.y)
	for i in 40:
		if w.colony.walls.hp_at(at.x, at.y) == hp:
			army.strike_wall(u, at.x, at.y)
	out.append(w.colony.walls.hp_at(at.x, at.y) < hp)
	var g: int = army.spawn("mortar", fac, x * AD.SUB, y * AD.SUB)
	hp = army.hp[v]
	army.shell_push(g, army.x[v], army.y[v], w.tick, 10000, 60 * AD.MILLI, 1000, 0)
	army._impact(army.shells_n - 1)
	army.shells_n -= 1
	out.append(army.hp[v] < hp)
	army.kill(g)
	army.kill(v)
	army.sim = null
	return out
