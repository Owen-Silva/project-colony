extends RefCounted
## Stage 3 power networks. Generators, consumers and poles join a network through poles in range
## (pole-pole within link_range(), pole-building footprint within reach_range()). Once a second
## tick_second() rebuilds the graph, sums supply and demand per network and writes the results
## onto the buildings: consumers get `pw` = the percent they run at (brownout: supply * 100 /
## demand, 0 = no power), generators get `pw` = their output. The sim only ever reads `pw`, which
## is saved with the building, so a loaded game runs on exactly like an unbroken one. The rest
## (networks, links) is derived for the view and rebuilt after a load (refresh()).

const Defs = preload("res://sim/defs.gd")
const Levels = preload("res://sim/levels.gd")   # v0.2.4 LV-B2: power use and gen at a building's level

var networks: Array = []   # {id, members: [ids], poles: [ids], supply, demand, ratio}
var links: Array = []      # [id_a, id_b] wires: pole-pole and pole-building
var _net := {}             # building id -> network id

static func is_consumer(b: Dictionary) -> bool:
	return int(Levels.row(b).get("power_use", 0)) > 0

static func is_generator(b: Dictionary) -> bool:
	return int(Levels.row(b).get("power_gen", 0)) > 0

static func is_pole(b: Dictionary) -> bool:
	return bool(Defs.bdef(b.kind).get("pole", false))

static func is_node(b: Dictionary) -> bool:
	return is_consumer(b) or is_generator(b) or is_pole(b)

## Network id of a building (its lowest member id), 0 if it isn't connected to any pole.
func net_of(id: int) -> int:
	return int(_net.get(id, 0))

## Percent a consumer runs at (100 for anything that doesn't use power).
func ratio_of(b: Dictionary) -> int:
	if not is_consumer(b):
		return 100
	return int(b.get("pw", 0))

## A generator's output this second.
func output_of(b: Dictionary) -> int:
	return int(b.get("pw", 0)) if is_generator(b) else 0

func network(id: int) -> Dictionary:
	for n in networks:
		if n.id == id:
			return n
	return {}

## Wind in percent of a turbine's power_gen: a slow deterministic swell between WIND_PCT
## (no RNG), doubled in a storm.
static func wind_pct_at(tick: int, storm: bool) -> int:
	var half := Defs.WIND_SWING_TICKS / 2
	var ph := posmod(tick, Defs.WIND_SWING_TICKS)
	var tri := ph if ph < half else Defs.WIND_SWING_TICKS - ph     # 0..half..0
	var pct: int = Defs.WIND_PCT[0] + (Defs.WIND_PCT[1] - Defs.WIND_PCT[0]) * tri / half
	return pct * Defs.WIND_STORM_PCT / 100 if storm else pct

func wind_pct(c) -> int:
	return wind_pct_at(c.tick, c.storm_now)

static func link_range(c) -> int:
	return Defs.POLE_LINK * c.tech.bonus_pct("long_wires") / 100

static func reach_range(c) -> int:
	return Defs.POLE_REACH * c.tech.bonus_pct("long_wires") / 100

## Chebyshev distance from a tile to a building's footprint (0 inside), wrap-safe.
static func dist_to_foot(p: Vector2i, b: Dictionary) -> int:
	var dx := Defs.wrap_dx(p.x, b.x)
	var gx := 0
	if dx < 0:
		gx = -dx
	elif dx >= b.w:
		gx = dx - b.w + 1
	var gy := 0
	if p.y < b.y:
		gy = b.y - p.y
	elif p.y >= b.y + b.h:
		gy = p.y - b.y - b.h + 1
	return maxi(gx, gy)

## Rebuilds the graph (networks, links, membership) from the finished buildings. No state change.
func refresh(c) -> void:
	var nodes: Array = []
	for b in c.buildings:
		if b.done and is_node(b):
			nodes.append(b)
	var parent: Array = []
	for i in nodes.size():
		parent.append(i)
	links.clear()
	var lr := link_range(c)
	var rr := reach_range(c)
	for i in nodes.size():
		var a: Dictionary = nodes[i]
		if not is_pole(a):
			continue
		var pa := Vector2i(a.x, a.y)
		for j in nodes.size():
			if j == i:
				continue
			var o: Dictionary = nodes[j]
			var ok := false
			if is_pole(o):
				ok = j > i and Defs.tile_dist(pa, Vector2i(o.x, o.y)) <= lr
			else:
				ok = dist_to_foot(pa, o) <= rr
			if ok:
				links.append([mini(a.id, o.id), maxi(a.id, o.id)])
				var ri := _find(parent, i)
				var rj := _find(parent, j)
				if ri != rj:
					parent[maxi(ri, rj)] = mini(ri, rj)
	var groups := {}       # root index -> member indices (nodes are in id order, so roots are lowest ids)
	var order: Array = []
	for i in nodes.size():
		var r := _find(parent, i)
		if not groups.has(r):
			groups[r] = []
			order.append(r)
		groups[r].append(i)
	networks.clear()
	_net.clear()
	for r in order:
		var members: Array = []
		var poles: Array = []
		for i in groups[r]:
			members.append(nodes[i].id)
			if is_pole(nodes[i]):
				poles.append(nodes[i].id)
		if poles.is_empty():
			continue                 # a lone generator or machine: not on any network
		var nid: int = members[0]
		for id in members:
			_net[id] = nid
		networks.append({"id": nid, "members": members, "poles": poles, "supply": 0, "demand": 0, "ratio": 0})
	_sum(c)

static func _find(parent: Array, i: int) -> int:
	while parent[i] != i:
		i = parent[i]
	return i

## Supply/demand/ratio per network from the buildings' current state (view numbers).
func _sum(c) -> void:
	var by_id := {}
	for n in networks:
		by_id[n.id] = n
	var wind := wind_pct(c)
	for b in c.buildings:
		if not b.done:
			continue
		var nid := net_of(b.id)
		if nid == 0:
			continue
		var n: Dictionary = by_id[nid]
		if is_generator(b):
			n.supply += gen_output(c, b, wind)
		elif is_consumer(b) and wants_power(c, b):
			n.demand += int(Levels.row(b).power_use)
	for n in networks:
		if n.demand <= 0:
			n.ratio = 100 if n.supply > 0 else 0
		else:
			n.ratio = mini(100, n.supply * 100 / n.demand)

## What a generator can put out right now: coal while it has fuel, wind with the weather; worn
## machines less; nothing while burning.
static func gen_output(c, b: Dictionary, wind: int) -> int:
	if int(b.get("fire", 0)) > 0:
		return 0
	var d := Levels.row(b)
	var out := int(d.power_gen)
	if d.has("craft"):                       # coal generator: needs fuel
		if int(b.get("fuel", 0)) <= 0:
			return 0
	elif Levels.family(String(b.kind)) == "power":   # LV-B2: L6 solar tower (day / night / storm), L7 fusion (flat)
		if int(d.get("lv", 0)) == 6:
			out = Levels.solar_now(c)
	else:
		out = out * wind / 100
	return out * wear_pct(b) / 100

static func wear_pct(b: Dictionary) -> int:
	return 100 - int(b.get("wear", 0)) * Defs.WEAR_SLOW_MAX / 100

## A consumer counts in demand while staffed, not burning and below its production target.
static func wants_power(c, b: Dictionary) -> bool:
	const Automation = preload("res://sim/automation.gd")
	if b.has("lv") and int(b.get("fire", 0)) <= 0:   # LV-B2: a home or store at L4+ draws power with nobody working there
		var fam := Levels.family(String(b.kind))
		if fam == "homes" or fam == "storage":
			return true
	return b.workers > 0 and int(b.get("fire", 0)) <= 0 and not Automation.target_reached(c, b)

## Once a second: rebuild, write `pw` on every power building, burn fuel on networks where a
## machine actually ran this second (`running`: building ids with a colonist working a craft
## there right now), and return the generator ids that ran (for wear).
func tick_second(c, running: Dictionary) -> Dictionary:
	refresh(c)
	var ran_net := {}
	for id in running:
		var nid := net_of(id)
		if nid != 0:
			ran_net[nid] = true
	var by_id := {}
	for n in networks:
		by_id[n.id] = n
	var gens_ran := {}
	var wind := wind_pct(c)
	for b in c.buildings:
		if not b.done or not is_node(b) or is_pole(b):
			continue
		var nid := net_of(b.id)
		if is_generator(b):
			var out := gen_output(c, b, wind) if nid != 0 else 0
			b.pw = out
			if out > 0 and ran_net.has(nid):
				gens_ran[b.id] = true
				if Levels.row(b).has("craft"):
					b.fuel = maxi(0, int(b.get("fuel", 0)) - 1)
		elif is_consumer(b):
			b.pw = int(by_id[nid].ratio) if nid != 0 else 0
	return gens_ran
