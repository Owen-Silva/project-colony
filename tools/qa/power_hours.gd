extends RefCounted
## Does a town's own coal station go dark while coal lies in the store, and why? Used by bricks_town.gd (--power=1) and
## towers_long.gd, once a game hour. Reads only: the same HASH with and without it. Runs in a v0.3.2 tree too.
##   H     a dark hour: a net somebody asks power of is short, and a finished coal station of the town's on it has no fuel
##   P     every midnight
##   COLD  a station with people in it and no fuel (dark or not), and what each of them does
##   LEAK  every midnight: a building that counts more or fewer goods on the way (inp_inc) than people carry to it
##   POWER the totals
##   COAL  where the coal went (only when the caller asks tick() after every step): eaten = what left the coal inside the
##         buildings when a batch began, by "town:" / "firm:" / "family:" and kind. market = dug + what was in sight at the
##         start - eaten - lost - what is in sight now: the net the state office sold (below 0: bought in); in sight =
##         store, buildings, carried, on the ground.

const Defs = preload("res://sim/defs.gd")
const Levels = preload("res://sim/levels.gd")
const Pathfind = preload("res://sim/pathfind.gd")
const R = Defs.Res
const DAY := Defs.DAY_TICKS
const WHY := ["reserve", "makers", "both", "sites", "onway", "stoke", "none", "nocrew", "fire"]
const COLD_MAX := 160                   # rows a run

var s
var tag := ""
var say: Callable
var pw := {"hours": 0, "wired": 0, "short": 0, "dark": 0, "dark_coal": 0, "zero": 0, "coal0": 0, "gen": 0, "crewed": 0, "burning": 0,
	"cold": 0, "leaks": 0, "rsv_h": 0, "mk_h": 0, "none0": 0}
var town := {}                          # cause -> hours in which it is the first one (WHY's order) of the town's dark stations
var by_gen := {}                        # cause -> station hours
var cold_why := {}                      # the same causes for every cold station with people in it, dark or not
var after := {}                         # the least and most coal of the dark hours with coal in the store
var first := -1
var cold_rows := 0
var ticks := 0
var eaten := {}                         # "town:coal_generator" -> coal
var lost := 0                           # burnt with a building on fire
var fires: Array = []                   # the buildings that can take coal, listed every hour
var was := {}                           # building id -> coal inside after the last tick
var sight0 := 0
var dug0 := 0


func setup(sim, t: String, out: Callable) -> void:
	s = sim
	tag = t
	say = out


static func _own(b: Dictionary) -> bool:
	return int(b.get("own", 0)) == 0 and not b.has("eo")


## Why station b has no fuel: what the store holds against what the game keeps from it.
func _why(b: Dictionary, have: int, state: int, sites: int, mk: int, draw: int) -> String:
	if int(b.get("fire", 0)) > 0:
		return "fire"
	if int(b.workers) <= 0:
		return "nocrew"
	if int(b.inp[R.COAL]) > 0:
		return "stoke"
	if int(b.inp_inc[R.COAL]) > 0:
		return "onway"
	if have <= 0:
		return "none"
	if draw > 0:
		return "onway"
	var left := have - sites
	if left <= 0:
		return "sites"
	if left <= state:
		return "both" if left <= mk else "reserve"
	return "makers"


## good r -> units people carry or fetch for building id's own input (as Colony books them).
func _booked() -> Dictionary:
	var out := {}
	for a in s.colony.agents:
		var t = a.task
		if not (t is Dictionary) or String(t.get("k", "")) != "haul" or t.has("port") or t.has("ost") or t.has("up"):
			continue
		var to := int(t.get("to", 0))
		if to > 0 and int(t.get("r", -1)) >= 0:
			var k := to * Defs.RES_COUNT + int(t.r)
			out[k] = int(out.get(k, 0)) + int(t.n)
	return out


## After every step. A load brought in and a batch begun in the very same tick show as their difference (seldom; it then
## stands under market).
func tick() -> void:
	if ticks == 0:
		sight0 = _in_sight()
		dug0 = int(s.colony.produced[R.COAL])
	if ticks % (DAY / 24) == 0:
		_list_fires()
	ticks += 1
	for b in fires:
		var id := int(b.id)
		var now := int(b.inp[R.COAL])
		var gone := int(was.get(id, now)) - now
		if gone > 0:
			if int(b.get("fire", 0)) > 0:
				lost += gone
			else:
				var k := ("town:" if _own(b) else ("firm:" if b.has("eo") else "family:")) + String(b.kind)
				eaten[k] = int(eaten.get(k, 0)) + gone
		was[id] = now


func _list_fires() -> void:
	fires.clear()
	for b in s.colony.buildings:
		if not b.done:
			continue
		var d: Dictionary = Levels.row(b)
		var rows: Array = d.get("crafts", []) + ([d.craft] if d.has("craft") else [])
		for rc in rows:
			if (rc.get("ins", []) + rc.get("opt", [])).any(func(e): return int(e[0]) == R.COAL):
				fires.append(b)
				break


func _in_sight() -> int:
	var c = s.colony
	var n := int(c.stock[R.COAL]) + int(c.ground.count_res(R.COAL))
	for b in c.buildings:
		n += int(b.inp[R.COAL]) + int(b.out[R.COAL])
	for a in c.agents:
		if int(a.carry) == R.COAL:
			n += int(a.amt)
	return n


func hour() -> void:
	var c = s.colony
	var h = c.cit_host
	var day := float(s.tick) / DAY
	var gens: Array = []
	var firm := 0
	for b in c.buildings:
		if b.done and b.kind == "coal_generator":
			if _own(b):
				gens.append(b)
			else:
				firm += 1
	pw.hours += 1
	var have: int = c.cit.held(0, R.COAL)
	pw.coal0 += int(have <= 0)
	var rsv := 0
	if c.econ != null and R.COAL < c.econ.gov.reserve.size():
		rsv = int(c.econ.gov.reserve[R.COAL])
	var state: int = h._state_keep(R.COAL)
	var old_keep: bool = not h.has_method("_held_back")        # up to v0.3.3 the reserve bound the town's station too
	var sites: int = h._site_need(0, R.COAL)
	var makers := 0
	var crewed := 0
	var burning := 0
	var draw := 0
	var dark := {}
	var short := false
	var zero := false
	var by := {}
	for n in c.power.networks:
		by[int(n.id)] = n
	var booked := {}
	for b in gens:
		var fuel := int(b.get("fuel", 0))
		crewed += int(int(b.workers) > 0)
		burning += int(fuel > 0)
		makers = maxi(makers, h._makers_keep(b, R.COAL))
		var mk: int = h._makers_part(b, R.COAL) if h.has_method("_makers_part") else h._makers_keep(b, R.COAL)
		draw = h.avail_for(b, R.COAL)
		var why := _why(b, have, state if old_keep else 0, sites, mk, draw) if fuel <= 0 else ""
		var n = by.get(int(c.power.net_of(int(b.id))))
		if fuel <= 0 and int(b.workers) > 0:
			pw.cold += 1
			cold_why[why] = int(cold_why.get(why, 0)) + 1
			if cold_rows < COLD_MAX:
				cold_rows += 1
				if booked.is_empty():
					booked = _booked()
				_cold(b, n, why, have, state, mk, sites, draw, int(booked.get(int(b.id) * Defs.RES_COUNT + R.COAL, 0)))
		if n == null or int(n.demand) <= 0 or int(n.ratio) >= 100:
			continue
		short = true
		zero = zero or int(n.ratio) == 0
		if fuel <= 0:
			dark[why] = int(dark.get(why, 0)) + 1
	if not gens.is_empty():
		if first < 0:
			first = int(s.tick)
		pw.wired += 1
		pw.gen += gens.size()
		pw.crewed += crewed
		pw.burning += burning
		pw.short += int(short)
		pw.zero += int(zero)
		pw.rsv_h += int(state > 0)
		pw.mk_h += int(makers > 0)
	var line := "gens=%d crewed=%d burning=%d firm=%d coal=%d reserve=%d state=%d makers=%d sites=%d draw=%d" % [
		gens.size(), crewed, burning, firm, have, rsv, state, makers, sites, draw]
	if not dark.is_empty():
		pw.dark += 1
		for w: String in dark:
			by_gen[w] = int(by_gen.get(w, 0)) + int(dark[w])
		for w: String in WHY:
			if dark.has(w):
				town[w] = int(town.get(w, 0)) + 1
				break
		if have > 0:
			pw.dark_coal += 1
			after["least"] = mini(int(after.get("least", have)), have)
			after["most"] = maxi(int(after.get("most", have)), have)
		say.call("H %s at=%.2f %s zero=%d dark=%s%s" % [tag, day, line, int(zero), str(dark).replace(" ", ""),
			_crew() if dark.has("nocrew") else ""])
	if int(s.tick) % DAY < DAY / 24:
		say.call("P %s at=%d charter=%d %s dug=%d dark_h=%d%s" % [tag, int(s.tick) / DAY, int(c.cit.chartered), line, int(c.produced[R.COAL]),
			int(pw.dark), _crew()])
		_leaks()
	c.forget_tick()                         # the answers asked here are not kept for the next step


## The works crew: how many, how many without a job, how many the open public sites keep free.
func _crew() -> String:
	var c = s.colony
	var free := 0
	var ids: Array = Array(c.cit.crew_ids())
	for id in ids:
		var a = c.agent(int(id))
		if a != null and c.cit_host._free_crew(a):
			free += 1
	return " crew=%d free=%d kept_free=%d site=%d food_low=%d" % [ids.size(), free, c.cit_host.staff_keep(), int(c.cit_host._public_site_open()),
		int(c.cit_host.food_low())]


func _cold(b: Dictionary, n, why: String, have: int, state: int, mk: int, sites: int, draw: int, carried: int) -> void:
	var c = s.colony
	var who: Array = []
	for a in c.agents:
		if int(a.b) != int(b.id):
			continue
		var t = a.task
		var job := "-"
		if t is Dictionary and not t.is_empty():
			job = "%s/%s/%s/%s" % [str(t.get("k", "")), str(t.get("s", "")), str(t.get("r", "")), str(t.get("n", ""))]
		var at: Vector2i = c._agent_tile(a)
		who.append("%s,wait=%d,has=%d:%d,at=%d/%d,to_station=%s,to_store=%s" % [job, int(a.get("wait", 0)), int(a.carry), int(a.amt), at.x, at.y,
			_way(at, b), _way(at, c._nearest_storage(a))])
	say.call("COLD %s at=%.2f id=%d lv=%d up=%s why=%s fire=%d wear=%d far=%d inp=%d inc=%d carried=%d coal=%d booked=%d state=%d makers=%d sites=%d draw=%d target=%d net=%s workers=%d spot=%d/%d station_to_crate=%s who=%s" % [
		tag, float(s.tick) / DAY, int(b.id), Levels.lv(b), str(b.get("up", "-")), why, int(b.get("fire", 0)), int(b.get("wear", 0)),
		int(c._skip_unreachable(b)), int(b.inp[R.COAL]), int(b.inp_inc[R.COAL]), carried, have, int(c.stock_reserved[R.COAL]), state, mk, sites,
		draw, int(b.get("target", 0)), "none" if n == null else "%d/%d:%d%%" % [int(n.supply), int(n.demand), int(n.ratio)], int(b.workers),
		int(b.x), int(b.y), _station_way(b), str(who).replace(" ", "").replace("\"", "")])


## "yes" / "no": is there a way on foot from tile `at` to building b? (a cold station: is the worker cut off, or the station?)
func _way(at: Vector2i, b) -> String:
	if b == null:
		return "none"
	var c = s.colony
	return "no" if Pathfind.find(c.world, at, c._ring_goals(b), c.center(b)) == null else "yes"


## The same from beside the station to the first store (the crate).
func _station_way(b: Dictionary) -> String:
	var c = s.colony
	for k in c._ring_goals(b):
		return _way(Defs.key_tile(k), c.buildings[0])
	return "no ground"


func _leaks() -> void:
	var booked := _booked()
	for b in s.colony.buildings:
		if not b.done:
			continue
		for r in Defs.RES_COUNT:
			var inc := int(b.inp_inc[r])
			var real := int(booked.get(int(b.id) * Defs.RES_COUNT + r, 0))
			if inc != real:
				pw.leaks += 1
				if int(pw.leaks) <= 60:
					say.call("LEAK %s at=%d %s id=%d own=%d good=%s counted=%d carried=%d inp=%d" % [tag, int(s.tick) / DAY, b.kind, int(b.id),
						int(b.get("own", 0)), String(Defs.RES_NAMES[r]).to_lower(), inc, real, int(b.inp[r])])


func total(more := "") -> void:
	var c = s.colony
	var public := 0
	var all := 0
	for b in c.buildings:
		if b.done:
			all += 1
			public += int(_own(b))
	say.call("POWER %s days=%.1f first=%.1f %s %s town=%s stations=%s cold=%s coal_in_dark=%s bricks=%d concrete=%d glass=%d built=%d/%d people=%d" % [
		tag, float(s.tick) / DAY, float(first) / DAY, more, str(pw).replace(" ", ""), str(town).replace(" ", ""),
		str(by_gen).replace(" ", ""), str(cold_why).replace(" ", ""), str(after).replace(" ", ""), int(c.produced[R.BRICKS]),
		int(c.produced[R.CONCRETE]), int(c.produced[R.GLASS]), public, all, c.population()])
	if ticks > 0:
		var sum := lost
		for k: String in eaten:
			sum += int(eaten[k])
		var dug := int(c.produced[R.COAL]) - dug0
		var sight := _in_sight()
		say.call("COAL %s days=%.1f dug=%d eaten=%s lost=%d in_sight=%d..%d market=%d" % [tag, float(ticks) / DAY, dug,
			str(eaten).replace(" ", ""), lost, sight0, sight, sight0 + dug - sum - sight])
