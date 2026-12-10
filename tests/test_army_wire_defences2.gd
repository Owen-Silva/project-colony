extends RefCounted
## Lane army-wire-b8, defences.gd H3 / H4 / H5 wired into the Sim. Pure tests, no nodes.
## 1. H4 closes_off: a wall piece that would shut the hero into a pocket is refused with an event (nothing changes);
##    a gate there is allowed, and locking that gate is refused the same way; building doors are anchors by name;
## 2. trap / trap_remove: cost paid per trap, refunded on removal, owner-only removal, short stock refused, a wall
##    may not go on a trap;
## 3. garrison / ungarrison: GARRISON state, on the tower tile, +GARRISON_RANGE reach, held there over ticks,
##    out again with the reach back; too far refused; the tower torn down evicts (H3 evicted loop); the barracks
##    record keeps its row key (no rekey needed);
## 4. H5: a gun turret piece broken by a strike takes its gun at once;
## 5. twin sims hash equal through all of it, and a save round trip of each hashes equal;
## 6. MP: a peer's trap / tower / garrison commands apply identically on two sims.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Commands = preload("res://sim/commands.gd")
const AD = preload("res://sim/army/army_defs.gd")
const Walls = preload("res://sim/army/walls.gd")
const Defences = preload("res://sim/army/defences.gd")
const CA = preload("res://sim/colony_army.gd")
const SaveSystem = preload("res://sim/save_system.gd")

const SEED_D := 5151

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

static func _stock(c) -> Array:
	var out: Array = []
	for i in Defs.RES_COUNT:
		out.append(int(c.stock[i]))
	return out

## Top-left of a free w x h block near c's home: passable, no road, no hero on it.
static func _free_block(s, c, w: int, h: int) -> Vector2i:
	var hm: Vector2i = c.home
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
							or heroes.has(Vector2i(x, y)):
						ok = false
						break
				if not ok:
					break
			if ok:
				return Vector2i(posmod(hm.x + dx, Defs.WORLD_W), hm.y + dy)
	return Vector2i(-1, -1)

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

static func _last_event(s) -> String:
	return "" if s.events.is_empty() else str(s.events[s.events.size() - 1])

## The ring round the hero, S last: the first seven never close anything off, the eighth would.
const RING := [Vector2i(-1, -1), Vector2i(0, -1), Vector2i(1, -1), Vector2i(1, 0), Vector2i(1, 1),
	Vector2i(-1, 0), Vector2i(-1, 1)]
const LAST := Vector2i(0, 1)

## Puts the hero in the middle of a free 5 x 5 block and walls seven of its eight ring tiles. Returns the hero tile
## (-1, -1 = no free block).
static func _hero_pen(s) -> Vector2i:
	var b := _free_block(s, s.colony, 5, 5)
	if b.x < 0:
		return b
	var hx: int = posmod(b.x + 2, Defs.WORLD_W)
	var hy: int = b.y + 2
	s.hero_x = hx * Defs.SUB + Defs.SUB / 2
	s.hero_y = hy * Defs.SUB + Defs.SUB / 2
	for o: Vector2i in RING:
		var x: int = posmod(hx + o.x, Defs.WORLD_W)
		_apply_now(s, [Commands.wall(0, x, hy + o.y, x, hy + o.y, "palisade")])
	return Vector2i(hx, hy)

## A soldier of faction fac on tile (tx, ty).
static func _soldier(s, fac: int, tx: int, ty: int) -> int:
	return s.army.spawn("militia", fac, tx * AD.SUB + AD.SUB / 2, ty * AD.SUB + AD.SUB / 2)

# --- 1. closes_off ----------------------------------------------------------------------------------------------

func test_wd2_wall_closes_off_refused(t) -> void:
	var s = _solo(SEED_D)
	var h := _hero_pen(s)
	if h.x < 0:
		t.check(false, "no free 5 x 5 block")
		return
	var w = s.colony.walls
	var n7 := 0
	for o: Vector2i in RING:
		if w.kind_at(posmod(h.x + o.x, Defs.WORLD_W), h.y + o.y) == Walls.KINDS.find("palisade"):
			n7 += 1
	t.check(n7 == 7, "seven ring pieces close nothing off: all placed (%d)" % n7)
	var lx: int = h.x + LAST.x
	var ly: int = h.y + LAST.y
	var st0 := _stock(s.colony)
	var hash0: int = s.state_hash()
	var ne: int = s.events.size()
	_apply_now(s, [Commands.wall(0, lx, ly, lx, ly, "palisade")])
	t.check(w.piece_at(lx, ly) < 0, "the closing piece is refused")
	t.check(s.events.size() == ne + 1 and _last_event(s) == "This closes off the hero: add a gate.",
		"refusal event names the hero (got '%s')" % _last_event(s))
	t.check(_stock(s.colony) == st0 and not s.world.blocked.has(Defs.tkey(lx, ly)), "refusal changes nothing")
	t.check(s.state_hash() == hash0, "refusal: hash unchanged")
	# a gate there is fine (gates never close off) ...
	_apply_now(s, [Commands.wall(0, lx, ly, lx, ly, "gate")])
	t.check(w.kind_at(lx, ly) == Walls.GATE, "a gate in the gap is allowed")
	# ... but locking it would close the hero in: refused the same way, the gate stays open
	ne = s.events.size()
	_apply_now(s, [Commands.gate_lock(0, lx, ly, true)])
	t.check(not w.is_locked(lx, ly) and not s.world.blocked.has(Defs.tkey(lx, ly)), "gate lock refused: still open")
	t.check(s.events.size() == ne + 1 and _last_event(s) == "This closes off the hero: add a gate.",
		"gate lock refusal event (got '%s')" % _last_event(s))
	# the hero walks out: the same lock is fine now
	s.hero_x = posmod(h.x + 2, Defs.WORLD_W) * Defs.SUB + Defs.SUB / 2   # still in the free block, outside the ring
	_apply_now(s, [Commands.gate_lock(0, lx, ly, true)])
	t.check(w.is_locked(lx, ly), "nothing inside: the gate locks")
	_roundtrip(t, s, "closes_off")

func test_wd2_anchors_name_buildings(t) -> void:
	var s = _solo(SEED_D)
	var an: Dictionary = s._enc_anchors(s.colony, 0, -1)
	t.check(an.values().has("supply crate"), "the crate's door is an anchor named by its building")
	for k in an:
		t.check(s.world.passable(int(k) % Defs.WORLD_W, int(k) / Defs.WORLD_W), "anchor %d is walkable" % int(k))

# --- 2. traps ---------------------------------------------------------------------------------------------------

func test_wd2_trap_place_remove(t) -> void:
	var s = _solo(SEED_D)
	var c = s.colony
	var at := _free_block(s, c, 3, 1)
	if at.x < 0:
		t.check(false, "no free run")
		return
	var cost: Array = Defences.trap_cost()
	var st0 := _stock(c)
	_apply_now(s, [Commands.trap(0, at.x, at.y, at.x + 1, at.y)])
	t.check(s.defences.has_trap(at.x, at.y) and s.defences.has_trap(at.x + 1, at.y), "two traps set")
	t.check(s.defences.trap_pid(at.x, at.y) == 0, "the trap is the sender's")
	var paid := true
	for r in cost.size():
		if _stock(c)[r] != st0[r] - 2 * int(cost[r]):
			paid = false
	t.check(paid, "each trap paid Defs.BUILDINGS_ARMY.spike_trap")
	var ne: int = s.events.size()
	_apply_now(s, [Commands.wall(0, at.x, at.y, at.x, at.y, "palisade")])
	t.check(s.colony.walls.piece_at(at.x, at.y) < 0 and s.events.size() == ne + 1, "no wall on a trap")
	_roundtrip(t, s, "traps")
	_apply_now(s, [Commands.trap_remove(0, at.x, at.y, at.x + 1, at.y)])
	t.check(not s.defences.has_trap(at.x, at.y) and not s.defences.has_trap(at.x + 1, at.y), "both traps up")
	t.check(_stock(c) == st0, "full-hp traps refund their whole cost")
	t.check(s.defences.is_empty(), "no trap left: defences empty again")
	# short stock: refused with an event, nothing paid
	for r in cost.size():
		if int(cost[r]) > 0:
			c.stock[r] = int(cost[r]) - 1
	var st1 := _stock(c)
	ne = s.events.size()
	_apply_now(s, [Commands.trap(0, at.x + 2, at.y)])
	t.check(not s.defences.has_trap(at.x + 2, at.y) and _stock(c) == st1, "short stock: no trap, nothing paid")
	t.check(s.events.size() == ne + 1, "short stock: an event")

# --- 3. garrison ------------------------------------------------------------------------------------------------

func test_wd2_garrison_in_out_evict(t) -> void:
	var s = _solo(SEED_D)
	var c = s.colony
	var a = s.army
	var at := _free_block(s, c, 12, 1)
	if at.x < 0:
		t.check(false, "no free run")
		return
	_apply_now(s, [Commands.wall(0, at.x, at.y, at.x, at.y, "tower")])
	t.check(c.walls.kind_at(at.x, at.y) == Walls.TOWER, "tower stands")
	var fac: int = AD.player_faction(0)
	var u := _soldier(s, fac, posmod(at.x + 2, Defs.WORLD_W), at.y)
	var far := _soldier(s, fac, posmod(at.x + 11, Defs.WORLD_W), at.y)
	t.check(u >= 0 and far >= 0, "soldiers spawned")
	if u < 0 or far < 0:
		return
	var key := Defs.tkey(at.x, at.y)
	var rng0: int = a.rng[u]
	var ne: int = s.events.size()
	_apply_now(s, [Commands.garrison(0, at.x, at.y, [u, far, u])])
	t.check(s.defences.garrison_tower(u) == key, "in the tower")
	t.check(a.state[u] == AD.St.GARRISON and int(a.tk[u]) == key, "GARRISON, on the tower tile")
	t.check(int(a.rng[u]) == rng0 + Defences.GARRISON_RANGE, "+GARRISON_RANGE reach")
	t.check(s.defences.garrison_tower(far) < 0 and s.events.size() == ne + 1, "too far: refused with an event")
	for i in 40:
		s.step()
	t.check(s.defences.garrison_tower(u) == key and int(a.tk[u]) == key, "held on the tower over 40 ticks")
	t.check(a.state[u] == AD.St.GARRISON or a.state[u] == AD.St.FIGHT, "still garrisoned (state %d)" % a.state[u])
	_roundtrip(t, s, "garrisoned")
	_apply_now(s, [Commands.ungarrison(0, [u])])
	t.check(s.defences.garrison_tower(u) < 0 and int(a.rng[u]) == rng0, "out: reach back")
	t.check(a.state[u] == AD.St.IDLE and int(a.tk[u]) != key, "out: IDLE, stepped off the tower")
	# H3 evicted loop: the tower comes down under a garrison
	_apply_now(s, [Commands.garrison(0, at.x, at.y, [u])])
	t.check(s.defences.garrison_tower(u) == key, "back in")
	_apply_now(s, [Commands.wall_remove(0, at.x, at.y)])
	for i in Defences.GARRISON_CHECK_TICKS + 1:
		s.step()
	t.check(s.defences.garrison_tower(u) < 0 and s.defences.evicted.is_empty(), "evicted, list cleared")
	t.check(int(a.rng[u]) == rng0 and a.state[u] != AD.St.GARRISON, "evicted: reach back, not GARRISON")

func test_wd2_garrison_keeps_record_key(t) -> void:
	var s = _solo(SEED_D)
	var c = s.colony
	var at := _free_block(s, c, 4, 1)
	if at.x < 0:
		t.check(false, "no free run")
		return
	_apply_now(s, [Commands.wall(0, at.x, at.y, at.x, at.y, "tower")])
	var u := _soldier(s, AD.player_faction(0), posmod(at.x + 1, Defs.WORLD_W), at.y)
	if c.mil == null:
		c.mil = CA.new()
	var rec := [0, -1, 0, -1, {"id": 9999}]
	c.mil.sol[u] = rec
	_apply_now(s, [Commands.garrison(0, at.x, at.y, [u])])
	t.check(s.defences.garrison_tower(u) >= 0, "in")
	t.check(c.mil.sol.has(u) and c.mil.sol[u] == rec and c.mil.count() == 1, "record keyed by the same row (in)")
	_apply_now(s, [Commands.ungarrison(0, [u])])
	t.check(c.mil.sol.has(u) and c.mil.sol[u] == rec and c.mil.count() == 1, "record keyed by the same row (out)")

func test_wd2_dead_leaves_tower(t) -> void:
	var s = _solo(SEED_D)
	var at := _free_block(s, s.colony, 4, 1)
	if at.x < 0:
		t.check(false, "no free run")
		return
	_apply_now(s, [Commands.wall(0, at.x, at.y, at.x, at.y, "tower")])
	var u := _soldier(s, AD.player_faction(0), posmod(at.x + 1, Defs.WORLD_W), at.y)
	_apply_now(s, [Commands.garrison(0, at.x, at.y, [u])])
	t.check(s.defences.garrison_tower(u) >= 0, "in")
	s.army.kill(u)
	t.check(s.defences.garrison_tower(u) < 0, "a dead soldier leaves the garrison at once (before its row is reused)")

# --- 4. H5 ------------------------------------------------------------------------------------------------------

func test_wd2_turret_gone_on_break(t) -> void:
	var s = _solo(SEED_D)
	var at := _free_block(s, s.colony, 2, 1)
	if at.x < 0:
		t.check(false, "no free tile")
		return
	_apply_now(s, [Commands.wall(0, at.x, at.y, at.x, at.y, "gun_turret")])
	t.check(s.defences.has_turret(at.x, at.y), "turret placed")
	var a = s.army
	var v: int = a.spawn("militia", AD.Faction.BANDIT, (at.x + 1) * AD.SUB + AD.SUB / 2, at.y * AD.SUB + AD.SUB / 2)
	if v < 0:
		t.check(false, "bandit not spawned")
		return
	var broke := false
	for i in 20000:
		a.strike_wall(v, at.x, at.y)
		if s.colony.walls.kind_at(at.x, at.y) < 0:
			broke = true
			break
	t.check(broke, "the turret piece breaks")
	t.check(not s.defences.has_turret(at.x, at.y), "H5: its gun is gone the moment the piece breaks")

# --- 5. twin sims + round trips ---------------------------------------------------------------------------------

static func _script(s) -> Array:
	var h := _hero_pen(s)
	if h.x < 0:
		return []
	_apply_now(s, [Commands.wall(0, h.x + LAST.x, h.y + LAST.y, h.x + LAST.x, h.y + LAST.y, "palisade")])   # refused
	var at := _free_block(s, s.colony, 6, 1)
	if at.x < 0:
		return []
	_apply_now(s, [Commands.trap(0, at.x + 4, at.y, at.x + 5, at.y)])
	_apply_now(s, [Commands.wall(0, at.x, at.y, at.x, at.y, "tower")])
	var u := _soldier(s, AD.player_faction(0), posmod(at.x + 2, Defs.WORLD_W), at.y)
	_apply_now(s, [Commands.garrison(0, at.x, at.y, [u])])
	for i in 20:
		s.step()
	return [h, at, u]

func test_wd2_twin_hash_and_roundtrip(t) -> void:
	var s = _solo(SEED_D)
	var q = _solo(SEED_D)
	var rs := _script(s)
	var rq := _script(q)
	t.check(not rs.is_empty() and rs == rq, "same script on both")
	if rs.is_empty():
		return
	t.check(s.state_hash() == q.state_hash(), "twin sims hash equal")
	var u: int = rs[2]
	t.check(s.defences.garrison_tower(u) >= 0 and q.defences.garrison_tower(u) >= 0, "both garrisoned")
	var cs = _roundtrip(t, s, "twin A")
	var cq = _roundtrip(t, q, "twin B")
	t.check(cs.defences.garrison_tower(u) == s.defences.garrison_tower(u), "garrison survives the load")
	t.check(int(cs.army.rng[u]) == int(s.army.rng[u]), "garrison reach survives the load")
	for i in 20:
		cs.step()
		cq.step()
	t.check(cs.state_hash() == cq.state_hash(), "loaded twins stay equal")

# --- 6. MP: a peer's commands -----------------------------------------------------------------------------------

func test_wd2_mp_peer_commands(t) -> void:
	var ra := _duo(t, SEED_D)
	var rb := _duo(t, SEED_D)
	if ra.is_empty() or rb.is_empty():
		return
	var s = ra[0]
	var q = rb[0]
	_rich(s.players[1].colony)
	_rich(q.players[1].colony)
	var at := _free_block(s, s.players[1].colony, 6, 1)
	if at.x < 0:
		t.check(false, "no free run")
		return
	var fac: int = AD.player_faction(1)
	var us := _soldier(s, fac, posmod(at.x + 2, Defs.WORLD_W), at.y)
	var uq := _soldier(q, fac, posmod(at.x + 2, Defs.WORLD_W), at.y)
	t.check(us == uq and us >= 0, "same row on both")
	var script := {
		2: [_by(Commands.wall(0, at.x, at.y, at.x, at.y, "tower"), 1), _by(Commands.trap(0, at.x + 4, at.y), 1)],
		5: [_by(Commands.garrison(0, at.x, at.y, [us]), 1)],
		8: [_by(Commands.trap_remove(0, at.x + 4, at.y), 0)],   # not player 0's trap: refused on both
		30: [_by(Commands.ungarrison(0, [us]), 1)],
	}
	for i in 45:
		if script.has(i):
			for cmd in script[i]:
				var ca: Dictionary = cmd.duplicate(true)
				var cb: Dictionary = cmd.duplicate(true)
				ca["tick"] = s.tick
				cb["tick"] = q.tick
				s.enqueue(ca)
				q.enqueue(cb)
		s.step()
		q.step()
		if s.state_hash() != q.state_hash():
			t.check(false, "peers diverged at tick %d" % s.tick)
			return
		if i == 20:
			t.check(s.defences.garrison_tower(us) == Defs.tkey(at.x, at.y), "peer 1's soldier garrisoned")
			t.check(q.defences.garrison_tower(us) == s.defences.garrison_tower(us), "the same on both")
	t.check(s.defences.has_trap(at.x + 4, at.y) and s.defences.trap_pid(at.x + 4, at.y) == 1, "peer 1's trap stays")
	t.check(q.defences.has_trap(at.x + 4, at.y), "on both")
	t.check(s.defences.garrison_tower(us) < 0 and q.defences.garrison_tower(us) < 0, "ungarrisoned on both")
	_roundtrip(t, s, "mp A")
