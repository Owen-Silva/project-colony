extends RefCounted
## QA-1 fixes (lane colony-qafix): one regression test per sim finding of QA-1 that still
## reproduced on stage 2. Each was run against the unfixed sim (b4989ef) and failed there.
## Pure sim (no scene). Files: user://test_qafix_*.json only.

const Defs = preload("res://sim/defs.gd")
const Skies = preload("res://tests/sky.gd")
const Sim = preload("res://sim/sim.gd")
const Colony = preload("res://sim/colony.gd")
const Commands = preload("res://sim/commands.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const R = Defs.Res
const T = Defs.Terrain

const SEED := 424242

# --- Helpers -------------------------------------------------------------------------------

func _sim(diff: int = Defs.Difficulty.CHILL, seed_v: int = SEED):
	var s = Sim.new()
	s.new_game(seed_v)
	s.enqueue(Commands.set_difficulty(0, diff))
	s.step()
	return s

func _steps(s, n: int) -> void:
	for i in n:
		s.step()

## Top-left tile near `near` where `kind` fits with a free walkway ring around it.
func _spot(s, kind: String, near: Vector2i) -> Vector2i:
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
	if s.colony.building(id) == null:
		t.check(false, "placing %s failed" % kind)
		return 0
	if finish:
		s.colony.debug_complete(id)
	return id

## Centre of a free 5x5 block near the crate (clear of the hero): room for a tile walled in by
## a ring of eight 1x1 buildings.
func _ring_centre(s) -> Vector2i:
	var h: Vector2i = s.colony.home
	for off: Vector2i in Colony._rings(30):
		if maxi(absi(off.x), absi(off.y)) < 5:
			continue
		var c := Vector2i(posmod(h.x + off.x, Defs.WORLD_W), h.y + off.y)
		if Defs.tile_dist(c, s.hero_tile()) <= 4:
			continue
		var ok := true
		for dy in range(-2, 3):
			for dx in range(-2, 3):
				var x: int = c.x + dx
				var y: int = c.y + dy
				if not s.world.passable(x, y) or s.colony.placement_error("campfire", x, y) != "":
					ok = false
		if ok:
			return c
	return Vector2i(-1, -1)

## Eight finished campfires round `c` (placed straight on the colony: no hero checks).
func _wall_round(s, c: Vector2i) -> void:
	for dy in range(-1, 2):
		for dx in range(-1, 2):
			if dx != 0 or dy != 0:
				var id: int = s.colony.place("campfire", c.x + dx, c.y + dy)
				s.colony.debug_complete(id)

func _put_hero(s, p: Vector2i) -> void:
	s.hero_x = p.x * Defs.SUB + Defs.SUB / 2
	s.hero_y = p.y * Defs.SUB + Defs.SUB / 2
	s.prev_x = s.hero_x
	s.prev_y = s.hero_y

## Tiles reachable from p (8-dir, no corner cutting), up to `cap`.
func _area(s, p: Vector2i, cap: int) -> int:
	var seen := {Defs.tkey(p.x, p.y): true}
	var open: Array = [p]
	var i := 0
	while i < open.size() and seen.size() < cap:
		var q: Vector2i = open[i]
		i += 1
		for d: Vector2i in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
			var n := Vector2i(posmod(q.x + d.x, Defs.WORLD_W), q.y + d.y)
			var k := Defs.tkey(n.x, n.y)
			if not seen.has(k) and s.world.passable(n.x, n.y):
				seen[k] = true
				open.append(n)
	return seen.size()

func _non_food(c) -> int:
	var n := 0
	for r in Defs.RES_COUNT:
		if int(Defs.MEAL_VALUE[r]) == 0:
			n += c.stock[r]
	return n

## Fill storage with stone until `free` slots are left (food emptied).
func _fill(c, free: int) -> void:
	c.stock[R.FOOD] = 0
	c.stock[R.STONE] += c.capacity() - c.stock_total() - c.storage_incoming - free

# --- 1. HIGH: a full storage starved the colony -------------------------------------------

## Food goes in even when the last free slots would otherwise fill with logs: non-food goods
## leave the food room alone. (Unfixed: the woodcutter's logs took the last 5 slots, the
## forager's food never got in.)
func test_qafix_food_keeps_its_room(t) -> void:
	var s = _sim()
	var c = s.colony
	var wc := _build(t, s, "woodcutter")
	var fo := _build(t, s, "forager")
	c.building(wc).out[R.LOGS] = Defs.OUTPUT_CAP
	c.building(fo).out[R.FOOD] = Defs.OUTPUT_CAP
	_fill(c, 5)
	var logs0: int = c.stock[R.LOGS]
	var fed := 0
	for i in 900:
		s.step()
		fed = maxi(fed, c.stock[R.FOOD])
	t.check(c.stock[R.LOGS] == logs0, "logs filled the food room (%d -> %d)" % [logs0, c.stock[R.LOGS]])
	t.check(fed > 0, "no food reached storage")

## Storage packed to the brim with stone (a deposit, old save, refund): colonists still eat
## from the forager's basket rather than starve. (Unfixed: hunger rose.)
func test_qafix_full_storage_still_feeds(t) -> void:
	var s = _sim()
	var c = s.colony
	var fo := _build(t, s, "forager")
	c.building(fo).out[R.FOOD] = Defs.OUTPUT_CAP
	_fill(c, 0)
	c.eat_timer = 1
	_steps(s, Defs.EAT_INTERVAL)
	t.check(c.hunger == 0, "hungry with food in the forager's basket (hunger %d)" % c.hunger)
	t.check(c.building(fo).out[R.FOOD] < Defs.OUTPUT_CAP, "nobody ate from the basket")

## A hauler drops off what fits and keeps the rest. (Unfixed: it waited for room for the
## whole load, forever.)
func test_qafix_partial_dropoff(t) -> void:
	var s = _sim()
	var c = s.colony
	var a: Dictionary = c.agents[0]
	c.agents = [a]             # one colonist only: no one else hauling
	c.eat_timer = 1 << 30
	_fill(c, 3)
	a.carry = R.FOOD
	a.amt = 5
	a.task = {}
	a.path = []
	_steps(s, 600)
	t.check(c.stock[R.FOOD] == 3 and a.amt == 2 and a.carry == R.FOOD,
		"partial drop-off: stock %d, carrying %d of %d" % [c.stock[R.FOOD], a.amt, a.carry])
	t.check(c.stock_total() <= c.capacity(), "over capacity")

## A cancelled site's refund never pushes storage over capacity (the event says what was
## lost). (Unfixed: 15 over.)
func test_qafix_cancel_refund_capped(t) -> void:
	var s = _sim()
	var c = s.colony
	var id := _build(t, s, "sawmill", false)
	c.building(id).delivered = Defs.BUILDINGS.sawmill.cost.duplicate()
	_fill(c, 0)
	s.enqueue(Commands.cancel(s.tick, id))
	s.step()
	t.check(c.building(id) == null, "site not cancelled")
	t.check(c.stock_total() <= c.capacity(), "refund over capacity: %d / %d" % [c.stock_total(), c.capacity()])

# --- 2. HIGH: one unreachable site froze all construction --------------------------------

## QA case 5b: a campfire site walled in by 8 finished campfires next to a normal shelter site.
## The shelter gets built, the walled site is flagged unreachable (UI hook), nobody is left
## holding its goods. (Unfixed: the shelter stopped at one build shift, 5 colonists stuck.)
func test_qafix_unreachable_site_backs_off(t) -> void:
	var s = _sim()
	var c = s.colony
	var ctr := _ring_centre(s)
	t.check(ctr.x != -1, "no 5x5 block")
	var sh := _build(t, s, "shelter", false)
	var inner: int = c.next_id
	s.enqueue(Commands.place(s.tick, "campfire", ctr.x, ctr.y))
	s.step()
	t.check(c.building(inner) != null, "walled site not placed")
	_wall_round(s, ctr)
	_steps(s, 3000)
	t.check(c.building(sh).done, "the reachable shelter was not built (progress %d)" % c.building(sh).progress)
	t.check(c.is_unreachable(c.building(inner)), "walled site not flagged unreachable")
	t.check(c.building_status(c.building(inner)) == "unreachable", "status %s" % c.building_status(c.building(inner)))
	var stuck := 0
	for a in c.agents:
		if a.carry >= 0 and a.task.is_empty():
			stuck += 1
	t.check(stuck == 0, "%d colonists idle with goods in hand" % stuck)

## A site nobody can walk to is refused at placement. (Unfixed: accepted.)
func test_qafix_placement_needs_a_path(t) -> void:
	var s = _sim()
	var ctr := _ring_centre(s)
	_wall_round(s, ctr)
	var why: String = s.placement_error("campfire", ctr.x, ctr.y)
	t.check(why.contains("reach"), "walled-in tile accepted (%s)" % why)
	var ok: String = s.placement_error("campfire", ctr.x + 3, ctr.y)
	t.check(ok == "", "open tile next to it refused: %s" % ok)

# --- 3. MEDIUM: hero knock-out loop, walled-in hero ---------------------------------------

## Knocked out at night with a stalker at the crate and a campfire away from it: back up in
## the campfire's light, away from the stalker, and untouchable for a few seconds.
## (Unfixed: respawned at the crate, next to the stalker, no protection.)
func test_qafix_respawn_safe_and_guarded(t) -> void:
	var s = _sim(Defs.Difficulty.CHILL)
	var c = s.colony
	var far := Vector2i(posmod(c.home.x + 14, Defs.WORLD_W), c.home.y)
	var fire := _build(t, s, "campfire", true, far)
	s.day_time = Defs.NIGHT_START + 30 * 20
	var st: Dictionary = s.creatures.spawn(Defs.Creature.STALKER, Vector2i(posmod(c.home.x + 1, Defs.WORLD_W), c.home.y + 1))
	s.hurt_hero(1000, "a test")
	_steps(s, Defs.HERO_RESPAWN_TICKS + 1)
	t.check(s.hero_down == 0, "hero not back up")
	t.check(s.creatures.lit(s.hero_tile()), "respawned in the dark at %s (fire %s)" % [s.hero_tile(), Vector2i(c.building(fire).x, c.building(fire).y)])
	t.check(s.hero_guard > 0, "no respawn protection")
	var hp: int = s.hero_hp
	s.hurt_hero(40, "a test")
	t.check(s.hero_hp == hp and s.hero_down == 0, "hurt while protected (%d -> %d)" % [hp, s.hero_hp])
	_steps(s, s.hero_guard + 1)
	s.hurt_hero(10, "a test")
	t.check(s.hero_hp < hp, "protection never ended")

## No campfire, no shelter: the respawn spot is the crate-side tile farthest from the stalker,
## and a protected hero is no target. (Unfixed: the first free crate-side tile, 1 tile away.)
func test_qafix_respawn_away_from_stalker(t) -> void:
	var s = _sim(Defs.Difficulty.CHILL)
	var c = s.colony
	s.day_time = Defs.NIGHT_START + 30 * 20
	var st: Dictionary = s.creatures.spawn(Defs.Creature.STALKER, Vector2i(posmod(c.home.x - 1, Defs.WORLD_W), c.home.y - 2))
	st.stun = 1000                 # frozen in place: only the respawn choice is tested
	s.hurt_hero(1000, "a test")
	_steps(s, Defs.HERO_RESPAWN_TICKS + 1)
	var d := Defs.tile_dist(s.hero_tile(), Vector2i(st.x / Defs.SUB, st.y / Defs.SUB))
	t.check(s.hero_down == 0 and d >= 3, "respawned %d tile(s) from the stalker" % d)
	t.check(not s.creatures._valid_target(s, 0), "a protected hero is still a valid target")

## Walled in by his own buildings: after pushing for a couple of seconds the hero is moved to
## the nearest free tile outside. (Unfixed: stuck for good.)
func test_qafix_hero_unstuck_when_walled_in(t) -> void:
	var s = _sim()
	var ctr := _ring_centre(s)
	_put_hero(s, ctr)
	_wall_round(s, ctr)
	s.enqueue(Commands.move(s.tick, 1, 0))
	_steps(s, 150)
	t.check(Defs.tile_dist(s.hero_tile(), ctr) >= 2, "hero still walled in at %s" % [s.hero_tile()])
	t.check(s.hero_free(s.hero_x, s.hero_y), "unstuck onto a blocked tile")

## The last building of a wall round the hero is refused. (Unfixed: accepted.)
func test_qafix_placement_wont_wall_in_hero(t) -> void:
	var s = _sim()
	var ctr := _ring_centre(s)
	_put_hero(s, ctr)
	var last := Vector2i(ctr.x + 1, ctr.y + 1)
	for dy in range(-1, 2):
		for dx in range(-1, 2):
			if (dx != 0 or dy != 0) and Vector2i(ctr.x + dx, ctr.y + dy) != last:
				s.colony.debug_complete(s.colony.place("campfire", ctr.x + dx, ctr.y + dy))
	var why: String = s.placement_error("campfire", last.x, last.y)
	t.check(why.contains("hero"), "the wall's last piece was accepted (%s)" % why)

# --- 4. MEDIUM: desync after loading at a campfire's edge --------------------------------

## QA case 1: night, a campfire, the hero 8 tiles west of it hitting a stalker 7 tiles out
## (just outside the light) on the save tick. The loaded run must match the straight one.
## (Unfixed: diverged at +1, the light cache was empty after the load.)
func test_qafix_load_rebuilds_light_cache(t) -> void:
	var s = _sim(Defs.Difficulty.HARD)
	var h: Vector2i = s.colony.home
	var row := Vector2i(-1, -1)
	for off: Vector2i in Colony._rings(40):
		var ok := true
		for dx in 12:
			for dy in range(-1, 2):
				var x: int = h.x + off.x + dx
				if not s.world.passable(x, h.y + off.y + dy) or s.world.blocked.has(Defs.tkey(x, h.y + off.y + dy)):
					ok = false
		if ok and Defs.tile_dist(Vector2i(h.x + off.x + 10, h.y + off.y), h) > 3:
			row = Vector2i(posmod(h.x + off.x, Defs.WORLD_W), h.y + off.y)
			break
	t.check(row.x != -1, "no open row")
	var fid: int = s.colony.place("campfire", row.x + 10, row.y)
	s.colony.debug_complete(fid)
	s.day_time = Defs.NIGHT_START + 30 * 20
	_put_hero(s, Vector2i(row.x + 2, row.y))
	s.creatures.list.clear()
	var st: Dictionary = s.creatures.spawn(Defs.Creature.STALKER, Vector2i(row.x + 3, row.y))
	s.enqueue(Commands.attack(s.tick, true, int(st.id)))
	_steps(s, 3)
	var b = Sim.new()
	t.check(SaveSystem.from_json(SaveSystem.to_json(s, 1), b) == "", "load failed")
	t.check(b.creatures.lit(Vector2i(row.x + 6, row.y)), "light cache empty right after the load")
	for i in 300:
		s.step()
		b.step()
		if s.state_hash() != b.state_hash():
			t.check(false, "loaded game diverged at +%d" % (i + 1))
			return

# --- 5. Other MEDIUM / LOW items ------------------------------------------------------------

## A farm with no soil, a woodcutter with no trees, a quarry with no rock: refused with a
## reason instead of idling forever. (Unfixed: accepted.)
func test_qafix_gatherers_need_something_in_range(t) -> void:
	var s = _sim()
	var h: Vector2i = s.colony.home
	var p := Vector2i(posmod(h.x + 20, Defs.WORLD_W), h.y)
	for dy in range(-14, 15):
		for dx in range(-14, 15):
			s.world.set_tile(p.x + dx, p.y + dy, T.ROCK)      # bare rock: no soil, no trees, no bushes
	t.check(s.placement_error("farm", p.x, p.y).contains("soil"), "farm on bare rock: '%s'" % s.placement_error("farm", p.x, p.y))
	t.check(s.placement_error("woodcutter", p.x, p.y).contains("trees"), "woodcutter with no trees: '%s'" % s.placement_error("woodcutter", p.x, p.y))
	t.check(s.placement_error("forager", p.x, p.y).contains("bushes"), "forager with no bushes: '%s'" % s.placement_error("forager", p.x, p.y))
	t.check(s.placement_error("quarry", p.x, p.y) == "", "quarry on rock refused: '%s'" % s.placement_error("quarry", p.x, p.y))
	t.check(s.placement_error("storage", p.x, p.y) == "", "storage on rock refused")

## A forced landing in a tiny pocket (QA seed 1 at 12318,4652: 33 tiles) moves to open land
## with forest. (Unfixed: landed in the pocket.)
func test_qafix_landing_not_in_a_pocket(t) -> void:
	var s = Sim.new()
	s.new_game(1, 12318, 4652)
	var area := _area(s, s.hero_tile(), 600)
	t.check(area >= 500, "landing pocket of %d tiles" % area)

# --- 6. Balance: Hard nights give warning and some grace -----------------------------------

## Hard, no shelter, no campfire: a warning before dusk, and nobody dies in the first 60 s of
## the night. (Unfixed: the whole colony was dead 23-31 s after nightfall.)
func test_qafix_hard_night_has_grace(t) -> void:
	Skies.both(func(_live): _qafix_hard_night_has_grace(t))

func _qafix_hard_night_has_grace(t) -> void:
	var s = _sim(Defs.Difficulty.HARD)
	Skies.clock(s, Defs.NIGHT_START - 30 * 77)
	s.events.clear()
	var warned := false
	var pop0: int = s.colony.population()
	for i in 30 * 77 + 30 * 60:
		s.step()
		for e in s.events:
			if String(e).contains("shelter"):
				warned = true
		s.events.clear()
	t.check(warned, "no warning before the first night")
	t.check(s.colony.population() == pop0 and not s.game_over, "deaths in the first minute of night (%d of %d left)" % [s.colony.population(), pop0])

# --- Controls contract (lead, 12-05): reach 5, walk / sprint / sneak --------------------------

## A row of 14 open tiles near the crate (3 rows high), for clean movement measurements.
func _open_row(s) -> Vector2i:
	var h: Vector2i = s.colony.home
	for off: Vector2i in Colony._rings(40):
		var ok := Defs.tile_dist(Vector2i(h.x + off.x, h.y + off.y), h) > 3
		for dx in 14:
			for dy in range(-1, 2):
				var x: int = h.x + off.x + dx
				if not s.world.passable(x, h.y + off.y + dy):
					ok = false
		if ok:
			return Vector2i(posmod(h.x + off.x, Defs.WORLD_W), h.y + off.y)
	return Vector2i(-1, -1)

## Sprint = 150 %, sneak = 40 % of the walk (integer math); the gait survives a save/load and
## old saves without it walk.
func test_qafix_gait_sprint_sneak(t) -> void:
	var dist := {}
	for g in ["walk", "sprint", "sneak"]:
		var s = _sim(Defs.Difficulty.PEACEFUL)
		var row := _open_row(s)
		t.check(row.x != -1, "no open row")
		_put_hero(s, Vector2i(row.x + 1, row.y))
		s.enqueue(Commands.move(s.tick, 1, 0, g))
		s.step()
		var x0: int = s.hero_x
		_steps(s, 10)
		dist[g] = Defs.wrap_delta_sub(s.hero_x, x0)
		if g == "sprint":
			var b = Sim.new()
			t.check(SaveSystem.from_json(SaveSystem.to_json(s, 1), b) == "" and b.gait == "sprint", "gait lost on load")
			var d: Dictionary = s.to_dict()
			d.erase("gait")
			var c = Sim.new()
			c.from_dict(JSON.parse_string(JSON.stringify(d)))
			t.check(c.gait == "walk", "old save without a gait: %s" % c.gait)
	t.check(dist.walk == 10 * Defs.HERO_SPEED, "walk %d" % dist.walk)
	t.check(dist.sprint == 10 * (Defs.HERO_SPEED * 150 / 100), "sprint %d" % dist.sprint)
	t.check(dist.sneak == 10 * (Defs.HERO_SPEED * 40 / 100), "sneak %d" % dist.sneak)

## The hero breaks and gathers up to 5 tiles away (was 1), not 6.
func test_qafix_reach_five(t) -> void:
	var s = _sim(Defs.Difficulty.PEACEFUL)
	t.check(Defs.HERO_REACH == 5, "HERO_REACH %d" % Defs.HERO_REACH)
	var h: Vector2i = s.hero_tile()
	var near := Vector2i(-1, -1)
	var far := Vector2i(-1, -1)
	for off: Vector2i in Colony._rings(12):
		var p := Vector2i(posmod(h.x + off.x, Defs.WORLD_W), h.y + off.y)
		if not Defs.GATHER.has(s.world.tile(p.x, p.y)) or s.world.blocked.has(Defs.tkey(p.x, p.y)):
			continue
		var d := maxi(absi(off.x), absi(off.y))
		if d >= 3 and d <= 5 and near.x < 0:
			near = p
		elif d >= 6 and far.x < 0:
			far = p
	t.check(near.x >= 0 and s.can_hero_gather(near), "a tile %s within 5 not gatherable" % [near])
	t.check(far.x >= 0 and not s.can_hero_gather(far), "a tile %s 6+ away gatherable" % [far])
