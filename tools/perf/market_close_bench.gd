extends SceneTree
## Lane store-fix, finding 7: what the tick that ends the families' market costs before the charter (_market_step's last
## call: the last settle slice, _mk_finish, the town store's sale and credit), or the longest of the ticks when it takes more. About 1,000 people in 150 families, each
## with a workshop site of its own. Runs unchanged on older trees (tools/perf/cloud_market_close.sh times two of them).
##   all   every family's site lacks goods and every family can pay for them: the store sells, it lends nothing
##   owe   every family's site lacks goods and no family has anything to pay with: the store lends to all of them
##   few   one family in ten has a site that lacks goods
##   none  no family builds
## "MCB <case> close_ms avg= p50= max= | ticks= | other steps max= | spare_ms= | sold= lent= n="   (times in ms)
## Usage: <godot> --headless --path . -s tools/perf/market_close_bench.gd [-- --reps=60]
const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")
const DevCity = preload("res://sim/dev_city.gd")
const Families = preload("res://sim/families.gd")

const FAMILIES := 150
const PEOPLE := 1000
const KINDS := ["woodcutter", "farm", "quarry", "forager"]
const PUB := 100000

var reps := 60
var s
var c
var cit
var hids: Array = []
var sites := {}                     # family -> [site, kind]

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--reps="):
			reps = a.substr(7).to_int()
	if not _town():
		print("MCB BAD no town")
		quit(1)
		return
	for kase in ["none", "few", "all", "owe"]:
		_case(kase)
	quit()

func _town() -> bool:
	Sim.citizens_new_worlds = true
	s = Sim.new()
	s.new_game(77)
	Sim.citizens_new_worlds = false
	c = s.colony
	if c.cit_host == null:
		return false
	var first: int = c.agents.size()
	DevCity._add_people(s, PEOPLE)
	var groups: Array = []
	for f in FAMILIES:
		groups.append([])
	for i in range(first, c.agents.size()):
		groups[(i - first) % FAMILIES].append(int(c.agents[i].id))
	c.cit_host.land_town(groups)
	cit = c.cit
	hids = Array(cit.household_ids())
	var ring := {}
	for n in hids.size():
		for k in KINDS.size():
			var kind: String = KINDS[(n + k) % KINDS.size()]
			var p = DevCity._spot(s, kind, c.home, int(ring.get(kind, 2)), false)
			if p.x < 0:
				continue
			ring[kind] = p.z
			var id: int = c.place_for(kind, p.x, p.y, int(hids[n]))
			if id > 0:
				sites[int(hids[n])] = [id, kind]
				break
	print("MCB town people=%d in_families=%d families=%d sites=%d buildings=%d chartered=%s" % [c.agents.size(),
		c.agents.size() - first, hids.size(), sites.size(), c.buildings.size(), cit.chartered])
	return hids.size() == FAMILIES and sites.size() > FAMILIES * 9 / 10

## The same morning again: every family holds a little of the cheap goods, the store plenty of everything.
func _morning(kase: String) -> void:
	for n in hids.size():
		var h: int = hids[n]
		for r in Defs.RES_COUNT:
			var want := 0
			if int(DC.GOOD_TIER[r]) != DC.Tier.FOOD and int(DC.BASE_VP[r]) > 0 and r != Defs.Res.LOGS and kase != "owe":
				want = 1 + (h * 7 + r * 3) % 3
			cit.hh.add_claim(h, r, want - cit.hh.claim(h, r))
		cit.hh.debt[h] = 0
		var builds: bool = sites.has(h) and (kase == "all" or kase == "owe" or (kase == "few" and n % 10 == 0))
		cit.hh.plan_site[h] = int(sites[h][0]) if builds else 0
		cit.hh.plan_kind[h] = String(sites[h][1]) if builds else ""
		cit.hh.plan_state[h] = DC.Plan.SUPPLYING if builds else DC.Plan.NONE
	for r in Defs.RES_COUNT:
		cit.pub[r] = PUB
	s.day_time = DC.MARKET_TIME
	cit._mk_day = 0

func _case(kase: String) -> void:
	var close: Array = []
	var most := 0
	var other := 0.0
	var sold0: int = int(cit._stats.get("store_sold", 0))
	var lent0: int = int(cit._stats.get("store_lent", 0))
	for _i in reps + 3:
		_morning(kase)
		cit._market_step(DC.MARKET_FROM_DAY, false)
		if cit._mk_state != 1:
			print("MCB BAD the market did not open")
			return
		var ms := 0.0
		var guard := 0
		var ticks := 0
		while cit._mk_state != 0 and guard < 5000:
			c.cit_host._need_tick = -1             # the need is counted fresh in the tick that asks, as in a game
			var t0 := Time.get_ticks_usec()
			cit._market_step(DC.MARKET_FROM_DAY, false)
			var one: float = (Time.get_ticks_usec() - t0) / 1000.0
			if cit._mk_state == 0 or cit._mk_state == 3:      # the market is cleared: the store's sale
				ms = maxf(ms, one)
				ticks += 1
			elif _i >= 3:
				other = maxf(other, one)
			guard += 1
		if _i >= 3:                                # three to warm up
			close.append(ms)
			most = maxi(most, ticks)
	var spare := 0.0
	for _i in reps:
		c.cit_host._need_tick = -1
		var t0 := Time.get_ticks_usec()
		cit._store_spare()
		spare += (Time.get_ticks_usec() - t0) / 1000.0
	var sum := 0.0
	for x in close:
		sum += x
	close.sort()
	print("MCB %s close_ms avg=%.3f p50=%.3f max=%.3f | ticks=%d | other steps max=%.3f | spare_ms=%.3f | sold=%d lent=%d n=%d" % [kase,
		sum / close.size(), close[close.size() / 2], close[-1], most, other, spare / reps,
		(int(cit._stats.get("store_sold", 0)) - sold0) / (reps + 3),
		(int(cit._stats.get("store_lent", 0)) - lent0) / (reps + 3), close.size()])
