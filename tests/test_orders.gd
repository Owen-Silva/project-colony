extends RefCounted
## Orders lane tests (lane orders, 2026-12-05): sim/orders.gd (the "order" command: target / area / stop,
## hold, job change, save key, hash, world wrap) and the view input in game/selection_layer.gd (select,
## box, right-click order, Esc = Stop). Terrain is set up by hand (grass + planted FOREST next to the
## crate) so every run is the same. Each test was proven to FAIL once against a sabotaged copy of the
## feature it guards (see the lane report).

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const World = preload("res://sim/world.gd")
const Commands = preload("res://sim/commands.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const Orders = preload("res://sim/orders.gd")
const T = Defs.Terrain
const R = Defs.Res

const SEED := 4242
const SEAM_SEED := 77
const SCENE_SEED := 4242
## The 3 x 3 block of trees a work area covers (offsets from the crate).
const BLOCK := [Vector2i(4, -1), Vector2i(5, -1), Vector2i(6, -1), Vector2i(4, 0), Vector2i(5, 0), Vector2i(6, 0),
	Vector2i(4, 1), Vector2i(5, 1), Vector2i(6, 1)]

# --- helpers ---------------------------------------------------------------------------------------

func _new_sim(seed: int = SEED):
	var s = Sim.new()
	s.new_game(seed)
	return s

## The tile at crate + (dx, dy), x wrapped.
static func _at(s, dx: int, dy: int) -> Vector2i:
	var h: Vector2i = s.colony.home
	return Vector2i(posmod(h.x + dx, Defs.WORLD_W), h.y + dy)

## Open ground: grass from crate + (dx0, dy0) to crate + (dx1, dy1); building tiles are left alone.
static func _clear(s, dx0: int, dy0: int, dx1: int, dy1: int) -> void:
	for dy in range(dy0, dy1 + 1):
		for dx in range(dx0, dx1 + 1):
			var p := _at(s, dx, dy)
			if not s.world.blocked.has(Defs.tkey(p.x, p.y)):
				s.world.set_tile(p.x, p.y, T.GRASS)

## Trees at crate + each offset (skipping building tiles). Returns the planted tiles.
static func _plant(s, offs: Array) -> Array:
	var out: Array = []
	for off in offs:
		var p := _at(s, off.x, off.y)
		if not s.world.blocked.has(Defs.tkey(p.x, p.y)):
			s.world.set_tile(p.x, p.y, T.FOREST)
			out.append(p)
	return out

static func _ids(s) -> Array:
	var out: Array = []
	for a in s.colony.agents:
		out.append(int(a.id))
	out.sort()
	return out

static func _steps(s, n: int) -> void:
	for i in n:
		s.step()

## Steps until f() is true; returns the ticks it took, or -1 after max_ticks.
static func _until(s, max_ticks: int, f: Callable) -> int:
	for i in max_ticks:
		s.step()
		if f.call():
			return i + 1
	return -1

static func _tile_of(a: Dictionary) -> Vector2i:
	return Vector2i(int(a.x) / Defs.SUB, int(a.y) / Defs.SUB)

static func _stumps(s, tiles: Array) -> int:
	var n := 0
	for p in tiles:
		if s.world.tile(p.x, p.y) == T.STUMP:
			n += 1
	return n

## Nobody in `ids` carries, has a task or walks a path (dropped off and standing).
static func _settled(s, ids: Array) -> bool:
	for id in ids:
		var a = s.colony.agent(id)
		if a.carry >= 0 or not a.task.is_empty() or not a.path.is_empty():
			return false
	return true

static func _positions(s, ids: Array) -> Array:
	var out: Array = []
	for id in ids:
		var a = s.colony.agent(id)
		out.append(Vector2i(int(a.x), int(a.y)))
	return out

static func _has_event(s, text: String) -> bool:
	for e in s.events:
		if String(e).findn(text) >= 0:
			return true
	return false

## Places a finished building of `kind` at the first free offset (from the crate) in `offs`; 0 if none.
static func _place_done(s, kind: String, offs: Array) -> int:
	for off in offs:
		var p := _at(s, off.x, off.y)
		if s.placement_error(kind, p.x, p.y) == "":
			var id: int = s.colony.place(kind, p.x, p.y)
			s.colony.debug_complete(id)
			return id
	return 0

## A sim with open ground round the crate, the 3 x 3 BLOCK planted, and a work area over it for the
## first three colonists (applies on the next step). Returns [sim, trees, members].
func _area_sim() -> Array:
	var s = _new_sim()
	_clear(s, -4, -5, 9, 5)
	var trees := _plant(s, BLOCK)
	var ids := _ids(s)
	var members: Array = [ids[0], ids[1], ids[2]]
	var a := _at(s, 4, -1)
	var b := _at(s, 6, 1)
	s.enqueue(Commands.order(s.tick, "area", members, a.x, a.y, b.x, b.y))
	return [s, trees, members]

# --- 1. determinism --------------------------------------------------------------------------------

func _det_run(with_orders: bool):
	var s = _new_sim()
	_clear(s, -4, -5, 9, 5)
	_plant(s, BLOCK)
	var lone: Vector2i = _plant(s, [Vector2i(-3, 4)])[0]
	var ids := _ids(s)
	if with_orders:
		var a := _at(s, 4, -1)
		var b := _at(s, 6, 1)
		var w := _at(s, 0, -4)
		s.enqueue(Commands.order(0, "area", [ids[0], ids[1], ids[2]], a.x, a.y, b.x, b.y))
		s.enqueue(Commands.order(1, "target", [ids[3]], lone.x, lone.y))
		s.enqueue(Commands.order(120, "target", [ids[4]], w.x, w.y))
		s.enqueue(Commands.order(300, "stop", [ids[1]]))
	return s

func test_orders_deterministic(t) -> void:
	var a = _det_run(true)
	var b = _det_run(true)
	var c = _det_run(false)
	for n in [150, 450, 900]:
		while a.tick < n:
			a.step(); b.step(); c.step()
		t.check(a.state_hash() == b.state_hash(), "same orders, different state at tick %d" % n)
	t.check(not a.orders.is_empty(), "the order stream left no orders at all")
	t.check(a.state_hash() != c.state_hash(), "orders did not change the state (or are not hashed)")
	var cut := _stumps(a, [_at(a, 4, -1), _at(a, 5, -1), _at(a, 6, -1), _at(a, 4, 0), _at(a, 5, 0), _at(a, 6, 0), _at(a, 4, 1), _at(a, 5, 1), _at(a, 6, 1), _at(a, -3, 4)])
	t.check(cut >= 4, "the ordered run cut only %d trees in 900 ticks" % cut)

# --- 2. chop a tree --------------------------------------------------------------------------------

func test_orders_chop_tree_to_storage_then_hold(t) -> void:
	var s = _new_sim()
	_clear(s, -4, -5, 9, 5)
	var tree: Vector2i = _plant(s, [Vector2i(5, 0)])[0]
	var id: int = _ids(s)[0]
	var logs0: int = s.colony.stock[R.LOGS]
	var yield_n: int = Defs.GATHER[T.FOREST][1]
	s.enqueue(Commands.order(s.tick, "target", [id], tree.x, tree.y))
	s.step()
	var o: Dictionary = s.orders.get_order(id)
	t.check(String(o.get("k", "")) == "gather" and int(o.get("t", -1)) == Defs.tkey(tree.x, tree.y), "a target on a tree is not a gather order: %s" % [o])
	var n := _until(s, 1500, func(): return s.world.tile(tree.x, tree.y) == T.STUMP and _settled(s, [id]) \
			and String(s.orders.get_order(id).get("k", "")) == "hold")
	t.check(n > 0, "tree not felled + dropped off + holding in 1500 ticks (tile %d, order %s, task %s)" % [s.world.tile(tree.x, tree.y), s.orders.get_order(id), s.colony.agent(id).task])
	t.check(s.world.tile(tree.x, tree.y) == T.STUMP, "the ordered tree is not a stump")
	t.check(s.colony.stock[R.LOGS] == logs0 + yield_n, "logs in storage %d, want %d + %d" % [s.colony.stock[R.LOGS], logs0, yield_n])
	var at := _positions(s, [id])
	_steps(s, 150)
	var a = s.colony.agent(id)
	t.check(String(s.orders.get_order(id).get("k", "")) == "hold", "the chopper does not hold afterwards: %s" % [s.orders.get_order(id)])
	t.check(a.task.is_empty() and _positions(s, [id]) == at, "the chopper did not stand still (task %s)" % [a.task])

# --- 3. work area ----------------------------------------------------------------------------------

func test_orders_work_area_clears_then_everyone_holds(t) -> void:
	var r := _area_sim()
	var s = r[0]
	var trees: Array = r[1]
	var members: Array = r[2]
	var logs0: int = s.colony.stock[R.LOGS]
	s.step()
	t.check(s.orders.areas.size() == 1, "the area command made %d areas" % s.orders.areas.size())
	if s.orders.areas.size() == 1:
		var ar: Dictionary = s.orders.areas.values()[0]
		t.check(ar.left.size() == trees.size() and ar.members == members, "area list %d tiles, members %s" % [ar.left.size(), ar.members])
	var n := _until(s, 4000, func(): return s.orders.areas.is_empty())
	t.check(n > 0, "work area not finished in 4000 ticks (%d of %d cut)" % [_stumps(s, trees), trees.size()])
	t.check(_stumps(s, trees) == trees.size(), "%d of %d trees cut" % [_stumps(s, trees), trees.size()])
	t.check(_has_event(s, "Work area cleared"), "no 'Work area cleared' event")
	t.check(_until(s, 800, func(): return _settled(s, members)) >= 0, "members never settled after the area")
	t.check(s.colony.stock[R.LOGS] == logs0 + trees.size() * int(Defs.GATHER[T.FOREST][1]), "logs %d, want %d + %d" % [s.colony.stock[R.LOGS], logs0, trees.size() * 3])
	for id in members:
		t.check(String(s.orders.get_order(id).get("k", "")) == "hold", "member %d not holding: %s" % [id, s.orders.get_order(id)])
	var at := _positions(s, members)
	_steps(s, 300)
	t.check(_positions(s, members) == at and _settled(s, members), "holding members moved or took work")
	t.check(s.orders.areas.is_empty(), "an area came back")

# --- 4. walk ---------------------------------------------------------------------------------------

func test_orders_walk_arrives_and_holds(t) -> void:
	var s = _new_sim()
	_clear(s, -4, -5, 9, 5)
	var ids := _ids(s)
	var who: Array = [ids[3], ids[4]]
	var dest := _at(s, 7, -4)
	s.enqueue(Commands.order(s.tick, "target", who, dest.x, dest.y))
	s.step()
	for id in who:
		t.check(String(s.orders.get_order(id).get("k", "")) == "walk", "%d: target on grass is not a walk: %s" % [id, s.orders.get_order(id)])
	var n := _until(s, 1500, func():
		for id in who:
			if String(s.orders.get_order(id).get("k", "")) != "hold":
				return false
		return _settled(s, who))
	t.check(n > 0, "walkers did not arrive + hold in 1500 ticks: %s / %s" % [s.orders.get_order(who[0]), s.orders.get_order(who[1])])
	var spots := {}
	for id in who:
		var a = s.colony.agent(id)
		var p := _tile_of(a)
		var o: Dictionary = s.orders.get_order(id)
		t.check(int(o.get("spot", -1)) == Defs.tkey(p.x, p.y), "%d holds away from its spot" % id)
		t.check(Defs.tile_dist(p, dest) <= 1, "%d stopped at %s, target %s" % [id, p, dest])
		spots[Defs.tkey(p.x, p.y)] = true
	t.check(spots.size() == 2, "both walkers on one spot")
	t.check(_tile_of(s.colony.agent(who[0])) == dest, "the first walker is not on the target tile")
	var at := _positions(s, who)
	_steps(s, 200)
	t.check(_positions(s, who) == at and _settled(s, who), "walkers did not hold still")

# --- 5. Stop: back to the building job --------------------------------------------------------------

func test_orders_stop_returns_to_building_job(t) -> void:
	var s = _new_sim()
	_clear(s, -10, -6, 9, 6)
	var wid := _place_done(s, "woodcutter", [Vector2i(-7, -3), Vector2i(-7, 1), Vector2i(-8, -1), Vector2i(-6, -5), Vector2i(-6, 3)])
	t.check(wid != 0, "no woodcutter spot")
	if wid == 0:
		return
	var wb = s.colony.building(wid)
	var wc := Vector2i(int(wb.x), int(wb.y))
	for off in [Vector2i(-2, 0), Vector2i(-2, 1), Vector2i(0, 3), Vector2i(1, 3)]:
		var p := Vector2i(posmod(wc.x + off.x, Defs.WORLD_W), wc.y + off.y)
		if not s.world.blocked.has(Defs.tkey(p.x, p.y)):
			s.world.set_tile(p.x, p.y, T.FOREST)
	var trees := _plant(s, BLOCK)
	s.colony.set_workers(wid, 2)
	var workers: Array = []
	for a in s.colony.agents:
		if int(a.b) == wid:
			workers.append(int(a.id))
	t.check(workers.size() == 2 and int(wb.workers) == 2, "staffing failed: %s" % [workers])
	_steps(s, 30)
	var a0 := _at(s, 4, -1)
	var a1 := _at(s, 6, 1)
	s.enqueue(Commands.order(s.tick, "area", workers, a0.x, a0.y, a1.x, a1.y))
	var job_while_ordered := false
	var slot_kept := true
	for i in 200:
		s.step()
		if int(wb.workers) != 2:
			slot_kept = false
		for id in workers:
			var a = s.colony.agent(id)
			if int(a.b) != wid:
				slot_kept = false
			if String(a.task.get("k", "")) == "gather" and int(a.task.get("b", 0)) == wid:
				job_while_ordered = true
	t.check(slot_kept and int(wb.workers) == 2, "the job slots changed while ordered (workers %d)" % wb.workers)
	t.check(not job_while_ordered, "an ordered worker still did woodcutter work")
	for id in workers:
		t.check(String(s.orders.get_order(id).get("k", "")) == "area", "worker %d is not on the area: %s" % [id, s.orders.get_order(id)])
	t.check(_stumps(s, trees) < trees.size(), "the area finished before Stop (test setup)")
	s.enqueue(Commands.order(s.tick, "stop", workers))
	var back := {}
	var slot_ok := true
	for i in 900:
		s.step()
		if int(wb.workers) != 2:
			slot_ok = false
		for id in workers:
			var a = s.colony.agent(id)
			if String(a.task.get("k", "")) == "gather" and int(a.task.get("b", 0)) == wid:
				back[id] = true
		if back.size() == workers.size():
			break
	t.check(slot_ok and int(wb.workers) == 2, "b.workers changed around Stop: %d" % wb.workers)
	t.check(back.size() == workers.size(), "after Stop only %d of 2 went back to the woodcutter" % back.size())
	for id in workers:
		t.check(not s.orders.has(id), "worker %d still has an order after Stop" % id)
	t.check(s.orders.areas.is_empty(), "the area outlived all its members")

# --- 6. save / load mid-area -----------------------------------------------------------------------

func test_orders_save_load_mid_area(t) -> void:
	var r := _area_sim()
	var s = r[0]
	var trees: Array = r[1]
	_steps(s, 250)
	t.check(not s.orders.areas.is_empty() and _stumps(s, trees) < trees.size(), "not mid-area at tick 250 (test setup)")
	var d = JSON.parse_string(JSON.stringify(s.to_dict()))
	var l = Sim.new()
	l.from_dict(d)
	t.check(l.orders.canonical() == s.orders.canonical(), "orders differ after load")
	t.check(l.colony.orders == l.orders, "the loaded colony does not see the loaded orders")
	t.check(l.state_hash() == s.state_hash(), "state hash differs right after load")
	var ran := 0
	for n in [100, 300]:
		while ran < n:
			s.step(); l.step()
			ran += 1
		t.check(l.state_hash() == s.state_hash(), "loaded run diverged %d ticks after load" % n)
	var done := _until(l, 4000, func(): return l.orders.areas.is_empty())
	t.check(done > 0, "the loaded game never finished the area (%d of %d cut)" % [_stumps(l, trees), trees.size()])
	t.check(_stumps(l, trees) == trees.size(), "loaded game cut %d of %d" % [_stumps(l, trees), trees.size()])

# --- 7. old save without the key -------------------------------------------------------------------

func test_orders_old_save_without_key_loads(t) -> void:
	var r := _area_sim()
	var s = r[0]
	var members: Array = r[2]
	_steps(s, 200)
	var d: Dictionary = JSON.parse_string(SaveSystem.to_json(s, 1))
	d["sim"].erase("orders")
	var l = Sim.new()
	var err := SaveSystem.from_json(JSON.stringify(d), l)
	t.check(err == "", "an old save failed to load: " + err)
	t.check(l.orders != null and l.orders.is_empty(), "an old save loaded with orders")
	t.check(l.colony.orders == l.orders, "the colony is not hooked to the (empty) orders")
	t.check(l.tick == s.tick and l.day_time == s.day_time and l.colony.population() == s.colony.population(), "the rest of the save did not load")
	_steps(l, 600)
	t.check(l.orders.is_empty(), "orders appeared from nowhere")
	for id in members:
		t.check(l.colony.agent(id) != null, "colonist %d gone after loading an old save" % id)
	t.check(l.to_dict().has("orders"), "a re-save has no orders key")

# --- 8. work area across the world seam -------------------------------------------------------------

func test_orders_area_across_seam(t) -> void:
	var s = Sim.new()
	s.new_game(SEAM_SEED, Defs.WORLD_W - 3, Sim.seam_row(World.new(SEAM_SEED), 12, 16))
	var h: Vector2i = s.colony.home
	var W := Defs.WORLD_W
	var xs: Array = [W - 3, W - 2, W - 1, 0, 1, 2]
	# Open ground across the seam round the crate, then one row of trees from x = W-3 to x = 2.
	for y in range(h.y - 6, h.y + 7):
		for x in range(-9, 9):
			var px := posmod(x, W)
			if not s.world.blocked.has(Defs.tkey(px, y)):
				s.world.set_tile(px, y, T.GRASS)
	var row := -1
	for dy in [3, -3, 4, -4, 2, -2, 5, -5]:
		var ok := true
		for x in xs:
			if s.world.blocked.has(Defs.tkey(x, h.y + dy)):
				ok = false
		if ok:
			row = h.y + dy
			break
	t.check(row >= 0, "no free row near the seam crate at %s" % h)
	if row < 0:
		return
	var trees: Array = []
	for x in xs:
		s.world.set_tile(x, row, T.FOREST)
		trees.append(Vector2i(x, row))
	var members: Array = _ids(s).slice(0, 3)
	s.enqueue(Commands.order(s.tick, "area", members, W - 3, row, 2, row))
	s.step()
	t.check(s.orders.areas.size() == 1, "no area made across the seam")
	if s.orders.areas.size() == 1:
		var ar: Dictionary = s.orders.areas.values()[0]
		t.check(int(ar.w) == 6 and int(ar.x) == W - 3 and ar.left.size() == 6, "seam area x %d w %d with %d tiles" % [ar.x, ar.w, ar.left.size()])
	var n := _until(s, 4000, func(): return s.orders.areas.is_empty())
	t.check(n > 0, "seam area not finished in 4000 ticks (%d of 6 cut)" % _stumps(s, trees))
	t.check(_stumps(s, trees.slice(0, 3)) == 3 and _stumps(s, trees.slice(3, 6)) == 3, "west side %d / east side %d of 3 cut" % [_stumps(s, trees.slice(0, 3)), _stumps(s, trees.slice(3, 6))])
	_until(s, 800, func(): return _settled(s, members))
	for id in members:
		t.check(String(s.orders.get_order(id).get("k", "")) == "hold", "seam member %d not holding: %s" % [id, s.orders.get_order(id)])

# --- 10. target on a building: job change / full ----------------------------------------------------

func test_orders_building_target_job_change_or_walk(t) -> void:
	var s = _new_sim()
	_clear(s, -10, -6, 10, 6)
	var w1 := _place_done(s, "woodcutter", [Vector2i(-7, -3), Vector2i(-7, 1), Vector2i(-8, -1)])
	var w2 := _place_done(s, "woodcutter", [Vector2i(6, -3), Vector2i(6, 1), Vector2i(7, -1)])
	t.check(w1 != 0 and w2 != 0, "no woodcutter spots")
	if w1 == 0 or w2 == 0:
		return
	var b1 = s.colony.building(w1)
	var b2 = s.colony.building(w2)
	s.colony.set_workers(w1, 1)
	var worker := 0
	for a in s.colony.agents:
		if int(a.b) == w1:
			worker = int(a.id)
	_steps(s, 20)
	# A free slot: a real job change.
	s.enqueue(Commands.order(s.tick, "target", [worker], int(b2.x), int(b2.y)))
	s.step()
	t.check(int(s.colony.agent(worker).b) == w2, "the worker did not move to the new building (b %d)" % s.colony.agent(worker).b)
	t.check(int(b1.workers) == 0 and int(b2.workers) == 1, "job change counts: old %d (want 0), new %d (want 1)" % [b1.workers, b2.workers])
	t.check(not s.orders.has(worker), "a job change left an order: %s" % [s.orders.get_order(worker)])
	# Full: walk next to it, with an event; nobody's job changes.
	s.colony.set_workers(w2, int(Defs.bdef("woodcutter").cap))
	var idle := 0
	for a in s.colony.agents:
		if int(a.b) == 0:
			idle = int(a.id)
			break
	t.check(idle != 0, "no idle colonist left (test setup)")
	var full_n: int = b2.workers
	s.events.clear()
	s.enqueue(Commands.order(s.tick, "target", [idle], int(b2.x), int(b2.y)))
	s.step()
	var o: Dictionary = s.orders.get_order(idle)
	t.check(String(o.get("k", "")) == "walk", "full building: order is %s, want walk" % [o])
	t.check(int(s.colony.agent(idle).b) == 0 and int(b2.workers) == full_n, "a full building still hired (workers %d)" % b2.workers)
	t.check(_has_event(s, "No free job"), "no 'No free job' event: %s" % [s.events])
	var n := _until(s, 1500, func(): return String(s.orders.get_order(idle).get("k", "")) == "hold" and _settled(s, [idle]))
	t.check(n > 0, "the walker never arrived at the full building")
	var p := _tile_of(s.colony.agent(idle))
	t.check(s.colony._ring_goals(b2).has(Defs.tkey(p.x, p.y)), "the walker stopped at %s, not next to the building" % p)

# --- 11. unreachable targets are dropped -------------------------------------------------------------

func test_orders_unreachable_tree_is_dropped(t) -> void:
	var s = _new_sim()
	_clear(s, -4, -6, 9, 5)
	var island := _at(s, 8, -5)                  # a tree ringed by water: nobody can reach it
	for dy in range(-1, 2):
		for dx in range(-1, 2):
			var p := Vector2i(posmod(island.x + dx, Defs.WORLD_W), island.y + dy)
			for a in s.colony.agents:
				if _tile_of(a) == p:
					t.check(false, "a colonist stands where the island goes (test setup)")
			s.world.set_tile(p.x, p.y, T.FOREST if dx == 0 and dy == 0 else T.WATER)
	var trees := _plant(s, [Vector2i(3, -5), Vector2i(4, -5)])
	var ids := _ids(s)
	var members: Array = [ids[0], ids[1]]
	var a0 := _at(s, 3, -5)
	s.enqueue(Commands.order(s.tick, "area", members, a0.x, a0.y, island.x, island.y))
	s.enqueue(Commands.order(s.tick, "target", [ids[2]], island.x, island.y))
	s.step()
	t.check(s.orders.areas.size() == 1 and s.orders.areas.values()[0].left.size() == 3, "the area did not list 3 trees")
	var n := _until(s, 3000, func(): return s.orders.areas.is_empty() \
			and String(s.orders.get_order(ids[2]).get("k", "")) == "hold")
	t.check(n > 0, "an unreachable tree kept the orders going (areas %d, target order %s)" % [s.orders.areas.size(), s.orders.get_order(ids[2])])
	t.check(_stumps(s, trees) == 2 and s.world.tile(island.x, island.y) == T.FOREST, "cut %d of the 2 reachable trees (island %d)" % [_stumps(s, trees), s.world.tile(island.x, island.y)])
	t.check(_has_event(s, "Can't reach that"), "no 'Can't reach that' event: %s" % [s.events])
	var who: Array = members + [ids[2]]
	_until(s, 800, func(): return _settled(s, who))
	for id in who:
		t.check(String(s.orders.get_order(id).get("k", "")) == "hold", "%d not holding: %s" % [id, s.orders.get_order(id)])

## One failed path to a tile of a walled-off patch drops that whole patch (one search, one event), and the
## reachable patch of the same area is still cleared. One member, so the failed searches are counted exactly.
func test_orders_area_unreachable_patch_dropped_in_one_search(t) -> void:
	var s = _new_sim()
	_clear(s, -4, -6, 11, 6)
	var near := _plant(s, [Vector2i(3, 2), Vector2i(4, 2), Vector2i(3, 3), Vector2i(4, 3)])
	var walled: Array = []
	for dy in range(1, 5):                           # water ring x 7..10, y 1..4 round a 2 x 2 patch
		for dx in range(7, 11):
			var p := _at(s, dx, dy)
			for a in s.colony.agents:
				if _tile_of(a) == p:
					t.check(false, "a colonist stands where the walled patch goes (test setup)")
			var inner := dx >= 8 and dx <= 9 and dy >= 2 and dy <= 3
			s.world.set_tile(p.x, p.y, T.FOREST if inner else T.WATER)
			if inner:
				walled.append(p)
	var id: int = _ids(s)[0]
	var c0 := _at(s, 3, 1)
	var c1 := _at(s, 10, 4)
	s.enqueue(Commands.order(s.tick, "area", [id], c0.x, c0.y, c1.x, c1.y))
	s.step()
	t.check(s.orders.areas.size() == 1 and s.orders.areas.values()[0].left.size() == 8, "the area did not list the 8 trees")
	var n := _until(s, 4000, func(): return s.orders.areas.is_empty())
	t.check(n > 0, "the area never finished (%d of 4 reachable cut)" % _stumps(s, near))
	t.check(_stumps(s, near) == 4, "reachable patch: %d of 4 cut" % _stumps(s, near))
	t.check(_stumps(s, walled) == 0, "the walled patch was cut?")
	var drops := 0
	for e in s.events:
		if String(e).findn("can't be reached") >= 0:
			drops += 1
	t.check(drops == 1, "%d 'can't be reached' drops for one walled patch (want 1: one failed search)" % drops)
	t.check(_has_event(s, "Work area cleared"), "no 'Work area cleared' event")

# --- 12. target on a construction site: supply it, build it -----------------------------------------

func test_orders_build_site_supplied_and_built(t) -> void:
	var s = _new_sim()
	_clear(s, -4, -5, 9, 5)
	var site := 0
	for off in [Vector2i(5, 2), Vector2i(6, -3), Vector2i(-3, 3), Vector2i(7, 0)]:
		var p := _at(s, off.x, off.y)
		if site == 0 and s.placement_error("campfire", p.x, p.y) == "":
			site = s.colony.place("campfire", p.x, p.y)
	t.check(site != 0, "no campfire site spot (test setup)")
	if site == 0:
		return
	var b = s.colony.building(site)
	var cost: Array = Defs.bdef("campfire").cost
	var logs0: int = s.colony.stock[R.LOGS]
	var stone0: int = s.colony.stock[R.STONE]
	var ids := _ids(s)                           # everyone: no idle colonist would build it otherwise
	s.enqueue(Commands.order(s.tick, "target", ids, int(b.x), int(b.y)))
	s.step()
	for id in ids:
		t.check(String(s.orders.get_order(id).get("k", "")) == "build", "%d: a target on a site is not a build order: %s" % [id, s.orders.get_order(id)])
	var n := _until(s, 3000, func(): return b.done)
	t.check(n > 0, "the ordered builders never finished the site (progress %s, delivered %s)" % [b.progress, b.delivered])
	t.check(s.colony.stock[R.LOGS] == logs0 - int(cost[R.LOGS]) and s.colony.stock[R.STONE] == stone0 - int(cost[R.STONE]), "stock logs %d stone %d after building" % [s.colony.stock[R.LOGS], s.colony.stock[R.STONE]])
	var all_hold := func():
		for id in ids:
			if String(s.orders.get_order(id).get("k", "")) != "hold":
				return false
		return _settled(s, ids)
	t.check(_until(s, 600, all_hold) > 0, "builders not all holding after the site was done")
	for id in ids:
		t.check(String(s.orders.get_order(id).get("k", "")) == "hold", "builder %d not holding: %s" % [id, s.orders.get_order(id)])

# --- 13. (orders2) an unreachable work area never costs one big path search in a tick ---------------------

## Only a walled-off patch in the area: the ordered colonist's search for it fails, but no single tick may run
## a full failed A* (6000 expansions, ~64 ms on the laptop). The search is sliced (Orders.PROBE_EXPAND per tick);
## the result is the same: the patch is dropped with one event and the area ends. Everyone else is parked so no
## colonist search hides a full failed one (Pathfind.last_expanded is reset before every step).
func test_orders_unreachable_area_search_is_sliced(t) -> void:
	var s = _new_sim()
	_clear(s, -4, -6, 11, 6)
	var walled: Array = []
	for dy in range(1, 5):                           # water ring x 7..10, y 1..4 round a 2 x 2 patch
		for dx in range(7, 11):
			var p := _at(s, dx, dy)
			var inner := dx >= 8 and dx <= 9 and dy >= 2 and dy <= 3
			s.world.set_tile(p.x, p.y, T.FOREST if inner else T.WATER)
			if inner:
				walled.append(p)
	var ids := _ids(s)
	var id: int = ids[0]
	for a in s.colony.agents:
		if int(a.id) != id:
			a.wait = 100000                          # parked: no searches of their own
	var c0 := _at(s, 8, 2)
	var c1 := _at(s, 9, 3)
	s.enqueue(Commands.order(s.tick, "area", [id], c0.x, c0.y, c1.x, c1.y))
	var Pathfind = load("res://sim/pathfind.gd")
	var worst := 0
	var worst_probe := 0
	var l = null                                     # a copy saved + loaded mid-search (replays the search on load)
	for i in 400:
		Pathfind.last_expanded = 0
		s.step()
		worst = maxi(worst, int(Pathfind.last_expanded))
		if "probe_spent" in s.orders:
			worst_probe = maxi(worst_probe, int(s.orders.probe_spent))
		if l != null:
			l.step()
		elif i == 5 and s.orders.get_order(id).has("pr"):
			l = Sim.new()
			l.from_dict(JSON.parse_string(JSON.stringify(s.to_dict())))
		if s.orders.areas.is_empty() and i > 0:
			break
	t.check(l != null, "no search running 5 ticks in (sliced search not saved in the order)")
	if l != null:
		t.check(l.state_hash() == s.state_hash(), "a game saved mid-search diverged after load")
	# Pathfind.last_expanded also sees the sim's own bounded checks (simfix2: the grazer-spot reach check fails at
	# GRAZER_REACH_EXPAND + 1 = 1001), so the bar is "no FULL failed search" (MAX_EXPAND + 1 = 6001 before slicing).
	t.check(worst <= Pathfind.MAX_EXPAND, "one tick ran a full failed path search (%d expansions) for the unreachable area (want sliced)" % worst)
	t.check("probe_spent" in s.orders and worst_probe <= int(s.orders.PROBE_EXPAND), "the sliced search spent %d expansions in one tick" % worst_probe)
	t.check(s.orders.areas.is_empty(), "the unreachable area never ended")
	t.check(_has_event(s, "can't be reached"), "no 'can't be reached' event: %s" % [s.events])
	t.check(_stumps(s, walled) == 0, "the walled patch was cut?")
	t.check(String(s.orders.get_order(id).get("k", "")) == "hold", "the member is not holding: %s" % [s.orders.get_order(id)])

# --- 14. (orders2) several people on one tree spread to the trees next to it ------------------------------

func test_orders_several_on_one_tree_take_nearby_trees(t) -> void:
	var s = _new_sim()
	_clear(s, -4, -5, 9, 5)
	var trees := _plant(s, [Vector2i(5, 0), Vector2i(6, -2), Vector2i(7, 1), Vector2i(4, 3)])
	var far: Vector2i = _plant(s, [Vector2i(-4, -5)])[0]       # outside the small radius: never taken
	var ids := _ids(s)
	var who: Array = [ids[0], ids[1], ids[2]]
	var logs0: int = s.colony.stock[R.LOGS]
	s.enqueue(Commands.order(s.tick, "target", who, trees[0].x, trees[0].y))
	var n := _until(s, 3000, func():
		for id in who:
			if String(s.orders.get_order(id).get("k", "")) != "hold":
				return false
		return _settled(s, who))
	t.check(n > 0, "the three choppers did not all finish + hold in 3000 ticks: %s" % [who.map(func(id): return s.orders.get_order(id))])
	t.check(s.world.tile(trees[0].x, trees[0].y) == T.STUMP, "the ordered tree was not cut")
	t.check(_stumps(s, trees) == 3, "%d trees cut for 3 people on one tree (want 3: the extras take the nearest others)" % _stumps(s, trees))
	t.check(s.world.tile(far.x, far.y) == T.FOREST, "a tree outside the radius was taken")
	t.check(s.colony.stock[R.LOGS] == logs0 + 3 * int(Defs.GATHER[T.FOREST][1]), "logs %d, want %d + 3 trees" % [s.colony.stock[R.LOGS], logs0])
	# Nothing else of that kind near: the extra one waits by it as before (then holds when it is gone).
	var s2 = _new_sim()
	_clear(s2, -4, -5, 9, 5)
	var lone: Vector2i = _plant(s2, [Vector2i(5, 0)])[0]
	var two: Array = _ids(s2).slice(0, 2)
	s2.enqueue(Commands.order(s2.tick, "target", two, lone.x, lone.y))
	var m := _until(s2, 2000, func():
		return String(s2.orders.get_order(two[0]).get("k", "")) == "hold" and String(s2.orders.get_order(two[1]).get("k", "")) == "hold" and _settled(s2, two))
	t.check(m > 0 and s2.world.tile(lone.x, lone.y) == T.STUMP, "two on a lone tree: not cut + both holding")

# --- 15. (orders2) a finished work area says so (panel line + per-person flag) -----------------------------

func test_orders_area_cleared_is_shown(t) -> void:
	var SelectionPanel = load("res://ui/selection_panel.gd")
	var r := _area_sim()
	var s = r[0]
	var members: Array = r[2]
	t.check(_until(s, 4000, func(): return s.orders.areas.is_empty()) > 0, "work area not finished in 4000 ticks")
	_until(s, 800, func(): return _settled(s, members))
	for id in members:
		var a = s.colony.agent(id)
		t.check(String(s.orders.get_order(id).get("done", "")) == "area", "%d: the hold does not record the cleared area: %s" % [id, s.orders.get_order(id)])
		t.check(SelectionPanel.activity(s, a) == "Area cleared", "%d: panel activity '%s', want 'Area cleared'" % [id, SelectionPanel.activity(s, a)])
	var has_line: bool = SelectionPanel.get_script_method_list().any(func(m): return String(m.name) == "line")
	t.check(has_line and SelectionPanel.line("Area cleared", 3) == "Area cleared: 3 idle","the panel line for a cleared area is not 'Area cleared: 3 idle'")
	# A plain walk that arrives is still the ordinary idle.
	var w: int = _ids(s)[4]
	var dest := _at(s, 0, -4)
	s.enqueue(Commands.order(s.tick, "target", [w], dest.x, dest.y))
	_until(s, 1500, func(): return String(s.orders.get_order(w).get("k", "")) == "hold" and _settled(s, [w]))
	t.check(SelectionPanel.activity(s, s.colony.agent(w)) == "Idle (done)", "a finished walk reads '%s'" % SelectionPanel.activity(s, s.colony.agent(w)))

# --- 16. (orders2) HUD idle count: ordered people are working ---------------------------------------------

func test_orders_hud_idle_counts_ordered_as_working(t) -> void:
	var r := _area_sim()
	var s = r[0]
	var members: Array = r[2]
	var c = s.colony
	_steps(s, 60)
	t.check(s.orders.has_method("idle_count"), "orders has no idle_count(colony) for the HUD")
	if not s.orders.has_method("idle_count"):
		return
	var free := 0
	for a in c.agents:
		if int(a.b) == 0 and not members.has(int(a.id)):
			free += 1
	t.check(not s.orders.areas.is_empty(), "the area already ended (test setup)")
	t.check(s.orders.idle_count(c) == free, "HUD idle %d while 3 of %d jobless people work an area (want %d)" % [s.orders.idle_count(c), c.idle_count(), free])
	t.check(c.idle_count() == free + 3, "colony.idle_count changed meaning (%d): the automation relies on it" % c.idle_count())
	_until(s, 4000, func(): return s.orders.areas.is_empty())
	_until(s, 800, func(): return _settled(s, members))
	t.check(s.orders.idle_count(c) == free + 3, "after the area, holding people are idle again: %d, want %d" % [s.orders.idle_count(c), free + 3])

# --- 17. (lane command) standalone typed work areas -----------------------------------------------------
## Open areas are made with command mode's area tool (Orders.cmd_area: nobody selected); free workers (idle
## colonists, workers whose job is idle) take one tile at a time by priority; area ops via Orders.cmd_edit.

## The block at crate + (dx0..dx0+2, -1..1) as offsets.
static func _block(dx0: int) -> Array:
	var out: Array = []
	for dy in range(-1, 2):
		for dx in range(dx0, dx0 + 3):
			out.append(Vector2i(dx, dy))
	return out

## Open chop area over the planted 3 x 3 BLOCK (crate + 4..6, -1..1), nobody selected. Returns [sim, trees, area cmd corners].
func _open_sim(kind := "chop", prio := 1) -> Array:
	var s = _new_sim()
	_clear(s, -10, -6, 10, 6)
	var trees := _plant(s, BLOCK)
	var a := _at(s, 4, -1)
	var b := _at(s, 6, 1)
	s.enqueue(Orders.cmd_area(s.tick, kind, a.x, a.y, b.x, b.y, [], prio))
	return [s, trees, a, b]

## Every agent's area tile work this tick: [id, area id, tile key] (searching or holding a task on it).
static func _area_work(s) -> Array:
	var out: Array = []
	for a in s.colony.agents:
		var id := int(a.id)
		var f = s.orders.free.get(id)
		if f != null and f.has("pr"):
			out.append([id, int(f.area), int(f.pr.task.t)])
		elif int(a.task.get("ar", 0)) != 0:
			out.append([id, int(a.task.ar), int(a.task.get("t", -1))])
	return out

## Like _area_work, but only people still searching for or walking to / working an area tile (task stage "go"),
## not those finishing a tile they already cut (lane hauling: "buck" a felled trunk, then carry it).
static func _area_heading(s) -> Array:
	var out: Array = []
	for w in _area_work(s):
		var a = s.colony.agent(int(w[0]))
		if s.orders.free.has(int(w[0])) or String(a.task.get("s", "")) == "go":
			out.append(w)
	return out

static func _only_area(s) -> Dictionary:
	return s.orders.areas.values()[0] if s.orders.areas.size() == 1 else {}

func test_command_open_area_done_by_free_workers(t) -> void:
	var r := _open_sim()
	var s = r[0]
	var trees: Array = r[1]
	var logs0: int = s.colony.stock[R.LOGS]
	s.step()
	var ar := _only_area(s)
	t.check(not ar.is_empty() and int(ar.open) == 1 and String(ar.kind) == "chop" and ar.members.is_empty() \
		and ar.left.size() == trees.size(), "open chop area not made as asked: %s" % [ar])
	var workers := {}
	var n := _until(s, 4000, func():
		for w in _area_work(s):
			workers[w[0]] = true
		return s.orders.areas.is_empty())
	t.check(n > 0, "the open area was not done by free workers in 4000 ticks (%d of %d cut)" % [_stumps(s, trees), trees.size()])
	t.check(_stumps(s, trees) == trees.size(), "%d of %d trees cut" % [_stumps(s, trees), trees.size()])
	t.check(workers.size() >= 2, "only %d free workers took tiles" % workers.size())
	t.check(s.orders.by_agent.is_empty(), "free workers got orders: %s" % [s.orders.by_agent])
	t.check(_has_event(s, "Chop area cleared"), "no 'Chop area cleared' event")
	_until(s, 900, func(): return _settled(s, workers.keys()) or s.colony.stock[R.LOGS] == logs0 + trees.size() * 3)
	t.check(s.colony.stock[R.LOGS] == logs0 + trees.size() * int(Defs.GATHER[T.FOREST][1]), "logs %d, want %d + %d" % [s.colony.stock[R.LOGS], logs0, trees.size() * 3])
	t.check(s.orders.free.is_empty() and s.orders.is_empty(), "orders left behind: %s" % s.orders.canonical())

func test_command_assigned_work_only_their_area(t) -> void:
	var s = _new_sim()
	_clear(s, -10, -6, 10, 6)
	var trees_a := _plant(s, BLOCK)
	var trees_b := _plant(s, _block(-8))
	var ids := _ids(s)
	var mine: Array = [ids[0], ids[1]]
	var a0 := _at(s, 4, -1)
	var a1 := _at(s, 6, 1)
	var b0 := _at(s, -8, -1)
	var b1 := _at(s, -6, 1)
	s.enqueue(Orders.cmd_area(s.tick, "chop", b0.x, b0.y, b1.x, b1.y))           # area 1: open, anyone
	s.enqueue(Orders.cmd_area(s.tick, "chop", a0.x, a0.y, a1.x, a1.y, mine))     # area 2: open, the two assigned
	s.step()
	t.check(s.orders.areas.size() == 2 and s.orders.areas.has(2) and s.orders.areas[2].members == mine, "areas not made: %s" % s.orders.canonical())
	if not s.orders.areas.has(2):
		return
	var strays: Array = []
	var a_done := -1
	for i in 4000:
		s.step()
		for w in _area_work(s):
			if mine.has(w[0]) and int(w[1]) != 2:
				strays.append(w)
		for id in mine:
			var tk := int(s.colony.agent(id).task.get("t", -1))
			if String(s.colony.agent(id).task.get("k", "")) == "gather" and tk >= 0 and not _has_tile(trees_a, tk):
				strays.append([id, "task", tk])
		if a_done < 0 and not s.orders.areas.has(2):
			a_done = i
		if a_done >= 0 and s.orders.areas.is_empty():
			break
	t.check(strays.is_empty(), "assigned people worked outside their area: %s" % [strays.slice(0, 4)])
	t.check(a_done >= 0, "their area was never done (%d of %d)" % [_stumps(s, trees_a), trees_a.size()])
	t.check(_stumps(s, trees_a) == trees_a.size(), "their area: %d of %d cut" % [_stumps(s, trees_a), trees_a.size()])
	for id in mine:
		var o: Dictionary = s.orders.get_order(id)
		t.check(String(o.get("k", "")) == "hold" and String(o.get("done", "")) == "area", "%d not idle with 'Area cleared': %s" % [id, o])
	t.check(_stumps(s, trees_b) == trees_b.size(), "the other open area: %d of %d cut by free workers" % [_stumps(s, trees_b), trees_b.size()])

static func _has_tile(tiles: Array, tk: int) -> bool:
	var p := Defs.key_tile(tk)
	return tiles.has(p)

func test_command_remove_cancels_cleanly(t) -> void:
	var r := _open_sim()
	var s = r[0]
	var trees: Array = r[1]
	var ids := _ids(s)
	var logs0: int = s.colony.stock[R.LOGS]
	s.enqueue(Orders.cmd_edit(s.tick + 1, "area_assign", 1, 0, [ids[0]]))
	var busy := _until(s, 1500, func(): return _area_work(s).size() >= 3 and _stumps(s, trees) >= 1)
	t.check(busy > 0, "never 3 people on the area with a tree down (test setup)")
	s.enqueue(Orders.cmd_edit(s.tick, "area_remove", 1))
	s.step()
	t.check(s.orders.areas.is_empty(), "the area is still there after Remove")
	# (lane integ3: with hauling, whoever already felled a trunk cuts it up and carries the logs: not "on" the area)
	t.check(_area_heading(s).is_empty(), "people still on the removed area: %s" % [_area_heading(s)])
	t.check(s.orders.free.is_empty() and not s.orders.has(ids[0]), "searches / the assigned order outlived Remove: free %s, order %s" % [s.orders.free, s.orders.get_order(ids[0])])
	var held := 0
	for p in trees:
		if s.colony.reserved.has(Defs.tkey(p.x, p.y)):
			held += 1
	t.check(held == 0, "%d tree tiles still reserved after Remove" % held)
	var cut := _stumps(s, trees)
	_until(s, 900, func(): return _settled(s, ids) or _carrying(s) == 0 and s.colony.stock[R.LOGS] == logs0 + cut * 3)
	t.check(_stumps(s, trees) == cut, "trees were still cut after Remove: %d -> %d" % [cut, _stumps(s, trees)])
	t.check(_carrying(s) == 0 and s.colony.stock[R.LOGS] == logs0 + cut * 3, "carried logs not delivered: stock %d, want %d (+%d cut), %d still carrying" % [s.colony.stock[R.LOGS], logs0, cut * 3, _carrying(s)])

static func _carrying(s) -> int:
	var n := 0
	for a in s.colony.agents:
		if int(a.carry) >= 0:
			n += 1
	return n

func test_command_pause_stops_new_pickups(t) -> void:
	var r := _open_sim()
	var s = r[0]
	var trees: Array = r[1]
	var ids := _ids(s)
	s.enqueue(Orders.cmd_edit(s.tick + 1, "area_assign", 1, 0, [ids[0]]))
	t.check(_until(s, 1500, func(): return _area_work(s).size() >= 2) > 0, "nobody took the area (test setup)")
	s.enqueue(Orders.cmd_edit(s.tick, "area_pause", 1, 1))
	s.step()
	t.check(int(_only_area(s).get("paused", 0)) == 1, "the area is not paused")
	var before := {}
	for w in _area_work(s):
		before["%d:%d" % [w[0], w[2]]] = true
	var started: Array = []
	for i in 900:
		s.step()
		for w in _area_work(s):
			if not before.has("%d:%d" % [w[0], w[2]]):
				started.append(w)
	t.check(started.is_empty(), "%d new pickups on a paused area, e.g. %s" % [started.size(), started.slice(0, 2)])
	var cut := _stumps(s, trees)
	t.check(cut < trees.size(), "the paused area got finished anyway")
	s.enqueue(Orders.cmd_edit(s.tick, "area_pause", 1, 0))
	t.check(_until(s, 4000, func(): return s.orders.areas.is_empty()) > 0 and _stumps(s, trees) == trees.size(), "after Resume the area was not finished (%d of %d)" % [_stumps(s, trees), trees.size()])

func test_command_change_type(t) -> void:
	var s = _new_sim()
	_clear(s, -10, -6, 10, 6)
	var trees := _plant(s, [Vector2i(4, -1), Vector2i(5, -1), Vector2i(6, -1)])
	var rocks: Array = []
	for off in [Vector2i(4, 0), Vector2i(5, 0), Vector2i(6, 0)]:
		var p := _at(s, off.x, off.y)
		s.world.set_tile(p.x, p.y, T.ROCK)
		rocks.append(p)
	var a := _at(s, 4, -1)
	var b := _at(s, 6, 1)
	s.enqueue(Orders.cmd_area(s.tick, "chop", a.x, a.y, b.x, b.y))
	s.enqueue(Orders.cmd_edit(s.tick, "area_kind", 1, "gather"))       # no bushes there: refused, stays chop
	s.step()
	var ar := _only_area(s)
	t.check(String(ar.get("kind", "")) == "chop" and ar.get("left", []).size() == 3, "chop area over 3 trees + 3 rocks lists %s" % [ar])
	t.check(_has_event(s, "Nothing to gather"), "a change to a kind the area does not hold was not refused")
	_until(s, 2000, func(): return _stumps(s, trees) >= 1)
	s.enqueue(Orders.cmd_edit(s.tick, "area_kind", 1, "mine"))
	s.step()
	ar = _only_area(s)
	t.check(String(ar.get("kind", "")) == "mine" and ar.get("left", []).size() == 3, "after Change type to mine: %s" % [ar])
	var on_trees := 0
	for w in _area_work(s):
		if s.world.tile(Defs.key_tile(w[2]).x, Defs.key_tile(w[2]).y) == T.FOREST:
			on_trees += 1
	t.check(on_trees == 0, "%d people still on trees after the area became Mine" % on_trees)
	var cut := _stumps(s, trees)
	t.check(_until(s, 4000, func(): return s.orders.areas.is_empty()) > 0, "the mine area never finished")
	var mined := 0
	for p in rocks:
		if s.world.tile(p.x, p.y) == T.GRAVEL:
			mined += 1
	t.check(mined == 3, "%d of 3 rocks mined" % mined)
	t.check(_stumps(s, trees) == cut, "trees were cut after the change to Mine (%d -> %d)" % [cut, _stumps(s, trees)])
	t.check(_has_event(s, "Mine area cleared"), "no 'Mine area cleared' event")

func test_command_priority_order(t) -> void:
	var s = _new_sim()
	_clear(s, -10, -6, 10, 6)
	_plant(s, BLOCK)
	_plant(s, _block(-8))
	var h0 := _at(s, 4, -1)
	var h1 := _at(s, 6, 1)
	var l0 := _at(s, -8, -1)
	var l1 := _at(s, -6, 1)
	s.enqueue(Orders.cmd_area(s.tick, "chop", l0.x, l0.y, l1.x, l1.y, [], 0))    # area 1: low, older
	s.enqueue(Orders.cmd_area(s.tick, "chop", h0.x, h0.y, h1.x, h1.y, [], 2))    # area 2: high
	s.step()
	var seen := {}
	var order: Array = []
	var early_low := false
	for i in 600:
		if order.size() >= 4:
			break                                # a few pickups seen: swap before the high area runs out
		s.step()
		for w in _area_work(s):
			var key := "%d:%d" % [w[0], w[2]]
			if not seen.has(key):
				seen[key] = true
				order.append(int(w[1]))
				if int(w[1]) == 1 and _free_tiles(s, 2) > 0:
					early_low = true
	t.check(not order.is_empty() and order[0] == 2, "the first pickup was not on the high area: %s" % [order.slice(0, 6)])
	t.check(not early_low, "a low area tile was taken while the high area had free tiles: %s" % [order.slice(0, 12)])
	# Swap: the old low area becomes high.
	s.enqueue(Orders.cmd_edit(s.tick, "area_prio", 1, 2))
	s.enqueue(Orders.cmd_edit(s.tick, "area_prio", 2, 0))
	s.step()
	t.check(int(s.orders.areas.get(1, {}).get("prio", -1)) == 2 and int(s.orders.areas.get(2, {}).get("prio", -1)) == 0, "Priority edits not applied")
	var after: Array = []
	for i in 600:
		s.step()
		for w in _area_work(s):
			var key := "%d:%d" % [w[0], w[2]]
			if not seen.has(key):
				seen[key] = true
				after.append([int(w[1]), _free_tiles(s, 1)])
	var bad := 0
	for e in after:
		if e[0] == 2 and e[1] > 0:
			bad += 1
	t.check(not after.is_empty() and bad == 0, "after the swap %d pickups went to the now-low area while the high one had free tiles: %s" % [bad, after.slice(0, 8)])

## Listed tiles of area `aid` still gatherable and not reserved.
static func _free_tiles(s, aid: int) -> int:
	var ar = s.orders.areas.get(aid)
	if ar == null:
		return 0
	var n := 0
	for tk in ar.left:
		if Orders.gatherable(s.colony, tk) and not s.colony.reserved.has(tk):
			n += 1
	return n

func test_command_save_load_mid_open_area(t) -> void:
	var r := _open_sim()
	var s = r[0]
	var trees: Array = r[1]
	var ids := _ids(s)
	for dy in range(-6, 6):                      # a water wall west of the trees (gap at the bottom): long, sliced searches
		var w := _at(s, 2, dy)
		if not s.world.blocked.has(Defs.tkey(w.x, w.y)):
			s.world.set_tile(w.x, w.y, T.WATER)
	s.enqueue(Orders.cmd_edit(s.tick + 1, "area_assign", 1, 0, [ids[0]]))
	var n := _until(s, 1500, func(): return not s.orders.free.is_empty())
	t.check(n > 0, "never caught a free worker mid-search (test setup)")
	var d = JSON.parse_string(JSON.stringify(s.to_dict()))
	var l = Sim.new()
	l.from_dict(d)
	t.check(l.orders.canonical() == s.orders.canonical(), "orders differ after load")
	t.check(l.state_hash() == s.state_hash(), "state hash differs right after load")
	var ran := 0
	for k in [50, 300]:
		while ran < k:
			s.step(); l.step()
			ran += 1
		t.check(l.state_hash() == s.state_hash(), "loaded run diverged %d ticks after load" % k)
	t.check(_until(l, 4000, func(): return l.orders.areas.is_empty()) > 0 and _stumps(l, trees) == trees.size(), "the loaded game never finished the open area")

func test_command_old_style_orders_load(t) -> void:
	var r := _area_sim()
	var s = r[0]
	var trees: Array = r[1]
	var members: Array = r[2]
	_steps(s, 200)
	var d: Dictionary = JSON.parse_string(SaveSystem.to_json(s, 1))
	var od: Dictionary = d["sim"]["orders"]
	t.check(od.get("areas", []).size() == 1, "no area to age (test setup)")
	for ar in od.get("areas", []):           # as orders / orders2 wrote them: no kind / prio / paused / open
		for k in ["kind", "prio", "paused", "open", "full"]:
			ar.erase(k)
	od.erase("free")
	var l = Sim.new()
	var err := SaveSystem.from_json(JSON.stringify(d), l)
	t.check(err == "", "an old-style orders save failed to load: " + err)
	var ar := _only_area(l)
	t.check(String(ar.get("kind", "")) == "clear" and int(ar.get("open", -1)) == 0 and int(ar.get("prio", -1)) == 1 \
		and int(ar.get("paused", -1)) == 0 and ar.get("members", []) == members, "old area loaded as %s" % [ar])
	t.check(_until(l, 4000, func(): return l.orders.areas.is_empty()) > 0 and _stumps(l, trees) == trees.size(), "the old-style area never finished")
	for id in members:
		t.check(String(l.orders.get_order(id).get("k", "")) == "hold", "%d not holding after the old area" % id)

func _cmd_det_run(with_areas: bool):
	var s = _new_sim()
	_clear(s, -10, -6, 10, 6)
	_plant(s, BLOCK)
	_plant(s, _block(-8))
	var p := _at(s, 2, 3)
	s.world.set_tile(p.x, p.y, T.ROCK)
	if with_areas:
		var ids := _ids(s)
		var a0 := _at(s, 4, -1)
		var a1 := _at(s, 6, 1)
		var b0 := _at(s, -8, -1)
		var b1 := _at(s, -6, 3)
		s.enqueue(Orders.cmd_area(0, "chop", a0.x, a0.y, a1.x, a1.y))
		s.enqueue(Orders.cmd_area(0, "clear", b0.x, b0.y, b1.x, b1.y, [], 2))
		s.enqueue(Orders.cmd_edit(40, "area_assign", 1, 0, [ids[0], ids[1]]))
		s.enqueue(Orders.cmd_edit(150, "area_pause", 2, 1))
		s.enqueue(Orders.cmd_edit(300, "area_pause", 2, 0))
		s.enqueue(Orders.cmd_area(320, "mine", p.x, p.y, p.x, p.y, [], 0))
		s.enqueue(Orders.cmd_edit(500, "area_remove", 2))
	return s

func test_command_deterministic(t) -> void:
	var a = _cmd_det_run(true)
	var b = _cmd_det_run(true)
	var c = _cmd_det_run(false)
	for n in [120, 400, 900]:
		while a.tick < n:
			a.step(); b.step(); c.step()
		t.check(a.state_hash() == b.state_hash(), "same area commands, different state at tick %d" % n)
	t.check(a.state_hash() != c.state_hash(), "open areas did not change the state (or are not hashed)")

# --- 9. scene: selection + right click + Esc (main.gd input path) --------------------------------------

static func _mouse(button: MouseButton, pressed: bool, at: Vector2, shift := false) -> InputEventMouseButton:
	var e := InputEventMouseButton.new()
	e.button_index = button
	e.pressed = pressed
	e.position = at
	e.shift_pressed = shift
	return e

static func _key(k: Key, pressed := true) -> InputEventKey:
	var e := InputEventKey.new()
	e.physical_keycode = k
	e.keycode = k
	e.pressed = pressed
	return e

func _tap(m, k: Key) -> void:
	m._input(_key(k))
	m._unhandled_input(_key(k))
	m._input(_key(k, false))

## A full click (press + release) the way the engine delivers it: press to _unhandled_input, the release
## to every _input (the selection layer's own too) and then _unhandled_input.
func _click(m, button: MouseButton, at: Vector2, shift := false, release_at = null) -> void:
	m._unhandled_input(_mouse(button, true, at, shift))
	var rel := _mouse(button, false, at if release_at == null else release_at, shift)
	m.selection._input(rel)
	m._input(rel)
	m._unhandled_input(rel)

func _queued(m, type: String) -> Array:
	var out: Array = []
	for c in m.sim._queue:
		if c.get("type") == type:
			out.append(c)
	return out

static func _tmp(t) -> String:
	var d = t.get("tmp_dir")
	return String(d) if d != null else "user://test_tmp/%d/" % OS.get_process_id()

func _new_main(t):
	var m = load("res://game/main.gd").new()
	m.show_title = false
	var dir := _tmp(t) + "orders_main/"
	m.save_dir = dir + "saves/"
	m.worlds_dir = dir + "worlds/"
	t.root.add_child(m)
	m.quick_path = m.save_dir + "quick.json"
	var s = Sim.new()
	s.new_game(SCENE_SEED)                      # a fixed world (main's own landing seed is random)
	m._attach(s)
	m._process(0.016)
	if m.selection != null:
		m.selection._process(0.016)              # one frame of the layer (it picks up the sim)
	return m

## The screen point on a colonist's body, or INF when another colonist / creature is in the way.
func _body_point(m, a: Dictionary) -> Vector2:
	var sel = m.selection
	var p: Vector2 = sel._to_screen(m.colony_view._lerp_pos(a)) + Vector2(0, -8.0 * m.zoom)
	if a.inside or sel.colonist_at(p) != int(a.id) or m.creature_at(p) != 0:
		return Vector2.INF
	return p

## Free campfire spots within the hero's reach (open ground, no building).
func _fire_spots(m) -> Array:
	var out: Array = []
	var h: Vector2i = m.sim.hero_tile()
	for r in range(2, 6):
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if maxi(absi(dx), absi(dy)) != r:
					continue
				var p := Vector2i(posmod(h.x + dx, Defs.WORLD_W), h.y + dy)
				if m.sim.placement_error("campfire", p.x, p.y) == "" and m.building_at(p) == 0 \
						and not Defs.GATHER.has(m.sim.world.tile(p.x, p.y)):
					out.append(p)
	return out

func scene_test_orders_selection_input(t) -> void:
	var m = _new_main(t)
	var s = m.sim
	var sel = m.selection
	t.check(sel != null, "main has no selection layer")
	if sel == null:
		m.queue_free()
		return
	# Without a selection: right click opens a storage; a building in hand is placed with left (simp-a one place
	# rule) and dropped to the off-hand with right.
	var store := 0
	var h: Vector2i = s.hero_tile()
	for r in range(2, 5):
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				var x := posmod(h.x + dx, Defs.WORLD_W)
				if store == 0 and s.placement_error("storage", x, h.y + dy) == "":
					store = s.colony.place("storage", x, h.y + dy)
					s.colony.debug_complete(store)
	t.check(store != 0, "no storage spot (test setup)")
	m._process(0.016)
	if store != 0:
		var b = s.colony.building(store)
		_click(m, MOUSE_BUTTON_RIGHT, m.tile_to_screen(Vector2i(b.x, b.y)))
		t.check(m.storage_screen.is_open() and m.storage_screen.storage_id == store, "no selection: right-click on a storage did not open it")
		_tap(m, KEY_ESCAPE)
		t.check(not m.storage_screen.is_open(), "Esc did not close the storage screen")
	m.set_hand("campfire")
	t.check(m.build_kind == "campfire", "hand is %s" % m.build_kind)
	var spots := _fire_spots(m)
	t.check(spots.size() >= 2, "fewer than 2 campfire spots near the hero (test setup)")
	if spots.size() >= 2:
		m.mouse_override = m.tile_to_screen(spots[0])
		m._process(0.0)
		_click(m, MOUSE_BUTTON_LEFT, m.mouse_override)
		t.check(_queued(m, "place").size() == 1, "no selection: left-click with a campfire in hand did not place")
		m.mouse_override = m.tile_to_screen(spots[1])
		m._process(0.0)
		_click(m, MOUSE_BUTTON_RIGHT, m.mouse_override)
		t.check(_queued(m, "place").size() == 1 and m.build_kind == "",
				"no selection: right-click with a campfire in hand placed it or kept it (want dropped): %d places, hand '%s'" % [_queued(m, "place").size(), m.build_kind])
		t.check(_queued(m, "order").is_empty(), "no selection: right-click sent an order")
	if m.selected_id != 0:
		_tap(m, KEY_ESCAPE)                      # a building panel from the clicks above
	# A colonist standing on a tree in the hero's reach: a plain left press is main's (gather, as before) and
	# selects nobody; Shift+click selects.
	var ct: Dictionary = s.colony.agents[s.colony.agents.size() - 1]
	for off in [Vector2i(2, 0), Vector2i(-2, 0), Vector2i(0, 2), Vector2i(0, -2)]:
		var q := Vector2i(posmod(h.x + off.x, Defs.WORLD_W), h.y + off.y)
		if m.building_at(q) == 0:
			ct.x = q.x * Defs.SUB + Defs.SUB / 2
			ct.y = q.y * Defs.SUB + Defs.SUB / 2
			ct.px = ct.x
			ct.py = ct.y
			ct.inside = false
			break
	var cpt := _body_point(m, ct)
	t.check(cpt != Vector2.INF, "the colonist on the tree is not clickable (test setup)")
	if cpt != Vector2.INF:
		var tt: Vector2i = m.screen_to_tile(cpt)
		s.world.set_tile(tt.x, tt.y, T.FOREST)
		t.check(m._dist(tt) <= m.break_reach() and m.building_at(tt) == 0, "tree under the colonist not in reach (test setup)")
		m._unhandled_input(_mouse(MOUSE_BUTTON_LEFT, true, cpt))
		t.check(m._left_mode == "gather" and sel.selected.is_empty(), "left press on a colonist standing on a tree in reach: mode '%s', selected %s (want gather, none)" % [m._left_mode, sel.selected.keys()])
		_click_release(m, MOUSE_BUTTON_LEFT, cpt)
		_click(m, MOUSE_BUTTON_LEFT, cpt, true)
		t.check(sel.selected.keys() == [int(ct.id)], "Shift+click on that colonist did not select it: %s" % [sel.selected.keys()])
		sel.clear()
		s.world.set_tile(tt.x, tt.y, T.GRASS)
	# Left click on a colonist selects it; Shift toggles. (Each click lands on open grass: a tree or own
	# building under a colonist keeps main's held-left action, checked above.)
	var pts := {}
	for a in s.colony.agents:
		var p := _body_point(m, a)
		if p == Vector2.INF:
			continue
		var pt: Vector2i = m.screen_to_tile(p)
		if m.building_at(pt) != 0:
			continue
		if Defs.GATHER.has(s.world.tile(pt.x, pt.y)) or s.world.tile(pt.x, pt.y) == T.RIPE:
			s.world.set_tile(pt.x, pt.y, T.GRASS)
		pts[int(a.id)] = p
	var pick: Array = pts.keys()
	pick.sort()
	t.check(pick.size() >= 2, "fewer than 2 clickable colonists (test setup): %d" % pick.size())
	if pick.size() < 2 or spots.size() < 2:
		m.queue_free()
		return
	var c1: int = pick[0]
	var c2: int = pick[1]
	_click(m, MOUSE_BUTTON_LEFT, pts[c1])
	t.check(sel.selected.keys() == [c1], "left click on colonist %d selected %s" % [c1, sel.selected.keys()])
	_click(m, MOUSE_BUTTON_LEFT, pts[c2], true)
	t.check(sel.selected.has(c1) and sel.selected.has(c2) and sel.selected.size() == 2, "Shift-click did not add: %s" % [sel.selected.keys()])
	_click(m, MOUSE_BUTTON_LEFT, pts[c1], true)
	t.check(sel.selected.keys() == [c2], "Shift-click did not toggle off: %s" % [sel.selected.keys()])
	_click(m, MOUSE_BUTTON_LEFT, pts[c2])
	t.check(sel.selected.keys() == [c2], "plain click on a selected colonist: %s" % [sel.selected.keys()])
	# A left drag from open ground boxes everyone inside.
	var box := Rect2()
	var first := true
	for a in s.colony.agents:
		if a.inside:
			continue
		var bpt: Vector2 = sel._to_screen(m.colony_view._lerp_pos(a)) + Vector2(0, -10.0 * m.zoom)
		box = Rect2(bpt, Vector2.ZERO) if first else box.expand(bpt)
		first = false
	box = box.grow(20.0 * m.zoom)
	var p0: Vector2 = box.position
	var p1: Vector2 = box.end
	var t0: Vector2i = m.screen_to_tile(p0)
	if Defs.GATHER.has(s.world.tile(t0.x, t0.y)):
		s.world.set_tile(t0.x, t0.y, T.GRASS)     # the press must land on open ground
	t.check(m.building_at(t0) == 0 and sel.colonist_at(p0) == 0, "box corner not on open ground (test setup)")
	_click(m, MOUSE_BUTTON_LEFT, p0, false, p1)
	var want := {}
	for a in s.colony.agents:
		if not a.inside:
			want[int(a.id)] = true
	t.check(sel.selected.size() >= 2 and sel.selected.size() == want.size(), "box selected %s, want %s" % [sel.selected.keys(), want.keys()])
	# WITH a selection: right click = exactly one order (target), no placement even with a campfire in hand.
	var places: int = _queued(m, "place").size()
	m.mouse_override = m.tile_to_screen(spots[-1])
	m._process(0.0)
	m._unhandled_input(_mouse(MOUSE_BUTTON_RIGHT, true, m.mouse_override))
	m._process(0.0)                              # held right: no hold-to-place either
	var rel := _mouse(MOUSE_BUTTON_RIGHT, false, m.mouse_override)
	sel._input(rel)
	m._input(rel)
	m._unhandled_input(rel)
	var orders := _queued(m, "order")
	t.check(orders.size() == 1, "right-click with a selection sent %d orders" % orders.size())
	t.check(_queued(m, "place").size() == places, "right-click with a selection placed a building")
	var ids: Array = sel.ids()
	if orders.size() == 1:
		var o: Dictionary = orders[0]
		t.check(o.op == "target" and int(o.x) == spots[-1].x and int(o.y) == spots[-1].y and o.ids == ids, "order %s, want target at %s for %s" % [o, spots[-1], ids])
	# Right drag = a work area from the press tile to the release tile.
	var ta: Vector2i = spots[0]
	var tb := Vector2i(posmod(ta.x + 3, Defs.WORLD_W), ta.y + 2)
	m._unhandled_input(_mouse(MOUSE_BUTTON_RIGHT, true, m.tile_to_screen(ta)))
	m.mouse_override = m.tile_to_screen(tb)
	m._process(0.0)
	sel._process(0.0)
	_click_release(m, MOUSE_BUTTON_RIGHT, m.tile_to_screen(tb))
	orders = _queued(m, "order")
	t.check(orders.size() == 2 and orders[-1].op == "area" and int(orders[-1].x) == ta.x and int(orders[-1].y) == ta.y \
			and int(orders[-1].x2) == tb.x and int(orders[-1].y2) == tb.y, "right drag did not send an area %s..%s: %s" % [ta, tb, orders.back() if not orders.is_empty() else null])
	# Esc with a selection (some of them ordered): one Stop for the selection, selection cleared, no menu.
	for i in 3:
		s.step()
	var anyone := false
	for id in ids:
		if s.orders.has(id):
			anyone = true
	t.check(anyone, "the orders never applied (test setup)")
	_tap(m, KEY_ESCAPE)
	var stops: Array = []
	for o in _queued(m, "order"):
		if o.op == "stop":
			stops.append(o)
	t.check(stops.size() == 1 and stops[0].ids == ids, "Esc sent %d stops (ids %s, want %s)" % [stops.size(), stops[0].ids if stops.size() > 0 else [], ids])
	t.check(sel.selected.is_empty(), "Esc did not clear the selection")
	t.check(not m.hud.menu_open(), "Esc with a selection opened the menu")
	_tap(m, KEY_ESCAPE)
	t.check(m.hud.menu_open(), "Esc without a selection no longer opens the menu")
	_tap(m, KEY_ESCAPE)
	# Holding a building (picked from the Build picker) leaves command mode (clears the selection).
	var p2 := _body_point(m, s.colony.agent(c2))
	if p2 != Vector2.INF and not m.hud.menu_open():
		_click(m, MOUSE_BUTTON_LEFT, p2)
		t.check(sel.selected.keys() == [c2], "could not select %d again: %s" % [c2, sel.selected.keys()])
		m.set_hand("campfire")
		t.check(sel.selected.is_empty() and m.build_kind == "campfire", "picking a building kept the selection %s" % [sel.selected.keys()])
	m.queue_free()

## Regression (found by the cloud suite: test_controls.gd:scene_test_hold_to_deconstruct fails for seed
## 1088925306 on lane/orders, passes on 231830f): holding left on your own construction site must still
## cancel it when a colonist stands on / in front of it. The selection layer used to take the press
## (selected the colonist) and main never started its hold.
func scene_test_orders_hold_left_on_site_under_colonist_still_cancels(t) -> void:
	var m = _new_main(t)
	var s = m.sim
	var h: Vector2i = s.hero_tile()
	var site := 0
	for r in range(2, 5):
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				var x := posmod(h.x + dx, Defs.WORLD_W)
				if site == 0 and s.placement_error("campfire", x, h.y + dy) == "":
					site = s.colony.place("campfire", x, h.y + dy)
	t.check(site != 0, "no campfire site spot (test setup)")
	if site == 0:
		m.queue_free()
		return
	var sb = s.colony.building(site)
	var a: Dictionary = s.colony.agents[0]          # a colonist standing on the site (as builders do)
	a.x = int(sb.x) * Defs.SUB + Defs.SUB / 2
	a.y = int(sb.y) * Defs.SUB + Defs.SUB / 2
	a.px = a.x
	a.py = a.y
	a.inside = false
	m._process(0.016)
	m.selection._process(0.016)
	var sp: Vector2 = m.tile_to_screen(Vector2i(sb.x, sb.y))
	t.check(m.selection.colonist_at(sp) == int(a.id), "the colonist is not under the press point (test setup)")
	m.mouse_override = sp
	m._unhandled_input(_mouse(MOUSE_BUTTON_LEFT, true, sp))
	for i in 20:
		m._update_left(0.1)
	var cq := _queued(m, "cancel")
	t.check(cq.size() == 1 and int(cq[0].id) == site, "holding left on a site with a colonist on it did not cancel it (left mode '%s', selected %s)" % [m._left_mode, m.selection.selected.keys()])
	m._input(_mouse(MOUSE_BUTTON_LEFT, false, sp))
	m.queue_free()

## v023-rclick: a right-click with SEVERAL colonists selected on a tree, then on a rock, through the real input
## path: every selected colonist gets a gather order on that kind (the extras on the nearest others: orders2
## spread), and the view flags it as a target. A pile lying on the ground (the stone a mined boulder leaves;
## hero_step "take") is not gatherable: right-click there is a walk and the view says walk (no false promise).
## The 1280 checklist fail (int 61951dc1, polish2 49493171401 / 49494338300) was the QA picking such a pile.
func scene_test_orders_group_right_click_gathers(t) -> void:
	var m = _new_main(t)
	var s = m.sim
	var sel = m.selection
	if sel == null:
		t.check(false, "main has no selection layer")
		m.queue_free()
		return
	var h: Vector2i = s.hero_tile()
	var who: Array = []
	for a in s.colony.agents:
		if who.size() < 3 and Orders.can_order(a, s.colony):
			who.append(int(a.id))
	who.sort()
	t.check(who.size() == 3, "fewer than 3 orderable colonists (test setup): %s" % [who])
	# Three tiles in a row (centre + its two side neighbours), all clear of buildings / colonists / creatures.
	var rows := func(dy: int) -> Array:
		for dx in [3, -5, 5, -7]:
			var row: Array = []
			for i in 3:
				var q := Vector2i(posmod(h.x + dx + i, Defs.WORLD_W), h.y + dy)
				var sp: Vector2 = m.tile_to_screen(q)
				if s.world.blocked.has(Defs.tkey(q.x, q.y)) or m.building_at(q) != 0 or sel.colonist_at(sp) != 0 or m.creature_at(sp) != 0:
					break
				row.append(q)
			if row.size() == 3:
				return row
		return []
	var cases := [["tree", T.FOREST, [T.FOREST], rows.call(-3)], ["rock", T.ROCK, [T.ROCK, T.BOULDER], rows.call(3)]]
	for cs in cases:
		var row: Array = cs[3]
		t.check(row.size() == 3, "no clear row of 3 tiles for the %s (test setup)" % cs[0])
		if row.size() != 3 or who.size() != 3:
			continue
		for q in row:
			s.world.set_tile(q.x, q.y, cs[1])
		sel.selected.clear()
		for id in who:
			sel.selected[id] = true                  # setup: the selection (box select has its own test above)
		var tgt: Vector2i = row[1]
		var sp: Vector2 = m.tile_to_screen(tgt)
		m.mouse_override = sp
		m._process(0.0)
		var n0: int = _queued(m, "order").size()
		_click(m, MOUSE_BUTTON_RIGHT, sp)              # the action under test: a real right click
		var orders := _queued(m, "order")
		var got_ids: Array = orders[-1].ids.duplicate() if orders.size() > n0 else []
		got_ids.sort()
		t.check(orders.size() == n0 + 1 and orders[-1].op == "target" and int(orders[-1].x) == tgt.x and int(orders[-1].y) == tgt.y \
				and got_ids == who, "%s: right click sent %s, want one target at %s for %s" % [cs[0], orders.slice(n0), tgt, who])
		t.check(not sel._flags.is_empty() and sel._flags[-1][2] == "target", "%s: the view flag says %s, want target" % [cs[0], sel._flags[-1][2] if not sel._flags.is_empty() else "none"])
		for i in 3:
			s.step()
		for id in who:
			var o: Dictionary = s.orders.get_order(id)
			var ok: bool = String(o.get("k", "")) == "gather" and o.has("t")
			if ok:
				var ot := Defs.key_tile(int(o.t))
				ok = cs[2].has(s.world.tile(ot.x, ot.y))
			t.check(ok, "%s: colonist %d of %s got %s, want a gather order on a %s" % [cs[0], id, who, o, cs[0]])
	# A stone pile on grass: hero_step "take", not Orders.gatherable -> walk, and the view says walk.
	var prow: Array = rows.call(0)
	if prow.size() == 3 and who.size() == 3:
		var pt: Vector2i = prow[1]
		for q in prow:
			s.world.set_tile(q.x, q.y, T.GRASS)
		var pk: int = s.colony.ground.drop(s.colony, R.STONE, 2, pt)
		pt = Defs.key_tile(pk) if pk >= 0 else pt
		t.check(s.hero_step(pt) == "take" and not Orders.gatherable(s.colony, Defs.tkey(pt.x, pt.y)), "pile setup: hero_step '%s', gatherable %s" % [s.hero_step(pt), Orders.gatherable(s.colony, Defs.tkey(pt.x, pt.y))])
		var psp: Vector2 = m.tile_to_screen(pt)
		m.mouse_override = psp
		m._process(0.0)
		_click(m, MOUSE_BUTTON_RIGHT, psp)
		t.check(not sel._flags.is_empty() and sel._flags[-1][2] == "walk", "pile: the view flag says %s, want walk" % [sel._flags[-1][2] if not sel._flags.is_empty() else "none"])
		for i in 3:
			s.step()
		for id in who:
			var k := String(s.orders.get_order(id).get("k", ""))
			t.check(k in ["walk", "hold"], "pile: colonist %d got '%s', want walk" % [id, k])
	m.queue_free()

func _click_release(m, button: MouseButton, at: Vector2) -> void:
	var rel := _mouse(button, false, at)
	m.selection._input(rel)
	m._input(rel)
	m._unhandled_input(rel)

# --- 18. (lane command, for lane families) people who can't work are never ordered or picked ----------------

class _FakeFamilies:
	func can_work(a: Dictionary) -> bool:
		return int(a.get("id", 0)) != 2           # id 2 = a child

class _FakeColony:
	var families = _FakeFamilies.new()

func test_command_cannot_work_guard(t) -> void:
	var fc := _FakeColony.new()
	t.check(Orders.can_work({"id": 1}, fc) and not Orders.can_work({"id": 2}, fc), "families.can_work is not asked")
	t.check(Orders.can_order({"id": 1}, fc) and not Orders.can_order({"id": 2}, fc), "can_order lets a child be ordered")
	var s = _new_sim()
	t.check(Orders.can_work(s.colony.agents[0], s.colony) and Orders.can_order(s.colony.agents[0], s.colony), "without families everyone must still work")

# --- lane integ3: command mode x hauling / civs / map fog / families ------------------------------------

## One free colonist at crate + (dx, dy), task-less, not ordered (the others keep their own business).
static func _lone(s, dx: int, dy: int) -> Dictionary:
	var a: Dictionary = s.colony.agents[0]
	s.orders._stop(s.colony, int(a.id))
	s.orders._drop_probe(s.colony, int(a.id))
	s.colony._release(a)
	a.task = {}
	a.wait = 0
	a.b = 0
	var p := _at(s, dx, dy)
	a.x = p.x * Defs.SUB + Defs.SUB / 2
	a.y = p.y * Defs.SUB + Defs.SUB / 2
	return a

## What a free colonist's _think_idle chose: "area" (an open-area tile), "haul" (a ground pile), or the task kind.
static func _choice(s, a: Dictionary) -> String:
	s.colony._think_idle(a)
	if s.orders.free.has(int(a.id)) or int(a.task.get("ar", 0)) != 0:
		return "area"
	if String(a.task.get("k", "")) == "haul" and int(a.task.get("from", 0)) == -2:
		return "haul"
	return String(a.task.get("k", "none"))

## [sim, agent] with an open chop area of `prio` (near: crate + 4..6, far: crate - 8..-6) and a log pile
## (near: crate + (1, 5); far: crate + (-10, 4)); the agent stands at crate + (0, 4).
func _vs_haul(prio: int, area_near: bool, pile_near: bool) -> Array:
	var s = _new_sim()
	_clear(s, -10, -6, 10, 6)
	var offs: Array = BLOCK if area_near else _block(-8)
	_plant(s, offs)
	var a0 := _at(s, offs[0].x, offs[0].y)
	var a1 := _at(s, offs[8].x, offs[8].y)
	s.enqueue(Orders.cmd_area(s.tick, "chop", a0.x, a0.y, a1.x, a1.y, [], prio))
	s.step()
	var a := _lone(s, 0, 4)
	s.colony.ground.drop(s.colony, R.LOGS, 3, _at(s, 1, 5) if pile_near else _at(s, -10, 4), 0, 0)
	return [s, a]

func test_integ3_area_priority_vs_hauling(t) -> void:
	var cases := [   # [prio, area near, pile near, expected]
		[1, true, false, "area"],    # Normal competes with hauling: the nearer job (the area) wins
		[1, false, true, "haul"],    # ... the nearer job (the pile) wins
		[0, true, false, "haul"],    # Low comes after hauling, however near
		[2, false, true, "area"],    # High beats hauling, however far
	]
	for cs in cases:
		var r := _vs_haul(cs[0], cs[1], cs[2])
		var got := _choice(r[0], r[1])
		t.check(got == cs[3], "prio %d, area %s, pile %s: chose %s, want %s" % [cs[0], "near" if cs[1] else "far",
			"near" if cs[2] else "far", got, cs[3]])

func test_integ3_chop_area_trunks_hauled(t) -> void:
	var r := _open_sim()
	var s = r[0]
	var trees: Array = r[1]
	var logs0: int = s.colony.stock[R.LOGS]
	var piles := [0]                                 # (a lambda captures locals by value: a box)
	var n := _until(s, 6000, func():
		piles[0] = maxi(piles[0], s.colony.ground.piles)
		return s.orders.areas.is_empty() and s.colony.ground.is_empty() and _carrying(s) == 0)
	t.check(n > 0, "chop area not done and its logs not all in storage in 6000 ticks (%d of %d cut, %d piles, stock %d)" \
		% [_stumps(s, trees), trees.size(), s.colony.ground.piles, s.colony.stock[R.LOGS] - logs0])
	t.check(piles[0] > 0, "the area's trees never landed on the ground (lane hauling)")
	t.check(s.colony.stock[R.LOGS] >= logs0 + trees.size() * 3, "logs in storage %d, want +%d" % [s.colony.stock[R.LOGS] - logs0, trees.size() * 3])

## A settlement of another civ with its land explored and trees planted at its centre: [sim, centre, civ id].
func _civ_spot() -> Array:
	var s = _new_sim()
	var sid: int = s.civs.sets.keys()[0]
	var st: Dictionary = s.civs.sets[sid]
	var c := Vector2i(int(st.x), int(st.y))
	for dy in range(-1, 2):
		for dx in range(-1, 2):
			var p := Vector2i(posmod(c.x + dx, Defs.WORLD_W), c.y + dy)
			s.world.set_tile(p.x, p.y, T.FOREST)
			s.explore.masks[(p.y / Defs.CHUNK_SIZE) * Defs.WORLD_WIDTH_CHUNKS + p.x / Defs.CHUNK_SIZE] = -1
	return [s, c, int(st.civ)]

func test_integ3_civ_land_refused(t) -> void:
	var r := _civ_spot()
	var s = r[0]
	var c: Vector2i = r[1]
	var want := "That land belongs to %s" % s.civs.civ_name(int(r[2]))
	t.check(s.civs.owner_at(c.x, c.y) == int(r[2]), "test setup: the centre is not civ land")
	s.enqueue(Orders.cmd_area(s.tick, "chop", c.x - 1, c.y - 1, c.x + 1, c.y + 1))
	s.step()
	t.check(s.orders.areas.is_empty(), "an area was made on civ land: %s" % [s.orders.areas])
	t.check(s.colony.events.has(want), "no '%s' message: %s" % [want, s.colony.events.slice(-3)])
	s.colony.events.clear()
	var ids := _ids(s)
	s.enqueue(Commands.order(s.tick, "target", [ids[0]], c.x, c.y))
	s.step()
	t.check(not s.orders.has(ids[0]), "a right-click gather order on civ land was taken: %s" % [s.orders.get_order(ids[0])])
	t.check(s.colony.events.has(want), "no '%s' message for the right-click: %s" % [want, s.colony.events.slice(-3)])

func test_integ3_unexplored_land_refused(t) -> void:
	var s = _new_sim()
	var h: Vector2i = s.colony.home
	var cs := Defs.CHUNK_SIZE
	var p := Vector2i(posmod(h.x + 8 * cs, Defs.WORLD_W) / cs * cs, h.y / cs * cs)   # a chunk corner far east
	var ck := (p.y / cs) * Defs.WORLD_WIDTH_CHUNKS + p.x / cs
	var ck2 := (p.y / cs) * Defs.WORLD_WIDTH_CHUNKS + posmod(p.x / cs - 1, Defs.WORLD_WIDTH_CHUNKS)
	s.explore.masks.erase(ck)
	s.explore.masks[ck2] = -1                         # the chunk west of it: explored
	for dx in range(-3, 3):
		s.world.set_tile(posmod(p.x + dx, Defs.WORLD_W), p.y + 1, T.FOREST)
	t.check(not s.explore.is_explored(p.x, p.y + 1) and s.explore.is_explored(p.x - 1, p.y + 1), "test setup: fog")
	s.enqueue(Orders.cmd_area(s.tick, "chop", p.x, p.y + 1, p.x + 2, p.y + 1))
	s.step()
	t.check(s.orders.areas.is_empty(), "an area was made on unexplored land")
	t.check(s.colony.events.has("That land is not explored yet"), "no fog message: %s" % [s.colony.events.slice(-3)])
	s.enqueue(Orders.cmd_area(s.tick, "chop", p.x - 3, p.y + 1, p.x + 2, p.y + 1))
	s.step()
	var ar := _only_area(s)
	t.check(not ar.is_empty() and ar.left.size() == 3, "a half-explored area should list the 3 explored trees: %s" % [ar.get("left")])
	t.check(s.colony.events.has("Unexplored land left out of the area"), "no 'left out' message: %s" % [s.colony.events.slice(-3)])

func test_integ3_children_never_ordered_or_picked(t) -> void:
	const Families = preload("res://sim/families.gd")
	var r := _open_sim()
	var s = r[0]
	t.check(s.colony.families != null, "families is not on the colony (main 43c92fd)")
	var kid: Dictionary = s.colony.agents[1]
	kid.born = s.tick
	kid.ls = Families.CHILD
	t.check(not Orders.can_work(kid, s.colony) and not Orders.can_order(kid, s.colony), "the real families let a child work / be ordered")
	t.check(Orders.can_order(s.colony.agents[0], s.colony), "an adult can't be ordered")
	s.enqueue(Orders.cmd_edit(s.tick + 1, "area_assign", 1, 0, [int(kid.id)]))
	s.enqueue(Commands.order(s.tick + 1, "target", [int(kid.id)], int(r[2].x), int(r[2].y)))
	var on := false
	for i in 900:
		s.step()
		kid.ls = Families.CHILD                       # (stays a child for the test)
		for w in _area_work(s):
			if int(w[0]) == int(kid.id):
				on = true
		if s.orders.has(int(kid.id)):
			on = true
	t.check(not on, "the child was assigned / ordered / picked an area tile")
	s.colony._release(kid)
	kid.task = {}
	kid.b = 0
	t.check(s.orders.free_pick(s.colony, kid) == false, "free_pick took a child")
	var n_child: int = s.orders.idle_count(s.colony)
	kid.ls = Families.ADULT
	var n_adult: int = s.orders.idle_count(s.colony)
	kid.ls = Families.CHILD
	t.check(n_adult == n_child + 1, "idle_count counts the child (as a child %d, as an adult %d)" % [n_child, n_adult])

## Lane integ3 (d) + (c): orders with open areas, ground piles (hauling), map fog and civ life together: two runs
## of the same game and commands stay identical (state hash + civs' save incl. "life"); a save taken mid-run
## (keys "orders" with areas, "explore", "ground", "civs" with "life") loads and runs on identically.
func test_integ3_merged_state_deterministic_and_saves(t) -> void:
	var runs: Array = []
	for k in 2:
		var r := _open_sim("clear")
		runs.append(r[0])
	var s = runs[0]
	var o = runs[1]
	var life0 = JSON.stringify(s.civs.to_save().get("life"))
	var due0: int = s.civs.next_due
	for i in 600:
		s.step(); o.step()
	t.check(s.state_hash() == o.state_hash(), "two identical runs differ after 600 ticks")
	t.check(not s.colony.ground.is_empty() or s.colony.stock[R.LOGS] > 0, "no ground / logs activity (test setup)")
	var d = JSON.parse_string(JSON.stringify(s.to_dict()))
	for key in ["orders", "explore", "ground", "civs"]:
		t.check(d.has(key), "save has no '%s' key" % key)
	t.check(typeof(d.get("civs")) == TYPE_DICTIONARY and d.civs.has("life"), "civs save has no 'life'")
	t.check(typeof(d.get("orders")) == TYPE_DICTIONARY and not JSON.stringify(d.orders).is_empty() and s.orders.areas.size() <= 1, "orders save")
	var l = Sim.new()
	l.from_dict(d)
	t.check(l.state_hash() == s.state_hash(), "state hash differs right after load")
	var stepped: bool = due0 <= int(s.tick)
	var target: int = maxi(s.tick + 300, mini(s.civs.next_due + 2, s.tick + 20000))
	while s.tick < target:
		s.step(); o.step(); l.step()
		stepped = stepped or s.civs.next_due != due0
	t.check(s.state_hash() == o.state_hash() and l.state_hash() == s.state_hash(), "runs diverged by tick %d (two runs / loaded)" % s.tick)
	var cs := JSON.stringify(s.civs.to_save())
	t.check(cs == JSON.stringify(o.civs.to_save()) and cs == JSON.stringify(l.civs.to_save()), "civs (with life) differ between runs / after load")
	t.check(stepped and JSON.stringify(s.civs.to_save().get("life")) != life0, "civ life never stepped in the run (test setup: due %d, tick %d)" % [due0, s.tick])

## Lane integ3: three 64 x 64 areas made in one tick list their tiles over a few ticks (SCAN_TILES a tick), end with
## exactly the one-shot scan's lists, and a save taken mid-listing loads and finishes the same.
func test_integ3_big_areas_listed_over_ticks(t) -> void:
	var s = _new_sim()
	var h: Vector2i = s.colony.home
	var cs := Defs.CHUNK_SIZE
	var rects: Array = []
	for i in 3:
		var x0 := posmod(h.x - 96 + i * 64, Defs.WORLD_W)
		var y0 := clampi(h.y - 32, 0, Defs.WORLD_H - 64)
		rects.append(Vector2i(x0, y0))
		for cy in range(y0 / cs, (y0 + 63) / cs + 1):
			for cx in range(x0 / cs, (x0 + 63) / cs + 1):
				s.explore.masks[cy * Defs.WORLD_WIDTH_CHUNKS + posmod(cx, Defs.WORLD_WIDTH_CHUNKS)] = -1
		s.enqueue(Orders.cmd_area(s.tick, ["chop", "mine", "clear"][i], x0, y0, x0 + 63, y0 + 63))
	for i in 3:
		s.enqueue(Orders.cmd_edit(s.tick, "area_pause", i + 1, 1))   # (nobody takes a tile: the lists stay whole)
	s.step()
	t.check(s.orders.scan_spent <= Orders.SCAN_TILES, "the creation tick scanned %d tiles (cap %d)" % [s.orders.scan_spent, Orders.SCAN_TILES])
	var listing := 0
	for id in s.orders.areas:
		if s.orders.areas[id].has("sy"):
			listing += 1
	t.check(listing >= 2, "big areas were listed in one tick (%d still listing)" % listing)
	var d = JSON.parse_string(JSON.stringify(s.to_dict()))
	var l = Sim.new()
	l.from_dict(d)
	var n := 0
	while n < 20 and (s.orders._scanning or l.orders._scanning):
		s.step(); l.step()
		n += 1
	t.check(not s.orders._scanning and n <= 7, "listing took %d more ticks" % n)
	t.check(l.state_hash() == s.state_hash(), "a game saved mid-listing finished differently")
	for i in 3:
		var ar: Dictionary = s.orders.areas.get(i + 1, {})
		var want := Orders._scan(s.colony, rects[i].x, rects[i].y, 64, 64, ["chop", "mine", "clear"][i], s.explore, {})
		t.check(not ar.is_empty() and ar.left == want and not ar.has("sy") and not ar.has("why"), "area %d list differs from a one-shot scan (%d vs %d tiles)" % [i + 1, ar.get("left", []).size(), want.size()])
