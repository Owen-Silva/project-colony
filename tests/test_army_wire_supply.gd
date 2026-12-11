extends RefCounted
## Lane army-wire-c: sim/army/supply.gd wired into the army and the Sim (supply H1-H5, H7, H8). Pure tests, no nodes.
## 1. H2/H3: a player squad is tracked from its first row; 100 tiles out it is away and burns food (squads.food
##    follows on the slice); back inside the colony it refills to cap and tops its archers' rounds up;
## 2. H6: an away squad out of food is hungry (squads.hungry) and its morale sits lower than a fed twin's;
## 3. H4: an army gun_turret row is a supply turret; drained it opens a restock request and does not shoot (its
##    ammo mirrors 0) while a loaded twin does; killed, its turret entry goes;
## 4. H8/H5: the Sim's defences turret rounds live in the army's supply (defences.set_supply, colony.supply); a
##    drained one is restocked by a colonist through the supply request;
## 5. garrison (wire-c think): a garrisoned archer never steps off its tower or leaves GARRISON, ignores a squad
##    order, and shoots a hostile in reach;
## 6. H7: twin sims hash equal; a save round trip hashes equal (supply under "army_supply"); an older save without
##    the key migrates (squads and turrets tracked again);
## 7. MP: a peer's spawn and order commands apply identically on two sims (away, home, top-up).

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Commands = preload("res://sim/commands.gd")
const AD = preload("res://sim/army/army_defs.gd")
const CA = preload("res://sim/army/commands_army.gd")
const Defences = preload("res://sim/army/defences.gd")
const Supply = preload("res://sim/army/supply.gd")
const Arms = preload("res://sim/army/arms.gd")
const SaveSystem = preload("res://sim/save_system.gd")

const SEED_S := 6161
const SUP_ROW := 1 << 30   # combat.gd SUP_ROW: army row u's supply turret key = SUP_ROW + u

static func _apply_now(s, cmds: Array) -> void:
	for c in cmds:
		c["tick"] = s.tick
		s.enqueue(c)
	s.apply_due()

static func _by(cmd: Dictionary, by) -> Dictionary:
	if by != null:
		cmd["by"] = int(by)
	return cmd

static func _rich(c) -> void:
	for i in Defs.RES_COUNT:
		c.stock[i] = 5000

static func _solo(seed: int):
	var s = Sim.new()
	s.new_game(seed)
	_rich(s.colony)
	return s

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

static func _roundtrip(t, s, what: String):
	var copy = Sim.new()
	var err: String = SaveSystem.from_json(SaveSystem.to_json(s, 1), copy)
	t.check(err == "", "%s: load error %s" % [what, err])
	t.check(copy.state_hash() == s.state_hash(), "%s: loaded hash != live hash" % what)
	return copy

## Top-left of a free w x h block near c's home: passable, no road, no hero on it.
static func _free_block(s, c, w: int, h: int) -> Vector2i:
	return _free_near(s, c, c.home, w, h)

## The same search around tile o (rows 6..39 below it). open: every tile also in plain sight (no concealing terrain:
## a concealed row is only seen from AD.CONCEAL_DETECT) and a clear line along the block's first row.
static func _free_near(s, c, o: Vector2i, w: int, h: int, open: bool = false) -> Vector2i:
	var hm: Vector2i = o
	var heroes: Array = []
	heroes.append(s.hero_tile())
	for p in s.players:
		heroes.append(s.hero_tile_for(p.pid))
	for dy in range(6, 40):
		for dx in range(-30, 30):
			var ok := true
			for oy in h:
				for ox in w:
					var x := posmod(hm.x + dx + ox, Defs.WORLD_W)
					var y := hm.y + dy + oy
					if y < 0 or y >= Defs.WORLD_H or not s.world.passable(x, y) or c.roads.has(Defs.tkey(x, y)) \
							or heroes.has(Vector2i(x, y)) or (open and int(s.army.los.conceal(x, y)) != 0):
						ok = false
						break
				if not ok:
					break
			if ok and open and not s.army.los.line(posmod(hm.x + dx, Defs.WORLD_W), hm.y + dy, \
					posmod(hm.x + dx + w - 1, Defs.WORLD_W), hm.y + dy, false):
				ok = false
			if ok:
				return Vector2i(posmod(hm.x + dx, Defs.WORLD_W), hm.y + dy)
	return Vector2i(-1, -1)

## A new squad of n archers of player pid, `off` tiles east of its colony's home (away when off > COLONY_RADIUS).
## Returns [squad, row, row, ...].
static func _squad_at(s, pid: int, off: int, n: int) -> Array:
	var a = s.army
	var hm: Vector2i = s.players[pid].colony.home
	var fac: int = AD.player_faction(pid)
	var sq: int = a.squads.create(fac)
	var out: Array = [sq]
	for i in n:
		var tx: int = posmod(hm.x + off + i, Defs.WORLD_W)
		out.append(int(a.spawn("archer", fac, tx * AD.SUB + AD.SUB / 2, hm.y * AD.SUB + AD.SUB / 2, sq)))
	return out

## Puts every row of r (from _squad_at) back on tiles next to player pid's home.
static func _bring_home(s, pid: int, r: Array) -> void:
	var hm: Vector2i = s.players[pid].colony.home
	for i in range(1, r.size()):
		CA.put(s.army, int(r[i]), posmod(hm.x + 2 + i, Defs.WORLD_W), hm.y + 2)

# --- 1. burn away, refill home, top-up -------------------------------------------------------------------------

func test_wsup_burn_away_refill_home(t) -> void:
	var s = _solo(SEED_S)
	var a = s.army
	var sp = a.supply
	var r := _squad_at(s, 0, 100, 2)
	var sq: int = r[0]
	var u: int = r[1]
	t.check(u >= 0 and int(r[2]) >= 0, "archers spawned")
	t.check(sp.has_squad(sq), "H2: a player squad is tracked from its first row")
	t.check(not sp.is_away(sq) and int(a.squads.food[sq]) == Supply.SQUAD_FOOD_CAP / 10, "tracked full, at home")
	t.check(s.defences.supply == sp and s.colony.supply == sp, "H8/H1b: defences and the colony share the army's supply")
	for i in 40:
		s.step()
	t.check(sp.is_away(sq), "H3: 100 tiles out of the colony = away")
	for i in 900:
		s.step()
	var f: int = sp.amount(sq, "food", s.tick)
	t.check(f < Supply.SQUAD_FOOD_CAP and f > Supply.SQUAD_FOOD_CAP - 100, "burns while away (%d milli-days)" % f)
	t.check(int(a.squads.food[sq]) < Supply.SQUAD_FOOD_CAP / 10, "squads.food follows on the slice (%d)" % int(a.squads.food[sq]))
	t.check(int(a.squads.hungry[sq]) == 0, "not hungry after a few seconds")
	var am: int = a.ammomax[u]
	t.check(am > 0, "archers carry rounds")
	a.ammo[u] = 0
	s.colony.arms.add(Arms.Arms.ARROWS, 0, am * 2 + 10)   # L11 (L8 item 1): home top-ups draw the colony's arrows
	var arrows0: int = s.colony.arms.total(Arms.Arms.ARROWS)
	_bring_home(s, 0, r)
	for i in 40:
		s.step()
	t.check(not sp.is_away(sq), "H3: back inside the colony = home")
	t.check(s.colony.arms.total(Arms.Arms.ARROWS) <= arrows0 - am, "home: the archer's rounds came out of the colony's arrows")
	t.check(sp.amount(sq, "food", s.tick) == Supply.SQUAD_FOOD_CAP, "home: food refilled to cap")
	t.check(int(a.squads.food[sq]) == Supply.SQUAD_FOOD_CAP / 10, "home: squads.food full again")
	t.check(int(a.ammo[u]) == am, "home: top_up_units gave the archer its rounds back (%d / %d)" % [int(a.ammo[u]), am])
	# H2: the squad's last row gone -> untracked (ids are reused)
	a.kill(int(r[1]))
	a.kill(int(r[2]))
	t.check(not sp.has_squad(sq), "H2: an emptied squad leaves the supply")

# --- 2. hungry -> morale ---------------------------------------------------------------------------------------

func test_wsup_hungry_morale(t) -> void:
	var s = _solo(SEED_S)
	var q = _solo(SEED_S)
	var rs := _squad_at(s, 0, 100, 2)
	var rq := _squad_at(q, 0, 100, 2)
	t.check(rs == rq, "same rows on both")
	var sq: int = rs[0]
	var u: int = rs[1]
	# s only: food runs out 60 ticks after leaving (a retune re-rates the burn since away_t)
	s.army.supply.define_res("food", Supply.SQUAD_FOOD_CAP * (Defs.DAY_TICKS / 60), true)
	for i in 450:
		s.step()
		q.step()
	t.check(s.army.supply.is_out(sq, s.tick) and int(s.army.squads.hungry[sq]) != 0, "out of food: squads.hungry set")
	t.check(int(q.army.squads.hungry[sq]) == 0 and not q.army.supply.is_out(sq, q.tick), "the fed twin is not hungry")
	t.check(int(s.army.morale[u]) < int(q.army.morale[u]), "H6: hungry morale %d < fed %d" % [int(s.army.morale[u]), int(q.army.morale[u])])
	_bring_home(s, 0, rs)
	for i in 40:
		s.step()
	t.check(int(s.army.squads.hungry[sq]) == 0 and not s.army.supply.is_out(sq, s.tick), "home: fed again")

# --- 3. army turret rows (H4) ----------------------------------------------------------------------------------

func test_wsup_army_turret_dry(t) -> void:
	var s = _solo(SEED_S)
	var q = _solo(SEED_S)
	# 150 tiles out of the colony: no hero, colonist or colony gun near the duel
	var o := Vector2i(posmod(s.colony.home.x + 150, Defs.WORLD_W), s.colony.home.y)
	# open ground: a target on concealing terrain is invisible from 4 tiles (AD.CONCEAL_DETECT = 3), forest blocks the shot
	var at := _free_near(s, s.colony, o, 5, 1, true)
	if at.x < 0:
		t.check(false, "no free run")
		return
	var fac: int = AD.player_faction(0)
	var px: int = at.x * AD.SUB + AD.SUB / 2
	var py: int = at.y * AD.SUB + AD.SUB / 2
	var u: int = s.army.spawn("gun_turret", fac, px, py)
	var uq: int = q.army.spawn("gun_turret", fac, px, py)
	t.check(u >= 0 and u == uq, "turret rows spawned")
	var k: int = SUP_ROW + u
	var sp = s.army.supply
	t.check(sp.has_turret(k) and sp.turret_amount(k, "ammo") == int(s.army.ammomax[u]), "H4: the row is a full supply turret")
	for i in int(s.army.ammomax[u]):
		sp.fire(k, s.tick)
	t.check(sp.turret_amount(k, "ammo") == 0 and not sp.can_fire(k), "drained")
	t.check(sp.find_request("ammo") == k, "a restock request opened for it")
	# a fixed hostile target 4 tiles off (it never walks in, so no melee fallback)
	var tx: int = posmod(at.x + 4, Defs.WORLD_W)
	var v: int = s.army.spawn("arc_turret", AD.Faction.BANDIT, tx * AD.SUB + AD.SUB / 2, py)
	var vq: int = q.army.spawn("arc_turret", AD.Faction.BANDIT, tx * AD.SUB + AD.SUB / 2, py)
	t.check(v >= 0 and v == vq, "targets spawned")
	var hp0: int = s.army.hp[v]
	for i in 150:
		s.step()
		q.step()
	var kq: int = SUP_ROW + uq
	var left: int = q.army.supply.turret_amount(kq, "ammo")
	t.check(left < int(q.army.ammomax[uq]), "control: the loaded twin shoots (%d rounds left, target %d, state %d, at %s)" \
			% [left, int(q.army.target[uq]), int(q.army.state[uq]), str(at)])
	t.check(int(q.army.ammo[uq]) == left, "the row's ammo mirrors the supply (%d)" % int(q.army.ammo[uq]))
	t.check(int(q.army.hp[vq]) < hp0, "control: its target is hit")
	t.check(sp.turret_amount(k, "ammo") == 0 and int(s.army.ammo[u]) == 0, "dry: no round spent, ammo mirrors 0")
	t.check(int(s.army.hp[v]) == hp0, "dry: no shot (target hp %d of %d)" % [int(s.army.hp[v]), hp0])
	s.army.kill(u)
	t.check(not sp.has_turret(k), "H4: a killed turret row leaves the supply")

# --- 4. defences turret, Sim-bound supply, the colony hauler (H8 / H5) -----------------------------------------

func test_wsup_defences_turret_hauler(t) -> void:
	var s = _solo(SEED_S)
	var c = s.colony
	c.cit = null
	var at := _free_block(s, c, 3, 1)
	if at.x < 0:
		t.check(false, "no free tile")
		return
	var gx: int = posmod(at.x + 1, Defs.WORLD_W)
	_apply_now(s, [Commands.wall(0, gx, at.y, gx, at.y, "gun_turret")])
	t.check(s.defences.has_turret(gx, at.y), "turret placed")
	var sp = s.army.supply
	var k := Defences.tkey(gx, at.y)
	t.check(s.defences.supply == sp and c.supply == sp, "H8: bound to the army's supply")
	t.check(sp.has_turret(k) and sp.turret_amount(k, "ammo") == Defences.T_CAP, "the supply tracks it, full")
	for i in 160:
		sp.fire(k, s.tick)
	var mid: int = Defences.T_CAP - 160
	t.check(s.defences.turret_ammo(gx, at.y) == mid, "defences reads its rounds from the supply (%d)" % s.defences.turret_ammo(gx, at.y))
	t.check(sp.find_request("ammo") == k, "below half: a supply request")
	t.check(s.defences.job_find(c.pid) == -1, "bound defences offer no turret job of their own")
	var got := mid
	for i in 6000:
		s.step()
		got = sp.turret_amount(k, "ammo")
		if got > mid:
			break
	t.check(got > mid, "H5: a colonist delivered rounds (%d -> %d)" % [mid, got])
	_roundtrip(t, s, "after a restock")

# --- 5. garrison think ------------------------------------------------------------------------------------------

func test_wsup_garrison_holds_and_shoots(t) -> void:
	var s = _solo(SEED_S)
	var c = s.colony
	var a = s.army
	var at := _free_block(s, c, 8, 1)
	if at.x < 0:
		t.check(false, "no free run")
		return
	_apply_now(s, [Commands.wall(0, at.x, at.y, at.x, at.y, "tower")])
	var fac: int = AD.player_faction(0)
	var sq: int = a.squads.create(fac)
	var u: int = a.spawn("archer", fac, posmod(at.x + 2, Defs.WORLD_W) * AD.SUB + AD.SUB / 2, at.y * AD.SUB + AD.SUB / 2, sq)
	_apply_now(s, [Commands.garrison(0, at.x, at.y, [u])])
	var key := Defs.tkey(at.x, at.y)
	t.check(a.state[u] == AD.St.GARRISON and int(a.tk[u]) == key, "garrisoned on the tower")
	a.set_order(sq, AD.Op.MOVE, posmod(at.x + 20, Defs.WORLD_W), at.y)
	for i in 60:
		s.step()
	t.check(a.state[u] == AD.St.GARRISON and int(a.tk[u]) == key, "a squad order does not take it off the tower")
	t.check(int(a.target[u]) == -1, "nothing in reach: no target")
	var v: int = a.spawn("bandit_thug", AD.Faction.BANDIT, posmod(at.x + 4, Defs.WORLD_W) * AD.SUB + AD.SUB / 2, at.y * AD.SUB + AD.SUB / 2)
	var hp0: int = a.hp[v]
	var shot := false
	var aimed := false
	var moved := false
	var left := false
	for i in 300:
		s.step()
		var st: int = a.state[u]
		if st == AD.St.DOWNED or st == AD.St.ROUT or not a.is_live(u):
			break
		if int(a.tk[u]) != key:
			moved = true
		if st != AD.St.GARRISON:
			left = true
		if int(a.target[u]) == v:
			aimed = true
		if aimed and (not a.is_live(v) or int(a.hp[v]) < hp0):
			shot = true
			break
	t.check(aimed, "takes the bandit in reach as its target")
	t.check(shot, "shoots the bandit in reach")
	t.check(not moved, "never steps off the tower")
	t.check(not left, "never leaves GARRISON")

# --- 6. twin sims, save round trip, older save -----------------------------------------------------------------

static func _script(s) -> Array:
	var r := _squad_at(s, 0, 100, 2)
	var r2 := _squad_at(s, 0, 104, 1)
	var at := _free_block(s, s.colony, 6, 1)
	if at.x < 0:
		return []
	_apply_now(s, [Commands.wall(0, at.x + 1, at.y, at.x + 1, at.y, "gun_turret")])
	var u: int = s.army.spawn("gun_turret", AD.player_faction(0), (at.x + 4) * AD.SUB + AD.SUB / 2, at.y * AD.SUB + AD.SUB / 2)
	var sp = s.army.supply
	for i in 170:
		sp.fire(Defences.tkey(at.x + 1, at.y), s.tick)
		sp.fire(SUP_ROW + u, s.tick)
	for i in 60:
		s.step()
	s.army.kill(int(r[1]))   # one squad loses a row, the other squad is emptied (holder dropped, swap-remove)
	s.army.kill(int(r2[1]))
	for i in 40:
		s.step()
	return [r, r2, at, u]

func test_wsup_twin_hash_and_roundtrip(t) -> void:
	var s = _solo(SEED_S)
	var q = _solo(SEED_S)
	var rs := _script(s)
	var rq := _script(q)
	t.check(not rs.is_empty() and rs == rq, "same script on both")
	if rs.is_empty():
		return
	t.check(s.state_hash() == q.state_hash(), "twin sims hash equal")
	var sq: int = rs[0][0]
	var sq2: int = rs[1][0]
	var sp = s.army.supply
	t.check(sp.has_squad(sq) and sp.is_away(sq) and not sp.has_squad(sq2), "one squad away, the emptied one dropped")
	t.check(s.to_dict().has("army_supply"), "H7: saved under army_supply")
	var cs = _roundtrip(t, s, "twin A")
	var cq = _roundtrip(t, q, "twin B")
	t.check(cs.army.supply.canonical() == sp.canonical(), "supply survives the load")
	t.check(cs.defences.supply == cs.army.supply and cs.colony.supply == cs.army.supply, "bindings after the load")
	var at: Vector2i = rs[2]
	var k := Defences.tkey(at.x + 1, at.y)
	t.check(cs.army.supply.turret_amount(k, "ammo") == sp.turret_amount(k, "ammo"), "turret rounds survive the load")
	for i in 60:
		cs.step()
		cq.step()
		s.step()
	t.check(cs.state_hash() == cq.state_hash() and cs.state_hash() == s.state_hash(), "loaded twins stay equal to the live sim")
	# an older save: no army_supply key -> the squad and both turrets are tracked again
	var j = JSON.parse_string(SaveSystem.to_json(s, 1))
	j["sim"].erase("army_supply")
	var o = Sim.new()
	var err: String = SaveSystem.from_json(JSON.stringify(j, "", true, true), o)
	t.check(err == "", "old save loads (%s)" % err)
	var u: int = rs[3]
	t.check(o.army.supply.has_squad(sq) and o.army.supply.has_turret(k) and o.army.supply.has_turret(SUP_ROW + u), "old save: squad and turrets tracked")
	t.check(o.army.supply.turret_amount(SUP_ROW + u, "ammo") == int(s.army.ammo[u]), "old save: the turret row keeps its rounds")
	for i in 60:
		o.step()
	t.check(o.army.supply.is_away(sq), "old save: the far squad is away again")

func test_wsup_empty_is_unsaved(t) -> void:
	var s = _solo(SEED_S)
	for i in 30:
		s.step()
	t.check(s.army.supply.is_empty() and not s.to_dict().has("army_supply"), "H7: no squad, no turret = no key")

# --- 7. MP: a peer's commands ----------------------------------------------------------------------------------

func test_wsup_mp_peer_commands(t) -> void:
	var ra := _duo(t, SEED_S)
	var rb := _duo(t, SEED_S)
	if ra.is_empty() or rb.is_empty():
		return
	var s = ra[0]
	var q = rb[0]
	var hm: Vector2i = s.players[1].colony.home
	var fac: int = AD.player_faction(1)
	var fx: int = posmod(hm.x + 68, Defs.WORLD_W)   # just outside COLONY_RADIUS (64): away
	var script := {
		2: [CA.army_spawn(0, "archer", fac, fx, hm.y, 3, -2)],
	}
	var sq := -1
	for i in 560:
		if script.has(i):
			for cmd in script[i]:
				var ca: Dictionary = cmd.duplicate(true)
				var cb: Dictionary = cmd.duplicate(true)
				ca["tick"] = s.tick
				cb["tick"] = q.tick
				s.enqueue(ca)
				q.enqueue(cb)
		if i == 120:
			for k in int(s.army.squads.n):
				if s.army.squads.is_live(k) and int(s.army.squads.faction[k]) == fac:
					sq = k
			t.check(sq >= 0 and s.army.supply.is_away(sq) and q.army.supply.is_away(sq), "peer squad away on both")
			if sq >= 0:
				var o := _by(Commands.army_order(0, [sq], "move", posmod(hm.x + 54, Defs.WORLD_W), hm.y), 1)   # back inside
				var oa: Dictionary = o.duplicate(true)
				var ob: Dictionary = o.duplicate(true)
				oa["tick"] = s.tick
				ob["tick"] = q.tick
				s.enqueue(oa)
				q.enqueue(ob)
		s.step()
		q.step()
		if i % 20 == 0 and s.state_hash() != q.state_hash():
			t.check(false, "peers diverged at tick %d" % s.tick)
			return
	t.check(s.state_hash() == q.state_hash(), "peers hash equal at the end")
	if sq >= 0:
		t.check(s.army.supply.amount(sq, "food", s.tick) == q.army.supply.amount(sq, "food", q.tick), "same rations on both")
		t.check(not s.army.supply.is_away(sq) and not q.army.supply.is_away(sq), "the peer's order brought it home on both")
		t.check(s.army.supply.amount(sq, "food", s.tick) == Supply.SQUAD_FOOD_CAP, "home: refilled")
