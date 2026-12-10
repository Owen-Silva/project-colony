extends RefCounted
## Army walls layer tests (stage 5, lane A3a: sim/army/walls.gd). Place / remove / refund, hp and breach, gates,
## the PvP shield gate, a save round-trip through JSON (ints only, edit-order independent), the arena scenarios
## run on ArenaWalls and on Walls with identical army hashes (drop-in), and a 5000-piece blocks_move micro-bench
## that prints its timing.

const Defs = preload("res://sim/defs.gd")
const AD = preload("res://sim/army/army_defs.gd")
const Walls = preload("res://sim/army/walls.gd")
const Player = preload("res://sim/player.gd")
const Scen = preload("res://tools/army_scenarios.gd")

const BX := 1000
const BY := 5000

static func _stock(n: int) -> Array:
	var s: Array = []
	s.resize(Defs.RES_COUNT)
	s.fill(n)
	return s

## True when every value in the dict (recursively through Arrays) is an int, String or bool: no floats.
static func _no_floats(v) -> bool:
	match typeof(v):
		TYPE_FLOAT:
			return false
		TYPE_DICTIONARY:
			for k in v:
				if not _no_floats(v[k]):
					return false
		TYPE_ARRAY:
			for e in v:
				if not _no_floats(e):
					return false
	return true

# --- Kinds ----------------------------------------------------------------------------------------------

func test_army_walls_kinds_match_structs(t) -> void:
	t.check(Walls.COSTS.size() == Walls.KINDS.size(), "one COSTS row per kind")
	for i in Walls.KINDS.size():
		var nm: String = Walls.KINDS[i]
		t.check(AD.STRUCTS.has(nm), "kind %s is an AD.STRUCTS row" % nm)
		t.check(Walls.K_HP[i] == int(AD.STRUCTS[nm].hp) * AD.MILLI, "%s hpmax from AD.STRUCTS" % nm)
		t.check(Walls.K_ARM[i] == int(AD.STRUCTS[nm].arm), "%s armour from AD.STRUCTS" % nm)
		t.check(Walls.kind_id(nm) == i, "kind_id(%s)" % nm)
		t.check((Walls.cost(nm) as Array).size() == Defs.RES_COUNT, "%s cost is RES_COUNT long" % nm)
	t.check(Walls.KINDS[Walls.GATE] == "gate", "GATE index names the gate")
	t.check(Walls.kind_id("moat") == -1 and Walls.cost("moat").is_empty(), "unknown kind -> -1 / empty cost")
	for p in 6:
		t.check(Walls.fac_pid(Player.faction_of(p)) == p, "fac_pid inverts Player.faction_of(%d)" % p)
	t.check(Walls.fac_pid(AD.Faction.BANDIT) == -1 and Walls.fac_pid(AD.Faction.BEAST) == -1, "bandits/beasts: no pid")

# --- Place / remove / refund ----------------------------------------------------------------------------

func test_army_walls_place_remove_refund(t) -> void:
	var w = Walls.new()
	t.check(w.is_empty() and w.nav_version == 0, "a new layer is empty at nav_version 0")
	var st := _stock(10)
	t.check(w.place_paid(st, BX, BY, "stone_wall", 0, 0) == "", "stone wall placed")
	t.check(st[Defs.Res.STONE] == 8 and st[Defs.Res.CUT_STONE] == 9 and st[Defs.Res.LOGS] == 10, "stone wall paid 2 stone + 1 cut stone")
	t.check(w.nav_version == 1 and w.size() == 1, "place bumps nav_version")
	t.check(w.piece_at(BX, BY) == Defs.tkey(BX, BY), "piece_at gives the tile key")
	t.check(w.place(BX, BY, "palisade", 0) != "", "a second piece on the same tile is refused")
	t.check(w.place(BX + 1, BY, "moat", 0) != "", "an unknown kind is refused")
	t.check(w.place(BX, -1, "palisade", 0) != "" and w.place(BX, Defs.WORLD_H, "palisade", 0) != "", "off the map is refused")
	t.check(w.nav_version == 1, "refused places do not bump nav_version")
	var poor := _stock(0)
	t.check(w.place_paid(poor, BX + 1, BY, "palisade", 0, 0) != "" and w.size() == 1, "too poor: refused, nothing placed")
	t.check(poor[Defs.Res.LOGS] == 0, "a refused place takes nothing")
	# wrap seam: x = -1 is x = WORLD_W - 1
	t.check(w.place(-1, BY, "palisade", 0, 0) == "", "palisade placed across the seam")
	t.check(w.piece_at(Defs.WORLD_W - 1, BY) == Defs.tkey(-1, BY) and w.blocks_move(Defs.WORLD_W - 1, BY, 0), "seam piece seen from both sides")
	# refund: intact = full cost; damaged = cost x hp / hpmax floored
	var rf: Array = w.refund_of(BX, BY)
	t.check(rf[Defs.Res.STONE] == 2 and rf[Defs.Res.CUT_STONE] == 1, "intact stone wall refunds its full cost")
	w.damage(BX, BY, w.hpmax_at(BX, BY) / 2)
	rf = w.refund_of(BX, BY)
	t.check(rf[Defs.Res.STONE] == 1 and rf[Defs.Res.CUT_STONE] == 0, "half-broken stone wall refunds floor(cost / 2)")
	t.check(w.remove_by(st, BX, BY, 3) == "not your wall" and w.size() == 2, "only the owner pid takes a wall down")
	var v0: int = w.nav_version
	t.check(w.remove_by(st, BX, BY, 0) == "" and w.size() == 1, "owner takes it down")
	t.check(st[Defs.Res.STONE] == 9 and st[Defs.Res.CUT_STONE] == 9, "refund lands in the stock")
	t.check(w.nav_version == v0 + 1 and w.piece_at(BX, BY) == -1 and not w.blocks_move(BX, BY, 1), "remove clears the tile and bumps nav_version")
	t.check(w.remove(BX, BY).is_empty() and w.remove_by(st, BX, BY, 0) == "no wall here", "removing nothing is a no-op")
	# swap-remove keeps the map consistent
	for i in 20:
		w.place(BX + i, BY + 3, "palisade", 0, 0)
	for i in range(0, 20, 3):
		w.remove(BX + i, BY + 3)
	var ok := true
	for i in 20:
		var want := i % 3 != 0
		if (w.piece_at(BX + i, BY + 3) >= 0) != want or w.blocks_move(BX + i, BY + 3, 0) != want:
			ok = false
	t.check(ok and w.size() == 1 + 20 - 7, "swap-remove keeps every other piece answerable")

# --- hp, breach, repair ---------------------------------------------------------------------------------

func test_army_walls_hp_and_breach(t) -> void:
	var w = Walls.new()
	w.place(BX, BY, "palisade", AD.Faction.PLAYER, 0)
	var mx: int = w.hpmax_at(BX, BY)
	t.check(mx == int(AD.STRUCTS.palisade.hp) * AD.MILLI and w.hp_at(BX, BY) == mx, "a new piece is at full hp (milli)")
	var v0: int = w.nav_version
	t.check(not w.damage(BX, BY, 0) and not w.damage(BX, BY, -5) and w.hp_at(BX, BY) == mx, "zero/negative damage does nothing")
	t.check(not w.damage(BX, BY, mx / 4), "a hit that leaves hp does not break")
	t.check(w.hp_at(BX, BY) == mx - mx / 4 and w.nav_version == v0, "hits lower hp without bumping nav_version")
	t.check(w.repair_need_at(BX, BY) == 0, "75%% hp: no repair yet (threshold %d%%)" % Walls.REPAIR_BELOW_PCT)
	w.damage(BX, BY, mx / 4)
	t.check(w.repair_need_at(BX, BY) == mx / 2, "50% hp: repair need is the missing hp")
	t.check(Walls.repair_res("palisade") == Defs.Res.LOGS and Walls.repair_res("stone_wall") == Defs.Res.CUT_STONE, "repair resource per kind")
	t.check(Walls.repair_units(300 * AD.MILLI) == 3 and Walls.repair_units(1) == 1 and Walls.repair_units(0) == 0, "1 unit per 100 hp, rounded up")
	t.check(w.repair(BX, BY, mx) == mx / 2 and w.hp_at(BX, BY) == mx, "repair is capped at hpmax")
	t.check(w.breach_cost_at(BX, BY) == Walls.BREACH_BASE + int(AD.STRUCTS.palisade.hp) / Walls.BREACH_DPS_EST, "breach cost from hp")
	t.check(w.breach_cost_at(BX + 5, BY) == 0, "no piece: breach cost 0")
	t.check(w.burns_at(BX, BY), "palisades burn")
	t.check(w.damage(BX, BY, mx + 1), "the killing blow breaks the piece")
	t.check(w.piece_at(BX, BY) == -1 and not w.blocks_move(BX, BY, AD.Faction.BANDIT), "a broken piece is gone (the breach is open)")
	t.check(w.broken == 1 and w.breaches.size() == 1 and w.breaches[0] == Defs.tkey(BX, BY), "the breach is counted and listed")
	t.check(w.nav_version == v0 + 1, "a break bumps nav_version")
	t.check(w.refund_of(BX, BY).is_empty(), "a broken piece refunds nothing")
	t.check(not w.damage(BX, BY, mx), "hitting an empty tile does nothing")
	w.clear_breaches()
	t.check(w.breaches.is_empty() and w.broken == 1, "clear_breaches empties the list, keeps the count")

# --- Gates and the hook answers -------------------------------------------------------------------------

func test_army_walls_gates_and_hook(t) -> void:
	var w = Walls.new()
	var me := Player.faction_of(1)
	w.place(BX, BY, "gate", me, 1)
	w.place(BX + 1, BY, "stone_wall", me, 1)
	w.place(BX + 2, BY, "tower", me, 1)
	w.place(BX + 3, BY, "palisade", me, 1)
	t.check(not w.blocks_move(BX, BY, me), "a gate opens for its owner")
	t.check(w.blocks_move(BX, BY, AD.Faction.BANDIT) and w.blocks_move(BX, BY, Player.faction_of(2)), "a gate is shut to others")
	t.check(w.blocks_move(BX + 1, BY, me) and w.blocks_move(BX + 3, BY, me), "walls block their owner too")
	var v0: int = w.nav_version
	t.check(w.set_locked(BX, BY, true) and w.is_locked(BX, BY) and w.blocks_move(BX, BY, me), "a locked gate blocks its owner")
	t.check(w.nav_version == v0 + 1, "locking bumps nav_version")
	t.check(w.set_locked(BX, BY, true) and w.nav_version == v0 + 1, "re-locking is not an edit")
	t.check(w.set_locked(BX, BY, false) and not w.blocks_move(BX, BY, me), "unlocked: the owner passes again")
	t.check(not w.set_locked(BX + 1, BY, true) and not w.set_locked(BX + 9, BY, true), "only gates lock")
	for i in 4:
		var nm: String = Walls.KINDS[w.kind_at(BX + i, BY)]
		var s: Dictionary = AD.STRUCTS[nm]
		t.check(w.blocks_los(BX + i, BY) == bool(s.los) and w.cover_at(BX + i, BY) == int(s.cover)
			and w.elev_at(BX + i, BY) == int(s.elev) and w.armour_at(BX + i, BY) == int(s.arm), "%s hook answers = AD.STRUCTS" % nm)
		t.check(w.owner_at(BX + i, BY) == me and w.pid_at(BX + i, BY) == 1, "%s owner faction + pid" % nm)
	t.check(w.kind_at(BX + 9, BY) == -1 and w.owner_at(BX + 9, BY) == -1 and w.pid_at(BX + 9, BY) == -1, "empty tile answers -1")
	t.check(not w.blocks_los(BX + 9, BY) and w.cover_at(BX + 9, BY) == 0 and w.hpmax_at(BX + 9, BY) == 0, "empty tile answers 0/false")

# --- PvP shield gate ------------------------------------------------------------------------------------

func test_army_walls_pvp_shield(t) -> void:
	var w = Walls.new()
	w.place(BX, BY, "palisade", Player.faction_of(1), 1)
	var mx: int = w.hpmax_at(BX, BY)
	w.damage_by(BX, BY, 1000, Player.faction_of(2))
	t.check(w.hp_at(BX, BY) == mx - 1000, "PvP on: another player's soldiers damage the wall")
	w.shield_mask = 1 << 1
	w.damage_by(BX, BY, 1000, Player.faction_of(2))
	w.damage_by(BX, BY, 1000, Player.faction_of(0))
	t.check(w.hp_at(BX, BY) == mx - 1000, "shielded owner: no PvP damage from any player")
	w.damage_by(BX, BY, 1000, AD.Faction.BANDIT)
	t.check(w.hp_at(BX, BY) == mx - 2000, "shielded owner: bandits still hit")
	w.shield_mask = 1 << 3
	w.damage_by(BX, BY, 1000, Player.faction_of(2))
	t.check(w.hp_at(BX, BY) == mx - 3000, "another pid's shield does not cover this wall")
	t.check(not w.damage_by(BX + 4, BY, 1000, Player.faction_of(2)), "empty tile: nothing")

# --- Save round-trip ------------------------------------------------------------------------------------

static func _fill(w, order: int) -> void:
	# 300 pieces in a deterministic pattern, placed forward (order 0) or backward (order 1), some damaged/locked
	var idx := range(300)
	if order == 1:
		idx.reverse()
	for i in idx:
		var k: int = i % 4
		var p: int = i % 6
		w.place(BX - 150 + i, BY + (i % 7), k, Player.faction_of(p), p)
	for i in range(0, 300, 11):
		w.damage(BX - 150 + i, BY + (i % 7), 37 * AD.MILLI + i)
	for i in range(2, 300, 8):    # i % 4 == 2: gates
		w.set_locked(BX - 150 + i, BY + (i % 7), true)

func test_army_walls_save_roundtrip(t) -> void:
	var a = Walls.new()
	_fill(a, 0)
	a.place(BX + 500, BY, "palisade", 0, 0)
	a.damage(BX + 500, BY, 10 ** 9)    # one breach on record
	var d: Dictionary = a.to_dict()
	t.check(_no_floats(d), "to_dict holds ints only")
	var parsed = JSON.parse_string(JSON.stringify(d))    # JSON turns ints into floats
	t.check(parsed is Dictionary, "the save parses")
	var b = Walls.from_dict(parsed)
	t.check(b.canonical() == a.canonical(), "save -> JSON -> load: same canonical (%d pieces)" % b.size())
	t.check(_no_floats(b.to_dict()), "a loaded layer stores ints, not JSON floats")
	t.check(b.nav_version == a.nav_version and b.broken == a.broken and b.size() == a.size(), "nav_version, broken and size survive")
	var ok := true
	for i in 300:
		var tx := BX - 150 + i
		var ty := BY + (i % 7)
		for f in [0, 16, 17, 1]:
			if a.blocks_move(tx, ty, f) != b.blocks_move(tx, ty, f):
				ok = false
		if a.hp_at(tx, ty) != b.hp_at(tx, ty) or a.pid_at(tx, ty) != b.pid_at(tx, ty) or a.is_locked(tx, ty) != b.is_locked(tx, ty):
			ok = false
	t.check(ok, "every loaded piece answers like the original")
	# edit order never leaks into saves or hashes (slot order differs, key order does not)
	var c = Walls.new()
	_fill(c, 1)
	var a2 = Walls.new()
	_fill(a2, 0)
	t.check(c.canonical() == a2.canonical() and JSON.stringify(c.to_dict()) == JSON.stringify(a2.to_dict()), "forward vs backward placement: same save and hash")
	var e = Walls.from_dict({})
	t.check(e.is_empty() and e.canonical() == Walls.new().canonical(), "an absent/empty save loads as no walls")
	var junk = Walls.from_dict({"key": [5, 5, -3, 9], "kind": [0, 1, 0, 99], "hp": [100, 100, 100, 100]})
	t.check(junk.size() == 1 and junk.kind_at(5, 0) == 0, "duplicate keys, negative keys and unknown kinds are skipped")

# --- Drop-in for the arena ------------------------------------------------------------------------------

static func _swap_walls(c: Dictionary) -> void:
	var aw = c.walls
	var w = Walls.new()
	var ks: Array = aw.pieces.keys()
	ks.sort()
	for k in ks:
		var p: Array = aw.pieces[k]
		w.place(int(k) % Defs.WORLD_W, int(k) / Defs.WORLD_W, String(p[0]), int(p[2]))
	c.army.set_walls(w)
	c.walls = w

func test_army_walls_arena_dropin(t) -> void:
	for nm in ["ridge", "gap"]:
		var c1: Dictionary = Scen.build(nm, AD.Lod.HOT)
		var c2: Dictionary = Scen.build(nm, AD.Lod.HOT)
		_swap_walls(c2)
		var r1: Dictionary = Scen.run_ctx(c1, 1500)
		var r2: Dictionary = Scen.run_ctx(c2, 1500)
		t.check(c1.army.canonical() == c2.army.canonical(), "%s: same army hash on ArenaWalls and Walls" % nm)
		t.check(r1.winner == r2.winner and r1.ticks == r2.ticks and str(r1.up) == str(r2.up), "%s: same result" % nm)
		t.check(r1.walls_broken == r2.walls_broken, "%s: same walls broken (%d vs %d)" % [nm, r1.walls_broken, r2.walls_broken])
		t.check(c2.walls.size() == c1.walls.pieces.size(), "%s: same pieces standing" % nm)

# --- Micro-bench ----------------------------------------------------------------------------------------

func test_army_walls_bench_5000(t) -> void:
	var w = Walls.new()
	# 5000 pieces: 25 rings of 200 tiles (50 x 50 squares) spread over the map, gates every 20th piece
	var t0 := Time.get_ticks_usec()
	var placed := 0
	for r in 25:
		var ox := 2000 + (r % 5) * 400
		var oy := 3000 + (r / 5) * 400
		for i in 200:
			var side := i / 50
			var j := i % 50
			var tx := ox + (j if side == 0 else (50 if side == 1 else (50 - j if side == 2 else 0)))
			var ty := oy + (0 if side == 0 else (j if side == 1 else (50 if side == 2 else 50 - j)))
			if w.place(tx, ty, Walls.GATE if i % 20 == 0 else 1, Player.faction_of(r % 6), r % 6) == "":
				placed += 1
	var t_place := Time.get_ticks_usec() - t0
	t.check(placed == 5000 and w.size() == 5000, "5000 pieces placed (%d)" % placed)
	# 1000 units x 200 probes = 200000 blocks_move: half on ring tiles, half on open ground near them
	var qx := PackedInt32Array()
	var qy := PackedInt32Array()
	var ks: PackedInt32Array = w.sorted_keys()
	for u in 1000:
		var k := ks[(u * 7919) % ks.size()]
		qx.append(k % Defs.WORLD_W + (u & 1) * (3 + u % 5))
		qy.append(k / Defs.WORLD_W + (u & 1))
	var hits := 0
	t0 = Time.get_ticks_usec()
	for rep in 200:
		var fac := 0 if (rep & 1) == 0 else AD.Faction.BANDIT
		for u in 1000:
			if w.blocks_move(qx[u], qy[u], fac):
				hits += 1
	var t_q := Time.get_ticks_usec() - t0
	var ns_per := t_q * 1000 / 200000
	# nav_version invalidation: one edit, then the sorted walk rebuild
	t0 = Time.get_ticks_usec()
	w.damage(qx[0], qy[0], 10 ** 9)
	var n2: int = w.sorted_keys().size()
	var t_inval := Time.get_ticks_usec() - t0
	t0 = Time.get_ticks_usec()
	var h: PackedInt32Array = w.canonical()
	var t_hash := Time.get_ticks_usec() - t0
	print("walls bench: 5000 pieces placed in %d us; 200000 blocks_move in %d us (%d ns/query, %d blocked); edit + sorted_keys rebuild %d us; canonical %d us (%d ints)" % [
		t_place, t_q, ns_per, hits, t_inval, t_hash, h.size()])
	t.check(hits > 0 and hits < 200000, "the bench probes both walls and open ground (%d blocked)" % hits)
	t.check(n2 == 4999, "the edit is visible in the rebuilt sorted walk")
	# O(1) guard, loose on purpose (a slow CI box is fine; a scan over 5000 pieces per query is not)
	t.check(ns_per < 20000, "blocks_move stays O(1): %d ns/query" % ns_per)

# --- v0.2.1 art (lane v021-art-L15): concrete_wall + modern defences in game/art/recipes/army_walls.gd ----------

const WArt = preload("res://game/art/recipes/army_walls.gd")
const WPx = preload("res://game/art/px.gd")
## Silhouette floor: every new kind's alpha mask differs from every other kind's (both stages each, same canvas and
## origin) by at least this many pixels. 40 px = 2.2% of the 32x56 cell, about a 6x7 block: at 1x that is a whole
## soldier's head-and-shoulders of shape, so two kinds that pass can't be mistaken for each other by outline alone.
const ART_MIN_XOR := 40

static func _art_new() -> Array:
	var out: Array = []
	for st in 2:
		for mask in 16:
			out.append(["concrete_wall", "concrete_wall m%d s%d" % [mask, st], WArt.wall("concrete_wall", mask, st)])
	for kind: String in WArt.DEFENCE_KINDS:
		for st in 2:
			out.append([kind, "%s s%d" % [kind, st], WArt.defence(kind, st)])
	return out

static func _art_key_px(im: Image) -> Array:   # [on-ramp count, off-ramp count]
	var on := 0
	var off := 0
	for y in im.get_height():
		for x in im.get_width():
			var c := im.get_pixel(x, y)
			if c.a < 0.5 or c.r8 != 255 or c.g8 != 0:
				continue
			if c.b8 in [200, 210, 220, 230]: on += 1
			else: off += 1
	return [on, off]

static func _art_xor(a: Image, b: Image) -> int:
	var n := 0
	for y in a.get_height():
		for x in a.get_width():
			if (a.get_pixel(x, y).a > 0.5) != (b.get_pixel(x, y).a > 0.5): n += 1
	return n

func test_army_walls_art_v021_sizes(t) -> void:
	t.check(WArt.KINDS.slice(0, 2) == ["stone_wall", "palisade"] and "concrete_wall" in WArt.KINDS, "KINDS keeps the old order, adds concrete_wall")
	t.check(WArt.DEFENCE_KINDS == ["bunker", "mg_nest", "at_gun", "landmine"], "DEFENCE_KINDS ids")
	var bad := 0
	var empty := 0
	var t0 := Time.get_ticks_usec()
	var all := _art_new()
	var ms := (Time.get_ticks_usec() - t0) / 1000.0
	for e: Array in all:
		var im: Image = e[2]
		if im.get_size() != WArt.WALL_SIZE: bad += 1
		if im.get_used_rect().size.x < 6: empty += 1
	t.check(bad == 0, "every concrete_wall mask x stage and defence x stage is WALL_SIZE (%d wrong)" % bad)
	t.check(empty == 0, "no new sprite is empty (%d)" % empty)
	print("    v0.2.1 walls/defences: %d sprites baked in %.1f ms" % [all.size(), ms])

func test_army_walls_art_v021_key_ramp(t) -> void:
	for e: Array in _art_new():
		var k := _art_key_px(e[2])
		t.check(k[1] == 0, "%s: no r255/g0 pixel off the KEY ramp (%d)" % [e[1], k[1]])
		var spent: bool = e[0] == "landmine" and String(e[1]).ends_with("s1")
		if not spent:
			t.check(k[0] >= 2, "%s: carries team KEY pixels (%d)" % [e[1], k[0]])

func test_army_walls_art_v021_silhouettes(t) -> void:
	var ims: Array = []
	for kind: String in ["stone_wall", "palisade", "concrete_wall"]:
		for st in 2:
			ims.append([kind, "%s m10 s%d" % [kind, st], WArt.wall(kind, 10, st)])
	for kind: String in WArt.DEFENCE_KINDS:
		for st in 2:
			ims.append([kind, "%s s%d" % [kind, st], WArt.defence(kind, st)])
	var lo := 1 << 30
	var lo_pair := ""
	for i in ims.size():
		for j in range(i + 1, ims.size()):
			var ki: String = ims[i][0]
			var kj: String = ims[j][0]
			if ki == kj or (ki in ["stone_wall", "palisade"] and kj in ["stone_wall", "palisade"]):
				continue
			var n := _art_xor(ims[i][2], ims[j][2])
			if n < lo:
				lo = n; lo_pair = "%s vs %s" % [ims[i][1], ims[j][1]]
			t.check(n >= ART_MIN_XOR, "%s vs %s silhouettes differ by %d px (>= %d)" % [ims[i][1], ims[j][1], n, ART_MIN_XOR])
	print("    v0.2.1 silhouette min XOR %d px (%s), N=%d" % [lo, lo_pair, ART_MIN_XOR])

func test_army_walls_art_v021_stages_differ(t) -> void:
	for e in [["concrete_wall", 10], ["concrete_wall", 5], ["concrete_wall", 0]]:
		t.check(WPx.digest(WArt.wall(e[0], e[1], 0)) != WPx.digest(WArt.wall(e[0], e[1], 1)), "%s m%d: damaged stage differs" % [e[0], e[1]])
	for kind: String in WArt.DEFENCE_KINDS:
		t.check(WPx.digest(WArt.defence(kind, 0)) != WPx.digest(WArt.defence(kind, 1)), "%s: damaged stage differs" % kind)

## Public vs private (Owen: "an obvious thing so you can tell public stuff from private stuff the government
## cant use"): the brass government standard and a family's swallow-tail banner must differ in SHAPE, not just
## colour, so they read in greyscale / to a colour-blind player. Alpha masks must differ by >= ART_MIN_XOR px
## for every crest and number, and the banner's mask must not depend on crest or number (one shape = private).
const WInd = preload("res://game/art/recipes/industry.gd")

func test_army_walls_art_v021_flag_masks(t) -> void:
	var std: Image = WInd.standard()
	t.check(std.get_size() == WInd.FLAG_SIZE, "standard() is FLAG_SIZE (%s)" % str(std.get_size()))
	var ref: Image = WInd.family_banner(1, 1)
	var lo := 1 << 30
	for crest in [1, 2, 3, 7, 12]:
		for number in [1, 7, 42, 99, 123]:
			var fam: Image = WInd.family_banner(crest, number)
			t.check(fam.get_size() == WInd.FLAG_SIZE, "family_banner(%d, %d) is FLAG_SIZE" % [crest, number])
			var n := _art_xor(std, fam)
			lo = mini(lo, n)
			t.check(n >= ART_MIN_XOR, "standard vs family_banner(%d, %d) alpha masks differ by %d px (>= %d)" % [crest, number, n, ART_MIN_XOR])
			t.check(_art_xor(ref, fam) == 0, "family_banner(%d, %d) keeps the one private shape" % [crest, number])
	for y in WInd.FLAG_SIZE.y:
		t.check(std.get_pixel(0, y).a == 0.0 and ref.get_pixel(0, y).a == 0.0, "hoist column 0 row %d left clear for the pole" % y)
	print("    v0.2.1 flags: standard vs family banner min mask XOR %d px" % lo)
