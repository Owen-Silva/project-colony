extends RefCounted
## Lane MP-WORLD, army half (multiplayer stage 2, net/MP_CONTRACT.md section 7 "MP-WORLD"): the army in an N-player
## world. Pure tests, no nodes.
## 1. factions: FACTION_MAX 24, ArmyDefs' player helpers agree with Player.faction_of, two player factions are never
##    hostile (both ways, and in combat's HOS tables), a player vs bandit / beast / civ still is;
## 2. army_spawn validates and spawns every player faction 16..20; a player-1 unit is DOWNED like player 0's;
## 3. N=2, PvP OFF: player 1's squad next to player 0's hero and squad never targets either over a run (PvP ON is
##    covered by tests/test_army_wire_b.gd);
## 4. N=2: bandits next to player 1's hero target it (id -3), never player 0's (-2), and hurt it; the save hashes equal;
## 5. army_focus is per player: by=1 does not clear player 0's list; the LOD makes both points HOT; round trip;
## 6. another player's squad ignores army_order / squad_set (end to end through Sim._apply); the owner's does not;
## 7. N=1: the army save has no new key and a save round trip hashes equal (live vs loaded, then 60 ticks on).

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Army = preload("res://sim/army/army.gd")
const AD = preload("res://sim/army/army_defs.gd")
const CA = preload("res://sim/army/commands_army.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const Player = preload("res://sim/player.gd")
const Commands = preload("res://sim/commands.gd")

const SEED := 424242
const SEED_B := 9917

static func _by(cmd: Dictionary, by) -> Dictionary:
	if by != null:
		cmd["by"] = int(by)
	return cmd

static func _apply_now(s, cmds: Array) -> void:
	for c in cmds:
		c["tick"] = s.tick
		s.enqueue(c)
	s.apply_due()

static func _wrap_dx(a: int, b: int) -> int:
	var dx := absi(a - b)
	return mini(dx, Defs.WORLD_W - dx)

## A fresh 2-player world (as tests/test_mp_core.gd's _duo). [] on failure.
static func _duo(t, seed: int) -> Array:
	var s = Sim.new()
	s.new_game(seed)
	var p = s.add_player("Sam", "Free Folk", 1)
	if p == null:
		var h: Vector2i = s.players[0].colony.home
		p = s.add_player("Sam", "Free Folk", 1, s.find_landing(posmod(h.x + 400, Defs.WORLD_W), h.y))
	t.check(p != null and s.players.size() == 2, "add_player failed")
	if p == null or s.players.size() != 2:
		return []
	return [s, p]

static func _hero_tile(s, pid: int) -> Vector2i:
	var h = s.players[pid].hero
	return Vector2i(int(h.x) / Defs.SUB, int(h.y) / Defs.SUB)

## The newest live squad of faction f (-1 none).
static func _squad_of(s, f: int) -> int:
	var best := -1
	for i in s.army.squads.n:
		if s.army.squads.is_live(i) and int(s.army.squads.faction[i]) == f:
			best = i
	return best

static func _spawn(s, kind: String, f: int, at: Vector2i, n: int) -> int:
	_apply_now(s, [CA.army_spawn(0, kind, f, at.x, at.y, n)])
	return _squad_of(s, f)

static func _roundtrip(t, s, what: String):
	var copy = Sim.new()
	var err: String = SaveSystem.from_json(SaveSystem.to_json(s, 1), copy)
	t.check(err == "", "%s: load error %s" % [what, err])
	t.check(copy.state_hash() == s.state_hash(), "%s: loaded hash != live hash" % what)
	return copy

# --- 1. Factions ------------------------------------------------------------------------------------------------------

func test_mpa_factions(t) -> void:
	t.check(AD.FACTION_MAX == 24, "FACTION_MAX %d (want 24)" % AD.FACTION_MAX)
	t.check(AD.PLAYER_FAC_BASE == Player.FACTION_BASE and AD.PLAYERS_MAX == Player.MAX, "ArmyDefs' player constants != Player's")
	for pid in Player.MAX:
		var f := Player.faction_of(pid)
		t.check(AD.player_faction(pid) == f, "player_faction(%d) %d != Player.faction_of %d" % [pid, AD.player_faction(pid), f])
		t.check(AD.faction_pid(f) == pid and AD.is_player(f), "faction %d: faction_pid %d / is_player false" % [f, AD.faction_pid(f)])
		t.check(f < AD.FACTION_MAX, "player %d's faction %d >= FACTION_MAX" % [pid, f])
		for q in Player.MAX:
			var g := Player.faction_of(q)
			t.check(not AD.hostile(f, g), "players %d and %d hostile" % [pid, q])
			t.check(Army.HOS0[f * AD.FACTION_MAX + g] == 0, "combat HOS: players %d and %d hostile" % [pid, q])
			t.check((Army.HOSM0[f] & (1 << g)) == 0, "combat HOSM: player %d scans player %d" % [pid, q])
		for o in [AD.Faction.CIV_FIRST, AD.Faction.CIV_FIRST + 9]:   # civs-c1: at peace until diplo.gd says war
			t.check(not AD.hostile(f, o) and not AD.hostile(o, f), "player %d vs civ faction %d hostile" % [pid, o])
			t.check(Army.HOS0[f * AD.FACTION_MAX + o] == 0 and Army.HOS0[o * AD.FACTION_MAX + f] == 0, "HOS: player %d vs civ %d" % [pid, o])
		for o in [AD.Faction.BANDIT, AD.Faction.BEAST]:
			t.check(AD.hostile(f, o) and AD.hostile(o, f), "player %d vs faction %d not hostile" % [pid, o])
			t.check(Army.HOS0[f * AD.FACTION_MAX + o] == 1 and Army.HOS0[o * AD.FACTION_MAX + f] == 1, "HOS: player %d vs %d" % [pid, o])
	for f in [AD.Faction.BANDIT, AD.Faction.BEAST, AD.Faction.CIV_FIRST, 15, 21, 22, 23]:
		t.check(not AD.is_player(f) and AD.faction_pid(f) == -1, "faction %d counted as a player" % f)
	t.check(AD.hostile(AD.Faction.BANDIT, AD.Faction.BEAST) and not AD.hostile(AD.Faction.BANDIT, AD.Faction.BANDIT),
		"non-player hostility changed")
	t.check(not AD.hostile(AD.Faction.CIV_FIRST, AD.Faction.CIV_FIRST + 1), "two civs hostile by default")
	t.check(AD.hostile(AD.Faction.BANDIT, AD.Faction.CIV_FIRST), "bandits and civs no longer hostile")

# --- 2. army_spawn for player factions ------------------------------------------------------------------------------

func test_mpa_spawn_player_factions(t) -> void:
	var s = Sim.new()
	s.new_game(SEED)
	var h: Vector2i = s.colony.home
	for pid in range(1, Player.MAX):
		var f := Player.faction_of(pid)
		var c := CA.army_spawn(s.tick, "militia", f, h.x + 4 + pid, h.y + 8, 2)
		t.check(CA.validate(c) == "", "army_spawn faction %d refused: %s" % [f, CA.validate(c)])
		var sq := _spawn(s, "militia", f, Vector2i(h.x + 4 + pid * 2, h.y + 8), 2)
		t.check(sq >= 0 and s.army.squads.members[sq].size() == 2, "no 2-unit squad of faction %d" % f)
	t.check(CA.validate(CA.army_spawn(0, "militia", AD.FACTION_MAX, h.x, h.y)) != "", "faction FACTION_MAX accepted")
	# a player's man is downed (rescuable), a bandit dies: player 1 now follows player 0's rule
	var a = s.army
	var downs := {}
	for f in [0, Player.faction_of(1), AD.Faction.BANDIT]:
		var u: int = a.spawn("militia", f, (h.x - 6) * Defs.SUB, (h.y - 6 - f) * Defs.SUB)
		for i in 40:
			a.damage(u, 100 * AD.MILLI)
		downs[f] = int(a.state[u])
	t.check(downs[0] == AD.St.DOWNED and downs[Player.faction_of(1)] == AD.St.DOWNED,
		"player units not DOWNED: %s" % str(downs))
	t.check(downs[AD.Faction.BANDIT] == AD.St.FREE, "the bandit was not killed: %s" % str(downs))

# --- 3. Players never fight each other ------------------------------------------------------------------------------

func test_mpa_players_never_fight(t) -> void:
	var r := _duo(t, SEED)
	if r.is_empty():
		return
	var s = r[0]
	_apply_now(s, [_by(Commands.pvp(0, false), -1)])   # PvP off: players are never hostile (PvP on: test_army_wire_b)
	var a = s.army
	var f1 := Player.faction_of(1)
	var ht := _hero_tile(s, 0)
	var sq1 := _spawn(s, "swordsman", f1, ht + Vector2i(2, 0), 4)
	var sq0 := _spawn(s, "militia", 0, ht + Vector2i(4, 1), 4)
	t.check(sq1 >= 0 and sq0 >= 0, "squads not spawned")
	if sq1 < 0 or sq0 < 0:
		return
	_apply_now(s, [_by(CA.army_order(0, [sq1], "engage", ht.x + 1, ht.y), 1)])   # walk right at player 0's things
	var bad := ""
	var hp0 := 0
	for u in a.n:
		if a.state[u] != AD.St.FREE:
			hp0 += int(a.hp[u])
	for i in 600:
		s.step()
		for u in a.n:
			if a.state[u] == AD.St.FREE:
				continue
			var v: int = a.target[u]
			if v <= -2 and AD.is_player(int(a.faction[u])):
				bad = "unit %d (faction %d) targets hero %d" % [u, a.faction[u], -2 - v]
			elif v >= 0 and AD.is_player(int(a.faction[u])) and AD.is_player(int(a.faction[v])):
				bad = "unit %d (faction %d) targets unit %d (faction %d)" % [u, a.faction[u], v, a.faction[v]]
		if bad != "":
			break
	t.check(bad == "", "players fought: %s (tick %d)" % [bad, s.tick])
	var hp1 := 0
	for u in a.n:
		if a.state[u] != AD.St.FREE:
			hp1 += int(a.hp[u])
	t.check(hp1 == hp0, "unit hp changed %d -> %d with only players' units about" % [hp0, hp1])
	t.check(a.hero_frac == 0 and a.hero_frac_mp.size() == 0, "a hero was struck (%d, %s)" % [a.hero_frac, a.hero_frac_mp])
	t.check(s.acting == 0, "acting %d after the run" % s.acting)

# --- 4. Bandits hunt player 1's hero --------------------------------------------------------------------------------

func test_mpa_bandits_target_hero1(t) -> void:
	var r := _duo(t, SEED_B)
	if r.is_empty():
		return
	var s = r[0]
	var a = s.army
	var h1 = s.players[1].hero
	var sq := _spawn(s, "bandit_thug", AD.Faction.BANDIT, _hero_tile(s, 1) + Vector2i(3, 0), 4)
	# an enemy row somewhere (out of sight): units look round only while a hostile faction has rows (Army._foe)
	_spawn(s, "militia", Player.faction_of(1), _hero_tile(s, 1) + Vector2i(0, 40), 1)
	t.check(sq >= 0, "no bandit squad")
	if sq < 0:
		return
	var saw3 := false
	var saw2 := false
	var hurt := false
	var hp_start: int = h1.hp
	for i in 1200:
		s.step()
		for u in a.squads.members[sq]:
			saw3 = saw3 or int(a.target[u]) == -3
			saw2 = saw2 or int(a.target[u]) == -2
		hurt = hurt or int(h1.hp) < hp_start or int(h1.down) > 0
		if saw3 and hurt and i > 300:
			break
	t.check(saw3, "no bandit ever targeted player 1's hero (-3)")
	t.check(not saw2, "a bandit next to player 1 targeted player 0's hero (-2)")
	t.check(hurt, "player 1's hero never took army damage (hp %d, down %d)" % [h1.hp, h1.down])
	t.check(s.acting == 0, "acting %d after the run" % s.acting)
	var copy = _roundtrip(t, s, "N=2 bandit run")
	for i in 90:
		s.step()
		copy.step()
	t.check(copy.state_hash() == s.state_hash(), "N=2 bandit run: loaded copy diverged 90 ticks on")

# --- 5. army_focus per player ---------------------------------------------------------------------------------------

## n tiles at least `gap` tiles (x wrap, Chebyshev) from every hero, every home and each other; [] when not found.
static func _far_points(s, n: int, gap: int) -> Array:
	var h: Vector2i = s.players[0].colony.home
	var avoid: Array = []
	for pid in s.players.size():
		avoid.append(s.players[pid].colony.home)
		avoid.append(_hero_tile(s, pid))
	var out: Array = []
	for k in 400:
		var c := Vector2i(posmod(h.x + (gap + 3) * (k + 1), Defs.WORLD_W), clampi(h.y + (k * 17) % 61 - 30, 8, Defs.WORLD_H - 8))
		var ok: bool = s.world.passable(c.x, c.y)
		for q in avoid:
			if maxi(_wrap_dx(c.x, q.x), absi(c.y - q.y)) < gap:
				ok = false
		if ok:
			out.append(c)
			avoid.append(c)
			if out.size() == n:
				return out
	return []

func test_mpa_focus_per_player(t) -> void:
	var r := _duo(t, SEED)
	if r.is_empty():
		return
	var s = r[0]
	var a = s.army
	var fp := _far_points(s, 3, AD.HOT_RADIUS / AD.SUB + 16)
	t.check(fp.size() == 3, "no 3 far points")
	if fp.size() != 3:
		return
	var pa: Vector2i = fp[0]
	var pb: Vector2i = fp[1]
	var pc: Vector2i = fp[2]
	var sa := _spawn(s, "brute", AD.Faction.BEAST, pa, 1)
	var sb := _spawn(s, "swarmer", AD.Faction.BEAST, pb, 1)
	var sc := _spawn(s, "bandit_thug", AD.Faction.BANDIT, pc, 1)
	_apply_now(s, [_by(CA.army_focus(0, [[pa.x, pa.y]]), 0)])
	_apply_now(s, [_by(CA.army_focus(0, [[pb.x, pb.y]]), 1)])
	t.check(a.focus.size() == 2 and a.focus[0] == pa.x * AD.SUB + AD.SUB / 2, "player 1's army_focus replaced player 0's: %s" % a.focus)
	t.check(a.focus_mp.size() == 1 and a.focus_mp[0].size() == 2 and a.focus_mp[0][0] == pb.x * AD.SUB + AD.SUB / 2,
		"player 1's focus not kept: %s" % str(a.focus_mp))
	for i in AD.LOD_TICKS + 1:
		s.step()
	t.check(a.squads.lod[sa] == AD.Lod.HOT, "player 0's focus point is not HOT")
	t.check(a.squads.lod[sb] == AD.Lod.HOT, "player 1's focus point is not HOT")
	t.check(a.squads.lod[sc] == AD.Lod.WARM, "an unfocused far squad is not WARM (the LOD test would be vacuous)")
	t.check(a.to_dict().has("focus_mp"), "focus_mp not saved")
	var copy = _roundtrip(t, s, "focus")
	t.check(copy.army.focus_mp.size() == 1 and copy.army.focus_mp[0] == a.focus_mp[0], "focus_mp lost on load")
	# player 1 clears its own list only; player 0's stays
	_apply_now(s, [_by(CA.army_focus(0, []), 1)])
	t.check(a.focus.size() == 2 and a.focus_mp[0].is_empty(), "clearing player 1's focus touched player 0's")
	t.check(not a.to_dict().has("focus_mp"), "an empty focus_mp still saved")
	for i in AD.LOD_TICKS:
		s.step()
	t.check(a.squads.lod[sb] == AD.Lod.WARM and a.squads.lod[sa] == AD.Lod.HOT, "LOD after player 1 cleared its focus")

# --- 6. Squad orders are owner-checked ------------------------------------------------------------------------------

func test_mpa_squad_orders_owner_checked(t) -> void:
	var r := _duo(t, SEED_B)
	if r.is_empty():
		return
	var s = r[0]
	var a = s.army
	var at := _hero_tile(s, 1) + Vector2i(3, 3)
	var sq := _spawn(s, "militia", Player.faction_of(1), at, 3)
	t.check(sq >= 0, "no player-1 squad")
	if sq < 0:
		return
	var st0: int = a.squads.stance[sq]
	var ox0: int = a.squads.ox[sq]
	_apply_now(s, [_by(CA.army_order(0, [sq], "move", at.x + 10, at.y), 0)])
	_apply_now(s, [_by(CA.squad_set(0, sq, "stance", (st0 + 1) % 3), 0)])
	t.check(a.squads.ox[sq] == ox0 and a.squads.stance[sq] == st0, "player 0's orders moved player 1's squad")
	_apply_now(s, [_by(CA.army_order(0, [sq], "move", at.x + 10, at.y), 1)])
	_apply_now(s, [_by(CA.squad_set(0, sq, "stance", (st0 + 1) % 3), 1)])
	t.check(a.squads.ox[sq] == (at.x + 10) * AD.SUB + AD.SUB / 2 and a.squads.stance[sq] == (st0 + 1) % 3,
		"control: player 1's own orders did not apply")
	t.check(s.acting == 0, "acting %d" % s.acting)

# --- 7. Single player unchanged -------------------------------------------------------------------------------------

func test_mpa_single_player_save(t) -> void:
	var s = Sim.new()
	s.new_game(SEED)
	var h: Vector2i = s.colony.home
	_spawn(s, "militia", 0, h + Vector2i(5, 5), 4)
	_spawn(s, "bandit_thug", AD.Faction.BANDIT, _hero_tile(s, 0) + Vector2i(4, 0), 3)
	_apply_now(s, [CA.army_focus(0, [[h.x + 30, h.y]])])
	t.check(s.army.focus.size() == 2 and s.army.focus_mp.is_empty(), "army_focus without by not in player 0's list")
	for i in 240:
		s.step()
	var keys: Array = s.army.to_dict().keys()
	keys.sort()
	t.check(keys == ["clock", "focus", "hero_frac", "lod_force", "rows", "squads", "v"], "army save keys %s" % str(keys))
	t.check(not s.mp_world(), "single player became an mp world")
	var copy = _roundtrip(t, s, "N=1")
	for i in 60:
		s.step()
		copy.step()
	t.check(copy.state_hash() == s.state_hash(), "N=1: loaded copy diverged 60 ticks on")
