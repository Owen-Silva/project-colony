extends RefCounted
## Hauling lane tests (lane hauling, 2026-12-05; DESIGN "Hauling (real carrying)"): sim/hauling.gd (piles on the
## ground per chunk, haul jobs, carts, weight) and its hooks in sim/colony.gd, sim/sim.gd (the hero), sim/industry.gd
## (mines) and sim/tech.gd (the "carts" node). Terrain is set up by hand (grass + planted trees / boulders next to
## the crate) so every run is the same.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const World = preload("res://sim/world.gd")
const Commands = preload("res://sim/commands.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const Hauling = preload("res://sim/hauling.gd")
const Industry = preload("res://sim/industry.gd")
const T = Defs.Terrain
const R = Defs.Res

const SEED := 4242
const SEAM_SEED := 77
## A 3 x 4 grove east of the crate (offsets from the crate) and spots for a woodcutter beside it.
const GROVE := [Vector2i(7, -2), Vector2i(8, -2), Vector2i(9, -2), Vector2i(7, -1), Vector2i(8, -1), Vector2i(9, -1),
	Vector2i(7, 1), Vector2i(8, 1), Vector2i(9, 1), Vector2i(7, 2), Vector2i(8, 2), Vector2i(9, 2)]
const WC_SPOTS := [Vector2i(11, -1), Vector2i(11, 0), Vector2i(12, -1), Vector2i(11, 3), Vector2i(5, 3)]

# --- helpers ---------------------------------------------------------------------------------------

func _new_sim(seed: int = SEED):
	var s = Sim.new()
	s.new_game(seed)
	return s

static func _at(s, dx: int, dy: int) -> Vector2i:
	var h: Vector2i = s.colony.home
	return Vector2i(posmod(h.x + dx, Defs.WORLD_W), h.y + dy)

static func _clear(s, dx0: int, dy0: int, dx1: int, dy1: int) -> void:
	for dy in range(dy0, dy1 + 1):
		for dx in range(dx0, dx1 + 1):
			var p := _at(s, dx, dy)
			if not s.world.blocked.has(Defs.tkey(p.x, p.y)):
				s.world.set_tile(p.x, p.y, T.GRASS)

static func _plant(s, offs: Array, terrain: int = T.FOREST) -> Array:
	var out: Array = []
	for off in offs:
		var p := _at(s, off.x, off.y)
		if not s.world.blocked.has(Defs.tkey(p.x, p.y)):
			s.world.set_tile(p.x, p.y, terrain)
			out.append(p)
	return out

static func _steps(s, n: int) -> void:
	for i in n:
		s.step()

static func _until(s, max_ticks: int, f: Callable) -> int:
	for i in max_ticks:
		s.step()
		if f.call():
			return i + 1
	return -1

static func _place_done(s, kind: String, offs: Array) -> int:
	for off in offs:
		var p := _at(s, off.x, off.y)
		if s.placement_error(kind, p.x, p.y) == "":
			var id: int = s.colony.place(kind, p.x, p.y)
			s.colony.debug_complete(id)
			return id
	return 0

## Every pile as [tile key, pile], tile key order.
static func _piles(s) -> Array:
	var out: Array = []
	var g = s.colony.ground
	for ck in g.chunks:
		for tk in g.chunks[ck]:
			out.append([tk, g.chunks[ck][tk]])
	out.sort_custom(func(p, q): return p[0] < q[0])
	return out

static func _kind_units(s, kind: int, owner: int = -1) -> int:
	var n := 0
	for e in _piles(s):
		if int(e[1][Hauling.K]) == kind and (owner < 0 or int(e[1][Hauling.OWN]) == owner):
			n += int(e[1][Hauling.N])
	return n

## Units really lying in piles (counted from the piles, not the layer's running total).
static func _real_units(s) -> int:
	var n := 0
	for e in _piles(s):
		n += int(e[1][Hauling.N])
	return n

## Units of a resource on the way to storage in colonists' hands / promised on piles.
static func _in_hands(s, r: int) -> int:
	var n := 0
	for a in s.colony.agents:
		if int(a.carry) == r:
			n += int(a.amt)
	return n

## Open grass round the crate with the GROVE planted and a staffed (1 worker), finished woodcutter beside it.
func _grove_sim(seed: int = SEED) -> Array:
	var s = _new_sim(seed)
	_clear(s, -4, -6, 14, 6)
	var trees := _plant(s, GROVE)
	var wc := _place_done(s, "woodcutter", WC_SPOTS)
	if wc != 0:
		s.enqueue(Commands.set_workers(s.tick, wc, 1))
	return [s, trees, wc]

# --- 1. determinism --------------------------------------------------------------------------------

func _det_run():
	var r := _grove_sim()
	var s = r[0]
	var lone: Vector2i = _plant(s, [Vector2i(-2, -4)])[0]
	s.world.set_tile(_at(s, 4, 5).x, _at(s, 4, 5).y, T.BOULDER)
	s.hero_x = (s.colony.home.x - 2) * Defs.SUB + Defs.SUB / 2
	s.hero_y = (s.colony.home.y - 3) * Defs.SUB + Defs.SUB / 2
	s.enqueue(Commands.gather(1, lone.x, lone.y))
	return s

func test_hauling_deterministic(t) -> void:
	var a = _det_run()
	var b = _det_run()
	var most := 0
	for n in [300, 900, 1800, 2700]:
		while a.tick < n:
			a.step(); b.step()
			most = maxi(most, a.colony.ground.pile_count())
		t.check(a.state_hash() == b.state_hash(), "same game, different state at tick %d" % n)
		t.check(a.colony.ground.canonical() == b.colony.ground.canonical(), "ground differs at tick %d" % n)
	t.check(most > 0, "nothing ever lay on the ground (the woodcutter and the hero should leave trunks / logs)")
	# The ground is part of the hashed state.
	var h0: int = a.state_hash()
	a.colony.ground.drop(a.colony, R.STONE, 2, _at(a, -3, 4))
	t.check(a.state_hash() != h0, "a pile on the ground does not change the state hash")

# --- 2. tree -> trunk -> logs -> storage ------------------------------------------------------------

func test_hauling_tree_trunk_logs_storage(t) -> void:
	var r := _grove_sim()
	var s = r[0]
	var wc: int = r[2]
	t.check(wc != 0, "no woodcutter spot (test setup)")
	if wc == 0:
		return
	var logs0: int = s.colony.stock[R.LOGS]
	var seen := {"trunk": false, "logs": false}
	var n := _until(s, 4000, func():
		if _kind_units(s, Hauling.TRUNK) > 0:
			seen.trunk = true
		if _kind_units(s, R.LOGS, wc) > 0:
			seen.logs = true
		return seen.trunk and seen.logs and s.colony.stock[R.LOGS] >= logs0 + 6)
	t.check(seen.trunk, "a felled tree never lay on the ground as a trunk")
	t.check(seen.logs, "no logs from the woodcutter ever lay on the ground")
	t.check(n > 0, "logs in storage %d, want >= %d + 6 within 4000 ticks" % [s.colony.stock[R.LOGS], logs0])
	t.check(int(s.colony.building(wc).out[R.LOGS]) == 0, "logs went into the woodcutter's output, not onto the ground")
	t.check(s.colony.produced[R.LOGS] >= 6, "production not counted")
	# Every unit is accounted for: storage + hands + ground = what was cut (nothing duplicated or lost).
	var cut: int = s.colony.produced[R.LOGS]
	var held: int = s.colony.stock[R.LOGS] - logs0 + _in_hands(s, R.LOGS) + _kind_units(s, R.LOGS) + _kind_units(s, Hauling.TRUNK)
	t.check(held == cut, "logs cut %d but storage + hands + ground hold %d" % [cut, held])
	t.check(_real_units(s) == s.colony.ground.unit_count(), "the ground's unit total %d != the piles' %d" % [s.colony.ground.unit_count(), _real_units(s)])

# --- 3. stone, ore and coal land and get hauled -------------------------------------------------------

func test_hauling_stone_ore_coal_land_and_haul(t) -> void:
	var s = _new_sim()
	_clear(s, -4, -6, 14, 6)
	var rocks := _plant(s, [Vector2i(8, -3), Vector2i(9, -3), Vector2i(10, -3), Vector2i(8, -4), Vector2i(9, -4),
		Vector2i(10, -4), Vector2i(8, -5), Vector2i(9, -5), Vector2i(10, -5)], T.BOULDER)
	var q := _place_done(s, "quarry", [Vector2i(11, 0), Vector2i(8, 1), Vector2i(12, -2)])
	t.check(q != 0 and rocks.size() == 9, "no quarry spot (test setup)")
	if q == 0:
		return
	s.enqueue(Commands.set_workers(s.tick, q, 1))
	var c = s.colony
	var stone0: int = c.stock[R.STONE]
	var seen := {"stone": false}
	var n := _until(s, 3000, func():
		if _kind_units(s, R.STONE, q) > 0:
			seen.stone = true
		return seen.stone and c.stock[R.STONE] >= stone0 + 6)
	t.check(seen.stone, "quarried stone never landed on the ground")
	t.check(n > 0, "stone in storage %d, want >= %d + 6" % [c.stock[R.STONE], stone0])
	# Coal and iron ore lying near the crate are carried in like anything else.
	c.ground.drop(c, R.COAL, 6, _at(s, -3, 4))
	c.ground.drop(c, R.IRON_ORE, 4, _at(s, -2, 5))
	var coal0: int = c.stock[R.COAL]
	var ore0: int = c.stock[R.IRON_ORE]
	n = _until(s, 2000, func(): return c.stock[R.COAL] == coal0 + 6 and c.stock[R.IRON_ORE] == ore0 + 4)
	t.check(n > 0, "coal %d (+%d) / ore %d (+%d) not hauled in 2000 ticks" % [c.stock[R.COAL], c.stock[R.COAL] - coal0, c.stock[R.IRON_ORE], c.stock[R.IRON_ORE] - ore0])
	# A mine's cycle drops its ore beside the mine (Industry.finish_craft), owned by the mine, not into b.out.
	var deps: Array = s.world.deposits_in_rect(c.home.x - 400, c.home.y - 200, 800, 400)
	t.check(not deps.is_empty(), "no deposit near seed %d (test setup)" % SEED)
	if deps.is_empty():
		return
	var dep: Dictionary = deps[0]
	var m: Dictionary = c._new_building("mine", _at(s, -8, -5).x, _at(s, -8, -5).y)
	c._add_building(m)
	m.done = true
	m["dep"] = int(dep.id)
	var ore := int(Defs.DEPOSIT_RES[int(dep.kind)])
	m["ore"] = ore
	var a: Dictionary = c.agents[0]
	c._release(a)
	a.task = {"k": "craft", "s": "go", "b": m.id, "w": true}
	var before := _kind_units(s, ore, int(m.id))
	Industry.finish_craft(c, a)
	t.check(_kind_units(s, ore, int(m.id)) > before, "a mine cycle put nothing on the ground (res %d)" % ore)
	t.check(int(m.out[ore]) == 0, "the mine's output went into b.out, not onto the ground")
	for e in _piles(s):
		if int(e[1][Hauling.OWN]) == int(m.id):
			t.check(Defs.tile_dist(Defs.key_tile(e[0]), c.center(m)) <= 3, "mine ore landed far from the mine")
			t.check(not s.world.blocked.has(e[0]), "mine ore landed under a building")

# --- 4. light things still go into the pack ---------------------------------------------------------

func test_hauling_light_items_to_pack(t) -> void:
	var s = _new_sim()
	_clear(s, -6, -6, 8, 6)
	var h: Vector2i = s.hero_tile()
	var bush := Vector2i(posmod(h.x + 1, Defs.WORLD_W), h.y)
	s.world.set_tile(bush.x, bush.y, T.BUSH)
	s.enqueue(Commands.gather(s.tick, bush.x, bush.y))
	var n := _until(s, 300, func(): return s.hero_gather < 0 and s.tick > 2)
	t.check(n > 0, "the hero never finished the bush")
	t.check(s.pack_count(R.FOOD) == int(Defs.GATHER[T.BUSH][1]), "berries in the pack %d" % s.pack_count(R.FOOD))
	t.check(s.colony.ground.is_empty(), "berries landed on the ground")
	# A light load never slows anyone; a heavy one does.
	t.check(Hauling.carry_pct({"carry": R.FOOD, "amt": 5, "task": {}}) == 100, "berries slow a colonist")
	t.check(Hauling.hero_pct({"food": 40}) == 100, "a pack of berries slows the hero")

# --- 5. the hero: fell, buck, pick up; a trunk left behind is cut and hauled by colonists -------------------

func test_hauling_hero_chain_and_left_trunk(t) -> void:
	var s = _new_sim()
	_clear(s, -8, -6, 8, 6)
	var h: Vector2i = s.hero_tile()
	var tree := Vector2i(posmod(h.x + 2, Defs.WORLD_W), h.y)
	s.world.set_tile(tree.x, tree.y, T.FOREST)
	var tk := Defs.tkey(tree.x, tree.y)
	var yield_n := int(Defs.GATHER[T.FOREST][1])
	s.enqueue(Commands.gather(s.tick, tree.x, tree.y))
	var seen := {"trunk": false, "logs": false}
	var n := _until(s, 600, func():
		var p = s.colony.ground.get_pile(tk)
		if p != null and int(p[Hauling.K]) == Hauling.TRUNK:
			seen.trunk = true
			t.check(int(p[Hauling.DIR]) == 0, "the trunk did not fall away from the hero (dir %d, want 0 = east)" % int(p[Hauling.DIR]))
		if p != null and int(p[Hauling.K]) == R.LOGS:
			seen.logs = true
		return s.hero_gather < 0 and s.tick > 2)
	t.check(n > 0, "the hero's chain never ended")
	t.check(seen.trunk and seen.logs, "the hero's tree went trunk %s -> logs %s" % [seen.trunk, seen.logs])
	t.check(s.pack_count(R.LOGS) == yield_n, "logs in the pack %d, want %d" % [s.pack_count(R.LOGS), yield_n])
	t.check(s.colony.ground.get_pile(tk) == null, "logs left on the ground after the pick-up")
	t.check(s.world.tile(tree.x, tree.y) == T.STUMP, "no stump")
	t.check(n <= Defs.HERO_WORK_TICKS + 2, "the chain took %d ticks: more than one old hand cut (%d)" % [n, Defs.HERO_WORK_TICKS])
	# Let go right after the fall: the trunk stays; an idle colonist cuts it and carries the logs in.
	var tree2 := Vector2i(posmod(h.x - 2, Defs.WORLD_W), h.y)
	s.world.set_tile(tree2.x, tree2.y, T.FOREST)
	var tk2 := Defs.tkey(tree2.x, tree2.y)
	s.enqueue(Commands.gather(s.tick, tree2.x, tree2.y))
	n = _until(s, 300, func(): return s.colony.ground.get_pile(tk2) != null)
	s.enqueue(Commands.gather(s.tick, -1, 0))
	s.step()
	var p2 = s.colony.ground.get_pile(tk2)
	t.check(p2 != null and int(p2[Hauling.K]) == Hauling.TRUNK, "letting go after the fall did not leave a trunk")
	t.check(int(p2[Hauling.DIR]) == 4 if p2 != null else false, "trunk 2 did not fall west, away from the hero")
	var logs0: int = s.colony.stock[R.LOGS]
	n = _until(s, 3000, func(): return s.colony.stock[R.LOGS] >= logs0 + yield_n)
	t.check(n > 0, "the left trunk was not cut and hauled in 3000 ticks (ground %s)" % [_piles(s)])
	t.check(s.colony.ground.get_pile(tk2) == null, "the trunk is still there")
	# A full pack stops gathering (DESIGN "Hero carrying"): the tree stands, "Pack full".
	s.pack_add(R.STONE, s.pack_limit() - s.pack_total())
	var tree3 := Vector2i(-1, -1)
	for off in [Vector2i(0, -2), Vector2i(0, 2), Vector2i(1, -2), Vector2i(-1, 2), Vector2i(2, 2)]:
		var q := Vector2i(posmod(h.x + off.x, Defs.WORLD_W), h.y + off.y)
		if not s.world.blocked.has(Defs.tkey(q.x, q.y)) and s.colony.ground.get_pile(Defs.tkey(q.x, q.y)) == null:
			tree3 = q
			break
	s.world.set_tile(tree3.x, tree3.y, T.FOREST)
	s.hero_x = h.x * Defs.SUB + Defs.SUB / 2
	s.hero_y = h.y * Defs.SUB + Defs.SUB / 2
	s.enqueue(Commands.gather(s.tick, tree3.x, tree3.y))
	_steps(s, Defs.HERO_WORK_TICKS + 2)
	t.check(s.world.tile(tree3.x, tree3.y) == T.FOREST, "the hero felled a tree with a full pack")
	var full_msg := false
	for e in s.events:
		full_msg = full_msg or String(e).begins_with("Pack full")
	t.check(full_msg, "no 'Pack full' message")
	# A trunk lying there can still be cut into logs with a full pack; the logs stay on the ground.
	var tk4: int = s.colony.ground.drop(s.colony, Hauling.TRUNK, 3, tree3 + Vector2i(1, 0))
	var at4 := Defs.key_tile(tk4)
	s.enqueue(Commands.gather(s.tick, at4.x, at4.y))
	_steps(s, Hauling.HERO_BUCK_TICKS + 3)
	var p4 = s.colony.ground.get_pile(tk4)
	t.check(p4 != null and int(p4[Hauling.K]) == R.LOGS and int(p4[Hauling.N]) == 3, "full pack: trunk not cut into logs on the ground (%s)" % [p4])

# --- 6. heavy loads slow the carrier --------------------------------------------------------------------

func _walk_x(laden: bool) -> int:
	var s = _new_sim()
	_clear(s, -8, -8, 14, 8)
	var a: Dictionary = s.colony.agents[0]
	var start := _at(s, -6, 6)
	a.x = start.x * Defs.SUB + Defs.SUB / 2
	a.y = start.y * Defs.SUB + Defs.SUB / 2
	var path: Array = []
	for i in range(14, 0, -1):
		path.append(Defs.tkey(start.x + i, start.y))
	var goal: int = path[0]
	a.task = {"k": "wander", "s": "go", "t": goal, "mv": true}
	a.path = path
	a.carry = R.LOGS if laden else -1
	a.amt = Defs.CARRY_MAX if laden else 0
	var x0: int = a.x
	_steps(s, 60)
	return Defs.wrap_delta_sub(a.x, x0)

func _hero_walk(pack: Dictionary) -> int:
	var s = _new_sim()
	_clear(s, -8, -8, 30, 8)
	var h: Vector2i = s.hero_tile()
	for k in pack:
		s.pack[k] = pack[k]
	var x0: int = s.hero_x
	s.enqueue(Commands.move(s.tick, 1, 0))
	_steps(s, 45)
	return Defs.wrap_delta_sub(s.hero_x, x0)

func test_hauling_heavy_load_slows(t) -> void:
	var free := _walk_x(false)
	var laden := _walk_x(true)
	t.check(free > 0 and laden > 0, "colonists did not walk (free %d, laden %d)" % [free, laden])
	t.check(laden < free, "a colonist with %d logs walked %d, empty %d: not slower" % [Defs.CARRY_MAX, laden, free])
	t.check(Hauling.carry_pct({"carry": R.LOGS, "amt": 5, "task": {}}) < 100, "logs do not slow a colonist")
	t.check(Hauling.carry_pct({"carry": R.LOGS, "amt": 5, "task": {"cart": true}}) > Hauling.carry_pct({"carry": R.LOGS, "amt": 5, "task": {}}),
		"a cart does not take weight off")
	t.check(Hauling.carry_pct({"carry": R.IRON_ORE, "amt": 50, "task": {}}) == 100 - Hauling.COL_SLOW_MAX, "no cap on the slow-down")
	var empty := _hero_walk({})
	var heavy := _hero_walk({"logs": 40})
	var light := _hero_walk({"food": 40})
	t.check(heavy < empty, "the hero with 40 logs walked %d, empty %d: not slower" % [heavy, empty])
	t.check(light == empty, "the hero with 40 berries walked %d, empty %d" % [light, empty])

# --- 7. carts --------------------------------------------------------------------------------------------

func test_hauling_cart_multiplies_carry(t) -> void:
	var s = _new_sim()
	_clear(s, -6, -6, 10, 6)
	var c = s.colony
	var tk: int = c.ground.drop(c, R.LOGS, 15, _at(s, 5, 3))
	var a: Dictionary = c.agents[0]
	c._release(a)
	t.check(c.ground.start_haul(c, a, tk), "no haul job on 15 logs")
	t.check(int(a.task.n) == Defs.CARRY_MAX and not a.task.get("cart", false), "by hand: %d per trip (cart %s)" % [a.task.n, a.task.get("cart", false)])
	c._release(a)
	t.check(c.ground.free_units(tk) == 15 and c.storage_incoming == 0, "releasing the job left promises behind")
	t.check(c.tech.node("carts").size() > 0, "no 'carts' tech node")
	c.tech.unlock("carts")
	t.check(c.ground.start_haul(c, a, tk), "no haul job with carts")
	t.check(int(a.task.n) == Defs.CARRY_MAX * Hauling.CART_PCT / 100 and a.task.get("cart", false), "with carts: %d per trip" % a.task.n)
	var logs0: int = c.stock[R.LOGS]
	var n := _until(s, 1500, func(): return int(a.carry) == R.LOGS and int(a.amt) == 15)
	t.check(n > 0, "the cart hauler never loaded 15 logs (amt %d, task %s)" % [a.amt, a.task])
	n = _until(s, 1500, func(): return c.stock[R.LOGS] >= logs0 + 15)
	t.check(n > 0, "the cart load never reached storage")
	t.check(c.ground.is_empty(), "logs left on the ground after one cart trip")

# --- 8. nearest storage with room; full storage: the piles wait ---------------------------------------------

func test_hauling_nearest_storage(t) -> void:
	var s = _new_sim()
	_clear(s, -6, -8, 24, 8)
	var c = s.colony
	var st := _place_done(s, "storage", [Vector2i(18, 0), Vector2i(18, 2), Vector2i(17, -3)])
	t.check(st != 0, "no storage spot (test setup)")
	if st == 0:
		return
	var tk: int = c.ground.drop(c, R.STONE, 4, _at(s, 21, 4))
	var got := {"dst": null}
	var n := _until(s, 1500, func():
		for a in c.agents:
			if a.task.get("k", "") == "haul" and a.task.get("s", "") == "dst" and int(a.carry) == R.STONE:
				got.dst = c._target_building(a)
				return true
		return false)
	var dst = got.dst
	t.check(n > 0, "nobody picked the stone up")
	t.check(dst != null and int(dst.id) == st, "the stone went to %s, not the storage beside it (%d)" % [dst.kind if dst != null else "nothing", st])
	t.check(c.ground.get_pile(tk) == null, "the pile is still there")

func test_hauling_full_storage_items_wait(t) -> void:
	var s = _new_sim()
	_clear(s, -6, -8, 16, 8)
	var c = s.colony
	c.stock[R.STONE] += c.room_for(R.LOGS)
	t.check(c.room_for(R.LOGS) == 0, "storage not full (test setup): room %d" % c.room_for(R.LOGS))
	c.ground.drop(c, R.LOGS, 6, _at(s, 5, 4))
	c.ground.drop(c, Hauling.TRUNK, 3, _at(s, 6, -4))
	_steps(s, 900)
	t.check(_kind_units(s, R.LOGS) == 6 and _kind_units(s, Hauling.TRUNK) == 3, "piles moved with storage full: %s" % [_piles(s)])
	for a in c.agents:
		t.check(not (a.task.get("k", "") == "haul" and int(a.task.get("from", 0)) == -2), "a colonist took a ground haul with storage full")
	var st := _place_done(s, "storage", [Vector2i(-5, -6), Vector2i(10, 5), Vector2i(-5, 4)])
	t.check(st != 0, "no storage spot (test setup)")
	var n := _until(s, 3000, func(): return c.ground.is_empty())
	t.check(n > 0, "with room again the piles were not hauled: %s" % [_piles(s)])

# --- 9. saves ----------------------------------------------------------------------------------------------

func test_hauling_save_load_mid_haul(t) -> void:
	var r := _grove_sim()
	var s = r[0]
	s.colony.ground.drop(s.colony, R.STONE, 9, _at(s, -3, 5))
	var mid := _until(s, 3000, func():
		for a in s.colony.agents:
			if a.task.get("k", "") == "haul" and int(a.task.get("from", 0)) == -2:
				return s.colony.ground.pile_count() > 0
		return false)
	t.check(mid > 0, "never mid-haul with piles on the ground (test setup)")
	var d = JSON.parse_string(JSON.stringify(s.to_dict()))
	t.check(d.has("ground") and (d.ground as Array).size() == s.colony.ground.pile_count(), "the save holds %s piles, the game %d" % [d.get("ground", []).size(), s.colony.ground.pile_count()])
	var l = Sim.new()
	l.from_dict(d)
	t.check(l.colony.ground.canonical() == s.colony.ground.canonical(), "ground differs after load")
	t.check(l.ground == l.colony.ground, "sim.ground does not point at the loaded colony's ground")
	t.check(l.state_hash() == s.state_hash(), "state hash differs right after load")
	var ran := 0
	for n in [60, 300, 900]:
		while ran < n:
			s.step(); l.step()
			ran += 1
		t.check(l.state_hash() == s.state_hash(), "loaded run diverged %d ticks after load" % n)
	t.check(l.colony.ground.open.hash() == s.colony.ground.open.hash() or l.colony.ground.open.size() == s.colony.ground.open.size(),
		"the haul queue was not rebuilt on load")

func test_hauling_old_save_loads(t) -> void:
	var r := _grove_sim()
	var s = r[0]
	_steps(s, 400)
	var d: Dictionary = JSON.parse_string(SaveSystem.to_json(s, 1))
	d["sim"].erase("ground")
	var l = Sim.new()
	var err := SaveSystem.from_json(JSON.stringify(d), l)
	t.check(err == "", "an old save failed to load: " + err)
	t.check(l.colony.ground != null and l.colony.ground.is_empty(), "an old save loaded with things on the ground")
	t.check(l.tick == s.tick and l.colony.population() == s.colony.population(), "the rest of the save did not load")
	_steps(l, 900)
	t.check(l.to_dict().has("ground"), "a re-save has no ground key")

# --- 10. the x = 0 seam --------------------------------------------------------------------------------------

func test_hauling_across_seam(t) -> void:
	var s = Sim.new()
	s.new_game(SEAM_SEED, Defs.WORLD_W - 3, Sim.seam_row(World.new(SEAM_SEED), 12, 16))
	var c = s.colony
	var h: Vector2i = c.home
	var W := Defs.WORLD_W
	for y in range(h.y - 6, h.y + 7):
		for x in range(-9, 9):
			var px := posmod(x, W)
			if not s.world.blocked.has(Defs.tkey(px, y)):
				s.world.set_tile(px, y, T.GRASS)
	var row := -1
	for dy in [4, -4, 3, -3, 5, -5]:
		var ok := true
		for x in [W - 2, W - 1, 0, 1]:
			if s.world.blocked.has(Defs.tkey(x, h.y + dy)):
				ok = false
		if ok:
			row = h.y + dy
			break
	t.check(row >= 0, "no free row near the seam crate at %s" % h)
	if row < 0:
		return
	# A full pile at x = 0: more dropped there spills across the seam, never off the world.
	c.ground.drop(c, R.LOGS, Hauling.PILE_MAX, Vector2i(0, row))
	c.ground.drop(c, R.LOGS, 5, Vector2i(0, row))
	c.ground.drop(c, R.STONE, 4, Vector2i(W - 1, row))
	c.ground.drop(c, Hauling.TRUNK, 3, Vector2i(W - 2, row), 0, 4)
	var total := Hauling.PILE_MAX + 5 + 4 + 3
	t.check(_real_units(s) == total, "dropped %d, the ground holds %d" % [total, _real_units(s)])
	for e in _piles(s):
		var p := Defs.key_tile(e[0])
		t.check(p.x >= 0 and p.x < W, "a pile off the world at x %d" % p.x)
		t.check(Defs.tile_dist(p, Vector2i(0, row)) <= Hauling.DROP_RINGS, "a spill landed far away at %s" % p)
	var logs0: int = c.stock[R.LOGS]
	var stone0: int = c.stock[R.STONE]
	var n := _until(s, 5000, func(): return c.ground.is_empty())
	t.check(n > 0, "seam piles not hauled in 5000 ticks: %s" % [_piles(s)])
	t.check(c.stock[R.LOGS] - logs0 + _in_hands(s, R.LOGS) == Hauling.PILE_MAX + 5 + 3, "seam logs in storage %d" % (c.stock[R.LOGS] - logs0))
	t.check(c.stock[R.STONE] - stone0 + _in_hands(s, R.STONE) == 4, "seam stone in storage %d" % (c.stock[R.STONE] - stone0))
	# Piles far from the colony are left alone (only the hero can fetch them).
	c.ground.drop(c, R.LOGS, 3, Vector2i(posmod(h.x + 300, W), h.y))
	_steps(s, 300)
	t.check(_kind_units(s, R.LOGS) == 3, "a pile 300 tiles away was hauled or lost")
	for a in c.agents:
		t.check(not (a.task.get("k", "") == "haul" and int(a.task.get("from", 0)) == -2), "a colonist set off for a pile 300 tiles away")

# --- 11. orders: work areas still finish, the yield is carried in ----------------------------------------------

func test_hauling_orders_area_finishes(t) -> void:
	var s = _new_sim()
	_clear(s, -4, -5, 12, 5)
	var block := [Vector2i(4, -1), Vector2i(5, -1), Vector2i(6, -1), Vector2i(4, 0), Vector2i(5, 0), Vector2i(6, 0)]
	var trees := _plant(s, block)
	var ids: Array = []
	for a in s.colony.agents:
		ids.append(int(a.id))
	ids.sort()
	var members: Array = ids.slice(0, 2)
	var a0 := _at(s, 4, -1)
	var b0 := _at(s, 6, 0)
	var logs0: int = s.colony.stock[R.LOGS]
	s.enqueue(Commands.order(s.tick, "area", members, a0.x, a0.y, b0.x, b0.y))
	var n := _until(s, 5000, func(): return s.orders.areas.is_empty())
	t.check(n > 0, "work area not finished in 5000 ticks")
	var stumps := 0
	for p in trees:
		if s.world.tile(p.x, p.y) == T.STUMP:
			stumps += 1
	t.check(stumps == trees.size(), "%d of %d trees cut" % [stumps, trees.size()])
	var want: int = logs0 + trees.size() * int(Defs.GATHER[T.FOREST][1])
	n = _until(s, 2000, func(): return s.colony.stock[R.LOGS] >= want and s.colony.ground.is_empty())
	t.check(n >= 0, "area logs not all in storage: %d of %d, ground %s" % [s.colony.stock[R.LOGS], want, _piles(s)])
	for id in members:
		t.check(String(s.orders.get_order(id).get("k", "")) == "hold", "member %d not holding: %s" % [id, s.orders.get_order(id)])

# --- 12. a building placed over piles moves them aside ---------------------------------------------------------

func test_hauling_building_over_piles_moves_them(t) -> void:
	var s = _new_sim()
	_clear(s, -6, -8, 16, 8)
	var c = s.colony
	c.stock[R.STONE] += c.room_for(R.LOGS)       # storage full: nobody carries them off meanwhile
	var spot := _at(s, 8, 4)
	c.ground.drop(c, R.LOGS, 7, spot)
	c.ground.drop(c, R.STONE, 5, spot + Vector2i(1, 0))
	t.check(s.placement_error("storage", spot.x, spot.y) == "", "storage can't go over the piles: %s" % s.placement_error("storage", spot.x, spot.y))
	c.place("storage", spot.x, spot.y)
	t.check(_kind_units(s, R.LOGS) == 7 and _kind_units(s, R.STONE) == 5, "piles lost under a building: %s" % [_piles(s)])
	for e in _piles(s):
		t.check(not s.world.blocked.has(e[0]), "a pile is still under the building")
