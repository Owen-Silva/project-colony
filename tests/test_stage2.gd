extends RefCounted
## Stage 2 sim tests (auto-discovered by tests/run_tests.gd): housing + population growth,
## ranching, the bread / cloth / cut-stone chains, the hero pack, deconstruct, console cheats,
## the building catalog, saves v4 (+ v3 migration), determinism, and the per-tick cost at a
## population of 60. Pure sim (no scene). Files: user://test_stage2_*.json only.

const Defs = preload("res://sim/defs.gd")
const Skies = preload("res://tests/sky.gd")
const Sim = preload("res://sim/sim.gd")
const Colony = preload("res://sim/colony.gd")
const Commands = preload("res://sim/commands.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const R = Defs.Res

const SEED := 424242

# --- Helpers -------------------------------------------------------------------------------

func _sim(diff: int = Defs.Difficulty.PEACEFUL):
	var s = Sim.new()
	s.new_game(SEED)
	s.enqueue(Commands.set_difficulty(0, diff))
	s.step()
	return s

func _steps(s, n: int) -> void:
	for i in n:
		s.step()

## Top-left tile near `near` (or, if crowded, near a few points around it) where `kind` fits
## with a free walkway ring around it.
func _spot(s, kind: String, near: Vector2i) -> Vector2i:
	for c in [Vector2i.ZERO, Vector2i(24, 0), Vector2i(-24, 0), Vector2i(0, 24), Vector2i(0, -24)]:
		var p := _spot_at(s, kind, near + c)
		if p.x != -1:
			return p
	return Vector2i(-1, -1)

func _spot_at(s, kind: String, near: Vector2i) -> Vector2i:
	var sz: Vector2i = Defs.BUILDINGS[kind].size
	for off: Vector2i in Colony._rings(20):
		var x: int = near.x + off.x
		var y: int = near.y + off.y
		if s.placement_error(kind, x, y) != "":
			continue
		var ok := true
		for oy in range(-1, sz.y + 1):
			for ox in range(-1, sz.x + 1):
				if not s.world.passable(x + ox, y + oy):
					ok = false
		if ok:
			return Vector2i(posmod(x, Defs.WORLD_W), y)
	return Vector2i(-1, -1)

## Place through a command; optionally finish at once. Returns the id (0 if it failed).
func _build(t, s, kind: String, finish: bool = true, near = null) -> int:
	var p := _spot(s, kind, s.colony.home if near == null else near)
	t.check(p.x != -1, "no spot for %s" % kind)
	var id: int = s.colony.next_id
	s.enqueue(Commands.place(s.tick, kind, p.x, p.y))
	s.step()
	var b = s.colony.building(id)
	t.check(b != null and b.kind == kind, "%s not placed" % kind)
	if b == null:
		return 0
	if finish:
		s.colony.debug_complete(id)
	return id

func _cheat(s, name: String, args: Array = []) -> void:
	s.enqueue(Commands.cheat(s.tick, name, args))
	s.step()

func _staff(s, id: int, n: int) -> void:
	s.enqueue(Commands.set_workers(s.tick, id, n))
	s.step()

## Keep it daytime (work stops at night) while running n ticks.
func _run_day(s, n: int) -> void:
	var left := n
	while left > 0:
		if s.day_time > Defs.NIGHT_START - Defs.DUSK_CALL - 3000:
			s.enqueue(Commands.cheat(s.tick, "time_set", ["day"]))
		var k := mini(left, 1000)
		_steps(s, k)
		left -= k

func _hero_next_to(s, id: int) -> void:
	var b = s.colony.building(id)
	var p := Vector2i(posmod(b.x - 1, Defs.WORLD_W), b.y)
	s.hero_x = p.x * Defs.SUB + Defs.SUB / 2
	s.hero_y = p.y * Defs.SUB + Defs.SUB / 2
	s.prev_x = s.hero_x
	s.prev_y = s.hero_y

# --- Catalog -------------------------------------------------------------------------------

func test_stage2_catalog_covers_every_building(t) -> void:
	var cat: Array = Defs.catalog()
	var ids := {}
	for e in cat:
		for k in ["id", "name", "category", "cost", "size", "desc"]:
			t.check(e.has(k), "catalog entry %s lacks %s" % [e.get("id", "?"), k])
		t.check(e.keys().size() == 6, "catalog entry %s has extra keys %s" % [e.id, e.keys()])
		t.check(typeof(e.cost) == TYPE_DICTIONARY and typeof(e.size) == TYPE_VECTOR2I, "%s: cost/size types" % e.id)
		t.check(String(e.desc) != "" and String(e.category) != "", "%s: empty desc/category" % e.id)
		ids[e.id] = e
		var d: Dictionary = Defs.BUILDINGS[e.id]
		for r in Defs.RES_COUNT:
			t.check(int(e.cost.get(Defs.RES_IDS[r], 0)) == int(d.cost[r]), "%s: catalog cost of %s" % [e.id, Defs.RES_IDS[r]])
	for kind in Defs.BUILDINGS:
		var d: Dictionary = Defs.BUILDINGS[kind]
		t.check(d.cost.size() == Defs.RES_COUNT, "%s cost array is %d long" % [kind, d.cost.size()])
		if d.get("buildable", true):
			t.check(ids.has(kind), "buildable %s missing from the catalog" % kind)
		else:
			t.check(not ids.has(kind), "unbuildable %s is in the catalog" % kind)
	t.check(cat.size() == Defs.BUILD_ORDER.size(), "catalog %d entries, BUILD_ORDER %d" % [cat.size(), Defs.BUILD_ORDER.size()])
	# Some stage 2 buildings must need the new chains.
	var needs_chain := 0
	for e in cat:
		if e.cost.has("cloth") or e.cost.has("cut_stone"):
			needs_chain += 1
	t.check(needs_chain >= 2, "only %d buildings cost cloth/cut stone" % needs_chain)
	t.check(Defs.RES_NAMES.size() == Defs.RES_COUNT and Defs.RES_IDS.size() == Defs.RES_COUNT \
		and Defs.MEAL_VALUE.size() == Defs.RES_COUNT and Defs.START_STOCK.size() == Defs.RES_COUNT, "Res tables lengths")
	t.check(Defs.res_index("cut stone") == R.CUT_STONE and Defs.res_index("CUT_STONE") == R.CUT_STONE \
		and Defs.res_index(3) == R.PLANKS and Defs.res_index("nope") == -1, "res_index parsing")

# --- Housing and growth ----------------------------------------------------------------------

func test_stage2_growth_needs_housing_and_food(t) -> void:
	var s = _sim(Defs.Difficulty.PEACEFUL)
	s.civs.life.frontier = false     # lane civlife: natural growth only; a thriving colony also draws frontier migrants (test_civlife)
	var c = s.colony
	_build(t, s, "storage")
	var secs: int = Defs.GROWTH_SECONDS[Defs.Difficulty.PEACEFUL]
	# 1. Food but no free beds (no housing at all): nobody arrives.
	_cheat(s, "give", ["bread", 60])
	_run_day(s, (secs + 10) * Defs.TICK_RATE)
	t.check(c.population() == Defs.START_COLONISTS, "grew with no housing: %d" % c.population())
	t.check(c.growth_eta() == -1, "growth_eta should be -1 without beds")
	# 2. Beds but no food: nobody arrives.
	_build(t, s, "house")
	_build(t, s, "house")
	t.check(c.housing_capacity() == 2 * int(Defs.BUILDINGS.house.beds), "housing %d" % c.housing_capacity())
	for r in Defs.FOOD_EAT_ORDER:
		c.stock[r] = 0
	c.meal_credit = 0
	_run_day(s, (secs + 10) * Defs.TICK_RATE)
	t.check(c.population() == Defs.START_COLONISTS, "grew with no food: %d" % c.population())
	# 3. Beds + spare food: one settler per GROWTH_SECONDS, until the beds are full.
	_cheat(s, "give", ["bread", 100])
	for i in 60:                             # eat back to hunger 0
		if c.hunger == 0:
			break
		_run_day(s, 300)
	t.check(c.hunger == 0, "still hungry: %d" % c.hunger)
	var pop0: int = c.population()
	var eta: int = c.growth_eta()            # simfix2: growth is in points (hybrid rate), eta in seconds
	t.check(eta >= 0 and eta <= secs, "growth eta %d with a surplus (<= %d s)" % [eta, secs])
	_run_day(s, (eta + 2) * Defs.TICK_RATE)
	t.check(c.population() == pop0 + 1, "one settler expected after %d s: %d -> %d" % [secs, pop0, c.population()])
	_cheat(s, "give", ["bread", 100])
	_run_day(s, (c.housing_capacity() - c.population() + 1) * (secs + 1) * Defs.TICK_RATE)
	t.check(c.population() == c.housing_capacity(), "should fill the beds: pop %d, beds %d" % [c.population(), c.housing_capacity()])

func test_stage2_houses_shelter_at_night(t) -> void:
	var s = _sim(Defs.Difficulty.CHILL)
	var c = s.colony
	_build(t, s, "house")
	_build(t, s, "shelter")
	c.add_colonists(5)                     # 10 colonists, 6 + 4 beds
	_cheat(s, "time_set", ["night"])
	_steps(s, 900)
	t.check(c.sheltered_count() == 10, "inside %d of 10 (house + shelter beds)" % c.sheltered_count())
	t.check(c.shelter_capacity() == 10, "shelter capacity %d" % c.shelter_capacity())

# --- Production chains ---------------------------------------------------------------------------

## A recipe building fed from storage (given inputs) turns them into its output by itself.
func _chain(t, kind: String, r_in: int, r_out: int) -> void:
	var s = _sim()
	var c = s.colony
	_build(t, s, "storage")
	var id := _build(t, s, kind)
	_staff(s, id, 2)
	_cheat(s, "give", [Defs.RES_IDS[r_in], 40])
	var in0: int = _total(s, r_in, id)
	_run_day(s, 3000)
	t.check(c.produced[r_out] > 0, "%s made no %s" % [kind, Defs.RES_NAMES[r_out]])
	t.check(c.stock[r_out] > 0, "%s: no %s reached storage (out %s)" % [kind, Defs.RES_NAMES[r_out], c.building(id).out])
	t.check(c.stock[r_in] < in0, "%s used no %s" % [kind, Defs.RES_NAMES[r_in]])
	var rc: Dictionary = Defs.BUILDINGS[kind].recipe
	var used: int = in0 - _total(s, r_in, id)          # consumed by finished batches only
	t.check(c.produced[r_out] * int(rc.in_n) == used * int(rc.out_n), "%s ratio: used %d made %d" % [kind, used, c.produced[r_out]])

func test_stage2_mill_makes_flour(t) -> void:
	_chain(t, "mill", R.WHEAT, R.FLOUR)

func test_stage2_bakery_makes_bread(t) -> void:
	_chain(t, "bakery", R.FLOUR, R.BREAD)

func test_stage2_weaver_makes_cloth(t) -> void:
	_chain(t, "weaver", R.WOOL, R.CLOTH)

func test_stage2_mason_makes_cut_stone(t) -> void:
	_chain(t, "mason", R.STONE, R.CUT_STONE)

## Full bread chain: the farm grows wheat once a mill and a bakery are staffed; bread comes out.
func test_stage2_bread_chain_from_the_farm(t) -> void:
	var s = _sim()
	var c = s.colony
	c.add_colonists(6)
	_build(t, s, "storage")
	var farm := _build(t, s, "farm")
	var mill := _build(t, s, "mill")
	var bakery := _build(t, s, "bakery")
	_staff(s, farm, 2)
	t.check(not c.grows_wheat(), "wheat before the mill/bakery are staffed")
	_staff(s, mill, 2)
	_staff(s, bakery, 2)
	t.check(c.grows_wheat(), "no wheat with a staffed mill + bakery")
	var food0: int = c.produced[R.FOOD]
	for i in 14:
		_run_day(s, 1000)
		if c.produced[R.BREAD] > 0:
			break
	t.check(c.produced[R.WHEAT] > 0, "farm grew no wheat")
	t.check(c.produced[R.FLOUR] > 0, "no flour from farm wheat")
	t.check(c.produced[R.BREAD] > 0, "no bread from farm wheat (wheat %d flour %d)" % [c.produced[R.WHEAT], c.produced[R.FLOUR]])
	t.check(c.produced[R.FOOD] == food0, "farm grew plain food while the bread chain was staffed")

## Bread and meat feed more than berries.
func test_stage2_bread_and_meat_fill_more(t) -> void:
	var s = _sim()
	var c = s.colony
	for r in [R.BREAD, R.MEAT, R.FOOD]:
		for k in Defs.FOOD_EAT_ORDER:
			c.stock[k] = 0
		c.stock[r] = 2
		c.meal_credit = 0
		c.hunger = 0
		var meals := 0
		for i in 20:
			c.eat_timer = 1
			c._tick_food()               # one meal time
			if c.hunger > 0:
				break
			meals += 1
		t.check(meals == 2 * Defs.MEAL_VALUE[r], "2 %s fed %d meals, want %d" % [Defs.RES_NAMES[r], meals, 2 * Defs.MEAL_VALUE[r]])
	t.check(Defs.MEAL_VALUE[R.MEAT] > Defs.MEAL_VALUE[R.FOOD] and Defs.MEAL_VALUE[R.BREAD] > Defs.MEAL_VALUE[R.FOOD], "meal values")

# --- Ranching ----------------------------------------------------------------------------------

func _ranch_run(t, ticks: int) -> Array:
	var s = _sim()
	var c = s.colony
	_build(t, s, "storage")
	var id := _build(t, s, "ranch")
	var b = c.building(id)
	# A herd of wild grazers a few tiles from the ranch.
	var made := 0
	for off: Vector2i in Colony._rings(9):
		var p := Vector2i(posmod(b.x + off.x, Defs.WORLD_W), b.y + off.y)
		if made < 5 and maxi(absi(off.x), absi(off.y)) >= 5 and s.world.passable(p.x, p.y) and (off.x + off.y) % 3 == 0:
			s.creatures.spawn(Defs.Creature.GRAZER, p)
			made += 1
	_staff(s, id, 2)
	var seen_capture := 0
	for i in ticks / 500:
		_run_day(s, 500)
		seen_capture = maxi(seen_capture, b.herd)
	return [s.state_hash(), b.herd, seen_capture, c.produced[R.WOOL], c.produced[R.MEAT], s, id]

func test_stage2_ranch_captures_breeds_deterministically(t) -> void:
	var a := _ranch_run(t, 9000)
	var b := _ranch_run(t, 9000)
	t.check(a[0] == b[0] and a[1] == b[1], "ranch runs diverged: herd %d vs %d" % [a[1], b[1]])
	t.check(a[2] >= Defs.RANCH_CAPTURE_UNTIL, "workers penned only %d grazers" % a[2])
	t.check(a[3] > 0, "no wool sheared")
	# Breeding math: 4 sheep = 2 pairs -> one lamb per BREED_SECONDS / 2 s (no RNG).
	var s = a[5]
	var r = s.colony.building(a[6])
	s.enqueue(Commands.set_workers(s.tick, r.id, 0))
	s.step()
	r.herd = 4
	r.herd_inc = 0
	r.breed = 0
	_steps(s, (Defs.BREED_SECONDS / 2) * Defs.TICK_RATE + Defs.TICK_RATE)
	t.check(r.herd == 5, "4 sheep after %d s: %d (want 5)" % [Defs.BREED_SECONDS / 2, r.herd])
	# A crowded pen gets butchered for meat once staffed.
	r.herd = Defs.RANCH_BUTCHER_AT
	r.fleece = 0
	var meat0: int = s.colony.produced[R.MEAT]
	s.enqueue(Commands.set_workers(s.tick, r.id, 1))
	_run_day(s, 900)
	t.check(s.colony.produced[R.MEAT] - meat0 >= Defs.MEAT_PER_SHEEP, "no meat from a full pen")
	t.check(r.herd < Defs.RANCH_BUTCHER_AT, "pen not thinned: %d" % r.herd)

# --- Hero pack -----------------------------------------------------------------------------------

func _tree_next_to_hero(s) -> Vector2i:
	var h: Vector2i = s.hero_tile()
	for off: Vector2i in Colony._rings(20):
		var p := Vector2i(posmod(h.x + off.x, Defs.WORLD_W), h.y + off.y)
		if s.world.tile(p.x, p.y) == Defs.Terrain.FOREST and not s.world.blocked.has(Defs.tkey(p.x, p.y)):
			for n: Vector2i in [Vector2i(-1, 0), Vector2i(1, 0), Vector2i(0, -1), Vector2i(0, 1)]:
				var q := Vector2i(posmod(p.x + n.x, Defs.WORLD_W), p.y + n.y)
				if s.hero_free(q.x * Defs.SUB + Defs.SUB / 2, q.y * Defs.SUB + Defs.SUB / 2):
					s.hero_x = q.x * Defs.SUB + Defs.SUB / 2
					s.hero_y = q.y * Defs.SUB + Defs.SUB / 2
					return p
	return Vector2i(-1, -1)

func test_stage2_pack_limit_holds(t) -> void:
	var s = _sim()
	t.check(s.pack_limit() == Defs.HERO_PACK_LIMIT and s.pack_total() == 0, "fresh pack")
	s.pack_add(R.STONE, s.pack_limit() - 1)       # 39 of 40
	var tree := _tree_next_to_hero(s)
	t.check(tree.x != -1, "no tree")
	var stock0: int = s.colony.stock[R.LOGS]
	s.enqueue(Commands.gather(s.tick, tree.x, tree.y))
	_steps(s, Defs.HERO_WORK_TICKS + 2)
	t.check(s.pack_total() == s.pack_limit(), "pack %d, limit %d" % [s.pack_total(), s.pack_limit()])
	t.check(s.pack_count(R.LOGS) == 1, "logs in pack %d (only 1 fit)" % s.pack_count(R.LOGS))
	t.check(s.colony.stock[R.LOGS] == stock0, "overflow went to storage")
	# Full: gathering is refused and the tile is left alone.
	var tree2 := _tree_next_to_hero(s)
	s.enqueue(Commands.gather(s.tick, tree2.x, tree2.y))
	_steps(s, Defs.HERO_WORK_TICKS + 2)
	t.check(s.world.tile(tree2.x, tree2.y) == Defs.Terrain.FOREST, "gathered with a full pack")
	t.check(s.pack_total() == s.pack_limit(), "pack over the limit: %d" % s.pack_total())
	var msg := false
	for e in s.events:
		msg = msg or String(e).begins_with("Pack full")
	t.check(msg, "no 'Pack full' message")
	t.check(s.pack_add(R.LOGS, 5) == 0, "pack_add past the limit")

func test_stage2_pack_deposit_withdraw_exact(t) -> void:
	var s = _sim()
	var c = s.colony
	var crate: int = c.buildings[0].id
	_hero_next_to(s, crate)
	s.pack_add(R.LOGS, 10)
	s.pack_add(R.STONE, 6)
	var logs0: int = c.stock[R.LOGS]
	var stone0: int = c.stock[R.STONE]
	s.enqueue(Commands.pack_deposit(s.tick, crate, "logs", 4))
	s.step()
	t.check(s.pack_count(R.LOGS) == 6 and c.stock[R.LOGS] == logs0 + 4, "deposit 4 logs: pack %d stock %d" % [s.pack_count(R.LOGS), c.stock[R.LOGS]])
	s.enqueue(Commands.pack_deposit(s.tick, crate, "logs", -1))
	s.step()
	t.check(s.pack_count(R.LOGS) == 0 and c.stock[R.LOGS] == logs0 + 10 and not s.pack.has("logs"), "deposit all logs")
	s.enqueue(Commands.pack_withdraw(s.tick, crate, "food", 7))
	s.step()
	t.check(s.pack_count(R.FOOD) == 7, "withdraw 7 food: %d" % s.pack_count(R.FOOD))
	s.enqueue(Commands.pack_deposit(s.tick, crate, "", -1))
	s.step()
	t.check(s.pack_total() == 0 and c.stock[R.STONE] == stone0 + 6, "deposit everything: pack %s" % [s.pack])
	# Withdraw more than fits: capped at the limit.
	c.stock[R.LOGS] = 100
	s.enqueue(Commands.pack_withdraw(s.tick, crate, "logs", -1))
	s.step()
	t.check(s.pack_total() == s.pack_limit() and c.stock[R.LOGS] == 100 - s.pack_limit(), "withdraw all: pack %d stock %d" % [s.pack_total(), c.stock[R.LOGS]])
	# Too far away: nothing moves.
	s.hero_x = posmod(s.hero_x + (Defs.HERO_USE_REACH + 4) * Defs.SUB, Defs.WORLD_W_SUB)
	s.enqueue(Commands.pack_deposit(s.tick, crate, "", -1))
	s.step()
	t.check(s.pack_total() == s.pack_limit(), "deposited from out of reach")
	# Storage nearly full: only what fits goes in; the rest stays in the pack.
	_hero_next_to(s, crate)
	# QA-2 (simfix2): the pack fills room_for(r), so the colony's food room stays free of logs.
	var free: int = c.room_for(R.LOGS)
	c.stock[R.STONE] += free - 5
	s.enqueue(Commands.pack_deposit(s.tick, crate, "logs", -1))
	s.step()
	t.check(s.pack_count(R.LOGS) == s.pack_limit() - 5 and c.room_for(R.LOGS) == 0, "partial deposit: pack %d room %d" % [s.pack_count(R.LOGS), c.room_for(R.LOGS)])
	t.check(c.room_for(R.FOOD) > 0, "pack deposit filled the food room")
	# The command shapes are the contract.
	t.check(Commands.pack_deposit(3, 9, "", -1) == {"type": "pack_deposit", "tick": 3, "storage_id": 9, "res": "", "n": -1}, "pack_deposit shape")
	t.check(Commands.pack_withdraw(3, 9, "wool", 2) == {"type": "pack_withdraw", "tick": 3, "storage_id": 9, "res": "wool", "n": 2}, "pack_withdraw shape")
	t.check(Commands.deconstruct(3, 9) == {"type": "deconstruct", "tick": 3, "id": 9}, "deconstruct shape")
	t.check(Commands.cheat(3, "give", ["logs", 5]) == {"type": "cheat", "tick": 3, "name": "give", "args": ["logs", 5]}, "cheat shape")

# --- Deconstruct --------------------------------------------------------------------------------

func test_stage2_deconstruct_refunds(t) -> void:
	var s = _sim()
	var c = s.colony
	_build(t, s, "storage")
	var id := _build(t, s, "sawmill")
	_staff(s, id, 2)
	var b = c.building(id)
	b.inp[R.LOGS] += 3
	b.out[R.PLANKS] += 4
	var before := [_total(s, R.LOGS, id), _total(s, R.STONE, id), _total(s, R.PLANKS, id)]
	var fp: Array = c.footprint(b)
	var idle0: int = c.idle_count()
	s.enqueue(Commands.deconstruct(s.tick, id))
	s.step()
	t.check(c.building(id) == null, "sawmill still there")
	var cost: Array = Defs.BUILDINGS.sawmill.cost
	var after := [_total(s, R.LOGS, id), _total(s, R.STONE, id), _total(s, R.PLANKS, id)]
	t.check(after[0] == before[0] + cost[R.LOGS] and after[1] == before[1] + cost[R.STONE] and after[2] == before[2] + cost[R.PLANKS],
		"refund (goods conserved + build cost back): %s -> %s" % [before, after])
	t.check(c.stock[R.PLANKS] >= 4 and c.stock[R.LOGS] >= cost[R.LOGS] + 3, "buffers/cost not in storage: %s" % [c.stock])
	t.check(c.idle_count() == idle0 + 2, "workers not freed: idle %d -> %d" % [idle0, c.idle_count()])
	var unblocked := true
	for k in fp:
		unblocked = unblocked and not s.world.blocked.has(k)
	t.check(unblocked, "footprint still blocked")
	# A construction site: deconstruct = cancel (full refund of what was delivered).
	var logs1: int = c.stock[R.LOGS]
	var site := _build(t, s, "house", false)
	c.building(site).delivered[R.LOGS] = 4
	c.stock[R.LOGS] -= 4
	s.enqueue(Commands.deconstruct(s.tick, site))
	s.step()
	t.check(c.building(site) == null and c.stock[R.LOGS] == logs1, "site deconstruct refund: %d vs %d" % [c.stock[R.LOGS], logs1])
	# The crate stays.
	var crate: int = c.buildings[0].id
	s.enqueue(Commands.deconstruct(s.tick, crate))
	s.step()
	t.check(c.building(crate) != null, "the crate was removed")
	# A ranch lets its sheep go.
	var rid := _build(t, s, "ranch")
	c.building(rid).herd = 3
	var g0: int = s.creatures.count(Defs.Creature.GRAZER)
	s.enqueue(Commands.deconstruct(s.tick, rid))
	s.step()
	t.check(s.creatures.count(Defs.Creature.GRAZER) == g0 + 3, "penned sheep not released: %d -> %d" % [g0, s.creatures.count(Defs.Creature.GRAZER)])

## Every unit of resource r: storage + carried + building `id`'s buffers + a batch being worked.
func _total(s, r: int, id: int) -> int:
	var c = s.colony
	var n: int = c.stock[r]
	var b = c.building(id)
	for a in c.agents:
		if a.carry == r:
			n += a.amt
		if b != null and a.task.get("k", "") == "mill" and int(a.task.get("b", 0)) == id and a.task.get("w", false) \
				and int(Defs.BUILDINGS[b.kind].recipe["in"]) == r:
			n += int(Defs.BUILDINGS[b.kind].recipe.in_n)
	if b != null:
		n += b.inp[r] + b.out[r]
	return n

# --- Cheats ---------------------------------------------------------------------------------------

func test_stage2_cheats(t) -> void:
	Skies.both(func(live): _stage2_cheats(t, live))

func _stage2_cheats(t, live: bool) -> void:
	var s = _sim(Defs.Difficulty.CHILL)
	var c = s.colony
	_cheat(s, "time_set", ["night"])
	t.check(s.is_night(), "time_set night")
	_cheat(s, "time_set", ["day"])
	t.check(not s.is_night() and Skies.hour(s) <= Defs.START_DAY_TIME + 1, "time_set day: %d" % Skies.hour(s))
	_cheat(s, "time_set", [3000.0])               # JSON-style float arg
	t.check(Skies.hour(s) == 3001, "time_set ticks: %d" % Skies.hour(s))
	_cheat(s, "weather", ["storm", 20])
	t.check(Skies.stormy(s) and (live or s.storm_t <= 20 * Defs.TICK_RATE), "weather storm: %d" % s.storm_t)
	_cheat(s, "weather", ["clear"])
	t.check(not Skies.stormy(s) and (live or s.storm_next > s.tick), "weather clear")
	var w0: int = c.stock[R.WOOL]
	_cheat(s, "give", ["wool", 12])
	t.check(c.stock[R.WOOL] == w0 + 12, "give wool: %d" % c.stock[R.WOOL])
	_cheat(s, "give", ["cut stone", 100000])
	t.check(c.room_for(R.CUT_STONE) == 0 and c.stock_total() <= c.capacity(), "give is capped by storage (QA-2: up to the food room)")
	var cs0: int = c.stock[R.CUT_STONE]
	_cheat(s, "give", ["cut_stone", -5])
	t.check(c.stock[R.CUT_STONE] == cs0 - 5, "negative give removes")
	var h: Vector2i = s.hero_tile()
	var to := Vector2i(h.x + 40, h.y)
	_cheat(s, "tp", [to.x, to.y])
	t.check(Defs.tile_dist(s.hero_tile(), to) <= 8 and s.hero_free(s.hero_x, s.hero_y), "tp: at %s, wanted %s" % [s.hero_tile(), to])
	var id0: int = s.creatures.next_id
	_cheat(s, "spawn", ["grazer", 3])
	for i in 3:
		var g = s.creatures.by_id(id0 + i)
		t.check(g != null and g.k == Defs.Creature.GRAZER, "spawn grazer 3: #%d missing" % i)
	var id1: int = s.creatures.next_id
	_cheat(s, "spawn", ["stalker"])
	var st = s.creatures.by_id(id1)
	t.check(st != null and st.k == Defs.Creature.STALKER, "spawn stalker")
	_cheat(s, "difficulty", ["hard"])
	t.check(s.difficulty == Defs.Difficulty.HARD and c.difficulty == Defs.Difficulty.HARD, "difficulty hard")
	_cheat(s, "speed", [3])
	t.check(s.speed == 3, "speed 3")
	_cheat(s, "speed", [9])
	t.check(s.speed == 3, "speed 9 should be refused")
	_cheat(s, "nonsense", [])
	t.check(s.events.has("Unknown command: nonsense"), "unknown cheat message")

# --- Saves ----------------------------------------------------------------------------------------

func _stage2_colony(t):
	var s = _sim(Defs.Difficulty.CHILL)
	var c = s.colony
	_build(t, s, "storage")
	_build(t, s, "house")
	var rid := _build(t, s, "ranch")
	c.building(rid).herd = 5
	c.building(rid).fleece = 2
	var mid := _build(t, s, "mason")
	_staff(s, mid, 1)
	_cheat(s, "give", ["stone", 30])
	s.pack_add(R.WOOL, 3)
	s.pack_add(R.MEAT, 4)
	c.meal_credit = 1
	_steps(s, 300)
	s.enqueue(Commands.cheat(s.tick + 50, "give", ["cloth", 2]))   # still queued when saved
	return s

func test_stage2_save_roundtrip(t) -> void:
	Skies.both(func(live): _stage2_save_roundtrip(t, live))

func _stage2_save_roundtrip(t, live: bool) -> void:
	var a = _stage2_colony(t)
	var path := "user://test_stage2_save.json"
	t.check(SaveSystem.save_file(path, a, 1) == "", "save failed")
	t.check(_has_version(FileAccess.get_file_as_string(path), Skies.save_version(live)), "not a current-version save")   # s3sim: v5
	var b = Sim.new()
	t.check(SaveSystem.load_file(path, b) == "", "load failed")
	t.check(a.state_hash() == b.state_hash(), "state differs right after load")
	t.check(b.pack_count(R.WOOL) == 3 and b.pack_count(R.MEAT) == 4, "pack lost: %s" % [b.pack])
	_steps(a, 600)
	_steps(b, 600)
	t.check(a.state_hash() == b.state_hash(), "loaded game diverged")
	t.check(b.colony.stock[R.CLOTH] >= 2, "queued cheat lost")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))

## A v3 save (stage 1B: 4 resources, no pack) loads: arrays padded, pack empty, runs on.
func test_stage2_migrates_v3_saves(t) -> void:
	Skies.under(false, func(_live): _stage2_migrates_v3_saves(t))   # such a save is older than the sun and the weather

func _stage2_migrates_v3_saves(t) -> void:
	var s = _sim(Defs.Difficulty.CHILL)
	var c = s.colony
	_build(t, s, "storage")
	var saw := _build(t, s, "sawmill")
	_staff(s, saw, 2)
	_steps(s, 600)
	var d: Dictionary = JSON.parse_string(SaveSystem.to_json(s, 1))
	# Turn it into what stage 1B wrote.
	d["version"] = 3
	var sd: Dictionary = d["sim"]
	sd.erase("pack")
	var cd: Dictionary = sd["colony"]
	cd.erase("growth")
	cd.erase("meal_credit")
	for k in ["stock", "stock_reserved", "produced"]:
		cd[k] = (cd[k] as Array).slice(0, 4)
	for b in cd["buildings"]:
		for f in ["delivered", "incoming", "out", "out_res", "inp", "inp_inc"]:
			b[f] = (b[f] as Array).slice(0, 4)
	for cr in sd["creatures"]["list"]:
		cr.erase("held")
	var path := "user://test_stage2_v3.json"
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(JSON.stringify(d))
	f.close()
	var b = Sim.new()
	t.check(SaveSystem.load_file(path, b) == "", "v3 load failed")
	t.check(b.colony.stock.size() == Defs.RES_COUNT and b.colony.stock_reserved.size() == Defs.RES_COUNT, "stock not padded")
	for bb in b.colony.buildings:
		t.check(bb.out.size() == Defs.RES_COUNT and bb.inp_inc.size() == Defs.RES_COUNT, "%s arrays not padded" % bb.kind)
	t.check(b.pack.is_empty(), "v3 pack should be empty")
	t.check(b.colony.stock[R.PLANKS] == c.stock[R.PLANKS] and b.colony.population() == c.population(), "v3 colony changed")
	var p0: int = b.colony.produced[R.PLANKS]
	_steps(b, 900)
	t.check(b.colony.produced[R.PLANKS] > p0, "migrated sawmill stopped")
	var again := SaveSystem.to_json(b, 1)
	t.check(_has_version(again), "re-save is not the current version")   # s3sim: v5
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))

# --- Determinism ------------------------------------------------------------------------------------

func _script_run(t, extra: bool) -> int:
	var s = _sim(Defs.Difficulty.CHILL)
	var c = s.colony
	c.add_colonists(5)
	var h: Vector2i = c.home
	var p := _spot(s, "house", h)
	s.enqueue(Commands.place(s.tick + 10, "house", p.x, p.y))
	s.enqueue(Commands.cheat(s.tick + 20, "give", ["planks", 30]))
	s.enqueue(Commands.cheat(s.tick + 30, "spawn", ["grazer", 4]))
	var q := _spot(s, "ranch", Vector2i(h.x + 6, h.y + 6))
	s.enqueue(Commands.place(s.tick + 40, "ranch", q.x, q.y))
	s.enqueue(Commands.move(s.tick + 60, 1, 1))
	s.enqueue(Commands.move(s.tick + 160, 0, 0))
	var crate: int = c.buildings[0].id
	s.enqueue(Commands.pack_withdraw(s.tick + 170, crate, "logs", 6))
	s.enqueue(Commands.cheat(s.tick + 200, "weather", ["storm", 15]))
	if extra:
		s.enqueue(Commands.cheat(s.tick + 300, "give", ["wool", 1]))
	_steps(s, 3600)
	return s.state_hash()

func test_stage2_determinism(t) -> void:
	var a := _script_run(t, false)
	var b := _script_run(t, false)
	var x := _script_run(t, true)
	t.check(a == b, "same seed + commands gave different state hashes")
	t.check(a != x, "one extra command did not change the hash")

# --- Per-tick cost vs population ----------------------------------------------------------------------

## A busy colony of `pop`: every chain built and staffed, the rest idle. Returns [avg ms, worst ms].
func _pop_cost(t, pop: int) -> Array:
	var s = _sim(Defs.Difficulty.CHILL)
	var c = s.colony
	c.add_colonists(pop - c.population())
	for i in 2:
		_build(t, s, "warehouse")
	for k in ["storage", "woodcutter", "quarry", "forager", "farm", "ranch", "sawmill", "mill", "bakery", "weaver", "mason",
			"woodcutter", "quarry", "forager", "campfire", "campfire"]:
		var id := _build(t, s, k)
		if int(Defs.BUILDINGS[k].cap) > 0:
			_staff(s, id, 2)
	while c.housing_capacity() < pop:
		if _build(t, s, "stone_house") == 0:
			break
	for r in [R.LOGS, R.STONE, R.WHEAT, R.FLOUR, R.WOOL, R.BREAD]:
		c.deposit(r, 80)
	s.creatures.spawn(Defs.Creature.GRAZER, Vector2i(c.home.x + 10, c.home.y + 10))
	_steps(s, 900)                              # warm-up: everyone has a job / path
	var worst := 0
	var t0 := Time.get_ticks_usec()
	for i in 1800:
		var a := Time.get_ticks_usec()
		s.step()
		worst = maxi(worst, Time.get_ticks_usec() - a)
	var avg := float(Time.get_ticks_usec() - t0) / 1800.0 / 1000.0
	return [avg, worst / 1000.0, c.population()]

func test_stage2_pop_cost_flat(t) -> void:
	var r10 := _pop_cost(t, 10)
	var r30 := _pop_cost(t, 30)
	var r60 := _pop_cost(t, 60)
	print("  STAGE2 tick cost: pop %d avg %.3f ms worst %.2f ms | pop %d avg %.3f worst %.2f | pop %d avg %.3f worst %.2f" % [
		r10[2], r10[0], r10[1], r30[2], r30[0], r30[1], r60[2], r60[0], r60[1]])
	t.check(r60[2] == 60, "pop %d, wanted 60" % r60[2])
	# Generous bounds (wall clock on a busy laptop): a 30 Hz tick has 33 ms.
	t.check(r60[0] < 3.0, "pop 60 avg tick %.3f ms" % r60[0])
	t.check(r60[0] < maxf(0.5, r10[0] * 12.0), "cost grows faster than the population: %.3f vs %.3f ms" % [r60[0], r10[0]])

## The save text names the current version: its last key (sorted keys), pretty-printed ("version": N) or compact JSON.
static func _has_version(text: String, v: int = SaveSystem.SAVE_VERSION) -> bool:
	var tail := text.strip_edges().right(48).replace("\n", "").replace("\t", "").replace(" ", "")
	return tail.ends_with("\"version\":%d}" % v)
