extends SceneTree
## Can a city with building levels 6 and 7 feed, power and supply itself? Measures only; changes nothing in the game.
##   godot --headless --path . -s tools/qa/towers_long.gd -- --seed=1 --side=a --days=120 --families=120 --secs=9000
## side a: levels stop at 5. side b: 6 and 7 researched and a tower district painted round the centre.
## side big: b with a large city in which a few buildings are RAISED for nothing: power stations on day 2, level 6 on
## day 5, level 7 on day 10 (raised, not grown). side biga: the same large city as side a, nothing raised.
## The town is the Developed city (chartered, normal stock). Every game hour a simple player acts by the real commands.
## Lines: B building goods (stock, made a day by the town and by companies, the town's makers), P people/food/power, L levels, M money/prices, W orders waiting, G why homes and works do not grow, V their mean score by part, Y why no company grows, T time per
## tick (every --every days); S one line per step to level 6 or 7; END at the end. --secs ends a run early, said in END.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Commands = preload("res://sim/commands.gd")
const Colony = preload("res://sim/colony.gd")
const HostColony = preload("res://sim/citizens/host_colony.gd")
const Tech = preload("res://sim/tech.gd")
const Levels = preload("res://sim/levels.gd")
const LG = preload("res://sim/levels_growth.gd")
const Power = preload("res://sim/power.gd")
const DevCity = preload("res://sim/dev_city.gd")
const CE = preload("res://sim/econ/commands_econ.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const Pathfind = preload("res://sim/pathfind.gd")

const HOUR := 750                       # ticks: a day is 18000
const OPEN_MAX := 8                     # public sites and upgrades the player keeps open at once
const FREE_MIN := 8                     # colonists the player leaves without a post
const FAMS := ["homes", "works", "farm", "storage", "power", "gather", "ranch", "mine", "research"]
const SHOW := ["glass", "concrete", "electronics", "alloy", "steel", "food", "bread"]
const RESERVES := {"planks": 200, "cut_stone": 80, "bricks": 80, "steel": 120, "concrete": 120, "glass": 60,
	"electronics": 60, "alloy": 40, "coal": 200, "parts": 60, "iron": 60, "stone": 100, "logs": 200}

const FOOD_GOODS := ["food", "wheat", "flour", "bread", "meat"]
const BUILD_GOODS := ["logs", "planks", "stone", "cut_stone", "bricks", "iron", "steel", "concrete", "glass"]
const R = Defs.Res

var makers := {}                        # the town's own makers: resource -> [low mark, kind, most]
var s
var c
var e
var seed_v := 1
var side := "a"
var days := 10
var fams := 120
var secs := 0
var every := 5
var t0 := 0

var refuse := {}                        # "kind: reason" -> times
var did := {}                           # what the player did -> times
var lvwas := {}                         # building id -> level last hour
var watch := []                         # steps to look at a day later
var steps := {4: 0, 5: 0, 6: 0, 7: 0}
var first := {5: "", 6: "", 7: ""}
var out_l7 := []                        # works, farms... at level 7 outside the district
var after_n := 0
var after_brown := 0
var hours := 0
var brown_h := 0
var ph = null                           # counts the dark hours of the town's coal stations by cause (reads only)
var brown_all := 0
var low_ratio := 100
var tk_sum := 0
var tk_n := 0
var tk_max := 0
var produced0 := []
var people0 := 0
var hunger0 := 0
var pantry0 := []
var stuck := {}                         # order key -> first day seen waiting
var stuck_said := {}
var firm_was := {}                      # firm -> its units made since its day began, an hour ago
var firm_made := {}                     # good -> units the companies made since the last report
var hour_n := 0
var road_wait := {}                     # building id -> game hour before which no road is tried again
var pole_wait := {}                     # building id -> game hour before which no pole is tried again
var farm_ring := 3                      # the ring the last farm with room for a field was found on


func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		var kv := String(a).trim_prefix("--").split("=")
		if kv.size() < 2:
			continue
		match kv[0]:
			"seed": seed_v = int(kv[1])
			"side": side = kv[1]
			"days": days = int(kv[1])
			"families": fams = int(kv[1])
			"secs": secs = int(kv[1])
			"every": every = int(kv[1])
	quit(run())


func say(x: String) -> void:
	print(x)


func tag() -> String:
	return "seed=%d side=%s day=%d" % [seed_v, side, int(s.tick) / Defs.DAY_TICKS]


func add(d: Dictionary, k: String, n: int = 1) -> void:
	d[k] = int(d.get(k, 0)) + n


func run() -> int:
	t0 = Time.get_ticks_msec()
	Colony.prof_on = false
	Sim.prof_on = false
	makers = {R.LOGS: [80, "woodcutter", 12], R.STONE: [60, "quarry", 8], R.COAL: [80, "mine", 6], R.IRON_ORE: [30, "mine", 6],
		R.PLANKS: [120, "sawmill", 8], R.CUT_STONE: [40, "mason", 6], R.IRON: [40, "smelter", 3], R.PARTS: [20, "machine_shop", 3],
		R.BRICKS: [40, "kiln", 2], R.STEEL: [60, "steel_mill", 3], R.CONCRETE: [60, "cement_works", 1], R.GLASS: [20, "glassworks", 1],
		R.ELECTRONICS: [30, "electronics_plant", 2], R.ALLOY: [20, "alloy_foundry", 2]}
	s = Sim.new()
	Sim.citizens_new_worlds = true
	s.new_game(seed_v)
	Sim.citizens_new_worlds = false
	var made: Dictionary = DevCity.setup_new(s, fams, false)
	c = s.colony
	e = c.econ
	if e == null or not e.chartered():
		say("END seed=%d side=%s FAIL no chartered city: %s" % [seed_v, side, str(made).left(300)])
		return 1
	for n in Tech.LEVELS_NODES:
		c.tech.done[n.id] = true
	var towers := side == "b" or side == "big"
	if not towers:
		c.tech.done.erase("skyscrapers")
		c.tech.done.erase("arcologies")
	for k in ["house", "warehouse", "farm", "ranch", "sawmill", "coal_generator", "mine", "research_hut"]:
		for lv in range(1, 6):               # every tech a level up to 5 asks for, on every side
			for g in Levels.gate_techs(k, lv):
				c.tech.done[g] = true
	c.tech.done["power"] = true
	if made.get("missed", []).size() > 20:   # no room on this map: such a city has no farms and no works
		say("END seed=%d side=%s FAIL the city did not fit: %d buildings missing" % [seed_v, side, made.missed.size()])
		return 1
	people0 = int(c.population())
	say("START seed=%d side=%s families=%d people=%d buildings=%d missed=%s L6=%s L7=%s setup_ms=%d" % [seed_v, side, fams,
		e.households.pop_total(), c.buildings.size(), str(made.get("missed", [])).left(120), c.tech.level_unlocked(6),
		c.tech.level_unlocked(7), Time.get_ticks_msec() - t0])
	if towers:
		var h: Vector2i = c.home
		var why: String = e.apply_command(CE.district_paint(s.tick, h.x - 32, h.y - 32, h.x + 31, h.y + 31, true), c)
		say("DISTRICT seed=%d side=%s 64x64 round the centre: %s" % [seed_v, side, "painted" if why == "" else "REFUSED " + why])
	for g in RESERVES:
		var why2: String = e.apply_command(CE.set_reserve(s.tick, g, int(RESERVES[g])), c)
		if why2 != "":
			add(refuse, "reserve %s: %s" % [g, why2])
	for b in c.buildings:
		lvwas[int(b.id)] = Levels.lv(b)
	_mark()
	var end := "all days"
	for d in days:
		if side == "big":
			_raise_big(d)
		for h2 in Defs.DAY_TICKS / HOUR:
			_player()
			for i in HOUR:
				var u := Time.get_ticks_usec()
				s.step()
				u = Time.get_ticks_usec() - u
				tk_sum += u
				tk_n += 1
				tk_max = maxi(tk_max, u)
				if ph != null:
					ph.tick()
			_hour()
		Pathfind.fail_log.clear()
		if (d + 1) % every == 0 or d + 1 == days:
			_report()
		if secs > 0 and Time.get_ticks_msec() - t0 > secs * 1000:
			end = "clock limit"
			break
	if int(s.tick) / Defs.DAY_TICKS % every != 0 and end == "clock limit":
		_report()
	_final(end)
	return 0


# --- The started big city: a few buildings raised through the game's own end of an upgrade ----------------------------

func _raise_big(day: int) -> void:
	if day == 2:                         # power stations: placed at their level near the centre
		for lv in [7, 6]:
			_stand("coal_generator", lv)
	elif day == 5:
		for w in [["homes", 6, 2], ["farm", 6, 1], ["works", 6, 2]]:
			_raise_some(w[0], w[1], w[2])
	elif day == 10:
		for w in [["homes", 7, 1], ["farm", 7, 2], ["works", 7, 2]]:
			var left := _raise_some(w[0], w[1], w[2])
			if left > 0 and w[0] != "homes":  # none stands in the district: the town's own are placed there at level 7
				for i in left:
					_stand("farm" if w[0] == "farm" else "sawmill", 7)


func _stand(kind: String, lv: int) -> void:
	var p := _spot_lv(kind, c.home, lv, 4)
	var id: int = c.place_checked(kind, p.x, p.y, lv) if p.x >= 0 else 0
	if id > 0:
		c.debug_complete(id)
	say("RAISED %s new public %s L%d: %s" % [tag(), kind, lv, "stands" if id > 0 else "no free spot"])


## Returns how many are still missing. The reason of every building that could not be raised is said.
func _raise_some(fam: String, to: int, n: int) -> int:
	var left := n
	var why := {}
	for b in _near_first():
		if left <= 0:
			break
		if not b.done or b.has("up") or b.has("eup") or b.has("ab") or Levels.family(b.kind) != fam or Levels.max_level(b.kind) < to or Levels.lv(b) >= to:
			continue
		var r := Levels.NO_DISTRICT if Levels.needs_district(b.kind, to) and not Levels.in_district(c, b.x, b.y, b.w, b.h) else _raise(b, to)
		if r == "":
			left -= 1
		else:
			add(why, r)
	say("RAISED %s %s to L%d: %d of %d, could not: %s" % [tag(), fam, to, n - left, n, _d(why)])
	return left


func _raise(b, to: int) -> String:
	while Levels.lv(b) < to:
		var n := Levels.lv(b) + 1
		if Levels.needs_district(String(b.kind), n) and not Levels.in_district(c, b.x, b.y, b.w, b.h):
			return Levels.NO_DISTRICT
		if b.has("eo") or int(b.get("own", 0)) > 0:
			var cell := Defs.tkey(b.x, b.y)
			if not c.econ_lot_fits(cell, n):
				return "no room"
			c.econ_upgrade_begin(cell, int(b.get("eo", 0)), n)
			if not c.econ_upgrade_end(cell, true) or Levels.lv(b) < n:
				return "no room at the end"
			c.company_level_up(b, n)
		else:
			var why: String = Levels.apply_upgrade(c, Commands.upgrade(s.tick, int(b.id), n))
			if why != "":
				return why
			Levels.finish_upgrade(c, b)
			if Levels.lv(b) < n:
				return "did not finish"
	return ""


func _near_first() -> Array:
	var a: Array = c.buildings.duplicate()
	var h: Vector2i = c.home
	a.sort_custom(func(p, q):
		var dp := Defs.tile_dist(Vector2i(p.x, p.y), h)
		var dq := Defs.tile_dist(Vector2i(q.x, q.y), h)
		return dp < dq if dp != dq else int(p.id) < int(q.id))
	return a


func _spot_lv(kind: String, near: Vector2i, lv: int, r0: int) -> Vector2i:
	for r in range(r0, 40):
		for oy in range(-r, r + 1):
			for ox in range(-r, r + 1):
				if maxi(absi(ox), absi(oy)) != r:
					continue
				var x := posmod(near.x + ox, Defs.WORLD_W)
				if s.placement_error(kind, x, near.y + oy, lv) == "":
					return Vector2i(x, near.y + oy)
	return Vector2i(-1, -1)


# --- The player: once a game hour, only real commands -----------------------------------------------------------------

func _public(b) -> bool:
	return not b.has("eo") and int(b.get("own", 0)) == 0


func _player() -> void:
	hour_n += 1
	if hour_n % 2 == 0:
		return
	var open := 0
	for b in c.buildings:
		if _public(b) and (not b.done or b.has("up")) and b.kind != "power_pole":
			open += 1
	_roads()
	_poles()
	_post()
	if open >= OPEN_MAX:
		return
	for f in [_gens, _food, _store, _services, _goods]:
		open += int(f.call())
		if open >= OPEN_MAX:
			return


func _place(kind: String, x: int, y: int) -> bool:
	var why: String = s.placement_error(kind, x, y)
	if why != "":
		add(refuse, "place %s: %s" % [kind, why])
		return false
	s._apply(Commands.place(s.tick, kind, x, y))
	add(did, "place " + kind)
	return true


func _place_near(kind: String, near: Vector2i, r0: int = 2) -> bool:
	var wr: String = c.works_refused(kind)
	if wr != "":
		add(refuse, "place %s: %s" % [kind, wr])
		return false
	var p: Vector3i = DevCity._spot(s, kind, near, r0, false)
	if p.x < 0:
		add(refuse, "place %s: no free spot" % kind)
		return false
	return _place(kind, p.x, p.y)


func _up(b) -> bool:
	var to := Levels.lv(b) + 1
	if b.has("up") or to > Levels.max_level(b.kind):
		return false
	var why: String = Levels.can_upgrade(c, b, to)
	if why != "":
		add(refuse, "raise %s to L%d: %s" % [b.kind, to, why])
		return false
	s._apply(Commands.upgrade(s.tick, int(b.id), to))
	if not b.has("up"):
		add(refuse, "raise %s to L%d: command did nothing" % [b.kind, to])
		return false
	add(did, "raise %s to L%d" % [b.kind, to])
	return true


## The lowest public building of these kinds is raised a level, else a new one is placed (at most `most` stand).
func _more(kind: String, most: int, at_once: int = 1) -> int:
	var low = null
	var n := 0
	var busy := 0
	for b in c.buildings:
		if b.kind != kind or not _public(b):
			continue
		n += 1
		if not b.done or b.has("up"):
			busy += 1
			if busy >= at_once:
				return 0
			continue
		if low == null or Levels.lv(b) < Levels.lv(low):
			low = b
	if low != null and n >= mini(3, most) and _up(low):
		return 1
	if n < most and _place_near(kind, c.home):
		return 1
	return 1 if low != null and _up(low) else 0


func _roads() -> void:
	var laid := 0
	for b in c.buildings:
		if laid >= 20:
			return
		if not b.done or not Levels.has_levels(b.kind) or int(road_wait.get(int(b.id), 0)) > hour_n:
			continue
		if LG._ring_has_road(c, b.x, b.y, b.w, b.h):
			continue
		road_wait[int(b.id)] = hour_n + 72
		var tries := 0
		for t in _ring(b):
			if tries >= 3:
				break
			var k := Defs.tkey(t.x, t.y)
			if s.world.blocked.has(k) or not s.world.passable(t.x, t.y):
				continue
			tries += 1
			var n0: int = s.events.size()
			s._apply(Commands.road(s.tick, t.x, t.y))
			if c.is_road(t.x, t.y):
				laid += 1
				add(did, "road tile")
				break
			add(refuse, "road tile: " + (str(s.events[-1]).left(90) if s.events.size() > n0 else "no reason given"))


func _ring(b) -> Array:
	var out := []
	for i in range(0, int(b.w)):
		out.append(Vector2i(posmod(b.x + i, Defs.WORLD_W), b.y + b.h))
		out.append(Vector2i(posmod(b.x + i, Defs.WORLD_W), b.y - 1))
	for j in range(0, int(b.h)):
		out.append(Vector2i(posmod(b.x - 1, Defs.WORLD_W), b.y + j))
		out.append(Vector2i(posmod(b.x + b.w, Defs.WORLD_W), b.y + j))
	return out


## The network with the most power (the first of equals), else null.
func _main_net():
	var best = null
	for n in c.power.networks:
		if int(n.supply) > 0 and (best == null or int(n.supply) > int(best.supply)):
			best = n
	return best


## Poles step by step from the main network (its poles and the pole sites joined to them) to every building that stands
## off it and makes or can use power; power stations first. Power.net_of is 0 for a building on no network.
func _poles() -> void:
	var main = _main_net()
	var mid: int = int(main.id) if main != null else 0
	var on := []
	var off := []
	for b in c.buildings:
		if b.kind == "power_pole":
			(on if main == null or c.power.net_of(int(b.id)) == mid else off).append(Vector2i(b.x, b.y))
	if on.is_empty():
		return
	var link := Power.link_range(c)
	var reach := Power.reach_range(c)
	var i := 0
	while i < on.size():                 # pole sites and other networks within a link of a joined pole
		for q in off.duplicate():
			if Defs.tile_dist(q, on[i]) <= link:
				on.append(q)
				off.erase(q)
		i += 1
	var put := 0
	for first_gens in [true, false]:
		for b in c.buildings:
			if put >= 6:
				return
			if not b.done or b.kind == "power_pole" or Power.is_generator(b) != first_gens or (mid > 0 and c.power.net_of(int(b.id)) == mid):
				continue
			if not (first_gens or Power.is_consumer(b) or (Levels.has_levels(b.kind) and Levels.lv(b) >= 2)) or int(pole_wait.get(int(b.id), 0)) > hour_n:
				continue
			var best := Vector2i(-1, -1)
			var bd := 1 << 30
			for p in on:
				var d := Power.dist_to_foot(p, b)
				if d < bd:
					bd = d
					best = p
			while bd > reach and put < 6:
				var to := Vector2i(-1, -1)
				var td := bd
				for oy in range(-link, link + 1):
					for ox in range(-link, link + 1):
						var q := Vector2i(posmod(best.x + ox, Defs.WORLD_W), best.y + oy)
						if s.world.blocked.has(Defs.tkey(q.x, q.y)):
							continue
						var d2 := Power.dist_to_foot(q, b)
						if d2 < td and s.placement_error("power_pole", q.x, q.y) == "":
							td = d2
							to = q
				if to.x < 0 or not _place("power_pole", to.x, to.y):
					pole_wait[int(b.id)] = hour_n + 48
					add(refuse, "pole: no free spot nearer to a %s" % b.kind)
					break
				on.append(to)
				put += 1
				best = to
				bd = td


## Power for everything that stands (joined yet or not) and the largest next step, on the main network.
func _gens() -> int:
	var main = _main_net()
	var sup: int = int(main.supply) if main != null else 0
	var dem := 0
	var step := 0                        # the largest step the next homes and works could take
	for b in c.buildings:
		if not b.done:
			continue
		dem += int(Levels.row(b).get("power_use", 0))
		if Levels.has_levels(b.kind) and Levels.lv(b) < Levels.max_level(b.kind) and c.tech.level_unlocked(Levels.lv(b) + 1):
			step = maxi(step, Levels.power_use(b.kind, Levels.lv(b) + 1) - Levels.power_use(b.kind, Levels.lv(b)))
	if sup - dem >= maxi(dem / 5, step):
		return 0
	return _more("coal_generator", 6)


## Town farms where a whole field fits, with a mill and a bakery to every farm and a half (12 field tiles give about 90
## wheat a day: 270 meals as bread, 60 as plain food). A farm for every 200 meals eaten a day; then the farms are raised.
func _food() -> int:
	var need: int = c.population() * Defs.DAY_TICKS / Defs.EAT_INTERVAL
	var bad := false                     # the shops run short of food or bread, or the store holds under 10 days
	for g in ["food", "bread"]:
		bad = bad or int(e.market.short_bp[DE.good(g)]) >= 2000
	if not bad and c.food_meals() >= need * 10:
		return 0
	var farms := need / 200 + 1
	var n := 0
	var open := 0
	for b in c.buildings:
		if b.kind == "farm" and _public(b):
			n += 1
			open += 0 if b.done and not b.has("up") else 1
	var put := 0
	while n < farms and open < 3:
		if not _new_farm():
			break
		n += 1
		open += 1
		put += 1
	for kind in ["mill", "bakery"]:
		put += _new_kitchen(kind, n * 2 / 3)
	if put > 0 or n < farms or open > 0:
		return put
	return _more("farm", n)


func _new_kitchen(kind: String, most: int) -> int:
	var n := 0
	for b in c.buildings:
		if b.kind == kind and _public(b):
			n += 1
			if not b.done:
				return 0
	return 1 if n < most and _place_near(kind, c.home) else 0


## The nearest free spot whose field has 10 tiles or more that no other farm works.
func _new_farm() -> bool:
	var taken := {}
	for b in c.buildings:
		if b.kind == "farm":
			for tk in (b.field if b.done and b.has("field") else c._pick_field(b)):
				taken[tk] = true
	var r0 := farm_ring
	while r0 < Defs.COLONY_RADIUS:
		var p: Vector3i = DevCity._spot(s, "farm", c.home, r0, false)
		if p.x < 0:
			break
		var sz: Vector2i = Defs.bdef("farm").size
		var free := 0
		for tk in c._pick_field({"kind": "farm", "x": p.x, "y": p.y, "w": sz.x, "h": sz.y}):
			free += 0 if taken.has(tk) else 1
		if free >= 10:
			farm_ring = p.z
			return _place("farm", p.x, p.y)
		r0 = p.z + 1
	farm_ring = 3
	add(refuse, "place farm: no spot with room for a field")
	return false


func _store() -> int:
	if c.storage_free() * 100 >= c.capacity() * 15:
		return 0
	return _more("warehouse", 90)


func _services() -> int:
	for b in c.buildings:
		if not b.done or Levels.family(b.kind) != "homes" or Levels.lv(b) < 3:
			continue
		if String(LG.desirability(c, b).get("block", "")) != "few_services":
			continue
		for kind in LG.services_missing(c, b):
			if kind == "town_hall":
				continue
			var at := Vector2i(b.x, b.y)
			var near := false
			for o in c.buildings:
				if o.kind == kind and not o.done and Defs.tile_dist(Vector2i(o.x, o.y), at) <= Defs.svc_radius(kind):
					near = true
			if near:
				return 0
			var p: Vector3i = DevCity._spot(s, kind, at, 2, false)
			if p.x < 0 or p.z >= Defs.svc_radius(kind):
				add(refuse, "place %s: no free spot near the homes" % kind)
				continue
			return 1 if _place(kind, p.x, p.y) else 0
	return 0


func _goods() -> int:
	var short := _short_public()
	var firms := _short_firms()
	for r in makers:
		var m: Array = makers[r]
		var kind: String = m[1]
		var n := 0
		var busy := 0
		for b in c.buildings:
			if b.kind == kind and _public(b):    # a company's sawmill that waits for planks must not stop the town's
				n += 1
				busy += 1 if not b.done or b.has("up") else 0
		var wanted: Array = firms.get(String(Defs.RES_IDS[r]), [0, 0])
		var co: bool = int(wanted[0]) >= 10 and int(c.stock[r]) < int(m[0]) * 4   # ten company orders wait for it
		if co:
			short[r] = int(wanted[1])
		if busy >= (2 if co else 1) or (int(c.stock[r]) >= int(m[0]) and not co):
			continue
		var plant: bool = kind in ["steel_mill", "electronics_plant", "alloy_foundry"]
		if not (n == 0 and plant) and not short.has(r) and r != R.COAL:
			continue
		if kind == "mine":
			if n < int(m[2]) and _mine(r):
				return 1
			continue
		if _more(kind, int(m[2]) * (2 if co else 1), 2 if co else 1) > 0:
			return 1
	return 0


func _mine(r: int) -> bool:
	var want: int = Defs.Deposit.COAL if r == R.COAL else Defs.Deposit.IRON
	var h: Vector2i = c.home
	for q in range(3, Defs.COLONY_RADIUS):
		for oy in range(-q, q + 1):
			for ox in range(-q, q + 1):
				if maxi(absi(ox), absi(oy)) != q:
					continue
				var x := posmod(h.x + ox, Defs.WORLD_W)
				var id: int = s.world.deposit_id_at(x, h.y + oy)
				if id < 0 or int(s.world.deposit(id).get("kind", 0)) != want:
					continue
				if s.placement_error("mine", x, h.y + oy) == "":
					return _place("mine", x, h.y + oy)
	add(refuse, "place mine: no free deposit of %s" % Defs.RES_NAMES[r])
	return false


func _post() -> void:
	var free := []
	for aid in c.cit.crew_ids():
		var a = c.agent(int(aid))
		if a != null and HostColony._free_crew(a):
			free.append(int(aid))
	for b in c.buildings:
		if free.size() <= FREE_MIN:
			return
		if not b.done or not _public(b) or b.has("up") or int(b.workers) >= Levels.crew_max(b):
			continue
		if not (Levels.family(b.kind) in ["farm", "works", "mine", "gather", "power"] or b.kind in ["school", "clinic"]):
			continue
		s._apply({"type": "cit_post", "tick": int(s.tick), "aid": free.pop_back(), "bid": int(b.id), "any": true})
		add(did, "post crew")


# --- Reading ----------------------------------------------------------------------------------------------------------

## Goods the open public sites and upgrades still miss: resource -> units.
func _short_public() -> Dictionary:
	var out := {}
	for b in c.buildings:
		if not _public(b):
			continue
		var cost: Array
		var got
		if not b.done:
			cost = Levels.cost_of(b)
			got = b.delivered
		elif b.has("up"):
			cost = Levels.step_cost(b.kind, int(b.up))
			got = b.get("up_dl", [])
		else:
			continue
		for r in cost.size():
			var miss: int = int(cost[r]) - (int(got[r]) if r < got.size() else 0)
			if miss > 0 and int(c.stock[r]) < miss:
				out[r] = int(out.get(r, 0)) + miss
				_stuck("public %s %d L%d" % [b.kind, int(b.id), int(b.get("up", Levels.lv(b)))], String(Defs.RES_IDS[r]))
	return out


func _short_firms() -> Dictionary:
	var out := {}
	for p in e.construction.projects:
		if not e.construction._live(p):
			continue
		for m in p.mats:
			var miss: int = int(m[1]) - int(m[2])
			if miss > 0:
				var g := String(DE.GOOD_IDS[int(m[0])])
				if not out.has(g):
					out[g] = [0, 0]
				out[g][0] += 1
				out[g][1] += miss
				_stuck("company order %d %s L%d" % [int(p.pid), str(p.kind), int(p.get("lv", 1))], g)
	return out


## Said once: an order that waited 10 days for the same good.
func _stuck(who: String, good: String) -> void:
	var k := who + " " + good
	var d := int(s.tick) / Defs.DAY_TICKS
	if not stuck.has(k):
		stuck[k] = [d, d]
	if d - int(stuck[k][1]) > every:     # it had its goods in between
		stuck[k][0] = d
	stuck[k][1] = d
	if d - int(stuck[k][0]) >= 10 and not stuck_said.has(k):
		stuck_said[k] = true
		if stuck_said.size() <= 40:
			say("STUCK %s %s waits since day %d for %s" % [tag(), who, int(stuck[k][0]), good])


func _beds_free() -> int:
	return int(e.households.beds) - int(e.households.pop_total())


## What the companies made of food and building goods in the last hour (prod_d starts again at 0 every firm day).
func _firm_food() -> void:
	for i in e.firms.n:
		var out := String(DE.SECTORS[int(e.firms.kind[i])].out)
		if not (out in FOOD_GOODS or out in BUILD_GOODS):
			continue
		var now := int(e.firms.prod_d[i])
		var was := int(firm_was.get(i, 0))
		firm_was[i] = now
		add(firm_made, out, now - was if now >= was else now)


func _hour() -> void:
	hours += 1
	if ph == null:
		ph = load("res://tools/qa/power_hours.gd").new()
		ph.setup(s, "seed=%d side=%s" % [seed_v, side], say)
	ph.hour()
	_firm_food()
	s.events.clear()
	var short_nets := {}
	var main = _main_net()
	var mid: int = int(main.id) if main != null else 0
	if main != null and int(main.demand) > 0 and int(main.ratio) < 100:
		short_nets[mid] = int(main.ratio)
		low_ratio = mini(low_ratio, int(main.ratio))
		brown_h += 1
		brown_all += 1
	for w in watch:
		var wn: int = c.power.net_of(int(w.id))
		if short_nets.has(wn):
			w.brown += 1
		elif wn == 0 or wn != mid:           # not joined yet: the wires are missing, not the power
			w.off += 1
		w.left -= 1
		if int(w.left) == 0:
			after_n += 1
			after_brown += 1 if int(w.brown) > 0 else 0
			say("S1 %s %s %d L%d one day later: short of power %d of 24 h (before the step %s), without a wire %d h, empty beds %d (at the step %d), people %d" % [
				tag(), w.kind, w.id, w.lv, w.brown, "short" if w.was else "fine", w.off, _beds_free(), w.beds, e.households.pop_total()])
	watch = watch.filter(func(w): return int(w.left) > 0)
	for b in c.buildings:
		if not b.done or not Levels.has_levels(b.kind):
			continue
		var id := int(b.id)
		var lv := Levels.lv(b)
		var was := int(lvwas.get(id, lv))
		lvwas[id] = lv
		if lv <= was or lv < 4:
			continue
		steps[lv] = int(steps.get(lv, 0)) + 1
		var ind: bool = Levels.in_district(c, b.x, b.y, b.w, b.h)
		if String(first.get(lv, "")) == "":
			first[lv] = "day %d (%s)" % [int(s.tick) / Defs.DAY_TICKS, b.kind]
		if lv == 7 and not ind and Levels.needs_district(b.kind, 7):
			out_l7.append("%s %d" % [b.kind, id])
		if lv >= 6 or int(steps[lv]) <= 25:
			var net: int = c.power.net_of(id)
			say("S %s %s %d %s to L%d district=%s power=%d%% empty_beds=%d people=%d" % [tag(), b.kind, id,
				"public" if _public(b) else "private", lv, "yes" if ind else "no", c.power.ratio_of(b), _beds_free(), e.households.pop_total()])
			watch.append({"id": id, "kind": b.kind, "lv": lv, "left": 24, "brown": 0, "off": 0, "was": short_nets.has(net), "beds": _beds_free()})


## Who lives here, who came and went since the start, and why couples have no child (families.gd's own words).
func _people() -> void:
	var fm = c.families
	var used := {}
	var able := {}
	var ages := {}
	for a in c.agents:
		var hid := int(a.get("sh", 0))
		add(ages, "%03d" % (int(fm.age_days(a, int(c.tick))) / 12 * 12))
		if hid != 0:
			used[hid] = int(used.get(hid, 0)) + 1
			if int(a.get("ls", 0)) == 0:
				able[hid] = int(able.get(hid, 0)) + 1
	var couples := 0
	for hid in able:
		couples += int(able[hid]) / 2
	var full := 0
	var homes := 0
	for hid in used:
		var b = c.building(hid)
		if b != null and int(Levels.row(b).get("beds", 0)) > 0:
			homes += 1
			full += 1 if int(used[hid]) >= int(Levels.row(b).beds) else 0
	var now: int = c.population()
	say("D %s colonists=%d at_start=%d born=%d came=%d old_age=%d other_deaths_or_left=%d stages=%s couples=%d no_child_because=%s expecting=%d lived_in_homes=%d full_homes=%d pull=%d policy=%s ages=%s stats=%s" % [tag(),
		now, people0, fm.births_total, fm.migrants_total, fm.deaths_old_total,
		people0 + fm.births_total + fm.migrants_total - fm.deaths_old_total - now, _d(fm.bands(c)), couples,
		_d(fm.couples_stopped(c)), fm.pending_births(), homes, full, fm.pull_score(), fm.policy, _d(ages), _d(c.cit.stats())])


func _mark() -> void:
	produced0 = c.produced.duplicate()   # Array(x) of an Array is the same array, no copy: made was always 0
	pantry0 = Array(c.cit.pantry_eaten)  # (a packed array: this one is a copy)
	hunger0 = int(c.hunger)
	hours = 0
	brown_h = 0
	low_ratio = 100
	tk_sum = 0
	tk_n = 0
	tk_max = 0


func _meals(now, was: Array) -> int:
	var n := 0
	for r in [R.FOOD, R.BREAD, R.MEAT]:
		n += ((int(now[r]) if r < now.size() else 0) - (int(was[r]) if r < was.size() else 0)) * int(Defs.MEAL_VALUE[r])
	return n


func _report() -> void:
	var dd := maxf(0.01, float(hours) / 24.0)
	var pop: int = c.population()
	var ep: int = e.households.pop_total()
	var hungry := 0
	for a in c.agents:
		if a != null and int(a.hun) > 0:
			hungry += 1
	var sup := 0
	var dem := 0
	for n in c.power.networks:
		sup += int(n.supply)
		dem += int(n.demand)
	var fg := 0
	var fsold := 0
	for g in ["food", "meat", "bread"]:
		fg += int(e.market.supply_ema[DE.good(g)])
		fsold += int(e.market.sales_ema[DE.good(g)])
	var beds := int(e.households.beds)
	_people()
	say("P %s people=%d colonists=%d beds=%d empty_pct=%.1f map_beds=%d meals_store=%d store_days=%.1f made_pp=%.2f missed_pp=%.2f pantry_pp=%.2f market_in_pp=%.2f market_sold_pp=%.2f hungry=%d power=%d/%d nets=%d brown_h=%d/%d low=%d%% idle=%d storage=%d/%d" % [
		tag(), ep, pop, beds, 100.0 * (beds - ep) / maxi(1, beds), c.housing_capacity(), c.food_meals(),
		c.food_meals() / maxf(1.0, pop * 5.0), _meals(c.produced, produced0) / dd / maxi(1, pop),
		(int(c.hunger) - hunger0) / dd / maxi(1, pop), _meals(c.cit.pantry_eaten, pantry0) / dd / maxi(1, pop),
		float(fg) / maxi(1, ep), float(fsold) / maxi(1, ep), hungry, sup, dem, c.power.networks.size(), brown_h, hours, low_ratio,
		c.idle_count(), c.stock_total(), c.capacity()])
	var main = _main_net()
	var unwired := {}
	var tiles := {}                      # the fields of the town's farms
	var doing := {}                      # what the crew of the town's farms does now
	var fids := {}
	for b in c.buildings:
		if b.done and Power.is_consumer(b) and (main == null or c.power.net_of(int(b.id)) != int(main.id)):
			add(unwired, "L%d" % Levels.lv(b))
		if not b.done or b.kind != "farm" or not _public(b):
			continue
		fids[int(b.id)] = true
		add(tiles, "farms_in_upgrade", 1 if b.has("up") else 0)
		add(tiles, "farms_under_6_tiles", 1 if Levels.farm_fields(Levels.lv(b)) > 0 and b.field.size() < 6 else 0)   # (indoor farms have none)
		for tk in b.field:
			var tp := Defs.key_tile(tk)
			var tt: int = s.world.tile(tp.x, tp.y)
			add(tiles, "blocked" if s.world.blocked.has(tk) else ("ripe" if tt == Defs.Terrain.RIPE else ("growing" if tt == Defs.Terrain.CROP else ("empty" if tt == Defs.Terrain.FARMLAND else "untilled"))))
	for a in c.agents:
		if a != null and fids.has(int(a.b)):
			add(doing, str(a.task.get("k", "none")))
	say("N %s main_net=%s unwired_users=%s town_fields=%s farm_crew_does=%s" % [tag(),
		"none" if main == null else "%d/%d %d%%" % [int(main.supply), int(main.demand), int(main.ratio)], _d(unwired), _d(tiles), _d(doing)])
	var pf := {}                         # the town's own farms: level -> [farms, crew]
	for b in c.buildings:
		if b.done and _public(b) and Levels.family(b.kind) == "farm":
			var fk := "L%d" % Levels.lv(b)
			if not pf.has(fk):
				pf[fk] = [0, 0]
			pf[fk][0] += 1
			pf[fk][1] += int(b.workers)
	var co := {}                         # the companies' farms: level -> [farms, workers, farms without a worker]
	var lie := {}                        # food and wheat not in the store yet: in the buildings, on the ground
	for b in c.buildings:
		if b.done and b.has("out"):
			for g in FOOD_GOODS:
				var r: int = Defs.RES_IDS.find(g)
				if int(b.out[r]) > 0:
					add(lie, g, int(b.out[r]))
		if not b.done or _public(b) or Levels.family(b.kind) != "farm":
			continue
		var ck := "L%d" % Levels.lv(b)
		if not co.has(ck):
			co[ck] = [0, 0, 0]
		co[ck][0] += 1
		co[ck][1] += int(b.workers)
		co[ck][2] += 1 if int(b.workers) == 0 else 0
	var ground := {}
	var made := {}                       # the town's own harvests and kitchens, a day
	var firms := {}                      # the companies' (market units: 3 are one meal unit of the store), a day
	for g in FOOD_GOODS:
		var r: int = Defs.RES_IDS.find(g)
		if c.ground.count_res(r) > 0:
			ground[g] = c.ground.count_res(r)
		made[g] = int((int(c.produced[r]) - int(produced0[r])) / dd)
		firms[g] = int(int(firm_made.get(g, 0)) / dd)
	var bs := ""
	for g in BUILD_GOODS:
		var r: int = Defs.RES_IDS.find(g)
		bs += " %s=%d/%d/%d" % [g, int(c.stock[r]), int((int(c.produced[r]) - int(produced0[r])) / dd), int(int(firm_made.get(g, 0)) / dd)]
	var mk := {}                         # the town's makers: kind and level -> [stand, crew, in an upgrade]
	for b in c.buildings:
		if b.done and _public(b) and b.kind in ["woodcutter", "quarry", "sawmill", "mason", "kiln", "cement_works", "glassworks", "mine", "smelter", "steel_mill"]:
			var mkk := "%s_L%d" % [b.kind, Levels.lv(b)]
			if not mk.has(mkk):
				mk[mkk] = [0, 0, 0]
			mk[mkk][0] += 1
			mk[mkk][1] += int(b.workers)
			mk[mkk][2] += 1 if b.has("up") else 0
	say("B %s (stock/town makes a day/companies make a day)%s town_makers(n,crew,upgrading)=%s" % [tag(), bs, _d(mk)])
	firm_made.clear()
	say("F %s town_farms(farms,crew)=%s town_made_meals_per_day=%d eaten_per_day=%d company_farms(farms,workers,empty)=%s town_makes=%s companies_make=%s eaten_units=%d in_buildings=%s on_ground=%s" % [tag(), _d(pf),
		int(_meals(c.produced, produced0) / dd), pop * 5, _d(co), _d(made), _d(firms), ep * 3, _d(lie), _d(ground)])
	var free := 0                       # town crew without work
	for aid in c.cit.crew_ids():
		var a2 = c.agent(int(aid))
		if a2 != null and HostColony._free_crew(a2):
			free += 1
	var ps := ""
	for b in c.buildings:
		if b.done and Levels.family(b.kind) == "power" and ps.length() < 500:
			ps += " %s:L%d,%s,crew%d/%d,fuel%d,coal%d,net%d,makes%d" % [b.kind, Levels.lv(b), "town" if _public(b) else "private", int(b.workers),
				Levels.crew_max(b), int(b.get("fuel", 0)), int(b.inp[R.COAL]) if b.has("inp") else -1, c.power.net_of(int(b.id)), int(b.get("pw", 0))]
	say("Q %s crew=%d crew_places=%d crew_free=%d stations:%s" % [tag(), c.cit.crew_ids().size(), c.cit.crew_places(), free, ps])
	var lv := {}
	for f in FAMS:
		lv[f] = [0, 0, 0, 0, 0, 0, 0, 0]
	var why := {"homes": {}, "works": {}, "farm": {}}
	var pts := {}                        # "homes_L4" -> [buildings, sum of the scores, score needed, {part: sum of its points}]
	for b in c.buildings:
		var f := Levels.family(b.kind)
		if not b.done or not lv.has(f):
			continue
		lv[f][clampi(Levels.lv(b), 0, 7)] += 1
		if why.has(f) and Levels.lv(b) >= 1:
			var d: Dictionary = LG.desirability(c, b)
			var w := String(d.get("block", ""))
			if w == "":
				w = "low_land_value" if int(d.get("score", 0)) < int(d.get("need", 0)) else "ready"
			add(why[f], "L%d %s" % [Levels.lv(b), w])
			var pk := "%s_L%d" % [f, Levels.lv(b)]
			if not pts.has(pk):
				pts[pk] = [0, 0, int(d.get("need", 0)), {}]
			pts[pk][0] += 1
			pts[pk][1] += int(d.get("score", 0))
			for pp in d.get("parts", []):
				add(pts[pk][3], String(pp[0]), int(pp[1]))
	var row := ""
	for f in FAMS:
		row += " %s=%s" % [f, "/".join(lv[f].map(func(x): return str(x)))]
	var fl := [0, 0, 0, 0, 0, 0, 0, 0]
	var st := [0, 0, 0, 0, 0, 0, 0, 0]
	var fw := {}
	var all_why := {}                    # why the companies of every kind do not grow, by level
	var food_why := {}                   # why the food companies do not grow
	var food_use := {}                   # kind -> [companies, sum of use in %, with a profit]
	for i in e.firms.n:
		var fs := int(e.firms.status[i])
		st[clampi(fs, 0, 7)] += 1
		if fs != DE.FS_ACTIVE and fs != DE.FS_DISTRESS:
			continue
		add(all_why, "%sL%d %s" % ["homes_" if DE.level_kind(int(e.firms.kind[i])) == "house" else "", int(e.firms.level[i]), e.entry.why_not(e, i, c)])
		if DE.level_kind(int(e.firms.kind[i])) != "house":
			fl[clampi(int(e.firms.level[i]), 0, 7)] += 1
		var fo := DE.level_kind(int(e.firms.kind[i]))
		if String(DE.SECTORS[int(e.firms.kind[i])].out) in FOOD_GOODS:
			add(food_why, "%s L%d %s" % [fo, int(e.firms.level[i]), e.entry.why_not(e, i, c)])
			if not food_use.has(fo):
				food_use[fo] = [0, 0, 0]
			food_use[fo][0] += 1
			food_use[fo][1] += int(e.firms.util_ema[i]) / 100
			food_use[fo][2] += 1 if int(e.firms.profit_ema[i]) > 0 else 0
		if int(e.firms.level[i]) >= 4:
			add(fw, "L%d %s" % [int(e.firms.level[i]), e.entry.why_not(e, i, c)])
	say("L %s (levels 0/1/../7)%s companies=%s" % [tag(), row, "/".join(fl.map(func(x): return str(x)))])
	var pr := ""
	for g in SHOW:
		var gi := DE.good(g)
		if gi >= 0:
			pr += " %s=%.2f(short %d%%)" % [g, int(e.market.prices[gi]) / 1000.0, int(e.market.short_bp[gi]) / 100]
	say("M %s treasury=%d jobless=%.1f%% open=%d building=%d mothball=%d distress=%d closing=%d bankrupt_y=%d prices:%s" % [tag(),
		e.indicator(DE.Ind.TREASURY), e.indicator(DE.Ind.U_BP) / 100.0, st[DE.FS_ACTIVE], st[DE.FS_BUILDING], st[DE.FS_MOTHBALL],
		st[DE.FS_DISTRESS], st[DE.FS_LIQUIDATING], e.indicator(DE.Ind.BANKRUPT_Y), pr])
	var pub := {}
	var sp := _short_public()
	for r in sp:
		pub[Defs.RES_IDS[r]] = sp[r]
	say("W %s public=%s companies(orders,units)=%s stock: glass=%d concrete=%d electronics=%d alloy=%d steel=%d coal=%d" % [tag(),
		_d(pub), _d(_short_firms()), c.stock[R.GLASS], c.stock[R.CONCRETE], c.stock[R.ELECTRONICS], c.stock[R.ALLOY], c.stock[R.STEEL], c.stock[R.COAL]])
	say("C %s food_companies(n,use%%_sum,with_profit)=%s why_not=%s" % [tag(), _d(food_use), _d(food_why)])
	say("G %s homes=%s works=%s farms=%s companies_L4up=%s" % [tag(), _d(why.homes), _d(why.works), _d(why.farm), _d(fw)])
	var ptr := ""
	for pk in pts:
		var q: Array = pts[pk]
		for pn in q[3]:
			q[3][pn] = "%.1f" % (float(q[3][pn]) / q[0])
		ptr += " %s(n%d,score%.1f,need%d)=%s" % [pk, q[0], float(q[1]) / q[0], q[2], _d(q[3])]
	say("V %s (mean points)%s" % [tag(), ptr])
	say("Y %s companies_why_not=%s" % [tag(), _d(all_why)])
	say("T %s mean_us=%d worst_ms=%.1f people=%d colonists=%d buildings=%d run_s=%d" % [tag(), tk_sum / maxi(1, tk_n), tk_max / 1000.0,
		ep, pop, c.buildings.size(), (Time.get_ticks_msec() - t0) / 1000])
	_mark()


func _d(d: Dictionary) -> String:
	var ks := d.keys()
	ks.sort()
	var out := []
	for k in ks:
		out.append("%s:%s" % [k, str(d[k]).replace(" ", "")])
	return "{" + ", ".join(out) + "}"


func _final(end: String) -> void:
	if ph != null:
		ph.total()
	# Every building that needs the district for level 7 and stands at level 7: inside it or not.
	var inside := 0
	var outside := 0
	for b in c.buildings:
		if b.done and Levels.has_levels(b.kind) and Levels.lv(b) >= 7 and Levels.needs_district(b.kind, 7):
			if Levels.in_district(c, b.x, b.y, b.w, b.h):
				inside += 1
			else:
				outside += 1
	if side == "big":                    # the rule asked of a level 6 works outside the district
		for b in c.buildings:
			if b.done and int(b.get("own", 0)) == 0 and Levels.needs_district(b.kind, 7) and not Levels.in_district(c, b.x, b.y, b.w, b.h):
				var r := _raise(b, 6)
				say("RULE seed=%d %s outside the district: raised to L6 '%s', then L7 answer: %s" % [seed_v, b.kind, r, Levels.can_upgrade(c, b, 7, int(b.get("eo", 0)))])
				if r == "":
					break
	say("DID seed=%d side=%s %s" % [seed_v, side, _d(did)])
	say("REFUSED seed=%d side=%s %s" % [seed_v, side, _d(refuse).left(3000)])
	say("END seed=%d side=%s days=%d (%s) people=%d steps4=%d steps5=%d steps6=%d steps7=%d first5=%s first6=%s first7=%s after_step_short=%d/%d brown_h=%d l7_inside=%d l7_outside=%d ever_outside=%s inv_fail=%s hash=%d secs=%d" % [
		seed_v, side, int(s.tick) / Defs.DAY_TICKS, end, e.households.pop_total(), steps[4], steps[5], steps[6], steps[7],
		first[5] if first[5] != "" else "never", first[6] if first[6] != "" else "never", first[7] if first[7] != "" else "never",
		after_brown, after_n, brown_all, inside, outside, str(out_l7), str(e.inv_fail).left(120), s.state_hash(), (Time.get_ticks_msec() - t0) / 1000])
