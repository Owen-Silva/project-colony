extends RefCounted
## Lane simfix2 (QA-2 sim fixes, 12-05). One test per fix; each was run once against the unpatched
## tree (4a7eadc) and failed there (see the lane report).

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Colony = preload("res://sim/colony.gd")
const Commands = preload("res://sim/commands.gd")
const Creatures = preload("res://sim/creatures.gd")
const R = Defs.Res
const T = Defs.Terrain

const SEED := 424242

func _sim(diff: int = Defs.Difficulty.CHILL, sd: int = SEED):
	var s = Sim.new()
	s.new_game(sd)
	s.enqueue(Commands.set_difficulty(0, diff))
	s.step()
	return s

func _steps(s, n: int) -> void:
	for i in n:
		s.step()

func _cheat(s, name: String, args: Array = []) -> void:
	s.enqueue(Commands.cheat(s.tick, name, args))
	s.step()

func _events(s) -> String:
	return " | ".join(s.events) + " | " + " | ".join(s.colony.events)

## A spot near the colony where `kind` may be placed with a clear 1-tile margin, or (-1, -1).
func _spot(s, kind: String, near: Vector2i) -> Vector2i:
	var sz: Vector2i = Defs.bdef(kind).size
	for c in [Vector2i.ZERO, Vector2i(24, 0), Vector2i(-24, 0), Vector2i(0, 24), Vector2i(0, -24)]:
		for off: Vector2i in Colony._rings(20):
			var x: int = near.x + c.x + off.x
			var y: int = near.y + c.y + off.y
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

func _build(t, s, kind: String, near = null) -> int:
	var p := _spot(s, kind, s.colony.home if near == null else near)
	t.check(p.x != -1, "no spot for %s" % kind)
	var id: int = s.colony.next_id
	s.enqueue(Commands.place(s.tick, kind, p.x, p.y))
	s.step()
	var b = s.colony.building(id)
	t.check(b != null and b.kind == kind, "%s not placed" % kind)
	if b == null:
		return 0
	s.colony.debug_complete(id)
	return id

func _staff(s, id: int, n: int) -> void:
	s.enqueue(Commands.set_workers(s.tick, id, n))
	s.step()

# --- 1. Food room, landing forest, wheat, bakery ----------------------------------------------

## The hero's pack and /give go through room_for: non-food never fills the food room (seed 11).
func test_simfix2_pack_and_give_keep_the_food_room(t) -> void:
	var s = _sim()
	var c = s.colony
	_cheat(s, "give", ["stone", 9999])
	t.check(c.room_for(R.FOOD) > 0, "/give stone 9999 filled the food room: room_for(food) = %d" % c.room_for(R.FOOD))
	t.check(c.room_for(R.FOOD) >= c.food_room() - c.food_stored(), "food room %d, room for food %d" % [c.food_room(), c.room_for(R.FOOD)])
	# The hero's pack: logs into a store with only the food room left.
	s.pack_add(R.LOGS, 30)
	s.enqueue(Commands.pack_deposit(s.tick, c.buildings[0].id, "logs", -1))
	s.step()
	t.check(c.room_for(R.FOOD) > 0, "pack deposit filled the food room: room_for(food) = %d" % c.room_for(R.FOOD))
	t.check(s.pack_count(R.LOGS) == 30, "logs should stay in the pack: %d" % s.pack_count(R.LOGS))
	# Food still goes in.
	s.pack_add(R.FOOD, 5)
	s.enqueue(Commands.pack_deposit(s.tick, c.buildings[0].id, "food", -1))
	s.step()
	t.check(s.pack_count(R.FOOD) == 0, "food should go into the food room: %d left in pack" % s.pack_count(R.FOOD))

## Every seed 1-16 lands with at least LANDING_FOREST_MIN forest tiles within LANDING_FOREST_RADIUS.
func test_simfix2_landing_has_forest_within_15(t) -> void:
	var t0 := Time.get_ticks_msec()
	var bad: Array = []
	for sd in range(1, 17):
		var s = Sim.new()
		s.new_game(sd)
		var h: Vector2i = s.colony.home
		var n := 0
		for oy in range(-15, 16):
			for ox in range(-15, 16):
				if s.world.tile(h.x + ox, h.y + oy) == T.FOREST:
					n += 1
		if n < Defs.LANDING_FOREST_MIN:
			bad.append("seed %d: %d forest tiles" % [sd, n])
	t.check(bad.is_empty(), "landings without forest within 15 tiles: %s" % ", ".join(bad))
	print("  simfix2 landing: 16 new games in %d ms" % (Time.get_ticks_msec() - t0))

## Wheat grows with a staffed mill alone (bread was never made: the bakery came 10th); an
## unstaffed mill grows none. The bakery's cut-stone cost is 6.
func test_simfix2_wheat_needs_only_a_staffed_mill(t) -> void:
	var s = _sim()
	var c = s.colony
	c.add_colonists(4)
	_build(t, s, "storage")
	var mill := _build(t, s, "mill")
	t.check(not c.grows_wheat(), "wheat with an unstaffed mill")
	_staff(s, mill, 1)
	t.check(c.grows_wheat(), "no wheat with a staffed mill and no bakery")
	c.stock[R.WHEAT] = Defs.WHEAT_TARGET
	t.check(not c.grows_wheat(), "wheat past WHEAT_TARGET")
	t.check(int(Defs.BUILDINGS.bakery.cost[R.CUT_STONE]) == 6, "bakery cut stone %d" % int(Defs.BUILDINGS.bakery.cost[R.CUT_STONE]))

# --- 2. Hybrid growth -------------------------------------------------------------------------

## A fed colony with a free bed but no food surplus still grows (the fallback timer), slower
## than with a surplus.
func test_simfix2_growth_fallback_for_a_fed_colony(t) -> void:
	var s = _sim()
	var c = s.colony
	_build(t, s, "house")
	for r in Defs.FOOD_EAT_ORDER:
		c.stock[r] = 0
	c.stock[R.FOOD] = c.population() * 3          # fed, but well under the surplus threshold
	c.hunger = 0
	c.growth = 0
	_steps(s, 60 * Defs.TICK_RATE)
	t.check(c.hunger == 0, "colony got hungry: %d" % c.hunger)
	var fed: int = c.growth
	t.check(fed > 0, "no growth for a fed colony without a surplus (fallback timer missing)")
	c.stock[R.BREAD] = 200
	c.growth = 0
	_steps(s, 60 * Defs.TICK_RATE)
	t.check(c.growth > fed, "a surplus should grow faster: %d vs fed %d" % [c.growth, fed])
	# Chill, fed only: one settler within 15-25 min of a bed being free (rate math).
	var fed_min: float = float(c.growth_target()) / Defs.GROWTH_RATE_FED / 60.0
	var sur_min: float = float(c.growth_target()) / Defs.GROWTH_RATE_SURPLUS / 60.0
	t.check(fed_min <= 22.0 and sur_min >= 12.0, "Chill growth minutes: fed %.1f, surplus %.1f" % [fed_min, sur_min])

# --- 3. Deconstruct guard ---------------------------------------------------------------------

func test_simfix2_no_removing_occupied_housing_at_night(t) -> void:
	var s = _sim()
	var c = s.colony
	var house := _build(t, s, "house")
	_build(t, s, "shelter")
	c.add_colonists(5)
	_cheat(s, "time_set", ["night"])
	_steps(s, 900)
	t.check(c._slots_used(house) > 0, "nobody bedded in the house")
	s.enqueue(Commands.deconstruct(s.tick, house))
	s.step()
	t.check(c.building(house) != null, "occupied house removed at night")
	t.check(_events(s).contains("sheltering in it"), "no refusal message: %s" % _events(s))
	_cheat(s, "time_set", ["day"])
	_steps(s, 30)
	s.enqueue(Commands.deconstruct(s.tick, house))
	s.step()
	t.check(c.building(house) == null, "house not removed by day")

# --- 4. Gatherer minimum and quarry exhausted --------------------------------------------------

func _strip(s, kind: String, p: Vector2i, keep: int, to: int) -> void:
	var d: Dictionary = Defs.BUILDINGS[kind]
	var cx: int = p.x + d.size.x / 2
	var cy: int = p.y + d.size.y / 2
	var kept := 0
	for off: Vector2i in Colony._rings(int(d.radius)):
		var x := cx + off.x
		var y := cy + off.y
		var tl: int = s.world.tile(x, y)
		var gather: Array = d.gather
		if gather.has(tl) or tl == T.STUMP:
			if kept < keep and gather.has(tl):
				kept += 1
			else:
				s.world.set_tile(x, y, to)

func test_simfix2_gatherer_needs_8_tiles(t) -> void:
	var s = _sim()
	var p := _spot(s, "woodcutter", s.colony.home)
	t.check(p.x != -1, "no woodcutter spot")
	_strip(s, "woodcutter", p, 3, T.GRASS)
	var why: String = s.placement_error("woodcutter", p.x, p.y)
	t.check(why.contains("only 3"), "woodcutter with 3 trees in range: '%s'" % why)
	_strip(s, "woodcutter", p, 0, T.GRASS)
	t.check(s.placement_error("woodcutter", p.x, p.y).begins_with("no "), "0 trees: still 'no trees in range'")

func test_simfix2_quarry_exhausted_event(t) -> void:
	var s = _sim()
	var c = s.colony
	c.add_colonists(2)
	var q := _build(t, s, "quarry")
	var b = c.building(q)
	_staff(s, q, 1)
	_strip(s, "quarry", Vector2i(b.x, b.y), 0, T.GRAVEL)
	_steps(s, 600)
	t.check(_events(s).contains("run out of rock"), "no exhausted event: %s" % _events(s))
	t.check(int(b.get("dry", 0)) == 1, "quarry not marked dry")

# --- 5. Ranch grazer path check ---------------------------------------------------------------

## A grazer in a pocket walled off by water: the herd-spot check says unreachable; a rancher's
## failed path marks it walled, so ranches skip it and it no longer blocks a herd by the colony.
func test_simfix2_walled_grazer(t) -> void:
	var s = _sim()
	var c = s.colony
	var h: Vector2i = c.home
	var pk := Vector2i(h.x + 20, h.y + 20)         # a 3x3 pocket ringed by water
	for oy in range(-3, 4):
		for ox in range(-3, 4):
			var edge := maxi(absi(ox), absi(oy)) >= 2
			s.world.set_tile(pk.x + ox, pk.y + oy, T.WATER if edge else T.GRASS)
	var cr = Creatures.new() if s.creatures == null else s.creatures
	t.check(not cr._reaches_colony(s, pk), "walled spot counted as reachable")
	var open := _spot(s, "shelter", h + Vector2i(-18, 0))
	t.check(cr._reaches_colony(s, open), "open spot counted as unreachable")
	var n0: int = Creatures.reach_checks
	var u0: int = Creatures.reach_usec
	for i in 5:
		s.colony._reach_memo.clear()
		cr._reaches_colony(s, pk)
	var u1: int = Creatures.reach_usec
	for i in 5:
		s.colony._reach_memo.clear()
		cr._reaches_colony(s, open)
	print("  simfix2 reach check (warm): walled %d us, open %d us per check" % [(u1 - u0) / 5, (Creatures.reach_usec - u1) / 5])
	# A rancher tries the walled grazer once, then it is marked.
	for g in s.creatures.list.duplicate():
		s.creatures.list.erase(g)
	var gz: Dictionary = s.creatures.spawn(Defs.Creature.GRAZER, pk)
	c.add_colonists(2)
	_build(t, s, "storage")
	var ranch := _build(t, s, "ranch")
	_staff(s, ranch, 1)
	for i in 40:
		_steps(s, 30)
		if int(gz.get("wall", 0)) > s.tick:
			break
	t.check(int(gz.get("wall", 0)) > s.tick, "walled grazer never marked")
	t.check(s.creatures.count_near_open(Defs.Creature.GRAZER, h, Defs.CREATURE_ZONE, s.tick) == 0, "walled grazer still counts toward the home herd")

# --- 6. Cheat clamps --------------------------------------------------------------------------

func test_simfix2_cheat_clamps(t) -> void:
	var s = _sim()
	var c = s.colony
	var logs0: int = c.stock[R.LOGS]
	_cheat(s, "give", ["logs", "99999999999999999999"])
	t.check(c.stock[R.LOGS] >= logs0, "give huge failed")
	var food0: int = c.stock[R.FOOD]
	_cheat(s, "give", ["food", "abc"])
	t.check(c.stock[R.FOOD] == food0, "/give food abc gave %d" % (c.stock[R.FOOD] - food0))
	t.check(_events(s).contains("Usage: /give"), "no usage for /give food abc")
	var hx: int = s.hero_x
	_cheat(s, "tp", ["abc", "def"])
	t.check(s.hero_x == hx, "/tp abc def moved the hero")
	for a in [[0, 0], [999999999, -999], ["1e300", "-1e300"]]:
		_cheat(s, "tp", a)
		var ht: Vector2i = s.hero_tile()
		t.check(s.world.passable(ht.x, ht.y), "/tp %s landed on a blocked tile %s" % [str(a), str(ht)])
	_cheat(s, "weather", ["storm", 999999])
	t.check(s.storm_t <= Defs.CHEAT_STORM_MAX_S * Defs.TICK_RATE, "storm length %d" % s.storm_t)
	_cheat(s, "weather", ["clear"])
	_cheat(s, "weather", ["storm", -5])
	t.check(s.storm_t == 0, "/weather storm -5 started a storm (%d)" % s.storm_t)
	t.check(Sim._arg_int("99999999999999999999", 0) == Defs.CHEAT_ARG_MAX, "arg clamp")
	t.check(Sim._arg_int("-99999999999999999999", 0) == -Defs.CHEAT_ARG_MAX, "arg clamp negative")

# --- 7. Research with planks alone ------------------------------------------------------------

func _research_points(t, cloth: int) -> int:
	var s = _sim()
	var c = s.colony
	c.add_colonists(2)
	_build(t, s, "storage")
	var hut := _build(t, s, "research_hut")
	c.tech.set_current("mining")
	c.stock[R.PLANKS] = 40
	c.stock[R.CLOTH] = cloth
	_staff(s, hut, 1)
	_steps(s, 30 * 180)
	return c.tech.progress("mining") + (c.tech.cost("mining") if c.tech.unlocked("mining") else 0)

func test_simfix2_research_planks_alone(t) -> void:
	var plain := _research_points(t, 0)
	var full := _research_points(t, 40)
	t.check(plain > 0, "no research from planks alone")
	t.check(full > plain, "cloth should research faster: %d vs %d" % [full, plain])
	print("  simfix2 research 3 min: planks only %d pts, with cloth %d pts" % [plain, full])
