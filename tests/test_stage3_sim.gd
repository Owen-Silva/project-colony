extends RefCounted
## Stage 3 sim behaviour tests (auto-discovered by tests/run_tests.gd), against sim/STAGE3_CONTRACT.md:
## the craft recipes (mine, smelter, machine shop, research hut, coal generator), power networks and
## brownout, tech locks, automation rules (target, restock, priority, auto-assign), roads, fire, wear,
## v5 saves (+ v4 migration) and determinism. Pure sim (no scene). Files: t.tmp_dir only.

const Defs = preload("res://sim/defs.gd")
const Skies = preload("res://tests/sky.gd")
const Weather = preload("res://sim/weather.gd")
const Sim = preload("res://sim/sim.gd")
const Commands = preload("res://sim/commands.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const Power = preload("res://sim/power.gd")
const Industry = preload("res://sim/industry.gd")
const R = Defs.Res
const D = Defs.Difficulty

const SEED := 1          # iron ore and coal deposits within ~11 tiles of the landing
const POWER_TECH := ["mining", "smelting", "power", "machining"]
const FAR := 1 << 40     # an "unreachable until" tick that never comes (keeps colonists away)

# --- Helpers -------------------------------------------------------------------------------

func _sim(diff: int = D.PEACEFUL, techs: Array = []):
	var s = Sim.new()
	s.new_game(SEED)
	s.enqueue(Commands.set_difficulty(0, diff))
	s.step()
	for id in techs:
		_cheat(s, "unlock_tech", [id])
	return s

## n ticks, keeping it daytime (work stops at night).
func _steps(s, n: int) -> void:
	for i in n:
		if s.day_time > Defs.NIGHT_START - Defs.DUSK_CALL - 600:
			s.enqueue(Commands.cheat(s.tick, "time_set", ["day"]))
		s.step()

func _cheat(s, name: String, args: Array = []) -> void:
	s.enqueue(Commands.cheat(s.tick, name, args))
	s.step()

func _cmd(s, cmd: Dictionary) -> void:
	s.enqueue(cmd)
	s.step()

func _staff(s, id: int, n: int) -> void:
	_cmd(s, Commands.set_workers(s.tick, id, n))

## Top-left of a w x h rect near `near` (default: a little east of home) whose tiles and a ring
## around them are open ground: passable, no building, no road, inside the colony, off the hero.
func _area(s, w: int, h: int, near = null) -> Vector2i:
	var c = s.colony
	var n: Vector2i = c.home + Vector2i(10, 0) if near == null else near
	var ht: Vector2i = s.hero_tile()
	for r in range(0, 40):
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if maxi(absi(dx), absi(dy)) != r:
					continue
				if _clear(s, n.x + dx - 1, n.y + dy - 1, w + 2, h + 2, ht):
					return Vector2i(posmod(n.x + dx, Defs.WORLD_W), n.y + dy)
	return Vector2i(-1, -1)

var _road_only := false   # _area: only ground a road can go on

func _clear(s, x: int, y: int, w: int, h: int, ht: Vector2i) -> bool:
	var c = s.colony
	for oy in h:
		for ox in w:
			var p := Vector2i(posmod(x + ox, Defs.WORLD_W), y + oy)
			if not s.world.passable(p.x, p.y) or c.is_road(p.x, p.y):
				return false
			if _road_only and not Industry.road_ground(s.world, p.x, p.y):
				return false                 # integ4: roads refuse bushes, rocks, trees, stumps, crops
			if Defs.tile_dist(p, c.home) > Defs.COLONY_RADIUS - 2 or Defs.tile_dist(p, ht) <= 3:
				return false
	return true

## Place a building at (x, y) through the `place` command; optionally finish it at once.
func _put(t, s, kind: String, x: int, y: int, finish: bool = true) -> int:
	var id: int = s.colony.next_id
	var e: String = s.placement_error(kind, x, y)
	t.check(e == "", "%s at (%d, %d): %s" % [kind, x, y, e])
	_cmd(s, Commands.place(s.tick, kind, x, y))
	var b = s.colony.building(id)
	t.check(b != null and b.kind == kind, "%s not placed" % kind)
	if b == null:
		return 0
	if finish:
		s.colony.debug_complete(id)
	return id

## Place a building anywhere open near home (or `near`).
func _build(t, s, kind: String, near = null) -> int:
	var sz: Vector2i = Defs.bdef(kind).size
	var p := _area(s, sz.x, sz.y, near)
	t.check(p.x != -1, "no spot for %s" % kind)
	return _put(t, s, kind, p.x, p.y) if p.x != -1 else 0

## A tile (top-left for a mine) on a deposit of `dep_kind` near home where a mine fits.
func _mine_spot(s, dep_kind: int) -> Vector2i:
	var c = s.colony
	var h: Vector2i = c.home
	var was: bool = c.tech.unlocked("mining")
	c.tech.done["mining"] = true            # look-up only: find the spot as if Mining were known
	var deps: Array = s.world.deposits_in_rect(h.x - 30, h.y - 30, 60, 60)
	deps.sort_custom(func(a, b): return Defs.tile_dist(Vector2i(a.cx, a.cy), h) < Defs.tile_dist(Vector2i(b.cx, b.cy), h))
	var out := Vector2i(-1, -1)
	for d in deps:
		if int(d.kind) != dep_kind:
			continue
		for tile: Vector2i in d.tiles:
			if out.x == -1 and s.placement_error("mine", tile.x, tile.y) == "":
				out = tile
	if not was:
		c.tech.done.erase("mining")
	return out

## Goods of resource r carried by colonists right now.
func _held(c, r: int) -> int:
	var n := 0
	for a in c.agents:
		if int(a.get("carry", -1)) == r:
			n += int(a.amt)
	return n

## Craft cycles under way at a building (inputs already taken).
func _working(c, id: int) -> int:
	var n := 0
	for a in c.agents:
		if a.task.get("k", "") == "craft" and int(a.task.get("b", 0)) == id and a.task.get("w", false):
			n += 1
	return n

func _fx_has(s, k: String, id: int) -> bool:
	for e in s.fx:
		if e.k == k and int(e.id) == id:
			return true
	return false

func _event_has(s, part: String) -> bool:
	for e in s.events:
		if String(e).contains(part):
			return true
	return false

## Runs n ticks and measures, per machine shop id, the ticks of each finished craft cycle (a
## colonist working from taking the inputs to the part landing in the out buffer). The listed
## generators are kept fuelled.
func _cycles(s, ids: Array, n: int, gens: Array = []) -> Dictionary:
	var c = s.colony
	var cur := {}
	var prev := {}
	var out := {}
	for id in ids:
		cur[id] = 0
		prev[id] = c.building(id).out[R.PARTS]
		out[id] = []
	for i in n:
		if i % 30 == 0:
			for g in gens:
				c.building(g).fuel = Defs.GEN_FUEL_MAX
		_steps(s, 1)
		for id in ids:
			var b = c.building(id)
			var working := _working(c, id) > 0
			if working:
				cur[id] += 1
			if b.out[R.PARTS] > prev[id]:
				out[id].append(cur[id])
				cur[id] = 0
			elif not working:
				cur[id] = 0
			prev[id] = b.out[R.PARTS]
	return out

static func _median(a: Array) -> int:
	if a.is_empty():
		return -1
	var s := a.duplicate()
	s.sort()
	return int(s[s.size() / 2])

## Generator + pole + machine shop in a row at a free spot: [gen, pole, shop].
func _power_row(t, s, near = null) -> Array:
	var p := _area(s, 8, 3, near)
	t.check(p.x != -1, "no room for a power row")
	var g := _put(t, s, "coal_generator", p.x, p.y)
	var pole := _put(t, s, "power_pole", p.x + 3, p.y)
	var shop := _put(t, s, "machine_shop", p.x + 5, p.y)
	return [g, pole, shop]

# --- 1. Recipes ------------------------------------------------------------------------------

func test_s3_mine_digs_its_deposit_until_used_up(t) -> void:
	var s = _sim(D.PEACEFUL, ["mining"])
	var c = s.colony
	var ip := _mine_spot(s, Defs.Deposit.IRON)
	var cp := _mine_spot(s, Defs.Deposit.COAL)
	t.check(ip.x != -1 and cp.x != -1, "seed %d: no iron / coal deposit spot near home (%s %s)" % [SEED, ip, cp])
	if ip.x == -1 or cp.x == -1:
		return
	var iron_mine := _put(t, s, "mine", ip.x, ip.y)
	t.check(int(c.building(iron_mine).ore) == R.IRON_ORE, "a mine on iron should dig iron ore")
	var id := _put(t, s, "mine", cp.x, cp.y)
	var b = c.building(id)
	var dep := int(b.dep)
	t.check(int(b.ore) == R.COAL and dep == s.world.deposit_id_at(cp.x, cp.y), "coal mine: ore %d dep %d" % [b.ore, dep])
	var left0: int = c.deposit_left(dep)
	t.check(left0 == int(s.world.deposit(dep).amount) and left0 > 0, "fresh deposit should be full")
	_staff(s, id, 2)
	_steps(s, 900)
	var dug: int = c.produced[R.COAL]
	t.check(dug >= 4, "mine dug only %d coal in 30 s with 2 miners" % dug)
	t.check(int(c.mined.get(dep, 0)) == dug, "colony.mined %d != produced %d" % [int(c.mined.get(dep, 0)), dug])
	t.check(c.deposit_left(dep) == left0 - dug, "deposit_left did not drop by what was dug")
	t.check(c.stock[R.COAL] + b.out[R.COAL] + _held(c, R.COAL) + c.ground.count_res(R.COAL) == dug, "coal went missing")   # lane hauling: + on the ground
	# Leave one unit: the mine digs it, then stops for good.
	c.mined[dep] = left0 - 1
	_steps(s, 600)
	t.check(c.deposit_left(dep) == 0, "deposit not used up: %d left" % c.deposit_left(dep))
	t.check(c.produced[R.COAL] == dug + 1, "the last unit: produced %d, want %d" % [c.produced[R.COAL], dug + 1])
	t.check(c.building_status(b) == "deposit used up", "status '%s'" % c.building_status(b))
	_steps(s, 600)
	t.check(c.produced[R.COAL] == dug + 1, "a used-up deposit kept producing")
	t.check(int(c.mined[dep]) == left0, "mined past the deposit's amount")

func test_s3_smelter_turns_ore_and_coal_into_iron(t) -> void:
	var s = _sim(D.PEACEFUL, ["mining", "smelting"])
	var c = s.colony
	var id := _build(t, s, "smelter")
	var b = c.building(id)
	_cheat(s, "give", ["iron_ore", 5])
	_cheat(s, "give", ["coal", 5])
	t.check(c.stock[R.IRON_ORE] == 5 and c.stock[R.COAL] == 5, "give cheat refused the new resources")
	_staff(s, id, 1)
	_steps(s, 1500)
	var made: int = c.produced[R.IRON]
	var busy := _working(c, id)
	var ore_used: int = 5 - c.stock[R.IRON_ORE] - b.inp[R.IRON_ORE] - _held(c, R.IRON_ORE)
	var coal_used: int = 5 - c.stock[R.COAL] - b.inp[R.COAL] - _held(c, R.COAL)
	t.check(made >= 3, "smelter made only %d iron" % made)
	t.check(ore_used == made + busy and coal_used == made + busy, "1 ore + 1 coal -> 1 iron: ore %d coal %d iron %d (+%d running)" % [ore_used, coal_used, made, busy])
	t.check(c.stock[R.IRON] + b.out[R.IRON] + _held(c, R.IRON) == made, "iron went missing")

func test_s3_machine_shop_needs_power(t) -> void:
	var s = _sim(D.PEACEFUL, POWER_TECH)
	var c = s.colony
	var row := _power_row(t, s)
	var gen = c.building(row[0])
	var shop = c.building(row[2])
	_cheat(s, "give", ["iron", 20])
	_staff(s, shop.id, 1)
	_steps(s, 900)
	t.check(c.produced[R.PARTS] == 0, "an unpowered shop made %d parts" % c.produced[R.PARTS])
	t.check(c.building_status(shop) == "no power", "unfuelled network: status '%s'" % c.building_status(shop))
	t.check(c.building_status(gen) == "no fuel", "generator status '%s'" % c.building_status(gen))
	_cheat(s, "give", ["coal", 10])
	_staff(s, gen.id, 1)
	_steps(s, 2400)
	var made: int = c.produced[R.PARTS]
	t.check(made >= 3, "a powered shop made only %d parts" % made)
	var iron_used: int = 20 - c.stock[R.IRON] - shop.inp[R.IRON] - _held(c, R.IRON)
	t.check(iron_used == 2 * (made + _working(c, shop.id)), "2 iron -> 1 part: %d iron for %d parts" % [iron_used, made])
	t.check(int(shop.pw) == 100, "one shop on one generator should run at 100, got %d" % shop.pw)

func test_s3_research_hut_makes_points_for_the_current_project(t) -> void:
	var s = _sim(D.PEACEFUL)
	var c = s.colony
	_cheat(s, "give", ["planks", 10])
	_cheat(s, "give", ["cloth", 5])
	var p0: int = c.stock[R.PLANKS]
	var id := _build(t, s, "research_hut")       # never locked
	var b = c.building(id)
	_staff(s, id, 2)
	_steps(s, 900)
	t.check(c.building_status(b) == "no research set", "status '%s'" % c.building_status(b))
	t.check(c.stock[R.PLANKS] == p0 and b.inp[R.PLANKS] == 0 and b.inp[R.CLOTH] == 0, "inputs used with no project")
	_cmd(s, Commands.research_set(s.tick, "mining"))
	t.check(c.tech.current == "mining", "research_set ignored")
	_steps(s, 1500)
	var pts: int = c.tech.progress("mining")
	t.check(pts > 0 and pts % Defs.RESEARCH_PER_CYCLE == 0, "points %d" % pts)
	var cycles: int = pts / Defs.RESEARCH_PER_CYCLE + _working(c, id)
	var planks_used: int = p0 - c.stock[R.PLANKS] - b.inp[R.PLANKS] - _held(c, R.PLANKS)
	var cloth_used: int = 5 - c.stock[R.CLOTH] - b.inp[R.CLOTH] - _held(c, R.CLOTH)
	t.check(planks_used == 2 * cycles and cloth_used == cycles, "2 planks + 1 cloth -> 5 points: %d planks %d cloth %d points" % [planks_used, cloth_used, pts])

func test_s3_coal_generator_stokes_coal_into_fuel(t) -> void:
	var s = _sim(D.PEACEFUL, POWER_TECH)
	var c = s.colony
	var id := _build(t, s, "coal_generator")      # no pole: nothing burns its fuel
	var b = c.building(id)
	_steps(s, 30)
	t.check(c.building_status(b) == "no fuel", "status '%s'" % c.building_status(b))
	_cheat(s, "give", ["coal", 10])
	_staff(s, id, 1)
	_steps(s, 1200)
	var used: int = 10 - c.stock[R.COAL] - b.inp[R.COAL] - _held(c, R.COAL) - _working(c, id)
	t.check(int(b.fuel) == used * Defs.GEN_FUEL_PER_COAL, "fuel %d for %d coal" % [b.fuel, used])
	t.check(int(b.fuel) == Defs.GEN_FUEL_MAX, "stoker should fill to %d, got %d" % [Defs.GEN_FUEL_MAX, b.fuel])
	t.check(int(b.pw) == 0 and c.power.net_of(id) == 0, "an unconnected generator supplies nothing")

# --- 2. Power ----------------------------------------------------------------------------------

func test_s3_power_poles_join_and_split_networks(t) -> void:
	var s = _sim(D.PEACEFUL, POWER_TECH)
	var c = s.colony
	var p := _area(s, 22, 3)
	t.check(p.x != -1, "no room")
	if p.x == -1:
		return
	var g := _put(t, s, "coal_generator", p.x, p.y)
	var p1 := _put(t, s, "power_pole", p.x + 3, p.y)
	var p2 := _put(t, s, "power_pole", p.x + 10, p.y)
	var p3 := _put(t, s, "power_pole", p.x + 17, p.y)
	var shop := _put(t, s, "machine_shop", p.x + 19, p.y)
	var pw = c.power
	pw.refresh(c)
	t.check(pw.networks.size() == 1, "one network expected, got %d" % pw.networks.size())
	t.check(pw.net_of(g) == g and pw.net_of(shop) == g and pw.net_of(p2) == g, "all on network %d (lowest id)" % g)
	var net: Dictionary = pw.network(g)
	t.check(net.members.size() == 5 and net.poles.size() == 3, "members %s poles %s" % [net.members, net.poles])
	for l in [[g, p1], [p1, p2], [p2, p3], [p3, shop]]:
		t.check(pw.links.has(l), "missing wire %s in %s" % [l, pw.links])
	t.check(not pw.links.has([p1, p3]) and not pw.links.has([p2, shop]), "wire out of range")
	# Take the middle pole away: two networks.
	_cmd(s, Commands.deconstruct(s.tick, p2))
	t.check(c.building(p2) == null, "pole not removed")
	pw.refresh(c)
	t.check(pw.networks.size() == 2, "split: %d networks" % pw.networks.size())
	t.check(pw.net_of(g) != 0 and pw.net_of(shop) != 0 and pw.net_of(g) != pw.net_of(shop), "generator and shop should be on two networks")
	# A new pole in the gap joins them again.
	_put(t, s, "power_pole", p.x + 10, p.y)
	pw.refresh(c)
	t.check(pw.networks.size() == 1 and pw.net_of(shop) == pw.net_of(g), "rejoin failed")
	# A consumer with no pole in reach: not connected, no power.
	var lone := _build(t, s, "machine_shop", c.home + Vector2i(-12, 0))
	_cheat(s, "give", ["coal", 5])
	_staff(s, lone, 1)
	_steps(s, 60)
	var lb = c.building(lone)
	t.check(pw.net_of(lone) == 0, "the lone shop is on network %d" % pw.net_of(lone))
	t.check(pw.ratio_of(lb) == 0 and c.building_status(lb) == "no power", "lone shop: ratio %d status '%s'" % [pw.ratio_of(lb), c.building_status(lb)])

func test_s3_power_brownout_slows_every_consumer(t) -> void:
	var s = _sim(D.PEACEFUL, POWER_TECH)
	var c = s.colony
	var p := _area(s, 26, 7)
	t.check(p.x != -1, "no room")
	if p.x == -1:
		return
	var g1 := _put(t, s, "coal_generator", p.x, p.y)
	_put(t, s, "power_pole", p.x + 3, p.y)
	var s1 := _put(t, s, "machine_shop", p.x + 5, p.y)
	var s2 := _put(t, s, "machine_shop", p.x + 5, p.y + 4)
	var g2 := _put(t, s, "coal_generator", p.x + 18, p.y)
	_put(t, s, "power_pole", p.x + 21, p.y)
	var s3 := _put(t, s, "machine_shop", p.x + 23, p.y)
	for id in [s1, s2, s3]:
		c.building(id).inp[R.IRON] = 60
		_staff(s, id, 1)
	for g in [g1, g2]:
		c.building(g).fuel = Defs.GEN_FUEL_MAX
	_steps(s, 31)
	var pw = c.power
	t.check(pw.net_of(s1) == pw.net_of(s2) and pw.net_of(s1) != pw.net_of(s3), "network layout")
	var n1: Dictionary = pw.network(pw.net_of(s1))
	t.check(n1.supply == 10 and n1.demand == 12 and n1.ratio == 83, "brownout network: supply %d demand %d ratio %d" % [n1.supply, n1.demand, n1.ratio])
	t.check(pw.ratio_of(c.building(s1)) == 83 and pw.ratio_of(c.building(s2)) == 83, "consumers should run at 83")
	t.check(pw.ratio_of(c.building(s3)) == 100, "the full network's shop: %d" % pw.ratio_of(c.building(s3)))
	t.check(c.building_status(c.building(s1)) == "low power", "status '%s'" % c.building_status(c.building(s1)))
	t.check(pw.output_of(c.building(g1)) == 10, "generator output %d" % pw.output_of(c.building(g1)))
	var cyc := _cycles(s, [s1, s2, s3], 2400, [g1, g2])
	var full := _median(cyc[s3])
	var brown := _median(cyc[s1])
	t.check(cyc[s3].size() >= 4 and cyc[s1].size() >= 4, "too few cycles: %s" % [cyc])
	t.check(absi(full - Defs.MACHINE_TICKS) <= 2, "full-power cycle %d ticks, want %d" % [full, Defs.MACHINE_TICKS])
	var slow := brown * 100 / maxi(1, full)
	t.check(slow >= 117 and slow <= 124, "brownout cycle %d vs full %d (%d%%, want ~120)" % [brown, full, slow])

func test_s3_wind_follows_the_weather(t) -> void:
	var w := Defs.WIND_SWING_TICKS
	t.check(Power.wind_pct_at(0, false) == Defs.WIND_PCT[0] and Power.wind_pct_at(w / 2, false) == Defs.WIND_PCT[1], "wind swing ends")
	t.check(Power.wind_pct_at(w / 4, false) == 100 and Power.wind_pct_at(w, false) == Defs.WIND_PCT[0], "wind swing middle / period")
	for tk in [0, 123, w / 3, w - 7, 5 * w + 11]:
		var a: int = Power.wind_pct_at(tk, false)
		t.check(a >= Defs.WIND_PCT[0] and a <= Defs.WIND_PCT[1], "wind %d out of range at %d" % [a, tk])
		t.check(Power.wind_pct_at(tk, true) == 2 * a, "storm should double the wind at %d" % tk)
	Skies.both(func(live): _wind_storm(t, live))

## The storm that turns the wheels twice as fast: any storm of the old clock, a severe gale on Hard under the live sky
## (WeatherDefs.GALE_ON, GALE_WIND_PCT; rain brings no wind there).
func _wind_storm(t, live: bool) -> void:
	var s = _sim(D.HARD if live else D.PEACEFUL, POWER_TECH + ["wind_power"])
	var c = s.colony
	if live:
		Skies.calm(s, 3000)
		s.step()
	var p := _area(s, 3, 1)
	var tb := _put(t, s, "wind_turbine", p.x, p.y)
	var pole := _put(t, s, "power_pole", p.x + 2, p.y)
	var b = c.building(tb)
	c.power.tick_second(c, {})
	var calm: int = c.power.wind_pct(c)
	t.check(calm == Power.wind_pct_at(c.tick, false), "colony wind")
	t.check(c.power.output_of(b) == 4 * calm / 100 and c.power.net_of(tb) == c.power.net_of(pole), "turbine output %d at %d%%" % [c.power.output_of(b), calm])
	t.check(c.power.network(c.power.net_of(tb)).supply == c.power.output_of(b), "network supply")
	if live:
		s.wx_force = PackedInt32Array()
		Weather.force(s, Weather.GALE, c.home.x, c.home.y, 3000, 3)
		s.step()
	else:
		_cheat(s, "weather", ["storm", 30])
	t.check(c.storm_now, "storm cheat")
	c.power.tick_second(c, {})
	var storm: int = c.power.wind_pct(c)
	t.check(storm == 2 * Power.wind_pct_at(c.tick, false), "storm wind %d" % storm)
	t.check(c.power.output_of(b) == 4 * storm / 100, "storm output %d at %d%%" % [c.power.output_of(b), storm])

# --- 3. Tech locks -------------------------------------------------------------------------------

func test_s3_tech_locks_buildings_and_rules(t) -> void:
	var s = _sim(D.PEACEFUL)
	var c = s.colony
	var mp := _mine_spot(s, Defs.Deposit.COAL)
	t.check(mp.x != -1, "no mine spot")
	t.check(s.placement_error("mine", mp.x, mp.y) == "locked: research Mining first", "mine: '%s'" % s.placement_error("mine", mp.x, mp.y))
	var hp: Vector2i = c.home + Vector2i(8, 8)
	t.check(s.placement_error("smelter", hp.x, hp.y) == "locked: research Smelting first", "smelter: '%s'" % s.placement_error("smelter", hp.x, hp.y))
	var n0: int = c.buildings.size()
	_cmd(s, Commands.place(s.tick, "mine", mp.x, mp.y))
	t.check(c.buildings.size() == n0, "a locked mine was placed")
	_cmd(s, Commands.research_set(s.tick, "smelting"))
	t.check(c.tech.current == "", "research_set accepted a node with missing prereqs")
	t.check(_event_has(s, "Can't research that"), "no refusal event for research_set")
	_cmd(s, Commands.research_set(s.tick, "mining"))
	_cheat(s, "research", [Defs.RESEARCH_PER_CYCLE * 4])   # Mining costs 20
	t.check(c.tech.unlocked("mining") and c.tech.current == "", "Mining not finished: progress %d" % c.tech.progress("mining"))
	_put(t, s, "mine", mp.x, mp.y)
	_cheat(s, "unlock_tech", ["smelting"])
	var sm := _build(t, s, "smelter")
	# Rules are locked behind Work orders / Logistics / Roads.
	var stone0: int = c.stock[R.STONE]
	_cmd(s, Commands.set_target(s.tick, sm, 10))
	t.check(not c.building(sm).has("target") and _event_has(s, "research Work orders first"), "set_target not refused")
	_cmd(s, Commands.set_priority(s.tick, sm, 2))
	t.check(not c.building(sm).has("prio"), "set_priority not refused")
	_cmd(s, Commands.set_restock(s.tick, sm, 4))
	t.check(not c.building(sm).has("restock") and _event_has(s, "research Logistics first"), "set_restock not refused")
	_cmd(s, Commands.auto_assign(s.tick, true))
	t.check(not c.auto_assign and _event_has(s, "Can't auto-assign"), "auto_assign not refused")
	var rp: Vector2i = _area(s, 3, 1)
	_cmd(s, Commands.road(s.tick, rp.x, rp.y, rp.x + 2, rp.y))
	t.check(c.roads.is_empty() and c.stock[R.STONE] == stone0 and _event_has(s, "research Roads first"), "road not refused")
	_cheat(s, "unlock_tech", ["work_orders"])
	_cmd(s, Commands.set_target(s.tick, sm, 10))
	_cmd(s, Commands.set_priority(s.tick, sm, 2))
	t.check(int(c.building(sm).get("target", 0)) == 10 and int(c.building(sm).get("prio", 1)) == 2, "rules refused after Work orders")

func test_s3_research_queue_adds_prereqs_and_carries_overflow(t) -> void:
	var s = _sim(D.PEACEFUL)
	var c = s.colony
	_cmd(s, Commands.research_queue(s.tick, "power", "add"))
	t.check(c.tech.current == "mining" and c.tech.queue == ["smelting", "power"], "queue: current '%s' queue %s" % [c.tech.current, c.tech.queue])
	_cheat(s, "research", [c.tech.cost("mining") + 3])
	t.check(c.tech.unlocked("mining") and c.tech.current == "smelting" and c.tech.progress("smelting") == 3, "overflow: current '%s' progress %d" % [c.tech.current, c.tech.progress("smelting")])
	_cmd(s, Commands.research_set(s.tick, "roads"))         # switching keeps banked points
	_cmd(s, Commands.research_set(s.tick, "smelting"))
	t.check(c.tech.progress("smelting") == 3, "banked points lost on switch")
	_cmd(s, Commands.research_queue(s.tick, "", "clear"))
	t.check(c.tech.queue.is_empty(), "queue not cleared")

# --- 4. Automation -------------------------------------------------------------------------------

func test_s3_target_stops_production(t) -> void:
	var s = _sim(D.PEACEFUL, ["work_orders"])
	var c = s.colony
	var id := _build(t, s, "sawmill")
	var b = c.building(id)
	_cheat(s, "give", ["logs", 60])
	_staff(s, id, 2)
	_steps(s, 900)
	t.check(c.produced[R.PLANKS] > 0, "sawmill made nothing")
	_cmd(s, Commands.set_target(s.tick, id, maxi(1, c.stock[R.PLANKS])))
	t.check(int(b.get("target", 0)) > 0, "target not set")
	_steps(s, 300)                                    # cycles under way finish
	var p1: int = c.produced[R.PLANKS]
	t.check(c.building_status(b) == "target reached", "status '%s'" % c.building_status(b))
	_steps(s, 900)
	t.check(c.produced[R.PLANKS] == p1, "made %d planks past the target" % (c.produced[R.PLANKS] - p1))
	for a in c.agents:
		if a.b == id:
			t.check(a.task.get("k", "") != "mill", "a worker is still milling")
	_cmd(s, Commands.set_target(s.tick, id, 0))
	t.check(not b.has("target"), "target 0 should clear the rule")
	_steps(s, 900)
	t.check(c.produced[R.PLANKS] > p1, "no production after the target was cleared")

func test_s3_restock_fills_an_unstaffed_building(t) -> void:
	var s = _sim(D.PEACEFUL, ["mining", "smelting", "work_orders", "logistics"])
	var c = s.colony
	var a := _build(t, s, "smelter")
	var b := _build(t, s, "smelter")
	_cheat(s, "give", ["iron_ore", 10])
	_cheat(s, "give", ["coal", 10])
	_cmd(s, Commands.set_restock(s.tick, a, 4))
	t.check(int(c.building(a).get("restock", 0)) == 4, "restock not set")
	_steps(s, 900)
	var ba = c.building(a)
	var bb = c.building(b)
	t.check(ba.inp[R.IRON_ORE] == 4 and ba.inp[R.COAL] == 4, "restock 4: buffer %d ore %d coal" % [ba.inp[R.IRON_ORE], ba.inp[R.COAL]])
	t.check(bb.inp[R.IRON_ORE] == 0 and bb.inp[R.COAL] == 0, "an unstaffed smelter without restock was filled")
	t.check(c.produced[R.IRON] == 0, "an unstaffed smelter worked")

func test_s3_priority_orders_hauling(t) -> void:
	var s = _sim(D.PEACEFUL, ["mining", "smelting", "work_orders"])
	var c = s.colony
	_build(t, s, "storage")
	var hi := _build(t, s, "smelter")
	var mid := _build(t, s, "smelter")
	var lo := _build(t, s, "smelter")
	_cmd(s, Commands.set_priority(s.tick, hi, 2))
	_cmd(s, Commands.set_priority(s.tick, lo, 0))
	t.check(int(c.building(hi).prio) == 2 and int(c.building(lo).prio) == 0 and not c.building(mid).has("prio"), "priorities not set")
	for id in [hi, mid, lo]:
		c.building(id).out[R.IRON] = 15
	var t_hi := -1
	var t_mid := -1
	var t_lo := -1
	for i in 2400:
		_steps(s, 1)
		var bh = c.building(hi)
		var bm = c.building(mid)
		var bl = c.building(lo)
		if t_hi < 0 and bh.out[R.IRON] - bh.out_res[R.IRON] == 0:
			t_hi = i
		if t_mid < 0 and bm.out[R.IRON] - bm.out_res[R.IRON] <= 2:
			t_mid = i
		if t_lo < 0 and (bl.out_res[R.IRON] > 0 or bl.out[R.IRON] < 15):
			t_lo = i
		if bh.out[R.IRON] + bm.out[R.IRON] + bl.out[R.IRON] == 0:
			break
	t.check(t_hi >= 0 and t_mid >= 0 and t_lo >= 0, "not all served: hi %d mid %d lo %d" % [t_hi, t_mid, t_lo])
	t.check(t_hi <= t_mid and t_mid <= t_lo, "claim order: high done at %d, normal at %d, low started at %d" % [t_hi, t_mid, t_lo])
	t.check(c.building(lo).out[R.IRON] == 0, "low priority never emptied")
	_steps(s, 300)                                    # the last loads reach storage
	t.check(c.stock[R.IRON] == 45, "iron in storage %d" % c.stock[R.IRON])

func test_s3_auto_assign_by_priority_and_target(t) -> void:
	var s = _sim(D.PEACEFUL, ["work_orders", "logistics"])
	var c = s.colony
	t.check(c.agents.size() == Defs.START_COLONISTS, "start colonists")
	var a := _build(t, s, "sawmill")
	var b := _build(t, s, "sawmill")
	var m := _build(t, s, "sawmill")
	_cheat(s, "give", ["logs", 60])
	_cheat(s, "give", ["planks", 5])
	_cmd(s, Commands.set_priority(s.tick, a, 2))
	_cmd(s, Commands.set_priority(s.tick, b, 0))
	_cmd(s, Commands.auto_assign(s.tick, true))
	t.check(c.auto_assign, "auto_assign not on")
	_steps(s, Defs.AUTO_ASSIGN_TICKS + 10)
	var ba = c.building(a)
	var bb = c.building(b)
	var bm = c.building(m)
	t.check(ba.workers == 2 and bm.workers == 2 and bb.workers == 0, "fill by priority: high %d normal %d low %d" % [ba.workers, bm.workers, bb.workers])
	t.check(c.idle_count() == 1, "keep 1 idle for hauling, idle %d" % c.idle_count())
	# The normal one reaches its target: its workers go to the low one.
	_cmd(s, Commands.set_target(s.tick, m, maxi(1, c.stock[R.PLANKS])))
	_steps(s, Defs.AUTO_ASSIGN_TICKS + 10)
	t.check(bm.workers == 0 and bb.workers == 2 and ba.workers == 2, "at target: normal %d low %d high %d" % [bm.workers, bb.workers, ba.workers])
	# A new high-priority opening takes workers from the low one.
	var h2 := _build(t, s, "sawmill")
	_cmd(s, Commands.set_priority(s.tick, h2, 2))
	_steps(s, 2 * Defs.AUTO_ASSIGN_TICKS + 10)
	var bh2 = c.building(h2)
	t.check(bh2.workers == 2 and bb.workers == 0 and c.idle_count() == 1, "steal for high: new %d low %d idle %d" % [bh2.workers, bb.workers, c.idle_count()])

## Crafting buildings whose output is a resource index (smelter, machine shop) get staffed too.
func test_s3_auto_assign_staffs_industry(t) -> void:
	var s = _sim(D.PEACEFUL, POWER_TECH + ["work_orders", "logistics"])
	var c = s.colony
	var sm := _build(t, s, "smelter")
	var row := _power_row(t, s)
	_cmd(s, Commands.auto_assign(s.tick, true))
	_steps(s, Defs.AUTO_ASSIGN_TICKS + 10)
	t.check(c.building(sm).workers == 2, "auto-assign left the smelter at %d workers" % c.building(sm).workers)
	t.check(c.building(row[2]).workers == 1 and c.building(row[0]).workers == 1, "machine shop %d / generator %d workers" % [c.building(row[2]).workers, c.building(row[0]).workers])

# --- 5. Roads -----------------------------------------------------------------------------------

## Ticks for colonist `a` to wander from tile `from` to tile `to` (-1 if it never arrives).
func _walk_ticks(s, a: Dictionary, from: Vector2i, to: Vector2i) -> int:
	var c = s.colony
	c._release(a)
	a.path = []
	a.wait = 0
	a.x = from.x * Defs.SUB + Defs.SUB / 2
	a.y = from.y * Defs.SUB + Defs.SUB / 2
	a.task = {"k": "wander", "s": "go", "t": Defs.tkey(to.x, to.y)}
	for i in 900:
		_steps(s, 1)
		if a.task.get("k", "") != "wander":
			return i + 1
	return -1

## Ticks for the hero to walk east from tile `from` until it reaches tile column `to_x`.
func _hero_ticks(s, from: Vector2i, to_x: int) -> int:
	s.hero_x = from.x * Defs.SUB + Defs.SUB / 2
	s.hero_y = from.y * Defs.SUB + Defs.SUB / 2
	s.prev_x = s.hero_x
	s.prev_y = s.hero_y
	s.enqueue(Commands.move(s.tick, 1, 0))
	var n := -1
	for i in 600:
		_steps(s, 1)
		if Defs.wrap_dx(s.hero_x / Defs.SUB, to_x) >= 0:
			n = i + 1
			break
	_cmd(s, Commands.move(s.tick, 0, 0))
	return n

func test_s3_roads_speed_up_walking_and_cost_stone(t) -> void:
	var s = _sim(D.PEACEFUL, ["mining", "roads"])
	var c = s.colony
	_cheat(s, "give", ["stone", 60])
	_road_only = true
	var p := _area(s, 16, 1, c.home + Vector2i(14, 6))
	_road_only = false
	t.check(p.x != -1, "no straight stretch")
	if p.x == -1:
		return
	var a: Dictionary = c.agents[0]
	var from := p
	var to := Vector2i(posmod(p.x + 14, Defs.WORLD_W), p.y)
	var off_col := _walk_ticks(s, a, from, to)
	var off_hero := _hero_ticks(s, from, to.x)
	var stone0: int = c.stock[R.STONE]
	_cmd(s, Commands.road(s.tick, p.x, p.y, p.x + 15, p.y))
	t.check(c.roads.size() == 16 and c.is_road(p.x + 7, p.y), "road run: %d tiles" % c.roads.size())
	t.check(stone0 - c.stock[R.STONE] == 16 * Defs.ROAD_COST, "road paid %d stone" % (stone0 - c.stock[R.STONE]))
	var on_col := _walk_ticks(s, a, from, to)
	var on_hero := _hero_ticks(s, from, to.x)
	t.check(off_col > 0 and on_col > 0 and off_hero > 0 and on_hero > 0, "walks: %d %d %d %d" % [off_col, on_col, off_hero, on_hero])
	var col_pct := off_col * 100 / maxi(1, on_col)
	var hero_pct := off_hero * 100 / maxi(1, on_hero)
	t.check(col_pct >= 135 and col_pct <= 160, "colonist on road: %d ticks vs %d off (%d%%)" % [on_col, off_col, col_pct])
	t.check(hero_pct >= 135 and hero_pct <= 160, "hero on road: %d ticks vs %d off (%d%%)" % [on_hero, off_hero, hero_pct])
	# Removing refunds the stone.
	_cmd(s, Commands.road_remove(s.tick, p.x, p.y, p.x + 15, p.y))
	t.check(c.roads.is_empty() and c.stock[R.STONE] == stone0, "road_remove: %d tiles left, stone %d (was %d)" % [c.roads.size(), c.stock[R.STONE], stone0])
	# A building placed over road takes it up (refunded).
	s.hero_x = c.home.x * Defs.SUB
	s.hero_y = c.home.y * Defs.SUB
	_road_only = true
	var q := _area(s, 2, 2, c.home + Vector2i(-10, 6))
	_road_only = false
	_cmd(s, Commands.road(s.tick, q.x, q.y, q.x + 1, q.y + 1))   # L: 3 tiles, 2 under the footprint
	t.check(c.roads.size() == 3, "L run %d tiles" % c.roads.size())
	var stone1: int = c.stock[R.STONE]
	_put(t, s, "storage", q.x, q.y, false)
	t.check(not c.is_road(q.x, q.y) and not c.is_road(q.x + 1, q.y) and not c.is_road(q.x + 1, q.y + 1), "road left under a building")
	t.check(c.stock[R.STONE] == stone1 + 3 * Defs.ROAD_COST, "road under a building not refunded: %d -> %d" % [stone1, c.stock[R.STONE]])

# --- 6. Fire -----------------------------------------------------------------------------------

func test_s3_peaceful_never_burns(t) -> void:
	var s = _sim(D.PEACEFUL, ["mining"])
	var c = s.colony
	var id := _build(t, s, "storage")
	_cheat(s, "start_fire", [id])
	_steps(s, 60)
	t.check(int(c.building(id).get("fire", 0)) == 0, "a Peaceful fire kept burning")
	_cheat(s, "weather", ["storm", 90])
	_steps(s, 2700)
	for b in c.buildings:
		t.check(int(b.get("fire", 0)) == 0, "%s burning on Peaceful" % b.kind)
	t.check(not _fx_has(s, "lightning", id), "lightning on Peaceful")

func test_s3_fire_spreads_to_wood_and_burns_out_on_chill(t) -> void:
	var s = _sim(D.CHILL, ["mining"])
	var c = s.colony
	var p := _area(s, 5, 6)
	t.check(p.x != -1, "no room")
	if p.x == -1:
		return
	var w1 := _put(t, s, "sawmill", p.x, p.y)
	var w2 := _put(t, s, "storage", p.x + 3, p.y)
	var st := _put(t, s, "warehouse", p.x, p.y + 3)
	t.check(Defs.burns("sawmill") and Defs.burns("storage") and not Defs.burns("warehouse"), "wooden kinds")
	for id in [w1, w2, st]:
		c.building(id).unreach = FAR          # nobody comes to douse: let it run its course
	c.building(w1).out[R.PLANKS] = 3
	_cheat(s, "start_fire", [w1])
	t.check(_fx_has(s, "fire_start", w1), "no fire_start fx")
	var spread := false
	var stone_lit := false
	for i in (Defs.FIRE_BURNOUT[D.CHILL] + 5) * 30:
		_steps(s, 1)
		spread = spread or int(c.building(w2).get("fire", 0)) > 0
		stone_lit = stone_lit or int(c.building(st).get("fire", 0)) > 0
	t.check(spread and _fx_has(s, "fire_spread", w2), "the fire never spread to the wooden neighbour")
	t.check(not stone_lit, "the fire spread to the stone warehouse")
	var b1 = c.building(w1)
	t.check(b1 != null, "Chill burned the building down")
	if b1 != null:
		t.check(_fx_has(s, "fire_burnout", w1), "no burnout fx")
		t.check(b1.out[R.PLANKS] == 0, "buffers kept after a burnout")
		t.check(int(b1.get("fire", 0)) == 0 or _fx_has(s, "fire_spread", w1), "still burning after %d s" % Defs.FIRE_BURNOUT[D.CHILL])

func test_s3_colonists_douse_fires(t) -> void:
	var s = _sim(D.CHILL, ["mining"])
	var c = s.colony
	var id := _build(t, s, "storage")
	_cheat(s, "start_fire", [id])
	t.check(int(c.building(id).get("fire", 0)) > 0, "start_fire cheat")
	var out := false
	for i in 120:
		_steps(s, 30)
		if int(c.building(id).get("fire", 0)) == 0:
			out = true
			break
	t.check(out and _fx_has(s, "fire_out", id), "colonists didn't put the fire out")
	t.check(not _fx_has(s, "fire_burnout", id), "it burned out instead of being doused")

func test_s3_hard_fire_destroys_the_building(t) -> void:
	var s = _sim(D.HARD, ["mining"])
	var c = s.colony
	var id := _build(t, s, "storage")
	c.building(id).unreach = FAR
	_cheat(s, "start_fire", [id])
	_steps(s, (Defs.FIRE_DESTROY[D.HARD] + 2) * 30)
	t.check(c.building(id) == null, "Hard: the building survived %d s of fire" % Defs.FIRE_DESTROY[D.HARD])
	t.check(_fx_has(s, "fire_destroyed", id), "no fire_destroyed fx")

func test_s3_lightning_sets_wood_alight_in_storms(t) -> void:
	var s = _sim(D.HARD, ["mining"])
	var c = s.colony
	var id := _build(t, s, "storage")
	c.building(id).unreach = FAR
	_cheat(s, "weather", ["storm", 400])
	var hit := -1
	for i in 400:
		_steps(s, 30)
		for e in s.fx:
			if e.k == "lightning" and hit < 0:
				hit = int(e.id)
		if hit >= 0:
			break
	t.check(hit >= 0, "no lightning on Hard in a 400 s storm")
	if hit >= 0:
		t.check(Defs.burns(c.building(hit).kind), "lightning hit a fireproof %s" % c.building(hit).kind)
		t.check(_fx_has(s, "fire_start", hit) and int(c.building(hit).get("fire", 0)) > 0, "lightning didn't set it alight")

# --- 7. Wear --------------------------------------------------------------------------------------

func test_s3_wear_slows_and_never_happens_on_peaceful(t) -> void:
	var s = _sim(D.PEACEFUL, POWER_TECH)
	var c = s.colony
	var row := _power_row(t, s)
	var shop = c.building(row[2])
	shop.inp[R.IRON] = 60
	_staff(s, shop.id, 1)
	var fresh: Array = _cycles(s, [shop.id], 1000, [row[0]])[shop.id]
	t.check(int(shop.get("wear", 0)) == 0 and int(c.building(row[0]).get("wear", 0)) == 0, "wear on Peaceful")
	_cheat(s, "wear", [shop.id, 100])
	t.check(int(shop.wear) == 100, "wear cheat")
	var worn: Array = _cycles(s, [shop.id], 1600, [row[0]])[shop.id]
	t.check(fresh.size() >= 3 and worn.size() >= 3, "cycles %s / %s" % [fresh, worn])
	var f := _median(fresh)
	var w := _median(worn)
	t.check(absi(w - 2 * f) <= 3, "100%% wear should halve the speed: %d vs %d ticks" % [w, f])

func test_s3_wear_rises_and_a_part_repairs_it(t) -> void:
	var s = _sim(D.CHILL, POWER_TECH)
	var c = s.colony
	var row := _power_row(t, s)
	var gen = c.building(row[0])
	var shop = c.building(row[2])
	shop.inp[R.IRON] = 60
	_staff(s, shop.id, 1)
	_cheat(s, "wear", [shop.id, Defs.WEAR_REPAIR_AT - 1])
	var hit := -1
	for i in 2400:
		if i % 30 == 0:
			gen.fuel = Defs.GEN_FUEL_MAX
		_steps(s, 1)
		if int(shop.wear) >= Defs.WEAR_REPAIR_AT:
			hit = i
			break
	t.check(hit >= 0, "a running machine didn't wear (wear %d)" % int(shop.wear))
	t.check(int(gen.get("wear_t", 0)) > 0 or int(gen.get("wear", 0)) > 0, "the generator that ran didn't wear")
	t.check(c.building_status(shop) == "worn", "status '%s'" % c.building_status(shop))
	_cheat(s, "give", ["parts", 1])
	var fixed := false
	for i in 1800:
		if i % 30 == 0:
			gen.fuel = Defs.GEN_FUEL_MAX
		_steps(s, 1)
		if int(shop.wear) == 0:
			fixed = true
			break
	t.check(fixed and _fx_has(s, "repaired", shop.id), "no repair (wear %d)" % int(shop.wear))

# --- 8. Saves -------------------------------------------------------------------------------------

func _stage3_colony(t):
	var s = _sim(D.CHILL, POWER_TECH + ["work_orders", "logistics", "roads"])
	var c = s.colony
	_cmd(s, Commands.research_set(s.tick, "better_tools"))
	_cheat(s, "research", [10])
	_cheat(s, "give", ["stone", 30])
	_cheat(s, "give", ["coal", 10])
	var rp := _area(s, 6, 1, c.home + Vector2i(-8, -8))
	_cmd(s, Commands.road(s.tick, rp.x, rp.y, rp.x + 5, rp.y))
	var mp := _mine_spot(s, Defs.Deposit.COAL)
	var mine := _put(t, s, "mine", mp.x, mp.y)
	_staff(s, mine, 2)
	var sm := _build(t, s, "smelter")
	_cmd(s, Commands.set_target(s.tick, mine, 500))
	_cmd(s, Commands.set_restock(s.tick, sm, 4))
	_cmd(s, Commands.set_priority(s.tick, sm, 2))
	var row := _power_row(t, s)
	_staff(s, row[0], 1)
	_staff(s, row[2], 1)
	_cheat(s, "wear", [row[2], 30])
	_cmd(s, Commands.auto_assign(s.tick, true))
	_steps(s, 600)
	var st := _build(t, s, "storage")
	_cheat(s, "start_fire", [st])
	_steps(s, 45)
	t.check(not c.roads.is_empty() and not c.mined.is_empty(), "roads / mined empty")
	t.check(int(c.building(st).get("fire", 0)) > 0, "fire not burning at save time")
	t.check(int(c.building(row[0]).get("fuel", 0)) > 0, "no generator fuel at save time")
	t.check(c.tech.progress("better_tools") == 10 and c.auto_assign, "tech / auto-assign")
	return s

func test_s3_save_roundtrip(t) -> void:
	Skies.both(func(live): _s3_save_roundtrip(t, live))

func _s3_save_roundtrip(t, live: bool) -> void:
	var a = _stage3_colony(t)
	var path: String = t.tmp_dir + "s3_save.json"
	t.check(SaveSystem.save_file(path, a, 1) == "", "save failed")
	t.check(_has_version(FileAccess.get_file_as_string(path), Skies.save_version(live)), "not a current-version save")
	var b = Sim.new()
	t.check(SaveSystem.load_file(path, b) == "", "load failed")
	t.check(not a.fx.is_empty() and b.fx.is_empty(), "fx should not be saved")
	t.check(a.state_hash() == b.state_hash(), "state differs right after load")
	var bc = b.colony
	t.check(bc.tech.progress("better_tools") == 10 and bc.tech.current == "better_tools" and bc.tech.unlocked("machining"), "tech lost")
	t.check(bc.roads.size() == a.colony.roads.size() and bc.mined == a.colony.mined and bc.auto_assign, "roads / mined / auto-assign lost")
	t.check(bc.power.networks.size() == a.colony.power.networks.size(), "power not rebuilt after load")
	for i in 3:
		_steps(a, 300)
		_steps(b, 300)
		t.check(a.state_hash() == b.state_hash(), "loaded game diverged by tick %d" % a.tick)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))

## A v4 save (stage 2: 11 resources, no stage 3 keys) loads with stage 3 defaults and re-saves at the current version.
func test_s3_migrates_v4_saves(t) -> void:
	Skies.under(false, func(_live): _s3_migrates_v4_saves(t))   # such a save is older than the sun and the weather

func _s3_migrates_v4_saves(t) -> void:
	var s = _sim(D.CHILL)
	_build(t, s, "storage")
	var saw := _build(t, s, "sawmill")
	_cheat(s, "give", ["logs", 40])
	_staff(s, saw, 2)
	_steps(s, 600)
	var d: Dictionary = JSON.parse_string(SaveSystem.to_json(s, 1))
	d["version"] = 4
	var cd: Dictionary = d["sim"]["colony"]
	for k in ["tech", "roads", "mined", "auto_assign"]:
		t.check(cd.has(k), "v5 colony lacks %s" % k)
		cd.erase(k)
	for k in ["stock", "stock_reserved", "produced"]:
		cd[k] = (cd[k] as Array).slice(0, 11)
	for b in cd["buildings"]:
		for f in ["delivered", "incoming", "out", "out_res", "inp", "inp_inc"]:
			b[f] = (b[f] as Array).slice(0, 11)
	var b = Sim.new()
	t.check(SaveSystem.from_json(JSON.stringify(d), b) == "", "v4 load failed")
	var bc = b.colony
	t.check(bc.tech.current == "" and bc.tech.queue.is_empty() and not bc.tech.unlocked("mining"), "v4: tech not empty")
	t.check(bc.roads.is_empty() and bc.mined.is_empty() and not bc.auto_assign, "v4: stage 3 defaults")
	t.check(bc.stock.size() == Defs.RES_COUNT and bc.building(saw).out.size() == Defs.RES_COUNT, "v4: arrays not padded")
	t.check(b.state_hash() == s.state_hash(), "a migrated v4 save should equal the unbroken game")
	_steps(s, 600)
	_steps(b, 600)
	t.check(b.state_hash() == s.state_hash(), "migrated game diverged")
	t.check(_has_version(SaveSystem.to_json(b, 1)), "re-save is not the current version")

# --- 9. Determinism -------------------------------------------------------------------------------

func _script_run(t, extra: bool) -> int:
	var s = _sim(D.CHILL)
	var c = s.colony
	var mp := _mine_spot(s, Defs.Deposit.IRON)
	var hp := _area(s, 2, 2, c.home + Vector2i(6, -6))
	var tk: int = s.tick
	s.enqueue(Commands.cheat(tk + 5, "unlock_tech", ["mining"]))
	s.enqueue(Commands.cheat(tk + 6, "unlock_tech", ["roads"]))
	s.enqueue(Commands.cheat(tk + 7, "unlock_tech", ["work_orders"]))
	s.enqueue(Commands.cheat(tk + 8, "give", ["planks", 60]))
	s.enqueue(Commands.cheat(tk + 9, "give", ["logs", 40]))
	s.enqueue(Commands.cheat(tk + 10, "give", ["cloth", 6]))
	s.enqueue(Commands.place(tk + 20, "mine", mp.x, mp.y))
	s.enqueue(Commands.place(tk + 21, "research_hut", hp.x, hp.y))
	s.enqueue(Commands.research_set(tk + 30, "smelting"))
	s.enqueue(Commands.road(tk + 40, c.home.x + 3, c.home.y + 3, c.home.x + 9, c.home.y + 5))
	s.enqueue(Commands.auto_assign(tk + 50, false))
	s.enqueue(Commands.research_queue(tk + 60, "power", "add"))
	s.enqueue(Commands.cheat(tk + 600, "weather", ["storm", 20]))
	if extra:
		s.enqueue(Commands.cheat(tk + 700, "give", ["coal", 1]))
	_steps(s, 900)
	var mine = null
	for b in c.buildings:
		if b.kind == "mine":
			mine = b
	if mine != null and mine.done:
		_cmd(s, Commands.set_workers(s.tick, mine.id, 2))
		_cmd(s, Commands.set_target(s.tick, mine.id, 40))
	_cheat(s, "start_fire", [])
	_steps(s, 1200)
	return s.state_hash()

func test_s3_determinism(t) -> void:
	var a := _script_run(t, false)
	var b := _script_run(t, false)
	var x := _script_run(t, true)
	t.check(a == b, "same seed and commands gave different states")
	t.check(a != x, "an extra command changed nothing (hash too weak?)")

## Lane sun-a (perf-late P1, compact saves): the save text names the current version as its last key (sorted keys),
## pretty-printed ("version": N) or compact JSON. Same check as test_stage2._has_version.
static func _has_version(text: String, v: int = SaveSystem.SAVE_VERSION) -> bool:
	var tail := text.strip_edges().right(48).replace("\n", "").replace("\t", "").replace(" ", "")
	return tail.ends_with("\"version\":%d}" % v)
