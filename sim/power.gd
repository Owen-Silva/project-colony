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
const Weather = preload("res://sim/weather.gd")   # lane sun-l3: a Hard gale at the colony drives the turbines

var networks: Array = []   # {id, members: [ids], poles: [ids], supply, demand, ratio}
var links: Array = []      # [id_a, id_b] wires: pole-pole and pole-building
var _net := {}             # building id -> network id
# fs-perf-3 (derived, never saved or hashed): the graph (networks, links, _net) depends only on which power buildings
# are finished, where they stand and the wire ranges, so tick_second() rebuilds it only when one of those changed.
var _cb = null                       # the c.buildings array _cand was listed from (null = list again)
var _c_ep := -1                      # c._bld_epoch and c.buildings.size() when listed
var _c_n := -1
var _cand: Array = []                # every power building (finished or not), building order
var _g_ok := false                   # the graph below matches _g_ids / _g_lr / _g_rr
var _g_ids := PackedInt32Array()     # ids of the finished power buildings the graph was built from, building order
var _g_lr := -1
var _g_rr := -1
var _g_nodes: Array = []             # ... those buildings (refresh's `nodes`)
var _g_fl := PackedByteArray()       # ... 1 pole, 2 generator, 4 consumer
var _g_by := {}                      # network id -> network
var _look = null                     # spare_for()'s own grid: a question between seconds leaves the live one alone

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
	if c.wx_on:   # lane sun-l3: the colony's own weather (no planet-wide storm)
		return wind_pct_at(c.tick, false) * Weather.wind_pct(null, c) / 100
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
	_cb = null                 # fs-perf-3: a full rebuild (loads, tests that edit buildings directly)
	_cands(c)
	_graph(c, _done_ids())
	_sum(c)

## fs-perf-3: every power building, finished or not, in building order (listed again when a building is added,
## finished or removed, or the buildings array is replaced).
func _cands(c) -> void:
	var bl: Array = c.buildings
	if is_same(_cb, bl) and _c_ep == int(c._bld_epoch) and _c_n == bl.size():
		return
	_cb = bl
	_c_ep = int(c._bld_epoch)
	_c_n = bl.size()
	_cand.clear()
	for b in bl:
		if is_node(b):
			_cand.append(b)
	_g_ok = false

## fs-perf-3: ids of the finished power buildings, building order.
func _done_ids() -> PackedInt32Array:
	var ids := PackedInt32Array()
	for b in _cand:
		if b.done:
			ids.append(int(b.id))
	return ids

## The graph from the finished power buildings (`ids`, in building order). Was refresh()'s body.
func _graph(c, ids: PackedInt32Array) -> void:
	var nodes: Array = []
	for b in _cand:
		if b.done:
			nodes.append(b)
	_g_ok = true
	_g_ids = ids
	_g_lr = link_range(c)
	_g_rr = reach_range(c)
	_g_nodes = nodes
	_g_fl.resize(nodes.size())
	for i in nodes.size():
		var nb: Dictionary = nodes[i]
		_g_fl[i] = (1 if is_pole(nb) else 0) | (2 if is_generator(nb) else 0) | (4 if is_consumer(nb) else 0)
	var parent: Array = []
	for i in nodes.size():
		parent.append(i)
	links.clear()
	var lr := _g_lr
	var rr := _g_rr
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
	_g_by.clear()
	for n in networks:
		_g_by[n.id] = n

static func _find(parent: Array, i: int) -> int:
	while parent[i] != i:
		i = parent[i]
	return i

## Supply/demand/ratio per network from the buildings' current state (view numbers).
## fs-perf-3: over the graph's finished power buildings (building order) instead of every building: the others
## are on no network or neither generate nor consume. Same sums.
func _sum(c) -> void:
	var by_id := _g_by
	var wind := wind_pct(c)
	for i in _g_nodes.size():
		var fl: int = _g_fl[i]
		if (fl & 6) == 0:
			continue
		var b: Dictionary = _g_nodes[i]
		var nid := net_of(b.id)
		if nid == 0:
			continue
		var n: Dictionary = by_id[nid]
		if (fl & 2) != 0:
			n.supply += gen_output(c, b, wind)
		elif (fl & 4) != 0 and wants_power(c, b):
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

## The networks and their sums from the buildings as they are now (writes no building).
## `other`: the live grid for the second one and the other way round; the graph one of them built is copied, not built
## again (it is the dear part, and both need it after every finished building).
func _resum(c, other = null) -> void:
	_cands(c)
	var ids := _done_ids()
	if not _g_ok or ids != _g_ids or link_range(c) != _g_lr or reach_range(c) != _g_rr:
		if not _take(c, other, ids):
			_graph(c, ids)
	else:
		for n in networks:
			n.supply = 0
			n.demand = 0
			n.ratio = 0
	_sum(c)

## Takes over the other grid's graph when it is the one _graph would build here (same buildings, same finished ones, same
## wires). Nothing is shared that either of them changes later. False = there is none to take.
func _take(c, other, ids: PackedInt32Array) -> bool:
	if other == null or not other._g_ok or not is_same(other._cb, _cb) or other._c_ep != _c_ep or other._c_n != _c_n \
			or other._g_ids != ids or other._g_lr != link_range(c) or other._g_rr != reach_range(c):
		return false
	_g_ok = true
	_g_ids = ids
	_g_lr = other._g_lr
	_g_rr = other._g_rr
	_g_nodes = other._g_nodes.duplicate()
	_g_fl = other._g_fl.duplicate()
	links = other.links.duplicate()
	_net = other._net.duplicate()
	networks.clear()
	_g_by.clear()
	for n in other.networks:
		var m := {"id": n.id, "members": n.members, "poles": n.poles, "supply": 0, "demand": 0, "ratio": 0}
		networks.append(m)
		_g_by[m.id] = m
	return true

## The power left over for building b right now: {"grid": a pole reaches it, "spare": supply - demand of its networks,
## less what the growth steps already under way there will add} (below 0 = short). Summed afresh from the saved
## building state on a second grid of its own: `networks` is only as fresh as the last whole second and is rebuilt after
## a load, so a sim decision that read it could differ between a machine that just joined and the others.
func spare_for(c, b: Dictionary) -> Dictionary:
	if _look == null:
		_look = get_script().new()
	return _look._spare(c, b, self)

func _spare(c, b: Dictionary, live) -> Dictionary:
	_resum(c, live)
	var nets := _nets_at(b)
	if nets.is_empty():
		return {"grid": false, "spare": 0}
	var spare := 0
	for n in networks:
		if nets.has(int(n.id)):
			spare += int(n.supply) - int(n.demand)
	for o in c.buildings:
		if o == null or int(o.id) == int(b.id):
			continue
		var to := maxi(int(o.get("up", 0)), int(o.get("eup", 0)))
		if to <= 0:
			continue
		var add := Levels.power_use(String(o.kind), to) - Levels.power_use(String(o.kind), Levels.lv(o))
		if add <= 0:
			continue
		for nid in _nets_at(o):
			if nets.has(nid):
				spare -= add
				break
	return {"grid": true, "spare": spare}

## Lane power-coal: would the network generator b stands on be short of power without b? Summed afresh like spare_for (a
## sim decision asks). False when no pole reaches it or nothing there wants power.
func short_without(c, b: Dictionary) -> bool:
	if _look == null:
		_look = get_script().new()
	return _look._short_without(c, b, self)

func _short_without(c, b: Dictionary, live) -> bool:
	_resum(c, live)
	return _missed(c, b, wind_pct(c))

## Is generator b's network short of power once b's own is taken away (from the last sums)?
func _missed(c, b: Dictionary, wind: int) -> bool:
	var n: Dictionary = _g_by.get(net_of(int(b.id)), {})
	return not n.is_empty() and int(n.demand) > int(n.supply) - gen_output(c, b, wind)

## short_without for every generator at once, for one sum: id -> true for those their network is short without.
func needed(c) -> Dictionary:
	if _look == null:
		_look = get_script().new()
	return _look._needed(c, self)

func _needed(c, live) -> Dictionary:
	_resum(c, live)
	var wind := wind_pct(c)
	var out := {}
	for i in _g_nodes.size():
		if (_g_fl[i] & 2) != 0 and _missed(c, _g_nodes[i], wind):
			out[int(_g_nodes[i].id)] = true
	return out

## Ids of the networks building b is on, or would join once it draws power (its new wires would tie them together).
func _nets_at(b: Dictionary) -> PackedInt32Array:
	var out := PackedInt32Array()
	var own := net_of(int(b.id))
	if own != 0:
		out.append(own)
		return out
	for i in _g_nodes.size():
		if (_g_fl[i] & 1) == 0:
			continue
		var p: Dictionary = _g_nodes[i]
		var nid := net_of(int(p.id))
		if nid != 0 and not out.has(nid) and dist_to_foot(Vector2i(int(p.x), int(p.y)), b) <= _g_rr:
			out.append(nid)
	return out

## Once a second: rebuild, write `pw` on every power building, burn fuel on networks where a
## machine actually ran this second (`running`: building ids with a colonist working a craft
## there right now), and return the generator ids that ran (for wear).
## fs-perf-3: the graph is rebuilt only when the finished power buildings or the wire ranges changed (else the same
## networks are summed again from zero); the walk is over the finished power buildings in building order.
func tick_second(c, running: Dictionary) -> Dictionary:
	_resum(c, _look)
	var ran_net := {}
	for id in running:
		var nid := net_of(id)
		if nid != 0:
			ran_net[nid] = true
	var by_id := _g_by
	var gens_ran := {}
	var wind := wind_pct(c)
	for i in _g_nodes.size():
		var fl: int = _g_fl[i]
		if (fl & 1) != 0:
			continue
		var b: Dictionary = _g_nodes[i]
		var nid := net_of(b.id)
		if (fl & 2) != 0:
			var out := gen_output(c, b, wind) if nid != 0 else 0
			b.pw = out
			if out > 0 and ran_net.has(nid):
				gens_ran[b.id] = true
				if Levels.row(b).has("craft"):
					b.fuel = maxi(0, int(b.get("fuel", 0)) - 1)
		elif (fl & 4) != 0:
			b.pw = int(by_id[nid].ratio) if nid != 0 else 0
	return gens_ran
