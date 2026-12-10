extends RefCounted
## Army wave 1, round B, wire-b: relations / raids / defences / barracks hooks into sim.gd (handoffs/army-wire-b.md).
## Relations: H2 founding, H8 presence, H13 rebuild-on-load + save gate, H3 per-army hostility tables (_rel_sync),
## H4/H6 PvP gate at damage time (units, heroes, walls) and the walls shield mask. PvP must-haves (gate f): a
## protected colony takes zero damage, the shield flips on the same tick on every peer, PvP off = today's hashes.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Commands = preload("res://sim/commands.gd")
const AD = preload("res://sim/army/army_defs.gd")
const Walls = preload("res://sim/army/walls.gd")
const Rel = preload("res://sim/army/relations.gd")
const Army = preload("res://sim/army/army.gd")
const SaveSystem = preload("res://sim/save_system.gd")

const SEED_B := 7303

static func _by(cmd: Dictionary, by) -> Dictionary:
	if by != null:
		cmd["by"] = int(by)
	return cmd

static func _apply_now(s, cmds: Array) -> void:
	for c in cmds:
		c["tick"] = s.tick
		s.enqueue(c)
	s.apply_due()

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

static func _rich(c) -> void:
	for i in Defs.RES_COUNT:
		c.stock[i] = 5000

static func _free_run(s, c, n: int) -> Vector2i:
	var h: Vector2i = c.home
	var heroes: Array = []
	for p in s.players:
		heroes.append(s.hero_tile_for(p.pid))
	for dy in range(6, 40):
		for dx in range(-30, 30):
			var ok := true
			for i in n:
				var x := posmod(h.x + dx + i, Defs.WORLD_W)
				var y := h.y + dy
				if y < 0 or y >= Defs.WORLD_H or not s.world.passable(x, y) or c.roads.has(Defs.tkey(x, y)) \
						or heroes.has(Vector2i(x, y)):
					ok = false
					break
			if ok:
				return Vector2i(posmod(h.x + dx, Defs.WORLD_W), h.y + dy)
	return Vector2i(-1, -1)

static func _roundtrip(t, s, what: String):
	var copy = Sim.new()
	var err: String = SaveSystem.from_json(SaveSystem.to_json(s, 1), copy)
	t.check(err == "", "%s: load error %s" % [what, err])
	t.check(copy.state_hash() == s.state_hash(), "%s: loaded hash != live hash" % what)
	return copy

## Two soldiers next to tile `at` (sub-tile coords): one of player a, one of player b. Returns [u, v].
static func _pair(s, a: int, b: int, at: Vector2i) -> Array:
	var px := at.x * AD.SUB + AD.SUB / 2
	var py := at.y * AD.SUB + AD.SUB / 2
	var u: int = s.army.spawn("militia", AD.player_faction(a), px, py)
	var v: int = s.army.spawn("militia", AD.player_faction(b), px + AD.SUB, py)
	return [u, v]

static func _hos(s, fa: int, fb: int) -> int:
	return int(s.army.HOS[fa * AD.FACTION_MAX + fb])

static func _hosm_bit(s, fa: int, fb: int) -> int:
	return (int(s.army.HOSM[fa]) >> fb) & 1

# --- H2 / H13: founding, the save gate, rebuild on load ------------------------------------------------------------

func test_wb_founding_rebuild_on_load(t) -> void:
	var r := _duo(t, SEED_B)
	if r.is_empty():
		return
	var s = r[0]
	var rl = s.relations
	t.check(rl.active() and rl.live(0) and rl.live(1), "H2: both colonies registered (n_on >= 2)")
	t.check(rl.protected(0, s.tick) and rl.protected(1, s.tick), "H2: both colonies start protected")
	t.check(rl.protected_left(1, s.tick) == Rel.PROTECTION_TICKS - (s.tick - s.players[1].joined), "H2: pid 1 protection from joined")
	for i in 30:
		s.step()
	t.check(s._rel_key != 0, "H3: a fresh duo is at war (PvP default on): matrix key set")
	var d: Dictionary = s.to_dict()
	t.check(not d.has("relations"), "H13 save gate: nobody fought, no relations key")
	var copy = _roundtrip(t, s, "duo no-fight")
	t.check(copy.relations.cols == s.relations.cols, "H13: ensure_colony rebuilt the slots exactly")
	t.check(copy._rel_key == s._rel_key and copy.army.HOS == s.army.HOS and copy.army.HOSM == s.army.HOSM,
		"H3: loaded hostility tables differ")
	for i in 60:
		s.step()
		copy.step()
		if copy.state_hash() != s.state_hash():
			t.check(false, "H13: loaded duo diverged at tick %d" % s.tick)
			break
	t.check(copy._rel_key == s._rel_key, "H3: rel key drift after load")

# --- H8: presence (host-stamped) ------------------------------------------------------------------------------------

func test_wb_presence_saved_and_exact(t) -> void:
	var r := _duo(t, SEED_B)
	if r.is_empty():
		return
	var s = r[0]
	for i in 10:
		s.step()
	_apply_now(s, [_by(Commands.player_offline(0, 1), -1)])
	t.check(s.relations.shield_state(1, s.tick) == 1, "H8: offline pid 1 should be in grace (state 1), got %d" % s.relations.shield_state(1, s.tick))
	var d: Dictionary = s.to_dict()
	t.check(d.has("relations"), "H8: an offline colony is not rebuildable: the relations key must be saved")
	var copy = _roundtrip(t, s, "offline")
	t.check(copy.relations.cols == s.relations.cols, "H8: presence timers not restored")
	for i in 30:
		s.step()
		copy.step()
	t.check(copy.state_hash() == s.state_hash(), "H8: offline duo diverged 30 ticks after load")
	_apply_now(s, [_by(Commands.player_online(0, 1), -1)])
	t.check(s.relations.shield_state(1, s.tick) == 0, "H8: back inside the grace leaves no shield")

# --- H3: per-army hostility tables ------------------------------------------------------------------------------------

func test_wb_hostility_tables(t) -> void:
	var r := _duo(t, SEED_B)
	if r.is_empty():
		return
	var s = r[0]
	s.step()
	var f0 := AD.player_faction(0)
	var f1 := AD.player_faction(1)
	t.check(_hos(s, f0, f1) == 1 and _hos(s, f1, f0) == 1, "H3: two players at war are hostile")
	t.check(_hosm_bit(s, f0, f1) == 0 and _hosm_bit(s, f1, f0) == 0, "H3: protected colonies are not auto-targeted")
	t.check(_hosm_bit(s, f0, AD.Faction.BANDIT) == int(Army.HOSM0[f0] >> AD.Faction.BANDIT) & 1, "H3: bandit row kept")
	var m := (1 << Rel.PLAYERS) - 1
	t.check(s.relations.shield_mask(s.tick) & 3 == 3 and s.players[1].colony.walls.shield_mask & 3 == 3,
		"shield mask: protected colonies' walls shielded")
	_apply_now(s, [_by(Commands.pvp(0, false), -1)])
	s.step()
	t.check(s._rel_key == 0, "PvP off: matrix key 0")
	t.check(s.army.HOS == Army.HOS0 and s.army.HOSM == Army.HOSM0, "PvP off: default tables back")
	t.check(s.relations.shield_mask(s.tick) == m, "PvP off: every slot shielded")

# --- H4 / H6: zero damage while protected (units, walls, heroes), then the hit lands -----------------------------------

func test_wb_protected_takes_zero_damage(t) -> void:
	var r := _duo(t, SEED_B)
	if r.is_empty():
		return
	var s = r[0]
	var c1 = s.players[1].colony
	_rich(c1)
	var at := _free_run(s, c1, 2)
	if at.x < 0:
		t.check(false, "no free run near player 1's home")
		return
	_apply_now(s, [_by(Commands.wall(0, at.x, at.y, at.x + 1, at.y, "palisade"), 1)])
	t.check(c1.walls != null and c1.walls.n == 2, "player 1's wall not placed")
	s.step()
	var a = s.army
	a.sim = s
	a.now = s.tick
	t.check(s.relations.protected(1, s.tick), "pid 1 should be protected")
	# unit on unit
	var uv := _pair(s, 0, 1, Vector2i(at.x, at.y + 2))
	var u: int = uv[0]
	var v: int = uv[1]
	a.strike(u, v, AD.SUB * AD.SUB, false)
	t.check(a.hp[v] == a.hpmax[v] and a.hpf[v] == 0, "H4: protected pid 1's soldier took damage")
	t.check(a.ready[u] > s.tick, "H4: the blocked blow still costs its cooldown")
	# unit on wall
	var w0: int = c1.walls.hp_at(at.x, at.y)
	a.ready[u] = 0
	a.strike_wall(u, at.x, at.y)
	t.check(c1.walls.hp_at(at.x, at.y) == w0, "H6: protected pid 1's wall took damage")
	# unit on hero
	var h1 = s.players[1].hero
	var hp0: int = h1.hp
	for i in 20:
		a.ready[u] = 0
		a.strike_hero(u, 1)
	t.check(h1.hp == hp0, "H4: protected pid 1's hero took damage")
	t.check(a.hero_frac_mp.size() < 1 or a.hero_frac_mp[0] == 0, "H4: hero damage remainder grew")
	t.check(s.relations.pvp_seen, "H4: the attempt is recorded (hash gate flips)")
	t.check(not s.relations.protected(0, s.tick), "H4: attacking ends the attacker's own protection")
	a.sim = null
	var copy = _roundtrip(t, s, "after blocked PvP")
	t.check(copy.relations.cols == s.relations.cols and copy.relations.pairs == s.relations.pairs, "H13: PvP state not exact")
	# protection over: the blow lands
	a.sim = s
	a.now = s.tick + Rel.PROTECTION_TICKS
	a.ready[u] = 0
	t.check(s.relations.can_damage(0, 1, a.now), "pid 1 should be open to PvP after protection")
	a.strike(u, v, AD.SUB * AD.SUB, false)
	t.check(a.hp[v] < a.hpmax[v] or a.hpf[v] > 0, "H4: the blow should land once protection is over")
	a.sim = null

## Non-player targets are untouched by the PvP gate (a bandit hit lands while both colonies are protected).
func test_wb_pvp_gate_players_only(t) -> void:
	var r := _duo(t, SEED_B)
	if r.is_empty():
		return
	var s = r[0]
	s.step()
	var a = s.army
	a.sim = s
	a.now = s.tick
	var h: Vector2i = s.players[0].colony.home
	var px := h.x * AD.SUB + AD.SUB / 2
	var py := (h.y + 8) * AD.SUB
	var u: int = a.spawn("militia", AD.player_faction(1), px, py)
	var v: int = a.spawn("militia", AD.Faction.BANDIT, px + AD.SUB, py)
	a.strike(u, v, AD.SUB * AD.SUB, false)
	t.check(a.hp[v] < a.hpmax[v] or a.hpf[v] > 0, "a player's blow on a bandit should land")
	t.check(not s.relations.pvp_seen, "a bandit hit must not flip the PvP hash gate")
	a.sim = null

# --- Lockstep: two peers, same host-stamped commands, equal hashes every tick, same shield flips -----------------------

func test_wb_two_peers_same_tick(t) -> void:
	var ra := _duo(t, SEED_B)
	var rb := _duo(t, SEED_B)
	if ra.is_empty() or rb.is_empty():
		return
	var s = ra[0]
	var q = rb[0]
	_rich(s.players[1].colony)
	_rich(q.players[1].colony)
	var at := _free_run(s, s.players[1].colony, 2)
	if at.x < 0:
		t.check(false, "no free run")
		return
	var script := {
		3: [_by(Commands.wall(0, at.x, at.y, at.x + 1, at.y, "palisade"), 1)],
		10: [_by(Commands.player_offline(0, 1), -1)],
		20: [_by(Commands.pvp(0, false), -1)],
		30: [_by(Commands.player_online(0, 1), -1)],
		40: [_by(Commands.pvp(0, true), -1)],
	}
	var flips := 0
	var last_m := -2
	for i in 60:
		if script.has(i):
			for c in script[i]:
				var ca: Dictionary = c.duplicate(true)
				var cb: Dictionary = c.duplicate(true)
				ca["tick"] = s.tick
				cb["tick"] = q.tick
				s.enqueue(ca)
				q.enqueue(cb)
		s.step()
		q.step()
		if s.state_hash() != q.state_hash():
			t.check(false, "peers diverged at tick %d" % s.tick)
			return
		var wa = s.players[1].colony.walls
		var wb = q.players[1].colony.walls
		var ma: int = wa.shield_mask
		var mb: int = wb.shield_mask
		if s._rel_key != q._rel_key or ma != mb:
			t.check(false, "peers' rel key / shield mask differ at tick %d" % s.tick)
			return
		if ma != last_m:
			flips += 1
			last_m = ma
	t.check(flips >= 2, "the shield mask should change with the PvP toggle (flips %d)" % flips)
	t.check(s.relations.notice_left(s.tick) > 0 and s._rel_key == 0, "PvP back on: notice running, no war yet")

# --- PvP off = today's hashes ------------------------------------------------------------------------------------------

func test_wb_pvp_off_todays_hash(t) -> void:
	var r := _duo(t, SEED_B)
	if r.is_empty():
		return
	var s = r[0]
	_apply_now(s, [_by(Commands.pvp(0, false), -1)])
	for i in 60:
		s.step()
	t.check(s._rel_key == 0, "PvP off: rel key %d" % s._rel_key)
	t.check(not s.relations.hashed(), "PvP off: hash gate closed")
	var h: int = s.state_hash()
	var rl = s.relations
	s.relations = null
	var h2: int = s.state_hash()
	s.relations = rl
	t.check(h == h2, "PvP off: relations change the hash")
	var copy = _roundtrip(t, s, "PvP off")
	t.check(copy.relations.pvp_setting == false, "PvP off: the setting must survive a load")
	for i in 30:
		s.step()
		copy.step()
	t.check(copy.state_hash() == s.state_hash(), "PvP off: diverged after load")

## N=1: relations stays inactive, no sync, no key, no relations state in save or hash.
func test_wb_single_player_untouched(t) -> void:
	var s = Sim.new()
	s.new_game(SEED_B)
	for i in 60:
		s.step()
	t.check(not s.relations.active() and s._rel_key == -1, "N=1: relations must stay inactive (never synced)")
	t.check(not s.to_dict().has("relations"), "N=1: relations saved")
	t.check(s.army.HOS == Army.HOS0 and s.army.HOSM == Army.HOSM0, "N=1: default tables")
